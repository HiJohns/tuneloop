// #3817 R3: PC settlement receiver QR-auth pure functions / fixed Chinese messages.
// Contains falsifiable negatives (personal payload must never carry receiver_account;
// manual openid strings must not satisfy the auth prerequisite).
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync } from 'node:fs';

import {
  SETTLEMENT_RECEIVER_TYPE_MERCHANT,
  SETTLEMENT_RECEIVER_TYPE_PERSONAL,
  SETTLEMENT_RECEIVER_OPTION_LABELS,
  SETTLEMENT_RECEIVER_AUTH_PENDING_HINT,
  SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE,
  SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE,
  SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE,
  SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE,
  SETTLEMENT_RECEIVER_AUTH_CREATE_FAILED_MESSAGE,
  settlementReceiverAuthStatusMessage,
  personalReceiverAuthError,
  buildSettlementPayload,
} from '../src/utils/settlementForm.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

function isChinese(text) {
  return typeof text === 'string' && /[\u4e00-\u9fff]/.test(text);
}

test('receiver type constants and QR option labels are exact', () => {
  assert.equal(SETTLEMENT_RECEIVER_TYPE_MERCHANT, 'merchant');
  assert.equal(SETTLEMENT_RECEIVER_TYPE_PERSONAL, 'personal_openid');
  assert.equal(SETTLEMENT_RECEIVER_OPTION_LABELS.merchant, '商户号');
  assert.equal(SETTLEMENT_RECEIVER_OPTION_LABELS.personal_openid, '个人微信（扫码授权）');
});

test('fixed Chinese status messages cover every state with poll-failed fallback', () => {
  const expected = {
    pending: '请使用微信扫一扫，在打开的小程序中确认授权',
    expired: '二维码已过期，请点击「刷新二维码」重新获取',
    cancelled: '授权已取消，请点击「刷新二维码」重新扫码',
    poll_failed: '授权状态查询失败，请点击「刷新二维码」重试',
    create_failed: '生成授权二维码失败，请稍后重试',
  };
  for (const [status, text] of Object.entries(expected)) {
    assert.equal(settlementReceiverAuthStatusMessage(status), text);
  }
  assert.equal(settlementReceiverAuthStatusMessage('authorized'), '已授权');
  assert.equal(settlementReceiverAuthStatusMessage('unknown_state'), SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE);
  assert.ok(isChinese(SETTLEMENT_RECEIVER_AUTH_PENDING_HINT));
  assert.ok(isChinese(SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE));
  assert.ok(isChinese(SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE));
  assert.ok(isChinese(SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE));
  assert.ok(isChinese(SETTLEMENT_RECEIVER_AUTH_CREATE_FAILED_MESSAGE));
  emit('R3_STATUS_MESSAGES_CN', 1);
});

test('personalReceiverAuthError requires auth id or keep_existing_receiver', () => {
  assert.equal(personalReceiverAuthError({ receiverType: 'merchant' }), null);
  assert.equal(personalReceiverAuthError({ receiverType: 'personal_openid' }), SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE);
  assert.equal(personalReceiverAuthError({ receiverType: 'personal_openid', receiverAuthId: '  ' }), SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE);
  assert.equal(personalReceiverAuthError({ receiverType: 'personal_openid', receiverAuthId: 'auth-1' }), null);
  assert.equal(personalReceiverAuthError({ receiverType: 'personal_openid', keepExistingReceiver: true }), null);
  // Negative baseline: a plain manual openid is not an authorization credential.
  assert.equal(personalReceiverAuthError({ receiverType: 'personal_openid', receiverAccount: 'raw-openid' }), SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE);
});

test('buildSettlementPayload: personal never includes receiver_account', () => {
  const withAuth = buildSettlementPayload({
    receiver_type: 'personal_openid',
    receiver_account: 'should-not-leak',
    receiver_auth_id: 'auth-3817',
    profit_share_ratio: 15,
    is_enabled: true,
  });
  assert.equal(withAuth.receiver_type, 'personal_openid');
  assert.equal(withAuth.receiver_auth_id, 'auth-3817');
  assert.equal(Object.prototype.hasOwnProperty.call(withAuth, 'receiver_account'), false);
  assert.equal(withAuth.profit_share_ratio, 15);
  assert.equal(withAuth.is_enabled, true);
  emit('R3_PAYLOAD_PERSONAL_NO_OPENID', Object.prototype.hasOwnProperty.call(withAuth, 'receiver_account') ? 0 : 1);
  emit('R3_PAYLOAD_PERSONAL_AUTH_ID', withAuth.receiver_auth_id === 'auth-3817' ? 1 : 0);
});

test('buildSettlementPayload: keep_existing only when no auth id', () => {
  const keep = buildSettlementPayload({
    receiver_type: 'personal_openid',
    receiver_account: 'should-not-leak',
    keep_existing_receiver: true,
    profit_share_ratio: 30,
    is_enabled: false,
  });
  assert.equal(keep.keep_existing_receiver, true);
  assert.equal(Object.prototype.hasOwnProperty.call(keep, 'receiver_auth_id'), false);
  assert.equal(Object.prototype.hasOwnProperty.call(keep, 'receiver_account'), false);
  emit('R3_PAYLOAD_KEEP_EXISTING', keep.keep_existing_receiver === true ? 1 : 0);
  const authWins = buildSettlementPayload({
    receiver_type: 'personal_openid',
    receiver_auth_id: 'auth-2',
    keep_existing_receiver: true,
    profit_share_ratio: 30,
    is_enabled: false,
  });
  assert.equal(authWins.receiver_auth_id, 'auth-2');
  assert.equal(Object.prototype.hasOwnProperty.call(authWins, 'keep_existing_receiver'), false);
});

test('buildSettlementPayload: merchant keeps receiver_account', () => {
  const merchant = buildSettlementPayload({
    receiver_type: 'merchant',
    receiver_account: ' 1900003817 ',
    receiver_auth_id: 'ignored',
    profit_share_ratio: 20,
    is_enabled: true,
  });
  assert.equal(merchant.receiver_account, '1900003817');
  assert.equal(Object.prototype.hasOwnProperty.call(merchant, 'receiver_auth_id'), false);
  emit('R3_PAYLOAD_MERCHANT_ACCOUNT', merchant.receiver_account === '1900003817' ? 1 : 0);
});
