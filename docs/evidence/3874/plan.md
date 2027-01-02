## Accepted Plan (Rev 1)

Issue: #3874 — [Bug][Banner] 首页轮播第一幅文件丢失且 aspect_ratio=0 被 heightFix 纵向拉满全屏；后台缩略图破图
Checks-Index: v1
Tags: bug, code:go, code:js, size:M

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,size:M" --files "backend/handlers/banner.go,backend/handlers/banner_test.go,frontend-mobile/src/pages-weapp/Home.jsx,frontend-mobile/src/utils/bannerLayout.js,frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx,frontend-pc/src/pages/System/BannerManagePage.jsx,frontend-pc/src/pages/System/BannerThumbnail.jsx,frontend-pc/tests/bannerThumbnail-3874.test.mjs,docs/spec/ui/ui.md,docs/topics/frontpage.md,scripts/verify-3874.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG size:M`（工作量标签，不是 checks 模块，登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤覆盖并记录 `SKIP:CHECK_NOT_SELECTED`：`contract-check` / `core-doc-check` / `core-update-audit` 由 `## Core Update` 与 R5 静态断言承担；`db-migration-check` / `migration-audit` 不触发（无模型/迁移改动）；`reachability` / `silent-error-check` 由 R1 真实 handler 往返与负例承担；`frontend-ui-interaction-check` / `render-smoke-check` 由 R2/R3 真实 `render(` / `renderToStaticMarkup` + DOM 断言承担；其余 dropped 模块与本单无关。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / selector / `plan-lint.sh`；未运行 `go` / `node` / `npm` / `vitest` / 全量 pre-ready，未创建 worktree；运行/渲染证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 与当前代码/Issue 上下文；无与 #3874 冲突的既有结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md`（首页轮播 `aspect_ratio` 缺省/非法兜底 + PC 轮播图管理缺失文件占位提示）与专题文档 `docs/topics/frontpage.md`（bannerBottom 使用归一化比例）。详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `fe892b0ea`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | `GetPublicBanners` 仅对 `/uploads/media/` 本地文件 `image.DecodeConfig`；文件缺失/解码失败/非本地 URL 时 `AspectRatio` 保持零值 `0`，JSON 输出 `aspect_ratio: 0` | `backend/handlers/banner.go:274-310` | 缺陷根因 1：缺失/损坏图片的契约兜底为 0，客户端按 0 计算 |
| F2 | weapp `BannerImage`：`isWide = aspectRatio && aspectRatio >= scrRatio`；`aspect_ratio=0`/缺省走非宽图分支 `mode="heightFix"` + `style={{ height: '100%' }}`，在 `position: fixed; inset:0` 轮播层内被拉成整屏高度 | `frontend-mobile/src/pages-weapp/Home.jsx:55-76,862-910` | 缺陷根因 2：非法/缺失比例为 0 被当作窄图，触发全屏纵向拉伸 |
| F3 | `bannerBottom` 使用 `const ratio = banners[normalizedBannerIdx]?.aspect_ratio; if (ratio) ...`；缺省/0 直接退回 `menuTop+100+stickyMenuHeight`，与默认比例渲染的图片底边不一致 | `frontend-mobile/src/pages-weapp/Home.jsx:254-268` | 同源缺陷：比例兜底未统一，菜单停靠行程与图底错位 |
| F4 | `ListBanners` 直接返回 `[]models.Banner`，不校验本地文件是否存在；PC 后台缩略图列直接 `<Image src={url}>`，文件 404 时显示破图且无任何缺失提示 | `backend/handlers/banner.go:31-49`；`frontend-pc/src/pages/System/BannerManagePage.jsx:125-135` | 缺陷根因 3：后台无文件校验字段，破图无占位/提示 |
| F5 | `ListBanners` / `GetPublicBanners` 均仅 `Order("sort_order asc")`；生产存在 3 条 `sort_order=0` 并列，顺序依赖数据库默认顺序；PC `handleMoveUp/Down` 只交换 `sort_order` 值，并列时交换无效 | `backend/handlers/banner.go:37,281`；`frontend-pc/src/pages/System/BannerManagePage.jsx:70-100` | 缺陷根因 4：并列排序不稳定且后台排序操作在并列值下无效 |
| F6 | `ValidateBannerFiles(db)` 启动时仅 `log.Printf` WARNING，不影响 active 状态，也不暴露给后台接口 | `backend/handlers/banner.go:259-272`；`backend/main.go:1314` | 仅告警不可操作；后台需要可判定的 `file_exists` 字段 |
| F7 | 既有后端测试仅覆盖 CRUD 与 sort_order 保留，未覆盖缺失文件/解码失败兜底与 `file_exists`；weapp 无 `BannerImage` aspect_ratio=0 渲染回归测试；PC 无缩略图缺失占位渲染测试 | `backend/handlers/banner_test.go`；`frontend-mobile/scripts/page-smoke/`；`frontend-pc/tests/` | 缺陷根因 5：测试盲区让 0 比例与破图进入预生产 |
| F8 | H5 `frontend-mobile/src/pages/Home.jsx` 的轮播使用 `aspectFill` 固定容器，不依赖 `aspect_ratio` 分支，无全屏拉伸问题；PC `frontend-pc` 无 vitest/jsdom，但已有 `vite.createServer(middlewareMode) + ssrLoadModule + react-dom/server.renderToStaticMarkup` 真实 SSR 渲染测试范式 | `frontend-mobile/src/pages/Home.jsx:430-480`；`frontend-pc/tests/staffOrgNickname-3301.test.mjs` | 范围：仅 weapp `BannerImage`/`bannerBottom` + PC 管理页/后台接口需要修改；测试框架复用既有范式 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 根因 | 具体处置步骤 |
|---|---|
| 1. 处理缺失文件：删除/停用指向不存在文件的 banner，或恢复正确图片；后台缩略图加破图占位与后端文件校验提示 | D3：`ListBanners` 增加逐条 `file_exists` 文件校验字段（本地 `/uploads/media/` 缺失为 false；非本地 URL 不误报 false）；D4：PC 缩略图列改用 `BannerThumbnail`，缺失时显示明确占位与「图片文件缺失」提示，且保留 Antd `Image` fallback；预生产缺失文件记录由 Owner/授权管理员在后台删除或停用（部署侧人工动作，不直接改库）；R1/R3 |
| 2. 前端 fallback：`aspect_ratio <= 0`/缺省时不得进入 `heightFix` 全屏拉伸分支，应按安全默认比例（如 750×456 / contain）渲染或跳过该条 | D1：新增纯函数 `frontend-mobile/src/utils/bannerLayout.js`：`DEFAULT_BANNER_ASPECT_RATIO = 750 / 456`、`normalizeBannerAspectRatio`（非有限数/<=0 回退默认）、`resolveBannerImageMode`（归一化后按屏幕宽高比决定 widthFix/heightFix）、`computeBannerBottom`；D2：`Home.jsx` 的 `BannerImage` 与 `bannerBottom` 全部经该模块计算，0/缺省按默认比例进入宽图 `widthFix` 分支（绝不 `heightFix` 全屏）；R2 |
| 3. `GetPublicBanners` 对缺失/解码失败图片返回明确兜底（例如默认比例而非 0），避免客户端按 0 计算 | D3：`GetPublicBanners` 复用同一 `bannerImageInfo` helper；本地缺失/解码失败/高度非法/非本地 URL 一律返回 `DefaultBannerAspectRatio`（750/456），有效文件返回真实宽高比；R1 |
| 4. 另外当前 active banner 有 3 条 `sort_order=0` 并列，排序依赖数据库默认顺序，建议一并检查排序唯一/稳定 | D3：`ListBanners` 与 `GetPublicBanners` 排序统一为 `sort_order asc, created_at asc, id asc`（稳定确定性）；D4：PC `handleMoveUp/Down` 在并列/排序值不唯一时按当前列表顺序重分配连续 `sort_order`（1..N）后再提交，保证交换生效；R1/R3 |
| 5. 补后端缺失文件 + 前端 aspect_ratio=0 渲染回归测试 | D5：`backend/handlers/banner_test.go` 新增缺失文件/损坏文件/有效文件/`file_exists`/死锁排序稳定测试；R1。新增 `frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx`（Vitest jsdom + `render(`/DOM 断言）覆盖 aspect_ratio=0/缺省/非法/正常宽图/窄图；R2。新增 `frontend-pc/tests/bannerThumbnail-3874.test.mjs`（Vite SSR + `renderToStaticMarkup`）覆盖缺失占位与正常图片；R3 |
| 6. 文档同步：首页轮播比例兜底与后台缺失文件提示口径 | D6：更新 `docs/spec/ui/ui.md`（`GET /api/public/banners` 响应字段含 `aspect_ratio` 与默认比例兜底；PC 轮播图管理缩略图缺失占位/提示与排序稳定）与 `docs/topics/frontpage.md`（bannerBottom 使用归一化比例）；R5 |

