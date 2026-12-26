## Accepted Plan (Rev 1)

Issue: #3762 — [Follow-up of #3617] [Enhancement][H5/weapp] 员工乐器管理搜索与触底追加、操作记录照片点击预览
Checks-Index: v1
Tags: enhancement, code:js, ui, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement" --files "frontend-mobile/src/pages/StaffInstruments.jsx,frontend-mobile/src/pages/StaffInstrumentDetail.jsx,frontend-mobile/src/platform/browser.js,frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx,frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx,scripts/verify-3762.sh,docs/evidence/3762/plan.md,docs/evidence/3762/R1-staff-instruments-search.txt,docs/evidence/3762/R2-staff-instruments-pagination.txt,docs/evidence/3762/R3-activity-media-preview.txt,docs/evidence/3762/R4-regression-build.txt,docs/evidence/3762/evidence.json,docs/evidence/3762/pre-ready-3762.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`（`enhancement` 是 Issue 标签而非 checks 模块名，登记于 Decision Lock D6）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行（`frontend-ui-interaction-check` / `render-smoke-check`：R1–R3 以 vitest jsdom 真实 `render(` + `fireEvent` + `screen` 覆盖 H5/weapp 可点击控件、搜索、触底追加与媒体预览，R4 做 fresh weapp 构建 + wxml 探针；`core-doc-check` / `core-update-audit`：已只读核对 `docs/spec/ui/ui.md` 仅有路由表、无冲突口径，本单无 Core Update；`frontend-diag`：无 JS 运行时错误/白屏诉求，直接以源码根因与真实 render 定位；`i18n-scan`：只复用现有中文文案，不新增 locale 分支；`presentation-contract`：仅复用现有页面内联样式与既有平台预览入口，无 section/locale/export 体系变更；`contract-check`：已核对 `GET /api/instruments` 的 `sn` 查询参数与 `activity-log` 响应 `{code,data:{sessions:[{events:[{media:[{url,batch_type,file_type}]}]}]}}` 消费路径一致，无后端/结构变更）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go build/test`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md` 仅列路由 `StaffInstruments` / `StaffInstrumentDetail`，无与本单冲突的行为口径；本单不改核心文档）。

## 现状核对（只读，baseline `origin/develop` @ `42921dce3`）

| # | 事实 | 位置（origin/develop，可复现） | 说明 |
|---|------|--------------------------------|------|
| F1 | 后端 `GET /api/instruments` 已支持 `sn` 查询参数（`sn ILIKE %sn%`，大小写不敏感子串），且已文档化；本单不新增/修改后端端点 | `backend/handlers/api.go:443-520`（`sn` 过滤 466-468）；`docs/spec/api/api.md:2336,2361`；`backend/main.go:367` | 前端只需把搜索关键字作为 `sn=` 传入，空值不传；无需后端改动 |
| F2 | `StaffInstruments.jsx` 请求 URL 只含 `page` / `pageSize` / 可选 `category_id`，没有 SN 搜索输入或 `sn` 参数；浮层/分类筛选按钮之外无搜索控件 | `frontend-mobile/src/pages/StaffInstruments.jsx:67-88,115-143` | 缺 SN 搜索与清空恢复入口 |
| F3 | 分页为手动「加载更多」按钮：点击仅 `setPage(p+1)`，effect 置 `loading=true` 后以 `setInstruments(result.data?.list || [])` 整体替换当前列表，`loading` 分支把整页替换成「加载中...」→ 列表高度塌陷、滚动回顶部、只显示第 2 页 | `frontend-mobile/src/pages/StaffInstruments.jsx:29-37,67-88,145-195` | 需改为触底自动追加、去重、保留第一页与滚动位置；不整体替换 |
| F4 | 页面根是普通 `View`（`min-h-screen pb-24`），虽 import 了 `ScrollView` 但未使用；无 `onScrollToLower`；无 H5 `ScrollView` 滚动契约（`flex: 1 1 0%` + `minHeight: 0` + `overflowY: auto`） | `frontend-mobile/src/pages/StaffInstruments.jsx:4,106-107`；参照已收敛页 `frontend-mobile/src/pages/InstrumentLossManage.jsx:88-100`、`frontend-mobile/src/pages/StaffOrders.jsx:209-218` | 需改为 flex 纵向根 + 独立 `ScrollView`（页首/筛选/搜索在滚动区外，列表在滚动区内部普通 `View` 中，weapp padding 约束见 AGENTS §#1514） |
| F5 | 操作记录 `event.media` 缩略图直接 `src={m.url}`（未走 `photoSrc` 补全 origin/裸 key），image/video 仅渲染缩略图且无任何 `onClick`；video 也以 `<Image>` 显示封面叠 `▶` | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:343-366`；`frontend-mobile/src/utils/media.js:22-29` | 需 `photoSrc` 归一化、图片点击 `previewImage`（多图）、视频点击打开视频预览、图片/视频混排回归 |
| F6 | H5 `previewImage({urls, current})` 仅渲染单个 `current`，忽略 `urls`、无多图切换；weapp `previewImage` 委托 `Taro.previewImage` 原生支持多图 | `frontend-mobile/src/platform/browser.js:245-263`；`frontend-mobile/src/platform/index.weapp.js:149` | 需增强 H5 `previewImage` 支持多图切换（保留 z-index 9999 覆盖层与 `img` 结构，兼容 `instrument-loss-2615` 既有断言）；weapp 不动 |
| F7 | `activity-log` 响应 `data.sessions[].events[].media[]` 字段为 `{url, batch_type, file_type}`，`file_type` 为 `image` 或 `video`；`url` 可能是 `/uploads/media/...` 相对路径或完整 URL | `backend/handlers/activity_log.go:128-207`；`frontend-mobile/src/pages/StaffInstrumentDetail.jsx:343-366` | 前端按 `photoSrc(m.url)` 归一化；per-event 收集 image URL 列表传给 `previewImage` |
| F8 | 测试基线：vitest jsdom + `@testing-library/react`；`taro-shim.js` 的 `ScrollView` 已支持 `onScrollToLower`（按 `scrollTop/clientHeight/scrollHeight` 触底判定）；`StaffInvoice` 相关既有测试 `staff-instrument-detail-3229` / `staff-instrument-path-param-3389` 以 `activity-log sessions: []` 夹具运行；`instrument-loss-2615` 断言 H5 preview overlay（z-index 9999 的 `img`） | `frontend-mobile/vitest.config.js`；`frontend-mobile/src/taro-shim.js:40-95`；`frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`；`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx`；`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx:26-28,83` | 新测试用真实 `render(` + `fireEvent` + `screen`，R4 定向回归覆盖上述 3 个既有测试 |

## 变更设计（实现前锁定）

### D1 `StaffInstruments.jsx`：SN 搜索（H5/weapp 共用唯一 .jsx）

1. **状态与 URL**：
   - 新增 `searchInput`（输入框受控值）与 `activeSn`（已生效的 trim 后的搜索关键字，初始 `''`）。
   - 抽出纯函数 `buildInstrumentsUrl(baseUrl, { page, pageSize, categoryId, sn })`：`${baseUrl}/instruments?page=${page}&pageSize=${pageSize}`；`categoryId` 非空追加 `&category_id=${encodeURIComponent(categoryId)}`；`sn` 非空追加 `&sn=${encodeURIComponent(sn)}`（调用方已 trim）；不重复拼接 `/api`（`env.apiBaseUrl` 为 `/api`，`apiFetch` 不自动加前缀，Contract C 单一前缀）。
   - `useEffect` 依赖 `[activeSn, effCategory]` 重新拉取第 1 页（并重置 `pageRef=1`、清空旧列表、seq++ 竞态保护）；`loadMore` 的 callback 依赖 `[baseUrl, activeSn, effCategory]`，始终携带当前 `sn` 与 `category_id`。
2. **搜索交互（锁定、无 debounce）**：
   - 搜索栏位于分类筛选区下方（滚动区外）：Taro `Input` + 平台 `getInputValue`；`value={searchInput}`；`data-testid="staff-instruments-search-input"`；placeholder「输入 SN 搜索」；输入变化仅更新 `searchInput`；当输入被清空为空白且 `activeSn` 非空时立即 `setActiveSn('')`（清空即恢复默认列表）。
   - 可见「搜索」按钮 `View data-testid="staff-instruments-search-submit"`（文字「搜索」），`onClick={handleSearch}`；`handleSearch(rawValue)`：`const next = String(rawValue ?? searchInput).trim()`；`next === ''` 时若 `activeSn` 非空则 `setActiveSn('')`（恢复默认列表），否则不发任何请求、不改状态；`next !== ''` 时 `setActiveSn(next)`（若与当前相同则保持幂等，不重复请求）。
   - weapp：`Input` 带 `confirmType="search"` + `onConfirm={e => handleSearch(getInputValue(e))}`；H5：`onKeyDown={e => e.key === 'Enter' && handleSearch()}`（沿用 `StaffOrders.jsx` #3732 既有跨端模式）。
   - 可见「清空」按钮 `View data-testid="staff-instruments-search-clear"`（`searchInput` 或 `activeSn` 非空时渲染，文字「清空」），`onClick` 同时 `setSearchInput('')` 与 `setActiveSn('')`，触发第 1 页无 `sn` 请求恢复默认列表。
   - 分类筛选（顶级/二级）继续存在；切换分类保留 `activeSn` 并同时携带 `category_id` 与 `sn`；切换分类/搜索均重置到第 1 页。列表卡片点击导航行为不变（H5 `/staff/instrument?id=`，weapp `/pages-weapp/staff-instrument-detail/index?id=`）。
   - 样式遵循 #3732 教训：搜索行 `display:flex; alignItems:center; boxSizing:border-box`；输入容器 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:border-box`；`Input` `width:100%; height:40px; boxSizing:border-box`；按钮 `flexShrink:0; height:40px; boxSizing:border-box`；不新增 weapp 注意的禁用类（无 `space-y`、分数类、`active:`、透明度、任意值类）；新增控件只用 Taro 组件（`View`/`Text`/`Input`），不引入原生 HTML 标签。

### D2 `StaffInstruments.jsx`：触底自动追加（去重、保留滚动位置）

1. **滚动容器布局契约**：
   - 根 `View` 使用内联 `style={{ backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', height: '100vh' }}`（`data-testid="staff-instruments-root"`）。
   - H5 页首标题条（`!env.isMiniProgram`）、分类筛选行、搜索栏放在 `ScrollView` 之外（`flexShrink: 0`）；列表放入 `ScrollView`：
     - `<ScrollView data-testid="staff-instruments-scroll" scrollY onScrollToLower={loadMore} lowerThreshold={50} style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>`
     - 滚动区内首个子容器 `<View style={{ padding: '12px 16px 96px', boxSizing: 'border-box' }}>`，列表、底部加载态文字均在其中；悬浮 `+` 按钮保留在根内、滚动区外（现行为不变）。
   - weapp 端 `ScrollView scrollY` 原生生效；H5 端依赖 `taro-shim.js` 的 `onScrollToLower` 与上述三条 H5 滚动契约（`flexBasis=0%`、`minHeight=0`、computed `overflowY=auto`）。
2. **分页状态机（沿用 `StaffOrders` #3699 模式 + 去重）**：
   - refs：`reqSeqRef`（递增序号丢弃旧响应）、`pageRef`（已成功加载页码，初始 1）、`loadingRef`（首屏加载中）、`loadingMoreRef`（追加中）、`hasMoreRef`。
   - state：`instruments`、`total`、`loading`（仅首屏/筛选切换）、`loadingMore`（追加中）。**不再有 `page` state 触发替换**，不再渲染「加载更多」按钮。
   - 首屏/筛选切换：`seq=++reqSeqRef.current`；重置 `pageRef=1`、`loadingRef=true`、`loadingMoreRef=false`、`hasMoreRef=true`；`setInstruments([])`；`setLoading(true)`；请求 page=1；响应 `code===20000` 时（且 seq 匹配）`setInstruments(list)`、`total=Number(data.total)||0`、`hasMoreRef.current = total > PAGE_SIZE`；失败时（seq 匹配）保留空列表并 `console.error`；finally（seq 匹配）`loadingRef=false; setLoading(false)`。
   - `loadMore`：守卫 `if (loadingRef.current || loadingMoreRef.current || !hasMoreRef.current) return`；`seq=reqSeqRef.current`；`nextPage=pageRef.current+1`；`loadingMoreRef=true; setLoadingMore(true)`；请求 `buildInstrumentsUrl(... page=nextPage, sn=activeSn, categoryId=effCategory)`；响应 `code===20000` 且 seq 匹配：`pageRef.current = nextPage`、`setInstruments(prev => mergeUniqueInstruments(prev, list))`（按 `String(id)` 去重，保留先前项）、`total=Number(data.total)||0`、`hasMoreRef.current = nextPage*PAGE_SIZE < total`；响应失败或 catch 时**不推进 `pageRef`**（可重试同一页）、`console.error`；finally（seq 匹配）`loadingMoreRef=false; setLoadingMore(false)`。
   - 追加渲染：未 `loading` 时始终渲染当前 `instruments` 列表（不因 `loadingMore` 替换或清空列表）；底部 `loadingMore` 时显示「加载中...」文字（`data-testid="staff-instruments-loading-more"`），`!hasMore && instruments.length > 0` 时显示「没有更多了」（`data-testid="staff-instruments-no-more"`）；空结果显示「暂无乐器」或搜索无结果「未找到匹配的乐器」（`activeSn` 非空）。
   - 滚动位置保持：追加仅向现有列表尾部追加节点，不改 `ScrollView` key / 不重建列表容器、不设置 `scrollTop`/不导航；首屏 `loading` 仅用于首次/筛选切换，追加期间列表 DOM 与滚动位置不变。
   - 旧「加载更多」按钮及其 `page` state 移除；`parseImages` / 缩略图占位逻辑、丢失/恢复入口、权限门控 `+` 按钮与 OptionSheet 分类筛选逻辑保持。

### D3 `StaffInstrumentDetail.jsx` + `platform/browser.js`：操作记录媒体预览（多图/视频/混排）

1. **URL 归一化与渲染顺序**：
   - 导入 `previewImage` from `../platform`、`photoSrc` from `../utils/media`、`Video` from `@tarojs/components`。
   - 对每个 event，按 `event.media` **原始数组顺序**渲染 `file_type` 为 `image` 或 `video` 的项（未知 `file_type` 忽略），`src`/视频地址统一 `photoSrc(m.url)`（相对 `/uploads/media/...`、裸 key、完整 URL 均正确补全 origin；weapp `<Image>`/`<Video>` 需要绝对地址）。
   - 图片缩略图：`<Image data-testid="staff-activity-image" src={photoSrc(m.url)} mode="aspectFill" className="w-16 h-16 rounded object-cover" onClick={...} />`（或用可点击 `View` 包裹；保持 Taro 组件）。点击时 `const images = event.media.filter(x => x.file_type === 'image').map(x => photoSrc(x.url)); previewImage({ urls: images, current: photoSrc(m.url) })`（多图支持，`urls` 至少含当前图）。
   - 视频缩略图：保持现有封面叠 `▶` 视觉；`<View data-testid="staff-activity-video-thumb" onClick={() => setPreviewVideoUrl(photoSrc(m.url))}>`。点击后渲染全屏视频预览层（固定覆盖层，`data-testid="staff-activity-video-overlay"`）：`<Video src={previewVideoUrl} controls style={{ width: '100%', maxHeight: '100%' }} />` + 关闭按钮（`data-testid="staff-activity-video-close"`，点击 `setPreviewVideoUrl(null)`）；背景点击可关闭（内部视频容器阻止冒泡，兼容跨端事件 `stopPropagation` 可选）。不使用原生 HTML `<video>`/`<div>` 标签；weapp 使用 Taro `Video` 原生组件。
   - 图片预览与视频预览互不混用：点击视频不得触发 `previewImage`；点击图片不得打开视频层。
2. **H5 `previewImage` 多图能力（`frontend-mobile/src/platform/browser.js`，weapp `index.weapp.js` 不改）**：
   - 保持现有函数签名 `previewImage({ urls = [], current = '' })` 与 z-index 9999 全屏覆盖层、`img` 原始尺寸可滚动语义、右上角关闭按钮（`✕`、z-index 10000）不变；新增多图导航。
   - 归一化：`const list = Array.isArray(urls) && urls.length > 0 ? urls.filter(Boolean) : (current ? [current] : [])`；空列表直接 return；起始索引 `idx = Math.max(0, list.indexOf(current))`（`current` 不在列表则 0）；`show(i)` 更新 `img.src = list[i]`，同步重置图片尺寸（沿用 `onload` naturalWidth/naturalHeight 逻辑）。
   - 覆盖层 `div` 仍为 `position:fixed;inset:0;z-index:9999;background:#000;overflow:auto`（既有测试按 `style.zIndex === '9999'` 查找 overlay）；`img` 加 `data-testid="preview-image"`。
   - 当 `list.length > 1`：渲染上一张/下一张按钮（`data-testid="preview-prev"` 文本 `‹`、`data-testid="preview-next"` 文本 `›`，固定居中左右，切换到 `(idx ± 1 + len) % len` 循环）与计数 `data-testid="preview-counter"` 文本 `${idx + 1} / ${len}`；单图时不渲染导航/计数（保持旧单图行为）。关闭按钮移除容器（并清理已注册监听，如有）；不破坏 `instrument-loss-2615` 既有断言（overlay 内仍有 `img` 且 `src` 为点击时的 `current`）。

### D4 测试与证据 runner

1. 新增 `frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor`；`emit` 双写 stdout 与 `VERIFY_TOKEN_FILE`；默认员工 token；`MemoryRouter` 挂 `/staff/instruments` 与详情探针）：
   - `#3762 SEARCH H5` / `#3762 SEARCH WEAPP`：fixture 含 `cs05` 与其它 SN（如 `ab12`），记录每次 `/instruments` 请求 URL；验证输入受控、搜索按钮/Enter 发 `sn=cs05` 列表请求、结果仅保留匹配项、空白不发请求（负例）、清空恢复全量且请求无 `sn`、搜索态切换分类携带 `category_id`+`sn`（H5）；weapp 分支切换 `env.isMiniProgram=true` 验证按钮/清空/空白不发请求（`Taro.navigateTo` 不被搜索触发）。
   - `#3762 PAGINATION`：45 条 fixture（pageSize=20，共 3 页），page2 故意包含 1 条重复 id + 新 id；挂载后等待首屏 20 条；断言根/滚动容器布局契约（flexBasis 0%、minHeight 0、computed overflowY auto、`[data-scroll-y]`）；设置 scrollTop=600、clientHeight=600、scrollHeight=1200 触发 `scroll` 事件加载 page2，断言首屏项与追加项都在 DOM、无重复、scrollTop 仍为 600、无全列表「加载中...」替换、无「加载更多」按钮；未触底（scrollTop=0）不请求 page2（负例）；带 `activeSn=cs05` 时触底请求仍含 `sn=cs05`；page2 首次失败（stub 500/422）后 `pageRef` 不推进，再次触底重试 page2 成功追加；weapp 环境同样触底追加。
2. 新增 `frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx`：
   - fixture：`activity-log` 返回 `in_lease → returning` 与 `returning → pending_damage_response` 事件，`media` 含相对路径图片 `/uploads/media/photo-a.jpg`、裸 key 图片 `photo-b.webp`、视频 `/uploads/media/return-video.mp4`，按 `[imageA, video, imageB]` 混排；断言缩略图 `src` 为 `photoSrc` 绝对地址（负例：不含裸相对路径）；点击 imageA 打开 overlay 且 `preview-image` src=imageA、`preview-counter` 为 `1 / 2`，点击 `preview-next` 切到 imageB 且计数 `2 / 2`；点击视频缩略图打开 video overlay、`video` 元素 src=绝对视频地址、且未打开图片 overlay（负例）；混排顺序与两类缩略图均存在；关闭按钮分别移除对应 overlay。
3. 新增 `scripts/verify-3762.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3762`、末行 `verify_lib_finish 3762`；支持 `r1`–`r4` / `all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测；产物只写 `docs/evidence/3762/R*.txt`；不跑全量 `npm run smoke`）：
   - `r1` → `R1-staff-instruments-search.txt`：vitest 过滤 `#3762 SEARCH H5` 与 `#3762 SEARCH WEAPP`，采集搜索 token 与退出码。
   - `r2` → `R2-staff-instruments-pagination.txt`：vitest 过滤 `#3762 PAGINATION`，采集滚动/追加/去重/保留/失败重试 token。
   - `r3` → `R3-activity-media-preview.txt`：vitest 过滤 `#3762 MEDIA PREVIEW`，采集媒体 token。
   - `r4` → `R4-regression-build.txt`：Node 22 ESLint 变更 3 个产品文件（统计 `no-undef=0`）+ 定向 vitest 5 文件（新 2 文件 + 既有 `staff-instrument-detail-3229.test.jsx`、`staff-instrument-path-param-3389.test.jsx`、`instrument-loss-2615.test.jsx`）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5` 与 `npm run build:weapp` + wxml 原生 HTML 探针（grep 原生交互/媒体标签计数 0）+ 静态断言 `platform/index.weapp.js` 的 `previewImage` 仍委托 `Taro.previewImage` 且页面 import `previewImage`（`R4_WEAPP_PREVIEW_WIRED=1`）。
4. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3762.sh all` 生成 R1–R4 产物、`docs/evidence/3762/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3762/pre-ready-3762.json`。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 员工乐器管理 SN 搜索：输入可编辑、搜索按钮/Enter 发 `sn` 请求、结果过滤、空白不发请求、清空恢复全量、搜索+分类组合 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx` | `bash scripts/verify-3762.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`） | 输入 `cs05` 点击搜索；输入 `cs05` 按 Enter；空白点击/Enter；清空按钮/删空输入；搜索态切换分类；weapp 分支按钮/清空/空白 | 移动端 H5 + weapp（共用唯一 .jsx） | 发 `sn=cs05` 请求且列表只剩匹配项；空白不新增 `/instruments` 请求；清空恢复全量且请求无 `sn`；分类切换同时携带 `category_id` 与 `sn`；搜索不导航详情 | `bash scripts/verify-3762.sh r1` → `docs/evidence/3762/R1-staff-instruments-search.txt` |
| R2 员工乐器管理触底自动追加：滚动契约、追加不重载、去重、保留滚动位置、未触底不请求、带搜索词翻页、失败不推进页码可重试、移除加载更多按钮 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx` | `bash scripts/verify-3762.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + 注入 `scrollTop/clientHeight/scrollHeight` 触发 `scroll`） | 首屏 20 条→触底 page2（含重复 id）→page2 失败→重试 page2；`activeSn=cs05` 时触底；未触底负例；weapp 分支触底 | 移动端 H5 + weapp（共用唯一 .jsx） | 根 flex column `height:100vh`，ScrollView `flex:'1 1 0%'`+`minHeight:0`+`overflowY:auto`；触底追加并去重，首屏项仍在、scrollTop 保持 600、无整页加载替换；未触底不请求 page2；搜索态翻页携带 `sn`；失败不推进 pageRef 且重试成功；无「加载更多」按钮 | `bash scripts/verify-3762.sh r2` → `docs/evidence/3762/R2-staff-instruments-pagination.txt` |
| R3 操作记录媒体点击预览：URL 绝对化、图片多图预览（含 next/counter）、视频播放层、图片/视频混排、关闭与互斥 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/src/platform/browser.js`、`frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx` | `bash scripts/verify-3762.sh r3`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`） | `activity-log` 事件 `in_lease → returning` / `returning → pending_damage_response`，media 混排相对路径图片/裸 key 图片/视频；点击图片、next、点击视频、关闭 | 移动端 H5 + weapp（共用 .jsx；weapp 预览走平台 `Taro.previewImage` 既有接线） | 缩略图与视频 src 为绝对地址；点击图片打开 overlay 当前图，next 切到第二张且计数 `2 / 2`；点击视频打开 video 层且不打开图片层；混排顺序保持、两类均可预览；关闭移除 overlay | `bash scripts/verify-3762.sh r3` → `docs/evidence/3762/R3-activity-media-preview.txt` |
| R4 ESLint + 定向既有回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 + weapp 预览接线静态断言 | `frontend-mobile/src/pages/StaffInstruments.jsx`、`frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/src/platform/browser.js`、`scripts/verify-3762.sh`、`frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx`、`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` | `bash scripts/verify-3762.sh r4`（Node 22 ESLint + 5 文件定向 vitest + 清空 dist 后 `npm run build:h5` / `npm run build:weapp` + wxml 探针 + 静态断言） | fix commit 后干净工作树；Node 22；移动依赖可用 | H5 + weapp 构建产物与 jsdom 回归 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_REGRESSION_TESTS=5`、`R4_REGRESSION_EXIT=0`、`R4_H5_BUILD_EXIT=0`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_RAW_HTML=0`、`R4_WEAPP_PREVIEW_WIRED=1` | `bash scripts/verify-3762.sh r4` → `docs/evidence/3762/R4-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen`：H5/weapp 搜索输入、按钮/Enter、清空、过滤与组合 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + 滚动度量注入：触底追加/去重/保留滚动位置/失败重试/weapp |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen`：图片缩略图、多图预览、视频层、混排与关闭 |
| R4 | static | fresh H5/weapp 构建 + wxml 原生 HTML 静态探针 + ESLint/定向回归退出码（UI static exemption / Owner 豁免见 Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /staff/instruments` + 员工 token + fetch 桩：乐器 `[{id:'i-cs05',sn:'cs05'},{id:'i-ab12',sn:'ab12'},...]`，按 URL query `sn` 做 `ILIKE %sn%` 过滤并在无 `sn` 时返回全量；分类请求 fixture 含 `category_id=cat-1`；weapp 分支切换 `env.isMiniProgram=true` | `bash scripts/verify-3762.sh r1`（vitest `staff-instruments-search-scroll-3762.test.jsx -t "#3762 SEARCH H5"` 与 `-t "#3762 SEARCH WEAPP"`） | `docs/evidence/3762/R1-staff-instruments-search.txt` | exit 0；首行 provenance；`R1_H5_INPUT_ACCEPTS_TEXT=1`、`R1_H5_BUTTON_SEARCH_SN_REQUEST=1`、`R1_H5_ENTER_SEARCH_SN_REQUEST=1`、`R1_H5_RESULTS_FILTERED=1`、`R1_H5_BLANK_NO_SEARCH=1`、`R1_H5_CLEAR_RESTORES=1`、`R1_H5_CATEGORY_SN_COMBINED=1`、`R1_WEAPP_INPUT_ACCEPTS_TEXT=1`、`R1_WEAPP_BUTTON_SEARCH_SN_REQUEST=1`、`R1_WEAPP_CLEAR_RESTORES=1`、`R1_WEAPP_BLANK_NO_SEARCH=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 搜索请求无 `sn=`；结果仍显示非匹配 SN；空白触发 `/instruments` 请求；清空后请求仍带 `sn=` 或仍只显示旧结果；分类切换丢 `sn` 或 `sn` 搜索丢 `category_id`；weapp 按钮/清空无效；任一测试失败则 `R1_VITEST_EXIT` 非 0 |
| R2 | jsdom H5/weapp + `MemoryRouter /staff/instruments` + 45 条 fixture（`id:'inst-0001'..'inst-0045'`, `sn:'cs05-...'`；pageSize=20）；page2 响应含 1 条重复 id；另设 page2 首次失败（500/业务错误）后成功；`[data-testid="staff-instruments-scroll"]` 注入 `scrollTop=600, clientHeight=600, scrollHeight=1200` 及未触底 `scrollTop=0`；左侧 `activeSn=cs05` 用例 | `bash scripts/verify-3762.sh r2`（vitest `staff-instruments-search-scroll-3762.test.jsx -t "#3762 PAGINATION"`） | `docs/evidence/3762/R2-staff-instruments-pagination.txt` | exit 0；首行 provenance；`R2_H5_SCROLL_CONTRACT=1`、`R2_H5_TOUCH_BOTTOM_APPENDS=1`、`R2_H5_SCROLL_TOP_PRESERVED=1`、`R2_H5_DEDUPE=1`、`R2_H5_FAR_NO_PAGE2=1`、`R2_H5_LOAD_MORE_CARRIES_SN=1`、`R2_H5_FAILURE_RETRY=1`、`R2_H5_NO_LOAD_MORE_BUTTON=1`、`R2_WEAPP_TOUCH_BOTTOM_APPENDS=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | 仍是手动按钮/点击后替换列表；触底后首屏 DOM 项消失或 scrollTop 被重置；重复 id 渲染两次；未触底就请求 page2；追加丢 `sn`；失败后 `pageRef` 推进导致丢页；旧「加载更多」按钮仍在；任一测试失败则 `R2_VITEST_EXIT` 非 0 |
| R3 | jsdom + `MemoryRouter /staff/instrument?id=inst-3762` + fetch 桩：`GET /api/instruments/:id`（夹具 id=inst-3762）返回乐器（`sn:'cs05'`, `stock_status:'rented'` 等），`activity-log` 返回 `sessions:[{order_id:'ord-3762',events:[{status_key:'in_lease → returning',time:...,media:[{url:'/uploads/media/photo-a.jpg',file_type:'image'},{url:'/uploads/media/return-video.mp4',file_type:'video'},{url:'photo-b.webp',file_type:'image'}]},{status_key:'returning → pending_damage_response',time:...,media:[{url:'/uploads/media/photo-c.jpg',file_type:'image'}]}]}]` | `bash scripts/verify-3762.sh r3`（vitest `staff-instrument-media-preview-3762.test.jsx -t "#3762 MEDIA PREVIEW"`） | `docs/evidence/3762/R3-activity-media-preview.txt` | exit 0；首行 provenance；`R3_IMAGE_SRC_ABSOLUTE=1`、`R3_IMAGE_CLICK_PREVIEW=1`、`R3_MULTI_IMAGE_NEXT=1`、`R3_VIDEO_CLICK_PLAYS=1`、`R3_MIXED_MEDIA_RENDER=1`、`R3_VIDEO_NOT_IMAGE_PREVIEW=1`、`R3_CLOSE_OVERLAYS=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | 缩略图 `src` 仍为相对路径/裸 key；点击图片无 overlay 或 overlay 只有单图无 next/counter；点击 next 不切换；点击视频打开图片 overlay 或无 video 层；视频/图片混排丢一种或顺序错乱；关闭无效；任一测试失败则 `R3_VITEST_EXIT` 非 0 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 3 个产品文件；定向 vitest 5 文件；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；weapp wxml 探针；平台预览接线静态检查 | `bash scripts/verify-3762.sh r4` | `docs/evidence/3762/R4-regression-build.txt` | exit 0；首行 provenance；`R4_ESLINT_EXIT=0`、`R4_ESLINT_UNDEF=0`、`R4_REGRESSION_TESTS=5`、`R4_REGRESSION_EXIT=0`、`R4_H5_BUILD_EXIT=0`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_RAW_HTML=0`、`R4_WEAPP_PREVIEW_WIRED=1`；末行 `RESULT: PASS` | ESLint 非 0 或 `no-undef>0`；任一回归测试失败或测试文件数非 5；H5/weapp 构建失败或复用旧 dist；wxml 命中 `<div|span|img|button|input|textarea|p|select|a>` 原生标签；weapp `previewImage` 未委托 `Taro.previewImage` 或页面未 import 平台 `previewImage` → 对应 token 非期望值 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3762`，dirty 只统计 tracked 产品文件，排除 `docs/evidence/3762` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3762` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行，每个合同 token 恰出现一次且值等于期望值；R1 12 个 token、R2 10 个、R3 8 个、R4 8 个。
- **derived values**：R2 去重后唯一项计数由 DOM 中 `data-instrument-id`（或 `SN:` 文本）唯一集合得出；R1 过滤后结果由 DOM 文本集合得出；R4 `R4_REGRESSION_TESTS` 由 runner 显式传入的 5 个测试文件计数得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R1–R3 必须真实 `render(` + `fireEvent`，不得用 build 通过/源码 grep 替代；R4 不得复用旧 `dist-weapp`；R1/R2/R3 不得只测静态源码。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3762/R1-staff-instruments-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3762/R2-staff-instruments-pagination.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3762/R3-activity-media-preview.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3762/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3762/pre-ready-3762.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3762.sh r1` | `docs/evidence/3762/R1-staff-instruments-search.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_INPUT_ACCEPTS_TEXT=1` `R1_H5_BUTTON_SEARCH_SN_REQUEST=1` `R1_H5_ENTER_SEARCH_SN_REQUEST=1` `R1_H5_RESULTS_FILTERED=1` `R1_H5_BLANK_NO_SEARCH=1` `R1_H5_CLEAR_RESTORES=1` `R1_H5_CATEGORY_SN_COMBINED=1` `R1_WEAPP_INPUT_ACCEPTS_TEXT=1` `R1_WEAPP_BUTTON_SEARCH_SN_REQUEST=1` `R1_WEAPP_CLEAR_RESTORES=1` `R1_WEAPP_BLANK_NO_SEARCH=1` `R1_VITEST_EXIT=0` | 12 个 token 取断言列值 | 搜索不发 `sn=`、结果未过滤、空白触发请求、清空未恢复/仍带 `sn`、分类与 `sn` 丢一方、weapp 按钮/清空无效 → 对应 token 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3762.sh r2` | `docs/evidence/3762/R2-staff-instruments-pagination.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_H5_SCROLL_CONTRACT=1` `R2_H5_TOUCH_BOTTOM_APPENDS=1` `R2_H5_SCROLL_TOP_PRESERVED=1` `R2_H5_DEDUPE=1` `R2_H5_FAR_NO_PAGE2=1` `R2_H5_LOAD_MORE_CARRIES_SN=1` `R2_H5_FAILURE_RETRY=1` `R2_H5_NO_LOAD_MORE_BUTTON=1` `R2_WEAPP_TOUCH_BOTTOM_APPENDS=1` `R2_VITEST_EXIT=0` | 10 个 token 取断言列值 | 仍为手动按钮/替换列表、首屏项消失、scrollTop 被重置、重复渲染、未触底请求 page2、追加丢 `sn`、失败推进页码丢页、旧加载更多按钮存在 → 对应 token 归零；vitest 失败 → `R2_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3762.sh r3` | `docs/evidence/3762/R3-activity-media-preview.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_IMAGE_SRC_ABSOLUTE=1` `R3_IMAGE_CLICK_PREVIEW=1` `R3_MULTI_IMAGE_NEXT=1` `R3_VIDEO_CLICK_PLAYS=1` `R3_MIXED_MEDIA_RENDER=1` `R3_VIDEO_NOT_IMAGE_PREVIEW=1` `R3_CLOSE_OVERLAYS=1` `R3_VITEST_EXIT=0` | 8 个 token 取断言列值 | 缩略图仍相对路径、图片无 overlay、多图无 next/counter 或不切换、视频错开图片层或无视频层、混排丢项/乱序、关闭无效 → 对应 token 归零；vitest 失败 → `R3_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3762.sh r4` | `docs/evidence/3762/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_ESLINT_EXIT=0` `R4_ESLINT_UNDEF=0` `R4_REGRESSION_TESTS=5` `R4_REGRESSION_EXIT=0` `R4_H5_BUILD_EXIT=0` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_RAW_HTML=0` `R4_WEAPP_PREVIEW_WIRED=1` | 8 个 token 取断言列值 | ESLint/回归/构建非 0、`no-undef` 非 0、回归文件数非 5、wxml 原生标签命中、weapp 预览接线缺失 → 对应 token 非期望值；跑全量 smoke（超范围）→ 违反 Out of Scope | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3762 正文 3 项诉求 + 验收建议 | 已读：SN 搜索与清空恢复（H5/weapp）、触底自动追加（去重/保留滚动位置）、操作记录媒体点击预览（多图，回归图片/视频混排） |
| 页面源码 | `frontend-mobile/src/pages/StaffInstruments.jsx:1-232`；`frontend-mobile/src/pages/StaffInstrumentDetail.jsx:1-474`；weapp 薄壳 `pages-weapp/staff-instruments/index.tsx` / `staff-instrument-detail/index.tsx` 只包裹共享 jsx | 已核对：两页共用同一 .jsx；只改共享 .jsx + H5 platform 预览实现 |
| 后端列表真值 | `backend/handlers/api.go:443-520`；`docs/spec/api/api.md:2336,2361` | `GET /api/instruments` 已支持 `sn`（ILIKE `%sn%`）、`category_id`、`page`、`pageSize`；响应 `{code,data:{list,total}}`；无后端变更 |
| 后端活动日志真值 | `backend/handlers/activity_log.go:128-232`；`frontend-mobile/src/pages/StaffInstrumentDetail.jsx:343-366` | 响应 `data.sessions[].events[].media[] = {url,batch_type,file_type}`；`file_type` 为 `image`/`video`；URL 可能相对路径，需 `photoSrc` |
| 平台预览真值 | `frontend-mobile/src/platform/browser.js:245-263`；`frontend-mobile/src/platform/index.weapp.js:149`；`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx:26-28,83` | H5 现仅单图，需扩展多图且保留 z-index 9999 overlay + `img` 兼容断言；weapp 已委托 `Taro.previewImage` |
| 端点权威表（完整 `METHOD /api/path`，`bash scripts/api-endpoint-check.sh --check docs/evidence/3762/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`） | `backend/main.go:367,438`；`bash scripts/api-endpoint-check.sh --extract` 含以下两行 | `GET /api/instruments`（列表搜索/分页只读消费，新增前端 `sn` 参数，后端已实现）；`GET /api/instruments/:id/activity-log`（操作记录媒体只读消费）；本单不新增/修改路由、方法、权限组、响应结构 |
| Contract 核对 | Contract C：前端 query `sn`、`category_id`、`page`、`pageSize` ≡ `GetInstruments` 的 `c.Query`/`DefaultQuery`；Contract B：响应 `result.data.list` / `result.data.total` ≡ `GetInstruments` 返回 `gin.H{"code":20000,"data":gin.H{"list":...,"total":...}}`；`activity-log` 响应 `result.data.sessions[].events[].media[].url/file_type` ≡ 前端读取 | 一致；`apiFetch` 不自动加 baseUrl，调用方只拼一次 `env.apiBaseUrl`（无 `/api/api` 双前缀） |
| 既有测试基线 | `frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`、`staff-instrument-path-param-3389.test.jsx`、`instrument-loss-2615.test.jsx` | 新改动的回归集合；活动日志改为可点击不应改变 `sessions:[]` 夹具下短路渲染；H5 预览 overlay 结构兼容保留 |
| Tool Preflight / 盲区 | vitest jsdom + `@testing-library/react` 真实 `render(`；`taro-shim.js` ScrollView `onScrollToLower`；weapp 构建 + wxml 探针 | 盲区：jsdom 无真实布局/滚动惯性，R2 以显式滚动契约三要素 + `scrollTop` 不变量 + DOM 追加顺序证明，真机观感归 acceptance 人工；weapp 原生 HTML 由 R4 fresh `build:weapp` + wxml 探针覆盖；动态字符串由真实 render 断言覆盖 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 analyze 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 SN 搜索交互语义 | Architect | 输入框受控；搜索按钮与 Enter 触发 `handleSearch`（trim 后非空才置 `activeSn` 并请求 page=1）；输入被清空为空白时自动清除 `activeSn`，显式「清空」按钮同时清 `searchInput` 与 `activeSn` 并恢复默认列表；空白输入不新增请求；不做 debounce；搜索与分类筛选 AND 组合（请求同时带 `sn` 与 `category_id`） | 已锁定，R1 断言 token |
| D2 触底分页状态机 | Architect | 仅 `ScrollView onScrollToLower` 触发追加；追加按 id 去重、保留已加载项与滚动位置；`hasMore = nextPage*PAGE_SIZE < total`；请求序号丢弃过期响应；失败不推进 `pageRef` 可重试；移除「加载更多」按钮与整页 loading 替换；首屏/筛选切换才显示整页「加载中...」 | 已锁定，R2 断言 token |
| D3 媒体预览契约 | Architect | 缩略图/视频地址统一 `photoSrc(m.url)`；每 event 内图片列表传给 `previewImage({urls,current})`；H5 `previewImage` 扩展多图 next/prev/counter 且保留 overlay zIndex 9999 与单图兼容；weapp 继续走 `Taro.previewImage`；视频用共享 `Video` 全屏层播放并与图片预览互斥；渲染顺序保持 `event.media` 原始混排顺序 | 已锁定，R3/R4 断言 token |
| D4 核心文档与范围 | Architect | `docs/spec/ui/ui.md` 仅路由表、无冲突口径；本单无 `Core Update`，不改核心文档/`docs/spec/**`/`docs/cases/**`；若实现中发现核心文档冲突走 `root_cause: plan_gap` 回 Architect | 已锁定，Out of Scope 登记 |
| D5 静态行豁免 | Architect | R4 为 `evidence_type: static` 的构建/探针/回归退出码行（无 UI 行为声称；UI 行为由 R1–R3 真实 render 承担），给予 Owner 豁免 / UI static exemption | 已锁定 |
| D6 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement` 为 Issue 标签不在 checks index，登记不阻塞；`WARN:CHECK_CAP dropped=...` 模块未选中不打开，已在 selector 说明内联最小步骤；`contract-check` 已选中并完成 Contract B/C 核对 | 已登记，不静默忽略 |
| D7 真机观感 | Architect | jsdom 不能验证真实滚动惯性与像素观感；R2 证明滚动契约/追加/不重置，真机滚动流畅性与视觉在 acceptance 阶段人工确认（非代码未完成项） | 记录于 Out of Scope，不阻塞代码验收 |

## Out of Scope

- 不改后端 `GetInstruments` / `activity-log` 实现、路由、权限、响应结构（`sn` 过滤已存在）；不改数据库模型/migration/数据。
- 不改核心文档 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/spec/features.md` / `docs/spec/permissions.md` / `docs/cases/**` / `docs/topics/h5-weapp-parity.md`（无冲突口径、无 Core Update）。
- 不改 PC 端页面、其他移动端列表页（StaffOrders/InstrumentLossManage/MyLeases 等）与既有页面预览入口的功能重构；仅增强共享 `platform/browser.js` 的 `previewImage` 以支持多图，且保持旧调用兼容。
- 不改 weapp 独立副本/薄壳/路由注册/config 标题（`pages-weapp/staff-*` 仅已有薄壳）；新增控件不使用原生 HTML 交互/媒体标签，不引入 weapp 样式禁区类。
- 不做 i18n 新文案/新 locale 分支；不新增设计系统或独立样式文件。
- 不在 `/work` 执行真机截图/人工视觉回执；真机滚动观感与视觉在 acceptance 阶段人工确认。
- 不运行全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: M
- Basis: 3 个产品源文件（`StaffInstruments.jsx`、`StaffInstrumentDetail.jsx`、`platform/browser.js`）+ 2 个新增 page-smoke 渲染测试 + 1 个证据 runner + 4 行证据产物/持久 gate + 3 个既有测试定向回归；无后端/migration/新端点/外部依赖；按 rubric 计 M；不拆分（同一 #3617 验收反馈的 3 项移动端增强，2 个共享 .jsx + 1 个平台能力，同一交付闭环）
- Confidence: high（后端 `sn` 过滤与 activity-log 媒体结构已在只读核对中确认；测试 harness 与滚动契约有既有先例；仅真机观感归 acceptance 人工确认）

### Files（变更文件清单）

实现：

- `frontend-mobile/src/pages/StaffInstruments.jsx`
- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`
- `frontend-mobile/src/platform/browser.js`

测试：

- `frontend-mobile/scripts/page-smoke/staff-instruments-search-scroll-3762.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-detail-3229.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx`
- `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`
- `scripts/verify-3762.sh`

证据产物：

- `docs/evidence/3762/plan.md`
- `docs/evidence/3762/R1-staff-instruments-search.txt`
- `docs/evidence/3762/R2-staff-instruments-pagination.txt`
- `docs/evidence/3762/R3-activity-media-preview.txt`
- `docs/evidence/3762/R4-regression-build.txt`
- `docs/evidence/3762/evidence.json`
- `docs/evidence/3762/pre-ready-3762.json`

*Model: DeepSeek V4.1 Flash 1214*

