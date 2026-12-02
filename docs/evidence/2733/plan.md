## Accepted Plan — #2733 [Bug] IAM 孤儿面板 502：把「路由被 /users/:id 抢占」识别为能力缺失，并收口上游原文外溢

Tags: bug, code:go, code:frontend, code:test, code:doc

> **Architect 裁定摘要**：本缺陷有两层，必须分开修。
> ① **能力判定层**：IAM 未部署 `/api/v1/users/orphans` 时，请求被 `/users/:id` 吞掉并回 `400 {"error":"invalid user id"}`——这是「端点不存在」的第二种形态（路由被路径参数抢占），而客户端只把 404/405 当「端点不存在」→ 直接 502。
> ② **文案层**：handler 把 `err.Error()`（含上游 JSON）原样拼进用户可见 `message`，违反 #2497/#2598「上游详情只进日志」。**List 与 Purge 两个调用点同病**，只改 List 不算修完。
> 修复方向不变（不是等上游加端点）：本单交付的正是「IAM 未部署该端点时」的正确降级 + 固定中文文案；beaconiam 侧端点落地后回退路径自然不再触发。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 客户端只把 404/405 视为「端点不支持」 | `backend/services/iam_client.go:1112-1114`（`if statusCode == http.StatusNotFound \|\| statusCode == http.StatusMethodNotAllowed { return c.fallbackOrphanCandidatesWithToken(token) }`） |
| 2 | 其他非 200 一律 error，并把上游 body 拼进 error | `iam_client.go:1116`（`returned status %d (page %d): %s` + `string(respBody)`） |
| 3 | List 把 `err.Error()` 拼进用户可见 message | `backend/handlers/iam_orphan.go:153`（`"failed to list IAM orphan candidates: " + err.Error()`，HTTP 502 / code 50200） |
| 4 | **Purge 同病（同批必须一起修）** | `backend/handlers/iam_orphan.go:241`（`"failed to verify IAM orphan candidates: " + err.Error()`） |
| 5 | 全仓仅这两处把上游原文拼进 502 message | `grep -rn 'StatusBadGateway, gin.H{"code": 50200' backend/handlers/*.go \| grep 'err.Error()'` → 仅 `iam_orphan.go:153`、`:241` |
| 6 | 已有的上游判据 owner：404 语义在 `services.IAMEndpointMissing`（#2706），失败三分组在 `services.ClassifyIAMFailure`（#2598） | `backend/services/iam_failure.go:66`、`:100-125`；`backend/services/iam_client.go:114`（`IsEndpointMissing`） |
| 7 | `IAMEndpointMissing` **刻意只认 404**，且已有断言 `status_400 → false` | `backend/services/iam_failure_2706_test.go:45`（`{name: "status_400", status: 400, want: false}`）→ 不能就地扩宽该判据（会翻转既有断言且混淆「对象不存在」语义） |
| 8 | 回退路径与标记已存在 | `iam_client.go:1163-1178`（`fallbackOrphanCandidatesWithToken` → `Unsupported=true`）；`iam_orphan.go:186`（`fallback_unsupported`） |
| 9 | PC 面板在 `fallback_unsupported=true` 时已显示能力缺失提示 | `frontend-pc/src/pages/System/UserManagement.jsx:214`（`setOrphanFallback(resp.data?.fallback_unsupported === true)`）、`:694-700`（`<Alert type="info" message="当前 IAM 版本不支持全量孤儿扫描（仅显示可见 pending）" />`） |
| 10 | PC 面板失败分支不会展示上游 JSON（`api.get` 非 2xx 抛 ApiError 后走 `userFacingErrorMessage`） | `UserManagement.jsx:210-219`；`frontend-pc/src/services/apiError.js:66-72` → 本缺陷的「原文外溢」主要在**后端响应契约**（其它客户端 / 日志 / 客服截图），修在后端 |
| 11 | 文档当前把回退触发条件写成「404/405 或协议缺字段」，并写「50200 message 为该次调用失败原因」 | `docs/spec/api/api.md:873`、`:880-881`；`docs/topics/iam/iam-notes.md:251-255` |
| 12 | 上游路由形状确认（beaconiam 回 `invalid user id` 的位置） | `docs/topics/iam/iam-notes.md:231-255`；Issue 根因链第 2/3 条（`/users/:id` 匹配 `id="orphans"`） |
| 13 | 既有用例基座齐备（client mock 可控 status/body、handler mock 可控 orphans 状态） | `backend/services/iam_orphan_client_2470_test.go:50-80`；`backend/handlers/iam_orphan_visibility_2470_test.go:54-95` |

