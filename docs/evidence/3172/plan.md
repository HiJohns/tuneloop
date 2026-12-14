## Accepted Plan (Rev 1)

Issue: #3172 — [Sub-task of #3163] 前端：停用期不跳评测页 + 隐藏评测入口 + 新资格文案
Checks-Index: v1
Tags: code:js, ui, scope:mobile, taro, sub-task

> 覆盖范围：Issue 正文「## 要求」1–4 全部条目，另加父任务 #3163 要求 4（确认订单页不展示评测相关文案，
> 对应 R7；该文案与 R1/R4/R5 同一批文件，不扩面到其它页面）。
> selector 输出：`light-heavy`、`verification-matrix`、`plan-completeness`、`frontend-ui-interaction-check`、`i18n-scan`。
> `WARN:CHECK_UNKNOWN_TAG frontend / mobile / taro` 记入本行（未识别标签不参与模块选择）。
> `WARN:CHECK_CAP` 丢弃 `presentation-contract`、`render-smoke-check`、`rich-content-check`、`ux-walkthrough`、
> `api-path-check`、`frontend-diag`、`diag-feasibility`、`fn-contract-check` → 内联最小步骤：
> 路由注册核对（§Input Truth 表：`/payment`、`/credit-assessment` 两端均已注册 + `ROUTE_MAP` 映射已存在）、
> ESLint `no-undef` 零错误（R8 之外的 lint 断言并入 r1..r8 的 `LINT_*` 判定之外，见 §Input Truth 工具前置）。
> `SKIP:CHECK_NOT_SELECTED presentation-contract`（本单不新增 section/label/locale/export 共享契约）、
> `SKIP:CHECK_NOT_SELECTED rich-content`（不涉及富文本）、`SKIP:CHECK_NOT_SELECTED api-path-check`（不新增端点调用）。

## 现状核对（Analyze 只读扫描 origin/develop 94d93eeba）

