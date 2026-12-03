## Accepted Plan (Rev 1) — #2951 `backend/handlers/user.go` 未接线 mock handler `SyncUser` 的终态决策

> **Architect 裁定摘要**
>
> 1. **选方案①（删除），不接线**。`SyncUser`（`backend/handlers/user.go:35`）的函数体是**纯内存 mock**：每次请求 `mockUsers := make(map[string]User)`（`:46`），从不写 DB、从不调 IAM；因为 map 每次请求都新建，`exists` 恒为 `false`，`is_created` 恒为 `true`。把它接到真实路由，等于新增一条「客户端自报 `sub`/`tenant_id`/`org_id` 即返回一个伪用户」的写入语义，与 `AGENTS.md`「用户账户以 IAM 为权威，本地仅缓存」直接冲突；真实同步能力已由 `POST /api/iam/users/sync`（`backend/main.go:312`，`RequireSysPerm(SysPermUserCreate)` → `IAMProxyHandler.SyncUsers`）承担，且其 tenant/org scoping 在 #2746 / #2767 已收敛。方案②需要重写业务语义（不是接线），不属于本单「二选一」中的接线，故不选。
> 2. **基线行必须与代码删除同批**。实测：只删 `user.go`、不改 `docs/ops/bind-handwritten-baseline.txt` → `BASELINE_MISS=1`（`BASELINE_MISS: user.go:SyncUser`），闸门判红。两处必须同一提交。
> 3. **不改闸门工具**。`scripts/scan-bind-code.sh` 的分类逻辑与 bootstrap 模板**零改动**（避免「同单修改验收工具」）；模板里 S1 时点数字 88 的漂移在基线文件头显式登记。分类逻辑不变的证据 = `bash scripts/scan-bind-code.sh --self-test` 仍 `SELFTEST_EXIT=0`（8 夹具）。
> 4. **断言只能随站点数收敛，不能降强度**。`scripts/verify-2879.sh` 的计数（15 / 88 / ≥21）必须同步为 14 / 87 / ≥20，但**每站点仍须 400 + 40002 + bindmsg**；R3 用「把保留站点改回手写分支 → 契约测试必须 FAIL」的红样实测证明强度未降。
> 5. **同类未接线 handler 另立**。#2951 的 business_rationale 在同族站点上同样成立，但属范围外决策，已另立 **#2953**（`GetSites` / `GetBrandConfig` / `BatchImportInstruments`）。

### 0. 现状判定（实测，基线 `develop` @ `e040636f1`）

