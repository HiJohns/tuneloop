## Accepted Plan (Rev 4)

Issue: #3517 — [Follow-up][Feature] 证件照删除/替换后重置实名认证状态（认证非一次性）
Checks-Index: v1

Tags: code:go, code:js, doc

> 来源：Issue 正文（Owner 2026-12-15 #3486 复测补充：5 条期望状态机 + 4 条验收 + Refs #3486 #3314 #3196 #3160 #3170）+ Investigation Packet（2026-12-15T13:55Z，`plan_stale`，选项 1：基于当前 `origin/develop` 复用 #3161/#3166 实现）+ 本轮只读核对（`git fetch origin --prune` / `git show origin/develop:...` / `git grep` / `gh issue view` / `select-checks.sh`）。
> 修订原因：Rev 1 基于 pre-#3161/#3166 的 `origin/develop` 编写；`#3161`（`fc3a8d831`）与 `#3166`（`9b4c1c5e7`）已在规划后合入，落地了 `invalidatePrimaryIdentity` / `requeueIdentityReview` / `kind=identity` / `identity_invalidated_at`，与 Rev 1 的函数名、reason、批次范围与派生/文档口径冲突，Rev 2 改为复用并补全既有实现。Rev 3（`fixture_mismatch`，Investigation Packet 2026-12-15T20:14Z）：实测 `TestUpdateShipping` 与 `TestIntegration_Scenario2_WarehouseProcess` 的 fixture 同样只有 `id_photo_front`，登记为 F4/F5 纳入翻转清单与 `### Files`，并纳入 R7 定向回归集合；实现/行为口径与 Rev 2 完全一致。Rev 4（`fixture_mismatch`，计划缺口评论 2026-12-15T21:46Z）：`backend/handlers/weapp_staff_flow_test.go` 第 78/158/237 行存在同型 front-only fixture，登记为 F6/F7 并纳入 `### Files` 与 R7 定向回归集合；实现/行为口径与 Rev 3 完全一致。
> `[Core Update Required]`：同步 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/database/database.md` 与 `docs/cases/id-photos.md`；详见 `## Core Update`。
> **light 边界**：本轮 `/analyze` 仅使用只读命令；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree。行为与渲染证据（R1–R8）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` = `eeb4fba10`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| #3161 已提供统一第一证件失效入口 | `backend/handlers/identity_lifecycle.go:21-80` | `invalidatePrimaryIdentity(tx,userID,tenantID,side,verb,verifiedBefore)` 同事务清 `face_verified/face_verify_method/face_verified_at`、写 `audit_logs(action=identity_invalidated)`；但当前 pending 作废谓词为 `kind = 'registration'`，reason 常量 `identityInvalidationBatchRejectReason = "证件已变更，请重新采集"`；未覆盖 `kind=identity`/存量空 kind |
| #3166 已提供复审回流入口 | `backend/handlers/identity_requeue.go:18-73` | `IdentityReviewKind = "identity"`；`requeueIdentityReview(tx,userID)`：已采录 `real_name+id_card_no`、正反面齐备、且无任何 `status=pending` 批次（任意 kind）时幂等创建 `kind=identity` pending 批次 |
| 用户侧 POST/DELETE 已接入失效+回流 | `backend/handlers/user_onboarding.go:214-242`、`:403-425` | `UploadIDPhoto`/`DeleteIdPhoto` 的 `side=front/back` 在 `oldKey != ""` 时同事务调用 `invalidatePrimaryIdentity`，随后 `requeueIdentityReview`；`side=other` 只处理第二证件与 `second_doc` 批次，不触碰 `face_verified` |
| 管理员 POST/DELETE 仅接入回流，未重置实名 | `backend/handlers/user_onboarding.go:577-587`、`:667-679` | `AdminUploadIDPhoto`/`AdminDeleteIDPhoto`（front/back）事务只写列 + `requeueIdentityReview`；**不调用** `invalidatePrimaryIdentity`、不写审计/不通知 |
| `PUT /api/users/me` 已做归一化比较和前端失效，但待审批次过滤与 reason 分叉 | `backend/handlers/user_staff.go:2302-2408` | `frontInvalidated/backInvalidated` 时调用 `invalidatePrimaryIdentity`（含 `_changed` 固定后缀，即使清空）；随后又无条件把所有 pending 批次（**未排除 `second_doc`**）改为 `rejected` + `identityInfoInvalidatedBatchRejectReason` 字面量 `"身份信息已变更，请重新采集"`，覆盖前一次 reason；`requeueIdentityReview` 只在照片键变化时调用 |
| 管理员 `PUT /api/admin/user-management/:id` 仍直接写证件照 | `backend/handlers/user_management.go:136-185` | 接受 `id_photo_front/back` 直接 `Updates`，未归一化比较、未重置 `face_verified`、未作废 pending、未 requeue、无同值 no-op |
| 五态派生仍允许单面/忽略失效驳回不足 | `backend/handlers/face_verify_status.go:48-89`、`:98-141` | `none` 仅在 front/back/other 三张全空时返回；`face_verified=true` 优先于正反面齐备；`kind=identity` 参与派生（排除谓词仅 `second_doc`）；未忽略作废 reason 的 rejected 批次；批量 `latestFaceBatchStatuses` 只取 status，需同步过滤 |
| 第二证件独立口径（#3314/#3328） | `face_verify_status.go:16-18`、`identity_requeue_3166_test.go:227-237`、`face_capture_second_doc_3328_test.go` | `second_doc` 不参与五态；人脸提交/重提只作废人脸 pending；`second_doc` pending 独立保留；#3166 在已有 `second_doc` pending 时跳过新建 `identity` 批次 |
| 前端编辑资料页现状 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:101-130`、`:331-334` | 正反面已有 `handlePhotoChange -> refreshIdVerifyState()`；第二证件 `onChange` 仅在 `u` 为真时 `setIdPhotoOtherVerified(false)`，删除（`u === ''`）未重置本地状态且未刷新 `/api/users/me` |
| 既有断言/文档固化现状 | `backend/handlers/identity_invalidate_3161_test.go`、`identity_requeue_3166_test.go`、`face_verify_1789_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`、`warehouse_test.go`、`integration_test.go`、`weapp_staff_flow_test.go`、`docs/cases/id-photos.md:341-380,500-508`、`docs/spec/api/api.md:679,814-819,5633-5645`、`docs/spec/ui/ui.md:912-924`、`docs/spec/features.md:18`、`docs/spec/database/database.md:101` | #3161/#3166 已固化 `identity_invalidated_at`/`kind=identity`/`证件已变更，请重新采集`；#1789 固化 `id_card_no` 变更 reason `身份信息已变更，请重新采集`；F1–F7 的 front-only fixture 需要补 back（见 `## 被翻转的既有断言`）。F4–F7 为发货核身消费方（`face_verified=true` 但缺 `id_photo_back` → 新派生 `none` → `PUT /api/warehouse/orders/:id/shipping` 返回 `400 / 40002 "user id verification required"`）；Rev 3 时全量 gate（HEAD `796eb88dd` vs baseline `d682a83c5`）命中 F4/F5；Rev 4（HEAD `640f1c44f` vs `origin/develop`）命中 F6/F7 的 `TestShippingFlow_StaffToken` 与 `TestStaffFlow_UnauthenticatedDenied` 2 个 NEW failures |

## 1. 实现设计

### 1.1 后端：复用并收口统一失效/作废入口（`backend/handlers/identity_lifecycle.go`）

1. 保留 `invalidatePrimaryIdentity` 作为第一证件（front/back）替换/删除的**唯一**失效入口（不新增第二套 reset 函数）：
   - 同事务清 `users.face_verified=false`、`face_verify_method=NULL`、`face_verified_at=NULL`；
   - 写 `audit_logs(action=identity_invalidated)`（保持现有 `details.reason = id_photo_<side>_<changed|deleted>`）；
   - 将 pending 人脸批次的作废谓词从 `kind = 'registration'` 改为 **`kind IS DISTINCT FROM 'second_doc'`**（复用 `faceBatchKindPredicate` / `faceCaptureKindSecondDoc`，覆盖 `registration`、`identity` 与存量空 kind），reason 保持 `identityInvalidationBatchRejectReason = "证件已变更，请重新采集"`；**`second_doc` pending 保留**。
