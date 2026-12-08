## Accepted Plan (Rev 1)

Issue: #3193 — [Follow-up] `rent-setting/batch` 的「按键合并」与「逾期回退日租」叠加时写入口径冲突
Checks-Index: v1
Tags: bug, code:go, api-contract, followup:acceptance

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "followup:acceptance,code:go,api-contract,bug" --files "backend/handlers/inventory.go,backend/handlers/inventory_rent_batch_3193_test.go,docs/spec/api/api.md,scripts/verify-3193.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_UNKNOWN_TAG followup:acceptance`：该标签不在 `prompts/checks/index.tsv`，按 Decision Lock **D5** 记录，不静默忽略。
> - `WARN:CHECK_CAP dropped=…` 中未选中的模块按内联最小步骤执行并显式登记：
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联口径：本单不新增 `log.Printf` 后继续的静默分支；回退分支只做键删除，失败仍走既有 `marshal_failed` 逐条上报）、
>   `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`docs/spec/api/api.md` 属核心文档 → 见 `## Core Update`）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：见 `## Decision Lock` D1 与 R4 的写前/写后读值证据）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（无表/列变更）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree。
> - **正文截断说明**：Issue 正文的 `finding` / `business_rationale` / `evidence` / `proposed_acceptance` 与标题均被 `scripts/acceptance_split.sh:142` 的「gap bullet 首个物理行 + 60 字符」截断（如 `remove=ni`）。本单按 #3183 Round 1 审计评论 `### Acceptance Gaps (split out)` 的完整原文恢复语义（见 `## Input Truth & Tool Preflight`），**不**依赖被截断的正文猜测需求；标题截断不在本单修复范围。

## 现状核对（只读扫描 `origin/develop` 4091e3860 = #3183 合并点）

| 环节 | 现状 | 位置 |
|---|---|---|
| 写入口径 A：逾期回退 | `overdue_daily_fee == 0` 且 `daily_rent > 0` → 只写 `pricing.overdue_daily_fee = daily_rent` | `backend/handlers/inventory.go:515-520` |
| 写入口径 B：override 按键合并 | `overrideSet` 仅在 `overdue > 0` 时写同名键；`mergePricingOverrides(..., remove = nil)` 的 `remove` 恒空 → 历史同名 override 原样保留 | `backend/handlers/inventory.go:530-544` |
| 读侧（生产计算链） | override 优先（仅 `> 0` 生效），未命中再回落 `pricing` JSONB | `backend/services/pricing.go:241-262` |
| 读侧（租金设定列表） | `GetRentSetting` 只读 `pricing` JSONB（不读 override），因此列表给出回退值 | `backend/handlers/inventory.go:345-357` |
| 既有用例（回退路径） | `TestBatchUpdateRent` 与 `#2444` 三例均提交 `overdue_daily_fee: 0` 触发回退，但夹具**无 override**，也无 override 断言；`#3183` R4 只覆盖「未提及键保留」 | `backend/handlers/inventory_test.go:90-165`、`backend/handlers/inventory_deposit_2444_test.go:138-190`、`backend/handlers/inventory_rent_batch_3183_test.go:120-153` |
| 文档契约 | §5.6.4 写「`== 0` 回退为本次 `daily_rent`」+「未提及的键全部保留；本接口不引入隐式删除」，未写回退与同名 override 的关系 | `docs/spec/api/api.md:2347`、`:2351` |
| 同类已定口径（兄弟端点） | §5.6.2：「显式设置优先：写入权威位置的同时删除 `pricing_overrides` 中的同名键，避免历史 override 屏蔽新值」 | `docs/spec/api/api.md:2238` |

**缺陷定义（一句话）**：`PUT /api/inventory/rent-setting/batch` 在回退分支里同时做了两件互相矛盾的事——把回退值写入 `pricing`（权威口径），却把 `pricing_overrides` 的同名键原样留下（读路径优先级更高），于是「接口 200 + `updated:1`、`pricing` 已改、实际生效值仍是旧 override」；并且列表（只读 `pricing`）与生产计算（override 优先）就此分裂（页面 150 / 结算 33）。

## 变更设计（实现前锁定）

### D1 回退即清理（唯一被采纳方案）

