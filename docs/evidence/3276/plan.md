## Accepted Plan (Rev 2)

Issue: #3276 — [Follow-up of #3275] PC 技师邀请入口：接线 kind=repair_technician 或下线后端 kind（Owner 口径待定）
Checks-Index: v1

> **修订依据**：Owner 裁定（comment #4，2026-12-10T20:03:42Z）晚于 Rev 1（19:16:35Z），要求「三处邀请表单增加角色/身份选择」；`## Investigation Packet`（comment #5）判定 `root_cause: plan_gap` 并给出 plan_delta A–F。本 Rev 2 按 delta 全量重写 Decision Lock D1/D2、矩阵 R2–R8、Evidence Contract token、Files 与 Workload。
> **口径优先级**：Owner comment #4 ＞ 代码事实（只读核对，2026-12-11 HEAD `e7217e1f4`）＞ `docs/spec/api/api.md` / `docs/spec/ui/ui.md`。
> Owner 原文提到的「`docs/spec/ui/ui.md` §3.10」实为 IAM 同步按钮章节；本单要同步的「直属成员管理」章节是 `docs/spec/ui/ui.md` §3.28.3（事实核对，不改口径）。

## 背景与现状（只读核对，2026-12-11 HEAD `e7217e1f4`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 三处邀请发送点都硬编码 `kind: 'merchant_staff'`，无身份选择 | `frontend-pc/src/pages/DirectMemberManagement.jsx:93-96`、`frontend-pc/src/pages/StaffManagement.jsx:295`、`frontend-pc/src/components/MerchantMemberManagement.jsx:237` |
| 2 | 商户级邀请端点只接受两种 kind，未知 kind 静默降级 `merchant_member`/`role=member`；且固定 `SiteID: nil`（商户级） | `backend/handlers/member_invite_2114.go:427-434`（`case "merchant_staff"` / `case "repair_technician"` / `default`）、`:450`；路由 `backend/main.go:488` |
| 3 | 技师接受邀请后落 `merchant_members(role=merchant_staff)` + `technician_profiles(active)`，幂等 | `backend/handlers/staff_invite.go:345-410`（`ensureMerchantInviteRows`，函数体 `:349`） |
| 4 | 网点角色是**另一条**端点与生命周期：`POST /api/sites/:id/invites/send` → `pending_approval` 需商户管理员审批，网点域拒绝技师 | `backend/main.go:519` → `backend/handlers/staff_invite.go:542`（`SendStaffInvite`），技师拒绝在 `:580` |
| 5 | PC **已有**网点角色入口：网点成员管理（`site_admin`/`site_member` + 网点上下文 + 跨租户申请加入），不是「没有入口」 | `frontend-pc/src/components/SiteMemberManagement.jsx:24`（`SITE_ROLES`）、`:46`；`docs/spec/ui/ui.md` §3.28.4 / §3.31 |
| 6 | 「创建维修师」撞库只留通用冲突文案，未指向可行邀请入口（`#2402` 死路径） | `frontend-pc/src/components/CreateTechnicianModal.jsx:111-113` |
| 7 | 文档口径：`api.md` 端点表仅写「直接邀请加入商户 / 商户直属员工」，商户级技师放行见 `:7609`；`ui.md` §3.28.3 只规定 `kind:'merchant_staff'`，且 `:2792` 仍写「命中既有账户 → 自动发送加入邀请通知」（与现行确认框实现不符） | `docs/spec/api/api.md:601`、`:7609`；`docs/spec/ui/ui.md:4044`、`:2792` |
| 8 | `frontend-pc` 无渲染测试运行器（`package.json` 只有 dev/build/lint）；现状用 `frontend-pc/tests/*.test.mjs` + `node --test` 做纯函数与源码结构断言；ESLint `files: ['**/*.{js,jsx}']` 不覆盖 `.mjs` | `frontend-pc/package.json`；`frontend-pc/eslint.config.mjs:8-12`；`frontend-pc/tests/deferredRoles-2801.test.mjs` |
| 9 | `#3258`（`status:done`）R4 以「商户级 `kind=repair_technician`」为前提；`#2384` 已拆为 `#2391`（accepted）/`#2392`（holdon）/`#2393`（holdon）承接人员管理 IA 统一 | `gh issue view 3258/2384/2391/2392/2393` |

## Owner 口径处置（comment #4 逐条）

| Owner 条款 | 本单处置 | 证据/依据 |
|---|---|---|
| 第 1 点：三处邀请表单增加「角色/身份」选择，提交的 kind 与所选角色一致 | **落地**：三处统一经 `frontend-pc/src/utils/inviteKind.js` 选择「直属员工（`merchant_staff`）/ 维修师傅（`repair_technician`）」，删除三处硬编码 | 事实 1/2；S1–S5 |
| 第 2 点：后端已支持，保持不变；`api.md` 商户级技师口径保留 | **保持**：后端零改动，`api.md` 口径保留并补 PC 入口与白名单说明 | 事实 2/3；S8 |
| 第 3 点：与 `#3258` R4 自洽 | **自洽**：kind 语义不变（商户级技师），只把「谁决定 kind」从硬编码改为用户选择 | 事实 3/9；R6 |
| 第 4 点：若选「网点管理员 / 网点员工」，需同时选择网点（见 `#2384` 统一对话框） | **本单不进入三处商户邀请弹窗**：三处调用的商户级端点 `SiteID` 恒为 NULL（事实 2），网点角色必须走 `POST /api/sites/:id/invites/send` 的 `pending_approval` 审批流（事实 4）；PC 已有网点角色入口 = 网点成员管理（事实 5）；统一入口迁移属 `#2384`/`#2391`（事实 9）。本单在 `ui.md`/`api.md` **显式写明边界**（不让选择器出现发不出的选项），并把「网点角色选择随统一入口」写进文档与 Out of Scope | 事实 2/4/5/9；S8；R8 `UI_SITE_ROLE_BOUNDARY` |
| 验收：三处「渲染 + 提交事件」断言；选技师→`repair_technician`，选员工→`merchant_staff`，选网点角色→带 `site_id` | **前两项落地**（每处 1 条下拉 + 1 条载荷断言，负例自证伪）；第三项按上一条排除（商户级端点无 site 语义）。渲染级断言的形态见 D7（static 豁免） | R2/R4/R5；D7 |

