# handlers 测试退役 / 去重清单（#3358 · #3357 Phase 2）

> 来源：`#3357`（gate.sh 全量/定向分层设计评审）把「测试退役/去重」列为 Phase 2，并明确
> **不在** `#3357` 内做删除/合并。本单是 #3357 Phase 2 的执行记录：34 处 `t.Skip` 的
> 逐行三态分类、5 域去重扫描、守卫脚本、以及 `all` 墙钟的前/后口径。
>
> 边界：本单只动 `backend/handlers/*_test.go` 与 `scripts/*`，零产品代码、零迁移、
> 零 API/JSON 契约变更。

## 0. 口径与工具

- 静态口径使用 `git` 只读命令（`git grep` / `git ls-tree` / `git show`），扫描根显式
  `backend/handlers`，不使用裸 `.`（AGENTS.md §Repository Scan Scope）。
- 三态定义：`retire` = 删除（占位/死守卫/功能已实现）；`rewrite` = 改写到现入口
  （路径迁移 / IAM mock 已可用）；`keep` = 保留（环境条件 / opt-in 逃生门）。
- 守卫实现唯一：`scripts/check-test-skips.sh`（分类算法只此一份，禁止复制到
  pre-ready / 其它脚本）。

## 1. 34 处 `t.Skip` 三态分类（base = `origin/develop` @ `295f40ff8`）

`位置（base）` 是 claim 时 `origin/develop` 的行号；`HEAD` 侧分类结果见 §6。

