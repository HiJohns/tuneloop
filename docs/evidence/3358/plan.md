## Accepted Plan (Rev 2)

Issue: #3358 — [Follow-up of #3357] Phase 2：handlers 测试退役/去重清单（34 处 t.Skip / 335 个 Issue 编号文件）
Checks-Index: v1

> **Rev 2 溯源（只改计划层口径，不扩面）**：回应 comment #5 `## Investigation Packet`（`root_cause: plan_gap`）
> 与 Round 1 审计 Bug 2 / Bug 4。执行侧已完成 S1/S2/S4 与 R1/R2/R3/R5/R6 的 Bug 1 / Bug 3 / Low 修复
> （code fix `9615a317c`，evidence `156158794`）；Rev 2 只冻结下面 5 项口径，**不新增业务改动**：
>
> | plan_delta（comment #5） | Rev 2 裁定 | 落点 |
> |---|---|---|
> | 1. (R4) 冻结行自相矛盾（`VIOLATIONS` = 0 vs「无局部 DDL **新增**」） | 采 **选项 A**：delta 语义 + 分离 token；存量违规归 #3363 | D11 / 矩阵 (R4) / 合同 R4 / Out of Scope |
> | 2. D5「断言不变」与 handler 现语义冲突 | 补「被翻转的既有断言」台账 3 行（文件:行 / 旧→新 / 依据）+ 合同负例 `R3_FLIP_OLD_ASSERTIONS` | D5 / 合同 R3 / 文档 §2.1 |
> | 3. 墙钟 BEFORE 口径（925s 与同机 AFTER 不可比） | 验收口径改为**同机 baseline 实测**；历史 925s 降级为仅记录 | D9 / 合同 R5,R6 / Decision Lock D6 |
> | 4. R5 是否允许 `--no-cache` 实跑 | 允许且要求（缓存命中无 `DURATION_SEC`，会把 AFTER 变成 0）；P5 因此重跑一次属已接受成本 | D9 / 合同 R5 |
> | 5. `RESULT: FAIL` 全局负例与 R4 保留原始守卫输出互斥 | 全局负例改判**末行**：正文可保留原始 `RESULT: FAIL`，末行必须是 `RESULT: PASS` | Artifact Provenance / D12 |
>
> 其余章节（34 处三态分类、D1/D2/D3/D4/D6/D7/D8/D10、Files、Workload）与 Rev 1 完全一致；
> 只是 R4/R5/R6 的**期望值与 token 名**按本节改写。**Rev 2 生效即取代 Rev 1 的矩阵/合同行**，
> 执行侧按 Rev 2 重生成 R3/R4/R5/R6（R1/R2 语义未变，可复用同一 fix commit 的产物）。

> **Analyze 上下文（light 节点只读，2026-12-12）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,size:L" --files "<本计划 Files 清单>" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（3 个 baseline + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `WARN:CHECK_UNKNOWN_TAG size:L`：状态/规模标签不在 `prompts/checks/index.tsv`，按原样登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：未选中模块一律「未选中即禁止打开」，改为内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED migration-audit`（本单零 `database/migrations/` 变更）、`SKIP:CHECK_NOT_SELECTED db-migration-check`（零模型/表变更）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（`AGENTS.md §Core Documents` 不含 `docs/ops/*` 测试文档）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（无数据/报表链路）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（无产品代码路径变更，只动 `_test.go` 与脚本）、`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（无前端）。
> - 轻/重边界：本轮**未**运行 `go build`/`go test`/`npm`/`make`/pre-ready，**未**创建 worktree；只做 `git show`/`git grep`/`git ls-tree`/`gh`/`awk`/`python3` 只读统计（见 Input Truth）。
> - `contract-check` / `external-api-check` 不适用：本单零 endpoint、零 JSON 契约、零表单字段变更（diff 只含 `backend/handlers/*_test.go` 与 `scripts/*.sh`、`docs/ops/*.md`），按「未触发」登记，不为凑模块编造契约行。
> - Rev 2 额外只读核对（可复现）：审计 Bug 2/4 的两处事实（守卫在两棵树都报同一违规；三条断言翻转与 handler 现语义一致）本轮已用 `git show`/`git grep` 逐条复核，见 D5 / D11。

## 现状核对（只读，`origin/develop` claim base = `295f40ff8`）

| 对象 | 现状 | 证据（复现命令） |
|---|---|---|
| handlers 测试文件 | **426** | `git ls-tree -r origin/develop --name-only backend/handlers \| grep -c '_test\.go$'` |
| 顶层 `func Test` | **1435** | `git grep -c '^func Test' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| `t.Skip` 总数 | **34** | `git grep -c 't\.Skip' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| 带 Issue 编号的文件 | **335** | `git ls-tree -r origin/develop --name-only backend/handlers \| grep '_test\.go$' \| grep -cE '_[0-9]{3,5}_test\.go$'` |
| `t.Parallel` | **0** | `git grep -c 't\.Parallel' origin/develop -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s+0}'` |
| 34 处 skip 分类 | **rewrite 5 / retire 10 / keep 19**（见下节） | `git grep -n 't\.Skip' origin/develop -- 'backend/handlers/*_test.go'` |
| 夹具守卫（`check-test-fixtures.sh`） | HEAD 与 claim base **同为 `SCANNED` 424 / `GRANDFATHER` 7 / `DDL` 1 / `VIOLATIONS` 1**；唯一违规文件为 `registration_address_3313_test.go`（`Migrator().DropTable`），**存量、非本单引入** | `bash scripts/check-test-fixtures.sh`（HEAD 与 `git worktree add --detach <base_sha>` 两棵树）；`git grep -c 'Migrator()\.\(DropTable\|CreateTable\)' origin/develop -- 'backend/handlers/*_test.go'` |
| 全量 gate 既有失败集 | HEAD 与 baseline **各 13 个、集合完全相同**（`NEW_FAILURES=0`），均非本单引入 | `docs/evidence/3358/R5-gate.txt`（`HEAD_FAILURE:` / `BASE_FAILURE:` 13+13 行、两侧 sha256 相同） |
| 同机墙钟 | baseline 164s / fix commit 168s（同命令 `bash scripts/gate.sh --stream`、`-p 1`） | `docs/evidence/3358/R5-gate.txt` 的 `SAME_HOST_BASELINE_SEC` / `R5_AFTER_SEC` |
| `testfixtures` 表清单 | 含 `Merchant` / `SiteMember` 等 85+ 表；`SetupTestDB` 仅在 `TUNELOOP_TEST_ALLOW_SKIP=1` 时返回 nil | `git show origin/develop:backend/handlers/testfixtures/db.go`（`allTables` / `GetTestDB`） |
| 存量违规承接单 | **#3363**（`status:accepted`，`size:S`，标题为「registration_address_3313_test.go 夹具契约违规收敛」） | `gh issue view 3363 --json labels,title` |

