import React, { useMemo, useState } from 'react';
import {
  Check,
  Copy,
  Download,
  FileCode2,
  FolderDown,
  Lock,
  Trash2,
} from 'lucide-react';
import { SuiteProfile, SuiteState } from '../types/suite';
import { generateAddonBundle } from '../utils/addonGenerator';
import { buildZipArchive } from '../utils/zipBuilder';

interface ExportViewProps {
  state: SuiteState;
  binaryBlobs: Record<string, Uint8Array>;
  onUpdateMeta: (
    patch: Partial<Pick<SuiteState, 'suiteName' | 'author' | 'version'>>
  ) => void;
  onTogglePreserveRepoStructure: () => void;
  onSaveProfile: (name: string, role: string) => void;
  onSwitchProfile: (profileId: string) => void;
  onDeleteProfile: (profileId: string) => void;
  onExportProfileString: () => string;
  onImportProfileString: (
    raw: string
  ) => { ok: true; name: string } | { ok: false; error: string };
}

export function ExportView({
  state,
  binaryBlobs,
  onUpdateMeta,
  onTogglePreserveRepoStructure,
  onSaveProfile,
  onSwitchProfile,
  onDeleteProfile,
  onExportProfileString,
  onImportProfileString,
}: ExportViewProps) {
  const files = useMemo(
    () => generateAddonBundle(state, binaryBlobs),
    [state, binaryBlobs]
  );
  const [selectedPath, setSelectedPath] = useState<string>(files[0]?.path || '');
  const [copiedFile, setCopiedFile] = useState(false);
  const [downloadNotice, setDownloadNotice] = useState('');

  // Profile state
  const [profileName, setProfileName] = useState('');
  const [profileRole, setProfileRole] = useState('Raid DPS');
  const [profileError, setProfileError] = useState('');
  const [copiedString, setCopiedString] = useState(false);
  const [importInput, setImportInput] = useState('');
  const [importFeedback, setImportFeedback] = useState<{
    type: 'error' | 'success';
    text: string;
  } | null>(null);

  const hasImported = state.importedFiles.some((f) => f.includeInBuild);
  const isPreservingRepo = state.preserveRepoStructure && hasImported;

  const activeFile = useMemo(
    () => files.find((f) => f.path === selectedPath) || files[0],
    [files, selectedPath]
  );

  const totalBytes = useMemo(
    () => files.reduce((sum, f) => sum + f.bytes, 0),
    [files]
  );

  const folderName = state.suiteName.replace(/[^A-Za-z0-9_-]/g, '') || 'Pluribus';

  const handleCopyCurrentFile = async () => {
    if (!activeFile || activeFile.language === 'binary') return;
    try {
      await navigator.clipboard.writeText(activeFile.content);
      setCopiedFile(true);
      window.setTimeout(() => setCopiedFile(false), 1800);
    } catch {
      setCopiedFile(false);
    }
  };

  const handleDownloadZip = () => {
    const zipBytes = buildZipArchive(
      files.map((f) => ({
        path: `${folderName}/${f.path}`,
        content: f.binaryData ?? f.content,
      }))
    );
    const arrayBuffer = zipBytes.buffer.slice(
      zipBytes.byteOffset,
      zipBytes.byteOffset + zipBytes.byteLength
    ) as ArrayBuffer;
    const blob = new Blob([arrayBuffer], { type: 'application/zip' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = `${folderName}-v${state.version}.zip`;
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);

    setDownloadNotice(
      isPreservingRepo
        ? `Packaged ${files.length} repository files (${(zipBytes.length / 1024).toFixed(
            1
          )} KB) with exact CurseForge .pkgmeta, reworked workflows, and nav mesh paths preserved.`
        : `Packaged ${files.length} files (${(zipBytes.length / 1024).toFixed(
            1
          )} KB). Extract ${folderName}/ into World of Warcraft/_retail_/Interface/AddOns/.`
    );
  };

  const handleSaveProfileSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!profileName.trim()) {
      setProfileError('Enter a profile name before saving.');
      return;
    }
    onSaveProfile(profileName.trim(), profileRole);
    setProfileName('');
    setProfileError('');
  };

  const handleCopyProfileString = async () => {
    const encoded = onExportProfileString();
    try {
      await navigator.clipboard.writeText(encoded);
      setCopiedString(true);
      window.setTimeout(() => setCopiedString(false), 1800);
    } catch {
      setCopiedString(false);
    }
  };

  const handleImportSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const res = onImportProfileString(importInput);
    if (!res.ok) {
      setImportFeedback({ type: 'error', text: res.error });
    } else {
      setImportFeedback({
        type: 'success',
        text: `Imported and activated profile "${res.name}".`,
      });
      setImportInput('');
    }
  };

  return (
    <div className="space-y-8">
      {/* Header + Primary Download Action */}
      <div className="flex flex-col md:flex-row md:items-center justify-between gap-4 pb-4 border-b border-white/[0.08]">
        <div>
          <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
            Build &amp; Export AddOn Suite
          </h1>
          <p className="mt-1 text-sm text-[#94A3B8]">
            Inspect packaged repository files, reworked GitHub workflows, TOC headers, and Lua source, then download a ready-to-deploy .zip archive.
          </p>
        </div>

        <button
          type="button"
          onClick={handleDownloadZip}
          className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-sm font-semibold transition-colors whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
        >
          <FolderDown className="w-4 h-4" aria-hidden="true" />
          <span>
            {isPreservingRepo ? 'Download Repo (.zip)' : 'Download AddOn (.zip)'}
          </span>
        </button>
      </div>

      {downloadNotice && (
        <div
          role="status"
          className="px-4 py-3 rounded-lg bg-[#22C55E]/10 border border-[#22C55E]/30 text-xs text-[#86EFAC] flex items-center justify-between gap-3"
        >
          <span>{downloadNotice}</span>
          <button
            type="button"
            onClick={() => setDownloadNotice('')}
            className="text-[#86EFAC] underline shrink-0"
          >
            Dismiss
          </button>
        </div>
      )}

      {/* CurseForge Repo Preservation Banner when an imported repo is loaded */}
      {hasImported && (
        <div className="rounded-xl border border-white/[0.08] bg-[#111827] px-5 py-4 flex flex-col sm:flex-row sm:items-center justify-between gap-4">
          <div className="space-y-0.5">
            <div className="text-sm font-semibold text-[#F4F6FB]">
              {isPreservingRepo
                ? 'CurseForge-Safe Repository Preservation Active'
                : 'Standalone Pluribus Suite Merge Mode'}
            </div>
            <p className="text-xs text-[#94A3B8]">
              {isPreservingRepo
                ? 'Exporting exact original folder paths, .pkgmeta, nav mesh binaries, and reworked .github/workflows/ so your CurseForge autodeploy and local nav mesh pipeline stay unbroken.'
                : 'Packaging Pluribus generated modules as root and placing imported source files inside Custom/.'}
            </p>
          </div>
          <div className="flex items-center gap-3 shrink-0">
            <span className="text-xs text-[#CBD5E1]">Preserve Repo Paths</span>
            <button
              type="button"
              role="switch"
              aria-checked={state.preserveRepoStructure}
              aria-label="Toggle CurseForge-safe repository preservation"
              onClick={onTogglePreserveRepoStructure}
              className={`relative inline-flex h-5 w-9 items-center rounded-full transition-colors ${
                state.preserveRepoStructure ? 'bg-[#D9A441]' : 'bg-[#263145]'
              }`}
            >
              <span
                className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform ${
                  state.preserveRepoStructure ? 'translate-x-4.5' : 'translate-x-1'
                }`}
              />
            </button>
          </div>
        </div>
      )}

      {/* Package Metadata Bar */}
      <section
        aria-label="AddOn package metadata"
        className="grid grid-cols-1 sm:grid-cols-3 gap-4 rounded-xl border border-white/[0.08] bg-[#111827] p-5"
      >
        <div className="space-y-1.5">
          <label htmlFor="meta-suite-name" className="block text-xs text-[#94A3B8]">
            AddOn Folder &amp; Title
          </label>
          <input
            id="meta-suite-name"
            type="text"
            value={state.suiteName}
            onChange={(e) => onUpdateMeta({ suiteName: e.target.value })}
            className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
          />
        </div>
        <div className="space-y-1.5">
          <label htmlFor="meta-author" className="block text-xs text-[#94A3B8]">
            Author
          </label>
          <input
            id="meta-author"
            type="text"
            value={state.author}
            onChange={(e) => onUpdateMeta({ author: e.target.value })}
            className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
          />
        </div>
        <div className="space-y-1.5">
          <label htmlFor="meta-version" className="block text-xs text-[#94A3B8]">
            Release Version
          </label>
          <input
            id="meta-version"
            type="text"
            value={state.version}
            onChange={(e) => onUpdateMeta({ version: e.target.value })}
            className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm font-mono text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
          />
        </div>
      </section>

      {/* Live Multi-File Code Viewer */}
      <section
        aria-label="Generated AddOn files"
        className="grid grid-cols-1 lg:grid-cols-12 rounded-xl border border-white/[0.08] bg-[#111827] overflow-hidden"
      >
        {/* File Manifest Sidebar */}
        <div className="lg:col-span-4 border-b lg:border-b-0 lg:border-r border-white/[0.08] bg-[#0E1420]">
          <div className="px-4 py-3 border-b border-white/[0.08] flex items-center justify-between text-xs">
            <span className="font-medium text-[#E2E8F0]">
              {folderName}/ ({files.length} files)
            </span>
            <span className="font-mono tabular-nums text-[#94A3B8]">
              {(totalBytes / 1024).toFixed(1)} KB
            </span>
          </div>
          <div className="divide-y divide-white/[0.04] max-h-[420px] overflow-y-auto">
            {files.map((file) => {
              const active = activeFile?.path === file.path;
              return (
                <button
                  key={file.path}
                  type="button"
                  onClick={() => setSelectedPath(file.path)}
                  aria-current={active ? 'true' : undefined}
                  className={`w-full flex items-center justify-between gap-2 px-4 py-2.5 text-left text-xs transition-colors ${
                    active
                      ? 'bg-white/[0.08] text-[#F8FAFC]'
                      : 'text-[#94A3B8] hover:text-[#E2E8F0] hover:bg-white/[0.03]'
                  }`}
                >
                  <span className="flex items-center gap-2 min-w-0">
                    {file.language === 'binary' ? (
                      <Lock
                        className="w-3.5 h-3.5 shrink-0 text-[#22C55E]"
                        aria-hidden="true"
                      />
                    ) : (
                      <FileCode2
                        className={`w-3.5 h-3.5 shrink-0 ${
                          active ? 'text-[#D9A441]' : 'text-[#64748B]'
                        }`}
                        aria-hidden="true"
                      />
                    )}
                    <span className="font-mono truncate">{file.path}</span>
                  </span>
                  <span className="font-mono tabular-nums text-[11px] text-[#64748B] shrink-0">
                    {file.bytes} B
                  </span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Code Pane */}
        <div className="lg:col-span-8 flex flex-col min-w-0">
          <div className="px-4 py-3 border-b border-white/[0.08] flex items-center justify-between gap-3">
            <span className="font-mono text-xs text-[#E2E8F0] truncate">
              {folderName}/{activeFile?.path}
            </span>
            {activeFile?.language !== 'binary' && (
              <button
                type="button"
                onClick={handleCopyCurrentFile}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#0E1420] border border-white/[0.1] text-xs font-medium text-[#CBD5E1] hover:text-white whitespace-nowrap shrink-0"
              >
                {copiedFile ? (
                  <>
                    <Check
                      className="w-3.5 h-3.5 text-[#22C55E]"
                      aria-hidden="true"
                    />
                    <span>Copied</span>
                  </>
                ) : (
                  <>
                    <Copy className="w-3.5 h-3.5" aria-hidden="true" />
                    <span>Copy File</span>
                  </>
                )}
              </button>
            )}
          </div>
          <pre
            data-testid="generated-code-preview"
            className="flex-1 p-4 bg-[#0B0F17] font-mono text-xs leading-relaxed text-[#CBD5E1] overflow-auto max-h-[420px]"
          >
            <code>{activeFile?.content}</code>
          </pre>
        </div>
      </section>

      {/* Profile Management & Share Strings */}
      <section
        aria-label="Profiles and sharing"
        className="grid grid-cols-1 lg:grid-cols-2 gap-6"
      >
        {/* Saved Profiles */}
        <div className="rounded-xl border border-white/[0.08] bg-[#111827] p-5 space-y-5">
          <div className="flex items-center justify-between">
            <h2 className="text-base font-semibold text-[#F4F6FB]">
              Saved Profiles
            </h2>
            <span className="text-xs text-[#94A3B8] tabular-nums">
              {state.profiles.length} stored locally
            </span>
          </div>

          <form onSubmit={handleSaveProfileSubmit} noValidate className="space-y-3">
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
              <div className="sm:col-span-2">
                <label htmlFor="new-profile-name" className="sr-only">
                  New profile name
                </label>
                <input
                  id="new-profile-name"
                  type="text"
                  value={profileName}
                  onChange={(e) => {
                    setProfileName(e.target.value);
                    if (profileError) setProfileError('');
                  }}
                  placeholder="Profile name (e.g. Heroic Raid — Mage)"
                  className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs text-[#F4F6FB] placeholder:text-[#64748B] focus:outline-none focus:border-[#D9A441]"
                />
              </div>
              <div>
                <label htmlFor="new-profile-role" className="sr-only">
                  Profile role
                </label>
                <select
                  id="new-profile-role"
                  value={profileRole}
                  onChange={(e) => setProfileRole(e.target.value)}
                  className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                >
                  <option value="Raid DPS">Raid DPS</option>
                  <option value="Mythic+ Tank">Mythic+ Tank</option>
                  <option value="Arena Healer">Arena Healer</option>
                  <option value="Classic Leveling">Classic Leveling</option>
                </select>
              </div>
            </div>

            {profileError && (
              <p role="alert" className="text-xs text-[#FCA5A5]">
                {profileError}
              </p>
            )}

            <button
              type="submit"
              className="px-3.5 py-2 rounded-lg bg-[#1E293B] hover:bg-[#2A384F] text-xs font-semibold text-[#F4F6FB] transition-colors"
            >
              Save Snapshot as Profile
            </button>
          </form>

          <div className="divide-y divide-white/[0.06] border-t border-white/[0.08]">
            {state.profiles.map((prof: SuiteProfile) => {
              const isActive = prof.id === state.activeProfileId;
              return (
                <div
                  key={prof.id}
                  className="py-3 flex items-center justify-between gap-3"
                >
                  <div className="min-w-0">
                    <div className="text-sm font-medium text-[#F4F6FB] truncate">
                      {prof.name}
                    </div>
                    <div className="text-xs text-[#94A3B8]">
                      {prof.role} · Updated {prof.updatedAt}
                    </div>
                  </div>
                  <div className="flex items-center gap-2 shrink-0">
                    {isActive ? (
                      <span className="text-xs font-medium text-[#D9A441] px-2">
                        Active
                      </span>
                    ) : (
                      <button
                        type="button"
                        onClick={() => onSwitchProfile(prof.id)}
                        className="px-3 py-1.5 rounded-md bg-[#0E1420] border border-white/[0.1] text-xs font-medium text-[#CBD5E1] hover:text-white"
                      >
                        Load
                      </button>
                    )}
                    {state.profiles.length > 1 && (
                      <button
                        type="button"
                        onClick={() => onDeleteProfile(prof.id)}
                        aria-label={`Delete profile '${prof.name}'`}
                        className="p-1.5 text-[#94A3B8] hover:text-[#FCA5A5] rounded"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        {/* Share / Import Profile String */}
        <div className="rounded-xl border border-white/[0.08] bg-[#111827] p-5 space-y-5">
          <div className="flex items-center justify-between gap-3">
            <div>
              <h2 className="text-base font-semibold text-[#F4F6FB]">
                Share &amp; Import String
              </h2>
              <p className="text-xs text-[#94A3B8] mt-0.5">
                Exchange compact !PL1! profile strings with guildmates.
              </p>
            </div>
            <button
              type="button"
              onClick={handleCopyProfileString}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs font-medium text-[#E2E8F0] hover:border-[#D9A441]/50 whitespace-nowrap shrink-0"
            >
              {copiedString ? (
                <>
                  <Check
                    className="w-3.5 h-3.5 text-[#22C55E]"
                    aria-hidden="true"
                  />
                  <span>Copied String</span>
                </>
              ) : (
                <>
                  <Download className="w-3.5 h-3.5" aria-hidden="true" />
                  <span>Copy Profile String</span>
                </>
              )}
            </button>
          </div>

          <form onSubmit={handleImportSubmit} noValidate className="space-y-3">
            <label
              htmlFor="import-profile-string"
              className="block text-xs text-[#CBD5E1]"
            >
              Paste !PL1! Profile String
            </label>
            <textarea
              id="import-profile-string"
              rows={4}
              value={importInput}
              onChange={(e) => {
                setImportInput(e.target.value);
                if (importFeedback) setImportFeedback(null);
              }}
              placeholder="!PL1!eyJpZCI6InByb2ZpbGUtbWFpbiIsIm5hbWUiOi..."
              className="w-full p-3 rounded-lg bg-[#0B0F17] border border-white/[0.1] font-mono text-xs text-[#E2E8F0] placeholder:text-[#64748B] focus:outline-none focus:border-[#D9A441]"
            />

            {importFeedback && (
              <p
                role={importFeedback.type === 'error' ? 'alert' : 'status'}
                className={`text-xs ${
                  importFeedback.type === 'error'
                    ? 'text-[#FCA5A5]'
                    : 'text-[#86EFAC]'
                }`}
              >
                {importFeedback.text}
              </p>
            )}

            <button
              type="submit"
              className="px-4 py-2 rounded-lg bg-[#1E293B] hover:bg-[#2A384F] text-xs font-semibold text-[#F4F6FB] transition-colors"
            >
              Import Profile
            </button>
          </form>
        </div>
      </section>
    </div>
  );
}
