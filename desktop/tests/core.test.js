const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const isbnUtils = require('../src/core/isbnUtils');
const volumeParser = require('../src/core/volumeParser');
const bookClassifier = require('../src/core/bookClassifier');
const seriesAnalyzer = require('../src/core/seriesAnalyzer');
const { BookDatabase } = require('../src/core/database');
const exporter = require('../src/core/exporter');
const autoBackup = require('../src/core/autoBackup');
const metadataService = require('../src/core/metadataService');
const updater = require('../src/core/updater');

test('sync-version.js --check matches Sources/Folio/Core/AppVersion.swift', () => {
  const desktopDir = path.resolve(__dirname, '..');
  execFileSync(process.execPath, ['scripts/sync-version.js', '--check'], {
    cwd: desktopDir,
    stdio: 'pipe'
  });
});

test('isbnUtils normalizes ISBN-10, ISBN-13, and batch extraction', () => {
  assert.equal(isbnUtils.normalize('978-3-551-75651-0'), '9783551756510');
  assert.equal(isbnUtils.normalize('3-551-75651-1'), '9783551756510');
  assert.equal(isbnUtils.normalize('0-306-40615-2'), '9780306406157');
  assert.equal(isbnUtils.normalize('9783551756519'), null);

  const list = isbnUtils.extractISBNs('978-3-551-75651-0\n3-551-75651-1, 9783551756527 invalid');
  assert.deepEqual(list, ['9783551756510', '9783551756527']);
});

test('volumeParser handles single volumes, omnibus ranges, decimals, and roman numerals', () => {
  assert.equal(volumeParser.seriesKey('One Piece!'), 'one piece');

  const v1 = volumeParser.parse({ title: 'One Piece, Band 104' });
  assert.equal(v1.seriesName, 'One Piece');
  assert.equal(v1.volumeStart, 104);
  assert.equal(v1.volumeEnd, null);

  const vRange = volumeParser.parse({ title: 'Attack on Titan - Sammelband 1-3' });
  assert.equal(vRange.seriesName, 'Attack on Titan');
  assert.equal(vRange.volumeStart, 1);
  assert.equal(vRange.volumeEnd, 3);

  const vDec = volumeParser.parse({ title: 'Spy x Family 13.5' });
  assert.equal(vDec.volumeStart, 13.5);

  const vRoman = volumeParser.parse({ title: 'Der Wüstenplanet Band II' });
  assert.equal(vRoman.volumeStart, 2);
});

test('bookClassifier classifies Manga, Kinderbuch, Fantasy, Krimi, and Roman', () => {
  assert.equal(bookClassifier.classify({ title: 'One Piece 1', publisher: 'Carlsen Manga' }), 'manga');
  assert.equal(bookClassifier.classify({ title: 'Pettersson und Findus', publisher: 'Oetinger' }), 'kinderbuch');
  assert.equal(bookClassifier.classify({ title: 'Räuber Hotzenplotz', dnbGroup: 'K' }), 'kinderbuch');
  assert.equal(bookClassifier.classify({ title: 'Elantris', subjects: ['High Fantasy'] }), 'fantasy_scifi');
  assert.equal(bookClassifier.classify({ title: 'Der Schatten', subjects: ['Kriminalroman'] }), 'krimi_thriller');
  assert.equal(bookClassifier.classify({ title: 'Der Prozess', dnbGroup: 'B' }), 'roman');
});

test('seriesAnalyzer expands omnibus ranges and finds gaps & follow-ups', () => {
  const books = [
    { id: '1', title: 'Test 1-3', seriesName: 'Test Serie', volumeNumber: 1, volumeEndNumber: 3, quantity: 1, categoryID: 'manga' },
    { id: '2', title: 'Test 5', seriesName: 'Test Serie', volumeNumber: 5, volumeEndNumber: null, quantity: 2, categoryID: 'manga' }
  ];
  const meta = [{ seriesKey: 'test serie', displayName: 'Test Serie', expectedTotalVolumes: 7, isCompletedSeries: true, notes: '' }];
  const groups = seriesAnalyzer.analyze(books, meta);
  assert.equal(groups.length, 1);
  const g = groups[0];
  assert.deepEqual(g.ownedVolumes, [1, 2, 3, 5]);
  assert.deepEqual(g.missingGapVolumes, [4]);
  assert.deepEqual(g.missingFollowUpVolumes, [6, 7]);
  assert.deepEqual(g.allMissingVolumes, [4, 6, 7]);
  assert.equal(g.totalCopies, 3);
});

