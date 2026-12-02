## Accepted Plan — #2773 IAM 孤儿台账（决策 A）：绑定失败留下 active 孤儿可发现、可清理

### 0. 结论与范围

**问题**：`POST /users` 在 IAM 建号成功、绑定组织失败后回滚 `PurgeUser` 被 IAM 拒绝（403 `only namespace admin can purge users`），留下 **active + 已带组织关系 + 本地无 users 行** 的 IAM 账号。现有面板 `GET /api/admin/iam-orphans` 的四条判定（pending / org_id 空 / 本地无行 / ≥60 分钟）对它全部不命中，管理员只能查 `journalctl` 手工清。

**本单采用 Owner 决策 A（本地台账）**：

1. 新增 `iam_orphan_records` 表（迁移 + 模型 + 启动校验 + 工件断言）；
2. `user_staff.go` 两处 CreateUser 回滚失败分支写台账（`bind_failed` / `local_tx_failed`）；
3. `GET /admin/iam-orphans` 返回 **IAM 扫描 ∪ 台账未决行**，每行带 `source` / `reason`；
4. `POST /admin/iam-orphans/purge` 打通台账行：purge 成功置 `resolved`，IAM 拒绝时返回可读失败原因；
5. PC 面板增加「来源 / 原因」两列；
6. 同步 `docs/spec/api/api.md` 与 `docs/ops/pending-user-orphan-cleanup.md`。

**不做**：不改 beaconiam（方案 B 排除）；不做自动清理；不扩到 auth/registration 的 purge 站点（另立 follow-up）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|---|---|
| 现有面板判定 | `backend/handlers/iam_orphan.go:56-77` `isEligibleOrphan` 四条件（pending / `OrgID==""` / 本地无 iam_sub / ≥60min） |
| 现有 List/Purge | `iam_orphan.go` `List` / `Purge`；Purge 复用 `eligibleOrphanIDs` 同源判定（#2470 D5） |
| 孤儿产生点 | `user_staff.go:477-492`（bind 失败）、`:564-585`（本地事务失败）；两处均 `PurgeUser` 失败后只写日志 |
| IAM 清理权限 | `PurgeUser` 以 service 身份调用 → IAM 返回 403（仅 namespace admin 可清他人）；本单不改变该语义 |
| 迁移纪律 | 新表必须同步 `database/db.go` 的 `modelsToValidate` 与 `defaultMigrationArtifacts`（AGENTS.md 迁移纪律） |
| 测试库 | `127.0.0.1:15433/tuneloop_test_local`（已存在）；handler 测试用 `testfixtures.SetupTestDB` + fake IAM |
| 重命令 | `go build ./...` / `go test` 经 `~/.config/opencode/scripts/heavy-run.sh`；JSX 用 `npx eslint`（秒级） |
| 前端测试基建 | `frontend-pc` 无 vitest/jsdom/@testing-library → 面板行为只能 static 证据 + Owner 豁免（D6） |
| 观测口径 | 本单不引入新端点族；`GET/POST /admin/iam-orphans` 契约扩展，旧字段保持兼容 |

### 2. 变更点

#### 2.1 数据模型（新表）

`backend/models/iam_orphan_record.go`：

| 列 | 类型 | 说明 |
|---|---|---|
| `id` | uuid PK | |
| `iam_user_id` | varchar UNIQUE NOT NULL | IAM 账号 ID |
| `username` / `email` / `phone` / `name` | varchar | 便于面板展示（可空） |
| `reason` | varchar NOT NULL | `bind_failed` / `local_tx_failed` |
| `target_org_id` | varchar | 当时目标组织（可空） |
| `error_message` | text | 原始 IAM 错误（仅内部） |
| `status` | varchar NOT NULL DEFAULT `open` | `open` / `resolved` |
| `created_at` / `resolved_at` / `resolved_by` | timestamp | |

迁移：`20261202001_iam_orphan_records.{up,down}.sql`（`CREATE TABLE IF NOT EXISTS` + 索引 `(status, created_at)`；down `DROP TABLE IF EXISTS`）。

`database/db.go`：`modelsToValidate` 增加 `&models.IAMOrphanRecord{}`；`defaultMigrationArtifacts` 增加 `{20261202001, "iam_orphan_records", "", "IAM 孤儿台账表"}`。

#### 2.2 写台账

`backend/services/iam_orphan_ledger.go`：`RecordIAMOrphan(db *gorm.DB, rec RecordIAMOrphanInput) error`（upsert by `iam_user_id`，冲突时刷新 `reason/error_message/created_at`，保留 `status`）。

