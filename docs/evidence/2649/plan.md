## Accepted Plan — #2649（#2455 Round 1 审计剩余增量：R11 sync tenant 纠正语义 + R12 孤儿组织补偿 + R2 `ORG_COUNT_UNCHANGED` 口径）

> **来源**：#2455 Round 1 审计（Bug 1 / Bug 3 / R2 token）在 Owner 2026-11-28「计划冻结」裁定后**另立本单**承接；#2455 仍按其已接受合同（R1–R10）验收，不再回头扩计划。本单不改 #2455 的 Accepted Plan 与 `docs/evidence/2455/plan.md`（四源 hash 不变）。
> **本单口径（Issue 正文已裁定）**：
> ① **R11** = 「第二子用例目标名改 `test-site-2` + 测试内显式执行真实 `up.sql` + 断言按 `id` 精确定位」，并登记「不再覆盖『跨 tenant 同名后纠正』正向语义」这一边界（改为冲突语义的负例）。
> ② **R12** = 「best-effort `DeleteOrganization(...)` 补偿 + `CRITICAL` 日志」（对齐 #2552 D5），产物必须出现 `ORG_COUNT_UNCHANGED=1`。
> ③ **R2 token** = 选 **Option 1：补断言并重生成**（禁止「期望有、artifact 无」）。
> **不改生产语义**：`SyncOrganizations` 保持「同名纠正被索引拒绝 → 记 conflict、tenant 不变」；`CreateSite` 只在本地落库失败分支新增补偿，409/40900 与中文文案不变。

## 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/iam_proxy_test.go` → `TestSyncOrganizations_SiteTenantID/update existing site with wrong tenant_id` | 在同一 tenant 下造两条同名 site（`test-site`，且两条共用同一 `org_id`），断言 sync 把「错租户那条」的 `tenant_id` 纠正为商户 org | 第二子用例改用**独立 `org_id`** + 名称 `test-site-2`，在**已建 `uq_sites_tenant_name` 的真实 schema** 上跑，并按 `id` 断言「tenant 被纠正、name 未被改写、该 id 恰好一行」；同名场景翻转为**负例**：目标 tenant 已有同名行时纠正被索引拒绝（`conflicts>=1`、tenant 不变） | `uq_sites_tenant_name` 使旧 fixture 前提非法（同 tenant 同名 + 同 `org_id` 双行），旧断言在同名场景下不再成立（转为冲突语义）；AGENTS.md §语义变更要求翻转并登记 |
| `docs/evidence/2455/R2-create-conflict.txt`（对应 #2455 矩阵 R2 期望 `ORG_COUNT_UNCHANGED=1`） | 计划期望有该 token，artifact 没有（期望/产物脱节） | R2 用例新增 `ORG_COUNT_UNCHANGED=1` 断言并重生成 artifact；#2455 `evidence.json` 的 R2 行 `assert`/`actual` 同步 | 不得以「计划有、产物无」结案（本单正文第 3 项） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R11 同步 tenant 纠正在真实唯一索引下的语义 | `backend/handlers/iam_proxy_test.go`（`TestSyncOrganizations_SiteTenantID`，被测对象 `SyncOrganizations` 不改） | `POST /api/iam/organizations/sync`（handler 直连 fake IAM） | ① 本地 site 的 `org_id` 属于当前商户子组织、`tenant_id` 为错误租户、目标名称无冲突；② 目标 tenant 已存在同名且非软删的 site | 后端 | ① `tenant_id` 被纠正为商户 org（按 `id` 断言、单行）、`name` 未被改写；索引在用例内确实存在（`pg_indexes`）；② 纠正被 `uq_sites_tenant_name` 拒绝：`conflicts>=1` 且该行 `tenant_id`/`name` 均不变（`23505` 只记 conflict，不静默改写） | R11 |
| R12 `23505` 竞态后 IAM 组织补偿 | `backend/handlers/site.go`（`CreateSite` 的 `db.Create` 失败分支）、`backend/handlers/site_org_compensation_2649_test.go` | `POST /api/merchant/sites` | IAM 组织已创建成功 → 本地 `db.Create` 撞 `uq_sites_tenant_name`（hook 内预先插入同名行） | 后端 | 响应仍为 HTTP 409 + `40900`；IAM 组织被 best-effort 删除（`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`）；本地不落半态（`LOCAL_ROWS_ADDED=0`）；删除失败时只记 `CRITICAL` 日志，响应仍是 409（不退化为 500） | R12 |
| R2 `ORG_COUNT_UNCHANGED` 期望与产物一致 | `backend/handlers/site_name_unique_2455_test.go`（`TestCreateSite_DuplicateNameRejectedByIAM_2455`）、`scripts/verify-2455.sh` | `POST /api/merchant/sites` | 同商户已存在同名网点，fake IAM 返回组织名冲突（409） | 后端 | 既有 token 不变（`HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`）且新增 `ORG_COUNT_UNCHANGED=1`；重生成的 `docs/evidence/2455/R2-create-conflict.txt` 与 `docs/evidence/2649/R2-org-count.txt` 均含该 token | R2 |

