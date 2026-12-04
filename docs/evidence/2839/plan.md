## Accepted Plan — #2839 台账行 IAM 404 收敛（方案 A：已不存在即 resolved）

Tags: code:go, code:test, doc

### 0. 结论摘要

`POST /api/admin/iam-orphans/purge` 当前只在 IAM 的 `users/{id}/purge` 删除接口返回 200 时关闭台账行（#2773 D5）。当孤儿账号已被带外删除时，IAM 返回业务 404（`{"error":"user not found"}`），`PurgeUserWithToken` 把非 200 压成普通 `error`，台账行永远保持 `open`，面板出现「看得见但清不掉」的幽灵行。

本计划采用 Owner 在 #2839 提出的**方案 A**：
- 业务 404（IAM 明确回答账号不存在）→ 台账行置 `resolved`，`resolved_by=iam-not-found:<actor>`，行保留审计；响应 `failed[]` 该条带 `resolved=true`，`notes` 记录 ID，并新增 `resolved_iam_not_found` 计数；
- 403 / 5xx / **transport 404（路由缺失）** → 台账行保持 `open`（D5 不被放宽）。

实现面仅 2 个后端文件 + 2 个测试文件 + 1 篇运维文档；无迁移、无新端点、无 UI 变更。

### 1. Decision Lock

| 决策项 | 结论 | 依据 / 责任人 | 未锁定时的处理 |
|---|---|---|---|
| **D1** 方案选择 | **方案 A**：IAM 业务 404 视为账号已不存在并关闭台账行；不新增「标记已解决」动作 | Issue #2839 `proposed_acceptance` 方案 A；方案 B 会新增 system_admin 动作与 UI 面，超出本单 | 若 Owner 改选 B，本单作废重开 |
| **D2** 404 判别 | 仅当 `*services.IAMClientHTTPError.Status == 404` **且** `IsEndpointMissing()==false` 时收敛 | `backend/services/iam_failure.go:66-95`：业务 404 带 `{"error":"..."}`；transport 404 为空体/纯文本/HTML。误把路由缺失当账号不存在会错误关闭台账行 | 判别条件未锁定 → 不得进入 `/work` |
| **D3** 留痕格式 | `resolved_by = "iam-not-found:" + actor`（actor 为 `middleware.GetUserID`）；台账行不删除 | `models.IAMOrphanRecord.ResolvedBy` 为 `varchar(255)`；保留操作者可追溯 | 若要求纯 `iam-not-found`（不带 actor）需 Owner 明确 |
| **D4** 响应契约 | 加法扩展：`data.resolved_iam_not_found`（int）；`failed[]` 的 404 条目增加 `resolved=true`；`notes` 追加 `iam-not-found resolved: <id>`；`purged` 不计数 | 现有前端只读 `purged/failed.length`，新增字段不破坏；`purged` 语义保持「真正删除数」 | 若禁止加法字段，则只保留 `notes` 标记 |
| **D5** D5 合同修订 | **只**把「业务 404」列为 resolve 例外；403、5xx、transport 404 继续 `open` | #2773 D5（仅 purge 成功才 resolved）的显式修订；本 Issue 即合同变更载体 | 未获 Owner 认可 → 保持 D5 原样，本单不动 |
| **D6** 前端文案 | 本单不改 PC 面板提示（404-resolved 仍计入 `failed.length`） | 幽灵行消失是核心目标；文案优化另立 Issue，避免 UI 证据面扩张 | 若 Owner 要求同批改文案，另加 UI 行与渲染证据 |

### 2. Input Truth & Tool Preflight

- **Source of truth（唯一）**：
  - `backend/handlers/iam_orphan.go:313-453`（Purge 主流程）与 `:181-201`（`resolveOrphanLedgerRecord`）；
  - `backend/services/iam_client.go:998-1017`（`PurgeUserWithToken`）；
  - `backend/services/iam_failure.go:66-95`（`IAMEndpointMissing` 的 404 判别）；
  - #2773 合同评论（`original_contract` sha256=`d8e5f332cd5c4c5b4884a3e5c513779a14dc083330a9ac7528d35b21e3d44422`）。
