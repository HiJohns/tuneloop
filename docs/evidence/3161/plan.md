## Accepted Plan (Rev 2)

Issue: #3161 — [Task] Invalidate identity and waiver eligibility on document changes
Checks-Index: v1

> 来源：Issue 正文（背景 / 决策锁定 1–8 / 改动清单 / 验收建议 R1–R10 / 非目标）+ 本轮代码实测（锚点见 `## 背景与缺口`，行号以内容锚定，实施时按内容定位）+ `scripts/select-checks.sh --tags "status:todo,size:L"` 选中模块（`light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`frontend-diag`）。
> `[Core Update Required]`：本单改变 `docs/spec/features.md`（差额档资格 / 证件变更失效）、`docs/spec/api/api.md`（`40313` 门禁、`GET /api/users/me` 字段、上传/删除证件照副作用）、`docs/spec/ui/ui.md`（结算页差额档资格前置、核身页失效提示）三份核心文档里的既有硬口径，必须同单同步（见 `## Core Update`）。
> `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:L`（选择器把状态/工作量标签当未知 tag 报告）+ `WARN:CHECK_CAP dropped=...`（core-doc-check / core-update-audit / frontend-ui-interaction-check 等被 cap 丢弃，本轮按 `SKIP:CHECK_NOT_SELECTED` 处理，核心文档一致性改用内联最小步骤：逐条比对 features/api/ui 现行文本并在 `## Core Update` 列出）。

> **Rev 2 变更（2026-12-08，`accepted + needMore` 回流，来源：本 Issue comment #4
> `root_cause: plan_gap` 的 Investigation Packet，采纳其 `recommendation: option 1`）**
>
> 本 revision **收窄本单范围**为「证件变更失效链路 + 差额（reduced）档第二证件门禁 + 前端资格前置 + 本单自有文档段」，
> 把与 #3171（`[Sub-task of #3163] 零押金门槛改为身份证+第二证件双证`，已 accept Rev 2）互斥的部分整段移交：
>
> 1. **zero 档门禁 → #3171**：本单不再新增 zero 档门禁、不再在 `identity_gate.go` 里给 zero 档码。
>    zero 档由 #3171 的 `checkDepositWaiverEligibility` 判，返回 `403/40301` + 新 reason 集；
>    R5 由「zero 档」改写为「reduced 档（单件 + 批量 + 客户端 internal 不可绕过）」，原 R5+R6 合并为一条。
> 2. **`backend/handlers/deposit_waiver.go` 整文件移出本单**（`### Files` 删除；`## 翻转的既有断言` 中
>    `credit_below_threshold` 用例与 `TestBatchCreateOrder_DepositWaiverGate` 段 4a 的翻转由 #3171 承担）：
>    该文件由 #3171 最终定稿（删除阈值常量 / 删 `credit_score`·`min_credit_score` 字段 / 删类型限制），
>    本单 Rev 1 的「短路但保留字段」方案合入后必成 no-op，不得回退。
> 3. **「服务端固定 `creditPath=payscore`」归本单**（Owner 决策锁定 5，单件 + 批量一致），
>    并据此**登记对 #3171 R5-② 断言的翻转**：`deposit_waiver_3171_test.go` 的「批量 `deposit_credit_path=internal` +
>    差额乐器 + 无第二证件 + 2 担保人 → `403/40301`」在本单落地后取 **`403/40313`**（客户端值被覆盖为 payscore，
>    先撞本单第二证件门禁）。新增 R6 行承载该翻转与「固定点」证据。
> 4. **`## Dependencies` 由「无」改为 `#3171`**（本单需读取 #3171 新增的 `deposit_waiver_3171_test.go` 才能翻转上述断言，
>    且两单同改 `user_rental.go` 的 zero/reduced 分支区段）；合并顺序 `#3170 → #3171 → #3161 → #3166`（见 `## Cross-Issue Coordination`）。
> 5. **R7 收窄**为「full 档放行 + 信用分不参与本单门禁」；删除 `CRED_ZERO_ZERO_CODE`（zero 归 #3171）与
>    `WAIVER_CREDIT_REASON_COUNT`（该断言归 #3171 R1/R2）。
> 6. **`## Core Update` 修正**：`api.md` 的 `40313` 口径由「zero/reduced」改为**仅 reduced**；zero 的 `40301` 由 #3171 登记；
>    删除 payscore 专文（`docs/topics/wechat/wechat-payscore-deposit-waiver.md`）行——该文判定表由 #3171/#3173 定稿，本单不改。
> 7. **`frontend-mobile/src/utils/depositWaiver.js` 的 `REASON_COPY` 不改写**（归 #3172）；本单只新增纯函数
>    `secondDocVerifiedOf(waiver)` 并消费既有 `second_doc_not_verified` 键（R9 新增负例 token `WAIVER_REASON_COPY_DIFF=0`）。
> 8. R1–R4、R9、R10 的口径与 token **不变**；R5/R6/R7/R8/R11 见下（矩阵、G0、合同、Provenance 已同步）。

## 背景与缺口（本轮实测，可复现）

1. **第一证件变更不失效实名**：`UploadIDPhoto`（`backend/handlers/user_onboarding.go:97`，写列分支在 `:197-233`）与 `DeleteIdPhoto`（`:331`，写列在 `:383-388`）只改 `id_photo_front/back/other` 列，**不触碰** `face_verified` / `face_verify_method` / `face_verified_at`。→ 删除正反面后重传任意一张即回到 `id_verify_status=verified`（`backend/handlers/face_verify_status.go:38-41`：`face_verified` 直接判 `verified`），无需任何核身。
2. **自助改照同样是绕过路径**：`UpdateCurrentUser`（`backend/handlers/user_staff.go:2244-2275`）在 `identityChanged` 时只作废 pending 批次，**不清** `face_verified`（对照同函数 `:2242-2253` 的 `id_card_no` 变更分支——那里已经 `face_verified=false` + 清 method/at，属同族漏项）。
3. **零押金档零校验（→ #3171 承担，本单不实施）**：单件建单 `depositTier == zero` 分支（`backend/handlers/user_rental.go:615-617`）只把 deposit 置 0，不校验第二证件；批量建单同样（`:1245-1247`）。乐器全额押金 ≤ 0 时 `resolveDepositTier` 恒返回 `zero`（`:382-384`）。**该缺口由 #3171 要求 4 以 `403/40301` + `checkDepositWaiverEligibility` 闭合**；本单不再新增 zero 档门禁。
4. **差额档判别路径不一致**：单件建单强制 `creditPath = payscore`（`:614`），批量建单用客户端传值（`:1050`）；payscore 分支只校验 2 位担保人（`:317-322`），不校验第二证件；`internal` 分支（`:302-312`）的资格判定也不含第二证件（#3171 改写后含，但仍不覆盖 payscore 路径）。
5. **信用分恒等达标但仍是硬判据（→ #3171 承担，本单不实施）**：`users.credit_score` 默认 600、`DEPOSIT_WAIVER_MIN_CREDIT` 默认 600（`backend/handlers/deposit_waiver.go:27-37`），`EvaluateDepositWaiverEligibility` 仍产出 `credit_below_threshold`（`:90-93`）。**该判据由 #3171 要求 2/3 直接删除**（非短路），本单不修改 `deposit_waiver.go`。
6. **前端无押金档资格前置**：weapp `Checkout` 取到 `waiver` 但**从不使用**（`frontend-mobile/src/pages-weapp/Checkout.jsx:109`/`:236-237`、`:837`/`:911`）；H5 `Checkout` 根本不取资格（`frontend-mobile/src/pages/Checkout.jsx` 无 `depositWaiver` import）。零押金乐器（`isZeroDeposit`，`:227`）与差额拉杆（`:229`）都只靠后端拒绝。
7. **失效状态对用户不可见**：`GET /api/users/me`（`backend/handlers/user_staff.go:1861-1898`）只回 `face_verified` / `id_verify_status`，无法区分「从未核身」与「证件已变更」，而 `FaceVerify.jsx:85-99` 与 `EditProfile.jsx:90-100` 都依赖该端点。

## 变更点（实现步骤）

### 1. 失效记录与失效判定（新增 `backend/handlers/identity_lifecycle.go`）

- 常量：`AuditActionIdentityInvalidated = "identity_invalidated"`；reason 取值固定为 `id_photo_front_changed` / `id_photo_back_changed` / `id_photo_front_deleted` / `id_photo_back_deleted`（后缀 `_changed` 覆盖上传替换与 `PUT /api/users/me` 改键，后缀 `_deleted` 覆盖删除；侧别显式写进 reason，便于审计与前端文案复用）。
- `invalidatePrimaryIdentity(tx *gorm.DB, userID, tenantID, side, verb string, verifiedBefore bool) error`：**同一事务内**（a）`face_verified=false` + `face_verify_method=NULL` + `face_verified_at=NULL`；（b）把 `kind='registration'` 且 `status='pending'` 的 `face_capture_batches` 置 `rejected` + `reject_reason='证件已变更，请重新采集'`（对齐 `user_staff.go:2262-2270` 既有口径，避免员工基于旧自拍批次放行）；（c）写 `audit_logs`（`action=identity_invalidated`、`resource_type=user`、`resource_id=用户ID`、`details={"reason","side","verified_before"}`，JSON 合法文本，复用 `writeAuditLog` 的 jsonb 口径 `backend/handlers/audit_helper.go:22`）。事务回滚则整个上传/删除失败（不得出现「照片换了但没失效」的中间态）。
- `latestIdentityInvalidation(db *gorm.DB, userID string) (time.Time, string, bool)`：取该用户最近一条 `identity_invalidated` 审计（`user_id` 有索引），返回时间与 reason；供 `GET /api/users/me` 投影。
- 说明：**不动表结构**（决策锁定 6）——失效时间与原因落在 `audit_logs.details`/`created_at`，不使用新增列。

