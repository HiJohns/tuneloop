## Accepted Plan (Rev 1)

Issue: #3356 — [Follow-up of #3340] handlers 测试缺本地 IAM 依赖（BEACONIAM_INTERNAL_URL / :5561）
Checks-Index: v1
Tags: code:go, test-infra

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,test-infra" --files "backend/handlers/testfixtures/iam_fake.go,backend/handlers/technician_profile_test.go,backend/handlers/site_member_roles_jsonb_2475_test.go,backend/handlers/invite_role_label_3061_test.go,backend/handlers/face_capture_second_doc_3328_test.go,backend/handlers/merchant_error_sanitize_2592_test.go,scripts/verify-3356.sh,docs/ops/test-iam-fixture.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`
> `WARN:CHECK_UNKNOWN_TAG test-infra`（`prompts/checks/index.tsv` 未注册该标签，要求由 AGENTS「强制验证清单」承载，记入 D11）；`WARN:CHECK_CAP dropped=...` 的 14 个模块记 `SKIP:CHECK_NOT_SELECTED`；`enum-validation` / `import-removal` 内容判定不适用（不新增枚举、不移动文件、不删 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|grep|log|merge-base` / `ss` / `env` / `ls`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未改任何代码。

## 0. 事实口径（只读核对，`origin/develop` @ `295f40ff8`）

