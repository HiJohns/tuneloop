## Accepted Plan — #2896 变量/返回值形态英文 message 盲区收口（user_address 3 处 + user_onboarding 1 处）

### 0. 结论与范围

`scripts/scan-ascii-messages.sh` 只覆盖 `"message": "<literal>"`（+ 含 `.Error()`/`string(` 的表达式形态），**返回值/变量形态**不在口径内。本单收口 4 个用户可见站点（2 个文件）：

| # | 站点 | 现状（用户可见） | 目标 |
|---|------|------------------|------|
| 1 | `backend/handlers/user_address.go:31`（`resolveAddressUserID` 匿名分支） | `login required` | `请先登录后再操作` |
| 2 | `backend/handlers/user_address.go:41`（`EnsureLocalUser` 的 `no user ID` 分支） | `login required` | `请先登录后再操作` |
| 3 | `backend/handlers/user_address.go:43`（`EnsureLocalUser` 其他失败分支） | `user sync failed: ` + `err.Error()`（直出 DB/驱动英文原文） | `用户信息同步失败，请稍后重试`；`err` 改走 `log.Printf` |
| 4 | `backend/handlers/user_onboarding.go:270`（`UploadIDPhoto` 的 `msg := "upload success"`） | `upload success`（`side != other` 时输出） | `照片已上传` |

站点 1–3 经 `addressGuard` 作用于 5 个顾客直连地址端点（`backend/main.go:838-842`）：`GET /api/user/addresses`、`POST /api/user/addresses`、`PUT /api/user/addresses/:id`、`PUT /api/user/addresses/:id/default`、`DELETE /api/user/addresses/:id`；HTTP 状态 401/500 与业务 `code`（`40001`/`50000`，见 `addressErrorCode`）**保持不变**。站点 4 作用于 `POST /api/user/id-photo`（`backend/main.go:845`，`code=20000`），**不变**。