test('BookDatabase creates identical macOS schema, supports CRUD, categories, and reloads', async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'folio-db-test-'));
  try {
    const db = new BookDatabase(tmpDir);
    await db.open();

    const cols = db.queryAll('PRAGMA table_info(books);').map((r) => r.name);
    for (const expected of ['id', 'isbn', 'title', 'book_type', 'synopsis', 'default_category_id', 'is_category_locked', 'is_favorite']) {
      assert.ok(cols.includes(expected), `Missing column ${expected}`);
    }

    const cats = db.fetchCategories();
    assert.equal(cats.length, 10);

    db.upsertBook({
      id: 'b-1',
      isbn: '9783551756510',
      title: 'One Piece 1',
      categoryID: 'manga',
      defaultCategoryID: 'manga',
      isCategoryLocked: true,
      isFavorite: true,
      seriesName: 'One Piece',
      volumeNumber: 1,
      quantity: 1
    });
    db.upsertCategory({ id: 'custom_1', name: 'Testregal', shortName: 'Test', symbolName: 'star.fill', colorKey: 'indigo', isBuiltIn: false });
    db.deleteCategory('manga', 'custom_1');
    db.close();

    const db2 = new BookDatabase(tmpDir);
    await db2.open();
    const books = db2.fetchAllBooks();
    assert.equal(books.length, 1);
    assert.equal(books[0].categoryID, 'custom_1');
    assert.equal(books[0].isFavorite, true);
    assert.equal(books[0].isCategoryLocked, true);
    assert.deepEqual(db2.fetchDeletedBuiltInCategoryIDs(), ['manga']);

    db2.restoreBuiltInCategories();
    assert.deepEqual(db2.fetchDeletedBuiltInCategoryIDs(), []);
    db2.close();
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('exporter produces macOS-compatible JSON backup, BOM CSV, valid ODS (STORED mimetype at offset 30) & XLSX', () => {
  const books = [
    {
      id: '11111111-1111-1111-1111-111111111111',
      isbn: '9783551756510',
      title: 'One Piece 1',
      subtitle: '',
      authors: 'Eiichiro Oda',
      publisher: 'Carlsen Manga',
      publishedYear: '2001',
      language: 'Deutsch',
      pageCount: 208,
      categoryID: 'manga',
      defaultCategoryID: 'manga',
      isCategoryLocked: false,
      seriesName: 'One Piece',
      volumeNumber: 1,
      volumeEndNumber: null,
      quantity: 1,
      coverURL: '',
      coverFilename: '',
      synopsis: 'Ruffy startet sein Abenteuer.',
      notes: '',
      isFavorite: true,
      lookupStatus: 'resolved',
      source: 'DNB',
      addedAt: '2026-12-06T10:00:00.000Z',
      updatedAt: '2026-12-06T10:00:00.000Z'
    }
  ];
  const groups = seriesAnalyzer.analyze(books, [{ seriesKey: 'one piece', displayName: 'One Piece', expectedTotalVolumes: 3, isCompletedSeries: false, notes: '' }]);

  const jsonBuf = exporter.makeJSONBackup({ appVersion: '1.7.0', books, seriesMeta: [], categories: [], deletedBuiltInCategoryIDs: [] });
  const rawObj = JSON.parse(jsonBuf.toString('utf8'));
  assert.equal(rawObj.books[0].bookType, 'manga');
  const parsed = exporter.parseJSONBackup(jsonBuf);
  assert.equal(parsed.books[0].categoryID, 'manga');
  assert.equal(parsed.books[0].isFavorite, true);

  const csvBuf = exporter.makeCSV(books);
  assert.equal(csvBuf[0], 0xef);
  assert.equal(csvBuf[1], 0xbb);
  assert.equal(csvBuf[2], 0xbf);
  assert.ok(csvBuf.toString('utf8').includes('9783551756510;One Piece 1'));

  const odsBuf = exporter.makeODS(books, groups);
  // OASIS ODF requires uncompressed "mimetype" entry starting at offset 30
  assert.equal(odsBuf.toString('ascii', 0, 2), 'PK');
  assert.equal(odsBuf.toString('ascii', 30, 38), 'mimetype');
  assert.equal(odsBuf.toString('ascii', 38, 38 + 46), 'application/vnd.oasis.opendocument.spreadsheet');

  const xlsxBuf = exporter.makeXLSX(books, groups);
  assert.equal(xlsxBuf.toString('ascii', 0, 2), 'PK');
  assert.ok(xlsxBuf.includes(Buffer.from('xl/workbook.xml')));

  const shopping = exporter.makeMissingVolumesText(groups);
  assert.ok(shopping.includes('Band 2–3'));
});

test('metadataService parses DNB MARC21-XML, filters non-print candidates, and builds affiliate-free shop URLs', () => {
  const sampleXml = `
    <searchRetrieveResponse>
      <records>
        <record>
          <recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim">
              <datafield tag="020" ind1=" " ind2=" "><subfield code="a">9783551756527</subfield></datafield>
              <datafield tag="100" ind1="1" ind2=" "><subfield code="a">Oda, Eiichiro</subfield></datafield>
              <datafield tag="245" ind1="1" ind2="0"><subfield code="a">One Piece</subfield><subfield code="n">2</subfield></datafield>
              <datafield tag="264" ind1=" " ind2="1"><subfield code="b">Carlsen Manga</subfield><subfield code="c">2001</subfield></datafield>
              <datafield tag="300" ind1=" " ind2=" "><subfield code="a">192 Seiten</subfield></datafield>
            </record>
          </recordData>
        </record>
        <record>
          <recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim">
              <datafield tag="020" ind1=" " ind2=" "><subfield code="a">9783551999993</subfield></datafield>
              <datafield tag="245" ind1="1" ind2="0"><subfield code="a">One Piece 2</subfield><subfield code="h">[Elektronische Ressource]</subfield></datafield>
              <datafield tag="338" ind1=" " ind2=" "><subfield code="a">Online-Ressource</subfield></datafield>
            </record>
          </recordData>
        </record>
      </records>
    </searchRetrieveResponse>
  `;
  const candidates = metadataService.extractPrintCandidates(sampleXml);
  assert.equal(candidates.length, 1);
  assert.equal(candidates[0].isbn, '9783551756527');

  const chosen = metadataService.selectBestISBN(candidates, {
    seriesName: 'One Piece',
    volumeNumber: 2,
    preferredPublisher: 'Carlsen Manga',
    preferredAuthor: 'Eiichiro Oda'
  });
  assert.equal(chosen, '9783551756527');

  assert.equal(metadataService.buildOrderURL('amazon', '9783551756527'), 'https://www.amazon.de/s?k=9783551756527&i=stripbooks');
  assert.equal(metadataService.buildOrderURL('thalia', '9783551756527'), 'https://www.thalia.de/suche?sq=9783551756527');
});

test('updater compares SemVer with -dev prereleases and picks right platform assets', () => {
  assert.equal(updater.isVersionNewer('1.7.0', '1.7.0-dev'), true);
  assert.equal(updater.isVersionNewer('1.8.0', '1.7.0'), true);
  assert.equal(updater.isVersionNewer('1.7.0', '1.7.0'), false);

  const assets = [
    { name: 'Folio-v1.7.0-macOS-arm64.zip', browser_download_url: 'https://example.com/mac.zip', size: 10 },
    { name: 'Folio-v1.7.0-Windows-x64-experimental-setup.exe', browser_download_url: 'https://example.com/win.exe', size: 20 },
    { name: 'Folio-v1.7.0-Windows-x64-experimental-portable.zip', browser_download_url: 'https://example.com/win.zip', size: 21 },
    { name: 'Folio-v1.7.0-Linux-x86_64-experimental.AppImage', browser_download_url: 'https://example.com/lin.AppImage', size: 30 },
    { name: 'Folio-v1.7.0-Linux-x86_64-experimental.deb', browser_download_url: 'https://example.com/lin.deb', size: 31 }
  ];
  assert.equal(updater.selectAssetForPlatform(assets, 'win32').name, 'Folio-v1.7.0-Windows-x64-experimental-setup.exe');
  assert.equal(updater.selectAssetForPlatform(assets, 'linux').name, 'Folio-v1.7.0-Linux-x86_64-experimental.AppImage');
  assert.equal(updater.selectAssetForPlatform(assets, 'darwin').name, 'Folio-v1.7.0-macOS-arm64.zip');

  const assetsWithoutMac = assets.filter((a) => !/macos/i.test(a.name));
  assert.equal(updater.selectAssetForPlatform(assetsWithoutMac, 'darwin'), null);
});

test('isbnUtils handles HID ß quirks, ISBN prefixes, Unicode dashes, spaces, and 18-digit add-ons', () => {
  assert.equal(isbnUtils.normalize('978ß2ß88951ß270ß6'), '9782889512706');
  assert.equal(isbnUtils.normalize('ISBN-13: 978-2-88951-270-6'), '9782889512706');
  assert.equal(isbnUtils.normalize('ISBN-10: 3-551-74581-1'), '9783551745811');
  assert.equal(isbnUtils.normalize('978–2–88951–270–6'), '9782889512706');
  assert.equal(isbnUtils.normalize('978 2 88951 270 6'), '9782889512706');
  assert.equal(isbnUtils.normalize('978355174581100795'), '9783551745811');

  const extracted = isbnUtils.extractISBNs('ISBN-13: 978-2-88951-270-6\nBuch: 978 3 551 74581 1\n978ß3ß551ß74582ß8');
  assert.deepEqual(extracted, ['9782889512706', '9783551745811', '9783551745828']);
});

test('metadataService parses Helveticat multi-volume MARC21 without overwriting scanned ISBN', () => {
  const helveticatXml = `
    <searchRetrieveResponse>
      <records><record><recordData>
        <record xmlns="http://www.loc.gov/MARC21/slim">
          <datafield tag="020"><subfield code="a">9782889512706</subfield><subfield code="q">1</subfield><subfield code="q">Broschur</subfield></datafield>
          <datafield tag="020"><subfield code="a">9782889512713</subfield><subfield code="q">2</subfield><subfield code="q">Broschur</subfield></datafield>
          <datafield tag="041"><subfield code="a">ger</subfield><subfield code="h">jpn</subfield></datafield>
          <datafield tag="082"><subfield code="a">741.5</subfield></datafield>
          <datafield tag="100"><subfield code="a">Tsutsui, Taishi</subfield></datafield>
          <datafield tag="245"><subfield code="a">We never learn</subfield></datafield>
          <datafield tag="264"><subfield code="b">Kazé Manga</subfield><subfield code="c">[2019]-</subfield></datafield>
          <datafield tag="490"><subfield code="a">Comedy</subfield></datafield>
          <datafield tag="505"><subfield code="a">1: [2019]. - 187 Seiten</subfield></datafield>
          <datafield tag="505"><subfield code="a">2: [2020]. - 188 Seiten</subfield></datafield>
        </record>
      </recordData></record></records>
    </searchRetrieveResponse>
  `;
  const records = metadataService.parseMarcXMLRecords(helveticatXml);
  assert.equal(records.length, 1);

  const vol1 = metadataService.extractDnbRecordMetadata(records[0], '9782889512706', 'Helveticat (CH)');
  assert.equal(vol1.isbn, '9782889512706');
  assert.equal(vol1.title, 'We never learn');
  assert.equal(vol1.authors, 'Taishi Tsutsui');
  assert.equal(vol1.seriesName, 'We never learn');
  assert.equal(vol1.volumeNumber, 1);
  assert.equal(vol1.publishedYear, '2019');
  assert.equal(vol1.pageCount, 187);
  assert.equal(vol1.bookType, 'manga');
  assert.equal(vol1.source, 'Helveticat (CH)');

  const vol2 = metadataService.extractDnbRecordMetadata(records[0], '9782889512713', 'Helveticat (CH)');
  assert.equal(vol2.isbn, '9782889512713');
  assert.equal(vol2.volumeNumber, 2);
  assert.equal(vol2.publishedYear, '2020');
  assert.equal(vol2.pageCount, 188);
});

test('volumeParser parses parenthesized volumes and metadataService picks best ÖVK record', () => {
  const p1 = volumeParser.parse({ title: 'Horimiya (14)' });
  assert.equal(p1.seriesName, 'Horimiya');
  assert.equal(p1.volumeStart, 14);
  assert.equal(p1.volumeEnd, null);

  const p2 = volumeParser.parse({ title: 'Naruto (1-3)' });
  assert.equal(p2.seriesName, 'Naruto');
  assert.equal(p2.volumeStart, 1);
  assert.equal(p2.volumeEnd, 3);

  const oevkXml = `
    <zs:searchRetrieveResponse xmlns:zs="http://www.loc.gov/zing/srw/">
      <zs:records>
        <zs:record><zs:recordData>
          <record xmlns="http://www.loc.gov/MARC21/slim">
            <datafield tag="020"><subfield code="a">9783770457267</subfield></datafield>
            <datafield tag="245"><subfield code="a">Horimiya</subfield><subfield code="n">14.</subfield><subfield code="p">14.</subfield></datafield>
            <datafield tag="264"><subfield code="c">2021</subfield></datafield>
            <datafield tag="300"><subfield code="a">172 Seiten</subfield></datafield>
          </record>
        </zs:recordData></zs:record>
        <zs:record><zs:recordData>
          <record xmlns="http://www.loc.gov/MARC21/slim">
            <datafield tag="020"><subfield code="a">9783770457267</subfield></datafield>
            <datafield tag="100"><subfield code="a">HERO</subfield></datafield>
            <datafield tag="245"><subfield code="a">Horimiya (14)</subfield></datafield>
            <datafield tag="264"><subfield code="b">Egmont Manga</subfield><subfield code="c">2020</subfield></datafield>
            <datafield tag="300"><subfield code="a">circa 178 ungezählte Seiten</subfield></datafield>
            <datafield tag="490"><subfield code="a">OCLC.OPEN.SL.DomainLayer.Catalogue.SeriesInfo</subfield></datafield>
            <datafield tag="520"><subfield code="a">Kyoko ist in der Schule allen bekannt als klug, hübsch und beliebt.</subfield></datafield>
            <datafield tag="650"><subfield code="a">Manga</subfield></datafield>
          </record>
        </zs:recordData></zs:record>
        <zs:record><zs:recordData>
          <record xmlns="http://www.loc.gov/MARC21/slim">
            <datafield tag="020"><subfield code="a">9783770457267</subfield></datafield>
            <datafield tag="245"><subfield code="a">Horimiya</subfield><subfield code="n">14</subfield><subfield code="p">14</subfield></datafield>
            <datafield tag="264"><subfield code="b">Egmont</subfield><subfield code="c">2020</subfield></datafield>
          </record>
        </zs:recordData></zs:record>
      </zs:records>
    </zs:searchRetrieveResponse>
  `;

  const best = metadataService.selectBestMarcRecord(oevkXml, '9783770457267', 'ÖVK (ÖB)');
  assert.ok(best);
  assert.equal(best.title, 'Horimiya (14)');
  assert.equal(best.pageCount, 178);
  assert.equal(best.seriesName, 'Horimiya');
  assert.equal(best.volumeNumber, 14);
  assert.equal(best.bookType, 'manga');
  assert.ok(best.synopsis.length > 0);
  assert.equal(best.source, 'ÖVK (ÖB)');
});

test('metadataService detects ISBN regions, falls back to 008 language, and parses international catalogs', () => {
  assert.equal(metadataService.detectISBNRegion('9783770457267').region, 'dach');
  assert.equal(metadataService.detectISBNRegion('9782889512706').region, 'francophone');
  assert.equal(metadataService.detectISBNRegion('9791032305690').region, 'francophone');
  assert.equal(metadataService.detectISBNRegion('9780545010221').region, 'english');
  assert.equal(metadataService.detectISBNRegion('9784088820200').region, 'japan');
  assert.equal(metadataService.detectISBNRegion('9789061697008').region, 'netherlands');
  assert.equal(metadataService.detectISBNRegion('9789113084909').region, 'sweden');
  assert.equal(metadataService.detectISBNRegion('9788202564124').region, 'norway');
  assert.equal(metadataService.detectISBNRegion('9788375780635').region, 'poland');
  assert.equal(metadataService.detectISBNRegion('9788804668237').region, 'international');

  assert.deepEqual(metadataService.catalogWavesForRegion('english')[0], ['loc', 'openLibrary']);
  assert.deepEqual(metadataService.catalogWavesForRegion('japan')[0], ['openbd']);
  assert.ok(metadataService.catalogWavesForRegion('francophone')[2].includes('bnf'));

  // MARC21 008 language fallback
  const locXml = `
    <zs:searchRetrieveResponse xmlns:zs="http://www.loc.gov/zing/srw/">
      <zs:records><zs:record><zs:recordData>
        <record xmlns="http://www.loc.gov/MARC21/slim">
          <controlfield tag="008">070607s2007    nyu    d      000 1 eng  </controlfield>
          <datafield tag="020"><subfield code="a">9780545010221</subfield></datafield>
          <datafield tag="100"><subfield code="a">Rowling, J. K.</subfield></datafield>
          <datafield tag="245"><subfield code="a">Harry Potter and the Deathly Hallows /</subfield></datafield>
          <datafield tag="260"><subfield code="b">Arthur A. Levine Books,</subfield><subfield code="c">2007.</subfield></datafield>
          <datafield tag="300"><subfield code="a">759 p.</subfield></datafield>
        </record>
      </zs:recordData></zs:record></zs:records>
    </zs:searchRetrieveResponse>
  `;
  const locMeta = metadataService.selectBestMarcRecord(locXml, '9780545010221', 'Library of Congress (US)');
  assert.equal(locMeta.language, 'Englisch');
  assert.equal(locMeta.pageCount, 759);

  // BnF & KB NL Dublin Core SRU
  const bnfXml = `
    <srw:searchRetrieveResponse xmlns:srw="http://www.loc.gov/zing/srw/">
      <srw:records><srw:record><srw:recordData>
        <oai_dc:dc xmlns:oai_dc="http://www.openarchives.org/OAI/2.0/oai_dc/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <dc:title>Le petit prince / Antoine de Saint-Exupéry</dc:title>
          <dc:creator>Saint-Exupéry, Antoine de (1900-1944). Auteur du texte</dc:creator>
          <dc:publisher>Gallimard (Paris)</dc:publisher>
          <dc:date>2007</dc:date>
          <dc:description>Collection : Folio junior ; 100</dc:description>
          <dc:identifier>ISBN 9782070612758</dc:identifier>
          <dc:format>1 vol. (113 p.)</dc:format>
          <dc:language>fre</dc:language>
        </oai_dc:dc>
      </srw:recordData></srw:record></srw:records>
    </srw:searchRetrieveResponse>
  `;
  const bnf = metadataService.parseDublinCoreSRU(bnfXml, '9782070612758', 'BnF (FR)');
  assert.equal(bnf.title, 'Le petit prince');
  assert.equal(bnf.authors, 'Antoine de Saint-Exupéry');
  assert.equal(bnf.publisher, 'Gallimard');
  assert.equal(bnf.language, 'Französisch');
  assert.equal(bnf.seriesName, 'Folio junior');
  assert.equal(bnf.volumeNumber, 100);

  // openBD JP
  const jp = metadataService.parseOpenBD([{
    summary: {
      isbn: '9784088820200',
      title: 'ne0;lation 3',
      volume: '',
      series: 'ジャンプコミックス',
      publisher: '集英社',
      pubdate: '201907',
      cover: '',
      author: '平尾,友秀 依田,瑞稀'
    }
  }], '9784088820200');
  assert.equal(jp.language, 'Japanisch');
  assert.equal(jp.bookType, 'manga');
  assert.equal(jp.publishedYear, '2019');
  assert.equal(jp.volumeNumber, 3);

  // Libris SE
  const se = metadataService.parseLibrisSE({
    xsearch: {
      list: [{
        title: 'Ringens brödraskap',
        creator: 'Tolkien, J. R. R., 1892-1973, (John Ronald Reuel)',
        publisher: 'Stockholm : Norstedts',
        date: '2019',
        language: 'swe'
      }]
    }
  }, '9789113084909');
  assert.equal(se.language, 'Schwedisch');
  assert.equal(se.publisher, 'Norstedts');
  assert.equal(se.authors, 'J. R. R. Tolkien');

  // BN Poland
  const pl = metadataService.parseBNPoland({
    bibs: [{
      title: 'Ostatnie życzenie / Wiedźmin',
      author: 'Sapkowski, Andrzej (1948- ) SuperNowa Sapkowski, Andrzej (1948- ).',
      publisher: 'SuperNowa SuperNOWA,',
      publicationYear: '2014',
      language: 'polski',
      genre: 'Fantasy Opowiadania i nowele'
    }]
  }, '9788375780635');
  assert.equal(pl.title, 'Ostatnie życzenie');
  assert.equal(pl.authors, 'Andrzej Sapkowski');
  assert.equal(pl.publisher, 'SuperNowa');
  assert.equal(pl.language, 'Polnisch');
  assert.equal(pl.bookType, 'fantasy_scifi');
});

test('JPC parser handles author prefixes, HTML fallback fields, GTIN guard, and DACH routing', () => {
  const html1 = `
    <html><body>
      <script type="application/ld+json">
      {
        "@context": "https://schema.org",
        "@type": "Product",
        "gtin": "9783770426973",
        "image": "https://media1.jpc.de/image/w600/front/0/9783770426973.jpg",
        "subjectOf": {
          "@type": "Book",
          "name": "Yoshi, T: Wenn ich deine Stimme höre... 01",
          "datePublished": "2020-07-02T21:36:43+02:00",
          "keywords": [
            { "code": "Manga", "text": null },
            { "code": "MANG2540", "text": "Manga / Erotik - Hentai, Yaoi, Yuri" }
          ],
          "author": [{ "@type": "Person", "name": "Toriyoshi", "familyName": "Toriyoshi" }],
          "translationOfWork": "Aitsu no Koe wo Kiku Dake de",
          "numberOfPages": 0,
          "publisher": { "@type": "Organization", "name": "Egmont Manga" }
        }
      }
      </script>
      <div><h3>Klappentext</h3><p>Tatsumi fährt total auf die Stimme eines bekannten Synchronsprechers ab. Da seine Schwester Kontakte hat, steht er plötzlich vor ihm.</p></div>
    </body></html>
  `;
  const r1 = metadataService.parseJPC(html1, '9783770426973');
  assert.ok(r1);
  assert.equal(r1.title, 'Wenn ich deine Stimme höre... 01');
  assert.equal(r1.seriesName, 'Wenn ich deine Stimme höre...');
  assert.equal(r1.volumeNumber, 1);
  assert.equal(r1.authors, 'Toriyoshi');
  assert.equal(r1.publisher, 'Egmont Manga');
  assert.equal(r1.publishedYear, '2020');
  assert.equal(r1.originalTitle, 'Aitsu no Koe wo Kiku Dake de');
  assert.equal(r1.language, 'Deutsch');
  assert.equal(r1.bookType, 'manga');
  assert.equal(r1.pageCount, null);
  assert.ok(r1.synopsis.includes('Tatsumi'));
  assert.equal(r1.source, 'JPC (Buchhandel)');

  const html3 = `
    <script type="application/ld+json">
    {
      "@type": "Product",
      "gtin": "9783770458189",
      "subjectOf": {
        "@type": "Book",
        "name": "Beriko, S: Jealousy 01",
        "datePublished": "2019-05-02",
        "author": [{ "@type": "Person", "name": "Scarlet Beriko", "givenName": "Scarlet", "familyName": "Beriko" }],
        "numberOfPages": 0,
        "publisher": { "@type": "Organization", "name": "Egmont Manga" }
      }
    }
    </script>
    <dl><dt>Sprache:</dt><dd>Deutsch</dd><dt>Umfang:</dt><dd>224 Seiten</dd></dl>
  `;
  const r3 = metadataService.parseJPC(html3, '9783770458189');
  assert.equal(r3.title, 'Jealousy 01');
  assert.equal(r3.seriesName, 'Jealousy');
  assert.equal(r3.volumeNumber, 1);
  assert.equal(r3.pageCount, 224);

  // Non-author colons preserved
  const sampleAuthor = [{ name: 'Hajime Isayama', givenName: 'Hajime', familyName: 'Isayama' }];
  assert.equal(metadataService.stripJPCAuthorPrefix('We Never Learn: 01', sampleAuthor), 'We Never Learn: 01');
  assert.equal(metadataService.stripJPCAuthorPrefix('Re:Zero 1', sampleAuthor), 'Re:Zero 1');
  assert.equal(metadataService.stripJPCAuthorPrefix('Attack on Titan: Before the Fall 1', sampleAuthor), 'Attack on Titan: Before the Fall 1');

  // GTIN mismatch rejected
  assert.equal(metadataService.parseJPC(html1, '9783770499999'), null);

  // DACH wave routing includes jpc
  const dachWaves = metadataService.catalogWavesForRegion('dach');
  assert.deepEqual(dachWaves[0], ['dnb']);
  assert.deepEqual(dachWaves[1], ['oevk']);
  assert.ok(dachWaves[3].includes('jpc'));
});

test('sorting supports all 12 book options, all 7 series options, directions, empty sink, and legacy names', () => {
  const sorting = require('../src/renderer/sorting');
  const catMap = {
    manga: { id: 'manga', name: 'Manga' },
    roman: { id: 'roman', name: 'Roman' },
    sachbuch: { id: 'sachbuch', name: 'Sachbuch & Ratgeber' },
    comic: { id: 'comic', name: 'Comic & Graphic Novel' }
  };

  const books = [
    {
      id: 'b1',
      title: 'Alpha Band 2',
      authors: 'Zoe Autor',
      publisher: 'Tokyopop',
      publishedYear: '2022',
      language: 'Englisch',
      pageCount: 220,
      categoryID: 'manga',
      seriesName: 'Alpha',
      volumeNumber: 2,
      quantity: 1,
      isFavorite: false,
      addedAt: '2026-01-01T10:00:00Z',
      updatedAt: '2026-01-03T10:00:00Z'
    },
    {
      id: 'b2',
      title: 'Alpha Band 1',
      authors: 'Anna Autor',
      publisher: 'Carlsen',
      publishedYear: '2018',
      language: 'Deutsch',
      pageCount: 180,
      categoryID: 'roman',
      seriesName: 'Alpha',
      volumeNumber: 1,
      quantity: 3,
      isFavorite: true,
      addedAt: '2026-01-03T10:00:00Z',
      updatedAt: '2026-01-01T10:00:00Z'
    },
    {
      id: 'b3',
      title: 'Beta Einzelband',
      authors: '',
      publisher: '',
      publishedYear: '',
      language: '',
      pageCount: null,
      categoryID: 'sachbuch',
      seriesName: '',
      volumeNumber: null,
      quantity: 2,
      isFavorite: true,
      addedAt: '2026-01-02T10:00:00Z',
      updatedAt: '2026-01-02T10:00:00Z'
    }
  ];

  assert.deepEqual(sorting.sortBooks(books, 'seriesAndVolume', 'asc', catMap).map((b) => b.id), ['b2', 'b1', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'seriesAndVolume', 'desc', catMap).map((b) => b.id), ['b3', 'b1', 'b2']);
  assert.deepEqual(sorting.sortBooks(books, 'title', 'desc', catMap).map((b) => b.id), ['b3', 'b1', 'b2']);
  assert.deepEqual(sorting.sortBooks(books, 'author', 'asc', catMap).map((b) => b.id), ['b2', 'b1', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'author', 'desc', catMap).map((b) => b.id), ['b1', 'b2', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'addedAt', 'desc', catMap).map((b) => b.id), ['b2', 'b3', 'b1']);
  assert.deepEqual(sorting.sortBooks(books, 'updatedAt', 'desc', catMap).map((b) => b.id), ['b1', 'b3', 'b2']);
  assert.deepEqual(sorting.sortBooks(books, 'publishedYear', 'asc', catMap).map((b) => b.id), ['b2', 'b1', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'publisher', 'desc', catMap).map((b) => b.id), ['b1', 'b2', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'pageCount', 'asc', catMap).map((b) => b.id), ['b2', 'b1', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'favorites', 'desc', catMap).map((b) => b.id), ['b2', 'b3', 'b1']);
  assert.deepEqual(sorting.sortBooks(books, 'category', 'asc', catMap).map((b) => b.id), ['b1', 'b2', 'b3']);
  assert.deepEqual(sorting.sortBooks(books, 'quantity', 'desc', catMap).map((b) => b.id), ['b2', 'b3', 'b1']);
  assert.deepEqual(sorting.sortBooks(books, 'language', 'desc', catMap).map((b) => b.id), ['b1', 'b2', 'b3']);

  // Legacy normalization
  assert.equal(sorting.normalizeBookSortOption('titleAsc'), 'title');
  assert.equal(sorting.normalizeBookSortOption('addedDesc'), 'addedAt');
  assert.equal(sorting.normalizeBookSortOption('Titel (A–Z)'), 'title');

  // Series sorting
  const seriesGroups = [
    {
      id: 'beta', name: 'Beta', ownedVolumes: [1, 2, 3], books: [{ addedAt: '2026-01-01T00:00:00Z' }],
      allMissingVolumes: [], missingGapVolumes: [], completionRatio: 1.0, primaryAuthor: 'Alex', dominantCategoryID: 'manga'
    },
    {
      id: 'gamma', name: 'Gamma', ownedVolumes: [1], books: [{ addedAt: '2026-01-05T00:00:00Z' }],
      allMissingVolumes: [2, 3, 4, 5], missingGapVolumes: [], completionRatio: 0.2, primaryAuthor: '', dominantCategoryID: 'comic'
    },
    {
      id: 'alpha', name: 'Alpha', ownedVolumes: [1, 3], books: [{ addedAt: '2026-01-03T00:00:00Z' }],
      allMissingVolumes: [2, 4], missingGapVolumes: [2], completionRatio: 0.5, primaryAuthor: 'Zara', dominantCategoryID: 'roman'
    }
  ];

  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'name', 'asc', catMap).map((g) => g.name), ['Alpha', 'Beta', 'Gamma']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'ownedCount', 'desc', catMap).map((g) => g.name), ['Beta', 'Alpha', 'Gamma']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'missingCount', 'desc', catMap).map((g) => g.name), ['Gamma', 'Alpha', 'Beta']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'completion', 'desc', catMap).map((g) => g.name), ['Beta', 'Alpha', 'Gamma']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'recentlyAdded', 'desc', catMap).map((g) => g.name), ['Gamma', 'Alpha', 'Beta']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'author', 'asc', catMap).map((g) => g.name), ['Beta', 'Alpha', 'Gamma']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'author', 'desc', catMap).map((g) => g.name), ['Alpha', 'Beta', 'Gamma']);
  assert.deepEqual(sorting.sortSeriesGroups(seriesGroups, 'category', 'asc', catMap).map((g) => g.name), ['Gamma', 'Beta', 'Alpha']);
});