### 2. 三条写入路径接失效（`backend/handlers/user_onboarding.go`、`user_staff.go`）

- `UploadIDPhoto`：`side=front|back` 且**该侧已有旧值**（现有 `oldUser` 读取块 `:197-227` 已取到 oldKey）时，在同一事务中「写新键 + 调 `invalidatePrimaryIdentity(...,_changed)`」；**首次上传（无旧值）不算变更**（注册流程先传正反面，不得因此产生失效与消息）。`side=other` 保持既有语义（`id_photo_other_verified=false` + 重置 pending `second_doc` 批次，`:236-283`），并在**有旧值**时追加系统消息。
- `DeleteIdPhoto`：`side=front|back` 且旧键非空时，同一事务「清列 + `invalidatePrimaryIdentity(...,_deleted)`」；旧键为空（无照片可删）**不写审计、不发消息**（负例）。`side=other` 保持既有清空语义（`:383-390`）并在旧值非空时发消息。
- `UpdateCurrentUser`（`user_staff.go`）：`idPhotoFrontChanged || idPhotoBackChanged` 时，在既有 `identityChanged` 事务里补 `face_verified=false` / `face_verify_method=nil` / `face_verified_at=nil`，并调 `invalidatePrimaryIdentity(...,_changed)`（照片键实际变化才触发，沿用 `normalizeMediaKey` 归一化比较，防同值重提交误伤）。
- 系统消息（`services.Notify`，`backend/services/notification.go:18`，类型 `id_verify`，`ref_type=user`）：
  - 第一证件：标题「证件已变更，需重新核身」，正文「您的身份证照片已更新/删除，实名认证已失效。请重新完成实名核身后再下单；**已存在的订单不受影响**（支付、续期、归还、退款照常）。」
  - 第二证件：标题「第二证件已变更，需重新审核」，正文「您的第二证件照已更新/删除，认证已失效。如需零押金或差额押金下单，请重新提交并等待审核；已存在的订单不受影响。」
  - 触发规则（决策锁定 6 的落地口径）：**仅当该侧原本已有照片**（替换/删除）时才发消息；首次上传不发。

### 3. 下单门禁：**差额（reduced）档**需第二证件已审核（`backend/handlers/identity_gate.go`、`user_rental.go`）

- 新增业务码 `BIZNeedSecondDoc = 40313`（Issue 建议的 `40302` 已被 `middleware.RequireSiteManager` 占用，见 `backend/middleware/iam.go:458-462` 与 `:789`，且未在 `docs/spec/api/api.md` 登记；改用未占用的 `40313`，见 Decision Lock D2）。
- 作用域**仅 reduced 档**：zero 档由 #3171 的 `checkDepositWaiverEligibility`（`403/40301`）判，本单**不**新增 zero 分支校验；full 档不校验（只依赖既有 40310 实名门禁）。
- 新增 `checkSecondDocVerified(db *gorm.DB, userID string) bool`（只读 `users.id_photo_other_verified`）+ `requireSecondDocVerified(c *gin.Context, db *gorm.DB, userID string) bool`：不合格 → `403` + `code=40313` + `data.reasons=["second_doc_not_verified"]` + 文案「差额押金需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核」。
- 插入点唯一：`validateCreditPathDepositRequest` 的**公共前置**（`backend/handlers/user_rental.go:317-322`，两条 creditPath 都经过它）——因此单件（强制 payscore）与批量（见 §4）走同一判据，客户端传 `deposit_credit_path=internal` 也绕不过（R5 负例）。
- 门禁顺序（同一函数内自上而下）：`40310 实名门禁`（`user_rental.go:509`/`:1105`，早于档位解析）→ `40313 第二证件`（公共前置）→ `40002 担保人/推荐信`（`validateGuarantors`）。顺序不得颠倒（R5 负例 token 固定）。
- 既存订单链路（支付 / 续期 / 归还 / 退款 / 维修 / 申诉）**零改动**：`requireIdentityForOrder` 仍只在 `user_rental.go:509`、`:1105` 两处调用，本单不新增调用点（R8 以 `IDENTITY_GATE_CALL_SITES=2` + `SECOND_DOC_GATE_CALL_SITES=1` 证明门禁面未扩张）。

### 4. 服务端固定 `creditPath`（单件 + 批量一致，`backend/handlers/user_rental.go`）

- Owner 决策锁定 5 落地：`CreateBatchOrders` 在 `normalizeDepositCreditPath` 之后**服务端覆盖为 `models.DepositCreditPathPayscore`**（保留非法值 → `400/40002` 的既有报错再覆盖），与 `CreateOrder` 既有强制（`:614`）一致；`orders.deposit_credit_path` 落库值恒为 `payscore`（R6 断言）。
- 影响面（跨单，必须登记）：`internal` 分支（`validateReducedDepositRequest`：内部资格 + 推荐信 + 2 担保人）在**下单链路中不再可达**（单件早已如此，批量本次对齐）。该分支**不删除**（历史/旧客户端兼容，见 Out of Scope）。
- **翻转既有断言（#3171 R5-②）**：`backend/handlers/deposit_waiver_3171_test.go` 中「批量 `deposit_credit_path=internal` + 差额乐器（500/200）+ 无第二证件用户 + 2 有效担保人 → `403/40301`」在本单落地后取 **`403/40313`**（客户端值被覆盖 → 走 payscore → 先撞本单第二证件门禁）。本单负责改这一条并保持用例其余断言（0 单落库）不变；#3171 自身提交时的证据对其 commit 仍成立，其 R5-② 口径自本单起由 Rev 2 的 R6 承接。


### 5. `GET /api/users/me` 暴露失效事实（`backend/handlers/user_staff.go`）

- 在 `result`（`:1861-1898`）中追加：`identity_invalidated_at`（RFC3339 或 `null`）、`identity_invalidation_reason`（string 或 `null`）。仅在 `!user.FaceVerified` 时查询 `latestIdentityInvalidation`（热路径上已实名用户零额外查询）。
- 语义：`identity_invalidated_at` 非空 ⇒ 该用户**曾上传过证件并发生变更**；与「从未核身」区分。

### 6. 前端 Checkout：zero / reduced 资格前置（H5 + weapp）

- `frontend-mobile/src/utils/depositWaiver.js`：**只新增**纯函数 `secondDocVerifiedOf(waiver)`（三态：`true` / `false` / `null` 未知，取值来源 `id_photo_other_verified`），并对 `load_failed` 保持「未知」而不是「不合格」；**不改写既有 `REASON_COPY` 键与文案**（该对象归 #3172），只消费已存在的 `second_doc_not_verified`。
- H5 `frontend-mobile/src/pages/Checkout.jsx`：
  - `SingleCheckout` 增加 `waiver` 状态与 `fetchWaiverEligibility(env.apiBaseUrl)`（与 weapp 同源，导入路径 `../utils/depositWaiver`）；
  - `canReduceDeposit` 追加 `secondDocVerified === true`（未知/不合格一律不展示差额拉杆，避免「选了差额后被后端拒绝」）；乐器配置了差额档但用户不合格时渲染一行原因「差额押金需先完成第二证件认证」；
  - 零押金乐器（`isZeroDeposit`）且 `secondDocVerified === false` → 提交前拦截并提示「零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核」，不发请求；未知（网络/接口失败）放行，由后端兜底（zero 档 = #3171 的 `403/40301`；reduced 档 = 本单 `403/40313`）。
  - 提交失败 `code === 40313` 时按 `resolveErrorMessage` 展示后端中文原文（不新增全局跳转，遵循 `#3004`/`#3005` 的「可关闭对话框 + 主动跳转」口径，见 Decision Lock D4）。
  - `BatchCheckout`：同样取资格；任一勾选乐器 `deposit == 0` 且 `secondDocVerified === false` → 提交前拦截并提示（同文案）；后端 `40301`（zero，属 #3171）与 `40313`（reduced，本单）兜底同 SingleCheckout。
- weapp `frontend-mobile/src/pages-weapp/Checkout.jsx`：`SingleCheckout` / `BatchCheckout` 复用已有 `waiver` 状态（`:109`/`:837`）按同一判据渲染原因、拦截提交、处理 40313；`提交` 按钮文本与禁用态沿用既有「处理中...」口径。
- i18n：新增文案进 `frontend-mobile/src/i18n/locales/zh-CN.json`，页面统一走 `t()`。
- 错误码：`frontend-mobile/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` 增 `40313`（文案与后端 `message` 逐字一致）；PC 不登记（PC 无顾客下单调用点，与既有 `40312` 仅移动端登记同例，见 Decision Lock D5）。