<!-- skip-table:start -->
| ID | 域 | 位置（base） | 用例 / 上下文 | 三态 | 判定依据 / 改写到 | 溯源 |
|---|---|---|---|---|---|---|
| S01 | auth-iam | `account_merge_2567_test.go:48` | `seedMergeEnv2567` | keep | `SetupTestDB` 后 `db == nil` 的 opt-in 逃生门（仅 `TUNELOOP_TEST_ALLOW_SKIP=1`） | 本文件 §10 |
| S02 | auth-iam | `account_merge_2567_test.go:133` | 账户合并场景 | keep | 同上 | 本文件 §10 |
| S03 | auth-iam | `account_merge_2567_test.go:375` | 账户合并场景 | keep | 同上 | 本文件 §10 |
| S04 | auth-iam | `account_merge_2794_test.go:60` | 账户合并场景 | keep | 同上 | 本文件 §10 |
| S05 | auth-iam | `bind_migration_2879_test.go:90` | 微信绑定迁移 | keep | 同上 | 本文件 §10 |
| S06 | auth-iam | `bind_migration_2880_test.go:112` | 微信绑定迁移 | keep | 同上 | 本文件 §10 |
| S07 | auth-iam | `bind_migration_2881_test.go:95` | 微信绑定迁移 | keep | 同上 | 本文件 §10 |
| S08 | auth-iam | `cus_perm_test.go:35` | `Test_CreateMerchant_CusPerm` | keep | 真实 beaconiam 集成（`IAM_NAMESPACE` 未设则 skip） | 本文件 §10 |
| S09 | auth-iam | `cus_perm_test.go:110` | `Test_CreateSite_CusPerm` | keep | 同上 | 本文件 §10 |
| S10 | auth-iam | `cus_perm_test.go:176` | `Test_AddMember_CusPerm` | retire | 占位（「待 wiring」），AddMember 已实现并有独立覆盖 | §2.3；`member_*` / `site_member_*` / `merchant_member_*` / `iam_integration_test.go` |
| S11 | order | `exception_isolation_e2e_test.go:13` | `TestScenarioC_LostAndScrap` | retire | 无条件占位（lost/scrap 早已实现） | §2.5；`instrument_loss_test.go` / `instrument_loss_2515_test.go` / `audit_jsonb_2062_test.go` |
| S12 | order | `exception_isolation_e2e_test.go:25` | `TestScenarioD_DataIsolation` | retire | 无条件占位（隔离矩阵已存在） | §2.5；`isolation_matrix_test.go` + `*_scope_*` 用例 |
| S13 | merchant | `forwarding_session_e2e_test.go:14` | `TestScenarioB_ControlledMerchantForwarding` | retire | 无条件占位（转发会话已实现） | §2.5；`forwarding_session_1934_test.go` |
| S14 | auth-iam | `iam_integration_test.go:30` | `skipIfNoIAM` 环境缺失 | keep | 外部 IAM 集成，不可达不判红（#2284） | 本文件 §10 |
| S15 | auth-iam | `iam_integration_test.go:36` | `skipIfNoIAM` 客户端 ID 缺失 | keep | 同上 | 本文件 §10 |
| S16 | auth-iam | `iam_integration_test.go:43` | `skipIfNoIAM` 不可达 | keep | 同上 | 本文件 §10 |
| S17 | auth-iam | `iam_integration_test.go:721` | IAM 响应不可用 | keep | 同上 | 本文件 §10 |
| S18 | auth-iam | `iam_orphan_ledger_2773_test.go:73` | 孤儿台账迁移 | keep | `db == nil` opt-in 逃生门 | 本文件 §10 |
| S19 | auth-iam | `iam_sync_scope_2767_test.go:51` | IAM 同步作用域 | keep | 同上 | 本文件 §10 |
| S20 | merchant | `merchant_setup_test.go:70` | `TestMerchant_ListMerchants` | retire | `hasRequiredTables()` 死守卫（表恒在）+ 读全局 DB | §2.2 |
| S21 | merchant | `merchant_setup_test.go:106` | `TestMerchant_CreateMerchant` | retire | 同上 | §2.2 |
| S22 | merchant | `merchant_setup_test.go:158` | `TestMerchant_DeleteMerchant_WithActiveSites` | retire | 同上 | §2.2 |
| S23 | merchant | `merchant_setup_test.go:221` | `TestSiteMember_ListMembers` | retire | 同上 | §2.2 |
| S24 | merchant | `merchant_setup_test.go:285` | `TestSiteMember_LastManagerProtection` | retire | 同上 | §2.2 |
| S25 | merchant | `merchant_setup_test.go:356` | `TestSiteMember_RemoveLastManager` | retire | 同上 | §2.2 |
| S26 | order | `order_test.go:84` | `TestLeaseFlow_CompleteLifecycle` | rewrite | 建单迁到 `POST /api/user/orders`（`UserRentalHandler.CreateOrder`） | §2.1 |
| S27 | order | `order_test.go:185` | `TestLeaseFlow_CancelOrder` | rewrite | 同上，建单后走 `CancelOrder` | §2.1 |
| S28 | order | `order_test.go:628` | `TestLeaseFlow_CreateOrder_InstrumentNotAvailable` | rewrite | 同上，断言 400 + `40002`「该乐器暂不可租」 | §2.1 |
| S29 | repair | `repair_service_2513_test.go:55` | 维修服务分段 | keep | `db == nil` opt-in 逃生门 | 本文件 §10 |
| S30 | merchant | `settlement_spec_preview_2424_test.go:27` | 结算预览 | keep | 同上 | 本文件 §10 |
| S31 | repair | `technician_options_3123_test.go:50` | 师傅选项 | keep | 同上 | 本文件 §10 |
| S32 | auth-iam | `user_staff_test.go:127` | `TestUpdateUser_SiteIDClear` | rewrite | mock IAM unbind（`SetIAMInternalURLForTesting`）→ 200 + `org_id` NULL | §2.3 |
| S33 | auth-iam | `user_staff_test.go:173` | `TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate` | rewrite | mock IAM unbind 500 → 502/`50000` + 本地不变 | §2.3 |
| S34 | auth-iam | `wx_failure_2598_test.go:140` | 微信失败矩阵 | keep | `db == nil` opt-in 逃生门 | 本文件 §10 |
<!-- skip-table:end -->

汇总：`retire=10` / `rewrite=5` / `keep=19`（34 = 10 + 5 + 19）。

## 2. 逐域改写 / 退役明细

### 2.1 order 路径迁移（rewrite ×3）

建单入口已从旧 `handlers/order.go` 迁到 `handlers/user_rental.go::UserRentalHandler.CreateOrder`
（`POST /api/user/orders`）。顾客 actor 用 `testutil.MakeOrderingCustomer`
（role=USER、无 tid/oid，#3126），订单归属由 `resolveOrderOrgID` 从 instrument 推导，
因此夹具必须给 `instruments.org_id` 与可解析 `pricing.daily_rent`，否则退化为
`40002`「乐器归属信息不完整」。共性夹具 `seedLeaseFlowFixture` 使用
`testfixtures.SeedTenantFK` / `SeedSiteFK` + `testutil.SeedVerifiedCustomer`。

**改写后翻转的旧断言（D5 台账；旧断言从未真实执行——用例一直是 `t.Skip`）**

