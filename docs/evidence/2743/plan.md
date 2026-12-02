## Accepted Plan — #2743 [Bug] 删网点后 IAM 组织残留：调用 /namespaces/:id/organizations/:org_id（IAM 无此路由）且 404 被静默吞掉

Tags: code:go bug

来源：预生产实测（`1.0.108 / bdf6e0b8f` + `beaconiam f45888d`）：删网点接口返回 `200 {"deleted":true}`，
但 IAM 组织仍在；`journalctl` 显示 `DeleteOrganizationWithToken returned status 404`。本单收口
「删网点 → IAM 组织同步停用 + 失败显式化」，并补一次只读孤儿清单。

### Rev 2 — plan_delta 补登（来源：Escalation Packet，needMore）

`/work` 在 pre-ready P5 全量 gate 实测发现 `TestTransitBackfill2552_UpdateFailureCompensated` 新增失败：
`#2552` 回填的 fake IAM 只在**上游不存在的** namespaced 路由上统计删除次数，本单把
`DeleteOrganization` 路径修正为 `DELETE /api/v1/organizations/{id}` 后，补偿删除真实发生但计数器不自增。
即「实现正确、夹具过期」。Rev 2 补登四项（实现面只多改一个夹具分支）：

1. `### Files` 增 `backend/services/transit_site_org_backfill_2552_test.go`（P6 变更文件申报）。
2. 「被翻转的既有断言」表增 1 行，合计由「0 处」改为「1 处」。
3. 新增矩阵行 **R6**（+ G0 / Evidence Contract / Artifact Provenance / 脚本 `r6`），把该夹具翻转变成
   可确定性复现的证据，而不是只依赖 P5 全量 gate。
4. `### Input Truth & Tool Preflight` 补「全量 gate 口径」（串行化避免跨包共享测试库噪声）与
   「已知 baseline 噪声」两条，避免下一轮把既有噪声误判为 NEW failure。

生产代码 `backend/services/transit_site_org_backfill.go` **不改**（补偿逻辑本身正确）。

### Rev 3 — plan_delta 补登（来源：Escalation Packet，needMore）

Rev 2 修好 `services` 侧夹具后，P5 全量 gate（`HEAD=f2ea83179` / baseline `810a2ff8b`）再现**同类**失败：
`TestTransitSiteCreate2552_OrphanCompensated`。`backend/handlers/transit_site_admin_2552_test.go` 的
`transitIAMRecorder` 同样只在**上游不存在**的 `namespaces/.../organizations/` 分支累加 `f.deletes`；
路径修正后补偿删除落在 `/api/v1/organizations/` 分支（该 handler 只处理 `parts[1]=="users"`，DELETE 走兜底 200），
计数不自增 → `ORPHAN_ORG_COMPENSATED=0`。这与 Rev 2 已裁定的 `#2552` 回填夹具**完全同构**：实现正确、夹具过期。

Rev 3 补登（实现面只多改一个夹具分支，生产代码 `backend/handlers/site.go`（`compensateSiteOrg2649`）
与 `backend/services/iam_client.go` 不动）：

1. `### Files` 增 `backend/handlers/transit_site_admin_2552_test.go`（P6 变更文件申报）。
2. 「被翻转的既有断言」表增 1 行，合计由「1 处」改为「2 处」。
3. 新增矩阵行 **R7**（+ G0 / Evidence Contract / Artifact Provenance / 脚本 `r7`），把该夹具翻转变成
   定向、确定性、可 grep 的证据，而不是只依赖 P5 全量 gate。
4. `### Input Truth & Tool Preflight` 增「同类扫描」，登记全仓四个 `deletes` 计数的归属
   （2 处需翻转、2 处保持），避免下一轮再被 P5 逐个暴露。

### 根因（代码为据，`origin/develop` 2026-12-01）

| # | 事实 | 依据 |
|---|---|---|
| 1 | tuneloop 调 `DELETE /api/v1/namespaces/{ns}/organizations/{org}`（两条删除入口都是这个路径） | `backend/services/iam_client.go:446`（服务凭据）、`backend/services/iam_client.go:1757`（调用者令牌） |
| 2 | beaconiam 只注册 `DELETE /organizations/:id`；`namespaces/:id/*` 只有 `POST .../organizations`，**无 DELETE 子路由** → 该路径恒 404 | `~/beaconiam cmd/api/main.go:300`、`cmd/api/main.go:318-320`（#515 只补了创建别名） |
| 3 | IAM 删除失败只打日志、继续返回 200/`deleted:true` | `backend/handlers/site.go:897-905`（无 return） |
| 4 | 删除顺序是「先本地 `status=closed` → 再 IAM」，IAM 失败后本地已不可回退 | `backend/handlers/site.go:875`（本地写）先于 `site.go:897`（IAM） |
| 5 | beaconiam `DELETE /organizations/:id` 是**软删除**（`is_active=false`），`GET /organizations/:id` 仍 200 | `~/beaconiam internal/handler/org_handler.go:738-762`、`docs/api.md` §10「停用组织（软删除）」 |
| 6 | 该删除路由要求 `PermissionOwner`；商户管理员令牌在 IAM 是 `ADMIN` → 修好路径后会拿到 403，必须用「用户令牌 → 服务凭据」升级（与 #2457 改名同构） | `~/beaconiam cmd/api/main.go:300` + `internal/middleware/permission.go:28-67`；对照 `backend/handlers/site.go:713-737` |
| 7 | 同一坏路径还被**建网点孤儿补偿**复用：本地落库失败时应删掉刚建的 IAM 组织，实际一直 404，补偿静默失效 | `backend/handlers/site.go:211-235`（`compensateSiteOrg2649`，调用点 `site.go:547`）、`backend/handlers/transit_site_admin.go:180`、`backend/services/transit_site_org_backfill.go:161,172` |
| 8 | `DeleteSite` **缺锚点网点守卫**（`sites.org_id == sites.tenant_id`）：改名入口已有该守卫，删除入口没有。修好 IAM 调用后，删锚点网点会**停用商户/命名空间根组织** | `backend/handlers/site.go:679-685`（改名守卫）vs `backend/handlers/site.go:811-906`（删除无守卫） |
| 9 | 路径契约修正会**翻转** `#2552` 回填夹具（Rev 2 实证）：该夹具只在 `namespaces/.../organizations/` 上 `deletes++`，新契约请求落在 `/api/v1/organizations/{id}` 兜底分支 → 补偿真实发生但断言 `UPDATE_FAILURE_COMPENSATED=0` | `backend/services/transit_site_org_backfill_2552_test.go:166-173`（old branch）、`:361-364`（断言）；P5 实测记录见 Escalation Packet |
| 10 | 路径契约修正同样**翻转** `#2552` 建站补偿夹具（Rev 3 实证）：`transitIAMRecorder` 只在 `namespaces/.../organizations/` 分支累加 `f.deletes`，新契约请求落到 `/api/v1/organizations/` 分支（只处理 `parts[1]=="users"`，DELETE 走兜底 200）→ 补偿真实发生但断言 `ORPHAN_ORG_COMPENSATED=0` | `backend/handlers/transit_site_admin_2552_test.go:145-160`（旧分支）、`:94-120`（org handler）、`:568-586`（断言）；P5 实测见 Rev 3 Escalation Packet |

