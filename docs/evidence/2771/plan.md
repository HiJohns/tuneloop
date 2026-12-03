## Accepted Plan — #2771 用户可见英文文案收敛：3 个端点 + 同族邻居 + 403 权限族 + 新增「不得新增 ASCII」闸

### 0. 结论与范围

**3 处点名缺陷（已逐行定位）**

| 端点 | 现状 | 位置 |
|------|------|------|
| `POST /api/discount-codes/apply` | `404 / 40400` + `"discount code not found"` | `backend/handlers/discount.go:151` |
| `POST /api/instruments/batch-import` | `400 / 40001` + `"session_id is required"` | `backend/handlers/instrument_batch_import.go:440` |
| `POST /api/admin/roles`（及同类 sys_perm 门控） | `403 / 40303` + `"insufficient system permission"` | `backend/middleware/permissions.go:146,180`（同族 `:213` `insufficient customer permission` → 40305） |

**同族邻居（同文件/同文案族，Issue 期望「Check the Neighbors」）**

- `discount.go:130`：`500` 直接返回 `err.Error()`（#2497/#2560 禁止，原始 DB 错误外溢）。
- `instrument_batch_import.go`：另有 11 个唯一 ASCII 文案（`PreviewBatchImport` / `UploadBatchMedia` / `ExecuteBatchImport` 三端点共用族），其中 3 处拼接 `err.Error()`（`File upload failed: ` / `Failed to parse CSV: ` / `Failed to read ZIP: `）。
- `backend/bindmsg/bindmsg.go`：`session_id` 的全局称呼是「支付会话」（语义错位）→ 需要端点作用域覆盖（#2608 D6 的既有机制）。

**403 权限族归属（Issue 期望 3 的答复）**：**归本单**——`RequireSysPerm` / `RequireSysPermOrRole` / `RequireCusPerm` / `RequireAnyCusPerm` 的 40303/40305 文案改为中文；`iam.go` 的 **401 鉴权族**（`account_inactive` / `token_revoked` 等前端 L1 映射键）**不属本单**（见 Out of Scope）。

**新增防线**：`scripts/scan-ascii-messages.sh` + `docs/ops/ascii-message-baseline.txt`（新增纯 ASCII `"message"` 字面量 → 判红），使本类缺陷不能靠「改完就算」复发。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已实测） |
|----|----------------|
| 存量规模 | `backend/handlers` + `backend/middleware`（不含 `_test.go`）纯 ASCII `"message"` 字面量：**1491 处 / 1066 个唯一 `(file, message)` / 97 文件**（统计口径：`"message": "…"` 且整串无 CJK） |
| 本单覆盖 | 4 个文件（`discount.go` 1 处、`instrument_batch_import.go` 12 唯一、`permissions.go` 2 唯一、`bindmsg.go` 1 条作用域）；存量其余 **不清理**（→ #2778 决策批处理） |
| 既有标准 | `docs/spec/api/api.md` §1.3：400 族服务校验必须中文（#2639）、5xx 禁拼 `err.Error()`（#2560）、绑定失败走 `bindmsg`（#2603）；**403/404 未明确** → 本单补一条口径（Core Update） |
| 前端映射 | 三处被测英文串在前端 `ERROR_MESSAGE_MAP` / `ERROR_CODE_MAP` 中**均无对应键**（`grep` 0 命中）→ 改中文不会破坏 L1 映射；`resolveErrorMessage` 的 L2 会把中文原样透传 |
| 测试影响 | 无既有测试断言这三个英文串（`grep -rn` 仅命中 IAM 上游 `insufficient permissions`，与本次不同串） |
| bindmsg 机制 | `MessageScoped(scope, err)` + `bindFieldLabelsScoped`（`backend/bindmsg/bindmsg.go:236`，现有唯一作用域 `membership_benefits`） |
| 可测性 | 绑定失败可用 `bind_error_2605_test.go` 同款驱动（真实 gin handler + `bindmsg` + `[A-Za-z]` 计数）；403 族用 `gin.New()+middleware` 直接构造上下文 |
| 豁免口径（D3） | 文案允许的技术标识：`.csv` / `.zip` / `CSV` / `ZIP` / `SN` / `URL` / 邮箱 / 数字；断言规则 = 「含 CJK」且「ASCII 段 ⊆ 豁免集」 |
| 输入损坏拒绝 | 扫描器遇到不可读文件/非法基线 → exit 2（不静默当 0）；`--self-test` 夹具必须被判红，否则整体 FAIL |
| 重命令 | `go build ./...` / `go test` 经 `scripts/heavy-run.sh`（#2651）；`gofmt -l`、扫描器为秒级 |

