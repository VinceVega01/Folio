function isValidISBN13(code) {
  if (!/^\d{13}$/.test(code)) return false;
  let sum = 0;
  for (let i = 0; i < 12; i++) {
    const d = Number(code[i]);
    sum += i % 2 === 0 ? d : d * 3;
  }
  const check = (10 - (sum % 10)) % 10;
  return check === Number(code[12]);
}

function isValidISBN10(code) {
  if (!/^\d{9}[\dX]$/.test(code)) return false;
  let sum = 0;
  for (let i = 0; i < 10; i++) {
    const val = code[i] === 'X' ? 10 : Number(code[i]);
    sum += val * (10 - i);
  }
  return sum % 11 === 0;
}

function isbn10To13(isbn10) {
  if (!/^\d{9}[\dX]$/.test(isbn10)) return null;
  const base = '978' + isbn10.slice(0, 9);
  let sum = 0;
  for (let i = 0; i < 12; i++) {
    const d = Number(base[i]);
    sum += i % 2 === 0 ? d : d * 3;
  }
  const check = (10 - (sum % 10)) % 10;
  return base + String(check);
}

function normalize(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const cleaned = raw
    .trim()
    .toUpperCase()
    .replace(/[\s\-_]/g, '')
    .replace(/^ISBN(?:-?1[03])?:?/i, '');

  if (cleaned.length === 13 && isValidISBN13(cleaned)) {
    return cleaned;
  }
  if (cleaned.length === 10 && isValidISBN10(cleaned)) {
    return isbn10To13(cleaned);
  }
  return null;
}

function extractISBNs(text) {
  if (!text || typeof text !== 'string') return [];
  const tokens = text.split(/[\r\n,;|\t ]+/);
  const seen = new Set();
  const result = [];
  for (const token of tokens) {
    const norm = normalize(token);
    if (norm && !seen.has(norm)) {
      seen.add(norm);
      result.push(norm);
    }
  }
  return result;
}

function formatDisplay(isbn) {
  if (!isbn || isbn.length !== 13) return isbn || '';
  return `${isbn.slice(0, 3)}-${isbn.slice(3, 4)}-${isbn.slice(4, 8)}-${isbn.slice(8, 12)}-${isbn.slice(12)}`;
}

module.exports = {
  normalize,
  isValidISBN13,
  isValidISBN10,
  isbn10To13,
  extractISBNs,
  formatDisplay
};
