## Accepted Plan (Rev 1)

Issue: #3605 — [Bug][weapp] 视频上传中离开后进入待审核态：编辑资料无入口再次进入核身页，#3491 恢复/续传面板不可达
Checks-Index: v1

Tags: bug, code:js, frontend-ux

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx,scripts/verify-3605.sh,docs/spec/ui/ui.md,docs/cases/id-photos.md,docs/cases/h5-weapp-differences.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签，非任务特征（登记于 Decision Lock D4）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与测试阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` §2.6.2a、`docs/cases/id-photos.md`、`docs/cases/h5-weapp-differences.md`；#3605 期望与现行文档中「pending_review 无 CTA」「无 marker 不显示恢复面板」两处冲突，本计划标记 `[Core Update Required]`，并在 `## Core Update` 列出先于代码完成的文档修订。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `f79732630`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 编辑资料 `pending_review` 分支仅有状态卡片，无进入核身页的 CTA | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:498-502` | 与 Issue 现象一致：用户离开上传后无法再进入 `/pages-weapp/face-verify/index` |
| F2 | `goFaceVerify` 已同时支持 H5（`navigate('/face-verify')`）与 weapp（`Taro.navigateTo({ url: '/pages-weapp/face-verify/index' })`），并保留证件照上传中/失败门禁 | `EditProfile.jsx:60-73` | 新增入口复用现有 `goFaceVerify`，不新写导航逻辑 |
| F3 | 后端 `GET /api/user/face-capture/status` 的 `latest_batch` 唯一权威返回 `id/status/has_image/has_video`；`latest_batch` 缺省=无人脸批次；查询失败返回 50000；字段类型损坏必须按显式失败处理 | `backend/handlers/face_capture.go:223-260`；`docs/spec/api/api.md:6033` | 编辑资料入口判定必须复用该接口，不得从 `id_verify_status` 猜测上传完整度 |
| F4 | 核身页恢复面板当前条件要求 `Boolean(resumeMarker)` | `frontend-mobile/src/pages/FaceVerify.jsx:955-958` | 若本地 marker 丢失（清缓存/重装/临时路径失效）则后端仍是不完整 pending，但面板不显示 → 入口进入后无恢复操作 |
| F5 | 恢复面板已具备「原视频临时文件已失效，请重新采集视频或仅提交照片。」提示与「重新采集」「仅提交照片」控件；`继续上传视频` 仅在 `markerVideoPath` 非空时显示 | `FaceVerify.jsx:962-1008` | 只需放宽面板可见条件并保留本地路径可用性判断 |
| F6 | `handleResumePhotoOnly` 清 marker + toast；若面板改为不依赖 marker，需要本地 dismissed 态避免点「仅提交照片」后面板立即重现 | `FaceVerify.jsx:712-717` | 点「仅提交照片」即关闭本次面板；重新进入仍可按后端不完整态再次查看，不自动跳转/不强制停留 |
| F7 | 既有 page-smoke #3006/#3486/#3491/#3314/#3573/#3531/#3517 覆盖核身出口、五态、恢复面板、上传门禁；`face-verify-resume-3491` 的 R3/R5 夹具均带 marker，没有「无 marker 不显示面板」断言 | `frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx:234-520`；`face-verify-ux-3486.test.jsx:385-420` | 现有测试断言不翻转；`face-verify-ux-3486` pending_review 断言不得出现「发起人脸识别/重新发起/审核未通过」，新 CTA 文案与 testid 避开这些词 |
| F8 | 端点均已注册，本单不改后端/路由/响应结构 | `bash scripts/api-endpoint-check.sh --check`：`GET /api/users/me`、`GET /api/user/face-capture/status`、`POST /api/user/face-capture` → `OK=3 UNKNOWN=0 TOTAL=3` | 编辑资料新增的只是对既有 status 接口的只读消费 |

## 1. 实现设计

### 1.0 先文档（AGENTS.md H5↔weapp 强制同步 + Core Update）

先更新 `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/h5-weapp-differences.md`（见 `## Core Update`），把「不完整 pending 入口」「marker 缺失时恢复面板仍可达（仅重采/仅提交照片）」定为唯一口径，再改代码与测试。

### 1.1 后端：无改动

不改 `GET /api/user/face-capture/status` 响应、追加上传协议、五态派生或迁移；入口判定只读 `latest_batch.status/has_image/has_video`。

### 1.2 前端：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（不完整 pending 入口）

