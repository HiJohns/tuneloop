## Accepted Plan (Rev 1)

Issue: #3819 — [Bug][H5/weapp] RichContent 图文同段落时文字被丢弃（小程序只显示图片）
Checks-Index: v1
Tags: bug, status:todo, size:M, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M" --files "frontend-mobile/src/utils/content.js,frontend-mobile/src/components/RichContent.jsx,frontend-mobile/scripts/page-smoke/rich-content-mixed-3819.test.jsx,frontend-mobile/scripts/page-smoke/rich-content-mixed-weapp-3819.test.jsx,scripts/verify-3819.sh,docs/evidence/3819/plan.md,docs/evidence/3819/R1-rich-content-mixed-render.txt,docs/evidence/3819/R2-lint-regression-build-h5.txt,docs/evidence/3819/R3-build-weapp-probe.txt" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`（流程/工作量标签，不是 checks 模块名；登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`rich-content-check` 由 R1 真实 `render(` + `fireEvent` + `screen` + DOM（H5 与 weapp 平台 mock）承担；`frontend-ui-interaction-check` 由 R1 断言文字可见 + 图片可点击预览承担；`render-smoke-check` 由 R1 渲染与 R2/R3 双端 fresh build 承担；`core-doc-check` 已只读核对核心文档 `docs/spec/ui/ui.md:1973`（RichContent 渲染手册富文本，图片经 `normalizeContentUrls` 归一）与 `AGENTS.md` 富文本红线，无冲突口径，本单无 Core Update；`contract-check` / `external-api-check` 无 API/数据流变更（仅内部 helper 返回值结构保持）；`i18n-scan` 不新增用户可见文案/locale；`presentation-contract` 无 section/locale/export 体系变更；`frontend-diag` 已按源码根因直修（无模糊 Console 错误，直接根因短路）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3780/#3793/#3808 等，无与 #3819 冲突的既有结论）。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md:1973` 与 `AGENTS.md` 富文本红线均与修复方向一致，无冲突口径；本单不改核心文档）。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e2e160b8`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `splitRichTextImages` 使用正则 `/<p[^>]*>[^<]*<img[^>]*src="([^"]+)"[^>]*>[^<]*<\/p>/gi` 匹配整段 `<p>…<img>…</p>`，但匹配后只产出 `{ type: 'img', src: match[1] }`；同一 `<p>` 内的前后文字（`AAA ` / `33光标测试 BBB`）被整段消费后丢弃 | `frontend-mobile/src/utils/content.js:32-49`（`splitRichTextImages`） | 图文同段落时所有非图片文本丢失；违反 Issue「不丢失任何非图片文本/标签内容」 |
| F2 | 共享组件 `RichContent` 在归一化 URL、注入图片 `max-width` 后调用 `splitRichTextImages`，把 `{type:'img'}` 渲染为可点击预览的 Taro `<Image>`，把 `{type:'html'}` 交给 `<RichText>`；H5/weapp 共用唯一实现 | `frontend-mobile/src/components/RichContent.jsx:16-49`；`frontend-mobile/src/utils/content.js` | helper 返回值结构 `{type:'html',content}` / `{type:'img',src}` 已被 RichContent 消费；修复应保持该契约，无需改调用方 |
| F3 | 旧正则只匹配「段落内单个双引号 `src` 图片、且 img 前后无其他标签」的形态：同段落多图（`<p><img a><img b></p>` 因 `[^<]*` 命中失败）不拆分为可预览图片；单引号 `src` 不匹配；图片与文字/其它标签混排时整段被当图片丢弃文本 | `frontend-mobile/src/utils/content.js:40` | 同类别/边界形态（多图、单引号 src、多段落混排）需要语义正确且不丢文本 |
| F4 | `RichContent` 将全部 img 段落的 `src` 收集为 `imageUrls`，点击任一 `<Image>` 调 `previewImage({ urls, current: seg.src })`；H5 `previewImage` 渲染 `z-index:9999` 覆盖层，weapp 委托 `Taro.previewImage` | `frontend-mobile/src/components/RichContent.jsx:30,36-43`；`frontend-mobile/src/platform/browser.js:245`；`frontend-mobile/src/platform/index.weapp.js:149` | 修复后混合段落中的图片仍须作为 `img` 段被收集并支持点击预览（多图切换/当前图正确） |
| F5 | 既有测试盲区：`membership-handbook-3780.test.jsx` 只断言独立页渲染 `<p>会员手册富文本内容3780</p><p><img …></p>`（纯文字段 + 纯图片段）的 `textContent` 与 `img[src*]`，未覆盖同段落图文混排；无任何测试直接覆盖 `splitRichTextImages` 混合段落文本保留 | `frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx:132-158` | 缺陷由测试盲区漏过；需新增 #3819 渲染/helper 用例（H5 + weapp）且不翻转既有断言 |
| F6 | 核心文档/红线：`AGENTS.md` 富文本红线要求所有富文本渲染走共享 `RichContent`，由其在内部完成 origin 推导、URL 规范化、图片内联 style、图片拆分渲染（`<Image>` + previewImage）；`docs/spec/ui/ui.md:1973` 写会员规则与权益手册独立页正文经 `RichContent` 渲染、图片经 `normalizeContentUrls` 归一；`docs/cases/h5-weapp-differences.md` 无新增差异口径 | `AGENTS.md:373-385`；`docs/spec/ui/ui.md:1973` | 修复在共享 helper 内完成，H5/weapp 行为一致，无新跨端差异、无核心文档冲突 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 图文混排时保留文字顺序与全部文本 | D1：重写 `splitRichTextImages` 为逐 `<img>` 拆段；同一 `<p>` 内图片前后的文字保留（在图片前闭合 `</p>`、图片后重开 `<p>`），按 HTML 顺序输出 `html` / `img` 交替段；不丢任何非图片文本/标签；R1 断言 `AAA` 与 `33光标测试 BBB` 均在渲染 DOM 中可见且顺序正确 |
| 仅将纯图片段落/图片节点拆为可点击预览的 Taro `<Image>`，或在保持图文相对顺序的前提下正确渲染 | D1：所有含 `src` 的 `<img>` 节点都拆为 `{type:'img',src}`（纯图片段落只产出 img 段；不保留空 `<p></p>` 包装），由既有 RichContent 渲染为 Taro `<Image>`；混合段落图文相对顺序由段数组顺序保证；R1 断言纯图片段、混合段、多图/多段落顺序 |
| 不丢失任何非图片文本/标签内容 | D1：非图片 HTML 片段原样保留（仅去掉拆分产生的空 `<p></p>` 包装）；无图片输入保持原样单 html 段；R1 断言纯文本/标签/多段落文本全部保留，负例断言旧正则丢失文本 |
| 图片仍支持点击预览；图片 URL 仍归一化 | D1 不改 RichContent 的 `normalizeContentUrls` / `injectResponsiveImageStyle` / `imageUrls` / `previewImage` 链路；R1 断言 origin 覆盖下相对 `src` 归一化为绝对 URL，H5 点击打开预览覆盖层（当前图正确），weapp 平台 mock 下点击调用 `previewImage({urls,current})`；R3 wxml 探针确认 weapp 产物无原生 HTML 交互/媒体标签 |
| 测试覆盖：纯图片段落；同段落文字+img+文字；多图/多段落混合；H5 与 weapp render 断言（文字可见 + 图片可预览） | D2：新增 `rich-content-mixed-3819.test.jsx`（H5 真实 `render(` + `fireEvent` + `screen`/DOM，含纯图片/混合/多图多段落/负例旧正则）与 `rich-content-mixed-weapp-3819.test.jsx`（mock `../../src/platform` 取 `index.weapp`，`previewImage` spy + DOM 文字断言）；D3=R1 证据 |
| 不引入 weapp 原生 HTML 交互/媒体标签 | D1 仅修改 helper 返回值，不新增任何 JSX/原生 HTML 标签；R3 fresh `build:weapp` + 产物 wxml 原生标签探针 `R3_WXML_NATIVE_TAGS=0` |
| 关联 #3780 / #1907 回归 | D3：R2 定向回归 `membership-handbook-3780.test.jsx`、`h5-image-preview-fit-3793.test.jsx`、`tech-list-3227.test.jsx` + ESLint + fresh H5 build；R3 fresh weapp build；不翻转既有断言 |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/utils/content.js`：`splitRichTextImages` 逐 `<img>` 拆段并保留全部文本

1. **输入/输出契约保持**：仍返回有序数组 `{ type: 'html', content }` / `{ type: 'img', src }`；空输入返回 `[{ type: 'html', content: html || '' }]`；无 `<img\b` 输入返回单个 `{type:'html', content: html}` 原样（不变）。`RichContent.jsx` 无需改动（继续做 origin 归一、style 注入、Image 渲染与 preview）。
2. **逐 `<img ...>` 拆段**：
   - 用全局标签扫描识别每个 `<img\b[^>]*>`，从标签中提取 `src`（同时支持双引号、单引号与无引号 `src`；大小写不敏感）；无 `src` 的 `<img>` 不拆出，留在原 HTML 中，不丢内容。
   - 记录当前是否位于未闭合的 `<p ...>` 内：若 `<img>` 在 `<p>` 内，关闭该 `<p>` 后再输出 img 段（即图片前的片段追加 `</p>`），输出 `{type:'img', src}` 后为后续片段重新打开同一个 `<p ...>`（保留属性）；同一段落多处图片重复该规则；`<p>` 外（裸 `<img>` 或其它容器内）直接按位置切片保留前后 HTML。
   - 当 `<img>` 前后片段为拆分产生的空段落包装（只含空白与 `<p ...></p>`，或仅 `<p>`/`</p>` 标签）时丢弃该空片段；含任何非图片文本或其它标签（如 `<strong>`、`<br>`、`<hr>`、实体）的片段必须保留。
   - 多个 `<p>` 段落与多个 `<img>` 混排时按原始顺序输出；`<img>` 的 `src` 原样传递（URL 归一化仍由 RichContent 在上游完成）。
3. **不丢文本的确定性**：对任意输入，输出所有 `html` 段的纯文本（去标签/折叠空白后）+ 所有 `img` 段 `src` 的序列必须覆盖原始 HTML 中全部非图片文本与全部图片，且顺序一致；纯图片段落 `<p><img ...></p>` 只产生一个 `{type:'img', src}`；本 Issue 实例 `<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>` 依次产出 `html`（含 `AAA`）、`img`（该 src）、`html`（含 `33光标测试 BBB`）。
4. **不改其它 helper**：`normalizeContentUrls`、`injectResponsiveImageStyle`、`htmlToPlainText`、`summarizePlainText` 保持原语义；不新增裸 `<RichText>` 或原生 HTML 交互/媒体标签。

### D2 新增测试（vue 风格 vitest/jsdom，`frontend-mobile/scripts/page-smoke/`）

- **`rich-content-mixed-3819.test.jsx`（H5 渲染 + helper 行为 + 负例）**：
  - 使用真实 `render(` + `fireEvent` + `screen`/DOM；`emit` 同时写 stdout 与 `VERIFY_TOKEN_FILE`；`afterEach` 清理 `cleanup()` 与挂在 `document.body` 的 `z-index:9999` 预览覆盖层。
  - 用例 1（本 Issue 实例，origin 覆盖）：`<RichContent html={'<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>'} origin="https://wx.example.test" />` → DOM 文本同时含 `AAA` 与 `33光标测试 BBB`；存在 `img` 且 `src === 'https://wx.example.test/uploads/media/1798589543684798574_3236430e.webp'`；点击该 `img` 后出现 `z-index:9999` 预览覆盖层且 `preview-image` 的 `src` 为该归一化 URL。输出 `R1_MIXED_TEXT_VISIBLE=1`、`R1_MIXED_IMAGE_PREVIEW_H5=1`、`R1_URL_NORMALIZED=1`。
  - 用例 2（纯图片段落）：`<p><img src="/uploads/media/pure-3819.webp"></p>` → `splitRichTextImages` 结果为单个 `{type:'img'}`（无空 html 段）；点击预览打开覆盖层且当前图正确。输出 `R1_PURE_IMAGE_BLOCK_ONLY=1`。
  - 用例 3（多图 + 多段落混合）：如 `<p>前文A</p><p>中段 <img src="https://cdn.example/a.webp"> 夹文</p><p><img src="https://cdn.example/b.webp"></p><p>尾文B</p>` → DOM 中 `前文A` < `中段` < `夹文` < `尾文B` 顺序保持，两个 `img` 顺序为 `a.webp`、`b.webp`；点击第二张图打开预览覆盖层 `preview-image` 为 `b.webp` 且 `preview-counter` 为 `2 / 2`。输出 `R1_MULTI_ORDER_PRESERVED=1`。
  - 用例 4（负例/红绿）：测试内保留旧正则实现 `legacySplitRichTextImages`（仅用于负例断言），对同一混合段落输出只含 `img` 段、文本 `AAA` 与 `33光标测试 BBB` 均缺失；现代码输出与负例判定均为真。输出 `R1_LEGACY_REGEX_DROPS=1`。
- **`rich-content-mixed-weapp-3819.test.jsx`（weapp 平台 mock 渲染）**：
  - `vi.mock('../../src/platform', async () => { const actual = await import('../../src/platform/index.weapp'); return { ...actual, previewImage: vi.fn() } })`；导入被 mock 的 `previewImage`（或 `* as platform`）与 `RichContent`。
  - 渲染同一混合段落（origin 覆盖）→ DOM 文本含 `AAA` 与 `33光标测试 BBB`；`img` 存在；`fireEvent.click(img)` 后 spy 被调用恰一次且参数 `{ urls: [normalized], current: normalized }`。输出 `R1_WEAPP_TEXT_VISIBLE=1`、`R1_WEAPP_PREVIEW_CALLED=1`。
  - 说明：`@tarojs/components` 在 vitest 下由既有 alias 映射到 `taro-shim.js`（`Image`→`img`、`RichText`→`dangerouslySetInnerHTML` div），故 jsdom 断言文字可见；真实 weapp 可达性/无原生 HTML 标签由 R3 的 fresh `build:weapp` + wxml 探针承担。

### D3 证据 runner `scripts/verify-3819.sh`（新增）

- 结构沿用 `scripts/verify-3793.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3819`；末行 `verify_lib_finish 3819`；支持 `r1` / `r2` / `r3` / `all`；重命令（vitest / eslint / npm build）经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测；`ensure_frontend_deps` 在 worktree 复用主树 `node_modules`；`verify_lib_dirty` 排除 `docs/evidence/3819` 与 `tmp`；产物只写 `docs/evidence/3819/R*.txt`；不跑全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready。
- `r1` → `docs/evidence/3819/R1-rich-content-mixed-render.txt`：vitest 运行两个新测试文件（`rich-content-mixed-3819.test.jsx`、`rich-content-mixed-weapp-3819.test.jsx`），采集并校验 `R1_MIXED_TEXT_VISIBLE` / `R1_MIXED_IMAGE_PREVIEW_H5` / `R1_PURE_IMAGE_BLOCK_ONLY` / `R1_MULTI_ORDER_PRESERVED` / `R1_URL_NORMALIZED` / `R1_WEAPP_TEXT_VISIBLE` / `R1_WEAPP_PREVIEW_CALLED` / `R1_LEGACY_REGEX_DROPS` 均为 1，并追加 `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3819/R2-lint-regression-build-h5.txt`：Node 22 ESLint `src/utils/content.js`（`no-undef=0`）+ 定向 vitest 3 个既有回归文件（`membership-handbook-3780.test.jsx`、`h5-image-preview-fit-3793.test.jsx`、`tech-list-3227.test.jsx`，`R2_REGRESSION_TESTS=3`）+ 删除 `dist-h5` 后 fresh `npm run build:h5`。
- `r3` → `docs/evidence/3819/R3-build-weapp-probe.txt`：删除 `dist-weapp` 后 fresh `npm run build:weapp` + 产物探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l`，且 `dist-weapp/app.json` 必须存在，否则探针计数置 999），期望 `R3_BUILD_WEAPP_EXIT=0`、`R3_WXML_NATIVE_TAGS=0`。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3819.sh all` 生成 R1–R3 产物并写 `docs/evidence/3819/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3819/pre-ready-3819.json`。

## 被翻转的既有断言（语义变更强制清单）

本单无既有断言翻转：既有 `content.js` 测试（`tech-list-3227.test.jsx` 的 `htmlToPlainText`/`summarizePlainText`）与 `membership-handbook-3780.test.jsx`（纯文字段 + 纯图片段渲染）、`h5-image-preview-fit-3793.test.jsx`（预览覆盖层样式契约）均保持通过；`splitRichTextImages` 的纯图片段落拆分语义仍成立（纯图片段落仍只产出 img 段），仅扩展为不丢混合段落文本/多图。

| 文件:行 | 期望（保持） | 理由 |
|---|---|---|
| `frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx:132-158` | 会员手册独立页渲染纯文字段 + `<p><img></p>`，`textContent` 与 `img[src*]` 命中 | 上游 `normalizeContentUrls` / 纯图片段落拆分语义不变；R2 定向回归 |
| `frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx` | `previewImage` 覆盖层 `z-index:9999`、`preview-image`/`preview-counter` 样式与多图切换 | 本单不改 `platform/browser.js`；R1/R2 复用同一覆盖层 DOM 契约 |
| `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx:218-269` | `summarizePlainText` 截断/fail-open 语义 | 本单不改 `htmlToPlainText`/`summarizePlainText`；R2 定向回归 |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 小程序会员手册只显示图片，同一 `<p>` 的 `AAA` / `33光标测试 BBB` 消失 | 后台保存 `<p>AAA <img src="…">33光标测试 BBB</p>` 后在 weapp/H5 打开会员规则与权益手册独立页 | `splitRichTextImages` 正则整段匹配 `<p>…<img>…</p>` 却只输出 `{type:'img'}`，丢弃匹配区间内的前后文字 | 既有 `membership-handbook-3780.test.jsx` 只测纯文字段 + 纯图片段，无同段落图文混排 | 任何走共享 `RichContent` 的页面（`MembershipHandbook`、`ContentPage`、`TechDetail`）与 H5 端 | `frontend-mobile/src/utils/content.js::splitRichTextImages` 逐 img 拆段并保留文字片段 | R1 混合段落用例：旧正则负例断言文本缺失 → 修复后 DOM 含 `AAA` 与 `33光标测试 BBB` 且图片可预览 | 新增同段落图文混排渲染断言 + 负例旧正则检测，锁定「文本不得丢失」 |
| H5 端同样只显示图片（两端受影响） | 同一混合段落 HTML 在 H5 端渲染 | 与 weapp 共用 `content.js::splitRichTextImages`（F1），缺陷位于共享 helper 而非平台层 | 既有 H5 测试未覆盖混合段落；#1907 只覆盖纯图片段落拆分 | `RichContent.jsx` 的 `segments.map` 按段渲染 | 共享 helper 一次修复，两端同步 | R1 H5 用例断言 `document.body.textContent` 含前后文字 + 点击预览 | 共享 helper 修复避免平台分支漂移；H5/weapp 双测试文件 |
| 纯图片段落 `<p><img …></p>` 拆出空 `<p></p>` 或渲染空白，破坏既有可预览行为 | 修复改为按 img 拆段后直接保留前后 `<p>` 标签 | 在 `<p>` 内切分需闭合/重开 `<p>`，未处理空包装会产生多余 html 段 | 旧实现只测过 `<p><img></p>` 能拆出 img，但未断言无空段 | 多个纯图片段落、图片是段落唯一子节点 | helper 丢弃仅由空 `<p></p>`/空白组成的片段 | R1 纯图片用例断言 `splitRichTextImages` 只含单个 img 段且点击打开预览 | 空段丢弃规则仅限空段落包装，不吞任何文本/其它标签 |
| 同一段落多张图片（`<p><img a><img b></p>`）全部留在 `<RichText>` 内，weapp 无法点击预览 | Quill 编辑器同段落插入两张图片 | 旧正则 `[^<]*` 在第一个 `<img>` 后无法跨第二个 `<` 匹配，整段未命中 | 无多图同段落用例 | 多图混排（文字+多图）、多段落图片 | 改为逐 `<img>` 全局扫描，每个 img 独立成段 | R1 多图/多段落用例断言图片节点顺序与预览计数 `2 / 2` | 测试覆盖同段落多图与跨段落多图混排 |
| 单引号 `src='…'` 或不带引号 `src` 的图片不拆分、不可预览 | 富文本 HTML 由其它编辑器/来源产出不同引号形式 | 旧正则只接受 `src="([^"]+)"` | 既有测试只使用双引号属性 | 任何含 `<img>` 的富文本片段 | 提取 src 正则同时支持双引号/单引号/无引号且大小写不敏感；无 src 的 img 保留在 html 段 | R1 断言目标图片（双引号）与 helper 边界不回归；实现覆盖引号变体 | helper 使用统一 src 提取逻辑，不依赖单一引号形式 |
| 混合段落相对顺序（文字→图片→文字）错乱或图片预览列表乱序 | 多图/多段落同时存在时按段重新拼接 | 若修复时把文字合并到一处或先输出全部图片会破坏顺序 | 无顺序/多图 URL 列表断言 | 多段落混排、单段落多图 | 段数组严格按原 HTML 顺序交替输出 `html`/`img`；RichContent 的 `imageUrls` 按段顺序收集 | R1 多图用例断言 DOM 文本/图片顺序与点击第二张当前图/计数正确 | 测试用可见顺序与预览当前图/计数双重断言 |
| 相对 `/uploads/...` 图片 URL 未归一化导致 weapp 预览/加载失败 | helper 修改时绕过 `normalizeContentUrls` 或改用原始 src | RecContent 上游归一化顺序被改/测试未用 origin 覆盖断言 | 既有 3780 用例使用无 origin 的相对路径仅做 `src*=` 断言，未证明绝对 URL | `MembershipHandbook` / `ContentPage` / `TechDetail` 的 origin 推导 | 保持 RichContent 现顺序：先 `normalizeContentUrls` 再注入 style 再 split；`src` 原样传递 | R1 `origin="https://wx.example.test"` 用例断言 img 与预览 src 为绝对 URL | 计划锁定不改 RichContent 调用链；测试显式传 origin 断言绝对 URL |
| 修复尝试在 weapp 可达路径引入原生 HTML 标签或裸 `<RichText>`，造成样式/事件静默失效 | 为保留文字/图片手写 JSX 标签或绕过共享组件 | 可能误把 html 片段改成原生 `<div>/<img>/<p>` 或直接 `<RichText>` 包裹混合段落 | 若只跑 jsdom 渲染不检查 weapp 构建产物会漏掉原生标签 | `RichContent.jsx` 与所有富文本页面；M 端 styles 禁区 | 仅改纯函数 helper；RichContent 继续用 Taro `<View>/<RichText>/<Image>`，不新增 JSX 标签 | R3 fresh `build:weapp` + wxml 原生标签探针 `R3_WXML_NATIVE_TAGS=0`；R1 weapp 平台 mock render 断言 | 单测 + weapp 构建产物探针；AGENTS.md 富文本红线与流程可达性检查 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 RichContent 图文混排渲染：同段落文字+img+文字保留全部文字与顺序、纯图片段落仅 img 段、多图/多段落顺序与预览计数、URL 归一化、H5 点击预览、weapp 平台 mock 文字可见与 `previewImage({urls,current})` 调用、旧正则文本丢失负例 | `frontend-mobile/src/utils/content.js`、`frontend-mobile/src/components/RichContent.jsx`、`frontend-mobile/scripts/page-smoke/rich-content-mixed-3819.test.jsx`、`frontend-mobile/scripts/page-smoke/rich-content-mixed-weapp-3819.test.jsx` | `bash scripts/verify-3819.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM；weapp 平台 mock 取 `platform/index.weapp`） | 渲染本 Issue 混合段落 / 纯图片段落 / 多图多段落；点击图片；weapp mock 点击图片；负例旧正则拆分同一混合段落 | 移动端 H5 + weapp（共享 `RichContent`/`content.js`；jsdom + weapp 平台 mock；真实 weapp 产物由 R3 探针覆盖） | 混合段落 DOM 含 `AAA` 与 `33光标测试 BBB`；图片 `src` 归一化为 `https://wx.example.test/uploads/media/...`；H5 点击出现 `z-index:9999` 覆盖层且 `preview-image` 当前图正确；纯图片段落仅一个 img 段；多图顺序 `a.webp`、`b.webp` 且第二张 `preview-counter`=`2 / 2`；weapp mock 点击调 `previewImage({urls:[...],current})`；旧正则负例检测到文本丢失；`R1_MIXED_TEXT_VISIBLE=1` `R1_MIXED_IMAGE_PREVIEW_H5=1` `R1_PURE_IMAGE_BLOCK_ONLY=1` `R1_MULTI_ORDER_PRESERVED=1` `R1_URL_NORMALIZED=1` `R1_WEAPP_TEXT_VISIBLE=1` `R1_WEAPP_PREVIEW_CALLED=1` `R1_LEGACY_REGEX_DROPS=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3819.sh r1` → `docs/evidence/3819/R1-rich-content-mixed-render.txt` |
| R2 改动源文件 ESLint（no-undef=0）+ 既有相关回归（会员手册独立页渲染 / H5 图片预览 / 列表富文本摘要）+ fresh H5 构建 | `frontend-mobile/src/utils/content.js`、`scripts/verify-3819.sh`、`frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx`、`frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx` | `bash scripts/verify-3819.sh r2`（Node 22 ESLint + 3 文件定向 vitest + 删除 `dist-h5` 后 fresh `npm run build:h5`） | fix commit 后干净工作树；依赖可用 | 移动端 H5（JS 构建与 jsdom 回归） | `R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | `bash scripts/verify-3819.sh r2` → `docs/evidence/3819/R2-lint-regression-build-h5.txt` |
| R3 fresh weapp 构建 + 产物 wxml 原生 HTML 交互/媒体标签探针（修复不引入 weapp 不可渲染控件） | `frontend-mobile/src/utils/content.js`、`frontend-mobile/src/components/RichContent.jsx`、`scripts/verify-3819.sh` | `bash scripts/verify-3819.sh r3`（删除 `dist-weapp` 后 fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针） | fix commit 后干净工作树；构建成功且 `dist-weapp/app.json` 存在 | weapp（Taro 构建产物） | `R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | `bash scripts/verify-3819.sh r3` → `docs/evidence/3819/R3-build-weapp-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` / `screen` / DOM；H5 真实预览覆盖层 + weapp 平台 mock（`index.weapp`）的文字可见与 `previewImage` 调用断言 |
| R2 | static | Node 22 ESLint（no-undef=0）+ 3 文件定向 vitest 回归 + fresh `build:h5` 退出码（UI 行为由 R1 render 承担，无新增 UI 静态声称） |
| R3 | static | fresh `build:weapp` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针（weapp 可达性/构建证据） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom React `render(<RichContent html={...} origin="https://wx.example.test" />)`：A) `<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>`；B) `<p><img src="/uploads/media/pure-3819.webp"></p>`；C) `<p>前文A</p><p>中段 <img src="https://cdn.example/a.webp"> 夹文</p><p><img src="https://cdn.example/b.webp"></p><p>尾文B</p>`；D) 测试内旧正则实现 `legacySplitRichTextImages` 对 A 的负例检测；E) weapp 平台 mock 下渲染 A 并点击图片 | `bash scripts/verify-3819.sh r1`（vitest `rich-content-mixed-3819.test.jsx` + `rich-content-mixed-weapp-3819.test.jsx`） | `docs/evidence/3819/R1-rich-content-mixed-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MIXED_TEXT_VISIBLE=1` `R1_MIXED_IMAGE_PREVIEW_H5=1` `R1_PURE_IMAGE_BLOCK_ONLY=1` `R1_MULTI_ORDER_PRESERVED=1` `R1_URL_NORMALIZED=1` `R1_WEAPP_TEXT_VISIBLE=1` `R1_WEAPP_PREVIEW_CALLED=1` `R1_LEGACY_REGEX_DROPS=1` `R1_VITEST_EXIT` 归零 | 混合段落仍用旧正则/只产 img 段 → DOM 缺 `AAA` 或 `33光标测试 BBB`（`R1_MIXED_TEXT_VISIBLE` 归零，旧实现下负例 `R1_LEGACY_REGEX_DROPS` 才能为 1，修复后必须同时为 1 且正例为 1）；纯图片段落产生多余 html 段或不可预览 → `R1_PURE_IMAGE_BLOCK_ONLY` 归零；多图顺序/计数错乱或丢文本 → `R1_MULTI_ORDER_PRESERVED` 归零；相对 URL 未归一化 → `R1_URL_NORMALIZED` 归零；H5 点击无预览 / 当前图错误 → `R1_MIXED_IMAGE_PREVIEW_H5` 归零；weapp mock 文本不可见或 `previewImage` 未以 `{urls,current}` 调用 → `R1_WEAPP_TEXT_VISIBLE` 归零/`R1_WEAPP_PREVIEW_CALLED` 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；改动 `src/utils/content.js`；3 个既有回归测试文件；清空 `dist-h5` 后 fresh `npm run build:h5` | `bash scripts/verify-3819.sh r2`（ESLint + 定向 vitest 3 文件 + fresh build:h5） | `docs/evidence/3819/R2-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | ESLint 非 0 或 `no-undef>0`；任一既有回归失败或回归文件数非 3；H5 构建失败或复用旧 dist；出现全量 `npm run smoke`/全量 Go 测试痕迹 → 对应 token 非期望值 |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；清空 `dist-weapp` 后 fresh `npm run build:weapp`；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3819.sh r3`（fresh build:weapp + 原生标签探针） | `docs/evidence/3819/R3-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | weapp 构建失败或复用旧 dist / 缺 app.json → `R3_BUILD_WEAPP_EXIT` 非 0 或探针计数非 0；wxml 命中 `<div|span|img|button|input|textarea|p|select|a>`（排除 base.wxml）→ `R3_WXML_NATIVE_TAGS` 非 0 |

### Assertions

- **R1**：`R1_MIXED_TEXT_VISIBLE=1`、`R1_MIXED_IMAGE_PREVIEW_H5=1`、`R1_PURE_IMAGE_BLOCK_ONLY=1`、`R1_MULTI_ORDER_PRESERVED=1`、`R1_URL_NORMALIZED=1`、`R1_WEAPP_TEXT_VISIBLE=1`、`R1_WEAPP_PREVIEW_CALLED=1`、`R1_LEGACY_REGEX_DROPS=1`、`R1_VITEST_EXIT=0`。用户面语义：同一 `<p>` 内文字+图片+文字渲染时前后文字（`AAA` / `33光标测试 BBB`）均可见且顺序正确；图片仍可点击预览，URL 归一化为绝对 URL；多图按原顺序预览计数正确。
- **R2**：`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_REGRESSION_TESTS=3`、`R2_REGRESSION_EXIT=0`、`R2_BUILD_H5_EXIT=0`。语义：改动源文件无 `no-undef`；会员手册独立页、H5 图片预览、富文本摘要既有回归保持通过；fresh H5 构建成功。
- **R3**：`R3_BUILD_WEAPP_EXIT=0`、`R3_WXML_NATIVE_TAGS=0`。语义：weapp fresh 构建成功且产物 wxml 无原生 HTML 交互/媒体标签（`base.wxml` 除外）。
- **provenance**：3 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3819` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R1 的真实 `render(`/`fireEvent` 渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3819/R1-rich-content-mixed-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3819/R2-lint-regression-build-h5.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3819/R3-build-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3819/pre-ready-3819.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3819.sh r1` | `docs/evidence/3819/R1-rich-content-mixed-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_MIXED_TEXT_VISIBLE=1` `R1_MIXED_IMAGE_PREVIEW_H5=1` `R1_PURE_IMAGE_BLOCK_ONLY=1` `R1_MULTI_ORDER_PRESERVED=1` `R1_URL_NORMALIZED=1` `R1_WEAPP_TEXT_VISIBLE=1` `R1_WEAPP_PREVIEW_CALLED=1` `R1_LEGACY_REGEX_DROPS=1` `R1_VITEST_EXIT` 归零 | 9 个 token 取断言列值 | 混合段落丢文字 → `R1_MIXED_TEXT_VISIBLE` 归零；纯图片段落多出空 html 段/不可预览 → `R1_PURE_IMAGE_BLOCK_ONLY` 归零；多图顺序或计数错乱 → `R1_MULTI_ORDER_PRESERVED` 归零；相对 URL 未归一化 → `R1_URL_NORMALIZED` 归零；H5 点击无预览/当前图错 → `R1_MIXED_IMAGE_PREVIEW_H5` 归零；weapp 文字不可见或 previewImage 未调用 → `R1_WEAPP_TEXT_VISIBLE` 归零/`R1_WEAPP_PREVIEW_CALLED` 归零；无法检出旧正则漏文本 → `R1_LEGACY_REGEX_DROPS` 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3819.sh r2` | `docs/evidence/3819/R2-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | 5 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 非 0；回归失败或回归文件数非 3；fresh H5 构建失败；跑全量 smoke/全量 Go 测试 → 对应 token 非期望值 | dev |
| R3 | `bash scripts/verify-3819.sh r3` | `docs/evidence/3819/R3-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | 2 个 token 取断言列值 | weapp 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签（排除 base.wxml）→ 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3819 正文：Owner 人工验收（Block A / A6 / #3780）复现「PC 保存 `<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>`，小程序会员规则与权益手册独立页只看到图片」；期望保留全部文字/顺序、纯图片/图片节点可点击预览、不丢任何非图片文本/标签、图片 URL 仍归一化、不引入 weapp 原生 HTML 交互/媒体标签、四类测试覆盖（纯图片段落、同段落文字+img+文字、多图/多段落混合、H5 与 weapp render 断言）。
  2. 实现真值（baseline `origin/develop` @ `0e2e160b8`）：`frontend-mobile/src/utils/content.js:10-50`（`normalizeContentUrls` / `injectResponsiveImageStyle` / `splitRichTextImages`）；`frontend-mobile/src/components/RichContent.jsx:1-50`；`frontend-mobile/src/platform/browser.js:245-300`（H5 previewImage 覆盖层）；`frontend-mobile/src/platform/index.weapp.js:149`（weapp previewImage 委托）。
  3. 核心文档/红线：`AGENTS.md:373-385`（富文本渲染必须走共享 `RichContent`，禁止裸 `<RichText>`，weapp 前端可达性/原生 HTML 标签红线）；`docs/spec/ui/ui.md:1966-1973`（会员规则与权益手册独立页经 `RichContent` 渲染、图片经 `normalizeContentUrls` 归一）；`docs/cases/h5-weapp-differences.md`（无新增差异，修复在共享 helper）。
  4. 测试基线：`frontend-mobile/vitest.config.js`（`scripts/page-smoke/**/*.test.jsx`、alias `@tarojs/components`→`taro-shim.js`、`@tarojs/taro`→`taro-stub.js`）；`frontend-mobile/scripts/page-smoke/setup.js`；`membership-handbook-3780.test.jsx`（既有纯文字段+纯图片段用例）；`h5-image-preview-fit-3793.test.jsx`（H5 预览覆盖层 fixture）；`tech-list-3227.test.jsx`（content helper 回归）。
