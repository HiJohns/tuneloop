## Accepted Plan — #3005 40310 调用点改为可关闭对话框（Checkout H5+weapp / Payment H5+weapp）（Rev 2）

Tags: bug, code:frontend, code:cross-platform
[Core Update Required]

> **Rev 2 来源**：Round 1 审计 REJECT（Bug 1/2 文档冲突、Bug 3 证据串味、Bug 4 同语义双实现）+ `/fixreview` 的
> `Investigation Packet（root_cause: plan_gap）`。本轮只做**计划增量**，不改代码、不改文档：把这些缺口写进
> 冻结合同（`### Files` / Verification Matrix / Evidence Contract / Decision Lock），由 `/fixreview` 按新合同执行。
>
> **Rev 1 已验收部分保持不变**：4 个 `40310` 调用点（H5 单件/批量、weapp 单件/批量）已收敛到
> `handleIdentityGate*`，先暂存 → 可关闭对话框 → `data.reasons` 分流；2 个 Payment 落点已删除强制核身跳转；
> 代码主体无功能缺陷（Round 1 审计已复核可达性：`services/api.js` 对 `40310` **抛**结构化错误，调用点
> `catch` 分支可达，测试用 403 打桩走同一 throw 路径）。

### 0. Rev 2 增量（plan_delta 兑现表）

| # | Round 1 发现 | Rev 2 处置 | 落地位置 |
|---|---|---|---|
| 1 | Bug 1 核心文档仍写被翻转的旧行为（`docs/spec/features.md:18`、`docs/spec/ui/ui.md:803`、`:1650`） | 两文件进 `### Files`；新增 `## Core Update` 章节定格「删旧口径 / 写 target_semantics」；新增 **R6 doc-guard** 行（机器断言旧串为 0、新串存在） | §2 B8/B9、§4 R6、§5 R6、§13 |
| 2 | Bug 2 `ui.md §2.6.2a-1` 缺 3 条新交互语义 | 在 `## Core Update` 中给出**逐字**待写文案（先暂存 / reasons 分流 / 暂存失败不得声称已暂存 / 会员费落点），R6 按小节块断言 | §13 |
| 3 | Bug 3 `verify-3005.sh` 的 R1/R2 产物跨行串味（`R1` 含 `R2_OK=0`） | 改 token 落盘口径（只落本行前缀），四份产物在 fix commit 后**重新生成** | §2 B10、§5 R1/R2 |
| 4 | Bug 4 `cachePendingOrder()` H5/weapp 两份逐字实现 | 新增 `frontend-mobile/src/utils/pendingOrderCache.js` 单一 owner，两端 Checkout 改 import；新增 **R7 dedup-guard** 行 | §2 B7、§4 R7 |
| 5 | 观察项：基线红 `checkout-duplicate-address-2979` 无归属 | 已另立 Follow-up **#3031**（`status:todo`，既有红，本单不修）；`## Out of Scope` 登记 | §10 |
| 6 | Rev 1 D2 与「损坏输入规则 2」/R3 token 自相矛盾（未知 reasons 去向） | D2 改写为**未知/缺失 → 编辑资料**（保守），与 R3 `TARGET_UNKNOWN_IDPHOTO` 及实现一致 | §9 D2 |
| 7 | 口径权威未标注 | Decision Lock 新增 `historical_baseline` / `target_semantics` 权威行 | §9 D9/D10 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. `40310` 结构化原因 = `backend/handlers/identity_gate.go`（`data.reasons ∈ {no_id_photo, not_verified}`，只读，本单不改）；
  2. 暂存端点 = `POST /api/user/pending-orders`（既有 #2041 流程，`scripts/api-endpoint-check.sh --extract` 可见注册）；
  3. 续提单入口 = `resumePending` / `?resume_pending=<id>`（既有，不改）；
  4. 对话框能力 = `frontend-mobile/src/platform` 的 `dialog.confirm`（可取消）；
  5. 文档口径 = Owner 2026-12-04 裁定（`#3004`：「强制实名 = 不能下单，不是不能浏览」；`#3006`：「注册/rebind 完成后**不**强制进核身页」）+ 本单 D4（会员费支付后回首页）。