- **开工基线**：`origin/develop`（本计划实测 `21fd2f231`）。开工前 `git fetch origin --prune`，并复核 `grep -n "PurgeUserWithToken" backend` 只有 1 个生产调用点；若新增调用点 → 先回写计划。
- **端点权威**：`POST /api/admin/iam-orphans/purge` 取自 `backend/main.go:449`；IAM 上游 `users/{id}/purge`（DELETE，beaconiam）由 `PurgeUserWithToken` 调用，不在本仓路由表。计划落地前用 `bash scripts/api-endpoint-check.sh --check <计划文件>` 核对，`UNKNOWN=0` 且 `TOTAL>0`。
- **损坏输入拒绝**：`scripts/verify-2839.sh` 检查 `go` 可用与 `TUNELOOP_TEST_DB`/Postgres 可达；缺失时输出 `INFRA_MISSING` 且 exit 2，不得打印 PASS。
- **工具盲区**：
  1. 单测只能覆盖 `IAMClientHTTPError` + handler；真实 IAM 的 404 响应体由 `beaconiam/internal/handler/user_handler.go` 决定，若上游改为空体 404 会被 `IsEndpointMissing()` 判为 transport 404（保守不收敛）。
  2. `writeJSON2364` 默认写业务错误体；transport 404 用例必须用纯文本 `404 page not found` 构造，不能复用业务 404 夹具。
  3. `ListOrphanCandidatesWithToken` 先走 `/api/v1/users/orphans`；handler 用例必须 mock 该端点，不能只 mock `/api/v1/users`。
  4. `resolveOrphanLedgerRecord` 的 `RowsAffected==0` 语义必须保留：并发已关闭时 404 收敛路径也必须显式失败，不得假装成功。
- **禁止**：字符串匹配 `err.Error()` 判 404；放宽 403/5xx；删除台账行；在 handler 之外复制 404 判定。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `PurgeUserWithToken` 非 200 返回类型化 `*IAMClientHTTPError`，业务 404 与 transport 404 可区分 | `backend/services/iam_client.go`、`backend/services/iam_client_2839_test.go` | IAM `users/{id}/purge`（client，DELETE） | 404 业务体 `{"error":"user not found"}`；404 纯文本 `404 page not found`；200 | 后端（Go 单测） | `CLIENT_STATUS=404`、`CLIENT_OP=PurgeUserWithToken`、`CLIENT_ENDPOINT_MISSING=0`、`CLIENT_PLAIN_404_ENDPOINT_MISSING=1` | R1 |
| R2 业务 404：台账行置 resolved，`failed[]` 带 `resolved=true`，`notes` 记录，`resolved_iam_not_found=1` | `backend/handlers/iam_orphan.go`、`backend/handlers/iam_orphan_ledger_2839_test.go` | `POST /api/admin/iam-orphans/purge` | 台账 open 行 + IAM 404 `{"error":"user not found"}` | 后端（handler 请求级 + DB 断言） | `PURGED=0`、`RESOLVED_IAM_NOT_FOUND=1`、`LEDGER_STATUS_RESOLVED=1`、`RESOLVED_BY_PREFIX=1`、`FAILED_RESOLVED_FLAG=1`、`NOTES_HAS_ID=1`、`SECOND_LIST_ABSENT=1` | R2 |
| R3 负例：403 / 500 / transport 404 均保持 open，不计数、不标记 resolved | `backend/handlers/iam_orphan.go`、`backend/handlers/iam_orphan_ledger_2839_test.go` | `POST /api/admin/iam-orphans/purge` | 台账 open 行 + IAM 403 `{"error":"..."}`；500 `{"error":"boom"}`；404 纯文本 | 后端（handler 请求级 + DB 断言） | `FORBIDDEN_OPEN=1`、`SERVER_ERROR_OPEN=1`、`TRANSPORT_404_OPEN=1`、`R3_RESOLVED_COUNT=0`、`R3_MISMATCH=0` | R3 |
| R4 运维文档 D5 修订：业务 404 收敛规则 + 403/5xx/transport 404 保持 open | `docs/ops/pending-user-orphan-cleanup.md` | 静态文档 | 文档结构断言 | 文档 | `DOC_IAM_NOT_FOUND_RULE=1`、`DOC_403_KEEP_OPEN=1`、`DOC_TRANSPORT_404_KEEP_OPEN=1` | R4 |

