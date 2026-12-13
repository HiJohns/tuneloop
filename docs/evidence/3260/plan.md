## Accepted Plan (Rev 3)

Issue: #3260 — [Sub-task of #3256] sites.type 枚举规范化（direct/franchise/transit）+ 直营建店口径 + 合作店拒绝
Checks-Index: v1

> **Rev 3 变更（Round 1 审计 REJECT 后的 needMore 补计划；实现面 D1–D9 语义不变，新增 D10–D12）**
> - **缺口 1（审计 Bug 1，High）**：新增 **D10** 修 `backend/services/iam_bootstrap.go:310` 的启动期 IAM 同步建站字面量（补 `Type: SiteTypeDirect`），并新增 **R8** 证据行（`docs/evidence/3260/R8-bootstrap-sync.txt`，token `BOOTSTRAP_SITE_ROWS=1` / `BOOTSTRAP_SITE_TYPE_DIRECT=1` / `BOOTSTRAP_EMPTY_TYPE_ROWS=0` / `BOOTSTRAP_MERCHANT_ROWS=1`）、新测试 `backend/services/iam_bootstrap_site_type_3260_test.go`；`### Files` 同步登记。采纳 Plan Gap 给出的「R4 扩容 **或** 新增 R8」中的**后者**：R1–R7 artifact 已通过 Round 1 证据四步审计，扩 R4 会作废其 provenance 而不增加证明力。
> - **缺口 2（审计 Bug 2，Low）**：新增 **D11**（导入 dry-run 与实跑同结论：把降级判定前移为单一判定点），**R3** 增 `IMPORT_DRYRUN_DOWNGRADE_FAILED=1` / `IMPORT_DRYRUN_MATCHES_RUN=1` 两个 token，`## 被翻转的既有断言` 增一行。缺口 5（dry-run 口径由谁承担）随此关闭。
> - **缺口 3（写入点清单口径）**：`## 现状核对` / `## Input Truth` 的写入点清单从 `grep -rn '"type":'`（只匹配 JSON 字面量）改为 `models.Site{` + `Type:` + `"type"` **三口径合并**，补登 `backend/services/iam_bootstrap.go:310`、`backend/handlers/transit_site_admin.go:164`、`backend/scripts/init_test_data.go:37`、`backend/scripts/init_test_data.sql:9`，并逐行给出裁决（D-17）。dev 种子脚本裁决为 **in scope**（D-16 / D12 / R9）。
> - **缺口 4（建店侧过渡窗口）**：**D-9** 增补「PC 建店侧」过渡窗口与发布顺序约束——`#3261` 的 `Dependencies: #3260`，故不能「先发 #3261」，两者必须同批合并后再部署。
> - **缺口 5**：见缺口 2。
> - **新增 Decision Lock**：D-15（dry-run 同结论）、D-16（dev 种子 in scope）、D-17（写入点三口径盘点）。
> - Round 1 已判定的 D-1–D-14 与其证据（R1/R2/R3/R5/R6/R7）**全部保留有效**；本 Rev 只扩 R3 的 token 集与新增 R8/R9。

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:go,db-migration,api-contract,docs" --files "backend/handlers/site.go,backend/services/bulk_import_orgs.go,backend/services/iam_bootstrap.go,backend/handlers/bulk_import.go,backend/handlers/iam_proxy.go,backend/scripts/init_test_data.go,backend/database/migrations/20261209001_site_type_enum_3256.up.sql,docs/spec/api/api.md,scripts/site-type-inventory.sh,scripts/verify-3260.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（cap 后保留 5 个；baseline 三项齐全）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG db-migration` / `WARN:CHECK_UNKNOWN_TAG docs`：三个标签不在 `prompts/checks/index.tsv`，按 D-13 登记，不改变检查集。
> - `WARN:CHECK_CAP` 丢弃 `db-migration-check` / `enum-validation` / `migration-audit` 等模块：本单的迁移口径改由 §Input Truth + R5 的 scratch-schema 演练承担，不静默跳过（D-13）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `wc` 与代码阅读；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 创建入口无 `type` 校验，原样落库 | `backend/handlers/site.go:236`（`CreateSite`）、`backend/handlers/site.go:573`（`Type: req.Type`），Rev 2 已修（`:589` 现为 `Type: siteType`） | 请求结构体 `Type string` 在 `site.go:240`，无白名单 |
| 创建入口无 `owner_user_id` 字段 | `backend/handlers/site.go:240-256` | `owner_user_id` 在 `backend/` 零命中；Rev 2 已加该请求字段（只用于拒绝） |
| 创建流程顺序（可插入点） | `site.go:270-275`（名称归一化 + 空名 400）→ `site.go:281-317`（商户锚解析）→ `site.go:373`（`iamReq`）→ `site.go:384` `CreateOrganizationWithToken` | 类型守卫已落在 `site.go:283`（Rev 2），早于任何 IAM 调用 |
| 编辑入口无条件覆盖 `type` | `backend/handlers/site.go:654`（`UpdateSite`）、`:815`（原 `"type": req.Type`），Rev 2 已改为 `:856-858` 的条件写入 | 请求体不含 `type` 时曾写空串（缺陷），Rev 2 修复 |
| 批量导入是第二写入路径 | `backend/services/bulk_import_orgs.go:31`（`ImportOrganizationsCSV`）、`:43`（`Type` 解析）、更新 map（Rev 2 已改 `rowType`）、新建字面量（Rev 2 已改 `Type: rowType`） | 两处都已归一 |
| 批量导入 `merchant` 特例 | `backend/services/bulk_import_orgs.go:50-57` | 非 namespace_admin 直接 400（`allowMerchant` 早退，Out of Scope）；namespace_admin 的 `merchant` 行改行级 `failed`（D-11） |
| **导入 dry-run 早于降级守卫** | `backend/services/bulk_import_orgs.go:155`（`if dryRun { ... continue }`）vs `:204`（`SiteTypeImportDowngradeRejected`） | **Round 1 Bug 2**：预览报 `updated`、实跑报 `failed`；Rev 3 由 D11 收敛为单一判定点 |
| 批量导入模板样例 | `backend/handlers/bulk_import.go:113-117` | Rev 2 已只示范 `直营店` |
| IAM 端点同步建站不写 `type` | `backend/handlers/iam_proxy.go:874-882` | Rev 2 已补 `Type: services.SiteTypeDirect` |
| **启动期 IAM 同步建站不写 `type`** | `backend/services/iam_bootstrap.go:310-316`（`main.go:1291` → `iam_bootstrap.go:190` → `:310`） | **Round 1 Bug 1**：`models.Site{...}` 无 `Type`，每次启动写入 `type=''`；Rev 3 由 D10 修 |
| **dev 种子脚本不写 `type`** | `backend/scripts/init_test_data.go:37`（`//go:build ignore`）、`backend/scripts/init_test_data.sql:9`（`INSERT INTO sites (...)` 无 `type` 列） | 手工 dev 工具，不进 `go build ./...`；Rev 3 裁决 in scope（D-16 / D12 / R9） |
| 中转网点管理端点写 `transit` | `backend/handlers/transit_site_admin.go:164`（`Type: transitSiteType`） | 合法写入，Out of Scope（不改语义） |
| 迁移版本现状 | `backend/database/migrations/`（最大 `20261202001_iam_orphan_records`） | 新迁移 `20261209001` |
| 文档目标枚举 | `docs/spec/api/api.md:1710-1713`、`docs/spec/database/database.md:367`、`docs/spec/ui/ui.md:2716-2718` | database.md / ui.md 已与目标一致；只有 api.md §4.5.1 需增补临时口径 |
| 既有测试写入非法枚举 | `backend/handlers/iam_integration_test.go:141`（`store`）、`backend/handlers/org_management_test.go:90`（`standard`） | Rev 2 已收敛为 `direct`（见「被翻转的既有断言」） |
| 无 CHECK 约束的历史值来源 | `backend/handlers/testfixtures/seed.go:44`（`Type: "normal"`）等 | DB 强约束会连带打破既有用例（D-6） |
| 前端仍给三种中文类型（本单不改） | `frontend-pc/src/pages/SiteManagement.jsx:534-536`、`SiteBulkImport.jsx:108` | 收敛在 #3261（`status:accepted`，`Dependencies: #3260`，见 D-9） |

