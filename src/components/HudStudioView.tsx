import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  Grid3X3,
  Lock,
  Play,
  RotateCcw,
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

interface HudStudioViewProps {
  frames: HudFrameLayout[];
  modules: AddonModule[];
  auras: AuraTrigger[];
  onUpdateFrame: (frameId: HudFrameId, patch: Partial<HudFrameLayout>) => void;
  onResetLayout: () => void;
}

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

export function HudStudioView({
  frames,
  modules,
  auras,
  onUpdateFrame,
  onResetLayout,
}: HudStudioViewProps) {
  const [selectedFrameId, setSelectedFrameId] = useState<HudFrameId>('player');
  const [snapToGrid, setSnapToGrid] = useState(true);
  const [locked, setLocked] = useState(false);
  const [simulating, setSimulating] = useState(false);
  const [backdropFailed, setBackdropFailed] = useState(false);
  const [combat, setCombat] = useState<CombatSnapshot>(INITIAL_COMBAT);

  const stageRef = useRef<HTMLDivElement | null>(null);
  const dragStateRef = useRef<{
    id: HudFrameId;
    startX: number;
    startY: number;
    origX: number;
    origY: number;
  } | null>(null);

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

  const handlePointerDown = (
    e: React.PointerEvent<HTMLButtonElement>,
    frame: HudFrameLayout
  ) => {
    setSelectedFrameId(frame.id);
    if (locked) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    dragStateRef.current = {
      id: frame.id,
      startX: e.clientX,
      startY: e.clientY,
      origX: frame.x,
      origY: frame.y,
    };
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLButtonElement>) => {
    const drag = dragStateRef.current;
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

  const handlePointerUp = () => {
    dragStateRef.current = null;
  };

  const renderFrameVisual = (frame: HudFrameLayout) => {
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
            <div className="text-[9px] text-[#94A3B8] font-medium px-0.5">
              Party (5)
            </div>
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
                    simulating && idx === (combat.tick % 6)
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
                const cd = Math.max(
                  1,
                  (18 - ((combat.tick + idx * 3) % 16))
                );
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
            <div className="text-[#94A3B8] font-mono">[20:14] <span className="text-[#D9A441]">Pluribus</span> loaded.</div>
            <div className="text-[#CBD5E1] truncate"><span className="text-[#F48CBA]">[Party] Aurelia:</span> Ready check!</div>
            <div className="text-[#CBD5E1] truncate"><span className="text-[#3FC7EB]">[Party] Lyra:</span> Lust on pull.</div>
          </div>
        );
    }
  };

  return (
    <div className="space-y-6">
      {/* Studio Action Toolbar */}
      <div className="flex flex-col md:flex-row md:items-center justify-between gap-4 pb-4 border-b border-white/[0.08]">
        <div>
          <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
            Interactive HUD Layout Studio
          </h1>
          <p className="mt-1 text-sm text-[#94A3B8]">
            Drag unlocked frames directly on the raid viewport or fine-tune anchors
            and scale for Core/Config.lua.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 shrink-0">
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
        </div>
      </div>

      {/* Main 16:9 Canvas + Frame Inspector */}
      <div className="grid grid-cols-1 xl:grid-cols-12 gap-6 items-start">
        <div className="xl:col-span-9 space-y-3">
          <div
            ref={stageRef}
            data-testid="hud-stage"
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
            <div className="absolute inset-0 bg-[#0B0F17]/35 pointer-events-none" />

            {/* Alignment Grid & Center Guides */}
            {snapToGrid && !locked && (
              <div
                aria-hidden="true"
                className="absolute inset-0 pointer-events-none opacity-30"
                style={{
                  backgroundImage:
                    'linear-gradient(to right, rgba(255,255,255,0.12) 1px, transparent 1px), linear-gradient(to bottom, rgba(255,255,255,0.12) 1px, transparent 1px)',
                  backgroundSize: '4% 6.66%',
                }}
              >
                <div className="absolute left-1/2 top-0 bottom-0 w-px bg-[#D9A441]/70" />
                <div className="absolute top-1/2 left-0 right-0 h-px bg-[#D9A441]/70" />
              </div>
            )}

            {/* Live HUD Frames */}
            {frames.map((frame) => {
              const moduleActive = enabledModuleSet.has(frame.moduleId);
              if (!moduleActive || !frame.visible) return null;
              const isSelected = selectedFrame?.id === frame.id;

              return (
                <button
                  key={frame.id}
                  type="button"
                  aria-label={`Select ${frame.label}`}
                  onPointerDown={(e) => handlePointerDown(e, frame)}
                  onPointerMove={handlePointerMove}
                  onPointerUp={handlePointerUp}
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
                  {renderFrameVisual(frame)}
                </button>
              );
            })}
          </div>

          <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-[#94A3B8]">
            <span>
              Viewport Preview: 1920 × 1080 scaled ·{' '}
              {simulating ? 'Live Combat Encounter Active' : 'Idle Preview'}
            </span>
            <span className="font-mono tabular-nums">
              Boss HP: {combat.bossHpPct.toFixed(1)}% · Player HP: {combat.playerHpPct}%
            </span>
          </div>
        </div>

        {/* Right Inspector Panel */}
        <div className="xl:col-span-3 rounded-xl border border-white/[0.08] bg-[#111827] p-5 space-y-5">
          <div className="space-y-2 pb-4 border-b border-white/[0.08]">
            <label
              htmlFor="hud-frame-select"
              className="block text-xs text-[#94A3B8]"
            >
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
              The parent module for <strong className="text-[#E2E8F0]">{selectedFrame.label}</strong> is currently disabled in Modules. Enable it to render this frame on the viewport.
            </p>
          ) : (
            <div className="space-y-4">
              {/* X / Y Position Sliders */}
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
        </div>
      </div>
    </div>
  );
}