<!-- flip-ledger:start -->
| ID | 文件:行（claim base `295f40ff8`） | 用例 | 旧断言 | 新断言 | 依据（handler 现语义） |
|---|---|---|---|---|---|
| F1 | `backend/handlers/order_test.go:123` | `TestLeaseFlow_CompleteLifecycle` Step2 | `assert.Equal(t, "pending", data["status"])` | `models.OrderStatusReserved`（`reserved`） | `user_rental.go:861`：新单先支付，落 `reserved`（#2352 Rev.2 D1） |
| F2 | `backend/handlers/order_test.go:207` | `TestLeaseFlow_CancelOrder` | `assert.Equal(t, "unavailable", instrument.StockStatus)` | `models.StockStatusRented`（`rented`） | `user_rental.go:1031`：建单即 `Update("stock_status", StockStatusRented)` |
| F3 | `backend/handlers/order_test.go:171` | `TestLeaseFlow_CompleteLifecycle` Step5 | `assert.Equal(t, "completed", data["new_status"])` | `models.OrderStatusReturning`（`returning`） | `order.go:1130`：`ReturnOrder` 只做 `in_lease → returning`（验收/定损在 staff 侧） |
<!-- flip-ledger:end -->

Step1/3/4（建单 201、支付 `paid`、取货 `in_lease`）与 Cancel 后的
`instrument.stock_status == available` 断言**保持**（未翻转）。三处旧断言的精确文本计数由
R3 的 `R3_FLIP_OLD_ASSERTIONS` 判定，任一恢复即非 0。

### 2.2 merchant 夹具（retire ×6 = 删除 skip，用例保留）

`merchant_setup_test.go` 的 6 处 skip 来自 `hasRequiredTables()`：`merchants` /
`site_members` 恒在 `testfixtures.allTables`，守卫恒真；且它在 `initTestDB` 之前读
全局 `database.GetDB()`（用例顺序耦合）。

处置：
- 删除 `hasRequiredTables()`；
- `initTestDB` 改用 `testfixtures.SetupTestDB`（自包含 + `ResetTestDB`，#3316）；
- 6 个用例显式 `SeedTenantFK` 并给 `sites.org_id` / `users.org_id` 合法 UUID
  （严格 schema 下这些列是 uuid，空串会 `22P02`，并连带 `site_members_*_fkey` 失败）；
- `TestSetup_GetSetupStatus` 的 `hasUsers()` 断言保留（`SetupTestDB` 后确定性为空）。
- 同文件 `TestSite_DeleteWithRentedInstruments` 也随夹具改写补了 `SeedTenantFK`
  （同域前置，行为不变）；该例不在 6 处 skip 之列，在此显式登记，避免与
  「仅改 6 例」的计划描述混淆。

用例保留、skip 归零，故计入 `retire`（退役的是 skip 本身，不是用例）。

### 2.3 auth / IAM（retire ×1 + rewrite ×2）

- `Test_AddMember_CusPerm`（`cus_perm_test.go:176`）删除：占位「待 wiring」已过时，
  `SiteMemberHandler.AddMember` / `MerchantMemberHandler.AddMember` 均有实现与独立覆盖；
  `cus_perm` 断言仍在同文件另两例（`Test_CreateMerchant_CusPerm` / `Test_CreateSite_CusPerm`）。
- `TestUpdateUser_SiteIDClear`：mock IAM（`services.SetIAMInternalURLForTesting` +
  `httptest` token/bind 端点）→ `site_id` 传 nil UUID → 200 且 `users.org_id` 清空。
  归属派生走 `membershipAttributionOrg`（#3180 D4），因此夹具 seed 了
  `sites` + `site_members`（active）并给 `users.iam_sub`。
- `TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate`：跨 org 切网点时 unbind 返回
  500 → **502 + `50000`**（`performSiteTransfer` 的 `StatusBadGateway`，旧 skip 文案里
  的 500 已过时），且 `users.org_id` / `site_members.site_id` 保持原值。
- 两例的 IAM stub 现在计数 `PUT .../bind` 调用：成功例断言 unbind **恰好 1 次**
  （否则「本地清了但没调 IAM」会回归成绿灯），失败例断言 502 确实来自 IAM 调用
  而不是本地前置检查。

### 2.4 repair（keep ×2）

`repair_service_2513_test.go` / `technician_options_3123_test.go` 的 skip 都是
`SetupTestDB` 后的 `db == nil` opt-in 逃生门，保留并登记 §10。

### 2.5 face review 与占位 E2E（retire ×3）

- `exception_isolation_e2e_test.go` 整个文件删除（2 个无条件占位用例）：
  lost/scrap 由 `instrument_loss_test.go` / `instrument_loss_2515_test.go` /
  `audit_jsonb_2062_test.go::TestScrapInstrument_2062_Audit` 覆盖；数据隔离由
  `isolation_matrix_test.go` + `*_scope_*` 用例覆盖。
