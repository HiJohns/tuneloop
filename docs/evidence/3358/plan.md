## Accepted Plan (Rev 1)

Issue: #3358 — [Follow-up of #3357] Phase 2：handlers 测试退役/去重清单（34 处 t.Skip / 335 个 Issue 编号文件）
Checks-Index: v1

> **Analyze 上下文（light 节点只读，2026-12-13）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:M" --files "<本计划 Files 清单>" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（3 个 baseline + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:M`：状态/规模标签不在 `prompts/checks/index.tsv`，按原样登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：未选中模块一律「未选中即禁止打开」，改为内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED migration-audit`（本单零 `database/migrations/` 变更）、`SKIP:CHECK_NOT_SELECTED db-migration-check`（零模型/表变更）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（`AGENTS.md §Core Documents` 不含 `docs/ops/*` 测试文档）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（无数据/报表链路）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（无产品代码路径变更，只动 `_test.go` 与脚本）、`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（无前端）。
> - 轻/重边界：本轮**未**运行 `go build`/`go test`/`npm`/`make`/pre-ready，**未**创建 worktree；只做 `git show`/`git grep`/`git ls-tree`/`gh`/`awk`/`python3` 只读统计（见 Input Truth）。
> - `contract-check` / `external-api-check` 不适用：本单零 endpoint、零 JSON 契约、零表单字段变更（diff 只含 `backend/handlers/*_test.go` 与 `scripts/*.sh`、`docs/ops/*.md`），按「未触发」登记，不为凑模块编造契约行。

## 现状核对（只读，`origin/develop` = `295f40ff8`）

| 对象 | 现状 | 证据（复现命令） |
|---|---|---|
| handlers 测试文件 | **426** | `git ls-tree -r origin/develop --name-only backend/handlers \| grep -c '_test\.go$'` |
| 顶层 `func Test` | **1435** | `git grep -c '^func Test' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| `t.Skip` 总数 | **34** | `git grep -c 't\.Skip' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| 带 Issue 编号的文件 | **335** | `git ls-tree -r origin/develop --name-only backend/handlers \| grep '_test\.go$' \| grep -cE '_[0-9]{3,5}_test\.go$'` |
| `t.Parallel` | **0** | `git grep -c 't\.Parallel' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s+0}'` |
| 34 处 skip 分类 | **rewrite 5 / retire 10 / keep 19**（见下节） | `git grep -n 't\.Skip' origin/develop -- 'backend/handlers/*_test.go'` |
| 最近一次 `-p 1` 全量墙钟 | **DURATION_SEC=925**（commit `d0a4d8f63`，2026-12-03） | `head -12 docs/evidence/batch/2026-12-03-2949/full-gate.txt` |
| `testfixtures` 表清单 | 含 `Merchant` / `SiteMember` 等 85+ 表；`SetupTestDB` 仅在 `TUNELOOP_TEST_ALLOW_SKIP=1` 时返回 nil | `git show origin/develop:backend/handlers/testfixtures/db.go`（`allTables` / `GetTestDB`） |

## 34 处 `t.Skip` 三态分类（本单决策，逐行落实见文档 §1）

### rewrite（5）—— 路径已迁移 / IAM mock 已可用，改写后重新执行

| 位置 | 用例 | 现状原因 | 改写到 |
|---|---|---|---|
| `backend/handlers/order_test.go:84` | `TestLeaseFlow_CompleteLifecycle` | `CreateOrder` 已迁到 `UserRentalHandler` | `POST /api/user/orders`（`UserRentalHandler.CreateOrder`），后续 pay/pickup/return 不变 |
| `backend/handlers/order_test.go:185` | `TestLeaseFlow_CancelOrder` | 同上 | 同上建单后走 `CancelOrder` |
| `backend/handlers/order_test.go:628` | `TestLeaseFlow_CreateOrder_InstrumentNotAvailable` | 同上 | 同上，断言 400 + `40002`「该乐器暂不可租」 |
| `backend/handlers/user_staff_test.go:127` | `TestUpdateUser_SiteIDClear` | 注释称「IAM 不可用」，但 `services.SetIAMInternalURLForTesting` 已存在 | mock IAM：外部 beaconiam 的 `organizations/{org}/users/{sub}/bind` 返回 200 |
| `backend/handlers/user_staff_test.go:173` | `TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate` | 同上 | mock IAM：unbind 返回 500 → 断言 **502** + `50000` + 本地 `users.org_id` 未变 |

### retire（10）—— 无条件占位 / 功能已实现 / 死守卫

