## Accepted Plan (Rev 3)

Issue: #2393 — [Sub-task of #2384] S3: 成员详情承载维修师档案（替代独立档案页）
Checks-Index: v1
Tags: code:go, code:js, api-contract, doc

[Core Update Required]

## Rev 3 增补（Round 1 Audit plan_gap：删除旧页/旧常量的既有影响面）

Round 1 Audit（2026-12-30）判定主功能实现符合 Rev.2，但 REJECT 于计划遗漏「删除 `TechnicianProfiles.jsx` 与 `TECHNICIAN_PROFILES_PERMISSION` 的既有影响面」（`root_cause: plan_gap`）。本 Rev.3 在原 Rev.2 基础上正式补齐冻结范围，不改变 D1-D12 主设计：

- **既有测试语义翻转（新增 R8）**：
  - `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`：旧断言（`import TECHNICIAN_PROFILES_PERMISSION`、merchant_admin 可见菜单、`PROTECTED_ROUTE_WIRED=2`）与本单 D7「入口下线」相反；按 AGENTS.md「语义变更：必须翻转旧断言」改写为新语义——常量不再导出、`App.jsx` 无 `/technician-profiles` 菜单/路由、人员管理 `/staff` 菜单/路由仍在；不再依赖 env 位图。
  - `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`：`SIMPLE_EDITORS` 将已删除的 `pages/System/TechnicianProfiles.jsx` 替换为抽取后的 `components/TechnicianProfileFields.jsx`（仍为简化 ReactQuill、无 modules/toolbar/handlers）。
- **核心文档残留清理（扩展 R5）**：
  - `docs/spec/permissions.md`：移除菜单路由矩阵中的「组织管理 / 维修师档案 / `/technician-profiles` / cusPerm: member:invite」旧行；修正 `member:invite` 角色说明中「同时承载维修师档案菜单/路由」的旧表述为「承载 5 个档案端点（独立菜单/路由已下线，档案随 `/staff` 成员详情承载，#2393）」。
  - `docs/spec/ui/ui.md`：§3.34 简化编辑器边界 `StaffManagement.jsx` / `TechnicianProfiles.jsx` → `StaffManagement.jsx` / `TechnicianProfileFields.jsx`；§3.28.1 清除「`/technician-profiles` 重定向落点即本页（重定向实现见 #2393）」矛盾表述，改为「`/technician-profiles` 直接 404（不重定向，#2393）」。
- 重新生成 R5/R8 证据与 `evidence.json`/`pre-ready-2393.json`（R1-R4/R6/R7 沿用实现不变，fix commit 变化后仍需按合同重跑）。

## Rev 2 范围（依据 #2384 IA Rev.3 与 Owner 2026-12-10 裁定）

旧 Plan（Rev.1）写于 #2391 之前，正文与当前代码已漂移；本 Rev.2 以最新 Owner 口径为准：

- 人员管理（`/staff`）仍是唯一入口；成员列表**行点击**打开成员详情抽屉（`MemberDetailDrawer`），承载基础信息、身份、网点、维修师档案（`bio` 富文本 / 专长 `craft+years` / 照片）。
- **档案段落始终显示**（置于详情靠后位置，标题标注「维修师档案（仅与维修师相关）」，对齐 #2384 Owner 裁定「档案段落始终显示」与「删除技师身份不删档案」）。
- 档案读取/编辑/补录复用现有 `technicianApi`（`GET /api/technician-profiles` 的 `user_id` 过滤、`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id`、`POST /api/technician-profiles/:id/photo`）；照片必须走 `FormData` 媒体管线，禁止 `api.post` 直传 JSON。
- 历史档案按 `user_id` 关联展示（如 linghuqi），不做数据迁移；无档案的维修师提供「补录档案」（1:1），不自动建空档案。
- **入口下线（本单负责）**：移除 `App.jsx` 的「维修师档案」菜单项、面包屑映射、`openKeys` 项与 `/technician-profiles` 路由；`TechnicianProfiles.jsx` 删除；`/technician-profiles` 按最新 Owner 裁定**直接不存在（404，不重定向）**（覆盖 Rev.3 评论里的「重定向到 /staff」旧口径）。
- `CreateTechnicianModal.jsx` 保留；同步清理「与 `/staff/direct` 复用」「技师档案」等失效注释/文案。
- 核心文档同步：`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/cases/user-management.md`。

> 语义权威标记：`target_semantics`（以本 Rev.2 与 #2384 Owner 2026-12-10 裁定为准；旧计划 Rev.1 与旧「独立维修师档案页」描述为 `historical_baseline`，不再作为验收口径）。

## 现状核对（只读，可复现）