### 2. 语义变更：被翻转的既有断言 / 行为

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `discount.go:151` | `40400 / discount code not found` | `40400 / 优惠码不存在，请检查后重新输入` | 用户可行动中文；code/HTTP 不变 |
| `discount.go:130` | `500 / err.Error()` | `500 / 查询优惠码使用记录失败，请稍后重试`（原始错误只进日志） | #2560：5xx 禁拼 `err.Error()` |
| `instrument_batch_import.go`（12 唯一） | 全英文（3 处拼 `err.Error()`） | 固定中文；绑定失败走 `bindmsg.MessageScoped("instrument_batch_import", err)` → `参数不合法：导入会话不能为空` | #2603/#2639/#2560 |
| `permissions.go`（40303/40305，4 处） | `insufficient system/customer permission` | `当前账号无权执行此操作` | Issue 期望 3：403 族归本单 |
| `bindmsg.bindFieldLabelsScoped` | 无 `instrument_batch_import` 作用域（`session_id` → 「支付会话」） | 新增作用域 `{"session_id": "导入会话"}` | #2608 D6：同名字段不同语义必须走作用域覆盖 |
| 断言口径（新增） | 无「4xx/5xx message 不含 ASCII」断言 | ① 端点级：含 CJK 且 ASCII ⊆ 豁免集；② 类级：基线内不得新增纯 ASCII 字面量 | Issue 期望 2 |

**合计翻转既有测试断言：0 处**（无测试固化了这三个英文串）；**行为变更**：5 类 message 文案（HTTP/code 全不变）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §1.3（错误文案总则段后） | 只规定 400 族（#2639）与 5xx（#2560）、绑定失败（#2603），**未覆盖 403/404 与机器码豁免** | 新增一段「403/404 业务分支文案」：用户可见业务错误（无权限 / 资源不存在 / 业务前置不满足）`message` 必须为中文可行动文案，`code`/HTTP 不变；明确**豁免**：① IAM 401 鉴权族机器码（`account_inactive` / `token_revoked` / `invalid token …`，由前端 `ERROR_MESSAGE_MAP` 映射）保持英文；② 技术标识可含 ASCII（`.csv` / `.zip` / `SN` / `URL` / 邮箱）；③ 内部诊断不入 `message`（已有 #2560） | Issue 期望 3 要求明确 403 权限族归属；且「403/404 是否必须中文」当前无权威口径，必须补 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 `backend/handlers/discount.go`

- `:151` → `{"code": 40400, "message": "优惠码不存在，请检查后重新输入"}`（HTTP 404 不变）。
- `:130` → 打印 `log.Printf("[DiscountCode] list usages failed: %v", err)`，响应 `{"code": 50000, "message": "查询优惠码使用记录失败，请稍后重试"}`。
- 同函数中文文案（已停用/次数上限/已过期/策略停用/未生效）保持不动。
- **验证**：R1。

### 3.2 `backend/handlers/instrument_batch_import.go` + `backend/bindmsg/bindmsg.go`

- 绑定失败：`c.ShouldBindJSON` 分支改为 `bindmsg.MessageScoped("instrument_batch_import", err)`（code 保持 `40001`）。
- 其余 11 个唯一文案改为固定中文（保留 HTTP/code）：
  `Tenant ID is required`→「当前账号缺少商户上下文，请重新登录」；
  `File upload failed: …`→「文件上传失败，请重试」（原始错误只进日志）；
  `Only CSV files (.csv) are supported`→「仅支持逗号分隔（.csv）文件」；
  `Failed to parse CSV: …`→「解析 CSV 文件失败，请检查格式后重试」（日志留原始错误）；
  `CSV file is empty or has no data rows`→「CSV 文件为空或没有数据行」；
  `Invalid or expired session`→「导入会话不存在或已失效，请重新上传文件」；
  `Only ZIP files are supported` / `Only ZIP files (.zip) are supported`→「仅支持压缩包（.zip）文件」；
  `Failed to read ZIP: …`→「读取压缩包失败，请检查文件后重试」（日志留原始错误）；
  `Session expired, please re-upload`→「导入会话已过期（超过 30 分钟），请重新上传文件」；
  `ZIP parsing errors`→「压缩包内容解析失败，请检查后重试」。
