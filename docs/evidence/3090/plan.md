## Accepted Plan (Rev 1)

Issue: #3090 — [Sub-task of #2778] P2-B2 顾客可见英文 message：orders 家族
Checks-Index: v1

> **Architect 裁定摘要（只读核对：`origin/develop` @ `9bc62c133`）**
>
> 1. **Issue 正文的候选计数已过期，必须先重算再定范围**：正文写 `order.go`（53）、`order_terminate.go`（5）、`transit_order.go`（5），这是**P2-1 #2797 清理前**的快照。本机用权威扫描器（`scripts/scan-ascii-messages.sh`）实测当前 `develop`：`order.go` **3 unique / 22 occ**、`order_terminate.go` **2 unique / 2 occ**、`transit_order.go` **0 unique / 0 occ**（#2797 已收口 66 条）。因此本单不是「重做 P2-1」，而是**顾客可达分支上剩余的 L1 键收尾**。
> 2. **范围口径 = 路由级顾客可达性**（Issue 步骤 1「先按 `backend/main.go` 的路由筛出顾客可达的 message；staff-only 路由不动」）：只有注册在 `userOptionalAuth`（`backend/main.go:779-782`，`OptionalIAMInterceptor`）的订单族 handler 属本单；`authRequired` 组（`IAMInterceptor`，顾客 `tid` 为空即 40104，见 `AGENTS.md` §数据隔离）的分支一律不改。
> 3. **`transit_order.go` 已清零，不动**：其 5 条已在 #2797 译为中文（现 `请填写物流单号` / `已确认收货` 等），且路由 `GET /api/transit-orders` 与 `POST /api/transit-orders/:id/ship` 等（`backend/main.go:709-712`）挂在 `authRequired`（staff）。基线里残留的 `transit_order.go → tracking number required` 是 #2797 只删自身行留下的**历史 stale 行**，不在本单处理（见 D5）。
> 4. **`order_terminate.go` 属 staff 路由，不改**：`TerminateOrder` 仅注册于 `userRequired := authRequired.Group("")`（`backend/main.go:619`、`624`），非 `userOptionalAuth`；两端 `ordersApi.terminate()` 包装器**无任何页面调用点**（`frontend-pc/src/services/api.js:456`、`frontend-mobile/src/services/api.js:601` 仅定义）。按正文「staff-only 路由不动」排除，残留 2 键继续冻结。
> 5. **L1 映射键的处理（本单核心决策）**：剩余 3 个键（`order not found` / `order_id is required` / `instrument not found`）都是 `frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js` 的 L1 键。本单**只把顾客可达 emitter 的文案改成中文，两端映射表一字不改**（D1），且新中文文案**逐字等于对应 L1 中文值**（`未找到订单` / `缺少订单信息` / `未找到乐器`），因此顾客可见文本**零变化**（中文走 L2 `human_message` 直通），映射键仍被批外 emitter 使用（`warehouse.go`、`appeal.go`、`user_settlement.go`、`instrument.go`、`repair.go` 等），删除会反向造成那些端点英文外溢——**禁止删键**。
> 6. **被翻转的既有断言只有 2 行**：`backend/handlers/bind_migration_2881_test.go:451`（ORDER_PAY）/`:456`（ORDER_RETURN）的 `eofMessage: "order not found"` → `未找到订单`；`:461`（ORDER_STAFF_CANCEL，staff-only）**保持不变**。HTTP 状态 / 业务 `code` 断言全部不动（§2）。
> 7. **基线同步采用 scoped 编辑，不跑全仓 `--update-baseline`**：在修后树上跑 `--update-baseline` 会删除 **38** 个键行（本单 1 行 + 37 条与本单无关的历史 stale 键，含 `invalid request` / `invalid request body`），而 #2827 已关闭的 `scripts/verify-2827.sh r4` 断言 `EXEMPT_ROWS_PRESENT=9` 依赖这两键在基线中存在；同族先例 #2797 亦选择「只删自身行」。本单因此只删/改**本单 3 行**（D4），并以 `BASELINE_UNRELATED_ROWS_CHANGED=0` 反向钉死。

