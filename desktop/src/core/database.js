const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const initSqlJs = require('sql.js');
const { BUILT_IN_CATEGORIES } = require('./constants');

let sqlPromise = null;
function getSQL() {
  if (!sqlPromise) {
    const wasmPath = require.resolve('sql.js/dist/sql-wasm.wasm');
    const wasmBinary = fs.readFileSync(wasmPath);
    sqlPromise = initSqlJs({ wasmBinary });
  }
  return sqlPromise;
}

class BookDatabase {
  constructor(baseDirectory) {
    this.appSupportDirectory = baseDirectory;
    this.databaseURL = path.join(baseDirectory, 'folio.sqlite');
    this.coversDirectory = path.join(baseDirectory, 'covers');
    this.soundsDirectory = path.join(baseDirectory, 'sounds');
    this.settingsPath = path.join(baseDirectory, 'settings.json');
    this.db = null;
  }

  async open() {
    fs.mkdirSync(this.appSupportDirectory, { recursive: true });
    fs.mkdirSync(this.coversDirectory, { recursive: true });
    fs.mkdirSync(this.soundsDirectory, { recursive: true });

    const SQL = await getSQL();
    if (fs.existsSync(this.databaseURL)) {
      const fileBuf = fs.readFileSync(this.databaseURL);
      this.db = new SQL.Database(fileBuf);
    } else {
      this.db = new SQL.Database();
    }

    this.migrate();
    this.persist();
    return this;
  }

  close() {
    if (this.db) {
      this.persist();
      this.db.close();
      this.db = null;
    }
  }

  persist() {
    if (!this.db) return;
    const data = this.db.export();
    const tmpPath = `${this.databaseURL}.tmp`;
    fs.writeFileSync(tmpPath, Buffer.from(data));
    fs.renameSync(tmpPath, this.databaseURL);
  }

  exec(sql, params = []) {
    const stmt = this.db.prepare(sql);
    try {
      stmt.bind(params);
      while (stmt.step()) {
        // exhaust
      }
    } finally {
      stmt.free();
    }
  }

  queryAll(sql, params = []) {
    const stmt = this.db.prepare(sql);
    const rows = [];
    try {
      stmt.bind(params);
      while (stmt.step()) {
        rows.push(stmt.getAsObject());
      }
    } finally {
      stmt.free();
    }
    return rows;
  }

  migrate() {
    this.db.run('PRAGMA foreign_keys = ON;');
    this.db.run(`
      CREATE TABLE IF NOT EXISTS books (
        id TEXT PRIMARY KEY,
        isbn TEXT NOT NULL,
        title TEXT NOT NULL,
        subtitle TEXT NOT NULL DEFAULT '',
        authors TEXT NOT NULL DEFAULT '',
        publisher TEXT NOT NULL DEFAULT '',
        published_year TEXT NOT NULL DEFAULT '',
        language TEXT NOT NULL DEFAULT '',
        page_count INTEGER,
        book_type TEXT NOT NULL DEFAULT 'sonstiges',
        series_name TEXT NOT NULL DEFAULT '',
        volume_number REAL,
        volume_end_number REAL,
        quantity INTEGER NOT NULL DEFAULT 1,
        cover_url TEXT NOT NULL DEFAULT '',
        cover_filename TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        lookup_status TEXT NOT NULL DEFAULT 'resolved',
        source TEXT NOT NULL DEFAULT '',
        added_at REAL NOT NULL,
        updated_at REAL NOT NULL,
        synopsis TEXT NOT NULL DEFAULT '',
        default_category_id TEXT NOT NULL DEFAULT '',
        is_category_locked INTEGER NOT NULL DEFAULT 0,
        is_favorite INTEGER NOT NULL DEFAULT 0
      );
      CREATE INDEX IF NOT EXISTS idx_books_isbn ON books(isbn);
      CREATE INDEX IF NOT EXISTS idx_books_series ON books(series_name);
    `);

    const cols = new Set(this.queryAll('PRAGMA table_info(books);').map((r) => r.name));
    if (!cols.has('synopsis')) {
      this.db.run("ALTER TABLE books ADD COLUMN synopsis TEXT NOT NULL DEFAULT '';");
    }
    if (!cols.has('default_category_id')) {
      this.db.run("ALTER TABLE books ADD COLUMN default_category_id TEXT NOT NULL DEFAULT '';");
    }
    if (!cols.has('is_category_locked')) {
      this.db.run('ALTER TABLE books ADD COLUMN is_category_locked INTEGER NOT NULL DEFAULT 0;');
    }
    if (!cols.has('is_favorite')) {
      this.db.run('ALTER TABLE books ADD COLUMN is_favorite INTEGER NOT NULL DEFAULT 0;');
    }

    this.db.run(`
      CREATE TABLE IF NOT EXISTS series_meta (
        series_key TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        expected_total_volumes INTEGER,
        is_completed_series INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT ''
      );
    `);

    this.db.run(`
      CREATE TABLE IF NOT EXISTS categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        short_name TEXT NOT NULL DEFAULT '',
        symbol_name TEXT NOT NULL DEFAULT 'folder',
        color_key TEXT NOT NULL DEFAULT 'blue',
        is_built_in INTEGER NOT NULL DEFAULT 0,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        sort_index INTEGER NOT NULL DEFAULT 0
      );
    `);

    BUILT_IN_CATEGORIES.forEach((cat, idx) => {
      this.exec(
        `INSERT OR IGNORE INTO categories (
          id, name, short_name, symbol_name, color_key, is_built_in, is_deleted, sort_index
        ) VALUES (?, ?, ?, ?, ?, 1, 0, ?);`,
        [cat.id, cat.name, cat.shortName, cat.symbolName, cat.colorKey, idx]
      );
    });
  }

