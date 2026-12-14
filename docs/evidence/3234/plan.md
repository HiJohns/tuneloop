## Accepted Plan (Rev 4)

Issue: #3234 — [Sub-task of #3231] 数据可见范围口径：直属员工商户子树、多网点员工当前登录网点
Checks-Index: v1

Tags: code:go, bug

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:go,bug" --files "backend/middleware/iam.go,backend/handlers/api.go,backend/middleware/visible_org_3234_test.go,backend/middleware/visible_org_fn_3257_test.go,backend/handlers/instrument_scope_3234_test.go,backend/handlers/instrument_loss_list_2615_test.go,scripts/verify-3234.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`（cap 后保留 5 个，baseline 三项齐全）。
> `WARN:CHECK_UNKNOWN_TAG status:todo`：`status:todo` 是状态机标签而非任务特征，无对应检查模块，**登记不忽略**（不影响本单计划）。
> `WARN:CHECK_CAP` 丢弃的模块（含 `reachability` / `silent-error-check` / `contract-check`）按「未选中即不读」处理；本单用内联最小步骤代替：可达性由 R2/R4 的真实入口（`GET /api/instruments`、`GET /api/inventory/rent-setting`）覆盖，静默吞错见 §2 D4 与 Out of Scope。
> 本轮只读：`gh` / `git` / `grep` / `sed` / `awk` / `wc` / 代码与文档阅读 / 预生产只读 SQL 计数。**未运行** `go build` / `go test` / `make` / 全量 pre-ready，**未创建** worktree。

### Rev 2 变更摘要（补计划；来源 = #3234 comment #2 `root_cause: plan_gap`）

Rev 2 不改 D1/D2/D3 的任何语义判定，只补齐「D1 会打到但 Rev 1 未登记」的既有断言与其连锁证据面（已只读复现：`backend/middleware/visible_org_fn_3257_test.go:76-81`、`scripts/verify-3257.sh:485-495`）：

1. **§2 D5 措辞修正**：R1 的 `-run TestVisibleOrgIDs` 同时命中**三个**用例（`TestVisibleOrgIDs2849` / `TestVisibleOrgIDsTechnicianFn3257` / 本单新增 `TestVisibleOrgIDs3234`），不是两个。
2. **§3 新增 F5**：`visible_org_fn_3257_test.go` 的 `plain` 负例身份从「商户直属 `STAFF`（`oid==tid`，无 fn）」迁到「网点级 `STAFF`（`oid != tid`）」，并在同文件显式补一条「商户直属 `STAFF`（无 fn）→ 商户子树 4」的正例断言；**不删负例、不放宽期望**（选项 A，见 §3 F5 与 Decision Lock D9）。
3. **§4 新增一行**：`visible_org_fn_3257_test.go` / `scripts/verify-3257.sh` r8 是同一谓词的既有守护；本单只迁移负例身份，`FN_VIS_*` token 与 `R8_VIS_EXIT=0` 保持不变，`scripts/verify-3257.sh` **零改动**。
4. **`### Files` 与 R1 合同/矩阵/G0 同步**：登记该测试文件；R1 期望值追加 `FN_VIS_MERCHANT_TECH_ORGS=4`、`FN_VIS_MISMATCH=0`（R1 的 `-run` 本来就抓到该用例，不新增证据行，仍为 6 行）。

### Rev 3 变更摘要（补计划；来源 = #3234 comment #3 `root_cause: plan_gap`）

Rev 3 不改 D1/D2/D3/D4 的任何语义判定，只补登「D2 落地后会打到、但 Rev 2 的 `### Files` 未登记」的**既有 #2615 台账列表夹具数据形态**（已只读复现：`backend/handlers/instrument_loss_list_2615_test.go:69` 与 `:283` 把 `instruments.org_id` 写成商户根 `tenantID`，而夹具操作者 JWT `oid` 是站点 org `f.siteOrg`）：

1. **§2 新增 D10**：夹具数据形态修正（`OrgID: &tenantID` → `OrgID: &f.siteOrg`，2 处），**不涉及产品代码、断言不变**；并显式裁定不改 `instrument_loss_test.go:87` / `:466`（不经列表作用域收敛路径，理由见 D10）。
2. **§3 新增 F6**：登记该夹具修正（非断言翻转；断言与期望值全部保持不变）。
3. **R3 证据行扩口径**：`-run TestInstrumentLoss2515` → `-run TestInstrumentLoss`（同域 19 个用例：`TestInstrumentLoss2515_*`、`TestInstrumentLoss2615_*`、`TestInstrumentLoss2510_*`、`TestInstrumentLoss_*`），并在 R3 合同追加「既有 #2615 列表用例不回归」token（`LOSS_LIST_TOTAL=3`、`LOSS_LIST_PAGE_LEN=2`、`LOSS_LIST_STATUS_OPEN=2`、`LOSS_LIST_STATUS_RESTORED=1`、`LOSS_LEGACY_NO_PARAMS_ROWS=200`、`LOSS_LEGACY_NO_PARAMS_TOTAL=200`）。证据行数仍为 6，`R*.txt` 仍为 6 个。
4. **`### Files` / §1 事实表 / Workload 同步**：登记 `backend/handlers/instrument_loss_list_2615_test.go`；§1 新增事实 13；Workload 由 10 个文件变 11 个（新增 1 个既有测试夹具文件，无新源码文件）
5. **`/work` 起点动作**：先把 worktree 内的 `docs/evidence/3234/plan.md` 刷成 Rev 3（`bash ~/.config/opencode/scripts/plan-source.sh --issue 3234 --fresh` → 按其 `REFRESH:` 输出覆盖），否则 pre-ready P6 仍按 Rev 2 的 `### Files` 判 `changed files not declared in the plan`。

本轮仍为**只读**（`gh` / `git` / `grep` / `sed` / `awk` / `wc` / `bash scripts/contract-tokens.sh` / `bash ~/.config/opencode/scripts/plan-lint.sh`）：§3 F6 的红绿数据引用 `/work` 在本机 heavy 的实测输出（`TUNELOOP_TEST_DB=tuneloop_test_3234`），**本轮未重跑** `go test` / `go build`。基线复核：`origin/main` 已由 `e45753bd2` 前进到 `ca5b8ccd2`，`git diff --stat e45753bd2 ca5b8ccd2 -- <本单 7 个既有源码/测试/脚本文件>` 为空 → §1 与 §3 F1–F6 的行号引用仍然有效。

### Rev 4 变更摘要（补计划；来源 = #3234 comment #10 `root_cause: fixture_mismatch`）

Rev 4 不改 D1/D2/D3/D10 的任何语义判定，只补登「D2 落地后会打到、但 Rev 3 的 `### Files` 未登记」的**既有 #2578 共享导出夹具**（`seedExportFixture2578` 的 `mk()` 创建乐器时只写 `SiteID`、不写 `OrgID` → `instruments.org_id IS NULL`，D2 的 `org_id IN (…)` 不命中 → 导出 0 行 → `400/40006`）：

1. **§2 新增 D11**：`backend/handlers/instrument_export_scope_2578_test.go` 夹具补 org 域种子（`exportFixture2578` 增 `siteBOrgID`；`mk()` 增 `orgID` 形参并写 `OrgID: &orgID`；4 次调用分别传 `siteAOrgID` / `siteBOrgID`），**产品代码零改动、断言/期望值/用例名零改动**。
2. **§3 新增 F7**：登记该夹具形态修正（非断言翻转），并**补登 `/work` 同族扫描未覆盖的第 3 个受影响用例** `TestExportSingleSheet2702`（`backend/handlers/instrument_sheets_2702_test.go:58`：复用同一夹具 + 站点身份 + 断言导出 200 / 2 行；`scripts/verify-2702.sh` 的 r2 token `EXPORT_HTTP=200`、`EXPORT_DATA_ROWS=2` 会同步变红）。Architect 复核调用面：`seedExportFixture2578` 共 6 个调用点 / 4 个文件，其中 3 个经读作用域（#2578 导出+列表、#2586 导出权限、#2702 导出工作表），3 个不经（#2586 导入族、#2587 两处按 ID 读），后者不受影响（§3 F7 逐条登记）。
3. **新增证据行 R7**（矩阵 + G0 + Evidence Contract + Assertions + Evidence Types + Files 同步）：`bash scripts/verify-3234.sh r7` → `docs/evidence/3234/R7-export-fixture.txt`，`-run 'TestExportScope2578|TestExportPerm2586|TestExportSingleSheet2702'`（3 个用例的 `t.Logf` token 由既有 `field_of` 解析后 `verify_lib_emit`）。**R1–R6 的行/token/产物全部不变**；证据行数 6 → 7。
4. **`/work` 起点动作**：仍先 `bash ~/.config/opencode/scripts/plan-source.sh --issue 3234 --fresh` 把 worktree 内 `docs/evidence/3234/plan.md` 刷成 Rev 4，再续做 D11 与 `scripts/verify-3234.sh` 的 r7 分支（其余 r1–r6 分支不动）。

本轮仍为**只读**（`gh` / `git` / `grep` / `sed` / `cat` / `wc`）：F7 的**红**数据引用 `/work` 在 heavy 的实测（`HEAD=fcbaf28a5`，`TestExportScope2578` / `TestExportPerm2586` 在 `:140` 断红，`body={"code":40006,...no instruments found...}`）；本轮**增量发现**（#2702 同受影响）为静态复现：`instrument_sheets_2702_test.go:60-70` 复用 `seedExportFixture2578` + `exportRouter2578`（站点身份）+ `require.Equal(t, http.StatusOK, exportHTTP)`，而 `mk()`（`instrument_export_scope_2578_test.go:74-92`）不写 `OrgID` → 与 #2578 同一失败路径。基线复核：`origin/issue-3234` = `fcbaf28a5`（含 D1/D2/D3/D10），`git diff --name-only origin/develop...origin/issue-3234` 与本计划已登记文件一致（无其它漂移）。**本轮未运行** `go build` / `go test`。

---

## 0. 口径重定基（父单 abort 后的权威链）

父单 #3231（维修师独立组织模型）已于 2026-12-09 由 Owner 指示 `status:abort` 关闭，其「维修师 = 独立组织」契约作废（#3231 comment #2）。本子单正文首句「契约以父单正文为准」因此只对**与父单模型无关**的两条数据可见范围要求继续成立，第三条须按新权威重定基：

| 本子单正文条目 | 处置 | 权威 |
|---|---|---|
| ① 直属员工（`oid` = 商户 org 的 STAFF）可见范围取商户子树，修复乐器/库存为空 | **保留，按原文执行** | 子单正文；`backend/services/role_templates.go:66`（`merchant_staff` 不挂靠网点）；`backend/handlers/user_staff.go:363`（`user_type=merchant_direct` → `merchant_staff`） |
| ② 多网点员工乐器列表改为「当前登录网点」，移除「全部网点」特例 | **保留，按原文执行** | 子单正文；Owner 2026-11-28 裁定（#2621 Rev.4 D8/D9，见 `backend/handlers/order.go:64-65`）——订单已是「当前登录网点」口径 |
| ③ 维修师身份「乐器/订单/库存为空是预期行为」，补负例断言 | **作废并替换**：维修师 = **商户直属**（#3258），其可见范围随①的商户子树（**非空**），负例改为「跨商户 = 0」 | #3231 comment #2；#3258 正文「维修师 = 商户直属，由 functional role 承载」；#2849 D6/R7（`backend/middleware/iam.go:704-712` 既有实现：商户级技师刻意获得商户子树） |

结论：本单交付「可见范围 = 当前登录组织上下文」的唯一谓词——商户直属身份（`oid == tid == 商户根`）取商户子树，网点级身份取本组织（`site_admin` 为其组织 + 下级），并**撤销** #1911 的「多网点聚合」特例。维修师不再有独立可见范围分支（它是商户直属身份的一个子集，已由同一谓词覆盖）。