## Input Truth & Tool Preflight

- **Source of truth**：
  - 基线 = `origin/issue-2455`（`fix(issue-2455)` = `704c59e2d`，含迁移 `20261123002_site_name_unique_2455.up.sql` 与 `site.go` 的 `isUniqueViolation` 分支）。`origin/develop` 当前**不含** #2455（`git merge-base --is-ancestor origin/issue-2455 origin/develop` = false）→ 执行前必须等 #2455 `status:done` 且已合入 `origin/develop`（见 `## Dependencies`）。
  - 迁移口径：`CREATE UNIQUE INDEX IF NOT EXISTS uq_sites_tenant_name ON sites (tenant_id, lower(name)) WHERE deleted_at IS NULL`；建索引前对存量同商户重名 `RAISE EXCEPTION`（fail-fast）。
  - `SyncOrganizations` 现状：`Where("org_id = ?", org.ID).First(&existingSite)` → `Updates({name, tenant_id})`；更新失败时仅 `log.Printf` + `conflicts++`（`backend/handlers/iam_proxy.go:784-800`，本单不改该逻辑，只补测试与 schema 代表性）。
  - `CreateSite` 现状：IAM 先行（`CreateOrganizationWithToken`）→ `db.Create` 失败时 `isUniqueViolation(err)` → 409/40900；该分支**当前无 IAM 补偿**。
  - 补偿先例：`backend/handlers/transit_site_admin.go`（#2552 D5）在本地落库失败时 `DeleteOrganization(createdOrg.OrgID)` best-effort + `CRITICAL` 日志。`CreateSite` 的组织是**用户 token 创建**，对称的补偿 API 是 `services.DeleteOrganizationWithToken(userToken, siteOrgID)`（`DELETE /api/v1/namespaces/<ns>/organizations/<id>`，期望 200/204）。
  - 期望来源：`docs/evidence/2455/plan.md` 的 R2 矩阵行含 `ORG_COUNT_UNCHANGED=1`；`docs/evidence/2455/R2-create-conflict.txt` 无该 token（`git grep -n ORG_COUNT_UNCHANGED` 仅命中 plan.md）。
- **差异核对**：
  - `origin/issue-2455:backend/handlers/iam_proxy_test.go` 内无任何 #2455 改动（Round 1 Bug 1 未落地）→ R11 归属本单。
  - `origin/issue-2455:backend/handlers/site.go:520` 的 `isUniqueViolation` 分支无删除调用 → R12 归属本单。
  - `scripts/verify-2455.sh` 的 `row_r2` 不 grep `ORG_COUNT_UNCHANGED` → R2 口径缺口归属本单。
- **损坏输入拒绝**：
  - 若合并后同包 helper（`applySiteNameIndex2455` / `fakeIAMSite2455` / `seedMerchant2455` / `siteNameRouter2455` / `postSite2455`）不存在或语义改变 → **停止并回 Architect**（`status:analysis`），不得自造等价 fixture 静默绕过，也不得改断言口径凑绿。
  - 若 `DeleteOrganizationWithToken` 在基线中不存在 → 停止回 Architect（不得改用 client-credentials 版本冒充用户 token 语义）。
