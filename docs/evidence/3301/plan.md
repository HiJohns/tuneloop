## Accepted Plan (Rev 1)

Issue: #3301 — [Sub-task of #3297] S3 人员管理编辑组织昵称（本商户生效）
Checks-Index: v1

Tags: code:go, doc, api-contract

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,api-contract" --files "backend/handlers/user_staff.go,frontend-pc/src/pages/StaffEdit.jsx,frontend-pc/src/utils/staffOrgNickname.js,frontend-pc/tests/staffOrgNickname-3301.test.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> 选择器触发 `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃模块统一记 `SKIP:CHECK_NOT_SELECTED`，其硬要求由 `AGENTS.md` 既有规则承载（无新迁移/新枚举、展示失败不得静默、核心文档单一口径、前端流程可达）。
> 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`code:go` / `doc` / `api-contract` 均在 `prompts/checks/index.tsv` 注册）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|diff|grep` / `sed` / `awk` / `ls` / `bash scripts/work_deps.sh --lint-decl` / `bash scripts/api-endpoint-check.sh`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R1–R4）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（origin/develop `e7217e1f4`，只读核对）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 依赖的 S1 仍是待办 | `gh issue view 3299 --json labels` → `status:todo` | 本单 plan 可锁定，但 `/work` 必须等 `#3299` `status:done` 才开工（`## Dependencies`） |
| S1 契约（本单唯一消费面） | `#3299` 正文「数据模型」 | 表 `tenant_user_profiles(id, tenant_id, user_id, nickname varchar(64), created_at, updated_at)`，唯一键 `(tenant_id, user_id)`；本单**不自建表、不改表** |
| 管理入口路由已注册 | `backend/main.go:529`（`GET /api/admin/staff/:id`，`SysPermUserList`）、`backend/main.go:530`（`PUT /api/users/:id`，`SysPermUserUpdate`） | 本单**不新增路由**；`bash scripts/api-endpoint-check.sh --check` 对这两条返回 `OK` |
| 写入口 handler | `backend/handlers/user_staff.go:1525`（`UpdateUser`）；请求体结构体 `:1556-1563`；`updates` 组装 `:1657-1673` | 新增可选字段只扩结构体与校验，不动既有 name/phone/email/position/site/role 分支 |
| 读入口 handler | `backend/handlers/user_staff.go:1332`（`GetStaffUser`）；响应 `:1422-1448`（`name`/`nickname`/`role`/`site_id`…） | 本单只新增只读 `org_nickname` 字段，既有字段语义不变 |
| 租户/归属判定工具 | `backend/handlers/personnel.go:475`（`nilUUIDLiteral`）、`:487`（`isNilAttribution`） | 租户上下文为空/ nil UUID 必须显式拒绝，不静默跳过 |
| 审计写入 | `backend/handlers/audit_helper.go:22`（`writeAuditLog`）；既有调用样例 `backend/handlers/user_staff.go:1853`（`user.role_update`） | 复用共享 helper，不新写第二套审计 |
| PC 编辑页 | `frontend-pc/src/pages/StaffEdit.jsx:72`（`setFieldsValue`）、`:82`（`handleSubmit`）、`:86`（`payload`）、`:146`（`Form`）、`:147`（姓名项） | 新增「组织昵称（本商户）」表单项；`name` 语义保持个人姓名 |
| PC API 客户端 | `frontend-pc/src/services/api.js:510`（`staffApi.updateUser` → `PUT /api/users/:id`）、`:506`（`staffApi.getUser` → `GET /api/admin/staff/:id`） | 无新增调用路径 |
| 文档锚点 | `docs/spec/api/api.md:7822`（§10.18.6 by-id 可见性）、`:9270`（`site_id` 语义）；`docs/spec/ui/ui.md:2820`（人员管理三视图） | 本单在两处追加 `org_nickname` 口径 |
| PC 无组件测试运行器 | `frontend-pc/package.json:6-12` 无 `test` 脚本；无 `vitest`/`jsdom`/`@testing-library`；但 `vite`/`react-dom`/`antd` 已在依赖中 | 渲染证据用 Vite SSR + `react-dom/server`（`node --test`，Node 22），**不新增依赖** |
| 个人资料不得被污染 | `#3300` 非目标「不得改写 `users.name` / `users.nickname` / IAM 账户名」；`#3299` 组织昵称只存 `tenant_user_profiles` | R1 用负例断言 `users.name` / `users.nickname` 前后逐字一致 |
| S4 已接受计划把编辑页回显派给本单 | `docs/evidence/3302/plan.md:45`（「`name` 保持个人姓名；组织昵称回显由 #3301(S3) 字段承担」） | 本单在 `GetStaffUser` 新增只读 `org_nickname`（见 D3） |

## 1. 实现设计

### 1.1 后端写入口（`UpdateUser`，唯一实现）

