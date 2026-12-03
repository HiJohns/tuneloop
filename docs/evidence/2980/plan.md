## Accepted Plan — #2980 零押金订单「评测死路」：支付闸门的 zero 判据改按信用路径 (Rev 2)

**Tags**: bug, code:go, code:js, api-contract, ui, doc

> **Rev 2 依据**：Owner 裁定 2026-12-04（`HiJohns` 评论「零押金仍需信用评测，评估金额 = 乐器原价」，时间
> 2026-12-03T19:39:58Z）+ Escalation Packet（`root_cause: plan_stale`，2026-12-03T19:45:08Z）。
> Rev 1 的 Q1/Q2 分离口径（「Q2 保持 #2418 原样不改」）已被裁定**推翻**：zero 档在 `payscore` 路径下
> 必须评测、必须 `approved` 才能支付；豁免只留给**历史空路径**订单。Rev 1 作废，本 Rev 2 取代其全部内容。

### 0. 结论与范围

**Rev 1 的三处错误（本 Rev 修正）**

| # | Rev 1 | 事实（Owner 裁定 + 代码） |
|---|-------|---------------------------|
| 1 | 「Q2 支付闸门保持 #2418 原样，**不改**」 | 裁定要求改：zero+payscore 必须 approved；`depositCents` 不再是 zero 的决定因素 |
| 2 | 新增 `payment_requires_approved` 字段实现 Q1/Q2 分离 | 裁定后 Q1≡Q2（唯一豁免 = 历史空路径），再加同义字段属冗余第三判定，**删除该字段** |
| 3 | 翻转清单只有 `payscore_gate_2332_test.go:213-215` | 遗漏 `services/payscore_gate_test.go:25`、`:93-97`、**`handlers/payscore_gate_2332_test.go:101`**（`enforce=true zero(payscore) 零押金放行` → 必须翻转为 403/40320） |

**现场复现链（静态可复现）**

| # | 环节 | 事实 | 位置 |
|---|------|------|------|
| 1 | 建单 | 单品/批量均落 `credit_state=pending`、`service_order_no=''` | `backend/handlers/user_rental.go:782`、`:1287` |
| 2 | 信用路径 | 单品强制 `payscore`；批量取 `normalizeDepositCreditPath`（缺省 internal），前端两侧都显式传 `payscore` | `user_rental.go:604`、`:1032`；`frontend-mobile/src/pages/Checkout.jsx:390,1007` |
| 3 | 跳页 | 提交成功无条件进评测页（4 处） | `pages-weapp/Checkout.jsx:342,1017`、`pages/Checkout.jsx:402,1041` |
| 4 | 页首拉状态 | `GET /api/orders/:id/credit-status` 200，`requires_assessment=false`（旧谓词 zero+押金0） | `backend/handlers/payscore_handler.go:56` |
| 5 | 自动补建 | 无 `service_order_no` → `POST /api/orders/:id/credit-assessment` | `frontend-mobile/src/pages/CreditAssessment.jsx:142-145` |
| 6 | 后端拒绝 | 同一谓词 `RequiresCreditApprovalForOrder` 复用为「是否允许发起评测」→ 旧 zero 分支 `depositCents > 0` → false → 400 | `payscore_handler.go:96-99`、`services/payscore_gate.go:31-32` |
| 7 | 死路 | `risk_amount_cents` 恒 0 → 金额 `—`；`state=pending` + `action='assessment'` + `canLaunch=false` → 底部只剩 disabled 按钮 | `CreditAssessment.jsx:249`、`:299-308` |

**根因（一句话）**：`services.RequiresCreditApprovalForOrder` 的 zero 分支用**订单押金金额**判定「是否需要信用评测」，
而新单一律走 `payscore`，`orders.deposit` 对 zero 档恒为 0 → 新单被判「无需评测」（评测入口 400、支付闸门放行），
与「所有新单必经评测」（`docs/spec/features.md:33`、`docs/cases/lease.md:1050`）和 Owner 2026-12-04 裁定正面冲突。

**本单唯一判定（Rev 2）**

```
RequiresCreditApprovalForOrder(tier, creditPath, depositCents) =
    full      → true
    reduced   → true
    zero      → creditPath == "payscore" || depositCents > 0
    default   → false
```

- `creditPath == payscore`：新单/信用免押单，**必须**评测（Owner 2026-12-04）。
- `creditPath != payscore && depositCents > 0`：历史信用免押单（押金>0），保持既有闸门**不放宽**。
- `creditPath != payscore && depositCents == 0`：历史「乐器本身零押金」单，继续豁免（`#2418` R3 兼容，Owner 原话
  「历史空路径（`credit_path=""`）订单继续豁免」）。
- 同一函数同时服务三处：`creditPayload.requires_assessment`（页面是否发起/展示评测）、`CreateAssessment` 发起闸门、
  支付闸门（`order.go:817` / `credit_gate.go:31`）。**不新增第二个谓词、不新增 `payment_requires_approved` 字段。**

**Issue 三条「期望」的落点**

| Issue 期望 | Rev 2 落点 |
|-----------|-----------|
| 1 跳转前判断 `requires_assessment`，不需要评测不进入评测页 | 新单一律 `payscore` 且「所有订单必经评测」（`features.md:33`），故 4 处跳转**保持不动**；「不需要评测」只可能是历史空路径单，由第 3 行兜底出口处理 |
| 2 页面「无需评测」有文案 + 可返回支付 | 页面新增终态：`requires_assessment=false` → 卡片「本单无需信用评测，可直接支付」+ 主按钮「返回继续支付」（R4） |
| 3 负例：不得出现 POST 400 但仍停在评测页的死路 | 修复后 zero+payscore 的 POST 恒 200（R2）；残余 400（历史空路径/乐器原价 0）时页面给「返回订单」出口（R4）；负例 token `R4_ZERO_PENDING_RETURNPAY=0`（pending 时**不得**给「返回继续支付」，否则二次死路） |