## 变更设计

### D1 枚举常量与确定性纯函数（`backend/services/site_type_3256.go`，Rev 2 已落地）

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

func NormalizeSiteTypeCreate(raw string) (typ string, rejectMsg string)
func NormalizeSiteTypeUpdate(raw, current string) (typ string, write bool, rejectMsg string)
func NormalizeSiteTypeImport(raw string) (typ string, rejectMsg string)
func SiteTypeImportDowngradeRejected(current, next string) bool
```

- 纯函数（无 DB / 无 IAM），由 `backend/services/site_type_3256_test.go` 表驱动覆盖；取值严格小写（D-2）。

### D2 `POST /api/merchant/sites` 接线（`backend/handlers/site.go`，Rev 2 已落地）

1. 请求结构体新增 `OwnerUserID string \`json:"owner_user_id"\``；只用于拒绝，不写入任何模型（D-1）。
2. 守卫位置：名称归一化之后（`site.go:283`）、商户锚解析与 `CreateOrganizationWithToken`（`site.go:405`）之前；`type` 拒绝 → `400/40002`，`owner_user_id` 非空 → `400/40002`（`MsgSiteTypeDirectWithOwner`）。
3. 落库用归一值 `Type: siteType`；拒绝路径 0 IAM 调用、0 本地写入（#2455/#2581）。
4. `manager_id`（网点负责人）语义不变：直营店仍允许指定负责人/管理员。

### D3 `PUT /api/merchant/sites/:id` 接线（`backend/handlers/site.go`，Rev 2 已落地）

1. `site` 载入后、改名守卫与 IAM 调用之前调用 `NormalizeSiteTypeUpdate(req.Type, site.Type)`；拒绝 → `400/40002`。
2. `updates` map 删除无条件 `"type"`；仅 `writeType && typeValue != site.Type` 时写入。
3. 缺省/空串 `type` → 不写 `type` 列，保留库中原值（D-3）。

### D4 批量导入归一（`backend/services/bulk_import_orgs.go`，Rev 2 已落地）

1. 行循环内、空名判定之后做 `rowType, rejectReason := NormalizeSiteTypeImport(org.Type)`；拒绝 → `Summary.Failed++` + `Action:"failed"` + 该理由，不写库、不建 IAM 组织。
2. 更新分支与新建分支改用 `rowType`。
3. 更新分支禁止把存量 `franchise`/`transit` 降级为 `direct`（`MsgSiteTypeImmutable`，D-5）。
4. `allowMerchant` 早退保持原样；namespace_admin 的 `merchant` 行改行级 `failed`（D-11）。

### D5 IAM 端点同步（`backend/handlers/iam_proxy.go`，Rev 2 已落地）

新建本地站点字面量（`:874-882`）补 `Type: services.SiteTypeDirect`；已有站点的更新分支不动。

### D6 迁移 `20261209001_site_type_enum_3256`（Rev 2 已落地）

1. up：`NULL` / `btrim(type)=''` / `直营店` → `direct`；`加盟店` → `franchise`；`direct`/`franchise`/`transit` 不变。
2. fail-fast：归一后仍非枚举的行**全部**聚合进一条 `RAISE EXCEPTION`，消息含行数 `n=` 与每行 `id/tenant_id/name/type`（`string_agg ... ORDER BY id`）。
3. 幂等；**不加 CHECK 约束**（D-6）；down：`direct → 直营店`、`franchise → 加盟店`、`transit` 不变，头注声明 down 有损。
4. 数据迁移无表/列变更 → 不登记 `defaultMigrationArtifacts`（D-7）。

### D7 只读清点脚本（`scripts/site-type-inventory.sh`，Rev 2 已落地）

`--report`（连库只读）/ `--fixture <tsv>`（不触库）/ `--dsn`；输出 `INV_*` token 与非枚举明细；`READONLY=1` / `DB_WRITES=0`；无 `--apply`。

### D8 证据 runner（`scripts/verify-3260.sh`，Rev 2 已落地；Rev 3 扩 r8/r9）

子命令 `r1`–`r9` + `selfcheck`；`source scripts/verify-lib.sh`；每行首行 `verify_lib_provenance`、末行 `verify_lib_finish`（#3046 对账）；后端命令经 `~/.config/opencode/scripts/heavy-run.sh`；只用 `go test <pkg> -run <regex>` 定向用例（P20 边界）。

### D9 文档（Core Update，Rev 2 已落地）

`docs/spec/api/api.md` §4.5.1 追加 `> **注（#3256 / #3260）**`：`type` 白名单 = `direct`（缺省）；`franchise` 在开放前 `400/40002`；`transit`/`partner`/中文旧值/其他 → `400/40002`；`owner_user_id` 当前一律 `400/40002`；编辑缺省 `type` 保留原值、只接受显式 `direct`、存量 `franchise`/`transit` 不可降级；引用父单 #3256 与 `HiJohns/beaconiam#509`。

### D10 启动期 IAM 同步建站（`backend/services/iam_bootstrap.go`，Rev 3 新增）

