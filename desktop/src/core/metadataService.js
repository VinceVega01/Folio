const { normalize: normalizeISBN } = require('./isbnUtils');
const { parse: parseVolume, seriesKey } = require('./volumeParser');
const { classify: classifyBook } = require('./bookClassifier');

const USER_AGENT = 'Folio-Desktop/1.0 (Experimental Book Inventory)';

function decodeXmlEntities(text) {
  return String(text || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, d) => String.fromCharCode(Number(d)))
    .replace(/&#x([0-9a-fA-F]+);/g, (_, h) => String.fromCharCode(parseInt(h, 16)));
}

function cleanSynopsisHTML(raw) {
  if (!raw) return '';
  let text = String(raw)
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/p>/gi, '\n\n')
    .replace(/<[^>]+>/g, ' ');
  text = decodeXmlEntities(text);
  text = text
    .replace(/\r\n/g, '\n')
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .replace(/[ \t]{2,}/g, ' ')
    .trim();
  return text;
}

/**
 * Lightweight MARC21-XML record extractor for DNB SRU responses.
 * Returns array of records, each record being an array of { tag, subfields: [{ code, value }] }.
 */
function parseMarcXMLRecords(xmlText) {
  if (!xmlText || typeof xmlText !== 'string') return [];
  const records = [];
  const recRegex = /<(?:[a-z0-9_]+:)?record\b[^>]*>([\s\S]*?)<\/(?:[a-z0-9_]+:)?record>/gi;
  let recMatch;

  while ((recMatch = recRegex.exec(xmlText)) !== null) {
    const recBody = recMatch[1];
    const fields = [];

    const cfRegex = /<(?:[a-z0-9_]+:)?controlfield\b[^>]*tag=["']([^"']+)["'][^>]*>([\s\S]*?)<\/(?:[a-z0-9_]+:)?controlfield>/gi;
    let cfMatch;
    while ((cfMatch = cfRegex.exec(recBody)) !== null) {
      fields.push({
        tag: cfMatch[1],
        value: decodeXmlEntities(cfMatch[2]).trim(),
        subfields: []
      });
    }

    const dfRegex = /<(?:[a-z0-9_]+:)?datafield\b[^>]*tag=["']([^"']+)["'][^>]*>([\s\S]*?)<\/(?:[a-z0-9_]+:)?datafield>/gi;
    let dfMatch;
    while ((dfMatch = dfRegex.exec(recBody)) !== null) {
      const tag = dfMatch[1];
      const dfBody = dfMatch[2];
      const subfields = [];
      const sfRegex = /<(?:[a-z0-9_]+:)?subfield\b[^>]*code=["']([^"']+)["'][^>]*>([\s\S]*?)<\/(?:[a-z0-9_]+:)?subfield>/gi;
      let sfMatch;
      while ((sfMatch = sfRegex.exec(dfBody)) !== null) {
        subfields.push({
          code: sfMatch[1],
          value: decodeXmlEntities(sfMatch[2]).trim()
        });
      }
      fields.push({ tag, subfields });
    }

    if (fields.length > 0) records.push(fields);
  }

  return records;
}

function getSubfield(fields, tag, code) {
  for (const f of fields) {
    if (f.tag !== tag) continue;
    for (const sf of f.subfields) {
      if (sf.code === code && sf.value) return sf.value;
    }
  }
  return '';
}

function getAllSubfields(fields, tag, code) {
  const out = [];
  for (const f of fields) {
    if (f.tag !== tag) continue;
    for (const sf of f.subfields) {
      if (sf.code === code && sf.value) out.push(sf.value);
    }
  }
  return out;
}

function cleanDnbTitle(raw) {
  return String(raw || '')
    .replace(/\u0098|\u009C|\u0088|\u0089/g, '')
    .replace(/^\s*@\s*/, '')
    .replace(/\s*\/\s*$/, '')
    .replace(/\s*:\s*$/, '')
    .replace(/\s+/g, ' ')
    .trim();
}

function cleanDnbAuthor(raw) {
  let s = String(raw || '').trim();
  s = s.replace(/,\s*\d{4}-(?:\d{4})?.*$/, '').trim();
  const parts = s.split(',').map((p) => p.trim()).filter(Boolean);
  if (parts.length === 2 && !s.includes(' ')) {
    return `${parts[1]} ${parts[0]}`;
  }
  if (parts.length === 2 && parts[0].split(/\s+/).length === 1) {
    return `${parts[1]} ${parts[0]}`;
  }
  return s;
}

function mapLanguageCode(raw) {
  const s = String(raw || '').trim().toLowerCase();
  if (s === 'ger' || s === 'deu' || s === 'de') return 'Deutsch';
  if (s === 'eng' || s === 'en') return 'Englisch';
  if (s === 'jpn' || s === 'ja') return 'Japanisch';
  if (s === 'fre' || s === 'fra' || s === 'fr') return 'Französisch';
  if (s === 'ita' || s === 'it') return 'Italienisch';
  if (s === 'spa' || s === 'es') return 'Spanisch';
  return raw || '';
}