## 变更设计（实现前锁定）

### D1 共享比例计算（新增 `frontend-mobile/src/utils/bannerLayout.js`）

- 导出常量与纯函数：
  - `DEFAULT_BANNER_ASPECT_RATIO = 750 / 456`（约 1.6447，与生产正常轮播 750×456 一致）。
  - `normalizeBannerAspectRatio(value)`：`Number.isFinite(n) && n > 0` 返回 `n`；`undefined` / `null` / `0` / 负数 / `NaN` / `Infinity` / 非数值字符串 → 返回 `DEFAULT_BANNER_ASPECT_RATIO`。
  - `resolveBannerImageMode({ aspectRatio, screenWidth, screenHeight })`：先归一化比例；`screenWidth/screenHeight` 非正/非法时使用保守屏幕比（若屏幕数据非法，按宽图处理返回 `'widthFix'`，避免 `heightFix` 全屏拉伸）；`ratio >= screenWidth/screenHeight` → `'widthFix'`，否则 `'heightFix'`。返回 `{ ratio, mode, isWide }`。
  - `computeBannerBottom({ aspectRatio, windowWidth, viewportHeight, fallbackBottom })`：使用归一化比例；`isWide` → `windowWidth / ratio`；否则 `Math.min(viewportHeight, fallbackBottom)`（保持旧有防压底逻辑）；窗口非法时返回 `fallbackBottom`。
- 该模块是 weapp 比例判定唯一源，禁止在 `Home.jsx` 再写 `aspectRatio && ...` 或 `if (ratio)` 分支。

### D2 weapp `Home.jsx` 使用共享 helper（`frontend-mobile/src/pages-weapp/Home.jsx`）

- `BannerImage({ src, aspectRatio, onClick })`：
  - `const { isWide } = resolveBannerImageMode({ aspectRatio, screenWidth: scrW, screenHeight: scrH })`；
  - `isWide` 分支保持 `mode="widthFix"`、`style={{ width: '100%', height: 'auto', position: 'relative' }}`（安全默认比例即落此分支）；
  - 非 wide（真实窄图，如竖版海报）保持既有 `height: '100%'` 容器 + `mode="heightFix"`；
  - `aspect_ratio=0`/缺省/非法在任何屏幕尺寸下不得进入 `heightFix` 分支（默认 1.6447 在常规手机竖屏宽高比 ~0.46–0.75 下恒为 wide）。
- `bannerBottom` useMemo 改用 `computeBannerBottom({ aspectRatio: banners[normalizedBannerIdx]?.aspect_ratio, windowWidth: bw, viewportHeight: bh, fallbackBottom: menuTop + 100 + stickyMenuHeight })`，与 `BannerImage` 同一归一化比例，保证菜单行程与图底一致。
- 不新增原生 HTML 标签，不改变轮播结构/动画/克隆项逻辑；4 个 `BannerImage` 调用点（clone-last、map、clone-first、blur 层）继续传原始 `aspect_ratio`，由 helper 兜底。

### D3 后端比例兜底、文件校验字段与稳定排序（`backend/handlers/banner.go`）