| # | 事实 | 位置（可复现） | 对计划的影响 |
|---|------|----------------|--------------|
| F1 | handlers 的 `TestMain` **不安装任何 IAM 端点**（只设置 `IAM_NAMESPACE=test-ns` / `IAM_SECRET=test-secret-1489` / 测试库） | `backend/handlers/main_test.go:135-260` | 用例只能依赖「ambient IAM」或自建 stub |
| F2 | IAM 基址在**包初始化**时读环境：`iamInternalURL = os.Getenv("BEACONIAM_INTERNAL_URL")`，并 `godotenv.Load()` 读 cwd 的 `.env` | `backend/services/iam.go:20-22,53-56`；`backend/services/iam.go:136-158`（`GetIAMInternalURL` 依次回落 `BEACONIAM_EXTERNAL_URL` → `IAM_URL`） | `t.Setenv` / `TestMain` 里 `os.Setenv` 都**不能**改包级变量；只有 `SetIAMInternalURLForTesting` 或运行时 `IAM_URL` 回落有效 |
| F3 | `backend/.env`（host-local，未入库）**含** `BEACONIAM_INTERNAL_URL` / `BEACONIAM_EXTERNAL_URL` / `IAM_*` | `backend/.env`（`git ls-files backend/.env` 为空） | 主工作树跑测试会**真实外呼**；干净 worktree（无 `.env`）则得到 `unsupported protocol scheme ""`。两种都红 → 用例对节点/目录形状敏感 |
| F4 | #3340 R1 串行实测失败集（本节点，`6a6a0c500`，宿主锁）共 11 条：9 条 handlers + 2 条 middleware | `gh issue view 3340` 评论 `2026-12-12T05:22:22Z`「现象/证据 1」 | 本单只收 9 条 handlers；middleware 2 条（`TestVisibleOrgIDs2849` / `TestVisibleOrgIDsTechnicianFn3257`）单跑全绿，属负载偶发，Out of Scope |
| F5 | 9 条用例中，`TestTechnicianProfile_CRUD` / `_PublicListAndGet` / `_PublicList_HidesUnactivatedUser_2228` / `_AuditTrail2059` / `TestConflictCopy2729_TechnicianDuplicate` 都先走 `TechnicianProfile.Create`；该路径 `grantTechnicianCapabilityByToken` **先读后写**，两次都走 IAM | `backend/handlers/technician_profile.go:184-194,288-291`；`backend/handlers/technician_profile.go`（`SetStatus` 走 `HasFunctionalRole` + `Remove/Assign...WithToken`） | **仅注入 fake IAM 不足**：`AssignFunctionalRolesWithToken` 在 token 为空时**零 HTTP 直接报错** |
| F6 | `AssignFunctionalRolesWithToken` / `RemoveFunctionalRoleWithToken` 对空 caller token fail-closed | `backend/services/functional_roles.go:92-99,111-118`；token 来源 `services.ExtractUserToken`（`backend/services/iam_client.go:2370-2379`，只读 cookie / `Authorization: Bearer`） | 这 5 条用例必须补 `Authorization` 头（第 5 个独立缺陷，被「无 IAM」的 500 掩盖） |
| F7 | `SendStaffInvite` 按 `business_role` 收口：`siteAdminDirectCreateDenied` 命中即 403/40301，且早于任何 IAM/DB 写 | `backend/handlers/staff_invite.go:574-583`；`backend/handlers/user_role_2934.go:33-35`；`GetBusinessRole` 判定 `tid == oid && OWNER/ADMIN → merchant_admin`，否则 `OWNER` → `site_admin`（`backend/middleware/iam.go:624-669`） | `TestInviteNotificationLabels3061` 的 `setupMemberInvite2114` 用 `tid != org` + `OWNER` → **site_admin → 403**，与 IAM 无关（#2949 已对 2879 同形夹具做过同样修法） |
| F8 | 人脸审结 `approve` 在 #3298 后要求显式 `name_matches_id_card=true`，否则 400/40002 | `backend/handlers/face_review.go:269,320-332,512` | `TestFaceApproveNoDuplicateSecondDoc3328`（#3328 写的，未随 #3298 更新）→ 400，与 IAM 无关 |
| F9 | `TestTransferOwnershipLocalSyncSanitized_2592` **自带** fake IAM（`setupOwnershipIAMMock2546`），且请求带 `Authorization: Bearer tok-2546` | `backend/handlers/merchant_error_sanitize_2592_test.go:265-290`；`backend/handlers/merchant_ownership_2546_test.go:82-190,283-290` | 该条失败**不能**用「缺 IAM」解释 → 必须按 R5 诊断（mock 覆盖漂移或注入点漂移） |
| F10 | 既有先例：`#2457` 明确「既有用例被 IAM-first 打破 → **只允许注入 fake IAM + 断言不变**；skip/放宽/删除 → REJECT」，并记录 `backend/.env` 真实外呼 31s 超时（`expected 200 / actual 502`） | `docs/evidence/2457/plan.md:119`（D8 同行） | 本单采用同一口径：**注入 fake + 修夹具形状，断言一字不改** |
| F11 | 本机无远端 heavy：`heavy-exec.sh --check` = `MODE=local`；`ss -ltn` 无 `:5561`；`env | grep '^BEACONIAM'` 为 0 | `gh issue view 3315` 的节点事实；`docs/evidence/3315/escalation-3315.md:39` | O3（换已 provision 的 heavy 结点）不可执行 |
| F12 | 建服务 / 建库属 Owner 授权红线，AI 不得自行 provisioning | Issue body「可选修法」尾注；`AGENTS.md` 红线禁令 | O1（起测试 IAM）不能作为本单交付；且由 F5–F9 可知 O1 也**不足以**让 9 条转绿 |

### 0.1 9 条用例的根因拆分（静态定位；R1 起逐条实证）

| 用例 | 需要 IAM stub | 还需修的夹具形状 | 主要证据 |
|------|:---:|------|------|
| `TestTechnicianProfile_CRUD` | 是 | caller token | F5、F6 |
| `TestTechnicianProfile_PublicListAndGet` | 是 | caller token | F5、F6 |
| `TestTechnicianProfile_PublicList_HidesUnactivatedUser_2228` | 是 | caller token | F5、F6 |
| `TestTechnicianProfile_AuditTrail2059` | 是 | caller token | F5、F6 |
| `TestConflictCopy2729_TechnicianDuplicate` | 是 | caller token（同一 `setupTPFixture`/`tpDo`） | F5、F6 |
| `TestUpdateMemberRole_MultiRoleKept_2475` | 是 | 无（复用既有 `fakeIAMRoles2475`，该用例漏调用） | `backend/handlers/site_member_roles_jsonb_2475_test.go:208-222` |
| `TestInviteNotificationLabels3061` | 否 | actor 改 merchant-admin（`tid == org`） | F7 |
| `TestFaceApproveNoDuplicateSecondDoc3328` | 否 | approve body 补 `name_matches_id_card: true` | F8 |
| `TestTransferOwnershipLocalSyncSanitized_2592` | 已自带 | mock/注入点漂移（R5 诊断） | F9 |