**结论**：用户可见缺陷 = 面板整体 502 + 上游 JSON 泄漏。可交付修复 = ① 新增「路由被路径参数抢占」判据（400 + 机器码 `invalid user id`），与 404/405 同义归入「端点不支持」→ 走既有 scoped-list 回退 + `fallback_unsupported=true`；② List/Purge 的 502 走既有 `respondIAMFailure` 固定中文出口，上游细节只进日志；③ 面板提示复用既有 Alert（不新增 UI 分支，只补接线守卫）；④ 文档口径同步。

### 变更点

B1. `backend/services/iam_failure.go` 新增**唯一判据** `IAMEndpointShadowed(status int, body []byte) bool`（与 `IAMEndpointMissing` 并列，不修改后者）：

```go
// IAMEndpointShadowed：上游把请求路径匹配到了另一条路由（路径参数抢占）。
// 形态：IAM 未部署 /api/v1/users/orphans 时，请求被 /users/:id 命中，
// id="orphans" 非 UUID → 400 {"error":"invalid user id"}（不是 404）。
// 只读信封的 error 字段，命中机器码 invalid user id；其他 400 一律 false（fail-closed）。
func IAMEndpointShadowed(status int, body []byte) bool
```

- 判据语义钉死：`status != 400` → false；`error` 字段（小写归一）含 `invalid user id` → true；其余（含空 body / HTML / 其它 error 文案）→ false；
- **不扩宽** `IAMEndpointMissing`（事实 7：既有断言 `status_400 → false` 不得翻转）。

B2. `backend/services/iam_client.go` 的 `ListOrphanCandidatesWithToken` 把「端口不支持」判定收敛为一个本地谓词并复用：

```go
if orphanEndpointUnsupported(statusCode, respBody) {
    log.Printf("[IAMOrphan] orphan endpoint unsupported (status=%d), fallback to scoped pending list", statusCode)
    return c.fallbackOrphanCandidatesWithToken(token)
}
```

- `orphanEndpointUnsupported` = `404 || 405 || services.IAMEndpointShadowed(status, body)`（同一处定义，禁止在调用点复制判据）；
- 新增 `OrphanCandidateResult` 无字段变化（`Unsupported` 复用）；**不改**成功路径与分页逻辑；
- 「协议缺 users 字段」的既有回退保持原样。

B3. `backend/handlers/iam_orphan.go` 的 List（`:150-154`）与 Purge（`:238-242`）统一改走既有 `respondIAMFailure`（`iam_failure.go`，#2598 唯一出口）：

```go
respondIAMFailure(c, err, iamFailureTexts{
    Transient:          "身份服务暂时不可用，请稍后重试",
    UserActionAsConfig: true,
})
```

- 结果三元组：瞬时（网络/超时/429/5xx）→ `502 / 50200` + 固定中文；持久配置（401/403/404/其它 4xx）→ `500 / 50015` + 「身份服务配置异常，请联系平台管理员处理」；
- **上游原文只进日志**（两处 `log.Printf` 保留，含 `err`）；响应 `message` 不含 `err.Error()`、不含上游 JSON；
- 不改 `requireSystemAdmin`、token 提取、孤儿四条判定、purge 语义。

B4. 测试（Go，定向）：