1. `syncIAMOrganizations` 的站点字面量（`site := models.Site{...}`，Rev 2 时位于 `:310-316`）补 `Type: SiteTypeDirect`（同包常量，注释引用 #3260）。更新分支（`parent_id` 回填）不动。
2. 新增回归用例 `backend/services/iam_bootstrap_site_type_3260_test.go`（同包 → 可调未导出的 `syncIAMOrganizations`）：
   - fake IAM（`httptest`，beaconiam 侧接口，不属 tuneloop 路由表）至少实现 `IAMClient` 依赖的四个调用：服务凭据换 token（`GetClientToken`）、按名称解析 namespace（`getNamespaceID`，返回 `{"id":"ns-3260"}`）、组织列表（`ListOrganizations`，返回 1 个顶层商户 org + 1 条 `parent_id` 指向它的子组织）、用户列表（`ListUsers`，返回空列表）；`services.SetIAMInternalURLForTesting(srv.URL)` + `t.Cleanup` 复位；`t.Setenv("IAM_NAMESPACE", ...)` / `t.Setenv("IAM_SECRET", ...)`。
   - DB：复用同包 `ensureServiceTestDB2949(t)`（Postgres 一次性库）。**不用 sqlite**：`models.Site.ID` 带 `default:gen_random_uuid()`，sqlite 不接受该默认值。
   - 断言（按本轮唯一 `org_id` 统计）：`BOOTSTRAP_SITE_ROWS=1`、`BOOTSTRAP_SITE_TYPE_DIRECT=1`、`BOOTSTRAP_EMPTY_TYPE_ROWS=0`；`BOOTSTRAP_MERCHANT_ROWS=1`（顶层 org → merchant，证明同步真的执行，避免 fake 未命中时全 0 假绿）。
   - 可重复：org 名/ID 每轮唯一（`uuid.NewString()`），查询一律按 `org_id` 限定；`t.Cleanup` 删除本轮插入的 `sites`/`merchants`/`tenants`。
3. `scripts/verify-3260.sh` 增 `r8`：`cd backend && heavy go test ./services -run '^TestSyncIAMOrganizations_SiteType_3260$' -count=1 -v`，token 前缀 `BOOTSTRAP_`。

### D11 导入 dry-run 与实跑同结论（`backend/services/bulk_import_orgs.go`，Rev 3 新增）

1. 把 `SiteTypeImportDowngradeRejected(existingSite.Type, rowType)` 判定从更新分支（Rev 2 时 `:204` 附近）**前移**到 `existingSite` 解析之后、`if dryRun` 分支之前，成为**单一判定点**（dry-run 与实跑共用）。
2. 判定命中：`Summary.Failed++` + `BulkImportDetail{Action:"failed", Reason: MsgSiteTypeImmutable}` + `continue`；更新分支删除重复判定。
3. `TestSiteTypeBulkImport_3260` 增 dry-run 段：同一份 CSV 先 `dryRun=true` 再 `dryRun=false`，输出 `IMPORT_DRYRUN_DOWNGRADE_FAILED=1`（预览中「存量加盟」行为 `failed` + `MsgSiteTypeImmutable`）与 `IMPORT_DRYRUN_MATCHES_RUN=1`（两次的 `Key → Action` 集合完全一致）。
4. 边界：topology 校验在 dry-run 下的历史差异（`resolveParent` 依赖执行期状态）**不在本单范围**；fixture 内不含 topology 冲突行，故整表比较成立。

### D12 dev 种子脚本（`backend/scripts/init_test_data.go` / `init_test_data.sql`，Rev 3 新增）

1. `createTestData` 的 `models.Site{...}`（`:37`）补 `Type: services.SiteTypeDirect`（新增 import `tuneloop-backend/services`），注释引用 #3260。
2. `init_test_data.sql` 的 `INSERT INTO sites (...)` 列清单补 `type`，值 `'direct'`，注释引用 #3260。
3. 两文件都是 dev 手工工具（Go 文件带 `//go:build ignore`，不进 `go build ./...`），因此 R9 用组合取证：
   - `cd backend && go build -o /dev/null ./scripts/init_test_data.go`（显式列文件时 build 约束被忽略）exit 0 → `SEED_GO_COMPILES=1`；
   - `grep -q 'SiteTypeDirect' backend/scripts/init_test_data.go` → `SEED_GO_TYPE_DIRECT=1`；
   - `sed -n '/INSERT INTO sites/,/)/p' backend/scripts/init_test_data.sql` 含 `type` 列且含 `'direct'` → `SEED_SQL_TYPE_DIRECT=1`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 建店枚举白名单与拒绝（缺省/空串 → `direct`；`direct`+`owner_user_id` → 400；`franchise` → 400；`transit`/`partner`/中文旧值/未知 → 400），拒绝路径 0 IAM 调用、0 本地行 | `backend/handlers/site.go`、`backend/services/site_type_3256.go` | `POST /api/merchant/sites`；`bash scripts/verify-3260.sh r1` | 6 种 `type` 取值 × 带/不带 `owner_user_id`；fake IAM 计数 | linux（一次性测试库） | `CREATE_DEFAULT_TYPE_DIRECT=1`、`CREATE_DEFAULT_IAM_ORGS=1`、`CREATE_OWNER_REJECT_STATUS=400`、`CREATE_OWNER_REJECT_CODE=40002`、`CREATE_OWNER_REJECT_MSG_OK=1`、`CREATE_OWNER_REJECT_IAM=0`、`CREATE_OWNER_REJECT_ROWS=0`、`CREATE_FRANCHISE_REJECT_STATUS=400`、`CREATE_FRANCHISE_REJECT_IAM=0`、`CREATE_UNSUPPORTED_REJECT_CASES=5`、`CREATE_UNSUPPORTED_REJECT_IAM=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R1-create.txt` |
