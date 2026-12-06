## Accepted Plan (Rev 2)

Issue: #3126 — [Bug] develop trunk 红：#2964 IsStaffContext 使顾客域下单用例全部 40312（8 个用例）

Checks-Index: v1

Tags: bug, code:go, test-fixture, trunk-red

> **Rev 2 变更摘要（响应 Round 1 审计 `reason: plan_gap`，不改 R0–R4 已 PASS 行）**
>
> 1. **新增 B10 + R5**：`backend/handlers/user_rental_1762_test.go` 的 3 个顾客域下单用例（`:26` / `:86` / `:143`）与 R0–R4 覆盖的 8 例同族，修后仍恒 `403`（Round 1 审计已实证），纳入 Files / 矩阵 / 合同。
> 2. **新增 R6 族级清扫**：`go test ./handlers -run '^(TestCreateOrder.*|TestBatchCreateOrder.*)$'` 断言 `FAMILY_FAILS=0`，堵住「P5 subset 对 baseline 与 HEAD 同红用例放行」的盲区。
> 3. **新增 B11 + R7 四源一致**：`docs/evidence/3126/evidence.json` 顶层补 `plan_sha256`，并以 `scripts/plan-source.sh --issue 3126` 的 `PLAN_SOURCE: PASS` 作为合同行（审计 Bug 2）。
> 4. **R0/R1 不改**：`user_rental_1762_test.go` 的 3 例由 R5 单列承接（不把 `RED_TOTAL_FAIL` 从 9 改成 12，避免作废已 PASS 的冻结合同行）；R5 自带 `-overlay` 红样。
> 5. **§9 枚举修正**：`same-class paths` 补入该文件 3 个用例，`prevention` 改为「按 `POST /api/user/orders` / `/batch` 注册点全量 grep + 逐条核对身份」，不再依赖人工汇总。
> 6. **Bug 3 落盘引用**：`scripts/verify-2771.sh:139` 的陈旧期望由 **#3128** 承接（`status:accepted`，size:S），本单 D5 不变。

> **Architect 裁定摘要（Rev 1 基线 develop @ `ae80c2076`；Rev 2 复核基线 `origin/develop` @ `152e5ee5`，Round 1 审计实证）**
>
> 1. **修夹具，不放松门控（否决 Issue 正文的第二个候选方案）**。`IsStaffContext`（`backend/middleware/iam.go:682-688`）把 `USER + oid/tid 非空` 判为员工是 `#2964` 的**刻意语义**，注释 `iam.go:678-681` 原文写明「a legacy `USER + oid/tid` token is still a customer for visibility rules, but must not be able to create customer-domain orders」。改成「`Role == USER` 就不看 org」等于重开 `#2964` 的缺陷面（legacy 员工令牌可下顾客单），并与移动端单一出口 `isStaffRole()` 冲突。
> 2. **生产顾客本来就走「从 instrument 推导 tenant/org」**：`user_rental.go:460-470`（单件）与 `:1083-1098`（批量）在 `effectiveTenantID == ""` 时用 `resolveOrderOrgID`（`:36-50`，`instruments.org_id` → `sites.org_id`）补齐。给顾客 actor 注入 tid/oid 属于**夹具与生产口径不一致**（AGENTS.md「customer (USER) 的 JWT `oid`/`tid` 为空」）。
> 3. **`#2964` 自有正例已证明修法可行**：`handlers/user_rental_2964_test.go:73` 用 `role=USER, oid="", tid=""` 建顾客路由，`:159-167` 断言 201 + 20000 + 落库 1 条（生产入口，非替身）。
> 4. **Issue 正文的 8 个用例清单不完整，且失败形态归纳对其中 1 条不成立**（本单补正，见 §0 第 7/9 条）：
>    - 漏列 `TestCreateRentalOrder`（`handlers/user_rental_test.go:128`，tid/oid 注入 + 无 role → 同样恒 40312），本单补入 → 门控类共 **8** 个用例。
>    - `TestErrorCopy2771_BatchImport` 的失败**不是 40312**：`#2878`（`e1f2b93b9`）把 `ExecuteBatchImport` 的绑定失败码由 `40001` 改成 `40002`（`instrument_batch_import.go:444-446`），而该用例仍断言 `40001`（`error_copy_2771_test.go:211,220`）。按 `docs/spec/api/api.md:43`「绑定失败一律 400 + 40002（无例外）」判定**断言陈旧需翻转**，不得回退 handler。
> 5. 合计 **9 个** 用例两族根因：门控夹具 8 个 + 陈旧断言 1 个。
> 6. **本轮（Rev 2）补正 Round 1 审计的枚举缺口**：`backend/handlers/user_rental_1762_test.go` 的 `TestCreateOrder_RentDaysOverridesEndDate`（`:26`）、`TestCreateOrder_NoRentDays_LegacyPath`（`:86`）、`TestBatchCreateOrder_RentDaysOverridesEndDate`（`:143`）同样是「顾客域下单 + 注入 tid/oid + 无 role」→ 修后仍恒 `403`。门控类用例合计由 8 扩到 **11**，全族清扫由 R6 承担。

