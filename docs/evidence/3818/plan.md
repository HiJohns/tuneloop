## Accepted Plan (Rev 1)

Issue: #3818 — [Bug][PC] 会员手册富文本上传中遮罩未覆盖最后一行，上传期间仍可输入文字
Checks-Index: v1
Tags: bug, frontend-pc, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:S" --files "frontend-pc/src/components/RichTextEditor.jsx,frontend-pc/src/utils/richTextEditor.js,frontend-pc/src/index.css,frontend-pc/tests/richTextEditorOverlay-3818.test.mjs,scripts/verify-3818-ui.mjs,scripts/verify-3818.sh,docs/evidence/3818/plan.md,docs/evidence/3818/R1-richtext-overlay-unit.txt,docs/evidence/3818/R2-richtext-overlay-dom.txt,docs/evidence/3818/R3-pc-build.txt,docs/evidence/3818/evidence.json,docs/evidence/3818/pre-ready-3818.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG size:S`（工作量标签，不是 checks 模块，登记于 Decision Lock D5，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：本单不新增/修改 API 端点、请求体或数据库模型，`api-path-check` 仅做既有调用链核对（无 endpoint 改动）；`frontend-ui-interaction-check` / `render-smoke-check` / `ux-walkthrough` 由 R2 真实 Chromium DOM 覆盖（本组件无页面/路由/角色矩阵变化）；`core-doc-check` / `core-update-audit` 已在下方「核心文档一致性」内联核对（无规格变更）；其余 dropped 模块与本单无关。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `rg` / `grep` / `sed` / `nl` / `cat` / selector / `plan-lint.sh`；未运行 `node` / `npm` / `eslint` / `vite build` / `go build` / `go test`、全量 pre-ready，未创建 worktree；行级执行与真实 DOM 证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性**：`docs/spec/ui/ui.md` §3.34（#3780 行）已要求 `RichTextEditor` 上传期间覆盖层覆盖工具栏与编辑区、handler 阻断重复触发；本单修复的是**实现偏离既有规格**（实际遮罩漏最后一行且仍可输入），不改变规格语义 → **无 `[Core Update Required]`**，不改核心文档。`README.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md` 与本任务无冲突，均不改。

## 0. 现状核对（只读，baseline `origin/develop`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | ReactQuill 外层 `.quill` 接收 `style={{ marginBottom: 12, height, ...style }}`；Quill 实例化在内部编辑区 div 上，toolbar 通过 `quill.container.parentNode.insertBefore(container, quill.container)` 插入到外层 `.quill` 内、`.ql-container` 之前。`quill.snow.css` 的 `.ql-container { height: 100% }` 使其高度等于 `.quill` 的固定 `height`，叠加 toolbar 高度（约 42px）后内容实际总高 = `height + toolbar`，超出固定高度的 `.quill` 与 `position: relative` 外层容器 | `frontend-pc/src/components/RichTextEditor.jsx:38-48`；`frontend-pc/node_modules/react-quill/lib/index.js:223,354`；`frontend-pc/node_modules/quill/modules/toolbar.js:16`；`frontend-pc/node_modules/quill/dist/quill.snow.css:7-13` | 缺陷 1 根因：布局溢出，外层容器高度不含溢出区域 |
| F2 | 覆盖层 `data-testid="rich-text-upload-overlay"` 使用 `position:absolute; inset:0`，只按外层容器（固定 `height`）覆盖；编辑器底部约 toolbar 高度区域位于覆盖层之外，可继续点击/聚焦/输入 | `frontend-pc/src/components/RichTextEditor.jsx:49-68` | 缺陷 2 根因：遮罩范围取外层容器而非实际渲染的编辑区并集 |
| F3 | 上传中仅渲染覆盖层阻断 pointer events，未禁用 Quill 的可编辑状态（`.ql-editor` 仍 `contenteditable=true`）也未在捕获阶段拦截键盘/输入事件；编辑器已聚焦时可继续键入/粘贴修改内容 | `frontend-pc/src/components/RichTextEditor.jsx:14-17,49-68`；`frontend-pc/src/utils/richTextEditor.js:58-88`；`frontend-pc/node_modules/quill/blots/scroll.js:70-72`；`frontend-pc/node_modules/quill/core/quill.js:136-138` | 缺陷 3 根因：上传态只做视觉/指针遮挡，未做编辑能力禁用 |
| F4 | #3780 既有语义：工具栏点击同步捕获选区并在上传成功后按 `savedRange` 插入图片、上传中状态回调 `onUploadStateChange(true/false)`、`uploading` 闭包守卫重复触发、失败显式提示「图片上传失败」并在 `finally` 复位；#3733 纯函数/单一实现约束由既有测试锁定 | `frontend-pc/src/utils/richTextEditor.js:14-103`；`frontend-pc/tests/richTextEditor-3780.test.mjs`；`frontend-pc/tests/richTextEditor-3733.test.mjs`；`frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs` | 必须保留，不得回归 |
| F5 | 共享组件唯一消费方：`MembershipHandbookPage.jsx`（`height={420}`）与 `ContentEdit.jsx`（`height={300}`）；PC 简化编辑器 `StaffManagement.jsx` / `TechnicianProfiles.jsx` 仅使用 ReactQuill 无上传遮罩（Out of Scope） | `frontend-pc/src/pages/System/MembershipHandbookPage.jsx:58-63`；`frontend-pc/src/pages/admin/ContentEdit.jsx:72-77`；`frontend-pc/src/pages/StaffManagement.jsx:4`；`frontend-pc/src/pages/System/TechnicianProfiles.jsx:4` | 修复落共享组件层，两处消费方同时受益 |
| F6 | 既有全局样式仅给 `.ql-editor` 设 `min-height: 140px`，无 `.quill` / `.ql-container` 高度修正规则；PC 无 jsdom/vitest，真实 DOM 证据沿用 `scripts/verify-3780-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式（Chromium 缺失 exit 2，不得 SKIP） | `frontend-pc/src/index.css:65-68`；`scripts/verify-3780-ui.mjs:1-360` | 需补 scoped CSS 规则；UI 证据走 Chromium 真实 DOM |
| F7 | 既有 API 调用链：`api.uploadFile('/upload', formData)` 与 `PUT` 保存由页面既有调用完成；本单不新增/修改端点、请求体、响应结构、模型或迁移 | `frontend-pc/src/components/RichTextEditor.jsx:28-31`；`frontend-pc/src/services/api.js`；`frontend-pc/src/pages/System/MembershipHandbookPage.jsx:24-31` | 无 API/DB 契约变更 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 1. 上传期间遮罩覆盖整个可见编辑器（包括最后一行及所有可输入区域） | D1 修正布局高度链（`.quill` 自适应、`.ql-container` 承接 `height` CSS 变量）消除工具栏叠加 `height:100%` 的溢出；D2 覆盖层改为按实际渲染矩形并集（container + toolbar + `.ql-editor`）计算并响应 resize/ResizeObserver，确保 bounding box 覆盖 `.ql-editor` 底边与最后一行；R1 单测 + R2 Chromium DOM 断言覆盖 `editor`/`toolbar`/最后一行 rect，负例证明容器-only 旧矩形会漏底部 |
| 2. 上传期间键盘/鼠标无法输入或修改内容 | D3 上传态禁用 Quill 编辑（`quill.enable(false)`，`.ql-editor` contenteditable=false）并 blur 活跃焦点，同时外层容器捕获阶段拦截 `keydown` / `keypress` / `beforeinput` / `paste` / `drop` / `mousedown`；覆盖层 `pointerEvents:auto` 覆盖全部可见区域；R2 DOM 断言上传期间 `contenteditable=false`、键盘事件被 `defaultPrevented`、输入尝试后内容不变、最后一行坐标 `elementFromPoint` 命中覆盖层 |
| 3. 上传结束/失败后恢复 | D3 使用 `useEffect` 管理上传态生命周期：true 时记录并禁用、false/卸载时恢复 `quill.enable(true)`；保留下层 `createImageHandler` 的 `finally` 复位语义；R2 分别验证上传成功与失败后覆盖层消失、`contenteditable` 恢复、失败不插入图片；R1/R2 回归重复点击阻断与光标位置插入 |
| 4. 覆盖层高度/范围以实际渲染容器计算，避免固定 height + 内部 height:100% 溢出 | D1 + D2：CSS 变量把 `height` 作用到 `.ql-container`（校验 `.rich-text-editor .quill { height: auto !important }`），toolbar 在 `.quill` 流内占位；同时 `computeOverlayBounds` 合并 container/toolbar/editor rect，覆盖层使用 top/left/width/height 像素定位并 fallback `inset:0`；R1 验证并集与空输入回退、`legacy container-only` 负例判红；R2 断言 wrapper 底边不小于 editor 底边 |
| 5. 保留 #3780 语义与既有编辑场景 | 不修改 `createImageHandler` 的选区捕获、光标插入、上传状态/失败复位、重复触发守卫逻辑（仅在 `richTextEditor.js` 新纯函数导出）；`modules` 仍 `useMemo([])` 稳定引用（#1927）；R1 运行 #3780/#3733 全部既有单测，R2 验证光标中部插入与重复点击阻断 |

