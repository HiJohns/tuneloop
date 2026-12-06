## Accepted Plan (Rev 1) — #3072 [Core Update Required]：信用评测通过后不再显示「请在…前完成评测与支付，超时订单将自动取消」

Tags: enhancement, code:frontend, code:cross-platform, doc

Issue: #3072 — [UX] 信用评测通过后仍显示「请在…前完成评测与支付，超时订单将自动取消」
Checks-Index: v1

> **Architect 裁定摘要（只读核对 `origin/develop` @ `cfe05b838`）**
>
> 1. **Issue 的根因判断成立**：`frontend-mobile/src/pages/CreditAssessment.jsx:245` 的提示条件只有 `credit?.payment_deadline`，与 `credit_state` 完全解耦；`GET /api/orders/:id/credit-status` 的 `payment_deadline` 在建单时就写入（`backend/handlers/user_rental.go:806` / `:1760`），且支付成功后**从不清空**（全仓仅 `payscore_handler.go:62` 读取、`order.go:1495` 透出），因此 `approved` / `rejected` / `expired` / 已支付/已取消订单都会继续展示「请…前完成信用评测与支付，超时订单将自动取消」——对已通过的顾客是纯误导（看起来还要评测，且订单要取消）。
> 2. **修法只用「单一判定」**：判定收敛到 `frontend-mobile/src/utils/creditFlow.mjs` 的纯函数（`CREDIT_STATE` 已在该模块，页面禁止再写第二份状态门槛），页面只消费布尔值决定是否渲染提示条。判定输入全部来自现有 `credit-status` 响应字段（`credit_state` / `requires_assessment` / `payment_deadline` / `order_status`），**不新增后端字段、不改接口契约**。
> 3. **口径取「隐藏」而非「中性文案」**：Issue 允许两种做法（隐藏 / 改成「评测已通过，可继续支付」）。本计划取隐藏：`approved` 页已有绿色「评测通过」状态行 + 「返回继续支付」主按钮（`CreditAssessment.jsx:298-304`），再加一条中性横幅是重复信息；且「隐藏」能用一条负向断言钉死（页面不得出现「超时订单将自动取消」）。不新增用户可见文案 = 零 i18n 变更。
> 4. **文档口径必须同批翻转（否则下次实现会复现）**：`docs/cases/lease.md:1060` 目前写「**评测页必须显示订单截止时间**……并提示「超时订单自动取消」」（无条件），`docs/spec/ui/ui.md` §8.3（`:4035-4044`）是页面契约但未写提示可见性。两处同批补「仅待评测/未发起时显示」+「approved/rejected/expired 不显示」。
> 5. **证据形态**：R1 = 纯函数表驱动（`node --test`，10 条 fixture + 旧条件红样例）；R2/R3 = jsdom 真实 `render(` 评测页（pending 正向 / settled 四态负向，含 `approved` 仍保留「返回继续支付」出口）；R4 = 文档口径静态断言。weapp 侧为同一 `pages/CreditAssessment.jsx`（`pages-weapp/credit-assessment/index.tsx` 只是薄壳），本次只**移除**一段提示条、不新增任何控件，故不新增 weapp 产物构建行（`build:weapp` 由批次门禁 #2450 承担）。