- **工具盲区**：
  - 测试库由 GORM `AutoMigrate` 建表，**不含**迁移里的原生索引 → R11/R12 必须在用例内执行真实 `up.sql` 并断言 `pg_indexes`（否则永远在「无索引 schema」下假绿，正是 Round 1 Bug 1 的成因）。
  - `log` 断言用 stdlib `log.SetOutput` 捕获（同包用例串行，不 `t.Parallel`），断言后立即恢复原 writer。
  - `go test` 必须 `-count=1`（避免缓存把旧 schema 结果当新证据）。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | R11 fixture 方案 = 「改名 + 测试内显式建索引 + 按 `id` 断言」，不采用「独立同名 org」或「先软删」两种不可行写法（Round 1 已实测：前者与上一行同 tenant 同名冲突；后者让 `parent org` 解析失败） | Architect | 本计划锁定（Issue 正文已定） | 阻塞实现 |
| D2 | R11 的**语义方向** = 「同名纠正被索引拒绝 → 记 conflict、`tenant_id` 不变」，即生产代码 `iam_proxy.go` **不改**；旧正向场景登记为负例，正向用例改用不冲突名称 | Architect | 本计划锁定 | 若要求「纠正时自动改名/跳过冲突」→ 属新规格，另立 Issue，回 Architect |
| D3 | R12 补偿 = best-effort `DeleteOrganizationWithToken(userToken, siteOrgID)` + 失败时 `CRITICAL` 日志；补偿失败**不重试**、不改变对外语义（仍 409/40900）；补偿覆盖 `db.Create` 失败的**全部**分支（`23505` 与其它本地失败共用同一代码块，与 #2552 D5 一致），但 R12 的 artifact 只对 `23505` 竞态取证 | Architect | 本计划锁定 | 阻塞实现 |
| D4 | R2 token 选 **Option 1（补断言 + 重生成）**：不改 #2455 冻结的 Accepted Plan 文本与 `plan.md`；`docs/evidence/2455/R2-create-conflict.txt` 由**本单 fix commit** 重新生成（首行 provenance 指向本单 fix），其 `evidence.json` 的 R2 行 `assert`/`actual` 同步更新并在 `actual` 标注「由 #2649 重新生成」 | Architect | 本计划锁定 | 若审计要求保留 2455 原 artifact 不变 → 回 Architect（改为在 2455 evidence.json 登记「token 由 #2649 承接」） |
| D5 | 执行顺序：本单在 #2455 合并进 `origin/develop` **之后**才开工（`/work` 见依赖未满足必须 HOLD，禁止在 #2455 分支上叠加改动、禁止 cherry-pick） | Architect | 本计划锁定 | HOLD（不阻塞批次其余任务） |
| D6 | 证据脚本按单归属：R11/R12/R2 的合同产物写 `docs/evidence/2649/`；`docs/evidence/2455/R2-create-conflict.txt` 仅作为被刷新对象（同一内容、同一 provenance），不参与本单 P12 行映射 | Architect | 本计划锁定 | 阻塞实现 |
| D7 | 不新增 UI/前端改动、不改 API 契约（补偿为服务端内部行为），故无 `evidence_type: static` 豁免需求 | Architect | 本计划锁定 | 若审计要求 API 文档补注 → 另立文档单 |

## Out of Scope

