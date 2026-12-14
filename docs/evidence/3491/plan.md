## Accepted Plan (Rev 1)

Issue: #3491 — [Follow-up] Issue #3486 追加的验收项「视频上传可离开/切换页面后回来查看或恢复，不得强制停留」未被 Accepted Plan 覆盖
Checks-Index: v1

Tags: code:go, code:js, doc, api-contract, frontend-ux

> 来源：Issue #3491 正文（来源 #3486 追加验收第 6 条 + #3486 评论 2026-12-14T17:27:45Z 第 2 点 + `proposed_acceptance`）+ 只读代码核对（`git show origin/develop:<path>` / `git grep` / `grep`，未运行 go/npm/make/pre-ready，未建 worktree）。
> Analysis base：`origin/develop` @ `af7ab5249`（本地 HEAD `4c012d5d2` 是其祖先；`git diff --stat HEAD origin/develop -- <本单相关源码>` 显示 `FaceVerify.jsx` / `FaceCaptureUploader.jsx` / `face_capture.go` 在两者间一致，仅 docs 有其它 Issue 新增段落；开工 `/work` 先 `git fetch origin --prune` 再核对，若已被他人落地同字段则按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖）。
> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（`GET /api/user/face-capture/status` 的 `latest_batch.has_image` / `has_video` 与追加模式恢复语义）、`docs/spec/ui/ui.md`（§2.6.2a 上传离开/取消/恢复/部分失败交互）、`docs/cases/h5-weapp-differences.md`（新增 A30 平台能力差异）与 `docs/cases/id-photos.md`（离开/恢复用例口径）；详见 `## Core Update`。
> 检查模块（`select-checks.sh --tags "status:todo,followup:acceptance,code:go,code:js,doc" --files ... --list`）：读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`；`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG followup:acceptance` 在 Decision Lock **D7** 登记；`WARN:CHECK_CAP dropped=...` 截断模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight` 末段），不打开未选中模块。
> **light 边界**：本轮 `/analyze` 仅执行只读命令；行为/渲染证据（R1–R8）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `af7ab5249`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | weapp 上传中强制用户停留：显示「正在上传 X%（网络较慢时可能需要几分钟，请勿离开）」/「正在上传，请勿离开页面…」 | `frontend-mobile/src/pages/FaceVerify.jsx:787-788`（`origin/develop`） | 与 Issue 追加验收「不得强制长时间停留」直接冲突；无「取消上传」控件 |
| F2 | 页面只在挂载时取一次状态，无返回/再次显示刷新 | `frontend-mobile/src/pages/FaceVerify.jsx:117`（`useEffect(() => { fetchStatus() }, [])`）；`FaceVerify.jsx` 未 import `useDidShow` | 离开后返回不会重新查询批次/上传完成态 |
| F3 | 上传流程：weapp 先 `uploadImagePart()` 建批（无 `batch_id`），再 `uploadVideoPart(batchId)` 追加视频 | `FaceVerify.jsx:245-305`、`:427-448` | 前端上传中离开/取消时：无持久化恢复标记；组件卸载仅清 timer（`:120-124`），不 abort 上传、不阻止 unmount 后的弹窗/`finishSubmit` 导航 |
| F4 | 既有失败分支：`askVideoFail` 提供「重试视频 / 仅提交照片」，`handleRetryUpload` 复用本地素材重试；但 `askVideoFail` / `finishSubmit` 未检查是否已卸载 | `FaceVerify.jsx:372-404`、`:453-462` | 需保留现有进度、重试与失败反馈，同时避免离开后仍弹窗/跳页（静默副作用） |
| F5 | 后端追加模式已支持按 `batch_id` 向既有 pending 批次追加素材（image/video 至少一个） | `backend/handlers/face_capture.go:59-70`、`:93-101` | 「继续上传视频」可直接复用 `POST /api/user/face-capture` + `batch_id` + video，不新建批次；追加要求批次 `pending` 且属于当前用户 |
| F6 | 后端 `GET /api/user/face-capture/status` 的 `latest_batch` 仅返回 `id`/`status`/`reject_reason`/`submitted_at` | `backend/handlers/face_capture.go:223-240` | 缺「批次是否已有图片/视频」字段，前端无法从后端判断上次上传是否只完成了照片（静默半成功） |
| F7 | 批次素材在 `media_assets` 以 `source_type='face_capture'`、`source_id=batch_id`、`file_type='image'/'video'` 登记 | `backend/handlers/face_capture.go:184-191`、`backend/models/models.go:1292-1303` | 可在状态接口同批查询 `file_type` 得出 `has_image` / `has_video`；无需新表/新列/迁移 |
| F8 | H5 走 `FaceCaptureUploader`：单次 `FormData` 同时提交 image+optional video；`submitting` 仅显示「处理中...」，无取消按钮/离开安全文案；`video_saved=false` 仅 3s toast 后仍调用 `onSubmitSuccess()` | `frontend-mobile/src/components/FaceCaptureUploader.jsx:84-141`、`:200-208` | 视频保存失败被 toast 掩盖后进入 pending，属于「不得静默失败」缺口；H5 无进度事件/临时视频可复用（平台能力见 A30） |
| F9 | `FaceVerify` 的 H5 分支复用上述组件；`status==='pending_review'` 时隐藏采集组件只显示状态条 | `frontend-mobile/src/pages/FaceVerify.jsx:884-920` | 离开返回后若批次仅为照片，页面仍只显示「审核中」，无法区分/恢复视频 |
| F10 | 平台生命周期钩子：H5 `useDidShow` = 首次挂载 + `pageshow`(persisted) + `visibilitychange`；weapp = `Taro.useDidShow` | `frontend-mobile/src/platform/browser.js:7-20`、`frontend-mobile/src/platform/index.weapp.js:13-14`；`AGENTS.md` 禁止直引 `@tarojs/taro` 的 `useDidShow` | `FaceVerify` 应从 `../platform` import `useDidShow`，替换纯 mount effect，保证返回/切回前台刷新 |
| F11 | 现有 page-smoke 无「请勿离开」断言；`dialog-fallback-2431` 断言 confirm 自定义按钮「重试视频 / 仅提交照片」需保留 | `git grep -n "请勿离开" -- frontend-mobile/scripts scripts`（0 命中）；`frontend-mobile/scripts/page-smoke/dialog-fallback-2431.test.jsx:31-41` | 无既有断言因文案替换而翻转；`askVideoFail` 按钮文案保持 |
| F12 | `#3486` 当前为 `status:rejected`（分支 `origin/issue-3486` 有未合入修复）；`origin/develop` 尚无其状态条/拒因改动 | `gh issue view 3486 --json labels`；`git branch -a` | 本单按 develop 现有代码制定；若 #3486 先合入，合并时保留其状态条/拒因语义，仅叠加本单上传/恢复逻辑 |
| F13 | 端点均存在于注册表 | `bash scripts/api-endpoint-check.sh --check`：`POST /api/user/face-capture`、`GET /api/user/face-capture/status`、`GET /api/users/me` → `OK=3 UNKNOWN=0 TOTAL=3` | 本单不新增/改路由路径与请求方法 |