2. 新增内部 helper `rejectPendingFaceBatches(tx *gorm.DB, userID, reason string) error`（同谓词 `status='pending' AND kind IS DISTINCT FROM 'second_doc'`），供 `PUT /api/users/me` 的 `real_name`/`id_card_no` 信息变更复用；`invalidatePrimaryIdentity` 复用该 helper 以消除重复 SQL。
3. 新增常量 `identityInfoInvalidatedBatchRejectReason = "身份信息已变更，请重新采集"`（复用 #1789 既有字面量），不改变既有两套语义化 reason 文案：
   - 证件照替换/删除（主证件）→ `证件已变更，请重新采集`（#3161 已入文档/测试）；
   - `real_name`/`id_card_no` 信息变更 → `身份信息已变更，请重新采集`（#1789 测试保持）。
4. 新增内部判定 `isInvalidatedFaceBatchReason(reason string) bool` 与共享 SQL 片段（Derive 单条/批量共用），识别上述两种作废 reason；DB 仍落 `rejected` + reason（不新增状态、不删批次留审计）。

### 1.2 后端：统一派生规则（`backend/handlers/face_verify_status.go`）

1. **证件不齐优先 → `none`**（`target_semantics`，单条 `deriveIdVerifyStatusAndReason` 与批量 `deriveIdVerifyStatusBulk` 同步）：
   - 判定改为：`id_photo_front` 或 `id_photo_back` 任一为空/缺失（`id_photo_other` 任意）→ `none`，优先于 `face_verified` 与批次判定；
   - 新增 `hasIdCardPair(*models.User) bool` 供单条/批量共用。
2. **忽略被作废的 rejected 批次**：
   - 最新人脸批次查询（单条）与 `latestFaceBatchStatuses`（批量 `DISTINCT ON`）使用同一附加谓词：排除 `status='rejected' AND COALESCE(reject_reason,'') IN (?, ?)`（两个作废 reason）；
   - 被作废批次不参与最新批次选择，视为无有效批次：正反面齐備且 `face_verified=false` → `uploaded`（`id_verify_reject_reason=""`）；
   - 真实审核驳回 reason（如“身份证照片不清晰或不完整…”）仍返回 `rejected` + 原原因（#3486 保持）；
   - `kind=second_doc` 排除谓词 `faceBatchKindPredicate` 保持不变；`kind=identity` 继续作为人脸/采集批次参与五态（#3166 保持）。
3. 容错边界保持：批次查询失败 `log.Printf` 后按 `uploaded`（不 panic、不静默 `verified`）；空 `userIDs` 批量返回空映射。

### 1.3 后端：所有证件照入口一致接入

| 入口 | 文件 | 行为 |
|---|---|---|
| `POST /api/user/id-photo`（front/back） | `backend/handlers/user_onboarding.go::UploadIDPhoto` | 复用现有事务：写列 + `oldKey != ""` 时 `invalidatePrimaryIdentity` + `requeueIdentityReview`；`side=other` 保持只重置 `id_photo_other_verified=false` + pending `second_doc` 幂等建批，不触碰 `face_verified`、不写 `identity_invalidated` 审计 |
| `DELETE /api/user/id-photo`（front/back） | `backend/handlers/user_onboarding.go::DeleteIdPhoto` | 复用现有事务：仅 `oldKey != ""` 时 `invalidatePrimaryIdentity(..., "deleted", ...)`；`side=other` 保持清空第二证件列 + 拒绝 pending `second_doc`，不触碰 `face_verified` |
| `POST /api/admin/user-management/:id/id-photo`（front/back） | `backend/handlers/user_onboarding.go::AdminUploadIDPhoto` | 查询目标用户的 `id_photo_front/back, face_verified, tenant_id`；同事务写列 + 若该侧旧值非空则 `invalidatePrimaryIdentity(tx, targetID, targetTenantID, side, "changed", oldFaceVerified)`（与用户侧一致，写审计），随后 `requeueIdentityReview`；事务成功后若发生失效则 `notifyPrimaryIdentityInvalidated(db, targetTenantID, targetID)` |
| `DELETE /api/admin/user-management/:id/id-photo`（front/back/other） | `backend/handlers/user_onboarding.go::AdminDeleteIdPhoto` | front/back：同事务写空 + 若 `oldKey != ""` 则 `invalidatePrimaryIdentity(..., "deleted", ...)` + `requeueIdentityReview` + 事务后通知；other：保持清空第二证件列 + 拒绝 pending `second_doc`，不改 `face_verified` |
| `PUT /api/users/me` | `backend/handlers/user_staff.go::UpdateCurrentUser` | 保留归一化比较同值 no-op（#1807）；`frontInvalidated || backInvalidated`（值实际变化且旧值非空）时调用 `invalidatePrimaryIdentity`，verb 按新值是否为空取 `"deleted"`/`"changed"`；**删除原有无条件拒绝全部 pending 的代码块**（不再误拒 `second_doc`、不再覆盖照片失效 reason）；仅 `real_name`/`id_card_no` 实际变化时调用 `rejectPendingFaceBatches(..., identityInfoInvalidatedBatchRejectReason)`；仅照片键变化时 `requeueIdentityReview`；`id_photo_other` 继续忽略、不触及 `face_verified` |
| `PUT /api/admin/user-management/:id` | `backend/handlers/user_management.go::Update` | 对 `id_photo_front/back` 用 `normalizeMediaKey` 与现值比较：仅值变化才写归一化 key；旧值非空且变化时同事务 `invalidatePrimaryIdentity(tx, user.ID, tenant, side, verb, oldFaceVerified)` + `requeueIdentityReview`，事务成功后通知；同值不写列、不重置、不写审计；仅有同值照片字段时返回 `code:20000` 成功 no-op（不再 400「未提供可修改的内容」）；`membership_level_id`/`status` 行为不变 |

- 所有入口遵循“照片列写入与失效/作废同事务”：任一 DB 失败返回显式 5xx（沿用各 handler 50004/50000），不得静默 200。
- 首次上传（该侧旧值为空）不触发 `invalidatePrimaryIdentity`、不写审计/不通知（#3161 保持）；`side=other` 操作永不改 `face_verified`，pending 人脸批次不受影响。
- 审核 `kind=identity` 批次时的 approve/reject 实现不改（既有 #3166）；仅确保派生/入口一致。

### 1.4 前端：编辑资料页第二证件刷新（`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`）

1. 第二证件 `IdPhotoUploader.onChange` 改为：`setIdPhotoOther(u || ''); setIdPhotoOtherVerified(false); refreshIdVerifyState()`（上传与删除均重置本地第二证件认证态并重取 `/api/users/me` 权威态）。
2. 正反面沿用既有 `handlePhotoChange -> refreshIdVerifyState()`；刷新后 UI 按后端返回渲染：
   - 删除任一面 → `face_verified=false` 且正反面不齐（`hasIdCardPair=false`）→ 置灰「上传身份证正反面后开启实名认证」，无「✅ 已认证」；
   - 替换任一面 → `face_verified=false`；若 #3166 已入队 `kind=identity` pending，`id_verify_status=pending_review` → 显示「⏳ 实名认证待审核」且无已认证卡；若未入队则 `uploaded` → 显示「身份证照片已上传 / 待完成人脸识别 / 发起人脸识别」，无已认证卡；
   - 删除/替换第二证件 → 不改变已认证绿卡（`face_verified` 仍为 true 时继续显示「✅ 已认证」），仅刷新 `/api/users/me`。
3. 前端不新增自行推导状态逻辑；`FaceVerify.jsx` 产品代码不改，回归 uploaded 状态仍渲染快门「拍照」。

### 1.5 测试与证据 runner

- 新增 `backend/handlers/id_photo_reset_3517_test.go`（复用 `testfixtures.SetupTestDB` / `testutil` / gin，禁止自建连接与局部 DDL）：
  - `TestUserIdPhotoReset3517`（R1）：用户侧替换/删除 front/back、替换/删除 other、认证前首次上传/替换删除；断言 DB `face_verified`/`face_verified_at`/`face_verify_method`/`id_photo_other_verified`/批次 status+reject_reason/中文 reason/audit/notify/pending second_doc 保留/派生状态；输出 6 token（见合同）。
  - `TestAdminIdPhotoReset3517`（R2）：管理员上传替换 front、删除 back、删除 other（用户已认证）；断言与用户侧同规则 + 审计/通知 + `A1/A2/A3` token。
  - `TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517`（R3）：mock IAM 参照 `face_verify_1789_test.go`；覆盖 `PUT /api/users/me` 替换 back、同值重提交、清空 front、仅传 `id_photo_other`（被忽略）+ `PUT /api/admin/user-management/:id` 替换 front 与同值重提交；断言 face 字段、pending 人脸批次 reason、`second_doc` pending 保留、审计/通知、派生状态；输出 `P1..P6` token。
  - `TestDeriveIdVerifyStatusIdPhotoReset3517`（R4）：单条/批量 front-only、back-only、other-only、verified 但缺 back → none；invalidated rejected（两种 reason）忽略 → uploaded/空原因；真实 rejected 保留；second_doc 排除；`GET /api/users/me` 替换后（有 core info → `pending_review`；无 core info → `uploaded`）与删除后 `none`；输出 `D1..D6` token。