## 1. 现状核对（只读，baseline `origin/main` = `e45753bd2` / 工作树 `363557e76`，相关文件两者一致）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `GetVisibleOrgIDs` 对 `site_member` 只返回 `[oid]`（唯一例外：`IsMerchantLevelTechnician` = 关系角色 `repair_technician` 且 `oid==tid` → 子树） | `backend/middleware/iam.go:690-715` |
| 2 | 商户直属员工（`merchant_members.role=merchant_staff`、关系角色 `STAFF`、`oid==tid==商户根`）→ `GetBusinessRole` = `site_member` → `GetVisibleOrgIDs` = `[商户根组织]` | `backend/middleware/iam.go:652-654`（`STAFF`→`site_member`）、`:662`（仅 `OWNER/ADMIN` 才是 `merchant_admin`） |
| 3 | 乐器 `org_id` 全部落在**网点组织**，商户根组织 0 台 → ② 的 `[商户根组织]` 过滤命中空集 | 预生产只读实测：`SELECT count(*) FILTER (WHERE org_id = tenant_id), count(*) FROM instruments` → `0 / 221`（另一条：`org_id <> tenant_id` = 221、`org_id IS NULL` = 0） |
| 4 | 直属员工没有 `site_members` 行，因此乐器列表既拿不到网点聚合，也拿不到子树 | 预生产只读实测：`merchant_members` 共 17 行，其中 `merchant_staff` 6 行 + `repair_technician` 1 行，对应 `site_members` 行数**全部为 0**（`merchant_admin` 亦为 0） |
| 5 | 乐器列表当前对 `site_admin/site_member` 先按 `site_members` **全部站点**过滤（#1911），只有无成员行时才落到 `ApplyOrgScope` | `backend/handlers/api.go:355-371`、`backend/handlers/api.go:394-395` |
| 6 | 同一函数还被筛选选项、批量删除、排序、导出、丢失台账复用 → 口径改一处、五个入口同步（不得各写一份） | `backend/handlers/api.go:649`、`backend/handlers/instrument.go:1279,1293`、`backend/handlers/instrument_import.go:210`、`backend/handlers/instrument_loss.go:445-455` |
| 7 | 订单侧已是「当前登录组织上下文」（Owner 2026-11-28 裁定），与乐器列表口径**不一致** | `backend/handlers/order.go:57-76` |
| 8 | 库存（租金设置）走 `ApplyOrgScope`，与乐器列表口径**不一致**（直属员工两处都为空，多网点员工却有分歧） | `backend/handlers/inventory.go:264-271` |
| 9 | 筛选选项的 `sites` 下拉用裸 SQL 只带 `tenant_id`，**未按可见组织收敛** → ② 落地后会列出「可点但必空」的网点 | `backend/handlers/api.go:676-682` |
| 10 | 多网点真实存在：预生产 `site_members` 存在 1 个拥有 >1 条成员行的用户 | 预生产只读：`SELECT count(*) FROM (SELECT user_id FROM site_members GROUP BY user_id HAVING count(*)>1) x` → `1` |
| 11 | #1911 的既有断言把「多网点 = 全部站点可见」写成测试期望，#2515 R3 复用它 | `backend/handlers/instrument_scope_1911_test.go:89`、`backend/handlers/instrument_loss_2515_test.go:226-227`、`scripts/verify-2515.sh:138-139` |
| 12 | 端点均已注册（本单**不新增路由**） | `bash scripts/api-endpoint-check.sh --check`（`GET /api/instruments`、`GET /api/instruments/filter-options`、`GET /api/inventory/rent-setting`、`GET /api/common/sites`）→ `OK=5 UNKNOWN=0 TOTAL=5` |
| 13 | **（Rev 3）** #2615 台账列表夹具把 `instruments.org_id` 写成商户根（`= tenant_id`），而夹具操作者 JWT `oid` 是站点 org（`lossFixture.siteOrg`）；D2 之前靠 #1911 的 `site_id IN (成员站点)` 分支才能可见 | `backend/handlers/instrument_loss_list_2615_test.go:69`（`seedLoss2615Record`；`OrgID: &tenantID`）、`:283`（legacy 200 行 seed；`OrgID: &tenantID`）、`backend/handlers/instrument_loss_test.go:53-55`（`siteOrg` 与 `sites.org_id` 一致、与 `tenantID` 不同） |
| 14 | **（Rev 4）** #2578 共享导出夹具 `seedExportFixture2578` 的 `mk()`（`instrument_export_scope_2578_test.go:74-92`）创建乐器时**只写 `SiteID`、不写 `OrgID`** → `instruments.org_id IS NULL`；D2 之前靠 #1911 的 `site_id IN (siteA)` 分支可见，D2 之后 `org_id IN (GetVisibleOrgIDs)` 不命中 → 导出 0 行 → `ExportInstruments` 返回 `400/40006` | `backend/handlers/instrument_export_scope_2578_test.go:78-90`（`models.Instrument{… SiteID: &siteUUID …}`，无 `OrgID`）、`backend/handlers/instrument_import.go:209-212`（导出 scope = `applyInstrumentListScope`） |
| 15 | **（Rev 4）** 该夹具被 **6 个调用点 / 4 个文件**复用；其中 3 个经读作用域（会因事实 14 变红），3 个不经（不受影响） | 经读作用域：`instrument_export_scope_2578_test.go:183`（`TestExportScope2578`：导出 + 列表）、`instrument_perm_2586_test.go:112`（`TestExportPerm2586`：导出 + 权限）、`instrument_sheets_2702_test.go:60`（`TestExportSingleSheet2702`：导出工作表）。不经：`instrument_perm_2586_test.go:173`（`TestImportFamilyPerm2586`：只断言 403/非 403）、`instrument_read_perm_2587_test.go:120,148`（按 ID 读/权限，不走列表作用域） |

## 2. 变更设计

### D1 `GetVisibleOrgIDs`：商户直属身份取商户子树（`backend/middleware/iam.go`）

`case BusinessRoleSiteMember` 增加唯一判定：`oid != "" && oid == tid` → `getOrgDescendants(ctx, orgID)`；否则 `[]string{orgID}`。
原 `services.IsMerchantLevelTechnician(...)` 分支（#2849 D6/R7）**删除**——它是新判定的真子集（该谓词要求 `oid == tid`），保留会形成两条同义分支。`#2849` 的可见范围语义不变，由 `backend/middleware/visible_org_2849_test.go` 继续守护（R1 复跑该文件）。

覆盖的身份（均无 `site_members` 行）：商户直属员工（关系角色 `STAFF`/`WORKER`）、商户直属成员（关系角色 `member`，含 #3258 的 fn `repair_technician` 技师）、存量商户级技师（关系角色 `repair_technician`）。
负例面：网点级身份（`oid != tid`）保持 `[oid]`（`site_admin` 走 `default` 分支 = 本组织 + 下级，不变）；跨商户与顾客（`oid` 为空）不受影响。

### D2 乐器可见范围：撤销 #1911 多网点聚合（`backend/handlers/api.go`）

`applyInstrumentListScope` 收敛为单一判定 `middleware.ApplyOrgScope(query, ctx)`，删除 `resolveOperatorSiteMemberships` 的 `site_id IN (全部成员站点)` 分支；保留函数名与 `db` 形参（6 处调用点零改动，Go 允许未使用形参），函数头注释改为「#1911 → #3234：乐器可见性 = 当前登录组织上下文，与订单（#2621 D8/D9）、库存、丢失台账同口径」。

后果（全部**有意的收窄**，逐一在 §3 翻转清单与 R2/R3 断言中登记）：
- 多网点员工（JWT `oid` = 登录时选定的网点）→ 只含该网点；
- 网点级技师 / 网点员工 → 本网点（`site_admin` 为本组织 + 下级）；
- 商户直属身份 → 商户子树（由 D1 提供，**修复空列表**）；
- 商户管理员 / 平台角色 → 不变（`GetVisibleOrgIDs` 返回 nil 或子树）。

### D3 筛选选项 `sites` 下拉收敛（`backend/handlers/api.go`）

`GetInstrumentFilterOptions` 的 `sites` 查询由裸 `db.Raw` 改为 `db.Table("instruments AS i")` 构造器，并加 `s.org_id IN (GetVisibleOrgIDs)` 限定（用 `s.org_id` 显式限定列，避免与 `instruments.org_id` 二义）。`categories` / `levels` 是**平台级共享资源**（`AGENTS.md`《Properties & Instrument Level》），不加组织限定。

### D4 错误处理语义不变（不新增静默降级）

`GetVisibleOrgIDs` 的降级行为（IAM 客户端缺失或 `ListOrganizations` 失败 → 返回 `[orgID]`）**保持原样**（`backend/middleware/iam.go:717-726`）。本单不扩大也不收窄该路径；风险登记在 Out of Scope（下文）。

### D10（Rev 3）#2615 台账夹具 org 域修正（`backend/handlers/instrument_loss_list_2615_test.go`）

D2 之后台账可见性按 `instruments.org_id ∈ GetVisibleOrgIDs` 收敛（`backend/handlers/instrument_loss.go` 的 `instrument_id IN (SELECT id FROM instruments WHERE tenant_id = ? AND org_id IN (...))`），而 #2615 两个夹具把乐器 `org_id` 写成商户根（`= tenantID`）、操作者 `oid` 为站点 org（`f.siteOrg`）→ 列表恒 0 条（与生产形态不符：预生产 221 台乐器全部落在网点组织，商户根 0 台，见 §1 事实 3）。

改法（2 处，**产品代码零改动、断言与期望值零改动**）：
- `instrument_loss_list_2615_test.go:69`（`seedLoss2615Record`）：`OrgID: &tenantID` → `OrgID: &f.siteOrg`；
- `instrument_loss_list_2615_test.go:283`（`TestInstrumentLoss2615_LegacyNoParams` 的 200 行 seed）：`OrgID: &tenantID` → `OrgID: &f.siteOrg`（`siteUUID`/`CurrentSiteID` 已由 `f.siteID` 提供，不动）。

**显式裁定不改的同形态夹具**（避免「按名字批量改夹具」扩大 diff）：
- `backend/handlers/instrument_loss_test.go:87`（`mkLossInstrument`）：其 11 个调用点全部是「按乐器 ID 发起丢失/找回」的注册类用例，不经过列表可见性收敛（`applyInstrumentListScope`），改与不改对断言无影响；
- `backend/handlers/instrument_loss_test.go:466`（#2510 跨站夹具）：断言目标是 `current_site_id` 与 `org_id` 的 **ID 域区分**（#2510），其 `org_id = tenant_id` 正是该负例要证明的「旧口径不可用」，改动会削弱断言。

若审计要求统一为「乐器 org = 站点 org」，属**夹具一致性清理**，按 §3 F6 的同一登记方式另立 Follow-up（不在本单扩大）。

### D11（Rev 4）#2578 共享导出夹具 org 域修正（`backend/handlers/instrument_export_scope_2578_test.go`）

D2 之后导出与列表共用 `applyInstrumentListScope` → `middleware.ApplyOrgScope`（`org_id IN GetVisibleOrgIDs`），而 `seedExportFixture2578` 的 `mk()` 只写 `SiteID`、`org_id` 为 NULL → 站点身份看不到任何乐器 → `ExportInstruments` 返回 `400/40006`（`Export failed: no instruments found with given filters`），#2578 / #2586 / #2702 的既有用例一并断红（§3 F7）。

改法（**产品代码零改动；断言、期望值、用例名、token 全部不变**）：