### 0. 现状判定（逐条，代码为据）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `backend/middleware/iam.go:682-688` | `IsStaffContext` = 角色非 `""`/`USER`/`GUEST` **或** `oid`/`tid` 非空 | 语义冻结，本单不改 |
| 2 | `backend/handlers/user_rental.go:399-402`、`:1017-1020` | 单件/批量下单在绑定、影子用户、IAM、落库之前返回 `403 + 40312` | 门控位置正确，本单不改 |
| 3 | `backend/handlers/user_rental.go:427-428,460-470`、`:1044-1045,1083-1098`、`:36-50` | 顾客（tid 空）从 instrument 推导 tenant/org（`instruments.org_id` → `sites.org_id`） | 生产顾客路径，本单不动 |
| 4 | `backend/handlers/user_rental_2964_test.go:73,96-113,159-167` | `role=USER + oid="" + tid=""` → 201 + 20000 + 落库 1 条 | 修法已由 #2964 正例证明 |
| 5 | `backend/handlers/deposit_waiver_1867_test.go:64-66` | `new1867Router` 的 actor = `{TenantID, OrgID, Role:"USER"}` → `IsStaffContext` 恒真 | 根因 A（10 个调用点） |
| 6 | `backend/handlers/integration_test.go:45-52` | Scenario1 middleware 直接注入 tid/oid 且**无 role** → 恒真 | 根因 A |
| 7 | `backend/handlers/user_rental_test.go:152-160` | `TestCreateRentalOrder` 注入 tid/oid 且无 role → 恒真（**Issue 正文未列**）；其 instrument 既无 `org_id` 也无 `site_id`，只改身份会退化为 40002「乐器归属信息不完整」 | 根因 A；须同时补 instrument `OrgID` |
| 8 | `backend/handlers/instrument_batch_import.go:444-446`、`backend/bindmsg/bindmsg.go:106-124`、`docs/spec/api/api.md:43` | 绑定失败统一出口 `bindmsg.MessageScoped`，码值 `40002`，文案「参数不合法：导入会话不能为空」 | 规范侧正确，不改 |
| 9 | `backend/handlers/error_copy_2771_test.go:211,220` | 仍断言绑定失败 `40001` | 根因 B：陈旧断言，需翻转 |
| 10 | `backend/handlers/error_copy_2771_test.go:243,271`、`instrument_batch_import.go:338-344` | 缺商户上下文 / `UploadBatchMedia` 无 `session_id` 走 `40001` 文案分支（**非绑定**校验） | 保持 `40001`，禁止一并翻转 |
| 11 | `backend/handlers/user_rental_1762_test.go:46,48`、`:106,108`、`:174,176` | 3 个顾客域下单用例的 middleware 注入 `ContextKeyTenantID`/`ContextKeyOrgID` = `tenantID` 且**无 role** → `IsStaffContext` 恒真 → 恒 `403` | 根因 A（**Rev 1 漏项**，Round 1 审计实证） |
| 12 | 同上 `:35-41`、`:95-101`、`:157-168` 的 `models.Instrument` | 只设 `TenantID`，无 `OrgID`/`SiteID` → 顾客身份下 `resolveOrderOrgID` 无法推导 org → `40002`「乐器归属信息不完整」 | 根因 A 的连带项：必须同时补 `OrgID`，并给两个单件用例补 FK seed |
| 13 | `backend/handlers/user_rental_1762_test.go:153-154` | 批量用例已有 `SeedTenantFK`/`SeedSiteFK`；两个单件用例（`:26`、`:86` 的 body 内、`db.Create` 之前）没有 | 补齐 FK seed（同 `user_rental_test.go:137-138` 的 #2339 范式） |

### 1. Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. 角色门控实现：`backend/middleware/iam.go:673-688`（`IsStaffContext`，含 `#2964` 语义注释）。
  2. 顾客下单生产路径：`backend/handlers/user_rental.go:396-472`（单件）/ `:1015-1098`（批量）+ `:36-50`（`resolveOrderOrgID`）。
  3. 生产身份口径：`AGENTS.md`「Customer 路由规则 / 数据隔离规则」customer（USER）JWT `oid`/`tid` 为空。
  4. 绑定失败码：`docs/spec/api/api.md:43`（一律 `40002`，无例外）+ `backend/bindmsg/bindmsg.go:26,106-124`。
  5. 基线用例清单：Issue 正文 8 条 + Rev 1 静态枚举补 1 条（`TestCreateRentalOrder`）+ Rev 2 审计实证补 3 条（`user_rental_1762_test.go`）。
  6. 同族全量枚举（Rev 2）：`grep -rln "router.POST(\"/api/user/orders" backend/handlers/*_test.go`，逐个核对身份夹具；已确认命中的测试文件为 `deposit_waiver_1867_test.go`、`deposit_tiers_2321_test.go`、`payscore_path_2332_test.go`、`integration_test.go`、`user_rental_test.go`、`user_rental_1762_test.go`、`user_rental_2964_test.go`（后者为客户/员工双向正例，不改）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，禁止自行改口径）**
  1. `grep -c "IsStaffContext(c.Request.Context())" backend/handlers/user_rental.go` = 2（单件 + 批量，缺一则门控被删）。
  2. `grep -c "new1867Router(" backend/handlers/payscore_path_2332_test.go backend/handlers/deposit_tiers_2321_test.go backend/handlers/deposit_waiver_1867_test.go` = 11（1 定义 + 10 调用）。
  3. `grep -nE "40001" backend/handlers/error_copy_2771_test.go` = 4 行（211/220/243/271）；**只有前两行**属于绑定分支。
  4. `grep -c "code\": 40002" backend/handlers/instrument_batch_import.go` ≥ 1（`ExecuteBatchImport` 已迁移到 40002）。
  5. `grep -c "ContextKeyTenantID" backend/handlers/user_rental_1762_test.go` = 3（3 个用例各 1 处），`grep -c "ContextKeyOrgID" backend/handlers/user_rental_1762_test.go` = 3；`grep -c "ContextKeyRole\|Role:" backend/handlers/user_rental_1762_test.go` = 0（确认 3 个用例都无 role）。
  6. `grep -c "SeedTenantFK\|SeedSiteFK" backend/handlers/user_rental_1762_test.go` = 2（仅批量用例有），用于确认两个单件用例仍需补 seed。
  7. 测试库可用：`ss -tln` 命中 `127.0.0.1:15433`（`TUNELOOP_TEST_DB` 一次性库，不碰开发库）。
- **损坏输入拒绝规则**
  1. 以放松 `IsStaffContext`（`Role == USER` 时忽略 oid/tid）转绿 → **拒绝**（重开 `#2964` 缺陷面）。
  2. 给顾客 actor 保留 tid/oid 只补 `Role: "USER"` → **拒绝**（`IsStaffContext` 仍为真，红不会转绿）。
  3. 把 `error_copy_2771_test.go:243,271` 一并改成 `40002` → **拒绝**（非绑定分支，违反 `api.md:45` 维持原码口径）。
  4. 删除、跳过、放宽任何既有断言或子用例来转绿 → **拒绝**（本单只修夹具与陈旧码值）。
  5. 改 `backend/handlers/user_rental.go` 的门控或推导逻辑 → **拒绝**（生产代码零改动；若确实需要，回 Architect 重开计划）。
  6. 只修 R0–R4 覆盖的 8 例、把 `user_rental_1762_test.go` 的 3 例留红或标「与本族无关」→ **拒绝**（trunk 本族仍红，目标未达成）。
  7. 把 `user_rental_1762_test.go` 的 3 例并进 R0/R1 并改动已 PASS 的 `RED_TOTAL_FAIL`/`TARGET_TOP_PASS` 期望 → **拒绝**（R5 单列承接，已 PASS 行不得重写）。
  8. 用 R6 族级清扫的「余红与本族无关」一句话收口而不写归属 Issue 号 → **拒绝**。