- **差异核对（只读）**：F1–F6 为现状与期望差异；差异仅落在共享 helper + 新增渲染测试 + 证据 runner/产物；不改后端、API、数据库、路由、平台层或核心文档。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - 空/无 `<img` 输入：行为保持原样（空输入单 html 空内容；无图片单 html 原内容）。
  - `<img>` 无 `src` 或属性畸形：保留在 html 片段，不产出无 src 的 `img` 段、不丢文本。
  - `<p>` 内无文字只有图片：只产出 img 段（丢弃空 `<p></p>` 包装）；不得产生空白 `<RichText>` 噪声。
  - 多图同段落/多段落：文本与图片顺序严格保持；不得把不同段落文字合并或重排。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / 构建 / 全量 pre-ready，未创建 worktree。
  2. vitest jsdom 不渲染真实 Taro 小程序运行时；weapp 路径以既有模式 `vi.mock('../../src/platform', ... index.weapp)` + Taro stub 校验组件行为与 `Taro.previewImage` 调用参数，并以 R3 fresh `build:weapp` + wxml 探针补足产物层证据（无原生 HTML 交互/媒体标签）。真实真机观感/手势归 acceptance 人工确认（D5），不阻塞代码验收。
  3. Node 22 由 runner 探测（`nvm v22.*` 或 PATH node v22）；`frontend-mobile/node_modules` 在 worktree 缺省时复用主树（`ensure_frontend_deps`）；重命令经 `heavy-run.sh --scope host` 单条持锁。
  4. R1 使用真实 `render(`/`fireEvent`/`screen`/DOM；R2/R3 的构建/lint 证据不替代 R1 渲染证据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 修复层与段契约 | Architect | 仅修改共享 `frontend-mobile/src/utils/content.js::splitRichTextImages`：逐 `<img>` 拆段、同 `<p>` 内图片前闭合/图片后重开 `<p>` 保留文字、丢弃空 `<p></p>` 包装、保留其余 HTML/标签、`src` 原样传递；返回结构保持 `{type:'html',content}`/`{type:'img',src}`；`RichContent.jsx` 不改 | 已锁定；若实现需改 RichContent 或段结构 → 走 `plan_gap` 回 Architect |
