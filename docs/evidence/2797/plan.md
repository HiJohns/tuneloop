## Accepted Plan — #2797 P2-1 订单/支付/租赁 英文 message 中文收口（79 行 / 66 可翻译）（Rev.3）

### 0. 结论与范围

父单 #2778（Owner 决策 P2）只清理**顾客可直连**的 `/api/user/*`、`/api/orders/*`、`/api/public/*` 三前缀端点族；本单是其中一批。

**本批范围（扫描口径 = `scripts/scan-ascii-messages.sh`，`--report` 可直接复现）**

| 文件 | unique message | 出现次数 |
|---|---|---|
| `backend/handlers/order.go` | 28 | 53 |
| `backend/handlers/order_terminate.go` | 5 | 5 |
| `backend/handlers/transit_order.go` | 5 | 5 |
| `backend/handlers/user_rental.go` | 18 | 24 |
| `backend/handlers/payment_calculate.go` | 2 | 2 |
| `backend/handlers/wechatpay_prepay.go` | 16 | 26 |
| `backend/handlers/wechatpay_callback.go` | 5 | 6 |
| **合计** | **79** | **121** |

路由族：订单 / 租赁 / 支付 / 微信支付族（路由以 `backend/main.go` 注册为准）。

**本单做四件事**

- **文案中文化**：把上表文件里**非豁免**的纯 ASCII `"message"` 改成中文可行动文案（点名原因，不点名 JSON 字段名——字段名属 API 词汇，用户词汇归 `backend/bindmsg` 的 `FieldLabel`）。可翻译量 = **66 个 `(file,message)` 行 / 79 次出现 / 65 个唯一字符串**（口径见下）。
- **不动契约**：HTTP 状态、业务 `code`、分支顺序、判定条件、日志全部不动（只改字符串字面量与必要的测试期望）。
- **基线同步**：改完执行 `bash scripts/scan-ascii-messages.sh --update-baseline`，把 `docs/ops/ascii-message-baseline.txt` 的**删除行**（即已翻译的条目）一并提交；禁止只改代码不改基线。
- **断言对齐**：对既有测试里断言英文原文的用例（**1 处**：`backend/handlers/user_rental_test.go:189` 的 `TestCreateRentalOrder` 断言 `success`），同步把期望串改成中文（见 §2），HTTP/code 断言保持。

**明确不做**：不改前端文案映射表；不改 HTTP/code；不动三前缀之外的文件（父单已冻结）；不做 #2827 之外的拆分扩围。

**计数口径（D7：验收按「`(file,message)` 行」，字符串数只用于豁免清单）**

| 口径 | 值 | 推演（`origin/develop` `63b9d3bb7` 实测） |
|---|---|---|
| `BEFORE_UNIQUE`（`(file,message)` 行） | 79 | 逐文件 28/5/5/18/2/16/5（= §0 表）；`docs/ops/ascii-message-baseline.txt` 在这 7 个文件上的行数合计 = 79（无陈旧行） |
| `BEFORE_OCC`（出现次数） | 121 | 逐文件 53/5/5/24/2/26/6 |
| `EXEMPT_UNIQUE`（§2 豁免**字符串**） | 12 | §2 L1 清单 12 条 |
| `EXEMPT_ROWS`（豁免**行**） | 13 | `order not found` 同时出现在 `order.go` 与 `order_terminate.go` → 12 个字符串占 13 行 |
| `EXEMPT_OCC`（豁免次数） | 42 | 同上按出现次数计 |
| 可翻译行 | 66 | 79 − 13 |
| 可翻译次数 | 79 | 121 − 42 |
| 可翻译唯一字符串 | 65 | 66 行中 `failed to update deposit tier` 在 `order.go` 与 `wechatpay_prepay.go` 各一行 |
| 修后残留 | 13 行 / 42 次 | **只剩** §2 的 12 个 L1 键 |

**Rev.2 修订（消费 #2797 Escalation Packet，2026-12-02T22:39Z）**

