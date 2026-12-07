## Accepted Plan (Rev 1)

Issue: #3168 — [Sub-task of #3167] S1 后端：顾客自助注销端点（软删 + IAM 终态 + 微信解绑 + 核身批次作废 + 重新注册前置收口）
Checks-Index: v1

Tags: code:go, code:api-contract, code:doc, code:test

### 0. 范围裁定（Architect）

本单是 #3167 的 **S1（服务端）**，只交付：注销端点 + 服务端语义 + 服务端规范文档。
**不做**前端入口（S2）、**不做** IAM `CreateUser` 唯一性收口（跨仓 `external:HiJohns/beaconiam#530`）。

边界裁定（与父单一致，逐条可核验）：

| 层 | 事实 | 归属 |
|---|---|---|
| 注销端点与本地终态（`users.deleted_at` / `status='deleted'`） | 只有 tuneloop 能写 | 本单 |
| IAM 终态（`status='deleted'`）+ 微信解绑（`wx_user_bindings` 清零） | 只有 IAM 能写；tuneloop 使用既有 `UpdateUser`（`Status` + 空 `WxOpenid` = 解绑）与 `DeleteUser`（relation 停用 + TokenVersion bump + 留痕） | 本单（消费既有 IAM 能力，**不新增 IAM 方法**） |
| `CreateUser` 唯一性仍按「不限 status」判重 → 同手机/邮箱/用户名**重新注册**会被 IAM 拒 | beaconiam 应用层预检查 `dupQuery` 无 status 过滤 | `HiJohns/beaconiam#530`（本单只做 tuneloop 侧「不再复用已删账户」） |

### 1. 现状核对（代码为据，analyze 期只读）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 顾客**无任何**自助注销端点；只有员工批量软删 | `backend/handlers/user_staff.go:2422`（`BatchDeleteUsers`）、`backend/main.go` 无对应路由 |
| 2 | 本地软删列已存在；读路径普遍带 `deleted_at IS NULL` | `backend/models/models.go:54`（`DeletedAt *time.Time`）、`backend/handlers/user_staff.go:1795`（`GetCurrentUser`） |
| 3 | 注销后拦截已具备：每请求向 IAM 查 `status`/`token_version`，非 active → `40106`，旧 token → `40107`，查不到 → `40105` | `backend/middleware/iam.go:107-167`（`enforceSubjectValidity`） |
| 4 | IAM 侧能力足够：`DeleteUser` = 停用 relations + TokenVersion 自增 + 留痕；`UpdateUser` 接受 `Status` 且 `WxOpenid=""` 表示**解绑全部绑定行** | `backend/services/iam_client.go:2025`、`:1801`；beaconiam `internal/handler/user_handler.go:542-568` |
| 5 | beaconiam 的 `mark_deleted` 会在下次微信登录自动复活原户，故必须再置 `status=deleted`（`reactivateMarkedDeletedUser` 只认 `inactive + mark_deleted`） | beaconiam `internal/auth/handler.go:2334-2350` |
| 6 | IAM `CreateUser` 判重**不限 status** → 重新注册仍被拒（跨仓） | beaconiam `internal/handler/user_handler.go:686-719`；`HiJohns/beaconiam#530` |
| 7 | 员工侧 create-or-get 冲突扫描 `scanUserConflicts` **不限 status** → 已删账户会被当作可复用账户返回 | `backend/services/iam_client.go:818-870` |
| 8 | IAM→本地同步按 `iam_sub OR email` 命中本地缓存，**未排除软删行** → 活跃 IAM 账户与本地已删行同邮箱时会把已删行复活（改 `iam_sub`） | `backend/handlers/iam_proxy.go:1164`（`IAMProxyHandler.SyncUsers`） |
| 9 | 核身批次部分唯一索引只锁 `pending` 行，把 pending 改为 `rejected` 即释放唯一性 | `backend/database/migrations/20260829004_face_capture_pending_unique.up.sql` |
| 10 | 订单进行中状态常量共 15 个，其中 11 个属于「进行中」 | `backend/models/models.go:158-172` |
| 11 | 欠款/待退款两类来源为 `order_payment_records`（`order_type IN ('payment_shortfall','renewal')` 且 `status='pending'`）与 `settlements.refund_status='pending'` | `backend/models/models.go:425-450`、`:302-317` |

### 2. 冻结的 API 契约（S2 按此实现前端）

路由：`/api/user/account/cancel`（方法 POST，登记在 `userOptionalAuth` 组——顾客无 `tid`/`oid` 也可调用）。

请求体：

```json
{ "confirm_text": "注销账号", "password": "<可选：有登录凭据的账户必填>" }
```

响应（HTTP 状态 + `code`）：

| 场景 | HTTP | code | data |
|---|---|---|---|
| 成功 | 200 | 20000 | `{user_id, cancelled_at, wx_unbound, face_batches_rejected, iam_cleanup}` |
| 未登录 | 401 | 40104 | `{message}` |
| 员工上下文（`IsStaffContext`） | 403 | 40303 | `{message:"员工账户不支持自助注销，请联系管理员处理"}` |
| 请求体不可解析 | 400 | 40002 | `bindmsg.Message(err)` |
| `confirm_text` 缺失或不等于「注销账号」 | 400 | 40002 | `{message:"请输入「注销账号」以确认"}` |
| 无微信绑定的账户缺 `password` | 400 | 40002 | `{message:"请输入登录密码以确认注销"}` |
| 存在进行中订单 | 409 | 40921 | `{reason:"active_orders", count, orders:[{id,order_no,status}]}` |
| 存在未结清账单 | 409 | 40922 | `{reason:"unsettled_bills", count, items:[{type,order_id,amount,status}]}` |
| 二次确认失败（密码不正确） | 409 | 40923 | `{message:"注销确认失败，请重新输入密码"}` |
| IAM 终态写入失败（零本地变更） | 502 | 50000 | `{message:"注销失败，请稍后再试"}` |
| IAM 终态成功但本地提交失败 | 500 | 50000 | `{message:"注销未完成，请联系客服处理"}` |

