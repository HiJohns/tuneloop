## Accepted Plan (Rev 2)

Issue: #3481 — [Follow-up of #3428] AgreementRequirementFor 模板选择顺序不确定（档位/all 平局 + 无 enabled_at 次级排序）
Checks-Index: v1
Tags: bug, code:go

> **Architect 裁定摘要（只读核对 `origin/develop` @ `a130a266d`，不含任何业务代码修改/构建/测试执行）**
>
> 1. **缺陷全部成立且唯一命中点**：`backend/handlers/agreement.go:92-118` 的 `AgreementRequirementFor` 以 `Order("version DESC").First(&template)` 选模板，选中后才调用 `agreementAppliesToOrder`。存在三处缺陷：① 档位模板（`scope_value = order.deposit_tier`）与通配模板（`scope_value = 'all'`）同时启用时无档位优先（all v2 压过 tier v1）；② `version` 唯一约束是 `(scope_type, scope_value, version)`，跨 scope 同版本平局时 PG 返回顺序不确定；③ 最高版本模板若 `enabled_at` 晚于订单（存量豁免），直接返回 `not_required` 遮蔽次高且适用的候选。
> 2. **修法锁定**：只改共享判定 `AgreementRequirementFor` 内部实现，保持签名 `func AgreementRequirementFor(db *gorm.DB, order *models.Order) (*models.AgreementTemplate, bool, error)` 与 fail-closed 错误语义不变；`#3427`/`#3429` 继续复用，不复制第二套查询。查询取回全部候选后，先按 `agreementAppliesToOrder` 过滤掉不适用候选，再在 Go 侧做确定性排序：档位优先 → `enabled_at DESC NULLS LAST`（nil 排最后）→ `version DESC` → `id ASC` 兜底。
> 3. **不在 SQL 里内联 `CASE`/`NULLS LAST`**：Go 侧过滤 + `sort.SliceStable` 同时解决「不适用候选不遮蔽」与跨数据库方言确定性，避免 GORM `Order` 绑定参数/方言差异风险。
> 4. **文档同步**：当前 `docs/spec/api/api.md` §6.18（:4250）尚未登记选择顺序（#3427 未合入）；本单在共享判定 bullet 补充新选择顺序与「不适用候选不遮蔽」规则（Core Update，见 §3），由 `R5` 静态断言。
> 5. **验证形态**：新增 `backend/handlers/agreement_3481_test.go`（三类场景 + 无适用模板 + fail-closed 错误通道，全部经 `testfixtures.SetupTestDB(t)` 与真实 `AgreementRequirementFor` 生产函数），新增 `scripts/verify-3481.sh`（source `scripts/verify-lib.sh`、`verify_lib_finish 3481` 收尾、重命令经 `heavy-run.sh`），并保留 #3428 既有定向用例回归与注错红绿（`R6`）。
> 6. **零 API/零 migration/零前端**：不改路由、请求/响应结构、表结构、前端与 `#3428` 冻结测试。
>
> **Rev 2 修订（Plan Gap `fixture_mismatch`，2026-12-14）**：Rev 1 的 R1/R2 订单 `created_at=t0` 早于候选模板的 `enabled_at`，在 D4 存量豁免过滤下只剩一个适用候选，档位优先/平局比较器不参与选择，R6 注错无法证伪。Rev 2 将 R1/R2 订单创建时间移到**所有候选模板 `enabled_at` 之后**（使两候选都适用并真正进入排序），并明确 R3 每个场景使用独立候选集（`testfixtures.ResetTestDB(t)` + 重新 seed）。其余 D1–D9、Evidence Contract token、Files 与验证语义不变。

### 0. 目标（一句话）

让 `AgreementRequirementFor` 的模板选择在「档位 vs all」「同版本平局」「存量豁免候选」三种情形下确定且不遮蔽适用候选，签名与 fail-closed 语义保持不变。

### 1. 现状判定（逐条，`origin/develop` @ `a130a266d`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `backend/handlers/agreement.go:92-118` | 查询 `scope_type=deposit_tier`、`scope_value IN (tier,'all')`、`is_enabled=true`，`Order("version DESC").First(&template)`；无档位优先、无 `enabled_at` 次级排序 | **本单改**：候选集一次取回 + Go 侧过滤/确定性排序 |
| 2 | `backend/handlers/agreement.go:121-132` | `agreementAppliesToOrder` 实现 D4 存量豁免：`enabled_at` 为空 → 适用；`order.created_at >= enabled_at` → 适用；否则不适用 | **不改语义**，但在候选过滤中复用（不适用候选不参与排序、不遮蔽其他候选） |
| 3 | `backend/models/agreement.go:45-66` | `AgreementTemplate` 字段 `ScopeValue`/`Version`/`EnabledAt`/`ID`；表唯一约束 `(scope_type, scope_value, version)` 与 `(scope_type, scope_value) WHERE is_enabled` 部分唯一索引（迁移 `20261213001_order_agreements.up.sql`） | **不改模型/迁移**：单 scope 单启用，但跨 `tier`/`all` 仍可并存 |
| 4 | `docs/spec/api/api.md:4250` | §6.18「是否要求协议」bullet 只写 scope 集合与 D4 存量豁免，未写选择顺序与遮蔽规则 | **本单改**：登记确定性选择顺序 + 不适用不遮蔽 |
| 5 | `backend/handlers/agreement_3428_test.go` | 既有 5 个定向用例（Upload/Idempotent/Review/Authz/Queue）通过 handler 入口覆盖 #3428 状态机与鉴权；未直接断言模板选择排序 | **不改**；`R4` 回归全绿（`-run '^TestAgreement3428'`） |
| 6 | `backend/handlers/testfixtures/db.go:298-340` | `SetupTestDB(t)` 提供 PG 隔离夹具（`allTables` 已含三张协议模型），禁止测试内自建连接/局部 DDL/TRUNCATE | **本单新增测试沿用**：只经 `SetupTestDB(t)` + `db.Create` seed |
| 7 | `scripts/verify-lib.sh` + `scripts/contract-tokens.sh` | 证据 runner 必须 source 共享库、`verify_lib_provenance 3481` 首行、`verify_lib_finish 3481` 对账；token 唯一源 = 本计划 Evidence Contract | **本单新增** `scripts/verify-3481.sh`（r1–r6），artifact 落 `docs/evidence/3481/` |
| 8 | `docs/evidence/3481/` | 当前不存在（`ls docs/evidence/3481` → 无） | 本单新建计划/证据/门禁报告 |