| 位置 | 用例 | 判定依据 | 溯源（替代覆盖 / 记录位置） |
|---|---|---|---|
| `exception_isolation_e2e_test.go:13` | `TestScenarioC_LostAndScrap` | 占位；丢损/报废早已实现 | `instrument_loss_test.go`、`instrument_loss_2515_test.go`、`audit_jsonb_2062_test.go::TestScrapInstrument_2062_Audit`；文档 §1 + §2.5 |
| `exception_isolation_e2e_test.go:25` | `TestScenarioD_DataIsolation` | 占位；隔离矩阵已存在 | `isolation_matrix_test.go` + 20 个 `*_scope_*` 测试；文档 §1 + §2.5 |
| `forwarding_session_e2e_test.go:14` | `TestScenarioB_ControlledMerchantForwarding` | 占位；转发会话已实现 | `forwarding_session_1934_test.go`（6 个用例）；文档 §1 + §2.5 |
| `cus_perm_test.go:176` | `Test_AddMember_CusPerm` | 注释称「待 wiring」，`SiteMemberHandler.AddMember` / `MerchantMemberHandler.AddMember` 均已实现 | `member_*` / `site_member_*` / `merchant_member_*` / `iam_integration_test.go` 的 AddMember 用例；cus_perm 断言保留在同文件另两例；文档 §1 + §2.3 |
| `merchant_setup_test.go:70,106,158` | `TestMerchant_ListMerchants` / `_CreateMerchant` / `_DeleteMerchant_WithActiveSites` | `hasRequiredTables()` 死守卫（`allTables` 恒建 `merchants`）；且在 `initTestDB` 之前读全局 `database.GetDB()` | 改写为 `SetupTestDB`（见下）；文档 §1 + §2.2 |
| `merchant_setup_test.go:221,285,356` | `TestSiteMember_ListMembers` / `_LastManagerProtection` / `_RemoveLastManager` | 同上（`site_members` 恒建） | 同上；文档 §1 + §2.2 |

### keep（19）—— 环境条件 / opt-in 守卫，保留并登记

| 组 | 数量 | 位置 | 保留理由 |
|---|---:|---|---|
| `if db == nil { t.Skip }`（`SetupTestDB` 后） | 13 | `account_merge_2567_test.go:48,133,375`、`account_merge_2794_test.go:60`、`bind_migration_2879:90`、`bind_migration_2880:112`、`bind_migration_2881:95`、`iam_orphan_ledger_2773:73`、`iam_sync_scope_2767:51`、`repair_service_2513:55`、`settlement_spec_preview_2424:27`、`technician_options_3123:50`、`wx_failure_2598:140` | 只在 `TUNELOOP_TEST_ALLOW_SKIP=1` 显式降级时触发；默认 gate 由 `SetupTestDB` `t.Fatalf`（fail-closed），是有意设计的 opt-in 逃生门 |
| `IAM_NAMESPACE not set` | 2 | `cus_perm_test.go:35,110` | 外部 IAM 集成类；`skipIfNoIAM` 已做 env + 可达性判定 |
| IAM 集成环境 | 4 | `iam_integration_test.go:30,36,43,721` | 依赖真实 beaconiam；#2284 明确「外部 IAM 不可达时不得判红」 |

> 退役/改写后 `t.Skip` 总数 **19**，无条件占位 skip **0**。

## 变更设计

### D1 守卫（`scripts/check-test-skips.sh`）

- 扫描根**显式**：`--root <repo>/backend` → 只遍历 `<root>/handlers/*_test.go`（与 `scripts/check-test-fixtures.sh` 同口径，禁止裸 `.`）。
- 分类算法（唯一实现，禁止复制到 pre-ready/其它脚本）：
  1. 当前 `t.Skip`/`t.Skipf` 所在函数名匹配 `^skipIf[A-Za-z0-9_]*$` → `GUARDED`；
  2. 否则向上找**缩进更小**的最近非空非注释行，若以 `if ` / `else` / `} else` 开头 → `GUARDED`；
  3. 该行或上一行含 `// test-skip:allow <reason>` → `ALLOWED`；
  4. `file:func` 命中内嵌 `BASELINE=(...)`（或 `--baseline-file` 覆盖）→ `BASELINED`；
  5. 其余 → `VIOLATION`。
- 输出：`SCANNED=` / `GUARDED=` / `ALLOWED=` / `BASELINED=` / `VIOLATIONS=` + `VIOLATION:<relpath>:<line>:<reason>` + `RESULT: PASS|FAIL`；exit 0/1/2（2 = 参数或根不存在）。
- baseline 内嵌 **15 条**（上表 retire 中的 10 处 + rewrite 中的 5 处，`file:func` 形式），Stage 2 完成后**清空为 0**。
- **不接入** pre-ready / gate（#2852 D1 已裁定「静态扫描不做常驻门禁」；接入属另立 Issue）。守卫是仓库内可执行清单，由本单命令与后续人工/计划步骤调用。

### D2 退役/改写执行顺序（Staged Gates，不拆单）

| Stage | 内容 | 完成判据 |
|---|---|---|
| S1 守卫落地 | 新守卫 + 自测（红绿 7 夹具）+ baseline 15 条 | R1 全绿；对 HEAD 跑 `VALIDATIONS=0`（靠 baseline 放行） |
| S2 退役/改写 | `order_test.go`(3)、`user_staff_test.go`(2)、`cus_perm_test.go`(1 删)、`merchant_setup_test.go`(6 删 + 夹具自包含)、删 2 个占位 E2E 文件；baseline 清空 | R2/R3/R4 全绿；`t.Skip`=19、无条件=0 |
| S3 全量验证与墙钟 | `gate-run.sh`（HEAD + `origin/develop` baseline 各一次，写入 gate 缓存供 P5 复用） | R5：新失败 0 + 前/后墙钟 |
| S4 清单文档 | `docs/ops/handlers-test-retirement.md`（34 行分类 / 5 域 / 5 复现命令 / 去重方法 / integration 结论 / 墙钟前后） | R6 全绿 |