function clean490Series(raw) {
  const cleaned = cleanDnbTitle(raw);
  const slashIdx = cleaned.indexOf(' / ');
  return slashIdx !== -1 ? cleaned.slice(0, slashIdx).trim() : cleaned;
}

function extractVolumeFrom020Q(raw) {
  let s = String(raw || '').trim();
  if (s.startsWith('(') && s.endsWith(')') && s.length >= 2) {
    s = s.slice(1, -1).trim();
  }
  if (!s) return null;
  const lower = s.toLowerCase();
  const rejectTerms = ['eur', 'chf', 'dm', '€', '$', 'behältnis', 'schuber', 'kassette', 'set'];
  if (rejectTerms.some((term) => lower.includes(term))) {
    return null;
  }
  const m = s.match(/^(?:(?:band|bd\.?|vol\.?|volume|teil|t\.?)\s*)?(\d{1,3}(?:\s*[-–]\s*\d{1,3})?)\.?$/i);
  if (!m) return null;
  return m[1].replace(/–/g, '-').replace(/\s+/g, '');
}

function extractVolumeForISBN(fallbackIsbn, fields) {
  const normTarget = normalizeISBN(fallbackIsbn);
  if (!normTarget) return null;
  for (const f of fields) {
    if (f.tag !== '020') continue;
    const matchesISBN = f.subfields
      .filter((s) => s.code === 'a' && s.value)
      .some((s) => normalizeISBN(s.value.split(/\s+/)[0]) === normTarget);
    if (!matchesISBN) continue;
    for (const sf of f.subfields) {
      if (sf.code !== 'q' || !sf.value) continue;
      const vol = extractVolumeFrom020Q(sf.value);
      if (vol) return vol;
    }
  }
  return null;
}

function extractPerVolume505Info(volumeNumber, fields) {
  const lineRegex = new RegExp(`^(?:(?:band|bd\\.?)\\s*)?${volumeNumber}\\s*:\\s*(.+)$`, 'i');
  for (const f of fields) {
    if (f.tag !== '505') continue;
    for (const sf of f.subfields) {
      if (sf.code !== 'a' || !sf.value) continue;
      const m = sf.value.trim().match(lineRegex);
      if (!m) continue;
      const rest = m[1].replace(/[\[\]]/g, '');
      const yearMatch = rest.match(/(19\d{2}|20\d{2})/);
      const pageMatch = rest.match(/(\d{2,4})\s*(?:Seiten|S\.|pages|p\.)/i);
      const pages = pageMatch ? Number(pageMatch[1]) : null;
      return {
        year: yearMatch ? yearMatch[1] : null,
        pageCount: pages && pages >= 10 && pages <= 5000 ? pages : null
      };
    }
  }
  return { year: null, pageCount: null };
}