`40921` 状态集（与 `models.OrderStatus*` 逐字对应，11 个）：
`reserved`、`paid`、`pending_shipment`、`in_transit`、`shipped`、`in_lease`、`returning`、`returned`、`deposit_refunding`、`damage_appealing`、`pending_damage_response`。
终态 `completed` / `cancelled` / `expired` / `transferred` 不阻塞。

`40922` 两侧来源（`不设时限`）：
- `order_payment_records`：`user_id = 本地 user.id` 且 `status='pending'` 且 `order_type IN ('payment_shortfall','renewal')`；
- `settlements`：`refund_status='pending'` 且 `orders.user_id = 本地 user.id`（`settlements.order_id → orders.id`）。

`items[]` 口径（固定）：欠款项 `{type:"payment_shortfall", order_id, amount:<记录 amount 分>, status:"pending"}`；退款项 `{type:"settlement_refund", order_id, amount:<settlement.cash_refundable 分>, status:<refund_status>}`。`count = len(items)`。

### 3. 执行顺序与失败语义（唯一顺序，防部分失败）

1. 鉴权（`middleware.GetUserID` 为空 → 401/40104）→ 员工守卫（`middleware.IsStaffContext` → 403/40303）。
2. 请求体解析（失败 → 400/40002 `bindmsg.Message`）。
3. `confirm_text` 逐字比对「注销账号」（失败 → 400/40002）。
4. 载入本地行：`users WHERE iam_sub = ? AND deleted_at IS NULL`（`database.IdentityCtx`，避免租户作用域误伤）；不存在 → 401/40104。
5. 进行中订单（40921）→ 6. 未结清账单（40922）—— **只读，任一不满足直接返回，零写入**。
7. 二次确认：`password` 非空 → IAM 密码校验（401 → 409/40923）；`password` 为空且该账户**无微信绑定** → 400/40002（见 D2）。
8. IAM 终态：`UpdateUser(iam_sub, {Status:"deleted", WxOpenid:""})`；失败 → 502/50000，**本地零变更**。
9. 本地事务：`users.deleted_at=now()` + `users.status='deleted'`；`face_capture_batches` 中该用户 `status='pending'` 行 → `status='rejected'`、`reject_reason='账号已注销'`；写 `audit_logs`（`action='SELF_CANCEL'`）。事务失败 → 500/50000 `注销未完成，请联系客服处理`（IAM 已是终态，用户已无法登录：`enforceSubjectValidity` 拦 `40106`），并写一条 `SELF_CANCEL_LOCAL_WRITE_FAILED` 审计；
10. IAM 清理：`DeleteUser(iam_sub)`；失败**不得静默** → 写 `audit_logs`（`SELF_CANCEL_CLEANUP_FAILED`）+ 日志 + 响应 `data.iam_cleanup="pending"`（HTTP 仍 200，注销业务上已生效）。

### 4. 变更点

**B1. `backend/handlers/user_account_cancel.go`（新增）**

```go
// AccountCancelIAM 是注销端点对 IAM 的依赖面（仅此四处）。
type AccountCancelIAM interface {
    ResolveUserOpenid(identifier string) (string, error)
    UpdateUser(userID string, req *services.UpdateUserRequest) error
    DeleteUser(userID string) error
    VerifyPassword(identifier, password string) error
}

type AccountCancelHandler struct{ iam AccountCancelIAM } // nil → 生产默认实现
func (h *AccountCancelHandler) CancelAccount(c *gin.Context)
```

- 默认实现包装 `services.NewIAMClient()` + `services.NewIAMService()`；`VerifyPassword` 调 `IAMService.IAMLogin(identifier, password)`，仅 `IAMLoginError.Status == 401` 映射为哨兵 `errAccountCancelBadPassword`（其它错误按传输失败上抛）。
- 只读校验与写入严格分离：第 5–7 步任何失败都在任何写操作之前返回。
- 审计：`writeAuditLog(tx, user.TenantID, user.ID, "SELF_CANCEL", "user", user.ID, details)`；`details = {reason:"self_service", has_credential, wx_openid_sha256, active_orders_released:0, face_batches_rejected, iam_cleanup}`。`wx_openid_sha256` = 绑定时 openid 的 sha256 十六进制；无绑定为 `""`。审计与本地软删**同一事务**。

**B2. `backend/main.go`（1 行接线）**

在 `userOptionalAuth` 组注册注销路由（`handlers.NewAccountCancelHandler().CancelAccount`），与 `/user/pending-orders` 等同组。

**B3. `backend/handlers/iam_proxy.go`（`SyncUsers` 存活行收口）**

把 `db.Where("iam_sub = ?", user.ID).Or("email = ?", user.Email)` 抽成单一实现：

```go
// findLocalUserForSync 定位 IAM 同步对应的本地行：只匹配存活行。
func findLocalUserForSync(db *gorm.DB, iamSub, email string) (*models.User, error)
```

语义：`deleted_at IS NULL AND (iam_sub = ? OR email = ?)`（显式括号，防 OR 优先级把软删行带回来）；未命中返回 `gorm.ErrRecordNotFound`（与既有 `err == gorm.ErrRecordNotFound` 建影子行分支兼容）。

**B4. `backend/services/iam_client.go`（`scanUserConflicts` 存活态收口）**

