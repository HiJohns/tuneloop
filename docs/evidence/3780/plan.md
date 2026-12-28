## Accepted Plan (Rev 2)

Issue: #3780 — [Follow-up of #3733] [Enhancement][PC] 会员手册图片光标插入/上传中状态/删除孤儿文件/手册独立页
Checks-Index: v1
Tags: enhancement, frontend-pc, backend, frontend-mobile, doc

> **Rev 2 变更摘要（plan_gap 补计划，来源 Issue 评论 Investigation Packet）**：已核验 `origin/develop` 与实现基线 `e911e03f8` 的 `frontend-mobile/src/pages/OrderDetail.jsx:33` lucide-react import 缺 `ArrowLeft`，而同文件第 471 行 H5 错误态标题栏渲染 `<ArrowLeft size={20} />`，导致既有 `scripts/page-smoke/order-detail-error-3756.test.jsx` 报 `ReferenceError: ArrowLeft is not defined`，阻塞 R5 全量 `npm run smoke`。采纳 Investigation Packet **Option 1**：将 `frontend-mobile/src/pages/OrderDetail.jsx` 纳入 Files，仅补齐 `ArrowLeft` import（一行），R5 合同 token/命令/产物不变，其余 R1–R8 计划不变；详见 D5 与 Decision Lock D10。
>
> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo" --files "frontend-pc/src/utils/richTextEditor.js,frontend-pc/src/components/RichTextEditor.jsx,frontend-pc/tests/richTextEditor-3780.test.mjs,backend/services/media_cleanup.go,backend/services/media_cleanup_3780_test.go,frontend-mobile/src/pages/MembershipCenter.jsx,frontend-mobile/src/pages/MembershipHandbook.jsx,frontend-mobile/src/pages/membership-handbook/index.tsx,frontend-mobile/src/pages-weapp/membership-handbook/index.tsx,frontend-mobile/src/pages-weapp/membership-handbook/index.config.ts,frontend-mobile/src/app.config.ts,frontend-mobile/src/App-H5.jsx,frontend-mobile/src/platform/navigation.js,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx,frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx,scripts/verify-3780-ui.mjs,scripts/verify-3780.sh,docs/spec/ui/ui.md,docs/topics/media/media_directory.md,docs/evidence/3780/plan.md,docs/evidence/3780/R1-richtext-unit.txt,docs/evidence/3780/R2-richtext-dom.txt,docs/evidence/3780/R3-media-orphan-gc.txt,docs/evidence/3780/R4-mobile-handbook-page.txt,docs/evidence/3780/R5-mobile-regression.txt,docs/evidence/3780/R6-pc-backend-build.txt,docs/evidence/3780/R7-mobile-build.txt,docs/evidence/3780/R8-docs-static.txt,docs/evidence/3780/evidence.json,docs/evidence/3780/pre-ready-3780.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`（性质/流程标签，不是 checks 模块，登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：本单不新增/修改 API 端点、请求体、响应结构或数据库模型（`api-path-check` / `contract-check` 强检查项为既有端点复用，不新增契约）；`frontend-ui-interaction-check` / `render-smoke-check` / `ux-walkthrough` 由 R2 真实 Chromium DOM、R4/R5 vitest `render`/`fireEvent`/`screen` 覆盖；`i18n-scan` 无新增 locale 分支，沿用既有中文文案与 `t()` key；`presentation-contract` 无 section/locale/export 体系扩展；`db-migration-check` 不触碰模型/迁移（仅 filesystem/asset 清理调度）；其余 dropped 模块与本单无关。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh`；未运行 `node` / `npm` / `eslint` / `vite build` / `go build` / `go test`、全量 pre-ready，未创建 worktree；运行期/DOM/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：本单同步更新核心文档 `docs/spec/ui/ui.md`（PC 富文本光标/上传态 + 移动端会员手册独立页）与媒体存储文档 `docs/topics/media/media_directory.md`（每日孤儿 GC 调度）；详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `d0a1aad41`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | 共享 PC 编辑器 `insertImageAtCursor` 仅在**上传完成后**调用 `quill.getSelection(true)`；Quill `getSelection(true)` 会聚焦并恢复 `selection.savedRange`（初始值 `Range(0,0)`），且 handler 在工具栏点击时未捕获/保存真实选区，图片落到开头而不是当前光标处 | `frontend-pc/src/utils/richTextEditor.js:14-21`；`frontend-pc/node_modules/quill/core/selection.js:26-27,87-91`；`frontend-pc/node_modules/quill/modules/toolbar.js:84-97` | 缺陷 1 根因：选区捕获时机错误（上传异步之后才取，且无显式 savedRange 透传） |
| F2 | `createImageHandler` 无上传中状态回调、无重复触发守卫；`RichTextEditor.jsx` 未暴露 uploading 状态/覆盖层；选择图片后上传期间用户无反馈且可重复点击 | `frontend-pc/src/utils/richTextEditor.js:33-62`；`frontend-pc/src/components/RichTextEditor.jsx:10-45` | 缺陷 2：需上传中 loading 覆盖层 + 禁用/拦截重复触发 |
| F3 | 后端已有 #1692 媒体引用管理：`UpsertGlobalSetting` 保存内容时调用 `ReconcileHTMLRefs(key, value)`，把 HTML 中消失的 `/uploads/media/<key>` 标为 `is_referenced=false`；`GCOrphans` 在 `media_orphan_grace_days`（默认 30 天）后删除物理文件并清记录；但 `MediaCleanupService` 每日 `Start()` ticker 只调用 `clean()`（清理过期 `instrument_media` 记录），**未调用 `GCOrphans`**；文档称由 scheduler 承担孤儿清扫但实际仅手工 `--gc-media` 可触发 | `backend/handlers/settings.go:109-121`；`backend/services/media_registry.go:109-176`；`backend/services/media_cleanup.go:31-52,127-210`；`backend/main.go:1272-1285,1485-1487`；`docs/topics/media/media_directory.md:129-156` | 缺陷 3 根因：保存时引用对账已存在，但定时孤儿 GC 未接入每日调度；需冻结策略并补调度 |
| F4 | H5/weapp 会员中心把会员手册内联在页面底部 `<View onClick={() => setShowHandbook(...)}>` 折叠展开，导致页面过长；文案/富文本渲染在 `MembershipCenter.jsx` 内 | `frontend-mobile/src/pages/MembershipCenter.jsx:14-40,116-141,272-292` | 缺陷 4：改为独立页并保留单页入口 |
| F5 | 既有跨端测试断言手册点击后出现「收起 ▲」折叠展开（`#3377-MEMBERSHIP`），与独立页方案冲突；`#3612` 只断言注销危险入口位于手册卡之前且最后可交互控件仍在滚动容器内；`#3765` 断言 H5 非入口页有统一标题栏+返回 | `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx:129-169,172-195`；`frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx:60-108`；`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:50-115` | F5 的 #3377 断言需按语义变更翻转（见翻转清单）；#3612/#3765 保持 |
| F6 | 移动端页面注册：H5 路由在 `App-H5.jsx`，weapp/H5 页面清单在 `app.config.ts`，跨端路由映射唯一权威在 `platform/navigation.js`（weapp 必须 `/pages-weapp/<page>/index`，禁止裸短路径）；weapp 薄壳使用 `useIdentityGuard` + `PageShell`，H5 页面头部统一 `H5PageHeader` | `frontend-mobile/src/platform/navigation.js:6-65`；`frontend-mobile/src/app.config.ts:13,63,72,115-124`；`frontend-mobile/src/pages-weapp/account-cancel/index.tsx:1-7`；`frontend-mobile/src/App-H5.jsx:117,336` | 独立页需同步注册 H5 路由、weapp 薄壳、页面清单与 `toWeappRoute` |
| F7 | PC 共享编辑器现有测试：`richTextEditor-3733.test.mjs` 断言 `insertImageAtCursor` 选择/回退/空 quill 与 handler 忽略 toolbar 值、失败提示、多实例；`richTextEditorSingleSource-3733.test.mjs` 断言共享组件/工具导出与页面无重复实现；`frontend-pc` 无 jsdom/vitest，真实 DOM 沿用 `scripts/verify-3733-ui.mjs` esbuild+headless Chromium | `frontend-pc/tests/richTextEditor-3733.test.mjs`；`frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`；`frontend-pc/package.json`；`scripts/verify-3733-ui.mjs` | 新测试须保持 #3733 兼容；UI 证据走 Chromium 真实 DOM |
| F8 | API 授权表已存在：`GET /api/public/settings/:key`、`PUT /api/admin/content/:key`、`POST /api/upload`，会员手册 key=`membership_handbook`；本单不新增/修改端点或响应字段 | `backend/main.go:225,759,934`；`frontend-mobile/src/pages/MembershipCenter.jsx:135`；`frontend-pc/src/pages/System/MembershipHandbookPage.jsx:21,40` | 端点高亮核对：`GET /api/public/settings/:key`、`PUT /api/admin/content/:key`、`POST /api/upload` 均为既有注册路由，`api-endpoint-check.sh --check` 须 `UNKNOWN=0` |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 1. 上传图片保留当前光标/选区位置插入（点击工具栏按钮后保存/恢复 selection） | D1：`createImageHandler` 在工具栏 handler 同步调用时立即用 `captureSelection(getQuill())` 捕获选区 `{index,length}` 并保存在本次闭包；异步 `onchange` 上传成功后 `insertImageAtCursor(quill, url, savedRange)` 使用捕获 index 与 selection 恢复，禁止依赖上传后才调用的 `getSelection(true)`；R1 单测与 R2 Chromium DOM 在段落中间插入验证图片位于光标处而非开头；负例证明不捕获即落开头 |
| 2. 上传中 loading 反馈 + 禁用图片按钮/覆盖层 + 防重复点击 | D1：`createImageHandler` 增加 uploading 守卫与 `onUploadStateChange` 回调；`RichTextEditor` 用 `uploading` state 渲染覆盖层 `data-testid="rich-text-upload-overlay"` 文案「上传中...」，覆盖工具栏与编辑区并设置 `pointer-events`，上传中 `handler` 直接 return；成功/失败 `finally` 复位状态；R1 断言状态 true→false、失败复位、重复调用只上传一次；R2 DOM 断言上传延迟期间 overlay 可见、重复点击不新增 upload 请求、完成后消失 |
| 3. 删除图片保存后的文件清理（明确策略：引用跟踪/定时孤儿清理/保存前对比） | D2：**冻结策略 = 保存时引用对账 + 每日定时孤儿 GC（宽限期）+ 手工 `--gc-media` 兜底**：沿用 #1692 `PUT /api/admin/content/:key` → `ReconcileHTMLRefs` 在保存时把被删图片标记 `is_referenced=false`（不立即删文件，防误删/并发保存）；修复 `MediaCleanupService` 每日 ticker 接入 `runScheduledMaintenance()`（执行 `clean()` + `GCOrphans(false)`），首次启动仍只跑 `clean()`、孤儿 GC 仅 24h tick 运行；超过 `media_orphan_grace_days` 后删除文件与记录；R3 SQLite 测试覆盖「保存移除→unreferenced」「超期删除」「未超期保留」「仍被引用保留」「定时入口触发 GC」；R8 文档同步 |
| 4. 会员中心手册展示形式改为点击进入独立页面（H5/weapp 一致），避免会员中心页面过长 | D3：新增共享页 `frontend-mobile/src/pages/MembershipHandbook.jsx`（`/membership-handbook` H5；weapp `/pages-weapp/membership-handbook/index`），迁移 `HANDBOOK_SECTIONS` 回退文案、`GET /api/public/settings/:key` 拉取与 `<RichContent html={handbookHtml} />` 渲染；`MembershipCenter` 删除内联折叠 state/fetch/RichContent，仅保留底部可点击入口卡（标题 + `❯`，`data-testid="membership-handbook-entry-row"`，保留注销危险区块在其之前）；新增 H5 薄壳、weapp 薄壳+`index.config.ts` 标题、`App-H5.jsx` 路由、`app.config.ts` 双端清单、`navigation.js` 映射；R4/R5 DOM 断言入口可达、跳转、独立页渲染/回退/返回、weapp 路由与无 H5 标题、旧折叠已移除；R7 双端构建+wxml 探针；R8 ui.md 同步 |
| 验收建议：光标位置/上传态/删除清理/独立页一致 | R1/R2/R3/R4/R5/R7/R8 逐条覆盖，负例断言可证伪 |