### 2. 修复设计（实现前锁定）

#### D-Design 1：`AgreementRequirementFor` 选择逻辑（`backend/handlers/agreement.go`）

保持函数签名与前置判定不变（`db == nil || order == nil || order.ID == ""` → `(nil,false,nil)`；订单状态不在 `agreementRequiredStatuses` → `(nil,false,nil)`；`values := ["all"] + (order.DepositTier != "" ? [order.DepositTier] : [])`）。将单条 `First` 查询替换为候选集查询 + 纯选择 helper：

```go
var candidates []models.AgreementTemplate
err := db.Where("scope_type = ? AND scope_value IN ? AND is_enabled = ?",
    models.AgreementScopeTypeDepositTier, values, true).
    Find(&candidates).Error
if err != nil {
    if errors.Is(err, gorm.ErrRecordNotFound) {
        return nil, false, nil
    }
    return nil, false, fmt.Errorf("query enabled agreement templates: %w", err)
}
chosen := selectAgreementTemplate(order, candidates)
if chosen == nil {
    return nil, false, nil
}
return chosen, true, nil
```

新增未导出 helper `selectAgreementTemplate(order *models.Order, candidates []models.AgreementTemplate) *models.AgreementTemplate`：

1. 依次过滤候选：仅保留 `agreementAppliesToOrder(&candidate, order) == true` 的候选（存量豁免不适用者直接剔除，**不遮蔽**其他适用候选）；若无适用候选 → 返回 `nil`（调用方返回 `(nil,false,nil)`）。
2. 对适用候选使用 `sort.SliceStable` 做确定性排序，比较键依次为：
   - **档位优先**：`tierMatch := order.DepositTier != "" && t.ScopeValue == order.DepositTier`；`tierMatch` 为真排在 `all` 之前；
   - **`enabled_at DESC NULLS LAST`**：非 nil 在前；两者均非 nil 时 `.After` 在前；nil 排最后；
   - **`version DESC`**：版本号大者在前；
   - **`id ASC`**：最终全序兜底（避免任何同键不确定性）。
3. 返回排序后第一条的副本指针；不修改数据库、不新增写路径、不缓存。

错误语义：`Find` 的 DB 错误继续经 `fmt.Errorf("query enabled agreement templates: %w", err)` 上报，调用方 500 且不写状态（fail-closed 不变）。

#### D-Design 2：文档同步（`docs/spec/api/api.md` §6.18）

在 `docs/spec/api/api.md` §6.18 的「是否要求协议」bullet（当前 :4250）末尾补充确定性口径：
- 「模板选择顺序确定：档位模板优先于 `all`（`scope_value = order.deposit_tier` 优先），同级按 `enabled_at DESC（NULL 最后）`、`version DESC`；存量豁免不适用（`enabled_at` 晚于订单）的候选不遮蔽仍适用的候选。」
- R5 用固定短语断言这三处语义均落地。

#### D-Design 3：新增测试（`backend/handlers/agreement_3481_test.go`）

夹具：仅用 `testfixtures.SetupTestDB(t)` 获取隔离 PG DB；seed 一个 `models.Order`（显式 `CreatedAt`）与 `models.AgreementTemplate` 行（显式 `ID`/`ScopeType=models.AgreementScopeTypeDepositTier`/`ScopeValue`/`Version`/`IsEnabled=true`/`EnabledAt`/`CreatedAt`/`UpdatedAt`）。用例：

1. `TestAgreement3481TierPriority`（R1）：订单 `deposit_tier=reduced`，`CreatedAt=t0+2h`（**晚于两个模板的 `enabled_at`，使 tier v1 与 all v2 都通过 D4 存量豁免过滤并真正进入排序**）；启用 tier `reduced` v1（`enabled_at=t0`）与 `all` v2（`enabled_at=t0+1h`）。断言 `AgreementRequirementFor` 返回 `ok=true` 且模板为 tier `reduced` v1（`ID` 相等、`ScopeValue=="reduced"`、`Version==1`），`all` v2 未被选中。输出 `#3481 R1_TIER_SELECTED=1`、`#3481 R1_ALL_V2_IGNORED=1`、`#3481 R1_REQUIRED=1`、`#3481 R1_DONE=1`。
2. `TestAgreement3481TieDeterminism`（R2）：订单 `deposit_tier=reduced`，`CreatedAt=t0+2h`（**晚于两个模板的 `enabled_at`，两候选都适用**）；两组 seed：① 先建 `all` v1 再建 tier v1（两者同版本 v1，且 `all` 的 `enabled_at` 更晚）；② 反向插入（先 tier 后 all）。每组连续调用 `AgreementRequirementFor` 10 次，断言每次都选中 tier v1；输出 `#3481 R2_ORDER_INDEPENDENT=1`、`#3481 R2_REPEAT_STABLE=1`、`#3481 R2_DONE=1`。
3. `TestAgreement3481ApplicableNotShadowed`（R3）：每个场景使用独立候选集（`testfixtures.ResetTestDB(t)` + 重新 seed 外键父行）以避开 `uq_agreement_templates_single_enabled` 部分唯一索引（同一 `scope_value` 同时只允许一个启用版本）；① 订单 `created_at=t0`，启用 tier `reduced` v2（`enabled_at=t0+48h`，晚于订单 → 不适用）与 `all` v1（`enabled_at=t0` → 适用）：断言返回 `ok=true` 且模板为 `all` v1（不再是 `not_required`）；② 反向：`all` v2（晚，不适用）与 tier `reduced` v1（早，适用）：断言返回 tier v1；③ 仅存在不适用模板（tier `reduced` v2 晚于订单）：断言返回 `(nil,false,nil)`；④ fail-closed：用已取消 context 的 `db.WithContext(ctx)` 调用同一函数：断言 `err != nil` 且返回 `(nil,false,err)`（不把 DB 错误当 `not_required`）。输出 `#3481 R3_FALLBACK_APPLICABLE=1`、`#3481 R3_FALLBACK_SCOPE_ALL=1`、`#3481 R3_NO_APPLICABLE_NOT_REQUIRED=1`、`#3481 R3_FAIL_CLOSED_ERROR=1`、`#3481 R3_DONE=1`。