| R2 编辑保留原值 + 白名单 + 禁止降级（缺省/空串 → 不写 `type`；显式 `direct` → 200；`partner`/`franchise`/`transit`/中文 → 400；存量 `franchise`/`transit` → `direct` 拒绝） | `backend/handlers/site.go`、`backend/services/site_type_3256.go` | `PUT /api/merchant/sites/:id`；`bash scripts/verify-3260.sh r2` | 缺省 / 空串 / 显式 `direct` / 4 类非法值 / 存量 `franchise`、`transit` | linux（一次性测试库） | `UPDATE_OMIT_TYPE_KEPT=1`、`UPDATE_EMPTY_TYPE_KEPT=1`、`UPDATE_EXPLICIT_DIRECT_STATUS=200`、`UPDATE_REJECT_CASES=4`、`UPDATE_REJECT_STATUS=400`、`UPDATE_REJECT_CODE=40002`、`UPDATE_TRANSIT_NO_DOWNGRADE=400`、`UPDATE_TYPE_UNCHANGED=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R2-update.txt` |
| R3 批量导入归一 + 行级拒绝 + 禁止降级 + dry-run 与实跑同结论 + 模板样例只示范直营店 | `backend/services/bulk_import_orgs.go`、`backend/handlers/bulk_import.go` | `POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`；`bash scripts/verify-3260.sh r3` | CSV 行：`直营店`/`direct`/空 / `加盟店`/`合作店`/`partner`/`transit` / 存量 `franchise` 行；同一 CSV 的 dry-run 与实跑两遍 | linux（一次性测试库） | `IMPORT_ACCEPT_ROWS=3`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`IMPORT_REJECT_ROWS=4`、`IMPORT_REJECT_DB_ROWS=0`、`IMPORT_REJECT_REASON_OK=1`、`IMPORT_NO_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_MATCHES_RUN=1`、`TEMPLATE_TYPE_DIRECT_ONLY=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R3-import.txt` |
| R4 IAM 端点同步新建站点写 `direct`（`POST /api/iam/organizations/sync` 路径） | `backend/handlers/iam_proxy.go` | `POST /api/iam/organizations/sync`；`bash scripts/verify-3260.sh r4` | IAM 返回 1 条商户子组织、本地无对应站点 | linux（一次性测试库） | `SYNC_SITE_TYPE_DIRECT=1`、`SYNC_SITE_ROWS=1`、`SYNC_EMPTY_TYPE_ROWS=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R4-iam-sync.txt` |
| R5 迁移 `20261209001`：up 归一 5 类、未知值 fail-fast 且原子、幂等、down 可回、无 CHECK 约束 | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql`、`backend/database/migrations/20261209001_site_type_enum_3256.down.sql` | `bash scripts/verify-3260.sh r5`（scratch schema） | fixture 6 行：`''`/NULL、`直营店`、`加盟店`、`transit`、`direct`、`franchise`；未知值 `partner` | linux（一次性测试库 scratch schema） | `MIG_NORMALIZED_EMPTY=1`、`MIG_NORMALIZED_ZH_DIRECT=1`、`MIG_NORMALIZED_ZH_FRANCHISE=1`、`MIG_KEPT_TRANSIT=1`、`MIG_KEPT_DIRECT=1`、`MIG_KEPT_FRANCHISE=1`、`MIG_IDEMPOTENT_OK=1`、`MIG_UNKNOWN_FAILED=1`、`MIG_UNKNOWN_LISTED_ID=1`、`MIG_UNKNOWN_ATOMIC_ROWS=5`、`MIG_DOWN_OK=1`、`MIG_NO_CHECK_CONSTRAINT=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R5-migration.txt` |
| R6 只读清点脚本报出非枚举值（上线前核对口径） | `scripts/site-type-inventory.sh` | `bash scripts/verify-3260.sh r6`（fixture 模式，不触库） | fixture 6 行含 4 行非枚举值（`直营店`/空串 = 待归一 2；`partner`/`store` = 待裁决 2） | linux | `INV_ROWS_TOTAL=6`、`INV_ENUM_DIRECT=2`、`INV_NON_ENUM_ROWS=4`、`INV_NON_ENUM_LISTED_ID=1`、`INV_READONLY_MODE=1`、`INV_DB_WRITES=0`，末行 `RESULT: PASS` | `docs/evidence/3260/R6-inventory.txt` |
| R7 文档与实现一致（白名单、加盟店暂未开放、引用父单与上游设计单） | `docs/spec/api/api.md` | `bash scripts/verify-3260.sh r7` | 仓库静态文本 | linux | `DOC_WHITELIST_DIRECT=1`、`DOC_FRANCHISE_CLOSED=1`、`DOC_UNSUPPORTED_VALUES=1`、`DOC_REFS_PARENT=1`、`DOC_REFS_BEACONIAM=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R7-docs.txt` |
| R8 启动期 IAM 组织同步建站写 `direct`（第二条 IAM 同步写入路径，审计 Bug 1） | `backend/services/iam_bootstrap.go` | `BootstrapIAM → syncIAMOrganizations`（`bash scripts/verify-3260.sh r8`） | fake IAM 返回 1 个商户 org + 1 条子组织；本地 `sites` 无该 org | linux（一次性测试库） | `BOOTSTRAP_SITE_ROWS=1`、`BOOTSTRAP_SITE_TYPE_DIRECT=1`、`BOOTSTRAP_EMPTY_TYPE_ROWS=0`、`BOOTSTRAP_MERCHANT_ROWS=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R8-bootstrap-sync.txt` |
| R9 dev 种子脚本写入 `direct`（`//go:build ignore` 的 Go 脚本 + 手工 SQL） | `backend/scripts/init_test_data.go`、`backend/scripts/init_test_data.sql` | `bash scripts/verify-3260.sh r9` | 仓库静态（两文件均不进 `go build ./...`） | linux | `SEED_GO_COMPILES=1`、`SEED_GO_TYPE_DIRECT=1`、`SEED_SQL_TYPE_DIRECT=1`，末行 `RESULT: PASS` | `docs/evidence/3260/R9-dev-seed.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 目标枚举契约 | Issue #3260 正文规则 1 + `docs/spec/database/database.md:367` | `direct/franchise/transit`；`partner` 预留不支持 |
| **写入点全景（三口径盘点，D-17）** | `grep -rn "models.Site{" backend/ --include=*.go \| grep -v _test.go` + `grep -rn "Type:" backend/ --include=*.go \| grep -v _test.go` + `grep -rn '"type"[[:space:]]*:' backend/ --include=*.go \| grep -v _test.go` + 迁移/种子 SQL | 旧口径 `"type":` 只匹配 JSON/更新 map，**漏掉 Go 结构体字段 `Type:`**（Round 1 Bug 1 根因）；已补全下方清单 |
| 端点登记（api-endpoint-check） | `bash scripts/api-endpoint-check.sh --extract` | `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`、`POST /api/iam/organizations/sync` 均存在；网点列表端点只有 `GET /api/common/sites`，读回一律查库 |
| 迁移链现状 | `backend/database/migrations/`（最大 `20261202001`） | 新版本号 `20261209001` 连续、无冲突 |
| 模板库重放 | `backend/handlers/main_test.go:169-200`、`backend/handlers/testfixtures/migration_source.go:224-300` | TestMain 在**空** `sites` 上重放迁移链（shim 支持 `DO $$ ... $$`）→ 本迁移在模板构建时恒为无操作 |
| 存量历史值 | `backend/handlers/testfixtures/seed.go:44`（`normal`）、`transit_site_admin_test.go:184`（`store`） | 仅测试夹具；生产/预生产现状由 R6 只读清单核对 |
| api.md 现状 | `docs/spec/api/api.md:1710-1713` | 现文写「`direct` 与 `franchise` 均支持」，与本单实现矛盾 → 同批修改（D9） |

