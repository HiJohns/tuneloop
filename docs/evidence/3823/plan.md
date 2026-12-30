## Accepted Plan (Rev 1)

Issue: #3823 — [Bug][H5/weapp] 第二证件上传/重传交互：类型选择时序、删除后类型丢失、驳回后旧缩略图残留
Checks-Index: v1
Tags: bug, code:go, code:js, frontend-ux, doc, size:M

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug,size:M" --files "frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,backend/handlers/user_onboarding.go,backend/handlers/face_review.go,backend/handlers/user_staff.go,backend/handlers/second_doc_3518_test.go,backend/handlers/id_photo_delete_3561_test.go,frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx,frontend-mobile/scripts/page-smoke/second-doc-resubmit-3518.test.jsx,scripts/verify-3823.sh,docs/evidence/3823/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` 为流程/规模标签，非任务特征（登记于 Decision Lock D-8）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`core-doc-check` / `core-update-audit` 已在下方「核心文档一致性」与 `## Core Update` 内联核对（文档语义同步更新）；`ux-walkthrough` 由 R2/R3 真实 `render(`/`fireEvent` DOM 覆盖顾客 H5/weapp 编辑资料角色×状态（无类型先选图、删除后类型保留、驳回旧图失效）；`frontend-ui-interaction-check` 由 R2/R3 真实 DOM + R5 weapp 原生 HTML 探针覆盖；`i18n-scan` 不新增机器名/外部 URL/新 locale，新增文案均为中文源串；`silent-error-check` 前端上传失败仍走既有显式中文提示与上传态记录，不吞错；`enum-validation` 复用 `student/teacher/work/other` 既有枚举，不新增取值；其余 dropped 模块与本单无关。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`；未运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree；行级执行、构建与真实 DOM 证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性**：`[Core Update Required]` —— Owner 2026-12-30 验收反馈明确改变编辑资料第二证件交互与删除后类型语义，与 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/id-photos.md` 的 #3561/#3562 现行口径冲突；按 `## Core Update` 同批更新并标注 #3823 取代对应条目。注册页（H5 Register / weapp ProfileComplete）保持 #3562 既有流程不变。

## 0. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 证据位置 | 判定 |
|---|---|---|---|
| F1 | 编辑资料页对第二证件上传设置 `beforeUpload={gateSecondDoc}`，`gateSecondDoc` 在身份证正反面已齐后仍检查 `!secondDocType` 并返回「请先选择第二证件类型」；`IdPhotoUploader.handleSelect` 在 `defer=false` 时先调用 `beforeUpload`，返回文案即中止选择，迫使用户先选类型再重选图片 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:376-389,509-515`；`frontend-mobile/src/components/IdPhotoUploader.jsx:195-219` | 问题 1 根因：图片选择与类型选择被上传前门禁强耦合 |
| F2 | `DELETE /api/user/id-photo?side=other` 与 `DELETE /api/admin/user-management/:id/id-photo?side=other` 在同一事务内写 `id_photo_other_type = nil`；删除成功后前端 `refreshIdVerifyState` 用 `GET /api/users/me` 的 `id_photo_other_type || ''` 覆盖本地 `secondDocType`，导致删除后/重进页面类型丢失 | `backend/handlers/user_onboarding.go:395-407,665-689`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:178-205,509-515` | 问题 2 根因：删除清空用户主动选择的类型并被刷新回写清空 |
| F3 | 前端第二证件删除的 `onChange` 只 `setIdPhotoOther('')` 与 `setIdPhotoOtherVerified(false)`，未改 `secondDocType`；但 `refreshIdVerifyState` 紧随其后从服务端空类型覆盖清空；重新选图又命中 F1 的 `beforeUpload` 提示 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:213-219,515` | 问题 2 体验链路：删除→刷新清空类型→再选图被类型门禁打断 |
| F4 | `POST /api/user/id-photo` `side=other` 强制要求合法 `second_doc_type`（缺失/非法 40002，零副作用），上传即写 `id_photo_other_type`、重置 `id_photo_other_verified=false`、幂等创建 pending `second_doc` 批次；该后端契约在本单保留，前端改为在类型就绪后再发起上传 | `backend/handlers/user_onboarding.go:129-147,258-287`；`backend/handlers/second_doc_type_3562_test.go:71-140` | 实现约束：不能把无类型上传发给后端；先选图必须本地保留预览，类型选择/保存时再上传 |
| F5 | `IdPhotoUploader` 已有 `defer`（注册页延迟上传）与 `pendingFile`/`hasFile()`/`uploadPending()` 能力；`uploadPending` 仅 `setPendingFile(null)` 不更新 `url` 也不调用 `onChange`，且 `handleRemove` 不区分本地待上传预览与已上传照片 | `frontend-mobile/src/components/IdPhotoUploader.jsx:64-90,195-280,290-345` | 实现基础：需为编辑资料新增受控的「选择即预览、类型就绪后自动上传」路径，并避免本地待上传删除误发 DELETE |
| F6 | `POST /api/admin/face-review/:batchId` 驳回 `kind=second_doc` 只更新批次 `status=rejected` 与 `reject_reason`，不清空 `users.id_photo_other` / `id_photo_other_type`；`GET /api/users/me` 的 `id_photo_other_status=rejected` 依赖照片非空派生（`deriveSecondDocStatusAndReason` 先判 `id_photo_other` 为空→`none`），因此后端保留旧照片作为驳回状态与审核历史依据 | `backend/handlers/face_review.go:562-570`；`backend/handlers/face_verify_status.go:160-183`；`backend/handlers/second_doc_3518_test.go:285-394` | 问题 3 根因：驳回后旧 URL 仍作为 `initialUrl` 渲染缩略图；修复放前端展示层（隐藏旧缩略图 + 明确失效提示 + 保留拒绝面板/重提 CTA），避免破坏 `rejected` 状态派生 |
| F7 | 编辑资料页 `idPhotoOtherStatus === 'rejected'` 时已渲染「第二证件审核未通过」+ 驳回原因 + 「仅需重新提交第二证件照，无需重新进行人脸识别」+ `second-doc-resubmit` CTA，但同一区域仍把 `idPhotoOther` 传给上传组件显示旧缩略图 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:509-533` | 问题 3 体验根因：旧缩略图与失效提示并存，误导用户以为仍是有效提交 |
| F8 | 既有测试锁定旧行为：`id_photo_delete_3561_test.go:549-551` 与 `user_id_photos_test.go:322` 断言删除后 `id_photo_other_type == nil`；`second-doc-type-3562.test.jsx:191-207` 断言编辑资料无类型选图触发 alert「请先选择第二证件类型」；`second-doc-resubmit-3518.test.jsx` 与 #3517/#3562/#3604 其余审核/通知语义须保持 | 上述测试文件；`docs/evidence/3561/plan.md:54,123`；`docs/evidence/3562/plan.md:69,137-146` | 语义变更：需同批翻转旧断言并补红绿负例 |
| F9 | 本单只改既有端点语义/前端交互，不新增路由：`DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`POST /api/user/id-photo`、`GET /api/users/me`、`PUT /api/users/me`、`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/queue`；均为已注册端点 | `backend/main.go` route registry；`scripts/api-endpoint-check.sh --extract`；端点表见 Input Truth | 无 API 路由/模型/迁移变更；仅删除响应后的 DB 列保留语义与前端交互调整 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 1. 先选图片再选类型被打断：上传图片与选择第二证件类型解耦，允许先选图、提交前校验必须已选类型，不丢失已选图片/强制重选 | D2 为 `IdPhotoUploader` 新增 `holdUpload` 延迟上传模式：无类型时选图只本地预览并存 `pendingFile`（不 alert、不发请求、不丢失图片）；类型选择后 `holdUpload` 归 false 自动上传并携带 `second_doc_type`；D3 编辑资料 `beforeUpload` 只保留身份证正反面前置（去掉类型拦截），保存门禁仍阻断「已选图/已有图但未选类型」且保留图片预览；R2/R3 真实渲染验证 H5 与 weapp |
| 2. 删除后类型状态异常：删除/重选/重进页面时用户主动选择的类型保持有效，仅在用户主动更改或明确重置时清空 | D1 后端用户删除与管理员删除 `side=other` 均不再清空 `id_photo_other_type`（仍清空照片、重置 `verified=false`、清介绍信历史列、拒绝 pending `second_doc`）；D3 前端删除后刷新保留服务端类型、局部 `secondDocType` 不被图片删除清空，重选图片无需再次选类型；`PUT /api/users/me` 在前端有类型即携带 `id_photo_other_type`，无照片时用户主动切换类型也可持久化；R1 后端 + R2/R3 前端验证 |
| 3. 驳回后旧缩略图残留：驳回/重新提交场景清理旧缩略图或明确显示已失效状态，引导重新上传 | 后端保持审核驳回时保留旧照片/类型以维持 `id_photo_other_status=rejected` 与驳回原因（D1 不改为清证书）；D3 前端在 `id_photo_other_status === 'rejected'` 时不把旧 `idPhotoOther` 作为 `initialUrl` 渲染（`key` 随状态切换强制清除挂载残留），显示「原证件照已失效，请重新上传」失效提示、占位标签「重新上传第二证件」与既有驳回原因/CTA；重提上传成功后新缩略图在 pending 状态展示；R2/R3 真实渲染验证 |
| 4. H5 与 weapp 行为一致，保留既有 #3517/#3562/#3604 审核/通知语义及 page-smoke 覆盖 | D2/D3 修改共享 `EditProfile.jsx` 与 `IdPhotoUploader.jsx`（H5/weapp 同一逻辑），R2 H5 与 R3 weapp 分别真实渲染/交互验证独立证据；R5 定向回归运行既有移动端 #3517/#3561/#3562/#3531/#3160 page-smoke 与 Go #3517/#3518/#3561/#3562/#3604 定向测试；不改注册页 #3562 流程与审核通知语义 |

## 变更设计（实现前锁定）

### D1 后端删除保留用户所选第二证件类型（用户删除 + 管理员删除）

- `backend/handlers/user_onboarding.go`：
  - `DeleteIdPhoto`：`side == "other"` 时 `updates` 仅保留 `id_photo_other = ""`、`id_photo_other_verified = false`、`intro_letter_url = nil`；**移除** `updates["id_photo_other_type"] = nil`（`#3823` 注释：用户主动选择的类型在删除照片后保持有效，重选/重进页面仍预填；仅在用户通过 Picker 主动修改时由 `PUT /api/users/me` 更新）。同一事务内仍拒绝 pending `second_doc` 批次（reason 保持 `second document deleted`），`face_verified` 不变，物理文件删除与 `notifySecondDocInvalidated` 语义不变。
  - `AdminDeleteIdPhoto`：同一 `side == "other"` 分支同样移除 `id_photo_other_type = nil`，其余清空/重置/撤回/通知语义与用户删除保持一致（same-class path 对称）；管理员仍不恢复类型编辑能力。