### 0. 现状判定（逐条，`origin/develop` @ `cfe05b838`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/CreditAssessment.jsx:245` | `{credit?.payment_deadline && (<View …amber…>)}`：只看截止时间，不看评测状态 | **本单主缺陷**（approved 后仍提示「请完成评测」） |
| 2 | `frontend-mobile/src/pages/CreditAssessment.jsx:53` | `deadlineLabel = pendingOrderHint(credit?.payment_deadline, nowTick)`：文案格式化与详情页共用 | 保持（文案不改，只改**是否渲染**） |
| 3 | `frontend-mobile/src/utils/pendingOrder.mjs:20-30` | `pendingOrderHint()` 返回「请在 HH:MM（约 N 分钟）前完成信用评测与支付，超时订单将自动取消」/「已超过支付截止时间…」 | 保持（纯文案函数，pending 态仍准确） |
| 4 | `frontend-mobile/src/utils/creditFlow.mjs:9-15` | `CREDIT_STATE` = `NONE('')` / `pending` / `approved` / `rejected` / `expired`；`isCreditSettled()` 已有 | 保持 + **新增**可见性判定（唯一 owner） |
| 5 | `frontend-mobile/src/pages/CreditAssessment.jsx:228-231` | `state = credit?.credit_state \|\| NONE`；`noAssessmentNeeded = gate.canPay && state !== APPROVED` | 保持（判定复用同一 `state` 口径） |
| 6 | `frontend-mobile/src/pages/CreditAssessment.jsx:291-295` | `requires_assessment=false` 时展示「本单无需信用评测，可直接支付」 | 保持；提示条必须**同时**对这类订单隐藏（否则两句自相矛盾） |
| 7 | `backend/handlers/payscore_handler.go:47-73` | `creditPayload` 已返回 `credit_state` / `requires_assessment` / `payment_deadline` / `order_status` | 保持（字段齐备，零后端改动） |
| 8 | `backend/handlers/user_rental.go:799`、`reserved_order_scheduler.go:60-95` | 建单 `status=reserved`；超时由调度器置 `cancelled` 并记录「支付超时自动取消」 | 保持（`order_status` 语义即「窗口是否仍然有效」） |
| 9 | `docs/spec/ui/ui.md` §8.3（`:4035-4044`） | 页面契约（金额 / 无需评测终态 / 失败出口 / pending 不得「返回继续支付」），**无**截止提示可见性 | **新增**一条（Core Update） |
| 10 | `docs/cases/lease.md:1060` | 「评测页必须显示订单截止时间……并提示「超时订单自动取消」」（无条件） | **翻转**为「仍需评测时显示」（用例口径同步） |
| 11 | `frontend-mobile/scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx` | 已有真实 `render(` 评测页的夹具手法（fetch 桩 + `waitFor` + token 输出） | 复用其手法，不新建平台桩 |
| 12 | `docs/cases/h5-weapp-differences.md` | H5 与 weapp 共用同一 `pages/CreditAssessment.jsx`（薄壳差异仅 `PageShell`） | 保持（无新差异，无需登记） |

**结论**：本单 = 提示可见性单一判定 + 页面条件收紧 + 规格/用例口径同步；不改后端、不改文案、不改 pending 正向路径、不新增控件。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 判定输入：`GET /api/orders/:id/credit-status` 响应（`backend/handlers/payscore_handler.go:47-73`，路由注册 `backend/main.go:814`）——字段 `credit_state` / `requires_assessment` / `payment_deadline` / `order_status`；
  2. 状态枚举权威：`frontend-mobile/src/utils/creditFlow.mjs:9-15`（`CREDIT_STATE`）与 `backend/services` 的 `CreditState*`（终态 = approved / rejected / expired）；
  3. 订单生命周期权威：`backend/models/models.go:158-172`（`reserved` → `paid` → … → `cancelled` / `expired`），`reserved_order_scheduler.go:60-95`（超时才取消）；
  4. 规格权威：`docs/spec/ui/ui.md` §8.3（页面契约）、`docs/cases/lease.md` §提交即建单（`:1056-1062`）；
  5. 文案权威：`frontend-mobile/src/utils/pendingOrder.mjs:8,20-30`（文案不改）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c '{credit?.payment_deadline && (' frontend-mobile/src/pages/CreditAssessment.jsx` = 1（修前：只看截止时间）；
  2. `grep -c 'shouldShowPaymentDeadlineHint' frontend-mobile/src/utils/creditFlow.mjs` = 0（修前：无判定函数）；
  3. `grep -c 'shouldShowPaymentDeadlineHint' frontend-mobile/src/pages/CreditAssessment.jsx` = 0（修前：页面未消费判定）；
  4. `test -f frontend-mobile/scripts/page-smoke/credit-assessment-deadline-3072.test.jsx` = 不存在（修前：无该页提示可见性用例）；
  5. `grep -c '评测页必须显示订单截止时间' docs/cases/lease.md` = 1（修前：用例文档无条件要求显示）。
- **损坏输入拒绝规则（纯函数必须稳健，不抛错）**
  1. `paymentDeadline` 为 `null` / `undefined` / `''` → 返回 `false`（无截止时间就没有倒计时）；
  2. `creditState` 为 `undefined` / `''` / `null` → 归一为 `CREDIT_STATE.NONE`（未发起评测，**应当**提示）；
  3. `creditState` 为未知串（脏数据，如 `'weird'`）→ 返回 `false`（fail-closed：宁可不提示，不得误报倒计时）；
  4. `requiresAssessment` 缺省（`undefined`）→ 视为需要评测（与页面既有 `current.requires_assessment !== false` 口径一致）；显式 `false` → 返回 `false`；
  5. `orderStatus` 缺省（老后端/老缓存）→ 视为窗口有效（`''`），只用状态门槛；显式非 `reserved` → 返回 `false`。
- **工具盲区（登记）**
  1. jsdom 渲染不是真机：本单只改「是否渲染一段已有提示条」，不新增控件/手势/原生能力，真机差异风险接近零；真机回执不在本单（见 Out of Scope）；
  2. `node --test` 输出行会被测试运行器加 `# ` 前缀：runner 采集 token 时必须允许 `^# ` 前缀（沿用 #3056 的 `read_token` 手法）；
  3. vitest 用例中 `process.stdout.write` 可能被 reporter 缩进：`contract-tokens.sh` 的 token 匹配允许任意非字母数字前缀，故安全；
  4. `npm run build:weapp` 需 Node 22 且耗时数分钟 → 本单不跑（`build:weapp` 由批次门禁 #2450 承担，D6）；
  5. `payment_deadline` 支付后不清空是**后端既有行为**，本单不修（改用前端可见性判定收口），清空属数据语义变更，另立 Issue（Out of Scope）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 评测页截止提示的渲染条件 | `payment_deadline` 非空即渲染（与状态无关） | **翻转**为「仍需评测且订单仍在支付窗口」才渲染 | §0 第 1/8 条、Issue 期望 |
