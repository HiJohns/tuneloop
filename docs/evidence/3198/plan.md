## Accepted Plan (Rev 1)

Issue: #3198 — [Follow-up] 单条 `PUT /api/instruments/:id`（`UpdateInstrument`）写 `pricing` 后同名 `pricing_overrides` 仍生效
Checks-Index: v1
Tags: bug, code:go, api-contract, followup:acceptance

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "followup:acceptance,status:todo,bug,code:go" --files "backend/handlers/instrument.go,backend/handlers/pricing.go,backend/handlers/instrument_override_shadow_3198_test.go,docs/spec/api/api.md,scripts/verify-3198.sh" --list`
>   → 选中 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> - `WARN:CHECK_UNKNOWN_TAG followup:acceptance` 与 `WARN:CHECK_UNKNOWN_TAG status:todo`：两者均不在 `prompts/checks/index.tsv`，按 **Decision Lock D5** 登记，不静默忽略。
> - 选中但与本次改动不相干的模块按内联最小步骤执行并显式登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-diag`（本单零前端改动，`frontend-*` 文件不在 Files）、
>   `SKIP:CHECK_NOT_SELECTED enum-validation`（无新枚举/词表；`pricing_overrides` 键名来自请求体，无白名单）。
> - `WARN:CHECK_CAP dropped=…` 中未选中的模块同样登记：
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联口径：本单新增的失败分支必须 `c.JSON` 返回并 `return`，不得只 `log.Printf` 后继续）、
>   `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`docs/spec/api/api.md` 属核心文档 → 见 `## Core Update`）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：见 `## Decision Lock` D1/D2 与 R4 的写前/写后读值）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（无表/列/schema 变更）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（单条 PUT 请求/响应结构不变，只补写侧副作用）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree。

## 现状核对（只读扫描 `origin/develop`）

| 环节 | 现状 | 位置 |
|---|---|---|
| 单条 PUT 的 `pricing` 写入 | `req.Pricing` 非 nil 即 `json.Marshal` 后 `updates["pricing"]`，整体覆盖 JSONB | `backend/handlers/instrument.go`（`UpdateInstrument`，`req.Pricing` 分支，映射到 `updates["pricing"]`） |
| 单条 PUT 的 `deposit` 写入 | `req.Deposit` 非 nil → 写 `deposit` 列（分）**且** `mergePricingDeposit` 把 `pricing.deposit`（元）一并写回 | `backend/handlers/instrument.go`（`updates["deposit"]` + `updates["pricing"]`） |
| 单条 PUT 的 `base_daily_rate` 写入 | `> 0` 时只写 `base_daily_rate` 列（分），不镜像 `pricing.daily_rent` | `backend/handlers/instrument.go`（`updates["base_daily_rate"]`） |
| 单条 PUT 对 `pricing_overrides` | **完全不触碰**：`grep -n PricingOverrides backend/handlers/instrument.go` 零命中；未复用 `mergePricingOverrides`（`backend/handlers/pricing.go`） | 同上 |
| 读侧（生产计算链） | override 优先（仅 `> 0` 生效）：`daily_rent` / `deposit` / `shipping_fee` / `overdue_daily_fee` 命中 override 即取 override，未命中再回落 `pricing` JSONB | `backend/services/pricing.go`（`CalculatePricing`） |
| 读侧（pricing-v2） | `resolveDailyRateCents`（列优先 → `pricing.daily_rent`）→ `CalculatePricing` → `pricingResponseWithInstrument`（`instruments.deposit` 非 nil 即权威） | `backend/handlers/public.go`、`backend/handlers/pricing.go` |
| 兄弟端点已定口径 | §5.6.2「显式设置优先：写入权威位置的同时删除 `pricing_overrides` 中的同名键」；§5.6.4「本次写入的同名键会被删除（含回退这种隐式写入）」 | `docs/spec/api/api.md` §5.6.2 / §5.6.4（#3183 D2 / #3193 D1） |
| 单条 PUT 文档口径 | §5.5.2 只写「`pricing` 传入即无条件覆盖整个 JSONB」，未写 override 同名键后果 | `docs/spec/api/api.md` §5.5.2 |
| 同类写价路径排查 | `batch-pricing`（§5.6.2）与 `rent-setting/batch`（§5.6.4）已修；`CreateInstrument` 新建行为 overrides 为空，无同名键可屏蔽；`instrument_batch_import` 走 `tx.Create` 新建行（overrides 空）后写 `pricing`，不构成存量 override 场景 | `backend/handlers/pricing.go`、`backend/handlers/inventory.go`、`backend/handlers/instrument.go:259`、`backend/handlers/instrument_batch_import.go:672` |

