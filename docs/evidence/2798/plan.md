## Accepted Plan — #2798 P2-2 用户自助/注册登录 英文 message 中文收口（90 行 / 82 可翻译）（Rev.2）

### 0. 结论与范围

父单 #2778（Owner 决策 P2）只清理**顾客可直连**的 `/api/user/*`、`/api/orders/*`、`/api/public/*` 三前缀端点族；本单是其中一批。

**本批范围（扫描口径 = `scripts/scan-ascii-messages.sh`，`--report` 可直接复现）**

| 文件 | unique message | 出现次数 |
|---|---|---|
| `backend/handlers/user_address.go` | 8 | 15 |
| `backend/handlers/user_points.go` | 3 | 4 |
| `backend/handlers/referral.go` | 1 | 2 |
| `backend/handlers/user_onboarding.go` | 17 | 39 |
| `backend/handlers/wechat_bind.go` | 12 | 17 |
| `backend/handlers/registration_session.go` | 22 | 24 |
| `backend/handlers/auth.go` | 27 | 30 |
| **合计** | **90** | **131** |

路由族：用户自助 / 注册登录 / 微信绑定族（路由以 `backend/main.go` 注册为准）。

**豁免与可翻译量（Rev.2 修正：按 `(file,message)` **行**计数，不是按字符串计数）**

| 项 | 值 | 推演 |
|---|---|---|
| `BEFORE_UNIQUE` | 90 | 逐文件 8/3/1/17/12/22/27 |
| `BEFORE_OCC` | 131 | 逐文件 15/4/2/39/17/24/30 |
| `EXEMPT_UNIQUE` | 5 | §2 的 5 个 L1 映射键 |
| `EXEMPT_ROWS` | 8 | `user not found` 出现在 4 个文件（4 行）+ 其余 4 键各 1 行 |
| `EXEMPT_OCC` | 19 | 15 + 1 + 1 + 1 + 1 |
| 可翻译 unique | 82 | 90 − 8 |
| 可翻译 occ | 112 | 131 − 19 |
| 修后残留 | 8 行 / 19 次 | 仅剩 §2 豁免键 |

**本单做四件事**

- **文案中文化**：把上表文件里**非豁免**的纯 ASCII `"message"` 改成中文可行动文案（点名原因，不点名 JSON 字段名——字段名属 API 词汇，用户词汇归 `backend/bindmsg` 的 `FieldLabel`）。翻译量 = **82 条 unique / 112 次**。
- **不动契约**：HTTP 状态、业务 `code`、分支顺序、判定条件、日志全部不动（只改字符串字面量）。
- **基线同步**：改完执行 `bash scripts/scan-ascii-messages.sh --update-baseline`，把 `docs/ops/ascii-message-baseline.txt` 的**删除行**（已翻译的 82 行）一并提交；禁止只改代码不改基线。
- **回归护栏**：本批 82 条文案**没有**既有测试断言依赖（§2 复核），R2 因此是回归护栏（HTTP/code 与流程不变），不是「翻转期望串」。

**Rev.2 修订（消费 #2798 needMore / `fixture_mismatch`）**

| 项 | Rev.1 | Rev.2（本版） | 依据（可复现） |
|---|---|---|---|
| 豁免计数口径 | 把 5 个豁免**字符串**当成 5 **行** → `BASELINE_REMOVED_ROWS>=85` 不可达 | 按 `(file,message)` **行**：`EXEMPT_ROWS=8`、`BASELINE_REMOVED_ROWS=82` | `grep -E '^backend/handlers/(user_address|user_points|referral|user_onboarding|wechat_bind|registration_session|auth)[.]go' docs/ops/ascii-message-baseline.txt | wc -l` = 90；其中 `user not found` = 4 行 |
| 可翻译量 | 85 unique | 82 unique / 112 occ | 90 − 8；131 − 19 |
| §2 断言翻转 | 列了 2 条「需翻转」 | 复核为**无需翻转**：两处命中一个是 mock 上游桩串、一个是测试注释 | §2 逐条给出位置与性质 |
| R2 断言 | `TESTS_RUN>=1`、`TESTS_PASS=1` | `TESTS_RUN>=3`、`TESTS_PASS>=3`、`TESTS_FAIL=0` | 3 个具名用例（其中 `TestConfirmBind_MissingParams` 专门守「码/状态不变」） |

