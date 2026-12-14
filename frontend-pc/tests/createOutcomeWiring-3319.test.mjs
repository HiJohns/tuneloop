// #3319 R2：商户创建失败「结果核对」接线守卫（源码结构断言，node --test）。
//
// frontend-pc 无组件测试运行器（devDependencies 无 vitest/jsdom/@testing-library），
// 因此沿用 #2674 D9 / #2703 D6 / #2733 D6 / #2998 先例（Decision Lock D6 的 static
// 豁免）：把可判定的接线条件写成纯函数守卫，对**真实页面源码**与**合成的旧形态片段**
// 同时求值——真实页面必须全绿，旧形态必须至少 6 条判红（证明断言可证伪，不是恒真）。
//
// 运行时行为（真实浏览器「在线失败 + 已落库」）归部署侧 #2705 复验行，静态断言不替代它。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3319.sh。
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

const REPORT_ANCHOR = 'const reportSubmitFailure = async ({';
const SUBMIT_ANCHOR = 'const handleSubmit = async (values) => {';
const OLD_JUDGE = 'code !== 20000';

// sliceFn：从锚点截取到下一个顶层 `};`（函数被重命名/缩进变化 → 守卫判红）。
function sliceFn(src, anchor) {
  const start = src.indexOf(anchor);
  if (start === -1) return null;
  const end = src.indexOf('\n  };', start);
  if (end === -1) return null;
  return src.slice(start, end);
}

// evaluateWiring：真实页面与合成旧形态共用同一组判据。
export function evaluateWiring(src) {
  const report = sliceFn(src, REPORT_ANCHOR) || '';
  const submit = sliceFn(src, SUBMIT_ANCHOR) || '';
  const oldJudges = src.split(OLD_JUDGE).length - 1;

  // 1) 失败路径真的做了核对，并把结论交给唯一判定出口
  const reconcileCall = src.includes('await reconcileCreatedMerchant(') && report.includes('createFailureNotice(');

  // 2) 命中时刷新列表（让这条商户在列表里可见）
  const foundAt = report.indexOf('if (found)');
  const refreshAt = foundAt === -1 ? -1 : report.indexOf('await fetchMerchants({ page: 1 })', foundAt);
  const refreshOnFound = foundAt !== -1 && refreshAt !== -1 && refreshAt - foundAt <= 120;

  // 2b) Rev 2 / D14：命中后刷新第 1 页必须同时同步分页 state（否则列表内容与
  // Table current 不一致：数据是第 1 页、页码还停在旧页）。
  const foundWindow = foundAt === -1 ? '' : report.slice(foundAt, foundAt + 200);
  const foundPageSync = foundWindow.includes('await fetchMerchants({ page: 1 })') &&
    foundWindow.includes('setPage(1)');

  // 3) 页面级持久提示节点（跨 viewMode 常驻）
  const noticeTestId = src.includes('data-testid="merchant-create-outcome"') &&
    src.includes('message={createOutcome.text}');

  // 4) 两个恢复入口按钮文案
  const recoveryAction = src.includes('查看该商户') && src.includes('刷新列表核对');

  // 5) 40002 走同一条核对路径（catch 分支：asConflict 由 isBusinessCorrectableConflict(error) 决定）
  const catchAt = submit.indexOf('} catch (error) {');
  const catchBody = catchAt === -1 ? '' : submit.slice(catchAt);
  const conflictReconcile = catchBody.includes('await reportSubmitFailure(') &&
    catchBody.includes('isBusinessCorrectableConflict(error)');

  // 6) 编辑路径零行为变化（早退 + 既有 setFormConflict / message.error 语义）
  const editAt = report.indexOf('if (isEditMode) {');
  const editBranch = editAt === -1 ? '' : report.slice(editAt, report.indexOf('return;', editAt) + 1);
  const editPathUnchanged = report.includes('const isEditMode = formMode === \'edit\' && Boolean(editingMerchant)') &&
    editAt !== -1 &&
    editBranch.includes('setFormConflict(failureText)') &&
    editBranch.includes('message.error(failureText)');

  // 7) 成功判定不回退（#2841）：isBusinessSuccess 仍在，且同页 code !== 20000 仍恰好 2 处
  const successPredicate = submit.includes('isBusinessSuccess(resp)') && oldJudges === 2;

  return {
    reconcileCall,
    refreshOnFound,
    foundPageSync,
    noticeTestId,
    recoveryAction,
    conflictReconcile,
    editPathUnchanged,
    successPredicate,
  };
}

test('real page wiring: all guards green', () => {
  const wiring = evaluateWiring(PAGE);
  assert.equal(wiring.reconcileCall, true, '失败分支必须先 reconcileCreatedMerchant 再调 createFailureNotice');
  assert.equal(wiring.refreshOnFound, true, '命中同名时必须刷新第 1 页列表');
  assert.equal(wiring.foundPageSync, true, '命中刷新第 1 页时必须同时 setPage(1)（分页 state 与列表内容一致）');
  assert.equal(wiring.noticeTestId, true, '持久提示节点必须带 data-testid + createOutcome.text');
  assert.equal(wiring.recoveryAction, true, '必须同时提供「查看该商户」与「刷新列表核对」');
  assert.equal(wiring.conflictReconcile, true, 'catch 分支（含 40002）必须走同一核对路径');
  assert.equal(wiring.editPathUnchanged, true, '编辑路径必须保持 #2700 catch 语义（早退 + 既有提示）');
  assert.equal(wiring.successPredicate, true, '成功判定仍是 isBusinessSuccess(resp)，同页 code !== 20000 恰 2 处');

  emit('WIRING_RECONCILE_CALL', 1);
  emit('WIRING_REFRESH_ON_FOUND', 1);
  emit('WIRING_FOUND_PAGE_SYNC', 1);
  emit('WIRING_NOTICE_TESTID', 1);
  emit('WIRING_RECOVERY_ACTION', 1);
  emit('WIRING_CONFLICT_RECONCILE', 1);
  emit('WIRING_EDIT_PATH_UNCHANGED', 1);
  emit('WIRING_SUCCESS_PREDICATE', 1);
});