1. 新增状态：`latestBatch`（`null` 或 `{ id, status, has_image, has_video }`）、`batchQueryFailed`（boolean）。
2. 新增 `fetchFaceCaptureStatus()`：
   - 请求 `GET ${baseUrl}/user/face-capture/status`（`apiFetch`，URL 只拼一次 `env.apiBaseUrl`，禁止双前缀）。
   - 与 `FaceVerify.fetchBatchStatus` 同口径校验：非 20000 / 网络异常 / `latest_batch` 非对象 / `has_image` 或 `has_video` 非 boolean → `batchQueryFailed = true`、`latestBatch = null`；`latest_batch` 缺省 → `latestBatch = null`、`batchQueryFailed = false`；合法 → 归一化保存并清失败态。
   - 在 `fetchUser()` 成功取得 `/users/me` 后调用：`id_verify_status === 'pending_review'` 时查询；其它状态重置 `latestBatch = null`、`batchQueryFailed = false`（不发多余请求）。
   - `refreshIdVerifyState()` 刷新到 `pending_review` 时同样查询；刷新到其它状态时重置。`useDidShow` 已触发 `fetchUser()`，返回页面自动刷新。
3. 派生 `hasIncompleteFaceUpload = !batchQueryFailed && latestBatch && latestBatch.status === 'pending' && latestBatch.has_image === true && latestBatch.has_video === false`。
4. `idVerifyStatus === 'pending_review'` 分支：
   - 保留既有标题「⏳ 实名认证待审核」与说明文案（不自动跳转、不强制停留）。
   - 仅 `hasIncompleteFaceUpload === true` 时追加提示（`data-testid="edit-face-verify-resume-hint"`，文案「照片已提交，动态视频尚未上传完成，可进入核身页继续上传视频或重新采集。」）与入口按钮（`data-testid="edit-face-verify-resume-cta"`，文案「查看实名认证进度」，`onClick={goFaceVerify}`，沿用 `faceCtaStyle`）。
   - `has_video=true`、`latest_batch` 缺省、查询失败/字段损坏、或非 pending 批次 → 不渲染提示与入口，保持原常规 pending 展示。
   - 文案避开既有 `face-verify-ux-3486` 断言中禁止的「发起人脸识别」「重新发起」「审核未通过」。
5. 不修改 `Profile.jsx`（「我的」页）与 H5 特有分支；`EditProfile.jsx` 同时服务 weapp/H5，入口与导航用既有 `goFaceVerify` 双端分支。

### 1.3 前端：`frontend-mobile/src/pages/FaceVerify.jsx`（恢复面板对无 marker/失效路径可达）

1. 恢复面板可见条件改为仅由后端完整度决定：
   - `showResumePanel = !loading && idPhotoState === 'yes' && status === 'pending_review' && !batchQueryFailed && latestBatch && latestBatch.status === 'pending' && latestBatch.has_image === true && latestBatch.has_video === false && !resumeDismissed`。
   - 不再要求 `Boolean(resumeMarker)`；查询失败/字段损坏仍不显示面板（保持 #3491 R5）。
2. `renderResumePanel`：
   - `markerVideoPath = resumeMarker?.videoPath || ''`；路径缺失/为空时展示既有「原视频临时文件已失效，请重新采集视频或仅提交照片。」并隐藏「继续上传视频」；「重新采集」「仅提交照片」始终可见。
   - 路径非空时仍显示「继续上传视频」；若真机临时文件已失效导致上传失败，既有 `resumeError`「视频上传失败：<原因>」显式展示，面板仍保留重试/重新采集/仅提交照片（不静默）。
3. 新增 `resumeDismissed` 状态（默认 `false`）：`handleResumePhotoOnly` 清 marker 后置 `true`（关闭当前面板）；成功续传置 `latestBatch.has_video=true` 自然隐藏；`handleResumeRecapture` 进入相机；`fetchBatchStatus` 得到新的不完整批次时重置为 `false`（用户重新进入/刷新可再次看到恢复入口）。
4. 不改 weapp 相机流程、上传/取消/看门狗、`askVideoFail`、H5 `FaceCaptureUploader`、五态派生与 `#3006/#3160/#3314/#3486/#3491` 既有文案/出口。

### 1.4 测试：新增 `frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx`

- 复用 weapp jsdom `render(` + `fireEvent` + `waitFor` 夹具模式（`@testing-library/react` + `Taro.request` stub，`platform` mock 只为 `env.isMiniProgram=true`）。
- `describe('EP3605 ...')`：
  - 入口可达：`/users/me` 返回 `pending_review` + 证件照齐；`/user/face-capture/status` 返回 `latest_batch.status=pending, has_image=true, has_video=false` → 出现 `edit-face-verify-resume-hint` 与 `edit-face-verify-resume-cta`（文案「查看实名认证进度」），点击前 `Taro.navigateTo` 未被调用（无自动跳转），点击后调用 `{ url: '/pages-weapp/face-verify/index' }`；状态标题仍为「实名认证待审核」。
  - 负例/边界：同一 `pending_review` 但 `has_video=true`、或 `latest_batch` 缺省、或 status 返回 50000、或 `has_video` 非布尔 → 不出现 `edit-face-verify-resume-cta`，常规「实名认证待审核」仍显示。