**结论**：路径契约错（维度 1）+ 失败静默（红线）+ 顺序颠倒（本地先行）+ 权限升级缺失，
四者叠加导致「每次都返回成功、IAM 一直在留孤儿」。修复必须同时收口这四点，
否则只改路径会从「静默 404」变成「永久 403」；同时必须唤醒复用同一坏路径的两个夹具（根因 9/10）。

### 范围与语义修正（Architect 分析阶段）

1. **Issue 验收 1「删网点后 `GET /api/v1/organizations/:id` 返回 404」不可达成**：beaconiam 的 DELETE
   是软停用（`is_active=false`），GET 仍 200。本单把该判据重述为「IAM 组织 `is_active=false`」
   （Decision Lock D1），并在孤儿清单里断言「active 孤儿组织 = 0」。
2. **新增必做安全守卫**：`sites.org_id == sites.tenant_id` 的锚点网点禁止删除（400/40002），
   与改名入口同口径。不加守卫 = 修好路径后可直接停用商户根组织（比原缺陷更危险）。
3. **补偿链路同批收口**：`compensateSiteOrg2649` 与删除入口共用同一个「删组织」辅助函数
   （含服务凭据升级），否则补偿仍会 403 静默失败。
4. **孤儿清理是运维侧动作**：只读清单由本单交付（`--iam-orphan-orgs`），清理需 Owner 授权 +
   预生产/生产数据操作（红线：AI 不直接改库），作为部署侧待办在收口时登记。
5. **（Rev 2）`#2552` 回填夹具属「过期夹具」**：它建模的路由上游从未注册。本单随路径契约翻转其
   DELETE 计数分支（D8），生产代码 `transit_site_org_backfill.go` 不动；翻转以 R6 定向证据锁定。
6. **（Rev 3）`#2552` 建站补偿夹具同属「过期夹具」**：与第 5 条同构（建模上游不存在的路由）。本单
   随路径契约翻转其 DELETE 计数分支（D9），生产代码 `backend/handlers/transit_site_admin.go` 不动；
   翻转以 R7 定向证据锁定（红绿实证见 Rev 3 Escalation Packet：缺陷版 `ORPHAN_ORG_COMPENSATED=0`、
   修复版 `=1`）。

### 变更点

1. **services：删除路径契约 + 可判别错误** `backend/services/iam_client.go`
   - `DeleteOrganization(orgID)` / `DeleteOrganizationWithToken(token, orgID)` 改为
     `DELETE /api/v1/organizations/{orgID}`，**不再调用 `getNamespaceID()`**（少一次 IAM 往返、少一类配置失败）。
   - 状态码映射（与 `updateOrganizationName` 同口径）：
     - `200/204` → `nil`；
     - `401/403` → `fmt.Errorf("%w: %s", ErrIAMForbidden, body)`（供 handler 服务凭据升级）；
     - `404` 且 `IAMEndpointMissing(404, body)` → `&IAMClientHTTPError{Op:"DeleteOrganization", Status:404}`（端点缺失，handler 分流 500/50015）；
     - `404` 业务信封 → `fmt.Errorf("%w: %s", ErrIAMOrgNotFound, body)`（删除语义幂等：调用方视作已删除）；
     - 其它 → `&IAMClientHTTPError{Op:"DeleteOrganization", Status:n, Body:body}`（交由 `ClassifyIAMFailure`：5xx→502/50200、其余→500/50015）。
   - `Organization` 增 `IsActive bool \`json:"is_active"\``（只读清单用；beaconiam 列表/详情都返回该字段）。
2. **handlers：唯一「删组织」入口** 新文件 `backend/handlers/iam_org_delete.go`
   - `deleteIAMOrganization(c *gin.Context, iamClient *services.IAMClient, orgID string, allowServiceFallback bool) error`：
     无令牌 → 服务凭据；有令牌 → 用户令牌，`ErrIAMForbidden` 且 `allowServiceFallback` → 服务凭据重试一次并记审计日志。
     **禁止**在其它 handler 复制这段升级逻辑（Decision Lock D2）。
3. **handlers：`DeleteSite` 改为 IAM 权威先行 + 失败显式化** `backend/handlers/site.go`
   - 先按 `id + tenant_id` 载入 site（不存在 → 404/40400，与现状一致）；保留既有守卫（子网点/在库/在租/成员）。
   - 新增锚点守卫：`TrimSpace(site.OrgID) == TrimSpace(site.TenantID)` → `400/40002`「该网点是商户/命名空间锚点网点，禁止删除」。
   - `site.OrgID == ""` → 跳过 IAM 并 `WARN` 日志（保持历史兼容，不阻塞）。
   - IAM 删除（在本地写之前）：
     - `ErrIAMOrgNotFound`（业务 404 → 已删除）→ 记 INFO，继续本地写（幂等）；
     - `iamEndpointMissingFailure(err)` → `500/50015` + 固定文案（不可重试）；
     - 其它 → `respondIAMFailure(c, err, iamFailureTexts{Transient:"网点未删除：身份服务暂不可用，请稍后重试", UserActionAsConfig:true})`（502/50200、409/40900、500/50015）；
     - **任何 IAM 失败都不写本地**（site 保持原状态，前端重试即可）。
   - IAM 成功后写本地 `status=closed`：写失败 → `500/50000` +「IAM 已停用该网点组织，本地同步失败，请重试」（重试幂等）。
4. **handlers：建网点补偿复用同一入口** `backend/handlers/site.go`
   - `compensateSiteOrg2649` 改为接收 `*gin.Context`，内部调用 `deleteIAMOrganization(..., allowServiceFallback=true)`；
     失败仍只记 CRITICAL、不改对外 409 语义（#2649 契约不变）。
5. **services：只读孤儿组织清单** 新文件 `backend/services/iam_orphan_orgs.go`
   - `ComputeOrphanOrgs(referenced []string, iam []IAMOrgRef) []OrphanOrgRow`：候选 = IAM 侧 `is_active=true`、
     `is_primary=false`、且 id 不在 `sites.org_id ∪ merchants.org_id`；输出按 name、id 稳定排序。
   - `RunIAMOrphanOrgReport(db)`：**只读**，打印 `ORPHAN_ORG: id=<id> name=<name>` 与末行 `ORPHAN_ORG: <count>`；无任何写路径。
   - `backend/main.go` 增只读 CLI flag `--iam-orphan-orgs`（与 `--site-name-drift` 同构）。
