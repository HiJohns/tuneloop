## Accepted Plan (Rev 1)

Issue: #3778 — [Follow-up of #3301] [Bug][PC] 人员管理列表缺少组织昵称/展示名展示（ListStaff 未返回 org_nickname）
Checks-Index: v1
Tags: bug, code:go, api-contract, doc

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,api-contract,doc" --files "backend/handlers/staff_members.go,backend/handlers/user_staff.go,backend/handlers/staff_display_name.go,backend/handlers/staff_display_name_3778_test.go,frontend-pc/src/pages/StaffManagement.jsx,frontend-pc/src/utils/staffMembersView.js,frontend-pc/tests/staffDisplayName-3778.test.mjs,scripts/verify-3778-ui.mjs,scripts/verify-3778.sh,docs/spec/api/api.md,docs/spec/ui/ui.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`bug` / `code:go` / `api-contract` / `doc` 均在 `prompts/checks/index.tsv` 注册）。
> * 选择器触发 `WARN:CHECK_CAP`（cap=5），被丢弃模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-diag`（根因已由源码定位，无白屏/JS 错误诉求）、`silent-error-check`（展示装载失败显式 WARN + 回退，由 Decision Lock D4 与 R1 断言锁定）、`reachability`（R1 走生产 handler + 真实 PG 夹具）、`test-and-audit-card`（R1/R2/R3 证据合同覆盖）、`db-migration-check`（无表/模型/迁移变更）、`render-smoke-check` / `frontend-ui-interaction-check`（R2 headless Chromium 真实 DOM 渲染）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `make` / 全量 pre-ready、未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。

## 0. 现状核对（只读，baseline `origin/develop` @ `7a9b3bc0f`）

| # | 事实（可复现） | 位置（baseline） | 影响 |
|---|---|---|---|
| F1 | **Owner 观察的 PC「平台管理 → 人员管理」实际列表数据源是 `GET /api/staff/members`**（`#2391 D1` 单一入口），不是 Issue 正文猜测的 `ListStaff` 路由；路由 `/staff` → `StaffManagement` → `staffMembersApi.list` → `/staff/members` | `frontend-pc/src/App.jsx:767`、`frontend-pc/src/pages/StaffManagement.jsx:186`、`frontend-pc/src/services/api.js:514-516`、`backend/main.go:254`、`backend/handlers/staff_members.go:107` | 只改 `ListStaff` 不能修复 Owner 现象；**必须**改 `/api/staff/members`（D1） |
| F2 | `GET /api/staff/members` 行结构 `staffMemberRow` 无展示名字段；行构造只用 `Name: u.Name`（个人姓名）；未调用 `services.ResolveDisplayName` / `services.LoadTenantNicknames` | `backend/handlers/staff_members.go:38-55`、`:330-338`（row 构造）、`:107-375`（List） | 设置组织昵称后列表仍只返回个人姓名 |
| F3 | `ListStaff`（`GET /api/staff`）同样只输出 `users.name`，无 `display_name`/组织昵称解析 | `backend/handlers/user_staff.go:37-161`（`item` map 在 `:145-156`）、`backend/main.go:543` | 与 Issue 标题「ListStaff 未返回」对应；需同步补只读 `display_name` |
| F4 | S1 展示名解析单一 owner 已落地（#3299 done）：`services.ResolveDisplayName(user, orgNickname, audience)`（staff = 组织昵称→个人姓名→用户名；绝不回退个人昵称）与 `services.LoadTenantNicknames(db, tenantID, userIDs)`（批量、禁止 N+1）；表 `tenant_user_profiles(tenant_id, user_id, nickname)` 唯一键 `(tenant_id, user_id)` | `backend/services/display_name.go:34-104`、`backend/models/models.go:1603-1613` | 本单只消费解析器，不重写优先级/不回退个人昵称 |
| F5 | #3301 已落地：`GET /api/admin/staff/:id` 返回 `org_nickname`；`PUT /api/users/:id` 写 `tenant_user_profiles`（调用方 `tid`）；`StaffEdit.jsx` 回显/保存 `org_nickname`；`name` 仍是 `users.name` 个人姓名 | `backend/handlers/user_staff.go:1460-1485`、`:1833-1877`、`:2374`；`frontend-pc/src/pages/StaffEdit.jsx:72-110` | 写/回显链路正确，仅列表展示缺口；个人姓名语义不可污染 |
| F6 | PC 人员管理 `allColumns` 只有「姓名」列 `dataIndex: 'name'`，没有「展示名」列；编辑入口把列表 record 作为 `state.user` 传给 `StaffEdit`（`StaffEdit` 首屏以 `editingUser.name` 回填「姓名」并提交 `PUT /api/users/:id`） | `frontend-pc/src/pages/StaffManagement.jsx:589-600`、`:660-675`（编辑跳转）、`frontend-pc/src/pages/StaffEdit.jsx:36,72-76,86-110` | **写安全**：列表 `name` 必须保持个人姓名；展示名进入独立只读字段 `display_name`，不做前端拼接 |
| F7 | `toStaffMemberRow` 用 `...row` 透传响应字段，但未显式保障 `display_name` 与回退；`StaffManagement` 数据源文档行仍误写 `GET /api/admin/personnel` | `frontend-pc/src/utils/staffMembersView.js:218-244`、`docs/spec/ui/ui.md:3240-3248` | 需显式透传/归一 `display_name` 并同步 UI 文档口径 |
| F8 | `GET /api/staff/members` 已有列表结构：merchant_admin `anchors=[tid/oid(+商户 org)]`，site_admin/member 按 `scopedSiteIDs`，system/platform 只读全量；行租户可从 `users.tenant_id`、`merchant_members.tenant_id`、`site_members.tenant_id`、`technician_profiles.tenant_id` 推导 | `backend/handlers/staff_members.go:130-202`、`:254-320` | 展示名按请求/目标租户批量解析，跨租户不得串号（D3） |
| F9 | S4 #3302 仍 `status:holdon`（依赖 #3300 未 `status:done`，当前 `readyForConfirm`），其计划覆盖全部展示路径收敛；本单只做 Owner 验收反馈的人员管理列表缺口，不等待 #3302 | `gh issue view 3302 --json labels` → `status:holdon`；#3302 Accepted Plan | 本单不依赖未完成上游；与 #3302 重叠处以本单 `display_name` 只读字段契约为准（D1/D2） |
| F10 | 既有测试盲区：`staff_members_2386_test.go` / `staff_members_direct_2391_test.go` / `staff_members_iam_sub_3685_test.go` 只断言聚合/权限/角色，未断言 `display_name`；`frontend-pc/tests/` 无人员管理列表展示名测试 | `backend/handlers/staff_members_*_test.go`、`frontend-pc/tests/` | 需新增后端生产入口断言与 PC 真实 DOM/接线断言 |

