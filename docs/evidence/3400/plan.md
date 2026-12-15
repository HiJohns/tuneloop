## Accepted Plan (Rev 4)

Issue: #3400 — [Bug] H5 会员费支付页缺 membership 装载分支（/pay/calculate 不支持 membership → 注册末跳落「支付数据不存在」）
Checks-Index: v1
Tags: bug, api-contract, doc, code:cross-platform

> **Rev 4 变更（采纳 Plan Gap #4，origin/develop @ b72762700）**：解决 `docs/cases/h5-weapp-differences.md` §2 的 A-row 编号再次冲突——origin/develop 上 **A31=#3491（人脸采样上传离开/取消/恢复）已占用**（commit `a34b8699a`，晚于 Rev 3 基线 `a130a266d`）且必须原样保留；本单会员费等价行改为新增 **A32**（保留 A29=#3372、A30=#3381、A31=#3491 不动）。R6 的断言/token 由 `M3400_DOC_A31_ROW` 更名为 `M3400_DOC_A32_ROW`，并新增 **`M3400_DOC_A31_PRESERVED=1`** 断言 A31（#3491）原文保留（连同既有 `M3400_DOC_C6_PRESERVED=1`）；同步更新 §0 行 10（§2 A1–A31 现状、下一空闲行 A32）、§1.5、Core Update、Verification Matrix R6、G0 Assertions（row count 7→8 / ID set / negative）、Bug Reflection Matrix #7、Input Truth（差异核对/损坏输入拒绝）、Decision Lock D9、Evidence Contract R6、执行顺序 step 6。R1–R5、R7 与其余 Decision Lock 语义不变。

> **Rev 3 变更（采纳 Plan Gap #3，origin/develop @ a130a266d）**：解决 `docs/cases/h5-weapp-differences.md` §2 的 A-row 编号冲突——origin/develop 上 **A29=#3372、A30=#3381 已占用**，本单会员费等价行改为新增 **A31**（保留 A29/A30 不动），R6 的断言/token 由 `M3400_DOC_A30_ROW` 更名为 `M3400_DOC_A31_ROW` 并明确「A29/A30 保留 + A31 = 会员费行」；§0 行 10 更新为对照 §2 A1–A30 现状、下一空闲行 A31；§1.5/Core Update/Verification Matrix R6/Evidence Contract R6/Decision Lock D9/执行顺序同步 A31。R1–R7 与其余 Decision Lock 语义不变。

> **Rev 2 变更（采纳 Plan Gap #2，origin/develop @ b4415e450）**：① `### Files` 补 `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx` 并新增 R7 与 `### 被翻转的既有断言`（#3394 的 membership 用例旧断言要求调 `/pay/calculate`，与 #3400 R3/R4 互斥）；② 修正 §0 行 1/2/3/5/6/7/9/10/14 与 `Input Truth` 的过期行号/现状（#3394 已加入 `missingParams`，`Register.jsx` 行号已变）；③ §1.5 改为 §2 新增 A30 行 + §4 新增 C7（#3400）/C8（#3402）且**保留 C6（#3381）**，R6 的断言/token 同步更名并增加 C6 保留断言。R1–R5 与 Decision Lock D1–D8 语义不变，新增 D9。

> **Analyze 上下文（light 节点，只读）**：本轮未执行 `go build/test`、`npm build/lint/smoke`、`pre-ready`，未创建 worktree；只读 `git show`/`grep`/`gh issue view`/`bash scripts/api-endpoint-check.sh --extract`/`select-checks.sh`。
>
> **检查模块选择（selector 唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,scope:mobile,code:cross-platform,api-contract" --files "frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages/Register.jsx,backend/handlers/wechatpay_prepay.go,docs/cases/h5-weapp-differences.md" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`。
> `WARN:CHECK_UNKNOWN_TAG scope:mobile`、`WARN:CHECK_UNKNOWN_TAG code:cross-platform`（非 `index.tsv` 标签，记录于此，不静默忽略）；`WARN:CHECK_CAP dropped=...`（含 `frontend-diag.md`、`frontend-ui-interaction-check.md`、`render-smoke-check.md`、`core-doc-check.md`、`core-update-audit.md`、`ux-walkthrough.md` 等）。
> 未选中模块不得打开，按内联最小步骤记录：`SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：缺陷已由 §0 行 1–6 的源码/路由定位，无需再诊断）；`SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：渲染证据由 R3/R4 的 `@testing-library` `render(` 用例承担，见 `## Verification Matrix`）；`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档命中 `docs/spec/api/api.md`，已在 `## Core Update` 逐条登记；`docs/spec/ui/ui.md` 无 `/payment` 会员费章节，不涉及冲突）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：新增控件仅复用本页既有按钮/明细，weapp 可达性红线不适用——本次不新增 weapp 界面元素）。

## 0. 现状核对（只读）

