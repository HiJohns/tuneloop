## Accepted Plan (Rev 2)

Issue: #3401 — [Follow-up] H5/PC 支付页拿到 JSAPI prepay_id 时无可用支付方式（provider 选择应按客户端能力）
Checks-Index: v1

Tags: bug, code:go, api-contract, scope:mobile

> **Rev 2 变更（采纳 Plan Gap，origin/develop @ beb0dc31c）**：解决 `docs/cases/h5-weapp-differences.md` §4 编号冲突——已合并的 #3400 Rev 4 已占用 **C7=#3400**、**C8=#3402**（连同 C6=#3381），因此本单 #3401 的收敛行改为新增 **C9**（C6/C7/C8 原样保留）；R6 token `E3401_DOC_H5WEAPP_C8` 更名为 `E3401_DOC_H5WEAPP_C9`，并新增 `E3401_DOC_H5WEAPP_C7_PRESERVED`、`E3401_DOC_H5WEAPP_C8_PRESERVED`、`E3401_DOC_H5WEAPP_21` 断言；A2 行明确**追加** provider 选择措辞（保留 #3400 既有「见 #3401」原文），§2.1 行给出精确文本；同步更新 §0 事实表、§1.4、Execution step 0/6、Verification Matrix R6、G0/G0 Assertions、Bug Reflection Matrix #8、Input Truth、Decision Lock D3/D10。R1–R5 与 F1–F8 语义不变；依赖 #3400 已 `status:done`（merge `beb0dc31c`），`payProviderFor(isMiniProgram bool, openid string)` 已在 origin/develop。

### 0. 事实口径（只读核对，2026-12-13）

| 事实 | 证据（可复现命令） |
|------|--------------------|
| H5 支付页只处理 Native 形态：prepay 返回 `prepay_id` 时进入 else 分支，页面没有任何可完成支付的控件 | `frontend-mobile/src/pages/Payment.jsx:450-461`（唯一分支是 `pd?.code_url`）；该文件只被 `frontend-mobile/src/App-H5.jsx:84,296` 引用（H5 专属，不是 weapp 共享件） |
| H5 支付页当前**不声明**客户端平台（两个 prepay 调用点都没有 `x-client-platform`） | `grep -n "x-client-platform\|X-Client-Platform" frontend-mobile/src/pages/Payment.jsx` → 0 命中 |
| weapp 支付页**已声明** `x-client-platform: weapp` | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:457-462`；共享的 `frontend-mobile/src/pages/RepairServiceDetail.jsx:282-289` 在 `env.isMiniProgram` 时同样声明 |
| rent 家族（rent/repair/damage/payment_shortfall/loss）先按 IAM 回填 openid，**只要回填到就走 JSAPI**，与客户端类型无关；`isMiniProgramClient` 只在回填后仍为空时才参与判定 | `backend/handlers/wechatpay_prepay.go:417-476`（回填 `:417-423`、门 `:424`、JSAPI `:478-522`） |
| renewal 分支无 openid 一律 `40002`，浏览器也拒；有 openid 一律 JSAPI，无 Native 回退 | `backend/handlers/wechatpay_prepay.go:524-601` |
| membership 分支（#3400 后）由 `payProviderFor(isMiniProgramClient(c), openid)` 分派；#3400 的判定口径是「有 openid → JSAPI」，与客户端类型无关，本单是它的语义翻转方 | #3400 Accepted Plan §1.4「payProviderFor 决定 provider：有 openid → JSAPI」+ §0 行 8「既有 membership 断言不翻转」；`gh issue view 3400 --json labels` → `status:done`（已合并，merge `beb0dc31c`）；`git show origin/develop:backend/handlers/wechatpay_prepay.go | grep -n 'func payProviderFor'` → `func payProviderFor(isMiniProgram bool, openid string) string`（@733） |
| 平台口径已存在：H5 = Native 扫码 + `/pay/query` 轮询；weapp = JSAPI | `docs/cases/h5-weapp-differences.md:27`（A2） |
| 差异文档 §4 编号现状（#3400 Rev 4 合并后）：**C6=#3381、C7=#3400、C8=#3402 已占用**，下一空闲行 **C9**（#3401 不得复用 C8）；A2 行已含 #3400 追注「H5 必须拿到 `code_url`；服务端返回 JSAPI `prepay_id` 时 H5 无可用支付方式（见 #3401）」 | `git show origin/develop:docs/cases/h5-weapp-differences.md | grep -nE '^\| (C6\|C7\|C8) '` → C6 `#3381`、C7 `#3400`、C8 `#3402`；`git show origin/develop:scripts/verify-3400.sh | grep -nE 'C7\|C8'` → r6 断言 `^\| C7 \|.*#3400` 与 `^\| C8 \|.*#3402`（`docs/evidence/3400/plan.md` Rev 4 锁定） |
| 核心文档 `docs/spec/features.md` 写的是「JSAPI 小程序内 / H5 移动端 / Native PC 扫码」，但 `CreateH5Order`（MWEB）**没有任何 handler 调用方**（H5 实际用 Native） | `docs/spec/features.md:37,123`；`grep -rn "CreateH5Order" backend --include=*.go | grep -v _test` → 只有 `services/wechatpay/{types,real,mock}.go` 定义 |
| `docs/spec/api/api.md` §8.11.2 未登记 provider 选择契约（只写 `open_id` 可选与「JSAPI/Native」） | `docs/spec/api/api.md:5353-5425` |
| 端点存在性 | `bash scripts/api-endpoint-check.sh --extract` → 含 `POST /api/pay/prepay`、`POST /api/pay/query`、`POST /api/pay/calculate` |
| 既有 5 条 prepay 断言依赖「无客户端头 = JSAPI」这一默认，翻转见 §2 | `backend/handlers/membership_flow_test.go:109,130,141,256,278,372,381,554,564,717,739,746` |

### 1. 变更设计

#### 1.1 后端：provider 判定改按**客户端能力**（单一 owner）

`backend/handlers/wechatpay_prepay.go`：

1. `isMiniProgramClient` 改为「显式头优先、UA 仅兜底」：

```go
func isMiniProgramClient(c *gin.Context) bool {
    switch strings.ToLower(strings.TrimSpace(c.GetHeader("X-Client-Platform"))) {
    case "weapp", "miniprogram", "mini-program":
        return true
    case "h5", "web", "pc", "browser":
        return false // 显式声明浏览器时不得被 UA 的 miniProgram 子串误判
    }
    return strings.Contains(c.GetHeader("User-Agent"), "miniProgram")
}
```

2. `payProviderFor`（#3400 引入的单一 owner）语义改为客户端能力优先；**保住 #3400 的签名与常量名**，只改实现：

```go
// 小程序：JSAPI（缺 openid → 显式拒绝，绝不静默降级 Native）；
// 非小程序（H5/PC 浏览器）：Native（code_url），与 openid 是否存在无关（#3401）。
func payProviderFor(isMiniProgram bool, openid string) string {
    if !isMiniProgram {
        return payProviderNative
    }
    if openid == "" {
        return payProviderReject
    }
    return payProviderJSAPI
}
```

3. rent 家族（`rent`,`repair`,`damage`,`payment_shortfall`,`loss`）与 `renewal` 改为**先判 provider、再按需解析 openid**：
   - `!isMiniProgramClient(c)` → 直接 `CreateNativeOrder`（`record.Method="native"`、`record.CodeURL`、响应 `{out_trade_no, code_url}`），**跳过 IAM `ResolveUserOpenid`**（浏览器不需要 openid；顺带消除一次外部调用）；
   - 小程序 → 沿用现规则回填（请求体 `open_id` → IAM `ResolveUserOpenid`）→ 仍为空则 `40002`（rent 家族文案「微信支付身份缺失，请退出后重新登录再试」、renewal 文案「续期支付缺少微信身份，请重新进入后重试」），且**不落支付记录**；非空 → `CreateJSAPIOrder`；
   - renewal 的「续期天数回填」（`days`，`wechatpay_prepay.go:542-557`）保持在 provider 分派之前（业务前置校验对两端一致），缺记录仍 `40002 续期信息缺失，请返回续期页重新发起`。