**为什么单 Issue 不拆分**：一个判据（zero 分支）+ 它的 4 个消费点（payload / 发起闸门 / 支付闸门 / 页面出口）必须同批
生效；拆开必出现「后端放行、页面仍灰」或「页面给出口、支付仍被拦」的半修状态（正是本单现场）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|--------------------------------|
| 端点权威 | `backend/main.go:813-814`：`userOptionalAuth.POST("/orders/:id/credit-assessment", ...)`、`GET(".../credit-status", ...)`；`userOptionalAuth = api.Group("")`（`main.go:779`）→ 完整路径 `/api/orders/:id/...`。`gh`/本地核对见 `bash scripts/api-endpoint-check.sh --check tmp/ep-2980.txt` → `OK=2 UNKNOWN=0` |
| 文档漂移 | `docs/spec/api/api.md:8745-8746` 写作 `/api/user/orders/...`（注册表不存在）；同节 `:8747` 的闸门描述仍写「`full` 不受影响」（`#2418` 后已错） |
| 谓词调用点（唯一） | `services/payscore_gate.go:27`（定义）← `payscore_handler.go:56`、`:96`、`credit_gate.go:31-32`、`order.go:817` |
| 既有断言全量清单（已 grep） | `grep -rn "DepositTierZero\|\"zero\"" backend --include=*_test.go` → 命中 5 处断言；逐条判翻转/保持见 §2 |
| 前端消费面 | `grep -rn "requires_assessment" frontend-mobile/src` → 生产读取点仅 `utils/creditFlow.mjs:96`；调用方 `pages/CreditAssessment.jsx:188`、`pages/Payment.jsx:124`、`pages-weapp/payment/Payment.jsx:197` |
| 前端测试面 | `creditFlow.test.mjs`（`node --test`，非 vitest）与 `scripts/page-smoke/*.test.jsx`（vitest + jsdom + taro-shim，`npm run smoke`） |
| 测试基建 | 后端复用 `testfixtures.SetupTestDB(t)` + `wechatpay.NewMockPayscoreProvider()` + `testutil.MakeCustomer` + 包内 `ptrCents`（`payscore_flow_2332_test.go:121`）；路由在测试内注册生产同路径（`payscore_flow_2332_test.go:63-66`） |
| 损坏输入拒绝 | 一次性 PG 不可用 → `SetupTestDB` `t.Fatalf`（不 skip、不连 dev 库）；`verify-2980.sh` 任一 token 缺失 → `# RESULT=FAIL` + exit 1；`go test` 零匹配/全 skip → 复用 `scripts/go-test-guard.sh` 判红 |
| 重命令 | `go build` / `go test` / `npm run smoke` / `npm run build:weapp` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep` / `node --test` / `api-endpoint-check.sh` 为秒级轻命令 |
| 工具前置 | `PATH` 含 `/usr/local/go/bin`；Node 22（`nvm use 22`）；`frontend-mobile/node_modules` 已装 |
| P20 反向校验 | 证据产物内**不得**出现「`go test` 且该行无 `-run`」的痕迹 → 编译冒烟行必须写成 `go test ./... -run '^$'` 形态；禁止出现 `FULL_SUITE_EXIT=` / `FULL_GATE_NEW_FAILURES=` / `PANIC_COUNT=` 字样 |
| 盲区登记 | ① 真机/预生产验收属部署侧（见 `## Gate Scope`），不阻塞 ready；② 微信支付分真实 provider 的 `risk_fund` 行为不在单测内（沿用 `#2328`）；③ 历史 zero+非 payscore 且押金>0 的旧单无样本可验（`## Decision Lock` D4） |

### 2. 语义变更：被翻转 / 保持的既有断言（强制清单）

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `backend/services/payscore_gate_test.go:25`（表驱动 `enforce 开启 乐器零押金(payscore) 放行`） | `zero+payscore+deposit=0+未评测` → 放行（true） | **翻转**为拒绝（false） | Owner 2026-12-04：zero 档 payscore 路径必须评测 |
| `backend/services/payscore_gate_test.go:94-97`（`TestAssertOrderPayableZeroDepositPayscore_2418`） | `zero+payscore+deposit=0+""` → 必须 payable | **翻转**为必须 `error`；并**新增正例** `approved` → nil | 同上（裁定明文要求翻转） |
| `backend/handlers/payscore_gate_2332_test.go:101`（`TestPayGate` 表驱动 `enforce=true zero(payscore) 零押金放行`） | 期望 `200 / 20000` | **翻转**为 `403 / 40320`，且订单状态保持 `reserved` | 支付闸门与发起闸门同源；Rev 1 与 Escalation 均遗漏此条 |
| `backend/handlers/payscore_gate_2332_test.go:213-215`（`TestCreditPayloadPackage` 负例 `freeOrder`，`DepositCreditPath=""`） | 断言 `requires_assessment=false`，注释写「乐器零押金（internal）不应再要求评估」 | **断言保持 false**（历史空路径豁免），**注释改写**为「历史空路径（`credit_path=""`）」；并**新增** payscore 同构 order → `true` | 旧注释把「空路径」误标为 internal，会误导后续实现放开 internal |
| `frontend-mobile/src/utils/creditFlow.test.mjs:81`（`notRequired.canPay` 的断言消息） | 消息「乐器零押金/全额档不得被拦截」 | **消息改写**为「历史空路径订单（`requires_assessment=false`）不得被拦截」，断言值不变 | 断言本身仍成立，但旧消息把「零押金」写进豁免语义，属固化旧口径 |
| `backend/services/payscore_gate_test.go:26`（`zero + "" + deposit=0` 放行） | 放行 | **保持** | `#2418` R3 历史兼容，Owner 明确保留 |
| `backend/services/payscore_gate_test.go:22-23`（`zero+payscore+deposit>0` 拒绝/已通过放行） | 拒绝 / 放行 | **保持**（仍在唯一判定覆盖内） | 结果未变，语义来源改为 `payscore` 分支 |
| `backend/services/payscore_gate_test.go:19`（`enforce=false` 放行） | 放行 | **保持** | `PAYSCORE_ENFORCE=false` 灰度语义不变 |
| `backend/handlers/credit_payload_2352_test.go:35`（full → `requires_assessment=true`） | true | **保持** | full 仍要求评测（`#2418` F1） |

**新增负例（「旧行为不再发生」）**：`R1_ZERO_PAYSCORE_PENDING_REJECT=1`（旧缺陷复活 → 0）、
`R2_PAYGATE_REJECT=1`（支付闸门仍放行 zero+payscore+pending → 0）、`R4_ZERO_PENDING_RETURNPAY=0`（pending 时给出
「返回继续支付」→ 1）、`R4_DASH=0`（金额回到「—」→ 1）。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 后端谓词（`backend/services/payscore_gate.go`）