- `forwarding_session_e2e_test.go` 整个文件删除（1 个无条件占位用例）：由
  `forwarding_session_1934_test.go`（6 个用例）覆盖。
- face review 域在本批 34 处 skip 中**没有** skip 命中（去重扫描见 §3/§4），
  该域全部用例保留。

### 2.6 存量夹具守卫违规（不在本单范围，归 #3363）

`backend/handlers/registration_address_3313_test.go` 的 `Migrator().DropTable` 是**存量**
夹具契约违规（#3316），在 claim base `295f40ff8` 与 HEAD 上**都存在**，不是本单引入。
Rev 2 按 D11 选 A：本单只把 R4 的验收口径改为「相对 claim base 的**增量**」并把两侧总量冻结，
该文件的收敛（豁免或改写成 `testfixtures` 契约写法）由 **#3363** 承担，本单**不改**它。

## 3. 逐域去重扫描（结构相似度筛选，不用于删除）

方法见 §4；阈值 ≥0.55 的候选对全部为「共享 fixture 造成的结构相似」，未发现同一行为
被两个用例重复覆盖。

<!-- domain-table:start -->
| 域 | 用例数 | ≥0.55 候选对 | 判定 |
|---|---:|---:|---|
| repair | 98 | 64 | 结构相似（共享 fixture），无真重复 |
| merchant | 101 | 61 | 结构相似，无真重复 |
| auth-iam | 239 | 126 | 结构相似，无真重复 |
| face-review | 60 | 27 | 结构相似，无真重复 |
| order | 69 | 18 | 结构相似，无真重复 |
<!-- domain-table:end -->

最接近的一对：`user_staff_test.go::TestUpdateUser_SiteIDNoChange`（请求体不带
`site_id`）vs `user_staff_site_noop_2429_test.go::TestUpdateUser_SameSiteSkipsIAM_2429`
（带相同 `site_id`）——前置条件不同，**两者都保留**。

## 4. 去重方法

```text
DEDUP_METHOD: split by top-level `func Test` → drop comments/blank lines →
normalize string literals / numbers / identifiers → token-set Jaccard similarity;
domain filter repair|merchant|iam|auth|bind|staff|face|order|rental|lease;
threshold >= 0.55 → candidate pairs; every pair manually reviewed.
```

结论：本单**不合并**任何用例（候选全部是共享 fixture 的结构相似）。若后续判出真
重复，按 `plan_gap` 回 Architect，不在本单自行扩面删除。

## 5. 长期 skip / integration 分层结论

```text
INTEGRATION_DECISION: no separate integration suite in this Issue (#3357 Out of Scope);
19 keep rows are environment/opt-in guards, not long-term E2E placeholders.
```

成本评估（若要另立 Issue 实施）：需要新增 Go build tag + `gate.sh` / `Makefile` 入口 +
未设环境时的显式 skip 策略 + 把 integration 集合纳入 batch gate，涉及约 6–10 个文件
与 gate 口径变更；因此**不在本单实施**。

## 6. 守卫（`scripts/check-test-skips.sh`）

- 扫描根显式：`--root backend` → 只遍历 `backend/handlers/*_test.go`。
- 判定顺序：`skipIf*` helper → 条件守卫（缩进更小的 `if`/`else`/`} else`）→
  `// test-skip:allow` → `--baseline-file` → `VIOLATION`。
- 输出：`SCANNED=` / `SKIPS=` / `GUARDED=` / `ALLOWED=` / `BASELINED=` / `VIOLATIONS=` +
  `VIOLATION:<relpath>:<line>:<reason>` + `RESULT: PASS|FAIL`；exit 0/1/2。
- 不接入 pre-ready / gate（#2852 D1：静态扫描不做常驻门禁；接入属另立 Issue），
  是仓库内可执行清单，由人工/计划步骤调用。
- 自测：`scripts/tests/test_check_test_skips.sh`（7 个合成夹具，含红绿两例）。

**baseline 口径**：S1 设计登记 15 条 `file:func`（retire 10 + rewrite 5）。分类器对其中
`merchant_setup` 的 6 条判为 `GUARDED`（结构性位于 `if !hasRequiredTables()` 内），
因此 S1 的**实际未守卫集合是 9 条**；S2 完成后 baseline 统一清空为 0。HEAD 侧结果：
`SKIPS=19`、`GUARDED=19`、`BASELINED=0`、`VIOLATIONS=0`。

