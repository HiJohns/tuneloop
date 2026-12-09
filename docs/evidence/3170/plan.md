## Accepted Plan (Rev 1)

Issue: #3170 — [Sub-task of #3163] 后端：评测停用开关的服务端契约（requires_assessment / credit_assessment.enabled）
Checks-Index: v1
Tags: code:go, api-contract, sub-task

> 覆盖范围：Issue 正文「## 要求」1–7 与「## 验收」（停用矩阵 / 启用回归 / 负例）全部条目。
> 父任务 #3163 的其余要求（零押金双证资格、前端跳转与入口、四份核心文档）分别由 #3171 / #3172 / #3173 承担。
> selector 输出（`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "backend/services/wechatpay/config.go backend/handlers/payscore_handler.go backend/handlers/user_rental.go backend/main.go" --list`）：
> `light-heavy`、`verification-matrix`、`plan-completeness`、`enum-validation`、`db-migration-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo`（仓库状态标签，不是 check 模块，未参与模块选择；记入本行不静默忽略）。
> `SKIP:CHECK_NOT_SELECTED core-doc-check`（本单不改核心文档，文档执行单为 #3173，口径登记见 §Core Update）；
> `SKIP:CHECK_NOT_SELECTED contract-check`（不新增/不改端点签名与方法，只新增响应字段与能力位）；
> `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（无前端改动）；
> `SKIP:CHECK_NOT_SELECTED api-path-check`（不新增端点调用）。

## 现状核对（Analyze 只读扫描 `origin/develop` @ `94d93eeba`）

| 事实 | 位置（只读核对结果） |
|---|---|
| `PayscoreEnforceEnabled()` 只读 `PAYSCORE_ENFORCE`，目前仅支付闸门消费 | `backend/services/wechatpay/config.go:36-43` |
| 单品下单**无条件**写 `credit_state=pending` | `backend/handlers/user_rental.go:792` |
| 批量下单**无条件**写 `credit_state=pending` | `backend/handlers/user_rental.go:1307` |
| 单品响应 `respData` 无 `requires_assessment` | `backend/handlers/user_rental.go:981-1007` |
| 批量响应条目 `orderResult` 只有 `order_id/amount/status` | `backend/handlers/user_rental.go:1167-1171`、`:1420-1424` |
| `creditPayload.requires_assessment` 由订单级谓词决定，与开关无关 | `backend/handlers/payscore_handler.go:56` |
| `GetCreditStatus` 每次轮询都调 `refreshCreditState` → provider `QueryOrder` | `backend/handlers/payscore_handler.go:203`、`:209-224` |
| `CreateAssessment` 不判开关：鉴权→订单→归属→档位谓词→建 provider 单 | `backend/handlers/payscore_handler.go:78-179` |
| `GET /api/config` 只下发 `face_verify`（同层无其它能力位） | `backend/main.go:209`（handler 为 `main` 内 inline 闭包，`:163` 起） |
| 支付闸门：`creditGateError` 与 `order.go` 均按 enforce 语义，停用即放行 | `backend/handlers/credit_gate.go:22`、`backend/handlers/order.go:825`、`backend/handlers/payment_calculate.go:74-78`、`backend/handlers/wechatpay_prepay.go:134-140` |
| `orders.credit_state` 列已存在，`varchar(20) not null default ''`（无需 DDL） | `backend/models/models.go:252`；迁移工件断言 `backend/database/db.go:458` |
| 结算侧 `settlePayscoreGuarantee` 仅在 `credit_service_order_no` 非空时动作 | `backend/handlers/payscore_settlement.go:44-47`、`:73-75` |

### 事实核对差异（正文假设需按此更正，避免 /work 去改不存在的断言）

1. Issue「语义翻转」表把 `payscore_flow_2332_test.go:83` 与 `payscore_zero_assessment_2980_test.go:149` 记为「**下单即 pending**」。
   实测两处都是**评测端点（`POST /api/orders/:id/credit-assessment`）调用之后**的断言（`:83` 在 `TestCreditAssessmentFlow` 的评估步骤后；`:149` 在 `TestZeroDepositAssessment2980` 的评估结果后）。
   `grep -rn "credit_state" backend/handlers/*_test.go` 只有 `payscore_flow_2332_test.go:77` 一处（响应字段），**没有任何 handler 测试断言「下单即 pending」**。
   动作不变（这些用例必须钉住开关=启用），但理由与归属按本节更正。
2. 正文漏列两个必然转红的既有文件：`backend/handlers/credit_payload_2352_test.go:35`（`requires_assessment=true`）与
   `backend/handlers/payscore_gate_2332_test.go:204` / `:221`（`TestCreditPayloadPackage` 同一断言）。默认（停用）下两者都会红，必须同批钉住开关。

## 变更设计（实现前锁定）

### D1 唯一开关：`wechatpay.CreditAssessmentEnabled()`

`backend/services/wechatpay/config.go` 新增（委托既有解析器，不新增第二个环境变量）：

```go
// CreditAssessmentEnabled 报告信用评测是否启用（#3170）。
// 与支付闸门共用同一个开关 PAYSCORE_ENFORCE：停用时整条评测链路不参与下单/支付。
func CreditAssessmentEnabled() bool { return PayscoreEnforceEnabled() }
```

全部评测相关路径只经此函数，**禁止**在 handler 内联 `os.Getenv("PAYSCORE_ENFORCE")`。

### D2 订单级唯一谓词：`services.RequiresCreditAssessment(...)`

`backend/services/payscore_gate.go` 新增（组合既有 `RequiresCreditApprovalForOrder`，不复制档位规则）：

```go
func RequiresCreditAssessment(tier, creditPath string, depositCents int64, assessmentEnabled bool) bool {
	if !assessmentEnabled {
		return false
	}
	return RequiresCreditApprovalForOrder(tier, creditPath, depositCents)
}
```

`RequiresCreditApprovalForOrder` / `AssertOrderPayableIfEnforced` 的语义**不改**（支付闸门仍是 enforce 语义，见 D7）。

### D3 `creditPayload`（`backend/handlers/payscore_handler.go:56`）

`requires_assessment` 改由 `services.RequiresCreditAssessment(order.DepositTier, order.DepositCreditPath, orderDepositCents(order), wechatpay.CreditAssessmentEnabled())` 取值；其余字段（`credit_state` / `credit_package` / `service_order_no` / `mock` / 截止时间）不动。

### D4 `CreateAssessment` 停用短路（`backend/handlers/payscore_handler.go:78-179`）

短路点在**鉴权（`:81-95`）之后、档位/押金谓词（`:96`）之前**：

```go
if !wechatpay.CreditAssessmentEnabled() {
	c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "信用评测已停用"})
	return
}
```

- 位置理由：三档（full / reduced / zero）返回同一口径，不因档位差异落到「该订单无需信用评估」；鉴权与归属仍先执行，避免向他人订单泄漏状态。
- 停用分支必须在**任何写库/建 provider 单之前**返回（`credit_service_order_no`、`credit_state` 保持原值，provider 零调用）。
- message 逐字 `信用评测已停用`（与 `docs/evidence/3172/plan.md` R8 的 stub 文案逐字一致，不加后缀）。

### D5 `refreshCreditState` 停用短路（`backend/handlers/payscore_handler.go:209`）

在 nil 守卫之后、`CreditState != pending` 判断之前插入 `if !wechatpay.CreditAssessmentEnabled() { return }`。
`GetCreditStatus` 是唯一调用方（`grep -n "refreshCreditState" backend` → 定义 + `:203` 一处调用），短路放在被调函数内是单点修复，禁止在调用点另写一份判断。

### D6 下单两条路径（`backend/handlers/user_rental.go:792`、`:1307`）

```go
creditState := ""
if wechatpay.CreditAssessmentEnabled() {
	creditState = services.CreditStatePending
}
// ...
CreditState: creditState,
```

响应：
- 单品 `respData`（`:981`）新增 `"requires_assessment": services.RequiresCreditAssessment(order.DepositTier, order.DepositCreditPath, orderDepositCents(&order), wechatpay.CreditAssessmentEnabled())`（顶层字段，与 `order_id` 同层）；
- 批量 `orderResult`（`:1167`）新增 `RequiresAssessment bool `json:"requires_assessment"`` 并逐单填同一谓词结果（`data.orders[i].requires_assessment`）。

`user_rental.go` 需新增 import `tuneloop-backend/services/wechatpay`（当前未 import）。

### D7 支付闸门与结算：不改判定，只补回归

- `creditGateError`（`credit_gate.go:22`）、`order.go:825`、`payment_calculate.go:74`、`wechatpay_prepay.go:134` 的调用与语义**逐字不动**（停用即放行是既有行为）。
- 结算侧 `settlePayscoreGuarantee` 保持不变：停用期新单无服务单号 → `services.PayscoreActionNone`（`:73-75` 既有短路），历史服务单仍需收口。

### D8 `/api/config` 能力位（`backend/main.go:163-227`）

把 inline 闭包内的 payload 抽成包级函数（注册点与响应外层结构不变），只新增一个键：

```go
func appConfigPayload() gin.H {
	// ... 既有 face_verify / pc / wx / version / build / debug_mode ...
	return gin.H{
		"face_verify":      gin.H{"provider": faceProvider, "auto_enabled": faceAuto},
		"credit_assessment": gin.H{"enabled": wechatpay.CreditAssessmentEnabled()},
		// ... 其余既有键原样 ...
	}
}
```

`api.GET("/config", ...)` 改为调用该函数后包裹 `{"code":20000,"data":...}`。`wechatpay` 已在 `backend/main.go:19` import。

### D9 既有断言钉住（只钉开关，不改业务期望）

对下列文件加 `t.Setenv("PAYSCORE_ENFORCE", "true")`（每个测试函数内一行，保持原断言逐字不变）：
`payscore_flow_2332_test.go`（`TestCreditAssessmentFlow`）、`payscore_zero_assessment_2980_test.go`（`:125` / `:157` / `:174` 三个用例）、
`credit_payload_2352_test.go`（`TestCreditPayloadExposesPaymentDeadline_2352`）、`payscore_gate_2332_test.go`（`TestCreditPayloadPackage`）。
**禁止**改动这些用例的业务期望值（它们表达的是「启用期与 develop 一致」，属 Issue 验收第二栏）。

### D10 证据 runner：`scripts/verify-3170.sh`

`bash scripts/verify-3170.sh <r1..r7>`：每模式一条 `-run` 定向用例（经 `scripts/heavy-run.sh --scope host`，host 锁只覆盖单条命令），
从 `-v` 输出里取测试 `t.Logf("TOKEN=值")`，**不手抄 token**；`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3170`，末行 `verify_lib_finish 3170`。
零用例守卫 `scripts/go-test-guard.sh`（`-run` 零匹配时 go test 仍可能 exit 0）。
测试库由环境提供（`POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB`），不可达时 runner 非 0 退出（**禁止 skip**）。

## 语义翻转（AGENTS「语义变更：必须翻转旧断言」强制登记）

| 文件:行（`origin/develop`） | 旧期望 | 新期望 | 理由 / 动作 |
|---|---|---|---|
| `backend/handlers/payscore_flow_2332_test.go:68-83`（`TestCreditAssessmentFlow`） | 默认环境调 `POST /api/orders/:id/credit-assessment` 得 200 + `credit_state=pending` | 同一用例显式 `t.Setenv("PAYSCORE_ENFORCE","true")` 后维持原期望；默认（停用）下的 400/`40002` 由 R4 承接 | 开关语义从「是否强制闸门」扩展为「评测是否启用」。**正文记作「下单即 pending」，实测是评估后断言**（见 §事实核对差异 1） |
| `backend/handlers/payscore_zero_assessment_2980_test.go:125-155`（`TestZeroDepositAssessment2980`） | 同上（200 + `pending` + `requires_assessment=true`） | 钉住开关=启用，原断言不变 | 同上 |
| `backend/handlers/payscore_zero_assessment_2980_test.go:157-172`（`TestZeroDepositAssessmentLegacyEmptyPath2980`） | 历史空路径零押金 → 400/`40002` | 钉住开关=启用后仍是 400/`40002`（保证该用例继续测「历史空路径豁免」而不是被停用短路顺带满足） | 否则绿灯来自错误的短路点（同码不同因） |
| `backend/handlers/payscore_zero_assessment_2980_test.go:174-189`（`TestZeroDepositAssessmentPriceZero2980`） | 原价 0 → 400/`40002` | 钉住开关=启用 | 同上 |
| `backend/handlers/credit_payload_2352_test.go:35`（`TestCreditPayloadExposesPaymentDeadline_2352`） | `requires_assessment=true` | 钉住开关=启用后维持 `true`；停用 → `false` 由 R3 承接 | 正文记「不涉及开关 / 新增用例」；实测该行**会红**（见 §事实核对差异 2） |
| `backend/handlers/payscore_gate_2332_test.go:204`、`:217`、`:221`（`TestCreditPayloadPackage`） | reduced/zero+payscore → `true`；历史零押金空路径 → `false` | 钉住开关=启用后维持原三档期望 | 正文未列，默认停用下必然红 |
| 无其它既有断言翻转 | — | — | `TestPayGate` / `TestPrepayGate` 用显式 `t.Setenv` 的表驱动用例逐字保留；`services/payscore_gate_test.go` 为纯谓词用例，不读环境 |

## Cross-Issue Coordination（同批 Issue 的 hunk 归属，Architect 裁定）

| Issue | 同文件 hunk | 串行约定 |
|---|---|---|
| #3171（status:todo → 依赖本单） | `backend/handlers/user_rental.go` 的 zero 档资格闸门 | 本单只改 `:792` / `:1307` 的 `CreditState` 字面量、`:981` 响应 map、`:1167` 结果结构体；#3171 只加资格校验与 `40301`，两者不重叠 |
| #3172（status:todo） | 前端消费 `requires_assessment`（`data` / `data.orders[i]`）与 `credit_assessment.enabled` | 字段名与层级由本单**逐字**定义，不在前端重复推导（`docs/evidence/3172/plan.md` D1/D2 已按此登记） |
| #3173（status:holdon） | `docs/spec/api/api.md` 的评测端点停用语义 | 本单不改文档，只在 §Core Update 登记口径 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 停用下单（单品）不落 pending | `backend/handlers/user_rental.go`、`backend/services/payscore_gate.go`、`backend/services/wechatpay/config.go` | `POST /api/user/orders` | `PAYSCORE_ENFORCE` 显式置空；full 档新单 | 服务端（httptest 生产 handler + 测试库） | HTTP 201 / `20000`；响应 `data.requires_assessment=false`；DB `orders.credit_state=''` | `bash scripts/verify-3170.sh r1` |
| R2 停用下单（批量）逐单不落 pending | `backend/handlers/user_rental.go` | `POST /api/user/orders/batch` | 停用；两件 full 档新车 | 服务端 | HTTP 201；`data.orders[i].requires_assessment=false`；两个订单 `credit_state=''` | `bash scripts/verify-3170.sh r2` |
| R3 停用 credit-status 不查 provider | `backend/handlers/payscore_handler.go` | `GET /api/orders/:id/credit-status` | 停用；订单 `credit_state=pending` 且已有服务单号 | 服务端 | HTTP 200；`requires_assessment=false`；spy provider `QueryOrder` 调用 0 次；DB 状态不被推进 | `bash scripts/verify-3170.sh r3` |
| R4 停用评测端点三档一律 400/`40002` 且零写入 | `backend/handlers/payscore_handler.go` | `POST /api/orders/:id/credit-assessment` | 停用；full / reduced / zero 三档订单各一 | 服务端 | 三档均 HTTP 400 + `40002` + 文案「信用评测已停用」；spy `CreateOrder` 0 次；三单 `credit_service_order_no` 仍为空 | `bash scripts/verify-3170.sh r4` |
| R5 `/api/config` 下发能力位 | `backend/main.go` | `GET /api/config` | 停用 / 启用两种环境；`appConfigPayload()` 真实返回 | 服务端 | 停用 `credit_assessment.enabled=false`；启用 `true`；`face_verify` 仍在（不回归） | `bash scripts/verify-3170.sh r5` |
| R6 启用回归（与 develop 逐字一致） | `backend/handlers/user_rental.go`、`backend/handlers/payscore_handler.go` | `POST /api/user/orders` + `POST /api/orders/:id/credit-assessment` | `PAYSCORE_ENFORCE=true`；full 档新单 | 服务端 | 下单 DB `credit_state=pending`、响应 `requires_assessment=true`；评测端点 200 且写入服务单号 | `bash scripts/verify-3170.sh r6` |
| R7 停用支付闸门放行（不做第二套判定） | `backend/handlers/payscore_disabled_3163_test.go` | `POST /api/orders/:id/pay` | 停用；full / reduced / zero 各一（未评测）；对照：启用 + full 未评测 | 服务端 | 停用三档均 200/`20000`（无 40320）；启用对照 403/`40320`（证明断言非恒真） | `bash scripts/verify-3170.sh r7` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setup1867Fixture` + `seed1867User(full 可用)` + `seedTierInstrument(500/200)`；`t.Setenv("PAYSCORE_ENFORCE","")`；POST body `{instrument_id,start_date,end_date}` | `UserRentalHandler.CreateOrder`（生产 handler，httptest） | `docs/evidence/3170/R1-order-disabled.txt` |
| R2 | 同上 + 两件乐器；`{"items":[{...},{...}]}` | `UserRentalHandler.BatchCreateOrder` | `docs/evidence/3170/R2-batch-disabled.txt` |
| R3 | 直插订单 `deposit_tier=full`、`deposit_credit_path=payscore`、`credit_state=pending`、`credit_service_order_no=svc-3170`；spy provider | `PayscoreHandler.GetCreditStatus` | `docs/evidence/3170/R3-status-disabled.txt` |
| R4 | 直插三单：`full/payscore`、`reduced/payscore`、`zero/payscore`，`credit_state=pending`，服务单号空；spy provider | `PayscoreHandler.CreateAssessment` | `docs/evidence/3170/R4-assessment-disabled.txt` |
| R5 | 环境 `PAYSCORE_ENFORCE=""` 与 `"true"` 各一次 | `appConfigPayload()`（`/config` 唯一 payload 源） | `docs/evidence/3170/R5-config-capability.txt` |
| R6 | `t.Setenv("PAYSCORE_ENFORCE","true")`；同 R1 的下单夹具 + spy provider | `CreateOrder` + `CreateAssessment` | `docs/evidence/3170/R6-enabled-regression.txt` |
| R7 | 三单（full/reduced/zero，`credit_state=''`）停用；对照组 `full` + `credit_state=pending` + `PAYSCORE_ENFORCE=true` | `PayOrder`（与 `CalculatePayment` / `PrepayOrder` 共用 `creditGateError`） | `docs/evidence/3170/R7-pay-gate-disabled.txt` |

### Assertions

- R1：`R1_ORDER_HTTP=201`、`R1_ORDER_CREDIT_STATE_EMPTY=1`、`R1_ORDER_REQUIRES_FALSE=1`。
  负例：响应缺 `requires_assessment`，或 DB `credit_state` 仍为 `pending` → 本行 FAIL。
- R2：`R2_BATCH_HTTP=201`、`R2_BATCH_REQUIRES_FALSE=2`、`R2_BATCH_STATES_EMPTY=2`。
  负例：任一 `data.orders[i].requires_assessment` 缺失或为 true → FAIL。
- R3：`R3_STATUS_HTTP=200`、`R3_STATUS_REQUIRES_FALSE=1`、`R3_PROVIDER_QUERY_CALLS=0`。
  负例：spy `QueryOrder` 被调用（>0），或载荷 `requires_assessment=true` → FAIL。
- R4：`R4_FULL_HTTP=400`、`R4_FULL_CODE=40002`、`R4_REDUCED_HTTP=400`、`R4_REDUCED_CODE=40002`、`R4_ZERO_HTTP=400`、`R4_ZERO_CODE=40002`、`R4_PROVIDER_CREATE_CALLS=0`、`R4_SERVICE_NO_EMPTY=3`。
  负例：任一档返回 200（或 404），或服务单号被写入 → FAIL。
- R5：`R5_DISABLED_FALSE=1`、`R5_ENABLED_TRUE=1`、`R5_FACE_VERIFY_PRESENT=1`。
  负例：两个环境取值相同（断言恒真），或缺 `face_verify` → FAIL。
- R6：`R6_ORDER_STATE_PENDING=1`、`R6_ORDER_REQUIRES_TRUE=1`、`R6_ASSESS_HTTP=200`、`R6_ASSESS_SERVICE_NO=1`。
  负例：启用期下单写成空 `credit_state`，或评测端点被停用短路返回 400 → FAIL。
- R7：`R7_PAY_FULL_CODE=20000`、`R7_PAY_REDUCED_CODE=20000`、`R7_PAY_ZERO_CODE=20000`、`R7_CONTROL_CODE=40320`。
  负例：停用任一档返回 `40320`，或启用对照未返回 `40320`（说明断言恒真）→ FAIL。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`、`FULL_SUITE_EXIT=`、`MISMATCH`。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3170.sh r1` | `docs/evidence/3170/R1-order-disabled.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `R1_ORDER_HTTP=201`、`R1_ORDER_CREDIT_STATE_EMPTY=1`、`R1_ORDER_REQUIRES_FALSE=1` | 任一 token 缺失/不等，或 `credit_state` 断言改成「非空」→ FAIL | dev |
| R2 | `bash scripts/verify-3170.sh r2` | `docs/evidence/3170/R2-batch-disabled.txt` | exit 0 + `verify_lib_finish` 对账 | `R2_BATCH_HTTP=201`、`R2_BATCH_REQUIRES_FALSE=2`、`R2_BATCH_STATES_EMPTY=2` | 批量任一单为 `pending` 或 `requires_assessment` 缺失 → FAIL | dev |
| R3 | `bash scripts/verify-3170.sh r3` | `docs/evidence/3170/R3-status-disabled.txt` | exit 0 + `verify_lib_finish` 对账 | `R3_STATUS_HTTP=200`、`R3_STATUS_REQUIRES_FALSE=1`、`R3_PROVIDER_QUERY_CALLS=0` | spy provider 被调用或载荷要求评测 → FAIL | dev |
| R4 | `bash scripts/verify-3170.sh r4` | `docs/evidence/3170/R4-assessment-disabled.txt` | exit 0 + `verify_lib_finish` 对账 | `R4_FULL_HTTP=400`、`R4_FULL_CODE=40002`、`R4_REDUCED_HTTP=400`、`R4_REDUCED_CODE=40002`、`R4_ZERO_HTTP=400`、`R4_ZERO_CODE=40002`、`R4_PROVIDER_CREATE_CALLS=0`、`R4_SERVICE_NO_EMPTY=3` | 任一档 200 或 404，或 provider 被调用、服务单号非空 → FAIL | dev |
| R5 | `bash scripts/verify-3170.sh r5` | `docs/evidence/3170/R5-config-capability.txt` | exit 0 + `verify_lib_finish` 对账 | `R5_DISABLED_FALSE=1`、`R5_ENABLED_TRUE=1`、`R5_FACE_VERIFY_PRESENT=1` | 两环境取值相同（恒真）或缺 `face_verify` → FAIL | dev |
| R6 | `bash scripts/verify-3170.sh r6` | `docs/evidence/3170/R6-enabled-regression.txt` | exit 0 + `verify_lib_finish` 对账 | `R6_ORDER_STATE_PENDING=1`、`R6_ORDER_REQUIRES_TRUE=1`、`R6_ASSESS_HTTP=200`、`R6_ASSESS_SERVICE_NO=1` | 启用期行为与 develop 不一致（空状态 / 400）→ FAIL | dev |
| R7 | `bash scripts/verify-3170.sh r7` | `docs/evidence/3170/R7-pay-gate-disabled.txt` | exit 0 + `verify_lib_finish` 对账 | `R7_PAY_FULL_CODE=20000`、`R7_PAY_REDUCED_CODE=20000`、`R7_PAY_ZERO_CODE=20000`、`R7_CONTROL_CODE=40320` | 停用档位仍被 40320 拦截，或启用对照未拦截 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 测试库 + 生产 handler（`CreateOrder`）+ 真实落库断言 |
| R2 | runtime | 同 R1（批量入口 `BatchCreateOrder`） |
| R3 | runtime | 生产 handler `GetCreditStatus` + spy provider 调用计数 |
| R4 | runtime | 生产 handler `CreateAssessment`，三档矩阵 + 零写入断言 |
| R5 | runtime | `appConfigPayload()` 真实返回（`/config` 的同一函数）双环境对照 |
| R6 | runtime | 启用分支回归（下单 + 评测端点） |
| R7 | runtime | 生产 handler `PayOrder`（与 calculate/prepay 共用 `creditGateError`）三档 + 启用对照 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3170/R1-order-disabled.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3170/R2-batch-disabled.txt` | 同上 |
| `docs/evidence/3170/R3-status-disabled.txt` | 同上 |
| `docs/evidence/3170/R4-assessment-disabled.txt` | 同上 |
| `docs/evidence/3170/R5-config-capability.txt` | 同上 |
| `docs/evidence/3170/R6-enabled-regression.txt` | 同上 |
| `docs/evidence/3170/R7-pay-gate-disabled.txt` | 同上 |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- Source of truth：`origin/develop`（`94d93eeba`）源码 + Issue 正文要求 1–7 / 验收 / 负例 + 父任务 #3163 口径 1–4；
  下游契约的唯一来源是**本单**（`credit_assessment.enabled`、`requires_assessment`、`40002`「信用评测已停用」），`docs/evidence/3171/plan.md`、`docs/evidence/3172/plan.md` 只消费不重定义。
- 差异核对（均为只读命令，已执行）：
  - `grep -rn "PayscoreEnforceEnabled\|PAYSCORE_ENFORCE" backend --include=*.go` → 生产代码只有 `services/wechatpay/config.go:41-43`、`credit_gate.go:22`、`order.go:825`、`payment_calculate.go:74`（注释）、`wechatpay_prepay.go:134`（注释）。
  - `grep -n "CreditState:          services.CreditStatePending" backend/handlers/user_rental.go` → `792` / `1307`（与正文一致）。
  - `grep -rn "credit_state" backend/handlers/*_test.go` → 仅 `payscore_flow_2332_test.go:77`（评测响应），**无「下单即 pending」断言**。
  - `grep -rn "requires_assessment" backend` → `payscore_handler.go:56`（唯一生产计算点）+ 4 个测试文件（含正文漏列的 `credit_payload_2352_test.go`、`payscore_gate_2332_test.go`）。
  - `grep -n "face_verify" backend/main.go` → `209`（能力位同层参照）。
  - 端点注册核对（`bash scripts/api-endpoint-check.sh --extract` + `backend/main.go`）：
    `backend/main.go:799` `POST /api/user/orders`、`:811` `POST /api/user/orders/batch`、`:821` `POST /api/orders/:id/credit-assessment`、
    `:822` `GET /api/orders/:id/credit-status`、`:836` `POST /api/orders/:id/pay`、`:163` `GET /api/config`；
    `bash scripts/api-endpoint-check.sh --check` 对本文与 Issue 正文的引用 → `OK=12 UNKNOWN=0 TOTAL=12`。本单**不新增端点**。
- 字段/枚举核对：`backend/models/models.go:252` `credit_state varchar(20) not null default ''`；取值集合仍为 `''`/`pending`/`approved`/`rejected`/`expired`（`backend/services/payscore_state.go:8-12`）——本单**不新增枚举值**（`''` 是既有「未进入评测」态），无需 schema 变更。
- 迁移核对（`db-migration-check`）：无 DDL、无数据回填；`backend/database/db.go:458` 的 `credit_state` 工件断言已存在，启动校验不受影响。
- 工具前置：PostgreSQL 测试库由环境提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），
  不可达时 runner 非 0 退出（禁止 skip）；重命令（`go build ./...`、`-run` 定向用例）经 `scripts/heavy-run.sh --scope host`；
  零用例守卫 `scripts/go-test-guard.sh`（`-run` 零匹配时 go test 可能 exit 0）。
- 工具盲区：spy provider 只统计 `CreateOrder` / `QueryOrder`，不证明真实微信网络层零调用（mock 提供者本身零网络，`payscore_provider.go:20-24` 已注明）；
  `go build ./...` 不编译测试文件，故 R1–R7 的定向用例本身即是测试编译证据；
  `grep` 零命中不区分注释与代码，本单不依赖 grep 作为语义证据。
- 拒绝损坏输入：`PAYSCORE_ENFORCE` 取值只经 `truthyEnv` 解析（`config.go:25-33`），`"0"`/`"false"`/空串一律视为停用，不得用「非空即真」判断；
  `orders.credit_state` 为脏值（未知字符串）时 `RequiresCreditAssessment` 仍只由档位/押金/开关决定，不因脏值放行。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 评测启用与支付闸门共用 `PAYSCORE_ENFORCE`（`CreditAssessmentEnabled()` 委托 `PayscoreEnforceEnabled()`），不新增第二开关 | Architect + Owner（父任务口径 1） | 父任务「口径」第 1 条明文；两开关会造成口径分裂 | 已锁定（R5/R6）；如 Owner 要独立开关 → 新 revision + 改 `docs/spec/api/api.md`（#3173） |
| D2 停用下评测端点 HTTP 400 + `40002`，message 逐字「信用评测已停用」 | Architect + Owner（父任务口径 2） | 父任务口径第 2 条；`docs/evidence/3172/plan.md` R8 已按同一文案登记 | 已锁定（R4）；改码/改文案需同步 #3172 R8 |
| D3 停用短路位置 = 鉴权→订单→归属→**停用**→档位谓词 | Architect | 三档同口径，且不向他人订单泄漏状态 | 已锁定（R4 三档 + 归属用例保留）；若要求「先判档位」，zero 历史单会落「无需评估」同码不同因 → 需新 revision |
| D4 `requires_assessment` 唯一谓词 = `services.RequiresCreditAssessment(tier, path, depositCents, enabled)` | Architect（父任务口径 3） | 父任务「订单级唯一判定」；禁止 handler 内联组合 | 已锁定（R1/R2/R3/R6 四处复用同一函数） |
| D5 `refreshCreditState` 内短路（停用即不查 provider） | Architect | `GetCreditStatus` 是唯一调用方，单点修复 | 已锁定（R3 `QueryOrder` 计数 0） |
| D6 停用写 `credit_state=''`，启用写 `pending` | Owner（Issue 要求 2） | Issue 验收明文 | 已锁定（R1/R2 vs R6） |
| D7 支付闸门判定不改，仅补停用放行回归 | Owner（Issue 要求 6/7） | 停用即放行是既有 enforce 语义 | 已锁定（R7 停用三档 + 启用对照） |
| D8 核心文档由 #3173 同步，本单只在 §Core Update 登记口径 | Architect + Owner（父任务要求 5） | 父任务把文档拆为独立子任务 | 若 Owner 要求实现单内同步 → Files 追加四份文档并重跑 plan-lint |
| D9 既有断言只钉开关（`t.Setenv`），业务期望值不动 | Architect | 这些用例表达「启用期与 develop 一致」（Issue 验收第二栏） | 已锁定；若发现某用例语义已过期 → 按 `plan_gap` 回 Architect，不得就地改期望 |
| D10 R7 以 `PayOrder` 代表三入口（calculate/prepay 共用 `creditGateError`），不重复三套 HTTP 夹具 | Architect | `credit_gate.go:18-33` 是唯一封装；`TestPayGate`/`TestPrepayGate` 既有 enforce 表驱动用例保留 | 若审计要求 calculate/prepay 各自行级证据 → 追加 R8/R9（新 revision），不得静默省略 |

## Core Update（`[Core Update Required]`，执行单 #3173）

本单**不修改**核心文档，仅登记口径（与 `docs/evidence/3171/plan.md` D8 同口径）：

| 文档 | 当前状态 | 应由 #3173 改成 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 评测端点按「可发起评测」描述 | 增补停用语义：`POST /api/orders/:id/credit-assessment` → HTTP 400 + `40002`「信用评测已停用」；`GET /api/orders/:id/credit-status` 与下单响应新增 `requires_assessment`（停用恒 `false`）；`GET /api/config` 新增 `credit_assessment.enabled` | 本单落地服务端契约，文档由 #3173 定稿 |
| `docs/cases/lease.md` | 「所有订单进入评测页」 | 停用期不进入评测（本单提供 `requires_assessment`） | 同上游裁定 |
| `docs/spec/features.md` / `docs/spec/ui/ui.md` | 三档一致必须 approved / 评测页入口 | 停用期口径与入口隐藏 | 同上游裁定 |

## Out of Scope

- 零押金资格改写与 `40301`（#3171）：`backend/handlers/deposit_waiver.go`、`user_rental.go` 的 zero 档资格校验归该单。
- 前端（#3172）：`frontend-mobile/**` 的跳转、入口隐藏、文案、`creditFlow.mjs`、`depositWaiver.js` 一律不改。
- 核心文档（#3173）：`docs/spec/api/api.md`、`docs/cases/lease.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`。
- 评测 provider 本身、微信资质、`PAYSCORE_ENABLED` 的 mock/real 行为（外部依赖）。
- 结算侧 `settlePayscoreGuarantee` 与历史服务单收口（保持现状；停用期新单无服务单号本就 no-op）。
- 存量订单回填/宽限期（父任务：验收期无真实顾客，不做存量兼容）。
- 差额档担保人/担保书/协议（父任务 Out of Scope，另立 Issue）。
- 预生产/真机回归（发布侧）：由 `scripts/prerelease-smoke/` 与人工走查承担，进 Work Summary 的部署侧说明。

## Dependencies

- 无前置 Issue（foundation 层；下游子任务消费本单产出的能力位与响应字段，见 Issue 正文子任务表）。

## Files（变更文件清单）

- `backend/services/wechatpay/config.go`
- `backend/services/payscore_gate.go`
- `backend/handlers/payscore_handler.go`
- `backend/handlers/user_rental.go`
- `backend/main.go`
- `backend/handlers/payscore_disabled_3163_test.go`
- `backend/app_config_3163_test.go`
- `backend/handlers/payscore_flow_2332_test.go`
- `backend/handlers/payscore_zero_assessment_2980_test.go`
- `backend/handlers/credit_payload_2352_test.go`
- `backend/handlers/payscore_gate_2332_test.go`
- `scripts/verify-3170.sh`
- `docs/evidence/3170/plan.md`
- `docs/evidence/3170/evidence.json`
- `docs/evidence/3170/pre-ready-3170.json`
- `docs/evidence/3170/R1-order-disabled.txt`
- `docs/evidence/3170/R2-batch-disabled.txt`
- `docs/evidence/3170/R3-status-disabled.txt`
- `docs/evidence/3170/R4-assessment-disabled.txt`
- `docs/evidence/3170/R5-config-capability.txt`
- `docs/evidence/3170/R6-enabled-regression.txt`
- `docs/evidence/3170/R7-pay-gate-disabled.txt`

### Workload

- Size: L
- Basis: 11 个实现/测试文件（4 个生产文件 + 2 个新测试文件 + 4 个既有断言钉住文件 + 1 个 runner）、1 份证据索引与 7 条证据行；涉及 `GET /api/config`、下单两个响应契约（API 契约变更）；无 migration、无 DB 结构变更、无跨仓库依赖。
- Confidence: high（每个改动点均有 `file:line` 只读定位；4 个会转红的既有文件已逐个核实并给出处置；端点全部 `--check` 通过；2 个新测试文件复用 `setup1867Fixture` / `seedPayGateOrder` 既有夹具）

*Model: DeepSeek V4.1 Flash 1017*

