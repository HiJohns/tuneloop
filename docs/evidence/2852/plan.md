## Accepted Plan — #2852 证据执行器选择器陈旧（零匹配假绿）：选择器对齐 + 零用例守卫（Rev.1）

### 0. 结论与范围

**缺陷链（已逐行只读核对，本机 `develop`）**

1. 每个 `scripts/verify-<N>.sh` 是自带的证据执行器：把 `go test ./<pkg> -run '<selector>' -count=1 -v` 的 stdout `tee` 到 `docs/evidence/<N>/R*.txt`，退出码取 `PIPESTATUS[0]`。
2. `go test -run` 的 selector **零匹配**时，Go 打印 `ok <pkg> [no tests to run]` 并 **exit 0** → 产物没有 `--- PASS:` 行，但执行器仍成功、产物仍像“绿色”。
3. 用例改名后 selector 变成死选择器，而**历史产物仍保留改名前的 PASS 行**（例如 `docs/evidence/2375/R5-update-pending.txt:17 --- PASS: TestUpdateUserPendingRoleErrors_2375`），因此“产物绿”与“今天真的跑过”无法从产物本身区分。
4. #2816（`6c9a5e6ab`）把 `TestUpdateUserPendingRoleErrors_2375` 改名为 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`（`backend/handlers/user_role_assign_2375_test.go:244`），`scripts/verify-2375.sh:11` 的 selector 未跟上 → 第 5 处死选择器。

**本单做三件事（同一机制，同一验收面）**

- **守卫（唯一判据）**：新增 `scripts/go-test-guard.sh`，按 `go test -v` 日志里的 `=== RUN   <Test…>` / `--- PASS:` / `--- FAIL:` 计数判定“是否真的执行了用例”；`TESTS_EXECUTED=0` → 显式 `RESULT: FAIL` + 非 0 退出。任何执行器（含 selector 写错、包被 `TestMain` 早退、用例被删）都不再可能静默假绿。
- **对齐（6 处已证死选择器）**：`scripts/verify-2375.sh`（1 处）、`scripts/verify-2461.sh`（2 处）、`scripts/verify-2454.sh`（3 处）改为指向**现存**用例；`2461` 的两行口径以已合并的 #2546 转让语义为权威（见 §2）。
- **补证（可复现的重生成 + 不可复现的显式阻断）**：`2375 R5`、`2461 R6/R7` 重生成并保留 `--- PASS: <real test>`；`2454 R1–R3` 依赖的 beaconiam 用例**未合入 upstream**（见 §1），执行器改为显式 `INFRA-BLOCKED` + ref 提示，**不**伪造绿、不重写历史产物。