- 更新既有 front-only fixture（见 `## 被翻转的既有断言`）：`face_verify_1789_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`、`warehouse_test.go`（F4）、`integration_test.go`（F5）、`weapp_staff_flow_test.go`（F6/F7，含第 78/158/237 行三处 fixture）。
- 新增 page-smoke `frontend-mobile/scripts/page-smoke/id-photo-reset-3517.test.jsx`（`@testing-library/react` 真 `render(` + `fireEvent` + `waitFor`，weapp/H5 双端 EditProfile + weapp FaceVerify；mock `IdPhotoUploader` 暴露上传/删除按钮，参照 `face-verify-ux-3486.test.jsx`）：
  - 初始 verified → 显示「✅ 已认证」（FE1）；
  - 删除正面 → 刷新返回 face=false/front 空/status none → 置灰待上传、无已认证（FE2）；
  - 替换正面，刷新返回 face=false/pair 齐/status pending_review → 待审核面板、无已认证（FE3）；刷新返回 status uploaded → 「身份证照片已上传」+「待完成人脸识别」+「发起人脸识别」CTA（FE4）；
  - FaceVerify uploaded + 双面 → 出现「拍照」且无已认证卡（FE5）；
  - 删除第二证件 → 触发刷新 `/api/users/me` 且已认证绿卡保留（FE6）。
- 新增证据 runner `scripts/verify-3517.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3517`；末行 `verify_lib_finish 3517`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；`FIX_REF` 在 fix commit 后 pin 为不可变 commit）：
  - r1–r4：`cd backend && go test ./handlers -run '<TestName>' -count=1 -v`，提取 token；
  - r5：`cd frontend-mobile && node node_modules/vitest/vitest.mjs run --config vitest.config.js scripts/page-smoke/id-photo-reset-3517.test.jsx -t '<filter>'`，提取 token；
  - r6：文档静态断言（`grep -Fq` 检查 5 份文档的 #3517 新口径标记）；
  - r7：`cd backend && go test ./handlers -run 'TestDeriveIdVerifyStatus|TestUpdateCurrentUser_SameValue_KeepsBatches|TestUpdateCurrentUser_IdentityChange_InvalidatesBatches|TestUploadIDPhoto_SecondDocTriggersReview|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch|TestFaceCapture_Status|TestFaceCaptureStatus_SecondDocOnly_3314|TestDeriveIdVerifyStatusAndReason_3486|TestIdentity3161|TestIdentityRequeue|TestFaceCaptureStatusAssets_3491|TestDeriveIdVerifyStatus_SecondDocKind_3314|TestLatestFaceBatchStatuses_3314|TestCheckIdentityForOrder_SecondDocPending_3314|TestUpdateShipping|TestIntegration_Scenario2_WarehouseProcess|TestShippingFlow_StaffToken|TestStaffFlow_UnauthenticatedDenied|TestReceiveFlow_StaffToken' -count=1`，输出 `REGRESSION_EXIT=<rc>`；
  - r8：`cd backend && go build ./...` + `cd frontend-mobile && npx eslint src/pages-weapp/profile/edit/EditProfile.jsx`（统计 `no-undef` 错误为 0），输出 `GO_BUILD_EXIT` / `ESLINT_UNDEF` / `ESLINT_EXIT`。

## 被翻转的既有断言（语义变更，强制）

| # | 文件:行 | 旧期望（修前口径） | 新期望（修后口径，本单执行） | 理由 | 红绿实证 |
|---|---|---|---|---|---|
| F1 | `backend/handlers/face_verify_1789_test.go:53-113`（`TestDeriveIdVerifyStatus_Verified/PendingReview/Rejected/Uploaded/LatestBatch` + `setupVerifyUser`） | fixture 仅塞 `id_photo_front`，即断言 `verified`/`pending_review`/`rejected`/`uploaded` | 上述用例 fixture 补 `id_photo_back` 后保留原期望；新增断言 front-only/back-only/other-only/verified 缺面 → `none`（R4 `D2_MISSING_PAIR_NONE`） | #3517 期望 2 明确「证件不齐时应为待上传（none/不满足实名条件）」；旧 fixture 编码了 front-only 也直接 uploaded/verified 的语义 | 修前 front-only 返回 uploaded；修后同一 seed 返回 none（D2 断言正面），双面 fixture 返回原状态 |
| F2 | `backend/handlers/face_capture_1790_test.go:119-146`（`TestFaceCapture_Status`） | 仅更新 `id_photo_front` 后期望 `id_verify_status=pending_review` | fixture 同时写入 `id_photo_front` 与 `id_photo_back`，原 `pending_review` 期望保持；R4 另证 front-only → none | 同 F1：派生要求正反面齐 | 若仍只写 front 则派生 none、该断言必红；补 back 后 PASS |
| F3 | `backend/handlers/face_verify_second_doc_3314_test.go:219-238`（`TestFaceCaptureStatus_SecondDocOnly_3314`） | 两个用户仅塞 `id_photo_front`，期望 `uploaded` / `pending_review` | 两个 fixture 均补 `id_photo_back`，原期望（`uploaded` / `pending_review`，`latest_batch` 只含人脸）保持 | 同 F1；#3314 的 second_doc 排除语义不翻转 | 补 back 后 `S1`/`S3` token 保持 1 |
| F4 | `backend/handlers/warehouse_test.go:62-98`（`TestUpdateShipping`） | 第 76 行 fixture 仅写 `face_verified=true` + `id_photo_front`；期望发货 `PUT /api/warehouse/orders/:id/shipping` 返回 `200 / 20000`、运费 `100` 分 | 该 fixture 补 `id_photo_back`（双面齐 + `face_verified=true`），原期望（`200 / 20000`、运费 `100` 分）保持 | 新派生 D-1：`face_verified=true` 但缺 `id_photo_back` → `none` → 发货核身拒绝 `400 / 40002 "user id verification required"`（全量 gate 实测 NEW failure）；该用例语义只是发货金额校验，不是派生断言 | 只写 front 时 `TestUpdateShipping` 红（400）；补 back 后 PASS（R7 含该用例，基线 `d682a83c5` 上原为 PASS） |
| F5 | `backend/handlers/integration_test.go:115-188`（`TestIntegration_Scenario2_WarehouseProcess`） | 第 151 行 fixture 仅写 `face_verified=true` + `id_photo_front`；期望发货 `PUT /api/warehouse/orders/:id/shipping` 返回 `200 / 20000`、`message=success` | 该 fixture 补 `id_photo_back`（双面齐 + `face_verified=true`），原期望（`200 / 20000`、`success`）保持 | 同 F4：缺 `id_photo_back` 使派生为 `none`，发货被 `400 / 40002` 拒绝（全量 gate 实测 NEW failure） | 只写 front 时 `TestIntegration_Scenario2_WarehouseProcess` 红（400）；补 back 后 PASS（R7 含该用例，基线 `d682a83c5` 上原为 PASS） |
| F6 | `backend/handlers/weapp_staff_flow_test.go:78`（`TestShippingFlow_StaffToken`） | 第 78 行 fixture 仅写 `face_verified=true` + `id_photo_front`；期望发货 `PUT /api/warehouse/orders/:id/shipping` 返回 `200 / 20000`、`status=shipped`、运费 `100` 元 | 该 fixture 补 `id_photo_back`（双面齐 + `face_verified=true`），原期望（`200 / 20000`、`shipped`、运费 `100` 元）保持 | 同 F4：缺 `id_photo_back` 使派生为 `none` → 发货被 `400 / 40002 "user id verification required"` 拒绝（全量 gate HEAD `640f1c44f` vs `origin/develop` 实测 NEW failure） | 只写 front 时 `TestShippingFlow_StaffToken` 红（400）；补 back 后 PASS（R7 含该用例） |
| F7 | `backend/handlers/weapp_staff_flow_test.go:158,237`（`TestReceiveFlow_StaffToken` + `TestStaffFlow_UnauthenticatedDenied`） | 第 158 行与第 237 行 fixture 均仅写 `face_verified=true` + `id_photo_front`；第 237 行期望发货 `PUT /api/warehouse/orders/:id/shipping` 返回 `200 / 20000`，第 158 行 `TestReceiveFlow_StaffToken` 走 `InspectReturn` 未触发核身前置 | 两处 fixture 均补 `id_photo_back`（双面齐 + `face_verified=true`），原期望（`200 / 20000`；收货分支行为）保持 | 第 237 行同 F4/F6 缺 `id_photo_back` 使派生为 `none` → 发货被 `400 / 40002` 拒绝（全量 gate HEAD `640f1c44f` 实测 NEW failure）；第 158 行为同型 fixture，为对称一并补 back | 只写 front 时 `TestStaffFlow_UnauthenticatedDenied` 红（400）；补 back 后 PASS；`TestReceiveFlow_StaffToken` 保持 PASS（R7 含两用例） |

