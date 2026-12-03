## Accepted Plan — #2852 证据执行器选择器陈旧（零匹配假绿）：选择器对齐 + 零用例守卫 + 历史证据包冻结（Rev.2）

### 0. 结论与范围（相对 Rev.1 的变更）

Rev.1 实现了「零用例守卫 + 3 处死选择器对齐 + 3 份历史产物重写」，Round 1 审计给出唯一实质阻断
**Bug 1（证据包完整性回退）**：重写 `docs/evidence/2375/R5-update-pending.txt`、
`docs/evidence/2461/R6-merchant-compensate.txt`、`docs/evidence/2461/R7-merchant-bind-pending.txt`
后，这三份产物首行 provenance 变成 `build=1.0.bc56be12c / commit=bc56be12c…`，而它们所属的
evidence bundle（`docs/evidence/2375/evidence.json`、`docs/evidence/2461/evidence.json`）仍是旧
`build/commit` 与旧语义 tokens → 已关闭 Issue 的验收包由 PASS 变 FAIL。

Rev.2 的处置（**改口径，不改已通过的部分**）：

- **D8（新，锁定）历史证据包冻结**：本单**不重写**其它 Issue 的 artifact/bundle。三份被 Rev.1 重写的
  产物**恢复为 `origin/develop` 内容**；重跑产物改为落本单自己的目录
  `docs/evidence/2852/regen-*/`（`VERIFY_2375_EVID_DIR` / `VERIFY_2461_EVID_DIR` 覆盖）。
  审计给出的「方案 A（同步改两个 bundle 的 build/commit）」经实测**不可满足其自身的验收面**（见 §1 表末两行）：
  bundle 只有一对全局 `build/commit`，bump 之后所有**未重写**的 artifact 反而全部不匹配。
- **R8（新行）证据包回归守卫**：断言 `evidence-artifacts.sh --issue 2461` 仍 `PASS: 10 artifacts`，
  且 `--issue 2375` 保持其**既有**问题集合（7 条 `invalid provenance header`、0 条 provenance mismatch），
  并且 `docs/evidence/{2375,2461}` 相对分支 base 零差异（`HISTORICAL_EVIDENCE_DIFF=0`）。
- **R1 扩展 + D9（新）**：守卫把「全 skip」也判红（`TESTS_PASSED=0` ⇒ `ALL_SKIPPED_FAIL=1`），
  回应审计「附加发现 1」。
- **D10（新）**：`verify-2375.sh` / `verify-2461.sh` 的 `dirty` 排除范围从整棵 `docs/evidence` 收紧到
  **本次产物所在目录 + `tmp/`**，回应审计「附加发现 2」。
- **D12（新）**：`docs/evidence/2852/claim-base.json` 为 claim 期 marker（不入库，P19 从工作树读取），
  回应审计「附加发现 3」。
- **保持不动**：Rev.1 已通过审计的部分（守卫本体判据、3 处选择器对齐、2454 的 `INFRA-BLOCKED`
  前置、R6 清点、R7 构建回归），Rev.2 只做最小增补，不复写。

**明确不做**：不改任何业务代码 / 测试 / 既有矩阵期望；不改 `plan-lint.sh` / `pre-ready-check.sh` /
`evidence-artifacts.sh` 等共享校验器；不重写任何其它 Issue 已提交的 artifact 或 bundle。

### 1. Round 1 审计的逐项处置

| 审计项 | 处置 | 落点 |
|---|---|---|
| Bug 1（2461 bundle 因重写产物失配） | **撤回重写**：恢复 `docs/evidence/2461/R6,R7` 到 `origin/develop`；重跑产物落 `docs/evidence/2852/regen-2461-r6/`、`regen-2461-r7/`；新增 R8 断言 2461 bundle 仍 `PASS: 10 artifacts` | §3.6、§4 R8 |
| Bug 1（2375 bundle 断言旧用例名） | 同上：恢复 `docs/evidence/2375/R5-update-pending.txt`；重跑产物落 `docs/evidence/2852/regen-2375/`；R8 断言 2375 bundle 既有问题集合不变（7 条 invalid header、0 条 mismatch） | §3.6、§4 R8 |
| Bug 1（`verify-2375.sh` 首行缺 `# ` 分隔） | **保留修复**（生成器形态 bug，与是否重写历史文件无关）：`echo` 改为 `# build=%s # commit=%s # dirty=%s`；R2 断言 `PROVENANCE_HEADER_VALID=1`（按 `evidence-artifacts.sh` 的同一正则判定重跑产物首行） | §3.2、§4 R2 |
| 附加发现 1（`--- SKIP:` 计为已执行 → 全 skip 仍绿） | **采纳**：守卫新增 `TESTS_PASSED` / `TESTS_SKIPPED`，`TESTS_PASSED=0` ⇒ `ALL_SKIPPED_FAIL=1` + exit 1；自检增加 skip-only 脏夹具 | §3.1、§4 R1 |
| 附加发现 2（`verify-2375.sh` dirty 排除整棵 `docs/evidence`） | **采纳收紧**：只排除本次产物目录（`dirname(ART)`）与 `tmp/` | §3.2 |
| 附加发现 3（`claim-base.json` 不入库） | **登记为预期**：claim 期 marker，P19 从工作树读取；不作为交付物，也不写入 Files | §6 D12 |
| 低优先（`verify-2461.sh` 零用例时旧产物可能残留） | **修**：`emit()` 在守卫失败时先写 provenance + `TESTS_EXECUTED=0` + `RESULT: FAIL` 再退出（R7 用静态断言 `FAIL_MARKER_WIRED=2` 固化两处） | §3.3、§4 R7 |