在 `BatchUpdateRent`（`backend/handlers/inventory.go`）内把回退分支的同名键交给既有 `remove` 参数：

```go
overrideSet := map[string]interface{}{}
overrideRemove := make([]string, 0, 1)
...
if item.OverdueDailyFee > 0 {
    overrideSet["overdue_daily_fee"] = item.OverdueDailyFee
} else if item.DailyRent > 0 {
    // #3193：回退值已写入 pricing.overdue_daily_fee（权威口径），必须同时删除
    // pricing_overrides 的同名键；否则读路径（override 优先）仍取旧值 →
    // 接口成功但生效值不变，且列表与结算互相矛盾。
    // 与 api.md §5.6.2「写入权威位置即删除同名键」同口径；未提及的键仍全部保留。
    overrideRemove = append(overrideRemove, "overdue_daily_fee")
}
mergedOverrides, mergeErr := mergePricingOverrides(instrument.PricingOverrides, overrideSet, overrideRemove)
```

- 只在**回退分支**（`overdue == 0 && daily_rent > 0`）删除；显式写入（`overdue > 0`）仍 `set`；`daily_rent <= 0` 且 `overdue == 0`（未提及）时既不 set 也不 remove。
- 复用既有 `mergePricingOverrides(current, set, remove)`（`batch-pricing` 已用同一 `remove` 语义），**不新增**合并函数、不改读路径、不改校验、不改响应结构。
- `pricing` 与 `pricing_overrides` 同属一条 `Updates(updateFields)`，键删除与 JSONB 写入同事务语句，无中间态。

### D2 为什么不选「override 钉住」