6. **测试**
   - `backend/services/iam_client_delete_org_2743_test.go`：请求路径逐字断言（服务凭据 / 用户令牌两路）、
     403→`ErrIAMForbidden`、业务 404→`ErrIAMOrgNotFound`、传输层 404→`IsEndpointMissing()=true`、500→`IAMClientHTTPError`。
   - `backend/handlers/site_delete_iam_2743_test.go`：生产入口 7 个用例（成功 / 瞬时失败 / 403 升级 /
     端点缺失 / 业务 404 幂等 / 锚点守卫 / 未绑定组织）。
   - `backend/handlers/site_name_unique_2455_test.go`：`fakeIAMSite2455` **增**旋钮（`deleteStatus`、
     `deleteUserTokenStatus`、`deletePaths`、`deleteAuths`），零值 = 现有行为逐字不变。
   - `backend/services/iam_orphan_orgs_2743_test.go`：纯函数 4 类断言（active 未引用列入 / inactive 排除 /
     primary 排除 / 已引用排除）+ 稳定排序。
   - **（Rev 2）`backend/services/transit_site_org_backfill_2552_test.go`**：`backfillIAMRecorder.newServer` 的
     `/api/v1/organizations/` handler 增 `case r.Method == http.MethodDelete: f.deletes++; w.WriteHeader(http.StatusNoContent)`
     —— 让 fake 按上游真实契约计数；既有 namespaced 分支保留为历史形状（新代码不再命中）。
     生产代码 `backend/services/transit_site_org_backfill.go` **不改**。
    - **（Rev 3）`backend/handlers/transit_site_admin_2552_test.go`**：`transitIAMRecorder.newServer` 的
      `/api/v1/organizations/` handler 增 DELETE 分支（`len(parts)==1` 时 `f.deletes=append(f.deletes, parts[0])`
      并回 204）；既有 namespaced 分支保留为历史形状（新代码不再命中）。
      生产代码 `backend/handlers/transit_site_admin.go` **不改**。
7. **证据执行器** `scripts/verify-2743.sh`（r1–r7，provenance 首行 + TOKEN 断言）
   - 新增 `row_r6`：`( cd backend && run_heavy go test ./services -run '^TestTransitBackfill2552_' -count=1 -v )`，
     抽取 TOKEN + 追加 `FIXTURE_GOFMT=<0|1>`（`gofmt -l backend/services/transit_site_org_backfill_2552_test.go` 行数）。
   - 新增 `row_r7`：`( cd backend && run_heavy go test ./handlers -run '^TestTransitSiteCreate2552_OrphanCompensated$' -count=1 -v )`，
     抽取 TOKEN + 追加 `FIXTURE_GOFMT=<0|1>`（`gofmt -l backend/handlers/transit_site_admin_2552_test.go` 行数）。