- `backend/services/iam_failure_2733_test.go`：`IAMEndpointShadowed` 表驱动正负例——`400 {"error":"invalid user id"}`→true；`400 {"error":"Invalid User ID"}`（大小写）→true；`400 {"error":"invalid parameters"}`→false；`400 {}`/空 body/HTML/`null`→false；`404`/`405`/`200`→false；`{"error":"invalid user id"}` 但 status 422 →false（只认 400）；
- `backend/services/iam_orphan_client_2733_test.go`：mock 返回 `400 {"error":"invalid user id"}` → 走 `/users?status=pending` 回退、`Unsupported=true`、日志含 `unsupported`、`errors` 不返回（不再 502 源）；
- `backend/handlers/iam_orphan_2733_test.go`：① orphans 端点 `400 invalid user id` → `GET /admin/iam-orphans` 返回 `200` + `fallback_unsupported=true` + `endpoint=pending` + 列表来自 scoped pending；② 上游 `500`（body 含哨兵串 `UPSTREAM_SECRET_BODY`）→ 响应 `502/50200`、`message` 为固定中文且**不含**哨兵串、日志含哨兵串（原文进日志）；③ Purge 同样：上游失败 → `message` 不含哨兵串。

B5. PC 面板接线守卫（不改 UI 代码，只补守卫）：`frontend-pc/tests/orphanFallbackWiring-2733.test.mjs`

- 断言 `UserManagement.jsx`：`fetchOrphans` 把 `resp.data?.fallback_unsupported === true` 写入 `orphanFallback`；Modal 内 `orphanFallback` 门控的 `Alert type="info"` 存在且文案含「不支持全量孤儿扫描」；
- 断言未把 `fallback_unsupported` 直接当 truthy 以外的方式丢弃（如 `=== true` 语义保留）；
- 内置朴素对照（删掉 Alert 门控的片段）→ 断言必须判红，证明守卫可证伪。

B6. 文档同步：

- `docs/spec/api/api.md` §2.6.5：`fallback_unsupported` 触发条件补「上游 400 且 `error` 为 `invalid user id`（路由被 `/users/:id` 抢占）」；错误码 `50200` 改为「固定中文（瞬时失败），上游详情只进日志」，`50015` 为持久配置失败；
- `docs/topics/iam/iam-notes.md`「IAM 孤儿查询端点」小节：回退触发条件与日志串更新为 `status=404/405` 或 `400 invalid user id`（路由抢占），并记录 2026-11-30 预生产实测现象（面板 502 + 上游原文外溢）。

B7. 新增 `scripts/verify-2733.sh`（`r1`–`r4`，沿用 `scripts/verify-2700.sh` / `verify-2729.sh` 结构：首行 provenance、node v22 探测、重命令（`go build`/`go test`）经 `heavy-run.sh`、`FIX_REF` 锚定 fix commit、`tmp/` 不作证据）：

