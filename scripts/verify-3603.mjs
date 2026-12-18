#!/usr/bin/env node
// #3603 — PC 实名审核队列合并「认证对象」与「第二证件类型」为单一最左纯文本列
// 的真实 DOM 证据（R1）。
//
// 沿用 verify-3562.mjs / verify-3518.mjs 的 esbuild + headless Chromium +
// MemoryRouter + fetch stub 模式：打包真实 FaceReviewPage，渲染 7 行队列
// （registration / identity / second_doc × student/teacher/work/other/空类型）
// 与 2 条历史，读取真实 DOM 并点击通过/驳回弹窗与历史详情。
//
// 用法：node scripts/verify-3603.mjs
// 输出：R1_* token；退出码 0 = 全部断言通过，1 = 断言失败，2 = Chromium 缺失。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3603/page');
const VIRTUAL_TIME_BUDGET = 30000;

const FIXTURES = {
  list: [
    {
      batch_id: 'b-reg-3603',
      user_id: 'u-reg-3603',
      user_name: '王注册',
      kind: 'registration',
      id_photos: ['/uploads/media/id_photos/3603_front.jpg', '/uploads/media/id_photos/3603_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-reg/selfie.jpg'],
      submitted_at: '2026-12-16T10:00:00Z',
      id_info_collected: true,
      id_photo_other_type: '',
    },
    {
      batch_id: 'b-identity-3603',
      user_id: 'u-identity-3603',
      user_name: '赵身份',
      kind: 'identity',
      id_photos: ['/uploads/media/id_photos/3603_id_front.jpg', '/uploads/media/id_photos/3603_id_back.jpg'],
      selfie_urls: ['/uploads/media/face_captures/u-id/selfie.jpg'],
      submitted_at: '2026-12-16T10:01:00Z',
      id_info_collected: true,
      id_photo_other_type: 'work',
    },
    {
      batch_id: 'b-student-3603',
      user_id: 'u-student-3603',
      user_name: '张学生',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3603_student.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:02:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'student',
    },
    {
      batch_id: 'b-teacher-3603',
      user_id: 'u-teacher-3603',
      user_name: '李老师',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3603_teacher.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:03:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'teacher',
    },
    {
      batch_id: 'b-work-3603',
      user_id: 'u-work-3603',
      user_name: '孙工作',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3603_work.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:04:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'work',
    },
    {
      batch_id: 'b-other-3603',
      user_id: 'u-other-3603',
      user_name: '周其他',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3603_other.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:05:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: 'other',
    },
    {
      batch_id: 'b-unset-3603',
      user_id: 'u-unset-3603',
      user_name: '吴未定',
      kind: 'second_doc',
      id_photos: ['/uploads/media/id_photos/3603_unset.jpg'],
      selfie_urls: [],
      submitted_at: '2026-12-16T10:06:00Z',
      has_second_doc: true,
      id_photo_other_verified: false,
      id_photo_other_type: '',
    },
  ],
  history: [
    {
      batch_id: 'h-student-3603',
      user_id: 'u-student-3603',
      user_name: '张学生',
      real_name: '张学生',
      kind: 'second_doc',
      result: 'approve',
      reviewed_by: '审核员甲',
      reviewed_at: '2026-12-16T11:00:00Z',
      submitted_at: '2026-12-16T10:02:00Z',
      second_doc_type: 'student',
    },
    {
      batch_id: 'h-unset-3603',
      user_id: 'u-unset-3603',
      user_name: '吴未定',
      real_name: '吴未定',
      kind: 'second_doc',
      result: 'approve',
      reviewed_by: '审核员甲',
      reviewed_at: '2026-12-16T11:05:00Z',
      submitted_at: '2026-12-16T10:06:00Z',
    },
  ],
};

mkdirSync(OUT_DIR, { recursive: true });

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright');
  if (!existsSync(base)) return null;
  const dirs = readdirSync(base);
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ];
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel);
      if (existsSync(candidate)) return candidate;
    }
  }
  return null;
}

const CHROME = findChrome();
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND');
  process.exit(2);
}

