function isValidEAN13(code) {
  if (!/^\d{13}$/.test(code)) return false;
  let sum = 0;
  for (let i = 0; i < 12; i++) {
    const d = Number(code[i]);
    sum += i % 2 === 0 ? d : d * 3;
  }
  const check = (10 - (sum % 10)) % 10;
  return check === Number(code[12]);
}

function isValidISBN13(code) {
  if (!/^(978|979)\d{10}$/.test(code)) return false;
  return isValidEAN13(code);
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
  let trimmed = raw
    .trim()
    .replace(/^(?:ISBN|EAN)(?:[-\sß–—−]*1[03])?\s*:?\s*/i, '');
  if (!trimmed) return null;

  let cleaned = trimmed.toUpperCase().replace(/[^0-9X]/g, '');

  // Handle ISBN-13 with 5-digit or 2-digit EAN price add-on
  if ((cleaned.length === 18 || cleaned.length === 15) && /^(978|979)/.test(cleaned)) {
    const prefix13 = cleaned.slice(0, 13);
    if (isValidISBN13(prefix13)) {
      cleaned = prefix13;
    }
  }

  if (cleaned.length === 13 && /^\d{13}$/.test(cleaned)) {
    if (isValidISBN13(cleaned) || isValidEAN13(cleaned)) {
      return cleaned;
    }
    return null;
  }
  if (cleaned.length === 10 && isValidISBN10(cleaned)) {
    return isbn10To13(cleaned);
  }
  return null;
}

function extractISBNs(text) {
  if (!text || typeof text !== 'string') return [];
  const tokens = text.split(/[\r\n,;|\t]+/);
  const seen = new Set();
  const result = [];
  const embeddedRegex = /(?:ISBN(?:[-\sß–—−]*1[03])?\s*:?\s*)?(?:97[89][-\sß–—−/_]?)?(?:\d[-\sß–—−/_]?){9}[\dXx]/g;

  for (const token of tokens) {
    const norm = normalize(token);
    if (norm) {
      if (!seen.has(norm)) {
        seen.add(norm);
        result.push(norm);
      }
      continue;
    }
    const matches = token.match(embeddedRegex);
    if (matches) {
      for (const candidate of matches) {
        const candidateNorm = normalize(candidate);
        if (candidateNorm && !seen.has(candidateNorm)) {
          seen.add(candidateNorm);
          result.push(candidateNorm);
        }
      }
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