- `bindmsg`：`bindFieldLabelsScoped` 增加 `"instrument_batch_import": {"session_id": "导入会话"}`（`session_id` 全局称呼「支付会话」不动）。
- **验证**：R2。

### 3.3 `backend/middleware/permissions.go`

- `RequireSysPerm` / `RequireSysPermOrRole`（40303，2 处）与 `RequireCusPerm` / `RequireAnyCusPerm`（40305，2 处）→ `"message": "当前账号无权执行此操作"`（HTTP 403 / code 不变）。
- `sys_perm==0` / `bit<0` / `cus_perm==0` 的放行分支**不动**（兼容语义）。
- **验证**：R3。

### 3.4 端点级断言（新测试）

- `backend/handlers/error_copy_2771_test.go`
  - `TestErrorCopy2771_Discount`：未知优惠码 → 404/40400 + 中文；`discount_code_usages` 查询失败（用非法上下文或 mock）→ 500/50000 + 固定中文，且响应不含原始错误串。
  - `TestErrorCopy2771_BatchImport`：缺 `session_id`（语法错误体/缺字段）→ 400/40001 + `参数不合法：导入会话不能为空`；未知 session → 400/40002 + 中文；过期 session → 400/40003 + 中文；上传非 CSV → 400/40003 + 中文；上传非 ZIP → 400/40003 + 中文；空 CSV → 400/40005 + 中文。
  - 公共断言：`containsCJK(msg)` 且 `asciiLeaks(msg, allowlist)==0`；code/HTTP 精确等于旧值（**断言用例逐条对照 §0 表格**）。
- `backend/middleware/error_copy_2771_test.go`
  - `TestErrorCopy2771_Permission`：`sysPerm` 缺位 → 403/40303 + 中文；`RequireCusPerm` 缺位 → 403/40305 + 中文；`RequireSysPermOrRole` 角色不匹配 → 403/40303 + 中文；`RequireAnyCusPerm` 全缺 → 403/40305 + 中文；负例：`sys_perm==0` 仍放行（兼容语义未变）。
- **验证**：R1/R2/R3。

### 3.5 类级闸 `scripts/scan-ascii-messages.sh`

```
bash scripts/scan-ascii-messages.sh --check            # 对比基线，新增纯 ASCII 字面量 → exit 1
bash scripts/scan-ascii-messages.sh --update-baseline  # 原子写基线（幂等）
bash scripts/scan-ascii-messages.sh --self-test        # 夹具：含新增 ASCII 的样本必须判红、干净样本必须放行
bash scripts/scan-ascii-messages.sh --report           # 仅统计（CURRENT_TOTAL / NEW / REMOVED）
```

- 扫描范围：`backend/handlers/*.go` + `backend/middleware/*.go`（排除 `_test.go`）。
- 基线格式：`file<TAB>message<TAB>count`（排序稳定）；头部注释记录采集口径与日期。
- `--check`：`NEW>0` → exit 1 并打印 `NEW_ASCII: <file> | <message>`；基线缺失/非法 → exit 2。
- **验证**：R4。

### 3.6 文档

