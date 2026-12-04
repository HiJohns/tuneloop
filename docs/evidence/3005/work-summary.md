## Work Summary — #3005 40310 调用点改为可关闭对话框（Checkout H5+weapp / Payment H5+weapp）（Rev 2）

### 修改内容

**Rev 1（Round 1 已复核无功能缺陷，保持不变）**

| 文件 | 变更 |
|---|---|
| `frontend-mobile/src/utils/identityGate.js`（新增） | 40310 的唯一决策 owner：`identityGateTarget(reasons)`（`no_id_photo` → `/profile/edit`，`not_verified` → `/face-verify`，未知/缺失 → 补证件照）、`identityGateMessage(message, cached)`（文案由**真实暂存结果**派生）、`postMembershipLanding(isMiniProgram)`；保持纯函数（无 `apiFetch`/services/platform 依赖） |
| `frontend-mobile/src/pages/Checkout.jsx` | 单件 + 批量两处 40310：**先暂存**（`POST /api/user/pending-orders`）再弹可关闭 `dialog.confirm`；取消零导航；确认按 `reasons` 分流。`#3004` 之后 40310 由 api 层**抛结构化错误**（`err.code`/`err.data`），`catch` 分支同一收敛 |
| `frontend-mobile/src/pages-weapp/Checkout.jsx` | 同上，目标统一为完整 `/pages-weapp/<route>/index` |
| `frontend-mobile/src/pages/Payment.jsx` | membership 支付成功不再强制 `navigate('/face-verify')`；toast「会员费已支付，可稍后完成实名认证」+ 回首页（`postMembershipLanding(false)`） |
| `frontend-mobile/src/pages-weapp/payment/Payment.jsx` | 同上（`Taro.redirectTo` 核身页 → `exit(postMembershipLanding(true))`） |
| `frontend-mobile/src/utils/identityGate.test.mjs`（新增） | 纯函数真值表（`node --test`） |
| `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（新增） | H5 + weapp **jsdom 真实 render**：fetch 打桩 + `dialog.confirm` 受控 Promise + 导航探针 / `Taro.navigateTo` spy |

**Rev 2（本轮增量，对应 Accepted Plan Rev 2 §0 的 plan_delta 兑现表）**

| # | 文件 | 变更 |
|---|---|---|
| B7 | `frontend-mobile/src/utils/pendingOrderCache.js`（新增） | 暂存动作**单一 owner** `cachePendingOrder(body)`；H5 与 weapp 共用，两端不再各写一份（D11 / R7） |
| B2/B3 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx` | 删除各自本地 `async function cachePendingOrder`（行为逐字不变），改为 `import { cachePendingOrder } from '../utils/pendingOrderCache'` |
| B8 | `docs/spec/features.md:18` | 「支付完成后进入核身页」→「支付完成后回首页并提示「可稍后完成实名认证」（**不**强制进入核身页，见 §2.6.2a-1）」 |
| B9 | `docs/spec/ui/ui.md`（`:803`、`§2.6.2a-1`、`:1650`） | ① 注册第 4 步删「强制闭环 / 注册后强制核身闭环」悬空引用，改为回首页 + 可稍后认证；② `§2.6.2a-1` 新增「**下单/支付拦截口径（#3005）**」四条（先暂存 / `data.reasons` 分流 / 暂存失败不得声称「已为您暂存」/ 取消不导航 + 会员费后回首页），并把原「暂不认证（订单已为您暂存）」改为「可关闭的退出路径（暂存结果如实告知）」；③ `§2.21.1` 第 2 条改写为「先暂存 → 可关闭对话框 → reasons 分流 → 取消零导航」 |
| B10 | `scripts/verify-3005.sh` | R1/R2 产物**按行过滤** token（`^(H5_|R1_)` / `^(WEAPP_|R2_)`），并在检出他行 token 时输出 `TOKEN_LEAK` 且判红；新增 `r6`（doc-guard）/`r7`（dedup+purity guard）两个 mode |