- 「钉住」要保持 override 权威，就必须把列表读路径改为 override 优先（`backend/handlers/inventory.go:345-357`），这属于本单 Out of Scope 的读语义变更，且会把新的显示分叉带进来；
- 「钉住」等于承认「回退写入永不生效」，正是 #3183 R6 负例要消灭的「响应成功但目标字段未落库」形态；
- 与 §5.6.2 已定稿的写侧口径（写权威位置即删同名键）相反，会让同一族两个端点语义分裂。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 回退分支删除同名 override：回退值落 `pricing`，`pricing_overrides.overdue_daily_fee` 被移除，未提及键保留 | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3193_test.go` | `bash scripts/verify-3193.sh r1` | 定向用例 `TestRentBatchFallbackClearsOverride3193`：seed `pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`；请求 `{id, daily_rent:150}`（不带 overdue） | backend | 响应 `updated=1`、`failed=[]`；`pricing.overdue_daily_fee=150`（元）；`pricing_overrides` 无 `overdue_daily_fee`（写入前为 33）；`deposit_reduced` 与 `legacy_key` 保留 | `bash scripts/verify-3193.sh r1` → `docs/evidence/3193/R1-fallback-clears-override.txt` |
| R2 显式 `overdue_daily_fee > 0` 仍写入同名 override（回退清理不得误伤显式写入） | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3193_test.go` | `bash scripts/verify-3193.sh r2` | 定向用例 `TestRentBatchExplicitOverdueKeepsOverride3193`：seed `pricing={"daily_rent":120}`、`pricing_overrides={"overdue_daily_fee":33}`；请求 `{id, daily_rent:150, overdue_daily_fee:20}` | backend | 响应 `updated=1`；`pricing.overdue_daily_fee=20`；`pricing_overrides.overdue_daily_fee=20` 存在且等于 20 | `bash scripts/verify-3193.sh r2` → `docs/evidence/3193/R2-explicit-overdue-keeps-override.txt` |
| R3 未提及（`daily_rent` 未提供且 `overdue == 0`）不删除既有 override，不引入隐式删除 | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3193_test.go` | `bash scripts/verify-3193.sh r3` | 定向用例 `TestRentBatchUnmentionedOverdueKept3193`：seed `pricing={"daily_rent":120}`、`pricing_overrides={"overdue_daily_fee":33,"daily_rent":120}`；请求 `{id, shipping_fee:12}`（既无 `daily_rent` 也无 `overdue_daily_fee`） | backend | 响应 `updated=1`；`pricing_overrides.overdue_daily_fee` 仍为 33；`pricing` 内**没有** `overdue_daily_fee` 键 | `bash scripts/verify-3193.sh r3` → `docs/evidence/3193/R3-unmentioned-overdue-kept.txt` |
| R4 写后一致性：回退值在生产计算链与租金设定列表给出同一个数（修复前两者分裂） | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3193_test.go` | `bash scripts/verify-3193.sh r4` | 定向用例 `TestRentBatchFallbackReadPathParity3193`：与 R1 同夹具；写前先读 `GET /api/instruments/:id/pricing-v2` 与 `GET /api/inventory/rent-setting`，写后再读一次 | backend | 写前 `pricing-v2.overdue_daily_fee=3300` 分（旧 override 生效）而列表为 120 元（分裂基线）；写后 `pricing-v2.overdue_daily_fee=15000` 分、`pricing-v2.base_daily_rate=15000` 分、列表为 150 元；写后不再出现 3300 分 | `bash scripts/verify-3193.sh r4` → `docs/evidence/3193/R4-read-path-parity.txt` |
| R5 文档契约：§5.6.4 补「回退即清理同名键 + 未提及键保留」，删除无条件的「不引入隐式删除」表述 | `docs/spec/api/api.md` | `bash scripts/verify-3193.sh r5` | 文档快照 grep（修后工作树的 `api.md`） | 文档 | §5.6.4 含回退删除同名键的规则行、含「未提及的键仍全部保留」、与 §5.6.2 交叉引用；无条件旧句出现 0 次 | `bash scripts/verify-3193.sh r5` → `docs/evidence/3193/R5-docs.txt` |
| R6 回归与编译：受影响用例族全绿，构建与编译冒烟为 0 | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3193_test.go` | `bash scripts/verify-3193.sh r6` | 受影响用例族（`-run` 定向：`TestBatchUpdateRent`、`#2444` 三例、`#3183` 两条与 R1-R4 新用例）+ `go build ./...` + 编译冒烟 `-run '^$'` | backend | 用例族退出码 0；构建退出码 0；编译冒烟退出码 0 | `bash scripts/verify-3193.sh r6` → `docs/evidence/3193/R6-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 乐器 `RENT-3193-FB`：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}` | `PUT /api/inventory/rent-setting/batch`（`InventoryHandler.BatchUpdateRent`） | `docs/evidence/3193/R1-fallback-clears-override.txt` |
| R2 | 乐器 `RENT-3193-EX`：`pricing_overrides={"overdue_daily_fee":33}` | `PUT /api/inventory/rent-setting/batch` | `docs/evidence/3193/R2-explicit-overdue-keeps-override.txt` |
| R3 | 乐器 `RENT-3193-UNM`：`pricing_overrides={"overdue_daily_fee":33,"daily_rent":120}` | `PUT /api/inventory/rent-setting/batch` | `docs/evidence/3193/R3-unmentioned-overdue-kept.txt` |
| R4 | 与 R1 同 seed 的 `RENT-3193-READ` | `GET /api/instruments/:id/pricing-v2`（`GetInstrumentPricingV2`）+ `GET /api/inventory/rent-setting`（`GetRentSetting`）+ `PUT /api/inventory/rent-setting/batch` | `docs/evidence/3193/R4-read-path-parity.txt` |
| R5 | 修后工作树的 `docs/spec/api/api.md` 快照 | 文档（无运行时入口） | `docs/evidence/3193/R5-docs.txt` |
| R6 | 既有 `rent-setting` 夹具（`setupRentSetting2444`）+ `TestBatchUpdateRent` 夹具 | 上述写入口 + `scripts/verify-3193.sh` 内构建 | `docs/evidence/3193/R6-regression.txt` |

### Assertions

- R1：`FB_UPDATED=1`、`FB_FAILED=0`、`FB_OVERRIDE_BEFORE=33`、`FB_OVERRIDE_LEFT=0`、`FB_PRICING_OVERDUE=150`、`FB_KEEP_DEPOSIT_REDUCED=1`、`FB_KEEP_LEGACY_KEY=1`。
  负例：回退后同名 override 仍存在（`FB_OVERRIDE_LEFT` 行内为 1）→ 判红；`deposit_reduced` 或 `legacy_key` 被连带删除 → 判红。
  红绿：`FB_OVERRIDE_BEFORE=33`（seed 的旧值）与 `FB_OVERRIDE_LEFT=0`（写后）同现，证明旧值确实存在并被本次写入口径清理；修复前该 token 必为 1。
