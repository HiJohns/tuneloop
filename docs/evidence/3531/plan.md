## Accepted Plan (Rev 2)

Issue: #3531 — [Follow-up][UX] 证件照上传中「发起人脸识别」仍可点击，存在反馈丢失/上传竞态风险
Checks-Index: v1

Tags: code:js, doc, frontend-ux

> **Rev 2（plan_gap 补全，验收口径/合同 token 不变）**：处理 escalation #2（`root_cause: plan_gap`）——① 将既有测试 `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` 纳入 `### Files`，允许在两 EditProfile 用例间调用 `resetIdPhotoUploadStore()` 做模块级 store 隔离（既有断言与 token 不变）；② 同步 D3 的 `initialUrl` 同步口径为「仅在 `initialUrl` 变更为新非空值且不在上传/无 pendingFile 时同步」，避免本地删除后旧 prop 回弹（`initialUrl` 未变时不覆盖本地 `url`）；③ 现状核对补记 3007 跨用例共享模块状态。R1–R5 合同行、期望 token 与负例均不变。

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,enhancement,size:S,frontend,ui" --files "frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,frontend-mobile/src/utils/idPhotoUploadStore.js,frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx,frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx,scripts/verify-3531.sh,docs/cases/id-photos.md,docs/spec/ui/ui.md,docs/evidence/3531/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-ui-interaction-check` / `i18n-scan`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `enhancement` / `size:S` / `frontend`（非任务特征标签，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。
> 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染与构建证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md`（编辑资料页证件照上传中/失败态对「发起人脸识别」CTA 的阻断与离页恢复）与用例文档 `docs/cases/id-photos.md`（上传/失败入口门禁与离页恢复口径）；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `87b503f69`）