### 0. 现状判定（逐条，只读核对 `origin/develop` @ `9bc62c133`）

**A. 路由归属（唯一权威 = `backend/main.go` 注册行）**

| handler | 注册（方法 路径） | 组 / 中间件 | 顾客可达 | 判定 |
|---|---|---|---|---|
| `GetOrder` | `GET /api/orders/:id`（`main.go:809`） | `userOptionalAuth`（`OptionalIAMInterceptor`） | 是 | 本单改 |
| `GetOrderLogs` | `GET /api/orders/:id/logs`（`main.go:810`） | `userOptionalAuth` | 是 | 本单改 |
| `ReturnOrder` | `POST /api/orders/:id/return`（`main.go:816`） | `userOptionalAuth` | 是 | 本单改 |
| `CancelOrderByCustomer` | `POST /api/orders/:id/cancel-by-user`（`main.go:818`） | `userOptionalAuth` | 是 | 本单改 |
| `GetOrderByInstrumentSN` | `GET /api/orders/by-instrument-sn`（`main.go:819`） | `userOptionalAuth` | 是 | 本单改 |
| `PayOrder` | `POST /api/orders/:id/pay`（`main.go:828`） | `userOptionalAuth` | 是 | 本单改 |
| `PickupOrder` | `POST /api/orders/:id/pickup`（`main.go:495`） | `authRequired` + `RequireCusPerm("order:update")` | 否（staff） | 不动 |
| `CancelOrder` | `POST /api/orders/:id/cancel`（`main.go:496`） | `authRequired` + `RequireCusPerm("order:cancel")` | 否（staff） | 不动 |
| `StaffCancelOrder` | `POST /api/warehouse/orders/:id/staff-cancel`（`main.go:771`） | `authRequired` | 否（staff） | 不动 |
| `AdminUpdateOrder` | `PUT /api/orders/:id/admin-update`（`main.go:474`） | `authRequired` + `RequireDebugMode()` | 否（debug） | 不动 |
| `TerminateOrder` | `PUT /api/orders/:id/terminate`（`main.go:624`） | `userRequired`（= `authRequired.Group("")`，`main.go:619`） | 否（staff） | 不动（`order_terminate.go`） |

**B. ASCII 站点清单（扫描口径 = `scripts/scan-ascii-messages.sh`：`"message": "<literal>"` 且整串不含 CJK）**

| 文件 | unique | occ | 其中顾客可达 | 其中 staff/非顾客 |
|---|---:|---:|---:|---:|
| `backend/handlers/order.go` | 3 | 22 | **15**（本单改） | 7（保持） |
| `backend/handlers/order_terminate.go` | 2 | 2 | 0 | 2（保持） |
| `backend/handlers/transit_order.go` | 0 | 0 | 0 | 0（#2797 已收口） |
| **合计** | — | **24** | **15** | **9** |

顾客可达的 15 个站点（函数 ↔ 文案 ↔ 次数）：`GetOrder`（`order_id is required` 1、`order not found` 1）、`PayOrder`（各 1）、`ReturnOrder`（各 1）、`CancelOrderByCustomer`（各 1）、`GetOrderByInstrumentSN`（`instrument not found` 2）、`GetOrderLogs`（`order_id is required` 1、`order not found` 4）。
保持不变的 7 个站点：`PickupOrder`（2）、`CancelOrder`（2）、`StaffCancelOrder`（2）、`AdminUpdateOrder`（1）。

**C. 目标文案（逐字等于两端 L1 中文值，保证顾客可见文本零变化）**

