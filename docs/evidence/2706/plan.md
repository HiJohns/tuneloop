## Accepted Plan — #2706 [Bug] IAM 端点缺失被映射成 404/40400，误导为「资源/用户不存在」

Tags: code:go bug

来源：`#2706` 实测（2026-11-30，预生产）：商户详情「所有人」Tab → 转让所有权，
上游 beaconiam 版本未部署 `POST /organizations/:id/transfer-ownership`（`#508`），
tuneloop 把上游的**传输层 404**映射成 `404 / 40400`，前端读成「用户不存在/不是成员」。

### 根因（代码 + 部署事实，`origin/develop` 2026-11-30）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 转让所有权路径把 IAM 的 404 **无条件**映射为 `404 / 40400`「转让所有权失败（IAM）：<上游串>」 | `backend/handlers/merchant_member.go:800-801`（`mapTransferOwnershipIAMError`） |
| 2 | 上游错误对象只保留 `StatusCode` 与提取后的 `Message`，**丢弃原始 body** → 无法按响应形状分流 | `backend/services/iam_client.go:1822-1852`（`IAMTransferOwnershipError` / `TransferOwnershipWithToken`） |
| 3 | `iamErrorMessage()` 只从 `{"error":…}` / `{"message":…}` 取文本；端点缺失时 `Message` 就是 `Not Found`，被当业务原因透出 | `backend/services/iam_client.go:1856-1874` |
| 4 | beaconiam 的**业务** 404 一律是 `{"error":"<reason>"}` 信封（`StatusNotFound` + `"error"` 命中 50 处、`"message"` 命中 0 处） | `~/beaconiam` `git grep -h "StatusNotFound, map\[string\]string{" internal/handler/*.go` |
| 5 | beaconiam（go.mod `echo v4.15.1`）对**未注册路由**走 `DefaultHTTPErrorHandler` → `{"message":"Not Found"}`；反代/明文兜底则可能是 `404 page not found`、HTML 或空 body | `$(go env GOMODCACHE)/github.com/labstack/echo/v4@v4.15.1/echo.go` `DefaultHTTPErrorHandler` |
| 6 | 端点缺失是**真实可达状态**：`origin/main` 已有该路由，预生产 `beaconiam_20261128-051030_8ca2c0b` 与 `~/beaconiam` HEAD（同版本）均无；本机 `/opt/beaconiam/service/beaconiam`（2026-06-18 部署）`strings` 命中 0 | `git show origin/main:cmd/api/main.go` 命中 1 行路由；`strings … | grep -c transfer-ownership` = 0 |
| 7 | 前端 `ERROR_CODE_MAP[50015]` 双端已存在且逐字一致 → 本单**不需要**前端改动 | `frontend-pc/src/services/errorMessages.js:46`、`frontend-mobile/src/services/errorMessages.js:45` |

**结论**：缺陷不在「404 这个状态码」，而在**判据缺失**——传输层 404（端点缺失）
与业务 404（对象不存在）被压成同一三元组。修复 = 在 services 层提供**只看 JSON 信封、
不看文案**的判据，转让路径据此把端点缺失分流为持久配置类，同时**保留**业务 404。

### 变更点

1. **判据（services 唯一实现）** `backend/services/iam_failure.go` 新增
   `IAMEndpointMissing(status int, body []byte) bool`：
   - `status != 404` → `false`（非 404 不属本类，避免扩大判据）；
   - body 能解析为 JSON **且** `error` 字段非空 → `false`（业务错误，beaconiam 现状 50/50）；
   - 其余（空 body / 明文 `404 page not found` / HTML / `null` / `{"message":"Not Found"}` /
     `{"error":""}`）→ `true`（传输层形状）。
   **禁止**匹配 `Not Found` 等业务文案；判据只读信封结构。
2. **错误类型携带原始 body** `backend/services/iam_client.go`：
   `IAMTransferOwnershipError` 增 `Body []byte`，`TransferOwnershipWithToken` 填充；
   新增 `func (e *IAMTransferOwnershipError) IsEndpointMissing() bool`（委托上面的纯函数）；
   `Error()` 文本与既有字段语义**不变**（`#2546` 断言不动）。
