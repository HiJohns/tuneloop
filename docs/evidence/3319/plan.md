## Accepted Plan (Rev 1)

Issue: #3319 — [Bug] PC 商户创建失败未核对实际结果：失败提示 ≠ 未创建，重试撞「商户名已存在」且无恢复路径
Checks-Index: v1

Tags: bug, code:js, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js" --files "frontend-pc/src/utils/createOutcome.js,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/tests/createOutcome-3319.test.mjs,frontend-pc/tests/createOutcomeWiring-3319.test.mjs,scripts/verify-3319.sh,docs/spec/ui/ui.md,docs/evidence/3319/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> 选择器触发 `WARN:CHECK_CAP dropped=…`（cap=5）：被丢弃模块统一记 `SKIP:CHECK_NOT_SELECTED <module>`，其硬要求由 `AGENTS.md` 既有规则承载：
> `silent-error-check`（核对失败必须 `console.error` + 显式降级为 `reconcileFailed`，禁止静默吞错）、`reachability`（`reconcileCreatedMerchant` 的两个生产调用点见 §2.4）、`core-doc-check` / `core-update-audit`（`docs/spec/ui/ui.md` 属核心文档 → `## Core Update`）、`contract-check` / `api-path-check`（零端点新增，只消费既有 `GET /api/merchants` / `POST /api/merchants`）、`evidence-provenance`（`verify_lib_provenance`）、`multi-node-collaboration`（本单不跨节点）、`frontend-ui-interaction-check`（UI 证据形态见 D6 静态豁免 + 部署侧复验）。
> `frontend-diag` 走「直接修复」路径：本单根因已由 #2705 运营回执 + Issue 正文代码事实定位（无需再采集 Console 报错），未插入任何诊断日志 → `diag-feasibility` 记 `SKIP:NOT_APPLICABLE`（无 `console.log` 诊断迭代）。
> 选择器无 `WARN:CHECK_UNKNOWN_TAG`（`bug` / `code:js` 均在 `prompts/checks/index.tsv` 注册）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|grep` / `sed` / `ls` / `bash scripts/api-endpoint-check.sh --extract` / `bash scripts/select-checks.sh --list`；**未**跑 `node --test`、`npm run build`、`npx eslint`、`go build/test`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `874252558`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 创建失败的两个分支都**只提示、不核对** | `frontend-pc/src/pages/MerchantManagement.jsx:193-201`（`!isBusinessSuccess(resp)`）、`:210-217`（`catch`） | 非成功码分支只 `setFormConflict` / `message.error`；catch 只 `userFacingErrorMessage(error, '操作失败')` |
| F2 | 传输层失败文案正是「操作失败」，而服务端可能已创建 | `frontend-pc/src/services/apiError.js:93-99`（`userFacingErrorMessage`）+ `docs/spec/api/api.md` §1.3「传输层网络错误（#2609）」 | 浏览器 `TypeError`（断网 / 连接中断 / 响应丢失）不是 `ApiError` → 一律回落调用点兜底 |
| F3 | 成功码已收敛（#2841），本单**不**重复处理 | `:192`（`isBusinessSuccess(resp)`）、`frontend-pc/src/utils/responseCodes.js:16-45` | 20100/20000 双码成功；本单只在**失败**分支加结果核对 |
| F4 | 表单视图**接管**列表区，失败后用户看不到商户列表 | `:387-460`（`renderForm`）+ `:496-500`（`viewMode === 'form'`） | 失败时无法自行判断是否已创建 → 需持久提示 + 恢复入口 |
| F5 | 列表端点无 name 过滤，但 `created_at DESC` + `page=1` 顶部即最新 | `backend/handlers/merchant.go:31-62`（`ListMerchants`：`Order("created_at DESC")`、`pageSize` clamp 20） | 核对用 `GET /api/merchants?page=1&pageSize=20`（`docs/spec/api/api.md` §1.5.2 登记 `GET /api/merchants`，参数拼写 `pageSize`） |
| F6 | 同名 → `400` + `40002`「商户名已存在」 | `backend/handlers/merchant.go:217-224` | 第二次提交落此处；`40002` 属业务可纠正冲突白名单（`frontend-pc/src/utils/formConflict.js:24`）→ 现有分支走 `FormConflictAlert`，用户无恢复路径 |
| F7 | 404/409 返回**对象**、其余非 2xx **抛 ApiError**（带 `code`/`status`） | `frontend-pc/src/services/apiError.js:29-72` | 核对需同时覆盖「返回对象」与「抛出」两种失败形态 |
| F8 | PC **无渲染测试运行器**（`package.json` 只有 `dev/build/preview/lint`） | `frontend-pc/package.json:6-12` | 接线证据沿用 #2674 / #2703 / #2733 / #2998 先例：`node --test` 源码结构断言 + D6 静态豁免 |
| F9 | 同页 `handleDelete` / `saveSettlement` 仍用 `resp.code !== 20000`（#2841 D5 明确保留） | `:117`、`:160` | 本单不得顺手改（回归断言 `WIRING_SUCCESS_PREDICATE=1` 钉住 `code !== 20000` 仍恰好 2 处） |
| F10 | `ui.md` 已登记本页「提交后续（#2841）」的四条口径 | `docs/spec/ui/ui.md:3442-3447` | 本单新增失败核对分支 → 必须同步该节（见 `## Core Update`） |
| F11 | `api.get` 会过滤 `undefined/null/''` 参数并拼 query | `frontend-pc/src/services/api.js:382-389` | 核对调用可直接 `api.get('/merchants', { params: { page: 1, pageSize: 20 } })` |
| F12 | 40104 / idle 超时路径会 `return []`（非对象响应） | `frontend-pc/src/services/api.js:308-322` | `isBusinessSuccess([]) === false` → 核对按「失败」处理，不得抛错 |

