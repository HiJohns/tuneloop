## Accepted Plan (Rev 1)

Issue: #3330 — [Follow-up] 同页删除（handleDelete）与分账保存（saveSettlement）失败分支同样只断言失败、不核对服务端结果
Checks-Index: v1

Tags: bug, code:js, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,followup" --files "frontend-pc/src/utils/operationOutcome.js,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/tests/operationOutcome-3330.test.mjs,frontend-pc/tests/operationOutcomeWiring-3330.test.mjs,scripts/verify-3330.sh,docs/spec/ui/ui.md,docs/evidence/3330/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> 选择器触发 `WARN:CHECK_UNKNOWN_TAG followup`（`followup` 未在 `prompts/checks/index.tsv` 注册）与 `WARN:CHECK_CAP dropped=…`（cap=5）。未识别标签与丢弃模块都记入 §Decision Lock（D16），不静默忽略：
> - `WARN:CHECK_UNKNOWN_TAG followup`：非硬要求，按「同页失败分支结果核对」实现；
> - 被丢弃模块一律记 `SKIP:CHECK_NOT_SELECTED <module>`，其硬要求由 `AGENTS.md` 既有规则承载：`silent-error-check`（核对失败必须 `console.error` + 显式降级为「核对失败」，禁止静默吞错）、`reachability`（`reportDeleteFailure` / `reportSettlementFailure` 的生产调用点见 §2.3）、`core-doc-check` / `core-update-audit`（`docs/spec/ui/ui.md` 属核心文档 → `## Core Update`）、`contract-check` / `api-path-check`（零端点新增，只消费既有 `GET /api/merchants/:id` / `GET /api/admin/merchant/:id/settlement`）、`evidence-provenance`（`verify_lib_provenance`）、`multi-node-collaboration`（本单不跨节点）、`frontend-ui-interaction-check`（UI 证据形态见 D6 静态豁免 + 部署侧复验）。
> `frontend-diag` 走「直接修复」路径：根因已由 #3319 的 Rev 2 审计与本单 Issue 正文代码事实定位（无需再采集 Console 报错），未插入任何临时诊断日志 → `diag-feasibility` 记 `SKIP:NOT_APPLICABLE`（无 `console.log` 诊断迭代）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|grep` / `sed` / `ls` / `ls` / `bash scripts/api-endpoint-check.sh` / `bash ~/.config/opencode/scripts/select-checks.sh` / `bash ~/.config/opencode/scripts/plan-lint.sh`；**未**跑 `node --test`、`npm run build`、`npx eslint`、`go build/test`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `c81620a6c`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `handleDelete` 失败的两条分支都**只提示、不核对** | `frontend-pc/src/pages/MerchantManagement.jsx:207-232` | `resp && resp.code !== 20000` 分支只 `message.error(...)`；`catch` 分支同样只 `message.error(...)`（30 秒 toast） |
| F2 | `saveSettlement` 失败的两条分支同样只提示 | `frontend-pc/src/pages/MerchantManagement.jsx:248-276` | 可纠正冲突 → `setSettlementConflict`；其余 → `message.error(...)`；`catch` 另含 `err.errorFields` 校验早退 |
| F3 | DELETE 是**软删**：`status` 置 `inactive`，行仍在；`ListMerchants` 默认**不**过滤 `inactive` | `backend/handlers/merchant.go:1080-1091`（`merchant.Status = "inactive"` + `Save`）、`:38-70`（仅 `?status=` 显式过滤） | 删除成功后列表第 1 页仍能看到该行（状态列显示「停用」）→ 「刷新列表核对」是可行的恢复路径 |
| F4 | `GET /api/merchants/:id` 对不存在返回 HTTP 404 + `40400`；对软删行仍返回 `20000` + `data.status='inactive'` | `backend/handlers/merchant.go:148-185`（`gorm.ErrRecordNotFound` → 40400）、`:136-145`（列表） | 核对必须判 **`status === 'inactive'`**，不能只看 HTTP 404，否则永远判「未执行」 |
| F5 | 传输层把 404 映射为**返回对象**（不抛错）：`{ code: 40400, message, data: null, status: 404 }`；400/403/5xx 抛 `ApiError`（带 `code`/`status`/`data`） | `frontend-pc/src/services/apiError.js:23-59` | 核对要同时覆盖「返回对象 40400」与「抛出」两种形态 |
| F6 | 分账配置读取 `GET /api/admin/merchant/:id/settlement` 返回 `20000` + `data`（无配置时 `data: null`）；写入 `PUT` 成功返回保存后的 `data` | `backend/handlers/billing.go:257-286`（Get）、`:288-363`（Upsert） | 核对口径 = 重新读取并与提交值比较，而不是看请求是否报错 |
| F7 | 分账配置可比对字段：`receiver_type` / `receiver_account` / `profit_share_ratio` / `is_enabled`；配置键 = 商户 `org_id` | `backend/handlers/billing.go:296-301`、`:311-345` | `profit_share_ratio` 是 `float64`（JSON 往返），比较需容差；`is_enabled` 为 `*bool`（缺省 `true`） |
| F8 | 「结果未知」的判定已有**唯一实现**：非 `ApiError`（断网/中断/响应丢失的 `TypeError`）/ `status >= 500` / 无有限 `status` → `true`；明确 4xx → `false` | `frontend-pc/src/utils/createOutcome.js:69-78`（`isAmbiguousCreateFailure`） | 本单**复用**该谓词（import，不复制实现），不新增第二份口径 |
| F9 | 同页既有守卫锁定「成功判定」与「创建失败落点」 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs:135-138`（`resp.code !== 20000` 恰 2 处）、`frontend-pc/tests/createOutcomeWiring-3319.test.mjs:82-83`（`oldJudges === 2`）、`:97-116`（8 条接线判据） | 本单**不得**改动这两处成功判定，也不得让页面出现第 3 处 `resp.code !== 20000` 字面量 |
| F10 | `handleSubmit` 的失败处理已收敛到 `reportSubmitFailure`（唯一入口），编辑路径零行为变化 | `frontend-pc/src/pages/MerchantManagement.jsx:126-160`、`:278-327` | 本单不碰 `handleSubmit` / `reportSubmitFailure`；删除/分账各自新增独立的失败入口 |
| F11 | `#2489 Rev.9 D9`：列表类「无输入可改」的动作（删除）用 30 秒 toast（`LIST_TOAST_SECONDS`）；表单/弹窗用表单内持久提示 | `frontend-pc/src/pages/MerchantManagement.jsx:22-24`、`:212-218`、`:442` | 「已执行」→ toast 与 #2489 D9 一致；只有「结果未知（需用户核对）」才挂页面级持久提示（与 #3319 既有 `merchant-create-outcome` 同形态） |
| F12 | PC 无渲染测试运行器（`package.json` 只有 `dev/build/preview/lint`） | `frontend-pc/package.json:6-12` | UI 行沿用 `#2674 D9` / `#2703 D6` / `#2733 D6` / `#2998` / `#3319 D6` 先例：`node --test` 源码结构断言 + `evidence_type: static` |
| F13 | 读取本页源码的既有守卫共 4 个 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`、`catchGuardWiring-2700.test.mjs`、`createOutcomeWiring-3319.test.mjs`、`createOutcome-3319.test.mjs` | 本单必须回归（不得静默让同类守卫失效） |
| F14 | `ui.md` 已登记 #2841 / #3319 口径，**未**登记删除/分账保存失败核对 | `docs/spec/ui/ui.md:3438-3460`（`origin/develop`） | 核心文档需同步（见 `## Core Update`） |
| F15 | `frontend-pc/src/utils/createOutcome.js` 只被 `MerchantManagement.jsx` 与 `createOutcome-3319.test.mjs` 引用 | `grep -rln "createOutcome" frontend-pc` | 本单不改该文件（避免动 #3319 冻结模块），只 import 其 `isAmbiguousCreateFailure` |

