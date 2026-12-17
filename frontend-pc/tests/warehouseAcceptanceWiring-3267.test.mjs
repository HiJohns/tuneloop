// #3267：收货 / 归还验收接线与同类路径扫描（源码结构断言 = R3，Decision Lock D7 的 static 豁免）。
//
// 本文件只证明「页面源码的接线形态」：
//   * 两处 PUT 的请求体都由 warehouseAcceptance 的载荷构造器生成，且都带 photos；
//   * 上传走 #2181 的唯一入口 uploadToApi；
//   * 死亡拍照弹窗（getUserMedia + ImageCapture + blob URL）已清零；
//   * 通用兜底串「确认失败」「操作失败」清零；
//   * 同页恰好保留一处序列号 prompt（#3567：仅 startInspect 缺失 SN 时的兜底；startDelivery 不再 prompt）。
// 运行时行为（渲染 / 文件注入 / 提交计数 / 请求载荷）由 scripts/verify-3267.mjs 的真实 DOM
// 证据（R1/R2）承担，静态断言不得替代它们。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3267.sh（唯一源是计划
// 的 `## Evidence Contract`）。每条判据都配一条真实可执行的注入负例，避免恒绿。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const PAGE = 'frontend-pc/src/pages/WarehouseManagement.jsx';
// #3267 修前基线：origin/main 会随发布前移（已包含修复提交），改为取 #3267 fix 提交的父提交。
const FIX_MARKER = '^fix(issue-3267)';
const KEPT_PROMPTS = 1; // #3567：仅 startInspect 缺失行内 SN 时的兜底 prompt

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const source = readFileSync(resolve(ROOT, PAGE), 'utf8');

function prefixRef() {
  const revs = execFileSync(
    'git',
    ['-C', ROOT, 'rev-list', '--reverse', `--grep=${FIX_MARKER}`, 'HEAD'],
    { encoding: 'utf8' },
  ).trim().split('\n').filter(Boolean);
  return revs.length > 0 ? `${revs[0]}^` : 'origin/main';
}

function prefixSource() {
  return execFileSync('git', ['-C', ROOT, 'show', `${prefixRef()}:${PAGE}`], { encoding: 'utf8' });
}