- `backend/handlers/user_staff.go::UpdateCurrentUser`：不改后端校验结构（已支持无照片时合法类型更新、已有照片清空类型 40002、已认证改类型 40903）；由 D3 前端在 `secondDocType` 非空时始终提交 `id_photo_other_type`，使无照片时用户主动切换类型也可持久化。
- `backend/handlers/face_review.go`：`kind=second_doc` 驳回保持现状（不删除照片/类型/不发起文件清理），继续作为 `rejected` 状态与快照历史来源；D3 前端负责旧缩略图失效展示。新增测试锁定驳回后 `id_photo_other` 与 `id_photo_other_type` 仍保留、`GET /api/users/me` 仍派生 `id_photo_other_status=rejected` 与原因。
- 负例要求：删除 `side=other` 后 `id_photo_other_type` 必须保持原值（旧实现清空 → 新测试判红）；删除失败/在租拦截仍零副作用（既有 #3561 测试保持）。

### D2 `IdPhotoUploader` 支持类型就绪前暂存本地预览（`holdUpload`）

- 新增可选 prop `holdUpload = false`（默认 false，不影响 Checkout 等既有调用）；语义：`holdUpload=true` 时选图走本地待上传预览（`pendingFile` + 本地/临时路径预览 + `onSelect` 通知），不发网络请求、不调用 `beforeUpload` 返回类型错误；当父组件把 `holdUpload` 置为 false 且存在 `pendingFile` 时自动以上传路径发送（携带最新 `extraFields`）。
- 实现要点（`frontend-mobile/src/components/IdPhotoUploader.jsx`）：
  - `handleSelect`：保留 `beforeUpload` 硬前置检查（仍用于身份证正反面缺失拦截）；`if (defer || holdUpload)` 进入既有的 `pendingFile`/预览分支（对 `holdUpload` 同样支持 `hasFile()` 返回 true），否则走既有即时上传 `uploadToServer`；走即时上传前清空任何陈旧 `pendingFile`，避免重复状态。
  - 抽出发送受控上传的函数（供 `useImperativeHandle.uploadPending` 与自动 effect 共用）：保留 `readUploadJson`/失败显式中文提示/`reportUploadState('uploading'|'done'|'failed')`/幂等防重入（in-flight promise 或 ref 守卫，重复调用返回同一结果而非并发重复请求）；成功时 `setPendingFile(null)`，若 `json.data?.url` 存在则 `setUrl(url)` 并调用 `onChange(url)`（现有 defer 调用方未传 `onChange`，行为兼容），返回 `url || side`；失败保留 `pendingFile` 与失败态并返回 `null`（不自动无限重试）。
  - 自动上传 `useEffect`：当 `!defer && !holdUpload && pendingFile` 时调用上传函数；依赖仅为 `[defer, holdUpload, pendingFile]`（最新 `extraFields` 通过 ref 读取，避免对象重建触发重复上传）；失败后依赖未变不循环；用户重选新图替换 `pendingFile` 或切换类型使 `holdUpload` 变化时可重试。
  - `handleRemove`：当 `(defer || holdUpload) && pendingFile` 时表示仅本地待上传预览——点击 ✕ 仅清空本地待上传预览（`setPendingFile(null)`、`setUrl(initialUrl || '')`、调用 `onClear?.()`、`reportUploadState('done')`），**不得**发 `DELETE /api/user/id-photo` 或影响服务端已存照片；已上传 URL 的删除路径保持既有确认/接口/失败保留语义（#3160/#3561 不变）。
  - `hasFile()` 保持 `!!(pendingFile || url)`；`initialUrl` 同步 effect 在 `uploading || pendingFile` 时仍不覆盖预览，避免上传中回退旧图。

### D3 编辑资料页（H5 + weapp 共用，`EditProfile.jsx`）

- 类型与上传解耦：
  - `beforeUpload` 使用的 `gateSecondDoc` 改为仅检查 `idPhotoFront`/`idPhotoBack`（任一为空 → 返回既有「请先上传身份证正反面，再上传第二证件」，仍零请求），**移除** `!secondDocType` 的 `beforeUpload` 拦截，选图不再弹「请先选择第二证件类型」也不再丢失所选图片。
  - 第二证件 `IdPhotoUploader` 增加 `holdUpload={!secondDocType}`，保留 `extraFields={{ second_doc_type: secondDocType }}` 与 `onChange`（成功上传后 `setIdPhotoOther(url)`、`setIdPhotoOtherVerified(false)`、`markPhotoSaved()`、`refreshIdVerifyState()`）；`localFile` 预览由组件内部 `pendingFile` 维护。
  - 保存门禁保持：`hasOtherPhoto = Boolean(idPhotoOther || idPhotoOtherRef.current?.hasFile())`；若已选本地新图/已有第二证件照且 `secondDocType` 为空 → toast「请先选择第二证件类型」、零 `PUT /api/users/me`，且已选图片预览保留；上传中/失败门禁沿用既有 store 逻辑；上传成功后既有驳回/待审/已认证状态刷新与绿卡保持不变。
  - `PUT /api/users/me` body：`...(secondDocType ? { id_photo_other_type: secondDocType } : {})`（无照片时用户主动切换类型也可保存；已有照片清空类型仍被保存门禁拦截，后端 40002/40903 语义不变）；`id_photo_other` 字段保持既有发送方式。
- 删除后类型保持：
  - 第二证件 `onChange('')` 只清 `idPhotoOther`/`idPhotoOtherVerified`，不调用 `setSecondDocType('')`；`refreshIdVerifyState` 仍以服务端 `GET /api/users/me` 为准，但后端 D1 保留 `id_photo_other_type`，因此删除后/重进页面 Picker 保持用户原选择；仅在用户操作 Picker 改变值时 `secondDocType` 才变化，并在保存时写入后端。