3. **映射分流** `backend/handlers/merchant_member.go` `transferMerchantOwnership`：
   - `errors.As` 命中后先判 `iamErr.IsEndpointMissing()` → 记一行诊断日志
     （`[MerchantTransferOwnership] … upstream IAM endpoint missing …`，只进日志），
     再走 `mapTransferOwnershipIAMError`；
   - `mapTransferOwnershipIAMError` 的 404 分支：端点缺失 → `500 / 50015` +
     `iamConfigErrorMessage`（`身份服务配置异常，请联系平台管理员处理`）；
     业务 404 → **保持** `404 / 40400` + 上游原因；
   - 其余状态（403/409/400/5xx）映射**不变**。
4. **回归夹具** `backend/handlers/merchant_ownership_2546_test.go`：mock 增
   `transferErrorRaw` / `transferErrorAsText` 两个字段（默认零值 → 行为与现状逐字一致，
   既有断言不改），供新用例构造「非业务信封」响应。
5. **证据生成器** `scripts/verify-2706.sh`（r1–r4，首行 provenance，重命令经 `heavy-run.sh`）。
6. **文档** `docs/spec/api/api.md`：§14.4 与 §12.3.5.5 见下方 `## Core Update`。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/merchant_ownership_2546_test.go:371`（`TestTransferOwnershipIAMErrorMapping_2546` 的 404 行） | IAM 404 → `404 / 40400` | **保持**（该 mock 回 `{"error":"target user is not an active member of this organization"}`，属业务 404） | 语义只对「非业务信封的 404」变化；既有夹具正是业务形状，改动会破坏「业务 404 不得被一刀切」 |
| `backend/services/iam_transfer_2546_test.go:80-116`（`TestTransferOwnershipClientErrorMapping_2546`） | `StatusCode` / `Message` 五状态逐条 | **保持**（`Body` 为新增字段，`Message` 提取口径不变） | 新增字段不改变既有契约 |
| `backend/handlers/merchant_error_sanitize_2592_test.go`（转让 5xx 文案固定） | 5xx → 固定文案 | **保持** | 本单只改 404 分支 |
| `#2546` 其余断言（成功 / 403/40303 / 409/40900 / 400/40002） | 不变 | **保持** | 未触达 |
| **合计翻转既有断言：0 处** | — | — | 新合同 = 「非业务信封的 404」这条新增分支，既有夹具本来就没覆盖 |

### Reachability

- 入口：`POST /api/merchants/:id/transfer-ownership`（`main.go` 既有注册，未改路由）
  → `transferMerchantOwnership` → `IAMClient.TransferOwnershipWithToken`
  → `mapTransferOwnershipIAMError`。
- 前置 1（上游缺该路由）：已证真实（事实表 #6：预生产 `8ca2c0b` 与本机 2026-06-18 部署均 0 命中）。
- 前置 2（上游返回 404 而非 401/403）：本机 5560 探针显示 `/api/v1/**` 的鉴权中间件先于路由
  （无令牌 → 401），因此**带有效用户令牌**的缺路由请求才会落到 404；tuneloop 走的正是用户令牌。
- 前置 3（新分支被执行）：R2 用 fake IAM 直接构造三种 404 形状，覆盖该分支。
- 结论：**REACHABLE**；无法用真实无凭据请求观察 404 形状（见 Input Truth 盲区），
  故判据对三种可能形状同时成立，而不是依赖某一种文案。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 端点缺失判据只读 JSON 信封、不看文案 | `backend/services/iam_failure.go` `backend/services/iam_failure_2706_test.go` | `services.IAMEndpointMissing`（`go test ./services -run TestIAMEndpointMissing_2706`） | 10 组 `(status, body)`（见 G0 R1） | backend（纯函数） | 空/明文/HTML/`null`/`{"message":…}`/`{"error":""}` → true；`{"error":"…"}` → false；非 404 → false；`MISSING_CASES=10`、`MISSING_FAIL=0` | R1 |