| # | 事实 | 位置 |
|---|---|---|
| F1 | `/staff` 列表来自 `GET /api/staff/members`，无行点击/成员详情组件；Table 以 `rowKey="id"`（`id ← user_id` 适配）渲染 | `frontend-pc/src/pages/StaffManagement.jsx:186-201`、`:750-770`、`:959-973` |
| F2 | 独立页 `TechnicianProfiles.jsx` 仍挂菜单/面包屑/路由；常量 `TECHNICIAN_PROFILES_PERMISSION` 仅被 App.jsx 与 menuPermissions 引用 | `frontend-pc/src/pages/System/TechnicianProfiles.jsx:23`；`frontend-pc/src/App.jsx:46,402,513,544,780`；`frontend-pc/src/config/menuPermissions.js:122,168` |
| F3 | `technicianApi` 已有 `list/create/update/setStatus/uploadPhoto`；`uploadPhoto` 为 `request(..., { method:'POST', body: formData })` | `frontend-pc/src/services/api.js:549-558` |
| F4 | `GET /api/technician-profiles` 后端 `List` 当前只支持 `status` + `page/page_size`，**没有** `user_id` 过滤；响应行含 `id/user_id/name/photo/photo_thumb/bio/experience/status/updated_at` | `backend/handlers/technician_profile.go:104-141` |
| F5 | `technician_profiles.user_id` 为 `uuid` 且有索引；`Create` 已强制按 `(user_id, tenant_id)` 1:1 防重复（40900） | `backend/models/models.go:1550-1560`；`backend/handlers/technician_profile.go:291-300` |
| F6 | `/staff/members` 行提供 `user_id/username/name/display_name/phone/email/status/identities[]/sites[]{id,name,roles}/has_iam/position`，不含档案字段 | `backend/handlers/staff_members.go:38-56`、`:393-428` |
| F7 | 表单实现（ReactQuill bio + `Form.List` 专长 + `PhotoUploader` 暂存文件）目前在 `TechnicianProfiles.jsx` 内；照片保存在保存档案后经 `uploadPhoto` 上传 | `frontend-pc/src/pages/System/TechnicianProfiles.jsx:81-134`、`:217-243` |
| F8 | 核心文档需同步：人员管理三视图段、`#2049 维修师档案`段、`features.md` 人员管理行、`P-08` 用例、`api.md §1.5.5`；另 `permissions.md` 菜单矩阵与 `member:invite` 说明、`ui.md §3.34` 简化编辑器边界与 `§3.28.1` 旧重定向描述仍残留已下线入口 | `docs/spec/ui/ui.md:3260-3280`、`:3835-3850`、`:4568`、`:4776`；`docs/spec/features.md:101`；`docs/cases/user-management.md:130-160`；`docs/spec/api/api.md:112-126`；`docs/spec/permissions.md:262-263,439` |
| F9 | 既有前端测试 `technicianProfilesAccess-3123.test.mjs` 仍 import 已删除的 `TECHNICIAN_PROFILES_PERMISSION` 并断言 App 菜单/路由接线（`PROTECTED_ROUTE_WIRED=2`），移除常量后 `SyntaxError` | `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs:25,58,67,87-95` |
| F10 | 既有守卫测试 `richTextEditorSingleSource-3733.test.mjs` 的 `SIMPLE_EDITORS` 含已删除的 `pages/System/TechnicianProfiles.jsx`（读取 `ENOENT`），且新组件 `TechnicianProfileFields.jsx` 直接 import `react-quill` 未登记 | `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs:16`；`frontend-pc/src/components/TechnicianProfileFields.jsx:7` |

## 变更设计

### D1 成员详情抽屉

- 新增 `frontend-pc/src/components/MemberDetailDrawer.jsx`（antd `Drawer`，受控 `open/member/onClose`），由 `StaffManagement.jsx` 在行点击时打开：
  - `onRow(record) => ({ onClick: (e) => { if (e.target.closest('button, a, .ant-checkbox-wrapper, .ant-table-selection-column, .ant-popconfirm, .ant-modal, input, select, textarea')) return; setDetailMember(record) } })`；行操作按钮/勾选/删除确认不触发行点击。
  - 展示四块（顺序固定）：**基础信息**（展示名/姓名/用户名/手机/邮箱/状态）、**身份**（`identity_labels` 中文标签）、**网点**（`sites[]` 名称与角色）、**维修师档案（仅与维修师相关）**（始终渲染，见 D4）。
- 只新增抽屉，不改既有「编辑 / 重设密码 / 删除 / 激活 / 批量」入口行为。

### D2 维修师档案读取（复用现有端点，补可选过滤器）

- 后端 `backend/handlers/technician_profile.go` 的 `List` 增加可选 `user_id` query 过滤：`user_id` 非空时先用 `uuid.Parse` 校验（非法 → `400 / 40002`），通过后追加 `Where("user_id = ?", uid)`；其余租户范围解析（`technicianProfileScope`）与分页/状态过滤保持不变。
- 前端抽屉在 `canViewTechnicianProfile` 为真时调用 `technicianApi.list({ user_id: member.id, page_size: 20 })`，并用纯函数 `pickTechnicianProfile(rows, member.id)` 仅取 `user_id` 匹配的行（1:1；无匹配返回 `null`）——**历史档案按 `user_id` 关联**，不依赖旧独立页缓存、不新建重复档案。
- 权限门控（单一纯函数出口，`frontend-pc/src/utils/technicianProfileForm.js`）：
  - `canViewTechnicianProfileOnStaffPage(role)`：`merchant_admin` 与平台只读角色（`system_admin` / `platform_staff`）为真；`site_admin` / `site_member` / 未知为假（后端 `member:invite` 对网点角色 403/40305）。
  - `canEditTechnicianProfileOnStaffPage(role, memberStatus, profileStatus)`：仅 `merchant_admin` 且成员 `status === 'active'` 且档案（如存在）`status === 'active'` 时为真。
  - 不可查看者仍渲染「维修师档案（仅与维修师相关）」段落，但只显示权限提示、不发起 `technicianApi` 请求（避免 403 噪音）。
- 无档案处理（D3）：仅当成员身份含 `repair_technician`（`is_technician`）且 `canEdit` 为真时提供「补录档案」入口；因后端 `Create` 会写入 IAM `repair_technician` 能力，**不得**在非技师成员上提供创建档案入口，避免误授能力。

### D3 档案编辑 / 补录（抽取共享字段组件，禁止复制）

- 新增 `frontend-pc/src/components/TechnicianProfileFields.jsx`：从待删除的 `TechnicianProfiles.jsx` 抽取现有表单字段实现（`ReactQuill` 简介、`Form.List` 专长 `craft + years`、`PhotoUploader` 选择即本地预览、暂存 `pendingPhoto`），供抽屉复用；**不保留第二份表单实现**。
- 新增 `frontend-pc/src/utils/technicianProfileForm.js`（纯函数，`node --test` 可覆盖）：
  - `parseExperience(raw)`（数组/JSON 字符串/非法输入 → `[]`）；
  - `buildExperiencePayload(items)`（过滤空 `craft`，`Number(years) || 0`）；
  - `pickTechnicianProfile(rows, userId)`；
  - `canViewTechnicianProfileOnStaffPage(role)` / `canEditTechnicianProfileOnStaffPage(role, memberStatus, profileStatus)`。