- fix commit: `6ac7f6ef3`（Rev 2 增量，叠加在 Rev 1 的 `75ebee9f4` 之上）；evidence commit 见 `git log --grep 'docs(evidence): issue-3005'`。
- **Remote**：`remote: origin/issue-3005@<见下方 Pre-ready>; fix=6ac7f6ef3 pushed=yes; evidence=docs/evidence/3005 目录随 docs(evidence) commit 一并 push=yes`
- 验证层级：前端定向用例（2 个文件）+ 纯函数真值表 + 源码/文档守卫；**不跑**全量 `npm run smoke` / `build:weapp`（Gate Scope: local → 批次日 #2450）。

### 计划与实现的偏差

1. 计划 §2 片段写作 `} else if (resp.code === 40310) {`，但 `#3004` 后 api 层对 40310 **抛出** `Error`；实现同时兼容返回形态与异常形态，行为合同（先暂存 / 可关闭 / reasons 分流 / 文案诚实）与 R1–R4 断言未改。
2. 计划 Rev 1 D2 与「损坏输入规则 2 / R3 `TARGET_UNKNOWN_IDPHOTO`」冲突；按 Rev 2 D2 实现为**未知 reasons → `/profile/edit`**（保守）。
3. `identityGate.js` 注释里的 `services/api.js` 字面量会使 R7 的 `IDENTITY_GATE_PURE` 守卫误判为副作用依赖；改为「api 层（#3004）」措辞，语义不变（该守卫按计划口径对 `apiFetch|services/api|platform` 做零命中断言）。

### 红绿实证

- **R1/R2（修前 `0e2c2e6da` 的 4 个调用点）**：同一 render 用例文件 `4 failed`，`H5_*`/`WEAPP_*` 全 0、`R1_OK=0`、`R2_OK=0`（40310 分支不可达，只有通用「下单失败」弹窗）→ 修后 `R1_OK=1`、`R2_OK=1`。
- **R6（文档）修前取证**（`git show e3d17bbcd:...`）：`FEATURES_OLD_PAY_FACE=1`、`UI_FORCED_LOOP=1`、`UI_OLD_40310_ORDER=1`，`R6_OK=0` → 修后三者为 0、`R6_OK=1`。
- **R7（单一 owner）修前取证**：`PENDING_CACHE_DEFS=2`（两个 Checkout 各一份）、`utils/pendingOrderCache` 引用 0 → 修后 `PENDING_CACHE_DEFS=0`、`PENDING_CACHE_SHARED_REFS=2`、`IDENTITY_GATE_PURE=1`，`R7_OK=1`。
- **R1/R2 串味负例（Round 1 Bug 3）**：旧产物 `git show e3d17bbcd:docs/evidence/3005/R1-h5-checkout.txt` 在 R1 里同时含 `WEAPP_*` 与 `R2_OK=0`；Rev 2 按行过滤后 R1 只有 6 行 `H5_*`/`R1_OK`，R2 只有 5 行 `WEAPP_*`/`R2_OK`，脚本另有 `TOKEN_LEAK` 兜底判红。
- 相邻用例回归（Round 1 已核）：`checkout-address-save-2774` / `checkout-batch-total-2436` / `address-buttons-2432` 全绿；`checkout-duplicate-address-2979` 为**基线既有红**（另立 #3031，本单不改其断言）。

### Accepted Plan 对照（逐条，Rev 2 全量）

1. B1 `identityGate.js` 纯决策模块（目标/文案/落点；Rev 2 保持纯函数）→ 完成（R3 8 token + R7 `IDENTITY_GATE_PURE=1`）。
2. B2/B3 H5 + weapp Checkout 各 2 个 40310 分支：先暂存、可关闭、reasons 分流；Rev 2 改 import 共享暂存 → 完成（R1/R2/R7）。
3. B4 两个 Payment 落点去掉强制核身 + 会员成功回首页 → 完成（R4）。
4. B5 两个测试文件（`node --test` + vitest render）→ 完成。
5. B7 `utils/pendingOrderCache.js` 单一 owner → 完成（R7）。
6. B8/B9 两个核心文档（`features.md:18`、`ui.md:803` / `§2.6.2a-1` / `:1650`）→ 完成（R6）。
7. B10 `scripts/verify-3005.sh` r1–r4 + r6/r7 + 按行过滤 → 完成（R1/R2/R6/R7 产物）。

