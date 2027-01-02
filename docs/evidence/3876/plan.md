## Accepted Plan (Rev 1)

Issue: #3876 — [Requirement][Identity] 实名认证流程重整：五态与租赁门禁、合并审核（行级接受/拒绝+理由）、删除/拒绝级联、审核会话 Token CAS
Checks-Index: v1
Tags: enhancement, status:todo, size:L, identity, backend, pc, mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:L,identity,review" --files "backend/handlers,frontend-pc/src/pages,frontend-mobile/src/pages,docs/spec,database/migrations" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/api-path-check.md` / `prompts/checks/frontend-diag.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:L` / `identity` / `review`（流程/领域标签，不是 checks 模块名；登记于 Decision Lock D9，不静默忽略）。
> * `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（`frontend-ui-interaction-check`/`render-smoke-check` 由 R5/R6 的真实 DOM/`render(` 渲染测试承担；`i18n-scan` 由 R1 文档文案锚点 + R6 文案断言承担；`presentation-contract` 无新增 section/export/label 体系；其余为流程/契约类，本计划以 `api-path-check` 的既有端点核对与 Decision Lock 承担）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期、渲染与构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读 `docs/blog.md` 近期上下文。
> * `[Core Update Required]`：是（涉及核心文档 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/spec/features.md` / `docs/cases/h5-weapp-differences.md` / `docs/cases/id-photos.md`，见 `## Core Update`；文档先行，第一个 commit 完成）。

## 0. 现状核对（只读，baseline `origin/develop` @ `fe892b0ea`，含 `b11bcca83` 定稿用例）

| # | 事实（可复现） | 位置 | 与目标语义的差距 |
|---|---|---|---|
| F1 | 目标语义权威章节「实名认证流程重整（2027-01-01 定稿，待实施；目标语义）」已合入 `origin/develop`；旧章节仍并存（#2311 独立 second_doc、#3166/#3836 identity、#3548 队列按 kind 分行、#3825 第二证件独立审批前置） | `docs/cases/id-photos.md` 新章节（约 L587+）；旧段 `L313-585` | 实施前必须清理旧冲突段落并同步 API/UI/features/h5-weapp 文档 |
| F2 | `POST /api/user/id-photo` 上传第二证件时自动创建 `kind=second_doc` pending 批次，并在响应中返回「第二证件照已提交审核」；上传第一证件替换时只做 `invalidatePrimaryIdentity` | `backend/handlers/user_onboarding.go:103-313`（`UploadIDPhoto`，second_doc 分支 230-300）；`backend/handlers/identity_lifecycle.go:69-110` | 上传应只保存草稿；只有显式提交（或已认证后上传第二证件）才创建会话；第一证件失效必须级联撤销第二证件认证并取消相关会话 |
| F3 | `POST /api/user/face-capture` 创建模式直接写入 `status=pending` 的 `face_capture_batches` 行（唯一索引 `(user_id, kind) WHERE status='pending'`），因此上传自拍即伪装进入审核中 | `backend/handlers/face_capture.go:51-207`；`backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql` | 需要「上传草稿」与「显式提交创建唯一合并会话」分离；同用户至多一个 pending 会话（不按 kind 双开） |
| F4 | 注册完成与第一证件审核通过时 `ensureSecondDocBatch` 自动创建独立 `second_doc` pending | `backend/handlers/registration_helpers.go:139,150-166,519-522`；`backend/handlers/face_review.go:866-869` | 合并审核后旧自动独立会话入口必须移除；第二证件随本次合并会话或已认证后上传自动建会话 |
| F5 | 队列按 pending batch 一行一条，`kind` 区分配置对象；审核接口 `POST /api/admin/face-review/:batchId` 采用单一 `action=approve|reject`，无 `session_token` 校验；并发写入为 `db.Begin()` 后无条件 `Updates` | `backend/handlers/face_review.go:454-595,650-1075` | 需要同用户聚合合并会话、行级 `接受/拒绝/保留` 结果矩阵、`session_token` 打开与条件原子 CAS、409 会话失效零写入 |
| F6 | 删除/替换/管理员删除/管理员上传/`PUT /api/users/me` / `PUT /api/admin/user-management/:id` 各自实现一部分失效逻辑；删除第二证件保留 `id_photo_other_type`（#3823），删除第一证件时不清 `id_photo_other_verified`、不取消合并会话 | `backend/handlers/user_onboarding.go:357-484,525-760`；`backend/handlers/user_staff.go:2700-3045`；`backend/handlers/user_management.go:120-230`；`backend/handlers/identity_lifecycle.go:69-140` | 需要统一级联 helper：删除/替换任一证件、管理员路径、身份信息变更均清除 Token、撤销第二证件认证、取消/降级会话、按 3827 清媒体；审核中删除第二证件降级身份证-only |
| F7 | 五态派生现有 5 值（none/uploaded/pending_review/rejected/verified）但下单门禁与免押文案未区分「场景1/2 禁止所有租赁」与「场景3/4 完整押金可租、零/差额押金禁止」；第二证件 pending 文案可能落入「未提供」；`checkSecondDocVerified` 只查 `id_photo_other_verified` | `backend/handlers/face_verify_status.go:78-247`；`backend/handlers/identity_gate.go:16-103`；`backend/handlers/deposit_waiver.go:48-140`；`backend/handlers/user_rental.go:440-455,651,764,1235,1383` | 需要唯一派生 `identity_scenario` + 门禁/文案分层；场景 3/4 保留完整押金可租；场景 5 零/差额押金放行 |
| F8 | 移动端 `EditProfile`/`VerifyWarningBar`/`FaceVerify` 按旧 `id_verify_status` 与旧第二证件独立审核文案；上传自拍即显示「已提交，等待审核」 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:209-246,470-630`；`frontend-mobile/src/components/VerifyWarningBar.jsx:1-80`；`frontend-mobile/src/pages/FaceVerify.jsx:383-740`；`frontend-mobile/src/components/FaceCaptureUploader.jsx:140-260` | 需要五场景状态/文案/跳转、上传/提交分离与提交 CTA；第二证件审核中不得显示「未提供」 |
| F9 | PC 审核队列/对话框为旧「通过/拒绝 + 驳回叠框」；无「合并认证对象」与行级 `接受/拒绝`、`保留/拒绝`、`确认/取消`；无打开审核会话/Token 失效刷新 | `frontend-pc/src/pages/admin/face-review/index.jsx:53-135,185-280,430-480`；`frontend-pc/src/components/FaceReviewModals.jsx:150-494`；`frontend-pc/src/utils/faceReviewCheck.js`；`frontend-pc/src/services/api.js:729-736` | 必须改为合并会话队列与行级审核对话框，确认携带 `session_token`；409 提示刷新 |
| F10 | 存量旧 `registration`/`identity`/`second_doc` pending 可并存（唯一索引按 kind）；`id_photo_other_verified=true` 但 `face_verified=false` 或照片缺失无审核快照的违例行未修复；migration 最大版本 `20261230003` | `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql`；`backend/database/db.go`；`backend/database/migrations/` | 需要版本顺延迁移：归一化旧会话、修复不变量（保留审计与通知）、替换唯一索引为同用户单 pending；保留 #3827 审核后删除快照豁免 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 五场景与门禁（1/2 禁所有；3/4 完整押金可租、零/差额禁；5 正常） | D1：新增唯一派生 `identity_scenario` + `identity_substate`（2a/2b/2c）并接入 `GET /api/users/me`；`CheckIdentityForOrder`、`checkDepositWaiverEligibility`、`requireSecondDocVerified` 按场景分层；R2 后端定向测试 + R6 前端文案/警告条渲染 |
| 上传/提交分离与唯一合并会话 | D2：`POST /api/user/face-capture` 只建/更新 `draft` 批次，不产生 pending；新增 `userOptionalAuth.POST("/user/identity/submit")` 显式提交；`UploadIDPhoto` 仅草稿（已认证后上传第二证件例外自动建第二证件会话）；合并会话 `includes_second_doc` 标记；R3 后端测试 |
| 合并审核队列与 PC 行级对话框（接受/拒绝/保留、理由、确认/取消、禁用条件、结果矩阵） | D4：队列一行一用户合并会话、最左「认证对象」标签；新增 `authRequired.POST("/admin/face-review/:batchId/open")` 返回 `session_token`；改造既有 `POST /api/admin/face-review/:batchId` 为确认接口（`session_token` + 行级 decisions）；R5 真实 DOM 测试覆盖完整交互与结果矩阵；R3 断言服务端结果矩阵 |
| 删除/替换/审核中变更级联清理 | D3：统一 `identity_lifecycle.go` 级联 helper，覆盖用户/管理员上传删除替换、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`；合并审核中删第二证件降级身份证-only；删/拒第一证件级联撤销第二证件认证并保留第二证件照未认证；R4 后端矩阵测试 |
| 审核会话 Token CAS 原子性 | D4：`review_session_token_hash`/`review_session_expires_at`/`reviewer_id`；`OpenSession` 生成随机 Token（TTL 15 分钟）并覆写旧 Token；确认事务内 `UPDATE ... WHERE id=? AND user_id=? AND status='pending' AND review_session_token_hash=? AND review_session_expires_at>now()` 要求 RowsAffected==1 后才写结果；Token 失效返回 409/40904 零写入；所有材料变更/打开/确认/过期清 Token；R3 并发/CAS 测试（影响行数断言） |
| 存量迁移 + 不变量修复 + 文档同步 | D5：迁移 `20270102001` 归一化旧 pending、修复 `id_photo_other_verified` 违例、替换唯一索引、审计与通知；D0 文档先行清理旧冲突段落；R1 静态文档锚点，R4 迁移测试 |
| 通知/审计/拒绝理由与 #3827 媒体清理 | D4：确认事务内写行级快照/`face_review_approve|reject` 审计、按对象发送通知；复用 `identity_media_purge_tasks` 按结果矩阵决定清理/保留；保留审核后删除快照豁免（`face_verified`/`id_photo_other_verified` 不因清照片回退） |

## Core Update

> `[Core Update Required]`：文档先行（第一个 commit，仅文档，无任何 `.go`/`.jsx` 变更），再改代码与证据。目标语义唯一权威 = `docs/cases/id-photos.md`「实名认证流程重整（2027-01-01 定稿，待实施；目标语义）」。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 旧 `#2311` 审核分离、`#3548` 队列按 kind、`#3166`/`#3836` 回流、旧第二证件独立 pending 与审核语义 | 更新 `GET /api/users/me` 五场景字段（`identity_scenario`/`identity_substate`/第二证件状态）与租赁门禁字段/文案；`POST /api/user/id-photo` 上传仅草稿（已认证后上传第二证件自动建会话）；`POST /api/user/face-capture` 返回 `draft`、`POST("/user/identity/submit")` 显式提交；新增 `POST("/admin/face-review/:batchId/open")` 与改造 `POST /api/admin/face-review/:batchId` 的行级 decisions、`session_token` CAS、409/40904 业务码、结果矩阵与清理/保留；删除/替换级联与队列降级；存量迁移/不变量修复；清理旧 `registration`/`identity`/`second_doc` 独立审核/回流段落 | API 契约与后端状态机、前端、审计唯一权威 |
| `docs/spec/ui/ui.md` | `L869-947` 旧第二证件照/独立审核；`L1116-1119` 队列按 kind 分行与旧通过/驳回弹窗；旧五态文案 | 更新五场景用户侧状态/文案/跳转（含 2a/2b/2c、审核文案不得写「未提供」）；上传与显式提交分离；PC `/face-review` 合并会话队列「认证对象」标签（`身份证和【第二证件类型名称】`/`身份证`）与行级审核对话框（接受/拒绝、拒绝理由、身份证拒绝→第二证件 `保留/拒绝`、确认/取消、禁用条件、409 刷新提示）；删除/替换确认与状态回退 | UI 规格仍写旧双会话/独立 second_doc 弹窗，与目标交互冲突 |
| `docs/spec/features.md` | `L20` 仍写「注册完成即幂等创建独立 `second_doc` 批次；注册核身只处理实名，第二证件由独立复审处理，二者互不影响」 | 实名认证五场景与下单门禁（完整押金 vs 零/差额押金）；合并认证会话、上传/提交分离、删除/替换级联、第二证件不扩大至完整押金、Token CAS；移除独立 `second_doc` 会话/`identity` 回流旧口径 | 功能规格需反映 Owner 2027-01-01 定稿语义 |
| `docs/cases/h5-weapp-differences.md` | 未登记本次流程重整差异 | 核对 H5 ↔ weapp 是否产生新可接受差异；明确两端共享 `EditProfile`/`FaceVerify`/`VerifyWarningBar` 的行为等价断言；如出现真分歧先登记收敛 Issue #2172 | 跨端强制同步要求 |
| `docs/cases/id-photos.md` | 新目标章节已存在，但前文旧段落仍写 #2311/#3166/#3518/#3562 的双会话/独立 second_doc/identity 回流/删除保留类型 | 清理与 2027-01-01 新章节冲突的旧段落并将旧章节标注为历史兼容（仅保留存量只读口径与 #3827 清理+快照豁免）；保留单一权威目标语义；补充删除第二证件清除类型、上传草稿、Token CAS、迁移规则 | 用例文档权威目标语义，必须保留单一权威口径 |

## 变更设计（实现前锁定）

### D0 文档先行（第一个 commit）

依次更新 5 个核心文档（`docs/cases/id-photos.md` → `docs/spec/api/api.md` → `docs/spec/ui/ui.md` → `docs/spec/features.md` → `docs/cases/h5-weapp-differences.md`），清理旧冲突条款并写明以下唯一口径：
- 五场景优先级与门禁矩阵；`identity_scenario` 派生规则（`face_verified=true` 不因 #3827 清照退回场景1；`id_photo_other_verified=true` 在审核后快照有效）。
- 上传草稿/显式提交/自动第二证件会话边界；合并会话队列聚合与认证对象标签。
- 行级审核对话框控制项、禁用条件、结果矩阵、拒绝理由分类（身份证 5 类、第二证件 2 类）。
- 删除/替换/管理员路径统一级联与审核中降级；Token 生命周期（TTL 15 分钟、打开覆写、确认成功清除、`取消`仅清前端、显式释放如实现必须匹配 Token）。
- 存量迁移规则与 `id_photo_other_verified` 修复口径（仅审核前/未认证态要求照片齐全；审核后按快照字段与状态字段保持）。
- 错误码：新增 `40904` 会话失效（统一文案「证件材料已变化或审核会话已被其他窗口接管，请刷新后重试」）。

### D1 统一派生与租赁门禁（`backend/handlers/face_verify_status.go` / `identity_gate.go` / `deposit_waiver.go` / `user_staff.go`）

- 新增 `IdentityScenario` 派生（唯一判定，优先级命中即停；同时输出旧 `id_verify_status` 保持兼容）：
  1. 场景1：`!face_verified` 且（身份证正/反任一缺失 或 最近有效人脸会话为真实驳回且照片已按规则清除）；第二证件照保留但 `id_photo_other_verified=false`。
  2. 场景2：`!face_verified` 且身份证正反面齐：`2a` 无有效待审会话且未驳回（已上传未提交/草稿）；`2b` 存在待审合并/人脸会话（含 draft 含未完整视频仍属 2a，pending 为 2b）；`2c` 真实驳回。
  3. 场景3：`face_verified=true` 且第二证件未提交/未认证且无待审/驳回记录（`id_photo_other` 空且第二证件状态 `none`/未提交；删除后类型清空）。
  4. 场景4：`face_verified=true` 且第二证件已提交未认证（`second_doc` pending、真实 rejected、或 `id_photo_other` 非空且 `!verified`；文案区分审核中/驳回，**不得**写「未提供」）。
  5. 场景5：`face_verified=true` 且 `id_photo_other_verified=true`（审核后照片已清理仍为 5；不变量要求仅审核前/未认证态满足照片齐全）。
- `GET /api/users/me` 新增 `identity_scenario`（1..5）、`identity_scenario_substate`（`""|2a|2b|2c`）、`identity_scenario_copy`（前端统一文案键）与第二证件状态派生字段；保留 `id_verify_status`/`id_verify_reject_reason`/`id_photo_other_status`/`id_photo_other_reject_reason` 兼容。
- 门禁：
  - `CheckIdentityForOrder`：场景 1/2 禁止所有新租赁（40310 `need_identity`，`data.reasons` 含 `no_id_photo`/`not_verified`/`id_review_pending`/`id_review_rejected`；场景 2b 文案「实名认证审核中，请等待审核通过后再下单」）；场景 3/4/5 放行完整押金（标准押金档）。
  - 零押金/差额押金：`checkDepositWaiverEligibility` + `requireSecondDocVerified` 仅场景 5 放行；场景 3 返回 `40301`/`40313` 并提示缺少第二证件照（请上传并选择类型），场景 4 pending 文案「第二证件照审核中，请等待审核通过」，rejected 文案「第二证件照审核未通过，请重新提交」，均不得写「未提供」；保留 `deposit_waiver.go` 既有 `user_not_found`/fail-closed。
- 不变量：任何主证件失效/删除/替换/拒绝后，同事务置 `id_photo_other_verified=false`（第二证件照片保留未认证）并取消/降级相关会话；审核后快照字段（`face_verified`、`id_photo_other_verified`、拒绝原因）不因媒体清理回退。

### D2 上传/提交分离与草稿批（`face_capture.go` / `user_onboarding.go` / `identity_review_session.go` / `registration_helpers.go` / `registration_session.go`）

- `face_capture_batches.status` 新增 `draft`（不做 pending 唯一约束成员）；迁移把未提交的旧 pending 归一化时按会话规则处理（见 D5）。
- `POST /api/user/face-capture`：
  - 创建模式不再写 `pending`：每用户至多一个活跃 `draft`（事务内查找最新 draft，存在则复用 batch_id，不存在则新建 `status='draft'`；旧的活跃 pending 人脸会话若存在则取消并清 Token，理由 `已重新提交`）。
  - 追加模式（`batch_id`）允许当前用户 `status='draft'` 或兼容旧 `pending`（旧 pending 追加时清 Token 并退回 draft）；image/video 仍存 `face_captures/{userID}/{batchID}/` 与 `media_assets`。
  - 响应 `status` 返回 `draft`；`VideoSaved` 语义保持，失败不静默（已有 `video_saved=false`）。
- `POST("/user/identity/submit")`（`userOptionalAuth`，handler `SubmitIdentityReview`）：
  1. 身份：`EnsureLocalUser`/`GetUserID`；用户 `face_verified=true` 时返回 `40903`「已完成实名认证」。
  2. 校验 `id_photo_front`/`id_photo_back` 非空（否则 `40002`「请先上传身份证正反面照片」）；取当前用户最新 `draft` 批次且至少含 image 媒体（否则 `40002`「请先完成人脸采集」）。
  3. 单事务：取消同用户所有旧 pending 会话（`rejected` + 自动作废 reason `已重新提交`，保留历史与审计）；将 draft 批次更新为 `status='pending', kind='registration', includes_second_doc=<id_photo_other 非空且 !id_photo_other_verified>, submitted_at=now, review_* = NULL`；若已有旧 `second_doc` pending 则一并以原因 `merged_into_primary_review` 取消（保留第二证件照片随合并会话审核）。
  4. 唯一 pending 约束由 DB 部分唯一索引兜底；冲突返回 `40900` 并事务回滚零写入。
  5. 返回 `{batch_id, status:"pending_review", includes_second_doc, scenario:2, scenario_substate:"2b"}`。
- `POST /api/user/id-photo`：
  - `side=front|back`：只保存草稿/替换；替换或清除走 D3 级联（失效、级联第二证件、取消会话、清 Token、审计/通知、旧媒体清理）；首次上传不产生 pending 会话；响应不再暗示审核中（`照片已上传`）。
  - `side=other`：仍要求身份证正反面齐或 `face_verified=true`、类型必填；保存照片与类型、置 `id_photo_other_verified=false`、取消/更新对应旧会话并清 Token；仅当 `face_verified=true` 时自动创建唯一 `kind='second_doc'` pending 会话（先取消旧 second_doc pending，再建新 pending，无需要用户再次提交），否则仅存草稿，不建 pending。
- 注册完成/注册会话（`registration_helpers.go` / `registration_session.go`）：移除 `ensureSecondDocBatch` 在注册完成时自动建批；照片转入 `users` 后等待用户完成人脸并显式提交；`RequeueSecondDocBatches` 只对 `face_verified=true`、第二证件照片存在且未认证用户幂等建 `second_doc` pending（不违反单 pending 约束）。
- 前端 `FaceVerify.jsx` / `FaceCaptureUploader.jsx`：上传自拍/视频完成后不再自动宣称已提交；显示明确「提交认证」按钮调用 `POST("/user/identity/submit")`；`GET /api/user/face-capture/status` 的 `latest_batch` 支持 draft（含 `has_image`/`has_video` 用于恢复面板）。

### D3 统一删除/替换/审核中级联（`identity_lifecycle.go` / `user_onboarding.go` / `user_staff.go` / `user_management.go` / `user_management_idcard.go`）

新增共享事务 helper（同事务、失败显式回滚、不静默）：
- `clearReviewTokenTx(tx, userID)`：`UPDATE face_capture_batches SET review_session_token_hash=NULL, review_session_expires_at=NULL, review_opened_at=NULL WHERE user_id=? AND status='pending'`。
- `invalidatePrimaryIdentityTx(tx, userID, tenantID, side, verb, verifiedBefore)`：保留既有 `face_verified=false/face_verify_method=nil/face_verified_at=nil`、撤销 pending 人脸批次、`identity_invalidated` 审计；叠加：`id_photo_other_verified=false`（保留第二证件照/类型）；取消/降级所有 pending 会话（主证件删除/替换取消；清 Token）；删除关联人脸/自拍媒体（交给 3827 purge 任务/同步删除，标记媒体清理）；写通知。
- `onSecondDocWriteTx`（上传/替换/删除，用户与管理员共用）：
  - 删除：清 `id_photo_other`、`id_photo_other_type`、`intro_letter_url`、`id_photo_other_verified=false`；**清除类型**（新目标语义，翻转 #3823 保留类型旧断言）；若存在 pending 合并会话（`includes_second_doc=true` 且含身份证审核）则降级 `includes_second_doc=false`、保留人脸/身份证材料、清 Token；若仅 `second_doc` pending 则取消（`secondDocDeletedRejectReason`）；不触碰主证件认证态（除非主证件本未认证）；写审计/通知；#3825 D17 保留正面清理规则保留。
  - 替换（用户/管理员上传）：清旧第二证件媒体/置 `id_photo_other_verified=false`；若主证件未认证仅草稿；若主证件已认证：取消旧待审第二证件会话并自动创建新 pending `second_doc` 会话（清 Token，新会话待审核）；若合并会话 pending 则保留 pending（`includes_second_doc=true`）并清 Token，审核员需刷新重开。
- 合并审核中删除证件：
  - 删除第二证件 → 降级身份证-only（会话仍 pending、`includes_second_doc=false`、队列认证对象变「身份证」、Token 清空，旧窗口确认 409 零写入）。
  - 删除身份证任一面 → 取消会话（rejected + 自动作废 reason `identity_primary_deleted`，加入 `faceBatchAutoRejectReasons`）、清对应照片、删除人脸/自拍、保留第二证件照未认证、清 Token、场景1。
- 无证件变更的重复清除仍按既有幂等行为保留；有未归还租赁时删除身份证照维持 #3561 守卫（409/40900 零副作用）。
- 覆盖入口：`DELETE /api/user/id-photo`、`POST /api/user/id-photo`（替换）、`POST /api/admin/user-management/:id/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`（照片键实际变化/清空）、`PUT /api/admin/user-management/:id`（照片值实际变化，同值 no-op 保留）、`POST /api/user/face-capture`（重新上传人脸）、`POST("/user/identity/submit")`。所有路径复用 helper，禁止旁路。
- 删除/替换触发的旧媒体清理统一走 `identity_media_purge_tasks`（#3827）或同步删除；失败保留任务重试、不静默。

### D4 合并审核会话、队列与 Token CAS（`face_review.go` / `face_review_session.go` / `models.go` / `main.go`）

- `face_capture_batches` 新增列（模型 + migration）：`includes_second_doc boolean not null default false`、`review_session_token_hash varchar(64)`、`review_session_expires_at timestamptz`、`reviewer_id varchar(255)`、`review_opened_at timestamptz`、`primary_decision varchar(16)`、`second_doc_decision varchar(16)`、`primary_reject_code varchar(40)`、`primary_reject_reason text`、`second_doc_reject_code varchar(40)`、`second_doc_reject_reason text`。待审状态仍为 `pending`；唯一约束改为 `(user_id) WHERE status='pending'`（替换旧 `(user_id, kind)` 索引）。
- 队列 `GET /api/admin/face-review/queue`：每用户合并 pending 会话一行（DB 索引保证唯一）。`faceReviewItem` 增加 `includes_second_doc`、`second_doc_type`、`second_doc_type_label`、`review_target`（`身份证和【第二证件类型名称】`/`身份证`/第二证件类型；历史空类型「第二证件（未指定类型）」）；`id_photos` 按会话内容返回身份证正反面与（如包含）第二证件照；`second_doc_waiting_first_doc` 旧等待态不再产生（D5 迁移取消非法 second_doc pending）；队列素材过滤仍按实际有效素材。
- `authRequired.POST("/admin/face-review/:batchId/open", FaceReviewHandler.OpenSession)`：
  - 校验平台权限（`SysPermUserUpdate`，与现有审核路由同组）；查找 `status='pending'` 且属于当前有效会话的批次（含材料检查）；
  - 生成 32 字节 `crypto/rand` 随机 Token（hex），存 `sha256(token)`、`review_session_expires_at=now+15m`、`reviewer_id=operatorID`、`review_opened_at=now`；条件 `UPDATE ... WHERE id=? AND status='pending'`（并发打开时后写覆写旧 Token）；返回一次性 `session_token`、`expires_at` 与完整审核数据（primary 正反面/自拍照片+视频/已采录信息、`includes_second_doc`、第二证件照+类型只读、`submitted_at`）。
  - 队列记录/打开失败返回 404/409 明确错误；Token 明文绝不落库/日志/产物。
- 确认接口 `POST /api/admin/face-review/:batchId`（保留路径，改造请求体与事务）：
  - 请求体：`{ session_token, primary:{decision:"accepted"|"rejected", real_name?, id_card_no?, id_card_expire?, id_card_authority?, id_card_address?, reject_code?, reason?}, second_doc?:{decision:"accepted"|"rejected"|"retained", reject_code?, reason?}, name_matches_id_card }`。
  - 校验顺序：JSON/字段（40002）→ 事务内 CAS（见下）→ 会话材料/用户现状校验（失败 409/40904 回滚零写入）→ 行级决策组合与拒绝理由校验（40002 回滚零写入）。
  - **CAS（强制）**：事务内第一条写为条件更新
    `UPDATE face_capture_batches SET review_session_token_hash=NULL, review_session_expires_at=NULL WHERE id=? AND user_id=? AND status='pending' AND review_session_token_hash=? AND review_session_expires_at > now()`
    使用 `sha256(session_token)` 比对；**`RowsAffected` 必须恰为 1** 才继续；为 0 一律回滚并返回 HTTP 409 `{"code":40904,"message":"证件材料已变化或审核会话已被其他窗口接管，请刷新后重试","data":{"reasons":["review_session_stale"]}}`，零写入（批次/用户/媒体/审计/通知均不变）。禁止先 SELECT 校验后无条件 UPDATE。
  - 事务内随后读取用户行（`FOR UPDATE` 或同事务最新状态），按会话 `includes_second_doc` 与结果矩阵写结果、清理/保留媒体、更新用户认证态、写 `audit_logs`（action 仍为 `face_review_approve`/`face_review_reject`，snapshot 增 `primary_decision`、`second_doc_decision`、行级 `reject_code`/`reject_reason`、`includes_second_doc`、`media_purge` 摘要；不写原始 key）与 `notifications` 行；提交后同步调用 `PurgeIdentityMediaByTask`。
  - 结果矩阵（服务端唯一权威）：
    1. 身份证接受 + 第二证件接受：`face_verified=true`/manual/now + 实名 5 项（未采录必填，已采录复用；`name_matches_id_card=true` 必填）；`id_photo_other_verified=true`；清身份证正反面+第二证件照+人脸/自拍视频；场景5；双通知。
    2. 身份证接受 + 第二证件拒绝（填第二证件 2 类理由）：`face_verified=true` + 实名；`id_photo_other_verified=false`、清第二证件照（保留类型供重提）；清身份证正反面+人脸/自拍；场景3；身份通过通知 + 第二证件驳回通知。
    3. 身份证接受 + 无第二证件：同 1 仅身份证或场景3（无第二证件则 `id_photo_other` 空，场景3）；清身份证正反面+人脸/自拍；通知实名通过。
    4. 身份证拒绝（填身份证 5 类理由）+ 第二证件保留：`face_verified=false`、清身份证正反面+人脸/自拍；保留 `id_photo_other` 与类型但 `id_photo_other_verified=false`；场景1；通知身份证驳回。
    5. 身份证拒绝 + 第二证件拒绝（分别填写各自理由）：清身份证正反面+第二证件照+人脸/自拍，`face_verified=false`/`id_photo_other_verified=false`；场景1；分别通知身份证驳回与第二证件驳回。
    6. 身份证拒绝 + 无第二证件：清身份证正反面+人脸/自拍；场景1；通知身份证驳回。
  - 拒绝理由沿用现行：身份证 `name_mismatch|id_photo_unclear|selfie_mismatch|id_expired|other`（仅 other 必填备注）与文案；第二证件 2 类（沿用 `secondDocRejectCodeText`）；同时拒绝分别填写并分别落审计/通知。`取消` 仅前端清本地 Token，服务端 Token 保留至 TTL 或下次打开覆写（不提供显式释放接口，或若实现必须 `WHERE token_hash=?` 匹配才清）。
  - 清理与不变量：`face_verified`/`id_photo_other_verified`/拒绝原因不因清理回退（#3827）；后续主证件失效按 D3 级联；`id_photo_other_verified=true` 仅在 `face_verified=true` 且审核快照有效或第二证件审核通过后成立。
  - 历史 `GET /api/admin/face-review/history` 保留既有字段并新增行级决策/拒绝理由只读展示；旧 `action` 客户端请求不再支持（返回 40002 要求 `session_token` + decisions）——既有测试按「被翻转的既有断言」更新。

### D5 存量迁移与启动归一化（`backend/database/migrations/20270102001_identity_review_merged_3876.{up,down}.sql` / `backend/database/db.go` / `backend/main.go`）

- 迁移版本 `20270102001_identity_review_merged_3876`（严格大于当前最大 `20261230003`；不改动已合并迁移）。up：
  1. 新增 D4 全部列（`IF NOT EXISTS`）。
  2. 归一化 pending 批次并写 `audit_logs`：
     - 旧 `kind='identity'` pending → `rejected`（固定 reason `identity_review_legacy_cancelled`）。
     - 同用户多条 pending：优先保留 `kind='registration'` 为合并会话；若存在第二证件照且未认证则 `includes_second_doc=true`；其余 `second_doc` pending 以 `merged_into_primary_review` 取消；仅 `second_doc` pending 且 `face_verified=false` → 以 `second_doc_requires_primary` 取消（保留第二证件照片未认证）；仅 `second_doc` pending 且 `face_verified=true` → 保留并置 `includes_second_doc=true`。
     - 空素材 pending 以 `faceReviewEmptyMaterialRejectReason` 取消。
     - 每条被改批次插 `audit_logs`（action `identity_review_migration`，details 含 batch_id/user_id/from_status/to_status/reason，不含原始 key）。
  3. 修复不变量：`id_photo_other_verified=true` 但 `face_verified=false`，或 `id_photo_other` 为空且不存在已通过的第二证件审核记录（`face_capture_batches.kind='second_doc' AND status='approved'` 或 `audit_logs` 审核通过快照）→ 置 `false` 并写 `audit_logs action=identity_other_invariant_repaired`；保留 #3827 审核后已清照但快照有效的合法行。
  4. 删除旧索引 `uq_face_capture_batches_user_kind_pending`，创建 `uq_face_capture_batches_user_pending ON face_capture_batches(user_id) WHERE status='pending'`（前置归一化保证不冲突）。
  5. `backend/database/db.go` 的 `defaultMigrationArtifacts` 登记版本 `20270102001` 的全部新列；`FaceCaptureBatch` 已在 `modelsToValidate`（若新增模型则同步登记，本计划不新增模型）。
- down：删除新唯一索引、恢复旧 `(user_id, kind) WHERE status='pending'` 索引（若数据冲突先显式失败提示）、删除新增列；数据变更不可逆但保留审计记录。
- 启动 `NormalizeIdentityReviewSessions(db)`（`backend/main.go` 在 `Withdraw*` 同位置调用）：幂等重放归一化规则（覆盖运行时/未迁移脏数据），为迁移审计中的受影用户发送一次通知（`ntype=id_verify`，按 audit 行幂等标记），失败返回 FATAL 不启动（不静默）。

### D6 PC 审核对话框（`frontend-pc/src/pages/admin/face-review/index.jsx` / `components/FaceReviewModals.jsx` / `utils/faceReviewCheck.js` / `services/api.js`）

- `services/api.js`：`openReviewSession(batchId)` 调用 `POST("/admin/face-review/:batchId/open")`；`review(batchId, payload)` 调用既有确认端点并携带 `session_token`。错误处理识别 `40904` 提示刷新。
- 队列：待审核表格一行一个合并会话（不再按 kind 拆行）；最左「认证对象」列使用 `review_target`/`includes_second_doc`：同时含身份证与第二证件显示 `身份证和【第二证件类型名称】`（如「身份证和学生证」）；仅身份证显示「身份证」；仅第二证件显示其类型；`data-testid="queue-review-target"` 保留。行内唯一操作「开始审核」按钮调用 open 会话接口取得 `session_token` 并打开对话框；打开失败/409 提示刷新队列。
- 审核对话框（重写 `FaceReviewModals.jsx` 为受控合并审核组件）：
  - 顶部素材区：本次认证照/自拍照片 + 视频；其下身份证正反面行（左侧正面/反面竖排，右侧第一行 `接受 / 拒绝`）；第二证件行仅当会话 `includes_second_doc=true` 时出现（左侧第二证件照 + 类型只读，右侧无信息表单）。
  - 身份证「接受」→ 下方显示身份证信息表单（5 项：真实姓名、身份证号、有效期、签发机关、住址；既有已采录只读/未采录必填规则与宽松校验；姓名一致确认勾选框）；身份证「拒绝」→ 切换为身份证拒绝理由表单（5 类，仅 other 必填原因）。
  - 第二证件行：身份证「接受」时显示 `接受 / 拒绝`（拒绝切换第二证件 2 类理由表单）；身份证「拒绝」时切换为 `保留 / 拒绝`（清除之前选择；保留=照片保留认证态未认证，拒绝=切换第二证件拒绝理由表单）。
  - 底部仅 `确认 / 取消`：取消关闭对话框、清前端本地 Token、零写库/零清照/零状态变化；确认禁用条件：身份证未选择或信息/理由校验不通过、或第二证件行存在且未明确选择接受/拒绝/保留；通过时提交 `{session_token, primary, second_doc, name_matches_id_card}`；409/40904 时提示「证件材料已变化或审核会话已被其他窗口接管，请刷新后重试」，关闭并刷新队列（旧窗口不可重试旧 Token）。
  - 审核历史/详情保留行级决策只读展示（既有字段兼容）。
- 既有 `frontend-pc/tests/faceReviewStart-3826.test.mjs` / `faceReviewCheck-*.test.mjs` / `faceReviewSecondDoc-3604.test.mjs` 按新对话框翻转；新增 `frontend-pc/tests/identityReviewMerged-3876.test.mjs` + 真实 DOM 脚本 `scripts/verify-3876-pc-ui.mjs`（esbuild + headless Chromium，真实点击/输入/禁用/取消/409 断言）。

### D7 移动端五场景与提交分离（`EditProfile.jsx` / `FaceVerify.jsx` / `FaceCaptureUploader.jsx` / `VerifyWarningBar.jsx` / Checkout/OrderDetail/Profile）

- `EditProfile.jsx`：按 `GET /api/users/me` 新字段 `identity_scenario`/`identity_scenario_substate` 呈现五场景：场景1「证件照不齐」→ 补全全部证件（第二证件照保留但未认证）；场景2a 已上传未提交人脸→进入实名认证；2b「认证处理中」不可重复提交；2c 驳回→原因+清照后回 1；场景3 提示补传第二证件照并选择类型（完整押金可租，零/差额押金不可）；场景4 显示第二证件照及类型、审核中/需重提（完整押金可租，零/差额押金禁止；**不得**显示「未提供」）；场景5 显示已认证。删除第二证件后清除类型（与后端一致）；删除/替换/审核中变更刷新状态与提示。
- `FaceVerify.jsx` / `FaceCaptureUploader.jsx`：上传自拍/视频仅存草稿（status draft），显示「提交认证」显式按钮调用 `POST("/user/identity/submit")`；提交前检查身份证正反面、人脸照片已上传；提交成功才展示待审核；恢复面板支持 draft 的 `has_image`/`has_video`；沿用 H5/weapp 跨端导航与 Taro 组件，不新增原生 HTML 交互控件。
- `VerifyWarningBar.jsx`：接受 `scenario`/`substate`/`second_doc_status`（并兼容旧 `status` 属性回退）：场景1/2 显示阻断文案，2b 显示处理中文案且不可重复提交；场景3/4 在 checkout/order 提示完整押金可租但零/差额押金需第二证件认证（pending 显示审核中，不写「未提供」）；场景5 不显示警告。Checkout/OrderDetail 传入新字段。
- `Profile.jsx` / `pages-weapp/Profile.jsx`：场景徽标/文案按五场景统一（保留兼容旧字段回退）；H5 与 weapp 共享逻辑，`h5-weapp-differences.md` 登记等价断言。

### D8 证据 runner（`scripts/verify-3876.sh` / `scripts/verify-3876-pc-ui.mjs`）

- 统一 `source scripts/verify-lib.sh` + provenance + `verify_lib_finish 3876`；token 唯一源为下方 `## Evidence Contract`；重命令经 `heavy-run.sh --scope host` 单条执行（定向测试/构建，禁止全量 `go test ./...` 作为合同行）；Weapp/H5 构建 fresh dist（清空 dist 前先备份？按既有 runner 约定清理 `dist-weapp`）；wxml 原生标签探针排除 `base.wxml`；Chromium 缺失 exit 2 不判 PASS。
- 证据产物按 R1–R6 各 1 份，首行 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`；负例 token 必须使对应行 FAIL。

## 被翻转的既有断言（语义变更，必须同批修改）

| 文件:位置/用例 | 旧期望 | 新期望 | 依据 |
|---|---|---|---|
| `backend/handlers/face_capture_1790_test.go`（POST face-capture 建 pending） | 上传自拍后立即产生 `pending` 批次、进入 `pending_review` | 上传只产生 `draft`；`id_verify_status` 保持 `uploaded`/2a；显式提交后才 pending | 目标语义 §2 上传/提交分离 |
| `backend/handlers/face_capture_second_doc_3328_test.go`（ensureSecondDocBatch 与 pending 人脸共存） | 允许同用户 `registration` + `second_doc` 两个 pending；`ensureSecondDocBatch` 建独立批次 | 同用户至多一个 pending；注册完成/审核通过不自动建独立 second_doc；第二证件随合并会话或已认证后上传自动建单会话 | 目标语义 §1/§2；新唯一索引 |
| `backend/handlers/face_review_1791_test.go` / `face_review_*.test.go`（直接 approve/reject 无 Token） | `POST /api/admin/face-review/:batchId` 直接 `{action:approve|reject}` 成功 | 需先 `POST("/admin/face-review/:batchId/open")` 取 `session_token`，确认携带行级 decisions；缺/错 Token 409/40904 零写入 | 目标语义 §5 Token CAS |
| `backend/handlers/face_review_kind_3548_test.go`（队列按 kind 分行） | 同用户 registration/second_doc 两行、第二证件行仅返回第二证件照 | 合并 pending 会话一行、`review_target` 按包含内容展示；`includes_second_doc` 控第二证件行素材 | 目标语义 §3 队列聚合 |
| `backend/handlers/identity_invalidate_3161_test.go` / `id_photo_delete_3561_test.go` / `id_photo_reset_3517_test.go` | 删除/替换主证件保留 `second_doc` pending 且 `id_photo_other_verified` 不变 | 同事务 `id_photo_other_verified=false`（第二证件照保留未认证）、取消/级联 pending 会话、清 Token；删除第二证件清除 `id_photo_other_type` | 目标语义 §1 不变量/§4 删除替换 |
| `backend/handlers/second_doc_interaction_3823_test.go`（删除保留类型） | 删除第二证件保留 `id_photo_other_type` | 删除第二证件清除照片与类型；仅驳回保留类型供重提（如目标未要求清除） | 目标语义 §4 删除第二证件清除类型（覆盖 #3823 保留类型） |
| `backend/handlers/second_doc_first_doc_gate_3825_test.go` / `second_doc_requeue_1921_test.go` / `face_second_doc_autobatch_2435_test.go` | 第一证件未认证时也可存在/审核独立 second_doc pending；requeue 无条件建 second_doc | 第一证件未认证不得存在独立 second_doc pending（迁移取消/合并）；第二证件等待态由合并会话承载；requeue 仅 `face_verified=true` 且已上传第二证件 | 目标语义 §1/§2 身份证第一前提 |
| `backend/handlers/deposit_waiver_3171_test.go` / `identity_gate_test.go` / `face_verify_second_doc_3314_test.go`（文案/门槛） | 第二证件 pending/缺照统一「未提供/未认证」；场景3/4 可能被当作未认证统一拦截 | 五场景分层：场景1/2 全禁；场景3/4 完整押金放行、零/差额禁；场景4 pending 文案「第二证件照审核中」不得出现「未提供」；场景5 放行 | 目标语义 §1 表格 |
| `frontend-pc/tests/faceReviewStart-3826.test.mjs` 等 PC 旧对话框断言 | 旧「通过/拒绝」双按钮 + 驳回叠框 + 无 Token | 新合并对话框「接受/拒绝、保留/拒绝、确认/取消」+ open 会话 + 409 刷新提示；旧源码断言改为新控件/接线 | 目标语义 §3 |
| `frontend-mobile/scripts/page-smoke/second-doc-*` / `face-verify-resume-3491.test.jsx` / `edit-profile-resume-3605.test.jsx` / `id-photo-purged-3827.test.jsx` | 上传自拍即 pending；旧五态/「未提供」文案；第二证件等待第一证件独立入口 | draft + 显式提交；五场景文案/跳转；场景4 pending 不写「未提供」；保留 #3827 清理后快照显示 | 目标语义 §1/§2/§7；#3827 兼容 |

## Dependencies

**依赖**: 无

拓扑序：D0 文档（commit 1）→ D1/D5 模型/迁移（含 `20270102001`、schema 工件登记）→ D2 状态派生/门禁与草稿提交 → D3 级联生命周期 → D4 合并会话/Token CAS/队列确认 → D6 PC 对话框 → D7 移动端 → D8 证据 runner/证据。
前置事实：定稿提交 `b11bcca83`、媒体清理规则、PC 行内单审核按钮、重传重核身规则、在租删除守卫、已有订单不追溯语义均已在 baseline `fe892b0ea`，本单保持并通过后端/R5/R6 回归断言。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 文档先行、核心文档与旧冲突条款清理 | `docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3876.sh r1` | fix commit 后干净工作树；5 个文档已更新目标语义与冲突清理 | 文档/规格 | 5 文档含目标章节/五场景/合并会话/Token CAS/级联/文案锚点；旧独立 second_doc/identity 回流/旧队列分行冲突条款被清理或标注历史兼容；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_CORE_UPDATE_OK=1` `R1_OLD_CONFLICT_CLEANED=1`；负例：缺任一文档/锚点或保留旧冲突并列 → 归零 | `bash scripts/verify-3876.sh r1` → `docs/evidence/3876/R1-docs-sync.txt` |
| R2 五场景派生与租赁门禁（完整押金 vs 零/差额） | `backend/handlers/face_verify_status.go`、`backend/handlers/identity_gate.go`、`backend/handlers/deposit_waiver.go`、`backend/handlers/user_staff.go`、`backend/handlers/identity_scenario_3876_test.go`、`backend/handlers/identity_gate_test.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3876.sh r2` | Go 定向测试 + 生产 handler 入口（`GetCurrentUser`/`CheckIdentityForOrder`/`checkDepositWaiverEligibility`/`requireSecondDocVerified`） | 后端 | `R2_SCENARIO_TESTS_PASS=1` `R2_SCENARIOS=5` `R2_SCENARIO1_BLOCKS_ALL=1` `R2_SCENARIO2_BLOCKS_ALL=1` `R2_SCENARIO3_FULL_OK=1` `R2_SCENARIO3_REDUCED_BLOCK=1` `R2_SCENARIO4_FULL_OK=1` `R2_SCENARIO4_REDUCED_BLOCK=1` `R2_SCENARIO5_ALL_OK=1` `R2_PENDING_COPY_NO_MISSING=1`；负例：场景1/2 下单被放行、场景3/4 完整押金被拦、场景4 pending 文案含「未提供」→ 对应 token 归零/测试失败 | `bash scripts/verify-3876.sh r2` → `docs/evidence/3876/R2-backend-scenario-gate.txt` |
| R3 上传/提交分离、合并会话、队列聚合、行级结果矩阵与 Token CAS | `backend/handlers/face_capture.go`、`backend/handlers/identity_review_session.go`、`backend/handlers/face_review_session.go`、`backend/handlers/face_review.go`、`backend/models/models.go`、`backend/main.go`、`backend/handlers/identity_review_session_3876_test.go`、`backend/handlers/identity_review_testutil_3876_test.go`、`backend/handlers/face_review_1791_test.go`、`backend/handlers/face_review_name_check_3298_test.go`、`backend/handlers/face_review_reject_reason_3547_test.go`、`backend/handlers/face_review_kind_3548_test.go`、`backend/handlers/face_review_media_purge_3827_test.go`、`backend/handlers/face_capture_second_doc_3328_test.go`、`backend/handlers/second_doc_first_doc_gate_3825_test.go`、`backend/handlers/second_doc_interaction_3823_test.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/second_doc_requeue_1921.go` | `bash scripts/verify-3876.sh r3` | Go handlers 定向测试 + DB 并发/CAS（真实 Postgres fixture；条件更新 RowsAffected 断言）+ 行级决策矩阵 | 后端 | `R3_REVIEW_TESTS_PASS=1` `R3_UPLOAD_NO_SESSION=1` `R3_SUBMIT_SINGLE_SESSION=1` `R3_MERGED_AUDIT_DIALOG=1` `R3_TOKEN_CAS_ROWS1=1` `R3_STALE_TOKEN_ZERO_WRITE=1` `R3_CONCURRENT_OPEN_OLD_FAIL=1` `R3_DELETE_DURING_REVIEW_FAIL=1` `R3_TOKEN_EXPIRED_FAIL=1` `R3_TOKEN_CLEARED_ON_SUCCESS=1` `R3_ROW_DECISION_MATRIX_OK=1` `R3_REJECT_PURGE_KEEP_RULES_OK=1`；负例：上传即建 pending、陈旧 Token 写入成功、并发旧 Token 不失败、审核中删除照片后确认仍成功、过期 Token 成功、成功后 Token 残留、拒绝后保留被拒照片 → 对应 token 归零/测试失败 | `bash scripts/verify-3876.sh r3` → `docs/evidence/3876/R3-backend-session-cas.txt` |
| R4 删除/替换/管理员/审核中级联与存量迁移/不变量修复 | `backend/handlers/identity_lifecycle.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_management.go`、`backend/handlers/user_management_idcard.go`、`backend/handlers/identity_review_cascade_3876_test.go`、`backend/database/migrations/20270102001_identity_review_merged_3876.up.sql`、`backend/database/migrations/20270102001_identity_review_merged_3876.down.sql`、`backend/database/db.go`、`backend/database/identity_review_3876_test.go` | `bash scripts/verify-3876.sh r4` | Go handlers/database 定向测试 + migration 文本/工件断言 + 迁移归一化 fixture（旧 pending、违例不变量、审计/通知） | 后端/数据库 | `R4_CASCADE_TESTS_PASS=1` `R4_DELETE_PRIMARY_CASCADE=1` `R4_OTHER_DOC_RETAINED_UNVERIFIED=1` `R4_MERGED_DELETE_OTHER_DOWNGRADE=1` `R4_SECOND_ONLY_DELETE_CANCEL=1` `R4_ADMIN_SAME_CASCADE=1` `R4_PUT_RESET_SAME_CASCADE=1` `R4_MIGRATION_NORMALIZED=1` `R4_INVARIANT_REPAIRED=1` `R4_MIGRATION_ARTIFACTS_OK=1` `R4_MIGRATION_AUDIT_NOTIFY=1`；负例：删除/替换主证件未撤销第二证件认证或未取消会话、审核中删第二证件仍保留第二证件行、管理员路径绕过 token 清理、迁移仍允许双 pending/保留违例不变量、缺 down/未登记工件 → 对应 token 归零/测试失败 | `bash scripts/verify-3876.sh r4` → `docs/evidence/3876/R4-backend-cascade-migration.txt` |
| R5 PC 合并审核队列/行级对话框交互与 PC 构建 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/src/utils/faceReviewKind.js`、`frontend-pc/src/services/api.js`、`frontend-pc/tests/identityReviewMerged-3876.test.mjs`、`frontend-pc/tests/faceReviewStart-3826.test.mjs`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`frontend-pc/tests/faceReviewCheck-3547.test.mjs`、`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`、`frontend-pc/tests/faceReviewWiring-3298.test.mjs`、`scripts/verify-3876-pc-ui.mjs` | `bash scripts/verify-3876.sh r5` | esbuild + headless Chromium 真实点击/输入/禁用/取消/409 断言 + ESLint + fresh vite build | PC 前端 | `R5_PC_DOM_TESTS_PASS=1` `R5_QUEUE_AGGREGATED=1` `R5_TARGET_LABEL_BOTH=1` `R5_PRIMARY_ACCEPT_FORM=1` `R5_PRIMARY_REJECT_REASON=1` `R5_SECOND_SWITCH_RETAIN_REJECT=1` `R5_CONFIRM_DISABLED_RULES=1` `R5_CANCEL_ZERO_SIDE_EFFECT=1` `R5_RESULT_MATRIX_OK=1` `R5_STALE_TOKEN_UI_409=1` `R5_PC_LINT_UNDEF=0` `R5_PC_BUILD_EXIT=0`；负例：队列两行/目标错显、无行级选择仍可确认、取消发请求、409 不刷新/不提示、ESLint no-undef 非 0、构建失败 → 对应 token 归零/非期望值 | `bash scripts/verify-3876.sh r5` → `docs/evidence/3876/R5-pc-review-ui.txt` |
| R6 移动端五场景文案/提交分离/H5+weapp 渲染与构建探针 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/src/components/VerifyWarningBar.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/identity-review-3876.test.jsx`、`frontend-mobile/scripts/page-smoke/verify-warning-scenarios-3876.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`、`frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx` | `bash scripts/verify-3876.sh r6` | vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM（H5 与 weapp 平台 mock 两分支）；ESLint；fresh `build:weapp` + wxml 原生标签探针；fresh `build:h5` | 移动端 H5 + weapp | `R6_MOBILE_RENDER_PASS=1` `R6_SUBMIT_SEPARATE_CTA=1` `R6_SCENARIO_COPY_OK=1` `R6_PENDING_NO_MISSING_TEXT=1` `R6_WX_WXAPP_EQUIV=1` `R6_WXAPP_NATIVE_TAGS=0` `R6_BUILD_WEAPP_EXIT=0` `R6_BUILD_H5_EXIT=0` `R6_ESLINT_UNDEF=0`；负例：上传即显示待审核、场景4 出现「未提供」、缺提交 CTA、H5/weapp 任一分支渲染失败、wxml 命中原生 HTML 交互标签、构建失败、ESLint no-undef 非 0 → 对应 token 归零/非期望值 | `bash scripts/verify-3876.sh r6` → `docs/evidence/3876/R6-mobile-review-ui.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 5 文档锚点 grep + 文件计数 + 旧冲突清理负例静态断言；无 UI 行为声称 |
| R2 | static | Go 定向测试（生产入口 `GetCurrentUser`/`CheckIdentityForOrder`/`checkDepositWaiverEligibility`/`requireSecondDocVerified`）+ 编译冒烟；定向 `go test ./handlers -run 'TestIdentityScenario|TestIdentityGate|TestDepositWaiver' -count=1` |
| R3 | static | Go handlers 定向测试（Postgres fixture；`OpenSession` + 条件更新 CAS RowsAffected + 行级决策矩阵 + purge/audit/notify；并发/过期/删除竞态）+ 编译冒烟；定向 `go test ./handlers -run 'TestIdentityReview|TestFaceCapture|TestFaceReview' -count=1` |
| R4 | static | Go handlers/database 定向测试（级联矩阵、迁移 up/down 文本、`modelsToValidate`/`defaultMigrationArtifacts` 断言、归一化/不变量修复/审计通知）+ 编译冒烟；定向 `go test ./handlers -run 'TestIdentityCascade' -count=1` 与 `go test ./database -run 'TestIdentityReviewMigration' -count=1` |
| R5 | render | esbuild + headless Chromium 真实点击/输入/禁用/取消/409 断言（`scripts/verify-3876-pc-ui.mjs`）+ node --test 单测 + ESLint + fresh PC build |
| R6 | render | vitest jsdom 真实 `render(`/`fireEvent`/`screen`/DOM（H5 与 weapp mock）+ ESLint + fresh weapp/H5 构建与 wxml 原生标签探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fix commit 后干净工作树；5 份文档含目标章节/五场景/合并会话/Token CAS/级联/文案锚点；旧冲突段落清理或标注历史兼容 | `bash scripts/verify-3876.sh r1` | `docs/evidence/3876/R1-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_CORE_UPDATE_OK=1` `R1_OLD_CONFLICT_CLEANED=1` | 任一文档缺失或保留旧独立 second_doc/identity 回流冲突无历史标注 → `R1_DOCS_OK`/`R1_OLD_CONFLICT_CLEANED` 归零；缺 `## Core Update` 文档覆盖 → `R1_CORE_UPDATE_OK` 归零 |
| R2 | 表驱动 fixture：场景1（缺照/被拒清照）、2a（正反面齐未提交/草稿）、2b（pending 会话）、2c（真实驳回）、3（verified 无第二证件）、4（verified + 第二证件 pending/rejected/unverified）、5（双方 verified，含 #3827 照片已清）；分别调用 `CheckIdentityForOrder`、`checkDepositWaiverEligibility`、`requireSecondDocVerified` 与 `GetCurrentUser` | `bash scripts/verify-3876.sh r2` | `docs/evidence/3876/R2-backend-scenario-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SCENARIO_TESTS_PASS=1` `R2_SCENARIOS=5` `R2_SCENARIO1_BLOCKS_ALL=1` `R2_SCENARIO2_BLOCKS_ALL=1` `R2_SCENARIO3_FULL_OK=1` `R2_SCENARIO3_REDUCED_BLOCK=1` `R2_SCENARIO4_FULL_OK=1` `R2_SCENARIO4_REDUCED_BLOCK=1` `R2_SCENARIO5_ALL_OK=1` `R2_PENDING_COPY_NO_MISSING=1` | 场景1/2 放行完整押金或零/差额押金 → 对应 BLOCK token 归零；场景3/4 完整押金被拦 → `R2_SCENARIO3_FULL_OK`/`R2_SCENARIO4_FULL_OK` 归零；场景3/4 零/差额被放行 → 对应 BLOCK 归零；场景4 pending 文案含「未提供」→ `R2_PENDING_COPY_NO_MISSING` 归零；`identity_scenario` 非期望值/双场景输出 → 测试失败 |
| R3 | Go handlers + 真实 Postgres fixture：A) 上传 id-photo/face-capture 后无 pending、状态 draft；B) 显式提交仅身份证/含第二证件 → 唯一合并会话，`includes_second_doc` 正确；C) 队列一行 + review_target；D) open 返回 token；E) 行级决策 6 种组合结果/照片清理保留/审计通知；F) 并发 open 旧 token 提交失败零写入；G) 审核中删除第二证件后旧 token 失败、刷新为身份证-only；H) 审核中删除主证件旧 token 失败；I) TTL 过期失败；J) 成功后 token 清空、数据库条件 UPDATE RowsAffected==1、陈旧 token 返回 409/40904 且零写入；K) #3827 purge 保留/删除矩阵与快照不回退 | `bash scripts/verify-3876.sh r3` | `docs/evidence/3876/R3-backend-session-cas.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_REVIEW_TESTS_PASS=1` `R3_UPLOAD_NO_SESSION=1` `R3_SUBMIT_SINGLE_SESSION=1` `R3_MERGED_AUDIT_DIALOG=1` `R3_TOKEN_CAS_ROWS1=1` `R3_STALE_TOKEN_ZERO_WRITE=1` `R3_CONCURRENT_OPEN_OLD_FAIL=1` `R3_DELETE_DURING_REVIEW_FAIL=1` `R3_TOKEN_EXPIRED_FAIL=1` `R3_TOKEN_CLEARED_ON_SUCCESS=1` `R3_ROW_DECISION_MATRIX_OK=1` `R3_REJECT_PURGE_KEEP_RULES_OK=1` | 上传即产生 pending → `R3_UPLOAD_NO_SESSION` 归零；一次提交产生多个 pending 或第二证件未随合并 → `R3_SUBMIT_SINGLE_SESSION` 归零；行级接受/拒绝/保留任一结果或清理/保留错误 → `R3_ROW_DECISION_MATRIX_OK`/`R3_REJECT_PURGE_KEEP_RULES_OK` 归零；陈旧/并发覆盖/过期 Token 仍写入成功或 RowsAffected 非 1 → 对应 CAS token 归零；审核中删除照片/证件后旧 Token 成功 → `R3_DELETE_DURING_REVIEW_FAIL` 归零；成功后 Token 仍在 → `R3_TOKEN_CLEARED_ON_SUCCESS` 归零 |
| R4 | Go handlers/database fixture：A) 场景5 删除第二证件→场景3、类型清除、待审取消；B) 场景5/2/合并审核中删除/替换主证件→清主照、`face_verified=false`、`id_photo_other_verified=false` 保留第二证件照、取消会话、删人脸/自拍、token 清空；C) 合并审核中仅删第二证件→降级 `includes_second_doc=false` 保留人脸/主照、队列 label 身份证；D) 仅第二证件审核中删第二证件→取消会话→场景3；E) 管理员 upload/delete 与 `PUT /api/users/me` / `PUT /api/admin/user-management/:id` 同 cascades；F) 迁移旧双 pending/identity/空行归一化、违例 `id_photo_other_verified` 修复、审计/通知、唯一索引；G) migration up/down 文本与 artifacts 登记 | `bash scripts/verify-3876.sh r4` | `docs/evidence/3876/R4-backend-cascade-migration.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_CASCADE_TESTS_PASS=1` `R4_DELETE_PRIMARY_CASCADE=1` `R4_OTHER_DOC_RETAINED_UNVERIFIED=1` `R4_MERGED_DELETE_OTHER_DOWNGRADE=1` `R4_SECOND_ONLY_DELETE_CANCEL=1` `R4_ADMIN_SAME_CASCADE=1` `R4_PUT_RESET_SAME_CASCADE=1` `R4_MIGRATION_NORMALIZED=1` `R4_INVARIANT_REPAIRED=1` `R4_MIGRATION_ARTIFACTS_OK=1` `R4_MIGRATION_AUDIT_NOTIFY=1` | 主证件删除/替换未撤销第二证件认证/未取消会话/未清 Token → `R4_DELETE_PRIMARY_CASCADE` 归零；第二证件照被误删而非保留未认证 → `R4_OTHER_DOC_RETAINED_UNVERIFIED` 归零；审核中删第二证件仍保留第二证件行或删除人脸/主照 → `R4_MERGED_DELETE_OTHER_DOWNGRADE` 归零；仅第二证件审核中删除未取消会话 → `R4_SECOND_ONLY_DELETE_CANCEL` 归零；管理员/PUT 路径绕过级联 → `R4_ADMIN_SAME_CASCADE`/`R4_PUT_RESET_SAME_CASCADE` 归零；迁移后仍双 pending 或违例保留 → `R4_MIGRATION_NORMALIZED`/`R4_INVARIANT_REPAIRED` 归零；迁移无审计/通知 → `R4_MIGRATION_AUDIT_NOTIFY` 归零；缺 down/工件未登记 → `R4_MIGRATION_ARTIFACTS_OK` 归零 |
| R5 | esbuild + headless Chromium 真实渲染 `FaceReviewPage`，stub `POST("/admin/face-review/:batchId/open")` 与确认接口：合并队列（含身份证+学生证）目标标签「身份证和学生证」、仅身份证「身份证」；点击开始审核获取 token；身份证接受表单校验/拒绝理由；第二证件行接受/拒绝→身份证拒绝时切换保留/拒绝并清除旧选择；确认禁用规则；取消零请求/零副作用；确认载荷含 token 与行级 decisions；成功刷新；409/40904 提示刷新并关闭；历史行级决策展示；node --test 源码/工具单测；ESLint；fresh PC build | `bash scripts/verify-3876.sh r5` | `docs/evidence/3876/R5-pc-review-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_PC_DOM_TESTS_PASS=1` `R5_QUEUE_AGGREGATED=1` `R5_TARGET_LABEL_BOTH=1` `R5_PRIMARY_ACCEPT_FORM=1` `R5_PRIMARY_REJECT_REASON=1` `R5_SECOND_SWITCH_RETAIN_REJECT=1` `R5_CONFIRM_DISABLED_RULES=1` `R5_CANCEL_ZERO_SIDE_EFFECT=1` `R5_RESULT_MATRIX_OK=1` `R5_STALE_TOKEN_UI_409=1` `R5_PC_LINT_UNDEF=0` `R5_PC_BUILD_EXIT=0` | 合并队列仍两行或目标标签错误 → `R5_QUEUE_AGGREGATED`/`R5_TARGET_LABEL_BOTH` 归零；无行级选择/表单不通过仍可确认 → `R5_CONFIRM_DISABLED_RULES` 归零；身份证拒绝后第二证件仍可「接受」而非「保留/拒绝」→ `R5_SECOND_SWITCH_RETAIN_REJECT` 归零；取消触发请求或清状态 → `R5_CANCEL_ZERO_SIDE_EFFECT` 归零；提交缺 session_token 或 409 不提示刷新 → `R5_STALE_TOKEN_UI_409` 归零；ESLint no-undef 非 0 或构建失败 → 对应 token 非期望值 |
| R6 | vitest jsdom 真实 render（H5 与 weapp 平台 mock）：`EditProfile` 五场景（1/2a/2b/2c/3/4 pending/rejected/5）文案与跳转；场景4 pending 不出现「未提供」；`FaceVerify`/`FaceCaptureUploader` 上传后为草稿并显示「提交认证」CTA，点击调用 `POST("/user/identity/submit")`；`VerifyWarningBar` 五场景警告；ESLint；fresh `npm run build:weapp` + 清理 `dist-weapp` 后 wxml 原生标签探针（排除 `base.wxml`）；fresh `npm run build:h5` | `bash scripts/verify-3876.sh r6` | `docs/evidence/3876/R6-mobile-review-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_MOBILE_RENDER_PASS=1` `R6_SUBMIT_SEPARATE_CTA=1` `R6_SCENARIO_COPY_OK=1` `R6_PENDING_NO_MISSING_TEXT=1` `R6_WX_WXAPP_EQUIV=1` `R6_WXAPP_NATIVE_TAGS=0` `R6_BUILD_WEAPP_EXIT=0` `R6_BUILD_H5_EXIT=0` `R6_ESLINT_UNDEF=0` | 上传即宣称待审核或无提交 CTA → `R6_SUBMIT_SEPARATE_CTA` 归零；五场景任一文案/跳转错误 → `R6_SCENARIO_COPY_OK` 归零；场景4 pending 含「未提供」→ `R6_PENDING_NO_MISSING_TEXT` 归零；H5/weapp 任一分支未渲染/断言不等价 → `R6_MOBILE_RENDER_PASS`/`R6_WX_WXAPP_EQUIV` 归零；wxml 命中原生 HTML 交互/媒体标签 → `R6_WXAPP_NATIVE_TAGS` 非 0；构建失败或 ESLint no-undef 非 0 → 对应 token 非期望值 |