> 不拆单的理由（见 D10）：S1↔S2 共用同一 baseline 文件（拆单会让两个 Issue 编辑同一行集，必然产生第二份口径）；S4 文档必须同时描述退役前（34/25 行来源）与退役后（19/0）状态，拆单会让同一文档被两个 Issue 先后改写。用分阶段 gate 满足「≥2 个独立工作流必须拆分或分阶段」。

### D3 `merchant_setup_test.go` 夹具改写（#3316 契约）

- 删除 `hasRequiredTables()`（`merchants`/`site_members` 已在 `testfixtures.allTables`，守卫恒真且读全局 DB，危险）。
- 每个用例改用 `testfixtures.SetupTestDB(t)`（自包含 + `ResetTestDB`），`database.GetDB()` 只允许出现在 `SetupTestDB` 之后。
- `TestSetup_GetSetupStatus` 的 `hasUsers()` 断言保持（`SetupTestDB` 后确定性为 false，消除用例顺序耦合）。
- 不改 `backend/handlers/testfixtures/**`、不改测试库生命周期。

### D4 `user_staff` 两例的 IAM mock 契约

- 复用 `services.SetIAMInternalURLForTesting(httptest.NewServer(...).URL)` + `t.Cleanup(func(){ services.SetIAMInternalURLForTesting("") })`（`merchant_member_test.go` / `account_merge_replay_test.go` 已验证的模式）。
- mock 端点（**外部 beaconiam，不是本仓路由**）：`auth/token`（client_credentials）与 `organizations/{org}/users/{sub}/bind`（clear 成功返回 200；失败用例返回 500）。
- `TestUpdateUser_SiteIDClear`：seed `site_members` 归属行 + `users.iam_sub` → `{"site_id":"00000000-0000-0000-0000-000000000000"}` → 200 + `users.org_id` 为 NULL。
- `TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate`：两个不同 org 的 site，unbind 返回 500 → **502** + `code=50000` + `users.org_id`/`site_members.site_id` 保持原值（旧 skip 文案写的 500 是错的，以 `performSiteTransfer` 的 `StatusBadGateway` 为准）。

### D5 `order_test.go` 三例改写

- 建单入口改为 `POST /api/user/orders` + `NewUserRentalHandler().CreateOrder`，actor 用 `testutil.MakeOrderingCustomer(userID)`（顾客域，`#3126`）。
- fixture：`testfixtures.SeedTenantFK` / `SeedSiteFK` / `testutil.SeedVerifiedCustomer`；instrument 需 `org_id`（`resolveOrderOrgID`）+ `pricing`（`daily_rent`），否则退化为 `40002`。
- `TestLeaseFlow_CompleteLifecycle` 保留 Step2–Step5（get/pay/pickup/return）断言不变；`TestLeaseFlow_CancelOrder` 保留 cancel 状态断言；`TestLeaseFlow_CreateOrder_InstrumentNotAvailable` 断言 400 + `40002`。

### D6 重复用例判定（不合并）

- 方法（可复现，文档 §4 记录）：按顶层 `func Test` 切块 → 去除注释/空行 → 字符串字面量、数字、标识符归一化 → token 集合 Jaccard 相似度；域筛选 `repair|merchant|iam|auth|bind|staff|face|order|rental|lease`；阈值 ≥0.55 输出候选。
- 实测：repair 98 用例/64 对、merchant 101/61、IAM 239/126、face 60/27、order 69/18 达到阈值；逐对检查后**全部为共享 fixture 造成的结构相似**（同域不同断言/不同 fixture），**未发现同一行为被两个用例重复覆盖**。
- 最接近的一对：`user_staff_test.go::TestUpdateUser_SiteIDNoChange`（请求体不带 `site_id`）vs `user_staff_site_noop_2429_test.go::TestUpdateUser_SameSiteSkipsIAM_2429`（带相同 `site_id`）；前置条件不同 → **两者都保留**。
- 结论：本单**不合并**任何用例；退役文件的 Issue 溯源写进文档 §1/§2（`/ 移到哪个文件`）。若 Auditor 判出真重复，按 `plan_gap` 回 Architect（不自行扩面删除）。

### D7 长期 skip / integration 结论

- 19 处 keep 全部是「环境条件 / opt-in」，不是长期 E2E 占位；占位 E2E 3 处已在本单退役。
- 结论：**不**在本单实施 unit/integration 分层与独立套件（#3357 已判 Out of Scope）。成本评估写入文档 §5：需要新增 build tag + gate/Makefile 入口 + 未设环境时的显式 skip 策略 + batch gate 纳入 integration 集合，涉及 6–10 个文件与 gate 口径变更，应另立 Issue。
- 环境变量清单（`TUNELOOP_TEST_ALLOW_SKIP` / `BEACONIAM_INTERNAL_URL` / `IAM_NAMESPACE` / `IAM_SECRET`）写入文档 §5，避免「需要 IAM 就 skip」再次成为黑箱。