## 目标

1. 三处邀请发送点都能显式选择邀请身份，提交载荷经**唯一出口** `buildMerchantInvitePayload` 组装，`kind` 与所选身份逐字一致。
2. `kind` 白名单只有唯一 owner（纯函数模块），未知值一律回落 `merchant_staff`；**禁止透传任意 kind**（后端 `default` 分支会把未知 kind 静默降级为 `merchant_member`/`role=member`，等于放宽邀请语义）。
3. 「创建维修师」撞库提示指向**可行**入口（直属成员管理 → 邀请身份=维修师傅），消除 `#2402` 的死路径指引。
4. 核心文档同步：`ui.md` §3.28.3（三处入口 + 网点角色边界 + 撞库指引）、`ui.md` 创建维修师小节、`ui.md` 商户详情「添加管理员」、`api.md` 端点表行与商户级技师口径行。
5. 后端零改动：只消费已实现的分流与接受侧落行（事实 2/3）。

## 实施步骤

### S1 新增 kind 白名单与载荷组装（纯函数，单一 owner）

新文件 `frontend-pc/src/utils/inviteKind.js`：

- `MERCHANT_INVITE_KINDS = ['merchant_staff', 'repair_technician']`（顺序即 UI 顺序；必须与后端 `switch kind` 的两个 `case` 逐字一致）。
- `DEFAULT_INVITE_KIND = 'merchant_staff'`。
- `INVITE_KIND_OPTIONS = [{value:'merchant_staff', label:'直属员工'}, {value:'repair_technician', label:'维修师傅'}]`（label 唯一 owner；维修师傅沿用 `ROLE_LABEL.repair_technician` 与 `#2849` 文案用词）。
- `normalizeInviteKind(kind)`：仅当 `kind` 命中白名单时原样返回；`''`/`null`/`undefined`/非字符串/`merchant_member`/`platform_staff` 等一律返回 `DEFAULT_INVITE_KIND`，不抛错。
- `buildMerchantInvitePayload({ identifier, kind })`：返回 `{ identifier: String(identifier ?? '').trim(), kind: normalizeInviteKind(kind) }`；入参缺失不抛错。
- `TECH_INVITE_HINT`：固定文案，必须同时含「直属成员管理」与「维修师傅」两个锚点（撞库死路径的收敛点）。

### S2 新增邀请身份下拉（共享控件，单一实现）

新文件 `frontend-pc/src/components/InviteKindSelect.jsx`：antd `Select` 的薄壳，`options={INVITE_KIND_OPTIONS}`，其余 props 透传（`value`/`defaultValue`/`onChange`/`disabled`/`style`）。三处入口**只允许**挂这一个控件，禁止在页面内另写 options 数组。

### S3 直属成员管理邀请弹窗接线（`frontend-pc/src/pages/DirectMemberManagement.jsx`）

- `openInvite(kind)` 在 `resetFields()` 后 `inviteForm.setFieldsValue({ kind: DEFAULT_INVITE_KIND })`，避免上一次选择残留。
- 商户分支 Modal 的 `<Form>` 内新增 `Form.Item name="kind" label="邀请身份" rules=[required]` + `InviteKindSelect`；**仅**在 `inviteKind !== 'platform_staff'` 时渲染（平台邀请无 kind 字段）。
- `handleInvite` 商户分支改用 `buildMerchantInvitePayload({ identifier: values.identifier, kind: values.kind })`，删除写死的 `kind: 'merchant_staff'`；平台分支保持 `invitesApi.invitePlatformStaff({ identifier })`（无 kind）。
- 按钮/弹窗标题由「邀请直属员工」改为「邀请直属成员」（能力已含维修师傅，标题不得只写员工）；冲突分支（`isBusinessCorrectableConflict` → 表单内持久提示）不变。

### S4 人员管理创建员工撞库确认框接线（`frontend-pc/src/pages/StaffManagement.jsx`）

- 撞库确认框（`Modal.confirm`，`invitesApi.inviteToMerchant` 调用点）内容增加「邀请身份」下拉：`InviteKindSelect defaultValue={DEFAULT_INVITE_KIND} onChange` 写入本次闭包变量，`onOk` 用 `buildMerchantInvitePayload({ identifier, kind: <所选> })`。
- `inviteHint` 文案同步说明「选择邀请身份后发送邀请」；`okText` 保持「发送加入邀请」，`canInvite` 门控与 `#2428` G2 清空逻辑不变。
- 创建类型（`createMode`，`#2934` 收口为 `merchant_direct`）**不改**：本处只改**邀请身份**，不改创建类型/创建请求。

### S5 商户详情「添加管理员」跨租户分支接线（`frontend-pc/src/components/MerchantMemberManagement.jsx`）

- 新增 `useState(DEFAULT_INVITE_KIND)` 的邀请身份状态，`resetForm()` 中复位。
- 现有用户分支（`formMode === 'existing' && existingUser`）在 `existingUser.same_tenant === false` 时渲染「邀请身份」下拉 + 明确文案：该账号属于其他租户，将以所选身份发送**加入邀请**（`merchant_staff`），不会立即获得管理员权限（后端无 `merchant_admin` kind）。
- `handleSubmit` 跨租户分支改用 `buildMerchantInvitePayload({ identifier, kind: <所选> })` 替换硬编码；同租户绑定分支（`user_ids:[{user_id, role: selectedRole}]`，`selectedRole='merchant_admin'`，`#2546`）**行为与文案不变**。

