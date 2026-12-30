// #3817 R3: PC settlement page wiring guard (source structure + injected negatives).
// Verifies personal receiver renders QR panel (no visible openid input), polls
// 2s, shows masked identity, and builds payload through the pure helper.
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const here = dirname(fileURLToPath(import.meta.url));
const PAGE = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8');
const FORM_UTIL = readFileSync(join(here, '../src/utils/settlementForm.js'), 'utf8');

export function evaluateWiring(src) {
  const importsHelper = /from\s+['"]\.\.\/utils\/settlementForm['"]/.test(src)
    && src.includes('buildSettlementPayload')
    && src.includes('personalReceiverAuthError')
    && src.includes('settlementReceiverAuthStatusMessage');
  const hasQrPanel = src.includes('data-testid="settlement-receiver-qr"')
    && src.includes('data-testid="settlement-receiver-auth-refresh"')
    && src.includes('data-testid="settlement-receiver-auth-error"')
    && src.includes('data-testid="settlement-receiver-name"')
    && src.includes('data-testid="settlement-receiver-masked"');
  const pollingWired = /setInterval\(\s*poll\s*,\s*2000\s*\)/.test(src) && src.includes('clearInterval(');
  const createEndpointWired = src.includes('/settlement/receiver-auth`)')
    && src.includes('/settlement/receiver-auth/${authId}`');
  const payloadWired = src.includes('buildSettlementPayload(values)')
    && src.includes('personalReceiverAuthError({');
  const receiverAccountConditional = /settlementReceiverType !== SETTLEMENT_RECEIVER_TYPE_PERSONAL && \(\s*<Form.Item name="receiver_account"/.test(src);
  const noLegacyOpenidInput = !src.includes('placeholder="商户号或个人 openid"')
    && !src.includes('>个人 openid<')
    && receiverAccountConditional;
  const maskOnlyDisplay = src.includes('receiverAccountMasked') && !src.includes('receiver_openid');
  const judgeCount = src.split('resp.code !== 20000').length - 1;
  return {
    importsHelper,
    hasQrPanel,
    pollingWired,
    createEndpointWired,
    payloadWired,
    noLegacyOpenidInput,
    maskOnlyDisplay,
    judgeCount,
  };
}

test('real page wires QR auth panel, polling, mask and payload helper', () => {
  const ev = evaluateWiring(PAGE);
  assert.equal(ev.importsHelper, true);
  assert.equal(ev.hasQrPanel, true);
  assert.equal(ev.pollingWired, true);
  assert.equal(ev.createEndpointWired, true);
  assert.equal(ev.payloadWired, true);
  assert.equal(ev.noLegacyOpenidInput, true);
  assert.equal(ev.maskOnlyDisplay, true);
  assert.equal(ev.judgeCount, 2, 'resp.code !== 20000 count must stay 2 (#2841/#3330)');
  emit('R3_NO_VISIBLE_OPENID_INPUT', ev.noLegacyOpenidInput ? 1 : 0);
  emit('R3_QR_PANEL_WIRED', ev.hasQrPanel && ev.pollingWired && ev.payloadWired ? 1 : 0);
});

test('injected negatives are rejected', () => {
  const legacyInput = PAGE.replace('settlementReceiverType !== SETTLEMENT_RECEIVER_TYPE_PERSONAL && (', '');
  assert.equal(evaluateWiring(legacyInput).noLegacyOpenidInput, false);

  const noPanel = PAGE.replace('data-testid="settlement-receiver-qr"', 'data-testid="removed"');
  assert.equal(evaluateWiring(noPanel).hasQrPanel, false);

  const rawPayload = PAGE.replace('payload = buildSettlementPayload(values)', 'payload = values');
  assert.equal(evaluateWiring(rawPayload).payloadWired, false);
});

test('helper module exports QR auth functions/constants', () => {
  assert.match(FORM_UTIL, /export function settlementReceiverAuthStatusMessage/);
  assert.match(FORM_UTIL, /export function personalReceiverAuthError/);
  assert.match(FORM_UTIL, /export function buildSettlementPayload/);
});
