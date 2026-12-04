## Accepted Plan — #3005 40310 调用点改为可关闭对话框（Checkout H5+weapp / Payment H5+weapp）（Rev 1）

Tags: bug, code:frontend, code:cross-platform

> **Architect 裁定摘要（develop @ `1df1b9f7a`）**
>
> 1. **现状（4 处调用点，代码为据）**：`pages/Checkout.jsx:429-441`、`pages-weapp/Checkout.jsx:370-383`、
>    `pages/Checkout.jsx:1090-1100`（批量）、`pages-weapp/Checkout.jsx:1067-1079`（批量）都在 `40310` 分支里
>    **先弹 `dialog.confirm`，只有用户点「确定（去实名）」才 `POST /api/user/pending-orders` 暂存**——但文案已经声称
>    「订单已为您暂存」。用户点「取消」= 订单**没有**暂存，文案与事实不符。
> 2. **导航目标单一**：4 处一律跳 `profile/edit`。后端 `40310` 的 `data.reasons` 区分 `no_id_photo`（该去传证件照）
>    与 `not_verified`（该去做人脸核身），混为一谈会让「只需人脸」的用户先去传照片（`backend/handlers/identity_gate.go:21-45`）。
> 3. **会员费支付后被强制拉进核身页**：`pages/Payment.jsx:395`（`afterPaySuccess` membership 分支 `navigate('/face-verify', {replace:true})`）
>    与 `pages-weapp/payment/Payment.jsx:365`（`Taro.redirectTo('/pages-weapp/face-verify/index')`）——这是 Issue 现象「注册后被强制切到核身页」的
>    第二处（第一处 `ProfileComplete` 由 #3006 处理）。
> 4. **本单边界**：只改 4 个调用点 + 2 个支付落点 + 1 个纯决策模块；**不改** `services/api.js` 的 40310 拦截（#3004）、
>    不改核身页出口（#3006）、不改上传链路（#3007）、不改后端。
> 5. **证据形态**：Checkout 有既有 page-smoke render 先例（`checkout-duplicate-address-2979.test.jsx` 真实 `render()` + fetch 打桩），
>    本单沿用；Payment 落点用纯函数真值表 + 源码守卫（UI static exemption，见 D6）。

### 0. 现状判定（逐条）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `pages/Checkout.jsx:429-441` | `dialog.confirm` → 仅 confirm 时 `POST /api/user/pending-orders`，然后 `navigate('/profile/edit')` | 暂存时机错误 + 目标单一 |
| 2 | `pages/Checkout.jsx:1090-1100` | 批量下单同型 | 同上 |
| 3 | `pages-weapp/Checkout.jsx:370-383` | 同型，目标 `Taro.navigateTo('/pages-weapp/profile/edit/index')` | 同上 |
| 4 | `pages-weapp/Checkout.jsx:1067-1079` | 批量同型 | 同上 |
| 5 | `pages/Payment.jsx:391-399` | membership 支付成功 → `navigate('/face-verify', { replace: true })` | 强制核身，违反 Owner 口径 |
| 6 | `pages-weapp/payment/Payment.jsx:364-366` | membership 成功 → `Taro.redirectTo('/pages-weapp/face-verify/index')` | 同上 |
| 7 | `backend/handlers/identity_gate.go:21-45` | `CheckIdentityForOrder` 返回 `reasons ∈ {no_id_photo, not_verified}`，`data.reasons` | 前端应按 reasons 分流（只读，后端不改） |
| 8 | `frontend-mobile/src/utils/` | 无身份门槛导航决策模块 | 新增唯一 owner（两侧共用） |
| 9 | `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` | 既有 `render()` + fetch 打桩 + `Taro` spy 先例 | 复用该手法 |
| 10 | `services/api.js:495-499`、`:575-582` 的 40310 拦截 | 仍会 redirect | **不在本单**（#3004，本单依赖其合入） |

**结论**：把「暂存时机」「导航目标」「会员支付落点」三件事收敛到 1 个纯决策模块 + 4 个调用点改写；对话框保持 `dialog.confirm`
（两按钮＝可关闭：取消＝留下）但**先暂存再询问**，文案按实际缓存结果措辞。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. `40310` 结构化原因 = `backend/handlers/identity_gate.go`（`data.reasons`，只读）；
  2. 暂存端点 = `POST /api/user/pending-orders`（既有 #2041 流程，`Checkout.jsx` 已在用）；
  3. 续提单入口 = `resumePending` / `?resume_pending=<id>`（既有，不改）；
  4. 对话框能力 = `frontend-mobile/src/platform` 的 `dialog.confirm`（可取消）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `grep -c "resp.code === 40310" frontend-mobile/src/pages/Checkout.jsx` = 2；weapp 同 = 2；
  2. `grep -n "pending-orders" frontend-mobile/src/pages/Checkout.jsx` 命中（既有暂存调用）；
  3. `grep -n "face-verify" frontend-mobile/src/pages/Payment.jsx frontend-mobile/src/pages-weapp/payment/Payment.jsx` 各 1 处；
  4. `git grep -c "identityGate" frontend-mobile/src` = 0（尚未建模块）。
