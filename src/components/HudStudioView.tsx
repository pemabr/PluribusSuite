import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  Crosshair,
  Eye,
  EyeOff,
  FileCode2,
  Grid3X3,
  Layers,
  Lock,
  Play,
  RefreshCw,
  RotateCcw,
  Save,
  Square,
  Unlock,
} from 'lucide-react';
import { HUD_BACKDROP_SRC } from '../data/suiteDefaults';
import {
  AddonModule,
  AnchorPoint,
  AuraTrigger,
  HudFrameId,
  HudFrameLayout,
} from '../types/suite';
import {
  canvasPctToWowPoint,
  clampWowCoord,
  LiveHudWidgetId,
  LiveHudWidgetState,
  overlapsCenterSafeZone,
  reanchorWowPosition,
  WOW_ANCHOR_POINTS,
  WOW_UI_HEIGHT,
  WOW_UI_WIDTH,
  WowAnchorPoint,
  wowPointToCanvasPct,
} from '../utils/hudCoordinates';

interface HudStudioViewProps {
  frames: HudFrameLayout[];
  modules: AddonModule[];
  auras: AuraTrigger[];
  onUpdateFrame: (frameId: HudFrameId, patch: Partial<HudFrameLayout>) => void;
  onResetLayout: () => void;
}

type StudioMode = 'live-lua' | 'suite-blueprint';
type LiveCategoryFilter = 'All' | LiveHudWidgetState['category'];

interface CombatSnapshot {
  tick: number;
  playerHpPct: number;
  playerPowerPct: number;
  bossHpPct: number;
  bossCastPct: number;
  bossCastName: string;
  partyHp: number[];
  dpsValues: { name: string; classColor: string; dps: number }[];
  timerValues: { label: string; remaining: number }[];
}

const ANCHOR_OPTIONS: AnchorPoint[] = [
  'CENTER',
  'TOP',
  'BOTTOM',
  'TOPLEFT',
  'TOPRIGHT',
  'BOTTOMLEFT',
  'BOTTOMRIGHT',
];

const CATEGORY_FILTERS: LiveCategoryFilter[] = [
  'All',
  'Healer',
  'Raid & Boss',
  'Utility',
  'Navigation',
];

const INITIAL_COMBAT: CombatSnapshot = {
  tick: 0,
  playerHpPct: 94,
  playerPowerPct: 78,
  bossHpPct: 68.4,
  bossCastPct: 42,
  bossCastName: 'Shadowflare Nova',
  partyHp: [96, 88, 94, 79, 91],
  dpsValues: [
    { name: 'Kaelen', classColor: '#C69B6D', dps: 1842.6 },
    { name: 'Lyra', classColor: '#3FC7EB', dps: 1791.2 },
    { name: 'Thorn', classColor: '#FF7C0A', dps: 1624.8 },
    { name: 'Vexia', classColor: '#8788EE', dps: 1588.4 },
    { name: 'Aurelia', classColor: '#F48CBA', dps: 942.1 },
  ],
  timerValues: [
    { label: 'Obsidian Slam', remaining: 4.2 },
    { label: 'Void Eruption', remaining: 11.8 },
    { label: 'Adds Spawn', remaining: 24.5 },
  ],
};

const ACTION_KEYS = ['1', '2', '3', '4', '5', 'Q', 'E', 'R', 'F', 'S1', 'S2', 'M4'];

const HEALBOT_PREVIEW_UNITS = [
  { name: 'Kaelen', cls: '#C69B6D', hp: 94, deficit: '-420' },
  { name: 'Aurelia', cls: '#F48CBA', hp: 100, deficit: '' },
  { name: 'Lyra', cls: '#3FC7EB', hp: 78, deficit: '-1.4k' },
  { name: 'Thorn', cls: '#FF7C0A', hp: 86, deficit: '-920' },
  { name: 'Vexia', cls: '#8788EE', hp: 62, deficit: '-2.3k' },
  { name: 'Bram', cls: '#AAD372', hp: 98, deficit: '' },
];