  // MARK: - Books CRUD

  static rowToBook(r) {
    const addedSec = Number(r.added_at);
    const updatedSec = Number(r.updated_at);
    return {
      id: String(r.id),
      isbn: String(r.isbn || ''),
      title: String(r.title || ''),
      subtitle: String(r.subtitle || ''),
      authors: String(r.authors || ''),
      publisher: String(r.publisher || ''),
      publishedYear: String(r.published_year || ''),
      language: String(r.language || ''),
      pageCount: r.page_count !== null && r.page_count !== undefined ? Number(r.page_count) : null,
      categoryID: String(r.book_type || 'sonstiges'),
      defaultCategoryID: String(r.default_category_id || ''),
      isCategoryLocked: Boolean(Number(r.is_category_locked)),
      seriesName: String(r.series_name || ''),
      volumeNumber: r.volume_number !== null && r.volume_number !== undefined ? Number(r.volume_number) : null,
      volumeEndNumber: r.volume_end_number !== null && r.volume_end_number !== undefined ? Number(r.volume_end_number) : null,
      quantity: Math.max(1, Number(r.quantity) || 1),
      coverURL: String(r.cover_url || ''),
      coverFilename: String(r.cover_filename || ''),
      synopsis: String(r.synopsis || ''),
      notes: String(r.notes || ''),
      isFavorite: Boolean(Number(r.is_favorite)),
      lookupStatus: String(r.lookup_status || 'resolved'),
      source: String(r.source || ''),
      addedAt: Number.isFinite(addedSec) ? new Date(addedSec * 1000).toISOString() : new Date().toISOString(),
      updatedAt: Number.isFinite(updatedSec) ? new Date(updatedSec * 1000).toISOString() : new Date().toISOString()
    };
  }

  static toOptionalNumber(value) {
    if (value === null || value === undefined || value === '') return null;
    const num = Number(value);
    return Number.isFinite(num) ? num : null;
  }

  static toUnixSeconds(isoOrDate) {
    if (typeof isoOrDate === 'number') return isoOrDate;
    const ms = isoOrDate ? Date.parse(isoOrDate) : Date.now();
    return (Number.isFinite(ms) ? ms : Date.now()) / 1000;
  }

  fetchAllBooks() {
    const rows = this.queryAll(`
      SELECT id, isbn, title, subtitle, authors, publisher, published_year, language,
             page_count, book_type, series_name, volume_number, volume_end_number,
             quantity, cover_url, cover_filename, notes, lookup_status, source,
             added_at, updated_at, synopsis, default_category_id, is_category_locked,
             is_favorite
      FROM books
      ORDER BY added_at DESC;
    `);
    return rows.map(BookDatabase.rowToBook);
  }