- `exportFixture2578` 结构体增 `siteBOrgID string`（`instrument_export_scope_2578_test.go:35-44`）；
- `seedExportFixture2578` 的 `fx` 字面量补 `siteBOrgID: uuid.NewString()`，并把 `siteB` 的 `OrgID` 由内联 `uuid.NewString()` 改为 `fx.siteBOrgID`（`:52-62`）；
- `mk(...)` 增 `orgID string` 形参，创建乐器时写 `OrgID: &orgID`（`:74-92`）；4 次调用分别传 `fx.siteAOrgID`（`CVZ-104` / `CVZ-105`）与 `fx.siteBOrgID`（`CVZ-106` / `CVZ-107`）（`:93-96`）。

**不改的相邻项**（避免「按名字批量改夹具」扩大 diff）：

- `backend/handlers/instrument_perm_2586_test.go`、`backend/handlers/instrument_sheets_2702_test.go`、`backend/handlers/instrument_read_perm_2587_test.go` **零改动**：它们只调用 `seedExportFixture2578`，修正在夹具内部生效；
- `scripts/verify-2578.sh`、`scripts/verify-2586.sh`、`scripts/verify-2702.sh` **零改动**：三者的 token 期望值本就是「修好后」的口径（`EXPORT_SCOPE_SITE=2` / `EXPORT_WITH_READ_PERM_SNS=2` / `EXPORT_HTTP=200` + `EXPORT_DATA_ROWS=2`），夹具修正后自然回绿；
- 其它「只写 `site` 不写 `org`」的夹具本轮**不再扩大**：Rev 4 的收口是**扫描口径修正**（Reflection Matrix 末行），残留按 Follow-up 处理。

### D5 测试策略（证据行见 §R1–R5）

- 新增 `backend/middleware/visible_org_3234_test.go`：httptest IAM 组织树（商户 M；网点 S1/S2；S1 的下级 S3；他商户 O；O 的下级 OS），断言 §2 D1 的 6 类身份。用例名 `TestVisibleOrgIDs3234`（同一次 `-run TestVisibleOrgIDs` 会命中**三个**用例：`TestVisibleOrgIDs2849`（#2849）、`TestVisibleOrgIDsTechnicianFn3257`（#3257 R8 守护）、`TestVisibleOrgIDs3234`（本单））。
- **迁移 #3257 的 `plain` 负例身份（Rev 2 补齐，见 §3 F5）**：`backend/middleware/visible_org_fn_3257_test.go` 的「关系角色 `STAFF` + 无 fn ⇒ 不扩面」原用**商户直属**身份（`oid==tid`），按 D1 必然扩到子树，故把该负例迁到**网点级**身份（`tenant=M, org=S1`）继续保持 `len == 1`；同文件补一条「商户直属 `STAFF`（`oid==tid`，无 fn）→ 4」的正例，把 #3234 语义写进 #3257 的矩阵。`FN_VIS_*` token 与 `scripts/verify-3257.sh` r8 的 `R8_VIS_EXIT=0` 保持**不变**（该脚本零改动）。
- 新增 `backend/handlers/instrument_scope_3234_test.go`：真实 handler + 真实测试库 + IAM stub 注入（`middleware.ContextKeyIAMClient` + `services.SetIAMInternalURLForTesting`，与 `visible_org_2849_test.go:49-80` 同法）。用例名按证据行分组（`-run` 前缀即分组）：`TestScope3234Instruments_*`（R2，覆盖 `GET /api/instruments`）、`TestScope3234Inventory_*`（R4，覆盖 `GET /api/inventory/rent-setting` 与 `GET /api/common/sites`）、`TestScope3234FilterSites_*`（R5，覆盖 `GET /api/instruments/filter-options`）。
- 翻转既有断言见 §3；`#2515` 台账复用同一 scope，R3 同步（`instrument_scope_1911_test.go` 的用例改名为 `TestScope3234Instruments_MultiSiteStaffCurrentSite`，与新口径同前缀）。
- 不 mock 被测 handler；测试路由镜像生产中间件（`/api/instruments` 挂 `ExplicitTenantScope`，与 `backend/main.go:361` 一致）。

### D6 证据 runner

新增 `scripts/verify-3234.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3234`；末行 `verify_lib_finish 3234`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；只跑 `-run` 定向用例，不跑全量套件，见 #2651）。token 唯一源 = 本计划 `## Evidence Contract`；`/work` 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3234/plan.md --checklist` 反查，不手抄。

**（Rev 3）r3 分支改动**：选择器由 `-run TestInstrumentLoss2515` 扩为 `-run TestInstrumentLoss`（同域 19 个用例，仍属 `-run` 定向，不触发 P20 全量判据），并把 #2615 的 `t.Logf` 行内 token（`LOSS_LIST_TOTAL` / `LOSS_LIST_PAGE_LEN` / `LOSS_LIST_STATUS_OPEN` / `LOSS_LIST_STATUS_RESTORED` / `LOSS_LEGACY_NO_PARAMS_ROWS` / `LOSS_LEGACY_NO_PARAMS_TOTAL`）用既有 `field_of` 解析后 `verify_lib_emit` 输出；`gtg_verify_log` 的报告串同步改为 `r3 TestInstrumentLoss`（零用例守卫仍生效）。

**（Rev 4）r7 分支新增**：`go_case ./handlers 'TestExportScope2578|TestExportPerm2586|TestExportSingleSheet2702'`，用既有 `field_of` 解析三份 `t.Logf` 行内 token（`EXPORT_SN_FILTER` / `EXPORT_CATEGORY_DESC` / `EXPORT_EXCLUDE` / `EXPORT_SCOPE_SITE` / `EXPORT_HEADER_SN` / `EXPORT_ROWS_EQ_LIST` / `EXPORT_WITH_READ_PERM_SNS` / `EXPORT_HTTP` / `EXPORT_DATA_ROWS`）后 `verify_lib_emit`；`gtg_verify_log` 报告串 `r7 TestExportScope2578`；产物 `docs/evidence/3234/R7-export-fixture.txt`。r1–r6 分支、`FIX_REF` 锚定与 `finish()` 对账逻辑**不动**（`verify_lib_finish` 对账全套 7 个产物，首遍 r1..r7 之后复跑一轮收敛）。

token ← 测试输出的映射（runner 只做解析 + `verify_lib_emit`，不手写期望值）：

| 证据行 | 测试输出（`t.Logf`/`fmt.Printf`） | 合同 token |
|---|---|---|
| R1 | `VIS_MERCHANT_STAFF_ORGS=<n>` / `VIS_MERCHANT_STAFF_HAS_ROOT=<0/1>` / `VIS_MERCHANT_MEMBER_ORGS=<n>` / `VIS_MERCHANT_TECH_ORGS=<n>` / `VIS_SITE_STAFF_ORGS=<n>` / `VIS_SITE_ADMIN_ORGS=<n>` / `VIS_CUSTOMER_ORGS=<n>` / `VIS_CROSS_MERCHANT=<n>` / `FN_VIS_MERCHANT_TECH_ORGS=<n>` / `FN_VIS_MISMATCH=<n>`（后两个由 #3257 的 `TestVisibleOrgIDsTechnicianFn3257` 输出，同一次 `-run TestVisibleOrgIDs` 命中） | 同名 |
| R2 | `LIST_MERCHANT_STAFF_SNS=<n>` / `LIST_MULTISITE_STAFF_SNS=<n>` / `LIST_MULTISITE_SITE_B_SNS=<n>` / `LIST_MERCHANT_TECH_SNS=<n>` / `LIST_SITE_TECH_SNS=<n>` / `LIST_MERCHANT_ADMIN_SNS=<n>` / `LIST_CROSS_MERCHANT_SNS=<n>` | 同名 |
| R3 | 既有 `SITE_A_IDS=[...]`（#2515 R1）+ 新增 `MULTISITE_SEES=<n>` / `MULTISITE_SITE_B=<n>` + 既有 `CROSS_SITE_LEAK=<0/1>`；**（Rev 3）** 同一次 `-run TestInstrumentLoss` 另含 #2615 的 `LOSS_LIST_TOTAL=<n>` / `LOSS_LIST_PAGE_LEN=<n>` / `LOSS_LIST_STATUS_OPEN=<n>` / `LOSS_LIST_STATUS_RESTORED=<n>` / `LOSS_LEGACY_NO_PARAMS_ROWS=<n>` / `LOSS_LEGACY_NO_PARAMS_TOTAL=<n>` | `LOSS_SITE_A_ROWS`=ID 个数 / `LOSS_MULTISITE_ROWS`=`MULTISITE_SEES` / `LOSS_MULTISITE_SITE_B_ROWS`=`MULTISITE_SITE_B` / `LOSS_CROSS_SITE_LEAK`=`CROSS_SITE_LEAK` / **（Rev 3）** 后 6 个同名（runner 用 `field_of` 解析 `t.Logf` 行内 token 后 `verify_lib_emit`） |
| R4 | `INV_RENT_MERCHANT_STAFF_ROWS=<n>` / `INV_RENT_SITE_STAFF_ROWS=<n>` / `SITES_MERCHANT_STAFF_ROWS=<n>` / `SITES_CROSS_MERCHANT_ROWS=<n>` | 同名 |
| R5 | `FILTER_SITES_MERCHANT_STAFF=<n>` / `FILTER_SITES_SITE_STAFF=<n>` / `FILTER_SITES_CROSS_MERCHANT=<n>` | 同名 |
| R6 | 两个退出码（构建、编译冒烟） | `R6_BUILD_EXIT` / `R6_COMPILE_SMOKE_EXIT` |
| R7（Rev 4） | `t.Logf` 行内 token：#2578 `EXPORT_SN_FILTER` / `EXPORT_CATEGORY_DESC` / `EXPORT_EXCLUDE` / `EXPORT_SCOPE_SITE` / `EXPORT_HEADER_SN` / `EXPORT_ROWS_EQ_LIST`，#2586 `EXPORT_WITH_READ_PERM_SNS`，#2702 `EXPORT_HTTP` / `EXPORT_DATA_ROWS` | 同名（runner 用 `field_of` 解析后 `verify_lib_emit`） |

## 3. 语义变更：被翻转的既有断言（强制清单）

