const fs = require('fs');
const path = require('path');
const { buildZip } = require('./zipArchive');
const { formatBookVolume } = require('./seriesAnalyzer');
const { LOOKUP_STATUS_LABELS } = require('./constants');

function xmlEscape(str) {
  return String(str ?? '')
    .replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/g, '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function detectImageFormat(buf) {
  if (
    Buffer.isBuffer(buf) &&
    buf.length >= 4 &&
    buf[0] === 0x89 &&
    buf[1] === 0x50 &&
    buf[2] === 0x4e &&
    buf[3] === 0x47
  ) {
    return { ext: 'png', mime: 'image/png' };
  }
  return { ext: 'jpg', mime: 'image/jpeg' };
}

function escapeCSV(value) {
  const s = String(value ?? '');
  if (/[;"\r\n]/.test(s)) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}

function sanitizedFilename(raw) {
  return String(raw || '')
    .replace(/[^a-zA-Z0-9äöüÄÖÜß_-]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 50);
}

function sortBooksForExport(books) {
  return [...(books || [])].sort((a, b) => {
    const sa = String(a.seriesName || '').trim();
    const sb = String(b.seriesName || '').trim();
    if (sa && sb) {
      const cmp = sa.localeCompare(sb, 'de');
      if (cmp !== 0) return cmp;
      const va = a.volumeNumber ?? Number.MAX_SAFE_INTEGER;
      const vb = b.volumeNumber ?? Number.MAX_SAFE_INTEGER;
      if (va !== vb) return va - vb;
    } else if (sa !== sb) {
      return sa ? -1 : 1;
    }
    return String(a.title || '').localeCompare(String(b.title || ''), 'de');
  });
}

function formatVolumeRanges(numbers) {
  const sorted = Array.from(new Set(numbers || [])).sort((a, b) => a - b);
  if (sorted.length === 0) return '';
  const parts = [];
  let start = sorted[0];
  let prev = sorted[0];
  for (let i = 1; i < sorted.length; i++) {
    const n = sorted[i];
    if (n === prev + 1) {
      prev = n;
    } else {
      parts.push(start === prev ? `${start}` : `${start}–${prev}`);
      start = n;
      prev = n;
    }
  }
  parts.push(start === prev ? `${start}` : `${start}–${prev}`);
  return parts.join(', ');
}

function makeMissingVolumesText(groups) {
  const missing = (groups || []).filter((g) => g.hasMissingVolumes);
  if (missing.length === 0) {
    return 'Alle erfassten Reihen sind aktuell lückenlos.';
  }
  const lines = ['Fehlende Bände (Folio)', '─'.repeat(32)];
  for (const g of missing) {
    const formatted = formatVolumeRanges(g.allMissingVolumes);
    const authorSuffix = g.primaryAuthor ? ` – ${g.primaryAuthor}` : '';
    lines.push(`• ${g.name}${authorSuffix}: Band ${formatted}`);
  }
  return lines.join('\n');
}

function makeCSV(books, { coverRelativePaths = null, categoryLookup = {} } = {}) {
  const sorted = sortBooksForExport(books);
  const includeCover = coverRelativePaths !== null;
  const headerCols = [
    'ISBN', 'Titel', 'Untertitel', 'Autor', 'Buchtyp', 'Reihe', 'Band',
    'Verlag', 'Jahr', 'Sprache', 'Seiten', 'Exemplare', 'Status', 'Notizen'
  ];
  if (includeCover) headerCols.unshift('Cover');

  const lines = [headerCols.join(';')];
  for (const b of sorted) {
    const catName = categoryLookup[b.categoryID]?.name || b.categoryID || 'Sonstiges';
    const cols = [
      b.isbn || '',
      b.title || '',
      b.subtitle || '',
      b.authors || '',
      catName,
      b.seriesName || '',
      formatBookVolume(b) || '',
      b.publisher || '',
      b.publishedYear || '',
      b.language || '',
      b.pageCount !== null && b.pageCount !== undefined ? String(b.pageCount) : '',
      String(Math.max(1, Number(b.quantity) || 1)),
      LOOKUP_STATUS_LABELS[b.lookupStatus] || b.lookupStatus || '',
      b.notes || ''
    ];
    if (includeCover) {
      cols.unshift(coverRelativePaths[b.id] || '');
    }
    lines.push(cols.map(escapeCSV).join(';'));
  }
  return Buffer.from('\uFEFF' + lines.join('\r\n'), 'utf8');
}

function exportCSV({ books, toPath, includeCovers = false, coverPathProvider = null, categoryLookup = {} }) {
  if (!includeCovers || typeof coverPathProvider !== 'function') {
    const data = makeCSV(books, { categoryLookup });
    fs.writeFileSync(toPath, data);
    return 0;
  }

  const parsed = path.parse(toPath);
  const coverFolderName = `${parsed.name}-Cover`;
  const coverFolderDir = path.join(parsed.dir, coverFolderName);
  const coverPaths = {};
  const usedNames = new Set();
  let exportedCount = 0;

  for (const book of sortBooksForExport(books)) {
    const src = coverPathProvider(book);
    if (!src || !fs.existsSync(src)) continue;
    if (exportedCount === 0) fs.mkdirSync(coverFolderDir, { recursive: true });
    const ext = (path.extname(src) || '.jpg').toLowerCase();
    const rawStem = sanitizedFilename(book.isbn) || sanitizedFilename(book.title) || sanitizedFilename(book.id) || 'cover';
    let candidate = `${rawStem}${ext}`;
    let suffix = 2;
    while (usedNames.has(candidate.toLowerCase())) {
      candidate = `${rawStem}_${suffix}${ext}`;
      suffix += 1;
    }
    usedNames.add(candidate.toLowerCase());
    fs.copyFileSync(src, path.join(coverFolderDir, candidate));
    coverPaths[book.id] = `${coverFolderName}/${candidate}`;
    exportedCount += 1;
  }

  const data = makeCSV(books, { coverRelativePaths: coverPaths, categoryLookup });
  fs.writeFileSync(toPath, data);
  return exportedCount;
}

// MARK: - Shared 3-Sheet Workbook & ODS / XLSX Writers

function buildSheetsData(books, seriesGroups, { includeCovers = false, coverBufferProvider = null, categoryLookup = {} } = {}) {
  const sorted = sortBooksForExport(books);
  const media = [];

  const invHeaders = includeCovers
    ? ['Cover', 'ISBN', 'Titel', 'Untertitel', 'Autor', 'Buchtyp', 'Reihe', 'Band', 'Verlag', 'Jahr', 'Sprache', 'Seiten', 'Exemplare', 'Status', 'Notizen']
    : ['ISBN', 'Titel', 'Untertitel', 'Autor', 'Buchtyp', 'Reihe', 'Band', 'Verlag', 'Jahr', 'Sprache', 'Seiten', 'Exemplare', 'Status', 'Notizen'];

  const invRows = sorted.map((b, idx) => {
    const catName = categoryLookup[b.categoryID]?.name || b.categoryID || 'Sonstiges';
    let imageRef = null;
    if (includeCovers && typeof coverBufferProvider === 'function') {
      const buf = coverBufferProvider(b);
      if (buf && buf.length > 0) {
        const imgFmt = detectImageFormat(buf);
        const mediaName = `cover_${String(idx + 1).padStart(4, '0')}.${imgFmt.ext}`;
        media.push({ name: mediaName, data: buf, mime: imgFmt.mime, rowIndex: idx + 1 });
        imageRef = mediaName;
      }
    }
    const base = [
      { type: 'string', value: b.isbn || '' },
      { type: 'string', value: b.title || '' },
      { type: 'string', value: b.subtitle || '' },
      { type: 'string', value: b.authors || '' },
      { type: 'string', value: catName },
      { type: 'string', value: b.seriesName || '' },
      { type: 'string', value: formatBookVolume(b) || '' },
      { type: 'string', value: b.publisher || '' },
      b.publishedYear && /^\d{4}$/.test(b.publishedYear) ? { type: 'number', value: Number(b.publishedYear) } : { type: 'string', value: b.publishedYear || '' },
      { type: 'string', value: b.language || '' },
      b.pageCount ? { type: 'number', value: Number(b.pageCount) } : { type: 'string', value: '' },
      { type: 'number', value: Math.max(1, Number(b.quantity) || 1) },
      { type: 'string', value: LOOKUP_STATUS_LABELS[b.lookupStatus] || b.lookupStatus || '' },
      { type: 'string', value: b.notes || '' }
    ];
    if (includeCovers) {
      base.unshift({ type: 'image', value: '', imageName: imageRef });
    }
    return base;
  });

  const seriesHeaders = ['Reihe', 'Autor', 'Vorhandene Bände', 'Gesamt (erwartet)', 'Fehlende Bände', 'Status'];
  const seriesRows = (seriesGroups || []).map((g) => [
    { type: 'string', value: g.name },
    { type: 'string', value: g.primaryAuthor || '' },
    { type: 'number', value: g.ownedVolumes.length },
    g.expectedTotalVolumes ? { type: 'number', value: g.expectedTotalVolumes } : { type: 'string', value: '' },
    { type: 'string', value: g.hasMissingVolumes ? formatVolumeRanges(g.allMissingVolumes) : '–' },
    { type: 'string', value: g.hasMissingVolumes ? 'Lückenhaft' : 'Komplett' }
  ]);

  const missingHeaders = ['Reihe', 'Autor', 'Fehlende Bände', 'Anzahl fehlend'];
  const missingRows = (seriesGroups || [])
    .filter((g) => g.hasMissingVolumes)
    .map((g) => [
      { type: 'string', value: g.name },
      { type: 'string', value: g.primaryAuthor || '' },
      { type: 'string', value: formatVolumeRanges(g.allMissingVolumes) },
      { type: 'number', value: g.allMissingVolumes.length }
    ]);

  return {
    media,
    sheets: [
      { name: 'Inventar', headers: invHeaders, rows: invRows, hasImages: includeCovers && media.length > 0 },
      { name: 'Reihen & Lücken', headers: seriesHeaders, rows: seriesRows, hasImages: false },
      { name: 'Fehlende Bände', headers: missingHeaders, rows: missingRows, hasImages: false }
    ]
  };
}

function makeODS(books, seriesGroups, opts = {}) {
  const wb = buildSheetsData(books, seriesGroups, opts);
  const mimetype = 'application/vnd.oasis.opendocument.spreadsheet';

  const manifestEntries = [
    '<manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/>',
    '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>',
    '<manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>',
    '<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>'
  ];
  for (const m of wb.media) {
    manifestEntries.push(`<manifest:file-entry manifest:full-path="Pictures/${xmlEscape(m.name)}" manifest:media-type="${xmlEscape(m.mime || 'image/jpeg')}"/>`);
  }

  const manifestXml = `<?xml version="1.0" encoding="UTF-8"?>
<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">
${manifestEntries.join('\n')}
</manifest:manifest>`;

  const stylesXml = `<?xml version="1.0" encoding="UTF-8"?>
<office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2">
  <office:styles>
    <style:style style:name="HeaderCell" style:family="table-cell">
      <style:table-cell-properties fo:background-color="#1E2B52" fo:padding="0.12cm"/>
      <style:text-properties fo:color="#FFFFFF" fo:font-weight="bold"/>
    </style:style>
  </office:styles>
</office:document-styles>`;

  const metaXml = `<?xml version="1.0" encoding="UTF-8"?>
<office:document-meta xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" office:version="1.2">
  <office:meta><meta:generator>Folio</meta:generator></office:meta>
</office:document-meta>`;

  const tablesXml = wb.sheets.map((sheet) => {
    const headerCells = sheet.headers
      .map((h) => `<table:table-cell table:style-name="HeaderCell" office:value-type="string"><text:p>${xmlEscape(h)}</text:p></table:table-cell>`)
      .join('');
    const headerRow = `<table:table-row>${headerCells}</table:table-row>`;

    const bodyRows = sheet.rows.map((row) => {
      const rowAttrs = sheet.hasImages ? ' table:style-name="CoverRow"' : '';
      const cells = row.map((cell) => {
        if (cell.type === 'image') {
          if (!cell.imageName) return '<table:table-cell office:value-type="string"/>';
          return `<table:table-cell office:value-type="string"><draw:frame draw:name="${xmlEscape(cell.imageName)}" svg:width="1.6cm" svg:height="2.3cm"><draw:image xlink:href="Pictures/${xmlEscape(cell.imageName)}" xlink:type="simple" xlink:show="embed" xlink:actuate="onLoad"/></draw:frame></table:table-cell>`;
        }
        if (cell.type === 'number') {
          return `<table:table-cell office:value-type="float" office:value="${cell.value}"><text:p>${cell.value}</text:p></table:table-cell>`;
        }
        return `<table:table-cell office:value-type="string"><text:p>${xmlEscape(cell.value)}</text:p></table:table-cell>`;
      }).join('');
      return `<table:table-row${rowAttrs}>${cells}</table:table-row>`;
    }).join('');

    return `<table:table table:name="${xmlEscape(sheet.name)}">${headerRow}${bodyRows}</table:table>`;
  }).join('');

  const contentXml = `<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" office:version="1.2">
  <office:automatic-styles>
    <style:style style:name="CoverRow" style:family="table-row"><style:table-row-properties style:row-height="2.48cm"/></style:style>
  </office:automatic-styles>
  <office:body><office:spreadsheet>${tablesXml}</office:spreadsheet></office:body>
</office:document-content>`;

  const entries = [
    { name: 'mimetype', data: Buffer.from(mimetype, 'ascii'), stored: true },
    { name: 'META-INF/manifest.xml', data: manifestXml },
    { name: 'styles.xml', data: stylesXml },
    { name: 'meta.xml', data: metaXml },
    { name: 'content.xml', data: contentXml },
    ...wb.media.map((m) => ({ name: `Pictures/${m.name}`, data: m.data }))
  ];

  return buildZip(entries);
}

function colLetter(idx) {
  let n = idx + 1;
  let out = '';
  while (n > 0) {
    const rem = (n - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    n = Math.floor((n - 1) / 26);
  }
  return out;
}

function makeXLSX(books, seriesGroups, opts = {}) {
  const wb = buildSheetsData(books, seriesGroups, opts);
  const hasCovers = wb.media.length > 0;

  const contentTypesOverrides = wb.sheets
    .map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`)
    .join('');

  const drawingOverride = hasCovers
    ? '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>'
    : '';

  const contentTypesXml = `<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Default Extension="png" ContentType="image/png"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
  ${contentTypesOverrides}
  ${drawingOverride}
</Types>`;

  const rootRelsXml = `<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>`;

  const wbSheetsXml = wb.sheets
    .map((s, i) => `<sheet name="${xmlEscape(s.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`)
    .join('');

  const workbookXml = `<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>${wbSheetsXml}</sheets>
</workbook>`;

  const wbRelsXml = `<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  ${wb.sheets.map((_, i) => `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('\n  ')}
  <Relationship Id="rId${wb.sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>`;

  const stylesXml = `<?xml version="1.0" encoding="UTF-8"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="2">
    <font><sz val="11"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
  </fonts>
  <fills count="3">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF1E2B52"/></patternFill></fill>
  </fills>
  <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="2">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>
  </cellXfs>
</styleSheet>`;

  const entries = [
    { name: '[Content_Types].xml', data: contentTypesXml },
    { name: '_rels/.rels', data: rootRelsXml },
    { name: 'xl/workbook.xml', data: workbookXml },
    { name: 'xl/_rels/workbook.xml.rels', data: wbRelsXml },
    { name: 'xl/styles.xml', data: stylesXml }
  ];

  wb.sheets.forEach((sheet, sheetIdx) => {
    const isInvWithCovers = sheetIdx === 0 && hasCovers;
    const headerCells = sheet.headers.map((h, cIdx) => {
      const ref = `${colLetter(cIdx)}1`;
      return `<c r="${ref}" t="inlineStr" s="1"><is><t>${xmlEscape(h)}</t></is></c>`;
    }).join('');
    const rowsXml = [`<row r="1" ht="24" customHeight="1">${headerCells}</row>`];

    sheet.rows.forEach((row, rIdx) => {
      const excelRow = rIdx + 2;
      const htAttr = isInvWithCovers ? ' ht="72" customHeight="1"' : '';
      const cellsXml = row.map((cell, cIdx) => {
        const ref = `${colLetter(cIdx)}${excelRow}`;
        if (cell.type === 'number') {
          return `<c r="${ref}" t="n"><v>${cell.value}</v></c>`;
        }
        return `<c r="${ref}" t="inlineStr"><is><t>${xmlEscape(cell.value)}</t></is></c>`;
      }).join('');
      rowsXml.push(`<row r="${excelRow}"${htAttr}>${cellsXml}</row>`);
    });

    const drawingTag = isInvWithCovers ? '<drawing r:id="rId1"/>' : '';
    const sheetXml = `<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheetData>${rowsXml.join('')}</sheetData>
  ${drawingTag}
</worksheet>`;
    entries.push({ name: `xl/worksheets/sheet${sheetIdx + 1}.xml`, data: sheetXml });
  });

  if (hasCovers) {
    entries.push({
      name: 'xl/worksheets/_rels/sheet1.xml.rels',
      data: `<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/>
</Relationships>`
    });

    const drawingRels = wb.media
      .map((m, i) => `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/${xmlEscape(m.name)}"/>`)
      .join('\n  ');
    entries.push({
      name: 'xl/drawings/_rels/drawing1.xml.rels',
      data: `<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  ${drawingRels}
</Relationships>`
    });

    const anchors = wb.media.map((m, i) => {
      const r0 = m.rowIndex; // 0-based row (row 1 = index 1)
      return `<xdr:twoCellAnchor editAs="oneCell">
    <xdr:from><xdr:col>0</xdr:col><xdr:colOff>30000</xdr:colOff><xdr:row>${r0}</xdr:row><xdr:rowOff>30000</xdr:rowOff></xdr:from>
    <xdr:to><xdr:col>0</xdr:col><xdr:colOff>550000</xdr:colOff><xdr:row>${r0}</xdr:row><xdr:rowOff>820000</xdr:rowOff></xdr:to>
    <xdr:pic>
      <xdr:nvPicPr><xdr:cNvPr id="${i + 2}" name="${xmlEscape(m.name)}"/><xdr:cNvPicPr/></xdr:nvPicPr>
      <xdr:blipFill><a:blip r:embed="rId${i + 1}"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>
      <xdr:spPr><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr>
    </xdr:pic>
    <xdr:clientData/>
  </xdr:twoCellAnchor>`;
    }).join('\n');

    entries.push({
      name: 'xl/drawings/drawing1.xml',
      data: `<?xml version="1.0" encoding="UTF-8"?>
<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
${anchors}
</xdr:wsDr>`
    });

    for (const m of wb.media) {
      entries.push({ name: `xl/media/${m.name}`, data: m.data });
    }
  }

  return buildZip(entries);
}

// MARK: - Bidirectional macOS JSON Backup Compatibility

function makeJSONBackup({
  appVersion,
  books,
  seriesMeta,
  categories = null,
  deletedBuiltInCategoryIDs = null
}) {
  const payload = {
    exportedAt: new Date().toISOString(),
    appVersion,
    books: (books || []).map((b) => ({
      id: b.id,
      isbn: b.isbn || '',
      title: b.title || '',
      subtitle: b.subtitle || '',
      authors: b.authors || '',
      publisher: b.publisher || '',
      publishedYear: b.publishedYear || '',
      language: b.language || '',
      pageCount: b.pageCount !== null && b.pageCount !== undefined ? Number(b.pageCount) : null,
      // macOS Swift `Book.CodingKeys` maps `categoryID` <-> JSON key `"bookType"`
      bookType: b.categoryID || b.bookType || 'sonstiges',
      defaultCategoryID: b.defaultCategoryID || '',
      isCategoryLocked: Boolean(b.isCategoryLocked),
      seriesName: b.seriesName || '',
      volumeNumber: b.volumeNumber !== null && b.volumeNumber !== undefined ? Number(b.volumeNumber) : null,
      volumeEndNumber: b.volumeEndNumber !== null && b.volumeEndNumber !== undefined ? Number(b.volumeEndNumber) : null,
      quantity: Math.max(1, Number(b.quantity) || 1),
      coverURL: b.coverURL || '',
      coverFilename: b.coverFilename || '',
      synopsis: b.synopsis || '',
      notes: b.notes || '',
      isFavorite: Boolean(b.isFavorite),
      lookupStatus: b.lookupStatus || 'resolved',
      source: b.source || '',
      addedAt: b.addedAt || new Date().toISOString(),
      updatedAt: b.updatedAt || new Date().toISOString()
    })),
    seriesMeta: (seriesMeta || []).map((m) => ({
      seriesKey: m.seriesKey,
      displayName: m.displayName || '',
      expectedTotalVolumes: m.expectedTotalVolumes ?? null,
      isCompletedSeries: Boolean(m.isCompletedSeries),
      notes: m.notes || ''
    }))
  };

  if (Array.isArray(categories)) {
    payload.categories = categories.map((c) => ({
      id: c.id,
      name: c.name,
      shortName: c.shortName || '',
      symbolName: c.symbolName || 'folder',
      colorKey: c.colorKey || 'blue',
      isBuiltIn: Boolean(c.isBuiltIn)
    }));
  }
  if (Array.isArray(deletedBuiltInCategoryIDs)) {
    payload.deletedBuiltInCategoryIDs = deletedBuiltInCategoryIDs;
  }

  return Buffer.from(JSON.stringify(payload, null, 2), 'utf8');
}

function parseJSONBackup(rawBufferOrString) {
  const text = Buffer.isBuffer(rawBufferOrString) ? rawBufferOrString.toString('utf8') : String(rawBufferOrString || '');
  const parsed = JSON.parse(text);
  if (!parsed || !Array.isArray(parsed.books)) {
    throw new Error('Ungültiges Folio-Backup-Format (books fehlt).');
  }
  return {
    exportedAt: parsed.exportedAt || new Date().toISOString(),
    appVersion: parsed.appVersion || '1.0.0',
    books: parsed.books.map((b) => ({
      id: b.id,
      isbn: b.isbn || '',
      title: b.title || '',
      subtitle: b.subtitle || '',
      authors: b.authors || '',
      publisher: b.publisher || '',
      publishedYear: b.publishedYear || '',
      language: b.language || '',
      pageCount: b.pageCount ?? null,
      categoryID: b.bookType || b.categoryID || 'sonstiges',
      defaultCategoryID: b.defaultCategoryID || '',
      isCategoryLocked: Boolean(b.isCategoryLocked),
      seriesName: b.seriesName || '',
      volumeNumber: b.volumeNumber ?? null,
      volumeEndNumber: b.volumeEndNumber ?? null,
      quantity: Math.max(1, Number(b.quantity) || 1),
      coverURL: b.coverURL || '',
      coverFilename: b.coverFilename || '',
      synopsis: b.synopsis || '',
      notes: b.notes || '',
      isFavorite: Boolean(b.isFavorite),
      lookupStatus: b.lookupStatus || 'resolved',
      source: b.source || '',
      addedAt: b.addedAt || new Date().toISOString(),
      updatedAt: b.updatedAt || new Date().toISOString()
    })),
    seriesMeta: Array.isArray(parsed.seriesMeta) ? parsed.seriesMeta : [],
    categories: Array.isArray(parsed.categories) ? parsed.categories : null,
    deletedBuiltInCategoryIDs: Array.isArray(parsed.deletedBuiltInCategoryIDs) ? parsed.deletedBuiltInCategoryIDs : null
  };
}

module.exports = {
  makeCSV,
  exportCSV,
  makeODS,
  makeXLSX,
  makeJSONBackup,
  parseJSONBackup,
  makeMissingVolumesText,
  formatVolumeRanges,
  sortBooksForExport
};