### S6 创建维修师撞库指引（`frontend-pc/src/components/CreateTechnicianModal.jsx`）

- 撞库分支（`isBusinessCorrectableConflict(resp)` → `setConflict(...)`）在既有通用冲突文案后追加 `TECH_INVITE_HINT`（同一 `FormConflictAlert` 内展示）；**不新增任何 API 调用**，不改 `40900/40911/40913/40914` 判定与清空时机。

### S7 证据 runner（`scripts/verify-3276.sh`）

- `source scripts/verify-lib.sh`（#3046 口径：token 唯一源是计划合同，禁止手抄）；`r1`–`r8`；产物首行 `verify_lib_provenance 3276`，末行 `verify_lib_finish 3276` 对账；每个模式只写自己的 artifact。
- 重命令（`npx eslint` / `npm run build`）经 `scripts/heavy-run.sh --scope host` 取锁；node 22 探测缺失时 exit 2（不得当作 PASS）。
- 结构断言统一用 `node --test`，源码窗口定位失败即判红（禁止 `grep -q` 恒真式断言）。

### S8 文档同步

- `docs/spec/ui/ui.md` §3.28.3：商户管理员入口改为「邀请直属成员」；弹窗含「邀请身份（直属员工 / 维修师傅）→ `kind`」；写明三处发送点都要选身份（直属成员管理弹窗、人员管理创建员工撞库确认框、商户详情「添加管理员」跨租户分支）；写明 `repair_technician` 属**商户级**（`site_id IS NULL`），**网点管理员/网点员工不在本弹窗**，网点角色走网点成员管理（`SiteMemberManagement`），统一入口迁移见 `#2384`/`#2391`。
- `docs/spec/ui/ui.md`「创建维修师（#2679）」小节：撞库提示必须指向「直属成员管理 → 邀请身份=维修师傅」；同时把 `:2792` 的「自动发送加入邀请通知」改为「先提示冲突，由管理员选择邀请身份后发送」（与现行实现对齐）。
- `docs/spec/ui/ui.md` 商户详情「添加管理员」（`:3436` 附近）：补跨租户分支为「加入邀请 + 邀请身份」，不授予管理员。
- `docs/spec/api/api.md` 端点表 `POST /api/admin/merchants/:id/invites` 行 + 商户级技师口径行（`:601`/`:7609` 窗口）：补 PC 入口（三处）与 kind 白名单口径（PC 只发 `merchant_staff` / `repair_technician`，未知 kind 不得由前端发送），并声明网点角色/`site_id` 不在该端点。

### Files（变更文件清单）

- `frontend-pc/src/utils/inviteKind.js`
- `frontend-pc/src/components/InviteKindSelect.jsx`
- `frontend-pc/tests/inviteKind-3276.test.mjs`
- `frontend-pc/tests/inviteDirectWiring-3276.test.mjs`
- `frontend-pc/tests/inviteTechHint-3276.test.mjs`
- `frontend-pc/tests/inviteStaffCollision-3276.test.mjs`
- `frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs`
- `frontend-pc/tests/inviteKindConsistency-3276.test.mjs`
- `frontend-pc/src/pages/DirectMemberManagement.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/components/MerchantMemberManagement.jsx`
- `frontend-pc/src/components/CreateTechnicianModal.jsx`
- `backend/handlers/member_invite_2114.go`
- `scripts/verify-3276.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/evidence/3276/plan.md`
- `docs/evidence/3276/R1-invite-kind-unit.txt`
- `docs/evidence/3276/R2-direct-invite-wiring.txt`
- `docs/evidence/3276/R3-tech-collision-hint.txt`
- `docs/evidence/3276/R4-staff-collision-invite.txt`
- `docs/evidence/3276/R5-merchant-cross-tenant-invite.txt`
- `docs/evidence/3276/R6-kind-consistency.txt`
- `docs/evidence/3276/R7-lint-build.txt`
- `docs/evidence/3276/R8-docs.txt`
- `docs/evidence/3276/evidence.json`
- `docs/evidence/3276/pre-ready-3276.json`

> `backend/handlers/member_invite_2114.go` 在本单**只作为只读一致性断言的输入**（R6 比对前端白名单与后端 `switch kind`），不改内容；列入 Files 是为了让矩阵路径与 P6 allowlist 对齐。

## Input Truth & Tool Preflight

**Source of truth（按优先级）**

1. Owner 裁定：comment #4（2026-12-10T20:03:42Z）。
2. 后端分流：`backend/handlers/member_invite_2114.go:427-434`（`merchant_staff` → `role=merchant_staff`；`repair_technician` → `role=repair_technician`；`default` → `kind=merchant_member`/`role=member`）、`:450`（`SiteID: nil`）。
3. 接受侧落行：`backend/handlers/staff_invite.go:345-410`（`repair_technician` 幂等建 `merchant_members` + `technician_profiles(active)`）。
4. 端点注册：`backend/main.go:488`（`POST /api/admin/merchants/:id/invites`）、`backend/main.go:519`（`POST /api/sites/:id/invites/send`）。
5. 契约文档：`docs/spec/api/api.md:601`、`:7609`；`docs/spec/ui/ui.md:4044`、`:2792`、`:3436`、`:2801-2830`。
6. 现状调用点：`grep -rn "kind: 'merchant_staff'" frontend-pc/src` → 恰 3 处（事实 1）。

**差异核对（只读命令，work 阶段前复核）**

