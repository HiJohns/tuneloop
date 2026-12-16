## Accepted Plan (Rev 1)

Issue: #3518 — [Follow-up][UX] 第二证件照需用户指定证件类型，员工确认界面展示类型+照片+视频
Checks-Index: v1

Tags: code:go, code:js, frontend-ux, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,size:M" --files "backend/handlers/face_review.go,backend/handlers/face_verify_status.go,backend/handlers/user_staff.go,frontend-pc/src/components/FaceReviewModals.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,backend/handlers/second_doc_3518_test.go,frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx,scripts/verify-3518.sh,scripts/verify-3518.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md,docs/spec/features.md,docs/evidence/3518/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `size:M`（流程/规模标签，非任务特征，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 Go 测试证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 与用例 `docs/cases/id-photos.md`；详见 `## Core Update`。
>
> **Owner 裁定基线（2026-12-16，评论 #3/#4）**：维持 #3162 **不做证件类型选择**；历史 `id_photo_other_type` 有值时只读展示、空值兼容；Q4=A（弹窗展示第二证件照 + 该用户最近一次核身/注册核身批次的自拍照片与视频，标注来源批次与时间，无则「无」；不新增第二证件视频上传）；Q5=A；Q6.1 照片标签错位由 #3548 已修；Q6.2 Checkout 担保合同不在本单；Q6.3 `second_doc` 驳回后用户可重新提交第二证件照（不重新人脸采集），新 `second_doc pending` 批次、不影响 `face_verified` 与五态。本计划严格按该裁定拆分，不恢复类型选择。