**为什么审计「方案 A」不能选（实测，非推断）**

| 实测项 | 命令 | 结果 |
|---|---|---|
| 2461 bundle 现状（develop） | `evidence-artifacts.sh --issue 2461 --repo .` | `PASS: 10 artifacts` |
| bump 后（模拟方案 A，用 develop 的 10 份旧产物） | `evidence-artifacts.sh --evidence tmp/sim-2461-bumped.json --repo .` | `FAIL: 20 problem(s)`（10 份 artifact × build+commit 各 1） |
| bump 后（本单修后分支：仅 R6/R7 被重写） | 同上口径推算 | `FAIL: 16 problem(s)`（R1–R5、R8–R10 共 8 份未重写 × 2） |
| 2375 bundle 现状（develop） | `evidence-artifacts.sh --issue 2375 --repo .` | `FAIL: 7 problem(s)`，全部是 `invalid provenance header`（**本单之前就红**，非本单引入） |

即：bundle 只有**一对**全局 `build/commit`，任何「只重写其中几份 artifact」的方案都必然让其余 artifact 失配；
方案 A 要成立必须把 2461 的 10 行（含 `go build` 与 9 个需真实 PG 的用例行）与 2375 的 7 行
（含 `frontend-pc npm run build` 与需 Owner 手工签核的 R7）**全部**在同一 commit 重生成——那是另一个 Issue 的工作量，
且会把两个已关闭 Issue 的验收记录整体改写。故 D8 选择「冻结历史 + 本单自建产物」。

### 2. Input Truth & Tool Preflight

| 项 | 事实（已只读核对） |
|----|----------------------|
| 权威用例清单 | `backend/**/*_test.go` 的 `^func (Test|Example|Benchmark)…`；selector 首个 `/` 段必须是已存在函数名 |
| 死选择器（Rev.1 已对齐，Rev.2 不变） | `verify-2375.sh` r5-pending → `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`（#2816 改名）；`verify-2461.sh` r6/r7 → `TestUpdateMerchantAdminTransferReplacesBindDemote_2461` / `TestUpdateMerchantAdminTransferFailureVisible_2461`（#2546 转让语义） |
| 2454 上游缺失 | `_500` 用例只在 beaconiam `origin/fix/500-code-org`，`origin/main` 0 命中 → 执行器 `INFRA-BLOCKED`（D3 不变） |
| 目标用例有无 `t.Skip` | `user_role_assign_2375_test.go`、`member_role_iam_fail_2461_test.go` 均 0 处 `t.Skip`；R5 回归用例 `TestUpdateMemberRoleTemplateErrorsVisible_2461` 同样无 skip → 新的「全 skip 判红」不会误伤这 4 行 |
| provenance 形态权威 | `evidence-artifacts.sh` 的文本正则：`^# build=(...) # commit=[0-9a-f]{7,40} # dirty=(true|false)$`；bundle 与之逐字比对 `build/commit/dirty` |
| bundle 结构 | `docs/evidence/2375/evidence.json`（7 行）、`docs/evidence/2461/evidence.json`（10 行），各只有一对全局 `build/commit`，**无 per-row provenance** |
| 测试库 | 2375 R5 → `127.0.0.1:15433/tuneloop_test_verify2375`；2461 R6/R7/R5-regression → `127.0.0.1:25432/tuneloop_test_2461`；库不可达时测试 `require.NoError` 硬失败（禁 skip） |
| 重命令 | 本单所有 go 命令经 `scripts/heavy-run.sh`（host 锁，#2651）；`bash ~/.config/opencode/scripts/evidence-artifacts.sh`、`git diff`、`grep`、`sha256sum` 为秒级轻命令 |
| 抽取/扫描盲区 | 选择器清点仍是 `verify-2852.sh r6` 的静态清点（只读 `scripts/` 与本仓 `backend/**/*_test.go`）；不落库通用扫描器（D4） |
| 损坏输入拒绝 | 产物缺 `=== RUN` 且缺 `--- PASS:`/`--- FAIL:`/`--- SKIP:` ⇒ `TESTS_EXECUTED=0` ⇒ FAIL；产物首行不符 provenance 正则 ⇒ 该行证据无效（重跑） |
| 分支 base | `git merge-base origin/develop HEAD` 作为「历史证据目录零差异」的比较基准（不依赖可能前进的 `origin/develop`） |

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `scripts/go-test-guard.sh`（唯一判据，Rev.2 增补 SKIP）

```
计数（全部来自日志文本，不看选择器、不看退出码）
  RUN      = '^=== +RUN +(Test|Example|Benchmark)'
  TERM     = '^ *--- +(PASS|FAIL|SKIP): '
  PASSED   = '^ *--- +PASS: '
  SKIPPED  = '^ *--- +SKIP: '
  EXECUTED = RUN > 0 ? RUN : (TERM > 0 ? TERM : 0)

gtg_require_ran <log> [label] 输出
  TESTS_EXECUTED=<n>
  TESTS_PASSED=<n>
  TESTS_SKIPPED=<n>
判失败（返回 1，并打印 `# RESULT: FAIL (<label>: <reason>)`）
  EXECUTED = 0            → 零用例（死选择器/包空跑）
  PASSED   = 0 且 SKIPPED > 0 → 全 skip（用例存在但一条断言都没跑，同族假绿）
  PASSED   = 0 且 SKIPPED = 0 → 无通过用例（只可能是 FAIL 行，调用方退出码本已非 0，仍显式判红）