### 4. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | httptest IAM：`users/<id>/purge` 返回 404 `{"error":"user not found"}`；另一用例返回纯文本 `404 page not found`；200 用例返回 `{"status":"purged"}` | `cd backend && go test ./services -run '^TestPurgeUserWithToken2839$' -count=1 -v`（包装于 `scripts/verify-2839.sh r1`） | `docs/evidence/2839/R1-client-typed-404.txt` |
| R2 | `testfixtures.SetupTestDB` + 1 条 `iam_orphan_records` open 行（`reason=bind_failed`）+ IAM mock 404 业务体；请求 `{"user_ids":[id]}` | `cd backend && go test ./handlers -run '^TestIAMOrphanPurgeLedgerNotFound2839$' -count=1 -v`（包装于 `scripts/verify-2839.sh r2`） | `docs/evidence/2839/R2-ledger-resolve.txt` |
| R3 | 3 条 open 台账行：403 业务体 / 500 业务体 / 404 纯文本；同一请求批量提交 | `cd backend && go test ./handlers -run '^TestIAMOrphanPurgeLedgerKeepOpen2839$' -count=1 -v`（包装于 `scripts/verify-2839.sh r3`） | `docs/evidence/2839/R3-keep-open.txt` |
| R4 | fix commit 后的 `docs/ops/pending-user-orphan-cleanup.md` 文本 | `bash scripts/verify-2839.sh r4`（grep 结构断言） | `docs/evidence/2839/R4-doc-contract.txt` |

### 5. Assertions

