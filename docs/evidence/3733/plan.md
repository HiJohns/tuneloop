## Accepted Plan (Rev 1)

Issue: #3733 — [Bug][PC] 会员手册富文本无法插入图片：与内容编辑重复实现并漂移，违反同功能复用原则
Checks-Index: v1

Tags: bug, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M" --files "frontend-pc/src/utils/richTextEditor.js,frontend-pc/src/components/RichTextEditor.jsx,frontend-pc/src/pages/System/MembershipHandbookPage.jsx,frontend-pc/src/pages/admin/ContentEdit.jsx,frontend-pc/tests/richTextEditor-3733.test.mjs,frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs,scripts/verify-3733-ui.mjs,scripts/verify-3733.sh,docs/spec/ui/ui.md,docs/evidence/3733/plan.md,docs/evidence/3733/R1-richtext-helper-unit.txt,docs/evidence/3733/R2-handbook-dom.txt,docs/evidence/3733/R3-content-tabs-dom.txt,docs/evidence/3733/R4-single-source-guard.txt,docs/evidence/3733/R5-pc-lint-build.txt,docs/evidence/3733/R6-docs-static.txt,docs/evidence/3733/evidence.json,docs/evidence/3733/pre-ready-3733.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:M`：流程/规模标签不是 checks 模块名，已登记于 Decision Lock D8。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（core-doc-check / core-update-audit 由本计划只读核对与 R6 覆盖；frontend-ui-interaction-check / render-smoke-check 由 R2/R3 的真实 DOM 渲染与 R4 静态守卫覆盖；contract-check / migration-audit 确认无结构性/数据库改动；i18n-scan 无新增语言分支，沿用既有中文文案；presentation-contract 无 section/locale/export 体系变更；其余 dropped 模块与本单无关）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh`；未运行 `node --test`、`npm run build`、`npm run lint`、`make`、全量 pre-ready，未创建 worktree；运行期/DOM/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：同步更新核心文档 `docs/spec/ui/ui.md`（新增 §3.34 PC 富文本编辑器共享组件口径），详见 `## Core Update`；先改文档再改代码。

## 0. 现状与根因（只读核对，baseline `develop` @ `3fb435d0e`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `MembershipHandbookPage.jsx` 的 `imageHandler` 为模块级函数 `async (quillRef)`，但 JSX 内联 `modules={{ toolbar: { ..., handlers: { image: imageHandler } } }}` 直接把 handler 交给 Quill；同文件 `:49-63` 已定义正确 `modules` 但 JSX 未使用 | `frontend-pc/src/pages/System/MembershipHandbookPage.jsx:12-31,49-63,105-126` | Quill toolbar 调用自定义 handler 首参为按钮 `value`（图片按钮为 `true`），`quillRef.current` 得到 `undefined`，`if (!quill) return` 静默返回 → 上传成功但图片不插入、无报错 |
| F2 | `ContentEdit.jsx` 独立复制了一套 `imageHandler`、`modulesMap`、`quillRefs`、toolbar 容器数组与上传插入逻辑 | `frontend-pc/src/pages/admin/ContentEdit.jsx:27-47,70-94,128-145` | 与会员手册页重复实现；#1927 只把 ContentEdit JSX 接入 `modulesMap`，同提交漏改 MembershipHandbookPage JSX，造成同构代码漂移 |
| F3 | 两个页面各自内联 `react-quill` 与 `react-quill/dist/quill.snow.css`，图片上传/光标插入/失败提示逻辑重复 | `frontend-pc/src/pages/System/MembershipHandbookPage.jsx:4-5,12-31`；`frontend-pc/src/pages/admin/ContentEdit.jsx:4-5,27-47` | 无单一共享组件/hook；#1927 的 `modules` 稳定化要求只能靠注释和人工维护 |
| F4 | 其它 ReactQuill 使用点审计：`StaffManagement.jsx:1056-1058` 与 `TechnicianProfiles.jsx:221-223` 只使用裸 `<ReactQuill theme="snow">` 做 `bio` 简介，无自定义 `modules`/`toolbar`/`handlers`/图片上传；`InvoiceList.jsx:81` 的 `/upload` 是发票图片上传，不是富文本编辑器 | `frontend-pc/src/pages/StaffManagement.jsx:1056-1057`；`frontend-pc/src/pages/System/TechnicianProfiles.jsx:221-222`；`frontend-pc/src/pages/admin/invoice/InvoiceList.jsx:81` | 简化 bio 编辑器无图片上传能力，按 Issue 允许保留轻量用法；但禁止再复制一套上传/工具栏实现，由 R4 守卫约束 |
| F5 | 会员手册保存链路：页面加载 `GET /api/public/settings/:id`（key=`membership_handbook`），保存 `PUT /api/admin/content/:id`；图片经 `POST /api/upload` 返回 `data.url` | `frontend-pc/src/pages/System/MembershipHandbookPage.jsx:65-98`；`backend/main.go:225,759,934`；`frontend-pc/src/services/api.js:408-409` | 后端/接口契约不变；本单只收敛前端编辑器实现并修复图片插入 |
| F6 | 内容编辑多 tab：`KEYS` 10 个文档 tab，AntD Tabs 懒挂载并保留已挂载编辑器；每个 tab 各自持有 ref/draft；保存 `PUT /api/admin/content/:id` 读取 `draftRefs.current[key]` | `frontend-pc/src/pages/admin/ContentEdit.jsx:8-21,70-155` | 抽取共享组件后每个 tab 仍须独立实例/ref/modules，不能串图或保存后回退/空白（#1687/#1927） |
| F7 | 移动端会员中心仍由 `MembershipCenter.jsx` 读取 `membership_handbook` 并经 `<RichContent html={handbookHtml} />` 渲染（`normalizeContentUrls` 归一图片） | `frontend-mobile/src/pages/MembershipCenter.jsx:8,286`；`frontend-mobile/src/utils/content.js:10` | 本单不改移动端；R6 静态锁定移动端渲染入口不回归 |
| F8 | 现有测试基线：PC `frontend-pc/tests/*.test.mjs` 为 `node --test`（无 vitest/jsdom）；真实 React DOM 证据沿用 `scripts/verify-3724-ui.mjs` 的 esbuild + headless Chromium 模式；ESLint 配置 `no-undef: error` | `frontend-pc/package.json`；`frontend-pc/eslint.config.mjs`；`scripts/verify-3724-ui.mjs` | 需新增纯函数单测、静态单一实现守卫、真实 DOM 渲染脚本、ESLint + fresh build 证据 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 会员手册富文本图片按钮上传成功但不插入、无报错（handler 签名/ref 错位） | 抽取共享组件 `RichTextEditor.jsx` + 纯函数助手 `utils/richTextEditor.js`；handler 明确忽略 toolbar 首参，只通过闭包中的 `getQuill()` 取当前编辑器；R1 断言 handler 收到 `true` 仍插入绑定实例、光标位置插入与 selection 前进、上传失败/异常/missing editor 显式 `notifyError`（不静默 return）；R2 DOM 断言会员手册插入图片、保存持久化、重载仍显示、失败 toast |
| 2. 系统性重复：`ContentEdit.jsx` 与 `MembershipHandbookPage.jsx` 各自复制 `imageHandler`、toolbar、modules、quillRef、上传插入逻辑，且 #1927 漂移 | 新建 `frontend-pc/src/components/RichTextEditor.jsx`（唯一 ReactQuill 封装，负责 toolbar 配置/图片 handler/ref/稳定 modules/placeholder/height/错误提示）与 `frontend-pc/src/utils/richTextEditor.js`（toolbar 容器常量、`insertImageAtCursor`、`createImageHandler`、`createRichTextModules`）；两个页面删除各自 `imageHandler`、内联 `modules`、`quillRef/quillRefs/map` 与 `react-quill` 直接 import，改为复用共享组件；R4 静态守卫扫描全 `frontend-pc/src` 阻断第三份副本 |
| 3. 核对其它 ReactQuill 使用点是否纳入复用 | F4 已核对：`StaffManagement.jsx` / `TechnicianProfiles.jsx` 的 `bio` 仅裸 `<ReactQuill theme="snow">`、无自定义 toolbar/handlers/图片上传，属无图片上传的简化编辑器，按 Issue 允许保留；R4 断言这两处无 `modules`/`toolbar`/`handlers`/`imageHandler`/`uploadFile`/`insertEmbed`，如未来需要图片上传必须迁移至 `RichTextEditor` |
| 4. 多 tab 隔离与 ReactQuill 不因父组件重渲染 regenerate/空白 | 共享组件每个实例内部 `useRef` + `useMemo(..., [])` 稳定 `modules`；`ContentEdit` 每个 tab 渲染独立 `<RichTextEditor>` 实例（不再共享 `quillRefs` map）；R3 DOM 断言 tab A 插图只进 A、tab B 初始干净且插入只进 B、两 tab 互相隔离、保存各自 key 的 PUT body 正确、保存触发 re-render 后编辑器不空白不丢内容 |
| 5. 同步核心文档口径 | `## Core Update` 更新 `docs/spec/ui/ui.md` 新增 §3.34（共享组件单一 owner、两页面复用、禁止复制 handler/内联 modules、上传失败显式提示、简化 bio 编辑器边界）；R6 静态 grep 断言文档与移动端 RichContent 回归 |
| 6. 验收/回归测试覆盖 | R1 纯函数单测（handler/光标/失败提示/多实例）；R2 会员手册 DOM 端到端；R3 内容编辑多 tab DOM；R4 静态单一实现守卫 + 可证伪负例注入；R5 ESLint + fresh PC build；R6 文档/移动端静态断言；真实上传/文件选择由 Chromium DOM 中拦截 input/fetch 模拟 |

