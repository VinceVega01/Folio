const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { Readable } = require('stream');
const { LATEST_RELEASE_API_URL, RELEASES_PAGE_URL } = require('./constants');

function normalizedVersion(raw) {
  const trimmed = String(raw || '').trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    return trimmed.slice(1);
  }
  return trimmed;
}

function versionComponents(raw) {
  const clean = normalizedVersion(raw).split('-')[0].split('+')[0];
  if (!clean) return [];
  return clean.split('.').map((p) => parseInt(p, 10) || 0);
}

function isVersionNewer(remote, local) {
  const rParts = versionComponents(remote);
  const lParts = versionComponents(local);
  const count = Math.max(rParts.length, lParts.length);
  if (count === 0) return false;

  for (let i = 0; i < count; i++) {
    const rv = i < rParts.length ? rParts[i] : 0;
    const lv = i < lParts.length ? lParts[i] : 0;
    if (rv !== lv) return rv > lv;
  }

  const rPre = normalizedVersion(remote).includes('-');
  const lPre = normalizedVersion(local).includes('-');
  return lPre && !rPre;
}

function detectLinuxPackageType(env = process.env, execPath = process.execPath) {
  if (env && env.APPIMAGE) return 'appimage';
  if (typeof execPath === 'string' && (execPath.startsWith('/opt/') || execPath.startsWith('/usr/'))) {
    return 'deb';
  }
  return 'appimage';
}

function isWritableDirectory(dirPath) {
  if (!dirPath || typeof dirPath !== 'string') return false;
  try {
    fs.accessSync(dirPath, fs.constants.W_OK);
    return true;
  } catch {
    return false;
  }
}

function getUpdateInstallCapabilities({ platform = process.platform, env = process.env, execPath = process.execPath } = {}) {
  if (platform === 'linux') {
    const appImagePath = env && env.APPIMAGE ? String(env.APPIMAGE) : '';
    if (appImagePath) {
      const writable = isWritableDirectory(path.dirname(appImagePath));
      if (writable) {
        return {
          mode: 'linux-appimage',
          canAutoInstall: true,
          canBackgroundInstall: true,
          currentAppImagePath: appImagePath
        };
      }
      return {
        mode: 'manual',
        canAutoInstall: false,
        canBackgroundInstall: false,
        currentAppImagePath: appImagePath
      };
    }
    if (detectLinuxPackageType(env, execPath) === 'deb') {
      return {
        mode: 'linux-deb',
        canAutoInstall: true,
        canBackgroundInstall: false,
        currentAppImagePath: null
      };
    }
    return {
      mode: 'manual',
      canAutoInstall: false,
      canBackgroundInstall: false,
      currentAppImagePath: null
    };
  }

  if (platform === 'win32') {
    return {
      mode: 'win32-installer',
      canAutoInstall: true,
      canBackgroundInstall: false,
      currentAppImagePath: null
    };
  }

  return {
    mode: 'manual',
    canAutoInstall: false,
    canBackgroundInstall: false,
    currentAppImagePath: null
  };
}

function selectAssetForPlatform(assets, platform = process.platform, options = {}) {
  const list = Array.isArray(assets) ? assets : [];
  const valid = list.filter((a) => {
    const name = String(a.name || '').toLowerCase();
    return !name.endsWith('.sha256') && !name.endsWith('.blockmap');
  });

  if (platform === 'win32') {
    return (
      valid.find((a) => /windows.*setup\.exe$/i.test(a.name || '')) ||
      valid.find((a) => /windows.*\.zip$/i.test(a.name || '')) ||
      null
    );
  }

  if (platform === 'linux') {
    const pkgType = options && options.linuxPackageType === 'deb' ? 'deb' : 'appimage';
    if (pkgType === 'deb') {
      return (
        valid.find((a) => /linux.*\.deb$/i.test(a.name || '')) ||
        valid.find((a) => /linux.*\.appimage$/i.test(a.name || '')) ||
        null
      );
    }
    return (
      valid.find((a) => /linux.*\.appimage$/i.test(a.name || '')) ||
      valid.find((a) => /linux.*\.deb$/i.test(a.name || '')) ||
      null
    );
  }

  return (
    valid.find((a) => /macos.*\.zip$/i.test(a.name || '')) ||
    valid.find((a) => {
      const name = (a.name || '').toLowerCase();
      return name.endsWith('.zip') && !/(windows|win32|win64|linux|x86_64|portable)/.test(name);
    }) ||
    null
  );
}

function findChecksumAsset(assets, assetName) {
  if (!assetName || !Array.isArray(assets)) return null;
  const target = `${String(assetName).toLowerCase()}.sha256`;
  return assets.find((a) => String(a && a.name || '').toLowerCase() === target) || null;
}

