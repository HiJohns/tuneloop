## Accepted Plan (Rev 1) — #2940 恢复 `backend/handlers` 全绿（2309×2 / 2366 / 2364 CASE3）

Tags: bug, code:go, code:test

> **Architect 裁定摘要**
>
> 1. **缺陷性质 = 用例口径未跟上生产语义**（不是放宽断言）：4 条红用例都是 #2766 / #2863 之后
>    「前置守卫 / 绑定码口径」变更的**过期期望或过期 fixture 形状**；本单按**意图**修正用例，
>    断言强度只升不降（见 §2 每条「保持」列）。
> 2. **`TestCreateUser2309_LocalTxFailurePurgesIAM` 名不副实**：现文件里**没有任何本地失败注入**，
>    修 actor 后它会落到「merchant 未解析」分支（同一 500，但不是 DB 落库失败）。按 #2565 D2/D6
>    「名称 ≠ 覆盖」口径，本单补：**可解析商户行 + `users` INSERT 失败注入 + 原子计数**，
>    并断言计数 ≥1（真正覆盖本地事务失败）。
> 3. **2366 缺 `username` 的权威码是 `40002`**：`CreateUser` 的 `ShouldBindJSON` 先命中
>    `binding:"required"` → `40002` + `bindmsg.Message(err, bindmsg.ScopePerson)`（#2863 S 系列已
>    统一绑定码）。空白用户名（`"   "`）通过 binding 后走显式校验仍为 `40001` —— 两条用例语义不同，
>    **只翻转缺失那一条**。
> 4. **2364 CASE 3 的 actor 形状**：`tid != oid + ADMIN` → `site_admin`，其可见组织只有自身网点 org，
>    而 `merchant_direct` 的目标 org 是命名空间 org → #2766 守卫 403。改为 `tid == oid`（`merchant_admin`）
>    后可见集含目标 org，handler 才能走到「商户无法解析 → 500 + 固定文案」。**只改 step 3 的 router actor**，
>    step 1/2 的 pre-fix 根因断言不动。
> 5. **零生产代码改动**：本单只改 3 个 `_test.go` 文件 + 新增 1 个证据执行器；用 R4 的 diff 作用域断言钉死。
> 6. **handlers 包全绿由批次 gate 证明**：`go test ./handlers` 是包级套件，行级证据禁用（E_SUBTASK_GATE），
>    改由 `scripts/batch-gate.sh` 产出 `docs/evidence/batch/2026-12-03-2940/full-gate.txt`
>    （`0 FAIL / 0 panic`），这正是本单要恢复的「批次 gate 可产出 0 FAIL」。

### 0. 现状判定（develop @ `07d6be1f6`，逐行实测）

| # | 用例 | 位置 | 现状期望 | 实际 | 根因（代码位置） |
|---|---|---|---|---|---|
| 1 | `TestCreateUser2309_LocalTxFailurePurgesIAM` | `user_staff_rollback_2309_test.go:103` | 500 + purge | 403 | actor `TenantID != OrgID` + ADMIN → `site_admin`；`merchant_direct` 目标 org=`merchantOrg`(=tenantID) ∉ 可见集[oid] → `createUserScopeViolation` 403（`user_scope_2766.go:44-46`、`user_staff.go:398-403`） |
| 2 | `TestCreateUser2309_BindFailurePurgesIAM` | `user_staff_rollback_2309_test.go:148` | 500 + purge | 403 | 同上（同一个 `setupStaffRollback2309` actor 形状） |
| 3 | `TestCreateUserMissingUsername_2366` | `user_staff_username_only_2366_test.go:78` | 40001 | 40002 | `binding:"required"` 先于显式校验触发（`user_staff.go:186-191`）；`bindmsg` 已统一为 `40002`（#2863） |
| 4 | `TestResolveMerchantScopePreFixRed_2364`（CASE 3） | `user_staff_merchant_scope_2364_test.go:239-250` | 500 + `merchant not found for operator scope` | 403 | step 3 的 actor `TenantID=namespaceOrg, OrgID=<随机>` → `site_admin` → 守卫 403；目标 org=`namespaceOrg` ∉ [randomOid] |
| 5 | `TestCreateUser2309_LocalTxFailurePurgesIAM` 的**覆盖空洞** | 同上 `:103` | 名为「本地事务失败」 | 无失败注入 | 文件里只有 `TestActivateUser2309_LocalUpdateFailurePurgesIAM` 注入 GORM 失败；Create 路径没有 |
| 6 | `TestCreateUserBlankUsername_2366` | `user_staff_username_only_2366_test.go:97` | 40001 | 40001 | 空白串通过 binding → 显式 `username == ""` 分支（`user_staff.go:201-204`）→ **保持** |
| 7 | `TestCreateMerchantDirectMerchantScope_2364`（R1） | 同文件 `:166` | 200 | 200 | actor `tid == oid`（商户 org）→ 守卫放行 → **保持** |
| 8 | `TestCreateUser2766_ScopeGuardRedGreen` / `_ScopeMatrix` | `create_user_2766_test.go:309/346` | 全绿 | 全绿 | 守卫单测 —— **保持**（R2 纳入回归集） |

