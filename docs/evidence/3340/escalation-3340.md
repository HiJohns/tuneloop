## Plan Gap（执行阻塞）：R1/R2/R3 的「零失败」期望在本节点环境不可达

root_cause: fixture_mismatch
plan_delta: 把 R1/R2/R3 的失败判据从「绝对零失败」改为**同 commit 的串行 vs 分片失败集合差分**（R1 记录 `SERIAL_FAIL_COUNT=<n>`（derived）；R2 用 `SHARDED_FAILDIFF=0` 取代 `HANDLERS_FAIL=0` 的绝对断言，`HANDLERS_FAIL` 改为 derived；R3 已有 `ROUND2_FAILDIFF=0`，`ROUND2_FAIL_COUNT` 改为 derived 并与 R1 相等）。隔离/覆盖类 token（`SHARD_DB_DISTINCT` / `SHARD_COVERAGE_OK` / `TESTS_RUN_EQ_TOTAL` / `SHARD_CLONE_ERROR` / `SHARD_OVERLAP` / `SQLSTATE_57P01_COUNT` / panic=0）全部保持原样。或由 Owner/Ops 先给本节点 provisioning（beaconiam@5561 + namespace/secret `test-ns`/`test-secret-1489`）后维持绿全量；两种方案的选择权在 Architect/Owner。

### 已完成实现（分支 `issue-3340`，已 push）

- `4423a8764` fix(issue-3340)：`PrepareRunDatabase`（ensure+clone 同一 advisory-lock 段，修克隆竞态）、`main_test.go` worker 库名 `<base>_w<k>` + `TEST_DB_NAME`/`TEST_DB_WORKER`、`scripts/gate.sh` 分片执行/聚合/`--print`/离线 `--selftest`、中英文档、`scripts/verify-3340.sh`（r1–r4）。
- `830cf5cae` / `6a6a0c500`：selftest 扫描自己的 fixture 目录；串行失败集合落盘。
- 已自测：`gate.sh --selftest` 8/8 PASS；三个变异体分别被 case 2（去覆盖率校验）/ case 5（去 worker 传递）/ case 7（去内存 clamp）检出；`TUNELOOP_TEST_WORKER` 空/0 → 原库名、`1` → `_w1`、`abc` → FATAL；两 worker 并发 clone 均成功（`tuneloop_test_3340` / `tuneloop_test_3340_w1`）。

### 现象（R1 串行全量，修后 commit `6a6a0c500`，host 锁）

```
FULL_SUITE_EXIT=1
DURATION_SEC=1023
SLOWEST_PKG=tuneloop-backend/handlers
SLOWEST_PKG_SEC=961
SQLSTATE_57P01_COUNT=0
HANDLERS_FAIL=1
```

`--- FAIL:` 共 **11** 条（`grep -E '^--- FAIL:' tmp/serial-diag.log`）：

```
TestConflictCopy2729_TechnicianDuplicate
TestFaceApproveNoDuplicateSecondDoc3328
TestInviteNotificationLabels3061
TestTechnicianProfile_AuditTrail2059
TestTechnicianProfile_CRUD
TestTechnicianProfile_PublicListAndGet
TestTechnicianProfile_PublicList_HidesUnactivatedUser_2228
TestTransferOwnershipLocalSyncSanitized_2592
TestUpdateMemberRole_MultiRoleKept_2475
TestVisibleOrgIDs2849                      (middleware, full-run only)
TestVisibleOrgIDsTechnicianFn3257          (middleware, full-run only)
```

### 证据（可复现）

1. **不是本单引入**：在 claim base `592883227` 的干净 detached worktree（无本单任何改动）用同一 env 跑 3 个失败用例：

```
$ git worktree add --detach /tmp/opencode/tuneloop/base-3340 592883227
$ cd /tmp/opencode/tuneloop/base-3340/backend && \
  POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust \
  TUNELOOP_TEST_DB=tuneloop_test_base3340 TUNELOOP_DB_SIMPLE_PROTOCOL=1 \
  IAM_NAMESPACE=test-ns IAM_SECRET=test-secret-3340 \
  go test ./handlers -run '^(TestTechnicianProfile_CRUD|TestInviteNotificationLabels3061|TestUpdateMemberRole_MultiRoleKept_2475)$' -count=1
--- FAIL: TestInviteNotificationLabels3061 (0.96s)   expected 201, actual 403
--- FAIL: TestUpdateMemberRole_MultiRoleKept_2475 (0.85s) expected 200, actual 502
--- FAIL: TestTechnicianProfile_CRUD (0.70s)        expected 200, actual 500
[SiteOwnerGuard] owner relation lookup failed ... Post "/api/v1/auth/token": unsupported protocol scheme ""
[TechnicianProfile.Create] assign functional role failed ... Post "/api/v1/auth/token": unsupported protocol scheme ""
```

