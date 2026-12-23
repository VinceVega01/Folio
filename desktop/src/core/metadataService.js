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
  if (s === 'ger' || s === 'deu' || s === 'de' || s === 'deutsch') return 'Deutsch';
  if (s === 'eng' || s === 'en' || s === 'englisch') return 'Englisch';
  if (s === 'jpn' || s === 'ja' || s === 'japanisch') return 'Japanisch';
  if (s === 'fre' || s === 'fra' || s === 'fr' || s === 'französisch') return 'Französisch';
  if (s === 'ita' || s === 'it' || s === 'italienisch') return 'Italienisch';
  if (s === 'spa' || s === 'es' || s === 'spanisch') return 'Spanisch';
  if (s === 'kor' || s === 'ko' || s === 'koreanisch') return 'Koreanisch';
  if (s === 'dut' || s === 'nld' || s === 'nl' || s === 'nederlands' || s === 'niederländisch') return 'Niederländisch';
  if (s === 'swe' || s === 'sv' || s === 'svenska' || s === 'schwedisch') return 'Schwedisch';
  if (s === 'nor' || s === 'nob' || s === 'nno' || s === 'no' || s === 'norsk' || s === 'norwegisch') return 'Norwegisch';
  if (s === 'pol' || s === 'pl' || s === 'polski' || s === 'polnisch') return 'Polnisch';
  if (s === 'chi' || s === 'zho' || s === 'zh' || s === 'chinesisch') return 'Chinesisch';
  if (s === 'por' || s === 'pt' || s === 'portugiesisch') return 'Portugiesisch';
  if (s === 'rus' || s === 'ru' || s === 'russisch') return 'Russisch';
  if (!s || s === 'und' || s === 'zxx' || s === 'mul' || s === '|||') return '';
  return raw ? String(raw).toUpperCase() : '';
}

function detectISBNRegion(rawIsbn) {
  const norm = normalizeISBN(rawIsbn);
  const digits = norm || String(rawIsbn || '').replace(/[^0-9Xx]/g, '').toUpperCase();
  if (digits.length < 5) return { region: 'international', defaultLanguageCode: '' };
  if (digits.startsWith('9783')) return { region: 'dach', defaultLanguageCode: 'ger' };
  if (digits.startsWith('9782') || digits.startsWith('97910')) return { region: 'francophone', defaultLanguageCode: 'fre' };
  if (digits.startsWith('9780') || digits.startsWith('9781')) return { region: 'english', defaultLanguageCode: 'eng' };
  if (digits.startsWith('9784')) return { region: 'japan', defaultLanguageCode: 'jpn' };
  if (digits.startsWith('97890') || digits.startsWith('97894')) return { region: 'netherlands', defaultLanguageCode: 'dut' };
  if (digits.startsWith('97891')) return { region: 'sweden', defaultLanguageCode: 'swe' };
  if (digits.startsWith('97882')) return { region: 'norway', defaultLanguageCode: 'nor' };
  if (digits.startsWith('97883')) return { region: 'poland', defaultLanguageCode: 'pol' };
  return { region: 'international', defaultLanguageCode: '' };
}

function catalogWavesForRegion(region) {
  switch (region) {
    case 'dach':
      return [['dnb'], ['oevk'], ['helveticat', 'swisscovery', 'k10plus', 'hbz', 'oenb'], ['jpc', 'googleBooks', 'openLibrary', 'loc']];
    case 'francophone':
      return [['dnb'], ['oevk'], ['helveticat', 'swisscovery', 'bnf'], ['k10plus', 'oenb', 'jpc', 'googleBooks', 'openLibrary', 'loc']];
    case 'english':
      return [['loc', 'openLibrary'], ['dnb', 'oevk', 'k10plus', 'helveticat', 'swisscovery'], ['jpc', 'googleBooks']];
    case 'japan':
      return [['openbd'], ['dnb', 'oevk', 'k10plus', 'jpc', 'openLibrary', 'loc', 'googleBooks']];
    case 'netherlands':
      return [['kbNL'], ['dnb', 'oevk', 'k10plus', 'openLibrary', 'jpc', 'googleBooks', 'loc']];
    case 'sweden':
      return [['librisSE'], ['dnb', 'k10plus', 'openLibrary', 'jpc', 'googleBooks', 'loc']];
    case 'norway':
      return [['bibsysNO'], ['dnb', 'k10plus', 'openLibrary', 'jpc', 'googleBooks', 'loc']];
    case 'poland':
      return [['bnPL'], ['dnb', 'k10plus', 'openLibrary', 'jpc', 'googleBooks', 'loc']];
    case 'international':
    default:
      return [['dnb', 'oevk', 'helveticat', 'swisscovery', 'k10plus', 'oenb'], ['loc', 'bnf', 'jpc', 'openLibrary', 'googleBooks']];
  }
}