8. **文档（Core Update）** `docs/spec/api/api.md` §4.5.3 删除网点补 IAM 契约（见 `## Core Update`）。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/site_org_compensation_2649_test.go`（`ORG_DELETE_CALLS=1` / `NEG_*`） | 补偿删除计 1 次、失败不改对外 409 | **保持**（该夹具用注入旋钮而非 URL 匹配，路径收窄不影响） | 本单只改路径与升级方式，不改补偿语义（#2649 契约不动） |
| `backend/handlers/merchant_setup_test.go`（删除有在租乐器的网点） | 命中 40003，不进入 IAM | **保持** | 守卫顺序不变（守卫仍在 IAM 之前） |
| `backend/services/iam_client_update_org_2457_test.go` 等同包改名/jwt 测试 | 既有断言 | **保持** | 只改删除方法，未触碰改名与解析 |
| `backend/handlers/site_name_unique_2455_test.go`（fake DELETE 分支） | `strings.Contains(path,"/organizations/")` 命中即计删除 | **保持语义，仅加旋钮** | 该匹配对新旧路径都成立（`strings.Contains`），零值等价旧行为 |
| `DeleteSite` 的「IAM 失败仍 200」 | 无既有测试断言（缺陷未被覆盖） | 新增 `502/50200`、`500/50015`、幂等 404 三类分支 | 本单修复目标；无测试被翻转 |
| **（Rev 2）** `backend/services/transit_site_org_backfill_2552_test.go`（`backfillIAMRecorder.newServer` 的 DELETE 计数分支） | 删除请求仅在 `/api/v1/namespaces/.../organizations/` 上 `deletes++` | 删除请求按 `DELETE /api/v1/organizations/{id}` 计数（新上游契约），断言 `UPDATE_FAILURE_COMPENSATED=1` 语义不变 | 补偿逻辑未变，只是请求路径随上游契约修正；该夹具建模的是**上游不存在的路由**（过期夹具），不属实现缺陷 |
| **（Rev 3）** `backend/handlers/transit_site_admin_2552_test.go`（`transitIAMRecorder` 的 DELETE 计数分支） | 删除请求仅在 `/api/v1/namespaces/.../organizations/` 上 `f.deletes=append(...)` | 删除请求按 `DELETE /api/v1/organizations/{id}` 计数（上游真实契约），断言 `ORPHAN_ORG_COMPENSATED=1` / `SITE_ROWS_ON_FAILURE=0` / `CREATE_STATUS=500` 语义不变 | 补偿逻辑未变，只是请求路径随上游契约修正；该夹具建模的是**上游不存在的路由**（过期夹具），与 Rev 2 行同构，不属实现缺陷 |
| **合计翻转既有断言：2 处**（`services/transit_site_org_backfill_2552_test.go` 与 `handlers/transit_site_admin_2552_test.go` 的删除计数匹配路径；其余保持，新增分支不计入） | — | — | 反向证据：修复前夹具形态下同一命令分别得 `UPDATE_FAILURE_COMPENSATED=0`（Rev 2 Packet / P5）与 `ORPHAN_ORG_COMPENSATED=0`（Rev 3 Packet / P5） |

### Reachability

- 入口（用户面）：PC「网点管理 → 删除」→ `DELETE /api/merchant/sites/:id`（`backend/main.go:554`，
  `RequireSysPerm(SysPermOrganizationDelete)`）→ `SiteHandler.DeleteSite`。
- 前置 1（调用者持有 bit 14）：`services.AllRoleTemplates["merchant_admin"].SysPermBits` 含 14
  （`backend/services/role_templates.go:30`）；namespace_admin / sys_admin 不含 14，故实际只有商户管理员可达。
- 前置 2（用户令牌在 IAM 是 ADMIN → DELETE 需 OWNER）：`~/beaconiam internal/middleware/permission.go:53-67`
  映射 ADMIN→`PermissionAdmin` < `PermissionOwner` ⇒ 必须升级到服务凭据（NAMESPACE_ADMIN→PermissionOwner）。
  该结论由 R2 升服用例（403→服务凭据→200）实证，而非仅靠阅读。
- 前置 3（`site.OrgID` 非空且非锚点）：预生产实测存在非空 org_id（问题单日志），锚点分支由 R2 用例覆盖。
- 前置 4（孤儿清单可达）：`ListOrganizations()` 用服务凭据返回命名空间全量组织（含 `is_active`），
  `sites.org_id` / `merchants.org_id` 为本地引用集合（`services/site_name_drift.go` 同源查询）。
- 前置 5（Rev 2 夹具可达）：`ApplyTransitSiteOrgBackfill` 的补偿分支（`transit_site_org_backfill.go:161,172`）
  由真实 PG 条件更新失败注入（`createOrgID=not-a-uuid-2552` → PG 22P02）触发，非 mock 直调。
- 前置 6（Rev 3 夹具可达）：`POST /api/admin/transit-sites` → `CreateTransitSite`
  （`backend/handlers/transit_site_admin.go:180` 补偿调用点）的补偿分支，由**真实 PG** 插入失败注入
  （`name` 长度 300 > `varchar(255)`）触发；返回 500 且 `sites` 无残留行，非 mock 直调。
- 结论：**REACHABLE**（生产入口 + 权限位 + IAM 令牌语义 + 回填补偿分支均由测试/代码双向固定）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 删除组织路径契约与可判别错误 | `backend/services/iam_client.go` `backend/services/iam_client_delete_org_2743_test.go` | `bash scripts/verify-2743.sh r1` | fake IAM 200 / 403 / 业务 404 / 传输层 404 / 500 五轮 | backend（services 集成） | 两路请求路径逐字为 `/api/v1/organizations/<org>`，`namespaces/%s/organizations/%s` 出现次数 0；403→`ErrIAMForbidden`；业务 404→`ErrIAMOrgNotFound`；传输层 404→`IsEndpointMissing()=true`；500→`*IAMClientHTTPError` | R1 |
| R2 删网点生产入口：IAM 先行 + 失败显式化 + 锚点守卫 | `backend/handlers/site.go` `backend/handlers/iam_org_delete.go` `backend/handlers/site_delete_iam_2743_test.go` `backend/handlers/site_name_unique_2455_test.go` | `bash scripts/verify-2743.sh r2` | fake IAM：成功 / 500 / 用户令牌 403（服务凭据 200）/ 端点缺失 404 / 业务 404 / 锚点网点 / 未绑定组织 七轮 | backend（handler 集成） | 成功：`200/20000` + `sites.status=closed` + IAM 删除 1 次；500：`502/50200` + 本地仍 active；403→升级后 `200` 且服务凭据调用 1 次；端点缺失：`500/50015` + 固定文案且本地不变；业务 404：`200` 幂等 + 本地 closed；锚点：`400/40002` + IAM 调用 0；未绑定组织：`200` + IAM 调用 0 | R2 |
| R3 删除入口唯一化（结构不变量） | `backend/handlers/iam_org_delete.go` `backend/handlers/site.go` `backend/services/iam_client.go` | `bash scripts/verify-2743.sh r3` | 修后源码树（排除 `_test.go`）静态扫描 | backend（static） | `NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、`SITE_DELETE_HELPER_USES=2`、`USER_TOKEN_DIRECT_DELETES=0`；输出为空表示无第二套升级实现 | R3 |
| R4 只读孤儿组织清单 | `backend/services/iam_orphan_orgs.go` `backend/services/iam_orphan_orgs_2743_test.go` `backend/main.go` | `bash scripts/verify-2743.sh r4` | 纯函数夹具：active 未引用 / inactive 未引用 / primary / 已引用 | backend（services 单测 + CLI 接线） | active 未引用被列出、inactive/primary/已引用全部排除、输出稳定排序；`CLI_FLAG_WIRED=1`；报告无写路径 | R4 |
| R5 构建 / 格式化 / 编译冒烟 / api.md 契约 | `backend/services/iam_client.go` `docs/spec/api/api.md` | `bash scripts/verify-2743.sh r5` | 修后干净树（fix commit） | backend + docs | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、api.md 删除网点章节含 IAM 先行/错误映射/锚点守卫三段 | R5 |
| R6（Rev 2）#2552 回填补偿夹具随路径契约翻转 | `backend/services/transit_site_org_backfill_2552_test.go` `scripts/verify-2743.sh` | `bash scripts/verify-2743.sh r6` | fake IAM `/api/v1/organizations/{id}` 收到 DELETE → 204；seed 夹具：一次 dry-run + 一次条件更新失败注入（`createOrgID=not-a-uuid-2552`） | backend（services 集成） | 定向用例集（脚本内按 `TestTransitBackfill2552_` 正则过滤）全绿：`UPDATE_FAILURE_COMPENSATED=1`、`UPDATE_FAILURE_UNTOUCHED=1`、`UPDATE_FAILURE_EXPLICIT=1`、`DRYRUN_IAM_CREATES=0`、`FIXTURE_GOFMT=0`、`GO_TEST_EXIT=0` | R6 |
| R7（Rev 3）#2552 建站补偿夹具随路径契约翻转 | `backend/handlers/transit_site_admin_2552_test.go` `scripts/verify-2743.sh` | `bash scripts/verify-2743.sh r7` | fake IAM `/api/v1/organizations/{id}` 收到 DELETE → 204 且计数；夹具：`ghostTenant` + 超长 `name`（300 字符）注入本地落库失败 | backend（handler 集成，真实 PG） | 定向用例（脚本内 `^TestTransitSiteCreate2552_OrphanCompensated$` 过滤）全绿：`ORPHAN_ORG_COMPENSATED=1`、`SITE_ROWS_ON_FAILURE=0`、`CREATE_STATUS=500`、`FIXTURE_GOFMT=0`、`GO_TEST_EXIT=0` | R7 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | httptest fake IAM：`DELETE /api/v1/organizations/:id` 依次回 200、403、404`{"error":"organization not found"}`、404`{"message":"Not Found"}`、500 | `IAMClient.DeleteOrganization` 与 `DeleteOrganizationWithToken`（services 层） | `docs/evidence/2743/R1-iam-delete-client.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`PATH_SERVICE_OK=1`、`PATH_USER_OK=1`、`NAMESPACED_DELETE_PATH=0`、`FORBIDDEN_SENTINEL=1`、`BIZ404_SENTINEL=1`、`SVC404_ENDPOINT_MISSING=1`、`SVC500_TYPED=1`、`R1_CASES=5`、`R1_FAIL=0`、`R1_OK=1` | 路径仍含 `namespaces/`、或 403 不映射 `ErrIAMForbidden`、或业务 404 与端点缺失不可判别 → FAIL |
| R2 | 一次性 PG（`127.0.0.1:15433`）+ `fakeIAMSite2455`；tenant/site（`org_id`≠`tenant_id`）/操作者（bit 14）齐备；七轮 DELETE | `DELETE /api/merchant/sites/:id` | `docs/evidence/2743/R2-site-delete.txt` | `DEL_HTTP=200`、`DEL_IAM_CALLS=1`、`DEL_PATH_OK=1`、`DEL_LOCAL_STATUS=closed`、`DEL_FAIL_HTTP=502`、`DEL_FAIL_CODE=50200`、`DEL_FAIL_LOCAL_STATUS=active`、`DEL_ESC_USER_CALLS=1`、`DEL_ESC_SVC_CALLS=1`、`DEL_EM_HTTP=500`、`DEL_EM_CODE=50015`、`DEL_EM_LOCAL_STATUS=active`、`DEL_BIZ404_HTTP=200`、`DEL_ANCHOR_HTTP=400`、`DEL_ANCHOR_CODE=40002`、`DEL_ANCHOR_IAM_CALLS=0`、`DEL_NOORG_IAM_CALLS=0`、`DEL_CASES=7`、`DEL_CASES_FAIL=0`、`R2_OK=1` | IAM 失败仍回 200、或失败后本地被写成 closed、或 403 直接对外报错不升级、或删除锚点网点、或删未绑定组织网点时仍调 IAM → FAIL |
| R3 | 修后源码树 `backend/handlers/**/*.go`、`backend/services/iam_client.go`（排除 `_test.go`） | `bash scripts/verify-2743.sh r3` | `docs/evidence/2743/R3-wiring.txt` | `NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、`SITE_DELETE_HELPER_USES=2`、`USER_TOKEN_DIRECT_DELETES=0`、`R3_OK=1` | 任一 handler 直接调 `DeleteOrganizationWithToken`（重复升级实现）、或残留 namespaced 删除路径 → FAIL |
| R4 | 纯函数夹具：IAM 4 条组织（active 未引用 / active 已引用 / inactive 未引用 / primary 未引用） | `ComputeOrphanOrgs`（`RunIAMOrphanOrgReport` 的唯一比较核心） | `docs/evidence/2743/R4-orphan-report.txt` | `ORPHAN_ACTIVE_LISTED=1`、`ORPHAN_REFERENCED_EXCLUDED=1`、`ORPHAN_INACTIVE_EXCLUDED=1`、`ORPHAN_PRIMARY_EXCLUDED=1`、`ORPHAN_ORDER_STABLE=1`、`ORPHAN_CASES=5`、`ORPHAN_FAIL=0`、`CLI_FLAG_WIRED=1`、`R4_OK=1` | inactive/primary/已引用组织被列入，或排序不稳定，或 CLI 未接线 → FAIL |
| R5 | 修后干净树（fix commit；`TMPDIR`/`GOCACHE` 落 home 侧缓存） | `bash scripts/verify-2743.sh r5`（`go build ./...`、`gofmt -l`、`go test ./... -run '^$'`、api.md 结构断言） | `docs/evidence/2743/R5-build-docs.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DELETE_IAM_FIRST=1`、`API_DELETE_ERROR_MAP=1`、`API_DELETE_ANCHOR_GUARD=1`、`R5_OK=1` | 任一 `≠0`，或 api.md 删除网点章节未写 IAM 先行/错误映射/锚点守卫 → FAIL |
| R6（Rev 2） | 一次性 PG（`127.0.0.1:15433`，`tuneloop_test_local`）+ `backfillIAMRecorder{primary=<uuid>, createOK:true, createOrgID:"not-a-uuid-2552"}`；seed 4 站点（`seedBackfillFixture`）；fake 的 `/api/v1/organizations/` handler 对 DELETE 回 204 并 `deletes++` | `ApplyTransitSiteOrgBackfill`（生产回填实现，条件更新失败 → 补偿删除）+ `IAMClient.DeleteOrganization`（生产删除实现） | `docs/evidence/2743/R6-backfill-compensation.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`UPDATE_FAILURE_COMPENSATED=1`、`UPDATE_FAILURE_UNTOUCHED=1`、`UPDATE_FAILURE_EXPLICIT=1`、`DRYRUN_IAM_CREATES=0`、`FIXTURE_GOFMT=0`、`GO_TEST_EXIT=0`、`R6_OK=1` | 夹具仍只按 `/api/v1/namespaces/.../organizations/` 计数（修复前形态）→ `UPDATE_FAILURE_COMPENSATED=0` → FAIL；夹具文件未 gofmt → `FIXTURE_GOFMT≠0` → FAIL |
| R7（Rev 3） | 一次性 PG（`127.0.0.1:15433`，`tuneloop_test_local`）+ `transitIAMRecorder{primaryID:<uuid>, createMode:"ok", primaries:1}`；`ghostTenant=<uuid>` + `name=strings.Repeat("长",300)`（`sites.name varchar(255)` 插入失败）；fake 的 `/api/v1/organizations/` handler 对 DELETE 回 204 并记录 org id | `POST /api/admin/transit-sites`（`CreateTransitSite` → `compensateSiteOrg2649` → `deleteIAMOrganization`）+ `IAMClient.DeleteOrganization` | `docs/evidence/2743/R7-create-orphan-compensation.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`ORPHAN_ORG_COMPENSATED=1`、`SITE_ROWS_ON_FAILURE=0`、`CREATE_STATUS=500`、`FIXTURE_GOFMT=0`、`GO_TEST_EXIT=0`、`R7_OK=1` | 夹具仍只按 `/api/v1/namespaces/.../organizations/` 计数（修复前形态）→ `ORPHAN_ORG_COMPENSATED=0` → FAIL；本地落库失败却留下 `sites` 行（`SITE_ROWS_ON_FAILURE>0`）→ FAIL；对外状态码非 500（补偿被当成成功）→ FAIL；夹具文件未 gofmt → FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：上游契约以 `~/beaconiam origin/main` 为准——`cmd/api/main.go:300`
  `DELETE /api/v1/organizations/:id`（`RequirePermission(PermissionOwner)`）、`internal/handler/org_handler.go:738-762`
  （软停用 `is_active=false`）、`docs/api.md` §10「停用组织（软删除）」。本地行为以下文列出的
  `origin/develop` 行号为准（分析时 HEAD `810a2ff8b`）。
- **前置核对**：开工前 `bash ~/.config/opencode/scripts/plan-source.sh --issue 2743 --fresh`；
  `grep -n "func IAMEndpointMissing" backend/services/iam_failure.go` 与
  `grep -n "func iamEndpointMissingFailure" backend/handlers/iam_failure.go` 双向确认
  （两处判据本单只消费，不新建）。
- **差异核对**：`grep -c "namespaces/%s/organizations/%s" backend/services/iam_client.go` 现为 2（坏路径两处），
  修后必须为 0；`grep -c "DeleteOrganization" backend/handlers/*.go`（非测试）现为 3 处调用点，
  修后仍有 3 处，但只有 1 处保留用户令牌语义（`iam_org_delete.go`）。
- **（Rev 2）夹具差异核对**：`grep -n "MethodDelete" backend/services/transit_site_org_backfill_2552_test.go`
  修后应命中 2 处（历史 namespaced 分支 + `/api/v1/organizations/` 新分支），且 `deletes++` 位于新分支；
  `git status --porcelain backend/services/transit_site_org_backfill.go` 必须为空（生产代码不改）。
- **（Rev 3）夹具差异核对**：`grep -n "MethodDelete" backend/handlers/transit_site_admin_2552_test.go`
  修后应命中 2 处（历史 namespaced 分支 + `/api/v1/organizations/` 新分支），且 `f.deletes` 追加位于新分支；
  `git status --porcelain backend/handlers/transit_site_admin.go` 必须为空（生产代码不改）。
- **（Rev 3）同类扫描**（`grep -rln "deletes\|deleteStats" backend --include='*_test.go'`，四个计数器逐个归属）：
  `services/transit_site_org_backfill_2552_test.go`（R6 翻转）、`handlers/transit_site_admin_2552_test.go`（R7 翻转）、
  `handlers/site_name_unique_2455_test.go`（按 `deletePaths`/`deleteStatus` 旋钮记录全部 DELETE 路径，路径收窄不影响 → 保持）、
  `handlers/site_org_compensation_2649_test.go`（`deleteStats()` 只计次数不匹配路径 → 保持）。
  其余命中项（`handlers/user_id_photos_test.go`、`handlers/pending_order_test.go`）仅为注释里的英文单词，与 IAM 删除无关。
  结论：URL 匹配型计数器共 2 处，均已登记翻转行，无第三处。
- **损坏输入拒绝**：空 `orgID` → services 层直接返回错误（不拼路径）；`site.OrgID == ""` → 跳过 IAM；
  业务 404 与传输层 404 互斥判定（`IAMEndpointMissing` 只看信封，禁止字符串匹配）。
- **工具盲区（披露）**：① 本地失败注入（IAM 停用成功但本地 UPDATE 失败）无夹具，该分支靠代码审查 +
  500/50000 文案约定，不进入 R2 断言；② 预生产真机删除属部署侧验证（见 Out of Scope），本机以 fake IAM 为证；
  ③ `iam_orphan_orgs` 的 CLI 端到端需真实 IAM + DB，本单只断言纯函数 + flag 接线。
- **（Rev 2）全量 gate 口径**：P5 全量 gate 统一用 `cd backend && go test ./... -p 1 -timeout 30m`
  （仍是全量，仅串行化），基线跑与修后跑必须同一条命令。原因：`TestTransitBackfill2552_DryRunApplyIdempotentMembers`
  与 `TestWarningWebhookRouting` 在默认并行（`-p=NumCPU`）下因 `handlers` 的 TRUNCATE 与 `services`
  查询共享测试库互相干扰而偶发失败，`-p 1` 下稳定通过；该噪声与本单改动无关。
- **（Rev 2）已知 baseline 噪声**：`backend/database` 的 `TestTenantIDP4Batch1MigrationUp/Down/DriftFailsFast/StartupValidation/TenantScope`
  与 `backend/service` 的 `TestParseHeaderRow` 在修前基线即失败（本单未触碰这些包），P5 只拦「新增失败」，不得把它们计入本单缺陷。
- **重命令前置**：`go build ./...` / `go test` 一律经 `scripts/heavy-run.sh`（host 锁，单命令持有）。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 「IAM 已删除」判据（target_semantics） | Architect | 因为上游 DELETE 是软停用，判据 = `is_active=false`（组织不可用）；**不**要求 `GET` 返回 404。硬删除/GET 过滤 inactive 属跨仓规格变更，另立 Issue | 若 Owner 要求真删除 → 另立 beaconiam Issue，本单不扩范围 |
| D2 | 删除入口唯一化 | Architect | 只允许 `handlers.deleteIAMOrganization` 持有「用户令牌 → 服务凭据」升级逻辑；其余调用点复用 | 出现第二份升级实现 → 回 Architect |
| D3 | 失败码与文案 | Architect | 端点缺失 `500/50015`（固定文案，复用 `iamConfigErrorMessage`）；瞬时 `502/50200`；冲突 `409/40900`；其余配置类 `500/50015`；本地写失败 `500/50000`。文案一律中文，不含 IAM 原文 | 要求新码表条目 → 另立（破坏同码同文案不变量） |
| D4 | 锚点网点守卫 | Architect | `sites.org_id == sites.tenant_id` → `400/40002`「该网点是商户/命名空间锚点网点，禁止删除」，**不**调用 IAM。与 #2457 改名守卫同口径 | 若要求放行 → 必须先定义根组织停用后的归属，回 Architect |
| D5 | 删除顺序 | Architect | IAM 先行、本地后写（与 #2457/#2459「IAM 权威先行」同口径）；IAM 失败不写本地 | 要求本地先行 + 回滚 → 回 Architect（并发窗口会短暂暴露 closed） |
| D6 | 孤儿清理权限 | Architect/Owner | 本单只交付只读清单；任何 IAM 组织停用/删除的数据动作由 Owner 授权后由运维执行（红线：AI 不改库） | 要求代码内自动清理 → 拒绝（红线） |
| D7 | 证据形态 | Architect | services 路径契约 + handler 生产入口 + 结构不变量 + 只读清单纯函数 + 构建/文档 + （Rev 2）回填补偿夹具 + （Rev 3）建站补偿夹具；无 UI 行（前端 `userFacingErrorMessage` 已透传 CJK，不改 FE） | 阻塞实现 |
| D8 | #2552 回填夹具的翻转边界（Rev 2） | Architect | 夹具必须建模上游**真实存在**的路由：`/api/v1/organizations/` 的 DELETE 分支计 `deletes++` 并回 204；断言 `UPDATE_FAILURE_COMPENSATED=1` 语义不变。禁止为过测放宽断言或删除既有用例；生产代码 `transit_site_org_backfill.go` 不改 | 要求改断言语义/删用例 → 回 Architect（属验收规则变更） |
| D9 | #2552 建站补偿夹具的翻转边界（Rev 3） | Architect | 同一翻转口径：`transitIAMRecorder` 的 `/api/v1/organizations/` handler 增 DELETE 分支（`len(parts)==1`）计 `f.deletes` 并回 204；断言 `ORPHAN_ORG_COMPENSATED=1` / `SITE_ROWS_ON_FAILURE=0` / `CREATE_STATUS=500` 逐字不变。禁止放宽断言或删除用例；生产代码 `backend/handlers/transit_site_admin.go` 不改 | 要求改断言语义/删用例 → 回 Architect（验收规则变更需另立） |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只在症状层修 | 单看「IAM 组织残留」，只改路径会从静默 404 变成永久 403（ADMIN < OWNER） | R1 断路径 + R2 断 403→服务凭据升级 |
| 静默吞错 | `log.Printf` 后继续 200 是红线；用户以为删成功、IAM 留孤儿 | R2 断 IAM 失败 → 502/50200/500/50015，本地不写 |
| 顺序颠倒 | 先写本地再调 IAM，失败后本地已 closed 无法回退 | D5 IAM 先行；R2 断 `DEL_FAIL_LOCAL_STATUS=active` |
| 一次修一个调用点 | 同一坏路径被删除入口 + 建网点补偿共用；只修删除，补偿仍静默失败 | 变更点 4 复用同一 helper；R3 断 `SITE_DELETE_HELPER_USES=2` |
| 修好一处、夹具失衡 | 路径契约修正让复用该删除的 `#2552` 回填夹具计数失效（夹具建模的是上游不存在的路由），P5 永久红 | Rev 2 先补计划（Files + 翻转行 + R6）再改夹具；D8 锁定翻转边界 |
| 同类缺陷只修一处 | Rev 2 只修 `services` 侧 `#2552` 夹具，`handlers` 侧同构夹具漏登 → P5 再红一轮 | Rev 3 做全仓同类扫描，把四个 `deletes` 计数器逐个归属并登记 2 处翻转（R6/R7） |
| 只有全量 gate 兜底 | 夹具失效只由 P5 全量暴露，反馈慢且夹带并行噪声，易被判为「实现缺陷」 | R6/R7 提供定向（单用例 `-run`）、确定性、可 grep 的补偿证据 |
| 修好一个缺陷、引入更坏的缺陷 | 路径修好后，删锚点网点会停用商户根组织 | D4 锚点守卫；R2 断 `DEL_ANCHOR_IAM_CALLS=0` |
| 验收口径与实际语义不符 | Issue 要求「GET 返回 404」，但上游 DELETE 是软停用 → 断言永假 | D1 重述判据为 `is_active=false`，并在计划开头显式说明 |
| 用单测代替生产入口 | 只测 services 方法，不证明 handler 的真实失败语义 | R2 用真实路由 + 一次性 PG + fake IAM |
| 判据复制粘贴 | 「是否端点缺失」「是否升级凭据」若各 handler 各写一份必分叉 | D2 + R3 `ORG_DELETE_HELPER_DEFS=1`、`USER_TOKEN_DIRECT_DELETES=0` |
| 孤儿清理变成代码内自动删 | 自动删除 IAM 组织属高危数据动作，缺 Owner 授权 | D6 只读清单 + 运维执行 |
| 证据只测 happy path | 只断「成功删除」无法证明失败不再吞掉 | R2 七轮（成功/失败/升级/端点缺失/业务 404/锚点/未绑定）+ R6 负例 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2743/R1-iam-delete-client.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R2-site-delete.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R3-wiring.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R4-orphan-report.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R5-build-docs.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R6-backfill-compensation.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2743/R7-create-orphan-compensation.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- **beaconiam 侧硬删除 / `GET /organizations/:id` 过滤 inactive**：属跨仓规格变更（D1），本单不做；
  若 Owner 需要「真删除」，另立 beaconiam Issue（`~/beaconiam`）并排期部署。
- **预生产/生产数据动作**：`测试网点A` / `测试网点B` 等存量孤儿组织的停用需 Owner 授权后由运维执行
  （本单只交付只读清单 `--iam-orphan-orgs`）。该待办在收口时登记为 `waitForConfirm` 跟踪 Issue。
- **预生产真机联调**：删除一个测试网点并核对 IAM `is_active=false`（部署侧验证，非本机证据）。
- **IAM 组织成员关系（`user_org_relations`）清理**：软停用后 IAM 侧关系不可用；关系清理与成员迁移另立。
- **`DeleteMerchant` 不删除 IAM 组织**（与删除网点不对称）：不在本单，另立 Issue 评估。
- **其它非 404 的端点/契约不匹配（405 等）**；**前端码表/文案变更**（`userFacingErrorMessage` 已透传 CJK）。
- **（Rev 2）生产代码 `backend/services/transit_site_org_backfill.go` 的补偿逻辑调整**：本单只改其夹具；
  若后续要求「补偿失败改为阻塞返回」，另立 Issue（会改变 #2552 契约）。
- **（Rev 3）生产代码 `backend/handlers/transit_site_admin.go` 的补偿逻辑调整**：本单只改其夹具
  （`transit_site_admin_2552_test.go`）；补偿失败语义（只记 CRITICAL、对外仍是本地落库失败的 500）
  不在本单变更范围。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2743.sh r1` | `docs/evidence/2743/R1-iam-delete-client.txt` | exit 0；grep `GO_TEST_EXIT=0`、`PATH_SERVICE_OK=1`、`PATH_USER_OK=1`、`NAMESPACED_DELETE_PATH=0`、`FORBIDDEN_SENTINEL=1`、`BIZ404_SENTINEL=1`、`SVC404_ENDPOINT_MISSING=1`、`SVC500_TYPED=1`、`R1_CASES=5`、`R1_FAIL=0`、`R1_OK=1` | PASS | 路径仍含 `namespaces/`、403 未映射 `ErrIAMForbidden`、业务 404 与端点缺失不可判别 → FAIL | dev |
| R2 | `bash scripts/verify-2743.sh r2` | `docs/evidence/2743/R2-site-delete.txt` | exit 0；grep `GO_TEST_EXIT=0`、`DEL_HTTP=200`、`DEL_IAM_CALLS=1`、`DEL_PATH_OK=1`、`DEL_LOCAL_STATUS=closed`、`DEL_FAIL_HTTP=502`、`DEL_FAIL_CODE=50200`、`DEL_FAIL_LOCAL_STATUS=active`、`DEL_ESC_SVC_CALLS=1`、`DEL_EM_HTTP=500`、`DEL_EM_CODE=50015`、`DEL_EM_LOCAL_STATUS=active`、`DEL_BIZ404_HTTP=200`、`DEL_ANCHOR_CODE=40002`、`DEL_ANCHOR_IAM_CALLS=0`、`DEL_NOORG_IAM_CALLS=0`、`DEL_CASES=7`、`DEL_CASES_FAIL=0`、`R2_OK=1` | PASS | IAM 失败仍 200、失败后本地被写 closed、403 不升级、锚点被删、未绑定组织仍调 IAM → FAIL | dev |
| R3 | `bash scripts/verify-2743.sh r3` | `docs/evidence/2743/R3-wiring.txt` | exit 0；grep `NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、`SITE_DELETE_HELPER_USES=2`、`USER_TOKEN_DIRECT_DELETES=0`、`R3_OK=1` | PASS | 任一 handler 自行实现凭据升级（`USER_TOKEN_DIRECT_DELETES>0`）或残留 namespaced 删除路径 → FAIL | dev |
| R4 | `bash scripts/verify-2743.sh r4` | `docs/evidence/2743/R4-orphan-report.txt` | exit 0；grep `GO_TEST_EXIT=0`、`ORPHAN_ACTIVE_LISTED=1`、`ORPHAN_REFERENCED_EXCLUDED=1`、`ORPHAN_INACTIVE_EXCLUDED=1`、`ORPHAN_PRIMARY_EXCLUDED=1`、`ORPHAN_ORDER_STABLE=1`、`ORPHAN_CASES=5`、`ORPHAN_FAIL=0`、`CLI_FLAG_WIRED=1`、`R4_OK=1` | PASS | inactive/primary/已引用组织被列入，或 CLI 未接线 → FAIL | dev |
| R5 | `bash scripts/verify-2743.sh r5` | `docs/evidence/2743/R5-build-docs.txt` | exit 0；grep `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_DELETE_IAM_FIRST=1`、`API_DELETE_ERROR_MAP=1`、`API_DELETE_ANCHOR_GUARD=1`、`R5_OK=1` | PASS | 任一 `≠0`，或 api.md 删除网点章节缺 IAM 先行/错误映射/锚点守卫 → FAIL | dev |
| R6 | `bash scripts/verify-2743.sh r6` | `docs/evidence/2743/R6-backfill-compensation.txt` | exit 0；grep `GO_TEST_EXIT=0`、`UPDATE_FAILURE_COMPENSATED=1`、`UPDATE_FAILURE_UNTOUCHED=1`、`UPDATE_FAILURE_EXPLICIT=1`、`DRYRUN_IAM_CREATES=0`、`FIXTURE_GOFMT=0`、`R6_OK=1` | PASS | 夹具仍按旧 namespaced 路径计数或补偿删除未发生（`UPDATE_FAILURE_COMPENSATED=0`）→ FAIL | dev |
| R7 | `bash scripts/verify-2743.sh r7` | `docs/evidence/2743/R7-create-orphan-compensation.txt` | exit 0；grep `GO_TEST_EXIT=0`、`ORPHAN_ORG_COMPENSATED=1`、`SITE_ROWS_ON_FAILURE=0`、`CREATE_STATUS=500`、`FIXTURE_GOFMT=0`、`R7_OK=1` | PASS | 夹具仍按旧 namespaced 路径计数（`ORPHAN_ORG_COMPENSATED=0`）、失败后残留 `sites` 行、或对外状态码非 500 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/handlers/site.go`
- `backend/handlers/iam_org_delete.go`
- `backend/services/iam_orphan_orgs.go`
- `backend/main.go`
- `backend/services/iam_client_delete_org_2743_test.go`
- `backend/handlers/site_delete_iam_2743_test.go`
- `backend/services/iam_orphan_orgs_2743_test.go`
- `backend/handlers/site_name_unique_2455_test.go`
- `backend/services/transit_site_org_backfill_2552_test.go`
- `backend/handlers/transit_site_admin_2552_test.go`
- `scripts/verify-2743.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2743/plan.md`
- `docs/evidence/2743/claim-base.json`
- `docs/evidence/2743/R1-iam-delete-client.txt`
- `docs/evidence/2743/R2-site-delete.txt`
- `docs/evidence/2743/R3-wiring.txt`
- `docs/evidence/2743/R4-orphan-report.txt`
- `docs/evidence/2743/R5-build-docs.txt`
- `docs/evidence/2743/R6-backfill-compensation.txt`
- `docs/evidence/2743/R7-create-orphan-compensation.txt`
- `docs/evidence/2743/evidence.json`
- `docs/evidence/2743/pre-ready-2743.json`

### Dependencies

none

### Core Update

**[Core Update Required]**（Issue「期望 1/2」要求落定删除契约；`docs/spec/api/api.md` 是 API 唯一权威）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §4.5.3「删除网点」（约 L1426） | 只有 `200 {"deleted":true}` 响应样例，未写 IAM 语义 | 补「IAM `organizations` 是网点组织权威源：删除**先**调 `DELETE /api/v1/organizations/{org_id}`（`is_active=false` 软停用），成功后才写本地 `sites.status=closed`；IAM 失败不写本地」 | 契约与实现一致（#2743 根因 3/4） |
| 同上 | 无错误码说明 | 补错误映射表：`403`（升级服务凭据后仍拒）→ `500/50015`；端点缺失 → `500/50015`（不可重试）；瞬时 → `502/50200`；业务 404（组织已不存在）→ 幂等 `200`；本地写失败 → `500/50000`「IAM 已停用该网点组织，本地同步失败，请重试」 | 用户面语义与可重试性必须写在契约里（#2707 同口径） |
| 同上 | 无锚点网点约束 | 补「`org_id == tenant_id` 的锚点网点 `DELETE` → `400/40002`「该网点是商户/命名空间锚点网点，禁止删除」，不调用 IAM」 | 防止修复后误停用商户根组织（本单新增守卫） |

### Workload

- Size: M
- Basis: 2 个服务方法（路径 + 错误映射）+ 1 个新 handler 辅助 + `DeleteSite` 重排（守卫/顺序/映射）+ 补偿复用 + 1 个只读报告（纯函数 + CLI）+ 3 个新测试文件 + 3 个既有夹具改写（2455 加旋钮、`services` 与 `handlers` 两个 2552 夹具各翻一处删除计数分支）+ 1 个证据脚本 7 行 + api.md 三处 + 7 个证据产物 + evidence.json + gate 报告；无 migration
- Confidence: high（判据与文案由 #2457/#2598/#2706/#2707 既有契约固定；上游软停用语义已由 `~/beaconiam` 源码确认；Rev 2/Rev 3 两处夹具翻转均已由 P5 实测 + 本机红绿定向复现确认，且同类扫描确认无第三处）

*Model: DeepSeek V4.1 Flash 1017*


