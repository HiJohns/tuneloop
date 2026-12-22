## Accepted Plan (Rev 1)

Issue: #3690 — [Task] Bulk site import ignores IAM failures, writes random org_id
Checks-Index: v1

Tags: bug, code:go, api-contract, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,api-contract,docs" --files "backend/services/bulk_import_orgs.go,backend/handlers/bulk_import.go,backend/handlers/site_bulk_import_type_3260_test.go,backend/handlers/site_bulk_import_iam_3690_test.go,scripts/verify-3690.sh,docs/spec/api/api.md,docs/evidence/3690/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG docs` 为文档类标签（登记于 Decision Lock D9，不改变检查集）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、迁移、前后端契约等由本文只读核对与 R1–R4 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`），未运行 `go build`、`go test`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **api-path-check 应用**：本单不新增/不修改任何路由；沿用已注册端点 `POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`，并回归 `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`DELETE /api/merchant/sites/:id`（`bash scripts/api-endpoint-check.sh --extract` 已确认全部在 `backend/main.go` 注册）。不修改前端 `bulkImportApi` 调用路径。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md`（网点管理 §4.5.1–§4.5.3 未定义批量导入网点的行为口径，本单新增 §4.5.4）、`docs/spec/features.md`（无批量导入网点条目，不改）、`docs/spec/permissions.md`（§5.4 权限门禁不变，不改）、`docs/spec/ui/ui.md`（批量导入页已有类型提示，不改 UI）、`docs/topics/iam/iam.md`（外部 symlink，不改）。Issue 正文无 `## Core Update`，本计划按 `[Core Update Required]` 处理：先补 `docs/spec/api/api.md` §4.5.4，再改代码。

## 0. 现状与根因（只读核对，baseline `origin/develop` `a92b20a9b`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 批量导入新建分支先本地生成随机 `orgID := uuid.New().String()` 并写入 `sites.org_id`，再调用 IAM | `backend/services/bulk_import_orgs.go:257-280` | 本地 `sites.org_id` 与 IAM 无关；IAM 不存在该组织 |
| F2 | IAM 创建使用服务凭据 `CreateOrganization`（无用户 token、无 `OperatorID`、无 `CallbackURL`），且失败只打印 warning 后继续 | `backend/services/bulk_import_orgs.go:285-296`、`backend/services/iam_client.go:361` | IAM 400/403/409 被吞，行仍计 `created`、本地行保留 |
| F3 | 顶层行 `parent_name` 为空/`-` 时 `resolveParent` 返回 nil、空 org，创建请求缺少 `parent_id` | `backend/services/bulk_import_orgs.go:102-116,286-294` | IAM 按顶层 tenant 组织要求 owner，返回 400「organization kind tenant requires exactly one owner; provide admin_info.username and admin_info.email」；正确路径顶层应挂在商户根 org 下 |
| F4 | 子行 `parentOrgID` 来自父站点 `sites.org_id`；若父行是本次新建则写入了随机 org_id | `backend/services/bulk_import_orgs.go:283,291-293` | 子组织挂到不存在的父组织；必须用 IAM 返回的真实 `org_id` 更新批次内父映射 |
| F5 | 正常建店 `POST /api/merchant/sites` 已是 IAM-first：`resolveOperatorMerchant2247` 解析商户根 org → `CreateOrganizationWithToken(userToken, ParentID=商户 org, OperatorID)` → 用 IAM 返回 `org_id` 写本地 → 本地失败 `compensateSiteOrg2649` 补偿 | `backend/handlers/site.go:307-339,427-472,638-655`；`backend/handlers/site.go:223-233` | 批量导入未复用该语义；本单对齐该口径 |
| F6 | 批量导入 handler 只取 `middleware.GetTenantID`，未解析商户根 org、未提取 bearer token/操作者/命名空间 | `backend/handlers/bulk_import.go:29-54` | 无法提供 `CreateOrganizationWithToken` 所需用户身份与正确 parent 锚 |
| F7 | `dry_run=true` 分支位于 `resolveParent`/topology 校验之前，新建行也未登记批次内虚拟父站点 | `backend/services/bulk_import_orgs.go:168-201` | 缺父/拓扑冲突/批内父子在 dry-run 与实跑可能给出不同行结论 |
| F8 | 既有测试 `fakeIAMImport3260` 不校验 token/parent/owner，且只返回随机 `org_id` 未与本地比对 | `backend/handlers/site_bulk_import_type_3260_test.go:30-61,93-203` | 旧实现随机 org_id 与忽略 IAM 错误均未被测试捕获 |
| F9 | 同类的其他 `CreateOrganization` 调用（`transit_site_admin.go:133`、`transit_site_org_backfill.go:140`）已是 IAM-first：设父组织、使用 IAM 返回 org_id、本地失败补偿；与批量导入不同 | `backend/handlers/transit_site_admin.go:133-177`、`backend/services/transit_site_org_backfill.go:140-180` | 同根因扫描确认只有批量导入存在随机 org_id/吞 IAM 错误；不修改中转路径 |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/api/api.md`（在 §4.5.3 之后、`## 五、乐器租赁模块` 之前新增 **§4.5.4 批量导入网点**）：
   - 端点与权限：`POST /api/admin/bulk-import/organizations`（`?dry_run=true` 预览），要求 `organization:create`（沿用 `RequireSysPerm(SysPermOrganizationCreate)`），CSV 字段 `name,type,parent_name,address,phone`，`type` 与 §4.5.1 同口径（当前仅 `direct` 缺省/空/直营店）。
   - 归属与 parent：`sites.tenant_id` = 商户根 org；顶层网点（`parent_name` 为空或 `-`）IAM 组织 `parent_id` = 商户根 org；子网点 IAM 组织 `parent_id` = 父网点的真实 IAM `org_id`（含同批新建父行返回的 `org_id`）；本地 `sites.parent_id` 仍为父网点本地 `id`。
   - IAM-first 与失败语义：新建行先调用 IAM `CreateOrganizationWithToken`（调用者 token、`operator_id`、命名空间/语言），取返回的真实 `org_id` 写 `sites.org_id`，再落本地；IAM 400/403/409 等失败 → 该行 `failed`、`summary.failed` 增加、`summary.created` 不增加、本地不落行。本地落库失败 → best-effort 停用/删除刚创建的 IAM 组织（先用调用者 token，403 升服务凭据一次）；补偿失败记 `CRITICAL` 日志并在该行 `reason` 明确标注。
   - dry-run：`dry_run=true` 不调用 IAM 创建/删除、不写本地库；类型/降级/父级拓扑/归属锚等确定性校验与实跑共用同一判定点（并模拟批内虚拟父站点解析）；运行期 IAM 4xx 仅在实跑产生，dry-run 不产生 IAM 写副作用。
   - 既有网点更新保持按名称匹配更新 `type/address/phone`，不改 `org_id`。
   - 原因/范围：Issue #3690 实测 IAM 权威与本地随机 `org_id` 分裂、失败被吞；补齐批量导入 API 契约，消除口径空白。不修改 `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 与外部 `docs/topics/iam/iam.md`。

## 1. 实现设计（实现前锁定）

### 1.1 Handler：解析商户锚 + 传递调用者身份（`backend/handlers/bulk_import.go`）

- 保留 `tenantID := middleware.GetTenantID(ctx)` 非空校验（空 → 400/40001）。
- 新增商户锚解析（与 `CreateSite` 同源，禁止另写一套）：`merchant, ok := resolveOperatorMerchantConfig(ctx)`（即 `resolveOperatorMerchant2247(merchantConfigDB(ctx), orgID, tenantID)`，#2247/#2266 口径）。`!ok || strings.TrimSpace(merchant.OrgID) == ""` → 返回 `403`、`{"code":40301,"message":"无商户归属：无法确定网点所属商户"}`，**在解析文件与任何 IAM 调用之前**返回。用 `uuid.Parse(merchant.OrgID)` 校验锚；非法 → `400/40002` `"商户 org 非法"`。
- 提取调用者身份：`userToken := services.ExtractUserToken(c)`、`operatorID := middleware.GetUserID(ctx)`、`namespaceID := middleware.GetNamespaceID(ctx)`、`callbackURL := os.Getenv("EXTERNAL_WEB_URL")`。
- 调用 `services.ImportOrganizationsCSV(ctx, file, merchant.OrgID, h.iamClient, dryRun, allowMerchant, orgCulture, services.OrgImportIAMOptions{AnchorOrgID: merchant.OrgID, UserToken: userToken, OperatorID: operatorID, NamespaceID: namespaceID, CallbackURL: callbackURL})`。第三参 `tenantID` 传商户根 org（作为 `sites.tenant_id` 归属锚；与 #2266 `sites.tenant_id = merchants.org_id` 一致），不再传 JWT 平台 tenant。`allowMerchant` 早退口径、CSV 后缀校验、文件解析错误码保持不变。
- 不在 handler 中做本地行级写入或 IAM 调用。

### 1.2 Service：批量导入 IAM-first（`backend/services/bulk_import_orgs.go`）