function isGarbageSeriesValue(raw) {
  const cleaned = cleanDnbTitle(raw);
  if (!cleaned) return true;
  const lower = cleaned.toLowerCase();
  if (lower.includes('oclc.') || lower.includes('domainlayer.')) return true;
  if (/^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+){2,}$/.test(cleaned)) return true;
  return false;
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
  const rawPartTitle = cleanDnbTitle(getSubfield(fields, '245', 'p'));
  const normPartNum = partNumber.replace(/[.\s]+$/g, '').toLowerCase();
  const normPartTitle = rawPartTitle.replace(/[.\s]+$/g, '').toLowerCase();
  const partTitle = normPartTitle && normPartTitle === normPartNum ? '' : rawPartTitle;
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
  const pageMatch = extent.match(/(\d{2,5})\s*(?:(?:ungezählte|gezählte|unpaginierte|unnumbered)\s+)?(?:Seiten|S\.|pages|p\.)/i);
  let pageCount = pageMatch ? Number(pageMatch[1]) : null;

  const raw041a = getSubfield(fields, '041', 'a').trim();
  const raw008 = (fields.find((f) => f.tag === '008')?.value || '').slice(35, 38).trim();
  const invalidLangs = new Set(['', 'und', 'zxx', 'mul', '|||']);
  const germanCatalogs = new Set(['DNB', 'ÖVK (ÖB)', 'K10plus', 'HBZ (NRW)', 'ÖNB (AT)']);
  const pickedLangCode = !invalidLangs.has(raw041a.toLowerCase())
    ? raw041a
    : !invalidLangs.has(raw008.toLowerCase())
      ? raw008
      : germanCatalogs.has(sourceName)
        ? 'ger'
        : detectISBNRegion(fallbackIsbn).defaultLanguageCode;
  const language = mapLanguageCode(pickedLangCode);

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
    const matching = fields.filter((f) => {
      if (f.tag !== tag) return false;
      const rawName = f.subfields.find((s) => s.code === titleCode)?.value || '';
      return !isGarbageSeriesValue(rawName);
    });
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

function scoreMarcCandidate(fields, meta, fallbackIsbn = '') {
  let score = 0;
  const normTarget = normalizeISBN(fallbackIsbn);
  if (normTarget) {
    const hasMatchingISBN = getAllSubfields(fields, '020', 'a').some(
      (rawA) => normalizeISBN(rawA.split(/\s+/)[0]) === normTarget
    );
    if (hasMatchingISBN) score += 20;
  }
  if (meta.authors) score += 12;
  if (meta.publisher) score += 10;
  if (meta.volumeNumber !== null && meta.volumeNumber !== undefined) score += 8;
  if (meta.seriesName) score += 6;
  if (meta.synopsis) score += 6;
  if (meta.bookType && meta.bookType !== 'sonstiges') score += 5;
  if (meta.pageCount !== null && meta.pageCount !== undefined) score += 4;
  if (meta.publishedYear) score += 4;
  return score;
}

function selectBestMarcRecord(xmlText, fallbackIsbn = '', sourceName = 'DNB') {
  const records = parseMarcXMLRecords(xmlText);
  let bestMeta = null;
  let bestScore = -Infinity;
  for (const fields of records) {
    const meta = extractDnbRecordMetadata(fields, fallbackIsbn, sourceName);
    if (!meta) continue;
    const score = scoreMarcCandidate(fields, meta, fallbackIsbn);
    if (score > bestScore) {
      bestScore = score;
      bestMeta = meta;
    }
  }
  return bestMeta;
}

async function lookupMARCSRU(url, isbn, sourceName) {
  try {
    const resp = await fetchWithTimeout(url, {}, 7000);
    if (!resp.ok) return null;
    const xml = await resp.text();
    return selectBestMarcRecord(xml, isbn, sourceName);
  } catch {
    return null;
  }
}

