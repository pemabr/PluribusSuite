import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "..");
const DOWNLOADS_DIR = path.join(ROOT, "downloads");
const LOGOS_DIR = path.join(DOWNLOADS_DIR, "logos");
const PAGES_DIR = path.join(DOWNLOADS_DIR, "pages");
const TMP_SVG_DIR = path.join("/tmp", "pluribus_cf_svgs");

fs.mkdirSync(LOGOS_DIR, { recursive: true });
fs.mkdirSync(PAGES_DIR, { recursive: true });
fs.mkdirSync(TMP_SVG_DIR, { recursive: true });

// ============================================================================
// 1. BESPOKE PLURIBUS ORB SVG LOGO GENERATOR (12 VARIANTS, 512x512 RGBA)
// Matches PluribusCore/Media/PluribusOrb.tga:
//   - Midnight-navy radial orb with glass dome highlight
//   - Beveled metallic antique-gold outer ring + subtle arcane orbit ticks
//   - Smooth glowing cyan -> mint -> gold infinity emblem (∞)
//   - Small, cohesive module-specific alteration (accent halo + rim medallion)
// ============================================================================

function buildLogoSvg(spec) {
  const {
    id,
    accentHex = "#38bdf8",
    accentSoft = "rgba(56,189,248,0.22)",
    ringGlow = "#eab308",
    medallionSvg = "",
    orbExtraSvg = "",
    infinityShiftY = 0,
  } = spec;

  const badgeBlock = medallionSvg
    ? `
    <!-- Module-specific rim medallion -->
    <g transform="translate(362, 362)" filter="url(#medallionShadow_${id})">
      <circle cx="0" cy="0" r="82" fill="#091122" stroke="url(#goldRing_${id})" stroke-width="11"/>
      <circle cx="0" cy="0" r="69" fill="url(#medallionBg_${id})" stroke="${accentHex}" stroke-opacity="0.55" stroke-width="2.5"/>
      <ellipse cx="-16" cy="-34" rx="34" ry="15" fill="#ffffff" opacity="0.09" transform="rotate(-18 -16 -34)"/>
      ${medallionSvg}
    </g>`
    : "";

  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <defs>
    <radialGradient id="orbBg_${id}" cx="44%" cy="34%" r="64%">
      <stop offset="0%" stop-color="#192c4e"/>
      <stop offset="52%" stop-color="#0d182d"/>
      <stop offset="100%" stop-color="#060c18"/>
    </radialGradient>

    <radialGradient id="orbAura_${id}" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="${accentHex}" stop-opacity="0.24"/>
      <stop offset="55%" stop-color="${accentHex}" stop-opacity="0.07"/>
      <stop offset="100%" stop-color="${accentHex}" stop-opacity="0"/>
    </radialGradient>

    <linearGradient id="goldRing_${id}" x1="12%" y1="8%" x2="88%" y2="92%">
      <stop offset="0%" stop-color="#fef08a"/>
      <stop offset="22%" stop-color="#eab308"/>
      <stop offset="50%" stop-color="#a16207"/>
      <stop offset="76%" stop-color="#facc15"/>
      <stop offset="100%" stop-color="#854d0e"/>
    </linearGradient>

    <linearGradient id="goldInner_${id}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#713f12"/>
      <stop offset="50%" stop-color="#fef08a"/>
      <stop offset="100%" stop-color="#78350f"/>
    </linearGradient>

    <linearGradient id="infGrad_${id}" x1="12%" y1="50%" x2="88%" y2="50%">
      <stop offset="0%" stop-color="#22d3ee"/>
      <stop offset="28%" stop-color="#38bdf8"/>
      <stop offset="54%" stop-color="#6ee7b7"/>
      <stop offset="78%" stop-color="#fde047"/>
      <stop offset="100%" stop-color="#f59e0b"/>
    </linearGradient>

    <radialGradient id="medallionBg_${id}" cx="38%" cy="30%" r="72%">
      <stop offset="0%" stop-color="#1a2944"/>
      <stop offset="100%" stop-color="#09101f"/>
    </radialGradient>

    <filter id="orbDrop_${id}" x="-12%" y="-12%" width="124%" height="124%">
      <feDropShadow dx="0" dy="8" stdDeviation="10" flood-color="#020617" flood-opacity="0.65"/>
    </filter>

    <filter id="infGlow_${id}" x="-25%" y="-35%" width="150%" height="170%">
      <feGaussianBlur stdDeviation="11" result="blur"/>
      <feMerge>
        <feMergeNode in="blur"/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>

    <filter id="medallionShadow_${id}" x="-28%" y="-28%" width="156%" height="156%">
      <feDropShadow dx="0" dy="5" stdDeviation="7" flood-color="#000000" flood-opacity="0.72"/>
    </filter>

    <clipPath id="orbClip_${id}">
      <circle cx="256" cy="256" r="204"/>
    </clipPath>
  </defs>

  <!-- Main Pluribus Orb -->
  <g filter="url(#orbDrop_${id})">
    <!-- Outer metallic gold bezel -->
    <circle cx="256" cy="256" r="230" fill="#1b1408" stroke="url(#goldRing_${id})" stroke-width="26"/>
    <!-- Dark inner trench -->
    <circle cx="256" cy="256" r="214" fill="none" stroke="#040812" stroke-width="7"/>
    <!-- Inner golden hairline highlight -->
    <circle cx="256" cy="256" r="207" fill="none" stroke="url(#goldInner_${id})" stroke-width="2.5" opacity="0.78"/>
    <!-- Deep midnight navy orb core -->
    <circle cx="256" cy="256" r="204" fill="url(#orbBg_${id})"/>
  </g>

  <!-- Clipped interior orb atmosphere & motifs -->
  <g clip-path="url(#orbClip_${id})">
    <!-- Soft module-tinted central aura -->
    <circle cx="256" cy="256" r="188" fill="url(#orbAura_${id})"/>

    <!-- Subtle arcane concentric orbit ring -->
    <circle cx="256" cy="256" r="172" fill="none" stroke="${accentHex}" stroke-opacity="0.22" stroke-width="2.5" stroke-dasharray="10 12"/>
    <circle cx="256" cy="256" r="144" fill="none" stroke="${ringGlow}" stroke-opacity="0.12" stroke-width="1.5"/>

    <!-- Top dome specular glass reflection -->
    <ellipse cx="236" cy="112" rx="126" ry="52" fill="#ffffff" opacity="0.065" transform="rotate(-10 236 112)"/>

    <!-- Optional subtle background motif inside the orb -->
    ${orbExtraSvg}
  </g>

  <!-- Signature Glowing Pluribus Infinity Emblem (matches PluribusOrb.tga) -->
  <g transform="translate(0, ${infinityShiftY})">
    <!-- Soft halo pass -->
    <path
      d="M 104 256
         C 104 202, 146 174, 188 174
         C 226 174, 246 210, 256 232
         C 266 210, 286 174, 324 174
         C 366 174, 408 202, 408 256
         C 408 310, 366 338, 324 338
         C 286 338, 266 302, 256 280
         C 246 302, 226 338, 188 338
         C 146 338, 104 310, 104 256 Z"
      fill="none"
      stroke="url(#infGrad_${id})"
      stroke-width="38"
      stroke-linecap="round"
      stroke-linejoin="round"
      opacity="0.34"
      filter="url(#infGlow_${id})"
    />
    <!-- Crisp infinity figure-8 stroke -->
    <path
      d="M 106 256
         C 106 208, 144 178, 185 178
         C 224 178, 246 216, 256 256
         C 266 296, 288 334, 327 334
         C 368 334, 406 304, 406 256
         C 406 208, 368 178, 327 178
         C 288 178, 266 216, 256 256
         C 246 296, 224 334, 185 334
         C 144 334, 106 304, 106 256 Z"
      fill="none"
      stroke="url(#infGrad_${id})"
      stroke-width="34"
      stroke-linecap="round"
      stroke-linejoin="round"
    />
    <!-- Specular inner silk highlight along the infinity curve -->
    <path
      d="M 106 256
         C 106 208, 144 178, 185 178
         C 224 178, 246 216, 256 256
         C 266 296, 288 334, 327 334
         C 368 334, 406 304, 406 256
         C 406 208, 368 178, 327 178
         C 288 178, 266 216, 256 256
         C 246 296, 224 334, 185 334
         C 144 334, 106 304, 106 256 Z"
      fill="none"
      stroke="#ffffff"
      stroke-opacity="0.34"
      stroke-width="8"
      stroke-linecap="round"
      stroke-linejoin="round"
    />
  </g>

  <!-- Four subtle cardinal bezel rivets on the gold ring -->
  <g fill="#fef08a" stroke="#713f12" stroke-width="2">
    <circle cx="256" cy="26" r="5.5"/>
    <circle cx="256" cy="486" r="5.5"/>
    <circle cx="26" cy="256" r="5.5"/>
    <circle cx="486" cy="256" r="5.5"/>
  </g>

  ${badgeBlock}
</svg>`;
}

const LOGO_SPECS = [
  {
    name: "PluribusSuite",
    id: "suite",
    accentHex: "#38bdf8",
    ringGlow: "#facc15",
    orbExtraSvg: `
      <g fill="#fef08a" opacity="0.55">
        <circle cx="148" cy="126" r="3"/>
        <circle cx="368" cy="132" r="2.5"/>
        <circle cx="164" cy="382" r="2.5"/>
        <circle cx="352" cy="376" r="3"/>
      </g>
    `,
    medallionSvg: "",
  },
  {
    name: "PluribusCore",
    id: "core",
    accentHex: "#38bdf8",
    ringGlow: "#38bdf8",
    infinityShiftY: -8,
    orbExtraSvg: `
      <!-- Subtle HiveMind hexagonal network lattice -->
      <polygon points="256,88 396,170 396,334 256,416 116,334 116,170" fill="none" stroke="#38bdf8" stroke-opacity="0.22" stroke-width="2.5"/>
      <g fill="#38bdf8" opacity="0.45">
        <circle cx="256" cy="88" r="5"/>
        <circle cx="396" cy="170" r="5"/>
        <circle cx="396" cy="334" r="5"/>
        <circle cx="256" cy="416" r="5"/>
        <circle cx="116" cy="334" r="5"/>
        <circle cx="116" cy="170" r="5"/>
      </g>
    `,
    medallionSvg: `
      <!-- Connected HiveMind Hex-Node Emblem -->
      <polygon points="0,-40 35,-20 35,20 0,40 -35,20 -35,-20" fill="none" stroke="#38bdf8" stroke-width="5.5" stroke-linejoin="round"/>
      <line x1="0" y1="-40" x2="0" y2="0" stroke="#7dd3fc" stroke-width="3.5"/>
      <line x1="35" y1="20" x2="0" y2="0" stroke="#7dd3fc" stroke-width="3.5"/>
      <line x1="-35" y1="20" x2="0" y2="0" stroke="#7dd3fc" stroke-width="3.5"/>
      <circle cx="0" cy="0" r="11" fill="#facc15" stroke="#091122" stroke-width="3"/>
      <circle cx="0" cy="-40" r="6" fill="#38bdf8"/>
      <circle cx="35" cy="20" r="6" fill="#38bdf8"/>
      <circle cx="-35" cy="20" r="6" fill="#38bdf8"/>
    `,
  },
  {
    name: "PluribusEconomy",
    id: "economy",
    accentHex: "#facc15",
    ringGlow: "#eab308",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="158" fill="none" stroke="#facc15" stroke-opacity="0.16" stroke-width="3" stroke-dasharray="4 8"/>
    `,
    medallionSvg: `
      <!-- Gold Coin Stack & Finanzamt Scales Accent -->
      <ellipse cx="-14" cy="22" rx="22" ry="9" fill="#b45309" stroke="#fef08a" stroke-width="3"/>
      <ellipse cx="-14" cy="11" rx="22" ry="9" fill="#d97706" stroke="#fef08a" stroke-width="3"/>
      <ellipse cx="-14" cy="0" rx="22" ry="9" fill="#eab308" stroke="#fef08a" stroke-width="3"/>
      <ellipse cx="16" cy="26" rx="22" ry="9" fill="#b45309" stroke="#fef08a" stroke-width="3"/>
      <ellipse cx="16" cy="15" rx="22" ry="9" fill="#eab308" stroke="#fef08a" stroke-width="3"/>
      <circle cx="14" cy="-16" r="21" fill="#facc15" stroke="#78350f" stroke-width="3.5"/>
      <circle cx="14" cy="-16" r="14" fill="none" stroke="#fef9c3" stroke-width="2" stroke-dasharray="3 3"/>
      <path d="M14 -26 L14 -6 M8 -20 L20 -20 M8 -12 L20 -12" stroke="#78350f" stroke-width="3" stroke-linecap="round"/>
    `,
  },
  {
    name: "PluribusGear",
    id: "gear",
    accentHex: "#4ade80",
    ringGlow: "#4ade80",
    infinityShiftY: -8,
    orbExtraSvg: `
      <path d="M256 96 L282 126 L230 126 Z" fill="#4ade80" opacity="0.24"/>
    `,
    medallionSvg: `
      <!-- Emerald Upgrade Chevron & Shield Crest -->
      <path d="M0 -42 L34 -26 L34 6 C34 26 16 38 0 44 C-16 38 -34 26 -34 6 L-34 -26 Z" fill="#132a24" stroke="#4ade80" stroke-width="5" stroke-linejoin="round"/>
      <path d="M0 -24 L20 -2 L9 -2 L9 24 L-9 24 L-9 -2 L-20 -2 Z" fill="#4ade80" stroke="#dcfce7" stroke-width="2" stroke-linejoin="round"/>
    `,
  },
  {
    name: "PluribusGuild",
    id: "guild",
    accentHex: "#60a5fa",
    ringGlow: "#60a5fa",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="160" fill="none" stroke="#60a5fa" stroke-opacity="0.18" stroke-width="2"/>
    `,
    medallionSvg: `
      <!-- Guild Banner / Heraldic Crest -->
      <line x1="-30" y1="-34" x2="30" y2="-34" stroke="#facc15" stroke-width="5.5" stroke-linecap="round"/>
      <path d="M-24 -32 L24 -32 L24 20 L0 38 L-24 20 Z" fill="#1e3a8a" stroke="#60a5fa" stroke-width="4.5" stroke-linejoin="round"/>
      <path d="M0 -18 L5 -4 L20 -4 L8 5 L12 19 L0 10 L-12 19 L-8 5 L-20 -4 L-5 -4 Z" fill="#facc15"/>
    `,
  },
  {
    name: "PluribusHealer",
    id: "healer",
    accentHex: "#34d399",
    ringGlow: "#34d399",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="134" fill="#34d399" opacity="0.06"/>
    `,
    medallionSvg: `
      <!-- Radiant Restorative Cross + Decursive Spark -->
      <rect x="-13" y="-38" width="26" height="76" rx="6" fill="#10b981" stroke="#d1fae5" stroke-width="3.5"/>
      <rect x="-38" y="-13" width="76" height="26" rx="6" fill="#10b981" stroke="#d1fae5" stroke-width="3.5"/>
      <rect x="-9" y="-32" width="18" height="64" rx="4" fill="#34d399"/>
      <rect x="-32" y="-9" width="64" height="18" rx="4" fill="#34d399"/>
      <circle cx="0" cy="0" r="7" fill="#fef08a"/>
    `,
  },
  {
    name: "PluribusInventory",
    id: "inventory",
    accentHex: "#fbbf24",
    ringGlow: "#2dd4bf",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="158" fill="none" stroke="#2dd4bf" stroke-opacity="0.16" stroke-width="2" stroke-dasharray="6 10"/>
    `,
    medallionSvg: `
      <!-- Adventurer Satchel / Unified Bag Clasp -->
      <path d="M-16 -24 C-16 -38, 16 -38, 16 -24" fill="none" stroke="#facc15" stroke-width="5.5" stroke-linecap="round"/>
      <rect x="-34" y="-20" width="68" height="52" rx="12" fill="#78350f" stroke="#fbbf24" stroke-width="4.5"/>
      <path d="M-34 -4 L0 8 L34 -4" fill="none" stroke="#fef08a" stroke-width="4" stroke-linejoin="round"/>
      <rect x="-9" y="2" width="18" height="14" rx="3" fill="#facc15" stroke="#451a03" stroke-width="2.5"/>
    `,
  },
  {
    name: "PluribusLoot",
    id: "loot",
    accentHex: "#c084fc",
    ringGlow: "#c084fc",
    infinityShiftY: -8,
    orbExtraSvg: `
      <polygon points="256,88 272,118 256,148 240,118" fill="#c084fc" opacity="0.22"/>
    `,
    medallionSvg: `
      <!-- Epic Treasure Chest & Codex Gem -->
      <rect x="-36" y="-12" width="72" height="44" rx="8" fill="#581c87" stroke="#facc15" stroke-width="4.5"/>
      <path d="M-36 -10 C-36 -30, 36 -30, 36 -10 Z" fill="#7e22ce" stroke="#facc15" stroke-width="4.5"/>
      <line x1="-36" y1="-8" x2="36" y2="-8" stroke="#fef08a" stroke-width="4"/>
      <polygon points="0,-20 11,-6 0,10 -11,-6" fill="#e9d5ff" stroke="#facc15" stroke-width="2.5"/>
    `,
  },
  {
    name: "PluribusNavigation",
    id: "navigation",
    accentHex: "#38bdf8",
    ringGlow: "#facc15",
    infinityShiftY: -8,
    orbExtraSvg: `
      <!-- Cardinal Compass Rose Ticks -->
      <g stroke="#facc15" stroke-opacity="0.38" stroke-width="3" stroke-linecap="round">
        <line x1="256" y1="74" x2="256" y2="104"/>
        <line x1="256" y1="408" x2="256" y2="438"/>
        <line x1="74" y1="256" x2="104" y2="256"/>
        <line x1="408" y1="256" x2="438" y2="256"/>
      </g>
    `,
    medallionSvg: `
      <!-- Golden Pathfinder Compass Needle -->
      <circle cx="0" cy="0" r="40" fill="none" stroke="#38bdf8" stroke-opacity="0.55" stroke-width="3" stroke-dasharray="5 5"/>
      <polygon points="0,-40 16,4 0,-5 -16,4" fill="#facc15" stroke="#fef9c3" stroke-width="2" stroke-linejoin="round"/>
      <polygon points="0,40 14,4 0,12 -14,4" fill="#38bdf8" stroke="#bae6fd" stroke-width="2" stroke-linejoin="round"/>
      <circle cx="0" cy="0" r="6" fill="#091122" stroke="#facc15" stroke-width="3"/>
    `,
  },
  {
    name: "PluribusRaid",
    id: "raid",
    accentHex: "#f87171",
    ringGlow: "#ef4444",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="162" fill="none" stroke="#f87171" stroke-opacity="0.22" stroke-width="3" stroke-dasharray="14 10"/>
    `,
    medallionSvg: `
      <!-- Crossed Forged Fantasy Raid Broadswords -->
      <g>
        <!-- Left-to-right sword -->
        <g transform="rotate(45)">
          <polygon points="0,-42 8,-24 6,16 -6,16 -8,-24" fill="#e2e8f0" stroke="#94a3b8" stroke-width="1.8" stroke-linejoin="round"/>
          <polygon points="0,-42 4,-24 3,16 0,16" fill="#ffffff" opacity="0.55"/>
          <line x1="0" y1="-30" x2="0" y2="12" stroke="#ef4444" stroke-width="2.4" stroke-linecap="round"/>
          <rect x="-15" y="15" width="30" height="6" rx="2.5" fill="#facc15" stroke="#78350f" stroke-width="1.8"/>
          <rect x="-4" y="21" width="8" height="14" rx="2" fill="#7f1d1d" stroke="#facc15" stroke-width="1.6"/>
          <circle cx="0" cy="37" r="4.5" fill="#facc15" stroke="#78350f" stroke-width="1.5"/>
        </g>
        <!-- Right-to-left sword -->
        <g transform="rotate(-45)">
          <polygon points="0,-42 8,-24 6,16 -6,16 -8,-24" fill="#e2e8f0" stroke="#94a3b8" stroke-width="1.8" stroke-linejoin="round"/>
          <polygon points="0,-42 4,-24 3,16 0,16" fill="#ffffff" opacity="0.55"/>
          <line x1="0" y1="-30" x2="0" y2="12" stroke="#ef4444" stroke-width="2.4" stroke-linecap="round"/>
          <rect x="-15" y="15" width="30" height="6" rx="2.5" fill="#facc15" stroke="#78350f" stroke-width="1.8"/>
          <rect x="-4" y="21" width="8" height="14" rx="2" fill="#7f1d1d" stroke="#facc15" stroke-width="1.6"/>
          <circle cx="0" cy="37" r="4.5" fill="#facc15" stroke="#78350f" stroke-width="1.5"/>
        </g>
        <circle cx="0" cy="-2" r="7.5" fill="#ef4444" stroke="#fef08a" stroke-width="2.5"/>
      </g>
    `,
  },
  {
    name: "PluribusTooltips",
    id: "tooltips",
    accentHex: "#38bdf8",
    ringGlow: "#818cf8",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="154" fill="none" stroke="#818cf8" stroke-opacity="0.18" stroke-width="2"/>
    `,
    medallionSvg: `
      <!-- Arcane Magnifying Lens & Info Rune (i) -->
      <line x1="15" y1="15" x2="38" y2="38" stroke="#facc15" stroke-width="10" stroke-linecap="round"/>
      <circle cx="-6" cy="-6" r="28" fill="#0f2544" stroke="#38bdf8" stroke-width="6"/>
      <circle cx="-6" cy="-18" r="4" fill="#fef08a"/>
      <line x1="-6" y1="-8" x2="-6" y2="10" stroke="#fef08a" stroke-width="6" stroke-linecap="round"/>
    `,
  },
  {
    name: "PluribusDB",
    id: "db",
    accentHex: "#fb923c",
    ringGlow: "#facc15",
    infinityShiftY: -8,
    orbExtraSvg: `
      <circle cx="256" cy="256" r="160" fill="none" stroke="#fb923c" stroke-opacity="0.2" stroke-width="2.5" stroke-dasharray="6 8"/>
    `,
    medallionSvg: `
      <!-- Stacked Crystalline Database Archive Discs -->
      <path d="M-32 14 L-32 24 C-32 34, 32 34, 32 24 L32 14" fill="#7c2d12" stroke="#fb923c" stroke-width="4"/>
      <path d="M-32 -2 L-32 12 C-32 22, 32 22, 32 12 L32 -2" fill="#9a3412" stroke="#fbbf24" stroke-width="4"/>
      <path d="M-32 -18 L-32 -4 C-32 6, 32 6, 32 -4 L32 -18" fill="#1e3a5f" stroke="#38bdf8" stroke-width="4"/>
      <ellipse cx="0" cy="-18" rx="32" ry="11" fill="#0ea5e9" stroke="#fef08a" stroke-width="3.5"/>
      <circle cx="0" cy="-18" r="4" fill="#fef08a"/>
    `,
  },
];

for (const spec of LOGO_SPECS) {
  const svg = buildLogoSvg(spec);
  fs.writeFileSync(path.join(TMP_SVG_DIR, `${spec.name}.svg`), svg, "utf8");
}

// ============================================================================
// 2. CURSEFORGE SUMMARIES & FULL PROJECT PAGE DESCRIPTIONS (12 MARKDOWN FILES)
// Every page explicitly thanks the projects and authors that inspired each part!
// ============================================================================

const PAGES = [
  {
    file: "PluribusSuite.md",
    title: "Pluribus Suite — Complete Modular Guild & Raid Ecosystem (Warcraft Forever 1.60.1)",
    logo: "logos/PluribusSuite.png",
    category: "Suite / Guild / Raid / Economy / Utility",
    deps: "Includes PluribusCore (required) + 10 independent toggleable sub-addons",
    summary:
      "Modular guild, raid, economy, healer, loot, inventory & navigation addon suite built from scratch for Warcraft Forever 1.60.1 (Interface 16001) with P2P Guild Hive sync.",
    body: `# Pluribus Suite — Warcraft Forever 1.60.1

**Pluribus Suite** is a modular, zero-taint World of Warcraft addon ecosystem crafted specifically for **Warcraft Forever 1.60.1 (\`Interface: 16001\`, Lua 5.1)**. Built around a lightweight Peer-to-Peer **Guild HiveMind** synchronization layer, it unifies guild management, raiding, boss mods, healing, economy, German-style guild taxes (*Finanzamt*), gear scoring, loot tables, unified bags, and Azeroth pathfinding into **11 clean, independently toggleable addons**.

> **Only \`PluribusCore\` is required.** Every other module can be enabled or disabled independently in WoW's AddOn menu — or installed à la carte from its individual CurseForge page.

---

## Included Addons in the Suite

| Addon | Focus | Key Features |
| :--- | :--- | :--- |
| **PluribusCore** *(Required)* | Core Hub & HiveMind | Shared P2P guild sync, unified UI framework, Settings Panel, Shortcut Cheat Sheet, Error Logger, Guild \`@Mentions\`, Leveling & Farming Guides, Native Guild Side Tabs |
| **PluribusEconomy** | Economy, AH & Finanzamt | Fast Auction House scanner & shopping lists, Guild Crafting & To-Do Planner (\`/todo\`), and **Finanzamt** German-style Guild Taxes (\`/finanzamt\`, \`/tax\`) |
| **PluribusGear** | Gear Scoring & XP Bar | Stat-weight gear upgrade advisor, bag upgrade arrows, floating Loot Tracker (\`/loottracker\`), and customizable XP Bar (\`/xpbar\`) |
| **PluribusGuild** | Guild Roster & LFG | Guild Roster Manager (\`/grm\`: alt linking, join/leave chronicle, inactivity, events) & Smart Guild LFG Board |
| **PluribusHealer** | Healing & Dispelling | Click-cast Raid Frames (\`/healbot\`), 1-click Decursive Micro Unit Frames (\`/decursive\`), and Line-of-Sight alerts |
| **PluribusInventory** | Bags, Mail & Provisions | Unified Bags & Alt Bank Viewer (\`/bags\`), Guild Mail (\`/mail\`), smart Food/Drink bar (\`/connoisseur\`), and Auto Restocker (\`/restocker\`) |
| **PluribusLoot** | Loot Tables & Codex | Dungeon/Raid/PvP/Crafting Loot Vault (\`/atlasloot\`), Attunement & Key Tracker, Dungeon Journal & Instance Atlas (\`/codex\`) |
| **PluribusNavigation** | Pathfinder & Guides | Multi-modal Azeroth Pathfinder, 3D Terrain Mesh, Compass HUD (\`/nav\`, \`/way\`), Dynamic Quest/To-Do Routes & Wayfinder Guides (\`/forever\`) |
| **PluribusRaid** | Raid, Boss Mods & DPS | Mob/Boss Warnings & Pull/Break Timers (\`/dbm\`), Raid Cooldowns, Ready Check & Marker Bar, Loot Queue/Auctions & DKP/CLM, Combat Meter (\`/dps\`), Open-World SOS (\`/sos\`) |
| **PluribusTooltips** | Tooltip Enrichment | Entity IDs (\`/idtip\`), AH pricing, Alt Bag counts, Gear upgrade % deltas, Loot drop sources & Quest-NPC tracking |
| **PluribusDB** | Offline 1.60.1 Database | Strictly filtered Warcraft Forever 1.60.1 offline database (Items, Quests, NPCs, Gathering Nodes, Spells, Terrain NavMesh, Gear Rankings, Guides & DBM Abilities) |

---

## Highlights & Design Principles

- **Native Warcraft Forever 1.60.1 Support**: Built for Lua 5.1 and \`Interface: 16001\`, strictly avoiding blocked/tainted Blizzard APIs and protected combat lockdown mutations.
- **Peer-to-Peer Guild HiveMind**: Automatically shares AH market snapshots, guild professions, alts, calendar events, tax ledgers, raid assignments, and crafting requests across guild members via throttled \`SendAddonMessage\` bursts.
- **Full German & English Localization**: Automatically adapts to \`deDE\` and \`enUS\`/\`enGB\` clients.
- **Clean, Uncluttered UI**: Central configuration lives exclusively in the Settings Panel, with dedicated Minimap buttons, a built-in **Shortcuts Cheat Sheet**, drag-and-drop / item-link / player-name autocompletion across inputs, and lightweight slash commands.

---

## Quick Installation

1. Download the Pluribus Suite ZIP archive.
2. Extract all \`Pluribus*\` folders (\`PluribusCore\`, \`PluribusEconomy\`, \`PluribusDB\`, etc.) directly into your \`Warcraft Forever/Interface/AddOns/\` directory. *(Do not copy \`CurseForge_Assets/\` or \`tools/\` into \`Interface/AddOns/\`.)*
3. Log in and type \`/pluribus\` (or click the **Pluribus Orb** minimap button) to open the hub.

---

## Acknowledgments & Special Thanks

The Pluribus Suite is an original, from-scratch Lua 5.1 implementation tailored for Warcraft Forever 1.60.1, deeply inspired by the pioneering work of legendary World of Warcraft addon creators and open-source communities. Our sincere thanks go to:

- **Auctionator & Baganator** — *plusmouse*, *borjamacare*, and *flow0284*
- **Finanzamt – Guild Taxes, German Style** — the *Finanzamt* CurseForge project & author
- **TradeSkillMaster (TSM)** — the *TSM Team* (*Gumdrops*, *Resike*, *h3ggers*, *SigSigTSM*)
- **Sharpie's Gear Judge** — *Supersharpie*
- **Pawn** — *TravisSpomer (Vger)*
- **Guild Roster Manager (GRM)** — *codingasahobby*
- **LFG Group Bulletin Board** — *Vysci*
- **HealBot Continued** — *StrifeCUK* (and original creators *Holgaards* & *Zebra*)
- **Decursive** — *Archarodim*
- **Bagnon / BagBrother** — *jaliborc* and *Tuller*
- **Connoisseur** — *gogo1951*
- **Auto Restocker / Restocker Classic** — *ChiliFajita*, *rainfordays*, and *kvakvs*
- **Postal** — *Ammo*, *Rabbit*, *Grennon*, *Mikk*, *oscarucb*, *Jonny*, *Xinhuan*, and *paradosi*
- **AtlasLootClassic** — *Hoizame*, *Lag123*, and *Okrah*
- **Atlas** — *Daniel Gilbert*, *arithmandar*, *loglow_*, *Lothaer*, and *Otari*
- **Attune** — *CixiDelmont*
- **TomTom & HereBeDragons** — *jnwhiteh* and *Nevcairiel*
- **Guidelime** — *rickrob (Borick)*
- **Questie** — the *Questie Team* (*BreakBB*, *Schaka*, and open-source contributors)
- **Deadly Boss Mods (DBM)** — *MysticalOS (Adam)* and the DBM Team
- **Method Raid Tools (MRT / Exorsus Raid Tools)** — *Shantalya*, *Method*, and *ExoJdi*
- **Classic Loot Manager (CLM)** — *LantisNT*
- **Details! Damage Meter** — *Terciob (Tercio Jose)*
- **idTip** — *silv3rwind* and *chrisdottech* (*idTip Community Fork*)
- **BugSack & BugGrabber** — *Funkeh (funkydude)*
- **Titan Panel** — *HonorGoG* and contributors
- **Wowhead** — for the invaluable Classic & Forever community database reference

Thank you to all of these authors and communities for shaping decades of World of Warcraft quality-of-life!`,
  },
  {
    file: "PluribusCore.md",
    title: "Pluribus Core — Guild HiveMind Framework & Unified Hub",
    logo: "logos/PluribusCore.png",
    category: "Libraries / Utility / Guild",
    deps: "Required by all Pluribus sub-addons · Optional: PluribusDB",
    summary:
      "Required core library & hub for the Pluribus Suite (Warcraft Forever 1.60.1): P2P Guild HiveMind sync, UI framework, Settings Panel, @Mentions & Leveling Guides.",
    body: `# Pluribus Core

**Pluribus Core** is the required foundation of the **Pluribus Addon Suite** for **Warcraft Forever 1.60.1 (\`Interface: 16001\`)**. It provides the shared Peer-to-Peer **Guild HiveMind** networking bus, a unified taint-free UI framework, centralized configuration, error diagnostics, smart Guild \`@Mentions\`, and distributed Leveling, Dungeon Attunement & Class Quest Guides.

---

## Key Features

- **Guild HiveMind P2P Communication**: Rate-limited, queue-managed \`SendAddonMessage\` synchronization that shares guild data seamlessly across online guildmates without chat spam or disconnects.
- **Unified Hub & Native Guild Side Tabs**: Access all installed Pluribus modules from one clean dashboard (\`/pluribus\`, \`/hive\`), via customizable Minimap buttons, or through non-intrusive tabs attached to Blizzard's native Guild window.
- **Centralized Settings Panel & Shortcut Cheat Sheet**: Every module's configuration lives cleanly in one searchable Settings Panel, paired with a quick-reference **Shortcuts Cheat Sheet** so you never have to memorize slash commands.
- **Smart Input Autocomplete & Linking**: Shared input widgets supporting item drag-and-drop, Shift-click item linking, item-name autocompletion, and guild/party player-name autocompletion across the entire suite.
- **Guild \`@Mentions\`**: Get subtle audio/visual callouts when guildmates mention your name, alts, or \`@guild\` / \`@officers\` in chat.
- **Distributed Leveling, Class Quest & Attunement Guides**: Built-in progression guides covering optimal leveling zones, spell-granting Class Quests for all 9 classes, and Dungeon/Quest/Raid Keys & Attunements.
- **Diagnostic Error Logger & Profiler**: Captures Lua errors cleanly (\`/plberrors\`) and monitors addon memory/CPU overhead without interrupting gameplay.
- **German & English Localization**: Full \`deDE\` and \`enUS\`/\`enGB\` UI support out of the box.

---

## Slash Commands

- \`/pluribus\` or \`/hive\` — Open the Pluribus Hub
- \`/plberrors [clear|test]\` — Inspect or clear captured error diagnostics
- \`/guides\` — Jump directly to Leveling, Class Quest & Attunement Guides

---

## Acknowledgments & Special Thanks

Pluribus Core is built from scratch in Lua 5.1 for Warcraft Forever 1.60.1, inspired by the architectural excellence of core World of Warcraft community projects:

- **BugSack & BugGrabber** by *Funkeh (funkydude)* — for inspiring clean, non-intrusive Lua error capture and diagnostic review.
- **Titan Panel** by *HonorGoG* & contributors — for inspiring unified hub access and quick utility readouts.
- **Questie** by the *Questie Team* (*BreakBB*, *Schaka* & contributors) — for inspiring clean quest-log integration and objective tracking interoperability.
- **Ace3, LibStub, CallbackHandler & LibDataBroker** (*Nevcairiel*, *Kaelten*, *Cladhaire*, *Tekkub*, *Elkano* & contributors) — for establishing the modular event-driven WoW addon architecture conventions that inspired Pluribus's shared core design.

Thank you to these authors and the broader WoW addon community!`,
  },
  {
    file: "PluribusEconomy.md",
    title: "Pluribus Economy — AH Market, Guild Professions & Guild Treasury",
    logo: "logos/PluribusEconomy.png",
    category: "Auctions & Economy / Professions",
    deps: "Requires: PluribusCore · Optional: PluribusDB",
    summary:
      "Guild-synced Auction House pricing, Pluribus Market selling & shopping lists, Professions & To-Do crafting planner (/todo), and Guild Treasury taxes (/finanzamt).",
    body: `# Pluribus Economy & Professions

**Pluribus Economy** is an original, from-scratch Lua 5.1 economy addon for **Warcraft Forever 1.60.1** (GPLv3 licensed, zero third-party code). It combines fast guild-synced Auction House pricing, selling, and shopping lists (**Pluribus Market**) with a shared Profession & Crafting To-Do Planner and a German-style **Finanzamt** Guild Tax Office.

---

## Key Features

### Pluribus Market — Auction House Tools & Shopping Lists
- **Guild-Synced AH Price Database**: Scan the Auction House once and share min-buyout & market trend prices automatically with your entire guild via HiveMind P2P (with optional read-only interoperability if another AH addon is installed).
- **Fast Selling, Undercut Checking & Shopping Lists**: Quickly post bag items via Alt+Click, manage custom shopping lists synced with your crafting To-Do list, scan disenchant deals, and inspect multi-day price history directly inside the Economy hub or item tooltips.

### Guild Professions & To-Do Crafting Planner (\`/todo\`)
- **Shared Guild Recipe Book**: Search who in your guild can craft any Enchant, Flask, Armor, or Engineering gadget — even when they are offline or on an alt.
- **Crafting & Shopping To-Do List**: Queue target items, break them down into raw materials, and cross-reference prices and alt bank stock.

### Finanzamt — Guild Treasury & Tax Ledger (\`/finanzamt\`, \`/tax\`)
- **Detailed *Steuerbescheid* (Tax Assessment)**: View your Steuernummer, Steuerklasse, Status-Stempel (\`QUITT\`, \`OFFEN\`, \`ÜBERFÄLLIG\`, \`FAHNDUNG\`, \`BEFREIT\`, \`KLEINBETRAG\`), Brutto-Einnahmen, absetzbare Werbungskosten, Grundfreibetrag, and itemized tax breakdown.
- **Progressive or Flat Tariffs + Sondersteuern**: Configure 4-bracket progressive or flat income tax (ESt), separate Auction House Gewerbe-/Umsatzsteuer, Solidaritätszuschlag (Soli), **Grundfreibetrag**, **Stufen-Freibetrag** (Twink protection), **Kleinbetragsgrenze**, **Haustiersteuer** (Hunter/Warlock pets & companions), **Reittier-/Luxussteuer**, and **Säumniszuschlag** (late fees) — all synced across the guild.
- **Automatic Werbungskosten Deductions**: Repairs, flight paths, and merchant consumables/reagents are automatically deducted at your guild's configured quota (50% / 75% / 100%).
- **1-Click Guild Bank Payment & Steuerfahndung**: Pay your exact balance directly into the Guild Bank via the attached treasury bar, monitor guild compliance in **Gilden-Kasse**, and review your **Einnahmen & Bilanz** (EÜR & Gold/hr).

---

## Slash Commands

- \`/finanzamt [bescheid|kasse|bilanz|journal|reset]\` — Open Guild Treasury views or reset session cashflow
- \`/tax\` — Open your personal Steuerbescheid
- \`/todo\` — Open the Guild Professions & Crafting To-Do Planner`,
  },
  {
    file: "PluribusGear.md",
    title: "Pluribus Gear — GearAdvisor Stat Weights, Loot Tracker & XP Bar",
    logo: "logos/PluribusGear.png",
    category: "Equipment / Interface Enhancements",
    deps: "Requires: PluribusCore",
    summary:
      "Class & spec stat-weight GearAdvisor with bag upgrade arrows, floating Loot Tracker (/loottracker) & customizable XP/Rep Bar (/xpbar) for Warcraft Forever 1.60.1.",
    body: `# Pluribus Gear & XP Bar

**Pluribus Gear** brings instant gear-upgrade clarity, a clean floating Loot Tracker, and a sleek customizable Experience Bar to **Warcraft Forever 1.60.1**.

---

## Key Features

- **Class & Spec Stat-Weight GearAdvisor**: Automatically evaluates equipment drops, quest rewards, and bag items against your currently equipped gear using class- and role-tuned stat weights.
- **Bag Upgrade Arrows & Tooltip Deltas**: Instantly spot green upgrade indicators on bag slots and see exact percentage upgrade scores in item tooltips.
- **Floating Loot Tracker (\`/loottracker\`)**: Compact, movable on-screen feed showing recent drops, upgrade alerts, and quick loot roll visibility — accessible via its dedicated Minimap button without cluttering the main menu.
- **Customizable XP Bar (\`/xpbar\`)**: Clean, low-profile Experience & Rested-XP progress bar with XP/hour, time-to-level estimates, and session tracking.

---

## Slash Commands

- \`/gearadvisor\` — Open GearAdvisor & spec weight configuration
- \`/loottracker\` (or \`/lt\`, \`/lootfeed\`) — Toggle the floating Loot Tracker window
- \`/xpbar\` — Toggle or configure the custom XP Bar

---

## Acknowledgments & Special Thanks

Pluribus Gear is built from scratch for Warcraft Forever 1.60.1 and gratefully acknowledges the addons that inspired its design:

- **Sharpie's Gear Judge** by *Supersharpie* — thank you for pioneering readable, practical Classic gear evaluation and upgrade tracking.
- **Pawn** by *TravisSpomer (Vger)* — thank you for creating the iconic stat-weight scale system, green upgrade arrows, and instant tooltip upgrade percentages that WoW players love.

Thank you to *Supersharpie* and *TravisSpomer (Vger)* for their lasting contributions to the WoW community!`,
  },
  {
    file: "PluribusGuild.md",
    title: "Pluribus Guild — Guild Roster Manager (GRM) & Smart Guild LFG",
    logo: "logos/PluribusGuild.png",
    category: "Guild / Social",
    deps: "Requires: PluribusCore",
    summary:
      "Guild Roster Manager (/grm) with alt linking, join/leave chronicle, inactivity tracker & guild calendar, paired with a Smart Guild LFG Board for Warcraft Forever 1.60.1.",
    body: `# Pluribus Guild & LFG

**Pluribus Guild** gives Guild Masters, Officers, and members deep visibility into their community on **Warcraft Forever 1.60.1** — combining comprehensive roster history and alt management with a fast Guild Looking-For-Group board.

---

## Key Features

### Guild Roster Manager (\`/grm\`)
- **Main & Alt Linking**: Link characters to their main so everyone immediately knows who is behind every alt across the roster, chat, and guild tools.
- **Join, Leave, Promotion & Ban Chronicle**: Automatically logs roster changes, rank promotions, and member tenure with guild-wide HiveMind sync.
- **Inactivity & Birthday / Anniversary Tracker**: Spot long-inactive characters cleanly for officer roster hygiene and celebrate guild milestones.
- **Guild Events & Raid Calendar**: Schedule dungeon runs, raids, and guild events visible to all synced members.

### Smart Guild LFG Board
- **Dungeon & Raid Group Finder**: Post or join guild runs with role indicators (Tank / Healer / DPS), level ranges, and instant whispers/invites.
- **Chat-Aware Filtering**: Highlights relevant dungeon groups without drowning in world chat noise.

---

## Slash Commands

- \`/grm\` — Open the Guild Roster Manager
- \`/pluribus\` — Open the Guild Hub (Roster, Overview, Guild Mail & Smart LFG)

---

## Acknowledgments & Special Thanks

Pluribus Guild is written from scratch in Lua 5.1 for Warcraft Forever 1.60.1, inspired by two cornerstone social addons:

- **Guild Roster Manager (GRM)** by *codingasahobby* — thank you for inspiring alt linking, join/leave chronicles, inactivity auditing, and rich guild history management.
- **LFG Group Bulletin Board** by *Vysci* — thank you for setting the standard for clean, readable dungeon & raid group boards in Classic WoW.

Our sincere appreciation goes to *codingasahobby* and *Vysci* for their work for the WoW guild community!`,
  },
  {
    file: "PluribusHealer.md",
    title: "Pluribus Healer — HealBot Click-Cast Frames & Decursive Cleanse",
    logo: "logos/PluribusHealer.png",
    category: "Healing / Unit Frames / Raid",
    deps: "Requires: PluribusCore",
    summary:
      "Click-casting HealBot raid frames, 1-click Decursive cleanse micro-frames & Line-of-Sight alerts (/healbot, /decursive) engineered for Warcraft Forever 1.60.1.",
    body: `# Pluribus Healer

**Pluribus Healer** delivers responsive, combat-safe click-casting raid frames and 1-click affliction cleansing tailored for **Warcraft Forever 1.60.1 (\`Interface: 16001\`)**. Packaged as a standalone toggleable module so healers can enable or update it independently of the rest of the suite.

---

## Key Features

- **Click-Cast Raid & Party Frames (\`/healbot\`)**: Bind left/right/middle clicks and Shift/Ctrl/Alt modifiers to class-specific heals, shields, HoTs, and utility spells with smart rank/spell presets.
- **Decursive 1-Click Cleanse Grid (\`/decursive\`)**: Compact Micro Unit Frames (MUF) that immediately highlight dispellable Magic, Curse, Poison, and Disease debuffs matching your class toolkit, with audio/visual alerts.
- **Line-of-Sight & Range Feedback**: Visual dimming for out-of-range allies plus optional Line-of-Sight warning whispers when a target blocks a heal.
- **Private Tank Tracking, Skins & Test Mode**: Pin Main Tanks, switch visual skins, lock grid positioning, and preview 5/10/20/40-player layouts safely out of combat (\`/hb test 20\`).
- **Combat-Lockdown Safe**: All secure frame attributes are configured cleanly out of combat with zero Blizzard UI taint.

---

## Slash Commands

- \`/healbot\` or \`/hb\` — Open HealBot settings & frame controls
- \`/hb test <5|10|20|40|off>\` — Preview party or raid grid layouts
- \`/hb tank [Name]\` — Toggle a player as a Private Tank
- \`/hb skin <name>\` · \`/hb reset\` · \`/hb stats\` — Switch skins, reset class defaults, or view healing stats
- \`/decursive\` — Toggle the compact Decursive cleanse grid

---

## Acknowledgments & Special Thanks

Pluribus Healer is an original Lua 5.1 implementation for Warcraft Forever 1.60.1 inspired by two of the most beloved healing addons in WoW history:

- **HealBot Continued** by *StrifeCUK* (and original creators *Holgaards* & *Zebra*) — thank you for over two decades of click-casting raid frame innovation and healer ergonomics.
- **Decursive** by *Archarodim* — thank you for pioneering the iconic Micro Unit Frame (MUF) affliction grid and effortless 1-click raid cleansing workflow.

Deepest thanks to *StrifeCUK*, *Holgaards*, *Zebra*, and *Archarodim* for keeping countless raids alive!`,
  },
  {
    file: "PluribusInventory.md",
    title: "Pluribus Inventory — Unified Bags, Alt Viewer, Guild Mail, Connoisseur & Restocker",
    logo: "logos/PluribusInventory.png",
    category: "Inventory / Bags / Mail",
    deps: "Requires: PluribusCore",
    summary:
      "Unified Bags & Alt/Bank Viewer (/bags), Guild Mail (/mail), Connoisseur smart food/drink bar (/connoisseur) & Auto Restocker (/restocker) for Warcraft Forever 1.60.1.",
    body: `# Pluribus Inventory & Provisions

**Pluribus Inventory** streamlines everything you carry, store, mail, eat, and restock in **Warcraft Forever 1.60.1**.

---

## Key Features

- **Unified Bags, Bank & Alt Inventory Viewer (\`/bags\`)**: View all bags in one crisp, searchable, categorized window — plus inspect your Bank, Guild Bank (with integrated Finanzamt 1-click tax strip), and every Alt's bags & gold from anywhere in Azeroth.
- **Guild Mail Hub (\`/mail\`)**: Quick guild-member autocomplete, easy item/gold mailing, and integrated Finanzamt reminder support.
- **Connoisseur Smart Food & Drink Bar (\`/connoisseur\`)**: Automatically scans your bags for your best level-appropriate food, water, conjured refreshments, and health/mana potions — giving you clean, combat-safe quick-use buttons.
- **Auto Restocker (\`/restocker\`)**: Define per-character shopping quotas for reagents, ammo, potions, poisons, food, and water; automatically tops off your bags when visiting vendors, with simple profile export/import (\`/restock export\`, \`/restock import\`).

---

## Slash Commands

- \`/bags\` (or \`/hivebags\`, \`/altbags\`) — Open the Unified Bags & Alt Inventory Viewer
- \`/mail\` (or \`/guildmail\`) — Open Guild Mail
- \`/connoisseur\` — Toggle or configure the smart Food & Drink bar
- \`/restocker\` · \`/restock export\` · \`/restock import <Code>\` — Manage Auto Restocker lists

---

## Acknowledgments & Special Thanks

Pluribus Inventory is written from scratch in Lua 5.1 for Warcraft Forever 1.60.1, inspired by these outstanding inventory and convenience addons:

- **Baganator** by *plusmouse* — thank you for inspiring modern, ultra-fast unified bag views, cross-character inventory tracking, and clean Guild Bank integration.
- **Bagnon & BagBrother** by *jaliborc* and *Tuller* — thank you for pioneering the all-in-one bag & offline alt/bank cache concept in World of Warcraft.
- **Connoisseur** by *gogo1951* — thank you for the smart best-food/best-water automatic consumable selection concept.
- **Auto Restocker / Restocker Classic** by *ChiliFajita*, *rainfordays*, and *kvakvs* — thank you for inspiring effortless automatic reagent, ammo, and consumable vendor restocking.
- **Postal** by *Ammo*, *Rabbit*, *Grennon*, *Mikk*, *oscarucb*, *Jonny*, *Xinhuan*, and *paradosi* — thank you for inspiring smoother guild mailbox autocomplete and mass mail handling.

Huge thanks to all of these developers for saving players countless hours at bags, vendors, and mailboxes!`,
  },
  {
    file: "PluribusLoot.md",
    title: "Pluribus Loot — AtlasLoot Forever & Codex Attunement Tracker",
    logo: "logos/PluribusLoot.png",
    category: "Loot / Boss Encounters / Quests",
    deps: "Requires: PluribusCore · Optional: PluribusDB",
    summary:
      "Browse Dungeon, Raid, PvP & Crafting loot tables (/atlasloot) plus track Dungeon Keys, Attunements & Instance Codex (/codex) for Warcraft Forever 1.60.1.",
    body: `# Pluribus Loot & Codex

**Pluribus Loot** is your complete in-game treasure vault and instance progression companion for **Warcraft Forever 1.60.1**.

---

## Key Features

- **AtlasLoot Forever Vault (\`/atlasloot\`)**: Browse boss-by-boss loot tables for Dungeons, Raids, World Bosses, PvP rewards, Reputation vendors, and Crafting sets with instant search, item tooltips, and GearAdvisor upgrade integration.
- **Codex Attunement & Key Tracker (\`/codex\`)**: Track your live character progress through every major Dungeon Key and Raid Attunement quest chain (Scarlet Key, Skeleton Key, Shadowforge Key, Key to the City, Crescent Key, Scepter of Celebras, Mallet of Zul'Farrak, Drakefire Amulet / Onyxia, Seal of Ascension / UBRS, Molten Core, Blackwing Lair, Naxxramas, and more).
- **Dungeon Journal & Instance Atlas**: Quickly inspect instance level ranges, boss lists, entrance locations, and relevant dungeon quests in one clean window.
- **Guild Attunement Visibility**: Share attunement readiness with raid leaders through the HiveMind network.

---

## Slash Commands

- \`/atlasloot\` — Open the AtlasLoot Forever Loot Browser
- \`/codex\` — Open the Attunement Tracker, Dungeon Journal & Instance Atlas

---

## Acknowledgments & Special Thanks

Pluribus Loot is an original Lua 5.1 addon crafted for Warcraft Forever 1.60.1, deeply grateful to the iconic loot and progression projects that inspired it:

- **AtlasLootClassic** by *Hoizame*, *Lag123*, and *Okrah* — thank you for building the definitive in-game boss loot browser that every Classic player relies on.
- **Attune** by *CixiDelmont* — thank you for inspiring clear, step-by-step Dungeon & Raid attunement progress tracking and guild readiness checks.
- **Atlas** by *Daniel Gilbert*, *arithmandar*, *loglow_*, *Lothaer*, and *Otari* — thank you for pioneering in-game instance maps and dungeon reference guides.

Thank you to all of these creators for making Azeroth's dungeons and raids a joy to explore!`,
  },
  {
    file: "PluribusNavigation.md",
    title: "Pluribus Navigation — Azeroth Pathfinder, Compass HUD & Wayfinder Guides",
    logo: "logos/PluribusNavigation.png",
    category: "Map & Minimap / Questing / Leveling",
    deps: "Requires: PluribusCore · Optional: PluribusDB",
    summary:
      "Multi-modal Azeroth Pathfinder, 3D Terrain NavMesh, Compass Arrow HUD (/way, /nav), Dynamic Quest/To-Do Routing & Wayfinder Guides (/forever) for Warcraft Forever 1.60.1.",
    body: `# Pluribus Navigation & Guides

**Pluribus Navigation** brings intelligent cross-continent pathfinding, a crisp directional Compass Arrow HUD, dynamic quest/crafting routing, and **Wayfinder Forever** guides to **Warcraft Forever 1.60.1**.

---

## Key Features

- **Multi-Modal Azeroth Pathfinder**: Computes optimal routes across zones and continents combining walking, flight paths, boats, zeppelins, and portals, backed by an extracted 3D terrain NavMesh.
- **Compass Arrow HUD (\`/way\`, \`/nav\`)**: Lightweight, movable directional arrow displaying distance, ETA, and next transit step — with zero bloat (manual coordinate entry stays cleanly in \`/way <x> <y> [label]\`).
- **Live Guild Transit Tracker**: Shares active boat and zeppelin arrival timings with synced guildmates.
- **Dynamic Quest & To-Do Route Optimizer**: Automatically sequences your active quest objectives and Economy To-Do farming stops into an efficient loop.
- **Wayfinder Forever Guides (\`/forever\`)**: Faction-aware leveling, farming, Dungeon Attunement, and spell-granting Class Quest walkthroughs with clickable waypoint steps.

---

## Slash Commands

- \`/way <x> <y> [Name]\` (or \`/way <Zone> <x> <y> [Name]\`) — Set a custom waypoint on the Compass HUD
- \`/nav\` — Open the Navigation & Pathfinder hub
- \`/forever\` — Open Wayfinder Forever Leveling & Farming Guides

---

## Acknowledgments & Special Thanks

Pluribus Navigation is an original Lua 5.1 implementation for Warcraft Forever 1.60.1, inspired by the legendary navigation and leveling-guide community:

- **TomTom** by *jnwhiteh* — thank you for inventing the iconic \`/way\` syntax and directional crazy-arrow HUD that became universal across World of Warcraft.
- **HereBeDragons** by *Nevcairiel* — thank you for establishing clean, accurate Azeroth coordinate and world-map projection principles.
- **Guidelime** by *rickrob (Borick)* — thank you for inspiring structured, step-by-step in-game Classic leveling and progression guides.
- **Questie** by the *Questie Team* (*BreakBB*, *Schaka* & contributors) — thank you for inspiring quest-objective coordinate resolution and quest-chain awareness.

Thank you to *jnwhiteh*, *Nevcairiel*, *rickrob*, and the *Questie Team* for helping millions of adventurers find their way across Azeroth!`,
  },
  {
    file: "PluribusRaid.md",
    title: "Pluribus Raid — Boss & Mob Warnings (DBM), Raid Command, Cooldowns & DPS Meter",
    logo: "logos/PluribusRaid.png",
    category: "Raid / Boss Encounters / Combat",
    deps: "Requires: PluribusCore · Optional: PluribusDB",
    summary:
      "Spell-driven Mob & Boss Warnings with audio alerts (/dbm), Raid Cooldowns, Loot Auction Queue & DKP/CLM, Combat Meter (/dps) & Open-World SOS for Warcraft Forever 1.60.1.",
    body: `# Pluribus Raid & Boss Mods

**Pluribus Raid** equips raid leaders and raiders with everything needed for dungeon and raid mastery on **Warcraft Forever 1.60.1** — from proactive mob & boss ability warnings to raid cooldown tracking, automated loot auction queues, combat metering, and open-world distress flares.

---

## Key Features

- **Deadly Boss & Mob Warnings (\`/dbm\`)**: Data-driven ability warnings and audio alerts for dangerous dungeon & open-world mob casts (interruptible heals, fears, polymorphs, deadly AoEs, enrages, dispellable curses/debuffs) generated cleanly from the Forever 1.60.1 database — plus guild-synced Pull Timers (\`/dbm pull\`), Break Timers (\`/dbm break\`), custom Raid Timers (\`/dbm raidtimer\`), and Range Radar (\`/range\`).
- **Automated Raid Loot Queue & Auction / CLM-DKP**: Looted raid items are automatically queued for distribution; out of combat, a discreet quick-open auction button appears so officers can launch auctions, track DKP/EPGP/CLM rosters, and assign loot with drag-and-drop, Shift-click item links, and player/item autocomplete.
- **Live Raid Cooldowns, Ready Check & World/Target Marker Bar**: Monitor Battle Res, Innervate, Shield Wall, Tranquility, Bloodlust/Heroism, and major utility cooldowns across the raid in real time.
- **Lightweight Combat Meter (\`/dps\`)**: Track real-time DPS, HPS, and encounter breakdowns in a clean, minimal window without frame drops.
- **Open-World Distress Beacon (\`/sos\`)**: Call nearby guildmates for backup when ambushed in PvP or facing elite world quests, complete with live zone coordinates.

---

## Slash Commands

- \`/dbm pull <sec>\` · \`/dbm break <min>\` — Start a synced Pull or Break timer
- \`/dbm timer <sec> <Text>\` · \`/dbm raidtimer <sec> <Text>\` — Start a local or raid-wide custom timer
- \`/dbm test\` · \`/dbm clear\` · \`/range <yards>\` — Test warnings, clear timers, or open Range Radar
- \`/dps\` — Toggle the Combat Meter
- \`/sos\` — Broadcast an Open-World Guild SOS alert

---

## Acknowledgments & Special Thanks

Pluribus Raid is written from scratch in Lua 5.1 for Warcraft Forever 1.60.1 and proudly thanks the legendary raiding addons that inspired its toolkit:

- **Deadly Boss Mods (DBM)** by *MysticalOS (Adam)* and the DBM Team — thank you for defining boss timers, pull/break bars, range radars, and life-saving encounter warnings across WoW history.
- **Method Raid Tools (MRT / Exorsus Raid Tools)** by *Shantalya*, *Method*, and *ExoJdi* — thank you for inspiring live raid cooldown trackers, ready-check inspection, and raid leadership utilities.
- **Classic Loot Manager (CLM / Core Loot Manager)** by *LantisNT* — thank you for inspiring transparent raid loot queues, auction workflows, and guild DKP/roster management.
- **Details! Damage Meter** by *Terciob (Tercio Jose)* — thank you for setting the benchmark for clean, readable combat analytics and DPS/HPS meters.

Huge thanks to *MysticalOS*, *Shantalya*, *ExoJdi*, *LantisNT*, and *Terciob* for elevating World of Warcraft raiding for everyone!`,
  },
  {
    file: "PluribusTooltips.md",
    title: "Pluribus Tooltips — idTip Entity IDs & Smart Guild Tooltip Enrichment",
    logo: "logos/PluribusTooltips.png",
    category: "Tooltip / Utility",
    deps: "Requires: PluribusCore · Optional: PluribusDB",
    summary:
      "Entity IDs (Item, Spell, NPC, Quest via /idtip) plus guild AH pricing, Alt Bag counts, GearAdvisor upgrade %, Loot drop sources & Quest-NPC notes for Warcraft Forever 1.60.1.",
    body: `# Pluribus Tooltips

**Pluribus Tooltips** enriches Blizzard's native \`GameTooltip\` on **Warcraft Forever 1.60.1** with crisp, compact, non-tainting metadata — packaged as an independent addon so it can be toggled cleanly anytime.

---

## Key Features

- **Entity IDs (\`/idtip\`)**: Display Item IDs, Spell IDs, NPC IDs, Buff/Debuff Aura IDs, and Quest IDs directly on tooltips (toggleable anytime via \`/idtip\` or Settings).
- **Guild AH Market Prices**: Shows guild-synced Auction House buyout & vendor values right on item hover (when \`PluribusEconomy\` is active).
- **Cross-Character Inventory Counts**: See at a glance how many copies of an item sit in your Bank, Guild Bank, or across your Alts (when \`PluribusInventory\` is active).
- **GearAdvisor Upgrade Percentages**: Instant green/red upgrade comparison scores for your current class & spec (when \`PluribusGear\` is active).
- **AtlasLoot Drop Sources & Quest-NPC Learning**: Displays boss drop sources and highlights quest-related NPCs as you explore Azeroth.

---

## Slash Commands

- \`/idtip\` — Instantly toggle numeric Item/Spell/NPC/Quest ID lines on tooltips

---

## Acknowledgments & Special Thanks

Pluribus Tooltips is an original Lua 5.1 implementation for Warcraft Forever 1.60.1 inspired by these invaluable tooltip addons:

- **idTip** by *silv3rwind* and **idTip Community Fork** by *chrisdottech* — thank you for creating the clean, indispensable numeric ID tooltip format trusted by players and addon developers alike.
- **Auctionator & Baganator** by *plusmouse* — thank you for inspiring crisp inline Auction House price and cross-alt bag-count tooltip lines.
- **Questie** by the *Questie Team* (*BreakBB*, *Schaka* & contributors) — thank you for inspiring quest-objective NPC tooltip annotations.

Thank you to *silv3rwind*, *chrisdottech*, *plusmouse*, and the *Questie Team*!`,
  },
  {
    file: "PluribusDB.md",
    title: "Pluribus DB — Standalone Warcraft Forever 1.60.1 Offline Database",
    logo: "logos/PluribusDB.png",
    category: "Data / Libraries / Questing",
    deps: "Standalone Data Pack (Optional dependency for PluribusCore, Economy, Gear, Loot, Navigation, Raid & Tooltips)",
    summary:
      "Multi-source offline Warcraft Forever 1.60.1 database: Items, Quests, NPCs, Gathering Nodes, Spells, Terrain NavMesh, Gear Rankings, Leveling Guides & DBM Abilities.",
    body: `# Pluribus DB (Warcraft Forever 1.60.1)

**Pluribus DB** is the standalone multi-source offline reference database for the **Pluribus Addon Suite**, compiled from Warcraft Forever DB2 tables, in-game community DataDumps, and community knowledge bases — strictly filtered for **Warcraft Forever 1.60.1 (\`Interface: 16001\`)** so zero Season of Discovery, Burning Crusade, or non-Forever data leaks into your game.

---

## Included Data Modules

- **Items, Quests, NPCs, Objects & Spells**: Fast indexed Lua tables powering offline search, item autocompletion, quest chains, and gathering nodes.
- **Extracted Azeroth Terrain NavMesh**: Supports multi-modal cross-continent routing in \`PluribusNavigation\`.
- **Leveling, Class Quest & Attunement Guides**: Structured progression routes covering faction-aware leveling, spell-granting Class Quests for all 9 classes, and Dungeon/Raid Keys & Attunements.
- **Gear Simulation Rankings**: Pre-simulated gear, set-bonus, talent, and spell rankings supporting \`PluribusGear\` stat-weight evaluations.
- **Mob & Boss Ability Table (\`DBMAbilities.lua\`)**: Python-compiled dangerous dungeon and world-mob abilities powering \`PluribusRaid\` warnings without relying on outdated raid databases.

---

## Why Standalone?

Separating heavy static data into \`PluribusDB\` keeps \`PluribusCore\` and every functional addon ultra-lightweight, speeds up code updates, and allows independent database refreshes from multiple sources without touching addon logic.

---

## Acknowledgments & Special Thanks

Pluribus DB is compiled specifically for Warcraft Forever 1.60.1 with deep gratitude to the data pioneers of the World of Warcraft community:

- **Wowhead** (and the entire Wowhead Classic community) — thank you for maintaining an extraordinary, community-verified item, quest, NPC, spell, and object knowledge base.
- **Questie** by the *Questie Team* (*BreakBB*, *Schaka* & contributors) — thank you for demonstrating how compact, cleanly indexed offline Lua tables can deliver instant quest and NPC lookups in Classic clients.
- **AtlasLootClassic** (*Hoizame*, *Lag123*, *Okrah*) & **Guidelime** (*rickrob*) — thank you for inspiring structured offline loot and leveling-guide data packs.

Thank you to every community contributor and data archivist who helped document Azeroth's quests, items, spells, and creatures!`,
  },
];