### 7. 前端核身页 / 编辑资料提示（weapp + H5 共用 .jsx）

- `frontend-mobile/src/pages/FaceVerify.jsx`：`fetchStatus`（`:85-99`）读取 `identity_invalidated_at` / `identity_invalidation_reason`；`status !== 'verified' && identity_invalidated_at` 时渲染提示条「证件信息已变更，请重新完成实名核身（审核通过后可继续下单）」，不改既有五态分支与出口（`#3006` 任何状态可退出）。
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：从既有 `/users/me` 取值，在证件照区上方渲染「证件已变更，需重新完成实名核身」提示（仅 weapp 有该页，H5 用户经核身页提示）。

### 8. 文档同步（`## Core Update` 逐条落地）

见 `## Core Update` 表：`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`（payscore 专文 `docs/topics/wechat/wechat-payscore-deposit-waiver.md` 的判定表由 #3171/#3173 改写，本单不动）。

### 9. 测试与证据

- `backend/handlers/identity_invalidate_3161_test.go`（新增）：R1–R8 的 gin 路由级集成用例（真实 handler + 测试库），含负例（首次上传不发消息、无旧值删除不发消息、full 档无第二证件放行、客户端 internal 不能绕过、既存订单续期不失败）。
- 翻转既有断言（见 `## 翻转的既有断言`）：`payscore_path_2332_test.go`（夹具补第二证件已认证）与 `deposit_waiver_3171_test.go`（#3171 R5-② 的批量 `internal` 断言：`40301` → `40313`）。`deposit_waiver_1867_test.go` 的信用分/资格断言由 #3171 翻转，本单不改。
- `frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx`（新增）：R9/R10 的真 `render(`（vitest + jsdom + `@testing-library/react`，沿用 `scripts/page-smoke/mock-platform.js` 的 `installFetchMock`）。
- `scripts/verify-3161.sh`（新增，r1–r11）：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3161`、末行 `verify_lib_finish 3161`；重命令经 `scripts/heavy-run.sh`；只跑定向 `-run` 与 `-run '^$'` 编译冒烟（禁全量）；测试库由环境提供（`POSTGRES_*` / `TUNELOOP_TEST_DB`，不可达即非 0，禁 skip）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/features.md` :18 | 「第二证件照可选……补交/更换第二证件会重置认证态并重新进入审核」 | 保留可选与独立复审；补一句：差额押金下单要求第二证件**已审核**；第一证件（身份证正/反）替换或删除会作废实名（`face_verified=false`），既存订单不受影响 | 决策锁定 1/2/3 |
| `docs/spec/features.md` :35、:311-315 | 差额档资格「统一由微信信用评测 + ≥2 担保人承担」 | 差额档资格改为「实名 + 第二证件已审核 + ≥2 担保人 + 付差额」；注明证件变更后新单需重新核身（既存订单豁免）、`deposit_credit_path` 由服务端固定为 payscore（单件与批量一致） | 决策锁定 3/5/7（`zero` 档门槛由 #3173 按 #3171 口径改写，本单不改该行） |
| `docs/spec/api/api.md` :610-612 | 下单门禁只有 `40310`（缺照/未实名）与 `40301`（免押叠加） | 追加 `40313 second_doc_not_verified`（**仅差额档**，`data.reasons=["second_doc_not_verified"]`；`40310` 先于 `40313`，`40313` 先于担保人 `40002`）；`zero` 档的 `40301` 由 #3171 登记，本单不改 | 决策锁定 3 |
| `docs/spec/api/api.md` :3178 | 「`zero` 仅由乐器全额押金=0 触发（无需担保人/推荐信）；`reduced` 需 #1867 既有资格……」 | 只改 `reduced` 半边：「差额档需实名 + 第二证件已审核 + 2 担保人；`deposit_credit_path` 由服务端固定为 `payscore`（单件与批量一致），客户端传值被忽略」；`zero` 半边由 #3171 改写 | 决策锁定 3/5 |
| `docs/spec/api/api.md` :5110-5130、:607 | 上传/删除证件照只描述列写入与第二证件批次重置 | 补：替换或删除身份证正/反 → `face_verified=false` + `face_verify_method`、`face_verified_at` 清空 + 审计 `identity_invalidated` + 系统消息 + 作废 pending `registration` 批次；首次上传不算变更 | 决策锁定 1 |
| `docs/spec/api/api.md` :5330-5352 区段 | `GET /api/users/me` 无失效字段（`id_verify_status` 五态） | 响应样例与字段说明追加 `identity_invalidated_at`、`identity_invalidation_reason`；注明仅未实名用户返回 | 决策锁定 1/9 |
| `docs/spec/ui/ui.md` :1848-1851 | 差额档「用户满足 D1/D4（实名/学生教师/信用分 + 2 担保人 + 推荐信）时显示」 | 差额档资格改为「实名 + 第二证件已审核 + ≥2 担保人」；不合格时**不展示**差额拉杆并给原因 | 决策锁定 3 |
| `docs/spec/ui/ui.md` :4075、:4077-4090 区段 | 结算页只描述押金档展示；40310 对话框分流 | 补：差额档无资格时不渲染拉杆 + 原因；`40313` 以可关闭对话框展示后端原文（不新增全局跳转）；零押金结算行由 #3173 按 #3171 口径处理 | 决策锁定 3 + #3004/#3005 口径 |
| `docs/spec/ui/ui.md` :940-956 区段 | 核身页五态与出口描述 | 补：`identity_invalidated_at` 非空且未 verified 时展示「证件信息已变更，请重新完成实名核身」提示条 | 决策锁定 1 |

## 翻转的既有断言（语义变更清单）

| 文件:行（内容锚定） | 旧期望 | 新期望 | 理由 |
|---------------------|--------|--------|------|
| `backend/handlers/deposit_waiver_3171_test.go`（#3171 R5-② 用例：批量 `deposit_credit_path=internal` + 差额乐器 500/200 + 无第二证件 + 2 有效担保人） | `403/40301`（internal 资格校验拦截） | `403/40313`（服务端把 `creditPath` 覆盖为 payscore → 先撞本单第二证件门禁）；订单 0 行不变 | 决策锁定 5：`creditPath` 服务端固定，internal 在下单链路不可达 |
| `backend/handlers/payscore_path_2332_test.go`（`TestPayscorePath` 首选夹具 `seed1867User(..., true, nil, false, 0)`） | 用户 `id_photo_other_verified=false` 仍可下 reduced 单（payscore 只要求担保人） | 夹具改为 `id_photo_other_verified=true`（该用例验证信用路径，不是第二证件门禁；期望值不变） | 决策锁定 3：本单新增差额档第二证件门禁 |
| 其余 reduced 成功用例（含 #3171 落地后的共享夹具） | — | **只补夹具不改期望**：凡 reduced 单成功用例，用户须 `id_photo_other_verified=true`；Work Summary 必须逐条列出本轮补齐的夹具 `文件:用例`（不改验收期望值） | 同一条语义（不得为过测试而放松门禁） |
| `backend/handlers/deposit_waiver_1867_test.go`（信用分 / 学生教师类型 / 批量 4a 断言） | — | **本单不改**：由 #3171 按其要求 2/3 与 D9 翻转（单一 owner，避免同一断言两次翻转） | `deposit_waiver.go` 由 #3171 最终定稿 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| 端点注册 | `backend/main.go`（`POST/DELETE /api/user/id-photo`、`POST /api/user/orders`、`POST /api/user/orders/batch`、`GET /api/users/me`、`GET /api/user/deposit-waiver/eligibility`） | `bash scripts/api-endpoint-check.sh --extract` 输出为本单唯一权威；本单**不新增端点/方法** |
| 证件照写入契约 | `backend/handlers/user_onboarding.go:97-300`、`:331-410`；`backend/handlers/user_staff.go:2166-2275` | 三条写入路径已逐行定位；首次上传 vs 替换的判据取自既有 `oldUser`/`normalizeMediaKey` |
| 押金档解析 | `backend/handlers/user_rental.go:297-400`、`:592-630`、`:1230-1265` | `fullDeposit<=0 ⇒ tier=zero`（`:382-384`）归 #3171；本单只关心 `depositTier == reduced`；单件已强制 payscore（`:614`），批量未强制（`:1050`）→ 本单对齐 |
| 免押资格（**归属 #3171**） | `backend/handlers/deposit_waiver.go:18-111` | Rev 2 复核（`origin/develop`）：仍是旧口径（类型限制 + `credit_score` + `DEPOSIT_WAIVER_MIN_CREDIT`）；#3171 将改写为四条双证判定并删除信用分/类型；**本单不修改该文件** |
| 第二证件列 | `backend/models/models.go`（`id_photo_other` / `id_photo_other_verified`）、`frontend-mobile/src/utils/depositWaiver.js:25`（`second_doc_not_verified` 文案已存在） | #3171 D4 保留 `id_photo_other_verified` 与资格接口同名字段 → 本单 `secondDocVerifiedOf` 取值字段不变 |
| 失效审计落地 | `audit_logs`（`backend/models/audit_log.go`，`details` 为 jsonb、`user_id` 有索引、保留 1 年 `backend/services/audit_log_cleaner.go:49`） | 不改表结构即可承载「失效时间 + 原因」 |
| 系统消息 | `backend/services/notification.go:18`（`Notify`） | 复用既有类型 `id_verify`，不新增表 |
| 前端资格/渲染基线 | `frontend-mobile/scripts/page-smoke/harness.jsx`、`mock-platform.js`（`installFetchMock`）、`checkout-batch-total-2436.test.jsx`、`identity-gate-3005.test.jsx` | H5 与 weapp `Checkout` 均可在 jsdom 下真渲染；fetch 可按路由打桩 |
| 文档权威 | `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | 旧口径定位见 `## Core Update`；payscore 专文由 #3171/#3173 定稿 |