| # | 事实 | 位置 / 依据 |
|---|---|---|
| 1 | `photoUploading` 仅在 `handleSave` 门禁中使用，`goFaceVerify` 无上传中/失败守卫，点击即跳转 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:47-50`（`goFaceVerify`）、`:176-182`（保存门禁） |
| 2 | 实名认证区在 `hasIdCardPair` 时展示「发起人脸识别」CTA（uploaded / rejected 两分支），上传中或失败未重试时仍可点击且无禁用视觉态 | `EditProfile.jsx:359-383`（两处 `onClick={goFaceVerify}` 在 `:369`、`:377`） |
| 3 | 上传状态只存在组件本地 state，页面卸载（H5 路由跳转）后旧回调 setState 丢弃；weapp 页面栈保留但上传完成/失败 toast 发生在隐藏页，返回 `useDidShow` 重取后用户看不到已保存/失败原因 | `EditProfile.jsx:39-42`、`:164-175`（`applyPhotoUploadState`）、`:145-163`（`handlePhotoChange`/`refreshIdVerifyState`）、`:145-150`（`useDidShow`） |
| 4 | `IdPhotoUploader.uploadToServer` 无 unmount abort，也无跨页面上传态同步；异步完成仍调用 `onChange` / `onUploadStateChange`，但仅传入已卸载父组件的闭包 | `frontend-mobile/src/components/IdPhotoUploader.jsx:94-143`、`:213-223` |
| 5 | `IdPhotoUploader` 的 `initialUrl` 同步只在 `!url` 时生效；离页期间上传完成、返回刷新后 prop 更新为新 URL 时不会覆盖新组件已挂载的旧 URL → 图片显示旧值 | `IdPhotoUploader.jsx:72-74` |
| 6 | 证件照区已有「证件照已保存」提示（`data-testid="edit-id-photo-saved"`）但无持久的「上传中/上传失败」提示；失败只有当时 toast 与保存门禁 toast | `EditProfile.jsx:323-325`、`IdPhotoUploader.jsx:84-90` |
| 7 | 跳转目标已注册：weapp `pages-weapp/face-verify/index`、H5 `/face-verify` | `frontend-mobile/src/app.config.ts:60,110`；`EditProfile.jsx:49-50` |
| 8 | `onUploadStateChange` 既已被 EditProfile 三槽位接入（front/back/other），`onChange` 成功先于 `reportUploadState('done')` 调用 | `EditProfile.jsx:316-333`、`IdPhotoUploader.jsx:122-135` |
| 9 | 既有 page-smoke 已覆盖保存门禁（3007）、上传刷新/面板（3486）、证件照上传链路（3160）、人脸离页恢复（3491）；无任何 CTA-上传中/离页恢复断言，无既有断言需翻转 | `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx:155-220`、`face-verify-ux-3486.test.jsx:306-420`、`id-photo-flow-3160.test.jsx` |
| 10 | 本单纯前端，无 API/DB 结构变更；用到的既有端点均为已有路由 | `EditProfile.jsx` 的 `GET /api/users/me`、`PUT /api/users/me`；`IdPhotoUploader.jsx` 的 `POST /api/user/id-photo`、`DELETE /api/user/id-photo` |
| 11 | 既有 3007 测试的 EditProfile 两个 `it` 共享同一模块实例：首个用例上传失败写入 store 的 `failures.front` 会泄漏到后续用例（Rev 1 无模块级 store 时不可见），需要用例间 `resetIdPhotoUploadStore()` 隔离，断言不改 | `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx:155-235`（两 `it` 无 store reset） |

## 变更设计

### D1 上传态跨页面保留：新增模块级 store（`frontend-mobile/src/utils/idPhotoUploadStore.js`）

- 目标：把 EditProfile 的证件照上传聚合态（`uploading` / `failures` / `saved`）从组件本地 state 提升为**模块级可订阅 store**，同一 JS 会话内的路由卸载/重挂（H5）与页面栈切换（weapp）都不丢上传结果与失败原因。
- API（纯 JS，无 React 依赖、无 storage 持久化）：
  - `getSnapshot()` → `{ uploading: { [side]: true }, failures: { [side]: message }, saved: boolean }`（返回浅拷贝，避免外部改写内部状态）；
  - `subscribe(fn)` → 订阅快照变化，返回取消订阅函数；
  - `reportUploadState(side, status, message)`：
    - 先清除该侧旧 uploading/failed；
    - `status === 'uploading'` → `uploading[side]=true`，`saved=false`；
    - `status === 'failed'` → `failures[side]=message`，`saved=false`；
    - `status === 'done'`（或其它）→ 仅清除该侧 uploading/failed（`saved` 由 `markPhotoSaved` 维护，保持现有「onChange 先于 done」时序）；
    - 每次变化通知订阅者。
  - `markPhotoSaved()` → `saved=true` 并通知（幂等）。
  - `resetIdPhotoUploadStore()` → 仅测试清理用（重置全部状态并通知）。
- **不做 unmount abort**：离页时请求继续（H5 同 SPA、weapp 页面栈），完成后旧组件闭包仍调用 `reportUploadState` / `markPhotoSaved` 写入 store（旧组件 setState 为 no-op 但 store 不丢）；返回/重挂后新 EditProfile 从 store 恢复并刷新权威数据（Decision Lock D-1）。
- 不持久化到 localStorage：覆盖「离开页面再返回」的页面级场景；杀进程/刷新整页由返回时 `GET /api/users/me` 服务端权威状态恢复（Decision Lock D-2）。

### D2 `EditProfile.jsx`：CTA 门禁 + 持久提示 + store 接线

1. **store 作为唯一聚合态来源**：
   - 删除组件内 `photoUploading` / `photoUploadFailures` / `photoSaved` 三个本地 state，改为 `useState(() => getSnapshot())` + `useEffect(() => subscribe(setPhotoState), [])`；派生出 `photoUploading` / `photoUploadFailures` / `photoSaved` 同名变量（最小化下游引用改动）。
   - `applyPhotoUploadState(side, state, message)` 改为调用 `reportUploadState(side, state, message || t('证件照上传失败，请重试'))`。
   - `handlePhotoChange(side, url)` 保留本地 URL setter 与 `refreshIdVerifyState(override)`，用 `markPhotoSaved()` 替换 `setPhotoSaved(true)`。
   - 新增「上传完成检测」effect：当上一次有 uploading 且本次 uploading 为空且 failures 为空（上传成功/删除成功）时调用 `refreshIdVerifyState()`，把离页期间完成的上传结果同步为服务端权威 `id_photo_*` / `id_verify_status` / `id_verify_reject_reason`（不覆盖姓名/昵称/手机/邮箱等未保存输入，沿用 #3486 局部刷新口径）。
2. **「发起人脸识别」CTA 门禁（`goFaceVerify`）**：
   - `Object.keys(photoUploading).length > 0` → `dialog.toast(t('证件照正在上传，请稍候'))` 并 `return`，不调用 `navigate` / `Taro.navigateTo`；
   - 否则 `Object.keys(photoUploadFailures).length > 0` → `names = failedSides.map(side => PHOTO_SIDE_LABELS[side] || side).join('、')`，`dialog.toast(t('证件照上传未成功（{names}），请重新上传后再发起人脸识别', { names }))` 并 `return`；
   - 否则按既有 H5/weapp 分支跳转。
   - 上传中或失败未重试时 CTA 视觉弱化（同一套共享 style 常量）：`opacity: 0.5`、底色 `#fef3c7`（可点击但被守卫拦截并给出中文提示，与 #3007 保存门禁交互一致）；`data-testid="edit-face-verify-cta"` 挂在两处 CTA `<View>` 上（uploaded / rejected 分支单渲染）。
3. **持久反馈（证件照区，`edit-id-photo-saved` 附近，全部使用 `t()`）**：
   - 上传中：`data-testid="edit-id-photo-uploading"`，文案 `t('证件照正在上传，请稍候')`；
   - 失败未重试：`data-testid="edit-id-photo-upload-failed"`，文案含 `t('证件照上传未成功（{names}），请重新上传后再保存', { names })` 与已记录的失败原因（`证件照上传未成功（{names}），请重新上传后再保存（{reason}）`；reason 为空时仅保留前半句）。
   - 保留既有 `data-testid="edit-id-photo-saved"` 与保存门禁文案不变（`PhotoUploadFailures` 失败时保存 toast 完全沿用 #3007 文本）。
4. 不新增原生 HTML 交互/媒体标签：CTA 仍为 Taro `<View>`/`<Text>`；无 weapp 禁区类（无 `space-y`/分数/变体/透明度类/任意值类），样式全部内联。
5. 不改变 `/users/me` 请求与保存提交字段/语义；不改其他页面。

### D3 `IdPhotoUploader.jsx`：返回后照片 URL 同步

- 调整 `initialUrl` 同步 effect（`:72-74`）：追踪上一次 `initialUrl` prop（ref），**仅当 `initialUrl` 相对上次 prop 变为新的非空值**、且与当前 `url` 不同、且当前不在 uploading 且无 `pendingFile` 时 `setUrl(initialUrl)`。`initialUrl` prop 未变化时不覆盖本地 `url`（避免本地删除/替换后旧 prop 回弹，保证既有 #3160 删除用例），同时使 H5 离页期间上传完成→返回后父组件 `refreshIdVerifyState` 拿到的新 URL 能刷新已挂载的新 uploader（修复现状 #5 的旧图残留）。
- 保持 `defer` 模式（Register/ProfileComplete）与 Checkout 既有行为不变；不加 abort（D-1）；不改上传/删除/失败文案与端点。

