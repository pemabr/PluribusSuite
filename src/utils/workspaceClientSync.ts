import { ImportedProjectFile } from './zipReader';

export interface WorkspaceSyncProgress {
  syncedFiles: number;
  totalFiles: number;
  syncedBytes: number;
  totalBytes: number;
  currentPath: string;
}

export interface WorkspaceSyncResult {
  ok: boolean;
  fileCount?: number;
  binaryCount?: number;
  error?: string;
}

const MAX_BATCH_RAW_BYTES = 2 * 1024 * 1024; // 2 MB raw (~2.7 MB base64 JSON, well under Cloud Run 32 MB limit)
const MAX_BATCH_ITEMS = 60;
const BINARY_SLICE_BYTES = 2 * 1024 * 1024;

function uint8ToBase64(bytes: Uint8Array): string {
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

async function postJson(
  url: string,
  body: unknown
): Promise<{ ok: boolean; data?: Record<string, unknown>; error?: string }> {
  try {
    const res = await fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 'pluribus-studio',
      },
      body: JSON.stringify(body),
    });
    let parsed: Record<string, unknown> | undefined;
    try {
      parsed = (await res.json()) as Record<string, unknown>;
    } catch {
      parsed = undefined;
    }
    if (!res.ok) {
      const msg =
        (parsed && typeof parsed.error === 'string' && parsed.error) ||
        `HTTP ${res.status} (${res.statusText || 'Upload failed'})`;
      return { ok: false, error: msg };
    }
    return { ok: true, data: parsed };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : 'Network error during upload.',
    };
  }
}

interface BatchItem {
  path: string;
  isBinary: boolean;
  content?: string;
  base64?: string;
  append?: boolean;
}

/**
 * Syncs an imported repository (text + arbitrarily large binary nav meshes) to /imported-repo
 * in small chunks so every HTTP request stays well under proxy body limits and reports live progress.
 */
export async function syncRepoToWorkspaceChunked(
  projectName: string,
  files: ImportedProjectFile[],
  binaryBlobs: Record<string, Uint8Array>,
  onProgress?: (p: WorkspaceSyncProgress) => void
): Promise<WorkspaceSyncResult> {
  const startRes = await postJson('/api/workspace-import/start', { projectName });
  if (!startRes.ok) {
    return { ok: false, error: startRes.error || 'Could not start workspace sync.' };
  }

  const totalFiles = files.length;
  const totalBytes = Math.max(
    1,
    files.reduce((sum, f) => {
      if (f.isBinary) {
        const blob = binaryBlobs[f.path];
        return sum + (blob ? blob.length : 0);
      }
      return sum + f.byteSize;
    }, 0)
  );

  let syncedFiles = 0;
  let syncedBytes = 0;
  let batch: BatchItem[] = [];
  let batchRawBytes = 0;
  let batchFileCount = 0;

  const flushBatch = async (currentPath: string): Promise<string | null> => {
    if (batch.length === 0) return null;
    const res = await postJson('/api/workspace-import/batch', { files: batch });
    if (!res.ok) {
      return res.error || 'Batch upload failed.';
    }
    syncedFiles += batchFileCount;
    syncedBytes += batchRawBytes;
    batch = [];
    batchRawBytes = 0;
    batchFileCount = 0;
    onProgress?.({
      syncedFiles: Math.min(syncedFiles, totalFiles),
      totalFiles,
      syncedBytes: Math.min(syncedBytes, totalBytes),
      totalBytes,
      currentPath,
    });
    return null;
  };

  for (const file of files) {
    if (file.isBinary) {
      const blob = binaryBlobs[file.path];
      if (!blob || blob.length === 0) {
        syncedFiles += 1;
        continue;
      }

      if (blob.length > BINARY_SLICE_BYTES) {
        const flushErr = await flushBatch(file.path);
        if (flushErr) return { ok: false, error: flushErr };

        for (let offset = 0; offset < blob.length; offset += BINARY_SLICE_BYTES) {
          const slice = blob.subarray(
            offset,
            Math.min(blob.length, offset + BINARY_SLICE_BYTES)
          );
          const sliceRes = await postJson('/api/workspace-import/batch', {
            files: [
              {
                path: file.path,
                isBinary: true,
                base64: uint8ToBase64(slice),
                append: offset > 0,
              },
            ],
          });
          if (!sliceRes.ok) {
            return {
              ok: false,
              error: sliceRes.error || `Failed uploading ${file.path}.`,
            };
          }
          syncedBytes += slice.length;
          if (offset + slice.length >= blob.length) {
            syncedFiles += 1;
          }
          onProgress?.({
            syncedFiles: Math.min(syncedFiles, totalFiles),
            totalFiles,
            syncedBytes: Math.min(syncedBytes, totalBytes),
            totalBytes,
            currentPath: file.path,
          });
        }
        continue;
      }

      if (
        batch.length >= MAX_BATCH_ITEMS ||
        batchRawBytes + blob.length > MAX_BATCH_RAW_BYTES
      ) {
        const flushErr = await flushBatch(file.path);
        if (flushErr) return { ok: false, error: flushErr };
      }

      batch.push({
        path: file.path,
        isBinary: true,
        base64: uint8ToBase64(blob),
      });
      batchRawBytes += blob.length;
      batchFileCount += 1;
    } else {
      const textBytes = new TextEncoder().encode(file.content).length;
      if (
        batch.length >= MAX_BATCH_ITEMS ||
        batchRawBytes + textBytes > MAX_BATCH_RAW_BYTES
      ) {
        const flushErr = await flushBatch(file.path);
        if (flushErr) return { ok: false, error: flushErr };
      }
      batch.push({
        path: file.path,
        isBinary: false,
        content: file.content,
      });
      batchRawBytes += textBytes;
      batchFileCount += 1;
    }
  }

  const finalFlushErr = await flushBatch(files[files.length - 1]?.path || '');
  if (finalFlushErr) return { ok: false, error: finalFlushErr };

  const finishRes = await postJson('/api/workspace-import/finish', {
    projectName,
  });
  if (!finishRes.ok) {
    return { ok: false, error: finishRes.error || 'Could not finalize sync.' };
  }

  return {
    ok: true,
    fileCount:
      typeof finishRes.data?.fileCount === 'number'
        ? finishRes.data.fileCount
        : totalFiles,
    binaryCount:
      typeof finishRes.data?.binaryCount === 'number'
        ? finishRes.data.binaryCount
        : 0,
  };
}
