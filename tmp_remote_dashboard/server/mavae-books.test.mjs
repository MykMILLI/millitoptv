import test from 'node:test';
import assert from 'node:assert/strict';
import { crc32, deflateRawSync } from 'node:zlib';
import { BookError, MAX_BOOK_BYTES, htmlToText, ingestBook, passages, readZip } from './mavae-books.mjs';

// A real zip (deflated entries), the way EPUB files are built.
function zip(entries) {
  const locals = [];
  const central = [];
  let offset = 0;
  for (const [name, content] of entries) {
    const data = Buffer.from(content);
    const packed = deflateRawSync(data);
    const nameBuf = Buffer.from(name);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(8, 8);
    local.writeUInt32LE(crc32(data), 14); local.writeUInt32LE(packed.length, 18); local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    const header = Buffer.alloc(46);
    header.writeUInt32LE(0x02014b50, 0); header.writeUInt16LE(20, 4); header.writeUInt16LE(20, 6); header.writeUInt16LE(8, 10);
    header.writeUInt32LE(crc32(data), 16); header.writeUInt32LE(packed.length, 20); header.writeUInt32LE(data.length, 24);
    header.writeUInt16LE(nameBuf.length, 28); header.writeUInt32LE(offset, 42);
    locals.push(local, nameBuf, packed);
    central.push(header, nameBuf);
    offset += local.length + nameBuf.length + packed.length;
  }
  const centralBuf = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(centralBuf.length, 12); end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, centralBuf, end]);
}

const page = (title, body) => `<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>${title}</title><style>p{}</style></head><body>${body}</body></html>`;

function epub() {
  return zip([
    ['mimetype', 'application/epub+zip'],
    ['META-INF/container.xml', '<container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'],
    ['OEBPS/content.opf', `<package><metadata><dc:title>The Brave Little Fox</dc:title><dc:creator>A. Writer</dc:creator></metadata>
      <manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml"/>
      <item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
      <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/></manifest>
      <spine><itemref idref="nav" linear="no"/><itemref idref="c1"/><itemref idref="c2"/></spine></package>`],
    ['OEBPS/nav.xhtml', page('Contents', '<p>Table of contents</p>')],
    ['OEBPS/text/ch1.xhtml', page('One', '<h1>Chapter One: The Den</h1><p>Fox lived in a den &amp; loved the moon.</p><p>&ldquo;Hello,&rdquo; said Owl.</p>')],
    ['OEBPS/text/ch2.xhtml', page('Two', '<h2>Chapter Two</h2><p>The river was wide.<br/>Fox was brave.</p>')]
  ]);
}

function pdf(pagesText) {
  const objs = ['<< /Type /Catalog /Pages 2 0 R >>'];
  const kids = pagesText.map((_, i) => `${3 + i * 2} 0 R`).join(' ');
  objs.push(`<< /Type /Pages /Kids [${kids}] /Count ${pagesText.length} >>`);
  const fontId = 3 + pagesText.length * 2;
  pagesText.forEach((lines, i) => {
    objs.push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Contents ${4 + i * 2} 0 R /Resources << /Font << /F1 ${fontId} 0 R >> >> >>`);
    const stream = 'BT /F1 12 Tf 20 360 Td 14 TL ' + lines.map(l => `(${l}) Tj T*`).join(' ') + ' ET';
    objs.push(`<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`);
  });
  objs.push('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  let out = '%PDF-1.4\n'; const offs = [];
  objs.forEach((o, i) => { offs.push(out.length); out += `${i + 1} 0 obj\n${o}\nendobj\n`; });
  const x = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n` + offs.map(o => String(o).padStart(10, '0') + ' 00000 n \n').join('');
  out += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${x}\n%%EOF`;
  return Buffer.from(out, 'latin1');
}

test('EPUB chapters come out in reading order with titles, text and entities', async () => {
  const book = await ingestBook({ name: 'fox.epub', bytes: epub() });
  assert.equal(book.kind, 'epub');
  assert.equal(book.title, 'The Brave Little Fox');
  assert.equal(book.author, 'A. Writer');
  assert.deepEqual(book.chapters.map(c => c.title), ['Chapter One: The Den', 'Chapter Two']);
  assert.match(book.chapters[0].text, /Fox lived in a den & loved the moon\./);
  assert.match(book.chapters[0].text, /\u201cHello,\u201d said Owl\./);
  assert.match(book.chapters[1].text, /The river was wide\.\nFox was brave\./);
  assert.doesNotMatch(book.chapters.map(c => c.text).join(' '), /Table of contents/, 'non-linear pages are skipped');
  assert.ok(readZip(epub()).has('OEBPS/content.opf'));
});

test('PDF text is read and split at chapter headings', async () => {
  const bytes = pdf([
    ['Chapter 1 Numbers', 'We count from one to ten.'],
    ['Counting is fun.'],
    ['Chapter 2 Shapes', 'A square has four sides.']
  ]);
  const book = await ingestBook({ name: 'Math Basics.pdf', bytes });
  assert.equal(book.kind, 'pdf');
  assert.equal(book.title, 'Math Basics');
  assert.deepEqual(book.chapters.map(c => c.title), ['Chapter 1 Numbers', 'Chapter 2 Shapes']);
  assert.match(book.chapters[0].text, /We count from one to ten\./);
  assert.match(book.chapters[0].text, /Counting is fun\./);
  assert.match(book.chapters[1].text, /four sides/);
});

test('scanned PDFs, damaged and oversized files get plain explanations', async () => {
  await assert.rejects(ingestBook({ name: 'scan.pdf', bytes: Buffer.from('%PDF-1.4') }, { loadPdf: async () => ({ pages: ['', ' '] }) }),
    e => e instanceof BookError && /scanned/.test(e.message));
  await assert.rejects(ingestBook({ name: 'x.epub', bytes: Buffer.from('PK\u0003\u0004 not really') }), BookError);
  await assert.rejects(ingestBook({ name: 'big.txt', bytes: Buffer.alloc(MAX_BOOK_BYTES + 1, 97) }), /too large/);
  await assert.rejects(ingestBook({ name: 'pic.png', bytes: Buffer.from([0, 1, 2, 3, 0, 0, 0, 0, 5, 6, 7, 8, 0, 0, 0, 1]) }), /EPUB, PDF and plain-text/);
});

test('plain text splits on chapter lines and markdown headings; passages keep paragraphs whole', async () => {
  const book = await ingestBook({ name: 'notes.txt', bytes: Buffer.from('Intro words.\n\n# Habits\n\nSmall steps add up.\n\nChapter 2\n\nRest matters.') });
  assert.deepEqual(book.chapters.map(c => c.title), ['Part 1', 'Habits', 'Chapter 2']);
  const parts = passages('one two three\n\nfour five\n\nsix seven eight nine', 5);
  assert.deepEqual(parts, ['one two three\n\nfour five', 'six seven eight nine']);
  assert.equal(htmlToText('<p>a</p><script>bad()</script><p>b&#233;</p>'), 'a\n\nb\u00e9');
});
