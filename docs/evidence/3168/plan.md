## Accepted Plan (Rev 2)

Issue: #3168 — [Sub-task of #3167] S1 后端：顾客自助注销端点（软删 + IAM 终态 + 微信解绑 + 核身批次作废 + 重新注册前置收口）
Checks-Index: v1

Tags: code:go, code:api-contract, code:doc, code:test

Rev 2 依据：Round 1 Audit（Bug 1 / 2 / 3 / 5）+ `## Investigation Packet`（`root_cause: plan_gap`，`plan_sha256: 776aba17…`）。
本轮**只修计划语义与验收形态**（IAM 终态如何真正落地、证据如何证明「结果对」而不是「顺序对」），不扩大 Issue 范围（仍是 S1 服务端）。
Packet 的 4 个 open_questions 由 Architect 在本次（非交互）run 内裁定，裁定理由写在第 0 节末尾，Owner 可在 `/work` 前否决。

### 0. 范围裁定（Architect）

本单是 #3167 的 **S1（服务端）**，只交付：注销端点 + 服务端语义 + 服务端规范文档。
不做前端入口（S2 = #3169）、不做 IAM `CreateUser` 唯一性收口（跨仓 `external:HiJohns/beaconiam#530`）。

| 层 | 事实 | 归属 |
|---|---|---|
| 注销端点与本地终态（`users.deleted_at` / `status='deleted'`） | 只有 tuneloop 能写 | 本单 |
| IAM 终态（`status='deleted'`）+ 微信解绑（`wx_user_bindings` 清零）+ `token_version` 自增（旧 token 失效） | 由 **一次** `PUT` + `/api/v1/users/:id` 完成：`status=deleted` + 空 `wx_openid`（解绑）+ `password=<随机>`（触发 `SetPassword` → `BumpTokenVersion`） | 本单（消费既有 IAM 能力，不新增 IAM 方法） |
| IAM relation 停用（`user_org_relations.is_active=false`）与「一次性终止」原子能力 | 现状 IAM 无法由 tuneloop 达成（见 §1 F1–F4）；新增能力由 `HiJohns/beaconiam#531` 承接 | **Follow-up（非阻塞）** |
| `CreateUser` 唯一性仍按「不限 status」判重 → 同手机/邮箱/用户名重新注册被拒 | beaconiam 应用层预检查 `dupQuery` 无 status 过滤 | `HiJohns/beaconiam#530` |

**本轮 Architect 裁定（替代 Packet 的 4 个 open_questions）**

1. **选方案 P+**（Packet 方案 P 的加强版）：IAM 只写一次 `UpdateUser{status=deleted, wx_openid="", password=<随机>}`，删除 `DeleteUser` 步骤。理由：F1（`DeleteUser` 覆盖终态）与 F2（client token 恒 403）证明原 §3 第 11 步在生产上永不成功；而 `UpdateUser` 的 `Password` 分支会 `BumpTokenVersion()`，因此「token 吊销」这一 Depth-of-Defense 项**不需要** `DeleteUser` 也能拿到，P 方案原判「放弃 token_version 自增」不再成立。
2. **relation 停用转 Follow-up**（`HiJohns/beaconiam#531`，已建、非阻塞）：D1 的可观察要求（不可登录 / 不可复活 / 历史保留）由 `status=deleted` 单点满足（§1 第 6–8 行）；relation 残留只影响 IAM 侧成员列表展示，不构成登录/复活通道。
3. **F4（无 relation 行账户 IAM 403）不新增「先补关系再删」的写路径**：`GrantCustomerRole` 需要 `namespace_id`（tuneloop 只持有 namespace 名），且「为注销而授予角色」引入额外失败面。改为**显式失败 + 留痕**：`403/404 → 409/40924` + `SELF_CANCEL_IAM_FORBIDDEN` 审计，并把该限制写入 `docs/ops/account-lifecycle.md`。
4. **`data.iam_cleanup` 字段删除**（P4/P5/P6 的连带项）：清理步骤已不存在，保留恒 `pending` 的字段即为「假成功」。S2（#3169）尚未出计划（`status:holdon`），契约变更无返工成本；已同步在 #3169 留评。

### 1. 现状核对（代码为据，analyze 期只读；Rev 2 重写第 4/5 行并新增 6–11 行）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 顾客**无任何**自助注销端点；只有员工批量软删 | `backend/handlers/user_staff.go:2422`（`BatchDeleteUsers`）、`backend/main.go` 原无对应路由 |
| 2 | 本地软删列已存在；读路径普遍带 `deleted_at IS NULL` | `backend/models/models.go:54`、`backend/handlers/user_staff.go:1795` |
| 3 | 注销后拦截已具备：每请求向 IAM 查 `status`/`token_version`，非 active → `40106`，旧 token → `40107`，查不到 → `40105` | `backend/middleware/iam.go:118-166`（`enforceSubjectValidity`） |
| 4 | **（Rev 2 重写，F1/F2）** `DELETE` + `/api/v1/users/:id` → `UserHandler.DeactivateUser`：无条件写 `status='inactive'` + `deactivated_reason='mark_deleted'` + `token_version=now` + 全部 relation `is_active=false`；handler 内还有 `!isNamespaceAdmin(claims) && user.ID != claims.Subject → 403` 闸门。tuneloop 的 client-credentials token 是 `Role="CLIENT"`（无 functional roles），`isNamespaceAdmin` 恒 false → **该调用恒 403**；即便放行也会把终态覆盖成 `inactive + mark_deleted`（即 `reactivateMarkedDeletedUser` 的复活组合） | beaconiam `internal/handler/user_handler.go` `DeactivateUser`（gate + `Select("status","token_version","deactivated_reason","deactivated_relation_ids").Updates(...)` + `Update("is_active", false)`）；`internal/handler/visibility.go` `isNamespaceAdmin`；`internal/auth/jwt.go` `GenerateClientToken`；tuneloop `backend/services/iam_client.go:2025` |
| 5 | **（Rev 2 重写，F3）** `PUT` + `/api/v1/users/:id`（`UpdateUser`）对非本人调用要求目标用户**至少 1 条** `is_active` 且 `org_id IN 调用者 namespace` 的 relation；client token 的 scope 是非空的 namespace org 列表 → relation 为 0 即 `403 user not in scope`。因此「先 `DeleteUser` 再写终态」与「写终态后再 `DeleteUser`」两种顺序都拿不到「终态 + relation 停用」 | beaconiam `internal/handler/user_handler.go` `UpdateUser`（`len(scope.VisibleOrgIDs) > 0` 分支）；`internal/handler/visibility.go` `GetVisibilityScope`（CLIENT → namespace 全部 org） |
| 6 | **（新增）** `UpdateUser` 的 `Password` 分支会 `SetPassword` + `BumpTokenVersion()`，即**一次 `PUT` 即可让旧 access token 变成 `40107`、refresh 变 `token revoked`**（无需 `DeleteUser`） | beaconiam `internal/handler/user_handler.go` `UpdateUser`（`if req.Password != nil && *req.Password != "" { SetPassword; BumpTokenVersion }`）；`internal/auth/handler.go` refresh 的 `token_version` 比较 |
| 7 | **（新增）** `UpdateUser` 的 `Status` 分支无枚举校验，接受任意字符串 → `status='deleted'` 可写入 | beaconiam `internal/handler/user_handler.go` `UpdateUser`（`user.Status = *req.Status; Save`） |
| 8 | **（新增）** 注销后无法登录的三条独立通道：tuneloop 每请求 `40106`（status != active）、微信登录 `404 wx_user_not_found`（`status=="deleted"` 视为不存在）、refresh `401 user not active` | `backend/middleware/iam.go:139-146`；beaconiam `internal/auth/handler.go`（wx-login `status == "deleted"` 分支、refresh `user.Status != "active"`） |
| 9 | **（新增，F4）** 只有 weapp 两阶段注册路径会 `GrantCustomerRole`（在 namespace 根组织建 member 关系）；若某账户**没有任何** relation 行，则第 5 行的闸门恒 403 → 端点在当前 IAM 下对该账户恒失败 | `backend/handlers/registration_helpers.go:99`；beaconiam `internal/service/customer_role.go`（`EnsureCustomerRoleForNamespace`，无 primary org 时也是 no-op）；`internal/handler/user_handler.go` `UpdateUser` |
| 10 | **（新增）** 微信登录多账户列表不过滤非 active 账户 → 必须解绑（空 `wx_openid` = 删除该用户全部绑定行），否则已注销账户仍出现在「切换身份」 | beaconiam `internal/auth/handler.go`（wx-login 多账户分支）；`internal/handler/user_handler.go` `UpdateUser` 的 `WxOpenid == ""` 分支 |
| 11 | **（新增）** `users.status='deleted'` 与 IAM 同词；`user_staff.go` 的重名检测已跳过 `deleted`/`inactive`，`scanUserConflicts` 在本单收口为同一口径 | `backend/handlers/user_staff.go:2360`、`:2388`；`backend/services/iam_client.go`（`isReusableIAMUserStatus`） |
| 12 | 核身批次部分唯一索引只锁 `pending` 行，把 pending 改为 `rejected` 即释放唯一性 | `backend/database/migrations/20260829004_face_capture_pending_unique.up.sql` |
| 13 | 订单进行中状态常量 11 个；欠款/待退款两类来源为 `order_payment_records` 与 `settlements.refund_status` | `backend/models/models.go:158-172`、`:425-450`、`:302-317` |