- `docs/spec/api/api.md` §1.3 增补（见 Core Update）。
- **验证**：R6。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 优惠码端点文案（404 + 500） | `backend/handlers/discount.go` | `bash scripts/verify-2771.sh r1` | 未知码 / usages 查询失败 | 后端 | `DISC_404_HTTP=404`、`DISC_404_CODE=40400`、`DISC_404_MSG=优惠码不存在，请检查后重新输入`、`DISC_500_CODE=50000`、`DISC_500_RAW_LEAK=0`、`DISC_ASCII_LEAK=0` | R1 |
| R2 批量导入端点族文案（400 全分支） | `backend/handlers/instrument_batch_import.go`、`backend/bindmsg/bindmsg.go` | `bash scripts/verify-2771.sh r2` | 缺 session_id / 未知 session / 过期 session / 非 CSV / 非 ZIP / 空 CSV | 后端 | `BATCH_MISSING_CODE=40001`、`BATCH_MISSING_MSG=参数不合法：导入会话不能为空`、`BATCH_UNKNOWN_CODE=40002`、`BATCH_EXPIRED_CODE=40003`、`BATCH_CSV_CODE=40003`、`BATCH_ZIP_CODE=40003`、`BATCH_EMPTY_CODE=40005`、`BATCH_ASCII_LEAK=0`、`BATCH_RAW_LEAK=0` | R2 |
| R3 403 权限族文案（40303 / 40305） | `backend/middleware/permissions.go` | `bash scripts/verify-2771.sh r3` | sys_perm 缺位 / cus_perm 缺位 / 角色不匹配 / 全缺 / `sys_perm=0` | 后端 | `SYS_PERM_HTTP=403`、`SYS_PERM_CODE=40303`、`SYS_PERM_MSG=当前账号无权执行此操作`、`CUS_PERM_CODE=40305`、`CUS_PERM_MSG=当前账号无权执行此操作`、`PERM_ASCII_LEAK=0`、`COMPAT_PASS_THROUGH=1` | R3 |
| R4 类级闸（不新增 ASCII） | `scripts/scan-ascii-messages.sh`、`docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-2771.sh r4` | 修后工作树 + 夹具 | bash | `NEW_ASCII=0`、`BASELINE_ROWS>0`、`SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`UPDATE_IDEMPOTENT=1`、`REMOVED>=15`（本单修掉的条目） | R4 |
| R5 编译 / gofmt / 编译冒烟 | `backend/handlers/discount.go`、`backend/handlers/instrument_batch_import.go`、`backend/middleware/permissions.go`、`backend/bindmsg/bindmsg.go`、两个新测试 | `bash scripts/verify-2771.sh r5` | 修后工作树（重命令经 `scripts/heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | R5 |
| R6 403/404 文案口径文档化 | `docs/spec/api/api.md` | `bash scripts/verify-2771.sh r6` | 修后文档 | 文档 | `API_403_404_RULE=1`、`API_AUTH_MACHINE_CODE_EXEMPT=1`、`API_TECH_TOKEN_EXEMPT=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 未知码 `{"code":"NOPE-2771"}`；`discount_code_usages` 查询失败用 mock DB 错误注入 | `ApplyDiscountCode` / `ListDiscountCodeUsages`（真实 gin handler） | `docs/evidence/2771/R1-discount-copy.txt` | 首行 provenance；6 项 token 全为期望值；404 文案逐字相等 | 文案仍为英文（`DISC_ASCII_LEAK` 非 0）；500 仍含 `pq:`/`sqlstate`/原始串（`DISC_500_RAW_LEAK` 非 0）→ FAIL |
| R2 | 语法错误体（`{"probe":"\x17"}`）、缺字段体、未知 session、过期 session（`CreatedAt` 回拨 31 分钟）、`Content-Type` 非 CSV/ZIP 的上传、空 CSV | `ExecuteBatchImport` / `PreviewBatchImport` / `UploadBatchMedia` | `docs/evidence/2771/R2-batch-copy.txt` | 9 项 token 全为期望值；绑定失败逐字 `参数不合法：导入会话不能为空`；HTTP/code 与修前一致 | 仍返回 `session_id is required`（`BATCH_ASCII_LEAK` 非 0）；文案含 `error`/`failed` 原始拼接（`BATCH_RAW_LEAK` 非 0）；code 被改（如 40001→40002）→ FAIL |
| R3 | `sysPerm` 位图缺目标位、`cusPerm` 缺位、`RequireSysPermOrRole` 传不匹配角色、`RequireAnyCusPerm` 全缺、`sysPerm=0` | `RequireSysPerm` / `RequireSysPermOrRole` / `RequireCusPerm` / `RequireAnyCusPerm` | `docs/evidence/2771/R3-perm-copy.txt` | 7 项 token 全为期望值；403 文案逐字相等；`sys_perm=0` 仍 `200` | 文案仍英文、code 变化、`sys_perm=0` 被拒（兼容性回归）→ FAIL |
| R4 | 修后源码（97 文件）+ 基线文件 + 自测夹具（`NEW_ASCII` 一条 / 干净一条） | `scripts/scan-ascii-messages.sh` | `docs/evidence/2771/R4-ascii-gate.txt` | `NEW_ASCII=0`、`BASELINE_ROWS>0`、`SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`UPDATE_IDEMPOTENT=1`、`REMOVED>=15` | 新增一条 ASCII 未判红（`NEW_ASCII` 非 0 而 exit 0）、自测夹具没被检出（`SELF_TEST_DETECTED` 不为 1）、基线非法被当 0 → FAIL |
| R5 | 修后工作树（4 个生产文件 + 2 个测试） | `bash scripts/verify-2771.sh r5` | `docs/evidence/2771/R5-build.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败 / gofmt 有差异 / 编译冒烟非 0 → FAIL |
| R6 | 修后 `docs/spec/api/api.md` §1.3 | `bash scripts/verify-2771.sh r6` | `docs/evidence/2771/R6-docs.txt` | 3 个文档 token 为 1；段落位于 §1.3 内（前置标题断言） | 文档未写 403/404 口径或未列豁免 → FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2771)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R1/R2/R3 段序固定（`*_HTTP` → `*_CODE` → `*_MSG` → `*_LEAK`）；R4 段序 `NEW/BASELINE/SELF/UPDATE/REMOVED`。
- **row count**：R2 的 token 行数 = 9；R3 = 7。
- **ID set**：R1/R2/R3 的 code 与 §0 表格逐条相等（HTTP/code 不变是本单约束）。
- **language**：token 名全大写英文；被断言文案必须含 CJK；ASCII 只允许 §D3 豁免集。
- **derived values**：`REMOVED` 由基线差计算，不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `discount code not found` 直出 | 未知优惠码 | 手写英文短句，未走统一文案口径 | 既有测试只断言 code/HTTP | `rebate-config`/`promo-plans` 族 | handler 文案 | 修前 `DISC_ASCII_LEAK` 为 1 → 修后 0 | R1 + 类级闸 |
| `session_id is required` | 语法错误体 | 绑定失败未走 `bindmsg`（#2603） | 该端点无绑定失败用例 | 同文件 11 处 | handler + bindmsg 作用域 | `BATCH_MISSING_MSG` 逐字断言 | R2 |
| 403 `insufficient system permission` | 缺 sys_perm 位 | 中间件文案未中文化，且 #2639 未覆盖 403/404 | 中间件无文案断言 | `RequireCusPerm`/`RequireAnyCusPerm`/`RequireSysPermOrRole` | middleware | R3 四入口全覆盖 | R3 + 文档口径 |
| 5xx/400 拼 `err.Error()` | CSV/ZIP/上传失败 | #2560 只扫了部分文件 | 无「message 不含原始错误」断言 | `discount.go:130`、batch-import 3 处 | handler | `*_RAW_LEAK=0` | R1/R2 |
| 同名字段 `session_id` 语义错位 | 批量导入用 `session_id` | 全局称呼是「支付会话」 | 无 | 后续复用同名者 | `bindmsg` 作用域 | 断言「导入会话」 | R2 + #2608 D6 |
| 文案回归无闸 | 未来新端点 | 无类级扫描 | 无 | 全量 1491 处 | 脚本 + 基线 | `NEW_ASCII=0` | R4 |
| 403/404 口径缺失 | 复审时各说各话 | 文档只覆盖 400/5xx | 无 | 所有 403/404 | 文档 | `API_403_404_RULE=1` | R6 |
| 中文改造破坏前端映射 | 改英文键 | 未核对 `ERROR_MESSAGE_MAP` | 无 | 三处文案 | 前置核对 | 前端 `grep` 0 命中（§1） | §1 记录 |
| 401 鉴权族被误改 | 扩大范围 | 与 403 族混为一谈 | 无 | `iam.go` | Out of Scope + D2 | 不改（`iam.go` 未触碰） | D2 锁定 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 403 权限族归本单（`permissions.go` 4 处）；401 鉴权族（`iam.go`）不属本单 | Architect | 本计划接受即锁定 | 若把 401 族一起改，需同步前端 `ERROR_MESSAGE_MAP` 键，风险与范围越界 → 另立 Issue |
| D2 400/403/404 业务文案统一「当前账号无权执行此操作」/「…请检查后重新输入」等中文；**code 与 HTTP 状态一律不变** | Architect | 本计划接受即锁定 | 改 code 会破坏前端码表与既有断言（红线） |
| D3 豁免集 = `.csv` / `.zip` / `CSV` / `ZIP` / `SN` / `URL` / 邮箱 / 数字；断言规则 =「含 CJK」且「ASCII 段 ⊆ 豁免集」 | Architect | 本计划接受即锁定 | 若严格禁止一切 ASCII，文件格式名无法表达（会出现「仅支持逗号分隔文件」这类失真文案） |
| D4 类级闸采用**基线**语义（存量 1066 条冻结，仅禁止新增），存量清理归 #2778 决策 | Architect + Owner | 本计划接受即锁定（#2778 已登记） | 若要求本单清零，工作量从 M 变 L 且需跨 ~97 文件 → 回 Architect 拆分 |
| D5 绑定失败文案必须经 `bindmsg.MessageScoped`，`session_id` 在批量导入作用域下称「导入会话」 | Architect | 本计划接受即锁定 | 自拼文案会违反 #2603 单一出口，且无法复用称呼表 |
| D6 5xx/400 不再拼接 `err.Error()`；原始错误只进日志 | Architect | 本计划接受即锁定 | 违反 #2560，且会把 `pq:`/`sqlstate` 泄漏给用户 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单在本地跑定向测试 + 编译冒烟 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2771 --summary-file tmp/pre-ready-2771-summary.md --changed-files tmp/pre-ready-2771-changed.txt --evidence-file docs/evidence/2771/evidence.json --report docs/evidence/2771/pre-ready-2771.json`
- 行级验证：`bash scripts/verify-2771.sh r1 r2 r3 r4 r5 r6`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单本地跑 `go build ./...` + 定向测试 + 编译冒烟。
- 部署侧：合入后预生产用 `curl` 复验三处端点（`discount-codes/apply` 未知码、`batch-import` 错误体、`admin/roles` 无权限）文案为中文（AI 无预生产账号，归部署侧回评）。