冲突扫描跳过 `Status == "inactive"` / `Status == "deleted"` 的账户（与 `user_staff.go:2388` 既有口径一致），使已删账户不再被当作「可复用账户」返回。`pending`/`active` 仍构成冲突（标识仍被占用）。

**B5. `backend/handlers/user_account_cancel_test.go`（新增）**

覆盖 R1–R5、R7–R9：生产路由 + `testfixtures.SetupTestDB` + 可注入 `AccountCancelIAM` 假实现（IA 调用序列可断言）；R7 复用既有 IAM stub `newIAM3136`。

**B6. `backend/middleware/iam_subject_test.go`（追加 1 个用例）**

`TestEnforceSubjectValidity_UserDeletedStatus_Returns40106`：IAM 返回 `status="deleted"` → `40106`（证明注销后旧 token 被拦）。

**B7. 文档（3 份）**

- `docs/spec/api/api.md`：新增 §2.4.2「顾客自助注销」，逐条列 §2 的请求/响应/错误码与 40921/40922 判定集。
- `docs/ops/account-lifecycle.md`：新增「自助注销」小节（状态语义、不可恢复、微信解绑、重新注册前置与跨仓依赖、IAM 清理 pending 的处置）。
- `docs/spec/features.md`：§一.5「个人中心」增一行自助注销能力。

**B8. `scripts/verify-3168.sh`（新增证据 runner）**

`source scripts/verify-lib.sh`；`verify_lib_provenance 3168` 首行、`verify_lib_finish 3168` 末行；每模式只写自己的 artifact；重命令经 `scripts/heavy-run.sh`；只跑定向 `-run` 用例 + `go test ./... -run '^$'` 编译冒烟（不跑全量，P20）。