- 新增导出结构：
  ```go
  type OrgImportIAMOptions struct {
      AnchorOrgID string // 商户根 org；顶层网点 IAM parent_id + 本地 sites.tenant_id 锚
      UserToken   string // 调用者 bearer token（CreateOrganizationWithToken）
      OperatorID  string // 操作者 IAM user_id
      NamespaceID string // 请求体 namespaces id（空时回退 iamClient.GetNamespace()）
      CallbackURL string // EXTERNAL_WEB_URL（与 CreateSite 同口径）
  }
  ```
- 签名改为：
  `func ImportOrganizationsCSV(ctx context.Context, r io.Reader, tenantID string, iamClient *IAMClient, dryRun bool, allowMerchant bool, culture string, iamOpts OrgImportIAMOptions) (*BulkImportResult, error)`
  同步更新仓库内唯一另一调用点 `backend/handlers/site_bulk_import_type_3260_test.go`。
- 入口校验：`strings.TrimSpace(iamOpts.AnchorOrgID)` 为空或无法 `uuid.Parse` → 返回 `fmt.Errorf("bulk import: merchant anchor org is required")`（handler 已在更早拒绝）；非 dry-run 且 `iamClient == nil` → 返回明确错误（不得 panic 或静默）。`AnchorOrgID` 同时是顶层 IAM `parent_id`；`tenantID` 是本地 `sites.tenant_id` 查询/写入锚（handler 两者同为商户根 org）。
- 行级校验顺序重构为**单一判定点**（dry-run 与实跑共用，先于 `if dryRun` 分支）：
  1. 空 name → `failed`（原逻辑保留）。
  2. `NormalizeSiteTypeImport(org.Type)` → 拒绝行 `failed`（#3260 语义保持）。
  3. 既有站点解析 + `SiteTypeImportDowngradeRejected(existingSite.Type, rowType)` → `failed`（原单一判定点保留）。
  4. 父级解析：对既有行与新建行都先调用 `resolveParent(org)`：
     - 顶层（`parent_name` 为空或 `-`）：本地 `parentUUID=nil`，IAM parent = `iamOpts.AnchorOrgID`；
     - 子行：要求 `siteByName[parent_name]` 存在且 `OrgID != ""`（不存在 → `parent name '...' not found`；空 org → `parent site '...' has no IAM org_id`），本地 `parentUUID` = 父站点本地 `id`（`uuid.Parse` 失败 → `failed`），IAM parent = 父站点真实 `org_id`。
     - 既有行额外做 topology 校验（请求 parent 与 `existingSite.ParentID` 相等），不匹配 → `failed`；与 #3260 边界相比本单把 topology 校验前移到 `if dryRun` 之前，避免预览/实跑分叉。
  5. `dryRun == true`：
     - 既有行 → `updated`、detail reason `"name exists, will update"`；
     - 新建行 → `created`、detail reason `"new organization"`，并在 `siteByName` 登记**虚拟站点**（本地临时 UUID + 非空占位 org id）供同批后续子行解析；不调用任何 IAM 方法、不写本地 DB、不生成真实 org_id。
     - 所有 IAM 创建/删除调用必须仅在 `!dryRun` 分支发生。
  6. 既有行实跑：保持 `updates := map[string]interface{}{"type": rowType, "address": org.Address, "phone": org.Phone}` + `db.Model(&existingSite).Updates(updates)`；不修改 `org_id`/`parent_id`；失败计 `failed`。
  7. 新建行实跑（**IAM-first**）：
     - 组装 `services.CreateOrganizationRequest{Name: org.Name, ParentID: iamParentOrgID, NamespaceID: namespaceID, Address: org.Address, NotificationLang: culture, OperatorID: iamOpts.OperatorID, CallbackURL: iamOpts.CallbackURL}`（`AdminInfo` 保持 nil：直营网点无 OWNER，与 #3260/CreateSite 无 manager 路径一致；`namespaceID` 为空时取 `iamClient.GetNamespace()`）。
     - 调 `orgResp, err := iamClient.CreateOrganizationWithToken(iamOpts.UserToken, iamReq)`（**不再调用服务凭据 `CreateOrganization`，不再先生成随机 orgID，不再先写本地**）。
     - IAM 错误映射（无本地写入、无 `created` 计数、`Summary.Failed++`、detail `Action:"failed"`、`Reason` 非空、记 `log.Printf("[BulkImport] IAM CreateOrganization failed for %s: %v", ...)`）：
       - `errors.Is(err, ErrOrganizationNameConflict)` → 中文原因 `fmt.Sprintf("该商户下已存在同名网点「%s」，请换一个名称", org.Name)`（与 #2581 口径一致）；
       - `errors.Is(err, ErrIAMForbidden)` → `"权限不足：当前账号无权在该商户下创建网点"`（与 #2602 口径一致）；
       - 其它（含 IAM 400、5xx、网络等）→ `fmt.Sprintf("IAM create failed: %v", err)`，保留上游原因便于审计。
     - 成功后取 `orgID := strings.TrimSpace(orgResp.OrgID)`；为空按失败处理（同样 `failed`、不落本地）。
     - 本地落库：`models.Site{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, Name: org.Name, Type: rowType, Address: org.Address, Phone: org.Phone, Status: "active", ParentID: parentID}`，其中 `OrgID` 必须是 IAM 返回的真实 org id。
     - 本地 `db.Create(&newSite)` 失败：
       - 记 `LogImportError`；调用补偿函数 `compensateImportedOrg(iamClient, iamOpts.UserToken, orgID)`；**不**更新 `siteByName`、不增加 `created`；`Summary.Failed++`；detail `failed`，reason 为 `create failed: <err>`；若补偿也失败，reason 追加 `"; IAM 组织补偿失败 (<orgID>): <compErr>"`，日志含 `CRITICAL: orphan org compensation failed org=<id>: <err>`。
       - 补偿函数语义（与 #2649/#2743 口径一致）：有 user token 先 `DeleteOrganizationWithToken(userToken, orgID)`；若返回 `errors.Is(err, ErrIAMForbidden)` 或 token 为空，用服务凭据 `DeleteOrganization(orgID)` 重试一次并记审计日志；其它错误直接返回；成功记 `compensated orphan org=...`。绝不静默吞错（失败必须 CRITICAL + 行 reason 可见）。
     - 本地成功：`siteByName[org.Name] = siteInfo{ID: newSite.ID, OrgID: orgID}`（供同批后续子行用真实 org id 作 parent）；`Summary.Created++`；detail `created`。
- 外层批量流程、去重（按 name 保留最后）、拓扑排序 `topoSortOrgsByName`、`BulkImportResult` 结构保持不变。
- 不修改 `backend/services/site_type_3256.go` 枚举归一语义；不修改 `backend/services/iam_client.go` 既有方法签名/行为。

### 1.3 测试夹具与回归用例

- 更新 `backend/handlers/site_bulk_import_type_3260_test.go`：
  - 扩展 `fakeIAMImport3260`：组织创建请求解析 body（`name`、`parent_id`、`operator_id`、`namespace_id`、`callback_url`）并记录；校验 `parent_id` 非空且为期望商户锚、`Authorization` 为期望用户 token、`operator_id` 为期望操作者（不满足则按真实 IAM 口径返回 400/403 并让 case 红）；按 name 生成并返回固定/可追踪 org id；支持组织删除请求并记录删除（为后续用例复用可另建新 fake，不必在本文件引入多余场景）。
  - 调用 `ImportOrganizationsCSV` 两处（dry-run 与实跑）传入 `services.OrgImportIAMOptions{AnchorOrgID: tenantID, UserToken: "user-token-3260", OperatorID: "operator-3260", NamespaceID: "test-ns"}`（测试内 `tenantID` 即锚）。
  - 新增断言与输出 token：dry-run 前后 `fake.hits == 0` → `IMPORT_DRYRUN_IAM_CALLS=0`；实跑 3 个 accepted 行的 `sites.org_id` 均等于 fake 返回的 org id（非本地随机）→ `IMPORT_ACCEPT_ORG_IDS_FROM_IAM=3`；3 个 accepted 行 IAM 请求 `parent_id` 均等于 `AnchorOrgID` → `IMPORT_ACCEPT_PARENT_ANCHOR_OK=1`。保留既有 9 个 token（`IMPORT_ACCEPT_ROWS=3`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`IMPORT_REJECT_ROWS=4`、`IMPORT_REJECT_DB_ROWS=0`、`IMPORT_REJECT_REASON_OK=1`、`IMPORT_NO_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_DOWNGRADE_FAILED=1`、`IMPORT_DRYRUN_MATCHES_RUN=1`、`TEMPLATE_TYPE_DIRECT_ONLY=1`）与模板断言不变。
