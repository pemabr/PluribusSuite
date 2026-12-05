import test from 'node:test';
import assert from 'node:assert/strict';
import { createInitialProfile } from '../data/suiteDefaults';
import { decodeProfileString, encodeProfileString } from './profileCodec';

test('encodeProfileString and decodeProfileString round-trip accurately with !PL1!', () => {
  const original = createInitialProfile();
  original.name = 'Mythic+ Tank — Season 2';
  const encoded = encodeProfileString(original);

  assert.ok(encoded.startsWith('!PL1!'));
  const decoded = decodeProfileString(encoded);
  assert.equal(decoded.ok, true);
  if (decoded.ok) {
    assert.equal(decoded.profile.name, 'Mythic+ Tank — Season 2');
    assert.equal(decoded.profile.hudFrames.length, original.hudFrames.length);
    assert.equal(decoded.profile.auras.length, original.auras.length);
  }
});

test('decodeProfileString rejects empty and invalid payloads with clear errors', () => {
  const emptyRes = decodeProfileString('   ');
  assert.equal(emptyRes.ok, false);

  const wrongPrefix = decodeProfileString('!WA:2!something');
  assert.equal(wrongPrefix.ok, false);

  const corrupted = decodeProfileString('!PL1!not_valid_base64!!!');
  assert.equal(corrupted.ok, false);
});
