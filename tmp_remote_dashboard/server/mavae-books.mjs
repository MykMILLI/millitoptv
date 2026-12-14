// Books Mavae teaches from and reads aloud: EPUB, PDF or plain text, turned
// into chapters of plain text.
//
//   const book = await ingestBook({ name: 'Charlotte.epub', bytes });
//   // { title, author, kind, chapters: [{ title, text }], chars }
//
// EPUB is a zip of XHTML pages read in "spine" order (no extra packages: a
// small zip reader plus Node's zlib). PDF uses pdfjs-dist. Scanned PDFs
// (pictures of pages) have no text and are reported as such; there is no OCR.
import { inflateRawSync } from 'node:zlib';

export const MAX_BOOK_BYTES = 250 * 1024 * 1024;
export const MAX_BOOK_CHARS = 2_000_000;

export class BookError extends Error {
  constructor(message) { super(message); this.status = 400; }
}

// ---------------------------------------------------------------- zip
/** Reads a zip's file list. Returns Map<name, () => Buffer>. */
export function readZip(buffer) {
  const buf = Buffer.isBuffer(buffer) ? buffer : Buffer.from(buffer);
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new BookError('This EPUB file is damaged (it is not a readable zip).');
  const count = buf.readUInt16LE(eocd + 10);
  let at = buf.readUInt32LE(eocd + 16);
  const files = new Map();
  for (let n = 0; n < count; n++) {
    if (at + 46 > buf.length || buf.readUInt32LE(at) !== 0x02014b50) throw new BookError('This EPUB file is damaged.');
    const method = buf.readUInt16LE(at + 10);
    const compressed = buf.readUInt32LE(at + 20);
    const size = buf.readUInt32LE(at + 24);
    const nameLength = buf.readUInt16LE(at + 28);
    const extraLength = buf.readUInt16LE(at + 30);
    const commentLength = buf.readUInt16LE(at + 32);
    const local = buf.readUInt32LE(at + 42);
    const name = buf.subarray(at + 46, at + 46 + nameLength).toString('utf8');
    at += 46 + nameLength + extraLength + commentLength;
    if (name.endsWith('/')) continue;
    files.set(name, () => {
      if (local + 30 > buf.length || buf.readUInt32LE(local) !== 0x04034b50) throw new BookError('This EPUB file is damaged.');
      const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
      const data = buf.subarray(start, start + compressed);
      if (size > MAX_BOOK_BYTES * 3) throw new BookError('This book is too large.');
      if (method === 0) return Buffer.from(data);
      if (method === 8) return inflateRawSync(data, { maxOutputLength: Math.max(size, 1) + 1024 });
      throw new BookError('This EPUB uses a compression Mavae cannot read.');
    });
  }
  return files;
}

// ---------------------------------------------------------------- text helpers
const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', mdash: '\u2014', ndash: '\u2013',
  hellip: '\u2026', lsquo: '\u2018', rsquo: '\u2019', ldquo: '\u201c', rdquo: '\u201d', copy: '\u00a9', eacute: '\u00e9' };

export function decodeEntities(text) {
  return String(text).replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (whole, code) => {
    if (code[0] === '#') {
      const n = code[1] === 'x' || code[1] === 'X' ? parseInt(code.slice(2), 16) : parseInt(code.slice(1), 10);
      return Number.isFinite(n) && n > 0 && n < 0x110000 ? String.fromCodePoint(n) : '';
    }
    return ENTITIES[code.toLowerCase()] ?? whole;
  });
}