## 1. Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 人员管理列表消费组织昵称/统一展示名解析（按本商户 `tenant_user_profiles`，无昵称回退个人姓名；跨商户互不影响） | `backend/handlers/staff_members.go` 的 `GET /api/staff/members` 每行新增只读 `display_name`：按请求/目标租户批量 `services.LoadTenantNicknames`（每租户一次，无 N+1）→ `services.ResolveDisplayName(..., services.AudienceStaff)`；`name` 保持 `users.name`；`backend/handlers/user_staff.go` 的 `ListStaff`（`GET /api/staff`）同样追加 `display_name`；共用 `backend/handlers/staff_display_name.go` 适配 helper（不重写解析优先级） |
| 列表可展示「展示名」（或在姓名列旁/下方区分组织昵称），保持个人「姓名」语义不被误改 | `frontend-pc/src/pages/StaffManagement.jsx` 在「姓名」列旁新增「展示名」列（`dataIndex: 'display_name'`，渲染 `displayName or record.name or '-'`）；「姓名」列继续 `dataIndex: 'name'` 显示个人姓名；编辑页仍以 `name` 回填/提交；`frontend-pc/src/utils/staffMembersView.js::toStaffMemberRow` 显式透传/归一 `display_name` |
| 清空组织昵称后恢复个人姓名 | R1 在删除 `tenant_user_profiles` 行后再次调用 `GET /api/staff/members`，断言 `display_name` 回退为个人姓名（不是个人昵称） |
| 补 API 返回字段与前端渲染测试（有组织昵称/无组织昵称回退/清空后恢复个人姓名） | 新增 `backend/handlers/staff_display_name_3778_test.go`（真实 PG + 生产 handler：有组织昵称、无昵称回退个人姓名且不回退个人昵称、清空回退、跨租户隔离、`GET /api/staff` 同步）；新增 `frontend-pc/tests/staffDisplayName-3778.test.mjs`（`toStaffMemberRow` 透传/回退 + `StaffManagement` 列接线 + 变异负例）；新增 `scripts/verify-3778-ui.mjs`（esbuild + headless Chromium 真实 DOM 渲染 `StaffManagement`，断言「展示名」列头、组织昵称值、个人姓名仍显示、无组织昵称回退）；`scripts/verify-3778.sh` 统一证据 runner |
| Core Update（核心文档同步） | `docs/spec/api/api.md` §10.18.9 响应示例/字段表追加只读 `display_name` 语义，并登记 `GET /api/staff` 同步追加；`docs/spec/ui/ui.md` 人员管理三视图新增「展示名」列口径并更正数据源为 `GET /api/staff/members`（先文档后代码） |

## 2. 实现设计（实现前锁定）

### 2.1 共用展示名适配 helper：新增 `backend/handlers/staff_display_name.go`

```go
// staffDisplayNameMap 批量解析工作场合展示名（AudienceStaff）。
//   - 按 tenantID 分组，每个租户最多调用一次 services.LoadTenantNicknames（禁止 N+1）；
//   - 每行调用 services.ResolveDisplayName(user, orgNick, services.AudienceStaff)；
//   - tenantForUser[user.ID] 为空时回退 fallbackTenant；两者都空则 orgNick=""（回退个人姓名）；
//   - LoadTenantNicknames 失败 → log.Printf("[StaffDisplayName] WARN: ...") 后该租户按 orgNick="" 回退，
//     不返回 500、不返回空串、不静默（Decision Lock D4）。
func staffDisplayNameMap(db *gorm.DB, tenantForUser map[string]string, fallbackTenant string, users []models.User) map[string]string
```

约束：
- 本文件**不得**出现 `u.Name` / `u.Nickname` 自写优先级拼接；解析优先级只来自 `services.ResolveDisplayName`。
- 租户归一使用 `isNilAttribution`（空串 / nil UUID / 纯空白视为缺失）。
- 失败回退仍调用 `ResolveDisplayName(user, "", services.AudienceStaff)`（→ 个人姓名 → 用户名），不得返回空串或 500。

### 2.2 后端实际 PC 列表：`backend/handlers/staff_members.go::List`（`GET /api/staff/members`）

1. `staffMemberRow` 新增只读字段 `DisplayName string \`json:"display_name"\``；`Name` 保持 `u.Name` 个人姓名，不改变其他字段/过滤/分页/权限/可见性。
2. 为推导目标租户，关系行结构补 `TenantID string \`gorm:"column:tenant_id"\`` 并在三条现有查询 select 中加 `tenant_id`/`sm.tenant_id`（不改 WHERE/JOIN 语义）：`staffMemberDirectRow`（`merchant_members.tenant_id`）、`staffMemberTechRow`（`technician_profiles.tenant_id`）、`staffMemberSiteRow`（`sm.tenant_id`）。
3. 组装 `tenantForUser`（每个 user 一个确定租户）：
   - `merchant_admin`、`site_admin`、`site_member`（有明确商户请求上下文）：统一 `displayTenant = tid`（`isNilAttribution` 时依次回退 `oid`、该用户 membership 的 `tenant_id`）；**不**用其它租户的 `users.tenant_id` 覆盖，避免跨商户串号。
   - `system_admin`、`platform_staff`（跨租户只读视图）：按行优先 `users.tenant_id` → direct membership tenant → site membership tenant → tech membership tenant；缺失时回退请求 `tid`/`oid`；全部缺失则解析 `display_name` 回退个人姓名，不猜租户。
4. 在既有关系查询之后、构造 `list` 之前调用一次 `staffDisplayNameMap(db, tenantForUser, fallbackTenant, usersFromBase)`；构造每行 `DisplayName` 写入 `display_name`。空结果列表路径不变（直接返回空列表）。
5. 不改 `description`/`name`/`user_id`/`merchant_role` 等既有字段语义；无新增路由/查询参数/错误码。

### 2.3 后端 `ListStaff`：`backend/handlers/user_staff.go`（`GET /api/staff`）

- 在 `ListStaff` 已有 `tenantID := middleware.GetTenantID(ctx)` 作用域内，用 `staffDisplayNameMap`（全行同一 `tenantID`）解析；在 `item := gin.H{...}` 追加只读 `"display_name": displayNames[user.ID]`；`"name": user.Name` 保持个人姓名。
- 不改筛选/分页/排序/站点归属/角色字段/权限；不新增路由。
- 若 `tenantID` 为空/nil UUID，`LoadTenantNicknames` 返回空 map（不查库），`display_name` 回退个人姓名（不静默猜测其它租户）。

### 2.4 PC 展示：`StaffManagement.jsx` + `staffMembersView.js`

1. `frontend-pc/src/utils/staffMembersView.js::toStaffMemberRow` 增加：
   `display_name: typeof row.display_name === 'string' ? row.display_name.trim() : ''`（响应已解析；空则交给列回退）。
2. `frontend-pc/src/pages/StaffManagement.jsx` 的 `allColumns` 在「姓名」列之前新增：
   ```jsx
   {
     title: '展示名',
     dataIndex: 'display_name',
     key: 'display_name',
     width: 160,
     ellipsis: true,
     render: (displayName, record) => displayName || record.name || '-'
   },
   ```
   「姓名」列保持 `dataIndex: 'name'`、原样渲染（个人姓名），不改为展示名；编辑跳转仍传 `record`（含个人 `name` 与只读 `display_name`），`StaffEdit.jsx` 不改。
