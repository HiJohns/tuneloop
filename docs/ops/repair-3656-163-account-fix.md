# 维修域 163 账号修正 Runbook（#3656 / Ops Follow-up）

> **红线**：AI 不执行预生产/生产数据写入（IAM 组织关系、`site_members` 行、刷新 token 等）。本 runbook 供 Owner / Ops 按授权执行；代码侧守卫与只读巡检由 #3656 交付。

## 背景

预生产 `linwx1978@163.com`（163）历史在 IAM「卡丹萨西铁营」网点组织关系携带 `repair_technician`，并在「卡丹萨」商户上下文中未具备纯维修师身份。按 Owner 2026-12-20 定稿口径（D6/D7）：

- 网点组织不得绑定 `repair_technician`（网点级仅 `site_admin`/`site_member`）；
- 维修师为商户级身份：商户组织关系角色 `STAFF` + `functional_roles=["repair_technician"]`，**不加** `merchant_staff`；
- 163 登录西铁营网点上下文：无 `repair_technician` 能力，无服务单 Tab/接口/维修师工作台，仅保留网点级维修工单 Tab；
- 163 登录卡丹萨商户上下文：纯维修师（服务单默认「我的」；工单「我的」/「未分配」）。

## 修正步骤（Owner 授权下执行）

1. **IAM「卡丹萨西铁营」网点组织关系移除 `repair_technician`**
   - 仅保留网点角色（`site_member` / `site_admin`），移除 `repair_technician`；核对没有其它网点保留该功能角色。
2. **本地 `site_members` 核对/修正**
   - 删除/剥离 163 对应 `site_members` 行的 `repair_technician`（`roles` 集合与主 `role` 均不得为 `repair_technician`），保留 `site_member`/`site_admin` 等网点角色。
   - 新同步路径由 `ensureSiteMember` 自动剥离 `repair_technician` 并保留 `site_admin`/`site_member`。
3. **IAM「卡丹萨」商户组织关系迁入纯 `repair_technician` 身份**
   - 关系角色设为 `STAFF`（不是 `merchant_admin`/`merchant_staff`）；
   - `functional_roles=["repair_technician"]`，不追加 `merchant_staff`。
4. **刷新登录 token / 本地缓存并验证**
   - 重新登录获取新 JWT（`oid`/`tid`/`fn_roles` 更新），清本地缓存后验证：
     - 登录西铁营网点：`/site-members/me` 的 `repair_access` 为网点级（`tabs=["warranty"]`、`work_scopes=["all","mine"]`、`service_scopes=[]`、`can_claim=false`）；`GET /api/admin/repair-services` / `GET /api/repair-services` 403；无维修师工作台；
     - 登录卡丹萨商户：`repair_access` 为纯维修师（`tabs=["service","warranty"]`、默认 `service`、`work_scopes=["mine","unassigned"]`、`service_scopes=["mine"]`、`can_claim=true`）；PC `/repair/requests` 默认服务单仅本人，工单我的/未分配，可认领。
5. **只读巡检（预生产与生产）**
   - 在目标环境仅执行只读扫描脚本（会话内 `SET default_transaction_read_only = on`，仅 SELECT，无任何写 SQL）：

     ```bash
     bash scripts/audit-site-technician-3656.sh --expect-clean
     ```
   - 期望输出：`SITE_TECH_ROWS=0`、`DB_WRITES=0`、`RESULT: PASS`（异常时输出 `DETAIL site_id=... user_id=... roles=...` 且 `--expect-clean` exit 1）。
   - 预生产当前预期仅 163 一条历史异常；修正后归零，生产同步排查归零。

## 回执与验收

- IAM 关系与本地 `site_members` 修正回执（账号标识与权限位即可，不写密码/完整 token）。
- 预生产/生产 `audit-site-technician-3656.sh --expect-clean`：`SITE_TECH_ROWS=0`、`DB_WRITES=0`、`RESULT: PASS`。
- 163 重新登录后两上下文行为符合上述矩阵（含 D7 Owner 复测确认）；不动其它账号、不残留脏数据。

## 代码侧已交付守卫（本单，不依赖 Ops）

- `backend/handlers/technician_profile.go`：`Create` / `SetStatus(active)` 调用 `services.IsSiteDomainOrg`，网点域写 `repair_technician` 在调用 IAM 之前返回 400/40002（`services.SiteScopeTechnicianMessage`）；`inactive` 回收路径不受影响。
- `backend/handlers/iam_proxy.go`：`ensureSiteMember` 写回时剥离 `repair_technician`、保留 `site_admin`/`site_member`（`mergeSiteMemberRoles` 纯函数语义不变）。
- `backend/handlers/repair_visibility.go`：当前登录组织上下文判定，网点上下文显式丢弃 `repair_technician`；只读巡检脚本 `scripts/audit-site-technician-3656.sh`。
