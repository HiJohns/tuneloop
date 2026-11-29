## Accepted Plan — #2649 Rev.2（#2455 剩余增量：R12 孤儿组织补偿 + R2 `ORG_COUNT_UNCHANGED` 口径）｜R11 按 Owner 范围裁定移出本单

> **来源**：#2455 Round 1 审计（Bug 3 / R2 token）在 Owner 2026-11-28「计划冻结」裁定后**另立本单**承接；#2455 仍按其已接受合同（R1–R10）验收（已 `status:done` 并合入 `origin/develop`）。
>
> **Rev.2 说明（按 Owner 范围裁定 + `/work` Escalation Packet 收敛合同）**：
> ① **R11 移出本单**：Owner 2026-11-28T17:52 已裁定「R11（`SyncOrganizations` 在唯一索引下的 tenant 纠正语义）已解冻回 #2455」并在 #2455 Rev.7 落地、审计 PASS、随 `62af39f81` 合入 `origin/develop`。因此 Rev.2 把 R11 从 **Verification Matrix / Assertions / G0 / Evidence Contract / Artifact Provenance / Files** 全部移除，合同收敛为 **R12 + R2 两行**；`backend/handlers/iam_proxy_test.go` 与 `docs/evidence/2649/R11-sync-tenant.txt` 不再属本单（分支 `origin/issue-2649` 亦未修改该测试文件，`git diff --name-only origin/develop...origin/issue-2649` 无该路径）。
> ② **R11 残留的负例缺口不在本单扩面**：已合入的 #2455 用例只覆盖「不冲突的正向纠正」，**同 tenant 同名纠正被 `uq_sites_tenant_name` 拒绝**的负例仍未覆盖；按 #183 三分法（未观察到错误 + 冻结合同外的验收缺口）另立 **#2671**（`followup:acceptance`，`status:todo`），不在本单加行。
> ③ **`scripts/verify-2649.sh` 已同步收敛**：分支实现只有 `r12` / `r2` 两个子命令（`usage: <r12|r2>`），Rev.2 合同命令与之一致。
> ④ **不改生产语义**：`SyncOrganizations` 不在本单改动；`CreateSite` 只在本地落库失败分支新增补偿，`409/40900` 与中文文案不变。
>
> **本单口径**：
> - **R12** = 「best-effort `DeleteOrganizationWithToken(...)` 补偿 + 失败 `CRITICAL` 日志」（对齐 #2552 D5），产物必须出现 `ORG_COUNT_UNCHANGED=1`。
> - **R2 token** = 选 **Option 1：补断言并重生成**（禁止「期望有、artifact 无」）。

## 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `docs/evidence/2455/R2-create-conflict.txt`（对应 #2455 矩阵 R2 期望 `ORG_COUNT_UNCHANGED=1`） | 计划期望有该 token，artifact 没有（期望/产物脱节） | R2 用例新增 `ORG_COUNT_UNCHANGED=1` 断言并重生成 artifact；#2455 `evidence.json` 的 R2 行 `assert`/`actual` 同步 | 不得以「计划有、产物无」结案（本单正文第 3 项） |
| 本单 Rev.1 矩阵 R11 行 | 「`INDEX_APPLIED=1` / `TENANT_CORRECTED=1` / `DUP_CORRECTION_*` 由本单取证」 | **该行整行移除**（语义由 #2455 已合入用例与另立 #2671 承接） | Owner 2026-11-28T17:52 范围裁定；#183 三分法 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R12 `23505` 竞态后 IAM 组织补偿 | `backend/handlers/site.go`（`CreateSite` 的本地落库失败分支）、`backend/handlers/site_org_compensation_2649_test.go` | `POST /api/merchant/sites` | IAM 组织已创建成功 → 本地 `db.Create` 撞 `uq_sites_tenant_name`（hook 内预先插入同名行） | 后端 | 响应仍为 HTTP 409 + `40900`；IAM 组织被 best-effort 删除（`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`）；本地不落半态（`LOCAL_ROWS_ADDED=0`）；删除失败时只记 `CRITICAL` 日志（`NEG_COMP_ERR_LOGGED=1`），对外仍是 409（`NEG_HTTP=409`，不退化为 500） | R12 |
| R2 `ORG_COUNT_UNCHANGED` 期望与产物一致 | `backend/handlers/site_name_unique_2455_test.go`（`TestCreateSite_DuplicateNameRejectedByIAM_2455`）、`scripts/verify-2455.sh`、`scripts/verify-2649.sh` | `POST /api/merchant/sites` | 同商户已存在同名网点，fake IAM 返回组织名冲突（409） | 后端 | 既有 token 不变（`HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`）且新增 `ORG_COUNT_UNCHANGED=1`；重生成的 `docs/evidence/2649/R2-org-count.txt` 与 `docs/evidence/2455/R2-create-conflict.txt` 均含该 token | R2 |

