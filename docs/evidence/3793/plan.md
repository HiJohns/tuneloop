## Accepted Plan (Rev 1)

Issue: #3793 — [Follow-up of #3762] [Enhancement][H5] 图片预览按视口等比缩放（宽图 max-width / 高图 max-height）
Checks-Index: v1
Tags: enhancement, code:js, ui, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement" --files "frontend-mobile/src/platform/browser.js,frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx,frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx,frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx,scripts/verify-3793.sh,docs/evidence/3793/plan.md,docs/evidence/3793/R1-image-preview-fit.txt,docs/evidence/3793/R2-regression-build.txt,docs/evidence/3793/evidence.json,docs/evidence/3793/pre-ready-3793.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`（`enhancement` 是 Issue 标签而非 checks 模块名，登记于 Decision Lock D5）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行（`frontend-ui-interaction-check` / `render-smoke-check`：R1 以 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react` 覆盖 H5 预览层的可见 DOM 契约、宽图/高图约束、多图切换与关闭控件；`core-doc-check` / `core-update-audit`：已只读核对 `docs/spec/ui/ui.md:1402` 仅要求照片点击 `previewImage`，无冲突口径，本单无 Core Update；`frontend-diag`：无白屏/运行时错误诉求，直接以源码根因定位；`i18n-scan`：不新增文案/locale；`presentation-contract`：无 section/locale/export 体系变更；`contract-check`：本单不改 API/数据流，无 Contract A/B/C 变更，仅核对 `previewImage({urls,current})` 调用签名兼容既有调用方）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go build/test`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md:1402` 通用要求「照片经 photoSrc 补 origin + 点击 previewImage」，与按视口等比缩放一致；本单不改核心文档）。

## 现状核对（只读，baseline `origin/develop` @ `75a0761a5bcdf8df385cb95401767a2c3f74d062`）