4. `membership` 分支零逻辑改动：它已经消费 `payProviderFor(isMiniProgramClient(c), openid)`，本单改变判定语义后自动落到 Native/JSAPI；只补一条 provider 选择日志：

```go
log.Printf("[PrepayOrder] provider=%s orderType=%s user=%s miniProgram=%v", provider, req.OrderType, userID, isMiniProgram)
```

> 备注：本单不改 `record.Amount` 定价权威、不改优惠码、不改 `applySideEffects`、不改 weapp 两阶段注册 session 语义。

#### 1.2 H5 支付页：显式声明浏览器 + JSAPI 参数显式失败（不静默）

`frontend-mobile/src/pages/Payment.jsx`：

1. `doPay` 的两个 `/pay/prepay` 调用（waive 分支 `:406-420`、正常分支 `:433-446`）都加 `headers: { 'x-client-platform': 'h5' }`（`apiFetch` 会与 `Content-Type` 合并，不新增请求方法）。
2. 「有 amount、拿到 JSAPI 参数」的兜底改为显式失败分支（现状是通用文案）：

```js
if (pd?.code_url) { setQrPay({ ... }) }
else if (pd?.prepay_id) {
  // 服务端不应把 JSAPI 参数给非小程序（#3401）；浏览器没有 requestPayment，禁止当作成功
  dialog.alert(t('当前浏览器无法完成微信支付，请重新发起支付'))
} else {
  dialog.alert(t('支付失败: {msg}', { msg: resolveErrorMessage(result) || '无法获取支付参数，请稍后重试' }))
}
```

> H5 专属文件，不做 weapp 原生标签审计；不新增 i18n 词典项（`t()` 中文即 key，仓库既有用法）。

#### 1.3 测试

- 新增 `backend/handlers/wechatpay_prepay_provider_3401_test.go`（package `handlers`，复用 `testfixtures.SetupTestDB` / `testutil.MakeCustomer` / `wechatpay.SetClientForTesting`）：
  - `TestPayProvider3401`：4 行矩阵 `{weapp,browser} × {openid,""}` → `jsapi/reject/native/native`；另含 canary `legacyProvider3401`（旧口径：有 openid 即 jsapi）断言 `(browser, openid)` 新旧不同源；
  - `TestPrepay3401Rent`：① 浏览器 + body `open_id`（= 已绑定微信的顾客形态）→ `code_url`、`prepay_id` 空、`method=native`、JSAPI 客户端调用 0；② 浏览器 + 无 `open_id` + mock beaconiam 可回填 → `code_url` 且 **IAM 被调用 0 次**；③ weapp 头 + `open_id` → `prepay_id`、Native 调用 0、`method=jsapi`；④ weapp 头 + 无 openid（IAM 解析失败）→ `40002` 且支付记录 0 条；
  - `TestPrepay3401Renewal`：① 浏览器（有 ConfirmRenewal 的 days 记录）→ `code_url` + `days` 回填 + `method=native`；② weapp + `open_id` → `prepay_id` + `method=jsapi`；③ weapp + 无 openid → `40002` 且 0 条记录；
  - `TestPrepay3401Membership`：① 浏览器 + `open_id` → `code_url` + `method=native` + JSAPI 调用 0；② weapp + `open_id` → `prepay_id` + `method=jsapi`；③ weapp 无 openid → `40002`；
  - 新增桩 `providerRecorder3401`（实现 8 个 `wechatpay.Client` 方法，分别计数 `jsapiCalls` / `nativeCalls` 并回报固定 `PrepayID` / `CodeURL`）；token 以 `fmt.Printf("E3401_...=%v\n")` 输出（runner 按行 grep）。
- 翻转 §2 的既有断言（同批，不保留旧语义）；R5 的 12 个定向用例为：`TestMembershipFlow`、`TestPrepayMembership_NonMock`、`TestPrepayRent_OpenIDResolvedFromBindings`、`TestPrepayMembership_SessionOpenIDBackfill`、`TestPrepayRentWithCoupon_ENO`、`TestPrepayRent_WeappNoOpenID_Rejects`、`TestPrepayRent_NoOpenID_PCNativeFallback`、`TestPrepayMembership_NotPaid_Proceeds`、`TestPrepayMembershipWithCoupon_ENO`、`TestPrepayRenewal_BackfillsDaysFromConfirmRecord`、`TestPrepayCoupon_Consistency_2291`、`TestPrepayCoupon_ENO_Permille10`。
- 新增 `frontend-mobile/scripts/page-smoke/payment-provider-3401.test.jsx`（`@testing-library` `render(` + `fireEvent`，`MemoryRouter` + `customerToken`）：
  - 正向：`/payment?type=renewal&id=r1`，mock `/pay/calculate` 返回 `amount=3600`，mock prepay 返回 `{out_trade_no, code_url}` → 「微信扫码支付」浮层出现、金额 ¥36.00、`/pay/query` 被轮询；断言 prepay 请求头 `x-client-platform: h5` 且 body `order_type=renewal`；
  - 负向：mock prepay 只返回 `{prepay_id, app_id, time_stamp, nonce_str, package, sign_type, pay_sign}` → **不**出现「微信扫码支付」、`dialog.alert` 收到「当前浏览器无法完成微信支付，请重新发起支付」、`/pay/query` 调用 0 次、无「支付成功」提示。

#### 1.4 文档

- `docs/spec/api/api.md` §8.11.2 增「客户端能力与支付 provider（#3401）」：`X-Client-Platform` 取值与优先级（显式 `weapp` → JSAPI；显式 `h5/pc/web` → Native；缺头时 UA `miniProgram` 兜底）、响应形态（`prepay_id` + 签名参数 vs `code_url`）、小程序缺 openid → `40002`、`open_id` 请求字段仅对 JSAPI 有意义且浏览器不再回填。
- `docs/spec/features.md:37,123`：把「H5 移动端」改成「H5/PC 浏览器 Native 扫码（`code_url`）」，保留「JSAPI 小程序内」——代码无 MWEB handler 调用方，文档按实际契约收敛。
- `docs/cases/h5-weapp-differences.md`（精确文案与编号见下，**C6/C7/C8 必须原样保留**）：
  1. **A2 行**：保留 #3400 既有判定依据原文「**H5 必须拿到 `code_url`；服务端返回 JSAPI `prepay_id` 时 H5 无可用支付方式（见 #3401）**」，在同一单元格末尾**追加**：`；服务端按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关，#3401）`（不删除既有 `见 #3401` 引用）。
  2. **§2.1 表新增一行**（精确文本）：`| 支付 provider 选择（#3401） | 浏览器（H5/PC）恒 Native 扫码（\`code_url\` + \`/pay/query\` 轮询），与 openid 是否存在无关；prepay 请求声明 \`x-client-platform: h5\` | 小程序恒 JSAPI（缺 openid 显式 \`40002\`，不静默降级 Native） | 服务端 \`payProviderFor(isMiniProgram, openid)\` 单一判定：\`!isMiniProgram → native\`、\`isMiniProgram && openid=="" → reject\`、否则 \`jsapi\`（#3401） |`
  3. **§4 在 C8 之后新增 C9**（精确文本）：`| C9 | ~~H5/PC 支付页拿到 JSAPI prepay_id 时无可用支付方式（服务端按 openid 而非客户端能力选 provider）~~ **已收敛（#3401）**：单一口径 payProviderFor 按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关），H5 支付页声明 x-client-platform: h5 且对 JSAPI 参数显式失败不假成功 | #3401 已修复 |`

#### 1.5 证据 runner