> 结论：Issue 的「9 条 = 缺 IAM」只覆盖 **6** 条；另外 3 条是**被主因掩盖的独立缺陷**（F6/F7/F8/F9）。计划按「夹具形状修正 + 断言不变」收口，不改任何期望值。

## 1. 变更设计

### 1.1 新增 hermetic fake IAM 夹具（`backend/handlers/testfixtures/iam_fake.go`）

```go
// StartFakeIAM 启动进程内 IAM stub，并把 services 的 IAM 基址指向它。
// 结束时恢复上一个基址（而不是清空），避免覆盖同一进程内后置用例的 stub。
func StartFakeIAM(t *testing.T, opts ...FakeIAMOption) *FakeIAM

type FakeIAM struct{ Server *httptest.Server /* ... */ }
func (f *FakeIAM) WithRelations(userID string, rel ...FakeRelation) *FakeIAM // 供 owner 守卫用例
func (f *FakeIAM) Unhandled() []string                                        // 未覆盖的 METHOD + path
func (f *FakeIAM) AssertNoUnhandled(t *testing.T)                             // cleanup 时校验
```

覆盖端点（全部本地、无网络）：

| 端点（IAM 侧路径） | 方法 | 默认响应 | 消费方 |
|---|---|---|---|
| `/api/v1/auth/token` | POST | `{"access_token":"fake-iam-token","expires_in":3600,"token_type":"Bearer"}` | `IAMClient.doRequest` / `GetClientToken` |
| `/api/v1/users/{id}` | GET | `{"organizations":[…]}`（默认空；`WithRelations` 可配 `role` / `functional_roles`） | `GetUserRelations`（`HasFunctionalRole`、owner 守卫） |
| `/api/v1/users/{id}/roles` | POST | 201 `{"ok":true}` | `assignFunctionalRoles` |
| `/api/v1/users/{id}/roles/{code}` | DELETE | 200 `{"ok":true}` | `removeFunctionalRole` |
| `/api/v1/organizations/{id}/users/{uid}/bind` | PUT | 200 `{"ok":true}` | `BindUserToOrganization*` |
| `/api/v1/organizations/{id}/transfer-ownership` | POST | 200 `{"ok":true}` | `TransferOwnershipWithToken` |
| 其它 | * | **404** `{"error":"fake IAM: unhandled METHOD path"}` 并记入 `Unhandled()` | 漂移必须显形，不得静默 200 |

### 1.2 夹具形状修正（断言一字不改）

| 文件 | 改动 | 影响用例 |
|---|---|---|
| `backend/handlers/technician_profile_test.go` | `setupTPFixture` 内 `testfixtures.StartFakeIAM(t)`；`tpDo` 统一注入 `Authorization: Bearer test-user-token` | CRUD / PublicListAndGet / Hides…2228 / AuditTrail2059 / ConflictCopy2729（共用 `tpDo`） |
| `backend/handlers/site_member_roles_jsonb_2475_test.go` | `TestUpdateMemberRole_MultiRoleKept_2475` 首行调用既有 `fakeIAMRoles2475(t)` | 2475 |
| `backend/handlers/member_invite_2114_test.go` | 抽出 `setupMemberInvite2114With(t, actor)`，原 `setupMemberInvite2114` 保持**默认 actor 不变**（既有 4 个调用点零改动） | 3061 及其它 2114 用例 |
| `backend/handlers/invite_role_label_3061_test.go` | `TestInviteNotificationLabels3061` 改用 merchant-admin actor（`TenantID == OrgID` + `OWNER`），与 #2949 的 `bind2879FixtureData.merchantAdmin()` 同构 | 3061 |
| `backend/handlers/face_capture_second_doc_3328_test.go` | approve body 补 `"name_matches_id_card": true`（#3298 契约），其余断言不动 | 3328 |
| `backend/handlers/merchant_error_sanitize_2592_test.go` 与 `backend/handlers/merchant_ownership_2546_test.go` | **按 R5 诊断结果二选一**：mock 缺端点 → 补端点；注入点漂移 → 修注入点/夹具。两者都不改 `assertSanitized2592` 的期望值 | 2592 |