- `r1`：`go build ./...` + `go test ./services -run 'TestIAMEndpointShadowed_2733|TestListOrphanCandidatesShadowed_2733' -count=1` + 修前/修后条件锚点（`git show <base>:backend/services/iam_client.go` 无 shadow 判据=1、当前有=1）→ `docs/evidence/2733/R1-orphan-client.txt`；
- `r2`：`go test ./handlers -run 'TestIAMOrphan2733' -count=1` → `docs/evidence/2733/R2-handler-no-leak.txt`；
- `r3`：`node --test frontend-pc/tests/orphanFallbackWiring-2733.test.mjs` → `docs/evidence/2733/R3-pc-wiring.txt`；
- `r4`：`docs/spec/api/api.md` + `docs/topics/iam/iam-notes.md` 口径断言 → `docs/evidence/2733/R4-docs.txt`。

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §2.6.5（`:873`）把 `fallback_unsupported` 触发条件写成「404/405 或协议缺字段」，错误码（`:880-881`）写「50200 message 为该次调用失败原因」 | 补第三种触发形态「上游 400 且 `error=invalid user id`（路由被 `/users/:id` 抢占）」；50200 改为固定中文 + 上游详情只进日志；补 50015 持久配置分支 | 事实 1/2/3/11：文档与实测行为不一致，且「message = 失败原因」正是原文外溢的成文依据 |
| `docs/topics/iam/iam-notes.md` | 回退条件只写「404/405 或响应缺 users 字段」，日志串固定 | 回退条件补 400 路由抢占形态与新的日志串；追加 2026-11-30 预生产现象与判定命令 | 事实 11/12：上游路由形状的另一半（`/users/:id` 抢占）没有留痕，导致同一缺陷在新环境重复 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 客户端判据：`400 invalid user id` 与 404/405 同义归入「端点不支持」→ 回退 scoped pending | `backend/services/iam_failure.go`、`backend/services/iam_client.go`、`backend/services/iam_failure_2733_test.go`、`backend/services/iam_orphan_client_2733_test.go` | `bash scripts/verify-2733.sh r1` | 上游 `400 {"error":"invalid user id"}`；对照负例 `400 invalid parameters` / 422 / 200 | 后端 | `IAMEndpointShadowed` 只对 400+`invalid user id` 为真；客户端命中后调用 `/api/v1/users?status=pending`、`Unsupported=true`、日志含 `unsupported`、**不再返回 error**；`go build ./...` 0 退出 | R1 |
| R2 handler 文案收口：List/Purge 的 502 固定中文，上游原文只进日志 | `backend/handlers/iam_orphan.go`、`backend/handlers/iam_orphan_2733_test.go` | `bash scripts/verify-2733.sh r2` | 上游 orphans 端点 400 抢占 / 上游 500（body 含哨兵串 `UPSTREAM_SECRET_BODY`） | 后端 | 400 抢占 → `200` + `fallback_unsupported=true` + `endpoint=pending`；上游 500 → `502/50200` 且 `message` 为固定中文、不含哨兵串；Purge 同样不含哨兵串；日志仍含哨兵串 | R2 |
| R3 面板提示可达：`fallback_unsupported=true` 时显示能力缺失提示，不整体失败 | `frontend-pc/src/pages/System/UserManagement.jsx`、`frontend-pc/tests/orphanFallbackWiring-2733.test.mjs` | `bash scripts/verify-2733.sh r3` | 后端返回 `fallback_unsupported=true`（R1/R2 的新路径） | PC | `setOrphanFallback(... === true)` 保留；Modal 内 `orphanFallback` 门控的 info `Alert` 存在且文案含「不支持全量孤儿扫描」；注入「删掉门控」的朴素片段 → 守卫判红 | R3 |
| R4 文档口径：回退触发形态与 50200 文案口径一致 | `docs/spec/api/api.md`、`docs/topics/iam/iam-notes.md` | `bash scripts/verify-2733.sh r4` | 修后文档 | 文档 | api.md 写出「404/405/协议缺字段/400 invalid user id」四种触发形态与「50200 固定中文、上游详情只进日志」「50015 持久配置」；iam-notes 回退条件与日志串同步，含 2026-11-30 留痕 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `IAMEndpointShadowed` 11 组表驱动（400 小写/大写/其它 error/空体/HTML/null/404/405/422/200）；client mock `400 {"error":"invalid user id"}` + scoped pending fixture | `cd backend && go test ./services -run 'TestIAMEndpointShadowed_2733\|TestListOrphanCandidatesShadowed_2733' -count=1`（包装于 `scripts/verify-2733.sh r1`） | `docs/evidence/2733/R1-orphan-client.txt` |
| R2 | handler mock：orphans→`400 {"error":"invalid user id"}`；orphans→`500 {"error":"UPSTREAM_SECRET_BODY"}`；scoped pending fixture | `cd backend && go test ./handlers -run 'TestIAMOrphan2733' -count=1`（包装于 `scripts/verify-2733.sh r2`） | `docs/evidence/2733/R2-handler-no-leak.txt` |
| R3 | `UserManagement.jsx` 源码片段 + 注入的「删除 Alert 门控」朴素片段 | `node --test frontend-pc/tests/orphanFallbackWiring-2733.test.mjs`（包装于 `scripts/verify-2733.sh r3`） | `docs/evidence/2733/R3-pc-wiring.txt` |
| R4 | 修后 `docs/spec/api/api.md` §2.6.5 + `docs/topics/iam/iam-notes.md` 孤儿小节 | `bash scripts/verify-2733.sh r4` | `docs/evidence/2733/R4-docs.txt` |

### Assertions