- **工具盲区（登记）**
  1. 红样证明依赖 `go test -overlay`（仓库既有范式：`scripts/verify-3061.sh:156`、`scripts/verify-3091.sh:264-282`）；它只替换编译输入，不替换 build cache，仍以 `-count=1` 强制重编。
  2. `-run` 选择器零匹配会假绿 → 所有跑测模式必须经 `scripts/go-test-guard.sh` 的 `gtg_verify_log` 判定用例数。
  3. `handlers` 包 `TestMain` 会克隆模板库（`handlers/main_test.go:135-180`），首次跑测耗时较长；单条合同命令须控制在 5 分钟内（本单每行最多 12 个用例）。
  4. **pre-ready P5 的 subset 判定对本族是盲区**（Rev 2 登记）：baseline 与 HEAD **同时为红**的用例不触发 new-failure，`HEAD failures ⊆ baseline failures` 照常成立 → 必须由 R6 族级清扫显式断言 `FAMILY_FAILS=0`，不得以 P5 PASS 代替。
  5. `user_rental_1762_test.go` 的 3 个用例只断言 `http.StatusCreated`，失败输出为 `expected: 201 actual: 403`，**日志中没有 `40312` 字样** → 红样 token 必须是 `RED_1762_403_TESTS`，不得写成 `RED_1762_40312_TESTS`（否则 token 与实测不符）。

### 2. Decision Lock

| # | 决策 | 依据 / 责任人 |
|---|------|---------------|
| D1 | 修法 = **夹具层对齐生产身份**（`Role: "USER"` + `oid`/`tid` 空），不放松 `IsStaffContext` | §0 第 1/3/4 条；Architect |
| D2 | **禁止**改 `backend/middleware/iam.go` 与 `backend/handlers/user_rental.go`（门控/推导零改动） | `#2964` 语义；Architect |
| D3 | 第二根因 = 陈旧断言翻转（`40001` → `40002`，仅 `error_copy_2771_test.go:211,220` 两处） | `api.md:43` + `#2878` `e1f2b93b9`；Architect |
| D4 | `error_copy_2771_test.go:243,271` 的 `40001` **保持**（非绑定业务校验） | `api.md:45`；Architect |
| D5 | `scripts/verify-2771.sh` 不在本单修改（`#2771` 历史证据生成器，其 `BATCH_MISSING_CODE` 期望自 `#2878` 起失配；重放属另一 Issue，避免本单改动他单验收工具） | 验收规则独立性（AGENTS.md「语义变更」+ review Step 6.5）；Architect |
| D6 | 红样证明方式 = `-overlay` 把 6 个测试文件换回 `FIX_REF^` 版本（生产代码不变） | 仓库先例 `verify-3091.sh`；Architect |
| D7 | 全量 `go test ./...` 不进行级合同行（独立 Issue，无 `Parent:`）→ 由 pre-ready P5 baseline 差分承担 | `verification-matrix.md` §9.2 / `#2651` |
| D8 | `WARN:CHECK_UNKNOWN_TAG backend`：选择器不识别 `backend` 标签，按基线三件套（`light-heavy` / `verification-matrix` / `plan-completeness`）执行，另命中 `frontend-diag` / `enum-validation` 但不适用（无前端、无枚举新增），记录不静默忽略 | `select-checks.sh` 输出 |
| D9 | 口径权威标注：`historical_baseline` = 修前「顾客 actor 携带 tid/oid，下单恒 40312」；`target_semantics` = 「顾客 actor 无 tid/oid（生产口径），下单按 instrument 推导 org 后 201」 | 本计划锁定 |
| D10 | 证据只跑定向用例 + 邻居，不跑全量套件（P20 边界） | `#208` / `#2651` |
| D11 | `user_rental_1762_test.go` 的 3 例由**新增 R5 单列承接**，不并入 R0/R1（不把 `RED_TOTAL_FAIL` 9→12、`TARGET_TOP_PASS` 9→12），已 PASS 的冻结合同行不重写 | Round 1 审计冻结合同 + `verification-matrix.md` §9.1；Architect |
| D12 | R5 红样 token = `RED_1762_403_TESTS`（该文件 3 例只断言 201，失败输出无 `40312` 字样）；禁止写成 `RED_1762_40312_TESTS` | Round 1 审计实证输出；Architect |
| D13 | 新增 R6 族级清扫（`FAMILY_FAILS=0`）作为「trunk 本族红已清空」的显式验收行，覆盖 P5 subset 盲区 | Round 1 审计 Bug 1；Architect |
| D14 | 新增 R7 四源一致（`PLAN_SOURCE_STATUS=PASS`）：`evidence.json` 顶层必须落 `plan_sha256`（= Rev 2 计划 hash），并在改版后重跑 gate | Round 1 审计 Bug 2；`prompts/checks/plan-source.md` §2；Architect |
| D15 | `scripts/verify-2771.sh:139` 的陈旧期望由 **#3128** 承接（`status:accepted`，size:S），本单不改该脚本（D5 保持） | Round 1 审计 Bug 3 + `Deferral must land`；Architect |

### 3. 变更点（逐文件）

**B1. `backend/testutil/role_factory.go`（新增顾客下单身份构造器）**

1. 新增 `func MakeOrderingCustomer(userID string) TestActor`，返回 `TestActor{UserID: userID, Role: "USER"}`（`TenantID`/`OrgID` 留空），注释写明：这是生产顾客 JWT 形态（`#2964` 门控 / AGENTS.md 顾客路由规则），下单域夹具必须用它。
2. 在既有 `MakeCustomer(tenantID, userID)` 上加一行警示注释：`TenantID` 非空 ⇒ `IsStaffContext == true`，**不得用于 `CreateOrder` / `BatchCreateOrder` 夹具**（它是用户域读接口的夹具）。

**B2. `backend/testutil/role_factory_test.go`（新增，夹具守卫）**