const PAGE_PRELUDE = `
const FIXTURES = ${JSON.stringify(FIXTURES)};
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
function encode64(text) {
  const bytes = new TextEncoder().encode(text);
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}
function publish(payload) {
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = encode64(JSON.stringify(payload));
  document.body.appendChild(pre);
}
function norm(text) {
  return (text || '').replace(/\\s+/g, '');
}
function jsonResponse(payload, status) {
  return new Response(JSON.stringify(payload), {
    status: status || 200,
    headers: { 'Content-Type': 'application/json' },
  });
}
window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  if (method === 'GET' && /\\/admin\\/face-review\\/queue(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: FIXTURES.list, total: 7, page: 1, page_size: 20 } });
  }
  if (method === 'GET' && /\\/admin\\/face-review\\/history(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: FIXTURES.history, total: 2, page: 1, page_size: 20 } });
  }
  return jsonResponse({ code: 20000, data: {} });
};
async function waitFor(fn, timeout) {
  const deadline = Date.now() + (timeout || 12000);
  while (Date.now() < deadline) {
    const value = fn();
    if (value) return value;
    await wait(120);
  }
  return null;
}
function visibleRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => row.querySelector('[data-testid="queue-review-target"]'));
}
function historyRows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((row) => Array.from(row.querySelectorAll('button')).some((b) => norm(b.textContent) === norm('查看详情')));
}
function rowTarget(row) {
  const el = row.querySelector('[data-testid="queue-review-target"]');
  return el ? norm(el.textContent) : '';
}
function firstCellText(row) {
  const td = row.querySelector('td');
  return td ? norm(td.textContent) : '';
}
function firstCellHasTag(row) {
  const td = row.querySelector('td');
  return td ? td.querySelectorAll('.ant-tag').length : -1;
}
function rowButton(row, label) {
  return Array.from(row.querySelectorAll('button')).find((b) => norm(b.textContent) === label) || null;
}
function findModal(testId) {
  return Array.from(document.querySelectorAll('.ant-modal')).find((m) => m.querySelector('[data-testid="' + testId + '"]')) || null;
}
`;

