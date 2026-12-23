window.FolioViewsSettings = (() => {
  function render(container, state) {
    container.innerHTML = '';
    const s = state.settings;
    const ab = s.autoBackup || {};
    const snd = s.soundSettings || {};
    const stores = state.constants.BOOK_ORDER_STORES || [];
    const presets = window.FolioSound.PRESETS;

    const soundEvents = [
      { key: 'accepted', label: 'Buch erkannt / hinzugefügt' },
      { key: 'duplicate', label: 'Duplikat erkannt' },
      { key: 'notFound', label: 'ISBN nicht gefunden' },
      { key: 'invalid', label: 'Ungültiger Code' }
    ];

    const platformLabel = state.platform === 'win32' ? 'Windows' : state.platform === 'linux' ? 'Linux' : state.platform;
    const isExperimental = state.platform === 'win32';
    const caps = state.updateCapabilities || {};
    const pendingUpdate = state.pendingRelaunchUpdate || null;
    const updateModeLabel = caps.mode === 'linux-appimage'
      ? 'Linux AppImage · Vollautomatisch mit SHA-256-Prüfung'
      : caps.mode === 'linux-deb'
        ? 'Linux Systempaket (.deb) · 1-Klick-Update per Passwort-Abfrage'
        : caps.mode === 'win32-installer'
          ? 'Windows · 1-Klick-Download mit SHA-256-Prüfung'
          : 'Manuell über GitHub Releases';

    container.innerHTML = `
      <div class="card">
        <h3 style="margin-top:0">${isExperimental ? 'Experimentelle Desktop-Version' : 'Desktop-Version'} (${escapeHtml(platformLabel)} · v${escapeHtml(state.appVersion)})</h3>
        <p style="margin:6px 0;color:var(--text-muted)">
          Folio ist ein privates <strong>Hobbyprojekt</strong>, das <strong>mithilfe von KI</strong> erstellt wurde.
          ${isExperimental
            ? 'Diese Windows-Ausgabe ist noch experimentell. Deine Datenbank und JSON-Backups sind 100 % kompatibel zur macOS- und Linux-Version.'
            : 'Deine Datenbank und JSON-Backups sind 100 % kompatibel zur macOS- und Windows-Version.'}
        </p>
        <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:10px">
          <button class="btn" id="set-open-data">📁 Datenordner öffnen</button>
          <button class="btn" id="set-check-updates">↻ Nach Updates suchen</button>
          ${pendingUpdate ? `<button class="btn primary" id="set-relaunch-update">✨ Update ${escapeHtml(pendingUpdate.tagName || `v${pendingUpdate.version}`)} — Jetzt neu starten</button>` : ''}
          <button class="btn" id="set-feedback">💬 Feedback senden (Google Forms)</button>
        </div>
        <div style="margin-top:10px;display:flex;flex-direction:column;gap:6px">
          <label style="display:flex;align-items:center;gap:8px">
            <input type="checkbox" id="set-auto-update" ${s.autoUpdateInstall !== false ? 'checked' : ''}>
            AppImage-Updates automatisch im Hintergrund installieren (inkl. SHA-256-Verifikation)
          </label>
          <div style="font-size:12px;color:var(--text-muted)">Update-Modus: <strong>${escapeHtml(updateModeLabel)}</strong></div>
          <div style="font-size:12px;color:var(--text-muted)">Datenpfad: <code>${escapeHtml(state.dataDirectory)}</code></div>
        </div>
      </div>

      <div class="card">
        <h3 style="margin-top:0">Allgemein & Scanner</h3>
        <div class="form-grid">
          <label style="display:flex;align-items:center;gap:8px">
            <input type="checkbox" id="set-inc-dup" ${s.incrementOnDuplicate ? 'checked' : ''}>
            Exemplaranzahl bei erneutem Scan automatisch erhöhen
          </label>
          <label style="display:flex;align-items:center;gap:8px">
            <input type="checkbox" id="set-sound-on" ${s.soundEnabled ? 'checked' : ''}>
            Akustisches Feedback beim Scannen aktivieren
          </label>
          <div class="form-field">
            <label>Online-Suchsprache</label>
            <select id="set-online-lang">
              <option value="de" ${s.onlineSearchLanguage === 'de' ? 'selected' : ''}>Deutsch</option>
              <option value="en" ${s.onlineSearchLanguage === 'en' ? 'selected' : ''}>Englisch</option>
              <option value="ja" ${s.onlineSearchLanguage === 'ja' ? 'selected' : ''}>Japanisch</option>
              <option value="all" ${s.onlineSearchLanguage === 'all' ? 'selected' : ''}>Alle Sprachen</option>
            </select>
          </div>
          <div class="form-field">
            <label>Standard-Buchshop für fehlende Bände</label>
            <select id="set-book-store">
              ${stores.map((st) => `<option value="${st.id}" ${s.preferredBookStore === st.id ? 'selected' : ''}>${escapeHtml(st.displayName)}</option>`).join('')}
            </select>
          </div>
          <div class="form-field">
            <label>Darstellung (Design)</label>
            <select id="set-theme">
              <option value="system" ${s.theme === 'system' ? 'selected' : ''}>Systemstandard</option>
              <option value="light" ${s.theme === 'light' ? 'selected' : ''}>Hell</option>
              <option value="dark" ${s.theme === 'dark' ? 'selected' : ''}>Dunkel</option>
            </select>
          </div>
        </div>
      </div>

      <div class="card">
        <h3 style="margin-top:0">Scanner-Töne</h3>
        ${soundEvents.map((ev) => {
          const custom = snd.customFiles && snd.customFiles[ev.key];
          return `
            <div style="display:flex;align-items:center;gap:8px;margin-bottom:8px;flex-wrap:wrap">
              <span style="width:210px">${escapeHtml(ev.label)}</span>
              <select class="snd-select" data-ev="${ev.key}">
                ${Object.entries(presets).map(([pk, pv]) => `<option value="${pk}" ${(snd[ev.key] || 'beep') === pk ? 'selected' : ''}>${escapeHtml(pv.label)}</option>`).join('')}
              </select>
              <button class="btn small snd-preview" data-ev="${ev.key}">▶</button>
              <button class="btn small snd-custom" data-ev="${ev.key}">${custom ? `🎵 ${escapeHtml(custom.originalName)}` : 'Eigene Datei …'}</button>
              ${custom ? `<button class="btn small snd-clear" data-ev="${ev.key}">✕</button>` : ''}
            </div>
          `;
        }).join('')}
      </div>

      <div class="card">
        <h3 style="margin-top:0">Automatisches Backup</h3>
        <div class="form-grid">
          <label style="display:flex;align-items:center;gap:8px" class="form-field full">
            <input type="checkbox" id="ab-enabled" ${ab.enabled ? 'checked' : ''}>
            Automatisches Backup aktivieren
          </label>
          <div class="form-field full">
            <label>Zielordner</label>
            <div style="display:flex;gap:8px">
              <input type="text" readonly value="${escapeHtml(ab.folderPath || 'Kein Ordner gewählt')}" style="flex:1">
              <button class="btn" id="ab-pick-folder">Ordner wählen …</button>
              <button class="btn primary" id="ab-run-now">Jetzt sichern</button>
            </div>
          </div>
          <div class="form-field">
            <label>Häufigkeit</label>
            <select id="ab-freq">
              <option value="on_change" ${ab.frequency === 'on_change' ? 'selected' : ''}>Bei jeder Änderung</option>
              <option value="daily" ${ab.frequency === 'daily' ? 'selected' : ''}>Täglich</option>
              <option value="weekly" ${ab.frequency === 'weekly' ? 'selected' : ''}>Wöchentlich</option>
              <option value="on_exit" ${ab.frequency === 'on_exit' ? 'selected' : ''}>Beim Beenden der App</option>
            </select>
          </div>
          <div class="form-field">
            <label>Format</label>
            <select id="ab-format">
              <option value="json" ${ab.format === 'json' ? 'selected' : ''}>Nur JSON-Backup</option>
              <option value="json_ods" ${ab.format === 'json_ods' ? 'selected' : ''}>JSON + LibreOffice (.ods)</option>
              <option value="json_csv" ${ab.format === 'json_csv' ? 'selected' : ''}>JSON + CSV (.csv)</option>
            </select>
          </div>
          <div class="form-field">
            <label>Aufbewahrung (Stände)</label>
            <select id="ab-max">
              ${[1, 5, 10, 30].map((n) => `<option value="${n}" ${Number(ab.maxBackups || 10) === n ? 'selected' : ''}>Letzte ${n}</option>`).join('')}
            </select>
          </div>
          <label style="display:flex;align-items:center;gap:8px">
            <input type="checkbox" id="ab-covers" ${ab.includeCovers ? 'checked' : ''}>
            Buchcover inkrementell mitsichern
          </label>
        </div>
        ${ab.lastBackupStatus ? `<div style="margin-top:8px;font-size:12px;color:var(--text-muted)">Letzter Stand: ${escapeHtml(ab.lastBackupStatus)} (${escapeHtml(ab.lastBackupAt || '')})</div>` : ''}
      </div>

      <div class="card">
        <h3 style="margin-top:0">Kategorien & Tastenkürzel</h3>
        <div style="display:flex;gap:8px;margin-bottom:12px">
          <button class="btn" id="set-restore-cats">Standard-Kategorien wiederherstellen</button>
        </div>
        <div style="font-size:12.5px;color:var(--text-muted);line-height:1.7">
          <strong>Strg+K</strong> Online suchen · <strong>Strg+I</strong> Stapel-Import · <strong>Strg+E</strong> Exportieren ·
          <strong>Strg+A</strong> Alle auswählen · <strong>Leertaste</strong> Klappentext · <strong>Enter</strong> Buch bearbeiten ·
          <strong>Entf</strong> Löschen · <strong>Esc</strong> Auswahl aufheben
        </div>
      </div>
    `;

    container.querySelector('#set-open-data').addEventListener('click', async () => {
      const res = await window.folioAPI.openDataDir();
      if (res && res.ok === false && res.error) {
        window.FolioApp.showToast(`Ordner konnte nicht geöffnet werden: ${res.error}`, 'error');
      }
    });
    container.querySelector('#set-check-updates').addEventListener('click', () => window.FolioApp.checkUpdates(true));
    const relaunchBtn = container.querySelector('#set-relaunch-update');
    if (relaunchBtn) {
      relaunchBtn.addEventListener('click', () => window.FolioApp.relaunchUpdatedApp());
    }
    container.querySelector('#set-auto-update').addEventListener('change', (e) => window.FolioApp.updateSetting('autoUpdateInstall', e.target.checked));
    container.querySelector('#set-feedback').addEventListener('click', () => window.folioAPI.openExternal(state.constants.FEEDBACK_URL));

    container.querySelector('#set-inc-dup').addEventListener('change', (e) => window.FolioApp.updateSetting('incrementOnDuplicate', e.target.checked));
    container.querySelector('#set-sound-on').addEventListener('change', (e) => window.FolioApp.updateSetting('soundEnabled', e.target.checked));
    container.querySelector('#set-online-lang').addEventListener('change', (e) => window.FolioApp.updateSetting('onlineSearchLanguage', e.target.value));
    container.querySelector('#set-book-store').addEventListener('change', (e) => window.FolioApp.updateSetting('preferredBookStore', e.target.value));
    container.querySelector('#set-theme').addEventListener('change', (e) => window.FolioApp.updateSetting('theme', e.target.value));

    container.querySelectorAll('.snd-select').forEach((sel) => {
      sel.addEventListener('change', () => {
        const next = { ...(state.settings.soundSettings || {}), [sel.dataset.ev]: sel.value };
        window.FolioApp.updateSetting('soundSettings', next);
      });
    });
    container.querySelectorAll('.snd-preview').forEach((btn) => {
      btn.addEventListener('click', () => {
        const ev = btn.dataset.ev;
        const custom = snd.customFiles && snd.customFiles[ev];
        window.FolioSound.previewPreset(snd[ev] || 'beep', custom?.filename || null);
      });
    });
    container.querySelectorAll('.snd-custom').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const res = await window.folioAPI.pickCustomSound();
        if (!res) return;
        const old = snd.customFiles && snd.customFiles[btn.dataset.ev];
        if (old && old.filename && old.filename !== res.filename) {
          await window.folioAPI.deleteCustomSound(old.filename);
        }
        const nextCustom = { ...(snd.customFiles || {}), [btn.dataset.ev]: res };
        await window.FolioApp.updateSetting('soundSettings', { ...snd, customFiles: nextCustom });
      });
    });
    container.querySelectorAll('.snd-clear').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const old = snd.customFiles && snd.customFiles[btn.dataset.ev];
        if (old && old.filename) {
          await window.folioAPI.deleteCustomSound(old.filename);
        }
        const nextCustom = { ...(snd.customFiles || {}) };
        delete nextCustom[btn.dataset.ev];
        await window.FolioApp.updateSetting('soundSettings', { ...snd, customFiles: nextCustom });
      });
    });

    const saveAB = (patch) => window.FolioApp.updateSetting('autoBackup', { ...ab, ...patch });
    container.querySelector('#ab-enabled').addEventListener('change', (e) => saveAB({ enabled: e.target.checked }));
    container.querySelector('#ab-freq').addEventListener('change', (e) => saveAB({ frequency: e.target.value }));
    container.querySelector('#ab-format').addEventListener('change', (e) => saveAB({ format: e.target.value }));
    container.querySelector('#ab-max').addEventListener('change', (e) => saveAB({ maxBackups: Number(e.target.value) }));
    container.querySelector('#ab-covers').addEventListener('change', (e) => saveAB({ includeCovers: e.target.checked }));
    container.querySelector('#ab-pick-folder').addEventListener('click', async () => {
      const folder = await window.folioAPI.pickFolder();
      if (folder) await saveAB({ folderPath: folder });
    });
    container.querySelector('#ab-run-now').addEventListener('click', async () => {
      try {
        const nextAB = await window.folioAPI.runAutoBackupNow();
        state.settings.autoBackup = nextAB;
        window.FolioApp.showToast('Auto-Backup erfolgreich gespeichert.', 'success');
        window.FolioApp.renderContent();
      } catch (err) {
        window.FolioApp.showToast(err.message || 'Auto-Backup fehlgeschlagen.', 'error');
      }
    });
    container.querySelector('#set-restore-cats').addEventListener('click', async () => {
      await window.folioAPI.restoreBuiltInCategories();
      await window.FolioApp.reloadState();
      window.FolioApp.showToast('Standard-Kategorien wiederhergestellt.', 'success');
    });
  }

  return { render };
})();
