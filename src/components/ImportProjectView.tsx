import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  CheckCircle2,
  CloudUpload,
  Download,
  FileCode2,
  FolderOpen,
  GitBranch,
  Lock,
  RotateCcw,
  ShieldCheck,
  Trash2,
  Upload,
  Wrench,
} from 'lucide-react';
import { auditAndModernizeLua } from '../utils/luaMigrator';
import { syncRepoToWorkspaceChunked } from '../utils/workspaceClientSync';
import {
  ImportedProjectFile,
  normalizeUploadedFiles,
  ParsedTocMeta,
  readZipProject,
} from '../utils/zipReader';

type FileFilter = 'all' | 'workflows' | 'lua' | 'protected';

interface UploadProgressState {
  stage: string;
  percent: number;
  detail: string;
  currentPath: string;
}

interface WorkspaceStatus {
  checked: boolean;
  exists: boolean;
  source: 'root' | 'imported-repo';
  fileCount: number;
  totalBytes: number;
  projectName: string;
  workflows: string[];
  addonDirs: string[];
  hasPkgMeta: boolean;
  hasCurseForgeProjects: boolean;
  hasNavMesh: boolean;
}

interface ImportProjectViewProps {
  projectName: string | null;
  importedFiles: ImportedProjectFile[];
  binaryBlobs: Record<string, Uint8Array>;
  preserveRepoStructure: boolean;
  onTogglePreserveRepoStructure: () => void;
  onImportProject: (
    projectName: string,
    files: ImportedProjectFile[],
    binaryBlobs: Record<string, Uint8Array>,
    tocMeta?: ParsedTocMeta
  ) => void;
  onToggleInclude: (fileId: string) => void;
  onUpdateContent: (fileId: string, content: string) => void;
  onModernizeAll: () => void;
  onReworkWorkflowsAndPrune: () => void;
  onInstallStandardWorkflows: () => void;
  onApplySingleWorkflowRework: (fileId: string) => void;
  onRevertFile: (fileId: string) => void;
  onRemoveFile: (fileId: string) => void;
  onClearProject: () => void;
  onOpenExport: () => void;
}

function formatByteSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function ImportProjectView({
  projectName,
  importedFiles,
  binaryBlobs,
  preserveRepoStructure,
  onTogglePreserveRepoStructure,
  onImportProject,
  onToggleInclude,
  onUpdateContent,
  onModernizeAll,
  onReworkWorkflowsAndPrune,
  onInstallStandardWorkflows,
  onApplySingleWorkflowRework,
  onRevertFile,
  onRemoveFile,
  onClearProject,
  onOpenExport,
}: ImportProjectViewProps) {
  const [selectedId, setSelectedId] = useState<string>('');
  const [filter, setFilter] = useState<FileFilter>('all');
  const [dragging, setDragging] = useState(false);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState<UploadProgressState | null>(null);
  const [errorMessage, setErrorMessage] = useState('');
  const [statusMessage, setStatusMessage] = useState('');
  const [workspaceStatus, setWorkspaceStatus] = useState<WorkspaceStatus>({
    checked: false,
    exists: false,
    source: 'root',
    fileCount: 0,
    totalBytes: 0,
    projectName: '',
    workflows: [],
    addonDirs: [],
    hasPkgMeta: false,
    hasCurseForgeProjects: false,
    hasNavMesh: false,
  });

  const zipInputRef = useRef<HTMLInputElement | null>(null);
  const folderInputRef = useRef<HTMLInputElement | null>(null);
  const filesInputRef = useRef<HTMLInputElement | null>(null);

  const refreshWorkspaceStatus = async () => {
    try {
      const res = await fetch('/api/workspace-import/status');
      if (!res.ok) return;
      const data = (await res.json()) as {
        exists?: boolean;
        source?: 'root' | 'imported-repo';
        fileCount?: number;
        totalBytes?: number;
        projectName?: string;
        workflows?: string[];
        addonDirs?: string[];
        hasPkgMeta?: boolean;
        hasCurseForgeProjects?: boolean;
        hasNavMesh?: boolean;
      };
      setWorkspaceStatus({
        checked: true,
        exists: Boolean(data.exists),
        source: data.source === 'imported-repo' ? 'imported-repo' : 'root',
        fileCount: typeof data.fileCount === 'number' ? data.fileCount : 0,
        totalBytes: typeof data.totalBytes === 'number' ? data.totalBytes : 0,
        projectName: typeof data.projectName === 'string' ? data.projectName : '',
        workflows: Array.isArray(data.workflows) ? data.workflows : [],
        addonDirs: Array.isArray(data.addonDirs) ? data.addonDirs : [],
        hasPkgMeta: Boolean(data.hasPkgMeta),
        hasCurseForgeProjects: Boolean(data.hasCurseForgeProjects),
        hasNavMesh: Boolean(data.hasNavMesh),
      });
    } catch {
      setWorkspaceStatus((prev) => ({ ...prev, checked: true }));
    }
  };

  useEffect(() => {
    void refreshWorkspaceStatus();
  }, []);

  const counts = useMemo(() => {
    let luaIssues = 0;
    let autoFixableLua = 0;
    let workflowDelete = 0;
    let workflowRework = 0;
    let protectedCount = 0;
    let workflowScriptCount = 0;
    let luaTocCount = 0;

    for (const f of importedFiles) {
      if (f.kind === 'lua') {
        luaIssues += f.issueCount;
        if (f.issueCount > 0) {
          const diags = auditAndModernizeLua(f.content).diagnostics;
          autoFixableLua += diags.filter((d) => d.autoFixable).length;
        }
      }
      if (f.kind === 'lua' || f.kind === 'toc' || f.kind === 'xml') {
        luaTocCount += 1;
      }
      if (f.kind === 'workflow' || f.kind === 'script') {
        workflowScriptCount += 1;
      }
      if (f.workflowAction === 'delete') workflowDelete += 1;
      if (f.workflowAction === 'rework') workflowRework += 1;
      if (f.protectedAsset) protectedCount += 1;
    }

    return {
      luaIssues,
      autoFixableLua,
      workflowDelete,
      workflowRework,
      workflowPending: workflowDelete + workflowRework,
      protectedCount,
      workflowScriptCount,
      luaTocCount,
    };
  }, [importedFiles]);

  const filteredFiles = useMemo(() => {
    if (filter === 'workflows') {
      return importedFiles.filter(
        (f) => f.kind === 'workflow' || f.kind === 'script'
      );
    }
    if (filter === 'lua') {
      return importedFiles.filter(
        (f) => f.kind === 'lua' || f.kind === 'toc' || f.kind === 'xml'
      );
    }
    if (filter === 'protected') {
      return importedFiles.filter((f) => f.protectedAsset || f.isBinary);
    }
    return importedFiles;
  }, [importedFiles, filter]);

  const selectedFile = useMemo(
    () =>
      filteredFiles.find((f) => f.id === selectedId) ||
      filteredFiles[0] ||
      importedFiles[0] ||
      null,
    [filteredFiles, importedFiles, selectedId]
  );

  const selectedDiagnostics = useMemo(() => {
    if (!selectedFile || selectedFile.kind !== 'lua' || selectedFile.isBinary) {
      return [];
    }
    return auditAndModernizeLua(selectedFile.content).diagnostics;
  }, [selectedFile]);

  const countIssues = (lua: string) =>
    auditAndModernizeLua(lua).diagnostics.length;

  const runChunkedSync = async (
    label: string,
    files: ImportedProjectFile[],
    blobs: Record<string, Uint8Array>,
    basePercent: number
  ) => {
    setProgress({
      stage: 'Syncing repository to workspace...',
      percent: basePercent,
      detail: `0 / ${files.length} files`,
      currentPath: '',
    });

    const syncRes = await syncRepoToWorkspaceChunked(
      label,
      files,
      blobs,
      (p) => {
        const fraction =
          p.totalBytes > 0
            ? p.syncedBytes / p.totalBytes
            : p.syncedFiles / Math.max(1, p.totalFiles);
        const pct = Math.min(
          99,
          Math.round(basePercent + fraction * (100 - basePercent))
        );
        setProgress({
          stage: 'Syncing repository to workspace...',
          percent: pct,
          detail: `${p.syncedFiles} / ${p.totalFiles} files (${formatByteSize(
            p.syncedBytes
          )} / ${formatByteSize(p.totalBytes)})`,
          currentPath: p.currentPath,
        });
      }
    );

    if (syncRes.ok) {
      setProgress({
        stage: 'Upload & workspace sync complete',
        percent: 100,
        detail: `${syncRes.fileCount ?? files.length} files saved to workspace`,
        currentPath: '',
      });
      await refreshWorkspaceStatus();
    }
    return syncRes;
  };

  const processZipFile = async (file: File) => {
    setBusy(true);
    setErrorMessage('');
    setStatusMessage('');
    setProgress({
      stage: `Reading "${file.name}"...`,
      percent: 8,
      detail: formatByteSize(file.size),
      currentPath: file.name,
    });

    try {
      const buffer = await file.arrayBuffer();
      setProgress({
        stage: 'Unpacking & auditing archive...',
        percent: 15,
        detail: formatByteSize(buffer.byteLength),
        currentPath: '',
      });

      const result = await readZipProject(
        buffer,
        countIssues,
        (processed, total, currentPath) => {
          const pct = Math.min(
            52,
            15 + Math.round((processed / Math.max(1, total)) * 37)
          );
          setProgress({
            stage: 'Unpacking & auditing archive...',
            percent: pct,
            detail: `${processed} / ${total} entries`,
            currentPath,
          });
        }
      );

      if (result.files.length === 0) {
        setErrorMessage(
          'No repository files were found inside this archive.'
        );
        return;
      }

      const label = result.rootFolderName || file.name.replace(/\.zip$/i, '');
      onImportProject(label, result.files, result.binaryBlobs, result.tocMeta);
      setSelectedId(result.files[0].id);
      setFilter('all');

      const syncRes = await runChunkedSync(
        label,
        result.files,
        result.binaryBlobs,
        55
      );

      if (!syncRes.ok) {
        setErrorMessage(
          `Loaded ${result.files.length} files in your browser, but workspace sync failed: ${syncRes.error}`
        );
      }

      const issuesFound = result.files.reduce((sum, f) => sum + f.issueCount, 0);
      const parts: string[] = [
        `Imported ${result.files.length} files from "${file.name}"`,
      ];
      if (syncRes.ok) parts.push('saved to workspace');
      if (result.hasPkgMeta) parts.push('.pkgmeta preserved');
      if (result.navMeshCount > 0) {
        parts.push(
          `${result.navMeshCount} nav mesh asset${
            result.navMeshCount === 1 ? '' : 's'
          } protected`
        );
      }
      if (result.workflowDeleteCount > 0) {
        parts.push(
          `${result.workflowDeleteCount} auto-fix/paid-token file${
            result.workflowDeleteCount === 1 ? '' : 's'
          } flagged for deletion`
        );
      }
      if (result.workflowReworkCount > 0) {
        parts.push(
          `${result.workflowReworkCount} workflow${
            result.workflowReworkCount === 1 ? '' : 's'
          } ready to rework`
        );
      }
      if (issuesFound > 0) {
        parts.push(
          `${issuesFound} Lua finding${issuesFound === 1 ? '' : 's'}`
        );
      }
      setStatusMessage(`${parts.join(' · ')}.`);
    } catch (err) {
      setErrorMessage(
        err instanceof Error
          ? err.message
          : 'Unable to unpack the selected .zip archive.'
      );
    } finally {
      setBusy(false);
      window.setTimeout(() => setProgress(null), 1200);
    }
  };

  const processMultipleFiles = async (fileList: FileList | File[]) => {
    const arr = Array.from(fileList);
    if (arr.length === 0) return;

    if (arr.length === 1 && arr[0].name.toLowerCase().endsWith('.zip')) {
      await processZipFile(arr[0]);
      return;
    }

    setBusy(true);
    setErrorMessage('');
    setStatusMessage('');
    setProgress({
      stage: 'Reading selected project files...',
      percent: 10,
      detail: `0 / ${arr.length} files`,
      currentPath: '',
    });

    try {
      const rawEntries: { path: string; bytes: Uint8Array }[] = [];
      for (let i = 0; i < arr.length; i++) {
        const file = arr[i];
        const relPath =
          (file as File & { webkitRelativePath?: string }).webkitRelativePath ||
          file.name;
        const bytes = new Uint8Array(await file.arrayBuffer());
        rawEntries.push({ path: relPath, bytes });
        if (i % 15 === 0 || i === arr.length - 1) {
          setProgress({
            stage: 'Reading selected project files...',
            percent: 10 + Math.round(((i + 1) / arr.length) * 40),
            detail: `${i + 1} / ${arr.length} files`,
            currentPath: relPath,
          });
        }
      }

      const result = await normalizeUploadedFiles(rawEntries, countIssues);
      if (result.files.length === 0) {
        setErrorMessage('No repository files were detected in the selection.');
        return;
      }
      const label = result.rootFolderName || 'Uploaded Git Project';
      onImportProject(label, result.files, result.binaryBlobs, result.tocMeta);
      setSelectedId(result.files[0].id);
      setFilter('all');

      const syncRes = await runChunkedSync(
        label,
        result.files,
        result.binaryBlobs,
        52
      );
      if (!syncRes.ok) {
        setErrorMessage(
          `Loaded ${result.files.length} files in your browser, but workspace sync failed: ${syncRes.error}`
        );
      }

      setStatusMessage(
        `Imported ${result.files.length} files${
          syncRes.ok ? ' · saved to workspace' : ''
        } with CurseForge repository structure preservation enabled.`
      );
    } catch {
      setErrorMessage('Could not read one or more selected files.');
    } finally {
      setBusy(false);
      window.setTimeout(() => setProgress(null), 1200);
    }
  };

  const handleManualSyncClick = async () => {
    if (importedFiles.length === 0 || busy) return;
    setBusy(true);
    setErrorMessage('');
    setStatusMessage('');
    try {
      const label = projectName || 'Pluribus';
      const syncRes = await runChunkedSync(label, importedFiles, binaryBlobs, 5);
      if (syncRes.ok) {
        setStatusMessage(
          `Synced ${syncRes.fileCount ?? importedFiles.length} files from "${label}" to workspace.`
        );
      } else {
        setErrorMessage(`Workspace sync failed: ${syncRes.error}`);
      }
    } finally {
      setBusy(false);
      window.setTimeout(() => setProgress(null), 1200);
    }
  };

  const handleLoadCleanedWorkspace = async () => {
    if (busy || !workspaceStatus.exists) return;
    setBusy(true);
    setErrorMessage('');
    setStatusMessage('');
    setProgress({
      stage: 'Loading cleaned workspace repository...',
      percent: 20,
      detail: `${workspaceStatus.fileCount} files`,
      currentPath: '',
    });

    try {
      const res = await fetch('/api/workspace-import/download-zip');
      if (!res.ok) {
        throw new Error(`Unable to read workspace archive (${res.status}).`);
      }
      const buffer = await res.arrayBuffer();
      const result = await readZipProject(
        buffer,
        countIssues,
        (processed, total, currentPath) => {
          const pct = Math.min(
            98,
            30 + Math.round((processed / Math.max(1, total)) * 68)
          );
          setProgress({
            stage: 'Loading cleaned workspace into Studio...',
            percent: pct,
            detail: `${processed} / ${total} files`,
            currentPath,
          });
        }
      );

      if (result.files.length === 0) {
        setErrorMessage('No repository files were found in the synced workspace.');
        return;
      }

      const label = workspaceStatus.projectName || 'PluribusForever';
      onImportProject(label, result.files, result.binaryBlobs, result.tocMeta);
      setSelectedId(result.files[0].id);
      setFilter('all');
      setStatusMessage(
        `Loaded ${result.files.length} cleaned files from "${label}" into Studio inspector.`
      );
    } catch (err) {
      setErrorMessage(
        err instanceof Error
          ? err.message
          : 'Failed to load synced workspace files.'
      );
    } finally {
      setBusy(false);
      window.setTimeout(() => setProgress(null), 900);
    }
  };

  const handleDrop = async (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setDragging(false);
    if (e.dataTransfer.files && e.dataTransfer.files.length > 0) {
      await processMultipleFiles(e.dataTransfer.files);
    }
  };

  const handleReworkWorkflowsClick = () => {
    const deleted = counts.workflowDelete;
    const reworked = counts.workflowRework;
    onReworkWorkflowsAndPrune();
    setStatusMessage(
      `Pruned ${deleted} auto-fix/paid-token file${deleted === 1 ? '' : 's'} and reworked ${reworked} workflow${reworked === 1 ? '' : 's'} (triage, periodic audit, and test-gated CurseForge deploy).`
    );
  };

  const handleInstallStandardClick = () => {
    onInstallStandardWorkflows();
    setStatusMessage(
      'Installed Pluribus standard workflows: issue-triage.yml, scheduled-audit.yml (read-only), and test-and-deploy.yml (CurseForge packager gated on tests).'
    );
  };

  const handleModernizeLuaClick = () => {
    onModernizeAll();
    setStatusMessage(
      'Applied automated WoW API compatibility, paid-token removal, safety, and optimization fixes across imported Lua files.'
    );
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-col md:flex-row md:items-center justify-between gap-4 pb-4 border-b border-white/[0.08]">
        <div>
          <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
            Import Git Repository
          </h1>
          <p className="mt-1 text-sm text-[#94A3B8]">
            Upload your Pluribus Git repository (.zip or folder). Automatically strips auto-fix workflows and paid-token functions, reworks CI for issue triage, periodic scans, and test-gated CurseForge deploys, and protects your nav mesh and <code className="font-mono text-[#CBD5E1]">.pkgmeta</code> layout.
          </p>
        </div>

        {importedFiles.length > 0 && (
          <div className="flex flex-wrap items-center gap-2 shrink-0">
            <button
              type="button"
              disabled={busy}
              onClick={() => void handleManualSyncClick()}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] hover:border-[#D9A441]/60 text-[#E2E8F0] text-xs font-medium transition-colors whitespace-nowrap shrink-0 disabled:opacity-50"
            >
              {workspaceStatus.exists ? (
                <CheckCircle2
                  className="w-3.5 h-3.5 text-[#22C55E]"
                  aria-hidden="true"
                />
              ) : (
                <CloudUpload
                  className="w-3.5 h-3.5 text-[#D9A441]"
                  aria-hidden="true"
                />
              )}
              <span>
                {workspaceStatus.exists
                  ? `Workspace Synced (${workspaceStatus.fileCount})`
                  : 'Sync to Workspace'}
              </span>
            </button>

            <button
              type="button"
              onClick={onOpenExport}
              className="px-3.5 py-2 rounded-lg bg-[#111827] border border-white/[0.12] hover:border-white/[0.24] text-[#E2E8F0] text-xs font-medium transition-colors whitespace-nowrap shrink-0"
            >
              Inspect in Build &amp; Export
            </button>
          </div>
        )}
      </div>

      {/* Synced & Reworked On-Disk Workspace Banner */}
      {workspaceStatus.exists && (
        <div
          data-testid="synced-workspace-card"
          className="rounded-xl border border-[#22C55E]/30 bg-[#111827] p-5 space-y-4"
        >
          <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4">
            <div className="space-y-1">
              <div className="flex items-center gap-2">
                <CheckCircle2
                  className="w-4 h-4 text-[#22C55E] shrink-0"
                  aria-hidden="true"
                />
                <h2 className="text-sm font-semibold text-[#F8FAFC]">
                  {workspaceStatus.projectName || 'PluribusForever'} ·{' '}
                  {workspaceStatus.source === 'root'
                    ? 'Active at Repository Root & Ready to Deploy'
                    : 'Reworked & Verified in Workspace'}
                </h2>
              </div>
              <p className="text-xs text-[#94A3B8]">
                {workspaceStatus.source === 'root'
                  ? 'All 11 Pluribus addons, free-tier GitHub Actions workflows, tests, local NavMesh tooling, and CurseForge configs live directly at the repository root.'
                  : 'Auto-fix solver and paid-token code removed, workflows reworked for triage, periodic audits, and test-gated CurseForge deploys, and Lua bugs/optimizations verified.'}
              </p>
            </div>

            <div className="flex flex-wrap items-center gap-2 shrink-0">
              <a
                href="/api/workspace-import/download-zip"
                download={`${workspaceStatus.projectName || 'PluribusForever'}-cleaned.zip`}
                className="inline-flex items-center gap-2 px-4 py-2 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors whitespace-nowrap"
              >
                <Download className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Download Cleaned Repo (.zip)</span>
              </a>

              <button
                type="button"
                disabled={busy}
                onClick={() => void handleLoadCleanedWorkspace()}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] hover:border-white/[0.24] text-[#E2E8F0] text-xs font-medium transition-colors whitespace-nowrap disabled:opacity-50"
              >
                <FolderOpen className="w-3.5 h-3.5 text-[#D9A441]" aria-hidden="true" />
                <span>Inspect Cleaned Files</span>
              </button>
            </div>
          </div>

          <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 pt-3 border-t border-white/[0.08] text-xs">
            <div>
              <div className="text-[#94A3B8]">Files Ready</div>
              <div className="mt-0.5 font-mono tabular-nums font-medium text-[#F4F6FB]">
                {workspaceStatus.fileCount} files ({formatByteSize(workspaceStatus.totalBytes)})
              </div>
            </div>
            <div>
              <div className="text-[#94A3B8]">Addon Modules</div>
              <div className="mt-0.5 font-mono tabular-nums font-medium text-[#22C55E]">
                {workspaceStatus.addonDirs.length} Pluribus addons
              </div>
            </div>
            <div>
              <div className="text-[#94A3B8]">GitHub Workflows</div>
              <div className="mt-0.5 font-mono tabular-nums font-medium text-[#F4F6FB]">
                {workspaceStatus.workflows.length} active (free-tier)
              </div>
            </div>
            <div>
              <div className="text-[#94A3B8]">CurseForge &amp; NavMesh</div>
              <div className="mt-0.5 font-medium text-[#22C55E]">
                {[
                  workspaceStatus.hasPkgMeta ? '.pkgmeta' : null,
                  workspaceStatus.hasCurseForgeProjects ? 'curseforge-projects.json' : null,
                  workspaceStatus.hasNavMesh ? 'ExtractedNavMesh.lua' : null,
                ]
                  .filter(Boolean)
                  .join(' · ') || 'Preserved'}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Hidden native file pickers */}
      <input
        ref={zipInputRef}
        type="file"
        accept=".zip,application/zip,application/x-zip-compressed"
        aria-label="Upload zip archive"
        className="sr-only"
        onChange={(e) => {
          const file = e.target.files?.[0];
          if (file) void processZipFile(file);
          e.target.value = '';
        }}
      />
      <input
        ref={folderInputRef}
        type="file"
        multiple
        webkitdirectory=""
        aria-label="Select local project folder"
        className="sr-only"
        onChange={(e) => {
          if (e.target.files) void processMultipleFiles(e.target.files);
          e.target.value = '';
        }}
      />
      <input
        ref={filesInputRef}
        type="file"
        multiple
        aria-label="Select addon source files"
        className="sr-only"
        onChange={(e) => {
          if (e.target.files) void processMultipleFiles(e.target.files);
          e.target.value = '';
        }}
      />

      {/* Dropzone + Live Progress Bar */}
      <div
        onDragOver={(e) => {
          e.preventDefault();
          setDragging(true);
        }}
        onDragLeave={() => setDragging(false)}
        onDrop={(e) => void handleDrop(e)}
        className={`rounded-xl border border-dashed p-7 text-center transition-colors ${
          dragging
            ? 'border-[#D9A441] bg-[#D9A441]/[0.06]'
            : 'border-white/[0.16] bg-[#111827]'
        }`}
      >
        <div className="max-w-xl mx-auto space-y-4">
          <div className="space-y-1.5">
            <h2 className="text-base font-semibold text-[#F4F6FB]">
              {busy
                ? progress?.stage || 'Uploading and unpacking archive...'
                : 'Drop your Git repository .zip archive here'}
            </h2>
            <p className="text-xs leading-relaxed text-[#94A3B8]">
              No extra button needed — selecting or dropping your <code className="font-mono text-[#CBD5E1]">.zip</code> immediately unpacks, audits, and syncs it to your workspace in chunked batches (supports large nav mesh repos).
            </p>
          </div>

          <div className="flex flex-wrap items-center justify-center gap-3 pt-1">
            <button
              type="button"
              onClick={() => zipInputRef.current?.click()}
              disabled={busy}
              className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors whitespace-nowrap disabled:opacity-50"
            >
              <Upload className="w-3.5 h-3.5" aria-hidden="true" />
              <span>Upload .zip Archive</span>
            </button>

            <button
              type="button"
              onClick={() => folderInputRef.current?.click()}
              disabled={busy}
              className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#0E1420] border border-white/[0.12] hover:border-white/[0.24] text-[#E2E8F0] text-xs font-medium transition-colors whitespace-nowrap disabled:opacity-50"
            >
              <FolderOpen className="w-3.5 h-3.5" aria-hidden="true" />
              <span>Select Project Folder</span>
            </button>

            <button
              type="button"
              onClick={() => filesInputRef.current?.click()}
              disabled={busy}
              className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#0E1420] border border-white/[0.12] hover:border-white/[0.24] text-[#CBD5E1] text-xs font-medium transition-colors whitespace-nowrap disabled:opacity-50"
            >
              <FileCode2 className="w-3.5 h-3.5" aria-hidden="true" />
              <span>Select Individual Files</span>
            </button>
          </div>

          {progress && (
            <div
              className="pt-2 text-left space-y-2"
              data-testid="upload-progress-panel"
            >
              <div className="flex items-center justify-between text-xs gap-3">
                <span className="text-[#E2E8F0] font-medium truncate">
                  {progress.stage}
                </span>
                <span className="font-mono tabular-nums text-[#D9A441] shrink-0">
                  {progress.percent}%
                </span>
              </div>
              <div
                role="progressbar"
                aria-label="Repository upload progress"
                aria-valuemin={0}
                aria-valuemax={100}
                aria-valuenow={progress.percent}
                className="h-2 w-full rounded-full bg-[#0B0F17] border border-white/[0.08] overflow-hidden"
              >
                <div
                  className="h-full bg-[#D9A441] transition-all duration-150"
                  style={{ width: `${progress.percent}%` }}
                />
              </div>
              <div className="flex items-center justify-between text-[11px] text-[#94A3B8] gap-3">
                <span className="font-mono truncate">
                  {progress.currentPath ||
                    (progress.percent >= 100 ? 'Ready for review' : 'Preparing...')}
                </span>
                <span className="font-mono tabular-nums shrink-0">
                  {progress.detail}
                </span>
              </div>
            </div>
          )}
        </div>
      </div>

      {errorMessage && (
        <div
          role="alert"
          className="px-4 py-3 rounded-lg bg-[#EF4444]/10 border border-[#EF4444]/40 text-xs text-[#FCA5A5]"
        >
          {errorMessage}
        </div>
      )}

      {statusMessage && (
        <div
          role="status"
          className="px-4 py-3 rounded-lg bg-[#22C55E]/10 border border-[#22C55E]/30 text-xs text-[#86EFAC]"
        >
          {statusMessage}
        </div>
      )}

      {/* Imported Repository Workspace */}
      {importedFiles.length > 0 && (
        <div className="space-y-4">
          {/* 4-column summary strip */}
          <div className="grid grid-cols-2 lg:grid-cols-4 rounded-xl border border-white/[0.08] bg-[#111827] divide-y lg:divide-y-0 divide-x divide-white/[0.08]">
            <div className="px-5 py-3.5">
              <div className="text-xs text-[#94A3B8]">Repository</div>
              <div className="mt-1 text-sm font-semibold text-[#F8FAFC] truncate">
                {projectName || 'Pluribus Repo'}
              </div>
              <div className="mt-0.5 text-[11px] text-[#64748B] font-mono tabular-nums">
                {importedFiles.length} files loaded
              </div>
            </div>

            <div className="px-5 py-3.5">
              <div className="text-xs text-[#94A3B8]">Nav Mesh &amp; CurseForge</div>
              <div className="mt-1 text-base font-semibold text-[#22C55E] font-mono tabular-nums">
                {counts.protectedCount} protected
              </div>
              <div className="mt-0.5 text-[11px] text-[#64748B]">
                Paths &amp; binaries locked
              </div>
            </div>

            <div className="px-5 py-3.5">
              <div className="text-xs text-[#94A3B8]">Workflows &amp; Scripts</div>
              <div
                className={`mt-1 text-base font-semibold font-mono tabular-nums ${
                  counts.workflowPending > 0 ? 'text-[#FDE68A]' : 'text-[#22C55E]'
                }`}
              >
                {counts.workflowDelete} delete · {counts.workflowRework} rework
              </div>
              <div className="mt-0.5 text-[11px] text-[#64748B]">
                Auto-fix stripped on rework
              </div>
            </div>

            <div className="px-5 py-3.5 flex items-center justify-between gap-2">
              <div>
                <div className="text-xs text-[#94A3B8]">Lua Audit Findings</div>
                <div
                  className={`mt-1 text-base font-semibold font-mono tabular-nums ${
                    counts.luaIssues > 0 ? 'text-[#FDE68A]' : 'text-[#22C55E]'
                  }`}
                >
                  {counts.luaIssues}
                </div>
                <div className="mt-0.5 text-[11px] text-[#64748B]">
                  {counts.autoFixableLua} auto-fixable
                </div>
              </div>
              <button
                type="button"
                onClick={onClearProject}
                className="text-xs text-[#94A3B8] hover:text-[#FCA5A5] underline whitespace-nowrap"
              >
                Clear All
              </button>
            </div>
          </div>

          {/* Workflow Rework, Lua Optimization & CurseForge Structure Bar */}
          <div className="rounded-xl border border-white/[0.08] bg-[#111827] p-4 flex flex-col xl:flex-row xl:items-center justify-between gap-4">
            <div className="flex flex-wrap items-center gap-2.5">
              {counts.workflowPending > 0 && (
                <button
                  type="button"
                  onClick={handleReworkWorkflowsClick}
                  className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors whitespace-nowrap"
                >
                  <GitBranch className="w-3.5 h-3.5" aria-hidden="true" />
                  <span>
                    Rework Workflows &amp; Delete Auto-Fix ({counts.workflowPending})
                  </span>
                </button>
              )}

              <button
                type="button"
                onClick={handleInstallStandardClick}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] hover:border-white/[0.24] text-[#E2E8F0] text-xs font-medium transition-colors whitespace-nowrap"
              >
                <ShieldCheck className="w-3.5 h-3.5 text-[#D9A441]" aria-hidden="true" />
                <span>Install Standard 3 Workflows</span>
              </button>

              {counts.autoFixableLua > 0 && (
                <button
                  type="button"
                  onClick={handleModernizeLuaClick}
                  className={`inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-semibold transition-colors whitespace-nowrap ${
                    counts.workflowPending === 0
                      ? 'bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17]'
                      : 'bg-[#0E1420] border border-[#D9A441]/50 hover:border-[#D9A441] text-[#FDE68A]'
                  }`}
                >
                  <Wrench className="w-3.5 h-3.5" aria-hidden="true" />
                  <span>
                    Modernize &amp; Optimize Lua ({counts.autoFixableLua})
                  </span>
                </button>
              )}
            </div>

            <div className="flex items-center justify-between xl:justify-end gap-3 pt-3 xl:pt-0 border-t xl:border-t-0 border-white/[0.08]">
              <div className="text-xs">
                <div className="font-medium text-[#E2E8F0]">
                  CurseForge-Safe Repo Structure
                </div>
                <div className="text-[11px] text-[#94A3B8]">
                  Keeps exact root paths, .pkgmeta &amp; nav mesh files
                </div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={preserveRepoStructure}
                aria-label="Preserve CurseForge repository structure"
                onClick={onTogglePreserveRepoStructure}
                className={`relative inline-flex h-5 w-9 items-center rounded-full transition-colors shrink-0 ${
                  preserveRepoStructure ? 'bg-[#D9A441]' : 'bg-[#263145]'
                }`}
              >
                <span
                  className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform ${
                    preserveRepoStructure ? 'translate-x-4.5' : 'translate-x-1'
                  }`}
                />
              </button>
            </div>
          </div>

          {/* Filter Tabs */}
          <div
            role="tablist"
            aria-label="Filter imported repository files"
            className="flex flex-wrap items-center gap-2"
          >
            {(
              [
                { id: 'all', label: `All Files (${importedFiles.length})` },
                {
                  id: 'workflows',
                  label: `Workflows & Scripts (${counts.workflowScriptCount})`,
                },
                { id: 'lua', label: `Lua & TOC (${counts.luaTocCount})` },
                {
                  id: 'protected',
                  label: `Nav Mesh & Config (${counts.protectedCount})`,
                },
              ] as { id: FileFilter; label: string }[]
            ).map((tab) => {
              const active = filter === tab.id;
              return (
                <button
                  key={tab.id}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => setFilter(tab.id)}
                  className={`px-3 py-1.5 rounded-lg text-xs font-medium transition-colors whitespace-nowrap ${
                    active
                      ? 'bg-[#1E293B] text-[#F8FAFC] border border-white/[0.16]'
                      : 'bg-[#111827] text-[#94A3B8] border border-white/[0.06] hover:text-[#E2E8F0]'
                  }`}
                >
                  {tab.label}
                </button>
              );
            })}
          </div>

          {/* File Tree + Live Editor */}
          <div className="grid grid-cols-1 lg:grid-cols-12 rounded-xl border border-white/[0.08] bg-[#111827] overflow-hidden">
            <div className="lg:col-span-4 border-b lg:border-b-0 lg:border-r border-white/[0.08] bg-[#0E1420] max-h-[520px] overflow-y-auto divide-y divide-white/[0.05]">
              {filteredFiles.length === 0 ? (
                <div className="p-6 text-xs text-[#64748B] text-center">
                  No files match this filter.
                </div>
              ) : (
                filteredFiles.map((file) => {
                  const active = selectedFile?.id === file.id;
                  const statusText =
                    file.workflowAction === 'delete'
                      ? 'Auto-Fix · Delete'
                      : file.workflowAction === 'rework'
                      ? 'Workflow · Rework'
                      : file.protectedAsset
                      ? 'Protected'
                      : file.issueCount > 0
                      ? `${file.issueCount} finding${file.issueCount === 1 ? '' : 's'}`
                      : file.modernized
                      ? 'Updated'
                      : 'Clean';

                  const statusClass =
                    file.workflowAction === 'delete'
                      ? 'text-[#FCA5A5]'
                      : file.workflowAction === 'rework' || file.issueCount > 0
                      ? 'text-[#FDE68A]'
                      : file.protectedAsset || file.modernized
                      ? 'text-[#22C55E]'
                      : 'text-[#64748B]';

                  return (
                    <div
                      key={file.id}
                      className={`flex items-center justify-between gap-2 px-4 py-3 text-xs transition-colors ${
                        active ? 'bg-white/[0.08]' : 'hover:bg-white/[0.03]'
                      }`}
                    >
                      <button
                        type="button"
                        onClick={() => setSelectedId(file.id)}
                        className="min-w-0 flex-1 text-left space-y-0.5 focus-visible:outline-none focus-visible:underline"
                      >
                        <div className="font-mono text-[#F4F6FB] truncate">
                          {file.path}
                        </div>
                        <div className="text-[11px] text-[#94A3B8] flex items-center gap-1.5">
                          <span>{file.kind.toUpperCase()}</span>
                          <span aria-hidden="true">·</span>
                          <span className={statusClass}>{statusText}</span>
                        </div>
                      </button>

                      <div className="flex items-center gap-2 shrink-0">
                        <button
                          type="button"
                          role="switch"
                          aria-checked={file.includeInBuild}
                          aria-label={`Include ${file.path} in export`}
                          onClick={() => onToggleInclude(file.id)}
                          className={`relative inline-flex h-5 w-9 items-center rounded-full transition-colors ${
                            file.includeInBuild ? 'bg-[#D9A441]' : 'bg-[#263145]'
                          }`}
                        >
                          <span
                            className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform ${
                              file.includeInBuild
                                ? 'translate-x-4.5'
                                : 'translate-x-1'
                            }`}
                          />
                        </button>

                        <button
                          type="button"
                          onClick={() => onRemoveFile(file.id)}
                          aria-label={`Remove ${file.path}`}
                          className="p-1 text-[#64748B] hover:text-[#FCA5A5] rounded"
                        >
                          <Trash2 className="w-3.5 h-3.5" />
                        </button>
                      </div>
                    </div>
                  );
                })
              )}
            </div>

            <div className="lg:col-span-8 flex flex-col min-w-0">
              {selectedFile ? (
                <>
                  <div className="px-4 py-3 border-b border-white/[0.08] flex flex-wrap items-center justify-between gap-2">
                    <div className="min-w-0">
                      <div className="font-mono text-xs text-[#F4F6FB] truncate">
                        {preserveRepoStructure
                          ? selectedFile.path
                          : `Custom/${selectedFile.path}`}
                      </div>
                      <div className="text-[11px] text-[#94A3B8]">
                        {formatByteSize(selectedFile.byteSize)} ·{' '}
                        {selectedFile.includeInBuild
                          ? preserveRepoStructure
                            ? 'Preserved at exact repo path in export'
                            : 'Bundled under Custom/ in Pluribus.toc'
                          : 'Excluded from export'}
                      </div>
                    </div>

                    <div className="flex items-center gap-2">
                      {selectedFile.workflowAction === 'rework' && (
                        <button
                          type="button"
                          onClick={() =>
                            onApplySingleWorkflowRework(selectedFile.id)
                          }
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-xs font-semibold text-[#0B0F17] whitespace-nowrap"
                        >
                          <span>Apply Reworked Workflow</span>
                        </button>
                      )}

                      {selectedFile.modernized && !selectedFile.isBinary && (
                        <button
                          type="button"
                          onClick={() => onRevertFile(selectedFile.id)}
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#0E1420] border border-white/[0.1] text-xs font-medium text-[#CBD5E1] hover:text-white whitespace-nowrap"
                        >
                          <RotateCcw className="w-3.5 h-3.5" aria-hidden="true" />
                          <span>Revert Original</span>
                        </button>
                      )}
                    </div>
                  </div>

                  {selectedFile.workflowReason && (
                    <div
                      className={`px-4 py-2.5 border-b border-white/[0.08] text-xs ${
                        selectedFile.workflowAction === 'delete'
                          ? 'bg-[#EF4444]/10 text-[#FCA5A5]'
                          : selectedFile.workflowAction === 'rework'
                          ? 'bg-[#D9A441]/10 text-[#FDE68A]'
                          : 'bg-[#171E2E] text-[#CBD5E1]'
                      }`}
                    >
                      {selectedFile.workflowReason}
                    </div>
                  )}

                  {selectedDiagnostics.length > 0 && (
                    <div className="px-4 py-3 bg-[#171E2E] border-b border-white/[0.08] space-y-1.5">
                      <div className="text-xs font-medium text-[#FDE68A]">
                        {selectedDiagnostics.length} Lua audit finding
                        {selectedDiagnostics.length === 1 ? '' : 's'} in{' '}
                        {selectedFile.path}
                      </div>
                      <div className="space-y-1">
                        {selectedDiagnostics.slice(0, 5).map((d, idx) => (
                          <div
                            key={`${d.line}-${idx}`}
                            className="text-[11px] font-mono text-[#CBD5E1]"
                          >
                            Line {d.line} · {d.category}: {d.api} → {d.replacement}
                          </div>
                        ))}
                      </div>
                    </div>
                  )}

                  {selectedFile.isBinary ? (
                    <div className="flex-1 p-8 bg-[#0B0F17] flex flex-col items-center justify-center text-center space-y-3 min-h-[320px]">
                      <Lock
                        className="w-6 h-6 text-[#22C55E]"
                        aria-hidden="true"
                      />
                      <div className="space-y-1 max-w-md">
                        <div className="text-sm font-semibold text-[#F4F6FB]">
                          Binary Asset Preserved Bit-for-Bit
                        </div>
                        <p className="text-xs text-[#94A3B8] leading-relaxed">
                          <code className="font-mono text-[#CBD5E1]">
                            {selectedFile.path}
                          </code>{' '}
                          ({formatByteSize(selectedFile.byteSize)}) is held in memory untouched so your local nav mesh binaries and WoW textures export without modification.
                        </p>
                      </div>
                    </div>
                  ) : (
                    <textarea
                      aria-label={`Edit ${selectedFile.path}`}
                      value={selectedFile.content}
                      onChange={(e) =>
                        onUpdateContent(selectedFile.id, e.target.value)
                      }
                      spellCheck={false}
                      rows={18}
                      className="flex-1 w-full p-4 bg-[#0B0F17] font-mono text-xs leading-relaxed text-[#CBD5E1] focus:outline-none resize-none"
                    />
                  )}
                </>
              ) : null}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