- R2：`EX_UPDATED=1`、`EX_PRICING_OVERDUE=20`、`EX_OVERRIDE_OVERDUE=20`、`EX_OVERRIDE_PRESENT=1`。
  负例：显式写入被回退清理误删（`EX_OVERRIDE_PRESENT` 为 0 或 `EX_OVERRIDE_OVERDUE` 非 20）→ 判红。
- R3：`UNM_UPDATED=1`、`UNM_OVERRIDE_OVERDUE=33`、`UNM_PRICING_OVERDUE_ABSENT=1`。
  负例：未提及的 `overdue_daily_fee` 被删除（`UNM_OVERRIDE_OVERDUE` 为 0）→ 判红；`pricing` 被写入 `overdue_daily_fee` → 判红。
- R4：`READ_BEFORE_OVERDUE_CENTS=3300`、`LIST_BEFORE_YUAN=120`、`READ_AFTER_OVERDUE_CENTS=15000`、`READ_AFTER_BASE_CENTS=15000`、`LIST_AFTER_YUAN=150`、`STALE_READ_AFTER=0`。
  负例：写后生产计算仍返回 3300 分（旧 override）→ `STALE_READ_AFTER` 非 0 → 判红；写前与写后读数完全相同（说明写没生效）→ 判红。
- R5：`DOC_FALLBACK_CLEAR_RULE=1`、`DOC_UNMENTIONED_KEEP=1`、`DOC_SAME_NAME_RULE=1`、`DOC_STALE_UNCONDITIONAL=0`。
  负例：`api.md` 仍保留无条件的「本接口不引入隐式删除」表述（`DOC_STALE_UNCONDITIONAL` 非 0）→ 判红。
- R6：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。
  负例：`#2444` 的「省略 deposit 不重算」或 `#3183` R4「未提及键保留」任一回归 → `REG_SUITE_EXIT` 非 0 → 判红。
- provenance：每条产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：产物内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20 口径）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3193.sh r1` | `docs/evidence/3193/R1-fallback-clears-override.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 定向用例 PASS | `FB_UPDATED=1`、`FB_FAILED=0`、`FB_OVERRIDE_BEFORE=33`、`FB_OVERRIDE_LEFT=0`、`FB_PRICING_OVERDUE=150`、`FB_KEEP_DEPOSIT_REDUCED=1`、`FB_KEEP_LEGACY_KEY=1` | 回退后同名 override 仍存在，或未提及键被连带删除 → FAIL | dev |
| R2 | `bash scripts/verify-3193.sh r2` | `docs/evidence/3193/R2-explicit-overdue-keeps-override.txt` | exit 0 + token 值相等 + 定向用例 PASS | `EX_UPDATED=1`、`EX_PRICING_OVERDUE=20`、`EX_OVERRIDE_OVERDUE=20`、`EX_OVERRIDE_PRESENT=1` | 显式写入被回退清理误删（override 键消失）→ FAIL | dev |
| R3 | `bash scripts/verify-3193.sh r3` | `docs/evidence/3193/R3-unmentioned-overdue-kept.txt` | exit 0 + token 值相等 + 定向用例 PASS | `UNM_UPDATED=1`、`UNM_OVERRIDE_OVERDUE=33`、`UNM_PRICING_OVERDUE_ABSENT=1` | 未提及的键被删除（隐式删除）→ FAIL | dev |
| R4 | `bash scripts/verify-3193.sh r4` | `docs/evidence/3193/R4-read-path-parity.txt` | exit 0 + token 值相等 + 定向用例 PASS（写前/写后两次真实读入口） | `READ_BEFORE_OVERDUE_CENTS=3300`、`LIST_BEFORE_YUAN=120`、`READ_AFTER_OVERDUE_CENTS=15000`、`READ_AFTER_BASE_CENTS=15000`、`LIST_AFTER_YUAN=150`、`STALE_READ_AFTER=0` | 写后生产计算仍返回旧 override 值（3300 分）或写前后读数相同 → FAIL | dev |
| R5 | `bash scripts/verify-3193.sh r5` | `docs/evidence/3193/R5-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_FALLBACK_CLEAR_RULE=1`、`DOC_UNMENTIONED_KEEP=1`、`DOC_SAME_NAME_RULE=1`、`DOC_STALE_UNCONDITIONAL=0` | 文档保留无条件「不引入隐式删除」表述，或回退规则缺失 → FAIL | dev |
| R6 | `bash scripts/verify-3193.sh r6` | `docs/evidence/3193/R6-regression.txt` | exit 0 + token 值相等 + 定向用例族 PASS + 构建 + 编译冒烟 | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 受影响用例族非 0（如 #2444 省略 deposit 语义或 #3183 R4 保留语义被破坏）→ FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库，生产 handler 入口） |
| R2 | backend | 同上（显式写入回归，防回退清理误伤） |
| R3 | backend | 同上（未提及键保留，防隐式删除） |
| R4 | backend | 同上（写前/写后经 `pricing-v2` 与 `rent-setting` 两个真实读入口回读） |
| R5 | static | 文档口径 grep |
| R6 | backend | 受影响用例族 + `go build ./...` + 编译冒烟 |