**缺陷定义（一句话）**：`PUT /api/instruments/:id` 把请求里的 `pricing`（以及 `deposit` / `base_daily_rate`）写到权威位置后**不清理** `pricing_overrides` 的同名键；由于读路径 override 优先，接口返回 200 且 `pricing` 已改，**生效值仍是旧 override**（复现：`pricing={"daily_rent":120,"overdue_daily_fee":120}` + `pricing_overrides={"overdue_daily_fee":33}`，PUT `pricing.overdue_daily_fee=150` 后 `pricing-v2.overdue_daily_fee` 仍为 3300 分）。

## 变更设计（实现前锁定）

### D1 写入权威位置即删除同名键（唯一被采纳方案）

在 `UpdateInstrument`（`backend/handlers/instrument.go`）构造完 `updates`（`pricing` / `deposit` / `base_daily_rate` 分支之后、`db.Model(&instrument).Updates(updates)` 之前）新增一段，复用既有 `mergePricingOverrides(current, set, remove)`（`backend/handlers/pricing.go`，`remove` 语义已由 `batch-pricing` / `rent-setting/batch` 使用）：

```go
// #3198：写入权威位置即删除 pricing_overrides 的同名键（api.md §5.6.2 同口径）。
// 读路径 override 优先（services.CalculatePricing）：同名键保留时本端点返回 200
// 且 pricing 已改，但生效值仍是旧 override（#3193 同族缺陷）。
written := map[string]struct{}{}
if req.Pricing != nil {
    for key := range req.Pricing { written[key] = struct{}{} }
}
if req.Deposit != nil { written["deposit"] = struct{}{} }
if req.BaseDailyRate != nil && *req.BaseDailyRate > 0 { written["daily_rent"] = struct{}{} }
if len(written) > 0 {
    keys := make([]string, 0, len(written))
    for key := range written { keys = append(keys, key) }
    sort.Strings(keys)
    current := strings.TrimSpace(instrument.PricingOverrides)
    if current != "" && current != "null" && current != "{}" {
        merged, err := mergePricingOverrides(instrument.PricingOverrides, nil, keys)
        if err != nil {
            c.JSON(http.StatusInternalServerError, gin.H{
                "code":    50000,
                "message": "pricing_overrides 内容损坏，无法清理同名键（拒绝静默覆盖）：" + err.Error(),
            })
            return
        }
        updates["pricing_overrides"] = merged
    }
}
```

- **键集合来源 = 本次请求实际写入权威位置的键**：`req.Pricing` 的全部键（写 `pricing` JSONB）、`deposit`（写 `deposit` 列 + `pricing.deposit`）、`daily_rent`（写 `base_daily_rate` 列，读路径 `daily_rent` override 优先于该列）。
- **未提及的键一律保留**（`deposit_reduced`、`shipping_fee`、历史未知键）：`remove` 只来自上面的键集合，不做「整体重建」，与 §5.6.4「未提及的键全部保留」同口径。
- **不新增合并函数、不改读路径、不改校验、不改响应结构**；`pricing` 仍是整体覆盖语义（§5.5.2 既有契约不变）。
- `pricing` 与 `pricing_overrides` 同时进入同一条 `Updates(updates)`，无中间态。
- 当历史 `pricing_overrides` 为空 / `null` / `{}`（无同名键可屏蔽）时**不写该列**，避免无意义写入与既有断言扰动。

### D2 为什么不选「保留 override、改读路径」

- 改读路径会把「未写入的字段」也翻转成新优先级，属于跨端点读语义变更，会让 `pricing-v2`、列表、结算三处同源关系重新分叉（本单 Out of Scope）；
- 保留同名 override 等于承认「接口成功但生效值不变」，正是 #3193 要消灭的形态；
- 与 §5.6.2 / §5.6.4 已定稿的写侧口径相反，会让同一族三个写价端点语义分裂。

### D3 `pricing_overrides` 损坏时 fail-closed