| # | 事实 | 证据（可复现命令） |
|---|------|--------------------|
| 1 | H5 支付页**没有** `membership` 装载分支，直接落到 `/pay/calculate`（#3394 已加入 `missingParams`：`membership` 豁免 `id` 必填） | `grep -n "membership" frontend-mobile/src/pages/Payment.jsx` → 仅 `:48-50`（缺参判定注释：`pType !== 'membership'` 豁免 `id`）与 `:403-407`（支付成功后跳转）；取数 effect（`:52-92`）仍把任何非 `appeal` type 交给 `:69` 的 `/pay/calculate` |
| 2 | `/pay/calculate` 的 type switch 无 `membership` → `default` 返回 `40002`「不支持的计算类型，请检查后重试」 | `sed -n 55,103p backend/handlers/payment_calculate.go`（`:55` 支持列表无 membership，`:100-102` `default:` 分支） |
| 3 | H5 注册后跳会员费的**单位是元**且带硬编码默认值 | `frontend-mobile/src/pages/Register.jsx:151-152`：`const fee = result.data?.membership_fee \|\| 99` → `navigate('/payment?type=membership&amount=' + fee)`；后端 `backend/handlers/auth.go:676-694` 读 `system_settings.membership_fee`（**元**，默认 99） |
| 4 | weapp 支付页有 `membership` 分支，且 **`amount` 是分**（两阶段 session 的 `session.Amount`） | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:107-108`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:292` 传 `amount=${amount}`，`amount` 来自 `POST /api/auth/registration-sessions` 的 `Amount`（分，`registration_session_test.go:129` 断言 ¥99 → `9900`） |
| 5 | `POST /api/pay/prepay` 的 `membership` 分支**只走 JSAPI**，无 openid 即 `40002`，无 Native 回退 | `backend/handlers/wechatpay_prepay.go:603-635`（`client.CreateJSAPIOrder` 前 `:616` `if openid == "" { 40002 "membership payment requires open_id" }`） |
| 6 | 非 session 的 membership 金额来自**客户端**（未做服务端定价） | `backend/handlers/wechatpay_prepay.go:249-251`：`baseAmount := models.FromYuan(req.Amount)`；`sessionFlow` 才用 `session.Amount`；`:315` `record.Amount = baseAmount` |
| 7 | rent 家族**已有**本单要对齐的判定形态：无 openid + 非小程序 → Native（`code_url`），小程序 → 显式 `40002` | `backend/handlers/wechatpay_prepay.go:429-478`（`isMiniProgramClient(c)` + `CreateNativeOrder`；`isMiniProgramClient` 定义在 `:675`）；既有断言 `backend/handlers/membership_flow_test.go:458-523`（`TestPrepayRent_NoOpenID_PCNativeFallback`）与 `:390-453`（`TestPrepayRent_WeappNoOpenID_Rejects`：小程序缺 openid → `40002`，文案含「微信支付身份缺失」，且不落支付记录） |
| 8 | 后端既有 membership 断言**不翻转**：显式 `open_id` + 无客户端头 → JSAPI `prepay_id` | `backend/handlers/membership_flow_test.go:106-132`（`open_id: "mem-openid"` → `prepay_id` 非空、`record.Amount=9900`、`Method=jsapi`）；本单的 `payProviderFor` 保持「有 openid → JSAPI」，故该断言不变 |
| 9 | `docs/spec/api/api.md` §8.11.2 记录 prepay 参数与「JSAPI/Native」，**未**记录 membership 的服务端定价与浏览器形态 | `sed -n 5461,5512p docs/spec/api/api.md`（`open_id` 说明、优惠码行为「走正常微信 JSAPI/Native」、响应示例只有 `prepay_id`） |
| 10 | `docs/cases/h5-weapp-differences.md` 无会员费支付条目；§2 现有 A1–A31（A2=H5 Native 扫码 / weapp JSAPI，A2b=两阶段注册 weapp 专属，**A29=#3372、A30=#3381、A31=#3491 已占用**，下一空闲行 **A32**）；§4 有 C1–C6，**C6 已被 #3381 占用**（不可复用），下一空闲行 C7/C8 | `git show origin/develop:docs/cases/h5-weapp-differences.md`：§2 表头 `:22`、A2 `:27`、A2b `:28`、A29 `:55`（#3372）、A30 `:56`（#3381）、A31 `:57`（#3491 人脸采样上传，commit `a34b8699a`）；§4 表头 `:77`、C6 `:87`（#3381 scrollX 已收敛）；`grep -nE '^\| (A29|A30|A31|A32|C6|C7|C8) '` 确认 A29/A30/A31/C6 已占用、A32/C7/C8 未被占用（origin/develop @ b72762700） |
| 11 | weapp 会员费「VIP 权益」卡硬编码「获赠 99 赠点」，且请求不存在的 `/user/points`（真实为 `/user/points/balance`）→ 比例恒回退 0.3 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:107-116`（`/user/points`）、`:700-712`（文案）；`grep -n "user/points" backend/main.go` → 只有 `:812 /user/points/balance`、`:813 /user/points/transactions`。已另立 #3402 |
| 12 | 已绑定微信的顾客在 H5/PC 会拿到 JSAPI `prepay_id`，而 H5 页只处理 `code_url` → 无可用支付方式 | `frontend-mobile/src/pages/Payment.jsx:465-476`（只有 `code_url` 分支，否则弹「无法获取支付参数」）；`backend/handlers/wechatpay_prepay.go:414-424`（rent 家族 openid 存在即 JSAPI，与客户端类型无关）。已另立 #3401 |
| 13 | 端点存在性（Endpoint Table Rule） | `bash scripts/api-endpoint-check.sh --extract` → 含 `POST /api/pay/prepay`、`POST /api/pay/calculate`、`POST /api/auth/register`；对 Rev 3 计划执行 `bash scripts/api-endpoint-check.sh --check docs/evidence/3400/plan.md` → `OK=7 UNKNOWN=0 TOTAL=7` |
| 14 | 本单**有 1 处被翻转的既有断言**（#3394 合入晚于 Rev 1）：`missing-param-terminal-3394.test.jsx` 的 membership 用例期望仍调 `/pay/calculate`，与 R3/R4 互斥 | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx:245-257,289,294`：`renderAt('/payment?type=membership&amount=99', ...)` 后 `expect(urls...some('/pay/calculate')).toBe(true)`；`grep -rn "membership" frontend-mobile/scripts/page-smoke/` 仅命中该文件 `:245-255,289,294` 与 `register-address-3313.test.jsx:36`（注册响应夹具，不受影响）；登记见 `### 被翻转的既有断言`，Verification Matrix/Evidence Contract 行 R7；后端 membership/rent 断言见行 8（保持） |

## 1. 变更设计

### 1.1 新增前端纯函数 `frontend-mobile/src/utils/membershipFee.mjs`

会员费在**服务端是元**（`membership_fee`/`system_settings`），而支付页所有 `amount` 参数与 `data.amount` 一律是**分**（`/pay/calculate` 契约 #1728/#1758；续期页也传分）。单位不一致正是 #1758（100× 扣款）的同型风险，因此换算收敛到单一模块：

```js
// 元（服务端 membership_fee）→ 分；非法/缺失/非正数 → 0（禁止发明价格）
export function membershipFeeCentsFromYuan(raw) { ... }
// URL ?amount= （分）→ 整数分；必须 ^[0-9]+$ 且 > 0，否则 0（拒绝 99.5 / -1 / '' / 99 → 由调用方决定终止态）
export function membershipAmountCentsFromParam(raw) { ... }
```

- 两个函数都是纯函数（无 DOM/无 fetch），`node --test` 覆盖（R2）。
- **禁止**在本模块以外再做元↔分换算（`grep` 断言见 R2 的负例）。

### 1.2 H5 支付页 `frontend-mobile/src/pages/Payment.jsx`

1. 数据 effect 内**新增 membership 分支**（放在 `appeal` 分支之前，用 `// #3400-BEGIN membership` / `// #3400-END membership` 包裹，供 R5 机械剔除）：

```js
if (pType === 'membership') {
  const cents = membershipAmountCentsFromParam(searchParams.get('amount'))
  if (cents > 0) {
    setData({ type: 'membership', title: t('会员入会费'), amount: cents,
              details: { items: [{ label: t('VIP 会员注册'), amount: cents }] }, wallet: null })
  }
  setLoading(false)
  return   // 不请求 /pay/calculate（后端不支持该 type）
}
```

2. `renderDetailsBlock` 新增 `membership` 条目：逐项 `label/amount` + 底部分隔线「合计」（对齐 weapp `Payment.jsx:837-845` 的文案与结构）。
3. 支付动作沿用既有 `doPay`（`order_id: pId` 为空串、`order_type=membership`、`amount= cents/100` 元、`gift_used=0`）；**不改** `doPay`/`afterPaySuccess`（`membership` 成功后已由 `:403-407` 回首页并提示可稍后实名）。
4. 缺失/非法 `amount` → `data` 保持 `null` → 既有终止态「支付数据不存在」（`!data` 分支）；**不引入**任何默认金额。
5. **保留** #3394 已合入的 `missingParams`（`:48-50`：`membership` 豁免 `id` 必填）与 `:115-120` 缺参终止态原样；membership 装载分支放在数据 effect 内 `if (missingParams) return` 之后、`if (pType === 'appeal')` 之前。
6. **同步翻转既有 #3394 断言**（`frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx:245-257,289,294`，见 `### 被翻转的既有断言`）：该文件 R3 块的 membership 段改为
   - 等待页面渲染「会员入会费」（`amount=99` 按分 = ¥0.99，仍是合法正数，不落 `missingParams` 终止态）；
   - 断言渲染窗口内 **0 次** `/pay/calculate` 且 **0 次** `/pay/prepay`（不点击支付时）；
   - `membershipWithoutId` 判定改为「非终止态 + 无 spinner + 出现『会员入会费』+ 0 次 `/pay/calculate`」，并新增 `emit('R3_MEMBERSHIP_NO_CALCULATE=1')`；
   - 保留 `R3_MEMBERSHIP_WITHOUT_ID=1` 与其余缺参/repair-quote/canonical/夹具自检断言不变（只改 membership 块）。

### 1.3 H5 注册页 `frontend-mobile/src/pages/Register.jsx`

```js
// #3400: 会员费（元）→ 分；缺值/非法不发明价格（旧实现 || 99 会替用户编造 ¥99）
const feeCents = membershipFeeCentsFromYuan(result.data?.membership_fee)
if (feeCents > 0) {
  navigate(`/payment?type=membership&amount=${feeCents}`)
} else {
  dialog.alert('注册成功，会员费金额暂不可用，请稍后联系客服完成会员支付')
  navigate('/', { replace: true })
}
```

（当前 `Register.jsx` 的旧逻辑位于 `:151-152`，`|| 99` 与本方案相反，按上述替换。）

### 1.4 后端 `backend/handlers/wechatpay_prepay.go`

1. **单一判定**（放 `isMiniProgramClient` 附近，作为 provider 选择的唯一 owner）：

```go
const (
    payProviderJSAPI  = "jsapi"
    payProviderNative = "native"
    payProviderReject = "reject" // 小程序缺 openid：无二维码可扫，必须显式拒绝
)

// payProviderFor 决定 provider：有 openid → JSAPI；无 openid + 小程序 → 拒绝；
// 无 openid + 浏览器/PC → Native（#3400，对齐 rent 家族既有口径）。
func payProviderFor(isMiniProgram bool, openid string) string
```