> **Runner 约定（#3046）**：`scripts/verify-3193.sh` 必须 `source scripts/verify-lib.sh`，每个模式先输出 `verify_lib_provenance 3193`、只写自己的产物、末尾用 `verify_lib_finish 3193` 对账（合同 token 唯一源是本计划表）；兄弟行产物未落盘时对账必然 FAIL（预期），按 r1 → r6 顺序跑完再整体跑一遍即全绿；重命令（go test / go build）经 `scripts/heavy-run.sh`；不跑全量套件（P20），只跑 `-run` 定向用例与 `-run '^$'` 编译冒烟。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3193/R1-fallback-clears-override.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3193/R2-explicit-overdue-keeps-override.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3193/R3-unmentioned-overdue-kept.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3193/R4-read-path-parity.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3193/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3193/R6-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 只改日租、逾期留空时接口提示成功但有效逾期费仍是旧值 | 请求 `overdue_daily_fee=0` 且 `daily_rent>0`，乐器已有 `pricing_overrides.overdue_daily_fee` | 回退分支只写 `pricing` JSONB，未删同名 override；读路径 override 优先 | `#2444` 与 `TestBatchUpdateRent` 走回退但夹具无 override；`#3183` R4 只测「未提及键保留」 | 任何「写回退值」的写价分支（见下一行） | handler 写侧（`remove` 参数） | `FB_OVERRIDE_LEFT` 修前 1 → 修后 0；`READ_AFTER_OVERDUE_CENTS` 修前 3300 → 修后 15000 | 回退即清理与 §5.6.2「写权威位置删同名键」统一，文档写死规则 |
| 租金设定列表与结算金额不一致（列表 150、结算 33） | 同上 | 列表只读 `pricing`，生产计算 override 优先，两者本就分叉 | 无跨入口一致性用例 | `GetRentSetting` 与 `CalculatePricing` 的任意组合 | 写侧消除分叉源头 | `LIST_BEFORE_YUAN=120` vs `READ_BEFORE_OVERDUE_CENTS=3300` → 修后两者同为 150 | R4 固定「写前后两读入口」对照，避免只测写侧 |
| 历史遗留 override 长期屏蔽新写入值 | 旧 `#2519` 批量设价只写 override | 旧写路径无「同名键删除」概念 | 无「override 与 pricing 同时存在」夹具 | `batch-pricing` 已修（`#3183` D2） | handler 写侧 | R1 的 `FB_OVERRIDE_BEFORE=33` 明确暴露该存量 | 两写价端点共用 `mergePricingOverrides(remove)`，新端点必须声明 remove 语义 |
| 修复过度：显式写入被清理掉 | 回退清理写成无条件删除 | 条件判断错（把 `overdue>0` 也删） | 无「显式 vs 回退」对照用例 | 同上 | handler 写侧 | R2 `EX_OVERRIDE_PRESENT` 修前可能为 0（过度清理）→ 修后 1 | R2 与 R1 成对：一个验删、一个验留 |
| 修复过度：未提及字段被隐式删除 | 用「本次请求所有键」当 remove 集合 | remove 集合来源错 | `#3183` R4 覆盖「未提及键保留」，但未覆盖「未提及且同名」 | 同上 | handler 写侧 | R3 `UNM_OVERRIDE_OVERDUE` 修前 0（误删）→ 修后 33 | remove 只允许来自本次**实际写入**的键 |
| 文档与实现再次漂移 | 只改代码不改 `api.md` | 文档未描述回退与 override 的关系 | 无文档口径用例 | 所有写价契约小节 | 文档 | R5 `DOC_FALLBACK_CLEAR_RULE` 修前 0 → 修后 1 | 每次改写价语义必须同步 §5.6.4 并跑 R5 |
| 回退值语义被误当成「未提供」 | 把 `overdue==0 && daily_rent>0` 当作 no-op | 把「回退」与「未提及」混为一谈 | 无区分用例 | 单条 `PUT /api/instruments/:id`（另单） | handler 判定 | R1（回退→清理）与 R3（未提及→保留）同时锁定 | 判定表写进文档：`>0` 显式、`==0 且有日租` 回退、`==0 无日租` 未提及 |
| 同类缺陷在其它写价路径复现 | 新增加写价入口 | 没有共享的 remove 语义约定 | 无跨端点负例 | `instrument_batch_import.go`（仅新建，overrides 为空）与单条 PUT | 契约 + 文档 | R6 用例族 + `api.md` 规则 | 新增写价端点必须复用 `mergePricingOverrides` 并声明 `remove` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册表 | `backend/main.go`（`PUT /api/inventory/rent-setting/batch`、`GET /api/inventory/rent-setting`、`GET /api/instruments/:id/pricing-v2`） | `bash scripts/api-endpoint-check.sh --check`（见下「端点核对」）→ 三个端点均在注册表；本单**不新增/不改路由** |
| 写侧权威 | `origin/develop:backend/handlers/inventory.go:398-585` | 回退分支 `:515-520`；`overrideSet` 与 `mergePricingOverrides(..., nil)` `:530-544` |
| 读侧权威 | `origin/develop:backend/services/pricing.go:196-262` | override 优先（`>0`）→ `pricing` JSONB 回落；`pricing-v2` 输出分（`FormatPricingResult` 的 `toCents`） |
| 列表读值口径 | `origin/develop:backend/handlers/inventory.go:345-357` | 只读 `pricing` JSONB + 同款回退，不读 override |
| 文档契约 | `origin/develop:docs/spec/api/api.md:2330-2372`（§5.6.4）、`:2236-2260`（§5.6.2） | 回退语义、按键合并、`failed[]` 词表；缺「回退即清理」 |
| 原始缺口原文 | #3183 评论（Round 1 审计，`### Acceptance Gaps (split out)`） | 完整句：「回退值只写 `pricing` JSONB，既有同名 override 被保留并被读路径优先取用 → 「只改日租、逾期留空」时接口返回成功，但有效逾期费仍为旧 override 值」；证据行 `inventory.go:519` + `:541`/`:544` + `services/pricing.go:248` |
| 测试夹具 | `backend/handlers/inventory_deposit_2444_test.go`（`setupRentSetting2444` / `createRentSettingInstrument2444`）、`pricing_overdue_2315_test.go`（`pricingJSON2519` / `overrideKeys2519` / `pricingRouter2519`） | 新用例直接复用这些夹具，不新造数据库/路由风格 |
| 证据工具 | `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3183.sh`（同族 runner 范式） | token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3193` 收尾 |

**端点核对（Endpoint Table Rule）**

- 本计划出现的端点均写成完整 `METHOD /api/...`：`PUT /api/inventory/rent-setting/batch`、`GET /api/inventory/rent-setting`、`GET /api/instruments/:id/pricing-v2`。
- 实施前由 `/work` 复核：`bash scripts/api-endpoint-check.sh --check` 对本计划文件必须 `UNKNOWN=0` 且 `TOTAL>0`。

**差异核对与损坏输入拒绝**

- `pricing_overrides` 列内容不是合法 JSON → 既有行为不变：`mergePricingOverrides` 返回 error，该条进 `failed[]{reason:"marshal_failed"}`，**不得**静默重建为空对象（本单不触碰该分支）。
- 回退只在 `daily_rent > 0` 时发生；`daily_rent <= 0` 且 `overdue == 0` 视为「未提及」，既不写也不删（R3 锁定）。
- 金额单位：请求与 `pricing` JSONB 为**元**，`instruments.deposit` 列与 `pricing-v2` 输出为**分**；R4 的期望值按此换算（150 元 → 15000 分）。

**工具预检（light 边界）**

- 本轮只用 `gh issue view` / `git show origin/develop:...` / `grep` / `sha256sum` 之类只读命令；未运行 `go build/test`、`npm`、`make`、pre-ready、未创建 worktree。
- 运行期证据（Go 用例、构建、编译冒烟）由 `/work` 在 heavy worker 上经 `scripts/heavy-run.sh` 产生；测试库由环境变量提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），不可达时用例直接非 0（禁 skip）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 语义权威 = **`target_semantics`**：逾期回退生效时，`pricing_overrides.overdue_daily_fee` 必须被删除（回退即清理），使「写入值 = 生效值」 | Architect（本计划） | ①#3183 目标「写价失败在任何客户端版本下都不可能静默」+ R6 负例；②`api.md` §5.6.2 已定「写权威位置即删同名键」；③备选方案（override 钉住）需改读路径且保留「成功但未生效」形态 | 已锁定：R1 + R4 双向验证；若 Owner 改判「钉住」，则本单 R1/R4 期望值全部作废，需重出计划并另开读路径单 |
| **D2** 「未提及」不得隐式删除：`remove` 集合只允许由本次**实际写入**的键产生 | Architect | 与 `api.md` §5.6.4「未提及的键全部保留」一致 | 已锁定：R3 守护该边界 |
| **D3** 不做历史数据回填：既有 `pricing.overdue_daily_fee` 与 override 不一致的存量乐器不在本单迁移 | Architect + Owner（DB 写入属红线） | 存量不一致仅影响「未再写入」的乐器；一旦经本端点保存即自动收敛；回填需 Owner 显式授权并另立单 | 未锁定则记 RISK：本单交付后仍有存量乐器「列表值 ≠ 生效值」，需 Owner 决定是否回填 |
| **D4** 既有断言**无翻转**：`TestBatchUpdateRent`、`#2444` 三例、`#3183` R3/R4 的期望值全部保持原样（它们不建 override 夹具，或只验「未提及键保留」） | Architect | 已逐条比对原用例断言与本单改动（回退分支新增 remove，不影响其断言字段） | 若 /work 发现某条既有断言实际翻转 → 按 `root_cause: plan_gap` 回 Architect，不得就地改期望值 |
| **D5** `followup:acceptance` 不在 check 索引内，selector 已告警（`WARN:CHECK_UNKNOWN_TAG`） | Architect | 该标签只标记来源（由 #3183 审计拆出的验收缺口），不派生额外检查模块 | 已记录；不静默忽略（本行即登记） |
| **D6** `acceptance_split.sh` 生成正文/标题被截断（取 gap bullet 首行 + 60 字符），本单按 #3183 审计评论原文恢复语义 | Architect | 截断事实已核对（`scripts/acceptance_split.sh:142`），原始 gap 文本可从 #3183 评论逐字读取 | 已规避：不按截断文本猜测需求；工具侧修复另立单（不在本单 Files） |
| **D7** 判定表（写侧）固定为：`overdue > 0` 显式写入（set 同名键）、`overdue == 0 且 daily_rent > 0` 回退（写 `pricing` + remove 同名键）、`overdue == 0 且 daily_rent <= 0` 未提及（不写不删） | Architect | Issue 非目标「不改校验规则」；`daily_rent <= 0` 仍视为未提供 | 已锁定：R1/R2/R3 三行分别覆盖三种判定 |

