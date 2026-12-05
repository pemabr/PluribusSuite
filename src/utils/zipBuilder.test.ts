import test from 'node:test';
import assert from 'node:assert/strict';
import { buildZipArchive, crc32 } from './zipBuilder';

test('crc32 matches IEEE 802.3 standard test vector "123456789"', () => {
  const bytes = new TextEncoder().encode('123456789');
  assert.equal(crc32(bytes), 0xcbf43926);
});

test('buildZipArchive produces valid PKZIP local headers, central directory, and EOCD', () => {
  const zip = buildZipArchive([
    { path: 'Everforge/Everforge.toc', content: '## Interface: 110105\n' },
    { path: 'Everforge/Core/Compat.lua', content: 'local _, ns = ...\n' },
  ]);

  const view = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
  // Starts with PK\x03\x04 local file header signature
  assert.equal(view.getUint32(0, true), 0x04034b50);
  // Ends with PK\x05\x06 EOCD signature (22 bytes from end)
  const eocdOffset = zip.length - 22;
  assert.equal(view.getUint32(eocdOffset, true), 0x06054b50);
  // Entry count = 2
  assert.equal(view.getUint16(eocdOffset + 8, true), 2);
  assert.equal(view.getUint16(eocdOffset + 10, true), 2);
});