test('updater detects Linux package type and selects matching .deb or .AppImage asset', () => {
  assert.equal(updater.detectLinuxPackageType({ APPIMAGE: '/home/u/Tools/Folio.AppImage' }, '/tmp/.mount/folio-desktop'), 'appimage');
  assert.equal(updater.detectLinuxPackageType({}, '/opt/Folio/folio-desktop'), 'deb');
  assert.equal(updater.detectLinuxPackageType({}, '/usr/bin/folio-desktop'), 'deb');
  assert.equal(updater.detectLinuxPackageType({}, '/home/u/dev/electron'), 'appimage');

  const assets = [
    { name: 'Folio-v1.8.3-Linux-x86_64.AppImage', browser_download_url: 'https://example.com/lin.AppImage', size: 30 },
    { name: 'Folio-v1.8.3-Linux-x86_64.deb', browser_download_url: 'https://example.com/lin.deb', size: 31 }
  ];
  assert.equal(updater.selectAssetForPlatform(assets, 'linux', { linuxPackageType: 'appimage' }).name, 'Folio-v1.8.3-Linux-x86_64.AppImage');
  assert.equal(updater.selectAssetForPlatform(assets, 'linux', { linuxPackageType: 'deb' }).name, 'Folio-v1.8.3-Linux-x86_64.deb');

  const onlyAppImage = [assets[0]];
  assert.equal(updater.selectAssetForPlatform(onlyAppImage, 'linux', { linuxPackageType: 'deb' }).name, 'Folio-v1.8.3-Linux-x86_64.AppImage');

  // Also keeps backward compatibility with legacy -experimental Linux asset names
  const legacyAssets = [
    { name: 'Folio-v1.8.1-Linux-x86_64-experimental.AppImage', browser_download_url: 'https://example.com/old.AppImage', size: 30 },
    { name: 'Folio-v1.8.1-Linux-x86_64-experimental.deb', browser_download_url: 'https://example.com/old.deb', size: 31 }
  ];
  assert.equal(updater.selectAssetForPlatform(legacyAssets, 'linux', { linuxPackageType: 'appimage' }).name, 'Folio-v1.8.1-Linux-x86_64-experimental.AppImage');
  assert.equal(updater.selectAssetForPlatform(legacyAssets, 'linux', { linuxPackageType: 'deb' }).name, 'Folio-v1.8.1-Linux-x86_64-experimental.deb');
});