### 1.3 证据执行器（`scripts/verify-3356.sh`）

- 模式：`r1|r2|r3|r4|r5|r6|r7|selfcheck`，产物写 stdout（调用方重定向；与 `scripts/verify-3299.sh` 一致）。
- `. scripts/verify-lib.sh`：首行 `verify_lib_provenance 3356`，末行 `verify_lib_finish 3356`；token 由**真实测试日志/响应解析**，禁止 `t.Logf` 写死。
- 统一环境：`TUNELOOP_TEST_DB=tuneloop_test_3356`、`TUNELOOP_DB_SIMPLE_PROTOCOL=1`、`POSTGRES_*` 取本机测试库默认；**ambient IAM 归零**（`BEACONIAM_INTERNAL_URL=` / `BEACONIAM_EXTERNAL_URL=` / `IAM_URL=` 以空值导出，`godotenv.Load()` 不覆盖已存在键）。
- 重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`（缺失时直跑），与 #2651 一致。

### 1.4 文档

`docs/ops/test-iam-fixture.md` + `docs/en/ops/test-iam-fixture.md`：夹具 API、端点表、`WithRelations` 用法、`AssertNoUnhandled` 契约、ambient IAM 归零的跑法（含 `IAM_URL=` 空值技巧与其原因）、与 `docs/ops/test-db-lifecycle.md` 的分工、以及「新用例必须自带 stub / 不得依赖 ambient IAM」。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 fake IAM 夹具可用 + 编译冒烟 | `backend/handlers/testfixtures/iam_fake.go`、`backend/handlers/testfixtures/iam_fake_test.go` | `StartFakeIAM` 自测用例 | 本机无 IAM | backend | 端点表全部命中、未知路径 404 且被记录；`go build ./...` 通过 | R1 |
| M2 技师档案 5 条用例（含 caller token） | `backend/handlers/technician_profile_test.go` | `TechnicianProfile.Create` / `SetStatus` | ambient IAM 归零 | backend | 5 条用例 5 PASS / 0 FAIL | R2 |
| M3 成员多角色 + 邀请标签 2 条用例 | `backend/handlers/site_member_roles_jsonb_2475_test.go`、`backend/handlers/member_invite_2114_test.go`、`backend/handlers/invite_role_label_3061_test.go` | `PUT /api/sites/:id/members/:uid`、`POST /api/sites/:id/invites/send` | ambient IAM 归零；actor = merchant-admin | backend | 2475 返回 200；3061 apply/send 均 201（`NOTIF_APPLY_OK=1` / `NOTIF_SEND_OK=1`）；site_admin 反向守卫仍 403 | R3 |
| M4 人脸审结 2 条用例（#3298 契约） | `backend/handlers/face_capture_second_doc_3328_test.go` | `POST /api/admin/face-review/:batchId`（approve） | 带 `name_matches_id_card=true` | backend | approve 200、second_doc pending 保持 1；缺该字段仍 400 | R4 |
| M5 所有权转让本地同步用例 | `backend/handlers/merchant_error_sanitize_2592_test.go`、`backend/handlers/merchant_ownership_2546_test.go` | `POST /api/merchants/:id/transfer-ownership` | 自带 fake IAM + 本地更新注入失败 | backend | 500/50000 固定文案、无 sentinel 泄漏 | R5 |
| M6 9 条用例聚合（含死 IAM 负例） | `scripts/verify-3356.sh` | 9 条用例同一 `-run` 正则 | ambient 为空 / ambient 指向死端口 | backend | 两种 ambient 下均 9 PASS / 0 FAIL | R6 |
| M7 中英文档齐备且章节对齐 | `docs/ops/test-iam-fixture.md`、`docs/en/ops/test-iam-fixture.md` | 文件存在性 + 标题集合比对 | — | docs | 两文件存在、`##` 标题集合一致、相对链接可达 | R7 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| M1 | `testfixtures.StartFakeIAM(t)` + `-run '^TestFakeIAMFixture3356$'` | `services.NewIAMClient().doRequest` / `GetUserRelations` / `assignFunctionalRoles` | `docs/evidence/3356/R1.txt`（文本 token） |
| M2 | `setupTPFixture`（fake IAM + caller token），ambient IAM 空 | `TechnicianProfileHandler.Create` / `SetStatus`（gin 路由直调） | `docs/evidence/3356/R2.txt` |
| M3 | `seedStaffRoles2475` + `setupMemberInvite2114With(merchant-admin)` | `SiteMemberHandler.UpdateMemberRole`、`SendStaffInvite`、`ApplySiteMembership` | `docs/evidence/3356/R3.txt` |
| M4 | `seedSecondDocUser3328` + approve body 含 `name_matches_id_card` | `FaceReviewHandler.Review` | `docs/evidence/3356/R4.txt` |
| M5 | `seedOwnershipFixture2546` + `ownershipIAMMock2546` + 注入 `merchant_members` 更新失败 | `MerchantMemberHandler.TransferOwnership` | `docs/evidence/3356/R5.txt` |
| M6 | 9 条用例名单（F4）+ `IAM_URL=http://127.0.0.1:1` 死端口 | 9 条用例的 handler 入口（同上 M2–M5） | `docs/evidence/3356/R6.txt` |
| M7 | 两文件落盘 | 文档静态检查 | `docs/evidence/3356/R7.txt` |