`backend/handlers/user_staff.go` 两处 purge 失败分支调用（best effort，失败只 `log.Printf`，**不改变**既有 500 响应与 `data.orphan/hint`）。

#### 2.3 面板 List / Purge

`backend/handlers/iam_orphan.go`：

- `List`：先查 `iam_orphan_records WHERE status='open'`，再合并 IAM 扫描结果；按 `iam_user_id` 去重，台账行优先；item 增加 `source`（`ledger` / `iam_scan`）与 `reason`（台账行有值，扫描行为空）。响应 `scanned` / `fallback_unsupported` / `endpoint` 语义不变。
- `Purge`：候选 = 扫描合格 ∪ 台账 open 行；逐 id `PurgeUser`；成功且为台账行 → `status='resolved', resolved_at=now(), resolved_by=<actor>`；失败 → 保持 open 并在 `failed` 中返回 `reason`。

#### 2.4 PC 面板

`frontend-pc/src/pages/System/UserManagement.jsx`：孤儿表格新增「来源」「原因」两列（`source==='ledger'` 显示「台账」+ `reason` 中文映射；`iam_scan` 显示「IAM 扫描」），其余交互不变。

#### 2.5 文档

- `docs/spec/api/api.md`：`GET/POST /admin/iam-orphans` 增加 `source`/`reason` 字段与台账行 purge 语义；注明「active + 已绑定」孤儿由台账承载，IAM 扫描仍只覆盖 pending 形态。
- `docs/ops/pending-user-orphan-cleanup.md`：新增「台账行」处理步骤（面板清理 → 复查 `status=resolved` → 仍失败时按日志/授权 SQL 兜底），保留原 journalctl 检索作为兜底。

### Files（变更文件清单）

