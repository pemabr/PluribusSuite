export type WowAnchorPoint =
  | 'TOPLEFT'
  | 'TOP'
  | 'TOPRIGHT'
  | 'LEFT'
  | 'CENTER'
  | 'RIGHT'
  | 'BOTTOMLEFT'
  | 'BOTTOM'
  | 'BOTTOMRIGHT';

export const WOW_ANCHOR_POINTS: readonly WowAnchorPoint[] = [
  'TOPLEFT',
  'TOP',
  'TOPRIGHT',
  'LEFT',
  'CENTER',
  'RIGHT',
  'BOTTOMLEFT',
  'BOTTOM',
  'BOTTOMRIGHT',
] as const;

export const WOW_ANCHOR_SET = new Set<string>(WOW_ANCHOR_POINTS);

/**
 * Standard 16:9 WoW UIParent virtual coordinate reference (768p virtual height).
 * All Pluribus addon HUD offsets are authored against this 1366x768 coordinate plane.
 */
export const WOW_UI_WIDTH = 1366;
export const WOW_UI_HEIGHT = 768;

export type LiveHudWidgetId =
  | 'healbot'
  | 'dbm_timers'
  | 'dbm_huge'
  | 'dbm_warn'
  | 'dbm_range'
  | 'dbm_info'
  | 'combat_meter'
  | 'raid_markers'
  | 'raid_note'
  | 'cooldown_strip'
  | 'compass_hud'
  | 'connoisseur_bar'
  | 'xp_bar'
  | 'loot_tracker';

export interface WowHudPosition {
  anchor: WowAnchorPoint;
  x: number;
  y: number;
}

export interface LiveHudWidgetState {
  id: LiveHudWidgetId;
  label: string;
  addon: string;
  filePath: string;
  category: 'Healer' | 'Raid & Boss' | 'Utility' | 'Navigation';
  description: string;
  width: number;
  height: number;
  accentHex: string;
  anchor: WowAnchorPoint;
  x: number;
  y: number;
  recommended: WowHudPosition;
}

export interface LiveHudWidgetUpdate {
  id: LiveHudWidgetId;
  anchor: WowAnchorPoint;
  x: number;
  y: number;
}

export function isValidWowAnchor(value: unknown): value is WowAnchorPoint {
  return typeof value === 'string' && WOW_ANCHOR_SET.has(value);
}

export function clampWowCoord(value: number, limit = 1400): number {
  if (!Number.isFinite(value)) return 0;
  return Math.max(-limit, Math.min(limit, Math.round(value)));
}

/**
 * Converts a WoW UIParent SetPoint(anchor, UIParent, anchor, x, y) into
 * HUD Studio canvas center percentages (0..100 for left/top).
 * In WoW, +Y moves UP; in browser CSS, +Y moves DOWN.
 */
export function wowPointToCanvasPct(
  anchor: WowAnchorPoint,
  x: number,
  y: number,
  frameWidth: number,
  frameHeight: number
): { pctX: number; pctY: number } {
  let cx: number;
  if (anchor === 'LEFT' || anchor === 'TOPLEFT' || anchor === 'BOTTOMLEFT') {
    cx = x + frameWidth / 2;
  } else if (anchor === 'RIGHT' || anchor === 'TOPRIGHT' || anchor === 'BOTTOMRIGHT') {
    cx = WOW_UI_WIDTH + x - frameWidth / 2;
  } else {
    cx = WOW_UI_WIDTH / 2 + x;
  }

  let cy: number;
  if (anchor === 'TOP' || anchor === 'TOPLEFT' || anchor === 'TOPRIGHT') {
    cy = -y + frameHeight / 2;
  } else if (anchor === 'BOTTOM' || anchor === 'BOTTOMLEFT' || anchor === 'BOTTOMRIGHT') {
    cy = WOW_UI_HEIGHT - y - frameHeight / 2;
  } else {
    cy = WOW_UI_HEIGHT / 2 - y;
  }

  const pctX = Math.max(3, Math.min(97, Number(((cx / WOW_UI_WIDTH) * 100).toFixed(2))));
  const pctY = Math.max(4, Math.min(96, Number(((cy / WOW_UI_HEIGHT) * 100).toFixed(2))));
  return { pctX, pctY };
}

/**
 * Inverse of wowPointToCanvasPct: converts a dragged canvas center percentage
 * back into integer WoW (x, y) offsets for the specified anchor point.
 */
export function canvasPctToWowPoint(
  pctX: number,
  pctY: number,
  anchor: WowAnchorPoint,
  frameWidth: number,
  frameHeight: number
): { x: number; y: number } {
  const cx = (pctX / 100) * WOW_UI_WIDTH;
  const cy = (pctY / 100) * WOW_UI_HEIGHT;

  let x: number;
  if (anchor === 'LEFT' || anchor === 'TOPLEFT' || anchor === 'BOTTOMLEFT') {
    x = cx - frameWidth / 2;
  } else if (anchor === 'RIGHT' || anchor === 'TOPRIGHT' || anchor === 'BOTTOMRIGHT') {
    x = cx + frameWidth / 2 - WOW_UI_WIDTH;
  } else {
    x = cx - WOW_UI_WIDTH / 2;
  }

  let y: number;
  if (anchor === 'TOP' || anchor === 'TOPLEFT' || anchor === 'TOPRIGHT') {
    y = -(cy - frameHeight / 2);
  } else if (anchor === 'BOTTOM' || anchor === 'BOTTOMLEFT' || anchor === 'BOTTOMRIGHT') {
    y = WOW_UI_HEIGHT - cy - frameHeight / 2;
  } else {
    y = WOW_UI_HEIGHT / 2 - cy;
  }

  return {
    x: clampWowCoord(x),
    y: clampWowCoord(y),
  };
}

/**
 * Picks the most natural WoW anchor quadrant when converting a canvas position,
 * or keeps the current anchor when re-anchoring explicitly.
 */
export function reanchorWowPosition(
  currentAnchor: WowAnchorPoint,
  currentX: number,
  currentY: number,
  nextAnchor: WowAnchorPoint,
  frameWidth: number,
  frameHeight: number
): WowHudPosition {
  const { pctX, pctY } = wowPointToCanvasPct(
    currentAnchor,
    currentX,
    currentY,
    frameWidth,
    frameHeight
  );
  const next = canvasPctToWowPoint(pctX, pctY, nextAnchor, frameWidth, frameHeight);
  return {
    anchor: nextAnchor,
    x: next.x,
    y: next.y,
  };
}

/**
 * Checks whether a widget's visual bounding box intersects the player's
 * center character safe zone (center 28% x 30% of the screen).
 */
export function overlapsCenterSafeZone(
  anchor: WowAnchorPoint,
  x: number,
  y: number,
  frameWidth: number,
  frameHeight: number
): boolean {
  const { pctX, pctY } = wowPointToCanvasPct(anchor, x, y, frameWidth, frameHeight);
  const halfW = ((frameWidth / WOW_UI_WIDTH) * 100) / 2;
  const halfH = ((frameHeight / WOW_UI_HEIGHT) * 100) / 2;

  const left = pctX - halfW;
  const right = pctX + halfW;
  const top = pctY - halfH;
  const bottom = pctY + halfH;

  // Center character safe zone: 36%..64% X, 35%..65% Y
  const safeLeft = 36;
  const safeRight = 64;
  const safeTop = 35;
  const safeBottom = 65;

  return right > safeLeft && left < safeRight && bottom > safeTop && top < safeBottom;
}