- `SyncOrganizations` 生产语义变更（同名纠正自动改名、跳名、预检）：需新规格，另立 Issue；本单只补测试与 schema 代表性。
- `iam_proxy.go` 生产代码任何改动（R11 只改测试）。
- 本地非唯一约束失败（500 分支）的**独立取证**：与 `23505` 共用同一补偿代码块，R12 不单列证据行。
- #2455 的存量命名对齐执行与回执（ops，`[Ops-Followup of #2455]` 承载）。
- #2455 的前端身份上下文（R6–R8）与迁移 R1 本身（已在 #2455 验收）。
- #2455 的 Accepted Plan 文本、`docs/evidence/2455/plan.md`、`docs/evidence/2455/pre-ready-2455.json`（冻结，四源 hash 不变）。
- 全量 `go test ./...`（由批次 gate 承担，本单只跑定向用例）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R11 | 测试库 `SetupTestDB`（干净）+ 用例内执行真实 `20261123002…up.sql`；mock IAM：merchant org=fixed + 子 org `site2OrgID`(name=`test-site-2`) + 子 org `siteNegOrgID`(name=`test-site-neg`)；seed：`(tenant=0000…, name=test-site-2, org=site2OrgID)`、`(tenant=merchantOrgID, name=test-site-neg, org=random)`、`(tenant=0000…, name=test-site-neg, org=siteNegOrgID)` | `IAMProxyHandler.SyncOrganizations`（`POST /api/iam/organizations/sync`） | `docs/evidence/2649/R11-sync-tenant.txt` |
| R12 | 测试库 + 真实唯一索引；`fakeIAMSite2455` 记录已建组织 id 集合；`setOnCreate` hook 在 IAM 建组织成功后插入同名本地行，使 `db.Create` 撞 `23505`；负例：fake `DELETE` 返回 500 | `SiteHandler.CreateSite`（`POST /api/merchant/sites`） | `docs/evidence/2649/R12-orphan-compensation.txt` |
| R2 | 同 #2455 R2 fixture：tenant 内已存在 `卡丹萨乐器`，IAM 已登记同名组织；请求 `{"name":"卡丹萨乐器"}` 与 `{"name":"  卡丹萨乐器  "}` | `SiteHandler.CreateSite`（fake IAM 组织名冲突） | `docs/evidence/2649/R2-org-count.txt` |

### Assertions

- R11：`INDEX_APPLIED=1`（用例内 `pg_indexes` 命中 `uq_sites_tenant_name`）、`TENANT_CORRECTED=1`、`ASSERT_BY_ID=1`（按 `id` 命中且恰好 1 行）、`NAME_STABLE=1`（`name` 仍为 `test-site-2`）、`DUP_CORRECTION_TENANT_UNCHANGED=1`、`DUP_CORRECTION_CONFLICTS=1`、`SAME_NAME_CORRECTION_POSITIVE_COVERED=0`（边界登记：同名纠正不再作为正向覆盖）。
  - 负例：`INDEX_APPLIED=0`（用例没在含索引的 schema 上跑）→ FAIL；`DUP_CORRECTION_TENANT_UNCHANGED=0`（同名纠正被静默放行/改写）→ FAIL；断言仍用 `org_id` 定位（多行歧义）→ FAIL。
- R12：`HTTP=409`、`CODE=40900`、`IAM_CREATE_CALLS=1`、`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`、`LOCAL_ROWS_ADDED=0`；负例分支：`NEG_HTTP=409`、`NEG_COMP_ERR_LOGGED=1`（`CRITICAL` 日志出现）、`NEG_ORG_COUNT_UNCHANGED=0`（best-effort 失败时孤儿保留，语义明确记录）。
  - 负例：`ORG_COUNT_UNCHANGED=0`（未补偿 → 孤儿组织）→ FAIL；`ORG_DELETE_CALLS=0`（从未尝试补偿）→ FAIL；`NEG_HTTP=500`（补偿失败把对外 409 变成 500）→ FAIL。