| R2 转让所有权：IAM 端点缺失 → `500 / 50015` 固定文案（不透传上游串） | `backend/handlers/merchant_member.go` `backend/handlers/merchant_endpoint_missing_2706_test.go` | `POST /api/merchants/:id/transfer-ownership`（router + fake IAM + 一次性 PG） | fake IAM 404 × body ∈ {`{"message":"Not Found"}`、`404 page not found`、空} | backend（handler 集成） | 三形状均 `500` + `50015` + `iamConfigErrorMessage`；响应无 `Not Found`/`page not found`；无「请稍后再试」；本地 `admin_uid` 与成员角色不变；诊断日志含 `endpoint missing` | R2 |
| R3 业务 404 保持不变（回归护栏） | `backend/handlers/merchant_member.go` `backend/handlers/merchant_ownership_2546_test.go` | 同一路由（fake IAM 404 + `{"error":"target user is not an active member of this organization"}`） | 结构化业务 404 | backend（handler 集成） | `404 / 40400` 且上游原因保留；`#2546` 五状态映射表全绿（0 失败） | R3 |
| R4 构建 / 格式化 / 编译冒烟 / 文档口径 | `backend/services/iam_failure.go` `docs/spec/api/api.md` | `bash scripts/verify-2706.sh r4` | 修后干净树（fix commit） | backend + docs | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_50015_IN_TABLE=1`、`API_ENDPOINT_MISSING_RULE=1`、`API_TRANSFER_404_SPLIT=1` | R4 |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | 10 组：`404 {"message":"Not Found"}`、`404 "404 page not found\n"`、`404 ""`、`404 "<html><title>404 Not Found</title></html>"`、`404 "null"`、`404 {"error":"target user is not an active member of this organization"}`、`404 {"error":""}`、`400 {"message":"Not Found"}`、`200 {}`、`404 {"error":"organization not found","message":"Not Found"}` | `services.IAMEndpointMissing` | `docs/evidence/2706/R1-endpoint-missing-table.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；逐行 `MISSING_CASE=<name> want=<0|1> got=<0|1>`；`MISSING_CASES=10`；`MISSING_FAIL=0`；`R1_OK` | 任一 `want≠got`（尤其 `404 + {"message":…}` 判 false，或业务 `{"error":…}` 判 true）→ FAIL |
| R2 | 一次性 PG（`127.0.0.1:15433`）+ fake IAM；merchant/owner/admin 成员行齐全；三次请求分别让 IAM 404 回 `{"message":"Not Found"}`、`404 page not found`、空 body | `POST /api/merchants/:id/transfer-ownership` | `docs/evidence/2706/R2-handler-endpoint-missing.txt` | `EM_JSON_HTTP=500`、`EM_JSON_CODE=50015`、`EM_TEXT_HTTP=500`、`EM_TEXT_CODE=50015`、`EM_EMPTY_HTTP=500`、`EM_EMPTY_CODE=50015`、`EM_MSG_CANONICAL=3`、`EM_UPSTREAM_LEAK=0`、`EM_RETRY_HINT=0`、`EM_LOCAL_UNCHANGED=1`、`EM_IAM_TRANSFER_CALLS=1`、`EM_LOG_ENDPOINT_MISSING=1`、`R2_OK` | 任一形状回 `404/40400`、或 `message` 含 `Not Found`/`page not found`/`请稍后再试`、或本地指针/角色被改 → FAIL |
| R3 | 一次性 PG + fake IAM 回 `404 {"error":"target user is not an active member of this organization"}`；另跑 `#2546` 五状态映射 | 同一路由 | `docs/evidence/2706/R3-business-404-preserved.txt` | `STRUCTURED_404_HTTP=404`、`STRUCTURED_404_CODE=40400`、`STRUCTURED_404_UPSTREAM_KEPT=1`、`LEGACY_2546_CASES=5`、`LEGACY_2546_FAILS=0`、`R3_OK` | 业务 404 被改成 `500/50015`（一刀切）或上游原因丢失 → FAIL |
| R4 | 修后干净树（fix commit 之上，`TMPDIR`/`GOTMPDIR` 落 home 侧缓存） | `bash scripts/verify-2706.sh r4`（`go build ./...`、`gofmt -l`、`go test ./... -run '^$'`、api.md 结构断言） | `docs/evidence/2706/R4-build-docs.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_50015_IN_TABLE=1`、`API_ENDPOINT_MISSING_RULE=1`、`API_TRANSFER_404_SPLIT=1`、`R4_OK` | 任一 `≠0`/`=0` 与期望不符，或 api.md 仍写「IAM 404 → 40400」无分流 → FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`（开工前 `git fetch origin --prune`）；上游契约以
  `~/beaconiam` 的 `origin/main`（#508 已合入）为准，部署版本以实际二进制 `strings` 为准。
- **已核对事实（可复现命令）**：
  1. `git -C ~/beaconiam show origin/main:cmd/api/main.go | grep -c "transfer-ownership"` = 1；
     `git -C ~/beaconiam grep -c "transfer-ownership" HEAD -- cmd/api/main.go` = 0（HEAD = `8ca2c0b`，与预生产部署同版本）。
  2. `strings /opt/beaconiam/service/beaconiam | grep -c transfer-ownership` = 0（2026-06-18 部署实例）。
  3. beaconiam 业务 404 信封：`grep -h "StatusNotFound, map\[string\]string{" internal/handler/*.go | grep -c '"error"'` = 50、`… | grep -c '"message"'` = 0。
  4. Echo `v4.15.1` `DefaultHTTPErrorHandler`：路由不存在 → `{"message":"Not Found"}`（`application/json`）。
  5. 双端 50015 码表齐备（事实表 #7）。
- **差异核对（issue 陈述 vs 代码）**：issue 称上游 404 body 为 text/plain `404 page not found`；
  按 beaconiam `go.mod` 的 Echo 版本默认应为 JSON `{"message":"Not Found"}`（可能是反代/中间件形状差异）。
  **判据同时覆盖两种形状**，计划不假设任何一种——这是本单的核心设计约束，不是待定项。
- **本机探针（只读）**：`curl -s -i -X POST http://localhost:5560/api/v1/definitely-not-a-route` →
  `401 {"error":"missing authorization header"}`；含伪造 Bearer → `401 {"error":"invalid or expired token"}`。
  说明 `/api/v1/**` 鉴权先于路由，**无凭据无法观察 404 形状**（工具盲区，见下）。
- **损坏输入拒绝**：`status != 404` → 永不判端点缺失；JSON 解析失败 / 空 body / 非对象 → 判端点缺失
  （方向安全：持久不可重试，而非误导成「对象不存在」）；`{"error":""}` → 判端点缺失。
- **工具盲区（披露）**：① 判据依赖「beaconiam 业务 404 一定带非空 `error` 信封」这一现状不变量（50/50），
  若上游改用 `{"message":…}` 表达业务 404 会误判为端点缺失（误判方向为 `500/50015`，不会伪装成 404）；
  ② 无运行时 head 探针（缺有效令牌），以上游两侧源码 + 部署二进制字符串为证；
  ③ `405 Method Not Allowed` 不在本判据内（见 Out of Scope）。
- **重命令前置**：`go build ./...` / `go test` 经 `scripts/heavy-run.sh`（host 锁、单命令持有，AGENTS #2651）。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 判据形态 | Architect | 只读 JSON 信封：404 且无「非空 `error` 字段」= 端点缺失；**禁止**匹配 `Not Found` 等业务文案 | 若要求按文案/`Content-Type` 判定 → 回 Architect（形状多样，文案不可靠） |
| D2 | 码与文案 | Architect | 复用既有 `500 / 50015` + `iamConfigErrorMessage`（`身份服务配置异常，请联系平台管理员处理`）；**不新增码、不改双端码表**；版本信息只进日志 | 若要求新码/「版本不支持」专用文案 → 另立 Issue（破坏 #2598「同码同文案」不变量） |
| D3 | 与 `#2598` 分类器的关系 | Architect | `IAMClientHTTPError` 的 404 已被 `ClassifyIAMFailure` 归 `config`（→500/50015），**不再加未使用方法**（避免死代码）；转让路径保留自有 403/409/400 语义映射 | 若要统一改走 `respondIAMFailure` → 回 Architect（会改 403/40303 等既有契约） |
| D4 | 业务 404 必须保留 | Architect | `{"error":"target user is not an active member of this organization"}` → 仍 `404 / 40400`；R3 为回归护栏 | 若要求所有 404 一律 50015 → 回 Architect（否定本地成员漂移的可行动语义） |
| D5 | 诊断可观测 | Architect | 新增一行 `endpoint missing` 日志（含 merchant/org/status/message），**不进响应体**；R2 断言该 token | 若要求不进日志 → 回 Architect |
| D6 | 前端范围 | Architect | 不改前端：50015 双端码表已存在且逐字一致 | 若要求改文案 → 另立（跨端码表属共享契约） |
| D7 | 证据形态 | Architect | 纯函数表驱动 + handler 集成（一次性 PG + fake IAM）；无 UI 行（本单无前端改动） | 阻塞实现 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只在症状层修 | 只把转让的 404 文案改软，下次换端点仍会误判 | D1 在 services 层给出唯一判据，判据与端点无关 |
| 判据只看状态码 | 「404」既是「对象不存在」也是「路由不存在」，按码分流必然错 | 判据读 **JSON 信封**（业务错误必有 `error`），不读状态码语义 |
| 字符串猜业务语义 | 用 `Not Found` 匹配既脆弱又会把真实业务原因吞掉 | D1 明确禁止文案匹配；R1 负例含 `{"error":"…Not Found…"}` 仍判业务 |
| 一刀切扩大 | 把业务 404 也改成 50015，会让「目标不是成员」失去可行动语义 | D4 + R3 回归护栏 + 「被翻转断言 0 处」清单 |
| 同码多文案漂移 | 同一 `50015` 出现两种中文会破坏前后端码表一致性（#2598） | D2 复用既有文案；不新增码表条目 |
| 丢弃原始响应 | 类型只存 `Message`，判定信息在解析前就丢了 | 变更点 2：错误类型携带 `Body`，判据在原始字节上运行 |
| 兄弟路径遗漏 | 改名/成员绑定同样把上游 404 当业务 404 | 已盘点并落 `#2707`（Out of Scope 显式排除，不在本单静默扩张） |
| 证据只测 happy path | 只测「返回 50015」无法证明业务 404 未被吞 | R3 专测业务 404 保留；R1 含非 404 与空 `error` 负例 |
| 排障无线索 | 修完若只改码，运维仍分不清「版本旧」还是「数据缺」 | D5 诊断日志 + `endpoint missing` token 断言 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2706/R1-endpoint-missing-table.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2706/R2-handler-endpoint-missing.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2706/R3-business-404-preserved.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2706/R4-build-docs.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Out of Scope

- 其它 IAM 404 → `404/40400` 的同类调用点（`backend/handlers/site.go:734`、
  `backend/handlers/merchant.go:619`、`backend/handlers/transit_site_admin.go:282`，以及未类型化的
  `user or organization not found` 族）→ 由 **#2707** 收口，本单不修。
- `405 Method Not Allowed` 与其它非 404 状态的端点/契约不匹配（判据显式限定 404）。
- 前端码表 / 文案变更（D6）。
- 上游 beaconiam 升级或回滚、预生产/生产部署（跨仓发布顺序见 `#2559`，属 ops）。
- 存量本地成员与 IAM 关系漂移的核对（`#2553` 已承载）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2706.sh r1` | `docs/evidence/2706/R1-endpoint-missing-table.txt` | exit 0；grep `GO_TEST_EXIT=0`、`MISSING_CASES=10`、`MISSING_FAIL=0`、`MISSING_echo_json=1`、`MISSING_mux_text=1`、`MISSING_business_error=0`、`MISSING_status_400=0` | PASS | 任一 `MISSING_<case>` 与期望不符（尤其 `MISSING_business_error=1` 或 `MISSING_echo_json=0`）→ FAIL | dev |
| R2 | `bash scripts/verify-2706.sh r2` | `docs/evidence/2706/R2-handler-endpoint-missing.txt` | exit 0；grep `EM_JSON_HTTP=500`、`EM_JSON_CODE=50015`、`EM_TEXT_HTTP=500`、`EM_TEXT_CODE=50015`、`EM_EMPTY_HTTP=500`、`EM_EMPTY_CODE=50015`、`EM_MSG_CANONICAL=3`、`EM_UPSTREAM_LEAK=0`、`EM_RETRY_HINT=0`、`EM_LOCAL_UNCHANGED=1`、`EM_IAM_TRANSFER_CALLS=1`、`EM_LOG_ENDPOINT_MISSING=1` | PASS | 任一形状回 `404/40400`，或响应含上游串/「请稍后再试」，或本地指针被改 → FAIL | dev |
| R3 | `bash scripts/verify-2706.sh r3` | `docs/evidence/2706/R3-business-404-preserved.txt` | exit 0；grep `STRUCTURED_404_HTTP=404`、`STRUCTURED_404_CODE=40400`、`STRUCTURED_404_UPSTREAM_KEPT=1`、`LEGACY_2546_CASES=5`、`LEGACY_2546_FAILS=0` | PASS | 业务 404 被判成端点缺失（`500/50015`），或 `#2546` 映射表出现失败 → FAIL | dev |
| R4 | `bash scripts/verify-2706.sh r4` | `docs/evidence/2706/R4-build-docs.txt` | exit 0；grep `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`API_50015_IN_TABLE=1`、`API_ENDPOINT_MISSING_RULE=1`、`API_TRANSFER_404_SPLIT=1` | PASS | 任一 `≠0`，或 api.md 缺端点缺失口径 / 转让表未拆分 404 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/iam_failure.go`
- `backend/services/iam_client.go`
- `backend/handlers/merchant_member.go`
- `backend/services/iam_failure_2706_test.go`
- `backend/handlers/merchant_endpoint_missing_2706_test.go`
- `backend/handlers/merchant_ownership_2546_test.go`
- `scripts/verify-2706.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2706/plan.md`
- `docs/evidence/2706/claim-base.json`
- `docs/evidence/2706/R1-endpoint-missing-table.txt`
- `docs/evidence/2706/R2-handler-endpoint-missing.txt`
- `docs/evidence/2706/R3-business-404-preserved.txt`
- `docs/evidence/2706/R4-build-docs.txt`
- `docs/evidence/2706/evidence.json`
- `docs/evidence/2706/pre-ready-2706.json`

### Dependencies

无

（说明：无代码前置；上游错误三元组码与固定文案已在 `develop` 上可用，本单只消费、不改造。）

### Core Update

**[Core Update Required]**（Issue 正文第 4 条已明确要求改 `docs/spec/api/api.md`）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §14.4 | 错误码表在 `50014` 后结束；`50015` 行落在表格之外的孤立位置（`#2598` 遗留），随后还有一个重复的「`40912` 占用说明」块 | ① 把 `50015` 行并入错误码表；② 删除重复的 `40912` 占用说明；③ 新增「**上游端点缺失（#2706）**」段落：判据（404 且无 `{"error":…}` 信封 → 端点缺失，实现 `services.IAMEndpointMissing`）、三元组（`500/50015` + 固定文案）、**禁止**映射 `404/40400`、`405` 不覆盖 | 端点缺失与资源不存在同码是本次缺陷的根因；口径必须写入 API 契约，避免后续端点重复踩坑 |
| `docs/spec/api/api.md` §12.3.5.5（转让所有权错误码表） | `404 / 40400` 一行合并写「目标不是本商户成员 / IAM 404」 | 拆为两行：`404 / 40400`（本地未命中 / IAM 结构化业务 404）与 `500 / 50015`（IAM 端点缺失，不可重试，响应不得含上游串） | 转让路径的实际三元组发生变化，契约必须与之逐字一致 |

### Workload

- Size: M
- Basis: 3 个实现文件（`services` 判据 + 错误类型、`handlers` 映射）+ 3 个测试文件（2 新 1 夹具扩展）+ 1 个证据脚本 + 1 份文档（2 处）+ 4 个证据产物 + evidence.json + gate 报告；无 migration、无跨仓依赖
- Confidence: high（判据为纯函数、映射为单分支、既有 `#2546` fixture 可复用）

*Model: DeepSeek V4.1 Flash 1017*