只在「本请求确实写入价格键且历史 overrides 非空」时才解析历史 JSON。解析失败 → `500 / 50000` 并 `return`（不写任何列），**不得**静默跳过清理（那会复现「200 但生效值不变」）也不得静默重建为空对象（会丢数据）。该行为写入 §5.5.2 错误响应。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 单条 PUT 以 `pricing` 写入 `overdue_daily_fee` → 删除同名 override（未提及键保留） | `backend/handlers/instrument.go`、`backend/handlers/instrument_override_shadow_3198_test.go` | `PUT /api/instruments/:id`（定向用例 `TestUpdateInstrumentPricingClearsOverride3198`，经 `bash scripts/verify-3198.sh r1` 执行） | seed `pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`；请求 `{"pricing":{"daily_rent":120,"overdue_daily_fee":150}}` | backend | HTTP 200；`pricing.overdue_daily_fee=150`；`pricing_overrides` 无 `overdue_daily_fee`（写前 33）；`deposit_reduced` / `legacy_key` 保留 | `bash scripts/verify-3198.sh r1` → `docs/evidence/3198/R1-pricing-key-clears-override.txt` |
| R2 未提及的键不删除（无隐式删除；`pricing` 整体覆盖语义不变） | `backend/handlers/instrument.go`、`backend/handlers/instrument_override_shadow_3198_test.go` | `PUT /api/instruments/:id`（定向用例 `TestUpdateInstrumentUnmentionedOverrideKept3198`，经 `bash scripts/verify-3198.sh r2` 执行） | seed `pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"shipping_fee":20}`；请求 `{"pricing":{"daily_rent":130}}`（不含 overdue / shipping） | backend | `pricing_overrides.overdue_daily_fee=33` 仍在、`shipping_fee=20` 仍在；`pricing` 内**没有** `overdue_daily_fee`（沿用整体覆盖） | `bash scripts/verify-3198.sh r2` → `docs/evidence/3198/R2-unmentioned-override-kept.txt` |
| R3 `base_daily_rate` / `deposit` 两个权威写入同样清理同名键（`daily_rent` / `deposit`），未提及键保留 | `backend/handlers/instrument.go`、`backend/handlers/instrument_override_shadow_3198_test.go` | `PUT /api/instruments/:id`（定向用例 `TestUpdateInstrumentBaseRateAndDepositClearsOverride3198`，经 `bash scripts/verify-3198.sh r3` 执行） | 乐器 A：seed `base_daily_rate=12000` 分、`pricing_overrides={"daily_rent":100,"deposit_reduced":123}`；请求 `{"base_daily_rate":150}`。乐器 B：seed `pricing={"daily_rent":120}`、`pricing_overrides={"deposit":300,"legacy_key":7}`；请求 `{"deposit":500}` | backend | A：`base_daily_rate` 列=15000 分；`pricing_overrides` 无 `daily_rent`；`deposit_reduced` 保留。B：`pricing_overrides` 无 `deposit`；`legacy_key` 保留；`pricing.deposit=500`（元） | `bash scripts/verify-3198.sh r3` → `docs/evidence/3198/R3-base-and-deposit-clears-override.txt` |
| R4 写后生效值 = 写入值（生产读入口 `pricing-v2` 写前/写后对照） | `backend/handlers/instrument.go`、`backend/handlers/instrument_override_shadow_3198_test.go` | `GET /api/instruments/:id/pricing-v2`（定向用例 `TestUpdateInstrumentPricingReadPathParity3198`，经 `bash scripts/verify-3198.sh r4` 执行）；写入口 `PUT /api/instruments/:id` | 与 R1 同 seed；写前读一次 `pricing-v2`，PUT 后同 seed 再读一次 | backend | 写前 `overdue_daily_fee=3300` 分（旧 override 生效，缺陷基线）；写后 `overdue_daily_fee=15000` 分；写后不再出现 3300 分 | `bash scripts/verify-3198.sh r4` → `docs/evidence/3198/R4-read-path-parity.txt` |
| R5 文档契约：§5.5.2 补「写入权威位置即删除 `pricing_overrides` 同名键」+ 键集合 + 损坏输入的 500 响应 | `docs/spec/api/api.md` | `bash scripts/verify-3198.sh r5` | 修后工作树的 `api.md` §5.5.2 快照（grep 计数） | 文档 | §5.5.2 含同名键清理规则、含 `base_daily_rate` → `daily_rent` 与 `deposit` → `deposit` 的键映射、含 `pricing_overrides` 损坏的 500 文案；不含「不清理/不删除同名键」这类相反表述 | `bash scripts/verify-3198.sh r5` → `docs/evidence/3198/R5-docs.txt` |
| R6 回归与编译：受影响用例族全绿，构建与编译冒烟为 0 | `backend/handlers/instrument.go`、`backend/handlers/pricing.go`、`backend/handlers/instrument_override_shadow_3198_test.go` | `bash scripts/verify-3198.sh r6`（定向用例族 + 构建 + 编译冒烟） | 受影响用例族（单条写/读乐器、押金、批量设价、租金设定、本单四条新用例）与后端构建 | backend | 用例族退出码 0；构建退出码 0；编译冒烟退出码 0 | `bash scripts/verify-3198.sh r6` → `docs/evidence/3198/R6-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 乐器 `PUT-3198-PR`：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`；请求体见矩阵 | `PUT /api/instruments/:id`（`handlers.UpdateInstrument`） | `docs/evidence/3198/R1-pricing-key-clears-override.txt` |
| R2 | 乐器 `PUT-3198-UNM`：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"shipping_fee":20}` | `PUT /api/instruments/:id` | `docs/evidence/3198/R2-unmentioned-override-kept.txt` |
| R3 | 乐器 `PUT-3198-BR`：`base_daily_rate=12000` 分、`pricing_overrides={"daily_rent":100,"deposit_reduced":123}`；乐器 `PUT-3198-DEP`：`pricing_overrides={"deposit":300,"legacy_key":7}` | `PUT /api/instruments/:id` | `docs/evidence/3198/R3-base-and-deposit-clears-override.txt` |
| R4 | 与 R1 同 seed 的乐器 `PUT-3198-READ` | `GET /api/instruments/:id/pricing-v2`（`handlers.GetInstrumentPricingV2`）+ `PUT /api/instruments/:id` | `docs/evidence/3198/R4-read-path-parity.txt` |
| R5 | 修后工作树的 `docs/spec/api/api.md` §5.5.2 快照 | 文档（无运行时入口） | `docs/evidence/3198/R5-docs.txt` |
| R6 | 上述全部夹具 + 既有写价/押金/租金夹具（`setupInstrument2444` 等） | `bash scripts/verify-3198.sh r6` 内的用例族 + 构建 | `docs/evidence/3198/R6-regression.txt` |

### Assertions

- R1：`SH_HTTP=200`、`SH_OVERRIDE_BEFORE=33`、`SH_OVERRIDE_LEFT=0`、`SH_PRICING_OVERDUE=150`、`SH_KEEP_DEPOSIT_REDUCED=1`、`SH_KEEP_LEGACY=1`。
  负例：写后同名 override 仍存在（`SH_OVERRIDE_LEFT` 为 1）→ 判红；`deposit_reduced` 或 `legacy_key` 被连带删除 → 判红。
  红绿：`SH_OVERRIDE_BEFORE=33`（seed 旧值）与 `SH_OVERRIDE_LEFT=0`（写后）同现；修复前该 token 必为 1。
- R2：`UNM_OVERRIDE_OVERDUE=33`、`UNM_OVERRIDE_SHIPPING=20`、`UNM_PRICING_OVERDUE_ABSENT=1`。
  负例：未提及的 `overdue_daily_fee` / `shipping_fee` override 被删除（任一为 0）→ 判红；`pricing` 仍保留 `overdue_daily_fee`（整体覆盖语义被擅自改成合并）→ 判红。
- R3：`BR_OVERRIDE_LEFT=0`、`BR_BASE_CENTS=15000`、`BR_KEEP_DEPOSIT_REDUCED=1`、`DEP_OVERRIDE_LEFT=0`、`DEP_KEEP_LEGACY=1`、`DEP_PRICING_DEPOSIT=500`。
  负例：`base_daily_rate` 写入未清理 `daily_rent` override → `BR_OVERRIDE_LEFT` 为 1；`deposit` 写入未清理 `deposit` override → `DEP_OVERRIDE_LEFT` 为 1；`legacy_key` 被删 → `DEP_KEEP_LEGACY` 为 0。
- R4：`READ_BEFORE_CENTS=3300`、`READ_AFTER_CENTS=15000`、`STALE_AFTER=0`。
  负例：写后 `pricing-v2` 仍返回 3300 分（`STALE_AFTER` 非 0）→ 判红；写前与写后读数相同（写入未生效）→ 判红。
- R5：`DOC_WRITE_CLEARS_SAME_NAME=1`、`DOC_SINGLE_PATH_KEYS=1`、`DOC_ERROR_ROW=1`、`DOC_CONTRADICTION=0`。
  负例：§5.5.2 出现「不清理/不删除同名键」这类与实现相反的表述（`DOC_CONTRADICTION` 非 0）→ 判红；规则行缺失 → 判红。
- R6：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。
  负例：`#2444` 押金语义、`#2519/#2711` 批量设价、`#3193` 租金回退清理任一回归 → `REG_SUITE_EXIT` 非 0 → 判红。
