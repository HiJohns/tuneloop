## Accepted Plan (Rev 1)

Issue: #3091 — [Sub-task of #2778] P2-B3 顾客可见英文 message：public 家族
Checks-Index: v1

### 0. 结论与范围（可复现）

父单 #2778（Owner 决策 **P2**）只清理顾客可直连的 `/api/user/*`、`/api/orders/*`、`/api/public/*` 三前缀端点族。本单是其中「public 家族」一批。

**本批范围（口径 = `bash scripts/scan-ascii-messages.sh --report` 的同一条正则；`"message": "<literal>"` 且整串不含 CJK）**

| 文件 | ASCII message（unique / occ） | 路由（`backend/main.go` 注册） | 处理 |
|---|---|---|---|
| `backend/handlers/public.go`（全域） | 4 / 8 | `GET /api/public/instruments/:id/pricing-v2`、`GET /api/public/instruments/:id/media`、`GET /api/public/instruments/:id/display-media`、`GET /api/public/instruments/lookup` | 全部中文化 |
| `backend/handlers/api.go`（**仅** `HandleUpload` 顾客可直连块） | 7 / 8（另有 1 条 `fmt.Sprintf` 形态不在基线） | `POST /api/upload`（`userOptionalAuth` 组，#2075 顾客可直连；路径无 `/user/` 前缀，以注册表为准） | 全部中文化 |
| **合计** | **11 / 16** | — | — |

**同文件内 admin/staff 分支不在本单**（`api.go` 的 `GetInstrumentByID` / `GetInstruments` / `GetCategories` / `GetCategoryByID` / `GetCategoryChildren` / `CreateCategory` / `UpdateCategory` / `DeleteCategory` / `UpdateCategorySort` / `GetOverdueLeases` 等 17 行 / 18 次）：「负例」要求，改这些即违约（`ADMIN_API_ROWS_UNCHANGED=17`、`ADMIN_API_OCC_UNCHANGED=18`）。

**本单做四件事**

1. **文案中文化**（逐条见 §3）：只改 `"message"` 字符串字面量；`code` / HTTP 状态 / 分支顺序 / 判定条件 / 日志语义零改动。
2. **两条 5xx 拼接归零**：`"Failed to save file: " + err.Error()`（`api.go:1227`、`api.go:1256`）→ 固定中文文案 + `log.Printf` 记录原始错误（`docs/spec/api/api.md` §1.3：5xx 文案必须是固定字面量，**禁止**拼接 `err.Error()`；也不得改成「中文前缀 + `err.Error()`」——那会新增表达式基线键，闸门直接判红，#2942）。
3. **基线同步**：`--update-baseline` 后与代码同批提交；本批 11 个键必须从基线消失，且**不得新增行**。
4. **前端 L1 映射键不删**（判定见 §2）：4 个键在本批之后仍被其它 handler 发射，删键会让那些端点退回 generic 兜底文案。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|---|---|
| 唯一扫描器 | `scripts/scan-ascii-messages.sh`（`--check` / `--report` / `--update-baseline` / `--self-test`）；扫描根 `backend/handlers` + `backend/middleware`（排除 `*_test.go`）；字面量 + 表达式 + 「中文前缀拼接」三形态 |
| 修前全仓读数（2026-12-05） | `CURRENT_ROWS=723`、`BASELINE_ROWS=760`、`NEW=0`、`REMOVED=37`、`EXPR_KEYS=24`、`NEW_EXPR=0`、`NEW_ASCII=0`、`PARSE_ERROR=0` → `--check` 当前 exit 0 |
| 基线历史残留 | `REMOVED=37` 是**修前既有**的陈旧行（历次批次已删代码但未重写基线）。`--update-baseline` 会顺带把它们一并清掉，故本单 baseline diff 行数会 **大于** 11；R4 只对本批 11 个键计「删」，对全文件计「增」 |
| 端点权威 | 全部端点以 `backend/main.go` 注册为准，已过 `bash scripts/api-endpoint-check.sh --check`（`OK=8 UNKNOWN=0`；上传端点只有 `POST /api/upload` 存在，带 `/user/` 段的写法（`/api/user/upload`）在注册表里不存在） |
| L1 映射豁免现状 | `frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js` 均含 `instrument id is required` / `instrument not found` / `sn is required` / `failed to query pricing config` 四个键（PC `:57,58,73,90` / mobile `:54,55,70,87`） |
| 既有测试断言 | 全仓 `*_test.go` 中**没有任何**用例断言本批 11 条文案（`grep -rn` 仅命中 `instrument.go` 系的 `reason` 字段断言，与本批无关）→ 无既有断言需要翻转 |
| 文档平价闸 | `bash scripts/check-api-doc-messages.sh --prefix public`：`SCOPE_ENDPOINTS=6`、`SCOPE_EXAMPLES=0`、`VIOLATION=0`（`docs/spec/api/api.md` 的 §5.1.x / §5.6.1 / §5.10.6 公共端点段没有逐字记录错误 `message` 示例）→ 本单**不需要**改 api.md（也就没有 `## Core Update`） |
| 工具盲区（逐条登记） | ① `fmt.Sprintf("File too large. Max size is %dMB", maxMB)` 属 `fmt.Sprintf` 形态：字面量正则不命中、表达式风险正则也不命中 → 基线**不统计**它，但它同样是顾客可见英文，本单显式翻译并由 `UPLOAD_TOO_LARGE_CJK=1` 断言；② `code_view` 不做类型推导，`transferErr.Message` 一类不判；③ 注释块内同形文本可能被计入（不新增解析器）；④ 只扫 `backend/handlers` + `backend/middleware` |
| 损坏输入拒绝 | 翻译后 `--check` 必须仍 exit 0；`PARSE_ERROR>0` 一律视为失败（扫描器自身 `require_parse_ok`，不得当 0） |
| 重命令 | `go build ./...`、`go test ./handlers -run ...` 一律经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；`grep` / `scan-ascii-messages.sh` / `check-api-doc-messages.sh` 为秒级轻命令 |