- R1：`GO_BUILD=0`、`SERVICE_TEST_EXIT=0`、`SHADOW_400=1`、`SHADOW_400_UPPER=1`、`SHADOW_OTHER_400=0`、`SHADOW_422=0`、`SHADOW_200=0`、`CLIENT_FALLBACK_UNSUPPORTED=1`、`CLIENT_FALLBACK_PATH_PENDING=1`、`CLIENT_NO_ERROR=1`、`BASE_LACKS_SHADOW=1`、`HEAD_HAS_SHADOW=1`。
- R2：`HANDLER_TEST_EXIT=0`、`SHADOW_FALLBACK_HTTP=200`、`FALLBACK_FLAG=1`、`ENDPOINT_PENDING=1`、`LIST_NO_UPSTREAM_LEAK=1`、`LIST_MESSAGE_CHINESE=1`、`PURGE_NO_UPSTREAM_LEAK=1`、`LOG_HAS_UPSTREAM=1`。
- R3：`PC_WIRING_TEST_EXIT=0`、`FLAG_MAPPING_STRICT=1`、`ALERT_GATE_PRESENT=1`、`ALERT_TEXT_CAPABILITY=1`、`NAIVE_INJECT_RED=1`。
- R4：`DOCS_EXIT=0`、`API_SHADOW_TRIGGER=1`、`API_50200_FIXED_COPY=1`、`API_50015_PERSISTENT=1`、`IAM_NOTES_SHADOW=1`。
- 负例（必须判红，不得恒真）：`400 {"error":"invalid parameters"}` / `422` / `200` 判 false（防止把任何 4xx 都当能力缺失而静默降级）；上游 500 时响应 `message` 命中哨兵串 → FAIL；注入删掉 Alert 门控的 PC 片段 → 守卫判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2733.sh r1 > docs/evidence/2733/R1-orphan-client.txt` | `docs/evidence/2733/R1-orphan-client.txt` | exit 0 且含 `GO_BUILD=0` `SERVICE_TEST_EXIT=0` `SHADOW_400=1` `SHADOW_400_UPPER=1` `SHADOW_OTHER_400=0` `SHADOW_422=0` `SHADOW_200=0` `CLIENT_FALLBACK_UNSUPPORTED=1` `CLIENT_FALLBACK_PATH_PENDING=1` `CLIENT_NO_ERROR=1` `BASE_LACKS_SHADOW=1` `HEAD_HAS_SHADOW=1` | PASS（12 项 token 全为期望值） | 任一 shadow 负例变 1（把任意 4xx 当能力缺失）、`CLIENT_FALLBACK_*` 非 1、`CLIENT_NO_ERROR=0`、`HEAD_HAS_SHADOW=0` → FAIL | dev |
| R2 | `bash scripts/verify-2733.sh r2 > docs/evidence/2733/R2-handler-no-leak.txt` | `docs/evidence/2733/R2-handler-no-leak.txt` | exit 0 且含 `HANDLER_TEST_EXIT=0` `SHADOW_FALLBACK_HTTP=200` `FALLBACK_FLAG=1` `ENDPOINT_PENDING=1` `LIST_NO_UPSTREAM_LEAK=1` `LIST_MESSAGE_CHINESE=1` `PURGE_NO_UPSTREAM_LEAK=1` `LOG_HAS_UPSTREAM=1` | PASS（8 项 token 全为期望值） | 200 分支未出现、`fallback_unsupported` 非 true、响应 `message` 含 `UPSTREAM_SECRET_BODY`、Purge 仍泄漏、日志丢失上游详情 → FAIL | dev |
| R3 | `bash scripts/verify-2733.sh r3 > docs/evidence/2733/R3-pc-wiring.txt` | `docs/evidence/2733/R3-pc-wiring.txt` | exit 0 且含 `PC_WIRING_TEST_EXIT=0` `FLAG_MAPPING_STRICT=1` `ALERT_GATE_PRESENT=1` `ALERT_TEXT_CAPABILITY=1` `NAIVE_INJECT_RED=1` | PASS（5 项 token 全为期望值） | `fallback_unsupported` 映射被删/改宽松、Alert 门控缺失、朴素片段未判红 → FAIL | dev |
| R4 | `bash scripts/verify-2733.sh r4 > docs/evidence/2733/R4-docs.txt` | `docs/evidence/2733/R4-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `API_SHADOW_TRIGGER=1` `API_50200_FIXED_COPY=1` `API_50015_PERSISTENT=1` `IAM_NOTES_SHADOW=1` | PASS（5 项 token 全为期望值） | 文档仍写「50200 message 为失败原因」、未写 400 抢占形态、iam-notes 未同步 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2733.sh`（`r1`–`r4`；沿用 `scripts/verify-2700.sh` / `verify-2729.sh` 结构：首行 provenance、node v22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 且非 0 退出）、`FIX_REF` 可覆盖锚点、`go build`/`go test` 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2733)"`）。
- 逐条清单（全部位于 `docs/evidence/2733/`）：
  - `docs/evidence/2733/R1-orphan-client.txt`
  - `docs/evidence/2733/R2-handler-no-leak.txt`
  - `docs/evidence/2733/R3-pc-wiring.txt`
  - `docs/evidence/2733/R4-docs.txt`