- **损坏输入拒绝规则**：
  1. 若暂存失败（`POST /api/user/pending-orders` 非 2xx）→ 对话框文案**不得**声称「已暂存」（改「暂存失败，可稍后重试」）；
  2. 若 `reasons` 缺失/未知 → 默认去 `profile/edit`（先补证件照），不得默认跳核身页；
  3. 若用户取消 → **不得**发生任何导航（保持当前页与已填内容）。
- **工具盲区（登记）**：
  1. Payment 页体量大（微信支付 JSAPI 初始化、SDK 依赖），jsdom 渲染成本高 → 其落点用纯函数 + 源码守卫证明（D6）；
  2. Checkout 批量路径需要 cart fixtures（复用 `fixtures.js`）；
  3. 真实支付（会员费/租金）与真机弹窗归部署侧（D7），不作为合同行。

### 2. 变更点（逐文件）

**B1. 新增 `frontend-mobile/src/utils/identityGate.js`（唯一决策 owner，纯函数）**

```js
// #3005：40310 调用点的唯一导航/文案决策。纯函数，便于 node --test。
export const IDENTITY_PATHS = { idPhoto: '/profile/edit', faceVerify: '/face-verify' }

export function identityGateTarget(reasons) {
  const list = Array.isArray(reasons) ? reasons : []
  if (list.includes('no_id_photo')) return IDENTITY_PATHS.idPhoto
  return IDENTITY_PATHS.faceVerify
}

export function identityGateMessage(backendMessage, cached) {
  const base = backendMessage || '请先完成实名认证'
  return cached ? `${base}，订单已为您暂存，可稍后继续` : `${base}，暂存失败，请稍后重试`
}

export function postMembershipLanding(isMiniProgram) {
  return isMiniProgram ? '/pages-weapp/home/index' : '/'
}
```

**B2/B3. `pages/Checkout.jsx`（2 处）与 `pages-weapp/Checkout.jsx`（2 处）**

40310 分支改写为（H5 形态示意，weapp 用 `Taro.navigateTo` 到对应 `pages-weapp` 路径）：

```js
} else if (resp.code === 40310) {
  let cached = false
  try {
    const cacheResp = await apiFetch(`${env.apiBaseUrl}/user/pending-orders`, { method: 'POST', body: JSON.stringify({ payload: body }) })
    cached = !!cacheResp && (cacheResp.ok || cacheResp.status === 200)
  } catch { cached = false }
  const target = identityGateTarget(resp.data?.reasons)
  const go = await dialog.confirm(identityGateMessage(resp.message, cached))
  if (go) {
    navigate(target)                    // weapp: Taro.navigateTo({ url: `/pages-weapp${target}/index` })
  }
}
```

- 暂存**先于**询问；取消时零导航（`cached` 仍为真，用户回来可续提）；
- `target` 由 `identityGateTarget` 决定（`no_id_photo` → 证件照；否则 → 核身）；
- 不改成功分支（信用评测跳转）、不改提交按钮状态机。

**B4. `pages/Payment.jsx:395` 与 `pages-weapp/payment/Payment.jsx:365`**

membership 成功分支改为「回首页 + 可稍后认证」，删除强制核身跳转：

```js
// H5
if (pType === 'membership') {
  dialog.toast('会员费已支付，可稍后完成实名认证')
  navigate(postMembershipLanding(false), { replace: true })
}
// weapp
if (ok) {
  dialog.toast('会员费已支付，可稍后完成实名认证')
  exit(postMembershipLanding(true))
}
```

- 不删除既有 `post_auth_redirect`（来源 B 回跳）逻辑；
- `exit()` 既有降级保留（导航失败时回「我的」）。

**B5. 测试（新增 2 个文件）**