| # | 位置 | 现状 | 判定 |
|---|---|---|---|
| 1 | `backend/handlers/user.go`（全文 74 行） | 4 个声明：`User`、`SyncUserRequest`、`SyncUserResponse`、`SyncUser`；`SyncUser` 体为内存 mock（`mockUsers` 局部 map，无 DB/IAM 调用，无 tenant/org scoping） | 未接线 mock，且是文件内唯一使用者 |
| 2 | `backend/main.go` | `grep -n "SyncUser" backend/main.go` → 0 命中；真实同步端点为 `POST /api/iam/users/sync`（`:312`，`RequireSysPerm(SysPermUserCreate)` → `IAMProxyHandler.SyncUsers`） | 「同名不同函数」，路由确实不存在 |
| 3 | 全仓符号引用 | `grep -rn 'handlers\.User\b'` → 0 命中（`models.User` / `services.User` 是不同符号）；`SyncUserRequest` / `SyncUserResponse` → 仅 `user.go` 内 4 处 | 删除不会打断任何调用方 |
| 4 | `backend/handlers/bind_migration_2879_test.go:181` | `{key: "USER_SYNC", ..., handle: SyncUser}` 直接引用函数值 + `require.Len(cases, 15)`（`:228`），注释 `:7`/`:14`/`:151` 也写 15 | 删除后编译失败 → 必须同批移除该案例并把计数改为 14 |
| 5 | `docs/ops/bind-handwritten-baseline.txt:95` | `user.go:SyncUser	VIOLATION_PURE	code=40002	line=34`（**已经 stale**：#2879 已把该分支迁为 `bindmsg.Message(err)` + 40002，故当前 `BASELINE_DIFF=15` 里就含这一行） | 站点删除后该锚点会变 `BASELINE_MISS`，必须删行 |
| 6 | 闸门现状 `bash scripts/scan-bind-code.sh --report` | `TOTAL_BIND_SITES=181`、`BIND_SITES=108`、`HANDWRITTEN_BIND_SITES=88`、`HANDWRITTEN_OK=15`、`HANDWRITTEN_MIXED=16`、`HANDWRITTEN_PURE=50`、`HANDWRITTEN_UNHANDLED=7`、`VIOLATION=73`、`UNRESOLVED=0`、`ANCHOR_COVERED=93`、`ANCHOR_NEW=15`、`ANCHOR_MISS=0`、`BASELINE_MISS=0`、`BASELINE_DIFF=15` | 本单 R2 的红侧基准 |
| 7 | 模拟终态（tmp 副本去掉 `user.go` + 基线去行后实跑同一脚本） | `TOTAL_BIND_SITES=180`、`BIND_SITES=107`、`CODE_40002=106`、`HANDWRITTEN_BIND_SITES=87`、`HANDWRITTEN_OK=14`、`ANCHOR_NEW=14`、`BASELINE_MISS=0`、`BASELINE_DIFF=14`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`HANDWRITTEN_NEW=0` | 本单 R2 的期望终态（已实测，非推断） |
| 8 | 反例：只删代码、基线保留该行 | `BASELINE_MISS=1` + `BASELINE_MISS: user.go:SyncUser` | 证明「两处同批」是硬要求 |
| 9 | `scripts/verify-2879.sh` | `:123-128` 断言 `BIND_CASES/BIND_400/BIND_40002/BIND_MSG_FROM_BINDMSG/BIND_CJK=15`；`:202` `HANDWRITTEN_BIND_SITES 88`；`:207` `DELTA_HANDWRITTEN_OK 15`；`:208` `SCOPE_OK -ge 21` | 站点减一后须同步为 14 / 87 / 14 / ≥20，否则该执行器自相矛盾 |
| 10 | `scripts/scan-bind-code.sh --self-test` | `SELFTEST_EXIT=0`（8 夹具，其中有红样） | 本单**不改**该脚本，须保持绿（分类逻辑未变的机器证据） |
| 11 | `scripts/scan-ascii-messages.sh --check` | exit 0，`NEW=0`、`NEW_EXPR=0`、`REMOVED=7`；`REMOVED` 已含 `backend/handlers/user.go	invalid parameters`（#2879 后该字面量已消失） | 删除文件对 ASCII 闸零影响（存量清理归 #2778） |
| 12 | 同类未接线 handler（邻居扫描） | `backend/handlers` 的 216 个 `func X(c *gin.Context)` 里 12 个名字未出现在 `main.go`；扣除 7 个小写 helper 与 `SyncUser` 后剩 `GetSites`（`api.go:1092`，函数体仅 `c.File("data/sites.json")`，仓库无该文件）、`GetBrandConfig`（`brand.go:17`，`mockConfigs` 映射）、`BatchImportInstruments`（`instrument_batch_import.go:929` 注释自称 legacy compatibility） | 已另立 #2953；本单不动 |
| 13 | `docs/ops/bind-exit-anchors.txt` | 93 行锚点，`user.go` 不在其中（该文件是 bindmsg 出口锚点，`SyncUser` 属手写基线） | 无需改动；`ANCHOR_COVERED=93` 保持不变 |

### 1. Input Truth & Tool Preflight

- **Source of truth（三条，互不替代）**
  1. 路由权威 = `backend/main.go` 的 `r.Group("/api")` 注册（`grep -n '"user/sync"' backend/main.go` 为唯一判定）；
  2. 手写绑定站点权威 = `backend/handlers/*.go` 的 `c.ShouldBind*` 分支，由 `scripts/scan-bind-code.sh` 扫描；锚点集由 `docs/ops/bind-handwritten-baseline.txt` 冻结（#2877 S1）；
  3. 契约测试权威 = `backend/handlers/bind_migration_2879_test.go`（#2879 冻结合同）。