`TestCustomerIdentityFixtures3126`（不依赖数据库）三条断言：
1. `middleware.IsStaffContext(MakeOrderingCustomer(uuid).InjectContext(context.Background()))` 为 **false**；
2. `middleware.IsStaffContext(MakeSiteMember(tenancy, org, uuid).InjectContext(...))` 为 **true**（员工仍被拦）；
3. `middleware.IsStaffContext(MakeCustomer(tenancy, uuid).InjectContext(...))` 为 **true**（把 `MakeCustomer` 用错到下单域的后果被钉住，防复发）。

**B3. `backend/handlers/deposit_waiver_1867_test.go`（根因 A 主体）**

1. `:64-66` 的 `new1867Router(handler *UserRentalHandler, tenantID, orgID, iamSub string)` 重命名为 `newCustomerOrderRouter(handler *UserRentalHandler, iamSub string)`，actor 改为 `testutil.MakeOrderingCustomer(iamSub)`（不再接收 tid/org，杜绝误用）。
2. 同步 5 个调用点：`:145`（eligibility 正例）、`:164`（eligibility 无用户 401 例，传 `""`）、`:182`、`:210`、`:242`、`:261`（后 4 处传各用例的 `iamSub`/`sub`/`sub2`）。
3. 断言零修改（`40301`/`40002`/`201`/`20000` 与全部字段断言逐字保持）。

**B4. `backend/handlers/deposit_tiers_2321_test.go`**

`:62`、`:154`、`:212` 三个调用点改为 `newCustomerOrderRouter(handler, sub)`；断言零修改。

**B5. `backend/handlers/payscore_path_2332_test.go`**

`:26` 调用点改为 `newCustomerOrderRouter(handler, sub)`；断言零修改。

**B6. `backend/handlers/integration_test.go`（Scenario1）**

1. `TestIntegration_Scenario1_RentalClosedLoop`（`:24`）的 middleware（`:45-52`）改为 `actor := testutil.MakeOrderingCustomer(userID)` + `c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))`。
2. `TestIntegration_Scenario2_WarehouseProcess` / `TestIntegration_Scenario4_AppealProcess` 等员工域用例**保持原样**（它们走仓库/申诉端点）。

**B7. `backend/handlers/user_rental_test.go`（`TestCreateRentalOrder`）**

1. `:152-160` 的 middleware 同上改为顾客身份（`Role: "USER"`，无 tid/oid）。
2. `:142-148` 的 instrument 补 `OrgID: &tenantID`（与 `deposit_waiver_1867_test.go:50` 同范式），使 `resolveOrderOrgID` 能推导 org；否则只改身份会退化为 40002。
3. 断言零修改（`201` / `20000` / `下单成功` / `amount == 650`）。

**B8. `backend/handlers/error_copy_2771_test.go`（根因 B：陈旧断言翻转）**

1. `:211` 与 `:220`：`require.Equal(t, 40001, ...)` → `40002`（绑定失败统一码）。
2. 在文件头 `#2771` 注释块补一行说明：绑定失败码自 `#2878` 起为 `40002`（`api.md:43`），本轮同步断言。
3. `:243`（缺商户上下文）与 `:271`（`UploadBatchMedia` 无 `session_id`）**保持 `40001`**；`:266` 的注释「（40001）」保持。

**B9. `scripts/verify-3126.sh`（证据生成器，r0–r7）**

- 约定（`#3046`）：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3126`，末行 `verify_lib_finish 3126` 对账；重命令经 `scripts/heavy-run.sh`；跑测后必须 `gtg_verify_log` 判用例数。
- `r0`：`git show "$(git rev-parse "${FIX_REF:-HEAD}")^":<6 个测试文件>` 落到 `tmp/`，生成 `-overlay` JSON（只替换这 6 个测试文件），跑 9 个用例 → 断言 `RED_GATE_40312_TESTS=8`、`RED_STALE_ASSERT_TESTS=1`、`RED_TOTAL_FAIL=9`、`RED_UNEXPECTED_PASS=0`。**Rev 2 不改 r0 的文件清单与 token**（`user_rental_1762_test.go` 由 r5 承接）。
- `r1`：修后跑 9 个用例（`-count=1 -v`）→ `TARGET_TOP_PASS=9`、`TARGET_EXIT=0`、`GREEN_40312_HITS=0`。
- `r2`：邻居 7 个用例（`./handlers` + `./middleware` 一条命令）→ `NEIGHBOR_EXIT=0`、`NEIGHBOR_FAILS=0`、`NEIGHBOR_STAFF_GATE_PASS=1`。
- `r3`：`go test ./testutil -run '^TestCustomerIdentityFixtures3126$' -count=1 -v` → `GUARD_EXIT=0`、`GUARD_NOT_STAFF=1`、`GUARD_STAFF_TRUE=1`、`GUARD_LEGACY_TRAP=1`。
- `r4`：`go build ./...` + `go test ./handlers ./testutil ./middleware -run '^$' -count=1` → `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。
- **`r5`（Rev 2 新增）**：两段，均针对 `user_rental_1762_test.go` 的 3 个用例（`TestCreateOrder_RentDaysOverridesEndDate`、`TestCreateOrder_NoRentDays_LegacyPath`、`TestBatchCreateOrder_RentDaysOverridesEndDate`）：
  1. 修前：`-overlay` 只把该文件换回 `FIX_REF^` 版本，跑 3 例 → `RED_1762_403_TESTS=3`（3 个 `--- FAIL` 且失败行为 `expected: 201`/`actual: 403`）、`RED_1762_UNEXPECTED_PASS=0`；
  2. 修后：不 overlay 跑同 3 例 → `TARGET_1762_PASS=3`、`GREEN_40312_HITS=0`。
