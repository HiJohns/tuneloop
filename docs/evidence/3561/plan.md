## Accepted Plan (Rev 1)

Issue: #3561 — [Feature][UX] 证件照删除规则：在租禁止删除；按认证状态给确认文案；删除即撤回审核申请/重置认证
Checks-Index: v1

Tags: code:go, code:js, frontend-ux, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,enhancement,size:M" --files "backend/handlers/user_onboarding.go,backend/handlers/user_staff.go,backend/handlers/user_management.go,backend/handlers/id_photo_delete_guard.go,backend/handlers/id_photo_delete_3561_test.go,frontend-mobile/src/components/IdPhotoUploader.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/utils/idPhotoDeleteRule.js,frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx,scripts/verify-3561.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/id-photos.md,docs/spec/features.md,docs/evidence/3561/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `enhancement` / `size:M`（流程/规模标签，非任务特征，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 Go 测试证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md`（§2.25 删除确认文案 + 编辑资料删除规则）、`docs/spec/api/api.md`（删除端点/用户资料保存的租中拦截与撤回语义、`GET /api/users/me` 字段）、`docs/spec/features.md`（实名与证件审核段）与用例 `docs/cases/id-photos.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `19fe25097`）

| # | 事实 | 证据（可复现位置） |
|---|---|---|
| 1 | 移动端 `IdPhotoUploader.handleRemove` 对所有槽位统一确认文案「删除后需重新上传并重新审核，确定删除该证件照？」；无租中拦截文案、无按认证状态区分文案 | `frontend-mobile/src/components/IdPhotoUploader.jsx:261-318` |
| 2 | `EditProfile` 已从 `GET /api/users/me` 持有 `faceVerified` / `idPhotoOtherVerified` / `idVerifyStatus` / `idPhotoOtherStatus`，但未传给 `IdPhotoUploader`；`GET /api/users/me` 不返回任何「未归还/在租」字段 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:29-46,90-141,369-397`；`backend/handlers/user_staff.go:1960-2010` |
| 3 | 用户删除端点 `DELETE /api/user/id-photo?side=front|back|other` 与管理员删除端点 `DELETE /api/admin/user-management/:id/id-photo?side=...` 均无在租/未归还校验；用户删除当前在加载用户后即先删除物理文件，再做 DB 更新 | `backend/handlers/user_onboarding.go:339-444,617-730` |
| 4 | 身份证正/反删除已在有旧值时调用 `invalidatePrimaryIdentity`（重置 `face_verified=false`/`face_verify_method=nil`/`face_verified_at=nil`，拒绝非 `second_doc` 的 pending 人脸批次，写审计并发通知），随后 `requeueIdentityReview`；删除单面后双面不齐故不新建 `identity` 批次 | `backend/handlers/user_onboarding.go:400-425`；`backend/handlers/identity_lifecycle.go:58-113`；`backend/handlers/identity_requeue.go:32-88` |
| 5 | 删除第二证件（`side=other`）清照片/类型/介绍信/认证态并拒绝 pending `second_doc` 批次的更新**在事务之外**，且拒绝失败仅 `log.Printf` 后仍返回 200；删除用户更新与拒绝批次不在同一事务 | `backend/handlers/user_onboarding.go:397-438`；admin 版 `:677-720` |
| 6 | `PUT /api/users/me` 与 `PUT /api/admin/user-management/:id` 可通过清空 `id_photo_front`/`id_photo_back`（`next==""`）绕过删除端点，当前同样无在租校验 | `backend/handlers/user_staff.go:2315-2385`；`backend/handlers/user_management.go:173-250` |
| 7 | `CheckIdentityForOrder` 以 `face_verified=false` 或 front/back 任一缺失返回 `40310`；删除已认证主证件后 `face_verified=false` 且单面缺失即阻断下单 | `backend/handlers/identity_gate.go:44-98` |
| 8 | 既有 `#3160` page-smoke 仅断言「调用 confirm / 取消零 DELETE / 失败保留 / 成功清除」，不断言具体确认文案；`scripts/verify-3160.sh:278` 静态 grep ui.md 旧文案（历史 runner，需在 ui.md 保留追溯行） | `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx:266-520`；`scripts/verify-3160.sh:270-285` |
| 9 | `IdPhotoUploader` 其他调用方：注册/资料完善 `defer`+session 上传；Checkout 担保人槽（`side=front/back` 走用户端点、`uploadPath="/upload"` 担保合同仅清本地）；`GET /api/users/me` 已有 `id_verify_status`/`id_photo_other_status`/`face_verified` 等状态字段 | `frontend-mobile/src/pages/Register.jsx:243-255`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:353-368`；`frontend-mobile/src/pages/Checkout.jsx:614-622`；`docs/spec/api/api.md:810-824` |
| 10 | 既有相关定向测试：`#3517`（删除失效/审计/通知/pending 拒绝）、`#3166`（删除不新建 identity 批次）、`#3160`（上传/删除渲染契约）、`#3518`（第二证件重提）均无订单 seed，不触发新租中守卫 | `backend/handlers/id_photo_reset_3517_test.go`；`backend/handlers/identity_requeue_3166_test.go`；`backend/handlers/user_id_photos_test.go`；`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx` |

## 变更设计（实现前锁定）

### D1 后端：未归还/在租守卫（唯一谓词，`backend/handlers/id_photo_delete_guard.go` 新增）

- 常量/状态集**唯一实现**（所有删除/清空入口 + `GET /api/users/me` 复用）：
  - `unreturnedRentalOrderStatuses = []string{models.OrderStatusInLease, models.OrderStatusReturning, models.OrderStatusExpired}`
  - 语义：`in_lease`（在租）、`expired`（逾期未归还）、`returning`（已发起归还但尚未验收，乐器仍未归还）。
  - 明确**不包含**：`reserved`/`paid`/`pending_shipment`/`in_transit`/`shipped`（尚未签收起租）、`returned`（已归还）、`completed`/`cancelled`/`deposit_refunding`/`damage_appealing`/`pending_damage_response`/`transferred`（归还/验收后的结算、定损、申诉、退款、过户或终态；乐器已不在用户手中）。
- `userHasUnreturnedRental(db *gorm.DB, userID string) (bool, error)`：`orders WHERE user_id = ? AND status IN ?` 计数/Exists；查询错误必须返回 error（调用方 fail-closed，不静默当作无在租）。
- 统一拒绝响应：HTTP `409` + `{ "code": 40900, "message": "您有乐器未归还，不允许删除" }`，且**必须先于任何物理文件删除、DB 更新、审计、通知**。
- 覆盖入口（均复用同一谓词/文案）：
  1. `DELETE /api/user/id-photo`（`side=front|back|other`）
  2. `DELETE /api/admin/user-management/:id/id-photo`（`side=front|back|other`，管理员路径防绕过）
  3. `PUT /api/users/me`：当请求把已有 `id_photo_front` 或 `id_photo_back` 清空（`next==""` 且 `cur!=""`）时拒绝 409/40900；替换为新图（`next!=""`）不拦截；在调用 IAM `UpdateUser` 与本地写入之前判定，零副作用。
  4. `PUT /api/admin/user-management/:id`：同样对「清空已有 front/back」拦截，替换不拦截。