### 5. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 正向注销成功（软删 + IAM 终态 + 解绑 + 核身批次作废 + 审计） | `backend/handlers/user_account_cancel.go` | 路由 `/api/user/account/cancel`（POST） | 活跃顾客（无订单/无账单/有 pending 与 approved 核身批次各 1 条，无微信绑定，密码正确） | 后端（Postgres 测试库 + 假 IAM） | HTTP 200 / code 20000；本地 `deleted_at` 非空且 `status='deleted'`；pending 批次变 `rejected` 且 `reject_reason='账号已注销'`，approved 批次不变；`audit_logs` 有 `SELF_CANCEL` 行；IAM 调用顺序为 先 `UpdateUser`（`status=deleted` + 空 `wx_openid`）后 `DeleteUser`；`data.iam_cleanup="done"` | `bash scripts/verify-3168.sh r1` → `docs/evidence/3168/R1-account-cancel-success.txt` |
| R2 负例：进行中订单阻断（40921 + 零变更） | 同上 | 同上 | 顾客有 2 条进行中订单（`in_lease` + `deposit_refunding`） | 后端 | HTTP 409 / code 40921；`data.count=2`；本地 `users`/`face_capture_batches`/`audit_logs` 全部零变更；IAM 写调用 0 次 | `bash scripts/verify-3168.sh r2` → `docs/evidence/3168/R2-active-orders-block.txt` |
| R3 负例：未结清账单阻断（40922 + 零变更） | 同上 | 同上 | 顾客有 1 条 `payment_shortfall` pending 记录 + 1 条 `settlements.refund_status='pending'` | 后端 | HTTP 409 / code 40922；`data.count=2`；两类 `type` 各自出现；零本地写入、IAM 写调用 0 次 | `bash scripts/verify-3168.sh r3` → `docs/evidence/3168/R3-unsettled-bills-block.txt` |
| R4 负例：确认文本与密码（40002 两例 + 40923，零变更） | 同上 | 同上 | (a) `confirm_text` 缺失；(b) `confirm_text` 错字；(c) 无微信绑定且缺 `password`；(d) 密码错 | 后端 | (a)(b)(c) → HTTP 400 / code 40002（三例）；(d) → HTTP 409 / code 40923；四例均零本地写入、IAM 写调用 0 次 | `bash scripts/verify-3168.sh r4` → `docs/evidence/3168/R4-confirm-and-password.txt` |
| R5 微信绑定账户免密码注销（绑定即凭据） | 同上 | 同上 | 顾客有微信绑定 + 不传 `password` | 后端 | HTTP 200 / code 20000；`data.wx_unbound=true`；审计 `has_credential=false`；IAM 解绑调用 1 次 | `bash scripts/verify-3168.sh r5` → `docs/evidence/3168/R5-wxbound-no-password.txt` |
| R6 注销后拦截：旧 token 触发 40106 | `backend/middleware/iam_subject_test.go` | `enforceSubjectValidity`（`IAMInterceptor` 与 `OptionalIAMInterceptor` 共用） | 打桩 IAM 返回 `status=deleted`（对照 `status=inactive` 既有用例） | 后端 | 两者均 `401` + `code=40106`（既有 inactive 用例与新增 deleted 用例同时通过） | `bash scripts/verify-3168.sh r6` → `docs/evidence/3168/R6-post-cancel-lockout.txt` |
| R7 重新注册前置收口（不再复用已删账户 / 同步不复活软删行） | `backend/services/iam_client.go`、`backend/handlers/iam_proxy.go` | `IAMClient.CreateOrGetUser` 的冲突扫描、`findLocalUserForSync` | IAM 侧存在同邮箱 `deleted` 账户与同邮箱 `active` 账户；本地存在同邮箱软删行 | 后端 | 已删账户不被复用（改为新建），活跃账户仍被复用；`findLocalUserForSync` 对软删行返回未命中、对存活行命中 | `bash scripts/verify-3168.sh r7` → `docs/evidence/3168/R7-reregister-precondition.txt` |
| R8 负例：IAM 终态写入失败 → 502 且零本地变更 | `backend/handlers/user_account_cancel.go` | 同 R1 | 假 IAM 对 `UpdateUser` 返回 500 | 后端 | HTTP 502 / code 50000；本地 `users`/批次/审计零写入；`DeleteUser` 调用 0 次 | `bash scripts/verify-3168.sh r8` → `docs/evidence/3168/R8-iam-terminal-failure.txt` |
| R9 IAM 清理失败不静默（`iam_cleanup=pending` + 审计留痕） | 同上 | 同 R1 | 假 IAM `UpdateUser` 成功、`DeleteUser` 返回 500 | 后端 | HTTP 200 / code 20000 且 `data.iam_cleanup="pending"`；本地已软删；存在 `SELF_CANCEL` 与 `SELF_CANCEL_CLEANUP_FAILED` 两条审计 | `bash scripts/verify-3168.sh r9` → `docs/evidence/3168/R9-iam-cleanup-failure.txt` |
| R10 文档与路由注册可核验 | `docs/spec/api/api.md`、`docs/ops/account-lifecycle.md`、`docs/spec/features.md`、`backend/main.go` | 静态核验 + 路由注册表 | 实现完成后 | 文档/后端 | api.md 含端点与 40921/40922/40923；lifecycle 含自助注销小节（不可恢复/解绑/重新注册前置）；features.md 含能力行；路由注册表含注销路由 | `bash scripts/verify-3168.sh r10` → `docs/evidence/3168/R10-docs-and-route.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 测试库：`users{iam_sub:S1, tenant_id:零 UUID, status:active, deleted_at:NULL}`；`face_capture_batches` 2 行（`pending`、`approved`）；假 IAM：`ResolveUserOpenid` 空串、`VerifyPassword` 成功、`UpdateUser`/`DeleteUser` 200 并记录顺序 | gin 路由 `/api/user/account/cancel`（POST）+ `NewAccountCancelHandler` | `docs/evidence/3168/R1-account-cancel-success.txt` | 首行 provenance；`R1_HTTP=200`、`R1_CODE=20000`、`R1_LOCAL_DELETED=1`、`R1_LOCAL_STATUS_DELETED=1`、`R1_FACE_PENDING_REJECTED=1`、`R1_FACE_REJECT_REASON=1`、`R1_FACE_APPROVED_UNTOUCHED=1`、`R1_AUDIT_SELF_CANCEL=1`、`R1_IAM_UPDATE_FIRST=1`、`R1_IAM_DELETE_SECOND=1`、`R1_IAM_UNBIND=1`、`R1_IAM_CLEANUP_DONE=1`、`R1_OK=1`；末行 `RESULT: PASS` | 未解绑（`WxOpenid` 未下发）→ `R1_IAM_UNBIND` 取 0；批次未作废 → `R1_FACE_PENDING_REJECTED` 取 0；先删后置终态 → `R1_IAM_UPDATE_FIRST` 取 0；审计未落 → `R1_AUDIT_SELF_CANCEL` 取 0 |
| R2 | 同 R1 的顾客 + `orders` 2 行（`in_lease`、`deposit_refunding`）；假 IAM 写调用计数置零 | 同 R1 | `docs/evidence/3168/R2-active-orders-block.txt` | 首行 provenance；`R2_HTTP=409`、`R2_CODE=40921`、`R2_COUNT=2`、`R2_LOCAL_UNCHANGED=1`、`R2_AUDIT_ROWS=0`、`R2_IAM_WRITES=0`、`R2_OK=1`；末行 `RESULT: PASS` | 终态订单被算作进行中（`count` 变 3）→ `R2_COUNT` 不匹配；先写 IAM 再判订单 → `R2_IAM_WRITES` 非 0 |
| R3 | 同 R1 的顾客 + `order_payment_records{order_type:payment_shortfall,status:pending,amount:5000}` + `settlements{refund_status:pending,cash_refundable:2000}` 及其订单 | 同 R1 | `docs/evidence/3168/R3-unsettled-bills-block.txt` | 首行 provenance；`R3_HTTP=409`、`R3_CODE=40922`、`R3_COUNT=2`、`R3_SHORTFALL_ITEM=1`、`R3_REFUND_ITEM=1`、`R3_LOCAL_UNCHANGED=1`、`R3_IAM_WRITES=0`、`R3_OK=1`；末行 `RESULT: PASS` | 漏掉 `settlements` 一侧 → `R3_REFUND_ITEM` 取 0 且 `R3_COUNT` 变 1；`renewal` 记录被漏判 → `R3_COUNT` 不匹配 |
| R4 | 同 R1 的顾客，四次请求：(a) 无 `confirm_text`；(b) `confirm_text="注销"`；(c) 无微信绑定且无 `password`；(d) `password="wrong"`（假 IAM 返回 401） | 同 R1 | `docs/evidence/3168/R4-confirm-and-password.txt` | 首行 provenance；`R4_CONFIRM_MISSING_HTTP=400`、`R4_CONFIRM_MISSING_CODE=40002`、`R4_CONFIRM_MISMATCH_HTTP=400`、`R4_CONFIRM_MISMATCH_CODE=40002`、`R4_PASSWORD_REQUIRED_HTTP=400`、`R4_PASSWORD_REQUIRED_CODE=40002`、`R4_WRONG_PASSWORD_HTTP=409`、`R4_WRONG_PASSWORD_CODE=40923`、`R4_LOCAL_UNCHANGED=1`、`R4_IAM_WRITES=0`、`R4_OK=1`；末行 `RESULT: PASS` | 错密码仍注销 → `R4_WRONG_PASSWORD_HTTP` 取 200；无绑定且缺密码被放行 → `R4_PASSWORD_REQUIRED_CODE` 不是 40002；任一例产生写入 → `R4_LOCAL_UNCHANGED` 取 0 |
| R5 | 同 R1 的顾客 + 假 IAM `ResolveUserOpenid` 返回非空 openid；请求只带 `confirm_text` | 同 R1 | `docs/evidence/3168/R5-wxbound-no-password.txt` | 首行 provenance；`R5_HTTP=200`、`R5_CODE=20000`、`R5_WX_UNBOUND=1`、`R5_AUDIT_HAS_CREDENTIAL=0`、`R5_IAM_UNBIND=1`、`R5_OK=1`；末行 `RESULT: PASS` | 把微信账户也强制要密码 → `R5_HTTP` 取 400；审计把 `has_credential` 写成真 → `R5_AUDIT_HAS_CREDENTIAL` 取 1 |
| R6 | 中间件用例：假 IAM 返回 `status=inactive`（既有）与 `status=deleted`（新增），`claims.UserID=u-1` | `enforceSubjectValidity` | `docs/evidence/3168/R6-post-cancel-lockout.txt` | 首行 provenance；`R6_INACTIVE_40106=1`、`R6_DELETED_40106=1`、`R6_OK=1`；末行 `RESULT: PASS` | `deleted` 被当作 active 放行 → `R6_DELETED_40106` 取 0 |
| R7 | 假 IAM `newIAM3136`：`users=[{id:DEL,email:shared@x,status:deleted},{id:ACT,email:act@x,status:active}]`；本地 `users` 一行软删且 `email=shared@x` | `IAMClient.CreateOrGetUser`、`findLocalUserForSync` | `docs/evidence/3168/R7-reregister-precondition.txt` | 首行 provenance；`R7_REUSED_DELETED=0`、`R7_REUSED_ACTIVE=1`、`R7_SYNC_MATCHES_DELETED=0`、`R7_SYNC_MATCHES_ACTIVE=1`、`R7_OK=1`；末行 `RESULT: PASS` | 已删账户仍被复用（返回 `DEL` 的 id）→ `R7_REUSED_DELETED` 取 1；`findLocalUserForSync` 命中软删行 → `R7_SYNC_MATCHES_DELETED` 取 1；活得账户不再被复用 → `R7_REUSED_ACTIVE` 取 0 |
| R8 | 同 R1 的顾客；假 IAM `UpdateUser` 返回 500 | 同 R1 | `docs/evidence/3168/R8-iam-terminal-failure.txt` | 首行 provenance；`R8_HTTP=502`、`R8_CODE=50000`、`R8_LOCAL_UNCHANGED=1`、`R8_LOCAL_WRITES=0`、`R8_IAM_DELETE_CALLS=0`、`R8_OK=1`；末行 `RESULT: PASS` | IAM 失败后仍写本地 → `R8_LOCAL_WRITES` 非 0；失败后继续 `DeleteUser` → `R8_IAM_DELETE_CALLS` 非 0 |
| R9 | 同 R1 的顾客；假 IAM `UpdateUser` 200、`DeleteUser` 返回 500 | 同 R1 | `docs/evidence/3168/R9-iam-cleanup-failure.txt` | 首行 provenance；`R9_HTTP=200`、`R9_CODE=20000`、`R9_CLEANUP_PENDING=1`、`R9_AUDIT_SELF_CANCEL=1`、`R9_AUDIT_CLEANUP_FAILED=1`、`R9_LOCAL_DELETED=1`、`R9_OK=1`；末行 `RESULT: PASS` | 清理失败被静默吞掉（无审计行、仍回 `done`）→ `R9_AUDIT_CLEANUP_FAILED` 取 0 或 `R9_CLEANUP_PENDING` 取 0；本地未软删 → `R9_LOCAL_DELETED` 取 0 |
| R10 | 实现完成后的仓库状态 | 静态核验（`api-endpoint-check.sh --extract` + grep） | `docs/evidence/3168/R10-docs-and-route.txt` | 首行 provenance；`R10_ROUTE_IN_REGISTRY=1`、`R10_API_DOC_ENDPOINT=1`、`R10_API_DOC_CODES=1`、`R10_LIFECYCLE_SECTION=1`、`R10_FEATURES_ROW=1`、`R10_OK=1`；末行 `RESULT: PASS` | 文档漏 40923 → `R10_API_DOC_CODES` 取 0；lifecycle 缺「自助注销」小节 → `R10_LIFECYCLE_SECTION` 取 0；路由未注册 → `R10_ROUTE_IN_REGISTRY` 取 0 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3168/evidence.json` 的 `build` / `commit` / `dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 定向测试摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **ID set**：本地状态一律从测试库直读（`users` / `face_capture_batches` / `audit_logs`），不用 handler 返回值自证。
- **derived values**：`R7_REUSED_*` 由假 IAM 收到的 POST 次数与返回的 user id 比对得出；`R2/R3` 的零变更由「请求前后快照 rows 计数相等」得出。
- **negative**：见上表 negative 列（每行至少一条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3168.sh r1` | `docs/evidence/3168/R1-account-cancel-success.txt` | exit 0；首行 provenance；含 `R1_HTTP=200`、`R1_CODE=20000`、`R1_LOCAL_DELETED=1`、`R1_LOCAL_STATUS_DELETED=1`、`R1_FACE_PENDING_REJECTED=1`、`R1_FACE_REJECT_REASON=1`、`R1_FACE_APPROVED_UNTOUCHED=1`、`R1_AUDIT_SELF_CANCEL=1`、`R1_IAM_UPDATE_FIRST=1`、`R1_IAM_DELETE_SECOND=1`、`R1_IAM_UNBIND=1`、`R1_IAM_CLEANUP_DONE=1`、`R1_OK=1`；末行 `RESULT: PASS` | 13 个 token 全为期望值且 `R1_OK=1` | 未下发空 `wx_openid` → `R1_IAM_UNBIND` 取 0；pending 批次未改 → `R1_FACE_PENDING_REJECTED` 取 0；先 `DeleteUser` 后 `UpdateUser` → `R1_IAM_UPDATE_FIRST` 取 0 | dev |
| R2 | `bash scripts/verify-3168.sh r2` | `docs/evidence/3168/R2-active-orders-block.txt` | exit 0；首行 provenance；含 `R2_HTTP=409`、`R2_CODE=40921`、`R2_COUNT=2`、`R2_LOCAL_UNCHANGED=1`、`R2_AUDIT_ROWS=0`、`R2_IAM_WRITES=0`、`R2_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R2_OK=1` | 终态订单被算成进行中 → `R2_COUNT` 不匹配；先写 IAM → `R2_IAM_WRITES` 非 0；请求后库内 `deleted_at` 被写 → `R2_LOCAL_UNCHANGED` 取 0 | dev |
| R3 | `bash scripts/verify-3168.sh r3` | `docs/evidence/3168/R3-unsettled-bills-block.txt` | exit 0；首行 provenance；含 `R3_HTTP=409`、`R3_CODE=40922`、`R3_COUNT=2`、`R3_SHORTFALL_ITEM=1`、`R3_REFUND_ITEM=1`、`R3_LOCAL_UNCHANGED=1`、`R3_IAM_WRITES=0`、`R3_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R3_OK=1` | 漏 `settlements` 侧 → `R3_REFUND_ITEM` 取 0；`renewal` 漏判 → `R3_COUNT` 不匹配；产生写入 → `R3_LOCAL_UNCHANGED` 取 0 | dev |
| R4 | `bash scripts/verify-3168.sh r4` | `docs/evidence/3168/R4-confirm-and-password.txt` | exit 0；首行 provenance；含 `R4_CONFIRM_MISSING_HTTP=400`、`R4_CONFIRM_MISSING_CODE=40002`、`R4_CONFIRM_MISMATCH_HTTP=400`、`R4_CONFIRM_MISMATCH_CODE=40002`、`R4_PASSWORD_REQUIRED_HTTP=400`、`R4_PASSWORD_REQUIRED_CODE=40002`、`R4_WRONG_PASSWORD_HTTP=409`、`R4_WRONG_PASSWORD_CODE=40923`、`R4_LOCAL_UNCHANGED=1`、`R4_IAM_WRITES=0`、`R4_OK=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值且 `R4_OK=1` | 错密码被放行 → `R4_WRONG_PASSWORD_HTTP` 取 200；无绑定缺密码被放行 → `R4_PASSWORD_REQUIRED_CODE` 不是 40002；任一例写入 → `R4_LOCAL_UNCHANGED` 取 0 | dev |
| R5 | `bash scripts/verify-3168.sh r5` | `docs/evidence/3168/R5-wxbound-no-password.txt` | exit 0；首行 provenance；含 `R5_HTTP=200`、`R5_CODE=20000`、`R5_WX_UNBOUND=1`、`R5_AUDIT_HAS_CREDENTIAL=0`、`R5_IAM_UNBIND=1`、`R5_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R5_OK=1` | 微信账户被强制要密码 → `R5_HTTP` 取 400；`wx_unbound` 为假 → `R5_WX_UNBOUND` 取 0；审计 has_credential 为真 → `R5_AUDIT_HAS_CREDENTIAL` 取 1 | dev |
| R6 | `bash scripts/verify-3168.sh r6` | `docs/evidence/3168/R6-post-cancel-lockout.txt` | exit 0；首行 provenance；含 `R6_INACTIVE_40106=1`、`R6_DELETED_40106=1`、`R6_OK=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值且 `R6_OK=1` | `deleted` 被放行 → `R6_DELETED_40106` 取 0；既有 inactive 用例回归失败 → `R6_INACTIVE_40106` 取 0 | dev |
| R7 | `bash scripts/verify-3168.sh r7` | `docs/evidence/3168/R7-reregister-precondition.txt` | exit 0；首行 provenance；含 `R7_REUSED_DELETED=0`、`R7_REUSED_ACTIVE=1`、`R7_SYNC_MATCHES_DELETED=0`、`R7_SYNC_MATCHES_ACTIVE=1`、`R7_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值且 `R7_OK=1` | 已删账户被复用 → `R7_REUSED_DELETED` 取 1；同步命中软删行 → `R7_SYNC_MATCHES_DELETED` 取 1；活跃账户不再复用 → `R7_REUSED_ACTIVE` 取 0 | dev |
| R8 | `bash scripts/verify-3168.sh r8` | `docs/evidence/3168/R8-iam-terminal-failure.txt` | exit 0；首行 provenance；含 `R8_HTTP=502`、`R8_CODE=50000`、`R8_LOCAL_UNCHANGED=1`、`R8_LOCAL_WRITES=0`、`R8_IAM_DELETE_CALLS=0`、`R8_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R8_OK=1` | IAM 失败仍写本地 → `R8_LOCAL_WRITES` 非 0；失败后继续清理 → `R8_IAM_DELETE_CALLS` 非 0；把失败当成功（HTTP 200）→ `R8_HTTP` 不匹配 | dev |
| R9 | `bash scripts/verify-3168.sh r9` | `docs/evidence/3168/R9-iam-cleanup-failure.txt` | exit 0；首行 provenance；含 `R9_HTTP=200`、`R9_CODE=20000`、`R9_CLEANUP_PENDING=1`、`R9_AUDIT_SELF_CANCEL=1`、`R9_AUDIT_CLEANUP_FAILED=1`、`R9_LOCAL_DELETED=1`、`R9_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值且 `R9_OK=1` | 清理失败被静默吞掉 → `R9_AUDIT_CLEANUP_FAILED` 取 0 或 `R9_CLEANUP_PENDING` 取 0；本地未软删 → `R9_LOCAL_DELETED` 取 0 | dev |
| R10 | `bash scripts/verify-3168.sh r10` | `docs/evidence/3168/R10-docs-and-route.txt` | exit 0；首行 provenance；含 `R10_ROUTE_IN_REGISTRY=1`、`R10_API_DOC_ENDPOINT=1`、`R10_API_DOC_CODES=1`、`R10_LIFECYCLE_SECTION=1`、`R10_FEATURES_ROW=1`、`R10_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R10_OK=1` | api.md 漏 40923 → `R10_API_DOC_CODES` 取 0；lifecycle 缺小节 → `R10_LIFECYCLE_SECTION` 取 0；路由未注册 → `R10_ROUTE_IN_REGISTRY` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 生产 gin 路由 + 测试库 + 可注入假 IAM（调用序列断言） |
| R2 | runtime | 进行中订单阻断 + 前后快照零变更 |
| R3 | runtime | 两类欠款来源阻断 + 前后快照零变更 |
| R4 | runtime | 四个负例分支（40002 三例、40923 一例） |
| R5 | runtime | 微信绑定账户免密码路径 |
| R6 | runtime | 中间件 `enforceSubjectValidity` 的 `deleted` 与 `inactive` 对照 |
| R7 | runtime | `CreateOrGetUser` 冲突扫描 + `findLocalUserForSync` 存活行匹配 |
| R8 | runtime | IAM 终态失败的 fail-closed 语义 |
| R9 | runtime | IAM 清理失败的显式留痕与 `iam_cleanup=pending` |
| R10 | static | 三份文档 + 路由注册表静态核验 |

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
- `docs/evidence/3168/R9-iam-cleanup-failure.txt`
- `docs/evidence/3168/R10-docs-and-route.txt`
- `docs/evidence/3168/evidence.json`
- `docs/evidence/3168/pre-ready-3168.json`

