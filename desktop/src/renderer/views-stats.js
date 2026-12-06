window.FolioViewsStats = (() => {
  function render(container, state) {
    container.innerHTML = '';
    const books = state.books || [];
    const groups = state.seriesGroups || [];
    const totalCopies = books.reduce((s, b) => s + Math.max(1, Number(b.quantity) || 1), 0);
    const totalPages = books.reduce((s, b) => s + ((Number(b.pageCount) || 0) * Math.max(1, Number(b.quantity) || 1)), 0);
    const readingHours = Math.round(totalPages / 40);
    const coversCount = books.filter((b) => Boolean(b.coverFilename)).length;

    const avgCompletion = groups.length > 0
      ? Math.round((groups.reduce((s, g) => s + (g.completionRatio || 0), 0) / groups.length) * 100)
      : 100;

    const kpis = document.createElement('div');
    kpis.className = 'kpi-grid';
    kpis.innerHTML = `
      <div class="kpi-card">
        <div style="font-size:12px;color:var(--text-muted)">Bücher / Exemplare</div>
        <div class="kpi-value">${books.length} <span style="font-size:14px;color:var(--text-muted)">(${totalCopies} Ex.)</span></div>
        <div class="kpi-sub">${books.filter((b) => b.isFavorite).length} Favoriten</div>
      </div>
      <div class="kpi-card">
        <div style="font-size:12px;color:var(--text-muted)">Gesamtseiten</div>
        <div class="kpi-value">${totalPages.toLocaleString('de-DE')}</div>
        <div class="kpi-sub">ca. ${readingHours.toLocaleString('de-DE')} Std. Lesezeit</div>
      </div>
      <div class="kpi-card">
        <div style="font-size:12px;color:var(--text-muted)">Reihen-Vollständigkeit</div>
        <div class="kpi-value">${avgCompletion}%</div>
        <div class="kpi-sub">${groups.length} erfasste Reihen</div>
      </div>
      <div class="kpi-card">
        <div style="font-size:12px;color:var(--text-muted)">Buchcover lokal</div>
        <div class="kpi-value">${coversCount}</div>
        <div class="kpi-sub">von ${books.length} Büchern</div>
      </div>
    `;
    container.appendChild(kpis);

    const catMap = Object.fromEntries(state.categories.map((c) => [c.id, c]));
    const colorMap = state.constants.CATEGORY_COLORS || {};
    const catCounts = new Map();
    const authorCounts = new Map();
    const pubCounts = new Map();

    for (const b of books) {
      catCounts.set(b.categoryID, (catCounts.get(b.categoryID) || 0) + 1);
      if (b.authors) authorCounts.set(b.authors, (authorCounts.get(b.authors) || 0) + 1);
      if (b.publisher) pubCounts.set(b.publisher, (pubCounts.get(b.publisher) || 0) + 1);
    }

    const cols = document.createElement('div');
    cols.className = 'stats-cols';

    const catCard = document.createElement('div');
    catCard.className = 'card';
    const maxCat = Math.max(1, ...catCounts.values());
    const catEntries = Array.from(catCounts.entries()).sort((a, b) => b[1] - a[1]);
    catCard.innerHTML = `<h3 style="margin-top:0">Verteilung nach Buchtypen</h3>` + (
      catEntries.length === 0
        ? '<p style="color:var(--text-muted)">Noch keine Daten</p>'
        : catEntries.map(([id, cnt]) => {
          const cat = catMap[id] || { name: id, colorKey: 'gray' };
          const hex = colorMap[cat.colorKey]?.hex || '#7a808a';
          const w = Math.round((cnt / maxCat) * 100);
          return `
            <div class="bar-row stat-cat-row" data-cat="${escapeHtml(id)}">
              <span style="width:140px;font-size:12.5px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escapeHtml(cat.name)}</span>
              <div class="bar-track"><div class="bar-fill" style="width:${w}%;background:${hex}"></div></div>
              <span style="width:32px;text-align:right;font-weight:600">${cnt}</span>
            </div>
          `;
        }).join('')
    );
    catCard.querySelectorAll('.stat-cat-row').forEach((row) => {
      row.addEventListener('click', () => {
        window.FolioApp.selectNav(`cat:${row.dataset.cat}`);
      });
    });

    const topCard = document.createElement('div');
    topCard.className = 'card';
    const topAuthors = Array.from(authorCounts.entries()).sort((a, b) => b[1] - a[1]).slice(0, 7);
    const topPubs = Array.from(pubCounts.entries()).sort((a, b) => b[1] - a[1]).slice(0, 5);
    topCard.innerHTML = `
      <h3 style="margin-top:0">Top-Autoren</h3>
      ${topAuthors.length ? topAuthors.map(([a, c]) => `<div style="display:flex;justify-content:space-between;padding:4px 0"><span>${escapeHtml(a)}</span><strong>${c}</strong></div>`).join('') : '<p style="color:var(--text-muted)">Keine Autoren erfasst</p>'}
      <h3 style="margin-top:16px">Top-Verlage</h3>
      ${topPubs.length ? topPubs.map(([p, c]) => `<div style="display:flex;justify-content:space-between;padding:4px 0"><span>${escapeHtml(p)}</span><strong>${c}</strong></div>`).join('') : '<p style="color:var(--text-muted)">Keine Verlage erfasst</p>'}
    `;

    cols.appendChild(catCard);
    cols.appendChild(topCard);
    container.appendChild(cols);
  }

  return { render };
})();