### Precondition 复核（计划 §1 Rev 2 基线 6 条）

| # | 断言 | 修前实测 | 结论 |
|---|---|---|---|
| 1 | `grep -c "支付完成后进入核身页" docs/spec/features.md` = 1 | `1` | ✅ 已被本单改为 0 |
| 2 | `grep -c "强制闭环" ui.md` = 1、`grep -c "注册后强制核身闭环" ui.md` = 1 | `1` / `1` | ✅ 均改为 0 |
| 3 | `grep -c "订单已为您暂存，完成实名认证后可继续提交" ui.md` = 1 | `1` | ✅ 改为 0 |
| 4 | `grep -c "先暂存"` / `grep -c "data.reasons"` ui.md = 0 | `0` / `0` | ✅ 新语义已写入 §2.6.2a-1 |
| 5 | `git grep -c "async function cachePendingOrder" frontend-mobile/src` 命中 2 处 | `1 + 1` | ✅ 已收敛为共享模块 |
| 6 | `grep -c "resp.code === 40310"` Checkout 期望 0（Rev 1 已改写） | `0` / `0` | ✅ 与计划一致 |

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3005 --summary-file docs/evidence/3005/work-summary.md --changed-files docs/evidence/3005/changed-files.txt --evidence-file docs/evidence/3005/evidence.json --report docs/evidence/3005/pre-ready-3005.json --fix-commit 6ac7f6ef36f0dc7c14aa2f355c3a6c054b7bd8e5`
- 结果：见下（本文件随 evidence commit 更新后附最终 PASS 行）。
- 快照 sha256 = `851de2b1117f6c575ebbeecc12caab04a46e0b6a665677303a76f0f5638ad8ba`（Accepted Plan **Rev 2**）。
- ESLint（改动文件）：`0 errors`（仅既有 `i18n/no-hardcoded-ui-string` 与 hook-deps warning）。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（`H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1`；无 `WEAPP_`/`R2_`） | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 | PASS（`WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1`；无 `H5_`/`R1_`） | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 | PASS（`TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1`） | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 | PASS（`PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_REF_FILES=2`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1`） | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 | PASS（overall=PASS、0 FAIL、P12/P13/P14/P17 PASS、P5 N/A→批次 #2450） | `docs/evidence/3005/pre-ready-3005.json` |
| R6 | PASS（`FEATURES_OLD_PAY_FACE=0`、`FEATURES_NEW_LANDING=1`、`UI_FORCED_LOOP=0`、`UI_DANGLING_REF=0`、`UI_OLD_40310_ORDER=0`、`UI_GATE_REF=1`、`UI_GATE_CACHE_FIRST/REASONS/CLOSABLE/HONEST=1`、`UI_PAYMENT_LANDING=1`、`R6_OK=1`） | `docs/evidence/3005/R6-doc-guard.txt` |
| R7 | PASS（`PENDING_CACHE_DEFS=0`、`PENDING_CACHE_SHARED_REFS=2`、`PENDING_CACHE_OWNER=1`、`IDENTITY_GATE_PURE=1`、`R7_OK=1`） | `docs/evidence/3005/R7-dedup-guard.txt` |

`docs/evidence/3005/evidence.json`：schema v1、7 行 `pass=true`、commit=`6ac7f6ef36f0dc7c14aa2f355c3a6c054b7bd8e5`、dirty=false、plan_sha256 为 Rev 2 快照哈希。

### G0 Golden Acceptance

