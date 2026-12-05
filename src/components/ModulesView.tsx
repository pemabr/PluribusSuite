import { useMemo, useState } from 'react';
import { Search, SlidersHorizontal, X } from 'lucide-react';
import { ROLE_PRESETS, SUITE_BANNER_SRC } from '../data/suiteDefaults';
import { AddonModule, ModuleCategory } from '../types/suite';
import { SuiteMetrics } from '../utils/addonGenerator';

interface ModulesViewProps {
  modules: AddonModule[];
  metrics: SuiteMetrics;
  activePresetId: string | null;
  onToggleModule: (moduleId: string) => void;
  onUpdateSetting: (
    moduleId: string,
    key: string,
    value: boolean | number | string
  ) => void;
  onApplyPreset: (presetId: string) => void;
  onOpenHud: () => void;
}

const CATEGORIES: ('All' | ModuleCategory)[] = [
  'All',
  'Interface',
  'Combat',
  'Raid & Dungeon',
  'Utility',
];

export function ModulesView({
  modules,
  metrics,
  activePresetId,
  onToggleModule,
  onUpdateSetting,
  onApplyPreset,
  onOpenHud,
}: ModulesViewProps) {
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState<'All' | ModuleCategory>('All');
  const [selectedId, setSelectedId] = useState<string>('unitFrames');
  const [bannerError, setBannerError] = useState(false);

  const filteredModules = useMemo(() => {
    const q = search.trim().toLowerCase();
    return modules.filter((mod) => {
      const matchesCat = category === 'All' || mod.category === category;
      const matchesQuery =
        !q ||
        mod.name.toLowerCase().includes(q) ||
        mod.summary.toLowerCase().includes(q) ||
        mod.fileName.toLowerCase().includes(q);
      return matchesCat && matchesQuery;
    });
  }, [modules, category, search]);

  const selectedModule = useMemo(
    () => modules.find((m) => m.id === selectedId) || null,
    [modules, selectedId]
  );

  return (
    <div className="space-y-8">
      {/* Hero Summary Banner */}
      <section className="relative overflow-hidden rounded-xl border border-white/[0.08] bg-[#111827]">
        <div className="relative min-h-[168px] flex flex-col justify-between p-6 md:p-8">
          {!bannerError ? (
            <img
              src={SUITE_BANNER_SRC}
              alt="Forged obsidian stone relief with brushed gold geometric lines"
              referrerPolicy="no-referrer"
              onError={() => setBannerError(true)}
              className="absolute inset-0 w-full h-full object-cover opacity-35 pointer-events-none"
            />
          ) : (
            <div className="absolute inset-0 bg-gradient-to-br from-[#161E2E] via-[#111827] to-[#0B0F17] pointer-events-none" />
          )}
          <div className="absolute inset-0 bg-gradient-to-r from-[#0B0F17]/95 via-[#0B0F17]/80 to-[#0B0F17]/50 pointer-events-none" />

          <div className="relative z-10 flex flex-col md:flex-row md:items-end justify-between gap-6">
            <div className="max-w-2xl space-y-2">
              <h1 className="text-2xl md:text-3xl font-semibold tracking-tight text-[#F8FAFC]">
                Evergreen Addon Architecture
              </h1>
              <p className="text-sm md:text-[15px] leading-relaxed text-[#CBD5E1]">
                Assemble a single zero-bloat World of Warcraft suite with unified
                SavedVariables, built-in cross-expansion API shims, and live HUD
                preview across Retail and Classic clients.
              </p>
            </div>
            <button
              type="button"
              onClick={onOpenHud}
              className="self-start md:self-end px-4 py-2.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-sm font-semibold transition-colors duration-150 whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-offset-2 focus-visible:ring-offset-[#0B0F17] focus-visible:ring-[#D9A441]"
            >
              Open HUD Studio
            </button>
          </div>
        </div>

        {/* 4-column full-width KPI strip separated by hairline border */}
        <div className="relative z-10 grid grid-cols-2 lg:grid-cols-4 border-t border-white/[0.08] bg-[#0F1522]/90 divide-y lg:divide-y-0 divide-x divide-white/[0.08]">
          <div className="px-6 py-4">
            <div className="text-xs text-[#94A3B8]">Enabled Modules</div>
            <div className="mt-1 text-xl font-semibold text-[#F8FAFC] font-mono tabular-nums">
              {metrics.enabledCount}{' '}
              <span className="text-sm font-normal text-[#64748B]">
                / {metrics.totalCount}
              </span>
            </div>
          </div>
          <div className="px-6 py-4">
            <div className="text-xs text-[#94A3B8]">Estimated Memory</div>
            <div className="mt-1 text-xl font-semibold text-[#F8FAFC] font-mono tabular-nums">
              {metrics.memoryKb}{' '}
              <span className="text-sm font-normal text-[#64748B]">KB</span>
            </div>
          </div>
          <div className="px-6 py-4">
            <div className="text-xs text-[#94A3B8]">Frame CPU Cost</div>
            <div className="mt-1 text-xl font-semibold text-[#F8FAFC] font-mono tabular-nums">
              {metrics.cpuMs.toFixed(2)}{' '}
              <span className="text-sm font-normal text-[#64748B]">ms</span>
            </div>
          </div>
          <div className="px-6 py-4">
            <div className="text-xs text-[#94A3B8]">Compatibility Targets</div>
            <div className="mt-1 text-xl font-semibold text-[#F8FAFC] font-mono tabular-nums">
              {metrics.tocInterfaces.length}{' '}
              <span className="text-sm font-normal text-[#64748B]">
                TOC builds
              </span>
            </div>
          </div>
        </div>
      </section>

      {/* Role Presets Toolbar */}
      <section aria-label="Role presets" className="space-y-3">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
          <h2 className="text-base font-semibold text-[#F4F6FB]">Role Presets</h2>
          <p className="text-xs text-[#94A3B8]">
            Apply a balanced module selection and HUD coordinate layout in one click.
          </p>
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3">
          {ROLE_PRESETS.map((preset) => {
            const isActive = activePresetId === preset.id;
            return (
              <button
                key={preset.id}
                type="button"
                onClick={() => onApplyPreset(preset.id)}
                aria-pressed={isActive}
                className={`text-left p-4 rounded-xl border transition-colors duration-150 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                  isActive
                    ? 'bg-[#172033] border-[#D9A441]/70'
                    : 'bg-[#111827] border-white/[0.08] hover:border-white/[0.18]'
                }`}
              >
                <div className="flex items-center justify-between gap-2">
                  <span className="text-sm font-semibold text-[#F4F6FB]">
                    {preset.label}
                  </span>
                  {isActive && (
                    <span className="text-xs font-medium text-[#D9A441]">
                      Active
                    </span>
                  )}
                </div>
                <p className="mt-1.5 text-xs leading-relaxed text-[#94A3B8]">
                  {preset.description}
                </p>
              </button>
            );
          })}
        </div>
      </section>

      {/* Module Catalog + Settings Inspector */}
      <section aria-label="Addon modules" className="space-y-4">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-4">
          {/* Category Segmented Filter */}
          <div
            role="group"
            aria-label="Filter modules by category"
            className="flex flex-nowrap items-center gap-1 p-1 rounded-lg bg-[#111827] border border-white/[0.08] overflow-x-auto max-w-full"
          >
            {CATEGORIES.map((cat) => {
              const active = category === cat;
              return (
                <button
                  key={cat}
                  type="button"
                  onClick={() => setCategory(cat)}
                  aria-pressed={active}
                  className={`px-3 py-1.5 text-xs font-medium rounded-md transition-colors duration-150 whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                    active
                      ? 'bg-[#1F293D] text-[#F8FAFC]'
                      : 'text-[#94A3B8] hover:text-[#E2E8F0]'
                  }`}
                >
                  {cat}
                </button>
              );
            })}
          </div>

          {/* Live Search Input */}
          <div className="relative w-full md:w-72">
            <Search
              className="w-4 h-4 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"
              aria-hidden="true"
            />
            <input
              type="search"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search modules or Lua files..."
              aria-label="Search addon modules"
              className="w-full pl-9 pr-3 py-2 text-sm rounded-lg bg-[#111827] border border-white/[0.08] text-[#F4F6FB] placeholder:text-[#64748B] focus:outline-none focus:border-[#D9A441]"
            />
          </div>
        </div>

        <div className="grid grid-cols-1 xl:grid-cols-12 gap-6 items-start">
          {/* Module Table */}
          <div className="xl:col-span-8 rounded-xl border border-white/[0.08] bg-[#111827] overflow-hidden">
            {filteredModules.length === 0 ? (
              <div className="p-10 text-center space-y-3">
                <p className="text-sm font-medium text-[#E2E8F0]">
                  No modules match &ldquo;{search}&rdquo; in {category}.
                </p>
                <p className="text-xs text-[#94A3B8]">
                  Try clearing your search term or switching back to All categories.
                </p>
                <button
                  type="button"
                  onClick={() => {
                    setSearch('');
                    setCategory('All');
                  }}
                  className="px-4 py-2 rounded-lg bg-[#1E293B] hover:bg-[#28354B] text-xs font-medium text-[#F4F6FB] transition-colors"
                >
                  Clear Filters
                </button>
              </div>
            ) : (
              <div className="divide-y divide-white/[0.06]">
                {filteredModules.map((mod) => {
                  const isSelected = selectedModule?.id === mod.id;
                  return (
                    <div
                      key={mod.id}
                      className={`flex flex-col sm:flex-row sm:items-center justify-between gap-4 px-5 py-4 transition-colors duration-150 ${
                        isSelected ? 'bg-[#172033]' : 'hover:bg-white/[0.02]'
                      }`}
                    >
                      <div className="min-w-0 flex-1 space-y-1">
                        <div className="flex items-center gap-3">
                          <button
                            type="button"
                            onClick={() => setSelectedId(mod.id)}
                            className="text-left text-[15px] font-semibold text-[#F4F6FB] hover:text-[#D9A441] transition-colors focus-visible:outline-none focus-visible:underline truncate"
                          >
                            {mod.name}
                          </button>
                          <span
                            className={`text-xs font-medium shrink-0 ${
                              mod.enabled ? 'text-[#22C55E]' : 'text-[#64748B]'
                            }`}
                          >
                            {mod.enabled ? 'Enabled' : 'Disabled'}
                          </span>
                        </div>
                        <p className="text-xs leading-relaxed text-[#94A3B8]">
                          {mod.summary}
                        </p>
                        <div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-[#64748B] font-mono tabular-nums pt-0.5">
                          <span className="font-sans text-[#94A3B8]">{mod.category}</span>
                          <span aria-hidden="true">·</span>
                          <span>{mod.memoryKb} KB</span>
                          <span aria-hidden="true">·</span>
                          <span>{mod.cpuMs.toFixed(2)} ms</span>
                          <span aria-hidden="true">·</span>
                          <span className="truncate">{mod.fileName}</span>
                        </div>
                      </div>

                      <div className="flex items-center gap-3 shrink-0">
                        <button
                          type="button"
                          onClick={() => setSelectedId(mod.id)}
                          aria-label={`Configure ${mod.name}`}
                          className={`inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium border transition-colors whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                            isSelected
                              ? 'border-[#D9A441]/60 bg-[#D9A441]/10 text-[#F4E1B6]'
                              : 'border-white/[0.1] bg-[#0E1420] text-[#CBD5E1] hover:border-white/[0.22]'
                          }`}
                        >
                          <SlidersHorizontal className="w-3.5 h-3.5" aria-hidden="true" />
                          <span>Configure</span>
                        </button>

                        <button
                          type="button"
                          role="switch"
                          aria-checked={mod.enabled}
                          aria-label={`Toggle ${mod.name}`}
                          onClick={() => onToggleModule(mod.id)}
                          className={`relative inline-flex h-6 w-11 items-center rounded-full transition-colors duration-150 shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                            mod.enabled ? 'bg-[#D9A441]' : 'bg-[#263145]'
                          }`}
                        >
                          <span
                            className={`inline-block h-4 w-4 transform rounded-full bg-[#0B0F17] transition-transform duration-150 ${
                              mod.enabled ? 'translate-x-6' : 'translate-x-1'
                            }`}
                          />
                        </button>
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>

          {/* Right-hand SavedVariables Inspector */}
          <div className="xl:col-span-4 rounded-xl border border-white/[0.08] bg-[#111827] p-5 space-y-5 xl:sticky xl:top-20">
            {selectedModule ? (
              <>
                <div className="flex items-start justify-between gap-3 pb-4 border-b border-white/[0.08]">
                  <div className="space-y-1">
                    <div className="text-xs text-[#94A3B8]">Module Inspector</div>
                    <h3 className="text-lg font-semibold text-[#F4F6FB]">
                      {selectedModule.name}
                    </h3>
                    <div className="text-xs font-mono text-[#64748B]">
                      {selectedModule.fileName}
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setSelectedId('')}
                    aria-label="Close module inspector"
                    className="p-1.5 text-[#64748B] hover:text-[#E2E8F0] rounded-md"
                  >
                    <X className="w-4 h-4" />
                  </button>
                </div>

                {!selectedModule.enabled && (
                  <div className="p-3 rounded-lg bg-[#1A2233] border border-white/[0.08] text-xs text-[#CBD5E1] flex items-center justify-between gap-3">
                    <span>This module is currently disabled in your build.</span>
                    <button
                      type="button"
                      onClick={() => onToggleModule(selectedModule.id)}
                      className="text-[#D9A441] font-semibold hover:underline whitespace-nowrap shrink-0"
                    >
                      Enable
                    </button>
                  </div>
                )}

                <div className="space-y-5">
                  {selectedModule.settingsSchema.map((schema) => {
                    const currentVal = selectedModule.settings[schema.key];
                    const inputId = `setting-${selectedModule.id}-${schema.key}`;

                    if (schema.type === 'boolean') {
                      const checked = Boolean(currentVal);
                      return (
                        <div
                          key={schema.key}
                          className="flex items-start justify-between gap-4"
                        >
                          <div className="space-y-0.5">
                            <label
                              htmlFor={inputId}
                              className="text-sm font-medium text-[#E2E8F0] cursor-pointer"
                            >
                              {schema.label}
                            </label>
                            <p className="text-xs text-[#94A3B8]">
                              {schema.description}
                            </p>
                          </div>
                          <button
                            id={inputId}
                            type="button"
                            role="switch"
                            aria-checked={checked}
                            onClick={() =>
                              onUpdateSetting(selectedModule.id, schema.key, !checked)
                            }
                            className={`relative mt-0.5 inline-flex h-5 w-9 items-center rounded-full transition-colors duration-150 shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                              checked ? 'bg-[#D9A441]' : 'bg-[#263145]'
                            }`}
                          >
                            <span
                              className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform duration-150 ${
                                checked ? 'translate-x-4.5' : 'translate-x-1'
                              }`}
                            />
                          </button>
                        </div>
                      );
                    }

                    if (schema.type === 'number') {
                      const numVal = Number(currentVal);
                      return (
                        <div key={schema.key} className="space-y-2">
                          <div className="flex items-center justify-between gap-2">
                            <label
                              htmlFor={inputId}
                              className="text-sm font-medium text-[#E2E8F0]"
                            >
                              {schema.label}
                            </label>
                            <span className="text-xs font-mono tabular-nums text-[#D9A441]">
                              {numVal} {schema.unit || ''}
                            </span>
                          </div>
                          <input
                            id={inputId}
                            type="range"
                            min={schema.min}
                            max={schema.max}
                            step={schema.step}
                            value={numVal}
                            onChange={(e) =>
                              onUpdateSetting(
                                selectedModule.id,
                                schema.key,
                                Number(e.target.value)
                              )
                            }
                            className="w-full accent-[#D9A441] cursor-pointer"
                          />
                          <p className="text-xs text-[#94A3B8]">{schema.description}</p>
                        </div>
                      );
                    }

                    return (
                      <div key={schema.key} className="space-y-1.5">
                        <label
                          htmlFor={inputId}
                          className="block text-sm font-medium text-[#E2E8F0]"
                        >
                          {schema.label}
                        </label>
                        <select
                          id={inputId}
                          value={String(currentVal)}
                          onChange={(e) =>
                            onUpdateSetting(selectedModule.id, schema.key, e.target.value)
                          }
                          className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                        >
                          {schema.options?.map((opt) => (
                            <option key={opt} value={opt}>
                              {opt}
                            </option>
                          ))}
                        </select>
                        <p className="text-xs text-[#94A3B8]">{schema.description}</p>
                      </div>
                    );
                  })}
                </div>
              </>
            ) : (
              <div className="py-10 text-center space-y-2">
                <p className="text-sm font-medium text-[#E2E8F0]">
                  Select a module to inspect settings
                </p>
                <p className="text-xs text-[#94A3B8]">
                  Changes write directly into Core/Config.lua SavedVariables defaults.
                </p>
              </div>
            )}
          </div>
        </div>
      </section>
    </div>
  );
}