`scripts/verify-3401.sh`：`source scripts/verify-lib.sh`，`verify_lib_provenance 3401` 首行、`verify_lib_finish 3401` 收尾；模式 `r1..r6`；Go 测试与 vitest 经 `scripts/heavy-run.sh --scope host`（锁只覆盖单条命令）；token 集只从计划合同派生（`contract-tokens.sh --plan docs/evidence/3401/plan.md --checklist` 照抄）。

### 2. 被翻转的既有断言（语义变更强制清单）

| # | 位置 | 旧期望 | 新期望 | 理由 |
|---|------|--------|--------|------|
| F1 | `backend/handlers/membership_flow_test.go:105-141`（`TestMembershipFlow`） | `open_id` + 无客户端头 → 200 + `prepay_id` 非空 + `method=jsapi` | 请求补 `X-Client-Platform: weapp`，断言保持 `prepay_id`/`jsapi` | 「无头 = JSAPI」是 #3401 明确废除的旧语义；该用例本意是小程序会员费路径，补头后语义更准确 |
| F2 | `membership_flow_test.go:253-279`（`TestPrepayMembership_NonMock`） | 同上（`open_id` + 无头 → `prepay_id`） | 请求补 `X-Client-Platform: weapp` | 同上 |
| F3 | `membership_flow_test.go:369-381`（`TestPrepayRent_OpenIDResolvedFromBindings`） | 无头 + 未带 `open_id`，靠 IAM 回填 → JSAPI（`rec.lastParams.OpenID` 非空） | 请求补 `X-Client-Platform: weapp`，断言不变 | IAM 回填只对小程序有意义；浏览器路径必须证明**不再**调用 IAM（由 R1 负例锁） |
| F4 | `membership_flow_test.go:553-564`（`TestPrepayMembership_SessionOpenIDBackfill`） | 无头 + session 回填 → JSAPI | 请求补 `X-Client-Platform: weapp` | 两阶段注册 session 属 weapp 专属（A2b），补头与真实调用方一致 |
| F5 | `membership_flow_test.go:714-746`（`TestPrepayRentWithCoupon_ENO`） | 无头 + `open_id` → `prepay_id` + `method=jsapi` | 请求补 `X-Client-Platform: weapp` | 用例目标是优惠码折后金额，保留 JSAPI 覆盖面需显式声明 weapp |
| F6 | `backend/handlers/membership_prepay_3400_test.go`（#3400 的 `TestPayProvider3400` 矩阵行「浏览器 + 显式 `open_id`」） | 期望 `jsapi` | 期望 `native`（`E3401_PROVIDER_*` 锁新口径；#3400 的 `M3400_PROVIDER_ROWS=4` 计数不变） | #3400 Accepted Plan §0 行 8 明确把系统口径留给本单翻转 |
| F7 | `backend/handlers/membership_prepay_3400_test.go`（#3400 的 `TestMembershipPrepay3400` 用例 ④「显式 `open_id` + 浏览器」） | 浏览器 + `open_id` → `M3400_JSAPI_PREPAYID_PRESENT=1` | 该用例请求改为 `X-Client-Platform: weapp`（仍产出 `M3400_JSAPI_PREPAYID_PRESENT=1`）；浏览器 + `open_id` 的 Native 断言由本单 R1 承担 | 保持 #3400 runner 的 token 集不变（不删 token），只把「JSAPI 覆盖」挂到语义正确的客户端上 |
| F8 | `scripts/verify-3400.sh`（若其 r1 在 shell 层写死了「浏览器 + openid」输入） | 浏览器输入 | 同 F7：输入改 weapp 头，token 集与期望值不变 | 与 F6/F7 同源；不改 #3400 的归档证据产物 |

> 判定：F1–F8 全部同批落地；不保留「无客户端头 → JSAPI」的兼容分支（该形态在 H5/PC 上没有可完成支付的控件）。

### 3. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3401 --fresh`；worktree 内 `git fetch origin --prune`；确认 `git grep -n "func payProviderFor" origin/develop` 非空（为空 → `escalation_router.sh --cause dependency_blocked --deps '#3400'`，禁止自己发明第二份判定）；同时核对 §4 C6/C7/C8 已占用且 C9 未被 #3401 之外条目使用（`git show origin/develop:docs/cases/h5-weapp-differences.md | grep -nE '^\| (C6|C7|C8|C9) '`；C9 已被占用 → 按 `plan_gap` 回 Architect）。
1. 改 `backend/handlers/wechatpay_prepay.go`（§1.1）。
2. 新增 `backend/handlers/wechatpay_prepay_provider_3401_test.go`（§1.3 三个 handler 测试 + provider 矩阵 + canary）。
3. 翻转 F1–F7（§2）；按 #3400 实际实现核对 F8。
4. 改 `frontend-mobile/src/pages/Payment.jsx`（§1.2）。
5. 新增 `frontend-mobile/scripts/page-smoke/payment-provider-3401.test.jsx`（§1.3 正向 + 负向）。
6. 改三份文档（§1.4）；`docs/cases/h5-weapp-differences.md` 按精确文案执行：A2 追加 + §2.1 新增 provider 行 + §4 新增 **C9**，并核对 C6/C7/C8 原样未动。
7. 写 `scripts/verify-3401.sh`（§1.5）。
8. `bash scripts/contract-tokens.sh --plan docs/evidence/3401/plan.md --checklist` 照抄 token；生成 6 份产物（首轮兄弟产物未齐时 `RESULT: FAIL` 属预期，整体复跑至全 PASS）。
9. fix commit 后重跑 8 并写 `docs/evidence/3401/evidence.json`（6 行 `pass=true`、`dirty=false`、`checks_applied` 含 `light-heavy`/`verification-matrix`/`plan-completeness`/`api-path-check`/`contract-check`）。
   - Work Summary 必须含 `### 契约三向核对`（本单同时改 `docs/spec/api/api.md` + backend handler + frontend 页面，pre-ready P7 会检查）：逐项写 Plan/API、docs、handler/frontend 三边的字段与响应形态一致性。
   - Work Summary 必须含 `### 语义翻转清单`：F1–F8 逐条标注「已翻转 + 证据行」（AGENTS.md §语义变更）。