| D2 文字/图片顺序权威 | Architect | 以原始 HTML 顺序为准：段数组顺序 = 文本片段与图片片段交错顺序；不合并、不重排、不丢文本；纯图片段落只产出 img 段 | 已锁定，R1 顺序/负例 token |
| D3 测试覆盖与 H5/weapp 双端证据 | Architect | 新增两个 page-smoke 测试文件：H5 真实 render + 预览覆盖层；weapp 平台 mock（`index.weapp`）+ `previewImage` spy；覆盖纯图片、混合段落、多图/多段落、负例旧正则；不翻转既有断言 | 已锁定，R1 断言 |
| D4 证据/runner 边界 | Architect | `scripts/verify-3819.sh` 严格 source `verify-lib.sh` + `verify_lib_finish 3819`；R1 定向运行两个新测试文件；R2 ESLint + 3 个既有定向回归 + fresh build:h5；R3 fresh build:weapp + wxml 探针；不跑全量 smoke / 全量 Go / 全量 pre-ready | 已锁定，R1–R3 合同行 |
| D5 真机观感与验收人工项 | Architect | jsdom/构建探针证明渲染 DOM 与产物可达性；真实微信小程序真机对混合段落文字/图片观感与点击预览在 acceptance 阶段人工确认（非代码未完成项） | 记录于 Out of Scope，不阻塞代码验收 |
| D6 selector 告警与标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG status:todo`/`size:M` 为流程/工作量标签；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`api-path-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D7 范围与文档边界 | Architect | 不改 `docs/spec/**`/`docs/cases/**`/核心文档（无 Core Update）、不改后端/API/DB/路由/平台层；不改 `RichContent.jsx` 调用链与 `previewImage` 签名；不新增原生 HTML/weapp 禁区样式类 | 已锁定，Out of Scope 登记 |
| D8 静态证据行豁免 | Architect | R2/R3 为 `evidence_type: static` 的 ESLint/既有定向回归/fresh H5-weapp 构建与 wxml 原生标签探针，不声称 UI 交互行为（UI 行为由 R1 真实 render 承担）；给予 Owner 豁免（UI static exemption） | 已锁定 |