| 项 | Rev.1（旧） | Rev.2（本版） | 依据（可复现） |
|---|---|---|---|
| R4 可删除行阈值 | 旧下界 67（算术不可达） | 新下界 66 | 基线在 7 文件上共 79 行、豁免 13 行 → 最多可删 66 行；`>=67` 算术不可达 |
| R4 豁免 token | `EXEMPT_ROWS_PRESENT` 取 12（把字符串数当行数） | `EXEMPT_ROWS_PRESENT` 取 13 + 新增 `EXEMPT_UNIQUE` 取 12 | `order not found` 出现在 2 个文件 → 12 串 = 13 行 |
| R1 残留断言 | 仅有 `AFTER_NON_EXEMPT_*` 为 0 | 追加 `AFTER_UNIQUE`/`AFTER_OCC` 与 `EXEMPT_ROWS`（13 / 42） | 残留必须**等于**豁免集，而不只是「非豁免为 0」 |
| §2 断言翻转 | 列「`invalid type` / `TestPromoOverride_Whitelist_RejectsInvalid`」 | 更正为 **1 处**：`user_rental_test.go:189`（`TestCreateRentalOrder` 断言 `success`） | 该用例打的是 `PUT /api/instruments/:id/promo-overrides`，只有 `StatusBadRequest` 断言，不读 `message` |

> 阈值与口径以本表为准；`scripts/verify-2797.sh` **不得**自行放宽阈值（D7 同族约束）。

**Rev.3 修订（消费 #2797 Escalation Packet，2026-12-03T00:03Z，`root_cause: plan_gap`）**

| 项 | Rev.2（旧） | Rev.3（本版） | 依据（可复现） |
|---|---|---|---|
| `### Files` 范围 | 未登记断言翻转文件 → `pre-ready` P6 `E_SCOPE_FILES` 必失败 | 增列 `backend/handlers/user_rental_test.go`（§2 唯一翻转断言所在文件） | `pre-ready-check.sh` 的 `extract_plan_allowed_paths` 允许集 = `### Files` + 矩阵第 3 列，`*_test.go` 无例外；本单 §2 要求改该文件第 189 行期望串 |
| §2 翻转断言的行号归属 | 写成 `user_rental.go:1412`（该行实为 `BatchCreateOrder` 的返回） | 更正为 `user_rental.go:998`（`CreateOrder`，`POST /api/user/orders`，即 `TestCreateRentalOrder` 打的入口）；并登记同文件 `:1412`（`BatchCreateOrder`，`POST /api/user/orders/batch`）为**同一文案的第二个出现点** | `grep -n '"success"' backend/handlers/user_rental.go` → `998` / `1412`；`user_rental_test.go:128` `TestCreateRentalOrder` 打 `/api/user/orders`（工具路由注册行 `router.POST("/api/user/orders", handler.CreateOrder)`）；批量端点用例（`order_test.go:586` 起、`user_rental_2512_test.go`）只断言 `code`/`status`，不断言 `message` |

> 其余（R1–R4 的 token 与阈值、G0、Evidence Contract、Decision Lock D1–D7、Out of Scope、Gate Scope）与 Rev.2 **完全一致**，不受本次修订影响。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 唯一扫描器 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline` / `--self-test`）；扫描根 `backend/handlers` + `backend/middleware`（排除 `*_test.go`）；口径 `"message": "<literal>"` 且整串不含 CJK（CJK = `U+4E00..U+9FFF`） |
| 本批基线现状 | 未翻译前 `--report` 的 `CURRENT_TOTAL` 含本批 121 次 / 79 个 `(file,message)` 行（逐文件见 §0 表）；`docs/ops/ascii-message-baseline.txt` 在 7 个文件上的行数合计 = 79（无陈旧行，故可删上限 = 79 − 13 = 66） |
| L1 映射豁免口径 | 前端 `frontend-pc/src/services/errorMessages.js` 的 L1 键（PC）与 `frontend-mobile/src/services/errorMessages.js` 同名映射（H5/weapp）会把这些英文机器码翻成中文；改英文会打断两端映射 → **保持英文**（清单见 §2） |
| 禁止扩大判定 | 本单只改 `"message"` 字符串字面量；`data` 里的枚举/标识（`status`、`source`、`reason`）不是用户文案，不改 |
| 重命令 | `go build ./...`、`go test ./handlers` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep`/`sed`/`scan-ascii-messages.sh` 为秒级轻命令 |
| 损坏输入拒绝 | 翻译后 `--check` 仍须 exit 0；若某条文案既未翻译也未进豁免清单 → `AFTER_NON_EXEMPT_UNIQUE` 非 0 → R1 判 FAIL（不允许“漏改当豁免”） |
| 盲区登记 | ① 纯 ASCII 但含技术标识（`SN`/`URL`/`.csv`）的文案仍会被扫描命中 → 逐条判定，技术标识允许保留但整串必须含 CJK；② 跨行 `"message":` 值由既有扫描器口径覆盖（#2771 已登记） |