| 能力 | 现状 | 位置 |
|---|---|---|
| 单品下单后跳评测页（H5 共享） | 无条件 `navigate('/credit-assessment?order_id=' + orderId)` | `frontend-mobile/src/pages/Checkout.jsx:442` |
| 批量下单后跳评测页（H5 共享） | 无条件 `navigate('/credit-assessment?order_id=' + orders[0].order_id)` | `frontend-mobile/src/pages/Checkout.jsx:1102` |
| 单品下单后跳评测页（weapp 副本） | 无条件 `Taro.redirectTo('/pages-weapp/credit-assessment/index?order_id=')` | `frontend-mobile/src/pages-weapp/Checkout.jsx:384` |
| 批量下单后跳评测页（weapp 副本） | 无条件 `Taro.redirectTo('/pages-weapp/credit-assessment/index?order_id=')` | `frontend-mobile/src/pages-weapp/Checkout.jsx:1084` |
| 支付页入口判定 | `creditGate(payload)` 只读 payload，无能力位入参 | `frontend-mobile/src/utils/creditFlow.mjs:113-160` |
| 支付页入口渲染 | 区块条件 `(gate.showEntry || creditBlocked)`；`!data && creditBlocked` 另有评测卡 | `frontend-mobile/src/pages/Payment.jsx:116,291`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx:187,743` |
| 能力位读取 | `getAppConfig()` 读 `app_config` 缓存（`/api/config` 全量落盘） | `frontend-mobile/src/platform/init.js:54-72` |
| 资格文案 | `REASON_COPY` 仍含 `identity_not_student_or_teacher` / `credit_below_threshold` | `frontend-mobile/src/utils/depositWaiver.js:23-30` |
| 资格文案消费点 | `waiverReasonText` / `showWaiverIneligible` 在 `pages-weapp/Checkout.jsx:8` **仅 import、无调用** → 该路径当前不可达 | `frontend-mobile/src/utils/depositWaiver.js:32-58` |
| 用户可见资格文案的真实链路 | 后端 403/`40301` + 中文 `message` → `resolveErrorCore` L2 `human_message` 透传（先于 code 家族） | `frontend-mobile/src/services/errorMessageResolution.mjs:96`、`frontend-mobile/src/services/errorMessages.js:28` |
| 确认订单页档位文案 | 「需 2 位担保人 + 微信信用评测」（停用期仍展示评测字样） | `frontend-mobile/src/pages/Checkout.jsx:506`、`frontend-mobile/src/pages-weapp/Checkout.jsx:556` |
| 评测页失败出口 | 40002/错误态已有可点「返回订单」/「返回继续支付」 | `frontend-mobile/src/pages/CreditAssessment.jsx:315-337` |
| 两端路径映射 | `ROUTE_MAP` 已含 `/payment`、`/credit-assessment`；`toWeappRoute` 为纯函数（无 Taro 依赖） | `frontend-mobile/src/platform/navigation.js:26-27,58-80` |
| 路由注册 | H5 `App-H5.jsx:296-297`；weapp `app.config.ts:19-20`（`pages-weapp/payment`、`pages-weapp/credit-assessment`）、`app.config.ts:78-79`（`pages/payment`? 见下） | 见 §Input Truth 路由核对 |

**关键差异（必须写进口径）**：Issue 正文要求 3 假设「免押不合格提示由前端文案决定」；实测该前端路径
**无调用点**（`showWaiverIneligible` 未被任何页面调用），用户实际看到的是 #3171 后端下发的 `40301` 中文
`message`，经 `resolveErrorCore` L2 透传。故 R6 同时覆盖「文案映射表对齐」与「展示链透传不被 40301 家族文案遮蔽」。

## 口径设计（实现前锁定）

### D1 下单后路由单一判定

`frontend-mobile/src/utils/creditFlow.mjs` 新增纯函数（禁止各页面内联 env/字符串判断）：

```js
export function resolvePostOrderRoute({ orderId, requiresAssessment, returnPath } = {}) {
  if (requiresAssessment === false) {
    const params = new URLSearchParams()
    params.set('type', 'rent')
    params.set('id', orderId || '')
    return { kind: 'payment', path: `/payment?${params.toString()}` }
  }
  return { kind: 'assessment', path: buildAssessmentRoute({ orderId: orderId || '', returnPath }) }
}
```

- 只有**严格 `false`** 才放行到支付页；`true` / `undefined` / `null` / 非布尔 → 评测页（fail-closed，旧后端与灰度不得被误放行）。
- `orderId` 为空时沿用现行为（评测页，`order_id=` 为空串），调用点仍保留既有 `if (orderId)` 判空分支。
- 路径常量只在 `creditFlow.mjs` 出现一次；weapp 侧经既有 `toWeappRoute`（`platform/navigation.js`）映射为
  `/pages-weapp/payment/index?type=rent&id=<id>` 与 `/pages-weapp/credit-assessment/index?order_id=<id>`，
  不在副本里手写 weapp 路径（AGENTS「禁止裸短路径跳转」；映射唯一源 = `ROUTE_MAP`）。

### D2 能力位单一判定（fail-closed）

```js
export function resolveAssessmentEnabled(appConfig) {
  return appConfig?.credit_assessment?.enabled !== false
}
```

只有显式 `false` 视为停用；能力位缺失（旧后端 / 缓存未刷新 / 灰度）一律按**启用**处理（不得因缺字段隐藏入口）。

### D3 `creditGate` 显式入参（入口隐藏，不灰显）

```js
export function creditGate(payload, { assessmentEnabled } = {}) { ... }
```

`assessmentEnabled === false` → `{ canPay: true, showEntry: false, state, reason: '', action: 'none' }`（短路于四态分支之前）。
未传参 / `true` / `undefined` → 与改造前逐字一致。渲染侧另加能力位守卫，避免 `creditBlocked`（40320）在停用期复活入口：
`assessmentEnabled && (gate.showEntry || creditBlocked)`、`assessmentEnabled && creditBlocked`。

### D4 停用期 40320 的处理（服务端权威）

#3170 明确「停用即放行」，停用期 `/pay/calculate` 不应返回 40320。若配置不一致仍返回 40320：
前端**不得**复活评测入口，也不得把用户卡在「按钮禁用 + 无入口」的死路 —— 页面落到既有「支付数据不存在/错误」视图，
支付动作交由服务端在 prepay 时给出错误文案。该分支只断言「入口不复活」，不新增文案、不改后端。

### D5 资格文案纯核心下沉（可 `node --test`）

新增 `frontend-mobile/src/utils/waiverReasonCopy.mjs`（无 Taro / 无平台依赖）：

```js
export const WAIVER_REASON_COPY = {
  id_card_photos_missing: '请先上传身份证正反面照片',
  face_not_verified: '需先完成实名认证',
  second_doc_missing: '请先上传第二证件照片',
  second_doc_not_verified: '第二证件照尚未审核通过',
  profile_not_ready: '请先完善个人资料',
  user_not_found: '请先完善个人资料',
  load_failed: '资格校验失败，请稍后重试',
}
export function waiverReasonText(reasons) { ... }   // 原实现原样搬移
export function isVerifyGateReason(reasons) { ... } // 仍只认 face_not_verified
```

`depositWaiver.js` 删除本地 `REASON_COPY` 与两个函数体，改为
`export { waiverReasonText, isVerifyGateReason } from './waiverReasonCopy.mjs'`（既有 import 点零改动）。
删除 `identity_not_student_or_teacher`、`credit_below_threshold` 两个 key；文案不含「学生」「教师」「信用分」字样。
理由：#2480 已确立「纯核心 + 薄壳」模式（`errorMessageResolution.mjs`），且本文件当前无法在 `node --test` 下加载
（`import Taro from '@tarojs/taro'`）。

### D6 确认订单页档位文案（父任务要求 4）

差额档开关行副标题：停用期 `t('需 2 位担保人')`，启用期保留 `t('需 2 位担保人 + 微信信用评测')`，
由 `resolveAssessmentEnabled(getAppConfig())` 单一判定，两端各一处。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 下单后路由单一判定（纯函数） | `frontend-mobile/src/utils/creditFlow.mjs`、`frontend-mobile/src/utils/creditFlow.test.mjs` | `bash scripts/verify-3172.sh r1` | `requiresAssessment` = `false` / `true` / 缺失 / `null`，`orderId=o-3172` | H5 + weapp 共享纯函数 | `false` → `kind=payment` 且 `path=/payment?type=rent&id=o-3172`；其余三种 → `kind=assessment` 且 `path=/credit-assessment?order_id=o-3172`；`toWeappRoute` 映射出 `/pages-weapp/payment/index?type=rent&id=o-3172` 与 `/pages-weapp/credit-assessment/index?order_id=o-3172` | `bash scripts/verify-3172.sh r1` 产出 `docs/evidence/3172/R1-post-order-route.txt` |
| R2 支付闸门能力位（隐藏 + 放行 + 未传保持） | `frontend-mobile/src/utils/creditFlow.mjs`、`frontend-mobile/src/utils/creditFlow.test.mjs` | `bash scripts/verify-3172.sh r2` | `creditGate`：`assessmentEnabled=false` + `pending`；`true` + `pending`；未传 + `pending`；`resolveAssessmentEnabled` 四态 | H5 + weapp 共享纯函数 | 停用 → `showEntry=false`、`canPay=true`、`action=none`；启用 → `canPay=false`、`showEntry=true`、`action=assessment`；未传 → 与改造前一致；能力位 `{enabled:true}` → 启用，缺 key / 无 config → 启用 | `bash scripts/verify-3172.sh r2` 产出 `docs/evidence/3172/R2-gate-capability.txt` |
| R3 支付页评测入口隐藏（两端真实渲染） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-credit-hidden-3172.test.jsx` | `bash scripts/verify-3172.sh r3` | `app_config.credit_assessment.enabled=false` / `true` / 缺 key；credit-status `requires_assessment=true, credit_state=pending`；另有停用 + `/pay/calculate` 40320 | H5 + weapp 支付页（jsdom 真实渲染） | 停用：DOM 不含「微信信用评测」区块且支付按钮为可点态；启用：区块可见且按钮拦截（对照组）；缺 key：按启用处理（区块可见）；停用 + 40320：入口仍不出现 | `bash scripts/verify-3172.sh r3` 产出 `docs/evidence/3172/R3-payment-entry-hidden.txt` |
| R4 提交后跳转（weapp 副本） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx` | `bash scripts/verify-3172.sh r4` | 单品响应 `data.requires_assessment` = `false` / `true` / 缺失；批量响应 `data.orders[0].requires_assessment=false` | weapp | `false` → `redirectTo('/pages-weapp/payment/index?type=rent&id=o-3172')`；`true` 与缺失 → `/pages-weapp/credit-assessment/index?order_id=o-3172`；批量 `false` → 支付页 | `bash scripts/verify-3172.sh r4` 产出 `docs/evidence/3172/R4-weapp-post-order.txt` |
| R5 提交后跳转（H5 共享页） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx` | `bash scripts/verify-3172.sh r5` | 同 R4（MemoryRouter location 记录） | H5 | `false` → `/payment?type=rent&id=o-3172`；`true` → `/credit-assessment?order_id=o-3172`；批量 `false` → `/payment?type=rent&id=o-3172` | `bash scripts/verify-3172.sh r5` 产出 `docs/evidence/3172/R5-h5-post-order.txt` |
| R6 零押金资格文案（新集合 + 旧措辞清零 + 透传） | `frontend-mobile/src/utils/waiverReasonCopy.mjs`、`frontend-mobile/src/utils/waiverReasonCopy.test.mjs`、`frontend-mobile/src/utils/depositWaiver.js` | `bash scripts/verify-3172.sh r6` | 6 个新 reason；2 个旧 reason；`40301` + 中文原因文案 | H5 + weapp 共享纯函数 | 6 个新 reason 均有中文文案且不含「学生」「教师」「信用分」；旧 reason 无映射（原样回显 key）且 `frontend-mobile/src` 源码零命中；`resolveErrorCore({code:40301,message:<中文>})` 返回该中文（`layer=human_message`），不被 `40301` 家族文案遮蔽 | `bash scripts/verify-3172.sh r6` 产出 `docs/evidence/3172/R6-waiver-copy.txt` |
| R7 确认订单页档位文案（父任务要求 4） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx` | `bash scripts/verify-3172.sh r7` | 可差额档乐器（`deposit_reduced` 介于 0 与 `deposit` 之间）× 停用 / 启用 | H5 + weapp | 停用：档位副标题为「需 2 位担保人」且不含「微信信用评测」；启用：保留「需 2 位担保人 + 微信信用评测」 | `bash scripts/verify-3172.sh r7` 产出 `docs/evidence/3172/R7-checkout-tier-copy.txt` |
| R8 评测页停用兜底（不改判定，共享页 CreditAssessment 只读） | `frontend-mobile/scripts/page-smoke/credit-assessment-disabled-3172.test.jsx` | `bash scripts/verify-3172.sh r8` | `POST /api/orders/:id/credit-assessment` → `40002`「信用评测已停用」 | H5 共享页（weapp 薄壳复用同一实现） | 页面渲染错误文案且存在可点的「返回订单」出口；点击后触发返回导航；不得出现「评测进行中」死路 | `bash scripts/verify-3172.sh r8` 产出 `docs/evidence/3172/R8-assessment-fallback.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `resolvePostOrderRoute({orderId:'o-3172', requiresAssessment:false})`、`true`、`{}`（缺失）、`{requiresAssessment:null}`；`toWeappRoute('/payment?type=rent&id=o-3172')`、`toWeappRoute('/credit-assessment?order_id=o-3172')` | `resolvePostOrderRoute` / `toWeappRoute`（Checkout 提交成功后的唯一判定） | `docs/evidence/3172/R1-post-order-route.txt` |
| R2 | `creditGate({requires_assessment:true, credit_state:'pending'}, {assessmentEnabled:false})`、`{assessmentEnabled:true}`、无第二参数；`resolveAssessmentEnabled({credit_assessment:{enabled:false}})`、`{enabled:true}`、`{}`、`null` | `creditGate` / `resolveAssessmentEnabled`（两个支付页共用） | `docs/evidence/3172/R2-gate-capability.txt` |
| R3 | `localStorage.app_config` = `{credit_assessment:{enabled:false}}` / `{enabled:true}` / `{}`；fetch 桩：`/pay/calculate` 200 正常载荷（或 40320）、`/orders/<id>/credit-status` → `{code:20000,data:{requires_assessment:true,credit_state:'pending'}}`；顾客令牌 | H5 `/payment?type=rent&id=o-3172`、weapp `/pages-weapp/payment/index?type=rent&id=o-3172` | `docs/evidence/3172/R3-payment-entry-hidden.txt` |
| R4 | 顾客令牌 + 地址已填 + `ordersApi.create` 桩回 `{code:20000,data:{order_id:'o-3172',requires_assessment:false}}` / `true` / 无该字段；批量 `batchCreate` → `{code:20000,data:{orders:[{order_id:'o-3172',requires_assessment:false}]}}` | weapp 确认订单页「提交订单」→ `Taro.redirectTo` | `docs/evidence/3172/R4-weapp-post-order.txt` |
| R5 | 同 R4 的响应桩，H5 `SingleCheckout`/`BatchCheckout` | H5 `/checkout?id=inst-1` 与 `/checkout`（批量）→ `navigate` | `docs/evidence/3172/R5-h5-post-order.txt` |
| R6 | `['id_card_photos_missing']`、`['face_not_verified']`、`['second_doc_missing']`、`['second_doc_not_verified']`、`['profile_not_ready']`、`['user_not_found']`；`['identity_not_student_or_teacher']`、`['credit_below_threshold']`；`resolveErrorCore({code:40301,message:'身份证与第二证件需已审核通过'},{codeMap:{40301:'暂无权限执行此操作'}})` | `waiverReasonText` / `isVerifyGateReason` / `resolveErrorCore` | `docs/evidence/3172/R6-waiver-copy.txt` |
| R7 | `fixtures.pricingV2`（`deposit=10000`、`deposit_reduced=3000`）× `app_config` 停用 / 启用 | H5 与 weapp 确认订单页「差额押金」开关行 | `docs/evidence/3172/R7-checkout-tier-copy.txt` |
| R8 | 顾客令牌；`/orders/<id>/credit-status` → `{requires_assessment:true,credit_state:''}`；`POST /api/orders/:id/credit-assessment` → `{code:40002,message:'信用评测已停用'}` | H5 `/credit-assessment?order_id=o-3172` | `docs/evidence/3172/R8-assessment-fallback.txt` |