```go
// zero 分支：payscore 新单必须评测（Owner 2026-12-04）；非 payscore 仅当带押金时要求（不放宽既有闸门）；
// 非 payscore 且押金为 0 = 历史「乐器本身零押金」单，继续豁免（#2418 R3）。
case models.DepositTierZero:
    return creditPath == models.DepositCreditPathPayscore || depositCents > 0
```

- 同步改写函数头注释：删除「zero 档仅当订单押金为 0 与信用无关」「`creditPath` 不参与判定」等旧表述，
  改为「发起评测与支付闸门共用本判定；豁免只留给历史非 payscore 零押金单」。
- `AssertOrderPayable` / `AssertOrderPayableIfEnforced` 签名与实现不变（继续转发）。
- 验证：R1 真值表（含 `enforce=false` 与未知档位）。

#### 3.2 后端 handler（`backend/handlers/payscore_handler.go`）

- `creditPayload.requires_assessment` / `CreateAssessment` 闸门**不改逻辑**（同源自动翻转）。
- 仅改文案：`40002` 的「该押金档位无需信用评估」→「该订单无需信用评估（历史零押金订单）」，
  避免把豁免说成「档位」属性（现由路径决定）。
- 验证：R2（HTTP 生产入口 + DB 落库断言）。

#### 3.3 后端测试

- `backend/services/payscore_gate_test.go`：按 §2 翻转 2 处、把用例名改成「未评估拒绝」语义，新增
  `zero+payscore+deposit=0+approved → 放行` 与 `tier="vip" → 不要求`。
- `backend/handlers/payscore_gate_2332_test.go`：翻转 `:101`；`freeOrder` 注释改写并按 §2 补 payscore 对照。
- 新增 `backend/handlers/payscore_zero_assessment_2980_test.go`（生产入口 + 一次性 PG）：
  1. `TestZeroDepositAssessment2980`：zero+payscore+deposit=0、乐器 `TotalPrice=100000`、`credit_state=pending`、
     `service_order_no=''` → `POST /api/orders/:id/credit-assessment` = 200/20000；DB `credit_risk_amount_cents=100000`、
     `credit_service_order_no` 非空、`credit_state=pending`；响应 `requires_assessment=true`。
  2. `TestZeroDepositAssessmentLegacyEmptyPath2980`：同构但 `deposit_credit_path=""` → 400/40002（历史豁免单不发起评测）。
  3. `TestZeroDepositAssessmentPriceZero2980`：乐器 `TotalPrice=0` → 400/40002（不伪造成功，沿用 `#2327 D0`）。
  4. `TestZeroDepositPayGate2980`：`AssertOrderPayableIfEnforced("zero","payscore","pending",0,true)` → error；
     `approved` → nil（支付闸门与发起闸门同向）。
  每个用例用 `t.Logf` 输出 §Evidence Contract 的 token，供 `verify-2980.sh r2` grep（`-v` 运行）。

#### 3.4 前端评测页（`frontend-mobile/src/pages/CreditAssessment.jsx`）

1. **金额**：`riskAmountCents > 0 ? ¥… : t('待微信返回')`（`docs/spec/ui/ui.md` §8.3 禁止「—」）。
2. **自动补建前置**：初始化 effect 在 `current.requires_assessment === false` 时**不**调用 `startAssessment`
   （历史单调用必得 40002，会把页面变成错误态）。
3. **无需评测终态**：`gate.canPay && state !== CREDIT_STATE.APPROVED` 时渲染卡片「本单无需信用评测，可直接支付」。
4. **底部出口（顺序固定）**：
   1) `state === APPROVED` → 「返回继续支付」（现状）；
   2) `error !== ''` → 「返回订单」（**新增**：消除 POST 400/502 或状态拉取失败后的无出口页面）；
   3) `gate.canPay`（=`requires_assessment=false`）→ 「返回继续支付」；
   4) `gate.action === 'blocked'` → 「返回订单」（现状）；
   5) 其余 → 现状拉起按钮（`去微信完成评测` / `评测进行中`(disabled)）。
5. **禁止**：新增原生 HTML 交互/媒体标签；weapp 不自绘页首（`!env.isMiniProgram` 分支保持现状）。
6. **不改** `utils/creditFlow.mjs`（其 `requires_assessment` 语义本就等于本单一判定）。

- 验证：R4（`render(` + `screen` + `fireEvent.click`，jsdom，真实点击）。

#### 3.5 前端测试

- 新增 `frontend-mobile/scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx`（vitest）：4 个 fixture
  （zero+pending 有 package / legacy `requires_assessment=false` / full+pending 回归 / POST 502 错误态），
  断言金额、出口按钮、点击后跳转、无 render 错误。
- `frontend-mobile/src/utils/creditFlow.test.mjs`：按 §2 改写 `:81` 的断言消息（值不变）。

#### 3.6 文档（核心文档同步，见 `## Core Update`）

- `docs/spec/api/api.md` §15.2：路径纠正 + `requires_assessment` 语义 + 闸门三档一致 + `40002` 两种触发条件。
- `docs/spec/ui/ui.md` §8.2（闸门三档一致，zero 不豁免）、§8.3（金额无「—」、历史单出口、错误态出口）。
- `docs/cases/lease.md`「评测状态与支付闸门」：删除「唯一例外是订单押金为 0」，改为「payscore 新单（含 zero）
  必须 `approved`；豁免只限历史非 payscore 零押金单」；同步修订「流程」第 2 条中相同表述。

### 4. 前端可达性沙盘（角色 × 状态 × 控件）

角色固定为**顾客**（`userOptionalAuth` 路由组只校验登录态）。所有控件均为 Taro `Button/Text/View`。