### 2. 语义变更：被翻转 / 保持的既有断言

**本批断言翻转（1 处，HTTP/code 不变）**

| 文案 | 出现文件 | 断言该文案的既有测试 | 处理 |
|---|---|---|---|
| `success` | `backend/handlers/user_rental.go:998`（`POST /api/user/orders` 的 `CreateOrder` 返回；同文件 `:1412` 的 `BatchCreateOrder` 为**同一文案的第二个出现点**） | `backend/handlers/user_rental_test.go:189` `TestCreateRentalOrder`：`assert.Equal(t, "success", response.Message)`（该用例走 `/api/user/orders` → `CreateOrder`） | 随文案改中文同步更新期望串；`http.StatusCreated` 与 `code=20000` 断言保持。**两处出现点都必须翻译**（扫描口径按 `(file,message)` 行判定，只翻一处则 R1 `AFTER_NON_EXEMPT_UNIQUE` 仍非 0）；批量端点无 `message` 断言，故只有 1 处断言翻转 |

**Rev.1 误列更正（不翻转）**：`invalid type`（`payment_calculate.go:101`）在 Rev.1 被写成 `TestPromoOverride_Whitelist_RejectsInvalid` 的断言依赖——实测该用例打的是 `PUT /api/instruments/:id/promo-overrides`（`UpdateInstrumentPromoOverride`），只断言 `http.StatusBadRequest`，不读 `message`。逐条复核：本批 65 个可翻译字符串在 `backend/**/*_test.go` 中没有其他断言依赖（`integration_test.go:178` 的 `success` 属 `warehouseHandler.UpdateShipping`，不在本批文件内；`iam_integration_test.go` / `*_deferred_*_test.go` 等命中均为 IAM mock 响应体）。

**L1 映射键豁免（保持英文，均在两端映射表中）**

| 文案 | 依据 | 处理 |
|---|---|---|
| `failed to create payment record` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `failed to query pricing config` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `failed to save payment record` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `instrument not found` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `invalid request` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `membership payment requires open_id` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `order id is required` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `order not found` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `order_id is required` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `registration session not found or not pending` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `tracking number required` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |
| `user sync failed` | `frontend-pc/src/services/errorMessages.js` L1 键（移动端同名映射） | 保持英文 |

**其余保持**：所有断言 HTTP 状态与业务 `code` 的用例**零改动**；`docs/spec/api/api.md` 的分支顺序/码表不动。

## 3. 实现要点（逐项，含验证方式）

### 3.1 文案翻译与基线同步

- 逐个文件把非豁免的纯 ASCII `"message"` 改为中文（动词+宾语，点名“哪一项/为什么不能操作”）；同一 `code`/HTTP/分支位置不变。
- 改完运行 `bash scripts/scan-ascii-messages.sh --update-baseline`（原子写基线），`git diff docs/ops/ascii-message-baseline.txt` 只允许**删除**本批已翻译条目（`BASELINE_ADDED_ROWS=0`）。
- **验证**：R1（改前/改后计数）、R4（基线 diff）。

### 3.2 证据执行器 `scripts/verify-2797.sh`

