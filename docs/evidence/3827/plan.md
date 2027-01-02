## Accepted Plan (Rev 3)

Issue: #3827 — [Compliance][Media] 实名认证审核完成后删除上传的照片/视频（规则变更，先更新 cases 文档）
Checks-Index: v1
Tags: enhancement, status:accepted, size:L, compliance, media

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:accepted,size:L,compliance,media" --files "docs/cases/id-photos.md,docs/topics/media/media_directory.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md,backend/models/models.go,backend/database/db.go,backend/database/migrations/20261230002_identity_media_purge_3827.up.sql,backend/database/migrations/20261230002_identity_media_purge_3827.down.sql,backend/services/media_registry.go,backend/services/identity_media_purge.go,backend/services/media_cleanup.go,backend/handlers/face_review.go,backend/handlers/face_verify_status.go,backend/handlers/identity_lifecycle.go,backend/handlers/identity_gate.go,backend/handlers/deposit_waiver.go,backend/handlers/user_onboarding.go,backend/handlers/registration_session.go,backend/main.go,backend/database/identity_media_purge_3827_test.go,backend/handlers/face_review_media_purge_3827_test.go,backend/services/identity_media_purge_3827_test.go,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx,scripts/verify-3827.sh,docs/evidence/3827/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:accepted` / `size:L` / `compliance` / `media`（流程/工作量/标签，不是 checks 模块名；登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`db-migration-check` / `migration-audit` 由 R3 的 migration up/down + `modelsToValidate` + `defaultMigrationArtifacts` 校验承担；`silent-error-check` / `reachability` 由 R2/R3 的删除失败重试与失败告警断言承担；`frontend-ui-interaction-check` / `render-smoke-check` 由 R4 的 `render(`/`fireEvent`/`screen`/DOM 断言承担；`core-doc-check` / `core-update-audit` 已只读核对 `docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 与 `AGENTS.md` 规则，本单存在显式规则变更 → 计划含 `[Core Update Required]` 与 `## Core Update`；`contract-check` 已按 Contract A/B/C/S 推导（见 §Contract 推导）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `scripts/heavy-run.sh --scope host` 生成（经 `scripts/verify-3827.sh`）。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读 `docs/blog.md` 近期上下文（无与 #3827 冲突的既有裁定）。
> * `[Core Update Required]`：是（规则变更涉及核心文档 `docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`，见 `## Core Update`；同时按 Owner 强制先更新 `docs/cases/id-photos.md`）。

### Rev 3 变更摘要（响应 Investigation Packet #4：`plan_stale` @ baseline `fcb357ded`）

- **基线刷新**：`origin/develop` 已从 `8b5739057` 前进到 `fcb357ded`（含 `#3824` migration `20261230001_notification_audience_3824` 与 `#3836` 证件变更后重新人脸核身语义）。
- **迁移版本顺延**：新迁移改名为 `backend/database/migrations/20261230002_identity_media_purge_3827.{up,down}.sql`（版本 `20261230002`，严格大于当前最大 `20261230001`）；`defaultMigrationArtifacts`、`backend/database/identity_media_purge_3827_test.go`、`scripts/verify-3827.sh` R3、`### Files` 同步更新。**不改动** `#3824` 已合并迁移（保持 migration 不可变）。
- **保留 #3836 语义并叠加 #3827**：D1 保留 `Review` 既有 approve guards（`kind=identity` 409/40900、pre-invalidation 时间 guard、post-invalidation 新素材 guard）；D3 的优先级调整建立在 `faceBatchEligiblePredicate` 之上（`face_verified=true` → `verified`；真实 `rejected` 先于证照缺失；第二证件 `id_photo_other_verified` → `approved`、真实 `rejected` 先于空照片），自动/非审核 reason（身份失效、`证件照缺失，审核申请已自动撤回`、`second document deleted`）不参与派生。
- **新增缺口（基线核对 F10）**：审核后清空 `id_photo_front/back` 会使已认证用户被下游证件存在性门槛误伤：`backend/handlers/identity_gate.go` 的 `CheckIdentityForOrder` 仍要求正反面存在（`no_id_photo`），`backend/handlers/deposit_waiver.go` 的 `IdCardReady` 仍要求正反面存在；D3 一并改为 `face_verified=true` 时豁免证件存在要求，并翻转既有断言。
- **Files/翻转断言刷新**：新增 `identity_gate.go` / `deposit_waiver.go` / `identity_lifecycle.go` 与对应既有测试、`second_doc_retire_3162_test.go` fixture 更新；删除不存在的翻转（`face_capture_1790_test.go` 无审核后留存断言，改为回归确认）；所有行号按 `fcb357ded` 更新。
- **D0 文档**：Issue 分支已有 docs-first commit `a6ac029be`（按 Investigation Packet 记录，仅 5 个文档、无代码改动）；`/work` 恢复时将该 docs commit 落到 `fcb357ded` 之上（与 `#3836` 文档变更合并，同时保留 `#3836` 重新人脸核身语义与 `#3827` 审核后删除语义），并刷新 `docs/evidence/3827/plan.md` 到 Rev 3。

## 0. 现状核对（只读，baseline `origin/develop` @ `fcb357ded`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | 实名审核 approve/reject 只更新 `face_capture_batches` / `users` / `audit_logs` / 通知，不删除任何身份媒体；`users.id_photo_front/back/other` 保留原存储键。`#3836` 已加 approve guards：`kind=identity` 409/40900、pre-invalidation 时间 guard、post-invalidation 必须有 `face_capture` 素材 | `backend/handlers/face_review.go:432-780`（`Review`）；guards 约 515-547 | 审核完成后原始照片/视频仍长期保留，违背 Owner 2026-12-30 合规规则变更；D1 必须在保留 #3836 guards 前提下追加清理 |
| F2 | 身份证照片上传写入 `users.id_photo_*` 并 `RegisterAsset(source_type=id_photo)`；替换只 `MarkUnreferenced`（等 30 天孤儿 GC），删除端点才 `storage.Delete`。注册会话上传（`registration_session.go:507-620`）写 `form_data.id_photos` 但当前未 `RegisterAsset`、无摘要 | `backend/handlers/user_onboarding.go:99-230,350-455,502-760`；`backend/handlers/registration_session.go:507-620`；`backend/handlers/registration_helpers.go:495-520` | 审核完成后无主动删除；替换/审核路径未清理；注册会话上传缺 hash 元数据 |
| F3 | 自拍图/视频写入 `face_captures/{userID}/{batchID}/selfie.*`，`media_assets(source_type=face_capture, source_id=batch_id)`，GC 显式豁免（`exemptSources` + 前缀跳过） | `backend/handlers/face_capture.go:49-200`；`backend/services/media_cleanup.go:143-205`；`backend/services/media_registry.go:21-24` | 自拍素材永久保留（合规规则变更后应审核完即删） |
| F4 | 五态派生 `deriveIdVerifyStatusAndReason` 第一步要求 `hasIdCardPair` 否则 `none`，`face_verified=true` 也排在证照检查之后；`deriveSecondDocStatusAndReason` 第一步要求 `id_photo_other` 非空，否则 `none`；`latestFaceBatchStatuses` / `deriveIdVerifyStatusBulk` 复用 `faceBatchEligiblePredicate`（排除 `second_doc`/legacy `identity`/pre-invalidation 批次） | `backend/handlers/face_verify_status.go:43-70,105-145,160-197,204-234`；`backend/handlers/identity_lifecycle.go:26-45` | 若审核后清空 `users.id_photo_*`，已认证用户会退化为 `none`、已驳回用户的 `rejected` 状态和原因会丢失、第二证件已认证/驳回会退化 `none`；自动作废 reason（含 `faceReviewEmptyMaterialRejectReason` / `second document deleted`）也需排除 |
| F5 | 审核快照写 `second_doc_photo`（原始 storage key）与 `latest_face_capture_media_keys`（原始 storage key 数组），仅记录键，不记录摘要/大小/类型；`#3518` 测试断言原始 key | `backend/handlers/face_review.go:660-705`；`backend/handlers/second_doc_3518_test.go:166-180,210-220,233-238` | 新规则要求审计仅留必要元数据且不含可访问原始媒体标识；需改为摘要元数据并翻转 #3518 断言（见「被翻转的既有断言」） |
| F6 | `POST /api/user/id-photo` `side=other` 前置要求 `id_photo_front/back` 非空；编辑资料页 `gateSecondDoc` 与提示同样以 `(!idPhotoFront || !idPhotoBack)` 为前提 | `backend/handlers/user_onboarding.go:116-129`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:381-383,536-540` | 审核通过后正反面被删除，已认证用户若第二证件被驳回需重提，会被该前置永久卡死；需对 `face_verified=true` 豁免并同步前端提示/门禁（与 #3823 第 3 点联动） |
| F7 | 编辑资料页实名区块在 `faceVerified=false && !hasIdCardPair` 时先显示「上传身份证正反面后开启实名认证」，`rejected` 分支在其后 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:554-588` | 驳回后照片被删时用户看到置灰占位而非「审核未通过 + 原因 + 重新提交」，驳回重传路径不可达 |
| F8 | 现有审核历史/弹窗从 `media_assets` 与 `users.id_photo_*` 现算 URL；队列只返回 pending 且有素材的批次（`faceReviewValidMaterialWhere`） | `backend/handlers/face_review.go:38-52,240-410,875+` | 清理后不进入队列、历史不再返回可用媒体符合期望；需测试覆盖 |
| F9 | 旧文档写「自拍数据 long-term / GC 豁免」「未定义存储清理策略（旧文件被替换后残留）」；`#3836` 已更新文档「证件变更后重新人脸核身」语义 | `docs/cases/id-photos.md:325,397,399,528-547`；`docs/topics/media/media_directory.md:83,128,139-158` | 必须先更新文档定稿保留/删除/宽限期/失败语义，再改代码；同时保留 `#3836` 语义 |
| F10 | `CheckIdentityForOrder` 仍把 `id_photo_front/back` 非空列为 `no_id_photo` 原因（即使 `face_verified=true`，见 `identity_gate_test.go:44-50`）；`EvaluateDepositWaiverEligibility` 的 `IdCardReady` 仍要求正反面存在，已认证用户清空证件后会失去免押资格（`deposit_waiver_3171_test.go:91-103,194-204`） | `backend/handlers/identity_gate.go:51-82`；`backend/handlers/deposit_waiver.go:48-88` | 审核后删除正反面会导致已认证用户下单被 `40310 no_id_photo` 拦截、免押资格被误判；D3 必须同步豁免并翻转既有断言 |
| F11 | `origin/develop` 最大迁移版本 `20261230001` 已被 `#3824` 占用（`notifications.audience`）；`defaultMigrationArtifacts` 已登记该工件 | `backend/database/db.go:533`；`backend/database/migrations/20261230001_notification_audience_3824.{up,down}.sql` | 本单新迁移必须顺延为 `20261230002_identity_media_purge_3827`，避免版本主键冲突/已落库环境跳过迁移 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 审核完成后删除上传的照片/视频（身份证正/反面、第二证件、自拍/视频等） | D1：在 `FaceReviewHandler.Review` 审核结果（approve/reject）落库同一事务中写入 `identity_media_purge_tasks` 并清空对应媒体列/记录，随后 `PurgeIdentityMediaByTask` 删除 `MediaStorage` 对象与 `media_assets` 登记；按批次类型限定范围（registration/identity → 身份证正反面 + 该用户全部 `face_captures/`；second_doc → 仅 `id_photo_other`）；保留 `#3836` approve guards |
| 文档先行（Owner 强制）：先更新 `docs/cases/id-photos.md` 及 media_directory/API/UI 文档 | D0：`/work` 第一步只改文档（独立 commit，先于任何 `.go`/`.jsx` 变更），写出删除时机/范围/宽限期/元数据/失败语义/重传路径；与 `#3836` 文档语义合并；R1 断言文档锚点齐备 |
| 「审核完成后」定义：通过或驳回落库后即删？宽限期？ | Decision Lock D1：**零宽限期**——审核结果提交（approve 或 reject）即触发删除；无延期删除窗口。保留「未审核（pending）」期间媒体，审核结束后立即进入清理（同步尝试 + 失败重试） |
| 删除范围：原图/视频、缩略图、私有存储对象、媒体登记记录、审核快照引用的媒体；元数据保留 | D1/D2：删除存储对象、`media_assets` 记录（及派生 `_thumb`/`_display` 若存在）、清空 `users.id_photo_*` 与 `face_capture_batches` 关联素材；保留审核结论/批次状态/驳回原因/实名 5 项/第二证件类型 + 媒体元数据 `{source_type,file_type,size_bytes,sha256,key_ref}`（`key_ref` 为存储键 SHA-256 短摘要，不含原始 key/URL） |
| 驳回后重新提交：清旧媒体、无旧缩略图、页面展示、重传路径（#3823 第 3 点） | D3：驳回后清空对应列；派生优先级改为优先保留 `verified`/真实 `rejected` 状态与原因；编辑资料页在 `rejected` 且无旧照片时红卡优先于置灰占位（原因 + 重传指引 + CTA），不显示旧缩略图；已认证用户 `side=other` 免正反面前置并提示同步；已认证用户下单/免押不再被证件存在门槛误伤 |
| 删除失败/部分失败的 fail-closed 或重试策略与日志（不得静默吞错） | D2：审核事务内完成 DB 清理 + 写入持久化任务 + 审计元数据（审计失败 fail-closed 回滚，沿用 #3298）；事务提交后同步执行物理删除；失败保留 `pending` + `attempts++` + `last_error` + `ERROR:IDENTITY_MEDIA_PURGE_FAILED` 日志，定时器周期重试；耗尽重试后标 `failed` 并写 `audit_logs action=identity_media_purge_failed` + 明确 `ERROR` 日志（绝不 continue 静默） |
| 与非实名业务媒体（会员手册/乐器图片等）清理边界，复用既有媒体/GC，不误删其他资产 | D4：清理仅按明确 storage key（`users.id_photo_*` / `media_assets(storage_key, source_type)`）与明确用户前缀 `face_captures/{userID}/` 定位；不做全局目录清扫；保留 `media_cleanup.go` 既有 30 天孤儿 GC 与 agreement 豁免；负例测试断言其他用户/其他 source_type（content_image/avatar/instrument_media）文件与记录不受影响 |
| 存量历史数据是否回溯清理 | D6 / Out of Scope：本单不回溯清理已审核历史媒体（需 Owner 另行授权与执行计划）；仅对部署后新完成的审核生效；历史快照保持只读兼容 |
| 验收：通过/驳回后删除；审计保留必要元数据不含可访问原始媒体；失败可观测/重试；重传路径正常；回归媒体 GC | R2（审核动作清理/元数据/负例/派生与门槛）、R3（重试/GC/迁移）、R4（H5+weapp render 重传路径）、R5（weapp 构建探针） |

## Core Update

> `[Core Update Required]`：本单是 Owner 显式规则变更，核心文档先行动。文档修改必须在 `/work` 的**第一个 commit** 完成，之后才允许修改代码。`#3827` 的 docs-first 内容需落到基线 `fcb357ded` 之上（合并 `#3836` 文档更新，不得回退 `#3836`「证件变更后重新人脸核身」条款）。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/cases/id-photos.md` | 325/397/399 行写自拍长期保存；464-467 行写「未定义存储清理策略」；303 行删除规则未覆盖审核后自动删除；528-547 行 `#3836` 重新人脸核身规则；#2039 前置未写已认证豁免 | 新增「审核完成后媒体删除（#3827）」小节：零宽限期即删、按批次 kind 的删除范围、保留元数据、失败重试/告警、驳回后无旧缩略图与重传、`face_verified=true` 免正反面前置、已认证用户下单/免押不依赖证件存在、存量不回溯；同步修订「隐私声明」「已知缺口」与第二证件重提前置；**保留** `#3836` 证件变更重核身章节 | Owner 2026-12-30 规则变更；cases 为流程验收唯一口径；同时避免与 `#3836` 冲突 |
| `docs/topics/media/media_directory.md` | 83/128/139-158 行写 `face_capture`「长期保存，GC 豁免」；`id_photo` 未定义审核后删除 | 更新：`face_capture` / 已审核 `id_photo` 在审核完成时经 `identity_media_purge_tasks` 主动删除并移除 `media_assets`；未审核/待审核素材仍 GC 豁免；补删除范围、元数据摘要、失败重试与隔离规则 | 媒体保存/删除策略核心文档，避免与 cases 冲突 |
| `docs/spec/api/api.md` | `POST /api/admin/face-review/:batchId` 未描述审核后清理与快照摘要；`POST /api/user/id-photo` `side=other` 前置未写已实名豁免；历史/Audit 字段说明为原始 key；下单/免押门槛未写已认证豁免 | 更新端点语义：审核完成后返回不变但副作用含媒体删除任务；快照字段改为 `media_purge` 摘要元数据（不再写原始 `second_doc_photo`/`latest_face_capture_media_keys`，历史快照只读兼容）；`side=other` 前置改为「正反面已存在或 `face_verified=true`」；`GET /api/users/me` 在媒体清理后 `id_verify_status`/`id_photo_other_status` 语义保持（verified/approved/rejected 不退化 `none`）；`CheckIdentityForOrder`/免押资格对 `face_verified=true` 不要求证件照片存在 | API 契约与实现同源，contract-check B/C |
| `docs/spec/ui/ui.md` | 编辑资料页未定义「驳回后无旧照片」展示；已认证用户提示「请先上传身份证正反面」 | 增加：驳回且旧媒体已删除时红卡优先（审核未通过 + 驳回原因 + 重传指引 + 发起人脸识别 CTA），不显示旧缩略图与置灰占位；已认证用户不再提示/阻断第二证件重提的正反面前置；审核队列仅 pending；审核历史无媒体时显示空态不报错 | UI 验收口径与 #3823 第 3 点对齐 |
| `docs/spec/features.md` | 实名认证/身份材料存储未定义审核后删除规则 | 在实名认证/隐私与媒体章节补充「实名材料审核完成后删除（零宽限期）」、保留审计元数据、失败重试、已认证用户不因媒体删除失去下单/免押资格、存量不回溯边界 | 功能规格同步规则变更 |

## 变更设计（实现前锁定）

### D0 文档先行（第一个 commit）

- 若工作分支已带 docs-first commit `a6ac029be`（Investigation Packet 记录：仅 5 个文档、无代码改动），将其 rebase/merge 到 `fcb357ded` 之上并解决与 `#3836` 文档的冲突（保留 `#3836` 重新人脸核身条款 + 叠加 `#3827` 审核后删除条款）；若分支无该 commit，则第一步只修改 5 个文档并独立 commit。
- 先修改 `docs/cases/id-photos.md`、`docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`，写明：删除时机=审核结果提交即删（零宽限期）、删除范围按 kind、保留元数据字段、失败重试/告警语义、驳回重传、已认证第二证件前置豁免、已认证用户下单/免押不依赖证件存在、GC 未审核豁免保持、存量不回溯。
- 文档 commit 先于代码 commit；R1 证据在 fix commit 后校验文档锚点存在（含 `#3836` 语义保留锚点）。

### D1 审核完成即删（零宽限期）——`backend/handlers/face_review.go`

- `Review` 保留 `#3836` 全部前置校验（顺序与错误码不变：请求校验/404/pending → approve 校验 → `kind=identity` 409/40900 → `latestIdentityInvalidationStrict` 时间 guard → post-invalidation 必须存在 `face_capture` 素材），全部通过后再进入审核事务。
- `Review` 处理 `approve`/`reject` 在同一 DB 事务中：
  1. 既有批次/用户状态与审核快照（含新 `media_purge` 元数据，见 D2；新快照不再写原始 `second_doc_photo`/`latest_face_capture_media_keys`）。
  2. 计算待清理媒体清单（在事务内读取，避免并发竞态）：
     - `batch.Kind == "second_doc"`：仅 `users.id_photo_other` 的存储键及 `media_assets` 中 `source_type='id_photo' AND storage_key=key` 的记录（不限定 `source_id`，兼容注册会话遗留 source_id）；不触碰 `id_photo_front/back` 与 `face_captures/`。
     - 其余 kind（`registration` / 空或未知；`identity` 已在 approve 被 #3836 拦截，reject 仍按同一范围处理）：`users.id_photo_front` + `id_photo_back` 存储键（及其 `media_assets` 记录，按 storage_key + source_type='id_photo' 匹配）；该用户 `face_capture_batches.id` 关联的 `media_assets(source_type='face_capture')` 全部键；以及前缀兜底 `face_captures/{userID}/`（用于登记缺失的遗留对象）。不触碰 `id_photo_other`（第二证件独立复审）。
  3. 清空用户列：registration/identity/未知 kind 清 `id_photo_front=''`、`id_photo_back=''`；second_doc 清 `id_photo_other=''`。approve 的 second_doc 保留 `id_photo_other_verified=true` 与 `id_photo_other_type`（元数据）；reject 的 second_doc 置 `id_photo_other_verified=false` 并清空 `id_photo_other_type`（与 #3561/#3562 删除即重置一致）。primary approve 保留 `face_verified=true`、`face_verify_method`、`face_verified_at` 与实名 5 项；primary reject 保持 `face_verified=false`。
  4. 删除对应 `media_assets` 行（清理登记记录）并写入 `identity_media_purge_tasks`（`idempotency_key='batch:'+batch.ID`、`user_id`、`batch_id`、`kind`、`payload` JSONB：`[{key, source_type, source_id, file_type, size_bytes, sha256, key_ref}]`、`status='pending'`），事务提交后调用 `services.PurgeIdentityMediaByTask(taskID)` 同步执行。
- 审核响应 shape 不变（`code=20000`, `data.status` 为原批次状态——注意现有响应使用 `batch.Status`，保持兼容不引入新必填字段）。
- `idempotency_key` 唯一索引保证同一批次重复调用/重试不重复建任务。
- 清理范围不得包含其他用户或其他 source_type；上述范围直接写进单元测试负例（R2 `R2_ISOLATION_INTACT`）。

### D2 持久化清理任务、失败重试与可观测——`backend/services/identity_media_purge.go` + 模型/迁移

- 新模型 `IdentityMediaPurgeTask`（表 `identity_media_purge_tasks`）：`id uuid PK`、`idempotency_key varchar(120) UNIQUE NOT NULL`、`user_id uuid NOT NULL`（index）、`batch_id uuid`、`kind varchar(20)`、`payload jsonb NOT NULL DEFAULT '[]'`、`status varchar(20) NOT NULL DEFAULT 'pending'`（`pending|done|failed`）、`attempts int NOT NULL DEFAULT 0`、`last_error text`、`created_at`、`updated_at`、`completed_at`。加入 `modelsToValidate` 与 `defaultMigrationArtifacts`（版本 `20261230002`：表 `identity_media_purge_tasks` + 列 `media_assets.content_sha256`）。**当前 `20261230001` 已被 `#3824` 占用**（`notifications.audience`）；不得修改/重命名 `20261230001_notification_audience_3824`。
- 迁移：`backend/database/migrations/20261230002_identity_media_purge_3827.up.sql` / `.down.sql` 建/删表与索引并添加 `media_assets.content_sha256 varchar(64)`（可空）；遵循 up/down 成对、幂等可回退；文件名与版本号 `20261230002` 严格大于当前最大版本 `20261230001`。
- 清理算法（`PurgeIdentityMediaByTask(taskID)`）：
  1. 读取任务与 payload，若 `status='done'` 直接返回（幂等）。
  2. 对每个条目经 `MediaStorage.Stat` 判定存在后 `Delete`（不存在视为成功）；对 failure 记录 `attempts++`、`last_error`、保留 `pending`，打 `ERROR:IDENTITY_MEDIA_PURGE_FAILED task=<id> user=<uid> key_ref=<ref> error=<err>`（`key_ref` 不含原始 key），返回 error（调用方不得吞掉：`Review` 已提交的业务结果不受影响，但同步阶段错误必须记日志；定时重试接管）。
  3. 对 `face_captures/{userID}/` 前缀兜底：仅当 `kind != 'second_doc'` 时 `DeletePrefix("face_captures/"+userID+"/")`；失败同样计失败重试。
  4. 全部成功后更新任务 `status='done'`、`completed_at=now()`；payload 保留摘要元数据（`key_ref`/`sha256`/size/type，不含原始 key）。成功后若存在残余 `media_assets` 行（按 payload 中原始 key 精确匹配 storage_key + source_type）删除。
  5. 重试耗尽（`attempts >= 10`）→ `status='failed'`，写 `audit_logs action='identity_media_purge_failed'`（`resource_type='user'`、`resource_id=user_id`、details 含 task_id/attempts/key_refs/last_error，不含原始 key），并打 `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED task=<id>`。
- 定时器：`IdentityMediaPurgeScheduler.Start()`（5 分钟 ticker，启动后立即 scan 一次 pending 任务；参考 `CollectionReminderScheduler` 生命周期）在 `backend/main.go` 启动（`mediaCleanup` 之后对称 `Start()`/`defer Stop()`）；`Stop()` 对称。重试失败绝不静默：日志 + 任务状态 + 耗尽审计。
- 摘要元数据：`MediaAsset` 增加 `content_sha256 varchar(64)` 列（同迁移）；`MediaRegistry.RegisterAsset` 增加可变参数 `contentSHA256 ...string`（向后兼容既有调用方，upsert 时同步更新 `content_sha256`），在 `user_onboarding.go`（用户/管理员上传两处）、`registration_session.go`（注册会话上传先 `RegisterAsset(source_type=id_photo)` 并以哈希登记）、`face_capture.go`（自拍图；视频转码后用文件流 hash）上传时计算 SHA-256 传入。`key_ref = sha256(normalized storage key)[:16]`。历史 `media_assets` 的 `content_sha256` 可为 NULL，快照记录 `sha256:"unavailable"` 仍可清理。
- 审计快照新增 `media_purge`：`{policy:"delete_after_review", grace_days:0, media:[{source_type,file_type,size_bytes,sha256,key_ref}]}`；新快照**不再写**原始 `second_doc_photo` 与 `latest_face_capture_media_keys`（历史快照保持只读兼容）；`second_doc_type` 在用户类型非空时继续记录；审核审计写入失败继续 fail-closed 回滚（沿用 #3298）。

### D3 派生状态与重传路径——`backend/handlers/face_verify_status.go`、`identity_lifecycle.go`、`identity_gate.go`、`deposit_waiver.go`、`user_onboarding.go`、前端

- 共享非审核 reason 排除：扩展 `identity_lifecycle.go` 的 `faceBatchExcludeInvalidatedPredicate` / `isInvalidatedFaceBatchReason`（或等价共享 helper）以排除自动/非审核 rejected reason：`identityInvalidationBatchRejectReason`、`identityInfoInvalidatedBatchRejectReason`、`faceReviewEmptyMaterialRejectReason`（`证件照缺失，审核申请已自动撤回`）、`second document deleted`（以及 `已重新提交` 旧 pending 作废 reason），单条/批量派生复用同一集合。
- `deriveIdVerifyStatusAndReason` 优先级（叠在 `faceBatchEligiblePredicate` 上）改为：
  1. `face_verified=true` → `verified`（不依赖 `id_photo_front/back` 是否仍存在；媒体已在审核后删除）。
  2. 最新 eligible 人脸批次为真实 `rejected`（排除上述自动作废 reason）→ `rejected` + 原 `reject_reason`（即使照片已清理；保证驳回原因/重传入口不丢失）。
  3. 其余维持：`!hasIdCardPair` → `none`；pending → `pending_review`；无批次 → `uploaded`。
  - `deriveIdVerifyStatusBulk` / `latestFaceBatchStatuses` 同步同一优先级（verified 先于 pair；rejected 先于 pair；批量派生与单条同一谓词/同一顺序，保持 parity）。
- `deriveSecondDocStatusAndReason` 优先级改为：
  1. `id_photo_other_verified=true` → `approved`（允许照片已清理；人工删除路径仍会先置 false 再清）。
  2. 最新 `second_doc` 批次为真实审核 `rejected`（排除 `second document deleted` / `faceReviewEmptyMaterialRejectReason` 等非审核 reason）→ `rejected` + 原因（即使 `id_photo_other` 已清空）。
  3. `!id_photo_other` → `none`；pending → `pending`；无批次 → `unverified`。
- 下游门槛（基线 #3836 后证件列不再长期存在，必须同步）：
  - `backend/handlers/identity_gate.go` `CheckIdentityForOrder`：`face_verified=true` 时不再要求 `id_photo_front/back` 非空（仅检查 `not_verified`）；未认证用户保持 `no_id_photo`/`not_verified` 既有语义与文案。
  - `backend/handlers/deposit_waiver.go` `EvaluateDepositWaiverEligibility`：`IdCardReady = user.FaceVerified || (front && back)`，仅当 `!IdCardReady` 才返回 `id_card_photos_missing`；其余规则（face_verified/第二证件）不变。
- `POST /api/user/id-photo` `side=other` 前置（`user_onboarding.go:116-129`）：查询用户 `id_photo_front, id_photo_back, face_verified`，当 `face_verified=true` 时豁免正反面非空要求；否则保持 #2039 原规则。`AdminUploadIDPhoto` 如支持 other 同步（当前仅 front/back，不变）。
- 编辑资料页 `EditProfile.jsx`：
  - 实名区块顺序：`faceVerified` 绿卡 → `idVerifyStatus === 'rejected'` 红卡（含原因；即使 `!hasIdCardPair` 红卡也优先于置灰占位）→ `!hasIdCardPair` 置灰占位 → `pending_review` 等既有顺序；已认证用户不显示「请先上传身份证正反面，再上传第二证件」提示（条件加 `&& !faceVerified`）；`gateSecondDoc` 同样在 `faceVerified` 时跳过正反面前置（同步后端）。
  - 驳回后媒体已清理：`IdPhotoUploader` `initialUrl` 为空，不残留旧缩略图；`rejected` 红卡含驳回原因、重传指引（`!hasIdCardPair` 时提示「请重新上传身份证正反面照片后再发起人脸识别」）与 `edit-face-verify-cta`（可见；用户经页面既有上传控件重新上传正反面后发起人脸识别）；第二证件 `second-doc-rejected` 块在其照片已清空时仍展示（依赖后端 `id_photo_other_status=rejected` + `id_photo_other_reject_reason`），重提按钮可用；`second-doc-resubmit` 点击走既有 picker/上传流程。
  - 无跨端差异（共享 `pages-weapp/profile/edit/EditProfile.jsx` 由 H5 薄壳复用），不新增原生 HTML 交互控件/weapp 禁区样式。

### D4 媒体 GC 边界（回归）——`backend/services/media_cleanup.go`

- 不改变既有 30 天孤儿 GC 与 `face_capture`/agreement 豁免；`GCOrphans` 不主动回收未审核身份媒体；审核完成后的主动删除走 D2 任务；删除后的 `media_assets` 行已移除，目录残留由 D2 任务精确键/前缀处理。补充测试断言 GC 不误删待审核 `face_captures/` 与业务资产（content_image/avatar/instrument_media）。

### Contract 推导（contract-check）

- **Contract C（入口）**：`POST /api/admin/face-review/:batchId` 请求体字段不变（action/reason/reject_code/5 项实名/name_matches_id_card 等），保留 `#3836` 既有校验与 409/40900 语义；`POST /api/user/id-photo` 字段不变（file/side/second_doc_type），仅 `side=other` 前置条件在 `face_verified=true` 时放宽；`GET /api/users/me` / `GET /api/user/id-photos` 响应键不变（`id_photo_*` 在清理后为 null/空，`id_verify_status`/`id_photo_other_status` 语义经 D3 保持正确）；下单 40310 与免押 40301 的 reasons 词汇保持不变（仅已认证用户不再因证件照片缺失被拦）。
- **Contract A（持久化）**：新表 `identity_media_purge_tasks` + `media_assets.content_sha256` 仅新增列/表；`users.id_photo_*` 允许 NULL/空串（既有写路径已使用空串）；`face_capture_batches` 结构不变；无下游读取依赖原始快照 key（历史弹窗读取 `media_assets` 现算 URL；审核快照仅展示）。
- **Contract B（出口）**：审核队列/用户批次/审核历史在清理后媒体数组为空数组不报错；`FaceCaptureStatus` `latest_batch.has_image/has_video` 在清理后为 false（现有由 `media_assets` 派生）；前端不因 null 崩溃（既有 `|| ''` 防御）；派生状态与下单/免押/第二证件重提在清理后保持正确。
- **Contract S（结构兼容）**：新旧快照判别——新快照含 `media_purge` 且不再含原始 key 字段；旧历史快照仍可能含 `second_doc_photo`/`latest_face_capture_media_keys`，读取端容忍两形态（只读展示，不解析回 URL）；存量历史媒体不迁移/不回溯（Decision Lock D6）；新写路径不可逆（物理删除），回退仅回退代码不恢复已删媒体（明确接受）。

## 被翻转的既有断言（语义变更强制清单）

| 文件:行 | 旧期望 → 新期望 | 理由 |
|---|---|---|
| `backend/handlers/second_doc_3518_test.go:166-180,210-220,233-238` | 旧：approve/reject 快照断言 `second_doc_photo == normalizeMediaKey(otherKey)` 与 `latest_face_capture_media_keys` 含原始 storage key → 新：快照含 `media_purge.media` 摘要（`key_ref`/`sha256`/`size_bytes`/`file_type`），且原始 storage key（`otherKey`/自拍 key）**不得出现**；`second_doc_type` 在用户类型非空时仍记录 | #3827 新规则要求审计不含可访问原始媒体标识；历史快照兼容由新增负例/回归承担 |
| `backend/handlers/second_doc_type_3562_test.go:384-417` | 旧：second_doc approve 快照断言 `snap["second_doc_photo"] != nil` → 新：快照含 `media_purge.media` 摘要且不含原始 `second_doc_photo`；`second_doc_type` 仍记录。同一用例第二次 `second_doc` pending + approve（第 402-416 行）需在 fixture 中重新 seed `id_photo_other`（因第一次 approve 已按 D1 清空该列，否则 40002） | #3827 D2：新快照不再写原始 `second_doc_photo`/`latest_face_capture_media_keys`；D1：审核后清空 `id_photo_other`，既有 fixture 需补重传素材；同文件其余 `second_doc_type` 断言不变 |
| `backend/handlers/id_photo_reset_3517_test.go:612-618` (`Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517` D2 `verifiedMissingBack`) | 旧：`face_verified=true`、仅 front 非空、无批次 → `IdVerifyStatusNone` → 新：`IdVerifyStatusVerified`（对齐 D3 优先级 1：`face_verified=true` 优先于证照存在；`deriveIdVerifyStatusBulk` 同源保持 D3 parity） | #3827 D3/Decision Lock D5：审核后清理证照仍需保持 `verified` 状态；该断言与本单新优先级直接冲突，必须同批翻转 |
| `backend/handlers/identity_gate_test.go:44-50`（子测试「已实名但缺照 → 40310 (no_id_photo)」） | 旧：`face_verified=true` + front=`/uploads/a.jpg` + back=nil → 40310 `no_id_photo` → 新：放行（code 0、msg 空、reasons nil）；新增负例保留「`face_verified=false` + 缺照 → 40310 两原因」 | #3827 D3/F10：审核后清空证件照，已认证用户不得被 `no_id_photo` 误拦 |
| `backend/handlers/deposit_waiver_3171_test.go:91-103,194-204` | 旧：`face_verified=true` 用户清空 front/back → `IdCardReady=false` + `id_card_photos_missing` + ineligible → 新：`IdCardReady=true` 且 eligible（reason 为空）；补 `face_verified=false` 缺照仍返回 `id_card_photos_missing` 的负例 | #3827 D3/F10：已认证用户证件照审核后删除，不可失去免押资格 |
| `backend/handlers/second_doc_retire_3162_test.go:386-424`（fixture 更新，非语义翻转） | 旧：第一次 second_doc approve 后直接新建 pending second_doc 批次并期望队列读到 `id_photo_other_type=student` → 新：因 approve 已清空 `id_photo_other`，在新建批次前重新 seed `id_photo_other`（否则 `faceReviewValidMaterialWhere` 合法素材过滤排除该 pending，队列读不到）；`REVIEW_TYPE_STAYS_NULL`/`REVIEW_LEGACY_TYPE_READ`/历史类型不被请求覆盖断言保持 | #3827 D1：审核完成后清理 `id_photo_other`；测试 fixture 需反映新前置 |
| `backend/handlers/face_capture_1790_test.go`（回归确认，无翻转） | 既有断言仅覆盖 pending 采集落盘与 `media_assets` 注册，无「审核后仍保留」断言 → 保持通过（未审核 pending 仍保留且 GC 豁免） | #3827 审核后删除规则；未审核路径保持 |
| `backend/services/media_cleanup_3780_test.go`（回归补充，非翻转） | 旧：仅断言未审核 `face_captures/` 永久豁免 → 新：未审核 `face_captures/` 仍豁免；审核完成后的删除由 D2 任务驱动（GC 不承担身份媒体删除），并断言业务资产不受影响 | 区分「未审核保留」与「审核后删除」 |
| `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx` / `second-doc-type-3562.test.jsx`（回归保留，新增分支） | 旧：重提前置假设正反面仍在（fixture 含 front/back） → 保持既有断言通过；新增 `id-photo-purged-3827.test.jsx` 覆盖 `face_verified=true` + 正反面已清理时仍可重提第二证件、无「请先上传身份证正反面」提示、驳回无照片时红卡优先且无旧缩略图 | 与 #3827/#3823 第 3 点对齐；不删除既有语义断言 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 文档先行：cases/media_directory/API/UI/features 写明零宽限期即删、按 kind 范围、保留元数据、失败重试告警、驳回重传、已认证 second_doc 豁免、已认证下单/免押豁免、存量不回溯，并保留 #3836 语义 | `docs/cases/id-photos.md`、`docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` | `bash scripts/verify-3827.sh r1` | fix commit 后干净工作树；文档已包含 #3827 锚点且保留 #3836 锚点 | 文档/规格 | 5 个文档均含新规则锚点（`#3827`、`审核完成后删除`、`identity_media_purge_tasks`、`media_purge`、`face_verified` 豁免、`存量`）且保留 `#3836`/`重新人脸核身` 语义；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_ABSTRACT_RAW_KEY_ABSENT=1` | `bash scripts/verify-3827.sh r1` → `docs/evidence/3827/R1-docs-first.txt` |
| R2 审核完成即删（handlers）+ #3836 语义保留 + 派生/门槛：approve/reject 清理身份证正反面+自拍素材（registration/identity）或仅第二证件（second_doc）；清空列/删 media_assets/建任务；审计仅摘要元数据；失败重试/告警不静默；隔离其他用户与业务资产；已认证派生/下单/免押/第二证件重提正确 | `backend/handlers/face_review.go`、`backend/handlers/face_verify_status.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/identity_gate.go`、`backend/handlers/deposit_waiver.go`、`backend/handlers/face_capture.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/registration_session.go`、`backend/services/media_registry.go`、`backend/handlers/face_review_media_purge_3827_test.go`、`backend/handlers/face_review_media_purge_3827_status_test.go`、`backend/handlers/id_photo_reset_3517_test.go`、`backend/handlers/second_doc_type_3562_test.go`、`backend/handlers/second_doc_3518_test.go`、`backend/handlers/second_doc_retire_3162_test.go`、`backend/handlers/identity_gate_test.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3827.sh r2` | Go handlers 测试：approve/reject × registration/identity/second_doc；#3836 approve guard 拦截（identity 409/40900、pre-invalidation、no-media）仍生效；已认证/驳回派生；已认证下单与免押门槛；第二证件已认证免正反面前置；存储删除失败注入；其他用户/其他 source_type 负例；既有翻转断言同批通过 | 后端 | `R2_HANDLERS_TESTS_PASS=1` `R2_PRIMARY_APPROVE_PURGED=1` `R2_PRIMARY_REJECT_PURGED=1` `R2_SECOND_DOC_APPROVE_PURGED=1` `R2_SECOND_DOC_REJECT_PURGED=1` `R2_AUDIT_NO_RAW_KEY=1` `R2_FAILURE_RETRY_VISIBLE=1` `R2_ISOLATION_INTACT=1` `R2_STATUS_DERIVATION_OK=1` `R2_SECOND_DOC_RESUBMIT_ALLOW=1`；负例断言旧行为（审核后仍留原始 key/媒体、verified 被 40310/免押误拦、verified 重提被 40902 拒）为假 | `bash scripts/verify-3827.sh r2` → `docs/evidence/3827/R2-review-purge.txt` |
| R3 清理任务服务/重试调度/GC 回归/迁移工件：新表+列 up/down（版本 20261230002）、`modelsToValidate`、`defaultMigrationArtifacts`；失败重试成功与耗尽告警；GC 不删未审核/业务资产 | `backend/services/identity_media_purge.go`、`backend/services/media_cleanup.go`、`backend/models/models.go`、`backend/database/db.go`、`backend/database/migrations/20261230002_identity_media_purge_3827.up.sql`、`backend/database/migrations/20261230002_identity_media_purge_3827.down.sql`、`backend/database/identity_media_purge_3827_test.go`、`backend/services/identity_media_purge_3827_test.go`、`backend/services/media_cleanup_3780_test.go`、`backend/main.go` | `bash scripts/verify-3827.sh r3` | services/database 定向 Go 测试 + migration 文本断言（版本 20261230002 且不与 20261230001 冲突）+ 调度器启动 | 后端服务/数据库 | `R3_SERVICE_TESTS_PASS=1` `R3_MIGRATION_OK=1` `R3_SCHEMA_VALIDATE_REGISTERED=1` `R3_RETRY_EXHAUST_ALERT=1` `R3_GC_UNREVIEWED_KEEP=1` `R3_GC_BUSINESS_INTACT=1`；负例断言 retry 耗尽不写告警/审计、迁移缺 down/误用 20261230001、模型或工件未登记时测试失败 | `bash scripts/verify-3827.sh r3` → `docs/evidence/3827/R3-purge-service-gc.txt` |
| R4 前端 render（H5+weapp 共享）：驳回且媒体已清空显示 rejected 红卡+原因+重传指引+CTA 且无旧缩略图；已认证显示绿卡且不显示正反面前置提示；已认证 second_doc 重提入口可用；第二证件驳回无照片仍显示驳回与重提；无原生 HTML 新增控件 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx` | `bash scripts/verify-3827.sh r4` | vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM；H5 与 weapp 平台 mock 两分支；ESLint | 移动端 H5 + weapp（共享 EditProfile） | `R4_RENDER_TESTS_PASS=1` `R4_REJECTED_NO_OLD_THUMB=1` `R4_REJECTED_CTA_VISIBLE=1` `R4_VERIFIED_GREEN=1` `R4_SECOND_DOC_VERIFIED_NO_GATE=1` `R4_SECOND_DOC_REJECTED_NO_PHOTO=1` `R4_ESLINT_UNDEF=0`；负例：media 清理前旧图存在时不触发 `R4_REJECTED_NO_OLD_THUMB` 断言（旧实现失败） | `bash scripts/verify-3827.sh r4` → `docs/evidence/3827/R4-edit-profile-render.txt` |
| R5 weapp 构建与产物探针 + H5 构建：前端改动可构建且产物 wxml 无原生 HTML 交互/媒体标签 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`scripts/verify-3827.sh` | `bash scripts/verify-3827.sh r5` | fresh `npm run build:weapp` + wxml 探针；fresh `npm run build:h5` | 移动端 weapp + H5 构建产物 | `R5_BUILD_WEAPP_EXIT=0` `R5_WXML_NATIVE_TAGS=0` `R5_BUILD_H5_EXIT=0`；负例：产物新引入原生 HTML 标签或构建失败 → token 非期望值 | `bash scripts/verify-3827.sh r5` → `docs/evidence/3827/R5-build-weapp-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 文档锚点 grep + 文档文件计数 + 抽象原始 key 不得出现在新快照字段清单（负例静态检查）；无 UI 行为声称 |
| R2 | static | Go 定向测试（生产 handler 入口 `Review` + storage 临时目录 + DB fixture）覆盖清理/审计/失败/隔离/派生/门槛；`go test ./handlers -run TestFaceReviewMediaPurge3827 -count=1` + 既有翻转测试（`Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517`、`TestSecondDocType3562UsersMeAndReview`、`TestSecondDocRetire3162Review`、`TestCheckIdentityForOrder`、`TestDepositWaiver3171EligibilityRules`、`TestSecondDoc3518`）+ 编译冒烟；并确认 `TestIdentityReverify3836*`/`TestIdentityRequeueClosure3166` 等既有回归通过 |
| R3 | static | Go 定向测试（purge service/重试/耗尽告警/GC 回归）+ migration 文本/工件登记断言（版本 20261230002）；`go test ./services -run TestIdentityMediaPurge3827 -count=1` + `go test ./database -run TestIdentityMediaPurge3827 -count=1` |
| R4 | render | vitest + `@testing-library/react` 真实 `render(` / `fireEvent` / `screen` / DOM（H5 与 weapp 平台 mock）+ ESLint 改动文件 |
| R5 | static | fresh `build:weapp` / `build:h5` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针（weapp 可达性/构建证据） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fix commit 后工作树；5 个文档文件含 `#3827` 规则章节与 `#3836` 语义锚点；新快照字段清单不引用原始 key | `bash scripts/verify-3827.sh r1`（grep 锚点 + 文件计数 + 负例检查） | `docs/evidence/3827/R1-docs-first.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_ABSTRACT_RAW_KEY_ABSENT=1` | 任一文档缺 `#3827`/删除/重试/豁免锚点或丢失 #3836 语义 → `R1_DOCS_OK` 归零或 `R1_DOCS_FILES` 非 5；文档仍写「长期保存/GC 豁免」无审核后删除口径 → `R1_DOCS_OK` 归零；新快照仍写原始 `second_doc_photo`/`latest_face_capture_media_keys` → `R1_ABSTRACT_RAW_KEY_ABSENT` 归零 |
| R2 | Go handler 测试：创建用户 + 身份证/第二证件/自拍素材（本地 storage 临时目录 + media_assets）+ pending batch；A) registration approve；B) registration reject；C) second_doc approve；D) second_doc reject；E) 注入 storage.Delete 失败；F) 其他用户与 content_image/avatar/instrument_media 资产共存；G) verified/rejected 派生、下单/免押门槛、side=other 前置；H) #3836 guards 保持 | `bash scripts/verify-3827.sh r2`（`go test ./handlers -run TestFaceReviewMediaPurge3827 -count=1` 等定向测试 + 编译冒烟） | `docs/evidence/3827/R2-review-purge.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_HANDLERS_TESTS_PASS=1` `R2_PRIMARY_APPROVE_PURGED=1` `R2_PRIMARY_REJECT_PURGED=1` `R2_SECOND_DOC_APPROVE_PURGED=1` `R2_SECOND_DOC_REJECT_PURGED=1` `R2_AUDIT_NO_RAW_KEY=1` `R2_FAILURE_RETRY_VISIBLE=1` `R2_ISOLATION_INTACT=1` `R2_STATUS_DERIVATION_OK=1` `R2_SECOND_DOC_RESUBMIT_ALLOW=1` | 审核后 `users.id_photo_*` 仍非空或对象仍在 → 对应 PURGED token 归零；`media_assets` 残留 → PURGED 归零；快照仍含原始 key → `R2_AUDIT_NO_RAW_KEY` 归零；删除失败被吞（无 pending 任务/attempts/日志）→ `R2_FAILURE_RETRY_VISIBLE` 归零；其他用户或业务资产被删 → `R2_ISOLATION_INTACT` 归零；verified→none / rejected 原因丢失 / verified 下单被 40310 或免押被 40301 误拦 → `R2_STATUS_DERIVATION_OK` 归零；verified 用户 side=other 被 40902 拒绝 → `R2_SECOND_DOC_RESUBMIT_ALLOW` 归零；#3836 guard 失效（identity 未 409/40900 等）→ `R2_HANDLERS_TESTS_PASS` 归零 |
| R3 | Go tests：purge 任务成功/幂等；storage 失败 N 次后成功；耗尽 10 次写 failed + audit `identity_media_purge_failed` + ERROR；GC 保留未审核 `face_captures/` 与业务资产；migration up/down 展示建/删表与列（版本 20261230002）；`modelsToValidate` 含模型、`defaultMigrationArtifacts` 含版本 20261230002 工件 | `bash scripts/verify-3827.sh r3`（`go test ./services -run TestIdentityMediaPurge3827 -count=1`；`go test ./database -run TestIdentityMediaPurge3827 -count=1`） | `docs/evidence/3827/R3-purge-service-gc.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_SERVICE_TESTS_PASS=1` `R3_MIGRATION_OK=1` `R3_SCHEMA_VALIDATE_REGISTERED=1` `R3_RETRY_EXHAUST_ALERT=1` `R3_GC_UNREVIEWED_KEEP=1` `R3_GC_BUSINESS_INTACT=1` | 重试耗尽未标 failed/未写审计/未打 ERROR → `R3_RETRY_EXHAUST_ALERT` 归零；缺 down、误用 20261230001 或 up 未建表/列 → `R3_MIGRATION_OK` 归零；模型未进 `modelsToValidate` 或迁移未登记 20261230002 工件 → `R3_SCHEMA_VALIDATE_REGISTERED` 归零；GC 删除未审核自拍素材或业务资产 → `R3_GC_UNREVIEWED_KEEP`/`R3_GC_BUSINESS_INTACT` 归零 |
| R4 | jsdom 真实 render：A) `id_verify_status=rejected` + `id_photo_front/back=null` + reason → 红卡 + 原因 + 重传指引 + CTA 可见且无旧 `<img>`/置灰占位；B) `face_verified=true` + `id_photo_front/back=null` → 绿卡、无「请先上传身份证正反面」提示、second_doc 重提可点；C) `id_photo_other_status=rejected` + `id_photo_other=null` → 驳回块 + 重提按钮无旧缩略图；D) 旧行为负例断言（照片存在时 DOM 有旧图）；分别 H5 与 weapp 平台 mock；ESLint 改动文件 | `bash scripts/verify-3827.sh r4`（vitest 新测试 + 2 个既有回归 + Node 22 ESLint） | `docs/evidence/3827/R4-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_RENDER_TESTS_PASS=1` `R4_REJECTED_NO_OLD_THUMB=1` `R4_REJECTED_CTA_VISIBLE=1` `R4_VERIFIED_GREEN=1` `R4_SECOND_DOC_VERIFIED_NO_GATE=1` `R4_SECOND_DOC_REJECTED_NO_PHOTO=1` `R4_ESLINT_UNDEF=0` | 驳回无照片时仍显示旧图/置灰占位而非驳回红卡+CTA → 对应 token 归零；verified 无照片仍显示前置拦截/无法重提 → `R4_SECOND_DOC_VERIFIED_NO_GATE` 归零；第二证件驳回无照片不显示重提 → `R4_SECOND_DOC_REJECTED_NO_PHOTO` 归零；ESLint `no-undef>0` → `R4_ESLINT_UNDEF` 非 0 |
| R5 | fix commit 后干净工作树；Node 22 + dependencies；清空 `dist-weapp`/`dist-h5` 后 fresh 构建；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3827.sh r5`（fresh build:weapp + wxml 探针 + fresh build:h5） | `docs/evidence/3827/R5-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_BUILD_WEAPP_EXIT=0` `R5_WXML_NATIVE_TAGS=0` `R5_BUILD_H5_EXIT=0` | weapp/H5 构建失败或复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签（排除 base.wxml）→ 对应 token 非期望值 |

### Assertions

- **R1**：`R1_DOCS_OK=1`、`R1_DOCS_FILES=5`、`R1_ABSTRACT_RAW_KEY_ABSENT=1`。用户面语义：文档明确「实名材料审核完成后立即删除（零宽限期）」、按批次类型的范围、保留审计摘要元数据、失败重试/告警、驳回重传、已认证第二证件免前置、已认证下单/免押不依赖证件存在、存量不回溯；新快照不含原始存储键；同时保留 `#3836` 重新人脸核身语义。
- **R2**：`R2_HANDLERS_TESTS_PASS=1`、`R2_PRIMARY_APPROVE_PURGED=1`、`R2_PRIMARY_REJECT_PURGED=1`、`R2_SECOND_DOC_APPROVE_PURGED=1`、`R2_SECOND_DOC_REJECT_PURGED=1`、`R2_AUDIT_NO_RAW_KEY=1`、`R2_FAILURE_RETRY_VISIBLE=1`、`R2_ISOLATION_INTACT=1`、`R2_STATUS_DERIVATION_OK=1`、`R2_SECOND_DOC_RESUBMIT_ALLOW=1`。语义：审核完成即删除对应媒体且历史/快照不泄露可访问媒体；失败显式可重试；其他资产不受影响；状态派生、下单/免押门槛与重提路径正确；#3836 approve guards 保持。
- **R3**：`R3_SERVICE_TESTS_PASS=1`、`R3_MIGRATION_OK=1`、`R3_SCHEMA_VALIDATE_REGISTERED=1`、`R3_RETRY_EXHAUST_ALERT=1`、`R3_GC_UNREVIEWED_KEEP=1`、`R3_GC_BUSINESS_INTACT=1`。语义：迁移 up/down 成对（版本 20261230002，不与 20261230001 冲突）、模型/工件登记；重试耗尽有审计与 ERROR 日志；GC 不误删未审核或业务媒体。
- **R4**：`R4_RENDER_TESTS_PASS=1`、`R4_REJECTED_NO_OLD_THUMB=1`、`R4_REJECTED_CTA_VISIBLE=1`、`R4_VERIFIED_GREEN=1`、`R4_SECOND_DOC_VERIFIED_NO_GATE=1`、`R4_SECOND_DOC_REJECTED_NO_PHOTO=1`、`R4_ESLINT_UNDEF=0`。语义：H5/weapp 共享编辑资料页在清理后状态与重传入口正确、无旧缩略图；`no-undef=0`。
- **R5**：`R5_BUILD_WEAPP_EXIT=0`、`R5_WXML_NATIVE_TAGS=0`、`R5_BUILD_H5_EXIT=0`。语义：双端构建成功、weapp 产物无原生 HTML 交互/媒体标签。
- **provenance**：5 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`；`evidence.json` 含 `checks_applied`（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、全量 `go test ./...` 痕迹、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得以 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R4 真实 `render(`/`fireEvent` 渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3827/R1-docs-first.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3827/R2-review-purge.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3827/R3-purge-service-gc.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3827/R4-edit-profile-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3827/R5-build-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3827/pre-ready-3827.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3827.sh r1` | `docs/evidence/3827/R1-docs-first.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_ABSTRACT_RAW_KEY_ABSENT=1` | 3 个 token 取断言列值 | 任一文档缺 #3827/删除/重试/豁免锚点或丢失 #3836 语义 → `R1_DOCS_OK` 归零或 `R1_DOCS_FILES` 非 5；新快照仍写原始 `second_doc_photo`/`latest_face_capture_media_keys` → `R1_ABSTRACT_RAW_KEY_ABSENT` 归零 | dev |
| R2 | `bash scripts/verify-3827.sh r2` | `docs/evidence/3827/R2-review-purge.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_HANDLERS_TESTS_PASS=1` `R2_PRIMARY_APPROVE_PURGED=1` `R2_PRIMARY_REJECT_PURGED=1` `R2_SECOND_DOC_APPROVE_PURGED=1` `R2_SECOND_DOC_REJECT_PURGED=1` `R2_AUDIT_NO_RAW_KEY=1` `R2_FAILURE_RETRY_VISIBLE=1` `R2_ISOLATION_INTACT=1` `R2_STATUS_DERIVATION_OK=1` `R2_SECOND_DOC_RESUBMIT_ALLOW=1` | 10 个 token 取断言列值 | 审核后媒体/列/登记未清 → 对应 PURGED 归零；快照含原始 key → `R2_AUDIT_NO_RAW_KEY` 归零；删除失败静默 → `R2_FAILURE_RETRY_VISIBLE` 归零；误删其他资产 → `R2_ISOLATION_INTACT` 归零；派生退化/原因丢失/verified 下单或免押被误拦 → `R2_STATUS_DERIVATION_OK` 归零；verified 重提第二证件被 40902 拒 → `R2_SECOND_DOC_RESUBMIT_ALLOW` 归零；测试失败或 #3836 guard 失效 → `R2_HANDLERS_TESTS_PASS` 归零 | dev |
| R3 | `bash scripts/verify-3827.sh r3` | `docs/evidence/3827/R3-purge-service-gc.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_SERVICE_TESTS_PASS=1` `R3_MIGRATION_OK=1` `R3_SCHEMA_VALIDATE_REGISTERED=1` `R3_RETRY_EXHAUST_ALERT=1` `R3_GC_UNREVIEWED_KEEP=1` `R3_GC_BUSINESS_INTACT=1` | 6 个 token 取断言列值 | 重试耗尽无 failed/审计/ERROR → `R3_RETRY_EXHAUST_ALERT` 归零；迁移缺 up/down、误用 20261230001 或表列缺失 → `R3_MIGRATION_OK` 归零；模型/工件未登记 → `R3_SCHEMA_VALIDATE_REGISTERED` 归零；GC 误删未审核/业务资产 → 对应 token 归零；测试失败 → `R3_SERVICE_TESTS_PASS` 归零 | dev |
| R4 | `bash scripts/verify-3827.sh r4` | `docs/evidence/3827/R4-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_RENDER_TESTS_PASS=1` `R4_REJECTED_NO_OLD_THUMB=1` `R4_REJECTED_CTA_VISIBLE=1` `R4_VERIFIED_GREEN=1` `R4_SECOND_DOC_VERIFIED_NO_GATE=1` `R4_SECOND_DOC_REJECTED_NO_PHOTO=1` `R4_ESLINT_UNDEF=0` | 7 个 token 取断言列值 | 驳回无照片仍有旧图/无红卡 CTA 或仍显示置灰占位 → 对应 token 归零；verified 仍显示前置拦截 → `R4_SECOND_DOC_VERIFIED_NO_GATE` 归零；第二证件驳回无照片无重提 → `R4_SECOND_DOC_REJECTED_NO_PHOTO` 归零；ESLint no-undef 非 0 → `R4_ESLINT_UNDEF` 非 0；测试失败 → `R4_RENDER_TESTS_PASS` 归零 | dev |
| R5 | `bash scripts/verify-3827.sh r5` | `docs/evidence/3827/R5-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_BUILD_WEAPP_EXIT=0` `R5_WXML_NATIVE_TAGS=0` `R5_BUILD_H5_EXIT=0` | 3 个 token 取断言列值 | weapp/H5 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 标签（排除 base.wxml）→ 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3827 正文（Owner 2026-12-30 隐私/合规规则变更）：实名认证上传的照片和视频（身份证正/反面、第二证件、自拍/自拍视频、人脸采集等）应在**审核完成后删除**；Owner 明确「与之前设计/文档不一致，必须先更新 cases 文档再实现」；需定稿边界：审核完成定义/宽限期、删除范围与元数据、驳回重传、失败策略与日志、与非实名媒体边界、存量回溯。
  2. 实现真值（baseline `origin/develop` @ `fcb357ded`）：
     - `backend/handlers/face_review.go:38-52,240-410,432-780,875+`（`Review` + `#3836` guards + 快照/审计/通知 + 队列/历史）；
     - `backend/handlers/face_capture.go:49-200`（`face_captures/{userID}/{batchID}/selfie.*` + `media_assets source_type=face_capture`）；
     - `backend/handlers/user_onboarding.go:99-230,350-455,502-760`（用户/管理员 id-photo 上传/删除/替换；`side=other` 前置 116-129）；
     - `backend/handlers/registration_session.go:507-620`（注册会话 `id_photos/pending_*`）；
     - `backend/handlers/face_verify_status.go:43-70,105-145,160-197,204-234`（`faceBatchEligiblePredicate` / 五态 / 第二证件派生）；
     - `backend/handlers/identity_lifecycle.go:26-45`（失效/作废谓词与 reason）；
     - `backend/handlers/identity_gate.go:51-82`（下单身份门槛）；
     - `backend/handlers/deposit_waiver.go:48-88`（免押资格）；
     - `backend/services/media_cleanup.go:143-215`（`GCOrphans`、`face_capture`/agreement 豁免）；
     - `backend/services/media_registry.go:21-110`（`SourceType*`、`RegisterAsset`/`MarkUnreferenced`）；
     - `backend/models/models.go:33-75,1363-1380`（`User`、`FaceCaptureBatch`、`MediaAsset`）；
     - `backend/database/db.go:418-568,707-809`（`defaultMigrationArtifacts` / `modelsToValidate`；533 行已登记 `#3824` 20261230001）。
  3. 文档真值：`docs/cases/id-photos.md`（325/397/399/528-547 行长期保存/GC 豁免/#3836 语义，464-467 存储清理缺口，303 删除规则、#2039 前置）；`docs/topics/media/media_directory.md`（83/128/139-158）；`docs/spec/api/api.md`；`docs/spec/ui/ui.md`；`docs/spec/features.md`；`AGENTS.md`（核心文档清单、迁移工件断言、`modelsToValidate`、weapp 前端红线、失败不静默）。
  4. 关联：`#3823`（驳回后旧缩略图，第 3 点联动）；`#3836`（证件变更后重新人脸核身 + approve guards；本文档与代码基线）；`#3824`（占用迁移版本 20261230001）；`#3518`/`#3562`/`#3604`/`#3517`/`#3314`/`#3560`/`#3166`/`#3561`/`#3171`（既有审核/派生/前置/删除/免押语义）；`#3780`（孤儿 GC 冻结策略）；`#1692`（媒体登记历史）。
- **差异核对（只读）**：F1–F11 为现状与期望差异；差异集中在后端审核/清理/派生/上传前置/门槛、迁移与模型、前端编辑资料页、5 个文档、测试与证据 runner。若 `/work` 前基线再次漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - 审核批次非 pending/已审核 → 404 既有语义不变；不重复建清理任务（`idempotency_key` 唯一）。
  - `users.id_photo_*` 为空或存储键不存在 → 清理视为成功（幂等），不报错、不阻塞审核结果。
  - `media_assets` 缺行（历史/注册会话遗留 key）→ 仍按 `users.id_photo_*` 存储键删除并记录元数据（sha256 可 `unavailable`），不静默跳过。
  - `face_captures/{userID}/` 不存在 → `DeletePrefix` 视为成功；不得跨越 userID 前缀。
  - 审计写入失败 → 审核事务回滚（沿用 #3298 fail-closed）；存储删除失败 → 审核结果保留、任务 pending + ERROR 日志 + 定时重试（不静默）。
  - 非实名业务媒体（content_image/avatar/instrument_media/agreement/其他用户）被引用为待清理 key → 测试必须拦截（隔离负例）。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree。
  2. Go 测试使用既有 `testfixtures`/test DB 模式与临时目录 `MediaStorage`（LocalStorage）注入；OSS 私有桶行为不依赖真实外网，Storage 接口用 fake/本地实现覆盖失败路径；`Storage` 接口现有 `Delete/DeletePrefix/Stat/Read/List` 足够，无需新增方法。
  3. vitest jsdom 不运行真实小程序运行时；EditProfile 用既有 page-smoke mock 模式（H5 browser 平台 + weapp 平台 mock）覆盖 render；真实 weapp 产物由 R5 fresh `build:weapp` + wxml 原生标签探针覆盖；真机视觉不在 `/work` 执行。
  4. 重命令（Go 定向测试 / vitest / ESLint / build）经 `scripts/verify-3827.sh` 内 `heavy-run.sh --scope host` 单条持锁；不跑全量 `go test ./...` / 全量 `npm run smoke` / 全量 pre-ready。

## 回归确认（不修改、必须保持通过）

以下既有测试与代码路径不计划修改，但 /work 必须运行相关定向回归确认未被 D1/D3 破坏（若发现需要翻转/修改，须按 plan_stale 回 Architect，不得擅自改未列文件）：

- `backend/handlers/identity_reverify_3836_test.go`（approve guards、状态机、legacy cleanup、批量派生 parity）
- `backend/handlers/identity_requeue_3166_test.go`（`TestIdentityRequeueClosure3166`：approve 后下单 20000；依赖 D3 下单门槛豁免）
- `backend/handlers/face_review_1791_test.go`、`face_review_idcard_complete_3519_test.go`、`face_review_name_check_3298_test.go`、`face_review_notify_3545_test.go`、`face_review_reject_reason_3547_test.go`、`face_review_second_doc_3604_test.go`、`face_review_second_doc_type_3828_test.go`、`face_second_doc_1924_test.go`、`face_capture_second_doc_3328_test.go`、`face_review_kind_3548_test.go`、`face_review_empty_3560_test.go`
- `backend/handlers/id_photo_delete_3561_test.go`、`face_capture_1790_test.go`、`face_verify_second_doc_3314_test.go`
- `frontend-mobile/scripts/page-smoke/identity-reverify-3836.test.jsx`

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 「审核完成后」定义与宽限期 | Architect（Owner 规则变更内细化） | **零宽限期**：审核结果（approve 或 reject）提交即删；pending（未审核）期间保留；无延期删除窗口；删除按批次 kind 限定范围（registration/identity → 用户 id_photo_front/back + 全部 `face_captures/{userID}/`；second_doc → 仅 `id_photo_other`）；保留 `#3836` approve guards 与校验顺序 | 已锁定；若 Owner 后续要求宽限期 → 新 Issue 更改策略，不在本单留 TODO |
| D2 保留元数据与审计快照 | Architect | 保留批次状态/审核人/时间/驳回原因/实名 5 项/`id_photo_other_verified`/`id_photo_other_type`（second_doc approve）；媒体仅留 `{source_type,file_type,size_bytes,sha256,key_ref}` 摘要；新快照不写原始 `second_doc_photo`/`latest_face_capture_media_keys`；历史快照只读兼容；审计写失败 fail-closed 回滚 | 已锁定；R2/R3 断言 |
| D3 删除失败/部分失败策略与告警 | Architect | DB 清理与任务写在同一审核事务；事务提交后同步删除，失败保留 pending + `attempts++` + `last_error` + `ERROR:IDENTITY_MEDIA_PURGE_FAILED`（不吞错）；5 分钟调度重试，10 次耗尽转 failed + `audit_logs action=identity_media_purge_failed` + `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED`；审核结果不因存储删除失败回滚（但列已清、任务持久化、可观测） | 已锁定；R2/R3 断言 |
| D4 非实名媒体边界与 GC | Architect | 仅按明确 storage key（来自 users 列/关联批次）与 `face_captures/{userID}/` 精确/前缀清理；不改既有 30 天孤儿 GC 与 agreement 豁免；未审核身份素材继续 GC 豁免；严禁全局目录清扫/跨用户前缀；不改写/重命名 `#3824` 迁移 `20261230001_notification_audience_3824` | 已锁定；R2/R3 隔离与 GC 回归 |
| D5 驳回重传与状态派生 | Architect | `face_verified=true` 优先于证照存在（保持 `verified`）；真实驳回优先级先于 `!hasIdCardPair`/空照片（保留 `rejected` + 原因），自动/非审核 reason（身份失效、`证件照缺失，审核申请已自动撤回`、`second document deleted`、`已重新提交`）不参与派生；第二证件 `approved`（`id_photo_other_verified=true`）与真实 `rejected` 同样不因照片清理退化 `none`；`side=other` 对 `face_verified=true` 免正反面前置；下单门槛与免押资格对 `face_verified=true` 不要求证件照片存在；前端 EditProfile 同步展示与重提；与 #3823 第 3 点一致（无旧缩略图） | 已锁定；R2/R4 断言 |
| D6 存量历史数据回溯清理 | Architect / Owner | 本单**不回溯清理**部署前已审核完成的历史媒体；需 Owner 另行授权与执行计划（属合规运营决策，未授权不得删除历史数据） | 已锁定，登记于 Out of Scope；不伪装为已完成项 |
| D7 文档先行（Owner 强制） | Architect | `/work` 第一个 commit 只更新 `docs/cases/id-photos.md`、`docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 定稿规则并保留 `#3836` 语义，之后才改代码；R1 证据验证文档锚点 | 已锁定；`## Core Update` 与 R1 |
| D8 selector 告警与标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG`（enhancement/status:accepted/size:L/compliance/media）为流程/工作量标签，已登记；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）；`checks_applied` 按此写入；未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已锁定，不静默忽略 |
| D9 迁移与模型注册 | Architect | 新迁移版本 `20261230002_identity_media_purge_3827` up/down 成对（`20261230001` 已被 `#3824` 占用，必须严格大于已有最大版本）；新模型加入 `modelsToValidate`；表/列加入 `defaultMigrationArtifacts`（版本 20261230002）；`media_assets.content_sha256` 可空向后兼容 | 已锁定，R3 断言 |
| D10 前端只读/无原生 HTML 红线 | Architect | 只改共享 `EditProfile.jsx` 状态/提示/门禁，继续用 Taro 组件与 `IdPhotoUploader`；不新增原生 HTML 交互/媒体标签、不新增 weapp 禁区样式类 | 已锁定，R4/R5 断言 |
| D11 基线漂移整合（`#3836`/`#3824`） | Architect | 以 `origin/develop` @ `fcb357ded` 为基线；保留 `#3836` `faceBatchEligiblePredicate`、approve guards、删除即失效/重采集语义；迁移版本顺延 20261230002；不改写已合并迁移；D0 docs 与 `#3836` 文档合并而非覆盖 | 已锁定，Rev 3 / Input Truth / R2/R3 断言 |

## Out of Scope

- **存量历史数据回溯清理**：不处理本单部署前已完成审核的用户的既有媒体（含旧快照引用的 storage key）；需 Owner 另行授权与执行计划（Decision Lock D6），不得隐式删除历史数据。
- 不修改非实名业务媒体的存储/清理策略（会员手册 `content_image`、`avatar`、`instrument_media`、担保协议 agreement、`batch/` 临时目录等）；不改既有 30 天孤儿 GC 与 `media_orphan_grace_days` 行为。
- 不修改 `MediaStorage` 接口签名、OSS 配置/私有桶策略/签名 URL 逻辑；不改 `face_captures/` 私有桶路由。
- 不新增「宽限期」「申诉保留窗口」或后台手动恢复媒体能力；不增加管理员手动触发历史清理的运维脚本（除非另立 Issue）。
- 不修改 `GET /api/admin/face-review/queue` / `GET /api/admin/face-review/user/:userId` 的响应字段集合与前端 PC 审核页面布局（仅媒体清理后自然为空）；不修改审核文案/驳回码表（#3298/#3547/#3604 语义保持）。
- 不变更 `face_capture_batches` 表结构/状态机/唯一索引；不修改 `#3836` 证件变更后重新人脸核身语义/approve guards/失效谓词（仅在其上叠加 #3827 的派生优先级与媒体清理）；不改写/重命名 `#3824` 迁移 `20261230001_notification_audience_3824`。
- 不做真机截图/人工视觉验收；真实微信小程序真机观感与验收阶段人工确认（含存量清理决策）不阻塞代码验收。
- 不运行全量 `go test ./...` / 全量 `npm run smoke` / 全量 pre-ready；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: L
- Basis: 5 个文档（docs-first，需与 #3836 文档合并）+ 后端 2 个新文件（purge service、migration up/down 20261230002）+ 模型/注册/审核/派生/生命周期/门槛/免押/上传/GC 相关约 14 个源文件 + 4 个新增后端测试文件 + 翻转/更新 7 个既有后端测试（`second_doc_3518`、`second_doc_type_3562`、`second_doc_retire_3162`、`id_photo_reset_3517`、`identity_gate_test`、`deposit_waiver_3171_test`、`media_cleanup_3780_test`）+ 前端 EditProfile 与 1 个新 + 2 个既有 page-smoke 测试 + 1 个证据 runner（5 行合同/R1–R5 产物）；新增表/列 migration 与调度器；无外部云依赖。Rev 3 处理后基线漂移（migration 20261230002、#3836 语义保留、新增 F10 下游门槛缺口与对应断言翻转），未扩大 Owner 需求范围。
- Confidence: high（现状与规则真值已只读核对至 `fcb357ded`；删除/重试/审计/派生/门槛/前置路径均有既有代码模式与测试夹具；Rev 2 已补齐 `id_photo_reset_3517_test.go` 翻转断言；Rev 3 已解决 Investigation Packet #4 的迁移版本冲突与 #3836/#3824 基线漂移，并登记下游 `identity_gate.go`/`deposit_waiver.go` 缺口及对应测试翻转；风险集中在既有断言翻转与迁移工件登记，已在计划中列明）。

### Files（变更文件清单）

文档（D0 先行）：

- `docs/cases/id-photos.md`
- `docs/topics/media/media_directory.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`

后端实现：

- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261230002_identity_media_purge_3827.up.sql`
- `backend/database/migrations/20261230002_identity_media_purge_3827.down.sql`
- `backend/services/media_registry.go`
- `backend/services/identity_media_purge.go`
- `backend/services/media_cleanup.go`
- `backend/handlers/face_review.go`
- `backend/handlers/face_verify_status.go`
- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/identity_gate.go`
- `backend/handlers/deposit_waiver.go`
- `backend/handlers/face_capture.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/registration_session.go`
- `backend/main.go`

前端实现：

- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`

测试：

- `backend/database/identity_media_purge_3827_test.go`
- `backend/handlers/face_review_media_purge_3827_test.go`
- `backend/handlers/face_review_media_purge_3827_status_test.go`
- `backend/services/identity_media_purge_3827_test.go`
- `backend/services/media_cleanup_3780_test.go`
- `backend/handlers/second_doc_3518_test.go`
- `backend/handlers/second_doc_type_3562_test.go`
- `backend/handlers/second_doc_retire_3162_test.go`
- `backend/handlers/id_photo_reset_3517_test.go`
- `backend/handlers/identity_gate_test.go`
- `backend/handlers/deposit_waiver_3171_test.go`
- `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`
- `scripts/verify-3827.sh`

证据产物：

- `docs/evidence/3827/plan.md`
- `docs/evidence/3827/R1-docs-first.txt`
- `docs/evidence/3827/R2-review-purge.txt`
- `docs/evidence/3827/R3-purge-service-gc.txt`
- `docs/evidence/3827/R4-edit-profile-render.txt`
- `docs/evidence/3827/R5-build-weapp-probe.txt`
- `docs/evidence/3827/evidence.json`
- `docs/evidence/3827/pre-ready-3827.json`

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1214*

