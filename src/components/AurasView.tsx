import React, { useMemo, useState } from 'react';
import { Plus, Trash2 } from 'lucide-react';
import { WOW_CLASS_COLORS } from '../data/suiteDefaults';
import {
  AuraSoundAlert,
  AuraTrigger,
  AuraTriggerType,
  AuraVisualStyle,
  WowClassFilter,
} from '../types/suite';

interface AurasViewProps {
  auras: AuraTrigger[];
  onAddAura: (aura: Omit<AuraTrigger, 'id'>) => void;
  onToggleAura: (auraId: string) => void;
  onDeleteAura: (auraId: string) => void;
}

const TRIGGER_TYPES: AuraTriggerType[] = [
  'Buff Active',
  'Debuff on Target',
  'Spell Cooldown',
  'Target Health %',
  'Resource Threshold',
];

const VISUAL_STYLES: AuraVisualStyle[] = ['Icon + Timer', 'Progress Bar', 'Edge Alert'];
const SOUND_ALERTS: AuraSoundAlert[] = ['None', 'Bell', 'Air Horn', 'Pulse'];
const CLASS_FILTERS: WowClassFilter[] = [
  'All Classes',
  'Warrior',
  'Paladin',
  'Hunter',
  'Rogue',
  'Priest',
  'Death Knight',
  'Shaman',
  'Mage',
  'Warlock',
  'Druid',
  'Evoker',
];