## 变更设计（实现前锁定）

### D1 PC 富文本编辑器选区捕获 + 上传中状态

- `frontend-pc/src/utils/richTextEditor.js`：
  - 保留 `RICH_TEXT_TOOLBAR_CONTAINER`、`insertImageAtCursor`、`createImageHandler`、`createRichTextModules` 导出（#3733 静态守卫保持通过）。
  - 新增纯函数 `captureSelection(quill)`：若 `quill?.getSelection` 返回 `{index}`（含 0）则返回 `{ index, length: range.length || 0 }`，否则返回 `null`；不修改编辑器内容。
  - `insertImageAtCursor(quill, url, savedRange = null)`：无 quill 返回 false；优先使用有效 `savedRange.index`（`Number.isInteger(index) && index >= 0`），否则回退 `quill.getSelection(true)`，再回退 `quill.getLength()`；`quill.insertEmbed(index, 'image', url)`；`quill.setSelection(index + 1)`；返回 true。保持原有 2 参调用兼容（#3733 单测）。
  - `createImageHandler({ getQuill, uploadFile, notifyError, createFileInput = defaultCreateFileInput, onUploadStateChange } = {})`：
    - 闭包内维护 `let uploading = false`；返回的 handler 忽略所有形参（toolbar value 不得透传为 ref）。
    - handler 同步阶段：`const quillAtClick = getQuill?.()`；`const savedRange = captureSelection(quillAtClick)`（点击工具栏时捕获当前选区，在 `input.click()` 之前，不依赖异步阶段重新取）；创建 file input 并设置 `onchange`；调用 `input.click()`。
    - `onchange`：无文件直接返回；若 `uploading` 则直接返回（防重复）；置 `uploading = true` 并调用 `onUploadStateChange?.(true)`；`try` 中 `await uploadFile(file)`：成功（`res && res.code === 20000 && res.data?.url`）时取 `const quill = getQuill?.()`，缺失则 `notifyError('图片上传失败')`，否则 `insertImageAtCursor(quill, res.data.url, savedRange)`；业务失败（非 20000 或缺 url）`notifyError((res && res.message) || '图片上传失败')`；捕获异常 `notifyError('图片上传失败')`；`finally` 置 `uploading = false` 并 `onUploadStateChange?.(false)`（成功/失败都必须复位）。保持现有 `#3733` 失败提示与多实例隔离语义。
  - `createRichTextModules(deps)` 原样把 `onUploadStateChange` 传给 `createImageHandler`。
- `frontend-pc/src/components/RichTextEditor.jsx`：
  - 增加 `const [uploading, setUploading] = useState(false)`；`modules` 仍用 `useMemo(..., [])` 稳定引用并传 `onUploadStateChange: (value) => setUploading(Boolean(value))`（仅本地 state 变化，父页面不 re-render；保留 #1927 防 ReactQuill regenerate/空白）。
  - 用 `position: relative` 的容器包裹 `<ReactQuill ... />`（保留原 props/style/marginBottom/height/placeholder/onChange/className）；当 `uploading` 为 true 时渲染绝对定位覆盖层 `data-testid="rich-text-upload-overlay"`，文案「上传中...」，覆盖工具栏与编辑区（`inset:0`、`zIndex` 高于 Quill、阻断 pointer events）；同时 handler 闭包守卫阻断重复触发。上传结束/失败/异常后覆盖层消失、编辑区不空白不丢内容。
  - 不改变 `utils/richTextEditor.js` 的 toolbar 容器；不新增页面级重复实现；`MembershipHandbookPage.jsx` 与 `ContentEdit.jsx` 无需改（继续复用共享组件）。

### D2 媒体孤儿文件清理策略（保存对账 + 每日孤儿 GC）

