## Accepted Plan (Rev 2)

Issue: #3319 — [Bug] PC 商户创建失败未核对实际结果：失败提示 ≠ 未创建，重试撞「商户名已存在」且无恢复路径
Checks-Index: v1

Tags: bug, code:js, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js" --files "frontend-pc/src/utils/createOutcome.js,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/tests/createOutcome-3319.test.mjs,frontend-pc/tests/createOutcomeWiring-3319.test.mjs,frontend-pc/tests/merchantCreateSuccess-2841.test.mjs,scripts/verify-3319.sh,docs/spec/ui/ui.md,docs/evidence/3319/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> 选择器触发 `WARN:CHECK_CAP dropped=…`（cap=5）：被丢弃模块统一记 `SKIP:CHECK_NOT_SELECTED <module>`，其硬要求由 `AGENTS.md` 既有规则承载：
> `silent-error-check`（核对失败必须 `console.error` + 显式降级为 `reconcileFailed`，禁止静默吞错）、`reachability`（`reconcileCreatedMerchant` 的两个生产调用点见 §2.4）、`core-doc-check` / `core-update-audit`（`docs/spec/ui/ui.md` 属核心文档 → `## Core Update`）、`contract-check` / `api-path-check`（零端点新增，只消费既有 `GET /api/merchants` / `POST /api/merchants`）、`evidence-provenance`（`verify_lib_provenance`）、`multi-node-collaboration`（本单不跨节点）、`frontend-ui-interaction-check`（UI 证据形态见 D6 静态豁免 + 部署侧复验）。
> `frontend-diag` 走「直接修复」路径：本单根因已由 #2705 运营回执 + Issue 正文代码事实定位（无需再采集 Console 报错），未插入任何诊断日志 → `diag-feasibility` 记 `SKIP:NOT_APPLICABLE`（无 `console.log` 诊断迭代）。
> 选择器无 `WARN:CHECK_UNKNOWN_TAG`（`bug` / `code:js` 均在 `prompts/checks/index.tsv` 注册）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|grep` / `sed` / `ls` / `bash scripts/api-endpoint-check.sh --extract` / `bash scripts/select-checks.sh --list`；**未**跑 `node --test`、`npm run build`、`npx eslint`、`go build/test`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 在 heavy 结点生成。

## Rev 2 增补摘要（相对 Rev 1）

Rev 1 已由 `/work` 实施（fix commit `b81120930`，分支 `origin/issue-3319` = `1fb2361e1`），Round 1 审计 **REJECT**：Bug 1（既有 `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` 接线守卫被判红）+ Bug 2（R2 回归集未纳入读取同一页面的既有守卫）。Rev 2 只补**计划层缺口**，不改变 Issue 的不变量：

| # | Rev 2 变更 | 对应审计项 | 章节 |
|---|-----------|-----------|------|
| 1 | 登记并**同批翻转** #2841 守卫的 `conflictKept` 判据（旧：`handleSubmit` 内字面量 `setFormConflict(conflictText(`；新：创建失败统一委托 `reportSubmitFailure(`，且 `failed` / 编辑早退分支仍写 `conflictText` 派生文案），并补一条「委托了但没有表单内冲突提示必须判红」的负例 | Bug 1 | §2.8 / §2.6 |
| 2 | R2 回归集显式纳入 `merchantCreateSuccess-2841.test.mjs` + `catchGuardWiring-2700.test.mjs`（**不**用全量 `tests/*.test.mjs` 批次，避免 `E_LOCAL_FULL_SUITE` 边界），并在合同新增 4 个回归 token | Bug 2 | §2.9 / R2 |
| 3 | `scripts/verify-3319.sh` 的 `expect()` 诊断行末参由 `$actual` 改为 `$expected` | Bug 3 | §2.7 |
| 4 | `reportSubmitFailure` 命中同名后的刷新分支补 `setPage(1)`，消除「列表第 1 页数据 + `page` 仍是旧页」的 UI 不一致 | Bug 4 | §2.4.5 / D14 |
| 5 | `CREATED_NOTICE` 改为中性文案（不再断言「上次提交已生效」，因首次提交即 `40002` 时命中的是历史商户） | 审计「观察」 | §2.1 / D13 |
| 6 | `WIRING_FOUND_PAGE_SYNC` 新判据 + 对应负例，钉住第 4 项 | Bug 4 | §2.6 |

> Rev 2 是 Architect 对 `plan_gap` 的正式补计划（来源：Issue 评论 `## Investigation Packet`）。Rev 2 生效后，Rev 1 的 `## Verification Matrix` / `### Evidence Contract` / `### Files` 冻结范围以 Rev 2 为准；`/fixreview` 按 Rev 2 实施并重新生成证据。

## 0. 事实口径（只读核对，`origin/develop` @ `874252558`；Rev 2 追加 F13–F19 于 `origin/issue-3319` @ `1fb2361e1`）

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
| F13 | #2841 接线守卫锁定了本页 `handleSubmit` 的**字面量**落点 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs:41-43`（`conflictKept`）、`:54`（断言文案） | 旧判据要求 `handleSubmit` 内出现 `setFormConflict(conflictText(`；本单把该调用下沉进 `reportSubmitFailure` → 修后必红（Round 1 Bug 1 的可复现根因） |
| F14 | 修后分支 `reportSubmitFailure` 的失败落点 | `frontend-pc/src/pages/MerchantManagement.jsx:132-165`（编辑早退 `setFormConflict(failureText)`、`failed` 分支 `setFormConflict(notice.text)`） | 翻转后的判据必须锚在这两处，才能保证「409/40002 仍落表单内持久提示」 |
| F15 | `scripts/verify-2841.sh r2` 的 token 名与期望值（`WIRING_CONFLICT_KEPT=1` / `NODE_TEST_EXIT=0`） | `scripts/verify-2841.sh`（r2 分支的 `token_is` 列表） | 仅**判据**随测试翻转；token 名/期望值不变 → 该脚本**零改动**（见 §2.8） |
| F16 | 同页另一既有守卫 `catchGuardWiring-2700.test.mjs` 在修后分支仍绿 | `frontend-pc/tests/catchGuardWiring-2700.test.mjs`（`handleSubmit` catch 片段断言） | 回归集必须纳入，防止后续再引入同类盲区（Round 1 Bug 2） |
| F17 | `verify-3319.sh` 的 `expect()` 失败诊断行末参错用 `$actual` | `scripts/verify-3319.sh`（`expect()` 内 `printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n'`） | 只影响失败诊断可读性，不影响判定（Round 1 Bug 3） |
| F18 | 命中分支只刷新列表、未同步分页 state | `frontend-pc/src/pages/MerchantManagement.jsx:137-139`（`if (found) { await fetchMerchants({ page: 1 }); }`） | `merchants` 变第 1 页数据而 `page` 仍是旧页 → Table `current` 与内容不一致（Round 1 Bug 4） |
| F19 | 既有 `scripts/verify-24xx.sh` 系列**不是**活回归守卫 | 例：`scripts/verify-2489.sh` r6 的 `NO_FALSE_SUCCESS` 要求 `handleSubmit` 内出现 `resp.code !== 20000`，而该字面量自 #2841 起已被 `isBusinessSuccess(resp)` 取代 | 它们在 `origin/develop` 上早已为红（历史验收 runner），只作参考；本单的活回归集是 `frontend-pc/tests/*.test.mjs` 中被本页读取的守卫（§2.9） |

## 1. 不变量与判定口径

> **不变量（Issue 原文）**：创建请求失败时，UI 必须给出「结果未知 / 已创建」的可判定反馈与恢复路径；**不得**在结果未知时只断言「操作失败」。

判定顺序（唯一实现 = `frontend-pc/src/utils/createOutcome.js`，页面只消费）：

| 优先级 | 条件 | 用户可见结果 | 恢复路径 |
|---|---|---|---|
| 1 | 核对命中同名商户 | 持久提示「系统内已存在同名商户，请勿重复提交；点「查看该商户」确认」（`CREATED_NOTICE`，Rev 2 改中性文案，见 D13） | 按钮「查看该商户」→ 刷新第 1 页并进入该商户详情 |
| 2 | 核对本身失败 **且** 原失败为「结果未知」（传输层 / 5xx） | 持久提示「提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交」 | 按钮「刷新列表核对」→ 刷新第 1 页并回到列表视图 |
| 3 | 其余（核对成功但未命中 / 明确 4xx / 编辑路径） | 既有文案口径不变：`conflictText`（可纠正冲突）或 `userFacingErrorMessage`（catch）或 `resp.message`（其它） | 既有（表单内提示 / toast） |

## 2. 实现设计（实现前锁定）

### 2.1 新增纯函数模块 `frontend-pc/src/utils/createOutcome.js`

```js
import { userFacingErrorMessage } from '../services/apiError.js'

export const CREATED_NOTICE = '系统内已存在同名商户，请勿重复提交；点「查看该商户」确认'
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

> **Rev 2 文案变更（D13）**：`CREATED_NOTICE` 去掉「（上次提交已生效）」——首次提交即 `40002`（商户本就存在）时命中的是历史商户，该从句语义不准；匹配口径（D2）与提示优先级（D3）不变。文案变更必须同步 R1 用例（`UNIT_CREATED_NOTICE` 断言「`notice.text` 逐字等于 `CREATED_NOTICE` 常量」，不硬编码中文字面量）与 `docs/spec/ui/ui.md`。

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
   - 创建模式：`await reconcileCreatedMerchant(values?.name)`；`found` 为真时 `await fetchMerchants({ page: 1 }); setPage(1);`（**Rev 2 / D14**：刷新列表并使分页 state 与列表内容一致，消除 F18 的 `Table current` 与实际数据不一致）。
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
| `frontend-pc/tests/createOutcome-3319.test.mjs` | `findCreatedMerchant`：完全匹配 / trim / 大小写 / 未命中 / 空列表 / `null`、非数组、非对象元素、缺失 name、非字符串 `submittedName`（不抛错）；`isAmbiguousCreateFailure`：TypeError / 普通 Error / ApiError 500 / ApiError 503 / ApiError 400 / ApiError 403 / `null` / 无 status；`createFailureNotice`：found → created + merchantId（`text` 逐字等于 `CREATED_NOTICE` 常量，不硬编码中文）、`reconcileFailed && ambiguous` → unknown（覆盖文案）、`reconcileFailed` 但非 ambiguous → failed（既有文案）、`failureText` 为空回退 `userFacingErrorMessage`（ApiError 透传 / TypeError 回落 fallback）、无参 → failed「操作失败」。**顶层用例数保持 9**（D13 只改常量值，不改用例数） |
| `frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | 读真实页面源码的结构断言（9 条，含新增 `WIRING_FOUND_PAGE_SYNC`）+ 三个注入负例（见 §2.6）；`node --test` 顶层用例数 **4** |
| `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`（**Rev 2 同批翻转**） | `conflictKept` 判据按 §2.8 翻转；新增一条「委托了但失败分支没有 `setFormConflict` 必须判红」负例（`WIRING_DELEGATE_NO_FORM_CONFLICT_RED=1`）；既有 `WIRING_SUCCESS_GUARD` / `WIRING_INFO_NOTICE` / `WIRING_CONFLICT_KEPT` / `WIRING_SINGLE_SOURCE` / `WIRING_NAIVE_OLD_FORM_RED` 五个 token 名与期望值**不变**；顶层用例数 3 → **4** |

### 2.6 接线守卫判据（`createOutcomeWiring-3319.test.mjs`）

对真实 `MerchantManagement.jsx` 求值，且对**合成的旧形态 / 半成品片段**求值证明可证伪：

| 断言 | 判据 |
|---|---|
| `WIRING_RECONCILE_CALL` | 页面含 `await reconcileCreatedMerchant(` 且 `reportSubmitFailure` 内调用 `createFailureNotice(` |
| `WIRING_REFRESH_ON_FOUND` | `reportSubmitFailure` 内 `found` 为真时调用 `fetchMerchants({ page: 1 })` |
| `WIRING_FOUND_PAGE_SYNC`（**Rev 2 新增**） | `if (found)` 之后 200 字符内同时出现 `fetchMerchants({ page: 1 })` 与 `setPage(1)`（F18 / Bug 4） |
| `WIRING_NOTICE_TESTID` | 存在 `data-testid="merchant-create-outcome"` 且 `message={createOutcome.text}` |
| `WIRING_RECOVERY_ACTION` | 同时存在「查看该商户」与「刷新列表核对」两个 action 文本 |
| `WIRING_CONFLICT_RECONCILE` | `handleSubmit` 的 `catch` 分支调用 `reportSubmitFailure(`，且 `asConflict` 由 `isBusinessCorrectableConflict(error)` 决定（40002 走同一条核对路径） |
| `WIRING_EDIT_PATH_UNCHANGED` | `reportSubmitFailure` 内存在 `isEditMode` 早退（`const isEditMode = formMode === 'edit' && Boolean(editingMerchant)` + `if (isEditMode)`），且早退分支内仍是 `setFormConflict` / `message.error` |
| `WIRING_SUCCESS_PREDICATE` | 页面仍以 `isBusinessSuccess(resp)` 判成功，且 `code !== 20000` 恰好仍为 2 处（F9 回归） |
| `WIRING_OLD_FORM_RED` | 负例 A：合成旧形态（catch 只 `message.error(userFacingErrorMessage(error, '操作失败'))`、无核对、无 `data-testid`）必须使 ≥6 条判据判红（含 `reconcileCall` / `noticeTestId` / `recoveryAction` / `foundPageSync`） |
| 负例 B（无 token） | 有 util 但无 `data-testid` / 无恢复按钮的片段 → `noticeTestId` / `recoveryAction` / `editPathUnchanged` 判红 |
| 负例 C（**Rev 2 新增**） | 命中后只 `fetchMerchants({ page: 1 })` 而**不** `setPage(1)` 的片段 → `foundPageSync === false`（钉住 D14，防 Bug 4 回归） |

### 2.7 证据 runner `scripts/verify-3319.sh`

- `source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3319`，末行 `verify_lib_finish 3319 --plan docs/evidence/3319/plan.md`；token 只来自合同（禁止 runner 手写 token 文本以外的新 token）。
- 模式 `r1|r2|r3` 各自写 `docs/evidence/3319/<artifact>`（调用方不需要重定向）；重命令（`node --test` / `npm run build` / `npx eslint`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host --`。
- Node 22 解析顺序沿用 `scripts/verify-3266.sh:78-90`；`node` 缺失 → exit 2（基础设施错误，不得当 PASS）。
- 断言来源：`node --test` 输出中的 token 行 + 退出码；缺失一律 emit `-`（fail-closed）。
- **r2 在 Rev 2 扩展为三次执行**（同一 artifact）：
  1. `node --test tests/createOutcomeWiring-3319.test.mjs` → 9 个 `WIRING_*` token（含 `WIRING_FOUND_PAGE_SYNC`）；
  2. `node --test tests/merchantCreateSuccess-2841.test.mjs` → emit `REGRESSION_2841_EXIT=<rc>`、`REGRESSION_2841_CONFLICT_KEPT=<从日志取 WIRING_CONFLICT_KEPT>`、`REGRESSION_FLIP_NEGATIVE_RED=<WIRING_NAIVE_OLD_FORM_RED 与 WIRING_DELEGATE_NO_FORM_CONFLICT_RED 同时为 1 才 1>`；
  3. `node --test tests/catchGuardWiring-2700.test.mjs` → emit `REGRESSION_2700_EXIT=<rc>`。
- **Bug 3 修正（F17）**：`expect()` 的失败诊断行改为 `printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"`（末参 `$expected`）。
- 每次 `node --test` 都经 `heavy` 包装（单条重命令持锁，不包住整批）。

### 2.8 被翻转的既有断言（Rev 2 新增，强制；`AGENTS.md` §「语义变更：必须翻转旧断言」）

| # | 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---------|--------|--------|------|
| A1 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs:41-43`（`conflictKept`）、`:54`（断言文案） | `handleSubmit` 的 `!isBusinessSuccess(resp)` 之后必须出现**字面量** `setFormConflict(conflictText(` | `handleSubmit` 的 `!isBusinessSuccess(resp)` 之后必须 `await reportSubmitFailure(`；且 `reportSubmitFailure` 片段同时包含编辑早退 `setFormConflict(failureText)` 与 `failed` 分支 `setFormConflict(notice.text)`（`conflictText` 派生文案仍落表单内持久提示） | #3319 把失败处理收敛为唯一入口（§2.4.5）；字面量随之下沉，旧判据在修后树上**必然**红（Round 1 Bug 1）。行为等价：`40002` / `409` 仍走 `FormConflictAlert` 持久提示 |
| A2 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`（负例集） | 只有 1 条旧形态负例（`WIRING_NAIVE_OLD_FORM_RED`） | 追加负例：合成「委托了 `reportSubmitFailure` 但失败分支只 `message.error`、无 `setFormConflict`」片段 → `conflictKept === false`，emit `WIRING_DELEGATE_NO_FORM_CONFLICT_RED=1` | 翻转会削弱「提示落点」的字面量锚点，必须补负例保住可证伪性（否则判据可能恒真） |
| A3 | `scripts/verify-2841.sh` r2（token 判据） | `WIRING_CONFLICT_KEPT=1`、`NODE_TEST_EXIT=0` 等 5 个 token | **不变**（判据随 A1 翻转，token 名与期望值不变）→ 该脚本**零改动** | 避免改动他单的验收执行器（§7.2a 验收规则独立性）；行为等价由 A1 的新判据承担 |

> **Architect 批准记录**：A1/A2 是 Round 1 审计明确给出的 `plan_delta`，由本 Rev 2 以 Architect 身份批准（不是 `/fixreview` 自行放宽断言）。A3 显式声明「不改他单 runner」，防止「改验收规则迁就实现」。除 A1/A2 外，本单**不得**修改任何既有测试文件；`catchGuardWiring-2700.test.mjs` 只执行、不改内容。

### 2.9 回归集（Rev 2 新增；`MerchantManagement.jsx` 的既有守卫）

`grep -rln "MerchantManagement" frontend-pc/tests` 命中 3 个文件，其中被本页读取的**活守卫**是两个（第三个是本单新增用例）：

| 文件 | 关系 | Rev 2 处置 |
|------|------|-----------|
| `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` | 读 `handleSubmit`（成功判定 / deferred_roles / 冲突落点） | **翻转**（§2.8 A1/A2）+ 纳入 R2 回归子项 |
| `frontend-pc/tests/catchGuardWiring-2700.test.mjs` | 读 `handleSubmit` 的 catch 片段（`userFacingErrorMessage` 唯一出口） | **不改内容** + 纳入 R2 回归子项（修后仍绿，见 F16） |
| `frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | 本单新增 | R2 主语 |

**形态选择（D12）**：回归集用「显式两个既有守卫文件」，**不**用 `node --test frontend-pc/tests/*.test.mjs` 全量批次——全量在 `origin/develop` 上已有 3 条存量红（`technicianProfilesAccess-3123`、`transitSiteSubmitWiring` catch 断言、本单 R2 修前锚点），会把存量红混进本单差集；同时全量批次触碰 `E_LOCAL_FULL_SUITE` 边界（P20 只扫 `go test` 与 `FULL_SUITE_EXIT` 类 token，但口径上仍属全量套件）。历史 runner（`scripts/verify-2489.sh` / `verify-2518.sh` / `verify-2546.sh` / `verify-2612.sh` / `scan-form-toasts-2489.sh`）为历史验收产物，在 `origin/develop` 上已因 #2841 取代 `resp.code !== 20000` 而失效（F19），**不纳入**本单回归集。

## Core Update

[Core Update Required] —— `docs/spec/ui/ui.md` 在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | `/work` 已在「提交后续（#2841）」下追加 `- **失败后结果核对（#3319）**`（`origin/issue-3319` 的 `:3448-3455`），但 ① 提示文案仍是「系统内已存在同名商户（上次提交已生效）」；② 未写「命中后刷新列表同时同步第 1 页」；③ 未记录「既有 #2841 守卫的冲突落点判据已随本单翻转（行为不变）」 | ① 文案改为 `CREATED_NOTICE` 新中性口径「系统内已存在同名商户，请勿重复提交；点「查看该商户」确认」；② 在「命中同名」条目补「刷新第 1 页并同步分页 state（`setPage(1)`），使列表内容与 `Table current` 一致」；③ 在条目末补一句「`409`/`40002` 仍落表单内 `FormConflictAlert`（判据锚点由 `handleSubmit` 字面量改为 `reportSubmitFailure` 的 `failed`/编辑早退分支，行为不变）」 | 用户可见行为（提示文案 + 分页一致性）与既有守卫语义变更必须写进权威 UI 口径，否则「失败后该显示什么 / 冲突提示落在哪里」无单一来源 |

> 与核心文档**无冲突**：不新增页面/路由/端点，不改 `apiError.js` / `errorMessages.js` / `formConflict.js` 既有口径（只消费）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 结果核对纯函数：同名匹配（trim/大小写/完全匹配）、损坏输入不抛错、「结果未知」仅对传输层/5xx 判定、提示优先级（created > unknown > 既有文案）、`CREATED_NOTICE` 新中性文案 | `frontend-pc/src/utils/createOutcome.js`、`frontend-pc/tests/createOutcome-3319.test.mjs` | `bash scripts/verify-3319.sh r1` | 修后干净树 + Node 22；无需浏览器/DB | PC 纯函数（`node --test`） | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1`、`UNIT_CASE_INSENSITIVE=1`、`UNIT_TRIM_MATCH=1`、`UNIT_NOT_FOUND=1`、`UNIT_FALLBACK_TEXT=1`、`UNIT_AMBIGUOUS_5XX=1` | `docs/evidence/3319/R1-create-outcome.txt` |
| R2 页面接线（源码结构断言，evidence_type: static，D6 Architect 豁免）+ **既有守卫回归**：创建失败先核对 → 命中刷新列表（并 `setPage(1)`）给「查看该商户」；核对失败+结果未知 → 「刷新列表核对」；40002 走同一核对；编辑路径不变；成功判定不回退；同页既有两个守卫（#2841 / #2700）在修后树全绿，且翻转后的冲突落点判据含可证伪负例 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/createOutcomeWiring-3319.test.mjs`、`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` | `bash scripts/verify-3319.sh r2` | 修后干净树 + 三个注入负例（旧形态、无核对半成品、命中不 `setPage(1)`）+ 两个既有守卫文件 | PC（static：`node --test` 源码结构断言，无渲染运行时，见 D6） | `WIRING_RECONCILE_CALL=1`、`WIRING_REFRESH_ON_FOUND=1`、`WIRING_FOUND_PAGE_SYNC=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_CONFLICT_RECONCILE=1`、`WIRING_EDIT_PATH_UNCHANGED=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_2841_CONFLICT_KEPT=1`、`REGRESSION_FLIP_NEGATIVE_RED=1` | `docs/evidence/3319/R2-wiring.txt` |
| R3 PC 构建与 ESLint：`vite build` 通过；两个改动源文件零 `no-undef` | `frontend-pc/src/utils/createOutcome.js`、`frontend-pc/src/pages/MerchantManagement.jsx` | `bash scripts/verify-3319.sh r3` | 修后干净树 + Node 22 | PC（构建 + 静态检查） | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | `docs/evidence/3319/R3-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 合成列表 `[{id:'m-1',name:'北京店'},{id:'m-2',name:'ABC Store'}]` + 提交名 `'  北京店  '` / `'abc store'` / `'上海店'`；损坏输入 `null` / `'not-an-array'` / `[null,{}]`；错误对象 `{name:'TypeError'}` / `{name:'ApiError',status:500}` / `{name:'ApiError',status:400}` / `null` | `node --test frontend-pc/tests/createOutcome-3319.test.mjs` | `docs/evidence/3319/R1-create-outcome.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 真实 `MerchantManagement.jsx` 源码 + 真实 `merchantCreateSuccess-2841.test.mjs` / `catchGuardWiring-2700.test.mjs`；负例 A = 合成旧形态（catch 只有 `message.error(userFacingErrorMessage(error, '操作失败'))`）；负例 B = 有 util 但无 `data-testid` / 无恢复按钮的片段；负例 C = 命中分支刷新但无 `setPage(1)`；负例 D（A2）= 委托 `reportSubmitFailure` 但失败分支只 `message.error` | `node --test frontend-pc/tests/createOutcomeWiring-3319.test.mjs` + `node --test frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` + `node --test frontend-pc/tests/catchGuardWiring-2700.test.mjs` | `docs/evidence/3319/R2-wiring.txt` |
| R3 | 修后 fix commit 工作树；`frontend-pc` 依赖已安装（`node_modules` 就绪） | `cd frontend-pc && npm run build` + `npx eslint src/utils/createOutcome.js src/pages/MerchantManagement.jsx` | `docs/evidence/3319/R3-build-lint.txt` |

### Assertions

- headers：三条产物首行严格匹配 `^# build=1\.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=false$`。
- row count：R1 `node --test` 顶层用例恰 **9** 个 `ok` 且 `fail 0`；R2 三段共 **9 条 `WIRING_*` 判据全绿 + 3 条负例判红 + 2 个既有守卫退出码 0**（`createOutcomeWiring-3319` 4 tests、`merchantCreateSuccess-2841` 4 tests、`catchGuardWiring-2700` 3 tests；各自 `fail 0`）；R3 `vite build` exit 0。
- ID set：R1 `{UNIT_CASES, UNIT_NULL_SAFE, UNIT_CREATED_NOTICE, UNIT_UNKNOWN_NOTICE, UNIT_CASE_INSENSITIVE, UNIT_TRIM_MATCH, UNIT_NOT_FOUND, UNIT_FALLBACK_TEXT, UNIT_AMBIGUOUS_5XX}`；R2 `{WIRING_RECONCILE_CALL, WIRING_REFRESH_ON_FOUND, WIRING_FOUND_PAGE_SYNC, WIRING_NOTICE_TESTID, WIRING_RECOVERY_ACTION, WIRING_CONFLICT_RECONCILE, WIRING_EDIT_PATH_UNCHANGED, WIRING_SUCCESS_PREDICATE, WIRING_OLD_FORM_RED, REGRESSION_2841_EXIT, REGRESSION_2700_EXIT, REGRESSION_2841_CONFLICT_KEPT, REGRESSION_FLIP_NEGATIVE_RED}`；R3 `{BUILD_EXIT, ESLINT_NO_UNDEF, ESLINT_FILES}`。合同外 token（`WIRING_NAIVE_OLD_FORM_RED` / `WIRING_DELEGATE_NO_FORM_CONFLICT_RED` 等原始 node 输出）允许出现在产物中，但判定只认合同 token。
- language：提示文案逐字为 `CREATED_NOTICE` / `UNKNOWN_NOTICE`（R1 断言「`notice.text` 等于常量」，不硬编码中文）；产物说明行语言不限。
- derived values：`UNIT_CASES=9` = R1 顶层 `test(` 数；`ESLINT_FILES=2` = R3 目标文件数；`WIRING_OLD_FORM_RED=1` = 负例 A 在 9 条判据中至少 6 条判红（含 `WIRING_RECONCILE_CALL` / `WIRING_NOTICE_TESTID` / `WIRING_RECOVERY_ACTION` / `WIRING_FOUND_PAGE_SYNC`）；`REGRESSION_FLIP_NEGATIVE_RED=1` = `merchantCreateSuccess-2841` 日志中 `WIRING_NAIVE_OLD_FORM_RED=1` 且 `WIRING_DELEGATE_NO_FORM_CONFLICT_RED=1` 同时成立。
- provenance：三条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R2 产物不得出现「操作失败」作为**唯一**反馈的旧形态通过记录（`WIRING_OLD_FORM_RED` 必须为 1）；不得出现「命中刷新但未 `setPage(1)`」被判绿（负例 C）；不得出现既有守卫非 0 退出（`REGRESSION_2841_EXIT` / `REGRESSION_2700_EXIT` 必须为 0）；R3 产物不得出现 `no-undef` 命中行。

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（列表契约） | `backend/handlers/merchant.go:31-62`（`Order("created_at DESC")`、`page`/`pageSize`）+ `docs/spec/api/api.md` §1.5.2；本单只消费 `GET /api/merchants` |
| Source of truth（创建契约） | `backend/handlers/merchant.go:180-232`（`40002 商户名已存在`）、成功码 `20100`（api.md §1.3）；本单零后端改动 |
| Source of truth（失败形态） | `frontend-pc/src/services/apiError.js:29-99`（404/409 返回对象、其余抛 `ApiError`、`userFacingErrorMessage` 唯一出口） |
| Source of truth（既有文案/冲突口径） | `frontend-pc/src/utils/formConflict.js:24`（白名单唯一 owner）、`frontend-pc/src/services/errorMessages.js`（文案解析唯一 owner）；本单只消费 |
| Source of truth（既有守卫） | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`（F13/A1）、`frontend-pc/tests/catchGuardWiring-2700.test.mjs`（F16）、`scripts/verify-2841.sh` r2 token 列表（F15） |
| 端点表核对 | 计划内两个端点 `GET /api/merchants` / `POST /api/merchants` 均来自 `bash scripts/api-endpoint-check.sh --extract`（`OK`），无新增/改名 |
| 差异核对 | F1/F4/F6 与 Issue「代码事实」一致（行号一致，`MerchantManagement.jsx` 在 `origin/develop` 与本地 `HEAD` 逐字相同）；Issue 未提「`fetchMerchants` 返回值」，本单需扩展其签名（D5）；Rev 2 的 F13–F19 来自 `origin/issue-3319`（`1fb2361e1`）只读核对与 Round 1 审计 |
| 损坏输入拒绝规则 | `findCreatedMerchant`：`list` 非数组 / `submittedName` 非字符串 → `null`；`createFailureNotice` 无参 → `failed`「操作失败」；`reconcileCreatedMerchant` 任何异常 → `{found:null, reconcileFailed:true}`（不抛） |
| 工具 dry-run / 盲区 | (1) `node --test` 只覆盖纯函数与源码结构，**不**证明运行时渲染 → UI 行按 D6 标 `static`，真实浏览器复验归部署侧；(2) 结构断言依赖锚点字符串（`reportSubmitFailure` / `reportSubmitFailure` 调用点 / `data-testid`），页面重构改锚点必须同步守卫（含翻转后的 #2841 守卫）；(3) 核对依赖 `created_at DESC` 排序把新行放在第 1 页顶部——若后台改排序，核对能力需重估（已写 D7）；(4) `npm run build` 时长随依赖变化，命令单条 ≤5 分钟，超时须拆行；(5) 回归集是**显式两个文件**而不是全量 `tests/*.test.mjs`（D12），全量差集含 3 条存量红，不能作为本单判据 |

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
| D11 | **同批翻转** #2841 守卫的 `conflictKept` 判据（§2.8 A1），并新增「委托但无表单内冲突提示必须判红」负例（A2）；`scripts/verify-2841.sh` 零改动（A3） | Architect（批准） | 已锁定（Round 1 审计 Bug 1 的 `plan_delta`）；除 A1/A2 外不得改任何既有测试；若改成「保留字面量 + 双写提示」→ 回 Architect |
| D12 | R2 回归集 = 显式 `merchantCreateSuccess-2841.test.mjs` + `catchGuardWiring-2700.test.mjs` 两个既有守卫文件，**不**跑 `frontend-pc/tests/*.test.mjs` 全量批次 | Architect | 已锁定（F19 + 存量 3 红 + `E_LOCAL_FULL_SUITE` 边界）；改成全量批次 → 回 Architect 并说明基线差集 |
| D13 | `CREATED_NOTICE` 改为中性文案（去掉「（上次提交已生效）」），匹配口径与优先级不变 | Architect | 已锁定（Round 1 审计「观察」）；文案必须由常量单一来源提供，页面不得内联中文字面量 |
| D14 | 命中同名后的刷新分支补 `setPage(1)`（与 `openCreatedMerchant` / `openMerchantListForCheck` 同口径），消除分页 state 与列表内容不一致 | Architect | 已锁定（F18 / Bug 4）；由 `WIRING_FOUND_PAGE_SYNC=1` + 负例 C 钉住 |
| D15 | `verify-3319.sh` 的 `expect()` 诊断行末参改为 `$expected`（F17） | Architect | 已锁定（Bug 3，纯诊断可读性） |

## Out of Scope

- 后端原子性 / 事务 / 幂等键（`POST /api/merchants` 5xx 残留商户行）：姊妹单 #3318。
- 真实浏览器「在线失败 + 已落库」复验（断网/断连 + 真库）：部署侧，归 #2705 复验行。
- 其它页面（商户资料页 `merchant/MerchantProfile.jsx`、成员管理等）的 catch 语义：#2700 已收敛，本单不动。
- 同页 `handleDelete` / `saveSettlement` 的成功判定（`code !== 20000` 两处）：#2841 D5 明确保留。
- 列表端点新增 `name` 过滤参数（本单用 `page=1&pageSize=20` 客户端匹配）：需改后端契约 → 另立 Issue。
- 商户创建成功后的其它 UX（初始密码弹窗、跳过邮箱验证等）：与本单失败分支无关。
- 修改 `scripts/verify-2841.sh`（A3 明确零改动）与 `scripts/verify-24xx.sh` 系列历史 runner（F19 已失效，非活回归）。
- 修改 `frontend-pc/tests/catchGuardWiring-2700.test.mjs` 内容（只执行）。
- 运行 `frontend-pc/tests/*.test.mjs` 全量批次或与 `origin/develop` 的全量基线 diff（D12）。

## Dependencies

- 前置：无
- 下游：无

平行姊妹单（后端原子性，不阻塞本单）见 `## Out of Scope` 第一条。

### Workload

- Size: S
- Basis: 2 个前端源文件（1 纯函数、1 页接线）+ 3 个 `node --test` 用例文件（1 新增纯函数用例、1 接线守卫、1 既有守卫翻转）+ 1 个证据 runner + 1 份核心文档段落 + 3 条证据行；零 migration、零后端、零新端点、零新依赖
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3319.sh r1` | `docs/evidence/3319/R1-create-outcome.txt` | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1`、`UNIT_CASE_INSENSITIVE=1`、`UNIT_TRIM_MATCH=1`、`UNIT_NOT_FOUND=1`、`UNIT_FALLBACK_TEXT=1`、`UNIT_AMBIGUOUS_5XX=1` | `UNIT_CASES=9`、`UNIT_NULL_SAFE=1`、`UNIT_CREATED_NOTICE=1`、`UNIT_UNKNOWN_NOTICE=1` | 把 `findCreatedMerchant` 改成子串匹配或去掉 `trim` → `UNIT_TRIM_MATCH` 变 0；把 `createFailureNotice` 的已知判定改成「found 也返回失败文案」→ `UNIT_CREATED_NOTICE` 变 0；把 `isAmbiguousCreateFailure` 对所有 4xx 返回 true → `UNIT_AMBIGUOUS_5XX` 仍 1 但 4xx 用例变红 | dev |
| R2 | `bash scripts/verify-3319.sh r2` | `docs/evidence/3319/R2-wiring.txt` | `WIRING_RECONCILE_CALL=1`、`WIRING_REFRESH_ON_FOUND=1`、`WIRING_FOUND_PAGE_SYNC=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_CONFLICT_RECONCILE=1`、`WIRING_EDIT_PATH_UNCHANGED=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_2841_CONFLICT_KEPT=1`、`REGRESSION_FLIP_NEGATIVE_RED=1` | `WIRING_RECONCILE_CALL=1`、`WIRING_FOUND_PAGE_SYNC=1`、`WIRING_NOTICE_TESTID=1`、`WIRING_RECOVERY_ACTION=1`、`WIRING_OLD_FORM_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_FLIP_NEGATIVE_RED=1` | 删掉 `data-testid` 或恢复按钮 → 对应 token 变 0；让 40002 分支在核对前 `return` → `WIRING_CONFLICT_RECONCILE` 变 0；命中后去掉 `setPage(1)` → `WIRING_FOUND_PAGE_SYNC` 变 0；用旧形态片段求值 → `WIRING_OLD_FORM_RED` 必须为 1；回退 #2841 守卫翻转（保留旧字面量判据）→ `REGRESSION_2841_EXIT` 非 0；把翻转判据改成恒真 → `REGRESSION_FLIP_NEGATIVE_RED` 变 0 | dev |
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
| test blind spot | `frontend-pc` 无渲染测试运行器（F8），#2841 只钉住成功码谓词；#2705 的 Playwright 复核全程 `setOffline(true)` 且**无写入**，从未覆盖「在线失败 + 已落库 + 重试」这条路径。**Rev 2 追加**：本单改动触及两个既有守卫时，未把「被翻转的既有断言」与「同页既有守卫回归集」写进计划 → Round 1 审计才暴露（Bug 1/Bug 2） |
| same-class paths | 同页 `handleDelete` / `saveSettlement` 的失败分支同样不核对结果（本单 Out of Scope，仅回归钉住其成功判定不变）；后端 `POST /api/merchants` 非原子残留（#3318，另单）；同页既有守卫 `merchantCreateSuccess-2841` / `catchGuardWiring-2700`（Rev 2 纳入回归集） |
| fix layer | PC 前端展示/交互层：新增纯函数判定（`createOutcome.js`）+ 页面失败接线（核对 → 持久提示 → 恢复入口）+ 既有守卫同批翻转；`POST/GET /api/merchants` 契约零改动 |
| red-green | 红：`origin/develop` 的 `handleSubmit` 失败分支无 `reconcileCreatedMerchant(` / 无 `data-testid="merchant-create-outcome"` / 无「查看该商户」；负例 A/B/C/D 必须判红。绿：R1 覆盖匹配与优先级 9 组用例；R2 九条接线判据 + 三个负例 + 两个既有守卫退出码 0 + 翻转判据负例；R3 构建与 ESLint 通过 |
| flipped assertions | A1 `merchantCreateSuccess-2841.test.mjs:41-43` 的 `conflictKept` 由「字面量 `setFormConflict(conflictText(`」翻为「委托 `reportSubmitFailure` + `failed`/编辑早退仍写 `conflictText` 派生文案」；A2 同文件新增「委托但无表单内冲突提示必须判红」负例；A3 `verify-2841.sh` token 不变（详见 §2.8） |
| prevention | 判定收敛为单一纯函数（页面只消费，禁止自写优先级）；接线守卫含三个注入负例（可证伪）；提示文案与恢复按钮逐字钉住；**改动触及既有守卫时，计划必须登记「被翻转的既有断言」并把同页既有守卫纳入回归集**（`AGENTS.md` §语义变更）；部署侧真机复验登记在 #2705 复验行（D6/D10），不再以「构建通过」宣告完成 |

### Files（变更文件清单）

- `frontend-pc/src/utils/createOutcome.js`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/createOutcome-3319.test.mjs`
- `frontend-pc/tests/createOutcomeWiring-3319.test.mjs`
- `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`
- `scripts/verify-3319.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/3319/R1-create-outcome.txt`
- `docs/evidence/3319/R2-wiring.txt`
- `docs/evidence/3319/R3-build-lint.txt`
- `docs/evidence/3319/evidence.json`
- `docs/evidence/3319/pre-ready-3319.json`
- `docs/evidence/3319/plan.md`

## 实施顺序（供 /fixreview）

1. 先落 `docs/evidence/3319/plan.md`（与 Accepted Plan Rev 2 评论逐字一致；`plan-source.sh --fresh` 会比对）。
2. `frontend-pc/src/utils/createOutcome.js`：`CREATED_NOTICE` 改为中性文案（D13）；`frontend-pc/tests/createOutcome-3319.test.mjs` 保持 9 例、断言仍与常量比较（先红后绿）。
3. `frontend-pc/src/pages/MerchantManagement.jsx`：命中分支补 `setPage(1)`（D14）；确认 §2.4 其余口径与现有实现一致。
4. `frontend-pc/tests/createOutcomeWiring-3319.test.mjs`：新增 `WIRING_FOUND_PAGE_SYNC` 判据 + 负例 C（§2.6）。
5. `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`：按 §2.8 A1 翻转 `conflictKept`、按 A2 补负例；token 名不变。
6. `scripts/verify-3319.sh`：r2 扩展为三段执行（§2.7）+ `expect()` 末参修正（D15）。
7. `docs/spec/ui/ui.md`：按 `## Core Update` 更新文案 / 分页同步 / 冲突落点判据说明。
8. 生成 `docs/evidence/3319/*`（post-fix、干净树）+ `evidence.json`（含 `checks_applied`），再跑 `pre-ready-check.sh 3319 …` 产出 `docs/evidence/3319/pre-ready-3319.json`。

*Model: DeepSeek V4.1 Flash 1017*