| 旧（ASCII） | 新（中文） | L1 值来源 |
|---|---|---|
| `order not found` | `未找到订单` | `frontend-pc/src/services/errorMessages.js:60`、`frontend-mobile/src/services/errorMessages.js:57` |
| `order_id is required` | `缺少订单信息` | `frontend-pc/src/services/errorMessages.js:61`、`frontend-mobile/src/services/errorMessages.js:58` |
| `instrument not found` | `未找到乐器` | `frontend-pc/src/services/errorMessages.js:58`、`frontend-mobile/src/services/errorMessages.js:55` |

**D. 基线现状**：`docs/ops/ascii-message-baseline.txt` 中本单相关 5 行 —— `order.go` 4 行（`instrument not found` 2、`invalid request` 1[已 stale]、`order not found` 12、`order_id is required` 8）、`order_terminate.go` 2 行。`scan --check` 当前 `NEW=0`、`REMOVED=37`（37 = #2797/#3013 等只删自身行留下的历史 stale 键，与本单无关）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 路由唯一权威 | `backend/main.go`；组构造 `userOptionalAuth`（`:779-782`）/`authRequired`（`:300-304`）/`userRequired`（`:619`）逐行核对，见 §0.A |
| 文案扫描唯一权威 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline`），根 = `backend/handlers` + `backend/middleware`（排除 `*_test.go`），CJK 判定 `U+4E00..U+9FFF`；本单实测 `CURRENT_TOTAL=1017`、`CURRENT_ROWS=723`、`BASELINE_ROWS=760`、`NEW=0`、`NEW_EXPR=0` |
| 差异核对（Input Truth vs Issue 正文） | 正文计数（53/5/5）与实测（22/2/0）不一致 → 以实测为准（§0.B），并在计划中登记漂移原因（正文取的是 #2797 清理前快照） |
| L1 映射真值 | 两端 `ERROR_MESSAGE_MAP` 的 3 个键值逐字读取（§0.C）；本单不改映射表 |
| 断言基线 | `backend/handlers/bind_migration_2881_test.go` 的 5 个 optional-body 用例（`bind2881OptionalCases`）是唯一断言这 3 条文案的既有测试（全仓 `grep -rn "order not found" backend --include='*_test.go'` = 3 行，均在该文件） |
| 不重跑的既有证据 | `scripts/verify-2881.sh` 只断言 `OPT_EOF_DEFAULT=5` 与坏 JSON 中文，不断言 `order not found` 字面量；`scripts/verify-2827.sh` 的 12 个批内文件不含 `order.go` |
| 损坏输入拒绝 | ① 若 `--check` 出现 `NEW>0` → 本单把英文"搬"到了别处（如漏改转写进 `data`），R1 判 FAIL；② 若 baseline 出现 `backend/handlers/order.go` 以外文件的变更 → R4 的 `BASELINE_UNRELATED_ROWS_CHANGED` 非 0 判 FAIL；③ 若某条文案的翻译与 L1 中文值不一致 → R4 的 `L1_VALUES_MATCH_LITERALS` 非 0 判 FAIL |
| 工具盲区 | ① 扫描器只匹配**字面量**形态，表达式形态（`"message": err.Error()`）由 `docs/ops/ascii-message-expr-baseline.txt` 单独冻结（`order.go:810/828` 的 `verr.Error()`/`err.Error()` 属该族存量，#2866 范围，本单不动）；② 扫描器不做「函数 → 路由」归属，故 §0.A 由人工逐行核对 `main.go` 并在 R1 用「批外站点数保持 7」反向钉死 |
| 轻/重边界 | analyze/review 只读（`gh`/`git`/`grep`/扫描器/`plan-lint`）；`go build`/`go test` 属 work 阶段，经 `scripts/heavy-run.sh`（host 锁）执行 |
| checks 选择器输出 | `bash scripts/select-checks.sh --tags "status:todo,debt,backend" --files "backend/handlers/order.go backend/handlers/order_terminate.go backend/handlers/bind_migration_2881_test.go docs/ops/ascii-message-baseline.txt" --list` → `prompts/checks/light-heavy.md`、`prompts/checks/verification-matrix.md`、`prompts/checks/plan-completeness.md` + `WARN:CHECK_UNKNOWN_TAG status:todo` / `debt` / `backend`（非任务特征标签）；`evidence.json` 的 `checks_applied` 必须恰好记录这三个模块 basename（P21 校验非空且含 baseline 三件） |

### 2. 语义变更：被翻转 / 保持的既有断言

**翻转（仅 2 行，HTTP 状态与 `code` 断言不变）**

| # | 断言（文件:行 / 用例） | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `backend/handlers/bind_migration_2881_test.go:451`（`ORDER_PAY`，`TestBindMigration2881_OptionalBody`） | `eofMessage: "order not found"` | `eofMessage: "未找到订单"` | `PayOrder` 是 `userOptionalAuth` 顾客支付入口，文案随本单中文化；`eofStatus=404`/`eofCode=40400` 保持不变 |
| F2 | `backend/handlers/bind_migration_2881_test.go:456`（`ORDER_RETURN`，同上） | `eofMessage: "order not found"` | `eofMessage: "未找到订单"` | `ReturnOrder` 同为顾客入口 |

**保持（必须在 evidence 中反向证明未变）**

| # | 断言 | 保持值 | 理由 |
|---|---|---|---|
| K1 | `bind_migration_2881_test.go:461`（`ORDER_STAFF_CANCEL`） | `eofMessage: "order not found"` | `StaffCancelOrder` 注册在 `authRequired`（`main.go:771`），staff-only，本单不改（D2） |
| K2 | 全部 `eofStatus` / `eofCode` 断言 | 原值 | 只改 `message` 字面量（D3） |
| K3 | 两端 `ERROR_MESSAGE_MAP` 的 3 个键及中文值 | 原值 | 键仍被批外 emitter 使用；删键会让那些端点的英文外溢（D1） |
| K4 | `docs/ops/ascii-message-baseline.txt` 中非 `order.go` 的行 | 原值 | scoped 编辑（D5） |

### 3. 变更点（逐项，含验证方式）

- **B1 顾客可达分支文案中文化（`backend/handlers/order.go`）**：把 §0.B 的 15 个站点按 §0.C 映射改为中文；`code` / HTTP 状态 / 分支顺序 / 判定条件 / `data` 字段零改动。验证：R1（`AFTER_ORDER_*` + `NEW_ASCII=0`）、R2（`NON_MESSAGE_LINES_CHANGED=0`）。
- **B2 翻转断言（`backend/handlers/bind_migration_2881_test.go`）**：按 §2 F1/F2 改 2 行 `eofMessage`；K1/K2 不动。验证：R3（`GO_TEST_EXIT=0`、`OPTIONAL_BODY_SUBTESTS=5`、`FLIPPED_E2E_ROWS=2`、`STAFF_ROW_ENGLISH=1`）。
- **B3 基线同步（`docs/ops/ascii-message-baseline.txt`）**：删除 `backend/handlers/order.go → instrument not found → 2` 行；把 `order.go → order not found` 计数 12 → 4、`order.go → order_id is required` 计数 8 → 3；其余行零改动。验证：R4（`BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、行内计数）。
- **B4 证据执行器（`scripts/verify-3090.sh`）**：`source scripts/verify-lib.sh`，`r1..r4` 子命令各产出一份 artifact（首行 `verify_lib_provenance 3090`、末行由 `verify_lib_finish 3090` 对账输出）；重命令（`go build` / `go test`）经 `scripts/heavy-run.sh`。验证：R1–R4 的 command 列。
- **B5 证据落盘**：`docs/evidence/3090/{R1-scan,R2-diff,R3-tests-build,R4-baseline-map}.txt`、`evidence.json`、`work-summary.md`、`changed-files.txt`、`pre-ready-3090.json`。验证：R1–R4 + P12/P13。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 顾客可达分支 ASCII 清零、staff 分支保持 | `backend/handlers/order.go`、`scripts/verify-3090.sh` | `bash scripts/verify-3090.sh r1` | 修后 HEAD（`origin/develop` 差分）+ 已提交基线 | 后端 | 修前 `order.go` 3 unique / 22 occ → 修后 2 unique / 7 occ；`instrument not found` 归零；批外 7 站点原样保留；`order_terminate.go` 2 键不变；`transit_order.go` 0；扫描器 `--check` 的 `NEW_ASCII=0` | R1 |
| R2 契约不变：只改 `message` 字面量 | `backend/handlers/order.go`、`scripts/verify-3090.sh` | `bash scripts/verify-3090.sh r2` | 修后 fix commit 的 union diff（产品文件） | 后端 | 产品文件变更数 = 1；变更行全部含 `"message":`（30 行 = 15 删 + 15 增）；非 message 变更行 = 0（`code`/HTTP/分支零改动） | R2 |
| R3 编译 + 定向回归（含 2 条翻转断言） | `backend/handlers/order.go`、`backend/handlers/bind_migration_2881_test.go`、`scripts/verify-3090.sh` | `bash scripts/verify-3090.sh r3` | 修后干净工作树 + 真实测试库 | 后端（handlers） | 构建退出 0；全包编译冒烟退出 0；§3 B4 列出的定向用例全部 PASS、0 FAIL、optional-body 5 个子用例全过 | R3 |
| R4 基线 scoped 变更 + L1 映射不动点 | `docs/ops/ascii-message-baseline.txt`、`scripts/verify-3090.sh` | `bash scripts/verify-3090.sh r4` | 修后基线 vs 修前基线（`fix^`） | 仓库 | 基线新增键 0、删除键 1（`order.go→instrument not found`）、`order.go` 余 2 行且计数 4 / 3；非 `order.go` 行零改动；两端 L1 表 3 键仍在且中文值与新字面量逐字相等 | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修前树 = `git show <first-fix>^:backend/handlers/order.go`；修后 = 工作树同名文件 | `bash scripts/verify-3090.sh r1` | `docs/evidence/3090/R1-scan.txt` | provenance 首行；`BEFORE_ORDER_UNIQUE=3`、`BEFORE_ORDER_OCC=22`、`AFTER_ORDER_UNIQUE=2`、`AFTER_ORDER_OCC=7`、`AFTER_ORDER_NOT_FOUND=4`、`AFTER_ORDER_ID_REQUIRED=3`、`AFTER_ORDER_INSTRUMENT_NOT_FOUND=0`、`OUT_OF_SCOPE_SITES=7`、`ORDER_TERMINATE_UNIQUE=2`、`TRANSIT_ORDER_UNIQUE=0`、`NEW_ASCII=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | 仍有顾客可达 ASCII 站点 → `AFTER_ORDER_OCC` 大于 7；顺手改 staff 分支 → `OUT_OF_SCOPE_SITES` 小于 7 或 `AFTER_ORDER_NOT_FOUND` 小于 4；把英文挪到 `data`/变量形态 → `NEW_ASCII` 大于 0；未跑扫描 → `SCAN_CHECK_EXIT` 非 0 |
| R2 | 本单全部 `(feat|fix)(issue-3090)` 非 merge commit 对 `backend/handlers/order.go` 的 union diff | `bash scripts/verify-3090.sh r2` | `docs/evidence/3090/R2-diff.txt` | `PRODUCT_FILES_CHANGED=1`、`MESSAGE_LINES_CHANGED=30`、`NON_MESSAGE_LINES_CHANGED=0`；末行 `RESULT: PASS` | 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 0；误改 `order_terminate.go` → `PRODUCT_FILES_CHANGED` 为 2；只改一半 → `MESSAGE_LINES_CHANGED` 不等于 30 |
| R3 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达硬失败，禁 skip）+ §2 F1/F2 | `bash scripts/verify-3090.sh r3` | `docs/evidence/3090/R3-tests-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`TEST_FAIL_LINES=0`、`OPTIONAL_BODY_SUBTESTS=5`、`FLIPPED_E2E_ROWS=2`、`STAFF_ROW_ENGLISH=1`；末行 `RESULT: PASS` | 未翻转断言（用例仍期望英文）→ `GO_TEST_EXIT` 非 0 / `TEST_FAIL_LINES` 大于 0；把 staff 行也翻成中文 → staff 行判据归零（不再是 1）；编译失败 → `BUILD_EXIT` 非 0；零用例执行 → `OPTIONAL_BODY_SUBTESTS` 小于 5 |
| R4 | 修前基线 `git show <first-fix>^:docs/ops/ascii-message-baseline.txt` + 两端 `ERROR_MESSAGE_MAP` | `bash scripts/verify-3090.sh r4` | `docs/evidence/3090/R4-baseline-map.txt` | `BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_ORDER_ROWS=2`、`BASELINE_ORDER_NOT_FOUND=4`、`BASELINE_ORDER_ID_REQUIRED=3`、`L1_KEYS_PC=3`、`L1_KEYS_MOBILE=3`、`L1_VALUES_MATCH_LITERALS=3`；末行 `RESULT: PASS` | 基线新增行 / 顺带刷新历史 stale 行 → `BASELINE_ADDED_KEYS` 非 0 或 `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删掉 L1 键 → `L1_KEYS_*` 小于 3；中文文案与 L1 值不一致（如写成「订单不存在」）→ `L1_VALUES_MATCH_LITERALS` 小于 3 |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance`）。
- **title/section order**：provenance → 本合同 token 行 → `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）。
- **ID set**：R1 = 12 token；R2 = 3；R3 = 7；R4 = 9；不得增删。
- **language**：token 名全大写英文，取值整数（`0`/`1`/计数）。
- **derived values**：`BEFORE_*` 由 `fix^` 单文件计数派生；`AFTER_*` 由权威扫描器在当前树上的 per-(file,message) 行派生；`OUT_OF_SCOPE_SITES` 由「文件内 ASCII 站点 − 已在 §0.C 映射的站点」派生；`FLIPPED_E2E_ROWS` / `STAFF_ROW_ENGLISH` 由测试源逐行派生；禁止手填。
- **negative**：见 G0 各行 negative 列；`negative_result` 必须写入 `docs/evidence/3090/evidence.json`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3090.sh r1` | `docs/evidence/3090/R1-scan.txt` | exit 0；首行 provenance；含 `BEFORE_ORDER_UNIQUE=3`、`BEFORE_ORDER_OCC=22`、`AFTER_ORDER_UNIQUE=2`、`AFTER_ORDER_OCC=7`、`AFTER_ORDER_NOT_FOUND=4`、`AFTER_ORDER_ID_REQUIRED=3`、`AFTER_ORDER_INSTRUMENT_NOT_FOUND=0`、`OUT_OF_SCOPE_SITES=7`、`ORDER_TERMINATE_UNIQUE=2`、`TRANSIT_ORDER_UNIQUE=0`、`NEW_ASCII=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | PASS（12 token 全为期望值） | 任一顾客可达站点未译 → `AFTER_ORDER_OCC` 大于 7；改到 staff 分支 → `OUT_OF_SCOPE_SITES` 小于 7；新增英文或其他形态泄漏 → `NEW_ASCII` 大于 0 | dev |
| R2 | `bash scripts/verify-3090.sh r2` | `docs/evidence/3090/R2-diff.txt` | exit 0；首行 provenance；含 `PRODUCT_FILES_CHANGED=1`、`MESSAGE_LINES_CHANGED=30`、`NON_MESSAGE_LINES_CHANGED=0`；末行 `RESULT: PASS` | PASS（3 token 全为期望值） | 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 0；多改一个产品文件 → `PRODUCT_FILES_CHANGED` 为 2；漏改站点 → `MESSAGE_LINES_CHANGED` 不等于 30 | dev |
| R3 | `bash scripts/verify-3090.sh r3` | `docs/evidence/3090/R3-tests-build.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`TEST_FAIL_LINES=0`、`OPTIONAL_BODY_SUBTESTS=5`、`FLIPPED_E2E_ROWS=2`、`STAFF_ROW_ENGLISH=1`；末行 `RESULT: PASS` | PASS（7 token 全为期望值） | 翻转断言未同步 → `GO_TEST_EXIT` 非 0 且 `TEST_FAIL_LINES` 大于 0；staff 行被翻成中文 → `STAFF_ROW_ENGLISH` 归零；编译失败 → `BUILD_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3090.sh r4` | `docs/evidence/3090/R4-baseline-map.txt` | exit 0；首行 provenance；含 `BASELINE_ADDED_KEYS=0`、`BASELINE_REMOVED_KEYS=1`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_ORDER_ROWS=2`、`BASELINE_ORDER_NOT_FOUND=4`、`BASELINE_ORDER_ID_REQUIRED=3`、`L1_KEYS_PC=3`、`L1_KEYS_MOBILE=3`、`L1_VALUES_MATCH_LITERALS=3`；末行 `RESULT: PASS` | PASS（9 token 全为期望值） | 全仓刷新基线 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_*` 小于 3；文案与 L1 值不一致 → `L1_VALUES_MATCH_LITERALS` 小于 3 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3090/R1-scan.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3090/R2-diff.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3090/R3-tests-build.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3090/R4-baseline-map.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 顾客可达 emitter 中文化、两端 `ERROR_MESSAGE_MAP` 一字不改；新中文文案逐字等于 L1 中文值（顾客可见文本零变化） | Architect | 本计划接受即锁定 | 删/改映射键会让 `warehouse.go`、`appeal.go`、`user_settlement.go`、`instrument.go`、`repair.go` 等批外 emitter 的英文重新外溢到顾客；改文案措辞会让 `L1_VALUES_MATCH_LITERALS` 非 3 → R4 判红 |
| D2 范围 = `userOptionalAuth` 顾客分支；`authRequired`/`userRequired`（staff/debug）分支不动（§0.A 的 7 个站点 + `order_terminate.go` 2 键） | Architect | 本计划接受即锁定 | 扩围会让 `OUT_OF_SCOPE_SITES` 与 `ORDER_TERMINATE_UNIQUE` 非期望值，并违反 Issue 正文「staff-only 路由不动」 |
| D3 只改 `"message"` 字符串字面量：`code`、HTTP 状态、分支顺序、判定条件、`data` 字段、日志零改动 | Architect | 本计划接受即锁定 | 改码会让 R2 `NON_MESSAGE_LINES_CHANGED` 大于 0、前端 `code_map` 与用例漂移 |
| D4 基线按本单 3 行 scoped 编辑（删 1 行 + 改 2 行计数），不跑全仓 `--update-baseline` | Architect | 本计划接受即锁定 | 全仓刷新会删 38 条历史 stale 键（含 `invalid request` / `invalid request body`），使已关闭 #2827 的 `verify-2827.sh r4`（`EXEMPT_ROWS_PRESENT=9`）重跑变红；同族先例 #2797 亦用 scoped 删除。若 Owner 要求全仓清理，须另立 Issue 并同步更新 #2827 的合同 |
| D5 `transit_order.go` 不动：已 0 命中，且路由 `GET /api/transit-orders`、`POST /api/transit-orders/:id/receive` 挂在 `authRequired`（staff） | Architect | 本计划接受即锁定 | 改它等于越界改 staff 文案；其基线 stale 行（`tracking number required`）属历史遗留，不在本单 |
| D6 `order_terminate.go` 不动：路由 `PUT /api/orders/:id/terminate` 在 `userRequired`（`authRequired` 组），且两端 `ordersApi.terminate()` 无页面调用点 | Architect | 本计划接受即锁定 | 纳入会让 D2 的 staff-only 边界失效（正文明确排除） |
| D7 全量 `go test ./...` 不在本单行级执行（#2651）：行级只跑定向用例 + 编译冒烟，全量由 Gate-Board #2450 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D8 `cheap` 口径：本单不新增 i18n 键、不改 `resolveErrorMessage` 层序、不改扫描器/基线语义（验收工具不动） | Architect | 本计划接受即锁定 | 同批改验收工具（`scripts/scan-ascii-messages.sh`、`docs/ops/ascii-message-baseline.txt` 语义）会构成「改规则适配实现」，审计 REJECT |