### 2. 语义变更：保持 / 翻转

**翻转 1 —— #2799 的 Decision Lock D1**

> #2799（P2-3 公开端点）D1 原文：`failed to query pricing config` / `instrument id is required` / `instrument not found` / `sn is required` **保持英文**（理由：两端 L1 映射键）。

本单翻转**仅后半句**：`public.go` 的 4 个 emit 点改中文（L2 中文透传，用户直接看到可读原因）；**L1 键本身保留**，因为同一字符串在本批之后仍有其它 handler 发射：

| L1 键 | 本批后仍发射的文件（实测） | 处理 |
|---|---|---|
| `instrument not found` | `instrument.go`、`order.go`、`repair.go`、`instrument_media.go`、`instrument_loss.go`、`instrument_photo.go`、`instrument_scrap.go`、`instrument_promo_override.go`、`pricing.go`、`api.go`（staff 分支） | 保留键 |
| `instrument id is required` | `instrument.go`、`activity_log.go`、`instrument_photo.go`、`repair.go`、`instrument_media.go`、`pricing.go`、`api.go`（staff 分支） | 保留键 |
| `sn is required` | `repair_request.go` | 保留键 |
| `failed to query pricing config` | `user_rental.go`、`pricing.go` | 保留键 |

→ 本单对前端**零改动**（`FRONTEND_KEYS_REMOVED=0`、`L1_KEYS_WITH_EMITTERS=4`）。Issue 正文步骤 5「前端旧英文键同步清理（**如有**）」的答案是「本批没有满足条件的键」；键的删除必须在「该字符串最后一个发射方被翻译」的那一批做（跟踪：#3089 / #3090 / #3092）。

**翻转 2 —— 无既有断言需要翻转**

本批 11 条文案未被任何 `*_test.go` 断言（见 §1）；新增测试（§3.3）断言**新中文**，属新增而非翻转。

**保持**

- 所有断言 HTTP 状态 / 业务 `code` 的既有用例**零改动**；
- `docs/spec/api/api.md` 的分支顺序与码表不动；
- `frontend-pc` / `frontend-mobile` 的 `errorMessages.js` 不动。

### 3. 变更点（逐条，含验证方式）

#### 3.1 `backend/handlers/public.go`（8 处 / 4 个唯一串）

| 行 | code / HTTP | 修前 | 修后 |
|---|---|---|---|
| `:578`（pricing-v2） | 40002 / 400 | `instrument id is required` | `缺少乐器编号` |
| `:588` | 40400 / 404 | `instrument not found` | `乐器不存在` |
| `:607` | 50000 / 500 | `failed to query pricing config` | `价格配置读取失败，请稍后重试` |
| `:628`（media） | 40001 / 400 | `instrument id is required` | `缺少乐器编号` |
| `:634` | 40400 / 404 | `instrument not found` | `乐器不存在` |
| `:690`（display-media） | 40001 / 400 | `instrument id is required` | `缺少乐器编号` |
| `:696` | 40400 / 404 | `instrument not found` | `乐器不存在` |
| `:808`（lookup） | 40001 / 400 | `sn is required` | `请填写乐器序列号`（与两端 L1 现有中文译文逐字一致，避免同义漂移） |