> 口径说明：本单**不**承诺 `all` 墙钟下降（退役的占位用例本就只 `t.Skip`，不建 fixture）；
> 真正的下降依赖 #3357 的重复全量消除与 #3339/#3340 的测试库隔离。Rev 2 只要求把
> 「前/后」写成**同机、同命令**的可比值。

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
| `merchant_setup_test.go:70,106,158` | `TestMerchant_ListMerchants` / `_CreateMerchant` / `_DeleteMerchant_WithActiveSites` | `hasRequiredTables()` 死守卫（`allTables` 恒建 `merchants`）；且在 `initTestDB` 之前读全局 `database.GetDB()` | 改写为 `SetupTestDB`（见 D3）；文档 §1 + §2.2 |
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
- baseline 内嵌 **15 条**（retire 10 + rewrite 5，`file:func` 形式），S2 完成后**清空为 0**。
- **不接入** pre-ready / gate（#2852 D1 已裁定「静态扫描不做常驻门禁」；接入属另立 Issue）。守卫是仓库内可执行清单，由本单命令与后续人工/计划步骤调用。

### D2 退役/改写执行顺序（Staged Gates，不拆单）

| Stage | 内容 | 完成判据 |
|---|---|---|
| S1 守卫落地 | 新守卫 + 自测（红绿 7 夹具）+ baseline 15 条 | R1 全绿；对 HEAD 跑 `VIOLATIONS` = 0（靠 baseline 放行） |
| S2 退役/改写 | `order_test.go`(3)、`user_staff_test.go`(2)、`cus_perm_test.go`(1 删)、`merchant_setup_test.go`(6 删 + 夹具自包含)、删 2 个占位 E2E 文件；baseline 清空 | R2/R3/R4 全绿；`t.Skip`=19、无条件=0 |
| S3 全量验证与墙钟 | `gate-run.sh --no-cache`（HEAD + 同机 baseline 各一次） | R5：新失败 0 + 同机前/后墙钟 |
| S4 清单文档 | `docs/ops/handlers-test-retirement.md`（34 行分类 / 5 域 / 5 复现命令 / 翻转台账 / 去重方法 / integration 结论 / 墙钟前/后 / 存量违规回链 #3363） | R6 全绿 |

> 不拆单的理由（见 D10）：S1↔S2 共用同一 baseline 文件；S4 文档必须同时描述退役前（34 行）与退役后（19 行）状态。用分阶段 gate 满足「≥2 个独立工作流必须拆分或分阶段」。

### D3 `merchant_setup_test.go` 夹具改写（#3316 契约）

- 删除 `hasRequiredTables()`（`merchants`/`site_members` 已在 `testfixtures.allTables`，守卫恒真且读全局 DB，危险）。
- 每个用例改用 `testfixtures.SetupTestDB(t)`（自包含 + `ResetTestDB`），`database.GetDB()` 只允许出现在 `SetupTestDB` 之后。
- `TestSetup_GetSetupStatus` 的 `hasUsers()` 断言保持（`SetupTestDB` 后确定性为 false，消除用例顺序耦合）。
- 同文件 `TestSite_DeleteWithRentedInstruments` 允许随夹具改写补 `SeedTenantFK`（同域前置、行为不变），**必须**在文档 §2.2 登记（Rev 1 审计 Low 即此项）；未登记 → R6 文档核对判红。
- 不改 `backend/handlers/testfixtures/**`、不改测试库生命周期。

### D4 `user_staff` 两例的 IAM mock 契约

- 复用 `services.SetIAMInternalURLForTesting(httptest.NewServer(...).URL)` + `t.Cleanup(func(){ services.SetIAMInternalURLForTesting("") })`（`merchant_member_test.go` / `account_merge_replay_test.go` 已验证的模式）。
- mock 端点（**外部 beaconiam，不是本仓路由**）：`auth/token`（client_credentials）与 `organizations/{org}/users/{sub}/bind`（clear 成功返回 200；失败用例返回 500）；stub **必须计数** unbind 调用次数。
- `TestUpdateUser_SiteIDClear`：seed `site_members` 归属行 + `users.iam_sub` → `{"site_id":"00000000-0000-0000-0000-000000000000"}` → 200 + `users.org_id` 为 NULL + **unbind 恰好 1 次**（防「本地清了但没调 IAM」）。
- `TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate`：两个不同 org 的 site，unbind 返回 500 → **502** + `code=50000` + `users.org_id`/`site_members.site_id` 保持原值 + 502 来自该次 IAM 调用（旧 skip 文案写的 500 是错的，以 `performSiteTransfer` 的 `StatusBadGateway` 为准）。

### D5 `order_test.go` 三例改写 + 被翻转的既有断言台账（Rev 2 新增，强制）

建单入口改为 `POST /api/user/orders` + `NewUserRentalHandler().CreateOrder`，actor 用
`testutil.MakeOrderingCustomer(userID)`（顾客域，`#3126`）。fixture：
`testfixtures.SeedTenantFK` / `SeedSiteFK` / `testutil.SeedVerifiedCustomer`；instrument 需
`org_id`（`resolveOrderOrgID`）+ `pricing`（`daily_rent`），否则退化为 `40002`。

**被翻转的既有断言（AGENTS.md《语义变更：必须翻转旧断言》台账；Rev 2 冻结）**