**生产/开发写入点完整清单（逐行裁决，D-17）**

| 写入路径 | 位置 | 现状 | 裁决 |
|---|---|---|---|
| 建店 `POST /api/merchant/sites` | `backend/handlers/site.go:589` | `Type: siteType`（Rev 2） | 已满足（D2 / R1） |
| 编辑 `PUT /api/merchant/sites/:id` | `backend/handlers/site.go:856-858` | `writeType && typeValue != site.Type` 才写（Rev 2） | 已满足（D3 / R2） |
| 批量导入新建 | `backend/services/bulk_import_orgs.go`（`newSite := models.Site{...}`） | `Type: rowType`（Rev 2） | 已满足（D4 / R3） |
| 批量导入更新 | `backend/services/bulk_import_orgs.go`（`updates := map[string]interface{}{"type": ...}`） | `"type": rowType` + 降级守卫（Rev 3 前移为单一判定点） | 已满足（D4 / D11 / R3） |
| IAM 端点同步 `POST /api/iam/organizations/sync` | `backend/handlers/iam_proxy.go:874-882` | `Type: services.SiteTypeDirect`（Rev 2） | 已满足（D5 / R4） |
| **启动期 IAM 同步** | `backend/services/iam_bootstrap.go:310-316` | 无 `Type` → 落 `''` | **Rev 3 修（D10 / R8）** |
| dev 种子（Go） | `backend/scripts/init_test_data.go:37` | 无 `Type`（`//go:build ignore`） | **Rev 3 修（D12 / R9）** |
| dev 种子（SQL） | `backend/scripts/init_test_data.sql:9` | `INSERT INTO sites` 无 `type` 列 | **Rev 3 修（D12 / R9）** |
| 中转网点管理端点 | `backend/handlers/transit_site_admin.go:164` | `Type: transitSiteType` | 合法写入（Out of Scope，语义不改） |
| 测试夹具 | `backend/handlers/testfixtures/seed.go:44` | `Type: "normal"` | 不改（D-6 依据；仅测试） |
| 迁移回填 | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` | 归一 | 已满足（D6 / R5） |

**差异核对与损坏输入拒绝**

- `owner_user_id` 在文档中存在、在代码中零命中：本单只做「拒绝」，不复用 `manager_id`（D-1）。
- `docs/spec/api/api.md` 建店 body 样例写 `manager_user_id`，而代码读 `manager_id`（历史漂移）：**本单不修**，已在 Out of Scope 记录。
- 前端提交 `type: values.type || ''`（`SiteManagement.jsx:256`）→ 空串必须等价缺省（D-3），否则 PC 编辑首轮即 400。
- 迁移遇未知值时整批拒绝并列出 id；不得用 `CASE WHEN ... ELSE 'direct'` 静默归类。
- dev 种子脚本是**唯一**会绕开运行时归一产生空串的开发侧路径，故 Rev 3 一并在源头写默认值（D-16），而不是只靠清单事后发现。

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
| D-9 过渡期前端兼容（Rev 3 增补建店侧） | ① **编辑侧**：已迁移 `direct` 站点 PC 编辑正常；`franchise`/`transit` 站点编辑会 `400/40002`，由 #3261 收敛。② **建店侧（新增）**：PC `SiteManagement.jsx:534-536` 仍发中文值，本单合并后选「直营店」建店会 `400/40002`；#3261 的 `Dependencies: #3260` 决定**不能「先发 #3261」**，故二者必须在同一批次合入 `develop` 后再部署（发布顺序约束，登记为部署侧待办）。过渡窗口内 PC 建店不可用属**已知临时态**，不视为本单缺陷 | architect | 本计划 accept | 静默放行中文值 → 与本单白名单矛盾；不同批部署 → 预生产 PC 建店在窗口内不可用且无人知情 |
| D-10 语义权威 | `target_semantics`：本单矩阵以 Issue 目标规则为准，「当前实现」仅作现状描述 | architect | 本计划 accept | 混用历史基线 → `E_SEMANTICS_AUTHORITY` |
| D-11 导入 `merchant` 行 | namespace_admin 的 `merchant` 行由「原样写入 `sites.type`」改为行级 `failed`；`allowMerchant` 早退分支不动 | architect | 本计划 accept | 保留写入 → 继续产生非枚举值，迁移上线即 fail-fast |
| D-12 不再拆分 | 单条枚举契约横跨 4 处写入路径 + 1 处启动同步 + 迁移；拆分会在中间态产生非法写入 | architect | 本计划 accept | 拆分 → 两次合并之间 `sites.type` 契约不成立 |
| D-13 检查器未知标签/cap | `status:todo` / `db-migration` / `docs` 未登记 → 按 WARN 记录；被 cap 丢弃的迁移类模块由 §Input Truth + R5 手工覆盖 | architect | 本计划 accept | 静默忽略 → 检查集不透明 |
| D-14 只读清点非枚举口径（Rev 2） | `INV_NON_ENUM_ROWS` = `sites.type` 对 `{direct,franchise,transit}` 的**严格补集**：`直营店`/空串（迁移将归一）与 `partner`/`store`（需 Owner 裁决）**一律计入**；G0-R6 fixture 6 行 → 期望 `4` | architect | 本计划 accept | 为凑 `=2` 排除待归一值 → 上线前清单漏报；把待裁决值归入 `direct` → 掩盖风险 |
| D-15 导入 dry-run 与实跑同结论（Rev 3） | 类型降级判定是**单一判定点**，位于 `existingSite` 解析之后、`if dryRun` 之前；预览与实跑都输出 `failed` + `MsgSiteTypeImmutable`。topology 校验的 dry-run 历史差异**不在本单范围** | architect | 本计划 accept | 判定留在 dry-run 之后 → 预览报 `updated`、实跑报 `failed`（Round 1 Bug 2 复发） |
| D-16 dev 种子脚本 in scope（Rev 3） | `backend/scripts/init_test_data.go`（`//go:build ignore`，dev 建站写空串）与 `init_test_data.sql`（INSERT 无 `type` 列）改为写 `direct`；只改默认值，不改脚本用途与执行方式 | architect | 本计划 accept | 判 out of scope → dev 反复产生非枚举行，R6 清单每次都要人工裁决同一批值 |
| D-17 写入点清单口径（Rev 3） | `sites` 写入点以 `models.Site{` + `Type:` + `"type":` **三口径合并**盘点（`grep -rn "models.Site{"`、`grep -rn "Type:"`、`grep -rn '"type"[[:space:]]*:'`，均排除 `_test.go`，并补迁移/种子 SQL）；清单见 §Input Truth，每行必须带裁决（修 / 合法 / 仅测试）。新增写入点须同步该表 | architect | 本计划 accept | 沿用 `"type":` 单口径 → 漏 Go 结构体字段（Round 1 Bug 1 根因） |