## 1. 不变量与判定口径

> **不变量（Issue 原文）**：创建请求失败时，UI 必须给出「结果未知 / 已创建」的可判定反馈与恢复路径；**不得**在结果未知时只断言「操作失败」。

判定顺序（唯一实现 = `frontend-pc/src/utils/createOutcome.js`，页面只消费）：

| 优先级 | 条件 | 用户可见结果 | 恢复路径 |
|---|---|---|---|
| 1 | 核对命中同名商户 | 持久提示「系统内已存在同名商户（上次提交已生效），请勿重复提交」 | 按钮「查看该商户」→ 刷新第 1 页并进入该商户详情 |
| 2 | 核对本身失败 **且** 原失败为「结果未知」（传输层 / 5xx） | 持久提示「提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交」 | 按钮「刷新列表核对」→ 刷新第 1 页并回到列表视图 |
| 3 | 其余（核对成功但未命中 / 明确 4xx / 编辑路径） | 既有文案口径不变：`conflictText`（可纠正冲突）或 `userFacingErrorMessage`（catch）或 `resp.message`（其它） | 既有（表单内提示 / toast） |

## 2. 实现设计（实现前锁定）

### 2.1 新增纯函数模块 `frontend-pc/src/utils/createOutcome.js`

```js
import { userFacingErrorMessage } from '../services/apiError.js'

export const CREATED_NOTICE = '系统内已存在同名商户（上次提交已生效），请勿重复提交'
export const UNKNOWN_NOTICE = '提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交'
export const MERCHANT_PAGE_SIZE = 20          // GET /api/merchants 默认页大小（api.md §1.5.2）

export function normalizeMerchantName(value)   // 非字符串 → ''；否则 trim + toLowerCase
export function findCreatedMerchant(list, submittedName)  // trim + 大小写不敏感 + 完全匹配；损坏输入 → null
export function isAmbiguousCreateFailure(error) // 非对象 / name !== 'ApiError' / status>=500 / 无 status → true；ApiError 4xx → false
export function createFailureNotice({ found, reconcileFailed, ambiguous, error, fallback, failureText })
```

`createFailureNotice` 是**唯一**结果判定出口（逐条实现，禁止页面自写优先级）：

1. `found` 为对象 → `{ status: 'created', text: CREATED_NOTICE, merchantId: String(found.id || '') }`；
2. 否则先解析既有文案：`failureText` 非空字符串 → 用它（trim）；否则 `userFacingErrorMessage(error, fallback || '操作失败')`；
3. `reconcileFailed === true && ambiguous === true` → `{ status: 'unknown', text: UNKNOWN_NOTICE, merchantId: '' }`（**覆盖**第 2 步文案：结果未知时不得只断言「操作失败」）；
4. 其余 → `{ status: 'failed', text: <第 2 步文案>, merchantId: '' }`。

容错：无参 / 全 `undefined` → 走第 2 步（`userFacingErrorMessage(undefined, '操作失败')` → `'操作失败'`）→ `failed`，**不抛错**。

### 2.2 `findCreatedMerchant` 匹配口径（Issue 指定）

- `submittedName` 非字符串 → `null`；`list` 非数组 → `null`；`list` 内非对象元素跳过。
- 两侧都 `trim().toLowerCase()` 后**完全相等**（不做前缀/模糊匹配）。
- 命中返回该行对象（供页面取 `id` 与名称），未命中返回 `null`。
- 口径来源：Issue「实现方向」第 1 条；后端判重为 `tenant_id + name` **精确**匹配（F6），因此大小写不敏感命中在提示文案上统一表述为「同名商户」而非「刚创建的那条」。