### D8 #3162 退役字段兼容断言不得按关键词删除

`intro_letter_2057_test.go`、`second_doc_retire_3162_test.go`、`face_second_doc_1924_test.go`、`face_review_name_check_3298_test.go` 中的 `intro_letter` / `second_doc_type` 引用是**退役后的只读/兼容断言**，本单**保留**（Out of Scope 显式列出）。判定依据：`#3162` 已 `status:done`，这些文件断言「不再要求」而非「仍要求」。

### D9 墙钟口径（不做第二次全量）

- `BEFORE_DURATION_SEC`：仓库内既有同命令（`-p 1`）实测 `docs/evidence/batch/2026-12-03-2949/full-gate.txt` 的 `DURATION_SEC=925`（commit `d0a4d8f63`），作为退役前参考值。
- `AFTER_DURATION_SEC`：R5 在 fix commit 上测得的 wall clock。
- 预期 delta ≈ 0：被退役的 3 个占位用例本就只 `t.Skip`（不建 fixture），3 个 order 用例与 5 个其它 skip 也不产生测试执行；**本单不承诺墙钟下降**。真正的下降依赖 #3357 的重复全量消除与 #3339/#3340 的测试库隔离。
- 不额外跑第二次全量：R5 用 `gate-run.sh` 写 gate 缓存，P5（独立 Issue）在相同 commit/命令上命中缓存，避免第四次执行。

### D10 Workload = L

9 个产品/文档文件 + 6 条证据行，超过 S/M 边界（`docs/ops/workload-sizing.md`：L = >5 files 或 >4 evidence rows）。Issue 原 `size:M` 由 `accept` 按本 `### Workload` 改写为 `size:L`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| (R1) 守卫自测红绿 | `scripts/tests/test_check_test_skips.sh` | `bash scripts/tests/test_check_test_skips.sh` | 7 个合成夹具（guarded-if / skipIf* / 无守卫占位 / allow 标记 / baseline 命中 / else 分支 / env 条件） | repo（bash） | 7/7 期望成立；无守卫占位 exit 1 且输出 `VIOLATION:`；allow/baseline/guarded 均 exit 0 | `bash scripts/verify-3358.sh r1 > docs/evidence/3358/R1-guard-selftest.txt` |
| (R2) 守卫对仓库实跑（退役前 baseline → 退役后 0 违规） | `scripts/check-test-skips.sh` | `bash scripts/check-test-skips.sh --root backend` | 退役后 HEAD（19 处 keep） | repo（bash） | 基线 34 → HEAD 19；`GUARDED=19`、`BASELINED=0`、`VIOLATIONS=0`、`RESULT: PASS` | `bash scripts/verify-3358.sh r2 > docs/evidence/3358/R2-guard-scan.txt` |
| (R3) order 路径迁移 3 例改写 | `backend/handlers/order_test.go` | `cd backend && go test ./handlers -run '^(TestLeaseFlow_CompleteLifecycle|TestLeaseFlow_CancelOrder|TestLeaseFlow_CreateOrder_InstrumentNotAvailable)$' -count=1 -v` | 改写后（真实测试库） | backend（Go） | 3 个顶层用例 PASS、0 SKIP、0 FAIL；不可租乐器仍返回 400/`40002` | `bash scripts/verify-3358.sh r3 > docs/evidence/3358/R3-targeted-tests.txt` |
| (R3) user_staff IAM 2 例改写（mock IAM） | `backend/handlers/user_staff_test.go` | `cd backend && go test ./handlers -run '^(TestUpdateUser_SiteIDClear|TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate)$' -count=1 -v` | mock IAM 200 / 500 两态 | backend（Go） | clear → 200 且 `org_id` 为 NULL；unbind 失败 → 502/`50000` 且本地归属不变；0 SKIP | 同 R3 产物 |
| (R3) 占位与死守卫退役（cus_perm + merchant_setup） | `backend/handlers/cus_perm_test.go`、`backend/handlers/merchant_setup_test.go` | `cd backend && go test ./handlers -run '^(TestSetup_GetSetupStatus|TestMerchant_ListMerchants|TestMerchant_CreateMerchant|TestMerchant_DeleteMerchant_WithActiveSites|TestSiteMember_ListMembers|TestSiteMember_LastManagerProtection|TestSiteMember_RemoveLastManager)$' -count=1 -v` | `SetupTestDB` 自包含 | backend（Go） | 7 个用例 PASS、0 SKIP；`hasRequiredTables` 引用数为 0；cus_perm 占位用例已删除 | 同 R3 产物 |
| (R3) 两个占位 E2E 文件退役 | `backend/handlers/exception_isolation_e2e_test.go`、`backend/handlers/forwarding_session_e2e_test.go` | `git ls-files backend/handlers` | 删除后 | repo（git） | 两文件不存在；替代覆盖指针写入文档 §1/§2.5 | 同 R3 产物 |
| (R4) testfixtures 契约 + 编译冒烟 | `backend/handlers/merchant_setup_test.go`、`backend/handlers/order_test.go` | `bash scripts/check-test-fixtures.sh`；`cd backend && go build ./...`；`cd backend && go test ./... -run '^$' -count=1` | 改写后 HEAD | backend（Go） | `VIOLATIONS=0`、`GRANDFATHER=7`；build exit 0；全包编译冒烟 exit 0；无局部 DDL/TRUNCATE 新增 | `bash scripts/verify-3358.sh r4 > docs/evidence/3358/R4-fixtures-compile.txt` |
| (R5) 删除后不扩大失败集 + 墙钟 | `scripts/verify-3358.sh` | `bash scripts/verify-3358.sh r5`（内部：`gate-run.sh --commit HEAD --command 'bash scripts/gate.sh --stream'` + 同命令在 `origin/develop` 临时 detached worktree） | fix commit 干净树 | backend（全量，host 锁） | 新失败 0、新 panic 0；HEAD/baseline 结果均存在；记录前/后 wall clock 秒 | `bash scripts/verify-3358.sh r5 > docs/evidence/3358/R5-gate.txt` |
| (R6) 退役/去重清单文档落库 | `docs/ops/handlers-test-retirement.md` | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` | 文档落库（S4） | repo（bash/git） | 34 行分类、5 个域、5 条复现命令、`DEDUP_METHOD` 与 `INTEGRATION_DECISION` 各 1、退役后 `HANDLERS_TEST_FILES=424`/`HANDLERS_TESTS=1431`、墙钟前后一致 | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` |

