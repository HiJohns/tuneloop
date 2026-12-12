# 维修师能力回收（成员移除 / 账号停用）

> 来源：#3275（`#3258` Follow-up）+ `docs/spec/permissions.md` §4.2.1。
> 本文件是技师域「能力怎么收回 / 存量残留怎么查怎么纠」的运维说明（非核心文档）。
> 能力写入侧口径见 `docs/ops/technician-identity.md`。

## 1. 适用范围

技师能力的载体有两层，**必须同时收回**，只收一层就会留下可用残留：

| 层 | 载体 | 回收后的目标值 |
|---|---|---|
| 能力 | IAM 功能角色 `repair_technician`（JWT `fn_roles`） | 该用户在该商户 org 上**不含** `repair_technician` |
| 业务开关 | 本地 `technician_profiles.status` | `inactive` |

唯一实现点：`backend/handlers/technician_capability.go::revokeTechnicianCapability`。
handler 不得各自拼 IAM 调用或各自改档案状态（`services/technician_scope.go` 同一纪律）。

顺序固定（fail-closed）：**先 IAM 逐码移除 → 成功后单事务改档案 + 重算 `users.role` 派生 + 写审计**
（`users.roles` 的唯一 owner 是 `services.DeriveRoles`，本链路不写该列，它在下一次派生时收敛，见 #2647/#2657）。
IAM 失败时本地**零写入**，调用方返回 `500`。只移除 `repair_technician`；`merchant_staff` /
`site_member` / `customer` 一律保留（员工 + 技师的 fn 并集不得被回收动作覆盖）。

## 2. 三条回收路径

| # | 路径 | 生产入口 | 范围 | 触发方 |
|---|---|---|---|---|
| 1 | 商户直属成员移除 | `DELETE /api/admin/merchants/:id/members/:uid` | 仅该商户 org 的 active 档案 | 商户管理员 / 平台 |
| 2 | 平台账号停用 | `POST /api/admin/user-management/:id/mark-deleted` | 该用户**全部租户**的 active 档案 | 平台账号管理 |
| 3 | 档案停用（=撤销） | `PUT /api/technician-profiles/:id/status`（`inactive`） | 该单条档案 + 其商户 org | 商户管理员（#3258 D-3） |

补充规则：

- 路径 1 的回收发生在**解绑之前**：IAM 逐码移除要求目标在该 org 仍有 active 关系，反序会被 404 掩盖成「无能力」。
- 路径 2 的回收发生在 `DeleteUser` 之前：失败方向必须落在「能力已撤、账号仍活」（最小权限），不得落在「账号已停、fn 残留」。
- 重复触发幂等：没有 active 档案时零 IAM 调用、零本地写入、零审计。
- **网点级**成员移除（`DELETE /api/sites/:id/members/:uid`）**不**回收能力 —— 技师是商户级身份，网点解绑不得误撤商户能力。
- 审计动作名 `revoke_technician_capability`（`resource_type=technician_profile`，`details` 恒含 `source`
  = `member_remove` / `account_disable`、`org_id`、`code=repair_technician`）。
- 系统**没有**档案行删除端点：撤销只有 `status=inactive` 一条路。

## 3. 只读巡检

用途：找出「IAM 仍有 `repair_technician`、本地档案却已不是 active」或相反的残留。
两库分查（IAM 库与 tuneloop 库不在同一实例），**只允许 SELECT**，禁止在巡检步骤里写库。

IAM 侧（`beaconiam` 库）：列出仍带 `repair_technician` 的 active 关系。

```sql
-- beaconiam: 仍持有技师功能角色的 active 组织关系（按 namespace 收窄）
SELECT u.id            AS iam_user_id,
       u.email         AS email,
       r.org_id        AS org_id,
       r.is_active     AS relation_active,
       r.functional_roles
FROM user_org_relations r
JOIN users u ON u.id = r.user_id
WHERE r.is_active = true
  AND 'repair_technician' = ANY (r.functional_roles)
ORDER BY r.org_id, u.id;
```

本地侧（`tuneloop` 库）：列出技师档案状态，与上面的 `iam_user_id` 按 `users.iam_sub` 对齐。

```sql
-- tuneloop: 档案状态对照（active / inactive 全量，便于与 IAM 结果集合求差）
SELECT p.id           AS profile_id,
       p.user_id      AS local_user_id,
       u.iam_sub      AS iam_user_id,
       p.tenant_id    AS org_id,
       p.status       AS profile_status,
       p.updated_at
FROM technician_profiles p
LEFT JOIN users u ON u.id = p.user_id
ORDER BY p.tenant_id, p.user_id;
```

判定：

- IAM 命中、本地无档案或 `profile_status = 'inactive'` → **IAM 残留**，按 §4 回收；
- 本地 `profile_status = 'active'`、IAM 未命中 → **能力缺失**，走
  `PUT /api/technician-profiles/:id/status`（`active`）补齐，禁止直接写 IAM 库补行。

## 4. 残留回收步骤

前置：`HiJohns/beaconiam#526` 已部署（逐码移除对 CLIENT / 结构 ADMIN 放开），否则逐码移除会 403。

1. **确认目标**：按 §3 两次查询取交集，记录「回收前 fn 集合」（`functional_roles` 原值）。
2. **走生产入口回收**（禁止裸 SQL 改 IAM 库或 tuneloop 库）：
   - 有档案 → 由该商户管理员调 `PUT /api/technician-profiles/:id/status`，body `{"status":"inactive"}`；
   - 无档案但 IAM 仍残留 → 以命名空间管理员身份在 beaconiam 侧对
     `DELETE /api/v1/users/{id}/roles/repair_technician?org_id={org}` 逐码移除（单条能力，保留其它 fn）。
3. **回评**：在关联 Issue 回评「回收前后 fn 集合 + 档案 status」，并注明执行人（Ops）与目标环境
   （预生产先跑，生产随后）。
4. **复核**：重跑 §3 两段只读 SQL，确认 IAM 集合不再含该用户、本地档案 `inactive`。

硬规则：

- 禁止对 `technician_profiles` 执行行删除，也禁止直连数据库执行 `DELETE` —— 行删除会留下「fn 有、本地无 active 档案」的残留，且没有端点可恢复。
- 禁止直接改 IAM 库的 `user_org_relations`（`#3258` 存量纠偏同一纪律）：能力写入/回收只能经 API。
- 回收失败（`500`）时本地未变，按下面的分类处置，不要用「先删本地行」的方式绕过：
  - beaconiam 返回 **404 `user not found in organization`**（该 org 已无 active 关系：成员已解绑 /
    账号已停用 / 关系已停用）＝**回收已完成**（能力随关系一并消失），客户端按成功处理，**不是故障**；
    这类「本地档案仍 active、IAM 关系已停用」的存量残差正是本 runbook 的主要目标形态（#3343）。
  - beaconiam 返回 **404 `role not assigned to user`**（该能力本来就没分配）＝**回收已完成**，客户端按成功处理，
    不是故障；重复回收幂等（`#3258` D-3 修复的语义）。
  - **403**（`HiJohns/beaconiam#526` 未部署，CLIENT / 结构 ADMIN 无 `role:write`）→ 先部署 #526，
    再重试同一入口；期间账上「能力仍在、档案仍 active」，不得改本地状态绕过。
  - 其它 404（端点写错 / 网关 404 页）与其它 5xx / 超时 → 本地零变更（fail-closed），复核 IAM 可用性后重试。