### Workload

- Size: L
- Basis: 10 个产品/测试/脚本/文档文件（新增 1 实现 + 1 测试 + 2 处存量收口 + 1 中间件用例 + 1 路由接线 + 3 份文档 + 1 证据 runner）+ 10 条证据行；API 契约新增（端点 + 6 个错误码）；跨仓依赖 1 个（`external:HiJohns/beaconiam#530`）；无 migration
- Confidence: medium（`external:HiJohns/beaconiam#530` 决定端到端「重新注册成功」，本单只覆盖 tuneloop 侧前置）

## Input Truth & Tool Preflight

- **Source of truth**：IAM 是账户权威（`status` / `wx_user_bindings` / `token_version`），本地 `users` 是其缓存镜像。
  本单的注销判定只读本地 `orders` / `order_payment_records` / `settlements`（业务侧权威），不新增第二套账户判定。
- **端点口径**：既有端点核对以 `bash scripts/api-endpoint-check.sh --extract`（`TOTAL=484`）为唯一注册表；
  本单**新增**路由尚未注册，故计划内以「路径 + 方法分离」书写（注册由 B2 在 `/work` 阶段完成，R10 断言其进入注册表）。
  IAM 侧路径属另一仓库（beaconiam `/api/v1/...`），不参与 tuneloop 注册表校验。