## Input Truth & Tool Preflight

- **Source of truth**：
  - 基线 = `origin/develop`（已含 #2455：迁移 `20261123002_site_name_unique_2455.up.sql`、`site.go` 的 `isUniqueViolation` 分支、同包 helper `applySiteNameIndex2455` / `fakeIAMSite2455` / `seedMerchant2455` / `siteNameRouter2455` / `postSite2455`）。
  - 迁移口径：`CREATE UNIQUE INDEX IF NOT EXISTS uq_sites_tenant_name ON sites (tenant_id, lower(name)) WHERE deleted_at IS NULL`；建索引前对存量同商户重名 `RAISE EXCEPTION`（fail-fast）。
  - `CreateSite` 现状（Rev.2 起）：IAM 先行（`CreateOrganizationWithToken`）→ `db.Create` 失败时（`23505` 与其它本地失败共用同一分支）先 best-effort `DeleteOrganizationWithToken(userToken, siteOrgID)` + 失败 `CRITICAL` 日志，再按既有映射返回 `409/40900`（`org_id` 缺失回落到商户锚点组织时**绝不删除锚点组织**）。
  - 补偿先例：`backend/handlers/transit_site_admin.go`（#2552 D5）best-effort `DeleteOrganization` + `CRITICAL`，本单不引入新补偿框架。
  - 期望来源：`docs/evidence/2455/plan.md` 的 R2 矩阵行含 `ORG_COUNT_UNCHANGED=1`；Rev.1 的 `docs/evidence/2455/R2-create-conflict.txt` 无该 token（`git grep -n ORG_COUNT_UNCHANGED` 仅命中 plan.md）。
- **差异核对**：
  - `git diff --name-only origin/develop...origin/issue-2649` 只含 `backend/handlers/site.go`、`backend/handlers/site_name_unique_2455_test.go`、`backend/handlers/site_org_compensation_2649_test.go`、`scripts/verify-2455.sh`、`scripts/verify-2649.sh`、`docs/evidence/2649/*`、`docs/evidence/2455/*` → **不含** `iam_proxy_test.go`（与 Rev.2 的 R11 移除一致）。
  - `scripts/verify-2649.sh` 的 `usage` 为 `<r12|r2>`，无 `r11` 子命令 → 合同不得再引用 `r11`。
- **损坏输入拒绝**：
  - 若合并后同包 helper 不存在或语义改变 → **停止并回 Architect**，不得自造等价 fixture 静默绕过，也不得改断言口径凑绿。
  - 若 `DeleteOrganizationWithToken` 不存在 → 停止回 Architect（不得改用 client-credentials 版本冒充用户 token 语义）。
- **工具盲区**：
  - 测试库由 GORM `AutoMigrate` 建表，**不含**迁移里的原生索引 → R12 必须在用例内执行真实 `up.sql` 并断言 `pg_indexes`（否则在「无索引 schema」下假绿）。
  - `log` 断言用 stdlib `log.SetOutput` 捕获（同包用例串行，不 `t.Parallel`），断言后立即恢复原 writer。
  - `go test` 必须 `-count=1`（避免缓存把旧 schema 结果当新证据）。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | **R11 归属（Rev.2）**：R11 不进本单合同；`SyncOrganizations` 生产代码与 `iam_proxy_test.go` 均不由本单改动 | Architect（Owner 2026-11-28T17:52 范围裁定） | 本计划锁定 | 若要求本单承接 R11 → 属范围回滚，回 Architect 并重走 Owner 裁定 |