### Assertions

- R1：`ROUTE_TO_PAY=1`、`ROUTE_TO_ASSESS=1`、`ROUTE_MISSING_TO_ASSESS=1`、`ROUTE_WEAPP_PAY_PATH=1`、`ROUTE_WEAPP_ASSESS_PATH=1`。
  负例：`requiresAssessment` 缺失或 `null` 被判成支付页 → 本行判红；`path` 里出现 `/pages-weapp/` 前缀（H5 路径被污染）→ 判红。
- R2：`GATE_DISABLED_HIDDEN=1`、`GATE_DISABLED_CANPAY=1`、`GATE_ENABLED_SHOWN=1`、`GATE_ENABLED_BLOCKED=1`、`GATE_NOFLAG_PRESERVED=1`。
  负例：未传第二参数时 `canPay`/`showEntry` 与改造前不一致 → 判红；`enabled` 缺失被当作停用 → 判红。
- R3：`WEAPP_BLOCK_ABSENT=1`、`WEAPP_PAY_ENABLED=1`、`WEAPP_BLOCK_PRESENT=1`、`WEAPP_40320_BLOCK_ABSENT=1`、`WEAPP_DEFAULT_BLOCK_PRESENT=1`、
  `H5_BLOCK_ABSENT=1`、`H5_PAY_ENABLED=1`、`H5_BLOCK_PRESENT=1`、`H5_40320_BLOCK_ABSENT=1`、`H5_DEFAULT_BLOCK_PRESENT=1`。
  负例：停用期 DOM 仍含「微信信用评测」→ 判红；启用期（对照组）区块缺席 → 判红（证明断言不是恒真）。
