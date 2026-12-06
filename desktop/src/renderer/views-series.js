window.FolioViewsSeries = (() => {
  function renderSeries(container, state) {
    container.innerHTML = '';
    const groups = state.seriesGroups || [];
    if (groups.length === 0) {
      container.innerHTML = `
        <div class="empty-state">
          <div style="font-size:38px">📚</div>
          <h3>Noch keine Buchreihen erkannt</h3>
          <p>Scanne Bücher einer Reihe ein oder trage einen Reihennamen im Buch-Detail ein.</p>
        </div>
      `;
      return;
    }

    groups.forEach((g) => {
      const card = document.createElement('div');
      card.className = 'card';
      const pct = Math.round((g.completionRatio || 0) * 100);
      const totalLabel = g.expectedTotalVolumes ? `${g.ownedVolumes.length} / ${g.expectedTotalVolumes} Bände (${pct}%)` : `${g.ownedVolumes.length} Bände erfasst`;

      const pills = [];
      const upper = Math.max(g.upperBound || 0, g.highestOwnedVolume || 0);
      const ownedSet = new Set(g.ownedVolumes);
      const gapSet = new Set(g.missingGapVolumes);
      const followSet = new Set(g.missingFollowUpVolumes);

      const start = ownedSet.has(0) ? 0 : 1;
      for (let v = start; v <= upper; v++) {
        if (ownedSet.has(v)) {
          pills.push(`<span class="vol-pill owned">${v} ✓</span>`);
        } else if (gapSet.has(v)) {
          pills.push(`<button class="vol-pill missing order-pill" data-vol="${v}" title="Fehlenden Band ${v} bestellen">${v} !</button>`);
        } else if (followSet.has(v)) {
          pills.push(`<button class="vol-pill followup order-pill" data-vol="${v}" title="Offenen Folgeband ${v} bestellen">${v} +</button>`);
        }
      }

      card.innerHTML = `
        <div class="series-header">
          <div>
            <div style="font-size:16px;font-weight:700">${escapeHtml(g.name)}</div>
            <div style="font-size:12px;color:var(--text-muted)">${escapeHtml(g.primaryAuthor || 'Unbekannter Autor')} · ${totalLabel}</div>
          </div>
          <div style="display:flex;gap:6px">
            <button class="btn small btn-series-auto" title="Gesamtbandzahl automatisch abrufen">✨ Gesamtbände suchen</button>
            <button class="btn small btn-series-edit">⚙ Reihe bearbeiten</button>
          </div>
        </div>
        <div class="progress-track"><div class="progress-fill" style="width:${pct}%"></div></div>
        <div class="pill-row">${pills.join('') || '<span style="font-size:12px;color:var(--text-muted)">Keine Bandnummern zugewiesen</span>'}</div>
      `;

      card.querySelectorAll('.order-pill').forEach((btn) => {
        btn.addEventListener('click', () => {
          const vol = Number(btn.dataset.vol);
          window.FolioApp.orderMissingVolume(g, vol, state.settings.preferredBookStore || 'amazon');
        });
      });
      card.querySelector('.btn-series-auto').addEventListener('click', () => window.FolioApp.autoDetectSeriesTotal(g));
      card.querySelector('.btn-series-edit').addEventListener('click', () => window.FolioApp.openSeriesEditModal(g));

      container.appendChild(card);
    });
  }

  function renderMissing(container, state) {
    container.innerHTML = '';
    const missingGroups = (state.seriesGroups || []).filter((g) => g.hasMissingVolumes);
    const stores = state.constants.BOOK_ORDER_STORES || [];
    const currentStore = state.settings.preferredBookStore || 'amazon';
    const currentStoreObj = stores.find((s) => s.id === currentStore) || stores[0];

    const topBar = document.createElement('div');
    topBar.className = 'filter-bar';
    topBar.innerHTML = `
      <strong>Fehlende Bände (${missingGroups.reduce((s, g) => s + g.allMissingVolumes.length, 0)})</strong>
      <label style="margin-left:12px;font-size:12px;color:var(--text-muted)">Standard-Shop:</label>
      <select id="missing-store-select">
        ${stores.map((s) => `<option value="${s.id}" ${s.id === currentStore ? 'selected' : ''}>${escapeHtml(s.displayName)}</option>`).join('')}
      </select>
      <button class="btn small" id="btn-copy-shopping" style="margin-left:auto">📋 Einkaufsliste kopieren</button>
    `;
    topBar.querySelector('#missing-store-select').addEventListener('change', (e) => {
      window.FolioApp.updateSetting('preferredBookStore', e.target.value);
    });
    topBar.querySelector('#btn-copy-shopping').addEventListener('click', () => {
      window.FolioApp.copyShoppingList();
    });
    container.appendChild(topBar);

    if (missingGroups.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'empty-state';
      empty.innerHTML = `
        <div style="font-size:38px">✅</div>
        <h3>Alle erfassten Reihen sind lückenlos</h3>
        <p>Sobald zwischen vorhandenen Bänden Lücken entstehen oder Gesamtbände gesetzt sind, erscheinen sie hier.</p>
      `;
      container.appendChild(empty);
      return;
    }

    missingGroups.forEach((g) => {
      const card = document.createElement('div');
      card.className = 'card';
      card.innerHTML = `
        <div class="series-header">
          <div>
            <div style="font-size:15px;font-weight:700">${escapeHtml(g.name)}</div>
            <div style="font-size:12px;color:var(--text-muted)">${escapeHtml(g.primaryAuthor || '')} · ${g.allMissingVolumes.length} fehlende Bände</div>
          </div>
        </div>
        <div style="display:flex;flex-direction:column;gap:7px;margin-top:10px">
          ${g.allMissingVolumes.map((v) => `
            <div style="display:flex;align-items:center;justify-content:space-between;padding:6px 10px;border-radius:8px;background:var(--bg-app)">
              <span><strong>Band ${v}</strong> <span style="font-size:12px;color:var(--text-muted)">(${g.missingGapVolumes.includes(v) ? 'Lücke' : 'Folgeband'})</span></span>
              <div style="display:flex;gap:6px">
                <button class="btn small primary btn-order-one" data-vol="${v}">🛒 Bei ${escapeHtml(currentStoreObj?.shortName || 'Shop')}</button>
              </div>
            </div>
          `).join('')}
        </div>
      `;

      card.querySelectorAll('.btn-order-one').forEach((btn) => {
        btn.addEventListener('click', async () => {
          btn.disabled = true;
          const prev = btn.textContent;
          btn.textContent = 'Suche ISBN …';
          await window.FolioApp.orderMissingVolume(g, Number(btn.dataset.vol), currentStore);
          btn.disabled = false;
          btn.textContent = prev;
        });
      });

      container.appendChild(card);
    });
  }

  return { renderSeries, renderMissing };
})();