| D2 | R11 残留的「同 tenant 同名纠正被索引拒绝」负例缺口 → 另立 **#2671**（`followup:acceptance`），本单不加行、不扩面 | Architect（#183 三分法） | 本计划锁定 | 若审计坚持在本单覆盖 → abort 本合同、重走 Owner 裁定 |
| D3 | R12 补偿 = best-effort `DeleteOrganizationWithToken(userToken, siteOrgID)` + 失败 `CRITICAL` 日志；补偿失败**不重试**、不改变对外语义（仍 409/40900）；补偿覆盖 `db.Create` 失败的**全部**分支（`23505` 与其它本地失败共用同一代码块，与 #2552 D5 一致），但 R12 的 artifact 只对 `23505` 竞态取证 | Architect | 本计划锁定 | 阻塞实现 |
| D4 | R2 token 选 **Option 1（补断言 + 重生成）**：不改 #2455 冻结的 Accepted Plan 文本与 `plan.md`；`docs/evidence/2455/R2-create-conflict.txt` 由**本单 fix commit** 重新生成（首行 provenance 指向本单 fix），其 `evidence.json` 的 R2 行 `assert`/`actual` 同步更新并在 `actual` 标注「由 #2649 重新生成」 | Architect | 本计划锁定 | 若审计要求保留 2455 原 artifact 不变 → 回 Architect（改为在 2455 evidence.json 登记「token 由 #2649 承接」） |
| D5 | 执行顺序：本单以合并后的 `origin/develop` 为基线（#2455 已 `status:done` 且已合入）→ 依赖已满足，无需 HOLD | Architect | 本计划锁定 | 若 `origin/develop` 回退掉 #2455（helper/迁移不存在）→ HOLD 并回 Architect |
| D6 | 证据脚本按单归属：R12/R2 的合同产物写 `docs/evidence/2649/`；`docs/evidence/2455/R2-create-conflict.txt` 仅作为被刷新对象（同一内容、同一 provenance），不参与本单 P12 行映射 | Architect | 本计划锁定 | 阻塞实现 |
| D7 | 不新增 UI/前端改动、不改 API 契约（补偿为服务端内部行为），故无 `evidence_type: static` 豁免需求 | Architect | 本计划锁定 | 若审计要求 API 文档补注 → 另立文档单 |
| D8 | **锚点组织保护（Rev.2 固化）**：`site.org_id` 缺失/为商户锚点组织时，失败分支**不得**调用 `DeleteOrganization*`（删除锚点等于删商户）；R12 的正向用例显式断言 `ORG_DELETE_CALLS=1` 发生在**新建的子组织**上 | Architect | 本计划锁定 | 若实现删除锚点组织 → 实现缺陷，`rejected` 走 `/fixreview` |

## Out of Scope

- `SyncOrganizations` 生产语义与 `backend/handlers/iam_proxy_test.go` 的任何改动（R11 已回 #2455；残留负例由 **#2671** 承接）。
- 本地非唯一约束失败（500 分支）的**独立取证**：与 `23505` 共用同一补偿代码块，R12 不单列证据行。
- #2455 的存量命名对齐执行与回执（ops，`[Ops-Followup of #2455]` 承载）。
- #2455 的前端身份上下文（R6–R8）与迁移 R1 本身（已在 #2455 验收）。
- #2455 的 Accepted Plan 文本、`docs/evidence/2455/plan.md`、`docs/evidence/2455/pre-ready-2455.json`（冻结，四源 hash 不变）。
- 全量 `go test ./...`（由批次 gate 承担，本单只跑定向用例）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R12 | 测试库 `SetupTestDB`（干净）+ 用例内执行真实 `20261123002…up.sql`；`fakeIAMSite2455` 记录已建组织 id 集合；`setOnCreate` hook 在 IAM 建组织成功后插入同名本地行，使 `db.Create` 撞 `23505`；负例：fake `DELETE` 返回 500 | `SiteHandler.CreateSite`（`POST /api/merchant/sites`） | `docs/evidence/2649/R12-orphan-compensation.txt` |
| R2 | 同 #2455 R2 fixture：tenant 内已存在 `卡丹萨乐器`，IAM 已登记同名组织；请求 `{"name":"卡丹萨乐器"}` 与 `{"name":"  卡丹萨乐器  "}` | `SiteHandler.CreateSite`（fake IAM 组织名冲突） | `docs/evidence/2649/R2-org-count.txt` |