## Out of Scope

- 不改 `frontend-mobile/src/components/RichContent.jsx`、`frontend-mobile/src/platform/browser.js`、`frontend-mobile/src/platform/index.weapp.js`（保持 origin 归一、style 注入、`previewImage({urls,current})` 签名与覆盖层结构不变）；不改其他页面/PC 富文本编辑器。
- 不改 `normalizeContentUrls`、`injectResponsiveImageStyle`、`htmlToPlainText`、`summarizePlainText` 的既有语义；不重构富文本为 HTML AST 解析器库或新增依赖。
- 不修改后端、API、数据库模型/migration、权限、路由；不修改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`README.md`、`AGENTS.md` 等核心文档（无冲突口径、无 Core Update）。
- 不新增用户可见中文文案/locale 分支；不新增 weapp 禁区样式类（`space-y-*`、变体/透明度/任意值类等）或原生 HTML 交互/媒体标签。
- 不在 `/work` 执行真机截图/人工视觉回执；真实微信小程序真机观感与手势归 acceptance 阶段人工确认（D5）。
- 不运行全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: M
- Basis: 1 个产品源文件（`frontend-mobile/src/utils/content.js::splitRichTextImages` 重写）+ 2 个新增 page-smoke 渲染测试文件（H5 + weapp mock）+ 1 个证据 runner（3 行合同/R1–R3 产物）+ 6 个证据/计划元数据文件；无后端/migration/新端点/外部依赖；重命令仅定向 vitest、ESLint、fresh H5/weapp build。
- Confidence: high（根因唯一且已只读核对；既有测试 harness、weapp 平台 mock 模式与 verify runner 模板均有先例）。

### Files（变更文件清单）

实现：

- `frontend-mobile/src/utils/content.js`
- `frontend-mobile/src/components/RichContent.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/rich-content-mixed-3819.test.jsx`
- `frontend-mobile/scripts/page-smoke/rich-content-mixed-weapp-3819.test.jsx`
- `frontend-mobile/scripts/page-smoke/membership-handbook-3780.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx`
- `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`
- `scripts/verify-3819.sh`

证据产物：

- `docs/evidence/3819/plan.md`
- `docs/evidence/3819/R1-rich-content-mixed-render.txt`
- `docs/evidence/3819/R2-lint-regression-build-h5.txt`
- `docs/evidence/3819/R3-build-weapp-probe.txt`
- `docs/evidence/3819/evidence.json`
- `docs/evidence/3819/pre-ready-3819.json`

*Model: DeepSeek V4.1 Flash 1214*