| # | 订单状态 | 应看到 | 应能做 | 承载控件 | 判定 |
|---|---------|--------|--------|----------|------|
| S1 | zero+payscore+pending，有 package | 金额=乐器原价、状态「评测进行中」、入口卡片 | 拉起评测 | `去微信完成评测`（可点） | 通过（本单目标态） |
| S2 | zero+payscore+pending，无 package（mock/未配置） | 同上 + 「微信未返回拉起凭证」 | 返回上一页（原生导航栏/H5 页首返回） | `评测进行中`(disabled) + 页首返回 | 通过（不伪造拉起，沿用 `#2327 D0`） |
| S3 | zero+payscore+approved | 金额、状态「评测通过」 | 返回支付 | `返回继续支付` | 通过 |
| S4 | zero+payscore+rejected | 金额、状态「评测未通过」、说明 | 返回订单 | `返回订单` | 通过（与 `#2352 F2` 一致，不提供绕过） |
| S5 | 历史 `requires_assessment=false`（`credit_path=""`） | 「本单无需信用评测，可直接支付」 | 返回支付 | `返回继续支付` | 通过（本单新增，原状为灰按钮） |
| S6 | POST 失败（40002/502） | 错误文案 + 可点出口 | 返回订单 | `返回订单` | 通过（本单新增，原状为死路） |
| S7 | full+pending | 金额、状态、入口 | 拉起评测 | `去微信完成评测`/`评测进行中` | 通过（不得出现「返回继续支付」） |

R4 的 token 逐条覆盖 S1/S5/S6/S7 与「pending 不给返回支付」的负例。

### 5. 不变量（审计逐条核对）

1. **唯一判定**：zero 规则只存在于 `services/payscore_gate.go`；payload、发起闸门、支付闸门、前端全部消费它，
   不新增 `payment_requires_approved` 或第三份内联判定。
2. **不放大**：非 payscore 且押金>0 的历史单仍要求 `approved`（不得因本单放宽）。
3. **不伪造**：乐器原价 0 → 仍 `40002`；provider 失败 → 仍 `502`。
4. **不静默吞错**：`startAssessment` 非「无需评测」失败仍 `setError` 展示。
5. **无死路**：任何 payload 组合下评测页底部至少一个可点控件（S1–S7）。

## Bug Reflection Matrix