| # | 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|
| F1 | `backend/handlers/instrument_scope_1911_test.go:89` | 多网点技师（`site_members` = 站点 A + B，JWT `oid` = A）→ `{1911-A, 1911-B}` | → `{1911-A}` | 本单 D2；Owner 2026-11-28 #2621 D8/D9 |
| F2 | `backend/handlers/instrument_scope_1911_test.go:92` | 删除 B 成员行后 → `{1911-A}` | 保持 `{1911-A}`（该断言在新口径下恒成立，保留为「成员行不再影响可见范围」的守护，**禁止删除**） | 同上 |
| F3 | `backend/handlers/instrument_loss_2515_test.go:227` | `require.Equal(t, 2, len(got.ids))`（多网点员工看到 2 条台账） | `require.Equal(t, []string{f.recA}, got.ids)`（1 条）+ 新增负例 token `MULTISITE_SITE_B=0` | 本单 D2；#2515 D1「台账可见性 = 乐器可见性」随 D2 同步 |
| F4 | `scripts/verify-2515.sh:139` | `assert_grep "$a" 'R3_OK' 'MULTISITE_SEES=2'` | `MULTISITE_SEES=1` **且** `MULTISITE_SITE_B=0` | F3 的期望值同步；**只改期望值，不改断言逻辑、不删断言**，断言强度由「数量 2」变为「精确集合 + 跨站负例」，是**加强**而非放宽 |
| F5 | `backend/middleware/visible_org_fn_3257_test.go:76-81` | 「关系角色 `STAFF` + **无** fn ⇒ 不是技师，保持 `[oid]`（1）」——该用例传入的是**商户直属**身份 `(tenant=M, org=M)` | 负例身份迁到**网点级** `(tenant=M, org=S1)`，断言仍为 `len == 1`（「网点员工不扩面」继续被守护）；**新增**正例断言「商户直属 `STAFF`（`oid==tid`，无 fn）→ 商户子树 4」，`FN_VIS_MISMATCH` 仍须为 0。**禁止删除该负例段**（删段 = 失去 #3257 「STAFF + fn 才扩面」的反证） | 本单 D1：`oid==tid` 一律取子树，不再看 fn；原负例身份与 D1 直接冲突（只读复现：`sed -n 40,95p backend/middleware/visible_org_fn_3257_test.go`）。`scripts/verify-3257.sh:485-495` 的 `R8_VIS_EXIT=0` 与 `FN_VIS_*` token 因此必须保持**不变**（本单不改该脚本） |
| F6（Rev 3） | `backend/handlers/instrument_loss_list_2615_test.go:69`、`:283` | 夹具乐器 `OrgID: &tenantID`（商户根）——D2 之前靠 #1911 的站点聚合分支可见 | `OrgID: &f.siteOrg`（所属站点 org）——**断言、期望值、用例名全部不变**（`LOSS_LIST_TOTAL=3` / `LOSS_LIST_PAGE_LEN=2` / `LOSS_LEGACY_NO_PARAMS_ROWS=200` 保持合同期望） | 本单 D10：夹具数据形态修正，非断言翻转。生产形态 = 乐器 `org_id` 落在网点组织（§1 事实 3），旧夹具「商户根 + 站点 oid」只在 #1911 分支下自洽（红绿实证见下） |
| F7（Rev 4） | `backend/handlers/instrument_export_scope_2578_test.go:35-44`、`:52-62`、`:74-96` | 夹具乐器 `org_id` 为 **NULL**（`mk()` 只写 `SiteID`）——D2 之前靠 #1911 的 `site_id IN (siteA)` 分支可见 | 乐器写入 `OrgID`（站点 A 两台 = `siteAOrgID`，站点 B 两台 = `siteBOrgID`）——**断言、期望值、用例名、token 全部不变**（`EXPORT_SCOPE_SITE=2` / `EXPORT_WITH_READ_PERM_SNS=2` / `EXPORT_HTTP=200` / `EXPORT_DATA_ROWS=2` 保持合同期望） | 本单 D11：夹具数据形态修正，非断言翻转。生产形态 = `instruments.org_id` 恒写入（§1 事实 3；#3241 同类修正原文「seed the visible-range columns production always writes」），旧夹具「站点 oid + NULL org」只在 #1911 分支下自洽（红绿实证见下） |

**F6 红绿实证（已由 `/work` 在本机 heavy 复现，只读复核口径）**：红（HEAD = 本单实现提交）= `go test ./handlers -count=1 -run 'TestInstrumentLoss2615' -v` → `LOSS_LIST_TOTAL=0` / `LOSS_LEGACY_NO_PARAMS_ROWS=0` 两条 FAIL；绿（仅改上述 2 处 `OrgID`）= `go test ./handlers -count=1 -run 'TestInstrumentLoss'` → `ok tuneloop-backend/handlers`（15.97s，6 个受影响用例全绿）。同族扫描（`TestGetInstruments|TestInstrument|TestScope|TestInventory|TestRentSetting|TestSite|TestUserStaff|TestPersonnel|TestUserScope|TestIAMProxy|TestCreateUser|TestMemberInvite|TestStaff`）只红上述 2 个用例；`go test ./middleware` 全绿。

**F7 红绿实证（红 = `/work` 在 heavy 实测；绿 = 按 §2 D11 修正后的合同期望，由 R7 承证）**：红（HEAD `fcbaf28a5`，含 D1/D2/D3/D10）= `go test ./handlers -count=1 -v -run 'TestExportScope2578'` → `Not equal: expected: 200 actual: 400` / `body={"code":40006,"message":"Export failed: no instruments found with given filters"}`（`instrument_export_scope_2578_test.go:140`）；`-run 'TestExportScope2578|TestExportPerm2586|…'` → `TestExportPerm2586` 同因断红（`instrument_perm_2586_test.go:140`）。**Architect 补登（Rev 4 新增，`/work` 同族扫描未覆盖）**：`TestExportSingleSheet2702`（`backend/handlers/instrument_sheets_2702_test.go:58`）复用同一夹具 + `exportRouter2578`（站点身份）并断言导出 200 / 2 行 → 与上两条同因断红（静态复现：`:60-70` 的 `require.Equal(t, http.StatusOK, exportHTTP)` 在 D2 后必得 400）；对应的 `scripts/verify-2702.sh` r2 token（`EXPORT_HTTP=200`、`EXPORT_DATA_ROWS=2`）会同步变红，修正后回绿且该脚本**零改动**。扫描串漏项原因：Rev 3/Rev 4 的同族扫描按「导出/列表相关用例名」枚举（含 `TestExportInstrumentsWithoutDBInjection2680` 等），未包含 `TestExport*2702`；Rev 4 的 R7 选择器按**夹具复用者**枚举，覆盖 3 个经读作用域的用例。

新增守卫（不需要翻转、但必须保持绿的既有断言）：`backend/middleware/visible_org_2849_test.go`（商户级技师 = 子树；网点技师/员工 = `[oid]`）、`backend/middleware/visible_org_fn_3257_test.go`（技师 fn 谓词 + 商户子树；本单只迁移其 `plain` 负例身份，`FN_VIS_*` token 值不变，见 F5）、`backend/handlers/instrument_loss_2515_test.go:178-205`（R1/R1a/R2 站点隔离与商户/平台不回归）、`backend/handlers/order_visibility_2621_test.go`（订单当前网点口径）、**（Rev 3）** `backend/handlers/instrument_loss_list_2615_test.go` 的 `TestInstrumentLoss2615_ListAndGet` / `TestInstrumentLoss2615_LegacyNoParams`（分页/状态过滤/brief/photos/legacy 兼容全部保持原断言，只修夹具 org 域，见 F6）、`backend/handlers/instrument_loss_test.go` 的 `TestInstrumentLoss2510_*` 与 8 个 `TestInstrumentLoss_*`（同一次 `-run TestInstrumentLoss` 复跑）、**（Rev 4）** `backend/handlers/instrument_export_scope_2578_test.go` 的 `TestExportScope2578`（导出 == 列表同口径）、`backend/handlers/instrument_perm_2586_test.go` 的 `TestExportPerm2586`（导出权限位与 SN 集合）、`backend/handlers/instrument_sheets_2702_test.go` 的 `TestExportSingleSheet2702`（导出工作簿单表）——三者只修夹具 org 域，断言与 token 全部不变（R7 复跑）。

## 4. 影响面：`GetVisibleOrgIDs` 消费者的行为变化

| 消费者 | 入口/路由 | 直属员工（`oid==tid`）变化 | 多网点员工变化 | 判定 |
|---|---|---|---|---|
| `ApplyOrgScope` → 乐器列表 | `GET /api/instruments` | `[商户根]` → 商户子树（**空 → 非空**） | 全部成员站点 → 当前网点（**收窄**） | 本单验收 R2 |
| 同一 `applyInstrumentListScope` → 乐器导出（#2578） | `GET /api/instruments/export` | 空（400/40006）→ 商户子树 | 全部成员站点 → 当前网点 | 本单验收 R7（夹具 org 域见 §2 D11 / §3 F7） |
| `GetRentSetting`（库存） | `GET /api/inventory/rent-setting` | 空 → 非空 | 不变（本就按 `oid`） | 本单验收 R4 |
| `ListSites`（网点列表） | `GET /api/common/sites` | 0 条 → 商户全部网点 | 不变 | 本单验收 R4 |
| `ListInventory`（按站点汇总） | `GET /api/merchant/inventory` | 无站点 → 站点列表 | 不变 | 不单独验收（见 Out of Scope 的 ID 级隔离缺口） |
| `ListStaff` / `user_staff` / `personnel` / `member_invite` | `GET /api/staff`、`POST /api/users` 等 | 可见组织扩到子树 | 不变 | 权限位先行：`POST /api/users` 要求 `SysPermUserCreate`（`backend/main.go:527`），`merchant_staff` 的 `SysPermBits` 为空（`backend/services/role_templates.go:66`）→ **不产生新的写权限** |
| `createUserScopeViolation` | 员工创建前置校验 | 目标组织扩到子树 | 不变 | 同上，写路径仍由 sys_perm 门禁 |
| `iam_proxy.SearchUsers` / `LookupUser` | `GET /api/iam/users/search` | `tenant_id` 分支本就命中本商户；`org_id` 分支扩到子树 | 不变 | 无新增跨商户面（负例由 R1 `VIS_CROSS_MERCHANT=0` 覆盖） |
| `user_scope_2766` / `iam_proxy` 组织列表 | IAM 代理 | 扩到子树 | 不变 | 与 IAM `BindUser` 可见性同源，前置校验不放宽 IAM 侧门禁 |
| **既有守护用例**（#3257 R8 / #2849） | `go test ./middleware -run TestVisibleOrgIDs` | 商户直属 `STAFF` 的**负例**改到网点级身份（§3 F5）；`TestVisibleOrgIDs2849` 的 `MERCHANT_TECH`/`SITE_STAFF`/`SITE_TECH`/`CUSTOMER` 期望值全部不变 | 不变 | 单 token 无变化：`scripts/verify-3257.sh` r8 的 `R8_VIS_EXIT=0`、`FN_VIS_*`；本单 R1 追加断言 `FN_VIS_MISMATCH=0` |