| # | 事实 | 位置（origin/develop，可复现） | 说明 |
|---|------|--------------------------------|------|
| F1 | H5 `previewImage` 覆盖层为 `position:fixed;inset:0;z-index:9999;background:#000;overflow:auto`，`img` 样式写死 `display:block;max-width:none;max-height:none`，且 `img.onload` 把 `width/height` 设为 `naturalWidth/naturalHeight + 'px'`；`show()` 仅重置 `width/height` 为 `auto` 再切 `src` | `frontend-mobile/src/platform/browser.js:245-300` | 宽图/高图按原图尺寸铺开 → 溢出视口或需滚动；根因即 `max-width:none;max-height:none` + `onload` 强制自然像素大小 |
| F2 | weapp `previewImage` 直接委托 `Taro.previewImage` 原生能力；本单不改 weapp | `frontend-mobile/src/platform/index.weapp.js:149` | 仅修 H5 实现，weapp 行为保持 |
| F3 | `previewImage` 调用签名 `{ urls, current }` 被多处页面/组件复用（`StaffInstrumentDetail.jsx:360`、`Detail.jsx`、`OrderDetail.jsx`、`InstrumentLossDetail.jsx`、`Mall.jsx`、`RichContent.jsx`、`RepairRecordPanel.jsx` 等）；本单保持签名、覆盖层 `z-index:9999`、关闭按钮 `✕`、多图 `preview-prev`/`preview-next`/`preview-counter` 及 `data-testid="preview-image"` 不变 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:360`；`rg -n "previewImage\\(" frontend-mobile/src` | 改样式/尺寸适配不改 API 与控件结构，避免破坏既有调用方与 #3762 媒体预览测试 |
| F4 | 既有 H5 预览断言依赖：`instrument-loss-2615.test.jsx` 按 `d.style.zIndex === '9999'` 查找 overlay 并取其中 `img` 的 `src`；`staff-instrument-media-preview-3762.test.jsx` 断言 `preview-image`/`preview-counter`/`preview-next`/`preview-prev`/关闭按钮 `✕` 及 `1 / 2`→`2 / 2` 切换 | `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx:26-28,83`；`frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx:74-80,162-210` | 新实现必须保留 overlay `z-index:9999`、`img` 子节点、导航按钮与计数文本 |
| F5 | 测试基线：vitest jsdom + `@testing-library/react`，可真实 `render(` 一个触发 `previewImage` 的按钮组件并用 `fireEvent.click` 打开预览；jsdom 不计算布局，但可断言内联 CSS 契约（容器 flex 居中、`img` `max-width:100vw`/`max-height:100vh`/`width:auto`/`height:auto`）并通过 `defineProperty(naturalWidth/naturalHeight)` + `dispatchEvent(load)` 证明 `onload` 不再写入自然像素尺寸 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/setup.js` | R1 用真实 DOM 交互 + 样式契约 + 负例（`load` 后仍为 auto、非 `4000px`）证明修复；真机像素观感归 acceptance 人工确认（D6） |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/platform/browser.js`：H5 `previewImage` 按视口等比适配并居中

1. **覆盖层容器（保持既有断言兼容）**：
   - 容器样式改为 `position:fixed;inset:0;z-index:9999;background:#000;display:flex;align-items:center;justify-content:center;overflow:hidden`（保留 `z-index:9999` 与全屏 fixed；去掉 `overflow:auto;-webkit-overflow-scrolling:touch`，适配后不再需要滚动查看整图）。
   - 可维护性：可用 `data-testid="preview-overlay"` 便于新测试定位（不破坏按 `style.zIndex` 查找的既有断言）。
2. **图片视口适配（CSS 约束，等比缩放）**：
   - `img` 内联样式固定为：`display:block;max-width:100vw;max-height:100vh;width:auto;height:auto;object-fit:contain`（`width/height:auto` + `max-width/max-height` 由替换元素约束算法保持宽高比：宽图受 `100vw` 约束、高图受 `100vh` 约束，均不会超出视口）。
   - **删除 `img.onload` 对 `naturalWidth/naturalHeight` 的赋值**（不再设置 `width=n*px` / `height=n*px`），也不在 `show()` 中重置 px 尺寸；`show(nextIdx)` 仅更新 `idx`、`img.src = list[idx]` 以及 `counter` 文本，切换后同一 `img` 的视口适配 CSS 持续生效，每张图都重新适配。
   - 不强制 `naturalWidth/naturalHeight`，不写死 px 宽高；保持 `img.setAttribute('data-testid', 'preview-image')`。
3. **控件保持不变**：
   - 关闭按钮 `✕`（`z-index:10000`，点击移除容器）、多图时 `preview-prev`（`‹`）/`preview-next`（`›`）/`preview-counter`（`${idx+1} / ${len}`）文案、位置、循环切换逻辑与 `list.length > 1` 条件保持原样；单图不渲染导航与计数。
   - 函数签名 `previewImage({ urls = [], current = '' })`、`list` 归一化与起始索引逻辑保持不变；weapp `index.weapp.js` 不改。

### D2 新增测试 `frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx`

- vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent.click` + DOM 查询（`screen`/`document.body`）；`emit` 双写 stdout 与 `VERIFY_TOKEN_FILE`；`afterEach` 清理 `cleanup()` 与挂在 `body` 的预览 overlay。
- 测试组件：`<button data-testid="open-wide">`（打开 `/uploads/media/wide.jpg` 单图）、`<button data-testid="open-tall">`（打开 `/uploads/media/tall.jpg` 单图）、`<button data-testid="open-multi">`（`urls: [wide, tall]`，current=wide）。
- 断言（describe `#3793 PREVIEW FIT`）：
  1. 点击 `open-wide` → body 出现 `z-index:9999` 覆盖层，`position:fixed`、`display:flex`、`alignItems:center`、`justifyContent:center`；`preview-image` 的 `maxWidth === '100vw'`、`maxHeight === '100vh'`、`width === 'auto'`、`height === 'auto'`；`img.getAttribute('src')` 为 wide URL。
  2. 对 `preview-image` 以 `Object.defineProperty` 设 `naturalWidth=4000`、`naturalHeight=1000` 并 `dispatchEvent(new Event('load'))` → 仍 `width === 'auto'`、`height === 'auto'`（负例：旧实现会变成 `4000px`/`1000px`）；样式仍含 `max-width:100vw`/`max-height:100vh`。
  3. 点击关闭按钮（文本 `✕`）→ 覆盖层从 body 移除；再点击 `open-tall` → 设 `naturalWidth=800`、`naturalHeight=4000`、触发 `load` → 仍 `width === 'auto'`、`height === 'auto'` 且 `maxHeight === '100vh'`/`maxWidth === '100vw'`。
  4. 点击 `open-multi` → `preview-counter` 为 `1 / 2`；点击 `preview-next` → `preview-image` 的 `src` 切到 tall URL、计数 `2 / 2`、适配样式仍为 `maxWidth:'100vw'`/`maxHeight:'100vh'`/`width:'auto'`/`height:'auto'`；点击 `preview-prev` 回到 wide 且计数 `1 / 2`；关闭按钮仍存在并移除覆盖层。
- 采集 token：`R1_CENTERED_FLEX=1`、`R1_WIDE_MAX_WIDTH=1`、`R1_TALL_MAX_HEIGHT=1`、`R1_NO_NATURAL_PX=1`、`R1_MULTI_REFIT=1`、`R1_CONTROLS_PRESERVED=1`；runner 追加 `R1_VITEST_EXIT=0`。

### D3 证据 runner `scripts/verify-3793.sh`

- 结构沿用 `scripts/verify-3762.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3793`；末行 `verify_lib_finish 3793`；支持 `r1` / `r2` / `all`；重命令经 `heavy-run.sh --scope host`；Node 22 探测；`ensure_frontend_deps` 在 worktree 复用主树 `node_modules`；产物只写 `docs/evidence/3793/R*.txt`；不跑全量 `npm run smoke` / 全量构建）。
- `r1` → `docs/evidence/3793/R1-image-preview-fit.txt`：vitest 过滤 `h5-image-preview-fit-3793.test.jsx -t "#3793 PREVIEW FIT"`，采集并校验 R1 token（6 个 + `R1_VITEST_EXIT=0`）。
- `r2` → `docs/evidence/3793/R2-regression-build.txt`：Node 22 ESLint `src/platform/browser.js`（`no-undef=0`）+ 定向 vitest 3 文件（新 3793 测试 + `staff-instrument-media-preview-3762.test.jsx` + `instrument-loss-2615.test.jsx`）+ 删除 `dist-h5` 后 fresh `npm run build:h5` + 静态检查 `browser.js` 的 `previewImage` 段：不再赋值 `naturalWidth/naturalHeight` 且含 `max-width:100vw` 与 `max-height:100vh`（`R2_STATIC_NO_NATURAL=1`）。
- `/work` 在 fix commit 后的干净树运行 `bash scripts/verify-3793.sh all` 生成 R1–R2 产物、`docs/evidence/3793/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3793/pre-ready-3793.json`。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 预览覆盖层按视口等比适配：flex 居中、`img` `max-width:100vw`/`max-height:100vh`/`width:auto`/`height:auto`、宽图/高图 load 不写自然像素、多图 next/prev 重新适配、关闭/切换/计数器可用 | `frontend-mobile/src/platform/browser.js`、`frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx` | `bash scripts/verify-3793.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` 查询 + DOM） | 点击打开宽图/高图；`naturalWidth/naturalHeight` 4000×1000 与 800×4000 触发 `load`；多图 `1 / 2`→next→`2 / 2`→prev→`1 / 2`；点击关闭 | H5 移动端（`platform/browser.js`；weapp 原生 `Taro.previewImage` 不变） | 覆盖层 fixed/flex 居中且 `z-index:9999`；`img` 具有 `max-width:100vw`、`max-height:100vh`、`width:auto`、`height:auto`、`object-fit:contain`；load 后不出现 px 宽高（负例：旧自然尺寸）；多图切换后 `src`/计数更新且适配样式保持；`preview-prev`/`preview-next`/`preview-counter`/关闭 `✕` 均存在且关闭移除覆盖层 | `bash scripts/verify-3793.sh r1` → `docs/evidence/3793/R1-image-preview-fit.txt` |
| R2 ESLint + 定向既有回归 + fresh H5 构建 + 静态去自然尺寸/视口约束断言 | `frontend-mobile/src/platform/browser.js`、`scripts/verify-3793.sh`、`frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx`、`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` | `bash scripts/verify-3793.sh r2`（Node 22 ESLint + 3 文件定向 vitest + fresh `npm run build:h5` + 静态断言） | fix commit 后干净工作树；Node 22；移动依赖可用 | H5 构建产物与 jsdom 回归 | `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_REGRESSION_TESTS=3`、`R2_REGRESSION_EXIT=0`、`R2_H5_BUILD_EXIT=0`、`R2_STATIC_NO_NATURAL=1` | `bash scripts/verify-3793.sh r2` → `docs/evidence/3793/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + DOM：覆盖层居中样式、宽图/高图视口约束、load 不写自然尺寸（负例）、多图切换与控件保留 |
| R2 | static | Node 22 ESLint + 3 文件定向回归 + fresh `build:h5` 退出码 + `previewImage` 静态结构断言（Owner 豁免 / UI static exemption，见 Decision Lock D4） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + React 测试壳渲染 3 个按钮（宽图/高图/多图）；`previewImage` 挂到 `document.body` 的 `z-index:9999` overlay；`naturalWidth/naturalHeight` 以 `Object.defineProperty` 注入 4000×1000（wide）与 800×4000（tall）并 `dispatchEvent(new Event('load'))`；多图 `urls=[wide,tall]` current=wide | `bash scripts/verify-3793.sh r1`（vitest `h5-image-preview-fit-3793.test.jsx -t "#3793 PREVIEW FIT"`） | `docs/evidence/3793/R1-image-preview-fit.txt` | exit 0；首行 provenance；`R1_CENTERED_FLEX=1`、`R1_WIDE_MAX_WIDTH=1`、`R1_TALL_MAX_HEIGHT=1`、`R1_NO_NATURAL_PX=1`、`R1_MULTI_REFIT=1`、`R1_CONTROLS_PRESERVED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 覆盖层非 flex 居中或丢 `z-index:9999`；`img` 缺 `max-width:100vw`/`max-height:100vh` 或仍 `max-width:none`；load 后 `width/height` 被写成自然像素（如 `4000px`）；多图 next 后 `src`/计数不更新或适配样式丢失；preview-prev/preview-next/preview-counter/关闭按钮缺失；任一 vitest 失败则 `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 `src/platform/browser.js`；定向 vitest 3 文件；清空 `dist-h5` 后 fresh `npm run build:h5`；静态检查 `previewImage` 块 | `bash scripts/verify-3793.sh r2` | `docs/evidence/3793/R2-regression-build.txt` | exit 0；首行 provenance；`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_REGRESSION_TESTS=3`、`R2_REGRESSION_EXIT=0`、`R2_H5_BUILD_EXIT=0`、`R2_STATIC_NO_NATURAL=1`；末行 `RESULT: PASS` | ESLint 非 0 或 `no-undef>0`；既有媒体预览/丢失记录回归失败或测试文件数非 3；H5 构建失败或复用旧 dist；`browser.js` 仍存在 `naturalWidth/naturalHeight` 赋值或缺 `max-width:100vw`/`max-height:100vh` → 对应 token 非期望值 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3793`，dirty 只统计 tracked 产品文件，排除 `docs/evidence/3793` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3793` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行，每个合同 token 恰出现一次且值等于期望值；R1 7 个 token、R2 6 个。
- **derived values**：R1 多图计数文本由 `preview-counter` 的 `textContent` 直接断言（`1 / 2` 与 `2 / 2`）；R2 `R2_REGRESSION_TESTS` 由 runner 显式传入的 3 个测试文件计数得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R1 必须真实 `render(` + `fireEvent`，不得用 build 通过/源码 grep 替代；R2 不得复用旧 `dist-h5`；R1 不得只测静态源码。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3793/R1-image-preview-fit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3793/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3793/pre-ready-3793.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3793.sh r1` | `docs/evidence/3793/R1-image-preview-fit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CENTERED_FLEX=1` `R1_WIDE_MAX_WIDTH=1` `R1_TALL_MAX_HEIGHT=1` `R1_NO_NATURAL_PX=1` `R1_MULTI_REFIT=1` `R1_CONTROLS_PRESERVED=1` `R1_VITEST_EXIT=0` | 7 个 token 取断言列值 | 覆盖层非 flex 居中或丢 `z-index:9999`、`img` 缺 `100vw/100vh` 上限或仍 `max-width:none`、load 后写入 natural px 宽高、多图切换不更新或丢适配样式、关闭/切换/计数控件缺失 → 对应 token 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3793.sh r2` | `docs/evidence/3793/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_H5_BUILD_EXIT=0` `R2_STATIC_NO_NATURAL=1` | 6 个 token 取断言列值 | ESLint/回归/构建非 0、`no-undef` 非 0、回归文件数非 3、`browser.js` 仍赋值 naturalWidth/naturalHeight 或缺 `max-width:100vw`/`max-height:100vh` → 对应 token 非期望值；跑全量 smoke（超范围）→ 违反 Out of Scope | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3793 正文（#3762 第 5 步 Owner 验收反馈） | 已读：宽图溢出屏幕、高图超屏需滚动；要求按视口等比缩放并居中（宽图 max-width / 高图 max-height），关闭/上一张/下一张/计数器不变；验收建议宽图/高图各一张、多图切换重新适配、控件可用 |
| 页面/平台源码 | `frontend-mobile/src/platform/browser.js:245-300`（`previewImage`）；`frontend-mobile/src/platform/index.weapp.js:149`（weapp 委托） | 已核对：H5 现状按 `naturalWidth/naturalHeight` 铺开且 `max-width:none;max-height:none`；weapp 不动；`previewImage` 调用签名 `{urls,current}` 保持 |
| 调用方与既有断言 | `rg -n "previewImage\\(" frontend-mobile/src`；`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx:26-28,83`；`frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx:74-80,162-210` | 已核对：只需保留 `z-index:9999` 覆盖层 + `img` + `preview-image`/`preview-prev`/`preview-next`/`preview-counter`/`✕` 结构即可兼容既有调用与回归测试 |
| 核心文档一致性 | `docs/spec/ui/ui.md:1402` | 通用要求「照片经 photoSrc 补 origin + 点击 previewImage」；无冲突，无 Core Update |
| API/后端/数据流 | 本单只改 H5 平台预览样式与测试/证据脚本 | 无 API 调用、无后端/DB/迁移/响应结构变更；api-path-check 与 contract-check 无适用变更（Contract C 签名 `{urls,current}` 保持） |
| 既有测试基线 | vitest jsdom + `@testing-library/react`；`setup.js`；`mock-platform.js` | 新测试用真实 `render(` + `fireEvent.click` + DOM；不依赖网络；`afterEach` 清理挂在 body 的 overlay 防串测 |
| Tool Preflight / 盲区 | vitest jsdom、ESLint、`npm run build:h5` | 盲区：jsdom 不做真实布局/像素渲染，无法直接量测像素缩放；R1 以确定性 CSS 契约（`max-width:100vw`/`max-height:100vh`/`width:auto`/`height:auto`/`object-fit:contain`/flex 居中）+ 负例（`load` 后无自然 px 宽高）证明实现语义；真机观感归 acceptance 人工（D6）；构建通过只作 R2 编译保障，不替代 R1 渲染证据 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 analyze 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 视口适配方案 | Architect | H5 `previewImage` 覆盖层改为 fixed + flex 居中（保留 `z-index:9999`）；`img` 统一 `max-width:100vw;max-height:100vh;width:auto;height:auto;object-fit:contain`；删除 `onload` 自然像素赋值；宽图受 `100vw`、高图受 `100vh` 约束且保持宽高比；多图切换后同一 img 的适配样式持续生效 | 已锁定，R1 断言 token |
| D2 控件兼容契约 | Architect | 签名 `previewImage({urls,current})`、覆盖层 `z-index:9999`、`data-testid="preview-image"`、`preview-prev`/`preview-next`/`preview-counter`、关闭按钮 `✕` 与循环切换行为保持；weapp `platform/index.weapp.js` 不改 | 已锁定，R1/R2 断言与回归测试覆盖 |
| D3 核心文档与范围 | Architect | `docs/spec/ui/ui.md:1402` 无冲突口径；本单无 Core Update，不改核心文档/`docs/spec/**`/`docs/cases/**`/后端/DB；若实现中发现核心文档冲突走 `root_cause: plan_gap` 回 Architect | 已锁定，Out of Scope 登记 |
| D4 静态行豁免 | Architect | R2 为 `evidence_type: static` 的 ESLint/回归/构建退出码与静态结构断言（无 UI 行为声称；UI 行为由 R1 真实 render 承担），给予 Owner 豁免 / UI static exemption | 已锁定 |
| D5 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement` 为 Issue 标签不在 checks index，登记不阻塞；`WARN:CHECK_CAP dropped=...` 模块未选中不打开，已在 selector 说明内联最小步骤；`contract-check` 已选中并核对签名兼容 | 已登记，不静默忽略 |
| D6 真机观感 | Architect | jsdom 不计算真实布局；R1 证明视口约束 CSS 契约与无自然尺寸回归，真实手机视口像素观感/手势在 acceptance 阶段人工确认（非代码未完成项） | 记录于 Out of Scope，不阻塞代码验收 |

## Out of Scope

- 不改 weapp `frontend-mobile/src/platform/index.weapp.js`（仍委托 `Taro.previewImage`），不改 weapp 薄壳/路由/config 标题；不引入原生 HTML 控件或 weapp 样式禁区类。
- 不改后端、API、数据库模型/migration、权限与响应结构；不改 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/spec/features.md` / `docs/spec/permissions.md` / `docs/cases/**` / `docs/topics/h5-weapp-preview` 等核心文档（无冲突口径、无 Core Update）。
- 不改 PC 端页面、其他移动端页面的预览调用入口与交互逻辑（仅改共享 `platform/browser.js` 的 H5 `previewImage` 样式并保持签名兼容）；不重构为图片查看器组件或新增手势缩放/旋转。
- 不做 i18n 新文案/新 locale 分支；不新增设计系统或独立样式文件；不改 `previewImage` 的图片列表归一化/循环语义。
- 不在 `/work` 执行真机截图/人工视觉回执；真实手机视口观感在 acceptance 阶段人工确认（D6）。
- 不运行全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: S
- Basis: 1 个产品源文件（`frontend-mobile/src/platform/browser.js` 约 20 行样式/onload 调整）+ 1 个新增 page-smoke 渲染测试 + 1 个证据 runner + 2 行证据产物/持久 gate；无后端/migration/新端点/外部依赖；按 rubric 计 S（单文件局部样式修复 + 定向回归）
- Confidence: high（根因明确：`max-width:none;max-height:none` 与 `onload` 写自然像素；测试 harness 与既有预览测试有先例；仅真机像素观感归 acceptance 人工）

### Files（变更文件清单）

实现：

- `frontend-mobile/src/platform/browser.js`

测试：

- `frontend-mobile/scripts/page-smoke/h5-image-preview-fit-3793.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-media-preview-3762.test.jsx`
- `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`
- `scripts/verify-3793.sh`

证据产物：

- `docs/evidence/3793/plan.md`
- `docs/evidence/3793/R1-image-preview-fit.txt`
- `docs/evidence/3793/R2-regression-build.txt`
- `docs/evidence/3793/evidence.json`
- `docs/evidence/3793/pre-ready-3793.json`

*Model: DeepSeek V4.1 Flash 1214*