- 常量：`DefaultBannerAspectRatio = 750.0 / 456.0`。
- 新增 helper（单一实现，供 public/admin/Validate 复用）：
  - `const bannerMediaPrefix = "/uploads/media/"`；
  - `bannerMediaFilePath(imageURL string) (string, bool)`：仅当 `strings.HasPrefix(imageURL, bannerMediaPrefix)` 时返回 `filepath.Join("./uploads/media", strings.TrimPrefix(...))`；防御路径穿越无需额外处理（沿用既有路径布局）。
  - `bannerFileExists(imageURL string) bool`：非 `/uploads/media/` URL 返回 `true`（外部/绝对 URL 不由本地文件系统判定，不误报缺失）；本地路径 `os.Stat` 存在且非目录返回 `true`，否则 `false`。
  - `bannerImageAspectRatio(imageURL string) (float64, bool)`：打开本地文件并 `image.DecodeConfig`；`err==nil && cfg.Height>0 && cfg.Width>0` 返回 `width/height, true`；否则 `0, false`。
  - `resolveBannerAspectRatio(imageURL string) float64`：取 helper 结果；`!ok || ratio <= 0` 返回 `DefaultBannerAspectRatio`。
- `GetPublicBanners`：
  - 排序改为 `Order("sort_order asc, created_at asc, id asc")`；
  - `BannerWithRatio.AspectRatio = resolveBannerAspectRatio(b.ImageURL)`（缺失文件/解码失败/高度 0/非本地 URL 全部返回 750/456 ≈ 1.6447，不再返回 0）。
- `ListBanners`：
  - 排序改为 `Order("sort_order asc, created_at asc, id asc")`；
  - 返回 `[]BannerWithFileStatus`（`models.Banner` 内嵌 + `FileExists bool \`json:"file_exists"\``），逐条 `FileExists = bannerFileExists(b.ImageURL)`；响应仍为 `data.list`，不删除/不改动既有字段。
- `ValidateBannerFiles` 保持启动告警语义（可复用 `bannerMediaFilePath`/`bannerFileExists` 减少分叉，日志文案保持 `[Banner] WARNING: file not found ...`，不改变启动行为、不删除/停用记录）。
- 不新增模型字段/迁移；不修改数据库记录。

### D4 PC 后台缩略图占位、缺失提示与排序修复（`frontend-pc/src/pages/System/BannerManagePage.jsx` + 新增 `frontend-pc/src/pages/System/BannerThumbnail.jsx`）

- 新增 `BannerThumbnail.jsx`（纯展示组件，无 fetch/副作用，便于 SSR 真实渲染测试）：
  - props `{ url, fileExists }`；
  - `url` 为空 → `-`；
  - `fileExists === false` → 渲染 60×60 占位块（浅灰底/边框，文案「图片缺失」，`data-testid="banner-thumb-missing"`）并在下方/旁边渲染红色提示文案「图片文件缺失」（`data-testid="banner-thumb-missing-hint"`）；
  - 否则渲染 Antd `<Image src={url} width={60} height={60} style={{ objectFit: 'cover', borderRadius: 4 }} fallback={BROKEN_IMAGE_DATA_URI} />`，其中 `BROKEN_IMAGE_DATA_URI` 为内联 SVG 占位 data URI，运行期 404 也能显示占位而非浏览器破图。
- `BannerManagePage.jsx` 缩略图列 `render: (url, record) => <BannerThumbnail url={url} fileExists={record.file_exists} />`；状态列/编辑/删除保持既有行为。
- `handleMoveUp` / `handleMoveDown`：
  - 不再只交换两个 `sort_order` 值（并列时无效）；按当前 `banners` 列表顺序构造新顺序（交换 index 与相邻项后，对全部条目重新赋连续 `sort_order = i + 1`），仅对 `sort_order` 发生变化的条目调用 `bannerApi.update(id, { sort_order })`，`Promise.all` 后 `fetchBanners()`；失败 `message.error('排序更新失败')` 保持。
  - 这样 3 条并列 `0` 的现存数据首次点击上/下移即归一化为 1..N 稳定顺序，不依赖 DB 默认顺序。
- 不做 UI 风格重设计，不新增页面/路由/权限；缺失记录的实际删除/停用由 Owner/管理员在后台界面执行（部署侧人工动作）。

### D5 测试与证据脚本

- `backend/handlers/banner_test.go` 新增（复用 `testfixtures.SetupTestDB` 与临时 `uploads/media` 目录，测试结束恢复 cwd）：
  - `TestBanner_PublicMissingFileFallbackRatio3874`：active 本地缺失文件 banner → `GET /api/public/banners` 返回 `aspect_ratio == 750/456`（`InDelta` 1e-6），不为 0；
  - `TestBanner_PublicDecodeFailureFallbackRatio3874`：存在但内容非图片（截断/垃圾字节）→ 返回默认比例；
  - `TestBanner_PublicValidFileRatio3874`：真实 750×456 PNG/JPEG → 返回真实比例（与 750/456 一致，另加 300×100 验证 3.0），证明有效文件未被兜底覆盖；
  - `TestBanner_AdminListFileExistsFlag3874`：缺失本地文件 → `file_exists=false`；存在本地文件 → `true`；外部 URL `https://...` → `true`（不误报）；
  - `TestBanner_ListSortTieBreakStable3874`：3 条 `sort_order=0`、不同 `created_at`/`id` 的 banner，在 `GET /api/admin/banners` 与 `GET /api/public/banners` 均按 `created_at asc, id asc` 稳定输出（两种请求顺序一致）。
- `frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx`（Vitest jsdom + `@testing-library/react` `render(` + DOM 断言 + 捕获渲染错误）：
  - 纯函数用例：`normalizeBannerAspectRatio` 对 `0`/`undefined`/`null`/`NaN`/负数/字符串返回 `DEFAULT_BANNER_ASPECT_RATIO`；`resolveBannerImageMode` 对 0/缺省返回 `widthFix`，真实窄图（如 0.3）返回 `heightFix`；`computeBannerBottom` 对 0/缺省返回 `windowWidth / DEFAULT_BANNER_ASPECT_RATIO` 而非 fallback。
  - 真实 `render(` `WeappHome`，fetch mock `/public/banners` 返回包含 `aspect_ratio: 0` 的缺失文件 banner 与正常 750×456 banner（及一条 `aspect_ratio` 缺失项）；等待加载完成后遍历 DOM `img`：对 `aspect_ratio=0` 条目断言 `mode="widthFix"` 且 `style.width` 为 `100%`，不存在 `mode="heightFix"` 或 `style.height: 100%` 的对应图片；正常宽图/窄图行为保持。
