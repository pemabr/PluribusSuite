import { useCallback, useEffect, useState } from 'react';
import {
  createInitialState,
  INITIAL_HUD_FRAMES,
  ROLE_PRESETS,
} from '../data/suiteDefaults';
import {
  AuraTrigger,
  ClientFlavorId,
  HudFrameId,
  HudFrameLayout,
  SuiteProfile,
  SuiteState,
} from '../types/suite';
import { auditAndModernizeLua } from '../utils/luaMigrator';
import { decodeProfileString, encodeProfileString } from '../utils/profileCodec';
import {
  assessWorkflowOrScript,
  STANDARD_PLURIBUS_WORKFLOWS,
} from '../utils/workflowReworker';
import { syncRepoToWorkspaceChunked } from '../utils/workspaceClientSync';
import { ImportedProjectFile, ParsedTocMeta } from '../utils/zipReader';

const STORAGE_KEY = 'pluribus_suite_state_v1';

function normalizeStoredImportedFiles(raw: unknown): ImportedProjectFile[] {
  if (!Array.isArray(raw)) return [];
  return raw
    .filter((item): item is Partial<ImportedProjectFile> =>
      Boolean(item && typeof item === 'object' && typeof (item as ImportedProjectFile).path === 'string')
    )
    .map((item, idx) => {
      const content = typeof item.content === 'string' ? item.content : '';
      const originalContent =
        typeof item.originalContent === 'string' ? item.originalContent : content;
      return {
        id: typeof item.id === 'string' ? item.id : `imp-restored-${idx}`,
        path: item.path as string,
        originalContent,
        content,
        kind: item.kind || 'text',
        isBinary: Boolean(item.isBinary),
        byteSize: typeof item.byteSize === 'number' ? item.byteSize : content.length,
        includeInBuild:
          typeof item.includeInBuild === 'boolean' ? item.includeInBuild : true,
        modernized: Boolean(item.modernized),
        issueCount: typeof item.issueCount === 'number' ? item.issueCount : 0,
        protectedAsset: Boolean(item.protectedAsset),
        workflowAction: item.workflowAction,
        workflowCategory: item.workflowCategory,
        workflowReason: item.workflowReason,
      };
    });
}

function loadStoredState(): SuiteState {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return createInitialState();
    const parsed = JSON.parse(raw) as Partial<SuiteState>;
    const fallback = createInitialState();
    if (!parsed || !Array.isArray(parsed.modules) || !Array.isArray(parsed.hudFrames)) {
      return fallback;
    }
    return {
      ...fallback,
      ...parsed,
      modules: fallback.modules.map((defMod) => {
        const saved = parsed.modules?.find((m) => m.id === defMod.id);
        return saved
          ? {
              ...defMod,
              enabled: Boolean(saved.enabled),
              settings: { ...defMod.settings, ...(saved.settings || {}) },
            }
          : defMod;
      }),
      hudFrames: fallback.hudFrames.map((defFrame) => {
        const saved = parsed.hudFrames?.find((f) => f.id === defFrame.id);
        return saved ? { ...defFrame, ...saved } : defFrame;
      }),
      auras: Array.isArray(parsed.auras) ? parsed.auras : fallback.auras,
      clients: fallback.clients.map((defClient) => {
        const saved = parsed.clients?.find((c) => c.id === defClient.id);
        return saved ? { ...defClient, enabled: Boolean(saved.enabled) } : defClient;
      }),
      shims: fallback.shims.map((defShim) => {
        const saved = parsed.shims?.find((s) => s.id === defShim.id);
        return saved ? { ...defShim, enabled: Boolean(saved.enabled) } : defShim;
      }),
      profiles:
        Array.isArray(parsed.profiles) && parsed.profiles.length > 0
          ? parsed.profiles
          : fallback.profiles,
      importedProjectName:
        typeof parsed.importedProjectName === 'string'
          ? parsed.importedProjectName
          : null,
      importedFiles: normalizeStoredImportedFiles(parsed.importedFiles),
      preserveRepoStructure:
        typeof parsed.preserveRepoStructure === 'boolean'
          ? parsed.preserveRepoStructure
          : fallback.preserveRepoStructure,
    };
  } catch {
    return createInitialState();
  }
}