test('BookDatabase coerces empty/NaN optional numbers to null and guards deleting last category', async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'folio-db-guard-'));
  try {
    const db = new BookDatabase(tmpDir);
    await db.open();

    db.upsertBook({
      id: 'b-empty-nums',
      isbn: '9783551756510',
      title: 'Einzelband',
      categoryID: 'roman',
      volumeNumber: '',
      volumeEndNumber: Number.NaN,
      pageCount: '',
      quantity: 1
    });
    db.upsertSeriesMeta({
      seriesKey: 'test',
      displayName: 'Test',
      expectedTotalVolumes: '',
      isCompletedSeries: false,
      notes: ''
    });

    const [book] = db.fetchAllBooks();
    assert.equal(book.volumeNumber, null);
    assert.equal(book.volumeEndNumber, null);
    assert.equal(book.pageCount, null);

    const [meta] = db.fetchAllSeriesMeta();
    assert.equal(meta.expectedTotalVolumes, null);

    // Delete all categories except one; the last remaining category must stay protected
    const cats = db.fetchCategories(false);
    for (const c of cats.slice(1)) {
      assert.equal(db.deleteCategory(c.id, cats[0].id), true);
    }
    assert.equal(db.fetchCategories(false).length, 1);
    assert.equal(db.deleteCategory(cats[0].id, cats[0].id), false);
    assert.equal(db.fetchCategories(false).length, 1);

    db.close();
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('exporter strips illegal XML 1.0 control chars, detects PNG covers, and skips tall ODS rows without covers', () => {
  const zlib = require('node:zlib');
  const extractZipEntryText = (zipBuf, entryName) => {
    let offset = 0;
    while (offset + 30 <= zipBuf.length) {
      if (zipBuf.readUInt32LE(offset) !== 0x04034b50) break;
      const method = zipBuf.readUInt16LE(offset + 8);
      const compSize = zipBuf.readUInt32LE(offset + 18);
      const nameLen = zipBuf.readUInt16LE(offset + 26);
      const extraLen = zipBuf.readUInt16LE(offset + 28);
      const name = zipBuf.toString('utf8', offset + 30, offset + 30 + nameLen);
      const dataStart = offset + 30 + nameLen + extraLen;
      const payload = zipBuf.subarray(dataStart, dataStart + compSize);
      if (name === entryName) {
        return (method === 0 ? payload : zlib.inflateRawSync(payload)).toString('utf8');
      }
      offset = dataStart + compSize;
    }
    return null;
  };

  const dirtyBook = {
    id: '22222222-2222-2222-2222-222222222222',
    isbn: '9783551756510',
    title: 'One\x00Piece\x0BVol\x1F1',
    subtitle: '',
    authors: 'Eiichiro Oda',
    publisher: 'Carlsen',
    publishedYear: '2001',
    language: 'Deutsch',
    pageCount: 200,
    categoryID: 'manga',
    seriesName: 'One Piece',
    volumeNumber: 1,
    volumeEndNumber: null,
    quantity: 1,
    coverFilename: 'fake.png',
    notes: 'Clean\x07Note',
    lookupStatus: 'resolved'
  };

  // 1. includeCovers=true but no cover buffers -> no CoverRow height in ODS
  const odsNoCovers = exporter.makeODS([dirtyBook], [], { includeCovers: true, coverBufferProvider: () => null });
  const odsContentNoCovers = extractZipEntryText(odsNoCovers, 'content.xml');
  assert.ok(odsContentNoCovers);
  assert.ok(!odsContentNoCovers.includes('table:style-name="CoverRow"'));
  assert.ok(odsContentNoCovers.includes('OnePieceVol1'));
  assert.ok(odsContentNoCovers.includes('CleanNote'));
  assert.ok(!/[\x00-\x08\x0B\x0C\x0E-\x1F]/.test(odsContentNoCovers));

  // 2. PNG cover detection in ODS & XLSX
  const fakePng = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00]);
  const odsWithPng = exporter.makeODS([dirtyBook], [], { includeCovers: true, coverBufferProvider: () => fakePng });
  const manifest = extractZipEntryText(odsWithPng, 'META-INF/manifest.xml');
  assert.ok(manifest.includes('Pictures/cover_0001.png'));
  assert.ok(manifest.includes('image/png'));

  const xlsxWithPng = exporter.makeXLSX([dirtyBook], [], { includeCovers: true, coverBufferProvider: () => fakePng });
  const contentTypes = extractZipEntryText(xlsxWithPng, '[Content_Types].xml');
  const sheet1 = extractZipEntryText(xlsxWithPng, 'xl/worksheets/sheet1.xml');
  const drawingRels = extractZipEntryText(xlsxWithPng, 'xl/drawings/_rels/drawing1.xml.rels');
  assert.ok(contentTypes.includes('Extension="png"'));
  assert.ok(drawingRels.includes('../media/cover_0001.png'));
  assert.ok(sheet1.includes('OnePieceVol1'));
  assert.ok(!/[\x00-\x08\x0B\x0C\x0E-\x1F]/.test(sheet1));
});