for (const p of PAGES) {
  const md = `<!-- CurseForge Upload Sheet: ${p.title} -->

## CurseForge Summary (Short Description — ${p.summary.length} chars)

\`\`\`text
${p.summary}
\`\`\`

## CurseForge Listing Metadata

- **Project Title:** ${p.title}
- **Logo File:** \`${p.logo}\` (512×512 PNG, transparent background)
- **Suggested Category:** ${p.category}
- **Game Version:** Warcraft Forever 1.60.1 (\`Interface: 16001\`)
- **Dependencies:** ${p.deps}

---

## Project Page Text (Copy & Paste into CurseForge Description)

${p.body}
`;
  fs.writeFileSync(path.join(PAGES_DIR, p.file), md, "utf8");
}

const readme = `# Pluribus Suite — CurseForge Branding & Project Page Assets

This folder contains ready-to-upload CurseForge assets for the **Pluribus Suite** umbrella project and all **11 individual modular addons** for **Warcraft Forever 1.60.1 (\`Interface: 16001\`)**.

> **Installation Note for Players:** Do **not** copy \`CurseForge_Assets/\` or \`tools/\` into your \`Interface/AddOns/\` directory. Only extract the \`Pluribus*\` addon folders into \`Interface/AddOns/\`.

## Contents

### 1. Logos (\`logos/\` — 12 PNG files, 512×512 RGBA transparent)
All logos share the signature **Pluribus Orb** design (midnight-navy orb, beveled metallic gold ring, glowing cyan-to-gold infinity loop), with a cohesive module-specific alteration for each addon:

- \`logos/PluribusSuite.png\` — Master Pluribus Suite logo
- \`logos/PluribusCore.png\` — Core & Guild HiveMind (hexagonal network node crest)
- \`logos/PluribusEconomy.png\` — Economy, AH & Finanzamt (gold coins & scales crest)
- \`logos/PluribusGear.png\` — GearAdvisor, Loot Tracker & XP Bar (emerald upgrade shield)
- \`logos/PluribusGuild.png\` — Guild Roster Manager & LFG (heraldic guild banner)
- \`logos/PluribusHealer.png\` — HealBot & Decursive (restorative emerald cross)
- \`logos/PluribusInventory.png\` — Unified Bags, Mail, Connoisseur & Restocker (adventurer satchel)
- \`logos/PluribusLoot.png\` — AtlasLoot Forever & Codex (epic treasure chest & gem)
- \`logos/PluribusNavigation.png\` — Pathfinder, Compass HUD & Guides (golden compass needle)
- \`logos/PluribusRaid.png\` — DBM, Raid Command, Cooldowns & DPS Meter (crossed raid blades)
- \`logos/PluribusTooltips.png\` — idTip & Smart Tooltips (arcane magnifying lens)
- \`logos/PluribusDB.png\` — Standalone 1.60.1 Multi-Source Offline Database (crystalline archive discs)

### 2. Project Page Texts & Summaries (\`pages/\` — 12 Markdown files)
Each file contains:
- A ready-to-paste **CurseForge Summary** (under 200 characters)
- Recommended **CurseForge Metadata** (category, dependencies, logo path)
- Full **Project Page Description** (features, slash commands, installation)
- Dedicated **Acknowledgments & Special Thanks** crediting every inspiring project and author

Files:
- \`pages/PluribusSuite.md\`
- \`pages/PluribusCore.md\`
- \`pages/PluribusEconomy.md\`
- \`pages/PluribusGear.md\`
- \`pages/PluribusGuild.md\`
- \`pages/PluribusHealer.md\`
- \`pages/PluribusInventory.md\`
- \`pages/PluribusLoot.md\`
- \`pages/PluribusNavigation.md\`
- \`pages/PluribusRaid.md\`
- \`pages/PluribusTooltips.md\`
- \`pages/PluribusDB.md\`
`;

fs.writeFileSync(path.join(DOWNLOADS_DIR, "README.md"), readme, "utf8");
console.log(`Generated ${LOGO_SPECS.length} SVG templates in ${TMP_SVG_DIR} and ${PAGES.length} CurseForge pages in ${PAGES_DIR}.`);