export function AurasView({
  auras,
  onAddAura,
  onToggleAura,
  onDeleteAura,
}: AurasViewProps) {
  const [filterType, setFilterType] = useState<'All' | AuraTriggerType>('All');
  const [showForm, setShowForm] = useState(false);

  const [name, setName] = useState('');
  const [triggerType, setTriggerType] = useState<AuraTriggerType>('Spell Cooldown');
  const [spellOrThreshold, setSpellOrThreshold] = useState('');
  const [visualStyle, setVisualStyle] = useState<AuraVisualStyle>('Icon + Timer');
  const [sound, setSound] = useState<AuraSoundAlert>('Bell');
  const [wowClass, setWowClass] = useState<WowClassFilter>('All Classes');
  const [formError, setFormError] = useState('');

  const filteredAuras = useMemo(() => {
    if (filterType === 'All') return auras;
    return auras.filter((a) => a.triggerType === filterType);
  }, [auras, filterType]);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const cleanName = name.trim();
    const cleanTarget = spellOrThreshold.trim();

    if (!cleanName) {
      setFormError('Enter an aura name before saving.');
      return;
    }
    if (!cleanTarget) {
      setFormError('Enter a numeric Spell ID or threshold condition (for example, 78675 or < 25%).');
      return;
    }

    onAddAura({
      name: cleanName,
      triggerType,
      spellOrThreshold: cleanTarget,
      visualStyle,
      sound,
      wowClass,
      enabled: true,
      accentHex: WOW_CLASS_COLORS[wowClass] || '#D9A441',
    });

    setName('');
    setSpellOrThreshold('');
    setFormError('');
    setShowForm(false);
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4 pb-4 border-b border-white/[0.08]">
        <div>
          <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
            Native Aura &amp; Cooldown Engine
          </h1>
          <p className="mt-1 text-sm text-[#94A3B8]">
            Define lightweight Lua aura rules compiled directly into Modules/Auras.lua without third-party script bloat.
          </p>
        </div>

        <button
          type="button"
          onClick={() => {
            setShowForm((prev) => !prev);
            setFormError('');
          }}
          className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-sm font-semibold transition-colors whitespace-nowrap shrink-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D9A441]"
        >
          <Plus className="w-4 h-4" aria-hidden="true" />
          <span>{showForm ? 'Close Form' : 'Add Aura'}</span>
        </button>
      </div>

      {/* Create Aura Form */}
      {showForm && (
        <form
          onSubmit={handleSubmit}
          noValidate
          className="rounded-xl border border-white/[0.1] bg-[#111827] p-6 space-y-5"
        >
          <div className="flex items-center justify-between">
            <h2 className="text-base font-semibold text-[#F4F6FB]">
              New Aura Rule
            </h2>
            <span className="text-xs text-[#94A3B8]">
              Compiles to Modules/Auras.lua
            </span>
          </div>

          {formError && (
            <div
              role="alert"
              className="px-4 py-3 rounded-lg bg-[#EF4444]/10 border border-[#EF4444]/40 text-xs text-[#FCA5A5]"
            >
              {formError}
            </div>
          )}

          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
            <div className="space-y-1.5">
              <label htmlFor="aura-name" className="block text-xs font-medium text-[#CBD5E1]">
                Aura Name
              </label>
              <input
                id="aura-name"
                type="text"
                value={name}
                onChange={(e) => {
                  setName(e.target.value);
                  if (formError) setFormError('');
                }}
                placeholder="e.g. Solar Beam Ready"
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] placeholder:text-[#64748B] focus:outline-none focus:border-[#D9A441]"
              />
            </div>

            <div className="space-y-1.5">
              <label htmlFor="aura-trigger" className="block text-xs font-medium text-[#CBD5E1]">
                Trigger Event
              </label>
              <select
                id="aura-trigger"
                value={triggerType}
                onChange={(e) => setTriggerType(e.target.value as AuraTriggerType)}
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
              >
                {TRIGGER_TYPES.map((t) => (
                  <option key={t} value={t}>
                    {t}
                  </option>
                ))}
              </select>
            </div>

            <div className="space-y-1.5">
              <label htmlFor="aura-spell" className="block text-xs font-medium text-[#CBD5E1]">
                Spell ID or Condition
              </label>
              <input
                id="aura-spell"
                type="text"
                value={spellOrThreshold}
                onChange={(e) => {
                  setSpellOrThreshold(e.target.value);
                  if (formError) setFormError('');
                }}
                placeholder="e.g. 78675 or < 20%"
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm font-mono text-[#F4F6FB] placeholder:text-[#64748B] focus:outline-none focus:border-[#D9A441]"
              />
            </div>

            <div className="space-y-1.5">
              <label htmlFor="aura-style" className="block text-xs font-medium text-[#CBD5E1]">
                Display Style
              </label>
              <select
                id="aura-style"
                value={visualStyle}
                onChange={(e) => setVisualStyle(e.target.value as AuraVisualStyle)}
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
              >
                {VISUAL_STYLES.map((s) => (
                  <option key={s} value={s}>
                    {s}
                  </option>
                ))}
              </select>
            </div>

            <div className="space-y-1.5">
              <label htmlFor="aura-sound" className="block text-xs font-medium text-[#CBD5E1]">
                Sound Alert
              </label>
              <select
                id="aura-sound"
                value={sound}
                onChange={(e) => setSound(e.target.value as AuraSoundAlert)}
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
              >
                {SOUND_ALERTS.map((s) => (
                  <option key={s} value={s}>
                    {s}
                  </option>
                ))}
              </select>
            </div>

            <div className="space-y-1.5">
              <label htmlFor="aura-class" className="block text-xs font-medium text-[#CBD5E1]">
                Class Filter
              </label>
              <select
                id="aura-class"
                value={wowClass}
                onChange={(e) => setWowClass(e.target.value as WowClassFilter)}
                className="w-full px-3 py-2 rounded-lg bg-[#0E1420] border border-white/[0.12] text-sm text-[#F4F6FB] focus:outline-none focus:border-[#D9A441]"
              >
                {CLASS_FILTERS.map((c) => (
                  <option key={c} value={c}>
                    {c}
                  </option>
                ))}
              </select>
            </div>
          </div>

          <div className="flex items-center justify-end gap-3 pt-2">
            <button
              type="button"
              onClick={() => {
                setShowForm(false);
                setFormError('');
              }}
              className="px-4 py-2 rounded-lg text-xs font-medium text-[#CBD5E1] hover:text-white border border-white/[0.1] bg-[#0E1420]"
            >
              Cancel
            </button>
            <button
              type="submit"
              className="px-4 py-2 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors"
            >
              Save Aura
            </button>
          </div>
        </form>
      )}

      {/* Trigger Type Filter Bar */}
      <div
        role="group"
        aria-label="Filter auras by trigger type"
        className="flex flex-wrap items-center gap-1 p-1 rounded-lg bg-[#111827] border border-white/[0.08] w-fit"
      >
        {(['All', ...TRIGGER_TYPES] as const).map((type) => {
          const active = filterType === type;
          return (
            <button
              key={type}
              type="button"
              onClick={() => setFilterType(type)}
              aria-pressed={active}
              className={`px-3 py-1.5 text-xs font-medium rounded-md transition-colors whitespace-nowrap shrink-0 ${
                active
                  ? 'bg-[#1F293D] text-[#F8FAFC]'
                  : 'text-[#94A3B8] hover:text-[#E2E8F0]'
              }`}
            >
              {type}
            </button>
          );
        })}
      </div>

      {/* Aura Rules List */}
      <div className="rounded-xl border border-white/[0.08] bg-[#111827] overflow-hidden">
        {filteredAuras.length === 0 ? (
          <div className="p-10 text-center space-y-3">
            <p className="text-sm font-medium text-[#E2E8F0]">
              No aura rules in this category.
            </p>
            <p className="text-xs text-[#94A3B8]">
              Create a new buff, debuff, or cooldown trigger to include it in your HUD and Lua export.
            </p>
            <button
              type="button"
              onClick={() => {
                setFilterType('All');
                setShowForm(true);
              }}
              className="px-4 py-2 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold"
            >
              Add First Aura
            </button>
          </div>
        ) : (
          <div className="divide-y divide-white/[0.06]">
            {filteredAuras.map((aura) => (
              <div
                key={aura.id}
                className="flex flex-col sm:flex-row sm:items-center justify-between gap-4 px-5 py-4 hover:bg-white/[0.02] transition-colors"
              >
                <div className="flex items-center gap-4 min-w-0">
                  <div
                    className="w-10 h-10 rounded-lg border bg-[#0E1420] flex flex-col items-center justify-center shrink-0"
                    style={{ borderColor: aura.accentHex }}
                    aria-hidden="true"
                  >
                    <span
                      className="text-[11px] font-semibold leading-none"
                      style={{ color: aura.accentHex }}
                    >
                      {aura.name.slice(0, 2).toUpperCase()}
                    </span>
                    <span className="text-[9px] font-mono text-[#94A3B8] mt-1">
                      LUA
                    </span>
                  </div>

                  <div className="min-w-0 space-y-1">
                    <div className="flex items-center gap-3">
                      <span className="text-[15px] font-semibold text-[#F4F6FB] truncate">
                        {aura.name}
                      </span>
                      <span
                        className={`text-xs font-medium shrink-0 ${
                          aura.enabled ? 'text-[#22C55E]' : 'text-[#64748B]'
                        }`}
                      >
                        {aura.enabled ? 'Active' : 'Muted'}
                      </span>
                    </div>
                    <div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-[#94A3B8]">
                      <span>{aura.triggerType}</span>
                      <span aria-hidden="true">·</span>
                      <span className="font-mono text-[#CBD5E1]">
                        {aura.spellOrThreshold}
                      </span>
                      <span aria-hidden="true">·</span>
                      <span>{aura.visualStyle}</span>
                      <span aria-hidden="true">·</span>
                      <span>{aura.wowClass}</span>
                      <span aria-hidden="true">·</span>
                      <span>Sound: {aura.sound}</span>
                    </div>
                  </div>
                </div>

                <div className="flex items-center gap-3 shrink-0">
                  <button
                    type="button"
                    role="switch"
                    aria-checked={aura.enabled}
                    aria-label={`Toggle aura '${aura.name}'`}
                    onClick={() => onToggleAura(aura.id)}
                    className={`relative inline-flex h-6 w-11 items-center rounded-full transition-colors ${
                      aura.enabled ? 'bg-[#D9A441]' : 'bg-[#263145]'
                    }`}
                  >
                    <span
                      className={`inline-block h-4 w-4 transform rounded-full bg-[#0B0F17] transition-transform ${
                        aura.enabled ? 'translate-x-6' : 'translate-x-1'
                      }`}
                    />
                  </button>

                  <button
                    type="button"
                    onClick={() => onDeleteAura(aura.id)}
                    aria-label={`Delete '${aura.name}'`}
                    className="p-2 rounded-lg text-[#94A3B8] hover:text-[#FCA5A5] hover:bg-[#EF4444]/10 transition-colors"
                  >
                    <Trash2 className="w-4 h-4" />
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