> 矩阵行数（9）≠ 合同行数（6），按 `verification-matrix.md` 规则 25：每个合同行 ID 至少出现在一条矩阵行（R1–R6 全覆盖），每条矩阵行至少带一个合同 ID。

## G0 Golden Acceptance

| G0 | fixture（精确输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G1 | `scripts/tests/test_check_test_skips.sh` 内 7 个合成 `_test.go` 夹具 | `scripts/check-test-skips.sh --root <fixture>` | `docs/evidence/3358/R1-guard-selftest.txt` | `SELFTEST_CASES=7`、`SELFTEST_PASS=7`、`SELFTEST_FAIL=0`、`RESULT: PASS`；四个模式退出码 0/1/0/0 | 删掉「上一行以 `if ` 开头 → GUARDED」判定 → 无守卫占位用例 exit 0、`R1_UNGUARDED_EXIT` 变 0 | 首行 `# build=1.0.<fix 短码> # commit=<sha> # dirty=false`；末行 `RESULT: PASS` |
| G2 | 仓库真实 `backend/handlers/*_test.go` + claim-base `base_sha` | `scripts/check-test-skips.sh --root backend` | `docs/evidence/3358/R2-guard-scan.txt` | `R2_BASE_SKIP_TOTAL=34`、`R2_HEAD_SKIP_TOTAL=19`、`R2_HEAD_GUARDED=19`、`R2_HEAD_BASELINED=0`、`R2_HEAD_VIOLATIONS=0` | 退役文件里保留任一无条件 skip → `R2_HEAD_VIOLATIONS≥1`、exit 1；把 baseline 从 15 条直接清空而不退役 → base 侧仍 34、HEAD 侧 violations>0 | 同上 |
| G3 | 一次性测试库（`testfixtures.SetupTestDB`）+ mock IAM httptest | `go test ./handlers -run '<12 个用例名>'` | `docs/evidence/3358/R3-targeted-tests.txt` | `R3_PASS_COUNT=12`、`R3_SKIP_COUNT=0`、`R3_FAIL_COUNT=0`、`R3_DELETED_FILES=0`、`R3_PLACEHOLDER_SKIPS=0` | 把任一用例改回 `t.Skip` → `R3_SKIP_COUNT` 非 0（期望 0）、`R3_PASS_COUNT` 小于 12；unbind 失败期望写 500 → 用例 FAIL | 同上 |
| G4 | 仓库测试树（无夹具） | `bash scripts/check-test-fixtures.sh` + `go build ./...` + `go test ./... -run '^$'` | `docs/evidence/3358/R4-fixtures-compile.txt` | `R4_FIXTURE_VIOLATIONS=0`、`R4_FIXTURE_GRANDFATHER=7`、`R4_BUILD_EXIT=0`、`R4_COMPILE_EXIT=0`、`R4_HAS_REQUIRED_TABLES=0` | 在 `merchant_setup_test.go` 新增局部 `TRUNCATE`/`gorm.Open` → `VIOLATIONS>0`；保留 `hasRequiredTables` → `R4_HAS_REQUIRED_TABLES>0` | 同上 |
| G5 | HEAD + `origin/develop`（detached 临时 worktree） | `scripts/gate-run.sh --command 'bash scripts/gate.sh --stream'` | `docs/evidence/3358/R5-gate.txt` | `R5_NEW_FAILURES=0`、`R5_NEW_PANICS=0`、`R5_HEAD_RESULT_PRESENT=1`、`R5_BASELINE_RESULT_PRESENT=1`、`R5_AFTER_SEC=<n>`、`R5_BEFORE_SEC=<n>` | 改动引入真实回归（如删掉非 skip 用例）→ `R5_NEW_FAILURES>0`；baseline worktree 创建失败 → `R5_BASELINE_RESULT_PRESENT` 变成 0（gate 失败关闭） | 同上 |
| G6 | 退役前 34 行 / 退役后 19 行 + R5 artifact | `bash scripts/verify-3358.sh r6` | `docs/evidence/3358/R6-retirement-doc.txt` | `R6_DOC_ROWS=34`、`R6_DOMAINS=5`、`R6_REPRO_CMDS=5`、`R6_RETIRE=10`、`R6_REWRITE=5`、`R6_KEEP=19`、`R6_DEDUP_METHOD=1`、`R6_INTEGRATION_DECISION=1`、`R6_BEFORE_SEC=925`、`R6_AFTER_SEC_MATCH=1`、`R6_TEST_FILES=424`、`R6_TESTS=1431` | 文档漏掉任一域 → `R6_DOMAINS<5`；文档 AFTER 与 R5 不一致 → `R6_AFTER_SEC_MATCH` 变成 0；漏一行分类 → `R6_DOC_ROWS<34` | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3358.sh r1 > docs/evidence/3358/R1-guard-selftest.txt` | `docs/evidence/3358/R1-guard-selftest.txt` | exit 0；首行 provenance；自测与四种模式的退出码/标记计数；末行 `RESULT: PASS` | `R1_SELFTEST_CASES=7`、`R1_SELFTEST_FAIL=0`、`R1_SELFTEST_EXIT=0`、`R1_GUARDED_EXIT=0`、`R1_UNGUARDED_EXIT=1`、`R1_UNGUARDED_MARKERS=1`、`R1_ALLOW_EXIT=0`、`R1_BASELINE_EXIT=0` | 去掉 guarded 判定 → `R1_GUARDED_EXIT` 变 1、`R1_UNGUARDED_EXIT` 变 0；删掉 allow 分支 → `R1_ALLOW_EXIT` 变 1 | dev |
| R2 | `bash scripts/verify-3358.sh r2 > docs/evidence/3358/R2-guard-scan.txt` | `docs/evidence/3358/R2-guard-scan.txt` | exit 0；首行 provenance；claim-base 基线与 HEAD 的 skip 计数/分类/违规；末行 `RESULT: PASS` | `R2_BASE_SKIP_TOTAL=34`、`R2_HEAD_SKIP_TOTAL=19`、`R2_HEAD_GUARDED=19`、`R2_HEAD_BASELINED=0`、`R2_HEAD_VIOLATIONS=0`、`R2_GUARD_EXIT=0` | 保留任一无条件 skip → `R2_HEAD_VIOLATIONS` 非 0、`R2_GUARD_EXIT` 非 0；baseline 未清空 → `R2_HEAD_BASELINED` 非 0 | dev |
| R3 | `bash scripts/verify-3358.sh r3 > docs/evidence/3358/R3-targeted-tests.txt` | `docs/evidence/3358/R3-targeted-tests.txt` | exit 0；首行 provenance；12 个用例的 `--- PASS:`/`--- SKIP:`/`--- FAIL:` 计数；删除文件与占位 skip 计数；末行 `RESULT: PASS` | `R3_PASS_COUNT=12`、`R3_SKIP_COUNT=0`、`R3_FAIL_COUNT=0`、`R3_RUN_EXIT=0`、`R3_DELETED_FILES=0`、`R3_PLACEHOLDER_SKIPS=0` | 任一用例回退为 `t.Skip` → `R3_SKIP_COUNT` 非 0、`R3_PASS_COUNT` 小于 12；`hasRequiredTables` 未删 → `R3_PLACEHOLDER_SKIPS` 非 0 | dev |
| R4 | `bash scripts/verify-3358.sh r4 > docs/evidence/3358/R4-fixtures-compile.txt` | `docs/evidence/3358/R4-fixtures-compile.txt` | exit 0；首行 provenance；夹具守卫 token、`go build ./...` 与全包编译冒烟退出码、`hasRequiredTables` 引用计数；末行 `RESULT: PASS` | `R4_FIXTURE_VIOLATIONS=0`、`R4_FIXTURE_GRANDFATHER=7`、`R4_FIXTURE_EXIT=0`、`R4_BUILD_EXIT=0`、`R4_COMPILE_EXIT=0`、`R4_HAS_REQUIRED_TABLES=0` | 新增局部 DDL/`gorm.Open` → `R4_FIXTURE_VIOLATIONS` 非 0；编译错误 → `R4_BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3358.sh r5 > docs/evidence/3358/R5-gate.txt` | `docs/evidence/3358/R5-gate.txt` | exit 0；首行 provenance；HEAD 与 `origin/develop` 两次 `gate-run.sh` 的结果存在性、失败集差分、新 panic 计数、前/后 wall clock；末行 `RESULT: PASS` | `R5_NEW_FAILURES=0`、`R5_NEW_PANICS=0`、`R5_HEAD_RESULT_PRESENT=1`、`R5_BASELINE_RESULT_PRESENT=1`、`R5_AFTER_SEC=<n>`、`R5_BEFORE_SEC=<n>` | 删除非 skip 用例导致回归 → `R5_NEW_FAILURES` 非 0；baseline worktree 不可建 → `R5_BASELINE_RESULT_PRESENT` 变成 0 且 exit 非 0 | dev |
| R6 | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` | `docs/evidence/3358/R6-retirement-doc.txt` | exit 0；首行 provenance；文档 34 行分类/5 域/5 复现命令/三态计数/去重与 integration 标记/墙钟一致性/退役后用例数；末行 `RESULT: PASS` | `R6_DOC_ROWS=34`、`R6_DOMAINS=5`、`R6_REPRO_CMDS=5`、`R6_RETIRE=10`、`R6_REWRITE=5`、`R6_KEEP=19`、`R6_DEDUP_METHOD=1`、`R6_INTEGRATION_DECISION=1`、`R6_BEFORE_SEC=925`、`R6_AFTER_SEC_MATCH=1`、`R6_TEST_FILES=424`、`R6_TESTS=1431` | 文档漏域/漏行 → `R6_DOMAINS` 或 `R6_DOC_ROWS` 变小；AFTER 与 R5 不一致 → `R6_AFTER_SEC_MATCH` 变成 0；顺手新增一个 `func Test` → `R6_TESTS` 非 1431 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3358/R1-guard-selftest.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3358/R2-guard-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3358/R3-targeted-tests.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3358/R4-fixtures-compile.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3358/R5-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3358/R6-retirement-doc.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