| # | 文件:行（claim base `295f40ff8`） | 用例 | 旧期望 | 新期望 | 理由（当前 handler 语义，已在 `origin/issue-3358` 核对） |
|---|---|---|---|---|---|
| F1 | `backend/handlers/order_test.go:123` | `TestLeaseFlow_CompleteLifecycle` Step2 | `status == "pending"` | `models.OrderStatusReserved`（`reserved`） | `backend/handlers/user_rental.go:861` `Status: models.OrderStatusReserved`（新单先支付，`#2352` Rev.2 D1） |
| F2 | `backend/handlers/order_test.go:207` | `TestLeaseFlow_CancelOrder` | `instrument.stock_status == "unavailable"` | `models.StockStatusRented`（`rented`） | `backend/handlers/user_rental.go:1031` `Update("stock_status", models.StockStatusRented)` |
| F3 | `backend/handlers/order_test.go:171` | `TestLeaseFlow_CompleteLifecycle` Step5 | `new_status == "completed"` | `models.OrderStatusReturning`（`returning`） | `backend/handlers/order.go:1130` `"new_status": models.OrderStatusReturning`（验收/定损在 staff 侧） |

- **未翻转**（必须保持）：Step1 建单 201 + `20000`、Step3 `paid`、Step4 `in_lease`、CancelOrder 后
  `instrument.stock_status == available`、可租性失败 400 + `40002`。
- 旧断言**从未真实执行**（三个用例整体 `t.Skip`），因此翻转不改变任何历史绿/红结论；台账同源写入
  `docs/ops/handlers-test-retirement.md` §2.1（Rev 2 要求该表带 `<!-- flip-ledger:start -->` 块与
  `| F1 |`/`| F2 |`/`| F3 |` 三行，供 R6 计数）。
- 负例（机器判定）：对三处旧断言的精确文本计数求和 → `R3_FLIP_OLD_ASSERTIONS` 必须为 0
  （`status == "pending"` 的 Step2 断言、`stock_status == "unavailable"` 的 Cancel 断言、
  `new_status == "completed"` 的 Step5 断言各计 1，任一恢复即非 0）。

### D6 重复用例判定（不合并）

- 方法（可复现，文档 §4 记录）：按顶层 `func Test` 切块 → 去除注释/空行 → 字符串字面量、数字、标识符归一化 → token 集合 Jaccard 相似度；域筛选 `repair|merchant|iam|auth|bind|staff|face|order|rental|lease`；阈值 ≥0.55 输出候选。
- 实测：repair 98 用例/64 对、merchant 101/61、IAM 239/126、face 60/27、order 69/18 达到阈值；逐对检查后**全部为共享 fixture 造成的结构相似**，**未发现同一行为被两个用例重复覆盖**。
- 最接近的一对：`user_staff_test.go::TestUpdateUser_SiteIDNoChange`（请求体不带 `site_id`）vs `user_staff_site_noop_2429_test.go::TestUpdateUser_SameSiteSkipsIAM_2429`（带相同 `site_id`）；前置条件不同 → **两者都保留**。
- 结论：本单**不合并**任何用例；退役文件的 Issue 溯源写进文档 §1/§2（`/ 移到哪个文件`）。若 Auditor 判出真重复，按 `plan_gap` 回 Architect。

### D7 长期 skip / integration 结论

- 19 处 keep 全部是「环境条件 / opt-in」，不是长期 E2E 占位；占位 E2E 3 处已在本单退役。
- 结论：**不**在本单实施 unit/integration 分层与独立套件（#3357 已判 Out of Scope）。成本评估写入文档 §5：需要新增 build tag + gate/Makefile 入口 + 未设环境时的显式 skip 策略 + batch gate 纳入 integration 集合，涉及 6–10 个文件与 gate 口径变更，应另立 Issue。
- 环境变量清单（`TUNELOOP_TEST_ALLOW_SKIP` / `BEACONIAM_INTERNAL_URL` / `IAM_NAMESPACE` / `IAM_SECRET`）写入文档 §5。

### D8 #3162 退役字段兼容断言不得按关键词删除

`intro_letter_2057_test.go`、`second_doc_retire_3162_test.go`、`face_second_doc_1924_test.go`、`face_review_name_check_3298_test.go` 中的 `intro_letter` / `second_doc_type` 引用是**退役后的只读/兼容断言**，本单**保留**（Out of Scope 显式列出）。判定依据：`#3162` 已 `status:done`，这些文件断言「不再要求」而非「仍要求」。

### D9 墙钟口径（Rev 2 改写：同机 baseline 为唯一验收值）

- **验收口径（target_semantics）**：`BEFORE` = **同机 baseline** 实测（同一 host、同一命令
  `bash scripts/gate.sh --stream`、同一 DB/IAM 环境，`-p 1`），即 R5 在 `origin/develop` detached
  worktree 上跑出的 `SAME_HOST_BASELINE_SEC`；`AFTER` = fix commit 上的同命令实测。
- **历史基线（historical_baseline，仅记录、不可比）**：`docs/evidence/batch/2026-12-03-2949/full-gate.txt`
  的 925s 来自另一台构建机的历史全绿跑；Rev 2 要求它在文档中以 `HISTORICAL_REF_SEC` 字段记录并
  显式标注「不可比」，**不**作为验收值，也**不**参与任何 delta 结论。
- **`--no-cache`（Rev 2 授权）**：R5 必须用 `gate-run.sh --no-cache` 实跑——缓存命中没有
  `DURATION_SEC`，会把 AFTER 变成 0（Rev 1 审计 Bug 3 的根因之一）。代价：pre-ready P5 命中不了
  R5 的缓存，会在 fix commit 上重跑一次全量；这是**已接受的成本**，不得记为失败，也不得为了
  复用缓存而伪造墙钟。
- R6 必须给出一条「篡改 AFTER → 拒绝」的负例（`R6_NEG_TAMPER_MATCH` 为 0），以及
  「文档 BEFORE = R5 同机 baseline」的一致性断言（`R6_BEFORE_SEC_MATCH` 为 1），
  使两条断言都可失败（Rev 1 审计 Bug 1 的教训：占位符让断言永真）。

### D10 单 Issue + 分阶段 gate（不拆单）

见 D2。若 Auditor 坚持拆单 → 按 `plan_gap` 回 Architect，不自行扩面。

### D11 (R4) 夹具守卫口径 = delta（Rev 2 新增，选项 A）

- **事实**：`scripts/check-test-fixtures.sh` 在 HEAD 与 claim base（`295f40ff8`）两棵树输出相同的
  `SCANNED` 424 / `GRANDFATHER` 7 / `DDL` 1 / `VIOLATIONS` 1，唯一违规是 `registration_address_3313_test.go`
  的 `Migrator().DropTable`；该文件**不在**本单 Files，也**不是**本单引入。