请求体结构体新增：

```go
OrgNickname *string `json:"org_nickname"` // nil = 未提交（不改）；"" = 清除；非空 = 设置
```

- 用 **指针** 区分「未提交」与「清空」；缺字段时**不得**清空既有昵称（数据丢失负例 R1）。
- 处理顺序：`loadVisibleStaffUser`（可见性/404）→ 绑定 → **校验**（1.2）→ 既有冲突/角色/网点逻辑 → `users` 更新 → **本单 transaction**（1.4）。
- **不**写 `users.name` / `users.nickname`；**不**调 IAM；**不**改 `respData` 结构（仅可选追加 `org_nickname` 见 1.5）。

### 1.2 校验（在任何写之前，显式 400，禁止截断）

| 输入 | 结果 |
|---|---|
| 字段缺失（`nil`） | 不处理 |
| `""` | 清除该租户昵称（删除行） |
| trim 后非空且 rune 数 ≤ 64 | 接受（保存 trim 后的值） |
| trim 后 rune 数 > 64 | `400` + `code=40002` + `error=org_nickname_too_long` + 中文 `组织昵称最多 64 个字符` |
| 原值非空但 trim 后为空（纯空白） | `400` + `40002` + `error=org_nickname_invalid` |
| 含 Unicode 控制字符（`unicode.IsControl`） | `400` + `40002` + `error=org_nickname_invalid` |
| 租户上下文为空 / nil UUID | `400` + `40001` + `error=org_nickname_tenant_required` |

`error` 字段是机器码；`code` 沿用仓库既有 400xx 语义（`40002` 参数非法、`40001` 缺少前置）。校验必须发生在 `updates` 写入与 profile 写之前，保证 400 不产生半成品状态。

### 1.3 租户作用域

- 写入键 = `(middleware.GetTenantID(ctx), userID)`，即「调用方所在商户」；这是本单「只影响本商户」的唯一实现方式。
- 调用方无商户租户（空 / nil UUID）→ 1.2 的 `40001` 显式拒绝，不静默跳过、不回退目标用户租户。平台/namespace 管理员在没有商户 `tid` 时不能设置商户昵称（跨租户展示解析属 S4 D4）。
- 同一用户可在多个租户各有行；同一用户在两个商户各有一套昵称互不覆盖（R3）。

### 1.4 写入 + 审计（单事务）

```go
if req.OrgNickname != nil {
    nickname := strings.TrimSpace(*req.OrgNickname)
    err := db.Transaction(func(tx *gorm.DB) error {
        old := ""
        if err := tx.Raw(`SELECT nickname FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?`,
            tenantID, userID).Scan(&old).Error; err != nil {
            return err
        }
        if old == nickname {
            return nil // 幂等：不写、不审计
        }
        if nickname == "" {
            if err := tx.Exec(`DELETE FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?`,
                tenantID, userID).Error; err != nil {
                return err
            }
        } else {
            if err := tx.Exec(`INSERT INTO tenant_user_profiles (id, tenant_id, user_id, nickname, created_at, updated_at)
                VALUES (?, ?, ?, ?, now(), now())
                ON CONFLICT (tenant_id, user_id) DO UPDATE
                SET nickname = EXCLUDED.nickname, updated_at = now()`,
                uuid.New().String(), tenantID, userID, nickname).Error; err != nil {
                return err
            }
        }
        writeAuditLog(tx, tenantID, middleware.GetUserID(ctx), "user.org_nickname_update", "user", userID,
            map[string]interface{}{"tenant_id": tenantID, "target_user_id": userID, "from": old, "to": nickname})
        return nil
    })
    if err != nil {
        c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update organization nickname: " + err.Error()})
        return
    }
}
```

- 访问方式 = 显式列名的 raw SQL：不依赖 S1 的 Go 模型命名（D5），列/唯一键契约由 `#3299` 固定。
- 审计 action = `user.org_nickname_update`，details 含操作租户、目标用户、`from` → `to`；no-op（值相同）不写审计（R1 幂等）。
- 事务失败 → `50000` + 原始错误（不静默、不返回 200）。

### 1.5 读回显（编辑页唯一数据源）

`GetStaffUser`（`GET /api/admin/staff/:id`）响应对 `data` 追加：

```json
"org_nickname": "<调用方租户下的组织昵称；未设则空串>"
```

- 读取键 = `(middleware.GetTenantID(ctx), userID)`；与写入同源，不跨租户。
- 既有 `name` 仍是个人姓名（写安全：编辑页保存只把 `name` 写回 `users.name`）。
- `PUT /api/users/:id` 成功响应**不新增** `org_nickname`（保持既有响应结构）。

### 1.6 前端（`StaffEdit.jsx` + 纯函数 util）

新增 `frontend-pc/src/utils/staffOrgNickname.js`（无 React 依赖，`node --test` 可直测）：