> 夹具状态推演：`SetupTestDB` 每例清表，三个用例互不依赖；模板唯一索引按 `(scope_type,scope_value,version)`，用例内不创建重复 `(scope_value,version)` 行，R3 各场景用 `ResetTestDB` 隔离（同一 `scope_value` 只允许一个启用版本）。R1/R2 的订单 `created_at` 必须晚于所有候选模板 `enabled_at`，保证两候选均适用、比较器参与决策；R3 的 `created_at=t0` 保持早于 `t0+48h` 模板以触发存量豁免过滤。

#### D-Design 4：证据 runner（`scripts/verify-3481.sh`，r1–r6）

- 结构对照 `scripts/verify-3428.sh`：`set -uo pipefail`；`ISSUE=3481`；`OUT_DIR=docs/evidence/3481`；source `scripts/verify-lib.sh`；`FIX_REF` 默认 `git log --format=%H --grep="^fix(issue-3481)" -1`（回退 HEAD）；重命令经 `heavy-run.sh --`（缺失则直接执行）；加载 `backend/.env` 并兜底 `POSTGRES_HOST/PORT/USER/PASSWORD` 与 `TUNELOOP_DB_SIMPLE_PROTOCOL=1`；产物先写 `tmp/` 再 `cp` 到 `docs/evidence/3481/`；每次写入后 `verify_lib_finish 3481` 对账。
- `r1`/`r2`/`r3`：`(cd backend && heavy go test ./handlers -run '<对应正则>' -count=1 -v)`，产物打印带 `-run` 的命令行，`emit_bare` 从测试日志抽取 `#3481 NAME=VALUE` 转为契约 token 行；`r3` 正则 `^TestAgreement3481(ApplicableNotShadowed)$` 先跑主场景，fail-closed 断言放在同一 `TestAgreement3481ApplicableNotShadowed` 内（同用例同产物，避免拆行）。**注意**：为了让 `r3` 正则与用例一一对应，`TestAgreement3481ApplicableNotShadowed` 内部包含上述 ①–④ 全部断言；正则 `'^TestAgreement3481ApplicableNotShadowed$'`。
- `r4`：① `(cd backend && heavy go build ./...)` 得 `R4_BUILD_EXIT`；② `(cd backend && heavy go test ./handlers -run '^TestAgreement3428' -count=1 -v)` 得 `R4_EXISTING_3428_EXIT`；输出 `R4_BUILD_EXIT=0`/`R4_EXISTING_3428_EXIT=0`/`R4_DONE=1`（两命令均打印命令与退出码；均为定向/编译命令，不含全量 `go test ./...`）。
- `r5`：对 `docs/spec/api/api.md` 静态断言：存在「档位模板优先于 `all`」、「`enabled_at DESC（NULL 最后）`」、「`version DESC`」→ `R5_SELECTION_ORDER_DOC=1`；存在「不遮蔽仍适用的候选」→ `R5_SHADOW_RULE_DOC=1`；两者齐备 → `R5_DONE=1`。
- `r6`：注错红绿：备份 `backend/handlers/agreement.go`；断言 `grep -cF 'return aTier'` 恰为 1 → `sed -i 's/return aTier/return bTier/'`（单点翻转档位优先比较器）→ `go test ./handlers -run '^TestAgreement3481TierPriority$' -count=1 -v` **必须失败**；`cp` 恢复并 `sha256sum` 与备份一致；再跑同一用例**必须通过**；输出 `R6_MUTATION_APPLIED=1`、`R6_RED=1`、`R6_RESTORED=1`、`R6_GREEN=1`、`R6_DONE=1`。

### 3. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.18（:4250）「是否要求协议」bullet 只描述 `scope_value` 集合与存量豁免，未登记模板选择顺序；#3427 尚未合入 §6.19 | 在该 bullet 末尾追加：「模板选择顺序确定：档位模板优先于 `all`（`scope_value = order.deposit_tier` 优先），同级按 `enabled_at DESC（NULL 最后）`、`version DESC`；存量豁免不适用（`enabled_at` 晚于订单）的候选不遮蔽仍适用的候选。」 | `AgreementRequirementFor` 是 #3427/#3429 共用的唯一选择来源，API 契约必须登记确定性口径；避免 #3427 合入后文档与实现漂移 |

### 4. Bug Reflection Matrix

| # | symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---------|---------|-----------|-----------------|------------------|-----------|-----------|------------|
| 1 | `all` v2 压过档位 `reduced` v1，订单拿到通配模板 | 档位模板与 `all` 同时启用、`all` 版本更高且订单创建晚于两者 `enabled_at`（两候选都适用） | `AgreementRequirementFor` 仅 `Order("version DESC")`，无档位优先键 | #3428 测试只启用单一 `reduced` 模板，未构造 tier+all 并存 | 模板选择只有该函数；#3427 实例生成复用 | `backend/handlers/agreement.go` 候选排序 helper | R1 红（旧排序选 all）→ 绿（档位优先） | 新增 tier+all 并存用例并纳入矩阵 R1 |
| 2 | tier v1 与 all v1 同版本时结果随数据库返回顺序变化 | 两 scope 同版本都启用，订单创建晚于两者 `enabled_at`（两候选都适用），反序插入 | 排序键只有 version，平局无序 | 既有用例不造同版本平局，也未反序插入 | `agreement_templates` 唯一约束仅 scope+value+version，不保证跨 scope 顺序 | `selectAgreementTemplate` 全序比较器（含 `id ASC` 兜底） | R2 红（反序/重复调用出现 all）→ 绿（恒 tier） | R2 双向插入 + 重复调用断言 |
| 3 | 最高版本模板 `enabled_at` 晚于订单，函数返回 `not_required` | 存量订单创建早于新版模板启用 | 先 `First` 选最高版本再判存量豁免，不适用候选遮蔽次高适用候选 | 既有用例模板都在订单之前启用，未覆盖「新模板晚启用」 | 同函数内 `agreementAppliesToOrder` 的调用时机是唯一遮蔽点 | `agreement.go` 先按豁免过滤候选再排序 | R3 红（旧逻辑返回 not_required）→ 绿（回退适用模板） | R3 覆盖 tier 晚/all 早、all 晚/tier 早、全不适用三态 |
| 4 | DB 查询失败被误当 `not_required` 放行（若错误处理被改坏） | 查询返回非 `ErrRecordNotFound` 错误 | 共享判定依赖 fail-closed 错误通道 | 既有用例未用 cancelled context 验证错误通道 | `AgreementStatusFor`/支付发货门禁调用方依赖该错误通道 | `AgreementRequirementFor` 保留 `fmt.Errorf(... %w)` 返回 | R3 内 fail-closed 断言：错误必须非 nil | 新增 cancelled context 错误通道用例 |
| 5 | `agreement.go` 排序改动意外破坏 #3428 上传/审核/队列 | 修改共享文件影响既有 handler 路径 | 修改共享判定函数触及 #3428 全部端点 | 仅跑新用例无法发现回归 | `UploadSignedAgreement`/`GetOrderAgreement`/`ReviewAgreement`/`ListPendingAgreementReviews` 均调用该判定 | 改动限制在 `AgreementRequirementFor` 内部 | R4 既有 `TestAgreement3428` 定向用例全绿 + 编译通过 | R4 固定回归面，不修改 #3428 测试 |
| 6 | 文档仍写旧口径 `version DESC` 导致 #3427/#3429 实现漂移 | api.md 未登记选择顺序 | 共享判定语义未进 API 契约 | 静态文档无断言 | `docs/spec/api/api.md` §6.18/#3427 §6.19 | Core Update 更新 §6.18 bullet | R5 静态断言三处口径落地 | R5 纳入 Evidence Contract |
| 7 | 用例断言恒绿（无红绿可证伪） | 注错排序逻辑后测试仍通过 | 断言不覆盖缺陷分支或测试未经过生产函数 | 单测只跑 happy path | `selectAgreementTemplate` 比较器翻转 | runner `r6` 单点注错 → 必红 → 恢复 → 必绿 | R6 输出 `R6_RED=1`/`R6_GREEN=1`/`R6_RESTORED=1` | R6 纳入契约并由 P12/P20 反向校验 |
| 8 | 修复只加在 `AgreementRequirementFor` 之外的调用点，共享判定仍不确定 | 试图在 #3427/#3429 各写一套选择 | 未从唯一判定函数修复（绕过共享层） | 只测消费方无法约束共享函数 | 所有消费方都调用 `AgreementRequirementFor` | 修复落在 `backend/handlers/agreement.go` 共享函数 | R1–R3 直接调用 `AgreementRequirementFor` 生产函数；R4 回归消费方 | Out of Scope 明确禁止复制第二套查询 |