### 2. 冻结的 API 契约（S2 = #3169 按此实现前端）

路由：`/api/user/account/cancel`（方法 POST，登记在 `userOptionalAuth` 组——顾客无 `tid`/`oid` 也可调用）。

请求体：

```json
{ "confirm_text": "注销账号", "password": "<可选：无微信绑定的账户必填>" }
```

响应（HTTP 状态 + `code`）：

| 场景 | HTTP | code | data |
|---|---|---|---|
| 成功 | 200 | 20000 | `{user_id, cancelled_at, wx_unbound, face_batches_rejected, token_revoked}` |
| 未登录 | 401 | 40104 | `{message}` |
| 员工上下文（`IsStaffContext`） | 403 | 40303 | `{message:"员工账户不支持自助注销，请联系管理员处理"}` |
| 请求体不可解析 | 400 | 40002 | `bindmsg.Message(err)` |
| `confirm_text` 缺失或不等于「注销账号」 | 400 | 40002 | `{message:"请输入「注销账号」以确认"}` |
| 无微信绑定的账户缺 `password` | 400 | 40002 | `{message:"请输入登录密码以确认注销"}` |
| 存在进行中订单 | 409 | 40921 | `{reason:"active_orders", count, orders:[{id,order_no,status}]}` |
| 存在未结清账单 | 409 | 40922 | `{reason:"unsettled_bills", count, items:[{type,order_id,amount,status}]}` |
| 二次确认失败（密码不正确） | 409 | 40923 | `{message:"注销确认失败，请重新输入密码"}` |
| **IAM 拒绝终止**（`403`/`404`，含 F4 无 relation 账户） | 409 | 40924 | `{reason:"iam_forbidden", message:"注销需要人工协助，请联系客服处理"}` |
| IAM 终止写入失败（含写后复核未达终态） | 502 | 50000 | `{message:"注销失败，请稍后再试"}` |
| IAM 已终止但本地提交失败 | 500 | 50000 | `{message:"注销未完成，请联系客服处理"}` |

- **Rev 2 删除**：`data.iam_cleanup`（`done`/`pending` 两值）——清理步骤不存在，保留即假成功。
- **Rev 2 新增**：`data.token_revoked`（恒 `true`；由 `password` 轮换触发 `BumpTokenVersion` 得出）与错误码 `40924`。
- `40921` 状态集（与 `models.OrderStatus*` 逐字对应，11 个）：`reserved`、`paid`、`pending_shipment`、`in_transit`、`shipped`、`in_lease`、`returning`、`returned`、`deposit_refunding`、`damage_appealing`、`pending_damage_response`；终态 `completed`/`cancelled`/`expired`/`transferred` 不阻塞。
- `40922` 两侧来源（不设时限）：`order_payment_records`（`user_id` 且 `status='pending'` 且 `order_type IN ('payment_shortfall','renewal')`）；`settlements`（`refund_status='pending'` 且 `orders.user_id`）。
- `items[]` 口径：欠款项 `{type:"payment_shortfall", order_id, amount:<记录 amount 分>, status:"pending"}`；退款项 `{type:"settlement_refund", order_id, amount:<settlement.cash_refundable 分>, status:<refund_status>}`；`count = len(items)`。

### 3. 执行顺序与失败语义（Rev 2：IAM 写只有一次且是最后一次；无清理步骤）

1. 鉴权（`middleware.GetUserID` 为空 → 401/40104）→ 2. 员工守卫（`middleware.IsStaffContext` → 403/40303）。
3. 请求体解析（失败 → 400/40002 `bindmsg.Message`）→ 4. `confirm_text` 逐字比对（失败 → 400/40002）。
5. 载入本地行 `users WHERE iam_sub = ? AND deleted_at IS NULL`（`database.IdentityCtx`）；不存在 → 401/40104。
6. 进行中订单（40921）→ 7. 未结清账单（40922）——**只读，任一不满足即返回，零写入**。
8. 二次确认：`password` 非空 → IAM 密码校验（401 → 409/40923）；`password` 为空且**无微信绑定** → 400/40002。
9. **唯一 IAM 写（= 最后一次 IAM 写）**：`UpdateUser{Status:"deleted", WxOpenid:&"", Password:<32 字节随机 hex>}`
   —— 一次完成终态 + 解绑全部微信绑定 + `token_version` 自增。
   写后**复核**：`GetUser(iam_sub)` → `status`。判定：
   - 复核为 `deleted` → 继续（即使上一步返回非 2xx 而实际已生效，也按成功继续，避免「IAM 已终止但本地未软删」的悬挂态）；
   - IAM 返回 403/404（或复核不可用且原错误为 403/404）→ 409/40924 + 审计 `SELF_CANCEL_IAM_FORBIDDEN`，**本地零变更**；
   - 其他失败 → 502/50000 + 审计 `SELF_CANCEL_IAM_FAILED`，**本地零变更**（用户可重试）。
10. 本地事务：`users` 软删（`deleted_at=now()` + `status='deleted'`，**校验 `RowsAffected == 1`**）；`face_capture_batches` 中该用户 `status='pending'` → `status='rejected'` + `reject_reason='账号已注销'`；写 `audit_logs`（`SELF_CANCEL`）。事务失败 → 500/50000 + 事务外审计 `SELF_CANCEL_LOCAL_WRITE_FAILED`（不静默）。
11. **（Rev 2 删除）不再调用 `DeleteUser`**；relation 停用见 Out of Scope / `HiJohns/beaconiam#531`。

### 4. 变更点

**B1. `backend/handlers/user_account_cancel.go`（改写既有实现）**