- `frontend-pc/tests/bannerThumbnail-3874.test.mjs`（`node --test` + Vite SSR `ssrLoadModule` + `react-dom/server.renderToStaticMarkup`，沿用 #3301 范式）：
  - `fileExists: false` + `url` → HTML 含「图片缺失」与「图片文件缺失」且含 `data-testid="banner-thumb-missing"`，不含正常 `<img`；
  - `fileExists: true` + `url` → 含 `<img`、`src` 指向该 URL、不含「图片文件缺失」；
  - 纯断言 `BannerManagePage.jsx` 对 `handleMoveUp/Down` 的连续 `sort_order` 归一化接线（源码结构断言作为附加，不作为渲染替代）。
- `scripts/verify-3874.sh`：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3874`、末行 `verify_lib_finish 3874 --dir docs/evidence/3874`；支持 `r1..r5|all`；重命令（Go、vitest/node、ESLint）经 `heavy-run.sh --scope host` 单条持锁；不跑全量套件；产物写 `docs/evidence/3874/R*.txt`；基础设施不满足 exit 2 不降级。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3874.sh all`，生成 `docs/evidence/3874/evidence.json` 与 `docs/evidence/3874/pre-ready-3874.json`。

### D6 文档同步（`docs/spec/ui/ui.md`、`docs/topics/frontpage.md`）

- `docs/spec/ui/ui.md`：
  - 数据源条目补充 `GET /api/public/banners` 返回 `aspect_ratio`，缺失/解码失败/缺省时后端返回默认比例 `750/456`；前端 `aspect_ratio <= 0`/缺省必须按默认比例宽图渲染，禁止进入 `heightFix` 全屏拉伸分支。
  - PC 轮播图管理条目（`/system/banners`）补充：列表返回 `file_exists` 文件校验标记；缺失文件缩略图显示「图片缺失 / 图片文件缺失」占位与提示；排序按 `sort_order` 稳定 tie-break（`created_at`,`id`），上下移动对并列排序值归一化为连续序号。
- `docs/topics/frontpage.md`：
  - `bannerBottom` 说明改为使用 `normalizeBannerAspectRatio` / `computeBannerBottom`（缺失或非法比例回退 750/456），不再写 `if (ratio)` 回退猜测高度；补充 `BannerImage` 缺失/0 比例不得 `heightFix` 全屏。

## Core Update

[Core Update Required] —— 同步核心文档与首页专题文档，使 UI/前端契约与本单兜底行为一致（非产品新语义，仅补齐已知字段与异常分支口径）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 首页数据源只列 `image_url,bg_color,link_url,title`，未标注 `aspect_ratio` 与缺失兜底；PC 轮播图管理未描述缺失占位/排序稳定 | 增加 `aspect_ratio` 默认比例 750/456 与前端不得 `heightFix` 拉伸的口径；PC 管理补充 `file_exists` 缩略图占位/提示与并列排序归一化 | 核心 UI 规格需与 #3874 修复后的实际渲染/接口字段一致 |
| `docs/topics/frontpage.md` | `bannerBottom` 示例代码沿用 `const ratio = ...; if (ratio)` | 更新为归一化比例 helper 口径（默认 750/456），记录缺失/0 比例不得全屏拉伸 | 专题文档是首页轮播布局的权威说明，避免后续实现再次引入 0 比例分支 |

## 既有旧断言翻转清单（强制）