| # | 缺陷面 | 触发条件 | 根因 | 修复点 | 覆盖行 | 负例断言 |
|---|--------|----------|------|--------|--------|----------|
| B1 | zero+payscore 被判「无需评测」 | 任意零押金乐器下单 | zero 分支用 `depositCents > 0`（新单恒 0） | 3.1 zero 判据改 payscore | R1 | `R1_ZERO_PAYSCORE_REQUIRE=0` → R1 失败 |
| B2 | 发起评测 400 与页面预期矛盾 | 页面自动补建 | 发起闸门复用同一缺陷谓词 | 3.1（同源翻转） | R2 | `R2_ZERO_HTTP=400` → R2 失败 |
| B3 | 支付闸门反而放行 zero 未评测单 | enforce=true 且 zero+payscore+pending | 同上 | 3.1 | R1 / R2 | `R2_PAYGATE_REJECT=0` → R2 失败 |
| B4 | 金额显示「—」 | `risk_amount_cents=0` | 页面用 `'—'` 兜底 | 3.4-1 | R4 | `R4_DASH=1` → R4 失败 |
| B5 | 页面无出口（只有灰按钮） | `canPay=false` 且 `canLaunch=false` | 底部只有拉起按钮分支 | 3.4-3/3.4-4 | R4 | `R4_ERROR_RETURN_ORDER=0` → R4 失败 |
| B6 | pending 时误给「返回继续支付」 | 零押金 pending | 若按 Rev 1 的 Q2 分离实现 | 3.4-4 顺序 | R4 | `R4_ZERO_PENDING_RETURNPAY=1` → R4 失败 |
| B7 | 历史豁免被扩大成「所有内部路径都免评测」 | zero+internal 历史单 | 若用 `creditPath != ""` 一刀切 | 3.1 分支保留 `depositCents > 0` | R1 | `R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=0` → R1 失败 |
| B8 | 前端把 zero 藏起来不进评测页（静默实现方案 A） | 前端自行跳过跳转 | 用前端补丁替代后端判据 | Out of Scope 明确禁止 | R4 | `R4_ZERO_PENDING_LAUNCH=0` → R4 失败 |
| B9 | 既有断言固化旧语义 | 跑 `./services`、`./handlers` | 4 处断言写死「zero 放行」 | §2 翻转清单 | R1 / R2 / R3 | 任一旧断言未翻转 → 定向测试 exit 非 0 |
| B10 | 文档继续写「唯一例外=订单押金为 0」 | 后续实现/审计读文档 | 核心文档口径过期 | 3.6 | R6 | `R6_LEASE_LEGACY_EMPTY=0` → R6 失败 |
| B11 | 证据用 full/approved 场景替代 zero 场景 | 采集证据时挑容易的 fixture | 无 fixture 约束 | R2/R4 fixture 固定 zero 档 | R2 / R4 | `R2_ZERO_RISK!=100000` → R2 失败 |

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §15.2（`:8739-8749`） | 两条路径写作 `/api/user/orders/...`（注册表不存在）；只列 `credit_risk_amount_cents`；闸门写「`full` 不受影响」 | ① 路径改为 `POST /api/orders/:id/credit-assessment`、`GET /api/orders/:id/credit-status`；② 登记 `requires_assessment`（= 本单唯一判定，zero+payscore 为 true，历史非 payscore 零押金单为 false）；③ 闸门改为「`full`/`reduced`/`zero` 在 `PAYSCORE_ENFORCE=true` 下均要求 `approved`；零押金 `payscore` 单不豁免」；④ `40002` 两种触发（历史豁免单 / 乐器原价 0） | 路径与代码不一致会误导下游（`#2772` 同类教训）；闸门口径过期会再次被读成「zero 免评测」 |
| `docs/spec/ui/ui.md` §8.2（`:4033-4036`） | 「`reduced` / `zero` 订单在未 approved 时禁用支付」 | 改为「`full` / `reduced` / `zero` 三档一致；`zero` 的 `payscore` 新单同样必须 `approved`」 | 与本单判据 + `#2418` 对齐 |
| `docs/spec/ui/ui.md` §8.3（`:4038-4043`） | 未规定「无需评测」终态与错误态出口；只有「不得显示 —」 | 追加：① 金额未返回时显示「待微信返回」，不得「—」；② `requires_assessment=false`（历史单）显示「本单无需信用评测」+「返回继续支付」；③ 发起评测失败时必须给出「返回订单」出口，禁止只有 disabled 按钮；④ pending + 未 approved 时**不得**给「返回继续支付」 | 本单现场正是「— + 灰按钮无出口」；规格缺条款导致实现与审计都无判据 |
| `docs/cases/lease.md`「评测状态与支付闸门」（`:1078-1085`）与「流程」第 2 条（`:1050`） | 写「唯一例外是乐器本身零押金——判据为订单押金为 0」 | 改为「`payscore` 新单（含 zero、含乐器原价>0 的零押金乐器）未 `approved` 一律拦截；豁免只限**历史非 payscore** 零押金单（`deposit_credit_path` 非 payscore 且 `orders.deposit=0`）」；标注 Owner 2026-12-04 裁定 | 现有措辞会被读成「零押金不评测」，正是本次实现偏差来源 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 谓词真值表：zero 按信用路径判定，历史非 payscore 零押金单仍豁免，押金>0 历史单不放宽 | `backend/services/payscore_gate.go`、`backend/services/payscore_gate_test.go` | `bash scripts/verify-2980.sh r1` | `tier ∈ {full,reduced,zero,unknown}` × `creditPath ∈ {payscore,"",internal}` × `deposit ∈ {0,50000}` × `enforce ∈ {true,false}` | 后端 | `R1_FULL_REQUIRE=1`、`R1_REDUCED_REQUIRE=1`、`R1_ZERO_PAYSCORE_REQUIRE=1`、`R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=0`、`R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=1`、`R1_UNKNOWN_REQUIRE=0`、`R1_ZERO_PAYSCORE_PENDING_REJECT=1`、`R1_ZERO_PAYSCORE_APPROVED_PASS=1`、`R1_ENFORCE_OFF_PASS=1`、`R1_OK=1` | R1 |
| R2 零押金订单发起评测：生产入口 200 + 落库 + 载荷；历史空路径与零价乐器仍拒绝 | `backend/handlers/payscore_handler.go`、`backend/handlers/payscore_zero_assessment_2980_test.go`、`backend/handlers/payscore_gate_2332_test.go` | `bash scripts/verify-2980.sh r2` | 一次性 PG + mock provider；`zero+payscore+deposit=0`、乐器 `TotalPrice=100000`；负例：`credit_path=""`、乐器价 0 | 后端 | `R2_ZERO_HTTP=200`、`R2_ZERO_CODE=20000`、`R2_ZERO_STATE=pending`、`R2_ZERO_RISK=100000`、`R2_ZERO_SERVICE_NO=1`、`R2_ZERO_REQUIRES=1`、`R2_LEGACY_HTTP=400`、`R2_LEGACY_CODE=40002`、`R2_PRICE0_HTTP=400`、`R2_PRICE0_CODE=40002`、`R2_PAYGATE_REJECT=1`、`R2_OK=1` | R2 |
| R3 前端闸门回归：服务端新载荷下 zero pending 不可支付、legacy 可支付 | `creditGate`（`creditFlow.mjs`，逻辑不改）、`frontend-mobile/src/utils/creditFlow.test.mjs` | `bash scripts/verify-2980.sh r3` | 载荷：zero+pending / zero+approved / zero+rejected / legacy `requires_assessment=false` | H5 + weapp（同一 `.mjs`） | `R3_ZERO_PENDING_CANPAY=0`、`R3_ZERO_PENDING_ENTRY=1`、`R3_ZERO_APPROVED_CANPAY=1`、`R3_ZERO_REJECTED_ACTION=blocked`、`R3_LEGACY_NOTREQ_CANPAY=1`、`R3_LEGACY_NOTREQ_ENTRY=0`、`R3_NODE_TEST_FAIL=0`、`R3_OK=1` | R3 |
| R4 评测页渲染：金额无「—」、pending 不给返回支付、历史单与错误态有可点出口 | `frontend-mobile/src/pages/CreditAssessment.jsx`、`frontend-mobile/scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx` | `bash scripts/verify-2980.sh r4` | fixture A zero+pending（`risk=100000`、有 package）；B legacy `requires_assessment=false`；C full+pending；D POST 502 | H5（jsdom `render(` + `screen` + `fireEvent`） | `R4_AMOUNT=¥1000.00`、`R4_DASH=0`、`R4_ZERO_PENDING_RETURNPAY=0`、`R4_ZERO_PENDING_LAUNCH=1`、`R4_LEGACY_NOASSESS_TEXT=1`、`R4_LEGACY_RETURNPAY=1`、`R4_LEGACY_RETURN_CLICK=1`、`R4_ERROR_RETURN_ORDER=1`、`R4_FULL_PENDING_RETURNPAY=0`、`R4_RENDER_ERRORS=0`、`R4_OK=1` | R4 |
| R5 构建与静态门禁：编译、定向测试、编译冒烟、格式、lint/组件冒烟、weapp 产物探针、端点登记 | `scripts/verify-2980.sh` | `bash scripts/verify-2980.sh r5` | 修后工作树（重命令经 `scripts/heavy-run.sh`，Node 22） | 后端 + H5/weapp | `R5_GO_BUILD_EXIT=0`、`R5_COMPILE_SMOKE_EXIT=0`、`R5_TARGETED_TEST_EXIT=0`、`R5_GOFMT_DIFF=0`、`R5_ESLINT_EXIT=0`、`R5_VITEST_EXIT=0`、`R5_WEAPP_BUILD_EXIT=0`、`R5_WXML_RAW_HTML_FILES=0`、`R5_ENDPOINT_TOTAL=2`、`R5_ENDPOINT_UNKNOWN=0`、`R5_OK=1` | R5 |
| R6 文档口径：路径纠正 + 判据登记 + 客户端出口契约 + 闸门例外收敛 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md` | `bash scripts/verify-2980.sh r6` | 修后文档只读 token 断言 | 文档 | `R6_API_PATH_ASSESS=1`、`R6_API_PATH_STATUS=1`、`R6_API_NO_USER_PATH=1`、`R6_API_FIELD_REQUIRES=1`、`R6_API_GATE_ZERO=1`、`R6_UI_TIERS=1`、`R6_UI_NO_DASH=1`、`R6_UI_LEGACY_EXIT=1`、`R6_LEASE_ZERO_PAYSCORE=1`、`R6_LEASE_LEGACY_EMPTY=1`、`R6_OK=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 纯函数矩阵：`(full,payscore,0)`、`(reduced,payscore,0)`、`(zero,payscore,0)`、`(zero,"",0)`、`(zero,"",50000)`、`(zero,internal,50000)`、`(vip,payscore,0)`；同 fixture 跑 `RequiresCreditApprovalForOrder` 与 `AssertOrderPayableIfEnforced`（pending/approved/enforce=false） | `go test ./services -run TestCreditPredicates2980`（生产符号 `services/payscore_gate.go`，`bash scripts/verify-2980.sh r1` 包装） | `docs/evidence/2980/R1-predicates.txt` | 首行 provenance；`R1_FULL_REQUIRE=1`、`R1_REDUCED_REQUIRE=1`、`R1_ZERO_PAYSCORE_REQUIRE=1`、`R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=0`、`R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=1`、`R1_UNKNOWN_REQUIRE=0`、`R1_ZERO_PAYSCORE_PENDING_REJECT=1`、`R1_ZERO_PAYSCORE_APPROVED_PASS=1`、`R1_ENFORCE_OFF_PASS=1`、`R1_OK=1`；末行 `# RESULT=PASS` | `R1_ZERO_PAYSCORE_REQUIRE=0`（缺陷复活）；`R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=1`（破坏 #2418 历史兼容）；`R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=0`（放宽历史押金单闸门）→ FAIL |
| R2 | 一次性 PG：`User(u2980/active)`、`Instrument(TotalPrice=100000)`、`Order(zero,payscore,deposit=0,pending,service_order_no="")`；负例 1 同构但 `credit_path=""`；负例 2 乐器 `TotalPrice=0` | `POST /api/orders/:id/credit-assessment`（`PayscoreHandler.CreateAssessment`，生产注册 `backend/main.go:813`） | `docs/evidence/2980/R2-zero-assessment.txt` | `R2_ZERO_HTTP=200`、`R2_ZERO_CODE=20000`、`R2_ZERO_STATE=pending`、`R2_ZERO_RISK=100000`（取自 DB `orders.credit_risk_amount_cents`）、`R2_ZERO_SERVICE_NO=1`（DB 非空）、`R2_ZERO_REQUIRES=1`、`R2_LEGACY_HTTP=400`、`R2_LEGACY_CODE=40002`、`R2_PRICE0_HTTP=400`、`R2_PRICE0_CODE=40002`、`R2_PAYGATE_REJECT=1`、`R2_OK=1` | `R2_ZERO_HTTP=400`（未修）；`R2_PRICE0_HTTP=200`（伪造成功）；`R2_LEGACY_HTTP=200`（历史豁免被取消）；`R2_PAYGATE_REJECT=0`（支付闸门仍放行）→ FAIL |
| R3 | `creditGate` 直调：`{requires_assessment:true,credit_state:pending}`、`approved`、`rejected`、`{requires_assessment:false,credit_state:""}`；另跑 `node --test src/utils/creditFlow.test.mjs` | `frontend-mobile/src/utils/creditFlow.mjs::creditGate`（`bash scripts/verify-2980.sh r3`） | `docs/evidence/2980/R3-gate.txt` | `R3_ZERO_PENDING_CANPAY=0`、`R3_ZERO_PENDING_ENTRY=1`、`R3_ZERO_APPROVED_CANPAY=1`、`R3_ZERO_REJECTED_ACTION=blocked`、`R3_LEGACY_NOTREQ_CANPAY=1`、`R3_LEGACY_NOTREQ_ENTRY=0`、`R3_NODE_TEST_FAIL=0`、`R3_OK=1` | `R3_ZERO_PENDING_CANPAY=1`（零押金被误放行）；`R3_ZERO_PENDING_ENTRY=0`（入口消失）；`R3_LEGACY_NOTREQ_CANPAY=0`（历史单被误拦）→ FAIL |
| R4 | jsdom `render(<CreditAssessment />,{wrapper:MemoryRouter})`，`globalThis.fetch` 桩：A=`zero/pending/risk=100000/package=pkg-2980`；B=`requires_assessment:false,credit_state:""`；C=`full/pending`；D=A 但 POST 返回 502 | `render(` + `screen` + `fireEvent`（`@testing-library/react`，`bash scripts/verify-2980.sh r4`） | `docs/evidence/2980/R4-page.txt` | `R4_AMOUNT=¥1000.00`、`R4_DASH=0`、`R4_ZERO_PENDING_RETURNPAY=0`、`R4_ZERO_PENDING_LAUNCH=1`、`R4_LEGACY_NOASSESS_TEXT=1`、`R4_LEGACY_RETURNPAY=1`、`R4_LEGACY_RETURN_CLICK=1`（点击后路由到 `/payment?type=rent&id=o2980`）、`R4_ERROR_RETURN_ORDER=1`、`R4_FULL_PENDING_RETURNPAY=0`、`R4_RENDER_ERRORS=0`、`R4_OK=1` | 金额出现「—」（`R4_DASH=1`）；pending 出现「返回继续支付」（`R4_ZERO_PENDING_RETURNPAY=1`）；legacy 无出口（`R4_LEGACY_RETURNPAY=0`）；错误态无出口（`R4_ERROR_RETURN_ORDER=0`）；渲染抛错 → FAIL |
| R5 | 修后工作树；端点清单 2 条；Node 22；重命令经 `scripts/heavy-run.sh` | `bash scripts/verify-2980.sh r5` | `docs/evidence/2980/R5-build.txt` | `R5_GO_BUILD_EXIT=0`、`R5_COMPILE_SMOKE_EXIT=0`（`go test ./... -run '^$'` 形态）、`R5_TARGETED_TEST_EXIT=0`（`./services`、`./handlers` 定向 `-run`）、`R5_GOFMT_DIFF=0`、`R5_ESLINT_EXIT=0`、`R5_VITEST_EXIT=0`、`R5_WEAPP_BUILD_EXIT=0`、`R5_WXML_RAW_HTML_FILES=0`、`R5_ENDPOINT_TOTAL=2`、`R5_ENDPOINT_UNKNOWN=0`、`R5_OK=1` | 任一 EXIT 非 0、`WXML_RAW_HTML_FILES>0`、`ENDPOINT_TOTAL!=2`、证据内出现无 `-run` 的测试命令（P20）→ FAIL |
| R6 | 修后三份文档 | `bash scripts/verify-2980.sh r6` | `docs/evidence/2980/R6-docs.txt` | `R6_API_PATH_ASSESS=1`、`R6_API_PATH_STATUS=1`、`R6_API_NO_USER_PATH=1`、`R6_API_FIELD_REQUIRES=1`、`R6_API_GATE_ZERO=1`、`R6_UI_TIERS=1`、`R6_UI_NO_DASH=1`、`R6_UI_LEGACY_EXIT=1`、`R6_LEASE_ZERO_PAYSCORE=1`、`R6_LEASE_LEGACY_EMPTY=1`、`R6_OK=1` | 文档仍写 `/api/user/orders/`；闸门仍写「full 不受影响」；lease.md 仍写「唯一例外=订单押金为 0」→ FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须是本单
  `fix(issue-2980)` 提交；`docs/evidence/2980/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **row count**：R1 10 行 token；R2 11；R3 8；R4 11；R5 11；R6 11（另加 provenance 与 `# RESULT=` 行）。