| F2 | `pending` / 未发起时的提示 | 显示倒计时 + 「超时订单自动取消」 | **保持**（逐字不变） | `docs/cases/lease.md:1060`、#2352 F1 |
| F3 | `approved` 页的出口 | 绿色「评测通过」+「返回继续支付」 | **保持**（本次只移除横幅，不动按钮） | `CreditAssessment.jsx:298-304` |
| F4 | `rejected` / `expired` 页的既有提示与出口 | 红色未通过说明 / 「评测已过期，请重新评测」+ 拉起按钮 | **保持**（仅移除倒计时横幅） | `CreditAssessment.jsx:285-289`、`creditFlow.mjs` `creditGate` |
| F5 | `requires_assessment=false`（历史非 payscore 零押金单） | 「本单无需信用评测，可直接支付」 | **保持**，且不得同时出现「请完成评测」倒计时 | #2980 |
| F6 | `credit-status` 响应字段与后端语义 | 4 个字段齐备 | **保持**（零后端改动） | §0 第 7 条 |
| F7 | 提示文案（`pendingOrderHint`） | 两段中文文案 | **保持**（逐字，不改文案） | §0 第 3 条 |
| F8 | 详情页「待支付」提示（`pages/Detail.jsx:541`、`pages-weapp/Detail.jsx:518`） | 本人 `reserved` 单显示倒计时 + 继续支付入口 | **保持**（该处语义是「订单待支付」，倒计时真实有效，不属本单缺陷） | Out of Scope |

- **被翻转的既有断言：无。** 核对 `grep -rn "payment_deadline\|超时订单" frontend-mobile/scripts/page-smoke/ frontend-mobile/src/utils/*.test.mjs`：
  仅 `credit-assessment-polling-2407.test.jsx:29` 与 `credit-assessment-zero-deposit-2980.test.jsx:48` 两处夹具把 `payment_deadline` 置为 `null`（因此修前也不会显示提示条），
  **没有任何既有用例断言「提示条必须显示」**。本单新增的 R3 才是第一条针对该提示条的负向断言（approved/rejected/expired/no-assessment 均不得出现倒计时）。

### 3. 变更点（逐文件，含验证方式）

**B1. `frontend-mobile/src/utils/creditFlow.mjs` —— 新增唯一判定（纯函数）**

```js
// #3072：评测页「支付截止」提示的可见性（唯一判定，页面只消费）。
//
// 背景：credit-status 的 payment_deadline 在建单时写入，支付成功后并不清空，
// 因此只看 payment_deadline 会把「已通过/已驳回/已过期」的订单继续提示成
// 「请…前完成信用评测与支付，超时订单将自动取消」——对已通过的顾客是误导。
export const DEADLINE_HINT_STATES = [CREDIT_STATE.NONE, CREDIT_STATE.PENDING]

export function shouldShowPaymentDeadlineHint({
  creditState,
  requiresAssessment,
  paymentDeadline,
  orderStatus,
} = {}) {
  if (!paymentDeadline) return false
  if (requiresAssessment === false) return false
  const state = creditState || CREDIT_STATE.NONE
  if (!DEADLINE_HINT_STATES.includes(state)) return false
  // 只在「支付窗口仍然有效」的订单上提示：老后端/老缓存缺 order_status 时按有效处理。
  if (orderStatus && orderStatus !== 'reserved') return false
  return true
}
```

- 未知状态串（脏数据）自然落 `false`（不在 `DEADLINE_HINT_STATES` 内，fail-closed）；
- **禁止**在页面内再写第二份状态判断（如 `state === PENDING || !state`）——单一判定原则。