### Assertions
- headers：R1–R6 产物首行必须为 `# build=1.0.<fix> # commit=<fix> # dirty=false`
- row count：R1 端点表 6 行全命中；R2 `--- PASS:` 恰 5 条；R3 恰 3 条 PASS
- ID set：R2 = `{CRUD, PublicListAndGet, PublicList_HidesUnactivatedUser_2228, AuditTrail2059, ConflictCopy2729_TechnicianDuplicate}`；R3 = `{TestUpdateMemberRole_MultiRoleKept_2475, TestInviteNotificationLabels3061, TestBindMigration2879_SiteAdminDoor}`；R4 = `{TestFaceApproveNoDuplicateSecondDoc3328, TestFaceReviewNameCheck_ApproveRequiresConfirm_3298}`
- language：文档中文档为中文、英文档为英文，标题不得混用；测试断言文案保持中文
- derived values：`TECH_PROFILE_PASS` = `--- PASS:` 行数；`MULTIROLE_HTTP` 取自 2475 的 `STATUS=`；`NOTIF_APPLY_OK` / `NOTIF_SEND_OK` 取自 3061 的 `NOTIF_*=1`；`SITE_ADMIN_SEND_HTTP` 取自 2879 的 `BIND_SEND_INVITE_SA_HTTP=`；`FACE_APPROVE_HTTP` 取自 `#3328 R4_APPROVE_HTTP=`；`R1_MISSING_CONFIRM_COLLECTED_400` 取自 3298 的同名 token；`TRANSFER_SYNC_HTTP/CODE` 取自 2592 的 `STATUS=` / `CODE=`，`TRANSFER_SYNC_LEAK` 取自同行 `LEAK=`
- provenance：`commit` = 本轮最新 fix commit；`dirty=false`；产物在 fix commit 之后生成
- negative：未知 IAM 路径必须 404（不得 200）；`name_matches_id_card` 缺失必须 400；site_admin 发邀请必须 403；响应体不得含 `sentinel2592`；死 IAM 端口下 9 条仍须 PASS