### 被翻转的既有断言

无。本单保留 #1927 的 `modules` 稳定引用防 regenerate 行为、ContentEdit 多 tab 隔离、uncontrolled `defaultValue` + `onChange` 写 ref（避免每键重建）、保存中 `saving` 独立状态与 loading 卸载策略；不改变任何既有断言。未选中 `contract-check` / `migration-audit` 等模块，按内联最小步骤确认无 API/DB 结构变更。

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/ui/ui.md`（在 §3.33.1 之后、`## 八、微信支付分与三档押金 UI` 之前新增 `### 3.34 PC 富文本编辑器共享组件（#3733）`）：
   - **当前状态**：核心文档只描述移动端会员中心读取 `membership_handbook` 并经 `RichContent` 渲染（L1839），未定义 PC 富文本编辑器共享契约；PC 会员手册编辑与内容编辑的重复实现已漂移。
   - **修改内容**：新增 §3.34，写明：
     - 单一实现：PC 端可插入图片的富文本编辑器唯一实现为 `frontend-pc/src/components/RichTextEditor.jsx`（配纯函数助手 `frontend-pc/src/utils/richTextEditor.js`），统一负责 Quill toolbar 配置、图片上传 handler、当前光标处 `insertEmbed`、上传失败显式提示 `图片上传失败` 与 `modules` 稳定引用（保留 #1927 防 regenerate）。
     - 复用页面：`frontend-pc/src/pages/System/MembershipHandbookPage.jsx`（`/system/membership-handbook` 会员手册编辑）与 `frontend-pc/src/pages/admin/ContentEdit.jsx`（`/system/content-edit` 内容编辑多 tab）均复用该组件；每个编辑器实例独立持有 Quill ref 与 modules，禁止页面复制 `imageHandler`、内联 `modules`/toolbar 配置或直接调用 `/upload` 图片插入逻辑。
     - 行为口径：工具栏图片按钮点击必须上传所选图片并在当前光标位置插入图片、保存后持久化；上传失败必须显式提示，不得静默无响应。
     - 简化编辑器边界：`StaffManagement.jsx` / `TechnicianProfiles.jsx` 的 `bio` 简介为无图片上传的简化 ReactQuill 使用点，不包含自定义 toolbar/handlers；如需图片上传必须迁移至 `RichTextEditor`。
   - **原因**：Issue 期望第 3 点要求同步核心文档口径；共享组件成为跨页单一 owner 后需在 UI 契约中固化，避免第三份副本再次漂移。