**B2. `frontend-mobile/src/pages/CreditAssessment.jsx` —— 消费判定**

1. import 追加 `shouldShowPaymentDeadlineHint`（`creditFlow` 既有 import 列表内，`:10-16`）。
2. `state` 计算之后（`:228` 附近）新增：

```jsx
// #3072：仅在「仍需评测且支付窗口有效」时提示截止时间（approved/rejected/expired
// 与 requires_assessment=false 一律不显示，避免误以为还要评测/订单将取消）。
const showDeadlineHint = shouldShowPaymentDeadlineHint({
  creditState: state,
  requiresAssessment: credit?.requires_assessment,
  paymentDeadline: credit?.payment_deadline,
  orderStatus: credit?.order_status,
})
```

3. 提示条条件（`:245`）改为 `{showDeadlineHint && (`，**内部 JSX 与文案逐字不变**。

- 验证：R1（纯函数 10 条 fixture）、R2（pending 仍显示）、R3（settled 四态均不显示 + approved 仍可返回支付）。

**B3. `docs/spec/ui/ui.md` §8.3（`:4035-4044`）—— Core Update**

在「`pending` 且未 `approved` 时**不得**展示「返回继续支付」」之后追加：

> - **支付截止提示的可见性**（#3072）：仅「仍需评测且订单仍在支付窗口」（`credit_state` 为 `pending` 或未发起，且 `order_status=reserved`）时展示
>   「请在 HH:MM（约 N 分钟）前完成信用评测与支付，超时订单将自动取消」；`credit_state=approved` / `rejected` / `expired`
>   与 `requires_assessment=false` 时**不得**再出现该倒计时（`approved` 只保留「评测通过」状态行 + 「返回继续支付」主按钮），
>   因为 `payment_deadline` 在支付成功后并不清空。

**B4. `docs/cases/lease.md:1060` —— 用例口径同步**

原：`- **评测页必须显示订单截止时间**（…），并提示「超时订单自动取消」。`
改为：

> - **评测页在「仍需评测」时显示订单截止时间**（`GET /api/orders/:id/credit-status` 返回 `payment_deadline` / `order_status`），
>   并提示「超时订单自动取消」；`credit_state=approved` / `rejected` / `expired` 或 `requires_assessment=false` 时**不再显示该倒计时**
>   （`payment_deadline` 支付后不清空，继续显示会让顾客误以为还要评测且订单将取消，#3072）。

**B5. 测试与证据（新增 1 个测试文件 + 追加纯函数用例 + 1 个 runner）**

1. `frontend-mobile/src/utils/creditFlow.test.mjs`（追加，R1，`node --test` 表驱动 10 条）：

| # | `creditState` | `requiresAssessment` | `paymentDeadline` | `orderStatus` | 期望 | 说明 |
|---|---|---|---|---|---|---|
| 1 | `pending` | true | ISO | `reserved` | true | 主正向：评测进行中 |
| 2 | `''`（未发起） | true | ISO | `reserved` | true | 未发起仍需提示 |
| 3 | `undefined` | true | ISO | （缺省） | true | 缺省状态归一为 NONE |
| 4 | `approved` | true | ISO | `reserved` | false | **主缺陷**（Issue 负例） |
| 5 | `rejected` | true | ISO | `reserved` | false | Issue 负例 |
| 6 | `expired` | true | ISO | `reserved` | false | Issue 负例 |
| 7 | `approved` | true | ISO | `paid` | false | 已支付 |
| 8 | `pending` | true | ISO | `cancelled` | false | 已超时取消 |
| 9 | `pending` | true | `null` | `reserved` | false | 无截止时间 |
| 10 | `''` | false | ISO | `reserved` | false | 历史「无需评测」单 |

   断言：`HINT_FIXTURES=10`、`HINT_SHOW_OK=1`（1–3 全 true）、`HINT_HIDE_OK=1`（4–10 全 false）、
   `HINT_OLD_CONDITION_RED=1`（对第 4 条 approved fixture：修前条件 `Boolean(paymentDeadline)` 为 true、新判定为 false，
   两者不同即证明该断言对「只看截止时间」的旧实现有鉴别力，不是恒真）。