## 现状核对（只读，baseline `origin/develop` @ `8ceb79046`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | #3548 已合并：`GET /api/admin/face-review/queue` 的 `id_photos` 按 `kind` 分组（`second_doc` 仅 `id_photo_other`；其余仅 front/back）；PC 队列已有「审核类型」列、按类型弹窗标题与类型标签；Q6.1「front/back/other 全标第二证件照」已修复 | `backend/handlers/face_review.go:183-198`；`frontend-pc/src/components/FaceReviewModals.jsx:29-55,109-235`；`frontend-pc/src/pages/admin/face-review/index.jsx:150-205`；`docs/evidence/3548/plan.md` |
| 2 | `second_doc` 队列条目的 `selfie_urls` 只查 `source_id=batch_id` 的 `media_assets`；`second_doc` 批次自身没有视频/自拍上传，故 `selfie_urls` 恒为空，弹窗无法展示用户核身照片/视频 | `backend/handlers/face_review.go:199-206`；`docs/spec/api/api.md:5948-5975`（样例 second_doc `selfie_urls: []`） |
| 3 | `FaceReviewApproveModal` 的 `second_doc` 分支只渲染 `IDPhotoCompare` + 历史类型（有值时）+ 历史介绍信；未展示 `record.user_name`，未展示最近核身批次自拍照片/视频、来源批次与时间 | `frontend-pc/src/components/FaceReviewModals.jsx:32-55,215-240`；`backend/handlers/face_review.go:148-206`（已有 `user_name`） |
| 4 | `second_doc` 审核通过/驳回快照只落批次/实名信息，不记录第二证件照存储键与关联核身批次素材引用 | `backend/handlers/face_review.go:468-512` |
| 5 | `GET /api/users/me` 只返回 `id_photo_other_verified`（bool），不返回第二证件审核状态与驳回原因；`id_verify_status` 五态明确排除 `second_doc`（#3314） | `backend/handlers/user_staff.go:1970-1996`；`backend/handlers/face_verify_status.go:13-18,44-106` |
| 6 | 移动端 `EditProfile` 仅有 `id_photo_other_verified` 布尔态；`IdPhotoUploader` 在已有图片时只显示图片 + 右上角删除 X，没有显式「重新提交」入口；用户不知道第二证件被驳回及原因 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:29,95-134,384-393`；`frontend-mobile/src/components/IdPhotoUploader.jsx:300-337` |
| 7 | 后端 `POST /api/user/id-photo` 的 `side=other` 已具备：写新照片、重置 `id_photo_other_verified=false`、无 pending `second_doc` 时创建新 pending、历史类型/介绍信只读、不动 `face_verified`；缺的是用户侧状态/入口与证明测试 | `backend/handlers/user_onboarding.go:239-282`；`docs/spec/api/api.md:5680-5684` |
| 8 | #3162 口径保持：各入口/审核 approve 不接收、不写 `id_photo_other_type`；`second_doc` 审核通过只写 `id_photo_other_verified=true` 与 `face_verified` 无关；#3545 已把驳回通知文案改为第二证件语义 | `backend/handlers/user_onboarding.go:129-131,251-253`；`backend/handlers/face_review.go:378-383,514-533`；`docs/cases/id-photos.md:278-282,471-479` |
| 9 | 端点均已注册且本单不新增/不改路径：`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/users/me`、`POST /api/user/id-photo` | `backend/main.go:381,383,804,819`；`scripts/api-endpoint-check.sh --extract` |
| 10 | 既有测试基线：`face_review_kind_3548_test.go` 锁 `id_photos` 分组；`face_verify_reject_reason_3486_test.go` 锁 `second_doc` 不参与五态；`user_id_photos_test.go` 锁上传重置认证态/pending 幂等；`face_review_name_check_3298_test.go` 锁 `second_doc` 快照不写 `second_doc_type` | 上述测试文件（origin/develop） |

## 变更设计（实现前锁定）

### D1 后端审核队列：`second_doc` 附带最近核身/注册核身批次素材（`backend/handlers/face_review.go`）

- 新增响应结构（仅对 `kind=second_doc` 返回，其它 `kind` 保持既有载荷不变）：

```json
"latest_face_capture": {
  "batch_id": "uuid-registration",
  "kind": "registration",
  "submitted_at": "2026-08-28T10:00:00Z",
  "selfie_urls": ["/uploads/media/face_captures/u/b/selfie.jpg", "/uploads/media/face_captures/u/b/selfie.mp4"]
}
```

- 取数规则（唯一 helper，Queue 与 Review 快照复用）：
  - 在同一用户 `face_capture_batches` 中按 `submitted_at DESC` 取最近一条 **非 `second_doc` 且非 `identity`** 的批次（含历史空 `kind`/`registration`；`identity` 是身份证复审且无自拍素材，不作为核身来源）；无可取批次时 `latest_face_capture` 字段缺省；
  - 查询其 `media_assets`（`source_id=batch_id AND source_type=face_capture`，`created_at ASC`），经现有 `resolveSelfieURL` 归一化/签名输出 `selfie_urls`（照片与视频混排，前端按扩展名分流）；
  - 查询失败显式 `log.Printf` 并保留 nil/空结果，不伪造素材、不 500 整个队列；`id_photos` 继续保留 #3548 的按 `kind` 分组逻辑（回归不翻转）。
- 快照留痕：`POST /api/admin/face-review/:batchId` 的 `audit_logs.details` 在 `batch.Kind == "second_doc"` 时增加：
  - `second_doc_photo`：当时 `users.id_photo_other` 的规范化存储键（非临时签名 URL）；
  - `latest_face_capture_batch_id`：上述最近核身批次 id（存在时）；
  - `latest_face_capture_media_keys`：该批次素材存储键数组（存在时，照片/视频均含）。
  - 不写 `second_doc_type`（保持 #3162/#3298 既有断言）；不改 approve/reject 状态流转、不改 `face_verified`/五态。

### D2 后端 `GET /api/users/me`：第二证件审核状态与驳回原因（`backend/handlers/face_verify_status.go` + `backend/handlers/user_staff.go`）

- 新增与五态分离的派生函数 `deriveSecondDocStatusAndReason(db, user)`（放在 `face_verify_status.go`，不触碰 `deriveIdVerifyStatusAndReason`）：
  - `id_photo_other` 为空 → `id_photo_other_status="none"`，原因为空；
  - `id_photo_other_verified=true` → `"approved"`，原因为空；
  - 否则按 `submitted_at DESC` 取最新 `kind=second_doc` 批次：
    - `pending` → `"pending"`，原因为空；
    - `rejected` → `"rejected"`，原因取 `reject_reason` trim 后原值（为空则空串）；
    - 其它/无批次 → `"unverified"`，原因为空。
  - 查询失败显式日志并按 `"unverified"` 返回，不把旧驳回原因泄漏到 pending/approved。
- `GetCurrentUser` 响应新增 `id_photo_other_status` 与 `id_photo_other_reject_reason`；`id_verify_status` / `id_verify_reject_reason` / `face_verified` 派生与结果逐字不变（#3314/#3486 回归）。旧客户端忽略新增字段。
- 后端重提行为以现有 `POST /api/user/id-photo` (`side=other`) 为准，不新增端点；新增测试锁定「rejected 后重提 → 新 pending、旧 rejected 保留、历史类型保留、`face_verified` 与五态不变」。

### D3 移动端编辑资料：第二证件状态 + 驳回重提入口（`frontend-mobile/src/components/IdPhotoUploader.jsx` + `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`）

- `IdPhotoUploader` 的 `useImperativeHandle` 新增 `chooseFile()`：weapp 调用既有 `handleWeappChoose()`，H5 触发既有隐藏 `fileInputRef.current.click()`；不新增上传接口、不改上传失败/重试/删除语义；继续跨端复用同一 `.jsx`（不引入 weapp 不渲染的原生控件）。
- `EditProfile` 新增 state `idPhotoOtherStatus` / `idPhotoOtherRejectReason`，从 `GET /api/users/me` 读取并在 `fetchUser` / `refreshIdVerifyState` 同步；`IdPhotoUploader` 绑定 `ref`（`idPhotoOtherRef`）。
- 第二证件区（保持 #3162：**无类型选择、无介绍信**）按状态展示：
  - `pending`：`第二证件照审核中` 提示（不提供误导性重新认证入口）；
  - `approved`：`第二证件已认证` 提示（可选简洁标签）；
  - `rejected`：红色面板 `data-testid="second-doc-rejected"` 显示标题「第二证件审核未通过」、驳回原因（`id_photo_other_reject_reason` 非空时「驳回原因：…」）、说明「仅需重新提交第二证件照，无需重新进行人脸识别」以及按钮 `data-testid="second-doc-resubmit"`（文案「重新提交第二证件照」），点击调用 `idPhotoOtherRef.current?.chooseFile()`；
  - 上传成功后既有 `onChange` + `refreshIdVerifyState()` 刷新为 `pending`，不跳转 `/face-verify`、不触发人脸采集、不清除已认证绿卡（`face_verified` 不变）；
  - `id_photo_other_status` 缺省/旧服务端 → 沿用旧展示，不崩溃。

### D4 PC 审核弹窗：`second_doc` 展示姓名 + 历史类型（只读）+ 第二证件照 + 最近核身素材（`frontend-pc/src/components/FaceReviewModals.jsx`）

- 只在 `FaceReviewApproveModal` 的 `isSecondDoc` 分支扩展（不改注册核身分支、不改载荷 `buildApprovePayload`、不改通过/驳回门控、不新增类型选择控件）：
  - 展示**用户姓名**：`record.user_name || '-'`（`data-testid="second-doc-user-name"`）；
  - 历史类型：仅当 `record.id_photo_other_type` 非空展示「历史第二证件类型：{中文}（只读）」（保留现有 `data-testid="second-doc-history-type"`；空值不渲染）；
  - 第二证件照：沿用 `IDPhotoCompare variant="second_doc"`（#3548 仅 `id_photo_other`，带预览放大）；
  - 新增「最近核身/注册核身批次自拍照片与视频」区块（`data-testid="second-doc-face-capture"`）：
    - 有 `latest_face_capture`：展示来源信息「来源批次：{batch_id} · {registration/历史} · 提交时间：{formatBeijingDateTimeShort(submitted_at)}」；`selfie_urls` 按现有扩展名规则分为照片与视频：
      - 照片用 antd `Image`（尺寸约 180×120，`preview` 可放大；标注「自拍照片」）；
      - 视频用 `<video controls preload="metadata" src={url}>`（可直接播放；标注「自拍视频」）；
      - 某类或全部为空时明确显示「无」；
    - 无 `latest_face_capture`：明确显示「最近核身/注册核身批次：无」；不伪造历史素材；
  - 不展示 front/back 标签（保持 #3548），不出现类型选择控件；无 `latest_face_capture` 的旧 fixture 安全降级。

### D5 测试与证据（新增/修改测试文件与 runner）

- 新增 `backend/handlers/second_doc_3518_test.go`（`testfixtures.SetupTestDB(t)`，禁止自建连接/DDL/TRUNCATE）：
  - `TestFaceReviewSecondDoc3518`（子用例覆盖 Queue 与 Review 快照）：
    - 同一用户两条 registration 批次（旧/新）+ pending `second_doc`，新 registration 带 image+video `media_assets`；调用 `FaceReviewHandler.Queue`（GET 入口）断言 `second_doc` 条目的 `latest_face_capture` 为**最新** registration 的 batch_id/submitted_at/两条 URL，`id_photos` 仍仅 `[other]`，#3548 分组保持；
    - 无 registration 批次的用户 → `second_doc` 条目无 `latest_face_capture`；
    - `Review` reject/approve `second_doc` → `audit_logs.details` 含 `second_doc_photo`、`latest_face_capture_batch_id`、`latest_face_capture_media_keys`（含 photo+video key），且不含 `second_doc_type`、`face_verified` 不变。
  - `TestSecondDocResubmit3518`：
    - `/users/me` 覆盖 `rejected`（原因原样）、`pending`（原因空）、`approved`（原因空）、无照片 `none`；同时断言 `id_verify_status` 仍由人脸批次决定（`second_doc` rejected 不参与五态）；
    - `POST /api/user/id-photo` `side=other` 在 `second_doc` rejected 后重提 → 200，新建恰好 1 条 pending `second_doc`、旧 rejected 保留、`id_photo_other_verified=false`、`face_verified` 与 `id_verify_status` 不变、历史 `id_photo_other_type` 原样保留；随后 `/users/me` 状态转 `pending` 且原因清空。
- 新增 `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`（vitest + `@testing-library/react` 真实 render/fireEvent）：
  - H5 与 weapp 均渲染 `EditProfile`，fixture `/users/me` 返回 `face_verified=true`、`id_verify_status=verified`、`id_photo_other` 非空、`id_photo_other_status=rejected`、`id_photo_other_reject_reason=…`；
  - 断言驳回面板/原因/「重新提交第二证件照」可见；点击按钮在 H5 触发文件选择、在 weapp 调用 `Taro.chooseImage`；选择后上传请求为 `/user/id-photo` `side=other`，刷新响应 `id_photo_other_status=pending` 后展示审核中；断言 `face_verified` 绿卡保持在、不会跳转 `/face-verify`、无类型选择控件。
- 新增 `scripts/verify-3518.mjs`：沿用 `verify-3548.mjs` 的 esbuild + headless Chromium + `MemoryRouter` + fetch stub 模式，渲染真实 `FaceReviewPage`，点击 `second_doc` 行「通过」打开弹窗，覆盖「有历史类型 + 有最近核身照片/视频」「无历史类型 + 无核身批次」两个 fixture；验证用户姓名、第二证件照、历史类型只读/缺失隐藏、来源批次/时间、自拍照片与视频（`img` 预览点击出现 antd preview；`video[controls]`）、无素材显示「无」、无 front/back 标签、无类型选择控件、`window.error` 为 0。
- 新增 `scripts/verify-3518.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3518`，末行 `verify_lib_finish 3518`，支持 r1–r6；重命令经 `heavy-run.sh --scope host`（只包单条命令）；Go 测试经 `go-test-guard.sh` 防零用例假绿；r3 调 `node scripts/verify-3518.mjs`；r4 调新增 vitest；r5 文档静态断言；r6 构建/lint/既有定向回归。

## Core Update

[Core Update Required] —— 以下文档属/关联 `AGENTS.md` 核心与用例文档；本单按 Owner 裁定保持 #3162 无类型选择，仅补全与类型无关的展示/重提契约。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`、`GET /api/users/me` 章节） | 队列只说明按 kind 分组证件照 + 当前批次 selfie_urls；`second_doc` 样例 selfie_urls 空；`/users/me` 无第二证件状态字段；审核快照未记照片/素材引用 | 新增 `latest_face_capture` 字段说明与样例（仅 `second_doc`；最近非 second_doc/identity 的 registration 批次，含来源 batch_id/kind/submitted_at/selfie_urls，无则缺省）、审核快照 `second_doc_photo`/`latest_face_capture_batch_id`/`latest_face_capture_media_keys`；`/users/me` 字段表新增 `id_photo_other_status`（none/pending/approved/rejected/unverified）与 `id_photo_other_reject_reason`，明确不改变 `id_verify_status` 五态且不得重新引入类型写入 | 外部契约唯一权威，避免前端/审核端对字段口径漂移 |
| `docs/spec/ui/ui.md`（§2.6 编辑资料第二证件区、§2.6.2c PC 审核页/§2.21.2） | §2.6 无第二证件审核状态/驳回重提入口；§2.6.2c 弹窗只列第二证件照与历史类型，未列用户姓名/最近核身照片视频；§2.21.2 未写重提 | 新增：`second_doc` 驳回后编辑资料显示「第二证件审核未通过」+ 驳回原因 +「重新提交第二证件照」CTA（不重做人脸、不影响 face_verified/五态、无类型选择）；`second_doc` 通过弹窗展示用户姓名、第二证件照、历史类型只读（有值才显示）、最近核身/注册核身批次自拍照片与视频（来源批次+时间，照片可放大、视频可播放，无则「无」），不展示 front/back、无类型选择 | 把 Owner Q4=A / Q6.3 写成可判定 UI 契约 |
| `docs/cases/id-photos.md`（seq 4/12、第二证件独立复审、编辑资料/审核端章节） | 只记第二证件上传/复审与不参与五态，未记驳回重提入口与弹窗最近核身素材 | 在编辑资料用例/规则补「第二证件驳回 → 状态/原因 + 重新提交入口 → 新 second_doc pending、不重做人脸、不改五态」；审核端用例补 `second_doc` 弹窗展示姓名/第二证件照/历史类型只读/最近核身照片视频（来源批次+时间，无则「无」）与快照留痕 | 用例覆盖 #3506 复测路径与 Owner 新口径 |
| `docs/spec/features.md`（line 18 实名核身与证件审核段落） | 只写第二证件认证态/重审与类型退役，未写驳回重提入口与审核弹窗素材展示 | 在该段追加简明口径：`second_doc` 驳回后可在编辑资料重新提交第二证件照（新 pending、不影响 face_verified/五态、无类型选择）；审核弹窗展示用户姓名、第二证件照与最近核身批次自拍照片/视频（来源批次+时间）；不新增视频上传 | 核心功能摘要与用例/接口/UI 文档保持同步 |