```go
// AccountCancelIAM 是注销端点对 IAM 的依赖面（仅此四项）。
type AccountCancelIAM interface {
    ResolveUserOpenid(identifier string) (string, error)
    UpdateUser(userID string, req *services.UpdateUserRequest) error
    GetUserStatus(userID string) (string, error) // 读回复核：走 GetUser（不经 authCache）
    VerifyPassword(identifier, password string) error
}
```

- 删除 `DeleteUser` 方法与 `defaultAccountCancelIAM.DeleteUser`；`defaultAccountCancelIAM.GetUserStatus` = `services.NewIAMClient().GetUser(iamSub).Status`（`GetUser` 直连 IAM，**不用** `GetUserAuthState`，后者有进程内缓存会读到写入前的 `active`）。
- 随机密码：`crypto/rand` 32 字节 → hex；生成后只用于本次 `UpdateUser`，**不落日志、不入审计**、不进响应。作用 = IAM `SetPassword` + `BumpTokenVersion`（第 §1.6 行）。
- 403/404 判定：`errors.As` 取 `*services.IAMClientHTTPError` → `Status` ∈ {403,404} → 40924；其余错误 → 502/50000。
- 只读校验与写入严格分离：第 5–8 步任何失败都在任何写操作之前返回。
- 审计 action 集：`SELF_CANCEL`（事务内）、`SELF_CANCEL_IAM_FAILED`、`SELF_CANCEL_IAM_FORBIDDEN`、`SELF_CANCEL_LOCAL_WRITE_FAILED`（事务外）；**删除** `SELF_CANCEL_CLEANUP_FAILED`。
- `details` 字段（Rev 2）：`{reason:"self_service", has_credential, wx_openid_sha256, active_orders_released:0, face_batches_rejected, token_revoked:true, iam_final_status:"deleted"}`（删除 `iam_cleanup`）。
- 响应 `data`（Rev 2）：`{user_id, cancelled_at, wx_unbound, face_batches_rejected, token_revoked:true}`（删除 `iam_cleanup`）。
- 本地软删：`Updates(...)` 后 `RowsAffected != 1` → 返回哨兵错误走「本地提交失败」分支（审计 Bug 3，Packet P7）。

**B2. `backend/main.go`（接线不变）**：`userOptionalAuth.POST("/user/account/cancel", ...)` 已注册，保持。

**B3. `backend/handlers/iam_proxy.go`（存活行收口 + `errors.Is`）**

- 保留 `findLocalUserForSync`（`deleted_at IS NULL AND (iam_sub = ? OR email = ?)`，显式括号）。
- **（Packet P8 / 审计 Bug 5）** 调用点判定改为 `errors.Is(err, gorm.ErrRecordNotFound)`，禁止用 `err == gorm.ErrRecordNotFound`。

**B4. `backend/services/iam_client.go`（存活态收口）**：保留 `isReusableIAMUserStatus`（`inactive`/`deleted` 不入冲突表）；`pending`/`active` 仍构成冲突。

**B5. `backend/handlers/user_account_cancel_test.go`（有状态假 IAM，替换调用序列断言）**

假 IAM 必须模拟 beaconiam 的**写语义**，让「最终有效状态」可从其内部状态机算出（Packet P4）：

```go
type fakeAccountCancelIAM struct {
    status        string // 初始 "active"
    tokenVersion  int64
    bindings      int    // 绑定行数
    writes        int    // UpdateUser 调用次数
    deleteCalls   int    // 必须恒 0
    forbidUpdate  bool   // true → 返回 IAMClientHTTPError{Status:403}
    failUpdate    bool   // true → 返回 500
    applyThenFail bool   // true → 写入内部状态后再返回 500（用于复核补偿路径）
}
```

`UpdateUser` 语义：写 `Status`；`Password != ""` → `tokenVersion++`；`WxOpenid` 指向空串 → `bindings=0`；`writes++`；按开关返回错误。
`GetUserStatus` 返回 `status`。断言「最终有效状态」+ `writes` 计数 + `deleteCalls==0`，不断言调用序列以外的实现细节。
R7 复用既有 IAM stub `newIAM3136`。

**B6. `backend/middleware/iam_subject_test.go`（不变）**：`status="deleted"` → `40106`（对照既有 `inactive` 用例）。

**B7. 文档（3 份）**

- `docs/spec/api/api.md`：新增 §2.4.2「顾客自助注销」——按 §2 契约（含 `40924`、`token_revoked`，**不含** `iam_cleanup`）。
- `docs/ops/account-lifecycle.md`：新增「自助注销」小节（状态语义、不可恢复、微信解绑、重新注册前置与跨仓依赖、token 吊销机制），并新增**已知限制**段：IAM relation 仍为 active（成员列表展示），收敛单 `HiJohns/beaconiam#531`；无 relation 行账户当前返回 `40924` 需人工。
- `docs/spec/features.md`：§一.5「个人中心」增一行自助注销能力。

**B8. `scripts/verify-3168.sh`（Rev 2 重写 r1/r9 + 新增 r11）**

- `source scripts/verify-lib.sh`；`verify_lib_provenance 3168` 首行、`verify_lib_finish 3168` 末行；每模式只写自己的 artifact。
- 重命令经 `scripts/heavy-run.sh`；只跑定向 `-run` 用例 + `go test ./... -run '^$'` 编译冒烟（不跑全量，P20）。
- r1 断言「唯一 IAM 写 + 终态 + token 吊销 + 解绑」：`R1_IAM_WRITE_COUNT=1`、`R1_IAM_FINAL_STATUS=deleted`、`R1_IAM_TOKEN_REVOKED=1`、`R1_IAM_UNBIND=1`、`R1_NO_DELETE_CALL=1`；删除 `R1_IAM_DELETE_SECOND` / `R1_IAM_CLEANUP_DONE`。
- r9 改为「IAM 拒绝终止（403/404）→ 40924」；原 `R9-iam-cleanup-failure.txt` 不再生成（由 `/work` 删除）。
- r11 新增「本地写入失败不静默」：测试内用 GORM `Before Update` callback 注入 `users` 更新错误 → 500/50000 + 事务外 `SELF_CANCEL_LOCAL_WRITE_FAILED` 审计 + `users` 行仍为存活态。

