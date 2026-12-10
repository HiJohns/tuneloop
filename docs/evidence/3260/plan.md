## Accepted Plan (Rev 2)

Issue: #3260 — [Sub-task of #3256] sites.type 枚举规范化（direct/franchise/transit）+ 直营建店口径 + 合作店拒绝
Checks-Index: v1

> **Rev 2 变更（needMore 补计划，仅两处，实现面 D1–D9 不变）**
> - **Gap 1（Files 遗漏既有夹具）**：`### Files` 的「既有测试（夹具值收敛）」补 `backend/handlers/org_management_test.go`；`## 被翻转的既有断言` 增一行（`:90` 建店 body `"type": "standard"` → `"type": "direct"`，仍断言 `201/20000`）。本仓实测：handler 层建店 body 带 `type` 的既有用例只有两处（`iam_integration_test.go:141`、`org_management_test.go:90`），均已登记。
> - **Gap 2（R6 fixture 与期望值互斥）**：保留 G0-R6 的 6 行 fixture（`direct`×2、`直营店`、`空`、`partner`、`store`），按严格补集口径把 `INV_NON_ENUM_ROWS` 期望由 `2` 改为 **`4`**（`直营店`/空串 = 待归一 2；`partner`/`store` = 待裁决 2），并新增 D-14 固化该口径。

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:go,db-migration,api-contract,docs" --files "backend/handlers/site.go,backend/services/bulk_import_orgs.go,backend/handlers/bulk_import.go,backend/handlers/iam_proxy.go,backend/handlers/org_management_test.go,backend/database/migrations/20261209001_site_type_enum_3256.up.sql,docs/spec/api/api.md,scripts/site-type-inventory.sh,scripts/verify-3260.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（cap 后保留 5 个；baseline 三项齐全）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG db-migration` / `WARN:CHECK_UNKNOWN_TAG docs`：三个标签不在 `prompts/checks/index.tsv`，按 D-13 登记，不改变检查集。
> - `WARN:CHECK_CAP` 丢弃 `db-migration-check` / `enum-validation` / `migration-audit` 等模块：本单的迁移口径改由 §Input Truth + R5 的 scratch-schema 演练承担，不静默跳过（D-13）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `wc` 与代码阅读；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 创建入口无 `type` 校验，原样落库 | `backend/handlers/site.go:236`（`CreateSite`）、`backend/handlers/site.go:573`（`Type: req.Type`） | 请求结构体 `Type string` 在 `site.go:240`，无白名单 |
| 创建入口无 `owner_user_id` 字段 | `backend/handlers/site.go:240-256` | `owner_user_id` 在 `backend/` **零命中**（`grep -rn owner_user_id backend/` 无输出），文档已写该字段（`docs/spec/api/api.md:1712`） |
| 创建流程顺序（可插入点） | `site.go:270-275`（名称归一化 + 空名 400）→ `site.go:281-317`（商户锚解析）→ `site.go:373`（`iamReq`）→ `site.go:384` `CreateOrganizationWithToken` | 类型守卫插在 `site.go:279` 之后、任何 IAM 调用之前 |
| 编辑入口无条件覆盖 `type` | `backend/handlers/site.go:654`（`UpdateSite`）、`backend/handlers/site.go:815`（`"type": req.Type`） | 请求体不含 `type` 时写空串（缺陷）；`site` 已在 `site.go:700` 载入 |
| 批量导入是第二写入路径 | `backend/services/bulk_import_orgs.go:31`（`ImportOrganizationsCSV`）、`:43`（`Type` 解析）、`:191-193`（更新 map）、`:234`（新建字面量） | 两处都原样写 `org.Type` |
| 批量导入 `merchant` 特例 | `backend/services/bulk_import_orgs.go:50-57` | 非 namespace_admin 直接 400；namespace_admin 会把 `merchant` 写成 `sites.type` |
| 批量导入模板样例 | `backend/handlers/bulk_import.go:113-117` | 两行样例 `直营店` / `加盟店` |
| IAM 组织同步建站不写 `type` | `backend/handlers/iam_proxy.go:875-881` | `models.Site{...}` 无 `Type` → 落空串 |
| 迁移版本现状 | `backend/database/migrations/`（最大 `20261202001_iam_orphan_records`） | 新迁移须为 `20261209001` |
| 文档目标枚举 | `docs/spec/api/api.md:1710-1713`、`docs/spec/database/database.md:367`、`docs/spec/ui/ui.md:2716-2718` | database.md 与 ui.md 已与目标一致；只有 api.md §4.5.1 需增补临时口径 |
| 既有测试写入非法枚举 | `backend/handlers/iam_integration_test.go:141`（`store`）、`backend/handlers/org_management_test.go:90`（`standard`，断言在 `:97`） | 两处均断言 201 —— 需收敛夹具值（见「被翻转的既有断言」）；`grep -n '"type"' backend/handlers/*_test.go` 实测 handler 层建店 body 带 `type` 仅此两处 |
| 无 CHECK 约束的历史值来源 | `backend/handlers/testfixtures/seed.go:44`（`Type: "normal"`）、`backend/handlers/current_user_site_2449_test.go:46` 等 | DB 强约束会连带打破既有用例（D-6） |
| 前端仍给三种中文类型（本单不改） | `frontend-pc/src/pages/SiteManagement.jsx:534-536`、`SiteBulkImport.jsx:108` | 收敛在 #3261（已存在，`status:holdon`） |

## 变更设计

### D1 枚举常量与确定性纯函数（新增 `backend/services/site_type_3256.go`）

`handlers` 与 `services` 都要用同一口径，而 `services` 不能 import `handlers` → 常量与归一函数放在 `services`（`handlers` 已 import `services`）。

```go
const (
    SiteTypeDirect    = "direct"
    SiteTypeFranchise = "franchise"
    SiteTypeTransit   = "transit"
)

const (
    MsgSiteTypeDirectWithOwner = "直营店不允许指定负责人"
    MsgSiteTypeFranchiseClosed = "加盟店建店暂未开放（待 IAM 组织独立性模型就绪）"
    MsgSiteTypeUnsupported     = "不支持的网点类型"
    MsgSiteTypeImmutable       = "该网点类型不支持变更"
)

// 建店：raw 缺省/空白 → direct；"direct" → direct；"franchise" → 拒绝（MsgFranchiseClosed）；
// 其余（transit/partner/合作店/直营店/加盟店/任意值）→ 拒绝（MsgUnsupported）。
func NormalizeSiteTypeCreate(raw string) (typ string, rejectMsg string)

// 编辑：raw 缺省/空白 → 保留 current（write=false）；raw=="direct" 且 current ∈ {franchise,transit}
// → 拒绝（MsgImmutable）；raw=="direct" 其他情形 → write=true；其余取值 → 拒绝（MsgUnsupported）。
func NormalizeSiteTypeUpdate(raw, current string) (typ string, write bool, rejectMsg string)

// 批量导入：直营店/direct/空白 → direct；加盟店/franchise → 拒绝（MsgFranchiseClosed）；
// 其余 → 拒绝（MsgUnsupported）。
func NormalizeSiteTypeImport(raw string) (typ string, rejectReason string)
```

- 三者都是纯函数（无 DB / 无 IAM），由 `backend/services/site_type_3256_test.go` 表驱动覆盖（含大小写、空白、中文旧值）。
- 大小写严格小写（`Direct` → 拒绝），口径见 D-2。

### D2 `POST /api/merchant/sites` 接线（`backend/handlers/site.go`）

1. 请求结构体新增 `OwnerUserID string \`json:"owner_user_id"\``（`site.go:240-256`）。该字段**只**用于拒绝，不写入任何模型（加盟店建店属父单 #3256）。
2. 在名称归一化/空名守卫之后（`site.go:279`）、商户锚解析与 `CreateOrganizationWithToken`（`site.go:384`）之前插入：

```go
siteType, typeReject := services.NormalizeSiteTypeCreate(req.Type)
if typeReject != "" {
    c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": typeReject})
    return
}
if strings.TrimSpace(req.OwnerUserID) != "" {
    c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.MsgSiteTypeDirectWithOwner})
    return
}
```

3. 落库改用归一值：`site.go:573` 的 `Type: req.Type` → `Type: siteType`。
4. 拒绝路径不产生 IAM 调用、不写本地（保持 #2455/#2581「IAM 未放行即不写本地」）。
5. `manager_id`（网点负责人）语义不变：直营店仍允许指定负责人/管理员（D-1）。

### D3 `PUT /api/merchant/sites/:id` 接线（`backend/handlers/site.go`）

1. `site` 载入之后（`site.go:700` 后）、改名守卫与 IAM 调用之前插入：

```go
typeValue, writeType, typeReject := services.NormalizeSiteTypeUpdate(req.Type, site.Type)
if typeReject != "" {
    c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": typeReject})
    return
}
```

2. `updates` map（`site.go:810-817`）删除无条件的 `"type": req.Type`；改为仅在 `writeType && typeValue != site.Type` 时加入 `"type": typeValue`。
3. 缺省/空串 `type` → 不写 `type` 列，保留库中原值（修掉「不传即写空串」缺陷）。

### D4 批量导入归一（`backend/services/bulk_import_orgs.go`）

1. 行循环内、`org.Name == ""` 判定之后（`:117` 附近）加行级类型归一：`rowType, rejectReason := NormalizeSiteTypeImport(org.Type)`；`rejectReason != ""` → `result.Summary.Failed++` + `BulkImportDetail{Action:"failed", Reason: rejectReason}` + `continue`（不写库、不建 IAM 组织）。
2. 更新分支（`:191-193`）与新建分支（`:234`）改用 `rowType`。
3. 更新分支新增降级守卫：`existingSite.Type ∈ {franchise, transit}` 且 `rowType == direct` 且 `existingSite.Type != rowType` → 该行 `failed`，`Reason = MsgSiteTypeImmutable`（与 D3 同口径，禁止把加盟/中转站点改回直营）。
4. `allowMerchant` 早退（`:50-57`）保持原样（Out of Scope）；namespace_admin 的 `merchant` 行由「原样写入」改为行级 `failed`（D-11）。

### D5 IAM 组织同步（`backend/handlers/iam_proxy.go`）

新建本地站点的字面量（`:875-881`）补 `Type: services.SiteTypeDirect`；已有站点的更新分支不动。

### D6 迁移 `20261209001_site_type_enum_3256`

`backend/database/migrations/20261209001_site_type_enum_3256.up.sql`：

1. 归一：`type IS NULL` 或 `btrim(type)=''` 或 `type='直营店'` → `direct`；`type='加盟店'` → `franchise`；`direct`/`franchise`/`transit` 保持不变。
2. fail-fast：归一后仍不属于 `{direct,franchise,transit}` 的行**全部**聚合进一条 `RAISE EXCEPTION`，消息含行数 `n=` 与每行 `id/tenant_id/name/type`（`string_agg ... ORDER BY id`），禁止静默归类。
3. 幂等：重复执行无副作用（只做等值 UPDATE + 只读校验）。
4. **不加 CHECK 约束**（D-6）。
5. down：`direct → 直营店`、`franchise → 加盟店`、`transit` 不变；头注声明 down 有损（空串 / NULL 与 `直营店` 的原始差异不可恢复）。

数据迁移无 schema 变更 → **不登记** `backend/database/db.go` 的 `defaultMigrationArtifacts`（D-7）。

### D7 只读清点脚本（新增 `scripts/site-type-inventory.sh`）

仿 `scripts/site-name-duplicates.sh` 的只读口径：`--report`（连库只读）、`--fixture <tsv>`（可测、不触库）、`--dsn`；输出 `INV_*` 机器可判定 token 与非枚举值明细，`READONLY=1` / `DB_WRITES=0` / `RESULT: OK`；无 `--apply`，不提供写模式。

### D8 证据 runner（新增 `scripts/verify-3260.sh`）

子命令 `r1`–`r7` + `selfcheck`；`source scripts/verify-lib.sh`；每行首行 `verify_lib_provenance`、末行 `verify_lib_finish`（#3046 对账）；后端用例经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包命令本身）；只用 `go test <pkg> -run <regex>` 定向用例（P20 全量边界）。

### D9 文档（Core Update）

`docs/spec/api/api.md` §4.5.1（`:1710-1713` 的注）后追加 `> **注（#3256 / #3260）**`：`type` 白名单 = `direct`（缺省）；`franchise` 在建店流程开放前返回 `400/40002`；`transit`/`partner`/中文旧值/其他 → `400/40002`；`owner_user_id` 在本端点当前一律 `400/40002`（直营店不允许指定负责人）；编辑端点缺省 `type` 保留原值；临时口径引用父单 #3256 与 `HiJohns/beaconiam#509`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 建店枚举白名单与拒绝（缺省/空串 → `direct`；`direct`+`owner_user_id` → 400；`franchise` → 400；`transit`/`partner`/中文旧值/未知 → 400），拒绝路径 0 IAM 调用、0 本地行 | `backend/handlers/site.go`、`backend/services/site_type_3256.go` | `POST /api/merchant/sites`；`bash scripts/verify-3260.sh r1` | 6 种 `type` 取值 × 带/不带 `owner_user_id`；fake IAM 计数 | linux（一次性测试库） | `CREATE_DEFAULT_TYPE_DIRECT=1`、`CREATE_DEFAULT_IAM_ORGS=1`、`CREATE_OWNER_REJECT_STATUS=400`、`CREATE_OWNER_REJECT_CODE=40002`、`CREATE_OWNER_REJECT_MSG_OK=1`、`CREATE_OWNER_REJECT_IAM=0`、`CREATE_OWNER_REJECT_ROWS=0`、`CREATE_FRANCHISE_REJECT_STATUS=400`、`CREATE_FRANCHISE_REJECT_IAM=0`、`CREATE_UNSUPPORTED_REJECT_CASES=5`、`CREATE_UNSUPPORTED_REJECT_IAM=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R1-create.txt` |
| R2 编辑保留原值 + 白名单 + 禁止降级（缺省/空串 → 不写 `type`；显式 `direct` → 200；`partner`/`franchise`/`transit`/中文 → 400；存量 `franchise`/`transit` → `direct` 拒绝） | `backend/handlers/site.go`、`backend/services/site_type_3256.go` | `PUT /api/merchant/sites/:id`；`bash scripts/verify-3260.sh r2` | 缺省 / 空串 / 显式 `direct` / 4 类非法值 / 存量 `franchise`、`transit` | linux（一次性测试库） | `UPDATE_OMIT_TYPE_KEPT=1`、`UPDATE_EMPTY_TYPE_KEPT=1`、`UPDATE_EXPLICIT_DIRECT_STATUS=200`、`UPDATE_REJECT_CASES=4`、`UPDATE_REJECT_STATUS=400`、`UPDATE_REJECT_CODE=40002`、`UPDATE_TRANSIT_NO_DOWNGRADE=400`、`UPDATE_TYPE_UNCHANGED=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R2-update.txt` |
| R3 批量导入归一 + 行级拒绝 + 禁止降级 + 模板样例只示范直营店 | `backend/services/bulk_import_orgs.go`、`backend/handlers/bulk_import.go` | `POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`；`bash scripts/verify-3260.sh r3` | CSV 行：`直营店`/`direct`/空 / `加盟店`/`合作店`/`partner`/`transit` / 存量 `franchise` 行 | linux（一次性测试库） | `IMPORT_ACCEPT_ROWS=3`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`IMPORT_REJECT_ROWS=4`、`IMPORT_REJECT_DB_ROWS=0`、`IMPORT_REJECT_REASON_OK=1`、`IMPORT_NO_DOWNGRADE_FAILED=1`、`TEMPLATE_TYPE_DIRECT_ONLY=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R3-import.txt` |
| R4 IAM 组织同步新建站点写 `direct` | `backend/handlers/iam_proxy.go` | `POST /api/iam/organizations/sync`；`bash scripts/verify-3260.sh r4` | IAM 返回 1 条商户子组织、本地无对应站点 | linux（一次性测试库） | `SYNC_SITE_TYPE_DIRECT=1`、`SYNC_SITE_ROWS=1`、`SYNC_EMPTY_TYPE_ROWS=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R4-iam-sync.txt` |
| R5 迁移 `20261209001`：up 归一 5 类、未知值 fail-fast 且原子、幂等、down 可回、无 CHECK 约束 | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql`、`backend/database/migrations/20261209001_site_type_enum_3256.down.sql` | `bash scripts/verify-3260.sh r5`（scratch schema） | fixture 6 行：`''`/NULL、`直营店`、`加盟店`、`transit`、`direct`、`franchise`；未知值 `partner` | linux（一次性测试库 scratch schema） | `MIG_NORMALIZED_EMPTY=1`、`MIG_NORMALIZED_ZH_DIRECT=1`、`MIG_NORMALIZED_ZH_FRANCHISE=1`、`MIG_KEPT_TRANSIT=1`、`MIG_KEPT_DIRECT=1`、`MIG_KEPT_FRANCHISE=1`、`MIG_IDEMPOTENT_OK=1`、`MIG_UNKNOWN_FAILED=1`、`MIG_UNKNOWN_LISTED_ID=1`、`MIG_UNKNOWN_ATOMIC_ROWS=5`、`MIG_DOWN_OK=1`、`MIG_NO_CHECK_CONSTRAINT=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R5-migration.txt` |
| R6 只读清点脚本报出非枚举值（上线前核对口径） | `scripts/site-type-inventory.sh` | `bash scripts/verify-3260.sh r6`（fixture 模式，不触库） | fixture 6 行含 4 行非枚举值（`直营店`/空串 = 待归一 2；`partner`/`store` = 待裁决 2） | linux | `INV_ROWS_TOTAL=6`、`INV_ENUM_DIRECT=2`、`INV_NON_ENUM_ROWS=4`、`INV_NON_ENUM_LISTED_ID=1`、`INV_READONLY_MODE=1`、`INV_DB_WRITES=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R6-inventory.txt` |
| R7 文档与实现一致（白名单、加盟店暂未开放、引用父单与上游设计单） | `docs/spec/api/api.md` | `bash scripts/verify-3260.sh r7` | 仓库静态文本 | linux | `DOC_WHITELIST_DIRECT=1`、`DOC_FRANCHISE_CLOSED=1`、`DOC_UNSUPPORTED_VALUES=1`、`DOC_REFS_PARENT=1`、`DOC_REFS_BEACONIAM=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R7-docs.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 目标枚举契约 | Issue #3260 正文规则 1 + `docs/spec/database/database.md:367` | `direct/franchise/transit`；`partner` 预留不支持 |
| 建店/编辑/导入三处写入点 | `backend/handlers/site.go:573`、`:815`、`backend/services/bulk_import_orgs.go:191`/`:234` | 全仓 `grep -rn '"type":'` 只命中这 3 个生产写入点（其余为无关实体） |
| 第四处写入点 | `backend/handlers/iam_proxy.go:875-881` | 建站字面量缺 `Type` |
| 端点登记（api-endpoint-check） | `bash scripts/api-endpoint-check.sh --extract` | `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`、`POST /api/iam/organizations/sync` 均存在；网点列表端点只有 `GET /api/common/sites`（无 `merchant/sites` 的 GET 变体），因此读回一律查库，不新增端点 |
| 迁移链现状 | `backend/database/migrations/`（`ls` 最大 `20261202001`） | 新版本号 `20261209001` 连续、无冲突 |
| 模板库重放 | `backend/handlers/main_test.go:169-200`、`backend/handlers/testfixtures/migration_source.go:224-300` | TestMain 在**空** `sites` 上重放迁移链（shim 支持 `DO $$ ... $$`，`20261123002` 为先例）→ 本迁移在模板构建时恒为无操作，不会因 seed 的 `normal` 值失败 |
| 存量历史值 | `backend/handlers/testfixtures/seed.go:44`（`normal`）、`transit_site_admin_test.go:184`（`store`） | 仅测试夹具写入；生产/预生产现状由 R6 只读清单核对 |
| api.md 现状 | `docs/spec/api/api.md:1710-1713` | 现文写「`direct` 与 `franchise` 均支持」，与本单实现矛盾 → 必须同批修改（D9） |
| database.md / ui.md | `docs/spec/database/database.md:367`、`docs/spec/ui/ui.md:2716-2718` | 已与目标一致，本单不改（避免无意义 diff） |

**差异核对与损坏输入拒绝**

- `owner_user_id` 在文档中存在、在代码中零命中：本单只做「拒绝」，不复用 `manager_id`（D-1）。
- `docs/spec/api/api.md` 建店 body 样例写 `manager_user_id`，而代码读 `manager_id`（历史漂移）：**本单不修**，已在 Out of Scope 记录，避免夹带契约变更。
- 前端提交 `type: values.type || ''`（`SiteManagement.jsx:256`）→ 空串必须等价缺省（D-3），否则 PC 编辑首轮即 400。
- 迁移遇未知值时整批拒绝并列出 id；不得用 `CASE WHEN ... ELSE 'direct'` 静默归类。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `wc`；未运行 `go`、`make`、全量 pre-ready。
- `plan-lint.sh` / `contract-tokens.sh` 在 accept 前本地跑通；`api-endpoint-check.sh --extract` 已核对全部端点。
- 证据脚本采用 #3046 runner 契约（token 只来自本合同表），实现前先跑 `bash scripts/contract-tokens.sh --plan docs/evidence/3260/plan.md --checklist` 照抄 token。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 `owner_user_id` 语义 | 本单只新增该请求字段用于**拒绝**；网点负责人仍是 `manager_id`，直营店允许 `manager_id`（零成员也可） | architect | 本计划 accept | 复用 `manager_id` 当 owner → 建店拒绝面错位，R1 判红 |
| D-2 类型取值大小写与中文 | 严格小写 `direct`/`franchise`/`transit`；建店时 `加盟店` 落 `MsgSiteTypeUnsupported`（只有字面量 `franchise` 走「暂未开放」消息） | architect | 本计划 accept | 大小写宽松 → `Direct` 静默通过，矩阵缺行 |
| D-3 编辑空串语义 | `type: ""` 等价「缺省」→ 保留库中原值 | architect | 本计划 accept | 空串视为显式值 → PC 编辑必 400（前端当前发空串） |
| D-4 存量 `franchise`/`transit` 不可降级 | 显式 `direct` + 存量 ∈ {franchise,transit} → `400/40002` `该网点类型不支持变更` | architect | 本计划 accept | 允许降级 → 与父单 #3256 类型变更范围冲突 |
| D-5 导入不降级 | 导入行 `direct` 命中存量 `franchise`/`transit` → 该行 `failed`，不写库 | architect | 本计划 accept | 静默改写 → 与 D-4 双口径 |
| D-6 不加 CHECK 约束 | 迁移只归一数据；DB 强约束会打破 `seed.go:44` 的 `normal` 等既有夹具 | architect | 本计划 accept | 加 CHECK → 既有用例整批红，且历史写入路径未知 |
| D-7 迁移工件登记 | 数据迁移无表/列变更 → 不登记 `defaultMigrationArtifacts` | architect | 本计划 accept | 登记无对应工件 → 启动校验 FATAL |
| D-8 迁移测试隔离 | scratch schema + `SITE_TYPE_MIG_STRICT=1`（未设时显式 Skip，证据 runner 恒设 STRICT，禁止 skip 出绿证） | architect | 本计划 accept | 在共享库跑 → 夹具 `normal`/`store` 使 up 恒失败 |
| D-9 过渡期前端兼容 | 已迁移 `direct` 站点的 PC 编辑正常；`franchise`/`transit` 站点编辑会 `400/40002`，由 #3261 收敛（该子单已存在，无需新建） | architect | 本计划 accept | 静默放行中文值 → 与本单白名单矛盾 |
| D-10 语义权威 | `target_semantics`：本单矩阵以 Issue 目标规则为准，「当前实现」仅作现状描述 | architect | 本计划 accept | 混用历史基线 → `E_SEMANTICS_AUTHORITY` |
| D-11 导入 `merchant` 行 | namespace_admin 的 `merchant` 行由「原样写入 `sites.type`」改为行级 `failed`；`allowMerchant` 早退分支不动 | architect | 本计划 accept | 保留写入 → 继续产生非枚举值，迁移上线即 fail-fast |
| D-12 不再拆分 | 单条枚举契约横跨 3 处写入路径 + 迁移；拆分会在中间态产生非法写入 | architect | 本计划 accept | 拆分 → 两次合并之间 `sites.type` 契约不成立 |
| D-13 检查器未知标签/cap | `status:todo` / `db-migration` / `docs` 未登记 → 按 WARN 记录；被 cap 丢弃的迁移类模块由 §Input Truth + R5 手工覆盖 | architect | 本计划 accept | 静默忽略 → 检查集不透明 |
| D-14 只读清点非枚举口径（Rev 2 新增） | `INV_NON_ENUM_ROWS` = `sites.type` 对 `{direct,franchise,transit}` 的**严格补集**：`直营店`/空串（迁移将归一）与 `partner`/`store`（需 Owner 裁决）**一律计入**；G0-R6 fixture 6 行 → 期望 `4`（`INV_ENUM_DIRECT=2`、`INV_ROWS_TOTAL=6`） | architect | 本计划 accept | 为凑 `=2` 把 `直营店`/空串排除出非枚举 → 上线前清单漏报待归一存量；把 `partner`/`store` 归入 `direct` → 清单掩盖待裁决值 |

## Out of Scope

- 加盟店建店（IAM 独立组织 `parent_id=null` + OWNER 绑定 + `org_link` + 商户可见性扩展）→ 父单 #3256，外部依赖 `HiJohns/beaconiam#509`。
- OWNER 改删守卫与网点级转让 → #3255。
- 合作店纳入体系（无政策）。
- PC 前端（类型下拉 / 中文标签 / 批量导入提示 / `SiteBulkImport.jsx:108` 文案）→ #3261（已存在，`status:holdon`）。
- 中转网点管理端点语义（`backend/handlers/transit_site_admin.go` 只读引用，不改）。
- `docs/spec/api/api.md` 建店 body 样例的 `manager_user_id` ↔ `manager_id` 历史漂移（另立 Issue，本单不夹带）。
- 全量 `go test ./...`（子任务边界，由批次 gate 承担；本单只用 `-run` 定向用例）。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | `seedMerchantForSiteCreate2479` 建的商户 org + `postCreateSite2479` 6 组 body；fake IAM 计数 | `POST /api/merchant/sites`（`bash scripts/verify-3260.sh r1`） | `docs/evidence/3260/R1-create.txt` | 11 个 `CREATE_*` token 取期望值；`RESULT: PASS`；provenance 首行 | 去掉白名单 → `CREATE_UNSUPPORTED_REJECT_CASES` 变 0；把守卫移到 IAM 之后 → `CREATE_OWNER_REJECT_IAM=1` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | `seedSite2457` 的 direct/franchise/transit 三站点 + `putSite2457` body 变体 | `PUT /api/merchant/sites/:id`（`bash scripts/verify-3260.sh r2`） | `docs/evidence/3260/R2-update.txt` | 8 个 `UPDATE_*` token 取期望值；`RESULT: PASS` | 保留 `"type": req.Type` 无条件写入 → `UPDATE_OMIT_TYPE_KEPT=0`；放行降级 → `UPDATE_TRANSIT_NO_DOWNGRADE=200` | 同上 |
| G0-R3 | 单份 CSV：`直营店`/`direct`/空 / `加盟店`/`合作店`/`partner`/`transit` + 存量 `franchise` 同名行；模板下载端点 | `POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`（`bash scripts/verify-3260.sh r3`） | `docs/evidence/3260/R3-import.txt` | 7 个 `IMPORT_*`/`TEMPLATE_*` token；库里 `direct` 行数 = 3、被拒行 0 行 | 恢复 `"type": org.Type` 原样写入 → `IMPORT_ACCEPT_TYPES_DIRECT<3`；模板恢复 `加盟店` 样例 → `TEMPLATE_TYPE_DIRECT_ONLY=0` | 同上 |
| G0-R4 | fake IAM 返回商户 org + 1 条子组织；本地 `sites` 无对应 `org_id` | `POST /api/iam/organizations/sync`（`bash scripts/verify-3260.sh r4`） | `docs/evidence/3260/R4-iam-sync.txt` | 3 个 `SYNC_*` token；新建行 `type='direct'` | 回退 `Type` 字段缺失 → `SYNC_EMPTY_TYPE_ROWS=1` | 同上 |
| G0-R5 | scratch schema 内最小 `sites(id, tenant_id, name, type)` + 6 行 fixture（`''`、NULL、`直营店`、`加盟店`、`transit`、`partner`） | `bash scripts/verify-3260.sh r5` | `docs/evidence/3260/R5-migration.txt` | 12 个 `MIG_*` token；up 后枚举值唯一；down 后回中文值；`pg_constraint` 无 `sites.type` CHECK | 去掉 fail-fast → `MIG_UNKNOWN_FAILED=0`；down 漏映射 → `MIG_DOWN_OK=0` | 同上 |
| G0-R6 | `--fixture` TSV 6 行（`direct`×2、`直营店`、`空`、`partner`、`store`） | `bash scripts/site-type-inventory.sh --report --fixture <tsv>`（经 `bash scripts/verify-3260.sh r6`） | `docs/evidence/3260/R6-inventory.txt` | 6 个 `INV_*` token；非枚举 4 行（`直营店`/空串 = 待归一 2；`partner`/`store` = 待裁决 2）逐行列出；`INV_ENUM_DIRECT=2` | 把 `partner`/`store` 归入 `direct`（或从非枚举口径里剔除 `直营店`/空串）→ `INV_NON_ENUM_ROWS` 4→2 | 同上 |
| G0-R7 | 当前 HEAD 的 `docs/spec/api/api.md` | `bash scripts/verify-3260.sh r7` | `docs/evidence/3260/R7-docs.txt` | 5 个 `DOC_*` token；白名单/暂未开放/引用三段同时命中 | 删除「暂未开放」段 → `DOC_FRANCHISE_CLOSED=0` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3260.sh r1 > docs/evidence/3260/R1-create.txt 2>&1` | `docs/evidence/3260/R1-create.txt` | exit 0；首行 provenance；`CREATE_DEFAULT_TYPE_DIRECT=1`、`CREATE_DEFAULT_IAM_ORGS=1`、`CREATE_OWNER_REJECT_STATUS=400`、`CREATE_OWNER_REJECT_CODE=40002`、`CREATE_OWNER_REJECT_MSG_OK=1`、`CREATE_OWNER_REJECT_IAM=0`、`CREATE_OWNER_REJECT_ROWS=0`、`CREATE_FRANCHISE_REJECT_STATUS=400`、`CREATE_FRANCHISE_REJECT_IAM=0`、`CREATE_UNSUPPORTED_REJECT_CASES=5`、`CREATE_UNSUPPORTED_REJECT_IAM=0`；末行 `RESULT: PASS` | 上述 11 个 token 取所列值 | 去掉建店白名单 → `CREATE_UNSUPPORTED_REJECT_CASES=0`；守卫移到 `CreateOrganization` 之后 → `CREATE_OWNER_REJECT_IAM=1` | dev |
| R2 | `bash scripts/verify-3260.sh r2 > docs/evidence/3260/R2-update.txt 2>&1` | `docs/evidence/3260/R2-update.txt` | exit 0；首行 provenance；`UPDATE_OMIT_TYPE_KEPT=1`、`UPDATE_EMPTY_TYPE_KEPT=1`、`UPDATE_EXPLICIT_DIRECT_STATUS=200`、`UPDATE_REJECT_CASES=4`、`UPDATE_REJECT_STATUS=400`、`UPDATE_REJECT_CODE=40002`、`UPDATE_TRANSIT_NO_DOWNGRADE=400`、`UPDATE_TYPE_UNCHANGED=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 恢复无条件 `"type": req.Type` → `UPDATE_OMIT_TYPE_KEPT=0`；放行降级 → `UPDATE_TRANSIT_NO_DOWNGRADE=200` | dev |
| R3 | `bash scripts/verify-3260.sh r3 > docs/evidence/3260/R3-import.txt 2>&1` | `docs/evidence/3260/R3-import.txt` | exit 0；首行 provenance；`IMPORT_ACCEPT_ROWS=3`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`IMPORT_REJECT_ROWS=4`、`IMPORT_REJECT_DB_ROWS=0`、`IMPORT_REJECT_REASON_OK=1`、`IMPORT_NO_DOWNGRADE_FAILED=1`、`TEMPLATE_TYPE_DIRECT_ONLY=1`；末行 `RESULT: PASS` | 上述 7 个 token 取所列值 | 恢复原样写入 `org.Type` → `IMPORT_ACCEPT_TYPES_DIRECT=0`；模板恢复 `加盟店` 样例 → `TEMPLATE_TYPE_DIRECT_ONLY=0` | dev |
| R4 | `bash scripts/verify-3260.sh r4 > docs/evidence/3260/R4-iam-sync.txt 2>&1` | `docs/evidence/3260/R4-iam-sync.txt` | exit 0；首行 provenance；`SYNC_SITE_TYPE_DIRECT=1`、`SYNC_SITE_ROWS=1`、`SYNC_EMPTY_TYPE_ROWS=0`；末行 `RESULT: PASS` | 上述 3 个 token 取所列值 | 回退 `Type` 字段 → `SYNC_EMPTY_TYPE_ROWS=1` | dev |
| R5 | `bash scripts/verify-3260.sh r5 > docs/evidence/3260/R5-migration.txt 2>&1` | `docs/evidence/3260/R5-migration.txt` | exit 0；首行 provenance；`MIG_NORMALIZED_EMPTY=1`、`MIG_NORMALIZED_ZH_DIRECT=1`、`MIG_NORMALIZED_ZH_FRANCHISE=1`、`MIG_KEPT_TRANSIT=1`、`MIG_KEPT_DIRECT=1`、`MIG_KEPT_FRANCHISE=1`、`MIG_IDEMPOTENT_OK=1`、`MIG_UNKNOWN_FAILED=1`、`MIG_UNKNOWN_LISTED_ID=1`、`MIG_UNKNOWN_ATOMIC_ROWS=5`、`MIG_DOWN_OK=1`、`MIG_NO_CHECK_CONSTRAINT=0`；末行 `RESULT: PASS` | 上述 12 个 token 取所列值 | 去掉 fail-fast → `MIG_UNKNOWN_FAILED=0`；down 漏 `franchise` 映射 → `MIG_DOWN_OK=0` | dev |
| R6 | `bash scripts/verify-3260.sh r6 > docs/evidence/3260/R6-inventory.txt 2>&1` | `docs/evidence/3260/R6-inventory.txt` | exit 0；首行 provenance；`INV_ROWS_TOTAL=6`、`INV_ENUM_DIRECT=2`、`INV_NON_ENUM_ROWS=4`、`INV_NON_ENUM_LISTED_ID=1`、`INV_READONLY_MODE=1`、`INV_DB_WRITES=0`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 把 `partner`/`store` 归入 `direct` → `INV_NON_ENUM_ROWS` 4→2；把 `直营店`/空串排除出非枚举口径 → 同样 `=2` | dev |
| R7 | `bash scripts/verify-3260.sh r7 > docs/evidence/3260/R7-docs.txt 2>&1` | `docs/evidence/3260/R7-docs.txt` | exit 0；首行 provenance；`DOC_WHITELIST_DIRECT=1`、`DOC_FRANCHISE_CLOSED=1`、`DOC_UNSUPPORTED_VALUES=1`、`DOC_REFS_PARENT=1`、`DOC_REFS_BEACONIAM=1`；末行 `RESULT: PASS` | 上述 5 个 token 取所列值 | 删除「暂未开放」段 → `DOC_FRANCHISE_CLOSED=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3260/R1-create.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R2-update.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R3-import.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R4-iam-sync.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R5-migration.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R6-inventory.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R7-docs.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更，强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/iam_integration_test.go:141` | 建店 body `"type": "store"` 且断言 `201/20000` | body 改 `"type": "direct"`（仍断言 `201/20000`） | `store` 不再是合法枚举；该用例目的是 IAM 集成，不是类型语义，故收敛夹具值而非改成 400 |
| `backend/handlers/org_management_test.go:90`（断言在 `:97`） | 建店 body `"type": "standard"` 且断言 `201` | body 改 `"type": "direct"`（仍断言 `201`） | 同上一行：`standard` 不再是合法枚举（规则 2 白名单只有 `direct`）；该用例验证「建店 → 加成员 → 列成员」链路，与类型语义无关，故收敛夹具值而非改成 400 |
| `backend/handlers/site.go:815`（生产断言，非测试） | `updates["type"]` 无条件写入 `req.Type` | 仅在显式且值变化时写入 | 「不传即写空串」是缺陷本身（D-3） |

其余既有用例（`site_create_*`、`site_update_iam_first_2457`、`site_name_unique_2455`、`site_name_2477` 等）建店/编辑 body **不传 `type`**（实测 `grep -n '"type"' backend/handlers/*_test.go` 只命中上述两处建店 body，其余命中属 `pay/calculate` 的 `type:rent`、`wx-accounts` 的 `type:org`），在「缺省 `direct` / 保留原值」语义下不受影响，保持不动。

## Dependencies

none

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（§4.5.1，L1710-1713） | 注写「`type` 取值收敛为 `direct` 与 `franchise`；`partner` 暂不支持」，未说明加盟店建店尚未开放 | 追加 `> **注（#3256 / #3260）**`：本端点 `type` 白名单 = `direct`（缺省为空串/未传）；`franchise` 在建店流程开放前返回 `400/40002`（`加盟店建店暂未开放（待 IAM 组织独立性模型就绪）`）；`transit`/`partner`/`直营店`/`加盟店`/其他 → `400/40002`（`不支持的网点类型`）；`owner_user_id` 在本端点一律 `400/40002`；编辑端点缺省 `type` 保留原值、只接受显式 `direct`、存量 `franchise`/`transit` 不可降级；标注临时口径引用父单 #3256 与 `HiJohns/beaconiam#509` | 文档不得与实现矛盾；父单在 `HiJohns/beaconiam#509` 就绪后翻转该行 |

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 枚举契约（新增） | `backend/services/site_type_3256.go` |
| 建店/编辑接线 | `backend/handlers/site.go` |
| 批量导入归一 | `backend/services/bulk_import_orgs.go` |
| 导入模板样例 | `backend/handlers/bulk_import.go` |
| IAM 同步建站 | `backend/handlers/iam_proxy.go` |
| 迁移 up | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` |
| 迁移 down | `backend/database/migrations/20261209001_site_type_enum_3256.down.sql` |
| 只读清点脚本（新增） | `scripts/site-type-inventory.sh` |
| 证据 runner（新增） | `scripts/verify-3260.sh` |
| 新增测试 | `backend/services/site_type_3256_test.go`、`backend/handlers/site_type_create_3260_test.go`、`backend/handlers/site_type_update_3260_test.go`、`backend/handlers/site_bulk_import_type_3260_test.go`、`backend/handlers/iam_sync_site_type_3260_test.go`、`backend/database/site_type_enum_3256_test.go` |
| 既有测试（夹具值收敛） | `backend/handlers/iam_integration_test.go`、`backend/handlers/org_management_test.go` |
| 文档 | `docs/spec/api/api.md` |
| 计划 | `docs/evidence/3260/plan.md` |
| 证据 | `docs/evidence/3260/R1-create.txt`、`docs/evidence/3260/R2-update.txt`、`docs/evidence/3260/R3-import.txt`、`docs/evidence/3260/R4-iam-sync.txt`、`docs/evidence/3260/R5-migration.txt`、`docs/evidence/3260/R6-inventory.txt`、`docs/evidence/3260/R7-docs.txt` |
| 证据元数据 | `docs/evidence/3260/evidence.json` |
| gate 报告 | `docs/evidence/3260/pre-ready-3260.json` |

### Workload

- Size: L
- Basis: 3 处生产写入路径 + 1 处 IAM 同步 + up/down 迁移 + 只读脚本 + 6 个测试文件 + 7 条证据行；含迁移与 API 契约，故 L。Rev 2 增补 1 处既有夹具收敛（`org_management_test.go`）与 R6 非枚举口径（D-14），不改实现面，Size 维持 L
- Confidence: high

### Gate Scope

- 本单只跑 `go build ./...` + `-run` 定向用例（P20 边界）；全量 `go test ./...` 由批次 gate 承担（父单 #3256 的 develop 波次），本计划不引用未生成的批次产物。

*Model: deepseek/deepseek-flash*


