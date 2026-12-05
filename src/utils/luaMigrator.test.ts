import test from 'node:test';
import assert from 'node:assert/strict';
import { auditAndModernizeLua } from './luaMigrator';

test('auditAndModernizeLua flags legacy APIs, safety issues, and optimizations', () => {
  const legacy = [
    'local name = GetSpellInfo(2825)',
    'local slots = GetContainerNumSlots(0)',
    'local buff = UnitBuff("player", 1)',
    'local btn = getglobal("ActionButton1")',
    'local count = table.getn(myList)',
    'frame:SetScript("OnUpdate", function(self, elapsed) end)',
  ].join('\n');

  const result = auditAndModernizeLua(legacy);
  assert.equal(result.clean, false);
  assert.equal(result.diagnostics.length, 6);
  assert.equal(result.diagnostics[0].category, 'API Compat');
  assert.equal(result.diagnostics[3].category, 'Safety');
  assert.equal(result.diagnostics[4].category, 'Optimization');
  assert.equal(result.diagnostics[5].autoFixable, false);

  assert.ok(result.modernizedCode.includes('Pluribus.Compat.GetSpellInfo(2825)'));
  assert.ok(result.modernizedCode.includes('Pluribus.Compat.GetBagSlots(0)'));
  assert.ok(result.modernizedCode.includes('Pluribus.Compat.GetUnitBuff("player", 1)'));
  assert.ok(result.modernizedCode.includes('_G["ActionButton1"]'));
  assert.ok(result.modernizedCode.includes('#(myList)'));
});

test('auditAndModernizeLua passes already-modernized code cleanly', () => {
  const modern = [
    '-- Comment mentioning GetSpellInfo(123) should be ignored',
    'local name = Pluribus.Compat.GetSpellInfo(2825)',
    'local slots = Pluribus.Compat.GetBagSlots(0)',
    'local btn = _G["ActionButton1"]',
    'local count = #(myList)',
  ].join('\n');

  const result = auditAndModernizeLua(modern);
  assert.equal(result.clean, true);
  assert.equal(result.diagnostics.length, 0);
});

test('auditAndModernizeLua removes paid-token functions and calls cleanly while keeping surrounding Lua intact', () => {
  const withPaidToken = [
    'local ns = ...',
    'function ns:ValidatePaidToken(token)',
    '  if not token then',
    '    return false',
    '  end',
    '  return token == "PRO"',
    'end',
    'ns:ValidatePaidToken(savedToken)',
    'local keepMe = Pluribus.Compat.GetSpellInfo(2825)',
  ].join('\n');

  const result = auditAndModernizeLua(withPaidToken);
  assert.equal(result.clean, false);
  assert.ok(result.diagnostics.some((d) => d.category === 'Paid Token'));
  assert.equal(result.modernizedCode.includes('ValidatePaidToken'), false);
  assert.ok(result.modernizedCode.includes('local ns = ...'));
  assert.ok(result.modernizedCode.includes('local keepMe = Pluribus.Compat.GetSpellInfo(2825)'));
  assert.equal(auditAndModernizeLua(result.modernizedCode).clean, true);
});