function parseLatestReleaseJSON(json, platform = process.platform, options = {}) {
  if (!json || !json.tag_name) return null;
  const tagName = String(json.tag_name);
  const version = normalizedVersion(tagName);
  const title = (json.name && String(json.name).trim()) || `Folio ${tagName}`;
  const releaseNotes = String(json.body || '').trim();
  const htmlURL = json.html_url || RELEASES_PAGE_URL;
  const publishedAt = json.published_at || null;
  const asset = selectAssetForPlatform(json.assets, platform, options);
  const checksumAsset = asset ? findChecksumAsset(json.assets, asset.name) : null;

  return {
    tagName,
    version,
    title,
    releaseNotes,
    htmlURL,
    publishedAt,
    assetName: asset ? asset.name : null,
    assetDownloadURL: asset ? asset.browser_download_url : null,
    assetSizeBytes: asset ? asset.size : null,
    checksumAssetName: checksumAsset ? checksumAsset.name : null,
    checksumAssetURL: checksumAsset ? checksumAsset.browser_download_url : null
  };
}

function parseSha256Text(rawText, expectedAssetName = null) {
  const lines = String(rawText || '')
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  const candidates = [];
  for (const line of lines) {
    const match = line.match(/^([0-9a-fA-F]{64})(?:\s+\*?(.+))?$/);
    if (!match) continue;
    candidates.push({
      hash: match[1].toLowerCase(),
      filename: match[2] ? path.basename(match[2].trim()) : ''
    });
  }

  if (candidates.length === 0) return null;
  if (expectedAssetName) {
    const wanted = path.basename(String(expectedAssetName)).toLowerCase();
    const exact = candidates.find((c) => c.filename && c.filename.toLowerCase() === wanted);
    if (exact) return exact.hash;
  }
  return candidates[0].hash;
}

function computeFileSha256(filePath) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256');
    const stream = fs.createReadStream(filePath);
    stream.on('data', (chunk) => hash.update(chunk));
    stream.on('error', reject);
    stream.on('end', () => resolve(hash.digest('hex').toLowerCase()));
  });
}

async function verifyFileSha256(filePath, expectedHash) {
  const expected = String(expectedHash || '').trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(expected)) {
    return { ok: false, actual: null, expected };
  }
  const actual = await computeFileSha256(filePath);
  return { ok: actual === expected, actual, expected };
}