- `describe('FV3605 ...')`：
  - 无 marker 但后端 `pending + has_image && !has_video` → 渲染 `face-verify-resume-panel`，含「实名认证上传未完成」与「原视频临时文件已失效，请重新采集视频或仅提交照片。」。无 `face-verify-resume-video`，有 `face-verify-resume-recapture` 与 `face-verify-resume-photo-only`；点「仅提交照片」后面板关闭（`resumeDismissed`）且 toast「已提交照片，等待审核」。
  - 有 marker 且 `videoPath` 非空 → `face-verify-resume-video` 存在；`has_video=true` → 不显示面板且清陈旧 marker。
- 所有 token 经 `process.stdout` 输出（`emit`），由 runner 提取。

### 1.5 证据 runner：新增 `scripts/verify-3605.sh`

- source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3605`，末行 `verify_lib_finish 3605`；支持 `r1..r4`；重命令逐条经 `heavy-run.sh --scope host`；产物仅写 `docs/evidence/3605/R*.txt`。
- `r1`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/edit-profile-resume-3605.test.jsx -t EP3605`，提取 EP tokens + `EP3605_VITEST_EXIT`。
- `r2`：Node 22 运行同一测试文件 `-t FV3605`，提取 FV tokens + `FV3605_VITEST_EXIT`。
- `r3`：Node 22 + 变更源文件 ESLint（`src/pages-weapp/profile/edit/EditProfile.jsx`、`src/pages/FaceVerify.jsx`，`no-undef=0`）+ 定向 vitest（新测试 + 既有 `face-verify-exit-3006`、`face-verify-ux-3486`、`face-verify-resume-3491`、`face-verify-status-3314`、`face-verify-exit-click-3573`、`id-photo-face-cta-3531`、`id-photo-reset-3517`）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针。
- `r4`：文档同步 token 检查（`grep -F` 命中 ui.md / id-photos.md / h5-weapp-differences.md）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.6.2a（pending_review 行与上传离开/取消/恢复段） | pending_review 一律「无 CTA」；恢复面板要求存在本地 resume marker，无 marker 不显示 | ① pending_review 行补充：当后端 `latest_batch.status=pending && has_image=true && has_video=false` 时显示提示与「查看实名认证进度」入口（`edit-face-verify-resume-cta`）进入核身页；无未完成上传/查询失败仍维持「⏳ 实名认证待审核」无 CTA；不自动跳转。② 恢复面板条件改为仅由 `pending_review + latest_batch pending + has_image && !has_video + 查询成功` 决定；本地 marker 缺失或 `videoPath` 为空时仍显示面板与「原视频临时文件已失效，请重新采集视频或仅提交照片。」，隐藏「继续上传视频」，保留「重新采集」「仅提交照片」；点「仅提交照片」后本次会话关闭面板 | #3605 修复「离开后无法再次进入恢复页」的规格冲突，把入口与无 marker 退化路径写成可判定契约 |
| `docs/cases/id-photos.md`（五态消费表 pending_review 行 + 「上传离开与恢复（#3491）」段） | pending_review 顾客端「无 CTA」；恢复面板要求 marker | ① pending_review 展示补「后端不完整批次可经编辑资料「查看实名认证进度」进入核身页继续上传/重采/仅提交照片」；② 恢复段补充：marker 仅用于提供本地视频续传，不作为面板可见前提；marker 缺失/路径为空显示失效提示且仅保留重采/仅提交照片；查询失败不显示面板/不猜测 | 用例口径与 UI/代码同批一致，供审计逐条对照 |
| `docs/cases/h5-weapp-differences.md` A31 | 只描述核身页两端恢复面板，并写「无 resume marker 的同状态批次不显示恢复面板」 | 更新 A31 用户可见结果等价描述：两端编辑资料 `pending_review + 不完整批次` 均提供「查看实名认证进度」入口进入核身页；恢复面板在 marker 缺失/本地路径不可用时两端均显示失效提示并保留「重新采集」「仅提交照片」；weapp 保留临时视频路径时额外提供「继续上传视频」 | AGENTS.md 强制同步要求：本单修改共享编辑资料页与核身页，需更新平台差异权威文档 |

## 被翻转的既有断言