- R4：`WEAPP_SUBMIT_PAY=1`、`WEAPP_SUBMIT_ASSESS=1`、`WEAPP_SUBMIT_MISSING_ASSESS=1`、`WEAPP_BATCH_PAY=1`。
  负例：缺失字段时 `redirectTo` 目标是支付页 → 判红。
- R5：`H5_SUBMIT_PAY=1`、`H5_SUBMIT_ASSESS=1`、`H5_BATCH_PAY=1`。负例：提交后仍落到 `/credit-assessment` 且响应为 `false` → 判红。
- R6：`REASON_NEW_SET=1`、`REASON_OLD_ABSENT=1`、`REASON_VERIFY_GATE=1`、`ERRMSG_40301_PASSTHROUGH=1`。
  负例：任一新 reason 无中文文案（回显机器 key）→ 判红；`frontend-mobile/src` 内命中 `identity_not_student_or_teacher` 或 `credit_below_threshold` → 判红；
  40301 中文被家族文案遮蔽 → 判红。
- R7：`WEAPP_TIER_PLAIN=1`、`WEAPP_TIER_LEGACY=1`、`H5_TIER_PLAIN=1`、`H5_TIER_LEGACY=1`。
  负例：停用期档位文案仍含「微信信用评测」→ 判红；启用期文案被一并改掉 → 判红。