- **裁定（A）**：本单验收口径改为**相对 claim base 的增量**：
  - `R4_FIXTURE_DELTA`（新增违规数）必须为 0；
  - 同时冻结两侧**总量**（HEAD / base 各 1 条）与 `R4_FIXTURE_GRANDFATHER`，避免「两个空集相减」
    的空真；
  - 产物保留守卫**原始输出**（`SCANNED=` / `GRANDFATHER=` / `CONN=` / `DDL=` / `TRUNCATE=` /
    `VIOLATIONS=` / `VIOLATION:<rule>:<file>` / 守卫自己的 `RESULT: FAIL`），**禁止**吞掉或改名；
    另以 `R4_GUARD_RAW_VIOLATIONS` / `R4_GUARD_RAW_RESULT_IS_FAIL` 两个数值 token 把原始事实
    变成可判定的断言。
- **不选 B 的理由**：B 要把 `registration_address_3313_test.go` 纳入本单 Files，本单就从「测试退役/
  去重」扩面到 #3313（`status:waitForConfirm`，地址丢失 bug）的测试夹具，并与其后续改动冲突。
- **承接单**：存量违规归 **#3363**（`status:accepted`，`size:S`），Out of Scope 显式登记该文件与
  回链；文档必须出现该 Issue 编号（`R6_KNOWN_VIOLATION_LINKED`）。**Work Summary 必须引用 #3363**，
  不得再用「建议另立单」代替 Issue 编号（Rev 1 审计 Bug 5）。
- **失效条件（显式）**：若 #3363 在分支合并前落到 `origin/develop`（两侧违规数变成 0），
  本行的冻结值即失效 → 按 `plan_gap` 回 Architect 出 Rev 3，执行侧**不得**自行改 token 值。

### D12 Artifact Provenance 负例措辞（Rev 2 新增）

Rev 1 的全局负例「产物内不得出现 `RESULT: FAIL`」与 D11「保留守卫原始 `RESULT: FAIL`」互斥。
Rev 2 改为**末行判据**：产物正文允许出现原始 `RESULT: FAIL`（存量违规证据），但
**末行必须是 `RESULT: PASS`**（由 `verify_lib_finish` 生成），且全文不得出现
`MISS:` / `VALUE_MISMATCH:` / `BAD_ARTIFACT:` / `EMIT_INVALID:`。守卫的原始结论改用
`R4_GUARD_RAW_RESULT_IS_FAIL` 表达，不靠「删除原文」掩盖。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| (R1) 守卫自测红绿 | `scripts/tests/test_check_test_skips.sh` | `bash scripts/tests/test_check_test_skips.sh` | 7 个合成夹具（guarded-if / skipIf* / 无守卫占位 / allow 标记 / baseline 命中 / else 分支 / env 条件） | repo（bash） | 7/7 期望成立；无守卫占位 exit 1 且输出 `VIOLATION:`；allow/baseline/guarded 均 exit 0 | `bash scripts/verify-3358.sh r1 > docs/evidence/3358/R1-guard-selftest.txt` |
| (R2) 守卫对仓库实跑（退役前 baseline → 退役后 0 违规） | `scripts/check-test-skips.sh` | `bash scripts/check-test-skips.sh --root backend` | 退役后 HEAD（19 处 keep） | repo（bash） | 基线 34 → HEAD 19；`GUARDED`=19、`BASELINED`=0、`VIOLATIONS`=0、`RESULT: PASS` | `bash scripts/verify-3358.sh r2 > docs/evidence/3358/R2-guard-scan.txt` |
| (R3) order 路径迁移 3 例改写（含 3 条断言翻转 + 旧断言清零） | `backend/handlers/order_test.go` | `cd backend && go test ./handlers -run '^(TestLeaseFlow_CompleteLifecycle\|TestLeaseFlow_CancelOrder\|TestLeaseFlow_CreateOrder_InstrumentNotAvailable)$' -count=1 -v` | 改写后（真实测试库） | backend（Go） | 3 个顶层用例 PASS、0 SKIP、0 FAIL；不可租乐器仍返回 400/`40002`；D5 台账 F1–F3 生效且三处旧断言计数为 0 | `bash scripts/verify-3358.sh r3 > docs/evidence/3358/R3-targeted-tests.txt` |
| (R3) user_staff IAM 2 例改写（mock IAM + 调用计数） | `backend/handlers/user_staff_test.go` | `cd backend && go test ./handlers -run '^(TestUpdateUser_SiteIDClear\|TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate)$' -count=1 -v` | mock IAM 200 / 500 两态 | backend（Go） | clear → 200、`org_id` 为 NULL、unbind 恰 1 次；unbind 失败 → 502/`50000` 且本地归属不变；0 SKIP | 同 R3 产物 |
| (R3) 占位与死守卫退役（cus_perm + merchant_setup） | `backend/handlers/cus_perm_test.go`、`backend/handlers/merchant_setup_test.go` | `cd backend && go test ./handlers -run '^(TestSetup_GetSetupStatus\|TestMerchant_ListMerchants\|TestMerchant_CreateMerchant\|TestMerchant_DeleteMerchant_WithActiveSites\|TestSiteMember_ListMembers\|TestSiteMember_LastManagerProtection\|TestSiteMember_RemoveLastManager)$' -count=1 -v` | `SetupTestDB` 自包含 | backend（Go） | 7 个用例 PASS、0 SKIP；`hasRequiredTables` 引用数为 0；cus_perm 占位用例已删除 | 同 R3 产物 |
| (R3) 两个占位 E2E 文件退役 | `backend/handlers/exception_isolation_e2e_test.go`、`backend/handlers/forwarding_session_e2e_test.go` | `git ls-files backend/handlers` | 删除后 | repo（git） | 两文件不存在；替代覆盖指针写入文档 §1/§2.5 | 同 R3 产物 |
| (R4) 夹具守卫 **delta** + 原始输出保留 + 编译冒烟（Rev 2 改写） | `backend/handlers/merchant_setup_test.go`、`backend/handlers/order_test.go` | `bash scripts/check-test-fixtures.sh`；`cd backend && go build ./...`；`cd backend && go test ./... -run '^$' -count=1` | 改写后 HEAD vs claim base | backend（Go） | 相对 base 新增违规 0；两侧各 1 条存量违规（同一个 #3363 文件）被**原样保留**在产物里并计数；`GRANDFATHER`=7；build exit 0；全包编译冒烟 exit 0；`hasRequiredTables` 引用 0；产物末行 `RESULT: PASS` | `bash scripts/verify-3358.sh r4 > docs/evidence/3358/R4-fixtures-compile.txt` |
| (R5) 删除后不扩大失败集 + 同机前/后墙钟（Rev 2 改写） | `scripts/verify-3358.sh` | `bash scripts/verify-3358.sh r5`（内部：`gate-run.sh --no-cache` 跑 HEAD + `origin/develop` detached worktree） | fix commit 干净树 | backend（全量，host 锁） | 新失败 0、新 panic 0；两侧结果均落盘；失败集（计数 + 排序清单 + sha256）写入产物；红跑但解析不到失败行 → fail-closed；BEFORE=同机 baseline | `bash scripts/verify-3358.sh r5 > docs/evidence/3358/R5-gate.txt` |
| (R6) 退役/去重清单文档落库（Rev 2 改写：翻转台账 + #3363 回链 + 墙钟一致） | `docs/ops/handlers-test-retirement.md` | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` | 文档落库（S4） | repo（bash/git） | 34 行分类、5 个域、5 条复现命令、翻转台账 3 行、`DEDUP_METHOD` 与 `INTEGRATION_DECISION` 各 1、#3363 回链 1 处、退役后 `HANDLERS_TEST_FILES`=424/`HANDLERS_TESTS`=1431、文档 BEFORE/AFTER 与 R5 同机实测一致、篡改 AFTER 负例被拒 | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` |