  _upsertBookStmt(book) {
    const id = book.id || crypto.randomUUID();
    const addedAt = BookDatabase.toUnixSeconds(book.addedAt);
    const updatedAt = BookDatabase.toUnixSeconds(book.updatedAt || new Date().toISOString());
    this.exec(
      `INSERT INTO books (
        id, isbn, title, subtitle, authors, publisher, published_year, language,
        page_count, book_type, series_name, volume_number, volume_end_number,
        quantity, cover_url, cover_filename, notes, lookup_status, source,
        added_at, updated_at, synopsis, default_category_id, is_category_locked,
        is_favorite
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        isbn = excluded.isbn,
        title = excluded.title,
        subtitle = excluded.subtitle,
        authors = excluded.authors,
        publisher = excluded.publisher,
        published_year = excluded.published_year,
        language = excluded.language,
        page_count = excluded.page_count,
        book_type = excluded.book_type,
        series_name = excluded.series_name,
        volume_number = excluded.volume_number,
        volume_end_number = excluded.volume_end_number,
        quantity = excluded.quantity,
        cover_url = excluded.cover_url,
        cover_filename = excluded.cover_filename,
        notes = excluded.notes,
        lookup_status = excluded.lookup_status,
        source = excluded.source,
        updated_at = excluded.updated_at,
        synopsis = excluded.synopsis,
        default_category_id = excluded.default_category_id,
        is_category_locked = excluded.is_category_locked,
        is_favorite = excluded.is_favorite;`,
      [
        id,
        book.isbn || '',
        book.title || '',
        book.subtitle || '',
        book.authors || '',
        book.publisher || '',
        book.publishedYear || '',
        book.language || '',
        BookDatabase.toOptionalNumber(book.pageCount),
        book.categoryID || book.bookType || 'sonstiges',
        book.seriesName || '',
        BookDatabase.toOptionalNumber(book.volumeNumber),
        BookDatabase.toOptionalNumber(book.volumeEndNumber),
        Math.max(1, Number(book.quantity) || 1),
        book.coverURL || '',
        book.coverFilename || '',
        book.notes || '',
        book.lookupStatus || 'resolved',
        book.source || '',
        addedAt,
        updatedAt,
        book.synopsis || '',
        book.defaultCategoryID || '',
        book.isCategoryLocked ? 1 : 0,
        book.isFavorite ? 1 : 0
      ]
    );
    return id;
  }

  upsertBook(book) {
    const id = this._upsertBookStmt(book);
    this.persist();
    return id;
  }

  upsertBooks(books) {
    if (!Array.isArray(books) || books.length === 0) return;
    this.db.run('BEGIN TRANSACTION;');
    try {
      for (const b of books) {
        this._upsertBookStmt(b);
      }
      this.db.run('COMMIT;');
    } catch (err) {
      this.db.run('ROLLBACK;');
      throw err;
    }
    this.persist();
  }

  deleteBook(id) {
    this.exec('DELETE FROM books WHERE id = ?;', [id]);
    this.persist();
  }

  deleteBooks(ids) {
    if (!Array.isArray(ids) || ids.length === 0) return;
    this.db.run('BEGIN TRANSACTION;');
    try {
      for (const id of ids) {
        this.exec('DELETE FROM books WHERE id = ?;', [id]);
      }
      this.db.run('COMMIT;');
    } catch (err) {
      this.db.run('ROLLBACK;');
      throw err;
    }
    this.persist();
  }

  // MARK: - Series Meta

  fetchAllSeriesMeta() {
    const rows = this.queryAll(
      'SELECT series_key, display_name, expected_total_volumes, is_completed_series, notes FROM series_meta;'
    );
    return rows.map((r) => ({
      seriesKey: String(r.series_key),
      displayName: String(r.display_name || ''),
      expectedTotalVolumes:
        r.expected_total_volumes !== null && r.expected_total_volumes !== undefined
          ? Number(r.expected_total_volumes)
          : null,
      isCompletedSeries: Boolean(Number(r.is_completed_series)),
      notes: String(r.notes || '')
    }));
  }