**明确不做**：不改任何业务代码/断言/矩阵期望；不改 `scripts/plan-lint.sh`、`pre-ready-check.sh` 等共享校验器；不重写 `docs/evidence/2454/R1–R3`（不可复现）；不给另外 199 个 `verify-*.sh` 逐个加守卫（见 Out of Scope 与 D4）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，只读） |
|----|----------------------|
| 权威用例清单来源 | `backend/**/*_test.go` 的 `^func (Test|Benchmark)…`；selector 的**首个 `/` 段**必须是已存在的函数名（子用例段由运行期守卫判定） |
| 死选择器 #1 | `scripts/verify-2375.sh:11` `TEST='^TestUpdateUserPendingRoleErrors_2375$'`；现存实现为 `backend/handlers/user_role_assign_2375_test.go:244 TestUpdateUserUnknownStatusKeepsRoleErrors_2375`（#2816 改名） |
| 死选择器 #2/#3 | `scripts/verify-2461.sh:116` `^TestUpdateMerchantAdminDemoteFailureCompensates_2461$`、`:121` `^TestUpdateMerchantAdminBindFailureVisible_2461$`；#2546（`ad53b408f`）把绑+降级口径换成转让，现存用例为 `member_role_iam_fail_2461_test.go:325 TestUpdateMerchantAdminTransferReplacesBindDemote_2461` 与 `:359 TestUpdateMerchantAdminTransferFailureVisible_2461`（旧名已不存在） |
| 死选择器 #4–#6 | `scripts/verify-2454.sh:72` `^TestAuthorizationCodeGrant_BoundOrgContext_500$`、`:84` `^TestAuthorizationCodeGrant_LegacyCodeMultiOrg_OrgNotSelected_500$`、`:95` `^(TestSelectOrg_BindsCodeAndIsExchangeable_500|TestSelectOrg_RejectsForeignCode_500)$`。这些用例只存在于 beaconiam 分支 `origin/fix/500-code-org`（`1075fbd fix(auth): bind organization context to authorization codes (#500)`）：`git -C <beaconiam> merge-base --is-ancestor 1075fbd origin/main` = **非 0**，`git grep` 在 `origin/main` 与 `origin/fix/2708-*` 均 0 命中 → **无法映射到现存用例** |
| 零匹配行为证据 | 本地 `go test` 对无匹配 selector 输出 `ok <pkg> [no tests to run]`（exit 0），产物无 `--- PASS:`；这是本类假绿的机制来源 |
| 历史产物 | `docs/evidence/2375/R5-update-pending.txt`、`docs/evidence/2461/R6-merchant-compensate.txt`、`docs/evidence/2461/R7-merchant-bind-pending.txt` 均含改名/换语义**之前**的 `--- PASS: TestUpdate…` 行（2026-11-29 生成）→ 必须由本单按当前用例重生成，否则产物与代码不一致 |
| 测试库前置 | 重生成需要真实 PG：`verify-2375.sh` 默认 `127.0.0.1:15433/tuneloop_user`、`verify-2461.sh` 默认 `127.0.0.1:25432`；均可用 `POSTGRES_*` / `TUNELOOP_TEST_DB` 覆盖。库不可达时仓库口径是**硬失败**（`testfixtures.SetupTestDB` / `require.NoError`，禁 skip）→ 守卫会看到 `TESTS_EXECUTED=0`，同样判 FAIL（不会假绿） |
| 重命令 | `go build ./...`、`go test` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`bash -n`、`grep`、`test -f` 为秒级轻命令 |
| 抽取/扫描工具前置 | 选择器清点用**一次性只读脚本**（review 时用 `tmp/scan_runsels4.py` 等价逻辑）：只接受 `-run` 参数位的字面量与同文件变量/函数入参；`--- PASS:` 形状的输出匹配串、整条命令行字符串一律排除（实测 113 条噪声 → 6 条真陈旧）。本单不把该扫描器落库（D4） |
| 损坏输入拒绝 | 产物缺 `=== RUN` 且缺 `--- PASS:`/`--- FAIL:` → 守卫判 `TESTS_EXECUTED=0`；产物首行 provenance 非 `# build=1.0.… # dirty=false` → 该行证据无效（重跑） |
| 盲区登记 | beaconiam 侧实现（#500）不在本仓；本单只能让执行器**显式失败**并给出 ref 提示，不能替上游补测试 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `scripts/verify-2375.sh:11`（#2375 R5） | selector `^TestUpdateUserPendingRoleErrors_2375$` | `^TestUpdateUserUnknownStatusKeepsRoleErrors_2375$` | #2816 改名，用例语义一致（pending 用户改角色失败仍 200 + `role_errors`，本地 role 已更新），仅名字变化 → 断言不变 |
| `scripts/verify-2461.sh` R6 行 | selector `…DemoteFailureCompensates_2461`；token `STATUS=502`、`MSG_CONTAINS=旧管理员降级失败`、`IAM_UNBIND_CALLS=1`、`ADMIN_UID_UNCHANGED=1`（bind+demote 补偿语义） | selector `…TransferReplacesBindDemote_2461`；token `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`IAM_ROLE_CALLS=0` | #2546 已把「换所有人」改为单事务转让（本单以该已合并实现/测试为权威口径，`historical_baseline → target_semantics`；不改 #2546 合同） |
| `scripts/verify-2461.sh` R7 行 | selector `…BindFailureVisible_2461`；token `STATUS=200`、`ADMIN_PENDING=true`、`ADMIN_SYNC_WARNING=1`（本地先改、IAM 待确认半态） | selector `…TransferFailureVisible_2461`；token `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1` | 同上：#2546 明确「转让全成败、无半态」，`admin_sync_warning` 字段已随该路径移除 |
| `scripts/verify-2454.sh` R1–R3 | 直接跑 beaconiam 的 `_500` 用例 | **不翻转**：断言与 selector 原样保留，新增前置校验（用例必须存在于当前 beaconiam 检出）与零用例守卫；缺失 → `INFRA-BLOCKED` | 上游未合入时不伪造绿；重指向会改写 #2454 的证据语义（不在本单授权内） |

**合计翻转：3 处**（2375 R5 selector、2461 R6 语义、2461 R7 语义）；2454 不翻转，只加前置与守卫。

## 3. 实现要点（逐项，含验证方式）

### 3.1 守卫 `scripts/go-test-guard.sh`（唯一判据）

```
用法
  source scripts/go-test-guard.sh && gtg_require_ran <log-file> <label>
  bash scripts/go-test-guard.sh --log <log-file>          # 单文件判定
  bash scripts/go-test-guard.sh --self-test               # 合成红绿自检（供 R1）