async function lookupDNB(isbn) {
  const url = `https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=num%3D${encodeURIComponent(isbn)}&recordSchema=MARC21-xml&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'DNB');
}

async function lookupOEVK(isbn) {
  const url = `https://sru.k10plus.de/oevk?version=1.1&operation=searchRetrieve&query=pica.isb%3D${encodeURIComponent(isbn)}&maximumRecords=5&recordSchema=marcxml`;
  return lookupMARCSRU(url, isbn, 'ÖVK (ÖB)');
}

async function lookupHelveticat(isbn) {
  const url = `https://nb-helveticat.alma.exlibrisgroup.com/view/sru/41SNL_51_INST?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'Helveticat (CH)');
}

async function lookupSwisscovery(isbn) {
  const url = `https://swisscovery.slsp.ch/view/sru/41SLSP_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'Swisscovery (CH)');
}

async function lookupK10plus(isbn) {
  const url = `https://sru.k10plus.de/opac-de-627?version=1.1&operation=searchRetrieve&query=pica.isb%3D${encodeURIComponent(isbn)}&maximumRecords=5&recordSchema=marcxml`;
  return lookupMARCSRU(url, isbn, 'K10plus');
}

async function lookupHBZ(isbn) {
  const url = `https://hbz-network.alma.exlibrisgroup.com/view/sru/49HBZ_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'HBZ (NRW)');
}

async function lookupOENB(isbn) {
  const url = `https://obv-at-oenb.alma.exlibrisgroup.com/view/sru/43ACC_ONB?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'ÖNB (AT)');
}

async function lookupLoC(isbn) {
  const url = `https://lx2.loc.gov/sru/LCDB?version=1.1&operation=searchRetrieve&query=bath.isbn%3D${encodeURIComponent(isbn)}&recordSchema=marcxml&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'Library of Congress (US)');
}

async function lookupBibsysNO(isbn) {
  const url = `https://bibsys.alma.exlibrisgroup.com/view/sru/47BIBSYS_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupMARCSRU(url, isbn, 'Bibsys (NO)');
}

function stripTrailingResponsibility(raw) {
  const s = String(raw || '').trim();
  const slashIdx = s.indexOf(' / ');
  const head = slashIdx !== -1 ? s.slice(0, slashIdx) : s;
  return head.replace(/[\s/:,;]+$/g, '').trim();
}

function cleanExternalAuthor(raw) {
  let s = String(raw || '').trim();
  s = s.replace(/\s*\((?:1[0-9]{3}|20[0-9]{2}|[^)]*?\d{4}[^)]*)\).*$/, '');
  s = s.replace(/,\s*(?:1[0-9]{3}|20[0-9]{2})-[\d\s]*.*$/, '');
  s = s.replace(/[\s,:;]+$/g, '').trim();
  const commaIdx = s.indexOf(',');
  if (commaIdx !== -1) {
    const last = s.slice(0, commaIdx).trim();
    const first = s.slice(commaIdx + 1).trim();
    if (first) return `${first} ${last}`;
  }
  return s;
}

function cleanExternalPublisher(raw) {
  let s = String(raw || '').replace(/[\s.,:;]+$/g, '').trim();
  const colonIdx = s.indexOf(' : ');
  if (colonIdx !== -1) s = s.slice(colonIdx + 3).trim();
  s = s.replace(/\s*\([^()]+\)\s*$/, '').trim();
  return s.replace(/[\s.,:;]+$/g, '').trim();
}

function extractFourDigitYear(raw) {
  const cleaned = String(raw || '').replace(/[\[\]]/g, '');
  const m = cleaned.match(/\b(19\d{2}|20\d{2})\b/);
  return m ? m[1] : '';
}