2. `membership` 分支改为按 `payProviderFor(isMiniProgramClient(c), openid)` 分派（`openid` 先按既有规则从 `session.OpenID` 回填；**不新增 IAM 回填**，避免把 H5 已绑定顾客推回 JSAPI——见 #3401）：
   - `reject`：保持既有 `40002`「membership payment requires open_id」+ 日志（weapp 语义不变）；
   - `native`：`client.CreateNativeOrder`（`Description: "会员入会费"`）→ `record.Method="native"`、`record.CodeURL`、响应 `{out_trade_no, code_url}`；
   - `jsapi`：既有 `CreateJSAPIOrder` 分支逐字保留。
3. **非 session membership 服务端定价**（消除「客户端金额可被改写」的新入口）：

```go
baseAmount := models.FromYuan(req.Amount)
if sessionFlow {
    baseAmount = session.Amount
} else if req.OrderType == "membership" {
    // #3400: 会费由服务端定价（system_settings.membership_fee，元→分）；客户端金额忽略
    baseAmount = models.FromYuan(getMembershipFee(db))
}
```

   `getMembershipFee` 已存在（`backend/handlers/registration_helpers.go:390-403`，与 `auth.go:676-682` 同一查询口径），优惠码在此 `baseAmount` 上重算（既有 `resolveCouponPricing` 逻辑不变）。

### 1.5 文档

- `docs/cases/h5-weapp-differences.md`：
  - §2「可被接受差异清单」在现有 **A31（#3491，必须原样保留）** 之后新增一行 **A32**「会员费支付（#3400）→ H5 Native 扫码 / weapp JSAPI，均服务端定价」；**不得**修改/覆盖 A29（#3372）、A30（#3381）或 A31（#3491）；
  - §2 A2 行追一句「H5 必须拿到 `code_url`；服务端返回 JSAPI `prepay_id` 时 H5 无可用支付方式（见 #3401）」；
  - §4「已知真分歧 / 收敛中」在现有 **C6（#3381，必须原样保留）** 之后新增 **C7**（本单收敛：H5 会员费装载 + Native 回退 + 服务端定价，关联 #3400）与 **C8**（收敛中：会员费权益卡差异，关联 #3402）；**不得**新增第二个 C6。
- `docs/spec/api/api.md` §8.11.2（当前位于第 5461 行起）：新增
  - `membership` 非 session 金额 **服务端定价**（`system_settings.membership_fee`，元→分，客户端 `amount` 被忽略）；
  - 浏览器/PC 客户端 `membership` 返回 `code_url`（Native 扫码），响应示例补 `code_url` 形态；小程序缺 openid 仍 `40002`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 属 `AGENTS.md` §Core Documents 的 API 接口文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §8.11.2「创建预付支付」只写 `open_id`（仅 JSAPI，可选）与「走正常微信 JSAPI/Native」，**未**说明 `membership` 的定价权威与浏览器形态；响应示例只有 `prepay_id` | §8.11.2 增两段（`membership` 非 session 金额服务端定价；浏览器/PC `membership` 返回 `code_url`）+ 响应示例补 Native 形态 | #3400 后 `membership` 出现新的响应分支（`code_url`）与新的定价权威（服务端 `system_settings.membership_fee`）；不登记则契约与实现相反（前端/其他调用方会继续按客户端金额传值） |
| `docs/cases/h5-weapp-differences.md` | §4 有 C1–C6（**C6=#3381 已占用**）；§2 有 A1–A31（**A29=#3372、A30=#3381、A31=#3491 已占用**），A2/A2b 未涉及会员费页 | §2 新增 **A32** 行 + A2 追注 + §4 新增 C7/C8（**保留 C6、保留 A29/A30/A31**） | AGENTS.md「H5 ↔ weapp 强制同步要求」：本单消灭一条真分歧（C7=#3400），并把新发现的两条登记（#3401 记入 A2 追注、#3402 登记为 C8）；C6 属于 #3381 不可覆盖，A29/A30/A31 亦不可覆盖 |

## 语义变更：被翻转的既有断言（AGENTS.md §语义变更，强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx:245-257,289,294` | `/payment?type=membership&amount=99`（无 `id`）渲染后**仍请求 `/pay/calculate`**：`waitFor(() => expect(urls.slice(membershipMark).some((u) => u.includes('/pay/calculate'))).toBe(true))`，且 `R3_MEMBERSHIP_WITHOUT_ID=1` 以「非终止态 + 无 spinner + 发出 `/pay/calculate`」判定 | 同一入口必须**渲染「会员入会费」页**（`amount=99` 按 D2=分 → `¥0.99`），**不请求 `/pay/calculate`** 且渲染时不请求 `/pay/prepay`；`R3_MEMBERSHIP_WITHOUT_ID=1` 以「非终止态 + 无 spinner + 出现『会员入会费』+ 0 次 `/pay/calculate`」判定，并新增 `R3_MEMBERSHIP_NO_CALCULATE=1` | #3400 目标语义（D1/D2）：`membership` 不经 `/pay/calculate`（后端无该 case → `40002` → 终止态「支付数据不存在」），改由 H5 页直接装载金额（R3/R4）。旧断言把 bug 形态钉为预期，不翻转则 `npm run smoke` 与 R3 `M3400_CALCULATE_CALLS=0` 互斥；证据行 R7（负例：恢复旧 `toBe(true)` 断言 → 修复版不调 calculate → vitest 失败） |