const PAGE_BODY = `
async function main() {
  const measurements = {
    R1_COLUMNS_OK: 0,
    R1_ID_TARGET_OK: 0,
    R1_TYPE_TARGETS_OK: 0,
    R1_UNSET_TARGET_OK: 0,
    R1_NO_TYPE_PREFIX_OK: 0,
    R1_MODAL_TYPE_OK: 0,
    R1_HISTORY_TYPE_OK: 0,
    R1_RENDER_ERRORS: 0,
  };
  const details = {};
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(
    MemoryRouter,
    null,
    React.createElement(FaceReviewPage, null),
  ));

  const rows = await waitFor(() => {
    const found = visibleRows();
    return found.length === 7 ? found : null;
  }, 12000);
  if (!rows) {
    details.error = 'queue rows not rendered';
    details.bodyText = document.body.innerText.slice(0, 800);
    measurements.R1_RENDER_ERRORS = ERRORS.length || 1;
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  const byUser = {};
  for (const row of rows) byUser[(row.innerText || '').trim()] = row;
  const findRow = (name) => rows.find((r) => (r.innerText || '').includes(name)) || null;
  const rowReg = findRow('王注册');
  const rowIdentity = findRow('赵身份');
  const rowStudent = findRow('张学生');
  const rowTeacher = findRow('李老师');
  const rowWork = findRow('孙工作');
  const rowOther = findRow('周其他');
  const rowUnset = findRow('吴未定');
  details.rowCount = rows.length;
  details.foundUsers = Object.keys(byUser).map((t) => t.slice(0, 40));
  if (!rowReg || !rowIdentity || !rowStudent || !rowTeacher || !rowWork || !rowOther || !rowUnset) {
    details.error = 'fixture rows missing';
    details.targets = rows.map((r) => rowTarget(r));
    measurements.R1_RENDER_ERRORS = ERRORS.length || 1;
    publish({ measurements, details, errors: ERRORS });
    return;
  }

  const headers = Array.from(document.querySelectorAll('.ant-table-thead th')).map((th) => norm(th.textContent));
  const expectedHeaders = ['认证对象', '用户', '证件照片', '自拍照', '自拍视频', '提交时间', '操作'].map(norm);
  details.headers = headers;
  measurements.R1_COLUMNS_OK =
    headers.length === expectedHeaders.length &&
    headers.every((h, i) => h === expectedHeaders[i]) &&
    !headers.includes(norm('第二证件类型')) ? 1 : 0;

  measurements.R1_ID_TARGET_OK =
    rowTarget(rowReg) === norm('身份证') && firstCellText(rowReg) === norm('身份证') && firstCellHasTag(rowReg) === 0 &&
    rowTarget(rowIdentity) === norm('身份证') && firstCellText(rowIdentity) === norm('身份证') && firstCellHasTag(rowIdentity) === 0 ? 1 : 0;

  const typeChecks = [
    [rowStudent, '学生证'],
    [rowTeacher, '教职工证'],
    [rowWork, '工作证'],
    [rowOther, '其他'],
  ];
  measurements.R1_TYPE_TARGETS_OK = typeChecks.every(([row, label]) =>
    rowTarget(row) === norm(label) && firstCellText(row) === norm(label) && firstCellHasTag(row) === 0) ? 1 : 0;

  measurements.R1_UNSET_TARGET_OK =
    rowTarget(rowUnset) === norm('第二证件（未指定类型）') &&
    firstCellText(rowUnset) === norm('第二证件（未指定类型）') &&
    firstCellHasTag(rowUnset) === 0 &&
    !firstCellText(rowUnset).includes(norm('身份证')) &&
    firstCellText(rowUnset) !== '-' &&
    firstCellText(rowUnset) !== '' ? 1 : 0;

  const queueTable = document.querySelector('.ant-table');
  const queueText = queueTable ? (queueTable.innerText || '') : (document.body.innerText || '');
  const legacyEl = document.querySelector('[data-testid="queue-second-doc-type"]');
  measurements.R1_NO_TYPE_PREFIX_OK =
    !queueText.includes('第二证件类型：') && !legacyEl && !headers.includes(norm('第二证件类型')) ? 1 : 0;
  details.queueTextSample = queueText.slice(0, 400);

  // 弹窗：有类型只读展示（通过 + 驳回），空类型兼容（通过 + 驳回）。
  rowButton(rowStudent, '通过').click();
  let modal = await waitFor(() => {
    const m = findModal('approve-modal');
    const el = m && m.querySelector('[data-testid="second-doc-history-type"]');
    return el && norm(el.textContent).includes(norm('第二证件类型：学生证')) && norm(el.textContent).includes('只读') ? m : null;
  }, 8000);
  const studentApproveOk = Boolean(modal);

  rowButton(rowStudent, '驳回').click();
  modal = await waitFor(() => {
    const m = findModal('reject-modal');
    const el = m && m.querySelector('[data-testid="second-doc-history-type"]');
    return el && norm(el.textContent).includes(norm('第二证件类型：学生证')) && norm(el.textContent).includes('只读') ? m : null;
  }, 8000);
  const studentRejectOk = Boolean(modal);

  rowButton(rowUnset, '通过').click();
  modal = await waitFor(() => {
    const m = findModal('approve-modal');
    const el = m && m.querySelector('[data-testid="second-doc-type-unset"]');
    return el && norm(el.textContent).includes(norm('未指定（历史数据）')) ? m : null;
  }, 8000);
  const unsetApproveOk = Boolean(modal);

  rowButton(rowUnset, '驳回').click();
  modal = await waitFor(() => {
    const m = findModal('reject-modal');
    const el = m && m.querySelector('[data-testid="second-doc-type-unset"]');
    return el && norm(el.textContent).includes(norm('未指定（历史数据）')) ? m : null;
  }, 8000);
  const unsetRejectOk = Boolean(modal);
  measurements.R1_MODAL_TYPE_OK = studentApproveOk && studentRejectOk && unsetApproveOk && unsetRejectOk ? 1 : 0;
  details.modalChecks = { studentApproveOk, studentRejectOk, unsetApproveOk, unsetRejectOk };

  // 审核历史详情：仍展示类型与空值兼容文案。
  const historyTab = Array.from(document.querySelectorAll('.ant-tabs-tab')).find((el) => norm(el.textContent).includes(norm('审核历史')));
  if (!historyTab) throw new Error('history tab missing');
  historyTab.click();
  const hRows = await waitFor(() => {
    const found = historyRows();
    return found.length === 2 ? found : null;
  }, 12000);
  if (!hRows) throw new Error('history rows not rendered');
  const hA = hRows.find((r) => (r.innerText || '').includes('张学生'));
  const hB = hRows.find((r) => (r.innerText || '').includes('吴未定'));
  if (!hA || !hB) throw new Error('history fixture rows missing');

  rowButton(hA, '查看详情').click();
  modal = await waitFor(() => {
    const m = findModal('history-second-doc-type');
    const el = m && m.querySelector('[data-testid="history-second-doc-type"]');
    return el && norm(el.textContent).includes(norm('学生证')) ? m : null;
  }, 8000);
  const histAOk = Boolean(modal);

  rowButton(hB, '查看详情').click();
  modal = await waitFor(() => {
    const m = findModal('history-second-doc-type-unset');
    const el = m && m.querySelector('[data-testid="history-second-doc-type-unset"]');
    return el && norm(el.textContent).includes(norm('未指定（历史数据）')) ? m : null;
  }, 8000);
  const histBOk = Boolean(modal);
  measurements.R1_HISTORY_TYPE_OK = histAOk && histBOk ? 1 : 0;
  details.historyChecks = { histAOk, histBOk };

  measurements.R1_RENDER_ERRORS = ERRORS.length;
  publish({ measurements, details, errors: ERRORS });
}
main().catch((error) => {
  publish({
    measurements: {
      R1_COLUMNS_OK: 0,
      R1_ID_TARGET_OK: 0,
      R1_TYPE_TARGETS_OK: 0,
      R1_UNSET_TARGET_OK: 0,
      R1_NO_TYPE_PREFIX_OK: 0,
      R1_MODAL_TYPE_OK: 0,
      R1_HISTORY_TYPE_OK: 0,
      R1_RENDER_ERRORS: 1,
    },
    details: { error: String((error && error.stack) || error) },
    errors: ERRORS,
  });
});
`;