模式 `r1`–`r4`，产物落 `docs/evidence/2797/`，末行 `RESULT: PASS|FAIL`：
- `r1`：按 §0 文件清单统计改前/改后（`BEFORE_UNIQUE/BEFORE_OCC` / `AFTER_UNIQUE/AFTER_OCC` / `AFTER_NON_EXEMPT_*`）与豁免口径（`EXEMPT_UNIQUE=12` / `EXEMPT_ROWS=13` / `EXEMPT_OCC=42`），并跑 `scan-ascii-messages.sh --check`；
- `r2`：`go test ./handlers -run '^(TestCreateRentalOrder|TestGetElectronicContract|TestIntegration_Scenario1_RentalClosedLoop|TestPrepayMembership_AlreadyPaid_40002)$'` 定向回归（含 §2 唯一翻转断言所在用例 `TestCreateRentalOrder`）；
- `r3`：`cd backend && go build ./...` + 全包编译冒烟 `go test ./... -run '^$' -count=1`；
- `r4`：基线 diff 断言（`BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS>=66`、`BASELINE_REMOVED_SCOPE_ONLY=1` 删除行全部属于 7 个批文件、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS_PRESENT=13`、`EXPR_BASELINE_DIFF_ROWS=0`）。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 文案收口（非豁免纯 ASCII 归零 + 残留=豁免集） | `scripts/verify-2797.sh`、`backend/handlers/order.go` | `bash scripts/verify-2797.sh r1` | 修后 HEAD + 已提交基线与代码 | 后端 | `BATCH_FILES=7`、`BEFORE_UNIQUE=79`、`BEFORE_OCC=121`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS=13`、`EXEMPT_OCC=42`、`AFTER_UNIQUE=13`、`AFTER_OCC=42`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0` | R1 |
| R2 受影响用例回归 + 翻转断言 | `scripts/verify-2797.sh`、`backend/handlers/user_rental.go` | `bash scripts/verify-2797.sh r2` | 修后 HEAD + 真实测试库 | 后端（handlers） | `TESTS_RUN>=4`、`TESTS_PASS>=4`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`；`--- PASS:` 覆盖 `TestCreateRentalOrder` | R2 |
| R3 构建/编译 | `backend/handlers/order.go` | `bash scripts/verify-2797.sh r3` | 修后干净工作树（经 `heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 基线只删不增 + 豁免键保留 | `docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-2797.sh r4` | 修后基线 vs 修前基线 | 仓库 | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS>=66`、`BASELINE_REMOVED_SCOPE_ONLY=1`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS_PRESENT=13`、`EXPR_BASELINE_DIFF_ROWS=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修后 HEAD 的 7 个 handler 文件（§0 清单）+ 已提交基线 | `bash scripts/verify-2797.sh r1`（`scan-ascii-messages.sh --report/--check`） | `docs/evidence/2797/R1-scan.txt` | 首行 provenance；`BATCH_FILES=7`、`BEFORE_UNIQUE=79`、`BEFORE_OCC=121`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS=13`、`EXEMPT_OCC=42`、`AFTER_UNIQUE=13`、`AFTER_OCC=42`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0`；末行 `RESULT: PASS` | 仍有一条非豁免纯 ASCII 文案（`AFTER_NON_EXEMPT_UNIQUE` 非 0）；把未翻译项塞进豁免清单（`EXEMPT_UNIQUE>12` 或 `EXEMPT_ROWS>13`）→ FAIL；残留行数不等于豁免行数（`AFTER_UNIQUE` 不等于 13）→ FAIL |
| R2 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达即硬失败，禁 skip） | `bash scripts/verify-2797.sh r2`（`go test ./handlers` 定向 `-run`） | `docs/evidence/2797/R2-tests.txt` | `TESTS_RUN>=4`、`TESTS_PASS>=4`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`；`--- PASS:` 行覆盖 §2 唯一的翻转用例 `TestCreateRentalOrder` | 零用例执行（`[no tests to run]`）；或 `TestCreateRentalOrder` 仍断言英文旧串而 FAIL → FAIL |
| R3 | 修后干净工作树 | `bash scripts/verify-2797.sh r3` | `docs/evidence/2797/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 构建非 0 / 编译冒烟非 0 → FAIL |
| R4 | 修前基线（`git show <fix>^:docs/ops/ascii-message-baseline.txt`）vs 修后基线 | `bash scripts/verify-2797.sh r4` | `docs/evidence/2797/R4-baseline.txt` | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS>=66`、`BASELINE_REMOVED_SCOPE_ONLY=1`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS_PRESENT=13`、`EXPR_BASELINE_DIFF_ROWS=0` | 基线新增行（说明有文件新出现 ASCII 文案或漏跑 `--update-baseline`）；删除行越界（不属于 7 个批文件）；豁免键被误删 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2797)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`R1` 段序固定 `BEFORE_*` → `AFTER_*` → `SCAN_EXIT`。
- **ID set**：`R1` 的逐文件行必须与 §0 表逐字对应（7 行）。
- **language**：token 名全大写英文；值只允许 `0/1/<整数>/固定枚举`。
- **derived values**：`AFTER_NON_EXEMPT_*` 由扫描器输出减 §2 豁免键得出，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，均以 token 形式固定。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客看到英文技术串 | 命中 4xx/5xx 分支 | handler 直接写英文常量 | 断言只校验 code，不校验文案语言 | 本批 7 文件其余 ASCII 文案 | handler 文案 | `BEFORE_UNIQUE=79` → `AFTER_NON_EXEMPT_UNIQUE=0` | R1 常驻 |
| 文案改了但码/HTTP 被顺手改动 | 改串时误改 `c.JSON` | 无差异断言 | 无码/HTTP 断言 | 同批所有分支 | 只改字符串 | R2 `GO_TEST_EXIT=0` | R2 |
| 只改代码不改基线 → 闸门把已翻译项当“消失”却留下新旧不一致 | 忘记 `--update-baseline` | 基线是独立文件 | 无基线 diff 断言 | 所有批次 | 基线同步 | `BASELINE_REMOVED_ROWS` | R4 |
| L1 映射键被翻译 → 前端映射断链 | 把 `invalid credentials` 等改成中文 | 未识别两端映射键 | 无 L1 清单断言 | 所有 `auth` 族 | 豁免清单（§2） | `EXEMPT_UNIQUE=12` 且每键在 `errorMessages.js` | R1/R4 |
| 断言英文原文的既有用例失败 | 翻译后未同步期望串 | 断言与实现耦合 | 无“翻转清单” | `user_rental_test.go:189`（本批唯一） | 同步期望 | R2 `--- PASS:` 覆盖 `TestCreateRentalOrder` | R2 |
| 验收阈值按「字符串数」计而行数是「(file,message) 行」→ 阈值算术不可达（Rev.1 的 67/12） | 用豁免字符串数推可删行数 | 口径混用（漏算 `order not found` 的双文件行） | 无「行 vs 串」断言 | 所有分批清理单 | 计划口径表 + 执行器双 token | `EXEMPT_UNIQUE=12` 与 `EXEMPT_ROWS=13` 并列、`BASELINE_REMOVED_ROWS>=66` | R1/R4 |
| 批量正则替换误伤 `data` 字段 | 用 sed 全局替换 | 未区分 `message` 与 `data` | 无结构断言 | 全仓 | 逐文件人工改 | R2/R3 | §3.1 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 L1 映射键（§2 清单 12 条）保持英文，不改前端映射表 | Architect | 本计划接受即锁定 | 若 Owner 要求也翻成中文，必须同批改 `frontend-pc` + `frontend-mobile` 两处映射并补两端证据 → 回 Architect 重写 |
| D2 只改 `"message"` 字面量；HTTP 状态、业务 `code`、分支顺序、判定条件零改动 | Architect | 本计划接受即锁定 | 改码会让前端 `code_map` 与用例全部漂移，属合同变更 |
| D3 翻译风格：动词+宾语 + 点名用户可理解的原因；不点名 JSON 字段名（字段称呼唯一出口是 `backend/bindmsg`） | Architect | 本计划接受即锁定 | 点名字段（`order_id 不能为空`）违反 api.md §1.3/§14.4 口径 |
| D4 基线只允许删除本批条目，禁止新增行；`--update-baseline` 必须与代码同批提交 | Architect | 本计划接受即锁定 | 只改一边会让闸门把“消失”记成 `REMOVED` 而实际代码仍英文，或反之 |
| D5 三前缀之外的 handler 文件不动（父单 #2778 冻结），本批外发现的新 ASCII 文案登记但不改 | Architect | 本计划接受即锁定 | 扩围需 Owner 新决策；静默扩张会让本批变成全仓清理 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；行级只跑受影响用例 + 编译冒烟 | Architect + Owner | Gate-Board #2450 必须 OPEN 且 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D7 计数口径：验收按 `(file,message)` **行**计数（`BEFORE_UNIQUE=79` / `EXEMPT_ROWS=13` / 可翻译 66），字符串数（`EXEMPT_UNIQUE=12`）只用于豁免清单；执行器不得放宽阈值 | Architect | 本计划接受即锁定 | 混用会让阈值不可达（Rev.1 的 `67`/`12`），产出「永远 FAIL」的合同 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2797 --summary-file tmp/pre-ready-2797-summary.md --changed-files tmp/pre-ready-2797-changed.txt --evidence-file docs/evidence/2797/evidence.json --report docs/evidence/2797/pre-ready-2797.json`
- 行级验证：`bash scripts/verify-2797.sh r1 r2 r3 r4`
- 部署侧：无（本单只改后端文案与仓库证据；不触碰预生产/生产数据）。