## 变更设计（实现前锁定）

### D1 布局高度链修正（消除 `.ql-container` 溢出）

- `frontend-pc/src/components/RichTextEditor.jsx`：
  - 外层 `<div>` 改为携带 `ref={containerRef}`、`className="rich-text-editor"` 与内联 `style={{ position: 'relative', marginBottom: 12, '--rich-text-editor-height': `${height}px` }}`；`marginBottom` 从 ReactQuill 的 `style` 移到外层容器（视觉间距不变）。
  - `<ReactQuill ... style={style} ... />` 不再传 `height`（避免校验 inline 固定高度）；保留原有 `defaultValue` / `onChange` / `placeholder` / `className` / `modules` / `theme` / `ref` 语义及 `modules` 的 `useMemo(..., [])` 稳定引用（#1927）。
  - `useImperativeHandle` 保持返回 `getEditor`。
- `frontend-pc/src/index.css` 追加 scoped 规则（仅作用于共享组件实例，不影响简化编辑器）：
  - `.rich-text-editor .quill { height: auto !important; }`
  - `.rich-text-editor .ql-container { height: var(--rich-text-editor-height, 300px); }`
  - 说明：`.ql-container` 由原有 `.ql-container { height: 100% }` 改为显式承接 `height`，toolbar 在 `.quill` 内自然占位，容器总高 = toolbar + `.ql-container`，外层 wrapper 高度覆盖全部可见编辑器，不再有 42px 溢出；`.ql-editor { height: 100% }` 继续填满 `.ql-container`。
- 预期：`RichTextEditor` 外层容器 bottom >= `.ql-editor` bottom，覆盖层 `inset:0` 与测量矩形均覆盖工具栏 + 全部编辑区（含最后一行）。

### D2 覆盖层实际渲染范围计算（纯函数 + 测量）

- `frontend-pc/src/utils/richTextEditor.js` 新增并导出纯函数 `computeOverlayBounds(containerRect, editorRect, toolbarRect = null)`：
  - 任一必需矩形缺失（无 `containerRect` 或 `editorRect`）返回 `null`；
  - 将 container / editor / 可选 toolbar 的 `top` / `left` / `right` / `bottom`（缺 `right`/`bottom` 时按 `width`/`height` 推导）取并集；
  - 返回相对 `containerRect` 的 `{ top, left, width, height }`（允许负 `top`/`left` 以覆盖容器上方/左侧的 toolbar 或溢出部分）；不修改入参。
  - 保留既有导出（`RICH_TEXT_TOOLBAR_CONTAINER` / `captureSelection` / `insertImageAtCursor` / `createImageHandler` / `createRichTextModules`）不变。
