function escapeHtml(str) {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

window.FolioApp = (() => {
  const state = {
    appVersion: '',
    platform: 'linux',
    arch: 'x64',
    dataDirectory: '',
    updateCapabilities: { mode: 'manual', canAutoInstall: false, canBackgroundInstall: false },
    pendingRelaunchUpdate: null,
    books: [],
    seriesMeta: [],
    categories: [],
    deletedBuiltIns: [],
    seriesGroups: [],
    settings: {},
    constants: {},
    activeNav: 'all',
    searchQuery: '',
    seriesOnlyWithGaps: false,
    selectedBookIds: new Set(),
    lastClickedBookId: null,
    filters: {
      title: '',
      author: '',
      seriesMode: 'all',
      publisher: '',
      language: '',
      year: '',
      synopsisFilter: 'all',
      onlyLocked: false,
      onlyDuplicates: false,
      onlyFavorites: false
    }
  };

  let hidBuffer = '';
  let hidLastTime = 0;
  let activeModalCloseCb = null;
  let bannerDismissed = false;
  let updateBannerDismissed = false;
  let updateProgressInFlight = false;

  function applyTheme() {
    const t = state.settings.theme || 'system';
    if (t === 'light' || t === 'dark') {
      document.documentElement.setAttribute('data-theme', t);
    } else {
      document.documentElement.removeAttribute('data-theme');
    }
  }

  function showToast(message, type = 'info') {
    const root = document.getElementById('toast-container');
    const el = document.createElement('div');
    el.className = `toast ${type}`;
    el.textContent = message;
    root.appendChild(el);
    setTimeout(() => el.remove(), 3800);
  }

  function closeModal() {
    if (typeof activeModalCloseCb === 'function') {
      const cb = activeModalCloseCb;
      activeModalCloseCb = null;
      try { cb(); } catch { /* ignore */ }
    }
    document.getElementById('modal-root').innerHTML = '';
  }

  function openModal({ title, bodyHtml, footerHtml = '', onMount, onClose = null }) {
    closeModal();
    activeModalCloseCb = typeof onClose === 'function' ? onClose : null;
    const root = document.getElementById('modal-root');
    root.innerHTML = `
      <div class="modal-backdrop" id="modal-backdrop">
        <div class="modal-card">
          <div class="modal-header">
            <span>${escapeHtml(title)}</span>
            <button class="icon-btn" id="modal-close-x">✕</button>
          </div>
          <div class="modal-body">${bodyHtml}</div>
          ${footerHtml ? `<div class="modal-footer">${footerHtml}</div>` : ''}
        </div>
      </div>
    `;
    root.querySelector('#modal-close-x').addEventListener('click', closeModal);
    root.querySelector('#modal-backdrop').addEventListener('click', (e) => {
      if (e.target.id === 'modal-backdrop') closeModal();
    });
    if (typeof onMount === 'function') onMount(root);
  }

  function hideContextMenu() {
    const m = document.getElementById('context-menu');
    m.classList.add('hidden');
    m.innerHTML = '';
  }

  function showContextMenu(x, y, items) {
    const m = document.getElementById('context-menu');
    m.innerHTML = '';
    items.forEach((it) => {
      if (it.separator) {
        const sep = document.createElement('div');
        sep.className = 'ctx-sep';
        m.appendChild(sep);
        return;
      }
      const btn = document.createElement('button');
      btn.className = 'ctx-item' + (it.danger ? ' danger' : '');
      btn.innerHTML = `<span>${escapeHtml(it.label)}</span>`;
      btn.addEventListener('click', () => {
        hideContextMenu();
        it.onClick();
      });
      m.appendChild(btn);
    });
    m.style.left = `${Math.min(x, window.innerWidth - 230)}px`;
    m.style.top = `${Math.min(y, window.innerHeight - 280)}px`;
    m.classList.remove('hidden');
  }

  async function reloadState() {
    const payload = await window.folioAPI.getState();
    Object.assign(state, payload);
    applyTheme();
    const isExperimental = state.platform === 'win32';
    document.getElementById('version-pill').textContent = isExperimental
      ? `v${state.appVersion} · Experimentell`
      : `v${state.appVersion}`;
    const brandBadge = document.getElementById('brand-badge');
    if (brandBadge) brandBadge.classList.toggle('hidden', !isExperimental);
    const expBanner = document.getElementById('experimental-banner');
    if (expBanner) expBanner.classList.toggle('hidden', !isExperimental || bannerDismissed);
    syncUpdateReadyBanner();
    const armBtn = document.getElementById('btn-arm-scanner');
    const armed = state.settings.isScannerArmed !== false;
    armBtn.classList.toggle('armed', armed);
    document.getElementById('arm-label').textContent = armed ? 'Scanner aktiv' : 'Scanner pausiert';

    const mode = state.settings.displayMode || 'grid';
    document.querySelectorAll('#view-mode-toggle button').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.mode === mode);
    });

    renderSidebar();
    renderContent();
  }

  function getSortedCategories() {
    const cats = [...(state.categories || [])];
    const mode = state.settings.categorySortMode || 'default';
    if (mode === 'name_asc') {
      return cats.sort((a, b) => a.name.localeCompare(b.name, 'de'));
    }
    if (mode === 'count_desc') {
      const counts = new Map();
      state.books.forEach((b) => counts.set(b.categoryID, (counts.get(b.categoryID) || 0) + 1));
      return cats.sort((a, b) => (counts.get(b.id) || 0) - (counts.get(a.id) || 0) || a.name.localeCompare(b.name, 'de'));
    }
    if (mode === 'manual' && Array.isArray(state.settings.manualCategoryOrder) && state.settings.manualCategoryOrder.length > 0) {
      const order = new Map(state.settings.manualCategoryOrder.map((id, i) => [id, i]));
      return cats.sort((a, b) => (order.get(a.id) ?? 999) - (order.get(b.id) ?? 999));
    }
    return cats;
  }

  function renderSidebar() {
    const nav = document.getElementById('sidebar-nav');
    const missingCount = (state.seriesGroups || []).reduce((s, g) => s + g.allMissingVolumes.length, 0);
    const reviewCount = state.books.filter((b) => b.lookupStatus === 'needs_review').length;
    const favCount = state.books.filter((b) => b.isFavorite).length;

    const topItems = [
      { id: 'favorites', icon: '★', label: 'Favoriten', count: favCount, dropFav: true },
      { id: 'all', icon: '📚', label: 'Alle Bücher', count: state.books.length },
      { id: 'series', icon: '📑', label: 'Reihen & Staffeln', count: (state.seriesGroups || []).length },
      { id: 'missing', icon: '🛒', label: 'Fehlende Bände', count: missingCount, warn: missingCount > 0 },
      { id: 'stats', icon: '📊', label: 'Statistik', count: null },
      { id: 'review', icon: '⚠', label: 'Zu prüfen', count: reviewCount, warn: reviewCount > 0 }
    ];

    nav.innerHTML = '';
    topItems.forEach((it) => {
      const btn = document.createElement('button');
      btn.className = 'nav-item' + (state.activeNav === it.id ? ' active' : '');
      btn.innerHTML = `
        <span class="nav-icon">${it.icon}</span>
        <span class="nav-label">${escapeHtml(it.label)}</span>
        ${it.count !== null ? `<span class="nav-count ${it.warn ? 'warn' : ''}">${it.count}</span>` : ''}
      `;
      btn.addEventListener('click', () => selectNav(it.id));

      if (it.dropFav) {
        btn.addEventListener('dragover', (e) => {
          if (e.dataTransfer.types.includes('text/folio-books')) {
            e.preventDefault();
            btn.classList.add('drop-target');
          }
        });
        btn.addEventListener('dragleave', () => btn.classList.remove('drop-target'));
        btn.addEventListener('drop', async (e) => {
          btn.classList.remove('drop-target');
          const raw = e.dataTransfer.getData('text/folio-books');
          if (!raw) return;
          const ids = raw.split(',').filter(Boolean);
          await markBooksFavorite(ids, true);
        });
      }

      nav.appendChild(btn);
    });

    const catRoot = document.getElementById('sidebar-categories');
    catRoot.innerHTML = '';
    const counts = new Map();
    state.books.forEach((b) => counts.set(b.categoryID, (counts.get(b.categoryID) || 0) + 1));

    getSortedCategories().forEach((cat) => {
      const btn = document.createElement('button');
      btn.className = 'nav-item' + (state.activeNav === `cat:${cat.id}` ? ' active' : '');
      btn.draggable = true;
      const cnt = counts.get(cat.id) || 0;
      btn.innerHTML = `
        <span class="nav-icon">${window.FolioIcons.get(cat.symbolName)}</span>
        <span class="nav-label">${escapeHtml(cat.name)}</span>
        <span class="nav-count">${cnt}</span>
      `;
      btn.addEventListener('click', () => selectNav(`cat:${cat.id}`));
      btn.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        showContextMenu(e.clientX, e.clientY, [
          { label: 'Kategorie bearbeiten', onClick: () => openCategoryEditorModal(cat) },
          { label: 'Kategorie löschen …', danger: true, onClick: () => openDeleteCategoryModal(cat) }
        ]);
      });

      btn.addEventListener('dragstart', (e) => {
        e.dataTransfer.setData('text/folio-category', cat.id);
      });
      btn.addEventListener('dragover', (e) => {
        if (e.dataTransfer.types.includes('text/folio-books') || e.dataTransfer.types.includes('text/folio-category')) {
          e.preventDefault();
          btn.classList.add('drop-target');
        }
      });
      btn.addEventListener('dragleave', () => btn.classList.remove('drop-target'));
      btn.addEventListener('drop', async (e) => {
        btn.classList.remove('drop-target');
        const bookData = e.dataTransfer.getData('text/folio-books');
        if (bookData) {
          const ids = bookData.split(',').filter(Boolean);
          await assignBooksCategory(ids, cat.id, true);
          return;
        }
        const draggedCatId = e.dataTransfer.getData('text/folio-category');
        if (draggedCatId && draggedCatId !== cat.id) {
          await reorderCategory(draggedCatId, cat.id);
        }
      });

      catRoot.appendChild(btn);
    });

    document.getElementById('nav-settings').classList.toggle('active', state.activeNav === 'settings');
  }

  function selectNav(navId) {
    state.activeNav = navId;
    state.selectedBookIds.clear();
    renderSidebar();
    renderContent();
  }

  function getBooksInScope() {
    if (state.activeNav === 'favorites') {
      return state.books.filter((b) => b.isFavorite);
    }
    if (state.activeNav === 'review') {
      return state.books.filter((b) => b.lookupStatus === 'needs_review');
    }
    if (state.activeNav.startsWith('cat:')) {
      const catId = state.activeNav.slice(4);
      return state.books.filter((b) => b.categoryID === catId);
    }
    return state.books;
  }

  function applyFiltersAndSort(books) {
    const q = state.searchQuery.trim().toLowerCase();
    const qCompact = q.replace(/[^a-z0-9äöüß]/g, '');
    const f = state.filters;
    const fTitle = f.title.trim().toLowerCase();

    const filtered = books.filter((b) => {
      if (q) {
        const hay = `${b.title} ${b.subtitle} ${b.authors} ${b.seriesName} ${b.isbn} ${b.publisher}`.toLowerCase();
        const hayCompact = hay.replace(/[^a-z0-9äöüß]/g, '');
        if (!hay.includes(q) && !(qCompact.length >= 3 && hayCompact.includes(qCompact))) return false;
      }
      if (fTitle) {
        const hay = `${b.title} ${b.seriesName}`.toLowerCase();
        if (!hay.includes(fTitle)) return false;
      }
      if (f.author && b.authors !== f.author) return false;
      if (f.seriesMode === 'series_only' && !b.seriesName) return false;
      if (f.seriesMode === 'standalone_only' && b.seriesName) return false;
      if (f.seriesMode.startsWith('exact:') && b.seriesName !== f.seriesMode.slice(6)) return false;
      if (f.publisher && !b.publisher.toLowerCase().includes(f.publisher.toLowerCase())) return false;
      if (f.language && !b.language.toLowerCase().includes(f.language.toLowerCase())) return false;
      if (f.year && b.publishedYear !== f.year) return false;
      if (f.synopsisFilter === 'has' && !b.synopsis) return false;
      if (f.synopsisFilter === 'missing' && b.synopsis) return false;
      if (f.onlyLocked && !b.isCategoryLocked) return false;
      if (f.onlyDuplicates && (b.quantity || 1) < 2) return false;
      if (f.onlyFavorites && !b.isFavorite) return false;
      return true;
    });

    const catMap = Object.fromEntries((state.categories || []).map((c) => [c.id, c]));
    return window.FolioSorting.sortBooks(
      filtered,
      state.settings.sortOption,
      state.settings.sortDirection,
      catMap
    );
  }

  function renderContent() {
    const pane = document.getElementById('content-pane');
    if (state.activeNav === 'series') {
      window.FolioViewsSeries.renderSeries(pane, state);
      return;
    }
    if (state.activeNav === 'missing') {
      window.FolioViewsSeries.renderMissing(pane, state);
      return;
    }
    if (state.activeNav === 'stats') {
      window.FolioViewsStats.render(pane, state);
      return;
    }
    if (state.activeNav === 'settings') {
      window.FolioViewsSettings.render(pane, state);
      return;
    }

    const scopeBooks = getBooksInScope();
    const filtered = applyFiltersAndSort(scopeBooks);
    window.FolioViewsBooks.render(pane, state, scopeBooks, filtered);
  }

  // MARK: - Selection, Drag, Context Menu

  function handleBookClick(bookId, idx, visibleBooks, e) {
    const isToggle = e.ctrlKey || e.metaKey;
    const isRange = e.shiftKey;

    if (isRange && state.lastClickedBookId) {
      const startIdx = visibleBooks.findIndex((b) => b.id === state.lastClickedBookId);
      if (startIdx >= 0) {
        const [lo, hi] = startIdx < idx ? [startIdx, idx] : [idx, startIdx];
        if (!isToggle) state.selectedBookIds.clear();
        for (let i = lo; i <= hi; i++) {
          state.selectedBookIds.add(visibleBooks[i].id);
        }
      }
    } else if (isToggle) {
      if (state.selectedBookIds.has(bookId)) state.selectedBookIds.delete(bookId);
      else state.selectedBookIds.add(bookId);
      state.lastClickedBookId = bookId;
    } else {
      state.selectedBookIds.clear();
      state.selectedBookIds.add(bookId);
      state.lastClickedBookId = bookId;
    }
    renderContent();
  }

  function handleBookDragStart(bookId, e) {
    const ids = state.selectedBookIds.has(bookId) && state.selectedBookIds.size > 1
      ? Array.from(state.selectedBookIds)
      : [bookId];
    e.dataTransfer.setData('text/folio-books', ids.join(','));
  }

  function clearSelection() {
    state.selectedBookIds.clear();
    renderContent();
  }

  function openBookContextMenu(bookId, e) {
    e.preventDefault();
    if (!state.selectedBookIds.has(bookId)) {
      state.selectedBookIds.clear();
      state.selectedBookIds.add(bookId);
      renderContent();
    }
    const ids = Array.from(state.selectedBookIds);
    const multi = ids.length > 1;
    const book = state.books.find((b) => b.id === bookId);
    if (!book) return;

    const items = [];
    if (!multi) {
      items.push({ label: 'Bearbeiten …', onClick: () => openBookDetailModal(book.id) });
      items.push({ label: 'Klappentext anzeigen', onClick: () => openSynopsisModal(book.id) });
      items.push({ label: book.isFavorite ? 'Aus Favoriten entfernen' : 'Als Favorit markieren', onClick: () => toggleFavorite(book.id) });
      items.push({ label: 'Kategorie anpinnen / lösen', onClick: () => toggleLockCategory(book.id) });
      if (book.defaultCategoryID && book.defaultCategoryID !== book.categoryID) {
        items.push({ label: 'Standard-Kategorie wiederherstellen', onClick: () => assignBooksCategory([book.id], book.defaultCategoryID, false) });
      }
      items.push({ separator: true });
      items.push({ label: 'Online-Daten neu abrufen', onClick: () => refreshOneBook(book.id) });
      items.push({ label: 'Löschen', danger: true, onClick: () => bulkDeleteSelected() });
    } else {
      items.push({ label: `${ids.length} Bücher: Favorit umschalten`, onClick: () => bulkToggleFavorite() });
      items.push({ label: `${ids.length} Bücher: Kategorie ändern …`, onClick: () => openBulkCategoryModal() });
      items.push({ label: `${ids.length} Bücher: Reihe zuweisen …`, onClick: () => openBulkSeriesModal() });
      items.push({ label: `${ids.length} Bücher: Online abrufen`, onClick: () => bulkRefreshOnline() });
      items.push({ separator: true });
      items.push({ label: `${ids.length} Bücher löschen`, danger: true, onClick: () => bulkDeleteSelected() });
    }
    showContextMenu(e.clientX, e.clientY, items);
  }

  // MARK: - Actions

  async function submitScan(rawCode) {
    const code = String(rawCode || '').trim();
    if (!code) return;
    const input = document.getElementById('isbn-input');
    input.value = '';
    showToast(`Suche ISBN ${code} …`, 'info');
    try {
      const res = await window.folioAPI.scanISBN(code);
      if (res.status === 'invalid') {
        window.FolioSound.playEvent('invalid', state.settings);
        showToast(res.message, 'error');
        return;
      }
      if (res.status === 'duplicate' || res.status === 'duplicate_incremented') {
        window.FolioSound.playEvent('duplicate', state.settings);
        showToast(
          res.status === 'duplicate_incremented'
            ? `Duplikat: „${res.book.title}“ auf ${res.book.quantity}× erhöht.`
            : `Bereits vorhanden: „${res.book.title}“`,
          'warn'
        );
        await reloadState();
        return;
      }
      if (res.status === 'not_found') {
        window.FolioSound.playEvent('notFound', state.settings);
        showToast(`ISBN ${res.book.isbn} nicht gefunden — unter „Zu prüfen“ gespeichert.`, 'warn');
        await reloadState();
        return;
      }
      window.FolioSound.playEvent('accepted', state.settings);
      showToast(`Hinzugefügt: „${res.book.title}“`, 'success');
      await reloadState();
    } catch (err) {
      window.FolioSound.playEvent('invalid', state.settings);
      showToast(`Scan fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
    }
  }

  async function toggleFavorite(bookId) {
    const book = state.books.find((b) => b.id === bookId);
    if (!book) return;
    await window.folioAPI.upsertBook({ ...book, isFavorite: !book.isFavorite });
    await reloadState();
  }

  async function markBooksFavorite(ids, fav) {
    const set = new Set(ids);
    const list = state.books.filter((b) => set.has(b.id)).map((b) => ({ ...b, isFavorite: fav }));
    await window.folioAPI.upsertBooks(list);
    await reloadState();
  }

  async function bulkToggleFavorite() {
    const list = state.books.filter((b) => state.selectedBookIds.has(b.id));
    if (list.length === 0) return;
    const anyNotFav = list.some((b) => !b.isFavorite);
    await markBooksFavorite(list.map((b) => b.id), anyNotFav);
  }

  async function assignBooksCategory(ids, categoryID, lock) {
    const set = new Set(ids);
    const list = state.books.filter((b) => set.has(b.id)).map((b) => ({
      ...b,
      categoryID,
      defaultCategoryID: b.defaultCategoryID || b.categoryID,
      isCategoryLocked: lock
    }));
    await window.folioAPI.upsertBooks(list);
    await reloadState();
    showToast(`${list.length} ${list.length === 1 ? 'Buch' : 'Bücher'} aktualisiert.`, 'success');
  }

  async function toggleLockCategory(bookId) {
    const b = state.books.find((x) => x.id === bookId);
    if (!b) return;
    await window.folioAPI.upsertBook({ ...b, isCategoryLocked: !b.isCategoryLocked });
    await reloadState();
  }

  async function refreshOneBook(bookId) {
    showToast('Aktualisiere Online-Daten …');
    const updated = await window.folioAPI.refreshBookOnline(bookId);
    if (updated) {
      await reloadState();
      showToast(`Aktualisiert: „${updated.title}“`, 'success');
    } else {
      showToast('Keine Online-Daten gefunden.', 'warn');
    }
  }

  async function bulkRefreshOnline() {
    const ids = Array.from(state.selectedBookIds);
    if (ids.length === 0) return;
    showToast(`Aktualisiere ${ids.length} Bücher …`);
    for (const id of ids) {
      await window.folioAPI.refreshBookOnline(id);
    }
    await reloadState();
    showToast('Online-Abruf abgeschlossen.', 'success');
  }

  async function bulkDeleteSelected() {
    const ids = Array.from(state.selectedBookIds);
    if (ids.length === 0) return;
    openModal({
      title: 'Bücher löschen',
      bodyHtml: `<p>Möchtest du <strong>${ids.length}</strong> ausgewählte ${ids.length === 1 ? 'Buch' : 'Bücher'} wirklich dauerhaft löschen?</p>`,
      footerHtml: `<button class="btn" id="del-cancel">Abbrechen</button><button class="btn danger" id="del-confirm">Löschen</button>`,
      onMount: (root) => {
        root.querySelector('#del-cancel').addEventListener('click', closeModal);
        root.querySelector('#del-confirm').addEventListener('click', async () => {
          closeModal();
          await window.folioAPI.deleteBooks(ids);
          state.selectedBookIds.clear();
          await reloadState();
          showToast('Gelöscht.', 'success');
        });
      }
    });
  }

  async function updateSetting(key, value) {
    const next = { ...state.settings, [key]: value };
    state.settings = await window.folioAPI.saveSettings(next);
    applyTheme();
    renderSidebar();
    renderContent();
  }

  async function updateSettingsPatch(patch) {
    const next = { ...state.settings, ...patch };
    state.settings = await window.folioAPI.saveSettings(next);
    applyTheme();
    renderSidebar();
    renderContent();
  }

  function selectBookSort(optionId) {
    const sorting = window.FolioSorting;
    const norm = sorting.normalizeBookSortOption(optionId);
    const currentOpt = sorting.normalizeBookSortOption(state.settings.sortOption);
    const currentDir = sorting.normalizeDirection(
      state.settings.sortDirection,
      sorting.defaultDirectionForBookSort(currentOpt)
    );
    const nextDir = norm === currentOpt
      ? (currentDir === 'asc' ? 'desc' : 'asc')
      : sorting.defaultDirectionForBookSort(norm);
    return updateSettingsPatch({ sortOption: norm, sortDirection: nextDir });
  }

  function toggleBookSortDirection() {
    const sorting = window.FolioSorting;
    const currentOpt = sorting.normalizeBookSortOption(state.settings.sortOption);
    const currentDir = sorting.normalizeDirection(
      state.settings.sortDirection,
      sorting.defaultDirectionForBookSort(currentOpt)
    );
    return updateSettingsPatch({ sortOption: currentOpt, sortDirection: currentDir === 'asc' ? 'desc' : 'asc' });
  }

  function selectSeriesSort(optionId) {
    const sorting = window.FolioSorting;
    const norm = sorting.normalizeSeriesSortOption(optionId);
    const currentOpt = sorting.normalizeSeriesSortOption(state.settings.seriesSortOption);
    const currentDir = sorting.normalizeDirection(
      state.settings.seriesSortDirection,
      sorting.defaultDirectionForSeriesSort(currentOpt)
    );
    const nextDir = norm === currentOpt
      ? (currentDir === 'asc' ? 'desc' : 'asc')
      : sorting.defaultDirectionForSeriesSort(norm);
    return updateSettingsPatch({ seriesSortOption: norm, seriesSortDirection: nextDir });
  }

  function toggleSeriesSortDirection() {
    const sorting = window.FolioSorting;
    const currentOpt = sorting.normalizeSeriesSortOption(state.settings.seriesSortOption);
    const currentDir = sorting.normalizeDirection(
      state.settings.seriesSortDirection,
      sorting.defaultDirectionForSeriesSort(currentOpt)
    );
    return updateSettingsPatch({ seriesSortOption: currentOpt, seriesSortDirection: currentDir === 'asc' ? 'desc' : 'asc' });
  }

  async function reorderCategory(dragId, targetId) {
    const ordered = getSortedCategories().map((c) => c.id);
    const from = ordered.indexOf(dragId);
    const to = ordered.indexOf(targetId);
    if (from < 0 || to < 0) return;
    ordered.splice(from, 1);
    ordered.splice(to, 0, dragId);
    state.settings = await window.folioAPI.saveSettings({
      ...state.settings,
      categorySortMode: 'manual',
      manualCategoryOrder: ordered
    });
    renderSidebar();
  }

  function resetFilters() {
    state.filters = {
      title: '', author: '', seriesMode: 'all', publisher: '', language: '',
      year: '', synopsisFilter: 'all', onlyLocked: false, onlyDuplicates: false, onlyFavorites: false
    };
    renderContent();
  }

  // MARK: - Modals

  function openBookDetailModal(bookId) {
    const b = state.books.find((x) => x.id === bookId);
    if (!b) return;
    const cats = getSortedCategories();
    openModal({
      title: b.title || 'Buch bearbeiten',
      bodyHtml: `
        <div class="form-grid">
          <div class="form-field full"><label>Titel</label><input id="ed-title" value="${escapeHtml(b.title)}"></div>
          <div class="form-field full"><label>Untertitel</label><input id="ed-sub" value="${escapeHtml(b.subtitle)}"></div>
          <div class="form-field"><label>Autor(en)</label><input id="ed-author" value="${escapeHtml(b.authors)}"></div>
          <div class="form-field"><label>ISBN-13</label><input id="ed-isbn" value="${escapeHtml(b.isbn)}"></div>
          <div class="form-field"><label>Reihe</label><input id="ed-series" value="${escapeHtml(b.seriesName)}"></div>
          <div class="form-field"><label>Band (Von / Bis)</label>
            <div style="display:flex;gap:6px">
              <input id="ed-vol" type="number" step="0.5" placeholder="Band" value="${b.volumeNumber ?? ''}" style="width:50%">
              <input id="ed-vol-end" type="number" step="0.5" placeholder="Bis" value="${b.volumeEndNumber ?? ''}" style="width:50%">
            </div>
          </div>
          <div class="form-field"><label>Kategorie</label>
            <select id="ed-cat">
              ${cats.map((c) => `<option value="${escapeHtml(c.id)}" ${b.categoryID === c.id ? 'selected' : ''}>${escapeHtml(c.name)}</option>`).join('')}
            </select>
          </div>
          <div class="form-field"><label>Exemplare</label><input id="ed-qty" type="number" min="1" value="${b.quantity}"></div>
          <div class="form-field"><label>Verlag</label><input id="ed-pub" value="${escapeHtml(b.publisher)}"></div>
          <div class="form-field"><label>Jahr / Seiten / Sprache</label>
            <div style="display:flex;gap:6px">
              <input id="ed-year" placeholder="Jahr" value="${escapeHtml(b.publishedYear)}" style="width:30%">
              <input id="ed-pages" type="number" placeholder="Seiten" value="${b.pageCount ?? ''}" style="width:35%">
              <input id="ed-lang" placeholder="Sprache" value="${escapeHtml(b.language)}" style="width:35%">
            </div>
          </div>
          <div class="form-field full"><label>Klappentext</label><textarea id="ed-syn" rows="3">${escapeHtml(b.synopsis)}</textarea></div>
          <div class="form-field full"><label>Notizen</label><textarea id="ed-notes" rows="2">${escapeHtml(b.notes)}</textarea></div>
          <label style="display:flex;align-items:center;gap:7px"><input type="checkbox" id="ed-fav" ${b.isFavorite ? 'checked' : ''}> Favorit</label>
          <label style="display:flex;align-items:center;gap:7px"><input type="checkbox" id="ed-lock" ${b.isCategoryLocked ? 'checked' : ''}> 📌 Kategorie anpinnen</label>
        </div>
      `,
      footerHtml: `<button class="btn" id="ed-cancel">Abbrechen</button><button class="btn primary" id="ed-save">Speichern</button>`,
      onMount: (root) => {
        root.querySelector('#ed-cancel').addEventListener('click', closeModal);
        root.querySelector('#ed-save').addEventListener('click', async () => {
          const volRaw = root.querySelector('#ed-vol').value.trim();
          const volEndRaw = root.querySelector('#ed-vol-end').value.trim();
          const pagesRaw = root.querySelector('#ed-pages').value.trim();
          const nextCat = root.querySelector('#ed-cat').value;
          const catChanged = nextCat !== b.categoryID;
          const updated = {
            ...b,
            title: root.querySelector('#ed-title').value.trim() || b.title,
            subtitle: root.querySelector('#ed-sub').value.trim(),
            authors: root.querySelector('#ed-author').value.trim(),
            isbn: root.querySelector('#ed-isbn').value.trim(),
            seriesName: root.querySelector('#ed-series').value.trim(),
            volumeNumber: volRaw === '' ? null : Number(volRaw),
            volumeEndNumber: volEndRaw === '' ? null : Number(volEndRaw),
            categoryID: nextCat,
            isCategoryLocked: catChanged ? true : root.querySelector('#ed-lock').checked,
            quantity: Math.max(1, Number(root.querySelector('#ed-qty').value) || 1),
            publisher: root.querySelector('#ed-pub').value.trim(),
            publishedYear: root.querySelector('#ed-year').value.trim(),
            pageCount: pagesRaw === '' ? null : Number(pagesRaw),
            language: root.querySelector('#ed-lang').value.trim(),
            synopsis: root.querySelector('#ed-syn').value.trim(),
            notes: root.querySelector('#ed-notes').value.trim(),
            isFavorite: root.querySelector('#ed-fav').checked,
            lookupStatus: 'manual'
          };
          closeModal();
          await window.folioAPI.upsertBook(updated);
          await reloadState();
          showToast('Gespeichert.', 'success');
        });
      }
    });
  }

  async function openSynopsisModal(bookId) {
    const b = state.books.find((x) => x.id === bookId);
    if (!b) return;
    openModal({
      title: `Klappentext — ${b.title}`,
      bodyHtml: `<div id="syn-content" style="white-space:pre-wrap;line-height:1.55">${b.synopsis ? escapeHtml(b.synopsis) : 'Lade Klappentext …'}</div>`,
      footerHtml: `<button class="btn" id="syn-copy">Kopieren</button><button class="btn primary" id="syn-close">Schließen</button>`,
      onMount: async (root) => {
        root.querySelector('#syn-close').addEventListener('click', closeModal);
        let text = b.synopsis || '';
        if (!text) {
          text = await window.folioAPI.fetchSynopsis(bookId);
          const el = root.querySelector('#syn-content');
          if (el) el.textContent = text || 'Kein Klappentext gefunden.';
          if (text) await reloadState();
        }
        root.querySelector('#syn-copy').addEventListener('click', () => {
          navigator.clipboard?.writeText(text);
          showToast('Klappentext kopiert.', 'success');
        });
      }
    });
  }

  function openMoreFiltersModal() {
    const f = state.filters;
    openModal({
      title: 'Weitere Filter',
      bodyHtml: `
        <div class="form-grid">
          <div class="form-field"><label>Verlag enthält</label><input id="mf-pub" value="${escapeHtml(f.publisher)}"></div>
          <div class="form-field"><label>Sprache enthält</label><input id="mf-lang" value="${escapeHtml(f.language)}"></div>
          <div class="form-field"><label>Erscheinungsjahr</label><input id="mf-year" value="${escapeHtml(f.year)}"></div>
          <div class="form-field"><label>Klappentext</label>
            <select id="mf-syn">
              <option value="all" ${f.synopsisFilter === 'all' ? 'selected' : ''}>Egal</option>
              <option value="has" ${f.synopsisFilter === 'has' ? 'selected' : ''}>Vorhanden</option>
              <option value="missing" ${f.synopsisFilter === 'missing' ? 'selected' : ''}>Fehlend</option>
            </select>
          </div>
          <label style="display:flex;align-items:center;gap:7px"><input type="checkbox" id="mf-fav" ${f.onlyFavorites ? 'checked' : ''}> Nur Favoriten</label>
          <label style="display:flex;align-items:center;gap:7px"><input type="checkbox" id="mf-lock" ${f.onlyLocked ? 'checked' : ''}> Nur angepinnte Kategorien</label>
          <label style="display:flex;align-items:center;gap:7px"><input type="checkbox" id="mf-dup" ${f.onlyDuplicates ? 'checked' : ''}> Nur Mehrfachexemplare (2×+)</label>
        </div>
      `,
      footerHtml: `<button class="btn" id="mf-reset">Zurücksetzen</button><button class="btn primary" id="mf-apply">Anwenden</button>`,
      onMount: (root) => {
        root.querySelector('#mf-reset').addEventListener('click', () => { closeModal(); resetFilters(); });
        root.querySelector('#mf-apply').addEventListener('click', () => {
          state.filters.publisher = root.querySelector('#mf-pub').value.trim();
          state.filters.language = root.querySelector('#mf-lang').value.trim();
          state.filters.year = root.querySelector('#mf-year').value.trim();
          state.filters.synopsisFilter = root.querySelector('#mf-syn').value;
          state.filters.onlyFavorites = root.querySelector('#mf-fav').checked;
          state.filters.onlyLocked = root.querySelector('#mf-lock').checked;
          state.filters.onlyDuplicates = root.querySelector('#mf-dup').checked;
          closeModal();
          renderContent();
        });
      }
    });
  }

  function openBulkCategoryModal() {
    const cats = getSortedCategories();
    openModal({
      title: `Kategorie für ${state.selectedBookIds.size} Bücher ändern`,
      bodyHtml: `
        <div class="form-field">
          <label>Ziel-Kategorie</label>
          <select id="bc-cat">${cats.map((c) => `<option value="${escapeHtml(c.id)}">${escapeHtml(c.name)}</option>`).join('')}</select>
        </div>
        <label style="display:flex;align-items:center;gap:7px;margin-top:10px"><input type="checkbox" id="bc-lock" checked> Kategorie anpinnen</label>
      `,
      footerHtml: `<button class="btn" id="bc-cancel">Abbrechen</button><button class="btn primary" id="bc-ok">Übernehmen</button>`,
      onMount: (root) => {
        root.querySelector('#bc-cancel').addEventListener('click', closeModal);
        root.querySelector('#bc-ok').addEventListener('click', async () => {
          const catId = root.querySelector('#bc-cat').value;
          const lock = root.querySelector('#bc-lock').checked;
          closeModal();
          await assignBooksCategory(Array.from(state.selectedBookIds), catId, lock);
        });
      }
    });
  }

  function openBulkSeriesModal() {
    openModal({
      title: `Reihe für ${state.selectedBookIds.size} Bücher zuweisen`,
      bodyHtml: `
        <div class="form-field">
          <label>Reihenname (leer lassen zum Entfernen)</label>
          <input id="bs-name" placeholder="z. B. One Piece">
        </div>
      `,
      footerHtml: `<button class="btn" id="bs-cancel">Abbrechen</button><button class="btn primary" id="bs-ok">Zuweisen</button>`,
      onMount: (root) => {
        root.querySelector('#bs-cancel').addEventListener('click', closeModal);
        root.querySelector('#bs-ok').addEventListener('click', async () => {
          const name = root.querySelector('#bs-name').value.trim();
          const list = state.books.filter((b) => state.selectedBookIds.has(b.id)).map((b) => ({ ...b, seriesName: name }));
          closeModal();
          await window.folioAPI.upsertBooks(list);
          await reloadState();
          showToast('Reihe zugewiesen.', 'success');
        });
      }
    });
  }

  function openCategoryEditorModal(existing = null) {
    const colors = Object.values(state.constants.CATEGORY_COLORS || {});
    const symbols = state.constants.CURATED_SYMBOLS || ['folder'];
    openModal({
      title: existing ? 'Kategorie bearbeiten' : 'Neue Kategorie erstellen',
      bodyHtml: `
        <div class="form-grid">
          <div class="form-field full"><label>Name</label><input id="ce-name" value="${escapeHtml(existing?.name || '')}" placeholder="z. B. Sachbuch IT"></div>
          <div class="form-field"><label>Farbe</label>
            <select id="ce-color">${colors.map((c) => `<option value="${c.key}" ${(existing?.colorKey || 'blue') === c.key ? 'selected' : ''}>${escapeHtml(c.displayName)}</option>`).join('')}</select>
          </div>
          <div class="form-field"><label>Symbol</label>
            <select id="ce-sym">${symbols.map((s) => `<option value="${s}" ${(existing?.symbolName || 'folder') === s ? 'selected' : ''}>${window.FolioIcons.get(s)} ${s}</option>`).join('')}</select>
          </div>
        </div>
      `,
      footerHtml: `<button class="btn" id="ce-cancel">Abbrechen</button><button class="btn primary" id="ce-save">Speichern</button>`,
      onMount: (root) => {
        root.querySelector('#ce-cancel').addEventListener('click', closeModal);
        root.querySelector('#ce-save').addEventListener('click', async () => {
          const name = root.querySelector('#ce-name').value.trim();
          if (!name) return;
          const id = existing ? existing.id : `custom_${Date.now()}`;
          await window.folioAPI.upsertCategory({
            id,
            name,
            shortName: name.slice(0, 14),
            colorKey: root.querySelector('#ce-color').value,
            symbolName: root.querySelector('#ce-sym').value,
            isBuiltIn: existing ? existing.isBuiltIn : false
          });
          closeModal();
          await reloadState();
        });
      }
    });
  }

  function openDeleteCategoryModal(cat) {
    const others = state.categories.filter((c) => c.id !== cat.id);
    if (others.length === 0) {
      showToast('Die letzte verbliebene Kategorie kann nicht gelöscht werden.', 'warn');
      return;
    }
    openModal({
      title: `Kategorie „${cat.name}“ löschen`,
      bodyHtml: `
        <p>Betroffene Bücher werden sicher in die gewählte Ziel-Kategorie verschoben:</p>
        <div class="form-field"><label>Ziel-Kategorie</label>
          <select id="dc-target">${others.map((c) => `<option value="${escapeHtml(c.id)}" ${c.id === 'sonstiges' ? 'selected' : ''}>${escapeHtml(c.name)}</option>`).join('')}</select>
        </div>
      `,
      footerHtml: `<button class="btn" id="dc-cancel">Abbrechen</button><button class="btn danger" id="dc-ok">Löschen</button>`,
      onMount: (root) => {
        root.querySelector('#dc-cancel').addEventListener('click', closeModal);
        root.querySelector('#dc-ok').addEventListener('click', async () => {
          const targetId = root.querySelector('#dc-target').value || 'sonstiges';
          closeModal();
          await window.folioAPI.deleteCategory(cat.id, targetId);
          if (state.activeNav === `cat:${cat.id}`) state.activeNav = 'all';
          await reloadState();
        });
      }
    });
  }

  function openSeriesEditModal(g) {
    const meta = state.seriesMeta.find((m) => m.seriesKey === g.id) || { seriesKey: g.id, displayName: g.name, expectedTotalVolumes: g.expectedTotalVolumes, isCompletedSeries: g.isCompletedSeries, notes: '' };
    openModal({
      title: `Reihe bearbeiten — ${g.name}`,
      bodyHtml: `
        <div class="form-grid">
          <div class="form-field full"><label>Reihenname (umbenennen / zusammenführen)</label><input id="se-name" value="${escapeHtml(g.name)}"></div>
          <div class="form-field"><label>Erwartete Gesamtbände</label><input id="se-total" type="number" min="1" value="${meta.expectedTotalVolumes ?? ''}"></div>
          <label style="display:flex;align-items:center;gap:7px;margin-top:18px"><input type="checkbox" id="se-done" ${meta.isCompletedSeries ? 'checked' : ''}> Reihe abgeschlossen</label>
          <div class="form-field full"><label>Notizen</label><textarea id="se-notes" rows="2">${escapeHtml(meta.notes)}</textarea></div>
        </div>
      `,
      footerHtml: `<button class="btn" id="se-cancel">Abbrechen</button><button class="btn primary" id="se-save">Speichern</button>`,
      onMount: (root) => {
        root.querySelector('#se-cancel').addEventListener('click', closeModal);
        root.querySelector('#se-save').addEventListener('click', async () => {
          const nextName = root.querySelector('#se-name').value.trim();
          const totalRaw = root.querySelector('#se-total').value.trim();
          let targetSeriesKey = g.id;
          if (nextName && nextName !== g.name) {
            const renameRes = await window.folioAPI.renameSeries(g.id, nextName);
            if (renameRes && renameRes.newSeriesKey) {
              targetSeriesKey = renameRes.newSeriesKey;
            }
          }
          await window.folioAPI.upsertSeriesMeta({
            seriesKey: targetSeriesKey,
            displayName: nextName || g.name,
            expectedTotalVolumes: totalRaw === '' ? null : Number(totalRaw),
            isCompletedSeries: root.querySelector('#se-done').checked,
            notes: root.querySelector('#se-notes').value.trim()
          });
          closeModal();
          await reloadState();
          showToast('Reihe aktualisiert.', 'success');
        });
      }
    });
  }

  async function autoDetectSeriesTotal(g) {
    showToast(`Suche Gesamtbände für „${g.name}“ …`);
    const res = await window.folioAPI.lookupSeriesTotal(g.name, g.dominantCategoryID);
    if (!res) {
      showToast('Keine Gesamtbandzahl online gefunden.', 'warn');
      return;
    }
    await window.folioAPI.upsertSeriesMeta({
      seriesKey: g.id,
      displayName: g.name,
      expectedTotalVolumes: res.totalVolumes,
      isCompletedSeries: res.isCompleted,
      notes: g.notes || ''
    });
    await reloadState();
    showToast(`${g.name}: ${res.totalVolumes} Bände (${res.source})`, 'success');
  }

  async function orderMissingVolume(g, volumeNumber, storeId) {
    const res = await window.folioAPI.resolveOrderURL(g, volumeNumber, storeId);
    if (res && res.url) {
      await window.folioAPI.openExternal(res.url);
      showToast(res.isbn ? `Print-ISBN ${res.isbn} geöffnet.` : `Titelsuche für Band ${volumeNumber} geöffnet.`, 'success');
    }
  }

  async function copyShoppingList() {
    const text = await window.folioAPI.getMissingVolumesText();
    await navigator.clipboard?.writeText(text);
    showToast('Einkaufsliste in Zwischenablage kopiert.', 'success');
  }

  function openBatchImportModal() {
    let unsub = null;
    openModal({
      title: 'Stapel-Import (Mehrere ISBNs)',
      bodyHtml: `
        <p style="margin-top:0;color:var(--text-muted)">Füge beliebig viele ISBN-10 oder ISBN-13 (durch Zeilenumbruch, Leerzeichen oder Komma getrennt) ein:</p>
        <textarea id="bi-text" rows="8" style="width:100%" placeholder="9783551756510&#10;9783551756527&#10;..."></textarea>
        <div id="bi-progress" style="margin-top:8px;font-size:12px;color:var(--text-muted)"></div>
      `,
      footerHtml: `<button class="btn" id="bi-cancel">Schließen</button><button class="btn primary" id="bi-start">Import starten</button>`,
      onClose: () => {
        if (unsub) {
          unsub();
          unsub = null;
        }
      },
      onMount: (root) => {
        unsub = window.folioAPI.onBatchProgress((p) => {
          const el = root.querySelector('#bi-progress');
          if (el) el.textContent = `Prüfe ${p.current} / ${p.total} (${p.isbn}) …`;
        });
        root.querySelector('#bi-cancel').addEventListener('click', closeModal);
        root.querySelector('#bi-start').addEventListener('click', async () => {
          const text = root.querySelector('#bi-text').value;
          const btn = root.querySelector('#bi-start');
          btn.disabled = true;
          try {
            const res = await window.folioAPI.batchImport(text);
            closeModal();
            await reloadState();
            showToast(`Import fertig: ${res.added} hinzugefügt, ${res.skipped} übersprungen, ${res.failed} offen.`, 'success');
          } catch (err) {
            btn.disabled = false;
            showToast(`Stapel-Import fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
          }
        });
      }
    });
  }

  function openOnlineSearchModal() {
    const lang = state.settings.onlineSearchLanguage || 'de';
    openModal({
      title: 'Online nach Büchern suchen',
      bodyHtml: `
        <div style="display:flex;gap:8px;margin-bottom:12px">
          <input id="os-query" style="flex:1" placeholder="Titel, Reihe oder Autor eingeben …">
          <select id="os-lang">
            <option value="de" ${lang === 'de' ? 'selected' : ''}>Deutsch</option>
            <option value="en" ${lang === 'en' ? 'selected' : ''}>Englisch</option>
            <option value="ja" ${lang === 'ja' ? 'selected' : ''}>Japanisch</option>
            <option value="all" ${lang === 'all' ? 'selected' : ''}>Alle</option>
          </select>
          <button class="btn primary" id="os-go">Suchen</button>
        </div>
        <div id="os-results" style="display:flex;flex-direction:column;gap:8px;max-height:52vh;overflow-y:auto"></div>
      `,
      footerHtml: `<button class="btn" id="os-close">Schließen</button>`,
      onMount: (root) => {
        const input = root.querySelector('#os-query');
        const resultsEl = root.querySelector('#os-results');
        input.focus();

        const runSearch = async () => {
          const q = input.value.trim();
          const l = root.querySelector('#os-lang').value;
          if (q.length < 2) return;
          window.FolioApp.updateSetting('onlineSearchLanguage', l);
          resultsEl.innerHTML = '<div style="color:var(--text-muted)">Suche läuft (Apple Books, DNB, Google Books) …</div>';
          const items = await window.folioAPI.searchOnline(q, l);
          if (!items || items.length === 0) {
            resultsEl.innerHTML = '<div style="color:var(--text-muted)">Keine Treffer gefunden.</div>';
            return;
          }
          resultsEl.innerHTML = '';
          items.forEach((item) => {
            const row = document.createElement('div');
            row.style.cssText = 'display:flex;align-items:center;justify-content:space-between;gap:10px;padding:8px;border:1px solid var(--border);border-radius:8px;background:var(--bg-card)';
            row.innerHTML = `
              <div style="min-width:0;flex:1">
                <div style="font-weight:600">${escapeHtml(item.title)}</div>
                <div style="font-size:12px;color:var(--text-muted)">${escapeHtml(item.authors || '')} · ${escapeHtml(item.publisher || item.source || '')} ${item.isbn ? `· ${escapeHtml(item.isbn)}` : ''}</div>
              </div>
              <button class="btn small primary">+ Hinzufügen</button>
            `;
            const addBtn = row.querySelector('button');
            addBtn.addEventListener('click', async () => {
              addBtn.disabled = true;
              addBtn.textContent = 'Lädt …';
              try {
                await window.folioAPI.addOnlineResult(item);
                addBtn.textContent = '✓ Im Regal';
                await reloadState();
              } catch (err) {
                addBtn.disabled = false;
                addBtn.textContent = '+ Hinzufügen';
                showToast(`Hinzufügen fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
              }
            });
            resultsEl.appendChild(row);
          });
        };

        root.querySelector('#os-go').addEventListener('click', runSearch);
        input.addEventListener('keydown', (e) => { if (e.key === 'Enter') runSearch(); });
        root.querySelector('#os-close').addEventListener('click', closeModal);
      }
    });
  }

  function openExportModal() {
    openModal({
      title: 'Export & Backup',
      bodyHtml: `
        <div class="form-field" style="margin-bottom:12px">
          <label>Tabellen-Format</label>
          <select id="ex-format">
            <option value="ods">LibreOffice Calc (.ods)</option>
            <option value="xlsx">Microsoft Excel (.xlsx)</option>
            <option value="csv">CSV-Tabelle (.csv)</option>
          </select>
        </div>
        <label style="display:flex;align-items:center;gap:8px;margin-bottom:16px">
          <input type="checkbox" id="ex-covers" ${state.settings.exportIncludeCovers !== false ? 'checked' : ''}>
          Buchcover mit exportieren
        </label>
        <div style="border-top:1px solid var(--border);padding-top:12px;display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn" id="ex-json-save">JSON-Backup sichern …</button>
          <button class="btn" id="ex-json-load">JSON-Backup wiederherstellen …</button>
        </div>
      `,
      footerHtml: `<button class="btn" id="ex-cancel">Schließen</button><button class="btn primary" id="ex-go">Tabelle exportieren …</button>`,
      onMount: (root) => {
        root.querySelector('#ex-cancel').addEventListener('click', closeModal);
        root.querySelector('#ex-go').addEventListener('click', async () => {
          const format = root.querySelector('#ex-format').value;
          const includeCovers = root.querySelector('#ex-covers').checked;
          try {
            await updateSetting('exportIncludeCovers', includeCovers);
            const res = await window.folioAPI.exportFile(format, includeCovers);
            if (!res.canceled) {
              closeModal();
              showToast(`Exportiert nach ${res.filePath}`, 'success');
            }
          } catch (err) {
            showToast(`Export fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
          }
        });
        root.querySelector('#ex-json-save').addEventListener('click', async () => {
          try {
            const res = await window.folioAPI.exportJSONBackup();
            if (!res.canceled) showToast('JSON-Backup gespeichert.', 'success');
          } catch (err) {
            showToast(`Backup fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
          }
        });
        root.querySelector('#ex-json-load').addEventListener('click', async () => {
          try {
            const res = await window.folioAPI.importJSONBackup();
            if (!res.canceled) {
              closeModal();
              await reloadState();
              showToast(`${res.bookCount} Bücher aus Backup wiederhergestellt.`, 'success');
            }
          } catch (err) {
            showToast(`Wiederherstellung fehlgeschlagen: ${err.message || 'Ungültige Backup-Datei'}`, 'error');
          }
        });
      }
    });
  }

  function formatBytes(bytes) {
    const n = Number(bytes);
    if (!Number.isFinite(n) || n <= 0) return '';
    if (n >= 1024 * 1024) return `${(n / (1024 * 1024)).toFixed(1).replace('.', ',')} MB`;
    if (n >= 1024) return `${Math.round(n / 1024)} KB`;
    return `${n} B`;
  }

  function syncUpdateReadyBanner() {
    const banner = document.getElementById('update-ready-banner');
    const textEl = document.getElementById('update-ready-text');
    const pill = document.getElementById('version-pill');
    const pending = state.pendingRelaunchUpdate;

    if (banner && textEl) {
      if (pending && !updateBannerDismissed) {
        const verifiedSuffix = pending.sha256Verified ? ' (SHA-256 geprüft)' : '';
        textEl.textContent = `✨ Update ${pending.tagName || `v${pending.version}`} installiert${verifiedSuffix} — bereit zum Neustart.`;
        banner.classList.remove('hidden');
      } else {
        banner.classList.add('hidden');
      }
    }
    if (pill && pending) {
      pill.textContent = `↻ Update ${pending.tagName || `v${pending.version}`} — Neu starten`;
      pill.title = 'Klicken zum Neustarten in die neue Version';
    }
  }

  async function relaunchUpdatedApp() {
    await window.folioAPI.relaunchUpdated();
  }

  function openUpdateModal(r) {
    const caps = state.updateCapabilities || {};
    const canInstall = Boolean(caps.canAutoInstall && r.assetDownloadURL);
    const sizeText = formatBytes(r.assetSizeBytes);
    const installBtnLabel = caps.mode === 'win32-installer'
      ? 'Herunterladen & Installer starten'
      : 'Jetzt installieren & neu starten';
    const modeHint = caps.mode === 'linux-deb'
      ? 'Systemweite .deb-Installation — fragt einmalig dein System-Passwort (pkexec) ab.'
      : caps.mode === 'linux-appimage'
        ? 'AppImage wird direkt aktualisiert inkl. Desktop-Verknüpfungen.'
        : caps.mode === 'win32-installer'
          ? 'Lädt das Setup herunter, prüft SHA-256 und startet den Installer.'
          : '';

    let unsubProgress = null;

    openModal({
      title: `Update verfügbar: ${r.title}`,
      bodyHtml: `
        <p style="margin-top:0;margin-bottom:8px">Aktuelle Version: <strong>v${escapeHtml(state.appVersion)}</strong> → Neu: <strong>${escapeHtml(r.tagName)}</strong></p>
        <div class="update-meta-row">
          ${r.assetName ? `<span class="update-chip">📦 ${escapeHtml(r.assetName)}</span>` : ''}
          ${sizeText ? `<span class="update-chip">💾 ${escapeHtml(sizeText)}</span>` : ''}
          ${r.checksumAssetURL ? '<span class="update-chip verified">🔒 SHA-256-Verifikation aktiv</span>' : ''}
        </div>
        ${modeHint ? `<p style="margin:0 0 10px;font-size:12px;color:var(--text-muted)">${escapeHtml(modeHint)}</p>` : ''}
        <div style="white-space:pre-wrap;background:var(--bg-app);padding:10px;border-radius:8px;font-size:12.5px;max-height:230px;overflow-y:auto">${escapeHtml(r.releaseNotes || 'Keine Release Notes.')}</div>
        <div id="up-progress-wrap" class="update-progress-wrap hidden">
          <div id="up-progress-status" style="font-size:12.5px;font-weight:600;margin-bottom:6px">Bereite Update vor …</div>
          <div class="progress-track"><div id="up-progress-bar" class="progress-fill" style="width:0%"></div></div>
        </div>
        <div id="up-error-box" style="margin-top:10px;font-size:12.5px;color:var(--danger)" class="hidden"></div>
      `,
      footerHtml: `
        <button class="btn" id="up-later">Später</button>
        <button class="btn" id="up-github">Auf GitHub öffnen</button>
        ${canInstall ? `<button class="btn primary" id="up-install">${escapeHtml(installBtnLabel)}</button>` : ''}
      `,
      onClose: () => {
        if (unsubProgress) {
          unsubProgress();
          unsubProgress = null;
        }
      },
      onMount: (root) => {
        const laterBtn = root.querySelector('#up-later');
        const ghBtn = root.querySelector('#up-github');
        const installBtn = root.querySelector('#up-install');
        const progressWrap = root.querySelector('#up-progress-wrap');
        const progressStatus = root.querySelector('#up-progress-status');
        const progressBar = root.querySelector('#up-progress-bar');
        const errorBox = root.querySelector('#up-error-box');

        laterBtn.addEventListener('click', closeModal);
        ghBtn.addEventListener('click', () => {
          window.folioAPI.openExternal(r.assetDownloadURL || r.htmlURL);
          closeModal();
        });

        unsubProgress = window.folioAPI.onUpdateProgress((p) => {
          if (!p || !progressWrap) return;
          progressWrap.classList.remove('hidden');
          if (p.stage === 'downloading') {
            const pct = Number.isFinite(p.percent) ? p.percent : 0;
            const rec = formatBytes(p.receivedBytes);
            const tot = formatBytes(p.totalBytes);
            progressStatus.textContent = tot
              ? `Lädt herunter … ${pct} % (${rec} / ${tot})`
              : `Lädt herunter … ${rec}`;
            progressBar.style.width = `${pct}%`;
          } else if (p.stage === 'verifying') {
            progressStatus.textContent = 'Prüfe SHA-256-Prüfsumme …';
            progressBar.style.width = '100%';
          } else if (p.stage === 'installing') {
            progressStatus.textContent = caps.mode === 'linux-deb'
              ? 'Installiere .deb-Paket (warte auf System-Passwort) …'
              : 'Installiere Update …';
            progressBar.style.width = '100%';
          } else if (p.stage === 'ready') {
            progressStatus.textContent = caps.mode === 'win32-installer'
              ? 'Installer gestartet!'
              : 'Update installiert — Folio startet neu …';
            progressBar.style.width = '100%';
          } else if (p.stage === 'error') {
            progressStatus.textContent = 'Update fehlgeschlagen';
          }
        });

        if (installBtn) {
          installBtn.addEventListener('click', async () => {
            installBtn.disabled = true;
            laterBtn.disabled = true;
            errorBox.classList.add('hidden');
            progressWrap.classList.remove('hidden');
            progressStatus.textContent = 'Starte Download …';
            progressBar.style.width = '0%';
            updateProgressInFlight = true;

            try {
              const res = await window.folioAPI.installUpdate(r, { silent: false, autoRelaunch: true });
              if (res && (res.status === 'installed' || res.status === 'installer_launched')) {
                if (res.status === 'installed') {
                  state.pendingRelaunchUpdate = {
                    version: res.version,
                    tagName: res.tagName,
                    execPath: res.installedPath,
                    sha256Verified: res.sha256Verified
                  };
                  syncUpdateReadyBanner();
                }
                showToast(
                  res.status === 'installer_launched'
                    ? 'Installer gestartet.'
                    : `Update ${res.tagName} installiert — Neustart …`,
                  'success'
                );
              } else {
                const msg = (res && res.error) || 'Update konnte nicht installiert werden.';
                errorBox.textContent = msg;
                errorBox.classList.remove('hidden');
                installBtn.disabled = false;
                laterBtn.disabled = false;
                showToast(msg, 'error');
              }
            } catch (err) {
              const msg = err.message || 'Update fehlgeschlagen.';
              errorBox.textContent = msg;
              errorBox.classList.remove('hidden');
              installBtn.disabled = false;
              laterBtn.disabled = false;
              showToast(msg, 'error');
            } finally {
              updateProgressInFlight = false;
            }
          });
        }
      }
    });
  }

  async function checkUpdates(interactive = false) {
    if (state.pendingRelaunchUpdate && interactive) {
      const p = state.pendingRelaunchUpdate;
      openModal({
        title: `Update ${p.tagName || `v${p.version}`} bereit`,
        bodyHtml: `<p style="margin-top:0">Das Update auf <strong>${escapeHtml(p.tagName || `v${p.version}`)}</strong> wurde bereits installiert${p.sha256Verified ? ' und per SHA-256 verifiziert' : ''}.</p><p style="color:var(--text-muted)">Starte Folio jetzt neu, um die neue Version zu verwenden.</p>`,
        footerHtml: `<button class="btn" id="up-r-later">Später</button><button class="btn primary" id="up-r-now">Jetzt neu starten</button>`,
        onMount: (root) => {
          root.querySelector('#up-r-later').addEventListener('click', closeModal);
          root.querySelector('#up-r-now').addEventListener('click', () => relaunchUpdatedApp());
        }
      });
      return;
    }

    if (interactive) showToast('Prüfe GitHub Releases …');
    const res = await window.folioAPI.checkUpdates();
    if (res.status === 'updateAvailable') {
      const r = res.release;
      const caps = state.updateCapabilities || {};
      const autoInstallEnabled = state.settings.autoUpdateInstall !== false;

      if (!interactive && caps.canBackgroundInstall && autoInstallEnabled && r.assetDownloadURL && !updateProgressInFlight) {
        updateProgressInFlight = true;
        try {
          const installRes = await window.folioAPI.installUpdate(r, { silent: true, autoRelaunch: false });
          if (installRes && installRes.status === 'installed') {
            state.pendingRelaunchUpdate = {
              version: installRes.version,
              tagName: installRes.tagName,
              execPath: installRes.installedPath,
              sha256Verified: installRes.sha256Verified
            };
            updateBannerDismissed = false;
            syncUpdateReadyBanner();
            showToast(`Update ${installRes.tagName} automatisch installiert — oben klicken zum Neustart.`, 'success');
            if (state.activeNav === 'settings') renderContent();
          }
        } catch {
          // fall back silently on background failure
        } finally {
          updateProgressInFlight = false;
        }
        return;
      }

      openUpdateModal(r);
    } else if (interactive) {
      if (res.status === 'upToDate') {
        showToast(`Folio v${state.appVersion} ist aktuell.`, 'success');
      } else {
        showToast(res.error || 'Update-Prüfung fehlgeschlagen.', 'warn');
      }
    }
  }

  // MARK: - Search Suggestions & Global Shortcuts / HID Burst

  function updateSearchSuggestions() {
    const box = document.getElementById('search-suggestions');
    const q = state.searchQuery.trim().toLowerCase();
    const qCompact = q.replace(/[^a-z0-9äöüß]/g, '');
    if (q.length < 2) {
      box.classList.add('hidden');
      return;
    }
    const matches = state.books.filter((b) => {
      const hay = `${b.title} ${b.seriesName} ${b.authors}`.toLowerCase();
      const hayComp = hay.replace(/[^a-z0-9äöüß]/g, '');
      return hay.includes(q) || (qCompact.length >= 3 && hayComp.includes(qCompact));
    }).slice(0, 7);

    if (matches.length === 0) {
      box.classList.add('hidden');
      return;
    }

    box.innerHTML = '';
    matches.forEach((b) => {
      const item = document.createElement('div');
      item.className = 'suggestion-item';
      item.innerHTML = `<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escapeHtml(b.title)}</span><span style="font-size:11px;color:var(--text-muted)">${escapeHtml(b.seriesName || '')}</span>`;
      item.addEventListener('click', () => {
        state.searchQuery = b.title;
        document.getElementById('local-search-input').value = b.title;
        box.classList.add('hidden');
        renderContent();
      });
      box.appendChild(item);
    });
    box.classList.remove('hidden');
  }

  function bindEvents() {
    document.addEventListener('click', (e) => {
      if (!e.target.closest('#context-menu')) hideContextMenu();
      if (!e.target.closest('.search-wrap')) document.getElementById('search-suggestions').classList.add('hidden');
    });

    document.getElementById('nav-settings').addEventListener('click', () => selectNav('settings'));
    document.getElementById('btn-cat-add').addEventListener('click', () => openCategoryEditorModal(null));
    document.getElementById('btn-cat-sort').addEventListener('click', (e) => {
      const modes = [
        { id: 'default', label: 'Standard' },
        { id: 'manual', label: 'Eigene Reihenfolge' },
        { id: 'count_desc', label: 'Meiste Bücher zuerst' },
        { id: 'name_asc', label: 'Alphabetisch (A–Z)' }
      ];
      showContextMenu(e.clientX, e.clientY, modes.map((m) => ({
        label: (state.settings.categorySortMode === m.id ? '✓ ' : '') + m.label,
        onClick: () => updateSetting('categorySortMode', m.id)
      })));
    });

    document.getElementById('btn-arm-scanner').addEventListener('click', () => {
      const current = state.settings.isScannerArmed !== false;
      updateSetting('isScannerArmed', !current);
    });
    document.getElementById('btn-scan-submit').addEventListener('click', () => {
      submitScan(document.getElementById('isbn-input').value);
    });
    document.getElementById('isbn-input').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') submitScan(e.target.value);
    });
    document.getElementById('btn-batch-import').addEventListener('click', openBatchImportModal);

    document.getElementById('local-search-input').addEventListener('input', (e) => {
      state.searchQuery = e.target.value;
      updateSearchSuggestions();
      renderContent();
    });
    document.getElementById('btn-online-search').addEventListener('click', openOnlineSearchModal);
    document.querySelectorAll('#view-mode-toggle button').forEach((btn) => {
      btn.addEventListener('click', () => updateSetting('displayMode', btn.dataset.mode));
    });
    document.getElementById('btn-export-menu').addEventListener('click', openExportModal);
    document.getElementById('btn-check-updates').addEventListener('click', () => checkUpdates(true));
    document.getElementById('version-pill').addEventListener('click', () => checkUpdates(true));
    document.getElementById('btn-dismiss-banner').addEventListener('click', () => {
      bannerDismissed = true;
      document.getElementById('experimental-banner').classList.add('hidden');
    });
    document.getElementById('btn-update-relaunch').addEventListener('click', () => relaunchUpdatedApp());
    document.getElementById('btn-dismiss-update-banner').addEventListener('click', () => {
      updateBannerDismissed = true;
      document.getElementById('update-ready-banner').classList.add('hidden');
    });

    // Global keyboard navigation + HID barcode scanner burst interception
    document.addEventListener('keydown', (e) => {
      const activeTag = document.activeElement?.tagName;
      const isEditingText = activeTag === 'INPUT' || activeTag === 'TEXTAREA' || activeTag === 'SELECT';

      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        openOnlineSearchModal();
        return;
      }
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'a' && !isEditingText) {
        e.preventDefault();
        const visible = applyFiltersAndSort(getBooksInScope());
        state.selectedBookIds = new Set(visible.map((b) => b.id));
        renderContent();
        return;
      }
      if (e.key === 'Escape') {
        if (document.getElementById('modal-root').innerHTML) {
          closeModal();
        } else if (state.selectedBookIds.size > 0) {
          clearSelection();
        }
        return;
      }

      if (!isEditingText && !document.getElementById('modal-root').innerHTML) {
        const now = Date.now();
        if (hidBuffer && now - hidLastTime > 180) {
          hidBuffer = '';
        }

        if (e.key === ' ' && state.selectedBookIds.size === 1 && !hidBuffer) {
          e.preventDefault();
          openSynopsisModal(Array.from(state.selectedBookIds)[0]);
          return;
        }
        if (e.key === 'Enter' && state.selectedBookIds.size === 1 && !hidBuffer) {
          e.preventDefault();
          openBookDetailModal(Array.from(state.selectedBookIds)[0]);
          return;
        }
        if ((e.key === 'Delete' || e.key === 'Backspace') && state.selectedBookIds.size > 0) {
          e.preventDefault();
          bulkDeleteSelected();
          return;
        }

        // Global HID Scanner Burst Capture
        if (state.settings.isScannerArmed !== false && !e.ctrlKey && !e.metaKey && !e.altKey) {
          const hasActiveBurst = hidBuffer.length > 0 && (now - hidLastTime <= 180);
          if (!hasActiveBurst) hidBuffer = '';
          hidLastTime = now;
          const isValidChar = /^[0-9Xx\-ß–—−/_:?ISBNEAi sbnea]$/.test(e.key) && (e.key !== ' ' || hasActiveBurst);
          if (isValidChar) {
            hidBuffer += e.key;
          } else if (e.key === 'Enter' && hidBuffer.replace(/[^0-9Xx]/g, '').length >= 10) {
            e.preventDefault();
            const scanned = hidBuffer;
            hidBuffer = '';
            submitScan(scanned);
          }
        }
      }
    });

    window.folioAPI.onMenuAction(async (action) => {
      if (action === 'open-export') openExportModal();
      else if (action === 'open-online-search') openOnlineSearchModal();
      else if (action === 'open-batch-import') openBatchImportModal();
      else if (action === 'open-settings') selectNav('settings');
      else if (action === 'check-updates') checkUpdates(true);
      else if (action === 'backup-json') {
        try {
          const res = await window.folioAPI.exportJSONBackup();
          if (res && !res.canceled) showToast('JSON-Backup gespeichert.', 'success');
        } catch (err) {
          showToast(`Backup fehlgeschlagen: ${err.message || 'Unbekannter Fehler'}`, 'error');
        }
      } else if (action === 'restore-json') {
        try {
          const res = await window.folioAPI.importJSONBackup();
          if (res && !res.canceled) {
            await reloadState();
            showToast(`${res.bookCount} Bücher aus Backup wiederhergestellt.`, 'success');
          }
        } catch (err) {
          showToast(`Wiederherstellung fehlgeschlagen: ${err.message || 'Ungültige Backup-Datei'}`, 'error');
        }
      }
    });

    window.folioAPI.onStateChanged(() => reloadState());
  }

  async function init() {
    bindEvents();
    await reloadState();
    checkUpdates(false);
  }

  return {
    init,
    reloadState,
    selectNav,
    renderContent,
    handleBookClick,
    handleBookDragStart,
    clearSelection,
    openBookContextMenu,
    openBookDetailModal,
    openMoreFiltersModal,
    openBulkCategoryModal,
    openBulkSeriesModal,
    openSeriesEditModal,
    resetFilters,
    toggleFavorite,
    bulkToggleFavorite,
    bulkRefreshOnline,
    bulkDeleteSelected,
    autoDetectSeriesTotal,
    orderMissingVolume,
    copyShoppingList,
    updateSetting,
    selectBookSort,
    toggleBookSortDirection,
    selectSeriesSort,
    toggleSeriesSortDirection,
    checkUpdates,
    relaunchUpdatedApp,
    showToast
  };
})();

window.addEventListener('DOMContentLoaded', () => {
  window.FolioApp.init();
});
