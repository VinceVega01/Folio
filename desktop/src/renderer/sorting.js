((root, factory) => {
  const api = factory();
  if (typeof module === 'object' && module.exports) {
    module.exports = api;
  }
  if (root) {
    root.FolioSorting = api;
  }
})(typeof window !== 'undefined' ? window : globalThis, () => {
  const BOOK_SORT_OPTIONS = [
    { id: 'seriesAndVolume', label: 'Reihe & Band', defaultDir: 'asc' },
    { id: 'title', label: 'Titel', defaultDir: 'asc' },
    { id: 'author', label: 'Autor', defaultDir: 'asc' },
    { id: 'addedAt', label: 'Zuletzt hinzugefügt', defaultDir: 'desc' },
    { id: 'updatedAt', label: 'Zuletzt bearbeitet', defaultDir: 'desc' },
    { id: 'publishedYear', label: 'Erscheinungsjahr', defaultDir: 'desc' },
    { id: 'publisher', label: 'Verlag', defaultDir: 'asc' },
    { id: 'pageCount', label: 'Seitenanzahl', defaultDir: 'desc' },
    { id: 'favorites', label: 'Favoriten', defaultDir: 'desc' },
    { id: 'category', label: 'Buchtyp / Kategorie', defaultDir: 'asc' },
    { id: 'quantity', label: 'Exemplare', defaultDir: 'desc' },
    { id: 'language', label: 'Sprache', defaultDir: 'asc' }
  ];

  const SERIES_SORT_OPTIONS = [
    { id: 'name', label: 'Name', defaultDir: 'asc' },
    { id: 'ownedCount', label: 'Bände im Besitz', defaultDir: 'desc' },
    { id: 'missingCount', label: 'Fehlende Bände', defaultDir: 'desc' },
    { id: 'completion', label: 'Vollständigkeit', defaultDir: 'desc' },
    { id: 'recentlyAdded', label: 'Zuletzt ergänzt', defaultDir: 'desc' },
    { id: 'author', label: 'Autor', defaultDir: 'asc' },
    { id: 'category', label: 'Buchtyp / Kategorie', defaultDir: 'asc' }
  ];

  const LEGACY_BOOK_SORT_MAP = {
    titleAsc: 'title',
    authorAsc: 'author',
    addedDesc: 'addedAt',
    typeAsc: 'category',
    yearDesc: 'publishedYear',
    'Reihe & Band': 'seriesAndVolume',
    'Titel (A–Z)': 'title',
    'Autor (A–Z)': 'author',
    'Zuletzt gescannt': 'addedAt',
    'Buchtyp': 'category',
    'Erscheinungsjahr': 'publishedYear'
  };

  function normalizeBookSortOption(raw) {
    const val = String(raw || '').trim();
    if (BOOK_SORT_OPTIONS.some((o) => o.id === val)) return val;
    if (LEGACY_BOOK_SORT_MAP[val]) return LEGACY_BOOK_SORT_MAP[val];
    return 'seriesAndVolume';
  }

  function normalizeSeriesSortOption(raw) {
    const val = String(raw || '').trim();
    if (SERIES_SORT_OPTIONS.some((o) => o.id === val)) return val;
    return 'name';
  }

  function normalizeDirection(raw, fallback = 'asc') {
    if (raw === 'asc' || raw === 'desc') return raw;
    return fallback === 'desc' ? 'desc' : 'asc';
  }

  function defaultDirectionForBookSort(opt) {
    const found = BOOK_SORT_OPTIONS.find((o) => o.id === normalizeBookSortOption(opt));
    return found ? found.defaultDir : 'asc';
  }

  function defaultDirectionForSeriesSort(opt) {
    const found = SERIES_SORT_OPTIONS.find((o) => o.id === normalizeSeriesSortOption(opt));
    return found ? found.defaultDir : 'asc';
  }

  function directionLabelForBookSort(opt, dir) {
    const norm = normalizeBookSortOption(opt);
    const d = normalizeDirection(dir, defaultDirectionForBookSort(norm));
    if (norm === 'addedAt' || norm === 'updatedAt' || norm === 'publishedYear') {
      return d === 'desc' ? 'Neueste zuerst' : 'Älteste zuerst';
    }
    if (norm === 'pageCount' || norm === 'quantity') {
      return d === 'desc' ? 'Meiste zuerst' : 'Wenigste zuerst';
    }
    if (norm === 'favorites') {
      return d === 'desc' ? 'Favoriten zuerst' : 'Favoriten zuletzt';
    }
    return d === 'asc' ? 'A–Z' : 'Z–A';
  }

  function directionLabelForSeriesSort(opt, dir) {
    const norm = normalizeSeriesSortOption(opt);
    const d = normalizeDirection(dir, defaultDirectionForSeriesSort(norm));
    if (norm === 'ownedCount' || norm === 'missingCount') {
      return d === 'desc' ? 'Meiste zuerst' : 'Wenigste zuerst';
    }
    if (norm === 'completion') {
      return d === 'desc' ? 'Höchste zuerst' : 'Niedrigste zuerst';
    }
    if (norm === 'recentlyAdded') {
      return d === 'desc' ? 'Neueste zuerst' : 'Älteste zuerst';
    }
    return d === 'asc' ? 'A–Z' : 'Z–A';
  }

  function compareStrings(lhs, rhs, dir, emptyLast) {
    const a = String(lhs || '').trim();
    const b = String(rhs || '').trim();
    if (emptyLast) {
      if (!a && !b) return 0;
      if (!a) return 1;
      if (!b) return -1;
    }
    const cmp = a.localeCompare(b, 'de', { sensitivity: 'base' });
    if (cmp === 0) return 0;
    return dir === 'asc' ? cmp : -cmp;
  }

  function compareOptionalNum(lhs, rhs, dir) {
    const hasA = lhs !== null && lhs !== undefined && !Number.isNaN(lhs);
    const hasB = rhs !== null && rhs !== undefined && !Number.isNaN(rhs);
    if (!hasA && !hasB) return 0;
    if (!hasA) return 1;
    if (!hasB) return -1;
    if (lhs === rhs) return 0;
    return dir === 'asc' ? (lhs < rhs ? -1 : 1) : (lhs > rhs ? -1 : 1);
  }

  function parseTimestamp(raw) {
    if (typeof raw === 'number' && Number.isFinite(raw)) return raw;
    const ms = Date.parse(raw || '');
    return Number.isFinite(ms) ? ms : 0;
  }

  function validYear(raw) {
    const y = parseInt(String(raw || '').trim(), 10);
    return Number.isFinite(y) && y > 0 ? y : null;
  }

  function compareTitleTieBreak(a, b) {
    const cmp = String(a.title || '').localeCompare(String(b.title || ''), 'de', { sensitivity: 'base' });
    if (cmp !== 0) return cmp;
    return String(a.id || '').localeCompare(String(b.id || ''));
  }

  function compareSeriesAndVolume(a, b, dir) {
    const aSeries = String(a.seriesName || '').trim();
    const bSeries = String(b.seriesName || '').trim();
    const aKey = aSeries || String(a.title || '').trim();
    const bKey = bSeries || String(b.title || '').trim();
    const keyCmp = compareStrings(aKey, bKey, dir, false);
    if (keyCmp !== 0) return keyCmp;

    const hasVA = a.volumeNumber !== null && a.volumeNumber !== undefined && Number.isFinite(Number(a.volumeNumber));
    const hasVB = b.volumeNumber !== null && b.volumeNumber !== undefined && Number.isFinite(Number(b.volumeNumber));
    if (hasVA && hasVB) {
      const va = Number(a.volumeNumber);
      const vb = Number(b.volumeNumber);
      if (Math.abs(va - vb) > 0.001) {
        return dir === 'asc' ? (va < vb ? -1 : 1) : (va > vb ? -1 : 1);
      }
    } else if (hasVA !== hasVB) {
      return hasVA ? -1 : 1;
    }
    return compareTitleTieBreak(a, b);
  }

  function sortBooks(books, option = 'seriesAndVolume', direction = null, categoryMap = {}) {
    const opt = normalizeBookSortOption(option);
    const dir = normalizeDirection(direction, defaultDirectionForBookSort(opt));
    return [...(books || [])].sort((a, b) => {
      switch (opt) {
        case 'seriesAndVolume':
          return compareSeriesAndVolume(a, b, dir);

        case 'title': {
          const cmp = compareStrings(a.title, b.title, dir, false);
          return cmp !== 0 ? cmp : compareSeriesAndVolume(a, b, 'asc');
        }

        case 'author': {
          const cmp = compareStrings(a.authors, b.authors, dir, true);
          return cmp !== 0 ? cmp : compareSeriesAndVolume(a, b, 'asc');
        }

        case 'addedAt': {
          const ta = parseTimestamp(a.addedAt);
          const tb = parseTimestamp(b.addedAt);
          if (Math.abs(ta - tb) > 0.5) {
            return dir === 'asc' ? (ta - tb) : (tb - ta);
          }
          return compareTitleTieBreak(a, b);
        }

        case 'updatedAt': {
          const ta = parseTimestamp(a.updatedAt);
          const tb = parseTimestamp(b.updatedAt);
          if (Math.abs(ta - tb) > 0.5) {
            return dir === 'asc' ? (ta - tb) : (tb - ta);
          }
          return compareTitleTieBreak(a, b);
        }

        case 'publishedYear': {
          const cmp = compareOptionalNum(validYear(a.publishedYear), validYear(b.publishedYear), dir);
          return cmp !== 0 ? cmp : compareTitleTieBreak(a, b);
        }

        case 'publisher': {
          const cmp = compareStrings(a.publisher, b.publisher, dir, true);
          return cmp !== 0 ? cmp : compareSeriesAndVolume(a, b, 'asc');
        }

        case 'pageCount': {
          const pa = Number(a.pageCount) > 0 ? Number(a.pageCount) : null;
          const pb = Number(b.pageCount) > 0 ? Number(b.pageCount) : null;
          const cmp = compareOptionalNum(pa, pb, dir);
          return cmp !== 0 ? cmp : compareTitleTieBreak(a, b);
        }

        case 'favorites': {
          const fa = Boolean(a.isFavorite);
          const fb = Boolean(b.isFavorite);
          if (fa !== fb) {
            return dir === 'desc' ? (fa ? -1 : 1) : (fa ? 1 : -1);
          }
          return compareSeriesAndVolume(a, b, 'asc');
        }

        case 'category': {
          const ca = categoryMap[a.categoryID]?.name || a.bookType || a.categoryID || '';
          const cb = categoryMap[b.categoryID]?.name || b.bookType || b.categoryID || '';
          const cmp = compareStrings(ca, cb, dir, false);
          return cmp !== 0 ? cmp : compareSeriesAndVolume(a, b, 'asc');
        }

        case 'quantity': {
          const qa = Number(a.quantity) || 1;
          const qb = Number(b.quantity) || 1;
          if (qa !== qb) return dir === 'asc' ? (qa - qb) : (qb - qa);
          return compareTitleTieBreak(a, b);
        }

        case 'language': {
          const cmp = compareStrings(a.language, b.language, dir, true);
          return cmp !== 0 ? cmp : compareSeriesAndVolume(a, b, 'asc');
        }

        default:
          return compareSeriesAndVolume(a, b, dir);
      }
    });
  }

  function seriesLatestAddedAt(group) {
    if (group.latestAddedAt !== undefined && group.latestAddedAt !== null) {
      return parseTimestamp(group.latestAddedAt);
    }
    let best = 0;
    for (const b of group.books || []) {
      const t = parseTimestamp(b.addedAt);
      if (t > best) best = t;
    }
    return best;
  }

  function seriesOwnedCount(group) {
    const ownedLen = Array.isArray(group.ownedVolumes) ? group.ownedVolumes.length : 0;
    const booksLen = Array.isArray(group.books) ? group.books.length : 0;
    return Math.max(ownedLen, booksLen);
  }

  function compareSeriesNameTieBreak(a, b) {
    const cmp = String(a.name || '').localeCompare(String(b.name || ''), 'de', { sensitivity: 'base' });
    if (cmp !== 0) return cmp;
    return String(a.id || a.key || '').localeCompare(String(b.id || b.key || ''));
  }

  function sortSeriesGroups(groups, option = 'name', direction = null, categoryMap = {}) {
    const opt = normalizeSeriesSortOption(option);
    const dir = normalizeDirection(direction, defaultDirectionForSeriesSort(opt));
    return [...(groups || [])].sort((a, b) => {
      switch (opt) {
        case 'name': {
          const cmp = compareStrings(a.name, b.name, dir, false);
          return cmp !== 0 ? cmp : compareSeriesNameTieBreak(a, b);
        }

        case 'ownedCount': {
          const oa = seriesOwnedCount(a);
          const ob = seriesOwnedCount(b);
          if (oa !== ob) return dir === 'asc' ? (oa - ob) : (ob - oa);
          return compareSeriesNameTieBreak(a, b);
        }

        case 'missingCount': {
          const ma = Array.isArray(a.allMissingVolumes) ? a.allMissingVolumes.length : 0;
          const mb = Array.isArray(b.allMissingVolumes) ? b.allMissingVolumes.length : 0;
          if (ma !== mb) return dir === 'asc' ? (ma - mb) : (mb - ma);
          const ga = Array.isArray(a.missingGapVolumes) ? a.missingGapVolumes.length : 0;
          const gb = Array.isArray(b.missingGapVolumes) ? b.missingGapVolumes.length : 0;
          if (ga !== gb) return dir === 'asc' ? (ga - gb) : (gb - ga);
          return compareSeriesNameTieBreak(a, b);
        }

        case 'completion': {
          const pa = Number(a.completionRatio ?? 1);
          const pb = Number(b.completionRatio ?? 1);
          if (Math.abs(pa - pb) > 0.0001) {
            return dir === 'asc' ? (pa - pb) : (pb - pa);
          }
          const oa = seriesOwnedCount(a);
          const ob = seriesOwnedCount(b);
          if (oa !== ob) return ob - oa;
          return compareSeriesNameTieBreak(a, b);
        }

        case 'recentlyAdded': {
          const ta = seriesLatestAddedAt(a);
          const tb = seriesLatestAddedAt(b);
          if (Math.abs(ta - tb) > 0.5) {
            return dir === 'asc' ? (ta - tb) : (tb - ta);
          }
          return compareSeriesNameTieBreak(a, b);
        }

        case 'author': {
          const cmp = compareStrings(a.primaryAuthor, b.primaryAuthor, dir, true);
          return cmp !== 0 ? cmp : compareSeriesNameTieBreak(a, b);
        }

        case 'category': {
          const ca = categoryMap[a.dominantCategoryID]?.name || a.dominantCategoryID || '';
          const cb = categoryMap[b.dominantCategoryID]?.name || b.dominantCategoryID || '';
          const cmp = compareStrings(ca, cb, dir, false);
          return cmp !== 0 ? cmp : compareSeriesNameTieBreak(a, b);
        }

        default:
          return compareSeriesNameTieBreak(a, b);
      }
    });
  }

  return {
    BOOK_SORT_OPTIONS,
    SERIES_SORT_OPTIONS,
    normalizeBookSortOption,
    normalizeSeriesSortOption,
    normalizeDirection,
    defaultDirectionForBookSort,
    defaultDirectionForSeriesSort,
    directionLabelForBookSort,
    directionLabelForSeriesSort,
    sortBooks,
    sortSeriesGroups
  };
});