- 工作流生成标记：`docs/evidence/<N>/claim-base.json` 由 `scripts/claim-base.sh` 在 claim 时写入（P19 `E_BASE_BEHIND` 消费），不是实现产物；若随证据提交，必须在 `### Files` 声明。
- 修前锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:backend/services/iam_client.go`，只作**红绿对照**（`BASE_LACKS_SHADOW=1`），不复制旧实现进证据。
- PC 注入夹具：`tmp/verify-2733-inject/user-management-naive.jsx`（删掉 Alert 门控）仅用于证明守卫可证伪，**不作为证据**。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2733 --summary-file tmp/pre-ready-2733-summary.md --changed-files tmp/pre-ready-2733-changed.txt --evidence-file docs/evidence/2733/evidence.json --report docs/evidence/2733/pre-ready-2733.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 上游「端点不存在」的两种形态 = `services.IAMEndpointMissing`（404，`iam_failure.go:100-125`）+ 本单新增 `IAMEndpointShadowed`（400 + `invalid user id`）；
  - 回退与标记 = `iam_client.go:1163-1178`（`fallbackOrphanCandidatesWithToken`）+ `iam_orphan.go:186`（`fallback_unsupported`）；
  - 文案出口 = `handlers/iam_failure.go`（`respondIAMFailure`，#2598 唯一出口；`iamConfigErrorMessage` 与 PC `ERROR_CODE_MAP[50015]` 逐字一致）；
  - 面板提示 = `UserManagement.jsx:214/694-700`（#2470 已实现，本单只加守卫）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -n "StatusMethodNotAllowed" backend/services/iam_client.go` → 修前 1 处（仅 404/405），修后保留但由 `orphanEndpointUnsupported` 消费；
  - `grep -c "err.Error()" backend/handlers/iam_orphan.go` → 修前 2 处（`:153`、`:241`），修后这两处消失（日志中 `%v` 仍在）；
  - `grep -n "UPSTREAM_SECRET_BODY" backend/handlers/iam_orphan_2733_test.go` → 修后存在（哨兵串仅用于证明不外溢）；
  - `grep -n "fallback_unsupported" docs/spec/api/api.md` → 修后触发形态四项齐全。
- **损坏输入拒绝规则（R1/R2 fixture 必须覆盖）**：
  - `IAMEndpointShadowed` 收到空 body / HTML / `null` / 非 JSON → false（不得误判为能力缺失）；
  - `error` 字段存在但内容不同（`invalid parameters` / `org not found`）→ false（真 400 必须继续报错，不得静默降级）；
  - 上游 500/超时 → 仍是瞬时失败：502/50200 固定中文，响应不得回显上游 body；
  - Purge 路径与非 200 的 List 共用同一出口，任一分支漏改即 R2 判红。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无 jsdom/@testing-library/vitest → R3 的 UI 证据是**源码接线断言**（`evidence_type: static` + Owner 豁免，见 D6）；真实浏览器复验归部署侧（D8）；
  - `go test`/`go build` 为重命令 → 必须经 `heavy-run.sh`；`node --test` 为轻命令；
  - 本机无 beaconiam 源码改动需求：`/users/orphans` 未部署是**既有事实**，本单不依赖、也不修改 beaconiam；
  - R1 的 `BASE_LACKS_SHADOW` 依赖 `origin/develop` 基线可读；基线缺失 → `INFRA-BLOCKED`（exit 2），不得伪造。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | `400 + error 含 invalid user id` 视为「端点不存在（路由被 `/users/:id` 抢占）」，与 404/405 同义 → 回退 scoped pending 并置 `Unsupported=true` | 本计划锁定 |
