# Work Summary — #2949（backend handlers/services/database 残留既有失败收敛）

- Fix commit：f9b6d1036890439041bdda5e79ba24e780c7cc66（短码 f9b6d1036，分支 issue-2949）
- Fix commit 链：227426c5d（F1/F1b/F2/F3/F4/F5/F6 + 执行器 r1–r6）→ 613f9298f（Rev 3 F7 + r8 + r6 口径）→ f9b6d1036（执行器支持 tmpfs 下的 baseline 树路径覆盖）
- Accepted Plan：Rev 3（issue #2949 计划评论 7390142481），plan_sha256 = f7ef5d2b5d5a8209dd7540937be322439cdd15cb4abdbd171454abe852d9d931
- 生产代码改动：**0**（R6 NON_TEST_CHANGED=0）

## 修改内容

| 文件 | 变更 |
|---|---|
| backend/handlers/account_merge_2794_test.go | F1：GRANTED_Y_ROLE 期望按 #2626 D4 翻转为 repair_technician，新增完整镜像集 token；F1b：missing_site_row 按 #2747 翻转为 fail-closed（require.Error + site lookup），保留三条 MISSING_SITE_* 计数并新增 MISSING_SITE_X_STATUS |
| backend/handlers/repair_service_receive_2116_test.go | F2：#2827 中文文案断言（当前状态无法完成维修）+ 反例断言不含 success，码值 40900 不变 |
| backend/handlers/repair_service_reassign_2229_test.go | F3：#2827 中文文案断言（请填写原因）+ REASSIGN_VALIDATION_HTTP token，step 2–6 码值断言不动 |
| backend/handlers/iam_proxy_test.go | F4：补 tenants + sites 夹具（org_id → tenant_id），新增「in-scope 用户恰好 1 行 site_members 且 site_id 命中」断言 |
| backend/handlers/bind_migration_2879_test.go | F7（Rev 3）：SEND_STAFF_INVITE 两条用例 actor 换 merchantAdmin()（tid==oid + OWNER → merchant_admin，#2687/#2934），**断言一字不改**；新增反向守卫 TestBindMigration2879_SiteAdminDoor（site_admin 仍 403/40301） |
| backend/services/testdb_2949_test.go（新增） | ensureServiceTestDB2949(t)：按 TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop 解析库名，缺库则 CREATE DATABASE，再 database.InitDB（#2360/#2361 口径） |
| backend/services/email_1898_test.go | helper 改用自举库，并把用例真实触达表扩到 SystemSetting / Warning / Merchant / SiteMember / Notification |
| backend/services/webhook_1909_test.go | 由 TestWarningWebhookRouting 计算并打印 WEBHOOK_SENT=merchant（R3 唯一产出点） |
| backend/services/bulk_import_accounts_2540_test.go | 裸 InitDB(LoadConfig()) 换成自举 helper，BULK_ROLES / BUSINESS_ROLE_AS_IAM 断言不动 |
| backend/database/tenant_id_p4_batch1_2643_test.go | F6：p4EnsureDrillDB（<base>_p4drill 建库 + AutoMigrate 预建 appeals + RunMigrations 整链重放 + p4ResetDirtyDrill 自愈）+ 两道守卫（链版本一致 / appeals 26 列齐备）；public 缺表 Fatal 与 strict 语义保留 |
| `scripts/verify-2949.sh`（新增） | 证据执行器 r1–r8：父树（merge-base）红 / HEAD 绿双树回放、per-row 唯一测试库、token 断言 |

## 验证层级

- 行级：`scripts/verify-2949.sh` 的 r1–r6、r8（定向 go test -run，父树/HEAD 双树回放）全 RESULT: PASS。
- 编译：cd backend && go build ./...（R5 BUILD_EXIT=0）+ 全包编译冒烟 go test ./... -run '^$'（COMPILE_SMOKE_EXIT=0）。
- 全量：批次 gate 2026-12-03-2949（唯一一次全量，供各 Issue 复用），见下。