- **language**：页面文案为中文源串（`t('…')`）；`R4_LEGACY_NOASSESS_TEXT=1` 断言逐字含「本单无需信用评测」。
- **derived values**：`R2_ZERO_RISK` 取自 DB 列而非响应回显；`R2_ZERO_SERVICE_NO` 取自 DB 非空；`R4_AMOUNT` 取自 DOM 文本。
- **negative**：见 G0 各行 negative 列，均以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定 / 变更时的处理 |
|--------|--------|----------|----------------------|
| D1 口径 = **zero 档 payscore 路径必须评测**（不得因订单押金 0 豁免）；金额 = 乐器原价 | Architect（依据 Owner 2026-12-04 裁定 + `features.md:33` + `lease.md:1050`） | 本计划接受即锁定 | 若 Owner 再改判「零押金不评测」→ 本计划作废，须补 `## Core Update`（三份核心文档）后重新 `/analyze`；`/work` 不得二选一 |
| D2 不新增 `payment_requires_approved`：发起与支付共用同一判定（Rev 1 的 Q1/Q2 分离**取消**） | Architect | 本计划接受即锁定 | 若实现中引入第二字段 → 违反「唯一判定」，审计 REJECT |
| D3 页面读 `credit.requires_assessment` 仅用于「跳过自动补建」与「无需评测」文案；支付/入口判定仍由 `creditGate` 单一负责 | Architect | 本计划接受即锁定 | 若页面内重写 canPay 判定 → 第三份判定，REJECT |
| D4 历史非 payscore 零押金单：押金 0 豁免、押金>0 仍要求 `approved`（不放宽既有闸门）；无样本数据可验 | Architect | 本计划接受即锁定 | 若有样本证明这类单不应受闸门 → 另立 Issue，不在本单扩范围 |
| D5 金额：`risk_amount_cents<=0` 显示「待微信返回」，禁止「—」；页面不得自算金额 | Architect（`ui.md` §8.3 落地，#2333 R8） | 本计划接受即锁定 | 自算金额 → 违反 #2333 R8；保留「—」 → 违反核心文档 |
| D6 4 处下单跳转**不改**（所有订单必经评测）；不实现「前端按档位跳过评测页」 | Architect（`features.md:33`） | 本计划接受即锁定 | 前端自行跳过 → 静默实现方案 A，REJECT |
| D7 附带数据问题（空名称乐器 `1cf19d13…`、零押金乐器在可租列表）不在本单 | Owner（DB 写需授权） | 本单不开工 | 并入需 DB 写权限与语义裁定，超出 `/work` 边界；不得静默改数据 |
| D8 全量测试不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate-Board #2450 已核验 OPEN 且 `type:batch` | 若看板关闭/换波 → `/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2980 --summary-file docs/evidence/2980/work-summary.md --changed-files docs/evidence/2980/changed-files.txt --evidence-file docs/evidence/2980/evidence.json --report docs/evidence/2980/pre-ready-2980.json`
- 行级验证：`bash scripts/verify-2980.sh r1` … `r6`（逐行 PASS/FAIL，产物落 `docs/evidence/2980/`）。
- 本单执行：`go build ./...` + `cd backend && go test ./services ./handlers -run 'TestCreditPredicates2980|TestPayGate|TestCreditPayloadPackage|TestZeroDeposit'` +
  `go test ./... -run '^$'` 编译冒烟 + `go vet ./services ./handlers`；全量由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧（不阻塞 ready）：预生产用零押金乐器下一单（`deposit=0`）——期望评测页金额 = 乐器原价、可拉起评测、
  pending 时只有「去微信完成评测」；评测通过后可支付；回执写入 `docs/evidence/2980/R7-manual.md`。
  现场遗留单 `YL20261204-001` 可直接复测（修复后应显示金额并可发起评测）。