- provenance 行由 `scripts/verify-lib.sh` 的 `verify_lib_provenance 3358` 写出；末行 `RESULT: PASS|FAIL` 由 `verify_lib_finish 3358` 对账本表 token 生成（token 唯一源 = 本表）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 全局负例：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 34 处 `t.Skip` 原始清单 | `origin/develop:backend/handlers/*_test.go` | `git grep -n 't\.Skip' origin/develop -- 'backend/handlers/*_test.go'` → 34 行，逐行读上下文分类 |
| 退役候选的替代覆盖 | `instrument_loss_test.go`、`audit_jsonb_2062_test.go`、`isolation_matrix_test.go`、`forwarding_session_1934_test.go`、`member_*`/`site_member_*` | `git show` / `git grep -n` 命中用例名与断言（见 D1 表） |
| 夹具契约 | `backend/handlers/testfixtures/db.go` | `allTables` 含 `Merchant`/`SiteMember`；`GetTestDB` 仅在 `TUNELOOP_TEST_ALLOW_SKIP=1` 时返回 nil |
| IAM mock 能力 | `services.SetIAMInternalURLForTesting`、`UnbindUserFromOrganization` | `git grep -n 'SetIAMInternalURLForTesting'`（多处测试在用）；`UnbindUserFromOrganization` 调外部 beaconiam 的 `organizations/{org}/users/{uid}/bind` |
| 迁移订单入口 | `backend/handlers/user_rental.go:454` `CreateOrder` | 路由 `POST /api/user/orders`；顾客 actor `testutil.MakeOrderingCustomer`；不可租 → 400/`40002`「该乐器暂不可租」 |
| 站点转移失败语义 | `backend/handlers/user_staff.go` `performSiteTransfer` | unbind 失败 → `http.StatusBadGateway`(502) + `50000`（旧 skip 文案的 500 已过时） |
| 全量命令唯一入口 | `scripts/gate.sh`、`~/.config/opencode/scripts/gate-command.sh resolve --context pre-ready` | 解析结果 `bash scripts/gate.sh --stream`；并行度只在 `gate.sh` 定义（`-p 1`） |
| 既有墙钟参考 | `docs/evidence/batch/2026-12-03-2949/full-gate.txt` | `DURATION_SEC=925`、`FULL_SUITE_EXIT=0`、`-p 1`、commit `d0a4d8f63` |
| 夹具守卫口径 | `scripts/check-test-fixtures.sh` | `GRANDFATHER=7`；`SCANNED/VIOLATIONS/RESULT` token 形态 |