```

- `--self-test` 三段合成日志：A `ok <pkg> … [no tests to run]`（须 FAIL）、B `=== RUN` + `--- PASS:`（须 PASS）、
  C `=== RUN` + `--- SKIP:`（须 FAIL）。输出 token：`ZERO_TESTS_FAIL`、`ZERO_TESTS_EXIT`、`REAL_TESTS_PASS`、
  `REAL_TESTS_EXIT`、`ALL_SKIPPED_FAIL`、`ALL_SKIPPED_EXIT`、`SKIPPED_FIXTURE_PASSED`、`SKIPPED_FIXTURE_SKIPPED`、`SELFTEST`。
- 验证：R1（自检红绿，含 skip 夹具）。

#### 3.2 `scripts/verify-2375.sh`（对齐 + 守卫 + 产物目录可覆盖 + 合法 provenance + dirty 收紧）

- 产物目录可覆盖：`EVID="${VERIFY_2375_EVID_DIR:-$REPO_ROOT/docs/evidence/2375}"`；`ART` / r7 的
  `R7-role-column.md` 全部改由 `$EVID` 拼出（默认路径不变，历史行为不变）。
- provenance 首行改为 `# build=%s # commit=%s # dirty=%s`（补 `# ` 分隔，符合 `evidence-artifacts.sh` 正则）。
- `dirty` 判定从 `:(exclude)docs/evidence` 收紧为 `:(exclude)<产物目录相对路径>` + `:(exclude)tmp`。
- 守卫失败时保持写 `RESULT: FAIL` 后 `exit 1`（不变）。
- 验证：R2（重跑落 `docs/evidence/2852/regen-2375/`，断言首行合法、旧名 0 命中、历史文件未被触碰）。

#### 3.3 `scripts/verify-2461.sh`（保持 Rev.1 的对齐；补零用例 FAIL marker + dirty 收紧）

- 选择器与 token 组保持 Rev.1（#2546 转让语义）：R6 `STATUS=200 / ADMIN_UID_SWITCHED=1 / IAM_TRANSFER_CALLS=1 / IAM_BIND_CALLS=0`；
  R7 `STATUS=502 / CODE=50200 / ADMIN_UID_UNCHANGED=1`。
- `emit()`：守卫失败时先写 `$EVID/$artifact`（provenance + `TESTS_EXECUTED=0` + `# RESULT: FAIL (...)`）再 `exit 1`，
  不留「旧绿产物 + 执行器红」的组合。
- `dirty` 排除收紧为 `$EVID` 相对路径 + `tmp`（`VERIFY_2461_EVID_DIR` 覆盖时同样成立）。
- 验证：R3（r6）、R4（r7）、R7（r5 绿色行回归，产物写 `tmp/`）。

#### 3.4 `scripts/verify-2454.sh`（不变）

保持 Rev.1：`require_beaconiam_500_tests`（以 `origin/main` 权威 ref 校验）+ `INFRA-BLOCKED` + 守卫接线。

#### 3.5 `scripts/verify-2852.sh`（行 1–8）

模式 `r1`–`r8`；每行写 `docs/evidence/2852/R*.txt`，末行 `RESULT: PASS|FAIL`：

- `r1` 守卫自检（含 skip 夹具）。
- `r2` 以 `VERIFY_2375_EVID_DIR="$EDIR/regen-2375"` 跑 `verify-2375.sh r5-pending`；断言 `SELECTOR`、
  `REAL_PASS_LINE=1`、`PROVENANCE_HEADER_VALID=1`、`OLD_TEST_NAME_ABSENT=1`、
  `HISTORICAL_ARTIFACT_UNTOUCHED=1`（历史文件 sha256 前后相等）、`TESTS_EXECUTED_GE1=1`。
- `r3` / `r4` 以 `VERIFY_2461_EVID_DIR="$EDIR/regen-2461-r6|r7"` 跑 `verify-2461.sh r6|r7`；断言令牌组、
  `OLD_SEMANTICS_ABSENT=1` / `NO_HALF_STATE=1`、`REAL_PASS_LINE=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1`。
- `r5` 2454 前置阻断（不变）。
- `r6` 选择器清点（不变）。
- `r7` `bash -n` × 5 + `go build ./...`（heavy）+ r5 绿色行回归 + `FAIL_MARKER_WIRED=2`（静态 grep 两个执行器的零用例 FAIL marker）。
- `r8` 证据包回归守卫（新）：`evidence-artifacts.sh --issue 2461`、`--issue 2375`，以及
  `git diff --quiet "$(git merge-base origin/develop HEAD)" -- docs/evidence/2375 docs/evidence/2461`。

#### 3.6 历史证据恢复（Rev.2 新增步骤，**先于**任何证据生成）

```
git checkout origin/develop -- docs/evidence/2375/R5-update-pending.txt \
  docs/evidence/2461/R6-merchant-compensate.txt docs/evidence/2461/R7-merchant-bind-pending.txt
```

- 验证：R8 的 `HISTORICAL_EVIDENCE_DIFF=0`（相对 merge-base 零差异）。
- 若该 checkout 失败（分支 base 不含该文件）→ 视为 INFRA-BLOCKED，不伪造内容。