跨商户面在所有行均为 0（R1 `VIS_CROSS_MERCHANT=0`、R2 `LIST_CROSS_MERCHANT_SNS=0`、R4 `SITES_CROSS_MERCHANT_ROWS=0`）。**（Rev 4）** 导出侧（R7）的站点收敛由 `EXPORT_SCOPE_SITE=2`（站点 B 的 E/D 不可见）+ `EXPORT_DATA_ROWS=2` 守护。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 商户直属员工登录后乐器列表恒为空 | JWT `oid == tid == 商户根`（`merchant_members.role=merchant_staff`，无 `site_members` 行） | `GetVisibleOrgIDs` 对 `site_member` 只返回 `[oid]`，而乐器 `org_id` 落在网点组织 | 既有可见范围用例只覆盖「网点员工 / 网点技师 / 商户级技师（关系角色 `repair_technician`）」，缺「商户直属 STAFF / member」一行 | `GetRentSetting`、`ListSites`、`ListInventory`、`ListStaff`、`member_invite`、`SearchUsers`（同一谓词的 12 处消费者） | `backend/middleware/iam.go`（唯一谓词） | R1 `VIS_MERCHANT_STAFF_ORGS` 1 → 4；R2 `LIST_MERCHANT_STAFF_SNS` 0 → 2；R4 `INV_RENT_MERCHANT_STAFF_ROWS` 0 → 2 | 可见范围用例按「身份 × org 形态」矩阵化（新增 `visible_org_3234_test.go`），新增身份分支必须补一行 |
| 库存（租金设置）与网点列表对直属员工同样为空 | 同上 | 同上（两处都走 `ApplyOrgScope`） | 库存/网点用例只覆盖网点级身份 | `backend/handlers/inventory.go:269`、`backend/handlers/site.go:41` | 同 D1（无第二处改动） | R4 `INV_RENT_MERCHANT_STAFF_ROWS=2`、`SITES_MERCHANT_STAFF_ROWS=2` | 同一谓词的消费者清单写入计划 §4，改谓词必须逐行核对 |
| 多网点员工在网点 A 登录仍看到网点 B 的乐器 | 同一账号有两条 `site_members` 行，JWT `oid` = 登录时选定的网点 | #1911 的 `site_members` 全量聚合分支凌驾于组织上下文之上 | #1911 的用例把「全部站点可见」写成期望；订单侧（#2621 D8/D9）没有回写到乐器 | 丢失台账（`instrument_loss.go:445-455`）、导出（`instrument_import.go:210`）、批量删除与排序（`instrument.go:1279,1293`）、筛选选项（`api.go:649`） | `backend/handlers/api.go`（单一作用域函数） | R2 `LIST_MULTISITE_STAFF_SNS` 2 → 1 且 `LIST_MULTISITE_SITE_B_SNS` 保持 0；R3 `LOSS_MULTISITE_ROWS` 2 → 1 | 作用域函数只允许一个判定；`#1911` 用例改写为「当前网点」并保留负例 |
| 丢失台账跨站可见随作用域漂移 | 多网点员工打开丢失台账 | 台账复用乐器作用域，但乐器作用域本身是「全部站点」 | #2515 的用例把 2 条当成正确期望 | `scripts/verify-2515.sh:139` 的期望值 | 同 D2（台账不改代码） | R3 `LOSS_MULTISITE_ROWS` 1、`LOSS_MULTISITE_SITE_B_ROWS` 0 | 台账口径 = 乐器口径写进注释（已存在），改乐器口径必须同步台账期望值 |
| 站点下拉列出「可点但必空」的网点 | 多网点员工打开乐器管理的筛选选项 | `sites` 选项用裸 SQL 只带 `tenant_id`，未按可见组织收敛 | 筛选选项无作用域用例 | `GET /api/instruments/filter-options` 的 `sites` 分支（`categories`/`levels` 为平台级，不收敛） | `backend/handlers/api.go`（`GetInstrumentFilterOptions`） | R5 `FILTER_SITES_SITE_STAFF` 1、`FILTER_SITES_CROSS_MERCHANT` 0 | 下拉候选 = 列表作用域（同一谓词），选项行与列表行必须同一 scope |
| 跨商户泄漏的潜在面 | 任意员工上下文 | 若把作用域「简化」为不过滤 | 负例只断言 `0` 而不构造他商户数据时会假绿 | 所有 `ApplyOrgScope` 消费者 | 不改（负例守护） | R1 `VIS_CROSS_MERCHANT` 0、R2 `LIST_CROSS_MERCHANT_SNS` 0、R4 `SITES_CROSS_MERCHANT_ROWS` 0、R5 `FILTER_SITES_CROSS_MERCHANT` 0 | 每个作用域用例必须含他商户 fixture（本计划 G0 已要求） |
| 商户级技师（关系角色 `repair_technician`）可见范围回归 | 存量商户级技师登录 | 删旧分支（#2849）时若漏加等效判定 | #2849 用例独立文件，易被忽略 | `backend/middleware/iam.go:703-711` | D1 的新判定是其超集 | R1 `VIS_MERCHANT_TECH_ORGS` 4 + 复跑 `TestVisibleOrgIDs2849` | 新判定必须显式声明「旧分支被覆盖」并复跑旧用例（R1 的 `-run TestVisibleOrgIDs` 同时命中两者） |
| 直属员工被当成管理员（越权） | 关系角色 `STAFF` + `oid==tid` | 历史上曾用 `tid==oid` 结构特征推断管理员（#2681/#2687 已修） | 可见范围扩大容易被误读为「升格管理员」 | `GetBusinessRole` | 不改（`merchant_admin` 仍是 OWNER/ADMIN 白名单） | R1 `VIS_MERCHANT_STAFF_HAS_ROOT` 1（只是子树，不是 `merchant_admin`）；写路径由 `SysPermUserCreate` 门禁（§4） | 可见范围与业务角色解耦，写权限另由 sys_perm 判 |
| （Rev 2）计划漏登「谓词的既有守护」→ 实现阶段被 `-run` 连带打红、且审计判定为计划缺口 | 计划只列了「预期会翻转」的 #1911/#2515 用例 | 计划阶段未按**谓词名**做全量断言扫描（`grep -rn "GetVisibleOrgIDs"`），漏掉 `visible_org_fn_3257_test.go` 里以**商户直属**身份写的负例 | 计划缺 F5；R1 的 `-run TestVisibleOrgIDs` 会把该失败带入合同行；#3257 的 R8 同时变红 | `backend/middleware/visible_org_fn_3257_test.go`、`scripts/verify-3257.sh:485-495` | `docs/evidence/3234/plan.md`（§3 F5 + `### Files` + R1 期望 token） | R1 `FN_VIS_MISMATCH` 1 → 0（迁移前 R1 exit 非 0） | 改唯一谓词的计划必须先对谓词名做全量 `grep`，把命中文件的每条断言逐条登记（翻转 / 迁移 / 保持），再写证据行 |
| （Rev 3）台账夹具 org 域与生产形态不一致 → D2 后列表恒空、被审计判为计划缺口 | 同一账号在站点 org 上下文请求 `GET /api/instrument-loss`，夹具乐器 `org_id` = 商户根 | 计划只扫了「断言文本」，未扫「**夹具数据形态**」：`instruments.org_id` 是否落在 `GetVisibleOrgIDs` 会命中的组织里 | 计划缺 F6；`### Files` 缺 `instrument_loss_list_2615_test.go` → pre-ready P6 scope guard 直接判红（`changed files not declared in the plan`） | `backend/handlers/instrument_loss_list_2615_test.go:69,283`（另 `instrument_loss_test.go:87,466` 同形态、经裁定不改） | `docs/evidence/3234/plan.md`（§2 D10 + §3 F6 + `### Files` + R3 token） | R3 `LOSS_LIST_TOTAL` 0 → 3、`LOSS_LEGACY_NO_PARAMS_ROWS` 0 → 200 | 改作用域谓词的计划除扫断言外，必须扫**夹具写入域**：`grep -rn "OrgID:" backend/handlers/*_test.go`，逐条判定「经不经列表收敛路径」，经者登记修正、不经者写明理由 |
| （Rev 4）**共享导出夹具「整段不写 `OrgID`」** → D2 后导出恒 400，且 `/work` 的同族扫描未覆盖全部受影响用例 | 站点 org 身份请求 `GET /api/instruments/export`，夹具乐器 `org_id` 为 NULL（`mk()` 只写 `SiteID`） | ① Rev 3 的扫描式 `grep -rn "OrgID:"` 只能命中「写了但写错」的文件，**命不中「整段没写 `OrgID`」**的文件；② 同族扫描按「用例名」枚举，漏掉按「**夹具复用者**」才能覆盖的 `TestExportSingleSheet2702` | 计划缺 F7；R1–R6 不含 #2578/#2586/#2702 的读作用域路径 → 合入后 3 个既有用例 + `scripts/verify-2578.sh` / `verify-2586.sh` / `verify-2702.sh` 同时变红 | `seedExportFixture2578` 的 6 个调用点（4 文件）；同类风险面 = `backend/handlers/*_test.go` 中所有创建 `models.Instrument{…}` 的夹具 | `docs/evidence/3234/plan.md`（§2 D11 + §3 F7 + `### Files` + R7） | R7：修前导出 `400/40006`（三个用例断红）→ 修后 `EXPORT_SCOPE_SITE=2` / `EXPORT_WITH_READ_PERM_SNS=2` / `EXPORT_DATA_ROWS=2` | 改作用域谓词的计划必须**双扫**：① `grep -rn "models.Instrument{" backend/handlers/*_test.go` 逐条判定写入域（有无 `OrgID`/`site_id`）；② 对每个共享夹具函数 `grep -rn "seedXxx(" backend/handlers` 列出复用者，按「经/不经读作用域」分类，经者写进 `### Files` |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 可见组织唯一谓词（商户直属身份取子树；网点级身份取本组织；顾客/跨商户为 0；#2849 / #3257 不回归） | `backend/middleware/iam.go`、`backend/middleware/visible_org_3234_test.go`、`backend/middleware/visible_org_fn_3257_test.go` | `bash scripts/verify-3234.sh r1` | 6 类身份 × 组织树（M / S1 / S2 / S3 / 他商户 O / OS） | linux（真实中间件 + httptest IAM 组织树） | 名单：`VIS_MERCHANT_STAFF_ORGS=4`、`VIS_MERCHANT_STAFF_HAS_ROOT=1`、`VIS_MERCHANT_MEMBER_ORGS=4`、`VIS_MERCHANT_TECH_ORGS=4`、`VIS_SITE_STAFF_ORGS=1`、`VIS_SITE_ADMIN_ORGS=2`、`VIS_CUSTOMER_ORGS=0`、`VIS_CROSS_MERCHANT=0`，并复跑 `TestVisibleOrgIDs2849` / `TestVisibleOrgIDsTechnicianFn3257` 全绿（`FN_VIS_MERCHANT_TECH_ORGS=4`、`FN_VIS_MISMATCH=0`） | `docs/evidence/3234/R1-visible-org.txt` |
| R2 乐器列表口径（直属员工非空；多网点员工=当前登录网点；商户级技师非空；网点技师/管理员不回归；跨商户 0） | `backend/handlers/api.go`、`backend/handlers/instrument_scope_3234_test.go`、`backend/handlers/instrument_scope_1911_test.go` | `bash scripts/verify-3234.sh r2` | 真实测试库 + 6 类身份 × 乐器分布（A 站 1 台 + B 站 1 台 + 他商户 1 台） | linux（真实 handler + 真实库 + IAM stub） | `LIST_MERCHANT_STAFF_SNS=2`、`LIST_MULTISITE_STAFF_SNS=1`、`LIST_MULTISITE_SITE_B_SNS=0`、`LIST_MERCHANT_TECH_SNS=2`、`LIST_SITE_TECH_SNS=1`、`LIST_MERCHANT_ADMIN_SNS=2`、`LIST_CROSS_MERCHANT_SNS=0` | `docs/evidence/3234/R2-instrument-scope.txt` |
| R3 丢失台账随乐器口径同步（多网点员工 1 条、B 站 0 条；站点 A 与跨站负例不回归；**Rev 3：**#2615 列表/legacy 分页不回归） | `backend/handlers/instrument_loss_2515_test.go`、`backend/handlers/instrument_loss_list_2615_test.go`、`scripts/verify-2515.sh` | `bash scripts/verify-3234.sh r3` | 多网点员工（成员行 A + B，JWT `oid` = A）× 两条丢失台账；#2615 夹具（乐器 `org_id` = 站点 org）× 3 条丢失记录 / 200 条 legacy | linux（真实 handler + 真实库） | `LOSS_MULTISITE_ROWS=1`、`LOSS_MULTISITE_SITE_B_ROWS=0`、`LOSS_SITE_A_ROWS=1`、`LOSS_CROSS_SITE_LEAK=0`、`LOSS_LIST_TOTAL=3`、`LOSS_LIST_PAGE_LEN=2`、`LOSS_LIST_STATUS_OPEN=2`、`LOSS_LIST_STATUS_RESTORED=1`、`LOSS_LEGACY_NO_PARAMS_ROWS=200`、`LOSS_LEGACY_NO_PARAMS_TOTAL=200` | `docs/evidence/3234/R3-loss-ledger-flip.txt` |
| R4 库存与网点列表（直属员工非空；网点员工只见本网点；跨商户 0） | `backend/handlers/instrument_scope_3234_test.go`（`GetRentSetting` / `ListSites` 经 `middleware.ApplyOrgScope` 继承 D1 口径，**无源码改动**） | `bash scripts/verify-3234.sh r4` | 直属员工 / 网点员工 × 两网点乐器 + 两网点行 | linux（真实 handler + 真实库 + IAM stub） | `INV_RENT_MERCHANT_STAFF_ROWS=2`、`INV_RENT_SITE_STAFF_ROWS=1`、`SITES_MERCHANT_STAFF_ROWS=2`、`SITES_CROSS_MERCHANT_ROWS=0` | `docs/evidence/3234/R4-inventory-sites.txt` |
| R5 筛选选项 `sites` 收敛（直属员工 2、网点员工 1、跨商户 0） | `backend/handlers/api.go`、`backend/handlers/instrument_scope_3234_test.go` | `bash scripts/verify-3234.sh r5` | 直属员工 / 网点员工 / 他商户上下文 × `GET /api/instruments/filter-options` | linux（真实 handler + 真实库 + IAM stub） | `FILTER_SITES_MERCHANT_STAFF=2`、`FILTER_SITES_SITE_STAFF=1`、`FILTER_SITES_CROSS_MERCHANT=0` | `docs/evidence/3234/R5-filter-sites.txt` |
| R6 构建与编译冒烟 | `backend/middleware/iam.go`、`backend/handlers/api.go` | `bash scripts/verify-3234.sh r6` | 仓库 HEAD 干净树 | linux（`cd backend`） | `R6_BUILD_EXIT=0`、`R6_COMPILE_SMOKE_EXIT=0` | `docs/evidence/3234/R6-build-smoke.txt` |
| R7 **（Rev 4）** #2578 共享导出夹具 org 域修正（导出 == 列表同口径、导出权限、导出工作表三处既有用例回绿；站点收敛 2 行、跨站 0） | `backend/handlers/instrument_export_scope_2578_test.go`（夹具；#2586 导出权限与 #2702 导出工作表复用该夹具且**零改动**）、`scripts/verify-3234.sh` | `bash scripts/verify-3234.sh r7` | 站点 A/B 各 2 台乐器（`org_id` 分别 = `siteAOrgID` / `siteBOrgID`；站点 B 的 `CVZ-106` = available、`CVZ-107` = lost）× 三类 actor（`siteA` 的 `site_admin`、无 org 的租户级 actor、有 `instrument:read` 位的 `siteA` actor） | linux（真实 handler + 真实测试库） | `EXPORT_SCOPE_SITE=2`、`EXPORT_SN_FILTER=1`、`EXPORT_CATEGORY_DESC=2`、`EXPORT_EXCLUDE=3`、`EXPORT_HEADER_SN=1`、`EXPORT_ROWS_EQ_LIST=1`、`EXPORT_WITH_READ_PERM_SNS=2`、`EXPORT_HTTP=200`、`EXPORT_DATA_ROWS=2` | `docs/evidence/3234/R7-export-fixture.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 组织树 `M`（商户根）/ `S1`、`S2`（`parent=M`）/ `S3`（`parent=S1`）/ `O`（他商户）/ `OS`（`parent=O`）；6 个 JWT 身份：`(role=STAFF,oid=M,tid=M)`、`(member,M,M)`、`(repair_technician,M,M)`、`(STAFF,S1,M)`、`(ADMIN,S1,M)`、`(USER,"",M)`；同一次 `-run TestVisibleOrgIDs` 另含 `TestVisibleOrgIDs2849` 与 `TestVisibleOrgIDsTechnicianFn3257`（#3257 R8，含迁移后的 `plain` 负例：网点级 `STAFF` = 1、商户直属 `STAFF` = 4） | `middleware.GetVisibleOrgIDs`（经 `git grep` 确认的唯一谓词，被 `ApplyOrgScope` 等 12 处复用） | `docs/evidence/3234/R1-visible-org.txt` |
| R2 | 测试库：商户 `tid`；网点 A（`orgA`）1 台 `1911-A`、网点 B（`orgB`）1 台 `1911-B`、他商户 1 台 `X`；用户身份 6 类（直属员工无成员行；多网点员工有 A/B 两成员行且 JWT `oid=orgA`；商户级技师 `role=member`+`oid=tid`；网点技师；商户管理员；他商户员工） | `GET /api/instruments`（`backend/main.go:361`，挂 `ExplicitTenantScope` + `instrument:read`） | `docs/evidence/3234/R2-instrument-scope.txt` |
| R3 | 同 R2 商户；员工 `userA` 有 A/B 两成员行、JWT `oid=orgA`；两条 `instrument_loss_records`（A 站、B 站各 1）；**（Rev 3）** 另含 #2615 夹具（`setupLossList2615Fixture`：乐器 `org_id` = `f.siteOrg`、3 条记录 + 200 条 legacy 记录） | `GET /api/instrument-loss`（`applyInstrumentListScope` 复用点，`backend/handlers/instrument_loss.go:445-455`） | `docs/evidence/3234/R3-loss-ledger-flip.txt` |
| R4 | 同 R2 网点 A/B 与两台乐器；两台 `sites` 行（`org_id` = `orgA`/`orgB`）；身份 = 直属员工与网点员工 | `GET /api/inventory/rent-setting`（`backend/handlers/inventory.go:247`）、`GET /api/common/sites`（`backend/handlers/site.go:31`） | `docs/evidence/3234/R4-inventory-sites.txt` |
| R5 | 同 R2；`sites` 两行（`org_id` = `orgA`/`orgB`）且两台乐器分别挂 A/B | `GET /api/instruments/filter-options`（`backend/main.go:363`） | `docs/evidence/3234/R5-filter-sites.txt` |
| R6 | 干净树（`dirty=false`）、fix commit 锚定 | `cd backend && go build ./...` + `go test ./... -run '^$'`（编译冒烟） | `docs/evidence/3234/R6-build-smoke.txt` |
| R7 | `seedExportFixture2578`（`instrument_export_scope_2578_test.go:49-111`）：商户 `tenantID`；站点 A（`siteAOrgID`）+ 站点 B（`siteBOrgID`）；乐器 `CVZ-104`/`CVZ-105`（站点 A，`org=siteAOrgID`）、`CVZ-106`（站点 B，available）、`CVZ-107`（站点 B，lost）；actor = `siteA` 的 `site_admin`（`oid=siteAOrgID, tid=tenantID`）、无 org 的租户级 actor、带 `instrument:read` 位的 `siteA` actor（#2586） | `GET /api/instruments/export`（`backend/handlers/instrument_import.go:157`，scope = `applyInstrumentListScope`）；`GET /api/instruments`（`TestExportScope2578` 的 `EXPORT_ROWS_EQ_LIST` 对照） | `docs/evidence/3234/R7-export-fixture.txt` |