## 批次 gate（`docs/evidence/batch/2026-12-03-2949/full-gate.txt`）

```
FULL_SUITE_EXIT=0  FAIL_COUNT=0  PANIC_COUNT=0  DURATION_SEC=894  TIMEOUT=45m
BASELINE=origin/develop  BASELINE_FAIL_COUNT=17  FULL_GATE_NEW_FAILURES=0  NEW_PANIC_COUNT=0
FLAKY_TESTS=            NEW_FAILURES=
COMMAND=cd backend && go build ./... && go test ./... -count=1 -timeout 40m -p 1
GENERATED_AT_HEAD=f9b6d1036890439041bdda5e79ba24e780c7cc66
```

HEAD 的 --- FAIL: 清单为空（所有包 ok：handlers 807s、database 9.4s、services 11.2s …）。
baseline 的 16 条失败 + 1 条 PKG 行见 `docs/evidence/2949/baseline-diff.md`；本单登记的五类残留失败在 HEAD 上全部消失。

## Remote

- remote: origin/issue-2949@f9b6d1036890439041bdda5e79ba24e780c7cc66（fix=f9b6d1036，pushed=yes）；证据提交（含 `docs/evidence/2949/` 与 `docs/evidence/batch/2026-12-03-2949/full-gate.txt`）已 push 到同一分支。

## 红绿实证

| 用例 | 缺陷版（父树 aca2405331） | 修复版（HEAD f9b6d1036） |
|---|---|---|
| TestAccountMergeSiteVariant_2794 | FAIL（site_member vs repair_technician；missing_site_row 得 site lookup … record not found） | PASS，GRANTED_Y_ROLE=repair_technician、MISSING_SITE_MERGE_ERR=1、MISSING_SITE_ROWS_KEPT=1、MISSING_SITE_X_STATUS=active |
| TestComplete2116_ShippingDirectBlocked | FAIL（does not contain "current status"） | PASS，GREEN_COMPLETE_MSG=当前状态无法完成维修，码值仍 40900 |
| TestReassignRepairService_2229_Validation | FAIL（does not contain "reason"） | PASS，GREEN_REASSIGN_MSG=请填写原因，码值仍 400 |
| TestSyncUsers_ScopeFilter | FAIL（synced=0） | PASS，SCOPE_SYNCED=1、SCOPE_SKIPPED=1、SCOPE_SITE_MEMBERS=1 |
| TestBulkImportIAMRole2540 | FAIL（database "tuneloop_test_*" does not exist） | PASS，SVC_DB_CREATED=1、BULK_ROLES=STAFF,ADMIN、BUSINESS_ROLE_AS_IAM=0 |
| TestWarningWebhookRouting | FAIL（relation "merchants" does not exist） | PASS，WEBHOOK_SENT=merchant |
| TestTenantIDP4Batch1*（5 条） | FAIL（drill fixture missing public.brand_configs，RED_DRILL_MISSING_FIXTURE=5） | PASS，DRILL_DB_SUFFIX=_p4drill、DRILL_MIGRATIONS_APPLIED=1、UP_RENAMED_TABLES=12、DOWN_RESTORED=12 |
| TestBindMigration2879_BindFailure / _BusinessBranch（SEND_STAFF_INVITE） | FAIL（403/40301 vs 400/40002） | PASS，BIND_SEND_INVITE_HTTP=400 / CODE=40002、BIZ_SEND_INVITE_HTTP=400 / CODE=40002，且 BIND_SEND_INVITE_SA_HTTP=403（门控仍在） |

## Accepted Plan 对照（Rev 3，逐条）