## 1. 实现设计

### 1.0 先文档（AGENTS.md H5↔weapp 强制同步）

按 `AGENTS.md`「H5 ↔ weapp 强制同步要求」：实现前先把本次两端口径写入 `docs/cases/h5-weapp-differences.md`（新增 A30），并同步 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`（见 `## Core Update`）；随后再改代码与测试。

### 1.1 后端：状态接口暴露批次素材完整度（`backend/handlers/face_capture.go`）

- 在 `GetFaceCaptureStatus`（`:202-241`）查到 `batchFound` 后查询该批次素材类型：

```go
var assetTypes []string
if err := db.Model(&models.MediaAsset{}).
    Where("source_type = ? AND source_id = ?", services.SourceTypeFaceCapture, batch.ID).
    Pluck("file_type", &assetTypes).Error; err != nil {
    log.Printf("[FaceCapture] status assets query failed: %v", err)
    c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询人脸采集素材状态失败"})
    return
}
hasImage, hasVideo := false, false
for _, ft := range assetTypes {
    switch ft {
    case "image":
        hasImage = true
    case "video":
        hasVideo = true
    }
}
```

- `data["latest_batch"]` 新增两个布尔字段（向后兼容新增，旧客户端忽略）：`"has_image": hasImage`、`"has_video": hasVideo`。
- 查询失败返回 `50000` 显式错误，不再静默回退 false（前端据此展示「上传状态查询失败，请重试」）。
- 不改 `SubmitFaceCapture` 追加模式语义（已有 pending 校验 + 同 `batch_id` 注册 `selfie.ext`、`media_assets` 唯一键 upsert）；不改五态派生、`second_doc` 排除谓词、`face_capture_batches` 结构、不加 migration。
- 既有 `latest_batch` 消费者（无；`git grep latest_batch` 仅测试）不受影响；`docs/spec/api/api.md` §8.11a.1 同步字段与追加恢复语义。

### 1.2 前端：`frontend-mobile/src/pages/FaceVerify.jsx`（weapp 相机流 + 共享状态恢复）

1. **返回/再显示刷新**：从 `../platform` 引入 `storage`、`useDidShow`；用 `useDidShow(() => { fetchStatus() })` 替换 `useEffect(() => { fetchStatus() }, [])`，使页面重新显示时重新查询 `/users/me` 与 `/user/face-capture/status`。
2. **查询批次素材状态**：`fetchStatus` 在 `/users/me` 成功后请求 `GET ${baseUrl}/user/face-capture/status`，解析并保存 `latestBatch`（`id/status/reject_reason/has_image/has_video`）。
   - 校验形状：`latest_batch` 缺省 → `latestBatch = null`（无批次，正常）；`latest_batch` 存在但 `has_image`/`has_video` 任一非 boolean → `batchQueryFailed = true`（按查询失败处理，绝不猜测 true/false）。
   - 请求失败/非 20000/形状无效 → `batchQueryFailed = true`；在状态卡片与 H5 卡片渲染显式提示 `data-testid="face-verify-batch-query-failed"`：文案「上传状态查询失败，请重试」+ 独立重试入口 `data-testid="face-verify-batch-retry"`（点击只重查批次状态，成功清失败态并参与恢复判定）。
3. **恢复标记（localStorage / Taro Storage，经 `storage.getJSON/setJSON/removeItem`）**：
   - key：`face_capture_upload_resume_v1`，值 `{ videoPath: string, startedAt: number }`（weapp 记录 `videoPathRef.current` 临时视频路径；H5 组件写入时 `videoPath: ''`）。
   - 写入时机：`doUpload` 启动前（若尚未写，则写 `{ videoPath: videoPathRef.current || '' }`）；H5 `FaceCaptureUploader.submit` 启动前写 `{ videoPath: '' }`。
   - 清除时机：`finishSubmit` 成功；`askVideoFail` 用户选「仅提交照片」；恢复面板点「重新采集」/「仅提交照片」；状态查询确认 `latest_batch.has_video === true`；确认无 pending 批次或 `latest_batch.status !== 'pending'` 且非查询失败时作为陈旧标记清除。
   - 判定恢复面板条件（两端统一）：`status === 'pending_review'` 且 `latestBatch.status === 'pending'` 且 `latestBatch.has_image === true` 且 `latestBatch.has_video === false` 且存在 resume marker。无 marker 但同状态时按普通 pending 展示，不伪造「继续上传」；查询失败时优先展示 Q 重试行，不展示恢复面板。
4. **恢复面板（weapp 静态卡片与 H5 卡片共同渲染，`data-testid="face-verify-resume-panel"`）**：
   - 标题「实名认证上传未完成」；正文「照片已提交；动态视频尚未上传完成。可继续上传视频，或重新采集，或仅提交照片等待审核。」；无可用 `videoPath` 时追加「原视频临时文件已失效，请重新采集视频或仅提交照片。」。
   - 控件：`face-verify-resume-video`「继续上传视频」（仅 `marker.videoPath` 非空时显示）、`face-verify-resume-recapture`「重新采集」、`face-verify-resume-photo-only`「仅提交照片」。
   - 「继续上传视频」：设 `resuming = true`，调用 `uploadVideoPart(latestBatch.id, marker.videoPath)`（将 `uploadVideoPart` 改为接受可选 `filePath` 参数，默认 `videoPathRef.current`），复用 `startUploadPart` / `onUploadProgress` / watchdog / 硬超时；上传中显示「正在上传视频 X%（可离开本页，返回后可继续查看）」（无「请勿离开」）与 `data-testid="face-verify-resume-cancel"`「取消上传并返回」（abort + 保留 marker + `goBack()`）；成功清 marker、`latestBatch.has_video = true`、toast「视频上传完成，等待审核」；失败显示 `视频上传失败：<原因>` + 重试/重新采集/仅提交照片（不得静默）。
   - 「重新采集」：清 marker、`captureOverride = true`、`phase = 'idle'`，允许在 `pending_review` 状态下重新进入相机/H5 上传（新提交创建新批次并作废旧 pending，由后端既有语义保证）。
   - 「仅提交照片」：清 marker、关闭恢复面板、toast「已提交照片，等待审核」；保持 `pending_review`。