- provenance：每条产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：产物内不得出现 `RESULT: FAIL`；不得出现全量套件退出码 token（P20 口径）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3198.sh r1` | `docs/evidence/3198/R1-pricing-key-clears-override.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 定向用例 PASS | `SH_HTTP=200`、`SH_OVERRIDE_BEFORE=33`、`SH_OVERRIDE_LEFT=0`、`SH_PRICING_OVERDUE=150`、`SH_KEEP_DEPOSIT_REDUCED=1`、`SH_KEEP_LEGACY=1` | 写后同名 override 仍存在，或未提及键被连带删除 → FAIL | dev |
| R2 | `bash scripts/verify-3198.sh r2` | `docs/evidence/3198/R2-unmentioned-override-kept.txt` | exit 0 + token 值相等 + 定向用例 PASS | `UNM_OVERRIDE_OVERDUE=33`、`UNM_OVERRIDE_SHIPPING=20`、`UNM_PRICING_OVERDUE_ABSENT=1` | 未提及键被隐式删除，或 `pricing` 被改成按键合并 → FAIL | dev |
| R3 | `bash scripts/verify-3198.sh r3` | `docs/evidence/3198/R3-base-and-deposit-clears-override.txt` | exit 0 + token 值相等 + 定向用例 PASS | `BR_OVERRIDE_LEFT=0`、`BR_BASE_CENTS=15000`、`BR_KEEP_DEPOSIT_REDUCED=1`、`DEP_OVERRIDE_LEFT=0`、`DEP_KEEP_LEGACY=1`、`DEP_PRICING_DEPOSIT=500` | `base_daily_rate` / `deposit` 写入后同名 override 仍在，或未提及键被删 → FAIL | dev |
| R4 | `bash scripts/verify-3198.sh r4` | `docs/evidence/3198/R4-read-path-parity.txt` | exit 0 + token 值相等 + 定向用例 PASS（写前/写后两次真实读入口） | `READ_BEFORE_CENTS=3300`、`READ_AFTER_CENTS=15000`、`STALE_AFTER=0` | 写后读入口仍返回旧 override 值（3300 分）或写前后读数相同 → FAIL | dev |
| R5 | `bash scripts/verify-3198.sh r5` | `docs/evidence/3198/R5-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_WRITE_CLEARS_SAME_NAME=1`、`DOC_SINGLE_PATH_KEYS=1`、`DOC_ERROR_ROW=1`、`DOC_CONTRADICTION=0` | 文档缺失规则行，或出现与实现相反的「不清理同名键」表述 → FAIL | dev |
| R6 | `bash scripts/verify-3198.sh r6` | `docs/evidence/3198/R6-regression.txt` | exit 0 + token 值相等 + 定向用例族 PASS + 构建 + 编译冒烟 | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 受影响用例族非 0（押金 / 批量设价 / 租金回退语义被破坏）→ FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库，生产 handler + 路由） |
| R2 | backend | 同上（未提及键保留，防隐式删除） |
| R3 | backend | 同上（`base_daily_rate` / `deposit` 两条权威写入的键映射） |
| R4 | backend | 同上（写前/写后经 `pricing-v2` 真实读入口回读） |
| R5 | static | 文档口径 grep |
| R6 | backend | 受影响用例族 + `go build ./...` + 编译冒烟 |