- **策略裁定（Owner Issue 第 3 点要求明确）**：不采用「保存前对比立即删除」或「每次保存删物理文件」；继续沿用 #1692 的引用跟踪：
  1. **保存时引用对账**：`PUT /api/admin/content/:key`（含 `membership_handbook` 与内容编辑各 key）经 `UpsertGlobalSetting` 保存后已调用 `services.NewMediaRegistry().ReconcileHTMLRefs(ctx, key, value)`：HTML 中仍出现的 `/uploads/media/<key>` 标 `is_referenced=true` 并刷新 `last_referenced_at`；同一 `source_id=key` 中消失的图片标 `is_referenced=false`（仅标记，不立即删）。
  2. **宽限期**：`media_orphan_grace_days`（默认 30 天）内不删，避免误删/跨保存窗口丢失。
  3. **每日定时孤儿 GC**：修改 `backend/services/media_cleanup.go`：新增 `runScheduledMaintenance() error`，依次执行 `clean()` 与 `GCOrphans(false)`（任一失败记录/返回错误但不跳过另一项；实现方式可先保存首个 error 再继续执行 GC）；`Start()` 的 goroutine 首次启动仍只调用 `clean()`（不立即扫孤儿），每日 `ticker.C` 分支改为调用 `runScheduledMaintenance()` 并 log error；`GCOrphans` 保持现有行为（过期未引用 asset 删除、目录未注册文件清扫、`face_captures`/协议豁免、`--gc-media` 手工路径不变）。
  4. **不触碰** `POST /api/upload`、`media_assets` 表结构/迁移、`ReconcileHTMLRefs` 语义及 `--gc-media` CLI；不新增删除 API；不执行生产/预生产数据清理（生产运行属部署/运维观察，不阻塞本单）。
- 新增 `backend/services/media_cleanup_3780_test.go`（沿用 `media_cleanup_test.go` 的 SQLite fixture 模式，不触碰 handlers fixture contract；测试用独立 key `3780_*.webp`，结束后清理测试文件/目录）：
  - `TestMediaRegistry3780_SaveRemovalMarksUnreferenced`：`ReconcileHTMLRefs` 先引用 `3780_keep.webp` + `3780_drop.webp`，再以仅含 keep 的 HTML 对账 → drop `is_referenced=false`、keep `is_referenced=true`（打印 token）。
  - `TestOrphanGC3780_ReconcileThenScheduledCleanup`：创建真实本地 `uploads/media` 测试文件与 `media_assets`/`instrument_media`/`system_settings` 表；把 drop 的 `last_referenced_at` 回填到宽限期前，调用 `s.runScheduledMaintenance()` 断言 drop 文件与 DB 行删除、keep 保留、未超期 unreferenced 新文件保留（负例）、`Start` 调度接线由 R3 静态 grep 断言 `runScheduledMaintenance()` 位于 `ticker.C` 分支且函数内调用 `GCOrphans(false)`。

### D3 移动端会员手册独立页（H5 + weapp 共享）

- `frontend-mobile/src/pages/MembershipHandbook.jsx`（新增，H5+weapp 唯一业务源）：
  - 迁移 `HANDBOOK_SECTIONS` 静态回退常量（会员体系/升级门槛/返现乐币/乐币使用/其他权益）与 `GET ${env.apiBaseUrl}/public/settings/membership_handbook` 拉取逻辑（失败/空值回退静态文案，保留 cancelled 清理）；保留 `<RichContent html={handbookHtml} />`（图片经 `normalizeContentUrls` 归一，`#1907` 红线）。
  - 结构：根 `ScrollView` `data-testid="membership-handbook-scroll"` `scrollY`、`overflowY: 'auto'`、`className="h-screen w-screen"`、背景 `#FDFBF7`（延续 #3377 定高滚动契约）；顶部 `<H5PageHeader title={t("会员规则与权益手册")} onBack={() => navigation.safeBack('/membership')} />`（`H5PageHeader` 在 weapp 内部返回 null，weapp 用原生导航标题）；内容卡 `data-testid="membership-handbook-content"` 渲染富文本或静态回退。
  - 不写死文案到 `MembershipCenter`；页面仍通过既有 `GET /api/public/settings/:key` 读取，无需新 API。
- `frontend-mobile/src/pages/MembershipCenter.jsx`：
  - 删除 `handbookHtml`/`showHandbook` state、手册 fetch effect、`RichContent` import、`HANDBOOK_SECTIONS` 常量、`展开 ▼`/`收起 ▲` 折叠文案与条件渲染；
  - 保留页面底部卡片顺序：注销危险区块（#3612）之后为手册入口卡 `data-testid="membership-handbook-entry"`，行 `data-testid="membership-handbook-entry-row"` 标题「会员规则与权益手册」+ 右侧 `❯`，`onClick={() => nav('/membership-handbook')}`（H5 react-router，weapp 经 `toWeappRoute`）；页面最后一个可交互控件仍是手册入口（兼容 #3377 滚动契约）。
- 新增薄壳/注册：
  - `frontend-mobile/src/pages/membership-handbook/index.tsx`：`export { default } from '../MembershipHandbook'`；
  - `frontend-mobile/src/pages-weapp/membership-handbook/index.tsx`：`useIdentityGuard()` + `<PageShell><MembershipHandbook /></PageShell>`；
  - `frontend-mobile/src/pages-weapp/membership-handbook/index.config.ts`：`definePageConfig({ navigationBarTitleText: '会员规则与权益手册' })`；
  - `frontend-mobile/src/app.config.ts`：`weappPages` 加 `'pages-weapp/membership-handbook/index'`，`h5Pages` 加 `'pages/membership-handbook/index'`；
  - `frontend-mobile/src/App-H5.jsx`：import `MembershipHandbook` 并新增 `<Route path="/membership-handbook" element={<ProtectedRoute><MembershipHandbook /></ProtectedRoute>} />`（与 `/membership` 同门控）；
  - `frontend-mobile/src/platform/navigation.js`：`ROUTE_MAP` 加 `{ match: '/membership-handbook', type: 'navigateTo', url: '/pages-weapp/membership-handbook/index' }`。
- 跨端差异：H5/weapp 共用同一 `MembershipHandbook.jsx`、同一路由映射与同一文案，不产生新差异，不改 `docs/cases/h5-weapp-differences.md`。

### D4 测试与证据执行策略

- 新增 `frontend-pc/tests/richTextEditor-3780.test.mjs`（`node --test` 纯函数）：
  - 真实选区捕获：handler 调用时 quill 选区 index=5；上传延迟期间把 quill 选区模拟变化/清空；resolve 后断言 `insertEmbed(5,'image',url)` 与 `setSelection(6)`（不落 index 0）；
  - 上传态回调：`onUploadStateChange` 在 resolve 前收到 true、resolve/失败后收到 false；重复调用 handler 时 `uploadFile` 仅调用 1 次；失败显式 `notifyError`；
  - 负例注入：`NoCapture` 行为（不保存 savedRange 直接取 getSelection 返回的 0）必须被同一断言判红；`NoGuard` 行为（不检查 uploading）重复调用计数=2 必须被同一断言判红；保留 `#3733` 全部断言与单一实现守卫（R1 回归执行既有两测试文件）。
- 新增 `scripts/verify-3780-ui.mjs`（沿用 `scripts/verify-3733-ui.mjs` 的 esbuild + headless Chromium 真实 DOM 模式；Chromium 缺失 exit 2，不得 SKIP）：
  - 渲染 `MembershipHandbookPage`，mock `/api/public/settings/membership_handbook`、`/api/upload`（延迟 400ms 返回 `/uploads/3780-cursor.png`）与 `PUT /api/admin/content/:key`（key=`membership_handbook`）；
  - 在 `.ql-editor` 段落文本中间设置 DOM selection/range 并点击 `.ql-image` 选择文件；断言上传期间 `[data-testid="rich-text-upload-overlay"]` 可见且文案含「上传中」；期间再次点击 `.ql-image` 后 upload 请求计数仍为 1；上传完成后 overlay 消失、编辑器 DOM 中图片位于段前文本之后/段后文本之前（非首位）；点击保存断言 PUT body value 中图片位于光标位置；另用负例判定器验证「图片为开头」会被识别（`UI3780_NEGATIVE_AT_START_DETECTED=1`）；无 JS error。