#### 3.2 `backend/handlers/api.go`（`HandleUpload` 块，8 处 / 7 个唯一串 + 1 条 `fmt.Sprintf`）

| 行 | code / HTTP | 修前 | 修后 |
|---|---|---|---|
| `:1104` | 40001 / 400 | `No file uploaded` | `请选择要上传的文件` |
| `:1118` | 40002 / 400 | `Invalid file type. Only JPEG, PNG, GIF, WebP, MP4, WebM, MOV, PDF allowed` | `文件格式不支持，请上传 JPEG、PNG、GIF、WebP、MP4、WebM、MOV 或 PDF 文件` |
| `:1164` | 40003 / 400 | `fmt.Sprintf("File too large. Max size is %dMB", maxMB)` | `fmt.Sprintf("文件过大，最大支持 %dMB", maxMB)`（技术标识 `MB` 允许 ASCII） |
| `:1178` | 50002 / 500 | `Failed to open uploaded file` | `打开上传文件失败，请稍后重试` |
| `:1189` | 50000 / 500 | `failed to read image` | `读取图片失败，请换一张图片重试` |
| `:1195` | 50000 / 500 | `failed to decode image` | `图片解析失败，请换一张图片重试` |
| `:1219` | 50000 / 500 | `failed to encode WebP` | `图片处理失败，请稍后重试` |
| `:1227` | 50003 / 500 | `"Failed to save file: " + err.Error()` | `"文件保存失败，请稍后重试"` + `log.Printf("[HandleUpload] save webp failed: %v", err)` |
| `:1256` | 50003 / 500 | `"Failed to save file: " + err.Error()` | `"文件保存失败，请稍后重试"` + `log.Printf("[HandleUpload] save upload failed: %v", err)` |

`HandleUpload` 内 `log.Printf` 与 `audit`/媒体注册的既有行为不变；两条 5xx 由「泄漏内部错误」变为「固定文案 + 日志」。

#### 3.3 新增测试 `backend/handlers/public_messages_3091_test.go`

8 个子用例（`TestPublicMessages3091`，`tok` 输出供 runner 计数）：

| # | 入口 | fixture | 断言 |
|---|---|---|---|
| 1 | `GET /api/public/instruments/lookup` | 无 `sn` query | 400 + `40001` + `请填写乐器序列号` |
| 2 | `GET /api/public/instruments/:id/pricing-v2` | `id=00000000-0000-4000-8000-000000000001`（不存在） | 404 + `40400` + `乐器不存在` |
| 3 | `GET /api/public/instruments/:id/media` | 同上 id | 404 + `40400` + `乐器不存在` |
| 4 | `GET /api/public/instruments/:id/display-media` | 同上 id | 404 + `40400` + `乐器不存在` |
| 5 | `POST /api/upload` | 顾客上下文（`testutil.MakeCustomer("", "cust-3091")`，`tid=""`）+ 无文件 multipart | 400 + `40001` + `请选择要上传的文件` |
| 6 | `POST /api/upload` | 同上 + `text/plain` 文件 | 400 + `40002` + `文件格式不支持，请上传 JPEG、PNG、GIF、WebP、MP4、WebM、MOV 或 PDF 文件` |
| 7 | `POST /api/upload` | 同上 + `t.Setenv("UPLOAD_IMAGE_MAX_SIZE","1")` + 2 MiB `image/png` | 400 + `40003` + `文件过大，最大支持 1MB` |
| 8 | 1–4 的响应汇总（负例） | 同 1–4 | 响应 `message` 不含 `instrument not found` / `instrument id is required` / `sn is required` 任一旧 ASCII 串，且均含 CJK |

`tests 2–4` 走真实测试库（`testfixtures.SetupTestDB`，`TUNELOOP_TEST_ALLOW_SKIP` 未设置时 DB 不可用即**硬失败**，禁 skip）。

#### 3.4 证据执行器 `scripts/verify-3091.sh`

模式 `r1`–`r5`，产物落 `docs/evidence/3091/`，首行 `verify_lib_provenance 3091`、末行 `verify_lib_finish 3091`（token 唯一源是本计划 §5）：