- `grep -c "kind: 'merchant_staff'" frontend-pc/src/pages/DirectMemberManagement.jsx frontend-pc/src/pages/StaffManagement.jsx frontend-pc/src/components/MerchantMemberManagement.jsx` → 各 `1`（S3–S5 后应各 `0`）。
- `grep -c "buildMerchantInvitePayload(" frontend-pc/src/pages/DirectMemberManagement.jsx frontend-pc/src/pages/StaffManagement.jsx frontend-pc/src/components/MerchantMemberManagement.jsx` → S3–S5 后各 `1`（合计 3）。
- `grep -n 'case "merchant_staff"\|case "repair_technician"\|default:' backend/handlers/member_invite_2114.go` → 三个分支各 1（R6 白名单一致性依据）。
- `grep -c "inviteToMerchant" frontend-pc/src/components/CreateTechnicianModal.jsx` → `0`（R3 不新增 API）。

**工具与盲区**

- 无 AST/类型系统可用（`frontend-pc` 仅 eslint + vite）。R2/R4/R5 的接线断言用 `node --test` + 源码行窗口匹配（±25 行）；盲区 = 跨文件抽函数、别名导入、动态拼 `kind`。本单**禁止**引入这三种写法，断言逐字 pin 唯一形态。
- `node --test` 只跑 `.mjs` 纯函数与源码文本断言，不渲染 JSX（无 JSX transform）；渲染证据缺失见 D7。
- grep 类断言必须锚定唯一窗口，命中数写进 token（`DIRECT_KIND_SELECT=1` 等），禁止 `grep -q` 恒真式断言。

**损坏输入拒绝规则**

- `normalizeInviteKind`：`null` / `undefined` / `''` / 未知字符串 / 非字符串 → `merchant_staff`，不抛错（R1 断言）。
- `buildMerchantInvitePayload`：`identifier` 非字符串 → `''`（trim 后）；空标识由既有 `Form.Item rules: required` 拦截，不新增校验层。
- 未知 kind **绝不允许**进入请求体（R1 负例 + R6 `KIND_SET_MATCH`）。

## Decision Lock