## 1. 不变量与判定口径

> **不变量（本单，与 #3319 同源）**：删除 / 分账保存请求失败时，UI 必须给出「已执行 / 未执行 / 结果未知」的可判定反馈与恢复路径；**不得**在结果未知时只断言「失败」。

判定顺序（唯一实现 = 新增纯函数模块 `frontend-pc/src/utils/operationOutcome.js` 的 `createOperationNotice`，页面只消费）：

| 优先级 | 条件 | 用户可见结果 | 恢复路径 |
|---|---|---|---|
| 1 | 核对命中「已执行」（删除：`status='inactive'` 或 40400；分账：服务端配置 == 提交值） | 删除：`DELETE_APPLIED_NOTICE`（30 秒 toast）；分账：`SETTLEMENT_APPLIED_NOTICE`（toast） | 删除：自动刷新列表（详情即该商户 → 回列表）；分账：自动 `openSettlement` 重新读取服务端配置 |
| 2 | 核对本身失败（传输层 / 非 20000）**且**原失败为「结果未知」（传输层 / 5xx） | 页面级持久提示 `Alert`（`data-testid="merchant-operation-outcome"`）：`DELETE_UNKNOWN_NOTICE` / `SETTLEMENT_UNKNOWN_NOTICE` | 按钮「刷新列表核对」（删除）/「重新读取分账配置」（分账） |
| 3 | 其余（核对确认未执行 / 明确 4xx / 核对对象仍是 active） | 既有文案口径逐字不变（`conflictText` / `resp.message` / `error?.message` 兜底） | 既有（30 秒 toast / `FormConflictAlert`） |

## 2. 实现设计（实现前锁定）

### 2.1 新增纯函数模块 `frontend-pc/src/utils/operationOutcome.js`

```js
// #3330：删除 / 分账保存失败后的「结果核对」判定（纯函数，无 React/antd 依赖）。
// 与 #3319 同口径：失败 ≠ 未执行；「结果未知」谓词复用 createOutcome.js，不复制实现。
import { isAmbiguousCreateFailure } from './createOutcome.js'

export const DELETE_APPLIED_NOTICE = '该商户已删除（上次操作已生效），列表已刷新'
export const DELETE_UNKNOWN_NOTICE = '删除结果未知（请求中断），请刷新列表核对是否已删除，避免重复操作'
export const SETTLEMENT_APPLIED_NOTICE = '分账配置已保存（上次保存已生效），已重新读取服务端配置'
export const SETTLEMENT_UNKNOWN_NOTICE = '分账保存结果未知（请求中断），请重新读取分账配置核对'
export const RATIO_EPSILON = 1e-6

export function classifyDeleteProbe(response)            // -> { state, probeFailed }
export function settlementConfigMatches(submitted, stored) // -> boolean
export function classifySettlementProbe(response, submitted) // -> { state, probeFailed }
export function createOperationNotice({ state, ambiguous, failureText, appliedText, unknownText })
                                                          // -> { status: 'applied'|'unknown'|'failed', text }
export { isAmbiguousCreateFailure as isAmbiguousOperationFailure }  // 同一谓词，语义别名
```

### 2.2 判定表（逐条实现，禁止页面自写优先级）

**`classifyDeleteProbe(response)`**（输入是 `GET /api/merchants/:id` 的返回值；抛出的异常由页面 `catch` 处理）：

| 输入 | 返回 | 理由 |
|---|---|---|
| 返回对象且 `isBusinessSuccess(response)`（`20000`）且 `response.data.status === 'inactive'` | `{ state: 'applied', probeFailed: false }` | 软删已生效（F3/F4） |
| 同上前提但 `data` 非对象或 `status !== 'inactive'` | `{ state: 'not_applied', probeFailed: false }` | 行仍 active → 删除未执行 |
| 返回对象且 `Number(response.code) === 40400`（传输层 404 映射，F5） | `{ state: 'applied', probeFailed: false }` | 行已不存在 = 删除意图已达成（文案中性，不声明是谁删的） |
| 其余（`null` / 非对象 / 无 `code` / 其它 code） | `{ state: 'unknown', probeFailed: true }` | 无法判定 → fail-closed 到「结果未知」 |

**`settlementConfigMatches(submitted, stored)`**：

- `stored` 非对象（`null` / 数组 / 字符串）→ `false`（无配置 ≠ 已保存）；
- 只比较 `submitted` 中**已给出**（非 `undefined` / 非 `null`）的字段；一个字段都没给出 → `false`（保守，避免空提交恒真）；
- `receiver_type` / `receiver_account`：`String` 逐字相等（后端原样存，不做 trim）；
- `profit_share_ratio`：`typeof v === 'number' && Number.isFinite(v)` 时按 `Math.abs(stored - submitted) <= RATIO_EPSILON` 判定；提交值非有限数字 → 跳过该字段；
- `is_enabled`：提交值为布尔时比较 `Boolean(stored) === submitted`；
- 其余字段不参与比较（`id` / `tenant_id` / 时间戳是服务端派生）。

**`classifySettlementProbe(response, submitted)`**：

| 输入 | 返回 | 理由 |
|---|---|---|
| 返回对象且 `isBusinessSuccess(response)` 且 `settlementConfigMatches(submitted, response.data)` | `{ state: 'applied', probeFailed: false }` | 服务端已是提交值（含「提交前就相等」的幂等情形——结果状态对用户等价） |
| 同上但 `data` 为 `null` 或不匹配 | `{ state: 'not_applied', probeFailed: false }` | 未落库 |
| 其余（非对象 / 无 code / 非 20000 / 40400） | `{ state: 'unknown', probeFailed: true }` | 无法判定 → fail-closed |

**`createOperationNotice({ state, ambiguous, failureText, appliedText, unknownText })`**：