## Out of Scope

- 加盟店建店（IAM 独立组织 `parent_id=null` + OWNER 绑定 + `org_link` + 商户可见性扩展）→ 父单 #3256，外部依赖 `HiJohns/beaconiam#509`。
- OWNER 改删守卫与网点级转让 → #3255。
- 合作店纳入体系（无政策）。
- PC 前端（类型下拉 / 中文标签 / 批量导入提示 / `SiteBulkImport.jsx:108` 文案）→ #3261（`status:accepted`，`Dependencies: #3260`）。
- 中转网点管理端点语义（`backend/handlers/transit_site_admin.go` 只读引用，不改）。
- `docs/spec/api/api.md` 建店 body 样例的 `manager_user_id` ↔ `manager_id` 历史漂移（另立 Issue，本单不夹带）。
- 导入 topology 校验在 dry-run 下的既有差异（D-15 只统一类型降级判定）。
- 全量 `go test ./...`（子任务边界，由批次 gate 承担；本单只用 `-run` 定向用例）。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | `seedMerchantForSiteCreate2479` 建的商户 org + `postCreateSite2479` 6 组 body；fake IAM 计数 | `POST /api/merchant/sites`（`bash scripts/verify-3260.sh r1`） | `docs/evidence/3260/R1-create.txt` | 11 个 `CREATE_*` token 取期望值；`RESULT: PASS`；provenance 首行 | 去掉白名单 → `CREATE_UNSUPPORTED_REJECT_CASES` 变 0；把守卫移到 IAM 之后 → `CREATE_OWNER_REJECT_IAM=1` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | `seedSite2457` 的 direct/franchise/transit 三站点 + `putSite2457` body 变体 | `PUT /api/merchant/sites/:id`（`bash scripts/verify-3260.sh r2`） | `docs/evidence/3260/R2-update.txt` | 8 个 `UPDATE_*` token 取期望值；`RESULT: PASS` | 保留 `"type": req.Type` 无条件写入 → `UPDATE_OMIT_TYPE_KEPT=0`；放行降级 → `UPDATE_TRANSIT_NO_DOWNGRADE=200` | 同上 |
| G0-R3 | 单份 CSV：`直营店`/`direct`/空 / `加盟店`/`合作店`/`partner`/`transit` + 存量 `franchise` 同名行；模板下载端点；同一 CSV 的 dry-run 与实跑两遍 | `POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`（`bash scripts/verify-3260.sh r3`） | `docs/evidence/3260/R3-import.txt` | 9 个 `IMPORT_*`/`TEMPLATE_*` token；库里 `direct` 行数 = 3、被拒行 0 行；dry-run 与实跑 `Key → Action` 集合一致 | 恢复 `"type": org.Type` 原样写入 → `IMPORT_ACCEPT_TYPES_DIRECT<3`；降级判定留在 dry-run 之后 → `IMPORT_DRYRUN_DOWNGRADE_FAILED=0`；模板恢复 `加盟店` 样例 → `TEMPLATE_TYPE_DIRECT_ONLY=0` | 同上 |
| G0-R4 | fake IAM 返回商户 org + 1 条子组织；本地 `sites` 无对应 `org_id` | `POST /api/iam/organizations/sync`（`bash scripts/verify-3260.sh r4`） | `docs/evidence/3260/R4-iam-sync.txt` | 3 个 `SYNC_*` token；新建行 `type='direct'` | 回退 `Type` 字段缺失 → `SYNC_EMPTY_TYPE_ROWS=1` | 同上 |
| G0-R5 | scratch schema 内最小 `sites(id, tenant_id, name, type)` + 6 行 fixture（`''`、NULL、`直营店`、`加盟店`、`transit`、`partner`） | `bash scripts/verify-3260.sh r5` | `docs/evidence/3260/R5-migration.txt` | 12 个 `MIG_*` token；up 后枚举值唯一；down 后回中文值；`pg_constraint` 无 `sites.type` CHECK | 去掉 fail-fast → `MIG_UNKNOWN_FAILED=0`；down 漏映射 → `MIG_DOWN_OK=0` | 同上 |
| G0-R6 | `--fixture` TSV 6 行（`direct`×2、`直营店`、`空`、`partner`、`store`） | `bash scripts/site-type-inventory.sh --report --fixture <tsv>`（经 `bash scripts/verify-3260.sh r6`） | `docs/evidence/3260/R6-inventory.txt` | 6 个 `INV_*` token；非枚举 4 行逐行列出；`INV_ENUM_DIRECT=2` | 把 `partner`/`store` 归入 `direct`（或剔除 `直营店`/空串）→ `INV_NON_ENUM_ROWS` 4→2 | 同上 |
| G0-R7 | 当前 HEAD 的 `docs/spec/api/api.md` | `bash scripts/verify-3260.sh r7` | `docs/evidence/3260/R7-docs.txt` | 5 个 `DOC_*` token；白名单/暂未开放/引用三段同时命中 | 删除「暂未开放」段 → `DOC_FRANCHISE_CLOSED=0` | 同上 |
| G0-R8 | fake IAM（beaconiam 侧，非 tuneloop 路由）：token 换取 + namespace 解析 + 组织列表（1 个顶层商户 org + 1 条子组织）+ 空用户列表；Postgres 一次性库（`ensureServiceTestDB2949`） | `syncIAMOrganizations`（`BootstrapIAM` 启动路径，`bash scripts/verify-3260.sh r8`） | `docs/evidence/3260/R8-bootstrap-sync.txt` | 4 个 `BOOTSTRAP_*` token；子组织站点 `type='direct'`、空 `type` 行 0；顶层 org 建出 merchant（证明同步执行） | 回退 `Type` 字段 → `BOOTSTRAP_EMPTY_TYPE_ROWS=1`、`BOOTSTRAP_SITE_TYPE_DIRECT=0` | 同上 |
| G0-R9 | `backend/scripts/init_test_data.go`（`//go:build ignore`）+ `init_test_data.sql` 源文本 | `bash scripts/verify-3260.sh r9` | `docs/evidence/3260/R9-dev-seed.txt` | 3 个 `SEED_*` token；显式文件编译 exit 0；Go 源含 `SiteTypeDirect`；SQL INSERT 列含 `type` 且值 `'direct'` | 回退 Go `Type` 字段 → `SEED_GO_TYPE_DIRECT=0`；回退 SQL 列 → `SEED_SQL_TYPE_DIRECT=0` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3260.sh r1 > docs/evidence/3260/R1-create.txt 2>&1` | `docs/evidence/3260/R1-create.txt` | exit 0；首行 provenance；`CREATE_DEFAULT_TYPE_DIRECT=1`、`CREATE_DEFAULT_IAM_ORGS=1`、`CREATE_OWNER_REJECT_STATUS=400`、`CREATE_OWNER_REJECT_CODE=40002`、`CREATE_OWNER_REJECT_MSG_OK=1`、`CREATE_OWNER_REJECT_IAM=0`、`CREATE_OWNER_REJECT_ROWS=0`、`CREATE_FRANCHISE_REJECT_STATUS=400`、`CREATE_FRANCHISE_REJECT_IAM=0`、`CREATE_UNSUPPORTED_REJECT_CASES=5`、`CREATE_UNSUPPORTED_REJECT_IAM=0`；末行 `RESULT: PASS` | 上述 11 个 token 取所列值 | 去掉建店白名单 → `CREATE_UNSUPPORTED_REJECT_CASES=0`；守卫移到 `CreateOrganization` 之后 → `CREATE_OWNER_REJECT_IAM=1` | dev |
| R2 | `bash scripts/verify-3260.sh r2 > docs/evidence/3260/R2-update.txt 2>&1` | `docs/evidence/3260/R2-update.txt` | exit 0；首行 provenance；`UPDATE_OMIT_TYPE_KEPT=1`、`UPDATE_EMPTY_TYPE_KEPT=1`、`UPDATE_EXPLICIT_DIRECT_STATUS=200`、`UPDATE_REJECT_CASES=4`、`UPDATE_REJECT_STATUS=400`、`UPDATE_REJECT_CODE=40002`、`UPDATE_TRANSIT_NO_DOWNGRADE=400`、`UPDATE_TYPE_UNCHANGED=1`；末行 `RESULT: PASS` | 上述 8 个 token 取所列值 | 恢复无条件 `"type": req.Type` → `UPDATE_OMIT_TYPE_KEPT=0`；放行降级 → `UPDATE_TRANSIT_NO_DOWNGRADE=200` | dev |
| R3 | `bash scripts/verify-3260.sh r3 > docs/evidence/3260/R3-import.txt 2>&1` | `docs/evidence/3260/R3-import.txt` | exit 0；首行 provenance；`IMPORT_ACCEPT_ROWS=3`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`IMPORT_REJECT_ROWS=4`、`IMPORT_REJECT_DB_ROWS=0`、`IMPORT_REJECT_REASON_OK=1`、`IMPORT_NO_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_MATCHES_RUN=1`、`TEMPLATE_TYPE_DIRECT_ONLY=1`；末行 `RESULT: PASS` | 上述 9 个 token 取所列值 | 恢复原样写入 `org.Type` → `IMPORT_ACCEPT_TYPES_DIRECT=0`；降级判定留在 dry-run 之后 → `IMPORT_DRYRUN_DOWNGRADE_FAILED=0`；模板恢复 `加盟店` 样例 → `TEMPLATE_TYPE_DIRECT_ONLY=0` | dev |
| R4 | `bash scripts/verify-3260.sh r4 > docs/evidence/3260/R4-iam-sync.txt 2>&1` | `docs/evidence/3260/R4-iam-sync.txt` | exit 0；首行 provenance；`SYNC_SITE_TYPE_DIRECT=1`、`SYNC_SITE_ROWS=1`、`SYNC_EMPTY_TYPE_ROWS=0`；末行 `RESULT: PASS` | 上述 3 个 token 取所列值 | 回退 `Type` 字段 → `SYNC_EMPTY_TYPE_ROWS=1` | dev |
| R5 | `bash scripts/verify-3260.sh r5 > docs/evidence/3260/R5-migration.txt 2>&1` | `docs/evidence/3260/R5-migration.txt` | exit 0；首行 provenance；`MIG_NORMALIZED_EMPTY=1`、`MIG_NORMALIZED_ZH_DIRECT=1`、`MIG_NORMALIZED_ZH_FRANCHISE=1`、`MIG_KEPT_TRANSIT=1`、`MIG_KEPT_DIRECT=1`、`MIG_KEPT_FRANCHISE=1`、`MIG_IDEMPOTENT_OK=1`、`MIG_UNKNOWN_FAILED=1`、`MIG_UNKNOWN_LISTED_ID=1`、`MIG_UNKNOWN_ATOMIC_ROWS=5`、`MIG_DOWN_OK=1`、`MIG_NO_CHECK_CONSTRAINT=0`；末行 `RESULT: PASS` | 上述 12 个 token 取所列值 | 去掉 fail-fast → `MIG_UNKNOWN_FAILED=0`；down 漏 `franchise` 映射 → `MIG_DOWN_OK=0` | dev |
| R6 | `bash scripts/verify-3260.sh r6 > docs/evidence/3260/R6-inventory.txt 2>&1` | `docs/evidence/3260/R6-inventory.txt` | exit 0；首行 provenance；`INV_ROWS_TOTAL=6`、`INV_ENUM_DIRECT=2`、`INV_NON_ENUM_ROWS=4`、`INV_NON_ENUM_LISTED_ID=1`、`INV_READONLY_MODE=1`、`INV_DB_WRITES=0`；末行 `RESULT: PASS` | 上述 6 个 token 取所列值 | 把 `partner`/`store` 归入 `direct` → `INV_NON_ENUM_ROWS` 4→2；把 `直营店`/空串排除出非枚举口径 → 同样 `=2` | dev |
| R7 | `bash scripts/verify-3260.sh r7 > docs/evidence/3260/R7-docs.txt 2>&1` | `docs/evidence/3260/R7-docs.txt` | exit 0；首行 provenance；`DOC_WHITELIST_DIRECT=1`、`DOC_FRANCHISE_CLOSED=1`、`DOC_UNSUPPORTED_VALUES=1`、`DOC_REFS_PARENT=1`、`DOC_REFS_BEACONIAM=1`；末行 `RESULT: PASS` | 上述 5 个 token 取所列值 | 删除「暂未开放」段 → `DOC_FRANCHISE_CLOSED=0` | dev |
| R8 | `bash scripts/verify-3260.sh r8 > docs/evidence/3260/R8-bootstrap-sync.txt 2>&1` | `docs/evidence/3260/R8-bootstrap-sync.txt` | exit 0；首行 provenance；`BOOTSTRAP_SITE_ROWS=1`、`BOOTSTRAP_SITE_TYPE_DIRECT=1`、`BOOTSTRAP_EMPTY_TYPE_ROWS=0`、`BOOTSTRAP_MERCHANT_ROWS=1`；末行 `RESULT: PASS` | 上述 4 个 token 取所列值 | 回退 bootstrap 站点字面量的 `Type` 字段 → `BOOTSTRAP_EMPTY_TYPE_ROWS=1` 且 `BOOTSTRAP_SITE_TYPE_DIRECT=0` | dev |
| R9 | `bash scripts/verify-3260.sh r9 > docs/evidence/3260/R9-dev-seed.txt 2>&1` | `docs/evidence/3260/R9-dev-seed.txt` | exit 0；首行 provenance；`SEED_GO_COMPILES=1`、`SEED_GO_TYPE_DIRECT=1`、`SEED_SQL_TYPE_DIRECT=1`；末行 `RESULT: PASS` | 上述 3 个 token 取所列值 | 回退 `init_test_data.go` 的 `Type` 字段 → `SEED_GO_TYPE_DIRECT=0`；回退 SQL 的 `type` 列 → `SEED_SQL_TYPE_DIRECT=0` | dev |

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
| `docs/evidence/3260/R8-bootstrap-sync.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3260/R9-dev-seed.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更，强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/iam_integration_test.go:141` | 建店 body `"type": "store"` 且断言 `201/20000` | body 改 `"type": "direct"`（仍断言 `201/20000`） | `store` 不再是合法枚举；该用例目的是 IAM 集成，不是类型语义，故收敛夹具值而非改成 400 |
| `backend/handlers/org_management_test.go:90`（断言在 `:97`） | 建店 body `"type": "standard"` 且断言 `201` | body 改 `"type": "direct"`（仍断言 `201`） | 同上：该用例验证「建店 → 加成员 → 列成员」链路，与类型语义无关 |
| `backend/handlers/site.go:815`（生产断言，非测试） | `updates["type"]` 无条件写入 `req.Type` | 仅在显式且值变化时写入 | 「不传即写空串」是缺陷本身（D-3） |
| `backend/services/bulk_import_orgs.go:155-174`（dry-run 分支） | 降级行在 dry-run 预览报 `updated`（`name exists, will update`） | 降级行在 dry-run 预览报 `failed`（`MsgSiteTypeImmutable`），与实跑一致 | Round 1 审计 Bug 2：预览误导（D-15 / R3） |
| `backend/services/iam_bootstrap.go:310-316`（生产断言，非测试） | `models.Site{...}` 无 `Type` → 落 `type=''` | `Type: SiteTypeDirect` | 枚举契约必须覆盖全部 IAM 同步建站路径（Round 1 Bug 1 / D10 / R8） |

其余既有用例（`site_create_*`、`site_update_iam_first_2457`、`site_name_unique_2455`、`site_name_2477` 等）建店/编辑 body **不传 `type`**，在「缺省 `direct` / 保留原值」语义下不受影响，保持不动。

## Dependencies

none

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（§4.5.1，L1710-1713） | 注写「`type` 取值收敛为 `direct` 与 `franchise`；`partner` 暂不支持」，未说明加盟店建店尚未开放 | 追加 `> **注（#3256 / #3260）**`：本端点 `type` 白名单 = `direct`（缺省为空串/未传）；`franchise` 在建店流程开放前返回 `400/40002`（`加盟店建店暂未开放（待 IAM 组织独立性模型就绪）`）；`transit`/`partner`/`直营店`/`加盟店`/其他 → `400/40002`（`不支持的网点类型`）；`owner_user_id` 在本端点一律 `400/40002`；编辑端点缺省 `type` 保留原值、只接受显式 `direct`、存量 `franchise`/`transit` 不可降级；标注临时口径引用父单 #3256 与 `HiJohns/beaconiam#509` | 文档不得与实现矛盾；父单在 `HiJohns/beaconiam#509` 就绪后翻转该行 |

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 枚举契约（Rev 2 新增） | `backend/services/site_type_3256.go` |
| 建店/编辑接线 | `backend/handlers/site.go` |
| 批量导入归一 + dry-run 单一判定（Rev 3） | `backend/services/bulk_import_orgs.go` |
| 导入模板样例 | `backend/handlers/bulk_import.go` |
| IAM 端点同步建站 | `backend/handlers/iam_proxy.go` |
| **IAM 启动同步建站（Rev 3 新增）** | `backend/services/iam_bootstrap.go` |
| **dev 种子脚本（Rev 3 新增）** | `backend/scripts/init_test_data.go`、`backend/scripts/init_test_data.sql` |
| 迁移 up | `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` |
| 迁移 down | `backend/database/migrations/20261209001_site_type_enum_3256.down.sql` |
| 只读清点脚本 | `scripts/site-type-inventory.sh` |
| 证据 runner | `scripts/verify-3260.sh` |
| 新增测试 | `backend/services/site_type_3256_test.go`、`backend/handlers/site_type_create_3260_test.go`、`backend/handlers/site_type_update_3260_test.go`、`backend/handlers/site_bulk_import_type_3260_test.go`、`backend/handlers/iam_sync_site_type_3260_test.go`、`backend/database/site_type_enum_3256_test.go`、`backend/services/iam_bootstrap_site_type_3260_test.go` |
| 既有测试（夹具值收敛） | `backend/handlers/iam_integration_test.go`、`backend/handlers/org_management_test.go` |
| 文档 | `docs/spec/api/api.md` |
| 计划 | `docs/evidence/3260/plan.md` |
| 证据 | `docs/evidence/3260/R1-create.txt`、`docs/evidence/3260/R2-update.txt`、`docs/evidence/3260/R3-import.txt`、`docs/evidence/3260/R4-iam-sync.txt`、`docs/evidence/3260/R5-migration.txt`、`docs/evidence/3260/R6-inventory.txt`、`docs/evidence/3260/R7-docs.txt`、`docs/evidence/3260/R8-bootstrap-sync.txt`、`docs/evidence/3260/R9-dev-seed.txt` |
| 证据元数据 | `docs/evidence/3260/evidence.json` |
| gate 报告 | `docs/evidence/3260/pre-ready-3260.json` |

### Workload

- Size: L
- Basis: 4 处生产写入路径（建店 / 编辑 / 导入 / IAM 端点同步）+ 1 处启动同步（Rev 3 新增）+ dev 种子 2 文件（Rev 3）+ up/down 迁移 + 只读脚本 + 7 个测试文件 + 9 条证据行；含迁移与 API 契约，故 L
- Confidence: high
- Rev 3 增补：`iam_bootstrap.go`（1 行字段 + 1 个测试文件）、dev 种子 2 文件（各 1 行）、导入 dry-run 判定前移（D11）、写入点三口径盘点（D17）；实现面增量约 5 行 + 1 个测试文件 + 2 个 runner 子命令，Size 维持 L

### Gate Scope

- 本单只跑 `go build ./...` + `-run` 定向用例（P20 边界）；全量 `go test ./...` 由批次 gate 承担（父单 #3256 的 develop 波次），本计划不引用未生成的批次产物。

*Model: deepseek/deepseek-flash*

