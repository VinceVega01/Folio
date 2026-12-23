const path = require('path');
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const { execFile } = require('child_process');
const { app, BrowserWindow, ipcMain, dialog, shell, Menu, protocol, net, screen, nativeTheme } = require('electron');
const { pathToFileURL } = require('url');

const pkg = require('../../package.json');
const { BookDatabase } = require('../core/database');
const isbnUtils = require('../core/isbnUtils');
const volumeParser = require('../core/volumeParser');
const seriesAnalyzer = require('../core/seriesAnalyzer');
const metadataService = require('../core/metadataService');
const exporter = require('../core/exporter');
const autoBackup = require('../core/autoBackup');
const updater = require('../core/updater');
const constants = require('../core/constants');

let mainWindow = null;
let db = null;
let autoBackupDebounceTimer = null;
let windowStateSaveTimer = null;
let activeUpdatePromise = null;
let pendingRelaunchUpdate = null;

if (process.platform === 'linux') {
  if (!app.commandLine.hasSwitch('ozone-platform') && !app.commandLine.hasSwitch('ozone-platform-hint')) {
    app.commandLine.appendSwitch('ozone-platform-hint', 'auto');
  }
}

const gotSingleInstanceLock = app.requestSingleInstanceLock();
if (!gotSingleInstanceLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    if (!mainWindow || mainWindow.isDestroyed()) return;
    if (mainWindow.isMinimized()) mainWindow.restore();
    if (!mainWindow.isVisible()) mainWindow.show();
    mainWindow.focus();
  });
}

// Register custom protocol for fast local cover & sound loading
protocol.registerSchemesAsPrivileged([
  {
    scheme: 'folio-media',
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      corsEnabled: true,
      stream: true
    }
  }
]);

function getDataDirectory() {
  return path.join(app.getPath('appData'), 'Folio');
}

function getDefaultDocumentsDir() {
  try {
    const docs = app.getPath('documents');
    if (docs && fs.existsSync(docs)) return docs;
  } catch {
    // fallback below
  }
  return app.getPath('home');
}

function broadcastStateChanged() {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('folio:state-changed');
  }
}

function sendUpdateProgress(payload) {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('folio:update-progress', payload);
  }
}

function runExecFile(cmd, args, options = {}) {
  return new Promise((resolve, reject) => {
    execFile(cmd, args, options, (err, stdout, stderr) => {
      if (err) {
        err.stdout = stdout;
        err.stderr = stderr;
        reject(err);
        return;
      }
      resolve({ stdout, stderr });
    });
  });
}

function relaunchIntoExecutable(execPath) {
  const args = process.platform === 'linux' ? ['--ozone-platform-hint=auto'] : [];
  if (execPath) {
    app.relaunch({ execPath, args });
  } else {
    app.relaunch({ args });
  }
  app.exit(0);
}