- R8：`ASSESS_40002_EXIT_PRESENT=1`、`ASSESS_40002_EXIT_CLICKABLE=1`、`ASSESS_40002_TEXT=1`。
  负例：40002 时页面无可点出口 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`、`FULL_SUITE_EXIT=`、`MISMATCH`。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3172.sh r1` | `docs/evidence/3172/R1-post-order-route.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `ROUTE_TO_PAY=1`、`ROUTE_TO_ASSESS=1`、`ROUTE_MISSING_TO_ASSESS=1`、`ROUTE_WEAPP_PAY_PATH=1`、`ROUTE_WEAPP_ASSESS_PATH=1` | `requiresAssessment` 缺失或 `null` 被判成支付页 → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3172.sh r2` | `docs/evidence/3172/R2-gate-capability.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `GATE_DISABLED_HIDDEN=1`、`GATE_DISABLED_CANPAY=1`、`GATE_ENABLED_SHOWN=1`、`GATE_ENABLED_BLOCKED=1`、`GATE_NOFLAG_PRESERVED=1` | 未传第二参数时行为变化，或 `enabled` 缺失被当作停用 → FAIL | dev |
| R3 | `bash scripts/verify-3172.sh r3` | `docs/evidence/3172/R3-payment-entry-hidden.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render 与 screen 断言全绿 | `WEAPP_BLOCK_ABSENT=1`、`WEAPP_PAY_ENABLED=1`、`WEAPP_BLOCK_PRESENT=1`、`WEAPP_40320_BLOCK_ABSENT=1`、`WEAPP_DEFAULT_BLOCK_PRESENT=1`、`H5_BLOCK_ABSENT=1`、`H5_PAY_ENABLED=1`、`H5_BLOCK_PRESENT=1`、`H5_40320_BLOCK_ABSENT=1`、`H5_DEFAULT_BLOCK_PRESENT=1` | 停用期仍渲染「微信信用评测」区块，或启用对照组区块缺席 → FAIL | dev |
| R4 | `bash scripts/verify-3172.sh r4` | `docs/evidence/3172/R4-weapp-post-order.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render 与 fireEvent 断言全绿 | `WEAPP_SUBMIT_PAY=1`、`WEAPP_SUBMIT_ASSESS=1`、`WEAPP_SUBMIT_MISSING_ASSESS=1`、`WEAPP_BATCH_PAY=1` | 缺失字段时跳到支付页（误放行）→ FAIL | dev |
| R5 | `bash scripts/verify-3172.sh r5` | `docs/evidence/3172/R5-h5-post-order.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render 与 fireEvent 断言全绿 | `H5_SUBMIT_PAY=1`、`H5_SUBMIT_ASSESS=1`、`H5_BATCH_PAY=1` | `requires_assessment=false` 仍落评测页 → FAIL | dev |
| R6 | `bash scripts/verify-3172.sh r6` | `docs/evidence/3172/R6-waiver-copy.txt` | exit 0 + `verify_lib_finish` 对账 + node 用例全绿 + 源码零命中 | `REASON_NEW_SET=1`、`REASON_OLD_ABSENT=1`、`REASON_VERIFY_GATE=1`、`ERRMSG_40301_PASSTHROUGH=1` | 旧 reason 仍有映射或源码仍命中旧 key，或 40301 中文被遮蔽 → FAIL | dev |
| R7 | `bash scripts/verify-3172.sh r7` | `docs/evidence/3172/R7-checkout-tier-copy.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render 与 screen 断言全绿 | `WEAPP_TIER_PLAIN=1`、`WEAPP_TIER_LEGACY=1`、`H5_TIER_PLAIN=1`、`H5_TIER_LEGACY=1` | 停用期档位文案仍含「微信信用评测」，或启用期文案被改 → FAIL | dev |
| R8 | `bash scripts/verify-3172.sh r8` | `docs/evidence/3172/R8-assessment-fallback.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render 与 fireEvent 断言全绿 | `ASSESS_40002_EXIT_PRESENT=1`、`ASSESS_40002_EXIT_CLICKABLE=1`、`ASSESS_40002_TEXT=1` | 40002 时页面无可点出口 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 纯函数真值表（`node --test`，无 DOM）；Owner 静态豁免见 Decision Lock D7 |
| R2 | static | 同上 |
| R3 | render | jsdom 真实渲染两个支付页，断言区块/按钮 DOM 状态 |
| R4 | render | jsdom 渲染 weapp 确认订单页并点击「提交订单」，断言 `Taro.redirectTo` 实参 |
| R5 | render | jsdom 渲染 H5 确认订单页并点击「提交订单」，断言 MemoryRouter location |
| R6 | static | 纯函数真值表 + 源码零命中扫描；Owner 静态豁免见 Decision Lock D7 |
| R7 | render | 与 R4/R5 同一渲染文件、按 test-name 过滤的独立断言（文案 DOM） |
| R8 | render | jsdom 渲染评测页，点击失败出口 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3172/R1-post-order-route.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R2-gate-capability.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R3-payment-entry-hidden.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R4-weapp-post-order.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R5-h5-post-order.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R6-waiver-copy.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R7-checkout-tier-copy.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3172/R8-assessment-fallback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- Source of truth：`origin/develop`（94d93eeba）源码 + Issue 正文要求 1–4 + 父任务 #3163 要求 4；
  依赖契约的唯一来源是 #3170（`credit_assessment.enabled`、`requires_assessment`）与 #3171（reason 词表、`40301`）的正文，不在本单重新定义。