- `r1`：从 `git show <fix>^:backend/handlers/public.go` 与 `<fix>^:backend/handlers/api.go` 的 `HandleUpload` 块统计修前（`BEFORE_*`），修后统计（`AFTER_*`）；跑 `scan-ascii-messages.sh --report` / `--check` / `--self-test`。
- `r2`：`go test ./handlers -run 'TestPublicMessages3091' -count=1 -v`（经 `heavy-run.sh`）+ 既有 public 回归 `-run 'TestPublicInstrumentsPriceSort3047|TestPublicInstruments_ResponseContract_2451'`。
- `r3`：`go build ./...` + `go test ./handlers -run '^$' -count=1`（编译冒烟；**不含**任何无 `-run` 的全量套件）。
- `r4`：基线 diff（只删不增，仅对本批 11 键计删）、`admin` 分支行数前后相等、4 个 L1 键在两端仍存在且有剩余发射方、前端文件零改动。
- `r5`：`bash scripts/check-api-doc-messages.sh --prefix public`（文档平价未回归）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 文案中文化 + 基线冻结（`public.go` 全域 + `api.go` 的 `HandleUpload` 块） | `backend/handlers/public.go`、`backend/handlers/api.go`、`scripts/verify-3091.sh` | `bash scripts/verify-3091.sh r1` | 修后 HEAD + 已提交基线（`FIX_REF` 修复提交） | 后端 | `BATCH_FILES=2`、`BEFORE_UNIQUE=11`、`BEFORE_OCC=16`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`EXEMPT_UNIQUE=0`、`UPLOAD_TOO_LARGE_CJK=1`、`ASCII_NEW_KEY=0`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SCAN_CHECK_EXIT=0`、`SELF_TEST_EXIT=0` | R1（`docs/evidence/3091/R1-scan.txt`） |
| R2 定向运行时断言 + 既有 public 回归 | `backend/handlers/public_messages_3091_test.go`、`backend/handlers/public.go`、`backend/handlers/api.go` | `bash scripts/verify-3091.sh r2` | 修后 HEAD + 真实测试库；顾客上下文（`tid=""`）+ 已登录员工上下文 | 后端：`GET /api/public/instruments/lookup`、`GET /api/public/instruments/:id/pricing-v2`、`GET /api/public/instruments/:id/media`、`GET /api/public/instruments/:id/display-media`、`POST /api/upload` | `CASES_PASSED=8`、`CASES_FAILED=0`、`REGRESSION_EXIT=0`、`GO_TEST_EXIT=0` | R2（`docs/evidence/3091/R2-tests.txt`） |
| R3 构建与编译冒烟 | `backend/handlers/public.go`、`backend/handlers/api.go` | `bash scripts/verify-3091.sh r3` | 修后干净工作树（经 `heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3（`docs/evidence/3091/R3-build.txt`） |
| R4 基线只删不增 + admin 分支不动 + L1 键保留 | `docs/ops/ascii-message-baseline.txt`、`backend/handlers/api.go`、frontend-pc 与 frontend-mobile 的 errorMessages.js（只读核对，本单不改） | `bash scripts/verify-3091.sh r4` | 修前基线（`FIX_REF^`）vs 修后基线 | 仓库 | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=11`、`PUBLIC_FILE_ASCII_ROWS=0`、`UPLOAD_BLOCK_ASCII_ROWS=0`、`ADMIN_API_ROWS_UNCHANGED=17`、`ADMIN_API_OCC_UNCHANGED=18`、`L1_KEYS_KEPT=4`、`L1_KEYS_WITH_EMITTERS=4`、`FRONTEND_KEYS_REMOVED=0` | R4（`docs/evidence/3091/R4-baseline.txt`） |
| R5 文档端点示例平价未回归（public 前缀族） | docs/spec/api/api.md（只读核对，本单不改） | `bash scripts/verify-3091.sh r5` | 修后 HEAD | 仓库 | `DOC_PUBLIC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0` | R5（`docs/evidence/3091/R5-doc-parity.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 修后 HEAD 的 `backend/handlers/public.go` + `backend/handlers/api.go`（`HandleUpload` 块）；修前来自 `git show <fix>^:` 的同名文件；已提交基线 | `bash scripts/verify-3091.sh r1`（内部 `scan-ascii-messages.sh --report/--check/--self-test`） | `docs/evidence/3091/R1-scan.txt` | 首行 provenance；`BATCH_FILES=2`、`BEFORE_UNIQUE=11`、`BEFORE_OCC=16`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`EXEMPT_UNIQUE=0`、`UPLOAD_TOO_LARGE_CJK=1`、`ASCII_NEW_KEY=0`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SCAN_CHECK_EXIT=0`、`SELF_TEST_EXIT=0`；末行 `RESULT: PASS` | 漏改任一条（`AFTER_NON_EXEMPT_UNIQUE` 非 0）；把未翻译项塞进豁免清单（`EXEMPT_UNIQUE` 非 0）；只翻字面量、把 `fmt.Sprintf` 那条留着（`UPLOAD_TOO_LARGE_CJK` 变 0）；把 `"Failed to save file: " + err.Error()` 改成中文前缀拼接（`EXPR_NEW_KEY` 非 0）；扫描器自检退化为恒绿（`SELF_TEST_EXIT` 非 0） |
| R2 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；`id=00000000-0000-4000-8000-000000000001` 不存在；`UPLOAD_IMAGE_MAX_SIZE=1`（仅用例 7）；顾客上下文 `MakeCustomer("", "cust-3091")` | `cd backend && go test ./handlers -run 'TestPublicMessages3091' -count=1 -v`（包装于 `scripts/verify-3091.sh r2`） | `docs/evidence/3091/R2-tests.txt` | `--- PASS:` 子用例恰 8 条、`--- FAIL` 0 条、退出码 0；用例 8 断言旧 ASCII 串在 4 个响应里全部消失；既有 public 回归命令退出码 0 | 任一条文案仍为英文 → 对应用例 FAIL；改了 `code`/HTTP → 对应用例 FAIL；DB 不可用却 skip → `CASES_PASSED` 少于 8 且 runner 判 FAIL（禁止 `TUNELOOP_TEST_ALLOW_SKIP=1`） |
| R3 | 修后干净工作树（`dirty=false`） | `bash scripts/verify-3091.sh r3`（`heavy-run.sh` 包裹 `go build ./...` 与 `go test ./handlers -run '^$'`） | `docs/evidence/3091/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败 → 非 0；产物里出现无 `-run` 的全量套件行 → P20 判红 |
| R4 | 修前基线 `git show <fix>^:docs/ops/ascii-message-baseline.txt`；修后工作树基线；两端 `errorMessages.js` | `bash scripts/verify-3091.sh r4` | `docs/evidence/3091/R4-baseline.txt` | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=11`（仅本批 11 键）、`PUBLIC_FILE_ASCII_ROWS=0`、`UPLOAD_BLOCK_ASCII_ROWS=0`、`ADMIN_API_ROWS_UNCHANGED=17`、`ADMIN_API_OCC_UNCHANGED=18`、`L1_KEYS_KEPT=4`、`L1_KEYS_WITH_EMITTERS=4`、`FRONTEND_KEYS_REMOVED=0` | 只改代码不重写基线 → `BASELINE_REMOVED_ROWS` 小于 11；顺手翻译 admin 分支 → `ADMIN_API_ROWS_UNCHANGED`/`ADMIN_API_OCC_UNCHANGED` 失配；删 L1 键 → `L1_KEYS_KEPT` 小于 4；改前端文件 → `FRONTEND_KEYS_REMOVED` 非 0；新出现 ASCII 文案 → `BASELINE_ADDED_ROWS` 非 0 |
| R5 | 修后 HEAD 的 `docs/spec/api/api.md` + `backend/main.go` 注册表 | `bash scripts/check-api-doc-messages.sh --prefix public`（包装于 `scripts/verify-3091.sh r5`） | `docs/evidence/3091/R5-doc-parity.txt` | `DOC_PUBLIC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`；产物含 `SCOPE_EXAMPLES=0` 事实行（说明 public 段无逐字 message 示例，故本单无 Core Update） | 把公共端点示例写成已不存在的英文串 → violation 非 0；把 `docs/spec/api/api.md` 的公共段改成中文示例但与实现不一致 → violation 非 0 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3091.sh r1 > docs/evidence/3091/R1-scan.txt` | `docs/evidence/3091/R1-scan.txt` | exit 0；首行 provenance；含 `BATCH_FILES=2`、`BEFORE_UNIQUE=11`、`BEFORE_OCC=16`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`EXEMPT_UNIQUE=0`、`UPLOAD_TOO_LARGE_CJK=1`、`ASCII_NEW_KEY=0`、`EXPR_NEW_KEY=0`、`PARSE_ERROR_COUNT=0`、`SCAN_CHECK_EXIT=0`、`SELF_TEST_EXIT=0`；末行 `RESULT: PASS` | 12 个 token 全为期望值 | 漏改任一条 → `AFTER_NON_EXEMPT_UNIQUE` 非 0；把未翻译项当豁免 → `EXEMPT_UNIQUE` 非 0；`fmt.Sprintf` 那条留英文 → `UPLOAD_TOO_LARGE_CJK` 变 0；中文前缀 + `err.Error()` → `EXPR_NEW_KEY` 非 0；扫描器自检恒绿 → `SELF_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3091.sh r2 > docs/evidence/3091/R2-tests.txt` | `docs/evidence/3091/R2-tests.txt` | exit 0；首行 provenance；含 `CASES_PASSED=8`、`CASES_FAILED=0`、`REGRESSION_EXIT=0`、`GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 文案仍英文 / 改码 → 对应用例 FAIL，`CASES_FAILED` 非 0；DB 不可用而 skip → `CASES_PASSED` 小于 8；既有 public 回归失败 → `REGRESSION_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3091.sh r3 > docs/evidence/3091/R3-build.txt` | `docs/evidence/3091/R3-build.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 编译失败 → 非 0；产物出现无 `-run` 的全量套件 → P20 判红 | dev |
| R4 | `bash scripts/verify-3091.sh r4 > docs/evidence/3091/R4-baseline.txt` | `docs/evidence/3091/R4-baseline.txt` | exit 0；首行 provenance；含 `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=11`、`PUBLIC_FILE_ASCII_ROWS=0`、`UPLOAD_BLOCK_ASCII_ROWS=0`、`ADMIN_API_ROWS_UNCHANGED=17`、`ADMIN_API_OCC_UNCHANGED=18`、`L1_KEYS_KEPT=4`、`L1_KEYS_WITH_EMITTERS=4`、`FRONTEND_KEYS_REMOVED=0`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 未跑 `--update-baseline` → `BASELINE_REMOVED_ROWS` 小于 11；顺手改 admin 分支 → `ADMIN_API_ROWS_UNCHANGED`/`ADMIN_API_OCC_UNCHANGED` 失配；删 L1 键 → `L1_KEYS_KEPT` 小于 4；改前端文件 → `FRONTEND_KEYS_REMOVED` 非 0；新增 ASCII 文案 → `BASELINE_ADDED_ROWS` 非 0 | dev |
| R5 | `bash scripts/verify-3091.sh r5 > docs/evidence/3091/R5-doc-parity.txt` | `docs/evidence/3091/R5-doc-parity.txt` | exit 0；首行 provenance；含 `DOC_PUBLIC_VIOLATIONS=0`、`DOC_PARITY_EXIT=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 文档示例写成实现不存在的英文串 → violation 非 0；把 api.md 公共段改成与实现不一致的中文示例 → violation 非 0 | dev |

### 6. Assertions（G0 通用口径）

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3091`）；`dirty=true` 视为证据无效，必须在 fix commit 后的干净树重跑。
- **对账**：token 唯一源是本计划 §5；runner 由 `verify_lib_finish 3091` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：`verify_lib_finish` 对账**全部**合同行，故推荐 `r1 → r3 → r5 → r4 → r2` 首轮，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物未落盘），不得据此判红或跳过。
- **归属**：文案归零只由 R1 承担；用户面语义（哪个 code/HTTP 配哪句中文）只由 R2；编译只由 R3；基线与 L1 键只由 R4；文档平价只由 R5。禁止用「源码里 grep 到中文」替代 R2。
- **用户面语义**：断言对象是响应 `message` 与 `code`/HTTP 三元组，不是源码字符串位置；同一 `code` 修前修后必须相等。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=` 或无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3091/R1-scan.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3091/R2-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3091/R3-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3091/R4-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3091/R5-doc-parity.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3091/pre-ready-3091.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3091/evidence.json`：`schema_version=1`、`issue=3091`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 扫描器前后计数 + `--check` + `--self-test`（源码字符串口径，非 UI 行） |
| R2 | runtime | 真实测试库 + gin 路由 + `httptest`：断言响应 `code`/HTTP/`message` 三元组 |
| R3 | build | `go build ./...` + `go test ./handlers -run '^$'` 编译冒烟 |
| R4 | static | 基线 diff + 前端映射键静态核对（非 UI 行） |
| R5 | static | 文档平价闸（`check-api-doc-messages.sh --prefix public`） |