```js
export const ORG_NICKNAME_MAX = 64
export function initialOrgNickname(user = {})      // 回显值：user.org_nickname || ''
export function buildOrgNicknameUpdate(values, user) // {changed, value}：trim 后与原值比较
```

`StaffEdit.jsx`：

1. `setFieldsValue` 增加 `org_nickname: initialOrgNickname(editingUser)`。
2. 在「姓名」之后新增：

```jsx
<Form.Item
  name="org_nickname"
  label="组织昵称（本商户）"
  extra="只影响本商户；留空则显示个人姓名"
>
  <Input placeholder="不填写则显示个人姓名" maxLength={ORG_NICKNAME_MAX} showCount />
</Form.Item>
```

3. `handleSubmit`：`const { changed, value } = buildOrgNicknameUpdate(values, editingUser)`；`changed` 时 `payload.org_nickname = value`，否则 `delete payload.org_nickname`（**未改动绝不提交**，避免管理员只改职位就把昵称清空）。既有 `site_id` 逻辑保持原样。

### 1.7 测试（真实 PG 测试库 + 生产入口）

新文件 `backend/handlers/user_org_nickname_3301_test.go`，复用 `setupPersonnel2065` / `actorOf` / `testutil.TestActor.InjectContext`；路由按 `:529/:530` 的真实 handler + `middleware.RequireSysPerm` 组装。

| 用例 | 覆盖 |
|---|---|
| `TestUpdateOrgNicknameSetClearAudit3301` | 设置 → 行写入、`users.name`/`nickname` 不变、审计 `from/to` 正确；重复同值 → 无第二条审计；清空 → 行删除 + 审计 `to=""` |
| `TestUpdateOrgNicknameOmittedUnchanged3301` | 只提交 name/position（无 `org_nickname`）→ 既有行保持、无新审计 |
| `TestUpdateOrgNicknameValidation3301` | 65 rune 拒绝 / 64 rune 通过 / 控制字符拒绝 / 纯空白拒绝；拒绝时 profile 与 users 均无写入 |
| `TestUpdateOrgNicknameTenantIsolation3301` | 同一用户在商户 A、B 各有成员关系；A 设「A店昵称」、B 设「B店昵称」→ 两行并存、各自详情回显各自值、A 行不被 B 覆盖；未设时详情 `org_nickname=""` |
| `TestUpdateOrgNicknamePermission3301` | 无 `user:update`(bit18) → `403/40303` 且无写入；有 bit18 → 200 |

前端新文件 `frontend-pc/tests/staffOrgNickname-3301.test.mjs`（Node 22 `node --test`）：

- 纯函数：未改动省略 / 改动提交 / 显式清空提交 `''` / 回显初值。
- **渲染**：`vite.createServer({ server: { middlewareMode: true }, appType: 'custom' })` + `ssrLoadModule('/src/pages/StaffEdit.jsx')` + `react-dom/server.renderToStaticMarkup`，用 `MemoryRouter` 传入 `state.user` 夹具；断言标记文本含「组织昵称（本商户）」与提示语，且「姓名」个人字段仍存在。无新增依赖，不使用字符串 grep 冒充渲染。

### 1.8 证据 runner `scripts/verify-3301.sh`