> **Runner 约定（#3046）**：`scripts/verify-3198.sh` 必须 `source scripts/verify-lib.sh`，每个模式先输出 provenance、只写自己的产物、末尾用 `verify_lib_finish 3198` 对账（合同 token 唯一源 = 本计划 `## Evidence Contract`）；兄弟行产物未落盘时对账必然 FAIL（预期），按 r1 → r6 顺序跑完再整体跑一遍即全绿；重命令（构建 / 用例）经 `scripts/heavy-run.sh`；不跑全量套件（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3198/R1-pricing-key-clears-override.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3198/R2-unmentioned-override-kept.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3198/R3-base-and-deposit-clears-override.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3198/R4-read-path-parity.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3198/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3198/R6-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 单条编辑改逾期日费后接口 200，但结算/详情仍用旧值 | PUT `pricing.overdue_daily_fee=150` 且乐器已有 `pricing_overrides.overdue_daily_fee` | 写路径只写 `pricing`，未删同名 override；读路径 override 优先 | 既有用例无一同时构造 override 与单条 PUT（`comm -12` 两集合为空） | `batch-pricing`（已修 #3183）、`rent-setting/batch`（已修 #3193） | handler 写侧（复用 `mergePricingOverrides` 的 `remove`） | `SH_OVERRIDE_LEFT` 修前 1 → 修后 0；`READ_AFTER_CENTS` 修前 3300 → 修后 15000 | 三个写价端点共用同一 `remove` 语义，文档写死「写权威位置即删同名键」 |
| 改日租（`base_daily_rate`）后详情仍显示旧日租 | PUT `base_daily_rate` 且已存在 `pricing_overrides.daily_rent` | 该分支只写列，读路径 `daily_rent` override 仍优先 | 无「base_daily_rate + daily_rent override」夹具 | 同上（`batch-pricing` 会写同名 override 钉住新值） | handler 写侧（键映射 `daily_rent`） | `BR_OVERRIDE_LEFT` 修前 1 → 修后 0；`BR_BASE_CENTS=15000` | 键映射表写进 §5.5.2，新增写价分支必须声明 remove 键 |
| 改押金后 `pricing-v2` 与结算金额不一致 | PUT `deposit` 且已存在 `pricing_overrides.deposit` | `deposit` 只写列 + `pricing.deposit`，未清同名 override | 押金用例（#2444）夹具无 override | 同上 | handler 写侧（键映射 `deposit`） | `DEP_OVERRIDE_LEFT` 修前 1 → 修后 0 | 同上 |
| 修复过度：未提及字段的 override 被清空 | 用「历史 override 全部键」当 remove 集合 | remove 集合来源错 | #3183 R4 只覆盖批量端点 | 单条 PUT | handler 写侧 | R2 `UNM_OVERRIDE_*` 修前 0（误删）→ 修后 33 / 20 | remove 只允许来自本次**实际写入**的键 |
| 修复过度：显式写入的值被删成空 | 把 `remove` 用成「写后清空整表」 | 误用 `set/remove` 语义 | 无「写后仍应有值」断言 | 单条 PUT | handler 写侧 | R1 `SH_PRICING_OVERDUE=150` + R3 `BR_BASE_CENTS=15000` | 每行既有「已删除」也有「已写入」token |
| `pricing_overrides` 历史内容损坏时静默丢数据 | 用 `json.Unmarshal` 失败后重建空对象 | 错误处理偷懒 | 无损坏输入夹具 | `rent-setting/batch` 已有 `marshal_failed` | handler 写侧（fail-closed 500） | R5 文档行 + Decision Lock D3；负例：静默重建 → 判红 | 复用 `mergePricingOverrides` 的 error 返回，禁止就地重建 |
| 不清理时列表 / 详情 / 结算三处分叉 | 同上 | 不同读入口优先级不同（列表只读 `pricing`，结算 override 优先） | 无跨入口一致性用例 | 任意写价端点 | 写侧消除分叉源头 | R4 写前 3300 / 写后 15000 分 | 每次写价端点变更必须补「写前/写后两读入口」对照 |
| 文档与实现再次漂移 | 只改代码不改 `api.md` §5.5.2 | 文档未描述 override 后果 | 无文档口径用例 | §5.6.2 / §5.6.4 | 文档 | `DOC_WRITE_CLEARS_SAME_NAME` 修前 0 → 修后 1 | 改写价语义必须同步 §5.5.2 并跑 R5 |
| 同类缺陷在其它写价路径复现 | 新增写价入口 | 无共享 remove 约定 | 无跨端点负例 | `instrument_batch_import`（新建行，overrides 空 → 不构成缺陷）、`CreateInstrument`（同上） | 契约 + 文档 | R6 用例族 + §5.5.2 规则 | 新写价端点必须复用 `mergePricingOverrides` 并声明 remove 键 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册表 | `backend/main.go`（`PUT /api/instruments/:id`、`GET /api/instruments/:id/pricing-v2`） | `bash scripts/api-endpoint-check.sh --extract` 输出含两条；本单**不新增/不改路由** |
| 写侧权威 | `backend/handlers/instrument.go`（`UpdateInstrument`） | `req.Pricing` → `updates["pricing"]`；`req.Deposit` → `updates["deposit"]` + `mergePricingDeposit`；`req.BaseDailyRate>0` → `updates["base_daily_rate"]`；`PricingOverrides` 零命中 |
| 读侧权威 | `backend/services/pricing.go`（`CalculatePricing`）、`backend/handlers/public.go`（`resolveDailyRateCents`）、`backend/handlers/pricing.go`（`pricingResponseWithInstrument`） | override 优先（`>0`）→ `pricing` JSONB 回落；`instruments.deposit` 非 nil 即权威 |
| 合并工具 | `backend/handlers/pricing.go`（`mergePricingOverrides`） | `set`/`remove` 语义已由 `batch-pricing`、`rent-setting/batch` 使用；空串/`null` 视为空对象，非法 JSON 返回 error（不重建） |
| 文档契约 | `docs/spec/api/api.md` §5.5.2（单条更新）、§5.6.2、§5.6.4 | §5.5.2 只写「无条件覆盖整个 JSONB」，缺 override 后果 |
| 原始缺口原文 | Issue #3198 正文（`## Follow-up of #3193`） | `finding` / `business_rationale` / `evidence` / `proposed_acceptance` 完整可读（未被截断） |
| 测试夹具 | `backend/handlers/instrument_deposit_2444_test.go`（`setupInstrument2444` / `legacyInstrument2444`）、`pricing_overdue_2315_test.go`（`overrideKeys2519` / `pricingJSON2519`） | 新用例直接复用，不新造数据库/路由风格 |
| 证据工具 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3193.sh`（同族 runner 范式） | token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3198` 收尾 |