#### 3.7 计划源同步（前置）

生成任何证据前，`/work` 必须把本 Rev.2 计划写入 `docs/evidence/2852/plan.md`
（`scripts/plan-source.sh --issue 2852 --fresh` 自检；`E_PLAN_STALE` 时按 `REFRESH:` 刷新后重试）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫红绿：零匹配 FAIL、全 skip FAIL、真用例 PASS | `scripts/go-test-guard.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r1` | 三段合成日志（零匹配 / 真用例 / 全 skip） | 证据执行器（bash） | `ZERO_TESTS_FAIL=1`、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`、`REAL_TESTS_EXIT=0`、`ALL_SKIPPED_FAIL=1`、`ALL_SKIPPED_EXIT=1`、`SELFTEST=PASS` | R1 |
| R2 2375 R5 对齐 + 重跑落本单目录 + 历史产物不动 | `scripts/verify-2375.sh`、`docs/evidence/2852/regen-2375/R5-update-pending.txt` | `bash scripts/verify-2852.sh r2` | 修后 HEAD + 真实测试库 | 后端（handlers） | `SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`、`PROVENANCE_HEADER_VALID=1`、`OLD_TEST_NAME_ABSENT=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1` | R2 |
| R3 2461 R6 转让语义对齐 + 重跑落本单目录 | `scripts/verify-2461.sh`、`docs/evidence/2852/regen-2461-r6/R6-merchant-compensate.txt` | `bash scripts/verify-2852.sh r3` | 修后 HEAD + 真实测试库 | 后端（handlers） | `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`OLD_SEMANTICS_ABSENT=1`、`REAL_PASS_LINE=1`、`TESTS_EXECUTED_GE1=1` | R3 |
| R4 2461 R7 转让失败对齐 + 重跑落本单目录 | `scripts/verify-2461.sh`、`docs/evidence/2852/regen-2461-r7/R7-merchant-bind-pending.txt` | `bash scripts/verify-2852.sh r4` | 修后 HEAD + 真实测试库 | 后端（handlers） | `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`NO_HALF_STATE=1`、`REAL_PASS_LINE=1`、`TESTS_EXECUTED_GE1=1` | R4 |
| R5 2454 前置阻断（不伪造绿、历史产物不动） | `scripts/verify-2454.sh` | `bash scripts/verify-2852.sh r5` | 当前 beaconiam 检出（不含 #500 用例） | 证据执行器（bash + beaconiam 检出） | `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0`、`HISTORICAL_ARTIFACT_UNTOUCHED=1` | R5 |
| R6 选择器清点（6 死选择器归零 + 5 新选择器可解析 + 3 个改写选择器落地） | `scripts/verify-2375.sh`、`scripts/verify-2454.sh`、`scripts/verify-2461.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r6` | 修后工作树（静态清点） | 仓库（bash + grep） | `STALE_SELECTORS=0`、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`、`EDITED_SELECTORS_RESOLVED=3`、`INVENTORY_OK=1` | R6 |
| R7 语法 / 构建 / 绿色行回归 / 零用例 FAIL marker 已接线 | `scripts/go-test-guard.sh`、`scripts/verify-2375.sh`、`scripts/verify-2461.sh`、`scripts/verify-2454.sh`、`scripts/verify-2852.sh` | `bash scripts/verify-2852.sh r7` | 修后干净工作树（重命令经 `heavy-run.sh`） | 后端 + 仓库 | `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`、`FAIL_MARKER_WIRED=2`、`TESTS_EXECUTED_GE1=1` | R7 |
| R8 历史证据包回归守卫（2461 仍 PASS、2375 不加剧、两目录零差异） | `scripts/verify-2852.sh`、#2375/#2461 的 evidence bundle（只读引用） | `bash scripts/verify-2852.sh r8` | 恢复后的工作树 + 分支 base | 仓库（bash + jq + git） | `BUNDLE_2461_RESULT=PASS`、`BUNDLE_2461_ARTIFACTS=10`、`BUNDLE_2375_REGRESSION=0`、`BUNDLE_2375_BASELINE_OR_BETTER=1`、`HISTORICAL_EVIDENCE_DIFF=0` | R8 |