  upsertSeriesMeta(meta) {
    this.exec(
      `INSERT INTO series_meta (
        series_key, display_name, expected_total_volumes, is_completed_series, notes
      ) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(series_key) DO UPDATE SET
        display_name = excluded.display_name,
        expected_total_volumes = excluded.expected_total_volumes,
        is_completed_series = excluded.is_completed_series,
        notes = excluded.notes;`,
      [
        meta.seriesKey,
        meta.displayName || '',
        BookDatabase.toOptionalNumber(meta.expectedTotalVolumes),
        meta.isCompletedSeries ? 1 : 0,
        meta.notes || ''
      ]
    );
    this.persist();
  }

  deleteSeriesMeta(seriesKey) {
    this.exec('DELETE FROM series_meta WHERE series_key = ?;', [seriesKey]);
    this.persist();
  }

  // MARK: - Categories

  fetchCategories(includeDeleted = false) {
    const sql = includeDeleted
      ? 'SELECT id, name, short_name, symbol_name, color_key, is_built_in, is_deleted, sort_index FROM categories ORDER BY sort_index ASC, name ASC;'
      : 'SELECT id, name, short_name, symbol_name, color_key, is_built_in, is_deleted, sort_index FROM categories WHERE is_deleted = 0 ORDER BY sort_index ASC, name ASC;';
    return this.queryAll(sql).map((r) => ({
      id: String(r.id),
      name: String(r.name),
      shortName: String(r.short_name || ''),
      symbolName: String(r.symbol_name || 'folder'),
      colorKey: String(r.color_key || 'blue'),
      isBuiltIn: Boolean(Number(r.is_built_in)),
      isDeleted: Boolean(Number(r.is_deleted)),
      sortIndex: Number(r.sort_index) || 0
    }));
  }

  fetchDeletedBuiltInCategoryIDs() {
    return this.queryAll('SELECT id FROM categories WHERE is_built_in = 1 AND is_deleted = 1;').map((r) => String(r.id));
  }

  upsertCategory(category, sortIndex = null) {
    const existing = this.queryAll('SELECT sort_index, is_built_in FROM categories WHERE id = ?;', [category.id]);
    const nextIndex = sortIndex !== null
      ? sortIndex
      : existing.length > 0
        ? Number(existing[0].sort_index)
        : (this.queryAll('SELECT COALESCE(MAX(sort_index), -1) + 1 AS nextIdx FROM categories;')[0]?.nextIdx || 0);
    const isBuiltIn = existing.length > 0 ? Number(existing[0].is_built_in) : (category.isBuiltIn ? 1 : 0);

    this.exec(
      `INSERT INTO categories (
        id, name, short_name, symbol_name, color_key, is_built_in, is_deleted, sort_index
      ) VALUES (?, ?, ?, ?, ?, ?, 0, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name,
        short_name = excluded.short_name,
        symbol_name = excluded.symbol_name,
        color_key = excluded.color_key,
        is_deleted = 0,
        sort_index = excluded.sort_index;`,
      [
        category.id,
        category.name,
        category.shortName || '',
        category.symbolName || 'folder',
        category.colorKey || 'blue',
        isBuiltIn,
        nextIndex
      ]
    );
    this.persist();
  }

  deleteCategory(categoryId, fallbackCategoryId = 'sonstiges') {
    const active = this.fetchCategories(false);
    if (active.length <= 1) return false;
    const rows = this.queryAll('SELECT is_built_in FROM categories WHERE id = ?;', [categoryId]);
    if (rows.length === 0) return false;
    const isBuiltIn = Boolean(Number(rows[0].is_built_in));
    let targetFallback = fallbackCategoryId;
    if (!targetFallback || targetFallback === categoryId || !active.some((c) => c.id === targetFallback)) {
      const alt = active.find((c) => c.id !== categoryId);
      if (!alt) return false;
      targetFallback = alt.id;
    }

    this.db.run('BEGIN TRANSACTION;');
    try {
      this.exec(
        `UPDATE books SET book_type = ?, default_category_id = CASE WHEN default_category_id = ? THEN ? ELSE default_category_id END WHERE book_type = ?;`,
        [targetFallback, categoryId, targetFallback, categoryId]
      );
      if (isBuiltIn) {
        this.exec('UPDATE categories SET is_deleted = 1 WHERE id = ?;', [categoryId]);
      } else {
        this.exec('DELETE FROM categories WHERE id = ?;', [categoryId]);
      }
      this.db.run('COMMIT;');
    } catch (err) {
      this.db.run('ROLLBACK;');
      throw err;
    }
    this.persist();
    return true;
  }

