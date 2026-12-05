import test from 'node:test';
import assert from 'node:assert/strict';
import { deflateRawSync } from 'node:zlib';
import { buildZipArchive, crc32 } from './zipBuilder';
import { parseTocMetadata, readZipProject } from './zipReader';
import { auditAndModernizeLua } from './luaMigrator';

function buildDeflatedZip(entries: { path: string; content: string }[]): Uint8Array {
  const encoder = new TextEncoder();
  const localParts: Uint8Array[] = [];
  const centralParts: Uint8Array[] = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBytes = encoder.encode(entry.path);
    const rawBytes = encoder.encode(entry.content);
    const compressed = new Uint8Array(deflateRawSync(rawBytes));
    const checksum = crc32(rawBytes);

    const lh = new Uint8Array(30 + nameBytes.length);
    const lhv = new DataView(lh.buffer);
    lhv.setUint32(0, 0x04034b50, true);
    lhv.setUint16(4, 20, true);
    lhv.setUint16(6, 0x0800, true);
    lhv.setUint16(8, 8, true); // DEFLATE
    lhv.setUint32(14, checksum, true);
    lhv.setUint32(18, compressed.length, true);
    lhv.setUint32(22, rawBytes.length, true);
    lhv.setUint16(26, nameBytes.length, true);
    lh.set(nameBytes, 30);

    localParts.push(lh, compressed);

    const ch = new Uint8Array(46 + nameBytes.length);
    const chv = new DataView(ch.buffer);
    chv.setUint32(0, 0x02014b50, true);
    chv.setUint16(4, 20, true);
    chv.setUint16(6, 20, true);
    chv.setUint16(8, 0x0800, true);
    chv.setUint16(10, 8, true); // DEFLATE
    chv.setUint32(16, checksum, true);
    chv.setUint32(20, compressed.length, true);
    chv.setUint32(24, rawBytes.length, true);
    chv.setUint16(28, nameBytes.length, true);
    chv.setUint32(42, offset, true);
    ch.set(nameBytes, 46);

    centralParts.push(ch);
    offset += lh.length + compressed.length;
  }

  const centralSize = centralParts.reduce((s, p) => s + p.length, 0);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, centralSize, true);
  ev.setUint32(16, offset, true);

  const out = new Uint8Array(offset + centralSize + eocd.length);
  let pos = 0;
  for (const p of [...localParts, ...centralParts, eocd]) {
    out.set(p, pos);
    pos += p.length;
  }
  return out;
}

test('parseTocMetadata extracts stripped title, author, version, and interfaces', () => {
  const toc = [
    '## Interface: 110105, 11507',
    '## Title: |cffD9A441Pluribus|r Core',
    '## Author: Peter',
    '## Version: 0.9.4',
  ].join('\n');

  const meta = parseTocMetadata(toc);
  assert.equal(meta.title, 'Pluribus Core');
  assert.equal(meta.author, 'Peter');
  assert.equal(meta.version, '0.9.4');
  assert.deepEqual(meta.interfaces, ['110105', '11507']);
});

test('readZipProject preserves .pkgmeta, binary nav meshes, and classifies workflows while skipping .git', async () => {
  const meshBytes = new Uint8Array([0x4e, 0x41, 0x56, 0x4d, 0x00, 0xff, 0x10]);
  const zip = buildZipArchive([
    { path: 'pluribus-main/.git/HEAD', content: 'ref: refs/heads/main\n' },
    { path: 'pluribus-main/.pkgmeta', content: 'package-as: Pluribus\n' },
    { path: 'pluribus-main/Pluribus.toc', content: '## Title: Pluribus\n## Author: Dev\nCore.lua\n' },
    { path: 'pluribus-main/Core.lua', content: 'local n = GetSpellInfo(2825)\n' },
    { path: 'pluribus-main/NavMesh/azeroth.nav', content: meshBytes },
    {
      path: 'pluribus-main/.github/workflows/auto-fix.yml',
      content: 'name: AutoFix\njobs:\n  fix:\n    steps:\n      - run: gh pr create\n',
    },
    {
      path: 'pluribus-main/.github/workflows/release.yml',
      content: 'name: Release\njobs:\n  deploy:\n    steps:\n      - uses: BigWigsMods/packager@v2\n',
    },
  ]);

  const result = await readZipProject(zip, (src) => auditAndModernizeLua(src).diagnostics.length);
  assert.equal(result.rootFolderName, 'pluribus-main');
  assert.equal(result.files.length, 6);
  assert.equal(result.hasPkgMeta, true);
  assert.equal(result.navMeshCount, 1);
  assert.equal(result.workflowDeleteCount, 1);
  assert.equal(result.workflowReworkCount, 1);
  assert.equal(result.tocMeta.title, 'Pluribus');
  assert.equal(result.tocMeta.author, 'Dev');

  const navMesh = result.files.find((f) => f.path === 'NavMesh/azeroth.nav')!;
  assert.equal(navMesh.isBinary, true);
  assert.equal(navMesh.protectedAsset, true);
  assert.deepEqual(Array.from(result.binaryBlobs['NavMesh/azeroth.nav']), Array.from(meshBytes));

  const autoFix = result.files.find((f) => f.path === '.github/workflows/auto-fix.yml')!;
  assert.equal(autoFix.kind, 'workflow');
  assert.equal(autoFix.workflowAction, 'delete');
  assert.equal(autoFix.includeInBuild, false);

  const release = result.files.find((f) => f.path === '.github/workflows/release.yml')!;
  assert.equal(release.kind, 'workflow');
  assert.equal(release.workflowAction, 'rework');
  assert.equal(release.includeInBuild, true);

  const coreLua = result.files.find((f) => f.path === 'Core.lua')!;
  assert.equal(coreLua.kind, 'lua');
  assert.equal(coreLua.issueCount, 1);
});

test('readZipProject unpacks real DEFLATE-compressed zip archives', async () => {
  const deflated = buildDeflatedZip([
    { path: 'pluribus-git/Modules/Loot.lua', content: 'local slots = GetContainerNumSlots(0)\nprint(slots)\n' },
  ]);

  const result = await readZipProject(deflated, (src) => auditAndModernizeLua(src).diagnostics.length);
  assert.equal(result.files.length, 1);
  assert.equal(result.files[0].path, 'Modules/Loot.lua');
  assert.ok(result.files[0].content.includes('GetContainerNumSlots(0)'));
  assert.equal(result.files[0].issueCount, 1);
});

test('readZipProject rejects non-ZIP buffers cleanly', async () => {
  const bogus = new TextEncoder().encode('not a zip file at all');
  await assert.rejects(() => readZipProject(bogus), /too small|valid ZIP/i);
});