### 5. G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 合成日志 A `ok  tuneloop-backend/handlers  0.01s [no tests to run]`；B `=== RUN   TestSynthetic` + `--- PASS: TestSynthetic (0.00s)`；C `=== RUN   TestSkippedOnly` + `--- SKIP: TestSkippedOnly (0.00s)` | `bash scripts/verify-2852.sh r1` | `docs/evidence/2852/R1-guard-selftest.txt` | 首行 provenance（`# build=1.0.<fix> # commit=<fix> # dirty=false`）；`ZERO_TESTS_FAIL=1`、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`、`REAL_TESTS_EXIT=0`、`ALL_SKIPPED_FAIL=1`、`ALL_SKIPPED_EXIT=1`、`SKIPPED_FIXTURE_PASSED=0`、`SKIPPED_FIXTURE_SKIPPED=1`、`SELFTEST=PASS`、末行 `RESULT: PASS` | A 被判 PASS；B 被判 FAIL（误伤绿色）；C（全 skip）被判 PASS → FAIL |
| R2 | 修后 HEAD；`TUNELOOP_TEST_DB=tuneloop_test_verify2375`、PG `127.0.0.1:15433`；产物目录 `docs/evidence/2852/regen-2375` | `bash scripts/verify-2852.sh r2`（内部 `verify-2375.sh r5-pending`，入口 `PUT /api/users/:id`（`StaffHandler.UpdateUser`）角色变更分支） | `docs/evidence/2852/R2-2375-r5.txt` | `REGEN_ARTIFACT=docs/evidence/2852/regen-2375/R5-update-pending.txt`、`SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`、`PROVENANCE_HEADER_VALID=1`、`OLD_TEST_NAME_ABSENT=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | 产物出现旧名 `TestUpdateUserPendingRoleErrors_2375`；或 `TESTS_EXECUTED=0` 仍 PASS；或历史 `docs/evidence/2375/R5-update-pending.txt` 的 sha256 前后不等（被重写）→ FAIL |
| R3 | 修后 HEAD；`TUNELOOP_TEST_DB=tuneloop_test_2461`、PG `127.0.0.1:25432`；产物目录 `docs/evidence/2852/regen-2461-r6` | `bash scripts/verify-2852.sh r3`（`verify-2461.sh r6`，入口 `PUT /api/merchants/:id`（`MerchantHandler.UpdateMerchant` → IAM 转让）） | `docs/evidence/2852/R3-2461-r6.txt` | `REGEN_ARTIFACT=docs/evidence/2852/regen-2461-r6/R6-merchant-compensate.txt`、`STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`OLD_SEMANTICS_ABSENT=1`、`REAL_PASS_LINE=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | 出现旧口径 `MSG_CONTAINS=旧管理员降级失败` 或 `ADMIN_PENDING=true`；或零用例仍 PASS；或历史 `docs/evidence/2461/R6-merchant-compensate.txt` 被改写 → FAIL |
| R4 | 同 R3 夹具，`transferStatus=500`；产物目录 `docs/evidence/2852/regen-2461-r7` | `bash scripts/verify-2852.sh r4`（`verify-2461.sh r7`） | `docs/evidence/2852/R4-2461-r7.txt` | `REGEN_ARTIFACT=docs/evidence/2852/regen-2461-r7/R7-merchant-bind-pending.txt`、`STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`NO_HALF_STATE=1`、`REAL_PASS_LINE=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | 产物为旧半态口径 `STATUS=200` / `ADMIN_PENDING=true`；或零用例仍 PASS；或历史 R7 产物被改写 → FAIL |
| R5 | 当前 beaconiam 检出（`BEACONIAM_DIR`，HEAD 不含 `TestAuthorizationCodeGrant_BoundOrgContext_500`） | `bash scripts/verify-2852.sh r5`（`verify-2454.sh r1`） | `docs/evidence/2852/R5-2454-precondition.txt` | `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS`（对「显式失败」这一契约 PASS） | 出现 `[no tests to run]` 且 `OUTCOME` 非 `INFRA-BLOCKED`（假绿）；或 `verify-2454.sh` 0 退出但用例数 0 → FAIL |
| R6 | 修后工作树；清点范围 = `scripts/verify-{2375,2454,2461}.sh` 的 `-run` 入参；权威用例名 = `backend/**/*_test.go` | `bash scripts/verify-2852.sh r6` | `docs/evidence/2852/R6-selector-inventory.txt` | `STALE_SELECTORS=0`（6 行 `HITS=0`/已加锚点）、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`、`EDITED_SELECTORS_RESOLVED=3`、`INVENTORY_OK=1`、`RESULT: PASS` | 任一死选择器仍在 `scripts/` 命中；或新 selector 首段无对应 `func` → FAIL |
| R7 | 修后干净工作树（5 个脚本） | `bash scripts/verify-2852.sh r7` | `docs/evidence/2852/R7-build.txt` | `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`、`FAIL_MARKER_WIRED=2`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | `bash -n` 语法错误；构建非 0；回归行零用例；或某执行器缺零用例 FAIL marker（计数 < 2）→ FAIL |
| R8 | 恢复后的工作树（`docs/evidence/2375|2461` 与 merge-base 零差异） | `bash scripts/verify-2852.sh r8` | `docs/evidence/2852/R8-bundle-consistency.txt` | `BUNDLE_2461_RESULT=PASS`、`BUNDLE_2461_ARTIFACTS=10`、`BUNDLE_2461_PROBLEMS=0`、`BUNDLE_2375_REGRESSION=0`（0 条 provenance mismatch）、`BUNDLE_2375_BASELINE_OR_BETTER=1`（问题数 ≤ 7）、`HISTORICAL_EVIDENCE_DIFF=0`、`RESULT: PASS` | 2461 bundle 由 PASS 变 FAIL（本单引入的回退）；或 2375 出现 provenance mismatch 问题；或两目录相对 merge-base 有差异 → FAIL |

### Assertions（G0 通用口径）

- **headers**：8 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2852)` 提交；
  `docs/evidence/2852/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **title/section order**：每份 artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；R2/R3/R4 段序固定
  `REGEN_ARTIFACT=` → 重跑日志 → token 组 → `HISTORICAL_ARTIFACT_UNTOUCHED` → `TESTS_EXECUTED_GE1` → `RESULT`。