| R 行 | fixture | entry | artifact | assertions |
|---|---|---|---|---|
| R1 | 下单 40310（`reasons=['not_verified']` / `['no_id_photo']`）+ 暂存 200/500 + 用户取消/确认 | `npx vitest run … identity-gate-3005.test.jsx -t 'H5 下单 40310'`（包在 verify r1） | `docs/evidence/3005/R1-h5-checkout.txt` | 暂存先于对话框、取消零导航、reasons 分流、失败文案诚实（6 token）+ 无他行 token |
| R2 | 同上 + weapp 页（`Taro.navigateTo` spy） | `… -t 'weapp 下单 40310'` | `docs/evidence/3005/R2-weapp-checkout.txt` | 目标 `/pages-weapp/face-verify/index`、`/pages-weapp/profile/edit/index`（5 token）+ 无他行 token |
| R3 | 5 组 reasons + cached 两态 + 两端落点 | `node --test src/utils/identityGate.test.mjs` | `docs/evidence/3005/R3-identity-gate.txt` | 真值表逐值（8 token） |
| R4 | 修后两个 Payment 源码 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` | `face-verify` 命中 0、落点 2 处引用（3 token） |
| R5 | 已 push 的 fix commit + 干净证据树 | `pre-ready-check.sh` | `docs/evidence/3005/pre-ready-3005.json` | overall=PASS、0 FAIL |
| R6 | 修后 `features.md` + `ui.md`（`§2.6.2a-1` 小节块） | `bash scripts/verify-3005.sh r6` | `docs/evidence/3005/R6-doc-guard.txt` | 旧串计数 0、新串/小节块 5 句命中（12 token） |
| R7 | 修后 4 个源码文件（2 Checkout + 共享模块 + 决策模块） | `bash scripts/verify-3005.sh r7` | `docs/evidence/3005/R7-dedup-guard.txt` | DEFS=0 / REFS=2 / PURE=1（4 token） |

### 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 H5 Checkout：40310 → 先暂存再询问；取消零导航；确认按 reasons 分流；暂存失败文案诚实 | PASS | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 weapp Checkout：同上（Taro.navigateTo 目标为 pages-weapp/*） | PASS | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 纯决策模块真值表：导航目标 / 文案真伪 / 会员落点 | PASS | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 支付落点不再引用核身页（H5 + weapp），会员成功仍落首页 | PASS | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 pre-ready 门禁 | PASS | `docs/evidence/3005/pre-ready-3005.json` |
| R6 核心文档与 as-built 一致（旧口径清零 + §2.6.2a-1 小节块） | PASS | `docs/evidence/3005/R6-doc-guard.txt` |
| R7 暂存动作单一 owner + 决策模块纯函数 | PASS | `docs/evidence/3005/R7-dedup-guard.txt` |

### 证据真实性 / 持久化

- 六份文本产物首行均为 `# build=1.0.6ac7f6ef3 # commit=6ac7f6ef36f0dc7c14aa2f355c3a6c054b7bd8e5 # dirty=false`，末行 `# RESULT=PASS`，**均在 fix commit `6ac7f6ef3` 之后重新生成**（fix commit 之前生成的旧产物已丢弃重跑）。
- R1/R2 为 jsdom **真实 render**（非 build-only / 非字符串探针）；R4/R6/R7 为源码/文档守卫（计划 D6 Owner 豁免，UI static exemption）。

### 同类路径扫描

- `git grep -n "cachePendingOrder" frontend-mobile/src`：只剩 `utils/pendingOrderCache.js`（定义）与两个 Checkout（import + 调用），无第二实现。
- `git grep -n "支付完成后进入核身页" docs/`：0（features.md 已改；blog 历史日志按 Out of Scope 不动）。
- `git grep -n "强制闭环" docs/`：仅 `docs/blog.md` 历史时序记录（计划 §10 明确不改）；`docs/spec/**` 为 0。
- `git grep -n "订单已为您暂存" frontend-mobile/src`：仅 `utils/identityGate.js` 一处（由 `cached` 派生），无硬编码谎报。

### 人工 / 部署侧（计划 D7）

- 真机 / 预生产弹窗与真实支付复验属部署侧，交接单 `[Ops-Followup of #3005]`（`waitForConfirm`，无 `status:*`）在收口时创建；本单不声明真机已验证。

### 验收规则独立性

- 未修改任何验收工具或规则；`scripts/verify-3005.sh` 为本单交付物，只跑本单定向用例与源码/文档守卫。

*Model: DeepSeek V4.1 Flash 1017*