- R2：`HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`、`ORG_COUNT_UNCHANGED=1`。
  - 负例：`ORG_COUNT_UNCHANGED=0`（IAM 冲突路径仍产生组织）→ FAIL；`MSG_ZH=0`（回退英文 IAM 原文）→ FAIL。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`；`docs/evidence/2455/R2-create-conflict.txt` 由本单 fix commit 重新生成，provenance 与上同。
- 负例（跨行）：任何 artifact 出现「已改名 existing site」「跳过唯一索引」「tenant 已纠正」但实际未纠正 的语义 → FAIL。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2649/R11-sync-tenant.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2649/R12-orphan-compensation.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2649/R2-org-count.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `TestSyncOrganizations_SiteTenantID` 在「tenant 纠正」断言上假绿 | 同 tenant 同名两条 site 共用同一 `org_id` | fixture 前提被新唯一索引判为非法，且 `Where("org_id")` 命中多行 | 断言不按 `id`，也不检查单行性 | 其它 sync 用例（`TestSyncUsers_*`）、批量导入 | 测试 fixture（`iam_proxy_test.go`） | R11 先在无索引 schema 上复现歧义（`ASSERT_BY_ID=0`），再在真实索引下转绿 | 断言一律按 `id`；fixture 名/org 唯一化 |
| 测试库 AutoMigrate 不含迁移原生索引 → 用例永不覆盖生产 schema | 测试库建表走 GORM，不跑迁移 SQL | 工具盲区未在计划中兜底 | 无 `pg_indexes` 断言 | 所有依赖唯一索引的 handlers 用例 | 测试内显式执行真实 `up.sql` | R11/R12 `INDEX_APPLIED=1` | 索引类验收必须断言 `pg_indexes` |
| 竞赛/导入绕行撞 `23505` 后 IAM 组织变孤儿 | IAM 建组织成功、本地 `db.Create` 失败 | 失败分支只返回 409，无补偿 | 只断言 409，不断言 IAM 组织数 | 中转网点创建（#2552 已修）、商户创建 | handler 失败分支（`site.go`） | R12 `ORG_COUNT_UNCHANGED=0` → 修复后 `=1` | 本地落库失败一律补偿 + `CRITICAL` 日志 |
| 补偿失败被静默吞掉 | fake IAM `DELETE` 报错 | 只「删除成功」有日志 | 无失败路径用例 | #2552 同类分支 | handler 日志层 | R12 负例 `NEG_COMP_ERR_LOGGED=1` | 失败必记 `CRITICAL`，不改对外语义 |
| 计划期望 token 与 artifact 脱节 | R2 期望 `ORG_COUNT_UNCHANGED=1`，artifact 无 | 生成器未实现该断言，只改了模板文字 | 无「期望 token ⊆ artifact」校验 | 其它 R 行的 token 期望 | 测试 + `scripts/verify-2455.sh` `row_r2` | R2 artifact 增 token 并重生成 | 期望 token 必须由用例 `t.Logf` 产出 |
| 同名纠正场景的正向覆盖被悄悄删除 | fixture 改名后不再覆盖同名 | 只改 fixture 不登记边界 | 无负例 | 其它被新约束翻转的用例 | 测试负例子用例 | R11 负例 `DUP_CORRECTION_TENANT_UNCHANGED=1` | 「被翻转的既有断言」表 + 负例行 |
| 断言按 `org_id` 定位导致读错行 | 两行共享 `org_id` | 未按主键定位 | 断言不校验行数 | 其它 sync/导入断言 | 测试断言 | R11 `ASSERT_BY_ID=1` | 主键断言 + 行数断言 |
| 单测绿 ≠ 生产 schema 等价 | 只在 AutoMigrate schema 上跑 | 缺少 schema 等价性断言 | 无索引存在性断言 | 迁移相关全部验收 | 测试 + 迁移执行 | R11 `INDEX_APPLIED=1` | 迁移工件在测试内真实执行 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R11 | `bash scripts/verify-2649.sh r11` | `docs/evidence/2649/R11-sync-tenant.txt` | exit 0；grep `INDEX_APPLIED=1`、`TENANT_CORRECTED=1`、`ASSERT_BY_ID=1`、`NAME_STABLE=1`、`DUP_CORRECTION_TENANT_UNCHANGED=1`、`DUP_CORRECTION_CONFLICTS=1`、`SAME_NAME_CORRECTION_POSITIVE_COVERED=0` | PASS | `INDEX_APPLIED=0`（未在含索引 schema 上跑）或 `DUP_CORRECTION_TENANT_UNCHANGED=0`（同名纠正被放行）→ FAIL | dev |
| R12 | `bash scripts/verify-2649.sh r12` | `docs/evidence/2649/R12-orphan-compensation.txt` | exit 0；grep `HTTP=409`、`CODE=40900`、`IAM_CREATE_CALLS=1`、`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`、`LOCAL_ROWS_ADDED=0`、`NEG_HTTP=409`、`NEG_COMP_ERR_LOGGED=1` | PASS | `ORG_COUNT_UNCHANGED=0`（孤儿未补偿）或 `ORG_DELETE_CALLS=0`（未尝试补偿）或 `NEG_HTTP=500` → FAIL | dev |
| R2 | `bash scripts/verify-2649.sh r2` | `docs/evidence/2649/R2-org-count.txt` | exit 0；grep `HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`、`ORG_COUNT_UNCHANGED=1` | PASS | `ORG_COUNT_UNCHANGED=0`（IAM 冲突路径产生组织）或 `MSG_ZH=0` → FAIL | dev |

### Workload

- Size: L
- Basis: 4 个 Go/脚本文件（`site.go` + 2 个测试文件 + 1 个新验证脚本）+ 1 个既有脚本修订 + 3 条证据行（R11/R12/R2）+ 1 份跨单证据刷新（2455 R2 artifact 与 evidence.json）+ 显式前置依赖（#2455 合并）
- Confidence: medium（R11 复用 #2455 已合入的同包 helper；若合并后 helper 语义漂移需回 Architect）

### Files（变更文件清单）

- `backend/handlers/site.go`
- `backend/handlers/iam_proxy_test.go`
- `backend/handlers/site_name_unique_2455_test.go`
- `backend/handlers/site_org_compensation_2649_test.go`
- `scripts/verify-2649.sh`
- `scripts/verify-2455.sh`
- `docs/evidence/2649/R11-sync-tenant.txt`
- `docs/evidence/2649/R12-orphan-compensation.txt`
- `docs/evidence/2649/R2-org-count.txt`
- `docs/evidence/2649/evidence.json`
- `docs/evidence/2649/plan.md`
- `docs/evidence/2649/pre-ready-2649.json`
- `docs/evidence/2455/R2-create-conflict.txt`
- `docs/evidence/2455/evidence.json`

## Dependencies

- #2455

### 依赖与关联说明（非硬依赖）

- **硬前置 #2455**：本单的三项都要改 #2455 分支上的文件（`site.go` 的 `23505` 分支、`site_name_unique_2455_test.go` 的 `fakeIAMSite2455`/`applySiteNameIndex2455`、`iam_proxy_test.go` 的 sync 用例、`docs/evidence/2455/*`）。#2455 当前为 `status:accepted`（计划冻结、Round 1 REJECTED，待 fixreview）且**未合入 `origin/develop`** → `/work` 必须 HOLD，不得在 #2455 分支上叠加或 cherry-pick。
- **开工前校验**（三条同时成立才可执行）：① `gh issue view 2455 --json labels` 含 `status:done`；② `git merge-base --is-ancestor origin/issue-2455 origin/develop` = true；③ `origin/develop` 上存在 `backend/database/migrations/20261123002_site_name_unique_2455.up.sql`、`applySiteNameIndex2455`、`fakeIAMSite2455`、`site.go` 的 `isUniqueViolation` 分支。任一不满足 → 保持 HOLD 并在 Work Summary 记录阻塞原因，不改计划。
- **R11 与 #2455 Bug 1 的分工**：Round 1 审计的 Bug 1（sync 用例 fixture）不在 #2455 冻结合同内，已由本单 R11 承接；#2455 的 Round 2 只按其 R1–R10 合同验收。
- **R12 与 #2552**：补偿口径复用 #2552 D5 先例（best-effort + `CRITICAL`），不引入新的补偿框架。
- **部署侧**：无新增部署动作（无迁移、无 DDL、无 API 变更）。

*Model: DeepSeek V4.1 Flash 1017*