- 新增 `frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`（vitest + @testing-library render/fireEvent/screen）：
  - H5：渲染 `MembershipCenter`（mock fetch users/me 等）→ 手册入口可见、文本与 `❯` 存在、页面无「展开 ▼/收起 ▲」；点击入口跳转到 `/membership-handbook` stub；渲染 `MembershipHandbook`（mock settings 返回含富文本与图片 HTML）→ 标题/内容渲染、`H5PageHeader` 标题「会员规则与权益手册」、返回按钮点击 `navigation.safeBack('/membership')`；空设置时渲染静态回退「会员体系」；
  - weapp：`toWeappRoute('/membership-handbook')` 映射 `/pages-weapp/membership-handbook/index`；`env.isMiniProgram=true` 时点击入口调用 `Taro.navigateTo` 对应 URL；weapp 渲染新页时无 `h5-page-header`；
  - 负例：`hasInlineAccordion` 判定旧「展开 ▼/收起 ▲」折叠 DOM 为真、当前页面为假（`M3780_NEGATIVE_OLD_ACCORDION_RED=1`）。
- 翻转既有 `h5-scroll-contract-3377.test.jsx` 会员中心用例（见翻转清单），保持其 `#3377-MEMBERSHIP` token 输出兼容 `scripts/verify-3377.sh`。
- 新增 `scripts/verify-3780.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3780`；末行 `verify_lib_finish 3780`；支持 `r1..r8|all`；Node 22 探测；所有重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3780/R*.txt`；`r1` node --test 新测试+既有 3733 两测试；`r2` `node scripts/verify-3780-ui.mjs`；`r3` `cd backend && go test ./services -run 'TestMediaRegistry|TestOrphanGC3780' -count=1 -v` + 静态 grep 调度接线；`r4` vitest 新 smoke；`r5` vitest `npm run smoke` + 既有 3377/3612/3765 回归校验；`r6` PC eslint + fresh build + `cd backend && go build ./...`；`r7` 移动端 eslint + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签探针 + dist app.json 页面注册检查；`r8` docs 静态断言）。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3780.sh all` 生成 R1..R8 与 `verify_lib_finish`，再生成 `docs/evidence/3780/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`build` 含短码，`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）与 `docs/evidence/3780/pre-ready-3780.json`（持久 gate 报告，禁止只放 tmp）。

### D5 基线 H5 回归最小修复（OrderDetail.jsx，解除 R5 阻塞）

- `frontend-mobile/src/pages/OrderDetail.jsx:33`：在既有 `lucide-react` import 列表补齐 `ArrowLeft`（与同文件第 471 行 H5 错误态标题栏 `<ArrowLeft size={20} />` 对齐）。仅此一行 import 变更，不改订单详情业务逻辑/样式/文案，不改既有 #3756/#3765 行为。
- 验证：R5 全量 `npm run smoke` 通过（`order-detail-error-3756.test.jsx` 恢复绿、`R5_SMOKE_FAILED_COUNT=0`）；R6/R7 构建与 lint 不受影响；R5 合同 token/命令/产物保持 Rev 1 不变。

## Core Update

[Core Update Required] —— 本单属于 Owner 验收反馈驱动的增强（PC 编辑器交互 + 孤儿清理策略 + 移动端信息架构调整），需先同步核心/主题文档再改代码。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.21 第 6 条写会员中心底部「会员规则与权益手册卡」为内联展开/收起；§3.34 写 PC 共享富文本编辑器仅在当前光标 `insertEmbed`、未定义上传中覆盖层/选区捕获时序 | ① §2.21 第 6 条改为「会员规则与权益手册入口卡」：底部一行标题 + `❯`，点击进入独立页 `H5 /membership-handbook`、`weapp /pages-weapp/membership-handbook/index`；独立页使用共享 `MembershipHandbook.jsx`，标题「会员规则与权益手册」，正文优先渲染 `membership_handbook` 富文本（`RichContent`），空/失败回退 `HANDBOOK_SECTIONS` 静态文案；H5 有返回标题栏（`safeBack('/membership')`），weapp 用原生导航标题；不再内联折叠。② §3.34 补充：工具栏点击时同步捕获当前选区，上传成功后按捕获的选区 index 插入（异步上传/选区丢失不落开头）；上传期间显示「上传中...」覆盖层并阻断重复触发，完成/失败后复位；失败仍显式提示「图片上传失败」。③ 新增独立页小节或 §2.21 后续条目记录路由/标题/返回口径 | 核心 UI 规格必须与可观察行为一致；消除 ui.md 与 Owner 独立页/编辑器新交互口径冲突 |
| `docs/topics/media/media_directory.md` | Retention Policy 段落称 orphan GC pass 由 scheduler 执行，但实际 `MediaCleanupService` 每日 ticker 未调用 `GCOrphans`（仅 `--gc-media` 手工） | 明确策略：保存 `PUT /api/admin/content/:key` 时 `ReconcileHTMLRefs` 对账并标记删除图片为 unreferenced；`MediaCleanupService` 每日 ticker 通过 `runScheduledMaintenance()` 执行 retention cleanup + `GCOrphans(false)`（启动首次仅 retention clean，孤儿 GC 按 24h 节拍运行）；超过 `media_orphan_grace_days` 后物理删除，`--gc-media [--dry-run]` 保留手工兜底；不立即删除 | 文档口径与后端定时实现对齐，回答 Issue 第 3 点清理策略 |

其它核心文档核对：`docs/spec/api/api.md`（不新增/修改端点，既有 `GET /api/public/settings/:key`、`PUT /api/admin/content/:key`、`POST /api/upload` 不变）、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink 不改）、`docs/cases/h5-weapp-differences.md`（H5/weapp 共用同一页面与路由，无新差异，不改）、`README.md` 无冲突，均不改。

## 既有旧断言翻转清单（强制）

| 文件:行 | 旧断言/夹具 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx:129-169`（`#3377-MEMBERSHIP`） | 点击「会员规则与权益手册」后断言出现 `收起 ▲` 且 `MEMBERSHIP_HANDBOOK_CLICKABLE=1` 来自折叠展开 | 保留「手册入口是滚动容器内最后可交互控件」与 `MEMBERSHIP_HANDBOOK_CLICKABLE=1` token；点击入口后断言跳转到 `/membership-handbook` stub（在 render 的 Routes 增加 stub route），不再断言 `收起 ▲`/内联内容；`MEMBERSHIP_CASES_PASS=2` 保持 2 例 | #3780 Owner 验收反馈：会员手册由内联折叠改为独立页；测试须断言新交互且保持 #3377 滚动契约 token 兼容 |
| `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx:100-112`（token/标题注释） | 注释与 token 说明称「底部手册折叠条」 | 注释改为「底部手册入口」；token 名 `MEMBERSHIP_HANDBOOK_CLICKABLE` 不改（`scripts/verify-3377.sh` 历史 runner 依赖该 token，历史证据 `docs/evidence/3377/**` 冻结不改） | 历史 runner/证据不篡改，测试语义按新页面翻转 |
| `frontend-pc/tests/richTextEditor-3733.test.mjs` / `richTextEditorSingleSource-3733.test.mjs` | 断言 `insertImageAtCursor(q,url)` 两参行为、handler 忽略 toolbar 值、失败提示、多实例、单一实现导出 | **保持不改**：`insertImageAtCursor(quill,url,savedRange=null)` 对两参调用保持原行为；handler 兼容无 `onUploadStateChange` 依赖；单一实现导出保留。新行为由新增 `richTextEditor-3780.test.mjs` 锁定 | #3733 行为保留，避免回归；历史证据 `docs/evidence/3733/**` 冻结不改 |
| `frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx` / `h5-page-header-pages-3765.test.jsx` | 注销入口在手册卡之前、滚动内最后可交互控件；MembershipCenter H5 header | **保持**：页面顺序与 H5 header 不变；注销测试仍通过；新独立页头部/返回由 `membership-handbook-3780.test.jsx` 另测 | #3612/#3765 契约不被本次信息架构调整破坏 |
| `backend/services/media_cleanup_test.go` | `TestGCOrphans_ExemptsFaceCapture` 断言 GCOrphans 立即删除未注册文件、豁免 face_captures、删除过期 content_image | **保持不改**：`GCOrphans` 现有行为与豁免不变；新增测试锁定保存对账+每日维护入口；历史测试不改 | 只补调度入口与回归测试，不改变已有 GC 语义 |

## Input Truth & Tool Preflight