/** XHTML page -> readable text with paragraph breaks. */
export function htmlToText(html) {
  return decodeEntities(String(html)
    .replace(/<(script|style|head|svg|nav)[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|div|h[1-6]|li|blockquote|section|tr|pre)>/gi, '\n\n')
    .replace(/<[^>]+>/g, ' '))
    .replace(/[ \t\f\v\u00a0]+/g, ' ')
    .replace(/ *\n */g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

const attr = (tag, name) => new RegExp(`\\b${name}\\s*=\\s*("([^"]*)"|'([^']*)')`, 'i').exec(tag)?.slice(2).find(v => v !== undefined) ?? null;
const firstTag = (xml, name) => new RegExp(`<(?:[a-z]+:)?${name}\\b[^>]*>([\\s\\S]*?)</(?:[a-z]+:)?${name}>`, 'i').exec(xml)?.[1] ?? '';

function joinPath(base, href) {
  const parts = base.split('/').slice(0, -1);
  for (const piece of decodeURIComponent(href.split('#')[0]).split('/')) {
    if (piece === '..') parts.pop(); else if (piece && piece !== '.') parts.push(piece);
  }
  return parts.join('/');
}

// ---------------------------------------------------------------- EPUB
export function epubToBook(bytes) {
  const zip = readZip(bytes);
  const read = name => {
    const get = zip.get(name);
    if (!get) throw new BookError(`This EPUB is missing ${name}.`);
    return get().toString('utf8');
  };
  if (zip.has('META-INF/encryption.xml') && /EncryptedData/.test(read('META-INF/encryption.xml')) &&
      /CipherReference[^>]*URI="[^"]+\.x?html?"/i.test(read('META-INF/encryption.xml'))) {
    throw new BookError('This EPUB is copy-protected (DRM), so Mavae cannot read it.');
  }
  const container = read('META-INF/container.xml');
  const rootTag = /<rootfile\b[^>]*>/i.exec(container)?.[0];
  const opfPath = rootTag && attr(rootTag, 'full-path');
  if (!opfPath) throw new BookError('This EPUB has no table of contents file.');
  const opf = read(opfPath);
  const title = decodeEntities(firstTag(opf, 'title').replace(/<[^>]+>/g, '').trim());
  const author = decodeEntities(firstTag(opf, 'creator').replace(/<[^>]+>/g, '').trim()) || null;
  const manifest = new Map();
  for (const tag of opf.match(/<(?:[a-z]+:)?item\b[^>]*>/gi) ?? []) {
    const id = attr(tag, 'id'); const href = attr(tag, 'href');
    if (id && href) manifest.set(id, { href: joinPath(opfPath, href), type: attr(tag, 'media-type') ?? '' });
  }
  const chapters = [];
  let total = 0;
  for (const tag of opf.match(/<(?:[a-z]+:)?itemref\b[^>]*>/gi) ?? []) {
    if (attr(tag, 'linear') === 'no') continue;
    const item = manifest.get(attr(tag, 'idref'));
    if (!item || !/html|xml/i.test(item.type) || !zip.has(item.href)) continue;
    const html = read(item.href);
    const text = htmlToText(firstTag(html, 'body') || html);
    if (!text) continue;
    const heading = /<h[1-3]\b[^>]*>([\s\S]*?)<\/h[1-3]>/i.exec(html)?.[1];
    const chapterTitle = decodeEntities((heading ?? firstTag(html, 'title')).replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim());
    chapters.push({ title: chapterTitle.slice(0, 200), text });
    total += text.length;
    if (total > MAX_BOOK_CHARS) break;
  }
  return finishBook({ title, author, kind: 'epub', chapters });
}

// ---------------------------------------------------------------- PDF
const CHAPTER_LINE = /^\s*(chapter|part|book|lesson|unit|section)\s+([0-9ivxlc]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b[^\n]{0,80}$/i;

async function defaultLoadPdf(bytes) {
  const { getDocument } = await import('pdfjs-dist/legacy/build/pdf.mjs');
  const task = getDocument({ data: new Uint8Array(bytes), isEvalSupported: false, useSystemFonts: false, verbosity: 0 });
  const doc = await task.promise;
  const meta = await doc.getMetadata().catch(() => null);
  const pages = [];
  try {
    for (let n = 1; n <= doc.numPages; n++) {
      const page = await doc.getPage(n);
      const content = await page.getTextContent();
      let text = '';
      let lastY = null;
      for (const item of content.items) {
        if (typeof item.str !== 'string') continue;
        const y = item.transform?.[5];
        if (lastY !== null && y !== undefined && Math.abs(y - lastY) > 2) text += '\n';
        text += item.str;
        if (item.hasEOL) text += '\n';
        lastY = y ?? lastY;
      }
      pages.push(text);
      page.cleanup();
    }
  } finally {
    await task.destroy().catch(() => {});
  }
  return { pages, title: meta?.info?.Title ?? '', author: meta?.info?.Author ?? '' };
}

/** Joins a PDF page's lines back into paragraphs (lines end mid-sentence). */
function pageParagraphs(text) {
  return text.split(/\n\s*\n/).map(block => block
    .replace(/-\n(?=[a-z])/g, '')
    .replace(/\s*\n\s*/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()).filter(Boolean).join('\n\n');
}

export async function pdfToBook(bytes, { loadPdf = defaultLoadPdf, name = '' } = {}) {
  let loaded;
  try {
    loaded = await loadPdf(bytes);
  } catch (error) {
    if (/password/i.test(String(error?.message))) throw new BookError('This PDF is password-protected.');
    throw new BookError('This PDF could not be opened.');
  }
  const pages = loaded.pages.map(p => String(p ?? ''));
  if (!pages.join('').trim()) {
    throw new BookError('This PDF has no text in it (it is probably scanned pictures of pages), so Mavae cannot read it yet.');
  }
  // Split where a line says "Chapter 3" and similar; otherwise every ten pages.
  const chapters = [];
  let current = null;
  pages.forEach((page, index) => {
    const lines = page.split('\n');
    const headingAt = lines.findIndex(line => CHAPTER_LINE.test(line));
    if (headingAt >= 0 && headingAt <= 3) {
      if (current?.text.trim()) chapters.push(current);
      current = { title: lines[headingAt].trim(), text: '' };
    } else if (!current) {
      current = { title: '', text: '' };
    }
    current.text += pageParagraphs(page) + '\n\n';
    current.pages = (current.pages ?? 0) + 1;
    current.start ??= index + 1;
  });
  if (current?.text.trim()) chapters.push(current);
  const split = chapters.length > 1 ? chapters : groupPages(pages);
  const title = String(loaded.title || '').trim() || name.replace(/\.pdf$/i, '');
  return finishBook({
    title, author: String(loaded.author || '').trim() || null, kind: 'pdf',
    chapters: split.map(c => ({ title: c.title || `Pages ${c.start}\u2013${c.start + (c.pages ?? 1) - 1}`, text: c.text }))
  });
}

function groupPages(pages, size = 10) {
  const out = [];
  for (let i = 0; i < pages.length; i += size) {
    out.push({ title: '', start: i + 1, pages: Math.min(size, pages.length - i),
      text: pages.slice(i, i + size).map(pageParagraphs).join('\n\n') });
  }
  return out;
}

// ---------------------------------------------------------------- text
export function textToBook(text, { title = 'Untitled', kind = 'text' } = {}) {
  const clean = String(text).replace(/\r\n?/g, '\n').trim();
  if (!clean) throw new BookError('There is no text in this file.');
  const chapters = [];
  let current = { title: '', text: '' };
  for (const block of clean.split(/\n\s*\n/)) {
    const line = block.trim();
    if (CHAPTER_LINE.test(line) || /^#{1,3}\s+\S/.test(line)) {
      if (current.text.trim()) chapters.push(current);
      current = { title: line.replace(/^#+\s*/, '').slice(0, 200), text: '' };
      continue;
    }
    current.text += line + '\n\n';
  }
  if (current.text.trim()) chapters.push(current);
  return finishBook({ title, author: null, kind, chapters });
}

function finishBook({ title, author, kind, chapters }) {
  let total = 0;
  const kept = [];
  for (const [index, chapter] of chapters.entries()) {
    const text = String(chapter.text).trim();
    if (!text) continue;
    const room = MAX_BOOK_CHARS - total;
    if (room <= 0) break;
    const clipped = text.length > room ? text.slice(0, room) : text;
    total += clipped.length;
    kept.push({ title: String(chapter.title || '').trim() || `Part ${index + 1}`, text: clipped });
  }
  if (!kept.length) throw new BookError('There is no readable text in this book.');
  return { title: String(title || '').trim().slice(0, 300) || 'Untitled', author: author ? String(author).slice(0, 300) : null, kind, chapters: kept, chars: total };
}

/** Reads an uploaded EPUB, PDF or text file. */
export async function ingestBook({ name = '', bytes }, { loadPdf } = {}) {
  const buf = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes ?? []);
  if (!buf.length) throw new BookError('The file is empty.');
  if (buf.length > MAX_BOOK_BYTES) throw new BookError('That file is too large (250 MB at most).');
  const lower = String(name).toLowerCase();
  if (buf.subarray(0, 4).toString('latin1') === 'PK\u0003\u0004' || lower.endsWith('.epub')) return epubToBook(buf);
  if (buf.subarray(0, 5).toString('latin1') === '%PDF-' || lower.endsWith('.pdf')) return pdfToBook(buf, { loadPdf, name });
  const text = buf.toString('utf8');
  const odd = (text.match(/[\u0000-\u0008\u000e-\u001f\ufffd]/g) ?? []).length;
  if (odd > text.length / 50) throw new BookError('Mavae can read EPUB, PDF and plain-text files.');
  return textToBook(text, { title: name.replace(/\.[a-z0-9]+$/i, '') || 'Untitled' });
}

/** Splits text into passages of about [words] words, on paragraph breaks. */
export function passages(text, words = 450) {
  const out = [];
  let current = [];
  let count = 0;
  for (const paragraph of String(text).split(/\n\s*\n/).map(p => p.trim()).filter(Boolean)) {
    const n = paragraph.split(/\s+/).length;
    if (count && count + n > words) { out.push(current.join('\n\n')); current = []; count = 0; }
    current.push(paragraph);
    count += n;
  }
  if (current.length) out.push(current.join('\n\n'));
  return out;
}

/** A short excerpt of a book for the model: the chapter(s) a lesson covers. */
export function excerpt(chapters, index, maxChars = 12000) {
  const chapter = chapters?.[index];
  if (!chapter) return '';
  const text = `${chapter.title}\n\n${chapter.text}`;
  return text.length > maxChars ? `${text.slice(0, maxChars)}\n[...]` : text;
}