| 文件 / 测试 | 旧断言（当前 `origin/develop`） | 新期望 | 依据 |
|---|---|---|---|
| （无） | 无与本单需求相反的既有断言；现有 `TestBanner_CRUD` / `TestBanner_PartialUpdatePreservesSortOrder` 语义保持 | 保持既有断言通过，不修改既有测试期望 | 本单只新增兜底/字段/稳定排序，不推翻旧业务语义 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| weapp 首页轮播第一幅被纵向拉满全屏 | banner 图片文件丢失，`GET /api/public/banners` 返回 `aspect_ratio: 0` | `BannerImage` 以 `aspectRatio && ...` 判宽图，0 走入 `heightFix` + `height:100%` | 无 `aspect_ratio=0`/缺省渲染测试，只有正常 750×456 数据 | `Home.jsx` 4 个 `BannerImage` 调用点 + `bannerBottom` 计算；PC 缩略图同样依赖原始 URL | 后端比例兜底 + 前端共享 `bannerLayout` helper | R2 渲染 `aspect_ratio=0` 断言 `mode="widthFix"` 且无 `heightFix`；修复前为 `heightFix` → FAIL，修复后 PASS | 比例判定唯一 helper + 0/缺省/非法/窄图回归测试；后端缺失文件默认比例测试 |
| `GET /api/public/banners` 返回 `aspect_ratio: 0` 或缺失导致客户端按 0 计算 | 本地 `/uploads/media/` 文件 404、文件损坏、非图片、外部 URL | `GetPublicBanners` 解码失败不赋值，float 零值为 0 | 后端测试只用 CRUD 有/无本地文件，未断言缺失/损坏返回默认比例 | 所有依赖 `aspect_ratio` 的客户端（weapp `BannerImage`/`bannerBottom`） | 后端 `resolveBannerAspectRatio` 默认 750/456 | R1 断言缺失/损坏返回 750/456 非 0、有效文件返回真实比例；修复前缺失返回 0 → FAIL | 默认常量单一来源 + 缺失/损坏/有效三组后端测试 |
| PC 后台轮播图管理缩略图破图且无提示 | DB banner 指向不存在本地文件；admin list 无文件校验字段 | `ListBanners` 直接返回 DB 行，PC `<Image src>` 无 fallback/提示 | 无 admin `file_exists` 测试、无 PC 缺失占位 SSR 渲染测试 | PC 管理页缩略图列、未来其他图片管理若复用同一模式 | 后端 `file_exists` + PC `BannerThumbnail` 占位/fallback | R1 断言缺失/存在/外链的 `file_exists`；R3 SSR 断言缺失占位与「图片文件缺失」可见、正常图片无提示；修复前无占位 → FAIL | 后端文件校验字段 + 前端纯组件真实 SSR 渲染断言 + 负例（存在文件不得显示缺失提示） |
| PC 排序上下移动在并列 `sort_order=0` 时无效且顺序不稳定 | 3 条 active banner 均 `sort_order=0` | SQL 仅 `sort_order asc` 无 tie-break；PC 交换相同值等于 no-op | #2215 只测部分更新保留 sort_order，未测并列排序与移动 | `ListBanners`、`GetPublicBanners`、PC `handleMoveUp/Down` | 后端确定性排序 + PC 归一化连续 sort_order | R1 断言 3 条同 sort_order 的列表顺序稳定（两种接口一致）；修复前依赖 DB 默认顺序可能不同 → FAIL；R3 断言移动逻辑接线 | 两端统一 `sort_order asc, created_at asc, id asc`；移动操作重排连续序号 |
| `bannerBottom` 与图片实际底边错位导致菜单停靠位置异常 | 缺失/非法比例走 fallback 猜测高度 | `if (ratio)` 对 0 走错误分支，未与 `BannerImage` 共用归一化 | 无 `computeBannerBottom` 非法输入测试 | `Home.jsx` `bannerBottom` useMemo、菜单行程 `menuTravel` | 前端共享 `computeBannerBottom` | R2 断言 aspect_ratio=0 时返回 `width / (750/456)` 而非 fallback；修复前走 fallback → FAIL | 统一 helper 测试覆盖 0/缺省/正常/非法窗口 |
| 无效外部/相对 URL 被误判为缺失文件并在后台报错 | banner `image_url` 为 `https://...` 或历史绝对 URL | 若 `file_exists` 对所有 URL 做 `os.Stat` 会误报 false | 负例缺失 | `ListBanners` `bannerFileExists` | 后端 helper 仅校验 `/uploads/media/` 本地路径 | R1 断言外链 `file_exists=true`；若误报则 token=0 FAIL | 外链/本地分支单测固定契约 |
| 测试或文档继续沿用 `if (ratio)`/破图无占位口径 | 后续改动复制 `Home.jsx`/`BannerManagePage.jsx` 旧实现 | 无共享契约文档与 helper 入口 | 专题文档仍展示旧 `const ratio` 代码 | `docs/spec/ui/ui.md`、`docs/topics/frontpage.md`、前端其他图片展示 | 文档同步 + 纯函数 helper | R5 断言两份文档包含默认比例/缺失占位新口径；修复前文档无该口径 → FAIL | Core Update 同步 + R5 静态断言 |
| 后台列表返回 `file_exists` 字段但旧客户端/缺省字段导致误报缺失或渲染异常 | `file_exists` 缺省 undefined 或后端旧版本未返回 | PC 组件若用 `!fileExists` 判定会把 undefined 当成缺失 | 无 `fileExists=undefined` 负例测试 | `BannerThumbnail` 所有调用方 | 前端仅在明确 `fileExists === false` 时显示缺失占位，否则走 Image fallback | R3 增加 `fileExists` 缺省场景断言仍渲染 img；修复前若写 `!fileExists` 会误显示缺失 → FAIL | 明确三态（true/false/undefined）+ SSR 断言 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端 `GET /api/public/banners` 缺失/损坏/有效比例兜底、`GET /api/admin/banners` `file_exists`、并列排序稳定（含负例外链不误报） | `backend/handlers/banner.go`、`backend/handlers/banner_test.go` | `bash scripts/verify-3874.sh r1`（真实 handler 经 `testfixtures.SetupTestDB` 与临时 uploads 目录） | active banner 本地文件缺失/损坏/有效；列表含缺失+存在+外链；3 条同 `sort_order=0` | Go 后端（真实 handler + DB） | R1 token 全为 1：缺失/损坏返回默认 750/456 非 0；有效文件返回真实比例；`file_exists` 缺失 false、存在 true、外链 true；两接口并列排序一致稳定 | `bash scripts/verify-3874.sh r1` → `docs/evidence/3874/R1-backend-banner-fallback.txt` |
| R2 weapp 首页轮播 `aspect_ratio=0`/缺省/非法渲染不进入 heightFix 全屏拉伸，按 750/456 默认比例 widthFix；窄图保持 heightFix；`bannerBottom` 同口径 | `frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/utils/bannerLayout.js`、`frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx` | `bash scripts/verify-3874.sh r2`（Vitest jsdom + `render(` + DOM 断言） | 页面 fetch 返回 `aspect_ratio=0` 与缺省项 + 正常宽图 + 真实窄图 | weapp（jsdom 真实 `render(` DOM） | R2 token 全为 1、errors=0：0/缺省项 `mode="widthFix"` 且无 `heightFix`/`height:100%` 全屏拉伸；正常宽图 widthFix；真实窄图 heightFix；`computeBannerBottom` 0/缺省返回默认比例底边 | `bash scripts/verify-3874.sh r2` → `docs/evidence/3874/R2-weapp-banner-ratio.txt` |
| R3 PC 轮播图管理缩略图缺失占位/提示与存在图片正常渲染（真实 SSR renderToStaticMarkup），并列排序归一化接线 | `frontend-pc/src/pages/System/BannerManagePage.jsx`、`frontend-pc/src/pages/System/BannerThumbnail.jsx`、`frontend-pc/tests/bannerThumbnail-3874.test.mjs` | `bash scripts/verify-3874.sh r3`（Node + Vite SSR `renderToStaticMarkup`） | `fileExists=false` / `fileExists=true` + url；BannerManagePage 移动排序接线 | PC Web（SSR 真实 `renderToStaticMarkup` HTML） | R3 token 全为 1：缺失显示「图片缺失」「图片文件缺失」占位且无正常 img；存在文件显示 img 且无缺失提示；缺失占位 data-testid 可见 | `bash scripts/verify-3874.sh r3` → `docs/evidence/3874/R3-pc-banner-thumbnail.txt` |
| R4 后端构建与全包编译冒烟、移动端修改文件 ESLint 零 `no-undef` 错误 | `backend/handlers/banner.go`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/utils/bannerLayout.js`、`scripts/verify-3874.sh` | `bash scripts/verify-3874.sh r4`（heavy-run 持锁执行编译/逗号 lint） | 完成全部代码修改后的工作树 | Go 后端 + 前端移动端（静态/编译） | R4 token 全期望：GO3874_BUILD_EXIT=0、GO3874_COMPILE_SMOKE_EXIT=0、FE3874_ESLINT_EXIT=0 | `bash scripts/verify-3874.sh r4` → `docs/evidence/3874/R4-build-regression.txt` |
| R5 文档同步：UI 规格与首页专题记录默认比例兜底、不得 heightFix、PC `file_exists` 占位与排序稳定 | `docs/spec/ui/ui.md`、`docs/topics/frontpage.md` | `bash scripts/verify-3874.sh r5`（静态 grep/absence 断言） | 文档更新后 | 文档（仓库静态） | R5 token 全为 1：两份文档含默认比例 750/456 兜底与 `heightFix` 禁止口径；ui.md 含 `file_exists`/缺失占位/并列排序归一化；不再存在旧 `if (ratio)` 回退口径 | `bash scripts/verify-3874.sh r5` → `docs/evidence/3874/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | API | 真实 Gin handler + testfixtures DB（`GET /api/public/banners`、`GET /api/admin/banners`） |
| R2 | render | Vitest jsdom + `@testing-library/react` `render(` + DOM 断言 |
| R3 | render | Vite SSR `renderToStaticMarkup` 真实 HTML 输出 |
| R4 | build | `go build ./...` + 编译冒烟 + ESLint |
| R5 | static | 文档静态断言（非 UI 行） |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3874.sh r1` | `docs/evidence/3874/R1-backend-banner-fallback.txt` | `R1_EXIT=0` `BANNER_MISSING_FILE_FALLBACK_RATIO=1` `BANNER_CORRUPT_FILE_FALLBACK_RATIO=1` `BANNER_VALID_FILE_RATIO=1` `BANNER_ADMIN_FILE_EXISTS_FLAG=1` `BANNER_SORT_TIEBREAK_STABLE=1` | 同左（token 全为 1 且 exit 0） | 缺失/损坏文件返回 0 或非默认比例、有效文件比例被兜底覆盖、缺失/外链 `file_exists` 误判、并列排序两次请求不一致 → 对应 token 非 1 或 EXIT 非 0 即 FAIL；自检 FAIL/ERROR/MISMATCH/ANOMALY 进入 failures 判红 | dev |
| R2 | `bash scripts/verify-3874.sh r2` | `docs/evidence/3874/R2-weapp-banner-ratio.txt` | `R2_EXIT=0` `WEAPP_MISSING_RATIO_NO_HEIGHTFIX=1` `WEAPP_MISSING_RATIO_WIDTHFIX_FULL_WIDTH=1` `WEAPP_VALID_WIDE_RATIO_WIDTHFIX=1` `WEAPP_NARROW_PORTRAIT_HEIGHTFIX=1` `WEAPP_RENDER_ERRORS=0` | 同左（渲染 token 全为 1，errors=0，exit 0） | 真实 DOM 中 aspect_ratio=0/缺省项出现 `mode="heightFix"` 或 `style.height:100%` 全屏拉伸、0/缺省项未 widthFix 满宽、正常宽图被改窄图分支、真实窄图被强制 widthFix、render 捕获 JS 错误 → 对应 token 非期望或 EXIT 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3874.sh r3` | `docs/evidence/3874/R3-pc-banner-thumbnail.txt` | `R3_EXIT=0` `PC_MISSING_FILE_PLACEHOLDER_VISIBLE=1` `PC_MISSING_FILE_WARNING_TEXT=1` `PC_EXISTING_FILE_RENDERS_IMAGE=1` `PC_EXISTING_FILE_NO_WARNING=1` | 同左（token 全为 1 且 exit 0） | SSR HTML 在 `fileExists=false` 时缺少「图片缺失」/「图片文件缺失」占位或仍渲染正常 img、`fileExists=true` 时出现缺失提示、SSR 加载/渲染异常 → 对应 token 非 1 或 EXIT 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3874.sh r4` | `docs/evidence/3874/R4-build-regression.txt` | `R4_EXIT=0` `GO3874_BUILD_EXIT=0` `GO3874_COMPILE_SMOKE_EXIT=0` `FE3874_ESLINT_EXIT=0` | 同左（三个 EXIT token 均为 0 且 R4_EXIT=0） | 后端构建失败、全包编译冒烟失败、移动端修改文件 ESLint 出现 no-undef 错误、自检异常/ERR → 对应 EXIT token 非 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3874.sh r5` | `docs/evidence/3874/R5-docs-sync.txt` | `R5_EXIT=0` `DOC_UI_BANNER_ASPECT_FALLBACK=1` `DOC_UI_BANNER_FILE_EXISTS=1` `DOC_FRONTPAGE_BANNER_ASPECT_FALLBACK=1` `DOC_OLD_BANNER_RATIO_FALLBACK_REMOVED=1` | 同左（token 全为 1 且 exit 0） | 任一文档缺少默认比例 750/456 兜底或 `heightFix` 禁止口径、ui.md 缺少 `file_exists`/缺失占位/排序稳定说明、frontpage.md 仍保留旧 `if (ratio)` 代码块 → 对应 token 非 1 或 EXIT 非 0 即 FAIL | dev |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 后端兜底与文件校验 | seed 4 条 banner：本地缺失文件 active、本地损坏文件 active、本地有效 300×100 PNG active、本地有效 750×456 PNG active；admin 额外含外链 URL 与 3 条同 `sort_order=0` 不同 `created_at` 行；经真实 `BannerHandler` 路由请求 | `GET /api/public/banners`、`GET /api/admin/banners`（经 verify-3874.sh r1） | `docs/evidence/3874/R1-backend-banner-fallback.txt` |
| R2 weapp 缺省比例渲染 | fetch mock `/public/banners` 返回 `aspect_ratio: 0` 条目、缺省 `aspect_ratio` 条目、750×456 宽图、真实窄图（0.3）；真实 `render(` WeappHome；DOM 查询 img 的 `mode`/`style` | `frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx`（经 verify-3874.sh r2） | `docs/evidence/3874/R2-weapp-banner-ratio.txt` |
| R3 PC 后台缩略图 | `BannerThumbnail` props：`fileExists=false` + `/uploads/media/missing.webp`；`fileExists=true` + `/uploads/media/valid.webp`；Vite SSR `renderToStaticMarkup` | `frontend-pc/tests/bannerThumbnail-3874.test.mjs`（经 verify-3874.sh r3） | `docs/evidence/3874/R3-pc-banner-thumbnail.txt` |
| R4 构建与 lint | 修改后的工作树（banner.go、Home.jsx、bannerLayout.js） | `cd backend && go build ./...` + 全包编译冒烟 + 修改文件 ESLint（经 verify-3874.sh r4） | `docs/evidence/3874/R4-build-regression.txt` |
| R5 文档同步 | `docs/spec/ui/ui.md`、`docs/topics/frontpage.md` 文件内容 | `verify-3874.sh r5` 静态断言（经 verify-3874.sh r5） | `docs/evidence/3874/R5-docs-sync.txt` |

