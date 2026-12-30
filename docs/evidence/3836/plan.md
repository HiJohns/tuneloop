## Accepted Plan (Rev 1)

Issue: #3836 — [Bug][Identity] 证件照重传后跳过人脸核身：kind=identity 待审核批次被派生为 pending_review，无新采集即可审核恢复实名
Checks-Index: v1
Tags: bug, code:go, code:js, size:L

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,size:L" --files "backend/handlers/identity_requeue.go,backend/handlers/user_onboarding.go,backend/handlers/user_staff.go,backend/handlers/user_management.go,backend/handlers/face_verify_status.go,backend/handlers/identity_lifecycle.go,backend/handlers/face_capture.go,backend/handlers/identity_gate.go,backend/handlers/face_review.go,backend/main.go,backend/handlers/identity_reverify_3836_test.go,backend/handlers/identity_requeue_3166_test.go,frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx,scripts/verify-3836.sh,docs/cases/id-photos.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG size:L`（工作量标签，不是 checks 模块，登记于 Decision Lock D9，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤覆盖并记录 `SKIP:CHECK_NOT_SELECTED`：`contract-check` / `core-doc-check` / `core-update-audit` 由 `## Core Update` 与 R6 静态断言承担；`db-migration-check` / `migration-audit` 不触发（无模型/迁移改动）；`reachability` / `silent-error-check` 由 R1–R3 真实 handler 往返与负例承担；`frontend-ui-interaction-check` / `render-smoke-check` 由 R4/R5 `@testing-library/react` `render(` + `fireEvent` + `screen` 真实 DOM 承担；其余 dropped 模块与本单无关。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / selector / `plan-lint.sh`；未运行 `go` / `node` / `npm` / `vitest` / 全量 pre-ready，未创建 worktree；运行/渲染证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 与当前代码/Issue 上下文；无与 #3836 冲突的既有结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（证件变更后状态派生与 face-review 审核兜底）、`docs/spec/ui/ui.md`（编辑资料页重传后显示待完成人脸识别 + CTA）、`docs/spec/features.md`（证件变更后必须重新人脸核身）；并同步用例文档 `docs/cases/id-photos.md`。详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | `requeueIdentityReview` 在用户已采录核心实名且身份证双面齐、无 pending 批次时创建 `kind=identity`、`status=pending` 空素材批次；所有主证件上传/删除/PUT 入口均调用 | `backend/handlers/identity_requeue.go:20-73`；`backend/handlers/user_onboarding.go:232-245,423-425,597-609,701-710`；`backend/handlers/user_staff.go:3000-3005`；`backend/handlers/user_management.go:249-252` | 缺陷根因 1：证件变更被建模成「证件复审」而非「重新人脸核身」 |
| F2 | `deriveIdVerifyStatusAndReason` / `latestFaceBatchStatuses` 只排除 `kind=second_doc`；`kind=identity` 参与最新批次派生，因此 pending identity → `pending_review` | `backend/handlers/face_verify_status.go:16-19,49-110,119-138,144-162` | 缺陷根因 2：无自拍/视频的证件复审批次被当作人脸采集批次 |
| F3 | `FaceReviewHandler.Review` 对非 `second_doc` 的 approve 直接写 `face_verified=true` + `face_verify_method=manual`，不检查批次是否 `identity`、提交时间是否早于最近 `identity_invalidated` 审计、是否存在 `face_capture` 媒体素材 | `backend/handlers/face_review.go:417-571`；`backend/handlers/identity_lifecycle.go:58-99` | 缺陷根因 3：审核接口缺少「本次证件变更后新采集人脸素材」兜底 |
| F4 | 证件变更只作废 `pending` 的非 `second_doc` 批次；旧的 `approved` / 真实 `rejected` 批次仍会被派生查询按 `submitted_at DESC` 选中（`approved+face_verified=false` 回退 uploaded，但旧 `rejected` 会让新证件状态误显示驳回），且最近批次查询未按最近 `identity_invalidated` 时间截断 | `backend/handlers/identity_lifecycle.go:58-110`；`backend/handlers/face_verify_status.go:79-109`；`backend/handlers/face_capture.go:222-226`；`backend/handlers/identity_gate.go:81-87` | 缺陷根因 4：旧人脸批次仍可污染新状态/审核语义 |
| F5 | 编辑资料页已按 `id_verify_status` 渲染：`uploaded` →「身份证照片已上传 / 待完成人脸识别 / 发起人脸识别」CTA；`pending_review` →「⏳ 实名认证待审核 / 已提交人脸采样…」；共享页面同时服务 H5 与 weapp | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:544-590`；`docs/spec/ui/ui.md:956-964` | 后端改为返回 `uploaded` 后前端无需改业务代码，但需新增双端渲染回归测试锁定 |
| F6 | 既有 #3517/#3561 语义必须保持：主证件替换/删除同事务清 `face_verified`/`method`/`verified_at`、作废非 `second_doc` pending、写 `identity_invalidated` 审计、发通知；`second_doc` 独立保留；front/back 不齐派生 `none`；同值重提交 no-op；真实审核驳回保留 `rejected` 原因 | `backend/handlers/identity_lifecycle.go:58-110`；`backend/handlers/face_verify_status.go:49-110`；`backend/handlers/id_photo_reset_3517_test.go:262-620`；`backend/handlers/id_photo_delete_3561_test.go:464-530` | 不得回归；只改变证件变更后的核身回流语义 |
| F7 | #3166 旧测试显式断言「重传创建 kind=identity pending → /users/me=pending_review → approve 恢复 face_verified=true → 下单成功」；本单要求翻转该旧语义 | `backend/handlers/identity_requeue_3166_test.go:165-390` | 旧断言与新需求相反，必须在同批翻转 |
| F8 | 测试库已有 handler 集成夹具：`testfixtures.SetupTestDB`、`testutil.MakeCustomer/MakeSiteAdmin/MakeOrderingCustomer`；人脸采集 handler 已有 multipart 上传/`media_assets` 注册实现；前端页面 smoke 使用 Vitest + jsdom + `@testing-library/react` | `backend/handlers/face_capture_1790_test.go:74-112`；`backend/handlers/identity_requeue_3166_test.go:40-160`；`frontend-mobile/scripts/page-smoke/setup.js`；`frontend-mobile/vitest.config.js` | 可直接复用真实 handler/真实 render，无需新建测试框架 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 根因 | 具体处置步骤 |
|---|---|
| 1. 不再自动创建 `kind=identity` 空素材批次；证件变更后不派生 `pending_review` | D1：删除 `requeueIdentityReview` 的创建逻辑及全部调用点；主证件变更后仅保留失效/审计/通知；D2：派生排除 `kind=identity`；R1/R3 |
| 2. 重传证件后必须重新完成人脸核身：状态为 `uploaded`（双面齐）或 `none`（任一面缺失），直到新的人脸采集提交并审核通过 | D1+D2：删除 identity 回流后派生自然回 `uploaded`/`none`；只有 `POST /api/user/face-capture` 新建的 `registration` pending 批次（且提交时间晚于最近失效）才派生 `pending_review`；R1 |
| 3. 不得复用旧人脸批次；旧人脸批次不得参与新审核/恢复 | D2：派生前先按最近 `identity_invalidated.created_at` 截断（`submitted_at` 必须晚于失效时间），并排除 `second_doc`/`identity`；单条、批量、`/user/face-capture/status` 的 `latest_batch`、下单 `hasPendingFaceBatch` 全部复用同一谓词；R1/R3 |
| 4. 无本次证件变更后新采集的人脸素材时，服务端禁止 approve 恢复实名 | D3：`Review` 对 `second_doc` 以外 approve 增加兜底——`kind=identity` 一律拒绝；用户存在 `identity_invalidated` 时必须满足批次 `submitted_at` 晚于最近失效时间且该批次存在至少一条 `face_capture` 媒体素材，否则 `409/40900`、不改 `face_verified`、批次仍 pending；R2 |
| 5. 旧 `kind=identity` pending 批次不得留在审核队列被通过 | D4：启动幂等撤回存量 pending `kind=identity`（置 `rejected` + 固定 reason）；`Queue` 读取侧同时过滤 `kind=identity` 保持 `list/total` 一致；`Review` 拒绝兜底；R3 |
| 6. 先同步 docs/cases/id-photos.md 等 cases/文档，再补后端状态机与 H5/weapp 渲染/接口测试 | D5 文档同步（cases + 核心 API/UI/features，先于代码提交）；R6 静态断言文档已含新语义且旧回流口径已移除；R1–R5 真实接口与双端 render 测试 |
| 7. 验收建议：重传后编辑资料页显示「待完成人脸识别」+ CTA，不显示审核中；员工审核无新素材被拒绝；新采集后正常审核通过 | R1/R2 后端真实 handler；R4 H5 + R5 weapp 真实 `render(`/`fireEvent`/`screen`；R4/R5 断言无「已提交人脸采样」「实名认证待审核」文案且 CTA 可跳转 |

## 变更设计（实现前锁定）

### D1 停止 `kind=identity` 自动回流（`backend/handlers/identity_requeue.go`、调用点）

- `backend/handlers/identity_requeue.go`：
  - 移除 `requeueIdentityReview(tx, userID)` 函数（不再创建 `kind=identity` pending 批次）；保留 `IdentityReviewKind = "identity"` 常量（历史数据/测试/清理识别用）并注明 **legacy, never produced**。
  - 新增 `WithdrawLegacyIdentityReviewBatches(db *gorm.DB) (int64, error)`：把 `status='pending' AND kind='identity'` 的存量批次置 `status='rejected'`、`reject_reason=identityReviewSupersededRejectReason`（固定中文常量 `证件复审已改为重新人脸核身，请重新完成人脸识别`）；返回 RowsAffected；幂等（再次调用 0 行、无 error）。查询/更新失败显式返回 error（不吞错）。
- 调用点移除（保持原有事务/失效/审计/通知语义不变）：
  - `backend/handlers/user_onboarding.go`：`UploadIDPhoto`（客户/管理员）、`DeleteIdPhoto`（客户/管理员）事务内不再调用 `requeueIdentityReview`；`invalidatePrimaryIdentity`、`withdrawPendingPhotoReviewBatches`、`notifyPrimaryIdentityInvalidated` 保留。
  - `backend/handlers/user_staff.go`：`UpdateCurrentUser` 照片键实际变化分支不再调用 `requeueIdentityReview`；失效/审计/通知与 `second_doc` 语义保持。
  - `backend/handlers/user_management.go`：`Update` 照片值实际变化分支不再调用 `requeueIdentityReview`。
- 主证件变更后语义（全部入口一致：`POST/DELETE /api/user/id-photo`、`POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`）：
  - 替换/删除旧值非空：同事务 `face_verified=false`、`face_verify_method=NULL`、`face_verified_at=NULL`、作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 批次（含历史 `identity`，reason `证件已变更，请重新采集`）、写 `identity_invalidated` 审计、提交后发通知；
  - 不创建任何新 pending 批次；
  - 双面齐 → `id_verify_status=uploaded`；任一面缺失 → `none`；同值重提交 no-op；首次上传不触发失效。

### D2 状态派生/批量/下单/状态接口统一忽略「旧人脸 + identity」（`backend/handlers/face_verify_status.go`、`identity_lifecycle.go`、`face_capture.go`、`identity_gate.go`）

- 在 `face_verify_status.go`（或 `identity_lifecycle.go` 共享常量，单一定义）新增「人脸采集批次」谓词片段，所有调用点复用：
  - `faceBatchFaceKindPredicate`: `kind IS DISTINCT FROM ? AND kind IS DISTINCT FROM ?`（参数 `second_doc`, `identity`）；`identity` 不再算人脸批次；`second_doc` 保持排除。
  - `faceBatchPostInvalidationPredicate`: `NOT EXISTS (SELECT 1 FROM audit_logs a WHERE a.user_id = face_capture_batches.user_id AND a.action = ? AND a.created_at >= face_capture_batches.submitted_at)`（参数 `AuditActionIdentityInvalidated`）；存在最近主证件失效时，旧批次（含旧 `approved` / 真实 `rejected` / 旧 pending）一律不参与派生。
  - 与既有 `faceBatchExcludeInvalidatedPredicate`（自动作废 rejected 不参与）串联；单一 helper 生成 args，禁止各调用点手写参数顺序。
- 应用点（全部同源）：
  1. `deriveIdVerifyStatusAndReason`（单条）：查询最新有效人脸批次使用上述谓词；`face_verified=true` 仍优先返回 `verified`，`face_verified=false` 且无有效新批次 → `uploaded`；任一面缺失 → `none`。
  2. `latestFaceBatchStatuses`（批量）：`DISTINCT ON (user_id)` 原 SQL 增加上述谓词；`deriveIdVerifyStatusBulk` 继续消费同一 map。
  3. `GetFaceCaptureStatus`（`face_capture.go`）：`latest_batch` 查询复用同一有效人脸谓词；旧批次/identity 不返回，避免前端把旧批次当作「审核中/可恢复」。
  4. `hasPendingFaceBatch`（`identity_gate.go`）：仅统计有效人脸 pending 批次（排除 `second_doc`、`identity`、失效前批次）；重传后下单 40310 文案不再出现「实名认证审核中」，仍为 `not_verified` 的普通提示。
- `literal latestFaceCaptureBatch`（`face_review.go`，second_doc 队列附带的最近核身素材）：继续排除 `second_doc`/`identity`，并追加同一失效截断谓词，避免第二证件审核展示旧证件时代的自拍素材。

### D3 审核接口服务端兜底（`backend/handlers/face_review.go`）

- 在 `Review` 的 `approve` 分支、写事务之前（校验顺序保持在既有 reject_code/batch/5 项实名/姓名确认之后、写库之前）对 `batch.Kind != "second_doc"` 增加校验：
  1. `batch.Kind == IdentityReviewKind` → 返回 `409 / 40900`，固定消息 `该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核`；不更新 user/batch/audit，批次保持 pending。
  2. 查询 `latestIdentityInvalidation(db, batch.UserID)`；若存在最近失效且 `!batch.SubmittedAt.After(invalidatedAt)` → `409 / 40900`，固定消息 `证件已变更，该批次人脸素材已失效，请重新采集人脸后审核`；不写 `face_verified`，批次保持 pending。
  3. 若存在最近失效（本次证件变更后审核场景），要求该批次存在至少一条 `media_assets`（`source_id = batch.ID AND source_type = 'face_capture'`，以 Count 失败显式 50000 不得放行）→ 无素材返回 `409 / 40900`，固定消息 `未找到本次证件变更后新采集的人脸素材，禁止通过实名审核`；不写 `face_verified`，批次保持 pending。
  - 从未发生过主证件失效的旧 pending `registration` 批次维持既有 approve 行为（保护既有 #1791/#3298/#3519 等测试夹具）；`kind=identity` 与「证件变更后」场景一律受上述兜底约束。
  - 通过兜底后的 approve 保持既有行为：`face_verified=true`、`face_verify_method=manual`、`face_verified_at=now`、batch approved、audit snapshot、通知不变。
- `Queue`（`GET /api/admin/face-review/queue`）：
  - 查询与 Count 共用追加 `kind IS DISTINCT FROM ?`（参数 `IdentityReviewKind`），历史 `identity` pending 不展示也不计入 `total`；`faceReviewValidMaterialWhere` 的按 kind 分组逻辑保持不变。
- 启动清理：`backend/main.go` 在 `WithdrawEmptyPendingReviewBatches(db)` 之后调用 `handlers.WithdrawLegacyIdentityReviewBatches(db)`；失败只 log 告警不阻塞启动（与 #3560 现有策略一致），`Queue`/`Review` 读取/写入侧兜底仍生效。

### D4 测试与证据脚本（详见 D6）

- 新增 `backend/handlers/identity_reverify_3836_test.go`：真实 `testfixtures.SetupTestDB` + `testutil` actor + 真实路由 handler，覆盖 R1–R3 全部正向/负例，token 前缀 `#3836`。
- 修改 `backend/handlers/identity_requeue_3166_test.go`：翻转 #3166 旧断言为新语义（不留与新需求相反的测试）。
- 新增 `frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx`：Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen`，H5 与 weapp 两组 describe，输出 R4/R5 token。
- 新增 `scripts/verify-3836.sh`：`source scripts/verify-lib.sh`、首行 provenance、末行 `verify_lib_finish 3836 --dir docs/evidence/3836`；支持 `r1..r7|all`；重命令（go test/build、vitest）经 `heavy-run.sh --scope host` 单条持锁；不跑全量套件；产物写 `docs/evidence/3836/R*.txt`；Go/vitest 基础设施不满足 exit 2 不降级。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3836.sh all`，生成 `docs/evidence/3836/evidence.json` 与 `docs/evidence/3836/pre-ready-3836.json`。

### D5 文档同步（核心文档 + cases，先于代码变更）

- `docs/cases/id-photos.md`：
  - 将「证件变更复审回流（#3166）」改述为「证件变更后重新人脸核身（#3836，取代 #3166 回流）」：不再投递 `kind=identity` pending；全部入口主证件替换/删除后同事务失效 + 审计 + 通知，随后双面齐派生 `uploaded`、缺面派生 `none`；必须经 `POST /api/user/face-capture` 新采集并审核通过才恢复 `face_verified=true`；旧人脸批次（含失效前 approved/rejected）不参与新状态/审核；审核接口兜底拒绝 identity/失效前/无素材 approve；编辑资料页共享同一渲染规则（新增 #3836 规则描述）。
  - 更新「证件照变更与认证重置（#3517）」第 1/3/7 条：删除「随后按 #3166 回流 `kind=identity`」「替换后 pending_review」描述，改为「不创建新批次；双面齐 `uploaded`，缺面 `none`」；`second_doc` 独立语义不变。
  - 更新「审核端」/`缺面`（#3560）中与 `identity` 相关描述：历史 `kind=identity` pending 启动幂等撤回且队列不展示，审核接口拒绝 identity approve。
- `docs/spec/api/api.md`：
  - `users/me` 字段表：`id_verify_status` 说明改为排除 `kind=second_doc` 与 `kind=identity`；追加 #3836：主证件失效后仅接受 `submitted_at` 晚于最近 `identity_invalidated.created_at` 的人脸批次；旧批次不参与派生；`id_verify_reject_reason` 同口径。
  - `POST /api/user/id-photo` 及管理员版、`DELETE`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id` 的 #3166/#3517 段落：删除 `kind=identity` 幂等投递与 approve 恢复实名描述，改为 #3836：不再投递 identity；失效后状态 uploaded/none；需重新人脸采集。
  - `GET /api/admin/face-review/queue`：注明队列过滤 `kind=identity`（历史 pending 不列出/不计数）；`POST /api/admin/face-review/:batchId`：新增 approve 兜底错误 `409/40900`（identity / 失效前批次 / 无 face_capture 素材）与固定中文消息，失败不改变 `face_verified` 与批次状态；`second_doc` 与从未失效的 registration approve 语义不变。
  - `GET /api/user/face-capture/status`：`latest_batch` 同口径排除 identity 与失效前旧批次。
- `docs/spec/ui/ui.md`：
  - §编辑资料实名认证状态（约 `:956-964`）：明确主证件替换/删除后（`identity_invalidated_at` 存在且 `face_verified=false`）`id_verify_status=uploaded`（双面齐）显示「身份证照片已上传 / 待完成人脸识别」+「发起人脸识别」CTA；`identity_invalidated_at` 提示条保持；不得显示「⏳ 实名认证待审核 / 已提交人脸采样」；`pending_review` 仅在真实新的人脸批次待审时显示；删除「若 `id_verify_status=pending_review`（#3166 回流）显示…」旧文案。
- `docs/spec/features.md`：
  - 实名核身条款更新 #3517/#3166 句：主证件替换/删除后按 #3836 不再回流 `pending_review`；必须重新完成人脸采集并审核通过；旧批次不参与新审核；补充编辑资料 CTA 与审核兜底说明。

## Core Update

[Core Update Required] —— 同步核心文档，使 API/UI/功能规格与 #3836 状态机一致。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `id_verify_status` 写明 `kind=identity` 参与派生（#3166）；上传/删除/管理端段落写明幂等投递 `kind=identity` 并 approve 恢复 `face_verified=true`；face-review 队列/审核无 identity 过滤与素材兜底 | 更新 `id_verify_status`/`id_verify_reject_reason` 派生排除 `identity` 且截断失效前旧批次；移除 identity 回流与 approve 恢复实名描述，改为 #3836 新采集要求；队列过滤 identity；审核 approve 增加 `409/40900` 兜底与固定中文消息；`/user/face-capture/status` 同口径 | API 契约是后端状态机、前端与审计的唯一权威；旧文档明确要求了本单必须删除的漏洞行为 |
| `docs/spec/ui/ui.md` | 编辑资料实名认证状态写明若 `id_verify_status=pending_review`（#3166 回流）显示「⏳ 实名认证待审核」，若 `uploaded` 显示待完成人脸识别 | 改为主证件变更后统一走 `uploaded`「待完成人脸识别」+「发起人脸识别」CTA 与失效提示条；仅真实新采集 pending 显示待审核；删除 #3166 回流措辞 | 防止 H5/weapp 渲染与后端新状态机口径漂移 |
| `docs/spec/features.md` | 「认证非一次性（#3517）」写「替换后按 #3166 回流 `pending_review` 或回 `uploaded`」；证件删除规则含 `identity` pending 撤回描述 | 更新为主证件替换/删除后不再回流 `pending_review`，必须重新人脸核身；旧人脸批次不参与新审核；保留 #3517/#3561/#3562/#3518 其余语义 | 功能规格需反映 Owner 验收后的产品语义变更 |
| `docs/cases/id-photos.md` | #3166「证件变更复审回流」整节描述 kind=identity pending + approve 恢复实名；#3517 第 1/3/7 条引用回流；#3560 提到 identity pending | 以 #3836 新章节取代回流章节：失效→uploaded/none→新采集→pending_review→审核；旧批次不参与；审核兜底；更新 #3517/#3560 相关条目与 frontmatter rule | 用例文档覆盖 Owner 复测路径与可判定期望，防止回归 |

## 既有旧断言翻转清单（强制）

| 文件 / 测试 | 旧断言（当前 `origin/develop`） | 新期望 | 依据 |
|---|---|---|---|
| `backend/handlers/identity_requeue_3166_test.go` `TestIdentityRequeueOnUpload3166` | 上传替换后 `kind=identity` pending 数 ==1；重复替换仍保持 1；未采录/缺面/删除为 0 | 所有入口替换/删除后 `kind=identity` pending 数 ==0；合法双面变化后仍 0；不再创建任何 identity 批次 | #3836：不得以证件复审替代人脸核身 |
| `backend/handlers/identity_requeue_3166_test.go` `TestIdentityRequeueDeleteAndAdmin3166` | 管理员上传补齐双面 → `kind=identity` pending ==1 | 管理员上传补齐/替换后 `kind=identity` pending ==0；`second_doc` pending 仍保留不被抢占 | 同上 |
| `backend/handlers/identity_requeue_3166_test.go` `TestIdentityRequeuePutMe3166` | `PUT /api/users/me` 照片键变化 → `kind=identity` pending ==1；同值 no-op | 值变化后 identity pending ==0 且派生 `uploaded`；同值 no-op 仍 0 | 同上 |
| `backend/handlers/identity_requeue_3166_test.go` `TestIdentityRequeueClosure3166` | 重传后 `/api/users/me` `id_verify_status=pending_review`；approve identity → `face_verified=true` + method manual + 下单 20000 | 重传后 `/api/users/me` `id_verify_status=uploaded`；identity pending 为 0；若存在历史 identity 批次 approve 被 `409/40900` 拒绝且 `face_verified` 仍 false、下单仍 40310 `not_verified` | #3836：禁止无新采集恢复实名 |
| `scripts/verify-3166.sh` / `docs/evidence/3166/**` | 历史 #3166 证据与 runner（token 期望 identity 回流/approve 恢复） | 历史证据冻结不改；新证据由 `scripts/verify-3836.sh` 承担；不再以 verify-3166 作为当前行为断言 | 历史证据不可篡改；旧行为被 Owner #3836 推翻 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 证件照重传后显示「⏳ 实名认证待审核 / 已提交人脸采样」，无需人脸采集即可审核通过 | 已实名用户删除并重传身份证正/反面 | `UploadIDPhoto` 事务调用 `requeueIdentityReview` 创建无素材 `kind=identity` pending 批次 | #3166 测试只断言 identity 批次创建与 approve 恢复，未断言「无新采集时状态必须是 uploaded」 | 客户/管理员 upload/delete、`PUT /api/users/me`、`PUT /api/admin/user-management/:id` 五条主证件变更入口 | 后端入口层（`identity_requeue.go` + 调用点删除回流） | 新增 R1：重传后 identity pending==0 且 `/users/me=uploaded`；修改前会创建 batch 且 pending_review → FAIL，修复后 PASS | 计划把「证件变更后状态 uploaded 且 identity pending==0」纳入接口合同并在 R1 红绿断言 |
| `kind=identity` 空批次被派生为 `pending_review` | 任一处创建 identity pending 或历史存量 pending | 派生查询仅排除 `second_doc`，把 identity 当作人脸批次 | 旧测试只覆盖 second_doc 排除（#3314），无 identity 排除用例 | 单条派生、批量 `latestFaceBatchStatuses`、`/user/face-capture/status` latest_batch、`hasPendingFaceBatch` 下单文案 | 后端共享谓词（`face_verify_status.go`）/ `identity_gate.go` / `face_capture.go` | R1/R3 断言 identity pending 不产生 pending_review、批量派生 uploaded、`hasPending` 忽略 identity；修复前 FAIL | 统一 `faceBatchFaceKindPredicate` 常量，所有查询复用，禁止手写 kind 条件 |
| 旧 `approved`/真实 `rejected` 人脸批次在证件变更后仍影响新状态或审核 | 用户证书重传后存在历史批次（无新采集） | 失效只作废 pending 批次，派生按最新批次取数未截断到最近 `identity_invalidated` | #3517 只测自动作废 reason 忽略，未测「失效前真实 rejected/approved 且无新批次」场景 | 单条/批量派生、`GetFaceCaptureStatus`、`latestFaceCaptureBatch`、下单 gate | 后端派生层（所有查询追加 `NOT EXISTS(audit_logs.created_at >= batch.submitted_at)` 截断） | R1/R3 断言旧 approved/rejected 被忽略返回 uploaded、批量 map 无条目；修复前旧 rejected 会返回 rejected 或旧 approved 参与审核 → FAIL | 将失效时间截断做成共享 SQL 片段和 args helper，单条/批量/状态接口同源 |
| 审核接口对 `kind=identity`/失效前批次/无素材批次 approve 直接恢复实名 | 员工对 identity 批次或旧 pending 批次点击通过 | `Review` approve 只按 `kind=="second_doc"` 分支，非 second_doc 一律写 `face_verified=true` | 既有审核测试只用无失效的 registration 批次，未覆盖 identity/失效时间/素材存在性 | 所有非 second_doc approve 入口（PC 审核接口）；历史 identity pending 批量审核/详情复用同一接口 | 后端审核层 `FaceReviewHandler.Review` 写事务前 guard | R2 断言 identity/失效前/无素材 approve 返回 409 且 `face_verified=false`、批次仍 pending；新采集带素材批次 approve 成功；修复前前三种会 200 + face_verified=true → FAIL | 审核前置校验写为可测分支并加负例；`approve` 成功路径保留既有测试回归 |
| 历史 `kind=identity` pending 批次留在审核队列被员工误审 | 上线前已生成的 identity pending 行 | 队列只过滤空素材照片，identity 有证件照仍展示 | #3560 只测空素材过滤，未测 identity kind 过滤/启动清理 | `GET /api/admin/face-review/queue` list+total、`WithdrawEmptyPendingReviewBatches` 启动清理链、审核接口 | 启动清理 + Queue 读取过滤 + Review 兜底三层 | R3 断言启动清理将 pending identity 置 rejected（幂等），队列 list/total 均不包含；修复前仍展示 → FAIL | 清理函数幂等 + 队列过滤同参数，调用点覆盖 main 启动与测试 |
| 证件变更后下单 40310 提示「实名认证审核中」误导用户等待而不去人脸采集 | 重传证件后无 pending 人脸批次（旧 identity 已撤回） | `hasPendingFaceBatch` 仅排除 `second_doc`，历史 identity pending 或旧 pending 批次会被算作审核中 | #2202/#3314 测试未覆盖「重传后必须提示去采集」场景 | `CheckIdentityForOrder` 文案、`hasPendingFaceBatch`、编辑资料 CTA、结算页警告 | 后端 gate 判定层（复用有效人脸 pending 谓词） | R1 断言重传后下单 40310 `not_verified` 且消息不含「审核中」；修复前 identity pending 存在时命中审核中文案 → FAIL | 抽共享 pending 谓词并增加「message 不含审核中」断言 |
| 编辑资料页 H5 与 weapp 一端仍显示旧的待审核文案或缺少人脸 CTA | 后端返回 `uploaded` + `identity_invalidated_at` 时前端分支未覆盖/回归 | 前端口头按 `id_verify_status` 渲染，但旧后端回流让 `pending_review` 路径被走通，缺少重传后 uploaded 的双端渲染测试 | 既有 #3161 测试只查 invalidation hint，不断言 `uploaded` 显示「待完成人脸识别」+ CTA 且无「已提交人脸采样」 | H5 EditProfile、weapp EditProfile（同一共享 jsx，两套平台层）、FaceVerify 页间接入口 | 前端共享渲染（页面逻辑已正确，补双端 render 回归；任何偏离即回后端/前端修复） | R4/R5 `render(`/`fireEvent`/`screen` 断言双端待完成文案+CTA 可见可点击跳转、无待审核文案、渲染错误 0；修复前后端驱动 pending_review 时文案断言 FAIL | 双端独立 evidence 行 + 负例「不得出现待审核/已提交人脸采样」；`identity_invalidated_at` 提示条同断言 |
| 测试断言仍固守 #3166 旧行为导致绿测试掩盖漏洞 | 仅新增 #3836 测试但保留 identity_requeue_3166_test 旧断言 | 旧语义测试（approve identity 恢复实名、pending_review）未随需求翻转 | 旧测试 `TestIdentityRequeueClosure3166` 明确断言 `pending_review` 与 `face_verified=true`，会与新需求冲突 | `backend/handlers/identity_requeue_3166_test.go` 四个测试、`scripts/verify-3166.sh` 历史 token | 测试层同步翻转（本计划「既有旧断言翻转清单」） | R7 运行翻转后的 `TestIdentityRequeue` 测试与既有 3517/3161/face review 回归；未翻转时旧断言与新实现冲突 → FAIL | 计划强制列旧断言翻转清单；R7 回归运行旧 #3517/#3161/审核测试确保未回归 |
| 删除/换第二证件误触发主证件失效或人脸重采集 | 用户仅提交/删除 `second_doc` | 若把「任何证件变更都 redo face」扩大化，会破坏 #3314/#3518「第二证件独立」语义 | 既有 #3314/#3518 测试覆盖 second_doc 独立，但新 guard 若按「任意证件变更」判断会误伤 | `UploadIDPhoto`/`DeleteIdPhoto` side=other、admin side=other、`second_doc` approve/reject | 后端入口/失效层保持 side=other 不写 identity_invalidated、不动 face_verified；审核 guard 仅 second_doc 以外的「主证件失效」查询 | R7 回归 #3517/#3518 second_doc 安全断言；R2 `second_doc` approve 仍成功；若误伤则 R7 FAIL | Out of Scope 显式排除 second_doc 语义变更；回归测试纳入 R7 |
| 旧人脸批次无素材误判为「有新采集」 | 仅检查批次存在或仅检查状态 pending，不检查 media_assets/时间 | 审核兜底若只查 batch 存在会被 legacy pending/空批次绕过 | 旧审核测试夹具无 media_assets，未验证素材存在性 guard | PC 审核接口、future 管理端批量通过入口、`media_assets` 注册失败路径 | 后端审核层：时间截断 + `source_type='face_capture'` 素材 Count 双条件 | R2 断言失效后无 media 批次 approve 拒绝、带 media 且时间晚于失效的新批次通过；修复前无素材批次可被 approve → FAIL | guard 双条件均纳入 R2 正负例；素材查询失败显式 500 不放行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 证件变更后不回流 identity：五入口替换/删除后 identity pending=0、状态 uploaded/none；旧批次忽略；新采集后 pending_review 并审核通过恢复实名；下单不提示审核中 | `backend/handlers/identity_requeue.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_staff.go`、`backend/handlers/user_management.go`、`backend/handlers/face_verify_status.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/face_capture.go`、`backend/handlers/identity_gate.go`、`backend/handlers/identity_reverify_3836_test.go` | `bash scripts/verify-3836.sh r1` | 已实名用户替换/删除主证件；存在旧 approved/rejected 人脸批次；随后 `POST /api/user/face-capture` 新采集并 approve；下单 gate | Go 后端（真实 handler + testfixtures DB） | R1 token 全为 1：五入口无 identity pending、重传后 uploaded、删除后 none、旧批次被忽略、新采集 pending_review、新采集审核通过恢复 verified、下单 40310 文案不含审核中 | `bash scripts/verify-3836.sh r1` → `docs/evidence/3836/R1-reverify-state-machine.txt` |
| R2 审核接口兜底：identity/失效前/无素材 approve 返回 409 且不恢复实名；有效新采集批次 approve 成功 | `backend/handlers/face_review.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_reverify_3836_test.go` | `bash scripts/verify-3836.sh r2` | 员工对 identity 批次 / submitted_at≤失效时间批次 / 失效后无 media_assets 批次 / 失效后带 face_capture media 的新批次执行 approve | Go 后端（真实 handler + testfixtures DB） | R2 token 全为 1：identity 拒绝、身份不置 verified、批次仍 pending、失效前拒绝、无素材拒绝；新批次 200 approved 且 face_verified=true | `bash scripts/verify-3836.sh r2` → `docs/evidence/3836/R2-review-guard.txt` |
| R3 历史 identity 清理与队列/批量/状态/下单谓词一致 | `backend/handlers/identity_requeue.go`、`backend/handlers/face_review.go`、`backend/handlers/face_verify_status.go`、`backend/handlers/face_capture.go`、`backend/handlers/identity_gate.go`、`backend/main.go`、`backend/handlers/identity_reverify_3836_test.go` | `bash scripts/verify-3836.sh r3` | 启动清理被调用两次；队列请求（含 pending registration + legacy identity）；批量派生存在失效审计与旧批次；`/user/face-capture/status` 存在失效前旧批次；`hasPendingFaceBatch` 仅 legacy identity | Go 后端（真实 handler + SQL 查询） | R3 token 全为 1：清理置 rejected、幂等 0 行、队列隐藏 identity 且 total 排除、批量派生 uploaded、status latest_batch 隐藏旧批次、hasPending 忽略 identity | `bash scripts/verify-3836.sh r3` → `docs/evidence/3836/R3-legacy-cleanup-consistency.txt` |
| R4 H5 编辑资料页真实渲染：重传后 uploaded 显示「待完成人脸识别」+ CTA 可跳转，无待审核/已提交人脸采样文案 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx` | `bash scripts/verify-3836.sh r4` | `/users/me` 返回 `face_verified=false`、`id_verify_status=uploaded`、`identity_invalidated_at` 非空、front/back 非空；H5 路由入口 `/profile/edit`；点击 CTA | H5（Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen` 真实 DOM） | R4 token 全为 1 且 errors=0：显示待完成人脸识别、无待审核文案、CTA 可见、点击跳转 `/face-verify`、失效提示条可见、渲染无异常 | `bash scripts/verify-3836.sh r4` → `docs/evidence/3836/R4-h5-edit-render.txt` |
| R5 weapp 编辑资料页真实渲染：同上且 CTA 调用 Taro.navigateTo 到 `/pages-weapp/face-verify/index` | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx` | `bash scripts/verify-3836.sh r5` | 同上，weapp 平台模式；点击 CTA | weapp（Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen` 真实 DOM，mock 平台层/Taro 导航） | R5 token 全为 1 且 errors=0：显示待完成人脸识别、无待审核文案、CTA 可见、点击导航到 weapp 核身页、失效提示条可见、渲染无异常 | `bash scripts/verify-3836.sh r5` → `docs/evidence/3836/R5-weapp-edit-render.txt` |
| R6 文档同步：cases/API/UI/features 均记录新语义且旧 identity 回流描述移除 | `docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` | `bash scripts/verify-3836.sh r6` | 静态检查四份文档的新口径字符串与旧回流口径不存在 | 文档（仓库静态） | R6 token 全为 1：四文档均含 #3836 新语义；`docs/spec/api/api.md` 不含「kind=identity 参与派生」且含 409/40900 guard；`docs/spec/ui/ui.md` 删除 #3166 pending_review 回流行并含 uploaded CTA；旧「投递 kind=identity pending」措辞移除 | `bash scripts/verify-3836.sh r6` → `docs/evidence/3836/R6-docs-sync.txt` |
| R7 编译与既有回归：后端构建通过、翻转后的 #3166/#3517/#3161/审核定向回归通过、既有前端核身提示 smoke 回归通过 | `backend/handlers/identity_reverify_3836_test.go`、`backend/handlers/identity_requeue_3166_test.go`、`backend/handlers/id_photo_reset_3517_test.go`、`frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`、`scripts/verify-3836.sh` | `bash scripts/verify-3836.sh r7` | 后端 `go build ./...` 与定向 handler 回归（-run 在脚本内）；vitest 定向既有 smoke | Go 后端 + 前端移动端（heavy-run 持锁） | R7 token 全为 1/0 期望：GO3836_BUILD_EXIT=0、GO3836_REGRESSION_EXIT=0、FE3836_REGRESSION_EXIT=0、R7_EXIT=0 | `bash scripts/verify-3836.sh r7` → `docs/evidence/3836/R7-build-regression.txt` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3836.sh r1` | `docs/evidence/3836/R1-reverify-state-machine.txt` | `R1_EXIT=0` `ALL_PATHS_NO_IDENTITY_BATCH=1` `REUPLOAD_STATUS_UPLOADED=1` `DELETE_STATUS_NONE=1` `OLD_FACE_BATCH_IGNORED=1` `NEW_CAPTURE_PENDING_REVIEW=1` `NEW_FACE_APPROVE_RESTORES_VERIFIED=1` `ORDER_GATE_NOT_REVIEWING=1` | 同左（token 全为 1 且 exit 0） | 重传/删除/管理端/PUT 任一路径产生 kind=identity pending、重传后状态非 uploaded、旧 approved/rejected 批次被派生选中、新采集后非 pending_review、下单文案含审核中 → 对应 token 非 1 或 EXIT 非 0 即 FAIL；自检 FAIL/ERROR/MISMATCH/ANOMALY 进入 failures 判红 | dev |
| R2 | `bash scripts/verify-3836.sh r2` | `docs/evidence/3836/R2-review-guard.txt` | `R2_EXIT=0` `APPROVE_IDENTITY_BLOCKED=1` `APPROVE_IDENTITY_NOT_VERIFIED=1` `APPROVE_IDENTITY_BATCH_STILL_PENDING=1` `APPROVE_PRE_INVALIDATION_BLOCKED=1` `APPROVE_NO_MEDIA_BLOCKED=1` `APPROVE_NEW_FACE_ALLOWED=1` | 同左（token 全为 1 且 exit 0） | identity 批次被 approve 返回 200 或置 face_verified=true、失效前/无素材批次通过、拒绝后 batch 状态非 pending、新采集有效批次无法通过 → 对应 token 非 1 或 EXIT 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3836.sh r3` | `docs/evidence/3836/R3-legacy-cleanup-consistency.txt` | `R3_EXIT=0` `LEGACY_IDENTITY_CLEANUP_REJECTED=1` `LEGACY_IDENTITY_CLEANUP_IDEMPOTENT=1` `QUEUE_HIDES_IDENTITY=1` `QUEUE_TOTAL_EXCLUDES_IDENTITY=1` `BULK_DERIVE_AFTER_INVALIDATION_UPLOADED=1` `HASPENDING_IGNORES_IDENTITY=1` `STATUS_LATEST_BATCH_PRE_INVALIDATION_HIDDEN=1` | 同左（token 全为 1 且 exit 0） | 清理未将 pending identity 置 rejected 或重复调用非 0、队列 list/total 包含 identity、批量派生非 uploaded、hasPending 计入 identity、status.latest_batch 返回失效前旧批次 → 对应 token 非 1 或 EXIT 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3836.sh r4` | `docs/evidence/3836/R4-h5-edit-render.txt` | `R4_EXIT=0` `H5_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE=1` `H5_REUPLOAD_NO_PENDING_REVIEW_COPY=1` `H5_REUPLOAD_CTA_VISIBLE=1` `H5_REUPLOAD_CTA_NAVIGATES=1` `H5_INVALIDATED_HINT_VISIBLE=1` `H5_RENDER_ERRORS=0` | 同左（渲染 token 全为 1，errors=0，exit 0） | H5 实际 DOM 缺少「待完成人脸识别」或 CTA、出现「已提交人脸采样」/「实名认证待审核」、CTA 点击未导航到 /face-verify、失效提示条缺失、render 捕获到 JS 错误或 @testing-library/react render() 抛错 → 对应 token 非期望或 EXIT 非 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3836.sh r5` | `docs/evidence/3836/R5-weapp-edit-render.txt` | `R5_EXIT=0` `WEAPP_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE=1` `WEAPP_REUPLOAD_NO_PENDING_REVIEW_COPY=1` `WEAPP_REUPLOAD_CTA_VISIBLE=1` `WEAPP_REUPLOAD_CTA_NAVIGATES=1` `WEAPP_INVALIDATED_HINT_VISIBLE=1` `WEAPP_RENDER_ERRORS=0` | 同左（渲染 token 全为 1，errors=0，exit 0） | weapp 实际 DOM 缺少「待完成人脸识别」或 CTA、出现待审核/已提交人脸采样文案、CTA 未调用 Taro.navigateTo 到 `/pages-weapp/face-verify/index`、失效提示条缺失、render 捕获到 JS 错误或 @testing-library/react render() 抛错 → 对应 token 非期望或 EXIT 非 0 即 FAIL | dev |
| R6 | `bash scripts/verify-3836.sh r6` | `docs/evidence/3836/R6-docs-sync.txt` | `R6_EXIT=0` `DOC_CASES_REVERIFY=1` `DOC_API_STATUS_EXCLUDES_IDENTITY=1` `DOC_API_REVIEW_GUARD=1` `DOC_UI_REUPLOAD_CTA=1` `DOC_FEATURES_REUPLOAD_FACE=1` `DOC_OLD_IDENTITY_REQUEUE_REMOVED=1` | 同左（token 全为 1 且 exit 0） | 任一文档缺少新语义、api.md 仍写 kind=identity 参与派生或缺 409/40900 guard、ui.md 仍含 #3166 pending_review 回流、旧投递 identity pending 措辞仍存在 → 对应 token 非 1 或 EXIT 非 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3836.sh r7` | `docs/evidence/3836/R7-build-regression.txt` | `R7_EXIT=0` `GO3836_BUILD_EXIT=0` `GO3836_REGRESSION_EXIT=0` `FE3836_REGRESSION_EXIT=0` | 同左（exit 均为 0 且 R7_EXIT=0） | go build 非 0、翻转后的 #3166 测试或 #3517/#3161/审核回归任一失败、既有前端核身 smoke 失败、自检异常/ERR → 对应 EXIT token 非 0 即 FAIL | dev |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 证件变更重做人脸 | 已实名 user（real_name/id_card_no/5 项完整 + front/back 非空 + face_verified=true）；seed 旧 registration approved 与旧 rejected 批次；经各入口替换/删除主证件；随后真实 `SubmitFaceCapture` multipart image 新采集；再由 `FaceReview.Review` approve；订单 gate 使用真实 `CheckIdentityForOrder`/CreateOrder | `POST /api/user/id-photo`、`DELETE /api/user/id-photo`、`POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`、`POST /api/user/face-capture`、`POST /api/admin/face-review/:batchId`、`GET /api/users/me`（经 verify-3836.sh r1） | `docs/evidence/3836/R1-reverify-state-machine.txt` |
| R2 审核兜底 | 已失效 user + 四类 pending 批次：kind=identity 无素材、registration submitted_at 早于失效、registration 失效后无 media_assets、registration 失效后带 face_capture image 素材；调用真实 Review approve（带 name_matches_id_card=true 与完整实名信息） | `POST /api/admin/face-review/:batchId`（经 verify-3836.sh r2） | `docs/evidence/3836/R2-review-guard.txt` |
| R3 历史 identity 清理与谓词一致 | seed pending identity（有效证件照）+ pending registration + second_doc；失效审计 + 失效前旧 approved batch；`WithdrawLegacyIdentityReviewBatches` 调两次；`GET /api/admin/face-review/queue`；`latestFaceBatchStatuses` + `deriveIdVerifyStatusBulk`；`GET /api/user/face-capture/status`；`hasPendingFaceBatch` + `CheckIdentityForOrder` | 启动清理函数、`GET /api/admin/face-review/queue`、`GET /api/user/face-capture/status`、`POST /api/user/orders`（经 verify-3836.sh r3） | `docs/evidence/3836/R3-legacy-cleanup-consistency.txt` |
| R4 H5 重传后渲染 | `/users/me` mock 返回 `face_verified=false`、`id_verify_status=uploaded`、`identity_invalidated_at=2026-12-30T05:07:20Z`、`identity_invalidation_reason=id_photo_front_changed`、front/back 非空；MemoryRouter `/profile/edit`；真实 `render(` EditProfile + `fireEvent` 点击 CTA | `frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx` H5 describe（经 verify-3836.sh r4） | `docs/evidence/3836/R4-h5-edit-render.txt` |
| R5 weapp 重传后渲染 | 同上 mock，weapp 平台模式（`env.isMiniProgram=true`，spy `Taro.navigateTo`）；真实 `render(` EditProfile + `fireEvent` 点击 CTA | `frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx` WEAPP describe（经 verify-3836.sh r5） | `docs/evidence/3836/R5-weapp-edit-render.txt` |
| R6 文档同步 | 四份文档文件（cases/id-photos、spec/api、spec/ui、spec/features） | `verify-3836.sh r6` 静态 grep/absence 断言（经 verify-3836.sh r6） | `docs/evidence/3836/R6-docs-sync.txt` |
| R7 编译与既有回归 | 改动文件集合；既有 #3517/#3161/#3518/face-review/identity-invalidation/CTA smoke 夹具 | `cd backend && go build ./...` + `go test ./handlers -run` 定向回归 + `npx vitest run --config vitest.config.js` 定向既有 smoke（经 verify-3836.sh r7） | `docs/evidence/3836/R7-build-regression.txt` |

### Assertions

- headers: 每个 artifact 首行 provenance `# build=1.0.<fix> # commit=<fix> # dirty=false`，末行 `RESULT: PASS`；`evidence.json` `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 含短 hash、`checks_applied` 含 5 个已读模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）
- title/section order: 文档同步保持原有章节顺序与标题；`docs/cases/id-photos.md` 新章节标题为「证件变更后重新人脸核身（#3836，取代 #3166 回流）」；编辑资料页区块顺序保持「身份证照片」→「实名认证」→「保存」
- row count: R1–R7 共 7 条 Evidence Contract 与 7 条矩阵/G0 行一一对应，每行映射一个 R 行
- ID set: R1..R7 无重复；每行断言 token 与合同逐字一致（禁止增删/改名）
- language: 用户面中文文案与固定消息逐字一致（如「待完成人脸识别」「发起人脸识别」「证件已变更，需重新完成实名核身」「该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核」「证件已变更，该批次人脸素材已失效，请重新采集人脸后审核」「未找到本次证件变更后新采集的人脸素材，禁止通过实名审核」）；不得在用户面泄漏内部 token/ASCII 错误串
- derived values: 双面齐且失效无新有效批次 → `id_verify_status=uploaded`；任一面缺失 → `none`；新采集后 `pending_review`；approve guard 失效判断 = `batch.submitted_at <= latest identity_invalidated.created_at` 或 `face_capture media_assets count == 0` 或 `kind == identity`；`face_verified` 仅在有效新批次 approve 后为 true
- provenance: 所有 artifact 在 fix commit 后、干净 worktree 生成；Go 测试使用真实 testfixtures DB（禁 skip）；前端 R4/R5 真实 `@testing-library/react` `render(`/`fireEvent`/`screen` 渲染，不以静态字符串/构建通过替代
- negative: R1/R2/R3 自证伪旧行为（identity pending 创建、pending_review 派生、approve identity 恢复实名、无素材/失效前批次通过、queue/total 含 identity、status latest_batch 返回旧批次）均判红；R4/R5 负例断言 DOM 不得出现「已提交人脸采样」/「⏳ 实名认证待审核」；R6 负例断言旧回流措辞与 `kind=identity 参与派生` 不存在；自检 FAIL/ERROR/MISMATCH/ANOMALY 进入 failures 并使对应行 FAIL

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3836/R1-reverify-state-machine.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R2-review-guard.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R3-legacy-cleanup-consistency.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R4-h5-edit-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R5-weapp-edit-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R6-docs-sync.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3836/R7-build-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（代码/文档/Issue 为据）**：
  1. 证件变更入口与失效链路：`backend/handlers/user_onboarding.go:222-250,407-429,596-616,684-711`、`backend/handlers/user_staff.go:2940-3008`、`backend/handlers/user_management.go:218-255`；
  2. identity 回流实现：`backend/handlers/identity_requeue.go:18-73`；
  3. 派生与批量：`backend/handlers/face_verify_status.go:16-162`；下单 gate：`backend/handlers/identity_gate.go:78-87`；status latest_batch：`backend/handlers/face_capture.go:219-250`；
  4. 审核队列与审核接口：`backend/handlers/face_review.go:227-349,411-571`；启动清理调用：`backend/main.go:1103-1110`；启动清理函数：`backend/handlers/face_review.go:67-85`；
  5. 失效审计与辅助查询：`backend/handlers/identity_lifecycle.go:16-145`（`latestIdentityInvalidation` 已存在，审核 guard 复用）；
  6. 前端渲染：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:544-590`（`uploaded` 分支已有待完成人脸识别 CTA，`pending_review` 分支有「已提交人脸采样」）；测试夹具：`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`、`identity-invalidation-3161.test.jsx`、`mock-platform.js`；
  7. 既有需求文档：`docs/cases/id-photos.md:528-546`、`docs/spec/api/api.md:928-936,6015-6030`、`docs/spec/ui/ui.md:956-964`、`docs/spec/features.md:20`；Issue #3836 预生产证据（users/face_capture_batches 行、`POST /api/user/id-photo` 命中、无 `POST /api/user/face-capture`）。
- **差异/基线核对（只读命令，baseline `bcec60e3f`）**：
  - `git grep -n "requeueIdentityReview\|IdentityReviewKind" -- backend`：6 个生产调用点 + identity_requeue.go + 3 个测试引用；
  - `git grep -n "faceBatchKindPredicate\|faceCaptureKindSecondDoc" -- backend/handlers`：单条/批量/status/gate/审核/失效/撤回共 10+ 点，必须统一改谓词而非只修单条派生；
  - `git grep -n "face_verified.*true\|face_verified\"\] = true" -- backend/handlers`：除 `face_verify.go`（tencent 自动核身新采集）外仅 `face_review.go` manual approve 写 true，是唯一审核恢复入口；
  - `git grep -n "id_verify_status" -- frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：`uploaded` 分支已存在，确认无需生产前端改动（仅补测试）；
  - `docs/spec/ui/ui.md:956-964` 与 `docs/cases/id-photos.md:528-546` 确认旧文档仍声明 #3166 identity 回流/approve 恢复，需同步 Core Update。
- **损坏输入/拒绝规则**：
  1. 任一主证件变更入口产生 `kind=identity` pending 批次或使 `/api/users/me` 返回 `pending_review` → R1 判红；
  2. 存在 `identity_invalidated` 审计时，`submitted_at <= 最近失效时间` 的旧批次或 `kind=identity` 仍参与派生/批量/status/下单 → R1/R3 判红；
  3. 审核 approve `kind=identity`、失效前批次或失效后无 `face_capture` media_assets 的批次若返回 200 或置 `face_verified=true` → R2 判红；guard 检查后 batch 必须仍 pending；
  4. 审核后新采集批次（带 media_assets 且 submitted_at > 失效时间）被误拒 → R2 判红；
  5. 队列 `list`/`total` 含 legacy identity pending 或启动清理非幂等 → R3 判红；
  6. 编辑资料页 H5/weapp 任一平台出现待审核/已提交人脸采样文案、CTA 不可见或不可跳转、render 抛错 → R4/R5 判红；
  7. 修复为满足 guard 而放宽既有 `second_doc` 独立语义或 #3517/#3561 失效审计/通知/同值 no-op → R7 回归判红，不得改断言掩盖。
- **工具盲区与 preflight**：
  1. Go 测试依赖 PostgreSQL 测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；不可达/缺环境 exit 2，禁止 skip；本轮 analyze 不运行 Go；
  2. 审核 guard 的媒体素材判定必须用真实 `media_assets` 行（`source_type='face_capture'`），不能仅凭 pending 状态；R2 同时覆盖有/无素材负例；
  3. 前端 R4/R5 复用 page-smoke 的 Vitest + jsdom + `@testing-library/react`；H5 与 weapp 使用同一 `EditProfile.jsx` 但平台层不同，分别独立运行/独立 artifact，禁止共用一个证据；
  4. `scripts/verify-3836.sh` 仅定向 `-run` Go 测试与定向 vitest 文件，不跑全量套件；重命令经 `heavy-run.sh --scope host`；
  5. 历史 #3166 证据 `docs/evidence/3166/**` 与 `scripts/verify-3166.sh` 冻结不改；本单不修改迁移/模型/API 响应字段（无 migration），无需 DB migration check 工具；
  6. 未选中模块按 `SKIP:CHECK_NOT_SELECTED` 记录，未知标签 `size:L` 登记于 D9。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 取消 `kind=identity` 自动回流：删除 `requeueIdentityReview` 与全部调用点；主证件替换/删除后不创建新 pending 批次 | Architect（依据 Issue #3836 期望与 F1/F2） | 已锁定：R1 `ALL_PATHS_NO_IDENTITY_BATCH=1`、`REUPLOAD_STATUS_UPLOADED=1`、`DELETE_STATUS_NONE=1`；R6 文档同步 | 阻塞实现；任一路径仍创建 identity pending 或派生 pending_review 即 FAIL |
| D2 人脸批次统一谓词：排除 `second_doc` + `identity`；存在 `identity_invalidated` 时只接受 `submitted_at` 晚于最近失效时间；单条/批量/status/gate/latestFaceCapture 全部复用 | Architect（依据 F2/F4 与 #3517/#3314 既有语义） | 已锁定：R1 `OLD_FACE_BATCH_IGNORED=1`、`NEW_CAPTURE_PENDING_REVIEW=1`、`ORDER_GATE_NOT_REVIEWING=1`；R3 `BULK_DERIVE_AFTER_INVALIDATION_UPLOADED=1`、`STATUS_LATEST_BATCH_PRE_INVALIDATION_HIDDEN=1`、`HASPENDING_IGNORES_IDENTITY=1` | 阻塞实现；任一查询仍以旧批次或 identity 派生状态即 FAIL |
| D3 审核 approve 兜底：`kind=identity` 一律 409/40900；存在主证件失效时要求新批次时间晚于失效且存在 `face_capture` media_assets；无失效的 legacy registration 批次保持既有 approve 语义以保护既有测试夹具 | Architect（依据 Issue 期望「没有本次证件变更后新采集的人脸素材时禁止通过实名」与 F3/F8） | 已锁定：R2 全部 token（identity/失效前/无素材拒绝，face_verified 不变、batch 仍 pending；有效新批次 200 恢复 verified）；R7 既有审核回归通过 | 阻塞实现；guard 被绕过或 legacy 回归被破坏即 FAIL |
| D4 存量 identity 清理：启动幂等置 rejected（固定 reason）+ Queue list/total 过滤 + Review 拒绝三层兜底 | Architect（依据 F3/F8 与 #3560 启动清理范本） | 已锁定：R3 `LEGACY_IDENTITY_CLEANUP_REJECTED=1`、`LEGACY_IDENTITY_CLEANUP_IDEMPOTENT=1`、`QUEUE_HIDES_IDENTITY=1`、`QUEUE_TOTAL_EXCLUDES_IDENTITY=1` | 阻塞实现；队列仍展示或计数含 identity 即 FAIL |
| D5 文档同步先行：`docs/cases/id-photos.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 同批更新，删除旧 #3166 回流/approve 恢复实名口径 | Architect（依据 Issue「先同步 docs/cases/id-photos.md 等 cases/文档」与 Core Docs 核对） | 已锁定：R6 全部 token=1；`## Core Update` 四文档逐项列出 | 阻塞实现；文档仍声明旧行为或与实现漂移即 FAIL |
| D6 前端生产代码不改（`EditProfile.jsx` 已按 uploaded 渲染待完成人脸识别 + CTA）；仅新增 H5/weapp 双端真实 render 回归测试 | Architect（依据 F5 代码核对） | 已锁定：R4/R5 双端独立 artifact；如实现发现必须改前端，回到本计划重估范围与矩阵后再改 | 阻塞实现；不得用静态 grep/构建通过替代 R4/R5 render 证据 |
| D7 数据模型/迁移不变：复用 `face_capture_batches` 现有 `kind/status/submitted_at` 与 `audit_logs` `identity_invalidated`，不新增列/表/迁移 | Architect（依据 F1/F3/F6） | 已锁定：`## Out of Scope` 明确；R1–R3 在现有 testfixtures 表上运行；若实现需要新增字段/迁移则回 Architect 另立 | 阻塞实现；临时新增迁移/字段视为超范围 |
| D8 既有旧断言翻转：`identity_requeue_3166_test.go` 四个测试按新语义改写；历史 `scripts/verify-3166.sh` 与 `docs/evidence/3166/**` 冻结不改 | Architect（依据 F7） | 已锁定：翻转清单已列；R7 运行翻转后的测试与既有 #3517/#3161/审核回归 | 阻塞实现；保留与新需求相反的断言即 FAIL |
| D9 Selector 未知标签 `size:L` 为工作量标签而非 checks 模块；已记录 `WARN:CHECK_UNKNOWN_TAG`；未选中 dropped 模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`，不静默忽略 | Architect | 已锁定：计划头部逐项列出；无遗漏检查 | 未知模块被遗漏则计划不完整，回 Architect |

## Out of Scope

- 不改变 `second_doc` 第二证件独立语义：替换/删除第二证件不触碰 `face_verified`、不写 `identity_invalidated`、不要求重做人脸；`second_doc` 审核仍只写 `id_photo_other_verified`（#3314/#3518/#3562 保持）。
- 不改变 `face_verify.go` 的 tencent 自动核身同步通过路径（其本身基于新采集）；不处理自动核身的供应商协议/超时/费用。
- 不修改数据库模型/表结构/迁移（无新增列、无 up/down SQL）；不改 `face_capture_batches` 表唯一索引/约束。
- 不修改 `frontend-mobile` 生产页面代码与 `frontend-pc` 审核页代码（EditProfile 已正确渲染 uploaded CTA；PC 审核队列仅后端过滤 legacy identity，前端既有 kind 词表/历史展示保持）；仅新增移动端双端 render 测试。
- 不修改 `scripts/verify-3166.sh` 与 `docs/evidence/3166/**` 历史冻结证据；不改 `docs/evidence` 下其他 issue 的证据/计划。
- 不处理 #3019 中除证件重传后核身状态机之外的其他验收项（如其他 ops-followup 项）；不修改生产/预生产数据或手工回填既有用户记录（存量 identity pending 由启动清理函数幂等处理）。
- 不新增 `40310` reasons 枚举或第二证件下单门槛（#3166 既有边界保持）；不调整支付/押金/订单流程。

### Workload

- Size: L
- Basis: 9 个后端实现文件 + 1 个新增后端集成测试文件 + 1 个修改旧测试文件 + 1 个移动端双端 render 测试 + 1 个证据 runner + 4 份文档更新 + 7 条证据合同行；无 migration、无新外部依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `backend/handlers/identity_requeue.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/user_management.go`
- `backend/handlers/face_verify_status.go`
- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/face_capture.go`
- `backend/handlers/identity_gate.go`
- `backend/handlers/face_review.go`
- `backend/main.go`

文档：

- `docs/cases/id-photos.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`

测试与证据脚本：

- `backend/handlers/identity_reverify_3836_test.go`
- `backend/handlers/identity_requeue_3166_test.go`
- `backend/handlers/id_photo_reset_3517_test.go`
- `frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx`
- `scripts/verify-3836.sh`

待更新（R4/R5 渲染验证对象，生产逻辑不改）：

- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/identity-invalidation-3161.test.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`

证据产物：

- `docs/evidence/3836/plan.md`
- `docs/evidence/3836/R1-reverify-state-machine.txt`
- `docs/evidence/3836/R2-review-guard.txt`
- `docs/evidence/3836/R3-legacy-cleanup-consistency.txt`
- `docs/evidence/3836/R4-h5-edit-render.txt`
- `docs/evidence/3836/R5-weapp-edit-render.txt`
- `docs/evidence/3836/R6-docs-sync.txt`
- `docs/evidence/3836/R7-build-regression.txt`
- `docs/evidence/3836/evidence.json`
- `docs/evidence/3836/pre-ready-3836.json`

*Model: DeepSeek V4.1 Flash 1214*