3. 不在前端做 `nickname || name` 或其它回退逻辑（`docs/spec/api/api.md` §1.8 强制）；前端只渲染后端已解析字段，仅做空值显示回退。

### 2.5 测试与证据脚本

1. 新增 `backend/handlers/staff_display_name_3778_test.go`（遵守测试夹具契约：复用 `setupPersonnel2065` / `testfixtures` / `testutil.SetDB`，不 `gorm.Open`、不局部 DDL、不清表）：
   - `TestStaffMembersDisplayName3778`：seed `tenant_user_profiles` 行：`f.siteMemberA`（tenant `f.tid`）昵称 `组织甲`；并给 `f.siteMemberA` / `f.siteMemberB` 设 `users.nickname` 个人昵称以区分回退；调 `GET /api/staff/members?scope=all&page_size=50`（merchant_admin actor）：
     - `siteMemberA`：`display_name == "组织甲"`，`name == "网点A成员"`（个人姓名），且 `display_name != "网点A成员"`、`name != "个人昵称"`；
     - `siteMemberB`（无组织昵称）：`display_name == "网点B成员"`（个人姓名），**不是**个人昵称（`!= "个人昵称B"`）；
     - 删除 `tenant_user_profiles` 中 `siteMemberA` 的行后再请求：`display_name` 回退 `"网点A成员"`（清空恢复个人姓名）。
   - `TestStaffMembersDisplayNameTenantIsolation3778`：同一 `f.siteMemberA` 同时在 `f.tid`（组织昵称 `甲店昵称`）与 `f.otherTid`（组织昵称 `乙店昵称`）有成员关系（seed `tenant_user_profiles` 两行 + `merchant_members`/合法外键）；分别用 `f.tid` 与 `f.otherTid` 的 merchant_admin actor 请求 `/staff/members?scope=all&page_size=50`：A 列表 `display_name == "甲店昵称"` 且不含 `乙店昵称`；B 列表 `display_name == "乙店昵称"` 且不含 `甲店昵称`（负例：跨租户串号即 token=0）。
   - `TestListStaffDisplayName3778`：调用 `GET /api/staff` 生产 handler（`UserStaffHandler.ListStaff`，merchant_admin actor，`tenantID=f.tid`）：断言 `siteMemberA` 行 `display_name == "组织甲"`、`name == "网点A成员"`；`siteMemberB` 行 `display_name == "网点B成员"`（无昵称回退个人姓名）。
   - 测试日志用 `t.Logf("R1_<NAME>=1")`（token 先输出再断言，红时仍可读）；顶层恰 3 个 `--- PASS:`。
2. 新增 `frontend-pc/tests/staffDisplayName-3778.test.mjs`（Node 22 `node --test`）：
   - 纯函数：`toStaffMemberRow({ user_id:'u1', name:'张三', display_name:'东城店张三' })` 保留 `display_name` 与个人 `name`；`display_name` 缺失/空白 → `''`（列回退 `name`）；输出 `R3_PC_PURE_FN_PRESERVE=1`。
   - 源码接线：读取 `StaffManagement.jsx` 断言存在 `title: '展示名'`、`dataIndex: 'display_name'`、`displayName || record.name` 且「姓名」列仍 `dataIndex: 'name'`；变异负例（把 `display_name` 从源码片段删除/改回只用 `name`）断言函数返回 false → `R3_PC_MUTATION_CAUGHT=1`；输出 `R3_PC_COLUMN_WIRING=1`。
   - 不声称 UI 行为（真实 DOM 由 R2 承担）。
3. 新增 `scripts/verify-3778-ui.mjs`（沿用 `scripts/verify-3492-ui.mjs` / `verify-3758-ui.mjs` 的 esbuild + headless Chromium 模式，不新增测试框架；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2 不静默 SKIP）：
   - 打包并真实渲染 `StaffManagement`（`MemoryRouter`），mock fetch：`/users/me` → `{business_role:'merchant_admin', site_id:'', site_name:''}`；`/staff/members` → 两行：`{user_id:'u-3778-a', name:'张三', display_name:'东城店张三', ...}` 与 `{user_id:'u-3778-b', name:'李四', display_name:'', ...}`（无组织昵称回退）；`/sites/tree` → `{list:[]}`；pending-count 等返回 20000。
   - 等待表格出现两行后断言：表头/文本含「展示名」与「姓名」；行 A 含 `东城店张三` 与 `张三`（个人姓名仍在，不是把姓名列改成组织昵称）；行 B 含 `李四` 回退；无 JS runtime error；输出 `R2_PC_DISPLAY_COLUMN_VISIBLE=1` `R2_PC_DISPLAY_VALUE_VISIBLE=1` `R2_PC_PERSONAL_NAME_VISIBLE=1` `R2_PC_FALLBACK_NAME_VISIBLE=1` `R2_PC_NO_JS_ERRORS=1` `R2_PC_RENDER_EXIT=0`。
4. 新增 `scripts/verify-3778.sh`（遵循 #3046，`source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh` 如需；`verify_lib_provenance 3778`，`verify_lib_finish 3778`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；dirty 排除 `docs/evidence/3778` 与 `tmp`；`r1|r2|r3|r4|all`）：
   - `r1`：`cd backend && go build ./...` + `go test ./handlers -run 'TestStaffMembersDisplayName3778|TestStaffMembersDisplayNameTenantIsolation3778|TestListStaffDisplayName3778' -count=1 -v` + `go test ./... -run '^$' -count=1`（编译冒烟，不跑全量实效）；产物 `docs/evidence/3778/R1-backend-display-name.txt`；tokens `R1_MEMBERS_ORG_NICKNAME_SHOWN=1` `R1_MEMBERS_PERSONAL_NAME_KEPT=1` `R1_MEMBERS_FALLBACK_PERSONAL_NAME=1` `R1_MEMBERS_NOT_PERSONAL_NICKNAME=1` `R1_MEMBERS_CLEARED_FALLBACK=1` `R1_STAFF_LIST_ORG_NICKNAME_SHOWN=1` `R1_STAFF_LIST_PERSONAL_NAME_KEPT=1` `R1_TENANT_A_DISPLAY=1` `R1_TENANT_B_DISPLAY=1` `R1_TENANT_ISOLATION=1` `R1_BUILD_EXIT=0` `R1_TARGETED_TEST_EXIT=0` `R1_COMPILE_SMOKE_EXIT=0` `R1_CASES_PASSED=3`。
   - `r2`：`heavy node scripts/verify-3778-ui.mjs`；产物 `docs/evidence/3778/R2-pc-display-render.txt`；tokens `R2_PC_DISPLAY_COLUMN_VISIBLE=1` `R2_PC_DISPLAY_VALUE_VISIBLE=1` `R2_PC_PERSONAL_NAME_VISIBLE=1` `R2_PC_FALLBACK_NAME_VISIBLE=1` `R2_PC_NO_JS_ERRORS=1` `R2_PC_RENDER_EXIT=0`。
   - `r3`：Node 22 `cd frontend-pc && node --test tests/staffDisplayName-3778.test.mjs` + `./node_modules/.bin/eslint src/pages/StaffManagement.jsx src/utils/staffMembersView.js -f json`（统计 `no-undef=0`）+ `rm -rf dist && npm run build`；产物 `docs/evidence/3778/R3-pc-lint-build.txt`；tokens `R3_PC_PURE_FN_PRESERVE=1` `R3_PC_COLUMN_WIRING=1` `R3_PC_MUTATION_CAUGHT=1` `R3_PC_TESTS_EXIT=0` `R3_PC_ESLINT_EXIT=0` `R3_PC_ESLINT_NO_UNDEF=0` `R3_PC_BUILD_EXIT=0`。
   - `r4`：静态文档检查：`docs/spec/api/api.md` 含 `display_name` 字段语义与 `GET /api/staff` 说明；`docs/spec/ui/ui.md` 含「展示名」列与个人姓名保持说明；`bash scripts/api-endpoint-check.sh --check docs/evidence/3778/plan.md` 解析 `UNKNOWN=0`；产物 `docs/evidence/3778/R4-docs.txt`；tokens `R4_API_DOC_DISPLAY_NAME=1` `R4_API_DOC_LISTSTAFF_DISPLAY_NAME=1` `R4_UI_DOC_DISPLAY_COLUMN=1` `R4_ENDPOINT_UNKNOWN=0` `R4_DOC_CHECK_EXIT=0`。
5. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3778.sh all` 生成 R1–R4 产物、`docs/evidence/3778/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3778/pre-ready-3778.json`；`docs/evidence/3778/plan.md` 保存本计划。

### 被翻转的既有断言（语义变更强制清单）

- 无既有断言被翻转：既有 `staff_members_2386_test.go`、`staff_members_direct_2391_test.go`、`staff_members_iam_sub_3685_test.go`、`staffOrgNickname-3301.test.mjs`、`staffEditTechnician-3678.test.mjs` 保持成立（本单只追加只读 `display_name` 字段与新增 PC「展示名」列，不改既有 `name`/字段/权限/可见性/编辑回填语义）。

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态（baseline `origin/develop`） | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §10.18.9 响应示例/字段表只列 `name` 等，无 `display_name`；未提 `GET /api/staff` 列表的展示名字段 | §10.18.9 响应示例在 `name` 后加入 `"display_name"`；字段表新增 `display_name` 行：只读，工作场合解析（`ResolveDisplayName(AudienceStaff)`：组织昵称→个人姓名→用户名；未设/清空回退个人姓名；按请求商户租户解析，平台/系统管理员按目标租户；不得回退个人昵称），`name` 保持 `users.name` 个人姓名；并在 §10.18.9 增补 `GET /api/staff`（`ListStaff`）列表项同样追加只读 `display_name`（#3778），不新增端点、不改写/回显链路（仍归 #3301） | 响应契约新增只读字段与语义边界，前端/运维必须能区分 `name`（个人姓名、可写）与 `display_name`（只读展示名），防止再次把组织昵称写回 `users.name` |
| `docs/spec/ui/ui.md` | 人员管理三视图（`:3239-3248`）列清单只有「姓名」且数据源仍误写为旧路径 `admin/personnel`（缺 `/api` 前缀，实际为 `GET /api/staff/members`）；无列表展示名/组织昵称口径 | 在 `#### 人员管理三视图（#2065）` 增补 **#3778 列表展示名（display_name）**：列表数据源以 `GET /api/staff/members`（#2391 D1）为准（更正旧标注）；`/staff` 列表新增只读「展示名」列（取 `display_name`，按工作场合解析组织昵称→个人姓名；无/清空组织昵称回退个人姓名；前端不得自拼）；「姓名」列与编辑页 `name` 继续为个人姓名 `users.name`；跨商户互不影响 | 用户可见行为新增列与字段口径，必须有 UI 权威口径；旧文档数据源标注与代码不一致需同步消除漂移 |