| 文件 | 变更 |
|---|---|
| `backend/models/iam_orphan_record.go` | 新增模型 |
| `backend/database/migrations/20261202001_iam_orphan_records.up.sql` | 新增迁移（建表 + 索引） |
| `backend/database/migrations/20261202001_iam_orphan_records.down.sql` | 回滚 |
| `backend/database/db.go` | `modelsToValidate` + `defaultMigrationArtifacts` |
| `backend/services/iam_orphan_ledger.go` | 台账写入 helper |
| `backend/handlers/user_staff.go` | 两处 purge 失败分支写台账 |
| `backend/handlers/iam_orphan.go` | List 合并台账 / Purge 置 resolved / item 增字段 |
| `backend/handlers/iam_orphan_ledger_2773_test.go` | 新增测试（台账写入/合并/purge 解冻/越权） |
| `frontend-pc/src/pages/System/UserManagement.jsx` | 面板两列 |
| `docs/spec/api/api.md` | 契约同步 |
| `docs/ops/pending-user-orphan-cleanup.md` | 运维步骤同步 |
| `scripts/verify-2773.sh` | 证据生成（r1–r5） |
| `docs/evidence/2773/R1-migration.txt` | R1 证据产物 |
| `docs/evidence/2773/R2-ledger-write.txt` | R2 证据产物 |
| `docs/evidence/2773/R3-list-merge.txt` | R3 证据产物 |
| `docs/evidence/2773/R4-purge-resolve.txt` | R4 证据产物 |
| `docs/evidence/2773/R5-docs-ui.txt` | R5 证据产物 |
| `docs/evidence/2773/evidence.json` | Evidence Contract 机器可判定记录 |
| `docs/evidence/2773/pre-ready-2773.json` | pre-ready gate 报告 |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 只描述 pending 形态孤儿与 `purged/failed` | 增 `source`/`reason` 字段、台账行 purge 语义、active+bound 形态说明 | 接口契约扩展，必须与实现同步 |
| `docs/ops/pending-user-orphan-cleanup.md` | 只有 journalctl + SQL 兜底 | 增加「面板台账行」处理流程与 resolved 复查 | 运维口径变化 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 迁移与启动校验 | `backend/models/iam_orphan_record.go`、`backend/database/migrations/20261202001_iam_orphan_records.up.sql`、`backend/database/migrations/20261202001_iam_orphan_records.down.sql`、`backend/database/db.go` | `bash scripts/verify-2773.sh r1` | 迁移在测试库执行 up→down→up | 后端 | `go build ./...` 0；表存在且 `modelsToValidate` 覆盖；`defaultMigrationArtifacts` 含 20261202001；down 后表不存在 | R1 |
| R2 绑定失败写台账 | `backend/services/iam_orphan_ledger.go`、`backend/handlers/user_staff.go` | `bash scripts/verify-2773.sh r2` | fake IAM：建号 200 → bind 404 → purge 403 | 后端 | 响应仍 500 + `data.orphan=true`；`iam_orphan_records` 新增 1 行 `reason=bind_failed`、`status=open`；重复触发同 id 不产生第二行 | R2 |
| R3 List 合并台账 | `backend/handlers/iam_orphan.go` | `bash scripts/verify-2773.sh r3` | 台账 1 行 + IAM 扫描 0 行；再叠加 1 条 pending 扫描行 | 后端 | `list` 含台账行（`source=ledger`、`reason=bind_failed`）与扫描行（`source=iam_scan`）；`scanned` 口径不变；已 resolved 行不出现 | R3 |
| R4 Purge 台账行 | `backend/handlers/iam_orphan.go` | `bash scripts/verify-2773.sh r4` | 台账 open 行；PurgeUser 成功 / 返回 403 | 后端 | 成功：`purged=1`、行 `status=resolved`、`resolved_by` 有值、再次 List 不含；失败：`failed` 含 reason 且行保持 open；非 system_admin 调接口 403 | R4 |
| R5 文档 + 面板静态接线 | `docs/spec/api/api.md`、`docs/ops/pending-user-orphan-cleanup.md`、`frontend-pc/src/pages/System/UserManagement.jsx` | `bash scripts/verify-2773.sh r5` | 修后工作树 | 文档 + PC（static 证据） | 文档含 `source`/`reason` 与台账流程；JSX 含两列且 `source==='ledger'` 分支；ESLint 0 error | R5 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 测试库 + 迁移文件 | `bash scripts/verify-2773.sh r1` | `docs/evidence/2773/R1-migration.txt` | `GO_BUILD=0`、`TABLE_EXISTS=1`、`MODEL_REGISTERED=1`、`ARTIFACT_REGISTERED=1`、`DOWN_DROPPED=1` | 缺表/缺注册/down 不删表 → FAIL |
| R2 | fake IAM（create 200 / bind 404 / purge 403） | `bash scripts/verify-2773.sh r2` | `docs/evidence/2773/R2-ledger-write.txt` | `HTTP_STATUS=500`、`ORPHAN_FLAG=1`、`LEDGER_ROWS=1`、`REASON=bind_failed`、`DEDUP_ROWS=1` | 台账未写/重复写/响应语义改变 → FAIL |
| R3 | 台账 fixture + 扫描 fixture | `bash scripts/verify-2773.sh r3` | `docs/evidence/2773/R3-list-merge.txt` | `LEDGER_IN_LIST=1`、`SOURCE_LEDGER=1`、`REASON_READABLE=1`、`SCAN_ROW_KEPT=1`、`RESOLVED_HIDDEN=1` | 台账行不出现/去重丢扫描行/已 resolved 仍出现 → FAIL |
| R4 | 台账 open 行 + fake purge 成功/403 | `bash scripts/verify-2773.sh r4` | `docs/evidence/2773/R4-purge-resolve.txt` | `PURGED=1`、`STATUS_RESOLVED=1`、`RESOLVED_BY_SET=1`、`SECOND_LIST_EMPTY=1`、`FAIL_KEEPS_OPEN=1`、`NON_ADMIN_403=1` | 未置 resolved/失败删行/越权放行 → FAIL |
| R5 | 修后文档 + JSX | `bash scripts/verify-2773.sh r5` | `docs/evidence/2773/R5-docs-ui.txt` | `API_FIELDS=1`、`OPS_FLOW=1`、`UI_COLUMNS=2`、`UI_LEDGER_BRANCH=1`、`LINT_EXIT=0` | 文档缺字段/JSX 无分支/ESLint 非 0 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2773.sh r1 > docs/evidence/2773/R1-migration.txt` | `docs/evidence/2773/R1-migration.txt` | 含 `GO_BUILD=0` `TABLE_EXISTS=1` `MODEL_REGISTERED=1` `ARTIFACT_REGISTERED=1` `DOWN_DROPPED=1` | PASS | 任一不符 → FAIL | dev |
| R2 | `bash scripts/verify-2773.sh r2 > docs/evidence/2773/R2-ledger-write.txt` | `docs/evidence/2773/R2-ledger-write.txt` | 含 `HTTP_STATUS=500` `ORPHAN_FLAG=1` `LEDGER_ROWS=1` `REASON=bind_failed` `DEDUP_ROWS=1` | PASS | 任一不符 → FAIL | dev |
| R3 | `bash scripts/verify-2773.sh r3 > docs/evidence/2773/R3-list-merge.txt` | `docs/evidence/2773/R3-list-merge.txt` | 含 `LEDGER_IN_LIST=1` `SOURCE_LEDGER=1` `REASON_READABLE=1` `SCAN_ROW_KEPT=1` `RESOLVED_HIDDEN=1` | PASS | 任一不符 → FAIL | dev |
| R4 | `bash scripts/verify-2773.sh r4 > docs/evidence/2773/R4-purge-resolve.txt` | `docs/evidence/2773/R4-purge-resolve.txt` | 含 `PURGED=1` `STATUS_RESOLVED=1` `RESOLVED_BY_SET=1` `SECOND_LIST_EMPTY=1` `FAIL_KEEPS_OPEN=1` `NON_ADMIN_403=1` | PASS | 任一不符 → FAIL | dev |
| R5 | `bash scripts/verify-2773.sh r5 > docs/evidence/2773/R5-docs-ui.txt` | `docs/evidence/2773/R5-docs-ui.txt` | 含 `API_FIELDS=1` `OPS_FLOW=1` `UI_COLUMNS=2` `UI_LEDGER_BRANCH=1` `LINT_EXIT=0` | PASS | 任一不符 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2773.sh`（`r1`–`r5`），沿用 `scripts/verify-2708.sh` 结构：首行 `# build=1.0.<fix短码> # commit=<40位sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit 之后生成（锚点 `git log --grep="^fix(issue-2773)"`）。
- 重命令（`go build ./...`、`go test ./handlers`）一律经 `~/.config/opencode/scripts/heavy-run.sh -- <cmd>` 取锁。
- R1 的迁移上下行在专用测试库执行（`TUNELOOP_TEST_DSN`），不触碰预生产/生产库；down 后重新 up 以保持测试库形状。
- 逐条清单（全部位于 `docs/evidence/2773/`）：
  - `docs/evidence/2773/R1-migration.txt`
  - `docs/evidence/2773/R2-ledger-write.txt`
  - `docs/evidence/2773/R3-list-merge.txt`
  - `docs/evidence/2773/R4-purge-resolve.txt`
  - `docs/evidence/2773/R5-docs-ui.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2773 --summary-file tmp/pre-ready-2773-summary.md --changed-files tmp/pre-ready-2773-changed.txt --evidence-file docs/evidence/2773/evidence.json --report docs/evidence/2773/pre-ready-2773.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Decision Lock