5. **weapp 上传中离开安全 + 取消**：
   - `FaceVerify.jsx:784-795` 的 `Uploading` 文案改为：有进度 `正在上传 X%（可离开本页，返回后可继续或查看状态）`；无进度 `正在上传…（可离开本页，返回后可继续或查看状态）`；全文件删除「请勿离开」/「请勿离开页面」。
   - `phase === 'Uploading'` 时在文案下方渲染 `data-testid="face-verify-upload-cancel"`「取消上传并返回」：`abortActiveUpload()` + 清 watchdog/timer + 保留 marker + `goBack()`；不弹错误框。
   - 卸载安全：新增 `unmountedRef`，卸载 cleanup 设 `true`、清 timer、`abortActiveUpload()`（marker 保留）；`finishSubmit` / `askVideoFail` / `doUpload` catch / `handleUploadStall` 在 `unmountedRef.current` 时直接 return，禁止离开后弹窗/导航/setState 副作用。
   - `handleRetake`（fail 态重新拍摄）清 marker；`handleRetryUpload` 保持复用本地素材重试并保留原有失败提示；`askVideoFail` 按钮文案保持「重试视频」「仅提交照片」不变。
6. **H5 分支**：状态查询失败提示与恢复面板在 H5 卡片同样渲染；`captureOverride` 时即使 `status === 'pending_review'` 也渲染 `FaceCaptureUploader` 供重新采集；其余 `pending_review` 仍只显示状态（不破坏 #3006/#3160/#3314 语义）。

### 1.3 前端：`frontend-mobile/src/components/FaceCaptureUploader.jsx`（H5 上传离开安全 + 部分失败显式重试）

1. **离开安全与取消**：
   - `submit` 开始前写入 `face_capture_upload_resume_v1` marker（`videoPath: ''`）；创建 `AbortController` 并保存到 ref，H5 `fetch` 传入 `signal`（weapp 分支复用 `uploadFile` 的 `onStart` task 执行 abort）。
   - `submitting` 时显示离开安全文案：`正在上传，可离开本页；返回后可查看上传状态`（替换裸「处理中...」状态；按钮文字保留「处理中...」）；渲染 `data-testid="face-capture-cancel"`「取消上传」：`abort()`、`setSubmitting(false)`、保留 marker、`setError('已取消上传，可重试')`（显式反馈，不静默）。
   - 卸载 cleanup：`mountedRef.current = false`；若 submitting 则 abort 当前请求（保留 marker）；catch/finally 中检查 `mountedRef`，不在卸载后 setState/onSubmitSuccess。
2. **`video_saved === false` 不再静默成功**：
   - 提交响应 `video_saved === false`（H5/weapp 分支同语义）时：不调用 `onSubmitSuccess()`、不清空已选素材；保存 `partial = { batchId }`，显示持久错误 `data-testid="face-capture-partial"`「视频保存失败，仅照片已提交」+ 控件 `face-capture-retry-video`「重试视频」与 `face-capture-accept-photo`「仅提交照片」。
   - 「重试视频」：H5 用 `FormData` 仅带 `video` + `batch_id`（weapp 用 `uploadFile` + `formData:{batch_id}`）向 `${base}/user/face-capture` 发起 POST 追加到既有 pending 批次；成功且 `video_saved !== false` → 清 marker、清素材、调用 `onSubmitSuccess()`；失败保留 partial 并展示「视频上传失败：<原因>」（可继续重试/仅提交照片）。
   - 「仅提交照片」：清 marker/素材、调用 `onSubmitSuccess()`（明确用户选择，不算静默失败）。
   - 正常成功（含无视频或视频保存成功）：清 marker、清素材、调用 `onSubmitSuccess()`。
3. 不新增原生 HTML 交互控件到 weapp 可达路径：weapp 走 Taro `<View>/<Text>`；H5 的隐藏 `<input type=file>` 仍包在 `{!env.isMiniProgram && (...)}` 内（现有约定）。

### 1.4 既有失败与回归保持

- 保留 `askVideoFail` 重试视频/仅提交照片、`handleRetryUpload` 复用素材、停滞看门狗 #1821、`video_saved` 语义 #2105、#3006 的 7 状态双出口、#3314 状态条 block/uploaded 快门、#3160 取数失败文案（本单不改「加载失败，请重试」，#3486 才改，若先合入按其新文案保持）、#3071 已认证绿卡。
- 不改变 `POST /api/user/face-capture` 创建/追加模式请求参数名与路径；不新增端点。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §8.11a.1（`POST /api/user/face-capture` / `GET /api/user/face-capture/status`） | 追加模式仅说明 weapp 分离上传；状态响应 `latest_batch` 无素材完整度字段 | ① 补充追加模式可带 `batch_id` + `video` 对既有 pending 批次续传/重试视频（不新建批次、失败 404 语义保持）；② `latest_batch` 响应示例与字段说明新增 `has_image` / `has_video`（由 `media_assets` `source_type='face_capture'` + `source_id=batch_id` 的 `file_type` 是否含 `image`/`video` 派生；缺字段/查询失败不得猜为 false：后端查询失败返回 `50000`） | 新增对外响应字段与恢复语义必须有唯一权威口径，防止前后端各自推导批次完整度 |
| `docs/spec/ui/ui.md` §2.6.2a「自拍采集交互」 | 只写采集步骤与「提交成功 → pending_review」，无上传中离开/取消/恢复/部分失败规则 | 新增条款：① 上传中文案必须为「可离开本页」（禁止「请勿离开」），提供「取消上传并返回/取消上传」；② 离开后返回触发 `useDidShow` 重查 `/users/me` + `GET /api/user/face-capture/status`；③ `pending + has_image && !has_video + 本地 resume marker` → 恢复面板（继续上传视频/重新采集/仅提交照片，视频临时路径失效提示）；④ 状态查询失败/字段缺失 → 显示「上传状态查询失败，请重试」+ 重试入口，不得静默；⑤ H5 `video_saved=false` 必须持久提示 + 「重试视频（append batch_id）/仅提交照片」，不得 toast 后直接成功；⑥ 保留既有进度、取消/重试、失败反馈与 #3006/#3160/#3314 行为 | 把 Issue 追加验收写成可判定 UI 契约，消除「强制停留」与「静默半成功」 |
| `docs/cases/id-photos.md`（核身采集/五态消费段） | 未描述上传离开/返回恢复与部分批次可见性 | 新增「上传离开与恢复（#3491）」小节：离开/取消时保留 resume marker + abort 本地上传；返回按后端 `latest_batch.has_image/has_video` 展示完成/未完成；未完成明确提示并可续传视频（weapp）、重新采集或仅提交照片；查询失败显式重试；不改变五态派生/审核队列口径 | 用例文档与 API/UI 同批一致，供审计逐条对照 |
| `docs/cases/h5-weapp-differences.md` §2 | 未覆盖人脸采集上传的进度/取消/恢复平台差异 | 新增 A30 行：H5 单次 multipart（无上传进度事件，用 `AbortController` 取消；返回靠状态查询 + 重录视频）vs weapp 分离上传（进度百分比 + 取消 + 保留本地临时视频路径可「继续上传视频」append 既有 `batch_id`）；判定为平台能力差异、**用户可见结果等价**：两端都可离开、返回查询后端批次状态、未完成显式提示并提供重试/重采/仅提交照片、不得静默失败 | AGENTS.md 强制同步要求：实现/调试前先登记新出现的 H5↔weapp 可接受差异 |