function extractDnbRecordMetadata(fields, fallbackIsbn = '', sourceName = 'DNB') {
  const rawTitle = cleanDnbTitle(getSubfield(fields, '245', 'a'));
  if (!rawTitle) return null;

  const partNumber = cleanDnbTitle(getSubfield(fields, '245', 'n'));
  const partTitle = cleanDnbTitle(getSubfield(fields, '245', 'p'));
  const subtitleRaw = cleanDnbTitle(getSubfield(fields, '245', 'b'));
  const originalTitle = cleanDnbTitle(getSubfield(fields, '240', 'a') || getSubfield(fields, '730', 'a'));

  const authorMain = cleanDnbAuthor(getSubfield(fields, '100', 'a'));
  const otherAuthors = getAllSubfields(fields, '700', 'a').map(cleanDnbAuthor);
  const authors = [authorMain, ...otherAuthors].filter(Boolean).filter((v, i, a) => a.indexOf(v) === i).join(', ');

  const publisher = cleanDnbTitle(getSubfield(fields, '264', 'b') || getSubfield(fields, '260', 'b'));
  const rawYear = (getSubfield(fields, '264', 'c') || getSubfield(fields, '260', 'c')).replace(/[\[\]]/g, '');
  const yearMatch = rawYear.match(/(19\d{2}|20\d{2})/);
  let publishedYear = yearMatch ? yearMatch[1] : '';

  const extent = getSubfield(fields, '300', 'a');
  const pageMatch = extent.match(/(\d{2,5})\s*(?:Seiten|S\.|pages|p\.)/i);
  let pageCount = pageMatch ? Number(pageMatch[1]) : null;

  const langCode = getSubfield(fields, '041', 'a') || (fields.find((f) => f.tag === '008')?.value || '').slice(35, 38);
  const language = mapLanguageCode(langCode);

  const dnbGroup = getSubfield(fields, '084', 'a');
  const ddc = getSubfield(fields, '082', 'a');
  const subjects = [
    ...getAllSubfields(fields, '650', 'a'),
    ...getAllSubfields(fields, '653', 'a'),
    ...getAllSubfields(fields, '655', 'a')
  ];

  const volumeFrom020 = extractVolumeForISBN(fallbackIsbn, fields);

  // Prefer series fields with explicit $v before falling back to volume-less 490/830/800
  const getSeriesPair = (tag, titleCode) => {
    const matching = fields.filter((f) => f.tag === tag);
    const withV = matching.find((f) => f.subfields.some((s) => s.code === 'v' && cleanDnbTitle(s.value)));
    const chosen = withV || matching[0];
    if (!chosen) return { name: '', vol: '' };
    const rawName = chosen.subfields.find((s) => s.code === titleCode)?.value || '';
    const rawVol = chosen.subfields.find((s) => s.code === 'v')?.value || '';
    return {
      name: tag === '490' ? clean490Series(rawName) : cleanDnbTitle(rawName),
      vol: cleanDnbTitle(rawVol)
    };
  };

  const s830 = getSeriesPair('830', 'a');
  const s490 = getSeriesPair('490', 'a');
  const s800 = getSeriesPair('800', 't');

  let explicitSeries = '';
  let explicitVol = '';
  if (partNumber) {
    explicitSeries = rawTitle;
    explicitVol = partNumber;
  } else if (volumeFrom020) {
    explicitSeries = rawTitle;
    explicitVol = volumeFrom020;
  } else if (s830.name && s830.vol) {
    explicitSeries = s830.name;
    explicitVol = s830.vol;
  } else if (s490.name && s490.vol) {
    explicitSeries = s490.name;
    explicitVol = s490.vol;
  } else if (s800.name && s800.vol) {
    explicitSeries = s800.name;
    explicitVol = s800.vol;
  } else {
    explicitSeries = s490.name || s830.name || s800.name || '';
    explicitVol = s490.vol || s830.vol || s800.vol || '';
  }

  if (volumeFrom020) {
    const volLead = volumeFrom020.match(/^\d+/);
    if (volLead) {
      const perVol = extractPerVolume505Info(Number(volLead[0]), fields);
      if (perVol.year) publishedYear = perVol.year;
      if (pageCount === null && perVol.pageCount !== null) pageCount = perVol.pageCount;
    }
  }

  const fullTitle = [rawTitle, partNumber, partTitle].filter(Boolean).join(' ');
  const parsed = parseVolume({
    title: fullTitle,
    subtitle: subtitleRaw,
    explicitSeries: explicitSeries || null,
    explicitVolume: explicitVol || null
  });

  const synopsis520 = [getSubfield(fields, '520', 'a'), getSubfield(fields, '520', 'b')].filter(Boolean).join(' ');
  let synopsisURL = '';
  for (const f of fields) {
    if (f.tag !== '856') continue;
    const label = f.subfields.find((s) => s.code === '3')?.value || '';
    const u = f.subfields.find((s) => s.code === 'u')?.value || '';
    if (u && (label.toLowerCase().includes('inhalt') || u.includes('deposit.dnb.de'))) {
      synopsisURL = u;
      break;
    }
  }

  let isbn = fallbackIsbn;
  if (!isbn) {
    for (const rawIsbn of getAllSubfields(fields, '020', 'a')) {
      const norm = normalizeISBN(rawIsbn.split(/\s+/)[0]);
      if (norm) {
        isbn = norm;
        break;
      }
    }
  }

  const bookType = classifyBook({
    title: fullTitle,
    subtitle: subtitleRaw,
    publisher,
    subjects,
    ddc,
    dnbGroup
  });

  return {
    isbn,
    title: fullTitle,
    originalTitle,
    subtitle: subtitleRaw,
    authors,
    publisher,
    publishedYear,
    language,
    pageCount,
    bookType,
    seriesName: parsed.seriesName,
    volumeNumber: parsed.volumeStart,
    volumeEndNumber: parsed.volumeEnd,
    coverURL: isbn ? `https://portal.dnb.de/opac/mvb/cover?isbn=${isbn}` : '',
    synopsis: cleanSynopsisHTML(synopsis520),
    synopsisURL,
    source: sourceName
  };
}

async function fetchWithTimeout(url, options = {}, timeoutMs = 10000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const resp = await fetch(url, {
      ...options,
      signal: controller.signal,
      headers: {
        'User-Agent': USER_AGENT,
        ...(options.headers || {})
      }
    });
    return resp;
  } finally {
    clearTimeout(timer);
  }
}

async function lookupMARCSRU(url, isbn, sourceName) {
  try {
    const resp = await fetchWithTimeout(url);
    if (!resp.ok) return null;
    const xml = await resp.text();
    const records = parseMarcXMLRecords(xml);
    for (const fields of records) {
      const meta = extractDnbRecordMetadata(fields, isbn, sourceName);
      if (meta) return meta;
    }
    return null;
  } catch {
    return null;
  }
}

async function lookupDNB(isbn) {
  const url = `https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=num%3D${encodeURIComponent(isbn)}&recordSchema=MARC21-xml&maximumRecords=3`;
  return lookupMARCSRU(url, isbn, 'DNB');
}