2. `frontend-mobile/scripts/page-smoke/credit-assessment-deadline-3072.test.jsx`（新增，R2/R3，jsdom 真实 `render(`）：
   - 夹具沿用 #2980 手法：`globalThis.fetch` 桩 + `window.history.replaceState` + `MemoryRouter`；
     `payment_deadline = now + 10min`（**必须非空**，否则修前也不会显示，测试没有鉴别力）；
     `order_status='reserved'`、`requires_assessment=true`、`risk_amount_cents=100000`、`service_order_no='s-3072'`；
   - `pending` 用例（R2）：页面出现「超时订单将自动取消」；
   - `settled/approved`（R3）：页面**不出现**「超时订单将自动取消」与「前完成信用评测与支付」，但**仍出现**「评测通过」+「返回继续支付」；
   - `settled/rejected`（R3）：不出现倒计时；
   - `settled/expired`（R3）：不出现倒计时（`POST /api/orders/:id/credit-assessment` 允许补建，桩返回同一 expired 载荷）；
   - `settled/no-assessment`（R3）：`requires_assessment=false` + `credit_state=''` → 不出现倒计时，仍显示「本单无需信用评测」；
   - 每个用例先 `process.stdout.write('TOKEN=值')` 再断言（失败时 token 仍可见，红样例可判读）。
3. `scripts/verify-3072.sh`（新增 runner，`source scripts/verify-lib.sh`，末行 `verify_lib_finish 3072`）：
   - `r1` → `node --test frontend-mobile/src/utils/creditFlow.test.mjs`（Node 22，`VERIFY_TOKEN_FILE` 镜像）；
   - `r2` → `vitest run --config vitest.config.js scripts/page-smoke/credit-assessment-deadline-3072.test.jsx -t 'pending/'` + 页面源码原生 HTML 标签探针；
   - `r3` → 同一测试文件 `-t 'settled/'`；
   - `r4` → `docs/spec/ui/ui.md` 与 `docs/cases/lease.md` 口径断言；
   - 重命令（`node` / `vitest`）经 `scripts/heavy-run.sh --scope host`；缺 `node_modules` 或 Node 22 显式判红（不得 skip 过绿）；
   - 生成顺序 `r1→r2→r3→r4` 后再跑一遍 `r1→r4`，使每条 artifact 内的对账块（`VERIFY_HIT/MISS/MISMATCH`）全为 PASS（#3065 同法）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 支付截止提示可见性的唯一判定（10 条 fixture：3 显示 / 7 隐藏） | `frontend-mobile/src/utils/creditFlow.mjs`、`frontend-mobile/src/utils/creditFlow.test.mjs` | `bash scripts/verify-3072.sh r1` | 修后 HEAD；`node --test` 表驱动 | 仓库（纯函数，零渲染） | `HINT_FIXTURES=10`、`HINT_SHOW_OK=1`、`HINT_HIDE_OK=1`、`HINT_OLD_CONDITION_RED=1`、`HINT_NODE_EXIT=0` | R1（`docs/evidence/3072/R1-hint-helper.txt`） |
