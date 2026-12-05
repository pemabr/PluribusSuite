export type DiagnosticCategory =
  | 'API Compat'
  | 'Safety'
  | 'Optimization'
  | 'Paid Token';

export interface LuaDiagnostic {
  line: number;
  api: string;
  replacement: string;
  category: DiagnosticCategory;
  severity: 'breaking' | 'warning';
  reason: string;
  autoFixable: boolean;
}

export interface LuaMigrationResult {
  diagnostics: LuaDiagnostic[];
  modernizedCode: string;
  clean: boolean;
}

interface MigrationRule {
  pattern: RegExp;
  apiName: string;
  replacement: string;
  category: DiagnosticCategory;
  severity: 'breaking' | 'warning';
  reason: string;
  autoFixable: boolean;
  transform?: (line: string) => string;
}

const PAID_TOKEN_FUNC_DECL_RE =
  /^\s*(?:local\s+)?function\s+([A-Za-z0-9_.:]*(?:paid[_]?token|paid[_]?key|premium[_]?token|license[_]?token|verify[_]?paid|check[_]?paid|validate[_]?paid)[A-Za-z0-9_.:]*)\s*\(/i;

const PAID_TOKEN_INLINE_RE =
  /\b([A-Za-z0-9_.:]*(?:paid[_]?token|paid[_]?key|premium[_]?token|license[_]?token|PAID_TOKEN|OPENAI_API_KEY|ANTHROPIC_API_KEY)[A-Za-z0-9_.:]*)\b/i;

const MIGRATION_RULES: MigrationRule[] = [
  {
    pattern: /\bGetSpellInfo\s*\(/g,
    apiName: 'GetSpellInfo',
    replacement: 'Pluribus.Compat.GetSpellInfo',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Removed in Retail 11.0 (The War Within); replaced by C_Spell.GetSpellInfo.',
    autoFixable: true,
    transform: (line) =>
      line.replace(/(?<![.\w])GetSpellInfo\s*\(/g, 'Pluribus.Compat.GetSpellInfo('),
  },
  {
    pattern: /\bGetSpellCooldown\s*\(/g,
    apiName: 'GetSpellCooldown',
    replacement: 'Pluribus.Compat.GetSpellCooldown',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Removed in Retail 11.0; replaced by C_Spell.GetSpellCooldown returning a struct.',
    autoFixable: true,
    transform: (line) =>
      line.replace(
        /(?<![.\w])GetSpellCooldown\s*\(/g,
        'Pluribus.Compat.GetSpellCooldown('
      ),
  },
  {
    pattern: /\bGetContainerNumSlots\s*\(/g,
    apiName: 'GetContainerNumSlots',
    replacement: 'Pluribus.Compat.GetBagSlots',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Moved into C_Container namespace in Retail 10.0+.',
    autoFixable: true,
    transform: (line) =>
      line.replace(
        /(?<![.\w])GetContainerNumSlots\s*\(/g,
        'Pluribus.Compat.GetBagSlots('
      ),
  },
  {
    pattern: /\bGetContainerItemLink\s*\(/g,
    apiName: 'GetContainerItemLink',
    replacement: 'Pluribus.Compat.GetBagItemLink',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Moved into C_Container.GetContainerItemLink in Retail 10.0+.',
    autoFixable: true,
    transform: (line) =>
      line.replace(
        /(?<![.\w])GetContainerItemLink\s*\(/g,
        'Pluribus.Compat.GetBagItemLink('
      ),
  },
  {
    pattern: /\bUseContainerItem\s*\(/g,
    apiName: 'UseContainerItem',
    replacement: 'Pluribus.Compat.UseBagItem',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Moved into C_Container.UseContainerItem in Retail 10.0+.',
    autoFixable: true,
    transform: (line) =>
      line.replace(
        /(?<![.\w])UseContainerItem\s*\(/g,
        'Pluribus.Compat.UseBagItem('
      ),
  },
  {
    pattern: /\bUnitBuff\s*\(/g,
    apiName: 'UnitBuff',
    replacement: 'Pluribus.Compat.GetUnitBuff',
    category: 'API Compat',
    severity: 'breaking',
    reason: 'Deprecated in Retail 10.2.5+; use C_UnitAuras.GetBuffDataByIndex shim.',
    autoFixable: true,
    transform: (line) =>
      line.replace(/(?<![.\w])UnitBuff\s*\(/g, 'Pluribus.Compat.GetUnitBuff('),
  },
  {
    pattern: /\bGetAddOnMetadata\s*\(/g,
    apiName: 'GetAddOnMetadata',
    replacement: 'Pluribus.Compat.GetMeta',
    category: 'API Compat',
    severity: 'warning',
    reason: 'Moved to C_AddOns.GetAddOnMetadata in Retail 10.2+.',
    autoFixable: true,
    transform: (line) =>
      line.replace(/(?<![.\w])GetAddOnMetadata\s*\(/g, 'Pluribus.Compat.GetMeta('),
  },
  {
    pattern: /CreateFrame\s*\(\s*["']Frame["']\s*,\s*([^,]+),\s*([^,)]+)\)/g,
    apiName: 'CreateFrame("Frame", ...)',
    replacement: 'Pluribus.Compat.CreateBackdropFrame(...)',
    category: 'Safety',
    severity: 'warning',
    reason: 'Frames calling SetBackdrop() require BackdropTemplateMixin on Retail & WotLK+.',
    autoFixable: true,
    transform: (line) =>
      line.replace(
        /CreateFrame\s*\(\s*["']Frame["']\s*,\s*([^,]+),\s*([^,)]+)\)/g,
        'Pluribus.Compat.CreateBackdropFrame($1, $2)'
      ),
  },
  {
    pattern: /\bgetglobal\s*\(\s*([^)]+)\)/g,
    apiName: 'getglobal(...)',
    replacement: '_G[...]',
    category: 'Safety',
    severity: 'breaking',
    reason: 'Legacy Lua 5.0 global helper removed in modern WoW; direct _G table lookup is faster and safer.',
    autoFixable: true,
    transform: (line) => line.replace(/\bgetglobal\s*\(\s*([^)]+)\)/g, '_G[$1]'),
  },
  {
    pattern: /\btable\.getn\s*\(\s*([^)]+)\)/g,
    apiName: 'table.getn(...)',
    replacement: '#...',
    category: 'Optimization',
    severity: 'warning',
    reason: 'Deprecated Lua 5.0 function; the # length operator avoids a global table lookup.',
    autoFixable: true,
    transform: (line) => line.replace(/\btable\.getn\s*\(\s*([^)]+)\)/g, '#($1)'),
  },
  {
    pattern: /\btable\.foreach\s*\(/g,
    apiName: 'table.foreach',
    replacement: 'for k, v in pairs(...) do',
    category: 'Optimization',
    severity: 'warning',
    reason: 'Deprecated allocator-heavy callback loop; use native pairs/ipairs iteration.',
    autoFixable: false,
  },
  {
    pattern: /\bSetScript\s*\(\s*["']OnUpdate["']/g,
    apiName: 'OnUpdate Handler',
    replacement: 'Throttle elapsed >= 0.05 or use C_Timer.NewTicker',
    category: 'Optimization',
    severity: 'warning',
    reason: 'Unthrottled OnUpdate handlers run every frame; verify an elapsed accumulator or C_Timer ticker is used.',
    autoFixable: false,
  },
];

function stripLuaComment(line: string): string {
  const idx = line.indexOf('--');
  return idx >= 0 ? line.slice(0, idx) : line;
}

function countLuaBlockDelta(line: string): number {
  const code = stripLuaComment(line);
  // Count block openers: function, then (for if/elseif — note elseif shares the same end as if), do
  const strippedElseIf = code.replace(/\belseif\b.*?\bthen\b/g, ' ');
  const openers = (
    strippedElseIf.match(/\b(?:function|then|do)\b/g) || []
  ).length;
  const closers = (strippedElseIf.match(/\bend\b/g) || []).length;
  return openers - closers;
}

export function auditAndModernizeLua(source: string): LuaMigrationResult {
  const lines = source.split('\n');
  const diagnostics: LuaDiagnostic[] = [];
  const rewrittenLines: string[] = [];

  let insidePaidTokenBlock = false;
  let blockDepth = 0;

  for (let index = 0; index < lines.length; index++) {
    const rawLine = lines[index];
    const lineNum = index + 1;
    const isComment = rawLine.trimStart().startsWith('--');

    // Remove entire balanced Lua function blocks handling paid tokens
    if (insidePaidTokenBlock) {
      blockDepth += countLuaBlockDelta(rawLine);
      if (blockDepth <= 0) {
        insidePaidTokenBlock = false;
        blockDepth = 0;
      }
      continue;
    }

    if (!isComment) {
      const paidFuncMatch = rawLine.match(PAID_TOKEN_FUNC_DECL_RE);
      if (paidFuncMatch) {
        diagnostics.push({
          line: lineNum,
          api: paidFuncMatch[1],
          replacement: 'Remove paid token function',
          category: 'Paid Token',
          severity: 'breaking',
          reason:
            'Paid token function flagged for removal — Pluribus is free of paid-token gating and paid API keys.',
          autoFixable: true,
        });
        const delta = countLuaBlockDelta(rawLine);
        if (delta > 0) {
          insidePaidTokenBlock = true;
          blockDepth = delta;
        }
        continue;
      }

      const paidInlineMatch = stripLuaComment(rawLine).match(PAID_TOKEN_INLINE_RE);
      if (paidInlineMatch) {
        diagnostics.push({
          line: lineNum,
          api: paidInlineMatch[1],
          replacement: 'Remove paid token reference',
          category: 'Paid Token',
          severity: 'breaking',
          reason:
            'Paid token reference/call detected — removed to eliminate paid token dependencies.',
          autoFixable: true,
        });
        continue;
      }
    }

    let nextLine = rawLine;

    if (!isComment) {
      for (const rule of MIGRATION_RULES) {
        const alreadyShimmed =
          rule.autoFixable && rawLine.includes(rule.replacement);
        if (alreadyShimmed) continue;

        rule.pattern.lastIndex = 0;
        if (rule.pattern.test(nextLine)) {
          diagnostics.push({
            line: lineNum,
            api: rule.apiName,
            replacement: rule.replacement,
            category: rule.category,
            severity: rule.severity,
            reason: rule.reason,
            autoFixable: rule.autoFixable,
          });
          if (rule.transform) {
            nextLine = rule.transform(nextLine);
          }
        }
      }
    }

    rewrittenLines.push(nextLine);
  }

  return {
    diagnostics,
    modernizedCode: rewrittenLines.join('\n'),
    clean: diagnostics.length === 0,
  };
}