### 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 正向注销成功（唯一 IAM 写 = 终态 + 解绑 + token 吊销；本地软删 + 核身批次作废 + 审计） | `backend/handlers/user_account_cancel.go` | 路由 `/api/user/account/cancel`（POST） | 活跃顾客（无订单/无账单/有 pending 与 approved 核身批次各 1 条，无微信绑定，密码正确） | 后端（Postgres 测试库 + 有状态假 IAM） | HTTP 200 / code 20000；`data.token_revoked=true` 且无 `iam_cleanup` 字段；本地 `deleted_at` 非空且 `status='deleted'`；pending 批次 `rejected` + `reject_reason='账号已注销'`，approved 不变；`SELF_CANCEL` 审计 1 行；假 IAM `writes=1`、`final status=deleted`、`tokenVersion>0`、`bindings=0`、`deleteCalls=0` | `bash scripts/verify-3168.sh r1` → `docs/evidence/3168/R1-account-cancel-success.txt` |
| R2 负例：进行中订单阻断（40921 + 零变更） | 同上 | 同上 | 顾客有 2 条进行中订单（`in_lease` + `deposit_refunding`）+ 1 条终态订单 | 后端 | HTTP 409 / code 40921；`data.count=2`；本地 `users`/批次/审计零变更；IAM `writes=0` | `bash scripts/verify-3168.sh r2` → `docs/evidence/3168/R2-active-orders-block.txt` |
| R3 负例：未结清账单阻断（40922 + 零变更） | 同上 | 同上 | 1 条 `payment_shortfall` pending + 1 条 `settlements.refund_status='pending'` | 后端 | HTTP 409 / code 40922；`data.count=2`；两类 `type` 各自出现；零本地写入、IAM `writes=0` | `bash scripts/verify-3168.sh r3` → `docs/evidence/3168/R3-unsettled-bills-block.txt` |
| R4 负例：确认文本与密码（40002 三例 + 40923，零变更） | 同上 | 同上 | (a) 缺 `confirm_text`；(b) `confirm_text="注销"`；(c) 无绑定缺 `password`；(d) 密码错 | 后端 | (a)(b)(c) → 400/40002；(d) → 409/40923；四例零本地写入、IAM `writes=0` | `bash scripts/verify-3168.sh r4` → `docs/evidence/3168/R4-confirm-and-password.txt` |
| R5 微信绑定账户免密码注销（绑定即凭据） | 同上 | 同上 | 顾客有微信绑定 + 不传 `password` | 后端 | HTTP 200 / code 20000；`data.wx_unbound=true`；审计 `has_credential=false`；假 IAM `bindings=0`、`final status=deleted` | `bash scripts/verify-3168.sh r5` → `docs/evidence/3168/R5-wxbound-no-password.txt` |
| R6 注销后拦截：旧 token 触发 40106 | `backend/middleware/iam_subject_test.go` | `enforceSubjectValidity`（`IAMInterceptor` / `OptionalIAMInterceptor` 共用） | 打桩 IAM 返回 `status=deleted`（对照既有 `inactive` 用例） | 后端 | 两者均 `401` + `code=40106` | `bash scripts/verify-3168.sh r6` → `docs/evidence/3168/R6-post-cancel-lockout.txt` |
| R7 重新注册前置收口（不复用已删账户 / 同步不复活软删行） | `backend/services/iam_client.go`、`backend/handlers/iam_proxy.go` | `IAMClient.CreateOrGetUser` 冲突扫描、`findLocalUserForSync` | IAM 侧同邮箱 `deleted` 与同邮箱 `active` 各 1 个；本地同邮箱软删行 1 行 | 后端 | 已删账户不被复用、活跃账户仍被复用；`findLocalUserForSync` 对软删行未命中、对存活行命中；`errors.Is` 判定未命中 | `bash scripts/verify-3168.sh r7` → `docs/evidence/3168/R7-reregister-precondition.txt` |
| R8 负例：IAM 终止写入失败 → 502 且零本地变更 | `backend/handlers/user_account_cancel.go` | 同 R1 | 假 IAM `UpdateUser` 返回 500 且内部状态未变（复核仍 active） | 后端 | HTTP 502 / code 50000；本地 `users`/批次零写入；`SELF_CANCEL_IAM_FAILED` 审计 1 行；`deleteCalls=0` | `bash scripts/verify-3168.sh r8` → `docs/evidence/3168/R8-iam-terminal-failure.txt` |
| R9 负例：IAM 拒绝终止（403/404）→ 409/40924 且零本地变更 | 同上 | 同 R1 | (a) 假 IAM `UpdateUser` 返回 403（无 relation 账户形态）；(b) 返回 404 | 后端 | 两例均 HTTP 409 / code 40924 / `reason=iam_forbidden`；本地零写入；`SELF_CANCEL_IAM_FORBIDDEN` 审计 1 行；IAM `writes<=1` 且无 Delete 调用 | `bash scripts/verify-3168.sh r9` → `docs/evidence/3168/R9-iam-forbidden.txt` |
| R10 文档与路由注册可核验 | `docs/spec/api/api.md`、`docs/ops/account-lifecycle.md`、`docs/spec/features.md`、`backend/main.go` | 静态核验 + 路由注册表 | 实现完成后 | 文档/后端 | api.md 含端点与 40002/40303/40921/40922/40923/40924、含 `token_revoked`、**不含** `iam_cleanup`；lifecycle 含自助注销小节与已知限制段（引用 `HiJohns/beaconiam#531`）；features.md 含能力行；注销路由在注册表 | `bash scripts/verify-3168.sh r10` → `docs/evidence/3168/R10-docs-and-route.txt` |
| R11 负例：本地写入失败不静默（RowsAffected/事务失败） | `backend/handlers/user_account_cancel.go` | 同 R1 | GORM `Before Update` callback 对 `models.User` 注入错误（模拟 RowsAffected=0 / 事务失败） | 后端 | HTTP 500 / code 50000；`users` 行仍存活（未软删）；`SELF_CANCEL_LOCAL_WRITE_FAILED` 审计 1 行；不返回 200 | `bash scripts/verify-3168.sh r11` → `docs/evidence/3168/R11-local-write-failure.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 测试库 `users{iam_sub:S1, tenant_id:零 UUID, status:active, deleted_at:NULL}`；`face_capture_batches` 2 行（`pending`、`approved`）；假 IAM：`status=active, bindings=0`，`UpdateUser` 模拟写语义 | gin 路由 `/api/user/account/cancel`（POST）+ `NewAccountCancelHandler` | `docs/evidence/3168/R1-account-cancel-success.txt` | 首行 provenance；`R1_HTTP=200`、`R1_CODE=20000`、`R1_LOCAL_DELETED=1`、`R1_LOCAL_STATUS_DELETED=1`、`R1_FACE_PENDING_REJECTED=1`、`R1_FACE_REJECT_REASON=1`、`R1_FACE_APPROVED_UNTOUCHED=1`、`R1_AUDIT_SELF_CANCEL=1`、`R1_IAM_WRITE_COUNT=1`、`R1_IAM_FINAL_STATUS=deleted`、`R1_IAM_TOKEN_REVOKED=1`、`R1_IAM_UNBIND=1`、`R1_NO_DELETE_CALL=1`、`R1_RESP_TOKEN_REVOKED=1`、`R1_OK=1`；末行 `RESULT: PASS` | 未下发空 `WxOpenid` → `R1_IAM_UNBIND` 取 0；未带随机 `password` → `R1_IAM_TOKEN_REVOKED` 取 0；出现第二次 IAM 写 → `R1_IAM_WRITE_COUNT` 不为 1；终态被后续写覆盖 → `R1_IAM_FINAL_STATUS` 不为 `deleted` |
| R2 | 同 R1 + `orders` 2 行（`in_lease`、`deposit_refunding`）+ 1 行终态 `completed` | 同 R1 | `docs/evidence/3168/R2-active-orders-block.txt` | 首行 provenance；`R2_HTTP=409`、`R2_CODE=40921`、`R2_COUNT=2`、`R2_LOCAL_UNCHANGED=1`、`R2_AUDIT_ROWS=0`、`R2_IAM_WRITES=0`、`R2_OK=1`；末行 `RESULT: PASS` | 终态订单被算成进行中（`count` 变 3）；先写 IAM 再判订单（`R2_IAM_WRITES` 非 0） |
| R3 | 同 R1 + `order_payment_records{order_type:payment_shortfall,status:pending,amount:5000}` + `settlements{refund_status:pending,cash_refundable:2000}` 及其订单 | 同 R1 | `docs/evidence/3168/R3-unsettled-bills-block.txt` | 首行 provenance；`R3_HTTP=409`、`R3_CODE=40922`、`R3_COUNT=2`、`R3_SHORTFALL_ITEM=1`、`R3_REFUND_ITEM=1`、`R3_LOCAL_UNCHANGED=1`、`R3_IAM_WRITES=0`、`R3_OK=1`；末行 `RESULT: PASS` | 漏 `settlements` 侧（`R3_REFUND_ITEM` 取 0）；`renewal` 漏判（`R3_COUNT` 不匹配）；产生写入（`R3_LOCAL_UNCHANGED` 取 0） |
| R4 | 同 R1，四次请求：(a) 无 `confirm_text`；(b) `confirm_text="注销"`；(c) 无绑定无 `password`；(d) `password="wrong"`（假 IAM 返回 401） | 同 R1 | `docs/evidence/3168/R4-confirm-and-password.txt` | 首行 provenance；`R4_CONFIRM_MISSING_HTTP=400`、`R4_CONFIRM_MISSING_CODE=40002`、`R4_CONFIRM_MISMATCH_HTTP=400`、`R4_CONFIRM_MISMATCH_CODE=40002`、`R4_PASSWORD_REQUIRED_HTTP=400`、`R4_PASSWORD_REQUIRED_CODE=40002`、`R4_WRONG_PASSWORD_HTTP=409`、`R4_WRONG_PASSWORD_CODE=40923`、`R4_LOCAL_UNCHANGED=1`、`R4_IAM_WRITES=0`、`R4_OK=1`；末行 `RESULT: PASS` | 错密码仍注销（`R4_WRONG_PASSWORD_HTTP` 取 200）；无绑定缺密码被放行（`R4_PASSWORD_REQUIRED_CODE` 不是 40002）；任一例产生写入 |
| R5 | 同 R1 + 假 IAM `bindings=1`；请求只带 `confirm_text` | 同 R1 | `docs/evidence/3168/R5-wxbound-no-password.txt` | 首行 provenance；`R5_HTTP=200`、`R5_CODE=20000`、`R5_WX_UNBOUND=1`、`R5_AUDIT_HAS_CREDENTIAL=0`、`R5_IAM_UNBIND=1`、`R5_IAM_FINAL_STATUS=deleted`、`R5_OK=1`；末行 `RESULT: PASS` | 微信账户被强制要密码（`R5_HTTP` 取 400）；`wx_unbound` 为假；审计 `has_credential` 为真 |
| R6 | 中间件用例：假 IAM 返回 `status=inactive`（既有）与 `status=deleted`（新增），`claims.UserID=u-1` | `enforceSubjectValidity` | `docs/evidence/3168/R6-post-cancel-lockout.txt` | 首行 provenance；`R6_INACTIVE_40106=1`、`R6_DELETED_40106=1`、`R6_OK=1`；末行 `RESULT: PASS` | `deleted` 被当作 active 放行（`R6_DELETED_40106` 取 0）；既有 inactive 用例回归失败 |
| R7 | 假 IAM `newIAM3136`：`users=[{id:DEL,email:shared@x,status:deleted},{id:ACT,email:act@x,status:active}]`；本地 `users` 一行软删且 `email=shared@x` | `IAMClient.CreateOrGetUser`、`findLocalUserForSync` | `docs/evidence/3168/R7-reregister-precondition.txt` | 首行 provenance；`R7_REUSED_DELETED=0`、`R7_REUSED_ACTIVE=1`、`R7_SYNC_MATCHES_DELETED=0`、`R7_SYNC_MATCHES_ACTIVE=1`、`R7_OK=1`；末行 `RESULT: PASS` | 已删账户被复用（`R7_REUSED_DELETED` 取 1）；同步命中软删行；活跃账户不再复用 |
| R8 | 同 R1；假 IAM `UpdateUser` 返回 500 且内部 `status` 保持 `active` | 同 R1 | `docs/evidence/3168/R8-iam-terminal-failure.txt` | 首行 provenance；`R8_HTTP=502`、`R8_CODE=50000`、`R8_LOCAL_UNCHANGED=1`、`R8_LOCAL_WRITES=0`、`R8_AUDIT_IAM_FAILED=1`、`R8_NO_DELETE_CALL=1`、`R8_OK=1`；末行 `RESULT: PASS` | IAM 失败仍写本地（`R8_LOCAL_WRITES` 非 0）；失败后仍调 Delete（`R8_NO_DELETE_CALL` 取 0）；把失败当成功（`R8_HTTP` 不匹配） |
| R9 | 同 R1；(a) 假 IAM `UpdateUser` 返回 `IAMClientHTTPError{Status:403}`（复核仍 active）；(b) 同形 404 | 同 R1 | `docs/evidence/3168/R9-iam-forbidden.txt` | 首行 provenance；`R9_HTTP=409`、`R9_CODE=40924`、`R9_REASON=iam_forbidden`、`R9_404_CODE=40924`、`R9_LOCAL_UNCHANGED=1`、`R9_AUDIT_IAM_FORBIDDEN=1`、`R9_IAM_WRITES=0`、`R9_OK=1`；末行 `RESULT: PASS` | 403 被当成可重试的 502（`R9_CODE` 不匹配）；403 仍软删本地（`R9_LOCAL_UNCHANGED` 取 0）；403 无审计行 |
| R10 | 实现完成后的仓库状态 | 静态核验（`api-endpoint-check.sh --extract` + grep） | `docs/evidence/3168/R10-docs-and-route.txt` | 首行 provenance；`R10_ROUTE_IN_REGISTRY=1`、`R10_API_DOC_ENDPOINT=1`、`R10_API_DOC_CODES=1`、`R10_DOC_NO_IAM_CLEANUP=1`、`R10_LIFECYCLE_SECTION=1`、`R10_FEATURES_ROW=1`、`R10_OK=1`；末行 `RESULT: PASS` | api.md 仍写 `iam_cleanup`（`R10_DOC_NO_IAM_CLEANUP` 取 0）；漏 40924（`R10_API_DOC_CODES` 取 0）；lifecycle 缺小节；路由未注册 |
| R11 | 同 R1；测试内注册 GORM `Before Update` callback，对 `models.User` 返回错误 | 同 R1 | `docs/evidence/3168/R11-local-write-failure.txt` | 首行 provenance；`R11_HTTP=500`、`R11_CODE=50000`、`R11_LOCAL_ROWS_LIVE=1`、`R11_AUDIT_LOCAL_WRITE_FAILED=1`、`R11_OK=1`；末行 `RESULT: PASS` | 本地写入失败仍回 200（`R11_HTTP` 不匹配）；失败无审计（`R11_AUDIT_LOCAL_WRITE_FAILED` 取 0）；把 RowsAffected=0 当成成功（`R11_LOCAL_ROWS_LIVE` 取 0） |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3168/evidence.json` 的 `build` / `commit` / `dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 定向测试摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **ID set**：本地状态一律从测试库直读（`users` / `face_capture_batches` / `audit_logs`），不用 handler 返回值自证；IAM 侧一律读**有状态假 IAM 的内部状态**（`status` / `tokenVersion` / `bindings` / `writes`），不用调用序列代替结果。
- **derived values**：`R7_REUSED_*` 由假 IAM 收到的 POST 次数与返回 user id 比对得出；`R2/R3/R4/R9` 的零变更由「请求前后 rows 计数相等」得出。
- **negative**：见上表 negative 列（每行至少一条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3168.sh r1` | `docs/evidence/3168/R1-account-cancel-success.txt` | exit 0；首行 provenance；含 `R1_HTTP=200`、`R1_CODE=20000`、`R1_LOCAL_DELETED=1`、`R1_LOCAL_STATUS_DELETED=1`、`R1_FACE_PENDING_REJECTED=1`、`R1_FACE_REJECT_REASON=1`、`R1_FACE_APPROVED_UNTOUCHED=1`、`R1_AUDIT_SELF_CANCEL=1`、`R1_IAM_WRITE_COUNT=1`、`R1_IAM_FINAL_STATUS=deleted`、`R1_IAM_TOKEN_REVOKED=1`、`R1_IAM_UNBIND=1`、`R1_NO_DELETE_CALL=1`、`R1_RESP_TOKEN_REVOKED=1`、`R1_OK=1`；末行 `RESULT: PASS` | 15 个 token 全为期望值且 `R1_OK=1` | 未解绑（`WxOpenid` 未下发）→ `R1_IAM_UNBIND` 取 0；未带随机 password → `R1_IAM_TOKEN_REVOKED` 取 0；出现第二次 IAM 写 → `R1_IAM_WRITE_COUNT` 不为 1 | dev |
| R2 | `bash scripts/verify-3168.sh r2` | `docs/evidence/3168/R2-active-orders-block.txt` | exit 0；首行 provenance；含 `R2_HTTP=409`、`R2_CODE=40921`、`R2_COUNT=2`、`R2_LOCAL_UNCHANGED=1`、`R2_AUDIT_ROWS=0`、`R2_IAM_WRITES=0`、`R2_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R2_OK=1` | 终态订单被算成进行中 → `R2_COUNT` 不匹配；先写 IAM → `R2_IAM_WRITES` 非 0；本地被写 → `R2_LOCAL_UNCHANGED` 取 0 | dev |
| R3 | `bash scripts/verify-3168.sh r3` | `docs/evidence/3168/R3-unsettled-bills-block.txt` | exit 0；首行 provenance；含 `R3_HTTP=409`、`R3_CODE=40922`、`R3_COUNT=2`、`R3_SHORTFALL_ITEM=1`、`R3_REFUND_ITEM=1`、`R3_LOCAL_UNCHANGED=1`、`R3_IAM_WRITES=0`、`R3_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R3_OK=1` | 漏 `settlements` 侧 → `R3_REFUND_ITEM` 取 0；`renewal` 漏判 → `R3_COUNT` 不匹配；产生写入 → `R3_LOCAL_UNCHANGED` 取 0 | dev |
| R4 | `bash scripts/verify-3168.sh r4` | `docs/evidence/3168/R4-confirm-and-password.txt` | exit 0；首行 provenance；含 `R4_CONFIRM_MISSING_HTTP=400`、`R4_CONFIRM_MISSING_CODE=40002`、`R4_CONFIRM_MISMATCH_HTTP=400`、`R4_CONFIRM_MISMATCH_CODE=40002`、`R4_PASSWORD_REQUIRED_HTTP=400`、`R4_PASSWORD_REQUIRED_CODE=40002`、`R4_WRONG_PASSWORD_HTTP=409`、`R4_WRONG_PASSWORD_CODE=40923`、`R4_LOCAL_UNCHANGED=1`、`R4_IAM_WRITES=0`、`R4_OK=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值且 `R4_OK=1` | 错密码被放行 → `R4_WRONG_PASSWORD_HTTP` 取 200；无绑定缺密码被放行 → `R4_PASSWORD_REQUIRED_CODE` 不是 40002；任一例写入 → `R4_LOCAL_UNCHANGED` 取 0 | dev |
| R5 | `bash scripts/verify-3168.sh r5` | `docs/evidence/3168/R5-wxbound-no-password.txt` | exit 0；首行 provenance；含 `R5_HTTP=200`、`R5_CODE=20000`、`R5_WX_UNBOUND=1`、`R5_AUDIT_HAS_CREDENTIAL=0`、`R5_IAM_UNBIND=1`、`R5_IAM_FINAL_STATUS=deleted`、`R5_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R5_OK=1` | 微信账户被强制要密码 → `R5_HTTP` 取 400；`wx_unbound` 为假 → `R5_WX_UNBOUND` 取 0；审计 `has_credential` 为真 → `R5_AUDIT_HAS_CREDENTIAL` 取 1 | dev |
| R6 | `bash scripts/verify-3168.sh r6` | `docs/evidence/3168/R6-post-cancel-lockout.txt` | exit 0；首行 provenance；含 `R6_INACTIVE_40106=1`、`R6_DELETED_40106=1`、`R6_OK=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值且 `R6_OK=1` | `deleted` 被放行 → `R6_DELETED_40106` 取 0；既有 inactive 用例回归失败 → `R6_INACTIVE_40106` 取 0 | dev |
| R7 | `bash scripts/verify-3168.sh r7` | `docs/evidence/3168/R7-reregister-precondition.txt` | exit 0；首行 provenance；含 `R7_REUSED_DELETED=0`、`R7_REUSED_ACTIVE=1`、`R7_SYNC_MATCHES_DELETED=0`、`R7_SYNC_MATCHES_ACTIVE=1`、`R7_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R7_OK=1` | 已删账户被复用 → `R7_REUSED_DELETED` 取 1；同步命中软删行 → `R7_SYNC_MATCHES_DELETED` 取 1；活跃账户不再复用 → `R7_REUSED_ACTIVE` 取 0 | dev |
| R8 | `bash scripts/verify-3168.sh r8` | `docs/evidence/3168/R8-iam-terminal-failure.txt` | exit 0；首行 provenance；含 `R8_HTTP=502`、`R8_CODE=50000`、`R8_LOCAL_UNCHANGED=1`、`R8_LOCAL_WRITES=0`、`R8_AUDIT_IAM_FAILED=1`、`R8_NO_DELETE_CALL=1`、`R8_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R8_OK=1` | IAM 失败仍写本地 → `R8_LOCAL_WRITES` 非 0；失败后仍调 Delete → `R8_NO_DELETE_CALL` 取 0；把失败当成功 → `R8_HTTP` 不匹配 | dev |
| R9 | `bash scripts/verify-3168.sh r9` | `docs/evidence/3168/R9-iam-forbidden.txt` | exit 0；首行 provenance；含 `R9_HTTP=409`、`R9_CODE=40924`、`R9_REASON=iam_forbidden`、`R9_404_CODE=40924`、`R9_LOCAL_UNCHANGED=1`、`R9_AUDIT_IAM_FORBIDDEN=1`、`R9_IAM_WRITES=0`、`R9_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R9_OK=1` | 403 降级成 502 → `R9_CODE` 不匹配；403 仍软删本地 → `R9_LOCAL_UNCHANGED` 取 0；403 无审计 → `R9_AUDIT_IAM_FORBIDDEN` 取 0 | dev |
| R10 | `bash scripts/verify-3168.sh r10` | `docs/evidence/3168/R10-docs-and-route.txt` | exit 0；首行 provenance；含 `R10_ROUTE_IN_REGISTRY=1`、`R10_API_DOC_ENDPOINT=1`、`R10_API_DOC_CODES=1`、`R10_DOC_NO_IAM_CLEANUP=1`、`R10_LIFECYCLE_SECTION=1`、`R10_FEATURES_ROW=1`、`R10_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R10_OK=1` | 文档仍写 `iam_cleanup` → `R10_DOC_NO_IAM_CLEANUP` 取 0；漏 40924 → `R10_API_DOC_CODES` 取 0；路由未注册 → `R10_ROUTE_IN_REGISTRY` 取 0 | dev |
| R11 | `bash scripts/verify-3168.sh r11` | `docs/evidence/3168/R11-local-write-failure.txt` | exit 0；首行 provenance；含 `R11_HTTP=500`、`R11_CODE=50000`、`R11_LOCAL_ROWS_LIVE=1`、`R11_AUDIT_LOCAL_WRITE_FAILED=1`、`R11_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R11_OK=1` | 本地失败仍 200 → `R11_HTTP` 不匹配；失败无审计 → `R11_AUDIT_LOCAL_WRITE_FAILED` 取 0；RowsAffected=0 当成功 → `R11_LOCAL_ROWS_LIVE` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 生产 gin 路由 + 测试库 + 有状态假 IAM（最终状态 + 写次数） |
| R2 | runtime | 进行中订单阻断 + 前后快照零变更 |
| R3 | runtime | 两类欠款来源阻断 + 前后快照零变更 |
| R4 | runtime | 四个负例分支（40002 三例、40923 一例） |
| R5 | runtime | 微信绑定账户免密码路径 |
| R6 | runtime | `enforceSubjectValidity` 的 `deleted` 与 `inactive` 对照 |
| R7 | runtime | `CreateOrGetUser` 冲突扫描 + `findLocalUserForSync` 存活行匹配 |
| R8 | runtime | IAM 终止写入失败的 fail-closed 语义 |
| R9 | runtime | IAM 拒绝终止（403/404）→ 40924 + 审计 |
| R10 | static | 三份文档 + 路由注册表静态核验 |
| R11 | runtime | 本地写入失败（RowsAffected/事务）不静默 |

