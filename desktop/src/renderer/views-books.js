window.FolioViewsBooks = (() => {
  function formatVolBadge(b) {
    if (b.volumeNumber === null || b.volumeNumber === undefined) return '';
    const s = Number.isInteger(b.volumeNumber) ? String(b.volumeNumber) : String(b.volumeNumber);
    if (b.volumeEndNumber && b.volumeEndNumber > b.volumeNumber) {
      const e = Number.isInteger(b.volumeEndNumber) ? String(b.volumeEndNumber) : String(b.volumeEndNumber);
      return `Bd. ${s}–${e}`;
    }
    return `Bd. ${s}`;
  }

  function coverUrlFor(book) {
    if (book.coverFilename) {
      return `folio-media://covers/${encodeURIComponent(book.coverFilename)}`;
    }
    return '';
  }

  function renderFilterBar(state, allBooksInScope, filteredBooks) {
    const authors = Array.from(new Set(allBooksInScope.map((b) => b.authors).filter(Boolean))).sort((a, b) => a.localeCompare(b, 'de'));
    const seriesList = Array.from(new Set(allBooksInScope.map((b) => b.seriesName).filter(Boolean))).sort((a, b) => a.localeCompare(b, 'de'));
    const f = state.filters;
    const activeExtraCount = [f.publisher, f.language, f.year, f.synopsisFilter !== 'all', f.onlyLocked, f.onlyDuplicates, f.onlyFavorites].filter(Boolean).length;

    const bar = document.createElement('div');
    bar.className = 'filter-bar';
    const sorting = window.FolioSorting;
    const currentSort = sorting.normalizeBookSortOption(state.settings.sortOption);
    const currentDir = sorting.normalizeDirection(
      state.settings.sortDirection,
      sorting.defaultDirectionForBookSort(currentSort)
    );
    const dirArrow = currentDir === 'asc' ? '↑' : '↓';
    const dirHelp = `Reihenfolge: ${sorting.directionLabelForBookSort(currentSort, currentDir)} — Klicken zum Umkehren`;

    bar.innerHTML = `
      <input type="text" id="filter-title" placeholder="Titel / Reihe filtern …" value="${escapeHtml(f.title)}" style="width:170px">
      <select id="filter-sort" title="Sortierung" style="max-width:175px">
        ${sorting.BOOK_SORT_OPTIONS.map((o) => `<option value="${o.id}" ${currentSort === o.id ? 'selected' : ''}>⇅ ${escapeHtml(o.label)}</option>`).join('')}
      </select>
      <button class="btn small" id="btn-sort-dir" title="${escapeHtml(dirHelp)}" style="min-width:30px;font-weight:700">${dirArrow}</button>
      <select id="filter-author" style="max-width:170px">
        <option value="">Alle Autoren</option>
        ${authors.map((a) => `<option value="${escapeHtml(a)}" ${f.author === a ? 'selected' : ''}>${escapeHtml(a)}</option>`).join('')}
      </select>
      <select id="filter-series" style="max-width:190px">
        <option value="all" ${f.seriesMode === 'all' ? 'selected' : ''}>Alle (Reihen & Einzelbände)</option>
        <option value="series_only" ${f.seriesMode === 'series_only' ? 'selected' : ''}>Nur Reihen</option>
        <option value="standalone_only" ${f.seriesMode === 'standalone_only' ? 'selected' : ''}>Nur Einzelbände</option>
        ${seriesList.map((s) => `<option value="exact:${escapeHtml(s)}" ${f.seriesMode === `exact:${s}` ? 'selected' : ''}>Reihe: ${escapeHtml(s)}</option>`).join('')}
      </select>
      <button class="btn small" id="btn-more-filters">Weitere Filter ${activeExtraCount > 0 ? `(${activeExtraCount})` : ''}</button>
      ${(f.title || f.author || f.seriesMode !== 'all' || activeExtraCount > 0) ? '<button class="btn small" id="btn-reset-filters">Zurücksetzen</button>' : ''}
      <span style="margin-left:auto;font-size:12px;color:var(--text-muted)">${filteredBooks.length} von ${allBooksInScope.length} Büchern</span>
    `;

    bar.querySelector('#filter-title').addEventListener('input', (e) => {
      state.filters.title = e.target.value;
      window.FolioApp.renderContent();
    });
    bar.querySelector('#filter-sort').addEventListener('change', (e) => {
      window.FolioApp.selectBookSort(e.target.value);
    });
    bar.querySelector('#btn-sort-dir').addEventListener('click', () => {
      window.FolioApp.toggleBookSortDirection();
    });
    bar.querySelector('#filter-author').addEventListener('change', (e) => {
      state.filters.author = e.target.value;
      window.FolioApp.renderContent();
    });
    bar.querySelector('#filter-series').addEventListener('change', (e) => {
      state.filters.seriesMode = e.target.value;
      window.FolioApp.renderContent();
    });
    bar.querySelector('#btn-more-filters').addEventListener('click', () => {
      window.FolioApp.openMoreFiltersModal();
    });
    const resetBtn = bar.querySelector('#btn-reset-filters');
    if (resetBtn) {
      resetBtn.addEventListener('click', () => {
        window.FolioApp.resetFilters();
      });
    }
    return bar;
  }

  function renderBulkBar(state, filteredBooks) {
    const count = state.selectedBookIds.size;
    if (count === 0) return null;
    const bar = document.createElement('div');
    bar.className = 'bulk-bar';
    bar.innerHTML = `
      <div><strong>${count}</strong> ${count === 1 ? 'Buch' : 'Bücher'} ausgewählt</div>
      <div class="bulk-actions">
        <button class="btn small" id="bulk-fav">★ Favorit</button>
        <button class="btn small" id="bulk-cat">Kategorie ändern</button>
        <button class="btn small" id="bulk-series">Reihe zuweisen</button>
        <button class="btn small" id="bulk-refresh">Online abrufen</button>
        <button class="btn small danger" id="bulk-delete">Löschen</button>
        <button class="btn small" id="bulk-clear">Auswahl aufheben</button>
      </div>
    `;
    bar.querySelector('#bulk-fav').addEventListener('click', () => window.FolioApp.bulkToggleFavorite());
    bar.querySelector('#bulk-cat').addEventListener('click', () => window.FolioApp.openBulkCategoryModal());
    bar.querySelector('#bulk-series').addEventListener('click', () => window.FolioApp.openBulkSeriesModal());
    bar.querySelector('#bulk-refresh').addEventListener('click', () => window.FolioApp.bulkRefreshOnline());
    bar.querySelector('#bulk-delete').addEventListener('click', () => window.FolioApp.bulkDeleteSelected());
    bar.querySelector('#bulk-clear').addEventListener('click', () => window.FolioApp.clearSelection());
    return bar;
  }

  function render(container, state, allBooksInScope, filteredBooks) {
    const activeEl = document.activeElement;
    const restoreFilterFocus = activeEl && activeEl.id === 'filter-title';
    const filterSelStart = restoreFilterFocus ? activeEl.selectionStart : null;
    const filterSelEnd = restoreFilterFocus ? activeEl.selectionEnd : null;

    container.innerHTML = '';
    const filterBar = renderFilterBar(state, allBooksInScope, filteredBooks);
    container.appendChild(filterBar);

    if (restoreFilterFocus) {
      const input = filterBar.querySelector('#filter-title');
      if (input) {
        input.focus();
        if (filterSelStart !== null && filterSelEnd !== null) {
          input.setSelectionRange(filterSelStart, filterSelEnd);
        }
      }
    }

    const bulkBar = renderBulkBar(state, filteredBooks);
    if (bulkBar) container.appendChild(bulkBar);

    if (filteredBooks.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'empty-state';
      empty.innerHTML = `
        <div style="font-size:40px">📚</div>
        <h3>Keine Bücher gefunden</h3>
        <p>Scanne eine ISBN oben ein, nutze „Online suchen“ oder passe deine Filter an.</p>
      `;
      container.appendChild(empty);
      return;
    }

    const catMap = Object.fromEntries(state.categories.map((c) => [c.id, c]));
    const colorMap = state.constants.CATEGORY_COLORS || {};

    if (state.settings.displayMode === 'list') {
      const table = document.createElement('table');
      table.className = 'books-table';
      table.innerHTML = `
        <thead>
          <tr>
            <th style="width:36px"></th>
            <th>Cover</th>
            <th>Titel</th>
            <th>Autor</th>
            <th>Reihe / Band</th>
            <th>Kategorie</th>
            <th>ISBN</th>
            <th style="width:65px">Ex.</th>
          </tr>
        </thead>
        <tbody></tbody>
      `;
      const tbody = table.querySelector('tbody');

      filteredBooks.forEach((book, idx) => {
        const cat = catMap[book.categoryID] || { name: 'Sonstiges', colorKey: 'gray', symbolName: 'books.vertical' };
        const colorHex = colorMap[cat.colorKey]?.hex || '#7a808a';
        const tr = document.createElement('tr');
        tr.dataset.bookId = book.id;
        tr.draggable = true;
        if (state.selectedBookIds.has(book.id)) tr.classList.add('selected');

        const coverSrc = coverUrlFor(book);
        tr.innerHTML = `
          <td><button class="icon-btn small list-fav" title="Favorit">${book.isFavorite ? '★' : '☆'}</button></td>
          <td>${coverSrc ? `<img class="mini-cover" src="${coverSrc}" alt="">` : '<div class="mini-cover" style="display:flex;align-items:center;justify-content:center">📖</div>'}</td>
          <td><strong>${escapeHtml(book.title)}</strong>${book.subtitle ? `<div style="font-size:11.5px;color:var(--text-muted)">${escapeHtml(book.subtitle)}</div>` : ''}</td>
          <td>${escapeHtml(book.authors || '–')}</td>
          <td>${escapeHtml(book.seriesName || '–')} ${formatVolBadge(book) ? `<span style="color:var(--accent);font-weight:600">${escapeHtml(formatVolBadge(book))}</span>` : ''}</td>
          <td><span class="cat-pill" style="background:${colorHex}22;color:${colorHex}">${window.FolioIcons.get(cat.symbolName)} ${escapeHtml(cat.name)}</span></td>
          <td style="font-family:monospace;font-size:12px">${escapeHtml(book.isbn || '–')}</td>
          <td>${book.quantity}</td>
        `;

        tr.querySelector('.list-fav').addEventListener('click', (e) => {
          e.stopPropagation();
          window.FolioApp.toggleFavorite(book.id);
        });
        const listCoverImg = tr.querySelector('img.mini-cover');
        if (listCoverImg) {
          listCoverImg.addEventListener('error', () => {
            const ph = document.createElement('div');
            ph.className = 'mini-cover';
            ph.style.cssText = 'display:flex;align-items:center;justify-content:center';
            ph.textContent = '📖';
            listCoverImg.replaceWith(ph);
          });
        }
        tr.addEventListener('click', (e) => window.FolioApp.handleBookClick(book.id, idx, filteredBooks, e));
        tr.addEventListener('dblclick', () => window.FolioApp.openBookDetailModal(book.id));
        tr.addEventListener('contextmenu', (e) => window.FolioApp.openBookContextMenu(book.id, e));
        tr.addEventListener('dragstart', (e) => window.FolioApp.handleBookDragStart(book.id, e));
        tbody.appendChild(tr);
      });

      container.appendChild(table);
      return;
    }

    // Grid View with Rubber-Band Marquee Selection
    const wrap = document.createElement('div');
    wrap.className = 'books-grid-wrap';
    const grid = document.createElement('div');
    grid.className = 'books-grid';

    filteredBooks.forEach((book, idx) => {
      const cat = catMap[book.categoryID] || { name: 'Sonstiges', colorKey: 'gray', symbolName: 'books.vertical' };
      const colorHex = colorMap[cat.colorKey]?.hex || '#7a808a';
      const coverSrc = coverUrlFor(book);
      const vol = formatVolBadge(book);

      const card = document.createElement('div');
      card.className = 'book-card' + (state.selectedBookIds.has(book.id) ? ' selected' : '');
      card.dataset.bookId = book.id;
      card.draggable = true;

      card.innerHTML = `
        <div class="book-cover-box">
          ${coverSrc
            ? `<img src="${coverSrc}" alt="" loading="lazy">`
            : `<div class="book-cover-placeholder"><span style="font-size:26px">${window.FolioIcons.get(cat.symbolName)}</span><span>${escapeHtml(book.title)}</span></div>`
          }
          <div class="card-check">${state.selectedBookIds.has(book.id) ? '✓' : ''}</div>
          <button class="fav-star-btn ${book.isFavorite ? 'active' : ''}" title="Favorit umschalten">${book.isFavorite ? '★' : '☆'}</button>
          ${vol ? `<div class="vol-badge">${escapeHtml(vol)}</div>` : ''}
          ${book.quantity > 1 ? `<div class="qty-badge">${book.quantity}×</div>` : ''}
        </div>
        <div class="book-title" title="${escapeHtml(book.title)}">${escapeHtml(book.title)}</div>
        <div class="book-author" title="${escapeHtml(book.authors)}">${escapeHtml(book.authors || 'Unbekannter Autor')}</div>
        <div class="cat-pill" style="background:${colorHex}22;color:${colorHex}">
          ${window.FolioIcons.get(cat.symbolName)} ${escapeHtml(cat.shortName || cat.name)}${book.isCategoryLocked ? ' 📌' : ''}
        </div>
      `;

      card.querySelector('.fav-star-btn').addEventListener('click', (e) => {
        e.stopPropagation();
        window.FolioApp.toggleFavorite(book.id);
      });
      const cardCoverImg = card.querySelector('.book-cover-box img');
      if (cardCoverImg) {
        cardCoverImg.addEventListener('error', () => {
          const ph = document.createElement('div');
          ph.className = 'book-cover-placeholder';
          ph.innerHTML = `<span style="font-size:26px">${window.FolioIcons.get(cat.symbolName)}</span><span>${escapeHtml(book.title)}</span>`;
          cardCoverImg.replaceWith(ph);
        });
      }
      card.addEventListener('click', (e) => window.FolioApp.handleBookClick(book.id, idx, filteredBooks, e));
      card.addEventListener('dblclick', () => window.FolioApp.openBookDetailModal(book.id));
      card.addEventListener('contextmenu', (e) => window.FolioApp.openBookContextMenu(book.id, e));
      card.addEventListener('dragstart', (e) => window.FolioApp.handleBookDragStart(book.id, e));

      grid.appendChild(card);
    });

    wrap.appendChild(grid);
    container.appendChild(wrap);

    // Rubber-band marquee selection on background drag
    wrap.addEventListener('mousedown', (e) => {
      if (e.button !== 0) return;
      if (e.target.closest('.book-card')) return;
      const startX = e.clientX;
      const startY = e.clientY;
      const additive = e.ctrlKey || e.metaKey || e.shiftKey;
      const baseSelection = additive ? new Set(state.selectedBookIds) : new Set();

      const marquee = document.createElement('div');
      marquee.className = 'marquee-box';
      document.body.appendChild(marquee);
      let moved = false;

      const onMove = (me) => {
        const dx = Math.abs(me.clientX - startX);
        const dy = Math.abs(me.clientY - startY);
        if (dx > 5 || dy > 5) moved = true;
        if (!moved) return;

        const left = Math.min(startX, me.clientX);
        const top = Math.min(startY, me.clientY);
        const width = Math.abs(me.clientX - startX);
        const height = Math.abs(me.clientY - startY);
        marquee.style.left = `${left}px`;
        marquee.style.top = `${top}px`;
        marquee.style.width = `${width}px`;
        marquee.style.height = `${height}px`;

        const rect = { left, top, right: left + width, bottom: top + height };
        const nextSet = new Set(baseSelection);
        grid.querySelectorAll('.book-card').forEach((el) => {
          const r = el.getBoundingClientRect();
          const intersects = !(r.right < rect.left || r.left > rect.right || r.bottom < rect.top || r.top > rect.bottom);
          if (intersects) nextSet.add(el.dataset.bookId);
        });
        state.selectedBookIds = nextSet;
        grid.querySelectorAll('.book-card').forEach((el) => {
          const sel = nextSet.has(el.dataset.bookId);
          el.classList.toggle('selected', sel);
          el.querySelector('.card-check').textContent = sel ? '✓' : '';
        });
      };

      const onUp = () => {
        window.removeEventListener('mousemove', onMove);
        window.removeEventListener('mouseup', onUp);
        marquee.remove();
        if (!moved && !additive) {
          state.selectedBookIds.clear();
        }
        window.FolioApp.renderContent();
      };

      window.addEventListener('mousemove', onMove);
      window.addEventListener('mouseup', onUp);
    });
  }

  return { render };
})();
