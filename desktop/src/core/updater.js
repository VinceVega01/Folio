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

function parseLatestReleaseJSON(json, platform = process.platform, options = {}) {
  if (!json || !json.tag_name) return null;
  const tagName = String(json.tag_name);
  const version = normalizedVersion(tagName);
  const title = (json.name && String(json.name).trim()) || `Folio ${tagName}`;
  const releaseNotes = String(json.body || '').trim();
  const htmlURL = json.html_url || RELEASES_PAGE_URL;
  const publishedAt = json.published_at || null;
  const asset = selectAssetForPlatform(json.assets, platform, options);

  return {
    tagName,
    version,
    title,
    releaseNotes,
    htmlURL,
    publishedAt,
    assetName: asset ? asset.name : null,
    assetDownloadURL: asset ? asset.browser_download_url : null,
    assetSizeBytes: asset ? asset.size : null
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
  selectAssetForPlatform,
  parseLatestReleaseJSON,
  checkLatestRelease
};