- **`r6`（Rev 2 新增）**：`go test ./handlers -run '^(TestCreateOrder.*|TestBatchCreateOrder.*)$' -count=1 -v`（`-run` 在命令里，符合 P20；不跑全量套件）→ `FAMILY_FAILS=0`、`FAMILY_TESTS_EXECUTED` ≥ 1（经 `gtg_verify_log` 判零用例）；若有残留失败，必须逐条列出 `FAIL:<TestName>` 与归属 Issue 号。
- **`r7`（Rev 2 新增，四源一致，仓库内自足）**：按仓库既有范式（`scripts/verify-2479.sh:16`、`scripts/verify-2484.sh:185`）**内联**计算并比对四个 sha256，不依赖 `~/.config/opencode`：
  1. COMMENT_SHA = `gh issue view 3126 --json comments -q '[.comments[]|select(.body|startswith("## Accepted Plan"))]|last|.body' | sha256sum`
  2. PLAN_SHA = `sha256sum docs/evidence/3126/plan.md`
  3. GATE_SHA = `jq -r '.plan_sha256 // empty' docs/evidence/3126/pre-ready-3126.json`
  4. EV_SHA = `jq -r '.gate.plan_sha256 // .plan_sha256 // empty' docs/evidence/3126/evidence.json`
  四者相等且非空 → `PLAN_SOURCE_OK=1`、`PLAN_SOURCE_MISSING=0`；否则 `PLAN_SOURCE_MISSING` 记缺失/不一致的源个数并判失败；产物原样打印 `COMMENT_SHA=` / `PLAN_SHA=` / `GATE_SHA=` / `EV_SHA=` 四行及 `PLAN_SOURCE: PASS`/`FAIL` 结论行。
- 测试库环境沿用 `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 TUNELOOP_TEST_DB=tuneloop_test_3126`（一次性库）。

**B10. `backend/handlers/user_rental_1762_test.go`（Rev 2 新增，根因 A 同类路径）**

1. 3 处 gin middleware（`:44-52`、`:104-112`、`:172-180`）改为 `actor := testutil.MakeOrderingCustomer(userID)` + `c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))`（与 B3/B6/B7 同范式：顾客身份不携带 tid/oid）。
2. `models.Instrument` 字面量补 `OrgID: &tenantID`：`:35-41`（单件用例 1）、`:95-101`（单件用例 2），以及批量用例的两个字面量（`:157-162`、`:163-168`）。否则顾客身份下 `resolveOrderOrgID` 退化 `40002`「乐器归属信息不完整」。
3. 两个单件用例补 `testfixtures.SeedTenantFK(t, db, tenantID)` + `testfixtures.SeedSiteFK(t, db, tenantID, tenantID)`（同 `user_rental_test.go:137-138` 的 #2339 范式；批量用例 `:153-154` 已有，不重复加）。
4. 断言**逐字不改**：`require.Equal(t, http.StatusCreated, w.Code)`、`20000`、`order.EndDate` 含 `2024-01-03` / `2024-01-15`、批量 `require.Len(..., 2)` 与逐项 `end_date` 重算断言全部保持。
5. 未使用的 `middleware` import 若因删去 `context.WithValue` 而变成未引用 → 同步清理 import（仅当编译报未使用；不得顺手改其他代码）。

**B11. `docs/evidence/3126/evidence.json`（Rev 2 新增，审计 Bug 2）**

1. 顶层补 `"plan_sha256": "<Rev 2 plan.md 的 sha256>"`，取值必须与 `docs/evidence/3126/pre-ready-3126.json` 记录的 plan hash 一致（先按 `plan-source.sh` 的 `REFRESH:` 把 Rev 2 计划落到 `plan.md`，再跑 gate，最后写该字段）。
2. 不改动其余既有字段（`rows` / `build` / `commit` / `dirty`）。
3. 目标：R7 四个 sha256 相等（`PLAN_SOURCE_OK=1`、`PLAN_SOURCE_MISSING=0`）；若本机存在 `~/.config/opencode/scripts/plan-source.sh`，其 `--issue 3126` 亦应为 `PLAN_SOURCE: PASS`（辅助核对，**不构成合同依赖**，R7 以仓库内联校验为准）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R0 修前形态可复现红：8 个门控类用例 40312 + 1 个陈旧断言用例失败 | `backend/handlers/deposit_waiver_1867_test.go`；`backend/handlers/deposit_tiers_2321_test.go`；`backend/handlers/payscore_path_2332_test.go`；`backend/handlers/integration_test.go`；`backend/handlers/user_rental_test.go`；`backend/handlers/error_copy_2771_test.go` | `bash scripts/verify-3126.sh r0` | `FIX_REF^` 的 6 个测试文件经 `-overlay` 替换；生产代码不变；一次性测试库 | backend handlers 测试库 15433 | `RED_GATE_40312_TESTS=8`、`RED_STALE_ASSERT_TESTS=1`、`RED_TOTAL_FAIL=9`、`RED_UNEXPECTED_PASS=0` | R0 |
| R1 9 个目标用例转绿（修后） | 同上 6 个测试文件（修后版本） | `bash scripts/verify-3126.sh r1` | 修后源码；`POST /api/user/orders` 与 `POST /api/user/orders/batch` 顾客身份 | backend handlers 测试库 15433 | `TARGET_TOP_PASS=9`、`TARGET_EXIT=0`、`GREEN_40312_HITS=0` | R1 |
| R2 邻居不回归（门控正向 + 顾客推导 + 侧效应 + 门控单测） | 邻居用例（不改动）：`TestCreateOrderStaffGate2964`、`TestIsStaffContext2964`、`TestGuestCreateOrder_TenantDerivedFromInstrument`、`TestBatchCreateOrder2512_GuestOrgFromSiteAndReject`、`TestOutboundSessionAutoCreatedOnCreateOrder`、`TestDepositWaiverEligibilityRules`、`TestDepositTiers_2321_RejectsReducedAboveFull` | `bash scripts/verify-3126.sh r2` | 修后源码；员工身份仍被拦（40312）、顾客推导不变 | backend handlers + middleware 测试库 15433 | `NEIGHBOR_EXIT=0`、`NEIGHBOR_FAILS=0`、`NEIGHBOR_STAFF_GATE_PASS=1` | R2 |
| R3 夹具守卫钉住身份语义（防复发） | `backend/testutil/role_factory_test.go`；`backend/testutil/role_factory.go` | `bash scripts/verify-3126.sh r3` | 修后源码；不依赖数据库 | backend testutil | `GUARD_EXIT=0`、`GUARD_NOT_STAFF=1`、`GUARD_STAFF_TRUE=1`、`GUARD_LEGACY_TRAP=1` | R3 |
| R4 编译与全包编译冒烟 | `scripts/verify-3126.sh` | `bash scripts/verify-3126.sh r4` | 修后源码；`-run '^$'` 只编译不跑用例 | backend 全模块 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R4 |
| R5 同类用例补齐（`#1762` 下单点）：修前 3 例恒 403、修后 3 例 201 | `backend/handlers/user_rental_1762_test.go`；`backend/testutil/role_factory.go` | `bash scripts/verify-3126.sh r5` | 修前 = `-overlay` 换回 `FIX_REF^` 的该文件；修后 = 当前源码；`POST /api/user/orders` + `POST /api/user/orders/batch` 顾客身份 | backend handlers 测试库 15433 | `RED_1762_403_TESTS=3`、`RED_1762_UNEXPECTED_PASS=0`、`TARGET_1762_PASS=3`、`GREEN_40312_HITS=0` | R5 |
| R6 下单族级清扫（堵 P5 subset 盲区） | handlers 包内本族全部 `TestCreateOrder*` / `TestBatchCreateOrder*` 用例（本单未改动；选择器见命令单元格） | `bash scripts/verify-3126.sh r6` | 修后源码；`-run '^(TestCreateOrder.*\|TestBatchCreateOrder.*)$'` | backend handlers 测试库 15433 | `FAMILY_FAILS=0`、`FAMILY_TESTS_EXECUTED` ≥ 1（gtg 非零用例） | R6 |
| R7 四源一致（计划评论 / plan.md / gate / evidence 的 plan hash） | `docs/evidence/3126/evidence.json`；`docs/evidence/3126/pre-ready-3126.json`；`docs/evidence/3126/plan.md` | `bash scripts/verify-3126.sh r7` | 修后源码 + Rev 2 计划已落盘并重跑 gate（四源 sha256 相等） | 仓库内（无运行时） | `PLAN_SOURCE_OK=1`、`PLAN_SOURCE_MISSING=0` | R7 |

