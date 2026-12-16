## Accepted Plan (Rev 1)

Issue: #3548 — [Follow-up][UX] PC 实名审核队列同一用户两条待审未明确区分「实名核身审核」与「第二证件复审」
Checks-Index: v1

Tags: code:go, code:js, doc, frontend-ux

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,enhancement,size:M" --files "backend/handlers/face_review.go,backend/handlers/face_review_kind_3548_test.go,frontend-pc/src/utils/faceReviewKind.js,frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/tests/faceReviewKind.test.mjs,scripts/verify-3548.sh,scripts/verify-3548.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md,docs/evidence/3548/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `enhancement` / `size:M`（流程/规模标签，非任务特征，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 Go 测试证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（`GET /api/admin/face-review/queue` 的 `id_photos` 按 `kind` 分组语义）与 `docs/spec/ui/ui.md`（PC 审核队列审核类型列 / 弹窗标题 / 照片分组），以及用例文档 `docs/cases/id-photos.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `aac8d8a08`）

| # | 事实 | 位置 / 依据 |
|---|---|---|
| 1 | `GET /api/admin/face-review/queue` 每条队列项都有 `kind`（`registration` / `second_doc` / `identity`），但 `id_photos` 把用户的 `id_photo_front` / `id_photo_back` / `id_photo_other` 三张无条件塞进同一个数组，不区分批次类型 | `backend/handlers/face_review.go:157-170`（`IDPhotos` 拼接）、`:36-50`（`faceReviewItem` 含 `Kind` 字段） |
| 2 | `second_doc` 复审批次弹窗 `IDPhotoCompare variant="second_doc"` 会把 `record.id_photos` 中全部三张（身份证正/反 + 第二证件）都标成「第二证件照（1/2/3）」，与注册核身照片混淆 | `frontend-pc/src/components/FaceReviewModals.jsx:29-55`（`IDPhotoCompare`）、`:221-225`（second_doc 分支传 `variant="second_doc"`） |
| 3 | 通过弹窗标题对两类批次都叫「通过核身申请」；second_doc 仅正文里提「第二证件复审」，行级/标题级区分弱 | `frontend-pc/src/components/FaceReviewModals.jsx:115`（`title="通过核身申请"`）、`:221-223`；驳回弹窗 `:300`（`title="驳回核身申请"`） |
| 4 | 队列页没有独立「审核类型」列；`kind=second_doc` 只在证件照片区域带一个小 Tag，`registration` 无标签 | `frontend-pc/src/pages/admin/face-review/index.jsx:134-170`（用户列 + 证件照片列），`:164-168`（仅 `kind !== 'registration'` 才显示 Tag） |
| 5 | 既有 `faceReviewKindLabel(kind)` 词表为 `identity`→「身份证复审」、`second_doc`→「第二证件复审」、其余→「注册核身」；`frontend-pc/tests/faceReviewKind.test.mjs` 与 `scripts/verify-3166.sh r5` 依赖该真值表与页面接线计数（当前 `index.jsx` 中 `faceReviewKindLabel(` 出现 2 次：照片列 Tag + 历史列「批次」） | `frontend-pc/src/utils/faceReviewKind.js:1-8`、`frontend-pc/tests/faceReviewKind.test.mjs:1-20`、`scripts/verify-3166.sh:257-290` |
| 6 | 既有 Modal 真实 DOM 证据夹具 `verify-3298.mjs` 直接传 `record.id_photos`（registration=['front','back']；second_doc=['other']），`verify-3519.mjs` 传 registration=['front','back']；它们通过 esbuild 打包真实 `FaceReviewModals` + headless Chromium 驱动 | `scripts/verify-3298.mjs:47-79,220-330`、`scripts/verify-3519.mjs:39-70,375-430` |
| 7 | `frontend-pc` 无 jsdom/vitest；页面级 DOM 证据沿用 `scripts/verify-3519.mjs` 的 esbuild + headless Chromium + fetch stub + `MemoryRouter` 方式 | `frontend-pc/package.json:1-60`（仅 vite/eslint）、`scripts/verify-3519.mjs:490-560`（`MemoryRouter` 渲染页面） |
| 8 | `docs/spec/api/api.md` 的队列说明写「关联用户证件照三张 + 自拍素材 URL」；`docs/spec/ui/ui.md` §2.6.2c / §2.21.2 未定义独立审核类型列、按类型照片分组与按类型弹窗标题；`docs/cases/id-photos.md` 仅记 `kind` 词表，未记两类批次同屏区分 | `docs/spec/api/api.md:5930-5965`、`docs/spec/ui/ui.md:1063-1082,1939-1945`、`docs/cases/id-photos.md:506-512` |
| 9 | 既有路由已注册且本单不改路由：`GET /api/admin/face-review/queue`（审核队列）、`POST /api/admin/face-review/:batchId`（审核提交）；无新增/改路径 | `backend/main.go:381-385`；端点表校验见 Input Truth |
| 10 | 本单只改“队列返回的 `id_photos` 按 kind 分组”的响应内容与 PC 展示层；`id_photos` 仍是 `[]string`，形状不变，前端既有 `record.id_photos` 读取路径与 #3298/#3519 夹具兼容（backend 在读取时按 `users` 现有列和 `batch.kind` 计算，无 DB 迁移、无历史数据回填） | `backend/handlers/face_review.go:157-170`；`frontend-pc/src/components/FaceReviewModals.jsx:128,223` |

## 变更设计

### D1 后端队列照片按批次类型分组（`backend/handlers/face_review.go`）

- 在 `Queue` 组装 `faceReviewItem` 时按 `b.Kind` 分组 `IDPhotos`：
  - `b.Kind == "second_doc"`：**仅**返回第二证件照（`user.IdPhotoOther`，为空则 `id_photos` 为 `[]`）；不返回 `id_photo_front` / `id_photo_back`。
  - 其它（`registration` / `identity` / 历史空值或未知值）：**仅**返回身份证正面/反面（`user.IdPhotoFront`、`user.IdPhotoBack`，按正面→反面顺序，缺省省略）；不返回 `id_photo_other`。
- 保留既有 `resolveSelfieURL` 归一化/签名逻辑；URL 仍为字符串数组，不新增/删除 JSON 字段（`kind` 已在响应中返回）。
- 不改 `UserBatches`、`History`、`Review`、`approve`/`reject` 载荷校验与通知逻辑；不改 DB 模型/迁移。
- 辅助函数可选：`:triereviewPhotosForKind(kind, front, back, other)` 或直接在循环内 `if b.Kind == "second_doc" { ... } else { ... }`，保持小函数、显式 nil 判断。

### D2 PC 审核队列行级「审核类型」列与照片分组展示（`frontend-pc/src/pages/admin/face-review/index.jsx`）

- 在 `columns` 中新增独立列（置于「用户」之后、「证件照片」之前），标题 `审核类型`：
  - 渲染 `<Tag color={...} data-testid="queue-kind-label">{faceReviewQueueLabel(record.kind)}</Tag>`；
  - 文案：`registration`/缺省 → `实名核身审核（身份证+人脸）`；`second_doc` → `第二证件复审（仅第二证件照）`；`identity` → `身份证复审（身份证正反面）`；
  - Tag color 由既有 `faceReviewKindLabel(record.kind)` 的自然词表映射（`第二证件复审`→`blue`、`身份证复审`→`purple`），保留 `index.jsx` 中 `faceReviewKindLabel(` 两处接线（本列 1 处 + 历史列「批次」1 处），满足 #3166 R5 既有 `KIND_PAGE_WIRED=2` 断言，不引入硬编码二分。
- 移除证件照片列中原有 `kind !== 'registration'` 小 Tag（区分信息已提升到独立列）；保留 `第二证件未认证/已认证` 业务 Tag。
- 证件照片列 `<Space data-testid="queue-id-photos">` 直接渲染后端按 kind 分组后的 `record.id_photos`（registration/identity 2 张正面/反面，second_doc 1 张第二证件照）；不新增前端二次过滤（后端是分组唯一权威，避免已有 #3298/#3519 夹具失真）。
- 自拍照片/自拍视频列：对 `kind === 'second_doc'` 显示 `<Text type="secondary">不适用</Text>`，其余沿用既有照片/视频渲染与 `无` 文案（不改变视频预览逻辑）。
- 弹窗继续传 `record={approving}` / `record={reviewing}`，无需改载荷与 API 调用；不新增/改任何 API 路径。

### D3 PC 弹窗标题/类型标识/照片标签一致（`frontend-pc/src/components/FaceReviewModals.jsx`）

- 从 `../utils/faceReviewKind` 引入标题/队列标签纯函数：
  - 通过弹窗 `title={faceReviewApproveTitle(record)}`：`second_doc` → `通过第二证件复审`；`identity` → `通过身份证复审`；`registration`/缺省 → `通过实名核身审核`；不再出现「通过核身申请」。
  - 驳回弹窗 `title={faceReviewRejectTitle(record)}`：`second_doc` → `驳回第二证件复审`；`identity` → `驳回身份证复审`；`registration`/缺省 → `驳回实名核身审核`；不再出现「驳回核身申请」。
  - 两个弹窗内容顶部各有类型标识 `<Tag data-testid="approve-kind-label">` / `<Tag data-testid="reject-kind-label">` 显示 `faceReviewQueueLabel(record && record.kind)`（null/缺省安全返回 registration 文案）。
- `IDPhotoCompare` 标签逻辑保持：非 second_doc 按顺序标「证件照正面」「证件照反面」（后端已保证仅正面/反面 2 张）；`second_doc` 把仅有的一张标「第二证件照」（多张兼容后缀，但正常只 1 张）。
- 不改 `FaceReviewApproveModal` 的姓名确认门、5 项实名输入/摘要、载荷生成、禁用逻辑与 `FaceReviewRejectModal` 的结构化驳回门；不改 `faceReviewCheck.js` 语义。
- `FaceReviewPage` 现有 `title="实名核身审核"` 卡片标题可保留（审核队列总标题），不改路由与菜单。

### D4 纯函数与测试扩展（`frontend-pc/src/utils/faceReviewKind.js`、`frontend-pc/tests/faceReviewKind.test.mjs`、新后端测试）

- `frontend-pc/src/utils/faceReviewKind.js`（在 `faceReviewKindLabel` 保持既有返回不变的前提下新增）：
  - `faceReviewQueueLabel(kind)`：`identity` → `身份证复审（身份证正反面）`；`second_doc` → `第二证件复审（仅第二证件照）`；其余/空 → `实名核身审核（身份证+人脸）`。
  - `faceReviewApproveTitle(record)` / `faceReviewRejectTitle(record)`：按 `record?.kind` 返回上述中文标题，`record` 为 null/空按 registration 处理。
- `frontend-pc/tests/faceReviewKind.test.mjs`：保留既有 3 个 `KIND_*` 输出 token 与断言不变（`verify-3166.sh r5` 继续通过），新增对 `faceReviewQueueLabel`（3 类 + 空/未知）与 `faceReviewApproveTitle`/`faceReviewRejectTitle`（registration / second_doc / identity / null 安全）的 `node --test` 断言。
- 新增 `backend/handlers/face_review_kind_3548_test.go`：使用 `testfixtures.SetupTestDB(t)`（不自建连接/DDL/TRUNCATE），创建同一用户 + 两条 pending 批次（`registration` 与 `second_doc`，同用户同时有 front/back/other 三张照片 URL），调用 `GET /api/admin/face-review/queue`，断言：
  - 返回恰好两条同用户记录，`kind` 分别为 `registration` / `second_doc`；
  - registration 的 `id_photos` 恰为 `[front, back]`（2 张，不含 other）；
  - second_doc 的 `id_photos` 恰为 `[other]`（1 张，不含 front/back）；
  - 测试通过 `t.Logf` 输出合同 token（`R1_REG_PHOTOS=` 等），供 `scripts/verify-3548.sh r1` 采集；负例断言（若仍返回 3 张则长度断言失败，token 变 3/0）。

### D5 证据 runner 与真实 DOM harness（新增 `scripts/verify-3548.sh`、`scripts/verify-3548.mjs`）

- `scripts/verify-3548.sh`：支持 `r1|r2|r3|r4`；开头 `source scripts/verify-lib.sh`，每行先 `verify_lib_provenance 3548`，末尾 `verify_lib_finish 3548` 对账合同 token，产物仅写 `docs/evidence/3548/R*.txt`；重命令经 `heavy-run.sh --scope host`（单条命令持锁，不包住整批）。
  - `r1`：调用 `frontend-pc` 同款 Go 测试环境变量（`POSTGRES_HOST/PORT/USER/PASSWORD`、`TUNELOOP_TEST_DB=tuneloop_test_3548`、`GIN_MODE=release` 等），`cd backend && go test ./handlers -run '^TestFaceReviewQueueKindPhotos3548$' -v -count=1 -timeout 10m`，`go-test-guard.sh` 校验确实跑了用例；从测试日志采集 `R1_REG_PHOTOS` / `R1_SECOND_PHOTOS` / `R1_REG_NO_OTHER` / `R1_SECOND_ONLY_OTHER` / `R1_SAME_USER_TWO_ROWS` / `R1_GO_TEST_EXIT` 并断言期望值。
  - `r2`：Node 22 `node scripts/verify-3548.mjs page`（esbuild 打包真实 `FaceReviewPage` + antd + `MemoryRouter`，headless Chromium 渲染并点击行内「通过」/「驳回」按钮；fetch stub 返回同用户 `registration`（front/back 2 张）+ `second_doc`（other 1 张）两条 pending）；采集 `R2_*` token 并断言。Chromium 缺失 exit 2 基础设施错误，不得当 PASS。
  - `r3`：静态断言 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/id-photos.md` 含 #3548 新口径关键词，且旧句「关联用户证件照三张」与 UI 旧通用标题不再出现；采集 `R3_*` token。
  - `r4`：Node 22 跑 `node --test frontend-pc/tests/faceReviewKind.test.mjs` 与 `frontend-pc/tests/faceReviewCheck-3298.test.mjs`；ESLint（`frontend-pc/node_modules/eslint/bin/eslint.js`，对 3 个改动源文件，统计 `no-undef` 与退出码）；`cd backend && go build ./...`；`cd frontend-pc && vite build`；静态 grep 页面 `faceReviewKindLabel(` 接线计数=2；采集 `R4_*` token。
- `scripts/verify-3548.mjs`：沿用 `verify-3298.mjs` / `verify-3519.mjs` 的 esbuild + Chromium 结构（`--dump-dom` + base64 result node；`VERIFY_OUT` 写 JSON 测量值）。页面模式断言：
  1. 队列渲染同用户两条行：一条含「审核类型」标签「实名核身审核（身份证+人脸）」，另一条含「第二证件复审（仅第二证件照）」；两行文本与标签值不同（`ROW_KIND_DISTINCT=1`）。
  2. 注册核身行的 `[data-testid="queue-id-photos"] img` 数量 = 2；第二证件复审行 = 1。
  3. 点击第二证件复审行「通过」：弹窗标题含「通过第二证件复审」且不含「通过核身申请」「驳回核身申请」；弹窗类型标签含「第二证件复审（仅第二证件照）」；`[data-testid="id-photo-compare"]` 仅 1 张图且文本含「第二证件照」、不含「证件照正面/反面」。
  4. 取消后点击注册核身行「通过」：弹窗标题含「通过实名核身审核」；类型标签含「实名核身审核（身份证+人脸）」；照片 2 张且分别标「证件照正面」「证件照反面」。
  5. 取消后点击第二证件复审行「驳回」：弹窗标题含「驳回第二证件复审」且不含「驳回核身申请」；类型标签含「第二证件复审（仅第二证件照）」。
  6. 全程收集 `window.error` / unhandledrejection 计数 = 0；旧通用标题在打开的弹窗文本中命中数 = 0。
  7. 夹具严格模拟后端分组后的响应（registration 只含 front/back，second_doc 只含 other），真实页面入口为 `frontend-pc/src/pages/admin/face-review/index.jsx`（经 `MemoryRouter` 挂载），不 mock 页面组件、不只能 grep 源码替代渲染。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`GET /api/admin/face-review/queue` 章节 `:5930-5965` 附近） | 说明写「待审核批次 + 关联用户证件照三张 + 自拍素材 URL」，响应样例把 front/back/other 混入同一 `id_photos` 数组；未定义按 kind 分组 | 说明改为「按批次 kind 分组的证件照 + 自拍素材 URL」；新增「**证件照分组（#3548）**：审核队列的 `id_photos` 按批次 `kind` 返回——`registration` / `identity` 仅返回身份证正面/反面（`id_photo_front` / `id_photo_back`），`second_doc` 仅返回第二证件照（`id_photo_other`），不再把三张混入同一数组。」；示例注释分别给出 registration 两条与 second_doc 一条；保留隐私边界与 #3519 口径 | 外部契约语义变化（同一字段内容按类型分组），前端/审计与调用方必须以文档为唯一权威，消除「三张混入」旧描述 |
| `docs/spec/ui/ui.md`（§2.6.2c `:1063-1082` 与 §2.21.2 `:1939-1945`） | 只描述待审核列表/弹窗有证件照与自拍，§2.21.2 仅说「按 kind 分开展示」未定义行级类型标签、按类型照片分组与弹窗标题 | §2.6.2c 新增「**审核类型（#3548）**」条款：独立「审核类型」列——`registration` →「实名核身审核（身份证+人脸）」、`second_doc` →「第二证件复审（仅第二证件照）」、`identity` →「身份证复审（身份证正反面）」；证件照片按类型分组（注册核身/身份证复审仅身份证正面/反面 + 自拍素材，`second_doc` 仅第二证件照）；通过/驳回弹窗标题随类型变化（`second_doc` 为「通过第二证件复审」/「驳回第二证件复审」，注册核身为「通过实名核身审核」/「驳回实名核身审核」），弹窗内展示审核类型标签，不再对 `second_doc` 使用「通过核身申请」，`second_doc` 照片标签仅「第二证件照」。§2.21.2 补一行同口径引用 #3548，并明确同用户 registration/second_doc 两条 pending 可一眼区分 | 把 Issue 期望写成可判定 UI 契约，消除审核员「是你说了我才知道在审核什么」 |
| `docs/cases/id-photos.md`（§审核端 / `kind` 词表 `:506-512` 附近） | 只列出 `kind` 词表与批次独立审结，未描述审核队列如何区分两条同用户待审与照片分组 | 新增「**审核队列类型区分与照片分组（#3548）**」小节：同用户 `registration` 与 `second_doc` 两条 pending 同时存在时，PC 审核队列独立「审核类型」列显示「实名核身审核（身份证+人脸）」/「第二证件复审（仅第二证件照）」（`identity` 显示「身份证复审（身份证正反面）」）；`GET /api/admin/face-review/queue` 的 `id_photos` 按 `kind` 分组——`registration`/`identity` 只返回身份证正面/反面，`second_doc` 只返回第二证件照；弹窗标题随类型变化（`second_doc`：「通过第二证件复审」/「驳回第二证件复审」），弹窗内展示审核类型标签，不再显示「通过核身申请」 | 用例文档覆盖 Owner 复测路径（同用户两条待审）与可判定期望，防止回归 |

## 被翻转的既有断言

无既有断言翻转。`frontend-pc/tests/faceReviewKind.test.mjs` 既有 `KIND_IDENTITY_LABEL` / `KIND_SECOND_DOC_LABEL` / `KIND_DEFAULT_LABEL` 断言与 token 保持原样（`faceReviewKindLabel` 返回值不变）；`scripts/verify-3166.sh r5` 依赖的页面 `faceReviewKindLabel(` 接线计数保持 2（移除照片列旧 Tag 后由新「审核类型」列的 color 映射调用 + 历史列保留，正好 2）；`scripts/verify-3298.mjs` 的 registration=['front','back']、second_doc=['other'] 夹具与载荷断言保持；`scripts/verify-3519.mjs` 的 registration 夹具、5 项输入/摘要/禁用门保持；后端既有 `face_review_1791_test.go` 的 `id_photos` 单张 front 断言保持（registration 仍返回 front）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端队列按 kind 分组证件照（registration→front/back；second_doc→other）+ 同用户两条 pending 共存 | `backend/handlers/face_review.go`、`backend/handlers/face_review_kind_3548_test.go` | `bash scripts/verify-3548.sh r1`（`GET /api/admin/face-review/queue` handler 级测试） | 同一用户存在 `registration` + `second_doc` 两条 pending 批次，且 front/back/other 三张照片齐备 | backend Go handler / testfixtures PostgreSQL | registration 的 `id_photos` 恰为 `[front, back]`（2 张、无 other）；second_doc 的 `id_photos` 恰为 `[other]`（1 张、无 front/back）；返回两条同用户记录；Go 测试 exit 0 | `bash scripts/verify-3548.sh r1` → `docs/evidence/3548/R1-queue-photo-grouping.txt` |
| R2 PC 审核队列行级审核类型标签 + 弹窗标题/类型标识 + 照片分组标签（真实 DOM 渲染与点击） | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewKind.js`、`scripts/verify-3548.mjs` | `bash scripts/verify-3548.sh r2`（esbuild 打包真实页面/弹窗 + headless Chromium `MemoryRouter` + fetch stub） | 同用户 `registration`（id_photos front/back）与 `second_doc`（id_photos other）两条 pending；点击各自「通过」/「驳回」 | PC / Chromium 真实 DOM（`frontend-pc` 生产页面入口 `/face-review`） | 两行审核类型标签分别为「实名核身审核（身份证+人脸）」「第二证件复审（仅第二证件照）」且可区分；registration 照片 2 张、second_doc 1 张；second_doc 通过标题「通过第二证件复审」、照片标签仅「第二证件照」；registration 通过标题「通过实名核身审核」、照片标签「证件照正面/反面」；second_doc 驳回标题「驳回第二证件复审」；弹窗类型标签正确；「通过核身申请」/「驳回核身申请」零命中；`R2_RENDER_ERRORS=0` | `bash scripts/verify-3548.sh r2` → `docs/evidence/3548/R2-pc-kind-ui.txt` |
| R3 核心/用例文档同步（api.md 分组语义、ui.md 类型列/弹窗标题/照片分组、id-photos.md 用例） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3548.sh r3` | fix commit 后干净工作树 | docs（Markdown 静态断言） | 三份文档含 #3548 关键词：「实名核身审核（身份证+人脸）」「第二证件复审（仅第二证件照）」「通过第二证件复审」「通过实名核身审核」「仅返回第二证件照」等；api.md 不再含「关联用户证件照三张」；ui.md 不再含旧「通过核身申请」 | `bash scripts/verify-3548.sh r3` → `docs/evidence/3548/R3-docs.txt` |
| R4 纯函数真值表 + 既有 3298 测试 + Go/PC 构建 + 变更文件 ESLint + kind 接线计数回归 | `frontend-pc/tests/faceReviewKind.test.mjs`、`frontend-pc/src/utils/faceReviewKind.js`、`backend/handlers/face_review.go`、`scripts/verify-3548.sh` | `bash scripts/verify-3548.sh r4` | fix commit 后干净工作树（Node 22；Go 构建；Vite build） | backend build + PC ESLint/build + Node tests | `faceReviewKind.test.mjs` 与 `faceReviewCheck-3298.test.mjs` exit 0；ESLint 3 个改动源文件 `no-undef=0` 且 exit 0；`go build ./...` exit 0；PC `vite build` exit 0；kind 接线计数=2 | `bash scripts/verify-3548.sh r4` → `docs/evidence/3548/R4-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 同一用户 + 两条 pending 批次（`registration`、`second_doc`）且 `IdPhotoFront/Back/Other` 三张均非空；使用 `testfixtures.SetupTestDB` 真实测试库 | `bash scripts/verify-3548.sh r1`（`FaceReviewHandler.Queue` 经 `GET /api/admin/face-review/queue` handler 入口） | `docs/evidence/3548/R1-queue-photo-grouping.txt`（文本：provenance + token + RESULT） | `R1_REG_PHOTOS=2`；`R1_SECOND_PHOTOS=1`；`R1_REG_NO_OTHER=1`；`R1_SECOND_ONLY_OTHER=1`；`R1_SAME_USER_TWO_ROWS=1`；`R1_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 恢复旧的 front/back/other 三张混入拼接 → registration/second_doc `id_photos` 长度均为 3，`R1_REG_PHOTOS=3`/`R1_SECOND_PHOTOS=3`/`R1_REG_NO_OTHER=0`/`R1_SECOND_ONLY_OTHER=0`，测试断言失败 |
| R2 | esbuild 打包真实 `FaceReviewPage` + `FaceReviewModals` + `MemoryRouter`；fetch stub 返回 `total=2` 队列：`registration`（id_photos=[front,back], selfie_urls=[selfie.jpg]）与 `second_doc`（id_photos=[other], selfie_urls=[]），同一 user_id/user_name；点击行内按钮并读取真实 DOM | `bash scripts/verify-3548.sh r2`（`node scripts/verify-3548.mjs page` → headless Chromium 渲染 `/face-review` 生产页面组件） | `docs/evidence/3548/R2-pc-kind-ui.txt` | `R2_ROW_KIND_DISTINCT=1`；`R2_REG_ROW_LABEL_OK=1`；`R2_SECOND_ROW_LABEL_OK=1`；`R2_REG_ROW_PHOTOS=2`；`R2_SECOND_ROW_PHOTOS=1`；`R2_APPROVE_SECOND_TITLE_OK=1`；`R2_APPROVE_SECOND_PHOTO_LABELS_OK=1`；`R2_APPROVE_REG_TITLE_OK=1`；`R2_APPROVE_REG_PHOTO_LABELS_OK=1`；`R2_REJECT_SECOND_TITLE_OK=1`；`R2_APPROVE_KIND_LABEL_OK=1`；`R2_GENERIC_TITLE_ABSENT=1`；`R2_RENDER_ERRORS=0`；末行 `RESULT: PASS` | 去掉第二证件标签/标题分支（统一显示「注册核身」「通过核身申请」）→ `R2_SECOND_ROW_LABEL_OK=0`/`R2_APPROVE_SECOND_TITLE_OK=0`/`R2_REJECT_SECOND_TITLE_OK=0`/`R2_GENERIC_TITLE_ABSENT=0`；后端未按 kind 分组（三张全塞入）→ `R2_REG_ROW_PHOTOS=3`/`R2_SECOND_ROW_PHOTOS=3`/`R2_APPROVE_SECOND_PHOTO_LABELS_OK=0`；弹窗不显示类型标识 → `R2_APPROVE_KIND_LABEL_OK=0` |
| R3 | 仓库内 `docs/spec/api/api.md` + `docs/spec/ui/ui.md` + `docs/cases/id-photos.md` 真身；`scripts/verify-3548.sh r3` grep 断言 | `bash scripts/verify-3548.sh r3` | `docs/evidence/3548/R3-docs.txt` | `R3_API_GROUPED=1`；`R3_UI_KIND_TITLES=1`；`R3_CASES_KIND_NOTE=1`；`R3_API_OLD_THREE_ABSENT=1`；`R3_UI_OLD_TITLE_ABSENT=1`；末行 `RESULT: PASS` | 删 api.md #3548 分组条款 → `R3_API_GROUPED=0`；删 ui.md 审核类型/标题条款 → `R3_UI_KIND_TITLES=0`；删 cases 小节 → `R3_CASES_KIND_NOTE=0`；保留旧「关联用户证件照三张」→ `R3_API_OLD_THREE_ABSENT=0`；ui.md 保留「通过核身申请」→ `R3_UI_OLD_TITLE_ABSENT=0` |
| R4 | fix commit 后干净工作树；Node 22 运行 2 个既有纯函数测试；ESLint 对 3 个改动源文件；Go 模块 `backend`；PC Vite build；页面接线 grep | `bash scripts/verify-3548.sh r4` | `docs/evidence/3548/R4-regression-build-lint.txt` | `R4_GO_BUILD_EXIT=0`；`R4_PC_BUILD_EXIT=0`；`R4_ESLINT_UNDEF=0`；`R4_ESLINT_EXIT=0`；`R4_KIND_NODE_TEST_EXIT=0`；`R4_CHECK_NODE_TEST_EXIT=0`；`R4_KIND_PAGE_WIRED=2`；末行 `RESULT: PASS` | 在改动 JS 注入未定义变量 → `R4_ESLINT_UNDEF` 非 0；破坏 JSX/Go 语法 → 构建 exit 非 0；删掉页面 kind 接线之一 → `R4_KIND_PAGE_WIRED`≠2；破坏既有 `faceReviewKind` 既有真值断言 → `R4_KIND_NODE_TEST_EXIT`≠0；破坏 3298 纯函数断言 → `R4_CHECK_NODE_TEST_EXIT`≠0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3548`，`dirty` 仅统计 tracked 产品文件、排除 `docs/evidence/3548` 与 `tmp`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3548` 调用 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **语言**：用户可见文案逐字断言中文标签「实名核身审核（身份证+人脸）」「第二证件复审（仅第二证件照）」「身份证复审（身份证正反面）」「通过第二证件复审」「通过实名核身审核」「驳回第二证件复审」「第二证件照」「证件照正面」「证件照反面」；旧通用标题「通过核身申请」「驳回核身申请」在队列 DOM/弹窗中零命中。
- **跨端范围**：本单只改 PC 平台审核页与后端队列响应，不涉及移动端/H5/weapp 页面；无 weapp 原生 HTML 探针行（无 `frontend-mobile` 改动）。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行或 `FULL_SUITE_EXIT=` 或全量 `npm run smoke` 输出 → pre-ready P20 判红；本单后端只跑定向 `-run '^TestFaceReviewQueueKindPhotos3548$'`，前端只跑既有 node 纯函数测试 + 单次 PC build。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3548.sh r1` | `docs/evidence/3548/R1-queue-photo-grouping.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_REG_PHOTOS=2` `R1_SECOND_PHOTOS=1` `R1_REG_NO_OTHER=1` `R1_SECOND_ONLY_OTHER=1` `R1_SAME_USER_TWO_ROWS=1` `R1_GO_TEST_EXIT=0` | 6 个 token 取上述值 | 后端仍把 front/back/other 三张混入同一 `id_photos` → `R1_REG_PHOTOS=3`/`R1_SECOND_PHOTOS=3`/`R1_REG_NO_OTHER=0`/`R1_SECOND_ONLY_OTHER=0`，Go 断言失败 | dev |
| R2 | `bash scripts/verify-3548.sh r2` | `docs/evidence/3548/R2-pc-kind-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ROW_KIND_DISTINCT=1` `R2_REG_ROW_LABEL_OK=1` `R2_SECOND_ROW_LABEL_OK=1` `R2_REG_ROW_PHOTOS=2` `R2_SECOND_ROW_PHOTOS=1` `R2_APPROVE_SECOND_TITLE_OK=1` `R2_APPROVE_SECOND_PHOTO_LABELS_OK=1` `R2_APPROVE_REG_TITLE_OK=1` `R2_APPROVE_REG_PHOTO_LABELS_OK=1` `R2_REJECT_SECOND_TITLE_OK=1` `R2_APPROVE_KIND_LABEL_OK=1` `R2_GENERIC_TITLE_ABSENT=1` `R2_RENDER_ERRORS=0`（esbuild + Chromium 真实 DOM） | 13 个 token 取上述值 | 去掉类型分支/标题/照片标签 → 对应 `*_OK=0`；保留「通过核身申请」→ `R2_GENERIC_TITLE_ABSENT=0`；后端未分组 → `R2_REG_ROW_PHOTOS=3`/`R2_SECOND_ROW_PHOTOS=3`；渲染抛错 → `R2_RENDER_ERRORS>0` | dev |
| R3 | `bash scripts/verify-3548.sh r3` | `docs/evidence/3548/R3-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_API_GROUPED=1` `R3_UI_KIND_TITLES=1` `R3_CASES_KIND_NOTE=1` `R3_API_OLD_THREE_ABSENT=1` `R3_UI_OLD_TITLE_ABSENT=1` | 5 个 token 取上述值 | 删 api.md 条款 → `R3_API_GROUPED=0`；删 ui.md 条款 → `R3_UI_KIND_TITLES=0`；删 cases 小节 → `R3_CASES_KIND_NOTE=0`；保留「关联用户证件照三张」→ `R3_API_OLD_THREE_ABSENT=0`；ui.md 保留「通过核身申请」→ `R3_UI_OLD_TITLE_ABSENT=0` | dev |
| R4 | `bash scripts/verify-3548.sh r4` | `docs/evidence/3548/R4-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_GO_BUILD_EXIT=0` `R4_PC_BUILD_EXIT=0` `R4_ESLINT_UNDEF=0` `R4_ESLINT_EXIT=0` `R4_KIND_NODE_TEST_EXIT=0` `R4_CHECK_NODE_TEST_EXIT=0` `R4_KIND_PAGE_WIRED=2` | 7 个 token 取上述值 | 注入未定义变量 → `R4_ESLINT_UNDEF` 非 0；语法错误 → 构建 exit 非 0；删页面 kind 接线 → `R4_KIND_PAGE_WIRED`≠2；破坏既有 node 断言 → 测试 exit 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3548/R1-queue-photo-grouping.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3548/R2-pc-kind-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3548/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3548/R4-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3548/pre-ready-3548.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | batch | 定向 Go handler 测试（`-run '^TestFaceReviewQueueKindPhotos3548$'`）真实 testfixtures PostgreSQL，覆盖同用户两条 pending 与按 kind 分组 |
| R2 | render | esbuild 打包真实 PC 页面/弹窗 + headless Chromium `MemoryRouter` + fetch stub 的真实 DOM 渲染与点击 |
| R3 | static | 三份文档契约 grep 断言 + 旧句移除断言 |
| R4 | build | Node 22 纯函数测试 + ESLint no-undef/exit + Go build + PC vite build + 页面接线计数 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 队列 handler 现状 | `backend/handlers/face_review.go:36-50,116-180` | 源码阅读（origin/develop）：确认 `kind` 已返回、`IDPhotos` 当前无条件拼 front/back/other |
| 批次模型与 kind 默认值 | `backend/models/models.go:59-73`（`Kind` default `'registration'`，涵盖 `registration`/`second_doc`/`identity`） | 源码阅读；历史空值按 registration 处理 |
| PC 页面与弹窗现状 | `frontend-pc/src/pages/admin/face-review/index.jsx:134-300`、`frontend-pc/src/components/FaceReviewModals.jsx:1-380`、`frontend-pc/src/utils/faceReviewKind.js:1-8` | 源码阅读 + 确认 `faceReviewKindLabel(` 在 `index.jsx` 2 处接线 |
| 既有验证面 | `frontend-pc/tests/faceReviewKind.test.mjs`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`scripts/verify-3166.sh r5`、`scripts/verify-3298.mjs`、`scripts/verify-3519.mjs` | 读取并确认无旧断言翻转；沿用 esbuild+Chromium 页面/弹窗 harness 结构 |
| 文档权威 | `docs/spec/api/api.md:5930-5965`、`docs/spec/ui/ui.md:1063-1082,1939-1945`、`docs/cases/id-photos.md:506-512` | 读取并定位需更新的「三张」旧描述与缺省条款 |
| 端点权威 | `backend/main.go:381-385`（`GET /api/admin/face-review/queue`、`POST /api/admin/face-review/:batchId`） | `bash scripts/api-endpoint-check.sh --check` 对计划中端点引用返回 `UNKNOWN=0` |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3531.sh`、`scripts/verify-3519.sh`、`scripts/contract-tokens.sh`、`scripts/go-test-guard.sh` | 复用 `verify_lib_provenance` / `verify_lib_finish` / `verify_lib_emit` / `gtg_verify_log`；新 runner 必须 `source scripts/verify-lib.sh` 并 `verify_lib_finish 3548` |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/face-review/queue` | `backend/main.go:381`（`--extract` 可复现） | 修改响应 `id_photos` 分组语义；前端既有调用不变 |
| `POST /api/admin/face-review/:batchId` | `backend/main.go:383`（`--extract` 可复现） | 既有审核提交，不改请求/响应契约；R2 只点开弹窗不提交或仅按既有门验证，不新增字段 |

**差异核对与损坏输入拒绝**

- 开工先 `git fetch origin --prune` 并确认 `backend/handlers/face_review.go`、三个前端源文件、三份文档相对 `origin/develop` 无他人同改；若已有相同修复落地 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- 后端 `Queue` 对 `user.IdPhoto*` 均为 nil/空串时：对应分组返回 `[]`（JSON `null` 或空数组由既有 slice 语义决定，前端已用 `(record.id_photos || [])` 防御），不得 panic 或凭空生成 URL；`b.Kind` 为空/未知时按 registration 分组（front/back）。
- `resolve` 历史双前缀归一化与 OSS 签名不得绕过（沿用 `resolveSelfieURL`）。
- PC 页面 `record.kind` 为 null/未知时所有新函数按 registration 文案安全返回；`record.id_photos` 缺失/非数组按空数组处理；`record` 为 null 时弹窗标题/类型标签安全返回 registration 文案。
- Node 22 解析：沿用 `verify-3519.sh` / `verify-3531.sh` 的 nvm v22 探测；PC 构建与 esbuild 需 `frontend-pc/node_modules`（worktree 缺失时按既有做法从主树软链）。
- **工具预检**：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3548/plan.md --checklist`；`--lint-plan` 必须先通过；`bash -n scripts/verify-3548.sh` 语法预检；`node --check scripts/verify-3548.mjs`；Chromium 缺失时 harness exit 2 + `CHROMIUM_NOT_FOUND`，不得当 PASS；Go 测试经 `go-test-guard.sh` 防零用例假绿。
- **数据链路契约**：Contract B（Egress）——后端 `id_photos` 仍为 `[]string` 路径，前端 `(record.id_photos || [])` 与 `IDPhotoCompare photos` 消费路径不变；仅按 `record.kind` 分组内容；Contract S（结构性契约兼容性）——旧/新响应形式判别规则 = 批次自身 `kind` 字段（非新增数据格式），无需 DB 迁移/数据回填，存量批次与历史空 kind 走 registration 分支；正向（旧 API → 新后端）前端无需迁移，反向（新后端 → 旧前端）仍读数组字段，仅照片数量随类型收敛（对 second_doc 由 3 张误标降为 1 张正确照），不存在不可逆点。
- **静态扫描盲区与内联步骤**：
  - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：PC 审核页入口 `/face-review` 已由 `App.jsx:765` 注册；审核员角色由既有 `SysPermUserUpdate` 路由门控，无新增角色分支；新列/弹窗在真实 DOM harness 中渲染并点击验证；PC 非 weapp，无原生 HTML 探针行）。
  - `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：PC 页面为中文硬编码现有约定，新增文案与本页既有中文标签一致，无机器名/多语言分支）。
  - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单不改错误处理/外部调用；只改照片数组组装与展示文案）。
  - `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/DDL/迁移/新字段；`id_photos` 为运行时响应计算字段）。
  - `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：无 `frontend-mobile` 改动；PC 用 R2 真实 Chromium DOM 渲染作为 UI 证据）。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：角色=平台审核员；入口=`/face-review` 队列页（平台员工/系统管理员）；状态=同用户两条 pending（registration + second_doc）；操作=通过/驳回；控件=行内「通过」/「驳回」按钮与弹窗，R2 逐项点击并断言可见文本/照片数量；结 Verdict：REACHABLE）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 后端 `id_photos` 按 `kind` 分组而非新增响应字段 | Architect（本单） | Issue 现状指出 `id_photos` 三张混入导致 second_doc 弹窗标签错位；既有前端/夹具均读取 `id_photos` 数组，最小且兼容的修复是按 kind 返回对应照片；形状仍为 `[]string`，无迁移需求（Contract S 判别规则=批次 `kind`） | 若改为新增 `front_photo/back_photo/other_photo` 字段 → 需同步改前端 all 消费点与既有夹具，另回 Architect 更新计划 |
| D-2 队列类型列使用完整标签「实名核身审核（身份证+人脸）」「第二证件复审（仅第二证件照）」「身份证复审（身份证正反面）」+ 保留既有 `faceReviewKindLabel` 真值表 | Architect（本单） | Issue 明确要求行级可辨且 `registration` 也要有明确标签；既有 `faceReviewKindLabel` 被 #3166 测试/页面计数锁定，新增 `faceReviewQueueLabel` 不动旧函数返回值，页面保留 2 处 `faceReviewKindLabel(` 接线 | 若需要改写旧 `faceReviewKindLabel` 文案 → 会破坏 #3166 真值表与既有证据，须另立/回 Architect |
| D-3 弹窗标题按类型不同（second_doc 不显示「通过核身申请」），且驳回弹窗同步按类型命名 | Architect（本单） | Issue 期望明确点名通过弹窗标题；驳回弹窗共用「驳回核身申请」同样造成 second_doc 不明确，一并统一为「驳回第二证件复审」，保持 two kinds 一致体验 | 若只要求改通过弹窗 → R2 的 `R2_REJECT_SECOND_TITLE_OK` 需移除，须修订计划后再实现 |
| D-4 不改审核弹窗的确认门、载荷、后端 Review/通知逻辑（`#3545` 通知文案另立） | Architect（本单） | 本单聚焦「队列与弹窗展示/照片分组」，不碰 `Review()` 通知分支与 approve/reject 契约；#3545 独立处理通知文案 | 若实现中发现需要改通知/载荷 → `root_cause: plan_gap` 走 escalation router，不静默扩面 |
| D-5 仅 PC 平台审核页与后端队列响应；不涉及 H5/weapp 审核员页面 | Architect（本单） | `frontend-mobile` 无对应 PC 审核队列入口（审核员用 PC）；Issue 明确 PC 实名审核队列 | 若需移动端审核页 → 超出本单另立 Issue |
| D-6 UI 证据用真实 Chromium DOM（esbuild 打包生产页面 + `MemoryRouter` + fetch stub），不得仅用源码 grep/构建通过 | Architect（本单） | `frontend-pc` 无 jsdom/vitest；沿用 #3298/#3519 既定 harness 方式；`frontend-pc/tests/faceReviewKind.test.mjs` 仅作纯函数真值表补充；R2 断言用户可见文本/照片数量/标题已替换 | 若 Chromium 无法运行 → exit 2 基础设施错误，不降级为静态 grep PASS |
| D-7 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 Go handler 测试、node 纯函数测试与单次 build | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-8 未知标签与选择器说明 | Architect（本单） | `WARN:CHECK_UNKNOWN_TAG status:todo/enhancement/size:M` 为流程/规模标签非任务特征；实际任务特征为 `code:go` / `code:js` / `frontend-ux` / `doc`，已选模块 5 个（baseline 3 + api-path-check + contract-check） | 不阻塞；若后续新增标签按 selector 重选模块 |
| D-9 历史 DB 数据无迁移/回填 | Architect（本单） | `users.id_photo_*` 存量列与 `face_capture_batches.kind` 存量列已存在；分组在读取时按 `kind` 计算，历史空 kind 按 registration 兼容，second_doc 只看 other；不修改 DB 记录/DDL（红线） | 若发现历史脏数据（如 kind 异常）→ 报告 Owner，不在本单静默改库 |

## Out of Scope

- **#3518 第二证件类型选择与照片/视频展示扩展**：不在本单实现类型选择控件、历史/新类型写入、second_doc 弹窗的照片+视频区块；本单只实现既有照片按 kind 分组与清晰类型标签（`#3518` 的后续约定不影响本单照片正确分组）。
- **#3545 第二证件审核结果通知文案**（`Review()` 通知分支）：不改；本单只改队列展示与照片分组。
- **#3298/#3519 既有姓名一致性确认门、5 项实名录入/只读摘要、approve/reject 载荷与校验**：不改语义与既有断言。
- **数据库迁移/模型/新字段/历史数据回填**：不改 `models` / migrations / 现有数据；`id_photos` 是既有响应字段的内容分组。
- **移动端/H5/weapp 页面**：不改 `frontend-mobile` 任何文件；无 weapp 构建/原生 HTML 探针行。
- **审核历史 Tab 的既有「批次」列文案与历史快照**：保持 `faceReviewKindLabel` 返回（注册核身/第二证件复审/身份证复审）与既有历史列，不改历史数据/后端 History。
- **全量 `go test ./...` / 全量前端套件**：由 Gate-Board #2450 批次 gate 承担（D-7）。
- **真机/预生产观感与 Ops 回评**：本单以 Chromium DOM + 构建探针验证；部署侧复核按 ops-followup 流程另行处理，不在本单创建 bare `waitForConfirm` Issue。

## Dependencies

- none（无前置 Issue；不拆分：后端照片分组与前端类型标签/弹窗标题/照片标签属同一展示契约，拆开会产生「后端已分组但弹窗/队列仍误标」或反之中间态）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go handler 测试 + Node 纯函数测试 + PC ESLint/build + 单次 Go build；全量套件由 Gate-Board #2450 波次承担。

### Workload

- Size: M
- Basis: 后端 1 handler 源文件 + 1 新 Go 测试；前端 1 工具 + 1 页面 + 1 弹窗源码 + 1 既有 node 测试扩展；2 个证据脚本（bash runner + esbuild/Chromium harness）；3 份核心/用例文档；4 条合同行（1 batch Go + 1 render DOM + 1 static docs + 1 build/lint）；无 DB 迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_review.go`
- `backend/handlers/face_review_kind_3548_test.go`（新增 Go handler 测试）
- `frontend-pc/src/utils/faceReviewKind.js`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-pc/tests/faceReviewKind.test.mjs`
- `scripts/verify-3548.sh`（新增证据 runner，`source scripts/verify-lib.sh`，r1–r4）
- `scripts/verify-3548.mjs`（新增 esbuild + Chromium 真实 DOM harness）
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

证据与簿记：

- `docs/evidence/3548/plan.md`
- `docs/evidence/3548/R1-queue-photo-grouping.txt`
- `docs/evidence/3548/R2-pc-kind-ui.txt`
- `docs/evidence/3548/R3-docs.txt`
- `docs/evidence/3548/R4-regression-build-lint.txt`
- `docs/evidence/3548/evidence.json`
- `docs/evidence/3548/pre-ready-3548.json`

## Replay Availability

- 本单证据全部为仓库内可复跑：R1 为 `backend/handlers/face_review_kind_3548_test.go` 的定向 Go 测试（`testfixtures.SetupTestDB`，不依赖预生产/真实业务数据），R2 为 esbuild 打包真实 PC 页面/弹窗 + headless Chromium 的 DOM 渲染（fetch stub 内联于 `scripts/verify-3548.mjs`，可读且确定性），R3 为文档静态 grep，R4 为 Node 22 纯函数测试 + ESLint + Go build + PC build；不需要 session / `.rpt` / `.dat` 回放，不依赖真机或外部服务。执行者与审计员共用同一仓库/fixture；产物全部为文本（每文件 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘会 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4; do bash scripts/verify-3548.sh $r; done; done`。
- heavy 命令（Go test/build / esbuild+Chromium / eslint / vite build）经 `heavy-run.sh --scope host`（host 锁只覆盖单条命令）；fixture 为临时测试库 + 内联 fetch stub，不触碰任何开发/预生产数据库。

*Model: deepseek/deepseek-v4.1-flash*

