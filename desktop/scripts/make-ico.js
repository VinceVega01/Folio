const fs = require('fs');
const path = require('path');

const iconsetDir = process.argv[2];
const outIcoPath = process.argv[3];

if (!iconsetDir || !outIcoPath) {
  console.error('Usage: node make-ico.js <iconsetDir> <output.ico>');
  process.exit(1);
}

const entries = [
  { file: 'icon_16x16.png', size: 16 },
  { file: 'icon_32x32.png', size: 32 },
  { file: 'icon_32x32@2x.png', size: 64 },
  { file: 'icon_128x128.png', size: 128 },
  { file: 'icon_256x256.png', size: 256 }
];

const images = entries.map((entry) => {
  const buf = fs.readFileSync(path.join(iconsetDir, entry.file));
  return { size: entry.size, data: buf };
});

// ICO header (6 bytes) + N directory entries (16 bytes each)
const headerSize = 6 + images.length * 16;
const totalDataSize = images.reduce((acc, img) => acc + img.data.length, 0);
const output = Buffer.alloc(headerSize + totalDataSize);

// ICONDIR
output.writeUInt16LE(0, 0); // reserved
output.writeUInt16LE(1, 2); // type = 1 (icon)
output.writeUInt16LE(images.length, 4);

let dirOffset = 6;
let dataOffset = headerSize;

for (const img of images) {
  const dim = img.size >= 256 ? 0 : img.size;
  output.writeUInt8(dim, dirOffset);      // bWidth
  output.writeUInt8(dim, dirOffset + 1);  // bHeight
  output.writeUInt8(0, dirOffset + 2);    // bColorCount
  output.writeUInt8(0, dirOffset + 3);    // bReserved
  output.writeUInt16LE(1, dirOffset + 4); // wPlanes
  output.writeUInt16LE(32, dirOffset + 6);// wBitCount
  output.writeUInt32LE(img.data.length, dirOffset + 8); // dwBytesInRes
  output.writeUInt32LE(dataOffset, dirOffset + 12);     // dwImageOffset

  img.data.copy(output, dataOffset);
  dirOffset += 16;
  dataOffset += img.data.length;
}

fs.mkdirSync(path.dirname(outIcoPath), { recursive: true });
fs.writeFileSync(outIcoPath, output);
console.log(`Generated ${outIcoPath} (${output.length} bytes, ${images.length} sizes)`);