### Assertions

- **R1**：`R1_DOCS_OK=1`、`R1_DOCS_FILES=5`、`R1_CORE_UPDATE_OK=1`、`R1_OLD_CONFLICT_CLEANED=1`。用户面语义：文档写明五场景/门禁与文案（场景4 pending 不写「未提供」）、上传草稿与显式提交、合并会话与行级审核交互、删除/替换级联、Token CAS（409/40904）、存量迁移/不变量；5 个核心文档全部更新；旧冲突段落清理或显式历史兼容标注；不出现旧独立 second_doc/identity 回流作为现行口径。
- **R2**：10 个 token 取断言列值；生产入口 `GetCurrentUser` 输出 `identity_scenario`/`identity_scenario_substate`，`CheckIdentityForOrder`/`checkDepositWaiverEligibility`/`requireSecondDocVerified` 覆盖 5 场景 × 押金档位；场景3/4 完整押金放行、零/差额禁止；场景4 pending 文案「第二证件照审核中」不得出现「未提供」。
- **R3**：12 个 token 取断言列值；上传不建 pending，显式提交建唯一合并会话；队列一行且认证对象标签正确；打开会话 Token 绑定 user+session+reviewer+TTL 15min；确认使用条件 UPDATE 原子 CAS 且 `RowsAffected==1`；陈旧/并发覆盖/删除/过期 Token 返回 409/40904 零写入；成功后 Token 清除；6 种行级决策结果、清理/保留、审计/通知与 #3827 快照不变量正确。
- **R4**：11 个 token 取断言列值；用户/管理员删除/替换、`PUT /api/users/me`、`PUT /api/admin/user-management/:id` 统一级联；审核中删除第二证件降级身份证-only；主证件删除/替换撤销第二证件认证保留照片未认证；迁移版本 `20270102001` 归一化旧 pending、修复违例、替换唯一索引、写审计/通知；up/down 成对且 `defaultMigrationArtifacts` 登记。
- **R5**：12 个 token 取断言列值；真实 DOM 渲染与点击覆盖合并队列、认证对象标签、行级接受/拒绝、身份证拒绝→第二证件保留/拒绝切换、拒绝理由、确认禁用、取消零副作用、提交载荷含 token、409 提示刷新；ESLint `no-undef=0` 与 fresh PC build 成功。
- **R6**：9 个 token 取断言列值；H5 与 weapp 共享组件真实 render 五场景文案/跳转/提交分离；场景4 文案不含「未提供」；weapp wxml 无原生 HTML 交互/媒体标签；H5/weapp 构建成功；ESLint `no-undef=0`。
- **provenance**：6 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`；`evidence.json` 含 `checks_applied`（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`frontend-diag.md`）。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、全量 `go test ./...` 痕迹、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得以 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R5/R6 的真实 `render(`/`fireEvent`/DOM 证据；日志/快照/产物不得含原始 `session_token` 或原始存储 key。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3876/R1-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/R2-backend-scenario-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/R3-backend-session-cas.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/R4-backend-cascade-migration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/R5-pc-review-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/R6-mobile-review-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3876/pre-ready-3876.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3876.sh r1` | `docs/evidence/3876/R1-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_CORE_UPDATE_OK=1` `R1_OLD_CONFLICT_CLEANED=1` | 4 个 token 取断言列值 | 任一文档缺目标章节/五场景/合并/TTL/级联锚点，或旧独立 second_doc/identity 回流冲突仍为现行口径 → 对应 token 归零；`Core Update` 未覆盖 5 文档 → `R1_CORE_UPDATE_OK` 归零 | dev |
| R2 | `bash scripts/verify-3876.sh r2` | `docs/evidence/3876/R2-backend-scenario-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SCENARIO_TESTS_PASS=1` `R2_SCENARIOS=5` `R2_SCENARIO1_BLOCKS_ALL=1` `R2_SCENARIO2_BLOCKS_ALL=1` `R2_SCENARIO3_FULL_OK=1` `R2_SCENARIO3_REDUCED_BLOCK=1` `R2_SCENARIO4_FULL_OK=1` `R2_SCENARIO4_REDUCED_BLOCK=1` `R2_SCENARIO5_ALL_OK=1` `R2_PENDING_COPY_NO_MISSING=1` | 10 个 token 取断言列值 | 场景1/2 被放行、场景3/4 完整押金被拦或零/差额被放行、场景4 pending 文案含「未提供」→ 对应 token 归零；`identity_scenario` 缺失或双场景 → 测试失败 | dev |
| R3 | `bash scripts/verify-3876.sh r3` | `docs/evidence/3876/R3-backend-session-cas.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_REVIEW_TESTS_PASS=1` `R3_UPLOAD_NO_SESSION=1` `R3_SUBMIT_SINGLE_SESSION=1` `R3_MERGED_AUDIT_DIALOG=1` `R3_TOKEN_CAS_ROWS1=1` `R3_STALE_TOKEN_ZERO_WRITE=1` `R3_CONCURRENT_OPEN_OLD_FAIL=1` `R3_DELETE_DURING_REVIEW_FAIL=1` `R3_TOKEN_EXPIRED_FAIL=1` `R3_TOKEN_CLEARED_ON_SUCCESS=1` `R3_ROW_DECISION_MATRIX_OK=1` `R3_REJECT_PURGE_KEEP_RULES_OK=1` | 12 个 token 取断言列值 | 上传即 pending、重复 pending/第二证件未合入、陈旧/并发/过期/删除后 Token 写入成功、RowsAffected 非 1、成功后 Token 残留、行级结果或清理保留错误 → 对应 token 归零/测试失败 | dev |
| R4 | `bash scripts/verify-3876.sh r4` | `docs/evidence/3876/R4-backend-cascade-migration.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_CASCADE_TESTS_PASS=1` `R4_DELETE_PRIMARY_CASCADE=1` `R4_OTHER_DOC_RETAINED_UNVERIFIED=1` `R4_MERGED_DELETE_OTHER_DOWNGRADE=1` `R4_SECOND_ONLY_DELETE_CANCEL=1` `R4_ADMIN_SAME_CASCADE=1` `R4_PUT_RESET_SAME_CASCADE=1` `R4_MIGRATION_NORMALIZED=1` `R4_INVARIANT_REPAIRED=1` `R4_MIGRATION_ARTIFACTS_OK=1` `R4_MIGRATION_AUDIT_NOTIFY=1` | 11 个 token 取断言列值 | 删除/替换/管理员/PUT 路径漏级联或 Token 未清、误删第二证件照、合并审核删第二证件未降级、迁移后仍双 pending/违例、缺临时 down/工件未登记、迁移缺审计通知 → 对应 token 归零/测试失败 | dev |
| R5 | `bash scripts/verify-3876.sh r5` | `docs/evidence/3876/R5-pc-review-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_PC_DOM_TESTS_PASS=1` `R5_QUEUE_AGGREGATED=1` `R5_TARGET_LABEL_BOTH=1` `R5_PRIMARY_ACCEPT_FORM=1` `R5_PRIMARY_REJECT_REASON=1` `R5_SECOND_SWITCH_RETAIN_REJECT=1` `R5_CONFIRM_DISABLED_RULES=1` `R5_CANCEL_ZERO_SIDE_EFFECT=1` `R5_RESULT_MATRIX_OK=1` `R5_STALE_TOKEN_UI_409=1` `R5_PC_LINT_UNDEF=0` `R5_PC_BUILD_EXIT=0` | 12 个 token 取断言列值 | 队列仍按 kind 分行/目标错误、缺行级选择可确认、取消有请求、身份证拒绝后第二证件仍显示接受、409 不提示刷新、提交缺 Token、ESLint no-undef 非 0 或构建失败 → 对应 token 归零/非期望值 | dev |
| R6 | `bash scripts/verify-3876.sh r6` | `docs/evidence/3876/R6-mobile-review-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_MOBILE_RENDER_PASS=1` `R6_SUBMIT_SEPARATE_CTA=1` `R6_SCENARIO_COPY_OK=1` `R6_PENDING_NO_MISSING_TEXT=1` `R6_WX_WXAPP_EQUIV=1` `R6_WXAPP_NATIVE_TAGS=0` `R6_BUILD_WEAPP_EXIT=0` `R6_BUILD_H5_EXIT=0` `R6_ESLINT_UNDEF=0` | 9 个 token 取断言列值 | 上传即宣称待审核/缺提交 CTA、五场景文案/跳转错误、场景4 pending 含「未提供」、H5/weapp 任一分支渲染失败或不等价、wxml 命中原生 HTML 交互标签、构建失败或 ESLint no-undef 非 0 → 对应 token 归零/非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3876 正文（Owner 2027-01-01 定稿目标语义 + `## Core Update` 5 文档清单 + 口径澄清 #3827 与不变量）；
  2. `docs/cases/id-photos.md`「实名认证流程重整（2027-01-01 定稿，待实施；目标语义）」章节（baseline `origin/develop` @ `fe892b0ea`，含提交 `b11bcca83`）；
  3. 当前实现真值（只读核对，baseline `fe892b0ea`）：`backend/handlers/face_review.go:454-1075`、`backend/handlers/face_capture.go:51-207`、`backend/handlers/user_onboarding.go:103-760`、`backend/handlers/identity_lifecycle.go:69-140`、`backend/handlers/face_verify_status.go:78-247`、`backend/handlers/identity_gate.go:16-103`、`backend/handlers/deposit_waiver.go:48-140`、`backend/handlers/user_staff.go:2700-3045`、`backend/handlers/user_management.go:120-230`、`backend/handlers/registration_helpers.go:139-166`、`backend/handlers/second_doc_requeue_1921.go:20-70`、`backend/models/models.go:10-75`、`backend/database/db.go:418-820`、`backend/database/migrations/`（最大版本 `20261230003`）、`backend/main.go:384-388,818-850,1108-1220`；
  4. 前端真值：`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/src/components/VerifyWarningBar.jsx`、`frontend-mobile/src/services/api.js`。
- **差异核对**：旧文档与代码中独立 `second_doc` 自动建批、`ensureSecondDocBatch`、`kind=identity` 回流、按 kind 双 pending 索引、旧 PC 通过/驳回弹窗、旧删除保留类型均与目标冲突 → 由 D0 文档先行 + D2/D3/D4/D5 统一改写；`docs/spec/api/api.md` 中既有 `GET /api/users/me`、`POST /api/user/id-photo` 等路径已用 `bash scripts/api-endpoint-check.sh --extract` 核对存在；新增路由仅以 Go 注册形式 `userOptionalAuth.POST("/user/identity/submit", ...)` / `authRequired.POST("/admin/face-review/:batchId/open", ...)` 落入 `backend/main.go`，实施后更新文档；不臆造旧路径。
- **拒绝损坏输入**：请求体缺 `session_token`/行级 decisions/非法 `decision`/拒绝理由缺失/类型非法/会话材料缺失/旧 Token 或过期 Token/冲突唯一索引 → 明确 4xx（40002/40900/40903/40904）且零写入（事务回滚）；迁移遇到无法归一化的脏数据/索引冲突 → 启动 FATAL，不静默跳过；`GET /api/users/me` 派生查询失败 fail-closed 记录 WARN 并返回明确错误（不伪装 verified）。
- **工具盲区与手工步骤**：`scripts/verify-3876.sh` 为证据执行器，只做定向测试/构建（经 `heavy-run.sh --scope host`），不跑全量 `go test ./...`；R5 headless Chromium 缺失 exit 2（不可当 PASS）；weapp 构建需 Node 22（脚本内选择）；SQL 迁移归一化用 fixture 覆盖旧 registration/identity/second_doc 混合、不变量违例、空素材、历史审核后清照合法行；人工审阅仅允许语义 rubric 行（文案检查由机器 grep 断言）；不修改 `credentials.csv`、不操作生产服。

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 | 未锁定处理 |
|---|------|--------|----------|------------|
| D1 | 目标语义唯一权威 = Owner 2027-01-01 定稿 `docs/cases/id-photos.md` 新章节；实现/测试/文档均按 `target_semantics`（旧独立 second_doc/identity 回流/删除保留类型为 `historical_baseline` 仅文档历史标注）；审核后清理按 #3827 + 澄清（状态快照字段不因清理回退） | Architect | 本计划接受即锁定 | 若与旧条款冲突 → 以目标章节为准，清理旧条款；不得混用两套口径 |
| D2 | API 形状：复用既有路径并新增 Go 注册 `userOptionalAuth.POST("/user/identity/submit")`、`authRequired.POST("/admin/face-review/:batchId/open")`；确认复用 `POST /api/admin/face-review/:batchId` 并要求 `session_token` + 行级 decisions；队列 `GET /api/admin/face-review/queue` 返回 `includes_second_doc`/`review_target`；`GET /api/users/me` 新增 `identity_scenario`/`identity_scenario_substate`/文案键并保留旧字段 | Architect | 本计划接受即锁定（实施后同步 api.md 并 `api-endpoint-check.sh --coverage` 仅报告） | 若实施中发现 Gin 路由冲突 → 改换等价路径并在 api.md 固化，不改变语义；不得绕过 Token CAS |
| D3 | Token：32 字节 crypto/rand hex（只返回一次，DB 存 sha256），TTL 15 分钟；`review_session_token_hash`/`review_session_expires_at`/`reviewer_id`/`review_opened_at`；CAS 条件 UPDATE 必须 `RowsAffected==1`，失败 HTTP 409 code `40904` 零写入；`取消` 仅清前端本地 Token，不提供释放接口 | Architect | 本计划接受即锁定 | 若需要显式释放接口，必须提供且仅 `WHERE token_hash=?` 匹配才清；不得先读后无条件写 |
| D4 | 合并会话模型：沿用 `face_capture_batches` 承载 pending 会话（新增列与单用户 pending 唯一索引）；`kind=registration` 表示含身份证（`includes_second_doc` 标记是否随带第二证件），`kind=second_doc` 仅表主证件已认证后的第二证件审核；`draft` 占位材料批不计 pending；结果矩阵 6 种组合服务端唯一执行 | Architect | 本计划接受即锁定 | 若发现旧列/索引限制无法承载 → 回 Architect 出 Investigation Packet，不在执行中改矩阵 |
| D5 | 文档先行 commit 1 只改 5 核心文档；旧冲突段落清理并保留历史兼容注记；`h5-weapp-differences.md` 无新增可接受差异则写等价断言；后续代码/测试/证据按 R1–R6 交付 | Architect | 本计划接受即锁定 | 文档未先落库 → 代码 commit 不允许开始（R1 红） |
| D6 | 迁移版本 `20270102001_identity_review_merged_3876.{up,down}.sql`；归一化旧 pending 并写审计/启动通知；修复违例 `id_photo_other_verified`（保留 #3827 审核后快照合法行）；替换唯一索引；`defaultMigrationArtifacts` 登记全部新列；`modelsToValidate` 已有模型不改名 | Architect | 本计划接受即锁定 | 缺 up/down、版本冲突或工件未登记 → R4 FAIL |
| D7 | 媒体清理沿用 #3827 `identity_media_purge_tasks`；拒绝/通过按结果矩阵清理/保留；第二证件拒绝保留类型供重提、删除第二证件清除类型；成功/失败不静默（任务重试与 ERROR 日志沿用） | Architect | 本计划接受即锁定 | 清理失败不得回滚审核业务结果但必须保留 pending/attempts/日志；误删保留项 → R3/R4 FAIL |
| D8 | 相关但不在本单改动的 #3826/#3827/#3836/#3561/#3161 语义保留；`#3826` 行内单「开始审核」按钮保留并改造点击打开合并对话框；历史 `GET /api/admin/face-review/history` 保留旧过滤字段并新增行级只读字段 | Architect | 本计划接受即锁定 | 若相关回归测试失败 → 以基线语义为准修复，不修改无关范围 |
| D9 | `WARN:CHECK_UNKNOWN_TAG`（enhancement/status:todo/size:L/identity/review）为流程/领域标签，已记录；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤与 `SKIP:CHECK_NOT_SELECTED` 记录；手工步骤仅为文档语义审阅与证据运行器人工执行 | Architect | 本计划接受即锁定 | 实施中发现遗漏检查项 → 经 plan_gap 回 Architect 增补，不由 dev 自增矩阵 |

## Out of Scope

- 不实现 #3826 之外的审核页视觉重构（保持既有表格/历史分页与权限 `SysPermUserUpdate`）；不改变历史审核详情的旧只读兼容字段。
- 不改变 #3827 的审核后媒体清理任务框架、重试/告警与存量不回溯规则；仅把合并审核结果矩阵接入既有清理/保留逻辑。
- 不改变 #3836 的「主证件变更后必须重新人脸核身、不产生 kind=identity 批」与 #3561「在租禁止删除身份证照」守卫。
- 不改变 #3161 已有订单不追溯规则；不新增/修改订单既有状态机与支付逻辑，仅调整新租赁/续期门禁派生与文案。
- 不实现 OCR 自动识别、介绍信恢复、第二证件类型扩容；不回溯清理部署前已审核完成的历史媒体。
- 不修改云函数/腾讯云自动核身（`face-verify`）通道协议，仅在五场景派生中兼容其 `face_verified=true` 结果。
- 不做真实 prerelease 账号/人工真机验收（本计划证据全部为本地 Go 定向测试、jsdom/Chromium DOM、构建探针与静态文档断言）。
- 不修改 `credentials.csv`、生产/预生产数据库或服务器。

## Verification Preflight（fixture → 状态 → 期望值）

- **场景 fixture 推演**：`face_verified=false + front/back 缺失|真实驳回清照` → `scenario=1`，`CheckIdentityForOrder` 返回 40310（所有租赁禁止），`checkDepositWaiverEligibility` 拒绝；`face_verified=false + pair 齐 + draft 无 pending` → `scenario=2, substate=2a`；`face_verified=false + pair 齐 + pending 会话` → `2b`；`face_verified=false + pair 齐 + 真实驳回` → `2c`/按清照回场景1；`face_verified=true + 第二证件无照片且状态 none` → `3`，完整押金 `CheckIdentityForOrder=0`、零/差额 `40301/40313`；`face_verified=true + 第二证件 pending/rejected/unverified` → `4`，完整押金放行、零/差额拦截且 pending 文案为「第二证件照审核中」不含「未提供」；`face_verified=true + id_photo_other_verified=true`（含 #3827 清照快照）→ `5`，完整/零/差额均放行。
- **会话 fixture 推演**：上传 id-photo/face-capture → 无 pending（`draft`），`scenario=2a`；显式提交（含已保留第二证件）→ 恰好 1 个 pending `includes_second_doc=true`；仅提交身份证 → `includes_second_doc=false`；已认证上传第二证件 → 自动 1 个 pending `kind=second_doc`；打开会话取 token（TTL 15m）→ 第二窗口打开覆写旧 token → 旧 token 确认 409/40904 零写入；确认成功 → token 清空、结果/清理/审计/通知同事务；删除/替换任一照片 → token 清空、pending 取消/降级；过期 token → 409/40904；并发打开/确认/删除以 DB 条件 UPDATE RowsAffected 断言。
- **证据命令可执行性**：每行 `bash scripts/verify-3876.sh rN` 单命令、非交互、目标产物唯一且为仓库可见路径 `docs/evidence/3876/...`；脚本在实施第一阶段创建；R1–R6 矩阵行与合同行列数一致；负例 token 必须令对应行 FAIL；`pre-ready-3876.json` 由 `/work` 的 pre-ready gate 生成并列为持久证据（不在合同行自引用）。

## 实施交付检查（`/work` 顺序）

1. D0 文档 commit（5 文档，仅文档）→ 运行 R1 静态锚点（可先以源码/文档未完成状态红，最终 commit 后绿）。
2. D5 迁移/模型/DB 工件登记与 D1 派生/门禁 → 运行 R2/R4 的 database/migration 断言。
3. D2 草稿/提交/自动第二证件会话与 D3 级联生命周期 → R3/R4 handlers 测试。
4. D4 队列/open/Token CAS/确认结果矩阵/清理审计通知 → R3 并发/矩阵测试；更新既有测试 helper 与翻转断言。
5. D6 PC 对话框与 DOM 证据 + D7 移动端五场景/提交分离/构建探针 → R5/R6。
6. 生成 `docs/evidence/3876/evidence.json`、`docs/evidence/3876/pre-ready-3876.json` 与 R1–R6 产物，`bash scripts/verify-3876.sh all` 后运行 pre-ready gate；失败按根因修复，不在本计划外扩范围。

### Workload

- Size: L
- Basis: 5 个核心文档 + 1 个迁移（up/down）+ 后端 20+ 产品文件（模型/路由/派生/门禁/生命周期/审核会话/迁移）+ 约 40 个定向与既有测试文件 + PC 对话框/移动端 5 场景 + 6 条证据行；含 Token CAS 并发、结果矩阵、级联与迁移不变量。
- Confidence: medium

### Files（变更文件清单）

- `docs/cases/id-photos.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/cases/h5-weapp-differences.md`
- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20270102001_identity_review_merged_3876.up.sql`
- `backend/database/migrations/20270102001_identity_review_merged_3876.down.sql`
- `backend/main.go`
- `backend/handlers/face_review.go`
- `backend/handlers/face_review_session.go`
- `backend/handlers/identity_review_session.go`
- `backend/handlers/face_capture.go`
- `backend/handlers/face_verify_status.go`
- `backend/handlers/identity_gate.go`
- `backend/handlers/deposit_waiver.go`
- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/user_management.go`
- `backend/handlers/user_management_idcard.go`
- `backend/handlers/registration_helpers.go`
- `backend/handlers/registration_session.go`
- `backend/handlers/second_doc_requeue_1921.go`
- `backend/handlers/identity_review_testutil_3876_test.go`
- `backend/handlers/identity_scenario_3876_test.go`
- `backend/handlers/identity_review_session_3876_test.go`
- `backend/handlers/identity_review_cascade_3876_test.go`
- `backend/database/identity_review_3876_test.go`
- `backend/handlers/face_review_1791_test.go`
- `backend/handlers/face_review_name_check_3298_test.go`
- `backend/handlers/face_review_reject_reason_3547_test.go`
- `backend/handlers/face_review_second_doc_3604_test.go`
- `backend/handlers/face_review_second_doc_type_3828_test.go`
- `backend/handlers/face_review_idcard_complete_3519_test.go`
- `backend/handlers/face_review_kind_3548_test.go`
- `backend/handlers/face_review_empty_3560_test.go`
- `backend/handlers/face_review_history_test.go`
- `backend/handlers/face_review_media_purge_3827_test.go`
- `backend/handlers/face_review_media_purge_3827_status_test.go`
- `backend/handlers/face_review_notify_3545_test.go`
- `backend/handlers/face_second_doc_1924_test.go`
- `backend/handlers/face_second_doc_autobatch_2435_test.go`
- `backend/handlers/face_capture_1790_test.go`
- `backend/handlers/face_capture_2105_test.go`
- `backend/handlers/face_capture_resume_3491_test.go`
- `backend/handlers/face_capture_second_doc_3328_test.go`
- `backend/handlers/face_verify_1789_test.go`
- `backend/handlers/face_verify_reject_reason_3486_test.go`
- `backend/handlers/face_verify_second_doc_3314_test.go`
- `backend/handlers/id_photo_delete_3561_test.go`
- `backend/handlers/id_photo_gate_2039_test.go`
- `backend/handlers/id_photo_reset_3517_test.go`
- `backend/handlers/identity_gate_test.go`
- `backend/handlers/identity_invalidate_3161_test.go`
- `backend/handlers/identity_requeue_3166_test.go`
- `backend/handlers/identity_reverify_3836_test.go`
- `backend/handlers/second_doc_3518_test.go`
- `backend/handlers/second_doc_first_doc_gate_3825_test.go`
- `backend/handlers/second_doc_interaction_3823_test.go`
- `backend/handlers/second_doc_requeue_1921_test.go`
- `backend/handlers/second_doc_retire_3162_test.go`
- `backend/handlers/second_doc_type_3562_test.go`
- `backend/handlers/deposit_waiver_3171_test.go`
- `backend/handlers/deposit_waiver_1867_test.go`
- `backend/handlers/user_id_photos_test.go`
- `backend/handlers/user_management_idcard_test.go`
- `backend/handlers/bind_migration_2880_test.go`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-pc/src/utils/faceReviewCheck.js`
- `frontend-pc/src/utils/faceReviewKind.js`
- `frontend-pc/src/services/api.js`
- `frontend-pc/tests/faceReviewStart-3826.test.mjs`
- `frontend-pc/tests/faceReviewCheck-3298.test.mjs`
- `frontend-pc/tests/faceReviewCheck-3547.test.mjs`
- `frontend-pc/tests/faceReviewKind.test.mjs`
- `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`
- `frontend-pc/tests/faceReviewWiring-3298.test.mjs`
- `frontend-pc/tests/identityReviewMerged-3876.test.mjs`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/components/FaceCaptureUploader.jsx`
- `frontend-mobile/src/components/VerifyWarningBar.jsx`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/identity-review-3876.test.jsx`
- `frontend-mobile/scripts/page-smoke/verify-warning-scenarios-3876.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`
- `frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`
- `scripts/verify-3876.sh`
- `scripts/verify-3876-pc-ui.mjs`
- `docs/evidence/3876/plan.md`
- `docs/evidence/3876/R1-docs-sync.txt`
- `docs/evidence/3876/R2-backend-scenario-gate.txt`
- `docs/evidence/3876/R3-backend-session-cas.txt`
- `docs/evidence/3876/R4-backend-cascade-migration.txt`
- `docs/evidence/3876/R5-pc-review-ui.txt`
- `docs/evidence/3876/R6-mobile-review-ui.txt`
- `docs/evidence/3876/pre-ready-3876.json`

*Model: DeepSeek V4.1 Flash 1214*