- 编辑已有档案：`technicianApi.update(profile.id, { bio, experience })` 成功后，若有 `pendingPhoto` 再 `technicianApi.uploadPhoto(profile.id, formData)`（`FormData.append('file', file)`），随后重新按 `user_id` 拉取档案刷新展示。
- 补录档案：`technicianApi.create({ user_id: member.id, bio, experience })` 成功后若有 `pendingPhoto` 再 `technicianApi.uploadPhoto(resp.data.id, formData)`，随后刷新；1:1 重复冲突（40900）沿用 `FormConflictAlert` 持久提示，不误报为系统错误。
- 错误处理：接口失败走既有 `userFacingErrorMessage` / `message.error`，禁止静默吞错。
- 不在本单提供 `setStatus` 启停或删除档案动作（见 Out of Scope / Decision Lock）。

### D4 档案段落状态语义

| 状态 | 展示 | 可编辑/补录 |
|---|---|---|
| merchant_admin + 有档案 + 成员 active + 档案 active | 照片/bio 富文本/专长/状态 | 可编辑（含照片） |
| merchant_admin + 无档案 + 成员为技师 + 成员 active | 「暂无维修师档案」 | 可补录（`POST /api/technician-profiles`，写 `user_id`） |
| 有历史档案（如 linghuqi，即使身份标签不全） | 正常显示历史档案 | 按 `canEdit` 决定；**不得**触发重复创建 |
| 成员非 active（停用/未激活）或档案 inactive | 只读显示 + 停用/只读说明 | 不可编辑（不删除档案行） |
| 非 merchant_admin（site_admin/site_member） | 段落在、显示权限提示 | 不可编辑、不发请求 |
| 平台只读角色（system_admin/platform_staff） | 若可读取则只读显示 | 不可编辑 |
| 非技师成员且无档案 | 「无维修师档案」 | 不提供补录入口 |

### D5 入口下线

- `frontend-pc/src/App.jsx`：移除 `TechnicianProfiles` import、菜单项「维修师档案」、`openKeys` 中的 `/technician-profiles`、`routeMap` 面包屑映射、`/technician-profiles` `<Route>`；并按品牌常量清理未使用的 `TECHNICIAN_PROFILES_PERMISSION` import。
- `frontend-pc/src/config/menuPermissions.js`：移除不再使用的 `TECHNICIAN_PROFILES_PERMISSION` 定义与导出（若 grep 确认零引用）。
- 删除 `frontend-pc/src/pages/System/TechnicianProfiles.jsx`。
- `frontend-pc/src/components/CreateTechnicianModal.jsx`：更新「入口两处复用：`/staff` 与 `/staff/direct`」等失效注释，以及提示文案中对已下线「技师档案」页的引用（保留组件与创建逻辑不变）。
- `/technician-profiles` 不做重定向，按 Owner 2026-12-10 裁定直接 404（无匹配路由渲染）。
- **影响面同步（Rev.3）**：
  - `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`：按新语义重写（旧断言翻转，见下表），不再静态 import 已删除常量。
  - `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`：`SIMPLE_EDITORS` 中 `pages/System/TechnicianProfiles.jsx` → `components/TechnicianProfileFields.jsx`。

#### 语义翻转（既有断言，AGENTS.md 强制）

