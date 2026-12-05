import fs from 'node:fs';
import path from 'node:path';
import express from 'express';
import type { NextFunction, Request, Response } from 'express';
import { createServer as createViteServer } from 'vite';
import { buildZipArchive, type ZipEntryInput } from './src/utils/zipBuilder.ts';
import { readZipProject } from './src/utils/zipReader.ts';
import {
  MAX_IMPORT_FILES,
  MAX_TOTAL_BYTES,
  resolveConfinedPath,
} from './src/utils/workspacePathGuard.ts';
import {
  applyLuaHudDefaults,
  readAllLuaHudDefaults,
  validateHudUpdatesPayload,
} from './src/utils/luaHudDefaults.ts';

const PORT = Number(process.env.PORT) || 3000;
const IS_PROD = process.env.NODE_ENV === 'production';
const WORKSPACE_ROOT = process.cwd();
const IMPORT_ROOT = path.resolve(WORKSPACE_ROOT, 'imported-repo');
const META_FILENAME = '.import-meta.json';
const EXCLUDED_DIRS = new Set(['node_modules', '.git', 'dist-release', '__pycache__', '.wowhead_cache']);
const LIVE_REPO_ALLOWED_ROOT_DIRS = new Set([
  '.github',
  'PluribusCore',
  'PluribusDB',
  'PluribusEconomy',
  'PluribusGear',
  'PluribusGuild',
  'PluribusHealer',
  'PluribusInventory',
  'PluribusLoot',
  'PluribusNavigation',
  'PluribusRaid',
  'PluribusTooltips',
  'scripts',
  'tests',
  'tools',
]);
const LIVE_REPO_ALLOWED_ROOT_FILES = new Set([
  '.pkgmeta',
  'curseforge-projects.json',
  'LICENSE',
  'README.md',
  'update_pluribus.bat',
]);

let activeSyncBytes = 0;
let activeSyncFiles = 0;
let activeSyncBinaries = 0;
const activeSyncPaths = new Set<string>();

function isCrossOriginRequest(req: Request): boolean {
  const secFetchSite = req.get('sec-fetch-site');
  if (secFetchSite && secFetchSite === 'cross-site') {
    return true;
  }
  const origin = req.get('origin');
  if (origin) {
    try {
      const originHost = new URL(origin).host;
      const expectedHost = req.get('x-forwarded-host') || req.get('host') || '';
      if (expectedHost && originHost !== expectedHost) {
        return true;
      }
    } catch {
      return true;
    }
  }
  return false;
}

function requireDevWorkspaceOrigin(
  req: Request,
  res: Response,
  next: NextFunction
): void {
  if (IS_PROD) {
    res.status(403).json({
      error: 'Workspace filesystem sync is disabled in production builds.',
    });
    return;
  }

  if (req.get('x-requested-with') !== 'pluribus-studio') {
    res.status(403).json({ error: 'Missing required workspace sync header.' });
    return;
  }

  if (isCrossOriginRequest(req)) {
    res.status(403).json({ error: 'Cross-origin workspace write blocked.' });
    return;
  }

  next();
}

function resetImportRoot(): void {
  if (fs.existsSync(IMPORT_ROOT)) {
    fs.rmSync(IMPORT_ROOT, { recursive: true, force: true });
  }
  fs.mkdirSync(IMPORT_ROOT, { recursive: true });
  activeSyncBytes = 0;
  activeSyncFiles = 0;
  activeSyncBinaries = 0;
  activeSyncPaths.clear();
}

function writeConfinedFile(
  relPath: string,
  data: string | Uint8Array,
  append = false
): boolean {
  const target = resolveConfinedPath(IMPORT_ROOT, relPath);
  if (!target) return false;
  fs.mkdirSync(path.dirname(target), { recursive: true });
  if (append) {
    fs.appendFileSync(target, data);
  } else {
    fs.writeFileSync(target, data);
  }
  return true;
}