### 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 档位优先：tier v1 + all v2 同时启用时选档位模板 | `backend/handlers/agreement.go`、`backend/handlers/agreement_3481_test.go` | `bash scripts/verify-3481.sh r1` | 订单 `deposit_tier=reduced`、`created_at=t0+2h`（晚于两模板 `enabled_at`，两候选均适用）；tier `reduced` v1（`enabled_at=t0`）+ `all` v2（`enabled_at=t0+1h`）均 `is_enabled=true` | 后端（PG 测试库 + 生产函数直调） | 返回 `ok=true` 且 `ID`/`ScopeValue=reduced`/`Version=1` 为档位模板；token `R1_TIER_SELECTED=1` `R1_ALL_V2_IGNORED=1` `R1_REQUIRED=1` `R1_DONE=1` | `bash scripts/verify-3481.sh r1` → `docs/evidence/3481/R1-tier-priority.txt` |
| R2 同版本平局确定：tier v1 与 all v1 并存，双向插入 + 重复调用恒选 tier | `backend/handlers/agreement.go`、`backend/handlers/agreement_3481_test.go` | `bash scripts/verify-3481.sh r2` | 订单 `created_at=t0+2h`（晚于两模板 `enabled_at`，两候选均适用）；tier v1 与 all v1 均启用；两种插入顺序；每组连续 10 次调用 | 后端（PG 测试库） | 所有调用均返回 tier v1；token `R2_ORDER_INDEPENDENT=1` `R2_REPEAT_STABLE=1` `R2_DONE=1` | `bash scripts/verify-3481.sh r2` → `docs/evidence/3481/R2-tie-determinism.txt` |
| R3 不适用候选不遮蔽 + 无适用返回 not_required + DB 错误 fail-closed | `backend/handlers/agreement.go`、`backend/handlers/agreement_3481_test.go` | `bash scripts/verify-3481.sh r3` | 各场景 `ResetTestDB` 独立候选集；① tier v2 晚启用 + all v1 适用；② all v2 晚启用 + tier v1 适用；③ 仅晚启用模板；④ cancelled context 查询 | 后端（PG 测试库） | ① 返回 all v1；② 返回 tier v1；③ 返回 `(nil,false,nil)`；④ 返回非 nil error 且未吞错；token `R3_FALLBACK_APPLICABLE=1` `R3_FALLBACK_SCOPE_ALL=1` `R3_NO_APPLICABLE_NOT_REQUIRED=1` `R3_FAIL_CLOSED_ERROR=1` `R3_DONE=1` | `bash scripts/verify-3481.sh r3` → `docs/evidence/3481/R3-shadowing-failclosed.txt` |
| R4 编译与 #3428 既有定向用例回归 | `backend/handlers/agreement.go`、`backend/handlers/agreement_3481_test.go`、`scripts/verify-3481.sh` | `bash scripts/verify-3481.sh r4` | fix commit 上 `go build ./...` 与 `^TestAgreement3428` 定向用例全量运行 | 后端（PG 测试库） | token `R4_BUILD_EXIT=0` `R4_EXISTING_3428_EXIT=0` `R4_DONE=1`，既有 5 个用例全绿 | `bash scripts/verify-3481.sh r4` → `docs/evidence/3481/R4-regression.txt` |
| R5 文档契约：api.md §6.18 登记确定性选择顺序与不遮蔽规则 | `docs/spec/api/api.md`、`scripts/verify-3481.sh` | `bash scripts/verify-3481.sh r5` | 修后 `docs/spec/api/api.md` | 文档（Linux host） | token `R5_SELECTION_ORDER_DOC=1` `R5_SHADOW_RULE_DOC=1` `R5_DONE=1` | `bash scripts/verify-3481.sh r5` → `docs/evidence/3481/R5-docs.txt` |
| R6 断言可证伪：单点翻转档位优先比较器 → R1 用例必红；恢复必绿 | `backend/handlers/agreement.go`、`backend/handlers/agreement_3481_test.go`、`scripts/verify-3481.sh` | `bash scripts/verify-3481.sh r6` | 备份 → `sed` 将 helper 中 `return aTier` 改为 `return bTier`（命中数=1）→ 跑 R1 用例 → 恢复并 sha256 比对 → 再跑 | 后端（PG 测试库） | 注错后 R1 用例失败（exit≠0）；恢复后 sha256 一致且用例通过；token `R6_MUTATION_APPLIED=1` `R6_RED=1` `R6_RESTORED=1` `R6_GREEN=1` `R6_DONE=1` | `bash scripts/verify-3481.sh r6` → `docs/evidence/3481/R6-mutation.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（机器可判定） | negative（必须失败的反例） |
|--------|----------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 档位优先 | `SetupTestDB(t)` 清表；订单 `deposit_tier=reduced`、`created_at=t0+2h`（晚于两模板 `enabled_at`，两候选均通过 D4 过滤）；模板 tier `reduced` v1 `enabled_at=t0` + `all` v2 `enabled_at=t0+1h`，均 `is_enabled=true` | `AgreementRequirementFor(db, order)`（生产函数，测试直调） | `docs/evidence/3481/R1-tier-priority.txt` | exit 0；首行 provenance；含 `R1_TIER_SELECTED=1`、`R1_ALL_V2_IGNORED=1`、`R1_REQUIRED=1`、`R1_DONE=1`；末行 `RESULT: PASS` | 回退为 `Order("version DESC")` 单选 → 选中 `all` v2（对方 token 失配） |
| R2 同版本平局 | 订单 `deposit_tier=reduced`、`created_at=t0+2h`（晚于两模板 `enabled_at`，两候选均适用）；模板 tier `reduced` v1 + `all` v1（同版本，`all` 的 `enabled_at` 更晚）；先 all 后 tier 与先 tier 后 all 两组 seed；每组连续 10 次调用 | `AgreementRequirementFor(db, order)` ×20 | `docs/evidence/3481/R2-tie-determinism.txt` | exit 0；含 `R2_ORDER_INDEPENDENT=1`、`R2_REPEAT_STABLE=1`、`R2_DONE=1`；末行 `RESULT: PASS` | 无档位优先/仅按 DB 返回顺序 → 反序插入或重复调用出现 `all` v1（对应 token 失配） |
| R3 不遮蔽 + fail-closed | 订单 `created_at=t0`；每个场景 `ResetTestDB(t)` + 重新 seed 独立候选集；① tier `reduced` v2 `enabled_at=t0+48h`（不适用）+ `all` v1 `enabled_at=t0`（适用）；② `all` v2 `enabled_at=t0+48h` + tier `reduced` v1 `enabled_at=t0`；③ 仅 tier `reduced` v2 晚启用；④ `db.WithContext(cancelledCtx)` | `AgreementRequirementFor(db, order)`（含 cancelled context 变体） | `docs/evidence/3481/R3-shadowing-failclosed.txt` | exit 0；含 `R3_FALLBACK_APPLICABLE=1`、`R3_FALLBACK_SCOPE_ALL=1`、`R3_NO_APPLICABLE_NOT_REQUIRED=1`、`R3_FAIL_CLOSED_ERROR=1`、`R3_DONE=1`；末行 `RESULT: PASS` | 先选最高版本再判豁免（旧逻辑）→ ①/② 返回 `not_required`（回退 token 失配）；吞掉 DB 错误 → fail-closed token 失配 |
| R4 编译与 #3428 回归 | fix commit 源码；`SetupTestDB(t)`；既有 #3428 五组用例 | `cd backend && go build ./...` + `cd backend && go test ./handlers -run '^TestAgreement3428' -count=1 -v`（包装于 runner） | `docs/evidence/3481/R4-regression.txt` | exit 0；含 `R4_BUILD_EXIT=0`、`R4_EXISTING_3428_EXIT=0`、`R4_DONE=1`；末行 `RESULT: PASS` | 编译失败或破坏 #3428 上传/审核/鉴权/队列任一用例 → 编译/回归 token 失配且末行 `RESULT: FAIL` |
| R5 文档 | 修后 `docs/spec/api/api.md` §6.18 bullet | 静态断言（runner 内 `grep -Fq`） | `docs/evidence/3481/R5-docs.txt` | exit 0；含 `R5_SELECTION_ORDER_DOC=1`、`R5_SHADOW_RULE_DOC=1`、`R5_DONE=1`；末行 `RESULT: PASS` | 删除新口径或只保留旧 `version DESC` → 对应文档 token 失配 |
| R6 可证伪 | 备份 `backend/handlers/agreement.go` → `sed` 单点 `return aTier`→`return bTier`（命中数断言=1）→ 跑 `^TestAgreement3481TierPriority$` → 恢复（sha256 比对）→ 再跑 | 同一生产函数 + 定向用例 | `docs/evidence/3481/R6-mutation.txt` | exit 0；含 `R6_MUTATION_APPLIED=1`、`R6_RED=1`、`R6_RESTORED=1`、`R6_GREEN=1`、`R6_DONE=1`；末行 `RESULT: PASS` | 注错后仍绿（断言不可证伪，红侧 token 失配）；恢复 sha256 不一致（恢复 token 失配） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3481.sh r1` | `docs/evidence/3481/R1-tier-priority.txt` | exit 0 且含 `R1_TIER_SELECTED=1` `R1_ALL_V2_IGNORED=1` `R1_REQUIRED=1` `R1_DONE=1` 且末行 `RESULT: PASS` | 4 个 token 全为期望值 | 按 `version DESC` 选 `all` v2 → 档位模板不被选中（两 token 失配） | dev |
| R2 | `bash scripts/verify-3481.sh r2` | `docs/evidence/3481/R2-tie-determinism.txt` | exit 0 且含 `R2_ORDER_INDEPENDENT=1` `R2_REPEAT_STABLE=1` `R2_DONE=1` 且末行 `RESULT: PASS` | 3 个 token 全为期望值 | 平局按 DB 返回顺序 → 反序插入或重复调用返回 `all`（对应 token 失配） | dev |
| R3 | `bash scripts/verify-3481.sh r3` | `docs/evidence/3481/R3-shadowing-failclosed.txt` | exit 0 且含 `R3_FALLBACK_APPLICABLE=1` `R3_FALLBACK_SCOPE_ALL=1` `R3_NO_APPLICABLE_NOT_REQUIRED=1` `R3_FAIL_CLOSED_ERROR=1` `R3_DONE=1` 且末行 `RESULT: PASS` | 5 个 token 全为期望值 | 最高版本不适用时不回退 → 仍返回 `not_required`（回退 token 失配）；DB 错误被吞 → fail-closed token 失配 | dev |
| R4 | `bash scripts/verify-3481.sh r4` | `docs/evidence/3481/R4-regression.txt` | exit 0 且含 `R4_BUILD_EXIT=0` `R4_EXISTING_3428_EXIT=0` `R4_DONE=1` 且末行 `RESULT: PASS` | 3 个 token 全为期望值 | 编译失败或 #3428 既有定向用例失败 → 编译/回归 token 失配且末行 `RESULT: FAIL` | dev |
| R5 | `bash scripts/verify-3481.sh r5` | `docs/evidence/3481/R5-docs.txt` | exit 0 且含 `R5_SELECTION_ORDER_DOC=1` `R5_SHADOW_RULE_DOC=1` `R5_DONE=1` 且末行 `RESULT: PASS`；`evidence_type: static` | 3 个 token 全为期望值 | 文档缺新选择顺序或缺不遮蔽规则 → 对应文档 token 失配 | dev |
| R6 | `bash scripts/verify-3481.sh r6` | `docs/evidence/3481/R6-mutation.txt` | exit 0 且含 `R6_MUTATION_APPLIED=1` `R6_RED=1` `R6_RESTORED=1` `R6_GREEN=1` `R6_DONE=1` 且末行 `RESULT: PASS` | 5 个 token 全为期望值 | 注错后 R1 用例仍绿（红侧 token 失配）；恢复 sha256 不一致（恢复 token 失配） | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | unit | PG 测试库 + `AgreementRequirementFor` 生产函数直调（档位优先） |
| R2 | unit | PG 测试库 + 反序插入 + 重复调用稳定性 |
| R3 | unit | PG 测试库 + 不遮蔽三态 + cancelled context fail-closed |
| R4 | build | `go build ./...` + 既有 `TestAgreement3428` 定向回归 |
| R5 | static | `docs/spec/api/api.md` 静态短语断言（非 UI 行） |
| R6 | unit | 单点注错红绿（mutation） |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3481`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3481` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：首次 `r1 → r2 → r3 → r4 → r5 → r6`，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：R1 只证明档位优先；R2 只证明同版本平局确定性；R3 只证明不遮蔽 + 无适用 + fail-closed；R4 只证明编译与 #3428 回归；R5 只证明文档静态口径；R6 只证明断言可证伪；不得用其中一行替代另一行。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 P5 基线/批次 gate 承担）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3481/R1-tier-priority.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/R2-tie-determinism.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/R3-shadowing-failclosed.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/R4-regression.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/R5-docs.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/R6-mutation.txt | # build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false |
| docs/evidence/3481/pre-ready-3481.json | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3481/evidence.json`：`schema_version=1`、`issue=3481`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷点：`backend/handlers/agreement.go:92-118` 的 `AgreementRequirementFor`（`git show origin/develop:backend/handlers/agreement.go` 实测，`Order("version DESC").First(&template)`，选中后调用 `agreementAppliesToOrder`）。
  2. 模型/约束：`backend/models/agreement.go:45-66`（`AgreementTemplate` 字段 `ScopeValue`/`Version`/`EnabledAt`/`ID`）；`backend/database/migrations/20261213001_order_agreements.up.sql:30-36`（`uq_agreement_templates_scope_version` + `uq_agreement_templates_single_enabled` 部分唯一索引）。
  3. 存量豁免口径：#3428 D4 / `docs/spec/api/api.md:4250`（`enabled_at` 为空视为要求；`order.created_at >= enabled_at` 视为要求；否则不要求），由既有 `agreementAppliesToOrder` 唯一实现。
  4. 消费方：#3427（Accepted Plan D17 引用 `AgreementRequirementFor`，尚未实现/合入）、#3429（`status:holdon`，未签门禁消费同一共享判定）。本单只改共享函数，不在消费方复制查询。
  5. 文档插入点：`docs/spec/api/api.md:4250` §6.18「是否要求协议」bullet（当前无 `version DESC` 登记）；#3427 的 §6.19 尚未合入。
  6. 测试基线：`backend/handlers/testfixtures/db.go:298-340`（`SetupTestDB(t)`，PG 隔离，`allTables` 已含 `AgreementTemplate`/`OrderAgreement`/`AgreementReviewLog`）；既有定向用例 `backend/handlers/agreement_3428_test.go`（`TestAgreement3428Upload`/`Idempotent`/`Review`/`Authz`/`Queue`）。
  7. 证据契约：`### Evidence Contract` 的 token 是本单唯一 token 源；runner 必须 `source scripts/verify-lib.sh` 且以 `verify_lib_finish 3481` 收尾。