### 5. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R0 | `FIX_REF^` 的 6 个测试文件（顾客 actor 带 tid/oid；断言 40001）+ `deposit_waiver_1867`/`deposit_tiers_2321`/`payscore_2332` 的 instrument seed（含 `org_id`） | `go test ./handlers -run '<9 个用例>' -overlay`（包装于 `verify-3126.sh r0`） | `docs/evidence/3126/R0-baseline-red.txt` |
| R1 | 修后 6 个测试文件 + `seed1867User`/`seed1867Instrument`/`seedTierInstrument`（instrument 带 `org_id`）+ 一次性库 `tuneloop_test_3126` | `POST /api/user/orders`、`POST /api/user/orders/batch`（gin 路由 + 真实 handler） | `docs/evidence/3126/R1-target-green.txt` |
| R2 | 员工 `MakeSiteMember` 路由（2964）+ guest 顾客路由（2512/order_test）+ forwarding 会话 seed + eligibility 用户 seed | 同 R1 路由 + `GET /api/user/deposit-waiver/eligibility` + `PUT /api/instruments/:id` + `middleware.IsStaffContext` | `docs/evidence/3126/R2-neighbors.txt` |
| R3 | `MakeOrderingCustomer(uuid)`、`MakeSiteMember(tenancy,org,uuid)`、`MakeCustomer(tenancy,uuid)` | `testutil/role_factory_test.go`（纯上下文断言，不连库） | `docs/evidence/3126/R3-fixture-guard.txt` |
| R4 | 修后整仓 backend 源码 | `go build ./...` + `go test ./handlers ./testutil ./middleware -run '^$'` | `docs/evidence/3126/R4-build.txt` |
| R5 | `FIX_REF^` 的 `user_rental_1762_test.go`（tid/oid 注入、无 role、instrument 无 `org_id`）+ 修后版本（顾客身份 + `OrgID` + 两个单件用例 FK seed） | `POST /api/user/orders`、`POST /api/user/orders/batch`（gin 路由 + 真实 handler，`TestCreateOrder_RentDaysOverridesEndDate` / `TestCreateOrder_NoRentDays_LegacyPath` / `TestBatchCreateOrder_RentDaysOverridesEndDate`） | `docs/evidence/3126/R5-1762-order-fixtures.txt` |
| R6 | 修后 `handlers` 包全部 `TestCreateOrder*` / `TestBatchCreateOrder*` 用例（一次性库 `tuneloop_test_3126`） | `go test ./handlers -run '^(TestCreateOrder.*\|TestBatchCreateOrder.*)$'` | `docs/evidence/3126/R6-family-sweep.txt` |
| R7 | 最新 Accepted Plan 评论（Rev 2）+ `docs/evidence/3126/plan.md` + `pre-ready-3126.json` + `evidence.json` | `scripts/verify-3126.sh r7`（内联四源 sha256 比对：`gh issue view` + `sha256sum` + `jq`） | `docs/evidence/3126/R7-plan-source.txt` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 一致（P14）。
- **R0**：`RED_GATE_40312_TESTS=8` 必须等于静态枚举的门控类用例数（7 条 Issue 正文 + `TestCreateRentalOrder`）；`RED_STALE_ASSERT_TESTS=1` 必须是 `TestErrorCopy2771_BatchImport`，且其失败文本含 `expected: 40001`/`actual: 40002`（证明是码值翻转而非 40312）；`RED_UNEXPECTED_PASS=0` 是负例（任一修前用例意外通过 ⇒ 红样失真）。
- **R1**：`TARGET_TOP_PASS=9` 与 `GREEN_40312_HITS=0` 必须同时成立；`GREEN_40312_HITS=0` 是负例（仍是 40312 ⇒ 夹具尚未对齐生产身份）。
- **R2**：`NEIGHBOR_STAFF_GATE_PASS=1` 证明 `TestCreateOrderStaffGate2964` 仍拒绝员工（未放松门控）；`NEIGHBOR_FAILS=0` 是负例。
- **R3**：三条断言分别固定「顾客身份不是员工」「员工身份仍是员工」「`MakeCustomer` 带着 tid 会变员工」；任一不成立即夹具语义漂移。
- **R5**：`RED_1762_403_TESTS=3` 必须是 3 个 `--- FAIL` 且失败行含 `expected: 201` 与 `actual: 403`（**该文件不断言 body，日志无 `40312` 字样**）；`RED_1762_UNEXPECTED_PASS=0` 是负例（修前任一例通过 ⇒ 红样失真）；`TARGET_1762_PASS=3` 与 `GREEN_40312_HITS=0` 必须同时成立。
- **R6**：`FAMILY_FAILS=0` 且 `FAMILY_TESTS_EXECUTED >= 1`（gtg 零用例守卫，防 `-run` 零匹配假绿）；若存在残留失败，必须逐条 `FAIL:<TestName>` 并写明归属 Issue 号。
- **R7**：`PLAN_SOURCE_OK=1` 与 `PLAN_SOURCE_MISSING=0` 同时成立，且产物内含 `PLAN_SOURCE: PASS` 原文；任一源缺失（`evidence sha=missing` / gate 与 plan hash 不一致）→ `PLAN_SOURCE_MISSING>0` 即失败。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件）。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R0 | `bash scripts/verify-3126.sh r0` | `docs/evidence/3126/R0-baseline-red.txt` | exit 0；首行 provenance；含 `RED_GATE_40312_TESTS=8`、`RED_STALE_ASSERT_TESTS=1`、`RED_TOTAL_FAIL=9`、`RED_UNEXPECTED_PASS=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 修前用例意外通过（红样失真）或叠加改动导致失败原因不是 40312/40001 → 失败 | dev |
| R1 | `bash scripts/verify-3126.sh r1` | `docs/evidence/3126/R1-target-green.txt` | exit 0；含 `TARGET_TOP_PASS=9`、`TARGET_EXIT=0`、`GREEN_40312_HITS=0`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 仍返回 40312、跳过/删除用例、放宽既有断言 → 失败 | dev |
| R2 | `bash scripts/verify-3126.sh r2` | `docs/evidence/3126/R2-neighbors.txt` | exit 0；含 `NEIGHBOR_EXIT=0`、`NEIGHBOR_FAILS=0`、`NEIGHBOR_STAFF_GATE_PASS=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 员工门控被放宽（`TestCreateOrderStaffGate2964` 不再 40312）或任一邻居用例失败 → 失败 | dev |
| R3 | `bash scripts/verify-3126.sh r3` | `docs/evidence/3126/R3-fixture-guard.txt` | exit 0；含 `GUARD_EXIT=0`、`GUARD_NOT_STAFF=1`、`GUARD_STAFF_TRUE=1`、`GUARD_LEGACY_TRAP=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 新构造器被改成员工语义、或 `MakeCustomer` 陷阱断言被删 → 失败 | dev |
| R4 | `bash scripts/verify-3126.sh r4` | `docs/evidence/3126/R4-build.txt` | exit 0；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 任一包编译失败（含未同步的调用点）→ 失败 | dev |
| R5 | `bash scripts/verify-3126.sh r5` | `docs/evidence/3126/R5-1762-order-fixtures.txt` | exit 0；首行 provenance；含 `RED_1762_403_TESTS=3`、`RED_1762_UNEXPECTED_PASS=0`、`TARGET_1762_PASS=3`、`GREEN_40312_HITS=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 任一门控类用例仍 403、用例被删改 skip、既有断言被放宽、红样里某例意外通过 → 失败 | dev |
| R6 | `bash scripts/verify-3126.sh r6` | `docs/evidence/3126/R6-family-sweep.txt` | exit 0；含 `FAMILY_FAILS=0`、`FAMILY_TESTS_EXECUTED` 为正整数；末行 `RESULT: PASS` | `FAMILY_FAILS=0` 且执行用例数 ≥ 1 | 本族仍有失败且未逐条列出归属 Issue 号；或 `-run` 零匹配假绿（`FAMILY_TESTS_EXECUTED=0`）→ 失败 | dev |
| R7 | `bash scripts/verify-3126.sh r7` | `docs/evidence/3126/R7-plan-source.txt` | exit 0；含 `PLAN_SOURCE_OK=1`、`PLAN_SOURCE_MISSING=0`，以及 `PLAN_SOURCE: PASS` 原文；末行 `RESULT: PASS` | 2 个 token 为期望值 | `evidence.json` 缺 `plan_sha256`、gate 与 plan hash 不一致、计划评论与 `plan.md` 不同（任一源漂移）→ `PLAN_SOURCE_OK` 变为 0 → 失败 | dev |