不改变的部分：范围（7 个文件）、D1 L1 豁免、D2 只改文案、D4 基线同批提交、D5 不扩围。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 前置闸 | #2771 已 `status:done` 并合入 develop（`scripts/scan-ascii-messages.sh` + 两份基线在位），本单无未满足的前置依赖 |
| 唯一扫描器 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline` / `--self-test`）；扫描根 `backend/handlers` + `backend/middleware`（排除 `*_test.go`）；口径 `"message": "<literal>"` 且整串不含 CJK（CJK = `U+4E00..U+9FFF`） |
| 本批基线现状 | develop @ a37dee7e1 `--report`：`CURRENT_TOTAL=1430`、`CURRENT_ROWS=1029`、`BASELINE_ROWS=1029`、`NEW=0`、`REMOVED=0`；7 个批文件的基线行合计 90 行，与本批 `BEFORE_UNIQUE` 一致 |
| 豁免行分布 | `user not found` 4 行（user_points / referral / user_onboarding / wechat_bind）；`invalid request body`（auth）、`invalid side, must be front or back`（user_onboarding）、`registration session expired, please resubmit`（registration_session）、`registration session not found or not pending`（registration_session）各 1 行 → 合计 8 行 |
| 可翻译量推演 | 90 − 8 = 82 行；131 − 19 = 112 次；`--update-baseline` 后基线 1029 → 947 行，即 `BASELINE_REMOVED_ROWS=82`（**不是 85**） |
| L1 映射豁免口径 | 5 个键在 `frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js` 均有同名映射（行号见 §2）；改英文会断链 → 保持英文 |
| 断言依赖复核 | 82 条文案逐条 `grep -F` 全 `backend/**/*.go`（排除本批 7 个源文件）：唯一非通用命中为 `backend/handlers/bind_merge_2445_test.go:144`（mock IAM 返回体，不是断言）与 `backend/handlers/auth_test.go:508`（注释）→ 无断言需翻转 |
| 禁止扩大判定 | 本单只改 `"message"` 字符串字面量；`data` 里的枚举/标识（`status`、`source`、`reason`）不是用户文案，不改 |
| 重命令 | `go build ./...`、`go test ./handlers` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep`/`sed`/`scan-ascii-messages.sh` 为秒级轻命令 |
| 损坏输入拒绝 | `--check` 必须 exit 0；若某条文案既未翻译也未进豁免清单 → `AFTER_NON_EXEMPT_UNIQUE` 非 0 → R1 判 FAIL（不允许「漏改当豁免」） |
| 盲区登记 | ① 变量/返回值形态 `"message": <var>`（`user_address.go:31/41/43`、`user_onboarding.go:270`）**不在扫描口径**，本单不改，已登记 follow-up #2896；② 纯 ASCII 但含技术标识（`SN`/`URL`/`.csv`）的文案仍会被扫描命中 → 逐条判定，整串必须含 CJK；③ 跨行 `"message":` 值由既有口径覆盖（#2771 已登记） |

### 2. 语义变更：被翻转 / 保持的既有断言

**结论：本批没有「需翻转」的既有断言**（Rev.1 列出的 2 条经复核均非断言，见下表）。

| 文案 | 命中位置 | 命中性质 | 处理 |
|---|---|---|---|
| `invalid or expired merge ticket` | `backend/handlers/bind_merge_2445_test.go:144` | mock IAM `/api/v1/auth/wx-merge-confirm` 的**假上游返回体**；本单 handler 走 `respondIAMFailure` 的中文分支（`wechat_bind.go:361`），不读上游原文 | **不改测试桩**；R2 断言 `TestMigrateMergedAccountLocal_2445` 保持 PASS |
| `code required` | `backend/handlers/auth_test.go:508` | 测试文件**注释**（`TestWxAccounts_Handler` 说明） | **不改**；R2 覆盖注册/登录族用例保持 PASS |