| D2 | 新增 `IAMEndpointShadowed` 作为唯一判据；**不修改** `IAMEndpointMissing`（既有断言 `400 → false` 不得翻转，语义也不同：前者是「路由被抢占」，后者是「404 端点缺失」） | 本计划锁定 |
| D3 | fail-closed：只有 `status == 400` 且 `error` 命中机器码才判能力缺失；其它 4xx/5xx 继续走错误路径，禁止「任何 4xx 都静默回退」（否则真故障被伪装成「版本旧」） | 本计划锁定 |
| D4 | List 与 Purge **两个** 502 调用点必须同批改走 `respondIAMFailure`；上游详情只进日志，响应 `message` 不含 `err.Error()` | 本计划锁定 |
| D5 | 502 的语义维持 #2598 家族口径：502/50200 = 瞬时失败（文案「身份服务暂时不可用，请稍后重试」）；「版本不支持」**不再**表现为 502，而是 200 + `fallback_unsupported=true` + 面板提示。持久配置类失败走 500/50015 | 本计划锁定 |
| D6 | R3 的 UI 证据 = 源码接线断言（`evidence_type: static`，**Owner 豁免**沿用 #2708 D10 / #2577 D9 / #2528、#2526 D6）；真实浏览器复验归部署侧 | Architect |
| D7 | 不修改 `requireSystemAdmin`、token 提取、孤儿四条判定、purge 语义、分页与 `scanned` 口径 | 本计划锁定 |
| D8 | 预生产真实复验（旧 IAM 下打开面板看到 info 提示而非 502；beaconiam#502 落地后确认 `endpoint=orphans`）归部署侧，收口时按需创建 `[Ops-Followup of #2733]`（`waitForConfirm`，无 `status:*`），**不作为合同行** | Architect / ops |
| D9 | 证据行 R1–R4 全部由 `scripts/verify-2733.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 只存注入夹具，不作证据 | 本计划锁定 |
| D10 | 全量回归由 pre-ready P5 baseline 差分与批次 gate 承担；合同行只做定向包测试 + 编译冒烟 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | build | `go build ./...` + `go test ./services -run …`（定向包测试）+ 修前/修后条件锚点 |
| R2 | build | `go test ./handlers -run 'TestIAMOrphan2733'`（定向包测试，含泄漏哨兵串断言） |
| R3 | static | `UserManagement.jsx` 接线结构断言 + 注入负例（UI static exemption，Owner 豁免见 D6） |
| R4 | doc | 两份文档口径断言 |

### Out of Scope

- beaconiam 侧新增 `/api/v1/users/orphans` 端点（上游仓库 Issue 仍 OPEN；本单交付的正是该端点缺失时的正确降级，不等待跨仓修复）。
- 其它 IAM 调用的「端点不存在」判据统一（本单只处理孤儿端点；如需泛化，另立 Issue）。
- 孤儿判定四条语义、`scanned` 口径、purge 安全校验（`requireSystemAdmin` / 本地行拒绝）的变更。
- PC 面板 UI 文案重写（既有 Alert 文案已满足「能力缺失」语义，本单只加接线守卫）。
- 引入新的错误码或改变 502/500 的 HTTP 语义之外的契约（维持 #2598 家族口径）。
- 全量回归套件（由 P5 baseline 差分与批次 gate 承担）。

### Dependencies

- 无仓库内硬依赖；上游端点缺失本身即本单的降级对象，不等待跨仓修复即可执行。

### Workload

- Size: M
- Basis: 5 个实现/测试文件（`iam_failure.go`、`iam_client.go`、`iam_orphan.go` + 2 个 Go 测试新增）+ 1 个 PC 守卫测试 + 1 个证据脚本 + 2 份文档 + 4 条证据行；无 migration、无 DB 结构变更、无跨仓阻塞
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 「IAM 孤儿账号」面板整体报错：`GET /api/admin/iam-orphans` → HTTP 502，`message` 内嵌上游 JSON `{"error":"invalid user id"}` | Issue 现象段；事实 3 |
| 2 | 触发条件（trigger） | 运行中的 IAM 构建**未部署** `/api/v1/users/orphans`（beaconiam 端点仍 OPEN），且调用方是 tuneloop 的系统管理员面板 | 事实 1/2/12 |
| 3 | 根因（root cause） | 「端点不存在」只按 404/405 判定；`/users/orphans` 被 `/users/:id` 抢占时上游回 **400**（`id` 非 UUID），非 404 → 不触发回退 → 走 error 分支 → handler 把 `err.Error()` 拼进用户可见 message | `iam_client.go:1112-1116`；`iam_orphan.go:153` |
| 4 | 测试盲点 | 既有用例只覆盖「旧 IAM 回 404」（`startOrphanPanelMock2470` 的非 200 分支固定写 `{"error":"not found"}`）与「协议缺字段」，**没有 400 抢占形态**；也没有断言「响应 message 不得含上游 body」 | `backend/services/iam_orphan_client_2470_test.go:110-135`；`iam_orphan_visibility_2470_test.go:54-70` |
| 5 | 同类路径（same class） | `Purge`（`iam_orphan.go:241`）用同一模式拼 `err.Error()`；全仓再无第三处（事实 5） | 事实 4/5 |
| 6 | 修复层（fix layer） | 判据层（`services`，唯一 owner）+ 文案层（`handlers` 统一出口），**不改** UI 结构、不改 beaconiam | D1/D2/D4 |
| 7 | 红绿实证（red-green） | 修前：`BASE_LACKS_SHADOW=1`（基线无抢占判据）+ 上游 400 时不再回退（Issue 实测 502）；修后：`SHADOW_400=1`、`CLIENT_FALLBACK_UNSUPPORTED=1`、`SHADOW_FALLBACK_HTTP=200`；负例 `SHADOW_OTHER_400=0`、`SHADOW_422=0` 证明判据没有「一律放宽」 | R1/R2 负例列 |
| 8 | 防复发（prevention） | ① 判据收敛到 `services` 唯一函数（调用点不得复制）；② handler 只走 `respondIAMFailure`，泄漏由 `LIST_NO_UPSTREAM_LEAK`/`PURGE_NO_UPSTREAM_LEAK` 哨兵串断言守住；③ 文档写清四种回退触发形态与 50200 文案口径 | R1/R2/R4；D1/D2/D4 |
| 9 | 诊断可见性 | 上游原文不消失：两处 `log.Printf` 仍带 `%v`（`LOG_HAS_UPSTREAM=1`），运维可查；用户只看到固定中文 | R2；D4 |
| 10 | 上游落地后的行为 | beaconiam 端点上线后，抢占形态不再出现，`endpoint=orphans`、`fallback_unsupported=false`；回退代码保持可用（向后兼容，不需回滚本单） | D1/D8；R1 成功路径未改 |

### Files（变更文件清单）

- `backend/services/iam_failure.go`
- `backend/services/iam_client.go`
- `backend/handlers/iam_orphan.go`
- `backend/services/iam_failure_2733_test.go`
- `backend/services/iam_orphan_client_2733_test.go`
- `backend/handlers/iam_orphan_2733_test.go`
- `frontend-pc/src/pages/System/UserManagement.jsx`
- `frontend-pc/tests/orphanFallbackWiring-2733.test.mjs`
- `scripts/verify-2733.sh`
- `docs/spec/api/api.md`
- `docs/topics/iam/iam-notes.md`
- `docs/evidence/2733/plan.md`
- `docs/evidence/2733/R1-orphan-client.txt`
- `docs/evidence/2733/R2-handler-no-leak.txt`
- `docs/evidence/2733/R3-pc-wiring.txt`
- `docs/evidence/2733/R4-docs.txt`
- `docs/evidence/2733/evidence.json`
- `docs/evidence/2733/claim-base.json`
- `docs/evidence/2733/pre-ready-2733.json`

Model: DeepSeek V4.1 Flash 1017