| 文件 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs` | `import TECHNICIAN_PROFILES_PERMISSION`；merchant_admin 菜单可见；`PROTECTED_ROUTE_WIRED=2` | 常量不再导出；`App.jsx` 无 `/technician-profiles` 菜单/路由；`/staff` 菜单/路由保留 | #2393 D7「独立入口下线、直接 404」（Owner 2026-12-10） |
| `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs` | `SIMPLE_EDITORS` 含 `pages/System/TechnicianProfiles.jsx` | `SIMPLE_EDITORS` 含 `components/TechnicianProfileFields.jsx`（简化编辑器审计 + `T3733_NO_THIRD_COPY=1`） | 旧页已删除；新组件是唯一简化 ReactQuill 使用点 |
| `docs/spec/permissions.md` | 菜单矩阵含 `维修师档案 /technician-profiles`；`member:invite` 说明称承载菜单/路由 | 菜单矩阵行移除；说明改为仅承载 5 个档案端点、档案随 `/staff` 成员详情承载 | 与 D7 一致 |
| `docs/spec/ui/ui.md` | §3.34 简化编辑器列 `TechnicianProfiles.jsx`；§3.28.1 称 `/technician-profiles` 重定向到 `/staff?scope=` | §3.34 列 `TechnicianProfileFields.jsx`；§3.28.1 明确 `/technician-profiles` 直接 404 不重定向 | 与 D7 及 #3733 守卫一致 |

### D6 核心文档同步（文档先行）

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 人员管理三视图只描述列表/筛选；`#2049 维修师档案` 仍写独立页 `System/TechnicianProfiles.jsx` + 菜单入口 + `member:invite` 路由；§3.34 简化编辑器仍列已删除的 `TechnicianProfiles.jsx`；§3.28.1 仍称 `/technician-profiles` 重定向到本页 | 在人员管理段增「行点击 → 成员详情抽屉」四块（含始终显示的维修师档案段 + 权限/状态语义）；把 `#2049` 改为「独立页/菜单/路由已下线（404）；档案在成员详情承载：查看/编辑 `PUT`、照片媒体管线、无档案技师补录 `POST`、历史按 `user_id` 关联、停用只读不删行」；§3.34 简化编辑器边界改为 `StaffManagement.jsx` / `TechnicianProfileFields.jsx`；§3.28.1 改为 `/technician-profiles` 直接 404（不重定向，#2393） | 入口下线与档案承载位置变更，设计文档口径必须与实现一致 |
| `docs/spec/features.md` | 人员管理 bullet 只写 Tab/筛选/只读 | 补「成员行 → 成员详情承载维修师档案（bio/专长/照片）查看/编辑/补录；无独立维修师档案入口」 | 功能清单与 IA 对齐 |
| `docs/spec/api/api.md` | §1.5.5 列表只写归属口径，无 `user_id` 过滤 | 在 `GET /api/technician-profiles` 条目补可选 query `user_id`（UUID；非法 → 400/40002；1:1；不改变租户范围），并注明供成员详情按 `user_id` 读取历史档案 | 新增 query 参数属对外契约 |
| `docs/cases/user-management.md` | P-08 只写独立维修师档案归属与餐单可见性 | 补「档案随成员详情承载、独立页已下线、历史档案按 `user_id` 展示（linghuqi）不迁移、停用不删档案」 | 用例口径与 Owner 裁定同步 |
| `docs/spec/permissions.md` | 菜单路由矩阵 L439 仍列「组织管理 / 维修师档案 / `/technician-profiles` / cusPerm: member:invite」行；L262-263 角色说明称 `member:invite` 同时承载维修师档案菜单/路由 | 删除 L439 菜单行；L262-263 改为 `member:invite` 承载 5 个档案端点（独立菜单/路由已下线，档案随 `/staff` 成员详情承载，#2393） | 入口下线后权限文档不得继续声明不存在的菜单/路由 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 档案按 `user_id` 过滤 | `backend/handlers/technician_profile.go`、`backend/handlers/technician_profile_filter_2393_test.go` | `GET /api/technician-profiles` | 带 `user_id`（有档案/无档案/他租户/非法 UUID） | linux（一次性 PG 测试库，定向 Go 测试） | 仅返回匹配行；无档案空列表；跨租户 0 行；非法 UUID 400/40002；`go build ./...` exit 0 | `docs/evidence/2393/R1-api-user-filter.txt` |
| R2 档案纯函数 | `frontend-pc/src/utils/technicianProfileForm.js`、`frontend-pc/src/utils/technicianProfileForm.test.js` | `node --test` | 经验解析/非法输入、专长提交过滤、按 `user_id` 选行、查看/编辑权限×成员状态 | Node 运行时（无 DOM） | 12 个 token 全绿 + 末行 `RESULT: PASS` | `docs/evidence/2393/R2-units.txt` |
| R3 成员详情抽屉（真实 DOM） | `frontend-pc/src/components/MemberDetailDrawer.jsx`、`frontend-pc/src/components/TechnicianProfileFields.jsx`、`frontend-pc/src/pages/StaffManagement.jsx`、`scripts/verify-2393.mjs` | `/staff` 行点击 | 有档案/历史档案 linghuqi/无档案技师/成员停用/site_admin 只读 | PC（esbuild + headless Chromium DOM + `window.fetch` 路由表） | 行点击打开抽屉、四块渲染、档案段始终显示且带标注；历史档案展示且无重复创建请求；保存调 `PUT /api/technician-profiles/:id`；照片上传为 `FormData` 调 `POST /api/technician-profiles/:id/photo`；补录调 `POST /api/technician-profiles` 带 `user_id`；只读角色无编辑入口且不请求档案接口 | `docs/evidence/2393/R3-member-detail-dom.txt` |
| R4 独立入口下线（DOM 渲染） | `frontend-pc/src/App.jsx`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/pages/System/TechnicianProfiles.jsx` | 菜单与 `/technician-profiles` | merchant_admin 渲染 | PC（esbuild + headless Chromium DOM） | 菜单无「维修师档案」；访问 `/technician-profiles` 无该页渲染（404/无内容）；`/staff` 正常；独立页文件已删除 | `docs/evidence/2393/R4-entry-removal-dom.txt` |
| R5 核心文档口径 | `docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/cases/user-management.md`、`docs/spec/permissions.md` | — | — | — | 9 个 `DOC_*` token 全部命中（含 permissions 旧菜单行移除、ui §3.34 新组件、ui 无 `/technician-profiles` 重定向残留） | `docs/evidence/2393/R5-docs.txt` |
| R6 PC 构建 | `frontend-pc` | `npm --prefix frontend-pc run build` | 修后工作树 | linux | `BUILD_RC=0`，产物含 "built in" / `index.html` | `docs/evidence/2393/R6-build.txt` |
| R7 改动文件 lint | `frontend-pc/src/components/MemberDetailDrawer.jsx`、`frontend-pc/src/components/TechnicianProfileFields.jsx`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/components/CreateTechnicianModal.jsx`、`frontend-pc/src/App.jsx`、`frontend-pc/src/utils/technicianProfileForm.js`、`frontend-pc/src/config/menuPermissions.js` | `npx eslint` | 修后工作树 | linux | 静态 lint（不渲染 DOM）`ESLINT_EXIT=0`、`ESLINT_ERRORS=0` | `docs/evidence/2393/R7-eslint.txt` |
| R8 既有前端测试回归（语义翻转） | `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`、`frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`、`scripts/verify-2393.sh` | `node --test`（两文件） | 修后工作树 | linux（Node v22，无 DOM） | 两个测试 exit 0；入口常量/菜单/路由下线断言翻转；`SIMPLE_EDITORS` 指向 `TechnicianProfileFields.jsx` 且 `T3733_NO_THIRD_COPY=1` | `docs/evidence/2393/R8-existing-tests.txt` |

## Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 成员详情形态 | PC 端抽屉（`MemberDetailDrawer`）；行点击打开；不新增独立路由 |
| D2 | 档案读取方式 | 复用 `GET /api/technician-profiles` 并新增可选 `user_id` 过滤（不改权限/归属）；前端 `pickTechnicianProfile` 取匹配行 |
| D3 | 档案编辑/补录端点 | `PUT /api/technician-profiles/:id`、`POST /api/technician-profiles`、`POST /api/technician-profiles/:id/photo`；照片必须 `FormData`，禁止 `api.post` JSON 直传 |
| D4 | 档案段落可见性 | **始终显示**（靠后 + 标题「维修师档案（仅与维修师相关）」）；无权限角色显示权限提示而非隐藏段落 |
| D5 | 补录入口条件 | 仅「成员身份含 `repair_technician` 且无档案且可编辑」显示；非技师成员不提供补录（避免后端 Create 误授 IAM 能力） |
| D6 | 停用/删除语义 | 不删除档案行；成员非 active 或档案 inactive 时只读；本单不做 `setStatus` 启停切换 |
| D7 | 独立入口下线 | 删除菜单/面包屑/`openKeys`/路由/独立页与未用常量；`/technician-profiles` 直接 404（不重定向，取 Owner 2026-12-10 最新裁定，覆盖 Rev.3 旧文字）；既有测试与文档中引用该入口的断言/描述同步翻转清理（Rev.3） |
| D8 | `CreateTechnicianModal` | 保留；仅同步失效注释/文案（移除 `/staff/direct` 与独立档案页引用） |
| D9 | 核心文档 | `ui.md`、`features.md`、`api.md`、`user-management.md`、`permissions.md` 五处（Rev.3 补 permissions.md 的菜单矩阵/角色说明与 ui §3.34/§3.28.1 残留）；其余核心文档不改 |
| D10 | 证据形态 | UI 行 R3/R4 必须真实 DOM（esbuild + headless Chromium）；R2 纯函数 node test；R1 Go 定向测试；R5 仅文档静态断言；R8 既有 frontend-pc 测试 `node --test` 回归 |
| D11 | 边界与工具 | 重命令（`go build/test`、`npm build`）在 `/work` 经 `$HOME/.config/opencode/scripts/heavy-run.sh`；`analyze` 不改代码；`### Workload` = L |
| D12 | 权限兼容 | site_admin/site_member 无 `member:invite`：不请求档案接口；平台只读角色允许只读查看但无编辑入口 |
| D13 | 既有测试归属（Rev.3） | `technicianProfilesAccess-3123.test.mjs` 按新语义翻转而非删除（保留入口下线守卫）；`richTextEditorSingleSource-3733.test.mjs` 的 `SIMPLE_EDITORS` 指向 `components/TechnicianProfileFields.jsx`；两测试均纳入 R8 |

