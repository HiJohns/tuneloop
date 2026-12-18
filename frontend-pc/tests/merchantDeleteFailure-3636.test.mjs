// #3636 R2: delete network failure must render the existing Chinese fallback
// 「删除商户失败」 (never the browser's ASCII 'Failed to fetch'), and must not
// raise the unknown-result alert when the probe confirms the merchant is still
// active. Static wiring assertion on the real page source + pure-function
// runtime simulation; includes a falsifiable negative baseline.
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { userFacingErrorMessage } from '../src/services/apiError.js';
import {
  createOperationNotice,
  DELETE_APPLIED_NOTICE,
  DELETE_UNKNOWN_NOTICE,
} from '../src/utils/operationOutcome.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';
const emitted = new Map();

function emit(name, value) {
  emitted.set(name, value);
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const here = dirname(fileURLToPath(import.meta.url));
const PAGE = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8');

const DELETE_ANCHOR = 'const handleDelete = async (merchantId) => {';

function sliceHandleDelete(src) {
  const start = src.indexOf(DELETE_ANCHOR);
  if (start === -1) return '';
  const end = src.indexOf('\n  };', start);
  if (end === -1) return '';
  return src.slice(start, end);
}

function evaluateSource(src) {
  const block = sliceHandleDelete(src);
  const catchAt = block.indexOf('} catch (error)');
  const catchBlock = catchAt === -1 ? '' : block.slice(catchAt);
  const guarded = catchBlock.includes("userFacingErrorMessage(error, '删除商户失败')");
  const bareMessage = /error\?*\.message/.test(block) || /\berror\.message\b/.test(block);
  const delegated = block.includes('reportDeleteFailure(') &&
    block.includes('isAmbiguousCreateFailure(error)');
  const responseBranch = block.includes("resp.message || '删除商户失败'");
  return {
    block,
    catchBlock,
    sourceGuarded: guarded && !bareMessage && delegated && responseBranch,
  };
}

test('handleDelete catch uses userFacingErrorMessage and keeps delegation', () => {
  const ev = evaluateSource(PAGE);
  emit('R2_SOURCE_GUARDED', ev.sourceGuarded ? 1 : 0);
  assert.notEqual(ev.block, '', 'handleDelete function block must exist');
  assert.equal(ev.catchBlock.includes("userFacingErrorMessage(error, '删除商户失败')"), true,
    'catch must call userFacingErrorMessage(error, \'删除商户失败\')');
  assert.equal(/error\?*\.message/.test(ev.block), false,
    'handleDelete must not pass error.message straight to the user');
  assert.equal(ev.block.includes('reportDeleteFailure('), true,
    'handleDelete must keep reportDeleteFailure delegation');
  assert.equal(ev.block.includes('isAmbiguousCreateFailure(error)'), true,
    'ambiguous flag must be preserved');
  assert.equal(ev.block.includes("resp.message || '删除商户失败'"), true,
    'response branch fallback message must be preserved');
  assert.equal(ev.sourceGuarded, true, 'source guard must be green');
});

test('network TypeError falls back to Chinese delete failure text without unknown alert', () => {
  const ev = evaluateSource(PAGE);
  const networkError = new TypeError('Failed to fetch');
  // Mirror the actual page catch branch: baseline page had no helper and
  // surfaced error.message; guarded page uses the single user-facing helper.
  const usesHelper = ev.catchBlock.includes("userFacingErrorMessage(error, '删除商户失败')");
  const failureText = usesHelper
    ? userFacingErrorMessage(networkError, '删除商户失败')
    : (networkError?.message || '删除商户失败');
  const notice = createOperationNotice({
    state: 'not_applied',
    ambiguous: true,
    failureText,
    appliedText: DELETE_APPLIED_NOTICE,
    unknownText: DELETE_UNKNOWN_NOTICE,
  });
  const zh = notice.status === 'failed' && notice.text === '删除商户失败' ? 1 : 0;
  const noAscii = !/Failed to fetch|NetworkError|Load failed/.test(notice.text) ? 1 : 0;
  const unknownAbsent = notice.status !== 'unknown' ? 1 : 0;
  emit('R2_DELETE_FAILURE_TEXT_ZH', zh);
  emit('R2_NO_ASCII_LEAK', noAscii);
  emit('R2_UNKNOWN_ALERT_ABSENT', unknownAbsent);
  assert.equal(notice.status, 'failed');
  assert.equal(notice.text, '删除商户失败');
  assert.equal(noAscii, 1);
  assert.equal(unknownAbsent, 1);
});

test('ApiError Chinese message still passes through', () => {
  const apiErr = Object.assign(new Error('权限不足'), { name: 'ApiError' });
  const text = userFacingErrorMessage(apiErr, '删除商户失败');
  emit('R2_APIERROR_PASSTHROUGH', text === '权限不足' ? 1 : 0);
  assert.equal(text, '权限不足');
});

test('negative baseline: naive error?.message leaks Failed to fetch (falsifiable)', () => {
  const naive = (error, fallback) => (error?.message || fallback);
  const naiveText = naive(new TypeError('Failed to fetch'), '删除商户失败');
  const red = naiveText === 'Failed to fetch' ? 1 : 0;
  emit('R2_NAIVE_BASELINE_RED', red);
  assert.equal(red, 1, 'naive baseline must be distinguishable');
});