- R1：`CLIENT_STATUS=404`、`CLIENT_OP=PurgeUserWithToken`、`CLIENT_ENDPOINT_MISSING=0`（业务体）、`CLIENT_PLAIN_404_ENDPOINT_MISSING=1`（纯文本）；错误文本保持 `PurgeUserWithToken returned status <n>: <body>`。
- R2：`PURGED=0`（404 不计 purged）、`RESOLVED_IAM_NOT_FOUND=1`、`LEDGER_STATUS_RESOLVED=1`、`RESOLVED_BY_PREFIX=1`（`iam-not-found:` 前缀）、`FAILED_RESOLVED_FLAG=1`、`NOTES_HAS_ID=1`、`SECOND_LIST_ABSENT=1`（第二次 List 不再出现该行）。
- R3：`FORBIDDEN_OPEN=1`、`SERVER_ERROR_OPEN=1`、`TRANSPORT_404_OPEN=1`、`R3_RESOLVED_COUNT=0`、`R3_MISMATCH=0`；三条 `failed[]` 均无 `resolved=true`。
- R4：`DOC_IAM_NOT_FOUND_RULE=1`（含 `iam-not-found`）、`DOC_403_KEEP_OPEN=1`、`DOC_TRANSPORT_404_KEEP_OPEN=1`。
- **负例（必须判红）**：R1 把纯文本 404 判成业务 404 → `CLIENT_PLAIN_404_ENDPOINT_MISSING=1` 失败；R2 404 未关闭台账行或 `purged` 被加 1 → FAIL；R3 任一 403/500/transport 404 被关闭或计入 `resolved_iam_not_found` → FAIL；R4 文档仍只写「仅 purge 成功才 resolved」→ FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2839.sh r1 > docs/evidence/2839/R1-client-typed-404.txt` | `docs/evidence/2839/R1-client-typed-404.txt` | exit 0 且含 `CLIENT_STATUS=404` `CLIENT_OP=PurgeUserWithToken` `CLIENT_ENDPOINT_MISSING=0` `CLIENT_PLAIN_404_ENDPOINT_MISSING=1` | PASS（4 项 token 全为期望值） | 纯文本 404 被判业务 404、错误文本改变 → FAIL | dev |
| R2 | `bash scripts/verify-2839.sh r2 > docs/evidence/2839/R2-ledger-resolve.txt` | `docs/evidence/2839/R2-ledger-resolve.txt` | exit 0 且含 `PURGED=0` `RESOLVED_IAM_NOT_FOUND=1` `LEDGER_STATUS_RESOLVED=1` `RESOLVED_BY_PREFIX=1` `FAILED_RESOLVED_FLAG=1` `NOTES_HAS_ID=1` `SECOND_LIST_ABSENT=1` | PASS（7 项 token 全为期望值） | 台账仍 open、purged 虚增、notes 缺失、第二次 List 仍出现 → FAIL | dev |
| R3 | `bash scripts/verify-2839.sh r3 > docs/evidence/2839/R3-keep-open.txt` | `docs/evidence/2839/R3-keep-open.txt` | exit 0 且含 `FORBIDDEN_OPEN=1` `SERVER_ERROR_OPEN=1` `TRANSPORT_404_OPEN=1` `R3_RESOLVED_COUNT=0` `R3_MISMATCH=0` | PASS（5 项 token 全为期望值） | 任一负例被关闭或计数非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2839.sh r4 > docs/evidence/2839/R4-doc-contract.txt` | `docs/evidence/2839/R4-doc-contract.txt` | exit 0 且含 `DOC_IAM_NOT_FOUND_RULE=1` `DOC_403_KEEP_OPEN=1` `DOC_TRANSPORT_404_KEEP_OPEN=1` | PASS（3 项 token 全为期望值） | 文档缺 404 规则或缺 403/transport 例外 → FAIL | dev |

### 7. Artifact Provenance

- 生成器：`scripts/verify-2839.sh`（`r1`–`r4`；每行只输出 `KEY=VALUE`，首行 provenance；Go 测试经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；`tmp/` 不作证据）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$；每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`；证据必须在 fix commit 之后生成。
- 产物清单：
  - `docs/evidence/2839/R1-client-typed-404.txt`
  - `docs/evidence/2839/R2-ledger-resolve.txt`
  - `docs/evidence/2839/R3-keep-open.txt`
  - `docs/evidence/2839/R4-doc-contract.txt`
  - `docs/evidence/2839/pre-ready-2839.json`

### 8. Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/services/iam_client_2839_test.go`
- `backend/handlers/iam_orphan.go`
- `backend/handlers/iam_orphan_ledger_2839_test.go`
- `docs/ops/pending-user-orphan-cleanup.md`
- `scripts/verify-2839.sh`
- `docs/evidence/2839/R1-client-typed-404.txt`
- `docs/evidence/2839/R2-ledger-resolve.txt`
- `docs/evidence/2839/R3-keep-open.txt`
- `docs/evidence/2839/R4-doc-contract.txt`
- `docs/evidence/2839/pre-ready-2839.json`

### Workload

- Size: S
- Basis: 2 个实现文件（client + handler）、2 个测试文件、1 篇文档、4 条证据；无 migration、无新端点、无 UI
- Confidence: high

### 10. Out of Scope

- 方案 B（新增 system_admin「标记已解决」动作及 UI）。
- PC 孤儿面板对 `resolved_iam_not_found` 的文案/展示优化（本单仍计入 `failed.length`）。
- beaconiam 侧 404 语义或 purge 端点变更。
- 自动巡检/批量重试已删除账号。
- 任何非 `system_admin` 权限放宽。

### 11. Dependencies

**依赖**: #2773