async function performUpdateInstall(release, options = {}) {
  const silent = Boolean(options.silent);
  const autoRelaunch = Boolean(options.autoRelaunch);
  const caps = updater.getUpdateInstallCapabilities();

  if (!release || !release.assetDownloadURL || !release.assetName) {
    return { status: 'failed', error: 'Keine passende Update-Datei im GitHub-Release gefunden.' };
  }
  if (!caps.canAutoInstall) {
    return { status: 'failed', error: 'Automatische Installation wird in dieser Umgebung nicht unterstützt.' };
  }
  if (silent && !caps.canBackgroundInstall) {
    return { status: 'skipped', reason: 'background_not_supported' };
  }

  const userAgent = `Folio/${pkg.version} (${process.platform})`;
  let tempDownloadPath = '';

  try {
    if (caps.mode === 'linux-appimage') {
      const dir = path.dirname(caps.currentAppImagePath);
      tempDownloadPath = path.join(dir, `.folio-update-${process.pid}-${Date.now()}.tmp`);
    } else {
      const safeName = path.basename(release.assetName) || `folio-update-${Date.now()}`;
      tempDownloadPath = path.join(os.tmpdir(), safeName);
    }

    sendUpdateProgress({
      stage: 'downloading',
      version: release.version,
      percent: 0,
      receivedBytes: 0,
      totalBytes: Number(release.assetSizeBytes) || 0,
      silent
    });

    const dl = await updater.downloadFileWithProgress({
      url: release.assetDownloadURL,
      destPath: tempDownloadPath,
      userAgent,
      onProgress: (p) => {
        sendUpdateProgress({
          stage: 'downloading',
          version: release.version,
          percent: p.percent,
          receivedBytes: p.receivedBytes,
          totalBytes: p.totalBytes || Number(release.assetSizeBytes) || 0,
          silent
        });
      }
    });

    let sha256Verified = false;
    if (release.checksumAssetURL) {
      sendUpdateProgress({ stage: 'verifying', version: release.version, percent: 100, silent });
      const expectedSha = await updater.fetchExpectedSha256(release.checksumAssetURL, release.assetName, userAgent);
      if (dl.sha256 !== expectedSha) {
        try { if (fs.existsSync(tempDownloadPath)) fs.unlinkSync(tempDownloadPath); } catch { /* ignore */ }
        const msg = 'SHA-256-Prüfsumme stimmt nicht überein! Update wurde aus Sicherheitsgründen abgebrochen.';
        sendUpdateProgress({ stage: 'error', version: release.version, message: msg, silent });
        return { status: 'failed', error: msg };
      }
      sha256Verified = true;
    }

    sendUpdateProgress({ stage: 'installing', version: release.version, percent: 100, silent });

    if (caps.mode === 'linux-appimage') {
      const desktopSearchDirs = [
        path.join(app.getPath('home'), '.local', 'share', 'applications')
      ];
      try {
        const desktopDir = app.getPath('desktop');
        if (desktopDir) desktopSearchDirs.push(desktopDir);
      } catch {
        // ignore missing desktop dir
      }

      const applied = updater.applyAppImageUpdate({
        downloadedTempPath: tempDownloadPath,
        currentAppImagePath: caps.currentAppImagePath,
        assetName: release.assetName,
        desktopSearchDirs
      });

      if (applied.updatedDesktopFiles.length > 0) {
        runExecFile('update-desktop-database', [path.join(app.getPath('home'), '.local', 'share', 'applications')]).catch(() => {});
      }

      pendingRelaunchUpdate = {
        version: release.version,
        tagName: release.tagName,
        execPath: applied.installedPath,
        sha256Verified
      };

      sendUpdateProgress({
        stage: 'ready',
        version: release.version,
        tagName: release.tagName,
        sha256Verified,
        silent
      });

      if (autoRelaunch) {
        setTimeout(() => relaunchIntoExecutable(applied.installedPath), 250);
      }

      return {
        status: 'installed',
        mode: caps.mode,
        version: release.version,
        tagName: release.tagName,
        installedPath: applied.installedPath,
        updatedDesktopFiles: applied.updatedDesktopFiles,
        sha256Verified,
        relaunching: autoRelaunch
      };
    }

    if (caps.mode === 'linux-deb') {
      try {
        await runExecFile('pkexec', ['apt-get', 'install', '-y', '--allow-downgrades', tempDownloadPath], {
          timeout: 300000
        });
      } catch (err) {
        const cancelled = err.code === 126 || err.code === 127;
        const msg = cancelled
          ? 'System-Installation abgebrochen oder keine Berechtigung.'
          : `Paketinstallation fehlgeschlagen: ${(err.stderr || err.message || '').trim().slice(0, 220)}`;
        sendUpdateProgress({ stage: 'error', version: release.version, message: msg, silent });
        return { status: 'failed', error: msg };
      } finally {
        try { if (fs.existsSync(tempDownloadPath)) fs.unlinkSync(tempDownloadPath); } catch { /* ignore */ }
      }

      const debExec = fs.existsSync('/opt/Folio/folio-desktop') ? '/opt/Folio/folio-desktop' : process.execPath;
      pendingRelaunchUpdate = {
        version: release.version,
        tagName: release.tagName,
        execPath: debExec,
        sha256Verified
      };

      sendUpdateProgress({
        stage: 'ready',
        version: release.version,
        tagName: release.tagName,
        sha256Verified,
        silent
      });

      if (autoRelaunch) {
        setTimeout(() => relaunchIntoExecutable(debExec), 250);
      }

      return {
        status: 'installed',
        mode: caps.mode,
        version: release.version,
        tagName: release.tagName,
        installedPath: debExec,
        sha256Verified,
        relaunching: autoRelaunch
      };
    }

    if (caps.mode === 'win32-installer') {
      const openErr = await shell.openPath(tempDownloadPath);
      if (openErr) {
        const msg = `Installer konnte nicht gestartet werden: ${openErr}`;
        sendUpdateProgress({ stage: 'error', version: release.version, message: msg, silent });
        return { status: 'failed', error: msg };
      }
      sendUpdateProgress({
        stage: 'ready',
        version: release.version,
        tagName: release.tagName,
        sha256Verified,
        silent
      });
      if (autoRelaunch) {
        setTimeout(() => app.quit(), 400);
      }
      return {
        status: 'installer_launched',
        mode: caps.mode,
        version: release.version,
        tagName: release.tagName,
        installedPath: tempDownloadPath,
        sha256Verified,
        relaunching: autoRelaunch
      };
    }

    return { status: 'failed', error: 'Unbekannter Update-Modus.' };
  } catch (err) {
    if (tempDownloadPath) {
      try { if (fs.existsSync(tempDownloadPath)) fs.unlinkSync(tempDownloadPath); } catch { /* ignore */ }
    }
    const msg = err.message || 'Update fehlgeschlagen.';
    sendUpdateProgress({ stage: 'error', version: release.version, message: msg, silent });
    return { status: 'failed', error: msg };
  }
}

function scheduleAutoBackupIfNeeded() {
  if (!db) return;
  const settings = db.loadSettings();
  const cfg = settings.autoBackup || {};
  if (!cfg.enabled || !cfg.folderPath || cfg.frequency !== 'on_change') return;

  if (autoBackupDebounceTimer) clearTimeout(autoBackupDebounceTimer);
  autoBackupDebounceTimer = setTimeout(() => {
    autoBackupDebounceTimer = null;
    if (!db) return;
    const latestSettings = db.loadSettings();
    const latestCfg = latestSettings.autoBackup || {};
    if (!latestCfg.enabled || !latestCfg.folderPath || latestCfg.frequency !== 'on_change') return;
    try {
      const result = autoBackup.runAutoBackup({ db, appVersion: pkg.version, settings: latestSettings });
      latestSettings.autoBackup.lastBackupAt = result.backupAt;
      latestSettings.autoBackup.lastBackupStatus = `Gesichert (${result.bookCount} Bücher)`;
      db.saveSettings(latestSettings);
      broadcastStateChanged();
    } catch (err) {
      latestSettings.autoBackup.lastBackupStatus = `Fehler: ${err.message}`;
      db.saveSettings(latestSettings);
    }
  }, 3000);
}

