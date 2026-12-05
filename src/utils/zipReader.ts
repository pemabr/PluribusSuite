import {
  assessWorkflowOrScript,
  isCurseForgeConfigPath,
  isNavMeshPath,
  isWorkflowOrScriptPath,
  WorkflowAction,
  WorkflowCategory,
} from './workflowReworker';

export type ImportedFileKind =
  | 'lua'
  | 'toc'
  | 'xml'
  | 'workflow'
  | 'script'
  | 'config'
  | 'binary'
  | 'text';

export interface ImportedProjectFile {
  id: string;
  path: string;
  originalContent: string;
  content: string;
  kind: ImportedFileKind;
  isBinary: boolean;
  byteSize: number;
  includeInBuild: boolean;
  modernized: boolean;
  issueCount: number;
  protectedAsset: boolean;
  workflowAction?: WorkflowAction;
  workflowCategory?: WorkflowCategory;
  workflowReason?: string;
}

export interface ParsedTocMeta {
  title?: string;
  author?: string;
  version?: string;
  interfaces?: string[];
}

export interface ZipImportResult {
  files: ImportedProjectFile[];
  binaryBlobs: Record<string, Uint8Array>;
  skippedCount: number;
  tocMeta: ParsedTocMeta;
  rootFolderName: string | null;
  hasPkgMeta: boolean;
  navMeshCount: number;
  workflowDeleteCount: number;
  workflowReworkCount: number;
}

const TEXT_EXTS = new Set([
  '.lua',
  '.toc',
  '.xml',
  '.yml',
  '.yaml',
  '.sh',
  '.py',
  '.ps1',
  '.bat',
  '.js',
  '.ts',
  '.json',
  '.md',
  '.txt',
  '.cfg',
  '.ini',
]);

const TEXT_BASENAMES = new Set([
  '.pkgmeta',
  '.luacheckrc',
  '.gitignore',
  '.release',
  'license',
  'readme',
]);

const IGNORED_SEGMENTS = new Set(['.git', 'node_modules', '__MACOSX']);

export function shouldIgnorePath(path: string): boolean {
  const normalized = path.replace(/\\/g, '/').replace(/^\/+/, '');
  if (!normalized || normalized.endsWith('/')) return true;
  const segments = normalized.split('/');
  if (segments.some((seg) => IGNORED_SEGMENTS.has(seg) || seg === '.DS_Store')) {
    return true;
  }
  return false;
}