## Out of Scope

- 移动端 / H5 / weapp 的档案展示与编辑（仅 PC 管理后台）。
- 统一创建成员对话框、身份列表+添加、互斥规则与多网点配置（由后续单承接）。
- `/staff/direct` 页面及其路由本身的存废（本单不改该页；仅清理 `CreateTechnicianModal` 中的失效引用）。
- 档案审核流、历史版本、`setStatus` 启停按钮、删除档案行或数据迁移。
- 后端权限矩阵调整、新增档案端点、DDL/模型变更。
- 其它核心文档与运营手册（`docs/ops/*`）的同步。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 同商户 2 用户（一有档案一无档案）+ 他租户用户 | `GET /api/technician-profiles?user_id=` | `docs/evidence/2393/R1-api-user-filter.txt` | `GO_BUILD_EXIT=0`、`GO_TEST_EXIT=0`、`FILTER_MATCHES_OWNER=1`、`FILTER_EMPTY_WHEN_NONE=1`、`FILTER_ISOLATES_TENANT=1`、`FILTER_INVALID_USER_ID_400=1` | 去掉 `user_id` 过滤 → `FILTER_MATCHES_OWNER=0`；不校验 UUID → `FILTER_INVALID_USER_ID_400=0` |
| R2 | 经验 JSON 字符串/数组/坏 JSON、空 craft、多档案行、角色×状态矩阵 | `node --test src/utils/technicianProfileForm.test.js` | `docs/evidence/2393/R2-units.txt` | `UNITS_FAIL=0`、`PARSE_ARRAY_LEN=2`、`PARSE_BAD_JSON_EMPTY=1`、`BUILD_EXPERIENCE_FILTERS_BLANK=1`、`PICK_PROFILE_BY_USER=1`、`PICK_PROFILE_MISSING=1`、`VIEW_MERCHANT_ALLOWED=1`、`VIEW_PLATFORM_ALLOWED=1`、`VIEW_SITE_DENIED=1`、`EDIT_MERCHANT_ALLOWED=1`、`EDIT_SITE_DENIED=1`、`EDIT_INACTIVE_MEMBER_DENIED=1` | 允许 site_admin 编辑 → `EDIT_SITE_DENIED=0`；坏 JSON 抛错 → `PARSE_BAD_JSON_EMPTY=0` |
| R3 | 四条成员行：有档案 / 历史 linghuqi / 无档案技师 / 停用成员；另渲染 site_admin | `/staff` 行点击（DOM render + click + fetch 路由表） | `docs/evidence/2393/R3-member-detail-dom.txt` | `DOM_ERRORS=0`、`DOM_ROW_CLICK_OPEN=1`、`DOM_SECTIONS=4`、`DOM_PROFILE_SECTION_ALWAYS=1`、`DOM_PROFILE_LABEL=1`、`DOM_LEGACY_DISPLAYED=1`、`DOM_LEGACY_NO_CREATE=1`、`DOM_EDIT_SAVES_PUT=1`、`DOM_PHOTO_USES_FORM_DATA=1`、`DOM_CREATE_EMPTY_PROFILE_ENTRY=1`、`DOM_CREATE_POST_USER_ID=1`、`DOM_INACTIVE_READONLY=1`、`DOM_SITE_ADMIN_READONLY=1` | 去掉行点击 → `DOM_ROW_CLICK_OPEN=0`；历史档案走创建 → `DOM_LEGACY_NO_CREATE=0`；照片用 JSON → `DOM_PHOTO_USES_FORM_DATA=0` |
| R4 | merchant_admin 渲染菜单 + `/technician-profiles` | DOM render App 路由 | `docs/evidence/2393/R4-entry-removal-dom.txt` | `DOM_MENU_NO_TECH_PROFILES=1`、`DOM_ROUTE_TECH_PROFILES_404=1`、`DOM_STAFF_ROUTE_OK=1`、`TECH_PROFILES_PAGE_FILE_ABSENT=1` | 恢复菜单项 → `DOM_MENU_NO_TECH_PROFILES=0`；恢复路由 → `DOM_ROUTE_TECH_PROFILES_404=0`；文件仍在 → `TECH_PROFILES_PAGE_FILE_ABSENT=0` |
| R5 | 修后五份文档（含权限矩阵与 ui §3.34/§3.28.1） | grep 断言 | `docs/evidence/2393/R5-docs.txt` | `DOC_UI_DETAIL=1`、`DOC_UI_ENTRY_REMOVED=1`、`DOC_UI_SECTION_ALWAYS=1`、`DOC_FEATURES_DETAIL=1`、`DOC_CASES_DETAIL=1`、`DOC_API_USER_FILTER=1`、`DOC_PERMISSIONS_ENTRY_REMOVED=1`、`DOC_UI_RICHTEXT_SIMPLE_EDITORS=1`、`DOC_UI_NO_TECH_REDIRECT=1` | 删除 `user_id` 过滤文档行 → `DOC_API_USER_FILTER=0`；保留独立档案页描述 → `DOC_UI_ENTRY_REMOVED=0`；恢复 permissions 旧菜单行 → `DOC_PERMISSIONS_ENTRY_REMOVED=0`；ui §3.34 保留旧 `TechnicianProfiles.jsx` → `DOC_UI_RICHTEXT_SIMPLE_EDITORS=0`；ui 恢复 `/technician-profiles` 重定向描述 → `DOC_UI_NO_TECH_REDIRECT=0` |
| R6 | 修后工作树 | `npm --prefix frontend-pc run build` | `docs/evidence/2393/R6-build.txt` | `BUILD_RC=0`、`BUILD_INDEX_HTML=1` | 引入未定义标识符 → `BUILD_RC` 非 0 |
| R7 | 七个改动前端文件 | `npx eslint` | `docs/evidence/2393/R7-eslint.txt` | `ESLINT_EXIT=0`、`ESLINT_ERRORS=0` | 加未定义变量 → `ESLINT_ERRORS` 大于 0 |
| R8 | 语义翻转后的两个既有测试文件 + 当前源码/守卫 | `node --test tests/technicianProfilesAccess-3123.test.mjs` 与 `node --test tests/richTextEditorSingleSource-3733.test.mjs` | `docs/evidence/2393/R8-existing-tests.txt` | `ACCESS_TEST_RC=0`、`RICH_TEXT_TEST_RC=0`、`TECH_PROFILES_PERMISSION_CONST_ABSENT=1`、`TECH_PROFILES_MENU_ABSENT=1`、`TECH_PROFILES_ROUTE_ABSENT=1`、`STAFF_ROUTE_KEPT=1`、`T3733_SIMPLE_EDITORS_AUDITED=1`、`T3733_NO_THIRD_COPY=1` | 恢复 `TECHNICIAN_PROFILES_PERMISSION` 导出/调用 → `TECH_PROFILES_PERMISSION_CONST_ABSENT=0`；恢复菜单/路由 → `TECH_PROFILES_MENU_ABSENT=0`；`SIMPLE_EDITORS` 仍列已删除页 → `RICH_TEXT_TEST_RC` 非 0 且 `T3733_SIMPLE_EDITORS_AUDITED=0` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2393.sh r1 > docs/evidence/2393/R1-api-user-filter.txt 2>&1` | `docs/evidence/2393/R1-api-user-filter.txt` | `GO_BUILD_EXIT=0`、`GO_TEST_EXIT=0`、`FILTER_MATCHES_OWNER=1`、`FILTER_EMPTY_WHEN_NONE=1`、`FILTER_ISOLATES_TENANT=1`、`FILTER_INVALID_USER_ID_400=1` | `0` / `0` / `1` / `1` / `1` / `1` | 去掉过滤 → `FILTER_MATCHES_OWNER` 变 0；接受非法 UUID → `FILTER_INVALID_USER_ID_400` 变 0 | dev |
| R2 | `bash scripts/verify-2393.sh r2 > docs/evidence/2393/R2-units.txt 2>&1` | `docs/evidence/2393/R2-units.txt` | `UNITS_FAIL=0`、`PARSE_ARRAY_LEN=2`、`PARSE_BAD_JSON_EMPTY=1`、`BUILD_EXPERIENCE_FILTERS_BLANK=1`、`PICK_PROFILE_BY_USER=1`、`PICK_PROFILE_MISSING=1`、`VIEW_MERCHANT_ALLOWED=1`、`VIEW_PLATFORM_ALLOWED=1`、`VIEW_SITE_DENIED=1`、`EDIT_MERCHANT_ALLOWED=1`、`EDIT_SITE_DENIED=1`、`EDIT_INACTIVE_MEMBER_DENIED=1` | `0` / `2` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` | 允许网点角色编辑 → `EDIT_SITE_DENIED` 变 0；坏 JSON 抛错 → `PARSE_BAD_JSON_EMPTY` 变 0 | dev |
| R3 | `bash scripts/verify-2393.sh r3 > docs/evidence/2393/R3-member-detail-dom.txt 2>&1` | `docs/evidence/2393/R3-member-detail-dom.txt` | `DOM_ERRORS=0`、`DOM_ROW_CLICK_OPEN=1`、`DOM_SECTIONS=4`、`DOM_PROFILE_SECTION_ALWAYS=1`、`DOM_PROFILE_LABEL=1`、`DOM_LEGACY_DISPLAYED=1`、`DOM_LEGACY_NO_CREATE=1`、`DOM_EDIT_SAVES_PUT=1`、`DOM_PHOTO_USES_FORM_DATA=1`、`DOM_CREATE_EMPTY_PROFILE_ENTRY=1`、`DOM_CREATE_POST_USER_ID=1`、`DOM_INACTIVE_READONLY=1`、`DOM_SITE_ADMIN_READONLY=1` | `0` / `1` / `4` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` | 去掉行点击 → `DOM_ROW_CLICK_OPEN` 变 0；历史档案发起创建 → `DOM_LEGACY_NO_CREATE` 变 0；照片走 JSON → `DOM_PHOTO_USES_FORM_DATA` 变 0 | dev |
| R4 | `bash scripts/verify-2393.sh r4 > docs/evidence/2393/R4-entry-removal-dom.txt 2>&1` | `docs/evidence/2393/R4-entry-removal-dom.txt` | `DOM_MENU_NO_TECH_PROFILES=1`、`DOM_ROUTE_TECH_PROFILES_404=1`、`DOM_STAFF_ROUTE_OK=1`、`TECH_PROFILES_PAGE_FILE_ABSENT=1` | `1` / `1` / `1` / `1` | 恢复菜单项 → `DOM_MENU_NO_TECH_PROFILES` 变 0；恢复路由 → `DOM_ROUTE_TECH_PROFILES_404` 变 0 | dev |
| R5 | `bash scripts/verify-2393.sh r5 > docs/evidence/2393/R5-docs.txt 2>&1` | `docs/evidence/2393/R5-docs.txt` | `DOC_UI_DETAIL=1`、`DOC_UI_ENTRY_REMOVED=1`、`DOC_UI_SECTION_ALWAYS=1`、`DOC_FEATURES_DETAIL=1`、`DOC_CASES_DETAIL=1`、`DOC_API_USER_FILTER=1`、`DOC_PERMISSIONS_ENTRY_REMOVED=1`、`DOC_UI_RICHTEXT_SIMPLE_EDITORS=1`、`DOC_UI_NO_TECH_REDIRECT=1` | `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` / `1` | 删 api 文档行 → `DOC_API_USER_FILTER` 变 0；保留独立页描述 → `DOC_UI_ENTRY_REMOVED` 变 0；恢复 permissions 旧菜单行 → `DOC_PERMISSIONS_ENTRY_REMOVED` 变 0；ui §3.34 保留旧组件名 → `DOC_UI_RICHTEXT_SIMPLE_EDITORS` 变 0；ui 恢复重定向描述 → `DOC_UI_NO_TECH_REDIRECT` 变 0 | dev |
| R6 | `bash scripts/verify-2393.sh r6 > docs/evidence/2393/R6-build.txt 2>&1` | `docs/evidence/2393/R6-build.txt` | `BUILD_RC=0`、`BUILD_INDEX_HTML=1` | `0` / `1` | 引入未定义标识符 → `BUILD_RC` 非 0 | dev |
| R7 | `bash scripts/verify-2393.sh r7 > docs/evidence/2393/R7-eslint.txt 2>&1` | `docs/evidence/2393/R7-eslint.txt` | `ESLINT_EXIT=0`、`ESLINT_ERRORS=0` | `0` / `0` | 加未定义变量 → `ESLINT_ERRORS` 大于 0 | dev |
| R8 | `bash scripts/verify-2393.sh r8 > docs/evidence/2393/R8-existing-tests.txt 2>&1` | `docs/evidence/2393/R8-existing-tests.txt` | `ACCESS_TEST_RC=0`、`RICH_TEXT_TEST_RC=0`、`TECH_PROFILES_PERMISSION_CONST_ABSENT=1`、`TECH_PROFILES_MENU_ABSENT=1`、`TECH_PROFILES_ROUTE_ABSENT=1`、`STAFF_ROUTE_KEPT=1`、`T3733_SIMPLE_EDITORS_AUDITED=1`、`T3733_NO_THIRD_COPY=1` | `0` / `0` / `1` / `1` / `1` / `1` / `1` / `1` | 恢复常量导出/引用 → `TECH_PROFILES_PERMISSION_CONST_ABSENT` 变 0；恢复菜单/路由 → `TECH_PROFILES_MENU_ABSENT`/`TECH_PROFILES_ROUTE_ABSENT` 变 0；`SIMPLE_EDITORS` 保留旧页 → `RICH_TEXT_TEST_RC` 非 0 且 `T3733_SIMPLE_EDITORS_AUDITED` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2393/R1-api-user-filter.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R2-units.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R3-member-detail-dom.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R4-entry-removal-dom.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R5-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R6-build.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R7-eslint.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/2393/R8-existing-tests.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Core Document 一致性扫描

`AGENTS.md ## Core Documents` 逐项核对（只列与本单相关）：

