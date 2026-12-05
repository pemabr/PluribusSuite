export interface ZipEntryInput {
  path: string;
  content: string | Uint8Array;
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let j = 0; j < 8; j++) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

export function crc32(data: Uint8Array): number {
  let crc = 0xffffffff;
  for (let i = 0; i < data.length; i++) {
    crc = CRC_TABLE[(crc ^ data[i]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function writeU16(view: DataView, offset: number, value: number) {
  view.setUint16(offset, value & 0xffff, true);
}

function writeU32(view: DataView, offset: number, value: number) {
  view.setUint32(offset, value >>> 0, true);
}

/**
 * Builds an uncompressed (STORE method 0) PKZIP archive in pure TypeScript.
 * Supports both UTF-8 text files and raw binary Uint8Array passthroughs (e.g. nav meshes, .blp, .tga).
 */
export function buildZipArchive(entries: ZipEntryInput[]): Uint8Array {
  const encoder = new TextEncoder();
  const localParts: Uint8Array[] = [];
  const centralParts: Uint8Array[] = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBytes = encoder.encode(entry.path.replace(/^\/+/, ''));
    const dataBytes =
      typeof entry.content === 'string'
        ? encoder.encode(entry.content)
        : entry.content;
    const checksum = crc32(dataBytes);

    // Local File Header (30 bytes + filename)
    const localHeader = new Uint8Array(30 + nameBytes.length);
    const lhView = new DataView(localHeader.buffer);
    writeU32(lhView, 0, 0x04034b50);
    writeU16(lhView, 4, 20);
    writeU16(lhView, 6, 0x0800);
    writeU16(lhView, 8, 0); // STORE
    writeU16(lhView, 10, 0);
    writeU16(lhView, 12, 0x5985);
    writeU32(lhView, 14, checksum);
    writeU32(lhView, 18, dataBytes.length);
    writeU32(lhView, 22, dataBytes.length);
    writeU16(lhView, 26, nameBytes.length);
    writeU16(lhView, 28, 0);
    localHeader.set(nameBytes, 30);

    localParts.push(localHeader, dataBytes);

    // Central Directory Header (46 bytes + filename)
    const centralHeader = new Uint8Array(46 + nameBytes.length);
    const chView = new DataView(centralHeader.buffer);
    writeU32(chView, 0, 0x02014b50);
    writeU16(chView, 4, 20);
    writeU16(chView, 6, 20);
    writeU16(chView, 8, 0x0800);
    writeU16(chView, 10, 0); // STORE
    writeU16(chView, 12, 0);
    writeU16(chView, 14, 0x5985);
    writeU32(chView, 16, checksum);
    writeU32(chView, 20, dataBytes.length);
    writeU32(chView, 24, dataBytes.length);
    writeU16(chView, 28, nameBytes.length);
    writeU16(chView, 30, 0);
    writeU16(chView, 32, 0);
    writeU16(chView, 34, 0);
    writeU16(chView, 36, 0);
    writeU32(chView, 38, 0);
    writeU32(chView, 42, offset);
    centralHeader.set(nameBytes, 46);

    centralParts.push(centralHeader);
    offset += localHeader.length + dataBytes.length;
  }

  const centralSize = centralParts.reduce((sum, p) => sum + p.length, 0);
  const eocd = new Uint8Array(22);
  const eocdView = new DataView(eocd.buffer);
  writeU32(eocdView, 0, 0x06054b50);
  writeU16(eocdView, 4, 0);
  writeU16(eocdView, 6, 0);
  writeU16(eocdView, 8, entries.length);
  writeU16(eocdView, 10, entries.length);
  writeU32(eocdView, 12, centralSize);
  writeU32(eocdView, 16, offset);
  writeU16(eocdView, 20, 0);

  const totalLength = offset + centralSize + eocd.length;
  const output = new Uint8Array(totalLength);
  let cursor = 0;
  for (const part of localParts) {
    output.set(part, cursor);
    cursor += part.length;
  }
  for (const part of centralParts) {
    output.set(part, cursor);
    cursor += part.length;
  }
  output.set(eocd, cursor);

  return output;
}