function resolveInitialWindowBounds(saved) {
  const defaults = { width: 1280, height: 820, isMaximized: false };
  if (!saved || typeof saved !== 'object') return defaults;
  const width = Math.max(960, Math.min(3840, Number(saved.width) || defaults.width));
  const height = Math.max(640, Math.min(2160, Number(saved.height) || defaults.height));
  const isMaximized = Boolean(saved.isMaximized);

  if (Number.isFinite(saved.x) && Number.isFinite(saved.y)) {
    const visible = screen.getAllDisplays().some((d) => {
      const wa = d.workArea;
      const right = saved.x + width;
      const bottom = saved.y + height;
      return right > wa.x + 80 && saved.x < wa.x + wa.width - 80 && bottom > wa.y + 80 && saved.y < wa.y + wa.height - 80;
    });
    if (visible) {
      return { width, height, x: Math.round(saved.x), y: Math.round(saved.y), isMaximized };
    }
  }
  return { width, height, isMaximized };
}

function saveCurrentWindowState() {
  if (!db || !mainWindow || mainWindow.isDestroyed()) return;
  try {
    const isMaximized = mainWindow.isMaximized();
    const bounds = isMaximized ? mainWindow.getNormalBounds() : mainWindow.getBounds();
    const settings = db.loadSettings();
    settings.windowState = {
      width: bounds.width,
      height: bounds.height,
      x: bounds.x,
      y: bounds.y,
      isMaximized
    };
    db.saveSettings(settings);
  } catch {
    // ignore window state persistence failure
  }
}

function scheduleSaveWindowState() {
  if (windowStateSaveTimer) clearTimeout(windowStateSaveTimer);
  windowStateSaveTimer = setTimeout(() => {
    windowStateSaveTimer = null;
    saveCurrentWindowState();
  }, 400);
}

function createWindow() {
  const iconPath = path.join(__dirname, '../../assets/icon.png');
  const settings = db ? db.loadSettings() : {};
  const initialBounds = resolveInitialWindowBounds(settings.windowState);
  const preferDark = settings.theme === 'dark' || (settings.theme !== 'light' && nativeTheme.shouldUseDarkColors);

  mainWindow = new BrowserWindow({
    width: initialBounds.width,
    height: initialBounds.height,
    ...(Number.isFinite(initialBounds.x) && Number.isFinite(initialBounds.y)
      ? { x: initialBounds.x, y: initialBounds.y }
      : {}),
    minWidth: 960,
    minHeight: 640,
    show: false,
    backgroundColor: preferDark ? '#12151d' : '#f4f5f8',
    title: 'Folio',
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });

  mainWindow.once('ready-to-show', () => {
    if (!mainWindow || mainWindow.isDestroyed()) return;
    if (initialBounds.isMaximized) mainWindow.maximize();
    mainWindow.show();
  });

  mainWindow.on('resize', scheduleSaveWindowState);
  mainWindow.on('move', scheduleSaveWindowState);
  mainWindow.on('maximize', scheduleSaveWindowState);
  mainWindow.on('unmaximize', scheduleSaveWindowState);
  mainWindow.on('close', saveCurrentWindowState);
  mainWindow.on('closed', () => {
    mainWindow = null;
  });

  mainWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  mainWindow.webContents.on('will-navigate', (event, url) => {
    if (!url.startsWith('file://')) {
      event.preventDefault();
    }
  });

  mainWindow.loadFile(path.join(__dirname, '../renderer/index.html'));

  const menuTemplate = [
    {
      label: 'Datei',
      submenu: [
        {
          label: 'Exportieren …',
          accelerator: 'CmdOrCtrl+E',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'open-export')
        },
        {
          label: 'JSON-Backup sichern …',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'backup-json')
        },
        {
          label: 'JSON-Backup wiederherstellen …',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'restore-json')
        },
        { type: 'separator' },
        { role: 'quit', label: 'Beenden' }
      ]
    },
    {
      label: 'Bearbeiten',
      submenu: [
        { role: 'undo', label: 'Rückgängig' },
        { role: 'redo', label: 'Wiederholen' },
        { type: 'separator' },
        { role: 'cut', label: 'Ausschneiden' },
        { role: 'copy', label: 'Kopieren' },
        { role: 'paste', label: 'Einfügen' },
        { role: 'selectAll', label: 'Alles auswählen' }
      ]
    },
    {
      label: 'Bücher',
      submenu: [
        {
          label: 'Online suchen …',
          accelerator: 'CmdOrCtrl+K',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'open-online-search')
        },
        {
          label: 'Stapel-Import …',
          accelerator: 'CmdOrCtrl+I',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'open-batch-import')
        },
        {
          label: 'Einstellungen',
          accelerator: 'CmdOrCtrl+,',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'open-settings')
        }
      ]
    },
    {
      label: 'Ansicht',
      submenu: [
        { role: 'reload', label: 'Neu laden' },
        { role: 'toggleDevTools', label: 'Entwicklerwerkzeuge' },
        { type: 'separator' },
        { role: 'resetZoom', label: 'Originalgröße' },
        { role: 'zoomIn', label: 'Vergrößern' },
        { role: 'zoomOut', label: 'Verkleinern' },
        { type: 'separator' },
        { role: 'togglefullscreen', label: 'Vollbild' }
      ]
    },
    {
      label: 'Hilfe',
      submenu: [
        {
          label: 'Nach Updates suchen …',
          click: () => mainWindow?.webContents.send('folio:menu-action', 'check-updates')
        },
        {
          label: 'Feedback senden (Google Forms)',
          click: () => shell.openExternal(constants.FEEDBACK_URL)
        },
        {
          label: 'GitHub Releases öffnen',
          click: () => shell.openExternal(constants.RELEASES_PAGE_URL)
        }
      ]
    }
  ];

  const menu = Menu.buildFromTemplate(menuTemplate);
  Menu.setApplicationMenu(menu);
}