> 矩阵行数（9）≠ 合同行数（6），按 `verification-matrix.md` 规则 25：每个合同行 ID 至少出现在一条矩阵行（R1–R6 全覆盖），每条矩阵行至少带一个合同 ID。

## G0 Golden Acceptance

| G0 | fixture（精确输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G1 | `scripts/tests/test_check_test_skips.sh` 内 7 个合成 `_test.go` 夹具 | `scripts/check-test-skips.sh --root <fixture>` | `docs/evidence/3358/R1-guard-selftest.txt` | `SELFTEST_CASES`=7、`SELFTEST_PASS`=7、`SELFTEST_FAIL`=0、`RESULT: PASS`；四个模式退出码 0/1/0/0 | 删掉「上一行以 `if ` 开头 → GUARDED」判定 → 无守卫占位用例 exit 0、`R1_UNGUARDED_EXIT` 变 0 | 首行 `# build=1.0.<fix 短码> # commit=<sha> # dirty=false`；末行 `RESULT: PASS` |
| G2 | 仓库真实 `backend/handlers/*_test.go` + claim-base `base_sha` | `scripts/check-test-skips.sh --root backend` | `docs/evidence/3358/R2-guard-scan.txt` | `R2_BASE_SKIP_TOTAL`=34、`R2_HEAD_SKIP_TOTAL`=19、`R2_HEAD_GUARDED`=19、`R2_HEAD_BASELINED`=0、`R2_HEAD_VIOLATIONS`=0 | 退役文件里保留任一无条件 skip → `R2_HEAD_VIOLATIONS` 非 0 且 exit 1；baseline 未清空 → `R2_HEAD_BASELINED` 非 0 | 同上 |
| G3 | 一次性测试库（`testfixtures.SetupTestDB`）+ mock IAM httptest | `go test ./handlers -run '<12 个用例名>'` | `docs/evidence/3358/R3-targeted-tests.txt` | `R3_PASS_COUNT`=12、`R3_SKIP_COUNT`=0、`R3_FAIL_COUNT`=0、`R3_DELETED_FILES`=0、`R3_PLACEHOLDER_SKIPS`=0、`R3_FLIP_OLD_ASSERTIONS`=0 | 任一用例回退 `t.Skip` → `R3_SKIP_COUNT` 非 0；恢复任意一条旧断言（`status==pending` / `stock_status==unavailable` / `new_status==completed`）→ `R3_FLIP_OLD_ASSERTIONS` 非 0；unbind 失败期望写 500 → 用例 FAIL | 同上 |
| G4 | 仓库测试树（HEAD 与 claim base 两棵树，无夹具） | `bash scripts/check-test-fixtures.sh` + `go build ./...` + `go test ./... -run '^$'` | `docs/evidence/3358/R4-fixtures-compile.txt` | `R4_FIXTURE_DELTA`=0、`R4_FIXTURE_HEAD_VIOLATIONS`=1、`R4_FIXTURE_BASE_VIOLATIONS`=1、`R4_FIXTURE_GRANDFATHER`=7、`R4_GUARD_RAW_VIOLATIONS`=1、`R4_GUARD_RAW_RESULT_IS_FAIL`=1、`R4_BUILD_EXIT`=0、`R4_COMPILE_EXIT`=0、`R4_HAS_REQUIRED_TABLES`=0 | 在 `merchant_setup_test.go` 新增局部 `TRUNCATE`/`gorm.Open` → delta 非 0；把 base worktree 建失败 → `R4_FIXTURE_BASE_VIOLATIONS` 变 0（与冻结值不符判红）；吞掉守卫原始输出 → `R4_GUARD_RAW_*` 缺失判红 | 同上 |
| G5 | HEAD + `origin/develop`（detached 临时 worktree） | `scripts/gate-run.sh --no-cache --command 'bash scripts/gate.sh --stream'` | `docs/evidence/3358/R5-gate.txt` | `R5_NEW_FAILURES`=0、`R5_NEW_PANICS`=0、`R5_HEAD_RESULT_PRESENT`=1、`R5_BASELINE_RESULT_PRESENT`=1、`R5_FAILSET_FAILCLOSED`=0、`R5_BEFORE_IS_SAME_HOST`=1；前/后秒数为实测整数 | 改动引入真实回归（删掉非 skip 用例）→ `R5_NEW_FAILURES` 非 0；gate 红但解析不到失败行且未 fail-closed → `R5_FAILSET_FAILCLOSED` 变 1 且 exit 非 0；BEFORE 仍取历史 925s → `R5_BEFORE_IS_SAME_HOST` 变 0 | 同上 |
| G6 | 退役前 34 行 / 退役后 19 行 + 翻转台账 3 行 + R5 artifact | `bash scripts/verify-3358.sh r6` | `docs/evidence/3358/R6-retirement-doc.txt` | `R6_DOC_ROWS`=34、`R6_DOMAINS`=5、`R6_REPRO_CMDS`=5、`R6_RETIRE`=10、`R6_REWRITE`=5、`R6_KEEP`=19、`R6_DEDUP_METHOD`=1、`R6_INTEGRATION_DECISION`=1、`R6_FLIP_LEDGER_ROWS`=3、`R6_KNOWN_VIOLATION_LINKED`=1、`R6_BEFORE_SEC_MATCH`=1、`R6_AFTER_SEC_MATCH`=1、`R6_SAME_HOST_BASELINE_MATCH`=1、`R6_NEG_TAMPER_PERFORMED`=1、`R6_NEG_TAMPER_MATCH`=0、`R6_TEST_FILES`=424、`R6_TESTS`=1431 | 文档漏域/漏行 → `R6_DOMAINS` 或 `R6_DOC_ROWS` 变小；漏翻转台账 → `R6_FLIP_LEDGER_ROWS` 小于 3；未回链 #3363 → `R6_KNOWN_VIOLATION_LINKED` 变 0；篡改 AFTER 仍判绿 → `R6_NEG_TAMPER_MATCH` 变 1 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3358.sh r1 > docs/evidence/3358/R1-guard-selftest.txt` | `docs/evidence/3358/R1-guard-selftest.txt` | exit 0；首行 provenance；自测与四种模式的退出码/标记计数；末行 `RESULT: PASS` | `R1_SELFTEST_CASES=7`、`R1_SELFTEST_FAIL=0`、`R1_SELFTEST_EXIT=0`、`R1_GUARDED_EXIT=0`、`R1_UNGUARDED_EXIT=1`、`R1_UNGUARDED_MARKERS=1`、`R1_ALLOW_EXIT=0`、`R1_BASELINE_EXIT=0` | 去掉 guarded 判定 → `R1_GUARDED_EXIT` 变 1、`R1_UNGUARDED_EXIT` 变 0；删掉 allow 分支 → `R1_ALLOW_EXIT` 变 1 | dev |
| R2 | `bash scripts/verify-3358.sh r2 > docs/evidence/3358/R2-guard-scan.txt` | `docs/evidence/3358/R2-guard-scan.txt` | exit 0；首行 provenance；claim-base 基线与 HEAD 的 skip 计数/分类/违规；末行 `RESULT: PASS` | `R2_BASE_SKIP_TOTAL=34`、`R2_HEAD_SKIP_TOTAL=19`、`R2_HEAD_GUARDED=19`、`R2_HEAD_BASELINED=0`、`R2_HEAD_VIOLATIONS=0`、`R2_GUARD_EXIT=0` | 保留任一无条件 skip → `R2_HEAD_VIOLATIONS` 非 0、`R2_GUARD_EXIT` 非 0；baseline 未清空 → `R2_HEAD_BASELINED` 非 0 | dev |
| R3 | `bash scripts/verify-3358.sh r3 > docs/evidence/3358/R3-targeted-tests.txt` | `docs/evidence/3358/R3-targeted-tests.txt` | exit 0；首行 provenance；12 个用例的 PASS/SKIP/FAIL 计数；删除文件与占位 skip 计数；D5 台账三处旧断言的精确文本计数之和；末行 `RESULT: PASS` | `R3_PASS_COUNT=12`、`R3_SKIP_COUNT=0`、`R3_FAIL_COUNT=0`、`R3_RUN_EXIT=0`、`R3_DELETED_FILES=0`、`R3_PLACEHOLDER_SKIPS=0`、`R3_FLIP_OLD_ASSERTIONS=0` | 任一用例回退为 `t.Skip` → `R3_SKIP_COUNT` 非 0、`R3_PASS_COUNT` 小于 12；恢复任一条旧断言 → `R3_FLIP_OLD_ASSERTIONS` 非 0；`hasRequiredTables` 未删 → `R3_PLACEHOLDER_SKIPS` 非 0 | dev |
| R4 | `bash scripts/verify-3358.sh r4 > docs/evidence/3358/R4-fixtures-compile.txt` | `docs/evidence/3358/R4-fixtures-compile.txt` | exit 0；首行 provenance；守卫**原始** `SCANNED=/GRANDFATHER=/CONN=/DDL=/TRUNCATE=/VIOLATIONS=/VIOLATION:` 行与其原始 `RESULT: FAIL` 原样保留；HEAD/base 两侧违规数与 delta；原始守卫结论的数值 token；`go build ./...` 与全包编译冒烟退出码；`hasRequiredTables` 引用计数；末行 `RESULT: PASS` | `R4_FIXTURE_DELTA=0`、`R4_FIXTURE_HEAD_VIOLATIONS=1`、`R4_FIXTURE_BASE_VIOLATIONS=1`、`R4_FIXTURE_GRANDFATHER=7`、`R4_GUARD_RAW_VIOLATIONS=1`、`R4_GUARD_RAW_RESULT_IS_FAIL=1`、`R4_FIXTURE_EXIT=0`、`R4_BUILD_EXIT=0`、`R4_COMPILE_EXIT=0`、`R4_HAS_REQUIRED_TABLES=0` | 新增局部 DDL/`gorm.Open` → `R4_FIXTURE_DELTA` 非 0；删掉原始守卫输出行 → `R4_GUARD_RAW_VIOLATIONS` 缺失（MISS）判红；base worktree 建失败 → `R4_FIXTURE_BASE_VIOLATIONS` 变 0 判红；编译错误 → `R4_BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3358.sh r5 > docs/evidence/3358/R5-gate.txt` | `docs/evidence/3358/R5-gate.txt` | exit 0；首行 provenance；HEAD 与同机 baseline 两次 `gate-run.sh --no-cache` 的结果存在性、两侧失败计数与排序失败清单、失败集 sha256、fail-closed 标志、同机前/后墙钟；末行 `RESULT: PASS` | `R5_NEW_FAILURES=0`、`R5_NEW_PANICS=0`、`R5_HEAD_RESULT_PRESENT=1`、`R5_BASELINE_RESULT_PRESENT=1`、`R5_FAILSET_FAILCLOSED=0`、`R5_BEFORE_IS_SAME_HOST=1`、`R5_BEFORE_SEC=<n>`、`R5_AFTER_SEC=<n>`、`R5_BASELINE_SEC=<n>` | 删除非 skip 用例导致回归 → `R5_NEW_FAILURES` 非 0；gate 红且解析不到失败行 → `R5_FAILSET_FAILCLOSED` 变 1 且 `RESULT: FAIL`；BEFORE 取历史 925s → `R5_BEFORE_IS_SAME_HOST` 变 0；baseline worktree 不可建 → `R5_BASELINE_RESULT_PRESENT` 变 0 | dev |
| R6 | `bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt` | `docs/evidence/3358/R6-retirement-doc.txt` | exit 0；首行 provenance；文档 34 行分类/5 域/5 复现命令/三态计数/翻转台账 3 行/#3363 回链/墙钟同机一致性/篡改负例/退役后用例数；末行 `RESULT: PASS` | `R6_DOC_ROWS=34`、`R6_DOMAINS=5`、`R6_REPRO_CMDS=5`、`R6_RETIRE=10`、`R6_REWRITE=5`、`R6_KEEP=19`、`R6_DEDUP_METHOD=1`、`R6_INTEGRATION_DECISION=1`、`R6_FLIP_LEDGER_ROWS=3`、`R6_KNOWN_VIOLATION_LINKED=1`、`R6_BEFORE_SEC_MATCH=1`、`R6_AFTER_SEC_MATCH=1`、`R6_SAME_HOST_BASELINE_MATCH=1`、`R6_NEG_TAMPER_PERFORMED=1`、`R6_NEG_TAMPER_MATCH=0`、`R6_TEST_FILES=424`、`R6_TESTS=1431` | 文档漏域/漏行 → `R6_DOMAINS` 或 `R6_DOC_ROWS` 变小；漏翻转台账 → `R6_FLIP_LEDGER_ROWS` 小于 3；未回链 #3363 → `R6_KNOWN_VIOLATION_LINKED` 变 0；AFTER/BEFORE 与 R5 不一致 → 对应 MATCH token 变 0；篡改 AFTER 仍判绿 → `R6_NEG_TAMPER_MATCH` 变 1；顺手新增一个 `func Test` → `R6_TESTS` 非 1431 | dev |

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
- 全局负例（Rev 2 措辞）：产物**末行**必须是 `RESULT: PASS`；正文允许保留被测量工具自己的原始
  `RESULT: FAIL`（如 R4 的夹具守卫，属存量违规证据，见 D11/D12）；全文不得出现 `MISS:`、
  `VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 34 处 `t.Skip` 原始清单 | `origin/develop:backend/handlers/*_test.go` | `git grep -n 't\.Skip' origin/develop -- 'backend/handlers/*_test.go'` → 34 行，逐行读上下文分类 |
| 退役候选的替代覆盖 | `instrument_loss_test.go`、`audit_jsonb_2062_test.go`、`isolation_matrix_test.go`、`forwarding_session_1934_test.go`、`member_*`/`site_member_*` | `git show` / `git grep -n` 命中用例名与断言（见 D1 表） |
| 夹具契约 + 存量违规 | `scripts/check-test-fixtures.sh`（`SCANNED/GRANDFATHER/CONN/DDL/TRUNCATE/VIOLATIONS/RESULT`） | 两棵树实跑：HEAD 与 `295f40ff8` 均 `DDL` = 1 / `VIOLATIONS` = 1，唯一违规文件 `registration_address_3313_test.go`；存量归 #3363 |
| 断言翻转依据 | `backend/handlers/user_rental.go:861`、`:1031`、`backend/handlers/order.go:1130` | `git show origin/issue-3358:<file> \| sed -n '<line>p'`：`OrderStatusReserved` / `StockStatusRented` / `OrderStatusReturning` |
| 旧断言原文与行号 | `295f40ff8:backend/handlers/order_test.go` | `git show 295f40ff8:backend/handlers/order_test.go \| grep -n`：`123` / `207` / `171`（另 `221` 为**不翻转**的 cancel 后 `available`） |
| 迁移订单入口 | `backend/handlers/user_rental.go:454` `CreateOrder` | 路由 `POST /api/user/orders`；顾客 actor `testutil.MakeOrderingCustomer`；不可租 → 400/`40002`「该乐器暂不可租」 |
| 站点转移失败语义 | `backend/handlers/user_staff.go` `performSiteTransfer` | unbind 失败 → `http.StatusBadGateway`(502) + `50000`（旧 skip 文案的 500 已过时） |
| 全量命令唯一入口 | `scripts/gate.sh`、`~/.config/opencode/scripts/gate-command.sh resolve --context pre-ready` | 解析结果 `bash scripts/gate.sh --stream`；并行度只在 `gate.sh` 定义（`-p 1`） |
| 同机墙钟来源 | `docs/evidence/3358/R5-gate.txt` | `SAME_HOST_BASELINE_SEC` 与 `R5_AFTER_SEC` 为同机同命令实测；`--no-cache` 保证实测而非缓存 |
| 历史墙钟（不可比） | `docs/evidence/batch/2026-12-03-2949/full-gate.txt` | `DURATION_SEC=925`、commit `d0a4d8f63`、另一台构建机全绿跑 → 仅 `HISTORICAL_REF_SEC` 记录 |
| 存量违规承接单 | `gh issue view 3363 --json title,labels` | `status:accepted` / `size:S`，标题指向 `registration_address_3313_test.go` 夹具契约收敛 |

**工具与盲区（先 dry-run，再落库）**

- `check-test-skips.sh` 分类是**文本缩进启发式**，不是 Go AST：盲区 = `t.Skip` 出现在闭包/立即调用函数、或 `if` 与 skip 之间插入了缩进更小的语句（如 `defer`）；由 `--baseline-file` 与 `test-skip:allow` 两个显式出口兜底，禁止用「猜」扩大豁免。
- `check-test-fixtures.sh` 的 `VIOLATIONS` 是**全量**，不是 delta；Rev 2 要求两者都出现在产物里（原始行 + 数值 token），任何一方缺失都判红。
- 去重相似度是**筛选**不是判据：共享 fixture 会把结构相似的用例推到高分区；本单只用于举证「无真重复」，不用于删除。
- `git grep -c` 的计数是**每文件计数**，汇总时按行数求和（`awk -F: '{s+=$NF}'`），不得用 `grep -c` 全量行数替代。
- 扫描根显式：`backend/handlers`，禁止 `grep -rn ... .` 或裸 `find .`（AGENTS.md §Repository Scan Scope）。
- R5 的 gate-run 缓存键 = repo_id + commit + command + adapter + env + platform；`--no-cache` 关闭读写缓存，因此 P5 不复用（成本已接受，见 D9）。

**损坏输入拒绝**

- claim-base 缺失/不可解析 → `verify-3358.sh r2`/`r4` 直接 exit 2（不用 `origin/develop` 静默兜底来伪造 base）。
- `docs/evidence/batch/2026-12-03-2949/full-gate.txt` 缺失或 `DURATION_SEC` 非数字 → 该历史值不写入（仅缺 `HISTORICAL_REF_SEC` 说明），不得拿 0 冒充。
- R5 任一 gate 结果缺失 / baseline worktree 建不出来 → token 记 0 + exit 1（fail-closed，不用「无新失败」冒充）。
- R4 base worktree 建失败 → `R4_FIXTURE_BASE_VIOLATIONS` 记 0（与冻结值不符 → 判红），禁止把「base 未测」当 delta 为 0。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定/违反时 |
|---|---|---|---|---|
| D1 | 分类口径：rewrite 5 / retire 10 / keep 19；退役与改写集合以本计划两张表为准 | Architect | 本计划 accept 即锁定；`/work` 不得「顺手」多删或改 keep 行 | 多删/少删 → `R2/R3` 计数不符，按 `plan_gap` 回 Architect |
| D2 | 守卫不接入 pre-ready/gate，只作仓库内可执行清单 | Architect | 依 #2852 D1（静态扫描不做常驻门禁）+ `check-test-fixtures.sh` 先例 | 若 Auditor 要求接入 → 另立 Issue，不在本单扩面 |
| D3 | 去重不合并任何用例；静态相似度只作筛选 | Architect + Auditor | 文档 §4 记录方法与候选表；Auditor 若判出真重复 → `plan_gap` | 自行合并 → REJECT（无 Issue 溯源） |
| D4 | `merchant_setup_test.go` 用 `SetupTestDB` 自包含，删除 `hasRequiredTables`；同文件 `TestSite_DeleteWithRentedInstruments` 的 `SeedTenantFK` 允许但要登记 | Architect | #3316 夹具契约 + 文档 §2.2 | 保留全局 DB 读/局部 DDL → `R4` 判红；未登记 → R6 文档核对判红 |
| D5 | 断言翻转以 D5 台账 F1–F3 为准（`user_rental.go:861`/`:1031`、`order.go:1130`）；未列出的断言必须保持 | Architect | 本计划 accept 即锁定；旧断言从未执行，翻转不改变历史结论 | 多翻/少翻 → `R3` 计数不符或 `R3_FLIP_OLD_ASSERTIONS` 非 0，按 `plan_gap` 回 Architect |
| D6 | 墙钟权威口径 = **target_semantics：同机 baseline 实测**；`historical_baseline`（925s，另一台构建机全绿跑）仅记录、不可比、不参与 delta | Architect | #2651/#3357 口径 + D9 | 用历史 925s 当 BEFORE → `R5_BEFORE_IS_SAME_HOST` 变 0；伪造 AFTER → `R6_AFTER_SEC_MATCH` 变 0 |
| D7 | `#3162` 退役字段兼容断言保留，不按关键词删 | Architect | `#3162` 已 done；这些是只读/兼容断言 | 删除 → REJECT（掩盖兼容契约） |
| D8 | 不实施 unit/integration 分层与独立套件 | Architect | #3357 Out of Scope | 扩面 → 回 Architect |
| D9 | 删除的 3 个占位 E2E 用例的 Issue 溯源写入文档 §1/§2.5 | Architect | 本计划 `#3358` 与 `#3357` 链接 | 无溯源删除 → REJECT |
| D10 | 单 Issue + 分阶段 gate（不拆单） | Architect | 见 D2 执行顺序 | 若 Auditor 坚持拆单 → 按 `plan_gap` 回 Architect |
| D11 | R4 口径 = **delta**（相对 claim base 新增 0）+ 冻结两侧总量 + 保留守卫原始输出；存量违规归 #3363 | Architect | 本计划 accept 即锁定；#3363 若先落地则出 Rev 3 | 用改名的 delta 冒充 `VIOLATIONS` = 0、或吞掉原始输出 → REJECT |
| D12 | 全局负例按**末行**判定：正文可含原始 `RESULT: FAIL`，末行必须 `RESULT: PASS` | Architect | 与 D11 配套，二者不可单方面放宽 | 直接删除守卫原始结论 → `R4_GUARD_RAW_*` MISS 判红 |
| D13 | R5 允许并必须 `--no-cache` 实跑；P5 因此重跑一次属已接受成本 | Architect | 缓存命中无 `DURATION_SEC`（D9） | 为复用缓存把 AFTER 记 0 → `R6_AFTER_SEC_MATCH` 变 0 |

## Out of Scope

- 不把守卫接入 `pre-ready-check.sh` / `gate.sh` / CI（另立 Issue；#2852 D1）。
- 不实施 unit/integration/full 测试分层与独立 integration 套件（#3357 Out of Scope），只给出结论与成本。
- 不改测试库生命周期、模板库/shard 方案（#2341 / #2342）、simple protocol（#3245）、`testfixtures/**`（#3316）。
- 不合并任何重复用例；静态相似度结论以外的去重需另立 Issue。
- 不做并行化 / `t.Parallel` / `-p >1`（#3340 / #3339 / #3315）。
- 不改 `#3162` 退役字段相关兼容断言（`intro_letter_2057_test.go`、`second_doc_retire_3162_test.go`、`face_second_doc_1924_test.go`、`face_review_name_check_3298_test.go`）。
- 不承诺 `all` 墙钟下降（本单只测量并如实记录同机前/后）。
- 不触碰 `backend/handlers` 之外的产品代码/前端/迁移。
- **不动** `backend/handlers/registration_address_3313_test.go`（存量夹具契约违规，D11 选 A 后归
  **#3363**；本单只登记、不回链收敛；若需豁免/改写该文件，由 #3363 决定）。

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
- Basis: Rev 2 仍为 9 个产品/文档文件（8 改 + 1 删 + 2 删）+ 1 个守卫自测 + 6 条证据行 + 2 次全量（HEAD + 同机 baseline，`--no-cache`）+ 1 次 P5 重跑（已接受成本）；相比 Rev 1 只改口径、不加文件，无 migration/API/跨仓依赖
- Confidence: high



*Model: deepseek/deepseek-flash*