判据（全部来自日志，不猜）
  RUN  = grep -cE '^===\s+RUN\s+(Test|Example|Benchmark)' <log>
  TERM = grep -cE '^(\s*)?---\s+(PASS|FAIL|SKIP):\s' <log>
  TESTS_EXECUTED = RUN > 0 ? RUN : (TERM > 0 ? TERM : 0)
  TESTS_EXECUTED = 0 → 打印 `TESTS_EXECUTED=0` + `# RESULT: FAIL` + 非 0 返回
  TESTS_EXECUTED > 0 → 打印 `TESTS_EXECUTED=<n>`（不改变调用方原本的 go test 退出码语义）
```

- `--self-test`：用两段合成日志——`ok tuneloop-backend/handlers [no tests to run]`（应判 FAIL）与 `=== RUN TestX` / `--- PASS: TestX`（应判 PASS）——打印 `ZERO_TESTS_FAIL=1`、`REAL_TESTS_PASS=1`、`SELFTEST=PASS`。
- **验证**：R1（守卫自检红绿）。

### 3.2 `scripts/verify-2375.sh`（对齐 + 守卫）

- `:11` selector → `^TestUpdateUserUnknownStatusKeepsRoleErrors_2375$`。
- `go test … | tee "$ART"` 之后：`rc=${PIPESTATUS[0]}`；`gtg_require_ran "$ART" "2375-r5" || { echo 'RESULT: FAIL' >> "$ART"; exit 1; }`；随后保留原 `exit "$rc"` 语义。
- **验证**：R2（重生成 `docs/evidence/2375/R5-update-pending.txt`）。

### 3.3 `scripts/verify-2461.sh`（对齐 + token 口径 + 守卫）

- R6：selector → `^TestUpdateMerchantAdminTransferReplacesBindDemote_2461$`；`require_tokens` 改为 `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`。
- R7：selector → `^TestUpdateMerchantAdminTransferFailureVisible_2461$`；`require_tokens` 改为 `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`。
- `run_pkg_test` 之后统一 `gtg_require_ran "$LOG" "<mode>"`（覆盖 r1–r10，含本次新增的两行）。
- **验证**：R3（R6）、R4（R7）、R7（R5 回归，证明守卫不误伤绿色行）。

### 3.4 `scripts/verify-2454.sh`（前置 + 守卫，不伪造绿）

- `require_beaconiam` 增加锚点校验：
  ```
  git -C "$BEACONIAM_DIR" grep -q 'func TestAuthorizationCodeGrant_BoundOrgContext_500' HEAD -- . \
    || { echo "INFRA-BLOCKED: beaconiam#500 authorization-code tests absent at $BEACONIAM_COMMIT"; \
         echo "BEACONIAM_REF_HINT=origin/fix/500-code-org"; exit 3; }
  ```
- `run_iam_test` / `run_handler_test` 的 `tee` 之后加 `gtg_require_ran "$art" "<mode>"`；零用例一律 FAIL。
- **验证**：R5（在当前检出上产出 `INFRA-BLOCKED` 或真 PASS，且**绝不**产出 `[no tests to run]` 的“绿”）。

### 3.5 证据执行器 `scripts/verify-2852.sh`

模式 `r1`–`r7`，逐行写 `docs/evidence/2852/R*.txt`，末行 `RESULT: PASS|FAIL`；`r2/r3/r4` 同时重写对应历史产物并以 `SOURCE_ARTIFACT=` 标注来源；`r7` 里的构建/测试经 `scripts/heavy-run.sh`。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫红绿（零匹配必须 FAIL，真用例必须 PASS） | `scripts/go-test-guard.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r1` | 合成日志：`[no tests to run]` vs `=== RUN`+`--- PASS:` | 证据执行器（bash） | `ZERO_TESTS_FAIL=1`、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`、`SELFTEST=PASS` | R1 |
| R2 2375 R5 选择器对齐 + 重生成 | `scripts/verify-2375.sh`、`docs/evidence/2375/R5-update-pending.txt` | `bash scripts/verify-2852.sh r2` | 修后 HEAD + 真实测试库 | 后端（handlers） | `SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`、`TESTS_EXECUTED>=1`、`OLD_TEST_NAME_ABSENT=1` | R2 |
| R3 2461 R6 转让语义对齐 + 重生成 | `scripts/verify-2461.sh`、`docs/evidence/2461/R6-merchant-compensate.txt` | `bash scripts/verify-2852.sh r3` | 修后 HEAD + 真实测试库 | 后端（handlers） | `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`TESTS_EXECUTED>=1`、`REAL_PASS_LINE=1` | R3 |
| R4 2461 R7 转让失败对齐 + 重生成 | `scripts/verify-2461.sh`、`docs/evidence/2461/R7-merchant-bind-pending.txt` | `bash scripts/verify-2852.sh r4` | 修后 HEAD + 真实测试库 | 后端（handlers） | `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`TESTS_EXECUTED>=1`、`REAL_PASS_LINE=1` | R4 |
| R5 2454 前置阻断（不伪造绿） | `scripts/verify-2454.sh` | `bash scripts/verify-2852.sh r5` | 当前 beaconiam 检出（不含 #500 用例） | 证据执行器（bash + beaconiam 检出） | `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0` | R5 |
| R6 选择器清点（6 死选择器归零 + 5 新选择器可解析） | `scripts/verify-2375.sh`、`scripts/verify-2454.sh`、`scripts/verify-2461.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r6` | 修后工作树（静态扫描） | 仓库（bash + grep） | `STALE_SELECTORS=0`、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`、`INVENTORY_OK=1` | R6 |
| R7 语法/构建/绿色行回归 | `scripts/go-test-guard.sh`、`scripts/verify-2375.sh`、`scripts/verify-2461.sh`、`scripts/verify-2454.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r7` | 修后干净工作树（重命令经 `heavy-run.sh`） | 后端 + 仓库 | `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`、`TESTS_EXECUTED>=1` | R7 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 合成日志 A：`ok  tuneloop-backend/handlers  0.01s [no tests to run]`；合成日志 B：`=== RUN   TestSynthetic` + `--- PASS: TestSynthetic (0.00s)` + `ok  tuneloop-backend/handlers` | `bash scripts/verify-2852.sh r1`（守卫自检） | `docs/evidence/2852/R1-guard-selftest.txt` | 首行 provenance（`# build=1.0.<fix> # commit=<fix> # dirty=false`）；`ZERO_TESTS_FAIL=1`（日志 A 判 FAIL）、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`（日志 B 判 PASS）、`SELFTEST=PASS`、末行 `RESULT: PASS` | 日志 A 被判 PASS（`ZERO_TESTS_FAIL` 不为 1 或 `ZERO_TESTS_EXIT` 为 0）；日志 B 判 FAIL（守卫误伤绿色日志）→ FAIL |
| R2 | 修后 HEAD；`TUNELOOP_TEST_DB=tuneloop_test_verify2375`；真实 PG（`POSTGRES_*` 或 15433） | `bash scripts/verify-2852.sh r2`（内部跑 `verify-2375.sh r5-pending`，入口 `PUT /api/users/:id`（`StaffHandler.UpdateUser`）的角色变更分支） | `docs/evidence/2852/R2-2375-r5.txt` | `SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`（存在 `--- PASS: TestUpdateUserUnknownStatusKeepsRoleErrors_2375`）、`TESTS_EXECUTED>=1`、`OLD_TEST_NAME_ABSENT=1`、`SOURCE_ARTIFACT=docs/evidence/2375/R5-update-pending.txt`、`RESULT: PASS`；同时 `docs/evidence/2375/R5-update-pending.txt` 含同一 `--- PASS:` 行 | 产物仍出现 `TestUpdateUserPendingRoleErrors_2375`（旧名）或 `TESTS_EXECUTED=0` 却 `RESULT: PASS`（假绿）→ FAIL |
| R3 | 修后 HEAD；`TUNELOOP_TEST_DB=tuneloop_test_2461`；真实 PG | `bash scripts/verify-2852.sh r3`（`verify-2461.sh r6`，入口 `PUT /api/merchants/:id`（`MerchantHandler.UpdateMerchant` → IAM `/transfer-ownership`）） | `docs/evidence/2852/R3-2461-r6.txt` | `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`TESTS_EXECUTED>=1`、`REAL_PASS_LINE=1`（`--- PASS: TestUpdateMerchantAdminTransferReplacesBindDemote_2461`）、`SOURCE_ARTIFACT=docs/evidence/2461/R6-merchant-compensate.txt` | 产物出现旧口径 `MSG_CONTAINS=旧管理员降级失败` 或 `ADMIN_PENDING=true`（说明仍在跑旧语义）；或 `TESTS_EXECUTED=0` → FAIL |
| R4 | 同 R3 夹具，`transferStatus=500` | `bash scripts/verify-2852.sh r4`（`verify-2461.sh r7`） | `docs/evidence/2852/R4-2461-r7.txt` | `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`TESTS_EXECUTED>=1`、`REAL_PASS_LINE=1`（`--- PASS: TestUpdateMerchantAdminTransferFailureVisible_2461`）、`SOURCE_ARTIFACT=docs/evidence/2461/R7-merchant-bind-pending.txt` | 产物为旧口径 `STATUS=200`/`ADMIN_PENDING=true`；或 `TESTS_EXECUTED=0` → FAIL |
| R5 | 当前 beaconiam 检出（`BEACONIAM_DIR`，HEAD 不含 `TestAuthorizationCodeGrant_BoundOrgContext_500`） | `bash scripts/verify-2852.sh r5`（`verify-2454.sh r1`） | `docs/evidence/2852/R5-2454-precondition.txt` | `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0`、`RESULT: PASS`（对“显式失败”这一契约 PASS） | 产物出现 `ok\tuneloop…[no tests to run]` 且 `OUTCOME` 非 `INFRA-BLOCKED`（假绿）；或 `verify-2454.sh` 以 0 退出但用例数为 0 → FAIL |
| R6 | 修后工作树；清点范围 = `scripts/verify-{2375,2454,2461}.sh` 的 `-run` 入参字面量；权威用例名 = `backend/**/*_test.go` | `bash scripts/verify-2852.sh r6`（静态清点） | `docs/evidence/2852/R6-selector-inventory.txt` | `STALE_SELECTORS=0`（`TestUpdateUserPendingRoleErrors_2375`、`TestUpdateMerchantAdminDemoteFailureCompensates_2461`、`TestUpdateMerchantAdminBindFailureVisible_2461`、3 个 `_500` beaconiam selector 均 0 命中）、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`（每个新 selector 首段能在 `backend/**/*_test.go` 找到 `func`）、`INVENTORY_OK=1` | 任一死选择器仍在 `scripts/` 命中（`STALE_SELECTORS` 非 0）；新 selector 首段无对应 `func Test*`（`NEW_SELECTORS_RESOLVED` 小于 5）→ FAIL |
| R7 | 修后干净工作树（5 个脚本文件） | `bash scripts/verify-2852.sh r7`（`bash -n` × 5 + `go build ./...` + `verify-2461.sh r5` 回归） | `docs/evidence/2852/R7-build.txt` | `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`（`--- PASS: TestUpdateMemberRoleTemplateErrorsVisible_2461`）、`TESTS_EXECUTED>=1`、`RESULT: PASS` | `bash -n` 任一新/改脚本语法错误；构建非 0；回归行零用例（守卫应判 FAIL，不得静默通过）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：7 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2852)` 提交；`docs/evidence/2852/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **title/section order**：每份 artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`R2/R3/R4` 段序固定 `SOURCE_ARTIFACT=` → token 组 → `TESTS_EXECUTED` → `RESULT`。
- **row count**：`R6` 的 `STALE_SELECTORS` 明细行 = 6（全部 `HITS=0`）；`NEW_SELECTORS_RESOLVED` 明细行 = 5。
- **ID set**：`R2` 的 `SELECTOR` 值逐字等于 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`；`R3/R4` 的 selector 值逐字等于对应 `…_2461` 现名。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>/<固定枚举>/用例名`。
- **derived values**：`TESTS_EXECUTED` 由守卫对日志计数得出，不得由断言文本推断；`REAL_PASS_LINE` 由 `grep -c -- '--- PASS: <Name>'` 得出。
- **negative**：见 G0 各行 negative 列；每条都以 token/退出码形式固定（不得只写在散文里）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 产物“绿”但实际零用例执行 | 用例改名后跑旧 selector | `go test -run` 零匹配 exit 0 | 执行器只看退出码，无“跑了几个”断言 | 全部 `go test -run` 型 verify 脚本 | 共享守卫 + 3 个执行器接线 | `ZERO_TESTS_FAIL=1` | R1 自检常驻 |
| 2375 R5 假绿 | #2816 改名 | selector 未随改名更新 | 无“selector 命中数”证据 | 2461 R6/R7 | selector 对齐 + 守卫 | `OLD_TEST_NAME_ABSENT=1` | R6 清点 |
| 2461 R6/R7 语义漂移（旧绑+降级口径） | #2546 改转让语义 | 执行器 token 停在旧合同 | 无“当前合同 token 集合”校验 | 其它被新 Issue 翻转历史的 verify 脚本 | 以 #2546 为权威重写 token | `STATUS=200`/`502` 双向 | R3/R4 |
| 2454 R1–R3 依赖上游未合入用例 | beaconiam#500 只在 `fix/500-code-org` | 执行器不校验上游夹具存在 | 无“上游锚点存在性”前置 | 任意跨仓 verify 脚本 | 前置 `INFRA-BLOCKED` + 守卫 | `FAKE_GREEN=0` | R5 |
| 守卫误伤（有 `--- PASS:` 无 `=== RUN` 的缓存/非 verbose 日志） | `-v` 被去/`ok (cached)` | 只按单一来源计数 | 无合成日志自检 | 全部接入脚本 | `RUN` 与 `TERM` 双来源取大 | `REAL_TESTS_PASS=1` | R1 合成日志 B |
| 只修 2375 漏掉同批死选择器 | 按 Issue 逐个打补丁 | 无统一清点 | 无全量 selector 清单 | 2461/2454 | 一次性清点 + R6 固化 | `STALE_SELECTORS=0` | R6 |
| 守卫接入破坏原本绿色行 | 改造 `run_pkg_test`/`tee` 管道 | `PIPESTATUS` 被新语句覆盖 | 无“绿色行回归”断言 | 2461 r1–r10 | 保留 `PIPESTATUS` + 回归行 | `R5_REGRESSION_PASS=1` | R7 |
| 重生成时脏树导致 provenance 失效 | 直接在工作树跑 | `dirty=true` 产物不可作证 | 无 provenance 断言 | 全部证据 | 提交后再生成 + `dirty=false` 断言 | 首行 `dirty=false` | G0 headers |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 「零用例」唯一判据 = 运行期日志计数（`=== RUN` / `--- PASS:` / `--- FAIL:`），实现只放 `scripts/go-test-guard.sh`；**不**引入静态 AST/正则扫描器作为门禁 | Architect | 本计划接受即锁定 | 静态扫描实测 113 条噪声（命令串、`--- PASS:` 正则、子用例路径），误报会让 gate 长期红 → 回 Architect |
| D2 `2461 R6/R7` 的口径以已合并 #2546 的转让语义为权威（`target_semantics`），同步改必需 token；不改 #2546 的实现与合同 | Architect | 本计划接受即锁定 | 若坚持旧 token，则该行永远无法 PASS（用例里已无 `admin_pending` 半态）→ 必须回 Architect 重新裁定历史证据口径 |
| D3 `2454 R1–R3` 不重指向、不重生成：beaconiam#500 用例未合入 upstream，执行器改为 `INFRA-BLOCKED` + `BEACONIAM_REF_HINT`；历史 artifact 保留原样 | Architect | 本计划接受即锁定 | 若强行重指向到 `TestSelectOrg_*`（现名），会改变 #2454 的验收语义（OID/TID/ROLE token 不再输出）→ 等于伪造新合同 |
| D4 守卫只接入本单 3 个执行器；其余 199 个 `verify-*.sh` 的同类风险**不在本单**逐个改造，只由 R6 固化本次已证的 6 处 | Architect | 本计划接受即锁定 | 全量改造会让本单变成 200 文件级改动；未覆盖的脚本一旦改名，仍可能假绿（由后续按需接入守卫，见 Out of Scope） |
| D5 全量 `go test ./...` 不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向用例 + 守卫自检 | Architect + Owner | Gate-Board #2450 必须 OPEN 且 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D6 不拆分本单：同一机制（零用例守卫）+ 3 个执行器 + 3 份产物重生成，拆分会让“守卫”与“对齐”分开验收而互相等待 | Architect | 本计划接受即锁定 | 若审计要求拆分，需先给出「守卫先行、选择器后行」的中间验收面（当前无法证明守卫确实拦住真选择器） |
| D7 重生成产物必须在 `fix(issue-2852)` 提交之后、干净树上执行（`dirty=false`）；禁止只改 artifact 文本冒充 | Architect | 本计划接受即锁定 | 旧产物与代码不一致会再次造成“绿但失效”的证据 → P14/G0 headers 判 FAIL |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2852 --summary-file tmp/pre-ready-2852-summary.md --changed-files tmp/pre-ready-2852-changed.txt --evidence-file docs/evidence/2852/evidence.json --report docs/evidence/2852/pre-ready-2852.json`
- 行级验证：`bash scripts/verify-2852.sh r1 r2 r3 r4 r5 r6 r7`（逐行 PASS/FAIL，产物落 `docs/evidence/2852/`）。
- 全量回归不在本单行级执行（#2651）：`go build ./...` + 定向用例 + 守卫自检在本单，全量由 develop 批次日看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单只改仓库脚本与证据产物；不触碰预生产/生产）。