### Assertions

- headers: 每个 artifact 首行 provenance `# build=1.0.<fix> # commit=<fix> # dirty=false`，末行 `RESULT: PASS`；`evidence.json` `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 含短 hash、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`
- title/section order: 文档同步保持原有章节顺序与标题；`docs/topics/frontpage.md` bannerBottom 代码块更新为归一化 helper 口径
- row count: R1–R5 共 5 条 Evidence Contract 与 5 条矩阵/G0 行一一对应，每行映射一个 R 行
- ID set: R1..R5 无重复；每行断言 token 与合同逐字一致（禁止增删/改名）
- language: 用户面中文文案逐字一致（「图片缺失」「图片文件缺失」）；技术日志保持英文
- derived values: 默认比例 `750/456 ≈ 1.6447`（允许 1e-6 误差）；有效文件比例 `width/height`；`file_exists` 仅对 `/uploads/media/` 本地路径判定，外链恒 true；`computeBannerBottom` 宽图 = `windowWidth / ratio`
- provenance: 所有 artifact 在 fix commit 后、干净 worktree 生成；Go 测试使用真实 testfixtures DB（禁 skip）；前端 R2 真实 `render(`/DOM，R3 真实 `renderToStaticMarkup`
- negative: R1 断言缺失/损坏不返回 0 且外链 `file_exists` 不为 false；R2 负例断言 0/缺省项 DOM 不得出现 `heightFix`/`height:100%`；R3 负例断言正常图片不得出现缺失提示且缺失文件不得渲染正常 img；R5 负例断言旧 `if (ratio)` 口径已移除；自检 FAIL/ERROR/MISMATCH/ANOMALY 进入 failures 并使对应行 FAIL

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3874/R1-backend-banner-fallback.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3874/R2-weapp-banner-ratio.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3874/R3-pc-banner-thumbnail.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3874/R4-build-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3874/R5-docs-sync.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（代码/文档/Issue 为据）**：
  1. Issue #3874 正文（预生产只读核查：id `13fc5d0f-bb2a-4d6a-b640-e73d93bcfe34`、`aspect_ratio: 0`、文件不存在、其余 3 幅 750×456 → 1.6447、3 条 active `sort_order=0` 并列）；
  2. 后端：`backend/handlers/banner.go:31-49,259-310`、`backend/main.go:222,294-297,1314`、`backend/handlers/banner_test.go`；
  3. weapp：`frontend-mobile/src/pages-weapp/Home.jsx:55-76,254-268,862-910`；H5 `frontend-mobile/src/pages/Home.jsx:430-480`；工具/测试：`frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/home-default-category-3080.test.jsx`、`frontend-mobile/scripts/page-smoke/setup.js`；
  4. PC：`frontend-pc/src/pages/System/BannerManagePage.jsx:70-100,125-135`；测试范式 `frontend-pc/tests/staffOrgNickname-3301.test.mjs`（Vite SSR + `renderToStaticMarkup`）；
  5. 文档：`docs/spec/ui/ui.md:363,3941`、`docs/topics/frontpage.md:84-110,306`；
  6. 证据基础设施：`scripts/verify-lib.sh`、`scripts/verify-3578.sh`、`~/.config/opencode/scripts/heavy-run.sh`、`frontend-mobile/package.json`（Vitest smoke）与 `frontend-pc/package.json`（无 vitest/jsdom，采用 Vite SSR 真实渲染）。