- 驳回后旧缩略图隐藏与失效提示：
  - 派生 `const otherRejected = idPhotoOtherStatus === 'rejected'`；第二证件上传组件传入 `initialUrl={otherRejected ? '' : idPhotoOther}`、`key={otherRejected ? 'second-doc-rejected' : 'second-doc-active'}`、`label={otherRejected ? '重新上传第二证件' : undefined}`：驳回时旧 `id_photo_other` 不渲染为缩略图；`key` 切换确保页面已挂载期间从 pending 转 rejected 或 `useDidShow` 刷新后也会重挂清除旧预览。
  - 既有驳回面板保留「第二证件审核未通过」+ 驳回原因 + 说明 + `second-doc-resubmit` CTA，并追加可见文案 `data-testid="second-doc-rejected-expired"`：「原证件照已失效，请重新上传」；空位上传统一标签「重新上传第二证件」+「点击上传」，引导用户重选；重新提交点击 CTA 走同一 `chooseFile()`，`beforeUpload` 仅校验身份证正反面，类型已保留时直接上传 `side=other`（带 `second_doc_type`），上传成功后服务端返回 pending、新 URL 经 active key 正常展示新缩略图；不重做人脸、不跳 `/face-verify`、不影响 `face_verified` 与五态（保留 #3518/#3562/#3604 语义）。
- 不改变注册页（H5 `Register.jsx` / weapp `ProfileComplete.jsx`）的既有 `defer` 与类型门禁逻辑；不改变 PC 审核页/接口。

### D4 文档口径同步（Core Update）