| 计划项 | 状态 |
|---|---|
| 实现起点：在既有分支补 F7 + r8 | 完成（613f9298f） |
| r6 TEST_GO_CHANGED 改 10 + 预期文件集（D13） | 完成（R6-scope.txt：TEST_GO_CHANGED=10、EXPECTED_TEST_FILES_MISSING=0、UNEXPECTED_TEST_CHANGED=0） |
| 重跑 r1–r8 | 完成（8/8 RESULT: PASS） |
| 批次 gate 并回填 source_tree / BASELINE_FAIL_COUNT | 完成（f9b6d1036 / 17，仅替换这两个实测字段；Batch Gate Reference 的 key 行按门禁 P15 解析要求去掉列表符号，内容不变） |
| 生成 evidence.json / work-summary.md / baseline-diff.md 并跑 r7 | 完成（见下 Pre-ready gate） |
| F1–F6 不重做（已绿），只重跑取证 | 完成（未改动实现） |

（6/6 计划项完成）

## Evidence Contract

逐行（命令见计划 §5；产物见 `docs/evidence/2949/`）：

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | bash scripts/verify-2949.sh r1 | PASS（红 3 / 绿 3 + 8 个语义 token） | `docs/evidence/2949/R1-handlers-stale.txt` |
| R2 | bash scripts/verify-2949.sh r2 | PASS（SCOPE_SYNCED / SCOPE_SKIPPED / SCOPE_SITE_MEMBERS = 1/1/1） | `docs/evidence/2949/R2-handlers-scope.txt` |
| R3 | bash scripts/verify-2949.sh r3 | PASS（SVC_DB_CREATED=1、BULK_ROLES=STAFF,ADMIN、WEBHOOK_SENT=merchant、SVC_SKIP=0） | `docs/evidence/2949/R3-services-db.txt` |
| R4 | bash scripts/verify-2949.sh r4 | PASS（DRILL_DB_SUFFIX=_p4drill、DRILL_APPEALS_COLUMNS_MISSING=0、DRILL_SCHEMA_VERSION_MATCHES_DIR=1、DRILL_SKIP=0） | `docs/evidence/2949/R4-drill-db.txt` |
| R5 | bash scripts/verify-2949.sh r5 | PASS（BUILD_EXIT=0、COMPILE_SMOKE_EXIT=0） | `docs/evidence/2949/R5-build.txt` |
| R6 | bash scripts/verify-2949.sh r6 | PASS（NON_TEST_CHANGED=0、TEST_GO_CHANGED=10、SCRIPT_ADDED=1） | `docs/evidence/2949/R6-scope.txt` |
| R7 | bash scripts/verify-2949.sh r7 | PASS（PRE_READY_RESULT=PASS、PRE_READY_FAIL=0、P12 / P14 / P15 / P17 / P19 全 PASS） | `docs/evidence/2949/R7-gate.txt` + `docs/evidence/2949/pre-ready-2949.json` |
| R8 | bash scripts/verify-2949.sh r8 | PASS（BIND_CASES=14、BIND_400=14、BIND_40002=14、BIZ_BASELINE_CODE=8、BIND_SEND_INVITE_SA_HTTP=403） | `docs/evidence/2949/R8-bind-2879.txt` |

evidence bundle：`docs/evidence/2949/evidence.json`（schema v1；build=1.0.f9b6d1036、commit=f9b6d1036…、dirty=false、plan_sha256=f7ef5d2b…）。

## G0 Golden Acceptance