## Out of Scope

- **staff-only / debug 订单分支**：`PickupOrder`、`CancelOrder`、`StaffCancelOrder`、`AdminUpdateOrder`（7 个 ASCII 站点），以及 `order_terminate.go` 全部 2 个键（D2/D6）。
- **`transit_order.go`**：0 命中且 staff 路由（D5）；其历史 stale 基线行不清理。
- **其余 handler 文件**：`warehouse.go`、`appeal.go`、`user_settlement.go`、`instrument.go`、`repair.go`、`instrument_media.go`、`api.go` 等仍在 emitter 同名 ASCII 键——属其它批次/冻结清单，本单不改，也不删 L1 键（D1）。
- **表达式形态上游原文直出**：`order.go:810`（`verr.Error()`）、`:828`（`err.Error()`）属 `docs/ops/ascii-message-expr-baseline.txt` 冻结族（#2866），本单只处理字面量形态。
- **前端 `ERROR_MESSAGE_MAP` / `resolveErrorMessage` / 层序**：零改动（D1/D8）。
- **全仓基线刷新**（`--update-baseline`）：不做，理由见 D4。
- **全量 `go test ./...` 与 `npm` 构建**：由 Gate-Board #2450 波次承担（D7）。

## Dependencies

- #2797

## Core Update