### D4 回归测试（新增 `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`）

统一用 jsdom + `render(` + `fireEvent` + `waitFor`（不 mock 整个 `IdPhotoUploader`，保留真实上传链路；仅 stub `global.fetch` 的 `/users/me` 与 `/api/user/id-photo` 响应），每个 `it` 用 `resetIdPhotoUploadStore()` 清理 store，证据 token 经 `process.stdout` 输出（沿用 page-smoke 约定）：

- **R1（上传中阻断，H5 + weapp）**：
  - H5：`/users/me` 返回 `id_photo_front`/`id_photo_back` 齐 + `id_verify_status='uploaded'`；选图触发 `POST /api/user/id-photo` 返回挂起 Promise；`edit-id-photo-uploading` 出现；点击 `edit-face-verify-cta` → toast 含 `证件照正在上传，请稍候`，路由仍在 EditProfile（未渲染 `/face-verify` 探针），CTA 视觉禁用（style opacity 0.5）。
  - weapp：`env.isMiniProgram=true` + spy `Taro.navigateTo`；挂起上传时点击 CTA → `navigateTo` 调用次数 0 + 同一 toast；恢复 `env.isMiniProgram` 与 spy。
- **R2（上传失败阻断 + 持久失败反馈 + 重试恢复）**：
  - 第一次选图 `POST /api/user/id-photo` 返回非 2xx/500 中文原因 → 出现 `edit-id-photo-upload-failed`（含槽位名与原因）；点击 CTA → toast 含 `证件照上传未成功`、槽位名与「请重新上传后再发起人脸识别」，不跳转；
  - 再次选图返回成功（`{code:20000,data:{url:'/uploads/media/front-3531.jpg'}}`）+ `/users/me` 刷新为新 URL → 失败提示消失、`edit-id-photo-saved` 出现；点击 CTA 成功跳到 `/face-verify` 探针（`navigate` 生效）。
- **R3（离页恢复，H5 卸载/重挂）**：
  - 启动挂起上传后卸载 EditProfile（模拟 H5 路由离开）；卸载期间 resolve 上传成功并让 `/users/me` 返回新 URL；重新挂载 EditProfile → 显示 `edit-id-photo-saved`、点击 CTA 可跳转、前证件照 `img` src 更新为新 URL（覆盖 `initialUrl` 同步修复）；上传中 CTA 不再阻断。
  - 另一用例：卸载期间上传失败 → 重挂后显示 `edit-id-photo-upload-failed`（含原因），点击 CTA 仍被阻断（toast + 不跳转），证明失败态跨卸载保留。
- **保持的既有断言**：#3007 保存门禁（`证件照上传未成功（...），请重新上传后再保存` / 上传中保存 toast）、#3486 R5 面板状态与 `edit-id-photo-saved`、#3160 上传链路与删除、#3491 人脸离页恢复全部不改。

### D4.1 既有 3007 测试的 store 隔离（Rev 2 plan_gap 补全）