- **差异/基线核对（只读命令，baseline `fe892b0ea`）**：
  - `git grep -n "aspect_ratio" -- frontend-mobile/src backend/handlers`：仅 `Home.jsx` 4 处 `BannerImage` + `bannerBottom` 与 `banner.go` `BannerWithRatio`；H5 无分支依赖；
  - `git grep -n "Order(\"sort_order" -- backend/handlers/banner.go`：2 处均无 tie-break；
  - `git grep -n "BannerImage\|heightFix" -- frontend-mobile`：确认 0/缺省即非宽分支；
  - `git grep -n "bannerApi\|BannerManagePage" -- frontend-pc`：确认后台列表/排序实现，无既有 banner 测试；
  - 预生产数据问题（缺失文件 active 记录）不能由 AI 直接改库：代码提供 `file_exists` 与占位，缺失记录的删除/停用作为部署侧人工动作在验收阶段执行。
- **损坏输入/拒绝规则**：
  1. `aspect_ratio` 为非有限数/<=0/缺省时前端仍进入 `heightFix` 或 `height:100%` → R2 判红；
  2. `GetPublicBanners` 对本地缺失/损坏文件仍返回 0 → R1 判红；
  3. admin list 外链被误判 `file_exists=false` 或缺失文件被判 true → R1 判红；
  4. 同 `sort_order` 并列时列表顺序随 DB 返回变化 → R1 判红；
  5. PC 缺失文件仍渲染 `<img>` 且无「图片文件缺失」提示 → R3 判红；
  6. 文档保留旧 `if (ratio)` 回退口径 → R5 判红。