无（`docs/spec/api/api.md` §1.3 已规定「403/404 业务分支 `message` 必须中文、401 鉴权族豁免」，本单是该口径的执行；`docs/ops/ascii-message-scope.md` 的 P2 全集/冻结清单仍成立，本单不新增文件、不改该文档）。

### Files

- `backend/handlers/order.go`
- `backend/handlers/bind_migration_2881_test.go`
- `docs/ops/ascii-message-baseline.txt`
- `scripts/verify-3090.sh`
- `docs/evidence/3090/plan.md`
- `docs/evidence/3090/R1-scan.txt`
- `docs/evidence/3090/R2-diff.txt`
- `docs/evidence/3090/R3-tests-build.txt`
- `docs/evidence/3090/R4-baseline-map.txt`
- `docs/evidence/3090/evidence.json`
- `docs/evidence/3090/work-summary.md`
- `docs/evidence/3090/changed-files.txt`
- `docs/evidence/3090/pre-ready-3090.json`

### Workload

- Size: M
- Basis: 1 个产品文件（15 个 `message` 站点）+ 1 个测试文件（2 行翻转断言）+ 1 份基线（删 1 行、改 2 行）+ 1 个证据执行器 + 4 条证据行；无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（扫描器计数可逐条复现；路由归属已逐行核对 `backend/main.go`；唯一断言英文文案的测试已定位到 3 行）
- 备注：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `debt` / `backend`（状态与领域标签非任务特征标签，未映射 checks 模块，已按内联最小步骤执行）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3090.sh r1 r2 r3 r4`（一次产出 4 份 artifact，并由 `verify_lib_finish 3090` 逐行对账）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3090 --summary-file docs/evidence/3090/work-summary.md --changed-files docs/evidence/3090/changed-files.txt --evidence-file docs/evidence/3090/evidence.json --report docs/evidence/3090/pre-ready-3090.json`
- 全量：`go test ./...` 由 Gate-Board #2450 波次承担（本单不改前端、不改 DB/API 契约）。
- 部署侧：无（只改后端文案字面量、测试期望、基线与仓库证据；不触碰预生产/生产数据）。

*Model: DeepSeek V4.1 Flash 1017*

