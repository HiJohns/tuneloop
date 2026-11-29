## Accepted Plan — #2679 人员管理页直接创建维修师（最小切口，不依赖 IA 重构）

Parent: #2384（本单只做「入口 + 内联创建」，**不做** #2391/#2392 的 Tab/字段统一）

### 背景（代码为据）

| 事实 | 证据 |
|---|---|
| 「人员管理」= `/staff`（`StaffManagement.jsx`） | `App.jsx:366` 菜单项；页面只有「邀请/创建员工」，无维修师入口 |
| 「创建维修师」只存在于 `/staff/direct` | `DirectMemberManagement.jsx:243-247` 按钮 `创建维修师`，`handleCreateTech` 走 `staffApi.createUser({user_type:'repair_technician'})` |
| 该按钮**仅 merchant_admin 渲染** | `DirectMemberManagement.jsx:243` `{isMerchantAdmin && (...)}` |
| 后端 `POST /technician-profiles` 只接受 `user_id` | `main.go:447`；`TechnicianProfiles.jsx:102` `technicianApi.create({user_id,...})` → 只能"先建人再绑档案" |

### 变更点

1. **入口内联**：`/staff`（人员管理）创建区增加「维修师」选项，点击打开与 `/staff/direct` 相同的创建对话框（抽成共享组件 `CreateTechnicianModal`，两处复用，禁止复制第二套）。
2. **角色门控**：入口对 `merchant_admin` **与** `system_admin` 都可见（现状仅 merchant_admin）；无 `instrument:update` 或 `member:invite` 的账号不显示。
3. **一次提交两件事**：沿用 #2122 已实现的 `POST /api/staff/users`（`user_type=repair_technician`）——服务端已建用户 + 建师傅档案；前端不得再要求用户二次去「技师档案」页绑 `user_id`。
4. **冲突/失败反馈**：复用 `FormConflictAlert`（业务冲突 409/40900）与 `userFacingErrorMessage`（其余），禁止裸常量兜底。
5. **旧入口保留**：`/staff/direct` 的按钮改为复用同一组件（行为不变，避免回归）。

### Verification Matrix

| 变更点 | 文件 | 入口 | 期望 | 证据 |
|---|---|---|---|---|
| R1 人员管理出现「维修师」创建入口 | `frontend-pc/src/pages/StaffManagement.jsx` | `/staff` | 按钮渲染条件 = `merchant_admin \| system_admin` 且具备 `instrument:update` | 源码断言 + 构建 |
| R2 两处复用同一组件（无第二套实现） | `frontend-pc/src/components/CreateTechnicianModal.jsx` | 静态 | `StaffManagement.jsx` 与 `DirectMemberManagement.jsx` 均 import 该组件；全仓仅一处 `user_type: 'repair_technician'` 提交逻辑 | grep 断言 |
| R3 提交只调一个端点（不要求先建用户） | `frontend-pc/src/services/api.js` | 静态 | 调用 `staffApi.createUser`；**无** `technicianApi.create(` 出现在创建流程 | grep 断言 |
| R4 后端一次创建用户 + 档案 | `backend/handlers/*` | `POST /api/staff/users` | `user_type=repair_technician` → 用户 + `technician_profiles` 各 1 行；重复用户名 → 409/40900 且无半态 | Go 集成测试（一次性 PG） |
| R5 冲突文案为表单内持久提示 | `CreateTechnicianModal.jsx` | 触发 409 | `FormConflictAlert` 渲染，非 3 秒 toast | 源码断言 |
| R6 构建/lint | `frontend-pc` | — | `npm run build` exit 0、`eslint` 0 error | 产物 |

### Out of Scope

- #2391/#2392 的「直属/全体 Tab + 三种身份字段统一（rich text 简介 / 照片 / 专长）」——保持 holdon，另单推进；
- 维修师档案的 bio/照片/专长在创建时可留空（后续在「技师档案」页补），本单不引入富文本与媒体管线。

### 交付后应关闭/收敛

- 本单合并后，#2392 的范围注释更新为「仅 IA 壳 + 字段统一」，并把本单链接回填，避免"同一个能力两处等待"。