### Assertions

- provenance：每个 artifact 首行严格匹配 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`verify_lib_provenance` 产出，FIX 锚定本轮 `fix(issue-3234)` 提交）。
- 末行：每个 artifact 以 `RESULT: PASS` 结尾（`verify_lib_finish` 对账通过；对账失败必须落 `RESULT: FAIL` 并 exit 1）。
- 行数：`docs/evidence/3234/R*.txt` 恰为 7 个；`evidence.json.rows` 恰为 7 条，`id` 集合 = `{R1..R7}`，逐条 `pass=true`、`exit=0`、`negative_result` 非空。
- 取值：R1/R2/R3/R4/R5/R7 的 token 值必须**逐字等于**上表期望值（集合大小，不是「≥1」）。
- 负例（必须出现在 artifact 中且为 0/false 形态）：`VIS_CROSS_MERCHANT=0`、`VIS_CUSTOMER_ORGS=0`、`LIST_CROSS_MERCHANT_SNS=0`、`LIST_MULTISITE_SITE_B_SNS=0`、`LOSS_MULTISITE_SITE_B_ROWS=0`、`LOSS_CROSS_SITE_LEAK=0`、`SITES_CROSS_MERCHANT_ROWS=0`、`FILTER_SITES_CROSS_MERCHANT=0`；**（Rev 4）** R7 的跨站负例由 `EXPORT_SCOPE_SITE=2`（站点 B 的 `CVZ-106`/`CVZ-107` 不可见，若为 3 = 站点收敛失效）与 `EXPORT_DATA_ROWS=2` 共同承担。
- 反向证据（旧行为必须不再发生）：R2 的 `LIST_MULTISITE_STAFF_SNS=1`（若仍为 2 = #1911 未被撤销）；R3 的 `LOSS_MULTISITE_ROWS=1`（若仍为 2 = 台账未随口径同步）；R1 的 `FN_VIS_MISMATCH=0`（若为 1 = #3257 的负例身份未按 §3 F5 迁移，`visible_org_fn_3257_test.go` 仍按旧期望断言商户直属 `STAFF` → 1）；**（Rev 3）** R3 的 `LOSS_LIST_TOTAL=3` / `LOSS_LEGACY_NO_PARAMS_ROWS=200`（若为 0 = #2615 夹具 org 域未按 §3 F6 修正，D2 的按 org 收敛把列表打空；这两条正是红绿实证里的红值）；**（Rev 4）** R7 的 `EXPORT_SCOPE_SITE=2` / `EXPORT_WITH_READ_PERM_SNS=2` / `EXPORT_DATA_ROWS=2`（若导出落 `400/40006` 或 token 缺失 = #2578 夹具 org 域未按 §3 F7 修正，三个既有用例仍断红）；`EXPORT_ROWS_EQ_LIST=1`（若为 0 = 导出与列表口径再次分叉）。
- 聚合负例 token 的语义（必须由测试显式计算，不得只写死 0）：`VIS_CROSS_MERCHANT` = 可见组织集合中属于他商户（`O`/`OS`）的元素个数；`LIST_CROSS_MERCHANT_SNS` / `SITES_CROSS_MERCHANT_ROWS` / `FILTER_SITES_CROSS_MERCHANT` = 返回列表中 `tenant_id != tid` 或组织不在可见集合的条目数；`LIST_MULTISITE_SITE_B_SNS` / `LOSS_MULTISITE_SITE_B_ROWS` = 返回列表中含网点 B 归属的条目数。
- 语义 rubric（无渲染语义，仅为接口返回集合断言）：可接受 = 直属员工集合大小 2 且含 `1911-A`/`1911-B`；拒绝 = 集合为空（D1 未生效）或含他商户乐器（越权）。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | harness | 真实中间件 + httptest IAM 组织树；不 mock 被测函数 |
| R2 / R3 / R4 / R5 | harness | 真实 handler + 真实测试库 + IAM stub（仅替代外部 IAM） |
| R6 | static | 构建/编译冒烟退出码（无渲染语义，不冒充 UI 证据） |
| R7（Rev 4） | harness | 真实 handler + 真实测试库（导出/列表/权限三处既有用例；夹具 org 域修正后回绿） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 可见范围唯一谓词（实然） | `backend/middleware/iam.go:690-715` | 逐分支阅读；`site_member` = `[oid]`，唯一例外为 #2849 技师分支 |
| 业务角色派生 | `backend/middleware/iam.go:624-671` | `STAFF/WORKER`→`site_member`；`OWNER/ADMIN`+`tid==oid`→`merchant_admin`；其余→`site_member` |
| 乐器列表作用域 | `backend/handlers/api.go:355-371,394-395,649` | #1911 多站点分支 + `ApplyOrgScope` 兜底；5 处复用 |
| 库存/网点作用域 | `backend/handlers/inventory.go:264-271`、`backend/handlers/site.go:34-42` | 均走 `ApplyOrgScope`（无多站点分支） |
| 订单口径（权威先例） | `backend/handlers/order.go:57-76`、`backend/handlers/order_visibility_2621_test.go:3-10` | Owner 2026-11-28 Rev.4 D8/D9：当前登录网点 |
| 直属员工数据形态 | `backend/handlers/user_staff.go:352-366`、`backend/services/role_templates.go:66`、`backend/services/role_derive.go:38` | `merchant_direct` → `merchant_staff`，`org` = 商户根，无网点 |
| 预生产数据（只读计数） | `tuneloop_pre_snapshot` | 乐器 221 台全部在网点组织、商户根 0 台、`NULL org_id` 0 台；`merchant_members` 中 7 个商户直属身份的 `site_members` 行数均为 0；存在 1 个多网点用户 |
| 端点注册 | `backend/main.go:361,363,559`、`backend/handlers/site.go`（`GET /api/common/sites`） | `bash scripts/api-endpoint-check.sh --check` → `OK=5 UNKNOWN=0 TOTAL=5`；本单不新增路由 |
| 基线 | `git rev-parse HEAD` = `363557e76776717499bbda85e0aba8a7a33d7573`；`origin/main` = `e45753bd27d9b768ea403364a321a19efb63de3d` | `git diff --stat HEAD origin/main -- <本单 7 个源码/测试文件>` 为空 → 行号引用对两者一致（含 Rev 2 补登的 `backend/middleware/visible_org_fn_3257_test.go`） |
| （Rev 4）实现分支现状 | `origin/issue-3234` = `fcbaf28a5`（合并 `origin/develop` 后的 fix 提交） | `git diff --name-only origin/develop...origin/issue-3234` = `backend/handlers/{api.go,instrument_loss_2515_test.go,instrument_loss_list_2615_test.go,instrument_scope_1911_test.go,instrument_scope_3234_test.go}`、`backend/middleware/{iam.go,visible_org_3234_test.go,visible_org_fn_3257_test.go}`、`docs/evidence/3234/plan.md`、`docs/spec/permissions.md`、`scripts/verify-2515.sh`、`scripts/verify-3234.sh` → D1/D2/D3/D10 已落地，**D11 未落地** |
| （Rev 4）#2578 共享导出夹具 | `backend/handlers/instrument_export_scope_2578_test.go:49-111`（`seedExportFixture2578` / `mk`）、`:118-127`（`exportRouter2578`） | `mk()` 只写 `SiteID`（`:85`），无 `OrgID` → `org_id IS NULL`；6 个调用点见 §1 事实 15；导出 scope = `applyInstrumentListScope`（`backend/handlers/instrument_import.go:209-212`） |