**端点核对（Endpoint Table Rule）**

- 本计划出现的端点均写成完整 `METHOD /api/...`：`PUT /api/instruments/:id`、`GET /api/instruments/:id/pricing-v2`。
- 实施前由 `/work` 复核：`bash scripts/api-endpoint-check.sh --check <本计划>` 必须 `UNKNOWN=0` 且 `TOTAL>0`。

**差异核对与损坏输入拒绝**

- 金额单位：请求与 `pricing` JSONB 为**元**；`instruments.deposit` / `base_daily_rate` 列与 `pricing-v2` 输出为**分**（R3/R4 期望值按此换算：150 元 → 15000 分）。
- `pricing_overrides` 列内容不是合法 JSON → 只在「本次写入价格键且历史 overrides 非空」时解析，失败返回 `500 / 50000` 且零写入（D3），不得静默重建为空对象。
- `pricing` 仍是整体覆盖（未提及的 **pricing** 键会丢失，这是 §5.5.2 既有契约）；本单只改变 **override** 侧行为，不把 `pricing` 改成按键合并。
- `req.Pricing` 为空对象 `{}`（非 nil）时 written 集合为空 → 不做 override 清理（与「未写入任何键」一致）。

**工具预检（light 边界）**

- 本轮只用 `gh issue view` / `git show origin/develop:...` / `grep` / `comm` / `api-endpoint-check.sh --extract` 之类只读命令；未运行构建/测试/`make`/pre-ready，未创建 worktree。
- 运行期证据（Go 用例、构建、编译冒烟）由 `/work` 在 heavy worker 上经 `scripts/heavy-run.sh` 产生；测试库由环境变量提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），不可达时用例直接非 0（禁 skip）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 语义权威 = `target_semantics`：单条 PUT 把请求写入权威位置（`pricing` 键 / `deposit` / `base_daily_rate`）后，必须删除 `pricing_overrides` 的同名键，使「写入值 = 生效值」 | Architect（本计划） | ①Issue #3198 `business_rationale` 引用 §5.6.2 / §5.6.4 已定稿口径；②#3193 用同一口径修 `rent-setting/batch`；③备选（保留 override 改读路径）会引入跨端点读语义变更 | 已锁定：R1/R3 验「删除」、R4 验「生效值 = 写入值」；若 Owner 改判「保留 override」，本单 R1/R3/R4 期望值全部作废，需重出计划并另开读路径单 |
| **D2** 键集合定义：本次请求实际写入权威位置的键 = `req.Pricing` 全键 + `deposit`（`req.Deposit != nil`）+ `daily_rent`（`req.BaseDailyRate > 0`）；`total_price` / `deposit_reduced` 无 override 键，不入集合 | Architect | 与 §5.6.2 的「写位置 ↔ 同名键」映射表一致（`base_daily_rate` → `daily_rent`、`deposit` → `deposit`、`pricing.overdue_daily_fee` → `overdue_daily_fee`） | 已锁定：R1/R2/R3 覆盖三类来源与「未提及保留」边界 |
| **D3** `pricing_overrides` 历史内容损坏 → fail-closed：返回 `500 / 50000` 并零写入（仅在本请求写入价格键且 overrides 非空时触发） | Architect | 与 `mergePricingOverrides` 既有 error 语义一致（禁止重建空对象丢数据）；静默跳过会复现「200 但生效值不变」 | 已锁定：写入 §5.5.2 错误响应（R5 `DOC_ERROR_ROW`）；如 Owner 要求「跳过清理继续写入」，需另立单并补负例 |
| **D4** 既有断言**无翻转**：不存在同时构造 `PricingOverrides` 与调用 `UpdateInstrument` 的既有用例（`comm -12` 交集为空），`#2444` / `#2519` / `#2711` / `#3183` / `#3193` 期望值全部保持原样 | Architect | 已用只读命令核对（见 `## 既有断言核对`） | 若 `/work` 发现某条既有断言实际翻转 → 按 `root_cause: plan_gap` 回 Architect，不得就地改期望值 |
| **D5** `followup:acceptance` / `status:todo` 不在 check 索引内，selector 已告警（`WARN:CHECK_UNKNOWN_TAG`） | Architect | 两标签只标记来源与状态机位置，不派生额外检查模块 | 已记录（本行即登记），不静默忽略 |
| **D6** 不做历史数据回填：存量「`pricing` 与同名 override 不一致」的乐器不在本单迁移 | Architect + Owner（DB 写入属红线） | 存量不一致只影响「未再写入」的乐器；一旦经本端点保存即自动收敛；回填需 Owner 显式授权并另立单 | 未锁定则记 RISK：本单交付后仍有存量乐器「`pricing` 显示值 ≠ 生效值」 |
| **D7** `pricing` 整体覆盖语义不变（不改成按键合并）；`total_price` 不参与 override 清理 | Architect | §5.5.2 既有契约（「必须携带完整 pricing 对象」）不变，避免把写入口径变更扩大到前端 payload 约定 | 已锁定：R2 负例守护（`pricing` 不得被改成保留未提及键） |