## Out of Scope

- **三前缀之外的 handler 文件**：父单 #2778 已冻结（`Owner 决策：其余保持基线冻结`），扩围需新决策另立 Issue。
- **前端 `frontend-pc/src/services/errorMessages.js` / `frontend-mobile/src/services/errorMessages.js`**：本单不改映射表（D1）。
- **HTTP 状态 / 业务 `code` / 分支顺序 / 判定条件**：零改动（D2）。
- **`401/403` 鉴权族机器码**（`invalid credentials`、`account not active` 等）：属 L1 映射键，保持英文（D1）。
- **本批文件的 `data` 字段枚举值**（`status`/`reason`/`source`）：不是用户文案，不改。
- **新增文案的英文→中文翻译记忆库/工具**：本单手工逐条翻译，不引入工具。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2797.sh r1` | `docs/evidence/2797/R1-scan.txt` | exit 0 且含 `BATCH_FILES=7`、`BEFORE_UNIQUE=79`、`BEFORE_OCC=121`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS=13`、`EXEMPT_OCC=42`、`AFTER_UNIQUE=13`、`AFTER_OCC=42`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0` | PASS（11 项 token 全为期望值） | 仍有非豁免 ASCII 文案；或把未翻译项当豁免（`EXEMPT_UNIQUE>12` / `EXEMPT_ROWS>13`）；或残留行数 ≠ 豁免行数 → FAIL | dev |
| R2 | `bash scripts/verify-2797.sh r2` | `docs/evidence/2797/R2-tests.txt` | exit 0 且含 `TESTS_RUN>=4`、`TESTS_PASS>=4`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`，且 `--- PASS:` 覆盖 §2 翻转用例 `TestCreateRentalOrder` | PASS（4 项 token + 翻转用例覆盖） | 零用例执行；`TestCreateRentalOrder` 仍断言英文旧串而 FAIL → FAIL | dev |
| R3 | `bash scripts/verify-2797.sh r3` | `docs/evidence/2797/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | PASS（2 项 token） | 构建/编译冒烟非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2797.sh r4` | `docs/evidence/2797/R4-baseline.txt` | exit 0 且含 `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS>=66`、`BASELINE_REMOVED_SCOPE_ONLY=1`、`EXEMPT_UNIQUE=12`、`EXEMPT_ROWS_PRESENT=13`、`EXPR_BASELINE_DIFF_ROWS=0` | PASS（6 项 token 全为期望值） | 基线新增行；删除行越界；豁免键被删 → FAIL | dev |