### 9. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客直连 public 端点收到英文技术串 | 命中 4xx/5xx 分支 | handler 直接写英文常量 | 既有用例只断言 `code`，不断言文案 | `public.go` 4 串 / `api.go` 7 串 | handler 文案 | `BEFORE_UNIQUE=11` → `AFTER_NON_EXEMPT_UNIQUE=0` | R1 常驻闸 |
| 顾客上传失败时看到 `Failed to save file: <驱动原文>` | 存储层报错 | 5xx 拼接 `err.Error()` | 无用例覆盖该分支 | 同类拼接在 `site.go`（#3092） | handler 文案 + 日志 | `EXPR_NEW_KEY=0` 且 `UPLOAD_TOO_LARGE_CJK=1` | R1 |
| 文案改了但 `code`/HTTP 被顺手改动 | 改串时误改 `c.JSON` | 无差异断言 | 无用例逐三元组断言 | 本批全部分支 | 只改字符串 | R2 `CASES_FAILED=0` | R2 |
| 只改代码不重写基线 → 闸门记录与实际不一致 | 忘记 `--update-baseline` | 基线是独立文件 | 无基线 diff 断言 | 所有批次 | 基线同步 | `BASELINE_REMOVED_ROWS=11` | R4 |
| 删掉前端 L1 键 → 其它 handler 的英文串退回 generic 兜底 | 误判「已无发射方」 | 未做跨文件发射方统计 | 无映射键计数断言 | `instrument not found` 等 4 键 | 保留键 | `L1_KEYS_WITH_EMITTERS=4` | R4 |
| 顺手翻译 admin 分支 → 批次扩围、基线不可审 | 用全局替换 | 未区分顾客可直连块 | 无 admin 行数断言 | `api.go` 17 行 | 逐行人工改 | `ADMIN_API_ROWS_UNCHANGED=17` | R4 |
| 把 `fmt.Sprintf` 形态当「不在基线=不用改」 | 只看扫描器输出 | 工具盲区 | 无 CJK 断言 | `api.go:1164` | 逐条人工核对 | `UPLOAD_TOO_LARGE_CJK=1` | R1 |
| 文档示例与实现漂移 | 只改实现 | 无平价检查 | 无文档断言 | public 段示例 | 不改文档 + 平价闸 | `DOC_PUBLIC_VIOLATIONS=0` | R5 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **范围 = `public.go` 全域 + `api.go` 的 `HandleUpload` 块**；同文件 admin/staff 分支不动 | Issue 正文「候选文件」+「负例：admin-only 的 api.go 分支不顺手改」；`ADMIN_API_ROWS_UNCHANGED` 常驻断言 |
| D2 | **只改 `"message"` 字面量**；`code` / HTTP / 分支顺序 / 判定条件零改动 | api.md §1.3「不得借文案收敛改码」；R2 逐三元组断言 |
| D3 | **4 个 L1 键保留**（不删前端映射）；`sn is required` 的中文译文与两端现有译文逐字一致（`请填写乐器序列号`） | §2 发射方统计；"用户名词 == 输出实体" 口径（同一错误在不同端点给同一句中文） |
| D4 | **5xx 一律固定中文文案 + `log.Printf`**；禁止「中文前缀 + `err.Error()`」 | api.md §1.3 第 3 条 + #2497/#2942；`EXPR_NEW_KEY=0` 常驻断言 |
| D5 | **基线由 `--update-baseline` 重写**（顺带清掉修前既有的 37 条历史残留行）；本批只对 11 个键计「删」，全文件只允许「零新增」 | 扫描器头注「勿手改」；`REMOVED=37` 为修前既有事实 |
| D6 | **不改前端文件、不改 `docs/spec/api/api.md`、不加/改 `bindmsg` 称呼表** | 本批文案均非绑定失败分支；public 段无逐字示例（R5 记录 `SCOPE_EXAMPLES=0`） |
| D7 | **同批并发约束**：`docs/ops/ascii-message-baseline.txt` 与 #3089 / #3090 / #3092 共享；若这些单并发执行，必须 rebase 后再跑 `--update-baseline` 与 R4（R4 只对本批 11 键计删，不因他人改动而漂移） | Architect；基线是全局单文件，并发写会产生冲突 |
| D8 | **selector 告警登记**：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` 与 `WARN:CHECK_CAP dropped=...`（`enum-validation` / `silent-error-check` / `db-migration-check` 等）本单不适用——无枚举/DB 迁移/前端改动；已显式登记，不静默忽略 | plan-lint 口径 + Architect |

### 11. Out of Scope

- 同文件 admin/staff 分支（`api.go` 17 行 / 18 次；`public.go` 已无其它 ASCII 文案）：父单 #2778 冻结，不在本单。
- **public 家族其它文件的顾客可直连残留**：`backend/handlers/settings.go`（`GetPublicSetting`）、`backend/handlers/site.go`（`GetNearbySites` / `GetSiteDetail`）、`backend/handlers/technician_profile.go`（`PublicList` / `PublicGet`），共 9 处 / 8 个唯一串 — 已拆出 **#3092（P2-B4）**，Parent #2778。
- 非 public 家族（`/api/user/*` = #3089、`/api/orders/*` = #3090）：不在本单。
- 不改 `docs/spec/api/api.md`（public 段无逐字 `message` 示例；R5 记录该事实），因此本计划无 `## Core Update`。
- 不改前端 `errorMessages.js`（D3）；不新增 i18n 键。
- 不跑全量 `go test ./...` / `npm run smoke`（批次门禁由 Gate-Board #2450 承担）。
- 父单 #2778 的 `## Holdon dependencies` 块仍写着旧子任务（#2797/#2798/#2799，均已 done），**未包含 #3089/#3090/#3091/#3092** → 存在被自动 `restore` 后提前验收的风险。该标签/停放修复属 `metadata_defect`（Owner 动作），本单不改父单标签，只在分析结论中报告（见 §13 观察项）。

### 12. Files（变更文件清单）

- `backend/handlers/public.go`（8 处文案中文化）
- `backend/handlers/api.go`（`HandleUpload` 内 8 处文案中文化 + 2 处 `log.Printf`）
- `backend/handlers/public_messages_3091_test.go`（新增：8 个子用例 + 旧 ASCII 串负例）
- `scripts/verify-3091.sh`（新增：`r1`–`r5` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/ops/ascii-message-baseline.txt`（`--update-baseline` 重写：本批 11 键删除、零新增）
- `docs/evidence/3091/plan.md`（本计划存档）
- `docs/evidence/3091/R1-scan.txt`
- `docs/evidence/3091/R2-tests.txt`
- `docs/evidence/3091/R3-build.txt`
- `docs/evidence/3091/R4-baseline.txt`
- `docs/evidence/3091/R5-doc-parity.txt`
- `docs/evidence/3091/evidence.json`
- `docs/evidence/3091/changed-files.txt`
- `docs/evidence/3091/work-summary.md`
- `docs/evidence/3091/pre-ready-3091.json`

### 13. 观察项（不在本单执行）

- **#2778 holdon 元数据**：父单 `## Holdon dependencies` 的 `deps` 仍是已完成的 #2797/#2798/#2799，缺 #3089/#3090/#3091/#3092。建议 Owner 执行 `bash scripts/holdon.sh hold 2778 --self-block --require-done --deps "3089,3090,3091,3092" --reason "P2 重启批次未完成"`，否则父单可能在子任务未完成时被自动恢复。
- 前缀 `/api/upload` 无 `/user/` 段（#2075 迁组），本单按注册表引用；任何文档/计划把上传端点写成带 `/user/` 段的路径（`/api/user/upload`）都会被 `api-endpoint-check.sh` 判 `UNKNOWN_ENDPOINT`。

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3091.sh r1` / `r2` / `r3` / `r4` / `r5`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3091 --summary-file docs/evidence/3091/work-summary.md --changed-files docs/evidence/3091/changed-files.txt --evidence-file docs/evidence/3091/evidence.json --report docs/evidence/3091/pre-ready-3091.json`
- 全量：`go build ./...` + 编译冒烟在本单执行；全量 `go test ./...` 由 Gate-Board #2450 波次承担。

### Workload

- Size: M
- Basis: 2 个产品源文件（16 处文案 + 2 行日志）+ 1 个新增测试（8 子用例）+ 1 个证据 runner（5 模式）+ 基线重写；无 migration、无 API 契约变更、无前端改动、无跨仓依赖；证据 5 行（含 1 次真实测试库回归与 1 次编译冒烟）。
- Confidence: high（逐行文案映射已按 `grep -n` 固定；扫描器/平价闸/端点检查三条静态路径均可本地复现；8 个子用例均为既有 handler 的可达分支）

*Model: DeepSeek V4.1 Flash 1017*