- `frontend-pc/src/components/RichTextEditor.jsx`：
  - `containerRef = useRef(null)`；`overlayBounds` local state；
  - 当 `uploading` 为 true 时，`useLayoutEffect` 同步测量并 `setOverlayBounds`：
    - `container = containerRef.current`；
    - `editorDom = container.querySelector('.ql-editor')`；
    - `toolbarDom = container.querySelector('.ql-toolbar')`；
    - 调用 `computeOverlayBounds(container.getBoundingClientRect(), editorDom?.getBoundingClientRect() ?? container.getBoundingClientRect(), toolbarDom?.getBoundingClientRect() ?? null)`；
    - 监听 `window.resize`，并用 `ResizeObserver`（存在时）观察 container 与 editorDom 变化后重新测量；cleanup 移除监听/断开 observer；`uploading` 变 false 时清空 bounds。
  - 覆盖层保持 `data-testid="rich-text-upload-overlay"` 与文案「上传中...」；样式在 `overlayBounds` 存在时使用 `position:'absolute', top: overlayBounds.top, left: overlayBounds.left, width: overlayBounds.width, height: overlayBounds.height, zIndex:10, pointerEvents:'auto', cursor:'wait'`，否则回退 `inset:0`；保留 `display:flex` 居中、背景/颜色/字号。覆盖层必须渲染在 ReactQuill 之后，DOM 层级高于编辑器。
  - 不修改 `createRichTextModules` 依赖对象与 `onUploadStateChange: (value) => setUploading(Boolean(value))`。

### D3 上传期间输入阻断与生命周期恢复

- `frontend-pc/src/components/RichTextEditor.jsx`：
  - 新增 `blockWhileUploading = (event) => { if (uploading) { event.preventDefault(); event.stopPropagation(); } }`；外层容器绑定捕获处理器：`onKeyDownCapture`、`onKeyPressCapture`、`onBeforeInputCapture`、`onPasteCapture`、`onDropCapture`、`onMouseDownCapture`。
  - 新增 `useEffect`（依赖 `[uploading]`）：
    - `uploading === true`：若活跃焦点在容器内则 blur；取 `quill = quillRef.current?.getEditor?.()`，记录是否原本可编辑（`!quill.container?.classList?.contains('ql-disabled')`，默认 true），调用 `quill.enable(false)` 使 `.ql-editor` 变为 `contenteditable="false"`；
    - cleanup（`uploading` 变 false 或组件卸载时）：仅当此前原本可编辑且编辑器 DOM 仍连接（`quill.container?.isConnected` 或组件仍挂载）时调用 `quill.enable(true)`，避免卸载后调用已销毁实例；确保上传成功/失败/异常/卸载均恢复可编辑。
  - 保留 `createImageHandler` 的 `uploading` 闭包守卫（重复触发阻断）与 `finally` 触发 `onUploadStateChange(false)`；`insertImageAtCursor` 在上传 Promise 完成后、状态复位前插入，R2 断言此期间插入仍成功（禁用不阻塞 Quill API 插入），随后恢复可编辑与覆盖层消失。若实现发现禁用态下 `setSelection`/插入受影响，必须在保持「上传期间禁用、成功后光标位置插入、状态复位后恢复」语义下调整调用时机并在 Work Summary 注明，不得放宽 R2 断言。

### D4 测试、验证脚本与证据

- 新增 `frontend-pc/tests/richTextEditorOverlay-3818.test.mjs`（`node --test`，从 `../src/utils/richTextEditor.js` 导入 `computeOverlayBounds`；沿用 #3780 测试的 token 输出风格，输出 `RT3818_*` 供 runner 汇总）：
  - 正常并集：container `{top:0,left:0,right:800,bottom:420}`、toolbar `{top:0,left:0,right:800,bottom:42}`、editor `{top:42,left:0,right:800,bottom:462}` → bounds `{top:0,left:0,width:800,height:462}`（高度覆盖溢出底部 42px），输出 `RT3818_OVERLAY_COVERS_OVERFLOW_EDITOR=1`；
  - 含负偏移 toolbar/交集矩形：toolbar 高于 container、editor 左侧/底部超出 → 并集覆盖所有矩形，输出 `RT3818_OVERLAY_UNION_BOUNDS=1`；
  - 空/缺失输入：`computeOverlayBounds(null, editorRect)`、`computeOverlayBounds(containerRect, null)` 返回 `null` → `RT3818_OVERLAY_NULL_FALLBACK=1`；
  - 负例：用 legacy「容器-only」bounds（`{top:0,left:0,width:800,height:420}`）检查其 bottom < editor bottom（420 < 462）判为缺口，输出 `RT3818_NEGATIVE_CONTAINER_ONLY_GAP=1`。