**差异核对与损坏输入拒绝**

- `40302` 不可复用（`middleware.RequireSiteManager` 已占用，且未登记进业务码文档）→ 新码固定 `40313`；不得为迁就 Issue 建议值改动 middleware 语义（另单）。`40313` **只用于差额档**，zero 档一律走 #3171 的 `40301`（同一业务码不得两处口径）。
- 首次上传（该侧无旧值）**不得**触发失效/审计/消息；同图重复上传（有旧值）**算**变更（决策锁定 6：不做同图判定，只以「该侧原本是否有值」区分首次与变更）。
- 第二证件门禁判据唯一：`users.id_photo_other_verified == true`（**不**读请求里的 `deposit_tier` / `deposit_credit_path` 字符串；不读 `credit_score`）。
- full 档（乐器全额押金 > 0 且请求 full）**不得**因第二证件缺失被拒（R7）。
- `creditPath` 固定点唯一实现：`CreateBatchOrders` 归一化后覆盖为 payscore；不得在业务分支内按客户端值二次判断（R6 以源码计数 `CREDITPATH_FORCE_SITES=2` 反证）。
- 既存订单链路不得新增身份/第二证件门禁调用（`IDENTITY_GATE_CALL_SITES=2`、`SECOND_DOC_GATE_CALL_SITES=1` 作为反向断言）。
- 证据产物只写 `docs/evidence/3161/`；`tmp/` 仅作运行期中转，不作证据。

**Tool preflight（盲区）**