## Input Truth & Tool Preflight

- **Source of truth**：`origin/develop` 上的代码与用例行为（F1–F10 全部附文件:行）；Issue body 与 #3340 评论为背景，不作为运行时事实。
- **差异核对**：`git grep 'func Test' origin/develop` 核对 9 条用例名与所在文件；`git grep 'SetIAMInternalURLForTesting' origin/develop -- backend/` 确认既有 stub 写法（102 个文件）；`git grep 'name_matches_id_card' origin/develop -- backend/` 确认 #3298 已改造的 approve 用例集合（本单只补漏网的 `face_capture_second_doc_3328_test.go`）。
- **损坏输入拒绝**：夹具不得接受空 `iam_sub` / 空 org；`StartFakeIAM` 的 `WithRelations` 只接受非空 userID/orgID；未覆盖端点必须 404 而不是 200。
- **工具盲区**：fake IAM 只能验证客户端调用形状（路径/方法/请求体/顺序），**不能**证明真实 beaconiam 的权限语义；真实 IAM 互操作由 `iam_integration_test.go`（`skipIfNoIAM`，需显式 env）承担，本单不改变其门槛。
- **ambient 归零的边界**：`backend/.env` 由 `godotenv.Load()` 读取且不覆盖已存在键，因此脚本必须**显式导出空值**（已存在的空字符串视为「已设置」）；这一技巧写进 `docs/ops/test-iam-fixture.md`，避免后续误判。
- **不做的校验**：不引入 CI / pre-commit；不改 `scripts/gate.sh` 与 `backend/handlers/main_test.go` 的 worker 逻辑（#3340 仍 wip，避免交叉改动）。

## Decision Lock

| ID | 项 | 裁定 | authority |
|----|----|------|-----------|
| D1 | 修复路线 | **O4：进程内的 hermetic fake IAM + 夹具形状修正**。O1（起测试 IAM）被否：① 建服务属 Owner 授权红线、AI 不可执行；② 由 F5/F6/F7/F8 可知即使 IAM 可达，这 9 条仍有 4 类独立缺陷，O1 单独不可达验收。O2（`t.Skip`）被否：与 fail-closed 相悖，且会让覆盖度在无 IAM 节点永久缺失。O3（换 heavy 结点）被否：本机 `MODE=local`、无远端 heavy（F11） | target_semantics |
| D2 | 是否改 `services/iam.go` | **不改**。不新增「测试默认基址」层；夹具通过既有 `SetIAMInternalURLForTesting` 注入，ambient 归零由脚本导出空值实现 | target_semantics |
| D3 | caller token | `tpDo` 注入固定假 token（`Authorization: Bearer test-user-token`）。生产 handler 的 fail-closed 语义**不变**（空 token 仍报错），只让夹具符合真实请求形状 | target_semantics |
| D4 | 3061 actor | 改 merchant-admin（`tid == org` + `OWNER`），与 #2949/2879 同构；#2934 的 site_admin 门控**不弱化**，由既有 `TestBindMigration2879_SiteAdminDoor` 反向守卫（403/40301） | target_semantics |
| D5 | 3328 approve | 只在用例 body 补 `name_matches_id_card: true`；后端 #3298 校验不放宽，缺字段仍 400 | target_semantics |
| D6 | 2592 失败归属 | 先诊断：若为 mock/注入点漂移 → 夹具层修；若暴露出**生产缺陷** → 按 `root_cause: plan_gap` 走 `escalation_router.sh`，**不得**改期望值或放宽断言 | process |
| D7 | 断言不变 | 9 条用例的期望值/断言一字不改；任何需要改期望的发现都必须回 Architect（`plan_gap`） | process |
| D8 | 证据真值 | token 必须从真实测试日志/响应解析（`--- PASS`、`STATUS=`、`#3328 R4_*=`、`BIND_SEND_INVITE_SA_HTTP=`）；禁止 `t.Logf` 写死常量，禁止手写 token | process |
| D9 | 全量回归 | 全量套件不在本单跑；由 pre-ready **P5 baseline 差分**承担（#2651 吞吐规则）。本单只跑定向用例 + `go build ./...` | process |
| D10 | 未覆盖端点 | fake IAM 未覆盖的路径必须 404 并记录，`AssertNoUnhandled` 在 cleanup 失败 → 防止「静默 200 把漂移藏起来」 | target_semantics |
| D11 | 未知标签 | `WARN:CHECK_UNKNOWN_TAG test-infra` 未在 `index.tsv` 注册；其检查要求由 AGENTS「强制验证清单」（Go：`go build` + 定向测试）与 D8/D9 承载 | process |