2. 其它核心文档核对：`docs/spec/api/api.md`（本次不新增/修改端点，仅复用 `POST /api/upload`、`GET /api/public/settings/:id`、`PUT /api/admin/content/:id`）、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/iam/iam.md`（外部 symlink 不改）、`README.md` 无冲突/无新增内容，均不改。

## 1. 实现设计（实现前锁定）

### 1.1 共享纯函数与常量（新增 `frontend-pc/src/utils/richTextEditor.js`）

- 导出 `RICH_TEXT_TOOLBAR_CONTAINER`：逐字沿用两页既有 toolbar 配置（`[{ header: [1,2,3,false] }]`、`bold/italic/underline/strike`、ordered/bullet list、align `[]`、link/image、clean）。
- 导出 `insertImageAtCursor(quill, url)`：
  - `if (!quill) return false`；
  - `const range = quill.getSelection(true)`；`const index = range?.index != null ? range.index : quill.getLength()`；
  - `quill.insertEmbed(index, 'image', url)`；`quill.setSelection(index + 1)`；返回 `true`。
- 导出 `createImageHandler({ getQuill, uploadFile, notifyError, createFileInput })`：
  - 返回的 handler **不读取任何形参**（显式忽略 Quill toolbar 传入的按钮 `value`），只从闭包 `getQuill` 获取当前组件实例的 editor；
  - 默认 `createFileInput` 使用 `document.createElement('input')`（仅浏览器调用；node 测试注入 fake）；设置 `type='file'`、`accept='image/*'`；
  - `onchange` 取 `input.files?.[0]`，无文件直接返回；有文件时 `await uploadFile(file)`：
    - 成功（`res && res.code === 20000 && res.data?.url`）：`const quill = getQuill()`；若 `!quill` → `notifyError('图片上传失败')`（不得静默 return）；否则 `insertImageAtCursor(quill, res.data.url)`；
    - 业务失败（非 20000 或缺少 url）：`notifyError((res && res.message) || '图片上传失败')`；
    - 抛异常/网络错误：`notifyError('图片上传失败')`；
  - 最后 `input.click()`。
- 导出 `createRichTextModules(deps)`：返回 `{ toolbar: { container: RICH_TEXT_TOOLBAR_CONTAINER, handlers: { image: createImageHandler(deps) } } }`（唯一 toolbar/handlers 构造点）。

### 1.2 共享组件（新增 `frontend-pc/src/components/RichTextEditor.jsx`）

- `forwardRef` 组件，props：`defaultValue = ''`、`onChange`、`placeholder`、`height = 300`、`style`、`className`。
- 组件实例内部 `const quillRef = useRef(null)`；`useImperativeHandle` 将 `getEditor: () => quillRef.current?.getEditor?.()` 暴露给可选外部 ref（仅组件内部 handler 使用该 ref，页面不需要再自管 ref）。
- `const modules = useMemo(() => createRichTextModules({ getQuill: () => quillRef.current?.getEditor?.(), uploadFile: (file) => { const formData = new FormData(); formData.append('file', file); return api.uploadFile('/upload', formData) }, notifyError: (msg) => message.error(msg) }), [])`：空依赖保证每实例 `modules` 引用稳定，父组件 re-render（如保存中 `setSaving`）不触发 ReactQuill regenerate/空白（保留 #1927）。
- 渲染 `<ReactQuill ref={quillRef} theme="snow" defaultValue={defaultValue} onChange={onChange} placeholder={placeholder} className={className} style={{ marginBottom: 12, height, ...style }} modules={modules} />`；本文件为唯一导入 `react-quill` + `react-quill/dist/quill.snow.css`（富文本编辑）与 `api.uploadFile('/upload')` 插入图片的位置；统一 placeholder/height/错误提示。
- 保持 uncontrolled `defaultValue` + `onChange`（页面把值写 ref，避免受控 value 每次按键重建，#1687）。

### 1.3 会员手册页（`frontend-pc/src/pages/System/MembershipHandbookPage.jsx`）

- 删除 `ReactQuill` / `react-quill/dist/quill.snow.css` / `useMemo` import、模块级 `imageHandler`、`quillRef`、`modules` useMemo 与内联 `modules` 对象。
- 保留 `loading`/`saving`/`initialValue`/`draftRef`、加载 `GET /api/public/settings/:id`（key=`membership_handbook`）、保存 `PUT /api/admin/content/:id`、Card 标题、加载占位、保存成功/失败文案、底部提示与 `height: 48` 垫片。
- 编辑器替换为：
  ```jsx
  <RichTextEditor
    defaultValue={initialValue}
    onChange={val => { draftRef.current = val }}
    placeholder="请输入会员规则与权益手册内容（支持富文本与图片）"
    height={420}
  />
  ```
  保存后重载/重新打开由 `initialValue` 回填（含图片 HTML）渲染。

### 1.4 内容编辑页（`frontend-pc/src/pages/admin/ContentEdit.jsx`）

- 删除 `ReactQuill` / CSS / `useMemo` import、模块级 `imageHandler`、`modulesMap` useMemo、`quillRefs` ref；保留 `KEYS` 10 项顺序、`loading`/`saving` 独立状态、`values`、`draftRefs`、加载 `GET /api/public/settings/:id`、保存 `PUT /api/admin/content/:id`、Tabs items 结构与保存按钮。
- 每个 tab 的 children 中渲染独立实例：
  ```jsx
  <RichTextEditor
    defaultValue={values[k.key] || ''}
    onChange={val => { draftRefs.current[k.key] = val }}
    placeholder={`请输入${k.title}内容`}
    height={300}
  />
  ```
  各 tab 实例自有 ref/modules，多 tab 懒挂载/保留互不串图；保存仍读取 `draftRefs.current[key] ?? values[key] ?? ''`，成功后同步 `values[key]`（#1927 R2 保留）。

### 1.5 其它 ReactQuill 使用点（核对不改）

- `StaffManagement.jsx` / `TechnicianProfiles.jsx` 的 `bio` 为简化编辑器（裸 `<ReactQuill theme="snow">`，无 `modules`/`toolbar`/`handlers`/图片上传），保留现状；`InvoiceList.jsx` 的 `/upload` 为发票图片上传，与富文本编辑器无关；不改它们的功能与界面。

### 1.6 测试与证据脚本（新增）

- `frontend-pc/tests/richTextEditor-3733.test.mjs`（node --test）：
  - `insertImageAtCursor`：selection index=5 时 `insertEmbed(5,'image',url)` + `setSelection(6)`；`getSelection` 返回 null 时回退 `getLength()`；`quill=null` 返回 false；
  - fake `createFileInput` + fake `getQuill`/`uploadFile`/`notifyError`：handler 以 toolbar `value=true` 调用仍使用绑定 ref；上传成功插入而且不调用 `notifyError`；业务失败 `{code:50000,message:'服务端拒绝'}` 调用 `notifyError('服务端拒绝')`；无 message 业务失败调用 `notifyError('图片上传失败')`；抛异常调用 `notifyError('图片上传失败')`；`getQuill` 返回 undefined 调用 `notifyError('图片上传失败')` 且不插入；两个独立 handler 绑定不同 quill 时只影响自身实例（多实例隔离）；
  - 输出 `T3733_*` tokens 与 `R1_NODE_TEST_EXIT`（由 verify runner 提取；node test 输出 token 行）。
- `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`（node --test，静态守卫）：
  - 断言共享组件/工具文件存在并导出；`MembershipHandbookPage.jsx` 与 `ContentEdit.jsx` 均 import `RichTextEditor`，不再 import `react-quill`，不含 `imageHandler`、`createImageHandler`、`insertEmbed`、`uploadFile`、`handlers:`、`modules=`/`toolbar` 容器数组；
  - 扫描 `frontend-pc/src/**/*.{js,jsx}`（排除注释不豁免实现；显式读文件）：`insertEmbed(`、`createImageHandler`、`handlers:\s*\{[\s\S]*image` 仅出现在 `frontend-pc/src/utils/richTextEditor.js`；含 ReactQuill 且带自定义 `modules`/toolbar/handlers 的文件仅 `frontend-pc/src/components/RichTextEditor.jsx`；`StaffManagement.jsx`/`TechnicianProfiles.jsx` 无 `modules`/`toolbar`/`handlers`/`imageHandler`/`uploadFile`/`insertEmbed`；
  - 负例注入：对 `MembershipHandbookPage.jsx` 源码副本注入 `const imageHandler = async () => {}` 与内联 `modules={{ toolbar: { handlers: { image: imageHandler } } }}`，同一 guard 函数必须返回 violation（`T3733_NEGATIVE_COPY_DETECTED=1`）；对 `ContentEdit.jsx` 副本注入 `api.uploadFile('/upload', ...)` + `insertEmbed` 必须返回 violation（`T3733_NEGATIVE_INLINE_MODULES_DETECTED=1`）。
- `scripts/verify-3733-ui.mjs`（esbuild + headless Chromium，复用 `scripts/verify-3724-ui.mjs` 的 esbuild bundle / `findChrome` / `runChromium` / fetch mock 模式；Chromium 缺失 `exit 2` 不得 SKIP）：
  - 场景 `handbook`：mock `GET /api/public/settings/:id`（key=`membership_handbook`）返回 `{code:20000,data:{value:'<p>初始内容</p>'}}`、`POST /api/upload` 返回 `{code:20000,data:{url:'/uploads/3733-hb.png'}}`、`PUT /api/admin/content/:id`（key=`membership_handbook`）记录 body；render `MembershipHandbookPage`；点击 `.ql-image` 按钮并捕获 handler 创建的 `<input type=file>`，用 `DataTransfer` 注入 `File` 后派发 `change`；断言 `.ql-editor img[src="/uploads/3733-hb.png"]` 出现；点击「保存」断言 PUT body 含 `<img src="/uploads/3733-hb.png">`、保存中/保存后编辑器不空白；卸载后以记录到的保存值重新挂载（GET 返回保存值）断言图片仍渲染；再触发一次上传失败（mock 返回 `{code:50000,message:'图片上传失败'}`）断言 `.ant-message` 出现 `图片上传失败` 且图片数量不增加；输出 `UI3733_HANDBOOK_*` tokens。
  - 场景 `content`：mock 10 个 setting GET（`contact_us`、`cooperation` 有初始内容）、`POST /api/upload` 依次返回 `/uploads/3733-a.png`、`/uploads/3733-b.png`，`PUT /api/admin/content/:id` 记录 body；render `ContentEdit`；在首 tab（`contact_us`）点击图片按钮注入文件 A 断言该 tab 编辑器出现 A 图；切到第二 tab（`cooperation`）断言该编辑器插入前无 A 图；在其图片按钮注入文件 B 断言出现 B 图且首 tab 仍只含 A 图（互不串图）；分别保存第二 tab 与首 tab，断言 `PUT /api/admin/content/:id`（key=`cooperation`）body 含 B 图不含 A 图、`PUT /api/admin/content/:id`（key=`contact_us`）body 含 A 图不含 B 图；保存 re-render 后编辑器不空白；再触发上传失败断言 toast `图片上传失败` 且不新增图片；输出 `UI3733_CONTENT_*` tokens。
- `scripts/verify-3733.sh`（证据 runner，复用 `scripts/verify-lib.sh` 与 `scripts/verify-3724.sh` 结构）：
  - `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3733`；末行 `verify_lib_finish 3733` 对账；支持 `r1|r2|r3|r4|r5|r6|all`；重命令（node --test、node UI、eslint、npm run build）经 `heavy-run.sh --scope host` 单条持锁；dirty 统计排除 `docs/evidence/3733` 与 `tmp`；
  - `r1`：`cd frontend-pc && node --test tests/richTextEditor-3733.test.mjs`，提取 R1 tokens + `R1_NODE_TEST_EXIT=0` → `docs/evidence/3733/R1-richtext-helper-unit.txt`；
  - `r2`：`node scripts/verify-3733-ui.mjs handbook`（经 heavy），提取 `UI3733_HANDBOOK_*` + `UI3733_NO_JS_ERRORS=1` + `R2_UI_EXIT=0` → `docs/evidence/3733/R2-handbook-dom.txt`；
  - `r3`：`node scripts/verify-3733-ui.mjs content`（经 heavy），提取 `UI3733_CONTENT_*` + `UI3733_CONTENT_NO_JS_ERRORS=1` + `R3_UI_EXIT=0` → `docs/evidence/3733/R3-content-tabs-dom.txt`；
  - `r4`：`cd frontend-pc && node --test tests/richTextEditorSingleSource-3733.test.mjs`，提取 R4 tokens + `R4_NODE_TEST_EXIT=0` → `docs/evidence/3733/R4-single-source-guard.txt`；
  - `r5`：`cd frontend-pc && heavy ./node_modules/.bin/eslint src/utils/richTextEditor.js src/components/RichTextEditor.jsx src/pages/System/MembershipHandbookPage.jsx src/pages/admin/ContentEdit.jsx`（统计 no-undef 错误数 0）+ `heavy npm run build`（fresh build），输出 `T3733_PC_ESLINT_EXIT=0`、`T3733_PC_ESLINT_UNDEF=0`、`T3733_PC_BUILD_EXIT=0`、`R5_CMD_EXIT=0` → `docs/evidence/3733/R5-pc-lint-build.txt`；
  - `r6`：`grep -F` 断言 `docs/spec/ui/ui.md` 含 `frontend-pc/src/components/RichTextEditor.jsx`、`` `/system/membership-handbook` 会员手册编辑 ``、`` `/system/content-edit` 内容编辑 ``、`禁止页面复制 \`imageHandler\`、内联 \`modules\`/toolbar 配置`；断言 `frontend-mobile/src/pages/MembershipCenter.jsx` 仍含 `<RichContent html={handbookHtml} />`；输出 5 个 `DOC3733_*` token + `R6_DOCS_EXIT=0` → `docs/evidence/3733/R6-docs-static.txt`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享富文本纯函数单测（handler 忽略 toolbar value、光标插入、失败提示、多实例隔离） | `frontend-pc/src/utils/richTextEditor.js` / `frontend-pc/tests/richTextEditor-3733.test.mjs` | `bash scripts/verify-3733.sh r1`（node --test） | toolbar handler 以 `true` 调用；selection 有/无；上传成功/业务失败/抛异常/quill 缺失；双实例 | PC Node 单元测试 | 全部断言成立，单测 exit 0；无静默返回 | `docs/evidence/3733/R1-richtext-helper-unit.txt` |
| R2 会员手册编辑 DOM 端到端：插入图片、保存持久化、重载仍渲染、失败显式 toast、保存不空白 | `frontend-pc/src/components/RichTextEditor.jsx` / `frontend-pc/src/pages/System/MembershipHandbookPage.jsx` / `scripts/verify-3733-ui.mjs` | `bash scripts/verify-3733.sh r2`（esbuild + headless Chromium 真实 DOM） | `/system/membership-handbook` 加载 → 图片按钮选文件上传成功 → 保存 → 重挂载；上传失败场景 | PC Chromium DOM 渲染 | 图片插入 `.ql-editor`、PUT body 含图片 URL、重载仍显示图片、失败出现 `图片上传失败` toast、保存中不空白、无 JS 错误 | `docs/evidence/3733/R2-handbook-dom.txt` |
| R3 内容编辑多 tab DOM 隔离：A/B 各自插图不串、保存各自 key、失败显式 toast、保存不空白 | `frontend-pc/src/pages/admin/ContentEdit.jsx` / `frontend-pc/src/components/RichTextEditor.jsx` / `scripts/verify-3733-ui.mjs` | `bash scripts/verify-3733.sh r3`（esbuild + headless Chromium 真实 DOM） | `/system/content-edit` 多 tab 挂载 → tab A 插图 → 切 tab B 检查干净并插图 → 各自保存；失败场景 | PC Chromium DOM 渲染 | tab A 仅含 A 图、tab B 插入前干净且仅含 B 图、PUT key/body 对应正确、保存后不空白、失败 toast、无 JS 错误 | `docs/evidence/3733/R3-content-tabs-dom.txt` |
| R4 静态单一实现守卫：仅共享组件/工具实现图片上传富文本、两处复用、负例注入可判红 | `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs` / `frontend-pc/src/components/RichTextEditor.jsx` | `bash scripts/verify-3733.sh r4`（node --test 源码扫描） | 扫描 `frontend-pc/src` 全部 JS/JSX；注入复制 `imageHandler`/内联 `modules` 负例 | PC Node 静态守卫 | 共享实现唯一、两处无重复 handler/inline modules、简化 bio 编辑器已审计、负例注入均被检出 | `docs/evidence/3733/R4-single-source-guard.txt` |
| R5 PC ESLint（no-undef=0）+ fresh build 回归 | `frontend-pc/src/components/RichTextEditor.jsx` / `frontend-pc/src/utils/richTextEditor.js` / `frontend-pc/src/pages/admin/ContentEdit.jsx` | `bash scripts/verify-3733.sh r5`（eslint + npm run build 经 heavy） | 修改后干净工作树 | PC 构建/静态检查 | ESLint exit 0 且 no-undef 为 0；fresh `npm run build` exit 0 | `docs/evidence/3733/R5-pc-lint-build.txt` |
| R6 文档口径同步 + 移动端 RichContent 入口静态回归 | `docs/spec/ui/ui.md` / `scripts/verify-3733.sh` | `bash scripts/verify-3733.sh r6`（grep -F 静态断言） | 文档新增 §3.34；移动端会员中心文件未改 | 文档/静态 | 文档 4 个关键口径命中；移动端 `<RichContent html={handbookHtml} />` 仍存在；grep exit 0 | `docs/evidence/3733/R6-docs-static.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | unit | node --test 纯函数行为断言（非 UI 渲染） |
| R2 | render | esbuild + headless Chromium 真实 DOM 渲染与交互（`DOM` 断言） |
| R3 | render | esbuild + headless Chromium 多 tab 真实 DOM 渲染与交互（`DOM` 断言） |
| R4 | static | node --test 源码结构断言 + 可证伪负例注入（静态守卫；R4 非 UI 运行时行） |
| R5 | build | ESLint + fresh Vite build 回归 |
| R6 | static | 核心文档 grep -F 静态断言 + 移动端入口静态回归 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | fake quill `{getSelection:()=>({index:5}), insertEmbed, setSelection, getLength}`；fake input 带 `files=[File('a.png')]`；uploadFile 成功/失败/抛异常；两个独立 handler/ref | `bash scripts/verify-3733.sh r1` | `docs/evidence/3733/R1-richtext-helper-unit.txt`（文本 token + RESULT） |
| R2 | Chromium mock：GET settings → `<p>初始内容</p>`；POST `/api/upload` → `{code:20000,data:{url:'/uploads/3733-hb.png'}}`；PUT 记录保存值；失败响应模拟 | `bash scripts/verify-3733.sh r2` | `docs/evidence/3733/R2-handbook-dom.txt`（DOM token + RESULT） |
| R3 | Chromium mock：10 个 setting key（`contact_us`/`cooperation` 有初值）；上传依次返回 A/B 图片；PUT 记录 key/body；失败响应模拟 | `bash scripts/verify-3733.sh r3` | `docs/evidence/3733/R3-content-tabs-dom.txt`（DOM token + RESULT） |
| R4 | 当前工作树 `frontend-pc/src` 真实源文件 + 注入复制 handler/内联 modules 的负例副本 | `bash scripts/verify-3733.sh r4` | `docs/evidence/3733/R4-single-source-guard.txt`（静态 token + RESULT） |
| R5 | 修改后的 PC 工作树（干净，fix commit 后） | `bash scripts/verify-3733.sh r5` | `docs/evidence/3733/R5-pc-lint-build.txt`（命令日志 token + RESULT） |
| R6 | 修改后的 `docs/spec/ui/ui.md` §3.34 + 未改动的 `frontend-mobile/src/pages/MembershipCenter.jsx` | `bash scripts/verify-3733.sh r6` | `docs/evidence/3733/R6-docs-static.txt`（grep token + RESULT） |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3733`；dirty 排除 `docs/evidence/3733` 与 `tmp`）。
- row count：6 条矩阵行与 6 条合同行一一对应；每条产物恰好 1 个 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于期望值；runner 自检结论必须为 `RESULT: PASS`，任何 `FAIL` / `ERROR` / `MISMATCH` / `ANOMALY` 结论行出现即该行失败。
- ID set：R1–R6 与合同 token 集合逐字一致；R1 含 `T3733_HANDLER_IGNORES_TOOLBAR_VALUE=1`、`T3733_CURSOR_INSERT_AT_SELECTION=1`、`T3733_CURSOR_FALLBACK_END=1`、`T3733_UPLOAD_SUCCESS_NO_ERROR=1`、`T3733_UPLOAD_FAIL_MESSAGE=1`、`T3733_UPLOAD_FAIL_DEFAULT=1`、`T3733_UPLOAD_THROW_DEFAULT=1`、`T3733_EDITOR_MISSING_TOAST=1`、`T3733_MULTI_INSTANCE_ISOLATED=1`、`R1_NODE_TEST_EXIT=0`；R2/R3/R4/R5/R6 见合同行期望值（禁止增删/改名）。
- language：用户可见文案保持中文逐字（`图片上传失败` / `会员手册已保存` / `保存失败` / `加载会员手册失败` / `内容编辑` / `保存`）；文档断言使用原词 `RichTextEditor.jsx`、`/system/membership-handbook`、`/system/content-edit`、`imageHandler`、`modules`、`RichContent`。
- derived values：光标索引 `insertEmbed(index)` 与 `setSelection(index+1)` 精确值（5/6 与 `getLength` 回退）；多实例只调用对应 quill 的 `insertEmbed`；PUT body 中图片 URL 精确匹配期望串；ESLint no-undef 计数为 0；布尔 token 仅 1。
- provenance：全部产物在 fix commit 之后、干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit、`build` 含 commit 短码；`checks_applied` 含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`；`docs/evidence/3733/plan.md` 与 Accepted Plan 评论一致。
- negative：R1 反例（不忽略 toolbar value / 静默 missing editor / 失败不 toast / 串实例）使对应 token 归零即 FAIL；R2/R3 反例（图片未插入、保存 PUT 缺图、重载丢失、失败无 toast、保存后空白、tab 串图、JS 错误）使对应 token 归零即 FAIL；R4 反例（复制 handler 或内联 modules 未被检出）使对应 token 归零即 FAIL；R5/R6 反例（eslint/no-undef 非 0、build 非 0、文档/移动端静态断言缺失）使对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3733.sh r1` | `docs/evidence/3733/R1-richtext-helper-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3733_HANDLER_IGNORES_TOOLBAR_VALUE=1` `T3733_CURSOR_INSERT_AT_SELECTION=1` `T3733_CURSOR_FALLBACK_END=1` `T3733_UPLOAD_SUCCESS_NO_ERROR=1` `T3733_UPLOAD_FAIL_MESSAGE=1` `T3733_UPLOAD_FAIL_DEFAULT=1` `T3733_UPLOAD_THROW_DEFAULT=1` `T3733_EDITOR_MISSING_TOAST=1` `T3733_MULTI_INSTANCE_ISOLATED=1` `R1_NODE_TEST_EXIT=0` | 同左 | 对应 token 归零（不忽略 toolbar value、光标不按 selection、失败静默、串实例、自检 FAIL/ERROR/MISMATCH/ANOMALY）→ FAIL | dev |
| R2 | `bash scripts/verify-3733.sh r2` | `docs/evidence/3733/R2-handbook-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI3733_HANDBOOK_LOAD_RENDER=1` `UI3733_HANDBOOK_IMAGE_INSERTED=1` `UI3733_HANDBOOK_SAVE_PUT_HAS_IMAGE=1` `UI3733_HANDBOOK_RELOAD_RENDER_IMAGE=1` `UI3733_HANDBOOK_UPLOAD_FAIL_TOAST=1` `UI3733_HANDBOOK_SAVING_NO_BLANK=1` `UI3733_NO_JS_ERRORS=1` `R2_UI_EXIT=0` | 同左 | 图片未插入/未持久化/重载丢失/失败无 toast/保存后空白/JS 错误/Chromium 缺失或自检异常 → 对应 token 归零即 FAIL | dev |
| R3 | `bash scripts/verify-3733.sh r3` | `docs/evidence/3733/R3-content-tabs-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI3733_CONTENT_TAB_A_IMAGE=1` `UI3733_CONTENT_TAB_B_CLEAN_BEFORE_INSERT=1` `UI3733_CONTENT_TAB_B_IMAGE=1` `UI3733_CONTENT_TAB_A_ISOLATED=1` `UI3733_CONTENT_SAVE_A_PUT_KEY=1` `UI3733_CONTENT_SAVE_B_PUT_KEY=1` `UI3733_CONTENT_UPLOAD_FAIL_TOAST=1` `UI3733_CONTENT_SAVE_NO_BLANK=1` `UI3733_CONTENT_NO_JS_ERRORS=1` `R3_UI_EXIT=0` | 同左 | tab 串图/保存 key 或 body 错/失败无 toast/保存后空白/JS 错误/Chromium 缺失或自检异常 → 对应 token 归零即 FAIL | dev |
| R4 | `bash scripts/verify-3733.sh r4` | `docs/evidence/3733/R4-single-source-guard.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3733_SHARED_COMPONENT_EXISTS=1` `T3733_PAGES_USE_SHARED_COMPONENT=1` `T3733_PAGES_NO_DUPLICATE_HANDLER=1` `T3733_PAGES_NO_INLINE_MODULES=1` `T3733_NO_THIRD_COPY=1` `T3733_SIMPLE_EDITORS_AUDITED=1` `T3733_NEGATIVE_COPY_DETECTED=1` `T3733_NEGATIVE_INLINE_MODULES_DETECTED=1` `R4_NODE_TEST_EXIT=0` | 同左 | 页面仍有副本/第三份副本存在/负例注入未判红/自检异常 → 对应 token 归零即 FAIL | dev |
| R5 | `bash scripts/verify-3733.sh r5` | `docs/evidence/3733/R5-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3733_PC_ESLINT_EXIT=0` `T3733_PC_ESLINT_UNDEF=0` `T3733_PC_BUILD_EXIT=0` `R5_CMD_EXIT=0` | 同左 | ESLint 非 0 或 no-undef 非零、fresh build 非 0、命令非 0、自检异常 → 对应 token 归零即 FAIL | dev |
| R6 | `bash scripts/verify-3733.sh r6` | `docs/evidence/3733/R6-docs-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC3733_SHARED_COMPONENT=1` `DOC3733_HANDBOOK_REUSE=1` `DOC3733_CONTENT_REUSE=1` `DOC3733_NO_DUPLICATE_RULE=1` `DOC3733_MOBILE_RICHCONTENT=1` `R6_DOCS_EXIT=0` | 同左 | 文档缺任一共享口径、移动端 RichContent 入口缺失、grep 失败、自检异常 → 对应 token 归零即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3733/R1-richtext-helper-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3733/R2-handbook-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3733/R3-content-tabs-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3733/R4-single-source-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3733/R5-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3733/R6-docs-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 会员手册点击图片按钮、上传成功但编辑区无图片且无报错 | Quill toolbar 调用自定义 image handler，首参传入按钮 value `true`；handler 把首参当 `quillRef` 访问 `.current` 得到 undefined 后静默 return | #1927 重构把 `imageHandler` 改成 `(quillRef)` 模块级函数，MembershipHandbookPage JSX 漏改 `modules` 使用而继续内联 `handlers: { image: imageHandler }` | 既有 #1927 无渲染/交互测试，未覆盖图片按钮点击 → handler 入参/ref 行为；无组件级 DOM 证据 | ContentEdit.jsx 同构 imageHandler/module/quillRef 逻辑（该页接入了 modulesMap 才未暴露） | `utils/richTextEditor.js::createImageHandler` 显式忽略形参、闭包绑定实例 `getQuill`；`RichTextEditor.jsx` 接入稳定 modules | R1 `T3733_HANDLER_IGNORES_TOOLBAR_VALUE=1`；R2 `UI3733_HANDBOOK_IMAGE_INSERTED=1`（旧实现得 0） | 单一共享组件 + R4 静态守卫禁止页面复制 handler/内联 modules |
| 上传失败或编辑器未就绪时用户看不到任何提示 | 上传返回非 20000/缺 url、fetch 抛错或 `getQuill()` 为空 | 原实现失败分支 `if (!quill) return` 静默返回；页面无统一错误提示契约 | 既有测试无失败路径 toast/DOM 断言 | 两页面各自 catch 只写 `message.error('图片上传失败')`，missing quill 分支静默 | `createImageHandler` 所有失败分支调用 `notifyError`（业务 message 或默认 `图片上传失败`）；`RichTextEditor` 注入 `message.error` | R1 `T3733_UPLOAD_FAIL_MESSAGE=1`/`DEFAULT=1`/`THROW_DEFAULT=1`/`EDITOR_MISSING_TOAST=1`；R2/R3 失败 toast token | 计划强制负例断言，不接受静默返回 |
| 图片插入位置错误或光标不前进 | 编辑器 selection 为空或插入后未移动光标 | 原逻辑虽取 `getSelection(true)` 但无单元测试锁定 index/fallback/setSelection | 既有测试未断言 insertEmbed 参数与 setSelection | 两页复制同一段 selection/insertEmbed 代码 | `insertImageAtCursor` 纯函数统一处理 `range?.index` 与 `getLength()` 回退、`setSelection(index+1)` | R1 `T3733_CURSOR_INSERT_AT_SELECTION=1`/`T3733_CURSOR_FALLBACK_END=1` | 纯函数抽取 + node --test 精确断言参数 |
| 内容编辑多 tab 图片串到其它 tab / 保存写错 key | AntD Tabs 懒挂载并保留多个编辑器实例；共享单一 ref/modules 会指向最后挂载实例 | 抽取共享组件时若仍共享 ref map 或 modules 实例，会复现 #1687 串 tab 缺陷 | 既有 #1687/#1927 无多 tab 图片 DOM 回归测试 | MembershipHandbookPage 单实例与 ContentEdit 多实例共享同一 handler 工厂 | 每个 `<RichTextEditor>` 实例内部自有 `useRef` + `useMemo` 稳定 modules；ContentEdit 每 tab 独立实例 | R3 `UI3733_CONTENT_TAB_A_ISOLATED=1`、`UI3733_CONTENT_SAVE_A_PUT_KEY=1`、`UI3733_CONTENT_SAVE_B_PUT_KEY=1` | R3 真实多 tab DOM fixture 锁定隔离与保存 key |
| 保存/父组件重渲染后 ReactQuill 整片空白或内容回退 | 父组件 setSaving 重渲染时传入新 `modules` 对象/新函数引用触发 ReactQuill dirtyProp regenerate | react-quill@2.0.0 将 `modules` 列为 dirtyProp，`isEqual` 对函数仅引用相等；新对象触发重建且 destroyEditor 不置空 this.editor | #1927 修复后无 DOM 回归断言防止后续重构再次引入新 modules | 两页面 modules 对象构造各自维护，易再次漂移 | `RichTextEditor` 内 `useMemo(..., [])` 每实例稳定 modules；页面不再自己构造 modules | R2 `UI3733_HANDBOOK_SAVING_NO_BLANK=1`；R3 `UI3733_CONTENT_SAVE_NO_BLANK=1` | R2/R3 保存交互 DOM 断言 + R4 禁止页面内联 modules |
| 页面再次复制出第三份 imageHandler/toolbar 实现 | 新页面/后续修复直接复制 `imageHandler` 或内联 `modules` | 缺少静态守卫，同功能复用原则仅靠人工审查；#1927 已验证漂移成本 | 无扫描 `frontend-pc/src` 重复实现的测试 | 其它 ReactQuill 使用点（StaffManagement/TechnicianProfiles）可能被复制 | 共享 `RichTextEditor` + `utils/richTextEditor.js` 单一 owner；R4 全 src 静态守卫 + 负例注入 | R4 `T3733_NO_THIRD_COPY=1`、`T3733_NEGATIVE_COPY_DETECTED=1`、`T3733_NEGATIVE_INLINE_MODULES_DETECTED=1` | 静态守卫阻止通过复制产生独立实现；简化编辑器审计登记 |
| 简化 bio 编辑器被误改或悄悄复制上传/工具栏逻辑 | 抽取共享组件时顺手替换 StaffManagement/TechnicianProfiles 或复制 toolbar 到这些页面 | 两页使用 AntD Form.Item 非受控绑定，并非图片上传编辑器；Issue 允许保留轻量用法但禁止复制上传/工具栏 | 既有表单 bio 测试未覆盖 ReactQuill toolbar 结构 | StaffManagement.jsx / TechnicianProfiles.jsx | 保持现状不改；R4 断言两页无 `modules`/`toolbar`/`handlers`/`imageHandler`/`uploadFile`/`insertEmbed` | R4 `T3733_SIMPLE_EDITORS_AUDITED=1` | 计划 Out of Scope 明确不改并纳入静态守卫 |
| 保存后重新打开图片丢失或移动端会员中心不渲染图片 | 保存只写文本未带图片 HTML、或移动端渲染链被误改 | 页面保存依赖 `draftRef` 是否在 Quill text-change 后更新；移动端依赖 `RichContent` | 既有 #1830 无 PC → 移动端渲染回归测试 | MembershipHandbookPage 与 ContentEdit 的 `onChange` 写 ref 链路 | 共享组件透传 `onChange` 保持 draftRef 更新；不移除移动端 `RichContent` 入口；R2 重挂载 + R6 静态断言 | R2 `UI3733_HANDBOOK_SAVE_PUT_HAS_IMAGE=1`、`UI3733_HANDBOOK_RELOAD_RENDER_IMAGE=1`；R6 `DOC3733_MOBILE_RICHCONTENT=1` | R2 DOM 端到端保存/重载 + R6 移动端入口回归静态断言 |
| 文档未固化共享契约导致后续再漂移 | 代码已收敛但 `docs/spec/ui/ui.md` 无共享组件口径 | 核心文档只写移动端会员中心渲染，PC 富文本编辑器缺少单一 owner 契约 | 无文档静态断言 | 其它共享控件（PhotoUploader / CreateTechnicianModal）已有文档 owner 约定 | Core Update 先更新 `docs/spec/ui/ui.md` §3.34；R6 grep -F 断言 | R6 `DOC3733_SHARED_COMPONENT=1`、`DOC3733_HANDBOOK_REUSE=1`、`DOC3733_CONTENT_REUSE=1`、`DOC3733_NO_DUPLICATE_RULE=1` | 文档 + 静态守卫双保险 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3733 正文（现象、直接根因、系统性重复与验收口径）；② 两页现状 `frontend-pc/src/pages/System/MembershipHandbookPage.jsx:4-31,49-63,105-126`、`frontend-pc/src/pages/admin/ContentEdit.jsx:4-5,27-47,70-155`；③ Quill toolbar 调用约定 `frontend-pc/node_modules/quill/modules/toolbar.js` 与 `react-quill/lib/index.js`（dirtyProps 含 `modules`，handler 首参为 value）；④ 其它 ReactQuill 使用点 `StaffManagement.jsx:1056-1057`、`TechnicianProfiles.jsx:221-222`、`InvoiceList.jsx:81`；⑤ 上传/设置接口 `frontend-pc/src/services/api.js:408-409`、`backend/main.go:225,759,934`；⑥ 移动端渲染 `frontend-mobile/src/pages/MembershipCenter.jsx:8,286`、`frontend-mobile/src/utils/content.js:10`；⑦ 既有测试/证据模式 `scripts/verify-3724-ui.mjs`、`scripts/verify-3724.sh`、`scripts/verify-lib.sh`；⑧ 核心文档 `docs/spec/ui/ui.md:1839` 与 `AGENTS.md` `## Core Documents`。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认基线与计划行号/结构一致；若其它并发合并使页面结构/行号变化，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore` 更新计划，不静默改范围。`git grep -n "imageHandler\|insertEmbed\|react-quill/dist/quill.snow.css" -- frontend-pc/src` 确认重复点仅两页（实现前）且实现后仅共享组件/工具。
- **Fixture → 状态 → 期望值推演**：R1 fake input + fake quill：`getSelection→{index:5}` ⇒ `insertEmbed(5,'image',url)` + `setSelection(6)`；`getSelection→null` ⇒ index=`getLength()`；业务失败 message 优先；异常/missing editor 默认 `图片上传失败`；双实例调用只命中绑定 quill。R2 mock：初值 `<p>初始内容</p>` → 上传成功 `/uploads/3733-hb.png` → 保存 body 含 `<img src="/uploads/3733-hb.png">` → 重挂载 GET 返回保存值 → 图片仍在；失败响应 → toast `图片上传失败`。R3 mock：`contact_us` / `cooperation` 独立初值；上传 A/B 返回不同 URL → tab A 仅 A、tab B 插入前无 A、插入后仅 B；保存 key/body 与 tab 对应。R4 当前树满足守卫；负例注入必红。R5 ESLint/build exit 0。R6 文档与移动端静态命中。
- **损坏输入拒绝规则**：文件选择取消（`input.files` 为空）直接返回不发请求；上传响应缺 `data.url` 或非 20000 视为失败并显式提示；上传抛异常/网络失败捕获后提示，不静默；`getQuill()` 缺失显式提示且不调用 `insertEmbed`；`uploadFile` 只接受当前实例 editor，不跨实例 fallback。
- **工具盲区与替代**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check.sh`/`plan-lint.sh`）；R1/R4 node --test 纯函数与静态扫描无法覆盖浏览器 DOM 交互 → R2/R3 用 esbuild + headless Chromium 真实渲染并拦截 file input/fetch；Chromium 缺失按 exit 2 判 FAIL 不 SKIP；无 jsdom/vitest 依赖，不新增测试框架。移动端真机/前台会员中心视觉为既有实现，不改代码，R6 静态锁定渲染入口（不替代人工验收；本单未触发人工/部署侧行）。
- **端点表与契约核对**：本单不新增/修改后端路由或 API 契约；既有端点（`bash scripts/api-endpoint-check.sh --extract` 可复现）：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/upload` | `backend/main.go:759` | 复用既有图片上传，返回 `data.url`，不改契约 |
| `GET /api/public/settings/:id` | `backend/main.go:225` | 复用既有公开设置读取（`membership_handbook` / 10 个内容 key），不改契约 |
| `PUT /api/admin/content/:id` | `backend/main.go:934` | 复用既有内容 upsert，不改契约 |

- **测试夹具契约**：本单不改 Go 测试与 `backend/handlers/*_test.go`；`scripts/check-test-fixtures.sh` 不适用；node 测试均为纯函数/静态扫描，无 DB 连接或清表。
- **执行顺序**：先改 `docs/spec/ui/ui.md`（Core Update）→ 新增 `frontend-pc/src/utils/richTextEditor.js` → 新增 `frontend-pc/src/components/RichTextEditor.jsx` → 改 `MembershipHandbookPage.jsx` → 改 `ContentEdit.jsx` → 新增两个 node 测试 → 新增 `scripts/verify-3733-ui.mjs` → 新增 `scripts/verify-3733.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3733.sh all` → 生成 `docs/evidence/3733/plan.md` / `evidence.json` / `pre-ready-3733.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 共享单一 owner：`frontend-pc/src/components/RichTextEditor.jsx` + `frontend-pc/src/utils/richTextEditor.js` 为 PC 可插图富文本唯一实现；两页面只 import 复用，禁止复制 `imageHandler`/内联 `modules`/toolbar | Architect（依据 Issue 期望 1/2 与验收架构约束） | 已锁定：R4 全部 guard tokens + 负例注入 tokens | 阻塞实现；出现第三份实现即 FAIL |
| D2 handler 语义：忽略 toolbar 首参，闭包绑定当前实例 `getQuill()`；光标位置按 `getSelection(true).index`（空则 `getLength()`）插入并 `setSelection(index+1)`；失败/异常/editor 缺失均显式 `notifyError`（默认 `图片上传失败`） | Architect（依据 Issue 直接根因与验收失败提示） | 已锁定：R1 tokens + R2/R3 失败 toast tokens | 阻塞实现；静默返回或传参当 ref 即 FAIL |
| D3 稳定 modules 与多实例隔离：每组件实例内部 `useRef` + `useMemo(..., [])` 构造 modules；ContentEdit 每 tab 独立实例，无共享 ref map；保留 #1927 防 regenerate 与 `saving` 独立状态 | Architect（依据 #1927/#1687 既有约束与 Issue 验收回归） | 已锁定：R2 `SAVING_NO_BLANK`/R3 隔离与保存 tokens | 阻塞实现；重渲染空白或串 tab 即 FAIL |
| D4 简化 bio 编辑器边界：`StaffManagement.jsx` / `TechnicianProfiles.jsx` 保留裸 ReactQuill（无 toolbar/modules/handlers/图片上传），不改行为；R4 锁定其不得新增复制实现；`InvoiceList.jsx` 非富文本不改 | Architect（依据 Issue 第 2 点「无图片上传的简化编辑器可保留轻量封装」） | 已锁定：R4 `T3733_SIMPLE_EDITORS_AUDITED=1`、Out of Scope 明确列不改 | 阻塞实现；误改这些页面或复制 toolbar 即 FAIL |
| D5 Core Update 先文档后代码：`docs/spec/ui/ui.md` 新增 §3.34 固化共享组件/两页复用/禁复制/失败提示；R6 grep -F 断言 | Architect（依据 Issue 第 3 点与 AGENTS Core Documents） | 已锁定：R6 全部 tokens | 阻塞实现；文档缺项即 FAIL |
| D6 证据/测试边界：R1 纯函数 node --test；R2/R3 esbuild + headless Chromium 真实 DOM；R4 静态守卫 + 负例注入；R5 ESLint + fresh build；R6 文档/移动端静态；不跑全量套件、不改后端/DB、不新增测试框架 | Architect | 已锁定：Evidence Contract R1–R6 行 | 行命令漂移/替代证据即 FAIL |
| D7 selector 告警：`status:todo` / `size:M` 为 `WARN:CHECK_UNKNOWN_TAG`（非 checks 模块），`WARN:CHECK_CAP` 丢弃模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`；`frontend-diag` 已读——本单根因已由源码/库行为确证，不追加 console 诊断迭代 | Architect | 已锁定：计划首部 selector 记录 | 无 |
| D8 工作量与标签：`Size: M`（5 个实现/文档文件 + 3 个测试/脚本文件 + 6 条证据合同 + plan/evidence/pre-ready）；`accept` 按 `size:M` 记录 | Architect | 已锁定：`### Workload` 写 `Size: M` | `accept` 拒绝/更新标签 |
| D9 UI 行的 `evidence_type` 与豁免：R2/R3 使用 DOM 渲染证据（含 `DOM` token），不需要 static 豁免；R4/R6 非 UI 运行时行，使用静态断言 | Architect | 已锁定：`### Evidence Types` + 合同断言列 | 缺 render token 且无豁免 → plan-lint FAIL |

## Out of Scope

- 不修改后端 API/路由/权限/模型/数据库/迁移（既有 `POST /api/upload`、`GET /api/public/settings/:id`、`PUT /api/admin/content/:id` 契约不变）；不新增图片压缩/裁剪/进度条等能力。
- 不修改 `StaffManagement.jsx` 与 `TechnicianProfiles.jsx` 的 `bio` 简化编辑器行为/表单绑定/样式；不修改 `InvoiceList.jsx` 的发票上传；若未来需要图片上传另立 Issue 迁移到 `RichTextEditor`。
- 不修改移动端 `frontend-mobile/src/pages/MembershipCenter.jsx`、`RichContent.jsx`、`normalizeContentUrls` 与 `docs/cases/h5-weapp-differences.md`（无新增跨端差异）；不改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`README.md`。
- 不改变 `ContentEdit` 10 个 key 顺序/标题/保存文案、会员手册存储 key/回退默认文案；不改变 `loading` 卸载策略与 `saving` 独立状态；不新增受控 value 模式（保留 uncontrolled 防重建）。
- 不引入 jest/vitest/jsdom 等新依赖；不运行全量后端/前端测试套件作为行级证据（批次 gate 承担）；不执行预生产部署/数据操作；不处理与本单无关的其它页面重构。

### Workload

- Size: M
- Basis: 5 个产品/文档文件（新增 `utils/richTextEditor.js`、`components/RichTextEditor.jsx`，改 `MembershipHandbookPage.jsx`、`ContentEdit.jsx`、`docs/spec/ui/ui.md`）+ 2 个 node 测试 + 1 个 esbuild/Chromium DOM 脚本 + 1 个证据 runner（6 行合同/6 个产物）+ plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增依赖
- Confidence: high

### Files（变更文件清单）

实现与文档：

- `frontend-pc/src/utils/richTextEditor.js`
- `frontend-pc/src/components/RichTextEditor.jsx`
- `frontend-pc/src/pages/System/MembershipHandbookPage.jsx`
- `frontend-pc/src/pages/admin/ContentEdit.jsx`
- `docs/spec/ui/ui.md`

测试与证据脚本：

- `frontend-pc/tests/richTextEditor-3733.test.mjs`
- `frontend-pc/tests/richTextEditorSingleSource-3733.test.mjs`
- `scripts/verify-3733-ui.mjs`
- `scripts/verify-3733.sh`

证据产物与计划/门禁文件：

- `docs/evidence/3733/plan.md`
- `docs/evidence/3733/R1-richtext-helper-unit.txt`
- `docs/evidence/3733/R2-handbook-dom.txt`
- `docs/evidence/3733/R3-content-tabs-dom.txt`
- `docs/evidence/3733/R4-single-source-guard.txt`
- `docs/evidence/3733/R5-pc-lint-build.txt`
- `docs/evidence/3733/R6-docs-static.txt`
- `docs/evidence/3733/evidence.json`
- `docs/evidence/3733/pre-ready-3733.json`

*Model: deepseek/deepseek-flash*