## 被翻转的既有断言

无既有断言翻转。`id_photos` 按 kind 分组（#3548）、`second_doc` 审核不写 `second_doc_type`/不改 `face_verified`/不参与五态（#3162/#3298/#3314/#3545）、`second_doc` 上传幂等与重置认证态（#1924/#3517）、`/users/me` 的 `id_verify_status`/`id_verify_reject_reason`（#3486）全部保持；新增字段为向后兼容增量，旧 fixture 缺少 `latest_face_capture` / `id_photo_other_status` 时按无素材/旧展示降级。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `second_doc` 审核队列附带最近 registration 核身批次的 selfie 照片与视频（最新批次、来源 batch_id/时间），无核身批次时缺省；Review 快照记录第二证件照与关联素材 storage key；#3548 `id_photos` 分组保持 | `backend/handlers/face_review.go`、`backend/handlers/second_doc_3518_test.go` | `bash scripts/verify-3518.sh r1`（`TestFaceReviewSecondDoc3518`，`GET /api/admin/face-review/queue` + `POST /api/admin/face-review/:batchId` handler 入口） | 同一用户新旧两条 registration + pending second_doc；另一用户无 registration；Review approve/reject `second_doc` | linux Go handler + 真实测试库 | `latest_face_capture` 指向最新 registration 的 `batch_id`/`submitted_at`，`selfie_urls` 含 image+video 两条；无 registration 时字段缺省；`id_photos` 仅 `[other]`；快照含 `second_doc_photo`/`latest_face_capture_batch_id`/`latest_face_capture_media_keys` 且不含 `second_doc_type`、`face_verified` 不变 | `bash scripts/verify-3518.sh r1` → `docs/evidence/3518/R1-face-review-second-doc.txt` |
| R2 `GET /api/users/me` 返回第二证件状态/驳回原因且不改五态；`second_doc` rejected 后 `POST /api/user/id-photo` 重提创建新 pending、保留旧 rejected、不改 face_verified/五态/历史类型 | `backend/handlers/face_verify_status.go`、`backend/handlers/user_staff.go`、`backend/handlers/second_doc_3518_test.go` | `bash scripts/verify-3518.sh r2`（`TestSecondDocResubmit3518`，`GET /api/users/me` + `POST /api/user/id-photo` handler 入口） | rejected/pending/approved/无照片四态用户；rejected second_doc 用户上传 side=other | linux Go handler + 真实测试库 | 四态 status/reason 真值正确（pending/approved 原因为空）；rejected 重提后新 pending=1、旧 rejected 保留、`id_photo_other_verified=false`、`face_verified` 与 `id_verify_status` 不变、历史 `id_photo_other_type` 保留；随后 status=pending/reason 空 | `bash scripts/verify-3518.sh r2` → `docs/evidence/3518/R2-second-doc-resubmit.txt` |
| R3 PC `second_doc` 通过弹窗真实 DOM：显示用户姓名、第二证件照、历史类型只读/空值不显示、最近核身来源批次+时间、自拍照片可放大预览、视频可播放、无素材显示「无」、无 front/back 标签、无类型选择 | `frontend-pc/src/components/FaceReviewModals.jsx`、`scripts/verify-3518.mjs` | `bash scripts/verify-3518.sh r3`（esbuild 打包真实 `FaceReviewPage` + headless Chromium `MemoryRouter` + fetch stub，点击通过弹窗） | fixture A：second_doc + 历史类型 student + `latest_face_capture`（image+video）；fixture B：无历史类型 + 无 latest_face_capture | PC Chromium 真实 render/DOM | 姓名/第二证件照/历史类型/来源批次/时间/自拍照片/视频均可见；点击照片出现 antd preview；video 带 controls；fixture B 历史类型不渲染且显示「无」；不出现「证件照正面/反面」，无 `select`/类型选择；`R3_RENDER_ERRORS=0` | `bash scripts/verify-3518.sh r3` → `docs/evidence/3518/R3-pc-modal-ui.txt` |
| R4 移动端 H5 + weapp 编辑资料：second_doc rejected 显示驳回原因+重新提交 CTA；点击选择并上传 `side=other`，刷新为 pending，保持 face_verified 绿卡、不跳人脸页、无类型选择 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx` | `bash scripts/verify-3518.sh r4`（vitest 真实 render/fireEvent DOM，覆盖 H5 与 weapp 平台分支） | `/users/me` 返回 rejected + 原因 + face_verified=true；点击 `second-doc-resubmit` 后上传侧 `other` 成功，刷新返回 pending | H5 + weapp（vitest jsdom render） | H5/weapp 均显示驳回面板/原因/CTA；H5 触发文件选择、weapp 触发 `Taro.chooseImage`；上传请求 `/user/id-photo` `side=other`；刷新后显示审核中；face_verified 保持、未导航 `/face-verify`、无类型选择控件 | `bash scripts/verify-3518.sh r4` → `docs/evidence/3518/R4-mobile-resubmit-ui.txt` |
| R5 核心/用例文档同步（api.md 队列 latest_face_capture+快照+users/me 字段；ui.md 弹窗/重提入口；cases 与 features）且仍保持无类型选择 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/spec/features.md`、`scripts/verify-3518.sh` | `bash scripts/verify-3518.sh r5`（静态 grep 断言） | fix commit 后干净工作树 | docs（Markdown 静态断言） | 四份文档含新口径关键词；api.md 含 `latest_face_capture`、`id_photo_other_status`、`id_photo_other_reject_reason`；ui.md/cases 含 `second-doc-resubmit`/驳回原因/重新提交/无则「无」；保留「无类型选择」口径 | `bash scripts/verify-3518.sh r5` → `docs/evidence/3518/R5-docs.txt` |
| R6 构建/lint/回归：Go build、PC vite build+ESLint、移动端 ESLint+build:h5+build:weapp+原生 HTML 探针、既有 face-review/users/me 与移动端证件照定向测试不回归 | `backend/handlers/face_review.go`、`backend/handlers/face_verify_status.go`、`backend/handlers/user_staff.go`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`scripts/verify-3518.sh` | `bash scripts/verify-3518.sh r6` | fix commit 后干净工作树（Node 22; Go; Vite; Taro weapp build） | backend + PC + H5/weapp 构建与回归 | `go build ./...` exit 0；PC `vite build` exit 0；PC/移动改动文件 ESLint `no-undef=0` 且 exit 0；移动 `build:h5`/`build:weapp` exit 0；weapp 原生 HTML 探针命中 0；既有 Go/移动端定向测试 exit 0 | `bash scripts/verify-3518.sh r6` → `docs/evidence/3518/R6-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 同一用户：旧 registration、新 registration + image/video `media_assets`、pending `second_doc`；另用户仅 pending `second_doc` 无 registration；Review `second_doc` approve/reject（含 photo + face media keys） | `bash scripts/verify-3518.sh r1`（Go handler 测试 `TestFaceReviewSecondDoc3518`，经 `GET /api/admin/face-review/queue` 与 `POST /api/admin/face-review/:batchId`，真实 testfixtures PostgreSQL） | `docs/evidence/3518/R1-face-review-second-doc.txt`（文本：provenance + token + RESULT） | `R1_LATEST_FACE_BATCH=1`；`R1_LATEST_SELFIE_PHOTO=1`；`R1_LATEST_SELFIE_VIDEO=1`；`R1_LATEST_SOURCE_TIME=1`；`R1_NO_FACE_OMITTED=1`；`R1_ID_PHOTOS_GROUPED=1`；`R1_SNAPSHOT_PHOTO_KEY=1`；`R1_SNAPSHOT_FACE_REFS=1`；`R1_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 不取最新 registration（取旧批次/当前 second_doc）→ `R1_LATEST_FACE_BATCH=0`；不查 media_assets → `R1_LATEST_SELFIE_PHOTO=0`/`VIDEO=0`；无批次仍返回对象 → `R1_NO_FACE_OMITTED=0`；破坏 #3548 分组 → `R1_ID_PHOTOS_GROUPED=0`；快照不写 photo/refs 或写 second_doc_type → `R1_SNAPSHOT_PHOTO_KEY=0`/`R1_SNAPSHOT_FACE_REFS=0` |
| R2 | 四态用户（rejected 原因「第二证件不清晰」、pending、approved、无照片）；rejected `second_doc` 用户 POST `side=other` 重提；`face_verified=true` 或 registration pending 做五态不变断言 | `bash scripts/verify-3518.sh r2`（Go handler 测试 `TestSecondDocResubmit3518`，经 `GET /api/users/me` 与 `POST /api/user/id-photo`） | `docs/evidence/3518/R2-second-doc-resubmit.txt` | `R2_ME_STATUS_REJECTED=1`；`R2_ME_REJECT_REASON=1`；`R2_ME_STATUS_PENDING=1`；`R2_ME_STATUS_APPROVED=1`；`R2_ME_NO_OTHER_NONE=1`；`R2_RESUBMIT_NEW_PENDING=1`；`R2_OLD_REJECTED_KEPT=1`；`R2_FACE_VERIFIED_UNCHANGED=1`；`R2_ID_VERIFY_STATUS_UNCHANGED=1`；`R2_HISTORY_TYPE_KEPT=1`；`R2_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 状态派生复用五态或 pending/approved 带原因 → 对应 token 0；重提不建新 pending 或复用旧 rejected → `R2_RESUBMIT_NEW_PENDING=0`；重提改 face_verified/五态 → `R2_FACE_VERIFIED_UNCHANGED=0`/`R2_ID_VERIFY_STATUS_UNCHANGED=0`；清历史类型 → `R2_HISTORY_TYPE_KEPT=0` |
| R3 | esbuild 真实 `FaceReviewPage` + `MemoryRouter` + fetch stub：fixture A second_doc（user_name=张三、历史类型 student、id_photos=[other]、latest_face_capture 带 image+video）；fixture B 无历史类型、latest_face_capture 缺省；点击行内通过读取真实 DOM | `bash scripts/verify-3518.sh r3`（`node scripts/verify-3518.mjs` → headless Chromium 渲染 `/face-review`，点击通过弹窗） | `docs/evidence/3518/R3-pc-modal-ui.txt` | `R3_USER_NAME_SHOWN=1`；`R3_SECOND_PHOTO_SHOWN=1`；`R3_HISTORY_TYPE_SHOWN=1`；`R3_HISTORY_TYPE_EMPTY_ABSENT=1`；`R3_SOURCE_BATCH_SHOWN=1`；`R3_SOURCE_TIME_SHOWN=1`；`R3_SELFIE_PHOTO_SHOWN=1`；`R3_SELFIE_PHOTO_PREVIEW=1`；`R3_SELFIE_VIDEO_CONTROLS=1`；`R3_NO_FACE_CAPTURE_NONE=1`；`R3_NO_FRONT_BACK_LABELS=1`；`R3_NO_TYPE_SELECT=1`；`R3_RENDER_ERRORS=0`；末行 `RESULT: PASS` | 不渲染用户姓名/来源信息/自拍照片/视频 → 对应 token 0；视频无 controls → `R3_SELFIE_VIDEO_CONTROLS=0`；无核身批次不显示「无」→ `R3_NO_FACE_CAPTURE_NONE=0`；仍标 front/back → `R3_NO_FRONT_BACK_LABELS=0`；新增类型选择控件 → `R3_NO_TYPE_SELECT=0`；渲染抛错 → `R3_RENDER_ERRORS>0` |
| R4 | vitest 真实 `EditProfile`（H5 与 weapp 分支）+ fetch/Taro mock：`/users/me` 返回 `face_verified=true`、`id_verify_status=verified`、`id_photo_other_status=rejected`、原因非空；点击 `second-doc-resubmit`，选择文件上传返回成功，刷新返回 `pending` | `bash scripts/verify-3518.sh r4`（vitest `second-doc-resubmit-3518.test.jsx`，真实 render/fireEvent） | `docs/evidence/3518/R4-mobile-resubmit-ui.txt` | `R4_H5_REJECTED_PANEL=1`；`R4_H5_REJECT_REASON=1`；`R4_H5_RESUBMIT_CTA=1`；`R4_H5_RESUBMIT_UPLOADS_OTHER=1`；`R4_H5_PENDING_AFTER_SUBMIT=1`；`R4_H5_FACE_VERIFIED_KEPT=1`；`R4_H5_NO_FACE_NAV=1`；`R4_WEAPP_RESUBMIT_CTA=1`；`R4_WEAPP_CHOOSE_IMAGE=1`；`R4_WEAPP_UPLOAD_OTHER=1`；`R4_WEAPP_PENDING_AFTER_SUBMIT=1`；`R4_WEAPP_NO_FACE_NAV=1`；`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | 不渲染驳回面板/原因/CTA → 对应 token 0；按钮不触发文件选择/chooseImage → `R4_*_CHOOSE_IMAGE=0`/上传 token 0；重提跳转 `/face-verify` → `R4_*_NO_FACE_NAV=0`；刷新后仍 rejected → `R4_*_PENDING_AFTER_SUBMIT=0`；失去已认证绿卡 → `R4_H5_FACE_VERIFIED_KEPT=0` |
| R5 | 修后仓库四份文档真身；`scripts/verify-3518.sh r5` grep 断言 | `bash scripts/verify-3518.sh r5` | `docs/evidence/3518/R5-docs.txt` | `R5_API_LATEST_FACE=1`；`R5_API_USERS_ME_STATUS=1`；`R5_UI_MODAL_SECOND_DOC=1`；`R5_UI_RESUBMIT=1`；`R5_CASES_RESUBMIT_MODAL=1`；`R5_FEATURES=1`；`R5_NO_TYPE_SELECTION=1`；末行 `RESULT: PASS` | 删任一文档新条款 → 对应 token 0；文档写成要求选择证件类型 → `R5_NO_TYPE_SELECTION=0`；api.md 缺字段名或 ui.md 缺来源/无则无 → 对应 token 0 |
| R6 | fix commit 后干净工作树；Node 22、Go 模块、PC/移动依赖；定向回归集合（face_review 3548/3545、face_verify_second_doc_3314、user_id_photos；移动端 id-photo-flow-3160、id-photo-face-cta-3531、face-verify-ux-3486） | `bash scripts/verify-3518.sh r6` | `docs/evidence/3518/R6-regression-build-lint.txt` | `R6_GO_BUILD_EXIT=0`；`R6_PC_BUILD_EXIT=0`；`R6_PC_ESLINT_UNDEF=0`；`R6_PC_ESLINT_EXIT=0`；`R6_MOBILE_ESLINT_UNDEF=0`；`R6_MOBILE_ESLINT_EXIT=0`；`R6_MOBILE_H5_BUILD_EXIT=0`；`R6_MOBILE_WEAPP_BUILD_EXIT=0`；`R6_WEAPP_RAW_HTML_COUNT=0`；`R6_EXISTING_GO_TESTS_EXIT=0`；`R6_EXISTING_MOBILE_TESTS_EXIT=0`；末行 `RESULT: PASS` | 编译/构建失败 → 对应 `*_EXIT` 非 0；未定义变量 → `*_ESLINT_UNDEF>0`；weapp 产物含原生 HTML 交互标签 → `R6_WEAPP_RAW_HTML_COUNT>0`；既有定向测试失败 → `R6_EXISTING_*_EXIT` 非 0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3518`，`dirty` 仅统计 tracked 产品文件，排除 `docs/evidence/3518` 与 `tmp`），`dirty=true` 无效。
- **自检与对账**：`verify_lib_finish 3518` 调用 `scripts/contract-tokens.sh --verify`；任一 MISS / VALUE_MISMATCH / PROVENANCE_MISSING / runner 自检 FAIL 输出 → 末行 `RESULT: FAIL`，G0 行失败。
- **语言/文案**：用户可见中文标签逐字断言——「第二证件审核未通过」「驳回原因：」「重新提交第二证件照」「第二证件照审核中」「第二证件已认证」；审核弹窗「最近核身/注册核身批次自拍照片与视频」「来源批次：」「自拍照片」「自拍视频」「无」「第二证件照」「历史第二证件类型：」；不出现「证件照正面」「证件照反面」；不出现类型选择控件/必选类型文案。
- **跨端范围**：后端 Go handler + PC 审核弹窗 + 移动端 H5/weapp 共享 `EditProfile`/`IdPhotoUploader`；所有移动端改动走 Taro/共享组件，不新增 weapp 不可渲染原生 HTML 交互控件（R6 探针）。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行、全量 `npm run smoke` 输出或 `FULL_SUITE_EXIT=` → pre-ready P20 判红；本单 Go 仅定向 `-run`，移动端仅新增/定向 page-smoke 文件，全量门禁由批次 gate 承担。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3518.sh r1` | `docs/evidence/3518/R1-face-review-second-doc.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_LATEST_FACE_BATCH=1` `R1_LATEST_SELFIE_PHOTO=1` `R1_LATEST_SELFIE_VIDEO=1` `R1_LATEST_SOURCE_TIME=1` `R1_NO_FACE_OMITTED=1` `R1_ID_PHOTOS_GROUPED=1` `R1_SNAPSHOT_PHOTO_KEY=1` `R1_SNAPSHOT_FACE_REFS=1` `R1_GO_TEST_EXIT=0` | 9 个 token 取上述值 | 不取最新 registration 或取当前 second_doc → `R1_LATEST_FACE_BATCH=0`；不返回素材 → `R1_LATEST_SELFIE_PHOTO=0`/`R1_LATEST_SELFIE_VIDEO=0`；无批次仍返回对象 → `R1_NO_FACE_OMITTED=0`；破坏 #3548 分组 → `R1_ID_PHOTOS_GROUPED=0`；快照缺 photo/refs → `R1_SNAPSHOT_PHOTO_KEY=0`/`R1_SNAPSHOT_FACE_REFS=0` | dev |
| R2 | `bash scripts/verify-3518.sh r2` | `docs/evidence/3518/R2-second-doc-resubmit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ME_STATUS_REJECTED=1` `R2_ME_REJECT_REASON=1` `R2_ME_STATUS_PENDING=1` `R2_ME_STATUS_APPROVED=1` `R2_ME_NO_OTHER_NONE=1` `R2_RESUBMIT_NEW_PENDING=1` `R2_OLD_REJECTED_KEPT=1` `R2_FACE_VERIFIED_UNCHANGED=1` `R2_ID_VERIFY_STATUS_UNCHANGED=1` `R2_HISTORY_TYPE_KEPT=1` `R2_GO_TEST_EXIT=0` | 11 个 token 取上述值 | 状态派生复用五态或 pending/approved 带原因 → 对应 token 0；不建新 pending/覆盖旧 rejected → `R2_RESUBMIT_NEW_PENDING=0`/`R2_OLD_REJECTED_KEPT=0`；改动 face_verified/五态 → `R2_FACE_VERIFIED_UNCHANGED=0`/`R2_ID_VERIFY_STATUS_UNCHANGED=0`；清历史类型 → `R2_HISTORY_TYPE_KEPT=0` | dev |
| R3 | `bash scripts/verify-3518.sh r3` | `docs/evidence/3518/R3-pc-modal-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；真实 render/DOM 断言 `R3_USER_NAME_SHOWN=1` `R3_SECOND_PHOTO_SHOWN=1` `R3_HISTORY_TYPE_SHOWN=1` `R3_HISTORY_TYPE_EMPTY_ABSENT=1` `R3_SOURCE_BATCH_SHOWN=1` `R3_SOURCE_TIME_SHOWN=1` `R3_SELFIE_PHOTO_SHOWN=1` `R3_SELFIE_PHOTO_PREVIEW=1` `R3_SELFIE_VIDEO_CONTROLS=1` `R3_NO_FACE_CAPTURE_NONE=1` `R3_NO_FRONT_BACK_LABELS=1` `R3_NO_TYPE_SELECT=1` `R3_RENDER_ERRORS=0` | 13 个 token 取上述值 | 缺姓名/来源/自拍照片/视频 → 对应 token 0；视频无 controls → `R3_SELFIE_VIDEO_CONTROLS=0`；无核身批次不显示「无」→ `R3_NO_FACE_CAPTURE_NONE=0`；出现 front/back → `R3_NO_FRONT_BACK_LABELS=0`；出现类型选择 → `R3_NO_TYPE_SELECT=0`；渲染抛错 → `R3_RENDER_ERRORS>0` | dev |
| R4 | `bash scripts/verify-3518.sh r4` | `docs/evidence/3518/R4-mobile-resubmit-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；真实 render/fireEvent DOM 断言 `R4_H5_REJECTED_PANEL=1` `R4_H5_REJECT_REASON=1` `R4_H5_RESUBMIT_CTA=1` `R4_H5_RESUBMIT_UPLOADS_OTHER=1` `R4_H5_PENDING_AFTER_SUBMIT=1` `R4_H5_FACE_VERIFIED_KEPT=1` `R4_H5_NO_FACE_NAV=1` `R4_WEAPP_RESUBMIT_CTA=1` `R4_WEAPP_CHOOSE_IMAGE=1` `R4_WEAPP_UPLOAD_OTHER=1` `R4_WEAPP_PENDING_AFTER_SUBMIT=1` `R4_WEAPP_NO_FACE_NAV=1` `R4_VITEST_EXIT=0` | 13 个 token 取上述值 | 缺驳回面板/原因/CTA → 对应 token 0；不触发选择或上传 → `R4_*_CHOOSE_IMAGE=0`/`R4_*_UPLOAD_OTHER=0`；跳 `/face-verify` → `R4_*_NO_FACE_NAV=0`；状态不转 pending → `R4_*_PENDING_AFTER_SUBMIT=0`；丢已认证绿卡 → `R4_H5_FACE_VERIFIED_KEPT=0` | dev |
| R5 | `bash scripts/verify-3518.sh r5` | `docs/evidence/3518/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_API_LATEST_FACE=1` `R5_API_USERS_ME_STATUS=1` `R5_UI_MODAL_SECOND_DOC=1` `R5_UI_RESUBMIT=1` `R5_CASES_RESUBMIT_MODAL=1` `R5_FEATURES=1` `R5_NO_TYPE_SELECTION=1` | 7 个 token 取上述值 | 删任一文档条款 → 对应 token 0；文档要求类型选择 → `R5_NO_TYPE_SELECTION=0`；缺字段名/来源/无则无 → 对应 token 0 | dev |
| R6 | `bash scripts/verify-3518.sh r6` | `docs/evidence/3518/R6-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_GO_BUILD_EXIT=0` `R6_PC_BUILD_EXIT=0` `R6_PC_ESLINT_UNDEF=0` `R6_PC_ESLINT_EXIT=0` `R6_MOBILE_ESLINT_UNDEF=0` `R6_MOBILE_ESLINT_EXIT=0` `R6_MOBILE_H5_BUILD_EXIT=0` `R6_MOBILE_WEAPP_BUILD_EXIT=0` `R6_WEAPP_RAW_HTML_COUNT=0`（DOM 探针） `R6_EXISTING_GO_TESTS_EXIT=0` `R6_EXISTING_MOBILE_TESTS_EXIT=0` | 11 个 token 取上述值 | 编译/构建失败 → 对应 `*_EXIT` 非 0；未定义变量 → `*_ESLINT_UNDEF>0`；weapp 含原生 HTML → `R6_WEAPP_RAW_HTML_COUNT>0`；既有定向测试失败 → `R6_EXISTING_*_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3518/R1-face-review-second-doc.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/R2-second-doc-resubmit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/R3-pc-modal-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/R4-mobile-resubmit-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/R6-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3518/pre-ready-3518.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `8ceb79046`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| 当前实现与 Owner 裁定 | Issue #3518 正文 + 评论 #3/#4；#3548/#3545 已合并 | `gh api` 读取评论；`git log --oneline` 确认 #3548/#3545 在 `origin/develop` |
| 审核队列与弹窗现状 | `backend/handlers/face_review.go:36-206,280-533`；`frontend-pc/src/components/FaceReviewModals.jsx:29-240`；`frontend-pc/src/pages/admin/face-review/index.jsx:145-205` | 源码阅读；确认 `latest_face_capture` 缺口、历史类型只读已有、#3548 分组已存在 |
| 第二证件状态与上传现状 | `backend/handlers/user_onboarding.go:98-282,340-440`；`backend/handlers/user_staff.go:1960-2005`；`backend/handlers/face_verify_status.go:13-106` | 源码阅读；确认 side=other 重提已建 pending/不动 face_verified、缺状态/原因字段与用户入口 |
| 移动端编辑资料/上传组件 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:20-170,380-400`；`frontend-mobile/src/components/IdPhotoUploader.jsx:63-340` | 源码阅读；确认无 replacement 触发方法、无第二证件状态 UI |
| 模型与测试夹具 | `backend/models/models.go:59-73`；`backend/handlers/testfixtures/db.go`；`scripts/check-test-fixtures.sh` | 源码阅读；新增测试必须 `SetupTestDB(t)`，`seed*/setup*` 命名 + `t.Cleanup`，禁止裸连接/DDL/TRUNCATE |
| 文档权威 | `docs/spec/api/api.md:800-835,5928-6005,6040-6055`；`docs/spec/ui/ui.md:880-935,1070-1090,1938-1950`；`docs/cases/id-photos.md:47-68,471-535`；`docs/spec/features.md:18` | 源码阅读；定位需增量更新的契约段落，确认 #3162 无类型选择不变 |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3548.sh`、`scripts/verify-3548.mjs`、`scripts/verify-3486.sh`、`scripts/go-test-guard.sh`、`scripts/contract-tokens.sh` | 源码阅读；新 runner 必须 source verify-lib、provenance 首行、finish 末行对账；重命令经 heavy-run |
| 端点权威 | `backend/main.go:381,383,804,819`；`bash scripts/api-endpoint-check.sh --extract` | 端点检查见下表；本单只改既有响应/使用既有上传端点，不新增路由 |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/face-review/queue` | `backend/main.go:381` | 修改响应：`second_doc` 条目新增 `latest_face_capture`；`id_photos` 分组保持 |
| `POST /api/admin/face-review/:batchId` | `backend/main.go:383` | 既有审核提交；`second_doc` 快照新增照片/素材引用；载荷/状态语义不变 |
| `GET /api/users/me` | `backend/main.go:804` | 响应新增 `id_photo_other_status` / `id_photo_other_reject_reason` |
| `POST /api/user/id-photo` | `backend/main.go:819` | 既有第二证件上传/重提端点；不改路径/参数，仅以测试锁定重提行为 |

**差异核对与损坏输入拒绝**

- 类型口径锁定：**不新增类型选择/不写 `id_photo_other_type`/不写 `second_doc_type` 快照**；历史 `id_photo_other_type` 只读展示，历史空值/旧 pending 批次兼容不报错。任何要求选择类型的实现即偏离 Owner Q1/Q2/Q5 → 判红。
- 队列未知/缺失字段：`latest_face_capture` 缺省或 `selfie_urls` 为空时前端显示「无」，不得报错/白屏；`record` 缺 `user_name`、`id_photo_other_type` 时安全降级。
- 状态边界：`id_photo_other_status` 的 none/pending/approved/rejected/unverified 与 `id_verify_status` 五态完全独立；`second_doc` pending/rejected 不得参与人脸五态或 `id_verify_reject_reason`；重提不得改 `face_verified`/`id_verify_status`/历史类型。
- 素材边界：只用 `media_assets.source_type='face_capture' AND source_id=batch_id`；排除 `second_doc` 与 `identity` 批次；仅返回经 `resolveSelfieURL` 的 URL，快照只存存储键，不存临时签名 URL；禁止把身份证号明文写入响应/快照/证据。
- 证据命令任一失败、token 缺失/取值不符、provenance 缺失/self-check FAIL 输出 → `RESULT: FAIL`；Go 零用例经 `go-test-guard.sh` 判红；Chromium/Node22/依赖缺失 → exit 2 基础设施错误，不得当 PASS。
- 开工先 `git fetch origin --prune` 并确认相关文件相对 `origin/develop` 未被他人同改；若已有同等修复 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 go/npm/make/全量 pre-ready、未创建 worktree；R1–R6 证据全部由 `/work` 在 heavy 结点生成。
- `scripts/verify-3518.sh` 的 r1/r2 为定向 Go handler 测试（`-run` 精确到本单新测试），r3 为 esbuild+Chromium 真实页面 DOM，r4 为 vitest 真实 render/fireEvent，r5 为文档静态 grep，r6 为定向 build/lint/既有回归；不跑全量 `go test ./...`、`npm run smoke` 或下一整个批次的门禁（全量由 Gate-Board #2450 承担）。
- 写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3518/plan.md --checklist` / `--lint-plan`；`bash -n scripts/verify-3518.sh`、`node --check scripts/verify-3518.mjs` 预检。
- esbuild/browser 依赖沿用 `frontend-pc/node_modules`（worktree 缺失按既有做法从主树软链）；Chromium 缺失返回 `CHROMIUM_NOT_FOUND` exit 2；移动端 Node 22 + `frontend-mobile/node_modules` 缺失 exit 2。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED core-doc-check`（已核对核心文档，冲突按 Owner 裁定锁 #3162，同步 docs 并在 `## Core Update` 登记）；`SKIP:CHECK_NOT_SELECTED core-update-audit`（四份文档逐项列现状/修改/原因）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R3/R4 真实渲染断言，无 weapp 原生 HTML 新控件并经 R6 探针）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（新增文案均为既有中文硬编码风格，无新机器名）；`SKIP:CHECK_NOT_SELECTED render-smoke-check`（R3/R4 提供真实渲染，weapp 构建探针在 R6）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移，仅读取现有表与新增派生字段）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（新增查询失败显式日志，不静默吞错；既有上传/审核错误路径不改）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（R3/R4 角色×状态沙盘：审核员=PC 通过弹窗；顾客=rejected 面板→重提→pending，均有可见控件与 render 断言）；`SKIP:CHECK_NOT_SELECTED reachability`（入口均为既有路由 `/face-review`、`/profile/edit`；无新分支不可达）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 维持 #3162：无第二证件类型选择；只读展示历史 `id_photo_other_type`；不写 `second_doc_type`/`id_photo_other_type`；不恢复介绍信 | Owner（2026-12-16 评论 #3/#4） | 已是 Owner 明确裁定；所有入口、payload、快照均不得要求或写入类型；历史空值/旧 pending 兼容 | 若需要恢复类型选择 → 另立 Issue 并由 Owner 改裁定，本单不得实现 |
| D-2 `latest_face_capture` 取数规则 | Architect（本单） | 取用户最近一条 `kind` 非 `second_doc` 且非 `identity`（含历史空/registration）批次按 `submitted_at DESC`；查其 `media_assets(face_capture)`；无批次则字段缺省；仅 `second_doc` 队列条目返回 | 若需包含 identity 或改字段名 → 回 Architect 修订计划后再实现 |
| D-3 审核弹窗展示范围 | Owner Q4=A + Architect | `second_doc` 通过弹窗：用户姓名 + 第二证件照 + 历史类型只读（有值）+ 最近核身照片/视频（来源批次+时间，照片放大、视频播放，无则「无」）；不新增第二证件视频上传、不改审核载荷/确认门 | 若要求驳回弹窗同样展示 → 另立或修订计划；本单只锁通过确认弹窗 |
| D-4 重提入口位置与交互 | Owner Q6.3 + Architect | 编辑资料第二证件区：rejected 状态显示原因 + 「重新提交第二证件照」CTA，复用 `IdPhotoUploader.chooseFile()` 上传 `side=other`；不新增独立页面/不跳人脸页/不改类型；后端既有 `POST /api/user/id-photo` 语义保持并新增测试锁定 | 若改为独立页面或改上传端点 → 回 Architect 更新计划 |
| D-5 第二证件状态字段口径 | Architect | `/users/me` 新增 `id_photo_other_status`（none/pending/approved/rejected/unverified）与 `id_photo_other_reject_reason`；与 `id_verify_status` 五态严格独立；旧客户端忽略新增字段 | 若要求复用五态字段 → 违反 #3314/#3486，不得实施 |
| D-6 快照留痕字段 | Architect | `second_doc` 审核快照新增 `second_doc_photo`、`latest_face_capture_batch_id`、`latest_face_capture_media_keys`（仅 storage key，不存签名 URL）；不写 `second_doc_type` | 若要求额外历史类型快照 → 与 #3162 冲突，另立 Issue |
| D-7 全量 gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向测试与构建，不跑全量套件 | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-8 UI 证据形态 | Architect | R3 用 esbuild+Chromium 真实页面 DOM；R4 用 vitest `render`/`fireEvent` 真实 DOM；不降级为 grep/构建通过；Chromium/依赖缺失 exit 2 | 不能渲染的 UI 行不得写 PASS；需回 Architect 拆分或补环境 |
| D-9 selector 未知标签/模块上限 | Architect | `status:accepted`/`needMore`/`size:M` 为流程/规模标签，非任务特征；实际标签 `code:go`/`code:js`/`frontend-ux`/`doc`；已选 5 个模块（baseline 3 + api-path-check + contract-check），其余按内联最小步骤登记 | 不阻塞；若后续改标签按 selector 重选 |
| D-10 语义权威 | Architect | **target_semantics**：Owner 2026-12-16 裁定（无类型、Q4=A 弹窗素材展示、Q6.3 驳回重提）；**historical_baseline**：旧版仅显示 `id_photo_other_verified` / 无最近核身素材，仅作为负例/对照，不作为兼容保留行为 | 任何行混用口径时以 target_semantics 为准，需在计划变更说明 |