| # | 决策 | 结论 | 依据 | 未锁定的后果 |
|---|---|---|---|---|
| D1 | Owner 第 1 点的落地范围 | 三处邀请发送点**全部**改为身份可选：直属成员管理弹窗（`DirectMemberManagement.jsx`）、人员管理创建员工撞库确认框（`StaffManagement.jsx:295`）、商户详情「添加管理员」跨租户分支（`MerchantMemberManagement.jsx:237`）。三处都用同一 util + 同一 `InviteKindSelect` | Owner comment #4 第 1 点；事实 1/2 | 任一处保留硬编码 → 该入口继续把「邀请成技师」这条路径堵死，`#2402` 死路径复现 |
| D2 | Owner 第 4 点：网点角色（网点管理员/网点员工 + `site_id`） | **不在本单三处商户邀请弹窗实现**。商户级端点固定 `SiteID: nil`，无法承载网点角色；网点角色与 `pending_approval` 审批流绑定在 `POST /api/sites/:id/invites/send`；PC 已有网点角色入口 = 网点成员管理（`site_admin`/`site_member` + 网点上下文 + 跨租户申请加入）；统一入口迁移属 `#2384`/`#2391`。本单把「商户邀请弹窗只到商户级两类身份，网点角色走网点成员管理」写进 `ui.md`/`api.md`（显式边界，非静默丢弃） | 事实 2/4/5/9；R8 `UI_SITE_ROLE_BOUNDARY` | 在三处弹窗里加网点角色会让「选择后发不出」成为新的死路径，并与 `#2391` 统一入口二次返工 |
| D3 | `StaffManagement` 撞库分支是否允许改选身份 | **允许**，默认「直属员工」。该分支本质是「既有账号 → 发加入邀请」，Owner 第 1 点明确覆盖；`#2934` 收口的是**创建类型**（`createMode`），本单不改创建类型与创建请求 | Owner comment #4 第 1 点；`frontend-pc/src/pages/StaffManagement.jsx:280-300` | 只给直属成员管理加选择 → «创建员工撞库» 仍把技师邀请堵死 |
| D4 | `MerchantMemberManagement` 跨租户分支语义 | 身份可选（直属员工/维修师傅），文案明确「发送加入邀请，不授予管理员」；同租户绑定分支保持 `selectedRole='merchant_admin'`（`#2546`）不变。该路径**不产生**商户管理员，因为后端无 `merchant_admin` kind | 事实 2；`frontend-pc/src/components/MerchantMemberManagement.jsx:49`、`:237`、`:250-257` | 跨租户分支继续静默丢弃用户意图（同租户带角色、跨租户丢角色）→ Owner 复核必然返工 |
| D5 | kind 白名单权威 | 前端唯一 owner = `frontend-pc/src/utils/inviteKind.js`；页面/组件不得再写字面量 kind 判断或 options 数组。后端 `default` 分支把未知 kind 降级为 `merchant_member`，故前端**必须**白名单收口 | 事实 2 | 透传任意 kind → 邀请语义被静默放宽且无报错 |
| D6 | 撞库是否内联发邀请 | **不做**内联邀请，只做指引文案。`40900` 撞库可能命中 `username`/`phone`/`email`（`#2428` G2 只按 `matched_fields` 清空），自动发邀请会向错误标识发；创建对话框不应产生跨页副作用 | `frontend-pc/src/components/CreateTechnicianModal.jsx:111-113`；`#2428` G2 | 内联邀请会把「创建失败」变成「意外邀请」，比死路径更糟 |
| D7 | PC UI 证据形态 | `frontend-pc` 无渲染测试运行器；R2/R4/R5 使用**静态结构断言**（`evidence_type: static`）+ 纯函数单测 + eslint/build，沿用 `#2801`/`#2841` 既有口径；本单声明 **UI static exemption（Owner 豁免）**。渲染级断言（`render(`/`@testing-library`）需先建 PC 组件测试基础设施，另立 Issue，不阻塞本单 | 事实 8；`docs/evidence/2841/plan.md:79-84` | 无运行器下强写 render 断言会变成恒真假证据 |
| D8 | 工作流与工作量 | 单工作流（同一 kind 语义贯穿 util→三处调用点→撞库指引→文档），**不拆分**；拆分会造成 util 与调用点跨 Issue 漂移。Size 由文件数与 8 条证据行决定（按 `docs/ops/workload-sizing.md` rubric 为 L） | 实施步骤；rubric | 拆单会让同一 kind 语义出现两份实现 |
| D9 | Checks 选择器输出 | `WARN:CHECK_UNKNOWN_TAG code:frontend`（非阻断）与 cap 截断已记录：本轮读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-ui-interaction-check` / `i18n-scan`；`SKIP:CHECK_NOT_SELECTED core-doc-check.md`（文档差异已在 S8 内联处理）、`SKIP:CHECK_NOT_SELECTED render-smoke-check.md`（D7 豁免）、`SKIP:CHECK_NOT_SELECTED presentation-contract.md`（无 section/locale/export 共享契约） | `select-checks.sh --list` 输出 | 未记录告警会被审计判为静默跳过 |

## Out of Scope

- 网点角色（网点管理员/网点员工 + `site_id`）在三处商户邀请弹窗内的选择与站点选择器：**排除**（D2）。网点角色由既有「网点成员管理」承担，统一入口迁移属 `#2384`/`#2391`。
- `POST /api/sites/:id/invites/send` 的 `pending_approval` 审批流改造、网点级邀请审批语义调整：**排除**。
- 后端 `kind` 分流、未知 kind 判定、新增 kind（含 `merchant_admin` 邀请）：**排除**（后端零改动）。
- 撞库内联自动发邀请：**排除**（D6）。
- 移动端 / 小程序邀请入口：**排除**。
- PC 组件渲染测试基础设施（`jsdom` / `@testing-library` / `vitest`）：**排除**；如需真实 render 证据另立 Issue（D7）。
- 人员管理 IA 统一（Tab / 创建成员下拉 / 旧入口下线）：**排除**，由 `#2384`/`#2391` 承接。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 kind 白名单与载荷组装纯函数（14 例：两类 kind、空/损坏输入、未知回落、trim、options、hint 锚点） | `frontend-pc/src/utils/inviteKind.js`、`frontend-pc/tests/inviteKind-3276.test.mjs` | `bash scripts/verify-3276.sh r1` | `kind` ∈ {`merchant_staff`,`repair_technician`,`merchant_member`,`platform_staff`,空,`null`,`undefined`,非字符串}；`identifier` 带空白 | Node 22（纯函数，无 DOM） | 14 例全绿、0 失败；未知 kind 回落 `merchant_staff`；`INVITE_KIND_OPTIONS` 恰 2 项；hint 含 2 个锚点 | `docs/evidence/3276/R1-invite-kind-unit.txt` |
| R2 直属成员管理邀请弹窗：身份下拉 + 载荷走 util（静态结构断言，`evidence_type: static`） | `frontend-pc/src/pages/DirectMemberManagement.jsx`、`frontend-pc/src/components/InviteKindSelect.jsx`、`frontend-pc/tests/inviteDirectWiring-3276.test.mjs` | `bash scripts/verify-3276.sh r2` | 商户邀请（`inviteKind !== 'platform_staff'`）打开弹窗；旧形态复刻片段作为负例 | Node 22（源码结构断言；无渲染运行器，D7） | `InviteKindSelect` 恰 1 处；默认 `merchant_staff`；提交经 `buildMerchantInvitePayload`；`kind: 'merchant_staff'` 字面量 0 处；平台分支无 kind；旧形态判红 | `docs/evidence/3276/R2-direct-invite-wiring.txt` |
| R3 创建维修师撞库指引指向可行邀请入口（静态结构断言，`evidence_type: static`） | `frontend-pc/src/components/CreateTechnicianModal.jsx`、`frontend-pc/tests/inviteTechHint-3276.test.mjs` | `bash scripts/verify-3276.sh r3` | `isBusinessCorrectableConflict(resp)` 撞库分支；无碰撞成功路径不变 | Node 22（源码结构断言，D7） | 撞库分支渲染 `TECH_INVITE_HINT`；组件内 `invitesApi` 出现 0 次；旧形态（无指引）判红 | `docs/evidence/3276/R3-tech-collision-hint.txt` |
| R4 人员管理创建员工撞库确认框：身份下拉 + 载荷走 util（静态结构断言，`evidence_type: static`） | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/tests/inviteStaffCollision-3276.test.mjs` | `bash scripts/verify-3276.sh r4` | 创建员工 `merchant_direct` 撞库 → 确认框；旧形态复刻片段作为负例 | Node 22（源码结构断言，D7） | 确认框内 `InviteKindSelect` 恰 1 处、默认 `merchant_staff`；`onOk` 经 `buildMerchantInvitePayload`；硬编码 literal 0 处；旧形态判红 | `docs/evidence/3276/R4-staff-collision-invite.txt` |
| R5 商户详情「添加管理员」跨租户分支：身份下拉 + 载荷走 util，同租户分支不变（静态结构断言，`evidence_type: static`） | `frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs` | `bash scripts/verify-3276.sh r5` | `existingUser.same_tenant === false` 跨租户分支；同租户绑定分支（`selectedRole`） | Node 22（源码结构断言，D7） | 跨租户分支 `InviteKindSelect` 恰 1 处且经 util 组装；硬编码 literal 0 处；同租户 `role: selectedRole` 保留；旧形态判红 | `docs/evidence/3276/R5-merchant-cross-tenant-invite.txt` |
| R6 前端白名单与后端 `switch kind` 逐字一致 + 全仓无遗留商户 kind 字面量（静态结构断言，`evidence_type: static`） | `frontend-pc/src/utils/inviteKind.js`、`frontend-pc/tests/inviteKindConsistency-3276.test.mjs`、`backend/handlers/member_invite_2114.go` | `bash scripts/verify-3276.sh r6` | 修后树三处调用点 + 后端 `switch kind` 窗口 | Node 22（源码结构断言） | `kind: 'merchant_staff'` 全仓 0 处；util 调用点恰 3 处；前后端 kind 集合相等；后端 `default→merchant_member` 仍在 | `docs/evidence/3276/R6-kind-consistency.txt` |
| R7 改动文件 ESLint（0 error）+ Vite 生产构建（静态，`evidence_type: static`） | `frontend-pc/src/utils/inviteKind.js`、`frontend-pc/src/components/InviteKindSelect.jsx`、`frontend-pc/src/pages/DirectMemberManagement.jsx`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/src/components/CreateTechnicianModal.jsx` | `bash scripts/verify-3276.sh r7` | 修后树（`frontend-pc`，node 22） | Node 22 + Vite 5 | `eslint` exit 0 且 error 0；`npm run build` exit 0 | `docs/evidence/3276/R7-lint-build.txt` |
| R8 核心文档口径：三处入口选身份、撞库指引、网点角色边界、api 白名单与 PC 入口 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md` | `bash scripts/verify-3276.sh r8` | 修后文档小节（awk 截取 §3.28.3 / 创建维修师 / 添加管理员 / api 邀请窗口） | 文档（静态） | 五处锚点齐备；无「自动发送加入邀请」旧表述；无「网点角色走商户邀请」误导 | `docs/evidence/3276/R8-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 14 条输入字面量：两类合法 kind、`''`、`null`、`undefined`、`merchant_member`、`platform_staff`、`123`、带空白 identifier、`{}`、options 长度、hint 锚点 | `bash scripts/verify-3276.sh r1` → `node --test frontend-pc/tests/inviteKind-3276.test.mjs` | `docs/evidence/3276/R1-invite-kind-unit.txt`（文本，KEY=VALUE + RESULT） |
| R2 | 修后 `DirectMemberManagement.jsx` 源码 + 合成旧形态片段（硬编码 `kind: 'merchant_staff'`、无 `InviteKindSelect`） | `bash scripts/verify-3276.sh r2` → `node --test frontend-pc/tests/inviteDirectWiring-3276.test.mjs` | `docs/evidence/3276/R2-direct-invite-wiring.txt` |
| R3 | 修后 `CreateTechnicianModal.jsx` 源码 + 合成旧形态片段（撞库仅通用文案） | `bash scripts/verify-3276.sh r3` → `node --test frontend-pc/tests/inviteTechHint-3276.test.mjs` | `docs/evidence/3276/R3-tech-collision-hint.txt` |
| R4 | 修后 `StaffManagement.jsx` 源码 + 合成旧形态片段（`onOk` 内硬编码 kind、无下拉） | `bash scripts/verify-3276.sh r4` → `node --test frontend-pc/tests/inviteStaffCollision-3276.test.mjs` | `docs/evidence/3276/R4-staff-collision-invite.txt` |
| R5 | 修后 `MerchantMemberManagement.jsx` 源码 + 合成旧形态片段（跨租户分支硬编码 kind） | `bash scripts/verify-3276.sh r5` → `node --test frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs` | `docs/evidence/3276/R5-merchant-cross-tenant-invite.txt` |
| R6 | 修后三处调用点源码 + 后端 `switch kind` 窗口（`merchant_staff`/`repair_technician`/`default`） | `bash scripts/verify-3276.sh r6` → `node --test frontend-pc/tests/inviteKindConsistency-3276.test.mjs` | `docs/evidence/3276/R6-kind-consistency.txt` |
| R7 | 修后树（`frontend-pc`，node 22，eslint + vite build） | `bash scripts/verify-3276.sh r7` | `docs/evidence/3276/R7-lint-build.txt` |
| R8 | 修后 `docs/spec/ui/ui.md` §3.28.3 / 创建维修师 / 添加管理员 窗口 + `docs/spec/api/api.md` 邀请端点窗口 | `bash scripts/verify-3276.sh r8` | `docs/evidence/3276/R8-docs.txt` |