### 1. Input Truth & Tool Preflight

- **Source of truth**：生产语义以 `backend/handlers/user_staff.go`（`CreateUser` 绑定码 / 守卫 / 事务）、
  `user_scope_2766.go`（可见组织判据）、`merchant_scope_2247.go`（商户解析）为准；
  测试断言以「意图」为准则，不以现状期望为准。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，先回 Architect）：
  1. `cd backend && go test ./handlers -run '^(TestCreateUser2309_LocalTxFailurePurgesIAM|TestCreateUser2309_BindFailurePurgesIAM|TestCreateUserMissingUsername_2366|TestResolveMerchantScopePreFixRed_2364)$' -count=1`
     在 claim base 上 **4 FAIL**（红基线；经 `heavy-run.sh`）；
  2. `user_staff.go:190` 仍为 `code: 40002, message: bindmsg.Message(err, bindmsg.ScopePerson)`；
  3. `user_scope_2766.go` 仍是 `slices.Contains(visible, targetOrg)` 判据；
  4. 上述 4 条用例在 `git merge-base origin/develop HEAD` 的树上也红（父提交即红，非本单引入）。
- **损坏输入拒绝**：若 claim base 上 4 条**不红**（其他批次已修）→ 回 Architect（可能重复劳动）；
  若 `40002` 已被改回 `40001` → 停止本单 2366 分支，回 Architect 重定口径。
- **工具盲区（显式登记）**：
  1. 红/绿对照需要在**父提交树**跑测试：执行器用 `git worktree add --detach tmp/verify-2940-base <merge-base>`
     在仓库内临时 worktree 跑红，结束后 `git worktree remove --force`（不留脏树）；
  2. `go test` 输出中的 `t.Logf` 仅在 `-v` 下出现 → 所有证据 run 必须带 `-v`；
  3. 222 行 `handlers` 包全量不能用行级命令证明（E_SUBTASK_GATE）→ 由批次 gate 产物承担（D5）。
- **重命令**：`go build ./...`、`go test ...`、`scripts/batch-gate.sh` 一律经 `scripts/heavy-run.sh`（host 锁）；
  `git worktree`、`grep`、`awk` 为轻命令。

### 2. 逐用例修正（断言只升不降）

