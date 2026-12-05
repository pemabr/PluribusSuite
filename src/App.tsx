import { useMemo, useState } from 'react';
import { Menu } from 'lucide-react';
import { AurasView } from './components/AurasView';
import { CompatView } from './components/CompatView';
import { ExportView } from './components/ExportView';
import { HudStudioView } from './components/HudStudioView';
import { ImportProjectView } from './components/ImportProjectView';
import { ModulesView } from './components/ModulesView';
import { Sidebar } from './components/Sidebar';
import { ROLE_PRESETS } from './data/suiteDefaults';
import { useSuiteStore } from './hooks/useSuiteStore';
import { NavSection } from './types/suite';
import { computeSuiteMetrics } from './utils/addonGenerator';

const SECTION_LABELS: Record<NavSection, string> = {
  modules: 'Modules',
  hud: 'HUD Layout',
  auras: 'Aura Triggers',
  compat: 'Patch Shield',
  import: 'Import Project',
  export: 'Build & Export',
};

export default function App() {
  const {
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
  } = useSuiteStore();

  const [activeSection, setActiveSection] = useState<NavSection>('modules');
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  const metrics = useMemo(() => computeSuiteMetrics(state), [state]);

  const activeProfile = useMemo(
    () =>
      state.profiles.find((p) => p.id === state.activeProfileId) ||
      state.profiles[0],
    [state.profiles, state.activeProfileId]
  );

  const activePresetId = useMemo(() => {
    const match = ROLE_PRESETS.find((preset) =>
      state.modules.every(
        (m) =>
          preset.enabledModules[m.id] === undefined ||
          preset.enabledModules[m.id] === m.enabled
      )
    );
    return match ? match.id : null;
  }, [state.modules]);

  const handleSelectSection = (section: NavSection) => {
    setActiveSection(section);
    window.scrollTo({ top: 0 });
  };

  return (
    <div className="min-h-screen flex bg-[#0B0F17] text-[#E8ECF4]">
      <Sidebar
        suiteName={state.suiteName}
        activeSection={activeSection}
        onSelectSection={handleSelectSection}
        metrics={metrics}
        activeProfileName={activeProfile?.name || 'Default'}
        mobileOpen={mobileMenuOpen}
        onCloseMobile={() => setMobileMenuOpen(false)}
      />

      <div className="flex-1 min-w-0 flex flex-col">
        {/* Top Bar Contract: Breadcrumb on left, 1 contextual action on right */}
        <header className="sticky top-0 z-30 h-16 px-4 sm:px-6 lg:px-8 border-b border-white/[0.08] bg-[#0B0F17]/90 backdrop-blur-sm flex items-center justify-between gap-4">
          <div className="flex items-center gap-3 min-w-0">
            <button
              type="button"
              onClick={() => setMobileMenuOpen(true)}
              aria-label="Open navigation menu"
              className="lg:hidden p-2 -ml-2 text-[#94A3B8] hover:text-[#F4F6FB] rounded-md focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
            >
              <Menu className="w-5 h-5" />
            </button>

            <div className="flex items-center gap-2 text-sm min-w-0 whitespace-nowrap">
              <span className="text-[#64748B] hidden sm:inline">
                {state.suiteName || 'Pluribus'}
              </span>
              <span
                className="text-[#475569] hidden sm:inline"
                aria-hidden="true"
              >
                /
              </span>
              <span className="font-medium text-[#F4F6FB] truncate">
                {SECTION_LABELS[activeSection]}
              </span>
            </div>
          </div>

          {activeSection === 'export' ? (
            <button
              type="button"
              onClick={() => handleSelectSection('hud')}
              className="px-3.5 py-2 rounded-lg bg-[#111827] border border-white/[0.12] hover:border-white/[0.24] text-[#E2E8F0] text-xs font-medium transition-colors duration-150 whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
            >
              Preview HUD
            </button>
          ) : (
            <button
              type="button"
              onClick={() => handleSelectSection('export')}
              className="px-4 py-2 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors duration-150 whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
            >
              Export AddOn
            </button>
          )}
        </header>

        {/* Main Viewport */}
        <main className="flex-1 w-full max-w-[1280px] mx-auto px-4 sm:px-6 lg:px-8 py-6 lg:py-8">
          {activeSection === 'modules' && (
            <ModulesView
              modules={state.modules}
              metrics={metrics}
              activePresetId={activePresetId}
              onToggleModule={toggleModule}
              onUpdateSetting={updateModuleSetting}
              onApplyPreset={applyRolePreset}
              onOpenHud={() => handleSelectSection('hud')}
            />
          )}

          {activeSection === 'hud' && (
            <HudStudioView
              frames={state.hudFrames}
              modules={state.modules}
              auras={state.auras}
              onUpdateFrame={updateHudFrame}
              onResetLayout={resetHudLayout}
            />
          )}

          {activeSection === 'auras' && (
            <AurasView
              auras={state.auras}
              onAddAura={addAura}
              onToggleAura={toggleAura}
              onDeleteAura={deleteAura}
            />
          )}

          {activeSection === 'compat' && (
            <CompatView
              clients={state.clients}
              shims={state.shims}
              onToggleClient={toggleClientTarget}
              onToggleShim={toggleShim}
            />
          )}

          {activeSection === 'import' && (
            <ImportProjectView
              projectName={state.importedProjectName}
              importedFiles={state.importedFiles}
              binaryBlobs={binaryBlobs}
              preserveRepoStructure={state.preserveRepoStructure}
              onTogglePreserveRepoStructure={togglePreserveRepoStructure}
              onImportProject={importProjectFiles}
              onToggleInclude={toggleImportedFileBuild}
              onUpdateContent={updateImportedFileContent}
              onModernizeAll={modernizeAllImportedLua}
              onReworkWorkflowsAndPrune={reworkWorkflowsAndPruneAutoFix}
              onInstallStandardWorkflows={installStandardWorkflows}
              onApplySingleWorkflowRework={applySingleWorkflowRework}
              onRevertFile={revertImportedFile}
              onRemoveFile={removeImportedFile}
              onClearProject={clearImportedProject}
              onOpenExport={() => handleSelectSection('export')}
            />
          )}

          {activeSection === 'export' && (
            <ExportView
              state={state}
              binaryBlobs={binaryBlobs}
              onUpdateMeta={updateSuiteMeta}
              onTogglePreserveRepoStructure={togglePreserveRepoStructure}
              onSaveProfile={saveCurrentAsProfile}
              onSwitchProfile={switchProfile}
              onDeleteProfile={deleteProfile}
              onExportProfileString={exportCurrentProfileString}
              onImportProfileString={importProfileString}
            />
          )}
        </main>
      </div>
    </div>
  );
}