### 7. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R0 | test | 修前形态回放（`-overlay`）真实 `go test`，红样 |
| R1 | test | 生产 gin 路由 + 真实 handler + 一次性测试库 |
| R2 | test | 邻居用例（含 middleware 门控单测） |
| R3 | test | 纯上下文夹具断言（`go test ./testutil`） |
| R4 | build | `go build ./...` + `-run '^$'` 编译冒烟 |
| R5 | test | 修前/修后两段真实 `go test`（`-overlay` 红样 + 修后绿），生产 gin 路由 + 一次性测试库 |
| R6 | test | 下单族级 `go test -run` 清扫（非全量套件） |
| R7 | meta | `scripts/verify-3126.sh r7` 内联四源 sha256 一致性检查（`gh` + `sha256sum` + `jq`，无运行时） |

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3126/R0-baseline-red.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R1-target-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R2-neighbors.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R3-fixture-guard.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R4-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R5-1762-order-fixtures.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R6-family-sweep.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3126/R7-plan-source.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客下单用例全部 `403 + 40312` | 顾客 actor 带 tid/oid | 夹具与生产身份口径不一致（`#2964` 门控以 oid/tid 判员工） | 无「夹具身份 == 生产 JWT」断言 | `user_rental_test.go:128`、`integration_test.go:24`、`new1867Router` 10 处 | 测试夹具 | R0 `RED_GATE_40312_TESTS=8` → R1 `TARGET_TOP_PASS=9` | B2 守卫 + B3 去掉 tid/org 参数 |
| 只补 `Role: "USER"` 仍红 | 误以为 role 充分 | `IsStaffContext` 取「角色 **或** oid/tid」 | 无「tid 非空即员工」断言 | 全部顾客域夹具 | 夹具 | R3 `GUARD_LEGACY_TRAP=1` | 新构造器固定空 oid/tid |
| 去掉 tid 后报 40002「归属信息不完整」 | instrument 无 `org_id`/`site_id` | 推导依赖 instrument 归属 | 无「顾客夹具必须 seed org」判据 | `user_rental_test.go:142-148` | 夹具 seed | R1 该用例 201 | B7 显式补 `OrgID` |
| 放松门控让 legacy 员工令牌可下单 | 改 `IsStaffContext` | 把夹具问题误判为实现缺陷 | 无「员工仍被拦」回归 | 移动端 `isStaffRole` + 两处门控 | 生产中台 | R2 `NEIGHBOR_STAFF_GATE_PASS=1` | D2 冻结门控 |
| 绑定失败码断言陈旧（`40001` vs `40002`） | `#2878` 迁移到 bindmsg 统一码 | 只改 handler 未同步用例断言 | 无「绑定码 == api.md 口径」守卫 | 同文件其余绑定分支 | 测试断言 | R0 `RED_STALE_ASSERT_TESTS=1` → R1 绿 | D3 + B8 注释 |
| 把非绑定分支一并翻成 40002 | 一刀切改码 | 未区分绑定/业务校验 | 无「40001 保留」断言 | `error_copy_2771_test.go:243,271` | 测试断言 | B8 只改两行；`:243/:271` 保持 | D4 |
| Issue 缺列基线红用例（`TestCreateRentalOrder`） | 手工汇总失败清单 | 无「枚举全部下单入口测试」步骤 | 无仓库级枚举判据 | `user_rental_test.go:128`、`integration_test.go:24`、`new1867Router` 10 处、`user_rental_1762_test.go:26,86,143` | 流程 | R1 覆盖 9 个用例 + R5 覆盖 `#1762` 3 例 + R6 族级清扫 | B3/B6/B7/B10 显式列举 + 按注册点 grep 全量核对 |
| 修完 8 例后 trunk 本族仍红（`user_rental_1762_test.go` 3 例） | Round 1 枚举只按「Issue 正文 + 已知文件」汇总 | 静态枚举未按 `router.POST("/api/user/orders` 注册点全量扫描 | P5 subset 对 baseline/HEAD 同红用例放行，无族级断言 | `user_rental_1762_test.go:26,86,143` | 测试夹具 | R5 `RED_1762_403_TESTS=3` → `TARGET_1762_PASS=3`；R6 `FAMILY_FAILS=0` | B10 + D11/D13：族级 `-run` 清扫成为显式验收行，不依赖人工清单 |
| `evidence.json` 缺 `plan_sha256` → 四源不可追溯 | 计划改版后只更新 gate，未把 hash 落到 evidence bundle | 「gate 侧 PASS 即完成」的默认假设 | P17 只比 gate↔comment，不覆盖 evidence 源 | 同批次所有改版计划 | 证据元数据 | R7 `PLAN_SOURCE_STATUS=PASS` | B11 + D14：`plan-source.sh` 成为合同行 |
| 两个根因叠加被当成一个 | 同一 gate 里混入无关红 | 只按「40312 形态」归纳 | 无分层失败原因断言 | 同批次 gate 其他红 | 证据 | R0 分列两族计数 | D3/D6 |