### Assertions

- R12：`HTTP=409`、`CODE=40900`、`IAM_CREATE_CALLS=1`、`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`、`LOCAL_ROWS_ADDED=0`；负例分支 `NEG_HTTP=409`、`NEG_COMP_ERR_LOGGED=1`、`NEG_ORG_COUNT_UNCHANGED=0`（best-effort 失败时孤儿保留，语义明确记录）。
  - 负例：`ORG_COUNT_UNCHANGED=0`（未补偿 → 孤儿组织）→ FAIL；`ORG_DELETE_CALLS=0`（从未尝试补偿）→ FAIL；`NEG_HTTP=500`（补偿失败把对外 409 变成 500）→ FAIL。用例未在含索引 schema 上运行时不产出任何 token（`applySiteNameIndex2455` 的 `require.NoError` 直接硬失败），因此不设 `INDEX_APPLIED` token。
- R2：`HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`、`ORG_COUNT_UNCHANGED=1`。
  - 负例：`ORG_COUNT_UNCHANGED=0`（IAM 冲突路径仍产生组织）→ FAIL；`MSG_ZH=0`（回退英文 IAM 原文）→ FAIL。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`；`docs/evidence/2455/R2-create-conflict.txt` 由本单 fix commit 重新生成，provenance 与上同。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2649/R12-orphan-compensation.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2649/R2-org-count.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 竞赛/导入绕行撞 `23505` 后 IAM 组织变孤儿 | IAM 建组织成功、本地 `db.Create` 失败 | 失败分支只返回 409，无补偿 | 只断言 409，不断言 IAM 组织数 | 中转网点创建（#2552 已修）、商户创建 | handler 失败分支（`site.go`） | R12 `ORG_COUNT_UNCHANGED=0` → 修复后 `=1` | 本地落库失败一律补偿 + `CRITICAL` 日志 |
| 补偿失败被静默吞掉 | fake IAM `DELETE` 报错 | 只「删除成功」有日志 | 无失败路径用例 | #2552 同类分支 | handler 日志层 | R12 负例 `NEG_COMP_ERR_LOGGED=1` | 失败必记 `CRITICAL`，不改对外语义 |
| 补偿误删商户锚点组织 | `site.org_id` 缺失回落锚点 | 未区分「新建子组织」与「锚点组织」 | 无锚点保护断言 | 其它以锚点组织兜底的写路径 | handler 补偿分支（D8） | 删除锚点 → 用例红 | 补偿前判定目标 ≠ 锚点组织 |
| 补偿把对外 409 变成 500 | 补偿失败后被当成主错误 | 错误传播顺序错误 | 只看正向状态码 | #2552 同类分支 | handler 响应映射 | R12 负例 `NEG_HTTP=409`（`500` → FAIL） | 补偿错误只记日志，不改变主响应 |
| 计划期望 token 与 artifact 脱节 | R2 期望 `ORG_COUNT_UNCHANGED=1`，artifact 无 | 生成器未实现该断言，只改了模板文字 | 无「期望 token ⊆ artifact」校验 | 其它 R 行的 token 期望 | 测试 + `scripts/verify-2455.sh` `row_r2` | R2 artifact 增 token 并重生成 | 期望 token 必须由用例 `t.Logf` 产出 |
| 测试库 AutoMigrate 不含迁移原生索引 → 用例永不覆盖生产 schema | 测试库建表走 GORM，不跑迁移 SQL | 工具盲区未在计划中兜底 | 无 `pg_indexes` 断言 | 所有依赖唯一索引的 handlers 用例 | 测试内显式执行真实 `up.sql` | R12 需在含索引 schema 上才绿 | 索引类验收必须断言 `pg_indexes` |
| 跨单 artifact 各自刷新导致口径分裂 | 2455 冻结 artifact 需要新 token | 缺少单一生成入口 | 无「同批派生」校验 | 其它被下游单刷新的冻结 artifact | `scripts/verify-2649.sh` `row_r2` 单次运行双产物 | 双产物 token 集一致且同 provenance | 冻结 artifact 只允许由消费单脚本刷新并标注来源 |
| 合同残留已移出的验收行 | Owner 缩范围后合同未修订 | 合同与范围裁定脱节 | 无「合同行 ↔ 已落地范围」核对 | 所有被 Owner 缩范围的 Issue | Accepted Plan Rev.2（本单） | R11 行残留会使 P12 永久 FAIL（无可产出命令） | 范围裁定后必须发布同名 Rev 并收敛 Contract |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R12 | `bash scripts/verify-2649.sh r12` | `docs/evidence/2649/R12-orphan-compensation.txt` | exit 0；grep `HTTP=409`、`CODE=40900`、`IAM_CREATE_CALLS=1`、`ORG_DELETE_CALLS=1`、`ORG_COUNT_UNCHANGED=1`、`LOCAL_ROWS_ADDED=0`、`NEG_HTTP=409`、`NEG_COMP_ERR_LOGGED=1`、`NEG_ORG_COUNT_UNCHANGED=0` | PASS | `ORG_COUNT_UNCHANGED=0`（孤儿未补偿）或 `ORG_DELETE_CALLS=0`（未尝试补偿）或 `NEG_HTTP=500` → FAIL | dev |
| R2 | `bash scripts/verify-2649.sh r2` | `docs/evidence/2649/R2-org-count.txt` | exit 0；grep `HTTP=409`、`CODE=40900`、`MSG_ZH=1`、`IAM_CALLS=1`、`LOCAL_ROWS_ADDED=0`、`TRIMMED_CASE_HTTP=409`、`ORG_COUNT_UNCHANGED=1` | PASS | `ORG_COUNT_UNCHANGED=0`（IAM 冲突路径产生组织）或 `MSG_ZH=0` → FAIL | dev |

### Workload

- Size: M
- Basis: 1 个 handler 失败分支（`site.go`）+ 2 个 Go 测试文件（R12 新用例、R2 既有用例补 token）+ 2 个验证脚本（`verify-2649.sh` 收窄为 r12/r2、`verify-2455.sh` 补断言）+ 2 条证据行（R12/R2）+ 1 份跨单冻结 artifact 刷新（`docs/evidence/2455/R2-create-conflict.txt` 与 `evidence.json`）；无 migration；R11 已移出（Owner 范围裁定）。
- Confidence: high（Rev.1 的实现与证据已推送至 `origin/issue-2649@8cdb30ba0`，Rev.2 只收敛合同与范围；分支实测 `verify-2649.sh` 已有 r12/r2）

### Files（变更文件清单）

- `backend/handlers/site.go`
- `backend/handlers/site_name_unique_2455_test.go`
- `backend/handlers/site_org_compensation_2649_test.go`
- `scripts/verify-2649.sh`
- `scripts/verify-2455.sh`
- `docs/evidence/2649/R12-orphan-compensation.txt`
- `docs/evidence/2649/R2-org-count.txt`
- `docs/evidence/2649/evidence.json`
- `docs/evidence/2649/plan.md`
- `docs/evidence/2649/pre-ready-2649.json`
- `docs/evidence/2455/R2-create-conflict.txt`
- `docs/evidence/2455/evidence.json`

## Dependencies

- #2455

### 依赖与关联说明

- **前置 #2455**：已 `status:done` 并合入 `origin/develop`（`62af39f81`），本单所需的迁移 `20261123002_site_name_unique_2455.up.sql`、同包 helper 与 `site.go` 的 `isUniqueViolation` 分支均已存在 → 依赖已满足（D5）。
- **开工前校验**：`gh issue view 2455 --json labels` 含 `status:done`；`git merge-base --is-ancestor origin/issue-2455 origin/develop` = true；`origin/develop` 上存在上述迁移与 helper。任一不满足 → HOLD 并回 Architect。
- **R11 分工**：R11 已回 #2455（Rev.7 落地、已合入）；其残留负例由 **#2671**（`followup:acceptance`）承接，不在本单。
- **R12 与 #2552**：补偿口径复用 #2552 D5 先例（best-effort + `CRITICAL`），不引入新的补偿框架。
- **部署侧**：无新增部署动作（无迁移、无 DDL、无 API 变更）。

*Model: DeepSeek V4.1 Flash 1017*