| # | 用例 | 修正 | 保持（不放宽） | 新增防线 |
|---|---|---|---|---|
| F1 | `2309_LocalTxFailurePurgesIAM` | ① actor 改 `tid == oid`（`merchant_admin`）；② 建 1 行 `models.Merchant{OrgID: tenantID, TenantID: tenantID}` 使商户可解析；③ 注册 `db.Callback().Create().Before("gorm:create")` 对 `users` 表注入失败 + 原子计数 + `t.Cleanup(Remove)`（与既有 UPDATE 注入同口径，防跨用例污染）；④ `t.Logf("LOCAL_INSERT_ATTEMPT=%d")`、`t.Logf("PURGE_CALLS_LOCAL=%d")` | 仍断言 `500` + `purges()==1` + `softDeletes()==0` | 断言 `insertAttempts >= 1`（证明真正覆盖「本地落库失败」而非其他前置） |
| F2 | `2309_BindFailurePurgesIAM` | actor 改 `tid == oid`（同 F1 的 actor 形状，只需 actor 变更，bind 由 mock 注入失败）；`t.Logf("PURGE_CALLS_BIND=%d")` | 仍断言 `500` + `purges()==1` + `softDeletes()==0` | 断言失败来源为 bind（mock `failBind`），不改变该注入 |
| F3 | `TestCreateUserMissingUsername_2366` | 期望码 `40001` → `40002`，注释注明「binding 先于显式校验，权威口径见 #2863/`bindmsg`」；`t.Logf("MISSING_USERNAME_CODE=%v")`；**保留**「不落本地用户行」断言 | `400` + 不落库 | 同时保留 `TestCreateUserBlankUsername_2366` 的 `40001`（区分「缺失」与「全空白」） |
| F4 | `TestResolveMerchantScopePreFixRed_2364` CASE 3 | 只把 step 3 的 router actor 改为 `TenantID: namespaceOrg, OrgID: namespaceOrg, Role: "ADMIN"`；`t.Logf("MERCHANT_SCOPE_CASE3_HTTP=%d")` | `500` + 文案含 `merchant not found for operator scope` + `users` 0 行 | step 1（pre-fix 句柄解析失败）与 step 2（`merchantConfigDB` 可解析）**逐字不动** |
| F5 | 证据执行器 | 新增 `scripts/verify-2940.sh`（r1/r2/r3/r4 子命令），集中红绿回放与 token 打印 | — | 脚本可复跑（审计可独立重放） |

> 交叉确认：F4 的 step 3 目标 org=`merchantOrg`(=tenantID=namespaceOrg)，可见集=`getOrgDescendants(namespaceOrg)`=
> `[namespaceOrg]`（测试 ctx 无 IAMClient，`middleware/iam.go:693-697` 回退自身 org）→ 守卫放行；
> 两个商户同属 `namespaceOrg` → `resolveOperatorMerchant2247` 的 tenant 分支 `len==1` 不成立 → `hasMerchant=false`
> → 事务内 `merchant not found for operator scope`（`user_staff.go:584-588`）→ 500。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 四条用例红/绿对照 + 语义 token | `backend/handlers/user_staff_rollback_2309_test.go`、`backend/handlers/user_staff_username_only_2366_test.go`、`backend/handlers/user_staff_merchant_scope_2364_test.go`、`scripts/verify-2940.sh` | `bash scripts/verify-2940.sh r1` | 父树（`merge-base origin/develop HEAD`）= 红；修后 HEAD = 绿 | 后端（`backend` 模块） | 红段 4 条 `FAIL`；绿段 4 条 `PASS`；`MISSING_USERNAME_CODE=40002`、`LOCAL_INSERT_ATTEMPT=1`、`PURGE_CALLS_LOCAL=1`、`PURGE_CALLS_BIND=1`、`MERCHANT_SCOPE_CASE3_HTTP=500` | R1 |
| R2 同族回归集（含 #2766 守卫 / 激活路径 / 空白用户名 / 2364 R1） | `backend/handlers/`（只读） | `bash scripts/verify-2940.sh r2` | 修后 HEAD | 后端 | `RELATED_FAIL=0`、`RELATED_OK=1`、`RELATED_TESTS>=8` | R2 |
| R3 编译 + 编译冒烟 | `backend/handlers/` | `bash scripts/verify-2940.sh r3` | 修后 HEAD | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 作用域：只改测试，不改生产代码 | `backend/handlers/` | `bash scripts/verify-2940.sh r4` | 修后 HEAD（对比 `merge-base`） | 后端 | `BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0` | R4 |
| R5 pre-ready 门禁 | `docs/evidence/2940/pre-ready-2940.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2940 --summary-file docs/evidence/2940/work-summary.md --changed-files docs/evidence/2940/changed-files.txt --evidence-file docs/evidence/2940/evidence.json --report docs/evidence/2940/pre-ready-2940.json` | 修后 HEAD（干净树，已 push `origin/issue-2940`） | 仓库 + 门禁 | `RESULT: PASS`、`fail=0`、P12/P13/P14 PASS、P5 PASS（Gate Scope local → 看板 #2450） | R5 |