**工具与盲区（先 dry-run，再落库）**

- 守卫分类是**文本缩进启发式**，不是 Go AST：盲区 = `t.Skip` 出现在闭包/立即调用函数、或 `if` 与 skip 之间插入了缩进更小的语句（如 `defer`）；由 `--baseline-file` 与 `test-skip:allow` 两个显式出口兜底，禁止用「猜」扩大豁免。
- 去重相似度是**筛选**不是判据：共享 fixture 会把结构相似的用例推到高分区（实测 1.00 的对也可能是不同断言）；本单只用于举证「无真重复」，不用于删除。
- `git grep -c` 的计数是**每文件计数**，汇总时按行数求和（`awk -F: '{s+=$NF}'`），不得用 `grep -c` 全量行数替代。
- 扫描根显式：`backend/handlers`，禁止 `grep -rn ... .` 或裸 `find .`（AGENTS.md §Repository Scan Scope）。
- `R5` 的 gate-run 缓存键 = repo_id(common dir+remote) + commit + command + adapter + env + platform；P5 复用前提 = 同一 commit、同一命令、同一 baseline commit（`pre-ready --baseline origin/develop`）。origin/develop 在 R5 与 P5 之间前进 → 缓存失效、P5 重跑（可接受，不判红）。

**损坏输入拒绝**