export function useSuiteStore() {
  const [state, setState] = useState<SuiteState>(() => loadStoredState());
  // Binary assets (nav meshes, textures) live in memory so localStorage stays lean and corruption-free
  const [binaryBlobs, setBinaryBlobs] = useState<Record<string, Uint8Array>>({});

  useEffect(() => {
    try {
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch {
      // Ignore storage quota issues silently
    }
  }, [state]);

  // If the user already uploaded files into browser localStorage before workspace sync existed,
  // automatically persist them into /imported-repo once when the dev workspace is empty.
  useEffect(() => {
    if (state.importedFiles.length === 0) return;
    let cancelled = false;
    void (async () => {
      try {
        const res = await fetch('/api/workspace-import/status');
        if (!res.ok || cancelled) return;
        const status = (await res.json()) as {
          exists?: boolean;
          devSyncEnabled?: boolean;
        };
        if (status.exists || !status.devSyncEnabled || cancelled) return;

        await syncRepoToWorkspaceChunked(
          state.importedProjectName || 'Pluribus',
          state.importedFiles.filter((f) => !f.isBinary),
          {}
        );
      } catch {
        // Silently ignore if running static preview without backend
      }
    })();
    return () => {
      cancelled = true;
    };
    // Run once on initial mount with restored localStorage state
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const toggleModule = useCallback((moduleId: string) => {
    setState((prev) => ({
      ...prev,
      modules: prev.modules.map((m) =>
        m.id === moduleId ? { ...m, enabled: !m.enabled } : m
      ),
    }));
  }, []);

  const updateModuleSetting = useCallback(
    (moduleId: string, key: string, value: boolean | number | string) => {
      setState((prev) => ({
        ...prev,
        modules: prev.modules.map((m) =>
          m.id === moduleId
            ? { ...m, settings: { ...m.settings, [key]: value } }
            : m
        ),
      }));
    },
    []
  );

  const applyRolePreset = useCallback((presetId: string) => {
    const preset = ROLE_PRESETS.find((p) => p.id === presetId);
    if (!preset) return;

    setState((prev) => ({
      ...prev,
      modules: prev.modules.map((m) => ({
        ...m,
        enabled:
          preset.enabledModules[m.id] !== undefined
            ? preset.enabledModules[m.id]
            : m.enabled,
      })),
      hudFrames: prev.hudFrames.map((frame) => {
        const override = preset.frameOverrides[frame.id];
        return override ? { ...frame, ...override } : frame;
      }),
    }));
  }, []);

  const updateHudFrame = useCallback(
    (frameId: HudFrameId, patch: Partial<HudFrameLayout>) => {
      setState((prev) => ({
        ...prev,
        hudFrames: prev.hudFrames.map((f) =>
          f.id === frameId ? { ...f, ...patch } : f
        ),
      }));
    },
    []
  );

  const resetHudLayout = useCallback(() => {
    setState((prev) => ({
      ...prev,
      hudFrames: INITIAL_HUD_FRAMES.map((f) => ({ ...f })),
    }));
  }, []);

  const addAura = useCallback((aura: Omit<AuraTrigger, 'id'>) => {
    const id = `aura-${Date.now().toString(36)}`;
    setState((prev) => ({
      ...prev,
      auras: [{ ...aura, id }, ...prev.auras],
    }));
  }, []);

  const toggleAura = useCallback((auraId: string) => {
    setState((prev) => ({
      ...prev,
      auras: prev.auras.map((a) =>
        a.id === auraId ? { ...a, enabled: !a.enabled } : a
      ),
    }));
  }, []);

  const deleteAura = useCallback((auraId: string) => {
    setState((prev) => ({
      ...prev,
      auras: prev.auras.filter((a) => a.id !== auraId),
    }));
  }, []);

  const toggleClientTarget = useCallback((clientId: ClientFlavorId) => {
    setState((prev) => {
      const enabledCount = prev.clients.filter((c) => c.enabled).length;
      const target = prev.clients.find((c) => c.id === clientId);
      if (target?.enabled && enabledCount <= 1) return prev;
      return {
        ...prev,
        clients: prev.clients.map((c) =>
          c.id === clientId ? { ...c, enabled: !c.enabled } : c
        ),
      };
    });
  }, []);

  const toggleShim = useCallback((shimId: string) => {
    setState((prev) => ({
      ...prev,
      shims: prev.shims.map((s) =>
        s.id === shimId ? { ...s, enabled: !s.enabled } : s
      ),
    }));
  }, []);

  const updateSuiteMeta = useCallback(
    (patch: Partial<Pick<SuiteState, 'suiteName' | 'author' | 'version'>>) => {
      setState((prev) => ({ ...prev, ...patch }));
    },
    []
  );

  const togglePreserveRepoStructure = useCallback(() => {
    setState((prev) => ({
      ...prev,
      preserveRepoStructure: !prev.preserveRepoStructure,
    }));
  }, []);

  const importProjectFiles = useCallback(
    (
      projectName: string,
      files: ImportedProjectFile[],
      blobs: Record<string, Uint8Array> = {},
      tocMeta?: ParsedTocMeta
    ) => {
      setBinaryBlobs(blobs);
      setState((prev) => ({
        ...prev,
        author: tocMeta?.author || prev.author,
        version: tocMeta?.version || prev.version,
        importedProjectName: projectName,
        importedFiles: files,
        preserveRepoStructure: true,
      }));
    },
    []
  );

  const toggleImportedFileBuild = useCallback((fileId: string) => {
    setState((prev) => ({
      ...prev,
      importedFiles: prev.importedFiles.map((f) =>
        f.id === fileId ? { ...f, includeInBuild: !f.includeInBuild } : f
      ),
    }));
  }, []);

  const updateImportedFileContent = useCallback(
    (fileId: string, nextContent: string) => {
      setState((prev) => ({
        ...prev,
        importedFiles: prev.importedFiles.map((f) => {
          if (f.id !== fileId || f.isBinary) return f;
          const issues =
            f.kind === 'lua'
              ? auditAndModernizeLua(nextContent).diagnostics.length
              : 0;
          return {
            ...f,
            content: nextContent,
            byteSize: new TextEncoder().encode(nextContent).length,
            issueCount: issues,
            modernized: nextContent !== f.originalContent,
          };
        }),
      }));
    },
    []
  );

  const modernizeAllImportedLua = useCallback(() => {
    setState((prev) => ({
      ...prev,
      importedFiles: prev.importedFiles.map((f) => {
        if (f.kind !== 'lua' || f.isBinary) return f;
        const result = auditAndModernizeLua(f.content);
        if (result.modernizedCode === f.content) return f;
        const remainingIssues = auditAndModernizeLua(
          result.modernizedCode
        ).diagnostics.length;
        return {
          ...f,
          content: result.modernizedCode,
          byteSize: new TextEncoder().encode(result.modernizedCode).length,
          modernized: true,
          issueCount: remainingIssues,
        };
      }),
    }));
  }, []);

  const applySingleWorkflowRework = useCallback((fileId: string) => {
    setState((prev) => ({
      ...prev,
      importedFiles: prev.importedFiles.map((f) => {
        if (f.id !== fileId || f.isBinary) return f;
        const assessment = assessWorkflowOrScript(f.path, f.originalContent);
        if (!assessment.reworkedContent) return f;
        return {
          ...f,
          content: assessment.reworkedContent,
          byteSize: new TextEncoder().encode(assessment.reworkedContent).length,
          includeInBuild: true,
          modernized: true,
          workflowAction: 'keep',
          workflowReason:
            'Reworked to Pluribus policy (no auto-fix; triage/audit/test+deploy preserved).',
        };
      }),
    }));
  }, []);

  const reworkWorkflowsAndPruneAutoFix = useCallback(() => {
    setState((prev) => {
      const nextFiles: ImportedProjectFile[] = [];
      for (const f of prev.importedFiles) {
        if (f.workflowAction === 'delete') {
          // Prune automated bug-fix / auto-PR workflows & scripts completely
          continue;
        }
        if (f.workflowAction === 'rework' && !f.isBinary) {
          const assessment = assessWorkflowOrScript(f.path, f.originalContent);
          const nextContent = assessment.reworkedContent || f.content;
          nextFiles.push({
            ...f,
            content: nextContent,
            byteSize: new TextEncoder().encode(nextContent).length,
            includeInBuild: true,
            modernized: true,
            workflowAction: 'keep',
            workflowReason:
              'Reworked to Pluribus policy (no auto-fix; triage, periodic scan, or test+CurseForge deploy).',
          });
        } else {
          nextFiles.push(f);
        }
      }
      return {
        ...prev,
        importedFiles: nextFiles,
      };
    });
  }, []);

  const installStandardWorkflows = useCallback(() => {
    setState((prev) => {
      const nextFiles = [...prev.importedFiles];
      const categories = ['issue-triage', 'scheduled-audit', 'test-deploy'] as const;

      STANDARD_PLURIBUS_WORKFLOWS.forEach((wf, i) => {
        const key = wf.path.toLowerCase();
        const category = categories[i];
        const byteSize = new TextEncoder().encode(wf.content).length;
        const existingIdx = nextFiles.findIndex(
          (f) =>
            f.path.toLowerCase() === key ||
            (f.kind === 'workflow' && f.workflowCategory === category)
        );

        if (existingIdx !== undefined && existingIdx >= 0) {
          const cur = nextFiles[existingIdx];
          nextFiles[existingIdx] = {
            ...cur,
            kind: 'workflow',
            content: wf.content,
            byteSize,
            includeInBuild: true,
            modernized: true,
            workflowAction: 'keep',
            workflowCategory: category,
            workflowReason: wf.description,
          };
        } else {
          nextFiles.push({
            id: `wf-std-${Date.now().toString(36)}-${i}`,
            path: wf.path,
            originalContent: wf.content,
            content: wf.content,
            kind: 'workflow',
            isBinary: false,
            byteSize,
            includeInBuild: true,
            modernized: true,
            issueCount: 0,
            protectedAsset: false,
            workflowAction: 'keep',
            workflowCategory: category,
            workflowReason: wf.description,
          });
        }
      });

      return {
        ...prev,
        importedFiles: nextFiles,
      };
    });
  }, []);

  const revertImportedFile = useCallback((fileId: string) => {
    setState((prev) => ({
      ...prev,
      importedFiles: prev.importedFiles.map((f) => {
        if (f.id !== fileId || f.isBinary) return f;
        const issues =
          f.kind === 'lua'
            ? auditAndModernizeLua(f.originalContent).diagnostics.length
            : 0;
        const reassessment =
          f.kind === 'workflow' || f.kind === 'script'
            ? assessWorkflowOrScript(f.path, f.originalContent)
            : null;
        return {
          ...f,
          content: f.originalContent,
          byteSize: new TextEncoder().encode(f.originalContent).length,
          modernized: false,
          issueCount: issues,
          workflowAction: reassessment ? reassessment.action : f.workflowAction,
          workflowReason: reassessment ? reassessment.reason : f.workflowReason,
        };
      }),
    }));
  }, []);

  const removeImportedFile = useCallback((fileId: string) => {
    setState((prev) => {
      const target = prev.importedFiles.find((f) => f.id === fileId);
      if (target?.isBinary) {
        setBinaryBlobs((curr) => {
          const copy = { ...curr };
          delete copy[target.path];
          return copy;
        });
      }
      return {
        ...prev,
        importedFiles: prev.importedFiles.filter((f) => f.id !== fileId),
      };
    });
  }, []);

  const clearImportedProject = useCallback(() => {
    setBinaryBlobs({});
    setState((prev) => ({
      ...prev,
      importedProjectName: null,
      importedFiles: [],
    }));
  }, []);

  const buildSnapshotProfile = useCallback(
    (name: string, role: string): SuiteProfile => {
      const enabledModules: Record<string, boolean> = {};
      const moduleSettings: Record<
        string,
        Record<string, boolean | number | string>
      > = {};
      for (const mod of state.modules) {
        enabledModules[mod.id] = mod.enabled;
        moduleSettings[mod.id] = { ...mod.settings };
      }
      const clients = {
        retail: state.clients.find((c) => c.id === 'retail')?.enabled ?? true,
        classic_era:
          state.clients.find((c) => c.id === 'classic_era')?.enabled ?? true,
        classic_prog:
          state.clients.find((c) => c.id === 'classic_prog')?.enabled ?? true,
      };
      const shims: Record<string, boolean> = {};
      for (const s of state.shims) {
        shims[s.id] = s.enabled;
      }
      return {
        id: `profile-${Date.now().toString(36)}`,
        name: name.trim(),
        role: role.trim() || 'Custom',
        updatedAt: new Date().toISOString().slice(0, 10),
        enabledModules,
        moduleSettings,
        hudFrames: state.hudFrames.map((f) => ({ ...f })),
        auras: state.auras.map((a) => ({ ...a })),
        clients,
        shims,
      };
    },
    [state]
  );

  const saveCurrentAsProfile = useCallback(
    (name: string, role: string) => {
      const profile = buildSnapshotProfile(name, role);
      setState((prev) => ({
        ...prev,
        activeProfileId: profile.id,
        profiles: [profile, ...prev.profiles],
      }));
      return profile;
    },
    [buildSnapshotProfile]
  );

  const applyProfile = useCallback((profile: SuiteProfile) => {
    setState((prev) => ({
      ...prev,
      activeProfileId: profile.id,
      modules: prev.modules.map((m) => ({
        ...m,
        enabled:
          profile.enabledModules[m.id] !== undefined
            ? profile.enabledModules[m.id]
            : m.enabled,
        settings: profile.moduleSettings[m.id]
          ? { ...m.settings, ...profile.moduleSettings[m.id] }
          : m.settings,
      })),
      hudFrames: prev.hudFrames.map((f) => {
        const match = profile.hudFrames.find((pf) => pf.id === f.id);
        return match ? { ...f, ...match } : f;
      }),
      auras: profile.auras.map((a) => ({ ...a })),
      clients: prev.clients.map((c) => ({
        ...c,
        enabled:
          profile.clients[c.id] !== undefined ? profile.clients[c.id] : c.enabled,
      })),
      shims: prev.shims.map((s) => ({
        ...s,
        enabled:
          profile.shims[s.id] !== undefined ? profile.shims[s.id] : s.enabled,
      })),
    }));
  }, []);

  const switchProfile = useCallback(
    (profileId: string) => {
      const found = state.profiles.find((p) => p.id === profileId);
      if (found) applyProfile(found);
    },
    [state.profiles, applyProfile]
  );

  const deleteProfile = useCallback((profileId: string) => {
    setState((prev) => {
      if (prev.profiles.length <= 1) return prev;
      const remaining = prev.profiles.filter((p) => p.id !== profileId);
      const nextActive =
        prev.activeProfileId === profileId ? remaining[0].id : prev.activeProfileId;
      return {
        ...prev,
        activeProfileId: nextActive,
        profiles: remaining,
      };
    });
  }, []);

  const exportCurrentProfileString = useCallback(() => {
    const active = state.profiles.find((p) => p.id === state.activeProfileId);
    const snapshot = buildSnapshotProfile(
      active ? active.name : 'Pluribus Export',
      active ? active.role : 'Custom'
    );
    return encodeProfileString(snapshot);
  }, [state.profiles, state.activeProfileId, buildSnapshotProfile]);

  const importProfileString = useCallback(
    (raw: string): { ok: true; name: string } | { ok: false; error: string } => {
      const decoded = decodeProfileString(raw);
      if (!decoded.ok) return decoded;
      const imported: SuiteProfile = {
        ...decoded.profile,
        id: `profile-${Date.now().toString(36)}`,
      };
      setState((prev) => ({
        ...prev,
        profiles: [imported, ...prev.profiles],
      }));
      applyProfile(imported);
      return { ok: true, name: imported.name };
    },
    [applyProfile]
  );

  return {
    state,
    binaryBlobs,
    toggleModule,
    updateModuleSetting,
    applyRolePreset,
    updateHudFrame,
    resetHudLayout,
    addAura,
    toggleAura,
    deleteAura,
    toggleClientTarget,
    toggleShim,
    updateSuiteMeta,
    togglePreserveRepoStructure,
    importProjectFiles,
    toggleImportedFileBuild,
    updateImportedFileContent,
    modernizeAllImportedLua,
    applySingleWorkflowRework,
    reworkWorkflowsAndPruneAutoFix,
    installStandardWorkflows,
    revertImportedFile,
    removeImportedFile,
    clearImportedProject,
    saveCurrentAsProfile,
    switchProfile,
    deleteProfile,
    exportCurrentProfileString,
    importProfileString,
  };
}