test('autoBackup handles corrupted timestamps gracefully and rotates old backups', async () => {
  assert.equal(autoBackup.shouldRunScheduledBackup({ enabled: true, folderPath: '/tmp', frequency: 'daily', lastBackupAt: 'not-a-date' }), true);
  assert.equal(autoBackup.shouldRunScheduledBackup({ enabled: true, folderPath: '/tmp', frequency: 'daily', lastBackupAt: new Date().toISOString() }), false);
  assert.equal(autoBackup.shouldRunScheduledBackup({ enabled: false, folderPath: '/tmp', frequency: 'daily', lastBackupAt: null }), false);

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'folio-ab-test-'));
  const backupDir = path.join(tmpDir, 'backups');
  fs.mkdirSync(backupDir, { recursive: true });
  try {
    const db = new BookDatabase(path.join(tmpDir, 'data'));
    await db.open();
    db.upsertBook({ id: 'b-ab', isbn: '9783551756510', title: 'Test Backup', categoryID: 'roman', quantity: 1 });

    // Pre-create two older backups so maxBackups=2 rotates the oldest one
    fs.writeFileSync(path.join(backupDir, 'Folio-AutoBackup-2020-01-01_00-00-01.json'), '{}');
    fs.writeFileSync(path.join(backupDir, 'Folio-AutoBackup-2020-01-02_00-00-01.json'), '{}');

    const res = autoBackup.runAutoBackup({
      db,
      appVersion: '1.8.2',
      settings: {
        autoBackup: {
          enabled: true,
          folderPath: backupDir,
          frequency: 'on_change',
          format: 'json',
          maxBackups: 2,
          includeCovers: false
        }
      }
    });
    assert.equal(res.bookCount, 1);
    const remaining = fs.readdirSync(backupDir).filter((f) => f.endsWith('.json')).sort();
    assert.equal(remaining.length, 2);
    assert.ok(!remaining.includes('Folio-AutoBackup-2020-01-01_00-00-01.json'));
    db.close();
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('updater parses checksum assets, verifies SHA-256 (match & mismatch), rewrites .desktop Exec, and swaps AppImage', async () => {
  const crypto = require('node:crypto');

  // 1. parseLatestReleaseJSON picks matching .sha256 asset URL
  const releaseJson = {
    tag_name: 'v1.8.4',
    name: 'Folio v1.8.4',
    body: 'Auto-Update Release',
    html_url: 'https://github.com/VinceVega01/Folio/releases/tag/v1.8.4',
    assets: [
      { name: 'Folio-v1.8.4-Linux-x86_64.AppImage', browser_download_url: 'https://example.com/Folio-v1.8.4-Linux-x86_64.AppImage', size: 1000 },
      { name: 'Folio-v1.8.4-Linux-x86_64.AppImage.sha256', browser_download_url: 'https://example.com/Folio-v1.8.4-Linux-x86_64.AppImage.sha256', size: 110 },
      { name: 'Folio-v1.8.4-Linux-x86_64.deb', browser_download_url: 'https://example.com/Folio-v1.8.4-Linux-x86_64.deb', size: 900 },
      { name: 'Folio-v1.8.4-Linux-x86_64.deb.sha256', browser_download_url: 'https://example.com/Folio-v1.8.4-Linux-x86_64.deb.sha256', size: 105 }
    ]
  };
  const parsedAppImage = updater.parseLatestReleaseJSON(releaseJson, 'linux', { linuxPackageType: 'appimage' });
  assert.equal(parsedAppImage.assetName, 'Folio-v1.8.4-Linux-x86_64.AppImage');
  assert.equal(parsedAppImage.checksumAssetName, 'Folio-v1.8.4-Linux-x86_64.AppImage.sha256');
  assert.equal(parsedAppImage.checksumAssetURL, 'https://example.com/Folio-v1.8.4-Linux-x86_64.AppImage.sha256');

  const parsedDeb = updater.parseLatestReleaseJSON(releaseJson, 'linux', { linuxPackageType: 'deb' });
  assert.equal(parsedDeb.assetName, 'Folio-v1.8.4-Linux-x86_64.deb');
  assert.equal(parsedDeb.checksumAssetURL, 'https://example.com/Folio-v1.8.4-Linux-x86_64.deb.sha256');

  // 2. SHA-256 parsing & cryptographic file verification (match & mismatch)
  const samplePayload = Buffer.from('folio-binary-payload-v1.8.4');
  const expectedHash = crypto.createHash('sha256').update(samplePayload).digest('hex');
  const wrongHash = '0'.repeat(64);
  assert.equal(updater.parseSha256Text(`${expectedHash}  Folio-v1.8.4-Linux-x86_64.AppImage\n`, 'Folio-v1.8.4-Linux-x86_64.AppImage'), expectedHash);
  assert.equal(updater.parseSha256Text(`${wrongHash} *other.bin\n${expectedHash} *Folio-v1.8.4-Linux-x86_64.AppImage\n`, 'Folio-v1.8.4-Linux-x86_64.AppImage'), expectedHash);
  assert.equal(updater.parseSha256Text('not-a-valid-hash'), null);

  assert.equal(updater.isSafeDownloadURL('https://github.com/VinceVega01/Folio/releases/download/v1.8.4/a.AppImage'), true);
  assert.equal(updater.isSafeDownloadURL('http://insecure.example/a.AppImage'), false);

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'folio-upd-test-'));
  try {
    const toolsDir = path.join(tmpDir, 'Tools');
    const appsDir = path.join(tmpDir, 'applications');
    const deskDir = path.join(tmpDir, 'Desktop');
    fs.mkdirSync(toolsDir, { recursive: true });
    fs.mkdirSync(appsDir, { recursive: true });
    fs.mkdirSync(deskDir, { recursive: true });

    const oldAppImage = path.join(toolsDir, 'Folio-v1.8.3-Linux-x86_64.AppImage');
    const downloadedTmp = path.join(toolsDir, '.folio-update-test.tmp');
    fs.writeFileSync(oldAppImage, 'old-binary');
    fs.writeFileSync(downloadedTmp, samplePayload);

    const okCheck = await updater.verifyFileSha256(downloadedTmp, expectedHash);
    assert.equal(okCheck.ok, true);
    assert.equal(okCheck.actual, expectedHash);

    const badCheck = await updater.verifyFileSha256(downloadedTmp, wrongHash);
    assert.equal(badCheck.ok, false);

    // Prepare .desktop files: two pointing to Folio, one unrelated app
    const folioMenuDesktop = path.join(appsDir, 'folio.desktop');
    const otherMenuDesktop = path.join(appsDir, 'other.desktop');
    const folioDeskShortcut = path.join(deskDir, 'Folio.desktop');
    fs.writeFileSync(folioMenuDesktop, `[Desktop Entry]\nName=Folio\nExec=${oldAppImage} --ozone-platform-hint=auto %U\nType=Application\n`, { mode: 0o755 });
    fs.writeFileSync(otherMenuDesktop, `[Desktop Entry]\nName=Other\nExec=/usr/bin/other-app %U\nType=Application\n`, { mode: 0o644 });
    fs.writeFileSync(folioDeskShortcut, `[Desktop Entry]\nName=Folio\nExec="${oldAppImage}" --ozone-platform-hint=auto %U\nType=Application\n`, { mode: 0o755 });

    // 3. Apply versioned AppImage update -> new filename, .desktop Exec updated, old removed, other untouched
    const applied = updater.applyAppImageUpdate({
      downloadedTempPath: downloadedTmp,
      currentAppImagePath: oldAppImage,
      assetName: 'Folio-v1.8.4-Linux-x86_64.AppImage',
      desktopSearchDirs: [appsDir, deskDir]
    });

    const expectedNewPath = path.join(toolsDir, 'Folio-v1.8.4-Linux-x86_64.AppImage');
    assert.equal(applied.installedPath, expectedNewPath);
    assert.equal(applied.replacedInPlace, false);
    assert.equal(fs.existsSync(expectedNewPath), true);
    assert.equal(fs.existsSync(oldAppImage), false);
    assert.equal(fs.readFileSync(expectedNewPath).equals(samplePayload), true);
    assert.equal(applied.updatedDesktopFiles.length, 2);

    const updatedMenuText = fs.readFileSync(folioMenuDesktop, 'utf8');
    assert.ok(updatedMenuText.includes(`Exec=${expectedNewPath} --ozone-platform-hint=auto %U`));
    const updatedDeskText = fs.readFileSync(folioDeskShortcut, 'utf8');
    assert.ok(updatedDeskText.includes(`Exec=${expectedNewPath} --ozone-platform-hint=auto %U`));
    const untouchedOther = fs.readFileSync(otherMenuDesktop, 'utf8');
    assert.ok(untouchedOther.includes('Exec=/usr/bin/other-app %U'));

    // 4. Generic AppImage name -> in-place atomic replace
    const genericPath = path.join(toolsDir, 'Folio.AppImage');
    const genericTmp = path.join(toolsDir, '.folio-generic.tmp');
    fs.writeFileSync(genericPath, 'old-generic');
    fs.writeFileSync(genericTmp, 'new-generic');
    const inPlace = updater.applyAppImageUpdate({
      downloadedTempPath: genericTmp,
      currentAppImagePath: genericPath,
      assetName: 'Folio-v1.8.4-Linux-x86_64.AppImage',
      desktopSearchDirs: [appsDir]
    });
    assert.equal(inPlace.installedPath, genericPath);
    assert.equal(inPlace.replacedInPlace, true);
    assert.equal(fs.readFileSync(genericPath, 'utf8'), 'new-generic');

    // 5. Capabilities detection
    const capAppImage = updater.getUpdateInstallCapabilities({ platform: 'linux', env: { APPIMAGE: expectedNewPath }, execPath: '/tmp/.mount/folio' });
    assert.equal(capAppImage.mode, 'linux-appimage');
    assert.equal(capAppImage.canAutoInstall, true);
    assert.equal(capAppImage.canBackgroundInstall, true);

    const capDeb = updater.getUpdateInstallCapabilities({ platform: 'linux', env: {}, execPath: '/opt/Folio/folio-desktop' });
    assert.equal(capDeb.mode, 'linux-deb');
    assert.equal(capDeb.canAutoInstall, true);
    assert.equal(capDeb.canBackgroundInstall, false);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