function getAllStatePayload() {
  const books = db.fetchAllBooks();
  const seriesMeta = db.fetchAllSeriesMeta();
  const categories = db.fetchCategories(false);
  const deletedBuiltIns = db.fetchDeletedBuiltInCategoryIDs();
  const settings = db.loadSettings();
  const seriesGroups = seriesAnalyzer.analyze(books, seriesMeta);

  return {
    appVersion: pkg.version,
    platform: process.platform,
    arch: process.arch,
    dataDirectory: db.appSupportDirectory,
    updateCapabilities: updater.getUpdateInstallCapabilities(),
    pendingRelaunchUpdate,
    books,
    seriesMeta,
    categories,
    deletedBuiltIns,
    seriesGroups,
    settings,
    constants: {
      CATEGORY_COLORS: constants.CATEGORY_COLORS,
      CURATED_SYMBOLS: constants.CURATED_SYMBOLS,
      BOOK_ORDER_STORES: constants.BOOK_ORDER_STORES,
      LOOKUP_STATUS_LABELS: constants.LOOKUP_STATUS_LABELS,
      FEEDBACK_URL: constants.FEEDBACK_URL,
      RELEASES_PAGE_URL: constants.RELEASES_PAGE_URL,
      REPOSITORY_URL: constants.REPOSITORY_URL
    }
  };
}