## Out of Scope

- **不改读路径**：`backend/services/pricing.go` 的 override 优先级、`pricing-v2` 输出口径、`resolveDailyRateCents` 全部保持不变（本单从写侧消除分叉）；
- **不改 `pricing` 整体覆盖语义**（不改成按键合并），不改 `total_price` 语义；
- **不改其它写价端点**：`PUT /api/instruments/batch-pricing`、`PUT /api/inventory/rent-setting/batch`、`PUT /api/instruments/:id/promo-overrides`、`instrument_batch_import`（新建行，无存量 override）；
- **不改 `CreateInstrument`**（新建乐器 `pricing_overrides` 为空，无同名键可屏蔽）；
- **不做历史数据回填/清理**（DB 写入需 Owner 授权，另单，见 D6）；
- **不改请求/响应结构**，不新增字段；仅新增一个可失败的 500 分支（D3）；
- **前端 / weapp / H5**：无界面或文案变化（PC 乐器编辑页仍按既有 payload 提交），`docs/spec/ui/ui.md` 不修改；
- **不动 `scripts/acceptance_split.sh`** 等分单工具（与本单无关）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §5.5.2（更新乐器）只写「`pricing`：传入即**无条件覆盖**整个 JSONB——必须携带完整 pricing 对象」，未说明 `pricing_overrides` 同名键的后果；`base_daily_rate` / `deposit` 两行也未写 override 同步 | ①`pricing` 行补：「写入权威位置即**删除 `pricing_overrides` 的同名键**（与 §5.6.2 同口径）；未提及的 override 键（如 `deposit_reduced`、历史未知键）全部保留」；②`base_daily_rate` 行补：`> 0` 写入列的同时删除 `pricing_overrides.daily_rent`；③`deposit` 行补：写入列 + `pricing.deposit` 的同时删除 `pricing_overrides.deposit`；④错误响应表补 `pricing_overrides` 内容损坏 → `500 / 50000`「pricing_overrides 内容损坏，无法清理同名键（拒绝静默覆盖）」 | 写侧语义变化属对外契约：调用方据此判断「保存后生效值是否等于提交值」；不写会重复 #3183/#3193 的文档—实现漂移 |