### 10. Out of Scope

- 不改 `backend/middleware/iam.go`（`IsStaffContext` 语义冻结）与 `backend/handlers/user_rental.go`（门控、推导、落库逻辑零改动）。
- 不翻转 `error_copy_2771_test.go:243`（缺商户上下文）与 `:271`（`UploadBatchMedia` 无 `session_id`）的 `40001`——非绑定分支，按 `api.md:45` 维持原码。
- 不改 `scripts/verify-2771.sh`（`#2771` 历史证据生成器；其 `BATCH_MISSING_CODE` 期望自 `#2878` 起与本仓现状失配）——该陈旧期望由 **#3128** 承接（`status:accepted`，size:S，Round 1 审计 Bug 3 的落盘去向）。
- 不把 `user_rental_1762_test.go` 的 3 例并入 R0/R1（D11：R5 单列承接，不重写已 PASS 的冻结合同行）。
- 不动 `TestIntegration_Scenario2_WarehouseProcess` / `TestIntegration_Scenario4_AppealProcess` 等员工域用例。
- 不改前端 page-smoke（`#3031` 已修目标文件；其余渲染下单页的 page-smoke 文件已显式声明顾客令牌，本单无前端改动）。
- 不跑全量 `go test ./...` / `npm build`（归 pre-ready P5 baseline 差分与批次 gate）。
- 不新增/修改任何 API 端点或数据库结构与迁移。

### 11. Files（变更文件清单）

- `backend/testutil/role_factory.go`（新增 `MakeOrderingCustomer` + `MakeCustomer` 警示注释）
- `backend/testutil/role_factory_test.go`（新增夹具守卫用例）
- `backend/handlers/deposit_waiver_1867_test.go`（`newCustomerOrderRouter` + 5 个调用点）
- `backend/handlers/deposit_tiers_2321_test.go`（3 个调用点）
- `backend/handlers/payscore_path_2332_test.go`（1 个调用点）
- `backend/handlers/integration_test.go`（Scenario1 顾客身份）
- `backend/handlers/user_rental_test.go`（`TestCreateRentalOrder` 顾客身份 + instrument `OrgID`）
- `backend/handlers/user_rental_1762_test.go`（Rev 2：3 个 `#1762` 下单用例顾客身份 + instrument `OrgID` + 两个单件用例 FK seed）
- `backend/handlers/error_copy_2771_test.go`（`:211`/`:220` 断言 `40001` → `40002`）
- `scripts/verify-3126.sh`（证据生成器 r0–r7）
- `docs/evidence/3126/R0-baseline-red.txt`
- `docs/evidence/3126/R1-target-green.txt`
- `docs/evidence/3126/R2-neighbors.txt`
- `docs/evidence/3126/R3-fixture-guard.txt`
- `docs/evidence/3126/R4-build.txt`
- `docs/evidence/3126/R5-1762-order-fixtures.txt`
- `docs/evidence/3126/R6-family-sweep.txt`
- `docs/evidence/3126/R7-plan-source.txt`
- `docs/evidence/3126/evidence.json`
- `docs/evidence/3126/pre-ready-3126.json`
- `docs/evidence/3126/work-summary.md`
- `docs/evidence/3126/changed-files.txt`
- `docs/evidence/3126/plan.md`

### Dependencies

- none

### Workload

- Size: L
- Basis: 10 个实现/测试文件（9 个 Go 文件 + 1 个证据脚本）+ 8 个证据产物 + 8 条合同行 + 两族根因（门控夹具 11 例、陈旧断言 1 例）+ 1 条四源一致性元数据行；无迁移、无 API 变更、无外部依赖
- Confidence: high

Model: DeepSeek V4.1 Flash 1017