- 新增 `backend/handlers/site_bulk_import_iam_3690_test.go`（package handlers）：
  - 夹具契约：使用 `testfixtures.SetupTestDB(t)`；不自行 `gorm.Open`/`sql.Open`，不使用局部 DDL/TRUNCATE（`bash scripts/check-test-fixtures.sh` 必须 0 违规）；本地写失败通过 GORM `Create` callback 注入（`db.Callback().Create().Before("gorm:create").Register(...)`，只对 Table=`sites` 且 Name 命中的 `*models.Site` 调 `tx.AddError(...)`，`t.Cleanup` 移除并断言命中次数）；所有 org id/名称每轮唯一并 `SeedTenantFK` 以隔离历史行。
  - `fakeIAMImport3690`：实现 IAM client 所需的 auth token 端点（返回 svc token）、namespace 查询端点（返回 `ns-3690`）、组织创建请求端点（忠实模拟 IAM：`parent_id` 为空/未知父组织时返回 400 `{"error":"organization kind tenant requires exactly one owner; provide admin_info.username and admin_info.email"}`；校验 `Authorization` 为用户 token 且 `operator_id` 为操作者，否则 403；按 name 配置失败状态 400/403/409；成功记录 `{name,parent_id,operator_id,address,namespace_id}` 并返回 `{org_id: uuid}`）；实现组织删除请求端点（记录删除次数/路径/凭据；成功从存活集合移除；可配置返回 500 模拟补偿失败；不存在时返回 `{"error":"organization not found"}` 404）。
  - 通过真实生产 handler 路由 `POST /api/admin/bulk-import/organizations` 发 multipart `file` 字段 CSV（gin `httptest` + `testutil.TestActor` 注入上下文，`Authorization: Bearer user-token-3690`，TestActor `TenantID=sharedTenant`、`OrgID=merchantOrg`、`UserID=operatorID`；预置 `models.Merchant{TenantID: sharedTenant, OrgID: merchantOrg, Status: active}`），以验证 handler 的商户锚解析、token/operator 传递与响应结构。
  - `TestBulkImportOrgs_IAMFirst_3690`（R1）：CSV 含顶层 `顶层网点-3690,direct,-,...` 与子行 `子网点-3690,direct,顶层网点-3690,...`。先 `dry_run=true`：HTTP 200、summary.created=2/failed=0、DB 0 行、fake createCalls=0；再实跑：HTTP 200、summary.created=2/failed=0、DB 2 行、两行 `sites.org_id` 等于 fake 返回真实 org id、`sites.tenant_id == merchantOrg`、顶层 `sites.parent_id == nil`、子行 `sites.parent_id == 顶层本地 site.id`、IAM 请求顶层 `parent_id == merchantOrg` 且子行 `parent_id == 顶层 IAM org id`、两次请求 `Authorization == Bearer user-token-3690` 且 body `operator_id == operatorID`；dry-run 与实跑 `Key→Action` 集合一致。输出 token（`fmt.Printf("TOKEN=%d\n", v)`，由 runner 原样搬运）：`BULK_IAM_HTTP=200`、`BULK_IAM_DRYRUN_HTTP=200`、`BULK_IAM_DRYRUN_CREATED=2`、`BULK_IAM_DRYRUN_FAILED=0`、`BULK_IAM_DRYRUN_DB_ROWS=0`、`BULK_IAM_DRYRUN_CREATE_CALLS=0`、`BULK_IAM_DRYRUN_MATCHES_RUN=1`、`BULK_IAM_CREATED=2`、`BULK_IAM_FAILED=0`、`BULK_IAM_DB_ROWS=2`、`BULK_IAM_ORG_ID_FROM_IAM=2`、`BULK_IAM_TOP_PARENT_ANCHOR_OK=1`、`BULK_IAM_CHILD_PARENT_ORG_OK=1`、`BULK_IAM_USER_TOKEN_OK=1`、`BULK_IAM_OPERATOR_ID_OK=1`、`BULK_IAM_SITE_TENANT_ANCHOR_OK=1`。
  - `TestBulkImportOrgs_IAMFailure_3690`（R2）：CSV 4 行 = `fail-400`（fake 返回 400）、`fail-403`（403）、`fail-409`（409 重名）、`ok-row`（成功）。实跑 HTTP 200、summary.total=4/created=1/failed=3、DB 仅 1 行且失败三行 0 行、四条 detail 的 action 与状态匹配（失败三行 `failed` + 非空 reason；ok-row `created` 且 `sites.org_id` 等于 IAM 返回）、fake create 尝试次数=4。输出：`BULK_IAMFAIL_HTTP=200`、`BULK_IAMFAIL_TOTAL=4`、`BULK_IAMFAIL_CREATED=1`、`BULK_IAMFAIL_FAILED=3`、`BULK_IAMFAIL_DB_ROWS=1`、`BULK_IAMFAIL_REJECTED_DB_ROWS=0`、`BULK_IAMFAIL_DETAIL_ACTION_OK=1`、`BULK_IAMFAIL_REASON_NONEMPTY=1`、`BULK_IAMFAIL_CREATE_ATTEMPTS=4`、`BULK_IAMFAIL_OK_ORG_ID_FROM_IAM=1`。
  - `TestBulkImportOrgs_LocalFailureCompensation_3690`（R3）：两个子场景，均通过 HTTP handler 实跑。
    - 补偿成功：注入 `sites` Create 失败只命中 `comp-ok` 行；CSV 单行 `comp-ok,direct,-,...`；实跑 HTTP 200、summary.created=0/failed=1、DB 0 行、fake create=1、DELETE 调用=1、删除路径 = 上游 organizations id 路径、成功删除后 fake 存活组织集合为空、日志无 CRITICAL。输出：`BULK_COMP_OK_HTTP=200`、`BULK_COMP_OK_CREATED=0`、`BULK_COMP_OK_FAILED=1`、`BULK_COMP_OK_DB_ROWS=0`、`BULK_COMP_OK_DELETE_CALLS=1`、`BULK_COMP_OK_DELETE_PATH_OK=1`、`BULK_COMP_OK_REMOTE_ORGS=0`。
    - 补偿失败：fake 配置 DELETE 返回 500；注入本地创建失败命中 `comp-err`；捕获标准 logger 输出；实跑 HTTP 200、summary.created=0/failed=1、该行 action=`failed` 且 reason 含补偿失败标注、日志包含 `CRITICAL: orphan org compensation failed`、fake 存活组织集合仍为 1（明确记录孤儿未清）。输出：`BULK_COMP_ERR_LOGGED=1`、`BULK_COMP_ERR_ROW_FAILED=1`、`BULK_COMP_ERR_REMOTE_ORGS=1`、`BULK_COMP_ERR_REASON_RECORDED=1`。
- 既有回归：`backend/handlers/site_type_create_3260_test.go`、`site_type_update_3260_test.go`、`site_create_anchor_2266_test.go`、`site_org_compensation_2649_test.go` 不修改断言（只确保服务签名改动的唯一受影响测试已更新）。

### 1.4 证据 runner（新增 `scripts/verify-3690.sh`）