function parseDublinCoreSRU(xmlText, isbn = '', sourceName = 'BnF (FR)') {
  if (!xmlText || typeof xmlText !== 'string') return null;
  const rdRegex = /<(?:[a-z0-9_]+:)?recordData\b[^>]*>([\s\S]*?)<\/(?:[a-z0-9_]+:)?recordData>/gi;
  const normTarget = normalizeISBN(isbn) || '';
  let bestMeta = null;
  let bestScore = -Infinity;
  let rdMatch;

  while ((rdMatch = rdRegex.exec(xmlText)) !== null) {
    const body = rdMatch[1];
    const dc = {};
    const tagRegex = /<(?:dc|dcterms):([a-zA-Z0-9_]+)\b[^>]*>([\s\S]*?)<\/(?:dc|dcterms):\1>/gi;
    let tMatch;
    while ((tMatch = tagRegex.exec(body)) !== null) {
      const tag = tMatch[1].toLowerCase();
      const val = decodeXmlEntities(tMatch[2].replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim();
      if (!val) continue;
      if (!dc[tag]) dc[tag] = [];
      dc[tag].push(val);
    }

    const rawTitle = (dc.title || [])[0];
    if (!rawTitle) continue;
    const title = stripTrailingResponsibility(rawTitle);
    if (!title) continue;

    const authors = (dc.creator || [])
      .map(cleanExternalAuthor)
      .filter(Boolean)
      .filter((v, i, a) => a.indexOf(v) === i)
      .join(', ');
    const publisher = cleanExternalPublisher((dc.publisher || [])[0] || '');

    let publishedYear = '';
    for (const d of dc.date || []) {
      const y = extractFourDigitYear(d);
      if (y) {
        publishedYear = y;
        break;
      }
    }

    let pageCount = null;
    for (const fmt of dc.format || []) {
      const pm = fmt.match(/(\d{2,4})\s*(?:p\.|pp\.|S\.|Seiten|blz\.|pages)/i);
      if (pm) {
        const val = Number(pm[1]);
        if (val >= 10 && val <= 5000) {
          pageCount = val;
          break;
        }
      }
    }

    let language = '';
    for (const rl of dc.language || []) {
      const mapped = mapLanguageCode(rl);
      if (mapped) {
        language = mapped;
        break;
      }
    }
    if (!language) {
      language = mapLanguageCode(detectISBNRegion(isbn).defaultLanguageCode);
    }

    let explicitSeries = null;
    let explicitVolume = null;
    const synParts = [];
    for (const desc of dc.description || []) {
      if (/^code à barres/i.test(desc)) continue;
      const cm = desc.match(/^collection\s*:\s*([^;\n]+?)(?:\s*;\s*([^\n]+))?$/i);
      if (cm) {
        explicitSeries = cm[1].trim();
        explicitVolume = cm[2] ? cm[2].trim() : null;
        continue;
      }
      synParts.push(desc);
    }

    const synopsisCleaned = cleanSynopsisHTML(synParts.join('\n\n'));
    const synopsis = synopsisCleaned.length >= 30 ? synopsisCleaned : '';
    const subjects = dc.subject || [];

    const parsed = parseVolume({
      title,
      subtitle: '',
      explicitSeries,
      explicitVolume
    });

    const meta = {
      isbn: normTarget || isbn,
      title,
      originalTitle: '',
      subtitle: '',
      authors,
      publisher,
      publishedYear,
      language,
      pageCount,
      bookType: classifyBook({ title, publisher, subjects }),
      seriesName: parsed.seriesName,
      volumeNumber: parsed.volumeStart,
      volumeEndNumber: parsed.volumeEnd,
      coverURL: '',
      synopsis,
      synopsisURL: '',
      source: sourceName
    };

    let score = 0;
    if (normTarget) {
      const matchesID = (dc.identifier || []).some((idVal) => {
        const digits = idVal.replace(/\D/g, '');
        return digits.includes(normTarget) || normalizeISBN(idVal) === normTarget;
      });
      if (matchesID) score += 20;
    }
    if (meta.authors) score += 12;
    if (meta.publisher) score += 10;
    if (meta.pageCount !== null) score += 6;
    if (meta.publishedYear) score += 4;
    if (meta.seriesName) score += 4;

    if (score > bestScore) {
      bestScore = score;
      bestMeta = meta;
    }
  }

  return bestMeta;
}

async function lookupDublinCoreSRU(url, isbn, sourceName) {
  try {
    const resp = await fetchWithTimeout(url, {}, 7000);
    if (!resp.ok) return null;
    const xml = await resp.text();
    return parseDublinCoreSRU(xml, isbn, sourceName);
  } catch {
    return null;
  }
}

async function lookupBnF(isbn) {
  const url = `https://catalogue.bnf.fr/api/SRU?version=1.2&operation=searchRetrieve&query=bib.isbn%20all%20%22${encodeURIComponent(isbn)}%22&recordSchema=dublincore&maximumRecords=5`;
  return lookupDublinCoreSRU(url, isbn, 'BnF (FR)');
}

async function lookupKBNL(isbn) {
  const url = `https://jsru.kb.nl/sru/sru?x-collection=GGC&version=1.2&operation=searchRetrieve&query=dc.identifier%3D${encodeURIComponent(isbn)}&maximumRecords=5`;
  return lookupDublinCoreSRU(url, isbn, 'KB (NL)');
}

function parseOpenBD(json, isbn = '') {
  if (!Array.isArray(json)) return null;
  const entry = json.find((item) => item && typeof item === 'object' && item.summary);
  if (!entry || !entry.summary) return null;

  const s = entry.summary;
  const title = String(s.title || '').trim();
  if (!title) return null;

  let authors = String(s.author || '').trim();
  if (authors && !authors.includes(', ') && authors.includes(',')) {
    authors = authors
      .split(/\s+/)
      .filter(Boolean)
      .map((t) => t.replace(/,/g, ' ').trim())
      .join(', ');
  }

  const publisher = String(s.publisher || '').trim();
  const pubdigits = String(s.pubdate || '').replace(/\D/g, '');
  const publishedYear = pubdigits.length >= 4 ? pubdigits.slice(0, 4) : '';
  const coverURL = String(s.cover || '').trim().replace(/^http:\/\//, 'https://');
  const seriesField = String(s.series || '').trim();
  const volumeField = String(s.volume || '').trim();

  let synopsis = '';
  let pageCount = null;
  let cCodeIsManga = false;

  const onix = entry.onix;
  if (onix && typeof onix === 'object') {
    const texts = onix.CollateralDetail?.TextContent;
    if (Array.isArray(texts)) {
      for (const tc of texts) {
        const cleaned = cleanSynopsisHTML(tc?.Text || '');
        if (cleaned.length > synopsis.length) synopsis = cleaned;
      }
    }
    const extents = onix.DescriptiveDetail?.Extent;
    if (Array.isArray(extents)) {
      for (const ext of extents) {
        if (String(ext?.ExtentType || '') === '11') {
          const val = Number(String(ext?.ExtentValue || '').replace(/\D/g, ''));
          if (val >= 10 && val <= 5000) pageCount = val;
        }
      }
    }
    const subjs = onix.DescriptiveDetail?.Subject;
    if (Array.isArray(subjs)) {
      for (const subj of subjs) {
        const code = String(subj?.SubjectCode || '');
        if (code.endsWith('79') || code.startsWith('9979') || code.startsWith('0979')) {
          cCodeIsManga = true;
        }
      }
    }
  }

  const parsed = parseVolume({
    title,
    subtitle: '',
    explicitSeries: null,
    explicitVolume: volumeField || null
  });
  const finalSeries = parsed.seriesName || seriesField;
  const mangaMarkers = ['コミックス', 'コミック', 'ジャンプ', 'マガジン', 'サンデー', 'マンガ', '漫画'];
  const subjects = [];
  if (seriesField) subjects.push(seriesField);
  if (cCodeIsManga || mangaMarkers.some((m) => seriesField.includes(m) || title.includes(m))) {
    subjects.push('manga');
  }

  return {
    isbn: normalizeISBN(isbn) || isbn,
    title,
    originalTitle: '',
    subtitle: '',
    authors,
    publisher,
    publishedYear,
    language: 'Japanisch',
    pageCount,
    bookType: classifyBook({ title, publisher, subjects }),
    seriesName: finalSeries,
    volumeNumber: parsed.volumeStart,
    volumeEndNumber: parsed.volumeEnd,
    coverURL,
    synopsis,
    synopsisURL: '',
    source: 'openBD (JP)'
  };
}

async function lookupOpenBD(isbn) {
  try {
    const resp = await fetchWithTimeout(`https://api.openbd.jp/v1/get?isbn=${encodeURIComponent(isbn)}`, {}, 7000);
    if (!resp.ok) return null;
    const json = await resp.json();
    return parseOpenBD(json, isbn);
  } catch {
    return null;
  }
}

function parseLibrisSE(json, isbn = '') {
  const first = json?.xsearch?.list?.[0];
  if (!first || !first.title) return null;
  const title = stripTrailingResponsibility(first.title);
  if (!title) return null;

  const creatorArr = Array.isArray(first.creator)
    ? first.creator
    : first.creator
      ? [first.creator]
      : [];
  const authors = creatorArr.map(cleanExternalAuthor).filter(Boolean).join(', ');
  const publisher = cleanExternalPublisher(first.publisher || '');
  const publishedYear = extractFourDigitYear(first.date || '');
  const language = mapLanguageCode(first.language || '') || 'Schwedisch';
  const parsed = parseVolume({ title });

  return {
    isbn: normalizeISBN(isbn) || isbn,
    title,
    originalTitle: '',
    subtitle: '',
    authors,
    publisher,
    publishedYear,
    language,
    pageCount: null,
    bookType: classifyBook({ title, publisher }),
    seriesName: parsed.seriesName,
    volumeNumber: parsed.volumeStart,
    volumeEndNumber: parsed.volumeEnd,
    coverURL: '',
    synopsis: '',
    synopsisURL: '',
    source: 'Libris (SE)'
  };
}

async function lookupLibrisSE(isbn) {
  try {
    const resp = await fetchWithTimeout(`https://libris.kb.se/xsearch?query=ISBN:${encodeURIComponent(isbn)}&format=json`, {}, 7000);
    if (!resp.ok) return null;
    const json = await resp.json();
    return parseLibrisSE(json, isbn);
  } catch {
    return null;
  }
}

function parseBNPoland(json, isbn = '') {
  const first = json?.bibs?.[0];
  if (!first || !first.title) return null;
  const title = stripTrailingResponsibility(first.title);
  if (!title) return null;

  let rawAuthor = String(first.author || '').trim();
  const parenMatch = rawAuthor.match(/^(.+?)\s*\(\d{4}\s*[-–].*$/);
  if (parenMatch) rawAuthor = parenMatch[1];
  const authors = cleanExternalAuthor(rawAuthor);

  const pubTokens = String(first.publisher || '')
    .replace(/[\s.,:;]+$/g, '')
    .split(/\s+/)
    .map((t) => t.replace(/[.,:;]+$/g, '').trim())
    .filter(Boolean);
  const seenPub = new Set();
  const uniquePub = [];
  for (const t of pubTokens) {
    const k = t.toLowerCase();
    if (!seenPub.has(k)) {
      seenPub.add(k);
      uniquePub.push(t);
    }
  }
  const publisher = uniquePub.join(' ');

  const publishedYear = extractFourDigitYear(first.publicationYear || '');
  const language = mapLanguageCode(first.language || '') || 'Polnisch';
  const subjects = [first.genre, first.subject, first.formOfWork].filter(Boolean);
  const parsed = parseVolume({ title });

  return {
    isbn: normalizeISBN(isbn) || isbn,
    title,
    originalTitle: '',
    subtitle: '',
    authors,
    publisher,
    publishedYear,
    language,
    pageCount: null,
    bookType: classifyBook({ title, publisher, subjects }),
    seriesName: parsed.seriesName,
    volumeNumber: parsed.volumeStart,
    volumeEndNumber: parsed.volumeEnd,
    coverURL: '',
    synopsis: '',
    synopsisURL: '',
    source: 'BN (PL)'
  };
}

async function lookupBNPL(isbn) {
  try {
    const resp = await fetchWithTimeout(`https://data.bn.org.pl/api/institutions/bibs.json?isbnIssn=${encodeURIComponent(isbn)}`, {}, 7000);
    if (!resp.ok) return null;
    const json = await resp.json();
    return parseBNPoland(json, isbn);
  } catch {
    return null;
  }
}

function foldForAuthorMatch(raw) {
  return String(raw || '')
    .trim()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/\./g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

function stripJPCAuthorPrefix(title, authors = []) {
  const idx = String(title || '').indexOf(': ');
  if (idx === -1) return String(title || '');
  const prefix = title.slice(0, idx).trim();
  const rest = title.slice(idx + 2).trim();
  if (!prefix || !rest || !Array.isArray(authors) || authors.length === 0) return title;

  const foldedPrefix = foldForAuthorMatch(prefix);
  for (const author of authors) {
    const foldedName = foldForAuthorMatch(author?.name || '');
    if (!foldedName) continue;
    if (foldedPrefix === foldedName) {
      return rest;
    }

    const commaIdx = prefix.indexOf(',');
    if (commaIdx !== -1) {
      const prefixLast = foldForAuthorMatch(prefix.slice(0, commaIdx));
      const prefixFirst = foldForAuthorMatch(prefix.slice(commaIdx + 1));
      if (!prefixLast || !prefixFirst) continue;

      const authorTokens = foldedName.split(/\s+/).filter(Boolean);
      const familyFolded = foldForAuthorMatch(author?.familyName || '');
      const givenFolded = foldForAuthorMatch(author?.givenName || '');

      const effectiveLast = familyFolded || authorTokens[authorTokens.length - 1] || '';
      const effectiveGiven = givenFolded || (authorTokens.length > 1 ? authorTokens.slice(0, -1).join(' ') : '');

      if (effectiveLast && prefixLast === effectiveLast && effectiveGiven) {
        const pTokens = prefixFirst.split(/[\s.]+/).filter(Boolean);
        const gTokens = effectiveGiven.split(/[\s.]+/).filter(Boolean);
        if (
          pTokens.length > 0 &&
          pTokens.length <= gTokens.length &&
          pTokens.every((pt, i) => gTokens[i].startsWith(pt))
        ) {
          return rest;
        }
      }

      if (authorTokens.length === 1 && prefixLast.length >= 3) {
        const compactFirst = prefixFirst.replace(/[^a-z]/g, '');
        if (
          compactFirst.length >= 1 &&
          compactFirst.length <= 3 &&
          foldedName.startsWith(compactFirst) &&
          foldedName.endsWith(prefixLast)
        ) {
          return rest;
        }
      }
    }
  }

  return title;
}

function extractJPCDlValue(label, html) {
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const regex = new RegExp(
    `<dt[^>]*>(?:<[^>]+>|\\s)*${escaped}:?(?:<\\/[^>]+>|\\s)*<\\/dt>\\s*<dd[^>]*>([\\s\\S]*?)<\\/dd>`,
    'i'
  );
  const m = String(html || '').match(regex);
  if (!m) return '';
  return decodeXmlEntities(m[1].replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim();
}

function parseJPC(html, isbn = '') {
  const targetISBN = normalizeISBN(isbn) || String(isbn || '').replace(/[^0-9Xx]/g, '').toUpperCase();
  if (!targetISBN || !html || typeof html !== 'string') return null;

  const ldRegex = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;
  let product = null;
  let subjectOf = null;
  let match;

  while ((match = ldRegex.exec(html)) !== null) {
    try {
      const obj = JSON.parse(match[1].trim());
      if (obj && obj['@type'] === 'Product' && obj.subjectOf && obj.subjectOf['@type'] === 'Book') {
        product = obj;
        subjectOf = obj.subjectOf;
        break;
      }
    } catch {
      // ignore invalid JSON-LD block
    }
  }

  if (!product || !subjectOf) return null;

  const rawGtin = String(product.gtin || subjectOf.isbn || '').trim();
  if (rawGtin) {
    const normGtin = normalizeISBN(rawGtin) || rawGtin.replace(/[^0-9Xx]/g, '').toUpperCase();
    if (normGtin !== targetISBN) return null;
  }

  const rawAuthorArr = Array.isArray(subjectOf.author)
    ? subjectOf.author
    : subjectOf.author && typeof subjectOf.author === 'object'
      ? [subjectOf.author]
      : [];
  const authorEntries = rawAuthorArr
    .map((a) => ({
      name: String(a?.name || '').trim(),
      givenName: String(a?.givenName || '').trim(),
      familyName: String(a?.familyName || '').trim()
    }))
    .filter((a) => a.name);
  const authors = authorEntries.map((a) => a.name).join(', ');

  const rawTitle = String(subjectOf.name || product.name || '').trim();
  if (!rawTitle) return null;
  const title = stripJPCAuthorPrefix(rawTitle, authorEntries);

  const publisher =
    typeof subjectOf.publisher === 'object' && subjectOf.publisher
      ? String(subjectOf.publisher.name || '').trim()
      : String(subjectOf.publisher || '').trim();

  const publishedYear = extractFourDigitYear(subjectOf.datePublished || '');

  const originalTitle =
    typeof subjectOf.translationOfWork === 'string'
      ? subjectOf.translationOfWork.trim()
      : typeof subjectOf.translationOfWork === 'object' && subjectOf.translationOfWork
        ? String(subjectOf.translationOfWork.name || '').trim()
        : '';

  let pageCount = null;
  if (typeof subjectOf.numberOfPages === 'number' && subjectOf.numberOfPages >= 10 && subjectOf.numberOfPages <= 5000) {
    pageCount = subjectOf.numberOfPages;
  } else {
    const umfang = extractJPCDlValue('Umfang', html);
    const pm = umfang.match(/(\d{2,4})\s*(?:Seiten|S\.|pages|p\.)/i);
    if (pm) {
      const p = Number(pm[1]);
      if (p >= 10 && p <= 5000) pageCount = p;
    }
  }

  const rawLang = extractJPCDlValue('Sprache', html);
  const language = mapLanguageCode(rawLang) || mapLanguageCode(detectISBNRegion(targetISBN).defaultLanguageCode);

  const subjects = [];
  if (Array.isArray(subjectOf.keywords)) {
    for (const kw of subjectOf.keywords) {
      if (typeof kw === 'string' && kw.trim()) {
        subjects.push(kw.trim());
      } else if (kw && typeof kw === 'object') {
        const text = String(kw.text || '').trim();
        const code = String(kw.code || '').trim();
        if (text) subjects.push(text);
        if (code && !/^[A-Z]{2,}\d{2,}$/.test(code)) subjects.push(code);
      }
    }
  }

  const coverURL = String(subjectOf.image || product.image || '').trim().replace(/^http:\/\//, 'https://');

  let synopsis = '';
  const synMatch = html.match(/<h3>\s*(?:Klappentext|Beschreibung)\s*<\/h3>([\s\S]*?)<\/div>/i);
  if (synMatch) {
    const cleaned = cleanSynopsisHTML(synMatch[1]);
    if (cleaned.length >= 20) synopsis = cleaned;
  }

  const parsed = parseVolume({ title });

  return {
    isbn: targetISBN,
    title,
    originalTitle,
    subtitle: '',
    authors,
    publisher,
    publishedYear,
    language,
    pageCount,
    bookType: classifyBook({ title, publisher, subjects }),
    seriesName: parsed.seriesName,
    volumeNumber: parsed.volumeStart,
    volumeEndNumber: parsed.volumeEnd,
    coverURL,
    synopsis,
    synopsisURL: '',
    source: 'JPC (Buchhandel)'
  };
}

async function lookupJPC(isbn) {
  try {
    // Always use /s/<isbn> (jpc.de/robots.txt allows /s/, disallows /jpcng/books/detail/-/isbn/)
    const resp = await fetchWithTimeout(`https://www.jpc.de/s/${encodeURIComponent(isbn)}`, {}, 7000);
    if (!resp.ok) return null;
    const html = await resp.text();
    return parseJPC(html, isbn);
  } catch {
    return null;
  }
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
    const oevkMeta = await lookupOEVK(isbn);
    if (oevkMeta && oevkMeta.synopsis && oevkMeta.synopsis.length >= 30) {
      return oevkMeta.synopsis;
    }

    const jpcMeta = await lookupJPC(isbn);
    if (jpcMeta && jpcMeta.synopsis && jpcMeta.synopsis.length >= 30) {
      return jpcMeta.synopsis;
    }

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

async function fetchFromSource(source, isbn) {
  switch (source) {
    case 'dnb': return lookupDNB(isbn);
    case 'oevk': return lookupOEVK(isbn);
    case 'helveticat': return lookupHelveticat(isbn);
    case 'swisscovery': return lookupSwisscovery(isbn);
    case 'k10plus': return lookupK10plus(isbn);
    case 'hbz': return lookupHBZ(isbn);
    case 'oenb': return lookupOENB(isbn);
    case 'bnf': return lookupBnF(isbn);
    case 'loc': return lookupLoC(isbn);
    case 'openbd': return lookupOpenBD(isbn);
    case 'kbNL': return lookupKBNL(isbn);
    case 'librisSE': return lookupLibrisSE(isbn);
    case 'bibsysNO': return lookupBibsysNO(isbn);
    case 'bnPL': return lookupBNPL(isbn);
    case 'jpc': return lookupJPC(isbn);
    case 'googleBooks': return lookupGoogleBooks(isbn);
    case 'openLibrary': return lookupOpenLibrary(isbn);
    default: return null;
  }
}

async function lookupByISBN(rawIsbn) {
  const isbn = normalizeISBN(rawIsbn);
  if (!isbn) return null;

  const { region } = detectISBNRegion(isbn);
  const waves = catalogWavesForRegion(region);
  let found = null;

  for (const wave of waves) {
    if (wave.length === 1) {
      found = await fetchFromSource(wave[0], isbn);
    } else {
      const results = await Promise.all(wave.map((src) => fetchFromSource(src, isbn)));
      found = results.find((r) => r !== null) || null;
    }
    if (found) break;
  }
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
  selectBestMarcRecord,
  detectISBNRegion,
  catalogWavesForRegion,
  mapLanguageCode,
  parseDublinCoreSRU,
  parseOpenBD,
  parseLibrisSE,
  parseBNPoland,
  parseJPC,
  stripJPCAuthorPrefix,
  extractPrintCandidates,
  selectBestISBN,
  cleanSynopsisHTML,
  downloadImageBuffer,
  lookupByISBN,
  searchOnline,
  fetchSynopsis,
  lookupSeriesTotal,
  resolvePrintISBN,
  buildOrderURL,
  buildFallbackSearchQuery
};