- **差异核对**：Issue 正文原先写的 IAM 删除路径缺少 beaconiam 的 `/api/v1` 前缀，且形如「方法 + 路径」会被 tuneloop
  注册表校验命中（跨仓路径不在该注册表内）。已按跨仓引用形式修正为 `DELETE` + `/api/v1/users/:id`（方法/路径分离），
  避免 plan-lint 把另一仓库的端点判成 `UNKNOWN`。
- **损坏输入拒绝规则**：`confirm_text` 非逐字匹配、`password` 非空但 IAM 返回 401 → 明确 4xx；
  `ResolveUserOpenid` 传输失败 → 502/50000（**不得**降级成「无绑定」再放行免密码分支，也不得当成「有绑定」）。
- **工具预检**：`scripts/verify-3168.sh` 只跑定向 `-run` 用例 + `go test ./... -run '^$'` 编译冒烟；
  重命令经 `scripts/heavy-run.sh`；盲区 = 假 IAM 不模拟 beaconiam 的 namespace/relation 语义，故 R7 只断言
  「已删账户不被复用 / 软删行不被同步命中」，端到端「重新注册成功」归 `HiJohns/beaconiam#530`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 注销语义 = 立即生效、不可恢复（本地软删 + IAM 终态 + 微信解绑），不提供冷静期/恢复入口 | Architect + Owner | 本计划接受即锁定 | 若要「可恢复」需先定保留期与恢复入口（与「微信解绑」矛盾），另立 Issue；本单不实现 |