### Files（变更文件清单）

- `backend/handlers/user_account_cancel.go`
- `backend/handlers/user_account_cancel_test.go`
- `backend/handlers/iam_proxy.go`
- `backend/services/iam_client.go`
- `backend/middleware/iam_subject_test.go`
- `backend/main.go`
- `docs/spec/api/api.md`
- `docs/ops/account-lifecycle.md`
- `docs/spec/features.md`
- `scripts/verify-3168.sh`
- `docs/evidence/3168/plan.md`
- `docs/evidence/3168/R1-account-cancel-success.txt`
- `docs/evidence/3168/R2-active-orders-block.txt`
- `docs/evidence/3168/R3-unsettled-bills-block.txt`
- `docs/evidence/3168/R4-confirm-and-password.txt`
- `docs/evidence/3168/R5-wxbound-no-password.txt`
- `docs/evidence/3168/R6-post-cancel-lockout.txt`
- `docs/evidence/3168/R7-reregister-precondition.txt`
- `docs/evidence/3168/R8-iam-terminal-failure.txt`
- `docs/evidence/3168/R9-iam-forbidden.txt`
- `docs/evidence/3168/R10-docs-and-route.txt`
- `docs/evidence/3168/R11-local-write-failure.txt`
- `docs/evidence/3168/evidence.json`
- `docs/evidence/3168/pre-ready-3168.json`