## Out of Scope

- **方案 A（零押金乐器不进入评测页）**：与 `features.md:33` / `ui.md` §8.2/8.3 / `lease.md:1050` 冲突，需 `## Core Update` +
  Owner 裁定后另立 Issue；本单不做，也不得用前端「隐藏入口」变相实现。
- 4 处下单后跳转（`pages/Checkout.jsx:402,1041`、`pages-weapp/Checkout.jsx:342,1017`）：所有订单进入评测页属既有规格，**不改**。
- `frontend-mobile/src/utils/creditFlow.mjs` 的 `creditGate` 判定逻辑：语义不变，本单只改其测试断言消息；若实现中发现必须改逻辑，
  属计划缺口 → `root_cause: plan_gap` 回 Architect。
- `pages/Payment.jsx` / `pages-weapp/payment/Payment.jsx`：只消费 `creditGate`，行为由 R3 覆盖，**不改**。
- `#2979`（重复地址提示 + 未等待确认就跳评测页）：独立单。
- 附带数据问题（空名称测试乐器、零押金乐器在可租列表）：DB/数据治理，需 Owner 授权（D7）。
- 微信支付分真实 provider 联调与 `PAYSCORE_ENFORCE` 灰度开关（`#2328` / `#2327` D9）：不碰。
- 历史订单迁移/回填：不追溯（沿用 `#2352` 历史兼容条款）。
- i18n 清单刷新（`docs/ops/i18n-inventory.md`）：`t()` 缺失回退恒等，新增中文串不阻塞；如需刷新另立单。
- 真机/预生产验收：部署侧执行（见 `## Gate Scope`），不阻塞 `status:ready`。
- H5 ↔ weapp 差异登记：本单改的是两端共用的页面，不引入新差异；若实现中发现新差异，必须先补
  `docs/cases/h5-weapp-differences.md` 再继续。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2980.sh r1` | docs/evidence/2980/R1-predicates.txt | exit 0；含 `R1_ZERO_PAYSCORE_REQUIRE=1`、`R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=0`、`R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=1`、`R1_ZERO_PAYSCORE_PENDING_REJECT=1`、`R1_OK=1`；末行 `# RESULT=PASS` | PASS | `R1_ZERO_PAYSCORE_REQUIRE=0` 或 `R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=1` → FAIL | dev |