- **row count**：`R1` 自检 token 9 项；`R6` `DEAD_SELECTOR` 明细 6 行、`NEW_SELECTOR` 明细 5 行、`EDITED_SELECTOR` 3 行。
- **ID set**：`R2` 的 `SELECTOR` 逐字等于 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`；R3/R4 的 selector 值逐字等于对应 `…_2461` 现名。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>/<固定枚举>/用例名/仓库相对路径`。
- **derived values**：`TESTS_EXECUTED` / `TESTS_PASSED` / `TESTS_SKIPPED` 由守卫对日志计数得出；
  `REAL_PASS_LINE` 由 `grep -c -- '--- PASS: <Name>'` 得出；`HISTORICAL_ARTIFACT_UNTOUCHED` 由 `sha256sum` 前后比较得出。
- **negative**：见 G0 各行 negative 列，均以 token/退出码固定。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 产物「绿」但零用例执行 | 用例改名后跑旧 selector | `go test -run` 零匹配 exit 0 | 执行器只看退出码，无「跑了几个」断言 | 全部 `go test -run` 型执行器 | 共享守卫 + 3 个执行器接线 | `ZERO_TESTS_FAIL=1` | R1 常驻自检 |
| 全 skip 运行仍绿（零断言） | 夹具缺失 / 环境变量未设 → `t.Skip` | 守卫把 `--- SKIP:` 当「已执行」 | 无「通过数」断言 | 全部接入守卫的执行器 | 守卫 `TESTS_PASSED=0` 判红 | `ALL_SKIPPED_FAIL=1` | R1 skip 夹具 |
| 2375 R5 假绿 | #2816 改名 | selector 未随改名更新 | 无「selector 命中数」证据 | 2461 R6/R7 | 选择器对齐 + 守卫 | `OLD_TEST_NAME_ABSENT=1` | R6 清点 |
| 2461 R6/R7 语义漂移（旧绑+降级口径） | #2546 改转让语义 | 执行器 token 停在旧合同 | 无「当前合同 token 集合」校验 | 其它被新 Issue 翻转历史的执行器 | 以 #2546 为权威重写 token | `STATUS=200`/`502` 双向 | R3/R4 |
| 2454 R1–R3 依赖上游未合入用例 | beaconiam#500 只在 `fix/500-code-org` | 执行器不校验上游夹具存在 | 无「上游锚点存在性」前置 | 任意跨仓执行器 | 前置 `INFRA-BLOCKED` + 守卫 | `FAKE_GREEN=0` | R5 |
| **跨 Issue 重写历史产物导致验收包失配（本轮）** | 按计划重写 2375/2461 产物 | 计划只登记产物、未登记其所属 bundle；bundle 只有全局 `build/commit` | 无「bundle 自洽」断言 | 任何「重生成历史 artifact」的任务 | 本单产物落自有目录 + bundle 冻结 | `HISTORICAL_EVIDENCE_DIFF=0` | R8 |
| provenance 首行缺 `# ` 分隔 | `verify-2375.sh` 旧 echo 模板 | 生成器模板与 `evidence-artifacts.sh` 正则不一致 | 无「首行合法性」断言 | 其它自建 header 的执行器 | 生成器补分隔符 | `PROVENANCE_HEADER_VALID=1` | R2 |
| dirty 排除整棵 `docs/evidence` | 为让 `dirty=false` 成立而放大排除面 | 排除粒度比产物目录粗 | 无「跨 Issue 改写」探测 | 2461/2454 同口径 | 收紧到产物目录 | R8 目录零差异 | D10 |
| 零用例失败时旧产物残留 | `emit()` 先退出后写 | 写产物在守卫之后 | 无「失败也要留痕」断言 | 2461/2375 全行 | 失败分支先写 `RESULT: FAIL` | `FAIL_MARKER_WIRED=2` | R7 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 「零用例」唯一判据 = 运行期日志计数，实现只放 `scripts/go-test-guard.sh`；不引入静态 AST/正则扫描作为门禁 | Architect | 本计划接受即锁定 | 静态扫描实测 113 条噪声（命令串、`--- PASS:` 正则、子用例路径）→ 误报会让 gate 长期红 → 回 Architect |
| D2 `2461 R6/R7` 口径以已合并 #2546 的转让语义为权威（`historical_baseline → target_semantics`），不改 #2546 实现与合同 | Architect | 本计划接受即锁定 | 坚持旧 token 则旧行永远无法 PASS（用例里已无 `admin_pending` 半态）→ 回 Architect 重新裁定 |
| D3 `2454 R1–R3` 不重指向、不重生成：beaconiam#500 未合入 upstream → 执行器 `INFRA-BLOCKED` + `BEACONIAM_REF_HINT`；历史 artifact 原样保留 | Architect | 本计划接受即锁定 | 强行重指向现名会改变 #2454 验收语义（OID/TID/ROLE token 不再输出）= 伪造新合同 |
| D4 守卫只接入本单 3 个执行器；其余约 200 个执行器不在本单逐个改造，只由 R6 固化本次已证的 6 处 | Architect | 本计划接受即锁定 | 全量改造会让本单变成 200 文件级改动 |
| D5 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向用例 + 守卫自检 | Architect + Owner | Gate-Board #2450 必须 OPEN 且 `type=batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D6 不拆分本单：同一机制（零用例守卫）+ 3 个执行器 + 3 份本单自有产物 + 1 个 bundle 回归行 | Architect | 本计划接受即锁定 | 拆分会让「守卫」与「对齐」分开验收而互相等待 |
| D7 产物必须在 `fix(issue-2852)` 提交之后、干净树上生成（`dirty=false`）；禁止只改 artifact 文本冒充 | Architect | 本计划接受即锁定 | 旧产物与代码不一致会再次造成「绿但失效」→ P14/G0 headers 判 FAIL |
| **D8 历史证据包冻结**：其它 Issue 的 artifact/bundle 视为冻结快照，本单不得重写；重跑产物落 `docs/evidence/2852/regen-*/`；本单引入的 2375 head 形态修复**只影响未来重跑**，不追溯改写历史文件 | Architect | 本计划接受即锁定 | 审计若坚持「同步改两个 bundle」（方案 A），必须先裁定「bundle 只有全局 build/commit」这一结构约束如何满足（实测 bump 后 16 problem(s)），否则该路径不可满足 |
| **D9 全 skip 判红**：`TESTS_PASSED=0` 即 FAIL（即使 `TESTS_EXECUTED>0`）；理由是「零断言」与「零用例」同族 | Architect | 本计划接受即锁定 | 若存在合法全 skip 行（本单 4 条目标行均无 `t.Skip`），需要为该行提供 `EVIDENCE_ALLOW_SKIP=1` 豁免，否则该行会红 → 回 Architect |
| **D10 dirty 排除粒度**：只排除本次产物目录与 `tmp/`，不得排除整棵 `docs/evidence` | Architect | 本计划接受即锁定 | 排除面过宽会让「跨 Issue 改写产物」在 provenance 上不可见 |
| D11（原）「全量验证句」不变：行级只用 `-run` 定向；全量由 P5 baseline / 批次日看板承担 | Architect | 本计划接受即锁定 | — |
| **D12 claim-base**：`docs/evidence/2852/claim-base.json` 是 claim 期 marker，不入库；P19 从工作树读取，属预期 | Architect | 本计划接受即锁定 | 若需随产物复验，由 fixreview 重生成，不作为交付文件 |
| **D13 2375 bundle 既有红债**：7 条 `invalid provenance header` 是本单之前的既有债（实测 develop 上即 FAIL），本单只保证不加剧；全额复活（7 行重生成 + bundle 同步）另立 follow-up Issue | Architect | 本计划接受即锁定；follow-up Issue 号在收口时写入完成摘要 | 该债需 PG + `frontend-pc` 构建 + Owner 手工签核 R7，无法在 #2852 内完成 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2852 --summary-file tmp/pre-ready-2852-summary.md --changed-files tmp/pre-ready-2852-changed.txt --evidence-file docs/evidence/2852/evidence.json --report docs/evidence/2852/pre-ready-2852.json`
- 行级验证：`bash scripts/verify-2852.sh r1 r2 r3 r4 r5 r6 r7 r8`（逐行 PASS/FAIL，产物落 `docs/evidence/2852/`）。
- 全量回归不在本单行级执行（#2651）：`go build ./...` + 定向用例 + 守卫自检在本单，全量由 develop 批次日看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单只改仓库脚本与证据产物；不触碰预生产/生产）。