- `GET /api/users/me` 响应新增布尔字段 `has_unreturned_rental`（复用 `userHasUnreturnedRental`；查询失败 `log.Printf` 并返回 `false`，不阻断资料读取；类型/字段为向后兼容增量）。
- 删除流程顺序修正（`DeleteIdPhoto`/`AdminDeleteIdPhoto`）：先加载用户/校验 side → 租中守卫（fail-closed）→ DB 事务（清列/失效/拒绝 pending/审计）→ 成功后再 best-effort 删除物理文件并标记 unreferenced（`storage.Delete`/`MarkUnreferenced` 失败仅记录日志，不回滚已提交 DB）。禁止先删文件后校验。

### D2 后端：删除即撤回申请/重置认证（补齐事务与错误处理）

- 身份证正面/反面删除（`DeleteIdPhoto` 与 `AdminDeleteIdPhoto` 的 `front|back`）：
  - 事务内清空该侧列；若旧值非空（`primaryDeleted`）调用既有 `invalidatePrimaryIdentity(tx, userID, tenantID, side, "deleted", oldFaceVerified)`：置 `face_verified=false`、`face_verify_method=NULL`、`face_verified_at=NULL`，将 `kind IS DISTINCT FROM 'second_doc'` 的 pending 批次（`registration` / `identity` / 存量空 kind）置 `rejected`（reason=`证件已变更，请重新采集`，与既有 #3517 一致），写 `identity_invalidated` 审计；`second_doc` pending 保留。随后 `requeueIdentityReview(tx, userID)`（删除单面后双面不齐 → 不新建 `identity` 批次）。
  - 即：verified 删除单面 → 认证重置且 `CheckIdentityForOrder` 返回 `40310`；未认证/上传/待审删除单面 → pending `registration`/`identity` 申请全部作废（审核队列只查 `status=pending`，不再残留）；取消/失败均零副作用。
- 第二证件 `side=other` 删除：
  - **同一事务**内：清空 `id_photo_other`/`id_photo_other_type`/`intro_letter_url`、`id_photo_other_verified=false`；将 `kind=second_doc AND status=pending` 批次置 `rejected`（reason 保持 `second document deleted`）。任一步失败返回 500 并回滚（不再事务外 `log.Printf` 后返回 200）；成功后（旧值非空时）发 `notifySecondDocInvalidated`。`face_verified` 不变。
  - `GET /api/users/me` 的 `id_photo_other_status` 随之转 `none`（`deriveSecondDocStatusAndReason` 既有逻辑）。
- 通知/审计/状态派生沿用现有实现，不新增模型/迁移/端点。

### D3 前端：按状态文案 + 租中拦截（`frontend-mobile/src/utils/idPhotoDeleteRule.js` 新增 + `IdPhotoUploader.jsx`）

- 纯函数 `resolveIdPhotoDeleteAction(side, context)`（无 React/Taro 依赖，可单测/被组件复用）：
  - 入参 `context = { faceVerified, idVerifyStatus, otherApproved, idPhotoOtherStatus, hasUnreturnedRental }`（缺省容错为 `false`/空串）。
  - `context.hasUnreturnedRental === true` → `{ type: 'blocked', message: '您有乐器未归还，不允许删除' }`。
  - `side ∈ {front, back}`：`verified = faceVerified === true || idVerifyStatus === 'verified'`；
    - `verified` → `{ type: 'confirm', message: '删除后您将无法租赁乐器，确认吧？' }`
    - 否则 → `{ type: 'confirm', message: '删除后您提交的身份证认证申请将自动作废，是否确认？' }`
  - `side === 'other'`：`approved = otherApproved === true || idPhotoOtherStatus === 'approved'`；
    - `approved` → `{ type: 'confirm', message: '删除后您将无法租赁乐器，确认吧？' }`
    - 否则（pending / rejected / unverified 等非 approved）→ `{ type: 'confirm', message: '删除后您提交的第二证件认证申请将自动作废，是否确认？' }`
- `IdPhotoUploader` 新增可选 prop `deleteContext`：
  - 传入时：点击 `✕` 先调用 `resolveIdPhotoDeleteAction(side, deleteContext)`；`blocked` 直接用既有反馈通道提示（H5 `dialog.alert` / weapp `dialog.toast`，文案 `t(message)`），**不弹 confirm、不发 `DELETE`、不改本地状态**；`confirm` 用 `dialog.confirm(t(message))`，取消零副作用。
  - 未传 `deleteContext`（注册/资料完善 defer、Checkout 担保人/担保合同等既有调用方）保持既有确认文案与流程（Out of Scope；`uploadPath` 自定义槽本地清除逻辑不变）。
  - 确认后请求/响应处理保持既有：`DELETE /api/user/id-photo?side=...`；非 2xx 或 `code !== 20000` 用 `resolveUploadFailureMessage` 显示服务端中文 message（含新 409/40900「您有乐器未归还，不允许删除」）且本地预览/`onChange`/`onClear`/上传态不变；仅成功才清空并 `reportUploadState('done')`。后端守卫兜住前端状态过期（`has_unreturned_rental` 陈旧）的场景。
- `EditProfile.jsx`：
  - 新增 state `hasUnreturnedRental`，在 `fetchUser` 与 `refreshIdVerifyState` 从 `result.data.has_unreturned_rental === true` 同步（缺省 false）。
  - 向 front/back/other 三个 `IdPhotoUploader` 传 `deleteContext={{ faceVerified, idVerifyStatus, otherApproved: idPhotoOtherVerified || idPhotoOtherStatus === 'approved', idPhotoOtherStatus, hasUnreturnedRental }}`。
  - 删除成功后的既有 `onChange`/`handlePhotoChange` + `refreshIdVerifyState` 刷新 `/api/users/me`：同步更新 `face_verified` / `id_verify_status` / `id_photo_other_status` / `has_unreturned_rental`，UI 状态（已认证绿卡/待审提示/第二证件状态）随服务端权威状态即时回退（none/unverified），不覆盖未保存的表单字段。
- 不新增原生 HTML 交互/媒体标签；无 weapp 禁区类；新增用户文案全部经 `t()`。

### D4 测试与证据

- 新增 `backend/handlers/id_photo_delete_3561_test.go`（`testfixtures.SetupTestDB(t)`；夹具 `seed*`/`setup*` + `t.Cleanup`；禁止裸连接/DDL/TRUNCATE；token 以 `#3561 NAME=1` 输出）：
  - `TestIdPhotoDeleteGuard3561`：覆盖三个在租状态 × front/back/other 的用户删除 → 409/40900 且 message 逐字等于「您有乐器未归还，不允许删除」，用户照片/认证态/pending 批次/audit/notification 零变化；管理员删除同样 409/40900；非在租状态（`reserved`/`paid`/`pending_shipment`/`in_transit`/`shipped`/`returned`/`completed`/`cancelled`/`deposit_refunding`/`damage_appealing`/`pending_damage_response`/`transferred`）删除成功；`PUT /api/users/me` 与 `PUT /api/admin/user-management/:id` 清空已有 front/back 被 409/40900 拒绝且零写入、替换仍成功；`GET /api/users/me` 的 `has_unreturned_rental` 在有/无非在租订单下分别为 true/false。
  - `TestIdPhotoDeleteWithdrawsPending3561`：未认证用户同时有 pending `registration`+`identity` 批次，删 front 后两批次均 `rejected`（reason=`证件已变更，请重新采集`）、该用户 pending 总数为 0、`id_verify_status=none`；已验证用户删 front → `face_verified=false`、`face_verify_method`/`face_verified_at` 为空、`CheckIdentityForOrder` 返回 `40310`；第二证件有 pending `second_doc` 且 `id_photo_other_verified=true`，删 other 后照片/类型/介绍信清空、verified=false、pending `second_doc` rejected、无 pending 残留、`face_verified` 不变、`id_photo_other_status=none`（与 `#3517` 既有断言不冲突）。