## Out of Scope

- 第二证件类型选择/枚举/介绍信恢复（Owner Q1/Q2 明确维持 #3162）；历史 `id_photo_other_type` 仅只读展示、不写库、不清空（删除 `side=other` 的历史字段清理行为不在本单改动，另参照既有 #3517/#3162 口径）。
- Checkout 担保人「担保合同」上传（复用 `IdPhotoUploader side="other"`，Q6.2 明确不讨论、不改）。
- 新增第二证件视频上传/采集（Q4=A 明确不新增；视频来源仅最近核身/注册核身批次）。
- 修改 `id_verify_status`/`id_verify_reject_reason` 五态派生、`face_verified` 判定、#3314/#3545/#3486/#3298/#3548 既有语义与通知文案。
- 修改审核 approve/reject 载荷契约、姓名确认门/5 项实名门、`second_doc` 审核失败重试/通知点击路由（#3545 已处理文案；通知入口改造不在 Q6.3 范围）。
- 数据库 schema/迁移/模型变更、历史数据回填（无新表/列；`latest_face_capture`、状态字段、快照为运行时/现有 JSONB 派生）。
- 全量 `go test ./...`、全量前端套件、预生产部署/回评（由 Gate-Board #2450 与验收流程承担）。
- 历史审批快照回填/历史资料批量修复。