## Out of Scope

- **存量 1066 条纯 ASCII message 的批量清理**：归 **#2778**（`status:analysis`，Owner 决定 P1/P2/P3）；本单只冻结基线并禁止新增。
- `backend/middleware/iam.go` 的 401 鉴权族机器码（`account_inactive` / `token_revoked` / `invalid token …`）：与前端 `ERROR_MESSAGE_MAP` 键绑定，改动需双端同步 → 另立（见 D1）。
- `backend/services/**` 的 ASCII message（不直接回给用户）。
- 前端 `ERROR_MESSAGE_MAP` 的死键清理（三处被测串本就无键）。
- `RequireRole` / 其它中间件的 `access denied` 文案：属 #2778 批次范围（本单只覆盖 `permissions.go` 的 40303/40305）。
- OpenAPI/机器可读错误码表。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2771.sh r1` | `docs/evidence/2771/R1-discount-copy.txt` | exit 0 且含 `DISC_404_HTTP=404`、`DISC_404_CODE=40400`、`DISC_404_MSG=优惠码不存在，请检查后重新输入`、`DISC_500_CODE=50000`、`DISC_500_RAW_LEAK=0`、`DISC_ASCII_LEAK=0` | PASS（6 项 token 全为期望值） | 文案仍英文、500 含原始错误、code 变化 → FAIL | dev |
| R2 | `bash scripts/verify-2771.sh r2` | `docs/evidence/2771/R2-batch-copy.txt` | exit 0 且含 `BATCH_MISSING_CODE=40001`、`BATCH_MISSING_MSG=参数不合法：导入会话不能为空`、`BATCH_UNKNOWN_CODE=40002`、`BATCH_EXPIRED_CODE=40003`、`BATCH_CSV_CODE=40003`、`BATCH_ZIP_CODE=40003`、`BATCH_EMPTY_CODE=40005`、`BATCH_ASCII_LEAK=0`、`BATCH_RAW_LEAK=0` | PASS（9 项 token 全为期望值） | 任一分支仍英文/拼原始错误/code 变化 → FAIL | dev |
| R3 | `bash scripts/verify-2771.sh r3` | `docs/evidence/2771/R3-perm-copy.txt` | exit 0 且含 `SYS_PERM_HTTP=403`、`SYS_PERM_CODE=40303`、`SYS_PERM_MSG=当前账号无权执行此操作`、`CUS_PERM_CODE=40305`、`CUS_PERM_MSG=当前账号无权执行此操作`、`PERM_ASCII_LEAK=0`、`COMPAT_PASS_THROUGH=1` | PASS（7 项 token 全为期望值） | 403 文案仍英文、code 变化、`sys_perm=0` 被拒 → FAIL | dev |
| R4 | `bash scripts/verify-2771.sh r4` | `docs/evidence/2771/R4-ascii-gate.txt` | exit 0 且含 `NEW_ASCII=0`、`BASELINE_ROWS>0`、`SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`UPDATE_IDEMPOTENT=1`、`REMOVED>=15` | PASS（6 项 token 全为期望值） | 新增 ASCII 未判红、自测夹具未检出、基线非法当 0 → FAIL | dev |
| R5 | `bash scripts/verify-2771.sh r5` | `docs/evidence/2771/R5-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（3 项 token 全为期望值） | 编译失败/gofmt 有差异/编译冒烟非 0 → FAIL | dev |
| R6 | `bash scripts/verify-2771.sh r6` | `docs/evidence/2771/R6-docs.txt` | exit 0 且含 `API_403_404_RULE=1`、`API_AUTH_MACHINE_CODE_EXEMPT=1`、`API_TECH_TOKEN_EXEMPT=1` | PASS（3 项 token 全为期望值） | 文档未写 403/404 口径或未列豁免 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/discount.go`
- `backend/handlers/instrument_batch_import.go`
- `backend/middleware/permissions.go`
- `backend/bindmsg/bindmsg.go`
- `backend/handlers/error_copy_2771_test.go`
- `backend/middleware/error_copy_2771_test.go`
- `scripts/scan-ascii-messages.sh`
- `scripts/verify-2771.sh`
- `docs/ops/ascii-message-baseline.txt`
- `docs/spec/api/api.md`
- `docs/evidence/2771/plan.md`
- `docs/evidence/2771/R1-discount-copy.txt`
- `docs/evidence/2771/R2-batch-copy.txt`
- `docs/evidence/2771/R3-perm-copy.txt`
- `docs/evidence/2771/R4-ascii-gate.txt`
- `docs/evidence/2771/R5-build.txt`
- `docs/evidence/2771/R6-docs.txt`
- `docs/evidence/2771/evidence.json`
- `docs/evidence/2771/pre-ready-2771.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向测试（真实 handler + 错误注入） |
| R2 | runtime | Go 定向测试（6 个 400 分支） |
| R3 | runtime | Go 定向测试（middleware 4 入口 + 兼容放行） |
| R4 | runtime | 扫描器 `--check` / `--self-test` / `--update-baseline` |
| R5 | runtime | `go build` / gofmt / 编译冒烟 |
| R6 | static | 文档口径 token |

### Workload

- Size: M
- Basis: 4 个生产 Go 文件（1 处 404、1 处 5xx、12+3 处批量导入、4 处权限、1 条 bindmsg 作用域）+ 2 个新测试文件 + 1 个扫描器 + 1 个基线 + 1 份核心文档 + 6 份证据产物 + evidence.json；无 migration、无 API 契约变更（code/HTTP 不变）
- Confidence: high（三处缺陷逐行定位；前端无映射依赖；`bindmsg` 作用域机制已有先例；基线口径与 #2497 同构）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2771/R1-discount-copy.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2771/R2-batch-copy.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2771/R3-perm-copy.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2771/R4-ascii-gate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2771/R5-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2771/R6-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

