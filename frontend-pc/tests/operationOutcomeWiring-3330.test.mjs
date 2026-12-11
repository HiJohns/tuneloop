// #3330 R2：同页删除 / 分账保存失败「结果核对」接线守卫（源码结构断言，node --test）。
//
// frontend-pc 无组件测试运行器（devDependencies 无 vitest/jsdom/@testing-library），
// 因此沿用 #2674 D9 / #2703 D6 / #2733 D6 / #2998 / #3319 先例（Decision Lock D6 的
// static 豁免）：把可判定的接线条件写成纯函数守卫，对**真实页面源码**与**合成的
// 旧形态 / 半成品片段**同时求值——真实页面必须全绿，负例必须按预期判红
// （证明断言可证伪，不是恒真）。
//
// 运行时行为（真实浏览器「在线失败 + 已落库/已删除」）归部署侧复验行（D14），
// 静态断言不替代它。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3330.sh。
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

const DELETE_ANCHOR = 'const handleDelete = async (merchantId) => {';
const SETTLEMENT_ANCHOR = 'const saveSettlement = async () => {';
const REPORT_DELETE_ANCHOR = 'const reportDeleteFailure = async ({';
const REPORT_SETTLEMENT_ANCHOR = 'const reportSettlementFailure = async ({';
const RECONCILE_DELETE_ANCHOR = 'const reconcileDelete = async (merchantId) => {';
const RECONCILE_SETTLEMENT_ANCHOR = 'const reconcileSettlement = async (merchantId, values) => {';

// 成功判定字面量：#2841 D5 / #3319 冻结面——本单只动失败分支，计数必须仍为 2。
const OLD_JUDGE = 'resp.code !== 20000';

// sliceFn：从锚点截取到下一个顶层 `};`（函数被重命名/缩进变化 → 守卫判红）。
function sliceFn(src, anchor) {
  const start = src.indexOf(anchor);
  if (start === -1) return null;
  const end = src.indexOf('\n  };', start);
  if (end === -1) return null;
  return src.slice(start, end);
}

function branchWindow(src, marker, size = 260) {
  const at = src.indexOf(marker);
  return at === -1 ? '' : src.slice(at, at + size);
}

// evaluateWiring：真实页面与合成片段共用同一组判据。
export function evaluateWiring(src) {
  const handleDelete = sliceFn(src, DELETE_ANCHOR) || '';
  const saveSettlement = sliceFn(src, SETTLEMENT_ANCHOR) || '';
  const reportDelete = sliceFn(src, REPORT_DELETE_ANCHOR) || '';
  const reportSettlement = sliceFn(src, REPORT_SETTLEMENT_ANCHOR) || '';
  const reconcileDelete = sliceFn(src, RECONCILE_DELETE_ANCHOR) || '';
  const reconcileSettlement = sliceFn(src, RECONCILE_SETTLEMENT_ANCHOR) || '';
  const oldJudges = src.split(OLD_JUDGE).length - 1;

  // 1) 删除：核对调用真的接上了（读 /merchants/:id 并交给唯一判定函数）
  const deleteProbe = reconcileDelete.includes('api.get(') &&
    reconcileDelete.includes('classifyDeleteProbe(') &&
    reportDelete.includes('await reconcileDelete(');

  // 2) 删除：结论交给唯一判定出口（页面不自写优先级），且把 ambiguous 传进去
  const deleteNotice = reportDelete.includes('createOperationNotice(') &&
    reportDelete.includes('ambiguous');

  // 3) 删除：判为「已执行」必须刷新列表核对（D8）
  const deleteAppliedRefresh = branchWindow(reportDelete, "notice.status === 'applied'").includes('fetchMerchants(');

  // 4) 删除：「结果未知」必须挂页面级持久提示（而非只弹 toast）
  const deleteUnknownRecovery = reportDelete.includes('setOperationOutcome(') &&
    src.includes('data-testid="merchant-operation-outcome"');

  // 5) 分账：核对调用真的接上了（读 /admin/merchant/:id/settlement）
  const settlementProbe = reconcileSettlement.includes('api.get(') &&
    reconcileSettlement.includes('classifySettlementProbe(') &&
    reportSettlement.includes('await reconcileSettlement(');

  // 6) 分账：结论同样交给唯一判定出口
  const settlementNotice = reportSettlement.includes('createOperationNotice(');

  // 7) 分账：判为「已执行」必须重新读取服务端配置（而不是只弹 toast）
  const settlementAppliedReload = branchWindow(reportSettlement, "notice.status === 'applied'")
    .includes('openSettlement(');

  // 8) 分账：「结果未知」必须挂持久提示 + 恢复按钮「重新读取分账配置」
  const settlementUnknownRecovery = reportSettlement.includes('setOperationOutcome(') &&
    src.includes('重新读取分账配置');

  // 9) 成功判定不回退（#2841 D5 / D11）：handleSubmit 仍走 isBusinessSuccess，
  //    同页 `resp.code !== 20000` 仍恰 2 处（handleDelete / saveSettlement 各自成功判定）。
  const successPredicate = src.includes('isBusinessSuccess(resp)') && oldJudges === 2;

  // 两条失败分支确实委托了各自唯一入口（而不是仍在内联 message.error）。
  const deleteDelegated = handleDelete.includes('await reportDeleteFailure(');
  const settlementDelegated = saveSettlement.includes('await reportSettlementFailure(');

  return {
    deleteProbe,
    deleteNotice,
    deleteAppliedRefresh,
    deleteUnknownRecovery,
    settlementProbe,
    settlementNotice,
    settlementAppliedReload,
    settlementUnknownRecovery,
    successPredicate,
    deleteDelegated,
    settlementDelegated,
  };
}