- **工具盲区与替代验证**：frontend-pc 无 jsdom/@testing-library（package.json 仅有 build/lint），因此 R3 按 #3301 既有口径使用 Vite SSR `ssrLoadModule + react-dom/server.renderToStaticMarkup` 做真实 HTML 渲染断言（token 含 `render`），不以构建成功/grep 文案替代；weapp 无真机自动化，R2 用 Vitest jsdom 真实 `render(` + DOM 样式/mode 断言，真机截图作为验收阶段人工回执另行说明。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 前端比例唯一源为 `bannerLayout.js`（默认 750/456，0/缺省/非法回退默认比例，0/缺省不得 `heightFix`）；`BannerImage` 与 `bannerBottom` 共用 | Architect（依据 Issue 期望 2 与 F2/F3） | 已锁定：R2 全部 token=1（`WEAPP_MISSING_RATIO_NO_HEIGHTFIX=1` 等） | 阻塞实现；仍出现 heightFix 全屏拉伸或双份比例分支即 FAIL |
| D2 后端 `GetPublicBanners` 缺失/损坏/非本地 URL 返回 `DefaultBannerAspectRatio = 750/456`，有效文件返回真实比例 | Architect（依据 Issue 期望 3 与 F1） | 已锁定：R1 `BANNER_MISSING_FILE_FALLBACK_RATIO=1`、`BANNER_CORRUPT_FILE_FALLBACK_RATIO=1`、`BANNER_VALID_FILE_RATIO=1` | 阻塞实现；返回 0 或有效比例被覆盖即 FAIL |
| D3 `ListBanners` 增加 `file_exists`：仅 `/uploads/media/` 本地路径按 `os.Stat` 判定，外链恒 true；不删除/停用 DB 记录 | Architect（依据 Issue 期望 1 与 F4/F6） | 已锁定：R1 `BANNER_ADMIN_FILE_EXISTS_FLAG=1`；R3 缺失占位渲染 token 全 1 | 阻塞实现；误判外链/缺失记录被静默改库即 FAIL（AI 不直接改 DB） |
| D4 排序稳定：两接口统一 `sort_order asc, created_at asc, id asc`；PC 上下移动将并列排序归一化为连续 1..N | Architect（依据 Issue 根因 4 与 F5） | 已锁定：R1 `BANNER_SORT_TIEBREAK_STABLE=1`；R3 排序接线断言 | 阻塞实现；并列仍不确定或移动仍 no-op 即 FAIL |
| D5 预生产缺失文件 banner 的删除/停用为部署侧人工动作（Owner/授权管理员在 PC 后台完成），不纳入代码合同行，不由 AI 直接修改数据库 | Architect（依据仓库红线「AI 不得自行修改 DB/预生产数据」） | 部署侧待办在验收阶段以人工清单形式告知；代码验收不依赖该数据动作（`file_exists` + 占位 + 比例兜底足以避免破图与拉伸） | 不阻塞代码实现/审计；若验收发现缺失记录未处理，按部署侧人工项跟踪，不修改本计划代码合同 |
| D6 文档同步先行：`docs/spec/ui/ui.md` 与 `docs/topics/frontpage.md` 同批更新 | Architect（依据 Core Documents 一致性） | 已锁定：R5 全部 token=1 | 阻塞实现；文档仍保留旧比例口径即 FAIL |
| D7 不新增模型字段/数据库迁移；不改变现有 CRUD/sort_order 部分更新语义（#2215 保持） | Architect（依据 F1/F4 与既有 `TestBanner_PartialUpdatePreservesSortOrder`） | 已锁定：R1 既有 `TestBanner_CRUD`、`TestBanner_PartialUpdatePreservesSortOrder` 仍通过；无 migration 文件 | 阻塞实现；新增迁移或改变部分更新语义视为超范围 |
| D8 Selector 未知标签 `size:M` 为工作量标签而非 checks 模块，已记录 `WARN:CHECK_UNKNOWN_TAG`；未选中 dropped 模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`，不静默忽略 | Architect | 已锁定：计划头部逐项列出；无遗漏检查 | 未知模块被遗漏则计划不完整，回 Architect |
| D9 frontend-pc 无 vitest/jsdom，R3 采用既有 Vite SSR `renderToStaticMarkup` 真实渲染范式（非静态 grep 替代） | Architect（依据 F8 与 #3301 先例） | 已锁定：R3 token 含 SSR 渲染断言；`evidence_type: render` | 阻塞实现；用构建通过/源码 grep 替代 R3 渲染即 FAIL |

## Out of Scope

- 不直接修改预生产/生产数据库或删除服务器上传文件；缺失文件的 banner 记录由 Owner/授权管理员在 PC 后台删除或停用（部署侧人工动作，见 Decision Lock D5）。
- 不恢复丢失的原始图片文件（`/uploads/media/1786586101089179239_208a0539.webp` 的文件恢复属素材/运维侧，代码只保证缺文件时安全兜底与可操作提示）。
- 不做小程序/H5 首页轮播视觉重设计、不改轮播交互/克隆项逻辑/自动播放计时；不改 H5 `frontend-mobile/src/pages/Home.jsx`（`aspectFill` 无本缺陷）。
- 不新增或修改数据库表/列/迁移；不改变 banner CRUD、`sort_order` 部分更新语义（#2215）、`ValidateBannerFiles` 启动只告警不阻断策略。
- 不处理 PC 商城图片管理（`MallImageManageCard`）的同类缺失文件占位（无 `file_exists` 后端字段；如需同等待遇另立 Issue）。
- 不做真机微信截图/人工走查的自动化替代（验收阶段真机复测为人工回执）；不在本单运行全量 Go/前端构建套件（按仓库门禁口径由 targeted + 编译冒烟/批次 gate 承担）。
- 不修改 `docs/evidence` 下其他 issue 的历史证据/计划；不改 `scripts/verify-3836.sh` 等其他 runner。

### Workload

- Size: M
- Basis: 1 个后端实现文件 + 1 个后端测试文件 + 1 个移动端实现（Home.jsx）+ 1 个新增移动端 pure util + 1 个移动端 render smoke + 1 个 PC 页面修改 + 1 个新增 PC 组件 + 1 个 PC 渲染测试 + 1 个证据 runner + 2 份文档更新 + 5 条证据合同行；无 migration、无新外部依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `backend/handlers/banner.go`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/src/utils/bannerLayout.js`
- `frontend-pc/src/pages/System/BannerManagePage.jsx`
- `frontend-pc/src/pages/System/BannerThumbnail.jsx`

测试：

- `backend/handlers/banner_test.go`
- `frontend-mobile/scripts/page-smoke/home-banner-ratio-3874.test.jsx`
- `frontend-pc/tests/bannerThumbnail-3874.test.mjs`

文档：

- `docs/spec/ui/ui.md`
- `docs/topics/frontpage.md`

证据脚本与产物：

- `scripts/verify-3874.sh`
- `docs/evidence/3874/plan.md`
- `docs/evidence/3874/R1-backend-banner-fallback.txt`
- `docs/evidence/3874/R2-weapp-banner-ratio.txt`
- `docs/evidence/3874/R3-pc-banner-thumbnail.txt`
- `docs/evidence/3874/R4-build-regression.txt`
- `docs/evidence/3874/R5-docs-sync.txt`
- `docs/evidence/3874/evidence.json`
- `docs/evidence/3874/pre-ready-3874.json`

*Model: DeepSeek V4.1 Flash 1214*