## Out of Scope

- **其它 Issue 的 evidence bundle 修订与历史产物重生成**（`docs/evidence/2375/evidence.json`、`docs/evidence/2461/evidence.json` 及其 17 份 artifact）：本单冻结（D8），2375 bundle 的既有红债按 D13 另立 follow-up。
- **其余约 200 个 `verify-*.sh` 的守卫接入**：按需另立 Issue。
- **静态选择器扫描器落地**（把一次性清点逻辑做成 `scripts/check-verify-selectors.sh` 并接进 pre-ready）：噪声 113:6，需人工判定，不进入本单门禁。
- **beaconiam#500 的实现/合入**（外部仓库 `HiJohns/beaconiam`，`origin/fix/500-code-org`）：本单只让执行器显式失败并给出 ref 提示。
- **前端/UI 型执行器**（`verify-2502.sh` 等 node/UI runner）：不是 `-run` 选择器，不在本单范围。
- **业务代码、测试断言、既有矩阵期望**：本单不修改任何 `backend/**`、`frontend-*/**` 源码或测试；`2461 R6/R7` 的 token 变更是执行器对齐已合并合同。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2852.sh r1` | `docs/evidence/2852/R1-guard-selftest.txt` | exit 0 且含 `ZERO_TESTS_FAIL=1`、`ZERO_TESTS_EXIT=1`、`REAL_TESTS_PASS=1`、`REAL_TESTS_EXIT=0`、`ALL_SKIPPED_FAIL=1`、`ALL_SKIPPED_EXIT=1`、`SKIPPED_FIXTURE_PASSED=0`、`SELFTEST=PASS`、`RESULT: PASS` | PASS（8 项 token 全为期望值） | 零匹配合成日志被判 PASS；全 skip 日志被判 PASS；真用例日志被判 FAIL → FAIL | dev |
| R2 | `bash scripts/verify-2852.sh r2` | `docs/evidence/2852/R2-2375-r5.txt` | exit 0 且含 `SELECTOR=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`REAL_PASS_LINE=1`、`PROVENANCE_HEADER_VALID=1`、`OLD_TEST_NAME_ABSENT=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | PASS（7 项 token 全为期望值） | 产物含旧用例名；或历史 R5 产物被改写；或 `TESTS_EXECUTED=0` 仍 `RESULT: PASS` → FAIL | dev |
| R3 | `bash scripts/verify-2852.sh r3` | `docs/evidence/2852/R3-2461-r6.txt` | exit 0 且含 `STATUS=200`、`ADMIN_UID_SWITCHED=1`、`IAM_TRANSFER_CALLS=1`、`IAM_BIND_CALLS=0`、`OLD_SEMANTICS_ABSENT=1`、`REAL_PASS_LINE=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS` | PASS（8 项 token 全为期望值） | 出现旧口径 `MSG_CONTAINS=旧管理员降级失败` 或 `ADMIN_PENDING=true`；或历史 R6 产物被改写 → FAIL | dev |
| R4 | `bash scripts/verify-2852.sh r4` | `docs/evidence/2852/R4-2461-r7.txt` | exit 0 且含 `STATUS=502`、`CODE=50200`、`ADMIN_UID_UNCHANGED=1`、`NO_HALF_STATE=1`、`REAL_PASS_LINE=1`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS` | PASS（7 项 token 全为期望值） | `STATUS=200`（旧半态语义）；或历史 R7 产物被改写 → FAIL | dev |
| R5 | `bash scripts/verify-2852.sh r5` | `docs/evidence/2852/R5-2454-precondition.txt` | exit 0 且含 `OUTCOME=INFRA-BLOCKED`、`BEACONIAM_REF_HINT=origin/fix/500-code-org`、`FAKE_GREEN=0`、`HISTORICAL_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS` | PASS（5 项 token 全为期望值） | 零匹配却报 PASS（`FAKE_GREEN=1`）；或 `OUTCOME` 非 `INFRA-BLOCKED` → FAIL | dev |
| R6 | `bash scripts/verify-2852.sh r6` | `docs/evidence/2852/R6-selector-inventory.txt` | exit 0 且含 `STALE_SELECTORS=0`、`NEW_SELECTORS=5`、`NEW_SELECTORS_RESOLVED=5`、`EDITED_SELECTORS_RESOLVED=3`、`INVENTORY_OK=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 任一死选择器仍命中；或新 selector 无对应 `func` → FAIL | dev |
| R7 | `bash scripts/verify-2852.sh r7` | `docs/evidence/2852/R7-build.txt` | exit 0 且含 `BASH_N_EXIT=0`、`BUILD_EXIT=0`、`R5_REGRESSION_PASS=1`、`FAIL_MARKER_WIRED=2`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | `bash -n` 非 0；构建非 0；回归行零用例；或缺零用例 FAIL marker → FAIL | dev |
| R8 | `bash scripts/verify-2852.sh r8` | `docs/evidence/2852/R8-bundle-consistency.txt` | exit 0 且含 `BUNDLE_2461_RESULT=PASS`、`BUNDLE_2461_ARTIFACTS=10`、`BUNDLE_2461_PROBLEMS=0`、`BUNDLE_2375_REGRESSION=0`、`BUNDLE_2375_BASELINE_OR_BETTER=1`、`HISTORICAL_EVIDENCE_DIFF=0`、`RESULT: PASS` | PASS（7 项 token 全为期望值） | 2461 bundle 变 FAIL；或 2375 出现 provenance mismatch；或历史证据目录相对 merge-base 有差异 → FAIL | dev |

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
- `docs/evidence/2852/R8-bundle-consistency.txt`
- `docs/evidence/2852/regen-2375/R5-update-pending.txt`
- `docs/evidence/2852/regen-2461-r6/R6-merchant-compensate.txt`
- `docs/evidence/2852/regen-2461-r7/R7-merchant-bind-pending.txt`
- `docs/evidence/2852/evidence.json`
- `docs/evidence/2852/pre-ready-2852.json`

> `docs/evidence/2375/R5-update-pending.txt`、`docs/evidence/2461/R6-merchant-compensate.txt`、
> `docs/evidence/2461/R7-merchant-bind-pending.txt` 在本单出现在 Files 中是**恢复**动作
> （`git checkout origin/develop --`），恢复后它们相对分支 base 不再有差异（R8 断言）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 合成日志驱动守卫自检（零匹配 FAIL / 真用例 PASS / 全 skip FAIL） |
| R2 | runtime | 真实 PG + 现存用例（2375 R5 重跑落本单目录） |
| R3 | runtime | 真实 PG + 现存用例（2461 R6 转让语义） |
| R4 | runtime | 真实 PG + 现存用例（2461 R7 转让失败） |
| R5 | runtime | 执行器在当前 beaconiam 检出的显式阻断行为（退出码 + token） |
| R6 | static | 选择器清点（grep + 函数名解析，无运行期） |
| R7 | runtime | `bash -n` + 构建 + 绿色行回归 + 静态 marker 计数 |
| R8 | static | 证据包一致性（`evidence-artifacts.sh` + `git diff`，无运行期） |

### Workload

- Size: M
- Basis: 5 个脚本（1 个守卫增补 + 1 个证据执行器 8 行 + 3 个执行器改造）+ 3 份本单重跑产物 + 3 份历史产物恢复 + 8 份新证据产物 + `evidence.json`；无 migration、无业务代码、无跨仓改动
- Confidence: high（选择器现名、bundle 结构与失败面、2375/2461 历史产出均已在仓库内逐行核对；方案 A 的失配已实测）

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
| `docs/evidence/2852/R8-bundle-consistency.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无（前置改动均已合入 develop；外部仓 `beaconiam` 的授权码用例属阻断项，本单只做前置阻断）

Model: DeepSeek V4.1 Flash 1017