### Files（变更文件清单）

- `backend/handlers/order.go`
- `backend/handlers/order_terminate.go`
- `backend/handlers/transit_order.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/user_rental_test.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/wechatpay_callback.go`
- `docs/ops/ascii-message-baseline.txt`
- `scripts/verify-2797.sh`
- `docs/evidence/2797/plan.md`
- `docs/evidence/2797/R1-scan.txt`
- `docs/evidence/2797/R2-tests.txt`
- `docs/evidence/2797/R3-build.txt`
- `docs/evidence/2797/R4-baseline.txt`


- `docs/evidence/2797/evidence.json`
- `docs/evidence/2797/pre-ready-2797.json`

### Workload

- Size: M
- Basis: 7 个 handler 文件（79 行 / 121 次，其中 66 行需翻译、13 行 L1 豁免）+ 1 个测试文件断言翻转（`user_rental_test.go`，1 行期望串）+ 1 个证据执行器 + 基线删除行 + 4 份证据产物；无 migration、无 API 契约变更
- Confidence: high（扫描器可逐条复现计数；豁免行/断言翻转点均已在本机定位，口径表与 R1/R4 token 一一对应；允许集已含 §2 翻转文件）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2797/R1-scan.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2797/R2-tests.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2797/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2797/R4-baseline.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无（前置清理闸已合入 develop）

Model: DeepSeek V4.1 Flash 1017



