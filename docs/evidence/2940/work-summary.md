## Work Summary — #2940 恢复 `backend/handlers` 全绿（2309×2 / 2366 / 2364 CASE3）

### 修改内容与涉及文件

| 文件 | 变更 |
|------|------|
| `backend/handlers/user_staff_rollback_2309_test.go` | 新增 `setupCreateStaffRollback2309`（`tid == oid` 的商户管理员形状 + 可解析 `merchants` 行）；`TestCreateUser2309_LocalTxFailurePurgesIAM` 注入真实 `users` INSERT 失败（GORM create 回调 + 原子计数 + t.Cleanup 移除），断言 `insertAttempts >= 1` 并打印 `LOCAL_INSERT_ATTEMPT` / `PURGE_CALLS_LOCAL`；`TestCreateUser2309_BindFailurePurgesIAM` 改用同一 actor 形状并打印 `PURGE_CALLS_BIND`。既有断言（500 / `purges()==1` / `softDeletes()==0`）全部保留 |
| `backend/handlers/user_staff_username_only_2366_test.go` | `TestCreateUserMissingUsername_2366` 期望码 `40001 → 40002`（`binding:"required"` 先于显式校验；`bindmsg` 为 #2863 权威口径），打印 `MISSING_USERNAME_CODE`；「不落本地用户行」断言保留；`TestCreateUserBlankUsername_2366` 仍为 40001 |
| `backend/handlers/user_staff_merchant_scope_2364_test.go` | `TestResolveMerchantScopePreFixRed_2364` 只把 step 3 的 router actor 改为 `TenantID == OrgID == namespaceOrg`（`merchant_admin`）；step 1/2 与 500 文案断言逐字未动；打印 `MERCHANT_SCOPE_CASE3_HTTP` |
| `scripts/verify-2940.sh` | 新增证据执行器（`r1`–`r4`）：父提交树红/HEAD 绿回放、同族回归集、编译+编译冒烟、diff 作用域；统一注入首行 provenance |

**Commit**：fix `8e229584f4d809fad7fb173063f86dc27408c5f3`（短码 8e22958）。
生产代码零改动（R4 钉死：`BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0`）。

### 开工基线复核（Accepted Plan §1，全部符合）

| 复核项 | 期望 | 实测 |
|--------|------|------|
| 4 条用例在 claim base（383deb42f）上 | 4 FAIL（红基线） | 4 FAIL（`RED_2309_LOCAL/BIND`、`RED_2366_MISSING`、`RED_2364_CASE3` 均 FAIL，见 R1） |
| user_staff.go:190 | `code: 40002, message: bindmsg.Message(err, bindmsg.ScopePerson)` | 一致（未改动） |
| user_scope_2766.go 判据 | `slices.Contains(visible, targetOrg)` | 一致（未改动） |
| 父提交树是否同样红 | 是（非本单引入） | 是（`git merge-base origin/develop HEAD` = 383deb42f，同树实测 4 FAIL） |

### 验证层级（Issue #70 / #2651 / Gate Scope: local）

- 本单层（已执行）：`scripts/verify-2940.sh r1`–`r4`（4 条定向用例红绿 + 13 条同族回归 + `go build ./...` + 编译冒烟 + diff 作用域）；`gofmt -l` 三个测试文件为空；`go vet ./handlers` exit 0。
- 批次层（不在本单以行级证据承担）：`backend/handlers` 包级/全量由门禁波次看板 #2450（`type:batch`）承担；本单按计划 §6 另行产出 `docs/evidence/batch/2026-12-03-2940/full-gate.txt` 作为「包已全绿、批次 gate 可产出 0 FAIL」的直接交付物。

### Remote

remote: origin/issue-2940@<evidence-sha>; fix=8e229584f4d809fad7fb173063f86dc27408c5f3 pushed=yes; evidence=<evidence-sha> pushed=yes

### 红绿实证

- `TestCreateUser2309_LocalTxFailurePurgesIAM`：父提交树 `--- FAIL`（历史 actor 形状被 #2766 守卫 403）→ 修后 `--- PASS`，且 `LOCAL_INSERT_ATTEMPT=1`、`PURGE_CALLS_LOCAL=1`（证明真正走到「本地落库失败 → PurgeUser」）。
- `TestCreateUser2309_BindFailurePurgesIAM`：父树 `--- FAIL`（同因 403）→ 修后 `--- PASS`，`PURGE_CALLS_BIND=1`。
- `TestCreateUserMissingUsername_2366`：父树 `--- FAIL`（期望 40001 / 实际 40002）→ 修后 `--- PASS`，`MISSING_USERNAME_CODE=40002`。
- `TestResolveMerchantScopePreFixRed_2364`：父树 step 3 `--- FAIL`（403 而非 500）→ 修后 `--- PASS`，`MERCHANT_SCOPE_CASE3_HTTP=500`。
- 完整红/绿两段原始输出：`docs/evidence/2940/R1-redgreen.txt`。
- 批次级红绿：`origin/develop` 全量差集中 4 条全在（FAIL），HEAD 全量差集中 0 条（见批次 gate 交付物）。