1. `state === 'applied'` → `{ status: 'applied', text: appliedText }`；`appliedText` 为空串时回落 `'操作已生效'`（常量仍由调用方提供，页面不内联中文）；
2. `state === 'unknown'` **且** `ambiguous === true` → `{ status: 'unknown', text: unknownText }`（**覆盖**既有失败文案：结果未知时不得只断言「失败」，沿用 #3319 D3）；
3. 其余 → `{ status: 'failed', text: <failureText.trim() 或 '操作失败'> }`（既有文案口径不变）。

容错：无参 / 全 `undefined` → 走第 3 步 → `{ status: 'failed', text: '操作失败' }`，**不抛错**。

### 2.3 页面接线 `frontend-pc/src/pages/MerchantManagement.jsx`

1. **导入**：`operationOutcome.js` 的 `classifyDeleteProbe` / `classifySettlementProbe` / `createOperationNotice` / 4 个 `*_NOTICE` 常量（`isAmbiguousCreateFailure` 已由 #3319 导入，沿用同一 import 行）。
2. **状态**：`const [operationOutcome, setOperationOutcome] = useState(null);`（`null | { source: 'delete'|'settlement', status: 'unknown', text }`）。
3. **`reconcileDelete(merchantId)`**（best-effort，永不抛）：
   ```js
   try {
     const response = await api.get(`/merchants/${merchantId}`);
     return classifyDeleteProbe(response);
   } catch (error) {
     console.error('Delete reconcile error:', error);   // 红线：不静默吞错
     return { state: 'unknown', probeFailed: true };
   }
   ```
4. **`reportDeleteFailure({ merchantId, failureText, ambiguous })`**（删除失败唯一入口，`handleDelete` 两个失败分支都委托它）：
   - `const { state } = await reconcileDelete(merchantId);`
   - `const notice = createOperationNotice({ state, ambiguous, failureText, appliedText: DELETE_APPLIED_NOTICE, unknownText: DELETE_UNKNOWN_NOTICE });`
   - `notice.status === 'applied'` → `message.success(notice.text, LIST_TOAST_SECONDS)` + `await fetchMerchants()` + （`selectedMerchant?.id === merchantId` 时 `setSelectedMerchant(null); navigate('/merchants')`）+ `return`；
   - `notice.status === 'unknown'` → `setOperationOutcome({ source: 'delete', status: 'unknown', text: notice.text })` + `return`；
   - `notice.status === 'failed'` → `message.error(notice.text, LIST_TOAST_SECONDS)`（既有 30 秒 toast 语义不变，#2489 D9）。
5. **`handleDelete`**：
   - 提交开始 `setOperationOutcome(null)`；
   - 成功判定分支**逐字保留** `if (resp && resp.code !== 20000) {`，原 `failureText` 计算表达式（`isBusinessCorrectableConflict(resp) ? conflictText(resp, '删除商户失败') : (resp.message || '删除商户失败')`）**逐字保留**，改为 `await reportDeleteFailure({ merchantId, failureText, ambiguous: false }); return;`；
   - `catch` 分支同样保留原 `failureText` 表达式（`isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : (error?.message || '删除商户失败')`），改为 `await reportDeleteFailure({ merchantId, failureText, ambiguous: isAmbiguousCreateFailure(error) });`；
   - 成功路径（`message.success('商户删除成功')` / `fetchMerchants()` / 返回列表）**逐字不变**。
6. **`reconcileSettlement(merchantId, values)`**：`api.get(`/admin/merchant/${merchantId}/settlement`)` → `classifySettlementProbe(response, values)`；`catch` → `console.error('Settlement reconcile error:', error)` + `{ state: 'unknown', probeFailed: true }`。
7. **`reportSettlementFailure({ values, failureText, ambiguous, asConflict })`**（分账失败唯一入口）：
   - `const { state } = await reconcileSettlement(settlementMerchant.id, values);`
   - `notice = createOperationNotice({ state, ambiguous, failureText, appliedText: SETTLEMENT_APPLIED_NOTICE, unknownText: SETTLEMENT_UNKNOWN_NOTICE });`
   - `'applied'` → `setSettlementConflict('')` + `message.success(notice.text)` + `await openSettlement(settlementMerchant)`（重新读取服务端配置）+ `return`；
   - `'unknown'` → `setOperationOutcome({ source: 'settlement', status: 'unknown', text: notice.text })` + `return`；
   - `'failed'` → 既有语义：`asConflict ? setSettlementConflict(notice.text) : message.error(notice.text)`。
8. **`saveSettlement`**：`values` 在 `PUT` 前取一次；两条失败分支（非 20000 返回对象 / `catch`，`err.errorFields` 早退保留）都改为 `await reportSettlementFailure({ ... })`，`failureText` 表达式逐字保留（`conflictText(resp, '保存失败，请调整后重试')` / `resp.message || '保存失败'` / `conflictText(err, '保存失败，请调整后重试')` / `userFacingErrorMessage(err, '保存失败')`）；成功路径（`setSettlementConflict('')` + `message.success('分账配置保存成功')`）**逐字不变**。
9. **恢复入口**：
   - `openMerchantListForCheck()`：追加 `setOperationOutcome(null)`（既有 `openCreatedMerchant` 不动）；
   - 新增 `reopenSettlementConfig()`：`setOperationOutcome(null)` + `settlementMerchant?.id` 存在时 `await openSettlement(settlementMerchant)`。
10. **持久提示节点**（页面级，紧接既有 `createOutcome` 提示之后）：
    ```jsx
    {operationOutcome && (
      <Alert type="warning" showIcon data-testid="merchant-operation-outcome" style={{ marginBottom: 16 }}
        message={operationOutcome.text}
        action={<Button size="small" onClick={operationOutcome.source === 'delete' ? openMerchantListForCheck : reopenSettlementConfig}>
          {operationOutcome.source === 'delete' ? '刷新列表核对' : '重新读取分账配置'}
        </Button>} />
    )}
    ```
11. **不得引入**：页面中 `resp.code !== 20000` 字面量仍恰 **2 处**（F9）；新增核对逻辑必须用 `isBusinessSuccess(response)` 判断成功码，否则 #2841 / #3319 既有守卫会因计数变化判红。

### 2.4 测试（`node --test`，PC 无渲染运行时）

| 文件 | 覆盖 |
|---|---|
| `frontend-pc/tests/operationOutcome-3330.test.mjs` | 纯函数 12 个顶层用例：`classifyDeleteProbe`（inactive → applied / active → not_applied / 40400 → applied / `null`+非对象+无 code → unknown）；`settlementConfigMatches`（一致 / 不一致 / `data:null` / 浮点容差 / 空提交保守 false）；`createOperationNotice`（applied 文案逐字等于常量 / unknown 覆盖既有文案 / 核对失败但非 ambiguous 保留既有文案 / 无参不抛错） |
| `frontend-pc/tests/operationOutcomeWiring-3330.test.mjs` | 读真实页面源码的结构断言 9 条 + 三个注入负例；`node --test` 顶层用例 **4** |

### 2.5 接线判据与负例（`operationOutcomeWiring-3330.test.mjs`）