- **既有自动化断言**：无翻转。`face-verify-resume-3491.test.jsx` 的 R3/R5 夹具始终带 marker，未断言「无 marker 不显示面板」；`face-verify-ux-3486.test.jsx` pending_review 断言保持（新提示/CTA 不含「发起人脸识别」「重新发起」「审核未通过」）；`face-verify-status-3314` pending_review 无快门保持；`face-verify-exit-3006` 出口保持；`face-verify-exit-click-3573` 结构保持。
- **文档化契约翻转（需 Core Update）**：① `docs/spec/ui/ui.md` / `docs/cases/id-photos.md` 的「pending_review 无 CTA」→「常规无 CTA；存在不完整批次时提供入口」；② 上述两份文档与 `docs/cases/h5-weapp-differences.md` A31 的「无 resume marker 不显示恢复面板」→「面板由后端完整度决定；marker 缺失/路径为空仍显示失效提示，隐藏继续上传视频，仅保留重新采集/仅提交照片」。翻转依据 = #3605 期望（后端不完整 pending 必须可达恢复操作，不能因本地 marker 丢失永久锁定）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 上传视频中离开后编辑资料仅显示「待审核」，无入口再进核身页 | weapp 用户在 pending_review 且 `latest_batch` 为 `pending + has_image + !has_video` 返回编辑资料 | `EditProfile` pending_review 分支不消费 `/user/face-capture/status`，未提供 CTA | #3491 只测核身页内部恢复，未测编辑资料入口；#3486 只测 pending 无红标题/无驳回 | 其它状态/页面的「恢复/续传」入口（仅挂在核身页） | 共享编辑资料页：按后端完整度渲染入口 + 复用 `goFaceVerify` | R1：无 CTA 红样本 → 加入口后可见、点击 `navigateTo('/pages-weapp/face-verify/index')` 绿 | R1 同时断言无自动跳转与三类负例（视频已完成/缺 latest_batch/查询失败均不出入口） |
| 点入口进入核身页后，若本地 marker 丢失或临时视频路径为空，恢复面板不显示 | 用户清缓存/换设备/重装后回到不完整 pending 批次 | `showResumePanel` 要求 `Boolean(resumeMarker)`，把本地缓存当作可见前提 | #3491 R3/R5 夹具都写 marker，未覆盖无 marker | H5/weapp 共用恢复面板条件；其它依赖本地缓存判断服务端完成态的逻辑 | 核身页恢复面板条件改为后端完整度唯一权威，marker 只控制「继续上传视频」按钮 | R2：无 marker 时面板可见+失效提示+无继续上传按钮；有 marker 时继续上传按钮存在；has_video=true 无面板 | R2 断言失效提示文案、按钮集合与 `resumeDismissed` 关闭行为 |
| 点「仅提交照片」后，因面板不再依赖 marker，面板立刻重新出现 | 用户在无 marker/失效路径恢复面板点「仅提交照片」 | 放宽面板条件后缺少会话内 dismissed 状态 | 既有 #3491 测试只测 marker 清除后面板消失 | 其它「用户明确降级/忽略」的分支 | `FaceVerify` 增加 `resumeDismissed`，`handleResumePhotoOnly` 置 true，新批次状态刷新时复位 | R2 点击后面板消失且 toast 出现 | 新测试断言点击后 `face-verify-resume-panel` 为 null；不影响重新进入时按后端状态查看 |
| 入口在常规 pending_review 误显示，或查询失败时伪造入口 | status 接口 50000 / `latest_batch` 缺省 / `has_video` 非布尔 / 已有视频 | 未做严格形状校验或误把失败当 false | 既有测试 stub 对未知 URL 返回 `{code:20000,data:{}}`，易掩盖字段缺失 | 其它消费 `latest_batch` 的前端位置（FaceVerify 已做严格校验） | EditProfile 复制同口径严格校验并在失败/缺省时不渲染入口 | R1 负例：has_video=true、latest_batch 缺省、50000、非布尔字段均无 CTA | R1 负例 token 固定为 1；Decision Lock D2 写死「查询失败不猜测」 |
| 新入口文案触发既有 pending_review 断言失败 | 在 pending 卡片追加提示/按钮 | 既有 #3486 断言禁止 pending 文本出现「发起人脸识别」「重新发起」「审核未通过」 | 若新文案复用「发起人脸识别」会回归 | 既有 `face-verify-ux-3486` / `id-photo-reset-3517` / `face-verify-status-3314` | 文案选「查看实名认证进度」+ 提示「继续上传视频或重新采集」，避开禁用词 | R3 跑既有 3006/3486/3491/3314/3573/3531/3517 套件 | 计划「被翻转的既有断言」显式列出保持项 |
| `EditProfile` 新增加 `/user/face-capture/status` 请求导致重复前缀或 401/不存在路径 | `apiFetch` 与 `env.apiBaseUrl` 拼接 | 误写 `/api/...` 造成 `/api/api/...` | 单测 mock 不核对 URL 前缀时可能放过 | 其它新增 API 调用 | 使用既有 `apiFetch(`${baseUrl}/user/face-capture/status`)` 模式 | R1 stub 以 `url.includes('/user/face-capture/status')` 且验证请求路径只出现一次 `/api`（可在测试断言 recorded urls） | 遵循 `api-path-check`：`apiBaseUrl` 只加一次；端点表已核对 |
| 放宽恢复面板条件影响既有 has_video/查询失败/陈旧 marker 清除语义 | `latest_batch.has_video=true` 或查询失败 | 若去掉 marker 条件时顺手删掉成功查询清理 marker 逻辑 | 既有 #3491 R3/R5 覆盖查询失败与 has_video，但需回归确认 | FaceVerify `fetchBatchStatus` 清理分支 | 保留 `fetchBatchStatus` 的 marker 清理与 `batchQueryFailed` 分支，仅调整 `showResumePanel` + `resumeDismissed` | R2 + R3 回归 #3491 全套 | R3 定向回归覆盖 3491/3314/3486/3006；R2 明确 has_video=true 无面板 |
| weapp 构建/原生标签回归 | 修改共享 JSX | 新增控件误用原生 HTML 标签或 `Text onClick` 再次触发 Taro 4.2 崩溃 | 只跑 jsdom 不跑 weapp 构建会漏 | 共享页面 weapp 可达控件 | 新控件用 Taro `View`/`Text`，`onClick` 绑在 `View`（遵循 #3573） | R3 fresh `build:weapp` + wxml 原生 HTML 探针命中 0 + `face-verify-exit-click-3573` 回归 | R3 同时校验 H5/weapp 构建 exit 0 与 raw HTML count=0 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 编辑资料 `pending_review` 不完整批次恢复入口可见、可点导航，且常规/失败场景不误显示（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx` | `bash scripts/verify-3605.sh r1`（vitest jsdom `render(` + `fireEvent` + `waitFor`，weapp env） | `/users/me`=pending_review+证件照齐；status=pending `has_image=true has_video=false`；对照：has_video=true、latest_batch 缺省、50000、has_video 非布尔 | mobile weapp（jsdom shim 渲染验证） | 不完整批次：出现 `edit-face-verify-resume-hint` 与 `edit-face-verify-resume-cta`「查看实名认证进度」，点击前无 `Taro.navigateTo`（无自动跳转），点击后调用 `/pages-weapp/face-verify/index`；对照组均无 CTA 且保留「实名认证待审核」 | `bash scripts/verify-3605.sh r1` → `docs/evidence/3605/R1-editprofile-entry.txt` |
| R2 无 marker/失效路径时核身页恢复面板仍可见并提示重采/仅提交照片；有路径时保留继续上传；has_video=true 隐藏面板（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx` | `bash scripts/verify-3605.sh r2`（vitest jsdom `render(` + `fireEvent` + `waitFor`，weapp env） | ① 无 marker + pending_review + status pending `has_image=true has_video=false` ② marker `videoPath` 非空 + 同状态 ③ 同状态 `has_video=true` | mobile weapp（jsdom shim 渲染验证） | ① 显示 `face-verify-resume-panel` 与「原视频临时文件已失效，请重新采集视频或仅提交照片。」；无 `face-verify-resume-video`；有 `face-verify-resume-recapture`/`face-verify-resume-photo-only`；点仅提交照片后面板关闭+toast ② 有 `face-verify-resume-video` ③ 无面板且清除陈旧 marker | `bash scripts/verify-3605.sh r2` → `docs/evidence/3605/R2-faceverify-stale-panel.txt` |
| R3 既有核身/证件照 page-smoke 定向回归 + 变更文件 ESLint + fresh H5/weapp 构建 + wxml 原生 HTML 探针（jsdom `render` + `fireEvent` 回归） | `scripts/verify-3605.sh`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx` | `bash scripts/verify-3605.sh r3`（Node 22：ESLint + 定向 vitest `render`/`fireEvent` + `build:h5` + `build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5/weapp 构建与 mobile 回归 | 定向 vitest 集合（新 R1/R2 + 3006/3486/3491/3314/3573/3531/3517）exit 0；ESLint exit 0 且 `no-undef=0`；H5/weapp 构建 exit 0；weapp 产物 wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3605.sh r3` → `docs/evidence/3605/R3-regression-build.txt` |
| R4 核心文档与 H5↔weapp 平台差异文档同步（静态 grep 断言） | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3605.sh r4`（`grep -F` 命中计数） | fix commit 后工作树 | docs（Markdown 静态断言） | ui.md 与 id-photos.md 含「查看实名认证进度」入口及「无本地 marker/路径失效仍显示恢复面板」口径；h5-weapp-differences.md A31 含双端入口与失效提示 | `bash scripts/verify-3605.sh r4` → `docs/evidence/3605/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 EditProfile weapp pending_review 入口与负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 FaceVerify 恢复面板无 marker/有 marker/has_video 分支 |
| R3 | render+command | 定向 vitest（`render`/`fireEvent` 回归）+ ESLint + H5/weapp 构建 + wxml 探针 |
| R4 | static | 三份 Markdown 文档关键口径静态 grep 校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | weapp env；`/users/me` 返回 `pending_review` + `id_photo_front/back` 非空；`/user/face-capture/status` 返回 `latest_batch={id:'batch-3605',status:'pending',has_image:true,has_video:false}`；对照 fixture：`has_video=true`、`latest_batch` 缺省、50000、`has_video` 缺失 | `bash scripts/verify-3605.sh r1`（vitest `edit-profile-resume-3605.test.jsx -t EP3605`） | `docs/evidence/3605/R1-editprofile-entry.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`EP3605_ENTRY_VISIBLE=1` `EP3605_NO_AUTO_NAV=1` `EP3605_ENTRY_NAV=1` `EP3605_NO_ENTRY_VIDEO_DONE=1` `EP3605_NO_ENTRY_QUERY_FAIL=1` `EP3605_VITEST_EXIT=0` | 不完整批次无 CTA → `EP3605_ENTRY_VISIBLE=0`；渲染即调用 navigateTo → `EP3605_NO_AUTO_NAV=0`；点击未调 `/pages-weapp/face-verify/index` → `EP3605_ENTRY_NAV=0`；has_video=true/查询失败仍出 CTA → 对应 NO_ENTRY token=0 |
| R2 | weapp env；无 marker（localStorage 无 `face_capture_upload_resume_v1`）+ `/users/me` pending_review+证件照齐 + status pending `has_image=true has_video=false`；对照：marker `{videoPath:'/tmp/video-3605.mp4'}` + 同状态；`has_video=true` + 陈旧 marker | `bash scripts/verify-3605.sh r2`（vitest `edit-profile-resume-3605.test.jsx -t FV3605`） | `docs/evidence/3605/R2-faceverify-stale-panel.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FV3605_PANEL_NO_MARKER=1` `FV3605_STALE_HINT=1` `FV3605_STALE_NO_VIDEO_BTN=1` `FV3605_STALE_RECAPTURE_PHOTO_ONLY=1` `FV3605_MARKER_VIDEO_BTN=1` `FV3605_VIDEO_DONE_NO_PANEL=1` `FV3605_VITEST_EXIT=0` | 无 marker 不显示面板 → `FV3605_PANEL_NO_MARKER=0`；无失效提示 → `FV3605_STALE_HINT=0`；无路径仍出继续上传按钮 → `FV3605_STALE_NO_VIDEO_BTN=0`；缺重采/仅提交照片控件 → `FV3605_STALE_RECAPTURE_PHOTO_ONLY=0`；有路径无继续上传按钮 → `FV3605_MARKER_VIDEO_BTN=0`；has_video=true 仍出面板 → `FV3605_VIDEO_DONE_NO_PANEL=0` |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更源文件 ESLint；定向 vitest 集合（新 R1/R2 测试 + 3006/3486/3491/3314/3573/3531/3517）；fresh `dist-h5`/`dist-weapp` 构建与 wxml 探针 | `bash scripts/verify-3605.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3605/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_VITEST_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一既有套件/新测试失败 → `MOBILE_VITEST_EXIT` 非 0；ESLint 失败或 `no-undef>0` → 对应 token 非 0；H5/weapp 构建失败 → 对应 token 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 `npm run smoke`/`go test ./...` → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内 3 份真身文档 | `bash scripts/verify-3605.sh r4`（`grep -F` 命中计数，无网络无 DB） | `docs/evidence/3605/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_3605=1` `DOC_CASES_3605=1` `DOC_DIFF_3605=1` | 任一文档缺「查看实名认证进度」或失效路径口径 → 对应 token=0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3605`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{EP3605_ENTRY_VISIBLE, EP3605_NO_AUTO_NAV, EP3605_ENTRY_NAV, EP3605_NO_ENTRY_VIDEO_DONE, EP3605_NO_ENTRY_QUERY_FAIL, EP3605_VITEST_EXIT}`；R2 `{FV3605_PANEL_NO_MARKER, FV3605_STALE_HINT, FV3605_STALE_NO_VIDEO_BTN, FV3605_STALE_RECAPTURE_PHOTO_ONLY, FV3605_MARKER_VIDEO_BTN, FV3605_VIDEO_DONE_NO_PANEL, FV3605_VITEST_EXIT}`；R3 `{MOBILE_VITEST_EXIT, MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{DOC_UI_3605, DOC_CASES_3605, DOC_DIFF_3605}`。
- language：用户文案逐字断言（「查看实名认证进度」「照片已提交，动态视频尚未上传完成，可进入核身页继续上传视频或重新采集。」「实名认证上传未完成」「原视频临时文件已失效，请重新采集视频或仅提交照片。」「重新采集」「仅提交照片」）；新 pending_review 文案不得含「发起人脸识别」「重新发起」「审核未通过」。
- derived values：EP/FV/DOC 标志为布尔 1；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 断言 `[data-testid="edit-face-verify-resume-cta"]` 的宿主为 `View`（shim `div`）且文案「查看实名认证进度」；R2 断言 `[data-testid="face-verify-resume-panel"]` 在无 marker 时存在、无 `[data-testid="face-verify-resume-video"]`、有 `[data-testid="face-verify-resume-recapture"]` 与 `[data-testid="face-verify-resume-photo-only"]`。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3605.sh r1` | `docs/evidence/3605/R1-editprofile-entry.txt` | `EP3605_ENTRY_VISIBLE=1` `EP3605_NO_AUTO_NAV=1` `EP3605_ENTRY_NAV=1` `EP3605_NO_ENTRY_VIDEO_DONE=1` `EP3605_NO_ENTRY_QUERY_FAIL=1` `EP3605_VITEST_EXIT=0` | 同左 | 不完整批次无入口 `EP3605_ENTRY_VISIBLE=0` 或渲染即导航 `EP3605_NO_AUTO_NAV=0` 或点击未跳 `/pages-weapp/face-verify/index` `EP3605_ENTRY_NAV=0` 或常规/失败场景误出入口 `EP3605_NO_ENTRY_*=0` 或 vitest 失败 `EP3605_VITEST_EXIT!=0` 即 FAIL | dev |
| R2 | `bash scripts/verify-3605.sh r2` | `docs/evidence/3605/R2-faceverify-stale-panel.txt` | `FV3605_PANEL_NO_MARKER=1` `FV3605_STALE_HINT=1` `FV3605_STALE_NO_VIDEO_BTN=1` `FV3605_STALE_RECAPTURE_PHOTO_ONLY=1` `FV3605_MARKER_VIDEO_BTN=1` `FV3605_VIDEO_DONE_NO_PANEL=1` `FV3605_VITEST_EXIT=0` | 同左 | 无 marker 面板不可见 `FV3605_PANEL_NO_MARKER=0` 或缺失效提示 `FV3605_STALE_HINT=0` 或无路径仍显示继续上传 `FV3605_STALE_NO_VIDEO_BTN=0` 或缺重采/仅提交照片 `FV3605_STALE_RECAPTURE_PHOTO_ONLY=0` 或有路径无继续上传 `FV3605_MARKER_VIDEO_BTN=0` 或 has_video 仍出面板 `FV3605_VIDEO_DONE_NO_PANEL=0` 或 vitest 失败即 FAIL | dev |
| R3 | `bash scripts/verify-3605.sh r3` | `docs/evidence/3605/R3-regression-build.txt` | `MOBILE_VITEST_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | vitest 失败 `MOBILE_VITEST_EXIT!=0` 或 ESLint 失败 `MOBILE_ESLINT_EXIT!=0` 或 `no-undef>0` 或 H5/weapp 构建失败 `MOBILE_*_BUILD_EXIT!=0` 或 wxml 命中原生 HTML 标签 `WEAPP_RAW_HTML_COUNT>0` 即 FAIL | dev |
| R4 | `bash scripts/verify-3605.sh r4` | `docs/evidence/3605/R4-docs.txt` | `DOC_UI_3605=1` `DOC_CASES_3605=1` `DOC_DIFF_3605=1` | 同左 | 任一文档未写入入口或不完整 pending/无 marker 面板口径 `DOC_*=0` 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3605/R1-editprofile-entry.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3605/R2-faceverify-stale-panel.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3605/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3605/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 批次上传完整度 = `GET /api/user/face-capture/status` 的 `latest_batch.has_image/has_video`（`backend/handlers/face_capture.go:223-260`）；缺省 = 无批次；非 20000/字段缺失/非布尔 = 显式查询失败，不得猜测。② 编辑资料核身状态 = `/api/users/me` 的 `id_verify_status/id_verify_reject_reason`（`EditProfile.jsx:100-150`）。③ 导航 = 既有 `goFaceVerify`（`EditProfile.jsx:60-73`）。④ 恢复面板 = `FaceVerify.jsx:955-1008` + #3491 交互契约。⑤ 平台差异权威 = `docs/cases/h5-weapp-differences.md` A31。⑥ 核心 UI/用例文档 = `docs/spec/ui/ui.md` §2.6.2a、`docs/cases/id-photos.md`。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 `git grep -n 'edit-face-verify-resume-cta\|resumeDismissed' origin/develop -- frontend-mobile`（应 0 命中）与 `git log -1 -- frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx frontend-mobile/src/pages/FaceVerify.jsx`；若他人已落地同入口/同面板条件 → 停并按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/main.go` 用户路由；`EditProfile.jsx` 既有调用 | 刷新 `id_verify_status` / 证件照状态（只读引用，不改） |
| `GET /api/user/face-capture/status` | `backend/main.go` 人脸采集路由；`backend/handlers/face_capture.go:202-260`；`docs/spec/api/api.md:6033` | 编辑资料入口与核身页恢复判定唯一来源（消费既有响应） |
| `POST /api/user/face-capture` | `backend/main.go` 人脸采集路由；`docs/spec/api/api.md` | `继续上传视频`（既有 `batch_id` 追加）回归依赖，不改协议 |

  `bash scripts/api-endpoint-check.sh --check`（三行端点文件）：`OK=3 UNKNOWN=0 TOTAL=3`。
- **工具预检**：页面 smoke 使用 vitest + jsdom shim（`@tarojs/components` → `src/taro-shim.js`），**盲区**：不执行真实微信 `Taro.navigateTo`/相机运行时；由 R1 断言 `Taro.navigateTo` 调用参数、R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针补充；真机体验/发布复验不在本单范围。`select-checks.sh` 输出见头部；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块），记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先 Core Update 文档（R4 可随后生成）→ 改 EditProfile/FaceVerify → 新增 page-smoke 测试 → 新增 `scripts/verify-3605.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3605.sh r1 r2 r3 r4` 生成 R1–R4 产物 → 生成 `docs/evidence/3605/evidence.json` 与 `pre-ready-3605.json`（`/work` 通过 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 入口位置：放在编辑资料 `pending_review` 分支（非「我的」页），复用 `goFaceVerify`；仅不完整批次显示，常规 pending 不显示 CTA | Architect（本计划锁定，依据 #3605 期望） | 已锁定：入口 testid `edit-face-verify-resume-cta`、文案「查看实名认证进度」、不加自动跳转 | 无 |
| D2 恢复面板可见性唯一权威 = 后端 `latest_batch` 完整度；本地 marker 仅控制「继续上传视频」；marker 缺失/空路径仍显示面板 + 失效提示 + 重采/仅提交照片；查询失败不显示面板不猜测 | Architect/Owner（#3605 期望） | 已锁定，并以 Core Update 更新 ui.md/id-photos.md/A31 | 无 |
| D3 非空 `videoPath` 临时文件在真机失效时：不做文件系统探测，走既有上传失败显式 `resumeError` + 面板重试/重采/仅提交照片；点「仅提交照片」用会话内 `resumeDismissed` 关闭面板 | Architect | 已锁定：测试覆盖空/缺失路径；非空路径失效由既有失败分支展示 | 无 |
| D4 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check` | Architect | 已登记；无未知业务标签 | 无 |
| D5 不新增端点/不改后端/不建 migration；`docs/spec/api/api.md` 无需改动 | Architect | 已核对端点表 `OK=3 UNKNOWN=0` | 无 |
| D6 核心文档冲突处理：本计划 `[Core Update Required]`，先按 `## Core Update` 修订首段口径再改代码；计划前置无外部依赖 | Architect | 已锁定，文档变更纳入 Files/矩阵 R4 | 无 |

## Out of Scope

- 不改后端（`backend/handlers/face_capture.go` 等）、不改 API 响应/路由/DB 模型/迁移；`docs/spec/api/api.md` 不变。
- 不修改「我的」`Profile.jsx` 实名认证区入口（Issue 期望二选一，本单选定编辑资料页）；如后续需要「我的」页入口另立 Issue。
- 不改 H5 `FaceCaptureUploader` 上传实现、`FaceVerify` 上传/取消/看门狗/自动核身（EID）/五态派生/审核队列；不新增平台差异。
- 不实现跨会话「仅提交照片」持久化标记（后端无该字段）；`resumeDismissed` 仅当前页面会话。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）。
- 不包含预生产真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 2 个前端源码文件（EditProfile.jsx、FaceVerify.jsx）+ 1 个新 page-smoke 测试 + 1 个证据 runner + 3 份文档；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/scripts/page-smoke/edit-profile-resume-3605.test.jsx`
- `scripts/verify-3605.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`
- `docs/cases/h5-weapp-differences.md`

证据产物：

- `docs/evidence/3605/plan.md`
- `docs/evidence/3605/R1-editprofile-entry.txt`
- `docs/evidence/3605/R2-faceverify-stale-panel.txt`
- `docs/evidence/3605/R3-regression-build.txt`
- `docs/evidence/3605/R4-docs.txt`
- `docs/evidence/3605/evidence.json`
- `docs/evidence/3605/pre-ready-3605.json`


*Model: DeepSeek V4.1 Flash 1214*