- claim-base 缺失/不可解析 → `verify-3358.sh r2` 直接 exit 2（不用 `origin/develop` 静默兜底来伪造 base）。
- `docs/evidence/batch/2026-12-03-2949/full-gate.txt` 缺失或 `DURATION_SEC` 非数字 → `r6` exit 2（不写 0 冒充实测）。
- `R5` 任一 gate 结果缺失 / baseline worktree 建不出来 → token 记 0 + exit 1（fail-closed，不用「无新失败」冒充）。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定/违反时 |
|---|---|---|---|---|
| D1 | 分类口径：rewrite 5 / retire 10 / keep 19；退役与改写集合以本计划两张表为准 | Architect | 本计划 accept 即锁定；`/work` 不得「顺手」多删或改 keep 行 | 多删/少删 → `R2/R3` 计数不符，按 `plan_gap` 回 Architect |
| D2 | 守卫不接入 pre-ready/gate，只作仓库内可执行清单 | Architect | 依 #2852 D1（静态扫描不做常驻门禁）+ `check-test-fixtures.sh` 先例 | 若 Auditor 要求接入 → 另立 Issue，不在本单扩面 |
| D3 | 去重不合并任何用例；静态相似度只作筛选 | Architect + Auditor | 文档 §4 记录方法与候选表；Auditor 若判出真重复 → `plan_gap` | 自行合并 → REJECT（无 Issue 溯源） |
| D4 | `merchant_setup_test.go` 用 `SetupTestDB` 自包含，删除 `hasRequiredTables` | Architect | #3316 夹具契约 | 保留全局 DB 读或局部 DDL → `R4` 判红 |
| D5 | `UpdateUser` unbind 失败期望 = 502（不是 500） | Architect | `performSiteTransfer` 现实现 | 写 500 → `R3` 用例 FAIL |
| D6 | 墙钟 BEFORE 采信既有 `-p 1` 实测 925s；AFTER 由 R5 实测；不承诺下降 | Architect | #2651/#3357 口径（避免重复全量） | 伪造 BEFORE/AFTER → `R6_AFTER_SEC_MATCH` 变成 0 |
| D7 | `#3162` 退役字段兼容断言保留，不按关键词删 | Architect | `#3162` 已 done；这些是只读/兼容断言 | 删除 → REJECT（掩盖兼容契约） |
| D8 | 不实施 unit/integration 分层与独立套件 | Architect | #3357 Out of Scope | 扩面 → 回 Architect |
| D9 | 删除的 3 个占位 E2E 用例的 Issue 溯源写入文档 §1/§2.5 | Architect | 本计划 `#3358` 与 `#3357` 链接 | 无溯源删除 → REJECT |
| D10 | 单 Issue + 分阶段 gate（不拆单） | Architect | 见「D2 执行顺序」说明 | 若 Auditor 坚持拆单 → 按 `plan_gap` 回 Architect |

## Out of Scope

- 不把守卫接入 `pre-ready-check.sh` / `gate.sh` / CI（另立 Issue；#2852 D1）。
- 不实施 unit/integration/full 测试分层与独立 integration 套件（#3357 Out of Scope），只给出结论与成本。
- 不改测试库生命周期、模板库/shard 方案（#2341 / #2342）、simple protocol（#3245）、`testfixtures/**`（#3316）。
- 不合并任何重复用例；静态相似度结论以外的去重需另立 Issue。
- 不做并行化 / `t.Parallel` / `-p >1`（#3340 / #3339 / #3315）。
- 不改 `#3162` 退役字段相关兼容断言（`intro_letter_2057_test.go`、`second_doc_retire_3162_test.go`、`face_second_doc_1924_test.go`、`face_review_name_check_3298_test.go`）。
- 不承诺 `all` 墙钟下降（本单只测量并如实记录）。
- 不触碰 `backend/handlers` 之外的产品代码/前端/迁移。

## Files（变更文件清单）

- `docs/ops/handlers-test-retirement.md`
- `scripts/check-test-skips.sh`
- `scripts/tests/test_check_test_skips.sh`
- `scripts/verify-3358.sh`
- `backend/handlers/order_test.go`
- `backend/handlers/user_staff_test.go`
- `backend/handlers/cus_perm_test.go`
- `backend/handlers/merchant_setup_test.go`
- `backend/handlers/exception_isolation_e2e_test.go`
- `backend/handlers/forwarding_session_e2e_test.go`
- `docs/evidence/3358/plan.md`
- `docs/evidence/3358/claim-base.json`
- `docs/evidence/3358/R1-guard-selftest.txt`
- `docs/evidence/3358/R2-guard-scan.txt`
- `docs/evidence/3358/R3-targeted-tests.txt`
- `docs/evidence/3358/R4-fixtures-compile.txt`
- `docs/evidence/3358/R5-gate.txt`
- `docs/evidence/3358/R6-retirement-doc.txt`
- `docs/evidence/3358/evidence.json`
- `docs/evidence/3358/work-summary.md`
- `docs/evidence/3358/pre-ready-3358.json`

### Workload

- Size: L
- Basis: 9 个产品/文档文件（8 改 1 删 2 删合计 10 个路径）+ 1 个守卫自测 + 6 条证据行 + 2 次全量（HEAD/baseline，gate-run 缓存供 P5 复用）；无 migration/API/跨仓依赖
- Confidence: high



*Model: deepseek/deepseek-v4.1-flash*