**L1 映射键豁免（保持英文；两端映射行号实证）**

| 文案 | PC 映射 | 移动端映射 |
|---|---|---|
| `invalid request body` | `frontend-pc/src/services/errorMessages.js:79` | `frontend-mobile/src/services/errorMessages.js:76` |
| `invalid side, must be front or back` | `frontend-pc/src/services/errorMessages.js:71` | `frontend-mobile/src/services/errorMessages.js:68` |
| `registration session expired, please resubmit` | `frontend-pc/src/services/errorMessages.js:96` | `frontend-mobile/src/services/errorMessages.js:93` |
| `registration session not found or not pending` | `frontend-pc/src/services/errorMessages.js:95` | `frontend-mobile/src/services/errorMessages.js:92` |
| `user not found` | `frontend-pc/src/services/errorMessages.js:58` | `frontend-mobile/src/services/errorMessages.js:55` |

**其余保持**：所有断言 HTTP 状态与业务 `code` 的用例**零改动**；`docs/spec/api/api.md` 的分支顺序/码表不动。

## 3. 实现要点（逐项，含验证方式）

### 3.1 文案翻译与基线同步

- 逐文件把非豁免的纯 ASCII `"message"`（82 条 / 112 次）改为中文（动词+宾语，点名「哪一项/为什么不能操作」）；同一 `code`/HTTP/分支位置不变。
- 改完运行 `bash scripts/scan-ascii-messages.sh --update-baseline`（原子写基线），`git diff docs/ops/ascii-message-baseline.txt` 只允许**删除**本批 82 行（`BASELINE_ADDED_ROWS=0`）。
- **验证**：R1（改前/改后计数）、R4（基线 diff）。

### 3.2 证据执行器 `scripts/verify-2798.sh`

模式 `r1`–`r4`，产物落 `docs/evidence/2798/`，末行 `RESULT: PASS|FAIL`：
- `r1`：统计 7 个批文件的改前/改后（`BEFORE_*` / `AFTER_*` / `EXEMPT_*`）并跑 `--check`；
- `r2`：`go test ./handlers -run '^(TestMigrateMergedAccountLocal_2445|TestPostRegister_NoPassword_WxBind_FullFlow|TestConfirmBind_MissingParams)$' -count=1`（含「码/状态不变」守卫用例）；
- `r3`：`go build ./...` + 编译冒烟；
- `r4`：基线 diff 断言（只删 82 行不增 + 8 行豁免键仍在 + 表达式基线无 diff）。

### 3.3 盲区（不在本单范围）