> `[Core Update Required]`：`docs/spec/api/api.md` 属 `AGENTS.md` 的核心文档清单；本单必须在实现提交中同步修改，且 R5 对其逐项断言。

## Files（变更文件清单）

- `backend/handlers/instrument.go`
- `backend/handlers/pricing.go`
- `backend/handlers/instrument_override_shadow_3198_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3198.sh`
- `docs/evidence/3198/plan.md`
- `docs/evidence/3198/evidence.json`
- `docs/evidence/3198/pre-ready-3198.json`
- `docs/evidence/3198/R1-pricing-key-clears-override.txt`
- `docs/evidence/3198/R2-unmentioned-override-kept.txt`
- `docs/evidence/3198/R3-base-and-deposit-clears-override.txt`
- `docs/evidence/3198/R4-read-path-parity.txt`
- `docs/evidence/3198/R5-docs.txt`
- `docs/evidence/3198/R6-regression.txt`

## 既有断言核对（无翻转）

| 用例 / 文件 | 现状断言 | 本单后 |
|---|---|---|
| `TestUpdateInstrument`（`backend/handlers/instrument_update_test.go`） | 部分更新只改传入字段，未传字段保持；夹具无 `pricing_overrides` | 不变（历史 overrides 为空 → 不写该列） |
| `TestUpdateInstrument*`（`instrument_crud_test.go`、`instruments_write_2276_test.go`、`error_message_2639_test.go`、`bind_*_test.go`） | 只校验字段落库 / 错误文案，夹具无 `pricing_overrides` | 不变 |
| `instrument_deposit_2444_test.go`（R4a/R4b/R4c） | 显式 0 押金双写、历史 `pricing.deposit` 不固化、`pricing-v2` 读回 0 | 不变（夹具 `pricing_overrides` 为空 → 不触发清理；`pricing.deposit` 仍由 `mergePricingDeposit` 双写） |
| `TestBatchSetInstrumentPricing_*`（`pricing_overdue_2315_test.go`、`instrument_batch_pricing_reduced_2711_test.go`） | 批量端点 override set/remove 语义 | 不变（本单未触碰 `BatchSetInstrumentPricing`） |
| `TestRentBatch*` / `TestBatchUpdateRent*` / `TestRentSettingBatch*` | 租金设定批量端点语义（#3183 / #3193） | 不变（未触碰 `inventory.go`） |

> 核对命令（只读）：`comm -12 <(grep -rl PricingOverrides backend/handlers/*_test.go | sort) <(grep -rl UpdateInstrument backend/handlers/*_test.go | sort)` → 空集，即**不存在**同时构造 override 与调用单条 PUT 的既有用例；本单**不翻转**任何既有断言，只补齐此前无夹具的组合。

### Workload

- Size: L
- Basis: 1 个 handler 点位（`UpdateInstrument` 新增 override 清理块 + 键集合映射）+ 1 处复用函数注释 + 1 个新测试文件（4 个定向用例）+ 1 份核心文档段落 + 1 个证据 runner + 6 条证据行（>4 行）；无 migration / 无 schema / 无路由 / 无前端改动；既有断言零翻转
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

