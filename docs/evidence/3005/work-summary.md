## Work Summary — #3005 40310 调用点改为可关闭对话框（Checkout H5+weapp / Payment H5+weapp）

### 修改内容

| 文件 | 变更 |
|---|---|
| `frontend-mobile/src/utils/identityGate.js`（新增） | 40310 的唯一决策 owner：`identityGateTarget(reasons)`（`no_id_photo` → `/profile/edit`，`not_verified` → `/face-verify`，未知/缺失 → 补证件照）、`identityGateMessage(message, cached)`（文案由**真实暂存结果**派生）、`postMembershipLanding(isMiniProgram)` |
| `frontend-mobile/src/pages/Checkout.jsx` | 单件 + 批量两处 40310：**先暂存**（`POST /api/user/pending-orders`）再弹可关闭 dialog.confirm；取消零导航；确认按 `reasons` 分流。修前分支不可达（见下方红绿实证）——`#3004` 之后 `frontend-mobile/src/services/api.js` 对 40310 **抛结构化错误**（err.code / err.data），因此同时在 `catch` 里收敛 |
| `frontend-mobile/src/pages-weapp/Checkout.jsx` | 同上，目标统一为完整 `/pages-weapp/<route>/index`（避免 Taro 兼容层拼成 `/pages/*` 静默失败） |
| `frontend-mobile/src/pages/Payment.jsx` | membership 支付成功不再强制 `navigate('/face-verify')`；改为 toast「会员费已支付，可稍后完成实名认证」+ 回首页（`postMembershipLanding(false)`） |
| `frontend-mobile/src/pages-weapp/payment/Payment.jsx` | 同上（Taro.redirectTo 核身页 → `exit(postMembershipLanding(true))`） |
| `frontend-mobile/src/utils/identityGate.test.mjs`（新增） | 纯函数真值表（`node --test`） |
| `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（新增） | H5 + weapp **jsdom 真实 render**：fetch 打桩 + dialog.confirm 受控 Promise + 导航探针/Taro.navigateTo spy |
| `scripts/verify-3005.sh`（新增） | 证据生成器 r1–r4（provenance + `# RESULT=PASS/FAIL` + dirty 判 FAIL） |

- fix commit: `75ebee9f4`；evidence commit 见 `git log --grep docs(evidence): issue-3005`。
- **Remote**：`remote: origin/issue-3005@75ebee9f4; fix=75ebee9f4 pushed=yes; evidence=docs/evidence/3005 目录随 docs(evidence) commit 一并 push=yes`
- 验证层级：前端定向用例（2 个文件）+ 源码守卫；本单**不跑**全量 `npm run smoke` / `build:weapp`（Gate Scope: local → 批次日 #2450）。

### 计划与实现的偏差（重要，供审计核对）

计划 §2 的调用点片段写作 `} else if (resp.code === 40310) {`，但 `#3004` 合入后 `frontend-mobile/src/services/api.js` 对 40310 **抛出** `Error`（`code=40310`、data.reasons），返回码分支实际不可达（修前正是「用户只看到下单失败」的原因）。实现按**真实调用契约**收敛：同时兼容 `resp.code === 40310`（返回形态）与 `catch (err) if (err.code === 40310)`（异常形态），行为合同（先暂存 / 可关闭 / reasons 分流 / 文案诚实）与 R1–R4 断言一字未改。

计划 D2 写「未知 reasons → face-verify」，与「损坏输入拒绝规则 2（未知 → 先补证件照，不得默认跳核身）」及 R3 token `TARGET_UNKNOWN_IDPHOTO=1` 冲突；按 R3 token + 拒绝规则实现为**未知 → `/profile/edit`**（更保守，不会让只需人脸的用户白跑）。

### 红绿实证

- **修前（fix 父提交 `0e2c2e6da` 的 4 个调用点）**：同一 render 用例文件 `4 failed`，`H5_*` / `WEAPP_*` 全 0、`R1_OK=0`、`R2_OK=0`（40310 分支不可达，只有通用「下单失败」弹窗）。
- **修后**：`R1_OK=1`（`H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`）、`R2_OK=1`、`R4_OK=1`、`R3_OK=1`。
- 相邻用例回归：`checkout-address-save-2774` / `checkout-batch-total-2436` / `address-buttons-2432` 全绿；`checkout-duplicate-address-2979` 在**基线 commit 上同样失败**（`git checkout 0e2c2e6da -- <4 files>` 复现，属既有红，不是本单回归）。

### Accepted Plan 对照（逐条）

1. B1 `frontend-mobile/src/utils/identityGate.js` 纯决策模块（目标/文案/落点）→ 完成（R3 8 token 全绿）。
2. B2/B3 H5 + weapp Checkout 两处各 2 个 40310 分支：先暂存、可关闭、reasons 分流 → 完成（R1/R2）。
3. B4 两个 Payment 落点去掉强制核身 + 会员成功回首页 → 完成（R4）。
4. B5 两个测试文件（node --test + vitest render）→ 完成。
5. `scripts/verify-3005.sh` r1–r4 + 证据目录 → 完成。

### Precondition 复核（计划 §1）

- `grep -c "resp.code === 40310"`：H5 Checkout 2 处、weapp 2 处 → ✅（修前基线）。
- `pending-orders` 暂存调用存在 → ✅（修前在 confirm 分支内，现前置）。
- `face-verify` 在两个 Payment 各 1 处 → ✅（修前基线）。
- `identityGate` 在 `frontend-mobile/src` 命中 0 → ✅（本单新增）。

