# 维修师身份与能力（商户直属、去网点化）

> 来源：#3258（Owner 2026-12-10 裁定 A）+ `docs/spec/permissions.md:39-42,254`。
> 本文件是技师域「写什么 / 谁来判 / 存量怎么纠」的实现说明（非核心文档）。

## 身份三层

维修师不是一个角色，而是**三层**事实的组合，任何一层都不能替代另一层：

| 层 | 载体 | 取值 | 作用 |
|---|---|---|---|
| 登录身份 | IAM 关系角色（`user_org_relations.role`） | `OWNER` / `ADMIN` / `STAFF` / `member` | 决定「能登录进哪个组织」；技师固定是**商户根组织 `STAFF`** |
| 能力 | IAM 功能角色（JWT `fn_roles`） | `merchant_staff` / `repair_technician` / … | 决定「能做什么」；技师 = fn `repair_technician` |
| 业务开关 | 本地 `technician_profiles.status` | `active` / `inactive` | 决定「当前是否可被派单」；不写 IAM |

推论（与 `docs/spec/permissions.md:254` 一致）：

- 技师**不必然是员工**：技师不写 `merchant_members`，只建 `technician_profiles`；
- 「员工 + 技师」是 fn 并集：`merchant_staff` 与 `repair_technician` 同时存在，互不覆盖
  （beaconiam `AssignRoles` 是合并语义）；
- 技师**不挂网点**：网点级关系不允许携带技师语义（`site_members` 里出现 `repair_technician`
  一律拒绝）；服务范围由「网点属于本商户」表达（`merchantTechnicianCoversSite`）。

## 写路径

| # | 入口 | 写什么 | IAM 通道 | 本地载体 |
|---|---|---|---|---|
| 1 | `POST /api/technician-profiles`（分配已有账号为技师） | fn `repair_technician` | 调用者（商户管理员）token | `technician_profiles(active)` |
| 2 | `PUT /api/technician-profiles/:id/status`（启用/停用） | `active` → 追加 fn；`inactive` → 删除 fn | 调用者（商户管理员）token | `technician_profiles.status` + `users.role` 派生（`users.roles` 由 `services.DeriveRoles` 收敛） |
| 3 | `POST /api/admin/merchants/:id/invites` + `POST /api/user/accept-invite`（商户级技师邀请） | 关系 `STAFF`@商户 org + fn `repair_technician` | 服务身份（受邀人本人无 `AssignRoles` 权限） | `technician_profiles(active)` |
| 4 | `POST /api/users`（`user_type=merchant_direct`） | fn `merchant_staff` | 调用者 token | `merchant_members(merchant_staff)` |
| 5 | `POST /api/admin/merchants/:id/invites`（`kind=merchant_staff`） | fn `merchant_staff` | 调用者 token / 服务身份 | `merchant_members(merchant_staff)` |

实现单点：`backend/services/functional_roles.go`（`AssignFunctionalRoles` /
`AssignFunctionalRolesWithToken` / `RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken`，
以及只读的 `HasFunctionalRole`）。`AssignRoleTemplateToUserWithToken` 保留历史签名，但**委托**
同一个请求构造点，不再自带 payload。handler 不得自拼 IAM `users/{id}/roles`（beaconiam 端点，
非本仓路由）的 payload；非法输入（空 org、空 codes、非规范功能角色码）在发出 HTTP **之前** fail-closed。

失败语义（三条链路一致）：**先 IAM、后本地**；IAM 失败 → 本地不写并返回 500；
本地写失败 → 反向补偿**本次改动**的能力（本次新增的回收、本次删除的恢复）并返回 500；
写入前用 `HasFunctionalRole` 判定边界（此前已具备 → 追加不回收；此前不具备 → 删除不恢复），
补偿失败按 `CRITICAL` 记录且仍返回 500。禁止「有档案无能力 / 有能力无档案 / 本地未变
IAM 已变」的半态。回收是**幂等**的：beaconiam 返回 404 `role not assigned`（本来就没分配）
或 404 `user not found in organization`（该 org 已无 active 关系：已解绑/已停用）都表示
「该 org 上不存在这个能力」，按成功处理（`services/functional_roles.go::isIdempotentRemoveMiss`）；其它 404 与非 2xx 仍 fail-closed。

## 判定入口

| 类别 | 入口 | 判定依据 |
|---|---|---|
| 谓词 | `services.IsMerchantLevelTechnician`（`middleware.GetVisibleOrgIDs`、`handlers.merchantTechnicianCoversSite` 复用） | JWT `fn_roles` 含 `repair_technician` 且 `oid == tid`（商户根） |
| 写侧拒绝 | `POST /api/sites/:id/members` / `PUT /api/sites/:id/members/:uid`、`POST /api/sites/:id/invites/send`、`POST /api/user/invitations/:id/accept`（网点级技师邀请）、`POST /api/users`（`site_staff` + 技师码） | `services.ContainsTechnicianRole` → 400 + `40002`，零 IAM 写、零本地行 |
| 门店动作 | `POST /api/repair-requests/:id/complete`、`POST /api/repair-requests/:id/requote`、`GET /api/repair-requests/:id`、`GET /api/repair/pending`、`POST /api/repair/:id/takeover`、`POST /api/repair-services/:id/quote` | `hasSiteRole(...)` **或** `merchantTechnicianCoversSite(...)`（网点须属本商户） |

已知边界（不在本文件承诺内）：

- 仪器维修**转派**目标仍限本网点成员（#1882 R5 / D-6）；
- 能力回收的其它来源（成员移除、账号停用）见 #3275。

## 存量纠偏

预生产/生产的历史数据（技师被写成员工、技师挂网点、fn 缺失）只能由 Ops 通过已注册 API
纠偏，**AI 不直接写库**（红线）。执行清单、逐账号目标态与只读复核判据见 #3258 正文
「存量纠偏」表；复核命令：

```bash
bash scripts/reconcile-user-cache.sh --json          # ROLE_MISMATCH=0, ROLE_UNVERIFIED=0
bash scripts/check-iam-relation-roles.sh --expect-none  # ILLEGAL_RELATION_ROLES=0, TECH_MEMBER_RELATIONS=0
```

纠偏完成后，`users.role` 派生、IAM 关系角色与 fn 能力三者必须同时收敛；
`users.roles` 在下次派生（登录/角色变更）时收敛（唯一 owner `services.DeriveRoles`，#2647/#2657），
不一致项按「对账器口径单」（#3259）处理，不在本文件内放宽。