- **Issue 正文规范化（analyze 期，纯格式）**：#2951 正文的 business_rationale 原文用「方法 + 空格 + 未注册路径」的形态描述那条并不存在的路由，会让 plan-lint 的端点门禁（`scripts/api-endpoint-check.sh --check`）把正文与计划一起判红（`E_ENDPOINT_UNKNOWN`）。analyze 期已把该处改为「user/sync 端点（实际未注册路由）」，**需求与验收文字一字未改**，`<!-- followup:v1 ... -->` 指纹行保留。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect；不得自行调期望值）：
  1. `bash scripts/scan-bind-code.sh --report` 的 12 个指标与 §0 #6 逐字一致；
  2. `grep -n "func SyncUser(" backend/handlers/user.go` → 1 命中、`grep -rn 'handlers\.User\b' backend` → 0 命中；
  3. `bash scripts/scan-bind-code.sh --self-test` → `SELFTEST_EXIT=0`；
  4. `bash scripts/scan-ascii-messages.sh --check` → exit 0（`NEW=0`、`NEW_EXPR=0`）。
- **损坏输入拒绝**：`scan-bind-code.sh` 定位不到分支体时输出 `UNRESOLVED>0` 且 exit 2（不得当 0）；基线缺行 → `BASELINE_MISS>0` 判红；`--self-test` 的 `SELFTEST_EXIT!=0` → 视为闸门被改坏，本单不得 ready。
- **工具盲区（显式登记）**
  1. 闸门按 `file:func` 锚点扫描，**看不到「路由是否存在」**——「不可达」这件事本单用 R1 的 grep + `main.go` 对照证明，闸门本身不承担该判定；
  2. 契约测试的 `require.Len(cases, N)` 是**手写常量**，站点删除必须人工同步（无自动派生），故 R3 增加了强度红样；
  3. `data/sites.json` 等运行期数据不在扫描范围（属 #2953）。