export function HudStudioView({
  frames,
  modules,
  auras,
  onUpdateFrame,
  onResetLayout,
}: HudStudioViewProps) {
  const [studioMode, setStudioMode] = useState<StudioMode>('live-lua');

  // --- Live Addon Lua HUD Defaults State ---
  const [liveWidgets, setLiveWidgets] = useState<LiveHudWidgetState[]>([]);
  const [savedSnapshot, setSavedSnapshot] = useState<
    Record<string, { anchor: WowAnchorPoint; x: number; y: number }>
  >({});
  const [hiddenLiveIds, setHiddenLiveIds] = useState<Set<LiveHudWidgetId>>(new Set());
  const [categoryFilter, setCategoryFilter] = useState<LiveCategoryFilter>('All');
  const [selectedLiveId, setSelectedLiveId] = useState<LiveHudWidgetId>('healbot');
  const [liveLoading, setLiveLoading] = useState(true);
  const [liveSaving, setLiveSaving] = useState(false);
  const [devWriteEnabled, setDevWriteEnabled] = useState(true);
  const [liveError, setLiveError] = useState<string | null>(null);
  const [saveBanner, setSaveBanner] = useState<{
    message: string;
    files: string[];
  } | null>(null);
  const [showSafeZone, setShowSafeZone] = useState(true);

  // --- Shared Viewport Controls ---
  const [snapToGrid, setSnapToGrid] = useState(true);
  const [locked, setLocked] = useState(false);
  const [backdropFailed, setBackdropFailed] = useState(false);

  // --- Suite Blueprint Mode State ---
  const [selectedFrameId, setSelectedFrameId] = useState<HudFrameId>('player');
  const [simulating, setSimulating] = useState(false);
  const [combat, setCombat] = useState<CombatSnapshot>(INITIAL_COMBAT);

  const stageRef = useRef<HTMLDivElement | null>(null);
  const blueprintDragRef = useRef<{
    id: HudFrameId;
    startX: number;
    startY: number;
    origX: number;
    origY: number;
  } | null>(null);

  const liveDragRef = useRef<{
    id: LiveHudWidgetId;
    anchor: WowAnchorPoint;
    width: number;
    height: number;
    startClientX: number;
    startClientY: number;
    origPctX: number;
    origPctY: number;
  } | null>(null);

  const fetchLiveHudDefaults = useCallback(async () => {
    setLiveLoading(true);
    setLiveError(null);
    try {
      const res = await fetch('/api/hud-defaults');
      if (!res.ok) {
        throw new Error(`HTTP ${res.status}`);
      }
      const data = (await res.json()) as {
        ok?: boolean;
        devWriteEnabled?: boolean;
        widgets?: LiveHudWidgetState[];
        error?: string;
      };
      if (!data.widgets || !Array.isArray(data.widgets)) {
        throw new Error(data.error || 'Malformed HUD defaults response');
      }
      setLiveWidgets(data.widgets);
      setDevWriteEnabled(data.devWriteEnabled !== false);
      const snap: Record<string, { anchor: WowAnchorPoint; x: number; y: number }> = {};
      for (const w of data.widgets) {
        snap[w.id] = { anchor: w.anchor, x: w.x, y: w.y };
      }
      setSavedSnapshot(snap);
    } catch (err) {
      setLiveError(
        err instanceof Error
          ? `Could not load Lua defaults: ${err.message}`
          : 'Could not load Lua defaults from server.'
      );
    } finally {
      setLiveLoading(false);
    }
  }, []);

  useEffect(() => {
    void fetchLiveHudDefaults();
  }, [fetchLiveHudDefaults]);

  const dirtyLiveWidgets = useMemo(() => {
    return liveWidgets.filter((w) => {
      const orig = savedSnapshot[w.id];
      if (!orig) return false;
      return orig.anchor !== w.anchor || orig.x !== w.x || orig.y !== w.y;
    });
  }, [liveWidgets, savedSnapshot]);

  const selectedLiveWidget = useMemo(
    () => liveWidgets.find((w) => w.id === selectedLiveId) || liveWidgets[0] || null,
    [liveWidgets, selectedLiveId]
  );

  const visibleLiveWidgets = useMemo(() => {
    return liveWidgets.filter((w) => {
      if (hiddenLiveIds.has(w.id)) return false;
      if (categoryFilter !== 'All' && w.category !== categoryFilter) return false;
      return true;
    });
  }, [liveWidgets, hiddenLiveIds, categoryFilter]);

  const updateLiveWidget = useCallback(
    (id: LiveHudWidgetId, patch: Partial<Pick<LiveHudWidgetState, 'anchor' | 'x' | 'y'>>) => {
      setSaveBanner(null);
      setLiveWidgets((prev) =>
        prev.map((w) =>
          w.id === id
            ? {
                ...w,
                anchor: patch.anchor ?? w.anchor,
                x: patch.x !== undefined ? clampWowCoord(patch.x) : w.x,
                y: patch.y !== undefined ? clampWowCoord(patch.y) : w.y,
              }
            : w
        )
      );
    },
    []
  );

  const handleSaveToLua = async () => {
    if (dirtyLiveWidgets.length === 0 || liveSaving) return;
    setLiveSaving(true);
    setLiveError(null);
    setSaveBanner(null);
    try {
      const res = await fetch('/api/hud-defaults', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-requested-with': 'pluribus-studio',
        },
        body: JSON.stringify({
          updates: dirtyLiveWidgets.map((w) => ({
            id: w.id,
            anchor: w.anchor,
            x: w.x,
            y: w.y,
          })),
        }),
      });
      const data = (await res.json()) as {
        ok?: boolean;
        error?: string;
        updatedFiles?: string[];
        widgets?: LiveHudWidgetState[];
      };
      if (!res.ok || !data.ok) {
        throw new Error(data.error || `Save failed (HTTP ${res.status})`);
      }
      if (Array.isArray(data.widgets)) {
        setLiveWidgets(data.widgets);
        const snap: Record<string, { anchor: WowAnchorPoint; x: number; y: number }> = {};
        for (const w of data.widgets) {
          snap[w.id] = { anchor: w.anchor, x: w.x, y: w.y };
        }
        setSavedSnapshot(snap);
      }
      const files = data.updatedFiles ?? [];
      setSaveBanner({
        message:
          files.length > 0
            ? `Saved default positions into ${files.length} Lua file${files.length === 1 ? '' : 's'}.`
            : 'Addon Lua files already matched these positions.',
        files,
      });
    } catch (err) {
      setLiveError(err instanceof Error ? err.message : 'Failed to save Lua defaults.');
    } finally {
      setLiveSaving(false);
    }
  };

  const handleResetAllRecommended = () => {
    setSaveBanner(null);
    setLiveWidgets((prev) =>
      prev.map((w) => ({
        ...w,
        anchor: w.recommended.anchor,
        x: w.recommended.x,
        y: w.recommended.y,
      }))
    );
  };

  const handleLivePointerDown = (
    e: React.PointerEvent<HTMLButtonElement>,
    widget: LiveHudWidgetState
  ) => {
    setSelectedLiveId(widget.id);
    if (locked) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    const { pctX, pctY } = wowPointToCanvasPct(
      widget.anchor,
      widget.x,
      widget.y,
      widget.width,
      widget.height
    );
    liveDragRef.current = {
      id: widget.id,
      anchor: widget.anchor,
      width: widget.width,
      height: widget.height,
      startClientX: e.clientX,
      startClientY: e.clientY,
      origPctX: pctX,
      origPctY: pctY,
    };
  };

  const handleLivePointerMove = (e: React.PointerEvent<HTMLButtonElement>) => {
    const drag = liveDragRef.current;
    const stage = stageRef.current;
    if (!drag || !stage || locked) return;

    const rect = stage.getBoundingClientRect();
    const dxPct = ((e.clientX - drag.startClientX) / rect.width) * 100;
    const dyPct = ((e.clientY - drag.startClientY) / rect.height) * 100;

    const nextPctX = Math.max(4, Math.min(96, drag.origPctX + dxPct));
    const nextPctY = Math.max(5, Math.min(95, drag.origPctY + dyPct));

    let { x, y } = canvasPctToWowPoint(nextPctX, nextPctY, drag.anchor, drag.width, drag.height);
    if (snapToGrid) {
      x = Math.round(x / 4) * 4;
      y = Math.round(y / 4) * 4;
    }

    updateLiveWidget(drag.id, { x, y });
  };

  const handleLivePointerUp = () => {
    liveDragRef.current = null;
  };

  // --- Suite Blueprint Mode Logic (preserved) ---
  const enabledModuleSet = useMemo(
    () => new Set(modules.filter((m) => m.enabled).map((m) => m.id)),
    [modules]
  );

  const activeAuras = useMemo(
    () => auras.filter((a) => a.enabled).slice(0, 5),
    [auras]
  );

  const unitFramesMod = useMemo(
    () => modules.find((m) => m.id === 'unitFrames'),
    [modules]
  );
  const useClassColors = Boolean(unitFramesMod?.settings.classColors ?? true);

  const selectedFrame = useMemo(
    () => frames.find((f) => f.id === selectedFrameId) || frames[0],
    [frames, selectedFrameId]
  );

  useEffect(() => {
    if (!simulating) return;
    const interval = window.setInterval(() => {
      setCombat((prev) => {
        const t = prev.tick + 1;
        const bossHpPct = prev.bossHpPct <= 12 ? 98.5 : Number((prev.bossHpPct - 1.15).toFixed(1));
        const nextCast = (prev.bossCastPct + 14) % 100;
        const castSpells = ['Shadowflare Nova', 'Umbral Cleave', 'Shatter Soul'];
        const spellIdx = Math.floor(t / 7) % castSpells.length;

        const playerHpPct = Math.max(
          54,
          Math.min(100, Math.round(86 + Math.sin(t * 0.7) * 13))
        );
        const playerPowerPct = Math.max(
          20,
          Math.min(100, Math.round(62 + Math.cos(t * 0.9) * 34))
        );

        const partyHp = prev.partyHp.map((hp, i) => {
          const wave = Math.round(Math.sin(t * 0.6 + i * 1.4) * 9);
          return Math.max(48, Math.min(100, hp + wave > 100 ? 96 : Math.max(52, hp + wave)));
        });

        const dpsValues = prev.dpsValues
          .map((row, idx) => ({
            ...row,
            dps: Number(
              (row.dps + Math.sin(t * 0.8 + idx) * 28 + (idx === 0 ? 11 : 6)).toFixed(1)
            ),
          }))
          .sort((a, b) => b.dps - a.dps);

        const timerValues = prev.timerValues.map((tm, idx) => {
          const nextRem = tm.remaining - 0.3;
          return {
            ...tm,
            remaining: nextRem <= 0.3 ? 16 + idx * 7 : Number(nextRem.toFixed(1)),
          };
        });

        return {
          tick: t,
          playerHpPct,
          playerPowerPct,
          bossHpPct,
          bossCastPct: nextCast,
          bossCastName: castSpells[spellIdx],
          partyHp,
          dpsValues,
          timerValues,
        };
      });
    }, 300);

    return () => window.clearInterval(interval);
  }, [simulating]);

  const handleBlueprintPointerDown = (
    e: React.PointerEvent<HTMLButtonElement>,
    frame: HudFrameLayout
  ) => {
    setSelectedFrameId(frame.id);
    if (locked) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    blueprintDragRef.current = {
      id: frame.id,
      startX: e.clientX,
      startY: e.clientY,
      origX: frame.x,
      origY: frame.y,
    };
  };

  const handleBlueprintPointerMove = (e: React.PointerEvent<HTMLButtonElement>) => {
    const drag = blueprintDragRef.current;
    const stage = stageRef.current;
    if (!drag || !stage || locked) return;

    const rect = stage.getBoundingClientRect();
    const dxPct = ((e.clientX - drag.startX) / rect.width) * 100;
    const dyPct = ((e.clientY - drag.startY) / rect.height) * 100;

    let nextX = Math.max(6, Math.min(94, drag.origX + dxPct));
    let nextY = Math.max(8, Math.min(92, drag.origY + dyPct));

    if (snapToGrid) {
      nextX = Math.round(nextX / 2) * 2;
      nextY = Math.round(nextY / 2) * 2;
    } else {
      nextX = Number(nextX.toFixed(1));
      nextY = Number(nextY.toFixed(1));
    }

    onUpdateFrame(drag.id, { x: nextX, y: nextY });
  };

  const handleBlueprintPointerUp = () => {
    blueprintDragRef.current = null;
  };

  const renderLiveWidgetVisual = (widget: LiveHudWidgetState) => {
    const wPct = Math.max(10, Math.min(34, (widget.width / WOW_UI_WIDTH) * 100));
    const widthStyle = { width: `${Math.round(widget.width * 0.54)}px` };

    switch (widget.id) {
      case 'healbot':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0A101B]/95 border border-[#38BDF8]/55 p-1.5 shadow-lg text-left"
          >
            <div className="flex items-center justify-between text-[9px] font-semibold mb-1 px-0.5">
              <span className="text-[#38BDF8] truncate">HealBot + Decursive</span>
              <span className="text-[8px] font-mono text-[#94A3B8]">MUF · Cfg</span>
            </div>
            <div className="grid grid-cols-2 gap-1">
              {HEALBOT_PREVIEW_UNITS.map((u) => (
                <div
                  key={u.name}
                  className="relative h-4 rounded-[2px] bg-[#162032] overflow-hidden border border-white/10"
                >
                  <div
                    className="h-full"
                    style={{ width: `${u.hp}%`, backgroundColor: u.cls, opacity: 0.8 }}
                  />
                  <div className="absolute inset-0 px-1 flex items-center justify-between text-[8px] font-medium text-white [text-shadow:0_1px_2px_rgba(0,0,0,0.95)]">
                    <span className="truncate">{u.name}</span>
                    {u.deficit && <span className="font-mono text-[#FCA5A5]">{u.deficit}</span>}
                  </div>
                </div>
              ))}
            </div>
          </div>
        );

      case 'dbm_timers':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0A101B]/92 border border-[#38BDF8]/40 p-1.5 space-y-1 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#7DD3FC]">DBM Boss Timers</div>
            {[
              { lbl: 'Obsidian Slam', rem: '4.2s', pct: 32, clr: '#EF4444' },
              { lbl: 'Shadow Nova', rem: '11.8s', pct: 64, clr: '#38BDF8' },
              { lbl: 'Adds Spawn', rem: '22.0s', pct: 86, clr: '#3B82F6' },
            ].map((bar) => (
              <div key={bar.lbl} className="relative h-3.5 rounded-[2px] bg-[#162032] overflow-hidden">
                <div className="h-full" style={{ width: `${bar.pct}%`, backgroundColor: bar.clr, opacity: 0.72 }} />
                <div className="absolute inset-0 px-1 flex items-center justify-between text-[8px] text-white">
                  <span className="truncate">{bar.lbl}</span>
                  <span className="font-mono">{bar.rem}</span>
                </div>
              </div>
            ))}
          </div>
        );

      case 'dbm_huge':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#1D110A]/92 border border-[#F59E0B]/70 p-1.5 shadow-lg text-left"
          >
            <div className="relative h-4 rounded-[2px] bg-[#2D1A0E] overflow-hidden">
              <div className="h-full bg-[#F59E0B]/80 w-[78%]" />
              <div className="absolute inset-0 px-1.5 flex items-center justify-between text-[9px] font-semibold text-white">
                <span className="truncate">DBM HUGE: Flame Breath</span>
                <span className="font-mono">3.1s</span>
              </div>
            </div>
          </div>
        );

      case 'dbm_warn':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#220C10]/92 border border-[#F59E0B]/80 px-2 py-1.5 shadow-lg text-center"
          >
            <div className="text-[9px] font-bold tracking-wide text-[#FDE68A] truncate">
              !! INTERRUPT SHADOWFLARE NOW !!
            </div>
          </div>
        );

      case 'dbm_range':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#08150E]/92 border border-[#22C55E]/55 p-1.5 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#4ADE80]">Abstand (10m): 0</div>
            <div className="mt-1 text-[8px] text-[#BBF7D0]">[OK] Sicher!</div>
          </div>
        );

      case 'dbm_info':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0B1220]/92 border border-[#60A5FA]/50 p-1.5 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#93C5FD]">DBM Info Frame</div>
            <div className="mt-0.5 text-[8px] text-[#CBD5E1] font-mono">Stacks: 2 · Phase 2</div>
          </div>
        );

      case 'combat_meter':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0B101A]/94 border border-[#F43F5E]/45 p-1.5 space-y-1 shadow-lg text-left"
          >
            <div className="flex items-center justify-between text-[8px] font-semibold text-[#FDA4AF]">
              <span>Combat Meter</span>
              <span className="font-mono">DPS</span>
            </div>
            {INITIAL_COMBAT.dpsValues.slice(0, 3).map((r) => (
              <div key={r.name} className="relative h-3 rounded-[2px] bg-[#1A2233] overflow-hidden">
                <div
                  className="h-full"
                  style={{ width: `${(r.dps / 1900) * 100}%`, backgroundColor: r.classColor, opacity: 0.72 }}
                />
                <div className="absolute inset-0 px-1 flex items-center justify-between text-[8px] text-white">
                  <span className="truncate">{r.name}</span>
                  <span className="font-mono">{Math.round(r.dps)}</span>
                </div>
              </div>
            ))}
          </div>
        );

      case 'raid_markers':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0B101A]/94 border border-[#EAB308]/50 px-1.5 py-1 shadow-lg flex items-center justify-between gap-1"
          >
            <span className="text-[8px] font-semibold text-[#FDE047] truncate">Raid Markers</span>
            <div className="flex items-center gap-0.5">
              {['#F8FAFC', '#EF4444', '#38BDF8', '#22C55E', '#A855F7'].map((clr) => (
                <span
                  key={clr}
                  className="w-2.5 h-2.5 rounded-[2px] inline-block"
                  style={{ backgroundColor: clr }}
                />
              ))}
            </div>
          </div>
        );

      case 'raid_note':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0D1020]/92 border border-[#A78BFA]/50 p-1.5 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#C4B5FD]">Raid Note</div>
            <div className="mt-0.5 text-[8px] text-[#CBD5E1] leading-tight truncate">
              T1: Kaelen · Kick: Lyra
            </div>
          </div>
        );

      case 'cooldown_strip':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#09131C]/92 border border-[#2DD4BF]/45 p-1.5 space-y-1 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#5EEAD4]">Hive Cooldowns</div>
            <div className="h-3 rounded-[2px] bg-[#162736] px-1 flex items-center justify-between text-[8px] text-[#CCFBF1]">
              <span>Shield Wall</span>
              <span className="font-mono">RDY</span>
            </div>
            <div className="h-3 rounded-[2px] bg-[#162736] px-1 flex items-center justify-between text-[8px] text-[#CCFBF1]">
              <span>Innervate</span>
              <span className="font-mono">42s</span>
            </div>
          </div>
        );

      case 'compass_hud':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#09131F]/88 border border-[#38BDF8]/45 px-2 py-1.5 shadow-lg text-center"
          >
            <div className="text-[10px] font-bold text-[#38BDF8] leading-none">▲</div>
            <div className="mt-0.5 text-[8px] font-medium text-[#E2E8F0] truncate">
              Nav Arrow · 142 yd
            </div>
          </div>
        );

      case 'connoisseur_bar':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0B101A]/94 border border-[#FB923C]/55 p-1 shadow-lg"
          >
            <div className="grid grid-cols-6 gap-0.5">
              {['Ess', 'Trk', 'Buf', 'HP', 'MP', 'Vbd'].map((slot) => (
                <div
                  key={slot}
                  className="h-5 rounded-[2px] bg-[#182235] border border-white/10 flex items-center justify-center text-[7px] font-mono text-[#FDBA74]"
                >
                  {slot}
                </div>
              ))}
            </div>
          </div>
        );

      case 'xp_bar':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#0B101A]/94 border border-[#8B5CF6]/55 p-1 shadow-lg text-left"
          >
            <div className="h-2.5 w-full rounded-[2px] bg-[#1E1B3A] overflow-hidden">
              <div className="h-full w-[68%] bg-[#8B5CF6]" />
            </div>
            <div className="mt-0.5 flex items-center justify-between text-[7px] font-mono text-[#DDD6FE]">
              <span>XP 68.4%</span>
              <span>48.2k XP/h</span>
            </div>
          </div>
        );

      case 'loot_tracker':
        return (
          <div
            style={widthStyle}
            className="rounded bg-[#081410]/94 border border-[#4ADE80]/50 p-1.5 shadow-lg text-left"
          >
            <div className="text-[8px] font-semibold text-[#4ADE80]">Loot Tracker</div>
            <div className="mt-0.5 text-[8px] font-mono text-[#DCFCE7] truncate">
              +142g 40s · 18 Items
            </div>
          </div>
        );
    }

    return (
      <div
        style={{ width: `${wPct * 6}px` }}
        className="rounded bg-[#0B101A]/92 border border-white/20 px-2 py-1 text-[9px] text-white"
      >
        {widget.label}
      </div>
    );
  };

  const renderBlueprintFrameVisual = (frame: HudFrameLayout) => {
    switch (frame.id) {
      case 'player':
        return (
          <div className="w-[176px] rounded bg-[#0B0F17]/90 border border-white/20 p-1.5 shadow-lg text-left">
            <div className="flex items-center justify-between text-[10px] font-medium mb-1">
              <span className="text-[#F8FAFC] truncate">Kaelen · 80</span>
              <span className="font-mono tabular-nums text-[#E2E8F0]">
                {combat.playerHpPct}%
              </span>
            </div>
            <div className="h-3.5 w-full bg-[#1E293B] rounded-[2px] overflow-hidden">
              <div
                className="h-full transition-all duration-200"
                style={{
                  width: `${combat.playerHpPct}%`,
                  backgroundColor: useClassColors ? '#C69B6D' : '#22C55E',
                }}
              />
            </div>
            <div className="mt-1 h-1.5 w-full bg-[#1E293B] rounded-[2px] overflow-hidden">
              <div
                className="h-full bg-[#D97706] transition-all duration-200"
                style={{ width: `${combat.playerPowerPct}%` }}
              />
            </div>
          </div>
        );

      case 'target':
        return (
          <div className="w-[184px] rounded bg-[#0B0F17]/90 border border-white/20 p-1.5 shadow-lg text-left">
            <div className="flex items-center justify-between text-[10px] font-medium mb-1">
              <span className="text-[#F8FAFC] truncate">Lord Malvok [Boss]</span>
              <span className="font-mono tabular-nums text-[#FCA5A5]">
                {combat.bossHpPct.toFixed(1)}%
              </span>
            </div>
            <div className="h-3.5 w-full bg-[#1E293B] rounded-[2px] overflow-hidden">
              <div
                className="h-full bg-[#DC2626] transition-all duration-200"
                style={{ width: `${combat.bossHpPct}%` }}
              />
            </div>
            <div className="mt-1.5 space-y-0.5">
              <div className="flex justify-between text-[9px] text-[#FDE68A]">
                <span className="truncate">{combat.bossCastName}</span>
                <span className="font-mono tabular-nums">Kick</span>
              </div>
              <div className="h-1.5 w-full bg-[#1E293B] rounded-[2px] overflow-hidden border border-[#D9A441]/60">
                <div
                  className="h-full bg-[#D9A441] transition-all duration-200"
                  style={{ width: `${combat.bossCastPct}%` }}
                />
              </div>
            </div>
          </div>
        );

      case 'party': {
        const names = ['Aurelia', 'Kaelen', 'Lyra', 'Thorn', 'Vexia'];
        const colors = ['#F48CBA', '#C69B6D', '#3FC7EB', '#FF7C0A', '#8788EE'];
        return (
          <div className="w-[126px] rounded bg-[#0B0F17]/88 border border-white/15 p-1.5 space-y-1 shadow-lg text-left">
            <div className="text-[9px] text-[#94A3B8] font-medium px-0.5">Party (5)</div>
            {names.map((name, i) => (
              <div
                key={name}
                className="relative h-4 w-full bg-[#1E293B] rounded-[2px] overflow-hidden"
              >
                <div
                  className="h-full transition-all duration-200"
                  style={{
                    width: `${combat.partyHp[i]}%`,
                    backgroundColor: useClassColors ? colors[i] : '#22C55E',
                    opacity: 0.85,
                  }}
                />
                <div className="absolute inset-0 px-1.5 flex items-center justify-between text-[9px] font-medium text-white [text-shadow:0_1px_2px_rgba(0,0,0,0.95)]">
                  <span className="truncate font-semibold">{name}</span>
                  <span className="font-mono tabular-nums font-semibold">
                    {combat.partyHp[i]}%
                  </span>
                </div>
              </div>
            ))}
          </div>
        );
      }

      case 'actionBars':
        return (
          <div className="rounded bg-[#0B0F17]/90 border border-white/15 p-1.5 shadow-lg">
            <div className="grid grid-cols-12 gap-1">
              {ACTION_KEYS.map((key, idx) => (
                <div
                  key={key}
                  className={`relative w-6 h-6 rounded-[3px] border text-[8px] font-mono flex items-start justify-end p-0.5 ${
                    simulating && idx === combat.tick % 6
                      ? 'border-[#D9A441] bg-[#D9A441]/25 text-[#FDE68A]'
                      : 'border-white/15 bg-[#161F30] text-[#94A3B8]'
                  }`}
                >
                  {key}
                </div>
              ))}
            </div>
          </div>
        );

      case 'auras':
        return (
          <div className="flex items-center gap-1.5 px-2 py-1.5 rounded bg-[#0B0F17]/80 border border-white/15 shadow-lg">
            {activeAuras.length === 0 ? (
              <span className="text-[10px] text-[#94A3B8] px-1">No Active Auras</span>
            ) : (
              activeAuras.map((aura, idx) => {
                const cd = Math.max(1, 18 - ((combat.tick + idx * 3) % 16));
                return (
                  <div
                    key={aura.id}
                    className="w-8 h-8 rounded-[4px] border flex flex-col items-center justify-center bg-[#141C2B] text-center"
                    style={{ borderColor: aura.accentHex }}
                    title={aura.name}
                  >
                    <span className="text-[8px] font-semibold text-[#F8FAFC] leading-none truncate max-w-[28px]">
                      {aura.name.slice(0, 3)}
                    </span>
                    <span className="text-[9px] font-mono tabular-nums text-[#D9A441] mt-0.5">
                      {simulating ? `${cd}s` : 'RDY'}
                    </span>
                  </div>
                );
              })
            )}
          </div>
        );

      case 'bossTimers':
        return (
          <div className="w-[154px] rounded bg-[#0B0F17]/88 border border-white/15 p-1.5 space-y-1 shadow-lg text-left">
            <div className="text-[9px] text-[#94A3B8] font-medium">Encounter Timers</div>
            {combat.timerValues.map((tm) => {
              const urgent = tm.remaining <= 5;
              const pct = Math.min(100, (tm.remaining / 25) * 100);
              return (
                <div
                  key={tm.label}
                  className="relative h-4 rounded-[2px] bg-[#1E293B] overflow-hidden"
                >
                  <div
                    className={`h-full transition-all duration-200 ${
                      urgent ? 'bg-[#DC2626]/80' : 'bg-[#334155]'
                    }`}
                    style={{ width: `${pct}%` }}
                  />
                  <div className="absolute inset-0 px-1.5 flex items-center justify-between text-[9px] text-[#F8FAFC]">
                    <span className="truncate">{tm.label}</span>
                    <span className="font-mono tabular-nums">{tm.remaining.toFixed(1)}s</span>
                  </div>
                </div>
              );
            })}
          </div>
        );

      case 'combatMeter': {
        const maxDps = combat.dpsValues[0]?.dps || 1;
        return (
          <div className="w-[158px] rounded bg-[#0B0F17]/88 border border-white/15 p-1.5 space-y-1 shadow-lg text-left">
            <div className="flex items-center justify-between text-[9px] text-[#94A3B8]">
              <span>Damage Done</span>
              <span className="font-mono">DPS (k)</span>
            </div>
            {combat.dpsValues.slice(0, 4).map((row) => (
              <div
                key={row.name}
                className="relative h-3.5 rounded-[2px] bg-[#1B2435] overflow-hidden"
              >
                <div
                  className="h-full transition-all duration-200"
                  style={{
                    width: `${(row.dps / maxDps) * 100}%`,
                    backgroundColor: row.classColor,
                    opacity: 0.72,
                  }}
                />
                <div className="absolute inset-0 px-1.5 flex items-center justify-between text-[9px] text-[#F8FAFC] [text-shadow:0_1px_2px_rgba(0,0,0,0.85)]">
                  <span className="truncate font-medium">{row.name}</span>
                  <span className="font-mono tabular-nums">{row.dps.toFixed(1)}k</span>
                </div>
              </div>
            ))}
          </div>
        );
      }

      case 'minimap':
        return (
          <div className="w-[106px] rounded bg-[#0B0F17]/92 border border-white/20 p-1.5 shadow-lg">
            <div className="relative h-[68px] w-full rounded-[2px] bg-gradient-to-br from-[#1B283A] via-[#131C2B] to-[#0E1520] overflow-hidden flex items-center justify-center">
              <div className="w-10 h-10 rounded-full border border-white/10" />
              <div className="w-2 h-2 bg-[#D9A441] rotate-45 absolute" />
            </div>
            <div className="mt-1 flex items-center justify-between gap-1 text-[8px] font-mono tabular-nums text-[#CBD5E1] px-0.5 whitespace-nowrap">
              <span>Citadel</span>
              <span>48.2, 61.9</span>
            </div>
          </div>
        );

      case 'chat':
        return (
          <div className="w-[186px] rounded bg-[#0B0F17]/85 border border-white/15 p-2 space-y-0.5 shadow-lg text-left text-[9px] leading-tight">
            <div className="text-[#94A3B8] font-mono">
              [20:14] <span className="text-[#D9A441]">Pluribus</span> loaded.
            </div>
            <div className="text-[#CBD5E1] truncate">
              <span className="text-[#F48CBA]">[Party] Aurelia:</span> Ready check!
            </div>
            <div className="text-[#CBD5E1] truncate">
              <span className="text-[#3FC7EB]">[Party] Lyra:</span> Lust on pull.
            </div>
          </div>
        );
    }
  };

  const selectedInCenter = selectedLiveWidget
    ? overlapsCenterSafeZone(
        selectedLiveWidget.anchor,
        selectedLiveWidget.x,
        selectedLiveWidget.y,
        selectedLiveWidget.width,
        selectedLiveWidget.height
      )
    : false;

  const selectedLuaPreview = selectedLiveWidget
    ? selectedLiveWidget.id === 'healbot'
      ? `point = { "${selectedLiveWidget.anchor}", ${selectedLiveWidget.x}, ${selectedLiveWidget.y} }`
      : `SetPoint("${selectedLiveWidget.anchor}", UIParent, "${selectedLiveWidget.anchor}", ${selectedLiveWidget.x}, ${selectedLiveWidget.y})`
    : '';

  return (
    <div className="space-y-5">
      {/* Studio Action Toolbar */}
      <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4 pb-4 border-b border-white/[0.08]">
        <div>
          <div className="flex flex-wrap items-center gap-3">
            <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
              Interactive HUD Layout Studio
            </h1>
            <div
              role="tablist"
              aria-label="HUD Studio Mode"
              className="inline-flex items-center rounded-lg bg-[#111827] border border-white/[0.1] p-0.5"
            >
              <button
                type="button"
                role="tab"
                aria-selected={studioMode === 'live-lua'}
                onClick={() => setStudioMode('live-lua')}
                className={`inline-flex items-center gap-1.5 px-2.5 py-1 rounded-md text-xs font-medium transition-colors ${
                  studioMode === 'live-lua'
                    ? 'bg-[#D9A441] text-[#0B0F17]'
                    : 'text-[#94A3B8] hover:text-[#F8FAFC]'
                }`}
              >
                <FileCode2 className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Live Addon Defaults (Lua)</span>
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={studioMode === 'suite-blueprint'}
                onClick={() => setStudioMode('suite-blueprint')}
                className={`inline-flex items-center gap-1.5 px-2.5 py-1 rounded-md text-xs font-medium transition-colors ${
                  studioMode === 'suite-blueprint'
                    ? 'bg-[#D9A441] text-[#0B0F17]'
                    : 'text-[#94A3B8] hover:text-[#F8FAFC]'
                }`}
              >
                <Layers className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Suite Blueprint</span>
              </button>
            </div>
          </div>
          <p className="mt-1.5 text-sm text-[#94A3B8]">
            {studioMode === 'live-lua'
              ? 'Drag HealBot, DBM, Combat Meter, and other Pluribus overlays to edit their real first-startup positions directly in the addon Lua files.'
              : 'Drag unlocked frames directly on the raid viewport or fine-tune anchors and scale for generated Core/Config.lua.'}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 shrink-0">
          {studioMode === 'live-lua' ? (
            <>
              <button
                type="button"
                data-testid="save-lua-defaults-btn"
                disabled={dirtyLiveWidgets.length === 0 || liveSaving || !devWriteEnabled}
                onClick={() => void handleSaveToLua()}
                className={`inline-flex items-center gap-2 px-3.5 py-2 rounded-lg text-xs font-semibold transition-colors whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                  dirtyLiveWidgets.length > 0 && devWriteEnabled
                    ? 'bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17]'
                    : 'bg-[#1E293B] text-[#64748B] cursor-not-allowed'
                }`}
              >
                <Save className="w-3.5 h-3.5" aria-hidden="true" />
                <span>
                  {liveSaving
                    ? 'Saving to Lua...'
                    : dirtyLiveWidgets.length > 0
                      ? `Save to Addon Lua (${dirtyLiveWidgets.length})`
                      : 'Saved in Lua'}
                </span>
              </button>

              <button
                type="button"
                onClick={() => setShowSafeZone((v) => !v)}
                aria-pressed={showSafeZone}
                className={`inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium border transition-colors whitespace-nowrap shrink-0 ${
                  showSafeZone
                    ? 'bg-[#172033] border-[#D9A441]/50 text-[#F4E1B6]'
                    : 'bg-[#111827] border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2]'
                }`}
              >
                <Crosshair className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Center Safe Zone</span>
              </button>

              <button
                type="button"
                onClick={() => setSnapToGrid((g) => !g)}
                aria-pressed={snapToGrid}
                className={`inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium border transition-colors whitespace-nowrap shrink-0 ${
                  snapToGrid
                    ? 'bg-[#172033] border-[#D9A441]/50 text-[#F4E1B6]'
                    : 'bg-[#111827] border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2]'
                }`}
              >
                <Grid3X3 className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Snap 4px</span>
              </button>

              <button
                type="button"
                onClick={() => setLocked((l) => !l)}
                aria-pressed={locked}
                className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2] transition-colors whitespace-nowrap shrink-0"
              >
                {locked ? (
                  <>
                    <Lock className="w-3.5 h-3.5 text-[#D9A441]" aria-hidden="true" />
                    <span>Locked</span>
                  </>
                ) : (
                  <>
                    <Unlock className="w-3.5 h-3.5" aria-hidden="true" />
                    <span>Unlocked</span>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={handleResetAllRecommended}
                className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2] transition-colors whitespace-nowrap shrink-0"
              >
                <RotateCcw className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Recommended</span>
              </button>

              <button
                type="button"
                onClick={() => void fetchLiveHudDefaults()}
                title="Reload current positions from Pluribus Lua files"
                className="inline-flex items-center gap-1.5 px-2.5 py-2 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2] transition-colors whitespace-nowrap shrink-0"
              >
                <RefreshCw className={`w-3.5 h-3.5 ${liveLoading ? 'animate-spin' : ''}`} aria-hidden="true" />
              </button>
            </>
          ) : (
            <>
              <button
                type="button"
                onClick={() => setSimulating((s) => !s)}
                aria-pressed={simulating}
                className={`inline-flex items-center gap-2 px-3.5 py-2 rounded-lg text-xs font-semibold transition-colors whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                  simulating
                    ? 'bg-[#DC2626] hover:bg-[#EF4444] text-white'
                    : 'bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17]'
                }`}
              >
                {simulating ? (
                  <>
                    <Square className="w-3.5 h-3.5" aria-hidden="true" />
                    <span>Stop Combat</span>
                  </>
                ) : (
                  <>
                    <Play className="w-3.5 h-3.5" aria-hidden="true" />
                    <span>Simulate Combat</span>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={() => setSnapToGrid((g) => !g)}
                aria-pressed={snapToGrid}
                className={`inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium border transition-colors whitespace-nowrap shrink-0 ${
                  snapToGrid
                    ? 'bg-[#172033] border-[#D9A441]/50 text-[#F4E1B6]'
                    : 'bg-[#111827] border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2]'
                }`}
              >
                <Grid3X3 className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Snap Grid</span>
              </button>

              <button
                type="button"
                onClick={() => setLocked((l) => !l)}
                aria-pressed={locked}
                className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2] transition-colors whitespace-nowrap shrink-0"
              >
                {locked ? (
                  <>
                    <Lock className="w-3.5 h-3.5 text-[#D9A441]" aria-hidden="true" />
                    <span>Locked</span>
                  </>
                ) : (
                  <>
                    <Unlock className="w-3.5 h-3.5" aria-hidden="true" />
                    <span>Unlocked</span>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={onResetLayout}
                className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-white/[0.2] transition-colors whitespace-nowrap shrink-0"
              >
                <RotateCcw className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Reset Layout</span>
              </button>
            </>
          )}
        </div>
      </div>

      {/* Save Feedback & Error Banners */}
      {studioMode === 'live-lua' && liveError && (
        <div
          role="alert"
          className="rounded-lg border border-red-500/35 bg-red-950/40 px-4 py-2.5 text-xs text-red-200 flex items-center gap-2"
        >
          <AlertTriangle className="w-4 h-4 shrink-0 text-red-400" aria-hidden="true" />
          <span>{liveError}</span>
        </div>
      )}

      {studioMode === 'live-lua' && saveBanner && (
        <div
          data-testid="hud-save-banner"
          className="rounded-lg border border-emerald-500/35 bg-emerald-950/35 px-4 py-2.5 text-xs text-emerald-200 flex flex-wrap items-center justify-between gap-2"
        >
          <div className="flex items-center gap-2">
            <CheckCircle2 className="w-4 h-4 shrink-0 text-emerald-400" aria-hidden="true" />
            <span className="font-medium">{saveBanner.message}</span>
          </div>
          {saveBanner.files.length > 0 && (
            <span className="font-mono text-[11px] text-emerald-300/90">
              {saveBanner.files.join(', ')}
            </span>
          )}
        </div>
      )}

      {/* Category Filter Bar for Live Addon Mode */}
      {studioMode === 'live-lua' && (
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-1.5">
            {CATEGORY_FILTERS.map((cat) => {
              const count =
                cat === 'All'
                  ? liveWidgets.length
                  : liveWidgets.filter((w) => w.category === cat).length;
              const active = categoryFilter === cat;
              return (
                <button
                  key={cat}
                  type="button"
                  onClick={() => setCategoryFilter(cat)}
                  className={`px-3 py-1.5 rounded-lg text-xs font-medium border transition-colors ${
                    active
                      ? 'bg-[#172033] border-[#D9A441]/60 text-[#F4E1B6]'
                      : 'bg-[#111827] border-white/[0.08] text-[#94A3B8] hover:text-[#E2E8F0]'
                  }`}
                >
                  {cat} ({count})
                </button>
              );
            })}
          </div>
          <span className="text-xs text-[#94A3B8]">
            WoW UIParent reference: {WOW_UI_WIDTH} × {WOW_UI_HEIGHT} (16:9)
          </span>
        </div>
      )}

      {/* Main 16:9 Canvas + Frame Inspector */}
      <div className="grid grid-cols-1 xl:grid-cols-12 gap-6 items-start">
        <div className="xl:col-span-8 space-y-3">
          <div
            ref={stageRef}
            data-testid="hud-stage"
            data-mode={studioMode}
            data-simulating={simulating ? 'true' : 'false'}
            className="relative w-full aspect-video rounded-xl overflow-hidden border border-white/[0.12] bg-[#090D14] select-none"
          >
            {!backdropFailed ? (
              <img
                src={HUD_BACKDROP_SRC}
                alt="World of Warcraft fantasy raid citadel chamber viewport backdrop"
                referrerPolicy="no-referrer"
                onError={() => setBackdropFailed(true)}
                className="absolute inset-0 w-full h-full object-cover pointer-events-none"
              />
            ) : (
              <div className="absolute inset-0 bg-gradient-to-b from-[#172133] via-[#0F1623] to-[#080B12] pointer-events-none" />
            )}

            {/* Subtle readability scrim */}
            <div className="absolute inset-0 bg-[#0B0F17]/40 pointer-events-none" />

            {/* Alignment Grid & Center Guides */}
            {snapToGrid && !locked && (
              <div
                aria-hidden="true"
                className="absolute inset-0 pointer-events-none opacity-25"
                style={{
                  backgroundImage:
                    'linear-gradient(to right, rgba(255,255,255,0.12) 1px, transparent 1px), linear-gradient(to bottom, rgba(255,255,255,0.12) 1px, transparent 1px)',
                  backgroundSize: '4% 6.66%',
                }}
              >
                <div className="absolute left-1/2 top-0 bottom-0 w-px bg-[#D9A441]/60" />
                <div className="absolute top-1/2 left-0 right-0 h-px bg-[#D9A441]/60" />
              </div>
            )}

            {/* Center Character Safe Zone Guide */}
            {studioMode === 'live-lua' && showSafeZone && (
              <div
                aria-hidden="true"
                className="absolute left-[36%] top-[35%] w-[28%] h-[30%] rounded-lg border border-dashed border-[#D9A441]/55 bg-[#D9A441]/[0.05] pointer-events-none flex flex-col items-center justify-center text-center px-2"
              >
                <span className="text-[10px] font-semibold tracking-wide uppercase text-[#F4E1B6]/80">
                  Character Center
                </span>
                <span className="text-[9px] text-[#CBD5E1]/70">
                  Keep clear on first startup
                </span>
              </div>
            )}

            {/* Live Addon Lua Widgets */}
            {studioMode === 'live-lua' &&
              visibleLiveWidgets.map((widget) => {
                const { pctX, pctY } = wowPointToCanvasPct(
                  widget.anchor,
                  widget.x,
                  widget.y,
                  widget.width,
                  widget.height
                );
                const isSelected = selectedLiveWidget?.id === widget.id;
                const isDirty = dirtyLiveWidgets.some((d) => d.id === widget.id);
                const inCenter = overlapsCenterSafeZone(
                  widget.anchor,
                  widget.x,
                  widget.y,
                  widget.width,
                  widget.height
                );

                return (
                  <button
                    key={widget.id}
                    type="button"
                    data-testid={`live-hud-widget-${widget.id}`}
                    aria-label={`Select ${widget.label}`}
                    onPointerDown={(e) => handleLivePointerDown(e, widget)}
                    onPointerMove={handleLivePointerMove}
                    onPointerUp={handleLivePointerUp}
                    style={{
                      left: `${pctX}%`,
                      top: `${pctY}%`,
                      transform: 'translate(-50%, -50%)',
                    }}
                    className={`absolute rounded p-0.5 transition-shadow focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                      locked ? 'cursor-pointer' : 'cursor-grab active:cursor-grabbing'
                    } ${
                      isSelected
                        ? inCenter
                          ? 'ring-2 ring-amber-400 z-30'
                          : 'ring-2 ring-[#D9A441] z-30'
                        : isDirty
                          ? 'ring-1 ring-[#38BDF8]/80 z-20'
                          : 'hover:ring-1 hover:ring-white/40 z-10'
                    }`}
                  >
                    {renderLiveWidgetVisual(widget)}
                  </button>
                );
              })}

            {/* Suite Blueprint Frames */}
            {studioMode === 'suite-blueprint' &&
              frames.map((frame) => {
                const moduleActive = enabledModuleSet.has(frame.moduleId);
                if (!moduleActive || !frame.visible) return null;
                const isSelected = selectedFrame?.id === frame.id;

                return (
                  <button
                    key={frame.id}
                    type="button"
                    aria-label={`Select ${frame.label}`}
                    onPointerDown={(e) => handleBlueprintPointerDown(e, frame)}
                    onPointerMove={handleBlueprintPointerMove}
                    onPointerUp={handleBlueprintPointerUp}
                    style={{
                      left: `${frame.x}%`,
                      top: `${frame.y}%`,
                      opacity: frame.opacity,
                      transform: `translate(-50%, -50%) scale(${frame.scale})`,
                    }}
                    className={`absolute rounded p-0.5 transition-shadow focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441] ${
                      locked ? 'cursor-pointer' : 'cursor-grab active:cursor-grabbing'
                    } ${
                      isSelected
                        ? 'ring-2 ring-[#D9A441] z-20'
                        : 'hover:ring-1 hover:ring-white/40 z-10'
                    }`}
                  >
                    {renderBlueprintFrameVisual(frame)}
                  </button>
                );
              })}
          </div>

          <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-[#94A3B8]">
            {studioMode === 'live-lua' ? (
              <>
                <span>
                  Showing {visibleLiveWidgets.length} of {liveWidgets.length} Pluribus addon overlays ·{' '}
                  {dirtyLiveWidgets.length > 0
                    ? `${dirtyLiveWidgets.length} unsaved change${dirtyLiveWidgets.length === 1 ? '' : 's'}`
                    : 'Synced with Lua source'}
                </span>
                <span className="font-mono tabular-nums">
                  {selectedLiveWidget
                    ? `${selectedLiveWidget.label}: ${selectedLiveWidget.anchor} (${selectedLiveWidget.x}, ${selectedLiveWidget.y})`
                    : 'Loading...'}
                </span>
              </>
            ) : (
              <>
                <span>
                  Viewport Preview: 1920 × 1080 scaled ·{' '}
                  {simulating ? 'Live Combat Encounter Active' : 'Idle Preview'}
                </span>
                <span className="font-mono tabular-nums">
                  Boss HP: {combat.bossHpPct.toFixed(1)}% · Player HP: {combat.playerHpPct}%
                </span>
              </>
            )}
          </div>
        </div>

        {/* Right Inspector Panel */}
        <div className="xl:col-span-4 rounded-xl border border-white/[0.08] bg-[#111827] p-5 space-y-4">
          {studioMode === 'live-lua' ? (
            selectedLiveWidget ? (
              <>
                <div className="space-y-2 pb-4 border-b border-white/[0.08]">
                  <div className="flex items-center justify-between gap-2">
                    <label htmlFor="live-hud-select" className="block text-xs text-[#94A3B8]">
                      Addon HUD Overlay
                    </label>
                    <button
                      type="button"
                      onClick={() => {
                        setHiddenLiveIds((prev) => {
                          const next = new Set(prev);
                          if (next.has(selectedLiveWidget.id)) {
                            next.delete(selectedLiveWidget.id);
                          } else {
                            next.add(selectedLiveWidget.id);
                          }
                          return next;
                        });
                      }}
                      className="inline-flex items-center gap-1 text-[11px] text-[#94A3B8] hover:text-[#F8FAFC]"
                    >
                      {hiddenLiveIds.has(selectedLiveWidget.id) ? (
                        <>
                          <EyeOff className="w-3.5 h-3.5" aria-hidden="true" />
                          <span>Hidden</span>
                        </>
                      ) : (
                        <>
                          <Eye className="w-3.5 h-3.5" aria-hidden="true" />
                          <span>Visible</span>
                        </>
                      )}
                    </button>
                  </div>
                  <select
                    id="live-hud-select"
                    data-testid="live-hud-select"
                    value={selectedLiveWidget.id}
                    onChange={(e) => setSelectedLiveId(e.target.value as LiveHudWidgetId)}
                    className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm font-medium text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                  >
                    {liveWidgets.map((w) => {
                      const dirty = dirtyLiveWidgets.some((d) => d.id === w.id);
                      return (
                        <option key={w.id} value={w.id}>
                          {w.label} ({w.addon}){dirty ? ' • Modified' : ''}
                        </option>
                      );
                    })}
                  </select>
                  <p className="text-xs text-[#94A3B8] leading-relaxed">
                    {selectedLiveWidget.description}
                  </p>
                  <div className="text-[11px] font-mono text-[#7DD3FC] truncate">
                    {selectedLiveWidget.filePath}
                  </div>
                </div>

                {/* Center Overlap Warning */}
                {selectedInCenter && (
                  <div className="rounded-lg border border-amber-500/40 bg-amber-950/35 px-3 py-2 text-xs text-amber-200 flex items-start gap-2">
                    <AlertTriangle className="w-4 h-4 shrink-0 text-amber-400 mt-0.5" aria-hidden="true" />
                    <span>
                      This position overlaps the center of the screen on first startup. Drag it or pick a side preset below.
                    </span>
                  </div>
                )}

                {/* WoW Anchor Point */}
                <div className="space-y-1.5">
                  <label htmlFor="live-hud-anchor" className="block text-xs text-[#CBD5E1]">
                    WoW UIParent Anchor
                  </label>
                  <select
                    id="live-hud-anchor"
                    data-testid="live-hud-anchor"
                    value={selectedLiveWidget.anchor}
                    onChange={(e) => {
                      const nextAnchor = e.target.value as WowAnchorPoint;
                      const converted = reanchorWowPosition(
                        selectedLiveWidget.anchor,
                        selectedLiveWidget.x,
                        selectedLiveWidget.y,
                        nextAnchor,
                        selectedLiveWidget.width,
                        selectedLiveWidget.height
                      );
                      updateLiveWidget(selectedLiveWidget.id, converted);
                    }}
                    className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs font-mono text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                  >
                    {WOW_ANCHOR_POINTS.map((pt) => (
                      <option key={pt} value={pt}>
                        {pt}
                      </option>
                    ))}
                  </select>
                </div>

                {/* Numeric X / Y Inputs + Sliders */}
                <div className="grid grid-cols-2 gap-3">
                  <div className="space-y-1.5">
                    <label htmlFor="live-hud-x" className="block text-xs text-[#CBD5E1]">
                      Offset X (px)
                    </label>
                    <input
                      id="live-hud-x"
                      data-testid="live-hud-x"
                      type="number"
                      min={-1200}
                      max={1200}
                      step={4}
                      value={selectedLiveWidget.x}
                      onChange={(e) =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          x: Number(e.target.value),
                        })
                      }
                      className="w-full px-2.5 py-1.5 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs font-mono tabular-nums text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                    />
                  </div>
                  <div className="space-y-1.5">
                    <label htmlFor="live-hud-y" className="block text-xs text-[#CBD5E1]">
                      Offset Y (px)
                    </label>
                    <input
                      id="live-hud-y"
                      data-testid="live-hud-y"
                      type="number"
                      min={-800}
                      max={800}
                      step={4}
                      value={selectedLiveWidget.y}
                      onChange={(e) =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          y: Number(e.target.value),
                        })
                      }
                      className="w-full px-2.5 py-1.5 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs font-mono tabular-nums text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                    />
                  </div>
                </div>

                {/* Quick Side-Dock Presets */}
                <div className="space-y-1.5">
                  <div className="text-xs text-[#CBD5E1]">Quick First-Startup Presets</div>
                  <div className="grid grid-cols-2 gap-1.5">
                    <button
                      type="button"
                      onClick={() =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          anchor: 'BOTTOMLEFT',
                          x: 24,
                          y: 210,
                        })
                      }
                      className="px-2.5 py-1.5 rounded-md bg-[#0E1420] border border-white/[0.1] hover:border-[#D9A441]/50 text-[11px] text-[#CBD5E1] text-left transition-colors whitespace-nowrap truncate"
                    >
                      Bottom-Left (Chat)
                    </button>
                    <button
                      type="button"
                      onClick={() =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          anchor: 'LEFT',
                          x: 24,
                          y: -40,
                        })
                      }
                      className="px-2.5 py-1.5 rounded-md bg-[#0E1420] border border-white/[0.1] hover:border-[#D9A441]/50 text-[11px] text-[#CBD5E1] text-left transition-colors"
                    >
                      Left Raid Column
                    </button>
                    <button
                      type="button"
                      onClick={() =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          anchor: 'BOTTOMRIGHT',
                          x: -24,
                          y: 24,
                        })
                      }
                      className="px-2.5 py-1.5 rounded-md bg-[#0E1420] border border-white/[0.1] hover:border-[#D9A441]/50 text-[11px] text-[#CBD5E1] text-left transition-colors"
                    >
                      Bottom-Right Corner
                    </button>
                    <button
                      type="button"
                      onClick={() =>
                        updateLiveWidget(selectedLiveWidget.id, {
                          anchor: selectedLiveWidget.recommended.anchor,
                          x: selectedLiveWidget.recommended.x,
                          y: selectedLiveWidget.recommended.y,
                        })
                      }
                      className="px-2.5 py-1.5 rounded-md bg-[#0E1420] border border-[#D9A441]/30 hover:border-[#D9A441]/70 text-[11px] text-[#F4E1B6] text-left transition-colors"
                    >
                      Recommended Default
                    </button>
                  </div>
                </div>

                {/* Live Lua Preview */}
                <div className="space-y-1.5 pt-2 border-t border-white/[0.08]">
                  <div className="text-[11px] text-[#94A3B8]">Lua Startup Anchor</div>
                  <pre className="rounded-lg bg-[#0A0F1A] border border-white/[0.08] px-3 py-2 text-[11px] font-mono text-[#E2E8F0] overflow-x-auto">
                    {selectedLuaPreview}
                  </pre>
                  <p className="text-[11px] text-[#64748B] leading-relaxed">
                    Applies on first startup or after resetting saved window positions in-game.
                  </p>
                </div>
              </>
            ) : (
              <div className="text-xs text-[#94A3B8]">Loading Pluribus Lua defaults...</div>
            )
          ) : (
            <>
              <div className="space-y-2 pb-4 border-b border-white/[0.08]">
                <label htmlFor="hud-frame-select" className="block text-xs text-[#94A3B8]">
                  Active Frame
                </label>
                <select
                  id="hud-frame-select"
                  value={selectedFrame.id}
                  onChange={(e) => setSelectedFrameId(e.target.value as HudFrameId)}
                  className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm font-medium text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                >
                  {frames.map((f) => (
                    <option key={f.id} value={f.id}>
                      {f.label} {!enabledModuleSet.has(f.moduleId) ? '(Module Disabled)' : ''}
                    </option>
                  ))}
                </select>
              </div>

              {!enabledModuleSet.has(selectedFrame.moduleId) ? (
                <p className="text-xs text-[#94A3B8] leading-relaxed">
                  The parent module for{' '}
                  <strong className="text-[#E2E8F0]">{selectedFrame.label}</strong> is currently
                  disabled in Modules. Enable it to render this frame on the viewport.
                </p>
              ) : (
                <div className="space-y-4">
                  <div className="space-y-1.5">
                    <div className="flex items-center justify-between text-xs">
                      <label htmlFor="hud-x-offset" className="text-[#CBD5E1]">
                        Horizontal X
                      </label>
                      <span className="font-mono tabular-nums text-[#D9A441]">
                        {Math.round((selectedFrame.x - 50) * 19.2)} px
                      </span>
                    </div>
                    <input
                      id="hud-x-offset"
                      type="range"
                      min={6}
                      max={94}
                      step={1}
                      value={selectedFrame.x}
                      onChange={(e) =>
                        onUpdateFrame(selectedFrame.id, { x: Number(e.target.value) })
                      }
                      className="w-full accent-[#D9A441]"
                    />
                  </div>

                  <div className="space-y-1.5">
                    <div className="flex items-center justify-between text-xs">
                      <label htmlFor="hud-y-offset" className="text-[#CBD5E1]">
                        Vertical Y
                      </label>
                      <span className="font-mono tabular-nums text-[#D9A441]">
                        {Math.round((50 - selectedFrame.y) * 10.8)} px
                      </span>
                    </div>
                    <input
                      id="hud-y-offset"
                      type="range"
                      min={8}
                      max={92}
                      step={1}
                      value={selectedFrame.y}
                      onChange={(e) =>
                        onUpdateFrame(selectedFrame.id, { y: Number(e.target.value) })
                      }
                      className="w-full accent-[#D9A441]"
                    />
                  </div>

                  <div className="space-y-1.5">
                    <div className="flex items-center justify-between text-xs">
                      <label htmlFor="hud-scale" className="text-[#CBD5E1]">
                        Frame Scale
                      </label>
                      <span className="font-mono tabular-nums text-[#D9A441]">
                        {selectedFrame.scale.toFixed(2)}x
                      </span>
                    </div>
                    <input
                      id="hud-scale"
                      type="range"
                      min={0.6}
                      max={1.4}
                      step={0.05}
                      value={selectedFrame.scale}
                      onChange={(e) =>
                        onUpdateFrame(selectedFrame.id, {
                          scale: Number(e.target.value),
                        })
                      }
                      className="w-full accent-[#D9A441]"
                    />
                  </div>

                  <div className="space-y-1.5">
                    <div className="flex items-center justify-between text-xs">
                      <label htmlFor="hud-opacity" className="text-[#CBD5E1]">
                        Opacity
                      </label>
                      <span className="font-mono tabular-nums text-[#D9A441]">
                        {Math.round(selectedFrame.opacity * 100)}%
                      </span>
                    </div>
                    <input
                      id="hud-opacity"
                      type="range"
                      min={0.3}
                      max={1}
                      step={0.05}
                      value={selectedFrame.opacity}
                      onChange={(e) =>
                        onUpdateFrame(selectedFrame.id, {
                          opacity: Number(e.target.value),
                        })
                      }
                      className="w-full accent-[#D9A441]"
                    />
                  </div>

                  <div className="space-y-1.5">
                    <label htmlFor="hud-anchor" className="block text-xs text-[#CBD5E1]">
                      Lua Anchor Point
                    </label>
                    <select
                      id="hud-anchor"
                      value={selectedFrame.anchor}
                      onChange={(e) =>
                        onUpdateFrame(selectedFrame.id, {
                          anchor: e.target.value as AnchorPoint,
                        })
                      }
                      className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-xs font-mono text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
                    >
                      {ANCHOR_OPTIONS.map((pt) => (
                        <option key={pt} value={pt}>
                          {pt}
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
              )}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