### 2.3 `isAmbiguousCreateFailure`（「结果未知」的判定）

| 输入 | 返回值 | 理由 |
|---|---|---|
| `null` / 非对象抛出值 | `true` | 无法判定服务端是否已处理 |
| `name !== 'ApiError'`（浏览器 `TypeError`：断网/中断/代理） | `true` | 请求可能已到达服务端（F2） |
| `ApiError` 且 `status >= 500` | `true` | 5xx 可能已落库（姊妹单 #3318 的非原子残留场景） |
| `ApiError` 且 `400 <= status < 500` | `false` | 服务端已明确拒绝，未创建 |
| `ApiError` 且 `status` 非有限数字 | `true` | 无法判定 → fail-closed 到「结果未知」 |

### 2.4 页面接线 `frontend-pc/src/pages/MerchantManagement.jsx`

1. **导入**：antd `Alert`；`createOutcome.js` 的 `findCreatedMerchant` / `createFailureNotice` / `isAmbiguousCreateFailure` / `MERCHANT_PAGE_SIZE`。
2. **状态**：`const [createOutcome, setCreateOutcome] = useState(null);`（`null | { status, text, merchantId }`）。
3. **`fetchMerchants(opts = {})`**：默认取当前 `page`/`pageSize`；`opts.page` / `opts.pageSize` 显式覆盖；**返回** `list`（成功）或 `null`（fetch 抛错）。既有 `useEffect([page, pageSize])` 调用点行为不变。
4. **`reconcileCreatedMerchant(submittedName)`**（best-effort，永不抛）：
   ```js
   const response = await api.get('/merchants', { params: { page: 1, pageSize: MERCHANT_PAGE_SIZE } });
   if (!isBusinessSuccess(response)) return { found: null, reconcileFailed: true };
   return { found: findCreatedMerchant(response?.data?.list, submittedName), reconcileFailed: false };
   ```
   `catch` → `console.error('Reconcile error:', error)` + `{ found: null, reconcileFailed: true }`（禁止静默吞错）。
5. **`reportSubmitFailure({ values, failureText, ambiguous, error, asConflict })`**（失败处理唯一入口）：
   - 函数内先求 `const isEditMode = formMode === 'edit' && Boolean(editingMerchant);`（与 `handleSubmit` 选 POST/PUT 的谓词**同一口径**：只有「编辑模式且有目标商户」才不发创建请求）。
   - **编辑模式**（`isEditMode === true`）：原样执行既有语义（`asConflict ? setFormConflict(failureText) : message.error(failureText)`）后 `return`（编辑路径零行为变化，F1/#2700 口径保持）。
   - 创建模式：`await reconcileCreatedMerchant(values?.name)`；`found` 为真时 `fetchMerchants({ page: 1 })`（刷新列表，使该商户可见）。
   - 调 `createFailureNotice({ found, reconcileFailed, ambiguous, error, fallback: failureText, failureText })`：
     - `status === 'failed'` → 既有语义（同上）；
     - 否则 `setFormConflict('')` + `setCreateOutcome(notice)`（**不再**弹「操作失败」，也**不再**停在「商户名已存在」）。
6. **`handleSubmit`**：提交开始 `setCreateOutcome(null)`；`const isEditMode = formMode === 'edit' && Boolean(editingMerchant);`（POST/PUT 选择与 §2.4.5 早退共用同一谓词）。
   - `!isBusinessSuccess(resp)`：`asConflict = isBusinessCorrectableConflict(resp)`；`failureText = asConflict ? conflictText(resp, '操作失败，请调整后重试') : (resp?.message || '操作失败')`；`ambiguous: false`（服务端已应答）；`error: null`；`await reportSubmitFailure(...)`；`return`。
   - `catch`：`correctable = isBusinessCorrectableConflict(error)`；`failureText = correctable ? conflictText(error, '操作失败，请调整后重试') : userFacingErrorMessage(error, '操作失败')`；`ambiguous: isAmbiguousCreateFailure(error)`；`error`；`asConflict: correctable`；`await reportSubmitFailure(...)`。
   - 成功路径（`message.success` / `pendingActivationNotice` / 导航）**逐字不变**。