export function classifyFileKind(path: string): {
  kind: ImportedFileKind;
  isBinary: boolean;
} {
  const norm = path.replace(/\\/g, '/').toLowerCase();
  const base = norm.split('/').pop() || '';
  const dot = base.lastIndexOf('.');
  const ext = dot >= 0 ? base.slice(dot) : '';

  if (/(?:^|\/)\.github\/workflows\//.test(norm) && (ext === '.yml' || ext === '.yaml')) {
    return { kind: 'workflow', isBinary: false };
  }
  if (isCurseForgeConfigPath(norm)) {
    return { kind: 'config', isBinary: false };
  }
  if (ext === '.lua') return { kind: 'lua', isBinary: false };
  if (ext === '.toc') return { kind: 'toc', isBinary: false };
  if (ext === '.xml') return { kind: 'xml', isBinary: false };
  if (
    ext === '.sh' ||
    ext === '.py' ||
    ext === '.ps1' ||
    ext === '.bat' ||
    (/(?:^|\/)(?:scripts|tools)\//.test(norm) && TEXT_EXTS.has(ext))
  ) {
    return { kind: 'script', isBinary: false };
  }
  if (TEXT_EXTS.has(ext) || TEXT_BASENAMES.has(base)) {
    return { kind: 'text', isBinary: false };
  }
  // Preserve nav meshes (.nav, .mmap, .mmtile, .bin), textures (.blp, .tga), sounds (.ogg) as raw binary passthroughs
  return { kind: 'binary', isBinary: true };
}

export function parseTocMetadata(tocContent: string): ParsedTocMeta {
  const meta: ParsedTocMeta = {};
  const lines = tocContent.split(/\r?\n/);
  for (const line of lines) {
    const match = line.match(/^##\s*([A-Za-z0-9_-]+)\s*:\s*(.+)$/);
    if (!match) continue;
    const key = match[1].toLowerCase();
    const val = match[2].trim();
    if (key === 'title') {
      meta.title = val.replace(/\|c[0-9a-fA-F]{8}/g, '').replace(/\|r/g, '').trim();
    } else if (key === 'author') {
      meta.author = val;
    } else if (key === 'version') {
      meta.version = val;
    } else if (key === 'interface') {
      meta.interfaces = val
        .split(/[,\s]+/)
        .map((s) => s.trim())
        .filter((s) => /^\d{5,6}$/.test(s));
    }
  }
  return meta;
}

async function inflateRaw(compressed: Uint8Array): Promise<Uint8Array> {
  if (typeof DecompressionStream === 'undefined') {
    throw new Error('This browser does not support deflate decompression.');
  }
  const safeSlice = compressed.buffer.slice(
    compressed.byteOffset,
    compressed.byteOffset + compressed.byteLength
  ) as ArrayBuffer;
  const ds = new DecompressionStream('deflate-raw');
  const writer = ds.writable.getWriter();
  const writePromise = writer
    .write(new Uint8Array(safeSlice))
    .then(() => writer.close());
  const outputBuffer = await new Response(ds.readable).arrayBuffer();
  await writePromise;
  return new Uint8Array(outputBuffer);
}

function findEocdOffset(bytes: Uint8Array): number {
  const minOffset = Math.max(0, bytes.length - 65557);
  for (let i = bytes.length - 22; i >= minOffset; i--) {
    if (
      bytes[i] === 0x50 &&
      bytes[i + 1] === 0x4b &&
      bytes[i + 2] === 0x05 &&
      bytes[i + 3] === 0x06
    ) {
      return i;
    }
  }
  return -1;
}

interface RawExtractedEntry {
  path: string;
  kind: ImportedFileKind;
  isBinary: boolean;
  textContent: string;
  rawBytes?: Uint8Array;
  byteSize: number;
}

function stripCommonRoot(entries: RawExtractedEntry[]) {
  if (entries.length === 0) return { rootFolderName: null, normalized: entries };
  const firstSegments = entries.map((e) => {
    const idx = e.path.indexOf('/');
    return idx > 0 ? e.path.slice(0, idx) : null;
  });
  const candidate = firstSegments[0];
  if (candidate && firstSegments.every((s) => s === candidate)) {
    return {
      rootFolderName: candidate,
      normalized: entries.map((e) => ({
        ...e,
        path: e.path.slice(candidate.length + 1),
      })),
    };
  }
  return { rootFolderName: null, normalized: entries };
}

function finalizeImportResult(
  rawEntries: RawExtractedEntry[],
  skippedCount: number,
  countIssues?: (luaSource: string) => number
): ZipImportResult {
  const { rootFolderName, normalized } = stripCommonRoot(rawEntries);
  const tocEntry = normalized.find((e) => e.kind === 'toc');
  const tocMeta = tocEntry ? parseTocMetadata(tocEntry.textContent) : {};

  const binaryBlobs: Record<string, Uint8Array> = {};
  let hasPkgMeta = false;
  let navMeshCount = 0;
  let workflowDeleteCount = 0;
  let workflowReworkCount = 0;

  const files: ImportedProjectFile[] = normalized.map((entry, idx) => {
    const protectedAsset =
      isNavMeshPath(entry.path) || isCurseForgeConfigPath(entry.path);
    if (isCurseForgeConfigPath(entry.path) && entry.path.toLowerCase().endsWith('.pkgmeta')) {
      hasPkgMeta = true;
    }
    if (isNavMeshPath(entry.path)) {
      navMeshCount += 1;
    }

    if (entry.isBinary && entry.rawBytes) {
      binaryBlobs[entry.path] = entry.rawBytes;
    }

    let workflowAction: WorkflowAction | undefined;
    let workflowCategory: WorkflowCategory | undefined;
    let workflowReason: string | undefined;
    let includeInBuild = true;

    if (!entry.isBinary && isWorkflowOrScriptPath(entry.path)) {
      const assessment = assessWorkflowOrScript(entry.path, entry.textContent);
      workflowAction = assessment.action;
      workflowCategory = assessment.category;
      workflowReason = assessment.reason;
      if (assessment.action === 'delete') {
        workflowDeleteCount += 1;
        includeInBuild = false; // Auto-fix scripts/workflows excluded by default
      } else if (assessment.action === 'rework') {
        workflowReworkCount += 1;
      }
    }

    return {
      id: `imp-${Date.now().toString(36)}-${idx}`,
      path: entry.path,
      originalContent: entry.textContent,
      content: entry.textContent,
      kind: entry.kind,
      isBinary: entry.isBinary,
      byteSize: entry.byteSize,
      includeInBuild,
      modernized: false,
      issueCount:
        entry.kind === 'lua' && countIssues ? countIssues(entry.textContent) : 0,
      protectedAsset,
      workflowAction,
      workflowCategory,
      workflowReason,
    };
  });

  return {
    files,
    binaryBlobs,
    skippedCount,
    tocMeta,
    rootFolderName,
    hasPkgMeta,
    navMeshCount,
    workflowDeleteCount,
    workflowReworkCount,
  };
}

/**
 * Extracts a full Git WoW addon repository from a PKZIP archive (STORE or DEFLATE).
 * Keeps .github/workflows, scripts, .pkgmeta, .toc, .lua, .xml, AND raw binary nav meshes/assets intact.
 */
export async function readZipProject(
  buffer: ArrayBuffer | Uint8Array,
  countIssues?: (luaSource: string) => number,
  onProgress?: (processed: number, total: number, currentPath: string) => void
): Promise<ZipImportResult> {
  const bytes = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
  if (bytes.length < 22) {
    throw new Error('File is too small to be a valid .zip archive.');
  }

  const eocdOffset = findEocdOffset(bytes);
  if (eocdOffset < 0) {
    throw new Error(
      'Could not find a valid ZIP directory. Make sure you selected a .zip archive.'
    );
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const totalEntries = view.getUint16(eocdOffset + 10, true);
  const centralDirOffset = view.getUint32(eocdOffset + 16, true);

  const decoder = new TextDecoder('utf-8', { fatal: false });
  const rawEntries: RawExtractedEntry[] = [];
  let skippedCount = 0;

  let cursor = centralDirOffset;
  for (let i = 0; i < totalEntries; i++) {
    if (
      cursor + 46 > bytes.length ||
      view.getUint32(cursor, true) !== 0x02014b50
    ) {
      throw new Error('ZIP central directory is malformed.');
    }

    const compressionMethod = view.getUint16(cursor + 10, true);
    const compressedSize = view.getUint32(cursor + 20, true);
    const fileNameLength = view.getUint16(cursor + 28, true);
    const extraLength = view.getUint16(cursor + 30, true);
    const commentLength = view.getUint16(cursor + 32, true);
    const localHeaderOffset = view.getUint32(cursor + 42, true);

    const rawPath = decoder
      .decode(bytes.subarray(cursor + 46, cursor + 46 + fileNameLength))
      .replace(/\\/g, '/')
      .replace(/^\/+/, '');

    cursor += 46 + fileNameLength + extraLength + commentLength;

    if (onProgress && (i % 15 === 0 || i === totalEntries - 1)) {
      onProgress(i + 1, totalEntries, rawPath);
      if (i % 45 === 0) {
        await new Promise((r) => setTimeout(r, 0));
      }
    }

    if (shouldIgnorePath(rawPath)) {
      continue;
    }

    if (
      localHeaderOffset + 30 > bytes.length ||
      view.getUint32(localHeaderOffset, true) !== 0x04034b50
    ) {
      skippedCount += 1;
      continue;
    }
    const localNameLen = view.getUint16(localHeaderOffset + 26, true);
    const localExtraLen = view.getUint16(localHeaderOffset + 28, true);
    const dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
    const compressedSlice = bytes.subarray(dataStart, dataStart + compressedSize);

    let fileBytes: Uint8Array;
    if (compressionMethod === 0) {
      fileBytes = new Uint8Array(compressedSlice);
    } else if (compressionMethod === 8) {
      fileBytes = await inflateRaw(compressedSlice);
    } else {
      skippedCount += 1;
      continue;
    }

    const { kind, isBinary } = classifyFileKind(rawPath);
    rawEntries.push({
      path: rawPath,
      kind,
      isBinary,
      textContent: isBinary ? '' : decoder.decode(fileBytes),
      rawBytes: isBinary ? fileBytes : undefined,
      byteSize: fileBytes.length,
    });
  }

  return finalizeImportResult(rawEntries, skippedCount, countIssues);
}

export async function normalizeUploadedFiles(
  fileList: { path: string; bytes: Uint8Array }[],
  countIssues?: (luaSource: string) => number
): Promise<ZipImportResult> {
  const decoder = new TextDecoder('utf-8', { fatal: false });
  const rawEntries: RawExtractedEntry[] = [];

  for (const item of fileList) {
    const cleanPath = item.path.replace(/\\/g, '/').replace(/^\/+/, '');
    if (shouldIgnorePath(cleanPath)) continue;
    const { kind, isBinary } = classifyFileKind(cleanPath);
    rawEntries.push({
      path: cleanPath,
      kind,
      isBinary,
      textContent: isBinary ? '' : decoder.decode(item.bytes),
      rawBytes: isBinary ? item.bytes : undefined,
      byteSize: item.bytes.length,
    });
  }

  return finalizeImportResult(rawEntries, 0, countIssues);
}