- `source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh`；每模式首行 `verify_lib_provenance 3301`，末段 `verify_lib_finish 3301 --dir docs/evidence/3301`。
- 重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host --`（host 锁；不包整批）。
- 环境：`TUNELOOP_TEST_DB=tuneloop_test_3301`、`POSTGRES_HOST=127.0.0.1` / `POSTGRES_PORT=15433`、`unset TUNELOOP_TEST_ALLOW_SKIP`（缺库必须红）、`PATH` 补 `/usr/local/go/bin` 与 Node 22。
- 模式：`r1|r2|r3` 跑 `cd backend && go test ./handlers -run '<selector>' -count=1 -v` + `gtg_verify_log`（零匹配/全 skip 即红）；`r4` 跑 `cd frontend-pc && node --test tests/staffOrgNickname-3301.test.mjs` + 文档锚点 grep + `api-endpoint-check.sh --check docs/evidence/3301/plan.md`。
- **对账两遍**：`verify_lib_finish` 校验整张合同，首遍兄弟产物未齐时先红；四模式各跑两遍后四条产物均 `RESULT: PASS`。

### 1.9 文档

- `docs/spec/api/api.md`：在 §10.18.6 之后新增「`PUT /api/users/:id` 的 `org_nickname`（#3301）」小节：入参（可选、≤64、空串清除、400 机器码）、作用域（调用方租户、只写 `tenant_user_profiles`、不写 `users.*`、不调 IAM）、审计 action；并登记 `GET /api/admin/staff/:id` 的只读 `org_nickname`。
- `docs/spec/ui/ui.md`：在 §3.10「人员管理三视图（#2065）」内新增编辑页字段说明：姓名 = 个人姓名（可写）；组织昵称（本商户）= `tenant_user_profiles.nickname`，只影响本商户，留空回退个人姓名；回显来源为 `GET /api/admin/staff/:id` 的 `org_nickname`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §10.18.6 只写 by-id 可见性；`PUT /api/users/:id` 的入参表无 `org_nickname`；未声明组织昵称的作用域 | 新增 `org_nickname` 入参规则/错误码/审计；登记 `GET /api/admin/staff/:id` 只读 `org_nickname`；声明「组织昵称只落 `tenant_user_profiles`，不改 `users.*`、不调 IAM」 | 前端/运维必须能区分 `name`（个人姓名）与 `org_nickname`（本商户），否则会误把组织昵称写回 `users.name`（#3300 红线） |
| `docs/spec/ui/ui.md` | 人员管理三视图只描述列表列与角色列，编辑页仅提「姓名」「角色」「职位」「归属网点」 | 编辑页新增「组织昵称（本商户）」字段与提示语；说明回显来源与留空回退 | 用户可见行为新增字段，必须有 UI 权威口径（design-doc-coverage） |

> 与核心文档**无冲突**：不新增页面/路由，不改 `users` 表，不改既有字段语义（`name` 仍是个人姓名）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 设置/清空组织昵称、审计 from→to、个人资料零污染、字段缺失不清空 | `backend/handlers/user_staff.go`、`backend/handlers/user_org_nickname_3301_test.go` | `bash scripts/verify-3301.sh r1` | 修后干净树 + 真实 PG 测试库；员工已有/无 profile 行两种 | backend（Go test，真实 PG） | `R1_ORG_NICKNAME_SET=1`、`R1_ORG_NICKNAME_CLEARED=1`、`R1_AUDIT_FROM_TO=1`、`R1_AUDIT_IDEMPOTENT=1`、`R1_USERS_NAME_UNCHANGED=1`、`R1_USERS_NICKNAME_UNCHANGED=1`、`R1_OMITTED_KEEPS_ORG_NICKNAME=1`、`R1_CASES_PASSED=2` | `docs/evidence/3301/R1-write-audit.txt` |
| R2 校验：超长拒绝、64 边界通过、控制字符/纯空白拒绝、拒绝时零写入 | `backend/handlers/user_staff.go`、`backend/handlers/user_org_nickname_3301_test.go` | `bash scripts/verify-3301.sh r2` | 修后干净树 + 真实 PG 测试库 | backend（Go test，真实 PG） | `R2_TOO_LONG_REJECTED=1`、`R2_BOUNDARY_64_ACCEPTED=1`、`R2_CONTROL_CHAR_REJECTED=1`、`R2_WHITESPACE_ONLY_REJECTED=1`、`R2_NOTHING_WRITTEN_ON_REJECT=1`、`R2_CASES_PASSED=1` | `docs/evidence/3301/R2-validation.txt` |
| R3 多租户隔离（同一用户两商户各一套昵称）+ 详情回显 + 权限 403 | `backend/handlers/user_staff.go`、`backend/handlers/user_org_nickname_3301_test.go` | `bash scripts/verify-3301.sh r3` | 修后干净树 + 真实 PG 测试库；A/B 商户各一 actor | backend（Go test，真实 PG） | `R3_TENANT_A_PREFILL=1`、`R3_TENANT_B_PREFILL=1`、`R3_TENANT_A_ROW_UNCHANGED=1`、`R3_TENANT_B_ROW_SEPARATE=1`、`R3_DETAIL_EMPTY_WHEN_UNSET=1`、`R3_NO_USER_UPDATE_PERM_403=1`、`R3_WITH_USER_UPDATE_PERM_OK=1`、`R3_CASES_PASSED=2` | `docs/evidence/3301/R3-isolation-permission.txt` |
| R4 PC 编辑页：字段渲染可见、回填初值、payload 仅在变化时携带、文档锚点、端点登记 | `frontend-pc/src/pages/StaffEdit.jsx`、`frontend-pc/src/utils/staffOrgNickname.js`、`frontend-pc/tests/staffOrgNickname-3301.test.mjs`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3301.sh r4` | 修后干净树（Node 22 + Vite SSR render；无 DB） | PC（render）+ 文档（static 锚点） | `R4_PAYLOAD_OMITS_UNCHANGED=1`、`R4_PAYLOAD_SENDS_CHANGED=1`、`R4_PAYLOAD_SENDS_CLEAR=1`、`R4_PREFILL_INITIAL_VALUE=1`、`R4_RENDER_ORG_FIELD_VISIBLE=1`、`R4_RENDER_PERSONAL_NAME_VISIBLE=1`、`R4_API_DOC_ANCHOR=1`、`R4_UI_DOC_ANCHOR=1`、`R4_ENDPOINT_UNKNOWN=0`、`R4_CASES_PASSED=6` | `docs/evidence/3301/R4-pc-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R4 | render | `react-dom/server` `renderToStaticMarkup`（Vite SSR 载入真实页面组件）断言字段可见；payload/回填为纯函数单测 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupPersonnel2065` 世界；员工 `siteMemberA` 先无 profile 行；请求体分别含 `org_nickname="张三（东城店）"` / 同值重复 / `org_nickname=""` / 不含该键 | `PUT /api/users/:id`（merchant_admin，`SysPermUserUpdate` 位图开启） | `docs/evidence/3301/R1-write-audit.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 同一世界；`org_nickname` 依次为 65 rune、64 rune、含 `\n`、纯空白 `"   "` | `PUT /api/users/:id` | `docs/evidence/3301/R2-validation.txt` |
| R3 | 同一用户在商户 A、商户 B 各有 `site_members` 关系；A/B 两个 merchant_admin actor；另有无 bit18 的 actor | `PUT /api/users/:id`、`GET /api/admin/staff/:id` | `docs/evidence/3301/R3-isolation-permission.txt` |
| R4 | `StaffEdit` 渲染夹具 `{id,name:"张三",email,phone,site_id,role,org_nickname:"东城店张三"}`；payload 夹具覆盖未改动/改动/清空 | `node --test`（Vite SSR 载入真实页面） | `docs/evidence/3301/R4-pc-docs.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- title/section order：R4 断言 `api.md` 出现 `org_nickname` 小节锚点且 `ui.md` 出现「组织昵称（本商户）」锚点；锚点缺失即 FAIL。
- row count：R1 恰 2 个顶层用例 `--- PASS`；R2 恰 1 个；R3 恰 2 个；R4 `node --test` 恰 6 个 `pass`（`gtg_verify_log` / `# pass` 计数，零匹配/全 skip 即 FAIL）。
- ID set：R1 `{R1_ORG_NICKNAME_SET, R1_ORG_NICKNAME_CLEARED, R1_AUDIT_FROM_TO, R1_AUDIT_IDEMPOTENT, R1_USERS_NAME_UNCHANGED, R1_USERS_NICKNAME_UNCHANGED, R1_OMITTED_KEEPS_ORG_NICKNAME, R1_CASES_PASSED}`；R2 `{R2_TOO_LONG_REJECTED, R2_BOUNDARY_64_ACCEPTED, R2_CONTROL_CHAR_REJECTED, R2_WHITESPACE_ONLY_REJECTED, R2_NOTHING_WRITTEN_ON_REJECT, R2_CASES_PASSED}`；R3 `{R3_TENANT_A_PREFILL, R3_TENANT_B_PREFILL, R3_TENANT_A_ROW_UNCHANGED, R3_TENANT_B_ROW_SEPARATE, R3_DETAIL_EMPTY_WHEN_UNSET, R3_NO_USER_UPDATE_PERM_403, R3_WITH_USER_UPDATE_PERM_OK, R3_CASES_PASSED}`；R4 `{R4_PAYLOAD_OMITS_UNCHANGED, R4_PAYLOAD_SENDS_CHANGED, R4_PAYLOAD_SENDS_CLEAR, R4_PREFILL_INITIAL_VALUE, R4_RENDER_ORG_FIELD_VISIBLE, R4_RENDER_PERSONAL_NAME_VISIBLE, R4_API_DOC_ANCHOR, R4_UI_DOC_ANCHOR, R4_ENDPOINT_UNKNOWN, R4_CASES_PASSED}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_CASES_PASSED` = `--- PASS` 顶层用例数（2）；`R2_CASES_PASSED` = 1；`R3_CASES_PASSED` = 2；`R4_CASES_PASSED` = `node --test` 的 `# pass`（6）；`R4_ENDPOINT_UNKNOWN` = `api-endpoint-check.sh --check` 的 `UNKNOWN`（0）。
- negative：R1 若把组织昵称写进 `users.name` → `R1_USERS_NAME_UNCHANGED` 变 0；若缺字段被当清空 → `R1_OMITTED_KEEPS_ORG_NICKNAME` 变 0；R2 若静默截断 65 rune → `R2_TOO_LONG_REJECTED` 变 0；R3 若用调用方租户覆盖他人行 → `R3_TENANT_A_ROW_UNCHANGED` 变 0；R4 若未改动也提交 `org_nickname` → `R4_PAYLOAD_OMITS_UNCHANGED` 变 0，若删掉该字段 → `R4_RENDER_ORG_FIELD_VISIBLE` 变 0。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3301.sh r1 > docs/evidence/3301/R1-write-audit.txt 2>&1` | `docs/evidence/3301/R1-write-audit.txt` | `R1_ORG_NICKNAME_SET=1`、`R1_ORG_NICKNAME_CLEARED=1`、`R1_AUDIT_FROM_TO=1`、`R1_AUDIT_IDEMPOTENT=1`、`R1_USERS_NAME_UNCHANGED=1`、`R1_USERS_NICKNAME_UNCHANGED=1`、`R1_OMITTED_KEEPS_ORG_NICKNAME=1`、`R1_CASES_PASSED=2` | 全 `1`，`R1_CASES_PASSED=2` | 写 `users.name` → `R1_USERS_NAME_UNCHANGED` 变 0；清空未删行 → `R1_ORG_NICKNAME_CLEARED` 变 0；重复同值产生第二条审计 → `R1_AUDIT_IDEMPOTENT` 变 0；缺字段被当空清除 → `R1_OMITTED_KEEPS_ORG_NICKNAME` 变 0 | dev |
| R2 | `bash scripts/verify-3301.sh r2 > docs/evidence/3301/R2-validation.txt 2>&1` | `docs/evidence/3301/R2-validation.txt` | `R2_TOO_LONG_REJECTED=1`、`R2_BOUNDARY_64_ACCEPTED=1`、`R2_CONTROL_CHAR_REJECTED=1`、`R2_WHITESPACE_ONLY_REJECTED=1`、`R2_NOTHING_WRITTEN_ON_REJECT=1`、`R2_CASES_PASSED=1` | 全 `1`，`R2_CASES_PASSED=1` | 静默截断 65 rune → `R2_TOO_LONG_REJECTED` 变 0；拒绝后仍写行 → `R2_NOTHING_WRITTEN_ON_REJECT` 变 0；64 rune 被误拒 → `R2_BOUNDARY_64_ACCEPTED` 变 0 | dev |
| R3 | `bash scripts/verify-3301.sh r3 > docs/evidence/3301/R3-isolation-permission.txt 2>&1` | `docs/evidence/3301/R3-isolation-permission.txt` | `R3_TENANT_A_PREFILL=1`、`R3_TENANT_B_PREFILL=1`、`R3_TENANT_A_ROW_UNCHANGED=1`、`R3_TENANT_B_ROW_SEPARATE=1`、`R3_DETAIL_EMPTY_WHEN_UNSET=1`、`R3_NO_USER_UPDATE_PERM_403=1`、`R3_WITH_USER_UPDATE_PERM_OK=1`、`R3_CASES_PASSED=2` | 全 `1`，`R3_CASES_PASSED=2` | B 覆盖 A 行 → `R3_TENANT_A_ROW_UNCHANGED` 变 0；详情回显跨租户 → `R3_TENANT_A_PREFILL` 与 `R3_TENANT_B_PREFILL` 至少一个变 0；无 bit18 仍 200 → `R3_NO_USER_UPDATE_PERM_403` 变 0 | dev |
| R4 | `bash scripts/verify-3301.sh r4 > docs/evidence/3301/R4-pc-docs.txt 2>&1` | `docs/evidence/3301/R4-pc-docs.txt` | `R4_PAYLOAD_OMITS_UNCHANGED=1`、`R4_PAYLOAD_SENDS_CHANGED=1`、`R4_PAYLOAD_SENDS_CLEAR=1`、`R4_PREFILL_INITIAL_VALUE=1`、`R4_RENDER_ORG_FIELD_VISIBLE=1`、`R4_RENDER_PERSONAL_NAME_VISIBLE=1`、`R4_API_DOC_ANCHOR=1`、`R4_UI_DOC_ANCHOR=1`、`R4_ENDPOINT_UNKNOWN=0`、`R4_CASES_PASSED=6` | 全 `1`，`R4_ENDPOINT_UNKNOWN=0`，`R4_CASES_PASSED=6` | 未改动也提交 → `R4_PAYLOAD_OMITS_UNCHANGED` 变 0；清空未提交 `""` → `R4_PAYLOAD_SENDS_CLEAR` 变 0；删掉表单项 → `R4_RENDER_ORG_FIELD_VISIBLE` 变 0；文档无锚点 → `R4_API_DOC_ANCHOR` 或 `R4_UI_DOC_ANCHOR` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3301/R1-write-audit.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3301/R2-validation.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3301/R3-isolation-permission.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3301/R4-pc-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① 需求 = #3301 正文 + #3297 comment #3/#4（Owner 口径）；② 组织昵称存储/表结构 = `#3299` 正文（本单不建表）；③ 代码现状 = `origin/develop` 真身 + 本计划 §0 行号；④ 路由真值 = `backend/main.go`。
- **差异核对**：开工先 `git fetch origin --prune`；确认 `#3299` `status:done`，并 `git grep -n 'tenant_user_profiles' origin/develop -- backend` 命中 S1 的表/迁移/模型登记；若 `#3299` 未完成或表契约不同 → `/work` HOLD / `plan_gap`，不得先做局部补丁。
- **签名/表契约适配**：本单只用 raw SQL，不依赖 S1 的 Go 模型命名；若 S1 实际列名、唯一键或 `nickname` 长度不是 `(tenant_id,user_id)`/`varchar(64)` → `plan_gap` 回 Architect。
- **端点口径**：`bash scripts/api-endpoint-check.sh --check docs/evidence/3301/plan.md` 期望 `UNKNOWN=0`（`GET /api/admin/staff/:id` 与 `PUT /api/users/:id` 均 `OK`；文档段落凡引用端点一律写全 `/api` 前缀）；本单不新增路由。
- **损坏输入拒绝**：R1–R3 用例若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3301/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（R1 期望 2、R2 期望 1、R3 期望 2 个顶层用例）；Node 22 下先跑一次 `node --test` 确认 Vite SSR 可载入页面（`frontend-pc/node_modules` 缺失时先 `npm ci`，属既有构建前置，**不得**退回 grep 冒充 render）。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记；未与 Core Documents 冲突（不改 `users` 表、不新增页面）。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**：组织昵称是「用户 × 租户」关系属性，只影响本商户；个人姓名/个人昵称不动 | Architect（本单） | #3297 comment #3/#4 + #3299 数据模型 | 若 Owner 改口径（例如允许覆盖个人昵称）→ 回 Architect 重写合同，实现期不得自行改方向 |
| D2 写入键 = **调用方 `tid`**；空 / nil UUID → `40001` 显式拒绝 | Architect（本单） | 正文「仅在调用方有租户上下文时写入（用 caller 的 `tid`）」 | 平台/namespace 管理员无商户 `tid` 时不能设置商户昵称；若需平台代设 → 另立 Issue 设计目标租户选择器 |
| D3 `GET /api/admin/staff/:id` 新增**只读** `org_nickname`（空串=未设） | Architect（本单） | 编辑页必须回显，否则无法区分「未改动」与「清除」；S4 已接受计划 `docs/evidence/3302/plan.md:45` 明确「组织昵称回显由 #3301(S3) 字段承担」 | 这与 S3 正文非目标「不改响应结构」有张力：本单按**新增只读字段**处理（不改既有字段语义、不改 PUT 响应），并登记 api.md；若 Owner 要求不得新增字段 → 回 Architect 改合同（前端退化为无回显 + touched-only） |
| D4 前端**只在值变化时**提交 `org_nickname`；`""` 仅在用户显式清空时提交 | Architect（本单） | 管理员只改职位/邮箱时不得清空昵称（数据丢失）；`setFieldsValue` 与当前值比较可判定 | 若要求「始终全量提交」→ 需先保证回显成功，否则误清空，属 REJECT 级缺陷 |
| D5 表访问 = 显式列名 raw SQL（不依赖 S1 Go 模型命名） | Architect（本单） | S1 只锁定表/列/唯一键；S3 与 S1 并行时降低编译耦合 | 若 S1 列集合/唯一键与 §0 不一致 → `plan_gap`；禁止 S3 自建第二套表 |
| D6 校验顺序：可见性 → 绑定 → 校验 → 既有写入 → profile transaction；400 前零写入 | Architect（本单） | 「超长/非法 → 400（禁止静默截断）」+ 半成品状态不可接受 | 若审计要求「先写后校验」→ 另立 Issue 统一事务边界 |
| D7 审计 action = `user.org_nickname_update`，details 含 `tenant_id`/`target_user_id`/`from`/`to`；no-op 不写 | Architect（本单） | 正文「写审计（操作人、目标用户、租户、旧值 → 新值）」 | 若审计要求独立资源类型 → 回 Architect 改合同 |
| D8 PC 渲染证据 = **render**（Vite SSR + `react-dom/server`，Node 22 `node --test`），不新增 vitest/jsdom/@testing-library | Architect（本单） | `frontend-pc` 无组件测试运行器，但 `vite`/`react-dom`/`antd` 已是依赖；SSR 产出真实 markup，优于字符串 grep | 若审计要求 @testing-library 语义（点击/输入）→ 另立前端测试基建 Issue，本单不阻塞 |
| D9 本单只做「管理入口 + 编辑页」；展示解析/列表列/成员详情展示归 S4 | Architect（本单） | S4 已盘点「成员编辑页回显」并消费 S1 解析器 | 若要求 S3 同时改列表展示 → 回 Architect 合并范围或改拆分 |
| D10 失败语义：profile 写失败 → `50000` + 原始错误（不 200、不静默）；users 更新失败沿用既有 50000 | Architect（本单） | 红线：禁止静默吞错 | 若要求「昵称写失败仍保存其它字段」→ 需先定义部分成功响应，另立 Issue |