变量/返回值形态的英文文案（`user_address.go:31/41/43` 的 `login required` 与 `user sync failed: `+`err.Error()`、`user_onboarding.go:270` 的 `msg := "upload success"`）不在扫描口径内，本单按 D5 不扩围，已登记 follow-up **#2896**（Parent: #2778）。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 文案收口（非豁免纯 ASCII 归零） | `scripts/verify-2798.sh`、`backend/handlers/user_address.go` | `bash scripts/verify-2798.sh r1` | 修后 HEAD + 已提交基线与代码 | 后端 | `BATCH_FILES=7`、`BEFORE_UNIQUE=90`、`BEFORE_OCC=131`、`EXEMPT_UNIQUE=5`、`EXEMPT_ROWS=8`、`AFTER_UNIQUE=8`、`AFTER_OCC=19`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0` | R1 |
| R2 受影响用例回归（码/状态不变） | `scripts/verify-2798.sh`、`backend/handlers/auth.go` | `bash scripts/verify-2798.sh r2` | 修后 HEAD + 真实测试库 | 后端（handlers） | `TESTS_RUN>=3`、`TESTS_PASS>=3`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0` | R2 |
| R3 构建/编译 | `backend/handlers/auth.go` | `bash scripts/verify-2798.sh r3` | 修后干净工作树（经 `heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 基线只删 82 行不增 + 8 行豁免键保留 | `docs/ops/ascii-message-baseline.txt` | `bash scripts/verify-2798.sh r4` | 修后基线 vs 修前基线 | 仓库 | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=82`、`EXEMPT_ROWS_PRESENT=8`、`EXPR_BASELINE_DIFF_ROWS=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修后 HEAD 的 7 个 handler 文件（§0 清单）+ 已提交基线 | `bash scripts/verify-2798.sh r1`（`scan-ascii-messages.sh --report/--check`） | `docs/evidence/2798/R1-scan.txt` | 首行 provenance；`BATCH_FILES=7`、`BEFORE_UNIQUE=90`、`BEFORE_OCC=131`、`EXEMPT_UNIQUE=5`、`EXEMPT_ROWS=8`、`AFTER_UNIQUE=8`、`AFTER_OCC=19`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0`；末行 `RESULT: PASS` | 仍有一条非豁免纯 ASCII 文案（`AFTER_NON_EXEMPT_UNIQUE` 非 0）；把未翻译项塞进豁免清单（`EXEMPT_ROWS` 大于 8）→ FAIL |
| R2 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达即硬失败，禁 skip） | `bash scripts/verify-2798.sh r2`（`go test ./handlers` 定向 `-run`） | `docs/evidence/2798/R2-tests.txt` | `TESTS_RUN>=3`、`TESTS_PASS>=3`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`；`--- PASS:` 行覆盖 §3.2 的 3 个具名用例 | 零用例执行（`[no tests to run]`）；某用例因文案改动导致 `code`/HTTP 断言变化而 FAIL → FAIL |
| R3 | 修后干净工作树 | `bash scripts/verify-2798.sh r3` | `docs/evidence/2798/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 构建非 0 / 编译冒烟非 0 → FAIL |
| R4 | 修前基线（`git show <fix>^:docs/ops/ascii-message-baseline.txt`）vs 修后基线 | `bash scripts/verify-2798.sh r4` | `docs/evidence/2798/R4-baseline.txt` | `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=82`、`EXEMPT_ROWS_PRESENT=8`、`EXPR_BASELINE_DIFF_ROWS=0` | 基线新增行（说明有新出现 ASCII 文案或漏跑 `--update-baseline`）；removed 不等于 82（漏改或多改）；豁免键被误删 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2798)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`R1` 段序固定 `BEFORE_*` → `EXEMPT_*` → `AFTER_*` → `SCAN_EXIT`。
- **ID set**：`R1` 的逐文件行必须与 §0 表逐字对应（7 行）。
- **language**：token 名全大写英文；值只允许 `0/1/<整数>/固定枚举`。
- **derived values**：`AFTER_NON_EXEMPT_*` 由扫描器输出减 §2 豁免清单得出（`EXEMPT_ROWS=8`、`EXEMPT_OCC=19`），不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，均以 token 形式固定。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客看到英文技术串 | 命中 4xx/5xx 分支 | handler 直接写英文常量 | 断言只校验 code，不校验文案语言 | 本批 7 文件其余 ASCII 文案 | handler 文案 | `BEFORE_UNIQUE=90` → `AFTER_NON_EXEMPT_UNIQUE=0` | R1 常驻 |
| 文案改了但码/HTTP 被顺手改动 | 改串时误改 `c.JSON` | 无差异断言 | 无码/HTTP 断言 | 同批所有分支 | 只改字符串 | R2 `GO_TEST_EXIT=0` | R2 |
| 只改代码不改基线 → 闸门把已翻译项当“消失”却留下新旧不一致 | 忘记 `--update-baseline` | 基线是独立文件 | 无基线 diff 断言 | 所有批次 | 基线同步 | `BASELINE_REMOVED_ROWS=82` | R4 |
| 豁免计数用「字符串数」代替「行数」→ 阈值不可达 | `user not found` 在 4 个文件重复 | 未区分 unique string 与 (file,message) 行 | 无「豁免行分布」断言 | 所有跨文件重复文案 | 计划口径 + R1/R4 | `EXEMPT_ROWS=8`、`BASELINE_REMOVED_ROWS=82` | R1/R4 |
| L1 映射键被翻译 → 前端映射断链 | 把 `invalid request body` 等改成中文 | 未识别两端映射键 | 无 L1 清单断言 | 所有 `auth` 族 | 豁免清单（§2） | `EXEMPT_UNIQUE=5` 且每键在两端 `errorMessages.js` | R1/R4 |
| 断言英文原文的既有用例失败 | 翻译后未同步期望串 | 断言与实现耦合 | 无「依赖复核」 | §2 两条命中 | 复核后不改（非断言） | R2 `--- PASS:` 覆盖 3 用例 | R2 |
| 批量正则替换误伤 `data` 字段 | 用 sed 全局替换 | 未区分 `message` 与 `data` | 无结构断言 | 全仓 | 逐文件人工改 | R2/R3 | §3.1 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 L1 映射键（§2 清单 5 条）保持英文，不改前端映射表 | Architect | 本计划接受即锁定 | 若 Owner 要求也翻成中文，必须同批改 `frontend-pc` + `frontend-mobile` 两处映射并补两端证据 → 回 Architect 重写 |
| D2 只改 `"message"` 字面量；HTTP 状态、业务 `code`、分支顺序、判定条件零改动 | Architect | 本计划接受即锁定 | 改码会让前端 `code_map` 与用例全部漂移，属合同变更 |
| D3 翻译风格：动词+宾语 + 点名用户可理解的原因；不点名 JSON 字段名（字段称呼唯一出口是 `backend/bindmsg`） | Architect | 本计划接受即锁定 | 点名字段（`order_id 不能为空`）违反 api.md §1.3/§14.4 口径 |
| D4 基线只允许删除本批 82 行，禁止新增行；`--update-baseline` 必须与代码同批提交 | Architect | 本计划接受即锁定 | 只改一边会让闸门把“消失”记成 `REMOVED` 而实际代码仍英文，或反之 |
| D5 三前缀之外的 handler 文件不动（父单 #2778 冻结），本批外发现的新 ASCII 文案登记但不改 | Architect | 本计划接受即锁定 | 扩围需 Owner 新决策；静默扩张会让本批变成全仓清理 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；行级只跑受影响用例 + 编译冒烟 | Architect + Owner | Gate-Board #2450 必须 OPEN 且 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D7 豁免量按 `(file,message)` **行**计数（`EXEMPT_ROWS=8`、`EXEMPT_OCC=19`），可翻译量 82 行 / 112 次；`BASELINE_REMOVED_ROWS=82`，**禁止**用「5 个字符串」推出 85 | Architect | 本计划接受即锁定 | 阈值与 fixture 不一致会让 R4 永远 FAIL（Rev.1 即此缺陷），不得只在 `verify-2798.sh` 里放宽阈值 |
| D8 变量/返回值形态的英文文案（`user_address.go:31/41/43`、`user_onboarding.go:270`）不在本单范围，由 follow-up #2896 承接 | Architect | 本计划接受即锁定 | 把「扫描口径外」的文案塞进本单会让 R1 的 fixture 与产物口径分裂 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2798 --summary-file tmp/pre-ready-2798-summary.md --changed-files tmp/pre-ready-2798-changed.txt --evidence-file docs/evidence/2798/evidence.json --report docs/evidence/2798/pre-ready-2798.json`
- 行级验证：`bash scripts/verify-2798.sh r1 r2 r3 r4`
- 部署侧：无（本单只改后端文案与仓库证据；不触碰预生产/生产数据）。