**不改变的既有断言（显式声明「保持」）**

- `backend/handlers/identity_invalidate_3161_test.go`：替换/删除第一证件清 `face_verified/method/at`、审计 reason `id_photo_<side>_changed/deleted`、通知、pending `registration` 作废、首次上传无副作用、第二证件不改 `face_verified` —— 全部保持；本单只扩展被作废批次覆盖 `kind IS DISTINCT FROM 'second_doc'`。
- `backend/handlers/identity_requeue_3166_test.go`：`kind=identity` 建批/幂等/单 pending/仅已采录且双面齐备成批/删除不成批/admin 路径回流/已有 `second_doc` pending 不抢占且保持 pending/`PUT /api/users/me` 照片变化回流与同值不新建/重新上传达 `pending_review` 与 approve 恢复 verified —— 全部保持；R4 `D4` 明确 `pending_review` 为当前 #3166 口径。
- `backend/handlers/face_verify_1789_test.go::TestUpdateCurrentUser_IdentityChange_InvalidatesBatches`（`id_card_no` 变更清 face 字段、pending 作废 reason `身份信息已变更，请重新采集`）与 `TestUpdateCurrentUser_SameValue_KeepsBatches`（same-value 保留 face/pending）—— 保持。
- `backend/handlers/face_verify_reject_reason_3486_test.go`：真实 rejected reason、second_doc 排除、pending 无原因、最新批次优先、verified 忽略旧 rejected —— 保持。
- `backend/handlers/user_id_photos_test.go` 第二证件上传/删除、`face_capture_second_doc_3328_test.go` 与 `face_verify_second_doc_3314_test.go` 其余用例 —— 保持。
- `scripts/verify-3161.sh`、`scripts/verify-3166.sh` 本单不修改；其 pinned evidence 回归由 R7 覆盖。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` 接口 `POST/DELETE /api/user/id-photo`、admin `POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/admin/user-management/:id`、`GET/PUT /api/users/me` | #3161/#3166 已写入用户侧失效/回流，但写「作废 pending registration 批次」；未写过 admin 上传/删除/PUT 重置与派生 `none` 收紧/无效 rejected 忽略；`id_verify_status` 未说明 front/back 任一缺失 → none 与忽略作废 reason | 更新 `#3161/#3517 重置规则`：front/back 值实际变化（用户/管理员 POST·DELETE、`PUT /api/users/me` 含清空/替换、管理员 PUT）同事务清 `face_verified/face_verified_at/face_verify_method`，作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 人脸批次（reason `证件已变更，请重新采集`），写 `identity_invalidated` 审计并发系统消息；信息变更（real_name/id_card_no）作废非 second_doc pending（reason `身份信息已变更，请重新采集`）；同值 no-op；`side=other` 只重置第二证件不改 `face_verified`；`id_verify_status` 判定第 1 步改为 front/back 任一缺失 → `none`，被作废 reason 的 rejected 批次不参与派生；回写替换后按 #3166 可能 `pending_review`（已采录+双面齐+无 pending）否则 `uploaded`，删除任一面后 `none` | 核心 API 文档必须与 #3161/#3166/#3517 合并后的实现一致 |
| `docs/spec/ui/ui.md` 实名认证区块与证件照删除说明 | 已认证行仅写「无（信息变更需重新核身）」；未写删除/替换后即时回退状态与第二证件刷新 | 在实名认证区块补充 `#3517`：`face_verified=true` 用户删除正面/反面任一张刷新后立即回置灰「上传身份证正反面后开启实名认证」（`id_verify_status=none`）；替换任一面刷新后不再显示已认证：若 `pending_review` 显示「⏳ 实名认证待审核」，若 `uploaded` 显示「身份证照片已上传 / 待完成人脸识别 / 发起人脸识别」；删除/替换第二证件不改变已认证绿卡（仅刷新 `/api/users/me` 第二证件态）；数据来源 `GET /api/users/me` 即时刷新 | UI 契约需覆盖“认证非一次性”状态回退与第二证件本地状态重置 |
| `docs/spec/features.md` 实名核身与证件审核 | 写第一证件替换/删除作废实名（#3161），未写状态回退（none/pending_review/uploaded）、全部入口一致与第二证件独立 | 在实名核身条目补充 `#3517`：身份证正/反面照片替换或删除视为身份信息变更，重置 `face_verified` 并作废 pending 人脸批次；证件不齐（任一面缺失）派生 `none`（待上传），替换后按 #3166 回流 `pending_review` 或回 `uploaded`；用户/管理员上传删除与资料保存（含清空/替换）全部入口一致；同值重提交不误重置；第二证件替换/删除只重置第二证件认证态并重审，不影响 `face_verified` | 功能需求文档与 #3161/#3166/#3517 对齐 |
| `docs/spec/database/database.md` `face_capture_batches` 说明 | 写「信息变更（real_name/id_card_no/证件照）时 pending 批次自动作废（rejected, reason=身份信息已变更…）」，未区分 reason、second_doc 排除与 face 字段重置/派生忽略 | 补充 `#3517/#3161`：证件照变更同事务清 `users.face_verified/face_verified_at/face_verify_method`；pending 人脸批次作废谓词 `kind IS DISTINCT FROM 'second_doc'`；主证件照片变更 reason `证件已变更，请重新采集`，real_name/id_card_no 变更 reason `身份信息已变更，请重新采集`；派生时两种作废 reason 的 rejected 批次视为无效（不展示审核未通过）；`second_doc` pending 独立保留 | DB/派生权威说明需与实现及 #3314/#3328/#3161/#3166 对齐 |
| `docs/cases/id-photos.md` 五态/信息变更/证件变更复审回流 | 五态 `none` 仅写三张全空；`#3161/#3166` 已写失效与回流但未写 admin PUT、pending 谓词、作废 reason 忽略与证件不齐 none；#3166 覆盖入口缺 admin PUT | 新增「证件照变更与认证重置（#3517）」节：① 已认证后替换/删除 front/back（用户/管理员 POST·DELETE、`PUT /api/users/me` 含清空/替换、管理员 PUT）重置 `face_verified/at/method`、作废非 `second_doc` pending 人脸批次（reason `证件已变更，请重新采集`）、写审计/通知、按 #3166 回流；② 删除任一面后正反面不齐派生 `none`（不满足实名条件）；替换后双面齐按 #3166 回流 `pending_review`（未回流时 `uploaded`）；③ 替换/删除 other 只重置第二证件态与 `second_doc` 批次，不改 `face_verified`；④ 同值不误重置、未认证首次上传链路不变；五态表 `none` 改为 front/back 任一缺失；补充作废 rejected 原因（两种）不参与派生/不显示审核未通过；#3166 覆盖入口补 `PUT /api/admin/user-management/:id` | Issue 明确要求先同步用例文档，作为审计主对照 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 用户侧证件照替换/删除重置认证态 + 第二证件安全 | `backend/handlers/user_onboarding.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/id_photo_reset_3517_test.go` | `POST /api/user/id-photo`、`DELETE /api/user/id-photo` / `bash scripts/verify-3517.sh r1` | 已认证替换/删除 front、back，替换/删除 other，认证前首次上传/替换删除 | backend / Go gin 路由（PG 测试库） | 替换/删除 front/back → `face_verified=false`/at=nil/method=nil、pending 人脸批次 rejected reason=`证件已变更，请重新采集`、`second_doc` pending 保留、审计/通知；删除后派生 none；other 操作不改 `face_verified`；认证前首次上传无审计无回流；`U1_REPLACE_RESET=1` `U2_DELETE_NONE=1` `U3_OTHER_REPLACE_SAFE=1` `U4_OTHER_DELETE_SAFE=1` `U5_PREAUTH_FIRST_UPLOAD=1` `U6_PREAUTH_REPLACE_DELETE=1` | `bash scripts/verify-3517.sh r1` → `docs/evidence/3517/R1-user-reset.txt` |
| R2 管理员 POST/DELETE 证件照重置认证态 | `backend/handlers/user_onboarding.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/id_photo_reset_3517_test.go` | `POST /api/admin/user-management/:id/id-photo`、`DELETE /api/admin/user-management/:id/id-photo` / `bash scripts/verify-3517.sh r2` | 管理员替换 front、删除 back、删除 other（用户已认证） | backend / Go gin 路由（PG 测试库） | 上传/删除 front/back 重置 face 字段、作废非 second_doc pending 人脸批次 reason、写审计/通知、保留 `second_doc` pending；删除 other 不改 `face_verified`、清第二证件态并拒绝 pending `second_doc`；`A1_ADMIN_UPLOAD_RESET=1` `A2_ADMIN_DELETE_NONE=1` `A3_ADMIN_OTHER_SAFE=1` | `bash scripts/verify-3517.sh r2` → `docs/evidence/3517/R2-admin-reset.txt` |
| R3 PUT `/api/users/me` 与 `PUT /api/admin/user-management/:id` 替换/清空重置 + 同值不误重置 | `backend/handlers/user_staff.go`、`backend/handlers/user_management.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/id_photo_reset_3517_test.go` | `PUT /api/users/me`、`PUT /api/admin/user-management/:id` / `bash scripts/verify-3517.sh r3` | 已认证替换 back、原样重提交、清空 front、仅传 id_photo_other；管理员 PUT 替换 front/原样重提交 | backend / Go gin 路由 + mock IAM（PG 测试库） | 变化/清空 → 重置 face + pending 非 second_doc 人脸批次作废 + reason 正确 + second_doc pending 保留 + 派生 uploaded/none + 审计/通知；同值不重置；仅 other 不清 face；管理员 PUT 同规则且同值 no-op；`P1_PUT_REPLACE_RESET=1` `P2_PUT_SAME_KEEP=1` `P3_PUT_CLEAR_NONE=1` `P4_PUT_OTHER_SAFE=1` `P5_ADMIN_PUT_RESET=1` `P6_ADMIN_PUT_SAME_KEEP=1` | `bash scripts/verify-3517.sh r3` → `docs/evidence/3517/R3-put-reset.txt` |
| R4 派生语义：证件不齐 none + 无效 rejected 忽略 + 批量同源 + `/api/users/me` 即时反映 | `backend/handlers/face_verify_status.go`、`backend/handlers/id_photo_reset_3517_test.go` | `deriveIdVerifyStatusAndReason`、`deriveIdVerifyStatusBulk`、`GET /api/users/me` / `bash scripts/verify-3517.sh r4` | front-only/back-only/other-only/verified 缺 back；invalidated rejected 最新批次（两种 reason）；真实 rejected；second_doc；替换后（有/无 core info）与删除后 | backend / Go gin 路由（PG 测试库） | 不齐 → none（单条+批量一致）；invalidated rejected 忽略 → uploaded/空原因；真实 rejected 保留；second_doc 排除；`/api/users/me` 替换后有 core info 且无 pending → pending_review、无 core info → uploaded，删除后 none；`D1_INVALIDATED_IGNORED=1` `D2_MISSING_PAIR_NONE=1` `D3_BULK_SAME=1` `D4_USERS_ME_REPLACE_PENDING=1` `D5_USERS_ME_DELETE_NONE=1` `D6_USERS_ME_REPLACE_UPLOADED=1` | `bash scripts/verify-3517.sh r4` → `docs/evidence/3517/R4-derive-status.txt` |
| R5 编辑资料页/核身入口回归：删除/替换后 UI 回待上传/待审核/待认证，第二证件删除刷新 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-reset-3517.test.jsx` | `render(` + `fireEvent`（vitest jsdom weapp + H5，EditProfile + FaceVerify） / `bash scripts/verify-3517.sh r5` | 已认证初始化 → 删除正面 → 替换正面（pending_review / uploaded）→ 删除第二证件；FaceVerify uploaded | mobile / jsdom 真实渲染 | 初始显示已认证；删除正面后同页刷新 `/api/users/me` 转置灰待上传且无已认证；替换后显示待审核或 uploaded 面板且无已认证；FaceVerify uploaded 出现快门「拍照」；删除第二证件触发刷新且已认证绿卡保留；`FE1_VERIFIED_CARD=1` `FE2_DELETE_FRONT_RESET=1` `FE3_REPLACE_PENDING_RESET=1` `FE4_REPLACE_UPLOADED_CTA=1` `FE5_FACE_VERIFY_ENTRY=1` `FE6_OTHER_DELETE_REFRESH=1` | `bash scripts/verify-3517.sh r5` → `docs/evidence/3517/R5-frontend-reset.txt` |
| R6 核心文档与用例文档口径同步 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/database/database.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3517.sh r6` | 仓库工作树（fix commit 后） | docs（Markdown 静态断言） | 5 份文档含 #3517 重置/派生/UI/入口一致口径；`DOC_CASES_3517=1` `DOC_API_3517=1` `DOC_UI_3517=1` `DOC_FEATURES_3517=1` `DOC_DB_3517=1` | `bash scripts/verify-3517.sh r6` → `docs/evidence/3517/R6-docs.txt` |
| R7 既有相关测试回归（#1789/#1807/#3161/#3166/#3314/#3328/#3486/#3491 及 F4–F7 发货用例等） | `backend/handlers/face_verify_1789_test.go`、`backend/handlers/face_capture_1790_test.go`、`backend/handlers/face_verify_second_doc_3314_test.go`、`backend/handlers/warehouse_test.go`、`backend/handlers/integration_test.go`、`backend/handlers/weapp_staff_flow_test.go`、`scripts/verify-3517.sh` | `bash scripts/verify-3517.sh r7` | 定向回归测试集合（fixture 按 F1–F7 更新后） | backend / Go 定向测试（PG 测试库） | 所有选中既有用例 exit 0，same-value/identity-change/second_doc/五态/驳回原因/#3161/#3166/F4–F7 发货不回归；`REGRESSION_EXIT=0` | `bash scripts/verify-3517.sh r7` → `docs/evidence/3517/R7-regression.txt` |
| R8 后端编译 + 变更前端文件 ESLint | `backend/handlers/identity_lifecycle.go`、`backend/handlers/face_verify_status.go`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3517.sh r8` | fix commit 后干净工作树 | backend / Go + mobile / ESLint | `cd backend && go build ./...` exit 0；变更前端文件 ESLint `no-undef` 计数 0；`GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | `bash scripts/verify-3517.sh r8` → `docs/evidence/3517/R8-build-lint.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R5 | render | jsdom 真 `render(` + `fireEvent` + `waitFor`（EditProfile weapp/H5 + FaceVerify） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 用户 `face_verified=true`、method=manual、at=now、front/back 双面、已采录 real_name/id_card_no、pending registration + pending second_doc；分别替换/删除 front/back、替换/删除 other；认证前用户首次上传/替换删除 | `bash scripts/verify-3517.sh r1`（`cd backend && go test ./handlers -run 'TestUserIdPhotoReset3517' -count=1 -v`） | `docs/evidence/3517/R1-user-reset.txt`（文本：provenance + token + RESULT） |
| R2 | 管理员操作同一已认证双面用户 + pending 人脸/second_doc 批次；上传 front、删除 back、删除 other | `bash scripts/verify-3517.sh r2`（`cd backend && go test ./handlers -run 'TestAdminIdPhotoReset3517' -count=1 -v`） | `docs/evidence/3517/R2-admin-reset.txt` |
| R3 | 已认证双面用户 pending registration + pending second_doc；PUT `/api/users/me` 替换 back、清空 front、同值、仅 other；管理员 PUT front 变化/同值；mock IAM 20000 | `bash scripts/verify-3517.sh r3`（`cd backend && go test ./handlers -run 'TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517' -count=1 -v`） | `docs/evidence/3517/R3-put-reset.txt` |
| R4 | 独立用户：front-only、back-only、other-only、verified 缺 back、invalidated rejected（两种 reason，双面齐）、真实 rejected（双面齐）、second_doc rejected；替换后（有/无 core info）与删除后 `/api/users/me` | `bash scripts/verify-3517.sh r4`（`cd backend && go test ./handlers -run 'TestDeriveIdVerifyStatusIdPhotoReset3517' -count=1 -v`） | `docs/evidence/3517/R4-derive-status.txt` |
| R5 | `/api/users/me` 打桩 verified→删除 front 后 face_verified=false/status=none/front 空→替换后待审核（pending_review）及 uploaded 两种→删除 second 证件触发刷新；weapp+H5 EditProfile + weapp FaceVerify；`IdPhotoUploader` 桩触发 `onChange` | `bash scripts/verify-3517.sh r5`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3517/R5-frontend-reset.txt` |
| R6 | 仓库内 5 份真身文档（api/ui/features/database/cases） | `bash scripts/verify-3517.sh r6`（`grep -Fq` 命中计数，无网络无 DB） | `docs/evidence/3517/R6-docs.txt` |
| R7 | 既有回归测试集合（fixture 按 F1–F7 更新后，含 `TestUpdateShipping`、`TestIntegration_Scenario2_WarehouseProcess`、`TestShippingFlow_StaffToken`、`TestStaffFlow_UnauthenticatedDenied`、`TestReceiveFlow_StaffToken`） | `bash scripts/verify-3517.sh r7`（`cd backend && go test ./handlers -run '<既有用例集合>' -count=1`） | `docs/evidence/3517/R7-regression.txt` |
| R8 | 仓库工作树（fix commit 后、dirty=false） | `bash scripts/verify-3517.sh r8`（`cd backend && go build ./...` + ESLint 变更文件） | `docs/evidence/3517/R8-build-lint.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3517`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在产物内恰好出现 1 次。
- ID set：R1 `{U1_REPLACE_RESET, U2_DELETE_NONE, U3_OTHER_REPLACE_SAFE, U4_OTHER_DELETE_SAFE, U5_PREAUTH_FIRST_UPLOAD, U6_PREAUTH_REPLACE_DELETE}`；R2 `{A1_ADMIN_UPLOAD_RESET, A2_ADMIN_DELETE_NONE, A3_ADMIN_OTHER_SAFE}`；R3 `{P1_PUT_REPLACE_RESET, P2_PUT_SAME_KEEP, P3_PUT_CLEAR_NONE, P4_PUT_OTHER_SAFE, P5_ADMIN_PUT_RESET, P6_ADMIN_PUT_SAME_KEEP}`；R4 `{D1_INVALIDATED_IGNORED, D2_MISSING_PAIR_NONE, D3_BULK_SAME, D4_USERS_ME_REPLACE_PENDING, D5_USERS_ME_DELETE_NONE, D6_USERS_ME_REPLACE_UPLOADED}`；R5 `{FE1_VERIFIED_CARD, FE2_DELETE_FRONT_RESET, FE3_REPLACE_PENDING_RESET, FE4_REPLACE_UPLOADED_CTA, FE5_FACE_VERIFY_ENTRY, FE6_OTHER_DELETE_REFRESH}`；R6 `{DOC_CASES_3517, DOC_API_3517, DOC_UI_3517, DOC_FEATURES_3517, DOC_DB_3517}`；R7 `{REGRESSION_EXIT}`；R8 `{GO_BUILD_EXIT, ESLINT_UNDEF, ESLINT_EXIT}`；不得出现计划外 token。
- language：中文用户文案逐字断言（`已认证`、`上传身份证正反面后开启实名认证`、`身份证照片已上传`、`待完成人脸识别`、`发起人脸识别`、`待审核`、`拍照` 等）；DB 批次 reason 断言精确中文 `证件已变更，请重新采集` 与 `身份信息已变更，请重新采集`；token 行输出 `NAME=<整数>`。
- derived values：`U*`/`A*`/`P*`/`D*`/`FE*`/`DOC_*` 为布尔标志（1 = 命中期望）；`REGRESSION_EXIT=0`、`GO_BUILD_EXIT=0`、`ESLINT_UNDEF=0`、`ESLINT_EXIT=0`。
- negative：若 `U1`/`U2`/`U5`/`U6` 任一为 0（未重置、reason 不符、误清 second_doc、首次上传误触发）即 FAIL；`U3`/`U4` 为 0（第二证件操作误改 face_verified 或 pending 人脸）即 FAIL；`A1`/`A2`/`A3` 为 0（管理员绕过或误清第二证件）即 FAIL；`P1`/`P3`/`P5` 为 0（PUT/管理员 PUT 未重置或 reason 错）或 `P2`/`P4`/`P6` 为 0（同值/仅 other 误重置）即 FAIL；`D1`/`D2`/`D3`/`D4`/`D5`/`D6` 为 0（invalidated rejected 仍展示 rejected、证件不齐非 none、批量分叉、`/api/users/me` 未即时反映）即 FAIL；R5 任一 `FE*` 为 0（删除/替换后仍显示已认证或未转对应面板、第二证件删除未刷新）即 FAIL；R6 任一 `DOC_*` 为 0 即 FAIL；R7 `REGRESSION_EXIT` 非 0 即 FAIL；R8 任一非 0 即 FAIL。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3517.sh r1` | `docs/evidence/3517/R1-user-reset.txt` | `U1_REPLACE_RESET=1` `U2_DELETE_NONE=1` `U3_OTHER_REPLACE_SAFE=1` `U4_OTHER_DELETE_SAFE=1` `U5_PREAUTH_FIRST_UPLOAD=1` `U6_PREAUTH_REPLACE_DELETE=1` | 同左 | 任一 token 为 0（front/back 替换删除未重置或 reason 不符、second_doc pending 被误清、第二证件操作误清 face_verified、首次上传误触发）即 FAIL | dev |
| R2 | `bash scripts/verify-3517.sh r2` | `docs/evidence/3517/R2-admin-reset.txt` | `A1_ADMIN_UPLOAD_RESET=1` `A2_ADMIN_DELETE_NONE=1` `A3_ADMIN_OTHER_SAFE=1` | 同左 | 任一 token 为 0（管理员入口绕过重置、审计/通知缺失、删除 other 误清 face_verified）即 FAIL | dev |
| R3 | `bash scripts/verify-3517.sh r3` | `docs/evidence/3517/R3-put-reset.txt` | `P1_PUT_REPLACE_RESET=1` `P2_PUT_SAME_KEEP=1` `P3_PUT_CLEAR_NONE=1` `P4_PUT_OTHER_SAFE=1` `P5_ADMIN_PUT_RESET=1` `P6_ADMIN_PUT_SAME_KEEP=1` | 同左 | 任一 token 为 0（PUT/管理员 PUT 替换或清空未重置、同值误重置、仅 other 误清 face_verified、second_doc pending 被误拒）即 FAIL | dev |
| R4 | `bash scripts/verify-3517.sh r4` | `docs/evidence/3517/R4-derive-status.txt` | `D1_INVALIDATED_IGNORED=1` `D2_MISSING_PAIR_NONE=1` `D3_BULK_SAME=1` `D4_USERS_ME_REPLACE_PENDING=1` `D5_USERS_ME_DELETE_NONE=1` `D6_USERS_ME_REPLACE_UPLOADED=1` | 同左 | 任一 token 为 0（invalidated rejected 仍显示 rejected、证件不齐非 none、批量分叉、`/api/users/me` 未反映新状态）即 FAIL | dev |
| R5 | `bash scripts/verify-3517.sh r5` | `docs/evidence/3517/R5-frontend-reset.txt` | `FE1_VERIFIED_CARD=1` `FE2_DELETE_FRONT_RESET=1` `FE3_REPLACE_PENDING_RESET=1` `FE4_REPLACE_UPLOADED_CTA=1` `FE5_FACE_VERIFY_ENTRY=1` `FE6_OTHER_DELETE_REFRESH=1` | 同左 | 任一 token 为 0（删除/替换后仍显示已认证或未转待上传/待审核/待认证、核身入口不可用、第二证件删除未刷新）即 FAIL | dev |
| R6 | `bash scripts/verify-3517.sh r6` | `docs/evidence/3517/R6-docs.txt` | `DOC_CASES_3517=1` `DOC_API_3517=1` `DOC_UI_3517=1` `DOC_FEATURES_3517=1` `DOC_DB_3517=1` | 同左 | 任一 `DOC_*` 为 0（Core Update / 用例文档未同步）即 FAIL | dev |
| R7 | `bash scripts/verify-3517.sh r7` | `docs/evidence/3517/R7-regression.txt` | `REGRESSION_EXIT=0` | 同左 | `REGRESSION_EXIT` 非 0（既有 same-value/identity-change/second_doc/五态/驳回原因/#3161/#3166 回归）即 FAIL | dev |
| R8 | `bash scripts/verify-3517.sh r8` | `docs/evidence/3517/R8-build-lint.txt` | `GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | 同左 | `GO_BUILD_EXIT` 非 0（后端编译失败）或 `ESLINT_UNDEF` 非 0 或 `ESLINT_EXIT` 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3517/R1-user-reset.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R2-admin-reset.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R3-put-reset.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R4-derive-status.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R5-frontend-reset.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R6-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R7-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3517/R8-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 状态机期望 = Issue #3517 正文 1–4 条 + 本轮 Investigation Packet 选项 1（复用 #3161/#3166 并补全）；② 五态派生与批次 kind 口径 = `docs/cases/id-photos.md` + `docs/spec/api/api.md:810-819,5633-5645`（#3314 second_doc 排除；#3166 identity 回流；#3486 原因同源）；③ 主证件失效 reason = `backend/handlers/identity_lifecycle.go:21` 既有 `证件已变更，请重新采集`，信息变更 reason = `backend/handlers/user_staff.go:2395` 与 `face_verify_1789_test.go:191` 既有 `身份信息已变更，请重新采集`；④ 入口清单 = `user_onboarding.go` 4 个 id-photo handler、`user_staff.go::UpdateCurrentUser`、`user_management.go::Update`、`identity_requeue.go::requeueIdentityReview`；⑤ 第二证件口径 = #3162/#3314/#3328（独立批次、不影响 face_verified）。
- **差异核对（开工即做）**：`git fetch origin --prune` 后核对 `git log --oneline -3 origin/develop`（本计划基于 `eeb4fba10`）；`git grep -n 'resetFaceVerificationOnIdPhotoChange\|faceBatchInvalidatedReason' origin/develop -- backend frontend-mobile` 应无命中（Rev 1 旧函数名已废弃）；`git grep -n 'invalidatePrimaryIdentity\|requeueIdentityReview\|IdentityReviewKind' origin/develop -- backend/handlers` 核对实现仍在。若他人已改同语义/签名冲突，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **语义翻转清单（#语义变更强制）**：F1–F7 见 `## 被翻转的既有断言`；已扫描 `backend/handlers/*_test.go` 中 `id_verify_status`/`deriveIdVerifyStatus` 及全量 gate 结果（Rev 3：HEAD `796eb88dd` vs baseline `d682a83c5`；Rev 4：HEAD `640f1c44f` vs `origin/develop`）：受“front/back 齐才派生”影响的 front-only fixture 为 `face_verify_1789_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`、`warehouse_test.go`（F4）、`integration_test.go`（F5）、`weapp_staff_flow_test.go`（F6/F7）；`face_verify_reject_reason_3486_test.go`、`face_capture_resume_3491_test.go`、`settlement_flow_test.go`、`identity_invalidate_3161_test.go`、`identity_requeue_3166_test.go` 已双面或无该派生断言。
- **检查模块执行（selector 唯一权威）**：`select-checks.sh --tags "status:accepted,size:M,needMore,code:go,code:js,doc" --files "backend/handlers/identity_lifecycle.go,backend/handlers/identity_requeue.go,backend/handlers/user_onboarding.go,backend/handlers/user_staff.go,backend/handlers/user_management.go,backend/handlers/face_verify_status.go,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx" --list` 选中 `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（`WARN:CHECK_CAP dropped=...` 为选择器 cap 截断，非错误）；`WARN:CHECK_UNKNOWN_TAG status:accepted,size:M,needMore` 来自 Issue 状态/规模标签而非任务类型，按标签忽略不映射检查模块。未选中模块按 `SKIP:CHECK_NOT_SELECTED <module>` 内联最小步骤：`api-path-check`（不新增/修改端点路径，路由已存在）、`silent-error-check`（DB 失败显式 5xx，查询容错不静默放行 verified）、`reachability`（所有入口为生产 handler）、`core-doc-check`（`## Core Update` + R6）、`frontend-ui-interaction-check`（R5 `render(` + `fireEvent`，不新增原生 HTML 交互标签）、`db-migration-check`（无模型/DDL/迁移变更）。
- **损坏/缺失输入拒绝规则**：`normalizeMediaKey(nil/缺省)` 按空串；PUT 缺省字段 = 不修改，显式 `""` = 清空并重置；删除 `oldKey == ""` 为 no-op（不重置、不审计）；管理员 PUT 同值照片字段返回 200 no-op；批次查询失败 `log.Printf` + 容错 uploaded（不得 panic 或静默 verified）；DB 写入/作废/审计失败必须显式 5xx（50004/50000），不得 200。
- **工具预检**：写 runner 前执行 `bash scripts/contract-tokens.sh --plan docs/evidence/3517/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list '3517'` 必须非空（零匹配判红，不得 skip）；`frontend-mobile/node_modules/vitest/vitest.mjs` 缺失时 runner 显式 `exit 2`，不得静默跳过 R5；`api-endpoint-check.sh --extract` 已确认 `POST/DELETE /api/user/id-photo`、`POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`、`PUT /api/admin/user-management/:id`、`GET /api/users/me` 均已注册（本单不新增端点路径）。
- **静态扫描盲区**：`git grep -n 'face_verified\|id_photo_front\|id_photo_back\|id_photo_other' backend/handlers --include='*.go'` 枚举写入点；除本计划列出的入口外，`user_management_idcard.go::RejectIdPhotos` 已清空证件照/实名/face_verified 并作废 pending（既有语义，不改）；注册会话回填（`registration_helpers.go`）发生在新用户转正（未认证），不触发重置；若发现其它绕过点回 Architect 补行，不私扩。
- **核心文档一致性**：4 份 `AGENTS.md` 核心文档 + `docs/cases/id-photos.md` 已在 `## Core Update` 逐份写清增量；现有条文与 Owner 需求不冲突，本单补充 #3517 细则并修正 #3161 旧 pending 谓词描述。
- **enum-validation**：不新增模型/DB 枚举或状态值；`identityInfoInvalidatedBatchRejectReason` 复用既有字面量 `身份信息已变更，请重新采集`，`identityInvalidationBatchRejectReason` 复用 `证件已变更，请重新采集`；批次状态 `pending/rejected/approved`、kind `registration/second_doc/identity`、五态 `none/uploaded/pending_review/verified/rejected` 均为既有值；`normalizeMediaKey`、`faceBatchKindPredicate`、`faceCaptureKindSecondDoc` 为既有符号。
- **import-removal**：本单不删除任何 import；后端新增 helper/常量仅使用既有包；`EditProfile.jsx` 仅改 `onChange` 回调并复用既有 `refreshIdVerifyState`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 `target_semantics`：证件不齐（front/back 任一缺失）派生为 `none`，优先于 `face_verified` 与批次；`other` 缺失不影响 | Architect（本单） | Issue #3517 期望 2 明确「证件不齐时应为待上传（none/不满足实名条件）」；与 `CheckIdentityForOrder` 的 `no_id_photo`、EditProfile `hasIdCardPair` 置灰面板一致 | 若审计要求保留旧“任意一张照片即 uploaded” → 需 Owner 改判并同步 docs；本单按 Issue 文案与新派生执行 |
| D-2 被作废 pending 人脸批次用 `status=rejected` + 固定 reason：主证件照片变更 `证件已变更，请重新采集`；`real_name`/`id_card_no` 变更 `身份信息已变更，请重新采集` | Architect（本单） | 两种 reason 均有既有代码/测试/文档依据（`identity_lifecycle.go:21`、`user_staff.go:2395`、`face_verify_1789_test.go:191`）；不新增 DB 状态；派生时两种 reason 均忽略（视为无有效批次 → 正反面齐则 `uploaded`） | 若审计要求两种场景统一成一字面量 → 需另行翻转 #1789 或 #3161 文档/测试并回 Architect；本单不翻转既有 reason 断言 |
| D-3 重置/作废范围：front/back 值实际变化（上传/删除/PUT 替换或清空/管理员同规则）才清 `face_verified/at/method` 并作废 pending 人脸批次；`kind IS DISTINCT FROM 'second_doc'`（覆盖 registration/identity/空 kind），`second_doc` pending 独立保留；同值 no-op；`side=other`/仅传 `id_photo_other` 永不改 `face_verified` | Architect（本单） | Issue #3517 期望 1–5 + 负例「只改第二证件不得清 face_verified；同值重提交不误重置（#1807）」；#3314/#3328 独立批次不变量；#3166 单 pending 回流行为保持 | 若审计要求保留 `PUT /api/users/me` 误拒 second_doc 的旧行为 → 与 #3328/#3517 冲突，回 `plan_gap` 重出方案 |
| D-4 管理员 `PUT /api/admin/user-management/:id` 纳入“所有入口一致”，同值返回 200 no-op；管理员 POST/DELETE/PUT 与用户侧共用 `invalidatePrimaryIdentity` + `requeueIdentityReview` + 审计/通知 | Architect（本单） | `backend/main.go` 已注册该路由且直接写证件照；Issue 要求所有入口不得绕过；Investigation Packet 明确补管理员入口 | 若审计认定管理员 PUT 不在范围 → 保留实现不破坏其它验收，可另立 follow-up 评估 UI 使用路径 |
| D-5 与 #3166 回流口径并存：替换后若已采录 core info + 双面齐 + 无任何 pending，则 `kind=identity` pending 使 `id_verify_status=pending_review`；若无 core info 或已有 pending（含 `second_doc`）则未回流时派生 `uploaded`；删除任一面后派生 `none` | Architect（本单） | #3166 已合入并固化（`identity_requeue_3166_test.go:310-327` 断言替换/重传后 `pending_review`、approve 恢复 verified；`docs/cases/id-photos.md:500-508`）；Investigation Packet 选项 1 要求按 #3161/#3166 重写预期；Issue #3517 的「回 uploaded」对未回流路径仍成立 | 若 Owner 要求回退 #3166 回流 → 另立 Issue 翻转 #3166 合同；本单不改 #3166 语义 |
| D-6 不新增 migration / 模型列 / 路由；不改 `GET /api/user/face-capture/status` 的 `latest_batch` 返回结构；不改 #3161/#3166 既有 verify 脚本 | Architect（本单） | 全部通过既有列 + 既有常量 + 既有派生函数完成；`latest_batch` 继续返回原始最新人脸批次，状态由 `id_verify_status` 输出 | 若审计要求 `latest_batch` 隐藏无效 rejected → 属新响应语义，需 Architect 更新计划并补测试 |
| D-7 真机/预生产观感由验收阶段 Ops 侧回评，不纳入本单合同行 | Architect（本单） | 与 #3486/#3166 同口径：R5 jsdom 真实渲染验证文案/控件/状态切换，weapp 真机按验收阶段人工复核 | 若 Owner 要求真机截图入本单 → 需另立 Ops-Followup 并在验收阶段处理，本单合同不变 |

## Out of Scope

- **人脸采集上传链路（`POST /api/user/face-capture`）、E证通自动核身、员工审核队列（`/admin/face-review`）**：不改；`kind=identity` 的 approve/reject 既有逻辑保持。
- **第二证件类型/介绍信（#3162 退役列）**：不写、不校验、不回填；历史只读列保持。
- **注册会话照片上传/转正回填（`POST /api/auth/registration-sessions/:id/id-photo`、`completeRegistrationFromSession`）**：新用户转正时无既有认证态，不改。
- **`VerifyWarningBar.jsx` / Profile 徽标 / 订单/发货列表展示代码**：不改；消费 `id_verify_status` 派生自动生效。
- **`GET /api/user/face-capture/status` 响应结构与 `latest_batch` 过滤**：不改（见 D-6）；`GET /api/users/me` 字段结构不改（仅派生值按新规则变化）。
- **`user_management_idcard.go::RejectIdPhotos`、`AdminUpdateIdCard`**：既有清空/重置语义保持，不重复改造。
- **#3161/#3166 的审计/通知文案与 `verify-3161.sh`/`verify-3166.sh`**：不修改（回归由 R7 覆盖）。
- **全量 `go test ./...` / `npm run smoke` / `npm run build:weapp` / 真机截图**：按 #2651 与 light 边界交批次 gate / Ops 回评，本单不做。

### Workload

- Size: M
- Basis: 5 个后端源文件（`identity_lifecycle.go`、`face_verify_status.go`、`user_onboarding.go`、`user_staff.go`、`user_management.go`）+ 1 个新后端测试文件 + 6 个既有测试 fixture 更新（`face_verify_1789_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`、`warehouse_test.go`、`integration_test.go`、`weapp_staff_flow_test.go`）+ 1 个前端页面小改（EditProfile）+ 1 个新 page-smoke 用例 + 1 个证据 runner + 5 份文档；8 条合同行；无 migration、无新增依赖、无路由变更、无模型字段变更
- Confidence: high

## Dependencies

无

### 证据来源

- Issue #3517 正文（Owner 2026-12-15 在 #3486 复测中补充：现状 4 条 + 期望状态机 5 条 + 文档 + 验收 + Refs #3486 #3314 #3196 #3160 #3170）。
- Investigation Packet（2026-12-15T13:55Z，`plan_stale`，选项 1 recommendation）。
- 代码实测（只读，`origin/develop` `eeb4fba10`）：`backend/handlers/identity_lifecycle.go`、`identity_requeue.go`、`user_onboarding.go:98-692`、`user_staff.go:2150-2468`、`user_management.go:136-185`、`face_verify_status.go:1-142`、`face_review.go:240-470`、`identity_gate.go:47-102`、`registration_helpers.go`、`user_management_idcard.go`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:64-134,312-342`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx`、`identity-invalidation-3161.test.jsx`。
- 文档：`docs/cases/id-photos.md:341-520`、`docs/spec/api/api.md:679,810-819,5633-5645`、`docs/spec/ui/ui.md:912-930`、`docs/spec/features.md:18`、`docs/spec/database/database.md:88-103`。
- 既有测试：`identity_invalidate_3161_test.go`、`identity_requeue_3166_test.go`、`face_verify_1789_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`、`face_verify_reject_reason_3486_test.go`、`face_capture_resume_3491_test.go`、`face_capture_second_doc_3328_test.go`、`settlement_flow_test.go`、`weapp_staff_flow_test.go`。

## Replay Availability

- 本单证据为**仓库内可复跑的 Go 定向测试 + vitest/jsdom 渲染用例 + 文档静态断言**，无需 session / `.rpt` / `.dat` 回放：执行者与审计员共用同一仓库与同一仓内测试库配置（`testfixtures.SetupTestDB` 临时 PG 库），产物以文本形式入库（每文件 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘会 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5 r6 r7 r8; do bash scripts/verify-3517.sh $r; done; done`。
- 数据库为一次性测试库（`testfixtures.SetupTestDB` 自动清理），不保留数据、不影响开发/预生产库；前端用例为 jsdom（无真机依赖）。

### Files（变更文件清单）

实现与测试：

- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/face_verify_status.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/user_management.go`
- `backend/handlers/id_photo_reset_3517_test.go`
- `backend/handlers/face_verify_1789_test.go`
- `backend/handlers/face_capture_1790_test.go`
- `backend/handlers/face_verify_second_doc_3314_test.go`
- `backend/handlers/warehouse_test.go`
- `backend/handlers/integration_test.go`
- `backend/handlers/weapp_staff_flow_test.go`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-reset-3517.test.jsx`
- `scripts/verify-3517.sh`

文档：

- `docs/cases/id-photos.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/spec/database/database.md`

证据产物：

- `docs/evidence/3517/plan.md`
- `docs/evidence/3517/R1-user-reset.txt`
- `docs/evidence/3517/R2-admin-reset.txt`
- `docs/evidence/3517/R3-put-reset.txt`
- `docs/evidence/3517/R4-derive-status.txt`
- `docs/evidence/3517/R5-frontend-reset.txt`
- `docs/evidence/3517/R6-docs.txt`
- `docs/evidence/3517/R7-regression.txt`
- `docs/evidence/3517/R8-build-lint.txt`
- `docs/evidence/3517/evidence.json`
- `docs/evidence/3517/pre-ready-3517.json`

*Model: deepseek/deepseek-flash*