## Out of Scope

- **不** provisioning IAM 服务或数据库（Owner 授权红线；O1 不在本单）。
- **不**改 `backend/services/iam.go` 的环境读取/校验逻辑（`iamInternalURL` 仍是 init 读取）。
- **不**处理两条 middleware 偶发用例（`TestVisibleOrgIDs2849` / `TestVisibleOrgIDsTechnicianFn3257`，F4）。
- **不**改 `#3340` 的 worker 隔离 / 分片（`backend/handlers/main_test.go`、`backend/handlers/testfixtures/template.go`、`scripts/gate.sh` 保持不动）。
- **不**新增 CI、pre-commit 或 gate 阶段（避免与本单证据口径混用）。
- **不**改任何生产路由、权限、业务语义、错误文案。
- **不**为本单新增 `report` / `testcase` 类其它产物。

## 关联 Issue（非阻塞）

- 上游背景：#3340（按 worker 隔离测试库 + handlers 分片，仍 `status:wip`；本单不依赖其合并，改动文件不重叠）
- 同类先例：#2949（2879 SEND_STAFF_INVITE 夹具 actor 修法）、#2457（「只允许注入 fake IAM + 断言不变」）、#3298（`name_matches_id_card` 契约）
- 背景：#3315（`-p 1` 单一来源）、#3339（handlers profiling）

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3356.sh r1 > docs/evidence/3356/R1.txt 2>&1` | `docs/evidence/3356/R1.txt` | 产物含 `GO_BUILD_OK=1`、`FAKE_IAM_TOKEN_OK=1`、`FAKE_IAM_UNHANDLED=0`、`FAKE_IAM_UNKNOWN_HTTP=404`，末行 `RESULT: PASS` | `GO_BUILD_OK=1` 且 `FAKE_IAM_UNHANDLED=0` | 未知端点必须 `FAKE_IAM_UNKNOWN_HTTP=404`（出现 200 判红） | dev |
| R2 | `bash scripts/verify-3356.sh r2 > docs/evidence/3356/R2.txt 2>&1` | `docs/evidence/3356/R2.txt` | 产物含 `TECH_PROFILE_PASS=5`、`TECH_PROFILE_FAIL=0`、`AMBIENT_IAM_ENV=0`，末行 `RESULT: PASS` | `TECH_PROFILE_PASS=5` | ambient IAM 非空时 `AMBIENT_IAM_ENV=0` 不成立（脚本必须显式导出空值） | dev |
| R3 | `bash scripts/verify-3356.sh r3 > docs/evidence/3356/R3.txt 2>&1` | `docs/evidence/3356/R3.txt` | 产物含 `MULTIROLE_HTTP=200`、`NOTIF_APPLY_OK=1`、`NOTIF_SEND_OK=1`、`SITE_ADMIN_SEND_HTTP=403`，末行 `RESULT: PASS` | `MULTIROLE_HTTP=200` 且 `NOTIF_SEND_OK=1` | site_admin 反向守卫被削弱（状态码不为 403）或通知正文泄漏业务码（`NOTIF_SEND_OK` 不为 1）判红 | dev |
| R4 | `bash scripts/verify-3356.sh r4 > docs/evidence/3356/R4.txt 2>&1` | `docs/evidence/3356/R4.txt` | 产物含 `FACE_APPROVE_HTTP=200`、`SECOND_DOC_PENDING=1`、`R1_MISSING_CONFIRM_COLLECTED_400=1`，末行 `RESULT: PASS` | `FACE_APPROVE_HTTP=200` 且 `R1_MISSING_CONFIRM_COLLECTED_400=1` | 缺失 `name_matches_id_card` 仍被放行（`R1_MISSING_CONFIRM_COLLECTED_400` 不为 1）判红 | dev |
| R5 | `bash scripts/verify-3356.sh r5 > docs/evidence/3356/R5.txt 2>&1` | `docs/evidence/3356/R5.txt` | 产物含 `TRANSFER_SYNC_HTTP=500`、`TRANSFER_SYNC_CODE=50000`、`TRANSFER_SYNC_LEAK=0`，末行 `RESULT: PASS` | `TRANSFER_SYNC_HTTP=500` 且 `TRANSFER_SYNC_CODE=50000` | 响应体含 `sentinel2592` 或内部 ID（`TRANSFER_SYNC_LEAK` 不为 0）判红 | dev |
| R6 | `bash scripts/verify-3356.sh r6 > docs/evidence/3356/R6.txt 2>&1` | `docs/evidence/3356/R6.txt` | 产物含 `NINE_TESTS_PASS=9`、`NINE_TESTS_FAIL=0`、`DEAD_AMBIENT_PASS=9`，末行 `RESULT: PASS` | `NINE_TESTS_PASS=9` 且 `DEAD_AMBIENT_PASS=9` | 任一用例在死 IAM 端口下失败（`DEAD_AMBIENT_PASS` < 9）判红 | dev |
| R7 | `bash scripts/verify-3356.sh r7 > docs/evidence/3356/R7.txt 2>&1` | `docs/evidence/3356/R7.txt` | 产物含 `DOC_ZH_OK=1`、`DOC_EN_OK=1`、`DOC_HEADING_PARITY=1`、`DOC_LINK_BROKEN=0`，末行 `RESULT: PASS` | `DOC_HEADING_PARITY=1` 且 `DOC_LINK_BROKEN=0` | 任一文档缺失或标题集合不一致判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3356/R1.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R2.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R3.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R4.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R5.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R6.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3356/R7.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Workload

- Size: M
- Basis: 9 个实现/测试文件（其中 2592 两个文件按 R5 诊断二选一）+ 1 个证据执行器 + 2 个文档 + 10 个证据/门禁产物；4 类独立夹具缺陷（token / actor / approve 契约 / mock 漂移）+ 1 个新夹具；无 migration、无外部依赖
- Confidence: medium

## Files（变更文件清单）

- `backend/handlers/testfixtures/iam_fake.go`
- `backend/handlers/testfixtures/iam_fake_test.go`
- `backend/handlers/technician_profile_test.go`
- `backend/handlers/site_member_roles_jsonb_2475_test.go`
- `backend/handlers/member_invite_2114_test.go`
- `backend/handlers/invite_role_label_3061_test.go`
- `backend/handlers/face_capture_second_doc_3328_test.go`
- `backend/handlers/merchant_error_sanitize_2592_test.go`
- `backend/handlers/merchant_ownership_2546_test.go`
- `scripts/verify-3356.sh`
- `docs/ops/test-iam-fixture.md`
- `docs/en/ops/test-iam-fixture.md`
- `docs/evidence/3356/plan.md`
- `docs/evidence/3356/R1.txt`
- `docs/evidence/3356/R2.txt`
- `docs/evidence/3356/R3.txt`
- `docs/evidence/3356/R4.txt`
- `docs/evidence/3356/R5.txt`
- `docs/evidence/3356/R6.txt`
- `docs/evidence/3356/R7.txt`
- `docs/evidence/3356/evidence.json`
- `docs/evidence/3356/pre-ready-3356.json`

*Model: DeepSeek V4.1 Flash 1017*