test('real page wiring: all guards green', () => {
  const wiring = evaluateWiring(PAGE);
  assert.equal(wiring.deleteProbe, true, '删除失败必须先 reconcileDelete（GET /merchants/:id）再判定');
  assert.equal(wiring.deleteNotice, true, '删除失败提示必须走 createOperationNotice 并传入 ambiguous');
  assert.equal(wiring.deleteAppliedRefresh, true, '判为「已执行」必须 await fetchMerchants() 刷新列表核对');
  assert.equal(wiring.deleteUnknownRecovery, true, '「删除结果未知」必须挂页面级持久提示（data-testid）');
  assert.equal(wiring.settlementProbe, true, '分账失败必须先 reconcileSettlement（GET settlement）再判定');
  assert.equal(wiring.settlementNotice, true, '分账失败提示必须走 createOperationNotice');
  assert.equal(wiring.settlementAppliedReload, true, '判为「已执行」必须 openSettlement() 重新读取服务端配置');
  assert.equal(wiring.settlementUnknownRecovery, true, '「分账保存结果未知」必须挂持久提示 + 「重新读取分账配置」');
  assert.equal(wiring.successPredicate, true, '成功判定仍是 isBusinessSuccess(resp)，同页 resp.code !== 20000 恰 2 处');
  assert.equal(wiring.deleteDelegated, true, 'handleDelete 两条失败分支必须委托 reportDeleteFailure');
  assert.equal(wiring.settlementDelegated, true, 'saveSettlement 两条失败分支必须委托 reportSettlementFailure');

  emit('WIRING_DELETE_PROBE', 1);
  emit('WIRING_DELETE_NOTICE', 1);
  emit('WIRING_DELETE_APPLIED_REFRESH', 1);
  emit('WIRING_DELETE_UNKNOWN_RECOVERY', 1);
  emit('WIRING_SETTLEMENT_PROBE', 1);
  emit('WIRING_SETTLEMENT_NOTICE', 1);
  emit('WIRING_SETTLEMENT_APPLIED_RELOAD', 1);
  emit('WIRING_SETTLEMENT_UNKNOWN_RECOVERY', 1);
  emit('WIRING_SUCCESS_PREDICATE', 1);
});

test('negative A: old form (failure branch only message.error) is rejected (WIRING_OLD_FORM_RED)', () => {
  const oldForm = `
  const handleDelete = async (merchantId) => {
    try {
      const resp = await api.delete(\`/merchants/\${merchantId}\`);
      if (resp && resp.code !== 20000) {
        message.error(
          isBusinessCorrectableConflict(resp) ? conflictText(resp, '删除商户失败') : (resp.message || '删除商户失败'),
          LIST_TOAST_SECONDS,
        );
        return;
      }
      message.success('商户删除成功');
      fetchMerchants();
    } catch (error) {
      message.error(
        isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : (error?.message || '删除商户失败'),
        LIST_TOAST_SECONDS,
      );
    }
  };

  const saveSettlement = async () => {
    try {
      const values = await settlementForm.validateFields()
      const resp = await api.put(\`/admin/merchant/\${settlementMerchant.id}/settlement\`, values)
      if (resp && resp.code !== 20000) {
        if (isBusinessCorrectableConflict(resp)) {
          setSettlementConflict(conflictText(resp, '保存失败，请调整后重试'))
        } else {
          message.error(resp.message || '保存失败')
        }
        return
      }
      message.success('分账配置保存成功')
    } catch (err) {
      if (err.errorFields) return
      if (isBusinessCorrectableConflict(err)) {
        setSettlementConflict(conflictText(err, '保存失败，请调整后重试'))
        return
      }
      message.error(userFacingErrorMessage(err, '保存失败'))
    }
  };
`;

  const wiring = evaluateWiring(oldForm);
  const red = Object.keys(wiring).filter((key) => wiring[key] === false);
  const mustBeRed = [
    'deleteProbe',
    'deleteNotice',
    'deleteUnknownRecovery',
    'settlementProbe',
    'settlementNotice',
    'settlementUnknownRecovery',
    'deleteDelegated',
    'settlementDelegated',
  ];

  assert.ok(red.length >= 6, `旧形态必须至少 6 条判红（实际 ${red.length}: ${red.join(',')}）`);
  for (const key of mustBeRed) {
    assert.equal(wiring[key], false, `旧形态必须判红：${key}`);
  }
  // 成功判定字面量仍在（证明判红不是因为片段整体缺失成功判定）
  assert.equal(wiring.successPredicate, false, '旧形态没有 isBusinessSuccess(resp) → 判红');
  emit('WIRING_OLD_FORM_RED', 1);
});