- **差异核对**：#3427 计划 D17 记载的口径是「按 `version DESC` 选取」并标注排序确定性改进见 #3481；本单落地后 `docs/spec/api/api.md` §6.18 以新顺序为权威，消费方实现须以本单函数返回值为准（#3427 冻结计划不在本单修改）。
- **端点核对**：本单不新增/修改任何 HTTP 路由或请求响应结构（无端点变更）；计划文本不引用未注册端点。
- **损坏输入拒绝规则（R1–R6 必须覆盖）**
  1. 订单 `status` 不在 `{reserved, paid, pending_shipment}` → 返回 `(nil,false,nil)`（既有前置不变）；
  2. `db == nil` / `order == nil` / `order.ID == ""` → 返回 `(nil,false,nil)`；
  3. 只有不适用模板（`enabled_at` 晚于订单）→ 必须返回 `(nil,false,nil)`，不得返回不适用模板；
  4. DB 查询错误（cancelled context）→ 必须返回非 nil error，不得当 `not_required`；
  5. 订单 `deposit_tier` 为空 → `values` 只含 `all`，不得命中档位模板；
  6. 比较器同键时不得依赖 slice/DB 顺序 → `id ASC` 兜底；
  7. 测试夹具只能经 `SetupTestDB(t)`，不得自建连接/局部 DDL/TRUNCATE（`check-test-fixtures.sh` 约束）。