  restoreBuiltInCategories() {
    BUILT_IN_CATEGORIES.forEach((cat, idx) => {
      this.exec(
        `INSERT INTO categories (
          id, name, short_name, symbol_name, color_key, is_built_in, is_deleted, sort_index
        ) VALUES (?, ?, ?, ?, ?, 1, 0, ?)
        ON CONFLICT(id) DO UPDATE SET is_deleted = 0;`,
        [cat.id, cat.name, cat.shortName, cat.symbolName, cat.colorKey, idx]
      );
    });
    this.persist();
  }

  markBuiltInCategoriesDeleted(ids) {
    if (!Array.isArray(ids)) return;
    for (const id of ids) {
      this.exec('UPDATE categories SET is_deleted = 1 WHERE id = ? AND is_built_in = 1;', [id]);
    }
    this.persist();
  }

  // MARK: - Covers

  saveCoverBuffer(bookId, buffer) {
    if (!buffer || buffer.length < 100) return '';
    const filename = `${bookId}.jpg`;
    const filePath = path.join(this.coversDirectory, filename);
    fs.writeFileSync(filePath, buffer);
    return filename;
  }

  getCoverPath(coverFilename) {
    if (!coverFilename) return null;
    const safeName = path.basename(coverFilename);
    const full = path.join(this.coversDirectory, safeName);
    return fs.existsSync(full) ? full : null;
  }

  readCoverDataURL(coverFilename) {
    const full = this.getCoverPath(coverFilename);
    if (!full) return null;
    const buf = fs.readFileSync(full);
    const ext = path.extname(full).toLowerCase();
    const mime = ext === '.png' ? 'image/png' : 'image/jpeg';
    return `data:${mime};base64,${buf.toString('base64')}`;
  }

  deleteCoverFile(coverFilename) {
    const full = this.getCoverPath(coverFilename);
    if (full && fs.existsSync(full)) {
      fs.unlinkSync(full);
    }
  }

  // MARK: - Settings JSON

  loadSettings() {
    const defaults = {
      incrementOnDuplicate: false,
      soundEnabled: true,
      isScannerArmed: true,
      displayMode: 'grid',
      sortOption: 'seriesAndVolume',
      sortDirection: 'asc',
      seriesSortOption: 'name',
      seriesSortDirection: 'asc',
      categorySortMode: 'default',
      manualCategoryOrder: [],
      onlineSearchLanguage: 'de',
      preferredBookStore: 'amazon',
      exportIncludeCovers: true,
      autoUpdateInstall: true,
      theme: 'system',
      soundSettings: {
        accepted: 'beep',
        duplicate: 'doubleBeep',
        notFound: 'horn',
        invalid: 'errorLow',
        customFiles: {}
      },
      autoBackup: {
        enabled: false,
        folderPath: '',
        frequency: 'on_change',
        format: 'json',
        maxBackups: 10,
        includeCovers: false,
        lastBackupAt: null,
        lastBackupStatus: ''
      }
    };
    try {
      if (!fs.existsSync(this.settingsPath)) return defaults;
      const parsed = JSON.parse(fs.readFileSync(this.settingsPath, 'utf8'));
      return {
        ...defaults,
        ...parsed,
        soundSettings: { ...defaults.soundSettings, ...(parsed.soundSettings || {}) },
        autoBackup: { ...defaults.autoBackup, ...(parsed.autoBackup || {}) }
      };
    } catch {
      return defaults;
    }
  }

  saveSettings(settings) {
    const tmp = `${this.settingsPath}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(settings, null, 2), 'utf8');
    fs.renameSync(tmp, this.settingsPath);
  }
}

module.exports = { BookDatabase };