| # | 决策 | 理由 / 备选排除 |
|---|---|---|
| D1 | 采用 **A 本地台账**，不改 beaconiam | Owner 决策；B 需跨仓 + 双端发布，C 无产品内入口 |
| D2 | 台账写入 **best effort**，失败只日志 | 不得让「记录失败」覆盖原始创建失败语义与 500 响应 |
| D3 | 本单只覆盖 `user_staff.go` 两处 CreateUser 回滚失败 | 触发面已知；auth/registration 的 purge 站点列 Out of Scope，另立 follow-up |
| D4 | List 合并口径：台账行优先、按 `iam_user_id` 去重、`source`/`reason` 标注 | 同 id 双源时台账信息更完整；不改变 `scanned` 口径 |
| D5 | Purge 成功才置 `resolved`；IAM 失败保持 `open` 并把 reason 返回 | 「看得见但清不掉」必须显式，不得假装成功 |
| D6 | PC 面板改动以 **static 证据 + Owner 豁免** 验收 | `frontend-pc` 无组件测试基建；人工走查归部署侧 |
| D7 | 孤儿定义 **不放宽** 到「任意 active 无本地行」 | 避免把正常邀请/历史行误列为孤儿；只认台账登记的失败形态 |
| D8 | 401/鉴权族英文机器码保持不动 | 前端 L1 映射键，单独评估 |

### Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | build + db | 编译 + 迁移上下行 |
| R2 | test | handler 测试（fake IAM） |
| R3 | test | handler 测试（List 合并） |
| R4 | test | handler 测试（Purge + 越权） |
| R5 | static | 文档断言 + JSX 结构断言 + ESLint（Owner 豁免 D6） |

### Out of Scope

- beaconiam 新增/扩展孤儿端点（方案 B）
- `auth.go` / `registration_session.go` / `registration_helpers.go` 的 purge 失败站点 → follow-up Issue
- 自动清理 / 定时对账 / 告警推送
- IAM `user_task_queues` 残留清理（仍按 ops 文档人工处理）
- 把「active + 无本地行」纳入通用扫描（D7）

### Dependencies

无跨仓依赖；需要测试库 `127.0.0.1:15433/tuneloop_test_local` 可用。

### Workload

Size: L

1 模型 + 1 迁移（up/down）+ db.go 两处注册 + 1 service + 2 handler 文件 + 1 测试文件 + 1 PC 文件 + 2 文档 + 1 证据脚本。

Model: DeepSeek V4.1 Flash 1017