- **工具盲区**
  1. `go test` 定向用例在 PG 测试库执行；analyze 阶段不运行构建/测试（light-heavy 边界），运行时证据由 work 阶段 heavy worker 产生；
  2. Go 侧排序不依赖 PostgreSQL 的 `NULLS LAST` 方言，单元测试直接覆盖 `EnabledAt=nil` 与 nil/非 nil 比较路径（如需覆盖 nil 在 R3 可加断言；本单 R1–R3 已覆盖适用性过滤与排序键）；
  3. `R5` 是静态文档断言，不证明运行时行为（运行时排序由 R1–R3 覆盖）；
  4. `R6` 的注错是单点文本替换（`return aTier`→`return bTier`），只证伪档位优先分支；其余分支由 R1–R3 正向断言覆盖；
  5. `select-checks.sh --tags "bug,code:go" --files <Files>` 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`；`WARN:CHECK_CAP` 丢弃的其余模块未读取（见 D6）。

## Decision Lock

| # | 决策 | 依据 / 责任 |
|---|------|-------------|
| D1 | **选择顺序锁定**：`档位优先（scope_value == order.deposit_tier）` → `enabled_at DESC NULLS LAST` → `version DESC` → `id ASC`；仅对 `agreementAppliesToOrder` 为真的候选排序 | architect 锁定：Issue「要求」第 1 条 + 确定行兜底；与 #3427 D17 的 `version DESC` 旧口径差异以本单为准（本单为 `target_semantics`） |
| D2 | **签名与 fail-closed 不变**：`AgreementRequirementFor(db, order) (*AgreementTemplate, bool, error)` 签名/返回语义保持；DB 错误经 `error` 返回，`ErrRecordNotFound` 仍视为无模板；`AgreementStatusFor` 等调用方零改动 | architect 锁定：Issue「要求」第 3 条；R3 fail-closed 断言 |
| D3 | **实现层选择 Go 侧过滤 + `sort.SliceStable`**（不使用 SQL `Order` 绑定参数/`NULLS LAST` 方言）：同时满足不遮蔽候选与确定性排序，避免 GORM 多参数 `Order` 与测试库差异 | architect 锁定：单一判定、跨方言确定 |
| D4 | **`Base` 单点修复**：修改只在 `backend/handlers/agreement.go` 的共享函数与新增未导出 helper；#3427/#3429 继续调用，不复制第二套查询 | architect 锁定：#3428 计划 D4；Issue「要求」第 3 条 |
| D5 | **文档口径**：更新 `docs/spec/api/api.md` §6.18 共享判定 bullet 为新选择顺序 + 不遮蔽规则（当前 #3427 未合入、api.md 无 `version DESC` 登记；但 §6.18 是共享判定权威口径，必须与实现同步）；不改 #3427 冻结计划 | architect 锁定：Issue「验收」文档同步条 + Core Update |
| D6 | **Check index 诊断登记**：selector 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`；`WARN:CHECK_CAP` 丢弃模块未读取（不静默忽略）；`frontend-diag` 不适用（无前端 JS 运行时错误/诊断日志需求）；`enum-validation` 不新增枚举字符串（复用 `AgreementScopeTypeDepositTier`/`AgreementScopeValueAll` 既有常量） | checks selector 唯一权威 + #346 |
| D7 | **证据生成两遍**：`verify_lib_finish` 每次对账全部 6 行，首遍必有部分行 FAIL（预期）；以第二遍（产物齐备、树干净）为验收值；产物先落 `tmp/` 再 `cp` 避免 tracked 截断致 `dirty=true` | #3423/#3428 D10 同口径 |
| D8 | **不跑全量套件**：本单只跑 R1–R6 行级命令；全量 `go test ./...` 由 P5 基线/批次 gate 承担；R4 的 `go build ./...` 与 `-run '^TestAgreement3428'` 为允许的编译/定向命令 | #2651 吞吐规则 |
| D9 | **权威口径**：`target_semantics` = D1 确定性选择顺序 + 不遮蔽；`historical_baseline` = 修前 `Order("version DESC")` 单选逻辑（仅用于负例说明与 R6 注错红绿） | 本计划锁定 |