function isSafeDownloadURL(rawUrl) {
  try {
    const parsed = new URL(rawUrl);
    return parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

async function fetchExpectedSha256(checksumAssetURL, assetName, userAgent = 'Folio-Updater') {
  if (!isSafeDownloadURL(checksumAssetURL)) {
    throw new Error('Ungültige Prüfsummen-URL (nur HTTPS erlaubt).');
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 15000);
  try {
    const resp = await fetch(checksumAssetURL, {
      signal: controller.signal,
      headers: { 'User-Agent': userAgent }
    });
    if (!resp.ok) {
      throw new Error(`SHA-256-Datei konnte nicht geladen werden (HTTP ${resp.status}).`);
    }
    const text = await resp.text();
    const parsed = parseSha256Text(text, assetName);
    if (!parsed) {
      throw new Error('Ungültiges SHA-256-Prüfsummenformat.');
    }
    return parsed;
  } finally {
    clearTimeout(timer);
  }
}

async function downloadFileWithProgress({
  url,
  destPath,
  onProgress = null,
  userAgent = 'Folio-Updater',
  timeoutMs = 180000
}) {
  if (!isSafeDownloadURL(url)) {
    throw new Error('Ungültige Download-URL (nur HTTPS erlaubt).');
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  let writeStream = null;

  try {
    const resp = await fetch(url, {
      signal: controller.signal,
      headers: { 'User-Agent': userAgent }
    });
    if (!resp.ok || !resp.body) {
      throw new Error(`Download fehlgeschlagen (HTTP ${resp.status}).`);
    }

    const totalBytes = Number(resp.headers.get('content-length')) || 0;
    const hash = crypto.createHash('sha256');
    writeStream = fs.createWriteStream(destPath);
    let receivedBytes = 0;
    let lastEmitAt = 0;

    const readable = Readable.fromWeb(resp.body);
    await new Promise((resolve, reject) => {
      readable.on('data', (chunk) => {
        receivedBytes += chunk.length;
        hash.update(chunk);
        const now = Date.now();
        if (typeof onProgress === 'function' && (now - lastEmitAt >= 120 || receivedBytes === totalBytes)) {
          lastEmitAt = now;
          const percent = totalBytes > 0 ? Math.min(100, Math.round((receivedBytes / totalBytes) * 100)) : null;
          onProgress({ receivedBytes, totalBytes, percent });
        }
      });
      readable.on('error', reject);
      writeStream.on('error', reject);
      writeStream.on('finish', resolve);
      readable.pipe(writeStream);
    });

    if (typeof onProgress === 'function') {
      onProgress({ receivedBytes, totalBytes: totalBytes || receivedBytes, percent: 100 });
    }

    return {
      filePath: destPath,
      bytesWritten: receivedBytes,
      sha256: hash.digest('hex').toLowerCase()
    };
  } catch (err) {
    if (writeStream) {
      try { writeStream.destroy(); } catch { /* ignore */ }
    }
    try {
      if (fs.existsSync(destPath)) fs.unlinkSync(destPath);
    } catch { /* ignore */ }
    throw err;
  } finally {
    clearTimeout(timer);
  }
}

function escapeRegExp(str) {
  return String(str).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function formatDesktopExecPath(execPath) {
  return /\s/.test(execPath) ? `"${execPath}"` : execPath;
}

function updateDesktopFilesExec({ oldExecPath, newExecPath, searchDirs = [] }) {
  if (!oldExecPath || !newExecPath || oldExecPath === newExecPath) return [];
  const updated = [];
  const escapedOld = escapeRegExp(oldExecPath);
  const execLineRegex = new RegExp(`^(Exec=)(?:"${escapedOld}"|${escapedOld})(?=\\s|$)`, 'gm');
  const formattedNew = formatDesktopExecPath(newExecPath);

  for (const dir of searchDirs) {
    if (!dir || !fs.existsSync(dir)) continue;
    let entries = [];
    try {
      entries = fs.readdirSync(dir);
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (!entry.endsWith('.desktop')) continue;
      const fullPath = path.join(dir, entry);
      try {
        const stat = fs.statSync(fullPath);
        if (!stat.isFile()) continue;
        const content = fs.readFileSync(fullPath, 'utf8');
        if (!content.includes(oldExecPath)) continue;
        const next = content.replace(execLineRegex, `$1${formattedNew}`);
        if (next !== content) {
          fs.writeFileSync(fullPath, next, { encoding: 'utf8', mode: stat.mode });
          updated.push(fullPath);
        }
      } catch {
        // skip unreadable or unwritable desktop entries
      }
    }
  }
  return updated;
}

function applyAppImageUpdate({ downloadedTempPath, currentAppImagePath, assetName = '', desktopSearchDirs = [] }) {
  if (!downloadedTempPath || !fs.existsSync(downloadedTempPath)) {
    throw new Error('Heruntergeladene Update-Datei nicht gefunden.');
  }
  if (!currentAppImagePath) {
    throw new Error('Kein AppImage-Pfad für das Update vorhanden.');
  }

  const targetDir = path.dirname(currentAppImagePath);
  if (!isWritableDirectory(targetDir)) {
    throw new Error(`Zielordner ist nicht beschreibbar: ${targetDir}`);
  }

  fs.chmodSync(downloadedTempPath, 0o755);

  const currentBase = path.basename(currentAppImagePath);
  const safeAssetName = assetName ? path.basename(assetName) : '';
  const isVersionedCurrent = /-v?\d+\.\d+/i.test(currentBase);
  const useVersionedName = Boolean(isVersionedCurrent && safeAssetName && /\.appimage$/i.test(safeAssetName));

  const finalPath = useVersionedName ? path.join(targetDir, safeAssetName) : currentAppImagePath;
  const samePath = path.resolve(finalPath) === path.resolve(currentAppImagePath);

  fs.renameSync(downloadedTempPath, finalPath);
  fs.chmodSync(finalPath, 0o755);

  let updatedDesktopFiles = [];
  if (!samePath) {
    updatedDesktopFiles = updateDesktopFilesExec({
      oldExecPath: currentAppImagePath,
      newExecPath: finalPath,
      searchDirs: desktopSearchDirs
    });
    try {
      if (fs.existsSync(currentAppImagePath)) {
        fs.unlinkSync(currentAppImagePath);
      }
    } catch {
      // non-fatal if old AppImage cannot be unlinked immediately
    }
  }

  return {
    installedPath: finalPath,
    updatedDesktopFiles,
    replacedInPlace: samePath
  };
}

async function checkLatestRelease(currentVersion, platform = process.platform, options = {}) {
  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 10000);
    const resp = await fetch(LATEST_RELEASE_API_URL, {
      signal: controller.signal,
      headers: {
        Accept: 'application/vnd.github+json',
        'User-Agent': `Folio/${currentVersion} (${platform})`
      }
    });
    clearTimeout(timer);

    if (resp.status === 404) {
      return { status: 'upToDate', currentVersion, latestVersion: currentVersion };
    }
    if (!resp.ok) {
      return { status: 'failed', error: `GitHub-Abfrage fehlgeschlagen (HTTP ${resp.status}).` };
    }
    const json = await resp.json();
    const release = parseLatestReleaseJSON(json, platform, options);
    if (!release) {
      return { status: 'failed', error: 'GitHub-Release-Daten konnten nicht gelesen werden.' };
    }
    if (isVersionNewer(release.version, currentVersion)) {
      return { status: 'updateAvailable', release };
    }
    return { status: 'upToDate', currentVersion, latestVersion: release.version };
  } catch (err) {
    return { status: 'failed', error: err.message || 'Unbekannter Fehler' };
  }
}

module.exports = {
  normalizedVersion,
  isVersionNewer,
  detectLinuxPackageType,
  isWritableDirectory,
  getUpdateInstallCapabilities,
  selectAssetForPlatform,
  findChecksumAsset,
  parseLatestReleaseJSON,
  parseSha256Text,
  computeFileSha256,
  verifyFileSha256,
  isSafeDownloadURL,
  fetchExpectedSha256,
  downloadFileWithProgress,
  updateDesktopFilesExec,
  applyAppImageUpdate,
  checkLatestRelease
};