function entrySource() {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter } from 'react-router-dom';",
    "import FaceReviewPage from './src/pages/admin/face-review/index.jsx';",
    PAGE_PRELUDE + PAGE_BODY,
  ].join('\n');
}

async function bundle(entry, outfile) {
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.png': 'dataurl', '.svg': 'dataurl', '.jpg': 'dataurl' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        MODE: 'production',
        DEV: false,
        PROD: true,
      }),
    },
    logLevel: 'silent',
  });
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

async function runPage() {
  const bundleFile = resolve(OUT_DIR, 'bundle-page.js');
  await bundle(entrySource(), bundleFile);
  const pageFile = resolve(OUT_DIR, 'page.html');
  writeFileSync(
    pageFile,
    `<!doctype html><html><body><div id="root"></div><script src="./bundle-page.js"></script></body></html>`,
  );
  const result = runChromium(pageFile);
  const out = {
    measurements: result.measurements || {},
    details: result.details || {},
    errors: result.errors || [],
  };
  if (process.env.VERIFY_OUT) {
    writeFileSync(process.env.VERIFY_OUT, JSON.stringify(out, null, 2));
  }
  console.log(`HARNESS_OK=${Object.keys(out.measurements).length}`);
  return out;
}

runPage().then((out) => {
  const m = out.measurements || {};
  const tokenNames = [
    'R1_COLUMNS_OK',
    'R1_ID_TARGET_OK',
    'R1_TYPE_TARGETS_OK',
    'R1_UNSET_TARGET_OK',
    'R1_NO_TYPE_PREFIX_OK',
    'R1_MODAL_TYPE_OK',
    'R1_HISTORY_TYPE_OK',
    'R1_RENDER_ERRORS',
  ];
  for (const name of tokenNames) console.log(`${name}=${Number.isFinite(m[name]) ? m[name] : 0}`);
  const ok = m.R1_COLUMNS_OK === 1 &&
    m.R1_ID_TARGET_OK === 1 &&
    m.R1_TYPE_TARGETS_OK === 1 &&
    m.R1_UNSET_TARGET_OK === 1 &&
    m.R1_NO_TYPE_PREFIX_OK === 1 &&
    m.R1_MODAL_TYPE_OK === 1 &&
    m.R1_HISTORY_TYPE_OK === 1 &&
    m.R1_RENDER_ERRORS === 0;
  if (!ok && out.details) {
    console.error(`DETAILS=${JSON.stringify(out.details).slice(0, 800)}`);
  }
  console.log(`HARNESS_ASSERT_OK=${ok ? 1 : 0}`);
  process.exit(ok ? 0 : 1);
}).catch((error) => {
  console.error(String((error && error.stack) || error));
  console.error('HARNESS_FAILED');
  process.exit(1);
});