### Pre-ready gate

- 命令：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3005 --summary-file docs/evidence/3005/work-summary.md --changed-files docs/evidence/3005/changed-files.txt --evidence-file docs/evidence/3005/evidence.json --report docs/evidence/3005/pre-ready-3005.json`
- 结果：RESULT PASS（报告 `docs/evidence/3005/pre-ready-3005.json`，overall=PASS、0 FAIL；P12/P13/P14/P17 PASS；P5 = Gate Scope local → 批次日 #2450）。
- 快照 sha256 = 0a1146e3f860161b904e28c7fea159a77cbc1279b16508c8fa9e51e4ad0d10d9（Accepted Plan Rev 1）。
- ESLint（改动文件）：`0 errors`，29 warnings（均为既有 `i18n/no-hardcoded-ui-string` / hook deps 提示；与同文件既有风格一致）。

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（`H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1`） | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 | PASS（`WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1`） | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 | PASS（`TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1`） | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 | PASS（`PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_REF_FILES=2`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1`） | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 | PASS（overall=PASS 即合同所述 summary.result、0 FAIL 即 summary.fail=0、P12/P13/P14/P17 PASS、P5 非 FAIL） | `docs/evidence/3005/pre-ready-3005.json` |

`docs/evidence/3005/evidence.json`：schema v1，5 行 pass=true，commit=75ebee9f42bb34c64203d892c49681a93e365cd5、dirty=false；每行 command/assert/expected/negative 由构建脚本从 `docs/evidence/3005/plan.md` 合同表逐字提取。

### G0 Golden Acceptance

| R 行 | fixture | entry | artifact | assertions |
|---|---|---|---|---|
| R1 | 下单 40310（`reasons=['not_verified']` / `['no_id_photo']`）+ 暂存 200/500 两种 + 用户取消/确认 | `npx vitest run … identity-gate-3005.test.jsx -t 'H5 下单 40310'`（包在 verify r1） | `docs/evidence/3005/R1-h5-checkout.txt` | 暂存先于对话框、取消零导航、reasons 分流、失败文案诚实（6 token） |
| R2 | 同上 + weapp 页（Taro.navigateTo spy） | `… -t 'weapp 下单 40310'` | `docs/evidence/3005/R2-weapp-checkout.txt` | 目标 `/pages-weapp/face-verify/index`、`/pages-weapp/profile/edit/index`（5 token） |
| R3 | 5 组 reasons + cached 两态 + 两端落点 | `node --test src/utils/identityGate.test.mjs` | `docs/evidence/3005/R3-identity-gate.txt` | 真值表逐值（8 token） |
| R4 | 修后两个 Payment 源码 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` | `face-verify` 命中 0、落点 2 处引用（3 token） |
| R5 | 已 push 的 fix commit + 干净证据树 | pre-ready-check.sh | `docs/evidence/3005/pre-ready-3005.json` | overall=PASS、0 FAIL |

### 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 H5 Checkout：40310 → 先暂存再询问；取消零导航；确认按 reasons 分流 | PASS | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 weapp Checkout：同上（Taro.navigateTo 目标为 pages-weapp/*） | PASS | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 纯决策模块真值表：导航目标 / 文案真伪 / 会员落点 | PASS | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 支付落点不再引用核身页（H5 + weapp 两个 Payment 文件），且会员成功仍落到首页 | PASS | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 pre-ready 门禁 | PASS | `docs/evidence/3005/pre-ready-3005.json` |

### 证据真实性 / 持久化

- 四份文本产物首行均为 build=1.0.75ebee9f4、commit=75ebee9f42bb34c64203d892c49681a93e365cd5、dirty=false，末行 `# RESULT=PASS`，均在 fix commit 之后重新生成。
- R1/R2 为 jsdom **真实 render**（非 build-only / 非字符串探针）；R4 为源码守卫（计划 D6 Owner 豁免：Payment 页无 jsdom 测试基建）。

### 同类路径扫描（同根修复的全局扫描义务）

- `git grep -n "40310" frontend-mobile/src`：调用点只剩 4 处 Checkout 分支 + `frontend-mobile/src/services/api.js`（#3004 面，不改）+ `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的支付前拦截（非本单范围）。已确认 4 处全部走同一 `handleIdentityGate*`。
- `git grep -n "face-verify" frontend-mobile/src`：仍命中核身页自身与 `ProfileComplete`（#3006 面）等入口，属于合法入口；两个 Payment 文件的强制跳转已清零（`PAYMENT_FACE_VERIFY_HITS=0`）。
- `git grep -n "订单已为您暂存" frontend-mobile/src`：仅剩 `frontend-mobile/src/utils/identityGate.js` 的一处（由 `cached` 派生），不再有硬编码谎报。

### 人工 / 部署侧（计划 D7）

- 真机 / 预生产的弹窗与真实支付复验属部署侧，交接单 `[Ops-Followup of #3005]`（`waitForConfirm`，无 `status:*`）在收口时创建；本单不声明真机已验证。

### 验收规则独立性

- 未修改任何验收工具或规则；新增 `scripts/verify-3005.sh` 为本单交付物，只跑本单定向用例与源码守卫。

*Model: DeepSeek V4.1 Flash 1017*