## Out of Scope

- **不改读路径计算**：`backend/services/pricing.go` 的 override 优先级、`pricing-v2` 输出口径保持不变（本单从写侧消除分叉）；
- **不改租金设定列表读语义**：`GetRentSetting` 仍只读 `pricing` JSONB（改为 override 优先属读路径变更，另单）；
- **不做历史数据回填/清理**：不批量删除或重写存量 `pricing_overrides`（DB 写入需 Owner 授权，另单，见 D3）；
- **不改单条 `PUT /api/instruments/:id`** 与 `batch-pricing` 的既有语义（`#2519` / `#3183` 已定稿）；
- **不改校验规则与响应结构**：`failed[]` 词表、`daily_rent<=0` 视为未提供、`deposit` 缺省不重算、`deposit_reduced_enabled` 语义全部不变；
- **不改 `mergePricingOverrides` 实现**（`remove` 参数已存在且 `batch-pricing` 在用）；
- **不动 `scripts/acceptance_split.sh`** 的正文/标题截断缺陷（见 D6，另立单）；
- **weapp / H5**：无写价入口，不涉及；
- **`docs/spec/ui/ui.md`** 不修改：无界面控件或提示文案变化（列表数值由写侧修正）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §5.6.4（`:2330-2372`）只写「`overdue_daily_fee == 0` 回退为本次 `daily_rent`」与「`pricing_overrides` 按键合并；未提及的键全部保留；本接口不引入隐式删除」，未说明回退与同名 override 的关系 | ①`overdue_daily_fee` 行补：「回退生效时**同时删除** `pricing_overrides.overdue_daily_fee`（避免历史 override 屏蔽回退值，与 §5.6.2 同口径）」；②`pricing_overrides` 行改为：「只更新本次实际写入的键；**本次写入的同名键会被删除**（含逾期回退这种隐式写入的 `overdue_daily_fee`）；未提及的键（`deposit_reduced`、历史未知键）全部保留，不做未提及键的删除」；③删除无条件的「本接口不引入隐式删除」表述，改为可判定的三分判定表（显式 `>0` / 回退 / 未提及） | 写侧语义变化属对外契约：调用方与运维据此判断「保存后生效值是否等于提交值」；不写会导致文档与实现再次漂移（历史教训即 `#3183` 的 `overrides` 口径分裂） |