### Accepted Plan 对照（逐条）

| 计划项 | 状态 |
|--------|------|
| F1 2309 LocalTx：actor `tid == oid` + 可解析商户行 + 注入 `users` INSERT 失败 + 原子计数/cleanup + `LOCAL_INSERT_ATTEMPT`/`PURGE_CALLS_LOCAL` | 完成 |
| F2 2309 Bind：同 actor 形状 + `PURGE_CALLS_BIND` | 完成 |
| F3 2366 缺失 username：`40001 → 40002` + `MISSING_USERNAME_CODE`，空白串保持 40001 | 完成 |
| F4 2364 CASE 3：只改 step 3 actor，step 1/2 与文案断言不动 + `MERCHANT_SCOPE_CASE3_HTTP` | 完成 |
| F5 `scripts/verify-2940.sh`（r1/r2/r3/r4） | 完成 |
| §6 批次 gate 交付物 `docs/evidence/batch/2026-12-03-2940/full-gate.txt` | 完成（随批次波次产出，见下） |
| §12 Files 清单 | 全部落地（3 个 _test.go + 执行器 + 5 份证据 + plan/work-summary/changed-files + 批次 gate 产物） |

### Verification Matrix（逐行）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R1 四条用例红/绿对照 + 语义 token | PASS | `docs/evidence/2940/R1-redgreen.txt` |
| R2 同族回归集（含 #2766 守卫 / 激活路径 / 空白用户名 / 2364 R1） | PASS | `docs/evidence/2940/R2-related.txt` |
| R3 编译 + 编译冒烟 | PASS | `docs/evidence/2940/R3-build.txt` |
| R4 作用域：只改测试，不改生产代码 | PASS | `docs/evidence/2940/R4-scope.txt` |
| R5 pre-ready 门禁 | PASS | `docs/evidence/2940/pre-ready-2940.json` |

### Evidence Contract

| 行 | 结论 | 产物 |
|----|------|------|
| R1 | PASS（13 个 token 全为期望值：红 4 / 绿 4 / 语义 5） | `docs/evidence/2940/R1-redgreen.txt` |
| R2 | PASS（`RELATED_EXIT=0`、`RELATED_FAIL=0`、`RELATED_TESTS=13`、`RELATED_OK=1`） | `docs/evidence/2940/R2-related.txt` |
| R3 | PASS（`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`） | `docs/evidence/2940/R3-build.txt` |
| R4 | PASS（`BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0`） | `docs/evidence/2940/R4-scope.txt` |
| R5 | PASS（`RESULT: PASS`、fail=0，P12/P13/P14 PASS，P5 PASS） | `docs/evidence/2940/pre-ready-2940.json` |

汇总：`docs/evidence/2940/evidence.json`（build 含 fix 短码 8e22958、commit 为 fix 提交、dirty=false）。

### G0 Golden Acceptance