2. **根因是节点缺 IAM**：`services/iam.go` 的 `iamInternalURL = os.Getenv("BEACONIAM_INTERNAL_URL")` 为空 → `NewIAMClient: baseURL=`，客户端把相对路径当 URL 请求 → `unsupported protocol scheme ""`。本机 `env` 无任何 `BEACONIAM_*`，`ss -ltn` 无 `:5561`。

3. **middleware 两例是整轮负载下的偶发**：单独跑 `go test ./middleware -run '^(TestVisibleOrgIDs2849|TestVisibleOrgIDsTechnicianFn3257)$' -count=1 -v` 全绿（`VIS_MISMATCH=0`、`FN_VIS_MISMATCH=0`），单独跑整个 `./middleware` 包也全绿；只在 `go test ./...` 整轮（host 上有其它 agent 并发跑 gate）时失败 → 正是「同 commit 串行 vs 分片差分」能覆盖、而「绝对零失败」覆盖不了的情形。

4. **库相关失败未出现**：本单 runner 导出 `TUNELOOP_TEST_DB=tuneloop_test_3340`，所以 `services`/`database` 的 scratch 用例不会落到不存在的 `tuneloop` 库（#3315 的 6 个库缺失红不出现），这次只有 IAM 一类。

### 节点事实

- `bash ~/.config/opencode/scripts/heavy-exec.sh --check` → `MODE=local`（无远端 heavy 可切）。
- `ss -ltn | grep :5561` → 空；`env | grep '^BEACONIAM'` → 空。
- 本机 SQL 实例（127.0.0.1:15433）无 `beaconiam*` 库，`~/beaconiam` 无本地数据库/二进制（`DB_TYPE=sqlite`、`data/` 为空），启动一个与 `test-ns`/`test-secret-1489` 匹配的 IAM 需要 Owner 授权的 provisioning。
- 建库/改库属红线（需 Owner 授权），Developer 不能自行补。

### 可选方案（各含负例）

**O1（推荐）改为「同 commit 串行 vs 分片」失败集差分**
- R1：`SERIAL_FAIL_COUNT=<n>`（derived，实测正整数，用于后面差分）+ 保留 `SERIAL_GATE_DURATION_SEC` / `SERIAL_HANDLERS_SEC` / `SERIAL_PANIC_COUNT=0` / `SERIAL_SQLSTATE_57P01=0`。
- R2：新增 `SHARDED_FAILDIFF=0`（分片失败集 vs R1 串行失败集，`comm -3` 为空），`HANDLERS_FAIL` / `SHARDED_FAIL_COUNT` 改为 derived，保留 `SHARDED_PANIC_COUNT=0` 与全部隔离 token。
- R3：`ROUND2_FAIL_COUNT` 改为 derived 且等于 R1；`ROUND2_FAILDIFF=0` 语义不变（R2 vs R3）。
- 负例：分片引入新的失败（如互相清表、57P01、clone 竞态）→ 失败集差分为非 0，判红；两片串行 → `SHARD_OVERLAP=0`，判红；丢用例 → `TESTS_RUN_EQ_TOTAL=0`，判红。

**O2 维持绿全量，先 provisioning 本节点**
- 由 Owner/Ops：启动 beaconiam@5561，namespace/secret 对齐 `test-ns`/`test-secret-1489`（或改 `handlers/main_test.go` 的测试默认值——属本单范围外的改动，需单独 Issue）。
- 负例：只建库不起 IAM → 仍是同样 9 红；IAM 起来但 namespace/secret 不匹配 → token 401，仍红。

**O3 换到已 provision 的 heavy 节点**
- 本机 `heavy-exec.sh --check` = `MODE=local`，`ssh work` 解析失败（#3315 已记录同一事实）；需要先修 host-local heavy 配置（跨机器、跨本单范围）。
- 负例：不改配置就宣称「在 heavy 上跑过」= 虚假证据。

### 需要的决策

请 Architect 选择 O1 / O2 / O3 并出 Rev 3：

- O1 需要改 R1/R2/R3 的期望值、负例与 `### Assertions` 的 ID set（新增 `SHARDED_FAILDIFF`，`HANDLERS_FAIL`/`SHARDED_FAIL_COUNT`/`SERIAL_FAIL_COUNT`/`ROUND2_FAIL_COUNT` 转为 derived）；
- O2/O3 只需在 Decision Lock 记录前置条件（且 O2 需 Owner 授权 provisioning）。

实现侧已就绪：`scripts/verify-3340.sh` 的 r2 只需把「失败集差分」从 `--- FAIL:` 行改成 `comm -3` 与 R1 的失败集比较即可，不需要改 `gate.sh` 的分片逻辑。

*Model: DeepSeek V4.1 Flash 1017*