### 4. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2940.sh r1 > docs/evidence/2940/R1-redgreen.txt 2>&1` | `docs/evidence/2940/R1-redgreen.txt` | 命令 exit 0；产物含 `RED_2309_LOCAL=FAIL`、`RED_2309_BIND=FAIL`、`RED_2366_MISSING=FAIL`、`RED_2364_CASE3=FAIL`、`GREEN_2309_LOCAL=PASS`、`GREEN_2309_BIND=PASS`、`GREEN_2366_MISSING=PASS`、`GREEN_2364_CASE3=PASS`、`MISSING_USERNAME_CODE=40002`、`LOCAL_INSERT_ATTEMPT=1`、`PURGE_CALLS_LOCAL=1`、`PURGE_CALLS_BIND=1`、`MERCHANT_SCOPE_CASE3_HTTP=500` | 13 个 token 全为期望值（红 4 + 绿 4 + 语义 5） | 任一红段不为 FAIL（父树不红 = 前提失效）、任一绿段不为 PASS、`LOCAL_INSERT_ATTEMPT` 为 0（未真正覆盖本地失败分支）、或码值非 40002/500 | dev |
| R2 | `bash scripts/verify-2940.sh r2 > docs/evidence/2940/R2-related.txt 2>&1` | `docs/evidence/2940/R2-related.txt` | 命令 exit 0；产物含 `RELATED_FAIL=0`、`RELATED_OK=1`、`RELATED_TESTS>=8` 的实测值 | 同族回归全绿 | 任一 `--- FAIL:`、或 `RELATED_OK` 非 1 | dev |
| R3 | `bash scripts/verify-2940.sh r3 > docs/evidence/2940/R3-build.txt 2>&1` | `docs/evidence/2940/R3-build.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 编译与编译冒烟通过 | 任一非 0（脚本内 `&&` 短路 → token 缺失） | dev |
| R4 | `bash scripts/verify-2940.sh r4 > docs/evidence/2940/R4-scope.txt 2>&1` | `docs/evidence/2940/R4-scope.txt` | 命令 exit 0；产物含 `BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0`；列出 3 个 `_test.go` 路径 | 生产代码零改动 | `NON_TEST_CHANGED` 非 0（改了 handler/模型）、或 `BACKEND_CHANGED` 非 3 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2940 --summary-file docs/evidence/2940/work-summary.md --changed-files docs/evidence/2940/changed-files.txt --evidence-file docs/evidence/2940/evidence.json --report docs/evidence/2940/pre-ready-2940.json` | `docs/evidence/2940/pre-ready-2940.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P5 `E_GATE_SCOPE_UNBOUND`） | dev |

### 5. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 父提交树（`merge-base origin/develop HEAD`）与修后 HEAD 各跑同一 `-run` 集合（4 用例） | `scripts/verify-2940.sh r1`（内部 `git worktree` + `go test -run ... -v`） | `docs/evidence/2940/R1-redgreen.txt` | 13 token 逐条相等 | 红段不红 / 绿段不绿 / `LOCAL_INSERT_ATTEMPT=0` / 码值漂移 |
| R2 | 修后 HEAD（同族 8+ 用例） | `scripts/verify-2940.sh r2` | `docs/evidence/2940/R2-related.txt` | `RELATED_FAIL=0`、`RELATED_OK=1` | 任一 FAIL |
| R3 | 修后 `backend` 模块 | 执行器 r3（`go build ./...` + `go test ./handlers -run '^$'`） | `docs/evidence/2940/R3-build.txt` | 两个 EXIT=0 | 编译失败 |
| R4 | 修后 HEAD 与 `merge-base` 的 diff | 执行器 r4（`git diff --name-only`） | `docs/evidence/2940/R4-scope.txt` | `BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0` | 生产文件被改 |
| R5 | 修后 HEAD 干净树 + 已 push | `pre-ready-check.sh` | `docs/evidence/2940/pre-ready-2940.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 6. 批次 gate 产出（交付物，非合同行）