- `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`：引入 `resetIdPhotoUploadStore`（`../../src/utils/idPhotoUploadStore`），在 `beforeEach`/`afterEach`（或每个 EditProfile 用例前后）调用以清理模块级 store，确保「上传失败用例」写入的 `failures.front` 不泄漏到「正常保存用例」。
- **只加测试隔离清理，不改任何断言、期望文案或输出 token**；既有 3007 token（`SAVE_BLOCKED_ON_UPLOAD_FAIL=1`、`FALSE_SUCCESS_TOAST=0`、`NORMAL_SAVE_OK=1` 等）保持不变。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md`（§2.25 / 编辑资料页实名认证区块 `:912-922` 附近） | 只描述上传后即时刷新与「证件照已保存」提示，未定义上传中/失败态对「发起人脸识别」CTA 的阻断与离页恢复 | 新增条款：① 任意证件照槽位上传中或存在失败未重试时，「发起人脸识别」CTA 置灰弱化（opacity 0.5）且点击不跳转——上传中 toast「证件照正在上传，请稍候」，失败未重试 toast「证件照上传未成功（{names}），请重新上传后再发起人脸识别」；② 证件照区持久提示 `edit-id-photo-uploading`（「证件照正在上传，请稍候」）与 `edit-id-photo-upload-failed`（「证件照上传未成功（{names}），请重新上传后再保存（{reason}）」）；③ 离开页面再返回时恢复上传中/已保存/失败态与 CTA 门禁，上传完成返回后刷新照片 URL 与 `id_verify_status`；仅上传成功且无失败时 CTA 可跳转 | 把 Issue 期望写成可判定 UI 契约，消除「上传中跳走丢反馈/竞态」 |
| `docs/cases/id-photos.md`（「人脸识别核身规则」`：383` 的「始终可用」与「编辑资料页实名认证提示」附近） | 写「发起人脸识别：**始终可用**」，与上传中/失败阻断的新口径矛盾 | 把该行改为「上传成功且无失败时始终可用；证件照上传中或失败未重试时阻断（上传中提示『证件照正在上传，请稍候』，失败提示『证件照上传未成功（…），请重新上传后再发起人脸识别』）」；新增「证件照上传中/失败入口门禁与离页恢复（#3531）」小节，记录持久提示、重试恢复、离页返回恢复、#3491 边界区分 | 用例文档与 ui.md 同批一致，避免旧「始终可用」条款与实现冲突 |

## 被翻转的既有断言

无。`frontend-mobile/scripts/page-smoke` 与 `scripts/verify-*.sh` 未发现依赖「上传中/失败时 CTA 仍可跳转」的断言；#3007/#3486/#3160/#3491 用例全部保持：保存门禁文案、`edit-id-photo-saved`、面板状态、上传/删除链路、人脸离页恢复均不改语义。既有 `id-photo-upload-3007.test.jsx` 的 `证件照上传未成功（...），请重新上传后再保存` 与 `证件照正在上传，请稍候再保存` 文本保持不变；该文件仅新增 `resetIdPhotoUploadStore()` 用例间隔离（Rev 2 D4.1），不翻转任何断言。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 上传中阻断人脸识别 CTA（H5 + weapp）+ 视觉禁用 + 持久上传提示 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/utils/idPhotoUploadStore.js`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx` | `bash scripts/verify-3531.sh r1`（vitest jsdom `render(` + `fireEvent`） | `/users/me` uploaded+正反面齐；选图后 `POST /api/user/id-photo` 挂起；点击 `edit-face-verify-cta` | mobile / jsdom `render(`（H5 + weapp） | H5/weapp 均 toast「证件照正在上传，请稍候」、不导航、无 FaceVerify 渲染、`edit-id-photo-uploading` 可见、CTA opacity 0.5；`CTA_BLOCKED_UPLOADING_H5=1` `CTA_NO_NAV_UPLOADING_H5=1` `CTA_BLOCKED_UPLOADING_WEAPP=1` `CTA_NO_NAV_UPLOADING_WEAPP=1` `CTA_DISABLED_VISUAL=1` `UPLOADING_HINT_VISIBLE=1` | `bash scripts/verify-3531.sh r1` → `docs/evidence/3531/R1-cta-block-uploading.txt` |
| R2 上传失败阻断 CTA + 持久失败反馈 + 重试成功后恢复可跳转 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/utils/idPhotoUploadStore.js`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx` | `bash scripts/verify-3531.sh r2`（vitest jsdom `render(` + `fireEvent`） | 首次上传 500 失败未重试；点击 CTA；再次选图上传成功并刷新 `/users/me` 后点击 CTA | mobile / jsdom `render(` | 失败时 `edit-id-photo-upload-failed` 可见且含槽位名+原因；CTA 点击 toast 含「证件照上传未成功」+「请重新上传后再发起人脸识别」且不跳转；重试成功（`edit-id-photo-saved` 出现）后 CTA 可跳到 `/face-verify` 探针；`CTA_BLOCKED_FAILED=1` `CTA_NO_NAV_FAILED=1` `FAILED_HINT_VISIBLE=1` `FAILED_HINT_HAS_REASON=1` `CTA_RECOVER_AFTER_RETRY=1` | `bash scripts/verify-3531.sh r2` → `docs/evidence/3531/R2-cta-block-failed-retry.txt` |
| R3 离页卸载/重挂恢复上传结果（已保存/失败）+ 返回后照片 URL 同步 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/utils/idPhotoUploadStore.js`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx` | `bash scripts/verify-3531.sh r3`（vitest jsdom `render(` + `fireEvent`） | 挂起上传 → unmount EditProfile → 卸载期间完成/失败 → 重新 render | mobile / jsdom `render(`（H5 卸载路径） | 完成分支：重挂后 `edit-id-photo-saved` 可见、CTA 可跳转、`img` src 更新为新 URL（`initialUrl` 同步）；失败分支：重挂后 `edit-id-photo-upload-failed` 可见含原因、CTA 点击仍阻断不跳转；`RESTORE_SAVED_AFTER_REMOUNT=1` `RESTORE_PHOTO_URL_SYNC=1` `RESTORE_FAILURE_AFTER_REMOUNT=1` `RESTORE_FAILURE_BLOCKS_CTA=1` | `bash scripts/verify-3531.sh r3` → `docs/evidence/3531/R3-restore-after-leave.txt` |
| R4 核心/用例文档同步（CTA 门禁、持久提示、离页恢复、旧「始终可用」条款移除） | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`scripts/verify-3531.sh` | `bash scripts/verify-3531.sh r4` | fix commit 后干净工作树 | docs（Markdown 静态断言） | ui.md 含上传中/失败 CTA 阻断与持久提示关键词「证件照正在上传，请稍候」「请重新上传后再发起人脸识别」、`edit-id-photo-uploading`、`edit-id-photo-upload-failed`；cases/id-photos.md 含 #3531 小节与「上传成功且无失败时始终可用」，旧独立行「「发起人脸识别」：**始终可用**」不再存在；`DOC_UI_3531=1` `DOC_CASES_3531=1` `DOC_OLD_ALWAYS_AVAILABLE_ABSENT=1` | `bash scripts/verify-3531.sh r4` → `docs/evidence/3531/R4-docs.txt` |
| R5 变更文件 ESLint + H5/weapp 构建（原生 HTML 控件探针）+ 既有 page-smoke 回归 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/utils/idPhotoUploadStore.js`、`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | `bash scripts/verify-3531.sh r5` | fix commit 后干净工作树（Node 22） | mobile / ESLint + Taro build + jsdom | 变更 3 个源文件 ESLint `no-undef=0` 且 exit 0；`npm run build:h5` exit 0；`npm run build:weapp` exit 0 且 `dist-weapp/**/*.wxml`（排除 base.wxml）原生 HTML 标签命中数为 0；既有 3007/3160/3486/3491 page-smoke 文件通过（3007 仅加 `resetIdPhotoUploadStore()` 用例隔离，断言不变）；`ESLINT_UNDEF=0` `ESLINT_EXIT=0` `H5_BUILD_EXIT=0` `WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `EXISTING_PAGE_SMOKE_PASS=1` | `bash scripts/verify-3531.sh r5` → `docs/evidence/3531/R5-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom；`/users/me` 返回 front/back URL + `id_verify_status=uploaded`；`POST /api/user/id-photo` 永不 resolve 的 Promise；`env.isMiniProgram` 分别 false/true；`Taro.navigateTo` spy；路由含 `/face-verify` 探针 | `bash scripts/verify-3531.sh r1`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3531/R1-cta-block-uploading.txt`（文本：provenance + token + RESULT） | `CTA_BLOCKED_UPLOADING_H5=1`；`CTA_NO_NAV_UPLOADING_H5=1`；`CTA_BLOCKED_UPLOADING_WEAPP=1`；`CTA_NO_NAV_UPLOADING_WEAPP=1`；`CTA_DISABLED_VISUAL=1`；`UPLOADING_HINT_VISIBLE=1`；末行 `RESULT: PASS` | 去掉 `goFaceVerify` 上传中守卫 → 点击后 `/face-verify` 探针渲染 / `navigateTo` 被调用，`CTA_NO_NAV_UPLOADING_H5=0`/`CTA_BLOCKED_UPLOADING_H5=0`；去掉禁用 style → `CTA_DISABLED_VISUAL=0`；去掉上传中持久提示 → `UPLOADING_HINT_VISIBLE=0` |
| R2 | jsdom；首次 `POST /api/user/id-photo` 返回 500 `{code:50015,message:'internal error'}`；第二次成功 `{code:20000,data:{url:'/uploads/media/front-3531.jpg'}}`；`/users/me` 随上传更新 URL 与 `id_verify_status`；点击 `edit-face-verify-cta` | `bash scripts/verify-3531.sh r2`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3531/R2-cta-block-failed-retry.txt` | `CTA_BLOCKED_FAILED=1`；`CTA_NO_NAV_FAILED=1`；`FAILED_HINT_VISIBLE=1`；`FAILED_HINT_HAS_REASON=1`；`CTA_RECOVER_AFTER_RETRY=1`；末行 `RESULT: PASS` | 去掉失败守卫 → 失败后仍跳转，`CTA_BLOCKED_FAILED=0`；不渲染持久失败提示 → `FAILED_HINT_VISIBLE=0`；失败态不记录原因 → `FAILED_HINT_HAS_REASON=0`；重试成功后仍阻断 → `CTA_RECOVER_AFTER_RETRY=0` |
| R3 | jsdom；挂起上传后 `view.unmount()`；卸载期间分别 resolve 成功（URL=`/uploads/media/front-3531-new.jpg`，`/users/me` 返回新 URL）/ reject 失败（500）；重新 `render(<EditProfile/>)` | `bash scripts/verify-3531.sh r3`（vitest jsdom `render(` + `fireEvent`） | `docs/evidence/3531/R3-restore-after-leave.txt` | `RESTORE_SAVED_AFTER_REMOUNT=1`；`RESTORE_PHOTO_URL_SYNC=1`；`RESTORE_FAILURE_AFTER_REMOUNT=1`；`RESTORE_FAILURE_BLOCKS_CTA=1`；末行 `RESULT: PASS` | 上传态仍只在组件本地 state（无 store）→ 重挂后无已保存/失败态，`RESTORE_SAVED_AFTER_REMOUNT=0`/`RESTORE_FAILURE_AFTER_REMOUNT=0`；不修 `initialUrl` 同步（保留仅 `!url`）→ 重挂后 `img[src]` 仍旧 URL，`RESTORE_PHOTO_URL_SYNC=0`；失败态重挂后不阻断 CTA → `RESTORE_FAILURE_BLOCKS_CTA=0` |
| R4 | 仓库内 `docs/spec/ui/ui.md` + `docs/cases/id-photos.md` 真身 + `scripts/verify-3531.sh r4` grep 检查 | `bash scripts/verify-3531.sh r4` | `docs/evidence/3531/R4-docs.txt` | `DOC_UI_3531=1`；`DOC_CASES_3531=1`；`DOC_OLD_ALWAYS_AVAILABLE_ABSENT=1`；末行 `RESULT: PASS` | 删 ui.md 新条款 → `DOC_UI_3531=0`；删 cases 新小节 → `DOC_CASES_3531=0`；保留旧「始终可用」独立行 → `DOC_OLD_ALWAYS_AVAILABLE_ABSENT=0` |
| R5 | fix commit 后干净工作树；变更 3 个前端源文件 + 新测试；既有 4 个 page-smoke 文件（3007 仅加 `resetIdPhotoUploadStore()` 隔离，断言不变） | `bash scripts/verify-3531.sh r5` | `docs/evidence/3531/R5-regression-build-lint.txt` | `ESLINT_UNDEF=0`；`ESLINT_EXIT=0`；`H5_BUILD_EXIT=0`；`WEAPP_BUILD_EXIT=0`；`WEAPP_RAW_HTML_COUNT=0`；`EXISTING_PAGE_SMOKE_PASS=1`；末行 `RESULT: PASS` | 注入未定义变量 → `ESLINT_UNDEF` 非 0；语法错误 → `H5_BUILD_EXIT`/`WEAPP_BUILD_EXIT` 非 0；在 weapp 路径加入原生 `<div>`/`<input>` → `WEAPP_RAW_HTML_COUNT` 非 0；破坏既有 suite → `EXISTING_PAGE_SMOKE_PASS=0`；删掉 3007 的 store reset 导致跨用例泄漏 → `EXISTING_PAGE_SMOKE_PASS=0` |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3531`，`dirty` 仅统计 tracked 产品文件、排除 `docs/evidence/3531` 与 `tmp`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3531` 调用 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING/补写 token 时间差 → 末行 `RESULT: FAIL`。
- **language**：用户可见文案逐字断言 `证件照正在上传，请稍候`、`证件照上传未成功（{names}），请重新上传后再发起人脸识别`（展开后含 `身份证正面`）、`证件照已保存`；所有新增文案经 `t()`（eslint `no-hardcoded-ui-string` warning 不新增硬编码 JSX 中文）。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行或 `FULL_SUITE_EXIT=` 或 `npm run smoke` 全量输出 → pre-ready P20 判红；本单无后端改动，R5 只跑定向 page-smoke 文件 4 个与单次 build。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3531.sh r1` | `docs/evidence/3531/R1-cta-block-uploading.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CTA_BLOCKED_UPLOADING_H5=1` `CTA_NO_NAV_UPLOADING_H5=1` `CTA_BLOCKED_UPLOADING_WEAPP=1` `CTA_NO_NAV_UPLOADING_WEAPP=1` `CTA_DISABLED_VISUAL=1` `UPLOADING_HINT_VISIBLE=1`（jsdom `render(` + `fireEvent`） | 6 个 token 取上述值 | 去掉上传中守卫 → `CTA_NO_NAV_UPLOADING_H5=0`/`CTA_BLOCKED_UPLOADING_H5=0`/`CTA_BLOCKED_UPLOADING_WEAPP=0`；去掉禁用样式 → `CTA_DISABLED_VISUAL=0`；去掉上传提示 → `UPLOADING_HINT_VISIBLE=0` | dev |
| R2 | `bash scripts/verify-3531.sh r2` | `docs/evidence/3531/R2-cta-block-failed-retry.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CTA_BLOCKED_FAILED=1` `CTA_NO_NAV_FAILED=1` `FAILED_HINT_VISIBLE=1` `FAILED_HINT_HAS_REASON=1` `CTA_RECOVER_AFTER_RETRY=1`（jsdom `render(` + `fireEvent`） | 5 个 token 取上述值 | 去掉失败守卫 → `CTA_BLOCKED_FAILED=0`；无持久失败提示 → `FAILED_HINT_VISIBLE=0`；无失败原因 → `FAILED_HINT_HAS_REASON=0`；重试后仍阻断 → `CTA_RECOVER_AFTER_RETRY=0` | dev |
| R3 | `bash scripts/verify-3531.sh r3` | `docs/evidence/3531/R3-restore-after-leave.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`RESTORE_SAVED_AFTER_REMOUNT=1` `RESTORE_PHOTO_URL_SYNC=1` `RESTORE_FAILURE_AFTER_REMOUNT=1` `RESTORE_FAILURE_BLOCKS_CTA=1`（jsdom `render(` + `fireEvent`） | 4 个 token 取上述值 | 无跨卸载 store → `RESTORE_SAVED_AFTER_REMOUNT=0`/`RESTORE_FAILURE_AFTER_REMOUNT=0`；不修 `initialUrl` 同步 → `RESTORE_PHOTO_URL_SYNC=0`；失败态重挂后不阻断 → `RESTORE_FAILURE_BLOCKS_CTA=0` | dev |
| R4 | `bash scripts/verify-3531.sh r4` | `docs/evidence/3531/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_3531=1` `DOC_CASES_3531=1` `DOC_OLD_ALWAYS_AVAILABLE_ABSENT=1` | 3 个 token 取上述值 | 删 ui.md 条款 → `DOC_UI_3531=0`；删 cases 小节 → `DOC_CASES_3531=0`；保留旧「始终可用」行 → `DOC_OLD_ALWAYS_AVAILABLE_ABSENT=0` | dev |
| R5 | `bash scripts/verify-3531.sh r5` | `docs/evidence/3531/R5-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ESLINT_UNDEF=0` `ESLINT_EXIT=0` `H5_BUILD_EXIT=0` `WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `EXISTING_PAGE_SMOKE_PASS=1` | 6 个 token 取上述值 | 未定义变量 → `ESLINT_UNDEF` 非 0；语法错误 → 构建 exit 非 0；weapp 路径原生 HTML → `WEAPP_RAW_HTML_COUNT` 非 0；既有 suite 回归失败 → `EXISTING_PAGE_SMOKE_PASS=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3531/R1-cta-block-uploading.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3531/R2-cta-block-failed-retry.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3531/R3-restore-after-leave.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3531/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3531/R5-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3531/pre-ready-3531.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom `render(` + `fireEvent` 真实交互（H5 + weapp） |
| R2 | render | vitest jsdom `render(` + `fireEvent` 失败/重试流程 |
| R3 | render | vitest jsdom `render(` + `fireEvent` 卸载/重挂恢复 |
| R4 | static | 文档契约 grep 断言 |
| R5 | build | ESLint + `build:h5` + `build:weapp` 原生 HTML 探针 + 既有 page-smoke 定向回归 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 编辑资料页现状 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:39-50,145-182,316-383` | 源码阅读（origin/develop） |
| 证件照上传组件现状 | `frontend-mobile/src/components/IdPhotoUploader.jsx:63-143,213-249` | 源码阅读 |
| 跳转路由 | `frontend-mobile/src/app.config.ts:60,110` | 路由存在性核对（weapp / H5 均注册 `face-verify`） |
| 既有验证面 | `frontend-mobile/vitest.config.js`（include `scripts/page-smoke/**/*.test.jsx`）、`id-photo-upload-3007.test.jsx`、`face-verify-ux-3486.test.jsx`、`id-photo-flow-3160.test.jsx`、`face-verify-resume-3491.test.jsx` | 读取用例结构；确认无旧断言需翻转 |
| 文档权威 | `docs/spec/ui/ui.md:912-922`、`docs/cases/id-photos.md:294,311,355-361,383` | 读取并定位需更新的旧「始终可用」条款 |
| 证据 runner 约定 | `scripts/verify-3491.sh`、`scripts/verify-3486.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh` | 复用 `verify_lib_provenance` / `verify_lib_finish` / `verify_lib_emit`；新 runner 必须 `source scripts/verify-lib.sh` 并 `verify_lib_finish 3531` |

**差异核对与损坏输入拒绝**

- 开工先 `git fetch origin --prune` 并确认本单三个前端源文件与 3007 测试相对 `origin/develop` 无他人同改；若已有相同修复落地 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- 既有 3007 测试只允许新增 `resetIdPhotoUploadStore()` 隔离清理；若发现需要改其断言或文案 → 走 `plan_gap` 回 Architect，不得自行翻转。
- store 状态 shape 异常（`uploading`/`failures` 非对象或 `saved` 非布尔）→ `getSnapshot` 永远返回安全默认（`{}`/`{}`/`false`），不 crash；`onUploadStateChange` 的未知 status → 仅清理该侧 uploading/failed，不误置 saved。
- 失败原因非 CJK（ASCII 原串）→ 沿用 IdPhotoUploader `describeUploadError` 兜底中文，持久提示只展示中文原因（不把 `Failed to fetch` 抛给用户）。
- 测试中 fetch stub 未匹配请求 → 回落 `global.fetch` 原实现（沿用 3007 测试写法），避免误伤 `/config` 等初始化请求。
- **工具预检**：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3531/plan.md --checklist`（若 plan.md 未落盘先 `mkdir -p docs/evidence/3531` 并复制计划）；`--lint-plan` 必须先通过；`bash -n scripts/verify-3531.sh` 语法预检；Node 22 通过 nvm 路径解析（同 `verify-3491.sh` 的 `node22_env`），缺失时 runner 返回 infra 错误而非静默 0。
- **静态扫描盲区与内联步骤**：
  - `SKIP:CHECK_NOT_SELECTED reachability`（内联：EditProfile 为 `pages-weapp/profile/edit/index.tsx` 生产入口，`goFaceVerify` 由 CTA `onClick` 触发；store 由 `onUploadStateChange` 与 `handlePhotoChange` 真实写入；R1–R3 真实渲染验证）。
  - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：失败态持久展示 + toast，不吞错；`uploadToServer` 既有 failed 分支不改）。
  - `SKIP:CHECK_NOT_SELECTED api-path-check`（内联：不新增/改 API 路径；`/users/me`、`/api/user/id-photo` 均为既有注册路由）。
  - `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/DDL/迁移变更）。
  - `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`## Core Update` + R4）。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：角色为顾客本人；入口为编辑资料页实名认证区 CTA；上传中/失败/重试成功/离页返回四态由 R1–R3 渲染覆盖）。
  - `SKIP:CHECK_NOT_SELECTED h5-weapp-differences`：本单两端用户可见行为等价（上传中/失败均阻断 CTA 并提示；离页返回均恢复已保存/失败反馈），无新增可接受平台差异；若实现发现新差异按 AGENTS.md 先补文档再改码。
  - `frontend-ui-interaction-check`：CTA 目标 `face-verify` 两平台已注册（`app.config.ts:60,110`）；可见性仅按 `faceVerified` / `hasIdCardPair` / `idVerifyStatus` 既有条件，不引入角色分支；新增样式全部内联，无 weapp 禁区类。
  - `i18n-scan`：新增用户文案全部走既有 `t()`（`EditProfile.jsx` 已 import `t`），不新增硬编码 JSX 中文；不新增语言分支/机器名泄漏。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 方案取「阻断 CTA + 离页恢复」，不做 unmount abort | Architect（本单） | Issue 期望明确允许「CTA 禁用/点击提示」与「返回后恢复上传结果」；abort 无法回收服务端已落盘结果且丢失反馈；保留请求并在完成后写 store 可两端覆盖（H5 卸载闭包仍可写 store，weapp 页面栈本就在） | 若审计要求离页必须 abort → 范围变更回 `/analyze`（会影响 R3 语义与 `IdPhotoUploader` 卸载逻辑） |
| D-2 store 用模块级内存，不写 localStorage | Architect（本单） | 本单覆盖「离开页面/返回」；整页刷新/杀进程后以服务端 `/users/me` 为准（照片已持久化，只是无「已保存」瞬时提示）；引入 storage marker 会与 #3491 的 `face_capture_upload_resume_v1` 概念混淆 | 若要求整页刷新也恢复瞬时提示 → 另立 Issue（当前 non-blocking） |
| D-3 失败「未重试」也阻断 CTA（不只上传中） | Architect（本单） | Issue 期望明确「或存在失败未重试时」；避免带着失败替换照进入核身导致旧照/竞态；重试成功后自动解除 | 若产品改为仅上传中阻断 → 修改 `goFaceVerify` 第二分支与 R2 预期（需回 Architect） |
| D-4 失败/上传中持久提示文案 + 「发起人脸识别」防重复（保存 toast 原文不变） | Architect（本单） | 失败提示区分「保存」与「发起人脸识别」后缀；已有 #3007 保存门禁断言保持不变 | 若审计要求复用同一句 → 会破坏 #3007 断言，需同步翻转并说明 |
| D-5 不新增/修改后端端点、无 migration | Architect（本单） | 服务端上传/删除/用户查询已立即持久化（#3486）；纯前端交互修复 | 若需后端状态同步 → 超出本单，回 Architect |
| D-6 UI 验证用真实渲染（jsdom `render(` + `fireEvent`），不做静态源码替代 | Architect（本单） | `frontend-mobile` 已有 vitest/jsdom 栈；沿用 #3486/#3491 先例；R1–R3 均为 render 证据 | 若无法渲染 → 按 #123 heavy Probe，不得改用 grep 源码当 UI 证据 |
| D-7 weapp 构建 + 原生 HTML 探针纳入 R5 | Architect（本单） | AGENTS.md 前端流程可达性硬要求（weapp 可达路径不得含原生 HTML 交互/媒体标签）；本单改动 weapp 可达的 `EditProfile.jsx` | 若 CI/环境无法 build:weapp → 记录 infra 错误并回 Architect，不得静默跳过 |
| D-8 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 page-smoke 与构建 | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-9 未知标签说明 | Architect（本单） | `WARN:CHECK_UNKNOWN_TAG status:todo/enhancement/size:S/frontend` 为流程/规模/框架标签，非任务特征；实际任务特征为 `code:js` / `frontend-ux` / `doc`，已选模块 5 个（baseline 3 + frontend-ui-interaction-check + i18n-scan） | 不阻塞；若后续新增标签按 selector 重选模块 |

## Out of Scope

- **#3491 人脸视频上传离页恢复/进度/取消**（`FaceVerify.jsx`、`FaceCaptureUploader.jsx`、`face_capture.go`）：不改，仅保持其既有行为与测试通过；本单只覆盖证件照上传与「发起人脸识别」入口交互。
- **注册页/资料完善/结算页 `IdPhotoUploader` 调用方**（`Register.jsx`、`ProfileComplete.jsx`、`Checkout.jsx`/`pages-weapp/Checkout.jsx`）：不接入 store；`IdPhotoUploader` 仅做 `initialUrl` 同步修复，`defer`/`sessionUpload`/`beforeUpload` 行为不变。
- **保存按钮门禁语义与既有文案**（#3007）：不改；仍为「保存」点击时 toast 阻断，不改按钮态；#3007 测试仅加 `resetIdPhotoUploadStore()` 用例隔离，不改任何断言。
- **后端/API/DB/迁移/新增端点**：不改；不新增状态字段、不改 `/users/me` 响应。
- **真机/预生产观感与 Ops 回评**：本单以 jsdom + `build:weapp` 探针验证；真机复核按 ops-followup 流程，不在本单创建 bare `waitForConfirm` Issue。
- **整页刷新/杀进程后的瞬时「已保存/失败」提示恢复**（模块级 store 不持久化到 localStorage，D-2）。
- **全量 `npm run smoke` / 全量 `go test ./...`**：由 Gate-Board #2450 批次 gate 承担（D-8）。

### Workload

- Size: S
- Basis: 前端 3 源文件（新增 store + EditProfile + IdPhotoUploader）+ 1 个新 page-smoke 测试 + 既有 3007 测试加 store 隔离清理（断言不变）+ 1 个证据 runner + 2 份文档；5 条合同行（3 render + 1 static + 1 build）；无后端/迁移/新端点/新依赖
- Confidence: high

## Dependencies

- none（无前置 Issue；不拆分：上传中/失败门禁与离页恢复共用同一份上传态 store 与同一 `goFaceVerify` 守卫，属单一交互面，拆开会产生「门禁已加但离页仍丢反馈」的中间态）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 page-smoke + ESLint + `build:h5`/`build:weapp`；全量 `npm run smoke` / 全量套件由 Gate-Board #2450 波次承担。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/utils/idPhotoUploadStore.js`（新增模块级上传态 store）
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`（新增 render 级测试）
- `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`（仅新增 `resetIdPhotoUploadStore()` 用例间 store 清理，断言/token 不变）
- `scripts/verify-3531.sh`（新增证据 runner，`source scripts/verify-lib.sh`，r1–r5）
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

证据与簿记：

- `docs/evidence/3531/plan.md`
- `docs/evidence/3531/R1-cta-block-uploading.txt`
- `docs/evidence/3531/R2-cta-block-failed-retry.txt`
- `docs/evidence/3531/R3-restore-after-leave.txt`
- `docs/evidence/3531/R4-docs.txt`
- `docs/evidence/3531/R5-regression-build-lint.txt`
- `docs/evidence/3531/evidence.json`
- `docs/evidence/3531/pre-ready-3531.json`

## Replay Availability

- 本单证据全部为**仓库内可复跑**的 vitest/jsdom 渲染用例（`frontend-mobile/scripts/page-smoke/id-photo-face-cta-3531.test.jsx`）、文档 grep 与 Node 22 构建/ESLint；不需要 session / `.rpt` / `.dat` 回放，不依赖真机或外部服务。执行者与审计员共用同一仓库/fixture（fetch stub 内联于测试，可读且确定性）；产物为文本（每文件 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘会 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5; do bash scripts/verify-3531.sh $r; done; done`。
- heavy 命令（vitest / eslint / build:h5 / build:weapp）经 `heavy-run.sh`（host 锁只覆盖单条命令）；fixture 为 jsdom + fetch stub，不触碰任何开发/预生产数据库。

*Model: deepseek/deepseek-flash*