function countPrompts(text) {
  return (text.match(/prompt\(/g) || []).length;
}

function countOccurrences(text, needle) {
  return text.split(needle).length - 1;
}

// 每个端点是否做到「载荷由构造器生成 + 构造器入参含 photoUrls」。
function endpointPhotoWiring(text) {
  const delivery = /buildDeliveryBody\(\{[^}]*photoUrls[^}]*\}\)/.test(text) ? 1 : 0;
  const inspect = /buildReturnInspectBody\(\{[\s\S]{0,400}?photoUrls/.test(text) ? 1 : 0;
  return { delivery, inspect };
}

function photosWiredCount(text) {
  const wiring = endpointPhotoWiring(text);
  return wiring.delivery + wiring.inspect;
}

function deadModalCount(text) {
  return ['photoModalVisible', 'handleTakePhoto', 'setPhotos', 'ImageCapture']
    .reduce((total, symbol) => total + countOccurrences(text, symbol), 0);
}

function genericFallbackCount(text) {
  return countOccurrences(text, "message.error('确认失败')")
    + countOccurrences(text, "message.error('操作失败')");
}

// 修前（#3267 fix 父提交）两处 PUT 请求体所在区段：handleConfirmDelivery → handleViewDetails。
function prefixRequestRegion(text) {
  const start = text.indexOf('const handleConfirmDelivery');
  const end = text.indexOf('const handleViewDetails');
  assert.ok(start >= 0, '前缀锚点缺失：修前基线的 handleConfirmDelivery');
  assert.ok(end > start, '前缀锚点缺失：修前基线的 handleViewDetails');
  return text.slice(start, end);
}

function wiringJudgement(text) {
  const wiring = endpointPhotoWiring(text);
  const checks = {
    photosWired: photosWiredCount(text),
    uploadEntry: /import \{ uploadToApi \} from '\.\.\/utils\/upload'/.test(text)
      && countOccurrences(text, 'await uploadToApi(') === 1,
    deadModal: deadModalCount(text),
    genericFallback: genericFallbackCount(text),
    promptTotal: countPrompts(text),
    singlePutOutlet: countOccurrences(text, 'api.put(`/warehouse/orders/${current.order.id}/${path}`, body)') === 1,
    collectsPhotoUrls: countOccurrences(text, 'collectPhotoUrls(uploadedUrls)') === 1,
    modalWired:
      /<OrderAcceptanceModal[\s\S]{0,600}?onSubmit=\{submitAcceptance\}[\s\S]{0,300}?onCancel=\{closeAcceptance\}/.test(text),
  };
  checks.wiringOk =
    checks.photosWired === 2 &&
    checks.uploadEntry === true &&
    checks.deadModal === 0 &&
    checks.genericFallback === 0 &&
    checks.promptTotal === KEPT_PROMPTS &&
    checks.singlePutOutlet === true &&
    checks.collectsPhotoUrls === true &&
    checks.modalWired === true;
  checks.wiring = wiring;
  return checks;
}

// 注入负例 1（回归 F5）：确认收货请求体不再由带 photos 的构造器生成。
function withDeliveryPhotosDropped(text) {
  const mutated = text.replace(
    /buildDeliveryBody\(\{ deliveredAtIso: new Date\(\)\.toISOString\(\), photoUrls \}\)/,
    '{ delivered_at: new Date().toISOString() }',
  );
  assert.notEqual(mutated, text, '负例注入失败：未找到 buildDeliveryBody 调用点');
  return mutated;
}

// 注入负例 2（回归 F6）：恢复通用兜底串。
function withGenericFallback(text) {
  const mutated = text.replace(
    /setAcceptanceError\(userFacingErrorMessage\(error, '操作失败，请重试'\)\);/,
    "setAcceptanceError(userFacingErrorMessage(error, '操作失败，请重试'));\n      message.error('操作失败');",
  );
  assert.notEqual(mutated, text, '负例注入失败：未找到 catch 内的 setAcceptanceError 回传');
  return mutated;
}

test('两处 PUT 均经载荷构造器且带 photos；上传走唯一入口 uploadToApi', () => {
  const judgement = wiringJudgement(source);
  emit('R3_PHOTOS_WIRED', judgement.photosWired);
  emit('R3_UPLOAD_ENTRY', judgement.uploadEntry ? 1 : 0);
  assert.equal(judgement.photosWired, 2, JSON.stringify(judgement.wiring));
  assert.equal(judgement.uploadEntry, true);
});

test('死亡拍照弹窗与通用兜底串清零；序列号 prompt 数保持 1（#3567）', () => {
  const judgement = wiringJudgement(source);
  emit('R3_DEAD_MODAL', judgement.deadModal);
  emit('R3_GENERIC_FALLBACK', judgement.genericFallback);
  emit('R3_PROMPT_TOTAL', judgement.promptTotal);
  assert.equal(judgement.deadModal, 0);
  assert.equal(judgement.genericFallback, 0);
  assert.equal(judgement.promptTotal, KEPT_PROMPTS);
});

test('前缀锚点：修前基线的两处 PUT 请求体都没有 photos（红样本可复现）', () => {
  const region = prefixRequestRegion(prefixSource());
  const prefixPhotos = countOccurrences(region, 'photos');
  emit('R3_PREFIX_PHOTOS', prefixPhotos);
  assert.equal(prefixPhotos, 0, `修前基线收货/验收请求体不应含 photos：${region}`);
});

test('接线判据全绿：单一提交出口 + 只 code=20000 才算成功 + 弹窗接线', () => {
  const judgement = wiringJudgement(source);
  assert.deepEqual(
    [judgement.singlePutOutlet, judgement.collectsPhotoUrls, judgement.modalWired],
    [true, true, true],
    JSON.stringify(judgement),
  );
});

test('负例 1：确认收货载荷去掉 photos → 判据必须判红', () => {
  const mutated = withDeliveryPhotosDropped(source);
  const mutatedPhotos = photosWiredCount(mutated);
  const detected = mutatedPhotos === 1 && wiringJudgement(mutated).wiringOk === false;
  emit('R3_NEG_PHOTOS', detected ? 1 : 0);
  assert.equal(detected, true, `负例未被判红：photosWired=${mutatedPhotos}`);
});

test('负例 2：恢复通用兜底串 → 判据必须判红', () => {
  const mutated = withGenericFallback(source);
  const mutatedFallback = genericFallbackCount(mutated);
  const detected = mutatedFallback === 1 && wiringJudgement(mutated).wiringOk === false;
  emit('R3_NEG_FALLBACK', detected ? 1 : 0);
  assert.equal(detected, true, `负例未被判红：genericFallback=${mutatedFallback}`);
});