- **重命令**：R3 含 `go build` / `go test`（PG 夹具，`testfixtures.SetupTestDB`）与 `git archive` 红树，全部为 heavy 命令 → 只能由 heavy worker 在 `/work` 执行；analyze 期未执行任何 Go 命令（仅 `git show/grep/python/scan --report`）。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `backend/handlers/user.go` | **删除整文件**（`User`、`SyncUserRequest`、`SyncUserResponse`、`SyncUser` 四个声明一并移除；无外部引用，见 §0 #3） |
| C2 | `backend/handlers/bind_migration_2879_test.go` | 删除 `USER_SYNC` 案例（`:181`）；`require.Len(t, cases, 15, ...)` → `14`（`:228`）；`:7`/`:14`/`:151` 注释里的 15 → 14（与案例数一致）；**其余 14 个案例及其断言一字不动** |
| C3 | `docs/ops/bind-handwritten-baseline.txt` | 删除数据行 `user.go:SyncUser ...`（88 → 87 行）；文件头终态数字 `HANDWRITTEN_OK=88` → `87`，并追加两行说明：#2951 的 88→87 是「站点消失（代码删除）」而非 S2–S5 迁移；`scripts/scan-bind-code.sh` 的 bootstrap 模板仍写 S1 时点的 88，日后重新生成基线须以本文件实测行数为准（#2882 D2） |
| C4 | `scripts/verify-2879.sh` | 计数随站点删除同步：`BIND_CASES/BIND_400/BIND_40002/BIND_MSG_FROM_BINDMSG/BIND_CJK` 15→14（`:123-128`）、`HANDWRITTEN_BIND_SITES` 88→87（`:202`）、`DELTA_HANDWRITTEN_OK` 15→14（`:207`）、`SCOPE_OK -ge 21` → `-ge 20`（`:208`）；`:6`/`:110` 注释 15→14；**断言语义不变**（每站点仍 400 + 40002 + bindmsg） |
| C5 | `scripts/verify-2951.sh`（新增） | 证据执行器（`r1|r2|r3`，缺省全跑；产物首行 provenance）。`r1` 删除生效 + 检测器红样；`r2` 闸门指标 + 基线红样（旧基线 → `BASELINE_MISS=1`）；`r3` 构建/编译冒烟/契约测试（14 例）/强度红样（回退一个保留站点 → 测试必红）/`--self-test`/`bash -n verify-2879.sh` + 计数 token |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `bind_migration_2879_test.go:181` `USER_SYNC` 案例 | 存在，`handle: SyncUser` | **删除**（函数已删，保留即编译失败） | #2951 验收① |
| F2 | `require.Len(cases, 15)` + 相关注释 | 15 | **翻转** → 14（站点数减一） | §0 #4 |
| F3 | `docs/ops/bind-handwritten-baseline.txt` 的 `user.go:SyncUser` 行 | 存在（已 stale 的 `VIOLATION_PURE`） | **删除**；文件头 88 → 87 | §0 #5、#8 |
| F4 | `verify-2879.sh` 的 token 期望 `15` / `88` / `≥21` | 15 / 88 / ≥21 | **翻转** → 14 / 87 / ≥20 | §0 #9 |
| F5 | 「每站点 400 + 40002 + bindmsg」强度 | 14+1 站点 | **保持**（R3 红样：把一个保留站点改回手写 → 测试必须 FAIL） | 禁止靠改断言过关 |
| F6 | `scan-bind-code.sh` 分类逻辑 / 8 夹具自检 | `SELFTEST_EXIT=0` | **保持**（脚本零改动，R3 复跑） | 本单不动验收工具 |
| F7 | `scan-ascii-messages.sh` 基线 | `NEW=0 NEW_EXPR=0 REMOVED=7` | **保持**（删文件不新增 ASCII 文案；stale 行清理归 #2778） | §0 #11 |
| F8 | `docs/ops/bind-exit-anchors.txt` 93 行 | 93 | **保持**（`ANCHOR_COVERED=93`、`ANCHOR_MISS=0`） | §0 #13 |
| F9 | 历史证据 `docs/evidence/2879/*` | 已入库 | **保持原样，不重新生成** | 冻结证据 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 未接线 handler 已删除且无残留引用 | `backend/handlers/user.go`、`backend/handlers/bind_migration_2879_test.go` | `bash scripts/verify-2951.sh r1` | 修后工作树；红样 fixture 内含同形符号 | Linux bash 5 + grep | `USER_GO_PRESENT=0`、`SYNCUSER_DEFS=0`、`SYNCUSER_TYPES=0`、`HANDLERS_USER_REFS=0`、`ROUTE_USER_SYNC=0`、`RED_DETECT_DEFS=1`、`RED_DETECT_TYPES=1`、`RED_DETECT_ROUTE=1` | `docs/evidence/2951/R1-unrouted-removal.txt`（R1） |
| R2 手写绑定基线行与站点同批收敛 | `docs/ops/bind-handwritten-baseline.txt` | `bash scripts/verify-2951.sh r2` | 修后工作树；红样 = 修前基线 | Linux bash 5 + python3 | `HANDWRITTEN_BIND_SITES=87`、`HANDWRITTEN_OK=14`、`BASELINE_MISS=0`、`BASELINE_DIFF=14`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`ANCHOR_NEW=14`、`ANCHOR_COVERED=93`、`HANDWRITTEN_NEW=0`、`BASELINE_ROW_ABSENT=1`、`RED_BASELINE_MISS=1` | `docs/evidence/2951/R2-bind-gate.txt`（R2） |
| R3 编译冒烟 + 契约测试收敛 + 断言强度不降 | `backend/handlers/bind_migration_2879_test.go`、`scripts/verify-2879.sh`、`scripts/verify-2951.sh` | `bash scripts/verify-2951.sh r3` | 修后 HEAD + `git archive` 红树（保留站点被回退为手写） | Linux + Go + 一次性 PG | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`BIND_CASES=14`、`BIND_400=14`、`BIND_40002=14`、`BIND_MSG_FROM_BINDMSG=14`、`BIND_CJK=14`、`BIND_ERRTEXT_LEAK=0`、`BIZ_CASES=8`、`RED_TEST_EXIT=1`、`RED_BIND_SUBTESTS_FAIL=1`、`SELFTEST_EXIT=0`、`VERIFY2879_SYNTAX_OK=1`、`VERIFY2879_BIND_CASES_14=1`、`VERIFY2879_HANDWRITTEN_87=1`、`VERIFY2879_DELTA_14=1`、`VERIFY2879_SCOPE_GE_20=1` | `docs/evidence/2951/R3-build-regression.txt`（R3） |
| R4 门禁 | `docs/evidence/2951/pre-ready-2951.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2951 --summary-file docs/evidence/2951/work-summary.md --changed-files docs/evidence/2951/changed-files.txt --evidence-file docs/evidence/2951/evidence.json --report docs/evidence/2951/pre-ready-2951.json` | 修后 HEAD（干净树，已 push `origin/issue-2951`） | 仓库门禁 | `RESULT: PASS`、`fail=0`；P12/P13/P14 PASS；P5 为 Gate Scope local → 看板 #2450 | `docs/evidence/2951/pre-ready-2951.json`（R4） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2951.sh r1 > docs/evidence/2951/R1-unrouted-removal.txt 2>&1` | `docs/evidence/2951/R1-unrouted-removal.txt` | 命令 exit 0；产物含 `USER_GO_PRESENT=0`、`SYNCUSER_DEFS=0`、`SYNCUSER_TYPES=0`、`HANDLERS_USER_REFS=0`、`ROUTE_USER_SYNC=0`、`RED_DETECT_DEFS=1`、`RED_DETECT_TYPES=1`、`RED_DETECT_ROUTE=1`；首行 provenance | 8 个 token 全部为期望值 | `USER_GO_PRESENT=1`（没删）或 `SYNCUSER_DEFS>0`（符号以别的文件回流）；或 `RED_DETECT_*=0`（检测器空转、断言无意义） | dev |
| R2 | `bash scripts/verify-2951.sh r2 > docs/evidence/2951/R2-bind-gate.txt 2>&1` | `docs/evidence/2951/R2-bind-gate.txt` | 命令 exit 0；产物含 `HANDWRITTEN_BIND_SITES=87`、`HANDWRITTEN_OK=14`、`BASELINE_MISS=0`、`BASELINE_DIFF=14`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`ANCHOR_NEW=14`、`ANCHOR_COVERED=93`、`HANDWRITTEN_NEW=0`、`BASELINE_ROW_ABSENT=1`、`RED_BASELINE_MISS=1` | 11 个 token 全部为期望值 | `BASELINE_MISS>0`（代码删了基线没删）；或 `RED_BASELINE_MISS=0`（红样不成立，说明该断言测不到东西）；或 `UNRESOLVED>0`（闸门定位失败） | dev |
| R3 | `bash scripts/verify-2951.sh r3 > docs/evidence/2951/R3-build-regression.txt 2>&1` | `docs/evidence/2951/R3-build-regression.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`BIND_CASES=14`、`BIND_400=14`、`BIND_40002=14`、`BIND_MSG_FROM_BINDMSG=14`、`BIND_CJK=14`、`BIND_ERRTEXT_LEAK=0`、`BIZ_CASES=8`、`RED_TEST_EXIT=1`、`RED_BIND_SUBTESTS_FAIL=1`、`SELFTEST_EXIT=0`、`VERIFY2879_SYNTAX_OK=1`、`VERIFY2879_BIND_CASES_14=1`、`VERIFY2879_HANDWRITTEN_87=1`、`VERIFY2879_DELTA_14=1`、`VERIFY2879_SCOPE_GE_20=1` | 19 个 token 全部为期望值 | 编译失败或契约测试 FAIL；`RED_TEST_EXIT=0`（把保留站点改回手写后测试仍绿 = 断言被削弱）；`SELFTEST_EXIT!=0`（闸门被改坏） | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2951 --summary-file docs/evidence/2951/work-summary.md --changed-files docs/evidence/2951/changed-files.txt --evidence-file docs/evidence/2951/evidence.json --report docs/evidence/2951/pre-ready-2951.json` | `docs/evidence/2951/pre-ready-2951.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | 门禁 0 FAIL | 任一 P FAIL；P12 缺合同行；P13 未 push `origin/issue-2951`；P14 provenance 失配；P5 `E_GATE_SCOPE_UNBOUND` | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 修后工作树（`user.go` 已删）+ `tmp/evidence-2951/red-symbol-fixture.go`（含 `func SyncUser(` / `SyncUserRequest` / `"user/sync"` 三形态） | `bash scripts/verify-2951.sh r1`（同一检测器对 仓库 vs 红样，生产扫描器入口，不是单测替身） | `docs/evidence/2951/R1-unrouted-removal.txt` | `USER_GO_PRESENT=0`、`SYNCUSER_DEFS=0`、`SYNCUSER_TYPES=0`、`HANDLERS_USER_REFS=0`、`ROUTE_USER_SYNC=0`；红样三 token 均为 1 | 红样未命中（`RED_DETECT_*=0`）→ 断言空转，判 FAIL |
| R2 | 修后基线 87 行 + 修前基线（`git show <fix>^:docs/ops/bind-handwritten-baseline.txt`，88 行） | `bash scripts/verify-2951.sh r2` | `docs/evidence/2951/R2-bind-gate.txt` | 11 token 相等；`BASELINE_ROW_ABSENT=1`（`user.go:SyncUser` 0 行） | 旧基线 + 新代码 → `BASELINE_MISS` 必须为 1；若为 0 说明行集合未真正变化 |
| R3 | 修后 HEAD + `git archive HEAD` 红树（把 `client_error.go` 的绑定支回退为手写 40001 文案）+ 一次性 PG 夹具 | `bash scripts/verify-2951.sh r3` | `docs/evidence/2951/R3-build-regression.txt` | 19 token 相等；`RED_BIND_SUBTESTS_FAIL=1` | 红树里契约测试仍绿（`RED_TEST_EXIT=0`）→ 断言强度被削弱，判 FAIL |
| R4 | 修后 HEAD 干净树 + 已 push `origin/issue-2951` | `pre-ready-check.sh` | `docs/evidence/2951/pre-ready-2951.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`docs/evidence/2951/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 合同产物（恰好 4 份）：`docs/evidence/2951/R1-unrouted-removal.txt`、`docs/evidence/2951/R2-bind-gate.txt`、`docs/evidence/2951/R3-build-regression.txt`、`docs/evidence/2951/pre-ready-2951.json`。
- 自由产物（非合同产物，供人读）：`docs/evidence/2951/evidence.json`、`docs/evidence/2951/plan.md`、`docs/evidence/2951/work-summary.md`、`docs/evidence/2951/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 静态符号/路由扫描 + 检测器红样，无 UI、无运行时 |
| R2 | static | 闸门指标 + 基线红绿对照（同一扫描器，两份基线） |
| R3 | static | 构建 + 契约测试 + 强度红样（红树在临时检出上跑，不入库） |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 | 未锁定时的处理 |
|---|---|---|---|
| D1 | 选**方案①删除**，不接线 `SyncUser` | 函数体是内存 mock（无 DB/IAM 写入、`exists` 恒 false）；真实同步已由 `POST /api/iam/users/sync` 承担且带 `RequireSysPerm`；接线等于新增客户端可控 `sub`/`tenant_id`/`org_id` 的伪用户写入路径，违反「IAM 权威」 | 已锁定（本计划接受即生效） |
| D2 | 基线行集合 88 → 87 属「站点消失」，不是 S2–S5 迁移；**只删这一行**，其余 87 行原样 | #2951 proposed_acceptance ①；#2877 §S1 冻结口径的例外仅限本单（代码删除） | 已锁定；若 Owner 要求保留该行 → 回 Architect（会立刻 `BASELINE_MISS=1` 判红） |
| D3 | **不改** `scripts/scan-bind-code.sh`（分类逻辑 + bootstrap 模板零改动） | 同单改验收工具会被判「为过审而改规则」；模板 88 的漂移在基线文件头登记并由 §C3 说明 | 已锁定 |
| D4 | `scripts/verify-2879.sh` 计数同步（15→14、88→87、≥21→≥20），断言语义不变 | §0 #9；强度由 R3 红样证明（回退一个保留站点 → 必须 FAIL） | 已锁定；若红样不红 → 视为断言削弱，不得 ready |
| D5 | 历史证据 `docs/evidence/2879/*` **不重生成、不改写** | 冻结证据（#2879 已 done） | 已锁定 |
| D6 | ascii 文案基线的 stale 行（含 `backend/handlers/user.go	invalid parameters`）与 `docs/ops/tenant-id-audit-files.csv` 的 `user.go` 行不改 | 前者归 #2778 存量清理；后者是 2026-10-20 审核快照（点时事实） | 已锁定 |
| D7 | 同类未接线 handler（`GetSites` / `GetBrandConfig` / `BatchImportInstruments`）另立 **#2953** | §0 #12；本单验收只覆盖 `SyncUser` | 已锁定 |
| D8 | `historical_baseline` = 88 行基线 + 15 案例（含未接线 mock）；`target_semantics` = 87 行基线 + 14 案例（删除后） | 本计划锁定两面语义，禁止混用 | 已锁定 |

### 10. Out of Scope

- **不接线** `SyncUser`（方案②不选）：mock 体无 DB/IAM 写入，接线属功能重写而非接线（见 D1）；真实同步端点 `POST /api/iam/users/sync` 不动。
- **不处理同类未接线 handler**：`GetSites`（`api.go:1092`）、`GetBrandConfig`（`brand.go:17`）、`BatchImportInstruments`（`instrument_batch_import.go:929`）→ 另立 #2953，本单不包含。
- **不改** `backend/main.go` 路由表（本单零路由改动、零 migration）。
- **不改** `scripts/scan-bind-code.sh`（闸门逻辑与 bootstrap 模板）。
- **不清理** `docs/ops/ascii-message-baseline.txt` 的 7 条 stale 行（归 #2778）。
- **不改** `docs/ops/tenant-id-audit-files.csv` / `docs/ops/tenant-id-audit.md`（点时审核快照）。
- **不重生成** `docs/evidence/2879/*` 历史证据。
- **不新增全仓「未接线 handler」闸门**：§0 #12 显示 12 个候选里 7 个是小写 helper、3 个是待决策 handler，静态可判性不足（会误判），按 #2953 单点决策更安全。
- **不跑全量** `go test ./...`（Gate Scope local → 看板 #2450 承担批次全量）。

### 11. 决策反思矩阵

| # | 维度 | 结论 |
|---|---|---|
| B1 | 遗留现象 | #2879 的 D5 明确「删除/接线另立 Issue」，跟踪单未创建 → 未接线 mock handler 长期留在 `backend/handlers` |
| B2 | 直接原因 | 迁移类 Issue 只扫「分支是否走 bindmsg」，不判「路由是否存在」，mock handler 因此被当成真实站点维护 |
| B3 | 根因 | 闸门（`scan-bind-code.sh`）按 `file:func` 锚点工作，**不具备可达性判定**；可达性只在人工/计划层判断 |
| B4 | 为何没被发现 | 契约测试用 test-only router 直接挂 `SyncUser`（`bind_migration_2879_test.go:181`），测试绿掩盖了「生产无路由」 |
| B5 | 同类站点扫描 | 已做（§0 #12），剩余 3 个候选落 #2953 |
| B6 | 修复口径 | 删除 + 三处引用（测试案例 / 基线行 / 历史执行器计数）同批收敛；强度不改 |
| B7 | 回归防线 | R2 红样（旧基线 → `BASELINE_MISS=1`）、R3 红样（回退保留站点 → 契约测试 FAIL）、`--self-test` 8 夹具 |
| B8 | 残留风险 | 「未接线 handler」仍无自动闸门（已在 Out of Scope 说明不可静默扩张）；`GetBrandConfig` 是否应保留品牌能力需产品决策（#2953） |

### 12. Files（变更文件清单）

- `backend/handlers/user.go`（删除）
- `backend/handlers/bind_migration_2879_test.go`
- `docs/ops/bind-handwritten-baseline.txt`
- `scripts/verify-2879.sh`
- `scripts/verify-2951.sh`
- `docs/evidence/2951/R1-unrouted-removal.txt`
- `docs/evidence/2951/R2-bind-gate.txt`
- `docs/evidence/2951/R3-build-regression.txt`
- `docs/evidence/2951/pre-ready-2951.json`
- `docs/evidence/2951/evidence.json`
- `docs/evidence/2951/plan.md`
- `docs/evidence/2951/work-summary.md`
- `docs/evidence/2951/changed-files.txt`

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单行级证据 = `scripts/verify-2951.sh`（构建 + 定向契约测试 + 闸门红绿）；批次全量 `go build ./...` + `go test ./...` 随 #2450 波次执行。
> 若 #2450 在 `/work` 前关闭或换波，`/work` 必须重新绑定看板后再跑门禁，不得静默跳过（P5 会以 `E_GATE_SCOPE_UNBOUND` 拦下）。

### Workload

- Size: M
- Basis: 5 个非证据文件（删除 1 + 契约测试 1 + 冻结基线 1 + 历史执行器 1 + 新证据执行器 1）+ 4 条证据行（R1–R4）+ 1 份门禁产物；零 migration、零 API/路由变更、零前端、无外部依赖
- Confidence: high（终态闸门指标由 tmp 副本模拟删除后实跑取得，非推断；两处红样均可机械复现）

## Dependencies

- 无

### 13. 部署侧与后续

- 纯后端死代码删除 + 测试/基线收敛，**无部署侧回评需求**（随下一次合并生效，无迁移、无运行期行为变化）。
- 邻居清理另立 **#2953**（`GetSites` / `GetBrandConfig` / `BatchImportInstruments` 的删除/接线决策）。
- `docs/ops/bind-handwritten-baseline.txt` 的冻结口径在 S3 结束（#2879）后已进入「剩余 73 处手写站点的迁移」阶段，本单只消除一个站点，不改闸门口径。

*Model: DeepSeek V4.1 Flash 1017*