- **Source of truth**：
  1. PC 编辑器唯一 source：`frontend-pc/src/components/RichTextEditor.jsx` + `frontend-pc/src/utils/richTextEditor.js`；Quill 行为见 `frontend-pc/node_modules/quill/core/selection.js`、`modules/toolbar.js`；
  2. 内容保存与引用对账：`backend/handlers/settings.go::UpsertGlobalSetting` → `services.MediaRegistry.ReconcileHTMLRefs`；孤儿 GC：`backend/services/media_cleanup.go::GCOrphans` / `MediaCleanupService.Start`；媒体文档：`docs/topics/media/media_directory.md`；
  3. 移动端路由/注册权威：`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/pages-weapp/*/index.tsx` / `index.config.ts`；页面渲染共用 `RichContent`；
  4. PC API 契约：`frontend-pc/src/services/api.js` 的 `api.uploadFile('/upload', formData)`；后端既有路由 `POST /api/upload`、`GET /api/public/settings/:key`、`PUT /api/admin/content/:key`（`bash scripts/api-endpoint-check.sh --extract` 核对）；
  5. 现有测试基线：`frontend-pc/tests/*.test.mjs` 为 `node --test`（无 jsdom/vitest）；移动端 `npm run smoke` 为 vitest + jsdom；真实 PC DOM 证据沿用 `scripts/verify-3733-ui.mjs` esbuild + headless Chromium（Chromium 缺失 exit 2 不得 SKIP）。
- **差异/基线核对（只读命令）**：
  - `rg -n "ArrowLeft|lucide-react" frontend-mobile/src/pages/OrderDetail.jsx` → line 33 import 缺 `ArrowLeft`、line 471 已渲染 `<ArrowLeft size={20} />`（#3756/#3765 合并基线回归，Rev 2 D5 修复）；
  - `rg -n "getSelection\\(true\\)|insertImageAtCursor|createImageHandler|RichTextEditor" frontend-pc/src frontend-pc/tests` → F1/F2/F7 位置确认；
  - `rg -n "ReconcileHTMLRefs|GCOrphans|MediaCleanupService|media_orphan_grace_days" backend docs/topics/media` → F3 确认保存对账已有、每日 ticker 缺 GC；
  - `rg -n "showHandbook|H5PageHeader|toWeappRoute|pages-weapp/.*/index" frontend-mobile/src frontend-mobile/scripts/page-smoke` → F4/F5/F6；
  - `bash scripts/api-endpoint-check.sh --extract | rg "public/settings|admin/content|/upload"` → `GET /api/public/settings/:id`、`PUT /api/admin/content/:id`、`POST /api/upload` 均存在（`:id` 为检查器归一化占位符）。
- **损坏输入/拒绝规则**：
  1. 若实现把图片插入改为「总是追加到末尾/开头」而非捕获工具栏点击时选区 → 违反 Issue 1，R1/R2 判红，回 Architect；
  2. 若上传中无覆盖层或允许重复触发（重复 upload 请求 >1）→ 违反 Issue 2，R1/R2 判红；
  3. 若删除图片采用保存时立即物理删除、或无宽限期/无引用对账 → 违反 Issue 3 策略与防误删要求，R3/R8 判红；
  4. 若会员中心仍渲染 `RichContent`/折叠展开，或 weapp 使用 H5 短路径导致跳转静默失败 → 违反 Issue 4 与 `docs/spec/ui/ui.md`，R4/R5/R7/R8 判红；
  5. 若把 `frontend-mobile/src/pages/MembershipHandbook.jsx` 复制成 weapp 独立业务副本，或引入原生 HTML 交互标签 → 违反跨端复用/weapp 可达性红线，R7 wxml 探针/代码审计判红。
- **工具盲区与 preflight**：
  1. `frontend-pc` 无 jsdom/vitest，纯函数用 `node --test`，真实 UI 用 esbuild+headless Chromium（沿用 #3733）；Chromium 缺失 = exit 2（不可 SKIP）；
  2. `frontend-mobile` DOM 用 vitest/jsdom + `render/fireEvent/screen`（R4/R5），weapp 原生控件可达性由 R4 静态断言 + R7 `build:weapp` 后 `dist-weapp` wxml 原生标签探针覆盖；
  3. 后端 SQLite 服务测试不依赖真实 PG；局部 DDL 仅用于 `services` 测试（非 `handlers` fixture 契约范围），测试结束清理测试文件；`GCOrphans` 目录清扫使用本地 `./uploads/media` 测试 key 并在 defer 清理；
  4. 未选中 `contract-check`/`api-path-check` 之外模块：确认无 API 契约/模型结构变更，无新增迁移文件；`docs/cases/h5-weapp-differences.md` 无新差异；`i18n` 沿用既有中文与 `t()`；
  5. 本轮 `/analyze` 不执行任何构建/测试/Chromium；由 `/work` 在 heavy 结点持锁运行并写持久 artifact。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 PC 光标插入：工具栏 handler 同步阶段捕获 `{index,length}` 并在上传成功后使用捕获选区；不得依赖异步后 `getSelection(true)`（其默认 savedRange 为 `Range(0,0)`） | Architect（依据 Quill 源码与 Issue 1） | 已锁定：R1 `RT3780_CURSOR_CAPTURED_AT_CLICK=1` / `RT3780_CURSOR_INSERT_AT_SAVED_RANGE=1`；R2 `UI3780_CURSOR_MIDDLE_INSERT=1` / `UI3780_NOT_INSERTED_AT_START=1` | 阻塞实现；仍落开头即 FAIL |