interface WorkspaceInspection {
  source: 'root' | 'imported-repo';
  fileCount: number;
  totalBytes: number;
  workflows: string[];
  agentScripts: string[];
  addonDirs: string[];
  hasPkgMeta: boolean;
  hasCurseForgeProjects: boolean;
  hasNavMesh: boolean;
}

function hasLiveRootRepo(): boolean {
  return (
    fs.existsSync(path.join(WORKSPACE_ROOT, 'PluribusCore', 'PluribusCore.toc')) &&
    fs.existsSync(path.join(WORKSPACE_ROOT, '.pkgmeta'))
  );
}

function walkLiveRootRepoFiles(
  onFile: (relPosixPath: string, absPath: string, size: number) => void
): void {
  const rootEntries = fs.readdirSync(WORKSPACE_ROOT, { withFileTypes: true });
  rootEntries.sort((a, b) => a.name.localeCompare(b.name));

  const visitDir = (dirAbs: string, relPrefix: string) => {
    const entries = fs.readdirSync(dirAbs, { withFileTypes: true });
    entries.sort((a, b) => a.name.localeCompare(b.name));

    for (const ent of entries) {
      if (ent.isSymbolicLink()) continue;
      if (ent.isDirectory() && EXCLUDED_DIRS.has(ent.name)) continue;

      const relPosix = `${relPrefix}/${ent.name}`;
      const confined = resolveConfinedPath(WORKSPACE_ROOT, relPosix);
      if (!confined) continue;

      const stat = fs.lstatSync(confined);
      if (stat.isSymbolicLink()) continue;
      if (stat.isDirectory()) {
        visitDir(confined, relPosix);
      } else if (stat.isFile()) {
        onFile(relPosix, confined, stat.size);
      }
    }
  };

  for (const ent of rootEntries) {
    if (ent.isSymbolicLink()) continue;
    const confined = resolveConfinedPath(WORKSPACE_ROOT, ent.name);
    if (!confined) continue;
    const stat = fs.lstatSync(confined);
    if (stat.isSymbolicLink()) continue;

    if (stat.isDirectory() && LIVE_REPO_ALLOWED_ROOT_DIRS.has(ent.name)) {
      visitDir(confined, ent.name);
    } else if (stat.isFile() && LIVE_REPO_ALLOWED_ROOT_FILES.has(ent.name)) {
      onFile(ent.name, confined, stat.size);
    }
  }
}

function walkWorkspaceFiles(
  onFile: (relPosixPath: string, absPath: string, size: number) => void
): 'root' | 'imported-repo' {
  if (hasLiveRootRepo()) {
    walkLiveRootRepoFiles(onFile);
    return 'root';
  }
  if (!fs.existsSync(IMPORT_ROOT)) return 'imported-repo';

  const visit = (dirAbs: string, relPrefix: string) => {
    const entries = fs.readdirSync(dirAbs, { withFileTypes: true });
    entries.sort((a, b) => a.name.localeCompare(b.name));

    for (const ent of entries) {
      if (ent.isSymbolicLink()) continue;
      if (relPrefix === '' && ent.name === META_FILENAME) continue;
      if (ent.isDirectory() && EXCLUDED_DIRS.has(ent.name)) continue;

      const relPosix = relPrefix ? `${relPrefix}/${ent.name}` : ent.name;
      const confined = resolveConfinedPath(IMPORT_ROOT, relPosix);
      if (!confined) continue;

      const stat = fs.lstatSync(confined);
      if (stat.isSymbolicLink()) continue;
      if (stat.isDirectory()) {
        visit(confined, relPosix);
      } else if (stat.isFile()) {
        onFile(relPosix, confined, stat.size);
      }
    }
  };

  visit(IMPORT_ROOT, '');
  return 'imported-repo';
}