## Dependencies

- none（无前置 Issue；不拆分：后端队列/状态字段、PC 弹窗展示与移动端重提入口围绕同一「第二证件审核体验」合同，拆开会造成字段/展示中间态）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go handler 测试（R1/R2）、真实 DOM 证据（R3/R4）、文档静态断言（R5）与定向构建/lint/回归（R6）；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: M
- Basis: 后端 3 个 handler/派生文件（face_review.go、face_verify_status.go、user_staff.go）+ 1 个新 Go 测试；PC 1 个弹窗组件；移动端 2 个共享组件/页面 + 1 个新 page-smoke 测试；2 个证据脚本（bash runner + esbuild/Chromium harness）；4 份文档；6 条合同行；无 DB 迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_review.go`
- `backend/handlers/face_verify_status.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/second_doc_3518_test.go`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx`
- `scripts/verify-3518.sh`
- `scripts/verify-3518.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`
- `docs/spec/features.md`

证据与簿记：

- `docs/evidence/3518/plan.md`
- `docs/evidence/3518/R1-face-review-second-doc.txt`
- `docs/evidence/3518/R2-second-doc-resubmit.txt`
- `docs/evidence/3518/R3-pc-modal-ui.txt`
- `docs/evidence/3518/R4-mobile-resubmit-ui.txt`
- `docs/evidence/3518/R5-docs.txt`
- `docs/evidence/3518/R6-regression-build-lint.txt`
- `docs/evidence/3518/evidence.json`
- `docs/evidence/3518/pre-ready-3518.json`

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `backend/handlers/second_doc_3518_test.go` 的定向 Go handler 测试（`testfixtures.SetupTestDB`，不依赖预生产/真实业务数据）；R3 为 esbuild 打包真实 PC 页面/弹窗 + headless Chromium DOM；R4 为 vitest 真实 render/fireEvent；R5 为文档静态 grep；R6 为定向 build/lint/既有回归。不需要 session/`.rpt`/`.dat` 回放，不依赖真机或外部服务；执行者与审计员共用同一仓库/fixture；产物均为文本（每个 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘可能 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5 r6; do bash scripts/verify-3518.sh $r; done; done`。
- heavy 命令（Go test/build、esbuild+Chromium、vitest、ESLint、Vite/Taro build）经 `heavy-run.sh --scope host`（host 锁只覆盖单条命令）；fixture 为临时测试库 + 内联 fetch stub，不触碰任何开发/预生产数据库。

*Model: DeepSeek V4.1 Flash 1214*