> 与核心文档**无冲突**：不新增页面/路由，不改模型/表结构（`tenant_user_profiles` 由 #3299 建表），`docs/spec/api/api.md` §1.8 展示名解析口径已存在且本单只消费。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端 `GET /api/staff/members` 与 `GET /api/staff` 返回只读 `display_name`：staff 受众组织昵称优先、无昵称/清空回退个人姓名且不回退个人昵称、`name` 保持个人姓名、跨租户隔离 + 编译冒烟 | `backend/handlers/staff_members.go`、`backend/handlers/user_staff.go`、`backend/handlers/staff_display_name.go`、`backend/handlers/staff_display_name_3778_test.go`、`scripts/verify-3778.sh` | `bash scripts/verify-3778.sh r1`（`cd backend && heavy go build ./...` + `go test ./handlers -run 'TestStaffMembersDisplayName3778|TestStaffMembersDisplayNameTenantIsolation3778|TestListStaffDisplayName3778' -count=1 -v` + `go test ./... -run '^$' -count=1`） | 真实 PG 夹具：员工 A 有组织昵称「组织甲」、员工 B 无组织昵称但设个人昵称、员工 A 在租户 A/B 各有昵称、清空组织昵称后 | backend HTTP JSON（Go 接口测试，真实 PG） | `siteMemberA`：`display_name=组织甲` 且 `name=网点A成员`；`siteMemberB`：`display_name=网点B成员` 且不是个人昵称；清空后 `display_name=网点A成员`；A 列表为甲店昵称、B 列表为乙店昵称且互不出现；`GET /api/staff` 同步返回上述 `display_name` 与个人 `name`；`go build`/定向测试/编译冒烟 exit 0；tokens `R1_MEMBERS_ORG_NICKNAME_SHOWN=1` `R1_MEMBERS_PERSONAL_NAME_KEPT=1` `R1_MEMBERS_FALLBACK_PERSONAL_NAME=1` `R1_MEMBERS_NOT_PERSONAL_NICKNAME=1` `R1_MEMBERS_CLEARED_FALLBACK=1` `R1_STAFF_LIST_ORG_NICKNAME_SHOWN=1` `R1_STAFF_LIST_PERSONAL_NAME_KEPT=1` `R1_TENANT_A_DISPLAY=1` `R1_TENANT_B_DISPLAY=1` `R1_TENANT_ISOLATION=1` `R1_BUILD_EXIT=0` `R1_TARGETED_TEST_EXIT=0` `R1_COMPILE_SMOKE_EXIT=0` `R1_CASES_PASSED=3` | `bash scripts/verify-3778.sh r1` → `docs/evidence/3778/R1-backend-display-name.txt` |
| R2 PC 人员管理列表真实 DOM：可见「展示名」列显示 `display_name` 组织昵称，个人「姓名」列仍显示个人姓名，无组织昵称回退个人姓名，无 JS 错误 | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/utils/staffMembersView.js`、`scripts/verify-3778-ui.mjs`、`scripts/verify-3778.sh` | `bash scripts/verify-3778.sh r2`（esbuild + headless Chromium 真实 DOM 渲染 `StaffManagement`） | fixture 两行：A `name=张三, display_name=东城店张三`；B `name=李四, display_name=""`；mock `/users/me` merchant_admin、`/staff/members`、`/sites/tree` | PC `/staff` 真实 DOM | 页面文本含表头「展示名」与「姓名」；行 A 同时可见 `东城店张三` 与 `张三`；行 B 展示名回退可见 `李四`；无 JS runtime error；tokens `R2_PC_DISPLAY_COLUMN_VISIBLE=1` `R2_PC_DISPLAY_VALUE_VISIBLE=1` `R2_PC_PERSONAL_NAME_VISIBLE=1` `R2_PC_FALLBACK_NAME_VISIBLE=1` `R2_PC_NO_JS_ERRORS=1` `R2_PC_RENDER_EXIT=0` | `bash scripts/verify-3778.sh r2` → `docs/evidence/3778/R2-pc-display-render.txt` |
| R3 PC 行适配/列接线守卫（含变异负例）+ ESLint（no-undef=0）+ fresh 构建 | `frontend-pc/src/utils/staffMembersView.js`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/tests/staffDisplayName-3778.test.mjs`、`scripts/verify-3778.sh` | `bash scripts/verify-3778.sh r3`（Node 22 `node --test tests/staffDisplayName-3778.test.mjs` + ESLint 两文件 `-f json` + `npm run build`） | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules` 可用 | PC 源码守卫 + 构建 | `toStaffMemberRow` 保留 `display_name` 与个人 `name` 且缺省归一为空串；`StaffManagement.jsx` 有 `展示名`/`display_name` 列且「姓名」仍绑定 `name`；变异负例判红；tokens `R3_PC_PURE_FN_PRESERVE=1` `R3_PC_COLUMN_WIRING=1` `R3_PC_MUTATION_CAUGHT=1` `R3_PC_TESTS_EXIT=0` `R3_PC_ESLINT_EXIT=0` `R3_PC_ESLINT_NO_UNDEF=0` `R3_PC_BUILD_EXIT=0` | `bash scripts/verify-3778.sh r3` → `docs/evidence/3778/R3-pc-lint-build.txt` |
| R4 Core Update：`docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 同步 `display_name`/展示名列口径 + 端点登记检查 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3778.sh` | `bash scripts/verify-3778.sh r4`（静态 grep 锚点 + `scripts/api-endpoint-check.sh --check docs/evidence/3778/plan.md`） | fix commit 后干净工作树；文档已先于代码更新 | Core Docs（静态文档证据） | api.md 含 `display_name` 字段语义与 `GET /api/staff` 说明；ui.md 含「展示名」列与个人姓名保持口径；端点检查 `UNKNOWN=0`；tokens `R4_API_DOC_DISPLAY_NAME=1` `R4_API_DOC_LISTSTAFF_DISPLAY_NAME=1` `R4_UI_DOC_DISPLAY_COLUMN=1` `R4_ENDPOINT_UNKNOWN=0` `R4_DOC_CHECK_EXIT=0` | `bash scripts/verify-3778.sh r4` → `docs/evidence/3778/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | Go 生产 handler 定向测试（真实 PG）+ `go build ./...` + 包编译冒烟退出码（无 UI 行为声称） |
| R2 | render | esbuild + headless Chromium 真实 DOM 渲染 `StaffManagement`（含负例/回退与 JS 错误检查） |
| R3 | static | Node 22 `node --test` 源码接线 + 变异负例 + ESLint + fresh `npm run build` 退出码（无 UI 行为声称；UI 由 R2 承担） |
| R4 | static | Core Update 文档静态 grep + `api-endpoint-check.sh --check` `UNKNOWN=0`（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `setupPersonnel2065` 世界（真实 PG）+ `tenant_user_profiles`：`f.siteMemberA`(tid) 昵称 `组织甲`，`f.siteMemberB` 无昵称且 `users.nickname=个人昵称B`，`f.siteMemberA` 在 `otherTid` 昵称 `乙店昵称`；清空用例删除 `tenant_user_profiles` 行 | `bash scripts/verify-3778.sh r1`（`GET /api/staff/members?scope=all&page_size=50` → `StaffMembersHandler.List`；`GET /api/staff` → `UserStaffHandler.ListStaff`） | `docs/evidence/3778/R1-backend-display-name.txt`（provenance + tokens + `RESULT:`） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MEMBERS_ORG_NICKNAME_SHOWN=1` `R1_MEMBERS_PERSONAL_NAME_KEPT=1` `R1_MEMBERS_FALLBACK_PERSONAL_NAME=1` `R1_MEMBERS_NOT_PERSONAL_NICKNAME=1` `R1_MEMBERS_CLEARED_FALLBACK=1` `R1_STAFF_LIST_ORG_NICKNAME_SHOWN=1` `R1_STAFF_LIST_PERSONAL_NAME_KEPT=1` `R1_TENANT_A_DISPLAY=1` `R1_TENANT_B_DISPLAY=1` `R1_TENANT_ISOLATION=1` `R1_BUILD_EXIT=0` `R1_TARGETED_TEST_EXIT=0` `R1_COMPILE_SMOKE_EXIT=0` `R1_CASES_PASSED=3`；JSON 字段逐字断言 `display_name`/`name` | `display_name` 缺失或等于个人姓名（有组织昵称时）；`name` 被改成组织昵称；无组织昵称回退成个人昵称；清空后不回退个人姓名；租户 B 昵称出现在 A 列表或反之；编译/定向测试失败 → 对应 token 反向 |
| R2 | 真实 DOM fixture：`/users/me` merchant_admin；`/staff/members` 两行 `{user_id:u-3778-a,name:张三,display_name:东城店张三}` 与 `{user_id:u-3778-b,name:李四,display_name:""}` | `bash scripts/verify-3778.sh r2`（esbuild 打包 `StaffManagement` + headless Chromium `render(` 与 DOM 文本断言） | `docs/evidence/3778/R2-pc-display-render.txt`（provenance + tokens + `RESULT:`） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_PC_DISPLAY_COLUMN_VISIBLE=1` `R2_PC_DISPLAY_VALUE_VISIBLE=1` `R2_PC_PERSONAL_NAME_VISIBLE=1` `R2_PC_FALLBACK_NAME_VISIBLE=1` `R2_PC_NO_JS_ERRORS=1` `R2_PC_RENDER_EXIT=0`；DOM 文本含「展示名」「东城店张三」「张三」「李四」 | 页面缺少「展示名」列头；未显示 `东城店张三`；「姓名」列被替换为组织昵称导致个人 `张三` 不可见；无昵称行空白/显示 `-` 而非 `李四`；出现 JS runtime error → 对应 token=0 |
| R3 | fix commit 后干净工作树；Node 22；`staffMembersView.js`/`StaffManagement.jsx` 源码及变异负例片段（删除 `display_name` 绑定或改回只用 `name`）；`frontend-pc/node_modules` | `bash scripts/verify-3778.sh r3`（Node 22 `node --test tests/staffDisplayName-3778.test.mjs` + ESLint 两文件 `-f json` + `npm run build`） | `docs/evidence/3778/R3-pc-lint-build.txt`（provenance + tokens + `RESULT:`） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_PC_PURE_FN_PRESERVE=1` `R3_PC_COLUMN_WIRING=1` `R3_PC_MUTATION_CAUGHT=1` `R3_PC_TESTS_EXIT=0` `R3_PC_ESLINT_EXIT=0` `R3_PC_ESLINT_NO_UNDEF=0` `R3_PC_BUILD_EXIT=0` | `toStaffMemberRow` 丢弃 `display_name`；`StaffManagement.jsx` 缺「展示名」列/`display_name` 绑定或「姓名」列不再是 `name`；变异负例未被捕获；ESLint error/no-undef>0；`npm run build` 非 0 → 对应 token 反向 |
| R4 | fix commit 后干净工作树；更新后的 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`；本计划（含已登记端点） | `bash scripts/verify-3778.sh r4`（静态 grep 锚点 + `scripts/api-endpoint-check.sh --check docs/evidence/3778/plan.md`） | `docs/evidence/3778/R4-docs.txt`（provenance + tokens + `RESULT:`） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_API_DOC_DISPLAY_NAME=1` `R4_API_DOC_LISTSTAFF_DISPLAY_NAME=1` `R4_UI_DOC_DISPLAY_COLUMN=1` `R4_ENDPOINT_UNKNOWN=0` `R4_DOC_CHECK_EXIT=0` | api.md 缺 `display_name` 字段语义或 `GET /api/staff` 说明；ui.md 缺「展示名」列/个人姓名保持口径；端点检查 `UNKNOWN>0` → 对应 token=0 |

### Assertions

- headers：四条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3778`，`contract-tokens.sh --verify` 断言）。
- title/section order：api.md §10.18.9 响应示例/字段表含 `display_name`，并含 `GET /api/staff` 的 #3778 说明；ui.md 人员管理三视图段含「展示名」列与「姓名」仍为个人姓名说明。
- row count：R1 顶层 `--- PASS:` 恰 3 个；每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 14 token；R2 6 token；R3 7 token；R4 5 token（与 Evidence Contract 逐字一致）。
- language：接口字段名统一 `display_name`（snake_case），用户可见列标题为「展示名」/「姓名」，不新增 i18n key/不改既有中文文案。
- derived values：R1 的展示名全部来自 `services.ResolveDisplayName(..., services.AudienceStaff)`；`R1_CASES_PASSED` = 顶层 Go 测试通过数（3）；R3 的 `R3_PC_ESLINT_NO_UNDEF` = ESLint JSON 中 `no-undef` 计数（0）。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3778` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3778/R1-backend-display-name.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3778/R2-pc-display-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3778/R3-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3778/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3778.sh r1` | `docs/evidence/3778/R1-backend-display-name.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MEMBERS_ORG_NICKNAME_SHOWN=1` `R1_MEMBERS_PERSONAL_NAME_KEPT=1` `R1_MEMBERS_FALLBACK_PERSONAL_NAME=1` `R1_MEMBERS_NOT_PERSONAL_NICKNAME=1` `R1_MEMBERS_CLEARED_FALLBACK=1` `R1_STAFF_LIST_ORG_NICKNAME_SHOWN=1` `R1_STAFF_LIST_PERSONAL_NAME_KEPT=1` `R1_TENANT_A_DISPLAY=1` `R1_TENANT_B_DISPLAY=1` `R1_TENANT_ISOLATION=1` `R1_BUILD_EXIT=0` `R1_TARGETED_TEST_EXIT=0` `R1_COMPILE_SMOKE_EXIT=0` `R1_CASES_PASSED=3` | 14 个 token 取断言列值 | `display_name` 缺失或有昵称时不显示组织昵称；`name` 被改成组织昵称；无昵称回退个人昵称；清空后不回退个人姓名；跨租户串号；编译或定向测试失败；任一 token 非期望值 | dev |
| R2 | `bash scripts/verify-3778.sh r2` | `docs/evidence/3778/R2-pc-display-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_PC_DISPLAY_COLUMN_VISIBLE=1` `R2_PC_DISPLAY_VALUE_VISIBLE=1` `R2_PC_PERSONAL_NAME_VISIBLE=1` `R2_PC_FALLBACK_NAME_VISIBLE=1` `R2_PC_NO_JS_ERRORS=1` `R2_PC_RENDER_EXIT=0` | 6 个 token 取断言列值 | 缺「展示名」列头；未显示组织昵称；个人姓名不可见/被组织昵称替换；无昵称未回退个人姓名；JS runtime error；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3778.sh r3` | `docs/evidence/3778/R3-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_PC_PURE_FN_PRESERVE=1` `R3_PC_COLUMN_WIRING=1` `R3_PC_MUTATION_CAUGHT=1` `R3_PC_TESTS_EXIT=0` `R3_PC_ESLINT_EXIT=0` `R3_PC_ESLINT_NO_UNDEF=0` `R3_PC_BUILD_EXIT=0` | 7 个 token 取断言列值 | `toStaffMemberRow` 丢弃 `display_name`；列未接 `display_name` 或「姓名」列不再用 `name`；变异负例未捕获；ESLint no-undef>0 或 exit 非 0；`npm run build` 非 0；任一 token 非期望值 | dev |
| R4 | `bash scripts/verify-3778.sh r4` | `docs/evidence/3778/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_API_DOC_DISPLAY_NAME=1` `R4_API_DOC_LISTSTAFF_DISPLAY_NAME=1` `R4_UI_DOC_DISPLAY_COLUMN=1` `R4_ENDPOINT_UNKNOWN=0` `R4_DOC_CHECK_EXIT=0` | 5 个 token 取断言列值 | api.md 缺 `display_name`/`GET /api/staff` 说明；ui.md 缺「展示名」列口径；端点检查 `UNKNOWN>0`；任一 token 反向 | dev |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 人员管理列表设置组织昵称后仍只显示个人姓名 | PC `/staff` 打开列表，后端已写 `tenant_user_profiles` | 实际数据源 `GET /api/staff/members` 的 `staffMemberRow` 无 `display_name`，未调 `ResolveDisplayName`（Issue 正文误指向 `ListStaff`） | `staff_members_2386_test.go` 只断言聚合/权限，不断言展示名字段 | `GET /api/staff`（ListStaff）、`GET /api/admin/personnel`（S4 #3302 管辖） | 后端响应装配层（`staff_members.go` + `user_staff.go`） | 修复前 R1 断言 `display_name` 缺失/无组织昵称值失败；修复后 `display_name=组织甲` | R1 生产 handler 真实 PG 测试持续断言；D1 记录真实数据源 |
| `ListStaff` 返回项缺少展示名（Issue 标题声称） | 其他调用方调用 `GET /api/staff` 列表 | `ListStaff` `item` map 只放 `name: user.Name`，无 `display_name` | 既有 handler 测试未断言展示名 | 同类手写 `gin.H` 列表响应（如人员管理其他视图由 #3302 收敛） | 后端响应装配层（`user_staff.go`） | 修复前 R1 `GET /api/staff` 断言 `display_name` 缺失失败；修复后为 `组织甲` 且 `name` 仍个人姓名 | R1 同时覆盖 `/api/staff` 与 `/api/staff/members` |
| 把组织昵称写入 `users.name` 导致编辑页保存污染个人姓名 | 列表直接改 `name` 字段或 `StaffManagement` 用组织昵称回填编辑页 | 列表 record 被 `location.state.user` 传给 `StaffEdit`，其表单以 `name` 回填并 `PUT /api/users/:id` 提交 | 既有 #3301 测试只覆盖编辑页本身，未覆盖列表字段与编辑回填共享 record 的写安全 | 其它把展示名直接覆盖 `name` 的列表响应（#3302 D2 已列为 REJECT 形态） | 契约层：`name` 个人姓名 + 只读 `display_name` | 修复后 R1 断言 `name == 网点A成员`（不是 `组织甲`）；R2 断言页面同时显示个人姓名与展示名；若把 `name` 改成组织昵称 → R1 token=0 | D2 锁定写安全；R1/R2 负例持续守卫 |
| 无组织昵称时回退到个人昵称（违反工作场合口径） | 员工 `users.nickname` 非空但该商户未设组织昵称 | 若实现自写 `nickname or name`，工作场合会泄漏个人昵称 | 既有 S1 单测覆盖解析器，但列表 handler 未接解析器 | `GET /api/staff/members`、`GET /api/staff` 两处展示 | 后端统一调用 `services.ResolveDisplayName(AudienceStaff)` | 修复后 R1 断言 `siteMemberB` `display_name=网点B成员`（`users.nickname=个人昵称B` 不得出现）；若回退昵称 → 该 token 变 0（非 1） | R1 专门 seed 个人昵称与姓名不同并断言 |
| 清空组织昵称后列表仍显示旧昵称 | 管理员在编辑页清空 `org_nickname` 后返回列表 | 列表若缓存旧值或在写侧未删除 `tenant_user_profiles` 行 | #3301 测试覆盖清空行删除，但未覆盖列表回退展示 | 列表展示层 + S1 读装载 | 后端实时读 `tenant_user_profiles` + `ResolveDisplayName` | 修复后 R1 删除行后再次请求断言 `display_name` 回退个人姓名 | R1 清空用例 + 实时装载（无缓存） |
| 跨商户同一用户显示到另一商户的组织昵称 | 同一用户同时属于商户 A/B，A 管理员打开列表 | 若用 `users.tenant_id` 或全局首个 profile 而非请求租户 | 既有列表测试未 seed 同用户双租户昵称 | `GET /api/staff/members` 的 merchant/site/system 分支、`GET /api/staff` | 后端租户作用域解析 helper（per-tenant `LoadTenantNicknames`） | 修复后 R1 断言 A 列表为 `甲店昵称` 且不含 `乙店昵称`，B 反之；串号 → 该 token 变 0（非 1） | D3 租户策略 + R1 双租户负例 |
| 列表每行查一次组织昵称导致 N+1 性能退化 | 人员管理列表 20+ 行，逐行查 `tenant_user_profiles` | 若在循环内直查 profile 表 | 既有测试只断言结果，不统计查询次数 | 未来 #3302 其他列表展示路径也需批量 | 后端 `LoadTenantNicknames` 按租户一次批量装载 | R1 通过共享 helper 实现（代码评审 + 单租户一次查询），无逐用户查询；helper 内禁止 per-user 查询（契约约束） | Decision Lock D3 + helper 设计（按 tenant 分组一次装载） |
| 文档/字段契约漂移：Issue 标题写 `org_nickname`、代码实际 `/staff/members`、文档写 `/admin/personnel` | 复核 Issue/文档与实现时 | 历史文档未随 #2391 数据源切换更新；Issue 按猜测路径描述；直接返回裸 `org_nickname` 会诱导前端自拼 | 既有测试不检查文档与端点路径 | `docs/spec/api/api.md` §10.18.9、`docs/spec/ui/ui.md` 人员管理三视图 | 文档 + 字段契约（只读 `display_name`）+ 端点核对 | R4 断言 api.md/ui.md 锚点与 `UNKNOWN=0`；缺文档 → 对应 token=0 | Core Update 先文档后代码 + D1/D2 记录口径 + R4 守卫 |

## Dependencies

无

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3778 正文（现象/期望：人员管理列表消费组织昵称/统一展示名解析，展示名与个人姓名区分，补 API 字段与前端测试）；② 展示解析唯一 owner：`backend/services/display_name.go`（`ResolveDisplayName` / `LoadTenantNicknames`，#3299 done）与 `AGENTS.md` / `docs/spec/api/api.md` §1.8 口径；③ 列表真实数据源：`frontend-pc/src/pages/StaffManagement.jsx:186`（`GET /api/staff/members`）与 `backend/handlers/staff_members.go:107`（`StaffMembersHandler.List`），`backend/handlers/user_staff.go:37`（`ListStaff` = `GET /api/staff`）；④ 写入口/编辑回填安全：`backend/handlers/user_staff.go:1460-1485`（`org_nickname` 回显）与 `frontend-pc/src/pages/StaffEdit.jsx:36,72-110`（`name` 回填/提交 `PUT /api/users/:id`）；⑤ 表结构：`backend/models/models.go:1606-1613`（`tenant_user_profiles`，#3299 已建）；⑥ 文档真值：`docs/spec/api/api.md:8708-8785`（§10.18.9）、`docs/spec/ui/ui.md:3239-3270`。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop`=`7a9b3bc0f`；`git grep -n "ResolveDisplayName\\|LoadTenantNicknames" origin/develop -- backend` 确认仅 #3299/#3300 已存在、列表 handler 未接入；`git grep -n "staffMembersApi.list\\|GET /api/staff" origin/develop -- frontend-pc/src backend/main.go` 确认 PC 列表实际走 `/api/staff/members`，`ListStaff` 为 `/api/staff`；若 `/work` 发现基线漂移或 #3302 已先改动同一文件，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改路由，仅向既有响应追加只读字段）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/staff/members` | `backend/main.go:254`；`handlers.StaffMembersHandler.List` | 响应行追加只读 `display_name`（真实 PC 人员管理列表数据源） |
| `GET /api/staff` | `backend/main.go:543`；`handlers.UserStaffHandler.ListStaff` | 响应项追加只读 `display_name`（Issue 标题 `ListStaff`） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3778/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 仅只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Go 编译/测试、Node/npm/eslint/build/全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。盲区：frontend-pc 无 jsdom/vitest/@testing-library，R2 使用 esbuild + headless Chromium 真实 DOM（Chromium 缺失 exit 2，不静默 SKIP）；R3 源码守卫仅锁定接线，不替代 R2；R1 使用 `testfixtures.SetupTestDB` 真实 PostgreSQL 夹具。
- **执行顺序**：先更新 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`（Core Update）→ 新增 `backend/handlers/staff_display_name.go` 并接入 `staff_members.go` / `user_staff.go` → 新增 Go 测试、PC 测试、`scripts/verify-3778-ui.mjs`、`scripts/verify-3778.sh` → 先文档后代码、fix commit 后干净 worktree 运行 `bash scripts/verify-3778.sh all` 生成 R1–R4 产物、`docs/evidence/3778/evidence.json`、`docs/evidence/3778/pre-ready-3778.json`（`docs/evidence/3778/plan.md` 保存本计划）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 真实列表数据源 = `GET /api/staff/members`；Issue 标题中的 `ListStaff` 对应 `GET /api/staff`，两者都补只读 `display_name`；不改路由/查询参数 | Architect（baseline 只读核对 F1/F3） | 已锁定：R1 覆盖两端点；`api-endpoint-check --check` 含两条已注册端点 | 若实施发现 PC 列表另有数据源 → `root_cause: plan_gap` 回 Architect，不静默改路由 |
| D2 字段口径：`name` 保持个人姓名（`users.name`，可写、编辑页回填/提交源）；新增只读 `display_name`（`AudienceStaff` 解析结果：组织昵称→个人姓名→用户名）；列表**不**返回裸 `org_nickname`、前端不得自拼 `nickname or name`；「展示名」独立列，不替换「姓名」列 | Architect（#3299/§1.8 单一解析 owner + #3301 写安全 + Owner 反馈「姓名列显示个人姓名是正确的」） | 已锁定：R1 断言 `name` 与 `display_name` 同时正确；R2 断言页面同时展示展示名与个人姓名；前端只做空值显示回退 | 若要求返回裸 `org_nickname` 或把 `name` 改成组织昵称 → 属规格变更，回 Architect 改合同 |
| D3 租户解析：商户/网点角色用请求租户（`tid`，缺失回退 `oid`/membership）；平台/系统管理员按行目标租户（`users.tenant_id`→membership tenant→请求租户）；一律按租户分组一次 `LoadTenantNicknames`（禁止 N+1），无租户则回退个人姓名 | Architect（`docs/spec/api/api.md` §1.8 多租户隔离 + #3302 D4） | 已锁定：R1 双租户负例断言隔离；helper 内按 tenant 分组一次装载 | 无法判定租户 → 回退个人姓名并在 WARN 记录，不猜租户 |
| D4 展示名装载失败：`LoadTenantNicknames` 返回 error → `log.Printf("[StaffDisplayName] WARN: ...")` 后按 `orgNick=""` 经 `ResolveDisplayName` 回退个人姓名；不返回 500、不返回空串、不静默 | Architect（既有展示 helper 口径 + AGENTS 禁止静默吞错） | 已锁定：`staff_display_name.go` 明确 WARN；R1 正常路径断言回退结果非空 | 若审计要求 500 → 另立 Issue 统一展示失败语义 |
| D5 PC 展示：新增「展示名」列 (`dataIndex: 'display_name'`，空值回退 `record.name`)，「姓名」列继续 `name`；R2 真实 DOM 断言两列/两值；R3 源码接线+变异负例；不新增测试依赖 | Architect（fontend-pc 无 jsdom，沿用 #3492/#3758 的 esbuild+Chromium 模式） | 已锁定：Out of Scope 明确不引入新框架；R2/R3 分工写入 Evidence Types | 若要求仅改「姓名」列（不新增列）→ 与 Owner 反馈冲突，回 Architect |
| D6 检查模块/标签：Tags = `bug, code:go, api-contract, doc`；selector 返回 5 模块（baseline 3 + `api-path-check` + `contract-check`），无未知标签；`checks_applied` 按此 5 文件写入；被 drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D7 验证范围：R1 后端定向测试（真实 PG）+ `go build ./...` + 包编译冒烟；R2 PC 真实 DOM 渲染；R3 PC 源码接线/变异负例 + ESLint + fresh build；R4 文档静态 + 端点检查；不跑全量 `go test ./...` 实效/全量 pre-ready 作为行级命令 | Architect（#70 验证层级 + #2651 吞吐规则） | 已锁定：R1–R4 token 集合与命令；全量回归交给批次 gate | 无 |

## Out of Scope

- **不**改 `/api/admin/personnel`（人员管理三视图/直属成员管理）及其它展示路径（订单/工单/日志/审计/技师等）；这些属 S4 #3302 的全量收敛范围（当前因 #3300 未 `status:done` 保持 `holdon`），本单只修 Owner 验收反馈的人员管理列表（`GET /api/staff/members` + `GET /api/staff`）。
- **不**改组织昵称写入/编辑/回显链路（`PUT /api/users/:id`、`GET /api/admin/staff/:id`、`StaffEdit.jsx`、`wechat_bind`/合并链路 #3300/#3301）；**不**改 `users.name`/`users.nickname`/IAM 账户名；**不**改表结构/模型/迁移（`tenant_user_profiles` 已由 #3299 建表）。
- **不**新增/修改路由、HTTP 方法、权限门控、分页/排序/过滤/可见性谓词或错误码；`keyword` 搜索仍按既有 `users.name/username/email/phone`，不扩展按组织昵称搜索。
- **不**改移动端（`frontend-mobile/**`）、顾客视角展示、`docs/cases/**`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无跨端差异）。
- **不**引入新前端测试框架/依赖（无 vitest/jsdom/@testing-library），不运行全量 Go 测试实效/全量 `npm run smoke`/全量 pre-ready 作为行级命令。

### Workload

- Size: M
- Basis: 3 个后端文件（新增 helper + 修改 `staff_members.go`/`user_staff.go`）+ 2 个 PC 产品文件（`StaffManagement.jsx`/`staffMembersView.js`）+ 2 份 Core Update 文档 + 1 个 Go 测试 + 1 个 PC 测试 + 2 个证据脚本（`verify-3778-ui.mjs`/`verify-3778.sh`）+ 4 条持久证据产物 + 持久 gate；无模型/迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现与 Core Update：

- `backend/handlers/staff_display_name.go`
- `backend/handlers/staff_members.go`
- `backend/handlers/user_staff.go`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/utils/staffMembersView.js`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

测试与证据 runner：

- `backend/handlers/staff_display_name_3778_test.go`
- `frontend-pc/tests/staffDisplayName-3778.test.mjs`
- `scripts/verify-3778-ui.mjs`
- `scripts/verify-3778.sh`

证据与报告：

- `docs/evidence/3778/R1-backend-display-name.txt`
- `docs/evidence/3778/R2-pc-display-render.txt`
- `docs/evidence/3778/R3-pc-lint-build.txt`
- `docs/evidence/3778/R4-docs.txt`
- `docs/evidence/3778/plan.md`
- `docs/evidence/3778/evidence.json`
- `docs/evidence/3778/pre-ready-3778.json`

*Model: deepseek-v4.1-flash*

