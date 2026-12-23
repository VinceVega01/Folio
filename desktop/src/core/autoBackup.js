const fs = require('fs');
const path = require('path');
const { makeJSONBackup, makeODS, makeCSV } = require('./exporter');
const { analyze } = require('./seriesAnalyzer');

function formatStamp(date = new Date()) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}_${pad(date.getHours())}-${pad(date.getMinutes())}-${pad(date.getSeconds())}`;
}

function runAutoBackup({ db, appVersion, settings }) {
  const cfg = settings.autoBackup || {};
  if (!cfg.folderPath || !fs.existsSync(cfg.folderPath)) {
    throw new Error('Kein gültiger Auto-Backup-Ordner gewählt.');
  }

  const books = db.fetchAllBooks();
  const seriesMeta = db.fetchAllSeriesMeta();
  const categories = db.fetchCategories(false);
  const deletedBuiltIns = db.fetchDeletedBuiltInCategoryIDs();
  const categoryLookup = Object.fromEntries(categories.map((c) => [c.id, c]));
  const seriesGroups = analyze(books, seriesMeta);

  const stamp = formatStamp(new Date());
  const baseName = `Folio-AutoBackup-${stamp}`;

  const jsonPath = path.join(cfg.folderPath, `${baseName}.json`);
  const jsonData = makeJSONBackup({
    appVersion,
    books,
    seriesMeta,
    categories,
    deletedBuiltInCategoryIDs: deletedBuiltIns
  });
  fs.writeFileSync(jsonPath, jsonData);

  if (cfg.format === 'json_ods') {
    const odsData = makeODS(books, seriesGroups, { includeCovers: false, categoryLookup });
    fs.writeFileSync(path.join(cfg.folderPath, `${baseName}.ods`), odsData);
  } else if (cfg.format === 'json_csv') {
    const csvData = makeCSV(books, { categoryLookup });
    fs.writeFileSync(path.join(cfg.folderPath, `${baseName}.csv`), csvData);
  }

  if (cfg.includeCovers) {
    const coverTargetDir = path.join(cfg.folderPath, 'Folio-AutoBackup-Cover');
    fs.mkdirSync(coverTargetDir, { recursive: true });
    for (const b of books) {
      if (!b.coverFilename) continue;
      const src = db.getCoverPath(b.coverFilename);
      if (!src) continue;
      const dst = path.join(coverTargetDir, path.basename(src));
      if (!fs.existsSync(dst)) {
        fs.copyFileSync(src, dst);
      }
    }
  }

  // Rotate older backups
  const maxKeep = Math.max(1, Number(cfg.maxBackups) || 10);
  const files = fs.readdirSync(cfg.folderPath)
    .filter((f) => f.startsWith('Folio-AutoBackup-') && f.endsWith('.json'))
    .sort()
    .reverse();

  for (const oldJson of files.slice(maxKeep)) {
    const stem = oldJson.replace(/\.json$/, '');
    for (const ext of ['.json', '.ods', '.csv']) {
      const p = path.join(cfg.folderPath, `${stem}${ext}`);
      if (fs.existsSync(p)) {
        try { fs.unlinkSync(p); } catch { /* ignore */ }
      }
    }
  }

  return {
    backupAt: new Date().toISOString(),
    filePath: jsonPath,
    bookCount: books.length
  };
}

function shouldRunScheduledBackup(cfg) {
  if (!cfg || !cfg.enabled || !cfg.folderPath) return false;
  if (cfg.frequency !== 'daily' && cfg.frequency !== 'weekly') return false;
  if (!cfg.lastBackupAt) return true;
  const lastMs = Date.parse(cfg.lastBackupAt);
  if (!Number.isFinite(lastMs)) return true;
  const elapsedMs = Date.now() - lastMs;
  const threshold = cfg.frequency === 'weekly' ? 7 * 24 * 3600 * 1000 : 24 * 3600 * 1000;
  return elapsedMs >= threshold;
}

module.exports = {
  runAutoBackup,
  shouldRunScheduledBackup
};