- 结构复用 `scripts/verify-3679.sh` / `scripts/verify-3260.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3690`；末行 `verify_lib_finish 3690`；`verify_lib_dirty` 排除 `docs/evidence/3690` 与 `tmp`；`FIX_REF` 默认 `HEAD`（work 在 fix commit 后运行，evidence.json 的 commit 等于该 fix commit）；支持 `r1` `r2` `r3` `r4` `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；默认导出测试库环境（`POSTGRES_HOST`/`POSTGRES_PORT`/`POSTGRES_USER`/`POSTGRES_PASSWORD`、`TUNELOOP_TEST_DB=tuneloop_test_3690`、`IAM_NAMESPACE=test-ns`、`IAM_SECRET=test-secret-3690`、`TMPDIR`、`GOCACHE`、`PATH=/usr/local/go/bin:$PATH`，与 verify-3260 同约定）；测试库不可达非 0，不 skip 出绿。
- 行命令与 token：
  - `r1`：`cd backend && heavy go test ./handlers -run '^TestBulkImportOrgs_IAMFirst_3690$' -count=1 -v`；从日志搬运 `BULK_IAM_` 前缀 `KEY=VALUE` token，另输出 `BULK_IAM_TEST_EXIT=0|1`（按 go test rc）；写 `docs/evidence/3690/R1-bulk-import-iam-first.txt`。
  - `r2`：`cd backend && heavy go test ./handlers -run '^TestBulkImportOrgs_IAMFailure_3690$' -count=1 -v`；搬运 `BULK_IAMFAIL_` token + `BULK_IAMFAIL_TEST_EXIT`；写 `docs/evidence/3690/R2-bulk-import-iam-failures.txt`。
  - `r3`：`cd backend && heavy go test ./handlers -run '^TestBulkImportOrgs_LocalFailureCompensation_3690$' -count=1 -v`；搬运 `BULK_COMP_` token + `BULK_COMP_TEST_EXIT`；写 `docs/evidence/3690/R3-bulk-import-compensation.txt`。
  - `r4`：`cd backend && heavy go build ./...`（`REGRESSION_BUILD_EXIT`）→ `cd backend && heavy go test ./handlers -run '^(TestSiteTypeBulkImport_3260|TestSiteTypeCreate_3260|TestSiteTypeUpdate_3260|TestCreateSite_AnchorIsMerchantOrg_2266|TestCreateSite_OrphanOrgCompensation_2649)$' -count=1 -v`（`REGRESSION_TEST_EXIT`，搬运 `IMPORT_*` / `TEMPLATE_*` token）→ `bash scripts/check-test-fixtures.sh`（`FIXTURE_GUARD_EXIT`）→ 文档静态断言 `docs/spec/api/api.md`：含 `POST /api/admin/bulk-import/organizations` 与 `CreateOrganizationWithToken`（`DOC_BULK_IMPORT_IAM_FIRST=1`）、含 `parent_id` 与 `商户根 org`（`DOC_BULK_IMPORT_PARENT_ANCHOR=1`）、含 `failed` 与 `不落行` 且含 `补偿`（`DOC_BULK_IMPORT_ROW_FAILURE=1`）、含 `dry_run` 与 `不调用 IAM`（`DOC_BULK_IMPORT_DRYRUN=1`）；`DOCS_CHECK_EXIT=0`；写 `docs/evidence/3690/R4-regression-docs.txt`。
- 产物首行 provenance、末行 `RESULT: PASS|FAIL`；runner 自行写入 `docs/evidence/3690/R*.txt` 并在 `all` 时统一 `verify_lib_finish` 对账（token 唯一源 = `docs/evidence/3690/plan.md`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 批量导入新建网点 IAM-first：顶层/子行 parent 正确、使用用户 token/operator、`sites.org_id` 取 IAM 返回真实 org id、`sites.tenant_id` 为商户根 org、dry-run 无 IAM 创建/库写入且与实跑行结论一致（R1） | `backend/services/bulk_import_orgs.go`、`backend/handlers/bulk_import.go`、`backend/handlers/site_bulk_import_iam_3690_test.go` | `POST /api/admin/bulk-import/organizations`（`?dry_run=true` 与实跑）；`bash scripts/verify-3690.sh r1` | 预置商户 `TenantID=shared`、`OrgID=merchantOrg`；CSV 顶层+子行；fake IAM 强校验非空 parent、用户 token、operator_id | linux（一次性测试库，Go handler 真实路由 + fake IAM） | HTTP 200；dry-run created=2/failed=0/DB 0 行/fake createCalls=0；实跑 created=2/failed=0/DB 2 行；两行 org_id 等于 IAM 返回；顶层 IAM parent=merchantOrg；子行 IAM parent=顶层真实 org_id；本地子行 parent_id=顶层本地 site.id；tenant_id=merchantOrg；token/operator 校验通过；`BULK_IAM_*` 16 个 token 全取期望值，`BULK_IAM_TEST_EXIT=0`，末行 `RESULT: PASS` | `bash scripts/verify-3690.sh r1` → `docs/evidence/3690/R1-bulk-import-iam-first.txt` |
| R2 IAM 400/403/409 行级失败：该行 failed、本地 0 行、Summary.Created 不增加/Failed 增加、reason 非空、成功行不受影响（R2） | `backend/services/bulk_import_orgs.go`、`backend/handlers/site_bulk_import_iam_3690_test.go` | `POST /api/admin/bulk-import/organizations`；`bash scripts/verify-3690.sh r2` | CSV 4 行：`fail-400`/`fail-403`/`fail-409`/`ok-row`；fake IAM 分别返回 400/403/409 与成功 | linux（一次性测试库，Go handler 真实路由 + fake IAM） | HTTP 200；total=4/created=1/failed=3；DB 1 行（仅 ok-row）、失败三行 0 行；detail 失败三行 action=failed+非空 reason；ok-row org_id=IAM 返回；fake create 尝试 4 次；`BULK_IAMFAIL_*` 10 个 token 全取期望值，`BULK_IAMFAIL_TEST_EXIT=0`，末行 `RESULT: PASS` | `bash scripts/verify-3690.sh r2` → `docs/evidence/3690/R2-bulk-import-iam-failures.txt` |
| R3 本地落库失败触发 IAM 组织补偿：成功补偿后无孤儿组织；补偿失败记录 CRITICAL 且行 reason 标注（R3） | `backend/services/bulk_import_orgs.go`、`backend/handlers/site_bulk_import_iam_3690_test.go` | `POST /api/admin/bulk-import/organizations`；`bash scripts/verify-3690.sh r3` | 子场景 1 注入 sites Create 失败（comp-ok）后 fake DELETE 成功；子场景 2 同注入（comp-err）且 fake DELETE 返回 500；捕获 logger | linux（一次性测试库，Go handler 真实路由 + fake IAM + GORM Create callback） | 子场景 1 HTTP 200/created=0/failed=1/DB 0 行/deleteCalls=1/删除路径正确/存活 org=0；子场景 2 行 failed 且 reason 含补偿失败、日志含 `CRITICAL: orphan org compensation failed`、存活 org=1；`BULK_COMP_*` 11 个 token 全取期望值，`BULK_COMP_TEST_EXIT=0`，末行 `RESULT: PASS` | `bash scripts/verify-3690.sh r3` → `docs/evidence/3690/R3-bulk-import-compensation.txt` |
| R4 回归与文档同步：`go build ./...` 通过；#3260 类型创建/更新/导入夹具与 #2266/#2649 建店锚/补偿回归通过，更新后的批量导入夹具断言 IAM 返回 org_id/parent/dry-run IAM calls=0；测试夹具守卫 0 违规；`docs/spec/api/api.md` §4.5.4 文档断言通过（R4） | `backend/handlers/site_bulk_import_type_3260_test.go`、`docs/spec/api/api.md`、`scripts/verify-3690.sh` | 回归入口 `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`DELETE /api/merchant/sites/:id`、`GET /api/admin/bulk-import/template/organizations`、`POST /api/admin/bulk-import/organizations`；`bash scripts/verify-3690.sh r4` | fix commit 后干净工作树；更新后的 #3260 夹具 + 既有锚/补偿/类型测试；文档静态校验 | linux（一次性测试库 + 仓库文本） | `REGRESSION_BUILD_EXIT=0`、`REGRESSION_TEST_EXIT=0`、`FIXTURE_GUARD_EXIT=0`；`IMPORT_*` 既有 9 token 与新增 3 token（`IMPORT_DRYRUN_IAM_CALLS=0`、`IMPORT_ACCEPT_ORG_IDS_FROM_IAM=3`、`IMPORT_ACCEPT_PARENT_ANCHOR_OK=1`）全取期望值；`TEMPLATE_TYPE_DIRECT_ONLY=1`；4 个 `DOC_BULK_IMPORT_*` token=1 且 `DOCS_CHECK_EXIT=0`；末行 `RESULT: PASS` | `bash scripts/verify-3690.sh r4` → `docs/evidence/3690/R4-regression-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 真实 handler 路由 + 一次性测试库 + fake IAM（校验 parent/owner/token/operator 语义与 org_id 映射），含 dry-run/实跑对照 |
| R2 | command | Go 真实 handler 路由 + fake IAM 400/403/409 行级失败注入，断言本地行/汇总计数/失败明细 |
| R3 | command | Go 真实 handler 路由 + GORM Create 失败注入 + fake IAM 删除成功/失败补偿语义 + logger 捕获 |
| R4 | command | `go build ./...` + 定向回归测试 + `check-test-fixtures.sh` + 文档静态契约断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `TenantID=shared`、`OrgID=merchantOrg` 的商户行 + `testutil.TestActor`；CSV 顶层 `顶层网点-3690,direct,-` 与子行 `子网点-3690,direct,顶层网点-3690`；fake IAM 对缺失 parent 返回 400、校验 Bearer 用户 token 与 operator_id；dry-run 与实跑各一次 | `POST /api/admin/bulk-import/organizations`（真实 `BulkImportHandler.ImportOrganizations`，multipart file 字段）→ `services.ImportOrganizationsCSV` → `CreateOrganizationWithToken`；runner `bash scripts/verify-3690.sh r1` | `docs/evidence/3690/R1-bulk-import-iam-first.txt`（文本：provenance + token + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BULK_IAM_HTTP=200` `BULK_IAM_DRYRUN_HTTP=200` `BULK_IAM_DRYRUN_CREATED=2` `BULK_IAM_DRYRUN_FAILED=0` `BULK_IAM_DRYRUN_DB_ROWS=0` `BULK_IAM_DRYRUN_CREATE_CALLS=0` `BULK_IAM_DRYRUN_MATCHES_RUN=1` `BULK_IAM_CREATED=2` `BULK_IAM_FAILED=0` `BULK_IAM_DB_ROWS=2` `BULK_IAM_ORG_ID_FROM_IAM=2` `BULK_IAM_TOP_PARENT_ANCHOR_OK=1` `BULK_IAM_CHILD_PARENT_ORG_OK=1` `BULK_IAM_USER_TOKEN_OK=1` `BULK_IAM_OPERATOR_ID_OK=1` `BULK_IAM_SITE_TENANT_ANCHOR_OK=1` `BULK_IAM_TEST_EXIT=0` | 继续本地随机 `org_id` → `BULK_IAM_ORG_ID_FROM_IAM=0`；顶层不带 parent 或未设商户锚 → `BULK_IAM_TOP_PARENT_ANCHOR_OK=0` 且 fake IAM 返回 400；用服务凭据/缺 operator → `BULK_IAM_USER_TOKEN_OK=0` 或 `BULK_IAM_OPERATOR_ID_OK=0`；子行 parent 非顶层真实 org_id → `BULK_IAM_CHILD_PARENT_ORG_OK=0`；dry-run 调 IAM 创建 → `BULK_IAM_DRYRUN_CREATE_CALLS>0` 或 `BULK_IAM_DRYRUN_DB_ROWS>0`；sites.tenant_id 写成共享 tenant → `BULK_IAM_SITE_TENANT_ANCHOR_OK=0`；任一 token 不符或测试非 0 → FAIL |
| R2 | 同一商户/租户锚 + CSV 4 行（fail-400、fail-403、fail-409、ok-row）；fake IAM 对指定名称返回 400/403/409 错误响应，其余成功；一次性测试库 | `POST /api/admin/bulk-import/organizations`；runner `bash scripts/verify-3690.sh r2` | `docs/evidence/3690/R2-bulk-import-iam-failures.txt`（文本：provenance + token + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BULK_IAMFAIL_HTTP=200` `BULK_IAMFAIL_TOTAL=4` `BULK_IAMFAIL_CREATED=1` `BULK_IAMFAIL_FAILED=3` `BULK_IAMFAIL_DB_ROWS=1` `BULK_IAMFAIL_REJECTED_DB_ROWS=0` `BULK_IAMFAIL_DETAIL_ACTION_OK=1` `BULK_IAMFAIL_REASON_NONEMPTY=1` `BULK_IAMFAIL_CREATE_ATTEMPTS=4` `BULK_IAMFAIL_OK_ORG_ID_FROM_IAM=1` `BULK_IAMFAIL_TEST_EXIT=0` | 恢复本地先插/忽略 IAM 错误 → `BULK_IAMFAIL_DB_ROWS=4`、`BULK_IAMFAIL_CREATED=4`、`BULK_IAMFAIL_FAILED=0`、`BULK_IAMFAIL_DETAIL_ACTION_OK=0`；失败行 reason 空 → `BULK_IAMFAIL_REASON_NONEMPTY=0`；未调用 IAM → `BULK_IAMFAIL_CREATE_ATTEMPTS=0`；ok-row 写随机 org_id → `BULK_IAMFAIL_OK_ORG_ID_FROM_IAM=0`；任一 token 不符或测试非 0 → FAIL |
| R3 | 同一商户/租户锚；子场景 1 CSV `comp-ok` + GORM Create callback 命中 `sites` 写失败 + fake DELETE 200；子场景 2 CSV `comp-err` + 同 callback + fake DELETE 500 + logger 捕获 | `POST /api/admin/bulk-import/organizations`；runner `bash scripts/verify-3690.sh r3` | `docs/evidence/3690/R3-bulk-import-compensation.txt`（文本：provenance + token + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BULK_COMP_OK_HTTP=200` `BULK_COMP_OK_CREATED=0` `BULK_COMP_OK_FAILED=1` `BULK_COMP_OK_DB_ROWS=0` `BULK_COMP_OK_DELETE_CALLS=1` `BULK_COMP_OK_DELETE_PATH_OK=1` `BULK_COMP_OK_REMOTE_ORGS=0` `BULK_COMP_ERR_LOGGED=1` `BULK_COMP_ERR_ROW_FAILED=1` `BULK_COMP_ERR_REMOTE_ORGS=1` `BULK_COMP_ERR_REASON_RECORDED=1` `BULK_COMP_TEST_EXIT=0` | 本地失败后不补偿 → `BULK_COMP_OK_DELETE_CALLS=0`、`BULK_COMP_OK_REMOTE_ORGS=1`；补偿走错路径 → `BULK_COMP_OK_DELETE_PATH_OK=0`；补偿失败吞日志 → `BULK_COMP_ERR_LOGGED=0`；补偿失败不在行 reason 记录 → `BULK_COMP_ERR_REASON_RECORDED=0`；失败仍计 created → `BULK_COMP_OK_CREATED>0`；任一 token 不符或测试非 0 → FAIL |
| R4 | fix commit 后干净工作树；既有 #3260 创建/更新/导入夹具与 #2266 锚/#2649 补偿测试；`docs/spec/api/api.md` 新增 §4.5.4 文本；一次性测试库可达 | `bash scripts/verify-3690.sh r4`（`go build ./...` + 定向 `go test` + `check-test-fixtures.sh` + docs grep） | `docs/evidence/3690/R4-regression-docs.txt`（文本：provenance + token + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGRESSION_BUILD_EXIT=0` `REGRESSION_TEST_EXIT=0` `FIXTURE_GUARD_EXIT=0` `IMPORT_ACCEPT_ROWS=3` `IMPORT_ACCEPT_TYPES_DIRECT=3` `IMPORT_REJECT_ROWS=4` `IMPORT_REJECT_DB_ROWS=0` `IMPORT_REJECT_REASON_OK=1` `IMPORT_NO_DOWNGRADE_FAILED=1` `IMPORT_DRYRUN_DOWNGRADE_FAILED=1` `IMPORT_DRYRUN_MATCHES_RUN=1` `IMPORT_DRYRUN_IAM_CALLS=0` `IMPORT_ACCEPT_ORG_IDS_FROM_IAM=3` `IMPORT_ACCEPT_PARENT_ANCHOR_OK=1` `TEMPLATE_TYPE_DIRECT_ONLY=1` `DOC_BULK_IMPORT_IAM_FIRST=1` `DOC_BULK_IMPORT_PARENT_ANCHOR=1` `DOC_BULK_IMPORT_ROW_FAILURE=1` `DOC_BULK_IMPORT_DRYRUN=1` `DOCS_CHECK_EXIT=0` | 任一 build/测试/夹具守卫非 0；#3260 旧 token 漂移（类型/降级/dry-run 匹配）；更新后的夹具未断言 IAM 返回 org id 或 parent 锚 → `IMPORT_ACCEPT_ORG_IDS_FROM_IAM<3` 或 `IMPORT_ACCEPT_PARENT_ANCHOR_OK=0`；dry-run 调用 IAM → `IMPORT_DRYRUN_IAM_CALLS>0`；文档缺 §4.5.4 关键句 → 对应 `DOC_BULK_IMPORT_*=0`；任一 token 不符 → FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3690`，`contract-tokens.sh --verify` 断言）；`dirty=false` 只统计 tracked 产品文件（排除 `docs/evidence/3690` 与 `tmp`）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值；R1 17 个 token（16 个 `BULK_IAM_*` + `BULK_IAM_TEST_EXIT`）、R2 11 个 token（10 个 `BULK_IAMFAIL_*` + `BULK_IAMFAIL_TEST_EXIT`）、R3 12 个 token（11 个 `BULK_COMP_*` + `BULK_COMP_TEST_EXIT`）、R4 20 个 token（3 个 exit 类 + 12 个 `IMPORT_*`/`TEMPLATE_*` + 4 个 `DOC_BULK_IMPORT_*` + `DOCS_CHECK_EXIT`）。
- ID set：R1 tokens = `BULK_IAM_HTTP`、`BULK_IAM_DRYRUN_HTTP`、`BULK_IAM_DRYRUN_CREATED`、`BULK_IAM_DRYRUN_FAILED`、`BULK_IAM_DRYRUN_DB_ROWS`、`BULK_IAM_DRYRUN_CREATE_CALLS`、`BULK_IAM_DRYRUN_MATCHES_RUN`、`BULK_IAM_CREATED`、`BULK_IAM_FAILED`、`BULK_IAM_DB_ROWS`、`BULK_IAM_ORG_ID_FROM_IAM`、`BULK_IAM_TOP_PARENT_ANCHOR_OK`、`BULK_IAM_CHILD_PARENT_ORG_OK`、`BULK_IAM_USER_TOKEN_OK`、`BULK_IAM_OPERATOR_ID_OK`、`BULK_IAM_SITE_TENANT_ANCHOR_OK`、`BULK_IAM_TEST_EXIT`；R2 tokens = `BULK_IAMFAIL_HTTP`、`BULK_IAMFAIL_TOTAL`、`BULK_IAMFAIL_CREATED`、`BULK_IAMFAIL_FAILED`、`BULK_IAMFAIL_DB_ROWS`、`BULK_IAMFAIL_REJECTED_DB_ROWS`、`BULK_IAMFAIL_DETAIL_ACTION_OK`、`BULK_IAMFAIL_REASON_NONEMPTY`、`BULK_IAMFAIL_CREATE_ATTEMPTS`、`BULK_IAMFAIL_OK_ORG_ID_FROM_IAM`、`BULK_IAMFAIL_TEST_EXIT`；R3 tokens = `BULK_COMP_OK_HTTP`、`BULK_COMP_OK_CREATED`、`BULK_COMP_OK_FAILED`、`BULK_COMP_OK_DB_ROWS`、`BULK_COMP_OK_DELETE_CALLS`、`BULK_COMP_OK_DELETE_PATH_OK`、`BULK_COMP_OK_REMOTE_ORGS`、`BULK_COMP_ERR_LOGGED`、`BULK_COMP_ERR_ROW_FAILED`、`BULK_COMP_ERR_REMOTE_ORGS`、`BULK_COMP_ERR_REASON_RECORDED`、`BULK_COMP_TEST_EXIT`；R4 tokens = `REGRESSION_BUILD_EXIT`、`REGRESSION_TEST_EXIT`、`FIXTURE_GUARD_EXIT`、`IMPORT_ACCEPT_ROWS`、`IMPORT_ACCEPT_TYPES_DIRECT`、`IMPORT_REJECT_ROWS`、`IMPORT_REJECT_DB_ROWS`、`IMPORT_REJECT_REASON_OK`、`IMPORT_NO_DOWNGRADE_FAILED`、`IMPORT_DRYRUN_DOWNGRADE_FAILED`、`IMPORT_DRYRUN_MATCHES_RUN`、`IMPORT_DRYRUN_IAM_CALLS`、`IMPORT_ACCEPT_ORG_IDS_FROM_IAM`、`IMPORT_ACCEPT_PARENT_ANCHOR_OK`、`TEMPLATE_TYPE_DIRECT_ONLY`、`DOC_BULK_IMPORT_IAM_FIRST`、`DOC_BULK_IMPORT_PARENT_ANCHOR`、`DOC_BULK_IMPORT_ROW_FAILURE`、`DOC_BULK_IMPORT_DRYRUN`、`DOCS_CHECK_EXIT`。
- language：接口/文档中文文案断言包含「该商户下已存在同名网点」「权限不足：当前账号无权在该商户下创建网点」「无商户归属：无法确定网点所属商户」「CRITICAL: orphan org compensation failed」「补偿失败」；文档断言使用原词 `POST /api/admin/bulk-import/organizations`、`CreateOrganizationWithToken`、`parent_id`、`商户根 org`、`dry_run`、`不调用 IAM`、`不落行`、`补偿`。
- derived values：顶层 IAM `parent_id == merchantOrg`；子行 IAM `parent_id == 顶层 IAM org_id`；本地 `sites.org_id == IAM org_id`；`sites.tenant_id == merchantOrg`；本地 `sites.parent_id == 顶层本地 site.id`；失败行 DB 行数 0；成功行 DB 行数 1/2；布尔 token 为 1/0；`*_EXIT=0`。
- title/section order：`docs/spec/api/api.md` §4.5.4 位于 §4.5.3 之后、`## 五、乐器租赁模块` 之前；批量导入响应 `summary` 字段名保持 `total/created/updated/skipped/failed`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit 且 `build` 含 commit 短码；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`；`docs/evidence/3690/plan.md` 与 Accepted Plan 评论一致。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 批量导入后 `sites.org_id` 是 IAM 中不存在的随机 UUID | POST /api/admin/bulk-import/organizations 新建行，IAM CreateOrganization 失败 | 新建分支先 `uuid.New()` 写本地 org_id 再调 IAM，且忽略 IAM 错误 | 旧 fakeIAMImport3260 只统计 hits，返回随机 org_id，未与 sites.org_id 或 parent 比对 | `backend/services/bulk_import_orgs.go:257` 唯一随机 org_id 写入点；`transit_site_admin.go`/`transit_site_org_backfill.go` 已用 IAM 返回 org_id | Service 新建分支改为 IAM-first：先 CreateOrganizationWithToken 取 org_id 再落本地 | R1 旧实现 `BULK_IAM_ORG_ID_FROM_IAM=0`、新实现 `=2` | tests fake 返回并校验 org_id；文档 §4.5.4 固化 IAM 权威 |
| IAM 400「organization kind tenant requires exactly one owner」 | CSV 顶层行 `parent_name=-`，请求不带 parent_id | `resolveParent` 对顶层返回空 parent，iamReq 未设置 ParentID，IAM 视为顶层 tenant 组织 | 旧测试不检查 parent_id 与顶层锚 | 批量导入所有顶层行 | Handler 解析商户根 org，顶层 iamReq.ParentID=商户根 org | R1 `BULK_IAM_TOP_PARENT_ANCHOR_OK=1`（旧实现 0/400） | fake IAM 对空 parent 返回同款 400；G0 固化锚校验 |
| IAM 调用无用户身份/操作者（用服务凭据） | 批量导入新建行执行 IAM 创建 | 调 `CreateOrganization`（client_credentials），无 token/OperatorID/CallbackURL | 旧 fake 不校验 Authorization/operator_id | 只有批量导入；CreateSite 已用 `CreateOrganizationWithToken` | Handler 提取 `services.ExtractUserToken` / `GetUserID` / `GetNamespaceID`，service 用 `CreateOrganizationWithToken` 并带 `OperatorID` | R1 `BULK_IAM_USER_TOKEN_OK=1`、`BULK_IAM_OPERATOR_ID_OK=1`（旧实现 0） | fake IAM 强制校验 token/operator 并记录请求 |
| 子网点 IAM parent_id 指向假组织 | CSV 父行+子行同批导入 | 父行随机 org_id 被写入 siteByName，子行用它作 parentOrgID | 旧测试无父子批内用例 | 批量导入父子批内行；既有站点作父行 | 父行成功后用 IAM 返回 org_id 更新 siteByName，子行读取该值 | R1 `BULK_IAM_CHILD_PARENT_ORG_OK=1`（旧实现 0） | 父子同批 fixture 固化 parent 链路 |
| IAM 失败行仍计 `created` 且本地落行 | IAM 返回 400/403/409（冲突/权限/校验） | `if _, err := ...; err != nil { log.Printf(warning) }` 后继续 `Summary.Created++` | 旧测试无 IAM 失败夹具 | 批量导入新建行 | IAM 失败分支 `failed` + 不写本地 + 不增 created；409/403 中文原因映射 | R2 旧实现 `BULK_IAMFAIL_DB_ROWS=4`、新实现 `=1` 且 `FAILED=3` | 400/403/409 三态 fake 夹具 + reason 非空断言 |
| 本地落库失败留下 IAM 孤儿组织 | IAM 建成组织后 `db.Create(&newSite)` 报错 | 旧实现先本地写，无本地失败补偿路径 | 旧批量导入无本地失败注入与 DELETE 断言 | CreateSite `compensateSiteOrg2649`、transit 建站/backfill 已有补偿 | Service 本地失败调 `compensateImportedOrg`（用户 token→403 升服务凭据），失败 CRITICAL + 行 reason 标注 | R3 旧实现 `BULK_COMP_OK_DELETE_CALLS=0`、新实现 1 且 `REMOTE_ORGS=0`；失败场景 `COMP_ERR_LOGGED=1` | GORM Create callback 注入本地失败 + fake 存活组织集合断言 |
| dry-run 结论与实跑不一致 | 预览时缺父/拓扑冲突，或批内父子行 | dry-run 分支早于 resolveParent/topology 校验，且不登记虚拟新建站点 | 旧测试仅比较类型降级行 action，不含 parent/topology/批内父子 | 批量导入所有行级判定 | 父级/topology 校验前移到 dry-run 之前单一判定点；dry-run 登记虚拟站点，不调 IAM/不写库 | R1 `BULK_IAM_DRYRUN_MATCHES_RUN=1`、`DRYRUN_CREATE_CALLS=0`、`DRYRUN_DB_ROWS=0`；R4 #3260 旧 token 保持 | dry-run/实跑同 CSV 对比 + IAM 调用计数 |
| 补偿失败被静默吞掉 | 本地落库失败且 IAM DELETE 返回 5xx/403 | 若只记日志/返回 nil 或只在日志不体现在行结果 | 无补偿失败负例 | 批量导入补偿；CreateSite/transit 补偿负例已有 CRITICAL 口径 | 补偿失败返回错误，调用方 CRITICAL 日志 + 行 reason 明确标注，summary.failed 仍计 | R3 `BULK_COMP_ERR_LOGGED=1`、`BULK_COMP_ERR_REASON_RECORDED=1` | fake DELETE 500 子场景 + logger 捕获 |
| 批量导入商户锚解析缺失/跨商户错锚 | 无商户行、非法 UUID、共享 tenant 多商户 | 原实现直接用 JWT tenant 未解析商户根 org | 旧 handler 无 ImportOrganizations 商户锚测试 | CreateSite 用 `resolveOperatorMerchant2247`（#2247/#2266） | Handler 复用 `resolveOperatorMerchantConfig`，失败 403/40301，非法 UUID 400/40002，禁止本地回退 | R1 `BULK_IAM_SITE_TENANT_ANCHOR_OK=1`；R4 既有 #2266 回归通过 | 与 CreateSite 共用解析函数；测试预置商户行 |
| 正常建店/编辑/类型枚举回归 | 服务签名变更或复用字段误改 CreateSite | 改动共享 `bulk_import_orgs.go` 或 handler 解析影响相邻路径 | 仅跑新测试不跑既有类型/锚/补偿夹具 | `site_type_create_3260_test.go`、`site_type_update_3260_test.go`、`site_create_anchor_2266_test.go`、`site_org_compensation_2649_test.go` | 只改批量导入服务/handler 与专用测试；不改共享 IAM 方法与类型函数 | R4 `REGRESSION_TEST_EXIT=0`、`IMPORT_ACCEPT_TYPES_DIRECT=3`、`TEMPLATE_TYPE_DIRECT_ONLY=1` | R4 定向回归 + `go build ./...` 纳入合同 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3690.sh r1` | `docs/evidence/3690/R1-bulk-import-iam-first.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BULK_IAM_HTTP=200` `BULK_IAM_DRYRUN_HTTP=200` `BULK_IAM_DRYRUN_CREATED=2` `BULK_IAM_DRYRUN_FAILED=0` `BULK_IAM_DRYRUN_DB_ROWS=0` `BULK_IAM_DRYRUN_CREATE_CALLS=0` `BULK_IAM_DRYRUN_MATCHES_RUN=1` `BULK_IAM_CREATED=2` `BULK_IAM_FAILED=0` `BULK_IAM_DB_ROWS=2` `BULK_IAM_ORG_ID_FROM_IAM=2` `BULK_IAM_TOP_PARENT_ANCHOR_OK=1` `BULK_IAM_CHILD_PARENT_ORG_OK=1` `BULK_IAM_USER_TOKEN_OK=1` `BULK_IAM_OPERATOR_ID_OK=1` `BULK_IAM_SITE_TENANT_ANCHOR_OK=1` `BULK_IAM_TEST_EXIT=0` | 同左 | 继续本地随机 org_id → `BULK_IAM_ORG_ID_FROM_IAM=0`；顶层缺 parent/商户锚 → `BULK_IAM_TOP_PARENT_ANCHOR_OK=0`；服务凭据/缺 operator → `BULK_IAM_USER_TOKEN_OK=0` 或 `BULK_IAM_OPERATOR_ID_OK=0`；子行 parent 非真实 org_id → `BULK_IAM_CHILD_PARENT_ORG_OK=0`；dry-run 调 IAM 或写库 → `BULK_IAM_DRYRUN_CREATE_CALLS>0` 或 `BULK_IAM_DRYRUN_DB_ROWS>0`；tenant_id 非商户锚 → `BULK_IAM_SITE_TENANT_ANCHOR_OK=0`；测试非 0 → `BULK_IAM_TEST_EXIT=1` | dev |
| R2 | `bash scripts/verify-3690.sh r2` | `docs/evidence/3690/R2-bulk-import-iam-failures.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BULK_IAMFAIL_HTTP=200` `BULK_IAMFAIL_TOTAL=4` `BULK_IAMFAIL_CREATED=1` `BULK_IAMFAIL_FAILED=3` `BULK_IAMFAIL_DB_ROWS=1` `BULK_IAMFAIL_REJECTED_DB_ROWS=0` `BULK_IAMFAIL_DETAIL_ACTION_OK=1` `BULK_IAMFAIL_REASON_NONEMPTY=1` `BULK_IAMFAIL_CREATE_ATTEMPTS=4` `BULK_IAMFAIL_OK_ORG_ID_FROM_IAM=1` `BULK_IAMFAIL_TEST_EXIT=0` | 同左 | 恢复本地先插/忽略 IAM 错误 → `BULK_IAMFAIL_DB_ROWS=4`、`BULK_IAMFAIL_CREATED=4`、`BULK_IAMFAIL_FAILED=0`、`BULK_IAMFAIL_DETAIL_ACTION_OK=0`；失败行 reason 空 → `BULK_IAMFAIL_REASON_NONEMPTY=0`；未调 IAM → `BULK_IAMFAIL_CREATE_ATTEMPTS=0`；ok-row 随机 org_id → `BULK_IAMFAIL_OK_ORG_ID_FROM_IAM=0`；测试非 0 → `BULK_IAMFAIL_TEST_EXIT=1` | dev |
| R3 | `bash scripts/verify-3690.sh r3` | `docs/evidence/3690/R3-bulk-import-compensation.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BULK_COMP_OK_HTTP=200` `BULK_COMP_OK_CREATED=0` `BULK_COMP_OK_FAILED=1` `BULK_COMP_OK_DB_ROWS=0` `BULK_COMP_OK_DELETE_CALLS=1` `BULK_COMP_OK_DELETE_PATH_OK=1` `BULK_COMP_OK_REMOTE_ORGS=0` `BULK_COMP_ERR_LOGGED=1` `BULK_COMP_ERR_ROW_FAILED=1` `BULK_COMP_ERR_REMOTE_ORGS=1` `BULK_COMP_ERR_REASON_RECORDED=1` `BULK_COMP_TEST_EXIT=0` | 同左 | 不补偿 → `BULK_COMP_OK_DELETE_CALLS=0`、`BULK_COMP_OK_REMOTE_ORGS=1`；删除路径错 → `BULK_COMP_OK_DELETE_PATH_OK=0`；补偿失败吞日志 → `BULK_COMP_ERR_LOGGED=0`；补偿失败不写 reason → `BULK_COMP_ERR_REASON_RECORDED=0`；失败仍计 created → `BULK_COMP_OK_CREATED>0`；测试非 0 → `BULK_COMP_TEST_EXIT=1` | dev |
| R4 | `bash scripts/verify-3690.sh r4` | `docs/evidence/3690/R4-regression-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGRESSION_BUILD_EXIT=0` `REGRESSION_TEST_EXIT=0` `FIXTURE_GUARD_EXIT=0` `IMPORT_ACCEPT_ROWS=3` `IMPORT_ACCEPT_TYPES_DIRECT=3` `IMPORT_REJECT_ROWS=4` `IMPORT_REJECT_DB_ROWS=0` `IMPORT_REJECT_REASON_OK=1` `IMPORT_NO_DOWNGRADE_FAILED=1` `IMPORT_DRYRUN_DOWNGRADE_FAILED=1` `IMPORT_DRYRUN_MATCHES_RUN=1` `IMPORT_DRYRUN_IAM_CALLS=0` `IMPORT_ACCEPT_ORG_IDS_FROM_IAM=3` `IMPORT_ACCEPT_PARENT_ANCHOR_OK=1` `TEMPLATE_TYPE_DIRECT_ONLY=1` `DOC_BULK_IMPORT_IAM_FIRST=1` `DOC_BULK_IMPORT_PARENT_ANCHOR=1` `DOC_BULK_IMPORT_ROW_FAILURE=1` `DOC_BULK_IMPORT_DRYRUN=1` `DOCS_CHECK_EXIT=0` | 同左 | 任一 build/回归测试/夹具守卫非 0；#3260 旧 token 漂移；更新夹具未断言 IAM 返回 org_id 或 parent 锚 → `IMPORT_ACCEPT_ORG_IDS_FROM_IAM<3` 或 `IMPORT_ACCEPT_PARENT_ANCHOR_OK=0`；dry-run 调 IAM → `IMPORT_DRYRUN_IAM_CALLS>0`；文档缺 §4.5.4 关键句 → 对应 `DOC_BULK_IMPORT_*=0` 或 `DOCS_CHECK_EXIT=1` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3690/R1-bulk-import-iam-first.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3690/R2-bulk-import-iam-failures.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3690/R3-bulk-import-compensation.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3690/R4-regression-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3690 正文（预生产 `1.0.142 / build=4c73f2474` 实测、3 个残留网点、根因约定与期望修复）；② IAM 组织数据权威：`backend/handlers/site.go:304-472`（CreateSite 的商户锚 + `CreateOrganizationWithToken` + IAM 返回 org_id + 补偿）、`docs/spec/api/api.md:1916`（#2266 `sites.tenant_id = merchants.org_id` 且 IAM 父级同为此 org）、`docs/spec/permissions.md:479-508`（§5.4 商户 OWNER/ADMIN 建店范围）；③ 批量导入现状：`backend/services/bulk_import_orgs.go:31-307`、`backend/handlers/bulk_import.go:29-61`；④ 既有测试与夹具：`backend/handlers/site_bulk_import_type_3260_test.go`、`backend/handlers/testfixtures/db.go`（`SetupTestDB`）、`backend/testutil/role_factory.go`（`TestActor.InjectContext`）；⑤ 既有 IAM 客户端方法：`CreateOrganizationWithToken`、`DeleteOrganizationWithToken`、`DeleteOrganization`（`backend/services/iam_client.go:403-454,2146-2210`）；⑥ 证据框架：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3260.sh`、`scripts/verify-3679.sh`；⑦ 路由注册（`bash scripts/api-endpoint-check.sh --extract`）：`POST /api/admin/bulk-import/organizations` 等端点已注册，本单无端点新增。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 HEAD 与 `origin/develop` 关系并读取目标文件当前内容；`git grep -n "ImportOrganizationsCSV" -- backend` 确认调用点只有 handler 与 #3260 测试；若同区域已有其他改动或行号/结构与现状不同 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **Fixture → 状态 → 期望值推演**：R1 商户 `TenantID=shared`/`OrgID=merchantOrg`，CSV 顶层+子行，fake IAM 对空 parent 返回 400 且校验 user token/operator；dry-run 应为 created=2/failed=0/DB=0/IAM create=0，实跑 created=2/failed=0/DB=2 且 org_id=IAM 返回值、parent 链正确；R2 fake IAM 对 fail-400/403/409 返回对应错误，ok-row 成功 → total=4/created=1/failed=3/DB=1；R3 GORM Create callback 仅命中 `sites` 且 name 匹配，comp-ok 删除成功远端 0、comp-err 删除 500 远端 1 + CRITICAL 日志；R4 既有 #3260 夹具 3 accepted/4 rejected + 1 franchise downgrade、dry-run/实跑 action 一致。
- **损坏输入拒绝规则**：无商户归属（`resolveOperatorMerchantConfig` false/空）→ 403/40301 且零 IAM/零 DB；非法锚 UUID → 400/40002；空 name/非法 type/缺父/父无 org_id/topology 变更 → 行 `failed`，不写本地、不调 IAM 创建；IAM 4xx/5xx → 行 `failed`，本地 0 行、created 不增；本地写失败 → 补偿 IAM，补偿失败显式记录。
- **工具盲区与替代**：Go 编译/定向测试/证据 runner 由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 执行；静态 grep 仅验证文档与 token，不替代 runtime 证据；伪 IAM 不覆盖真实 beaconiam 的权限/名称唯一实现细节（真实语义由包契约与 fake 校验对齐，真实预生产验证属 Ops/后续，不在本单）。
- **测试夹具契约**：新增/修改的 `backend/handlers/*_test.go` 必须通过 `testfixtures.SetupTestDB(t)` 取 DB，禁止 `gorm.Open`/`sql.Open`/局部 DDL/TRUNCATE；本地失败注入只用 GORM Create callback 并 `t.Cleanup` 移除；`bash scripts/check-test-fixtures.sh` 输出 `VIOLATIONS=0`、`RESULT: PASS`。
- **Endpoint Table Rule**：本计划提及的端点均来自 `bash scripts/api-endpoint-check.sh --extract`（`POST /api/admin/bulk-import/organizations`、`GET /api/admin/bulk-import/template/organizations`、`POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`DELETE /api/merchant/sites/:id`）；不新增路由，不按 handler 名臆造路径。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 IAM 为组织权威：新建批量导入行 `sites.org_id` = IAM 返回真实 `org_id`，禁止本地随机 | Architect | 本计划已锁定（Issue 根因/约定） | 阻塞实现；实现偏离即 REJECT |
| D2 商户锚：复用 `resolveOperatorMerchantConfig`（#2247/#2266），`sites.tenant_id` 与顶层 IAM parent 均为商户根 org；无商户归属 403/40301、非法锚 400/40002 | Architect | 本计划已锁定（与 CreateSite 同口径） | 阻塞实现；不得回落共享 tenant 或猜测商户 |
| D3 父子 parent：顶层 IAM parent=商户根 org；子行 IAM parent=父网点真实 IAM org_id（批内用刚返回 org_id）；本地 `sites.parent_id`=父本地 id | Architect | 本计划已锁定（Issue 期望修复 1） | 阻塞实现 |
| D4 身份与请求体：新建行调用 `CreateOrganizationWithToken`，带当前用户 bearer token、`OperatorID`、namespace/语言/地址/CallbackURL；`AdminInfo` 保持 nil（直营网点无 OWNER，同 CreateSite 无 manager） | Architect | 本计划已锁定（Issue 期望修复 1 + 既有 CreateSite 语义） | 阻塞实现；不得改用服务凭据或修改 beaconiam |
| D5 失败与补偿：IAM 400/403/409 等行 failed + 不落本地 + created 不增；本地落库失败 best-effort 补偿删除 IAM 组织（用户 token → 403 升服务凭据一次），补偿失败 CRITICAL 日志 + 行 reason 标注 | Architect | 本计划已锁定（Issue 期望修复 1/验收要点） | 阻塞实现；不得吞错或返回成功 |
| D6 dry-run：绝不调用 IAM 创建/删除、不写本地库；确定性校验（类型/降级/父级/topology/锚）与实跑共用单一判定点并模拟批内虚拟父站点；运行期 IAM 4xx 只在实跑出现（dry-run 无法预测无副作用） | Architect | 本计划已锁定（Issue 期望修复 1 + #3260 D15 延伸） | 阻塞实现；dry-run 有 IAM/DB 副作用即 FAIL |
| D7 文档：只新增 `docs/spec/api/api.md` §4.5.4 批量导入网点契约（Core Update，先文档后代码）；不改 permissions/ui/features/iam symlink | Architect | 本计划已锁定 | 阻塞实现；缺文档核心断言即 FAIL |
| D8 验证边界：本单用一次性测试库 + fake IAM + GORM callback 注入，不写预生产/生产数据；3 个预生产残留测试网点的 DB 收口需 Owner/平台管理员单独授权，属 Ops 后续 | Architect | 本计划已锁定（Issue「Ops/清理（需单独授权）」） | 不在代码工作内执行；Work Summary 单列 Ops 事项 |
| D9 selector 标签：`WARN:CHECK_UNKNOWN_TAG docs` 为文档标签（非 index.tsv 项），按本计划登记，不改变检查集；被 cap 丢弃模块按内联最小步骤/证据覆盖，不静默跳过 | Architect | 本计划已锁定 | 记录于 Work Summary |
| D10 夹具契约：新增/修改测试只用 `testfixtures.SetupTestDB` + GORM callback 注入，不用局部 DDL/连接，`check-test-fixtures.sh` 必须 PASS | Architect | 本计划已锁定（`AGENTS.md` 测试夹具契约） | 阻塞实现 |
| D11 大小：Workload Size=L（6 个产品/测试/脚本/文档文件 + 4 条证据行 + API 契约文档） | Architect | 本计划已锁定 | `accept` 按 `size:L` 写入 |

## Out of Scope

- 不修改 beaconiam 侧 IAM 实现（如删除不存在组织的 403/404 状态码语义、`organization kind tenant requires exactly one owner` 校验行为）——Issue「可选后续（不阻塞本单）」；如需要另立 beaconiam Issue。
- 不执行预生产 `tuneloop_pre_snapshot.sites` 中 3 个 active 残留测试站点（`AUTO3646-BULK-A/B/C-20261222103204`）的清理/置 closed，该 DB 收口需 Owner/平台管理员单独授权并在 Work Summary 单独列出；不在本单代码/证据中写入数据。
- 不修改既有 `POST /api/merchant/sites`、`PUT /api/merchant/sites/:id`、`DELETE /api/merchant/sites/:id` 行为与 #3260 `sites.type` 枚举语义（仅回归验证）。
- 不修改批量导入前端页面/`contract` 展示（`frontend-pc/src/pages/SiteBulkImport.jsx` 无新控件/交互；`BulkImportDetail.reason` 现有表格直接显示失败原因）。
- 不修改批量导入账户端点（`POST /api/admin/bulk-import/accounts`）与人员导入逻辑。
- 不新增 `merchant_id` 形式的平台代建/跨商户批量导入参数；批量导入仍仅服务有商户归属的商户 OWNER/ADMIN（与 CreateSite 默认路径一致）。
- 不新增数据库迁移/表结构变更（`sites.org_id`/`parent_id`/`tenant_id` 已存在）；不改 IAM 客户端既有方法签名与路由表。
- 不自动修复历史上已被旧实现写入随机 `org_id` 的存量站点；如需修复另立数据修复 Issue 并获 Owner 授权。

### Workload

- Size: L
- Basis: 2 个后端生产文件（`bulk_import_orgs.go` IAM-first 重构 + `bulk_import.go` 商户锚/身份传递）+ 1 个既有测试更新 + 1 个新测试文件（3 个场景/11 个 subcase/token 群）+ 1 个证据 runner（4 条证据行）+ 1 个核心 API 文档章节 + plan/evidence/pre-ready 文件；含 API 契约与跨 handler/service 身份链路，故 L
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/services/bulk_import_orgs.go`
- `backend/handlers/bulk_import.go`
- `backend/handlers/site_bulk_import_type_3260_test.go`
- `backend/handlers/site_bulk_import_iam_3690_test.go`
- `scripts/verify-3690.sh`
- `docs/spec/api/api.md`

证据产物：

- `docs/evidence/3690/plan.md`
- `docs/evidence/3690/R1-bulk-import-iam-first.txt`
- `docs/evidence/3690/R2-bulk-import-iam-failures.txt`
- `docs/evidence/3690/R3-bulk-import-compensation.txt`
- `docs/evidence/3690/R4-regression-docs.txt`
- `docs/evidence/3690/evidence.json`
- `docs/evidence/3690/pre-ready-3690.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