- 差异核对（已执行，均为只读）：
  - `grep -n "credit-assessment" frontend-mobile/src/pages/Checkout.jsx` → 442 / 1102；`pages-weapp/Checkout.jsx` → 384 / 1084（与正文一致）。
  - `grep -rn "showWaiverIneligible" frontend-mobile/src` → 仅 `depositWaiver.js` 定义与 `pages-weapp/Checkout.jsx:8` import，**无调用点**（正文要求 3 的可达性差异，见 D5/R6）。
  - `grep -n "微信信用评测" frontend-mobile/src/pages/Checkout.jsx` → 506（正文未列，属父任务要求 4，见 R7）。
  - `grep -n "payment\|credit-assessment" frontend-mobile/src/app.config.ts` → 19/20（weapp）；`frontend-mobile/src/App-H5.jsx` → 296/297（H5）→ 两条目标路由两端均已注册。
  - `frontend-mobile/src/platform/navigation.js:26-27` 已含 `/payment`、`/credit-assessment` 的 `ROUTE_MAP`；`toWeappRoute` 为纯函数（无 Taro import）。
- 路由注册核对（内联替代 `api-path-check`）：目标路由 `/payment?type=rent&id=`、`/credit-assessment?order_id=` 的 H5 注册见
  `frontend-mobile/src/App-H5.jsx:296-297`，weapp 注册见 `frontend-mobile/src/app.config.ts:19-20`（页面文件
  `frontend-mobile/src/pages-weapp/payment/index.tsx`、`frontend-mobile/src/pages-weapp/credit-assessment/index.tsx` 均存在）；
  `h5Pages` 清单含 `pages/credit-assessment/index`，`pages/payment/index` 由 Vite SPA 路由承担（`App-H5.jsx` 注册为准）。