## Dependencies

- #3299

依赖契约（开工前核对，未满足即 HOLD，不得局部补丁或自建表）：S1 必须已 `status:done`，并提供 `tenant_user_profiles` 表（唯一键 `(tenant_id, user_id)`、`nickname varchar(64)`）、migration up/down、`modelsToValidate` / `defaultMigrationArtifacts` 登记，以及测试库建表登记（`backend/handlers/testfixtures` 的建表清单）；表契约不同 → `plan_gap`。

## Out of Scope

- **展示解析/列表列/成员详情/工单/订单/日志/导出**：全部归 S4（#3302）。
- **绑定/合并链路写组织昵称初值/转移**：归 S2（#3300）。
- **新增路由**或改 `PUT /api/users/:id` 的既有响应结构（仅新增只读 `org_nickname` 于 GET 详情）。
- **写 `users.name` / `users.nickname` / IAM 账户名**（#3300 红线）。
- **组织昵称批量导入/导出**、按组织昵称搜索。
- **平台管理员跨商户代设组织昵称**（无商户 `tid` → 400，见 D2）。
- **实名认证「姓名 ↔ 身份证」核对**：已另立 #3298。
- **新增前端测试基建**（vitest/jsdom/@testing-library）：见 D8。
- 顾客自身「我的」页与 H5/weapp 展示口径（现有行为，不改）。

