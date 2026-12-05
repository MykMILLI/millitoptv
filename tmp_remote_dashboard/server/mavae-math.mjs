// Exact arithmetic for Mavae. Language models are unreliable at maths, so any
// numbers in a question are worked out here, in code, and handed to her as
// verified results. Nothing in this file uses eval.

const MAX_LEN = 200;

/** Turn the way people write sums into plain operators. Null when it isn't maths. */
function normalise(text) {
  let s = String(text ?? '').toLowerCase();
  if (!s.trim() || s.length > MAX_LEN) return null;
  s = s.replace(/\$/g, '')
    .replace(/(\d),(?=\d{3}(\D|$))/g, '$1')
    .replace(/\bmultiplied by\b|\btimes\b/g, '*')
    .replace(/\bdivided by\b|\bover\b/g, '/')
    .replace(/\bplus\b|\band\b/g, '+')
    .replace(/\bminus\b|\bless\b/g, '-')
    .replace(/\bto the power of\b/g, '^')
    .replace(/×/g, '*').replace(/÷/g, '/').replace(/−/g, '-')
    .replace(/(\d)\s*x\s*(?=[\d(.])/g, '$1*');
  return /^[0-9.+\-*/^()%\s]+$/.test(s) ? s : null;
}

/** Evaluate a plain arithmetic expression. Returns a number, or null if it can't be done safely. */
export function evaluate(text) {
  const s = normalise(text);
  if (!s) return null;
  const tokens = s.match(/\d+\.?\d*|\.\d+|[+\-*/^()%]/g);
  if (!tokens || tokens.join('').length < s.replace(/\s/g, '').length) return null;
  let i = 0;
  const peek = () => tokens[i];
  const fail = () => { throw new Error('bad'); };
  function primary() {
    const t = tokens[i++];
    if (t === undefined) fail();
    if (t === '(') { const v = expr(); if (tokens[i++] !== ')') fail(); return v; }
    if (/^[\d.]/.test(t)) return Number(t);
    return fail();
  }
  function postfix() {
    let v = primary();
    while (peek() === '%') { i++; v /= 100; }
    return v;
  }
  function power() {
    const base = postfix();
    if (peek() === '^') { i++; return base ** unary(); }
    return base;
  }
  function unary() {
    if (peek() === '-') { i++; return -unary(); }
    if (peek() === '+') { i++; return unary(); }
    return power();
  }
  function term() {
    let v = unary();
    while (peek() === '*' || peek() === '/') {
      const op = tokens[i++];
      const r = unary();
      if (op === '/') { if (r === 0) fail(); v /= r; } else v *= r;
    }
    return v;
  }
  function expr() {
    let v = term();
    while (peek() === '+' || peek() === '-') {
      const op = tokens[i++];
      const r = term();
      v = op === '+' ? v + r : v - r;
    }
    return v;
  }
  try {
    const v = expr();
    if (i !== tokens.length || !Number.isFinite(v)) return null;
    return v;
  } catch {
    return null;
  }
}

const num = text => Number(String(text).replace(/[$,\s]/g, ''));

/** 1234.5 -> "1,234.5" (at most two decimals). */
export function fmt(n, money = false) {
  const rounded = Math.round(n * 100) / 100;
  const body = Math.abs(rounded).toLocaleString('en-US', { maximumFractionDigits: 2, minimumFractionDigits: money ? 2 : 0 });
  return `${rounded < 0 ? '-' : ''}${money ? '$' : ''}${body}`;
}

/** Monthly (or per-period) loan payment. Rate is an annual percent. */
export function payment(principal, annualPercent, years, perYear = 12) {
  const n = Math.round(years * perYear);
  const r = annualPercent / 100 / perYear;
  if (!(principal > 0) || !(n > 0) || annualPercent < 0) return null;
  if (r === 0) return principal / n;
  return (principal * r) / (1 - (1 + r) ** -n);
}

const MONEY = String.raw`\$?\s*[\d][\d,]*(?:\.\d+)?`;

/**
 * Pull the sums out of a message and work them out. Returns lines such as
 * "15% of 4,200 = 630" for the model to use as verified facts.
 */
export function verifiedMath(message) {
  const text = String(message ?? '');
  if (!text || text.length > 800) return [];
  const money = /\$/.test(text);
  const out = [];
  const add = line => { if (line && !out.includes(line) && out.length < 6) out.push(line); };

  for (const m of text.matchAll(new RegExp(String.raw`(\d+(?:\.\d+)?)\s*(?:%|percent)\s+of\s+(${MONEY})`, 'gi'))) {
    const p = num(m[1]); const base = num(m[2]);
    add(`${fmt(p)}% of ${fmt(base, money)} = ${fmt(base * p / 100, money)}`);
  }
  if (/%|percent|change|increase|decrease|growth|grew|drop|up|down/i.test(text)) {
    for (const m of text.matchAll(new RegExp(String.raw`from\s+(${MONEY})\s+(?:to|up to|down to)\s+(${MONEY})`, 'gi'))) {
      const a = num(m[1]); const b = num(m[2]);
      if (a) add(`change from ${fmt(a, money)} to ${fmt(b, money)} = ${fmt(b - a, money)} (${fmt((b - a) / a * 100)}%)`);
    }
  }
  if (/loan|payment|finance|financ|mortgage|lease|borrow/i.test(text)) {
    const m = new RegExp(String.raw`(${MONEY})[^.?!]{0,50}?\bat\s+(\d+(?:\.\d+)?)\s*(?:%|percent)[^.?!]{0,50}?\b(?:for|over)\s+(\d+(?:\.\d+)?)\s*(years?|yrs?|months?|mos?)`, 'i').exec(text);
    if (m) {
      const years = /^m/i.test(m[4]) ? num(m[3]) / 12 : num(m[3]);
      const pay = payment(num(m[1]), num(m[2]), years);
      if (pay) add(`payment on ${fmt(num(m[1]), true)} at ${fmt(num(m[2]))}% over ${fmt(years)} years = ${fmt(pay, true)} per month (total ${fmt(pay * years * 12, true)})`);
    }
  }
  for (const m of text.matchAll(new RegExp(String.raw`(${MONEY})\s*(?:a|per|each|every|\/)\s*(month|week|year|day)\s+(?:for|over)\s+(\d+(?:\.\d+)?|a|one)\s*(months?|weeks?|years?|days?)`, 'gi'))) {
    const amount = num(m[1]); const per = m[2].toLowerCase(); const len = /^(a|one)$/i.test(m[3]) ? 1 : num(m[3]); const unit = m[4].toLowerCase().replace(/s$/, '');
    const perYear = { day: 365, week: 52, month: 12, year: 1 };
    const periods = len * perYear[per] / perYear[unit];
    add(`${fmt(amount, true)} per ${per} for ${fmt(len)} ${unit}${len === 1 ? '' : 's'} = ${fmt(amount * periods, true)} total`);
  }
  for (const m of text.matchAll(/\b(?:add up|total|sum of|sum)\b[^0-9$]{0,30}((?:\$?\d[\d,]*(?:\.\d+)?\s*(?:,|and|\+|plus|&)?\s*){2,})/gi)) {
    const nums = m[1].match(/\d[\d,]*(?:\.\d+)?/g)?.map(num) ?? [];
    if (nums.length >= 2) add(`${nums.map(n => fmt(n, money)).join(' + ')} = ${fmt(nums.reduce((a, b) => a + b, 0), money)}`);
  }
  for (const m of text.matchAll(/(\$?\d[\d,]*(?:\.\d+)?)\s+(plus|minus|times|divided by|multiplied by)\s+(\$?\d[\d,]*(?:\.\d+)?)/gi)) {
    const v = evaluate(m[0]);
    if (v !== null) add(`${m[0].replace(/\s+/g, ' ')} = ${fmt(v, money)}`);
  }
  // Symbols: 12*8.5, (4200-350)/7. Dates like 12/18 and ranges like 8-10 are not sums.
  for (const m of text.matchAll(/[(\d$][\d$,.\s+\-*/^()%x×÷]*[\d)%]/g)) {
    const raw = m[0].trim();
    if (!/[+*/^×÷x]|\s-\s|\)-|-\(/.test(raw)) continue;
    if (/^\d{1,2}\s*[/-]\s*\d{1,4}(\s*[/-]\s*\d{1,4})?$/.test(raw)) continue;
    if (!/\d.*[+\-*/^×÷x].*\d/.test(raw)) continue;
    const v = evaluate(raw);
    if (v !== null) add(`${raw.replace(/\s+/g, ' ')} = ${fmt(v, money)}`);
  }
  return out;
}

/** A short exact answer when the whole message is just a sum. Null otherwise (the model answers). */
export function mathDirect(message) {
  const text = String(message ?? '').trim().replace(/[?.!]+$/, '');
  if (text.length > 120) return null;
  if (!/^(?:what(?:'s| is)|whats|calculate|calc|compute|how much is|work out|figure out)\b/i.test(text)) return null;
  const lines = verifiedMath(text);
  if (lines.length !== 1) return null;
  // Only when the sum is the whole question (no business context to talk about).
  const stripped = text.replace(/^(?:what(?:'s| is)|whats|calculate|calc|compute|how much is|work out|figure out)\s*/i, '');
  if (/[a-z]{6,}/i.test(stripped.replace(/percent|divided|multiplied/gi, ''))) return null;
  const [line] = lines;
  return line.includes(' = ') ? line.replace(' = ', ' is ') + '.' : null;
}

export const CALCULATE_TOOL = {
  type: 'function',
  function: {
    name: 'calculate',
    description: 'Exactly evaluate an arithmetic expression (+ - * / ^ parentheses and %). Use it for any sum, budget total, percentage or margin instead of working it out yourself.',
    parameters: { type: 'object', properties: { expression: { type: 'string', description: 'e.g. (4200 - 350) / 7 or 15% * 4200' } }, required: ['expression'] },
  },
};

export function runCalculate(args) {
  const v = evaluate(args?.expression);
  return v === null ? 'I could not evaluate that expression.' : String(Math.round(v * 1e6) / 1e6);
}

/** The verified-math block added to her instructions. Empty when there is none. */
export function mathBlock(message) {
  const lines = verifiedMath(message);
  return lines.length
    ? `Verified maths (worked out exactly by the server; use these numbers as they are, never redo them):\n${lines.map(l => `- ${l}`).join('\n')}`
    : '';
}
