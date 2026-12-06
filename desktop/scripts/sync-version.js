const fs = require('fs');
const path = require('path');

const rootDir = path.resolve(__dirname, '..');
const appVersionPath = path.resolve(rootDir, '../Sources/Folio/Core/AppVersion.swift');
const packageJsonPath = path.resolve(rootDir, 'package.json');

const checkOnly = process.argv.includes('--check');

const swiftSource = fs.readFileSync(appVersionPath, 'utf8');
const match = swiftSource.match(/public static let current = "([^"]+)"/);
if (!match || !match[1]) {
  console.error('Could not find AppVersion.current in', appVersionPath);
  process.exit(1);
}

const swiftVersion = match[1].trim();
const pkg = JSON.parse(fs.readFileSync(packageJsonPath, 'utf8'));

if (pkg.version !== swiftVersion) {
  if (checkOnly) {
    console.error(`Version mismatch: desktop/package.json=${pkg.version}, AppVersion.swift=${swiftVersion}`);
    process.exit(1);
  }
  pkg.version = swiftVersion;
  fs.writeFileSync(packageJsonPath, JSON.stringify(pkg, null, 2) + '\n', 'utf8');
  console.log(`Synced desktop/package.json version -> ${swiftVersion}`);
} else {
  console.log(`desktop/package.json version matches AppVersion.swift (${swiftVersion})`);
}