- 新增 `frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx`（vitest jsdom 真实 `render(`+`fireEvent`+`waitFor`，H5 与 weapp 两种平台分支；stub `fetch`/`Taro.request`）：
  - R3：在租拦截（H5 + weapp）：`/users/me` 返回 `has_unreturned_rental=true` + 有照片；点 `✕` → 无 confirm、零 DELETE、显示「您有乐器未归还，不允许删除」、照片仍在。认证文案矩阵：已认证 front/back、未认证/待审 front/back、第二证件 approved、第二证件 pending 各断言逐字文案；H5/weapp 同文案同行为。
  - R4：取消零副作用（确认后取消 → 零 DELETE、照片仍在、无 onChange/onClear）；删除失败（返回 409/40900 文案或 500）→ 保留预览且不出 `onChange`/`onClear`/上传态；服务端 409 中文文案被展示；删除成功 → EditProfile 调用 `/users/me` 刷新，已验证用户删 front 后已认证绿卡消失/转为未上传态、`id_verify_status` 更新；第二证件待审删除后 pending 文案消失、状态转 none/unverified。
- 新增 `scripts/verify-3561.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3561`，末行 `verify_lib_finish 3561`，行 r1–r6；重命令经 `heavy-run.sh --scope host`（仅包单条命令）；Go 定向测试经 `go-test-guard.sh`；r3/r4 vitest 定向文件（按 `-t` 过滤或整文件）；r5 文档静态断言；r6 构建/lint/既有定向回归。runner 不修改旧 `scripts/verify-3160.sh`。

## Core Update