| R2 `pending` 时截止提示仍显示（正向不回归），且提示条只用 Taro 组件（无原生 HTML 标签） | `frontend-mobile/src/pages/CreditAssessment.jsx`、`frontend-mobile/scripts/page-smoke/credit-assessment-deadline-3072.test.jsx` | `bash scripts/verify-3072.sh r2` | `credit_state=pending` + `payment_deadline=now+10min` + `order_status=reserved`；jsdom 真实 `render(` + `@testing-library` | H5/weapp 共用页面 | `HINT_PENDING_BANNER=1`、`HINT_PENDING_CANCEL_TEXT=1`、`HINT_PAGE_RAW_HTML_TAGS=0`、`HINT_RENDER_PENDING_EXIT=0` | R2（`docs/evidence/3072/R2-render-pending.txt`） |
| R3 `approved` / `rejected` / `expired` / `requires_assessment=false` 一律不显示倒计时（Issue 负例），approved 仍保留「返回继续支付」出口 | `frontend-mobile/src/pages/CreditAssessment.jsx`、`frontend-mobile/scripts/page-smoke/credit-assessment-deadline-3072.test.jsx` | `bash scripts/verify-3072.sh r3` | 四个 settled fixture，`payment_deadline` 均非空（修前会显示）；jsdom 真实 `render(` + `screen` | H5/weapp 共用页面 | `HINT_APPROVED_BANNER=0`、`HINT_APPROVED_CANCEL_TEXT=0`、`HINT_APPROVED_PAY_CTA=1`、`HINT_REJECTED_BANNER=0`、`HINT_EXPIRED_BANNER=0`、`HINT_NOASSESS_BANNER=0`、`HINT_RENDER_SETTLED_EXIT=0` | R3（`docs/evidence/3072/R3-render-settled.txt`） |
| R4 规格与用例口径：提示仅在仍需评测时显示，终态不得出现倒计时 | `docs/spec/ui/ui.md`、`docs/cases/lease.md` | `bash scripts/verify-3072.sh r4` | 修后文档 | 文档 | `DOC_UI_HINT_CONDITION=1`、`DOC_UI_HINT_NEGATIVE=1`、`DOC_CASES_HINT_STATE=1` | R4（`docs/evidence/3072/R4-docs.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3072.sh r1 > docs/evidence/3072/R1-hint-helper.txt` | `docs/evidence/3072/R1-hint-helper.txt` | exit 0；首行 provenance；含 `HINT_FIXTURES=10`、`HINT_SHOW_OK=1`、`HINT_HIDE_OK=1`、`HINT_OLD_CONDITION_RED=1`、`HINT_NODE_EXIT=0`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 判定退回「只看 payment_deadline」，approved 被判可显示时 `HINT_HIDE_OK` 变 0；漏掉 `requires_assessment=false` 分支时 `HINT_HIDE_OK` 变 0；fixture 被删/跳过时 `HINT_FIXTURES` 小于 10；`node --test` 失败时 `HINT_NODE_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3072.sh r2 > docs/evidence/3072/R2-render-pending.txt` | `docs/evidence/3072/R2-render-pending.txt` | exit 0；首行 provenance；含 `HINT_PENDING_BANNER=1`、`HINT_PENDING_CANCEL_TEXT=1`、`HINT_PAGE_RAW_HTML_TAGS=0`、`HINT_RENDER_PENDING_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 把提示条整体删掉（pending 也不再提示）时 `HINT_PENDING_BANNER` 变 0；提示条改用原生 `div` 时 `HINT_PAGE_RAW_HTML_TAGS` 变 1；vitest 用例失败时 `HINT_RENDER_PENDING_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3072.sh r3 > docs/evidence/3072/R3-render-settled.txt` | `docs/evidence/3072/R3-render-settled.txt` | exit 0；首行 provenance；含 `HINT_APPROVED_BANNER=0`、`HINT_APPROVED_CANCEL_TEXT=0`、`HINT_APPROVED_PAY_CTA=1`、`HINT_REJECTED_BANNER=0`、`HINT_EXPIRED_BANNER=0`、`HINT_NOASSESS_BANNER=0`、`HINT_RENDER_SETTLED_EXIT=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 沿用修前条件 `credit?.payment_deadline &&` 时 approved 仍显示倒计时，`HINT_APPROVED_BANNER` 变 1；把「返回继续支付」一并隐藏时 `HINT_APPROVED_PAY_CTA` 变 0；rejected/expired 仍提示时对应 token 变 1；vitest 失败时 `HINT_RENDER_SETTLED_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3072.sh r4 > docs/evidence/3072/R4-docs.txt` | `docs/evidence/3072/R4-docs.txt` | exit 0；首行 provenance；含 `DOC_UI_HINT_CONDITION=1`、`DOC_UI_HINT_NEGATIVE=1`、`DOC_CASES_HINT_STATE=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | `ui.md` 未写可见性条件时 `DOC_UI_HINT_CONDITION` 变 0；`ui.md` 未写终态禁止时 `DOC_UI_HINT_NEGATIVE` 变 0；`lease.md` 仍无条件要求显示截止时间时 `DOC_CASES_HINT_STATE` 变 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | §3 B5.1 的 10 条 `(creditState, requiresAssessment, paymentDeadline, orderStatus)` | `node --test frontend-mobile/src/utils/creditFlow.test.mjs`（包装于 `scripts/verify-3072.sh r1`） | `docs/evidence/3072/R1-hint-helper.txt` | 10 条逐条等于期望；`HINT_OLD_CONDITION_RED=1` 证明修前条件在第 4 条会返回 true | 任一条错位 → 对应计数 token 变 0；fixture 少于 10 → `HINT_FIXTURES` 不匹配 |
| R2 | `credit_state=pending`、`service_order_no=s-3072`、`payment_deadline=now+10min`、`order_status=reserved`、`requires_assessment=true` | jsdom `render(` `CreditAssessment`（`/credit-assessment?order_id=o3072`）→ `waitFor` 首帧（`scripts/verify-3072.sh r2`） | `docs/evidence/3072/R2-render-pending.txt` | 页面文本含「超时订单将自动取消」与「前完成信用评测与支付」；页面源码中 `<div/span/img/button/input/textarea/p/select/a` 行数为 0 | 删除提示条 → `HINT_PENDING_BANNER` 变 0；用原生 HTML 写提示条 → `HINT_PAGE_RAW_HTML_TAGS` 变 1 |
| R3 | 四个 fixture：approved / rejected / expired / `requires_assessment=false`+`credit_state=''`，`payment_deadline` 均 = now+10min | 同上（`scripts/verify-3072.sh r3`） | `docs/evidence/3072/R3-render-settled.txt` | 四态页面文本均不含「超时订单将自动取消」「前完成信用评测与支付」；approved 仍含「评测通过」与「返回继续支付」；no-assessment 仍含「本单无需信用评测」 | 恢复修前条件 → approved 出现倒计时 → `HINT_APPROVED_BANNER` 变 1；出口被一并隐藏 → `HINT_APPROVED_PAY_CTA` 变 0 |
| R4 | 修后 `docs/spec/ui/ui.md` §8.3 + `docs/cases/lease.md`:1060 | `bash scripts/verify-3072.sh r4` | `docs/evidence/3072/R4-docs.txt` | `ui.md` 含「支付截止提示的可见性（#3072）」+ `pending` + `order_status=reserved`；含 `approved`/`rejected`/`expired` + 「不得」；`lease.md` 含「不再显示该倒计时」+ `#3072` | 文档删条件句 → `DOC_UI_HINT_CONDITION` 变 0；`lease.md` 保留无条件要求 → `DOC_CASES_HINT_STATE` 变 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3072`）；`dirty=true` 视为证据无效（须在 fix commit 后、干净树上重跑）。
- **对账**：token 的唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：UI 行为（pending 显示 / settled 不显示 / approved 出口保留）只由 R2/R3 的 jsdom `render(` 承担；R1 只证明判定表；R4 只证明文档口径。禁止用「构建通过」「文案在源码里」替代 R2/R3。
- **用户面语义**：R2/R3 断言对象是用户可见中文文案（「超时订单将自动取消」「评测通过」「返回继续支付」），不是 CSS 类名或 `data-testid`。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3072/R1-hint-helper.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3072/R2-render-pending.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3072/R3-render-settled.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3072/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3072/pre-ready-3072.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3072/evidence.json`：`schema_version=1`、`issue=3072`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `node --test` 纯函数表驱动（10 条 fixture + 旧条件红样例），脱离 DB/渲染 |
| R2 | render | jsdom 真实 `render(` 评测页 + `waitFor`，pending 正向 |
| R3 | render | 同一测试文件的四个 settled 夹具（approved / rejected / expired / no-assessment），`screen` 负向断言 |
| R4 | static | 文档口径静态断言（`ui.md` / `lease.md`），非 UI 行 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 提示可见性的**唯一 owner** = `frontend-mobile/src/utils/creditFlow.mjs::shouldShowPaymentDeadlineHint`；页面禁止内联第二份状态判断 | Architect：单一判定原则（instructions §1「唯一判定优先」） |
| D2 | 判定顺序固定：无 `paymentDeadline` → false；`requiresAssessment===false` → false；状态不在 `{NONE, PENDING}` → false；`orderStatus` 显式非 `reserved` → false；其余 true | Architect（未知状态 fail-closed） |
| D3 | `approved` / `rejected` / `expired` 取**隐藏**（不新增中性文案）：Issue 允许隐藏或中性文案两种；页面已有状态行 + 主按钮，再加中性横幅是重复信息，且隐藏可用负向断言钉死 | Issue 期望 + Architect |
| D4 | `pending` 文案与 `pendingOrderHint` **逐字保持**（不改文案、不动 i18n） | 最小变更原则 |
| D5 | 不改后端：不清空 `payment_deadline`、不新增 `credit-status` 字段、不改状态机 | §0 第 7/8 条；清空截止时间属数据语义变更，另立 Issue |
| D6 | 本单**不跑** `npm run build:weapp` 与全量 `npm run smoke` / `go test ./...`：只改「是否渲染既有提示条」，不新增控件/原生标签；weapp 与 H5 共用同一 `.jsx`（`pages-weapp/credit-assessment/index.tsx` 仅薄壳），产物由批次门禁 #2450 承担 | #2651 吞吐规则 |
| D7 | selector 输出 `WARN:CHECK_UNKNOWN_TAG enhancement`：该标签是 GitHub 默认分类标签，不映射任何检查模块，已在本条登记（未识别标签不得静默忽略） | `scripts/select-checks.sh` 输出 |
| D8 | R4 为 `evidence_type: static`（文档行，非 UI 行）；UI 行为断言必须由 R2/R3 的 `render(` 承担，禁止用文档/源码 grep 替代 | Architect |
| D9 | `historical_baseline` = 修前「`payment_deadline` 非空即显示倒计时」；`target_semantics` = 修后「仅仍需评测且支付窗口有效时显示」 | 本计划锁定（避免两套口径混用） |

### 11. Out of Scope

- 不改 `pendingOrderHint` 文案与 `payment_deadline` 的后端生命周期（支付成功后不清空属既有数据语义，另立 Issue）。
- 不改详情页「待支付」提示（`frontend-mobile/src/pages/Detail.jsx:541`、`frontend-mobile/src/pages-weapp/Detail.jsx:518`）：该处是本人 `reserved` 订单的支付倒计时，语义正确。
- 不为 `expired` / `rejected` 订单新增「剩余时间」或「重新评测倒计时」新文案（无需求，且会引入未审文案）。
- 不改 `creditGate` / `resolveCreditLaunch` / 拉起通道判定，不改评测页主按钮分支。
- 不改 `docs/cases/h5-weapp-differences.md`（本单未引入 H5/weapp 差异：同一 `.jsx`，薄壳不变）。
- 不跑 `npm run build:weapp` / 全量 `npm run smoke` / `go test ./...`（批次门禁 #2450，D6）。
- 不做真机验收（提示条可见性为纯渲染条件，无平台能力依赖；如需真机回执另立 `[Ops-Followup]`）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/utils/creditFlow.mjs`（新增 `shouldShowPaymentDeadlineHint` + `DEADLINE_HINT_STATES`）
- `frontend-mobile/src/pages/CreditAssessment.jsx`（消费判定，提示条条件改为 `showDeadlineHint`）
- `frontend-mobile/src/utils/creditFlow.test.mjs`（追加 R1 的 10 条表驱动用例与 token 输出）
- `frontend-mobile/scripts/page-smoke/credit-assessment-deadline-3072.test.jsx`（新增：R2 pending 正向 + R3 settled 四态负向）
- `scripts/verify-3072.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§8.3 新增支付截止提示可见性）
- `docs/cases/lease.md`（`:1060` 提示口径由无条件改为仍需评测时）
- `docs/evidence/3072/plan.md`（本计划存档）
- `docs/evidence/3072/R1-hint-helper.txt`
- `docs/evidence/3072/R2-render-pending.txt`
- `docs/evidence/3072/R3-render-settled.txt`
- `docs/evidence/3072/R4-docs.txt`
- `docs/evidence/3072/evidence.json`
- `docs/evidence/3072/changed-files.txt`
- `docs/evidence/3072/work-summary.md`
- `docs/evidence/3072/pre-ready-3072.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3072.sh r1`（纯函数表）/ `r2`（pending 渲染正向）/ `r3`（settled 四态负向）/ `r4`（文档口径）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3072 --summary-file docs/evidence/3072/work-summary.md --changed-files docs/evidence/3072/changed-files.txt --evidence-file docs/evidence/3072/evidence.json --report docs/evidence/3072/pre-ready-3072.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与 `npm run smoke` / `npm run build:weapp` 由 Gate-Board #2450 波次承担（D6）。

### Workload

- Size: M
- Basis: 2 个产品文件（纯函数判定 + 页面条件）+ 2 个测试文件（纯函数表 10 条 + jsdom 四态渲染）+ 1 个证据 runner + 2 份文档（1 份核心文档 Core Update）+ 4 条证据行；无后端、无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（缺陷可静态定位到单行条件；判定的四个输入字段均由现有 `credit-status` 返回；`payment_deadline` 支付后不清空已由代码路径确证）

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §8.3 信用评测页契约（`:4035-4044`） | 写了金额、`return_path`、无需评测终态、失败出口、pending 不得「返回继续支付」；**无**支付截止提示的可见性口径 | 新增一条「支付截止提示的可见性（#3072）」：仅「仍需评测且订单仍在支付窗口」（`credit_state` ∈ {未发起, `pending`} 且 `order_status=reserved`）时显示倒计时；`approved`/`rejected`/`expired` 与 `requires_assessment=false` 不得再出现（approved 只保留状态行 + 「返回继续支付」） | 页面契约缺该口径，导致实现只用 `payment_deadline` 判断、approved 后仍提示「请完成评测」，用户误以为订单将被取消 |
| `docs/cases/lease.md` §提交即建单与超时释放（`:1060`） | 「**评测页必须显示订单截止时间**……并提示「超时订单自动取消」」（无条件） | 改为「**评测页在「仍需评测」时显示订单截止时间**……」，并补：`approved`/`rejected`/`expired`/`requires_assessment=false` 时不再显示该倒计时（`payment_deadline` 支付后不清空） | 用例文档是流程行为契约，无条件要求会让下次实现继续在终态显示倒计时 |

*Model: DeepSeek V4.1 Flash 1017*