| 核心文档 | 关系 | 处置 |
|---|---|---|
| `docs/spec/ui/ui.md` | 人员管理三视图 + `#2049 维修师档案` + `§3.34` 简化编辑器 + `§3.28.1` 旧重定向描述 | 改（Core Update，R5 断言） |
| `docs/spec/features.md` | 人员管理 bullet | 改（Core Update，R5 断言） |
| `docs/spec/api/api.md` | `GET /api/technician-profiles` 新增 `user_id` query | 改（Core Update，R5 断言） |
| `docs/cases/user-management.md` | P-08 档案归属/入口 | 改（Core Update，R5 断言） |
| `docs/spec/permissions.md` | 菜单路由矩阵 L439 旧入口行 + 角色说明 L262-263 旧菜单/路由表述（权限位与角色定义零改动） | 改（Core Update，R5 断言；仅清理已下线菜单/路由描述） |
| `docs/ops/account-lifecycle.md` | 账户生命周期 | 不改（本单不写账号状态） |
| `docs/cases/h5-weapp-differences.md` | H5/weapp 差异 | 不改（纯 PC 后台） |
| `docs/topics/iam/iam.md` | IAM 集成（symlink） | 不改（禁止本地修改） |
| `docs/spec/api/api.md` 其他章节 / `README.md` / `AGENTS.md` | 其它 | 不改 |

