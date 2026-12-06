const { seriesKey, formatNum } = require('./volumeParser');

function coveredVolumes(book) {
  const start = book.volumeNumber;
  if (start === null || start === undefined || Number.isNaN(Number(start))) return [];
  const s = Math.floor(Number(start));
  const endRaw = book.volumeEndNumber;
  if (endRaw !== null && endRaw !== undefined && Number(endRaw) > s) {
    const e = Math.floor(Number(endRaw));
    const arr = [];
    for (let i = s; i <= e; i++) arr.push(i);
    return arr;
  }
  return [s];
}

function analyze(books, seriesMetaList = []) {
  const metaMap = new Map();
  for (const m of seriesMetaList || []) {
    metaMap.set(m.seriesKey, m);
  }

  const buckets = new Map();
  for (const book of books || []) {
    const rawSeries = String(book.seriesName || '').trim();
    if (!rawSeries) continue;
    const key = seriesKey(rawSeries);
    if (!key) continue;
    if (!buckets.has(key)) buckets.set(key, []);
    buckets.get(key).push(book);
  }

  const groups = [];

  for (const [key, list] of buckets.entries()) {
    const meta = metaMap.get(key) || null;
    const displayName = (meta && meta.displayName) ? meta.displayName : mostFrequentSeriesName(list);

    const ownedSet = new Set();
    let maxOwned = 0;
    let totalCopies = 0;

    for (const b of list) {
      totalCopies += Math.max(1, Number(b.quantity) || 1);
      for (const v of coveredVolumes(b)) {
        if (v >= 0) {
          ownedSet.add(v);
          if (v > maxOwned) maxOwned = v;
        }
      }
    }

    const expectedTotal = meta && meta.expectedTotalVolumes ? Number(meta.expectedTotalVolumes) : null;
    const upperBound = Math.max(maxOwned, expectedTotal || 0);

    const missingGapVolumes = [];
    if (maxOwned >= 1) {
      const startCheck = ownedSet.has(0) ? 0 : 1;
      for (let v = startCheck; v < maxOwned; v++) {
        if (!ownedSet.has(v)) {
          missingGapVolumes.push(v);
        }
      }
    }

    const missingFollowUpVolumes = [];
    if (expectedTotal && expectedTotal > maxOwned) {
      for (let v = maxOwned + 1; v <= expectedTotal; v++) {
        if (!ownedSet.has(v)) {
          missingFollowUpVolumes.push(v);
        }
      }
    }

    const sortedBooks = [...list].sort((a, b) => {
      const va = a.volumeNumber ?? Number.MAX_SAFE_INTEGER;
      const vb = b.volumeNumber ?? Number.MAX_SAFE_INTEGER;
      if (va !== vb) return va - vb;
      return String(a.title || '').localeCompare(String(b.title || ''), 'de');
    });

    const primaryAuthor = dominantString(sortedBooks.map((b) => b.authors));
    const dominantCategoryID = dominantString(sortedBooks.map((b) => b.categoryID)) || 'sonstiges';
    const coverBook = sortedBooks.find((b) => b.coverFilename) || sortedBooks[0] || null;
    const allMissingVolumes = [...missingGapVolumes, ...missingFollowUpVolumes].sort((a, b) => a - b);

    const completionTarget = expectedTotal || maxOwned;
    let completionRatio = 1;
    if (completionTarget > 0) {
      const ownedPositive = Array.from(ownedSet).filter((v) => v >= 1 && v <= completionTarget).length;
      completionRatio = Math.min(1, ownedPositive / completionTarget);
    }

    groups.push({
      id: key,
      name: displayName,
      books: sortedBooks,
      ownedVolumes: Array.from(ownedSet).sort((a, b) => a - b),
      missingGapVolumes,
      missingFollowUpVolumes,
      allMissingVolumes,
      hasMissingVolumes: allMissingVolumes.length > 0,
      highestOwnedVolume: maxOwned,
      expectedTotalVolumes: expectedTotal,
      upperBound,
      totalCopies,
      primaryAuthor,
      dominantCategoryID,
      coverFilename: coverBook ? coverBook.coverFilename : '',
      isCompletedSeries: Boolean(meta && meta.isCompletedSeries),
      notes: (meta && meta.notes) || '',
      completionRatio
    });
  }

  return groups.sort((a, b) => {
    if (a.hasMissingVolumes !== b.hasMissingVolumes) return a.hasMissingVolumes ? -1 : 1;
    return a.name.localeCompare(b.name, 'de');
  });
}

function mostFrequentSeriesName(books) {
  const counts = new Map();
  for (const b of books) {
    const s = String(b.seriesName || '').trim();
    if (!s) continue;
    counts.set(s, (counts.get(s) || 0) + 1);
  }
  let best = books[0]?.seriesName || '';
  let bestCount = -1;
  for (const [name, c] of counts.entries()) {
    if (c > bestCount) {
      bestCount = c;
      best = name;
    }
  }
  return best;
}

function dominantString(values) {
  const counts = new Map();
  for (const raw of values) {
    const v = String(raw || '').trim();
    if (!v) continue;
    counts.set(v, (counts.get(v) || 0) + 1);
  }
  let best = '';
  let bestCount = 0;
  for (const [val, c] of counts.entries()) {
    if (c > bestCount) {
      bestCount = c;
      best = val;
    }
  }
  return best;
}

function formatBookVolume(book) {
  const start = book.volumeNumber;
  if (start === null || start === undefined) return null;
  const end = book.volumeEndNumber;
  if (end !== null && end !== undefined && end > start) {
    return `${formatNum(start)}–${formatNum(end)}`;
  }
  return formatNum(start);
}

module.exports = {
  analyze,
  coveredVolumes,
  formatBookVolume
};