- 删除：`docs/evidence/3168/R9-iam-cleanup-failure.txt`（Rev 1 产物，语义已不存在；`/work` 用 `git rm` 移出）。

### Workload

- Size: L
- Basis: 8 个产品/测试/脚本/文档文件改动（1 实现重写 + 1 测试重写 + 2 处存量收口 + 1 中间件用例 + 1 路由接线 + 3 份文档 + 1 证据 runner 重写）+ 11 条证据行；API 契约变更（删除 `iam_cleanup`、新增 `40924` 与 `token_revoked`）；跨仓依赖 2 个（非阻塞 `HiJohns/beaconiam#530`、`#531`）；无 migration
- Confidence: medium（`#530` 决定端到端「重新注册成功」；`#531` 决定 relation 停用的完整度，二者均不阻塞本单验收）

## Input Truth & Tool Preflight

- **Source of truth**：IAM 是账户权威（`status` / `wx_user_bindings` / `token_version` / `user_org_relations`），本地 `users` 是其缓存镜像。注销判定只读本地 `orders` / `order_payment_records` / `settlements`（业务侧权威），不新增第二套账户判定。
- **IAM 能力口径（Rev 2 核心）**：本单只使用既有三类 IAM 调用——`GET` + `/api/v1/internal/users/:identifier/wx-openid`（绑定读）、`PUT` + `/api/v1/users/:id`（终态 + 解绑 + token 吊销）、`GET` + `/api/v1/users/:id`（终态复核）。**禁止**使用 `DELETE` + `/api/v1/users/:id`（§1 第 4 行：恒 403 且覆盖终态）。
- **端点口径**：tuneloop 注册表核对以 `bash scripts/api-endpoint-check.sh --extract` 为唯一来源；新增路由 `/api/user/account/cancel` 由 B2 在 `/work` 注册，R10 断言其进入注册表。IAM 侧路径属另一仓库，按「方法 + 路径分离」书写，不参与 tuneloop 注册表校验。
- **差异核对**：Rev 1 的「IAM 清理」语义（`DeleteUser`）经源码核对不可行，已整体删除；相应响应字段 `iam_cleanup`、审计 action `SELF_CANCEL_CLEANUP_FAILED`、证据行 R9 一并改义。
- **损坏输入拒绝规则**：`confirm_text` 非逐字匹配、`password` 非空但 IAM 返回 401 → 明确 4xx；`ResolveUserOpenid` 传输失败 → 502/50000（不得降级成「无绑定」再放行免密码分支）。
- **工具预检（Rev 2 修正盲区）**：`scripts/verify-3168.sh` 只跑定向 `-run` 用例 + `go test ./... -run '^$'` 编译冒烟；重命令经 `scripts/heavy-run.sh`。
  Rev 1 的盲区是「假 IAM 不模拟 beaconiam 的 namespace/relation 语义，只断言调用顺序」——正是 Round 1 判红的根因。Rev 2 要求假 IAM **有状态**（模拟 `UpdateUser` 的 status/password/binding 写语义），并增加 `GetUser` 复核调用，断言「最终有效状态」而非顺序。
  仍存在的手工步骤：真实 IAM 的 `isNamespaceAdmin` / `EnabledOrgIDs` 闸门无法在单测内复现，故行 R9 用 403/404 打桩覆盖该分支，**真实环境**的 403 行为由 `#531` 收敛后另行验证（本条列入已知限制）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 注销语义 = 立即生效、不可恢复（本地软删 + IAM 终态 + 微信解绑 + token 吊销），不提供冷静期/恢复入口 | Architect + Owner | 本计划接受即锁定 | 若要「可恢复」需先定保留期与恢复入口（与「微信解绑」矛盾），另立 Issue；本单不实现 |