## Input Truth & Tool Preflight

- **Source of truth**：Issue #2393 正文 + #2384 Rev.3 评论 + #2384 Owner 2026-12-10 裁定（最新）；后端 `backend/handlers/technician_profile.go` 的字段/1:1/租户范围；`frontend-pc/src/pages/System/TechnicianProfiles.jsx` 既有表单实现；`frontend-pc/src/utils/staffMembersView.js` 行适配口径。
- **差异核对**：Rev.3 评论 said `/technician-profiles` 重定向到 `/staff`，Owner 2026-12-10 更新为「删除并直接 404」→ 采用最新 Owner 裁定（D7）。旧 Rev.1 计划的 `axios`/移动端 `RichContent` 口径不适用 PC（PC 用 `ReactQuill` + `dangerouslySetInnerHTML`/`ql-editor` 渲染），已纠正。
- **工具盲区**：抽屉交互、上传 FormData、路由 404 属运行时 → R3/R4 真实 DOM（esbuild + headless Chromium + `window.fetch` 路由表）；纯逻辑抽到 `technicianProfileForm.js` 由 R2 覆盖；文档只做静态断言 R5；既有测试语义翻转与守卫白名单同步由 R8 `node --test` 覆盖。
- **fixture → expected 推演**：R1 两用户一档案（`FILTER_MATCHES_OWNER=1`）+ 无档案用户（`FILTER_EMPTY_WHEN_NONE=1`）+ 他租户（`FILTER_ISOLATES_TENANT=1`）+ 非法 UUID（400）；R2 经验 `'[{"craft":"钢琴","years":12},...]'` → len 2，坏 JSON → `[]`，空 craft 过滤，多行选匹配 user_id，角色/状态矩阵逐格布尔；R3 四成员行 + site_admin，历史 user `linghuqi` 档案只展示不创建；R4 App 无菜单/路由；R8 改写后的入口测试断言常量/菜单/路由均不存在且 `/staff` 保留（4 个 token 全 1），`richTextEditorSingleSource-3733` 五个子测试全 pass（`SIMPLE_EDITORS` 指向新组件、负例注入仍可检出）。
- **负例可判定性**：每行 G0 已给出「改一处源码/文档即翻转 token」的负例；R3/R4 的 DOM 断言由 verify-2393.mjs 输出 `DOM_*` 整数 token；R8 的访问测试 token 由改写后的 `technicianProfilesAccess-3123.test.mjs` 输出，富文本守卫 token 由 `richTextEditorSingleSource-3733.test.mjs` 输出。
- **规则冲突规避**：构建用 `npm --prefix frontend-pc run build`；Go 命令在 `cd backend &&` 下运行；重命令在 `/work` 经 `heavy-run.sh`；矩阵/合同避免 `go test` 包级全量（仅 `-run` 定向 + `go build ./...` 编译）。
- **检查模块**：`select-checks.sh --tags "code:go,code:js,api-contract,doc" --files "<预计 Files>" --list` → `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`；其余模块未选中，按「未选中即禁止打开」执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`（含 core-doc-check/core-update-audit：已在本计划 Core Update 表逐条内联；frontend-ui-interaction-check：控件可见可点由 R3/R4 真实 DOM 承担；rich-content-check：PC 无 `RichContent`，富文本编辑用既有 `ReactQuill`）；`WARN:CHECK_UNKNOWN_TAG`：无。

## 端点核对（api-endpoint-check）

本计划涉及的端点（完整 `METHOD /api/path`，来源 `backend/main.go`）：

- `GET /api/technician-profiles`（`backend/main.go:413`；本单为其增加可选 `user_id` query）
- `POST /api/technician-profiles`（`backend/main.go:414`；无档案技师补录）
- `PUT /api/technician-profiles/:id`（`backend/main.go:415`；编辑档案）
- `POST /api/technician-profiles/:id/photo`（`backend/main.go:418`；照片媒体管线，FormData）
- `GET /api/staff/members`（`backend/main.go:254`；成员列表与行数据源）
- `GET /api/users/me`（`backend/main.go:818`；页面读取 business_role）
- `GET /api/sites/tree`（`backend/main.go:528`；既有网点筛选/展示）

前端 `services/api.js` 的 `API_BASE_URL` 已含 `/api`，调用路径只写 `/technician-profiles` 等相对路径，不重复拼接前缀。

## Dependencies

**依赖**: 无

（架构前置 S1 壳已完成并 `status:done`；本单只依赖当前主干即可执行。父单与后续单见 Decision Lock，不构成执行阻塞。）

### Files（变更文件清单）

- `backend/handlers/technician_profile.go`（D2：List 增可选 `user_id` 过滤 + UUID 校验）
- `backend/handlers/technician_profile_filter_2393_test.go`（R1 定向测试）
- `frontend-pc/src/utils/technicianProfileForm.js`（纯函数：经验解析/提交、按 user_id 选行、查看/编辑权限）
- `frontend-pc/src/utils/technicianProfileForm.test.js`（R2 node test）
- `frontend-pc/src/components/TechnicianProfileFields.jsx`（从旧页抽取的共享表单字段组件）
- `frontend-pc/src/components/MemberDetailDrawer.jsx`（成员详情抽屉 + 档案查看/编辑/补录）
- `frontend-pc/src/pages/StaffManagement.jsx`（行点击打开抽屉）
- `frontend-pc/src/components/CreateTechnicianModal.jsx`（同步失效注释/文案）
- `frontend-pc/src/App.jsx`（移除菜单/面包屑/openKeys/路由/import）
- `frontend-pc/src/config/menuPermissions.js`（移除未用常量）
- `frontend-pc/src/pages/System/TechnicianProfiles.jsx`（删除）
- `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`（R8：D7 语义翻转——常量/菜单/路由下线断言，R8 token）
- `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`（R8：`SIMPLE_EDITORS` 换为 `components/TechnicianProfileFields.jsx`）
- `docs/spec/ui/ui.md`（人员管理三视图 + #2049 维修师档案 + §3.34 简化编辑器 + §3.28.1 去除 `/technician-profiles` 重定向残留）
- `docs/spec/features.md`（人员管理 bullet）
- `docs/spec/api/api.md`（§1.5.5 `GET /api/technician-profiles` 增加 `user_id` query 契约）
- `docs/cases/user-management.md`（P-08 档案承载/入口下线口径）
- `docs/spec/permissions.md`（移除 L439 旧菜单路由行；L262-263 `member:invite` 说明去除菜单/路由表述）
- `scripts/verify-2393.sh`（证据 runner：r1-r8 + selfcheck，source `scripts/verify-lib.sh`）
- `scripts/verify-2393.mjs`（R3/R4 真实 DOM 渲染/交互工具：esbuild + headless Chromium）
- `docs/evidence/2393/plan.md`（本计划）
- `docs/evidence/2393/evidence.json`（合同证据账本）
- `docs/evidence/2393/pre-ready-2393.json`（pre-ready 门禁报告）
- `docs/evidence/2393/R1-api-user-filter.txt`
- `docs/evidence/2393/R2-units.txt`
- `docs/evidence/2393/R3-member-detail-dom.txt`
- `docs/evidence/2393/R4-entry-removal-dom.txt`
- `docs/evidence/2393/R5-docs.txt`
- `docs/evidence/2393/R6-build.txt`
- `docs/evidence/2393/R7-eslint.txt`
- `docs/evidence/2393/R8-existing-tests.txt`

### Workload

- Size: L
- Basis: >5 个实现/文档文件（后端 2 + 前端 9 + 既有测试 2 + 文档 5 + runner 2），8 条证据行（R1-R8），跨前端/后端/测试/文档
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*