- **Rev 2 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `grep -c "支付完成后进入核身页" docs/spec/features.md` = 1（旧口径仍在 → 必须被本单改掉）；
  2. `grep -c "强制闭环" docs/spec/ui/ui.md` = 1、`grep -c "注册后强制核身闭环" docs/spec/ui/ui.md` = 1（悬空小节引用）；
  3. `grep -c "订单已为您暂存，完成实名认证后可继续提交" docs/spec/ui/ui.md` = 1（旧顺序/旧语义）；
  4. `grep -c "先暂存" docs/spec/ui/ui.md` = 0、`grep -c "data.reasons" docs/spec/ui/ui.md` = 0（新语义尚未写入）；
  5. `git grep -c "async function cachePendingOrder" -- frontend-mobile/src` 命中 2 处（H5 + weapp 各一）；
  6. `grep -c "resp.code === 40310" frontend-mobile/src/pages/Checkout.jsx` 与 weapp 同（Rev 1 已改写为 `handleIdentityGate*`，此条**期望为 0**，非 2）。
- **损坏输入拒绝规则**：
  1. 暂存失败（`POST /api/user/pending-orders` 非 2xx）→ 对话框文案**不得**声称「已为您暂存」（改「暂存失败，请稍后重试」）；
  2. `data.reasons` 缺失 / 未知 → 目标 = 编辑资料（先补证件照），**不得**默认跳核身页；
  3. 用户关闭对话框（取消）→ **零导航**，页面与已填内容、暂存订单全保留；
  4. 文档改写若把旧口径保留为「仍有效规则」→ 视为未完成（旧串必须为 0，见 R6）。
- **工具盲区（登记）**：
  1. Payment 页体量大（微信支付 JSAPI/SDK），jsdom 渲染成本高 → 落点用**纯函数真值表 + 源码守卫**（D6）；
  2. Checkout 批量路径需 cart fixtures（复用 `fixtures.js`）；
  3. 真实支付（会员费/租金）与真机弹窗归部署侧（D8），不作为合同行；
  4. `verify-3005.sh` 为 shell 脚本，无单测基建 → 其自身正确性由**产物内容断言**（R1/R2/R6/R7 的 token 精确性）反向守护。

### 2. 变更点（逐文件，Rev 2 全量）

**B1. `frontend-mobile/src/utils/identityGate.js`（Rev 1 已存在，保持纯函数）**
`IDENTITY_PATHS` / `identityGateTarget(reasons)` / `identityGateMessage(backendMessage, cached)` / `postMembershipLanding(isMiniProgram)`。
**Rev 2 约束**：本文件**不得**引入 `services/api`、`platform`、`fetch` 等副作用依赖（R7 `IDENTITY_GATE_PURE=1`），保证 `node --test` 可脱离平台层运行。

**B2/B3. `frontend-mobile/src/pages/Checkout.jsx`（单件 + 批量）与 `frontend-mobile/src/pages-weapp/Checkout.jsx`（单件 + 批量）**
`40310` 一律走 `handleIdentityGate`（H5）/ `handleIdentityGateWeapp`（weapp）：先 `cachePendingOrder(body)` 暂存 → `dialog.confirm(identityGateMessage(resp.message, cached) + '，是否前往完成实名认证？')` → 确认才导航，目标 = `identityGateTarget(resp.data.reasons)`；取消零导航。**Rev 2 改动**：删除两处本地 `async function cachePendingOrder`，改为 `import { cachePendingOrder } from '../utils/pendingOrderCache'`（行为逐字不变）。

**B4. `frontend-mobile/src/pages/Payment.jsx:395` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:365`（Rev 1 已改，保持不变）**
membership 成功 → `dialog.toast('会员费已支付，可稍后完成实名认证')` + `postMembershipLanding(...)`；`post_auth_redirect` 回跳逻辑不动。

**B5. `frontend-mobile/src/utils/identityGate.test.mjs`（Rev 1 已存在，保持不变）**
真值表：5 组 reasons + cached 两态 + 两端落点，输出 `R3_*` token。

**B6. `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（Rev 1 已存在，保持不变）**
H5 / weapp 两组真实 `render()`：暂存顺序、取消零导航、reasons 分流、暂存失败文案诚实。

**B7. 新增 `frontend-mobile/src/utils/pendingOrderCache.js`（Rev 2 新增，单一 owner）**