- 新增 `scripts/verify-3818-ui.mjs`（沿用 `scripts/verify-3780-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2，不得 SKIP；页面 `--window-size=1280,1000` 或等价确保编辑器可见）：
  - 渲染 `MembershipHandbookPage`，mock 设置读取接口（`membership_handbook`）返回多段 HTML（含首段「前半段后半段」与足够多行最后一段「最后一行」填满编辑区）、mock 既有上传调用 `/upload` 为可控延迟（成功 500ms 返回 `/uploads/3818.png`；第二轮失败返回 `{code:50000,message:'上传失败'}` 且延迟 300ms）；
  - 加载后将 `.ql-editor` 滚到底并设置首段中间 DOM selection；点击 `.ql-image` 并触发 input change；等待 `[data-testid="rich-text-upload-overlay"]` 可见；
  - 断言并输出：
    - `UI3818_NO_WRAPPER_OVERFLOW=1`：`wrapper.getBoundingClientRect().bottom >= editor.getBoundingClientRect().bottom` 且 wrapper 覆盖 toolbar（布局修复后无底部溢出）；
    - `UI3818_OVERLAY_COVERS_FULL_EDITOR=1`：overlay rect 四边覆盖 `.ql-editor` / `.ql-toolbar` / wrapper 的并集；
    - `UI3818_OVERLAY_COVERS_LAST_LINE=1`：overlay rect 覆盖最后一段（「最后一行」）bounding rect 的上下左右；
    - `UI3818_MOUSE_BLOCKED_LAST_LINE=1`：在最后一行中心点调用 `document.elementFromPoint`，命中节点为 overlay 或其内部元素（非 `.ql-editor`/其子节点）；
    - `UI3818_KEYBOARD_BLOCKED_DURING_UPLOAD=1`：上传期间 `.ql-editor` 的 `contenteditable === 'false'`；尝试 `editor.focus()`/在最后一行派发 `keydown`（断言 `defaultPrevented`）并执行 `document.execCommand('insertText', false, 'HACK')`，等待后 `.ql-editor` 文本与 HTML 均与上传前一致且不含 `HACK`；
    - `UI3818_DUPLICATE_CLICK_BLOCKED=1`：上传期间再次点击 `.ql-image`，新 file input 数量不增且 upload 调用计数仍为 1；
    - `UI3818_OVERLAY_GONE_AFTER_UPLOAD=1`：上传成功后 overlay 消失；
    - `UI3818_EDITOR_RESTORED_AFTER_SUCCESS=1`：成功上传后 `.ql-editor` `contenteditable` 恢复非 `false` 且无 `ql-disabled` 阻断语义；
    - `UI3818_CURSOR_INSERT_PRESERVED=1`：成功后编辑器 DOM 中 `/uploads/3818.png` 位于「前半段」之后、「后半段」之前（非首位）；
    - 第二轮失败上传：等待 overlay 可见，断言仍禁用/覆盖；完成后断言 `UI3818_OVERLAY_GONE_AFTER_UPLOAD` 对应失败场景亦消失、`UI3818_EDITOR_RESTORED_AFTER_FAILURE=1`（`contenteditable` 恢复且无新图片插入）；
    - `UI3818_NO_JS_ERRORS=1`：`ERRORS.length === 0`；
    - 负例 `UI3818_NEGATIVE_OLD_INSET_GAP_DETECTED=1`：用旧行为模拟 overlay（wrapper top/left 宽高，bottom = wrapper.top + 420 固定 height）对 editor rect 做覆盖判定，必须判为不覆盖（存在底部缺口），同时当前 overlay 判定为覆盖。
  - 脚本任一断言失败 exit 1；全部通过 exit 0；stderr 可打印诊断 JSON。
- 新增 `scripts/verify-3818.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3818`；末行 `verify_lib_finish 3818`；支持 `r1|r2|r3|all`；Node 22 探测；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3818/R*.txt`）：
  - `r1`：`cd frontend-pc && heavy node --test tests/richTextEditorOverlay-3818.test.mjs tests/richTextEditor-3780.test.mjs tests/richTextEditor-3733.test.mjs tests/richTextEditorSingleSource-3733.test.mjs`；检查 `RT3818_*` token 及既有 #3780/#3733 token（`RT3780_*`、`T3733_CURSOR_INSERT_AT_SELECTION`、`T3733_SHARED_COMPONENT_EXISTS`、`T3733_NO_THIRD_COPY`）汇总 `RT3818_3733_3780_REGRESSION=1`；输出 `R1_EXIT=0`；
  - `r2`：`heavy node scripts/verify-3818-ui.mjs`；采集全部 `UI3818_*` token；输出 `R2_EXIT=0`（Chromium 缺失 rc=2 时 `ROW_FAILED=1`，不得判 PASS）；
  - `r3`：按改动文件列表 `cd frontend-pc && heavy npx eslint src/components/RichTextEditor.jsx src/utils/richTextEditor.js tests/richTextEditorOverlay-3818.test.mjs` 捕获 exit 与 `no-undef` 计数（期望 0）+ `heavy npm run build`（期望 exit 0）；输出 `T3818_PC_ESLINT_EXIT=0`、`T3818_PC_ESLINT_UNDEF=0`、`T3818_PC_BUILD_EXIT=0`、`R3_EXIT=0`。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3818.sh all`，再生成 `docs/evidence/3818/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`build` 含短码，`checks_applied` 含 5 个已读模块 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`）与 `docs/evidence/3818/pre-ready-3818.json`（持久 gate 报告，禁止只放 tmp）。

## 既有旧断言翻转清单

无。`frontend-pc/tests/richTextEditor-3780.test.mjs`、`richTextEditor-3733.test.mjs`、`richTextEditorSingleSource-3733.test.mjs` 的既有断言全部保持（本单只新增布局/覆盖/输入阻断行为，不改变选区/上传/重复触发语义）；`scripts/verify-3780-ui.mjs` 与 `docs/evidence/3780/**` 历史冻结不改。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 上传中遮罩漏掉编辑器最后一行区域 | 编辑器高度 300/420 + toolbar 叠加，上传延迟期间观察底部 | `.quill` 固定 `height` 内 `.ql-container { height: 100% }` 叠加 toolbar 后溢出容器，`inset:0` 只覆盖固定高度框 | #3780 R2 只断言 overlay 存在/可见与重复点击，未比较 overlay rect 与 `.ql-editor` 底边 | `RichTextEditor` 两处消费方（会员手册 height=420、内容编辑 height=300）；任何复用固定 height ReactQuill + 覆盖层的实现 | 共享组件布局（`index.css` scoped 规则）+ 覆盖层并集测量（`richTextEditor.js` 纯函数） | R1 legacy container-only 负例判红；R2 真实 DOM 断言 overlay 覆盖 editor/最后一行 rect，修复前 FAIL、修复后 PASS | 将几何断言纳入证据合同（overlay bottom >= editor bottom），纯函数化并加负例 |
| 上传中仍可在最后一行输入文字 | 上传延迟期间在已聚焦编辑器键入/粘贴/execCommand | 上传态只设置遮罩（pointer-events），未禁用 Quill `contenteditable` 且未在捕获阶段阻止键盘输入 | #3780 R2 未在 overlay 显示期间尝试输入或断言 contenteditable/内容不变 | 所有依赖「覆盖层 + pointerEvents」代替编辑能力禁用的模态/遮罩；工具栏快捷键/粘贴/拖拽路径 | 共享组件上传态禁用（`quill.enable(false)` + blur + 捕获事件拦截） | R2 上传中 `contenteditable=false`、keydown `defaultPrevented`、execCommand 输入后文本/HTML 不变；未修复时文本被修改导致 FAIL | DOM 证据增加输入尝试与内容不变断言；保留事件捕获兜底 |
| 上传失败后遮罩/禁用状态未复位 | mock 上传返回业务失败或抛错 | 禁用/恢复若只在成功分支或未用 effect cleanup，会残留 contenteditable=false 或遮罩不消失 | #3780 R1 只检查回调状态 false，未验证真实 DOM 可编辑性恢复 | 成功/失败/异常/组件卸载四类生命周期路径 | 共享组件 `useEffect([uploading])` cleanup 恢复 `quill.enable(true)`，依赖 handler `finally` 复位 | R2 失败场景断言 overlay 消失、contenteditable 恢复、未插入图片；修复前残留禁用即 FAIL | 覆盖 success/failure/unmount 恢复路径并断言 DOM 状态 |
| 遮罩未覆盖工具栏导致上传中可点工具栏按钮 | 只测量 `.ql-editor` 而忽略 `.ql-toolbar` | toolbar 与 `.quill` 在 ReactQuill 结构中是同级/前置节点，单独测量编辑区会漏顶部工具栏 | 旧测试未比较 overlay top 与 toolbar rect | 任何把 toolbar 作为独立 sibling 的富文本封装 | `computeOverlayBounds` 合并 container/toolbar/editor 并集 | R1 union 用例含 toolbar 负偏移；R2 断言 overlay 覆盖工具栏且重复点击被阻断 | 并集计算纳入纯函数单测与 DOM 几何断言 |
| 覆盖层高度未响应窗口/容器变化 | 上传过程中 resize 窗口或容器布局变化 | 只在首次渲染使用静态 `inset:0`/一次性像素，未监听尺寸变化 | 旧测试仅在固定视口下一步到位 | 响应式后台/抽屉中嵌入的编辑器、缩放浏览器场景 | `useLayoutEffect` + `window.resize` + `ResizeObserver` 重新测量 | R2 在目标视口断言覆盖最后一行；R1 纯函数覆盖不同矩形组合 | 测量逻辑纯函数化 + resize/observer 接线静态检查与 DOM 验证 |
| 禁用编辑期间误阻断 cursor 插入/取消选区 | 上传 Promise 完成后在禁用态调用 `insertImageAtCursor` | 若禁用实现阻止 Quill API 或过早恢复状态，会丢图/落回开头 | #3780 R2 只在未禁用时验证插入位置 | 任何「上传中禁用编辑器」的后续增强 | 保留 `createImageHandler` 选区捕获/插入顺序；effect cleanup 在状态复位后恢复 | R2 断言成功上传后图片仍在「前半段」后、「后半段」前；R1 运行 #3780 全部单测 | 保持 #3780 测试不翻转，DOM 同时验证禁用+插入 |
| 重复点击图片按钮在上传中发起第二次上传 | 覆盖层出现但仍触发 handler（键盘/脚本/捕获失败） | 仅靠 UI 禁用会被绕过，闭包守卫是唯一服务端请求防线 | 旧测试已覆盖但若重构 handler 可能回归 | 所有 toolbar handler 入口（图片按钮/快捷键） | `createImageHandler` 闭包 `uploading` 守卫保持 + 覆盖层覆盖工具栏 | R2 上传中再次点击断言 file input 不增、upload 计数=1 | #3780 回归测试纳入 R1，DOM 断言保留 |
| 共享组件改动未覆盖两处消费方高度（300/420） | 仅按 420 或 300 单一高度实现/测试 | 高度通过 props 传入，硬编码单一 CSS 会破坏另一消费方布局 | 旧测试未同时验证不同 height prop 下布局 | `ContentEdit.jsx`（300）与 `MembershipHandbookPage.jsx`（420）共用组件 | CSS 变量 `--rich-text-editor-height` 由 props 注入 `.ql-container`，组件通用 | R1 纯函数覆盖不同 container 矩形；R2 渲染手册 420 验证无溢出；R3 build 校验两页面引用 | 高度以 CSS 变量驱动并在计划中列出两消费方回归范围 |
| 简化编辑器或无遮罩 ReactQuill 被全局 CSS 误伤 | 无 scope 的 `.quill` / `.ql-container` 全局覆盖 | 若直接写全局 `.quill { height: auto }` 会改变简化编辑器布局 | 旧样式只有 `.ql-editor min-height`，无高度链测试 | `StaffManagement.jsx` / `TechnicianProfiles.jsx` 的 ReactQuill 使用点 | CSS 规则限定 `.rich-text-editor` 类下，不修改全局默认 | R3 build 通过 + diff 限定 scoped 选择器；R2 手册编辑器布局通过 | 计划 Out of Scope 明确不改简化编辑器，CSS 必须加组件类作用域 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 覆盖几何纯函数：container/toolbar/editor 并集、null 回退、legacy container-only 缺口负例，且 #3780/#3733 回归 | `frontend-pc/src/utils/richTextEditor.js`、`frontend-pc/tests/richTextEditorOverlay-3818.test.mjs` | `bash scripts/verify-3818.sh r1` | 传入不同矩形组合与 null；既有 #3780/#3733 单测 | PC（Node 纯函数单测） | `node --test` 全绿，并集覆盖溢出 editor 与 toolbar，null 回退生效，legacy 容器-only 缺口判红，#3780/#3733 回归通过 | `bash scripts/verify-3818.sh r1` → `docs/evidence/3818/R1-richtext-overlay-unit.txt` |
| R2 真实 DOM render：布局无溢出、覆盖层覆盖工具栏/编辑区/最后一行、键盘与鼠标阻断、重复点击阻断、成功/失败恢复、光标插入保留、旧 inset 缺口负例 | `frontend-pc/src/components/RichTextEditor.jsx`、`frontend-pc/src/index.css`、`frontend-pc/src/utils/richTextEditor.js`、`scripts/verify-3818-ui.mjs` | `bash scripts/verify-3818.sh r2` | 渲染会员手册页（多行内容+最后一行）；点击 `.ql-image` 触发延迟成功上传后第二轮延迟失败上传；期间尝试点击最后一行/键入/execCommand | PC（esbuild + headless Chromium 真实 DOM render） | `UI3818_*` 断言全部为 1：wrapper 无底部溢出、overlay 覆盖 editor/toolbar/最后一行、最后一行点击命中 overlay、上传中 contenteditable=false 且输入后内容不变、重复点击 upload=1、成功后 overlay 消失且可编辑恢复、图片在光标位置、失败后 overlay 消失且可编辑恢复且无新图、无 JS error、旧 inset 缺口负例判红 | `bash scripts/verify-3818.sh r2` → `docs/evidence/3818/R2-richtext-overlay-dom.txt` |
| R3 PC 静态质量：改动文件 ESLint no-undef=0、fresh PC build 通过 | `frontend-pc/src/components/RichTextEditor.jsx`、`frontend-pc/src/utils/richTextEditor.js`、`frontend-pc/src/index.css`、`frontend-pc/tests/richTextEditorOverlay-3818.test.mjs`、`scripts/verify-3818.sh` | `bash scripts/verify-3818.sh r3` | 对改动 JS/JSX 运行 ESLint；执行 `npm run build` 验证 CSS/组件 bundle | PC（heavy-run 持锁） | `T3818_PC_ESLINT_EXIT=0`、`T3818_PC_ESLINT_UNDEF=0`、`T3818_PC_BUILD_EXIT=0`、`R3_EXIT=0` | `bash scripts/verify-3818.sh r3` → `docs/evidence/3818/R3-pc-build.txt` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3818.sh r1` | `docs/evidence/3818/R1-richtext-overlay-unit.txt` | `RT3818_OVERLAY_COVERS_OVERFLOW_EDITOR=1` `RT3818_OVERLAY_UNION_BOUNDS=1` `RT3818_OVERLAY_NULL_FALLBACK=1` `RT3818_NEGATIVE_CONTAINER_ONLY_GAP=1` `RT3818_3733_3780_REGRESSION=1` `R1_EXIT=0` | 同左（token 全为 1，exit 0） | container-only 矩形未覆盖溢出 editor（420 < 462）判红；null 输入返回非 null 或抛错；#3780/#3733 回归任一 token 缺失/为 0；自检 FAIL/ERROR/MISMATCH/ANOMALY → 对应 token 归零或 EXIT 非 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3818.sh r2` | `docs/evidence/3818/R2-richtext-overlay-dom.txt` | `UI3818_NO_WRAPPER_OVERFLOW=1` `UI3818_OVERLAY_COVERS_FULL_EDITOR=1` `UI3818_OVERLAY_COVERS_LAST_LINE=1` `UI3818_MOUSE_BLOCKED_LAST_LINE=1` `UI3818_KEYBOARD_BLOCKED_DURING_UPLOAD=1` `UI3818_DUPLICATE_CLICK_BLOCKED=1` `UI3818_OVERLAY_GONE_AFTER_UPLOAD=1` `UI3818_EDITOR_RESTORED_AFTER_SUCCESS=1` `UI3818_CURSOR_INSERT_PRESERVED=1` `UI3818_EDITOR_RESTORED_AFTER_FAILURE=1` `UI3818_NO_JS_ERRORS=1` `UI3818_NEGATIVE_OLD_INSET_GAP_DETECTED=1` `R2_EXIT=0` | 同左（token 全为 1，exit 0） | overlay 未覆盖 editor/toolbar/最后一行、最后一行点击命中 editor、上传中 contenteditable 非 false 或输入改变内容、重复点击 upload 计数大于 1、成功后/失败后 overlay 未消失或未恢复可编辑、图片不在光标位置、JS error、旧 inset 缺口未被识别、Chromium 缺失 rc=2 → 对应 token 归零或 EXIT 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3818.sh r3` | `docs/evidence/3818/R3-pc-build.txt` | `T3818_PC_ESLINT_EXIT=0` `T3818_PC_ESLINT_UNDEF=0` `T3818_PC_BUILD_EXIT=0` `R3_EXIT=0` | 同左（exit 0，undef 0） | ESLint 退出非 0 或 no-undef 大于 0、PC fresh build 退出非 0、自检异常 → 对应 token 非 0 即 FAIL | dev |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 覆盖几何纯函数 | 矩形夹具：container `0..420`、toolbar `0..42`、editor `42..462`（溢出 42）；负偏移 toolbar；null 输入；legacy container-only `height=420` 负例；既有 #3780/#3733 fixtures | `cd frontend-pc && node --test tests/richTextEditorOverlay-3818.test.mjs tests/richTextEditor-3780.test.mjs tests/richTextEditor-3733.test.mjs tests/richTextEditorSingleSource-3733.test.mjs`（经 verify-3818.sh r1） | `docs/evidence/3818/R1-richtext-overlay-unit.txt` |
| R2 真实 DOM 上传遮罩 | `MembershipHandbookPage` + mock 设置 HTML（首段「前半段后半段」+ 多行+末段「最后一行」）、mock `/api/upload` 延迟成功 `/uploads/3818.png`、第二轮延迟失败；`.ql-image` 点击 + file change + 最后一行坐标点击/键入尝试 | `node scripts/verify-3818-ui.mjs`（经 verify-3818.sh r2，headless Chromium 真实 DOM） | `docs/evidence/3818/R2-richtext-overlay-dom.txt` |
| R3 PC 静态构建 | 改动源文件列表；`frontend-pc` module | `cd frontend-pc && npx eslint src/components/RichTextEditor.jsx src/utils/richTextEditor.js tests/richTextEditorOverlay-3818.test.mjs && npm run build`（经 verify-3818.sh r3） | `docs/evidence/3818/R3-pc-build.txt` |

### Assertions

- headers: 每个 artifact 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`（provenance），末行 `RESULT: PASS`；`evidence.json` `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 含 short hash
- title/section order: R2 测试页面标题「会员规则与权益手册」保持可加载；覆盖层文案保持「上传中...」；编辑器容器类 `.rich-text-editor` 作用于共享组件，简化编辑器不受影响
- row count: R1–R3 共 3 条 Evidence Contract 与 3 条矩阵/G0 行一一对应；每条矩阵行映射一个 R 行
- ID set: R1..R3 无重复；每行断言 token 与合同逐字一致（禁止增删/改名）
- language: 用户面中文文案保持「上传中...」「图片上传失败」；不泄漏 ASCII 错误串
- derived values: 覆盖层边界 = container/toolbar/editor rect 并集（container 0..420、editor 42..462 → height 462）；上传中 `contenteditable="false"`；重复点击 upload 调用数=1；图片插入 index 位于「前半段」后、「后半段」前；失败不新增 img
- provenance: 所有 artifact 在 fix commit 之后、干净 worktree 生成；R2 Chromium 退出码 0（Chromium 缺失 exit 2，不得 SKIP）；R1 node --test 真实断言；R2 输出真实 DOM 几何/输入阻断断言
- negative: R1 legacy container-only bounds 对溢出 editor 判缺口；R2 旧 inset 固定高度模拟 overlay 判定不覆盖最后一行（`UI3818_NEGATIVE_OLD_INSET_GAP_DETECTED=1`），且当前 overlay 必须覆盖；上传中输入/点击不得改变内容或命中 editor

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3818/R1-richtext-overlay-unit.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3818/R2-richtext-overlay-dom.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3818/R3-pc-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：
  1. 共享编辑器唯一实现：`frontend-pc/src/components/RichTextEditor.jsx`（外层容器/覆盖层/上传 state）与 `frontend-pc/src/utils/richTextEditor.js`（toolbar、选区捕获、图片插入、上传 handler）；共享样式 `frontend-pc/src/index.css`；
  2. Quill/ReactQuill 真实结构证据：`frontend-pc/node_modules/react-quill/lib/index.js:223,354`（ReactQuill 在内部编辑区 div 上 `new Quill`，outer `.quill` 承载 `style` 高度）；`frontend-pc/node_modules/quill/modules/toolbar.js:14-17`（toolbar insertBefore quill.container 到父节点，即 `.quill` 内）；`frontend-pc/node_modules/quill/dist/quill.snow.css:7-13`（`.ql-container { height: 100% }`）；`frontend-pc/node_modules/quill/blots/scroll.js:70-72` / `core/quill.js:136-138`（`enable(false)` 切换 `contenteditable` 与 `ql-disabled`）；
  3. 既有 #3780 行为与测试：`frontend-pc/tests/richTextEditor-3780.test.mjs`、`frontend-pc/tests/richTextEditor-3733.test.mjs`、`frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`、`scripts/verify-3780-ui.mjs`、`docs/evidence/3780/plan.md`（历史证据冻结，不修改）；
  4. 消费方：`frontend-pc/src/pages/System/MembershipHandbookPage.jsx:58-63`（height=420）、`frontend-pc/src/pages/admin/ContentEdit.jsx:72-77`（height=300）。
- **差异/基线只读核对**：
  - `nl -ba frontend-pc/src/components/RichTextEditor.jsx` → 外层 `style={{ position:'relative' }}`、ReactQuill `style={{ marginBottom:12, height, ...style }}`、overlay `inset:0`；
  - `nl -ba frontend-pc/src/index.css` → 仅 `.ql-editor { min-height: 140px }`；无 `.rich-text-editor` 规则；
  - `nl -ba frontend-pc/node_modules/quill/dist/quill.snow.css` → `.ql-container { height: 100% }`、`.ql-editor { height: 100% }`；
  - `nl -ba frontend-pc/node_modules/quill/modules/toolbar.js` → toolbar 插入 `quill.container.parentNode`（外层 `.quill`）内、`.ql-container` 之前；
  - `git grep -n "RichTextEditor" -- frontend-pc/src` → 仅 `MembershipHandbookPage.jsx` 与 `ContentEdit.jsx` 引用共享组件。
- **损坏输入/拒绝规则**：
  1. 若 `computeOverlayBounds` 仅用 container rect 或未合并 editor 溢出底部 → R1/R2 判红，回 Architect；
  2. 若上传中未禁用编辑（`contenteditable` 仍 true）或输入尝试改变内容 → R2 判红；
  3. 若成功后/失败后覆盖层残留或 `contenteditable` 未恢复 → R2 判红；
  4. 若为遮挡改用全局 `.quill { height: auto }` 影响简化编辑器，或引入原生 HTML/跨端实现 → 超范围，R3/代码审计判红；
  5. 若改动破坏 #3780 选区捕获/重复点击/失败复位，R1 既有测试红；
  6. Chromium 缺失（exit 2）不得 SKIP 或当作 PASS，必须补齐环境后重跑 R2。
- **工具盲区与 preflight**：
  1. `frontend-pc` 无 jsdom/vitest，纯函数用 `node --test`，真实 UI 用 `verify-3780-ui.mjs` 同款 esbuild + headless Chromium `--dump-dom`；Chromium 缺失 exit 2；
  2. `--dump-dom` 无法注入外部 CDP 键盘输入：用真实 DOM 状态断言组合覆盖——`.ql-editor` `contenteditable=false`、`.ql-editor` 上派发 keydown 的 `defaultPrevented`、`document.execCommand('insertText')` 后文本/HTML 未变、最后一行坐标 `elementFromPoint` 命中 overlay（鼠标不可穿透），并保留真实上传 Promise 延迟；
  3. R2 fixture 需保证最后一行处于可见编辑区（通过多段内容/滚动定位），避免仅测空编辑器；
  4. 本轮 `/analyze` 不执行任何构建/测试/Chromium；所有重命令由 `/work` 在 heavy 结点持 `heavy-run.sh --scope host` 运行并写持久 artifact；
  5. 未选中模块按 `SKIP:CHECK_NOT_SELECTED` 记录；无新增 API 契约/DB 迁移/权限/跨端差异。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 布局高度链修正：`height` 从 `.quill` 移出，通过 wrapper CSS 变量作用于 `.ql-container`，`.rich-text-editor .quill { height: auto !important }`，仅共享组件作用域生效 | Architect（依据 Quill snow CSS 与 toolbar DOM 结构 F1/F6） | 已锁定：R2 `UI3818_NO_WRAPPER_OVERFLOW=1` + wrapper/editor/toolbar geometry；R3 build 通过；不修改简化编辑器 | 阻塞实现；仍出现底部溢出即 FAIL |
| D2 覆盖层范围：`computeOverlayBounds` 取 container/toolbar/editor 矩形并集（相对 container），空输入返回 null 并 fallback `inset:0`；`useLayoutEffect` 测量 + window resize/ResizeObserver 重算 | Architect | 已锁定：R1 `RT3818_OVERLAY_COVERS_OVERFLOW_EDITOR=1` / `RT3818_OVERLAY_UNION_BOUNDS=1` / `RT3818_OVERLAY_NULL_FALLBACK=1` / `RT3818_NEGATIVE_CONTAINER_ONLY_GAP=1`；R2 `UI3818_OVERLAY_COVERS_FULL_EDITOR=1` / `UI3818_OVERLAY_COVERS_LAST_LINE=1` | 阻塞实现；覆盖层漏 editor/toolbar/最后一行即 FAIL |
| D3 上传态输入阻断与恢复：`quill.enable(false)` 使 `.ql-editor` contenteditable=false + blur 焦点 + 捕获阶段拦截 keydown/keypress/beforeinput/paste/drop/mousedown；`useEffect` cleanup 在上传结束/失败/卸载时按原状态 `quill.enable(true)`；保留 handler `finally` 复位与重复触发守卫 | Architect（依据 Issue 期望与 Quill enable 语义 F3/F4） | 已锁定：R2 `UI3818_KEYBOARD_BLOCKED_DURING_UPLOAD=1` / `UI3818_MOUSE_BLOCKED_LAST_LINE=1` / `UI3818_EDITOR_RESTORED_AFTER_SUCCESS=1` / `UI3818_EDITOR_RESTORED_AFTER_FAILURE=1` / `UI3818_OVERLAY_GONE_AFTER_UPLOAD=1` / `UI3818_DUPLICATE_CLICK_BLOCKED=1`；R1 `RT3818_3733_3780_REGRESSION=1` | 阻塞实现；上传中仍能键入或失败后仍禁用即 FAIL |
| D4 #3780 语义保持：`createImageHandler` 选区捕获/光标插入/失败提示/复位/重复守卫不改逻辑；`modules` 仍 `useMemo([])`；仅新增纯函数导出；历史 #3780 测试与证据不改 | Architect（依据 Issue 关联与 #3780 合同冻结） | 已锁定：R1 既有测试 token 回归；R2 `UI3818_CURSOR_INSERT_PRESERVED=1`；未翻转任何旧断言 | 阻塞实现；若必须改 #3780 handler 逻辑则先回 Architect |
| D5 Selector 未知标签 `size:S` 为工作量标签而非 checks 模块；已记录 `WARN:CHECK_UNKNOWN_TAG`；未选中 dropped 模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`，不静默忽略 | Architect | 已锁定：计划头部逐项列出；无遗漏检查 | 未知模块被遗漏则计划不完整，回 Architect |
| D6 核心文档：`docs/spec/ui/ui.md` 已要求上传覆盖层覆盖工具栏与编辑区，本单为实现对齐规格，不改规格/核心文档，无 `[Core Update Required]`；不新增/修改 API、模型或迁移 | Architect（依据 core doc 核对 F7） | 已锁定：Out of Scope 与 Input Truth 声明；R3 build 覆盖引用 | 若实现需要改 API/核心文档语义，回 Architect 另立 |
| D7 证据分层与浏览器策略：R1 Node 纯函数单测；R2 headless Chromium 真实 DOM 几何/输入阻断/恢复（Chromium 缺失 exit 2 不得 SKIP）；R3 ESLint + fresh PC build；light analyze 不跑重命令 | Architect | 已锁定：Evidence Types 标注与合同命令；负例 token 必须为 1 | 缺行、用 build 替代 DOM 证据或 Chromium 缺失判 PASS 即 FAIL |
| D8 UI 交互范围：仅共享 RichTextEditor 上传遮罩/布局，不改页面路由、权限、角色矩阵与简化编辑器 `StaffManagement.jsx` / `TechnicianProfiles.jsx` | Architect | 已锁定：Out of Scope 排除；R2 渲染 `MembershipHandbookPage` 验证消费方 | 扩面修改其他页面/编辑器即 FAIL |

## Out of Scope

- 不修改 `frontend-pc/src/utils/richTextEditor.js` 的 `createImageHandler` 选区捕获/插入/失败提示/重复守卫语义（仅新增并导出 `computeOverlayBounds` 纯函数）；不修改 #3780 既有测试文件与历史证据 `docs/evidence/3780/**`。
- 不修改 PC 简化编辑器 `StaffManagement.jsx` / `TechnicianProfiles.jsx`，不新增第三份 ReactQuill 实现；所有样式规则限定 `.rich-text-editor` 作用域。
- 不修改会员手册页/内容编辑页的业务逻辑、API 调用、路由、权限或角色矩阵；不改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md` 等核心文档（规格已一致）。
- 不修改后端、数据库模型/迁移、上传接口、移动端 H5/weapp 页面或富文本渲染；不处理生产/预生产部署与人工验收。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | `node --test` 纯函数行为 + legacy 负例 + #3780/#3733 回归（非 UI 渲染证据） |
| R2 | render | esbuild + headless Chromium 真实 DOM render：几何覆盖 + `elementFromPoint` + 输入阻断 + 成功/失败恢复 + 负例 |
| R3 | static | ESLint + fresh PC build（非 UI 渲染证据） |

### Workload

- Size: S
- Basis: 共享组件/样式/纯函数 3 个实现文件 + 1 个 Node 单测 + 2 个证据脚本 + 3 条证据合同行；无 migration、无 API、无外部依赖
- Confidence: high

### Files（变更文件清单）

- `frontend-pc/src/components/RichTextEditor.jsx`
- `frontend-pc/src/utils/richTextEditor.js`
- `frontend-pc/src/index.css`
- `frontend-pc/tests/richTextEditorOverlay-3818.test.mjs`
- `scripts/verify-3818-ui.mjs`
- `scripts/verify-3818.sh`
- `docs/evidence/3818/plan.md`
- `docs/evidence/3818/R1-richtext-overlay-unit.txt`
- `docs/evidence/3818/R2-richtext-overlay-dom.txt`
- `docs/evidence/3818/R3-pc-build.txt`
- `docs/evidence/3818/evidence.json`
- `docs/evidence/3818/pre-ready-3818.json`

Model: DeepSeek V4.1 Flash 1214

