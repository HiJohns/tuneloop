## Accepted Plan (Rev 4)

Issue: #3827 — [Compliance][Media] 实名认证审核完成后删除上传的照片/视频（规则变更，先更新 cases 文档）
Checks-Index: v1
Tags: enhancement, status:accepted, size:L, compliance, media

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:accepted,size:L,compliance,media" --files "docs/cases/id-photos.md,docs/topics/media/media_directory.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md,backend/models/models.go,backend/models/identity_media_archive.go,backend/database/db.go,backend/database/migrations/20270103001_identity_media_archive_3827.up.sql,backend/database/migrations/20270103001_identity_media_archive_3827.down.sql,backend/services/identity_media_archive.go,backend/services/identity_media_purge.go,backend/services/media_cleanup.go,backend/handlers/face_review.go,backend/handlers/face_review_session.go,backend/handlers/identity_lifecycle.go,backend/handlers/user_onboarding.go,backend/handlers/user_staff.go,backend/handlers/user_management.go,backend/handlers/user_management_idcard.go,backend/handlers/user_account_cancel.go,backend/main.go,backend/database/identity_media_archive_3827_test.go,backend/database/identity_media_purge_3827_test.go,backend/handlers/face_review_media_purge_3827_test.go,backend/handlers/face_review_media_purge_3827_status_test.go,backend/handlers/identity_media_archive_3827_test.go,backend/handlers/second_doc_first_doc_gate_3825_test.go,backend/handlers/identity_review_cascade_3876_test.go,backend/handlers/identity_scenario_3876_test.go,backend/handlers/id_photo_delete_3561_test.go,backend/handlers/identity_invalidate_3161_test.go,backend/handlers/second_doc_3518_test.go,backend/handlers/second_doc_type_3562_test.go,backend/handlers/second_doc_retire_3162_test.go,backend/handlers/user_account_cancel_test.go,backend/services/identity_media_archive_3827_test.go,backend/services/identity_media_purge_3827_test.go,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx,frontend-mobile/scripts/page-smoke/identity-media-retention-3827.test.jsx,scripts/verify-3827.sh,docs/evidence/3827/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:accepted` / `size:L` / `compliance` / `media`（流程/工作量/标签，不是 checks 模块名；登记于 Decision Lock D10，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`db-migration-check` / `migration-audit` 由 R3 的 migration up/down + `modelsToValidate` + `defaultMigrationArtifacts` 校验承担；`silent-error-check` / `reachability` 由 R2/R3 的归档/到期清理失败重试与失败告警断言承担；`frontend-ui-interaction-check` / `render-smoke-check` 由 R4 的 `render(`/`fireEvent`/`screen`/DOM 断言承担；`core-doc-check` / `core-update-audit` 已只读核对 `docs/cases/id-photos.md` 的 2027-01-03 权威章节与 `docs/topics/media/media_directory.md` 同名口径，并对残留旧 #3827 全量删除文案做同步清理 → 计划含 `[Core Update Required]` 与 `## Core Update`；`contract-check` 已按 Contract A/B/C/S 推导（见 §Contract 推导）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `scripts/heavy-run.sh --scope host` 生成（经 `scripts/verify-3827.sh`）。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读 `docs/blog.md` 近期上下文（无与 #3827 新口径冲突的既有裁定）。
> * `[Core Update Required]`：是（Owner 已在 `origin/develop @ 0c25f3627` 先行更新 `docs/cases/id-photos.md`、`docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/en/api.md`；本单 `/work` 只补齐残留旧口径 `docs/spec/features.md` 及 `docs/spec/api/api.md` 中未同步的 #3825 D17/#3827 清理句，不改变 Owner 2027-01-03 权威口径）。

### Rev 4 变更摘要（响应 Owner 2027-01-03 口径确认与 `confirm fail --reopen --need-more`）

- **规则翻转（Owner 已确认，文档先行）**：保留身份证正反面与第二证件照（`users.id_photo_front/back/other` + 存储对象 + `media_assets source_type=id_photo`），不因人工审核完成而删除；仅在账户注销或实名失效（删除/替换、审核拒绝、身份信息变更）后进入受限归档，保留 3 年，期满删除/匿名化。仅自拍/视频（`face_captures/`、`media_assets source_type=face_capture`）在人工审核完成后即刻删除（零宽限期；若仍有待审身份证审核需继续使用则保留至该次审核完成再立即删除）。
- **基线刷新**：`origin/develop @ 0c25f3627`（Owner docs commit）已含 `#3876` 合并审核实现与 `#3825` D17/D18；本计划所有现状核对基于 `0c25f3627`。
- **新归档机制**：新增 `identity_media_archives` 归档台账（`archived_at` / `expires_at = archived_at + 3 年` / `status=archived|purged|failed` / `attempts` / `last_error` / `purged_at`），迁移版本 `20270103001`；审核拒绝、删除/替换证件、身份信息变更、管理员拒绝证件、账户注销在同一事务写入归档记录；归档保留期内 GC 豁免；到期由调度清理任务物理删除/匿名化并写审计，失败重试/耗尽告警不静默。`identity_media_purge_tasks` 新增 `purge_prefix` 列，使 face_capture 清理只执行自拍/视频（不再删除任何 `id_photo`）。
- **审核事务不得改证件照**：`FaceReviewHandler.Review` 不再清空 `users.id_photo_*`、不再删除 `source_type=id_photo` 资产；审核通过保留当前证件照；审核拒绝仅写归档记录（列/存储/登记保留，由驳回态 UI 隐藏旧缩略图）；`media_purge` 摘要仅列被删除的 `face_capture` 素材，新增 `media_archive` 摘要只含 `key_ref` 等非原始 key 元数据。
- **#3887 并入**：`oldKey=="" && face_verified=true` 时重新上传 primary 证件照必须触发 `invalidatePrimaryIdentity`（用户/管理员上传、`PUT /api/users/me`、管理员 `PUT` 四个入口一致），并同步归档旧证件照（若有）。
- **翻转 #3825 D17/D18 清理语义**：第二证件审核完成/删除不再清理 `id_photo_front`；`id_photo_other` 审核通过保留、审核拒绝归档；历史 #3827 已清理存量保持只读兼容（`face_verified=true` 仍派生 `verified`、第二证件重提存量豁免保留），不回溯恢复。
- **测试/证据刷新**：翻转 #3827/#3825/#3876 既有“审核后清空/物理删除证件照”断言，新增红绿（审核通过证件照保留可读、审核完成仅删自拍/视频、3 年归档到期清理、失效/注销归档、禁止误删 id_photo/其他资产、#3887 失效）。

## 0. 现状核对（只读，baseline `origin/develop @ 0c25f3627`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `Review` 在 approve/reject 同一事务把 `users.id_photo_front/back/other` 置空，并把 `id_photo` 与 `face_capture` 一起收集为 purge 项、删除 `media_assets` 行、事务提交后物理删除；`second_doc` approve 还清理 `id_photo_other` + `id_photo_front`（#3825 D17） | `backend/handlers/face_review.go:958-1102,1215-1228`；`backend/handlers/face_review_session.go:237-240` | 违反 2027-01-03 口径（审核通过应保留证件照；审核事务不得改 `users.id_photo_*` / `id_photo` 资产）；审核拒绝应归档而非立即删除 |
| F2 | 快照 `media_purge` 直接由 `purgeItems` 生成，当前含 `id_photo` 摘要；`media_purge.policy=delete_after_review` | `backend/handlers/face_review.go:1148-1166` | 新口径下 `media_purge` 只能列被删除的 `face_capture`；证件照以归档摘要记录 |
| F3 | `user_onboarding.go` 用户上传/替换对旧 key `MarkUnreferenced`（30 天后 GC 回收）并物理删除路径；`DeleteIdPhoto` / `AdminDeleteIdPhoto` 直接 `storage.Delete(oldKey)` + `MarkUnreferenced`；`side=other` 且 `face_verified=true` 还会清空/删除保留的 `id_photo_front`；`primaryReplaced` 只看 `oldKey != ""`（#3887） | `backend/handlers/user_onboarding.go:204-278,352-427,559-615,646-718` | 删除/替换必须改为“当前列失效/替换 + 原照写归档（3 年）+ 不物理删除”；移除 D17 清理正面逻辑；`face_verified=true && oldKey==""` 上传也必须触发失效/归档 |
| F4 | `identity_lifecycle.go` 的 `invalidatePrimaryIdentity` 清 `face_verified` 并仅删 `media_assets`（未删物理自拍、未创建 purge 任务）；`onSecondDocDeletedTx` 清空 `id_photo_other`/类型并（D17）清 `id_photo_front`；`onSecondDocReplacedTx` 直接覆盖，无归档记录 | `backend/handlers/identity_lifecycle.go:109-365` | 删除/替换/失效需同事务创建归档记录（保留原照存储与 `media_assets`）；自拍物理删除走 `identity_media_purge_tasks` 可重试；`onSecondDocDeletedTx` 不再清 `id_photo_front`，类型保留语义（#3823）保持 |
| F5 | `PUT /api/users/me`（`UpdateCurrentUser`）照片替换/清空只归档？——当前无归档且仅 `frontHadValue` 时失效；`face_verified=true && 原列为空` 重新上传不失效；`real_name/id_card_no` 变更只作废 pending 批次，无归档 | `backend/handlers/user_staff.go:2865-3060` | 需归档旧照（替换/清空）、#3887 失效条件、身份信息变更归档当前证件照 |
| F6 | 管理员 `PUT /api/admin/user-management/:id` 替换/清空只依据 `cur != ""` 失效，无归档；`RejectIdPhotos` 直接清空三类证件照/身份信息/认证并删 `media_assets` 自拍行（无归档/无物理清理任务）；`UpdateIdCard` 仅写身份字段 | `backend/handlers/user_management.go:130-245`；`backend/handlers/user_management_idcard.go:28-190` | 管理员入口需对称归档 + #3887 失效；`RejectIdPhotos` 拒绝当前证件照应归档并走 face_capture 清理任务；保留 `UpdateIdCard` 既有语义不改 |
| F7 | 账户注销（`CancelAccount`）本地事务只软删 user、拒绝 pending 批次，不归档证件照、不清理 `face_captures/` 对象 | `backend/handlers/user_account_cancel.go:430-485` | 注销触发全部当前证件照归档（`archived_at=cancelledAt`，`expires_at=+3y`）、清当前列，并创建 face_capture 清理任务（无 pending 审核保留需求） |
| F8 | `GCOrphans` 只豁免 `face_capture` 与 agreement 来源；`id_photo` 被 `MarkUnreferenced` 后在 30 天宽限期会被孤儿 GC 物理删除（注册表驱动 + 目录扫描）；无归档表/保留期保护 | `backend/services/media_cleanup.go:143-226` | 归档/当前证件照需在保留期内 GC 豁免；到期由归档清理任务删除，不靠 30 天孤儿 GC |
| F9 | `identity_media_purge.go` 按 `task.Kind != "second_doc"` 决定是否删 `face_captures/{user}/` 前缀，payload 项可为 `id_photo`（默认 `SourceTypeIDPhoto`），会误删 `id_photo` 残留 | `backend/services/identity_media_purge.go:90-106,148-282` | 需要显式 `purge_prefix`（仅自拍/视频），payload 仅 `face_capture`；任何 `id_photo` key/source_type 不得进入删除任务 |
| F10 | 编辑资料页驳回主证件时若后端保留 `id_photo_front/back` 列，`IdPhotoUploader` 仍以 `initialUrl={idPhotoFront}` 渲染旧缩略图（当前 #3827 测试因 API 返回 null 才通过）；第二证件驳回已隐藏旧缩略图 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:381-540,550-590`；`frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx` | 新口径驳回保留列值，前端仍须隐藏被拒旧缩略图（`rejected` 态 `initialUrl=''` + key 重挂 + 重传提示/CTA）；已认证绿卡与存量第二证件相容豁免保留 |
| F11 | 历史 #3827 派生的兼容逻辑（`face_verified=true` → `verified`、真实 rejected 保留、`side=other` 对空列 `face_verified=true` 豁免、下单/免押 `face_verified=true` 豁免）已存在 | `backend/handlers/face_verify_status.go`；`backend/handlers/identity_gate.go`；`backend/handlers/deposit_waiver.go`；`backend/handlers/user_onboarding.go:116-129` | 必须保留并加测试锁定（历史存量不回溯）；新流程不得再产生证件照缺失 |
| F12 | 文档残留：`docs/spec/features.md:20` 仍写“#3827 审核完成后实名材料（含身份/第二证件照）立即删除”；`docs/spec/api/api.md:6449` 仍写 D17 清理 `id_photo_front`/`id_photo_other`；Owner commit `0c25f3627` 未触及这两处 | `docs/spec/features.md:20`；`docs/spec/api/api.md:6449` | docs-first 需清理残留旧口径，与 `docs/cases/id-photos.md` 2027-01-03 权威章节一致 |
| F13 | 当前迁移最大版本 `20270102001`（#3876 与 #3880 各一份）；`defaultMigrationArtifacts` 与 `modelsToValidate` 已登记 #3876/#3827 工件 | `backend/database/db.go:534-554,732-832`；`backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` | 新迁移必须顺延为 `20270103001_identity_media_archive_3827`（up/down 成对 + 工件/模型登记） |
| F14 | 既有测试固化旧口径：#3827 `face_review_media_purge_3827_test.go` 断言主/第二证件审核后列/文件/资产清空；#3825 `second_doc_first_doc_gate_3825_test.go` 断言合并 approve 清理正反面/第二证件并删除 front；#3876 `identity_review_cascade_3876_test.go` 断言 merged accept+accept 后 `IdPhotoOther` 被清空；#3827 前端测试仅覆盖 API 返回 null 的旧形态 | 见「被翻转的既有断言」表 | 必须同批翻转并新增红绿断言（旧行为不再发生） |

## Issue 要求 → 计划处置（plan-completeness）

| Issue / Owner 要求 | 具体处置步骤 |
|---|---|
| 保留身份证正反面 + 第二证件照（不因人工审核完成删除），保留至账户注销或实名失效后 3 年 | D1 审核事务只清理 `face_capture`，不改 `users.id_photo_*` 与 `source_type=id_photo` 资产；D2 归档台账 + 3 年到期清理；D3 全部失效/注销入口写归档；R2/R3 红绿断言保留可读与到期清理 |
| 自拍/视频人工审核完成后即刻删除（零宽限期；若有待审身份证审核需继续使用则延至该次审核完成） | D1 `Review` 仅把 `face_capture`（该用户关联 `media_assets(source_type=face_capture)` + `face_captures/{userID}/` 前缀）写入 purge 任务；若仍存在其他待审 primary 批次则不建 face_capture 前缀删除，待该次审核完成删除；失败重试/审计沿用 `identity_media_purge_tasks`；`media_purge` 摘要只列 face_capture；R2/R3 断言 |
| 账户注销、实名失效（删除/替换、审核拒绝、身份信息变更）触发归档时间戳/保留期计算 | D3 统一归档 helper + 所有入口（用户/管理员上传删除、`PUT /api/users/me`、管理员 `PUT`、`RejectIdPhotos`、审核拒绝、身份信息变更、账户注销）同事务写 `identity_media_archives`（`archived_at` / `expires_at = archived_at + 3 年`）；归档仅用于审计/争议/合规，不参与当前展示/订单资格/审核队列；R2 验证 |
| 归档存储/记录、GC 豁免、到期删除/匿名化、审计与失败重试/可观测 | D2 `identity_media_archives` 表 + 迁移 `20270103001`；到期扫描 `PurgeExpiredIdentityMediaArchives(now)` 删除存储对象与 `media_assets` 行、置 `status=purged`、清空原始 `storage_key` 仅保留 `key_ref`/摘要元数据、写 `audit_logs action=identity_media_archive_purged`；失败 `attempts++`/`last_error`/`ERROR:IDENTITY_ARCHIVE_PURGE_FAILED`，10 次耗尽 `failed` + `identity_media_archive_purge_failed` + `ERROR:IDENTITY_ARCHIVE_PURGE_EXHAUSTED`；D4 GC 豁免；R3 断言 |
| 更新 #3825 D17/D18、#3827 既有测试与证据：翻转旧断言，新增 red/green | D6 列全部被翻转断言；删除 D17 “第二证件完成清理保留正面” 逻辑（`Review`、`onSecondDocDeletedTx`、`DeleteIdPhoto`/`AdminDeleteIdPhoto` 的 `retainedFrontKey`）；D18 存量占位保留；R2/R3/R4 红绿 |
| 保留历史旧 #3827 已清理数据的兼容派生，存量不回溯恢复 | D5 保留 `deriveIdVerifyStatusAndReason` / `deriveSecondDocStatusAndReason` 对 `face_verified=true` 缺失证件的兼容、真实 rejecting/reason 保留、`side=other` 与下单/免押 `face_verified=true` 豁免；不恢复已删文件；R2 断言 |
| 修复 #3887：`oldKey==""` 且 `face_verified=true` 重传必须触发实名失效 | D3 四个 primary 入口统一 `changed && (hadOldKey || face_verifiedBefore)` 失效条件；40002/40900/40902 等既有错误与零副作用契约保持；R2 红绿 |
| 文档以 `docs/cases/id-photos.md` 2027-01-03 章节与 `media_directory.md` 同名口径为唯一权威 | D0 以既有 docs commit `0c25f3627` 为基线，仅补齐 `features.md` 与 `api.md` 残留旧清理句；R1 断言新口径锚点齐备 + 旧“审核后立即删除证件照”文案不存在 |
| 存量历史数据是否回溯清理 | Out of Scope：不回溯恢复旧 #3827 已删除文件、不批量归档/清理历史已审核但未归档的存量照片（需 Owner 另行授权）；仅对部署后新发生的审核拒绝/失效/注销/到期生效 |

## Core Update

> `[Core Update Required]`：Owner 已在 `origin/develop @ 0c25f3627` 先行更新权威文档；`/work` 的**第一个 commit** 只做剩余文档同步（不改变 Owner 口径），之后才允许修改代码。必须保留 `#3836` 证件变更重新人脸核身、`#3876` 合并审核、`#3825` D18 存量占位语义。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/cases/id-photos.md` | 已由 Owner commit `0c25f3627` 更新「实名材料留存与删除（2027-01-03 Owner 确认）」权威章节（保留证件照 3 年/自拍审核后即删/归档/存量兼容） | 校验并保留该章节；如 `D0` 发现与实现字段名不一致仅补充归档字段/审计动作名称（不改口径） | cases 为流程验收唯一口径；Owner 强制规则变更文档先行 |
| `docs/topics/media/media_directory.md` | 已由 Owner commit 更新同名新口径（`id_photo` 3 年归档、`face_capture` 审核后即删、GC 豁免/归档台账） | 校验并保留；补充归档表 `identity_media_archives` 与到期清理任务/审计动作名 | 媒体保存/删除策略核心文档 |
| `docs/spec/api/api.md` | Owner 已更新审核后媒体处理主段，但 `:6449` 残留 #3825 D17 “second_doc 完成清理 other + 保留 front / 删除 side=other 清 front”，`:738` 等存量句需核对 | D0 清理残留 D17/#3827 全量删除句，改为“证件照审核通过保留、拒绝归档 3 年、删除/替换归档、仅自拍审核后即删”；补 `identity_media_archives` 摘要字段与错误/失败语义 | API 契约唯一权威，避免实现与文档冲突 |
| `docs/spec/ui/ui.md` | Owner 已更新审核后媒体处理页面语义；核对驳回态旧缩略图隐藏/第二证件历史存量豁免/归档不影响绿卡 | D0 补充：驳回且证件照列仍保留时前端仍不显示旧缩略图、显示红卡+原因+重传 CTA；归档不参与当前有效展示 | UI 验收口径与 `docs/spec/ui/ui.md` 2027-01-03 段对齐 |
| `docs/spec/features.md` | `:20` 仍写 #3827 “身份证正/反面、第二证件照、自拍/视频审核完成后立即删除，按 kind 清理 primary/second_doc” | D0 改写为 2027-01-03 口径：仅 `face_capture` 审核后即删，`id_photo` 保留至注销/失效后 3 年归档，失败重试/审计/GC 豁免/存量兼容 | 核心功能规格必须与 cases/media 文档一致 |

## 变更设计（实现前锁定）

### D0 文档先行（第一个 commit）

- 以 `origin/develop @ 0c25f3627` 为基线，先修改 `docs/spec/features.md`、`docs/spec/api/api.md` 残留旧 #3827/D17 清理句；复核 `docs/spec/ui/ui.md` 驳回态隐藏旧缩略图与存量豁免条款；确认 `docs/cases/id-photos.md` / `docs/topics/media/media_directory.md` 的 2027-01-03 章节锚点完整（若仅补归档表字段名，保持 Owner 语义）。独立 commit，先于任何 `.go`/`.jsx` 变更。
- 文档 commit 后实现代码；R1 在 fix commit 后校验 5 个文档文件锚点、旧“审核后删除证件照”矛盾句消失、新快照/归档审计无原始 key。

### D1 审核事务仅清理 `face_capture`，保留 `id_photo`（`backend/handlers/face_review.go` + `face_review_session.go`）

- `Review` 保留 #3836/#3876 全部前置校验、行级决策校验、会话 Token CAS 与 approve guards（顺序/错误码不变）。
- 审核结果落库同一 DB 事务：
  1. **通过**：不再写 `userUpdates["id_photo_front/back/other"] = ""`；不改 `id_photo_other_verified` 以外的证件照列（`id_photo_other_verified=true` 保留；`id_photo_other_type` 保留）；不删除任何 `source_type=id_photo` 资产/文件；不归档（当前有效）。
  2. **拒绝**：不修改 `users.id_photo_*` 列与 `source_type=id_photo` 资产/文件；在事务内为被拒证件照创建归档记录（`face_capture` 清理另行）：
     - primary reject：归档该用户 `id_photo_front`、`id_photo_back`（若存在），`reason='review_rejected'`，`expires_at=now+3y`；若 `includesSecondDoc && secondDecision=="rejected"` 同时归档 `id_photo_other`；`second_doc` retained 时仅 `id_photo_other_verified=false`，照片保持当前未认证（不归档）。
     - primary accept + second_doc reject：仅归档 `id_photo_other`，正反面保留有效。
     - `kind=second_doc` only reject：归档 `id_photo_other`；approve 保留 `id_photo_other`/`id_photo_front`（不再清 front）。
     - `id_photo_other_verified` / `id_photo_other_type` / `face_verified` 状态更新按 #3876 既有决策矩阵保留（拒绝 primary 清 `face_verified=false`/method/at 与 `id_photo_other_verified=false`；拒绝 second_doc 清 `id_photo_other_verified=false`、保留类型；通过 primary 写 `face_verified=true` 等，通过 second_doc 写 `id_photo_other_verified=true`）。
  3. 清理项收集改为**仅 `face_capture`**：`collectFaceCapturePurgeItems` 只取该用户 `face_capture_batches` 关联 `media_assets(source_type='face_capture')` 键与 `face_captures/{userID}/` 前缀对象（不再收集 `id_photo_front/back/other`）；`second_doc` 不再收 `id_photo_other`/`id_photo_front`；移除 `collectSecondDocPurgeItems` 的 `id_photo` 逻辑。
  4. 待审使用守卫：仅当同一用户不存在其他 `status='pending' AND kind IS DISTINCT FROM 'second_doc'` 批次时才设置 `purge_prefix='face_captures/{userID}/'` 并执行前缀删除；若仍有待审 primary 批次，则不删除该用户 face_capture（保留至该次审核完成，后续那次审核再清理）。同一审核事务创建 `identity_media_purge_tasks`（`idempotency_key='batch:'+batchID` 唯一）仅当存在 face_capture 清理范围时；`PurgeIdentityMediaByTask` 事务提交后同步执行。
  5. `deleteMediaAssetsForPurge` 仅删除 `source_type='face_capture'` 行；禁止对 `source_type='id_photo'` 或 `id_photos/` key 执行删除（负例测试锁定）。
  6. 审计快照：`media_purge`（`policy:"delete_face_capture_after_review"`, `grace_days:0`, `media:[...]`）仅列本次被删除的 `face_capture` 摘要 `{source_type,file_type,size_bytes,sha256,key_ref}`；新增 `media_archive`（`policy:"archive_after_invalidation"`, `retention_years:3`, 仅本次拒绝归档的 `id_photo` 摘要 `{side,source_type,file_type,size_bytes,sha256,key_ref,expires_at}`），**不含原始 storage key/URL**；移除非 face_capture 的 `latest_face_capture_media.retained` 语义（若仍有保留的待审自拍，仅记录摘要不含 key）。
- `FaceReviewHandler.Review` 响应 shape 不变。

### D2 归档台账、3 年到期清理、迁移与可观测（`backend/services/identity_media_archive.go` + models + migration）

- 新模型 `models.IdentityMediaArchive`（放到新文件 `backend/models/identity_media_archive.go` 并加入 `backend/database/db.go:modelsToValidate`）：
  - `ID uuid PK`、`UserID uuid not null`、`StorageKey varchar(500) not null`、`SourceType varchar(30) not null default 'id_photo'`、`Side varchar(10)`（front/back/other）、`SourceID varchar(100)`、`FileType varchar(10)`、`SizeBytes bigint`、`SHA256 varchar(64)`（缺失记 `unavailable`）、`KeyRef varchar(32) not null`（= `services.IdentityMediaPurgeKeyRef(storageKey)`，不存原始 key 于审计）、`Reason varchar(64) not null`（`review_rejected` / `id_photo_front_changed` / `id_photo_front_deleted` / `id_photo_back_changed` / `id_photo_back_deleted` / `id_photo_other_changed` / `id_photo_other_deleted` / `identity_info_changed` / `account_cancelled` / `admin_rejected`）、`IdempotencyKey varchar(160) not null`（唯一索引，形如 `archive:<userID>:<keyRef>:<reason>` 或按用户+side+归档事件去重）、`ArchivedAt timestamptz not null`、`ExpiresAt timestamptz not null`（`ArchivedAt.AddDate(3,0,0)`）、`Status varchar(20) not null default 'archived'`（`archived` / `purged` / `failed`）、`Attempts int not null default 0`、`LastError text`、`PurgedAt *time.Time`、`CreatedAt`/`UpdatedAt`。
  - 索引：唯一 `idempotency_key`；查询 `(status, expires_at)`；`user_id`；`storage_key`。
- 归档 helper（services，所有调用方在各自事务内调用，插入失败必须返回 error 让事务回滚，绝不静默）：
  - `ArchiveIdentityPhotoTx(tx, userID, side, storageKey, reason, now) (*models.IdentityMediaArchive, error)`：读取 `media_assets` 元数据（`storage_key` 归一化匹配 `source_type='id_photo'`，含 `content_sha256`/`file_size`/`file_type`，缺失时 `sha256="unavailable"`、`size=0`）、计算 `key_ref`、写归档记录（幂等 upsert：同一 `idempotency_key` 已存在则返回既有记录，不重置 `archived_at`）；**不删除存储对象/`media_assets` 行**；将对应 `media_assets.is_referenced=false`（保持登记供审计与 GC 保护，或保留 referenced 均可；锁定为 `is_referenced=false` + 归档保护，禁止 GC 误收）。
  - `ArchiveUserIdentityPhotosTx(tx, userID, sides, reason, now)` 辅助批量归档（当前列非空才写；空值幂等不报错）。
  - `ListArchivedIdentityKeys(db)` 供 GC 保护（`status IN ('archived','failed')` 的 `storage_key`）。
  - `PurgeExpiredIdentityMediaArchives(now time.Time) error`：查询 `status IN ('archived','failed') AND expires_at <= now` 的记录；逐条 `storage.Delete(key)`（成功/对象不存在幂等）→ 删除 `media_assets WHERE source_type='id_photo' AND storage_key IN variants` → 更新记录 `status='purged'`、`purged_at=now`、`storage_key=''`? 锁定为**匿名化**：保留 `key_ref`/`sha256`/`file_type`/`size_bytes`/`archived_at`/`expires_at`/`purged_at`，将 `storage_key` 置为空串（不再保留可访问原始 key）→ 写 `audit_logs action='identity_media_archive_purged'`（details 含 `archive_id`/`key_ref`/`side`/`reason`/`expires_at`，不含原始 key）；失败：`attempts++`、`last_error`（经 `sanitizePurgeError` 脱敏，不含 raw key）、`ERROR:IDENTITY_ARCHIVE_PURGE_FAILED archive=<id> user=<id> key_ref=<ref>`，保持 `status='archived'` 供下次重试；`attempts >= 10` 置 `status='failed'` 并写 `audit_logs action='identity_media_archive_purge_failed'` + `ERROR:IDENTITY_ARCHIVE_PURGE_EXHAUSTED`；审计写失败记录 `ERROR:IDENTITY_ARCHIVE_PURGE_AUDIT_FAILED` 不静默。
  - 调度：复用现有 `IdentityMediaPurgeScheduler.ScanOnce`（5 分钟）在重试 purge 任务后调用 `PurgeExpiredIdentityMediaArchives(time.Now())`，错误返回并记录；启动首次扫描也执行；`backend/main.go` 无需新增独立 goroutine（若实现选择独立 scheduler 也必须在 main 启动并测试 ScanOnce 覆盖）。
- 实体 `identity_media_purge_tasks` 新增可空列 `purge_prefix VARCHAR(300)`（模型字段 `PurgePrefix string`），服务优先按 `task.PurgePrefix` 删除前缀；若为空且 `task.Kind != "second_doc"` 为兼容旧任务仍按原 `face_captures/{userID}/`；payload 项只接受 `source_type='face_capture'`，遇到 `id_photo` 项返回错误并打 `ERROR:IDENTITY_MEDIA_PURGE_UNEXPECTED_SOURCE`（绝不删除 `id_photo`）。
- 迁移 `backend/database/migrations/20270103001_identity_media_archive_3827.up.sql` / `.down.sql`：
  - up：`CREATE TABLE IF NOT EXISTS identity_media_archives (...)` + 索引；`ALTER TABLE identity_media_purge_tasks ADD COLUMN IF NOT EXISTS purge_prefix VARCHAR(300)`；COMMENT 说明 2027-01-03 口径。
  - down：`ALTER TABLE identity_media_purge_tasks DROP COLUMN IF EXISTS purge_prefix`；`DROP TABLE IF EXISTS identity_media_archives`（先删索引）。
  - `backend/database/db.go`：`defaultMigrationArtifacts` 登记 `{20270103001, "identity_media_archives", "", "实名证件照归档台账（#3827 2027-01-03 口径）"}` 与 `{20270103001, "identity_media_purge_tasks", "purge_prefix", "自拍清理前缀列（#3827）"}`；`modelsToValidate` 加 `&models.IdentityMediaArchive{}`。

### D3 归档/失效触发入口与 #3887（handlers 对称修改）

- 统一原则：所有“当前证件照失效/替换/删除/身份信息变更/账户注销”入口在同一 DB 事务内调用归档 helper；归档失败 → 事务回滚 + 5xx + 日志（不静默），存储/列变更不提交。归档后**不得**调用 `storage.Delete` 旧证件照（删除物理对象只由归档到期任务执行）；替换/删除后 `MarkUnreferenced` 若调用也不得让 GC 在档案保留期内删它（D4 保护）。
- `POST /api/user/id-photo`（用户上传，`user_onboarding.go`）：
  - `side=front|back`：读取 `oldKey` 与 `oldUser.FaceVerified`；**#3887** `primaryChangedInvalidates := (oldKey != "" && oldKey != filename) || oldUser.FaceVerified`（已认证且旧列为空也触发）；替换时若 `oldKey != ""` 在事务内归档旧 key（`reason=id_photo_<side>_changed`）后再写新列；若 `primaryChangedInvalidates` 调用 `invalidatePrimaryIdentity`（清 face_verified/method/at、作废 pending 人脸批次、写 `identity_invalidated` 审计、清自拍）；否则仅 `clearReviewTokenTx`。**不再** `MarkUnreferenced` 旧 key 后等 GC（或仍 mark 但归档表保护）；**不** `storage.Delete` 旧 key。
  - `side=other`：保持既有 `second_doc_type` 校验与 `face_verified` 前置（`face_verified=true` 或正反面已存在；未认证用户无正反面仍 40902）；替换时事务内归档旧 `id_photo_other`（`reason=id_photo_other_changed`）再写新值并 `onSecondDocReplacedTx`；删除第二证件不再清 `id_photo_front`。
  - 新增自拍/视频仅在审核完成清理，不在上传时预删。
- `DELETE /api/user/id-photo` 与 `DELETE /api/admin/user-management/:id/id-photo`（`user_onboarding.go`）：
  - 在租守卫（`409/40900` 零副作用）与校验顺序不变。
  - `side=front|back`：事务内先归档当前 key（`reason=id_photo_<side>_deleted`；若 `oldKey=="" && face_verified=true` 也需失效/归档? 无旧 key 则无需归档记录，仍执行失效）→ 清当前列；`invalidatePrimaryIdentity`（含自拍清理任务，见下）；**移除**提交后的 `storage.Delete(oldKey)` 与 `MarkUnreferenced`（改为归档保留）。
  - `side=other`：事务内归档当前 `id_photo_other`（`reason=id_photo_other_deleted`）→ `onSecondDocDeletedTx`（清 `id_photo_other`/type/intro/verified、拒绝 pending second_doc、**不再清 `id_photo_front`**）；**移除** `retainedFrontKey` 逻辑；物理文件不删。
  - 任一入口归档/事务失败 → 500 + 回滚，无外层物理删除。
- `POST /api/admin/user-management/:id/id-photo` 管理员上传（`user_onboarding.go`）与 `PUT /api/admin/user-management/:id`（`user_management.go`）：
  - 替换/清空前归档旧 front/back（`changed`/`deleted`）；管理员上传 `primaryReplaced := oldKey != "" || oldUser.FaceVerified`（#3887）；管理员 PUT `frontInvalidated := frontChanged && (frontHadValue || user.FaceVerified)`、back 对称（#3887）；同值 no-op 不触发失效/归档/审计/通知（#1807/#3517 保持）；在租清空拦截保持。
- `PUT /api/users/me`（`UpdateCurrentUser`，`user_staff.go`）：
  - 归档替换/清空的旧 front/back/other（原因 `id_photo_<side>_changed|deleted`）与身份信息变更（`real_name/id_card_no` 实际变化时归档当前 front/back，`reason=identity_info_changed`，若用户已认证也重置 `face_verified` 语义按既有 `#1789`）；`frontInvalidated := changed && (hadValue || currentUser.FaceVerified)`、back 对称（#3887）；`id_photo_other` 变更走 `onSecondDocReplacedTx`/`onSecondDocDeletedTx`（后者不再清 front）；同值重提交不归档/不失效；IAM 更新失败零副作用保持（归档只在 IAM 成功后的本地事务内）。
  - 归档/事务失败 500 回滚，不静默。
- 审核拒绝归档（D1）与 `RejectIdPhotos`（`user_management_idcard.go`）：
  - `RejectIdPhotos` 当前清空三类证件照/身份字段/face_verified 并删自拍登记；改为事务内先归档当前三类证件照（`reason=admin_rejected`）再清当前列；自拍清理改为创建 `identity_media_purge_tasks`（`idempotency_key='admin_reject:'+userID+':'+timestamp/幂等键`，`purge_prefix='face_captures/{userID}/'`，payload 该用户 `face_capture` 项）并事务提交后 `PurgeIdentityMediaByTask`；不物理删证件照。失败 5xx 回滚。
- 账户注销（`user_account_cancel.go`）：
  - 本地事务内归档当前 `id_photo_front/back/other`（`reason=account_cancelled`，`archived_at=cancelledAt`，`expires_at=cancelledAt+3y`）并清空当前三列（触发“原证件照从当前材料移除/归档”）；拒绝 pending 批次保持 reason `账号已注销`；为待清理 face_capture 创建 purge 任务（`idempotency_key='account_cancel:'+userID`，`purge_prefix='face_captures/{userID}/'`，payload 该用户 `face_capture`）并在事务提交后同步执行；归档/任务/审计失败 → 500 + 回滚（IAM 已终态时按 #3168 既有失败路径写 outer audit，不静默）。
- 自拍清理失败可观测：沿用 `identity_media_purge_tasks`（`ERROR:IDENTITY_MEDIA_PURGE_FAILED`/`EXHAUSTED` + `identity_media_purge_failed` 审计），`invalidatePrimaryIdentity` 不再只 `DELETE media_assets` 行后丢失物理删除线索：改为在调用方事务内创建 face_capture purge 任务（若存在待审 primary 则按 D1 延后规则）；`deleteFaceCaptureMediaForUserTx` 保留用于即时移除登记但必须伴随 purge 任务/前缀删除，不静默。
- 保持既有错误码/状态派生：`face_verify_status.go`、`identity_gate.go`、`deposit_waiver.go`、`user_onboarding.go` side=other 前置的 `face_verified` 存量兼容逻辑不改；`deriveIdentityScenario` 对 rejected/second_doc 状态不退化；历史 `#3836` guards 与 `#3876` 会话 CAS 不改。

### D4 媒体 GC 豁免与隔离（`backend/services/media_cleanup.go`）

- `GCOrphans(dryRun)`：
  - 注册表驱动删除前加载 `protectedKeys`：所有 `identity_media_archives.status IN ('archived','failed')` 的 `storage_key`（归一化）+ 当前 `users.id_photo_front/back/other` 非空 key；命中 protected 的 `media_assets`（即使 `is_referenced=false` 且超 30 天）跳过并记录 debug（不删除记录/文件）。
  - 目录扫描：将 `protectedKeys`（含归档 keys）加入 `registeredKeySet` 或独立 protected 集，命中跳过；`id_photos/` 归档对象即使 `media_assets` 登记异常也保留（由 `identity_media_archives` 账本保护）；`face_captures/` 未审核前缀继续豁免；agreement 豁免不变。
  - 30 天孤儿 GC 对**未归档**的非身份资产保持原行为；负例测试断言 `content_image`/`avatar`/`instrument_media`/其他用户及未审核 `face_captures/` 不受影响。
- 到期清理只由归档任务按 `expires_at <= now` 执行，删除成功后 `media_assets` 行同步移除，避免长期残留；`PurgeExpiredIdentityMediaArchives` 不得删除未到期/非 `source_type=id_photo` 记录。

### D5 前端（`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`）

- 主证件驳回态（`idVerifyStatus === 'rejected' && !faceVerified`）即使 `/api/users/me` 返回仍非空的 `id_photo_front`/`id_photo_back`（新口径审核拒绝保留列），`IdPhotoUploader` 必须 `initialUrl=''`、以 `key` 在进入/离开 rejected 态时重挂载（不残留旧缩略图），label 提示重传（如「重新上传身份证」/保留现有红卡「⚠️ 审核未通过 + 驳回原因 + 请重新上传身份证正反面照片后再发起人脸识别 + 发起人脸识别 CTA」）；通过/未驳回状态正常显示保留的证件照。
- 第二证件驳回态已由 `otherRejected ? '' : idPhotoOther` 隐藏旧缩略图，保持；第二证件通过/已认证显示保留照片；已认证 `gateSecondDoc` 与提示保留 `faceVerified` 豁免作为历史存量兼容（新流程正反面保留）；不新增原生 HTML 交互/媒体标签（weapp 只使用 Taro 组件）。
- 不改其他页面流程；不改变 `IdPhotoUploader` 删除/上传请求协议。

### D6 测试与红绿（含被翻转既有断言）

- 新增 handler 测试 `backend/handlers/identity_media_archive_3827_test.go`：
  - 主证件 approve：`users.id_photo_front/back` 保留原 key、文件可读、`media_assets(source_type=id_photo)` 保留、`media_assets(source_type=face_capture)` 删除、自拍文件删除、purge 任务 payload 仅 face_capture、`media_purge` 仅 selfie 摘要、`media_archive` 为空；
  - 主证件 reject：证件照列/文件/登记保留 + `identity_media_archives` 记录 `reason=review_rejected`、`expires_at=archived_at+3y`、`status=archived`；`media_archive` 摘要无 raw key；自拍仍删除；`face_verified=false`；驳回态派生 rejected + 原因；
  - second_doc approve：`id_photo_other`/`id_photo_front`/`back` 保留、无归档/无物理删除；
  - second_doc reject：`id_photo_other` 保留列 + 归档记录、类型保留、verified false、无物理删除；
  - merged accept+accept：保留 `id_photo_front/back/other`（翻转 #3876 断言）；
  - 删除/替换/清空各入口（用户/管理员 DELETE、用户/管理员上传、`PUT /api/users/me`、管理员 PUT）归档旧 key（记录 + expires）且旧文件仍在；当前列按契约清空/更新；
  - 身份信息变更（`real_name`/`id_card_no`）归档当前 front/back + `face_verified=false`；
  - 账户注销归档三类证件照（expires=cancel+3y）、清当前列、自拍清理任务创建/执行；
  - #3887 红绿：`face_verified=true` 且 front/back 为空（模拟旧 #3827 清理）→ 用户上传 front、管理员上传、`PUT /api/users/me`、管理员 PUT 分别上传后 `face_verified=false`、`id_verify_status=uploaded`、写 `identity_invalidated`、无自动 pending；非认证首次上传不写失效审计；替换旧照旧行为保持；修复前旧断言判红（通过 git diff 之前版本验证或测试显式断言新语义）；
  - 隔离：其他用户 id_photo、业务资产（content_image/avatar/instrument_media）、未审核 face_captures 不受影响；
  - 失败：注入 storage 删除失败（针对 face_capture）→ purge 任务 pending + attempts/last_error + `ERROR:IDENTITY_MEDIA_PURGE_FAILED`，证件照归档/审核结果保留；
  - 存量兼容：手工 seed `face_verified=true` + `id_photo_*` 为空 + 历史 rejected batch → 仍派生 `verified`/`rejected`、下单/免押不误拦、第二证件重提对空列 `face_verified=true` 允许（旧 #3827 存量豁免保持）。
- 更新既有测试（详见「被翻转的既有断言」）：`face_review_media_purge_3827_test.go`、`face_review_media_purge_3827_status_test.go`、`second_doc_first_doc_gate_3825_test.go`、`identity_review_cascade_3876_test.go`、`identity_scenario_3876_test.go`（按需）、`id_photo_delete_3561_test.go`、`identity_invalidate_3161_test.go`、`user_id_photos_test.go`（若断言物理删除）、`second_doc_3518_test.go`/`second_doc_type_3562_test.go`/`second_doc_retire_3162_test.go`（若与保留/归档冲突）、`user_account_cancel_test.go`（补归档断言）。
- 新增 service/database 测试：
  - `backend/services/identity_media_archive_3827_test.go`：归档 helper 幂等/metadata 缺省 `unavailable`/3 年 `expires_at`；`PurgeExpiredIdentityMediaArchives` 到期成功删除对象+`media_assets`+匿名化 storage_key+purged 审计；未到期不删；失败重试成功/耗尽 failed+审计+ERROR；GC `GCOrphans` 保留归档 key 与当前 id_photo、保留未审核 face_capture/业务资产、非归档孤儿仍按原宽限期回收；`identity_media_purge` 只删 face_capture/prefix，遇 id_photo 项报错不删。
  - `backend/database/identity_media_archive_3827_test.go`：迁移 up 建表/索引/列、down 删表/列、版本 `20270103001` 大于现有最大 `20270102001`、up/down 成对、`modelsToValidate` 含 `IdentityMediaArchive`、`defaultMigrationArtifacts` 含两个工件；`identity_media_purge_3827_test.go` 同步补 `purge_prefix` 断言。
- 前端测试：
  - 更新 `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`：H5+weapp 真实 `render(`/`fireEvent`/`screen`/DOM，覆盖审核驳回且 `/users/me` 仍返回 `id_photo_front/back` 时 DOM 无旧 `<img>`、有红卡+原因+重传提示+CTA+置灰占位消失；已认证且保留正反面显示绿卡；第二证件驳回且保留 `id_photo_other` 仍隐藏旧缩略图且有重提按钮；历史空列存量兼容（旧 #3827 形态）仍绿卡/可重提；
  - 新增 `frontend-mobile/scripts/page-smoke/identity-media-retention-3827.test.jsx`：审核通过保留证件照时页面显示照片；驳回后上传重传路径可用；无原生 HTML 新增控件；ESLint 改动文件 `no-undef=0`。

### D7 Evidence runner 与产物

- 更新 `scripts/verify-3827.sh`：保留 provenance/`verify-lib.sh`/`verify_lib_finish`、每行单产物、heavy-run host 锁、light/heavy 边界；R1 改为 2027-01-03 文档锚点 + 残留旧口径消失 + 无原始 key 检查；R2 跑新/翻转 handler 测试族并输出新 token；R3 跑 service/database 测试族输出迁移/归档/GC/重试 token；R4 跑新旧 vitest + ESLint 输出 render token；R5 fresh build:weapp/h5 + wxml 探针。所有 token 唯一来源为本计划 `## Evidence Contract`。
- `/work` 在 fix commit 后重新生成 `docs/evidence/3827/R1-docs-first.txt`、`R2-review-purge.txt`、`R3-purge-service-gc.txt`、`R4-edit-profile-render.txt`、`R5-build-weapp-probe.txt`、`evidence.json`、`pre-ready-3827.json`，并提交 `docs/evidence/3827/plan.md` Rev 4；首行 provenance `# build=1.0.<fix short> # commit=<40sha> # dirty=false`，末行 `RESULT: PASS`。

## 被翻转的既有断言（语义变更强制）

| 文件（baseline 位置） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/face_review_media_purge_3827_test.go` (`TestFaceReviewMediaPurge3827PrimaryApprove`) | 主证件 approve 后 `id_photo_front/back` 清空、两文件/两 `id_photo` 资产删除、`remainingAssets=0` | 证件照列/文件/`id_photo` 资产**保留可读**；仅 selfie 文件/资产删除；purge 任务 payload 仅 selfie；`media_purge` 只含 selfie；`media_archive` 为空 | Owner 2027-01-03：审核通过保留证件照，仅删自拍/视频 |
| 同上 (`PrimaryReject`) | reject 后列/文件/`id_photo` 资产删除 | 列/文件/资产保留；`identity_media_archives` 有 front/back 记录（`reason=review_rejected`，`expires_at=archived_at+3y`）；自拍删除；`media_archive` 摘要含 key_ref 不含 raw key | 审核拒绝当前照失效归档 3 年，不即时物理删除 |
| 同上 (`SecondDocApprove`) | second_doc approve 后清空并删除 `id_photo_other` + `id_photo_front`，back 保留 | other/front/back 全部保留（列/文件/资产）；无 `id_photo` purge；任务只含 face_capture（若有）；无归档 | 取消 D17 清理，审核通过保留证件照 |
| 同上 (`SecondDocReject`) | other 列清空、文件/资产删除、类型保留 | other 列/文件/资产保留；归档记录 `side=other`、`reason=review_rejected`；类型保留；`id_photo_other_verified=false` | 拒绝归档 3 年，不即时物理删除 |
| 同上 (`AuditAndIsolation` / `SecondDocSnapshotScope`) | `media_purge.media` 含 front/back/selfie 3 项；second_doc 清 other+front 且 `latest_face_capture_media.retained` | `media_purge.media` 只含 selfie（或 second_doc 时为空）；`media_archive` 仅拒绝项摘要；second_doc approve 保留 other/front/back 且无 `id_photo` 删除；快照无 raw key | 新口径摘要范围 + 保留证件照 |
| 同上 (`FailureRetry`) | 注入 `id_photo` 文件删除失败验证 purge 重试 | 注入 `face_capture` 文件删除失败验证 purge 重试；证件照列/文件保持可读 | 证件照不再进入 purge 任务 |
| `backend/handlers/face_review_media_purge_3827_status_test.go` | 依赖审核后 `id_photo_*` 清空验证派生 | 审核通过保留证件照仍派生 verified；历史 cleared 存量 seed 仍派生 verified/rejected（兼容测试保留/新增） | 保留存量兼容但不产生新清理 |
| `backend/handlers/second_doc_first_doc_gate_3825_test.go` (`TestSecondDocFirstDocGate3825` combo/delete) | primary approve 清理正反面/自拍；second_doc approve 清理 other+front；删除 second_doc 清 front；token `R1_COMBO_FRONT_PURGED` 等期望 1 | 合并 approve 保留 front/back/other，仅删自拍；second_doc approve/reject 保留 other+front+back；删除 second_doc 只清 other/type 且归档 other，**不清 front**；D18 存量缺正面占位仍保留；新增归档 token 替代 PURGED 旧断言 | 2027-01-03 口径取代 #3825 D17 清理部分 |
| `backend/handlers/identity_review_cascade_3876_test.go` (`normalize_keeps_merged_approved_snapshot`) | merged accept+accept 后 `IdPhotoOther` 为空（"media purged after review"） | merged accept+accept 后 `IdPhotoOther == otherKey` 且 `IdPhotoFront/Back` 保留；`IdPhotoOtherVerified=true`；normalize 后不回退/无 repair audit | 审核通过保留证件照 |
| `backend/handlers/identity_scenario_3876_test.go`（如有 cleared 断言） | 依赖审核后 cleared 证的场景 4/5 | 新 seed 保留证件照覆盖场景 4/5；旧 cleared seed 保留为历史存量兼容用例（断言不变） | 防误删既有历史兼容覆盖 |
| `backend/handlers/id_photo_delete_3561_test.go` / `identity_invalidate_3161_test.go` / `user_id_photos_test.go`（物理删除或 front 清理断言） | 删除/替换后旧文件被 `storage.Delete` 删除、删除第二证件清 front | 旧文件保留并生成 `identity_media_archives` 记录；删除第二证件不清 front；仅当前列/状态按契约变化；取消物理删除断言 | 删除/替换归档 3 年、D17 清理取消 |
| `backend/handlers/second_doc_3518_test.go` / `second_doc_type_3562_test.go` / `second_doc_retire_3162_test.go`（若断言审核后清空/快照字段） | 旧 #3827 审核后清空/`second_doc_photo` 原始 key 断言 | 审核通过保留证件照；拒绝归档；快照只写摘要 `media_purge`/`media_archive`（无原始 key） | 新口径 + 审计摘要不含原始 key |
| `backend/handlers/user_account_cancel_test.go` | 注销仅软删+拒 pending，无媒体断言 | 增加三类证件照归档（expires=cancel+3y）、当前列清空、face_capture purge 任务/清理断言；既有注销错误码/零副作用保持 | 账户注销触发归档 + 自拍清理 |
| `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx` | 仅在 `/users/me` 返回 `id_photo_front/back=null` 时断言无旧 `<img>` | 新增 `/users/me` **保留非空** `id_photo_front/back` 且 `id_verify_status=rejected` 时旧 `<img>` 仍不存在、红卡+原因+重传提示+CTA 可见；保留 null 历史存量兼容断言；已认证保留照片显示绿卡；第二证件 rejected 保留列仍隐藏缩略图 + 重提可用 | 新口径驳回保留列值但 UI 不展示旧缩略图（#3823 第 3 点延伸） |

## 回归确认（不修改断言，必须保持通过）

- `backend/handlers/identity_reverify_3836_test.go`（approve guards、失效后重新核身、legacy cleanup、批量派生 parity）
- `backend/handlers/identity_requeue_3166_test.go`（`TestIdentityRequeueClosure3166`：approve 后下单 20000）
- `backend/handlers/face_review_1791_test.go`、`face_review_idcard_complete_3519_test.go`、`face_review_name_check_3298_test.go`、`face_review_notify_3545_test.go`、`face_review_reject_reason_3547_test.go`、`face_review_second_doc_3604_test.go`、`face_review_second_doc_type_3828_test.go`、`face_second_doc_1924_test.go`、`face_capture_second_doc_3328_test.go`、`face_review_kind_3548_test.go`、`face_review_empty_3560_test.go`
- `backend/handlers/id_photo_delete_guard.go` 相关 `TestIdPhotoDeleteGuard3561`、`TestUploadIDPhoto_OtherRequiresFrontBack`、`TestDeriveIdVerifyStatus_SecondDocKind_3314`、`TestLatestFaceBatchStatuses_3314`、`TestFaceCaptureStatus_SecondDocOnly_3314`、`TestDeriveIdVerifyStatusAndReason_3486`、`TestGetCurrentUser_IdVerifyRejectReason_3486`、`TestFaceReviewQueueKindPhotos3548`、`TestFaceReviewHistory_3519`
- 前端 `second-doc-resubmit-3518.test.jsx`、`second-doc-type-3562.test.jsx`、`second-doc-interaction-3823.test.jsx`、`identity-reverify-3836.test.jsx`
- 现有 `identity_gate.go` / `deposit_waiver.go` 的 `face_verified=true` 存量兼容行为（`TestCheckIdentityForOrder`、`TestDepositWaiver3171*`）保持；不修改两端错误码/原因 key。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 文档先行与口径一致（新 2027-01-03 保留/归档/仅删自拍 + #3836/#3876 语义保留 + 旧清理句消失 + 新审计无 raw key） | `docs/cases/id-photos.md`, `docs/topics/media/media_directory.md`, `docs/spec/api/api.md`, `docs/spec/ui/ui.md`, `docs/spec/features.md` | `bash scripts/verify-3827.sh r1` | fix commit 后工作树；5 文档锚点 grep；源码 snapshot 无原始 key 字段 | light/静态 | `R1_DOCS_OK=1`、`R1_DOCS_FILES=5`、`R1_STALE_DELETE_ABSENT=1`、`R1_RAW_KEY_ABSENT=1`；旧“审核后删除证件照”矛盾句不存在 | `bash scripts/verify-3827.sh r1` → `docs/evidence/3827/R1-docs-first.txt` |
| R2 审核事务保留证件照 + 仅删自拍 + 拒绝/失效/注销归档 + #3887 失效 + 隔离/存量兼容 | `backend/handlers/face_review.go`, `backend/handlers/face_review_session.go`, `backend/handlers/identity_lifecycle.go`, `backend/handlers/user_onboarding.go`, `backend/handlers/user_staff.go`, `backend/handlers/user_management.go`, `backend/handlers/user_management_idcard.go`, `backend/handlers/user_account_cancel.go`, `backend/handlers/identity_media_archive_3827_test.go`, `backend/handlers/face_review_media_purge_3827_test.go`, `backend/handlers/face_review_media_purge_3827_status_test.go`, `backend/handlers/second_doc_first_doc_gate_3825_test.go`, `backend/handlers/identity_review_cascade_3876_test.go`, `backend/handlers/id_photo_delete_3561_test.go`, `backend/handlers/identity_invalidate_3161_test.go` | `bash scripts/verify-3827.sh r2`（`go test ./handlers -run 'TestFaceReviewMediaPurge3827\|TestIdentityMediaArchive3827\|...'` 定向族 + `go build ./...`） | 定向 handler 测试（真实 DB fixture + 本地 storage 临时目录）：approve/reject × primary/second_doc/merged；删除/替换/清空四入口；账户注销；失败注入；存量 cleared 兼容 | 后端 handlers + DB fixture | `R2_HANDLERS_TESTS_PASS=1`、`R2_REVIEW_APPROVE_RETAINS_ID=1`、`R2_REVIEW_REJECT_ARCHIVES_ID=1`、`R2_REVIEW_PURGES_FACE_ONLY=1`、`R2_DELETE_REPLACE_ARCHIVES_ID=1`、`R2_CANCEL_ARCHIVES_ID=1`、`R2_RE_VERIFY_3887_INVALIDATES=1`、`R2_AUDIT_NO_RAW_KEY=1`、`R2_FAILURE_RETRY_VISIBLE=1`、`R2_ISOLATION_INTACT=1`、`R2_LEGACY_COMPAT_OK=1` | `bash scripts/verify-3827.sh r2` → `docs/evidence/3827/R2-review-purge.txt` |
| R3 归档台账迁移/到期清理重试与审计/GC 豁免/隔离与 purge 范围 | `backend/models/identity_media_archive.go`, `backend/models/models.go`, `backend/database/db.go`, `backend/database/migrations/20270103001_identity_media_archive_3827.up.sql`, `backend/database/migrations/20270103001_identity_media_archive_3827.down.sql`, `backend/services/identity_media_archive.go`, `backend/services/identity_media_purge.go`, `backend/services/media_cleanup.go`, `backend/database/identity_media_archive_3827_test.go`, `backend/database/identity_media_purge_3827_test.go`, `backend/services/identity_media_archive_3827_test.go`, `backend/services/identity_media_purge_3827_test.go` | `bash scripts/verify-3827.sh r3`（`go test ./database -run 'TestIdentityMediaArchive3827\|TestIdentityMediaPurge3827'`；`go test ./services -run 'TestIdentityMediaArchive3827\|TestIdentityMediaPurge3827\|TestMediaCleanup3780'`） | 迁移 up/down 文本与登记断言；到期/未到期/失败重试/耗尽；GC 保留归档/当前证件照/未审核自拍/业务资产；purge 遇 id_photo 项拒绝 | 后端 services + database | `R3_SERVICE_TESTS_PASS=1`、`R3_MIGRATION_OK=1`、`R3_SCHEMA_VALIDATE_REGISTERED=1`、`R3_ARCHIVE_EXPIRY_PURGED=1`、`R3_ARCHIVE_RETRY_EXHAUST_ALERT=1`、`R3_GC_ARCHIVE_KEEP=1`、`R3_GC_UNREVIEWED_KEEP=1`、`R3_GC_BUSINESS_INTACT=1` | `bash scripts/verify-3827.sh r3` → `docs/evidence/3827/R3-purge-service-gc.txt` |
| R4 编辑资料页 H5+weapp 真实 render：驳回保留列值仍无旧缩略图 + CTA；通过保留照片显示；第二证件驳回/认证态；存量兼容；ESLint | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`, `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`, `frontend-mobile/scripts/page-smoke/identity-media-retention-3827.test.jsx` | `bash scripts/verify-3827.sh r4`（vitest jsdom 真实 `render(`/`fireEvent`/`screen`/DOM + H5/weapp 平台 mock + 回归 4 文件 + Node 22 ESLint） | `/users/me` 返回 rejected 且 front/back 非空；verified 保留照片；second_doc rejected 且 other 非空；历史 null 存量；H5 与 weapp 分支 | 移动端 H5 + weapp（共享 EditProfile） | `R4_RENDER_TESTS_PASS=1`、`R4_REJECTED_RETAINED_NO_THUMB=1`、`R4_REJECTED_CTA_VISIBLE=1`、`R4_VERIFIED_RETAINED_GREEN=1`、`R4_SECOND_DOC_VERIFIED_COMPAT=1`、`R4_SECOND_DOC_REJECTED_RETAINED_NO_THUMB=1`、`R4_ESLINT_UNDEF=0` | `bash scripts/verify-3827.sh r4` → `docs/evidence/3827/R4-edit-profile-render.txt` |
| R5 weapp/H5 fresh 构建 + weapp 产物 wxml 原生 HTML 标签探针 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`, `scripts/verify-3827.sh` | `bash scripts/verify-3827.sh r5`（fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针 + fresh `npm run build:h5`） | fix commit 后干净工作树；清空 `dist-weapp`/`dist-h5`；Node 22 + dependencies | 移动端 weapp + H5 构建产物 | `R5_BUILD_WEAPP_EXIT=0`、`R5_WXML_NATIVE_TAGS=0`、`R5_BUILD_H5_EXIT=0` | `bash scripts/verify-3827.sh r5` → `docs/evidence/3827/R5-build-weapp-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 文档锚点 grep + 旧矛盾句负例检查 + 源码快照/归档审计无原始 key 静态检查；无 UI 行为声称 |
| R2 | static | Go 定向 handler 测试（真实 DB fixture + 临时 LocalStorage）覆盖审核/归档/失效/注销/隔离/存量兼容/#3887；`go test ./handlers -run <定向 regex> -count=1` + `go build ./...` |
| R3 | static | Go 定向 service/database 测试 + migration 文本断言（版本 `20270103001`、up/down 成对、modelsToValidate/defaultMigrationArtifacts）+ GC/purge 重试耗尽 |
| R4 | render | vitest + `@testing-library/react` 真实 `render(`/`fireEvent`/`screen`/DOM（H5 + weapp mock）+ 既有回归 + ESLint 改动文件 |
| R5 | static | fresh `build:weapp` / `build:h5` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针（排除 `base.wxml`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fix commit 后工作树；5 文档含 2027-01-03 留存/归档/仅自拍即删/#3836/#3876/#3887 锚点；`face_review.go` 新快照无 raw key | `bash scripts/verify-3827.sh r1` | `docs/evidence/3827/R1-docs-first.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_STALE_DELETE_ABSENT=1` `R1_RAW_KEY_ABSENT=1` | 任一文档缺新口径锚点/仍写“审核后立即删除证件照”→ `R1_DOCS_OK`/`R1_STALE_DELETE_ABSENT` 归零；新快照写 raw key → `R1_RAW_KEY_ABSENT` 归零 |
| R2 | Go handler fixture：用户+id_photo_front/back/other+face_capture（临时 storage 目录+media_assets）+pending batch；A approve/reject primary；B approve/reject second_doc；C merged accept+accept；D 删除/替换/清空四入口；E identity info change；F account cancel；G storage 失败注入；H 其他用户/业务资产共存；I 存量 cleared 兼容；J #3887 空列已认证上传 | `bash scripts/verify-3827.sh r2` | `docs/evidence/3827/R2-review-purge.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_HANDLERS_TESTS_PASS=1` `R2_REVIEW_APPROVE_RETAINS_ID=1` `R2_REVIEW_REJECT_ARCHIVES_ID=1` `R2_REVIEW_PURGES_FACE_ONLY=1` `R2_DELETE_REPLACE_ARCHIVES_ID=1` `R2_CANCEL_ARCHIVES_ID=1` `R2_RE_VERIFY_3887_INVALIDATES=1` `R2_AUDIT_NO_RAW_KEY=1` `R2_FAILURE_RETRY_VISIBLE=1` `R2_ISOLATION_INTACT=1` `R2_LEGACY_COMPAT_OK=1` | approve 后 id_photo 列/文件/资产被删 → `R2_REVIEW_APPROVE_RETAINS_ID` 归零；reject 无归档记录或文件已删 → `R2_REVIEW_REJECT_ARCHIVES_ID` 归零；purge payload 含 id_photo/误删业务资产 → `R2_REVIEW_PURGES_FACE_ONLY`/`R2_ISOLATION_INTACT` 归零；删除/替换/注销无归档或旧文件消失 → 对应 token 归零；#3887 空列已认证上传后仍 `face_verified=true` → `R2_RE_VERIFY_3887_INVALIDATES` 归零；快照含 raw key → `R2_AUDIT_NO_RAW_KEY` 归零；删除失败静默 → `R2_FAILURE_RETRY_VISIBLE` 归零；存量 cleared 兼容退化 → `R2_LEGACY_COMPAT_OK` 归零 |
| R3 | migration 文本（版本 `20270103001` 表/列/索引/up+down）+ db 登记；service fixture：归档记录到期/未到期、storage 失败注入、10 次耗尽；GC fixture：归档 id_photo、当前 id_photo、未审核 face_capture、业务资产、其他用户 | `bash scripts/verify-3827.sh r3` | `docs/evidence/3827/R3-purge-service-gc.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_SERVICE_TESTS_PASS=1` `R3_MIGRATION_OK=1` `R3_SCHEMA_VALIDATE_REGISTERED=1` `R3_ARCHIVE_EXPIRY_PURGED=1` `R3_ARCHIVE_RETRY_EXHAUST_ALERT=1` `R3_GC_ARCHIVE_KEEP=1` `R3_GC_UNREVIEWED_KEEP=1` `R3_GC_BUSINESS_INTACT=1` | 到期未删/未匿名化/未写审计 → `R3_ARCHIVE_EXPIRY_PURGED` 归零；重试耗尽未标 failed/无审计/无 ERROR → `R3_ARCHIVE_RETRY_EXHAUST_ALERT` 归零；迁移缺 down、版本不唯一/未登记模型或工件、缺表/列 → `R3_MIGRATION_OK`/`R3_SCHEMA_VALIDATE_REGISTERED` 归零；GC 删除归档或当前证件照 → `R3_GC_ARCHIVE_KEEP` 归零；GC 删未审核自拍/业务资产 → `R3_GC_UNREVIEWED_KEEP`/`R3_GC_BUSINESS_INTACT` 归零 |
| R4 | jsdom 真实 render：A rejected 主证件且 `/users/me` 返回非空 front/back → 无旧 `<img>`、红卡+原因+重传提示+CTA、无置灰占位；B verified 保留照片 → 绿卡+照片显示；C second_doc rejected 且 other 非空 → 无旧缩略图 + 重提按钮；D 历史 null 存量兼容；H5/weapp 两分支；ESLint 改动文件 | `bash scripts/verify-3827.sh r4` | `docs/evidence/3827/R4-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_RENDER_TESTS_PASS=1` `R4_REJECTED_RETAINED_NO_THUMB=1` `R4_REJECTED_CTA_VISIBLE=1` `R4_VERIFIED_RETAINED_GREEN=1` `R4_SECOND_DOC_VERIFIED_COMPAT=1` `R4_SECOND_DOC_REJECTED_RETAINED_NO_THUMB=1` `R4_ESLINT_UNDEF=0` | rejected 时仍渲染旧缩略图/无红卡 CTA → 对应 token 归零；verified 不显示保留照片/绿卡 → `R4_VERIFIED_RETAINED_GREEN` 归零；second_doc rejected 残留缩略图或无重提 → 对应 token 归零；ESLint `no-undef>0` → `R4_ESLINT_UNDEF` 非 0 |
| R5 | fix commit 后干净工作树；Node 22 + dependencies；清空 `dist-weapp`/`dist-h5` 后 fresh 构建；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3827.sh r5` | `docs/evidence/3827/R5-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_BUILD_WEAPP_EXIT=0` `R5_WXML_NATIVE_TAGS=0` `R5_BUILD_H5_EXIT=0` | 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值 |

### Assertions

- **R1**：`R1_DOCS_OK=1`、`R1_DOCS_FILES=5`、`R1_STALE_DELETE_ABSENT=1`、`R1_RAW_KEY_ABSENT=1`。用户面语义：5 文档唯一口径为“审核通过保留证件照；仅自拍/视频审核后即删；账户注销/实名失效后归档 3 年；失败重试可观测；存量兼容”；新审计/快照不含可访问原始 key/URL。
- **R2**：`R2_HANDLERS_TESTS_PASS=1` 及 10 个语义 token 全 1。语义：审核通过保留证件照可读、审核完成仅删自拍/视频、拒绝仅归档不删、删除/替换/注销归档旧照、#3887 空列已认证上传失效、失败显式可重试、归档/业务资产隔离、历史存量兼容。
- **R3**：`R3_SERVICE_TESTS_PASS=1` 及 7 个 token 全 1。语义：迁移 `20270103001` up/down 与模型/工件登记、归档 3 年到期删除/匿名化并审计、重试耗尽告警、GC 保留归档/当前证件照/未审核自拍/业务资产、purge 仅 face_capture。
- **R4**：`R4_RENDER_TESTS_PASS=1` 及 6 个 token 全 1（ESLint `no-undef=0`）。语义：H5/weapp 共享编辑资料页在保留列值+拒绝态下不显示旧缩略图并给出红卡/原因/重传 CTA；通过保留照片显示；第二证件/存量兼容正确；无原生 HTML 新增控件。
- **R5**：`R5_BUILD_WEAPP_EXIT=0`、`R5_WXML_NATIVE_TAGS=0`、`R5_BUILD_H5_EXIT=0`。语义：双端 fresh 构建成功且 weapp 产物 wxml 无原生 HTML 交互/媒体标签。
- **provenance**：5 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`；`evidence.json` 含 `checks_applied`（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、全量 `go test ./...` 痕迹、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得以 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R4 真实 `render(`/`fireEvent` 渲染证据；不得把旧 #3827 删除断言继续留在 R2/R3/R4 绿灯中。

## Artifact Provenance

| artifact | first_line |
|---|---|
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
| R1 | `bash scripts/verify-3827.sh r1` | `docs/evidence/3827/R1-docs-first.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_DOCS_OK=1` `R1_DOCS_FILES=5` `R1_STALE_DELETE_ABSENT=1` `R1_RAW_KEY_ABSENT=1` | 4 个 token 取断言列值 | 任一文档缺 2027-01-03 保留/归档/仅自拍即删/#3836/#3876/#3887 锚点或残留“审核后立即删除证件照”→ `R1_DOCS_OK`/`R1_STALE_DELETE_ABSENT` 归零；新快照/归档审计写原始 key → `R1_RAW_KEY_ABSENT` 归零 | dev |
| R2 | `bash scripts/verify-3827.sh r2` | `docs/evidence/3827/R2-review-purge.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_HANDLERS_TESTS_PASS=1` `R2_REVIEW_APPROVE_RETAINS_ID=1` `R2_REVIEW_REJECT_ARCHIVES_ID=1` `R2_REVIEW_PURGES_FACE_ONLY=1` `R2_DELETE_REPLACE_ARCHIVES_ID=1` `R2_CANCEL_ARCHIVES_ID=1` `R2_RE_VERIFY_3887_INVALIDATES=1` `R2_AUDIT_NO_RAW_KEY=1` `R2_FAILURE_RETRY_VISIBLE=1` `R2_ISOLATION_INTACT=1` `R2_LEGACY_COMPAT_OK=1` | 11 个 token 取断言列值 | 审核通过删证件照/审核拒绝未归档仍删文件/删除替换注销无归档/purge 含 id_photo 或误删业务资产/#3887 空列已认证上传仍 face_verified/快照含 raw key/删除失败静默/存量兼容退化 → 对应 token 归零 | dev |
| R3 | `bash scripts/verify-3827.sh r3` | `docs/evidence/3827/R3-purge-service-gc.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_SERVICE_TESTS_PASS=1` `R3_MIGRATION_OK=1` `R3_SCHEMA_VALIDATE_REGISTERED=1` `R3_ARCHIVE_EXPIRY_PURGED=1` `R3_ARCHIVE_RETRY_EXHAUST_ALERT=1` `R3_GC_ARCHIVE_KEEP=1` `R3_GC_UNREVIEWED_KEEP=1` `R3_GC_BUSINESS_INTACT=1` | 8 个 token 取断言列值 | 到期未删未匿名化无审计/重试耗尽无 failed 审计日志/迁移缺 up 或 down 或版本不唯一或模型工件未登记/GC 删归档或当前证件照或未审核自拍或业务资产 → 对应 token 归零 | dev |
| R4 | `bash scripts/verify-3827.sh r4` | `docs/evidence/3827/R4-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_RENDER_TESTS_PASS=1` `R4_REJECTED_RETAINED_NO_THUMB=1` `R4_REJECTED_CTA_VISIBLE=1` `R4_VERIFIED_RETAINED_GREEN=1` `R4_SECOND_DOC_VERIFIED_COMPAT=1` `R4_SECOND_DOC_REJECTED_RETAINED_NO_THUMB=1` `R4_ESLINT_UNDEF=0` | 7 个 token 取断言列值 | 驳回且保留列值时仍渲染旧缩略图/无红卡 CTA/verified 不显示保留照片/第二证件驳回残留缩略图或无重提/ESLint no-undef 非 0 → 对应 token 归零 | dev |
| R5 | `bash scripts/verify-3827.sh r5` | `docs/evidence/3827/R5-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_BUILD_WEAPP_EXIT=0` `R5_WXML_NATIVE_TAGS=0` `R5_BUILD_H5_EXIT=0` | 3 个 token 取断言列值 | weapp/H5 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 标签（排除 base.wxml）→ 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Owner 2027-01-03 口径确认评论（OpenCode #3827 comment 2027-01-02T17:40:12Z）+ `confirm fail --reopen --need-more` 评论：保留身份证正反面/第二证件照至账户注销或实名失效后 3 年；自拍/视频人工审核后即删；归档 3 年、到期删除/匿名化；审核事务仅生成 face_capture 清理项/任务、不改 `users.id_photo_*` 与 `source_type=id_photo` 资产；账户注销/实名失效（删除/替换、审核拒绝、身份信息变更）触发归档时间戳；#3887 并入；存量兼容不回溯恢复。
  2. 文档权威（`origin/develop @ 0c25f3627`）：`docs/cases/id-photos.md`「实名材料留存与删除（2027-01-03 Owner 确认）」及 `docs/topics/media/media_directory.md` 同名章节；`docs/spec/api/api.md` / `docs/spec/ui/ui.md` 同步段；`docs/cases/lease.md`、`docs/en/api.md` 同 commit 更新；残留旧句 `docs/spec/features.md:20`、`docs/spec/api/api.md:6449` 由 D0 同步。
  3. 实现真值（baseline `origin/develop @ 0c25f3627`）：
     - `backend/handlers/face_review.go:958-1228,1148-1166`（审核清列/purge/snapshot）；
     - `backend/handlers/face_review_session.go:213-240`（合并审核 purge 合并）；
     - `backend/handlers/identity_lifecycle.go:109-365`（invalidate/onSecondDocDeleted/onSecondDocReplaced）；
     - `backend/handlers/user_onboarding.go:204-278,352-427,559-615,646-718`（用户/管理员上传删除与 #3887 根因）；
     - `backend/handlers/user_staff.go:2696-3060`（`PUT /api/users/me`）；
     - `backend/handlers/user_management.go:130-245`（管理员 PUT）、`backend/handlers/user_management_idcard.go:28-190`（UpdateIdCard/RejectIdPhotos）；
     - `backend/handlers/user_account_cancel.go:430-485`（注销本地事务）；
     - `backend/services/identity_media_purge.go:90-282`、`backend/services/media_cleanup.go:143-226`；
     - `backend/models/models.go:1380-1410`、`backend/database/db.go:534-554,732-832`、`backend/database/migrations/20261230002_*`、`20270102001_*`。
  4. 关联背景：`#3876`（已合并 `51ddd22d9` 合并审核/行级决策/会话 CAS）、`#3825`（D17 清理部分被 2027-01-03 口径取代，D18 存量占位保留）、`#3823`（驳回隐藏旧缩略图/类型保留）、`#3836`（证件变更重新人脸核身）、`#3517`、`#3561`、`#3887`（并入本单修复）、`#3780`（GC 冻结策略）、`#3046`（证据 runner 合同）。
- **差异核对（只读）**：F1–F14 为当前基线与新口径差异；若 `/work` 开始前 `origin/develop` 再前进或同文件出现冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 回 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - 归档 key 为空或列已空 → 归档 no-op（不报错、不产生空归档行）；重复归档同 `idempotency_key` → 返回既有记录，不改 `archived_at`/`expires_at`。
  - `media_assets` 缺行 → 仍按列 key 写归档记录，`sha256=unavailable`、`size_bytes=0`，不静默跳过。
  - 归档/任务/审计 DB 写失败 → 事务回滚并返回 5xx（不静默、不物理删除）；存储删除失败 → 审核/归档业务结果保留，任务 pending + attempts/last_error + ERROR 日志 + 调度重试。
  - 归档到期清理遇 `storage.Delete` 失败 → 记录保持 archived、attempts++、last_error 脱敏、ERROR 日志；10 次耗尽标 failed + 审计 + ERROR_EXHAUSTED，绝不 continue 静默。
  - purge payload 出现 `source_type=id_photo` 或 key 不在 `face_captures/` 前缀 → 报错拒绝删除并记录 `ERROR:IDENTITY_MEDIA_PURGE_UNEXPECTED_SOURCE`。
  - 跨用户/跨 source_type/业务资产误删 → R2/R3 隔离负例必须失败；`face_captures/{userID}/` 前缀不得跨 userID；归档保护键目录扫描不得误删其他资产。
  - `face_verified=true` 且旧 key 为空重传（#3887）→ 必须失效并派生 `uploaded`/`none`（双面齐 `uploaded`），不得保持 `verified`；非认证首次上传不得误写失效审计/归档空记录。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `scripts/heavy-run.sh --scope host` 生成（经 `scripts/verify-3827.sh`）。
  2. Go 测试复用 `testfixtures.SetupTestDB(t)` / 本地临时 `MediaStorage`（LocalStorage）；存储失败路径用本地目录/目录占位或 fake 注入；不依赖真实 OSS 外网；重命令仅定向包/测试，不跑全量 `go test ./...` / 全量 pre-ready。
  3. vitest jsdom 不运行真实小程序运行时；EditProfile 用既有 page-smoke mock 模式（H5 browser + weapp mock）覆盖 render；真实 weapp 产物由 R5 fresh `build:weapp` + wxml 原生标签探针覆盖；真机视觉不在 `/work` 执行。
  4. 扫描盲区：全仓 grep 必须带 `git grep`/`rg` 显式代码根；不扫描 ignored 资源目录；不修改 `docs/evidence/` 外历史归档。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 保留期限与范围：身份证正反面/第二证件照审核通过保留；自拍/视频审核后零宽限期即删（无 pending 主审核需使用时）；证件照在注销或实名失效后 3 年归档 | Owner（2027-01-03 口径）+ Architect | 已锁定：`expires_at = archived_at + 3 years`（`AddDate(3,0,0)`）；审核事务不删除/不清空 `id_photo`；自拍清理仅 face_capture 且尊重 pending primary 延后规则 | 若 Owner 要求新宽限期/不同年限 → 新 Issue 改策略，本单不留 TODO |
| D2 审核拒绝保留列值 + 写归档记录（不改 `users.id_photo_*`、不物理删除）；当前被拒照由驳回态 UI 隐藏；后续删除/替换不重复归档（幂等 key） | Architect | 已锁定：满足 Owner“审核事务仅生成 face_capture 清理项/任务，不改动 users.id_photo_* 与 source_type=id_photo 资产”与“审核拒绝触发归档时间戳”；前端 `rejected` 态隐藏旧缩略图；`second_doc` 审核通过保留 other，拒绝归档保留列值/类型 | 若实现改为审核拒绝清列则违反 Owner 第 1 条 → plan_gap 回 Architect |
| D3 删除/替换/清空当前列 + 归档旧 key（保留存储对象与 `media_assets` 供 3 年审计）；取消 #3825 D17 清理正面；`side=other` 删除不再清 front；类型保留（#3823） | Architect | 已锁定：删除/替换后当前列为空/新 key；旧 key 写 `identity_media_archives`（`is_referenced=false` + 归档保护）；不调用物理删除；D18 存量缺失正面占位保留 | 若保留旧 front 清理 → 与 docs 2027-01-03 D17 取代冲突 → plan_gap |
| D4 归档表与到期清理：`identity_media_archives` 字段/索引；到期清理删除存储对象 + `media_assets` + 清空 `storage_key` 匿名化 + `identity_media_archive_purged` 审计；失败重试 10 次耗尽 `identity_media_archive_purge_failed` + ERROR | Architect | 已锁定：迁移 `20270103001_identity_media_archive_3827`（up/down 成对）；`modelsToValidate` + `defaultMigrationArtifacts` 登记；复用 5 分钟 scheduler 扫描；不静默 | 若实现发现现有迁移版本冲突 → plan_gap 回 Architect 顺延 |
| D5 归档触发入口全集：审核拒绝、用户/管理员上传替换、用户/管理员删除、`PUT /api/users/me` 替换/清空/身份信息变更、管理员 `PUT` 替换/清空、`RejectIdPhotos`、账户注销；`UpdateIdCard` 不改变认证语义不归档 | Architect | 已锁定；全部同事务归档（失败回滚）；在租守卫/错误码/零副作用契约保持；#3887 四个 primary 入口统一 `hadOldKey \|\| face_verifiedBefore` 失效 | 发现遗漏写入口 → plan_gap 补行，不得只改单入口 |
| D6 存量兼容：旧 #3827 已清理证件照不恢复；保留 `face_verified=true` 派生 verified、真实 rejected 原因、第二证件空列 `face_verified` 豁免、下单/免押 `face_verified` 豁免；#3887 修复不改存量展示但修复后续上传失效 | Architect | 已锁定：兼容测试 `R2_LEGACY_COMPAT_OK` 必须保持；新流程不产生缺照 | 若为兼容放松新流程校验 → 拒绝 |
| D7 GC：归档/当前证件照保留期内 GC 豁免（注册表 + 目录扫描）；未审核 `face_captures/` 继续豁免；到期仅归档任务删除；业务资产/其他用户不受影响 | Architect | 已锁定：`GCOrphans` 加载归档与当前 key 保护；30 天孤儿 GC 对未归档非身份资产不变 | 若以豁免整个 `id_photo` 来源替代归档台账 → 过期无法回收，拒绝 |
| D8 迁移版本 `20270103001`（严格大于现有最大 `20270102001`）+ `purge_prefix` 列 additive；不改 `#3827`/`#3876` 已发布迁移文件 | Architect | 已锁定；down 对称删除；模型/工件登记 R3 断言 | 版本冲突/已落库环境跳过 → plan_gap |
| D9 证据合同：R1..R5 唯一 token 源本计划；旧 token `R2_*_PURGED` 等由新 token 取代；`docs/evidence/3827/plan.md` 刷新 Rev 4；产物必须 fix commit 后重新生成 | Architect | 已锁定；`scripts/verify-3827.sh` 走 `verify-lib.sh` + `verify_lib_finish`，provenance 首行 + `RESULT: PASS` 末行 | 产物沿用旧 commit/旧 #3827 断言 → 审计 REJECT |
| D10 未知标签 WARN 登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement/status:accepted/size:L/compliance/media` 记录于头部与本节；未识别标签为流程/工作量标签，不打开额外 checks 模块 | 不阻塞；按 selector 的 5 个 baseline/选中模块执行 |
| D11 基线/依赖顺序 | Architect | 基线 `origin/develop @ 0c25f3627`；前置 #3876 已合并且 #3825 已合并；本单先 D0 文档 commit → D2/D3 归档/迁移基础 → D1 审核改造 → D4 GC → D5 前端 → D6 测试 → D7 证据；不得先做下游前绕过归档台账 | 前置未满足或基线漂移 → HOLD / plan_gap |

## Baseline & Execution Order

- 基线：`origin/develop @ 0c25f3627`（已含 #3876 合并审核 `51ddd22d9`、#3825、Owner docs commit `0c25f3627`）；无需额外外部 Issue；D11 已锁定顺序。
- 本单内拓扑顺序：D0 文档 commit → D2 模型/迁移/归档服务 → D3 归档触发/审核与 #3887 → D4 GC → D5 前端 → D6 测试 → D7 证据（D1 审核改造在 D2 归档 helper 之后）。

## Out of Scope

- 不回溯恢复旧 #3827 已物理删除的历史证件照；不批量回溯清理/归档历史已审核但未归档的存量证件照（需 Owner 另行授权与执行计划）。
- 不新增归档查看 API / PC 后台归档管理页面（归档仅审计/争议/合规访问，沿用 DB/运维审计；不在本单做 UI）。
- 不修改 `docs/topics/iam/iam.md` 等非核心文档；不改 `docs/cases/lease.md`/`docs/en/api.md`（Owner commit 已更新且本单不改其语义，仅确认不冲突）。
- 不改变 #3168 账户注销的 IAM 终态/密码/频控顺序、#3561 在租拦截与分档确认、#3876 合并审核会话/行级决策/Token CAS、#3836 approve guards、#3822/#3823 第二证件类型/介绍信退役、支付/订单/免押规则。
- 不修改 `UpdateIdCard`（员工录入实名信息不改变 `face_verified` 语义）；不处理真实 OSS 私有桶外网连通性/真机视觉/微信开发者工具；不重跑全量 `go test ./...` / 全量 pre-ready（由父/批次 gate 承担）。
- 不修改无关 `instrument_media`/`content_image`/`avatar`/agreement 的 180 天/30 天清理策略。

### Workload

- Size: L
- Basis: 约 20 个后端/前端/文档实现与测试文件 + 1 个新迁移（2 文件）+ 5 行 Evidence Contract（R1–R5）+ 1 个归档表/调度 + 多入口对称修改 + 3 类测试（Go handler/service/database、vitest render、构建探针）
- Confidence: medium

### Files（变更文件清单）

- `docs/cases/id-photos.md`
- `docs/topics/media/media_directory.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `backend/models/models.go`
- `backend/models/identity_media_archive.go`
- `backend/database/db.go`
- `backend/database/migrations/20270103001_identity_media_archive_3827.up.sql`
- `backend/database/migrations/20270103001_identity_media_archive_3827.down.sql`
- `backend/services/identity_media_archive.go`
- `backend/services/identity_media_purge.go`
- `backend/services/media_cleanup.go`
- `backend/handlers/face_review.go`
- `backend/handlers/face_review_session.go`
- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/user_management.go`
- `backend/handlers/user_management_idcard.go`
- `backend/handlers/user_account_cancel.go`
- `backend/main.go`
- `backend/database/identity_media_archive_3827_test.go`
- `backend/database/identity_media_purge_3827_test.go`
- `backend/handlers/face_review_media_purge_3827_test.go`
- `backend/handlers/face_review_media_purge_3827_status_test.go`
- `backend/handlers/identity_media_archive_3827_test.go`
- `backend/handlers/second_doc_first_doc_gate_3825_test.go`
- `backend/handlers/identity_review_cascade_3876_test.go`
- `backend/handlers/identity_scenario_3876_test.go`
- `backend/handlers/id_photo_delete_3561_test.go`
- `backend/handlers/identity_invalidate_3161_test.go`
- `backend/handlers/second_doc_3518_test.go`
- `backend/handlers/second_doc_type_3562_test.go`
- `backend/handlers/second_doc_retire_3162_test.go`
- `backend/handlers/user_account_cancel_test.go`
- `backend/services/identity_media_archive_3827_test.go`
- `backend/services/identity_media_purge_3827_test.go`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-purged-3827.test.jsx`
- `frontend-mobile/scripts/page-smoke/identity-media-retention-3827.test.jsx`
- `scripts/verify-3827.sh`
- `docs/evidence/3827/plan.md`
- `docs/evidence/3827/evidence.json`
- `docs/evidence/3827/pre-ready-3827.json`
- `docs/evidence/3827/R1-docs-first.txt`
- `docs/evidence/3827/R2-review-purge.txt`
- `docs/evidence/3827/R3-purge-service-gc.txt`
- `docs/evidence/3827/R4-edit-profile-render.txt`
- `docs/evidence/3827/R5-build-weapp-probe.txt`

*Model: DeepSeek V4.1 Flash 1214*