test('synthetic old form (only message.error, no reconcile, no notice) is rejected (WIRING_OLD_FORM_RED)', () => {
  const oldForm = `
  const handleSubmit = async (values) => {
    setSaving(true);
    try {
      const resp = formMode === 'edit' && editingMerchant
        ? await api.put(\`/merchants/\${editingMerchant.id}\`, values)
        : await api.post('/merchants', values);
      if (!isBusinessSuccess(resp)) {
        message.error(resp?.message || '操作失败');
        return;
      }
      message.success('商户创建成功');
      navigate('/merchants');
    } catch (error) {
      if (isBusinessCorrectableConflict(error)) {
        setFormConflict(conflictText(error, '操作失败，请调整后重试'));
      } else {
        message.error(userFacingErrorMessage(error, '操作失败'));
      }
    } finally {
      setSaving(false);
    }
  };
`;

  const wiring = evaluateWiring(oldForm);
  const keys = Object.keys(wiring);
  const red = keys.filter((key) => wiring[key] === false);
  const mustBeRed = ['reconcileCall', 'noticeTestId', 'recoveryAction', 'refreshOnFound', 'foundPageSync', 'conflictReconcile'];

  assert.ok(red.length >= 6, `旧形态必须至少 6 条判红（实际 ${red.length}: ${red.join(',')}）`);
  for (const key of mustBeRed) {
    assert.equal(wiring[key], false, `旧形态必须判红：${key}`);
  }
  emit('WIRING_OLD_FORM_RED', 1);
});

test('synthetic util-only form (reconcile call but no notice / no recovery) is still rejected', () => {
  const utilOnly = `
  const handleSubmit = async (values) => {
    try {
      const resp = await api.post('/merchants', values);
      if (!isBusinessSuccess(resp)) return;
      message.success('商户创建成功');
    } catch (error) {
      const { found } = await reconcileCreatedMerchant(values?.name);
      createFailureNotice({ found });
      message.error(userFacingErrorMessage(error, '操作失败'));
    }
  };
  const reportSubmitFailure = async ({ values }) => {
    const { found } = await reconcileCreatedMerchant(values?.name);
    createFailureNotice({ found });
  };
`;

  const wiring = evaluateWiring(utilOnly);
  assert.equal(wiring.noticeTestId, false, '只加 util 不挂持久提示必须判红');
  assert.equal(wiring.recoveryAction, false, '只加 util 不给恢复入口必须判红');
  assert.equal(wiring.editPathUnchanged, false, '无 isEditMode 早退必须判红');
});

test('synthetic found-without-setPage fragment is rejected by foundPageSync (Rev 2 / D14)', () => {
  // 负例 C：命中后刷新了第 1 页，但没有同步分页 state → 列表内容（第 1 页）与
  // Table current（旧页）不一致。其余判据（核对/提示/恢复入口/编辑早退）都齐全，
  // 只有 foundPageSync 必须判红，证明该判据不是恒真。
  const noPageSync = `
  const reportSubmitFailure = async ({ values, failureText, ambiguous, error, asConflict }) => {
    const isEditMode = formMode === 'edit' && Boolean(editingMerchant);
    if (isEditMode) {
      if (asConflict) setFormConflict(failureText);
      else message.error(failureText);
      return;
    }
    const { found, reconcileFailed } = await reconcileCreatedMerchant(values?.name);
    if (found) {
      await fetchMerchants({ page: 1 });
    }
    const notice = createFailureNotice({ found, reconcileFailed, ambiguous, error, fallback: failureText, failureText });
    if (notice.status === 'failed') {
      if (asConflict) setFormConflict(notice.text);
      else message.error(notice.text);
      return;
    }
    setFormConflict('');
    setCreateOutcome(notice);
  };

  const handleSubmit = async (values) => {
    try {
      const resp = await api.post('/merchants', values);
      if (!isBusinessSuccess(resp)) {
        const asConflict = isBusinessCorrectableConflict(resp);
        await reportSubmitFailure({ values, failureText: resp?.message || '操作失败', ambiguous: false });
        return;
      }
    } catch (error) {
      const correctable = isBusinessCorrectableConflict(error);
      await reportSubmitFailure({ values, failureText: String(error), ambiguous: true, error, asConflict: correctable });
    }
  };

  <Alert data-testid="merchant-create-outcome" message={createOutcome.text} action={createOutcome.status === 'created' ? '查看该商户' : '刷新列表核对'} />
`;

  const wiring = evaluateWiring(noPageSync);
  assert.equal(wiring.reconcileCall, true, '负例 C 必须先能通过核对判据（否则测不到 D14）');
  assert.equal(wiring.refreshOnFound, true, '负例 C 已经刷新了第 1 页');
  assert.equal(wiring.foundPageSync, false, '命中刷新但未 setPage(1) 必须判红（D14）');
  emit('WIRING_FOUND_PAGE_SYNC_RED', 1);
});
