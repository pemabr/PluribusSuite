import {
  Blocks,
  FileCode2,
  FolderUp,
  LayoutGrid,
  ShieldCheck,
  Sparkles,
  X,
} from 'lucide-react';
import { NavSection } from '../types/suite';
import { SuiteMetrics } from '../utils/addonGenerator';

interface SidebarProps {
  suiteName: string;
  activeSection: NavSection;
  onSelectSection: (section: NavSection) => void;
  metrics: SuiteMetrics;
  activeProfileName: string;
  mobileOpen: boolean;
  onCloseMobile: () => void;
}

const NAV_ITEMS: { id: NavSection; label: string; icon: typeof Blocks }[] = [
  { id: 'modules', label: 'Modules', icon: Blocks },
  { id: 'hud', label: 'HUD Layout', icon: LayoutGrid },
  { id: 'auras', label: 'Aura Triggers', icon: Sparkles },
  { id: 'compat', label: 'Patch Shield', icon: ShieldCheck },
  { id: 'import', label: 'Import Project', icon: FolderUp },
  { id: 'export', label: 'Build & Export', icon: FileCode2 },
];

export function Sidebar({
  suiteName,
  activeSection,
  onSelectSection,
  metrics,
  activeProfileName,
  mobileOpen,
  onCloseMobile,
}: SidebarProps) {
  const handleSelect = (id: NavSection) => {
    onSelectSection(id);
    onCloseMobile();
  };

  const sidebarContent = (
    <div className="flex h-full flex-col bg-[#0E1420] border-r border-white/[0.08]">
      {/* Brand Header */}
      <div className="flex items-center justify-between h-16 px-5 border-b border-white/[0.08] shrink-0">
        <a
          href="#modules"
          onClick={(e) => {
            e.preventDefault();
            handleSelect('modules');
          }}
          className="flex items-center gap-2.5 text-[#F4F6FB] font-display text-lg font-semibold tracking-tight whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] rounded"
        >
          <svg
            width="22"
            height="22"
            viewBox="0 0 24 24"
            fill="none"
            aria-hidden="true"
            className="text-[#D9A441] shrink-0"
          >
            <path
              d="M12 2.5L20 7.2V16.8L12 21.5L4 16.8V7.2L12 2.5Z"
              stroke="currentColor"
              strokeWidth="1.75"
            />
            <path
              d="M8.2 10.2H15.8L14.4 13.4H9.6L8.2 10.2Z"
              fill="currentColor"
              fillOpacity="0.22"
              stroke="currentColor"
              strokeWidth="1.5"
            />
            <path d="M12 13.4V17.2" stroke="currentColor" strokeWidth="1.5" />
          </svg>
          <span>{suiteName || 'Pluribus'}</span>
        </a>

        <button
          type="button"
          onClick={onCloseMobile}
          aria-label="Close navigation menu"
          className="lg:hidden p-2 text-[#94A3B8] hover:text-[#F4F6FB] rounded-md focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
        >
          <X className="w-5 h-5" />
        </button>
      </div>

      {/* Navigation */}
      <nav aria-label="Primary workspace navigation" className="flex-1 px-3 py-5 space-y-1 overflow-y-auto">
        {NAV_ITEMS.map((item) => {
          const Icon = item.icon;
          const active = activeSection === item.id;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => handleSelect(item.id)}
              aria-current={active ? 'page' : undefined}
              className={`w-full flex items-center justify-between gap-2 px-3.5 py-2.5 rounded-lg text-sm font-medium transition-colors duration-150 whitespace-nowrap focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                active
                  ? 'bg-white/[0.08] text-[#F4F6FB]'
                  : 'text-[#94A3B8] hover:text-[#E2E8F0] hover:bg-white/[0.04]'
              }`}
            >
              <span className="flex items-center gap-3 min-w-0">
                <Icon
                  className={`w-4 h-4 shrink-0 ${
                    active ? 'text-[#D9A441]' : 'text-[#64748B]'
                  }`}
                  aria-hidden="true"
                />
                <span>{item.label}</span>
              </span>
              {item.id === 'import' && metrics.importedIncludedCount > 0 && (
                <span className="text-xs font-mono tabular-nums text-[#D9A441]">
                  {metrics.importedIncludedCount}
                </span>
              )}
            </button>
          );
        })}
      </nav>

      {/* Quiet Suite Footprint Summary */}
      <div className="px-5 py-4 border-t border-white/[0.08] space-y-2.5 shrink-0">
        <div className="text-xs text-[#94A3B8] truncate" title={activeProfileName}>
          Profile: <span className="text-[#E2E8F0] font-medium">{activeProfileName}</span>
        </div>
        <div className="grid grid-cols-2 gap-x-4 gap-y-1.5 text-xs tabular-nums">
          <div className="text-[#64748B]">Modules</div>
          <div className="text-right text-[#E2E8F0] font-mono">
            {metrics.enabledCount}/{metrics.totalCount}
          </div>
          {metrics.importedIncludedCount > 0 && (
            <>
              <div className="text-[#64748B]">Custom Files</div>
              <div className="text-right text-[#D9A441] font-mono">
                {metrics.importedIncludedCount}
              </div>
            </>
          )}
          <div className="text-[#64748B]">Est. Memory</div>
          <div className="text-right text-[#E2E8F0] font-mono">{metrics.memoryKb} KB</div>
          <div className="text-[#64748B]">TOC Targets</div>
          <div className="text-right text-[#E2E8F0] font-mono">
            {metrics.tocInterfaces.length} builds
          </div>
        </div>
      </div>
    </div>
  );

  return (
    <>
      <aside className="hidden lg:block w-[252px] shrink-0 h-screen sticky top-0">
        {sidebarContent}
      </aside>

      {mobileOpen && (
        <div className="fixed inset-0 z-50 lg:hidden flex">
          <button
            type="button"
            aria-label="Dismiss navigation overlay"
            onClick={onCloseMobile}
            className="fixed inset-0 bg-black/70"
          />
          <aside className="relative z-10 w-[264px] max-w-[82vw] h-full">
            {sidebarContent}
          </aside>
        </div>
      )}
    </>
  );
}
