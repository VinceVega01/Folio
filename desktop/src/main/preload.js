const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('folioAPI', {
  getState: () => ipcRenderer.invoke('folio:get-state'),
  saveSettings: (settings) => ipcRenderer.invoke('folio:save-settings', settings),
  scanISBN: (code) => ipcRenderer.invoke('folio:scan-isbn', code),
  batchImport: (text) => ipcRenderer.invoke('folio:batch-import', text),
  upsertBook: (book) => ipcRenderer.invoke('folio:upsert-book', book),
  upsertBooks: (books) => ipcRenderer.invoke('folio:upsert-books', books),
  deleteBooks: (ids) => ipcRenderer.invoke('folio:delete-books', ids),
  refreshBookOnline: (bookId) => ipcRenderer.invoke('folio:refresh-book-online', bookId),
  fetchSynopsis: (bookId) => ipcRenderer.invoke('folio:fetch-synopsis', bookId),
  searchOnline: (query, language) => ipcRenderer.invoke('folio:search-online', { query, language }),
  addOnlineResult: (item) => ipcRenderer.invoke('folio:add-online-result', item),
  upsertSeriesMeta: (meta) => ipcRenderer.invoke('folio:upsert-series-meta', meta),
  renameSeries: (oldSeriesKey, newSeriesName) => ipcRenderer.invoke('folio:rename-series', { oldSeriesKey, newSeriesName }),
  lookupSeriesTotal: (seriesName, bookType) => ipcRenderer.invoke('folio:lookup-series-total', { seriesName, bookType }),
  resolveOrderURL: (group, volumeNumber, storeId) => ipcRenderer.invoke('folio:resolve-order-url', { group, volumeNumber, storeId }),
  upsertCategory: (category) => ipcRenderer.invoke('folio:upsert-category', category),
  deleteCategory: (categoryId, moveTargetId) => ipcRenderer.invoke('folio:delete-category', { categoryId, moveTargetId }),
  restoreBuiltInCategories: () => ipcRenderer.invoke('folio:restore-builtin-categories'),
  exportFile: (format, includeCovers) => ipcRenderer.invoke('folio:export-file', { format, includeCovers }),
  exportJSONBackup: () => ipcRenderer.invoke('folio:export-json-backup'),
  importJSONBackup: () => ipcRenderer.invoke('folio:import-json-backup'),
  pickFolder: () => ipcRenderer.invoke('folio:pick-folder'),
  runAutoBackupNow: () => ipcRenderer.invoke('folio:run-autobackup-now'),
  pickCustomSound: () => ipcRenderer.invoke('folio:pick-custom-sound'),
  deleteCustomSound: (filename) => ipcRenderer.invoke('folio:delete-custom-sound', filename),
  openExternal: (url) => ipcRenderer.invoke('folio:open-external', url),
  openDataDir: () => ipcRenderer.invoke('folio:open-data-dir'),
  checkUpdates: () => ipcRenderer.invoke('folio:check-updates'),
  installUpdate: (release, options) => ipcRenderer.invoke('folio:install-update', { release, options }),
  relaunchUpdated: () => ipcRenderer.invoke('folio:relaunch-updated'),
  getMissingVolumesText: () => ipcRenderer.invoke('folio:missing-volumes-text'),
  onBatchProgress: (cb) => {
    const handler = (_, data) => cb(data);
    ipcRenderer.on('folio:batch-progress', handler);
    return () => ipcRenderer.removeListener('folio:batch-progress', handler);
  },
  onMenuAction: (cb) => {
    const handler = (_, action) => cb(action);
    ipcRenderer.on('folio:menu-action', handler);
    return () => ipcRenderer.removeListener('folio:menu-action', handler);
  },
  onStateChanged: (cb) => {
    const handler = () => cb();
    ipcRenderer.on('folio:state-changed', handler);
    return () => ipcRenderer.removeListener('folio:state-changed', handler);
  },
  onUpdateProgress: (cb) => {
    const handler = (_, data) => cb(data);
    ipcRenderer.on('folio:update-progress', handler);
    return () => ipcRenderer.removeListener('folio:update-progress', handler);
  }
});