### Assertions

- 通用：每份 artifact 首行 provenance（`# build=1.0.<short> # commit=<sha> # dirty=false`），末行 `RESULT: PASS`；`dirty` 必须为 `false`。
- R1：`NODE_TEST_EXIT=0`、`UNIT_CASES=14`、`UNIT_PASS=14`、`UNIT_FAIL=0`、`KIND_DEFAULT_STAFF=1`、`KIND_UNKNOWN_FALLBACK=1`、`KIND_TECH_KEPT=1`、`KIND_OPTIONS_COUNT=2`、`IDENTIFIER_TRIMMED=1`、`HINT_ANCHORS=2`。
- R2：`NODE_TEST_EXIT=0`、`DIRECT_KIND_SELECT=1`、`DIRECT_DEFAULT_KIND=1`、`DIRECT_PAYLOAD_UTIL=1`、`DIRECT_HARDCODED_KIND=0`、`DIRECT_PLATFORM_NO_KIND=1`、`DIRECT_NAIVE_OLD_FORM_RED=1`。
- R3：`NODE_TEST_EXIT=0`、`HINT_IMPORTED=1`、`HINT_RENDERED_IN_CONFLICT=1`、`HINT_NO_NEW_API=1`、`HINT_NAIVE_OLD_FORM_RED=1`。
- R4：`NODE_TEST_EXIT=0`、`STAFF_KIND_SELECT=1`、`STAFF_PAYLOAD_UTIL=1`、`STAFF_HARDCODED_KIND=0`、`STAFF_NAIVE_OLD_FORM_RED=1`。
- R5：`NODE_TEST_EXIT=0`、`MEMBER_KIND_SELECT=1`、`MEMBER_PAYLOAD_UTIL=1`、`MEMBER_HARDCODED_KIND=0`、`MEMBER_SAME_TENANT_UNCHANGED=1`、`MEMBER_NAIVE_OLD_FORM_RED=1`。
- R6：`NODE_TEST_EXIT=0`、`PC_HARDCODED_MERCHANT_KIND=0`、`PC_PAYLOAD_UTIL_CALLS=3`、`KIND_SET_MATCH=1`、`BACKEND_STAFF_CASE=1`、`BACKEND_TECH_CASE=1`、`BACKEND_DEFAULT_MEMBER=1`。
- R7：`ESLINT_EXIT=0`、`ESLINT_ERRORS=0`、`BUILD_EXIT=0`。
- R8：`DOCS_EXIT=0`、`UI_INVITE_KIND_ROW=1`、`UI_TECH_COLLISION_HINT=1`、`UI_SITE_ROLE_BOUNDARY=1`、`API_PC_ENTRY_LINE=1`、`API_KIND_WHITELIST=1`。
- 负例（必须判红，不得恒真）：`normalizeInviteKind('merchant_member')` 原样透传 → `KIND_UNKNOWN_FALLBACK` 须为 0 且 `UNIT_FAIL` 非 0；`InviteKindSelect` 未挂载/挂两处 → `DIRECT_KIND_SELECT`/`STAFF_KIND_SELECT`/`MEMBER_KIND_SELECT` 不为 1；弹窗保留 `kind: 'merchant_staff'` 字面量 → 对应 `*_HARDCODED_KIND` 须为 1、`PC_HARDCODED_MERCHANT_KIND` 须非 0；平台邀请分支被塞入 kind → `DIRECT_PLATFORM_NO_KIND` 须为 0；撞库分支只剩通用文案 → `HINT_RENDERED_IN_CONFLICT` 与 `HINT_NAIVE_OLD_FORM_RED` 均须为 0；`CreateTechnicianModal` 内调用 `invitesApi` → `HINT_NO_NEW_API` 须为 0；同租户绑定被改成邀请 → `MEMBER_SAME_TENANT_UNCHANGED` 须为 0；前端新增第三 kind → `KIND_SET_MATCH` 须为 0；文档写「网点角色在商户邀请弹窗选择」或漏写边界 → `UI_SITE_ROLE_BOUNDARY` 须为 0。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | unit | 纯函数单测（`node --test`，无 DOM） |
| R2 | static | PC 无渲染运行器：源码结构断言 + 旧形态自证伪（UI static exemption，Owner 豁免，见 D7） |
| R3 | static | 同上（撞库文案接线） |
| R4 | static | 同上（撞库确认框身份选择） |
| R5 | static | 同上（跨租户邀请身份） |
| R6 | static | 前后端 kind 集合一致性（源码结构断言） |
| R7 | static | eslint + Vite 生产构建（无渲染运行器，D7） |
| R8 | static | 文档锚点（静态） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3276/R1-invite-kind-unit.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R2-direct-invite-wiring.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R3-tech-collision-hint.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R4-staff-collision-invite.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R5-merchant-cross-tenant-invite.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R6-kind-consistency.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R7-lint-build.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |
| docs/evidence/3276/R8-docs.txt | # build=1.0.<short12> # commit=<sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3276.sh r1` | `docs/evidence/3276/R1-invite-kind-unit.txt` | exit 0 且 `NODE_TEST_EXIT=0` `UNIT_CASES=14` `UNIT_PASS=14` `UNIT_FAIL=0` `KIND_DEFAULT_STAFF=1` `KIND_UNKNOWN_FALLBACK=1` `KIND_TECH_KEPT=1` `KIND_OPTIONS_COUNT=2` `IDENTIFIER_TRIMMED=1` `HINT_ANCHORS=2` | `NODE_TEST_EXIT=0 UNIT_CASES=14 UNIT_PASS=14 UNIT_FAIL=0 KIND_DEFAULT_STAFF=1 KIND_UNKNOWN_FALLBACK=1 KIND_TECH_KEPT=1 KIND_OPTIONS_COUNT=2 IDENTIFIER_TRIMMED=1 HINT_ANCHORS=2` | 未知 kind（`merchant_member`/`platform_staff`/空）原样透传 → `KIND_UNKNOWN_FALLBACK` 须为 0 且 `UNIT_FAIL` 非 0；options 非 2 项 → `KIND_OPTIONS_COUNT` 非 2 | dev |
| R2 | `bash scripts/verify-3276.sh r2` | `docs/evidence/3276/R2-direct-invite-wiring.txt` | exit 0 且 `NODE_TEST_EXIT=0` `DIRECT_KIND_SELECT=1` `DIRECT_DEFAULT_KIND=1` `DIRECT_PAYLOAD_UTIL=1` `DIRECT_HARDCODED_KIND=0` `DIRECT_PLATFORM_NO_KIND=1` `DIRECT_NAIVE_OLD_FORM_RED=1` | `NODE_TEST_EXIT=0 DIRECT_KIND_SELECT=1 DIRECT_DEFAULT_KIND=1 DIRECT_PAYLOAD_UTIL=1 DIRECT_HARDCODED_KIND=0 DIRECT_PLATFORM_NO_KIND=1 DIRECT_NAIVE_OLD_FORM_RED=1` | 弹窗仍硬编码 `kind: 'merchant_staff'` → `DIRECT_HARDCODED_KIND` 须为 1 且 `DIRECT_PAYLOAD_UTIL` 须为 0；平台分支被塞 kind → `DIRECT_PLATFORM_NO_KIND` 须为 0；旧形态片段未判红 → `DIRECT_NAIVE_OLD_FORM_RED` 须为 0 | dev |
| R3 | `bash scripts/verify-3276.sh r3` | `docs/evidence/3276/R3-tech-collision-hint.txt` | exit 0 且 `NODE_TEST_EXIT=0` `HINT_IMPORTED=1` `HINT_RENDERED_IN_CONFLICT=1` `HINT_NO_NEW_API=1` `HINT_NAIVE_OLD_FORM_RED=1` | `NODE_TEST_EXIT=0 HINT_IMPORTED=1 HINT_RENDERED_IN_CONFLICT=1 HINT_NO_NEW_API=1 HINT_NAIVE_OLD_FORM_RED=1` | 撞库分支只剩通用冲突文案 → `HINT_RENDERED_IN_CONFLICT` 须为 0；组件内新增 `invitesApi` 调用 → `HINT_NO_NEW_API` 须为 0 | dev |
| R4 | `bash scripts/verify-3276.sh r4` | `docs/evidence/3276/R4-staff-collision-invite.txt` | exit 0 且 `NODE_TEST_EXIT=0` `STAFF_KIND_SELECT=1` `STAFF_PAYLOAD_UTIL=1` `STAFF_HARDCODED_KIND=0` `STAFF_NAIVE_OLD_FORM_RED=1` | `NODE_TEST_EXIT=0 STAFF_KIND_SELECT=1 STAFF_PAYLOAD_UTIL=1 STAFF_HARDCODED_KIND=0 STAFF_NAIVE_OLD_FORM_RED=1` | 确认框 `onOk` 仍硬编码 kind → `STAFF_HARDCODED_KIND` 须为 1 且 `STAFF_PAYLOAD_UTIL` 须为 0；旧形态片段未判红 → `STAFF_NAIVE_OLD_FORM_RED` 须为 0 | dev |
| R5 | `bash scripts/verify-3276.sh r5` | `docs/evidence/3276/R5-merchant-cross-tenant-invite.txt` | exit 0 且 `NODE_TEST_EXIT=0` `MEMBER_KIND_SELECT=1` `MEMBER_PAYLOAD_UTIL=1` `MEMBER_HARDCODED_KIND=0` `MEMBER_SAME_TENANT_UNCHANGED=1` `MEMBER_NAIVE_OLD_FORM_RED=1` | `NODE_TEST_EXIT=0 MEMBER_KIND_SELECT=1 MEMBER_PAYLOAD_UTIL=1 MEMBER_HARDCODED_KIND=0 MEMBER_SAME_TENANT_UNCHANGED=1 MEMBER_NAIVE_OLD_FORM_RED=1` | 跨租户分支仍硬编码 kind → `MEMBER_HARDCODED_KIND` 须为 1；同租户绑定被改成邀请 → `MEMBER_SAME_TENANT_UNCHANGED` 须为 0；旧形态片段未判红 → `MEMBER_NAIVE_OLD_FORM_RED` 须为 0 | dev |
| R6 | `bash scripts/verify-3276.sh r6` | `docs/evidence/3276/R6-kind-consistency.txt` | exit 0 且 `NODE_TEST_EXIT=0` `PC_HARDCODED_MERCHANT_KIND=0` `PC_PAYLOAD_UTIL_CALLS=3` `KIND_SET_MATCH=1` `BACKEND_STAFF_CASE=1` `BACKEND_TECH_CASE=1` `BACKEND_DEFAULT_MEMBER=1` | `NODE_TEST_EXIT=0 PC_HARDCODED_MERCHANT_KIND=0 PC_PAYLOAD_UTIL_CALLS=3 KIND_SET_MATCH=1 BACKEND_STAFF_CASE=1 BACKEND_TECH_CASE=1 BACKEND_DEFAULT_MEMBER=1` | 任一处回落硬编码 → `PC_HARDCODED_MERCHANT_KIND` 非 0；前端白名单与后端 kind 集合漂移 → `KIND_SET_MATCH` 须为 0；后端 `default→merchant_member` 被删 → `BACKEND_DEFAULT_MEMBER` 须为 0 | dev |
| R7 | `bash scripts/verify-3276.sh r7` | `docs/evidence/3276/R7-lint-build.txt` | exit 0 且 `ESLINT_EXIT=0` `ESLINT_ERRORS=0` `BUILD_EXIT=0` | `ESLINT_EXIT=0 ESLINT_ERRORS=0 BUILD_EXIT=0` | eslint 报 1 个 `no-undef` → `ESLINT_ERRORS` 须为 1 且行判红；build 失败 → `BUILD_EXIT` 非 0 | dev |
| R8 | `bash scripts/verify-3276.sh r8` | `docs/evidence/3276/R8-docs.txt` | exit 0 且 `DOCS_EXIT=0` `UI_INVITE_KIND_ROW=1` `UI_TECH_COLLISION_HINT=1` `UI_SITE_ROLE_BOUNDARY=1` `API_PC_ENTRY_LINE=1` `API_KIND_WHITELIST=1` | `DOCS_EXIT=0 UI_INVITE_KIND_ROW=1 UI_TECH_COLLISION_HINT=1 UI_SITE_ROLE_BOUNDARY=1 API_PC_ENTRY_LINE=1 API_KIND_WHITELIST=1` | 文档漏写网点角色边界或写成「在商户邀请弹窗选网点角色」→ `UI_SITE_ROLE_BOUNDARY` 须为 0；`api.md` 未写 PC 入口或白名单 → `API_PC_ENTRY_LINE`/`API_KIND_WHITELIST` 须为 0 | architect |

### Workload

- Size: L
- Basis: 2 个新增前端模块（util + 共享控件）+ 4 个改动组件/页面 + 6 个 `node --test` 文件 + 1 个 runner + 2 份核心文档；8 条证据行（>4 触发 L）；后端零改动、无 migration、无新依赖
- Confidence: high

*Model: deepseek/flash*