| R2 | `bash scripts/verify-2980.sh r2` | docs/evidence/2980/R2-zero-assessment.txt | exit 0；含 `R2_ZERO_HTTP=200`、`R2_ZERO_RISK=100000`、`R2_ZERO_SERVICE_NO=1`、`R2_LEGACY_CODE=40002`、`R2_PRICE0_CODE=40002`、`R2_PAYGATE_REJECT=1`、`R2_OK=1` | PASS | `R2_ZERO_HTTP=400` 或 `R2_PRICE0_HTTP=200` 或 `R2_PAYGATE_REJECT=0` → FAIL | dev |
| R3 | `bash scripts/verify-2980.sh r3` | docs/evidence/2980/R3-gate.txt | exit 0；含 `R3_ZERO_PENDING_CANPAY=0`、`R3_ZERO_PENDING_ENTRY=1`、`R3_ZERO_APPROVED_CANPAY=1`、`R3_LEGACY_NOTREQ_CANPAY=1`、`R3_NODE_TEST_FAIL=0`、`R3_OK=1` | PASS | `R3_ZERO_PENDING_CANPAY=1` 或 `R3_LEGACY_NOTREQ_CANPAY=0` → FAIL | dev |
| R4 | `bash scripts/verify-2980.sh r4` | docs/evidence/2980/R4-page.txt | exit 0；含 `R4_AMOUNT=¥1000.00`、`R4_DASH=0`、`R4_ZERO_PENDING_RETURNPAY=0`、`R4_LEGACY_RETURN_CLICK=1`、`R4_ERROR_RETURN_ORDER=1`、`R4_FULL_PENDING_RETURNPAY=0`、`R4_RENDER_ERRORS=0`、`R4_OK=1` | PASS | `R4_DASH=1` 或 `R4_ZERO_PENDING_RETURNPAY=1` 或 `R4_FULL_PENDING_RETURNPAY=1` → FAIL | dev |
| R5 | `bash scripts/verify-2980.sh r5` | docs/evidence/2980/R5-build.txt | exit 0；含 `R5_GO_BUILD_EXIT=0`、`R5_COMPILE_SMOKE_EXIT=0`、`R5_TARGETED_TEST_EXIT=0`、`R5_GOFMT_DIFF=0`、`R5_ESLINT_EXIT=0`、`R5_VITEST_EXIT=0`、`R5_WEAPP_BUILD_EXIT=0`、`R5_WXML_RAW_HTML_FILES=0`、`R5_ENDPOINT_TOTAL=2`、`R5_ENDPOINT_UNKNOWN=0`、`R5_OK=1` | PASS | 任一 EXIT 非 0 或 `R5_WXML_RAW_HTML_FILES>0` 或 `R5_ENDPOINT_TOTAL!=2` → FAIL | dev |
| R6 | `bash scripts/verify-2980.sh r6` | docs/evidence/2980/R6-docs.txt | exit 0；含 `R6_API_PATH_ASSESS=1`、`R6_API_NO_USER_PATH=1`、`R6_API_GATE_ZERO=1`、`R6_UI_LEGACY_EXIT=1`、`R6_LEASE_LEGACY_EMPTY=1`、`R6_OK=1` | PASS | 文档仍含 `/api/user/orders/` 或缺历史豁免条款 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/payscore_gate.go`（zero 判据改按信用路径，注释同步）
- `backend/services/payscore_gate_test.go`（翻转 2 处 + 新增正例/未知档位）
- `backend/handlers/payscore_handler.go`（`40002` 文案）
- `backend/handlers/payscore_gate_2332_test.go`（翻转 `TestPayGate` zero 行 + `freeOrder` 注释与 payscore 对照）
- `backend/handlers/payscore_zero_assessment_2980_test.go`（新增：零押金发起评测 + 历史豁免 + 零价 + 支付闸门）
- `frontend-mobile/src/pages/CreditAssessment.jsx`（金额 / 跳过补建 / 无需评测终态 / 错误出口）
- `frontend-mobile/scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx`（渲染证据）
- `frontend-mobile/src/utils/creditFlow.test.mjs`（断言消息改写）
- `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`（`## Core Update` 四处）
- `scripts/verify-2980.sh`（r1–r6 证据生成器）
- `docs/evidence/2980/plan.md`、`docs/evidence/2980/evidence.json`、`docs/evidence/2980/R1-predicates.txt`、`docs/evidence/2980/R2-zero-assessment.txt`、`docs/evidence/2980/R3-gate.txt`、`docs/evidence/2980/R4-page.txt`、`docs/evidence/2980/R5-build.txt`、`docs/evidence/2980/R6-docs.txt`、`docs/evidence/2980/pre-ready-2980.json`、`docs/evidence/2980/work-summary.md`、`docs/evidence/2980/changed-files.txt`

### Workload

- Size: L
- Basis: 3 个产品文件（后端 2 + 前端页面 1）+ 2 个既有后端测试适配 + 1 个新增后端测试 + 2 个前端测试（1 新增 + 1 改写）+
  3 份文档 + 1 个证据脚本 + 6 条证据行；触碰 1 处支付/评测判据契约
- Confidence: medium（口径已由 Owner 2026-12-04 裁定锁定；残余不确定项 = 历史非 payscore 押金单无样本，D4 已注明）

## Artifact Provenance

产物清单（首行含 provenance 头）：

- `docs/evidence/2980/R1-predicates.txt`
- `docs/evidence/2980/R2-zero-assessment.txt`
- `docs/evidence/2980/R3-gate.txt`
- `docs/evidence/2980/R4-page.txt`
- `docs/evidence/2980/R5-build.txt`
- `docs/evidence/2980/R6-docs.txt`

首行格式：`# build=1.0.<git 短码>`、`# commit=<40 位 sha>`、`# dirty=false`。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- 依赖: 无

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