> `[Core Update Required]`：`docs/spec/api/api.md` 属 `AGENTS.md` 的核心文档清单；本单必须在实现提交中同步修改，且 R5 对其逐项断言。

## Files（变更文件清单）

- `backend/handlers/inventory.go`
- `backend/handlers/inventory_rent_batch_3193_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3193.sh`
- `docs/evidence/3193/plan.md`
- `docs/evidence/3193/evidence.json`
- `docs/evidence/3193/pre-ready-3193.json`
- `docs/evidence/3193/R1-fallback-clears-override.txt`
- `docs/evidence/3193/R2-explicit-overdue-keeps-override.txt`
- `docs/evidence/3193/R3-unmentioned-overdue-kept.txt`
- `docs/evidence/3193/R4-read-path-parity.txt`
- `docs/evidence/3193/R5-docs.txt`
- `docs/evidence/3193/R6-regression.txt`

## 既有断言核对（无翻转）

| 用例 | 现状断言 | 本单后 |
|---|---|---|
| `TestBatchUpdateRent`（`backend/handlers/inventory_test.go:90`） | `updated=1`；`pricing.daily_rent=150` | 不变（该夹具无 override，remove 为空操作） |
| `TestBatchUpdateRentOmittedDeposit_2444` | 省略 `deposit` 不写列、不重算 `pricing.deposit` | 不变（回退 add remove 不影响 deposit 分支） |
| `TestBatchUpdateRentLegacyRoundTrip_2444` | 历史 `top=0` + `pricing.deposit>0` 不固化 | 不变 |
| `TestBatchUpdateRentExplicitZero_2444` | 显式 0 押金双写 0 | 不变 |
| `TestRentSettingBatchFailedVisible3183`（R3） | 非法条目进 `failed[]` 且零写入 | 不变 |
| `TestRentSettingBatchPreservesOverrides3183`（R4） | seed 三键 + 显式 `overdue=20` → 四键并存、`LOST_KEYS=0` | 不变（显式写入仍 set 同名键） |

> 本单**不翻转**任何既有断言；新增用例只覆盖「回退 + 已存在同名 override」这一此前无夹具的组合（#3193 的验收缺口）。

### Workload

- Size: S
- Basis: 1 个 handler 点位（`BatchUpdateRent` 的 `remove` 传入）+ 1 个新测试文件（4 个定向用例）+ 1 份核心文档段落 + 1 个证据 runner + 6 条证据行；无 migration / 无 schema 变更 / 无路由变更 / 无前端改动；既有断言零翻转
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