**差异核对与损坏输入拒绝**

- 若 `/work` 起点的 `origin/main` 已改动 `backend/middleware/iam.go` / `backend/handlers/api.go` 的 `GetVisibleOrgIDs` / `applyInstrumentListScope` / `GetInstrumentFilterOptions`，行号漂移允许（按函数名定位），但**判定口径**不得与本计划 §2 冲突；冲突 → `root_cause: plan_stale` + `REFRESH:`，回 `/analyze`。
- 若测试库中 `instruments.org_id` 与 `sites.org_id` 不一致（历史漂移），R2/R4 的集合断言会偏离；**不得**为了让断言变绿而放宽为「≥1」——先报告 `fixture_mismatch`（计划期望与 fixture 矛盾），由 Architect 修订。
- IAM stub 必须返回完整组织树（含他商户 `O`/`OS`）；只返回商户子树会让 `VIS_CROSS_MERCHANT=0` 恒真（假绿）——R1 必须显式断言 `O`/`OS` 不在集合内（集合大小 4 已隐含，另加 `VIS_CROSS_MERCHANT` 计数）。
- 预生产只读计数仅作背景事实，不作为本单证据（证据全部在仓库内可复现的测试夹具上生成）。

**工具预检**

- 本轮只读命令：`gh issue view`、`git log/diff/rev-parse`、`grep`、`sed`、`awk`、`wc`、`bash scripts/api-endpoint-check.sh --check`、预生产 `psql -c 'SELECT ...'`（只读聚合计数，无写）。
- `/work` 的重命令（`go build` / `go test`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）。
- `scripts/verify-3234.sh` 的**对账收敛**：`verify_lib_finish` 校验收合同**全部**产物；首轮 r1..r7 会因其余产物尚不存在而落 `RESULT: FAIL`，按 r1..r7 **复跑一轮**使全部产物为 `RESULT: PASS`（第二轮即收敛）。
- 测试库由环境提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达即非 0 退出，**禁止 skip 判绿**。
- 盲区：本单不验证前端交互（无前端改动）；`instruments.org_id` 历史漂移仅由测试夹具保证一致，生产存量由 Out of Scope 登记。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 语义权威 = `target_semantics`：可见范围 = 当前登录组织上下文（商户直属身份取商户子树），历史基线（#1911 多站点聚合）在本单被撤销 | architect | 子单正文 ①/②；Owner 2026-11-28 #2621 D8/D9；#3258 商户直属模型 | 若 Owner 要求保留多站点聚合 → 本单只做 ①（直属员工子树），② 回退为独立 Issue，重出计划 |
| **D2** 维修师无独立可见范围分支（父单 ③ 作废），随商户直属身份取子树 | architect | #3231 comment #2；#3258；#2849 D6/R7 | 若要求「技师乐器为空」→ 与 #3258「技师可接手本商户网点维修」矛盾，须 Owner 裁定后重出计划 |
| **D3** 撤销 #1911 分支而非按角色保留：`site_admin` / `site_member` 一律 `ApplyOrgScope` | architect | 与订单/库存/台账同口径；保留分叉会再造「两套可见范围」 | 若要求保留 → 需同时定义哪些角色跨站点可见，回 Architect |
| **D4** IAM 降级路径（无客户端/查询失败 → `[orgID]`）**不改** | architect | 既有行为，改动属另一议题（静默降级面） | 若审计要求改为 fail-closed → 需独立 Issue（影响全部 12 处消费者） |
| **D5** 翻转 #2515 的 R3 期望值（2 → 1）并同步 `scripts/verify-2515.sh:139` | architect | 台账口径 = 乐器口径（#2515 D1）；断言由「数量 2」加强为「精确集合 + B 站 0」，不是放宽 | 若审计判定「同单改验收工具」→ 提供替代：R3 只断言新口径，`verify-2515.sh` 的 r3 标记为 superseded（不推荐，会留下已知失真的历史 runner） |
| **D6** `applyInstrumentListScope` 保留 `db` 形参（未使用）以稳定 6 处调用点 | architect | Go 允许未使用形参，`go vet` 不报；改签名会额外触碰 `instrument.go` / `instrument_loss.go` / `instrument_import.go` 3 文件 | 若审计要求删形参 → 同批改 6 处调用点（+3 文件），另行评审 |
| **D7** 不新增路由、不改表结构/迁移、不改 IAM 角色模板与权限位 | architect | 本单只改可见范围谓词 | 若要求扩权限 → 另立单 |
| **D8** `docs/spec/permissions.md` 为核心文档，本计划登记 `[Core Update Required]`；Issue 正文无 `## Core Update` 章节 | architect | 任务与核心文档不冲突（现文仅写「本网点/商户」），属澄清性补充 | 若审计坚持正文必须先有该章节 → 回 Owner 补正文后重跑 `/analyze` |
| **D9**（Rev 2）#3257 的 `plain` 负例身份**迁移**（商户直属 → 网点级）而非翻转期望值；同文件补「商户直属 `STAFF` → 4」正例 | architect | 选项 A：`oid==tid` 取子树是本单正文 ① 的目标语义，原负例身份与新语义直接冲突；「无 fn ⇒ 不扩面」在网点级身份上仍是有效反证，删段会失去 #3257 结论的反证（§3 F5）。`scripts/verify-3257.sh` 零改动、`R8_VIS_EXIT=0` 与 `FN_VIS_*` 不变 | 若审计要求最小改动（只翻转期望 1→4）→ 可接受但须在同一文件保留「网点级 `STAFF` = 1」断言，否则判「删断言」；若要求把 D1 收窄为「必须有 `merchant_members` 行」→ 与正文 ① 冲突，回 Architect 重出计划 |
| **D10**（Rev 3）#2615 台账夹具只修 **2 处 org 域**（`instrument_loss_list_2615_test.go:69`、`:283`），断言/期望值/用例名不变；`instrument_loss_test.go:87` / `:466` 的 `org_id = tenant_id` **保持不动** | architect | D2 的台账可见性按 `instruments.org_id` 收敛，旧夹具「商户根 org + 站点 oid」只在 #1911 分支下自洽；生产形态 = 乐器归属网点组织（§1 事实 3）。`mkLossInstrument` 的 11 个调用点不经过列表作用域；#2510 的 `org_id = tenant_id` 是其「旧口径不可用」负例的组成部分。红绿实证见 §3 F6 | 若审计要求统一全部同形态夹具 → 属夹具一致性清理，另立 Follow-up（不阻塞本单）；若审计判定「改既有 #2615 测试 = 同单改验收规则」→ 见 §7.2a 冻结边界：这是**既有夹具形态修正**（断言未动、期望值未动），非验收规则变更，如仍拒绝则回 Owner 裁定后重出计划 |
| **D11**（Rev 4）#2578 共享导出夹具只补 **org 域种子**（`instrument_export_scope_2578_test.go` 的 `exportFixture2578` + `mk()` + 4 次调用），断言/期望值/用例名/token 不变；`instrument_perm_2586_test.go` / `instrument_sheets_2702_test.go` / `instrument_read_perm_2587_test.go` 与 `scripts/verify-2578.sh` / `verify-2586.sh` / `verify-2702.sh` **零改动** | architect | D2 让导出与列表共用 `ApplyOrgScope`；`org_id IS NULL` 的夹具在旧口径（#1911 站点聚合）下自洽、在新口径下不可见。生产形态 = `instruments.org_id` 恒写入（§1 事实 3；#3241 同类修正原文「seed the visible-range columns production always writes」）。红绿实证见 §3 F7；调用面分类见 §1 事实 15 | 若审计要求「改读取作用域为站点所属 org」（option B：`site_id IN (SELECT id FROM sites WHERE org_id IN ?)`）→ 与 D2「单一判定」冲突，且会把「乐器 org 与站点 org 不一致」的历史行由不可见变可见（新增可见面，需重写 R2/R4/R5/R7），回 Architect 重出计划；若审计判定「改既有 #2578 测试 = 同单改验收规则」→ 同 D10：既有夹具形态修正，断言未动，非规则变更 |

## Core Update

| 文档 | 章节 | 改法 |
|------|------|------|
| `docs/spec/permissions.md` | `### 3.2.1 乐器管理页 操作-权限矩阵（#2043）` 的「查看列表/详情」备注 | 把「+ 数据范围（本网点/商户）」改为「+ 数据范围（见 §3.2.2）」 |
| `docs/spec/permissions.md` | 新增 `### 3.2.2 数据可见范围口径（#3234）` | 表格 4 行：商户管理员/直属员工/商户直属技师 → 商户子树；网点管理员 → 本组织 + 下级网点；网点员工 → 当前登录组织（**登录时选定的网点**，不再聚合 `site_members` 全部站点）；顾客 → 无组织范围。并写明唯一谓词 `GetVisibleOrgIDs` 与「乐器/库存/订单/丢失台账同口径」 |

`AGENTS.md` 的 `## Core Documents` 未把可见范围列为独立核心文档；本单不触碰 `docs/spec/ui/ui.md`（无 UI 行为变化）。

## Out of Scope