function inspectImportedWorkspace(): WorkspaceInspection {
  let fileCount = 0;
  let totalBytes = 0;
  const workflows: string[] = [];
  const agentScripts: string[] = [];
  const addonSet = new Set<string>();
  let hasPkgMeta = false;
  let hasCurseForgeProjects = false;
  let hasNavMesh = false;

  const source = walkWorkspaceFiles((relPosix, _absPath, size) => {
    fileCount += 1;
    totalBytes += size;

    const topDir = relPosix.split('/')[0];
    if (topDir.startsWith('Pluribus') && relPosix.includes('/')) {
      addonSet.add(topDir);
    }
    if (relPosix.startsWith('.github/workflows/') && /\.ya?ml$/i.test(relPosix)) {
      workflows.push(path.posix.basename(relPosix));
    }
    if (relPosix.startsWith('scripts/gemini-agent/') && relPosix.endsWith('.mjs')) {
      agentScripts.push(path.posix.basename(relPosix));
    }
    if (relPosix === '.pkgmeta') hasPkgMeta = true;
    if (relPosix === 'curseforge-projects.json') hasCurseForgeProjects = true;
    if (relPosix === 'PluribusNavigation/Data/ExtractedNavMesh.lua') hasNavMesh = true;
  });

  return {
    source,
    fileCount,
    totalBytes,
    workflows: workflows.sort(),
    agentScripts: agentScripts.sort(),
    addonDirs: Array.from(addonSet).sort(),
    hasPkgMeta,
    hasCurseForgeProjects,
    hasNavMesh,
  };
}

function getSafeProjectSlug(raw: unknown): string {
  const base =
    typeof raw === 'string' && raw.trim()
      ? raw.trim()
      : 'PluribusForever';
  const cleaned = base.replace(/[^a-zA-Z0-9._-]+/g, '-').replace(/^-+|-+$/g, '');
  return (cleaned || 'PluribusForever').slice(0, 80);
}