async function lookupHelveticat(isbn) {
  const url = `https://nb-helveticat.alma.exlibrisgroup.com/view/sru/41SNL_51_INST?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=3`;
  return lookupMARCSRU(url, isbn, 'Helveticat (CH)');
}

async function lookupK10plus(isbn) {
  const url = `https://sru.k10plus.de/opac-de-627?version=1.1&operation=searchRetrieve&query=pica.isb%3D${encodeURIComponent(isbn)}&maximumRecords=3&recordSchema=marcxml`;
  return lookupMARCSRU(url, isbn, 'K10plus');
}

async function lookupOENB(isbn) {
  const url = `https://obv-at-oenb.alma.exlibrisgroup.com/view/sru/43ACC_ONB?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=3`;
  return lookupMARCSRU(url, isbn, 'ÖNB (AT)');
}

async function lookupGoogleBooks(isbn) {
  try {
    const url = `https://www.googleapis.com/books/v1/volumes?q=isbn:${encodeURIComponent(isbn)}`;
    const resp = await fetchWithTimeout(url);
    if (!resp.ok) return null;
    const json = await resp.json();
    const item = json.items && json.items[0];
    if (!item || !item.volumeInfo) return null;
    const v = item.volumeInfo;
    const title = String(v.title || '').trim();
    if (!title) return null;
    const subtitle = String(v.subtitle || '').trim();
    const parsed = parseVolume({ title, subtitle });
    const authors = Array.isArray(v.authors) ? v.authors.join(', ') : '';
    const publisher = String(v.publisher || '').trim();
    const yearMatch = String(v.publishedDate || '').match(/(19\d{2}|20\d{2})/);
    const publishedYear = yearMatch ? yearMatch[1] : '';
    const language = mapLanguageCode(v.language || '');
    const subjects = Array.isArray(v.categories) ? v.categories : [];
    const rawThumb = v.imageLinks?.extraLarge || v.imageLinks?.large || v.imageLinks?.medium || v.imageLinks?.thumbnail || '';
    const coverURL = rawThumb ? rawThumb.replace(/^http:\/\//, 'https://') : '';

    return {
      isbn,
      title,
      originalTitle: '',
      subtitle,
      authors,
      publisher,
      publishedYear,
      language,
      pageCount: typeof v.pageCount === 'number' ? v.pageCount : null,
      bookType: classifyBook({ title, subtitle, publisher, subjects }),
      seriesName: parsed.seriesName,
      volumeNumber: parsed.volumeStart,
      volumeEndNumber: parsed.volumeEnd,
      coverURL,
      synopsis: cleanSynopsisHTML(v.description || ''),
      synopsisURL: '',
      source: 'Google Books'
    };
  } catch {
    return null;
  }
}

async function lookupOpenLibrary(isbn) {
  try {
    const url = `https://openlibrary.org/api/books?bibkeys=ISBN:${encodeURIComponent(isbn)}&format=json&jscmd=data`;
    const resp = await fetchWithTimeout(url);
    if (!resp.ok) return null;
    const json = await resp.json();
    const entry = json[`ISBN:${isbn}`];
    if (!entry || !entry.title) return null;
    const title = String(entry.title).trim();
    const subtitle = String(entry.subtitle || '').trim();
    const parsed = parseVolume({ title, subtitle });
    const authors = Array.isArray(entry.authors) ? entry.authors.map((a) => a.name).filter(Boolean).join(', ') : '';
    const publisher = Array.isArray(entry.publishers) ? (entry.publishers[0]?.name || '') : '';
    const yearMatch = String(entry.publish_date || '').match(/(19\d{2}|20\d{2})/);
    const publishedYear = yearMatch ? yearMatch[1] : '';
    const subjects = Array.isArray(entry.subjects) ? entry.subjects.map((s) => s.name || s) : [];
    const coverURL = entry.cover?.large || entry.cover?.medium || '';

    return {
      isbn,
      title,
      originalTitle: '',
      subtitle,
      authors,
      publisher,
      publishedYear,
      language: '',
      pageCount: typeof entry.number_of_pages === 'number' ? entry.number_of_pages : null,
      bookType: classifyBook({ title, subtitle, publisher, subjects }),
      seriesName: parsed.seriesName,
      volumeNumber: parsed.volumeStart,
      volumeEndNumber: parsed.volumeEnd,
      coverURL,
      synopsis: '',
      synopsisURL: '',
      source: 'Open Library'
    };
  } catch {
    return null;
  }
}

async function lookupWikidataSeries({ title, originalTitle = '', author = '' }) {
  const candidates = [title, originalTitle].filter((s) => s && s.trim().length > 2);
  for (const term of candidates) {
    try {
      const searchUrl = `https://www.wikidata.org/w/api.php?action=wbsearchentities&search=${encodeURIComponent(term)}&language=de&uselang=de&format=json&limit=5`;
      const sResp = await fetchWithTimeout(searchUrl, {}, 7000);
      if (!sResp.ok) continue;
      const sJson = await sResp.json();
      const ids = (sJson.search || [])
        .filter((item) => {
          const desc = String(item.description || '').toLowerCase();
          return !desc.includes('film') && !desc.includes('fernsehserie') && !desc.includes('videospiel');
        })
        .map((i) => i.id)
        .slice(0, 3);
      if (ids.length === 0) continue;

      const entityUrl = `https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${ids.join('|')}&props=claims|labels&languages=de|en&format=json`;
      const eResp = await fetchWithTimeout(entityUrl, {}, 7000);
      if (!eResp.ok) continue;
      const eJson = await eResp.json();

      for (const id of ids) {
        const ent = eJson.entities?.[id];
        const p179 = ent?.claims?.P179?.[0];
        if (!p179) continue;
        const seriesId = p179.mainsnak?.datavalue?.value?.id;
        if (!seriesId) continue;

        let volNum = null;
        const ord = p179.qualifiers?.P1545?.[0]?.datavalue?.value;
        if (ord && /^\d+(\.\d+)?$/.test(String(ord))) {
          volNum = Number(ord);
        }

        const serResp = await fetchWithTimeout(
          `https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${seriesId}&props=labels&languages=de|en&format=json`,
          {},
          6000
        );
        if (!serResp.ok) continue;
        const serJson = await serResp.json();
        const serLabels = serJson.entities?.[seriesId]?.labels;
        const seriesName = serLabels?.de?.value || serLabels?.en?.value || '';
        if (seriesName) {
          return { seriesName, volumeNumber: volNum };
        }
      }
    } catch {
      // try next candidate
    }
  }
  return null;
}

async function fetchSynopsis({ isbn = '', title = '', author = '', language = '', dnbInhaltstextURL = '' }) {
  if (dnbInhaltstextURL) {
    try {
      const resp = await fetchWithTimeout(dnbInhaltstextURL, {}, 7000);
      if (resp.ok) {
        const html = await resp.text();
        const cleaned = cleanSynopsisHTML(html);
        if (cleaned.length >= 40) return cleaned;
      }
    } catch {
      // continue cascade
    }
  }

  if (isbn) {
    try {
      const country = language.toLowerCase().includes('engl') ? 'us' : 'de';
      const resp = await fetchWithTimeout(`https://itunes.apple.com/lookup?isbn=${encodeURIComponent(isbn)}&country=${country}`, {}, 7000);
      if (resp.ok) {
        const json = await resp.json();
        const desc = cleanSynopsisHTML(json.results?.[0]?.description || '');
        if (desc.length >= 30) return desc;
      }
    } catch {
      // continue
    }

    const g = await lookupGoogleBooks(isbn);
    if (g && g.synopsis && g.synopsis.length >= 30) return g.synopsis;
  }

  if (title) {
    try {
      const q = [title, author].filter(Boolean).join(' ');
      const resp = await fetchWithTimeout(`https://www.googleapis.com/books/v1/volumes?q=${encodeURIComponent(q)}&maxResults=3`, {}, 7000);
      if (resp.ok) {
        const json = await resp.json();
        for (const item of json.items || []) {
          const desc = cleanSynopsisHTML(item.volumeInfo?.description || '');
          if (desc.length >= 30) return desc;
        }
      }
    } catch {
      // ignore
    }
  }

  return null;
}

async function downloadImageBuffer(url) {
  if (!url) return null;
  try {
    const resp = await fetchWithTimeout(url, {}, 9000);
    if (!resp.ok) return null;
    const ct = (resp.headers.get('content-type') || '').toLowerCase();
    if (!ct.includes('image') && !url.includes('mvb/cover') && !url.includes('covers.openlibrary.org')) {
      return null;
    }
    const ab = await resp.arrayBuffer();
    const buf = Buffer.from(ab);
    if (buf.length < 1500) return null; // skip tiny 1x1 placeholders
    return buf;
  } catch {
    return null;
  }
}

async function lookupByISBN(rawIsbn) {
  const isbn = normalizeISBN(rawIsbn);
  if (!isbn) return null;

  let found = await lookupDNB(isbn);
  if (!found) found = await lookupHelveticat(isbn);
  if (!found) found = await lookupK10plus(isbn);
  if (!found) found = await lookupOENB(isbn);
  if (!found) found = await lookupGoogleBooks(isbn);
  if (!found) found = await lookupOpenLibrary(isbn);
  if (!found) return null;

  if (!found.seriesName) {
    const wiki = await lookupWikidataSeries({
      title: found.title,
      originalTitle: found.originalTitle,
      author: found.authors
    });
    if (wiki) {
      found.seriesName = wiki.seriesName;
      if (found.volumeNumber === null || found.volumeNumber === undefined) {
        found.volumeNumber = wiki.volumeNumber;
      }
      if (!found.source.includes('Wikidata')) {
        found.source += ' + Wikidata';
      }
    }
  }

  if (!found.synopsis) {
    const syn = await fetchSynopsis({
      isbn,
      title: found.title,
      author: found.authors,
      language: found.language,
      dnbInhaltstextURL: found.synopsisURL
    });
    if (syn) found.synopsis = syn;
  }

  const coverCandidates = [
    found.coverURL,
    `https://portal.dnb.de/opac/mvb/cover?isbn=${isbn}`,
    `https://covers.openlibrary.org/b/isbn/${isbn}-L.jpg?default=false`
  ].filter((v, i, a) => v && a.indexOf(v) === i);

  for (const url of coverCandidates) {
    const buf = await downloadImageBuffer(url);
    if (buf) {
      found.coverURL = url;
      found.coverBuffer = buf;
      break;
    }
  }

  return found;
}

async function searchOnline(query, languageFilter = 'de') {
  const q = String(query || '').trim();
  if (q.length < 2) return [];

  const results = [];
  const seenKeys = new Set();

  function addCandidate(item) {
    if (!item || !item.title) return;
    const dedupe = `${(item.isbn || '').toLowerCase()}|${item.title.toLowerCase()}|${(item.authors || '').toLowerCase()}`;
    if (seenKeys.has(dedupe)) return;
    seenKeys.add(dedupe);
    results.push(item);
  }

  const dnbLang = languageFilter === 'de' ? ' and spr=ger' : languageFilter === 'en' ? ' and spr=eng' : languageFilter === 'ja' ? ' and spr=jpn' : '';
  const appleCountry = languageFilter === 'en' ? 'us' : languageFilter === 'ja' ? 'jp' : 'de';

  await Promise.all([
    (async () => {
      try {
        const url = `https://itunes.apple.com/search?term=${encodeURIComponent(q)}&media=ebook&country=${appleCountry}&limit=10`;
        const resp = await fetchWithTimeout(url, {}, 8000);
        if (!resp.ok) return;
        const json = await resp.json();
        for (const r of json.results || []) {
          const title = String(r.trackName || '').trim();
          const authors = String(r.artistName || '').trim();
          const genres = Array.isArray(r.genres) ? r.genres : [];
          const parsed = parseVolume({ title });
          addCandidate({
            isbn: '',
            title,
            subtitle: '',
            authors,
            publisher: '',
            publishedYear: String(r.releaseDate || '').slice(0, 4),
            language: languageFilter === 'en' ? 'Englisch' : languageFilter === 'ja' ? 'Japanisch' : 'Deutsch',
            pageCount: null,
            bookType: classifyBook({ title, subjects: genres }),
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: String(r.artworkUrl100 || '').replace('100x100bb', '400x400bb'),
            synopsis: cleanSynopsisHTML(r.description || ''),
            source: 'Apple Books'
          });
        }
      } catch {
        // ignore
      }
    })(),
    (async () => {
      try {
        const cql = `tit="${q.replace(/"/g, '')}" and mat=books${dnbLang}`;
        const url = `https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=${encodeURIComponent(cql)}&recordSchema=MARC21-xml&maximumRecords=12`;
        const resp = await fetchWithTimeout(url, {}, 9000);
        if (!resp.ok) return;
        const xml = await resp.text();
        const records = parseMarcXMLRecords(xml);
        for (const fields of records) {
          const meta = extractDnbRecordMetadata(fields);
          if (meta) addCandidate(meta);
        }
      } catch {
        // ignore
      }
    })(),
    (async () => {
      try {
        const url = `https://www.googleapis.com/books/v1/volumes?q=${encodeURIComponent(q)}&maxResults=10${languageFilter !== 'all' ? `&langRestrict=${languageFilter}` : ''}`;
        const resp = await fetchWithTimeout(url, {}, 8000);
        if (!resp.ok) return;
        const json = await resp.json();
        for (const item of json.items || []) {
          const v = item.volumeInfo || {};
          const title = String(v.title || '').trim();
          if (!title) continue;
          const ids = Array.isArray(v.industryIdentifiers) ? v.industryIdentifiers : [];
          const isbnObj = ids.find((x) => x.type === 'ISBN_13') || ids.find((x) => x.type === 'ISBN_10');
          const isbn = isbnObj ? normalizeISBN(isbnObj.identifier) || '' : '';
          const parsed = parseVolume({ title, subtitle: v.subtitle || '' });
          const rawThumb = v.imageLinks?.thumbnail || '';
          addCandidate({
            isbn,
            title,
            subtitle: String(v.subtitle || ''),
            authors: Array.isArray(v.authors) ? v.authors.join(', ') : '',
            publisher: String(v.publisher || ''),
            publishedYear: String(v.publishedDate || '').slice(0, 4),
            language: mapLanguageCode(v.language || ''),
            pageCount: typeof v.pageCount === 'number' ? v.pageCount : null,
            bookType: classifyBook({ title, publisher: v.publisher || '', subjects: v.categories || [] }),
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: rawThumb ? rawThumb.replace(/^http:\/\//, 'https://') : '',
            synopsis: cleanSynopsisHTML(v.description || ''),
            source: 'Google Books'
          });
        }
      } catch {
        // ignore
      }
    })()
  ]);

  return results.slice(0, 25);
}

async function lookupSeriesTotal(seriesName, bookType = 'sonstiges') {
  const clean = String(seriesName || '').trim();
  if (!clean) return null;

  // 1. AniList for Manga / Light Novel
  if (bookType === 'manga' || bookType === 'light_novel') {
    try {
      const formatFilter = bookType === 'manga' ? 'format: MANGA' : 'format: NOVEL';
      const gql = `
        query ($search: String) {
          Media(search: $search, type: MANGA, ${formatFilter}) {
            volumes
            status
            title { romaji english native }
          }
        }
      `;
      const resp = await fetchWithTimeout('https://graphql.anilist.co', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify({ query: gql, variables: { search: clean } })
      }, 8000);
      if (resp.ok) {
        const json = await resp.json();
        const media = json.data?.Media;
        if (media && typeof media.volumes === 'number' && media.volumes > 0) {
          return {
            totalVolumes: media.volumes,
            isCompleted: media.status === 'FINISHED',
            source: 'AniList'
          };
        }
      }
    } catch {
      // fallback below
    }
  }

  // 2. Wikidata P1114 / P527
  try {
    const sUrl = `https://www.wikidata.org/w/api.php?action=wbsearchentities&search=${encodeURIComponent(clean)}&language=de&uselang=de&format=json&limit=4`;
    const sResp = await fetchWithTimeout(sUrl, {}, 7000);
    if (sResp.ok) {
      const sJson = await sResp.json();
      const ids = (sJson.search || []).map((i) => i.id).slice(0, 3);
      if (ids.length > 0) {
        const eResp = await fetchWithTimeout(
          `https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${ids.join('|')}&props=claims&format=json`,
          {},
          7000
        );
        if (eResp.ok) {
          const eJson = await eResp.json();
          for (const id of ids) {
            const claims = eJson.entities?.[id]?.claims;
            const p1114 = claims?.P1114?.[0]?.mainsnak?.datavalue?.value?.amount;
            if (p1114) {
              const num = parseInt(String(p1114).replace('+', ''), 10);
              if (num > 0 && num < 500) {
                return { totalVolumes: num, isCompleted: false, source: 'Wikidata' };
              }
            }
          }
        }
      }
    }
  } catch {
    // ignore
  }

  return null;
}

// MARK: - Single-Volume Print ISBN-13 Resolution & Affiliate-Free Shop URLs

const NON_PRINT_MARKERS = [
  'online', 'e-book', 'ebook', 'epub', 'pdf', 'hörbuch', 'audiobook',
  'audio-cd', 'cd-rom', 'mp3', 'videodisk', 'dvd', 'blu-ray',
  'gegenstand', 'puzzle', 'tonkassette', 'streaming', 'tonträger',
  'hörspiel', 'elektronische ressource'
];

const NOISE_MARKERS = [
  'kalender', 'sammelschuber', 'leerschuber', 'schuber',
  'unnützes wissen', 'quiz', 'diorama', 'color walk',
  'fanbook', 'artbook', 'party', 'before the fall', 'heroines'
];

const printIsbnCache = new Map();

function extractPrintCandidates(xmlText) {
  const records = parseMarcXMLRecords(xmlText);
  const candidates = [];

  for (const fields of records) {
    const mediaText = [
      ...getAllSubfields(fields, '338', 'a'),
      ...getAllSubfields(fields, '300', 'a'),
      ...getAllSubfields(fields, '245', 'h'),
      ...getAllSubfields(fields, '020', 'q')
    ].join(' ').toLowerCase();

    if (NON_PRINT_MARKERS.some((m) => mediaText.includes(m))) continue;

    const meta = extractDnbRecordMetadata(fields);
    if (!meta || !meta.isbn) continue;
    const titleLower = `${meta.title} ${meta.subtitle}`.toLowerCase();
    if (NON_PRINT_MARKERS.some((m) => titleLower.includes(m))) continue;

    candidates.push({
      isbn: meta.isbn,
      rawTitle: meta.title,
      seriesName: meta.seriesName || meta.title,
      volumeNumber: meta.volumeNumber,
      volumeEndNumber: meta.volumeEndNumber,
      authors: meta.authors,
      publisher: meta.publisher,
      language: meta.language
    });
  }

  return candidates;
}

function selectBestISBN(candidates, {
  seriesName,
  volumeNumber,
  preferredPublisher = '',
  preferredAuthor = '',
  preferredLanguage = ''
}) {
  const targetSeriesKey = seriesKey(seriesName);
  let bestIsbn = null;
  let bestScore = -Infinity;

  for (const c of candidates) {
    if (c.volumeNumber === null || c.volumeNumber === undefined) continue;
    if (Math.floor(c.volumeNumber) !== volumeNumber) continue;
    if (c.volumeEndNumber && c.volumeEndNumber > c.volumeNumber) continue; // skip omnibus

    let score = 100;
    const cKey = seriesKey(c.seriesName);
    if (cKey === targetSeriesKey) score += 80;
    else if (cKey.includes(targetSeriesKey) || targetSeriesKey.includes(cKey)) score += 40;
    else score -= 30;

    const rawLower = c.rawTitle.toLowerCase();
    if (NOISE_MARKERS.some((m) => rawLower.includes(m))) score -= 120;

    if (preferredPublisher && c.publisher.toLowerCase().includes(preferredPublisher.toLowerCase())) {
      score += 35;
    }
    if (preferredAuthor && c.authors.toLowerCase().includes(preferredAuthor.split(',')[0].trim().toLowerCase())) {
      score += 25;
    }
    if (preferredLanguage && c.language.toLowerCase() === preferredLanguage.toLowerCase()) {
      score += 20;
    }

    if (score > bestScore && score >= 110) {
      bestScore = score;
      bestIsbn = c.isbn;
    }
  }

  return bestIsbn;
}

async function resolvePrintISBN({
  seriesName,
  volumeNumber,
  preferredPublisher = '',
  preferredAuthor = '',
  preferredLanguage = ''
}) {
  const sKey = seriesKey(seriesName);
  if (!sKey || volumeNumber < 0) return null;
  const cacheKey = `${sKey}#${volumeNumber}`;
  if (printIsbnCache.has(cacheKey)) {
    return printIsbnCache.get(cacheKey);
  }

  const escaped = String(seriesName || '').replace(/"/g, '').trim();
  const langLower = String(preferredLanguage || '').toLowerCase();
  const langClause = langLower.includes('deutsch')
    ? ' and spr=ger'
    : langLower.includes('engl')
      ? ' and spr=eng'
      : langLower.includes('japan')
        ? ' and spr=jpn'
        : '';

  const query = `tit="${escaped}" and (tit="${volumeNumber}" or tit="Band ${volumeNumber}") and mat=books${langClause}`;
  try {
    const url = `https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=${encodeURIComponent(query)}&recordSchema=MARC21-xml&maximumRecords=15`;
    const resp = await fetchWithTimeout(url, {}, 9000);
    if (!resp.ok) return null;
    const xml = await resp.text();
    const candidates = extractPrintCandidates(xml);

    // Cache any clean single-volume hits from same query
    for (const c of candidates) {
      if (c.volumeNumber !== null && !c.volumeEndNumber && seriesKey(c.seriesName) === sKey) {
        const k = `${sKey}#${Math.floor(c.volumeNumber)}`;
        if (!printIsbnCache.has(k)) printIsbnCache.set(k, c.isbn);
      }
    }

    const best = selectBestISBN(candidates, {
      seriesName,
      volumeNumber,
      preferredPublisher,
      preferredAuthor,
      preferredLanguage
    });
    if (best) {
      printIsbnCache.set(cacheKey, best);
      return best;
    }
    return null;
  } catch {
    return null;
  }
}

function buildOrderURL(storeId, queryOrIsbn) {
  const trimmed = String(queryOrIsbn || '').trim();
  if (!trimmed) return null;
  const enc = encodeURIComponent(trimmed);
  switch (storeId) {
    case 'amazon':
      return `https://www.amazon.de/s?k=${enc}&i=stripbooks`;
    case 'thalia':
      return `https://www.thalia.de/suche?sq=${enc}`;
    case 'hugendubel':
      return `https://www.hugendubel.de/de/quickSearch?searchString=${enc}`;
    case 'medimops':
      return `https://www.medimops.de/produkte-C0/?fcIsSearch=1&searchparam=${enc}`;
    case 'genialokal':
      return `https://www.genialokal.de/Suche/?q=${enc}`;
    default:
      return `https://www.amazon.de/s?k=${enc}&i=stripbooks`;
  }
}

function buildFallbackSearchQuery({ seriesName, volumeNumber, author = '', bookType = 'sonstiges' }) {
  const cleanSeries = String(seriesName || '').trim();
  const parts = [];
  if (cleanSeries) parts.push(cleanSeries);
  parts.push(`Band ${volumeNumber}`);
  const firstAuthor = String(author || '').split(/[,;/&]/)[0].trim();
  const surname = firstAuthor.split(/\s+/).pop() || '';
  if (surname.length >= 3 && !cleanSeries.toLowerCase().includes(surname.toLowerCase())) {
    parts.push(surname);
  } else if (bookType === 'manga' && !cleanSeries.toLowerCase().includes('manga')) {
    parts.push('Manga');
  }
  return parts.join(' ');
}

module.exports = {
  parseMarcXMLRecords,
  extractDnbRecordMetadata,
  extractPrintCandidates,
  selectBestISBN,
  cleanSynopsisHTML,
  lookupByISBN,
  searchOnline,
  fetchSynopsis,
  lookupSeriesTotal,
  resolvePrintISBN,
  buildOrderURL,
  buildFallbackSearchQuery
};