function registerIPC() {
  ipcMain.handle('folio:get-state', () => getAllStatePayload());

  ipcMain.handle('folio:save-settings', (_, nextSettings) => {
    const current = db.loadSettings();
    const merged = {
      ...current,
      ...nextSettings,
      soundSettings: { ...current.soundSettings, ...(nextSettings.soundSettings || {}) },
      autoBackup: { ...current.autoBackup, ...(nextSettings.autoBackup || {}) }
    };
    db.saveSettings(merged);
    return merged;
  });

  ipcMain.handle('folio:scan-isbn', async (_, rawCode) => {
    const norm = isbnUtils.normalize(rawCode);
    if (!norm) {
      return { status: 'invalid', message: `Ungültige ISBN: ${rawCode}` };
    }

    const existing = db.fetchAllBooks().find((b) => b.isbn === norm);
    const settings = db.loadSettings();

    if (existing) {
      if (settings.incrementOnDuplicate) {
        const updated = {
          ...existing,
          quantity: (Number(existing.quantity) || 1) + 1,
          updatedAt: new Date().toISOString()
        };
        db.upsertBook(updated);
        scheduleAutoBackupIfNeeded();
        return { status: 'duplicate_incremented', book: updated };
      }
      return { status: 'duplicate', book: existing };
    }

    const id = crypto.randomUUID();
    const now = new Date().toISOString();
    const meta = await metadataService.lookupByISBN(norm);

    if (!meta) {
      const placeholder = {
        id,
        isbn: norm,
        title: `Unbekanntes Buch (${norm})`,
        subtitle: '',
        authors: '',
        publisher: '',
        publishedYear: '',
        language: '',
        pageCount: null,
        categoryID: 'sonstiges',
        defaultCategoryID: 'sonstiges',
        isCategoryLocked: false,
        seriesName: '',
        volumeNumber: null,
        volumeEndNumber: null,
        quantity: 1,
        coverURL: '',
        coverFilename: '',
        synopsis: '',
        notes: '',
        isFavorite: false,
        lookupStatus: 'needs_review',
        source: '',
        addedAt: now,
        updatedAt: now
      };
      db.upsertBook(placeholder);
      scheduleAutoBackupIfNeeded();
      return { status: 'not_found', book: placeholder };
    }

    let coverFilename = '';
    if (meta.coverBuffer) {
      coverFilename = db.saveCoverBuffer(id, meta.coverBuffer);
    }

    const newBook = {
      id,
      isbn: norm,
      title: meta.title,
      subtitle: meta.subtitle || '',
      authors: meta.authors || '',
      publisher: meta.publisher || '',
      publishedYear: meta.publishedYear || '',
      language: meta.language || '',
      pageCount: meta.pageCount ?? null,
      categoryID: meta.bookType || 'sonstiges',
      defaultCategoryID: meta.bookType || 'sonstiges',
      isCategoryLocked: false,
      seriesName: meta.seriesName || '',
      volumeNumber: meta.volumeNumber ?? null,
      volumeEndNumber: meta.volumeEndNumber ?? null,
      quantity: 1,
      coverURL: meta.coverURL || '',
      coverFilename,
      synopsis: meta.synopsis || '',
      notes: '',
      isFavorite: false,
      lookupStatus: 'resolved',
      source: meta.source || '',
      addedAt: now,
      updatedAt: now
    };
    db.upsertBook(newBook);
    scheduleAutoBackupIfNeeded();
    return { status: 'added', book: newBook };
  });

  ipcMain.handle('folio:batch-import', async (event, rawText) => {
    const isbns = isbnUtils.extractISBNs(rawText);
    const existingSet = new Set(db.fetchAllBooks().map((b) => b.isbn));
    let added = 0;
    let skipped = 0;
    let failed = 0;

    for (let i = 0; i < isbns.length; i++) {
      const isbn = isbns[i];
      event.sender.send('folio:batch-progress', {
        current: i + 1,
        total: isbns.length,
        isbn
      });

      if (existingSet.has(isbn)) {
        skipped += 1;
        continue;
      }
      const id = crypto.randomUUID();
      const now = new Date().toISOString();
      try {
        const meta = await metadataService.lookupByISBN(isbn);
        let coverFilename = '';
        if (meta && meta.coverBuffer) {
          coverFilename = db.saveCoverBuffer(id, meta.coverBuffer);
        }
        const book = meta
          ? {
              id,
              isbn,
              title: meta.title,
              subtitle: meta.subtitle || '',
              authors: meta.authors || '',
              publisher: meta.publisher || '',
              publishedYear: meta.publishedYear || '',
              language: meta.language || '',
              pageCount: meta.pageCount ?? null,
              categoryID: meta.bookType || 'sonstiges',
              defaultCategoryID: meta.bookType || 'sonstiges',
              isCategoryLocked: false,
              seriesName: meta.seriesName || '',
              volumeNumber: meta.volumeNumber ?? null,
              volumeEndNumber: meta.volumeEndNumber ?? null,
              quantity: 1,
              coverURL: meta.coverURL || '',
              coverFilename,
              synopsis: meta.synopsis || '',
              notes: '',
              isFavorite: false,
              lookupStatus: 'resolved',
              source: meta.source || '',
              addedAt: now,
              updatedAt: now
            }
          : {
              id,
              isbn,
              title: `Unbekanntes Buch (${isbn})`,
              categoryID: 'sonstiges',
              defaultCategoryID: 'sonstiges',
              lookupStatus: 'needs_review',
              quantity: 1,
              addedAt: now,
              updatedAt: now
            };
        db.upsertBook(book);
        existingSet.add(isbn);
        if (meta) added += 1;
        else failed += 1;
      } catch {
        failed += 1;
      }
    }

    scheduleAutoBackupIfNeeded();
    return { total: isbns.length, added, skipped, failed };
  });

  ipcMain.handle('folio:upsert-book', (_, book) => {
    const next = { ...book, updatedAt: new Date().toISOString() };
    db.upsertBook(next);
    scheduleAutoBackupIfNeeded();
    return next;
  });

  ipcMain.handle('folio:upsert-books', (_, books) => {
    const now = new Date().toISOString();
    const list = (books || []).map((b) => ({ ...b, updatedAt: now }));
    db.upsertBooks(list);
    scheduleAutoBackupIfNeeded();
    return true;
  });

  ipcMain.handle('folio:delete-books', (_, ids) => {
    const all = db.fetchAllBooks();
    const idSet = new Set(ids || []);
    for (const b of all) {
      if (idSet.has(b.id) && b.coverFilename) {
        db.deleteCoverFile(b.coverFilename);
      }
    }
    db.deleteBooks(ids || []);
    scheduleAutoBackupIfNeeded();
    return true;
  });

  ipcMain.handle('folio:refresh-book-online', async (_, bookId) => {
    const book = db.fetchAllBooks().find((b) => b.id === bookId);
    if (!book || !book.isbn) return null;
    const meta = await metadataService.lookupByISBN(book.isbn);
    if (!meta) return null;

    let coverFilename = book.coverFilename;
    if (meta.coverBuffer) {
      coverFilename = db.saveCoverBuffer(book.id, meta.coverBuffer);
    }

    const preserveCat = book.isCategoryLocked;
    const updated = {
      ...book,
      title: meta.title || book.title,
      subtitle: meta.subtitle || book.subtitle,
      authors: meta.authors || book.authors,
      publisher: meta.publisher || book.publisher,
      publishedYear: meta.publishedYear || book.publishedYear,
      language: meta.language || book.language,
      pageCount: meta.pageCount ?? book.pageCount,
      defaultCategoryID: meta.bookType || book.defaultCategoryID || 'sonstiges',
      categoryID: preserveCat ? book.categoryID : (meta.bookType || book.categoryID),
      seriesName: meta.seriesName || book.seriesName,
      volumeNumber: meta.volumeNumber ?? book.volumeNumber,
      volumeEndNumber: meta.volumeEndNumber ?? book.volumeEndNumber,
      coverURL: meta.coverURL || book.coverURL,
      coverFilename,
      synopsis: meta.synopsis || book.synopsis,
      lookupStatus: 'resolved',
      source: meta.source || book.source,
      updatedAt: new Date().toISOString()
    };
    db.upsertBook(updated);
    scheduleAutoBackupIfNeeded();
    return updated;
  });

  ipcMain.handle('folio:fetch-synopsis', async (_, bookId) => {
    const book = db.fetchAllBooks().find((b) => b.id === bookId);
    if (!book) return '';
    if (book.synopsis && book.synopsis.trim()) return book.synopsis;
    const syn = await metadataService.fetchSynopsis({
      isbn: book.isbn,
      title: book.title,
      author: book.authors,
      language: book.language
    });
    if (syn) {
      db.upsertBook({ ...book, synopsis: syn, updatedAt: new Date().toISOString() });
      scheduleAutoBackupIfNeeded();
      return syn;
    }
    return '';
  });

  ipcMain.handle('folio:search-online', async (_, { query, language }) => {
    return metadataService.searchOnline(query, language);
  });

  ipcMain.handle('folio:add-online-result', async (_, item) => {
    const id = crypto.randomUUID();
    const now = new Date().toISOString();
    let enriched = { ...item };

    if (item.isbn) {
      const full = await metadataService.lookupByISBN(item.isbn);
      if (full) {
        enriched = { ...enriched, ...full };
      }
    }

    let coverFilename = '';
    if (enriched.coverBuffer) {
      coverFilename = db.saveCoverBuffer(id, enriched.coverBuffer);
    } else if (enriched.coverURL) {
      const buf = await metadataService.downloadImageBuffer(enriched.coverURL);
      if (buf) coverFilename = db.saveCoverBuffer(id, buf);
    }

    const cat = enriched.bookType || 'sonstiges';
    const book = {
      id,
      isbn: enriched.isbn || '',
      title: enriched.title,
      subtitle: enriched.subtitle || '',
      authors: enriched.authors || '',
      publisher: enriched.publisher || '',
      publishedYear: enriched.publishedYear || '',
      language: enriched.language || '',
      pageCount: enriched.pageCount ?? null,
      categoryID: cat,
      defaultCategoryID: cat,
      isCategoryLocked: false,
      seriesName: enriched.seriesName || '',
      volumeNumber: enriched.volumeNumber ?? null,
      volumeEndNumber: enriched.volumeEndNumber ?? null,
      quantity: 1,
      coverURL: enriched.coverURL || '',
      coverFilename,
      synopsis: enriched.synopsis || '',
      notes: '',
      isFavorite: false,
      lookupStatus: 'resolved',
      source: enriched.source || 'Online-Suche',
      addedAt: now,
      updatedAt: now
    };
    db.upsertBook(book);
    scheduleAutoBackupIfNeeded();
    return book;
  });

  // Series Meta & Total Lookup
  ipcMain.handle('folio:upsert-series-meta', (_, meta) => {
    db.upsertSeriesMeta(meta);
    scheduleAutoBackupIfNeeded();
    return true;
  });

  ipcMain.handle('folio:rename-series', (_, { oldSeriesKey, newSeriesName }) => {
    const cleanNew = String(newSeriesName || '').trim();
    if (!cleanNew) return { renamed: false, newSeriesKey: oldSeriesKey };
    const newSeriesKey = volumeParser.seriesKey(cleanNew) || oldSeriesKey;
    const all = db.fetchAllBooks();
    const affected = all
      .filter((b) => volumeParser.seriesKey(b.seriesName) === oldSeriesKey)
      .map((b) => ({ ...b, seriesName: cleanNew, updatedAt: new Date().toISOString() }));
    db.upsertBooks(affected);

    if (newSeriesKey !== oldSeriesKey) {
      const allMeta = db.fetchAllSeriesMeta();
      const oldMeta = allMeta.find((m) => m.seriesKey === oldSeriesKey);
      const targetMeta = allMeta.find((m) => m.seriesKey === newSeriesKey);
      if (oldMeta) {
        if (!targetMeta) {
          db.upsertSeriesMeta({ ...oldMeta, seriesKey: newSeriesKey, displayName: cleanNew });
        }
        db.deleteSeriesMeta(oldSeriesKey);
      }
    }

    scheduleAutoBackupIfNeeded();
    return { renamed: true, newSeriesKey };
  });

  ipcMain.handle('folio:lookup-series-total', async (_, { seriesName, bookType }) => {
    return metadataService.lookupSeriesTotal(seriesName, bookType);
  });

  ipcMain.handle('folio:resolve-order-url', async (_, { group, volumeNumber, storeId }) => {
    const preferredPublisher = (group.books || []).map((b) => b.publisher).find(Boolean) || '';
    const preferredLanguage = (group.books || []).map((b) => b.language).find(Boolean) || '';
    const isbn = await metadataService.resolvePrintISBN({
      seriesName: group.name,
      volumeNumber,
      preferredPublisher,
      preferredAuthor: group.primaryAuthor || '',
      preferredLanguage
    });

    const query = isbn || metadataService.buildFallbackSearchQuery({
      seriesName: group.name,
      volumeNumber,
      author: group.primaryAuthor || '',
      bookType: group.dominantCategoryID || 'sonstiges'
    });
    const url = metadataService.buildOrderURL(storeId, query);
    return { isbn, query, url };
  });

  // Categories
  ipcMain.handle('folio:upsert-category', (_, category) => {
    db.upsertCategory(category);
    scheduleAutoBackupIfNeeded();
    return true;
  });

  ipcMain.handle('folio:delete-category', (_, { categoryId, moveTargetId }) => {
    db.deleteCategory(categoryId, moveTargetId || 'sonstiges');
    scheduleAutoBackupIfNeeded();
    return true;
  });

  ipcMain.handle('folio:restore-builtin-categories', () => {
    db.restoreBuiltInCategories();
    scheduleAutoBackupIfNeeded();
    return true;
  });

  // Exports & Backups
  ipcMain.handle('folio:export-file', async (_, { format, includeCovers }) => {
    const extMap = { ods: 'ods', xlsx: 'xlsx', csv: 'csv' };
    const labelMap = {
      ods: 'LibreOffice-Tabelle (.ods)',
      xlsx: 'Excel-Tabelle (.xlsx)',
      csv: 'CSV-Tabelle (.csv)'
    };
    const ext = extMap[format] || 'csv';
    const { canceled, filePath } = await dialog.showSaveDialog(mainWindow, {
      title: 'Sammlung exportieren',
      defaultPath: path.join(getDefaultDocumentsDir(), `Folio-Sammlung.${ext}`),
      filters: [{ name: labelMap[format] || 'Export', extensions: [ext] }]
    });
    if (canceled || !filePath) return { canceled: true };

    const books = db.fetchAllBooks();
    const seriesMeta = db.fetchAllSeriesMeta();
    const categories = db.fetchCategories(false);
    const categoryLookup = Object.fromEntries(categories.map((c) => [c.id, c]));
    const seriesGroups = seriesAnalyzer.analyze(books, seriesMeta);

    const coverBufferProvider = (book) => {
      const p = db.getCoverPath(book.coverFilename);
      return p ? fs.readFileSync(p) : null;
    };

    if (format === 'csv') {
      const count = exporter.exportCSV({
        books,
        toPath: filePath,
        includeCovers,
        coverPathProvider: (b) => db.getCoverPath(b.coverFilename),
        categoryLookup
      });
      return { canceled: false, filePath, coverCount: count };
    }

    if (format === 'ods') {
      const buf = exporter.makeODS(books, seriesGroups, { includeCovers, coverBufferProvider, categoryLookup });
      fs.writeFileSync(filePath, buf);
      return { canceled: false, filePath };
    }

    const buf = exporter.makeXLSX(books, seriesGroups, { includeCovers, coverBufferProvider, categoryLookup });
    fs.writeFileSync(filePath, buf);
    return { canceled: false, filePath };
  });

  ipcMain.handle('folio:export-json-backup', async () => {
    const { canceled, filePath } = await dialog.showSaveDialog(mainWindow, {
      title: 'JSON-Backup speichern',
      defaultPath: path.join(getDefaultDocumentsDir(), `Folio-Backup-${new Date().toISOString().slice(0, 10)}.json`),
      filters: [{ name: 'Folio JSON-Backup', extensions: ['json'] }]
    });
    if (canceled || !filePath) return { canceled: true };

    const data = exporter.makeJSONBackup({
      appVersion: pkg.version,
      books: db.fetchAllBooks(),
      seriesMeta: db.fetchAllSeriesMeta(),
      categories: db.fetchCategories(false),
      deletedBuiltInCategoryIDs: db.fetchDeletedBuiltInCategoryIDs()
    });
    fs.writeFileSync(filePath, data);
    return { canceled: false, filePath };
  });

  ipcMain.handle('folio:import-json-backup', async () => {
    const { canceled, filePaths } = await dialog.showOpenDialog(mainWindow, {
      title: 'JSON-Backup wiederherstellen',
      properties: ['openFile'],
      filters: [{ name: 'Folio JSON-Backup', extensions: ['json'] }]
    });
    if (canceled || !filePaths || filePaths.length === 0) return { canceled: true };

    const payload = exporter.parseJSONBackup(fs.readFileSync(filePaths[0]));

    if (Array.isArray(payload.categories)) {
      payload.categories.forEach((cat, idx) => db.upsertCategory(cat, idx));
    }
    if (Array.isArray(payload.deletedBuiltInCategoryIDs)) {
      db.markBuiltInCategoriesDeleted(payload.deletedBuiltInCategoryIDs);
    }
    db.upsertBooks(payload.books);
    for (const meta of payload.seriesMeta || []) {
      db.upsertSeriesMeta(meta);
    }
    scheduleAutoBackupIfNeeded();
    return { canceled: false, bookCount: payload.books.length };
  });

  ipcMain.handle('folio:pick-folder', async () => {
    const { canceled, filePaths } = await dialog.showOpenDialog(mainWindow, {
      title: 'Backup-Ordner wählen',
      properties: ['openDirectory', 'createDirectory']
    });
    if (canceled || !filePaths || !filePaths[0]) return null;
    return filePaths[0];
  });

  ipcMain.handle('folio:run-autobackup-now', () => {
    const settings = db.loadSettings();
    const res = autoBackup.runAutoBackup({ db, appVersion: pkg.version, settings });
    settings.autoBackup.lastBackupAt = res.backupAt;
    settings.autoBackup.lastBackupStatus = `Gesichert (${res.bookCount} Bücher)`;
    db.saveSettings(settings);
    return settings.autoBackup;
  });

  ipcMain.handle('folio:pick-custom-sound', async () => {
    const { canceled, filePaths } = await dialog.showOpenDialog(mainWindow, {
      title: 'Eigene Sound-Datei wählen',
      properties: ['openFile'],
      filters: [{ name: 'Audiodateien', extensions: ['mp3', 'wav', 'ogg', 'm4a'] }]
    });
    if (canceled || !filePaths || !filePaths[0]) return null;
    const src = filePaths[0];
    const ext = path.extname(src) || '.mp3';
    const destName = `${crypto.randomUUID()}${ext}`;
    fs.copyFileSync(src, path.join(db.soundsDirectory, destName));
    return { filename: destName, originalName: path.basename(src) };
  });

  ipcMain.handle('folio:delete-custom-sound', (_, filename) => {
    if (!filename || typeof filename !== 'string') return false;
    const safeName = path.basename(filename);
    if (!safeName || safeName === '.' || safeName === '..') return false;
    const target = path.join(db.soundsDirectory, safeName);
    if (fs.existsSync(target)) {
      try {
        fs.unlinkSync(target);
        return true;
      } catch {
        return false;
      }
    }
    return false;
  });

  ipcMain.handle('folio:open-external', (_, rawUrl) => {
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol === 'https:' || parsed.protocol === 'http:') {
        shell.openExternal(parsed.toString());
        return true;
      }
    } catch {
      // ignore invalid url
    }
    return false;
  });

  ipcMain.handle('folio:open-data-dir', async () => {
    const err = await shell.openPath(db.appSupportDirectory);
    return { ok: !err, error: err || '' };
  });

  ipcMain.handle('folio:check-updates', async () => {
    const linuxPackageType = process.platform === 'linux' ? updater.detectLinuxPackageType() : undefined;
    return updater.checkLatestRelease(pkg.version, process.platform, { linuxPackageType });
  });

  ipcMain.handle('folio:install-update', async (_, { release, options } = {}) => {
    if (activeUpdatePromise) {
      return activeUpdatePromise;
    }
    activeUpdatePromise = performUpdateInstall(release, options || {}).finally(() => {
      activeUpdatePromise = null;
    });
    return activeUpdatePromise;
  });

  ipcMain.handle('folio:relaunch-updated', () => {
    if (!pendingRelaunchUpdate) return false;
    const targetExec = pendingRelaunchUpdate.execPath;
    setTimeout(() => relaunchIntoExecutable(targetExec), 150);
    return true;
  });

  ipcMain.handle('folio:missing-volumes-text', () => {
    const groups = seriesAnalyzer.analyze(db.fetchAllBooks(), db.fetchAllSeriesMeta());
    return exporter.makeMissingVolumesText(groups);
  });
}