async function startServer() {
  const app = express();
  app.disable('x-powered-by');

  app.get('/api/workspace-import/status', (_req: Request, res: Response) => {
    const inspection = inspectImportedWorkspace();
    const metaPath = resolveConfinedPath(IMPORT_ROOT, META_FILENAME);
    let meta: Record<string, unknown> = {};
    if (inspection.source === 'imported-repo' && metaPath && fs.existsSync(metaPath)) {
      try {
        meta = JSON.parse(fs.readFileSync(metaPath, 'utf8')) as Record<string, unknown>;
      } catch {
        meta = {};
      }
    }

    if (inspection.fileCount === 0) {
      res.json({ exists: false, devSyncEnabled: !IS_PROD });
      return;
    }

    res.json({
      exists: true,
      source: inspection.source,
      devSyncEnabled: !IS_PROD,
      projectName:
        typeof meta.projectName === 'string' && meta.projectName.trim()
          ? meta.projectName
          : 'PluribusForever',
      updatedAt: typeof meta.updatedAt === 'string' ? meta.updatedAt : undefined,
      fileCount: inspection.fileCount,
      totalBytes: inspection.totalBytes,
      workflows: inspection.workflows,
      agentScripts: inspection.agentScripts,
      addonDirs: inspection.addonDirs,
      hasPkgMeta: inspection.hasPkgMeta,
      hasCurseForgeProjects: inspection.hasCurseForgeProjects,
      hasNavMesh: inspection.hasNavMesh,
    });
  });

  app.get('/api/workspace-import/download-zip', (req: Request, res: Response) => {
    if (IS_PROD) {
      res.status(403).json({
        error: 'Workspace archive download is disabled in production builds.',
      });
      return;
    }
    if (isCrossOriginRequest(req)) {
      res.status(403).json({ error: 'Cross-origin workspace download blocked.' });
      return;
    }

    const metaPath = resolveConfinedPath(IMPORT_ROOT, META_FILENAME);
    let projectSlug = 'PluribusForever';
    if (!hasLiveRootRepo() && metaPath && fs.existsSync(metaPath)) {
      try {
        const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8')) as Record<string, unknown>;
        projectSlug = getSafeProjectSlug(meta.projectName);
      } catch {
        projectSlug = 'PluribusForever';
      }
    }

    const entries: ZipEntryInput[] = [];
    let totalBytes = 0;

    try {
      walkWorkspaceFiles((relPosix, absPath, size) => {
        if (entries.length >= MAX_IMPORT_FILES) {
          throw new Error(`Workspace exceeds maximum file limit (${MAX_IMPORT_FILES}).`);
        }
        if (totalBytes + size > MAX_TOTAL_BYTES) {
          throw new Error('Workspace exceeds archive size limit.');
        }
        const raw = fs.readFileSync(absPath);
        entries.push({
          path: relPosix,
          content: new Uint8Array(raw.buffer, raw.byteOffset, raw.byteLength),
        });
        totalBytes += raw.byteLength;
      });
    } catch (err) {
      res.status(413).json({
        error: err instanceof Error ? err.message : 'Unable to package workspace archive.',
      });
      return;
    }

    if (entries.length === 0) {
      res.status(404).json({ error: 'No synced repository found in workspace.' });
      return;
    }

    const archive = buildZipArchive(entries);
    res.setHeader('Content-Type', 'application/zip');
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="${projectSlug}-cleaned.zip"`
    );
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.send(Buffer.from(archive.buffer, archive.byteOffset, archive.byteLength));
  });

  // Chunked sync protocol (keeps every HTTP request well under Cloud Run's 32 MB request limit)
  app.post(
    '/api/workspace-import/start',
    requireDevWorkspaceOrigin,
    express.json({ limit: '1mb' }),
    (_req: Request, res: Response) => {
      try {
        resetImportRoot();
        res.json({ ok: true });
      } catch {
        res.status(500).json({ error: 'Could not initialize workspace import folder.' });
      }
    }
  );

  app.post(
    '/api/workspace-import/batch',
    requireDevWorkspaceOrigin,
    express.json({ limit: '16mb' }),
    (req: Request, res: Response) => {
      try {
        const body = req.body as { files?: unknown };
        if (!body || !Array.isArray(body.files) || body.files.length === 0) {
          res.status(400).json({ error: 'Expected a non-empty files batch.' });
          return;
        }

        let batchWritten = 0;
        for (const item of body.files) {
          if (!item || typeof item !== 'object') continue;
          const rec = item as Record<string, unknown>;
          if (typeof rec.path !== 'string') continue;

          const append = rec.append === true;
          const isBinary = rec.isBinary === true;
          let payload: string | Uint8Array | null = null;
          let chunkBytes = 0;

          if (isBinary) {
            if (typeof rec.base64 === 'string') {
              const buf = Buffer.from(rec.base64, 'base64');
              payload = new Uint8Array(buf);
              chunkBytes = buf.length;
            }
          } else if (typeof rec.content === 'string') {
            payload = rec.content;
            chunkBytes = Buffer.byteLength(rec.content, 'utf8');
          }

          if (payload === null) continue;

          if (activeSyncBytes + chunkBytes > MAX_TOTAL_BYTES) {
            res.status(413).json({
              error: `Upload exceeds workspace cap (${Math.round(
                MAX_TOTAL_BYTES / (1024 * 1024)
              )} MB).`,
            });
            return;
          }

          const pathKey = rec.path.toLowerCase();
          const isNewFile = !activeSyncPaths.has(pathKey);
          if (isNewFile && activeSyncFiles >= MAX_IMPORT_FILES) {
            res.status(413).json({
              error: `Upload exceeds maximum file limit (${MAX_IMPORT_FILES}).`,
            });
            return;
          }

          if (writeConfinedFile(rec.path, payload, append)) {
            activeSyncBytes += chunkBytes;
            if (isNewFile) {
              activeSyncPaths.add(pathKey);
              activeSyncFiles += 1;
              if (isBinary) activeSyncBinaries += 1;
            }
            batchWritten += 1;
          }
        }

        res.json({
          ok: true,
          batchWritten,
          totalFiles: activeSyncFiles,
          totalBytes: activeSyncBytes,
        });
      } catch {
        res.status(400).json({ error: 'Failed to write file batch to workspace.' });
      }
    }
  );

  app.post(
    '/api/workspace-import/finish',
    requireDevWorkspaceOrigin,
    express.json({ limit: '1mb' }),
    (req: Request, res: Response) => {
      try {
        const body = req.body as { projectName?: unknown };
        const projectName =
          typeof body?.projectName === 'string' && body.projectName.trim()
            ? body.projectName.trim().slice(0, 120)
            : 'Pluribus';

        const meta = {
          projectName,
          fileCount: activeSyncFiles,
          binaryCount: activeSyncBinaries,
          totalBytes: activeSyncBytes,
          updatedAt: new Date().toISOString(),
        };
        writeConfinedFile(META_FILENAME, JSON.stringify(meta, null, 2));
        res.json({ ok: true, directory: 'imported-repo', ...meta });
      } catch {
        res.status(500).json({ error: 'Failed to finalize workspace import.' });
      }
    }
  );

  // Single-request ZIP endpoint for small archives (< 16 MB)
  app.post(
    '/api/workspace-import/zip',
    requireDevWorkspaceOrigin,
    express.raw({
      type: ['application/zip', 'application/octet-stream', 'application/x-zip-compressed'],
      limit: '25mb',
    }),
    async (req: Request, res: Response) => {
      try {
        if (!Buffer.isBuffer(req.body) || req.body.length < 22) {
          res.status(400).json({ error: 'Expected a valid .zip binary payload.' });
          return;
        }

        const result = await readZipProject(new Uint8Array(req.body));
        if (result.files.length === 0) {
          res.status(400).json({ error: 'Archive contained no extractable files.' });
          return;
        }
        if (result.files.length > MAX_IMPORT_FILES) {
          res.status(400).json({
            error: `Archive exceeds maximum file limit (${MAX_IMPORT_FILES}).`,
          });
          return;
        }

        const totalBytes = result.files.reduce((sum, f) => sum + f.byteSize, 0);
        if (totalBytes > MAX_TOTAL_BYTES) {
          res.status(413).json({
            error: `Uncompressed archive exceeds ${Math.round(
              MAX_TOTAL_BYTES / (1024 * 1024)
            )} MB limit.`,
          });
          return;
        }

        resetImportRoot();

        for (const file of result.files) {
          if (file.isBinary) {
            const blob = result.binaryBlobs[file.path];
            if (blob && writeConfinedFile(file.path, blob)) {
              activeSyncFiles += 1;
              activeSyncBinaries += 1;
              activeSyncBytes += blob.length;
            }
          } else if (writeConfinedFile(file.path, file.originalContent)) {
            activeSyncFiles += 1;
            activeSyncBytes += Buffer.byteLength(file.originalContent, 'utf8');
          }
        }

        const headerName = req.get('x-project-name');
        const projectName =
          result.rootFolderName ||
          (typeof headerName === 'string' && headerName.trim()
            ? headerName.trim().slice(0, 120)
            : 'Pluribus');

        const meta = {
          projectName,
          fileCount: activeSyncFiles,
          binaryCount: activeSyncBinaries,
          totalBytes: activeSyncBytes,
          updatedAt: new Date().toISOString(),
        };
        writeConfinedFile(META_FILENAME, JSON.stringify(meta, null, 2));

        res.json({ ok: true, directory: 'imported-repo', ...meta });
      } catch (err) {
        res.status(400).json({
          error:
            err instanceof Error
              ? err.message
              : 'Failed to unpack uploaded archive.',
        });
      }
    }
  );

  // Legacy single-request JSON endpoint (kept for small auto-syncs)
  app.post(
    '/api/workspace-import/files',
    requireDevWorkspaceOrigin,
    express.json({ limit: '25mb' }),
    (req: Request, res: Response) => {
      try {
        const body = req.body as {
          projectName?: unknown;
          files?: unknown;
        };
        if (!body || !Array.isArray(body.files) || body.files.length === 0) {
          res.status(400).json({ error: 'Expected a non-empty files array.' });
          return;
        }
        if (body.files.length > MAX_IMPORT_FILES) {
          res.status(413).json({
            error: `Upload exceeds maximum file limit (${MAX_IMPORT_FILES}).`,
          });
          return;
        }

        let totalBytes = 0;
        const validated: { path: string; data: string | Uint8Array; isBinary: boolean }[] = [];

        for (const item of body.files) {
          if (!item || typeof item !== 'object') continue;
          const rec = item as Record<string, unknown>;
          if (typeof rec.path !== 'string') continue;

          if (rec.isBinary === true) {
            if (typeof rec.base64 === 'string' && rec.base64.length > 0) {
              const buf = Buffer.from(rec.base64, 'base64');
              totalBytes += buf.length;
              validated.push({ path: rec.path, data: new Uint8Array(buf), isBinary: true });
            }
          } else if (typeof rec.content === 'string') {
            totalBytes += Buffer.byteLength(rec.content, 'utf8');
            validated.push({ path: rec.path, data: rec.content, isBinary: false });
          }
        }

        if (totalBytes > MAX_TOTAL_BYTES) {
          res.status(413).json({ error: 'Payload exceeds workspace size cap.' });
          return;
        }
        if (validated.length === 0) {
          res.status(400).json({ error: 'No valid file entries to save.' });
          return;
        }

        resetImportRoot();

        for (const entry of validated) {
          if (writeConfinedFile(entry.path, entry.data)) {
            activeSyncFiles += 1;
            if (entry.isBinary) activeSyncBinaries += 1;
            activeSyncBytes +=
              typeof entry.data === 'string'
                ? Buffer.byteLength(entry.data, 'utf8')
                : entry.data.length;
          }
        }

        const projectName =
          typeof body.projectName === 'string' && body.projectName.trim()
            ? body.projectName.trim().slice(0, 120)
            : 'Pluribus';

        const meta = {
          projectName,
          fileCount: activeSyncFiles,
          binaryCount: activeSyncBinaries,
          totalBytes: activeSyncBytes,
          updatedAt: new Date().toISOString(),
        };
        writeConfinedFile(META_FILENAME, JSON.stringify(meta, null, 2));

        res.json({ ok: true, directory: 'imported-repo', ...meta });
      } catch {
        res.status(400).json({ error: 'Failed to save repository files.' });
      }
    }
  );

  // Live Pluribus Addon HUD Default Positions API (reads/writes real Pluribus*/*.lua files)
  app.get('/api/hud-defaults', (_req: Request, res: Response) => {
    try {
      const widgets = readAllLuaHudDefaults(WORKSPACE_ROOT);
      res.json({
        ok: true,
        source: 'live-lua',
        devWriteEnabled: !IS_PROD,
        widgets,
      });
    } catch {
      res.status(500).json({ error: 'Failed to read HUD defaults from Lua files.' });
    }
  });

  app.post(
    '/api/hud-defaults',
    requireDevWorkspaceOrigin,
    express.json({ limit: '256kb' }),
    (req: Request, res: Response) => {
      try {
        const body = req.body as { updates?: unknown };
        const validation = validateHudUpdatesPayload(body?.updates);
        if (!validation.valid) {
          res.status(400).json({ error: validation.error || 'Invalid HUD updates payload.' });
          return;
        }
        const result = applyLuaHudDefaults(WORKSPACE_ROOT, validation.updates);
        res.json({
          ok: true,
          updatedFiles: result.updatedFiles,
          widgets: result.widgets,
        });
      } catch (err) {
        const message = err instanceof Error ? err.message : 'Failed to write HUD defaults.';
        res.status(400).json({ error: message });
      }
    }
  );

  if (!IS_PROD) {
    const vite = await createViteServer({
      server: { middlewareMode: true },
      appType: 'spa',
    });
    app.use(vite.middlewares);
  } else {
    const distDir = path.resolve(WORKSPACE_ROOT, 'dist');
    app.use(express.static(distDir));
    app.get('*', (_req: Request, res: Response) => {
      res.sendFile(path.join(distDir, 'index.html'));
    });
  }

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Pluribus server listening on http://0.0.0.0:${PORT}`);
  });
}

void startServer();