## Files（变更文件清单）

- `backend/handlers/user_staff.go`（`UpdateUser` 增 `org_nickname` 校验/写入/审计；`GetStaffUser` 增只读回显）
- `backend/handlers/user_org_nickname_3301_test.go`（新增：R1/R2/R3 五个用例）
- `frontend-pc/src/utils/staffOrgNickname.js`（新增：回填初值 + payload 变化判定纯函数）
- `frontend-pc/src/pages/StaffEdit.jsx`（组织昵称表单项 + 回填 + 变化才提交）
- `frontend-pc/tests/staffOrgNickname-3301.test.mjs`（新增：纯函数 + Vite SSR render）
- `scripts/verify-3301.sh`（新增证据 runner：r1/r2/r3/r4）
- `docs/spec/api/api.md`（§10.18.6 后新增 `org_nickname` 口径 + 详情回显字段）
- `docs/spec/ui/ui.md`（人员管理三视图：编辑页姓名 vs 组织昵称字段说明）
- `docs/evidence/3301/plan.md`（本计划快照）
- `docs/evidence/3301/R1-write-audit.txt`
- `docs/evidence/3301/R2-validation.txt`
- `docs/evidence/3301/R3-isolation-permission.txt`
- `docs/evidence/3301/R4-pc-docs.txt`
- `docs/evidence/3301/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3301/pre-ready-3301.json`（持久 gate 报告）