- 工具前置：Node 22（`nvm use 22`；Taro v4 不支持 Node 24）、`frontend-mobile/node_modules` 已装、`frontend-mobile/node_modules/.bin/vitest` 可用；
  缺失时 runner 输出 `MISSING_INFRA` 并 exit 2（不得当 PASS）。重命令（vitest / eslint）经
  `~/.config/opencode/scripts/heavy-run.sh --scope host`（#2651），锁只覆盖单条命令。
- 工具盲区：
  - jsdom 不做布局 → R3/R7 只断言「节点是否存在 + 文案字符串 + 按钮 disabled/文本」，不证明像素与真机渲染；
    真机外观由发布后 `scripts/prerelease-smoke/` + 人工走查承担（不在本单证据内）。
  - `npm run smoke` 全量不作为合同行（行级只跑本单 3 个定向 smoke 文件）；全量冒烟由 `/work` 交付前的
    `cd frontend-mobile && npm run smoke` 一次性执行并记入 Work Summary。
  - `eslint` 只覆盖本单改动文件（`no-undef` 必须为 0），不跑全仓 lint。
- 拒绝损坏输入：`app_config` 为脏 JSON / 缺 `credit_assessment` → 按启用处理（D2），不得抛错；`requires_assessment`
  为非布尔值（`"false"` 字符串 / `0`）→ 按评测页（fail-closed），不得用真值判断放行。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 只有严格 `requires_assessment === false` 才跳支付页；缺失/`null`/非布尔一律跳评测页 | Architect | Issue 要求 1 明文「字段缺失不得跳过评测」；#3170 对停用期恒下发 `false` | 已锁定（R1 负例）；如 Owner 要求「缺失即放行」→ 需新计划（会把旧后端用户静默放行） |
| D2 能力位只认显式 `enabled === false` | Architect | Issue 要求 2「未传/未知时保持现行为」；#3170 下发 `credit_assessment.enabled` | 已锁定（R2/R3 缺 key 用例） |
| D3 停用期 `creditGate` 返回 `canPay=true` | Architect | #3170 要求 6「停用即放行」由服务端承担；前端仅回显能力位 | 已锁定；若服务端仍在停用期拦截，属 #3170 缺陷，回该单修复，不在前端加第二套判定 |
| D4 停用期收到 40320 时隐藏入口且不复活 | Architect | D3 + 服务端权威；避免「按钮禁用 + 无入口」死路 | 已锁定（R3 40320 用例）；该状态在 #3170 一致部署下不可达 |
| D5 资格文案纯核心下沉到 `waiverReasonCopy.mjs`（`depositWaiver.js` 只 re-export） | Architect | 现状无法 `node --test`（Taro import）；#2480 已确立纯核心模式；既有 import 点零改动 | 未接受时改为 vitest 断言（同样可判定，但要求 UI 静态豁免面更大） |
| D6 删除两个旧 reason key，不再下发/映射信用分与学生教师措辞 | Architect + #3171 | Issue 要求 3 与 #3171 要求 2/3 | 已锁定（R6 零命中 + 无映射） |
| D7 R1/R2/R6 采用 `evidence_type: static` 的 Owner 静态豁免（UI static exemption） | Architect（沿用 #3166 D6 / #2766 / #2934 口径） | 三行为纯函数真值表与源码扫描，不新增控件、无渲染行为；本单渲染面由 R3/R4/R5/R7/R8 覆盖 | 未豁免时需为纯函数建 jsdom 包装（无额外可信度），会阻塞本单 |
| D8 40301 的中文原因文案由 #3171 下发，前端只做 L2 透传、不新增 L1 映射 | Architect + #3171 | 现有 `resolveErrorCore` L2 先于 code 家族；#3171 要求「具体原因文案」 | 若 #3171 最终下发 ASCII 机器串 → 前端会显示 `40301` 家族文案，需在 /work 阶段按 `plan_gap` 回 Architect 补 L1 映射 |
| D9 确认订单页档位文案（R7）纳入本单 | Architect | 父任务 #3163 要求 4「确认订单页在评测停用时不上展示评测相关文案」；属同一批两个文件 | 已锁定；若 Owner 认为归文档单，则 R7 拆 Follow-up（不改 R1/R4/R5） |
| D10 不改评测页判定逻辑（R8 只做验证） | Architect | Issue 要求 4 明示「不改判定」 | 已锁定；若 R8 发现无可点出口，需另立修复（当前代码已有出口） |