1. `frontend-mobile/src/utils/identityGate.test.mjs`（`node --test`，打印 `R3_*` token）：`identityGateTarget` 对 `['no_id_photo']` / `['no_id_photo','not_verified']` / `['not_verified']` / `[]` / `undefined` 的取值；`identityGateMessage(true)` 含「已为您暂存」、`identityGateMessage(false)` 含「暂存失败」且**不含**「已为您暂存」；`postMembershipLanding(true|false)` 取值。
2. `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（vitest + `render()`）：
   - H5 形态：stub `ordersApi.create` → `{code:40310, message:'请先完成实名认证', data:{reasons:['not_verified']}}`；断言 `POST /api/user/pending-orders` **先于**对话框、取消后 URL 不变、确认后 `navigate('/face-verify')`；另一 fixture `reasons:['no_id_photo']` → `navigate('/profile/edit')`；
   - weapp 形态（`__envState.miniProgram = true`）：`Taro.navigateTo` 断言 `/pages-weapp/face-verify/index` 与 `/pages-weapp/profile/edit/index`；
   - 暂存失败 fixture（pending-orders 500）→ 对话框文案含「暂存失败」且不含「已为您暂存」。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 暂存只在「去实名」时才发生 | 现状（与文案矛盾） | **翻转**为「先暂存，再询问」 | §0 第 1-4 条 |
| F2 | 40310 一律跳 `profile/edit` | 现状 | **翻转**为按 `reasons` 分流 | §0 第 7 条 |
| F3 | 会员费成功后强制进核身页 | 现状 | **翻转**为回首页 + 可稍后认证 | §0 第 5/6 条 |
| F4 | `dialog.confirm` 两按钮（取消=留在原页） | 现状 | **保持**（可关闭语义） | 需求「可关闭对话框」 |
| F5 | 成功下单 → 信用评测页跳转（#2352） | 现状 | **保持** | 不改成功路径 |
| F6 | `resume_pending` 续提流程（#2041） | 现状 | **保持**（暂存 payload 结构不变） | 不改续提 |
| F7 | `services/api.js` 40310 全局 redirect | 现状 | **不在本单**（#3004） | 子任务边界 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 Checkout：40310 → 先暂存再询问；取消零导航；确认按 reasons 分流 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx` | `bash scripts/verify-3005.sh r1` | `reasons=['not_verified']` 与 `['no_id_photo']`；暂存 200 与 500 两种 | H5（jsdom 真实 render） | `H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1` | R1 |
| R2 weapp Checkout：同上（`Taro.navigateTo` 目标为 `pages-weapp/*`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx` | `bash scripts/verify-3005.sh r2` | 同上（`__envState.miniProgram=true`） | weapp（jsdom 真实 render） | `WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1` | R2 |
| R3 纯决策模块真值表：导航目标 / 文案真伪 / 会员落点 | `frontend-mobile/src/utils/identityGate.js`、`frontend-mobile/src/utils/identityGate.test.mjs` | `bash scripts/verify-3005.sh r3` | 5 组 reasons + cached 两态 + 两端落点 | Node（纯函数） | `TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1` | R3 |
| R4 支付落点不再引用核身页（H5 + weapp 两个 Payment 文件），且会员成功仍落到首页 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx` | `bash scripts/verify-3005.sh r4` | 修后源码 | H5 + weapp（源码守卫） | `PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1` | R4 |
| R5 pre-ready 门禁 | `docs/evidence/3005/pre-ready-3005.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3005 --summary-file docs/evidence/3005/work-summary.md --changed-files docs/evidence/3005/changed-files.txt --evidence-file docs/evidence/3005/evidence.json --report docs/evidence/3005/pre-ready-3005.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3005` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R5 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3005.sh r1` | `docs/evidence/3005/R1-h5-checkout.txt` | exit 0；首行 provenance；含 `H5_CACHE_BEFORE_DIALOG=1`、`H5_CANCEL_NO_NAV=1`、`H5_TARGET_FACE=1`、`H5_TARGET_IDPHOTO=1`、`H5_CACHE_FAIL_MSG=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值 | 暂存发生在对话框之后、取消后仍导航、`reasons` 未分流、暂存失败仍称「已暂存」→ 失败 | dev |
| R2 | `bash scripts/verify-3005.sh r2` | `docs/evidence/3005/R2-weapp-checkout.txt` | exit 0；含 `WEAPP_CACHE_BEFORE_DIALOG=1`、`WEAPP_CANCEL_NO_NAV=1`、`WEAPP_TARGET_FACE=1`、`WEAPP_TARGET_IDPHOTO=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | weapp 侧未同步（只改 H5）→ 失败 | dev |
| R3 | `bash scripts/verify-3005.sh r3` | `docs/evidence/3005/R3-identity-gate.txt` | exit 0；含 `TARGET_IDPHOTO=1`、`TARGET_FACE=1`、`TARGET_UNKNOWN_IDPHOTO=1`、`MSG_CACHED_HONEST=1`、`MSG_UNCACHED_NO_CLAIM=1`、`LANDING_H5=1`、`LANDING_WEAPP=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 8 个 token 全为期望值 | 未知 reasons 跳核身、未暂存却称「已暂存」、落点仍为核身页 → 失败 | dev |
| R4 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` | exit 0；含 `PAYMENT_FACE_VERIFY_HITS=0`、`PAYMENT_LANDING_HOME=1`、`R4_OK=1`；末行 `# RESULT=PASS` | 3 个 token 全为期望值 | 任一 Payment 文件仍引用核身页、会员成功后未落到首页 → 失败 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3005 --summary-file docs/evidence/3005/work-summary.md --changed-files docs/evidence/3005/changed-files.txt --evidence-file docs/evidence/3005/evidence.json --report docs/evidence/3005/pre-ready-3005.json` | `docs/evidence/3005/pre-ready-3005.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 下单响应 `40310` + `reasons` 两种；`POST /api/user/pending-orders` 200 / 500 两种；`dialog.confirm` 返回 false / true | `npx vitest run --config vitest.config.js scripts/page-smoke/identity-gate-3005.test.jsx`（H5 分组，包装于 `verify-3005.sh r1`） | `docs/evidence/3005/R1-h5-checkout.txt` |
| R2 | 同上 + `__envState.miniProgram=true` | 同一用例文件的 weapp 分组（`verify-3005.sh r2`） | `docs/evidence/3005/R2-weapp-checkout.txt` |
| R3 | `identityGateTarget` 5 组输入；`identityGateMessage` 两态；`postMembershipLanding` 两端 | `node --test frontend-mobile/src/utils/identityGate.test.mjs`（包装于 `verify-3005.sh r3`） | `docs/evidence/3005/R3-identity-gate.txt` |
| R4 | 修后两个 Payment 文件源码 | `bash scripts/verify-3005.sh r4` | `docs/evidence/3005/R4-payment-landing.txt` |
| R5 | 修后 HEAD（干净树、已 push `origin/issue-3005`） | `pre-ready-check.sh` | `docs/evidence/3005/pre-ready-3005.json` |