本单只做两件事：
- 把这 4 处文案改成中文可行动句；`err.Error()` 不再进用户面（只进日志，符合红线「不得静默吞错」——错误仍然记录）。
- 补 `scripts/verify-2896.sh` 与 4 份持久证据。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，develop @ a37dee7e1） |
|----|------------------------------------|
| 盲区成因 | 扫描器 `PATTERN='"message": *"[^"]*"'` 只匹配字面量；`EXPR_PATTERN` 只收 `"message": <expr>` 且含 `.Error()`/`string(`。`resolveAddressUserID` 返回字符串给 `addressGuard` 再拼 `"message": msg`，两种形态都不命中 → 基线归零（#2798）后仍留英文 |
| 站点清单 | `grep -n 'login required\|user sync failed: \|msg := "upload success"' backend/handlers/user_address.go backend/handlers/user_onboarding.go` → 4 行（3 + 1），无其他同类站点 |
| 调用面 | `resolveAddressUserID` 仅被 `addressGuard`（`user_address.go:57`）调用；`addressGuard` 被 `ListAddresses/CreateAddress/UpdateAddress/DeleteAddress/SetDefaultAddress` 5 个 handler 调用（`user_address.go:123/147/222/286/324`） |
| 码/状态基线 | `addressErrorCode`：401 → `40001`，其他 → `50000`（`user_address.go:49-54`）；本单不改该映射 |
| 相邻实现对照 | `wechat_bind.go:361` 的 `respondIAMFailure`（#2598）是同类正确形态：上游错误按状态类映射成中文，原文只进 `log.Printf` → 本单站点 3 复用同一模式 |
| 断言依赖复核 | `grep -rn 'login required\|user sync failed: \|upload success' backend/handlers/*_test.go` → 0 条断言（本单 4 处文案无测试断言依赖） |
| 同文件交叉 | `user_onboarding.go:541` 的 `"message": "upload success"`（`AdminUploadIDPhoto`）由 #2798 翻译；本单站点 4 与之同文件同语义 → 依赖 #2798（见 `## Dependencies`） |
| 重命令 | `go build ./...`、`go test ./handlers` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep`/`scan-ascii-messages.sh` 为轻命令 |
| 损坏输入拒绝 | R1 的 4 个站点必须全部匹配（`SITES=4`）；任一站点未命中或仍含非 CJK 引号串 → `ASCII_LEFT` 非 0 → R1 判 FAIL（不允许「改了两处就算过」） |
| 盲区登记 | ① 扫描器仍不覆盖变量/返回值形态，本单不扩展闸口径（`Out of Scope`）；② `errors.New("...")` 形式若后续被拼进 `message` 仍需逐条复核，本单只处理已登记的 4 处；③ `fmt.Errorf` 的英文原文只进日志，不属于用户面文案 |

### 2. 语义变更：被翻转 / 保持的既有断言

**结论：本单无既有断言需要翻转**（4 处文案零测试断言依赖，§1 已 grep 实证）。

| 文案 / 语义 | 相关用例 | 现状断言 | 本单处理 |
|---|---|---|---|
| `login required`（401） | `TestUserAddress_Anonymous401`（`user_address_test.go:65`） | 断言 HTTP 401 + `code=40001`，不断言文案 | **保持不变**（R2 覆盖） |
| `user sync failed: ...`（500） | 无专门用例（需 IAM/DB 失败注入） | — | 只改文案与日志，状态/码不变；R1 断言 `ERR_ECHO_LEFT=0` |
| `upload success`（200） | `TestUploadIDPhoto_SecondDocTriggersReview`（`user_id_photos_test.go:157`）、`TestIdPhotoUploadPersistsAndDeletes`（`:91`）、`TestUploadIDPhoto_OtherRequiresFrontBack`（`id_photo_gate_2039_test.go:16`） | 断言 `code=20000` / 审核批次落库 / `side` 校验，不断言文案 | **保持不变**（R2 覆盖） |

**共同保持**：HTTP 状态、业务 `code`、分支顺序、判定条件零改动；`docs/spec/api/api.md` 码表不动。

## 3. 实现要点（逐项，含验证方式）

### 3.1 `user_address.go`（站点 1–3）

- 站点 1、2 的返回文案改为 `请先登录后再操作`（两处同文案，保持同一 401 分支语义）。
- 站点 3 改为 `用户信息同步失败，请稍后重试`，并在返回前 `log.Printf("[user_address] EnsureLocalUser failed: %v", err)`（错误仍被记录，不静默）。
- 不改 `addressErrorCode`、不合并分支、不改判定条件。
- **验证**：R1（`ASCII_LEFT=0`、`ERR_ECHO_LEFT=0`、`LOG_KEPT>=1`）、R2（地址三用例）。

### 3.2 `user_onboarding.go`（站点 4）

- `msg := "upload success"` → `msg := "照片已上传"`；`side == "other"` 分支（`第二证件照已提交审核…`）不变。
- **验证**：R1（站点 4 命中且无 ASCII）、R2（`TestUploadIDPhoto_*` + `TestIdPhotoUploadPersistsAndDeletes`）。

### 3.3 证据执行器 `scripts/verify-2896.sh`

模式 `r1`–`r4`，产物落 `docs/evidence/2896/`，末行 `RESULT: PASS|FAIL`：
- `r1`：按 §0 的 4 个站点 grep 判定（`SITES` / `ASCII_LEFT` / `ERR_ECHO_LEFT` / `LOG_KEPT`）；
- `r2`：`go test ./handlers -run '^(TestUserAddress_Anonymous401|TestUserAddress_LoggedIn_CRUD|TestUserAddress_ShadowUserAutoCreated|TestUploadIDPhoto_SecondDocTriggersReview|TestIdPhotoUploadPersistsAndDeletes)$' -count=1`；
- `r3`：`go build ./...` + 编译冒烟；
- `r4`：`bash scripts/scan-ascii-messages.sh --check`（不回归：`NEW=0`、`NEW_EXPR=0`、exit 0）。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 4 个盲区站点归零 | `scripts/verify-2896.sh`、`backend/handlers/user_address.go` | `bash scripts/verify-2896.sh r1` | 修后 HEAD | 后端 | `SITES=4`、`ASCII_LEFT=0`、`ERR_ECHO_LEFT=0`、`LOG_KEPT>=1` | R1 |
| R2 地址/证件照用例回归（码/状态不变） | `scripts/verify-2896.sh`、`backend/handlers/user_onboarding.go` | `bash scripts/verify-2896.sh r2` | 修后 HEAD + 真实测试库 | 后端（handlers） | `TESTS_RUN>=5`、`TESTS_PASS>=5`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0` | R2 |
| R3 构建/编译 | `backend/handlers/user_address.go` | `bash scripts/verify-2896.sh r3` | 修后干净工作树（经 `heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 ASCII 类级闸不回归 | `scripts/verify-2896.sh`（内部调用既有类级闸 `--check`，不修改闸口径） | `bash scripts/verify-2896.sh r4` | 修后工作树 | 仓库 | `NEW=0`、`NEW_EXPR=0`、`SCAN_EXIT=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修后 HEAD 的 `user_address.go`（站点 1–3）+ `user_onboarding.go`（站点 4） | `bash scripts/verify-2896.sh r1`（grep 4 个站点） | `docs/evidence/2896/R1-varform.txt` | 首行 provenance；`SITES=4`、`ASCII_LEFT=0`、`ERR_ECHO_LEFT=0`、`LOG_KEPT>=1`；末行 `RESULT: PASS` | 只改 3 处（`SITES` 或命中数不足）；任一站点仍含 `[A-Za-z]` 引号串（`ASCII_LEFT` 非 0）；仍把 `err.Error()` 拼进返回文案（`ERR_ECHO_LEFT` 非 0）→ FAIL |
| R2 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达即硬失败，禁 skip） | `bash scripts/verify-2896.sh r2`（`go test ./handlers` 定向 `-run`） | `docs/evidence/2896/R2-tests.txt` | `TESTS_RUN>=5`、`TESTS_PASS>=5`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`；`--- PASS:` 覆盖 §3.3 的 5 个具名用例 | 零用例执行（`[no tests to run]`）；`TestUserAddress_Anonymous401` 的 401/`40001` 因改动漂移 → FAIL |
| R3 | 修后干净工作树 | `bash scripts/verify-2896.sh r3` | `docs/evidence/2896/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 构建或编译冒烟非 0 → FAIL |
| R4 | 修后工作树 + 已提交基线与代码 | `bash scripts/verify-2896.sh r4` | `docs/evidence/2896/R4-ascii-gate.txt` | `NEW=0`、`NEW_EXPR=0`、`SCAN_EXIT=0` | 改写过程中新引入 `"message": "<ASCII>"`（`NEW` 非 0）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2896)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`R1` 段序固定 `SITES` → `ASCII_LEFT` → `ERR_ECHO_LEFT` → `LOG_KEPT`。
- **ID set**：`R1` 必须逐一列出 4 个站点（`file:line` + 期望中文），缺一行即 FAIL。
- **language**：token 名全大写英文；值只允许 `0/1/<整数>/固定枚举`。
- **derived values**：`ASCII_LEFT` 由「站点行内引号串是否含 CJK」判定得出，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，均以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 站点 1、2 统一文案 `请先登录后再操作`，两者保持同一 401 语义 | Architect | 本计划接受即锁定 | 拆分两种文案会让同一端点族出现不一致提示 |
| D2 站点 3 只把 `err` 移入日志（`log.Printf`），**不得**丢弃错误；用户文案固定中文 | Architect | 本计划接受即锁定 | 丢弃错误即触碰红线（静默吞错）；把 `err.Error()` 留在用户面违反 #2866 口径 |
| D3 站点 4 文案 `照片已上传`，与 `user_onboarding.go:541` 由 #2798 翻译后同语义（措辞允许不同） | Architect | 本计划接受即锁定 | 若 Owner 要求逐字一致，需在 #2798 合入后回写同一措辞（回 Architect 小改，不阻塞验收） |
| D4 HTTP 状态 / `code`（401→`40001`、500→`50000`、200→`20000`）/ 分支顺序零改动 | Architect | 本计划接受即锁定 | 改码会让前端 `code_map` 与既有用例漂移，属合同变更 |
| D5 不扩展 `scripts/scan-ascii-messages.sh` 的口径（变量/返回值形态纳入类级闸须独立 Issue 评审） | Architect | 本计划接受即锁定 | 在实现单里改闸口径会让闸门与历史基线不可比 |
| D6 与 #2798 串行（同文件 `user_onboarding.go`；#2798 已 `accepted`） | Architect | 前置 `ready`/`done` 后本单方可执行 | #2798 未合入时 `/work` 必须 HOLD，不得先改 270 行造成同文件冲突 |
| D7 行级只跑受影响用例 + 编译冒烟（#2651），全量由批次 gate 承担；Gate-Board #2450 必须 `OPEN` + `type:batch` | Architect + Owner | Gate-Board #2450 保持 OPEN | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2896 --summary-file tmp/pre-ready-2896-summary.md --changed-files tmp/pre-ready-2896-changed.txt --evidence-file docs/evidence/2896/evidence.json --report docs/evidence/2896/pre-ready-2896.json`
- 行级验证：`bash scripts/verify-2896.sh r1 r2 r3 r4`
- 部署侧：无（只改后端文案与仓库证据，不触碰预生产/生产数据）。