## Out of Scope

- **三前缀之外的 handler 文件**：父单 #2778 已冻结（Owner 决策：其余保持基线冻结），扩围需新决策另立 Issue。
- **前端 `frontend-pc/src/services/errorMessages.js` / `frontend-mobile/src/services/errorMessages.js`**：本单不改映射表（D1）。
- **HTTP 状态 / 业务 `code` / 分支顺序 / 判定条件**：零改动（D2）。
- **变量/返回值形态的英文文案**（`user_address.go:31/41/43` 的 `login required`、`user sync failed: `+`err.Error()`；`user_onboarding.go:270` 的 `msg := "upload success"`）：不在扫描口径内，另立 follow-up **#2896**（D8），本单不改。
- **`401/403` 鉴权族机器码**（`invalid credentials`、`account not active` 等）：属 L1 映射键，保持英文（D1）。
- **本批文件的 `data` 字段枚举值**（`status`/`reason`/`source`）：不是用户文案，不改。
- **扫描器口径扩展**（把变量/返回值形态纳入类级闸）：属闸门口径变更，须独立 Issue 评审，不在本单实现。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2798.sh r1` | `docs/evidence/2798/R1-scan.txt` | exit 0 且含 `BATCH_FILES=7`、`BEFORE_UNIQUE=90`、`BEFORE_OCC=131`、`EXEMPT_UNIQUE=5`、`EXEMPT_ROWS=8`、`AFTER_UNIQUE=8`、`AFTER_OCC=19`、`AFTER_NON_EXEMPT_UNIQUE=0`、`AFTER_NON_EXEMPT_OCC=0`、`SCAN_EXIT=0` | PASS（10 项 token 全为期望值） | 仍有非豁免 ASCII 文案；或把未翻译项当豁免（`EXEMPT_ROWS` 超 8）→ FAIL | dev |
| R2 | `bash scripts/verify-2798.sh r2` | `docs/evidence/2798/R2-tests.txt` | exit 0 且含 `TESTS_RUN>=3`、`TESTS_PASS>=3`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`，且 `--- PASS:` 覆盖 §3.2 的 3 个具名用例 | PASS（4 项 token + 用例覆盖） | 零用例执行（`[no tests to run]`）；用例因文案改动导致 code/HTTP 断言变化 → FAIL | dev |
| R3 | `bash scripts/verify-2798.sh r3` | `docs/evidence/2798/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | PASS（2 项 token） | 构建/编译冒烟非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2798.sh r4` | `docs/evidence/2798/R4-baseline.txt` | exit 0 且含 `BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=82`、`EXEMPT_ROWS_PRESENT=8`、`EXPR_BASELINE_DIFF_ROWS=0` | PASS（4 项 token） | 基线新增行；removed 不等于 82；豁免键被删；表达式基线被改动 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_address.go`
- `backend/handlers/user_points.go`
- `backend/handlers/referral.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/wechat_bind.go`
- `backend/handlers/registration_session.go`
- `backend/handlers/auth.go`
- `docs/ops/ascii-message-baseline.txt`
- `scripts/verify-2798.sh`
- `docs/evidence/2798/plan.md`
- `docs/evidence/2798/R1-scan.txt`
- `docs/evidence/2798/R2-tests.txt`
- `docs/evidence/2798/R3-build.txt`
- `docs/evidence/2798/R4-baseline.txt`
- `docs/evidence/2798/evidence.json`
- `docs/evidence/2798/pre-ready-2798.json`

### Workload

- Size: M
- Basis: 7 个 handler 文件（90 个 `(file,message)` 行 / 131 次，其中 82 行 / 112 次需翻译、8 行 / 19 次为 L1 豁免）+ 1 个证据执行器 + 基线删除 82 行 + 4 份证据产物；无 migration、无 API 契约变更
- Confidence: high（扫描器可逐条复现计数；豁免行分布与两端映射键均已在本机 grep 定位；断言依赖已逐条复核）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2798/R1-scan.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2798/R2-tests.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2798/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2798/R4-baseline.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

Model: DeepSeek V4.1 Flash 1017