### Assertions

- **provenance**：首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 一致（P14）。
- **自检结论**：每份文本产物末行 `# RESULT=PASS` 且 `<RN>_OK=1`。
- **R1/R2**：调用顺序断言用 fetch 打桩的调用序列（`pending-orders` 索引 < 对话框索引）；取消后导航 spy 调用数为 0；`reasons` 分流与两端目标逐一命中。
- **R3**：真值表逐值相等；`identityGateMessage(false)` 不含子串「已为您暂存」（诚实性唯一判据）。
- **R4**：`grep -c "face-verify"` 在两个 Payment 文件均为 0；`postMembershipLanding` 被引用。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3005/R1-h5-checkout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3005/R2-weapp-checkout.txt` | 同上 |
| `docs/evidence/3005/R3-identity-gate.txt` | 同上 |
| `docs/evidence/3005/R4-payment-landing.txt` | 同上 |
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

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 暂存**先于**询问；暂存失败时文案不得声称「已暂存」（诚实性判据 `MSG_UNCACHED_NO_CLAIM`） | 本计划锁定 |
| D2 | 导航目标按 `data.reasons` 分流：`no_id_photo` → `profile/edit`；其它/未知 → `face-verify` | `identity_gate.go:21-45` |
| D3 | 对话框形态保持 `dialog.confirm`（可取消）；取消后**零导航**、输入保留 | 需求「可关闭」 |
| D4 | 会员费支付成功 → 回首页 + toast「可稍后完成实名认证」，不再进核身页 | Owner 2026-12-04 口径 |
| D5 | 不改后端、不改 `services/api.js`、不改核身页、不改上传链路 | 子任务边界（#3004/#3006/#3007） |
| D6 | R4 证据 = 源码守卫（Payment 页无 jsdom 测试基建），**UI static exemption（Owner 豁免）** 沿用 #2674 D9 / #2703 D6 / #2733 D6；R1/R2 必须有真实 render | Architect / Owner |
| D7 | 真机/预生产支付与弹窗复验归部署侧 `[Ops-Followup of #3005]`（`waitForConfirm`，无 `status:*`） | Architect / ops |
| D8 | 全量 page-smoke / `build:weapp` 交批次 gate #2450；行级只跑两个定向文件 | #2651 |
| D9 | `historical_baseline` = 修前「对话后暂存 + 单一目标 + 会员后强制核身」；`target_semantics` = 「先暂存 + reasons 分流 + 会员后回首页」 | 本计划锁定 |

### 10. Out of Scope

- 不改 `frontend-mobile/src/services/api.js` 的 `40310` 拦截（#3004）。
- 不改 `pages/FaceVerify.jsx` 与 `ProfileComplete.jsx`（#3006）。
- 不改上传链路与 `IdPhotoUploader`（#3007）。
- 不改后端 `identity_gate.go`、`face_capture.go`。
- 不改成功下单/信用评测跳转（#2352）与 `resume_pending` 续提（#2041）语义。
- 不新增端点、不改 `pending-orders` payload 结构。
- 不跑全量 `npm run smoke` / `npm run build:weapp`。

### Dependencies

- #3004

### 10.1 依赖说明

#3004 未合入时，`services/api.js` 仍会把 `40310` 变成全局 redirect，本单的调用点分支不可达；因此 `/work` 执行前必须确认 #3004 已 `status:done`，否则 HOLD。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 用户点「取消」后订单没了，回来要重填 | `40310` 且用户不想立刻实名 | 暂存写在「确定」分支内 | 无「取消后仍暂存」断言 | 4 处调用点 | 调用点 | R1/R2 `*_CANCEL_NO_NAV` + 暂存先于对话 | D1 + 顺序断言 |
| 文案撒谎（「已暂存」但实际没有） | 暂存失败 | 文案硬编码 | 无「文案与实际一致」断言 | 4 处 | 纯函数 | R3 `MSG_UNCACHED_NO_CLAIM=1` | 文案由 `cached` 派生 |
| 只需人脸的顾客被送去传照片 | `reasons=['not_verified']` | 目标写死 `profile/edit` | 无 reasons 分流断言 | H5/weapp | 纯函数 | R3 真值表 | D2 |
| 只改 H5 忘改 weapp 副本 | 两端独立文件 | 无跨端对等断言 | 无双端矩阵 | Checkout/Payment 两套 | 调用点 | R1 + R2 双行 | 计划双端行 |
| 会员支付后被强制拉进核身页 | membership 支付成功 | 把「需实名」误解为「必须现在进页面」 | 无落点断言 | `ProfileComplete`（#3006） | 调用点 | R4 `PAYMENT_FACE_VERIFY_HITS=0` | D4 + 源码守卫 |
| 取消后表单被清空 | `setSubmitting(false)` 之外的副作用 | 无「输入保留」断言 | 无 render 断言 | 批量/单件路径 | 调用点 | R1 `H5_CANCEL_NO_NAV=1`（URL/字段不变） | render 用例断言字段值 |
| 依赖未合入导致分支不可达却「测试全绿」 | #3004 未合入 | api 层先 redirect | 无「调用点可达性」断言 | 全部 40310 调用点 | 依赖 | 依赖说明 + 基线复核第 1 条 | `## Dependencies` + HOLD |
| 真机弹窗与 jsdom 不一致 | 只跑 jsdom | 证据层级 | 无部署侧回评 | 全部 Dialog | 部署侧 | D7 Ops-Followup | 收口建 waitForConfirm |

### 12. Files（变更文件清单）

- `frontend-mobile/src/utils/identityGate.js`（新增：40310 导航/文案/落点唯一决策）
- `frontend-mobile/src/utils/identityGate.test.mjs`（新增：真值表）
- `frontend-mobile/src/pages/Checkout.jsx`（单件 + 批量 40310 分支：先暂存、reasons 分流）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（同上，weapp 目标）
- `frontend-mobile/src/pages/Payment.jsx`（membership 成功落点改为首页 + toast）
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`（同上）
- `frontend-mobile/scripts/page-smoke/identity-gate-3005.test.jsx`（新增：H5 + weapp render 用例）
- `scripts/verify-3005.sh`（新增：r1–r4 证据生成器）
- `docs/evidence/3005/R1-h5-checkout.txt`
- `docs/evidence/3005/R2-weapp-checkout.txt`
- `docs/evidence/3005/R3-identity-gate.txt`
- `docs/evidence/3005/R4-payment-landing.txt`
- `docs/evidence/3005/pre-ready-3005.json`
- `docs/evidence/3005/evidence.json`
- `docs/evidence/3005/plan.md`
- `docs/evidence/3005/work-summary.md`
- `docs/evidence/3005/changed-files.txt`

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: M
- Basis: 4 个调用点文件 + 1 个新增纯决策模块 + 1 个新增 render 用例 + 1 个证据脚本 + 5 条证据行；无后端、无 migration、无端点变更
- Confidence: high（4 处分支与后端 reasons 均静态可证；Checkout render 有 #2979 先例）

*Model: DeepSeek V4.1 Flash 1017*