锚点：`const handleDelete = async (merchantId) => {` / `const saveSettlement = async () => {` / `const reportDeleteFailure = async ({` / `const reportSettlementFailure = async ({`；`sliceFn` 与 #3319 同口径（截到下一个 `\n  };`）。`evaluateWiring(src)` 纯函数对真实页面与合成片段共用同一组判据：

| 判据 | 断言内容 |
|---|---|
| `deleteProbe` | `reconcileDelete` 存在、调用 `api.get(` + 使用 `classifyDeleteProbe(`；`reportDeleteFailure` 内含 `await reconcileDelete(` |
| `deleteNotice` | `reportDeleteFailure` 内含 `createOperationNotice(` 且把 `ambiguous` 传入（不是页面自写优先级） |
| `deleteAppliedRefresh` | `notice.status === 'applied'` 分支内含 `await fetchMerchants()`（「已执行」必须刷新列表核对） |
| `deleteUnknownRecovery` | `reportDeleteFailure` 内含 `setOperationOutcome(`，且页面含 `data-testid="merchant-operation-outcome"` |
| `settlementProbe` | `reconcileSettlement` 存在、调用 `api.get(` + 使用 `classifySettlementProbe(`；`reportSettlementFailure` 内含 `await reconcileSettlement(` |
| `settlementNotice` | `reportSettlementFailure` 内含 `createOperationNotice(` |
| `settlementAppliedReload` | `'applied'` 分支内含 `openSettlement(`（重新读取服务端配置） |
| `settlementUnknownRecovery` | `reportSettlementFailure` 内含 `setOperationOutcome(`，且页面含 `重新读取分账配置` |
| `successPredicate` | `handleSubmit` 仍含 `isBusinessSuccess(resp)`，且全文件 `resp.code !== 20000` 恰 **2** 处（#2841 D5 / #3319 不回退） |

负例（必须判红，证明判据可证伪、非恒真）：

- **A** 旧形态（失败分支只有 `message.error`，无核对/无持久提示/无恢复）→ 至少 6 条判红 → `WIRING_OLD_FORM_RED=1`；
- **B** 已执行但不刷新（applied 分支只有 `message.success`）→ `deleteAppliedRefresh === false` → `WIRING_APPLIED_NO_REFRESH_RED=1`；
- **C** 结果未知但只弹 toast（无 `setOperationOutcome` / 无 `data-testid`）→ `deleteUnknownRecovery` 与 `settlementUnknownRecovery` 均 false → `WIRING_UNKNOWN_NO_RECOVERY_RED=1`。

### 2.6 回归集（显式 4 个既有文件，不跑全量 `tests/*.test.mjs` 批次）

| 文件 | 关系 | 期望 |
|---|---|---|
| `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` | 读 `handleSubmit` / `reportSubmitFailure` / `resp.code !== 20000` 计数 | exit 0 + `WIRING_CONFLICT_KEPT=1` |
| `frontend-pc/tests/catchGuardWiring-2700.test.mjs` | 读 `handleSubmit` catch（`userFacingErrorMessage` 唯一出口） | exit 0 |
| `frontend-pc/tests/createOutcomeWiring-3319.test.mjs` | 读本页 8 条创建接线判据 + `oldJudges === 2` | exit 0 |
| `frontend-pc/tests/createOutcome-3319.test.mjs` | `createOutcome.js` 单元（本单 import 其谓词，防导出面被破坏） | exit 0 + `REGRESSION_3319_UNIT_EXIT=0` |

> 不用 `node --test frontend-pc/tests/*.test.mjs` 全量批次：`origin/develop` 上存在与本单无关的存量红（如 `technicianProfilesAccess-3123` / `transitSiteSubmitWiring`），全量会把存量红混进本单差集，也触碰 `E_LOCAL_FULL_SUITE` 边界（与 #3319 D12 同口径）。

### 2.7 证据 runner `scripts/verify-3330.sh`（沿用 #3319 / #3046 形态）

- `r1` → `docs/evidence/3330/R1-operation-outcome.txt`（`node --test tests/operationOutcome-3330.test.mjs`，token 全部由用例 emit）；
- `r2` → `docs/evidence/3330/R2-wiring.txt`（`node --test tests/operationOutcomeWiring-3330.test.mjs` + 4 个既有守卫回归，token 含 `REGRESSION_*_EXIT`）；
- `r3` → `docs/evidence/3330/R3-build-lint.txt`（`vite build` + 2 个改动源文件 `eslint --format json`）；
- 首行 `verify_lib_provenance 3330`、末行 `verify_lib_finish 3330`（按合同对账）；重命令一律经 `heavy-run.sh`（单条命令持 host 锁，不包住整批）；Node 22 缺失 → exit 2；测量缺失一律 emit `-`（fail-closed）。

### 2.8 既有断言：本单**不翻转**任何断言

本单不改变语义口径，只补齐失败分支的核对，因此**无被翻转的既有断言**：

| 既有断言 | 处置 | 理由 |
|---|---|---|
| `merchantCreateSuccess-2841.test.mjs:135-138`（`resp.code !== 20000` 恰 2 处） | 保持 | 两条成功判定逐字保留（F9） |
| `createOutcomeWiring-3319.test.mjs`（8 条接线 + `oldJudges === 2` + 3 条负例） | 保持 | `handleSubmit` / `reportSubmitFailure` / `createOutcome` 全部不动 |
| `catchGuardWiring-2700.test.mjs`（3 个 catch 站点） | 保持 | 不改 `handleSubmit` catch；`handleDelete`/`saveSettlement` 非该守卫覆盖站点，其文案表达式逐字保留 |
| `createOutcome-3319.test.mjs`（9 个用例） | 保持 | `createOutcome.js` 零改动（只被 import） |

## Core Update

[Core Update Required] —— `docs/spec/ui/ui.md` 在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | `:3438-3460` 已登记「提交后续（#2841）」与「失败后结果核对（#3319）」，**未**登记删除/分账保存失败核对 | 在「失败后结果核对（#3319）」条目后新增 `- **删除/分账保存失败后的结果核对（#3330）**`：① 删除失败 → 核对 `GET /api/merchants/:id`（`status='inactive'` 或 40400 视为已执行，toast「该商户已删除（上次操作已生效），列表已刷新」+ 自动刷新列表；仍 active → 既有 toast 文案不变；核对失败且原失败为传输层/5xx → 页面级持久提示「删除结果未知…」+ 按钮「刷新列表核对」）；② 分账保存失败 → 核对 `GET /api/admin/merchant/:id/settlement` 并与提交值比对（`receiver_type` / `receiver_account` 逐字、`profit_share_ratio` ±1e-6、`is_enabled` 布尔；一致 → toast「分账配置已保存（上次保存已生效），已重新读取服务端配置」+ 自动重新读取；不一致/无配置 → 既有 `FormConflictAlert`/toast 不变；核对失败且原失败为传输层/5xx → 持久提示 + 按钮「重新读取分账配置」）；③ 明示唯一判定出口 = `frontend-pc/src/utils/operationOutcome.js` 的 `createOperationNotice`（页面不得自写优先级），文案由 4 个 `*_NOTICE` 常量单一来源提供；④ 明示删除/分账的**成功判定仍为 `code === 20000` 两处**（#2841 D5 不回退），本单只动失败分支 | 用户可见行为（新增「已执行/结果未知」提示与恢复按钮）必须有权威 UI 口径单一来源；否则下次改动无据可依 |