| D2 上传中 UI：`RichTextEditor` 本地 `uploading` state → 覆盖层「上传中...」+ handler `uploading` 守卫；`modules` 仍 `useMemo([])` 稳定引用、保留 #1927 防 regenerate；成功/失败 finally 复位 | Architect | 已锁定：R1 状态/重复触发/失败复位 token；R2 overlay 可见/重复点击阻断/完成后消失 token | 阻塞实现；缺覆盖层或重复上传即 FAIL |
| D3 孤儿清理策略：保存时 `ReconcileHTMLRefs` 标记 + 宽限期 `media_orphan_grace_days`（默认 30 天）+ 每日 ticker `runScheduledMaintenance()` 调用 `clean()` 与 `GCOrphans(false)`；启动首次仅 `clean()` 不立即扫孤儿；保留 `--gc-media`；不立即删物理文件、不改 API/DDL | Architect（依据 Issue 3 与 #1692 既有机制） | 已锁定：R3 `GO3780_RECONCILE_REMOVED_UNREFERENCED=1`、`GO3780_GC_DELETES_UNREFERENCED_AFTER_GRACE=1`、`GO3780_SCHEDULED_MAINTENANCE_RUNS_GC=1`、`GO3780_SCHEDULER_WIRED=1`；R8 `DOC3780_MEDIA_DAILY_GC=1` | 阻塞实现；立即删除/无宽限/未接 daily 调度即 FAIL |
| D4 移动端采用独立页方案：共享 `MembershipHandbook.jsx` + H5 `/membership-handbook` + weapp `/pages-weapp/membership-handbook/index`；入口卡保留会员中心底部（注销危险入口之后）；接受 #3377 旧折叠断言翻转且保持 token 兼容 | Architect（依据 Owner 建议与 H5/weapp 一致要求） | 已锁定：R4 路由/入口/独立页/回退/weapp token；R5 #3377/#3612/#3765 回归 token；R8 `DOC3780_UI_HANDBOOK_PAGE=1` | 阻塞实现；仍内联折叠或双端入口不一致即 FAIL |
| D5 Core Update：先更新 `docs/spec/ui/ui.md` 与 `docs/topics/media/media_directory.md` 再改代码 | Architect | 已锁定：R8 `DOC3780_UI_RICHTEXT_CURSOR=1` / `DOC3780_UI_RICHTEXT_UPLOADING=1` / `DOC3780_NEGATIVE_ACCORDION_REMOVED=1` | 文档未同步即 FAIL |
| D6 证据分层：PC 纯函数 `node --test`（R1）、真实 DOM Chromium（R2）、后端 SQLite 服务测试（R3）、移动端 vitest/jsdom `render/fireEvent/screen`（R4/R5）、构建/lint（R6/R7）、文档静态（R8）；light analyze 不跑重命令 | Architect | 已锁定：Evidence Types 标注 + 合同命令均 `bash scripts/verify-3780.sh rX` | 缺行/用 build 替代 UI 渲染即 FAIL |
| D7 API/结构契约：不新增/修改端点、请求体、响应结构、模型或迁移；仅复用 `GET /api/public/settings/:key`、`PUT /api/admin/content/:key`、`POST /api/upload` | Architect（依据 #3780 范围与 `api-endpoint-check.sh`） | 已锁定：F8 与 `api-endpoint-check.sh --check` 须 `UNKNOWN=0`；无 migration | 需要改契约即回 Architect 另立，不在本单扩面 |
| D8 未知 selector 标签 `enhancement` / `status:todo` 为流程/性质标签，不登记为 checks 模块；不静默忽略；未选中模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED` | Architect | 已锁定：计划头部记录 WARN 与 dropped 说明 | 未知模块被遗漏则计划不完整，回 Architect |
| D9 生产/预生产运行 `--gc-media` 或实际删除线上孤儿文件不属本单执行范围；本单只交付代码+测试+文档；如需运维首次观察写入 Work Summary 作为部署侧说明 | Architect / Owner | 已锁定：Out of Scope 显式排除；不阻塞代码验收 | 不阻塞；不得把未完成的代码/测试写成部署侧待办 |
| D10 基线回归处理（Rev 2）：接受 Investigation Packet Option 1 —— 仅在 `frontend-mobile/src/pages/OrderDetail.jsx` 补齐缺失的 `ArrowLeft` lucide-react import 以解除 R5 全量 smoke 阻塞；不放宽 R5 合同/不忽略失败测试 | Architect（依据 Investigation Packet 与只读核验） | 已锁定：OrderDetail.jsx 列入 Files；R5 tokens 保持 `R5_SMOKE_PASS=1` / `R5_SMOKE_FAILED_COUNT=0`；R5 smoke 全绿 | 若放宽 R5 或忽略 smoke 失败 → 不接受，必须补齐 import 并重跑 R5 |

## Out of Scope

- 不修改 `POST /api/upload` 上传/压缩/登记逻辑、不修改 `media_assets` 表结构或新增迁移、不改 `ReconcileHTMLRefs` 语义、不改 `GCOrphans` 既有豁免与删除阈值算法（仅在每日 ticker 接入调度入口）。
- 不实现删除图片时的即时物理删除、不新增前端“删除孤儿”交互、不改其他媒体（instrument_media/avatar/id_photo/agreement/face_capture）清理策略。
- 不修改 PC 简化编辑器 `StaffManagement.jsx` / `TechnicianProfiles.jsx`，不新增第三份 ReactQuill 图片上传实现；`RichTextEditor` 仍为唯一图片上传富文本实现。
- 不修改 H5/weapp 其他会员中心功能、不改 `docs/cases/h5-weapp-differences.md`（H5/weapp 共用同一新页与路由，无新差异）、不改注销账号流程（#3612/#3169）与协议页（`/setting`）。
- 除 D5 补齐 `OrderDetail.jsx` 缺失 import 外，不修改订单详情页其他逻辑/样式或既有 H5 错误态标题栏行为。
- 不执行生产/预生产部署、不手动执行 `--gc-media` 清理真实数据、不修改 `scripts/verify-3733.sh` / `docs/evidence/3733/**` 历史证据与 `scripts/verify-3377.sh` 历史 runner（仅按翻转清单更新 3377 测试文件且保持 token 兼容）。
- 不新增后端 API、不修改 `docs/spec/api/api.md`（既有端点/字段不变）；不修改 IAM 相关代码或文档。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 富文本纯函数：工具栏同步捕获选区、上传后按捕获范围插入、上传中状态/重复触发防护、失败复位、#3733 回归 | `frontend-pc/src/utils/richTextEditor.js`、`frontend-pc/src/components/RichTextEditor.jsx`、`frontend-pc/tests/richTextEditor-3780.test.mjs`、`frontend-pc/tests/richTextEditor-3733.test.mjs`、`frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs` | `bash scripts/verify-3780.sh r1` | 上传延迟期间选区变化/清空；并发重复点击；上传失败/异常 | PC（Node 纯函数） | `node --test` 全绿；捕获 index=5 插入、重复上传仅 1 次、状态 true→false、失败复位、#3733 回归绿、负例判红 | `bash scripts/verify-3780.sh r1` → `docs/evidence/3780/R1-richtext-unit.txt` |
| R2 PC 会员手册真实 DOM render：段落中间光标插入、上传中覆盖层、重复点击阻断、保存 PUT 含光标位置图片、无 JS error | `frontend-pc/src/components/RichTextEditor.jsx`、`frontend-pc/src/utils/richTextEditor.js`、`scripts/verify-3780-ui.mjs` | `bash scripts/verify-3780.sh r2` | `.ql-editor` 段落中间设置选区后点击 `.ql-image`，上传延迟 400ms；期间重复点击；保存 | PC（esbuild + headless Chromium 真实 DOM render） | 图片位于段前文本后/段后文本前（非首位）；overlay 可见含「上传中」；upload 请求数=1；保存 body 在光标位置含 img；负例判开头成立 | `bash scripts/verify-3780.sh r2` → `docs/evidence/3780/R2-richtext-dom.txt` |
| R3 媒体孤儿清理：保存移除→unreferenced；宽限期后 GC 删除；仍引用/未超期保留；每日维护入口执行 GC 且 ticker 接线 | `backend/services/media_cleanup.go`、`backend/services/media_cleanup_3780_test.go` | `bash scripts/verify-3780.sh r3` | `ReconcileHTMLRefs` 保存前后；`runScheduledMaintenance()`；`GCOrphans(false)` | Backend（SQLite services 测试 + 真实本地 uploads 临时文件） | `GO3780_RECONCILE_REMOVED_UNREFERENCED=1`、`GO3780_GC_DELETES_UNREFERENCED_AFTER_GRACE=1`、`GO3780_SCHEDULED_MAINTENANCE_RUNS_GC=1`、`GO3780_SCHEDULER_WIRED=1`、两个负例=1 | `bash scripts/verify-3780.sh r3` → `docs/evidence/3780/R3-media-orphan-gc.txt` |
| R4 移动端手册独立页 DOM render：入口可见/跳转、无内联折叠、独立页富文本/静态回退、H5 标题返回、weapp 路由与跳转/无 H5 header、负例判旧折叠红 | `frontend-mobile/src/pages/MembershipCenter.jsx`、`frontend-mobile/src/pages/MembershipHandbook.jsx`、`frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`、`frontend-mobile/src/platform/navigation.js` | `bash scripts/verify-3780.sh r4` | 点击 `/membership` 手册入口；渲染 `/membership-handbook`（有/无后台内容）；env.isMiniProgram 下点击入口 | 移动端 H5 + weapp（vitest/jsdom render/fireEvent/screen） | 入口跳转成功、独立页富文本与静态回退渲染、H5 header 返回 `/membership`、weapp 路由映射/跳转正确、无旧折叠文案、负例成立 | `bash scripts/verify-3780.sh r4` → `docs/evidence/3780/R4-mobile-handbook-page.txt` |
| R5 移动端既有回归 render/fireEvent：全量 smoke（含 OrderDetail 错误态标题栏 `order-detail-error-3756`）+ #3377 会员中心滚动契约（翻转后入口跳转）、#3612 注销入口、#3765 H5 标题返回 | `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`、`frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`、`frontend-mobile/src/pages/OrderDetail.jsx` | `bash scripts/verify-3780.sh r5` | `npm run smoke` 全量（含 `order-detail-error-3756.test.jsx`）；3377 会员中心滚动/底部入口点击；3612 注销入口迁移；3765 标题栏回归 | 移动端 H5 + weapp（vitest/jsdom render/fireEvent/screen） | `npm run smoke` 无 failed（OrderDetail `ArrowLeft` import 补齐后 `order-detail-error-3756` 通过）；3377/3612/3765 对应 token 均为 1；无回归失败 | `bash scripts/verify-3780.sh r5` → `docs/evidence/3780/R5-mobile-regression.txt` |
| R6 PC + 后端 lint/build：PC 改动 ESLint（no-undef=0）+ fresh PC build + backend `go build ./...` | `frontend-pc/src/utils/richTextEditor.js`、`frontend-pc/src/components/RichTextEditor.jsx`、`backend/services/media_cleanup.go` | `bash scripts/verify-3780.sh r6` | 改动文件 ESLint；`npm run build`；`cd backend && go build ./...` | PC + Backend（heavy-run 持锁） | `T3780_PC_ESLINT_EXIT=0`、`T3780_PC_ESLINT_UNDEF=0`、`T3780_PC_BUILD_EXIT=0`、`T3780_GO_BUILD_EXIT=0` | `bash scripts/verify-3780.sh r6` → `docs/evidence/3780/R6-pc-backend-build.txt` |
| R7 移动端 lint/build + weapp 可达性探针：改动 ESLint、`build:h5`、`build:weapp`、dist-weapp 无原生 HTML 标签、app.json 含新路由 | `frontend-mobile/src/pages/MembershipCenter.jsx`、`frontend-mobile/src/pages/MembershipHandbook.jsx`、`frontend-mobile/src/pages/membership-handbook/index.tsx`、`frontend-mobile/src/pages-weapp/membership-handbook/index.tsx`、`frontend-mobile/src/pages-weapp/membership-handbook/index.config.ts`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/platform/navigation.js` | `bash scripts/verify-3780.sh r7` | 改动文件 ESLint；fresh H5/weapp build；wxml 探针；`dist-weapp/app.json` 路由清单检查 | 移动端 H5 + weapp（heavy-run 持锁） | `T3780_MOBILE_ESLINT_EXIT=0`、`T3780_MOBILE_ESLINT_UNDEF=0`、`T3780_MOBILE_BUILD_H5_EXIT=0`、`T3780_MOBILE_BUILD_WEAPP_EXIT=0`、`T3780_WEAPP_WXML_NATIVE_TAGS=0`、`T3780_WEAPP_PAGE_REGISTERED=1` | `bash scripts/verify-3780.sh r7` → `docs/evidence/3780/R7-mobile-build.txt` |
| R8 文档口径：ui.md 独立页/光标/上传态、media_directory.md 每日孤儿 GC、旧折叠文案移除 | `docs/spec/ui/ui.md`、`docs/topics/media/media_directory.md` | `bash scripts/verify-3780.sh r8` | 静态断言文档章节/关键字与旧口径不存在 | 文档（静态） | 四个正例 token=1，旧折叠文案负例 token=1 | `bash scripts/verify-3780.sh r8` → `docs/evidence/3780/R8-docs-static.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 PC helper 单元 | fake Quill selection index=5/0/null + 延迟 upload promise + 重复 handler 调用 + 失败/抛错 uploadFile；既有 #3733 fixtures | `cd frontend-pc && node --test tests/richTextEditor-3780.test.mjs tests/richTextEditor-3733.test.mjs tests/richTextEditorSingleSource-3733.test.mjs`（经 verify-3780.sh r1） | `docs/evidence/3780/R1-richtext-unit.txt` |
| R2 PC DOM render | MembershipHandbookPage + mock settings/upload(delay)/PUT；`.ql-editor` 段落「前半段后半段」中间 DOM selection；`3780-cursor.png` | `node scripts/verify-3780-ui.mjs`（经 verify-3780.sh r2） | `docs/evidence/3780/R2-richtext-dom.txt` |
| R3 媒体 GC | SQLite media_assets/instrument_media/system_settings + 本地 `uploads/media/3780_*.webp`；HTML 先含 keep+drop 后仅 keep；drop last_referenced_at 回填 2020-01-01；fresh unreferenced 一条 | `cd backend && go test ./services -run 'TestMediaRegistry|TestOrphanGC3780' -count=1 -v`（经 verify-3780.sh r3） | `docs/evidence/3780/R3-media-orphan-gc.txt` |
| R4 移动端独立页 DOM render | MemoryRouter `/membership` + `/membership-handbook`；mock fetch `/public/settings/membership_handbook`（富文本 HTML / 空值）；weapp `env.isMiniProgram=true` + Taro.navigateTo spy | `cd frontend-mobile && npx vitest run scripts/page-smoke/membership-handbook-3780.test.jsx`（经 verify-3780.sh r4） | `docs/evidence/3780/R4-mobile-handbook-page.txt` |
| R5 移动端回归 smoke | 既有 smoke suite（含 `order-detail-error-3756`：`OrderDetail.jsx` 补齐 `ArrowLeft` import）+ 更新后的 #3377 会员中心用例 + #3612 + #3765 | `cd frontend-mobile && npm run smoke` + 对应 targeted 回归（经 verify-3780.sh r5） | `docs/evidence/3780/R5-mobile-regression.txt` |
| R6 PC/后端构建 | PC 改动源文件列表；backend module | `cd frontend-pc && eslint ... && npm run build`；`cd backend && go build ./...`（经 verify-3780.sh r6） | `docs/evidence/3780/R6-pc-backend-build.txt` |
| R7 移动端构建/可达性 | 改动 mobile 源文件；Taro H5/weapp 构建；`dist-weapp/**/*.wxml`；`dist-weapp/app.json` | `cd frontend-mobile && eslint ... && npm run build:h5 && npm run build:weapp` + wxml/app.json 探针（经 verify-3780.sh r7） | `docs/evidence/3780/R7-mobile-build.txt` |
| R8 文档静态 | `docs/spec/ui/ui.md`、`docs/topics/media/media_directory.md` 当前文本 | `bash scripts/verify-3780.sh r8` | `docs/evidence/3780/R8-docs-static.txt` |

### Assertions
- headers: 每个 artifact 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`（provenance），末行 `RESULT: PASS`；evidence.json `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 含 short hash
- title/section order: `MembershipCenter.jsx` 中 `account-cancel-entry-danger` 位于 `membership-handbook-entry` 之前；独立页标题 `会员规则与权益手册`；H5 返回 fallback `/membership`
- row count: R1–R8 共 8 条 Evidence Contract 与 8 条矩阵/G0 行一一对应；每条矩阵行映射一个 R 行
- ID set: R1..R8 无重复；每行断言 token 与合同逐字一致（禁止增删/改名）
- language: 用户面中文文案保持「会员规则与权益手册」「上传中...」「图片上传失败」；不泄漏 ASCII 错误串
- derived values: `insertEmbed` index = 捕获选区 index；`setSelection` = index+1；重复点击 upload 调用数=1；宽限期内 unreferenced 保留/超期删除；weapp route = `/pages-weapp/membership-handbook/index`
- provenance: 所有 artifact 在 fix commit 之后、干净 worktree 生成；R2 Chromium 退出码 0（Chromium 缺失 exit 2，不得 SKIP）；R4/R5 vitest `render/fireEvent/screen` 输出真实渲染断言
- negative: R1 无捕获/无守卫必须判红；R2 开头插入判定器必须识别负例；R3 仍引用/未超期保留；R4 旧折叠 DOM 判定器返回真且当前页面无「展开 ▼」「收起 ▲」；R7 dist-weapp wxml 原生标签数=0；R8 旧折叠文案不出现在 ui.md 手册章节

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R2 | render | esbuild + headless Chromium 真实 DOM：`render` + DOM selection + click + overlay/图片位置断言 |
| R4 | render | vitest + @testing-library：`render` / `fireEvent` / `screen` H5 + weapp 路由断言 |
| R5 | render | vitest + @testing-library：`npm run smoke` 与 #3377/#3612/#3765 回归 `render`/`fireEvent`/`screen` |
| R1 | static | `node --test` 纯函数行为 + 负例注入（非 UI 渲染证据） |
| R3 | static | Go SQLite 服务测试 + 静态调度接线断言（非 UI 渲染证据） |
| R6 | static | ESLint + fresh build + `go build ./...`（非 UI 渲染证据） |
| R7 | static | ESLint + fresh H5/weapp build + wxml 原生标签探针 + app.json 页面注册检查（构建/探针证据，UI 交互由 R4/R5 render 覆盖） |
| R8 | static | 文档静态断言（非 UI 渲染证据） |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3780.sh r1` | `docs/evidence/3780/R1-richtext-unit.txt` | `RT3780_CURSOR_CAPTURED_AT_CLICK=1` `RT3780_CURSOR_INSERT_AT_SAVED_RANGE=1` `RT3780_SELECTION_RESTORED_AFTER_UPLOAD=1` `RT3780_UPLOAD_STATE_START_END=1` `RT3780_UPLOAD_STATE_RESET_ON_FAILURE=1` `RT3780_DUPLICATE_UPLOAD_BLOCKED=1` `RT3780_3733_REGRESSION=1` `RT3780_NEGATIVE_NO_CAPTURE_RED=1` `RT3780_NEGATIVE_NO_GUARD_RED=1` `R1_EXIT=0` | 同左（token 全为 1，exit 0） | 不捕获选区仍落 index=0、重复点击 upload 计数=2、失败未复位、#3733 回归失败或自检 FAIL/ERROR/MISMATCH/ANOMALY → 对应 token 归零即 FAIL | dev |
| R2 | `bash scripts/verify-3780.sh r2` | `docs/evidence/3780/R2-richtext-dom.txt` | `UI3780_HANDBOOK_LOAD=1` `UI3780_CURSOR_MIDDLE_INSERT=1` `UI3780_NOT_INSERTED_AT_START=1` `UI3780_UPLOAD_OVERLAY_VISIBLE=1` `UI3780_DUPLICATE_CLICK_BLOCKED=1` `UI3780_OVERLAY_GONE_AFTER_UPLOAD=1` `UI3780_SAVE_PUT_HAS_CURSOR_IMAGE=1` `UI3780_NO_JS_ERRORS=1` `UI3780_NEGATIVE_AT_START_DETECTED=1` `R2_EXIT=0` | 同左（token 全为 1，exit 0） | 图片在首位、overlay 不可见、重复点击 upload 计数>1、保存 body 图片不在光标处、JS error、Chromium 缺失（exit 2）→ 对应 token 归零/非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3780.sh r3` | `docs/evidence/3780/R3-media-orphan-gc.txt` | `GO3780_RECONCILE_REMOVED_UNREFERENCED=1` `GO3780_GC_DELETES_UNREFERENCED_AFTER_GRACE=1` `GO3780_SCHEDULED_MAINTENANCE_RUNS_GC=1` `GO3780_SCHEDULER_WIRED=1` `GO3780_NEGATIVE_REFERENCED_KEPT=1` `GO3780_NEGATIVE_FRESH_UNREFERENCED_KEPT=1` `R3_EXIT=0` | 同左（token 全为 1，exit 0） | 移除未标 unreferenced、超期未删、仍引用/未超期被误删、ticker 未接线 `runScheduledMaintenance`/`GCOrphans(false)` → 对应 token 归零即 FAIL | dev |
| R4 | `bash scripts/verify-3780.sh r4` | `docs/evidence/3780/R4-mobile-handbook-page.txt` | `M3780_ENTRY_VISIBLE=1` `M3780_ENTRY_NAVIGATES_H5=1` `M3780_INLINE_ACCORDION_REMOVED=1` `M3780_PAGE_RENDERS_RICH=1` `M3780_PAGE_FALLBACK_STATIC=1` `M3780_H5_HEADER_BACK=1` `M3780_WEAPP_ROUTE_MAP=1` `M3780_WEAPP_NAVIGATE=1` `M3780_WEAPP_NO_H5_HEADER=1` `M3780_NEGATIVE_OLD_ACCORDION_RED=1` `R4_EXIT=0` | 同左（token 全为 1，exit 0） | 仍内联折叠、入口不跳转、独立页不渲染富文本/回退、H5 无标题/返回、weapp 路由缺失或走了短路径、负例判不红 → 对应 token 归零即 FAIL | dev |
| R5 | `bash scripts/verify-3780.sh r5` | `docs/evidence/3780/R5-mobile-regression.txt` | `R5_3377_MEMBERSHIP_PASS=1` `R5_3612_PASS=1` `R5_3765_PASS=1` `R5_SMOKE_PASS=1` `R5_SMOKE_FAILED_COUNT=0` `R5_NEGATIVE_MISSING_TOKEN_RED=1` `R5_EXIT=0` | 同左（token 全为 1，failed count 0，exit 0） | 全量 smoke 有 failed、3377/3612/3765 任一 token 缺失或为 0、负例未判红 → 对应 token 归零即 FAIL | dev |
| R6 | `bash scripts/verify-3780.sh r6` | `docs/evidence/3780/R6-pc-backend-build.txt` | `T3780_PC_ESLINT_EXIT=0` `T3780_PC_ESLINT_UNDEF=0` `T3780_PC_BUILD_EXIT=0` `T3780_GO_BUILD_EXIT=0` `R6_EXIT=0` | 同左（exit 0，undef 0） | ESLint 非 0/no-undef>0、PC fresh build 非 0、`go build ./...` 非 0 或自检异常 → 对应 token 非 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3780.sh r7` | `docs/evidence/3780/R7-mobile-build.txt` | `T3780_MOBILE_ESLINT_EXIT=0` `T3780_MOBILE_ESLINT_UNDEF=0` `T3780_MOBILE_BUILD_H5_EXIT=0` `T3780_MOBILE_BUILD_WEAPP_EXIT=0` `T3780_WEAPP_WXML_NATIVE_TAGS=0` `T3780_WEAPP_PAGE_REGISTERED=1` `R7_EXIT=0` | 同左（exit 0，undef 0，native tags 0，page registered 1） | ESLint 非 0/no-undef>0、H5/weapp build 非 0、wxml 含原生 HTML 标签、dist app.json 缺新页 → 对应 token 非 0/0 即 FAIL | dev |
| R8 | `bash scripts/verify-3780.sh r8` | `docs/evidence/3780/R8-docs-static.txt` | `DOC3780_UI_HANDBOOK_PAGE=1` `DOC3780_UI_RICHTEXT_CURSOR=1` `DOC3780_UI_RICHTEXT_UPLOADING=1` `DOC3780_MEDIA_DAILY_GC=1` `DOC3780_NEGATIVE_ACCORDION_REMOVED=1` `R8_EXIT=0` | 同左（token 全为 1，exit 0） | ui.md §2.21 仍写内联展开/收起、§3.34 缺光标捕获或上传覆盖层、media_directory 未写每日 GC、旧折叠文案仍命中 → 对应 token 归零即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3780/R1-richtext-unit.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R2-richtext-dom.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R3-media-orphan-gc.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R4-mobile-handbook-page.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R5-mobile-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R6-pc-backend-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R7-mobile-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3780/R8-docs-static.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Workload