- 命令（经 `heavy-run.sh`）：`bash scripts/batch-gate.sh --batch 2026-12-03-2940`
- 产物：`docs/evidence/batch/2026-12-03-2940/full-gate.txt`
  （首行 provenance；须为 `FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0`）
- 说明：这是**本单的核心验收**（把 `backend/handlers` 包恢复成全绿，使批次 gate 能产出 0 FAIL）。
  它属于 `docs/evidence/batch/` 交付物，**不放进本单合同行**：行级证据禁止包级/全量套件（E_SUBTASK_GATE），
  而带 `FULL_SUITE_EXIT=` 的产物若落在 `docs/evidence/2940/` 会触发 pre-ready P20（`E_LOCAL_FULL_SUITE`）。
- 若全量套件存在**与本单无关**的既有失败 → 改用 `--baseline origin/develop` 重跑，要求
  `FULL_GATE_NEW_FAILURES=0` 且在 Work Summary 记录 `BASELINE=` 与失败清单；禁止把回归失败写成本单通过。
- 下游 Issue 的 `### Batch Gate Reference` 可直接引用该文件的 `source/source_tree/result/timeout`。

### 7. Artifact Provenance

- 文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2940/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/2940/R1-redgreen.txt`
  - `docs/evidence/2940/R2-related.txt`
  - `docs/evidence/2940/R3-build.txt`
  - `docs/evidence/2940/R4-scope.txt`
  - `docs/evidence/2940/pre-ready-2940.json`
- 交付物（非合同行）：`docs/evidence/batch/2026-12-03-2940/full-gate.txt`
- 自由产物（非合同产物，供人读）：`docs/evidence/2940/evidence.json`、`docs/evidence/2940/plan.md`、
  `docs/evidence/2940/work-summary.md`、`docs/evidence/2940/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | 父树红 / HEAD 绿的真实 `go test -run` 回放 + `t.Logf` 语义 token |
| R2 | runtime | 同族定向回归（`-run` 集合） |
| R3 | build | `go build ./...` + 编译冒烟（`-run '^$'`） |
| R4 | static | diff 作用域（只 `_test.go`） |
| R5 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 修正期望码 `40001 → 40002`（仅「缺失 username」），空白用户名保持 `40001` | `binding:"required"` 先触发；`bindmsg` 为 #2863 权威口径；两条用例语义不同 |
| D2 | 2309 两条用例的 actor 改 `tid == oid`（`merchant_admin`），不改守卫判据本身 | 守卫是 #2766 的修复（不得回退）；用例须模拟「有权限创建者」 |
| D3 | `2309_LocalTx` **必须**注入本地落库失败（Create 回调 + 原子计数 + cleanup）并建可解析商户行 | #2565 D2/D6「名称 ≠ 覆盖」；否则该用例退化为「merchant 未解析」分支 |
| D4 | 2364 CASE 3 只改 step 3 actor，step 1/2 逐字不动；期望 500 文案保持 | 该用例的价值是「根因可复现 + 修复口径可解析 + 无法解析时 500」，三件都不能少 |
| D5 | handlers 包全绿由 `scripts/batch-gate.sh` 产物证明；行级证据不跑包级/全量套件 | E_SUBTASK_GATE + #2651；Gate Scope local 绑 #2450 |
| D6 | 生产代码零改动（R4 钉死）；若修用例必须改生产代码 → 停止并回 Architect（那是另一个 Issue） | 本单是「恢复 gate」不是「改语义」 |
| D7 | 若 #2450 在 `/work` 前关闭 → 批次 gate 交付物仍按 §6 产出并记录（`batch-gate.sh` 不依赖看板状态），P5 按 `--full-gate-cmd` 或 `--no-full-gate` + 理由处理 | 显式失败优先 |
| D8 | `historical_baseline` = 4 条红用例的旧期望（site_admin actor / 40001 / 403 拦截）；`target_semantics` = merchant_admin actor + 40002 + 500 文案 | 本计划锁定 |

