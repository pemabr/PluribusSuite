import { useMemo, useState } from 'react';
import { Check, Copy, Wrench } from 'lucide-react';
import { LEGACY_LUA_SAMPLES } from '../data/suiteDefaults';
import {
  ClientFlavorId,
  ClientFlavorTarget,
  CompatShim,
} from '../types/suite';
import { auditAndModernizeLua, LuaMigrationResult } from '../utils/luaMigrator';

interface CompatViewProps {
  clients: ClientFlavorTarget[];
  shims: CompatShim[];
  onToggleClient: (clientId: ClientFlavorId) => void;
  onToggleShim: (shimId: string) => void;
}

export function CompatView({
  clients,
  shims,
  onToggleClient,
  onToggleShim,
}: CompatViewProps) {
  const [sourceCode, setSourceCode] = useState(LEGACY_LUA_SAMPLES[0].code);
  const [auditResult, setAuditResult] = useState<LuaMigrationResult | null>(null);
  const [copiedModern, setCopiedModern] = useState(false);

  const tocHeaderLine = useMemo(() => {
    const ids = clients.filter((c) => c.enabled).flatMap((c) => c.tocInterfaces);
    return `## Interface: ${ids.join(', ')}`;
  }, [clients]);

  const handleRunAudit = () => {
    setAuditResult(auditAndModernizeLua(sourceCode));
    setCopiedModern(false);
  };

  const handleCopyModernized = async () => {
    if (!auditResult) return;
    try {
      await navigator.clipboard.writeText(auditResult.modernizedCode);
      setCopiedModern(true);
      window.setTimeout(() => setCopiedModern(false), 1800);
    } catch {
      setCopiedModern(false);
    }
  };

  return (
    <div className="space-y-8">
      <div className="pb-4 border-b border-white/[0.08]">
        <h1 className="text-xl md:text-2xl font-semibold text-[#F8FAFC]">
          Cross-Expansion Patch Shield
        </h1>
        <p className="mt-1 text-sm text-[#94A3B8]">
          Keep a single addon codebase running across Retail, Classic Era, and Classic Progression by bundling automatic TOC headers and API compatibility shims.
        </p>
      </div>

      {/* Multi-Client TOC Targets */}
      <section aria-label="Target WoW clients" className="space-y-3">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
          <h2 className="text-base font-semibold text-[#F4F6FB]">
            Target Game Clients
          </h2>
          <code className="text-xs font-mono text-[#D9A441] bg-[#111827] px-3 py-1 rounded-md border border-white/[0.08]">
            {tocHeaderLine}
          </code>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          {clients.map((client) => (
            <div
              key={client.id}
              className={`rounded-xl border p-5 flex flex-col justify-between gap-4 transition-colors ${
                client.enabled
                  ? 'bg-[#141D2E] border-[#D9A441]/50'
                  : 'bg-[#111827] border-white/[0.08]'
              }`}
            >
              <div className="space-y-1">
                <div className="flex items-center justify-between gap-2">
                  <span className="text-sm font-semibold text-[#F4F6FB]">
                    {client.name}
                  </span>
                  <button
                    type="button"
                    role="switch"
                    aria-checked={client.enabled}
                    aria-label={`Toggle target client ${client.name}`}
                    onClick={() => onToggleClient(client.id)}
                    className={`relative inline-flex h-5 w-9 items-center rounded-full transition-colors shrink-0 ${
                      client.enabled ? 'bg-[#D9A441]' : 'bg-[#263145]'
                    }`}
                  >
                    <span
                      className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform ${
                        client.enabled ? 'translate-x-4.5' : 'translate-x-1'
                      }`}
                    />
                  </button>
                </div>
                <p className="text-xs text-[#94A3B8]">{client.expansionLabel}</p>
              </div>
              <div className="text-xs font-mono text-[#CBD5E1] pt-3 border-t border-white/[0.06]">
                TOC: {client.tocInterfaces.join(', ')}
              </div>
            </div>
          ))}
        </div>
      </section>

      {/* API Compatibility Shim Matrix */}
      <section aria-label="API compatibility shims" className="space-y-3">
        <h2 className="text-base font-semibold text-[#F4F6FB]">
          Core/Compat.lua Shim Matrix
        </h2>

        <div className="rounded-xl border border-white/[0.08] bg-[#111827] overflow-x-auto">
          <table className="w-full text-left border-collapse min-w-[720px]">
            <thead>
              <tr className="border-b border-white/[0.08] text-xs font-medium text-[#94A3B8]">
                <th className="py-3 px-4">Legacy Global</th>
                <th className="py-3 px-4">Retail Namespace</th>
                <th className="py-3 px-4">Pluribus Wrapper</th>
                <th className="py-3 px-4">Status</th>
                <th className="py-3 px-4 text-right">Include</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-white/[0.06] text-xs">
              {shims.map((shim) => (
                <tr key={shim.id} className="hover:bg-white/[0.02]">
                  <td className="py-3.5 px-4 font-mono text-[#FCA5A5]">
                    {shim.legacyApi}
                  </td>
                  <td className="py-3.5 px-4 font-mono text-[#CBD5E1]">
                    {shim.modernApi}
                  </td>
                  <td className="py-3.5 px-4">
                    <div className="font-mono text-[#D9A441]">{shim.shimCall}</div>
                    <div className="text-[11px] text-[#94A3B8] mt-0.5">{shim.notes}</div>
                  </td>
                  <td className="py-3.5 px-4 whitespace-nowrap">
                    <span
                      className={`font-medium ${
                        shim.enabled ? 'text-[#22C55E]' : 'text-[#64748B]'
                      }`}
                    >
                      {shim.enabled ? 'Shim Active' : 'Excluded'}
                    </span>
                  </td>
                  <td className="py-3.5 px-4 text-right">
                    <button
                      type="button"
                      role="switch"
                      aria-checked={shim.enabled}
                      aria-label={`Toggle shim for ${shim.legacyApi}`}
                      onClick={() => onToggleShim(shim.id)}
                      className={`relative inline-flex h-5 w-9 items-center rounded-full transition-colors ${
                        shim.enabled ? 'bg-[#D9A441]' : 'bg-[#263145]'
                      }`}
                    >
                      <span
                        className={`inline-block h-3.5 w-3.5 transform rounded-full bg-[#0B0F17] transition-transform ${
                          shim.enabled ? 'translate-x-4.5' : 'translate-x-1'
                        }`}
                      />
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Legacy Lua Migrator Tool */}
      <section aria-label="Lua API migrator" className="space-y-4">
        <div className="space-y-3">
          <div>
            <h2 className="text-base font-semibold text-[#F4F6FB]">
              Legacy Lua Auditor &amp; Modernizer
            </h2>
            <p className="text-xs text-[#94A3B8] mt-0.5">
              Paste older WoW addon code to detect broken Retail 11.x globals and rewrite them to Pluribus.Compat calls.
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {LEGACY_LUA_SAMPLES.map((sample) => (
              <button
                key={sample.id}
                type="button"
                onClick={() => {
                  setSourceCode(sample.code);
                  setAuditResult(null);
                }}
                className="px-3 py-1.5 rounded-lg text-xs font-medium bg-[#111827] border border-white/[0.1] text-[#CBD5E1] hover:border-[#D9A441]/50 hover:text-[#F4F6FB] transition-colors whitespace-nowrap"
              >
                {sample.label}
              </button>
            ))}
          </div>
        </div>

        <div className="grid grid-cols-1 lg:grid-cols-2 gap-5">
          <div className="rounded-xl border border-white/[0.08] bg-[#111827] p-4 space-y-3">
            <div className="flex items-center justify-between">
              <label
                htmlFor="legacy-lua-input"
                className="text-xs font-medium text-[#CBD5E1]"
              >
                Input Lua Snippet
              </label>
              <button
                type="button"
                onClick={handleRunAudit}
                className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-lg bg-[#D9A441] hover:bg-[#E5B55A] text-[#0B0F17] text-xs font-semibold transition-colors"
              >
                <Wrench className="w-3.5 h-3.5" aria-hidden="true" />
                <span>Audit &amp; Modernize</span>
              </button>
            </div>
            <textarea
              id="legacy-lua-input"
              rows={12}
              value={sourceCode}
              onChange={(e) => setSourceCode(e.target.value)}
              spellCheck={false}
              className="w-full p-3 rounded-lg bg-[#0B0F17] border border-white/[0.08] font-mono text-xs leading-relaxed text-[#E2E8F0] focus:outline-none focus:border-[#D9A441]"
            />
          </div>

          <div className="rounded-xl border border-white/[0.08] bg-[#111827] p-4 space-y-3 flex flex-col">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-[#CBD5E1]">
                Audit Findings &amp; Cross-Client Output
              </span>
              {auditResult && (
                <button
                  type="button"
                  onClick={handleCopyModernized}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#0E1420] border border-white/[0.1] text-xs font-medium text-[#CBD5E1] hover:text-white"
                >
                  {copiedModern ? (
                    <>
                      <Check className="w-3.5 h-3.5 text-[#22C55E]" aria-hidden="true" />
                      <span>Copied</span>
                    </>
                  ) : (
                    <>
                      <Copy className="w-3.5 h-3.5" aria-hidden="true" />
                      <span>Copy Output</span>
                    </>
                  )}
                </button>
              )}
            </div>

            {!auditResult ? (
              <div className="flex-1 flex items-center justify-center p-8 text-center rounded-lg bg-[#0B0F17] border border-white/[0.06]">
                <p className="text-xs text-[#94A3B8] max-w-xs">
                  Run <strong className="text-[#E2E8F0]">Audit &amp; Modernize</strong> to inspect deprecated APIs and generate a patch-safe rewrite.
                </p>
              </div>
            ) : (
              <div className="space-y-3 flex-1 flex flex-col">
                {auditResult.clean ? (
                  <div className="p-3 rounded-lg bg-[#22C55E]/10 border border-[#22C55E]/30 text-xs text-[#86EFAC]">
                    No deprecated WoW API calls detected. Code is cross-client ready.
                  </div>
                ) : (
                  <div className="space-y-1.5 max-h-56 overflow-y-auto pr-1">
                    {auditResult.diagnostics.map((d, idx) => (
                      <div
                        key={`${d.line}-${d.api}-${idx}`}
                        className="px-3 py-2 rounded-lg bg-[#0B0F17] border border-white/[0.06] text-xs space-y-0.5"
                      >
                        <div className="flex items-center justify-between gap-2 font-mono">
                          <span className="text-[#F8FAFC]">
                            Line {d.line}: {d.api}
                          </span>
                          <span
                            className={
                              d.severity === 'breaking'
                                ? 'text-[#FCA5A5]'
                                : 'text-[#FDE68A]'
                            }
                          >
                            {d.severity === 'breaking' ? 'Breaking in 11.x' : 'Deprecated'}
                          </span>
                        </div>
                        <p className="text-[11px] text-[#94A3B8]">{d.reason}</p>
                      </div>
                    ))}
                  </div>
                )}

                <pre className="flex-1 p-3 rounded-lg bg-[#0B0F17] border border-white/[0.08] font-mono text-xs leading-relaxed text-[#CBD5E1] overflow-x-auto">
                  <code>{auditResult.modernizedCode}</code>
                </pre>
              </div>
            )}
          </div>
        </div>
      </section>
    </div>
  );
}