| D2 「有登录凭据」判定（`target_semantics`）：存在微信绑定即免密码，无绑定必须提供密码；`has_credential` 审计字段 = 本次是否真的校验过密码 | Architect | 本计划接受即锁定 | 「无密码一律拒绝」会让微信用户永久无法自助注销 → 需微信身份二次校验通道（另立） |
| D3 **（Rev 2 改）** 执行顺序固定为「只读校验（订单 → 账单 → 确认文本 → 密码）→ **唯一一次 IAM 写**（终态 + 解绑 + 随机密码触发 `token_version` 自增）→ 终态复核 → 本地事务」，**不再有 IAM 清理步骤**；任一前置失败零写入 | Architect | 本计划接受即锁定 | 若恢复「先 `DeleteUser` 再写终态」或反向顺序，会命中 beaconiam 的 403 闸门并覆盖终态（§1 第 4–5 行），R1/R9 期望值同时失效 |
| D4 员工上下文禁止走本端点（403/40303），员工注销仍走既有 `user_staff.go` 批量删除 | Architect | 本计划接受即锁定 | 允许员工自助注销会把商户/网点管理账号连同组织关系一并终止（不可逆），超出 S1 范围 |
| D5 `reserved` 计入进行中订单（11 状态集）；终态 `completed`/`cancelled`/`expired`/`transferred` 不阻塞 | Architect | 本计划接受即锁定 | 排除 `reserved` 会让「下单即可注销」变成刷号通道 |
| D6 核身批次复用既有 `rejected` 语义（`reject_reason='账号已注销'`），不新增枚举；`approved` 行保持原样 | Architect | 本计划接受即锁定 | 新增枚举需状态机与前端映射同步改动（前端不属本单） |
| D7 **（Rev 2 改）** 审计：`SELF_CANCEL` 与本地软删同一事务；三类失败审计（`SELF_CANCEL_IAM_FAILED` / `SELF_CANCEL_IAM_FORBIDDEN` / `SELF_CANCEL_LOCAL_WRITE_FAILED`）在事务外独立写入，不随回滚消失 | Architect | 本计划接受即锁定 | 净化失败语义会回到「静默吞错」（红线） |
| D8 请求体字段不设 `binding:"required"`，缺失由业务分支返回 40002 与中文文案；解析失败仍走 `bindmsg.Message` | Architect | 本计划接受即锁定 | 用 `binding:"required"` 需在 `bindmsg` 称呼表登记并触发称呼表断言，属另一 Issue |
| D9 端到端「同手机/邮箱/用户名重新注册成功」归 `external:HiJohns/beaconiam#530`；本单只交付 tuneloop 侧前置并给 R7 断言 | Architect | 本计划接受即锁定 | 塞进本单会因跨仓能力缺失永久阻塞 |
| D10 本地 `users.status='deleted'` 作为终态值（`varchar(20)` 无 CHECK），与 IAM `status` 同词 | Architect | 本计划接受即锁定 | 自造新值会让 `user_staff.go:2388` 的 `deleted` 跳过逻辑失效 |
| D11 **（新增）** IAM relation 停用（`user_org_relations.is_active=false`）不在本单，收敛到 `HiJohns/beaconiam#531`；本单以「已知限制」写入 `docs/ops/account-lifecycle.md` | Architect | 本计划接受即锁定 | 若坚持一次到位 → 本单改阻塞式跨仓依赖，S1/S2 全线等待 beaconiam 发版 |
| D12 **（新增）** IAM 拒绝终止（403/404）→ `409/40924`（不可重试，需人工），而不是 `502`（可重试） | Architect | 本计划接受即锁定 | 混同 502 会让无 relation 账户陷入无限重试 |
| D13 **（新增）** token 吊销的实现手段 = 随机密码轮换触发 `BumpTokenVersion`，不依赖 `DeleteUser`；随机密码不落日志/审计/响应 | Architect | 本计划接受即锁定 | 若用固定密码会形成账号接管风险；若依赖 `DeleteUser` 则该能力恒 403（§1 第 4 行） |