- **维修师身份模型/组织拓扑**：随父单 #3231 abort 作废，本单不建组织、不写 IAM 关系、不动 `technician_profiles`。
- **关系角色白名单收口（#3257）与技师 fn 补写链路（#3258）**：本单只消费「技师 = 商户直属」的前提，不实施。
- **`business_role` 取值新增（父单 #3235 方向）/ 全量判据矩阵（#3242）**：本单不新增 `business_role` 取值。
- **乐器按 ID 的写/读端点隔离缺口（#3241 / #3246）**：`GET /api/merchant/inventory` 的 `current_site_id` 直查、`PUT/DELETE /api/instruments/:id` 的组织级隔离均不在本单；本单只收敛「列表/下拉/库存汇总站点」口径。
- **`GetVisibleOrgIDs` 的 IAM 降级路径（查询失败 → `[orgID]`）**：保持现状（D4）。
- **前端任何改动**：无（前端只消费接口返回集合；码表/文案/交互零改动）。
- **多网点员工跨站点维修工作面的口径**：维修单列表按 `site_members` 聚合属维修域既有语义（#1911 后续项），不在本单「数据可见范围」内。
- **验收工具/规则的其它改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**` 零改动；唯一例外是 F4（`scripts/verify-2515.sh` 的 r3 期望值）与 F5（`backend/middleware/visible_org_fn_3257_test.go` 的负例身份迁移，**证据脚本 `scripts/verify-3257.sh` 零改动**）与 F6（`backend/handlers/instrument_loss_list_2615_test.go` 的夹具 org 域，**断言/期望值/用例名零改动**）与 **（Rev 4）** F7（`backend/handlers/instrument_export_scope_2578_test.go` 的夹具 org 域，**断言/token/用例名零改动**，且 `scripts/verify-2578.sh` / `verify-2586.sh` / `verify-2702.sh` **三脚本零改动**；本单只新增 `scripts/verify-3234.sh` 的 r7 分支），均已在 D5/D9/D10/D11 与 §3 显式登记。
- **同形态夹具的一致性清理**（`backend/handlers/instrument_loss_test.go:87` 的 `mkLossInstrument`、`:466` 的 #2510 跨站夹具）：见 D10 的显式裁定，不在本单。**（Rev 4）** 其余「只写 `site` 不写 `org`」的测试夹具（`grep -rn "models.Instrument{" backend/handlers/*_test.go` 命中的 `bind_scoped_2883_test.go` / `deposit_tier_request_2357_test.go` / `instrument_price_contract_test.go` / `pricing_deposit_readpath_2406_test.go` / `public_instruments_sort_3047_test.go` / `rental_calculate_2414_test.go` / `merchant_technician_fn_3257_test.go` 等）已逐条判定为**不经读作用域**（按 ID 写入哨兵、服务层计算或 `db.Model(...).Update` 用法），不在本单扩大；若后续判定有残留，按 Reflection Matrix 末行的双扫规则另立 Follow-up。

## Dependencies

无前置 Issue（本单为原子口径改动：一个中间件谓词 + 一个作用域函数 + 其测试与证据；不依赖其它单的实施）。

### Workload

- Size: L
- Basis: 12 个实现/测试/文档文件（2 个源码 + 7 个测试 + 2 个脚本 + 1 个核心文档）+ 7 条证据行 + 1 个共享谓词的 12 处消费者影响面核对 + 3 处跨单既有守护/夹具修正（#3257 R8 的 `plain` 负例身份迁移，脚本零改动；#2615 台账夹具 org 域修正，产品代码零改动；#2578 共享导出夹具 org 域修正，产品代码与断言零改动、覆盖 #2578/#2586/#2702 三个既有用例）+ 1 个测试夹具复用面分类（6 调用点 / 4 文件）；无 migration、无新路由、无跨仓依赖
- Confidence: medium

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3234/R1-visible-org.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R2-instrument-scope.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R3-loss-ledger-flip.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R4-inventory-sites.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R5-filter-sites.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R6-build-smoke.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| docs/evidence/3234/R7-export-fixture.txt | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3234.sh r1` | `docs/evidence/3234/R1-visible-org.txt` | exit 0；首行 provenance；`-run TestVisibleOrgIDs`（同时命中 `TestVisibleOrgIDs2849` / `TestVisibleOrgIDsTechnicianFn3257` / `TestVisibleOrgIDs3234` 三个用例）输出的 token 与末行 `RESULT: PASS` | `VIS_MERCHANT_STAFF_ORGS=4`、`VIS_MERCHANT_STAFF_HAS_ROOT=1`、`VIS_MERCHANT_MEMBER_ORGS=4`、`VIS_MERCHANT_TECH_ORGS=4`、`VIS_SITE_STAFF_ORGS=1`、`VIS_SITE_ADMIN_ORGS=2`、`VIS_CUSTOMER_ORGS=0`、`VIS_CROSS_MERCHANT=0`、`FN_VIS_MERCHANT_TECH_ORGS=4`、`FN_VIS_MISMATCH=0` | 不改 D1 → 直属员工仍只含 1 个组织（`VIS_MERCHANT_STAFF_ORGS` 保持 1）；把网点员工也放到 `default` 分支 → `VIS_SITE_STAFF_ORGS` 变 2 或 4；删 #2849 分支同时漏掉新分支 → `VIS_MERCHANT_TECH_ORGS` 变 1；**不迁移 #3257 的 `plain` 负例身份（§3 F5）→ `FN_VIS_MISMATCH` 变 1 且 R1 exit 非 0（#3257 R8 同时变红）** | dev |
| R2 | `bash scripts/verify-3234.sh r2` | `docs/evidence/3234/R2-instrument-scope.txt` | exit 0；首行 provenance；`-run TestScope3234Instruments` 的 token 与末行 `RESULT: PASS` | `LIST_MERCHANT_STAFF_SNS=2`、`LIST_MULTISITE_STAFF_SNS=1`、`LIST_MULTISITE_SITE_B_SNS=0`、`LIST_MERCHANT_TECH_SNS=2`、`LIST_SITE_TECH_SNS=1`、`LIST_MERCHANT_ADMIN_SNS=2`、`LIST_CROSS_MERCHANT_SNS=0` | 保留 #1911 分支 → `LIST_MULTISITE_STAFF_SNS` 变 2；不改 D1 → `LIST_MERCHANT_STAFF_SNS` 保持 0（空列表）；把 scope 删成无过滤 → `LIST_CROSS_MERCHANT_SNS` 变 1 | dev |
| R3 | `bash scripts/verify-3234.sh r3` | `docs/evidence/3234/R3-loss-ledger-flip.txt` | exit 0；首行 provenance；`-run TestInstrumentLoss`（同域 19 个用例：#2515 5 个 + #2615 2 个 + #2510 5 个 + 基础 `TestInstrumentLoss_*` 7 个）的 token 与末行 `RESULT: PASS` | `LOSS_MULTISITE_ROWS=1`、`LOSS_MULTISITE_SITE_B_ROWS=0`、`LOSS_SITE_A_ROWS=1`、`LOSS_CROSS_SITE_LEAK=0`、`LOSS_LIST_TOTAL=3`、`LOSS_LIST_PAGE_LEN=2`、`LOSS_LIST_STATUS_OPEN=2`、`LOSS_LIST_STATUS_RESTORED=1`、`LOSS_LEGACY_NO_PARAMS_ROWS=200`、`LOSS_LEGACY_NO_PARAMS_TOTAL=200` | 台账未随口径同步 → `LOSS_MULTISITE_ROWS` 变 2；按 tenant 放宽 → `LOSS_CROSS_SITE_LEAK` 变 1；漏掉站点隔离 → `LOSS_SITE_A_ROWS` 变 2；**#2615 夹具 org 域未按 §3 F6 修正 → `LOSS_LIST_TOTAL` / `LOSS_LIST_PAGE_LEN` / `LOSS_LEGACY_NO_PARAMS_ROWS` / `LOSS_LEGACY_NO_PARAMS_TOTAL` 变 0** | dev |
| R4 | `bash scripts/verify-3234.sh r4` | `docs/evidence/3234/R4-inventory-sites.txt` | exit 0；首行 provenance；`-run TestScope3234Inventory` 的 token 与末行 `RESULT: PASS` | `INV_RENT_MERCHANT_STAFF_ROWS=2`、`INV_RENT_SITE_STAFF_ROWS=1`、`SITES_MERCHANT_STAFF_ROWS=2`、`SITES_CROSS_MERCHANT_ROWS=0` | 不改 D1 → 直属员工库存为空（`INV_RENT_MERCHANT_STAFF_ROWS` 保持 0）；网点员工越界 → `INV_RENT_SITE_STAFF_ROWS` 变 2；站点列表不过滤租户 → `SITES_CROSS_MERCHANT_ROWS` 变 1 | dev |
| R5 | `bash scripts/verify-3234.sh r5` | `docs/evidence/3234/R5-filter-sites.txt` | exit 0；首行 provenance；`-run TestScope3234FilterSites` 的 token 与末行 `RESULT: PASS` | `FILTER_SITES_MERCHANT_STAFF=2`、`FILTER_SITES_SITE_STAFF=1`、`FILTER_SITES_CROSS_MERCHANT=0` | 不改 D3 → 网点员工的下拉仍含 2 个网点（`FILTER_SITES_SITE_STAFF` 保持 2）；不加租户限定 → `FILTER_SITES_CROSS_MERCHANT` 变 1；把 `org_id` 写成无限定列 → 查询报二义错误（exit 非 0） | dev |
| R6 | `bash scripts/verify-3234.sh r6` | `docs/evidence/3234/R6-build-smoke.txt` | exit 0；首行 provenance；`cd backend` 后构建与「全包编译、不执行用例」的编译冒烟退出码与末行 `RESULT: PASS` | `R6_BUILD_EXIT=0`、`R6_COMPILE_SMOKE_EXIT=0` | 删除使用的 `services` import → 构建非 0；测试文件引用未定义符号 → 编译冒烟非 0 | dev |
| R7 | `bash scripts/verify-3234.sh r7` | `docs/evidence/3234/R7-export-fixture.txt` | exit 0；首行 provenance；`-run TestExportScope2578`（同一次运行还命中 `TestExportPerm2586` / `TestExportSingleSheet2702`；runner 用 `field_of` 解析三份 `t.Logf`）的 token 与末行 `RESULT: PASS` | `EXPORT_SCOPE_SITE=2`、`EXPORT_SN_FILTER=1`、`EXPORT_CATEGORY_DESC=2`、`EXPORT_EXCLUDE=3`、`EXPORT_HEADER_SN=1`、`EXPORT_ROWS_EQ_LIST=1`、`EXPORT_WITH_READ_PERM_SNS=2`、`EXPORT_HTTP=200`、`EXPORT_DATA_ROWS=2` | #2578 夹具 org 域未按 §3 F7 修正 → 导出 `400/40006`，三个用例断红、token 全缺；站点收敛失效 → `EXPORT_SCOPE_SITE` 变 3；导出与列表口径分叉 → `EXPORT_ROWS_EQ_LIST` 变 0；把乐器 org 误写为 `tenantID` → `EXPORT_SCOPE_SITE` 变 0 且 `EXPORT_WITH_READ_PERM_SNS` 变 0 | dev |

### Files（变更文件清单）

- `backend/middleware/iam.go`
- `backend/handlers/api.go`
- `backend/middleware/visible_org_3234_test.go`
- `backend/middleware/visible_org_fn_3257_test.go`
- `backend/handlers/instrument_scope_3234_test.go`
- `backend/handlers/instrument_scope_1911_test.go`
- `backend/handlers/instrument_loss_2515_test.go`
- `backend/handlers/instrument_loss_list_2615_test.go`
- `backend/handlers/instrument_export_scope_2578_test.go`
- `scripts/verify-3234.sh`
- `scripts/verify-2515.sh`
- `docs/spec/permissions.md`
- `docs/evidence/3234/plan.md`
- `docs/evidence/3234/evidence.json`
- `docs/evidence/3234/R1-visible-org.txt`
- `docs/evidence/3234/R2-instrument-scope.txt`
- `docs/evidence/3234/R3-loss-ledger-flip.txt`
- `docs/evidence/3234/R4-inventory-sites.txt`
- `docs/evidence/3234/R5-filter-sites.txt`
- `docs/evidence/3234/R6-build-smoke.txt`
- `docs/evidence/3234/R7-export-fixture.txt`
- `docs/evidence/3234/pre-ready-3234.json`

*Model: deepseek/flash*