| 行 | artifact | 关键断言 | 负例 |
|---|---|---|---|
| R1 | `docs/evidence/2949/R1-handlers-stale.txt` | RED_2794 / RED_2116 / RED_2229=FAIL、GREEN_*=PASS、GREEN_GRANTED_Y_ROLE=repair_technician、中文文案 token、GREEN_MISSING_SITE_* 四件套 | 红段不红 / 绿段不绿 / 角色仍 site_member / MISSING_SITE_X_STATUS=obsolete（半提交） |
| R2 | `docs/evidence/2949/R2-handlers-scope.txt` | SCOPE_SYNCED=1、SCOPE_SKIPPED=1、SCOPE_SITE_MEMBERS=1 | 只放宽计数而不播 sites（SCOPE_SYNCED=0） |
| R3 | `docs/evidence/2949/R3-services-db.txt` | SVC_DB_CREATED=1、BULK_ROLES=STAFF,ADMIN、WEBHOOK_SENT=merchant、SVC_SKIP=0 | 任一段 SKIP / BULK_ROLES 漂移 / WEBHOOK_SENT 由脚本自合成 |
| R4 | `docs/evidence/2949/R4-drill-db.txt` | DRILL_PRECREATE_TABLES=appeals、DRILL_APPEALS_COLUMNS_MISSING=0、DRILL_SCHEMA_VERSION_MATCHES_DIR=1、UP_RENAMED_TABLES=12、DRILL_SKIP=0 | 半链库冒充（链版本不符）/ 仍 Fatal drill fixture missing public |
| R5 | `docs/evidence/2949/R5-build.txt` | BUILD_EXIT=0、COMPILE_SMOKE_EXIT=0 | 任一非 0（&& 短路 → token 缺失） |
| R6 | `docs/evidence/2949/R6-scope.txt` | NON_TEST_CHANGED=0、TEST_GO_CHANGED=10、EXPECTED_TEST_FILES_MISSING=0、UNEXPECTED_TEST_CHANGED=0 | 改任一生产文件 / 多改漏改测试 |
| R7 | `docs/evidence/2949/R7-gate.txt` + `docs/evidence/2949/pre-ready-2949.json` | PRE_READY_RESULT=PASS、PRE_READY_FAIL=0、5 个 P 全 PASS | 任一 P FAIL |
| R8 | `docs/evidence/2949/R8-bind-2879.txt` | BIND_* / BIZ_* / SA_* 共 20 个 token | 绿段仍 403（actor 未换对）/ 门控被移除（SA_HTTP 非 403） |

## 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 handlers 文案/角色/损坏输入断言（F1–F3、F1b） | PASS | `docs/evidence/2949/R1-handlers-stale.txt` |
| R2 handlers 同步归属夹具（F4） | PASS | `docs/evidence/2949/R2-handlers-scope.txt` |
| R3 services 测试库自举（F5） | PASS | `docs/evidence/2949/R3-services-db.txt` |
| R4 database 演练库自举（F6） | PASS | `docs/evidence/2949/R4-drill-db.txt` |
| R5 编译与编译冒烟 | PASS | `docs/evidence/2949/R5-build.txt` |
| R6 变更作用域（只改测试 + 本单脚本） | PASS | `docs/evidence/2949/R6-scope.txt` |
| R7 pre-ready 门禁 | PASS | `docs/evidence/2949/R7-gate.txt` + `docs/evidence/2949/pre-ready-2949.json` |
| R8 2879 绑定分支门控夹具（F7，**Rev 3**） | PASS | `docs/evidence/2949/R8-bind-2879.txt` |

（8/8 全部 PASS）

## 证据真实性 / 持久化

- 8 份合同产物 + evidence.json + pre-ready-2949.json 全部落在 `docs/evidence/2949/`（不在仓库 tmp 目录）。
- 首行 provenance：build=1.0.f9b6d1036 / commit=f9b6d1036890439041bdda5e79ba24e780c7cc66 / dirty=false，次行 GENERATED_AT_HEAD=<sha>，与 evidence.json 的 build / commit / dirty 逐字一致。
- 全量产物在 `docs/evidence/batch/2026-12-03-2949/`（full-gate.txt 入库；full-gate.log 与 full-gate-baseline.log 按仓库 .gitignore 的 *.log 规则只保留本机，不随提交入库），本单只引用，不在行级证据里跑全量（P20 N/A）。
- 红/绿两段使用**不同** per-row 测试库名（如 tuneloop_test_2949_r8red / tuneloop_test_2949_r8），避免夹具互相污染。
- DDL 只落在一次性/专用测试库（tuneloop_test_2949_r*、<base>_p4drill）；不触碰 dev / 预生产 / 生产库。
- R7-gate.txt 是「门禁输出本身」：写入期间该文件处于被 truncate 状态，会被 git 视作工作树改动。为让 provenance 反映**源码树**状态（fix commit 干净），
  执行 r7 期间对该单个文件使用 git update-index --assume-unchanged，跑完后立即恢复标记并把 PASS 产物入库；除该输出文件外工作树在开跑时为空。