### 10. Out of Scope

- 不改 `user_scope_2766.go` 的可见组织判据（#2766 的修复不回退）。
- 不把 `CreateUser` 的 `40002` 改回 `40001`（#2863 口径）。
- 不修 `backend/handlers` 其它包级失败（若有，登记 + 另立 Issue，不在本单扩围）。
- 不新增生产代码分支、不改 HTTP/code 契约。
- 不改 #2766 / #1861 / #2827 等既有守卫与文案。
- 不跑 `build:weapp` / PC 构建（本单后端测试 only）。

### 11. Bug Reflection Matrix

| # | 维度 | 结论 |
|---|---|---|
| B1 | 缺陷现象 | `backend/handlers` 包 4 条用例在 develop 上红 → `scripts/batch-gate.sh` / `gate-wave.sh` 无法产出 0 FAIL |
| B2 | 直接原因 | 用例期望（40001 / site_admin actor / 500）与 #2766 / #2863 变更后的生产语义不一致 |
| B3 | 根因 | 守卫/码表类「跨页面前置」变更只改生产代码，缺少「同族既有用例」回归清单 |
| B4 | 为何没被测试抓到 | 这 4 条就是测试本身；它们不被 CI 全量 gate 阻塞（本地/批次跑）→ 红状态长期存在 |
| B5 | 同类站点扫描 | `grep -rn "user_scope_2766\|createUserScopeViolation" backend/handlers/*_test.go` 只覆盖新建的 `create_user_2766_test.go`；既有 4 条未同步 |
| B6 | 修复口径 | 期望对齐生产语义 + actor 形状修正 + 补「本地落库失败」真实注入（名称=覆盖） |
| B7 | 回归防线 | R1 红绿 + R2 同族集合 + R3 编译冒烟 + R4 只改测试 |
| B8 | 残留风险 | 全量套件若有与本单无关的既有失败 → 需 baseline 差分（§6）；由批次 wave 最终确认 |

### 12. Files（变更文件清单）

- `backend/handlers/user_staff_rollback_2309_test.go`
- `backend/handlers/user_staff_username_only_2366_test.go`
- `backend/handlers/user_staff_merchant_scope_2364_test.go`
- `scripts/verify-2940.sh`
- `docs/evidence/2940/R1-redgreen.txt`
- `docs/evidence/2940/R2-related.txt`
- `docs/evidence/2940/R3-build.txt`
- `docs/evidence/2940/R4-scope.txt`
- `docs/evidence/2940/pre-ready-2940.json`
- `docs/evidence/2940/evidence.json`
- `docs/evidence/2940/plan.md`
- `docs/evidence/2940/work-summary.md`
- `docs/evidence/2940/changed-files.txt`
- `docs/evidence/batch/2026-12-03-2940/full-gate.txt`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

> 全量 `go test ./...` 由批次波次（#2450，`type:batch`）承担；本单另按 §6 产出
> `docs/evidence/batch/2026-12-03-2940/full-gate.txt` 作为「handlers 包已全绿」的直接证据（#2651）。
> 若 #2450 在 `/work` 前关闭 → 按 D7 处理，不静默跳过。

### Workload

- Size: M
- Basis: 3 个测试文件 + 1 个证据执行器（4 个文件）+ 5 条证据行；无 migration、无生产代码改动；批次 gate 一次全量
- Confidence: high

### 13. 部署侧与后续

- 纯测试/工具修复，无部署回评需求。
- 若批次 gate 暴露与本单无关的失败，由 wave 负责人登记新 Issue（不在本单扩围）。

*Model: DeepSeek V4.1 Flash 1017*