## 被翻转的既有断言

无。`git grep -n "请勿离开\|正在上传" -- frontend-mobile/scripts scripts` 0 命中；`FaceCaptureUploader` 既有 `video_saved=false` 无 page-smoke 断言；`dialog-fallback-2431.test.jsx:31-41` 的「重试视频 / 仅提交照片」自定义按钮保持；`#3006/#3160/#3314/#3007` 相关断言全部保持。

**保持的既有契约（显式）**

- `face-verify-exit-3006.test.jsx`：7 个静态状态双出口与导航语义保持。
- `face-verify-status-3314.test.jsx`：状态条 `<Text>` block 与 `uploaded` 快门 / `pending_review` 无快门保持。
- `id-photo-flow-3160.test.jsx` R7/R8：取数失败文案「加载失败，请重试」与重试入口保持（本单只新增批次状态查询失败提示，不改 `/users/me` 失败形态）。
- `id-photo-upload-3007.test.jsx`：FaceCapture 选图失败中文 toast 保持。
- `dialog-fallback-2431.test.jsx`：`askVideoFail` 按钮文案「重试视频 / 仅提交照片」保持。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端状态接口返回批次素材完整度（has_image/has_video）并支持追加视频恢复 | `backend/handlers/face_capture.go`、`backend/handlers/face_capture_resume_3491_test.go` | `GET /api/user/face-capture/status`、`POST /api/user/face-capture` / `bash scripts/verify-3491.sh r1` | ① 仅 image 建批 ② 同 batch_id append video ③ 重复 append video 重试 | backend / Go（PG 测试库） | ① pending 批次 `has_image=1 has_video=0` ② append 后同 batch `has_image=1 has_video=1` ③ 不新建批次、asset 行不重复；`A1_IMAGE_ONLY_FLAGS=1` `A2_APPEND_VIDEO_FLAG=1` `A3_APPEND_SAME_BATCH=1` `A4_RETRY_NO_DUP_ASSET=1` | `bash scripts/verify-3491.sh r1` → `docs/evidence/3491/R1-status-assets.txt` |
| R2 weapp 上传中改为可离开文案 + 取消上传中止并保留恢复标记 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx` | `bash scripts/verify-3491.sh r2`（weapp jsdom `render(` + `fireEvent`） | /users/me uploaded+证件照齐，相机拍照→录像→停止进入 Uploading（上传挂起） | mobile / jsdom `render(` + `fireEvent` | 显示「可离开本页」文案、无「请勿离开」；存在取消上传控件；点击后 abort 任务、持久化 marker、调用返回；`W1_LEAVE_SAFE_COPY=1` `W2_OLD_STAY_COPY_ABSENT=1` `W3_CANCEL_CONTROL=1` `W4_CANCEL_ABORT_MARK=1` | `bash scripts/verify-3491.sh r2` → `docs/evidence/3491/R2-weapp-leave-cancel.txt` |
| R3 weapp 返回重查后端状态并恢复/完成视频续传 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx` | `bash scripts/verify-3491.sh r3`（weapp jsdom `render(` + `fireEvent`） | ① marker 存在 + `/users/me` pending_review + status latest_batch pending has_image=true has_video=false ② 同条件但 has_video=true | mobile / jsdom `render(` + `fireEvent` | ① 出现恢复面板（继续上传视频/重新采集/仅提交照片）；点继续上传视频 → `uploadFile` 带 batch_id+video；成功后 marker 清除、面板消失 ② has_video=true 时不显示恢复面板且清陈旧 marker；`R1_RESUME_PANEL=1` `R2_RESUME_APPEND_BATCH=1` `R3_RESUME_COMPLETES=1` `R4_MARKER_CLEARED=1` `R5_VIDEO_PRESENT_NO_RESUME=1` | `bash scripts/verify-3491.sh r3` → `docs/evidence/3491/R3-weapp-return-resume.txt` |
| R4 H5 上传离开安全 + 取消中止 + `video_saved=false` 持久重试 | `frontend-mobile/src/components/FaceCaptureUploader.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx` | `bash scripts/verify-3491.sh r4`（H5 jsdom `render(` + `fireEvent`） | ① H5 选 image+video 提交请求挂起 ② 点取消上传 ③ 重新提交返回 `video_saved:false` ④ 点重试视频返回成功 | mobile / jsdom `render(` + `fireEvent` | ① 显示「可离开本页」文案与取消控件 ② 取消触发 AbortSignal aborted 且显示「已取消上传，可重试」 ③ `video_saved:false` 不清素材、不调用提交成功回调，显示持久「视频保存失败，仅照片已提交」+ 重试视频/仅提交照片 ④ 重试请求带 `batch_id` + video 且成功后清 marker/回调；`H1_LEAVE_SAFE_COPY=1` `H2_CANCEL_ABORTS=1` `H3_CANCEL_FEEDBACK=1` `H4_PARTIAL_NOT_SILENT=1` `H5_RETRY_APPEND=1` | `bash scripts/verify-3491.sh r4` → `docs/evidence/3491/R4-h5-cancel-partial-retry.txt` |
| R5 返回时批次状态查询失败/字段损坏显式重试，不静默 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx` | `bash scripts/verify-3491.sh r5`（jsdom `render(` + `fireEvent`） | ① `/user/face-capture/status` 50000/网络错 ② 点击重试成功返回 pending incomplete+marker ③ `latest_batch` 存在但缺 `has_video` 布尔 | mobile / jsdom `render(` + `fireEvent` | ① 显示「上传状态查询失败，请重试」+ 重试入口、不显示恢复面板、不误报 pending 完成 ② 重试后出现恢复面板 ③ 缺字段按查询失败显式提示；`Q1_STATUS_QUERY_FAIL_VISIBLE=1` `Q2_STATUS_QUERY_RETRY_RECOVERS=1` `Q3_INVALID_FLAGS_REJECTED=1` | `bash scripts/verify-3491.sh r5` → `docs/evidence/3491/R5-status-query-failure.txt` |
| R6 核心文档与平台差异文档同步 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3491.sh r6` | fix commit 后工作树 | docs（Markdown 静态断言） | api.md 含 has_image/has_video 与追加恢复；ui.md 含可离开/取消/恢复面板/部分失败重试，且无「请勿离开」；id-photos.md 含上传离开与恢复小节；h5-weapp-differences.md 含 A30 行；`DOC_API_3491=1` `DOC_UI_3491=1` `DOC_CASES_3491=1` `DOC_DIFF_3491=1` | `bash scripts/verify-3491.sh r6` → `docs/evidence/3491/R6-docs.txt` |
| R7 既有核身/证件照 page-smoke 与 FaceCapture 后端用例回归 | `frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`、`backend/handlers/face_capture_resume_3491_test.go` | `bash scripts/verify-3491.sh r7`（既有套件定向执行） | fix commit 后干净工作树 | mobile / jsdom + backend / Go | 既有 3006/3314/3065/3160/3007 page-smoke 与 `TestFaceCapture` 相关用例通过、无渲染 fatal；`EXISTING_FACEVERIFY_SUITES_PASS=1` `EXISTING_FACECAPTURE_GO_PASS=1` | `bash scripts/verify-3491.sh r7` → `docs/evidence/3491/R7-regression.txt` |
| R8 后端编译 + 变更前端文件 ESLint | `backend/handlers/face_capture.go`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/components/FaceCaptureUploader.jsx` | `bash scripts/verify-3491.sh r8` | fix commit 后干净工作树 | backend / Go + mobile / ESLint | `cd backend && go build ./...` exit 0；变更文件 ESLint `no-undef` 计数 0 且 exit 0；`GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | `bash scripts/verify-3491.sh r8` → `docs/evidence/3491/R8-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 3 个独立用户（证件照齐）：A 仅 image 建 pending 批次；B image 建批后带 batch_id append video；C image 建批后同一 batch_id 连续 append video 两次（重试） | `bash scripts/verify-3491.sh r1`（`go test ./handlers -run 'TestFaceCaptureStatusAssets_3491' -count=1`） | `docs/evidence/3491/R1-status-assets.txt`（文本：provenance + token + RESULT） |
| R2 | weapp env；`/users/me`=uploaded+证件照齐；`/config` auto=false；`Taro.createCameraContext` 桩拍照/录像成功；`uploadFile` 桩返回挂起 promise 并记录 abort；flow 到 Uploading 后点取消 | `bash scripts/verify-3491.sh r2`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3491/R2-weapp-leave-cancel.txt` |
| R3 | weapp env；localStorage `face_capture_upload_resume_v1`=`{videoPath:'/tmp/resume-video.mp4'}`；状态接口①pending has_image=true has_video=false ②has_video=true；uploadFile 桩成功 | `bash scripts/verify-3491.sh r3`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3491/R3-weapp-return-resume.txt` |
| R4 | H5 env；File(image jpeg)+File(video mp4)；fetch ①挂起并监听 signal abort ②返回 `{code:20000,data:{batch_id:'b-3491',video_saved:false}}` ③append 返回 `video_saved:true` | `bash scripts/verify-3491.sh r4`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3491/R4-h5-cancel-partial-retry.txt` |
| R5 | H5 env + localStorage marker；`/users/me`=pending_review+证件照齐；status ①50000 ②成功后 pending has_image=true has_video=false ③latest_batch 缺 has_video | `bash scripts/verify-3491.sh r5`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3491/R5-status-query-failure.txt` |
| R6 | 仓库内 4 份真身文档 | `bash scripts/verify-3491.sh r6`（grep 命中计数，无网络无 DB） | `docs/evidence/3491/R6-docs.txt` |
| R7 | 既有 5 个 page-smoke 文件 + `backend/handlers` 中 `TestFaceCapture` 用例 | `bash scripts/verify-3491.sh r7`（vitest + 定向 `go test ./handlers -run 'TestFaceCapture' -count=1`） | `docs/evidence/3491/R7-regression.txt` |
| R8 | 仓库工作树（fix commit 后、dirty=false） | `bash scripts/verify-3491.sh r8` | `docs/evidence/3491/R8-build-lint.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3491`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在产物内恰好出现 1 次。
- ID set：R1 `{A1_IMAGE_ONLY_FLAGS, A2_APPEND_VIDEO_FLAG, A3_APPEND_SAME_BATCH, A4_RETRY_NO_DUP_ASSET}`；R2 `{W1_LEAVE_SAFE_COPY, W2_OLD_STAY_COPY_ABSENT, W3_CANCEL_CONTROL, W4_CANCEL_ABORT_MARK}`；R3 `{R1_RESUME_PANEL, R2_RESUME_APPEND_BATCH, R3_RESUME_COMPLETES, R4_MARKER_CLEARED, R5_VIDEO_PRESENT_NO_RESUME}`；R4 `{H1_LEAVE_SAFE_COPY, H2_CANCEL_ABORTS, H3_CANCEL_FEEDBACK, H4_PARTIAL_NOT_SILENT, H5_RETRY_APPEND}`；R5 `{Q1_STATUS_QUERY_FAIL_VISIBLE, Q2_STATUS_QUERY_RETRY_RECOVERS, Q3_INVALID_FLAGS_REJECTED}`；R6 `{DOC_API_3491, DOC_UI_3491, DOC_CASES_3491, DOC_DIFF_3491}`；R7 `{EXISTING_FACEVERIFY_SUITES_PASS, EXISTING_FACECAPTURE_GO_PASS}`；R8 `{GO_BUILD_EXIT, ESLINT_UNDEF, ESLINT_EXIT}`；不得出现计划外 token。
- language：用户文案逐字断言（`可离开本页`、`取消上传并返回`、`取消上传`、`已取消上传，可重试`、`实名认证上传未完成`、`继续上传视频`、`重新采集`、`仅提交照片`、`视频保存失败，仅照片已提交`、`上传状态查询失败，请重试`）；旧文案 `请勿离开` 必须不存在；token 行由 `verify_lib_emit` 输出 `NAME=<整数>`。
- derived values：`A*` / `W*` / `R*` / `H*` / `Q*` / `DOC_*` / `EXISTING_*` 为布尔标志（1 = 命中期望）；`GO_BUILD_EXIT=0`、`ESLINT_UNDEF=0`、`ESLINT_EXIT=0`。
- title/section order：R2/R3/R4/R5 断言 `[data-testid="face-verify-resume-panel"]` / `face-verify-upload-cancel` / `face-capture-partial` / `face-verify-batch-query-failed` 锚点；R1 断言 JSON 字段 `latest_batch.has_image` / `latest_batch.has_video` 为布尔且取值正确。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：R1 `has_video` 在仅 image 时误为 true（A1=0）或 append 后仍 false（A2=0）或新建批次（A3=0）或重试产生重复 asset 行（A4=0）即 FAIL；R2 仍含「请勿离开」（W2=0）或无取消控件（W3=0）或取消未 abort/写 marker（W4=0）即 FAIL；R3 无恢复面板（R1=0）或续传未带 batch_id（R2=0）或成功后 marker 未清（R4=0）或 has_video=true 仍显示恢复面板（R5=0）即 FAIL；R4 `video_saved:false` 仍调用成功回调/导航（H4=0）或重试未带 batch_id（H5=0）或取消未 abort（H2=0）即 FAIL；R5 查询失败无显式提示（Q1=0）或重试不恢复（Q2=0）或缺字段被猜作正常（Q3=0）即 FAIL；R6 任一 `DOC_*` 为 0 即 FAIL；R7 任一套件失败即 FAIL；R8 `GO_BUILD_EXIT` / `ESLINT_UNDEF` / `ESLINT_EXIT` 非 0 即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3491.sh r1` | `docs/evidence/3491/R1-status-assets.txt` | `A1_IMAGE_ONLY_FLAGS=1` `A2_APPEND_VIDEO_FLAG=1` `A3_APPEND_SAME_BATCH=1` `A4_RETRY_NO_DUP_ASSET=1` | 同左 | 任一为 0（仅照片批次 has_video 误真、append 后 has_video 仍假、append 新建批次、重试产生重复 asset 行）即 FAIL | dev |
| R2 | `bash scripts/verify-3491.sh r2` | `docs/evidence/3491/R2-weapp-leave-cancel.txt` | `W1_LEAVE_SAFE_COPY=1` `W2_OLD_STAY_COPY_ABSENT=1` `W3_CANCEL_CONTROL=1` `W4_CANCEL_ABORT_MARK=1` | 同左 | `W1` 为 0（无「可离开本页」）或 `W2` 为 0（仍含「请勿离开」）或 `W3` 为 0（无取消控件）或 `W4` 为 0（未 abort 或未写 marker）即 FAIL | dev |
| R3 | `bash scripts/verify-3491.sh r3` | `docs/evidence/3491/R3-weapp-return-resume.txt` | `R1_RESUME_PANEL=1` `R2_RESUME_APPEND_BATCH=1` `R3_RESUME_COMPLETES=1` `R4_MARKER_CLEARED=1` `R5_VIDEO_PRESENT_NO_RESUME=1` | 同左 | `R1` 为 0（返回无恢复面板）或 `R2` 为 0（续传未带 batch_id）或 `R3` 为 0（续传后状态未完成）或 `R4` 为 0（成功未清 marker）或 `R5` 为 0（has_video=true 仍显示恢复面板）即 FAIL | dev |
| R4 | `bash scripts/verify-3491.sh r4` | `docs/evidence/3491/R4-h5-cancel-partial-retry.txt` | `H1_LEAVE_SAFE_COPY=1` `H2_CANCEL_ABORTS=1` `H3_CANCEL_FEEDBACK=1` `H4_PARTIAL_NOT_SILENT=1` `H5_RETRY_APPEND=1` | 同左 | `H1` 为 0（无离开安全文案）或 `H2` 为 0（取消未 abort）或 `H3` 为 0（取消无反馈）或 `H4` 为 0（video_saved=false 仍成功）或 `H5` 为 0（重试未带 batch_id）即 FAIL | dev |
| R5 | `bash scripts/verify-3491.sh r5` | `docs/evidence/3491/R5-status-query-failure.txt` | `Q1_STATUS_QUERY_FAIL_VISIBLE=1` `Q2_STATUS_QUERY_RETRY_RECOVERS=1` `Q3_INVALID_FLAGS_REJECTED=1` | 同左 | `Q1` 为 0（查询失败静默）或 `Q2` 为 0（重试不恢复）或 `Q3` 为 0（缺布尔字段被当作正常）即 FAIL | dev |
| R6 | `bash scripts/verify-3491.sh r6` | `docs/evidence/3491/R6-docs.txt` | `DOC_API_3491=1` `DOC_UI_3491=1` `DOC_CASES_3491=1` `DOC_DIFF_3491=1` | 同左 | 任一为 0（核心文档/用例/平台差异未同步，或 ui.md 仍含「请勿离开」）即 FAIL | dev |
| R7 | `bash scripts/verify-3491.sh r7` | `docs/evidence/3491/R7-regression.txt` | `EXISTING_FACEVERIFY_SUITES_PASS=1` `EXISTING_FACECAPTURE_GO_PASS=1` | 同左 | 任一为 0（既有 3006/3314/3065/3160/3007 page-smoke 或 TestFaceCapture 回归失败）即 FAIL | dev |
| R8 | `bash scripts/verify-3491.sh r8` | `docs/evidence/3491/R8-build-lint.txt` | `GO_BUILD_EXIT=0` `ESLINT_UNDEF=0` `ESLINT_EXIT=0` | 同左 | `GO_BUILD_EXIT` 非 0（后端编译失败）或 `ESLINT_UNDEF` 非 0 或 `ESLINT_EXIT` 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3491/R1-status-assets.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R2-weapp-leave-cancel.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R3-weapp-return-resume.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R4-h5-cancel-partial-retry.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R5-status-query-failure.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R6-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R7-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3491/R8-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_capture.go`
- `backend/handlers/face_capture_resume_3491_test.go`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/components/FaceCaptureUploader.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`
- `scripts/verify-3491.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`
- `docs/cases/h5-weapp-differences.md`

证据产物：

- `docs/evidence/3491/plan.md`
- `docs/evidence/3491/R1-status-assets.txt`
- `docs/evidence/3491/R2-weapp-leave-cancel.txt`
- `docs/evidence/3491/R3-weapp-return-resume.txt`
- `docs/evidence/3491/R4-h5-cancel-partial-retry.txt`
- `docs/evidence/3491/R5-status-query-failure.txt`
- `docs/evidence/3491/R6-docs.txt`
- `docs/evidence/3491/R7-regression.txt`
- `docs/evidence/3491/R8-build-lint.txt`
- `docs/evidence/3491/evidence.json`
- `docs/evidence/3491/pre-ready-3491.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 批次素材完整度 = `media_assets`（`source_type='face_capture'`, `source_id=batch_id`, `file_type` ∈ `image`/`video`），由 `GET /api/user/face-capture/status` 的 `latest_batch.has_image/has_video` 唯一对外；禁止前端自行按本地状态猜批次是否含视频。② 上传协议 = `POST /api/user/face-capture`（无 `batch_id` 创建、有 `batch_id` 追加，追加要求批次 pending 且属于当前用户；`backend/handlers/face_capture.go:59-70`、`:93-101`）。③ 页面刷新 = platform `useDidShow`（`browser.js` / `index.weapp.js`）。④ 既有交互契约 = #3006/#3160/#3314/#3071/#1821/#2105 与 `docs/spec/ui/ui.md` §2.6.2a。⑤ H5↔weapp 差异权威 = `docs/cases/h5-weapp-differences.md`（本单先补 A30）。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 `git grep -n 'has_image\|has_video' origin/develop -- backend frontend-mobile`（当前 0 命中）与 `git log -1 -- frontend-mobile/src/pages/FaceVerify.jsx frontend-mobile/src/components/FaceCaptureUploader.jsx backend/handlers/face_capture.go`；若他人已落地同字段/同文案/同恢复面板 → 停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **损坏/缺失输入拒绝规则**：`/users/me` 失败 → 沿用既有 `idPhotoState='unknown'` +「加载失败，请重试」（#3160 不回归）；`/user/face-capture/status` 失败/非 20000/`latest_batch` 存在但 `has_image`/`has_video` 非 boolean → 显示「上传状态查询失败，请重试」+ 重试入口，不推断完成/未完成；`latest_batch` 缺省视为无批次（正常，清陈旧 marker）；resume marker JSON 损坏/非对象 → 当作无 marker 清除，不 crash；`uploadVideoPart` 的 `videoPath` 缺失/失效由 `uploadFile` 失败进入显式 `视频上传失败` 分支，不静默。
- **工具预检**：`bash scripts/contract-tokens.sh --plan docs/evidence/3491/plan.md --checklist` / `--lint-plan`（/work 写 runner 前先跑）；`cd backend && go test ./handlers -list '3491'` 必须非空（零匹配判红，不得 skip）；`frontend-mobile/node_modules/.bin/vitest` 缺失时 runner 显式 `exit 1`，不得静默跳过 R2–R5/R7；`bash scripts/api-endpoint-check.sh --check` 已确认 3 个端点 `OK=3 UNKNOWN=0 TOTAL=3`（本单不新增端点/不改路径）；`frontend-mobile/eslint.config.mjs` 忽略 `**/*.test.jsx`，ESLint 需针对变更产品文件 `FaceVerify.jsx`/`FaceCaptureUploader.jsx`。
- **静态扫描盲区**：`git grep -n "请勿离开" -- frontend-mobile/src` 当前仅命中 `FaceVerify.jsx:787-788`；`git grep -n "video_saved" -- frontend-mobile/src` 命中 `FaceVerify.jsx` 与 `FaceCaptureUploader.jsx` 两处，均需改为显式部分失败语义；`git grep -n "useDidShow" -- frontend-mobile/src/pages/FaceVerify.jsx` 0 命中；新测试通过 `Taro.createCameraContext` / `platform.uploadFile` 桩模拟相机与挂起上传（无需真实设备）；真机「杀进程后临时文件是否仍可读」不在自动化覆盖（由恢复面板无法打开时回落重新采集兜底，列入 Decision Lock D3）。
- **检查模块执行**：已读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`；`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG followup:acceptance` 登记于 Decision Lock D7；cap 丢弃模块按内联最小步骤：`reachability`（内联：FaceVerify useDidShow 与 FaceCaptureUploader submit 为生产入口，R2–R5 真渲染覆盖）、`silent-error-check`（内联：批次查询失败/视频保存失败/视频追加失败全部显式 UI 错误 + 重试，无吞错）、`core-doc-check`（内联：`## Core Update` + R6）、`api-path-check`（内联：未新增/改 URL 前缀，api-endpoint-check 3 端点 OK）、`db-migration-check`（内联：无模型/DDL/迁移变更，仅读 `media_assets` 既有行）、`frontend-ui-interaction-check`（内联：R2–R5 用 `render(` + `fireEvent` 真渲染；weapp 可达路径只用 Taro 组件，新增原生节点仅限 H5 隐藏 file input 既有位置）、`enum-validation`（内联：新增字段仅 `has_image`/`has_video` 布尔与既有 `image`/`video` file_type 字面量，无越界枚举）、`import-removal`（内联：仅新增 `storage`/`useDidShow` import 与可选回调参数，不删除既有 import 标识符）。
- **选择器/标签告警**：`status:todo`、`followup:acceptance` 是仓库标签词汇，非 check 模块；未静默忽略，见 D7。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 「可离开」的落地语义 = 本地上传可 abort + 持久化 resume marker + 返回时向后端查询批次状态（不承诺页面卸载后继续后台上传/保活） | Architect（本单） | Issue 原文「按平台能力」「返回时应能恢复/查询状态」；weapp `Taro.uploadFile` 回调在页面卸载后不可靠、H5 离开路由后 promise 生命周期不可依赖；显式取消 + 后端恢复查询可控且可测 | 若要求真正后台续传（Service Worker/原生后台下载）→ 另立平台专项 Issue，本单合同不变 |
| D2 批次素材完整度唯一来源 = 后端 `GET /api/user/face-capture/status` 的 `latest_batch.has_image/has_video`（由 `media_assets` 派生） | Architect（本单） | `media_assets` 已有 `source_type=face_capture` + `source_id=batch_id` + `file_type=image/video` 登记（`face_capture.go:184-191`），无需 migration/新列/新表；旧客户端忽略新字段向后兼容；查询失败返回 50000 不猜布尔 | 若审计要求不改 API（纯前端 localStorage 判定）→ 无法可靠识别「服务端已完成视频但响应丢失」/「跨设备返回」，需回 `plan_gap` 重定口径（R1/R3/R5 会改） |
| D3 视频续传能力边界：weapp 本地临时视频路径仍存在时提供「继续上传视频」（append `batch_id`）；失效/缺失或 H5 时回落「重新采集」/「仅提交照片」，均显式提示 | Architect（本单） | Issue 明确「按平台能力」；H5 `File` 不可跨页面持久化，weapp temp 文件跨进程可能失效；无论路径是否可用，返回都先查询后端状态并显式呈现，不静默 | 若要求 H5 也可续传原视频 → 需先做本地文件持久化/分片上传，另立 Issue；本单不扩面 |
| D4 视频保存失败（`video_saved=false`）必须持久错误 + 重试/仅提交照片，不得 toast 后直接成功 | Architect（本单） | Issue 追加验收「不得静默失败；失败可重试」；`POST /api/user/face-capture` 追加模式支持 `batch_id`+video 重试；`askVideoFail` 文案保持兼容 #2431 | 若审计要求删除该分支改整体重提 → 会新建批次并作废旧 pending，与 #2105 语义冲突且浪费，需回 Architect 重定 |
| D5 #3486 先合入时的冲突处理：保留其状态条/拒因/置灰面板语义，仅叠加本单上传/恢复逻辑 | Architect（本单） | #3486 当前 `status:rejected`，其分支无 `has_image/has_video` 与 resume marker；两者文件重叠在 `FaceVerify.jsx`，字段/函数可共存 | 若两者同时合入冲突无法自动解决 → `fixreview` 按本计划保持两套契约并全量回归；不得为避冲突删除任一方验收 |
| D6 真机观感（相机录制/真机离开返回）不纳入本单自动化合同行 | Architect（本单） | 与 #3006/#3160 同口径：jsdom 真渲染覆盖文案/控件/分支/状态流转；真机行为由后续人工复核，本单不新建 bare `waitForConfirm` Issue | 若 Owner 要求真机截图入本单 → 另立 Ops-Followup 在验收阶段处理，合同不变 |
| D7 `WARN:CHECK_UNKNOWN_TAG`（`status:todo`、`followup:acceptance`）与 `WARN:CHECK_CAP` | Architect（本单） | 两标签是流水线/来源词汇，不在 `prompts/checks/index.tsv`；cap 截断模块已按 §Input Truth 内联最小步骤处理 | 已登记，不静默忽略；若后续标签映射变更属本地状态，不阻断本单 |
| D8 语义权威：本次涉及「既有 #1821/#2105 行为（historical baseline）→ 目标行为（可离开 + 显式部分失败）」，目标口径以本计划矩阵与 `docs/spec/ui/ui.md` 更新条文为准（`target_semantics`） | Architect（本单） | Issue #3491 `proposed_acceptance` 明确目标；既有失败/重试/进度反馈保持不回退 | 若审计发现与既有 #1821/#2105 文档冲突 → 以两者并集（可离开 + 保留进度/重试/失败反馈）为准，不删既有保证 |

## Out of Scope

- 不处理 #3486 其余验收面（未上传身份证隐藏/置灰、待上传误报审核未通过、身份证自动保存、拒绝原因展示）；若 #3486 先合入按其合同保持。
- 不改五态派生 `deriveIdVerifyStatus` / `deriveIdVerifyStatusAndReason`、不改 `second_doc` 排除语义、不改员工审核队列/PC 端、不改 `face_capture_batches` 表结构/迁移/索引。
- 不做真正的后台保活上传、分片断点续传、跨设备恢复本地临时视频；H5 不实现上传进度百分比（平台 fetch 无上传进度事件，用取消 + 返回状态查询 + 重试兜底）。
- 不改 `POST /api/user/face-capture` 创建/追加模式的路由、参数名或返回码；不新增 API 端点。
- 不改既有 #3006/#3160/#3314/#3071/#1821/#2105 的文案与断言（除本单明确的「请勿离开」->可离开安全文案与 `video_saved=false` 显式化）。
- 不新建 Worktree/不执行 `go build`/`npm`/`make`/pre-ready（analyze 轻节点边界）。

### Workload

- Size: M
- Basis: 2 个产品源码文件（`FaceVerify.jsx` 上传/恢复/查询重构 + `FaceCaptureUploader.jsx` 取消/部分失败重试）+ 1 个后端 handler（状态字段 + 错误处理）+ 1 个 Go 测试 + 1 个 page-smoke 测试 + 1 个证据 runner + 4 份文档（含 2 份核心文档）；8 条证据行（1 Go、4 jsdom 渲染、1 文档、1 回归套件、1 构建+ESLint）；无 migration / 无新 API 端点 / 无 DB schema / 无新依赖 / 无跨仓依赖
- Confidence: high

## Dependencies

无

## Rollback

`FaceVerify.jsx`/`FaceCaptureUploader.jsx` 为在既有页面上的增量分支（可离开文案、取消、marker、恢复面板、部分失败重试），后端为 `latest_batch` 向后兼容新增两个布尔字段 + 查询失败显式 500；无 schema/路由变更。`git revert` 即恢复原行为，旧客户端忽略新增字段，不产生数据结构残留（resume marker 存 localStorage，用户下一次成功提交/清理即清除）。

