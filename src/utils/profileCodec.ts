import { SuiteProfile } from '../types/suite';

const PROFILE_PREFIX = '!PL1!';
const ACCEPTED_PREFIXES = ['!PL1!', '!EF1!'];

function bytesToBase64(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary);
}

function base64ToBytes(b64: string): Uint8Array {
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export function encodeProfileString(profile: SuiteProfile): string {
  const json = JSON.stringify(profile);
  const bytes = new TextEncoder().encode(json);
  return `${PROFILE_PREFIX}${bytesToBase64(bytes)}`;
}

export type DecodeProfileResult =
  | { ok: true; profile: SuiteProfile }
  | { ok: false; error: string };

export function decodeProfileString(raw: string): DecodeProfileResult {
  const trimmed = raw.trim();
  if (!trimmed) {
    return { ok: false, error: 'Profile string is empty.' };
  }
  const matchedPrefix = ACCEPTED_PREFIXES.find((p) => trimmed.startsWith(p));
  if (!matchedPrefix) {
    return {
      ok: false,
      error: `Invalid header. Pluribus profile strings must begin with "${PROFILE_PREFIX}".`,
    };
  }

  try {
    const payload = trimmed.slice(matchedPrefix.length);
    const bytes = base64ToBytes(payload);
    const json = new TextDecoder().decode(bytes);
    const parsed = JSON.parse(json) as Partial<SuiteProfile>;

    if (
      !parsed ||
      typeof parsed.name !== 'string' ||
      typeof parsed.enabledModules !== 'object' ||
      !Array.isArray(parsed.hudFrames) ||
      !Array.isArray(parsed.auras)
    ) {
      return { ok: false, error: 'Profile payload is missing required Pluribus fields.' };
    }

    return {
      ok: true,
      profile: {
        id: typeof parsed.id === 'string' ? parsed.id : `profile-${Date.now()}`,
        name: parsed.name.trim() || 'Imported Profile',
        role: typeof parsed.role === 'string' ? parsed.role : 'Custom',
        updatedAt: new Date().toISOString().slice(0, 10),
        enabledModules: parsed.enabledModules as Record<string, boolean>,
        moduleSettings: (parsed.moduleSettings || {}) as Record<
          string,
          Record<string, boolean | number | string>
        >,
        hudFrames: parsed.hudFrames,
        auras: parsed.auras,
        clients: parsed.clients || { retail: true, classic_era: true, classic_prog: true },
        shims: parsed.shims || {},
      },
    };
  } catch {
    return { ok: false, error: 'Could not decode profile string. Verify it was copied completely.' };
  }
}