7. **恢复入口**：
   - `openCreatedMerchant()`：`fetchMerchants({ page: 1 })` → `setPage(1)` → 若 `createOutcome.merchantId` 命中返回列表则 `setSelectedMerchant(target)` + `setViewMode('detail')` + `navigate('/merchants/' + target.id)`，否则 `setViewMode('detail')` + `navigate('/merchants')`；先 `setCreateOutcome(null)`。
   - `openMerchantListForCheck()`：同上但不选具体商户（`navigate('/merchants')`），用于「结果未知」。
8. **持久提示节点（页面级，跨 `viewMode` 常驻）**：放在 `<div style={{ padding: 24 }}>` 顶部、`<Card title="商户管理">` 之前：
   ```jsx
   {createOutcome && (
     <Alert type="warning" showIcon data-testid="merchant-create-outcome" style={{ marginBottom: 16 }}
       message={createOutcome.text}
       action={createOutcome.status === 'created'
         ? <Button size="small" onClick={openCreatedMerchant}>查看该商户</Button>
         : <Button size="small" onClick={openMerchantListForCheck}>刷新列表核对</Button>} />
   )}
   ```
9. **40002 同路径**：`40002` 由传输层抛 `ApiError`（HTTP 400，F7）→ 落 `catch` 的 `correctable` 分支 → **同样**经 `reportSubmitFailure` 核对；命中即给「已存在 + 查看该商户」，未命中保留「商户名已存在」持久提示（Issue「实现方向」第 3 条）。

### 2.5 测试（`node --test`，PC 无渲染运行时）