## Dependency Order / 验收规则

- Dependencies: none；批次看板 #2450 只是全量 gate 的消费方，不是实现前置。
- 本单**未**修改任何验收工具/规则（工作流侧的 pre-ready-check.sh、batch-gate.sh、check_rounds.py 均未改动）；`scripts/verify-2949.sh` 是本单新增的行级执行器，只做提取/比对，不合成语义 token。
- Rev 3 的 D12（F7 只换 actor、断言不动）与 D13（r6 用预期文件集 + `docs/evidence/**` 白名单）已按计划落地。

## 测试保真

- TestBindMigration2879_* 依赖 middleware 的 business_role 派生（tid/oid/role）；r8 的正向（400/40002）与反向守卫（403/40301）**同时**断言，证明 actor 切换没有绕开门控。
- TestSyncUsers_ScopeFilter 的 sites → tenant 解析断言了 site_members.site_id，证明走的是网点派生而非「恰好租户相同」。
- TestWarningWebhookRouting 的 WEBHOOK_SENT=merchant 由用例内日志计算，执行器只提取。

## 人工/部署侧

- 无。本单全部验收项均可在本机完成，无可转交的部署侧待办。

## Rev 4 / fixreview Round 2 增补（2026-12-06，Owner 裁定 A）

- 新 fix commit：`d0a4d8f63c2e38ea7a392b6a77d414aebb93f772`（短码 `d0a4d8f63`，分支 `issue-2949`）
- Accepted Plan：**Rev 4**（plan_sha256 = `2cba8cf78dbf99a767cdcaf042b928daa977f10f85cad4f3f0daf71a5e2dac37`）——只改 R8 红基线口径：
  「父树」由 `merge-base(origin/develop, FIX_SHA)` 改为 **claim base `aca24053315949e86c9ee1096e6b86c6b7cf644d`**；
  20 个 token 名称与期望值、R1–R7 全部 token、`### Files`、矩阵行数**零改动**。
- 归因：F7 的「actor 换成商户管理员」修订已由 `#2883`（`24612fb36`→`2f0aa72f8`）在 trunk 落地。对齐 develop 后
  `merge-base` 本身已含该修复 → 红段必绿（实测 `RED_EXIT=0` / `RED_BIND_FAILURE=PASS`），与 R8「父树红」前提相反。
- 执行器作用域：`R8_BASE_SHA` 取 claim base（runner 从 `docs/evidence/2949/claim-base.json` 读 `base_sha`）；
  R1–R4 的红段树与 R6/R7 的作用域 diff **仍用 merge-base**（该区间有 880 条非测试路径，全局切换会让 R6 当场失效）。
- 对齐 develop：`behind=12 → 0`，merge 无冲突；边界自检 `git diff --stat origin/develop..HEAD` = 10 个测试文件 +
  `scripts/verify-2949.sh` + `docs/evidence/**`。
- 重采读数：R1–R6、R8 全 PASS（R8 `RED_EXIT=1` / `GREEN_EXIT=0` / 20 token 全达）；批次 gate
  `FULL_SUITE_EXIT=0 FAIL_COUNT=0 PANIC_COUNT=0 BASELINE_FAIL_COUNT=5 FLAKY_TESTS=(empty)`，`GENERATED_AT_HEAD=d0a4d8f63`。
- 门禁环境：本轮批次 gate 与行级证据统一 `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user
  POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_2949 TUNELOOP_TEST_DB=tuneloop_test_2949 KEEP_TEST_DB=1`
  （默认 `localhost:5432` 下 role `tuneloop` 不是表 owner，会整批 `must be owner of table` 假红，不可用）。

*Model: DeepSeek V4.1 Flash 1017*