| D2 「有登录凭据」的判定（`target_semantics`） = 该账户**存在微信绑定**时免密码（微信身份即凭据），无微信绑定时**必须**提供密码。依据：beaconiam 对微信自动注册账户写入的是不可知的随机密码哈希，服务端无法判定「用户知道密码」；绑定状态可由 `ResolveUserOpenid` 权威读取。`has_credential` 审计字段 = 本次是否真的校验过密码 | Architect | 本计划接受即锁定 | 若 Owner 要求「无密码一律拒绝」，微信用户将永久无法自助注销 → 需先做微信身份二次校验通道（另立）；本单按 D2 执行 |
| D3 执行顺序固定为「只读校验（订单 → 账单 → 确认文本 → 密码）→ IAM 终态 → 本地事务 → IAM 清理」，任一前置失败零写入 | Architect | 本计划接受即锁定 | 顺序变动会让 40921/40922 与 40923 的期望值互相覆盖，Evidence Contract 与 S2 前端分支同时失效 |
| D4 员工上下文禁止走本端点（403/40303），员工注销仍走既有 `user_staff.go` 批量删除 | Architect | 本计划接受即锁定 | 若允许员工自助注销，会把商户/网点管理账号连同组织关系一并删除（不可逆），超出 S1 范围 |
| D5 `reserved` 计入进行中订单（与正文 11 状态集一致）；终态 `completed`/`cancelled`/`expired`/`transferred` 不阻塞 | Architect | 本计划接受即锁定 | 若把 `reserved` 排除，未支付的占位订单会让「下单即可注销」变成刷号通道 |
| D6 核身批次复用既有 `rejected` 语义（`reject_reason='账号已注销'`），**不新增枚举**；`approved` 行保持原样 | Architect | 本计划接受即锁定 | 新增枚举需要状态机与前端映射同步改动（前端不属本单）→ 会扩成跨端 Issue |
| D7 审计与本地软删**同一事务**；IAM 清理失败的审计为**事务后**独立写入（不随事务回滚） | Architect | 本计划接受即锁定 | 若审计在事务外且失败被忽略，注销可无留痕完成 → 与「不静默」红线冲突 |
| D8 请求体字段**不设** `binding:"required"`，缺失由业务分支返回 40002 与契约文案（含 CJK）；绑定解析失败仍走 `bindmsg.Message`（`backend/bindmsg` 为唯一出口） | Architect | 本计划接受即锁定 | 用 `binding:"required"` 需在 `bindmsg` 全局称呼表登记 `confirm_text` 并触发称呼表计数断言，属另一 Issue（#3028/#3030 面） |
| D9 端到端「同手机/邮箱/用户名重新注册成功」归 `external:HiJohns/beaconiam#530`；本单只交付 tuneloop 侧「不再复用已删账户」并给出 R7 断言 | Architect | 本计划接受即锁定 | 若把端到端塞进本单验收，`/work` 无 beaconiam 侧能力 → 永久阻塞；应在 #530 合入后由 Owner 回评 |
| D10 `users.status='deleted'` 作为本地终态值（列 `varchar(20)` 无 CHECK 约束），与 IAM `status` 同词 | Architect | 本计划接受即锁定 | 自造新值会让 `user_staff.go:2388` 的 `deleted` 跳过逻辑失效，造成已删账户重新出现在冲突列表 |

