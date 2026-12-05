import path from 'node:path';

export const MAX_IMPORT_FILES = 10000;
export const MAX_TOTAL_BYTES = 250 * 1024 * 1024; // 250 MB across chunked batches

/**
 * Resolves a user-supplied relative repository path strictly inside `baseDir`.
 * Returns null for absolute paths, drive letters, null bytes, `..` traversal,
 * or any path escaping `baseDir + path.sep`.
 */
export function resolveConfinedPath(
  baseDir: string,
  relativePath: string
): string | null {
  if (typeof relativePath !== 'string' || relativePath.length === 0) {
    return null;
  }
  if (relativePath.includes('\0')) return null;

  const normalized = relativePath.replace(/\\/g, '/').trim();
  if (
    !normalized ||
    normalized.startsWith('/') ||
    /^[A-Za-z]:/.test(normalized)
  ) {
    return null;
  }

  const segments = normalized.split('/').filter((s) => s.length > 0);
  if (
    segments.length === 0 ||
    segments.some((seg) => seg === '.' || seg === '..')
  ) {
    return null;
  }

  const resolvedBase = path.resolve(baseDir);
  const resolvedTarget = path.resolve(resolvedBase, ...segments);
  const prefix = resolvedBase.endsWith(path.sep)
    ? resolvedBase
    : resolvedBase + path.sep;

  if (!resolvedTarget.startsWith(prefix)) {
    return null;
  }
  return resolvedTarget;
}