## Out of Scope

- **扫描器口径扩展**：把变量/返回值形态纳入 `scripts/scan-ascii-messages.sh` 属闸门变更，须独立 Issue 评审（D5），本单不做。
- **其他同形态文案**：本单只处理已登记的 4 个站点；新发现站点另立 Issue，不静默扩张。
- **HTTP 状态 / 业务 `code` / 分支顺序 / 判定条件**：零改动（D4）。
- **前端映射表**（`frontend-pc` / `frontend-mobile` 的 `errorMessages.js`）：本单不改。
- **#2798 范围内的 90 个 `(file,message)` 字面量**：由 #2798 处理，本单不重复。
- **全量 Go 回归**：由批次 gate（Gate-Board #2450）承担，不在本单行级执行（D7）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2896.sh r1` | `docs/evidence/2896/R1-varform.txt` | exit 0 且含 `SITES=4`、`ASCII_LEFT=0`、`ERR_ECHO_LEFT=0`、`LOG_KEPT>=1` | PASS（4 项 token 全为期望值） | 站点数不足；仍含 ASCII 引号串；`err.Error()` 仍在用户文案 → FAIL | dev |
| R2 | `bash scripts/verify-2896.sh r2` | `docs/evidence/2896/R2-tests.txt` | exit 0 且含 `TESTS_RUN>=5`、`TESTS_PASS>=5`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`，且 `--- PASS:` 覆盖 §3.3 的 5 个具名用例 | PASS（4 项 token + 用例覆盖） | 零用例执行；401/`40001` 断言漂移 → FAIL | dev |
| R3 | `bash scripts/verify-2896.sh r3` | `docs/evidence/2896/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | PASS（2 项 token） | 构建/编译冒烟非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2896.sh r4` | `docs/evidence/2896/R4-ascii-gate.txt` | exit 0 且含 `NEW=0`、`NEW_EXPR=0`、`SCAN_EXIT=0` | PASS（3 项 token） | 新引入 ASCII `"message"` 字面量或表达式直出 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_address.go`
- `backend/handlers/user_onboarding.go`
- `scripts/verify-2896.sh`
- `docs/evidence/2896/plan.md`
- `docs/evidence/2896/R1-varform.txt`
- `docs/evidence/2896/R2-tests.txt`
- `docs/evidence/2896/R3-build.txt`
- `docs/evidence/2896/R4-ascii-gate.txt`
- `docs/evidence/2896/evidence.json`
- `docs/evidence/2896/pre-ready-2896.json`

### Workload

- Size: S
- Basis: 2 个 handler 文件共 4 处文案 + 1 个证据执行器 + 4 份证据产物；无 migration、无 API 契约变更、无测试期望翻转
- Confidence: high（4 个站点已逐行定位；调用面与码映射已核对；无断言依赖已 grep 实证）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2896/R1-varform.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2896/R2-tests.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2896/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2896/R4-ascii-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

#2798

Model: DeepSeek V4.1 Flash 1017