| 文件 | 覆盖 |
|---|---|
| `frontend-pc/tests/createOutcome-3319.test.mjs` | `findCreatedMerchant`：完全匹配 / trim / 大小写 / 未命中 / 空列表 / `null`、非数组、非对象元素、缺失 name、非字符串 `submittedName`（不抛错）；`isAmbiguousCreateFailure`：TypeError / 普通 Error / ApiError 500 / ApiError 503 / ApiError 400 / ApiError 403 / `null` / 无 status；`createFailureNotice`：found → created + merchantId、`reconcileFailed && ambiguous` → unknown（覆盖文案）、`reconcileFailed` 但非 ambiguous → failed（既有文案）、`failureText` 为空回退 `userFacingErrorMessage`（ApiError 透传 / TypeError 回落 fallback）、无参 → failed「操作失败」 |
| `frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | 读真实页面源码的结构断言 + 两个注入负例（见 §2.6） |

### 2.6 接线守卫判据（`createOutcomeWiring-3319.test.mjs`）

对真实 `MerchantManagement.jsx` 求值，且对**合成的旧形态片段**求值证明可证伪：

| 断言 | 判据 |
|---|---|
| `WIRING_RECONCILE_CALL` | 页面含 `await reconcileCreatedMerchant(` 且 `reportSubmitFailure` 内调用 `createFailureNotice(` |
| `WIRING_REFRESH_ON_FOUND` | `reportSubmitFailure` 内 `found` 为真时调用 `fetchMerchants({ page: 1 })` |
| `WIRING_NOTICE_TESTID` | 存在 `data-testid="merchant-create-outcome"` 且 `message={createOutcome.text}` |
| `WIRING_RECOVERY_ACTION` | 同时存在「查看该商户」与「刷新列表核对」两个 action 文本 |
| `WIRING_CONFLICT_RECONCILE` | `handleSubmit` 的 `catch` 分支调用 `reportSubmitFailure(`，且 `asConflict` 由 `isBusinessCorrectableConflict(error)` 决定（40002 走同一条核对路径） |
| `WIRING_EDIT_PATH_UNCHANGED` | `reportSubmitFailure` 内存在 `isEditMode` 早退（`const isEditMode = formMode === 'edit' && Boolean(editingMerchant)` + `if (isEditMode)`），且早退分支内仍是 `setFormConflict` / `message.error` |
| `WIRING_SUCCESS_PREDICATE` | 页面仍以 `isBusinessSuccess(resp)` 判成功，且 `code !== 20000` 恰好仍为 2 处（F9 回归） |
| `WIRING_OLD_FORM_RED` | 合成旧形态（catch 只 `message.error(userFacingErrorMessage(error, '操作失败'))`、无核对、无 `data-testid`）必须使上述判据全红 |

### 2.7 证据 runner `scripts/verify-3319.sh`

- `source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3319`，末行 `verify_lib_finish 3319 --plan docs/evidence/3319/plan.md`；token 只来自合同（禁止 runner 手写 token 文本以外的新 token）。
- 模式 `r1|r2|r3` 各自写 `docs/evidence/3319/<artifact>`（调用方不需要重定向）；重命令（`node --test` / `npm run build` / `npx eslint`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host --`。
- Node 22 解析顺序沿用 `scripts/verify-3266.sh:78-90`；`node` 缺失 → exit 2（基础设施错误，不得当 PASS）。
- 断言来源：`node --test` 输出中的 token 行 + 退出码；缺失一律 emit `-`（fail-closed）。

## Core Update

[Core Update Required] —— `docs/spec/ui/ui.md` 在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | `:3442-3447`「提交后续（#2841）」只写了成功判定/成功后续/deferred_roles/409 冲突，**无失败后结果核对** | 在该节追加 `- **失败后结果核对（#3319）**`：① 创建失败先 `GET /api/merchants?page=1&pageSize=20` best-effort 核对；② 命中同名（`trim` + 大小写不敏感 + 完全匹配，唯一 owner `frontend-pc/src/utils/createOutcome.js`）→ 页面级持久提示「系统内已存在同名商户（上次提交已生效），请勿重复提交」+「查看该商户」；③ 核对失败且原失败为传输层/5xx → 持久提示「提交结果未知…」+「刷新列表核对」；④ 未命中 → 既有 `userFacingErrorMessage` / `conflictText` 口径不变；⑤ 编辑路径不核对、保持 #2700 catch 语义 | 用户可见行为变更（失败分支新增持久提示 + 恢复入口），不写文档则「失败后该显示什么」无权威口径 |

> 与核心文档**无冲突**：不新增页面/路由/端点，不改 `apiError.js` / `errorMessages.js` / `formConflict.js` 既有口径（只消费）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 结果核对纯函数：同名匹配（trim/大小写/完全匹配）、损坏输入不抛错、「结果未知」仅对传输层/5xx 判定、提示优先级（created > unknown > 既有文案） | `frontend-pc/src/utils/createOutcome.js`、`frontend-pc/tests/createOutcome-3319.test.mjs` | `bash scripts/verify-3319.sh r1` | 修后干净树 + Node 22；无需浏览器/DB | PC 纯函数（`node --test`） | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1`、`UNIT_CASE_INSENSITIVE=1`、`UNIT_TRIM_MATCH=1`、`UNIT_NOT_FOUND=1`、`UNIT_FALLBACK_TEXT=1`、`UNIT_AMBIGUOUS_5XX=1` | `docs/evidence/3319/R1-create-outcome.txt` |
| R2 页面接线（源码结构断言，evidence_type: static，D6 Architect 豁免）：创建失败先核对 → 命中刷新列表并给「查看该商户」；核对失败+结果未知 → 「刷新列表核对」；40002 走同一核对；编辑路径不变；成功判定不回退 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | `bash scripts/verify-3319.sh r2` | 修后干净树 + 两条注入负例（旧形态片段、无核对片段） | PC（static：`node --test` 源码结构断言，无渲染运行时，见 D6） | `WIRING_RECONCILE_CALL=1`、`WIRING_REFRESH_ON_FOUND=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_CONFLICT_RECONCILE=1`、`WIRING_EDIT_PATH_UNCHANGED=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1` | `docs/evidence/3319/R2-wiring.txt` |
| R3 PC 构建与 ESLint：`vite build` 通过；两个改动源文件零 `no-undef` | `frontend-pc/src/utils/createOutcome.js`、`frontend-pc/src/pages/MerchantManagement.jsx` | `bash scripts/verify-3319.sh r3` | 修后干净树 + Node 22 | PC（构建 + 静态检查） | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | `docs/evidence/3319/R3-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 合成列表 `[{id:'m-1',name:'北京店'},{id:'m-2',name:'ABC Store'}]` + 提交名 `'  北京店  '` / `'abc store'` / `'上海店'`；损坏输入 `null` / `'not-an-array'` / `[null,{}]`；错误对象 `{name:'TypeError'}` / `{name:'ApiError',status:500}` / `{name:'ApiError',status:400}` / `null` | `node --test frontend-pc/tests/createOutcome-3319.test.mjs` | `docs/evidence/3319/R1-create-outcome.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 真实 `MerchantManagement.jsx` 源码；负例 A = 合成旧形态（catch 只有 `message.error(userFacingErrorMessage(error, '操作失败'))`）；负例 B = 有 util 但无 `data-testid` / 无恢复按钮的片段 | `node --test frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | `docs/evidence/3319/R2-wiring.txt` |
| R3 | 修后 fix commit 工作树；`frontend-pc` 依赖已安装（`node_modules` 就绪） | `cd frontend-pc && npm run build` + `npx eslint src/utils/createOutcome.js src/pages/MerchantManagement.jsx` | `docs/evidence/3319/R3-build-lint.txt` |

### Assertions

- headers：三条产物首行严格匹配 `^# build=1\.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=false$`。
- row count：R1 `node --test` 顶层用例恰 **9** 个 `ok` 且 `fail 0`；R2 恰 **8** 条断言全绿 + **2** 条负例判红；R3 `vite build` exit 0。
- ID set：R1 `{UNIT_CASES, UNIT_NULL_SAFE, UNIT_CREATED_NOTICE, UNIT_UNKNOWN_NOTICE, UNIT_CASE_INSENSITIVE, UNIT_TRIM_MATCH, UNIT_NOT_FOUND, UNIT_FALLBACK_TEXT, UNIT_AMBIGUOUS_5XX}`；R2 `{WIRING_RECONCILE_CALL, WIRING_REFRESH_ON_FOUND, WIRING_NOTICE_TESTID, WIRING_RECOVERY_ACTION, WIRING_CONFLICT_RECONCILE, WIRING_EDIT_PATH_UNCHANGED, WIRING_SUCCESS_PREDICATE, WIRING_OLD_FORM_RED}`；R3 `{BUILD_EXIT, ESLINT_NO_UNDEF, ESLINT_FILES}`；不得出现计划外 token。
- language：提示文案逐字为 `CREATED_NOTICE` / `UNKNOWN_NOTICE`（R1 断言字符串相等，不是「含中文」）；产物说明行语言不限。
- derived values：`UNIT_CASES=9` = R1 顶层 `test(` 数；`ESLINT_FILES=2` = R3 目标文件数；`WIRING_OLD_FORM_RED=1` = 负例片段在 8 条判据中至少 6 条判红（含 `WIRING_RECONCILE_CALL` / `WIRING_NOTICE_TESTID` / `WIRING_RECOVERY_ACTION`）。
- provenance：三条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R2 产物不得出现「操作失败」作为**唯一**反馈的旧形态通过记录（`WIRING_OLD_FORM_RED` 必须为 1）；R3 产物不得出现 `no-undef` 命中行。

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（列表契约） | `backend/handlers/merchant.go:31-62`（`Order("created_at DESC")`、`page`/`pageSize`）+ `docs/spec/api/api.md` §1.5.2；本单只消费 `GET /api/merchants` |
| Source of truth（创建契约） | `backend/handlers/merchant.go:180-232`（`40002 商户名已存在`）、成功码 `20100`（api.md §1.3）；本单零后端改动 |
| Source of truth（失败形态） | `frontend-pc/src/services/apiError.js:29-99`（404/409 返回对象、其余抛 `ApiError`、`userFacingErrorMessage` 唯一出口） |
| Source of truth（既有文案/冲突口径） | `frontend-pc/src/utils/formConflict.js:24`（白名单唯一 owner）、`frontend-pc/src/services/errorMessages.js`（文案解析唯一 owner）；本单只消费 |
| 端点表核对 | 计划内两个端点 `GET /api/merchants` / `POST /api/merchants` 均来自 `bash scripts/api-endpoint-check.sh --extract`（`OK`），无新增/改名 |
| 差异核对 | F1/F4/F6 与 Issue「代码事实」一致（行号一致，`MerchantManagement.jsx` 在 `origin/develop` 与本地 `HEAD` 逐字相同）；Issue 未提「`fetchMerchants` 返回值」，本单需扩展其签名（D5） |
| 损坏输入拒绝规则 | `findCreatedMerchant`：`list` 非数组 / `submittedName` 非字符串 → `null`；`createFailureNotice` 无参 → `failed`「操作失败」；`reconcileCreatedMerchant` 任何异常 → `{found:null, reconcileFailed:true}`（不抛） |
| 工具 dry-run / 盲区 | (1) `node --test` 只覆盖纯函数与源码结构，**不**证明运行时渲染 → UI 行按 D6 标 `static`，真实浏览器复验归部署侧；(2) 结构断言依赖锚点字符串（`reportSubmitFailure` / `data-testid`），页面重构改锚点必须同步守卫；(3) 核对依赖 `created_at DESC` 排序把新行放在第 1 页顶部——若后台改排序，核对能力需重估（已写 D7）；(4) `npm run build` 时长随依赖变化，命令单条 ≤5 分钟，超时须拆行 |

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 本单只改 PC 前端这一层；后端原子性/幂等键归姊妹单 #3318，不在本单修 | Architect | 已锁定（Issue 正文 + 关联节） |
| D2 | 同名匹配 = `trim` + 大小写不敏感 + **完全**匹配，唯一 owner `createOutcome.js` 的 `findCreatedMerchant` | Architect | 已锁定（Issue「实现方向」第 1 条）；改匹配规则 → 回 Architect |
| D3 | 提示优先级 `created > unknown > 既有文案`；`unknown` **仅**在「核对失败 且 原失败为传输层/5xx」时使用 | Architect | 已锁定（Issue 不变量 + F7/F12）；扩展为「任何失败都显示结果未知」→ REJECT |
| D4 | 不改 `apiError.js` / `errorMessages.js` / `formConflict.js` 既有口径，只消费 | Architect | 已锁定（Issue「实现方向」第 4 条 + #2563/#2604/#2700） |
| D5 | `fetchMerchants` 扩展为 `fetchMerchants(opts = {})` 并返回 `list | null`；既有 `useEffect([page,pageSize])` 行为不变 | Architect | 已锁定（F11 + 核对需显式 page=1）；若改为新增独立 fetch 函数 → 回 Architect 重评 |
| D6 | UI 行采用源码结构断言（`evidence_type: static`）并给予 **Owner/Architect 豁免**：`frontend-pc` 无 jsdom / @testing-library / vitest（F8），真实浏览器「在线失败 + 已落库」复验归部署侧 #2705 复验行（Issue「验收」明确） | Architect（豁免） | 已锁定（#2674 D9 / #2703 D6 / #2733 D6 / #2998 先例 + Issue 正文）；静态断言不得替代部署侧复验 |
| D7 | 核对固定 `page=1&pageSize=20`（后端默认页大小；新行按 `created_at DESC` 落顶部） | Architect | 已锁定（F5）；若后端改排序/页大小 → 另立 Issue 重估 |
| D8 | 恢复入口不做「自动跳转」：命中后只刷新列表 + 展示持久提示的「查看该商户」按钮，由用户点击进入（避免失败后静默切页丢失上下文） | Architect | 已锁定；若 Owner 要求自动跳转 → 回 Architect |
| D9 | 编辑（`formMode='edit'`）路径零行为变化，保持 #2700 catch 语义（`WIRING_EDIT_PATH_UNCHANGED` 钉住） | Architect | 已锁定（Issue Out of Scope 邻近语义） |
| D10 | 部署侧真机/真浏览器「在线失败 + 已落库」复验由 #2705 承担，不作为本单证据行（本单不写 RISK 行，避免把部署侧待办伪装成 N/A） | Architect | 已锁定（Issue「验收」+「Out of Scope」） |

## Out of Scope

- 后端原子性 / 事务 / 幂等键（`POST /api/merchants` 5xx 残留商户行）：姊妹单 #3318。
- 真实浏览器「在线失败 + 已落库」复验（断网/断连 + 真库）：部署侧，归 #2705 复验行。
- 其它页面（商户资料页 `merchant/MerchantProfile.jsx`、成员管理等）的 catch 语义：#2700 已收敛，本单不动。
- 同页 `handleDelete` / `saveSettlement` 的成功判定（`code !== 20000` 两处）：#2841 D5 明确保留。
- 列表端点新增 `name` 过滤参数（本单用 `page=1&pageSize=20` 客户端匹配）：需改后端契约 → 另立 Issue。
- 商户创建成功后的其它 UX（初始密码弹窗、跳过邮箱验证等）：与本单失败分支无关。

## Dependencies

- 前置：无
- 下游：无

平行姊妹单（后端原子性，不阻塞本单）见 `## Out of Scope` 第一条。

### Workload

- Size: S
- Basis: 2 个前端源文件（1 新增纯函数、1 页接线）+ 2 个 `node --test` 用例 + 1 个证据 runner + 1 份核心文档段落 + 3 条证据行；零 migration、零后端、零新端点、零新依赖
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3319.sh r1` | `docs/evidence/3319/R1-create-outcome.txt` | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1`、`UNIT_CASE_INSENSITIVE=1`、`UNIT_TRIM_MATCH=1`、`UNIT_NOT_FOUND=1`、`UNIT_FALLBACK_TEXT=1`、`UNIT_AMBIGUOUS_5XX=1` | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1` | 把 `findCreatedMerchant` 改成子串匹配或去掉 `trim` → `UNIT_TRIM_MATCH` 变 0；把 `createFailureNotice` 的已知判定改成「found 也返回失败文案」→ `UNIT_CREATED_NOTICE` 变 0；把 `isAmbiguousCreateFailure` 对所有 4xx 返回 true → `UNIT_AMBIGUOUS_5XX` 仍 1 但 4xx 用例变红 | dev |
| R2 | `bash scripts/verify-3319.sh r2` | `docs/evidence/3319/R2-wiring.txt` | `WIRING_RECONCILE_CALL=1`、`WIRING_REFRESH_ON_FOUND=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_CONFLICT_RECONCILE=1`、`WIRING_EDIT_PATH_UNCHANGED=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1` | `WIRING_RECONCILE_CALL=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_OLD_FORM_RED=1` | 删掉 `data-testid` 或恢复按钮 → 对应 token 变 0；让 40002 分支在核对前 `return` → `WIRING_CONFLICT_RECONCILE` 变 0；用旧形态片段求值 → `WIRING_OLD_FORM_RED` 必须为 1 | dev |
| R3 | `bash scripts/verify-3319.sh r3` | `docs/evidence/3319/R3-build-lint.txt` | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0` | 任一文件引入未定义标识符 → `ESLINT_NO_UNDEF` 非 0；`vite build` 失败 → `BUILD_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3319/R1-create-outcome.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3319/R2-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3319/R3-build-lint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 首次点「提交」提示「操作失败」，实际商户已创建；再点变成「商户名已存在」，表单内持久提示，用户既无法确认是否成功，也没有任何恢复入口（列表被表单视图接管） |
| trigger | PC `/merchants/new` 创建商户，提交时传输层中断（响应丢失/断网/5xx）或重试命中 `40002` |
| root cause | 失败分支把「请求失败」直接等同于「未创建」：既不核对服务端实际结果，也不提供可见结果与恢复路径；`createFailureNotice` 这类判定逻辑此前**根本不存在**（页面内联 `message.error` / `setFormConflict`） |
| test blind spot | `frontend-pc` 无渲染测试运行器（F8），#2841 只钉住成功码谓词；#2705 的 Playwright 复核全程 `setOffline(true)` 且**无写入**，从未覆盖「在线失败 + 已落库 + 重试」这条路径 |
| same-class paths | 同页 `handleDelete` / `saveSettlement` 的失败分支同样不核对结果（本单 Out of Scope，仅回归钉住其成功判定不变）；后端 `POST /api/merchants` 非原子残留（#3318，另单） |
| fix layer | PC 前端展示/交互层：新增纯函数判定（`createOutcome.js`）+ 页面失败接线（核对 → 持久提示 → 恢复入口）；`POST/GET /api/merchants` 契约零改动 |
| red-green | 红：`origin/develop` 的 `handleSubmit` 失败分支无 `reconcileCreatedMerchant(` / 无 `data-testid="merchant-create-outcome"` / 无「查看该商户」；R2 的旧形态负例必须判红。绿：R1 覆盖匹配与优先级 9 组用例；R2 八条接线判据全绿 + 两条负例判红；R3 构建与 ESLint 通过 |
| prevention | 判定收敛为单一纯函数（页面只消费，禁止自写优先级）；接线守卫含两条注入负例（可证伪）；提示文案与恢复按钮逐字钉住；部署侧真机复验登记在 #2705 复验行（D6/D10），不再以「构建通过」宣告完成 |

### Files（变更文件清单）

- `frontend-pc/src/utils/createOutcome.js`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/createOutcome-3319.test.mjs`
- `frontend-pc/tests/createOutcomeWiring-3319.test.mjs`
- `scripts/verify-3319.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/3319/R1-create-outcome.txt`
- `docs/evidence/3319/R2-wiring.txt`
- `docs/evidence/3319/R3-build-lint.txt`
- `docs/evidence/3319/evidence.json`
- `docs/evidence/3319/pre-ready-3319.json`
- `docs/evidence/3319/plan.md`

## 实施顺序（供 /work）

1. 先落 `docs/evidence/3319/plan.md`（与 Accepted Plan 评论逐字一致；`plan-source.sh --fresh` 会比对）。
2. `frontend-pc/src/utils/createOutcome.js` + `frontend-pc/tests/createOutcome-3319.test.mjs`（先写红用例：未命中 / 损坏输入 / 4xx 不判 unknown），再实现到绿。
3. `frontend-pc/src/pages/MerchantManagement.jsx` 接线（§2.4；删除失败分支的「只提示」路径）。
4. `frontend-pc/tests/createOutcomeWiring-3319.test.mjs`（8 条判据 + 2 条注入负例，锚点见 §2.6）。
5. `scripts/verify-3319.sh`（r1–r3；`verify_lib_provenance` / `verify_lib_finish`；重命令经 `heavy-run.sh`）。
6. `docs/spec/ui/ui.md` 追加「失败后结果核对（#3319）」（`## Core Update` 表内容）。
7. 生成 `docs/evidence/3319/*`（post-fix、干净树）+ `evidence.json`，再跑 `pre-ready-check.sh 3319 …` 产出 `docs/evidence/3319/pre-ready-3319.json`。

*Model: DeepSeek V4.1 Flash 1017*