test('negative B: applied but no list refresh is rejected (WIRING_APPLIED_NO_REFRESH_RED)', () => {
  // 已执行分支只弹 toast、不刷新列表 → 用户看到的列表仍是删除前的旧数据，
  // 「已执行」结论无法被用户核对。
  const noRefresh = `
  const reconcileDelete = async (merchantId) => {
    try {
      const response = await api.get('/merchants/' + merchantId);
      return classifyDeleteProbe(response);
    } catch (error) {
      console.error('Delete reconcile error:', error);
      return { state: 'unknown', probeFailed: true };
    }
  };

  const reportDeleteFailure = async ({ merchantId, failureText, ambiguous }) => {
    const { state } = await reconcileDelete(merchantId);
    const notice = createOperationNotice({
      state,
      ambiguous,
      failureText,
      appliedText: DELETE_APPLIED_NOTICE,
      unknownText: DELETE_UNKNOWN_NOTICE,
    });
    if (notice.status === 'applied') {
      message.success(notice.text, LIST_TOAST_SECONDS);
      return;
    }
    if (notice.status === 'unknown') {
      setOperationOutcome({ source: 'delete', status: 'unknown', text: notice.text });
      return;
    }
    message.error(notice.text, LIST_TOAST_SECONDS);
  };

  <Alert data-testid="merchant-operation-outcome" message={operationOutcome.text} />
`;

  const wiring = evaluateWiring(noRefresh);
  assert.equal(wiring.deleteProbe, true, '负例 B 必须先通过核对判据（否则测不到 applied 刷新）');
  assert.equal(wiring.deleteNotice, true, '负例 B 已经把结论交给唯一判定出口');
  assert.equal(wiring.deleteUnknownRecovery, true, '负例 B 已有持久提示节点');
  assert.equal(wiring.deleteAppliedRefresh, false, '「已执行」未刷新列表必须判红');
  emit('WIRING_APPLIED_NO_REFRESH_RED', 1);
});

test('negative C: unknown but only a toast (no persistent notice / no recovery) is rejected', () => {
  // 结果未知只弹 3 秒 toast → 用户离开 toast 后既看不到结论，也没有恢复入口。
  const toastOnly = `
  const reconcileSettlement = async (merchantId, values) => {
    try {
      const response = await api.get('/admin/merchant/' + merchantId + '/settlement');
      return classifySettlementProbe(response, values);
    } catch (error) {
      console.error('Settlement reconcile error:', error);
      return { state: 'unknown', probeFailed: true };
    }
  };

  const reportSettlementFailure = async ({ values, failureText, ambiguous, asConflict }) => {
    const { state } = await reconcileSettlement(settlementMerchant?.id, values);
    const notice = createOperationNotice({
      state,
      ambiguous,
      failureText,
      appliedText: SETTLEMENT_APPLIED_NOTICE,
      unknownText: SETTLEMENT_UNKNOWN_NOTICE,
    });
    if (notice.status === 'applied') {
      setSettlementConflict('');
      message.success(notice.text);
      await openSettlement(settlementMerchant);
      return;
    }
    if (asConflict) setSettlementConflict(notice.text);
    else message.error(notice.text);
  };
`;

  const wiring = evaluateWiring(toastOnly);
  assert.equal(wiring.settlementProbe, true, '负例 C 必须先通过核对判据（否则测不到恢复入口）');
  assert.equal(wiring.settlementNotice, true, '负例 C 已经把结论交给唯一判定出口');
  assert.equal(wiring.settlementAppliedReload, true, '负例 C 的 applied 分支已重新读取配置');
  assert.equal(wiring.settlementUnknownRecovery, false, '结果未知只弹 toast（无持久提示/无恢复按钮）必须判红');
  assert.equal(wiring.deleteUnknownRecovery, false, '无 data-testid="merchant-operation-outcome" 必须判红');
  emit('WIRING_UNKNOWN_NO_RECOVERY_RED', 1);
});