**夹具守卫（不同于 skip 守卫）的原始输出保留**：`scripts/check-test-fixtures.sh` 因存量
`registration_address_3313_test.go`（归 #3363）在本单仍报 `VIOLATIONS=1` / `RESULT: FAIL`；
R4 产物**原样保留**这些行（D11），验收改用 `R4_FIXTURE_DELTA=0` + 两侧冻结总量
（`R4_FIXTURE_HEAD_VIOLATIONS` / `R4_FIXTURE_BASE_VIOLATIONS`）+ `R4_GUARD_RAW_*`，
产物末行仍由 runner 生成 `RESULT: PASS`（D12）。

## 7. 复现命令

<!-- repro-cmds:start -->
CMD: `git grep -n 't\.Skip' origin/develop -- 'backend/handlers/*_test.go'`
CMD: `git ls-tree -r origin/develop --name-only backend/handlers | grep -c '_test\.go$'`
CMD: `git grep -c '^func Test' origin/develop -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s}'`
CMD: `bash scripts/check-test-skips.sh --root backend`
CMD: `bash scripts/tests/test_check_test_skips.sh`
<!-- repro-cmds:end -->

## 8. `all` 墙钟前后（口径：#2651 / #3357 D9，Rev 2 改写）

- **BEFORE（验收值，`target_semantics`）**：R5 在同机、同命令（`bash scripts/gate.sh --stream`，
  `-p 1`）、同 DB/IAM 环境下对 `origin/develop` detached worktree 实测的 `DURATION_SEC`
  （`docs/evidence/3358/R5-gate.txt` 的 `R5_BEFORE_SEC` / `R5_BASELINE_SEC`）。
- **AFTER**：R5 在同一主机、同一命令下对 fix commit 实测的 `R5_AFTER_SEC`
  （`gate-run.sh --no-cache` 实跑：缓存命中不带 `DURATION_SEC`，会把 AFTER 记成 0）。
- **历史值（`historical_baseline`，仅记录、不可比）**：`docs/evidence/batch/2026-12-03-2949/full-gate.txt`
  的 `HISTORICAL_REF_SEC` 来自另一台构建机的历史全绿跑，**不**作为 BEFORE、**不**参与 delta 结论。
- 两侧失败集完全相同（13 = 13，`R5_NEW_FAILURES=0`），这组 `BEFORE → AFTER` 才是本单唯一
  可比的墙钟对照。claims base（`295f40ff8`）与本分支的 handlers 全量各有 13 个前置失败
  （IAM 环境缺失），失败集相同（`R5_NEW_FAILURES=0`）；本单按 Issue 边界
  「`all` 仍全绿**或失败集不扩大**」验收。

<!-- wallclock:start -->
BEFORE_DURATION_SEC: 164
AFTER_DURATION_SEC: 168
SAME_HOST_BASELINE_SEC: 164
HISTORICAL_REF_SEC: 925
<!-- wallclock:end -->

同机前后差值在噪声范围内（占位用例本就只 `t.Skip`，不建 fixture），**本单不宣称墙钟下降**。
真正的下降依赖 #3357 的重复全量消除与 #3339/#3340 的测试库隔离。

## 9. 用例数变化（handlers 包）

| 指标 | base（`origin/develop`） | HEAD | 差值 |
|---|---:|---:|---:|
| 测试文件数 | 426 | 424 | -2（删 2 个占位 E2E 文件） |
| 顶层 `func Test` | 1435 | 1431 | -4（删 2 + 1 + 1 个占位用例） |
| `t.Skip` | 34 | 19 | -15（retire 10 + rewrite 5） |
| 无条件占位 skip | 9 | 0 | -9 |

## 10. 环境变量清单（skip 只允许来自这些显式条件）

| 变量 | 作用 | 未设时的行为 |
|---|---|---|
| `TUNELOOP_TEST_ALLOW_SKIP` | 测试库不可用时显式降级 | 未设 = `t.Fatalf`（fail-closed）；`=1` = `t.Skip` |
| `BEACONIAM_INTERNAL_URL` | 真实 IAM 集成地址 | `skipIfNoIAM` 跳过 |
| `IAM_NAMESPACE` / `IAM_PC_CLIENT_ID` / `IAM_CLIENT_ID` | IAM 客户端身份 | 其中都未设时 `skipIfNoIAM` 跳过 |
| `IAM_SECRET` / `IAM_PC_CLIENT_SECRET` | IAM 客户端密钥 | 仅影响真实集成，不改变 skip 判定 |

> 结论：HEAD 侧 19 处 skip 全部是「环境条件 / opt-in 逃生门」，没有无条件占位 skip；
> 守卫 `bash scripts/check-test-skips.sh --root backend` 输出
> `SKIPS=19 GUARDED=19 VIOLATIONS=0 RESULT: PASS`。

*Model: deepseek/deepseek-v4.1-flash*
