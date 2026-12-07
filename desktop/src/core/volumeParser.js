function seriesKey(name) {
  if (!name || typeof name !== 'string') return '';
  const folded = name
    .trim()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
  return folded
    .replace(/[^a-z0-9\s]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function cleanWhitespace(text) {
  return String(text || '')
    .replace(/\s+/g, ' ')
    .trim();
}

function romanToInt(roman) {
  const map = { I: 1, V: 5, X: 10 };
  let total = 0;
  let prev = 0;
  const chars = String(roman || '').toUpperCase().split('').reverse();
  for (const ch of chars) {
    const val = map[ch];
    if (!val) return null;
    if (val < prev) total -= val;
    else {
      total += val;
      prev = val;
    }
  }
  return total > 0 && total <= 30 ? total : null;
}

function parseVolumeString(raw) {
  const text = String(raw || '').trim();
  if (!text) return null;

  // 1. Range pattern: e.g. "1-3", "01–02", "Band 1 - 3", "1/2"
  const rangeRegex = /(?:^|[\s,(:\-])(?:band|bd\.?|vol\.?|volume|teil|t\.?|buch|staffel|sammelband|doppelband|nr\.?|no\.?|#)?\s*0*(\d{1,3})\s*(?:[-–—/]|bis)\s*0*(\d{1,3})\b/i;
  const rangeMatch = text.match(rangeRegex);
  if (rangeMatch) {
    const s = Number(rangeMatch[1]);
    const e = Number(rangeMatch[2]);
    if (!Number.isNaN(s) && !Number.isNaN(e) && e > s && e - s <= 20) {
      return { start: s, end: e };
    }
  }

  // 2. Single decimal or integer number: e.g. "1.", "Band 12", "13.5", "04", "Vol. 3"
  const singleRegex = /(?:^|[\s,(:\-])(?:band|bd\.?|vol\.?|volume|teil|t\.?|buch|nr\.?|no\.?|#)?\s*0*(\d{1,3}(?:[.,]5)?)(?:\.|\b)/i;
  const singleMatch = text.match(singleRegex);
  if (singleMatch) {
    const num = Number(singleMatch[1].replace(',', '.'));
    if (!Number.isNaN(num) && num <= 500) {
      return { start: num, end: null };
    }
  }

  // 3. Roman numerals: "Band II", "Teil IV"
  const romanRegex = /(?:^|\s)(?:band|bd\.?|vol\.?|teil|buch)\s+([IVX]{1,5})\b/i;
  const romanMatch = text.match(romanRegex);
  if (romanMatch) {
    const val = romanToInt(romanMatch[1]);
    if (val !== null) {
      return { start: val, end: null };
    }
  }

  return null;
}

function cleanSeriesName(raw) {
  let s = cleanWhitespace(raw);
  s = s.replace(/\s*[:;\-–—,/]\s*$/, '');
  s = s.replace(/\((?:manga|light novel|roman|comic|taschenbuch|sammelband|edition)\)$/i, '');
  return cleanWhitespace(s);
}

function parseVolumeFromTitle(title) {
  const cleanTitle = cleanWhitespace(title);
  if (!cleanTitle) return null;

  // Explicit labeled range at or near end: "Attack on Titan - Sammelband 1-3"
  const labeledRangeRegex = /^(.+?)\s*(?:[-–—:,/]|(?=\b(?:band|bd|vol|volume|teil|sammelband|doppelband)\b))\s*(?:band|bd\.?|vol\.?|volume|teil|sammelband|doppelband|nr\.?|#)\s*0*(\d{1,3})\s*(?:[-–—/]|bis)\s*0*(\d{1,3})\b(.*)$/i;
  let m = cleanTitle.match(labeledRangeRegex);
  if (m) {
    const s = Number(m[2]);
    const e = Number(m[3]);
    if (e > s && e - s <= 20) {
      const series = cleanSeriesName(m[1]);
      if (series) {
        return { seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: cleanTitle };
      }
    }
  }

  // Explicit labeled single volume: "One Piece, Band 104", "Naruto Bd. 03"
  const labeledSingleRegex = /^(.+?)\s*(?:[-–—:,/]|(?=\b(?:band|bd|vol|volume|teil|buch|nr)\b))\s*(?:band|bd\.?|vol\.?|volume|teil|buch|nr\.?|no\.?|#)\s*0*(\d{1,3}(?:[.,]5)?)\b(.*)$/i;
  m = cleanTitle.match(labeledSingleRegex);
  if (m) {
    const v = Number(m[2].replace(',', '.'));
    if (!Number.isNaN(v) && v <= 500) {
      const series = cleanSeriesName(m[1]);
      if (series) {
        return { seriesName: series, volumeStart: v, volumeEnd: null, cleanedTitle: cleanTitle };
      }
    }
  }

  // Parenthetical series + number at end: "Der Stein der Weisen (Harry Potter 1)"
  const parenSeriesRegex = /\(([^()]{2,60}?)\s+(?:band|bd\.?|vol\.?|teil|#)?\s*0*(\d{1,3}(?:[.,]5)?)\s*\)$/i;
  m = cleanTitle.match(parenSeriesRegex);
  if (m) {
    const v = Number(m[2].replace(',', '.'));
    const series = cleanSeriesName(m[1]);
    if (
      series &&
      !/^(?:band|bd\.?|vol\.?|volume|teil|nr\.?|no\.?|#)$/i.test(series) &&
      !Number.isNaN(v) &&
      v <= 500
    ) {
      return { seriesName: series, volumeStart: v, volumeEnd: null, cleanedTitle: cleanTitle };
    }
  }

  // Parenthetical trailing range: "Naruto (1-3)", "Naruto (Band 1-3)"
  const parenRangeRegex = /^(.{2,}?)\s*\(\s*(?:(?:band|bd\.?|vol\.?|volume|teil|nr\.?|#)\s*)?0*(\d{1,3})\s*[-–—/]\s*0*(\d{1,3})\s*\)$/i;
  m = cleanTitle.match(parenRangeRegex);
  if (m) {
    const s = Number(m[2]);
    const e = Number(m[3]);
    const series = cleanSeriesName(m[1]);
    if (series && !Number.isNaN(s) && !Number.isNaN(e) && e > s && e - s <= 20 && s <= 200) {
      return { seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: cleanTitle };
    }
  }

  // Parenthetical trailing single volume: "Horimiya (14)", "Horimiya (Band 14)"
  const parenSingleRegex = /^(.{2,}?)\s*\(\s*(?:(?:band|bd\.?|vol\.?|volume|teil|nr\.?|#)\s*)?0*(\d{1,3}(?:[.,]5)?)\s*\)$/i;
  m = cleanTitle.match(parenSingleRegex);
  if (m) {
    const num = Number(m[2].replace(',', '.'));
    const series = cleanSeriesName(m[1]);
    if (
      series &&
      !/^\d+$/.test(series) &&
      !Number.isNaN(num) &&
      num >= 0 &&
      num <= 250 &&
      !['top', 'die', 'der', 'das', 'ein', 'eine', 'jahr', 'tag', 'kapitel'].includes(series.toLowerCase())
    ) {
      return { seriesName: series, volumeStart: num, volumeEnd: null, cleanedTitle: cleanTitle };
    }
  }

  // Trailing range without keyword: "Dragon Ball 1-3"
  const trailingRangeRegex = /^(.+?)\s+0*(\d{1,3})\s*[-–—/]\s*0*(\d{1,3})\s*$/;
  m = cleanTitle.match(trailingRangeRegex);
  if (m) {
    const s = Number(m[2]);
    const e = Number(m[3]);
    if (e > s && e - s <= 20) {
      const series = cleanSeriesName(m[1]);
      if (series) {
        return { seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: cleanTitle };
      }
    }
  }

  // Trailing number at end of title: "Chainsaw Man 12", "Jujutsu Kaisen 0", "Spy x Family 11"
  // Guard against years like 1984 or 2024 by keeping <= 300
  const trailingNumRegex = /^(.{2,}?)\s*(?:[-–—:,]\s*)?#?0*(\d{1,3}(?:[.,]5)?)\s*$/;
  m = cleanTitle.match(trailingNumRegex);
  if (m) {
    const num = Number(m[2].replace(',', '.'));
    if (!Number.isNaN(num) && num <= 300) {
      const series = cleanSeriesName(m[1]);
      if (series) {
        return { seriesName: series, volumeStart: num, volumeEnd: null, cleanedTitle: cleanTitle };
      }
    }
  }

  // Trailing roman numeral: "Dune II"
  const trailingRomanRegex = /^(.{3,}?)\s+(?:band|teil|bd\.?)?\s*([IVX]{1,4})\s*$/i;
  m = cleanTitle.match(trailingRomanRegex);
  if (m) {
    const val = romanToInt(m[2]);
    if (val !== null) {
      const series = cleanSeriesName(m[1]);
      if (series) {
        return { seriesName: series, volumeStart: val, volumeEnd: null, cleanedTitle: cleanTitle };
      }
    }
  }

  return null;
}

function parse({ title = '', subtitle = '', explicitSeries = null, explicitVolume = null } = {}) {
  const cleanTitle = cleanWhitespace(title);
  const cleanSub = cleanWhitespace(subtitle);

  if (explicitSeries && explicitSeries.trim()) {
    const cleanedSeries = cleanSeriesName(explicitSeries);
    if (explicitVolume) {
      const parsed = parseVolumeString(explicitVolume);
      if (parsed) {
        return {
          seriesName: cleanedSeries,
          volumeStart: parsed.start,
          volumeEnd: parsed.end,
          cleanedTitle: cleanTitle
        };
      }
    }
    const fromTitle = parseVolumeFromTitle(cleanTitle);
    if (fromTitle && fromTitle.seriesName) {
      return {
        seriesName: cleanedSeries,
        volumeStart: fromTitle.volumeStart,
        volumeEnd: fromTitle.volumeEnd,
        cleanedTitle: cleanTitle
      };
    }
    if (cleanSub) {
      const subVol = parseVolumeString(cleanSub);
      if (subVol) {
        return {
          seriesName: cleanedSeries,
          volumeStart: subVol.start,
          volumeEnd: subVol.end,
          cleanedTitle: cleanTitle
        };
      }
    }
    return { seriesName: cleanedSeries, volumeStart: null, volumeEnd: null, cleanedTitle: cleanTitle };
  }

  const fromTitle = parseVolumeFromTitle(cleanTitle);
  if (fromTitle) return fromTitle;

  if (cleanSub) {
    const fromCombined = parseVolumeFromTitle(`${cleanTitle} : ${cleanSub}`);
    if (fromCombined) {
      return {
        seriesName: fromCombined.seriesName,
        volumeStart: fromCombined.volumeStart,
        volumeEnd: fromCombined.volumeEnd,
        cleanedTitle: cleanTitle
      };
    }
  }

  return {
    seriesName: '',
    volumeStart: null,
    volumeEnd: null,
    cleanedTitle: cleanTitle
  };
}

function formatNum(n) {
  if (n === null || n === undefined || Number.isNaN(Number(n))) return '';
  const num = Number(n);
  return Math.floor(num) === num ? String(Math.floor(num)) : String(num);
}

function formatVolume(start, end = null) {
  if (start === null || start === undefined) return '';
  if (end !== null && end !== undefined && end > start) {
    return `${formatNum(start)}–${formatNum(end)}`;
  }
  return formatNum(start);
}

module.exports = {
  seriesKey,
  parseVolumeString,
  parse,
  cleanSeriesName,
  formatVolume,
  formatNum
};