- 盲区 1：`plan-lint` / `contract-tokens` 只校验 token 文本与取值，不校验业务语义；每条期望由 Go / render 用例承担。
- 盲区 2：`go test ./handlers` 依赖环境提供的测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；不可达即非 0，禁 skip 充 PASS。
- 盲区 3：weapp 真机不可在 CI 渲染；R9/R10 用共享 `.jsx` 的 jsdom 渲染覆盖「控件可见/可点/文案」，真机观感不在本单（不写成「已验证」）。
- 盲区 4：`select-checks.sh` 报 `WARN:CHECK_UNKNOWN_TAG`/`WARN:CHECK_CAP`，已在头部记录，未选模块按 `SKIP:CHECK_NOT_SELECTED`。
- 盲区 5：`seed1867User` 等共享夹具改一个布尔会影响同文件多例——翻转清单逐条列出，避免「悄悄改夹具让断言假绿」；#3171（D9）已把该夹具基线改为「双证齐」，本单只在其上补 `otherVerified=true`。
- 盲区 6：现有 reduced 用例可能因新门禁失败；实施时以定向用例集合实际失败清单补齐**夹具**（不改期望值）并在 Work Summary 逐条列出。**zero 档用例的失败归 #3171**，不在本单修。
- 盲区 7：本单声明 `## Dependencies: #3171`。在 #3171 合并前 `backend/handlers/deposit_waiver_3171_test.go` 不存在、R6 无法生成证据——`work_deps` 返回 HOLD 属**预期**行为，不得靠删依赖绕过。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 第一证件替换即失效（上传 + 自助改键两条写入路径）：`face_verified=false`、清 method/at、审计 1 条、作废 pending registration 批次、系统消息 1 条；首次上传不算变更 | `backend/handlers/user_onboarding.go`、`backend/handlers/user_staff.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r1` | 修后 + 测试库；fixture：已实名用户（含 pending registration 批次）替换 `side=back`；另一用户首次上传 `side=front` | Backend | 替换后 `face_verified=0`、method/at 为 NULL、审计 1 条 reason=`id_photo_back_changed`、pending 批次变 rejected、消息 1 条；首次上传不改验证态且零审计零消息；`PUT /api/users/me` 改照同样失效 | R1（`docs/evidence/3161/R1-upload-invalidate.txt`） |
| R2 换证后下单被 40310 拦截，且 `GET /api/users/me` 暴露失效事实 | `backend/handlers/identity_gate.go`、`backend/handlers/user_staff.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r2` | 修后 + 测试库；fixture：R1 替换后的用户（照片齐全）+ 未变更的已实名用户 | Backend | 下单 `403` + `code=40310` + `reasons` 含 `not_verified`；`id_verify_status` 非 verified；`identity_invalidated_at` 非空、reason 为 `id_photo_back_changed`；未变更用户该字段为 NULL | R2（`docs/evidence/3161/R2-order-after-change.txt`） |
| R3 第一证件删除即失效（front/back）+ 审计 + 消息；无旧值删除零副作用 | `backend/handlers/user_onboarding.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r3` | 修后 + 测试库；fixture：已实名用户删除 `side=front`/`side=back`；另一用户无照片时删除 `side=front` | Backend | 删除后 `face_verified=0`、审计 1 条 reason=`id_photo_front_deleted`、消息 1 条；无旧值删除返回 20000 且零审计零消息 | R3（`docs/evidence/3161/R3-delete-invalidate.txt`） |
| R4 第二证件替换/删除重置认证态并发消息；首次上传不发 | `backend/handlers/user_onboarding.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r4` | 修后 + 测试库；fixture：第二证件已认证用户替换/删除 `side=other`；另一用户首次上传 `side=other` | Backend | 替换/删除后 `id_photo_other_verified=0` 且消息各 1 条；首次上传不发消息 | R4（`docs/evidence/3161/R4-second-doc-notify.txt`） |
| R5 差额档（reduced）需第二证件已审核：单件 + 批量 + 客户端 `internal` 不可绕过 + 门禁顺序（第二证件先于担保人） | `backend/handlers/user_rental.go`、`backend/handlers/identity_gate.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r5` | 修后 + 测试库；fixture：乐器全额 500 / 差额 200；用户 A（`id_photo_other_verified=false`）跑 单件-0担保人 / 单件-2担保人 / 单件-`deposit_credit_path=internal`+2担保人 / 批量差额；用户 B（`true`）跑 2担保人 / 0担保人 | Backend | A 四例均 `403` + `code=40313` + `reasons=["second_doc_not_verified"]` 且零订单落库；B 有担保人 `20000` 且 `deposit=200`、担保关系 2 条；B 无担保人 `400/40002`（门禁顺序证明） | R5（`docs/evidence/3161/R5-reduced-tier-gate.txt`） |
| R6 服务端固定 `creditPath=payscore`（单件 + 批量一致，客户端传值被忽略）+ 翻转 #3171 R5-② 断言 | `backend/handlers/user_rental.go`、`backend/handlers/deposit_waiver_3171_test.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r6` | 修后 + 测试库；fixture：差额乐器；用户「已实名 + 第二证件已认证 + 2 有效担保人」带 `deposit_credit_path=internal`（单件 / 批量）；另一用户「已实名 + 第二证件未认证 + 2 有效担保人」批量 `internal`（#3171 R5-② 原用例） | Backend | 前两例 `20000` 且落库 `orders.deposit_credit_path=payscore`；源码固定点计数 2（单件 + 批量）；#3171 R5-② 用例返回 `403/40313` 且 0 单落库（翻转生效） | R6（`docs/evidence/3161/R6-creditpath-fixed.txt`） |
| R7 full 档无第二证件放行 + 信用分不参与本单门禁 | `backend/handlers/user_rental.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r7` | 修后 + 测试库；fixture：全额 6000 的乐器 + 未认证第二证件的已实名用户；`credit_score=0` 用户三例：full（无第二证件）/ reduced（第二证件已认证 + 2 担保人）/ reduced（无第二证件） | Backend | full `20000` 且 `deposit=6000`；`credit_score=0` + 第二证件已认证 + 2 担保人 → `20000`（信用分不影响）；`credit_score=0` + 无第二证件 → `40313`（判据只看第二证件） | R7（`docs/evidence/3161/R7-full-tier-credit.txt`） |
| R8 既存订单豁免：换证后订单行不变、续期照常；门禁调用点不扩张 | `backend/handlers/user_rental.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3161.sh r8` | 修后 + 测试库 + 微信支付 mock（`testfixtures.SetupWechatPayMock`，复用 `renewal_1760_test.go` 夹具）；fixture：已实名用户 + 生效中订单 → 删除证件照 → 续期 | Backend | 订单行（status/deposit/deposit_tier/updated_at）不变；续期 `20000`；支付前置校验不报身份/第二证件错误；`requireIdentityForOrder` 调用点仍为 2 处、`requireSecondDocVerified` 调用点恰为 1 处 | R8（`docs/evidence/3161/R8-existing-order-exempt.txt`） |
| R9 结算页资格前置（H5 + weapp，单件 + 批量）：零押金无资格禁止提交并给原因；差额档无资格不展示拉杆 + 原因 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/src/i18n/locales/zh-CN.json`、`frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx` | `bash scripts/verify-3161.sh r9` | 修后 + Node 22 + `frontend-mobile` 依赖已装；fixture：资格接口返回 `id_photo_other_verified=false/true`、零押金乐器与差额乐器 | H5 + weapp（jsdom `render(` 真渲染） | 无资格时零押金单「提交」被拦截且出现「零押金租赁需先完成第二证件认证」、不发下单请求（H5 与 weapp 各一）；有资格时可提交；差额乐器无资格时不渲染「差额押金」拉杆且出现原因文案；`depositWaiver.js` 的 `REASON_COPY` 键集合无改动（归 #3172）；渲染零致命错误 | R9（`docs/evidence/3161/R9-checkout-render.txt`） |
| R10 核身页 / 编辑资料展示「证件已变更需重新核身」 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx` | `bash scripts/verify-3161.sh r10` | 修后 + Node 22；fixture：`/users/me` 返回 `identity_invalidated_at` 非空 + 未实名 / 已实名两种 | H5 + weapp（jsdom `render(` 真渲染） | 未实名 + 失效标记 → 出现「证件信息已变更，请重新完成实名核身」提示条；已实名 → 不出现；编辑资料页出现「证件已变更，需重新完成实名核身」提示 | R10（`docs/evidence/3161/R10-verify-render.txt`） |
| R11 文档口径同步（三份核心文档，仅本单自有段） | `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3161.sh r11` | 修后 | 文档 | 差额档资格（实名 + 第二证件已审核 + ≥2 担保人）、`40313`（仅差额档）、`/users/me` 失效字段、证件变更副作用、核身页失效提示均写入新口径；本单文档**不得**出现「zero 档走 40313」「零押金门槛由本单改写」的表述（归 #3171/#3173）；`40302` 未被登记为新门禁码 | R11（`docs/evidence/3161/R11-docs.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 用户 A：`face_verified=true`、正反面已有键、存在 `kind=registration status=pending` 批次；`POST /api/user/id-photo side=back`（新文件）。用户 B：正反面为空；`side=front` 首次上传。用户 C：已实名；`PUT /api/users/me` 带不同 `id_photo_front` | `UploadIDPhoto` / `UpdateCurrentUser`（真实 gin 路由） | `docs/evidence/3161/R1-upload-invalidate.txt`（逐行 `NAME=VALUE`） |
| R2 | 同 R1 的用户 A（替换完成后）；用户 D：已实名、证件未变更 | `CreateOrder` + `GetCurrentUser`（`POST /api/user/orders`、`GET /api/users/me`） | `docs/evidence/3161/R2-order-after-change.txt` |
| R3 | 用户 A2：已实名 + 正反面已有键，`DELETE /api/user/id-photo?side=front`；`side=back` 同例；用户 E：无照片删除 `side=front` | `DeleteIdPhoto` | `docs/evidence/3161/R3-delete-invalidate.txt` |
| R4 | 用户 F：`id_photo_other_verified=true` + 已有 `id_photo_other` 键，替换后删除；用户 G：第二证件为空首次上传 | `UploadIDPhoto` / `DeleteIdPhoto`（`side=other`） | `docs/evidence/3161/R4-second-doc-notify.txt` |
| R5 | 乐器 R：`deposit=500`、`deposit_reduced=200`；用户 A（`id_photo_other_verified=false`）：单件 0 担保人 / 单件 2 有效担保人 / 单件 `deposit_credit_path=internal` + 2 有效担保人 / 批量差额；用户 B（`true`）：2 有效担保人 / 0 担保人 | `CreateOrder` / `CreateBatchOrders`（`POST /api/user/orders`、`POST /api/user/orders/batch`） | `docs/evidence/3161/R5-reduced-tier-gate.txt`（逐行 `NAME=VALUE`） |
| R6 | 乐器 R（同 R5）；用户 K「已实名 + `id_photo_other_verified=true` + 2 有效担保人」带 `deposit_credit_path=internal`（单件 / 批量）；用户 L「已实名 + `false` + 2 有效担保人」批量 `internal`（#3171 R5-② 原用例） | `CreateOrder` / `CreateBatchOrders` + `deposit_waiver_3171_test.go` 原用例（`-run` 定向） | `docs/evidence/3161/R6-creditpath-fixed.txt` |
| R7 | 乐器 F：`deposit=6000`；用户 H 已实名 + 未认证第二证件（full）；用户 I：`credit_score=0`（full 无第二证件 / reduced 第二证件已认证 + 2 担保人 / reduced 无第二证件） | `CreateOrder` | `docs/evidence/3161/R7-full-tier-credit.txt` |
| R8 | 用户 J：已实名 + 生效中订单（复用 `setupRenewalOrder`）；先 `DELETE /api/user/id-photo?side=back`，再 `POST` 续期（`SetupWechatPayMock`） | `DeleteIdPhoto` → `ConfirmRenewal` | `docs/evidence/3161/R8-existing-order-exempt.txt` |
| R9 | 资格接口桩 `{eligible:false, id_photo_other_verified:false}` / `{...:true}`；零押金乐器结算页（`/checkout?id=…`、`/weapp-checkout`）与差额乐器结算页；批量结算（无 id + 购物车含零押金项） | `SingleCheckout` / `BatchCheckout`（H5 `pages/Checkout.jsx` + weapp `pages-weapp/Checkout.jsx`） | `docs/evidence/3161/R9-checkout-render.txt` |
| R10 | `/users/me` 桩：`{identity_invalidated_at:'2026-12-07T10:00:00Z', face_verified:false, id_verify_status:'uploaded', id_photo_front:'k', id_photo_back:'k'}` 与已实名对照 | `FaceVerify`（H5 `pages/face-verify` + weapp `pages-weapp/face-verify`）、`EditProfile`（weapp `pages-weapp/profile/edit`） | `docs/evidence/3161/R10-verify-render.txt` |
| R11 | 三份核心文档现行文本 + `api.md` 业务码区段 | `grep -n` 契约断言（`scripts/verify-3161.sh r11`） | `docs/evidence/3161/R11-docs.txt` |

### Assertions

- headers：每个产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- row count：R1=9 个整数 token；R2=7；R3=6；R4=5；R5=11；R6=5；R7=4；R8=5；R9=9；R10=4；R11=8。
- ID set：`UPLOAD_REPLACE_VERIFIED`、`UPLOAD_REPLACE_METHOD_NULL`、`UPLOAD_REPLACE_AT_NULL`、`UPLOAD_REPLACE_AUDIT`、`UPLOAD_REPLACE_PENDING_VOIDED`、`UPLOAD_REPLACE_NOTIFY`、`UPLOAD_REPLACE_REASON`、`UPLOAD_FIRST_NO_NOTIFY`、`PUT_PHOTO_CHANGE_VERIFIED`；`ORDER_AFTER_CHANGE_HTTP`、`ORDER_AFTER_CHANGE_CODE`、`ORDER_AFTER_CHANGE_NOT_VERIFIED`、`USERS_ME_NOT_VERIFIED`、`USERS_ME_INVALIDATED_AT`、`USERS_ME_INVALIDATION_REASON`、`USERS_ME_FIELD_ABSENT_VERIFIED`；`DELETE_FRONT_VERIFIED`、`DELETE_FRONT_AUDIT`、`DELETE_FRONT_NOTIFY`、`DELETE_FRONT_REASON`、`DELETE_MISSING_NO_NOTIFY`、`DELETE_BACK_VERIFIED`；`SECOND_DOC_REPLACE_VERIFIED`、`SECOND_DOC_REPLACE_NOTIFY`、`SECOND_DOC_DELETE_VERIFIED`、`SECOND_DOC_DELETE_NOTIFY`、`SECOND_DOC_FIRST_NO_NOTIFY`；`REDUCED_NO_DOC_CODE`、`REDUCED_NO_DOC_REASON`、`REDUCED_NO_DOC_ORDERS`、`REDUCED_NO_DOC_WITH_GUARANTORS_CODE`、`REDUCED_INTERNAL_SPOOF_CODE`、`REDUCED_BATCH_NO_DOC_CODE`、`REDUCED_BATCH_NO_DOC_ORDERS`、`REDUCED_WITH_DOC_CODE`、`REDUCED_DEPOSIT_YUAN`、`REDUCED_GUARANTOR_LINKS`、`REDUCED_MISSING_GUARANTOR_CODE`；`SINGLE_CREDITPATH_STORED_PAYSCORE`、`BATCH_CREDITPATH_STORED_PAYSCORE`、`CREDITPATH_FORCE_SITES`、`LEGACY_R5_FLIPPED_CODE`、`LEGACY_R5_FLIPPED_ORDERS`；`FULL_NO_DOC_CODE`、`FULL_NO_DOC_DEPOSIT_YUAN`、`CRED_ZERO_REDUCED_WITH_DOC_CODE`、`CRED_ZERO_REDUCED_NO_DOC_CODE`；`EXISTING_ORDER_ROW_UNCHANGED`、`EXISTING_ORDER_RENEWAL_CODE`、`EXISTING_ORDER_PAY_GATE_EXIT`、`IDENTITY_GATE_CALL_SITES`、`SECOND_DOC_GATE_CALL_SITES`；`CHECKOUT_ZERO_BLOCKED_H5`、`CHECKOUT_ZERO_BLOCKED_WEAPP`、`CHECKOUT_ZERO_REASON`、`CHECKOUT_ZERO_ALLOWED_WITH_DOC`、`CHECKOUT_REDUCED_HIDDEN_NO_DOC`、`CHECKOUT_REDUCED_REASON`、`CHECKOUT_BATCH_ZERO_BLOCKED`、`CHECKOUT_RENDER_FATAL`、`WAIVER_REASON_COPY_DIFF`；`FACEVERIFY_INVALIDATED_BANNER`、`FACEVERIFY_VERIFIED_NO_BANNER`、`EDITPROFILE_INVALIDATED_HINT`、`VERIFY_RENDER_FATAL`；`DOC_FEATURES_REDUCED_GATE`、`DOC_FEATURES_INVALIDATE`、`DOC_API_40313`、`DOC_API_USERS_ME_FIELDS`、`DOC_UI_REDUCED_GATE`、`DOC_UI_INVALIDATE_BANNER`、`DOC_NO_ZERO_CLAIM`、`DOC_40302_FREE`。
- language：`.go`/`.jsx` 注释与常量英文；用户可见文案中文（与既有页面一致），且与 `zh-CN.json` / `ERROR_CODE_MAP[40313]` 逐字一致。
- derived values：`UPLOAD_REPLACE_AUDIT` / `UPLOAD_REPLACE_NOTIFY` / `SECOND_DOC_*_NOTIFY` = 该用户对应行的**条数**；`REDUCED_NO_DOC_ORDERS` / `REDUCED_BATCH_NO_DOC_ORDERS` / `LEGACY_R5_FLIPPED_ORDERS` = 拒单后该用户订单数；`REDUCED_DEPOSIT_YUAN` = `orders.deposit` 元值；`REDUCED_GUARANTOR_LINKS` = 担保关系行数；`CREDITPATH_FORCE_SITES` = `grep -n "creditPath = models.DepositCreditPathPayscore" backend/handlers/user_rental.go | wc -l`；`IDENTITY_GATE_CALL_SITES` = `grep -c "requireIdentityForOrder(" backend/handlers/*.go | awk -F: '{s+=$NF} END {print s}'`；`SECOND_DOC_GATE_CALL_SITES` = 同法统计 `requireSecondDocVerified(`；`WAIVER_REASON_COPY_DIFF` = `git diff -U0 -- frontend-mobile/src/utils/depositWaiver.js | grep -c '^[+-].*REASON_COPY'`（期望 0：只新增函数，不改写该对象）；`CHECKOUT_*` = 断言命中/请求发生次数的二值化结果（0/1）。
- provenance：`# commit=` 取本单 `fix(issue-3161)` 提交；`dirty=false`（未跟踪的 evidence 产物不计）。
- negative（必须出现的「不该发生」证据）：
  - `UPLOAD_FIRST_NO_NOTIFY=1`、`DELETE_MISSING_NO_NOTIFY=1`、`SECOND_DOC_FIRST_NO_NOTIFY=1` —— 首次上传 / 无旧值删除不得产生失效与消息；
  - `USERS_ME_FIELD_ABSENT_VERIFIED=1` —— 已实名未变更用户的 `identity_invalidated_at` 必须为 NULL；
  - `REDUCED_NO_DOC_ORDERS=0`、`REDUCED_BATCH_NO_DOC_ORDERS=0` —— `40313` 拒单不得留下订单行；
  - `FULL_NO_DOC_CODE=20000` —— full 档不得被新门禁误伤；
  - `REDUCED_INTERNAL_SPOOF_CODE=40313`、`REDUCED_MISSING_GUARANTOR_CODE=40002` —— 客户端 `internal` 不能绕过、门禁顺序不得颠倒（第二证件先于担保人）；
  - `SINGLE_CREDITPATH_STORED_PAYSCORE=1`、`BATCH_CREDITPATH_STORED_PAYSCORE=1`、`CREDITPATH_FORCE_SITES=2` —— 客户端传值不得落库，固定点不得只剩一处；
  - `LEGACY_R5_FLIPPED_CODE=40313`、`LEGACY_R5_FLIPPED_ORDERS=0` —— #3171 R5-② 旧断言（`40301`）不得残留（翻转生效）；
  - `CRED_ZERO_REDUCED_NO_DOC_CODE=40313`、`CRED_ZERO_REDUCED_WITH_DOC_CODE=20000` —— 信用分不得成为本单门禁的判据；
  - `EXISTING_ORDER_ROW_UNCHANGED=1`、`EXISTING_ORDER_PAY_GATE_EXIT=0`、`IDENTITY_GATE_CALL_SITES=2`、`SECOND_DOC_GATE_CALL_SITES=1` —— 既存订单豁免与门禁面不扩张；
  - `CHECKOUT_ZERO_ALLOWED_WITH_DOC=1`、`CHECKOUT_RENDER_FATAL=0`、`VERIFY_RENDER_FATAL=0` —— 有资格不得被误拦、渲染不得崩；
  - `WAIVER_REASON_COPY_DIFF=0` —— 不得改写 `REASON_COPY`（该对象归 #3172）；
  - `DOC_NO_ZERO_CLAIM=0`、`DOC_40302_FREE=1` —— 本单文档不得宣告 zero 档口径、不得把新门禁登记成 `40302`。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R5 | runtime | httptest 生产路由 + 生产 handler + DB 落库断言（单件 + 批量） |
| R6 | runtime | httptest 生产路由（`credit_path` 落库断言）+ 源码固定点计数 + `-run` 定向跑 #3171 原用例 |
| R7 | runtime | httptest 生产路由 + 生产 handler（full / 信用分三例） |
| R8 | runtime | httptest 生产路由 + 续期链路（微信支付 mock）+ 源码调用点计数 |
| R9 | render | vitest + jsdom + `@testing-library/react` 真 `render(` 结算页两组件（H5 / weapp） |
| R10 | render | vitest + jsdom 真 `render(` 核身页（两平台壳）与编辑资料页 |
| R11 | static | 文档契约 grep 断言（无交互行为） |

（R1–R4 为 Go handler 集成用例，不在 UI 行判定范围。）

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3161.sh r1` | `docs/evidence/3161/R1-upload-invalidate.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `UPLOAD_REPLACE_VERIFIED=0`、`UPLOAD_REPLACE_METHOD_NULL=1`、`UPLOAD_REPLACE_AT_NULL=1`、`UPLOAD_REPLACE_AUDIT=1`、`UPLOAD_REPLACE_PENDING_VOIDED=1`、`UPLOAD_REPLACE_NOTIFY=1`、`UPLOAD_REPLACE_REASON=1`、`UPLOAD_FIRST_NO_NOTIFY=1`、`PUT_PHOTO_CHANGE_VERIFIED=0` | 首次上传也失效：`UPLOAD_FIRST_NO_NOTIFY` 变 0、`UPLOAD_REPLACE_AUDIT` 变 2 → 本行 FAIL；只改列不失效（旧行为）：`UPLOAD_REPLACE_VERIFIED` 变 1 → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3161.sh r2` | `docs/evidence/3161/R2-order-after-change.txt` | exit 0 + token 值相等 | `ORDER_AFTER_CHANGE_HTTP=403`、`ORDER_AFTER_CHANGE_CODE=40310`、`ORDER_AFTER_CHANGE_NOT_VERIFIED=1`、`USERS_ME_NOT_VERIFIED=1`、`USERS_ME_INVALIDATED_AT=1`、`USERS_ME_INVALIDATION_REASON=1`、`USERS_ME_FIELD_ABSENT_VERIFIED=1` | 未变更用户也带上失效字段：`USERS_ME_FIELD_ABSENT_VERIFIED` 变 0 → 本行 FAIL；换证后仍可下单：`ORDER_AFTER_CHANGE_CODE` 取 20000 → 本行 FAIL | dev |
| R3 | `bash scripts/verify-3161.sh r3` | `docs/evidence/3161/R3-delete-invalidate.txt` | exit 0 + token 值相等 | `DELETE_FRONT_VERIFIED=0`、`DELETE_FRONT_AUDIT=1`、`DELETE_FRONT_NOTIFY=1`、`DELETE_FRONT_REASON=1`、`DELETE_MISSING_NO_NOTIFY=1`、`DELETE_BACK_VERIFIED=0` | 删除不失效（旧行为）：`DELETE_FRONT_VERIFIED` 变 1 → 本行 FAIL；无照片删除也发消息：`DELETE_MISSING_NO_NOTIFY` 变 0 → 本行 FAIL | dev |
| R4 | `bash scripts/verify-3161.sh r4` | `docs/evidence/3161/R4-second-doc-notify.txt` | exit 0 + token 值相等 | `SECOND_DOC_REPLACE_VERIFIED=0`、`SECOND_DOC_REPLACE_NOTIFY=1`、`SECOND_DOC_DELETE_VERIFIED=0`、`SECOND_DOC_DELETE_NOTIFY=1`、`SECOND_DOC_FIRST_NO_NOTIFY=1` | 首次上传第二证件也发消息：`SECOND_DOC_FIRST_NO_NOTIFY` 变 0 → 本行 FAIL；替换后认证态仍为 true：`SECOND_DOC_REPLACE_VERIFIED` 变 1 → 本行 FAIL | dev |
| R5 | `bash scripts/verify-3161.sh r5` | `docs/evidence/3161/R5-reduced-tier-gate.txt` | exit 0 + token 值相等 | `REDUCED_NO_DOC_CODE=40313`、`REDUCED_NO_DOC_REASON=1`、`REDUCED_NO_DOC_ORDERS=0`、`REDUCED_NO_DOC_WITH_GUARANTORS_CODE=40313`、`REDUCED_INTERNAL_SPOOF_CODE=40313`、`REDUCED_BATCH_NO_DOC_CODE=40313`、`REDUCED_BATCH_NO_DOC_ORDERS=0`、`REDUCED_WITH_DOC_CODE=20000`、`REDUCED_DEPOSIT_YUAN=200`、`REDUCED_GUARANTOR_LINKS=2`、`REDUCED_MISSING_GUARANTOR_CODE=40002` | 担保人校验先于第二证件（顺序颠倒）：`REDUCED_NO_DOC_WITH_GUARANTORS_CODE` 取 40002 → 本行 FAIL；无第二证件放行（旧行为）：`REDUCED_NO_DOC_CODE` 取 20000 → 本行 FAIL；`deposit_credit_path=internal` 绕过门禁：`REDUCED_INTERNAL_SPOOF_CODE` 取 20000 → 本行 FAIL | dev |
| R6 | `bash scripts/verify-3161.sh r6` | `docs/evidence/3161/R6-creditpath-fixed.txt` | exit 0 + token 值相等 | `SINGLE_CREDITPATH_STORED_PAYSCORE=1`、`BATCH_CREDITPATH_STORED_PAYSCORE=1`、`CREDITPATH_FORCE_SITES=2`、`LEGACY_R5_FLIPPED_CODE=40313`、`LEGACY_R5_FLIPPED_ORDERS=0` | 批量仍按客户端值落库：`BATCH_CREDITPATH_STORED_PAYSCORE` 变 0 → 本行 FAIL；#3171 R5-② 旧断言未翻转：`LEGACY_R5_FLIPPED_CODE` 取 40301 → 本行 FAIL；固定点只剩单件：`CREDITPATH_FORCE_SITES` 变 1 → 本行 FAIL | dev |
| R7 | `bash scripts/verify-3161.sh r7` | `docs/evidence/3161/R7-full-tier-credit.txt` | exit 0 + token 值相等 | `FULL_NO_DOC_CODE=20000`、`FULL_NO_DOC_DEPOSIT_YUAN=6000`、`CRED_ZERO_REDUCED_WITH_DOC_CODE=20000`、`CRED_ZERO_REDUCED_NO_DOC_CODE=40313` | full 档被新门禁误伤：`FULL_NO_DOC_CODE` 取 40313 → 本行 FAIL；信用分重新成为判据（`CRED_ZERO_REDUCED_WITH_DOC_CODE` 取 40301 或 40313）→ 本行 FAIL | dev |
| R8 | `bash scripts/verify-3161.sh r8` | `docs/evidence/3161/R8-existing-order-exempt.txt` | exit 0 + token 值相等 | `EXISTING_ORDER_ROW_UNCHANGED=1`、`EXISTING_ORDER_RENEWAL_CODE=20000`、`EXISTING_ORDER_PAY_GATE_EXIT=0`、`IDENTITY_GATE_CALL_SITES=2`、`SECOND_DOC_GATE_CALL_SITES=1` | 换证后续期被拦：`EXISTING_ORDER_RENEWAL_CODE` 变 403 → 本行 FAIL；在支付/续期链路新增门禁：`IDENTITY_GATE_CALL_SITES` 变 3 或 `SECOND_DOC_GATE_CALL_SITES` 变 2 → 本行 FAIL | dev |
| R9 | `bash scripts/verify-3161.sh r9` | `docs/evidence/3161/R9-checkout-render.txt` | exit 0 + token 值相等（vitest `render(` + `screen`/`fireEvent` 断言） | `CHECKOUT_ZERO_BLOCKED_H5=1`、`CHECKOUT_ZERO_BLOCKED_WEAPP=1`、`CHECKOUT_ZERO_REASON=1`、`CHECKOUT_ZERO_ALLOWED_WITH_DOC=1`、`CHECKOUT_REDUCED_HIDDEN_NO_DOC=1`、`CHECKOUT_REDUCED_REASON=1`、`CHECKOUT_BATCH_ZERO_BLOCKED=1`、`CHECKOUT_RENDER_FATAL=0`、`WAIVER_REASON_COPY_DIFF=0` | 只写文案不拦提交：`CHECKOUT_ZERO_BLOCKED_H5` 变 0 → 本行 FAIL；无资格仍渲染差额拉杆：`CHECKOUT_REDUCED_HIDDEN_NO_DOC` 变 0 → 本行 FAIL；改写了 `REASON_COPY`（归 #3172）：`WAIVER_REASON_COPY_DIFF` 变 1 → 本行 FAIL | dev |
| R10 | `bash scripts/verify-3161.sh r10` | `docs/evidence/3161/R10-verify-render.txt` | exit 0 + token 值相等（vitest `render(` + `screen` 断言） | `FACEVERIFY_INVALIDATED_BANNER=1`、`FACEVERIFY_VERIFIED_NO_BANNER=1`、`EDITPROFILE_INVALIDATED_HINT=1`、`VERIFY_RENDER_FATAL=0` | 已实名也显示「证件已变更」：`FACEVERIFY_VERIFIED_NO_BANNER` 变 0 → 本行 FAIL；提示条只写在注释里未渲染：`FACEVERIFY_INVALIDATED_BANNER` 变 0 → 本行 FAIL | dev |
| R11 | `bash scripts/verify-3161.sh r11` | `docs/evidence/3161/R11-docs.txt` | exit 0 + token 值相等 | `DOC_FEATURES_REDUCED_GATE=1`、`DOC_FEATURES_INVALIDATE=1`、`DOC_API_40313=1`、`DOC_API_USERS_ME_FIELDS=1`、`DOC_UI_REDUCED_GATE=1`、`DOC_UI_INVALIDATE_BANNER=1`、`DOC_NO_ZERO_CLAIM=0`、`DOC_40302_FREE=1` | 只改代码不改文档：任一 `DOC_*` 变 0 → 本行 FAIL；本单文档越界宣告 zero 档口径：`DOC_NO_ZERO_CLAIM` 变 1 → 本行 FAIL | dev |

## Artifact Provenance

- 产物清单（与 `### Evidence Contract` 一一对应，全部落在 `docs/evidence/3161/`）：
  - `docs/evidence/3161/R1-upload-invalidate.txt`
  - `docs/evidence/3161/R2-order-after-change.txt`
  - `docs/evidence/3161/R3-delete-invalidate.txt`
  - `docs/evidence/3161/R4-second-doc-notify.txt`
  - `docs/evidence/3161/R5-reduced-tier-gate.txt`
  - `docs/evidence/3161/R6-creditpath-fixed.txt`
  - `docs/evidence/3161/R7-full-tier-credit.txt`
  - `docs/evidence/3161/R8-existing-order-exempt.txt`
  - `docs/evidence/3161/R9-checkout-render.txt`
  - `docs/evidence/3161/R10-verify-render.txt`
  - `docs/evidence/3161/R11-docs.txt`
- 首行 provenance 由 `verify_lib_provenance 3161` 写入：`# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`dirty=true` 的产物不得作为 PASS 依据（`verify_lib_finish` 判红）。
- 末行为 `RESULT: PASS` / `RESULT: FAIL`；token 与合同不一致必须 FAIL。
- `docs/evidence/3161/evidence.json` 的 `build` 字段 schema：evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 证据在 fix commit 之后生成；禁止改 `evidence.json` 的 `build`/`commit` 冒充新证据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 失效语义：替换/删除 **已存在的**第一证件 = 失效；**首次上传不算变更**；同图重传算变更（不做同图判定） | Owner（正文决策 1/6） | 已锁定：决策锁定 1 与 6 | — |
| D2 业务码：Issue 建议 `40302`，但 `middleware.RequireSiteManager` 已占用（`backend/middleware/iam.go:458-462`、`:789`，未登记进 api.md）；改 **`40313`**，**仅用于差额（reduced）档**；zero 档固定走 #3171 的 `40301` | Architect（本计划） | 锁定：`grep -rhoE "4031[0-9]" backend --include='*.go' \| sort \| uniq -c` 现为 40310/40311/40312（无 40313）；`zero` 的码由 #3171 D2 锁定为 40301 | 若 Owner 要求 `40302`，须先迁移 middleware 既有码（另立 Issue），本单不阻塞 |
| D3 差额档判据：只看 `users.id_photo_other_verified == true`（不读请求字符串、不读 `credit_score`）；`zero` 档判据（乐器全额押金 ≤ 0）与资格由 #3171 负责 | Architect + Owner 决策 3 | 锁定：R5 单件/批量/`internal` 三路一致 | 若 Owner 要求 zero 也由本单判，回 Architect 补计划（与 #3171 冲突） |
| D4 R2「前端跳核身页」的口径：**不引入全局跳转**，按 `#3004`/`#3005` 既有裁决——40310/40313 由调用点以**可关闭对话框**展示原因，用户确认后主动前往核身页/编辑资料，并保留 `pending_orders` 暂存 | Owner（`docs/spec/api/api.md:611` 与 `docs/spec/ui/ui.md:1718` 已冻结） | 锁定：`api.md:611`「前端不得因 40310 触发全局跳转」优先于 Issue 正文的简述 | 若要求强制跳转，属核心文档口径翻转，另立 Issue |
| D5 错误码表：只补 mobile `ERROR_CODE_MAP[40313]`；PC 不登记（PC 无顾客下单调用点，与既有 `40312` 仅 mobile 登记同例） | Architect | 锁定：`frontend-pc/src/services/errorMessages.js` 无 `40312` 先例 | 若审计要求两端一致，另开对齐单 |
| D6 系统消息触发面：仅「该侧原本已有照片」的替换/删除发消息；首次上传不发（避免注册流程噪音） | Architect（Owner 决策 1/2 的落地口径） | 锁定：R1/R3/R4 负例 token 固定该行为 | — |
| D7 与 `#3162`（退役第二证件类型/介绍信）的重叠：Rev 2 后两单共同文件仅 `user_rental.go` / `Checkout.jsx` / `depositWaiver.js` / 两份文档（`deposit_waiver.go` 已移出本单，归 #3171）。**Owner 正文明确「无先后依赖」**，故不声明阻塞依赖；后落地者 rebase `origin/develop`，冲突时以「类型/介绍信退役」与「第二证件已审核门禁」两条口径并存为准 | Architect / 实施者 | 锁定：两单判据只用 `id_photo_other_verified`（均不删除该列） | 若先落地本单后又与 #3162 冲突无法并存，回 Architect 补计划 |
| D8 选择器告警：`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:L`、`WARN:CHECK_CAP dropped=...` | Architect | 已记录；未选中模块按 `SKIP:CHECK_NOT_SELECTED`，核心文档一致性用内联逐行比对 | — |
| D9 「服务端固定 `creditPath=payscore`（单件 + 批量一致）」**归本单**（Owner 决策锁定 5），并由此翻转 #3171 R5-② 断言（`40301` → `40313`） | Owner（决策 5）+ Architect（跨单裁定） | 锁定：R6 三个 token（两处落库 + 固定点计数） | 若 Owner 决定把固定策略交给 #3171，则本单删除 §4 与 R6，且 #3171 需新 revision 补该要求（本单不再翻转其断言） |
| D10 合并顺序 `#3170 → #3171 → #3161 → #3166`：本单 `## Dependencies: #3171`（硬依赖），#3166 已把本单列为硬前置 | Architect | 锁定：R6 需读取 #3171 新增的 `deposit_waiver_3171_test.go`；两单同改 `user_rental.go` 的 zero/reduced 区段 | 若 #3171 长期被 #3170 的人工回执阻塞，本单按 `holdon` 停放（`work_deps` 自动恢复），不得删依赖绕过 |

## Out of Scope

- 不改表结构（不加哈希列、不加失效时间列）；不做「同图」判定；不做运营手动放行。
- 不改支付 / 续期 / 归还 / 结算 / 维修 / 申诉 / 退款链路（既存订单一律豁免，仅以 R8 证明未受影响）。
- **zero 档门槛与 `backend/handlers/deposit_waiver.go` 整文件归 #3171**：本单不新增 zero 门禁、不改资格四条、不删信用分/类型限制（Rev 1 的「信用分短路」方案作废）。
- 不删除 `internal` 内部免押分支与 `checkDepositWaiverEligibility` 的 `40301` 语义（历史/旧客户端兼容；删除属独立清理单）；本单只把 `creditPath` 固定为 payscore，使其在下单链路不可达。
- 不恢复「用户申请把全额押金减免为 0」；不改 `zero` 档以外档位的支付分评测流程（`#2980` 已收口）。
- 不补 PC 端 `ERROR_CODE_MAP[40313]`（D5）；不做 weapp 真机视觉验收（R9/R10 只到 jsdom 渲染层）。
- 前端 `depositWaiver.js` 的 `REASON_COPY` 文案改写、评测页隐藏与入口（`#3172`）不在本单；payscore 专文判定表（`docs/topics/wechat/wechat-payscore-deposit-waiver.md`）由 #3171/#3173 改写。
- 第二证件类型/介绍信退役（`#3162`）、上传错误可见性（`#3160`）、`kind=identity` 复审批次回流（`#3166`）不在本单；不为 #3166 预留任何代码。

## Cross-Issue Coordination（同批 hunk 归属与合并顺序，Architect 裁定）

| Issue | 关系 | 裁定 |
|---|---|---|
| `#3170` | 上游（上游的上游） | 评测停用开关；`status:waitForConfirm`（人工回执中）。本单不依赖其代码，但 `#3171` 依赖它。 |
| `#3171` | **硬前置**（见 `## Dependencies`） | `deposit_waiver.go`（资格四条 / 删信用分 / 删类型限制）与 **zero 档 `40301` 门禁**归它；本单只保留 **reduced 档 `40313`**。本单需其 `deposit_waiver_3171_test.go` 才能翻转 R5-②。 |
| `#3166` | 下游 | Rev 2 已把本单列为硬前置；它会在本单 `invalidatePrimaryIdentity(...)` 之后**紧邻追加一行** `requeueIdentityReview(...)`（5 处）。本单不需为它预留代码，但其 `Dependencies` 未满足时它 HOLD。 |
| `#3172` | 并行（不同对象） | `depositWaiver.js` 的 `REASON_COPY` 文案与评测入口隐藏归它；本单只在同一文件**新增** `secondDocVerifiedOf`，R9 以 `WAIVER_REASON_COPY_DIFF=0` 反证不争同一对象。 |
| `#3173` | 并行（不同段落） | 文档同步：`zero` 档门槛、评测停用口径归它；本单只改与本单语义直接相关的段落（差额档资格、`40313`、失效副作用、`/users/me` 字段）。后落地者 rebase，冲突时两段口径并存。 |
| `#3162` | 并行（`rejected`，待 fixreview） | 退役第二证件类型/介绍信；共同文件仅 `user_rental.go` / `Checkout.jsx` / `depositWaiver.js` / 两份文档，Owner 正文明确「无先后依赖」。 |

**合并顺序：`#3170 → #3171 → #3161 → #3166`**（`#3172`/`#3173` 在 #3161 之后按各自依赖落地）。
理由：`#3171` 与 `#3161` 同改 `user_rental.go` 的 zero/reduced 分支区段，且本单 R6 需翻转 `#3171` 新增的用例；两者并行落地会产生「同一断言两次翻转」与 hunk 冲突。

## Dependencies

- #3171

### Workload

- Size: L
- Basis: 20 个实现/测试/文档文件（后端 5 + 后端测试 3 + 前端 8 + 文档 3 + runner 1）+ 11 条证据行 + 11 个 evidence 产物 + 一条新增业务码（`40313`，API 契约）+ 跨端渲染证据 + 一条跨单断言翻转；无 migration、无跨仓库依赖（Rev 2 相对 Rev 1：移除 `deposit_waiver.go` 与 payscore 专文，新增 `deposit_waiver_3171_test.go`）
- Confidence: medium

### Files（变更文件清单）

- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/identity_gate.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/identity_invalidate_3161_test.go`
- `backend/handlers/deposit_waiver_3171_test.go`
- `backend/handlers/payscore_path_2332_test.go`
- `frontend-mobile/src/utils/depositWaiver.js`
- `frontend-mobile/src/services/errorMessages.js`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/i18n/locales/zh-CN.json`
- `frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx`
- `docs/spec/features.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-3161.sh`
- `docs/evidence/3161/plan.md`
- `docs/evidence/3161/evidence.json`
- `docs/evidence/3161/pre-ready-3161.json`
- `docs/evidence/3161/R1-upload-invalidate.txt`
- `docs/evidence/3161/R2-order-after-change.txt`
- `docs/evidence/3161/R3-delete-invalidate.txt`
- `docs/evidence/3161/R4-second-doc-notify.txt`
- `docs/evidence/3161/R5-reduced-tier-gate.txt`
- `docs/evidence/3161/R6-creditpath-fixed.txt`
- `docs/evidence/3161/R7-full-tier-credit.txt`
- `docs/evidence/3161/R8-existing-order-exempt.txt`
- `docs/evidence/3161/R9-checkout-render.txt`
- `docs/evidence/3161/R10-verify-render.txt`
- `docs/evidence/3161/R11-docs.txt`

*Model: DeepSeek V4.1 Flash 1017*