> 与核心文档**无冲突**：不新增页面/路由/端点，不改 `apiError.js` / `errorMessages.js` / `formConflict.js` / `createOutcome.js` 既有口径（只消费）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 结果核对纯函数：删除核对四态（inactive/active/40400/损坏输入）、分账比对（逐字字段 + 比例容差 + 空提交保守 + `data:null`）、提示优先级（applied > unknown > 既有文案） | `frontend-pc/src/utils/operationOutcome.js`、`frontend-pc/tests/operationOutcome-3330.test.mjs` | `bash scripts/verify-3330.sh r1` | 修后干净树 + Node 22；无需浏览器/DB | PC 纯函数（`node --test`） | `UNIT_CASES=12`、`UNIT_DELETE_APPLIED=1`、`UNIT_DELETE_NOT_APPLIED=1`、`UNIT_DELETE_404=1`、`UNIT_DELETE_CORRUPT=1`、`UNIT_SETTLEMENT_MATCH=1`、`UNIT_SETTLEMENT_MISMATCH=1`、`UNIT_SETTLEMENT_RATIO_TOL=1`、`UNIT_SETTLEMENT_EMPTY=1`、`UNIT_NOTICE_APPLIED=1`、`UNIT_NOTICE_UNKNOWN=1`、`UNIT_NOTICE_FAILED_KEEPS=1`、`UNIT_NOTICE_NO_ARGS=1` | `docs/evidence/3330/R1-operation-outcome.txt` |
| R2 页面接线（源码结构断言，evidence_type: static，D6 Architect 豁免）+ 既有守卫回归：删除/分账失败先核对 → 已执行刷新/重读 → 结果未知挂持久提示 + 恢复按钮；成功判定仍恰 2 处 `resp.code !== 20000`；4 个既有守卫全绿，且三条负例判红 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/operationOutcomeWiring-3330.test.mjs` + 只读回归：frontend-pc/tests/merchantCreateSuccess-2841.test.mjs、frontend-pc/tests/catchGuardWiring-2700.test.mjs、frontend-pc/tests/createOutcomeWiring-3319.test.mjs、frontend-pc/tests/createOutcome-3319.test.mjs | `bash scripts/verify-3330.sh r2` | 修后干净树 + 三个注入负例（旧形态、已执行不刷新、结果未知无恢复） | PC（static：`node --test` 源码结构断言，无渲染运行时，见 D6） | `WIRING_DELETE_PROBE=1`、`WIRING_DELETE_NOTICE=1`、`WIRING_DELETE_APPLIED_REFRESH=1`、`WIRING_DELETE_UNKNOWN_RECOVERY=1`、`WIRING_SETTLEMENT_PROBE=1`、`WIRING_SETTLEMENT_NOTICE=1`、`WIRING_SETTLEMENT_APPLIED_RELOAD=1`、`WIRING_SETTLEMENT_UNKNOWN_RECOVERY=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1`、`WIRING_APPLIED_NO_REFRESH_RED=1`、`WIRING_UNKNOWN_NO_RECOVERY_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_3319_WIRING_EXIT=0`、`REGRESSION_3319_UNIT_EXIT=0`、`REGRESSION_2841_CONFLICT_KEPT=1` | `docs/evidence/3330/R2-wiring.txt` |
| R3 PC 构建与定向 ESLint：`vite build` 通过；两个改动源文件零 `no-undef` | `frontend-pc/src/utils/operationOutcome.js`、`frontend-pc/src/pages/MerchantManagement.jsx` | `bash scripts/verify-3330.sh r3` | 修后干净树 + Node 22 | PC（构建 + 静态检查） | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | `docs/evidence/3330/R3-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 删除核对：`{code:20000,data:{id:'m-1',status:'inactive'}}` / `{code:20000,data:{id:'m-1',status:'active'}}` / `{code:40400,data:null,status:404}` / `null` + `'x'` + `{data:{}}`；分账比对：提交 `{receiver_type:'merchant',receiver_account:'1900000109',profit_share_ratio:30,is_enabled:true}` 对应 stored 一致 / 账号不同 / `data:null` / 比例差 `1e-9` / 提交空对象；提示：`state` 三态 + `ambiguous` 布尔组合 + 无参 | `node --test frontend-pc/tests/operationOutcome-3330.test.mjs` | `docs/evidence/3330/R1-operation-outcome.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 真实 `MerchantManagement.jsx` 源码 + 真实 4 个既有守卫；负例 A = 合成旧形态（失败分支只有 `message.error`）；负例 B = applied 分支只有 `message.success`、无 `fetchMerchants`；负例 C = 只 `setOperationOutcome` 之外无持久提示节点/无 `data-testid` | `node --test frontend-pc/tests/operationOutcomeWiring-3330.test.mjs` + 4 个既有守卫文件（`merchantCreateSuccess-2841` / `catchGuardWiring-2700` / `createOutcomeWiring-3319` / `createOutcome-3319`） | `docs/evidence/3330/R2-wiring.txt` |
| R3 | 修后 fix commit 工作树；`frontend-pc` 依赖已安装（`node_modules` 就绪） | `cd frontend-pc && npm run build` + `npx eslint src/utils/operationOutcome.js src/pages/MerchantManagement.jsx` | `docs/evidence/3330/R3-build-lint.txt` |

### Assertions

- headers：三条产物首行严格匹配 `^# build=1.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=false$`。
- row count：R1 `node --test` 顶层用例恰 **12** 个 `ok` 且 `fail 0`；R2 `operationOutcomeWiring-3330` 顶层用例 **4** 个（`fail 0`）+ 9 条 `WIRING_*` 判据全绿 + 3 条负例判红 + 4 个既有守卫退出码 0；R3 `vite build` exit 0。
- ID set：R1 `{UNIT_CASES, UNIT_DELETE_APPLIED, UNIT_DELETE_NOT_APPLIED, UNIT_DELETE_404, UNIT_DELETE_CORRUPT, UNIT_SETTLEMENT_MATCH, UNIT_SETTLEMENT_MISMATCH, UNIT_SETTLEMENT_RATIO_TOL, UNIT_SETTLEMENT_EMPTY, UNIT_NOTICE_APPLIED, UNIT_NOTICE_UNKNOWN, UNIT_NOTICE_FAILED_KEEPS, UNIT_NOTICE_NO_ARGS}`；R2 `{WIRING_DELETE_PROBE, WIRING_DELETE_NOTICE, WIRING_DELETE_APPLIED_REFRESH, WIRING_DELETE_UNKNOWN_RECOVERY, WIRING_SETTLEMENT_PROBE, WIRING_SETTLEMENT_NOTICE, WIRING_SETTLEMENT_APPLIED_RELOAD, WIRING_SETTLEMENT_UNKNOWN_RECOVERY, WIRING_SUCCESS_PREDICATE, WIRING_OLD_FORM_RED, WIRING_APPLIED_NO_REFRESH_RED, WIRING_UNKNOWN_NO_RECOVERY_RED, REGRESSION_2841_EXIT, REGRESSION_2700_EXIT, REGRESSION_3319_WIRING_EXIT, REGRESSION_3319_UNIT_EXIT, REGRESSION_2841_CONFLICT_KEPT}`；R3 `{BUILD_EXIT, ESLINT_NO_UNDEF, ESLINT_FILES}`。合同外 token（`WIRING_DELETE_PROBE` 等的原始 `node --test` 输出行）允许出现在产物中，但判定只认合同 token。
- language：提示文案逐字为 4 个 `*_NOTICE` 常量（R1 断言「`notice.text` 等于常量」，不硬编码中文）；产物说明行语言不限。
- derived values：`UNIT_CASES=12` = R1 顶层 `test(` 数；`ESLINT_FILES=2` = R3 目标文件数；`WIRING_OLD_FORM_RED=1` = 负例 A 在 9 条判据中至少 6 条判红（含 `deleteProbe` / `deleteNotice` / `deleteUnknownRecovery` / `settlementProbe` / `settlementNotice` / `settlementUnknownRecovery`）。
- provenance：三条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R2 产物不得出现「失败只弹 toast、无核对」的旧形态通过记录（`WIRING_OLD_FORM_RED` 必须为 1）；不得出现「已执行但不刷新列表」被判绿（`WIRING_APPLIED_NO_REFRESH_RED=1`）；不得出现「结果未知无恢复入口」被判绿（`WIRING_UNKNOWN_NO_RECOVERY_RED=1`）；不得出现既有守卫非 0 退出（`REGRESSION_*_EXIT` 必须为 0）；R3 产物不得出现 `no-undef` 命中行。

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（删除契约） | `backend/handlers/merchant.go:992-1091`（软删 `status='inactive'`；404 → `40400`）、`:38-70`（列表默认不过滤 inactive）；本单零后端改动，只消费 `DELETE /api/merchants/:id` + `GET /api/merchants/:id` |
| Source of truth（分账契约） | `backend/handlers/billing.go:257-363`（Get/Upsert，字段与返回形态）；`docs/spec/api/api.md` 已登记两条路径；本单零后端改动 |
| Source of truth（失败形态） | `frontend-pc/src/services/apiError.js:23-99`（404 返回对象、其余抛 `ApiError`、`userFacingErrorMessage` 唯一出口） |
| Source of truth（「结果未知」谓词） | `frontend-pc/src/utils/createOutcome.js:69-78`（`isAmbiguousCreateFailure`）——本单 import 复用，禁止复制第二份实现 |
| Source of truth（既有成功判定/守卫） | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs:135-138`、`frontend-pc/tests/createOutcomeWiring-3319.test.mjs:82-116`、`frontend-pc/tests/catchGuardWiring-2700.test.mjs:45-70` |
| 端点表核对 | 计划内 5 个端点均来自 `bash scripts/api-endpoint-check.sh --check`（`OK=5 UNKNOWN=0 TOTAL=5`）：`GET /api/merchants`、`GET /api/merchants/:id`、`DELETE /api/merchants/:id`、`GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement`；无新增/改名 |
| 差异核对 | F1–F15 与 Issue 正文「代码事实」逐行一致（Issue 指出的 `handleDelete` / `saveSettlement` 位置与 `origin/develop` @ `c81620a6c` 一致）；Issue 未提「软删行仍在列表第 1 页」，本单据此选 `status='inactive'` 作为删除已执行的判据（D3）；Issue 未提「分账比对字段」，本单据 `billing.go` 定 F7（D7） |
| 损坏输入拒绝规则 | `classifyDeleteProbe`：`null` / 非对象 / 无 `code` → `unknown`（不抛）；`settlementConfigMatches`：`stored` 非对象 → `false`；提交字段全缺 → `false`；`createOperationNotice` 无参 → `failed`「操作失败」；`reportDeleteFailure` / `reportSettlementFailure` 的核对异常 → `{state:'unknown'}` + `console.error`（不抛） |
| 工具 dry-run / 盲区 | (1) `node --test` 只覆盖纯函数与源码结构，**不**证明运行时渲染 → UI 行按 D6 标 `static`，真实浏览器「在线失败 + 已落库/已删除」复验归部署侧；(2) 结构断言依赖锚点字符串（函数名 / `data-testid` / 常量名），重构改锚点必须同步守卫；(3) 删除核对依赖「软删 → `status='inactive'` 且行仍在列表」这一实现事实（F3/F4），若后端改为硬删/列表过滤 inactive，核对能力需重估（D3）；(4) 分账核对依赖字段逐字/容差口径（D7），若后端改归一化（如 trim / 单位换算）需重估；(5) `npm run build` 单条 ≤5 分钟，超时拆行；(6) 回归集是显式 4 个文件而不是全量 `tests/*.test.mjs`（D12） |

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 本单只改 PC 前端展示/交互层；后端删除语义与分账写入的原子性/幂等键不在本单（后端残留另立 Issue） | Architect | 已锁定（Issue「proposed_acceptance」只要求前端反馈与恢复路径）；若要求后端事务 → 回 Architect |
| D2 | 「已执行 / 未执行 / 结果未知」的唯一判定出口是新增 `frontend-pc/src/utils/operationOutcome.js` 的 `createOperationNotice`；页面不得自写优先级 | Architect | 已锁定（与 #3319 D3 同口径）；页面自写优先级 → REJECT |
| D3 | 删除「已执行」判据 = `GET /api/merchants/:id` 返回 `20000` 且 `data.status === 'inactive'` **或** 返回 `40400`；`status==='active'` 视为未执行 | Architect | 已锁定（F3/F4 软删事实）；改为「只看 HTTP 状态码」→ 回 Architect（会把每次核对都判成未执行） |
| D4 | 「结果未知」只在「核对本身失败 **且** 原失败为传输层/5xx」时使用；核对确认未执行（`not_applied`）一律走既有失败文案 | Architect | 已锁定（复用 F8 谓词 + #3319 D3）；扩展为「任何失败都显示结果未知」→ REJECT |
| D5 | 分账「已执行」判据 = 重新读取 `GET /api/admin/merchant/:id/settlement` 且与提交值一致（`receiver_type`/`receiver_account` 逐字、`profit_share_ratio` ±`RATIO_EPSILON=1e-6`、`is_enabled` 布尔）；`data:null` 或不一致 = 未执行 | Architect | 已锁定（F6/F7）；改成「看 PUT 返回码」→ 回 Architect（失败响应本就没有可信结论） |
| D6 | UI 行采用源码结构断言（`evidence_type: static`）并给予 **Owner/Architect 豁免**：`frontend-pc` 无 jsdom / @testing-library / vitest（F12），真实浏览器「在线失败 + 已落库/已删除」复验归部署侧 | Architect（豁免） | 已锁定（#2674 D9 / #2703 D6 / #2733 D6 / #2998 / #3319 D6 先例 + Issue「真实浏览器复验归部署侧」）；静态断言不得替代部署侧复验 |
| D7 | 分账比对只比较提交中**已给出**的字段；全缺 → `false`（保守）；比例按 `1e-6` 容差；`id`/`tenant_id`/时间戳不参与 | Architect | 已锁定（F7）；改为「不限容差精确相等」→ 回 Architect（浮点 JSON 往返可能不等） |
| D8 | 「已执行」按成功收口：删除 → 30 秒 toast + 刷新列表（详情即该商户时回列表）；分账 → toast + `openSettlement` 重新读取。**不**做自动前置跳转 | Architect | 已锁定（F11 #2489 D9 + #3319 D8）；若要持久提示 + 自动跳转 → 回 Architect |
| D9 | 「结果未知」才挂页面级持久提示 `Alert`（`data-testid="merchant-operation-outcome"`）+ 恢复按钮（删除「刷新列表核对」/ 分账「重新读取分账配置」）；恢复按钮由用户点击 | Architect | 已锁定（#3319 同形态 + F11 仅覆盖「已解决」态）；删掉 `data-testid` 或恢复按钮 → REJECT |
| D10 | **不改** `frontend-pc/src/utils/createOutcome.js`、`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`、`catchGuardWiring-2700.test.mjs`、`createOutcomeWiring-3319.test.mjs`、`createOutcome-3319.test.mjs`；只 import `isAmbiguousCreateFailure` | Architect | 已锁定（#3319 Rev 2 冻结面 + 本单无翻转断言，§2.8）；需要改这些文件 → 回 Architect 说明为何不能复用 |
| D11 | 同页 `resp.code !== 20000` 仍恰 **2 处**，新增核对逻辑用 `isBusinessSuccess(response)` 判成功码 | Architect | 已锁定（F9 守卫）；新增第 3 处字面量 → `WIRING_SUCCESS_PREDICATE` 判红 → REJECT |
| D12 | 回归集 = 显式 4 个既有文件（§2.6），不跑 `frontend-pc/tests/*.test.mjs` 全量批次 | Architect | 已锁定（存量红差集 + `E_LOCAL_FULL_SUITE` 边界，与 #3319 D12 同口径）；改成全量批次 → 回 Architect 并给基线差集 |
| D13 | `handleDelete` / `saveSettlement` 的既有失败文案表达式（`error?.message` / `resp.message` / `conflictText`）逐字保留，仅在其外包装核对；不顺手改文案口径 | Architect | 已锁定（#2700 覆盖站点范围 + 本单不变量只讲「结果核对」）；若要收敛 ASCII 文案 → 另立 Issue |
| D14 | 部署侧真浏览器「在线失败 + 已落库/已删除」复验由部署侧承担，不作为本单证据行（不写 RISK 行，避免把部署侧待办伪装成 N/A） | Architect | 已锁定（Issue「真实浏览器复验归部署侧」+ D6） |
| D15 | 本单无被翻转的既有断言（§2.8）；`AGENTS.md` §「语义变更：必须翻转旧断言」的清单为空 | Architect | 已锁定（不改变成功判定与创建失败落点）；若实施中发现必须翻转 → 回 Architect 补 `plan_delta` |
| D16 | `WARN:CHECK_UNKNOWN_TAG followup`：`followup` 标签未在 `prompts/checks/index.tsv` 注册，本单按「同页失败分支结果核对」任务类型实现，不引入额外检查模块；被丢弃模块记 `SKIP:CHECK_NOT_SELECTED <module>` | Architect | 已锁定（selector 输出原文见抬头）；若 Owner 要求注册该标签 → 另立 Issue |

## Out of Scope

- 后端删除原子性 / 分账写入事务 / 幂等键（`DELETE /api/merchants/:id` 级联解绑中途失败、`PUT /api/admin/merchant/:id/settlement` 5xx 残留）：另立后端 Issue。
- 真实浏览器「在线失败 + 已落库/已删除」复验（断网/断连 + 真库）：部署侧（D14）。
- `handleDelete` / `saveSettlement` 的失败**文案**口径（`error?.message` 直出等）：D13 明确保留，收敛另立 Issue。
- 同页 `handleSubmit` / `reportSubmitFailure` / `createOutcome.js` 的任何改动（#3319 冻结面，D10）。
- 删除/分账的**成功判定**（`resp.code !== 20000` 两处）：#2841 D5 明确保留，本单只加失败分支核对。
- 分账页面的字段校验规则、按钮文案（`保存分账配置`）、Tab 结构。
- 列表端点新增 `status`/`name` 过滤参数（本单依赖「软删行仍在列表」客户端核对）：需改后端契约 → 另立 Issue。
- 运行 `frontend-pc/tests/*.test.mjs` 全量批次或与 `origin/develop` 的全量基线 diff（D12）。
- 修改 `scripts/verify-3319.sh` / `verify-2841.sh` / `verify-2700.sh` 等他单 runner。

## Dependencies

- 前置：无
- 下游：无


### Workload

- Size: L
- Basis: 6 个实现/文档文件（1 个新纯函数模块、1 个页面接线、2 个 `node --test` 用例文件、1 个证据 runner、1 份核心文档段落）+ 3 条证据行；零 migration、零后端、零新端点、零新依赖（`>5 files` 按 S/M/L rubric 归 L）
- Confidence: high

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 删除商户 / 保存分账配置请求失败时，页面只提示「删除商户失败」「保存失败」；若请求其实已到达服务端（响应在传输中断丢失，或 5xx 在落库后发生），用户会重复删除（得到 40400「商户不存在」）或反复保存，且没有任何「结果未知，请核对」的反馈与恢复入口 |
| trigger | PC `/merchants` 详情点「删除」、`分账配置` Tab 点「保存分账配置」，在传输层中断/断网/5xx 时；或删除/保存已生效但响应丢失后重试 |
| root cause | 失败分支把「请求失败」直接等同于「未执行」：`handleDelete` / `saveSettlement` 既不核对服务端实际结果，也不提供可见结果与恢复路径；`createOutcome.js` 的判定口径只服务创建路径，删除/分账分支从未接入 |
| test blind spot | `frontend-pc` 无渲染测试运行器（F12）；#3319 只钉住创建路径的核对与接线（`createOutcome-3319` / `createOutcomeWiring-3319`），#2841 只钉住同一页的**成功**判定与 `catch` 出口——从未有守卫断言「删除/分账的失败分支必须核对结果」，因此该缺口在 #3319 R2 只能被计划自述为 same-class path 而无法被任何用例判红 |
| same-class paths | 同页 `handleDelete`（本单修复）/ `saveSettlement`（本单修复）；创建路径已由 #3319 修复（`reportSubmitFailure`）；后端非原子残留（另立 Issue）；其它页面的 catch 文案口径归 #2700/#2609（D13 不动） |
| fix layer | PC 前端展示/交互层：新增纯函数判定（`operationOutcome.js`，复用 `isAmbiguousCreateFailure`）+ 删除/分账两条失败路径接线（核对 → 已执行 toast+刷新 / 结果未知持久提示+恢复按钮）+ 4 个既有守卫回归；`DELETE/GET /api/merchants/:id`、`GET/PUT /api/admin/merchant/:id/settlement` 契约零改动 |
| red-green | 红：`origin/develop` 的 `handleDelete` / `saveSettlement` 失败分支无 `reconcileDelete(` / `reconcileSettlement(` / 无 `data-testid="merchant-operation-outcome"` / 无「重新读取分账配置」；负例 A/B/C 必须判红。绿：R1 覆盖删除四态 + 分账比对 + 提示优先级 12 组用例；R2 九条接线判据 + 三个负例 + 4 个既有守卫退出码 0；R3 构建与 ESLint 通过 |
| prevention | 新增页面失败分支时，模板必须给出「核对 → 判定 → 恢复路径」三步；`node --test` 结构守卫必须同时钉住「核对调用」「已执行后刷新/重读」「结果未知持久提示 + 恢复按钮」与「成功判定未回退」；`WIRING_OLD_FORM_RED` / `WIRING_APPLIED_NO_REFRESH_RED` / `WIRING_UNKNOWN_NO_RECOVERY_RED` 三条负例保证判据可证伪，防止后续只加 util 不接线 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3330.sh r1` | `docs/evidence/3330/R1-operation-outcome.txt` | `UNIT_CASES=12`、`UNIT_DELETE_APPLIED=1`、`UNIT_DELETE_NOT_APPLIED=1`、`UNIT_DELETE_404=1`、`UNIT_DELETE_CORRUPT=1`、`UNIT_SETTLEMENT_MATCH=1`、`UNIT_SETTLEMENT_MISMATCH=1`、`UNIT_SETTLEMENT_RATIO_TOL=1`、`UNIT_SETTLEMENT_EMPTY=1`、`UNIT_NOTICE_APPLIED=1`、`UNIT_NOTICE_UNKNOWN=1`、`UNIT_NOTICE_FAILED_KEEPS=1`、`UNIT_NOTICE_NO_ARGS=1` | `UNIT_CASES=12`、`UNIT_DELETE_APPLIED=1`、`UNIT_DELETE_CORRUPT=1`、`UNIT_SETTLEMENT_RATIO_TOL=1`、`UNIT_NOTICE_UNKNOWN=1` | 把 `classifyDeleteProbe` 改成「只认 HTTP 404、不认 `status='inactive'`」→ `UNIT_DELETE_APPLIED` 变 0；把 `settlementConfigMatches` 的容差改为精确相等（`1e-9` 差判不等）→ `UNIT_SETTLEMENT_RATIO_TOL` 变 0；把 `createOperationNotice` 的 unknown 分支改成保留原失败文案 → `UNIT_NOTICE_UNKNOWN` 变 0；把 `classifyDeleteProbe` 对 `null` 抛错 → `UNIT_DELETE_CORRUPT` 变 0 且该用例报错 | dev |
| R2 | `bash scripts/verify-3330.sh r2` | `docs/evidence/3330/R2-wiring.txt` | `WIRING_DELETE_PROBE=1`、`WIRING_DELETE_NOTICE=1`、`WIRING_DELETE_APPLIED_REFRESH=1`、`WIRING_DELETE_UNKNOWN_RECOVERY=1`、`WIRING_SETTLEMENT_PROBE=1`、`WIRING_SETTLEMENT_NOTICE=1`、`WIRING_SETTLEMENT_APPLIED_RELOAD=1`、`WIRING_SETTLEMENT_UNKNOWN_RECOVERY=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1`、`WIRING_APPLIED_NO_REFRESH_RED=1`、`WIRING_UNKNOWN_NO_RECOVERY_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_3319_WIRING_EXIT=0`、`REGRESSION_3319_UNIT_EXIT=0`、`REGRESSION_2841_CONFLICT_KEPT=1` | `WIRING_DELETE_PROBE=1`、`WIRING_DELETE_APPLIED_REFRESH=1`、`WIRING_SETTLEMENT_APPLIED_RELOAD=1`、`WIRING_SUCCESS_PREDICATE=1`、`WIRING_OLD_FORM_RED=1`、`WIRING_APPLIED_NO_REFRESH_RED=1`、`WIRING_UNKNOWN_NO_RECOVERY_RED=1`、`REGRESSION_2841_EXIT=0`、`REGRESSION_2700_EXIT=0`、`REGRESSION_3319_WIRING_EXIT=0`、`REGRESSION_3319_UNIT_EXIT=0` | 删掉 `data-testid="merchant-operation-outcome"` 或恢复按钮 → `WIRING_DELETE_UNKNOWN_RECOVERY` / `WIRING_SETTLEMENT_UNKNOWN_RECOVERY` 变 0；applied 分支去掉 `await fetchMerchants()` → `WIRING_DELETE_APPLIED_REFRESH` 变 0；applied 分支去掉 `openSettlement(` → `WIRING_SETTLEMENT_APPLIED_RELOAD` 变 0；在新核对代码里写第 3 处 `resp.code !== 20000` → `WIRING_SUCCESS_PREDICATE` 变 0（同时 `REGRESSION_2841_EXIT` 非 0）；用旧形态片段求值 → `WIRING_OLD_FORM_RED` 必须为 1（判据恒真则变 0） | dev |
| R3 | `bash scripts/verify-3330.sh r3` | `docs/evidence/3330/R3-build-lint.txt` | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | `BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_FILES=2` | 任一文件引入未定义标识符（如漏 import `DELETE_APPLIED_NOTICE`）→ `ESLINT_NO_UNDEF` 非 0；`vite build` 失败（如 import 路径写错）→ `BUILD_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3330/R1-operation-outcome.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3330/R2-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3330/R3-build-lint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `frontend-pc/src/utils/operationOutcome.js`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/operationOutcome-3330.test.mjs`
- `frontend-pc/tests/operationOutcomeWiring-3330.test.mjs`
- `scripts/verify-3330.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/3330/R1-operation-outcome.txt`
- `docs/evidence/3330/R2-wiring.txt`
- `docs/evidence/3330/R3-build-lint.txt`
- `docs/evidence/3330/evidence.json`
- `docs/evidence/3330/pre-ready-3330.json`
- `docs/evidence/3330/plan.md`

*Model: DeepSeek V4.1 Flash 1017*