```js
// #3005：40310 调用点的暂存动作（H5 `pages/*` 与 weapp `pages-weapp/*` 共用一份实现）。
import { apiFetch } from '../services/api'
import { env } from '../platform'

export async function cachePendingOrder(body) {
  try {
    const resp = await apiFetch(`${env.apiBaseUrl}/user/pending-orders`, {
      method: 'POST',
      body: JSON.stringify({ payload: body }),
    })
    return !!resp && (resp.ok || resp.status === 200)
  } catch {
    return false
  }
}
```

**B8. `docs/spec/features.md:18`（Rev 2 新增，核心文档）**
「支付完成后进入核身页」→「支付完成后回首页并提示「可稍后完成实名认证」（**不**强制进入核身页，见 `docs/spec/ui/ui.md` §2.6.2a-1）」。

**B9. `docs/spec/ui/ui.md`（Rev 2 新增，核心文档）** —— 三处：
1. `:803`（§2.6.2 注册流程第 4 步）：删除「支付完成后跳转核身页（**强制闭环**，见 §2.6.2a「注册后强制核身闭环」）」→「支付完成后回首页并提示「可稍后完成实名认证」（不强制进入核身页，见 §2.6.2a-1）」；
2. `:1650`（§2.21.1 三处交互第 2 条）：旧「确认弹窗「订单已为您暂存，完成实名认证后可继续提交」→ 写入待提交订单 → 跳 `/profile/edit`」→ 新「命中 `40310` → **先暂存**（`POST /api/user/pending-orders`）→ 可关闭对话框（文案由真实暂存结果派生）→ 用户确认后按 `data.reasons` 分流，取消则零导航」；
3. `§2.6.2a-1`（`:896` 起）新增「**下单/支付拦截口径（#3005）**」小节，逐字包含 §13 给出的四条（先暂存 / `data.reasons` 分流 / 暂存失败不得声称「已为您暂存」 / 取消不导航 + 会员费支付后回首页）。

**B10. `scripts/verify-3005.sh`（Rev 2 修改）**
1. R1/R2 产物按 mode 过滤 token（`grep -E "^(${PREFIX}|R${IDX})_"`），消除跨行串味；
2. 新增 `r6`（doc-guard）与 `r7`（dedup-guard）两个 mode，产物分别落 `docs/evidence/3005/R6-doc-guard.txt`、`docs/evidence/3005/R7-dedup-guard.txt`；
3. 四份既有产物（R1–R4）与新增两份在 **fix commit 之后**重新生成（provenance `dirty=false`）。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 暂存只在「去实名」时才发生 | Rev 1 已翻转 | **保持**（先暂存再询问） | §0 第 1-4 条 |
| F2 | `40310` 一律跳 `profile/edit` | Rev 1 已翻转 | **保持**（按 `reasons` 分流；未知 → 编辑资料） | §9 D2 |
| F3 | 会员费成功后强制进核身页 | Rev 1 已翻转 | **保持**（回首页 + 可稍后认证） | §9 D4 |
| F4 | `dialog.confirm` 两按钮（取消=留在原页） | 现状 | **保持** | 需求「可关闭对话框」 |
| F5 | 成功下单 → 信用评测页跳转（#2352） | 现状 | **保持** | 不改成功路径 |
| F6 | `resume_pending` 续提流程（#2041） | 现状 | **保持**（暂存 payload 结构不变） | 不改续提 |
| F7 | `services/api.js` 40310 全局 redirect | #3004 已移除 | **不在本单** | 子任务边界 |
| F8 | 文档写「支付后强制闭环 / 跳核身页」 | 旧口径仍在文档里 | **翻转**（文档改 target_semantics，旧串清零） | Round 1 Bug 1 |
| F9 | `cachePendingOrder` 两端各一份实现 | 现状 | **翻转**为单一 owner | Round 1 Bug 4 |
| F10 | 证据产物含跨行 token（`R2_OK=0` 混进 R1） | 现状 | **翻转**（按行过滤） | Round 1 Bug 3 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 Checkout：先暂存再询问；取消零导航；确认按 reasons 分流；暂存失败文案诚实 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx` | `bash scripts/verify-3005.sh r1` | `reasons=['not_verified']` / `['no_id_photo']`；暂存 200 / 500 两种 | H5（jsdom 真实 render） | `H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1`，产物**不含** `WEAPP_`/`R2_` token | R1 |
| R2 weapp Checkout：同上，导航目标为 `pages-weapp/*` | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx` | `bash scripts/verify-3005.sh r2` | 同上（`__envState.miniProgram=true`） | weapp（jsdom 真实 render） | `WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1`，产物**不含** `H5_`/`R1_` token | R2 |
| R3 纯决策模块真值表：导航目标 / 文案真伪 / 会员落点 | `frontend-mobile/src/utils/identityGate.js`、`frontend-mobile/src/utils/identityGate.test.mjs` | `bash scripts/verify-3005.sh r3` | 5 组 reasons + cached 两态 + 两端落点 | Node（纯函数） | `TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1` | R3 |
| R4 支付落点不再引用核身页（H5 + weapp），会员成功仍落到首页 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx` | `bash scripts/verify-3005.sh r4` | 修后源码 | H5 + weapp（源码守卫） | `PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1` | R4 |
| R5 pre-ready 门禁 | `docs/evidence/3005/pre-ready-3005.json` | `pre-ready-check` 全参数命令见合同 R5 | 修后 HEAD 干净树 + 已 push `origin/issue-3005` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R5 |
| R6 核心文档与 as-built 一致（旧口径清零、新口径写入 §2.6.2a-1 小节块） | `docs/spec/features.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3005.sh r6` | 修后文档 | 仓库（doc-guard，static） | `FEATURES_OLD_PAY_FACE=0`、`FEATURES_NEW_LANDING=1`、`UI_FORCED_LOOP=0`、`UI_DANGLING_REF=0`、`UI_OLD_40310_ORDER=0`、`UI_GATE_REF=1`、`UI_GATE_CACHE_FIRST=1`、`UI_GATE_REASONS=1`、`UI_GATE_CLOSABLE=1`、`UI_GATE_HONEST=1`、`UI_PAYMENT_LANDING=1`、`R6_OK=1` | R6 |
| R7 暂存动作单一 owner（两端不再各写一份）+ 决策模块保持纯函数 | `frontend-mobile/src/utils/pendingOrderCache.js`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/identityGate.js` | `bash scripts/verify-3005.sh r7` | 修后源码 | 仓库（static） | `PENDING_CACHE_DEFS=0`、`PENDING_CACHE_SHARED_REFS=2`、`IDENTITY_GATE_PURE=1`、`R7_OK=1` | R7 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3005.sh r1` | `docs/evidence/3005/R1-h5-checkout.txt` | exit 0；首行 provenance；含 `H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1`；**不含** `WEAPP_` 与 `R2_`；末行 `# RESULT=PASS` | 6 个 token 全为期望值 | 暂存发生在对话框之后、取消后仍导航、reasons 未分流、暂存失败仍称「已暂存」、产物混入 R2 token → 失败 | dev |
| R2 | `bash scripts/verify-3005.sh r2` | `docs/evidence/3005/R2-weapp-checkout.txt` | exit 0；含 `WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1`；**不含** `H5_` 与 `R1_`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | weapp 侧未同步、产物混入 R1 token → 失败 | dev |
| R3 | `bash scripts/verify-3005.sh r3` | `docs/evidence/3005/R3-identity-gate.txt` | exit 0；含 `TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 8 个 token 全为期望值 | 未知 reasons 跳核身、未暂存却称「已暂存」、落点仍为核身页 → 失败 | dev |
| R4 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` | exit 0；含 `PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1`；末行 `# RESULT=PASS` | 3 个 token 全为期望值 | 任一 Payment 文件仍引用核身页、会员成功后未落首页 → 失败 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3005 --summary-file docs/evidence/3005/work-summary.md --changed-files docs/evidence/3005/changed-files.txt --evidence-file docs/evidence/3005/evidence.json --report docs/evidence/3005/pre-ready-3005.json` | `docs/evidence/3005/pre-ready-3005.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL → 失败 | dev |
| R6 | `bash scripts/verify-3005.sh r6` | `docs/evidence/3005/R6-doc-guard.txt` | exit 0；含 `FEATURES_OLD_PAY_FACE=0`、`FEATURES_NEW_LANDING=1`、`UI_FORCED_LOOP=0`、`UI_DANGLING_REF=0`、`UI_OLD_40310_ORDER=0`、`UI_GATE_REF=1`、`UI_GATE_CACHE_FIRST=1`、`UI_GATE_REASONS=1`、`UI_GATE_CLOSABLE=1`、`UI_GATE_HONEST=1`、`UI_PAYMENT_LANDING=1`、`R6_OK=1`；末行 `# RESULT=PASS` | 12 个 token 全为期望值 | 旧口径仍留在 features/ui、§2.6.2a-1 缺三句之一、只改文档不改实现导致两源不一致 → 失败 | dev |
| R7 | `bash scripts/verify-3005.sh r7` | `docs/evidence/3005/R7-dedup-guard.txt` | exit 0；含 `PENDING_CACHE_DEFS=0`、`PENDING_CACHE_SHARED_REFS=2`、`IDENTITY_GATE_PURE=1`、`R7_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | 任一 Checkout 仍自带 `cachePendingOrder` 定义、只有一端 import 共享模块、决策模块引入副作用依赖 → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 下单响应 `40310` + `reasons` 两种；`POST /api/user/pending-orders` 200 / 500 两种；`dialog.confirm` 返回 false / true | `npx vitest run --config vitest.config.js scripts/page-smoke/identity-gate-3005.test.jsx`（H5 分组，包装于 `verify-3005.sh r1`） | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 | 同上 + `__envState.miniProgram=true` | 同一用例文件 weapp 分组（`verify-3005.sh r2`） | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 | `identityGateTarget` 5 组输入；`identityGateMessage` 两态；`postMembershipLanding` 两端 | `node --test frontend-mobile/src/utils/identityGate.test.mjs`（包装于 `verify-3005.sh r3`） | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 | 修后两个 Payment 文件源码 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 | 修后 HEAD（干净树、已 push `origin/issue-3005`） | `pre-ready-check.sh` | `docs/evidence/3005/pre-ready-3005.json` |
| R6 | 修后 `docs/spec/features.md` + `docs/spec/ui/ui.md`（§2.6.2a-1 小节块） | `bash scripts/verify-3005.sh r6` | `docs/evidence/3005/R6-doc-guard.txt` |
| R7 | 修后 4 个源码文件（2 Checkout + 共享模块 + 决策模块） | `bash scripts/verify-3005.sh r7` | `docs/evidence/3005/R7-dedup-guard.txt` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 一致（P14）。
- **自检结论**：每份文本产物末行 `# RESULT=PASS` 且 `<RN>_OK=1`。
- **R1/R2**：调用顺序断言用 fetch 打桩的调用序列（`pending-orders` 索引 < 对话框索引）；取消后导航 spy 调用数为 0；`reasons` 分流与两端目标逐一命中；产物 token **按行隔离**（跨行 token 视为缺陷）。
- **R3**：真值表逐值相等；`identityGateMessage(false)` 不含子串「已为您暂存」（诚实性唯一判据）。
- **R4**：`grep -c "face-verify"` 在两个 Payment 文件均为 0；`postMembershipLanding` 被两个文件引用。
- **R6**：`§2.6.2a-1` 小节块（`awk` 截取到下一个 `#####`/`####`）必须同时含「先暂存」「`data.reasons`」「可关闭对话框」「不得声称「已为您暂存」」「会员费支付成功后」；全文件旧串 `支付完成后进入核身页` / `强制闭环` / `注册后强制核身闭环` / `订单已为您暂存，完成实名认证后可继续提交` 计数均为 0；`§2.6.2a-1` 交叉引用存在（`UI_GATE_REF=1`）。
- **R7**：两个 Checkout 文件中 `async function cachePendingOrder` 出现次数和为 0；`utils/pendingOrderCache` 被 2 个文件 import；`identityGate.js` 不含 `apiFetch` / `services/api` / `platform` 引用。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3005/R1-h5-checkout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3005/R2-weapp-checkout.txt` | 同上 |
| `docs/evidence/3005/R3-identity-gate.txt` | 同上 |
| `docs/evidence/3005/R4-payment-landing.txt` | 同上 |
| `docs/evidence/3005/R6-doc-guard.txt` | 同上 |
| `docs/evidence/3005/R7-dedup-guard.txt` | 同上 |
| `docs/evidence/3005/pre-ready-3005.json` | gate JSON（`provenance.build/commit/dirty`） |

- `docs/evidence/3005/evidence.json`：`schema_version=1`、`issue=3005`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render()` H5 Checkout + fetch 打桩 + 导航 spy |
| R2 | render | jsdom 真实 `render()` weapp Checkout（`Taro.navigateTo` spy） |
| R3 | unit | `node --test` 纯决策模块真值表 |
| R4 | static | Payment 源码守卫（UI static exemption，Owner 豁免见 D6） |
| R5 | gate | pre-ready 门禁 JSON |
| R6 | static | 核心文档 doc-guard（旧串清零 + 新串/小节块断言；UI static exemption 同 D6） |
| R7 | static | 暂存实现单一 owner + 决策模块纯度守卫（UI static exemption 同 D6） |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 暂存**先于**询问；暂存失败时文案不得声称「已暂存」（诚实性判据 `MSG_UNCACHED_NO_CLAIM`） | 本计划锁定（Rev 1 起） |
| D2 | 导航目标按 `data.reasons` 分流：`no_id_photo` → 编辑资料；`not_verified` → 核身页；**`reasons` 缺失或未知 → 编辑资料**（保守，不默认跳核身页） | `identity_gate.go:21-45` + 损坏输入规则 2 + R3 `TARGET_UNKNOWN_IDPHOTO`（Rev 2 修正 Rev 1 D2 的自相矛盾） |
| D3 | 对话框形态保持 `dialog.confirm`（可取消）；取消后**零导航**、输入保留 | 需求「可关闭」 |
| D4 | 会员费支付成功 → 回首页 + toast「可稍后完成实名认证」，不再进核身页 | Owner 2026-12-04 口径（与 #3006 注册落地一致） |
| D5 | 不改后端、不改 `services/api.js`、不改核身页、不改上传链路 | 子任务边界（#3004/#3006/#3007） |
| D6 | R4/R6/R7 证据 = 源码/文档守卫，**UI static exemption（Owner 豁免）**，沿用 #2674 D9 / #2703 D6 / #2733 D6；R1/R2 必须有真实 render | Architect / Owner |
| D7 | 真机/预生产支付与弹窗复验归部署侧 `[Ops-Followup of #3005]`（`waitForConfirm`，无 `status:*`） | Architect / ops |
| D8 | 全量 page-smoke / `build:weapp` 交批次 gate #2450；行级只跑两个定向文件 | #2651 |
| D9 | **口径权威（historical_baseline vs target_semantics）**：`historical_baseline` = 修前「支付后强制闭环 `ui.md:803` / `features.md:18` 支付后进核身页 / `ui.md:1650` 弹窗后写单并跳 profile/edit / 会员费后强制核身」；`target_semantics` = 「先暂存 → 可关闭对话框 → reasons 分流（未知→编辑资料）→ 会员费后回首页」 | 本计划锁定；文档必须改写为 target_semantics，旧串清零（R6） |
| D10 | `40310` 的生产可达形态 = `services/api.js` 抛结构化错误（`err.code` / `err.data.reasons`），调用点 `catch` 分支处理；测试用 HTTP 403 打桩走同一 throw 路径。返回码形态（`resp.code`）仅作兼容，不作为验收判据 | Round 1 可达性复核 |
| D11 | `cachePendingOrder` 的 owner = `frontend-mobile/src/utils/pendingOrderCache.js`；`identityGate.js` 保持纯函数（可 `node --test`） | Round 1 Bug 4 |
| D12 | 证据产物按行隔离 token（R1 只落 `H5_*`/`R1_OK`，R2 只落 `WEAPP_*`/`R2_OK`） | Round 1 Bug 3 |
| D13 | 基线红 `checkout-duplicate-address-2979` 属**既有红**，另立 **#3031**，本单不修、不改其断言 | Round 1 观察项 |

### 10. Out of Scope

- 不改 `frontend-mobile/src/services/api.js` 的 `40310` 拦截（#3004）。
- 不改 `pages/FaceVerify.jsx` 与 `ProfileComplete.jsx`（#3006）。
- 不改上传链路与 `IdPhotoUploader`（#3007）。
- 不改后端 `identity_gate.go`、`face_capture.go`；不新增端点、不改 `pending-orders` payload 结构。
- 不改成功下单/信用评测跳转（#2352）与 `resume_pending` 续提（#2041）语义。
- 不修基线红 `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`（既有红，另立 **#3031**，排除在本单范围外）。
- 不改 `docs/blog.md` 的历史记录（其时序日志，不是核心文档）。
- 不跑全量 `npm run smoke` / `npm run build:weapp`（归批次 gate #2450）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 用户点「取消」后订单没了，回来要重填 | `40310` 且用户不想立刻实名 | 暂存写在「确定」分支内 | 无「取消后仍暂存」断言 | 4 处调用点 | 调用点 | R1/R2 `*_CANCEL_NO_NAV` + 暂存先于对话 | D1 + 顺序断言 |
| 文案撒谎（「已暂存」但实际没有） | 暂存失败 | 文案硬编码 | 无「文案与实际一致」断言 | 4 处 | 纯函数 | R3 `MSG_UNCACHED_NO_CLAIM=1` | 文案由 `cached` 派生 |
| 只需人脸的顾客被送去传照片 | `reasons=['not_verified']` | 目标写死 `profile/edit` | 无 reasons 分流断言 | H5/weapp | 纯函数 | R3 真值表 | D2 |
| 未知 reasons 被送去核身页（与拒绝规则冲突） | `reasons` 缺失/未知 | Rev 1 计划 D2 与损坏输入规则 2 自相矛盾 | 无「未知 reasons」负例 | 4 处 | 纯函数 | R3 `TARGET_UNKNOWN_IDPHOTO=1` | D2（Rev 2 修正） |
| 只改 H5 忘改 weapp 副本 | 两端独立文件 | 无跨端对等断言 | 无双端矩阵 | Checkout/Payment 两套 | 调用点 | R1 + R2 双行 | 计划双端行 |
| 会员支付后被强制拉进核身页 | membership 支付成功 | 把「需实名」误解为「必须现在进页面」 | 无落点断言 | `ProfileComplete`（#3006） | 调用点 | R4 `PAYMENT_FACE_VERIFY_HITS=0` | D4 + 源码守卫 |
| 取消后表单被清空 | `setSubmitting(false)` 之外的副作用 | 无「输入保留」断言 | 无 render 断言 | 批量/单件路径 | 调用点 | R1 `H5_CANCEL_NO_NAV=1` | render 用例断言字段值 |
| 依赖未合入导致分支不可达却「测试全绿」 | #3004 未合入 | api 层先 redirect | 无「调用点可达性」断言 | 全部 40310 调用点 | 依赖 | 依赖说明 + 基线复核 | `## Dependencies` + HOLD |
| 真机弹窗与 jsdom 不一致 | 只跑 jsdom | 证据层级 | 无部署侧回评 | 全部 Dialog | 部署侧 | D7 Ops-Followup | 收口建 waitForConfirm |
| 代码已翻转但核心文档仍写旧行为 | 文档未随实现同步 | 计划 Files 未含核心文档，审计前无人比对 as-built | 无「文档—实现一致」断言 | `features.md` / `ui.md` 三处 | 文档 | R6 `FEATURES_OLD_PAY_FACE=0` + `UI_FORCED_LOOP=0` | 文档进 Files + R6 doc-guard |
| 同一语义在两端各写一份实现（漂移） | 复制粘贴 | 无共享 owner | 无双实现等值断言 | `cachePendingOrder` | 工具层 | R7 `PENDING_CACHE_DEFS=0` | D11 + R7 |
| 证据产物跨行串味（R1 里出现 `R2_OK=0`） | token 过滤用了并集前缀 | 产物生成脚本口径过宽 | 无「产物只含本行 token」断言 | R1/R2 | 证据脚本 | R1/R2 负例「产物混入他行 token → 失败」 | D12 + 按行过滤 |
| 基线既有红被误判为本单回归（或反之） | 相邻用例巡检 | 无基线对照记录 | 无基线 commit 对照 | 全部 page-smoke | 流程 | 本单在 Fix 父提交 `0e2c2e6da` 上对照 | #3031 归属 + Out of Scope |

### 12. Files（变更文件清单）

- `frontend-mobile/src/utils/identityGate.js`（Rev 1 新增：40310 导航/文案/落点唯一决策；Rev 2 保持纯函数）
- `frontend-mobile/src/utils/identityGate.test.mjs`（Rev 1 新增：真值表）
- `frontend-mobile/src/utils/pendingOrderCache.js`（Rev 2 新增：暂存动作单一 owner）
- `frontend-mobile/src/pages/Checkout.jsx`（单件 + 批量 40310 分支；Rev 2 改 import 共享暂存）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（同上，weapp 目标；Rev 2 改 import 共享暂存）
- `frontend-mobile/src/pages/Payment.jsx`（membership 成功落点改为首页 + toast）
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`（同上）
- `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（H5 + weapp render 用例）
- `scripts/verify-3005.sh`（证据生成器：r1–r4 + Rev 2 的 r6/r7，R1/R2 token 按行过滤）
- `docs/spec/features.md`（Rev 2 核心文档：[Core Update] 支付后落点口径）
- `docs/spec/ui/ui.md`（Rev 2 核心文档：[Core Update] :803 / :1650 / §2.6.2a-1）
- `docs/evidence/3005/R1-h5-checkout.txt`
- `docs/evidence/3005/R2-weapp-checkout.txt`
- `docs/evidence/3005/R3-identity-gate.txt`
- `docs/evidence/3005/R4-payment-landing.txt`
- `docs/evidence/3005/R6-doc-guard.txt`
- `docs/evidence/3005/R7-dedup-guard.txt`
- `docs/evidence/3005/pre-ready-3005.json`
- `docs/evidence/3005/evidence.json`
- `docs/evidence/3005/plan.md`（Rev 2 计划快照，`plan-source.sh --issue 3005 --fresh` 刷新）
- `docs/evidence/3005/work-summary.md`
- `docs/evidence/3005/changed-files.txt`

### 13. Core Update（核心文档变更，Rev 2）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/features.md`（§1 注册与登录 · 实名核身与证件审核，`:18`） | 「支付完成后进入核身页」 | 改为「支付完成后回首页并提示「可稍后完成实名认证」（**不**强制进入核身页，见 `docs/spec/ui/ui.md` §2.6.2a-1）」 | Owner 口径（#3004 「强制实名 = 不能下单，不是不能浏览」+ #3006 注册落地不强制核身）+ 本单 D4；旧句与本单实现相反 |
| `docs/spec/ui/ui.md`（§2.6.2 注册流程第 4 步，`:803`） | 「支付完成后跳转核身页（**强制闭环**，见 §2.6.2a「注册后强制核身闭环」）」 | 改为「支付完成后回首页并提示「可稍后完成实名认证」（不强制进入核身页，见 §2.6.2a-1）」 | 同上；且 `§2.6.2a「注册后强制核身闭环」` 小节名已不存在（悬空引用） |
| `docs/spec/ui/ui.md`（§2.21.1 三处交互第 2 条，`:1650`） | 「命中 `40310` → 确认弹窗「订单已为您暂存，完成实名认证后可继续提交」→ 写入待提交订单 → 跳 `/profile/edit`」 | 改为「命中 `40310` → **先暂存**（`POST /api/user/pending-orders`）→ 可关闭对话框（文案由真实暂存结果派生，暂存失败时不得声称「已为您暂存」）→ 用户确认后按 `data.reasons` 分流（`no_id_photo` → 编辑资料；`not_verified` → 核身页；缺失/未知 → 编辑资料），取消则零导航」 | 顺序（先写后弹）、目标（按 reasons 分流）、必跳语义（取消零导航）三项均已被本单翻转 |
| `docs/spec/ui/ui.md`（`§2.6.2a-1`，`:896` 起） | 仅一句「调用点口径见 #3005」 | 新增「**下单/支付拦截口径（#3005）**」小节，四条逐字：①「**先暂存，再询问**：命中 `40310` 时先 `POST /api/user/pending-orders` 暂存本次 payload，再弹**可关闭对话框**」；②「**按 `data.reasons` 分流**：`no_id_photo` → 编辑资料；`not_verified` → 核身页；缺失或未知 → **编辑资料**（保守）」；③「**文案必须与事实一致**：暂存失败时**不得声称「已为您暂存」**，提示「暂存失败，请稍后重试」」；④「**取消不导航**：用户关闭对话框后停留当前页、表单与暂存订单保留；**会员费支付成功后**回首页并提示「可稍后完成实名认证」」 | Round 1 Bug 2：新增可观察语义必须有文档条目，且与 R3 真值表/实现一致 |

### Dependencies

- #3004

### 14. Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: M
- Basis: 4 个调用点文件 + 2 个新增纯模块（决策/暂存）+ 1 个新增 render 用例 + 1 个证据脚本（r1–r4 + r6/r7）+ 2 个核心文档 + 7 条证据行；无后端、无 migration、无端点变更
- Confidence: high（4 处分支与后端 reasons 静态可证；文档改写目标串与旧串计数已逐条核对；Checkout render 有 #2979 先例）

*Model: DeepSeek V4.1 Flash 1017*