10. `~/.config/opencode/scripts/pre-ready-check.sh 3401 --summary-file tmp/work-summary-3401.md --changed-files tmp/changed-3401.txt --affected-cmd "cd backend && go build ./..." --affected-cmd "cd backend && go test ./handlers -run 'TestPayProvider3401|TestPrepay3401'" --affected-cmd "cd frontend-mobile && npm run smoke" --affected-cmd "cd frontend-mobile && npx eslint src/pages/Payment.jsx scripts/page-smoke/payment-provider-3401.test.jsx" --evidence-file docs/evidence/3401/evidence.json --report docs/evidence/3401/pre-ready-3401.json`；`exit 0` 后才允许 `status:ready`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端 provider 判定按客户端能力（rent 家族）：浏览器恒 Native（即使 `open_id` 存在/可回填）、不再调用 IAM；小程序恒 JSAPI、缺 openid 显式 `40002` 且不落记录；旧口径 canary 判红 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/wechatpay_prepay_provider_3401_test.go` | `bash scripts/verify-3401.sh r1`（真实 `POST /api/pay/prepay` + `testutil.MakeCustomer` + 桩支付客户端 + mock beaconiam） | ① 浏览器 + body `open_id`；② 浏览器 + 无 `open_id`（IAM 可回填）；③ weapp 头 + `open_id`；④ weapp 头 + 无 openid | backend（Go httptest） | ① `code_url` 非空、`prepay_id` 空、`method=native`、JSAPI 调用 0；② 同上且 IAM 调用 0；③ `prepay_id` 非空、Native 调用 0、`method=jsapi`；④ `40002` 且支付记录 0；canary 旧判定 (browser,openid)=jsapi 与新判定 native 不同源 | `docs/evidence/3401/R1-provider-rent.txt` |
| R2 renewal 分支：浏览器 Native（无 openid 也可支付）且续期天数照旧回填；小程序仍 JSAPI、缺 openid `40002` | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/wechatpay_prepay_provider_3401_test.go` | `bash scripts/verify-3401.sh r2`（`POST /api/pay/prepay` + ConfirmRenewal 的 days 记录夹具） | ① 浏览器 + 已有 days 记录；② weapp 头 + `open_id`；③ weapp 头 + 无 openid | backend（Go httptest） | ① `code_url` 非空、`method=native`、JSAPI 调用 0、新记录 `days=1`、金额 3600 分；② `prepay_id` 非空、`method=jsapi`；③ `40002` 且新记录 0 条 | `docs/evidence/3401/R2-renewal.txt` |
| R3 membership 分支消费同一判定（客户端能力优先）：浏览器 + `open_id` 拿 `code_url`，小程序拿 `prepay_id`，小程序缺 openid `40002`；#3400 套件在翻转后仍全绿 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/wechatpay_prepay_provider_3401_test.go`、`backend/handlers/membership_prepay_3400_test.go` | `bash scripts/verify-3401.sh r3`（`POST /api/pay/prepay` + `system_settings.membership_fee=99`） | ① 浏览器 + `open_id`；② weapp 头 + `open_id`；③ weapp 头 + 无 openid；④ 分别运行 `-run TestMembershipPrepay3400` 与 `-run TestPayProvider3400` | backend（Go httptest） | ① `code_url` 非空、`prepay_id` 空、`method=native`、JSAPI 调用 0；② `prepay_id` 非空、`method=jsapi`；③ `40002`；④ #3400 套件 exit 0 | `docs/evidence/3401/R3-membership.txt` |
| R4 H5 支付页：`code_url` → 二维码浮层 + 轮询；JSAPI 参数 → 显式失败、无浮层、无假成功；prepay 请求声明 `x-client-platform: h5` | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-provider-3401.test.jsx` | `bash scripts/verify-3401.sh r4`（`@testing-library` `render(` + `fireEvent`，路由 `/payment?type=renewal&id=r1`） | 顾客 token；fetch mock 记录请求；case A prepay 返回 `code_url`；case B prepay 只返回 `prepay_id` | H5（jsdom + 项目 taro-shim） | A：出现「微信扫码支付」浮层、金额 ¥36.00、`/pay/query` 轮询 ≥1 次、prepay 头 `x-client-platform: h5`、body `order_type=renewal`；B：无浮层、`dialog.alert` 文案含「当前浏览器无法完成微信支付」、`/pay/query` 0 次、无「支付成功」 | `docs/evidence/3401/R4-h5-render.txt` |
| R5 既有 prepay 断言翻转后回归：F1–F5 用例 + 同族优惠码/续期用例全绿，且 5 处翻转点均已显式声明 weapp | `backend/handlers/membership_flow_test.go`、`backend/handlers/membership_dupe_1752_test.go`、`backend/handlers/registration_session_test.go`、`backend/handlers/renewal_prepay_days_test.go`、`backend/handlers/coupon_pricing_2291_test.go`、`backend/handlers/coupon_permille_1751_test.go` | `bash scripts/verify-3401.sh r5`（`-run` 定向 12 个用例） | 修后工作树 | backend（Go httptest） | 12 个用例全 PASS、0 FAIL；`membership_flow_test.go` 的 `X-Client-Platform` 站点从 1 增到 6（1 既有 + 5 翻转） | `docs/evidence/3401/R5-regression.txt` |
| R6 文档口径：api.md 登记客户端能力契约；features.md 不再宣称 H5 走 MWEB；h5-weapp-differences 登记 A2 追注 + §2.1 + **C9**（保留 C6/#3381、C7/#3400、C8/#3402 原样） | `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3401.sh r6`（`grep -cF` / 段内断言） | 修后工作树 | 文档（静态） | api.md 含 provider/头/Native/JSAPI 四要素；features.md 出现 Native 口径且不再出现「H5 移动端」；差异文档 A2 保留既有 `见 #3401` 并追加 provider 措辞、§2.1 含 `支付 provider 选择（#3401）` 行、§4 含 C9=#3401 且 C7=#3400/C8=#3402 原文未覆盖 | `docs/evidence/3401/R6-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `testfixtures.SetupTestDB` + 顾客 `users{iam_sub=<uuid>,role=USER}` + mock beaconiam（`/api/v1/auth/token` + `/api/v1/internal/users/` 返回 `openid=browser_bound_3401` 并计数）；桩客户端 `CreateNativeOrder → CodeURL=weixin://wxpay/bizpayurl?pr=stub3401`、`CreateJSAPIOrder → PrepayID=stub_prepay_3401`；请求体 `{"order_type":"rent","order_id":"<uuid>","amount":0.02,"open_id":"o3401"}` 等 4 组 | `router.POST("/api/pay/prepay", PrepayOrder)`（与生产 `userOptionalAuth` 同装配：`testutil.MakeCustomer`） | `docs/evidence/3401/R1-provider-rent.txt`（文本） |
| R2 | `setupRenewalOrder(...)` + 前一笔 `order_type=renewal` 且 `days=1` 的 pending 记录；请求体 `{"order_type":"renewal","order_id":"<uuid>","amount":36}`（浏览器）/ 带 `X-Client-Platform: weapp` 与 `open_id` / 仅 weapp 头 | 同 R1（`PrepayOrder`） | `docs/evidence/3401/R2-renewal.txt`（文本） |
| R3 | `system_settings{setting_key=membership_fee,setting_value=99}` + 顾客用户；请求体 `{"order_type":"membership","amount":99,"open_id":"m3401"}`（浏览器）/ weapp 头 / weapp 无 openid | 同 R1（`PrepayOrder`） | `docs/evidence/3401/R3-membership.txt`（文本） |
| R4 | `installFetchMock()` 包装后的 fetch：`/pay/calculate` → `{type:"renewal",title:"续期支付",amount:3600,details:{days:1,renewal_cost:3600,total:3600}}`；prepay case A → `{code:20000,data:{success:true,data:{out_trade_no:"r3401",code_url:"weixin://wxpay/bizpayurl?pr=mock"}}}`、case B → `{...prepay_id:"wx3401",app_id,time_stamp,nonce_str,package,sign_type,pay_sign}`；`/pay/query` → `{code:20000,data:{paid:false}}`；`customerToken()` | `render(<MemoryRouter initialEntries={["/payment?type=renewal&id=r1"]}><Routes><Route path="/payment" element={<Payment/>}/></Routes></MemoryRouter>)`（真实 `Payment.jsx`） | `docs/evidence/3401/R4-h5-render.txt`（文本） |
| R5 | 修后工作树 + 12 个定向用例（F1–F5 与同族 7 个；逐个 `-run` 的正则见 §1.3 与 runner r5） | `bash scripts/verify-3401.sh r5`（内部按 §1.3 的 12 个测试名跑 `-run` 定向回归） | `docs/evidence/3401/R5-regression.txt`（文本） |
| R6 | 仓库内三份文档真身（修后）；`docs/cases/h5-weapp-differences.md` 含 A2 追加文案、§2.1 `支付 provider 选择（#3401）` 行、§4 C9 行，且 C6=#3381/C7=#3400/C8=#3402 原样保留 | `bash scripts/verify-3401.sh r6`（`grep -cF` 段内计数） | `docs/evidence/3401/R6-docs.txt`（文本） |

### Assertions

- provenance：6 份产物首行严格为 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- row count：R1 19 token、R2 9、R3 8、R4 9、R5 4、R6 11；每份产物恰好 1 行 `RESULT:` 尾行。
- ID set：R1 `{E3401_PROVIDER_ROWS,E3401_PROVIDER_BROWSER_OPENID_JSAPI,E3401_PROVIDER_BROWSER_OPENID_NATIVE,E3401_PROVIDER_BROWSER_NOOPENID_NATIVE,E3401_PROVIDER_WEAPP_OPENID_JSAPI,E3401_PROVIDER_WEAPP_NOOPENID_REJECT,E3401_RENT_BROWSER_CODEURL,E3401_RENT_BROWSER_PREPAYID_EMPTY,E3401_RENT_BROWSER_JSAPI_CALLS,E3401_RENT_BROWSER_METHOD_NATIVE,E3401_RENT_BROWSER_IAM_CALLS,E3401_RENT_WEAPP_PREPAYID,E3401_RENT_WEAPP_NATIVE_CALLS,E3401_RENT_WEAPP_METHOD_JSAPI,E3401_RENT_WEAPP_NOOPENID_CODE,E3401_RENT_WEAPP_NOOPENID_RECORDS,E3401_RG_LEGACY_BROWSER_OPENID_JSAPI,E3401_RG_NEW_BROWSER_OPENID_NATIVE,E3401_RG_DIFF}`；R2 `{E3401_RENEWAL_BROWSER_CODEURL,E3401_RENEWAL_BROWSER_METHOD_NATIVE,E3401_RENEWAL_BROWSER_JSAPI_CALLS,E3401_RENEWAL_DAYS,E3401_RENEWAL_AMOUNT_CENTS,E3401_RENEWAL_WEAPP_PREPAYID,E3401_RENEWAL_WEAPP_METHOD_JSAPI,E3401_RENEWAL_WEAPP_NOOPENID_CODE,E3401_RENEWAL_WEAPP_NOOPENID_RECORDS}`；R3 `{E3401_MEMBERSHIP_BROWSER_CODEURL,E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY,E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE,E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS,E3401_MEMBERSHIP_WEAPP_PREPAYID,E3401_MEMBERSHIP_WEAPP_METHOD_JSAPI,E3401_MEMBERSHIP_WEAPP_NOOPENID_CODE,E3401_M3400_SUITE_EXIT}`；R4 `{E3401_H5_PREPAY_HEADER_H5,E3401_H5_PREPAY_ORDER_TYPE_RENEWAL,E3401_H5_QR_OVERLAY,E3401_H5_QR_TITLE,E3401_H5_QUERY_CALLS,E3401_H5_PREPAYID_OVERLAY,E3401_H5_PREPAYID_ALERT,E3401_H5_PREPAYID_QUERY_CALLS,E3401_H5_PREPAYID_SUCCESS}`；R5 `{E3401_REGRESSION_EXIT,E3401_REGRESSION_PASS,E3401_REGRESSION_FAIL,E3401_WEAPP_HEADER_SITES}`；R6 `{E3401_DOC_API_CONTRACT,E3401_DOC_API_HEADER,E3401_DOC_API_BROWSER_NATIVE,E3401_DOC_API_WEAPP_JSAPI,E3401_DOC_FEATURES_NATIVE,E3401_DOC_FEATURES_MWEB,E3401_DOC_H5WEAPP_A2,E3401_DOC_H5WEAPP_21,E3401_DOC_H5WEAPP_C9,E3401_DOC_H5WEAPP_C7_PRESERVED,E3401_DOC_H5WEAPP_C8_PRESERVED}`；不得出现计划外 token（token 值一律为整数，布尔语义用 `_JSAPI=1` / `_NATIVE=1` 这类具名 token 表达）。
- derived values：`E3401_RENT_BROWSER_PREPAYID_EMPTY=1` 与 `E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY=1` 表示响应 JSON 中 `prepay_id` 缺失或空；`E3401_RENEWAL_AMOUNT_CENTS=3600`（36 元 × 100）与 `E3401_RENEWAL_DAYS=1` 来自新写入的 renewal 记录；`E3401_WEAPP_HEADER_SITES=6` = `grep -c 'X-Client-Platform' backend/handlers/membership_flow_test.go`（1 既有 + 5 翻转）；`E3401_DOC_H5WEAPP_C7_PRESERVED=1` = `grep -cE '^\| C7 \|.*#3400' docs/cases/h5-weapp-differences.md` 为 1 且 `^\| C7 \|.*#3401` 为 0；`E3401_DOC_H5WEAPP_C8_PRESERVED=1` = `grep -cE '^\| C8 \|.*#3402'` 为 1 且 `^\| C8 \|.*#3401` 为 0。
- language：页面文案必须为中文（「微信扫码支付」「当前浏览器无法完成微信支付，请重新发起支付」）；token 行与 `RESULT:` 行逐字一致。
- provenance/clean：产物必须由 fix commit 之后的干净 tracked 工作树生成（`dirty=false` 只看 tracked）。
- negative：`E3401_RENT_BROWSER_JSAPI_CALLS=0`、`E3401_RENT_BROWSER_IAM_CALLS=0`、`E3401_RENT_WEAPP_NATIVE_CALLS=0`、`E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS=0`、`E3401_RENT_WEAPP_NOOPENID_RECORDS=0`、`E3401_RENEWAL_WEAPP_NOOPENID_RECORDS=0`、`E3401_H5_PREPAYID_OVERLAY=0`、`E3401_H5_PREPAYID_QUERY_CALLS=0`、`E3401_H5_PREPAYID_SUCCESS=0`、`E3401_DOC_FEATURES_MWEB=0` 证明旧行为（浏览器拿 JSAPI / 小程序拿 Native / H5 假成功 / 文档宣称 MWEB）**不再发生**；`E3401_DOC_H5WEAPP_C7_PRESERVED=1`、`E3401_DOC_H5WEAPP_C8_PRESERVED=1` 证明 C7(#3400)/C8(#3402) 未被 #3401 覆盖，`E3401_DOC_H5WEAPP_C9=1` 证明 #3401 收敛行落在空闲编号 C9 而非复用 C8。
- canary：`E3401_RG_LEGACY_BROWSER_OPENID_JSAPI=1` 与 `E3401_RG_NEW_BROWSER_OPENID_NATIVE=1` 必须同时成立且 `E3401_RG_DIFF=1`，证明旧口径与新口径不同源、断言集可判红。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test | 真实路由 + httptest + 桩支付客户端 |
| R2 | test | 真实路由 + httptest + renewal 夹具 |
| R3 | test | 真实路由 + httptest + #3400 套件回归 |
| R4 | render | `@testing-library` `render(` + `fireEvent`，jsdom 下真实 `Payment.jsx` |
| R5 | test | Go 定向回归（12 用例） |
| R6 | static | 文档 `grep -cF` 静态断言 |

## Bug Reflection Matrix

| # | symptom（现象） | trigger（触发） | root cause（根因） | test blind spot（测试盲区） | same-class paths（同族路径） | fix layer（修复层） | red-green（红绿） | prevention（防复发） |
|---|---|---|---|---|---|---|---|---|
| 1 | 已绑定微信的顾客在 H5 支付租金/维修费/续期费时，点「微信支付」只弹「支付失败: 无法获取支付参数」 | H5 支付页 prepay 返回 `prepay_id`（JSAPI） | 服务端按 openid 是否存在选 provider，与客户端是否小程序无关 | 无「浏览器 + 已绑定 openid」用例；H5 渲染用例只覆盖 `code_url` 正向 | rent 家族、renewal、membership 三个 switch 分支 | 后端 prepay（单一 `payProviderFor`） | R1 ①：浏览器 + `open_id` → `code_url`（修前为 `prepay_id`，canary 锁差异） | provider 选择必须由客户端能力决定，矩阵单测锁 4 组输入 |
| 2 | H5 页拿到 JSAPI 参数时无任何可完成支付的控件（漏斗中断） | 同 1 | H5 只实现 Native 分支，缺显式失败/兜底语义 | 无「prepay 返回 `prepay_id`」的 H5 渲染用例 | `frontend-mobile/src/pages/Payment.jsx`（唯一 H5 支付页） | 前端页面 | R4 负向：无浮层、显式失败、0 次轮询、无假成功 | 每个 provider 响应形态都必须有页面分支与渲染用例 |
| 3 | 续期支付在浏览器上无 openid 直接被拒（`40002 续期支付缺少微信身份`） | H5 续期页 → `/payment?type=renewal` | renewal 分支只有 JSAPI，无 Native 回退 | 无「renewal + 浏览器」用例 | `wechatpay_prepay.go` renewal 分支 | 后端 prepay | R2 ①：浏览器 → `code_url` + days 回填（修前 `40002`） | 新 payment type 必须复用同一 provider owner |
| 4 | 小程序缺 openid 时若静默降级 Native，用户「付不到款却以为已发起」 | 小程序无 openid | 降级策略缺客户端能力判定 | 无「小程序 + 无 openid + 浏览器路径」对照 | rent 家族、renewal、membership | 后端 prepay | R1 ④ / R2 ③ / R3 ③：`40002` + 0 条记录 | 拒绝分支同时断言 HTTP code 与「无支付记录落库」 |
| 5 | 浏览器每次 prepay 都多打一次 IAM openid 解析（外部依赖可拖慢/失败） | 浏览器 prepay（无 body openid） | provider 判定在 openid 解析之后 | 无「浏览器不得触发 IAM」用例 | rent 家族、renewal | 后端 prepay（顺序调整） | R1 ②：`E3401_RENT_BROWSER_IAM_CALLS=0` | provider 判定先于身份解析；mock IAM 计数器作为负例 |
| 6 | 老断言固化错误语义（无客户端头就当 JSAPI），修后仍可能被误判为回归 | 既有测试用 `open_id` 表达小程序路径 | 测试输入没声明客户端平台 | 5 处测试依赖隐式默认 | `membership_flow_test.go` 全部 prepay 用例 | 测试（同批翻转） | R5：12 用例全绿 + 6 个声明站点 | 语义变更必须列出翻转清单并同批落地 |
| 7 | 文档宣称「H5 移动端」支付，与实现（Native）不符 | 读者按 features.md 以为 H5 走 MWEB | MWEB（`CreateH5Order`）只有定义无调用方 | 无「文档口径 vs 代码调用方」断言 | `docs/spec/features.md` 两处 | 文档 | R6：`E3401_DOC_FEATURES_NATIVE=1` / `E3401_DOC_FEATURES_MWEB=0` | 支付口径变更时必须同步核心文档 |
| 8 | 跨端差异（provider 选择）未登记，后续可能再引入；或新条目覆盖已占用编号（C6=#3381/C7=#3400/C8=#3402） | 只改服务端或按过期编号写文档 | 差异文档未登记系统口径；计划未核对 origin/develop 当前编号 | 无 A2/§2.1/C9 断言与 C7/C8 保留断言 | `docs/cases/h5-weapp-differences.md` | 文档 | R6：A2 追注（含既有 `见 #3401`）+ §2.1 provider 行 + C9（保留 C7/C8 断言） | 平台差异变动必须先登记再实现（AGENTS.md 强制同步），编号以 origin/develop 为准 |
| 9 | 三个 prepay 分支各写一份 provider 判定，修一处漏两处 | 新增/修改支付类型 | 缺单一 owner | 无跨分支矩阵用例 | 同 #3400 的 `payProviderFor` 收口 | 后端 prepay | R1/R2/R3 共用同一判定并由矩阵锁 4 组输入 | 新增支付类型必须复用 `payProviderFor`，禁止内联条件 |

## Input Truth & Tool Preflight

- **Source of truth**：① 路由与装配以 `backend/main.go` 的 `userOptionalAuth` 注册（`POST /api/pay/prepay`、`POST /api/pay/query`）为准；② 客户端平台声明以 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:457-462`（weapp 头）与 `frontend-mobile/src/pages/Payment.jsx`（H5 待补头）为准；③ 平台口径以 `docs/cases/h5-weapp-differences.md:27`（A2）为准；④ provider 单一 owner 以 #3400 合入后的 `payProviderFor` 实际签名为准；⑤ 单位契约以 `docs/spec/api/api.md` §8.11.2（prepay 请求元、响应分）为准。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git show origin/develop:backend/handlers/wechatpay_prepay.go | grep -n "payProviderFor\|isMiniProgramClient"`、`git show origin/develop:backend/handlers/membership_prepay_3400_test.go | grep -n "payProviderFor\|open_id"` 与 `git show origin/develop:docs/cases/h5-weapp-differences.md | grep -nE '^\| (A2|C6|C7|C8|C9) '`；若 `payProviderFor` 不存在或签名不同（例如缺 `isMiniProgram` 入参）→ 按 `plan_gap` 回 Architect，不猜；若 C6/C7/C8 原文已被覆盖或 C9 已被他人占用 → 同样按 `plan_gap` 回 Architect，禁止覆盖既有编号。
- **损坏输入拒绝**：`grep -c` 为 0 不当作「干净」；R6 先断言新增文案存在（各 ≥1），再断言旧口径计数为 0；`contract-tokens.sh` 缺失或不可执行 → 直接非 0（不 `|| true`）。
- **工具预检**：后端用 `testfixtures.SetupTestDB` + `testutil.MakeCustomer` + `wechatpay.SetClientForTesting` + `services.SetIAMInternalURLForTesting`（**不新增依赖**）；前端用仓库既有 `vitest`（`frontend-mobile/vitest.config.js`，`include: scripts/page-smoke/**/*.test.jsx`）；`go test -run` 实现期先 `-list` 确认匹配非空（零匹配判红）；重命令经 `heavy-run.sh`。
- **盲区与手工步骤**：jsdom 不执行真实微信扫码/`requestPayment`，真实扫码与真机支付归验收阶段人工复核；mock beaconiam 只证明「浏览器路径不发起解析」，不证明线上 IAM 可用性；`qrcode` 在 jsdom 下可能不出图，浮层断言只看标题/金额/轮询，不看像素。
- **核心文档一致性**：命中 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`（均在 AGENTS.md §Core Documents 清单内）→ 已在 `## Core Update` 逐条登记。
- **检查模块**（selector 输出，`--tags "bug,code:go,api-contract,scope:mobile"`）：`light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`；`WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP`（丢弃 23 个模块）记录于 Decision Lock D6，未选中模块不读取。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**：provider 由**客户端能力**决定（小程序 JSAPI / 非小程序 Native），openid 只影响小程序分支；`historical_baseline`（有 openid 即 JSAPI）只作被禁/被翻转对象 | Architect（本单） | Issue 正文「修复方向 1/2」+ `docs/cases/h5-weapp-differences.md:27`（A2）；#3400 Accepted Plan §0 行 8 把该口径显式留给本单 | 若 Owner 要求 H5 也走 JSAPI（公众号/MWEB）→ 回 Architect 重写合同（需公众号 appid 与支付目录，另立） |
| D2 `X-Client-Platform` **显式值优先于 UA**：`weapp` → 小程序；`h5/web/pc/browser` → 浏览器；缺头才用 UA `miniProgram` 兜底 | Architect（本单） | 小程序 web-view 内打开 H5 时 UA 可能含 `miniProgram`，显式头是唯一可靠信号 | 若审计反对新增 H5 头 → 退回「缺头=浏览器」，但必须接受小程序 web-view 内 H5 被误判的 RISK，需 Owner 签字 |
| D3 依赖顺序：#3400 为 foundation（提供 `payProviderFor` 与 membership 分派），本单在其后翻转语义 | Architect + Owner | #3400 已 `status:done`（merge `beb0dc31c`）；`origin/develop:backend/handlers/wechatpay_prepay.go:733` 已有 `payProviderFor(isMiniProgram bool, openid string)`；本单 `## Dependencies` 只写 `#3400` | `origin/develop` 上没有 `payProviderFor` → `/work` 必须 `dependency_blocked` 停车，禁止自建第二份判定 |
| D4 翻转范围：允许修改 #3400 的**测试输入/期望**（F6/F7/F8）以保持其 token 集不变；**不得**改写 #3400 已归档的证据产物（`docs/evidence/3400/*`） | Architect（本单） | #3400 证据是 commit 绑定历史产物（`docs/evidence/3400/R1-membership-prepay.txt`） | 若 #3400 runner 在 shell 层写死浏览器输入 → 同批改为 weapp 头；不得删 token，删 token 视为合同变更，回 Architect |
| D5 微信内置浏览器（公众号 H5）仍为 Native：本单不实现公众号 JSAPI/MWEB（`CreateH5Order` 无 handler 调用方） | Architect（本单） | `docs/cases/h5-weapp-differences.md` §0 定义 H5 = 非微信手机浏览器；Issue 正文同口径 | 若业务要求公众号内 H5 支付 → 另立 Issue（公众号 appid/JS-SDK/支付授权目录），本单不扩张 |
| D6 selector 输出 `WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP`（丢弃 23 模块）按要求记录，不读取未选中模块 | Architect（本单） | `select-checks.sh` 是唯一权威；cap 上限 5 | 若审计要求补标签/扩模块 → 另立 opencode 配置 Issue，不在本单改 `index.tsv` |
| D7 全量回归归属：本单是独立 Issue（正文无 `Parent:`），`go build ./...` + `go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例与前端定向文件 | Architect（本单） | `pre-ready-check.sh` P5 定义；P20 反向校验证据不得含全量痕迹 | P5 失败按 `plan_gap` 回 Architect；禁止把全量命令写进合同行 |
| D8 合同证据需**两轮**生成：`verify_lib_finish` 对账整张合同，首轮兄弟产物缺失会输出 `RESULT: FAIL`（预期），全部行跑完后再整体复跑一遍 | Architect（本单） | `scripts/verify-lib.sh` 的 `verify_lib_finish` | 只跑一轮即红 → 按 `MISS:`/`VALUE_MISMATCH:` 定位并整体复跑，不得手改产物 |
| D9 无 DB 迁移/模型变更；`record.Method` 取值仍为 `native`/`jsapi`/`waived`，不新增枚举 | Architect（本单） | `backend/handlers/wechatpay_prepay.go:458,500,579,643` 既有取值 | 若需要新 method → 回 Architect（影响对账/回调分支） |
| D10 差异文档 §4 编号锁：**C6=#3381、C7=#3400、C8=#3402 原样保留**；#3401 收敛行使用**空闲编号 C9**（不得复用/覆盖 C8）；R6 以 `E3401_DOC_H5WEAPP_C9` + `C7_PRESERVED`/`C8_PRESERVED` 锁定 | Architect（本单） | origin/develop 上 `verify-3400.sh r6` 已断言 `^\| C7 \|.*#3400` 与 `^\| C8 \|.*#3402`；`docs/evidence/3400/plan.md` Rev 4 锁定 C8=#3402 | 若编号再次漂移 → 按 `plan_gap` 回 Architect 重命名 R6 token，不得覆盖既有行 |

## Out of Scope

- 不实现公众号/微信内置浏览器 H5 的 JSAPI（MWEB，`CreateH5Order`）：本单保持 Native 扫码；微信内置浏览器同机无法扫码属已知平台限制，另立 Issue 才动（D5）。
- 不改 `POST /api/pay/calculate` 的 type 集合与金额口径。
- 不改 `POST /api/pay/query` 的轮询/查单语义。
- 不改 weapp 支付页（`frontend-mobile/src/pages-weapp/payment/Payment.jsx`）与两阶段注册 session 语义（#1663/#1678）。
- 不改 #3400 的 membership 页面装载与服务端定价范围（`frontend-mobile/src/pages/Payment.jsx` 的 membership 分支归 #3400）。
- 不改 #3402（会员费「VIP 权益」卡与赠点比例）。
- 不改 PC 前端：`frontend-pc/src` 无 `/pay/prepay` 调用（`grep -rn "pay/prepay" frontend-pc/src` → 0 命中），无支付页。
- 不新增 DB 迁移、不新增模型字段、不改 `order_payment_records` 结构。
- 不做真实微信支付/真机验证（属验收阶段人工复核），不代填商户平台配置。
- 不实现 `open_id` 客户端传递方式的改造（H5 仍不传 `open_id`；是否传由服务端判定兜底）。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` 均在项目 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §8.11.2「创建预付支付」只写 `open_id` 可选与「走正常微信 JSAPI/Native」，无 provider 选择规则；响应示例只有 `prepay_id` | 增「客户端能力与支付 provider（#3401）」：`X-Client-Platform` 取值与显式优先/UA 兜底、weapp → `prepay_id` + 签名参数、H5/PC → `code_url`、小程序缺 openid → `40002`、`open_id` 仅对 JSAPI 有意义且浏览器不再回填；响应示例补 Native 形态 | 实现与契约相反会让调用方继续用「有无 openid」推断支付方式；#3400 已登记 membership 形态，本单补齐系统口径 |
| `docs/spec/features.md` | `:37` 与 `:123` 写「JSAPI 小程序内 / H5 移动端 / Native PC 扫码」 | 两处改为「JSAPI 小程序内 / Native 扫码（H5 与 PC 浏览器）」，删除「H5 移动端」表述 | `CreateH5Order`（MWEB）无 handler 调用方，H5 实际一直用 Native；文档必须与 as-built 一致 |
| `docs/cases/h5-weapp-differences.md` | A2 行已有 #3400 追注（含「H5 必须拿到 `code_url`；服务端返回 JSAPI `prepay_id` 时 H5 无可用支付方式（见 #3401）」）；§2.1 无 provider 行；§4 已有 C1–C8，其中 **C6=#3381、C7=#3400、C8=#3402 均已占用**（#3400 Rev 4 锁定），下一空闲行为 **C9** | A2 单元格末尾**追加**「；服务端按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关，#3401）」（保留既有 `见 #3401` 原文）；§2.1 新增「支付 provider 选择（#3401）」行（精确文本见 §1.4）；§4 在 C8 之后新增 **C9**（本单已收敛，关联 #3401），**保留 C6/C7/C8 原样** | AGENTS.md「H5 ↔ weapp 强制同步要求」：本单收敛该真分歧并留可核验条目；C8 已被 #3402 占用不可复用（D10 编号锁） |

## Dependencies

- #3400

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3401.sh r1 > docs/evidence/3401/R1-provider-rent.txt 2>&1` | `docs/evidence/3401/R1-provider-rent.txt` | `E3401_PROVIDER_ROWS=4`、`E3401_PROVIDER_BROWSER_OPENID_JSAPI=0`、`E3401_PROVIDER_BROWSER_OPENID_NATIVE=1`、`E3401_PROVIDER_BROWSER_NOOPENID_NATIVE=1`、`E3401_PROVIDER_WEAPP_OPENID_JSAPI=1`、`E3401_PROVIDER_WEAPP_NOOPENID_REJECT=1`、`E3401_RENT_BROWSER_CODEURL=1`、`E3401_RENT_BROWSER_PREPAYID_EMPTY=1`、`E3401_RENT_BROWSER_JSAPI_CALLS=0`、`E3401_RENT_BROWSER_METHOD_NATIVE=1`、`E3401_RENT_BROWSER_IAM_CALLS=0`、`E3401_RENT_WEAPP_PREPAYID=1`、`E3401_RENT_WEAPP_NATIVE_CALLS=0`、`E3401_RENT_WEAPP_METHOD_JSAPI=1`、`E3401_RENT_WEAPP_NOOPENID_CODE=40002`、`E3401_RENT_WEAPP_NOOPENID_RECORDS=0`、`E3401_RG_LEGACY_BROWSER_OPENID_JSAPI=1`、`E3401_RG_NEW_BROWSER_OPENID_NATIVE=1`、`E3401_RG_DIFF=1` | `4` / `0` / `1` / `1` / `1` / `1` / `1` / `1` / `0` / `1` / `0` / `1` / `0` / `1` / `40002` / `0` / `1` / `1` / `1` | 把 `payProviderFor` 改回「有 openid → jsapi」→ `E3401_PROVIDER_BROWSER_OPENID_NATIVE` 变 0 且 `E3401_PROVIDER_BROWSER_OPENID_JSAPI` 变 1；让浏览器先解析 IAM → `E3401_RENT_BROWSER_IAM_CALLS` 变 1；让小程序缺 openid 静默 Native → `E3401_RENT_WEAPP_NOOPENID_CODE` 变 200 且 `E3401_RENT_WEAPP_NOOPENID_RECORDS` 变 1 | dev |
| R2 | `bash scripts/verify-3401.sh r2 > docs/evidence/3401/R2-renewal.txt 2>&1` | `docs/evidence/3401/R2-renewal.txt` | `E3401_RENEWAL_BROWSER_CODEURL=1`、`E3401_RENEWAL_BROWSER_METHOD_NATIVE=1`、`E3401_RENEWAL_BROWSER_JSAPI_CALLS=0`、`E3401_RENEWAL_DAYS=1`、`E3401_RENEWAL_AMOUNT_CENTS=3600`、`E3401_RENEWAL_WEAPP_PREPAYID=1`、`E3401_RENEWAL_WEAPP_METHOD_JSAPI=1`、`E3401_RENEWAL_WEAPP_NOOPENID_CODE=40002`、`E3401_RENEWAL_WEAPP_NOOPENID_RECORDS=0` | `1` / `1` / `0` / `1` / `3600` / `1` / `1` / `40002` / `0` | renewal 分支改回「无 openid 一律 40002」→ `E3401_RENEWAL_BROWSER_CODEURL` 变 0；丢掉 days 回填 → `E3401_RENEWAL_DAYS` 变 0；小程序缺 openid 静默 Native → `E3401_RENEWAL_WEAPP_NOOPENID_CODE` 变 200 | dev |
| R3 | `bash scripts/verify-3401.sh r3 > docs/evidence/3401/R3-membership.txt 2>&1` | `docs/evidence/3401/R3-membership.txt` | `E3401_MEMBERSHIP_BROWSER_CODEURL=1`、`E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY=1`、`E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE=1`、`E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS=0`、`E3401_MEMBERSHIP_WEAPP_PREPAYID=1`、`E3401_MEMBERSHIP_WEAPP_METHOD_JSAPI=1`、`E3401_MEMBERSHIP_WEAPP_NOOPENID_CODE=40002`、`E3401_M3400_SUITE_EXIT=0` | `1` / `1` / `1` / `0` / `1` / `1` / `40002` / `0` | membership 分支保留 openid 判定 → `E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE` 变 0、`E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS` 变 1；#3400 套件未翻转 → `E3401_M3400_SUITE_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3401.sh r4 > docs/evidence/3401/R4-h5-render.txt 2>&1` | `docs/evidence/3401/R4-h5-render.txt` | `E3401_H5_PREPAY_HEADER_H5=1`、`E3401_H5_PREPAY_ORDER_TYPE_RENEWAL=1`、`E3401_H5_QR_OVERLAY=1`、`E3401_H5_QR_TITLE=1`、`E3401_H5_QUERY_CALLS=1`、`E3401_H5_PREPAYID_OVERLAY=0`、`E3401_H5_PREPAYID_ALERT=1`、`E3401_H5_PREPAYID_QUERY_CALLS=0`、`E3401_H5_PREPAYID_SUCCESS=0` | `1` / `1` / `1` / `1` / `1` / `0` / `1` / `0` / `0` | 删掉 `x-client-platform: h5` → `E3401_H5_PREPAY_HEADER_H5` 变 0；把 `prepay_id` 当成功 → `E3401_H5_PREPAYID_OVERLAY` 变 1 或 `E3401_H5_PREPAYID_SUCCESS` 变 1；不轮询 → `E3401_H5_QUERY_CALLS` 变 0 | dev |
| R5 | `bash scripts/verify-3401.sh r5 > docs/evidence/3401/R5-regression.txt 2>&1` | `docs/evidence/3401/R5-regression.txt` | `E3401_REGRESSION_EXIT=0`、`E3401_REGRESSION_PASS=12`、`E3401_REGRESSION_FAIL=0`、`E3401_WEAPP_HEADER_SITES=6` | `0` / `12` / `0` / `6` | 漏翻任一用例（仍无头且断言 JSAPI）→ `E3401_REGRESSION_EXIT` 非 0；漏加头 → `E3401_WEAPP_HEADER_SITES` 小于 6 | dev |
| R6 | `bash scripts/verify-3401.sh r6 > docs/evidence/3401/R6-docs.txt 2>&1` | `docs/evidence/3401/R6-docs.txt` | `E3401_DOC_API_CONTRACT=1`、`E3401_DOC_API_HEADER=1`、`E3401_DOC_API_BROWSER_NATIVE=1`、`E3401_DOC_API_WEAPP_JSAPI=1`、`E3401_DOC_FEATURES_NATIVE=1`、`E3401_DOC_FEATURES_MWEB=0`、`E3401_DOC_H5WEAPP_A2=1`、`E3401_DOC_H5WEAPP_21=1`、`E3401_DOC_H5WEAPP_C9=1`、`E3401_DOC_H5WEAPP_C7_PRESERVED=1`、`E3401_DOC_H5WEAPP_C8_PRESERVED=1` | `1` / `1` / `1` / `1` / `1` / `0` / `1` / `1` / `1` / `1` / `1` | 只改 api.md 不改 features.md → `E3401_DOC_FEATURES_NATIVE` 变 0；漏登 C9 或误用 C8 → `E3401_DOC_H5WEAPP_C9` 变 0 且 `E3401_DOC_H5WEAPP_C8_PRESERVED` 变 0；覆盖 C7(#3400) → `E3401_DOC_H5WEAPP_C7_PRESERVED` 变 0；遗漏 §2.1 provider 行 → `E3401_DOC_H5WEAPP_21` 变 0；A2 未保留既有 `见 #3401` 或未追加 provider 措辞 → `E3401_DOC_H5WEAPP_A2` 变 0；保留「H5 移动端」→ `E3401_DOC_FEATURES_MWEB` 变 1 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3401/R1-provider-rent.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3401/R2-renewal.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3401/R3-membership.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3401/R4-h5-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3401/R5-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3401/R6-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Workload

- Size: L
- Basis: 11 个实现/测试/文档/runner 文件（后端 handler + 3 个后端测试/翻转文件 + H5 页面 + 1 个前端渲染测试 + 3 份核心/差异文档 + 1 个 runner）+ 6 条合同行；跨端（H5 + backend）、含 API 契约变更（provider 选择与响应形态）与跨 Issue 语义翻转（#3400），无迁移/无模型字段/无新依赖；不拆分的原因：服务端判定与 H5 兜底任一半独走都无法让顾客完成支付
- Confidence: medium（依赖 #3400 先落地 `payProviderFor`；真实扫码与真机支付留验收阶段）

### Files（变更文件清单）

- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/wechatpay_prepay_provider_3401_test.go`
- `backend/handlers/membership_flow_test.go`
- `backend/handlers/membership_prepay_3400_test.go`
- `backend/handlers/membership_dupe_1752_test.go`
- `backend/handlers/registration_session_test.go`
- `backend/handlers/renewal_prepay_days_test.go`
- `backend/handlers/coupon_pricing_2291_test.go`
- `backend/handlers/coupon_permille_1751_test.go`
- `scripts/verify-3400.sh`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/payment-provider-3401.test.jsx`
- `docs/spec/api/api.md`
- `docs/spec/features.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3401.sh`
- `docs/evidence/3401/plan.md`
- `docs/evidence/3401/evidence.json`
- `docs/evidence/3401/R1-provider-rent.txt`
- `docs/evidence/3401/R2-renewal.txt`
- `docs/evidence/3401/R3-membership.txt`
- `docs/evidence/3401/R4-h5-render.txt`
- `docs/evidence/3401/R5-regression.txt`
- `docs/evidence/3401/R6-docs.txt`
- `docs/evidence/3401/pre-ready-3401.json`

*Model: DeepSeek V4.1 Flash 1214*