## Out of Scope

- 前端入口与二次确认页（S2；本单只冻结 API）。
- 物理删除、数据保留期、历史订单/乐器的归属迁移。
- 员工侧批量删除口径（`user_staff.go:2422` `BatchDeleteUsers` 不改）。
- 短信/邮件验证码二次确认通道（`services.GetSMSGateway()` 当前恒为空串，见 `backend/services/iam.go:814-818`）。
- beaconiam 侧 `CreateUser` 唯一性收口（`external:HiJohns/beaconiam#530`）。
- IAM 多账户列表过滤（微信登录「切换身份」列表）口径变更——本单用「解绑」规避，不改 IAM 查询语义。
- 任何预生产/生产的写操作或数据修复（需 Owner 授权，另行执行）。

## Dependencies

- none

> 跨仓外部依赖（**不阻塞**本单实现与本地断言）：HiJohns/beaconiam 的 `CreateUser` 唯一性收口单，
> 该单决定端到端「同手机/邮箱/用户名重新注册成功」；tuneloop 侧前置语义由 R7 断言。口径见 Decision Lock D9。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3168 --summary-file tmp/pre-ready-3168-summary.md --changed-files tmp/pre-ready-3168-changed.txt --evidence-file docs/evidence/3168/evidence.json --report docs/evidence/3168/pre-ready-3168.json`
- 受影响命令（P4）：`bash scripts/verify-3168.sh r1` 至 `r10`（本单十条合同行）。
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
| `docs/evidence/3168/R9-iam-cleanup-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3168/R10-docs-and-route.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

- 每份产物首行由 `verify_lib_provenance 3168` 生成；`docs/evidence/3168/evidence.json` 的 `build` 与首行逐字一致。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 产物末行统一 `RESULT: PASS`（`verify_lib_finish` 对账失败时写 `RESULT: FAIL` 并 exit 1）。

## 既有断言影响

- **不翻转任何既有断言**：`scanUserConflicts` 的既有集成用例（`backend/handlers/merchant_member_3149_test.go:118`、`merchant_member_3136_test.go`）夹具账户均为 `status=active`，本单的「跳过 inactive/deleted」不改变其结论。
- `backend/middleware/iam_subject_test.go` 只**新增**一个 `status=deleted` 用例，既有 `inactive` / `token_version` / `not found` 三个用例期望值不变。
- `IAMProxyHandler.SyncUsers` 的既有行为（#2114 跳过非 active IAM 用户、#2767 租户派生）不被改动；本单只把本地行匹配改为「存活行」，既有用例夹具不涉及软删行。
- 新增错误码 `40921` / `40922` / `40923` 与 `40303`（员工拒绝）在仓库内无既有占用；`40002` 沿用既有语义。

*Model: deepseek/deepseek-flash*