**禁止**：保留与新语义相反的断言、只改 `evidence.json` 而不重跑 artifact。除上表 membership 块外，`missing-param-terminal-3394.test.jsx` 的缺参终止态 / repair-quote / canonical 接线 / 夹具自检断言必须保持原样（`R1_*`/`R2_*`/`R3_PAYMENT_WITH_PARAM`/`R3_REPAIR_QUOTE_WITH_PARAM`/`R3_CANONICAL_ROUTES_WIRED` 均不变）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端：`payProviderFor` 单一判定 + membership 浏览器 Native 回退 + 非 session 服务端定价（客户端金额被忽略）+ 小程序缺 openid 仍 40002 + JSAPI 路径不回归 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/membership_prepay_3400_test.go` | `bash scripts/verify-3400.sh r1`（真实 `POST /api/pay/prepay` 路由 + `testutil.MakeCustomer` 顾客上下文 + 桩支付客户端） | ① 浏览器（无 `X-Client-Platform`）、无 openid、`membership`、客户端 `amount=0.01`；② 同上但 `system_settings.membership_fee=199`；③ `X-Client-Platform: weapp`、无 openid、无 session；④ 显式 `open_id` + 浏览器 | backend（Go 测试，httptest） | `M3400_H5_CODEURL=1`、`M3400_H5_METHOD_NATIVE=1`、`M3400_H5_RECORD_AMOUNT_CENTS=9900`、`M3400_H5_CLIENT_AMOUNT_CENTS=1`、`M3400_SETTING_PRICE_CENTS=19900`、`M3400_WEAPP_REJECT_CODE=40002`、`M3400_WEAPP_RECORDS=0`、`M3400_JSAPI_PREPAYID_PRESENT=1`、`M3400_PROVIDER_ROWS=4`、`M3400_RG_LEGACY_REJECT=1` | `docs/evidence/3400/R1-membership-prepay.txt` |
| R2 前端纯函数：元→分 / URL 分解析（非法值返回 0，绝不发明金额） | `frontend-mobile/src/utils/membershipFee.mjs`、`frontend-mobile/src/utils/membershipFee3400.test.mjs` | `bash scripts/verify-3400.sh r2`（`cd frontend-mobile && node --test src/utils/membershipFee3400.test.mjs`） | 输入 `99`/`'199.50'`/`'abc'`/`''`/`null`/`0`/`-5`；URL 参数 `'9900'`/`'0'`/`'99.5'`/`'-9900'` | frontend（Node 纯函数，无 DOM） | `M3400_FEE_YUAN_99=9900`、`M3400_FEE_YUAN_STRING=19950`、`M3400_FEE_INVALID=0`、`M3400_PARAM_CENTS_9900=9900`、`M3400_PARAM_FRACTION=0`、`M3400_PARAM_NEGATIVE=0` | `docs/evidence/3400/R2-fee-units.txt` |
| R3 H5 会员费支付页正向：装载「会员入会费 / VIP 会员注册 / 合计 ¥99.00」，**不请求** `/pay/calculate`；点击支付提交 `order_type=membership` + 空 `order_id` + `amount=99` 元，`code_url` 回来后渲染二维码浮层 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/utils/membershipFee.mjs`、`frontend-mobile/scripts/page-smoke/payment-membership-3400.test.jsx` | `bash scripts/verify-3400.sh r3`（`@testing-library` `render(` + `fireEvent`，路由 `/payment?type=membership&amount=9900`） | 顾客 token；fetch mock 记录所有请求；prepay 返回 `{out_trade_no, code_url}` | H5（jsdom + 项目 `taro-shim`） | `M3400_RENDER_TITLE=1`、`M3400_RENDER_ITEM=1`、`M3400_RENDER_TOTAL_CENTS=9900`、`M3400_CALCULATE_CALLS=0`、`M3400_PREPAY_ORDER_TYPE_MEMBERSHIP=1`、`M3400_PREPAY_ORDER_ID_EMPTY=1`、`M3400_PREPAY_AMOUNT_YUAN=99`、`M3400_PREPAY_QR_OVERLAY=1` | `docs/evidence/3400/R3-h5-membership-render.txt` |
| R4 H5 会员费终止态：缺 `amount` / `amount=0` / 小数 `amount=99.5` 一律「支付数据不存在」，且**不请求** `/pay/calculate`、不渲染支付按钮 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/utils/membershipFee.mjs`、`frontend-mobile/scripts/page-smoke/payment-membership-3400.test.jsx` | `bash scripts/verify-3400.sh r4`（同文件 `-t 'M3400N'` 过滤；`render(` + `screen` 断言） | 三种非法 `amount`（缺失/0/小数） | H5（jsdom） | `M3400_TERMINAL_MISSING=1`、`M3400_TERMINAL_ZERO=1`、`M3400_TERMINAL_FRACTION=1`、`M3400_CALCULATE_CALLS_NEG=0` | `docs/evidence/3400/R4-h5-terminal.txt` |
| R5 红绿实证：机械剔除 `#3400-BEGIN/END` 分支的页面副本必须**判红**（回到 `/pay/calculate` → 终止态），修复版同断言**判绿** | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-membership-3400-defect.spec.jsx`、`scripts/verify-3400.sh` | `bash scripts/verify-3400.sh r5`（生成 `PaymentAuditDefect.jsx` 副本 → `vitest run` 期望非 0 → 清理；再用修复版跑同一断言） | 缺陷副本：`membership` 分支被删除；修复版：分支存在 | H5（jsdom） | `M3400_RG_DEFECT_RC=1`（缺陷副本 vitest 退出非 0）、`M3400_RG_DEFECT_CALCULATE_CALLS=1`（缺陷副本确实回落到 calculate）、`M3400_RG_FIXED_CALCULATE_CALLS=0`（修复版 0 次） | `docs/evidence/3400/R5-redgreen.txt` |
| R6 文档收口：`h5-weapp-differences` §2 新增 A32 会员费等价行 + A2 追注 + §4 登记 C7（已收敛 #3400）/C8（#3402）且保留 C6（#3381）与 A29（#3372）/A30（#3381）/A31（#3491）；`api.md` §8.11.2 登记服务端定价与 Native 形态 | `docs/cases/h5-weapp-differences.md`、`docs/spec/api/api.md`、`scripts/verify-3400.sh` | `bash scripts/verify-3400.sh r6`（`grep -cF` / `awk` 段内断言） | 修后工作树 | 文档（静态） | `M3400_DOC_C7=1`、`M3400_DOC_C8=1`、`M3400_DOC_C6_PRESERVED=1`、`M3400_DOC_A2_NOTE=1`、`M3400_DOC_A32_ROW=1`、`M3400_DOC_A31_PRESERVED=1`、`M3400_DOC_API_PRICE=1`、`M3400_DOC_API_NATIVE=1` | `docs/evidence/3400/R6-docs.txt` |
| R7 翻转既有断言：`missing-param-terminal-3394.test.jsx` 的 membership 用例由「期望 `/pay/calculate`」翻转为「渲染会员入会费页、非终止态、无 spinner、不请求 `/pay/calculate` 与 `/pay/prepay`」 | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`scripts/verify-3400.sh` | `bash scripts/verify-3400.sh r7`（`npx vitest run --config vitest.config.js scripts/page-smoke/missing-param-terminal-3394.test.jsx`，映射 `R3_MEMBERSHIP_WITHOUT_ID` 与新增 `R3_MEMBERSHIP_NO_CALCULATE`） | 入口 `/payment?type=membership&amount=99`（无 `id`）+ 顾客 token；同 R3 mock | H5（jsdom） | `M3400_FLIPPED_3394_PASS=1`、`M3400_FLIPPED_3394_MEMBERSHIP_WITHOUT_ID=1`、`M3400_FLIPPED_3394_NO_CALCULATE=1` | `docs/evidence/3400/R7-flipped-3394.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `testfixtures.SetupTestDB` + `users{iam_sub=<uuid>, role=USER}` + `system_settings{membership_fee=99}`（第二例 199）；客户端桩 `CreateNativeOrder → CodeURL=weixin://wxpay/bizpayurl?pr=stub3400`、`CreateJSAPIOrder → PrepayID=stub_prepay_3400`；请求体 `{"order_type":"membership","amount":0.01}`（浏览器无需头；小程序带 `X-Client-Platform: weapp`；JSAPI 带 `open_id`） | `router.POST("/api/pay/prepay", PrepayOrder)`（与生产 `userOptionalAuth` 组同装配：`testutil.MakeCustomer` 注入顾客 claims） | `docs/evidence/3400/R1-membership-prepay.txt`（文本） |
| R2 | 纯函数入参矩阵：`99`、`'199.50'`、`'abc'`、`''`、`null`、`0`、`-5`、`'9900'`、`'99.5'`、`'-9900'` | `cd frontend-mobile && node --test src/utils/membershipFee3400.test.mjs` | `docs/evidence/3400/R2-fee-units.txt`（文本） |
| R3 | `installFetchMock()` + 包装后的 `fetch` 记录 URL；路由 `/payment?type=membership&amount=9900`；顾客 token（`customerToken()`）；prepay mock 返回 `{code:20000,data:{success:true,data:{out_trade_no:'mem3400',code_url:'weixin://wxpay/bizpayurl?pr=mock'}}}` | `render(<MemoryRouter><Routes><Route path="/payment" element={<Payment/>}/></Routes></MemoryRouter>)`（`@testing-library`，真实 `Payment.jsx`） | `docs/evidence/3400/R3-h5-membership-render.txt`（文本） |
| R4 | 同上 mock；路由 `/payment?type=membership`、`/payment?type=membership&amount=0`、`/payment?type=membership&amount=99.5` | 同 R3（三条 `render(` 用例） | `docs/evidence/3400/R4-h5-terminal.txt`（文本） |
| R5 | 由 `scripts/verify-3400.sh r5` 生成 `frontend-mobile/src/pages/PaymentAuditDefect.jsx`：删除 `#3400-BEGIN … #3400-END` 区间（成员分支消失），其余逐字节不变；同一 mock 与路由 | `vitest run --config vitest.config.js scripts/page-smoke/payment-membership-3400-defect.spec.jsx`（缺陷副本断言「不调用 calculate」→ 期望失败） | `docs/evidence/3400/R5-redgreen.txt`（文本） |
| R6 | 仓库内 `docs/cases/h5-weapp-differences.md` 与 `docs/spec/api/api.md` 真身（修后） | `bash scripts/verify-3400.sh r6`（`grep -cF` 段内计数） | `docs/evidence/3400/R6-docs.txt`（文本） |
| R7 | 现有 `missing-param-terminal-3394.test.jsx` R3 块（顾客 token；`installFetchMock`；入口 `/payment?type=membership&amount=99` 无 `id`；`urls` 记录渲染窗口请求；`amount=99` 分 → ¥0.99） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/missing-param-terminal-3394.test.jsx`（由 `verify-3400.sh r7` 包装并映射 token） | `docs/evidence/3400/R7-flipped-3394.txt`（文本） |

### Assertions

- headers：7 条产物首行严格为 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- row count：R1 10 个 token、R2 6 个、R3 8 个、R4 4 个、R5 3 个、R6 8 个、R7 3 个；每条产物恰好 1 行 `RESULT:` 尾行。
- ID set：R1 `{M3400_H5_CODEURL, M3400_H5_METHOD_NATIVE, M3400_H5_RECORD_AMOUNT_CENTS, M3400_H5_CLIENT_AMOUNT_CENTS, M3400_SETTING_PRICE_CENTS, M3400_WEAPP_REJECT_CODE, M3400_WEAPP_RECORDS, M3400_JSAPI_PREPAYID_PRESENT, M3400_PROVIDER_ROWS, M3400_RG_LEGACY_REJECT}`；R2 `{M3400_FEE_YUAN_99, M3400_FEE_YUAN_STRING, M3400_FEE_INVALID, M3400_PARAM_CENTS_9900, M3400_PARAM_FRACTION, M3400_PARAM_NEGATIVE}`；R3 `{M3400_RENDER_TITLE, M3400_RENDER_ITEM, M3400_RENDER_TOTAL_CENTS, M3400_CALCULATE_CALLS, M3400_PREPAY_ORDER_TYPE_MEMBERSHIP, M3400_PREPAY_ORDER_ID_EMPTY, M3400_PREPAY_AMOUNT_YUAN, M3400_PREPAY_QR_OVERLAY}`；R4 `{M3400_TERMINAL_MISSING, M3400_TERMINAL_ZERO, M3400_TERMINAL_FRACTION, M3400_CALCULATE_CALLS_NEG}`；R5 `{M3400_RG_DEFECT_RC, M3400_RG_DEFECT_CALCULATE_CALLS, M3400_RG_FIXED_CALCULATE_CALLS}`；R6 `{M3400_DOC_C7, M3400_DOC_C8, M3400_DOC_C6_PRESERVED, M3400_DOC_A2_NOTE, M3400_DOC_A32_ROW, M3400_DOC_A31_PRESERVED, M3400_DOC_API_PRICE, M3400_DOC_API_NATIVE}`；R7 `{M3400_FLIPPED_3394_PASS, M3400_FLIPPED_3394_MEMBERSHIP_WITHOUT_ID, M3400_FLIPPED_3394_NO_CALCULATE}`；不得出现计划外 token。
- title/section order：R3 页面文案顺序为「支付确认（页头）→ 会员入会费 → VIP 会员注册 → 合计」；R3 二维码浮层文案「微信扫码支付」（`PayQrOverlay`）。
- derived values：`M3400_RENDER_TOTAL_CENTS = 9900`（`formatCents(9900)` = `99.00`）；`M3400_PREPAY_AMOUNT_YUAN = cents/100 = 99`；R1 的 `M3400_H5_RECORD_AMOUNT_CENTS` 必须等于服务端 `getMembershipFee`（99→9900），**不等于**客户端提交的 1 分。
- provenance：产物必须由 fix commit 之后的干净 tracked 工作树生成（`dirty=false` 只看 tracked）。
- negative：`M3400_CALCULATE_CALLS=0` / `M3400_CALCULATE_CALLS_NEG=0` / `M3400_RG_FIXED_CALCULATE_CALLS=0` 证明修复后的会员费路径**不再**触碰 `/pay/calculate`；`M3400_FLIPPED_3394_NO_CALCULATE=1` 证明翻转后的 #3394 用例同样断言零 calculate，且恢复旧断言（期望 `/pay/calculate` 为 true）时 `M3400_FLIPPED_3394_PASS` 变 0（旧行为已不再发生）；`M3400_DOC_C6_PRESERVED=1` 证明未覆盖 #3381 的 C6；`M3400_DOC_A32_ROW=1` 证明会员费等价行使用空闲编号 A32（不覆盖已占用的 A29/A30/A31），`M3400_DOC_A31_PRESERVED=1` 证明未覆盖 #3491 的 A31，且负例检查确认 A29/A30/A31 原文保留；`M3400_WEAPP_RECORDS=0` 证明小程序缺 openid 时**不**落支付记录、不静默降级；`M3400_RG_DEFECT_CALCULATE_CALLS=1` 证明缺陷副本确实回落到 calculate（断言集可判红）；`M3400_RG_LEGACY_REJECT=1` 证明修前判定（无 openid 一律拒绝）与修复版判定不同源。
- language：产物说明行中英均可；token 行与 `RESULT:` 行逐字一致；页面文案必须为中文（「会员入会费」「VIP 会员注册」「支付数据不存在」），不得出现英文占位。

## Bug Reflection Matrix

| # | symptom（现象） | trigger（触发） | root cause（根因） | test blind spot（测试盲区） | same-class paths（同族路径） | fix layer（修复层） | red-green（红绿） | prevention（防复发） |
|---|---|---|---|---|---|---|---|---|
| 1 | H5 注册成功后跳会员费支付，页面只显示「支付数据不存在」，注册漏斗最后一跳断掉 | H5 注册成功 → `navigate('/payment?type=membership&amount=99')` | `Payment.jsx` 没有 `membership` 装载分支，把该 type 交给只支持订单类的 `/pay/calculate`（`default → 40002`） | `page-smoke` 原有 #3394 membership 用例把「仍调 `/pay/calculate`」钉为预期（旧断言，R7 翻转）；无「不调 calculate」的 membership 用例；后端 `calculate` 也没有「未知 type」与「已知 type」的对照断言 | `frontend-mobile/src/pages/Payment.jsx`（唯一 H5 支付页）；weapp 副本已有分支 | 前端页面（数据装载）+ 后端 prepay（Native 回退） | 缺陷副本（剔除分支）→ calculate 被调用，断言判红（R5）；修复版 0 次（R3/R7） | 语义变更必须翻转既有断言（R7）；每个 prepay/calculate 支持的 type 必须有对应页面分支的渲染用例（R3/R4） |
| 2 | 会员费金额可能被展示成 ¥0.99（元当分）或用户改写 URL 后用 1 分钱买会员 | 跳转方把元传进「分」参数 / 手工改 `?amount=` | 单位契约分散：`/auth/register` 返回**元**，支付页 `amount` 一律**分**；旧代码 `|| 99` 还替用户编造价格 | 无「元→分」纯函数与用例；无 `amount` 非法值用例 | `Register.jsx:151-152`、`Payment.jsx`（rent/renewal 传分） | 前端纯函数 `membershipFee.mjs` + 后端服务端定价 | R2 断言 99→9900、`'abc'`→0；R1 断言客户端 1 分被服务端 9900 覆盖 | 单位换算单一模块 + 服务端定价（客户端金额不参与计费） |
| 3 | H5 会员费页点了「微信支付」无反应/报错 | prepay 对浏览器也要求 openid（`membership payment requires open_id`） | prepay 的 `membership` 分支只有 JSAPI，无 `isMiniProgramClient` 分派（rent 家族已有） | 后端无「membership + 浏览器 + 无 openid」用例；只有 rent 的 `TestPrepayRent_NoOpenID_PCNativeFallback` | `wechatpay_prepay.go` 的 `renewal`（无 Native）、rent 家族（已有 Native，作为基准） | 后端 prepay（provider 判定单一 owner `payProviderFor`） | R1 浏览器 → `code_url`；小程序 → `40002` 且不落记录 | 新 payment type 必须复用 `payProviderFor`，并由矩阵单测锁 4 组输入 |
| 4 | 小程序端缺 openid 时若静默降级 Native，用户「付不到款却以为已发起」 | 小程序无 openid | 降级策略缺客户端能力判定 | 无「小程序 + 无 openid + membership」用例 | rent 家族（已有显式拒绝，2026-09-06 事故口径） | 后端 prepay | R1 `M3400_WEAPP_REJECT_CODE=40002` + `M3400_WEAPP_RECORDS=0` | 拒绝分支必须同时断言「HTTP code」与「无支付记录落库」 |
| 5 | 会员费金额与后台配置不一致（改配置不生效） | 运维改 `system_settings.membership_fee` | 非 session 路径以前用客户端金额，配置只在注册响应里体现 | 无「配置 199 → prepay 按 199 计费」用例 | `sessionFlow`（服务端定价，已是正确形态） | 后端 prepay | R1 `M3400_SETTING_PRICE_CENTS=19900` | 计费权威单点：`getMembershipFee` + `FromYuan` |
| 6 | 会员费页与 weapp 文案/结构不一致（明细缺合计） | H5 首次具备该页 | H5 `renderDetailsBlock` 无 `membership` 分支 | 无左右端文案对照 | weapp `Payment.jsx:838-852`（基准） | 前端页面 | R3 `M3400_RENDER_ITEM`/`M3400_RENDER_TOTAL_CENTS` | 文案对齐 weapp 既有串；跨端差异变动必须登记 `h5-weapp-differences.md`（R6） |
| 7 | 跨端差异被静默引入（H5 页新增，权益卡未同步） | 只修一端 | 无强制同步检查（文档未登记） | 无「新增差异必须有 §4 条目」的静态断言 | `docs/cases/h5-weapp-differences.md` §2/§4 | 文档 | R6 `M3400_DOC_C7`/`M3400_DOC_C8`/`M3400_DOC_A2_NOTE`/`M3400_DOC_A32_ROW`/`M3400_DOC_A31_PRESERVED`/`M3400_DOC_C6_PRESERVED` | 计划期先登记差异（A32 + C7/C8，保留 A29/A30/A31/C6）+ R6 静态断言 |
| 8 | 已绑定微信的 H5/PC 顾客仍可能拿到 JSAPI 参数（本单未收口，另立） | 顾客在微信侧绑定过账号后转 H5 支付 | provider 选择按 openid 存在性而非客户端能力 | 无「浏览器 + openid」用例 | rent 家族、`renewal` | 本单不扩张（#3401） | 本单只锁 membership 的浏览器分支；#3401 需补 4 组矩阵 | Out of Scope 显式登记 + Issue #3401 |

## Input Truth & Tool Preflight

- **Source of truth**：① 端点与装配以 `backend/main.go`（`:783 userOptionalAuth.POST("/pay/prepay", handlers.PrepayOrder)`、`:225 public settings`、`:188 auth/register`）为准；② 前端路由以 `frontend-mobile/src/App-H5.jsx:296`（`/payment` → `ProtectedRoute`）与 `:327`（`/register` → `GuestRoute`）为准；③ 单位契约以 `docs/spec/api/api.md` §8.11.1/§8.11.2（`amount` 分为客户端契约、prepay 提交为元）为准；④ weapp 基准以 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:107-116/700-712/825-845` 为准；⑤ 会员费来源以 `backend/handlers/registration_helpers.go:390-403`（`getMembershipFee`）与 `backend/handlers/auth.go:676-694` 为准；⑥ 既有 #3394 断言以 `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx:245-257,294` 为准（membership 块必须翻转，见 `### 被翻转的既有断言` / R7）。
- **差异核对**：开工先在 worktree 内 `git fetch origin --prune`，再 `git show origin/develop:frontend-mobile/src/pages/Payment.jsx | grep -n "membership\|missingParams"`、`git show origin/develop:backend/handlers/wechatpay_prepay.go | grep -n "case \"membership\""`、`git show origin/develop:frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx | grep -n "membership"`、`git show origin/develop:docs/cases/h5-weapp-differences.md | grep -nE '^\| (A29|A30|A31|A32|C6|C7|C8) '`；若行号/形态与 §0 不一致（例如已有他人改动补了该分支/#3394 断言已变/§2 A32 或 §4 编号 C7/C8 已被占用/§2 A29/A30/A31 原文被覆盖）→ 停止并按 `plan_gap` 回 Architect，**不猜**。
- **损坏输入拒绝**：`grep -c` 为 0 不当作「干净」；R6 先断言 C7/C8/API 三段文案与 C6/A31 保留**存在**（各 ≥1），再断言计数区间；`contract-tokens.sh` 缺失或不可执行 → 直接非 0（不 `|| true`）。
- **工具预检**：前端用仓库既有 `vitest`（`frontend-mobile/vitest.config.js`，`include: scripts/page-smoke/**/*.test.jsx`）+ `node --test`（`src/utils/*.test.mjs` 既有形态）；R7 定向运行 `missing-param-terminal-3394.test.jsx`（`npm run smoke` 会一并跑全量 page-smoke 用例）；后端用 `testfixtures.SetupTestDB` + `testutil.MakeCustomer` + `wechatpay.SetClientForTesting`（**不新增依赖**）；go 命令经 `heavy-run.sh`（host 锁只覆盖单条命令）；`go test -run` 选择器实现期先用 `-list` 确认非空（零匹配判红）。
- **盲区与手工步骤**：jsdom 不执行真实微信渲染/真机扫码；真实扫码支付与会员等级激活的端到端归验收阶段（`waitForConfirm`）人工复核，本计划不声称已覆盖；`/pay/query` 轮询到 paid 后的等级激活由既有 `applySideEffects`（`wechatpay_callback.go:363-395`）承担，本单不改。
- **核心文档一致性**：命中 `docs/spec/api/api.md` → 已在 `## Core Update` 逐条登记；`docs/spec/ui/ui.md` 无 `/payment` 会员费章节（`grep -n "会员入会费" docs/spec/ui/ui.md` → 0），故无冲突、不改；`docs/cases.md`/`docs/spec/features.md` 不涉及会员费页装载细节。
- **检查模块**：见文首 selector 输出（含 2 个 `WARN:CHECK_UNKNOWN_TAG` 与 `WARN:CHECK_CAP`），未选中模块按内联最小步骤记录。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**：H5 会员费页必须能完成支付（Native 扫码），金额以**分**为页面契约单位，终止态仅在 `amount` 缺失/非法时出现 | Architect（本单） | #3400 正文「修复方向 1/2」+ A2（H5=Native 扫码）；`historical_baseline`（URL 传元、`\|\| 99` 默认值）只作被禁对象 | 若 Owner 要求 H5 会员费必须走 JSAPI/公众号支付 → 回 Architect 重写合同（需公众号 JSAPI 配置，另立） |
| D2 URL `amount` 单位 = **分**（与 `calculate`/续期一致）；Issue 正文示例 `amount=99` 视为 `historical_baseline`（元形态），不作验收依据 | Architect（本单） | weapp 两阶段 session 的 `Amount` 即分（`registration_session_test.go:129`）；H5 其他 type 全为分 | 若审计要求保留元形态 → 必须同时改 `/pay/calculate` 与续期页，属跨单口径变更，回 Architect |
| D3 会员费**计费权威 = 服务端**（`system_settings.membership_fee` → 分）；客户端 `amount` 仅用于展示与优惠码预览 | Architect（本单） | 支付完整性（URL 可改）；`api.md` §8.11.2 既有「客户端金额不可信」表述 | 若产品要求「页面展示价即扣款价」的强一致（含直接输入 URL），需新增只读 fee 接口，另立 Issue |
| D4 `payProviderFor` 是 provider 选择**单一 owner**；本单只给 `membership` 接上，`rent` 家族/`renewal` 的迁移另立 | Architect + Owner | rent 家族已有等价内联逻辑（R1 的 `TestPrepayRent_NoOpenID_PCNativeFallback` 锁基准）；`renewal` 的 Native 缺口与「浏览器拿到 JSAPI」缺口合并为 #3401 | 若 Owner 要求本单一次收口全部分支 → 需重写矩阵（新增 4+ 行）并把 Size 提升/拆分 |
| D5 红绿实证 = 机械缺陷副本（剔除 `#3400-BEGIN/END` 区间）+ 后端判定 canary；不依赖跨版本双构建 | Architect（本单） | 页面渲染缺陷可在同进程机械复现；后端「修前 = 无 openid 一律拒绝」可用 canary 表达 | 若审计要求真·修前 commit 复跑 → 增加 `git worktree` 双构建取证行（重命令，需降级其它行） |
| D6 全量回归归属：本单是独立 Issue（正文无 `Parent:`），`go build ./...` + `go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 + 前端定向用例 | Architect（本单） | `pre-ready-check.sh` P5 定义；P20 反向校验证据不得含全量套件痕迹 | P5 失败按 `plan_gap` 回 Architect；禁止把全量命令写进合同行 |
| D7 合同证据需**两轮**生成：`verify_lib_finish` 对账整张合同，首轮兄弟产物缺失会输出 `RESULT: FAIL`（预期），全部行跑完后再整体复跑一遍 | Architect（本单） | `scripts/verify-lib.sh` 的 `verify_lib_finish` → `contract-tokens.sh --verify` | 若只跑一轮即红 → 按 `MISS:`/`VALUE_MISMATCH:` 定位并整体复跑，不得手改产物 |
| D8 检查模块标签 `scope:mobile` / `code:cross-platform` 未在 `index.tsv` → 记录于文首，不当作已读模块 | Architect（本单） | selector 输出 `WARN:CHECK_UNKNOWN_TAG` | 若审计要求补标签 → 另立 opencode 配置 Issue，不在本单改 `index.tsv` |
| D9 被翻转的既有断言 = `missing-param-terminal-3394.test.jsx` 的 membership 块（旧：期望 `/pay/calculate`；新：不请求 `/pay/calculate`、不落缺参终止态、渲染「会员入会费」）；编号映射 = **§2 A29 保留 #3372、A30 保留 #3381、A31 保留 #3491、A32=#3400（会员费等价行）**；**§4 C6 保留 #3381、C7=#3400、C8=#3402**；`amount=99` 按 D2 为 99 分（¥0.99，合法正数） | Architect（本单） | AGENTS.md「语义变更：必须翻转旧断言」；origin/develop @ b72762700 上 A29/A30/A31 与 C6 已被 #3372/#3381/#3491/#3381 占用（A31 由 `a34b8699a` 新增）；R7 负例（恢复旧断言 → `M3400_FLIPPED_3394_PASS` 变 0） | 若审计要求保留旧断言 → 与 R3 `M3400_CALCULATE_CALLS=0` 互斥，回 Architect 重写合同；若 §2/§4 编号需另映射 → 同步改 R6 token 与执行顺序 |

## Out of Scope

- **不改 `POST /api/pay/calculate`**：不新增 `membership` case（Issue 正文 Out of Scope；若产品要求服务端算价走 calculate，另立后端口径 Issue）。
- **不改 `/auth/register` 返回的 `membership_fee`**（仍为元；本单只在前端做单点换算）。
- **不迁移 rent 家族/`renewal` 的 provider 选择**：浏览器拿到 JSAPI `prepay_id`、`renewal` 无 Native 回退 → #3401（D4）。
- **不实现会员费页「VIP 权益」提示卡**：weapp 侧硬编码「获赠 99 赠点」+ 请求不存在的 `/user/points` → #3402（D4 同源：先登记差异 C8，再收敛）。
- **不改 #3394 测试文件中 membership 以外的任何断言**（缺参终止态、repair-quote、canonical 接线、夹具自检保持原样；只翻转 membership 块，见 D9/R7）。
- **不改 weapp 支付页实现**（`frontend-mobile/src/pages-weapp/payment/Payment.jsx` 本单零改动）：两阶段注册 `session_id` 语义（#1663/#1678）保持原样。
- **不改会员等级激活/赠点逻辑**（`applySideEffects` membership 分支、`grantRegistrationRewards`）。
- **不做真机/真实微信扫码验证**：属验收阶段人工复核（`waitForConfirm`），本计划不声称覆盖。
- **不新增 db 迁移/模型字段**：无 DDL、无 `models/**` 改动。

## Dependencies

无

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3400.sh r1 > docs/evidence/3400/R1-membership-prepay.txt 2>&1` | `docs/evidence/3400/R1-membership-prepay.txt` | `M3400_H5_CODEURL=1`、`M3400_H5_METHOD_NATIVE=1`、`M3400_H5_RECORD_AMOUNT_CENTS=9900`、`M3400_H5_CLIENT_AMOUNT_CENTS=1`、`M3400_SETTING_PRICE_CENTS=19900`、`M3400_WEAPP_REJECT_CODE=40002`、`M3400_WEAPP_RECORDS=0`、`M3400_JSAPI_PREPAYID_PRESENT=1`、`M3400_PROVIDER_ROWS=4`、`M3400_RG_LEGACY_REJECT=1` | `1` / `1` / `9900` / `1` / `19900` / `40002` / `0` / `1` / `4` / `1` | 把 `membership` 分支改回「无 openid 一律 40002」→ 浏览器用例拿不到 `code_url`，`M3400_H5_CODEURL` 变 0；把计费改回客户端 `req.Amount` → `M3400_H5_RECORD_AMOUNT_CENTS` 变 1；让小程序缺 openid 静默走 Native → `M3400_WEAPP_REJECT_CODE` 变 200 且 `M3400_WEAPP_RECORDS` 变 1 | dev |
| R2 | `bash scripts/verify-3400.sh r2 > docs/evidence/3400/R2-fee-units.txt 2>&1` | `docs/evidence/3400/R2-fee-units.txt` | `M3400_FEE_YUAN_99=9900`、`M3400_FEE_YUAN_STRING=19950`、`M3400_FEE_INVALID=0`、`M3400_PARAM_CENTS_9900=9900`、`M3400_PARAM_FRACTION=0`、`M3400_PARAM_NEGATIVE=0` | `9900` / `19950` / `0` / `9900` / `0` / `0` | 把 `membershipFeeCentsFromYuan` 改成直接返回入参（不做 ×100）→ `M3400_FEE_YUAN_99` 变 99；把解析放宽为 `Number(raw)` → `M3400_PARAM_FRACTION` 变 100 且 `M3400_PARAM_NEGATIVE` 变 -9900 | dev |
| R3 | `bash scripts/verify-3400.sh r3 > docs/evidence/3400/R3-h5-membership-render.txt 2>&1` | `docs/evidence/3400/R3-h5-membership-render.txt` | `M3400_RENDER_TITLE=1`、`M3400_RENDER_ITEM=1`、`M3400_RENDER_TOTAL_CENTS=9900`、`M3400_CALCULATE_CALLS=0`、`M3400_PREPAY_ORDER_TYPE_MEMBERSHIP=1`、`M3400_PREPAY_ORDER_ID_EMPTY=1`、`M3400_PREPAY_AMOUNT_YUAN=99`、`M3400_PREPAY_QR_OVERLAY=1` | `1` / `1` / `9900` / `0` / `1` / `1` / `99` / `1` | 删掉 membership 分支（= 修前形态）→ `M3400_CALCULATE_CALLS` 变 1 且页面落「支付数据不存在」（`M3400_RENDER_TITLE` 变 0）；把 `amount` 当元直接展示 → `M3400_RENDER_TOTAL_CENTS` 变 99 | dev |
| R4 | `bash scripts/verify-3400.sh r4 > docs/evidence/3400/R4-h5-terminal.txt 2>&1` | `docs/evidence/3400/R4-h5-terminal.txt` | `M3400_TERMINAL_MISSING=1`、`M3400_TERMINAL_ZERO=1`、`M3400_TERMINAL_FRACTION=1`、`M3400_CALCULATE_CALLS_NEG=0` | `1` / `1` / `1` / `0` | 在缺失 `amount` 时回退到默认 99（旧默认值思路）→ `M3400_TERMINAL_MISSING` 变 0（页面渲染出金额）；把小数当整数接受 → `M3400_TERMINAL_FRACTION` 变 0 | dev |
| R5 | `bash scripts/verify-3400.sh r5 > docs/evidence/3400/R5-redgreen.txt 2>&1` | `docs/evidence/3400/R5-redgreen.txt` | `M3400_RG_DEFECT_RC=1`、`M3400_RG_DEFECT_CALCULATE_CALLS=1`、`M3400_RG_FIXED_CALCULATE_CALLS=0` | `1` / `1` / `0` | 若缺陷副本被误留 membership 分支（剔除未生效）→ `M3400_RG_DEFECT_RC` 变 0（期望失败却通过）；若修复版仍调用 calculate → `M3400_RG_FIXED_CALCULATE_CALLS` 变 1 | dev |
| R6 | `bash scripts/verify-3400.sh r6 > docs/evidence/3400/R6-docs.txt 2>&1` | `docs/evidence/3400/R6-docs.txt` | `M3400_DOC_C7=1`、`M3400_DOC_C8=1`、`M3400_DOC_C6_PRESERVED=1`、`M3400_DOC_A2_NOTE=1`、`M3400_DOC_A32_ROW=1`、`M3400_DOC_A31_PRESERVED=1`、`M3400_DOC_API_PRICE=1`、`M3400_DOC_API_NATIVE=1` | `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` | 漏登 C8（权益卡差异）→ `M3400_DOC_C8` 变 0；把 C6（#3381）覆盖写成 #3400 → `M3400_DOC_C6_PRESERVED` 变 0；把 A32 会员费行误写为 A31（覆盖 #3491）→ `M3400_DOC_A32_ROW` 变 0 且 `M3400_DOC_A31_PRESERVED` 变 0（A29/A30/A31 保留断言失败）；把 A32 行误写为 A30（覆盖 #3381）→ `M3400_DOC_A32_ROW` 变 0；`api.md` 只写定价不写 Native → `M3400_DOC_API_NATIVE` 变 0 | dev |
| R7 | `bash scripts/verify-3400.sh r7 > docs/evidence/3400/R7-flipped-3394.txt 2>&1` | `docs/evidence/3400/R7-flipped-3394.txt` | `M3400_FLIPPED_3394_PASS=1`、`M3400_FLIPPED_3394_MEMBERSHIP_WITHOUT_ID=1`、`M3400_FLIPPED_3394_NO_CALCULATE=1` | `1` / `1` / `1` | 恢复旧断言（`missing-param-terminal-3394.test.jsx` membership 块期望 `/pay/calculate` 为 true）→ 修复版不调 calculate，vitest 失败，`M3400_FLIPPED_3394_PASS` 变 0；若修复实现仍调 `/pay/calculate` → `M3400_FLIPPED_3394_NO_CALCULATE` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3400/R1-membership-prepay.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R2-fee-units.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R3-h5-membership-render.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R4-h5-terminal.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R5-redgreen.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R6-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3400/R7-flipped-3394.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3400 --fresh`；worktree 内 `git fetch origin --prune` 并核对 §0 行 1–7 与 #3394/#3381 形态（不一致 → `plan_gap`）；
1. 新增 `frontend-mobile/src/utils/membershipFee.mjs` + `membershipFee3400.test.mjs`（§1.1）；
2. 改 `frontend-mobile/src/pages/Payment.jsx`（§1.2，保留 `#3394` 的 `missingParams` 与 `#3400-BEGIN/END` 标记）与 `Register.jsx`（§1.3）；
3. 改 `backend/handlers/wechatpay_prepay.go`（§1.4：`payProviderFor` + membership 分派 + 非 session 服务端定价）；
4. 新增 `backend/handlers/membership_prepay_3400_test.go`（§1.4 的 5 组用例 + `payProviderFor` 矩阵 + canary）；
5. 翻转既有 `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx` membership 块（§1.2 第 6 点，新增 `R3_MEMBERSHIP_NO_CALCULATE`）；新增 `frontend-mobile/scripts/page-smoke/payment-membership-3400.test.jsx`（正向 `M3400P` + 终止态 `M3400N` 两组 describe）与 `payment-membership-3400-defect.spec.jsx`（红绿副本断言）；
6. 改 `docs/cases/h5-weapp-differences.md`（§2 新增 A32 行 + A2 追注 + §4 新增 C7/C8 且保留 A29/A30/A31/C6）与 `docs/spec/api/api.md` §8.11.2（§1.5）；
7. 写 `scripts/verify-3400.sh`（`source scripts/verify-lib.sh`；`verify_lib_provenance 3400` 首行、`verify_lib_finish 3400` 收尾；r1–r7 + `selfcheck`；r5 负责生成/清理 `PaymentAuditDefect.jsx`；r7 跑 `missing-param-terminal-3394.test.jsx` 并映射 token；重命令经 `heavy-run.sh`）；
8. `bash scripts/contract-tokens.sh --plan docs/evidence/3400/plan.md --checklist` 照抄 token（禁止手打）；
9. 生成证据：`for r in r1 r2 r3 r4 r5 r6 r7; do bash scripts/verify-3400.sh $r > docs/evidence/3400/<artifact> 2>&1; done` —— **首轮**兄弟产物未齐会输出 `RESULT: FAIL`（预期，D7），整体复跑一遍至全 `RESULT: PASS`；
10. 写 `docs/evidence/3400/evidence.json`（7 行 `pass=true`，`command`/`assert`/`expected`/`negative` 与合同逐字一致，`checks_applied` 含 `light-heavy`/`verification-matrix`/`plan-completeness` + `api-path-check`/`contract-check`）；
11. 提交 fix commit 后重跑第 9、10 步（证据必须 post-fix、`dirty=false`）；
12. `~/.config/opencode/scripts/pre-ready-check.sh 3400 --summary-file tmp/work-summary-3400.md --changed-files tmp/changed-3400.txt --affected-cmd "cd backend && go build ./..." --affected-cmd "cd backend && go test ./handlers -run 'TestMembershipPrepay3400|TestPayProvider3400' -count=1" --affected-cmd "cd frontend-mobile && npm run smoke" --affected-cmd "cd frontend-mobile && npx eslint src/pages/Payment.jsx src/pages/Register.jsx src/utils/membershipFee.mjs scripts/page-smoke/payment-membership-3400.test.jsx scripts/page-smoke/missing-param-terminal-3394.test.jsx" --evidence-file docs/evidence/3400/evidence.json --report docs/evidence/3400/pre-ready-3400.json`；`exit 0` 后才允许 `status:ready`。

## Files（变更文件清单）

- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages/Register.jsx`
- `frontend-mobile/src/utils/membershipFee.mjs`
- `frontend-mobile/src/utils/membershipFee3400.test.mjs`
- `frontend-mobile/scripts/page-smoke/payment-membership-3400.test.jsx`
- `frontend-mobile/scripts/page-smoke/payment-membership-3400-defect.spec.jsx`
- `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/membership_prepay_3400_test.go`
- `docs/cases/h5-weapp-differences.md`
- `docs/spec/api/api.md`
- `scripts/verify-3400.sh`
- `docs/evidence/3400/plan.md`
- `docs/evidence/3400/evidence.json`
- `docs/evidence/3400/R1-membership-prepay.txt`
- `docs/evidence/3400/R2-fee-units.txt`
- `docs/evidence/3400/R3-h5-membership-render.txt`
- `docs/evidence/3400/R4-h5-terminal.txt`
- `docs/evidence/3400/R5-redgreen.txt`
- `docs/evidence/3400/R6-docs.txt`
- `docs/evidence/3400/R7-flipped-3394.txt`
- `docs/evidence/3400/pre-ready-3400.json`

### Workload

- Size: L
- Basis: 12 个实现/测试/文档/工具文件（H5 2 页 + 1 纯函数 + 3 测试文件（含 #3394 翻转）+ 后端 handler + 1 后端测试 + 2 核心/差异文档 + 1 runner）+ 7 条合同行；跨端（H5 + backend）、含 API 契约变更（prepay membership 新响应分支与定价权威），无迁移/无模型字段/无新依赖；不拆分的原因：单一注册漏斗缺陷，前后端任一半独走都无法让 H5 完成支付
- Confidence: medium（后端计费口径变更依赖 `system_settings.membership_fee` 的单行语义；真机扫码与等级激活留验收阶段）

*Model: DeepSeek V4.1 Flash 1214*