见 `## Core Update`：更新 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/spec/features.md` 中与 #3823 冲突的删除清类型、上传前类型门禁、驳回旧缩略图展示条目；保留 #3562 类型必选/枚举/审核展示/#3517/#3561/#3604 语义与注册页流程，补记 #3823 取代关系与边界。

### D5 测试与证据 runner

- 新增 `backend/handlers/second_doc_interaction_3823_test.go`（`setupIdPhotoTestDB` + `idPhotoRouter` / `faceReviewRouter` 既有夹具，命名 `seed*`/`setup*` 或测试内局部 helper，`t.Cleanup` 由 testfixtures 管理；禁止裸连接/DDL/TRUNCATE）：
  - `TestSecondDocInteraction3823`（R1）：用户删除 `side=other` 前有 `id_photo_other`/类型 `student`/`verified=true`/历史介绍信与 pending `second_doc` 批次 → `DELETE /api/user/id-photo?side=other` 200；断言照片清空、`id_photo_other_type=="student"` 保留、`id_photo_other_verified=false`、`intro_letter_url==nil`、pending 批次 rejected；`GET /api/users/me` 返回 `id_photo_other==""`、`id_photo_other_type=="student"`、`id_photo_other_status=="none"`；随后携保留类型 `POST /api/user/id-photo` `side=other&second_doc_type=student` → 200、pending=1、类型保留；管理员 `DELETE /api/admin/user-management/:id/id-photo?side=other` 路径同样保留类型 teacher 且清照片/重置认证/拒 pending；`second_doc` 审核驳回后用户 `id_photo_other` 与 `id_photo_other_type` 保留、`GET /api/users/me` 派生 `id_photo_other_status=="rejected"` 与驳回原因、快照仍记录 `second_doc_type`。输出 token `B3823_USER_DELETE_TYPE_KEPT=1` `B3823_USER_DELETE_PHOTO_CLEARED=1` `B3823_USER_DELETE_VERIFIED_RESET=1` `B3823_USER_DELETE_PENDING_REJECTED=1` `B3823_USER_ME_TYPE_KEPT=1` `B3823_REUPLOAD_WITH_RETAINED_TYPE=1` `B3823_ADMIN_DELETE_TYPE_KEPT=1` `B3823_ADMIN_DELETE_PHOTO_CLEARED=1` `B3823_REJECT_KEEPS_TYPE=1` `B3823_REJECT_STATUS_REJECTED=1`。
  - 翻转既有断言：`backend/handlers/id_photo_delete_3561_test.go` 的 `secondCleared` 改为同时断言 `loaded.IdPhotoOtherType != nil && *loaded.IdPhotoOtherType == "student"`（照片清空/verified false/intro nil/pending rejected/status none/face_verified 不变保持；继续输出既有 `R2_SECOND_DOC_CLEARED=1` 等 token 避免破坏 #3561 runner 合同）；`backend/handlers/user_id_photos_test.go::TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch` 的 `assert.Nil(t, user.IdPhotoOtherType)` 改为断言类型仍为 `student`（其余断言保留）。
- 新增 `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`（vitest 真实 `render(`/`fireEvent` DOM，复用 `vi.mock('../../src/platform')` H5/weapp 切换模式与既有 `page-smoke` 风格；两组独立 describe 供 runner 按平台筛选）：
  - `R2-H5` 用例：fixture `GET /api/users/me` front/back 已传、other 空、type 为空；file input 选图 → 无 alert、预览图出现、零 `POST /api/user/id-photo`；点击「保存」→ toast「请先选择第二证件类型」、零 `PUT /api/users/me`、预览仍在；选择 `student` → 自动 POST `side=other` 且 `second_doc_type=="student"`、请求仅 1 次；删除场景 fixture type `student` + other 照片 pending：点击 ✕ 确认删除 → DELETE 后刷新返回 type `student` + other 空 → Picker 仍为 `student`、再选图直接上传带 `second_doc_type=="student"` 且无 alert；驳回场景 fixture type `student`、other 旧 URL、`id_photo_other_status='rejected'`、reason 非空：断言不出现旧缩略图 `img`、驳回面板 + 原因 + `second-doc-rejected-expired`「原证件照已失效，请重新上传」+ CTA 可见，点击 CTA 选新图 → 上传 `side=other` 成功后刷新 pending 且新 URL 缩略图显示。输出 `H5_3823_SELECT_BEFORE_TYPE=1` `H5_3823_SAVE_NO_TYPE_BLOCKED=1` `H5_3823_TYPE_THEN_UPLOAD=1` `H5_3823_DELETE_KEEPS_TYPE=1` `H5_3823_RESELECT_AFTER_DELETE=1` `H5_3823_REJECTED_THUMB_HIDDEN=1` `H5_3823_REJECTED_HINT_AND_CTA=1` `H5_3823_RESUBMIT_NEW_PHOTO=1`。
  - `R3-WEAPP` 用例：weapp 平台 mock（`Taro.chooseImage`/`Taro.uploadFile`/`Taro.request`）覆盖与 H5 对等的三类场景（先选图无 alert/无请求且预览保留、保存无类型阻断、选类型后上传含 `second_doc_type`；删除后刷新保留类型重选直接上传；驳回旧缩略图不显示 + 失效提示/CTA + 重提新图 pending），输出 `WEAPP_3823_SELECT_BEFORE_TYPE=1` `WEAPP_3823_SAVE_NO_TYPE_BLOCKED=1` `WEAPP_3823_TYPE_THEN_UPLOAD=1` `WEAPP_3823_DELETE_KEEPS_TYPE=1` `WEAPP_3823_RESELECT_AFTER_DELETE=1` `WEAPP_3823_REJECTED_THUMB_HIDDEN=1` `WEAPP_3823_REJECTED_HINT_AND_CTA=1` `WEAPP_3823_RESUBMIT_NEW_PHOTO=1`。
  - 更新 `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx` 编辑资料 case 3：旧「选图无类型 → alert「请先选择第二证件类型」且零请求」改为「选图无类型 → 无 alert、本地预览保留、零上传请求（保持 `R3_EDIT_NO_TYPE_UPLOAD_BLOCKED=1` 语义为未选类型不发上传）；选择 `student` 后发出带 `second_doc_type` 上传；保存无类型仍被阻断」；该文件其余 Register/ProfileComplete 与既有 token 保持不变以兼容既有 runner。
- 新增 `scripts/verify-3823.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3823`，末行 `verify_lib_finish 3823`；支持 `r1..r5`；产物只写 `docs/evidence/3823/R*.txt`；Go 测试经 `go-test-guard.sh` 且 `-run '^TestSecondDocInteraction3823$'` 定向；重命令经 `heavy-run.sh --scope host`；Node22/vitest 指定测试文件并按 `-t 'R2-H5'` / `-t 'R3-WEAPP'` 分别采集，H5 产物不含 WEAPP token、WEAPP 产物不含 H5 token；r4 文档静态断言；r5 运行 `cd backend && go build ./...`、移动端改动文件 ESLint `no-undef=0`、`build:h5`、`build:weapp` + weapp wxml 原生 HTML 探针（命中数必须 0）、既有移动端定向 page-smoke 与既有 Go 定向测试集合（不跑全量套件）。
- 证据合同 token 唯一来源为本书 `### Evidence Contract`；实现/runner 写好后先 `bash scripts/contract-tokens.sh --plan docs/evidence/3823/plan.md --checklist` 核对，再执行 `bash scripts/verify-3823.sh r1`..`r5` 生成 artifact；`/work` 在 fix commit 后生成 `docs/evidence/3823/evidence.json`（schema v1，`dirty=false`，`checks_applied` 含 baseline + 本单所选模块）与持久 gate 报告 `docs/evidence/3823/pre-ready-3823.json`。

## Core Update

[Core Update Required] —— #3823 改变编辑资料页第二证件交互与删除后类型语义；以下核心/用例文档同步翻转 #3561/#3562 对应现行条目，保留枚举/审核/通知/注册页语义。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | #3561 段落写 `side=other` 删除清空 `id_photo_other_type`；#2311 注记同样写删除清空类型；未说明编辑资料先选图后补类型与驳回旧图前端失效展示 | 更新 `DELETE /api/user/id-photo` 与 `DELETE /api/admin/user-management/:id/id-photo` 的 `side=other` 条目为「清空 `id_photo_other`、`id_photo_other_verified=false`、`intro_letter_url`，拒绝 pending `second_doc`，**保留 `id_photo_other_type`**（#3823）；`PUT /api/users/me` 无照片时允许合法类型更新；`POST /api/user/id-photo` `side=other` 仍强制合法 `second_doc_type`；`POST /api/admin/face-review/:batchId` `second_doc` 驳回保留用户照片/类型以派生 rejected 状态与快照，删旧缩略图由移动端展示层处理」，并在相关条目标注 `#3823` 取代旧删除清类型口径 | API 契约唯一权威，删除/重传/驳回语义前后端与文档一致 |
| `docs/spec/ui/ui.md` | §2.25 第二证件区写 `beforeUpload` 先判类型、无类型提示且不发请求；保存门禁只描述 `idPhotoOther && secondDocType` 携带类型；驳回区未说明旧缩略图隐藏 | §2.25 更新：编辑资料页允许先选图（本地预览、不弹类型提示、不发上传）→ 选类型后自动上传或保存前校验类型；`beforeUpload` 仅拦截身份证正反面前置；删除第二证件后 Picker 保留用户所选类型（不因删除/刷新清空），重选直接上传；驳回态隐藏旧缩略图并显示「原证件照已失效，请重新上传」+ CTA，重提后显示新缩略图；重新提交/审核通知/人脸 CTA/删除分档等 #3517/#3518/#3561/#3562/#3604 语义保持；新增 `data-testid="second-doc-rejected-expired"` 约定；保存 body 在 `secondDocType` 非空时携带 `id_photo_other_type` | UI 契约与真实交互一致，防止旧门禁/旧缩略图回归 |
| `docs/cases/id-photos.md` | seq 4 编辑资料 rule 写上传/重提 `beforeUpload` 同类型必选；上传规则写三入口必选后再上传/保存；删除步骤写清空 `id_photo_other_type`；第二证件类型章节写「删除清空」与无照片行为；驳回重提写旧图仍展示 | 更新编辑资料 controls/displays/rule：允许先选图并保留本地预览，选择类型后上传/保存前校验类型；删除第二证件保留 `id_photo_other_type`，重选与重进页面 Picker 保持原类型；驳回态旧缩略图不展示（失效提示+重提 CTA），重提成功新图转 pending；更新删除步骤 #3823 说明与「无照片/有类型」状态表；注册页 H5 Register / weapp ProfileComplete 仍保持 #3562 选择类型门禁；保留 #3517/#3518/#3561/#3562/#3604 审核/通知/删除断言 | 用例文档覆盖 Owner 验收三条路径与 H5/weapp 一致口径 |
| `docs/spec/features.md` | 第二证件类型选择恢复段写「无类型不可提交/上传/保存」，未区分编辑资料先选图；未写删除保留类型与驳回旧缩略图失效；#3518 段写重提前同一门禁 | 更新为「编辑资料允许先选图后选类型，提交/保存前类型必选；注册页维持既有提交/选择前类型校验；删除第二证件保留用户所选类型；驳回后旧缩略图隐藏并显示失效提示，重提需选类型/携类型上传；审核快照/独立复审/通知与五态语义不变；介绍信仍退役」，标注 `#3823` | 核心功能摘要避免与 UI/API/用例冲突 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 先选第二证件图片被打断并提示「请先选择第二证件类型」 | 编辑资料无类型时点击第二证件上传槽选图 | `beforeUpload` 同时拦截前端类型，选图阶段被拒绝且丢图 | 旧 page-smoke 反而断言选图无类型 alert 且零上传，未覆盖先选图后补类型成功路径 | 注册页 defer 的 `beforeUpload` 保留既有口径（Out of Scope）；Checkout uploadPath 槽无第二证件类型 | 共享组件 `IdPhotoUploader` 新增 holdUpload 延迟上传 + `EditProfile` 去掉 type beforeUpload | R2/R3 新测试先选图无 alert/预览保留/零上传，旧版断言失败；选类型后上传带 `second_doc_type` | 保存门禁与上传门禁职责分离：选择阶段只做后端硬前置，类型在提交/上传前校验 |
| 删除第二证件后类型选择被清空，重新选图又要求选类型 | 删除第二证件照后刷新/重进/重新选图 | 后端 DELETE 写 `id_photo_other_type=nil`，前端刷新用服务端空值覆盖 local type | 旧后端测试断言删除后 type nil、前端测试 fixture 刷新不带 type，未测「删除保留类型→重选直接上传」 | `AdminDeleteIdPhoto` 同一删除分支；`PUT /api/users/me` 无照片类型保存链路 | 后端删除 handler 保留 type；前端 onChange 不清 type，保存始终携带已选 type | R1 断言旧清 type 行为失败/新保留通过；R2/R3 删除后 Picker 保留且重选上传含 type | 文档/测试锁定「删除只清照片与认证态、不清用户所选类型」；同族用户/管理员删除对称 |
| 驳回后旧缩略图仍显示，误导为有效提交 | 上次第二证件被驳回后重进编辑资料/页面刷新 | 前端把 DB 保留的旧 `id_photo_other` 作为 `initialUrl` 渲染，后端需保留照片以派生 rejected 状态 | 旧 page-smoke 仅断言拒绝面板/原因/CTA，未断言旧图 absence；未测状态切换后旧预览清理 | `useDidShow` 刷新 pending→rejected 时组件已挂载，普通 prop 置空 effect 不清理；`IdPhotoUploader` initialUrl 异步同步逻辑 | 编辑资料按 rejected 态传空 initialUrl + 状态 key 重挂 + 失效提示/占位标签；后端保留照片/类型 | R2/R3 断言旧 URL img 不存在、失效文案与 CTA 存在、重提后新图 pending 显示；旧实现判红 | 驳回展示以状态为唯一权威（rejected 不渲染旧缩略图）；新增 `second-doc-rejected-expired` 与状态 key 回归断言 |
| 本地待上传预览点删除误发 DELETE 请求 | holdUpload 待上传预览（无类型）用户点击 ✕ | `handleRemove` 未区分 pendingFile 与已上传 URL | 旧 defer 测试未覆盖本地预览删除；旧行为直接 DELETE 服务端无副作用路径 | `defer` 注册页本地预览删除、`uploadPath` 自定义槽本地删除 | `IdPhotoUploader` 在 defer/holdUpload + pendingFile 分支只清本地预览与 onClear，不发请求 | R2/R3 先选图无类型点 ✕ 零 DELETE、预览恢复；旧版/回归路径判红 | 删除语义按「本地待上传 vs 已上传」分支锁定；保留已上传删除确认/失败保留 #3561 断言 |
| 类型就绪后自动上传丢失或重复请求 | 先选图后选类型触发 auto upload，或用户连点保存 | effect 依赖不稳定/无防重入，或成功后未更新组件 url/onChange | 旧测试只覆盖选类型后再选图即时上传，无先选图路径 | `uploadPending` 注册页 defer 路径、in-flight 重入 | 上传函数幂等 in-flight 守卫 + 稳定 effect 依赖 + 成功同步 url/onChange | R2/R3 断言上传恰好 1 次且带 type、预览更新；重复调用或 type 缺失负例判红 | 以 pendingFile/holdUpload 状态机驱动一次性上传，extraFields 通过 ref 读取最新值 |
| 无照片时切换类型不保存导致重进页面丢失 | 用户删除/无第二证件照时主动切换 Picker 并保存 | 前端 PUT body 仅在 `idPhotoOther && secondDocType` 才携带 type | 旧测试只覆盖有照片保存 type，未覆盖无照片类型-only 保存 | 编辑资料保存 type 分支、历史空类型补选 | 前端保存 body 在 `secondDocType` 非空时始终带 `id_photo_other_type` | R2/R3 删除后/无照片切换类型保存请求含 type；旧条件判红 | 保存契约按用户选择持久化，不受照片是否存在限制；后端已有校验保留 40002/40903 |
| 审核驳回后状态/原因丢失（若误清照片） | 为防止旧缩略图而在后端清空 `id_photo_other` | `deriveSecondDocStatusAndReason` 对空照片先返回 none | 旧测试未锁定「驳回后仍派生 rejected」必经 | 管理员整套 RejectIdPhotos 与 second_doc 复审驳回不同路径 | 不改后端驳回清照片；展示层隐藏旧图 | R1 驳回后 me 仍 rejected + reason + type；若后端清照片则 R1 判红 | 修复放在展示层而非破坏审核状态派生数据源 |
| 管理员删除与用户删除类型语义分叉 | 管理员 PC 删除第二证件 | 两条 handler 复制清理逻辑 | 旧测试无管理员删除 type 断言 | `AdminDeleteIdPhoto` / `DeleteIdPhoto` | D1 两处对称移除清 type 并补测试 | R1 用户与管理员删除均 type kept；任意一处清 type 判红 | 同族删除路径成对修改并在 Bug Reflection/矩阵登记 |
| 删除后重进页面类型未预填（前后端刷新竞争） | 删除成功触发 refreshIdVerifyState，服务端返回空 type 覆盖 state | 服务端清除 type + 前端无条件用响应覆盖 Picker | 旧 page-smoke mock 刷新响应不返回 type，未断言 Picker 值保持 | `fetchUser` 与 `refreshIdVerifyState` 两处同步 type | 后端保留 type + 前端保留加载后刷新同步；不额外缓存持久化 | R2/R3 删除后刷新响应含 type，断言 Picker 仍显示类型；旧响应清空判红 | 单一权威为后端保留类型，页面重进同源回填；避免多处 fallback 分歧 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端删除保留用户所选第二证件类型（用户 + 管理员）且重传可携保留类型，审核驳回保留照片/类型派生 rejected | `backend/handlers/user_onboarding.go`、`backend/handlers/second_doc_interaction_3823_test.go`、`backend/handlers/id_photo_delete_3561_test.go`、`backend/handlers/user_id_photos_test.go` | `bash scripts/verify-3823.sh r1`（`TestSecondDocInteraction3823` 经 `DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`POST /api/user/id-photo`、`GET /api/users/me`、`POST /api/admin/face-review/:batchId` handler 入口） | 删除 second_doc / 重传 / 审核驳回 | linux Go handler + 真实 testfixtures PostgreSQL | 删除后 `id_photo_other` 清空、`id_photo_other_verified=false`、`intro_letter_url=null`、pending `second_doc` rejected、`id_photo_other_type` 保留原值；`GET /api/users/me` 返回保留类型且 `id_photo_other_status=none`；携保留类型重传 200 且 pending=1；管理员删除同样保留类型；审核驳回后用户照片/类型保留且 me 返回 `rejected` + 原因 | `bash scripts/verify-3823.sh r1` → `docs/evidence/3823/R1-backend-delete-type.txt` |
| R2 H5 编辑资料第二证件交互：先选图后选类型不打断、保存前校验、删除保留类型、驳回旧缩略图隐藏并引导重提 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx` | `bash scripts/verify-3823.sh r2`（vitest 真实 `render(`/`fireEvent` DOM，H5 平台分支） | 无类型先选图 / 保存 / 选类型上传 / 删除后重选 / 驳回重进与重提 | H5 jsdom 真实 render/fireEvent | 选图无类型无 alert、预览保留、零 POST；保存无类型 toast 阻断且零 PUT；选类型后 POST 含 `second_doc_type=student` 且仅 1 次；删除后刷新保留类型 Picker 仍 `student`、重选直接上传含类型且无 alert；驳回态旧 `img` 不存在、失效提示与 CTA 可见、重提后新图 pending 显示；既有 #3562 编辑资料/注册页断言保持 | `bash scripts/verify-3823.sh r2` → `docs/evidence/3823/R2-h5-edit-interaction.txt` |
| R3 weapp 编辑资料第二证件交互与 H5 对等：chooseImage 先选图不打断、删除保留类型、驳回旧缩略图隐藏并引导重提 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx` | `bash scripts/verify-3823.sh r3`（vitest 真实 `render(`/`fireEvent` DOM，weapp 平台 mock `Taro.chooseImage`/`uploadFile`/`request`） | weapp 无类型先选图 / 保存 / 选类型上传 / 删除后重选 / 驳回重进与重提 | weapp Taro mock + 真实 render/fireEvent | 与 R2 对等：chooseImage 选图无类型无 toast 阻断、本地预览保留、零上传；保存被 toast 阻断且零 PUT；选类型后上传 `formData.second_doc_type=student` 仅 1 次；删除后 Picker 保留类型、重选直接上传；驳回态旧 `img` 不渲染、失效提示/CTA 可见、重提新图 pending 显示 | `bash scripts/verify-3823.sh r3` → `docs/evidence/3823/R3-weapp-edit-interaction.txt` |
| R4 文档口径同步：API/UI/features/cases 更新 #3823 删除保留类型、编辑资料先选图后选类型、驳回旧缩略图失效展示，且旧删除清类型表述移除 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/spec/features.md`、`scripts/verify-3823.sh` | `bash scripts/verify-3823.sh r4`（静态 grep 断言） | fix commit 后干净工作树 | docs（Markdown 静态断言） | 四份文档含 `#3823` 与「删除保留 `id_photo_other_type`」「先选图」「保存前/提交前类型校验」「原证件照已失效」/旧缩略图不展示/重提引导等条款；`docs/spec/api/api.md` 不再出现「删除第二证件（`side=other`）会清空 `id_photo_other_type`」旧现行表述；保留 #3562 类型枚举与审核展示、介绍信退役说明 | `bash scripts/verify-3823.sh r4` → `docs/evidence/3823/R4-docs.txt` |
| R5 构建/lint/回归：Go 编译、移动改动文件 ESLint `no-undef=0`、build:h5/build:weapp 成功、weapp wxml 原生 HTML 探针 0、既有 #3517/#3518/#3561/#3562/#3604 定向测试通过 | `backend/handlers/user_onboarding.go`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`、`scripts/verify-3823.sh` | `bash scripts/verify-3823.sh r5`（`cd backend && go build ./...`、移动 ESLint、Taro build:h5/build:weapp、weapp wxml 探针、定向 vitest/page-smoke 与定向 Go handler 测试集合） | fix commit 后干净工作树（Node 22 + Go + 移动依赖） | backend + H5/weapp 构建与既有回归 | Go build exit 0；移动改动文件 ESLint `no-undef=0` 且 exit 0；`build:h5`/`build:weapp` exit 0；weapp wxml 原生 HTML 命中 0；既有定向页测（#3517/#3531/#3561/#3562/#3518/#3160）exit 0；既有定向 Go 测试集合 exit 0 | `bash scripts/verify-3823.sh r5` → `docs/evidence/3823/R5-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `setupIdPhotoTestDB` 用户 front/back/other 已存、`id_photo_other_type=student`、verified=true、intro 历史值、pending `second_doc`；管理员角色 actor；审核驳回场景 pending `second_doc` + other 照片/type teacher | `bash scripts/verify-3823.sh r1`（Go handler 测试 `TestSecondDocInteraction3823`，经真实 handler 路由与 testfixtures PostgreSQL） | `docs/evidence/3823/R1-backend-delete-type.txt`（文本：provenance + token + RESULT） | `B3823_USER_DELETE_TYPE_KEPT=1` `B3823_USER_DELETE_PHOTO_CLEARED=1` `B3823_USER_DELETE_VERIFIED_RESET=1` `B3823_USER_DELETE_PENDING_REJECTED=1` `B3823_USER_ME_TYPE_KEPT=1` `B3823_REUPLOAD_WITH_RETAINED_TYPE=1` `B3823_ADMIN_DELETE_TYPE_KEPT=1` `B3823_ADMIN_DELETE_PHOTO_CLEARED=1` `B3823_REJECT_KEEPS_TYPE=1` `B3823_REJECT_STATUS_REJECTED=1` `B3823_GO_TEST_EXIT=0`；自检结论 `RESULT: PASS` 且 `VERIFY_MISS=0` | 删除后 `IdPhotoOtherType==nil` → `B3823_USER_DELETE_TYPE_KEPT=0`/`B3823_ADMIN_DELETE_TYPE_KEPT=0` 且 require 失败；照片未清/认证未重置/pending 未拒 → 对应 token 0；驳回后类型或照片丢失导致 status 非 rejected → `B3823_REJECT_* = 0` |
| R2 | vitest 真实 `render`/`fireEvent`：`GET /api/users/me` fixture front/back 已传；场景 A other 空/type 空；场景 B other pending + type student；场景 C other 旧 URL + status rejected + type student + reason；fetch mock 校验 `/user/id-photo` 与 `/users/me` 请求体 | `bash scripts/verify-3823.sh r2`（vitest H5 `platformMock.__envState.miniProgram=false`，真实 DOM `render(`/`fireEvent`） | `docs/evidence/3823/R2-h5-edit-interaction.txt` | `H5_3823_SELECT_BEFORE_TYPE=1` `H5_3823_SAVE_NO_TYPE_BLOCKED=1` `H5_3823_TYPE_THEN_UPLOAD=1` `H5_3823_DELETE_KEEPS_TYPE=1` `H5_3823_RESELECT_AFTER_DELETE=1` `H5_3823_REJECTED_THUMB_HIDDEN=1` `H5_3823_REJECTED_HINT_AND_CTA=1` `H5_3823_RESUBMIT_NEW_PHOTO=1` `H5_3823_VITEST_EXIT=0`；自检结论 `RESULT: PASS` 且 `VERIFY_MISS=0` | 选图无类型出现 alert 或丢预览/发 POST → `H5_3823_SELECT_BEFORE_TYPE=0`；保存无类型仍 PUT → `H5_3823_SAVE_NO_TYPE_BLOCKED=0`；上传缺 `second_doc_type` → `H5_3823_TYPE_THEN_UPLOAD=0`；删除后 Picker 清空或重选再弹提示 → `H5_3823_DELETE_KEEPS_TYPE=0`/`H5_3823_RESELECT_AFTER_DELETE=0`；驳回仍渲染旧 img 或缺失效提示/CTA → `H5_3823_REJECTED_* = 0`；重提后新图不显示 → `H5_3823_RESUBMIT_NEW_PHOTO=0` |
| R3 | vitest 真实 `render`/`fireEvent` + weapp mock：`Taro.chooseImage` 返回临时路径、`Taro.uploadFile` 接收 formData、`Taro.request` 驱动 `/users/me` 刷新；fixture 场景与 R2 对等（无类型选图/保存/选类型上传/删除保留类型重选/驳回旧图隐藏与重提） | `bash scripts/verify-3823.sh r3`（vitest weapp `platformMock.__envState.miniProgram=true`，真实 DOM `render(`/`fireEvent`，`-t 'R3-WEAPP'`） | `docs/evidence/3823/R3-weapp-edit-interaction.txt` | `WEAPP_3823_SELECT_BEFORE_TYPE=1` `WEAPP_3823_SAVE_NO_TYPE_BLOCKED=1` `WEAPP_3823_TYPE_THEN_UPLOAD=1` `WEAPP_3823_DELETE_KEEPS_TYPE=1` `WEAPP_3823_RESELECT_AFTER_DELETE=1` `WEAPP_3823_REJECTED_THUMB_HIDDEN=1` `WEAPP_3823_REJECTED_HINT_AND_CTA=1` `WEAPP_3823_RESUBMIT_NEW_PHOTO=1` `WEAPP_3823_VITEST_EXIT=0`；自检结论 `RESULT: PASS` 且 `VERIFY_MISS=0` | 任一场景 weapp toast 阻断/丢预览/缺 type/删除清类型/旧图渲染/缺失效提示或 CTA/新图不显示 → 对应 `WEAPP_3823_*=0`；产物混入 H5 token 或 H5 产物混入 WEAPP token → 行失败 |
| R4 | fix commit 后四份文档真身 + `scripts/verify-3823.sh r4` grep 断言 | `bash scripts/verify-3823.sh r4` | `docs/evidence/3823/R4-docs.txt` | `DOC_3823_API_DELETE_KEEPS_TYPE=1` `DOC_3823_UI_EDIT_DECOUPLED=1` `DOC_3823_UI_REJECTED_HIDDEN=1` `DOC_3823_CASES_SYNC=1` `DOC_3823_FEATURES_SYNC=1` `DOC_3823_STALE_DELETE_CLEARS_TYPE_ABSENT=1`；自检结论 `RESULT: PASS` 且 `VERIFY_MISS=0` | 任一文档缺 #3823 新条款 → 对应 token 0；api.md 仍出现删除清空 `id_photo_other_type` 旧现行句 → `DOC_3823_STALE_DELETE_CLEARS_TYPE_ABSENT=0`；出现恢复介绍信/推翻 #3562 枚举旧句 → 对应 token 0 |
| R5 | fix commit 后干净工作树；Node 22、Go 模块、frontend-mobile 依赖；定向回归集合（既有 page-smoke #3517/#3531/#3561/#3562/#3518/#3160 与 Go #3517/#3518/#3561/#3562/#3604 定向用例） | `bash scripts/verify-3823.sh r5` | `docs/evidence/3823/R5-regression-build-lint.txt` | `REG_3823_GO_BUILD_EXIT=0` `REG_3823_MOBILE_ESLINT_UNDEF=0` `REG_3823_MOBILE_ESLINT_EXIT=0` `REG_3823_H5_BUILD_EXIT=0` `REG_3823_WEAPP_BUILD_EXIT=0` `REG_3823_WEAPP_RAW_HTML_COUNT=0` `REG_3823_OLD_MOBILE_TESTS_EXIT=0` `REG_3823_OLD_GO_TESTS_EXIT=0`；自检结论 `RESULT: PASS` 且 `VERIFY_MISS=0` | Go build 失败 → `REG_3823_GO_BUILD_EXIT≠0`；ESLint `no-undef>0` 或失败 → `REG_3823_MOBILE_ESLINT_*=0`；H5/weapp 构建失败 → `REG_3823_*_BUILD_EXIT≠0`；weapp wxml 原生 HTML 命中 >0 → `REG_3823_WEAPP_RAW_HTML_COUNT>0`；既有 page-smoke/Go 定向测试失败 → `REG_3823_OLD_*_TESTS_EXIT≠0` |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3823.sh r1` | `docs/evidence/3823/R1-backend-delete-type.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`VERIFY_MISS=0`；`B3823_USER_DELETE_TYPE_KEPT=1` `B3823_USER_DELETE_PHOTO_CLEARED=1` `B3823_USER_DELETE_VERIFIED_RESET=1` `B3823_USER_DELETE_PENDING_REJECTED=1` `B3823_USER_ME_TYPE_KEPT=1` `B3823_REUPLOAD_WITH_RETAINED_TYPE=1` `B3823_ADMIN_DELETE_TYPE_KEPT=1` `B3823_ADMIN_DELETE_PHOTO_CLEARED=1` `B3823_REJECT_KEEPS_TYPE=1` `B3823_REJECT_STATUS_REJECTED=1` `B3823_GO_TEST_EXIT=0` | 11 个 token 取上述值 | 删除后类型被清空 → `B3823_USER_DELETE_TYPE_KEPT=0` 或 `B3823_ADMIN_DELETE_TYPE_KEPT=0` 且 Go 断言失败；照片未清/认证未重置/pending 未拒 → 对应 token 0；驳回后照片或类型丢失/状态非 rejected → `B3823_REJECT_* = 0` | dev |
| R2 | `bash scripts/verify-3823.sh r2` | `docs/evidence/3823/R2-h5-edit-interaction.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`VERIFY_MISS=0`；真实 `render(`/`fireEvent` DOM 断言；`H5_3823_SELECT_BEFORE_TYPE=1` `H5_3823_SAVE_NO_TYPE_BLOCKED=1` `H5_3823_TYPE_THEN_UPLOAD=1` `H5_3823_DELETE_KEEPS_TYPE=1` `H5_3823_RESELECT_AFTER_DELETE=1` `H5_3823_REJECTED_THUMB_HIDDEN=1` `H5_3823_REJECTED_HINT_AND_CTA=1` `H5_3823_RESUBMIT_NEW_PHOTO=1` `H5_3823_VITEST_EXIT=0` | 9 个 token 取上述值 | 选图无类型 alert/丢图/发 POST → `H5_3823_SELECT_BEFORE_TYPE=0`；保存无类型仍 PUT → `H5_3823_SAVE_NO_TYPE_BLOCKED=0`；上传缺 type → `H5_3823_TYPE_THEN_UPLOAD=0`；删除清类型或重选再阻断 → `H5_3823_DELETE_KEEPS_TYPE=0` 或 `H5_3823_RESELECT_AFTER_DELETE=0`；驳回旧 img 仍渲染/缺失效提示与 CTA → `H5_3823_REJECTED_* = 0`；重提新图未显示 → `H5_3823_RESUBMIT_NEW_PHOTO=0` | dev |
| R3 | `bash scripts/verify-3823.sh r3` | `docs/evidence/3823/R3-weapp-edit-interaction.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`VERIFY_MISS=0`；真实 `render(`/`fireEvent` DOM（weapp mock）+ `-t 'R3-WEAPP'`；`WEAPP_3823_SELECT_BEFORE_TYPE=1` `WEAPP_3823_SAVE_NO_TYPE_BLOCKED=1` `WEAPP_3823_TYPE_THEN_UPLOAD=1` `WEAPP_3823_DELETE_KEEPS_TYPE=1` `WEAPP_3823_RESELECT_AFTER_DELETE=1` `WEAPP_3823_REJECTED_THUMB_HIDDEN=1` `WEAPP_3823_REJECTED_HINT_AND_CTA=1` `WEAPP_3823_RESUBMIT_NEW_PHOTO=1` `WEAPP_3823_VITEST_EXIT=0` | 9 个 token 取上述值 | 任一 weapp 场景出现阻断/丢图/缺 type/删除清类型/旧图残留/缺提示或 CTA/新图不显示 → `WEAPP_3823_*=0`；产物混入 H5 token → 失败 | dev |
| R4 | `bash scripts/verify-3823.sh r4` | `docs/evidence/3823/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`VERIFY_MISS=0`；`DOC_3823_API_DELETE_KEEPS_TYPE=1` `DOC_3823_UI_EDIT_DECOUPLED=1` `DOC_3823_UI_REJECTED_HIDDEN=1` `DOC_3823_CASES_SYNC=1` `DOC_3823_FEATURES_SYNC=1` `DOC_3823_STALE_DELETE_CLEARS_TYPE_ABSENT=1` | 6 个 token 取上述值 | 任一文档缺 #3823 条款 → 对应 token 0；api.md 仍存在删除清空 `id_photo_other_type` 旧现行句 → `DOC_3823_STALE_DELETE_CLEARS_TYPE_ABSENT=0`；误改 #3562 枚举/恢复介绍信 → 对应 token 0 | dev |
| R5 | `bash scripts/verify-3823.sh r5` | `docs/evidence/3823/R5-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`VERIFY_MISS=0`；`REG_3823_GO_BUILD_EXIT=0` `REG_3823_MOBILE_ESLINT_UNDEF=0` `REG_3823_MOBILE_ESLINT_EXIT=0` `REG_3823_H5_BUILD_EXIT=0` `REG_3823_WEAPP_BUILD_EXIT=0` `REG_3823_WEAPP_RAW_HTML_COUNT=0` `REG_3823_OLD_MOBILE_TESTS_EXIT=0` `REG_3823_OLD_GO_TESTS_EXIT=0` | 8 个 token 取上述值 | Go build 失败 → `REG_3823_GO_BUILD_EXIT≠0`；ESLint `no-undef>0` 或失败 → `REG_3823_MOBILE_ESLINT_*=0`；H5/weapp 构建失败 → `REG_3823_*_BUILD_EXIT≠0`；weapp wxml 原生 HTML 命中 >0 → `REG_3823_WEAPP_RAW_HTML_COUNT>0`；既有 page-smoke/Go 定向测试失败 → `REG_3823_OLD_*_TESTS_EXIT≠0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3823/R1-backend-delete-type.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3823/R2-h5-edit-interaction.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3823/R3-weapp-edit-interaction.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3823/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3823/R5-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3823/pre-ready-3823.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `bcec60e3f`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Owner 验收反馈 | Issue #3823 正文（2026-12-30，Block A / A10 / #3517/#3562/#3604 关联） | `gh issue view 3823`；三条期望逐项映射到 plan-completeness 表 |
| 编辑资料交互实现 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（H5 `/profile/edit` 与 weapp `/pages-weapp/profile/edit/index` 共用）；`frontend-mobile/src/components/IdPhotoUploader.jsx` | F1/F3/F5/F7 源码位置；已核对 H5 路由 `frontend-mobile/src/pages/profile/edit/index.tsx` 薄壳复用 |
| 后端删除/上传/驳回实现 | `backend/handlers/user_onboarding.go`（`DeleteIdPhoto`/`AdminDeleteIdPhoto`/`UploadIDPhoto`）；`backend/handlers/face_review.go`（`Review` reject）；`backend/handlers/user_staff.go`（`UpdateCurrentUser`） | F2/F4/F6 源码位置；核对 `deriveSecondDocStatusAndReason` 状态派生 |
| 共享组件 defer 能力 | `frontend-mobile/src/components/IdPhotoUploader.jsx` 的 `defer`/`pendingFile`/`uploadPending`/`hasFile`；注册页 `Register.jsx`、`ProfileComplete.jsx` 调用方式 | F5；确认新增 `holdUpload` 默认 false 不影响注册页与 Checkout `uploadPath` 调用 |
| 既有夹具与测试 | `testfixtures.SetupTestDB(t)`、`setupIdPhotoTestDB`、`idPhotoRouter`、`faceReviewRouter`、`faceReviewRouter3562`；移动 page-smoke setup/vitest config | 新增/修改 Go 测试走统一夹具（禁止裸连接/DDL/TRUNCATE）；新 page-smoke 使用既有 platform mock 模式 |
| 端点权威 | `backend/main.go` route registry；`bash scripts/api-endpoint-check.sh --extract` | 端点表见下；不新增路由/请求字段名/响应结构 |
| 文档权威 | `docs/spec/api/api.md:719,723,930,945`；`docs/spec/ui/ui.md:920-938`；`docs/cases/id-photos.md:41-69,277-303,436-505`；`docs/spec/features.md:20` | 逐段更新并在 `## Core Update` 登记；注册页 `docs/cases/cases.md` 条目无需改（保持 #3562） |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/go-test-guard.sh`、`scripts/verify-3562.sh`、`scripts/contract-tokens.sh` | 新 runner source verify-lib、首行 provenance、末行 finish；contract token 由本书唯一声明；重命令经 heavy-run |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `DELETE /api/user/id-photo` | `backend/main.go`（route registry） | 修改 `side=other`：保留 `id_photo_other_type`，其余清理/撤回不变 |
| `DELETE /api/admin/user-management/:id/id-photo` | `backend/main.go`（route registry） | 管理员删除 `side=other` 对称保留类型 |
| `POST /api/user/id-photo` | `backend/main.go`（route registry） | 既有 `side=other` 必填 `second_doc_type` 契约不变；测试删除后用保留类型重传 |
| `GET /api/users/me` | `backend/main.go`（route registry） | 既有响应字段 `id_photo_other_type`/`id_photo_other_status` 用于删除后/驳回态刷新 |
| `PUT /api/users/me` | `backend/main.go`（route registry） | 既有 `id_photo_other_type` 更新路径（无照片类型-only 保存由前端携带触发） |
| `POST /api/admin/face-review/:batchId` | `backend/main.go`（route registry） | 既有 `second_doc` 驳回行为锁定（保留照片/类型，状态派生 rejected） |
| `GET /api/admin/face-review/queue` | `backend/main.go`（route registry） | 既有队列读取（驳回不破坏快照/审核素材） |

`bash scripts/api-endpoint-check.sh --check` 对本计划全部端点必须 `UNKNOWN=0` 且 `TOTAL>0`（`plan-lint.sh` 在 accept 前自动执行）。

**差异核对与损坏输入拒绝**

- 唯一真值：`id_photo_other_type` 枚举仍为 `student | teacher | work | other`（学生证/教职工证/工作证/其他）；本单不新增枚举/不改变审核员只读展示/不恢复介绍信。
- 上传后端契约仍要求 `POST /api/user/id-photo` `side=other` 带合法 `second_doc_type`（缺失/非法 40002 零副作用）；前端 `holdUpload` 确保无类型不发请求，不得绕过后端契约。
- 状态派生约束：`GET /api/users/me` 的 `id_photo_other_status` 依赖 `id_photo_other` 非空 + 最新 `second_doc` 批次；本单驳回不清后端照片，因此前端必须以状态隐藏旧缩略图，不得用后端清照片换取展示（否则 rejected 派生变 none）。
- 删除失败/在租拦截：`DELETE` 非 20000 或 `has_unreturned_rental=true` 时保持既有零副作用与预览保留（#3561），类型亦不得被本地清空。
- 证据命令失败、token 缺失/取值不符、provenance 缺失或自检 FAIL 结论 → `RESULT: FAIL`；Go 零用例经 `go-test-guard.sh` 判红；Node22/vitest/Chromium 依赖缺失 → exit 2 基础设施错误，不得当 PASS。
- 开工先 `git fetch origin --prune` 并确认相关文件相对 `origin/develop` 未被他人同改；若已有同等修复 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 go/npm/make/全量 pre-ready、未创建 worktree；R1–R5 证据全部由 `/work` 在 heavy 结点生成。
- Go 证据：r1 定向 `-run '^TestSecondDocInteraction3823$'` + 既有定向测试集合 `-run` 精确枚举；不用 `-timeout` 规避套件限制；不跑全量套件（全量由 Gate-Board #2450 承担）。
- 前端证据：r2/r3 为 vitest jsdom 真实 `render(`/`fireEvent`/`waitFor`，同一测试文件按 `-t` 分组输出各自平台 token；r5 额外执行 `build:h5`/`build:weapp` 与 weapp wxml 原生 HTML 探针（`dist-weapp` 中 `base.wxml` 除外命中数必须 0），不以构建成功替代交互证据。
- 写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3823/plan.md --checklist` / `--lint-plan`；`bash -n scripts/verify-3823.sh` 预检；Node22 路径沿用 `$HOME/.nvm/versions/node/v22.*` 探测，依赖缺失返回 exit 2。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新增外部 URL/机器名，中文源串沿用 `t()`）；`SKIP:CHECK_NOT_SELECTED enum-validation`（沿用既有四枚举，无新增值）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（失败提示/上传态沿用显式分支，无吞错）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移，仅复用既有列）；`SKIP:CHECK_NOT_SELECTED contract-check`（无结构字段/响应形状变化，仅前端消费既有字段与删除后列保留语义）；`SKIP:CHECK_NOT_SELECTED external-api-check`（无新外部 API 调用）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 先选图后选类型的交互口径 | Architect（依据 Owner #3823 期望） | 编辑资料页允许无类型先选图（本地预览/零请求/零 alert，选中图片不丢）；选类型后自动上传并携带 `second_doc_type`；保存前仍校验「已有图或已选图但无类型」并 toast 阻断且零 PUT；`beforeUpload` 仅保留身份证正反面前置 | 若要求选图即上传且后端接受无类型上传 → 与既有 `POST /api/user/id-photo` 40002 契约冲突，需另立 Issue 修改后端；本单按本地暂存后上传 |
| D-2 删除第二证件保留类型 | Architect（依据 Owner #3823 期望） | 用户删除与管理员删除 `side=other` 均清照片、重置 `verified=false`、清 `intro_letter_url`、拒 pending `second_doc`，**保留 `id_photo_other_type`**；前端删除/刷新/重进不再清 Picker；用户主动切换类型保存时 `PUT /api/users/me` 更新；已认证改类型仍按 40903 锁（须换照片） | 若要求删除同时重置类型 → 与 Owner「未主动切换前保持有效」冲突，需 Owner 改口径；本单按保留实现 |
| D-3 驳回旧缩略图展示 | Architect（依据 Owner #3823 期望） | 后端维持 `second_doc` reject 保留照片/类型以派生 `rejected` + 原因 + 快照；前端在 `id_photo_other_status=rejected` 时隐藏旧缩略图（空 `initialUrl` + 状态 `key` 重挂），显示失效提示「原证件照已失效，请重新上传」与既有驳回原因/「重新提交第二证件照」CTA；重提成功后新缩略图按 pending 显示，不重做人脸/不改 `face_verified`/五态 | 若选择后端清照片 → 需同步重写 `deriveSecondDocStatusAndReason` 与审核快照/历史兼容并另立 Issue；本单采用展示层失效态 |
| D-4 注册页范围 | Architect | H5 `Register.jsx` 与 weapp `ProfileComplete.jsx` 保持 #3562 既有 defer 与类型门禁（本单不改）；只改共享 `EditProfile`（H5/weapp 走同一 `.jsx`） | 若 Owner 要求注册页同样先选图 → 另立 Issue，不在本单扩大范围 |
| D-5 审核/通知与状态语义保持 | Architect | 不改 `face_review.go`/通知文案/#3518 驳回重提/#3604 驳回语义/#3517 证件失效/#3561 在租删除拦截/删除分档/#3562 审核展示与枚举；仅删除保留 type 与前端交互改变 | 若实现发现既有语义冲突 → `root_cause: plan_gap` 走 escalation_router，不自行改计划 |
| D-6 证据形态与全量 gate | Architect | H5/weapp 交互证据必须真实 `render(`/`fireEvent` DOM（vitest）并分平台独立 artifact；r1 走真实 Go handler + testfixtures PostgreSQL；`Gate Scope: local` + `Gate-Board: #2450`（当前 OPEN 含 `type:batch`）；行级不跑全量套件 | 若 #2450 关闭或无 `type:batch` → 重新确认 board 后 accept；UI 不得降级为 grep/构建通过；缺依赖 exit 2 |
| D-7 删除后无照片类型保存 | Architect | 前端 `PUT /api/users/me` 在 `secondDocType` 非空时始终携带 `id_photo_other_type`（无照片也可持久化用户主动切换）；后端既有校验（非法 40002、已有照片清空 40002、已认证改类型 40903）保持 | 若后端验证无照片更新类型受阻 → 以现有 `UpdateCurrentUser` 行为为准并补测试，不改校验语义 |
| D-8 selector 未知标签 | Architect | `status:todo`/`size:M` 为流程/规模标签，非任务特征；已选 5 个模块（baseline 3 + frontend-diag + api-path-check），其余按内联最小步骤登记 | 不阻塞；后续标签变化按 selector 重选 |
| D-9 语义权威 | Architect | **target_semantics**：Owner 2026-12-30 #3823 期望（编辑资料先选图后校验类型、删除保留类型、驳回旧图失效展示）；**historical_baseline**：#3561/#3562 旧删除清类型与上传前 type beforeUpload 门禁仅作为被翻转旧断言与兼容说明，不作为现行行为 | 任何行混用口径时以 target_semantics 为准；旧行为只允许出现在负例/回归说明 |

## Out of Scope

- 注册页（H5 `frontend-mobile/src/pages/Register.jsx`、weapp `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`）的既有选择前类型门禁与 defer 上传流程（保持 #3562 口径，本单不改；D-4）。
- 后端 `POST /api/user/id-photo` / 注册会话端点的 `second_doc_type` 强制校验语义（保留 40002 零副作用；本单前端改为类型就绪后上传，不放开无类型上传）。
- 后端 `second_doc` 审核驳回时清理照片/文件、修改 `deriveSecondDocStatusAndReason` 或审核快照结构（D-3 选择前端失效展示；保留 #3518/#3604 驳回语义）。
- 恢复介绍信/推荐信上传、`IntroLetterUploader`、`40912/40902 no_intro_letter`、恢复学生证/教师类型筛选、PC 审核页/用户管理页类型编辑或队列新增控件（#3562/#3162 退役/只读口径不变）。
- `RejectIdPhotos` 管理员整套拒绝（module1）字段清理语义、管理员 `PUT /api/admin/user-management/:id` 的证件清理语义、`PUT /api/users/me` 校验语义修改、数据库 schema/迁移/模型/枚举变更。
- Checkout 担保合同 `uploadPath` 上传槽、`IdPhotoUploader` 的 `defer` 注册页语义重写（仅新增 `holdUpload` 与本地 pending 删除保护，不影响既有调用方）。
- 全量 `go test ./...`、全量 `npm run smoke`、预生产部署/真机回评（由 Gate-Board #2450 与验收流程承担）。

## Dependencies

- none（无前置 Issue；不拆分：后端删除保留类型、共享组件 holdUpload、编辑资料交互与文档口径围绕同一「第二证件上传/重传交互」合同，拆分会造成中间态前后端/文档不一致）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go handler 测试（R1）、H5/weapp 真实 DOM 证据（R2/R3）、文档静态断言（R4）与定向构建/lint/既有回归（R5）；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: M
- Basis: 3 个实现文件（1 后端 handler + 1 共享上传组件 + 1 共享编辑资料页）+ 3 个测试文件新增/翻转 + 4 份文档 + 1 个证据 runner + 5 条证据行；无 migration/外部依赖
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/second_doc_interaction_3823_test.go`
- `backend/handlers/id_photo_delete_3561_test.go`
- `backend/handlers/user_id_photos_test.go`
- `frontend-mobile/scripts/page-smoke/second-doc-interaction-3823.test.jsx`
- `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx`
- `scripts/verify-3823.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`
- `docs/spec/features.md`
- `docs/evidence/3823/plan.md`
- `docs/evidence/3823/R1-backend-delete-type.txt`
- `docs/evidence/3823/R2-h5-edit-interaction.txt`
- `docs/evidence/3823/R3-weapp-edit-interaction.txt`
- `docs/evidence/3823/R4-docs.txt`
- `docs/evidence/3823/R5-regression-build-lint.txt`
- `docs/evidence/3823/evidence.json`
- `docs/evidence/3823/pre-ready-3823.json`