## Out of Scope

- **其余 `verify-*.sh` 的守卫接入**：仓库共 202 个 `verify-*.sh`，本单只接入 2375/2454/2461 三个执行器（D4）；其余脚本的同类风险按需另立 Issue，不在本单扩张。
- **静态选择器扫描器落地**（例如把 `tmp/scan_runsels4.py` 的等价逻辑做成 `scripts/check-verify-selectors.sh` 并接进 pre-ready）：实测噪声 113:6，需人工判定，不进入本单门禁。
- **beaconiam#500 的实现/合入**（外部仓库 `HiJohns/beaconiam`，`origin/fix/500-code-org`）：本单只让 tuneloop 侧执行器显式失败并给出 ref 提示。
- **重生成 `docs/evidence/2454/R1–R3`**：上游用例未合入，不可复现；保留历史产物原样（D3）。
- **前端/UI 型 verify 脚本**（`verify-2502.sh` 等 node/UI runner）：不是 `go test -run` 选择器，不在本单范围。
- **业务代码、断言、既有矩阵期望**：本单不修改任何 `backend/**`、`frontend-*/**` 源码或测试；`2461 R6/R7` 的 token 变更是执行器对齐已合并合同，不改用例本身。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2852.sh r1` | `docs/evidence/2852/R1-guard-selftest.txt` | exit 0 且含 `ZERO_TESTS_FAIL=1`、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`、`SELFTEST=PASS`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | 零匹配合成日志被判 PASS；或真用例日志被判 FAIL → FAIL | dev |
| R2 | `bash scripts/verify-2852.sh r2` | `docs/evidence/2852/R2-2375-r5.txt` | exit 0 且含 `SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`、`OLD_TEST_NAME_ABSENT=1`、`SOURCE_ARTIFACT=docs/evidence/2375/R5-update-pending.txt`、`RESULT: PASS` | PASS（5 项 token 全为期望值） | 产物含旧用例名；或 `TESTS_EXECUTED=0` 仍 `RESULT: PASS` → FAIL | dev |
| R3 | `bash scripts/verify-2852.sh r3` | `docs/evidence/2852/R3-2461-r6.txt` | exit 0 且含 `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`REAL_PASS_LINE=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 出现旧口径 `ADMIN_PENDING=true` 或 `MSG_CONTAINS=旧管理员降级失败`；或零用例仍 PASS → FAIL | dev |
| R4 | `bash scripts/verify-2852.sh r4` | `docs/evidence/2852/R4-2461-r7.txt` | exit 0 且含 `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`REAL_PASS_LINE=1`、`RESULT: PASS` | PASS（5 项 token 全为期望值） | `STATUS=200`（旧半态语义）或零用例仍 PASS → FAIL | dev |
| R5 | `bash scripts/verify-2852.sh r5` | `docs/evidence/2852/R5-2454-precondition.txt` | exit 0 且含 `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | 零匹配却报 PASS（`FAKE_GREEN=1`）；或 `OUTCOME` 非 `INFRA-BLOCKED` → FAIL | dev |
| R6 | `bash scripts/verify-2852.sh r6` | `docs/evidence/2852/R6-selector-inventory.txt` | exit 0 且含 `STALE_SELECTORS=0`、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`、`INVENTORY_OK=1`、`RESULT: PASS` | PASS（5 项 token 全为期望值） | 任一死选择器仍命中；或新 selector 无对应 `func` → FAIL | dev |
| R7 | `bash scripts/verify-2852.sh r7` | `docs/evidence/2852/R7-build.txt` | exit 0 且含 `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`、`RESULT: PASS` | PASS（4 项 token 全为期望值） | `bash -n` 非 0、构建非 0、回归行零用例 → FAIL | dev |

### Files（变更文件清单）

- `scripts/go-test-guard.sh`
- `scripts/verify-2852.sh`
- `scripts/verify-2375.sh`
- `scripts/verify-2461.sh`
- `scripts/verify-2454.sh`
- `docs/evidence/2375/R5-update-pending.txt`
- `docs/evidence/2461/R6-merchant-compensate.txt`
- `docs/evidence/2461/R7-merchant-bind-pending.txt`
- `docs/evidence/2852/plan.md`
- `docs/evidence/2852/R1-guard-selftest.txt`
- `docs/evidence/2852/R2-2375-r5.txt`
- `docs/evidence/2852/R3-2461-r6.txt`
- `docs/evidence/2852/R4-2461-r7.txt`
- `docs/evidence/2852/R5-2454-precondition.txt`
- `docs/evidence/2852/R6-selector-inventory.txt`
- `docs/evidence/2852/R7-build.txt`
- `docs/evidence/2852/evidence.json`
- `docs/evidence/2852/pre-ready-2852.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 合成日志驱动守卫自检（零匹配 FAIL / 真用例 PASS） |
| R2 | runtime | 真实 PG + 现存用例（2375 R5 重生成） |
| R3 | runtime | 真实 PG + 现存用例（2461 R6 转让语义） |
| R4 | runtime | 真实 PG + 现存用例（2461 R7 转让失败） |
| R5 | runtime | 执行器在当前 beaconiam 检出的显式阻断行为（退出码 + token） |
| R6 | static | 选择器清点（grep + 函数名解析，无运行期） |
| R7 | runtime | `bash -n` + 构建 + 绿色行回归 |

### Workload

- Size: M
- Basis: 5 个脚本文件（1 个新守卫 + 1 个新证据执行器 + 3 个执行器改造）+ 3 份历史产物重生成 + 7 份新证据产物 + `evidence.json`；无 migration、无业务代码、无跨仓改动
- Confidence: high（死选择器与现名一一对应已在仓库内逐行核对；守卫判据只依赖 `go test -v` 输出格式）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2852/R1-guard-selftest.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R2-2375-r5.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R3-2461-r6.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R4-2461-r7.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R5-2454-precondition.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R6-selector-inventory.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2852/R7-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无（前置改动均已合入 develop；外部仓 `beaconiam` 的授权码用例属阻断项，本单只做前置阻断）

Model: DeepSeek V4.1 Flash 1017