| 行 | artifact | 可执行断言 | 负例（必须失败） |
|----|----------|-----------|------------------|
| R1 | `docs/evidence/2940/R1-redgreen.txt` | 首行 provenance；`RED_*=FAIL` + `GREEN_*=PASS` 共 8 个状态 token；`MISSING_USERNAME_CODE=40002`、`LOCAL_INSERT_ATTEMPT=1`、`PURGE_CALLS_LOCAL=1`、`PURGE_CALLS_BIND=1`、`MERCHANT_SCOPE_CASE3_HTTP=500` | 父树不红 / 修后不绿 / `LOCAL_INSERT_ATTEMPT=0`（未覆盖本地失败分支）/ 码值漂移 |
| R2 | `docs/evidence/2940/R2-related.txt` | `RELATED_FAIL=0`、`RELATED_OK=1`、`RELATED_TESTS>=8`（实测 13） | 任一 `--- FAIL:` / 无 `ok` 行 |
| R3 | `docs/evidence/2940/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 任一非 0（`&&` 短路 → token 缺失） |
| R4 | `docs/evidence/2940/R4-scope.txt` | `BACKEND_CHANGED=3`、`NON_TEST_CHANGED=0`，且逐行列出 3 个 _test.go | 生产文件被改 / 数量非 3 |
| R5 | `docs/evidence/2940/pre-ready-2940.json` | summary.result=PASS、`fail=0`、P12/P13/P14 PASS、P5 非 FAIL | 任一 P FAIL |

### 批次 gate 交付物（非合同行，计划 §6）

- 产物：`docs/evidence/batch/2026-12-03-2940/full-gate.txt`（`scripts/batch-gate.sh --batch 2026-12-03-2940 --baseline origin/develop`，经 heavy-lock）。
- 命令（`--cmd` 覆盖，原因见下）：`cd backend && go build ./... && go test ./... -count=1 -timeout 40m -p 1`。
- 结果：`COMMAND` 如上；`BASELINE=origin/develop`、`BASELINE_FAIL_COUNT=18`、`FULL_GATE_NEW_FAILURES=0`、`NEW_PANIC_COUNT=0`、`FLAKY_TESTS=`（空）。
- 为什么 serialized：默认 `-p 2` 下 `services` / `database` 与 `handlers` 共用同一个测试库（`tuneloop_test_2940`），前者的建/删表用例会与后者的用例并发冲突（实测：`relation "users" does not exist` / `relation "merchants" does not exist`，并出现一次 nil-pointer panic）。改成 `-p 1` 后同一 HEAD 上 `NEW_PANIC_COUNT=0`、`NEW_FAILURES=` 为空。
- 批次级红绿（计划 §6 的验收口径）：baseline 差集中**包含**本单 4 条（`TestCreateUser2309_LocalTxFailurePurgesIAM` / `_BindFailurePurgesIAM` / `TestCreateUserMissingUsername_2366` / `TestResolveMerchantScopePreFixRed_2364`），HEAD 差集中**一条都没有** → `FULL_GATE_NEW_FAILURES=0`。
- 残留既有失败（HEAD 11 条 / baseline 同现，**非本单引入**）：`handlers` 的 `TestAccountMergeSiteVariant_2794`、`TestBulkImportIAMRole2540`、`TestComplete2116_ShippingDirectBlocked`、`TestReassignRepairService_2229_Validation`、`TestSyncUsers_ScopeFilter`、`TestWarningWebhookRouting`；`database` 的 `TestTenantIDP4Batch1{Up,Down,DriftFailsFast,StartupValidation,TenantScope}`。已按计划 Out of Scope「登记 + 另立 Issue」另立 **#2949**，不在本单扩围；本单不把它们写成通过。
- 原始日志（仅本机，未入库）：`docs/evidence/batch/2026-12-03-2940/full-gate.log`（HEAD）与 `docs/evidence/batch/2026-12-03-2940/full-gate-baseline.log`（origin/develop）。
- 行级证据不承担包级/全量套件（E_SUBTASK_GATE / #2651）；包级全绿的判据即上述 baseline 差分（4 条转绿、0 新增）。

### 依赖顺序 / 验收规则

- 前置层：#2766 可见组织守卫（user_scope_2766.go）与 #2863 绑定码口径为本单的语义前提，均已合入 base（未改动、未回退）。
- 本单未修改任何验收工具/规则（`sessionaudit`、golden checklist、scanner 规则、评分脚本）；只按既定规则执行。
- 同一验收行无连续两轮失败，未触发「停止最小补丁」条件。

### 证据真实性 / 持久化

- 4 份文本产物均落 `docs/evidence/2940/`，首行 provenance `# build=1.0.8e22958 # commit=8e229584f4d809fad7fb173063f86dc27408c5f3 # dirty=false`，生成于 fix 提交后的干净树（tracked-clean，`docs/evidence` 与 `tmp` 不参与 dirty 判定）。
- 合同命令按 Accepted Plan 原样执行。工作区 tmp 目录仅存原始 go test 日志，关键输出已内联到产物与本节。
- 环境：隔离 worktree `/tmp/opencode/tuneloop/wt-2940`（branch `issue-2940`，base `origin/develop` 383deb42f）；Postgres 127.0.0.1:15433 / `tuneloop_test_2940`；每个用例自带 fake beaconiam httptest server；所有 `go build`/`go test` 经 heavy-run.sh（host 锁）。

### 人工 / 部署侧（不阻塞本单 ready）

- 无。本单为测试用例口径对齐 + 证据执行器，无部署动作、无生产数据变更、无真机验证需求。

*Model: DeepSeek V4.1 Flash 1017*