## Out of Scope

- 后端判定与能力位下发（#3170）：`requires_assessment`、`credit_assessment.enabled` 的生成与停用期不建单。
- 零押金资格函数本身与 `40301` 拦截（#3171）；本单不新增后端调用、不改 `backend/`。
- 核心文档同步（#3173）：`docs/cases/lease.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md` 不在本单修改。
- 评测页交互重做、H5 支付分拉起（v2/D6）、`CreditAssessment.jsx` 的任何逻辑变更。
- 其它页面的学生证/介绍信措辞（注册页 `Register.jsx`、`ProfileComplete.jsx`、`FaceVerify.jsx` 等）归 #3162 / #3166，
  本单只处理 `depositWaiver.js` 的 reason 词表与 `frontend-mobile/src` 内两个旧 reason key 的零命中。
- 批量下单的「按单评测」差异（多单混合 `requires_assessment`）：本单按跳转目标首单
  `orders[0].requires_assessment` 判定；#3170 的开关是全局位，混合态视为脏数据，不在本单处理。
- 真机外观/像素与预生产回归（发布侧），由发布后 `scripts/prerelease-smoke/` 与人工走查承担。

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `frontend-mobile/src/utils/creditFlow.test.mjs:63-83`（`creditGate` 四态） | `creditGate(payload)` 仅由 payload 决定入口与可支付性；无能力位概念 | 保留原四态用例（不传第二参数，逐字不变），并新增 `assessmentEnabled=false` → `showEntry=false` / `canPay=true`（即便 payload 声称需要） | 停用期入口隐藏（Issue 要求 2 + 语义翻转表） |
| `frontend-mobile/src/utils/creditFlow.test.mjs`（新增 `resolvePostOrderRoute` 用例） | —（无） | `requiresAssessment=false → kind=payment`；`true/缺失/null → kind=assessment` | 下单后不再强制评测（Issue 要求 1） |
| `frontend-mobile/src/utils/depositWaiver.js:23-30`（`REASON_COPY`） | `identity_not_student_or_teacher` / `credit_below_threshold` 有中文文案 | 两个 key 删除；新增 6 个新 reason 文案 | #3171 词表改写 + 删除信用分/学生教师措辞（Issue 要求 3） |
| 无其它既有断言翻转 | — | — | 现有 smoke 用例（`credit-flow-tiers`、`credit-assessment-*`、`checkout-*`、`payment-*`）均不涉及「提交后固定跳评测页」与"入口恒定可见"，改造后应保持全绿；若出现红即按 §Two-Round Escalation 归类 |

## Files（变更文件清单）

- `frontend-mobile/src/utils/creditFlow.mjs`
- `frontend-mobile/src/utils/creditFlow.test.mjs`
- `frontend-mobile/src/utils/waiverReasonCopy.mjs`
- `frontend-mobile/src/utils/waiverReasonCopy.test.mjs`
- `frontend-mobile/src/utils/depositWaiver.js`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/payment-credit-hidden-3172.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`
- `frontend-mobile/scripts/page-smoke/credit-assessment-disabled-3172.test.jsx`
- `scripts/verify-3172.sh`
- `docs/evidence/3172/plan.md`
- `docs/evidence/3172/evidence.json`
- `docs/evidence/3172/pre-ready-3172.json`
- `docs/evidence/3172/R1-post-order-route.txt`
- `docs/evidence/3172/R2-gate-capability.txt`
- `docs/evidence/3172/R3-payment-entry-hidden.txt`
- `docs/evidence/3172/R4-weapp-post-order.txt`
- `docs/evidence/3172/R5-h5-post-order.txt`
- `docs/evidence/3172/R6-waiver-copy.txt`
- `docs/evidence/3172/R7-checkout-tier-copy.txt`
- `docs/evidence/3172/R8-assessment-fallback.txt`

### Workload

- Size: L
- Basis: 9 个前端实现/测试文件（7 实现 + 3 新增 smoke + 1 新增 runner）+ 1 个纯核心模块下沉 + 8 条证据行（跨 2 端渲染）+ 3 类语义翻转；无 migration、无后端/DB 改动
- Confidence: medium

## Dependencies

- #3170
- #3171

*Model: DeepSeek V4.1 Flash 1017*