### Workload

- Size: L
- Basis: 8 个实现/测试/文档文件（后端 handler + 1 个新 Go 测试 + PC 页面 + 新 util + 新 node 测试 + 证据 runner + 2 份核心文档）> 5；4 条证据行；无 migration、无新路由、无 API 请求结构变更；L 由文件数与「事务/租户/前端回填」三处一致性要求决定
- Confidence: medium（依赖 #3299 的表契约；Vite SSR render 需在 heavy 结点实测，失败按 D8 的备选路径改计划）

## 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3301 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`、`#3299` 为 `status:done`（否则 `work_deps.sh` HOLD）；核对 `tenant_user_profiles` 已在 `modelsToValidate` 与测试建表清单中登记。
1. 改 `backend/handlers/user_staff.go`（§1.1–1.5）；`cd backend && go build ./...` 编译冒烟。
2. 新增 `backend/handlers/user_org_nickname_3301_test.go`（§1.7）；先 `go test ./handlers -list 'TestUpdateOrgNickname'` 确认选择器非空，再跑定向用例。
3. 新增 `frontend-pc/src/utils/staffOrgNickname.js` + 改 `StaffEdit.jsx`（§1.6）；新增 `frontend-pc/tests/staffOrgNickname-3301.test.mjs` 并跑 Node 22 `node --test`。
4. 改两份文档（§1.9）；写 `scripts/verify-3301.sh`；token 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3301/plan.md --checklist` 抄写，禁止手打。
5. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3301.sh $r > docs/evidence/3301/<artifact> 2>&1; done`（首遍允许 FAIL）→ 整体再跑一遍，四条产物均 `RESULT: PASS`。
6. 写 `docs/evidence/3301/evidence.json`（4 行 `pass=true`、`dirty=false`、`commit`=本轮 fix commit）。
7. 提交 fix commit 后**重跑第 5 步**（证据必须 post-fix，产物首行 `# commit=<fix>`）。
8. `~/.config/opencode/scripts/pre-ready-check.sh 3301`（子任务：P5 由父/批次 gate 承担）→ `exit 0` 后 `status:ready`。

*Model: deepseek/deepseek-flash*