if (gotSingleInstanceLock) {
  app.whenReady().then(async () => {
    db = new BookDatabase(getDataDirectory());
    await db.open();

    protocol.handle('folio-media', (request) => {
      try {
        const url = new URL(request.url);
        const kind = url.hostname;
        const decoded = decodeURIComponent(url.pathname);
        const filename = path.basename(decoded);
        if (!filename || filename === '.' || filename === '..') {
          return new Response('Bad request', { status: 400 });
        }
        const baseDir = kind === 'sounds' ? db.soundsDirectory : db.coversDirectory;
        const target = path.join(baseDir, filename);
        if (!fs.existsSync(target) || !fs.statSync(target).isFile()) {
          return new Response('Not found', { status: 404 });
        }
        return net.fetch(pathToFileURL(target).toString());
      } catch {
        return new Response('Bad request', { status: 400 });
      }
    });

    registerIPC();
    createWindow();

    const settings = db.loadSettings();
    if (autoBackup.shouldRunScheduledBackup(settings.autoBackup)) {
      try {
        const res = autoBackup.runAutoBackup({ db, appVersion: pkg.version, settings });
        settings.autoBackup.lastBackupAt = res.backupAt;
        settings.autoBackup.lastBackupStatus = `Gesichert (${res.bookCount} Bücher)`;
        db.saveSettings(settings);
      } catch {
        // ignore startup backup error
      }
    }

    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) createWindow();
    });
  });
}

app.on('before-quit', () => {
  if (autoBackupDebounceTimer) clearTimeout(autoBackupDebounceTimer);
  if (windowStateSaveTimer) clearTimeout(windowStateSaveTimer);
  if (db) {
    try {
      const settings = db.loadSettings();
      const cfg = settings.autoBackup || {};
      if (cfg.enabled && cfg.folderPath && cfg.frequency === 'on_exit') {
        const res = autoBackup.runAutoBackup({ db, appVersion: pkg.version, settings });
        settings.autoBackup.lastBackupAt = res.backupAt;
        settings.autoBackup.lastBackupStatus = `Gesichert (${res.bookCount} Bücher)`;
        db.saveSettings(settings);
      }
    } catch {
      // ignore exit backup error
    }
    db.close();
  }
});

app.on('window-all-closed', () => {
  app.quit();
});