- Size: L
- Basis: 4 个独立但同属 #3780 验收点的子域（PC 编辑器行为、后端媒体 GC 调度、移动端独立页、文档口径）；约 30 个实现/测试/证据文件；8 条证据合同行；无 migration/外部依赖/新 API
- Confidence: high

### Files（变更文件清单）

- `frontend-pc/src/utils/richTextEditor.js`
- `frontend-pc/src/components/RichTextEditor.jsx`
- `frontend-pc/tests/richTextEditor-3780.test.mjs`
- `frontend-pc/tests/richTextEditor-3733.test.mjs`
- `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`
- `backend/services/media_cleanup.go`
- `backend/services/media_cleanup_3780_test.go`
- `frontend-mobile/src/pages/MembershipCenter.jsx`
- `frontend-mobile/src/pages/MembershipHandbook.jsx`
- `frontend-mobile/src/pages/membership-handbook/index.tsx`
- `frontend-mobile/src/pages-weapp/membership-handbook/index.tsx`
- `frontend-mobile/src/pages-weapp/membership-handbook/index.config.ts`
- `frontend-mobile/src/app.config.ts`
- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/platform/navigation.js`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`
- `frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`
- `scripts/verify-3780-ui.mjs`
- `scripts/verify-3780.sh`
- `docs/spec/ui/ui.md`
- `docs/topics/media/media_directory.md`
- `docs/evidence/3780/plan.md`
- `docs/evidence/3780/R1-richtext-unit.txt`
- `docs/evidence/3780/R2-richtext-dom.txt`
- `docs/evidence/3780/R3-media-orphan-gc.txt`
- `docs/evidence/3780/R4-mobile-handbook-page.txt`
- `docs/evidence/3780/R5-mobile-regression.txt`
- `docs/evidence/3780/R6-pc-backend-build.txt`
- `docs/evidence/3780/R7-mobile-build.txt`
- `docs/evidence/3780/R8-docs-static.txt`
- `docs/evidence/3780/evidence.json`
- `docs/evidence/3780/pre-ready-3780.json`

Model: deepseek/deepseek-flash