### Out of Scope

- 不修改 `#3427`（模板管理/实例生成）、`#3429`（未签门禁）的任何代码或它们的冻结计划；不复制第二套模板选择查询。
- 不改 `backend/models/agreement.go`、迁移 `20261213001_order_agreements`、`backend/database/db.go`（无 schema/约束变化）。
- 不改 `backend/handlers/agreement.go` 的端点 handler 逻辑（上传/审核/状态/队列）、状态机、鉴权与私有存储。
- 不改既有 `backend/handlers/agreement_3428_test.go`（R4 回归面零改动）。
- 不改 `docs/spec/api/api.md` 其他章节或其它核心文档（`ui.md`/`cases/lease.md`/`features.md` 无相关变更）。
- 不改前端（PC/移动端/weapp）、不新增端点、不改 API 请求/响应字段、不改业务码。
- 不跑全量 `go test ./...` / `npm run build` / `pre-ready` 全量 gate（由 work 阶段按 P5/批次 gate 承担）。
- 不实现 `agreement_templates` 的管理端点（#3427）与门禁码 40330–40333（#3429）。

## Dependencies

无

### Files（变更文件清单）

- `backend/handlers/agreement.go`（修改 `AgreementRequirementFor` 选择逻辑 + 新增未导出 `selectAgreementTemplate` helper）
- `backend/handlers/agreement_3481_test.go`（新增：R1/R2/R3 场景 + fail-closed 定向用例）
- `scripts/verify-3481.sh`（新增：r1–r6 证据 runner，source `scripts/verify-lib.sh`，`verify_lib_finish 3481`）
- `docs/spec/api/api.md`（Core Update：§6.18 共享判定 bullet 登记选择顺序与不遮蔽规则）
- `docs/evidence/3481/plan.md`
- `docs/evidence/3481/R1-tier-priority.txt`
- `docs/evidence/3481/R2-tie-determinism.txt`
- `docs/evidence/3481/R3-shadowing-failclosed.txt`
- `docs/evidence/3481/R4-regression.txt`
- `docs/evidence/3481/R5-docs.txt`
- `docs/evidence/3481/R6-mutation.txt`
- `docs/evidence/3481/evidence.json`
- `docs/evidence/3481/work-summary.md`
- `docs/evidence/3481/changed-files.txt`
- `docs/evidence/3481/pre-ready-3481.json`

### Gate

- 行级：`bash scripts/verify-3481.sh r1` / `r2` / `r3` / `r4` / `r5` / `r6`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3481 --summary-file docs/evidence/3481/work-summary.md --changed-files docs/evidence/3481/changed-files.txt --evidence-file docs/evidence/3481/evidence.json --report docs/evidence/3481/pre-ready-3481.json`

### Workload

- Size: M
- Basis: 1 个产品源文件（`agreement.go` 选择逻辑与 helper）+ 1 个新增测试文件 + 1 个证据 runner + 1 份核心文档（api.md 一处 bullet）+ 6 条证据行；无 migration/API/前端/外部依赖，按 rubric（3–5 文件、2–4 证据行）取 M（6 条合同行略高于 4 行）；不拆分：代码、测试、回归与红绿证据构成同一缺陷闭环，拆分会导致无守卫覆盖
- Confidence: high（缺陷点、既有实现与测试夹具均已实测；三类场景可由 PG 夹具确定性复现；唯一非确定性源是 PG 平局返回顺序，已由 R2 反序插入 + 重复调用覆盖）

Model: DeepSeek V4.1 Flash 1214