[Core Update Required] —— 同步核心文档与用例，删除行为与文案/接口契约保持一致。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md`（§2.25 删除/移除确认文案、§2.6.2 编辑资料证件照删除二次确认行） | §2.25 仅一行「删除后需重新上传并重新审核，确定删除该证件照？」（第二证件同文案）；未定义按认证状态/在租状态的文案与拦截 | §2.25 替换为状态分档契约：① 有未归还乐器 → 提示「您有乐器未归还，不允许删除」（不弹确认、不发 DELETE）；② 身份证已认证 / 第二证件已认证 → 确认「删除后您将无法租赁乐器，确认吧？」；③ 身份证非 verified（none/uploaded/pending_review/rejected）→ 确认「删除后您提交的身份证认证申请将自动作废，是否确认？」；④ 第二证件非 approved（pending 等）→ 确认「删除后您提交的第二证件认证申请将自动作废，是否确认？」；并保留历史 #3160 文案追溯行（满足既有历史 runner grep）；§2.6.2 行补充「删除成功后刷新 `/api/users/me` 同步认证/审核状态（撤回申请/reset），删除失败保留预览」 | 文案单一 owner 在 ui.md，消除组件统一文案与状态不符 |
| `docs/spec/api/api.md`（证件上传/删除副作用段 `:679`、`POST /api/user/id-photo` 段 `:5674-5686`、§2.4.1 `GET /api/users/me` 字段表） | 未定义在租禁止删除、清空绕过拦截、`has_unreturned_rental` 字段；第二证件删除拒绝 pending 未说明同事务 | 新增条款：未归还订单状态集 `in_lease`/`returning`/`expired`；`DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`/`PUT /api/admin/user-management/:id` 清空已有 front/back 均在该状态集下返回 HTTP 409 + code 40900 + message「您有乐器未归还，不允许删除」且零写入/零文件删除；front/back 删除拒绝 pending `registration`/`identity`（非 `second_doc`）并重置 `face_verified`/method/at；`side=other` 删除在同一事务清列/重置 `id_photo_other_verified=false` 并拒绝 pending `second_doc`（失败回滚显式 5xx）；`GET /api/users/me` 新增 `has_unreturned_rental` bool（同一状态集派生） | 外部 API 唯一权威，前后端字段与错误码契约可判定 |
| `docs/cases/id-photos.md`（「删除规则（#3160）」`:302`、第二证件独立复审 `:478`、编辑资料 seq 4 状态消费） | 只写统一确认文案与失败保留预览，未写按状态文案/在租拦截/申请撤回/状态刷新 | 把删除规则改为 #3561 分档细则（在租拦截、认证/申请中文案、取消/失败/成功语义、成功刷新 `/users/me` 同步 none/unverified 与撤回 pending）；第二证件独立复审补「pending `second_doc` 同事务作废并重置 `id_photo_other_verified=false`，不残留队列行」；在租状态集与 D1 逐字一致 | 用例覆盖 Owner 复测路径与 #3560 引用的撤回口径 |
| `docs/spec/features.md`（「实名核身与证件审核」`:18`） | 只写替换/删除重置认证与 pending 撤回，未写「有乐器在租禁止删除」及按状态文案 | 该段追加：存在未归还租赁订单（`in_lease`/`returning`/`expired`）时禁止删除身份证照片/第二证件照（后端 409/40900「您有乐器未归还，不允许删除」+ 前端提示）；删除确认按已认证/未认证分档（已认证：无法租赁；未认证/申请中：申请作废）；删除即撤回 pending 审核申请并重置认证态（第二证件不影响 `face_verified`） | 核心功能摘要与用例/接口/UI 同步 |

## 被翻转的既有断言

- 组件旧确认文案「删除后需重新上传并重新审核，确定删除该证件照？」不再用于编辑资料（`EditProfile` 传 `deleteContext` 的新分档文案）；但**不删除** `IdPhotoUploader` 旧默认分支文案（无 `deleteContext` 的注册/Checkout 调用方保持旧行为）。
- 既有 page-smoke（`id-photo-flow-3160.test.jsx` R4/R5/R6、`id-photo-upload-3007.test.jsx`、`id-photo-face-cta-3531.test.jsx`）不断言具体确认文案，全部保持通过；不改其断言/token。
- `scripts/verify-3160.sh:278` 历史静态检查 grep `ui.md` 旧文案：在 `docs/spec/ui/ui.md` §2.25 保留一行「历史 #3160 文案（已由 #3561 分档替换）：…」以满足历史 runner；不修改 `scripts/verify-3160.sh`。
- `backend/handlers/id_photo_reset_3517_test.go` / `identity_requeue_3166_test.go` / `user_id_photos_test.go` 的既有断言全部保持（无订单 seed，不触发 D1 守卫；`side=other` 删除仍置 rejected/清列/不动 face_verified）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 在租/未归还拦截删除与清空绕过；`GET /api/users/me` 暴露 `has_unreturned_rental` | `backend/handlers/id_photo_delete_guard.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_management.go`、`backend/handlers/id_photo_delete_3561_test.go` | `DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`、`GET /api/users/me`；`bash scripts/verify-3561.sh r1`（Go handler 定向测试 `TestIdPhotoDeleteGuard3561`） | 用户订单处于 `in_lease`/`returning`/`expired` vs 12 个非在租状态；DELETE front/back/other；PUT 清空/替换 | linux Go handler + 真实测试库 | 在租状态 DELETE（用户/管理员）返回 HTTP 409 + code 40900 + message 逐字「您有乐器未归还，不允许删除」，DB/文件引用/审计/通知零变化；非在租状态删除 200；PUT 清空已有 front/back 409 且零写入、替换 200；`GET /api/users/me` `has_unreturned_rental` true/false 正确 | `bash scripts/verify-3561.sh r1` → `docs/evidence/3561/R1-rental-guard.txt` |
| R2 删除即撤回 pending 申请/重置认证（身份证单面撤回、已验证重置、第二证件同事务作废） | `backend/handlers/user_onboarding.go`、`backend/handlers/id_photo_delete_3561_test.go` | `DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`；`bash scripts/verify-3561.sh r2`（Go handler 定向测试 `TestIdPhotoDeleteWithdrawsPending3561`） | 未认证用户有 pending `registration`+`identity`；已验证用户删 front；第二证件有 pending `second_doc` 且已认证 | linux Go handler + 真实测试库 | 删 front 后 pending `registration`/`identity` 均 rejected（reason=`证件已变更，请重新采集`）、该用户 pending 数 0、`id_verify_status=none`；已验证删 front 后 `face_verified=false`/method/at nil、`CheckIdentityForOrder` 返回 `40310`；删 other 后照片/类型/介绍信清空、`id_photo_other_verified=false`、pending `second_doc` rejected、pending 残留 0、`face_verified` 保持、`id_photo_other_status=none` | `bash scripts/verify-3561.sh r2` → `docs/evidence/3561/R2-withdraw-reset.txt` |
| R3 移动端 H5+weapp 删除确认文案分档 + 在租拦截提示（不发 confirm/DELETE、保留预览） | `frontend-mobile/src/utils/idPhotoDeleteRule.js`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx` | `bash scripts/verify-3561.sh r3`（vitest jsdom 真实 `render(` + `fireEvent`，覆盖 H5/weapp） | `/users/me` 返回 `has_unreturned_rental=true/false` 与认证/第二证件状态组合；点击 `✕` | H5 + weapp（vitest jsdom render） | 在租点击 `✕` 无 confirm、零 DELETE、提示「您有乐器未归还，不允许删除」、照片仍在（H5 与 weapp）；已认证 front/back 与 second_doc approved 确认文案「删除后您将无法租赁乐器，确认吧？」；未认证 front/back 文案「删除后您提交的身份证认证申请将自动作废，是否确认？」；second_doc 非 approved 文案「删除后您提交的第二证件认证申请将自动作废，是否确认？」；H5/weapp 文案一致 | `bash scripts/verify-3561.sh r3` → `docs/evidence/3561/R3-delete-copy-block.txt` |
| R4 删除取消/失败零副作用、后端 409 文案展示、成功刷新 `/users/me` 同步认证/审核状态 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx` | `bash scripts/verify-3561.sh r4`（vitest jsdom 真实 `render(` + `fireEvent`，覆盖 H5/weapp） | 取消确认；DELETE 返回 409/40900 或 500；DELETE 200 后 `/users/me` 返回 `face_verified=false`/`id_verify_status=none`/`id_photo_other_status=none` | H5 + weapp（vitest jsdom render） | 取消零 DELETE/零 onChange/照片保留；失败保留预览、不调用 onChange/onClear/上传态、显示服务端「您有乐器未归还，不允许删除」或中文原因；成功后重新请求 `/users/me`，已认证绿卡消失/状态回退、第二证件 pending 提示消失 | `bash scripts/verify-3561.sh r4` → `docs/evidence/3561/R4-delete-outcome-sync.txt` |
| R5 核心/用例文档同步（ui/api/cases/features 新文案、字段、状态集与撤回口径） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/id-photos.md`、`docs/spec/features.md`、`scripts/verify-3561.sh` | `bash scripts/verify-3561.sh r5`（文档静态断言） | fix commit 后干净工作树 | docs（Markdown 静态断言） | ui.md 含四种分档文案与 `has_unreturned_rental`/旧文案追溯行；api.md 含在租状态集 `in_lease`/`returning`/`expired`、409/40900 文案、`has_unreturned_rental`、单面撤回与 `second_doc` 同事务作废；cases 与 features 含 #3561 删除规则关键词 | `bash scripts/verify-3561.sh r5` → `docs/evidence/3561/R5-docs.txt` |
| R6 构建/lint/既有定向回归（Go 定向测试与编译、移动端 ESLint、H5/weapp 构建 + 原生 HTML 探针、既有证件照 page-smoke） | `backend/handlers/id_photo_delete_guard.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_management.go`、`frontend-mobile/src/utils/idPhotoDeleteRule.js`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx`、`scripts/verify-3561.sh` | `bash scripts/verify-3561.sh r6` | fix commit 后干净工作树（Node 22 + Go + Taro build） | backend + mobile 构建与定向回归 | `cd backend && go build ./...` exit 0；定向 Go 测试（新测试 + #3517/#3166/#2305/#3518 相关）exit 0；变更前端文件 ESLint `no-undef=0` 且 exit 0；`npm run build:h5` exit 0；`npm run build:weapp` exit 0 且 `dist-weapp/**/*.wxml`（排除 base.wxml）原生 HTML 标签命中 0；既有 page-smoke（`id-photo-flow-3160`、`id-photo-upload-3007`、`id-photo-face-cta-3531`、`second-doc-resubmit-3518`）通过 | `bash scripts/verify-3561.sh r6` → `docs/evidence/3561/R6-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 每状态独立用户（`in_lease`/`returning`/`expired` 各一 + 12 个非在租状态各一），三张证件照非空、`face_verified=true`、`id_photo_other_verified=true`；DELETE 用户/管理员各跑 front/back/other；PUT 清空/替换 front；`GET /api/users/me` | `bash scripts/verify-3561.sh r1`（Go handler `TestIdPhotoDeleteGuard3561`，真实 testfixtures PostgreSQL） | `docs/evidence/3561/R1-rental-guard.txt`（文本：provenance + token + RESULT） | `R1_RENTAL_HTTP=409`；`R1_RENTAL_CODE=40900`；`R1_RENTAL_MSG=1`；`R1_RENTAL_ZERO_CHANGE=1`；`R1_RENTAL_SIDES=3`；`R1_ADMIN_RENTAL_BLOCKED=1`；`R1_NON_RENTAL_ALLOWED=1`；`R1_PUT_CLEAR_BLOCKED=1`；`R1_PUT_REPLACE_ALLOWED=1`；`R1_ME_FLAG_TRUE=1`；`R1_ME_FLAG_FALSE=1`；`R1_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 去掉守卫 → 删除返回 200/`R1_RENTAL_HTTP` 非 409；文件/DB 被改 → `R1_RENTAL_ZERO_CHANGE=0`；漏 admin 或 PUT 清空 → 对应 token 0；把非在租状态（如 `completed`/`shipped`）误拦 → `R1_NON_RENTAL_ALLOWED=0`；`GET /api/users/me` 不返回/算错 `has_unreturned_rental` → `R1_ME_FLAG_*` 失败 |
| R2 | 未认证用户 front/back 非空 + pending `registration` 与 `identity` 批次；已验证用户 + pending 批次；`side=other` 用户有 other 照片/类型/介绍信、`id_photo_other_verified=true`、pending `second_doc`；`face_verified=true` | `bash scripts/verify-3561.sh r2`（Go handler `TestIdPhotoDeleteWithdrawsPending3561`） | `docs/evidence/3561/R2-withdraw-reset.txt` | `R2_WITHDRAW_REGISTRATION=1`；`R2_WITHDRAW_IDENTITY=1`；`R2_PENDING_ZERO=1`；`R2_DERIVED_NONE=1`；`R2_VERIFIED_RESET=1`；`R2_ORDER_GATE_40310=1`；`R2_SECOND_DOC_CLEARED=1`；`R2_SECOND_DOC_PENDING_REJECTED=1`；`R2_SECOND_DOC_FACE_KEPT=1`；`R2_SECOND_DOC_STATUS_NONE=1`；`R2_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 只清照片不拒 pending → `R2_WITHDRAW_*`/`R2_PENDING_ZERO=0`；没重置 face_verified/method/at 或下单门禁仍放行 → `R2_VERIFIED_RESET=0`/`R2_ORDER_GATE_40310=0`；second_doc 只改状态不拒 pending → `R2_SECOND_DOC_PENDING_REJECTED=0`；误改 `face_verified` → `R2_SECOND_DOC_FACE_KEPT=0` |
| R3 | vitest jsdom；`EditProfile`/`IdPhotoUploader` 真实 render；`/users/me` 六组 fixture（在租 true；verified front/back；unverified/pending_review front/back；other approved；other pending；H5+weapp 切换）；stub fetch/Taro.request 断言零 DELETE | `bash scripts/verify-3561.sh r3`（vitest 真实 `render(`+`fireEvent`；`id-photo-delete-3561.test.jsx`） | `docs/evidence/3561/R3-delete-copy-block.txt` | `R3_RENTAL_BLOCK_H5=1`；`R3_RENTAL_BLOCK_WEAPP=1`；`R3_RENTAL_NO_CONFIRM=1`；`R3_RENTAL_NO_DELETE=1`；`R3_RENTAL_MSG_EXACT=1`；`R3_VERIFIED_COPY=1`；`R3_UNVERIFIED_COPY=1`；`R3_OTHER_APPROVED_COPY=1`；`R3_OTHER_PENDING_COPY=1`；`R3_WEAPP_COPY_PARITY=1`；`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | 仍在租弹确认/发 DELETE → `R3_RENTAL_NO_CONFIRM=0`/`R3_RENTAL_NO_DELETE=0`；文案缺字或回退旧统一文案 → 对应 `*_COPY=0`；weapp 分支不提示或文案不同 → `R3_RENTAL_BLOCK_WEAPP=0`/`R3_WEAPP_COPY_PARITY=0`；渲染抛错/测试失败 → `R3_VITEST_EXIT` 非 0 |
| R4 | vitest jsdom；编辑资料有 front 照片 + `face_verified=true`；点击 `✕` 后分别：取消、DELETE 409/40900 文案、DELETE 500、DELETE 200 后 `/users/me` 返回 `id_photo_front=''`+`face_verified=false`+`id_verify_status=none`；第二证件 pending 删除后返回 `id_photo_other=''`+`id_photo_other_status=none`；H5+weapp | `bash scripts/verify-3561.sh r4`（vitest 真实 `render(`+`fireEvent`；`id-photo-delete-3561.test.jsx`） | `docs/evidence/3561/R4-delete-outcome-sync.txt` | `R4_CANCEL_NO_DELETE=1`；`R4_CANCEL_PHOTO_KEPT=1`；`R4_FAIL_KEEP_PREVIEW=1`；`R4_FAIL_STATE_UNCHANGED=1`；`R4_BACKEND_409_MSG=1`；`R4_SUCCESS_REFRESH_ME=1`；`R4_VERIFIED_UI_RESET=1`；`R4_SECOND_DOC_UI_RESET=1`；`R4_WEAPP_FAIL_KEEP_PREVIEW=1`；`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | 取消仍发 DELETE → `R4_CANCEL_NO_DELETE=0`；失败清空本地预览 → `R4_FAIL_KEEP_PREVIEW=0`；未展示 409 中文原因 → `R4_BACKEND_409_MSG=0`；成功不刷新 `/users/me` 或 UI 不回退 → `R4_SUCCESS_REFRESH_ME=0`/`R4_VERIFIED_UI_RESET=0`；weapp 失败清空 → `R4_WEAPP_FAIL_KEEP_PREVIEW=0` |
| R5 | 修后仓库四份文档真身 + `scripts/verify-3561.sh r5` grep 断言 | `bash scripts/verify-3561.sh r5` | `docs/evidence/3561/R5-docs.txt` | `R5_DOC_UI=1`；`R5_DOC_API=1`；`R5_DOC_CASES=1`；`R5_DOC_FEATURES=1`；`R5_UI_LEGACY_3160_TRACE=1`；末行 `RESULT: PASS` | 删任一文档新条款 → 对应 token 0；缺 409/40900 文案或 `has_unreturned_rental` 字段 → `R5_DOC_API=0`；缺分档文案或追溯行 → `R5_DOC_UI=0`/`R5_UI_LEGACY_3160_TRACE=0`；cases/features 未写 #3561 删除规则 → 对应 token 0 |
| R6 | fix commit 后干净工作树；Node 22、Go 模块/依赖；定向集合（新 Go 测试 + `#3517/#3166/#2305/#3518` 相关；移动端证件照既有 page-smoke 4 文件 + 新文件，ESLint，`build:h5`/`build:weapp` 原生 HTML 探针） | `bash scripts/verify-3561.sh r6` | `docs/evidence/3561/R6-regression-build-lint.txt` | `R6_GO_BUILD_EXIT=0`；`R6_GO_TESTS_EXIT=0`；`R6_ESLINT_UNDEF=0`；`R6_ESLINT_EXIT=0`；`R6_H5_BUILD_EXIT=0`；`R6_WEAPP_BUILD_EXIT=0`；`R6_WEAPP_RAW_HTML_COUNT=0`；`R6_EXISTING_MOBILE_TESTS_EXIT=0`；末行 `RESULT: PASS` | Go 编译/定向测试失败 → 对应 `*_EXIT` 非 0；ESLint no-undef >0 → `R6_ESLINT_UNDEF` 非 0；H5/weapp 构建失败 → `*_BUILD_EXIT` 非 0；weapp 新增原生 HTML 控件 → `R6_WEAPP_RAW_HTML_COUNT` 非 0；既有回归失败 → `R6_EXISTING_MOBILE_TESTS_EXIT` 非 0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3561`，`dirty` 仅统计 tracked 产品文件、排除 `docs/evidence/3561` 与 `tmp`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3561` 调用 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING/补写 token → 末行 `RESULT: FAIL`。
- **语言**：用户可见中文文案逐字断言——「您有乐器未归还，不允许删除」「删除后您将无法租赁乐器，确认吧？」「删除后您提交的身份证认证申请将自动作废，是否确认？」「删除后您提交的第二证件认证申请将自动作废，是否确认？」；新增文案经 `t()`。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行、全量 `npm run smoke` 输出或 `FULL_SUITE_EXIT=` → pre-ready P20 判红；本单 Go 只跑定向 `-run`，移动端只跑新增/定向 page-smoke 文件，全量门禁由 Gate-Board #2450 批次 gate 承担。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3561.sh r1` | `docs/evidence/3561/R1-rental-guard.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_RENTAL_HTTP=409` `R1_RENTAL_CODE=40900` `R1_RENTAL_MSG=1` `R1_RENTAL_ZERO_CHANGE=1` `R1_RENTAL_SIDES=3` `R1_ADMIN_RENTAL_BLOCKED=1` `R1_NON_RENTAL_ALLOWED=1` `R1_PUT_CLEAR_BLOCKED=1` `R1_PUT_REPLACE_ALLOWED=1` `R1_ME_FLAG_TRUE=1` `R1_ME_FLAG_FALSE=1` `R1_GO_TEST_EXIT=0` | 12 个 token 取上述值 | 去掉守卫 → `R1_RENTAL_HTTP` 非 409；发生副作用 → `R1_RENTAL_ZERO_CHANGE=0`；漏 admin/PUT 清空 → 对应 token 0；误拦非在租状态 → `R1_NON_RENTAL_ALLOWED=0`；me 字段错 → `R1_ME_FLAG_*` 失败 | dev |
| R2 | `bash scripts/verify-3561.sh r2` | `docs/evidence/3561/R2-withdraw-reset.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_WITHDRAW_REGISTRATION=1` `R2_WITHDRAW_IDENTITY=1` `R2_PENDING_ZERO=1` `R2_DERIVED_NONE=1` `R2_VERIFIED_RESET=1` `R2_ORDER_GATE_40310=1` `R2_SECOND_DOC_CLEARED=1` `R2_SECOND_DOC_PENDING_REJECTED=1` `R2_SECOND_DOC_FACE_KEPT=1` `R2_SECOND_DOC_STATUS_NONE=1` `R2_GO_TEST_EXIT=0` | 11 个 token 取上述值 | pending 未拒 → `R2_WITHDRAW_*`/`R2_PENDING_ZERO=0`；认证态未重置/下单门禁放行 → `R2_VERIFIED_RESET=0`/`R2_ORDER_GATE_40310=0`；second_doc 未清/未拒/误改 face → 对应 `*_SECOND_DOC_*` 失败 | dev |
| R3 | `bash scripts/verify-3561.sh r3` | `docs/evidence/3561/R3-delete-copy-block.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；真实 render/fireEvent DOM 断言 `R3_RENTAL_BLOCK_H5=1` `R3_RENTAL_BLOCK_WEAPP=1` `R3_RENTAL_NO_CONFIRM=1` `R3_RENTAL_NO_DELETE=1` `R3_RENTAL_MSG_EXACT=1` `R3_VERIFIED_COPY=1` `R3_UNVERIFIED_COPY=1` `R3_OTHER_APPROVED_COPY=1` `R3_OTHER_PENDING_COPY=1` `R3_WEAPP_COPY_PARITY=1` `R3_VITEST_EXIT=0` | 11 个 token 取上述值 | 在租仍 confirm/DELETE → 对应 token 0；文案错/旧文案 → `*_COPY=0`；weapp 行为/文案不一致 → `R3_RENTAL_BLOCK_WEAPP=0`/`R3_WEAPP_COPY_PARITY=0`；vitest 失败 → `R3_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3561.sh r4` | `docs/evidence/3561/R4-delete-outcome-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；真实 render/fireEvent DOM 断言 `R4_CANCEL_NO_DELETE=1` `R4_CANCEL_PHOTO_KEPT=1` `R4_FAIL_KEEP_PREVIEW=1` `R4_FAIL_STATE_UNCHANGED=1` `R4_BACKEND_409_MSG=1` `R4_SUCCESS_REFRESH_ME=1` `R4_VERIFIED_UI_RESET=1` `R4_SECOND_DOC_UI_RESET=1` `R4_WEAPP_FAIL_KEEP_PREVIEW=1` `R4_VITEST_EXIT=0` | 10 个 token 取上述值 | 取消发请求 → `R4_CANCEL_NO_DELETE=0`；失败清预览/改状态 → `R4_FAIL_KEEP_PREVIEW=0`/`R4_FAIL_STATE_UNCHANGED=0`；409 文案不展示 → `R4_BACKEND_409_MSG=0`；成功不刷新/UI 不回退 → `R4_SUCCESS_REFRESH_ME=0`/`R4_VERIFIED_UI_RESET=0`；weapp 失败清预览 → `R4_WEAPP_FAIL_KEEP_PREVIEW=0` | dev |
| R5 | `bash scripts/verify-3561.sh r5` | `docs/evidence/3561/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_DOC_UI=1` `R5_DOC_API=1` `R5_DOC_CASES=1` `R5_DOC_FEATURES=1` `R5_UI_LEGACY_3160_TRACE=1` | 5 个 token 取上述值 | 缺任一文档条款 → 对应 token 0；缺 409/40900 或 `has_unreturned_rental` → `R5_DOC_API=0`；缺追溯行/新文案 → `R5_UI_LEGACY_3160_TRACE=0`/`R5_DOC_UI=0` | dev |
| R6 | `bash scripts/verify-3561.sh r6` | `docs/evidence/3561/R6-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_GO_BUILD_EXIT=0` `R6_GO_TESTS_EXIT=0` `R6_ESLINT_UNDEF=0` `R6_ESLINT_EXIT=0` `R6_H5_BUILD_EXIT=0` `R6_WEAPP_BUILD_EXIT=0` `R6_WEAPP_RAW_HTML_COUNT=0` `R6_EXISTING_MOBILE_TESTS_EXIT=0` | 8 个 token 取上述值 | 构建/定向测试失败 → `*_EXIT` 非 0；ESLint no-undef → `R6_ESLINT_UNDEF` 非 0；weapp 原生 HTML → `R6_WEAPP_RAW_HTML_COUNT` 非 0；既有回归失败 → `R6_EXISTING_MOBILE_TESTS_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3561/R1-rental-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/R2-withdraw-reset.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/R3-delete-copy-block.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/R4-delete-outcome-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/R6-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3561/pre-ready-3561.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | go-test | Go handler 定向测试（真实 testfixtures PostgreSQL，HTTP 入口） |
| R2 | go-test | Go handler 定向测试（pending 撤回/认证重置/第二证件事务） |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent`（H5 + weapp 文案/拦截） |
| R4 | render | vitest jsdom 真实 `render(` + `fireEvent`（取消/失败/成功刷新） |
| R5 | static | 文档契约 grep 断言 |
| R6 | build | Go build/定向测试 + ESLint + `build:h5`/`build:weapp` + 原生 HTML 探针 + 既有 page-smoke 定向回归 |

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `19fe25097`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Issue 需求与 Owner 口径 | Issue #3561 正文（在租禁止、分档确认文案、删除即撤回/重置、第二证件 pending 撤回、H5/weapp 一致） | `issue-context.sh 3561 --role analyze` |
| 用户删除/管理员删除实现 | `backend/handlers/user_onboarding.go:339-444,617-730`；`backend/handlers/identity_lifecycle.go:58-113`；`backend/handlers/identity_requeue.go:32-88` | 源码阅读；确认无租中守卫、side=other 拒绝 pending 在事务外且吞错、文件删除早于 DB |
| 其他可清空照片入口 | `backend/handlers/user_staff.go:2315-2385`（PUT `/api/users/me`）、`backend/handlers/user_management.go:173-250`（PUT `/api/admin/user-management/:id`） | 源码阅读；确认 `next==""` 清空可绕过删除端点，必须在 IAM 更新/本地写入前拦截 |
| 身份门禁与派生 | `backend/handlers/identity_gate.go:44-98`；`backend/handlers/face_verify_status.go` | 源码阅读；确认删除主证件后 `40310` 与状态派生 |
| 订单状态机与状态集 | `backend/models/models.go:158-172`；`docs/cases/cases.md:931-945`；`docs/cases/lease.md` | 源码/文档阅读；锁定未归还状态集 `in_lease`/`returning`/`expired` 及排除理由 |
| 移动端组件与调用方 | `frontend-mobile/src/components/IdPhotoUploader.jsx:63-342`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:29-46,90-141,369-397`；`Register.jsx` / `ProfileComplete.jsx` / `Checkout.jsx` | 源码阅读；确认仅 EditProfile 传 `deleteContext`，其他调用方默认行为不变 |
| 既有测试/静态检查 | `backend/handlers/user_id_photos_test.go`、`id_photo_reset_3517_test.go`、`identity_requeue_3166_test.go`、`second_doc_3518_test.go`；`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`；`scripts/verify-3160.sh:278` | 读取断言；确认无订单 seed、旧文案仅历史 runner grep ui.md |
| 文档权威 | `docs/spec/ui/ui.md:892,2045`；`docs/spec/api/api.md:679,810-824,5674-5686`；`docs/cases/id-photos.md:58-68,302,471-480`；`docs/spec/features.md:18` | 源码阅读；定位 Core Update 修改点 |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3518.sh`、`scripts/verify-3531.sh`、`scripts/go-test-guard.sh`、`scripts/contract-tokens.sh` | 新 runner 必须 `source scripts/verify-lib.sh`、provenance 首行、`verify_lib_finish 3561` 末行对账；重命令经 `heavy-run.sh --scope host` |
| 夹具契约 | `scripts/check-test-fixtures.sh`、`backend/handlers/testfixtures` | 新 Go 测试必须 `SetupTestDB(t)`，命名 `seed*`/`setup*` + `t.Cleanup`，禁止裸连接/DDL/TRUNCATE |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/main.go:804` | 响应新增 `has_unreturned_rental` bool |
| `PUT /api/users/me` | `backend/main.go:805` | 清空已有 front/back 时新增 409/40900 租中拦截（位于 IAM 更新前）；替换不拦 |
| `POST /api/user/id-photo` | `backend/main.go:819` | 既有上传/替换端点，不改路径/参数；上传/替换不受租中守卫限制 |
| `GET /api/user/id-photos` | `backend/main.go:820` | 既有查询端点，不改 |
| `DELETE /api/user/id-photo` | `backend/main.go:821` | 新增租中守卫（front/back/other）、撤 pending、事务化清列/失效 |
| `POST /api/admin/user-management/:id/id-photo` | `backend/main.go:509` | 既有管理员上传，不改 |
| `DELETE /api/admin/user-management/:id/id-photo` | `backend/main.go:510` | 新增同一租中守卫与事务化撤回/重置（与用户端点一致） |
| `PUT /api/admin/user-management/:id` | `backend/main.go:505` | 清空已有 front/back 时新增 409/40900 拦截；替换不拦 |

**差异核对与损坏输入拒绝**

- 状态集一致性：D1 的 `in_lease`/`returning`/`expired` 是唯一真值；`GET /api/users/me` 与所有删除/清空入口必须复用同一 helper，禁止各写一份 query。
- 租中响应：HTTP 409 + code 40900 + message 逐字「您有乐器未归还，不允许删除」；任何路径（用户/管理员/资料 PUT）命中时零文件删除、零 DB 写、零审计/通知；查询失败显式 5xx（删除侧）不外泄为 200。
- 事务边界：`side=other` 删除的用户列清空与 pending `second_doc` 拒绝必须同一事务；拒绝失败不得只打日志返回 200。
- 前端状态陈旧：`has_unreturned_rental` 为 false 但后端拒绝时，前端必须展示服务端中文 409 文案并保留预览；不得清空本地状态。
- 文案逐字：四种分档文案与 §2.25/`docs/cases/id-photos.md`/测试断言逐字一致；不得出现旧统一文案用于 EditProfile 新分档；`ui.md` 保留历史追溯行供旧 runner grep。
- 跨端：EditProfile 为 H5/weapp 共享 `.jsx`，不新增原生 HTML 交互控件；weapp 构建原生 HTML 探针必须为 0。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 go/npm/make/全量 pre-ready、未创建 worktree；R1–R6 证据全部由 `/work` 在 heavy 结点生成。
- 写 runner 前先执行 `bash scripts/contract-tokens.sh --plan docs/evidence/3561/plan.md --checklist` / `--lint-plan`；`bash -n scripts/verify-3561.sh` 预检；Node 22 路径解析失败/依赖缺失返回 infra 错误（exit 2），不得当 PASS。
- 未选模块内联最小步骤：
  - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`：角色=证件照本人；入口=`/profile/edit` 与 weapp `profile/edit`（同一 `EditProfile.jsx` 薄壳/组件）；四状态（在租/已认证/未认证待审/第二证件 pending）在 R3/R4 以真实 `render(`+`fireEvent` 断言控件可见可点与文案；无新增原生 HTML 控件。
  - `SKIP:CHECK_NOT_SELECTED i18n-scan`：新增用户文案全部经既有 `t()`；不新增机器名/语言分支。
  - `SKIP:CHECK_NOT_SELECTED render-smoke-check`：R3/R4 提供真实渲染；weapp 构建探针在 R6。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`：顾客编辑资料删除三槽位 × 在租/已认证/未认证·待审/第二证件 pending 四态均有 R3/R4 渲染断言；取消/失败/成功刷新覆盖。
  - `SKIP:CHECK_NOT_SELECTED silent-error-check`：`side=other` 拒绝 pending 移入事务并返回错误；`storage.Delete`/`MarkUnreferenced` 仍为提交后 best-effort 并保留日志；`GET /api/users/me` 查询失败日志后返回 false（不阻断资料读取），后端删除侧 fail-closed。
  - `SKIP:CHECK_NOT_SELECTED reachability`：所有新分支由 `DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id` 与 `EditProfile` 的 `✕` 控件可达；R1/R2/R3/R4 经生产入口/真实渲染验证。
  - `SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`：无模型/DDL/迁移变更。
  - `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`：已核对核心文档并登记 `## Core Update`（ui/api/features/cases 四项）。
  - `api-path-check`：本单不新增/改 URL 路径或拼接方式，`DELETE /api/user/id-photo` 维持 `${base}/user/id-photo?side=`（`base` 已含 `/api`），无双重前缀；端点表已与 `backend/main.go` 核对。
  - `contract-check`：Contract C（DELETE query `side` 现有）、Contract B（`GET /api/users/me` 新布尔字段旧客户端忽略，EditProfile 读 `has_unreturned_rental` 带 `=== true` 防御；409/40900 中文 `message` 由 `resolveUploadFailureMessage` 透传）、Contract A（DB 写列无格式变化）、Contract D（无外部 API）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 「在租/未归还」状态集 | Architect（本单） | 锁定为 `models.OrderStatusInLease` / `OrderStatusReturning` / `OrderStatusExpired`；`shipped`/`in_transit` 尚未签收起租、`returned` 已归还、验收后的 `deposit_refunding`/`damage_appealing`/`pending_damage_response` 与终态 `completed`/`cancelled`/`transferred` 均不拦；理由记入 api.md 与 D1 | 若 Owner 追加/删减状态 → 修改单一 helper 常量并同步 R1 表与文档（回 Architect 修订计划） |
| D-2 拒绝错误契约 | Architect（本单） | HTTP 409 + code 40900 + message 逐字「您有乐器未归还，不允许删除」；所有入口（用户/管理员/资料 PUT 清空）一致；零副作用 | 若要求独立新错误码 → 需同步 `ERROR_CODE_MAP` 与 api.md 并经 Owner 决定（回 Architect） |
| D-3 图标/管理员/资料 PUT 清空均受租中守卫 | Architect（本单） | Issue 要求「后端必须校验，防止绕过」；`DELETE /api/admin/user-management/:id/id-photo` 与 `PUT /api/users/me`、`PUT /api/admin/user-management/:id` 清空已有 front/back 可绕过用户 DELETE，故统一复用同一 helper（替换照片不拦）；管理员 PC `IdPhotoDisplay` 会展示服务端中文 message | 若 Owner 仅要求用户端点 → 从 D1 覆盖入口移除 admin/PUT（需回 Architect 修订 R1） |
| D-4 分档确认文案与第二证件非 approved 档 | Architect（本单） | 逐字锁定：在租 →「您有乐器未归还，不允许删除」；身份证/第二证件已认证 →「删除后您将无法租赁乐器，确认吧？」；身份证非 verified →「删除后您提交的身份证认证申请将自动作废，是否确认？」；第二证件非 approved（含 pending）→「删除后您提交的第二证件认证申请将自动作废，是否确认？」；第二证件文案与身份证统一「已认证→无法租赁」口径，pending 用第二证件专属作废文案 | 若 Owner 要求 pending 用身份证同款文案或另写文案 → 改 `idPhotoDeleteRule.js`、R3/R5 与 ui.md（回 Architect） |
| D-5 移动端状态分档仅用于 EditProfile | Architect（本单） | 通过可选 `deleteContext` prop 启用；注册/资料完善 `defer` 与 Checkout 担保人/担保合同未传该 prop 保持既有确认与行为（Out of Scope）；后端守卫对这些调用方的 DELETE 仍生效 | 若要求注册页也分档 → 另立/扩展 R3 并改三处调用方（回 Architect） |
| D-6 第二证件 pending 拒批事务化 | Architect（本单） | 用户列清空/`id_photo_other_verified=false` 与 `second_doc` pending→rejected 同一事务，失败 5xx 回滚；物理文件提交后 best-effort 清理 | 若需保留现有吞错行为 → 违反 AGENTS 静默吞错红线，不采纳 |
| D-7 目录内历史 runner 兼容 | Architect（本单） | `scripts/verify-3160.sh` 不修改；`ui.md` §2.25 保留旧 #3160 文案追溯行，组件默认分支保留旧文案供未传 `deleteContext` 的调用方 | 若审计要求彻底删除旧文案 → 同步更新 `verify-3160.sh` 历史脚本文本并说明（回 Architect） |
| D-8 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 Go 测试/渲染/文档/构建与既有定向回归 | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-9 未知标签说明 | Architect（本单） | `WARN:CHECK_UNKNOWN_TAG status:todo/enhancement/size:M` 为流程/规模标签，非任务特征；实际任务特征为 `code:go`/`code:js`/`frontend-ux`/`doc`，已选 5 模块（baseline 3 + api-path-check + contract-check） | 不阻塞；标签变化后按 selector 重选 |

## Out of Scope

- **PC 实名审核队列 UI/空素材待审行清理**：`#3560`（新增「认证对象」列、移除标签、过滤存量空待审行）；本单只保证删除后对应 pending 批次被置 rejected 不再进队列，不改 PC 队列页面。
- **PC 端 `IdPhotoDisplay` 删除确认/文案**：管理员删除走后端守卫与既有 `message.error` 展示服务端中文原因；不新增 PC 删除确认弹窗。
- **其他 `IdPhotoUploader` 调用方的状态分档**：注册/资料完善（`Register.jsx`、`ProfileComplete.jsx` 的 defer/session 上传）与 Checkout 担保人/担保合同槽保持既有文案与本地清除行为（D-5）；后端 DELETE 守卫仍生效。
- **替换照片（非清空/删除）**：`POST /api/user/id-photo`、`POST /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`/`PUT /api/admin/user-management/:id` 以非空新图替换仍允许（沿用 #3517/#3166 失效与回流逻辑），不纳入租中拦截。
- **账号注销/其他业务删除**：`POST /api/user/account/cancel` 的进行中订单状态集（11 个）语义不同，不复用/不修改。
- **数据迁移/预生产人工复测**：无模型/DB 迁移；真机观感与预生产回评由验收/Ops 流程承担，不在本单创建 bare `waitForConfirm` Issue。
- **全量 `go test ./...` / `npm run smoke`**：由 Gate-Board #2450 批次 gate 承担（D-8）。

### Workload

- Size: L
- Basis: 后端 4 个实现文件（1 新增 helper + 3 改动）+ 1 个新 Go 测试 + 前端 3 个实现文件（1 新增纯函数 + 2 改动）+ 1 个新 page-smoke 测试 + 1 个新证据 runner + 4 份文档 + 6 条证据行；无 migration、无新端点路径、无外部依赖
- Confidence: high

## Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go 测试、真实渲染 page-smoke、文档静态断言与定向构建/lint；全量 `go test ./...` / 全量 `npm run smoke` 由 Gate-Board #2450 波次承担。

### Files（变更文件清单）

实现与测试：

- `backend/handlers/id_photo_delete_guard.go`（新增：未归还状态集 + `userHasUnreturnedRental` 唯一谓词）
- `backend/handlers/user_onboarding.go`（`DeleteIdPhoto`/`AdminDeleteIdPhoto`：租中守卫、DB 事务先行、`side=other` pending 拒绝入事务、文件清理后置）
- `backend/handlers/user_staff.go`（`GetCurrentUser` 返回 `has_unreturned_rental`；`UpdateCurrentUser` 清空已有 front/back 的租中拦截）
- `backend/handlers/user_management.go`（`Update` 清空已有 front/back 的租中拦截）
- `backend/handlers/id_photo_delete_3561_test.go`（新增：Go handler 定向测试 `TestIdPhotoDeleteGuard3561` / `TestIdPhotoDeleteWithdrawsPending3561`）
- `frontend-mobile/src/utils/idPhotoDeleteRule.js`（新增：`resolveIdPhotoDeleteAction` 纯函数）
- `frontend-mobile/src/components/IdPhotoUploader.jsx`（可选 `deleteContext`：租中拦截 + 分档确认文案；保留既有请求/失败/成功语义与其他调用方默认行为）
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（同步 `has_unreturned_rental`，向三槽传入 `deleteContext`）
- `frontend-mobile/scripts/page-smoke/id-photo-delete-3561.test.jsx`（新增：H5+weapp 渲染/交互/文案/刷新断言）
- `scripts/verify-3561.sh`（新增：证据 runner r1–r6，`source scripts/verify-lib.sh`，`verify_lib_finish 3561`）
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/id-photos.md`
- `docs/spec/features.md`

证据与簿记：

- `docs/evidence/3561/plan.md`
- `docs/evidence/3561/R1-rental-guard.txt`
- `docs/evidence/3561/R2-withdraw-reset.txt`
- `docs/evidence/3561/R3-delete-copy-block.txt`
- `docs/evidence/3561/R4-delete-outcome-sync.txt`
- `docs/evidence/3561/R5-docs.txt`
- `docs/evidence/3561/R6-regression-build-lint.txt`
- `docs/evidence/3561/pre-ready-3561.json`


*Model: DeepSeek V4.1 Flash 1214*