## Out of Scope

- 前端入口/二次确认页（S2 = #3169）。
- 物理删除、数据保留期、历史订单/乐器的归属迁移。
- IAM `user_org_relations.is_active=false`（relation 停用）与「一次性终止」原子能力 → `HiJohns/beaconiam#531`（本单**不阻塞**，但必须在 `docs/ops/account-lifecycle.md` 记「已知限制」）。
- 无 relation 行账户的自动补关系（`GrantCustomerRole` 需 `namespace_id`，且「为注销而授予角色」引入额外失败面）→ 本单给 `40924` + 审计，人工处置。
- 员工侧批量删除口径（`user_staff.go:2422 BatchDeleteUsers` 不动）。
- 短信/邮件验证码：`services.GetSMSGateway()` 当前恒为空串（`backend/services/iam.go:814-818`），本单不建验证码通道。
- 端到端「同手机/邮箱/用户名重新注册成功」→ `HiJohns/beaconiam#530`（见 D9）。

## Dependencies

- none

> 非阻塞跨仓引用（不构成本单前置）：HiJohns/beaconiam 的第 530 号（重新注册端到端验证）与第 531 号（relation 停用 / 一次性终止能力）。
> 两者不满足时本单仍可验收，口径见 Decision Lock D9 / D11。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3168 --summary-file tmp/pre-ready-3168-summary.md --changed-files tmp/pre-ready-3168-changed.txt --evidence-file docs/evidence/3168/evidence.json --report docs/evidence/3168/pre-ready-3168.json`
- 受影响命令（P4）：`bash scripts/verify-3168.sh r1` 至 `r11`（本单十一条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3168/R1-account-cancel-success.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R2-active-orders-block.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R3-unsettled-bills-block.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R4-confirm-and-password.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R5-wxbound-no-password.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R6-post-cancel-lockout.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R7-reregister-precondition.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R8-iam-terminal-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R9-iam-forbidden.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R10-docs-and-route.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R11-local-write-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

- 每份产物首行由 `verify_lib_provenance 3168` 生成；`docs/evidence/3168/evidence.json` 的 `build` 与首行逐字一致。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 产物末行统一 `RESULT: PASS`（`verify_lib_finish` 对账失败时写 `RESULT: FAIL` 并 exit 1）。
- Rev 2 证据必须在 Rev 2 的 fix commit **之后**重新生成；禁止只改 `evidence.json` 的 `build`/`commit` 冒充新证据。

## 既有断言影响（Rev 2 必须翻转的断言清单）

| 断言 | 旧期望（Rev 1 / 既有实现） | 新期望（Rev 2） | 理由 |
|---|---|---|---|
| `R1_IAM_DELETE_SECOND` | `1`（`UpdateUser` 后调 `DeleteUser`） | **删除该 token** | `DeleteUser` 恒 403 且覆盖终态（§1 第 4 行） |
| `R1_IAM_CLEANUP_DONE` | `1`（`iam_cleanup="done"`） | **删除该 token**，改为 `R1_IAM_TOKEN_REVOKED=1` | 清理语义不存在；token 吊销由随机密码触发 |
| `R9_*`（`R9-iam-cleanup-failure.txt`） | 200 + `iam_cleanup="pending"` + `SELF_CANCEL_CLEANUP_FAILED` | 409 + `40924` + `SELF_CANCEL_IAM_FORBIDDEN`（产物改名 `R9-iam-forbidden.txt`） | 「清理失败仍算成功」是假成功；IAM 拒绝必须显式不可重试 |
| `data.iam_cleanup` | 响应字段恒 `pending`（生产上恒失败） | **字段删除**（新增 `token_revoked`） | 字段语义已不存在 |
| `auditActionSelfCancelCleanupFailed` 常量 | 存在并被断言 | **删除**；新增 `SELF_CANCEL_IAM_FAILED` / `SELF_CANCEL_IAM_FORBIDDEN` | 失败分类按 IAM 语义拆分 |
| `AccountCancelIAM.DeleteUser` | 接口方法 | **删除** | 不使用该能力 |
| `iam_proxy.go` 未命中判定 | `err == gorm.ErrRecordNotFound` | `errors.Is(err, gorm.ErrRecordNotFound)` | 审计 Bug 5 |
| 既有不动用例 | — | `backend/middleware/iam_subject_test.go` 的 `inactive` / `token_version` / `not found` 三例期望值不变；`scanUserConflicts` 既有集成用例（`merchant_member_3149_test.go:118`、`merchant_member_3136_test.go`）夹具均为 `active`，结论不变 | — |

*Model: DeepSeek V4.1 Flash 1017*

