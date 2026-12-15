## Accepted Plan (Rev 2)

Issue: #3530 — [Bug][H5] 个人资料页打开崩溃：TypeError: useDidShow is not a function（EditProfile 从 @tarojs/taro 导入）

Checks-Index: v1

Tags: bug, mobile, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug,mobile,frontend,H5,size:S" --files "frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/scripts/page-smoke/edit-profile-did-show-3530.test.jsx,scripts/verify-3530.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG mobile`、`WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG H5`、`WARN:CHECK_UNKNOWN_TAG size:S`：非 selector 索引特征标签；状态/规模标签已在 `## Decision Lock` 登记，不静默忽略。
> - 已选中但触发器不匹配：
>   `SKIP:CHECK_TRIGGER_NOT_MATCHED api-path-check`（本单不改任何 API 路径/参数/请求体；`EditProfile` 既有 `/api/users/me` GET/PUT 调用保持原样，无新增 double-join；R2 只做源码导入可达性扫描）、
>   `frontend-diag` 已按 Direct-fix shortcut 执行：Owner 给出明确 Console 错误 `TypeError: pk.useDidShow is not a function` + `EditProfile` 文件；直接定位 H5 `@tarojs/taro` 缺少 `useDidShow` 与错误导入源，不做额外诊断日志迭代。
> - 未选中模块按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：不新增/删除任何控件，仅将既有 `useDidShow` 导入改走 `platform`；H5 入口 `render(` + `fireEvent` + DOM 断言由 R1 承担）、
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：R1 新增 jsdom `render(` 用例 + R4 全量 `npm run smoke`）、
>   `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：零可见文案变更，不改 `t()` 调用）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md` 跨端规则本就禁止从 `@tarojs/taro` 导入 `useDidShow`，本单向既有规则对齐；`## Core Update` 不触发）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 API/模型/响应契约变更）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无数据库变更）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非报表/数据链路任务）、
>   `SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/title/label/locale/export 契约变更）、
>   `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：不新增页面/流程，仅修运行时导入）、
>   `SKIP:CHECK_NOT_SELECTED import-removal`（内联：仅修正一个 hook 的导入来源，保留功能调用）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不改错误处理分支）、
>   `SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：测试与证据矩阵由本计划统一承担）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：H5 可达性由 R2 源码导入扫描 + R1 真实入口渲染共同证明）。
> - 本轮未执行 `npm run smoke` / `npm run build` / `npm run build:weapp` / `npx eslint` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `d682a83c5`；Rev 1 核对基线 `87b503f69`，上述相关文件无变更）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | H5 路由 `/profile/edit` 指向 H5 薄壳 `pages/profile/edit/index.tsx` | `frontend-mobile/src/App-H5.jsx:74`、`:285` |
| 2 | 该薄壳直接复用 weapp 的 `EditProfile.jsx`，是 `src/pages/**` 中唯一 `from '...pages-weapp/...'` 的导入 | `frontend-mobile/src/pages/profile/edit/index.tsx:1`；`git grep -n "from '.*pages-weapp/" -- frontend-mobile/src/pages` 仅此 1 行 |
| 3 | `EditProfile.jsx:2` 从 `@tarojs/taro` 同时导入 `Taro` 与命名导出 `useDidShow` | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:2` |
| 4 | `EditProfile.jsx` 已有从 `'../../../platform'` 的导入（`env`/`dialog`/`getInputValue`/`wxLogin`/`storage`/`session`），与 `useDidShow` 同源即可 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:6` |
| 5 | H5 平台层 `browser.js` 导出兼容 H5 的 `useDidShow`（挂载 + bfcache `pageshow` + `visibilitychange`） | `frontend-mobile/src/platform/browser.js:8-25`；`frontend-mobile/src/platform/index.js:1` 导出 `./browser` |
| 6 | weapp 平台层 `index.weapp.js` 导出 `useDidShow = Taro.useDidShow`，weapp 行为与现导入等价 | `frontend-mobile/src/platform/index.weapp.js:14` |
| 7 | `@tarojs/taro` 包仅类型声明包含 `useDidShow`（H5 运行时无该命名导出），`EditProfile` 在 H5 渲染时调用未定义 hook → `TypeError: useDidShow is not a function` | `frontend-mobile/node_modules/@tarojs/taro/types/api/taro.hooks.d.ts:9`；Issue 实测 Console 错误 |
| 8 | 现有 vitest alias 把 `@tarojs/taro` 指向 `scripts/page-smoke/taro-stub.js`，该 stub **自带** `useDidShow` → 既有 page-smoke 全绿却掩盖 H5 真实运行时缺口 | `frontend-mobile/vitest.config.js:12`；`frontend-mobile/scripts/page-smoke/taro-stub.js:16-23` |
| 9 | 既有 page-smoke 中 `identity-card-lines-3071.test.jsx` 手动 mock `../../src/platform` 但未提供 `useDidShow`；修复导入源后需同步补 `useDidShow: () => {}`（no-op，不能同步调用 callback，见事实 14） | `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx:44-54` |
| 10 | 其余直接渲染 `EditProfile` 的既有测试 mock 均包含 `useDidShow` 或使用真实 platform：`second-doc-retired-3162` 的 mock 写成 `useDidShow: (cb) => { if (cb) cb() }`（**同步触发 callback 的写法在修复后形成 render 循环**，见事实 14）；`face-verify-ux-3486` / `id-photo-flow-3160` 展开 `browser.js` 或 `index.weapp.js`；`id-photo-upload-3007` / `identity-invalidation-3161` 使用真实 `browser.js` | `second-doc-retired-3162.test.jsx:54`；`face-verify-ux-3486.test.jsx:19-25`；`id-photo-flow-3160.test.jsx:32-46` |
| 11 | 其他从 `@tarojs/taro` 导入 `useDidShow` 的文件仅在 weapp 路径可达：`components/PageShell.jsx`（仅 `pages-weapp/*` 包装层引用，H5 入口零引用）与 `pages-weapp/*.jsx`（未被 H5 薄壳复用） | `git grep -n "useDidShow" -- frontend-mobile/src`；`git grep -n "PageShell" -- frontend-mobile/src/pages frontend-mobile/src/App-H5.jsx` 为空 |
| 12 | H5 生产构建命令为 Vite `npm run build`（Makefile `build-mobile`）；weapp 构建命令为 `npm run build:weapp` | `Makefile:37-39`、`:88-94` |
| 13 | 本单零 API/DB/Core 文档变更；既有 `types`/ESLint 配置不变 | `frontend-mobile/eslint.config.mjs:70`（`no-undef: error`）；`AGENTS.md` 跨端强制规则已规定必须走 `../platform` |
| 14 | `vi.mock('../../src/platform', ...)` 中 `useDidShow: (cb) => { if (cb) cb() }` 会在每次 render 同步调用 `cb`（`EditProfile` 里 `fetchUser()` → `setState` → re-render → 再次 `useDidShow` → 再次 `fetchUser()`），形成无限 render/fetch 循环；`second-doc-retired-3162` 的 `保存请求体` 用例与全量 smoke 因此挂起。手动 platform mock 必须用 no-op `useDidShow: () => {}`；真实 H5 `useDidShow`（mount + visibilitychange 重取）只由 R1 经真实 `browser.js` 验证（Investigation Packet #2，工作树实测：改为 no-op 后该文件 5 tests 3.1s 通过） | `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx:54`；`frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx:44-54`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:145-151` |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：`useDidShow` 改从 `platform` 导入

- 将第 2 行改为仅默认导入：`import Taro from '@tarojs/taro'`；
- 在第 6 行既有 `../../../platform` 导入列表中加入 `useDidShow`（保留 `env` / `dialog` / `getInputValue` / `wxLogin as wxLoginCode` / `storage` / `session`）；
- 不改任何调用点、渲染结构、表单逻辑、路由或文案；weapp 下 `platform/index.weapp.js` 的 `useDidShow` 就是 `Taro.useDidShow`，行为等价；H5 下走 `browser.js` 的 `useDidShow`（挂载 + bfcache + visibilitychange）。

### D2 新增 `frontend-mobile/scripts/page-smoke/edit-profile-did-show-3530.test.jsx`（红绿回归）

- 通过 `vi.mock('@tarojs/taro', () => ({ default: taroWithoutDidShow }))` 构造**与 H5 运行时同形**的模块：默认对象有 `navigateTo` / `navigateBack` / `reLaunch` / `pageScrollTo` / `getCurrentInstance` / `getCurrentPages` 等，但**不导出**命名 `useDidShow`；
- 通过 `vi.mock('../../src/platform', ...)` 使用真实 `browser.js` 的 `useDidShow`（`vi.importActual` 展开），仅覆写 `dialog.toast/alert/confirm` 以避免 jsdom 原生 alert；mock `services/api`、`platform/init`、`IdPhotoUploader`、`AddressManager`、`i18n`（与既有 EditProfile 用例同模式）；
- **R1 用例**动态导入真实 H5 薄壳 `../../src/pages/profile/edit/index`（不是直接 import pages-weapp 文件），用 `MemoryRouter` 在 `/profile/edit` 渲染并用 `@testing-library/react` 的 `render(` / `fireEvent` / `act` / `waitFor` 断言：
  1. 负例：`@tarojs/taro` mock 的命名 `useDidShow` 为 `undefined`，按修前形态直接调用抛出 `TypeError`（证明测试环境可复现 `useDidShow is not a function`）；
  2. H5 薄壳加载并渲染无致命错误；四个输入框（姓名/昵称/手机号/邮箱）出现且昵称被 `GET` 用户资料预填为夹具值；`IdPhotoUploader` 三个槽位（front/back/other）均渲染；
  3. 修改昵称后点击「保存」→ 发出 `PUT` 更新并携带新昵称；
  4. 触发 `document` 的 `visibilitychange`（`visibilityState='visible'`）→ `platform.useDidShow` 回调再次执行，用户资料 `GET` 次数增加（证明不是简单删除 hook，而是改走平台 `useDidShow`）；
  5. 源码静态断言：`EditProfile.jsx` 的 `@tarojs/taro` 导入行不含 `useDidShow`，`../../../platform` 导入行含 `useDidShow`；
- 本用例在 mock 中展开**真实** `browser.js` 的 `useDidShow`（非 no-op、非同步调用 callback），因此是唯一覆盖「挂载触发 + `visibilitychange` 重取」的用例；D3 中被测的既有页面用例只验证渲染/保存等其余契约。
- 用例通过 `process.stdout` 输出 `R3530_H5_*` token 供 `scripts/verify-3530.sh r1` 采集。

### D3 既有 EditProfile 页面 smoke 的 platform mock 同步（no-op `useDidShow`）

- `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`：在现有 `vi.mock('../../src/platform', ...)` 返回值中补 `useDidShow: () => {}`（no-op），使既有实名绿卡契约用例在修复导入源后不因缺字段报错；不改其任何断言与期望。
- `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`：将第 54 行 `useDidShow: (cb) => { if (cb) cb() }` 改为 `useDidShow: () => {}`（no-op）；不改其任何断言与期望。
- 原因：修复 D1 后 `EditProfile` 调用的 `useDidShow` 来自 platform mock；同步调用 callback 会在每次 render 触发 `fetchUser()` → `setState` → re-render → 再触发 `useDidShow`，形成无限循环（`保存请求体不再携带 id_photo_other_type` 用例与 R4 全量 smoke 挂起）。no-op mock 只满足 hook 调用接口，真实 H5 mount + `visibilitychange` 行为由 D2/R1 的 `browser.js` 用例覆盖，不丢失验证面。

### D4 `scripts/verify-3530.sh`（证据 runner，遵循 `scripts/verify-lib.sh`）

- 支持 `r1`..`r6`、`all`、`finalize`；每行产物首行 `verify_lib_provenance 3530`、末行 `verify_lib_finish 3530` 对账的 `RESULT: PASS|FAIL`；`all` 顺序生成 6 份产物后执行 `finalize` 统一重写对账块（幂等）；
- 重命令（vitest / eslint / npm build / npm build:weapp）经 `heavy-run.sh --scope host`；Node 22 优先（nvm v22.*）；
- `verify_lib_dirty` 覆写为排除 `docs/evidence/3530` 与 `tmp`（重生成证据不翻转 `dirty`，与 #2454/#3125 口径一致）；
- R2 做 H5 可达导入静态扫描：
  - 扫 `src/pages/**`、`src/App-H5.jsx`、`src/pages-weapp/profile/edit/EditProfile.jsx` 中 `useDidShow` 与 `@tarojs/taro` 同行导入数（期望 0）；
  - 扫 `src/pages/**` 对 `pages-weapp/` 的 import 数（期望 1，即唯一薄壳）；
  - 扫 `src/components/**` 中 `useDidShow` 来自 `@tarojs/taro` 的文件并核对它们是否被 `src/pages/**` / `src/App-H5.jsx` 引用（`PageShell` 零引用；被引用数期望 0）；
  - 校验 `EditProfile.jsx` 的 `../../../platform` 导入行含 `useDidShow`（布尔期望 1）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 `/profile/edit` 渲染与交互回归 + 修前形态负例 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/edit-profile-did-show-3530.test.jsx`、`frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx` | `bash scripts/verify-3530.sh r1`（H5 薄壳 jsdom `render(` + `fireEvent` + `act` + `@testing-library`，`vitest -t '^R1'`） | `@tarojs/taro` mock 无 `useDidShow` 时渲染 `/profile/edit`、改昵称保存、触发 `visibilitychange` 重取 | H5（jsdom + browser platform） | `R3530_H5_TARO_NO_DIDSHOW=1`、`R3530_H5_PREFIX_SHAPE_FAILS=1`、`R3530_H5_RENDER_NO_FATAL=1`、`R3530_H5_RENDER_SHELL_LOADED=1`、`R3530_H5_RENDER_FIELDS=1`、`R3530_H5_RENDER_UPLOAD_SLOTS=1`、`R3530_H5_SAVE_PUT_NICKNAME=1`、`R3530_H5_VISIBILITY_REFETCH=1`、`R3530_H5_PREFIX_TARO_IMPORT=0`、`R3530_H5_PLATFORM_IMPORT=1`、`R3530_R1_VITEST_EXIT=0` | `docs/evidence/3530/R1-h5-edit-profile-render.txt` |
| R2 H5 可达模块 `useDidShow` 导入来源静态扫描（含 PageShell 非 H5 可达） | `scripts/verify-3530.sh` | `bash scripts/verify-3530.sh r2`（静态扫描 H5 可达源码导入，不运行重命令） | `origin/develop` + fix 工作树 | H5 源码结构与入口可达性 | `R3530_SCAN_H5_TARO_BAD_IMPORTS=0`、`R3530_SCAN_PAGES_WEAPP_IMPORTS=1`、`R3530_SCAN_PAGESHELL_H5_REFS=0`、`R3530_SCAN_EDIT_PROFILE_PLATFORM=1` | `docs/evidence/3530/R2-h5-taro-didshow-scan.txt` |
| R3 改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3530.sh r3`（Node 22 `npx eslint` 逐文件 JSON 统计） | 修后工作树 | H5/weapp 共享源码 | `R3530_ESLINT_EXIT=0`、`R3530_ESLINT_NO_UNDEF=0`、`R3530_ESLINT_FILES=1` | `docs/evidence/3530/R3-eslint.txt` |
| R4 page-smoke 全量回归通过（含既有 EditProfile 契约与新增用例） | `frontend-mobile/scripts/page-smoke/edit-profile-did-show-3530.test.jsx`、`frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx` | `bash scripts/verify-3530.sh r4`（Node 22 `npm run smoke` 全量 vitest） | 修后工作树 | H5 + weapp（jsdom 全量） | `R3530_SMOKE_EXIT=0`、`R3530_SMOKE_PASSED_FILES_POSITIVE=1`、`R3530_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3530/R4-smoke.txt` |
| R5 H5 生产构建通过 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3530.sh r5`（Node 22 `npm run build` 即 Vite H5 构建） | 修后工作树 | H5（Vite 生产构建） | `R3530_H5_BUILD_EXIT=0`、`R3530_H5_BUILD_BUNDLE=1` | `docs/evidence/3530/R5-h5-build.txt` |
| R6 weapp 构建不回退（导入来源在 weapp 等价映射） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3530.sh r6`（Node 22 `npm run build:weapp` + bundle 产物探针） | 修后工作树 | weapp（Taro 构建） | `R3530_WEAPP_BUILD_EXIT=0`、`R3530_WEAPP_DIST=1` | `docs/evidence/3530/R6-weapp-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(` + `fireEvent` + `act` + `waitFor` + DOM 断言，经真实 H5 薄壳入口 |
| R2 | static | 源码导入/入口可达性静态扫描（非 UI 行为行） |
| R3 | command | ESLint 退出码 + `no-undef` 计数 |
| R4 | command | 全量 page-smoke 回归（`npm run smoke`） |
| R5 | command | Vite H5 生产构建退出码 + 产物存在 |
| R6 | command | Taro weapp 构建退出码 + 页面 bundle 存在 |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | `@tarojs/taro` mock 仅默认对象不含 `useDidShow`；用户资料夹具含 `nickname='原昵称'` 与正反面证件照 URL；`services/api` mock 返回 `GET` 用户资料 20000 与 `PUT` 成功；`platform` 使用真实 `browser.js` 的 `useDidShow` | `bash scripts/verify-3530.sh r1` | `docs/evidence/3530/R1-h5-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_H5_TARO_NO_DIDSHOW=1`、`R3530_H5_PREFIX_SHAPE_FAILS=1`、`R3530_H5_RENDER_NO_FATAL=1`、`R3530_H5_RENDER_SHELL_LOADED=1`、`R3530_H5_RENDER_FIELDS=1`、`R3530_H5_RENDER_UPLOAD_SLOTS=1`、`R3530_H5_SAVE_PUT_NICKNAME=1`、`R3530_H5_VISIBILITY_REFETCH=1`、`R3530_H5_PREFIX_TARO_IMPORT=0`、`R3530_H5_PLATFORM_IMPORT=1`、`R3530_R1_VITEST_EXIT=0` | 修前 `EditProfile.jsx` 从 `@tarojs/taro` 导入 `useDidShow` → 在该 mock 下加载/渲染失败，`R3530_H5_PREFIX_TARO_IMPORT` 非 0 或 `R3530_H5_RENDER_NO_FATAL 取值为 0` 判红；未改走 `platform` → `R3530_H5_PLATFORM_IMPORT 取值为 0` 或 `R3530_H5_VISIBILITY_REFETCH 取值为 0` 判红；删掉 `useDidShow` 调用而非迁移 → `R3530_H5_VISIBILITY_REFETCH 取值为 0` 判红；保存未带新昵称 → `R3530_H5_SAVE_PUT_NICKNAME 取值为 0` 判红 | `# build=1.0.<fix> # commit=<sha> # dirty=false`（首行 `verify_lib_provenance 3530`） |
| G0-R2 | 修后工作树 `src/pages/**`、`src/App-H5.jsx`、`src/pages-weapp/profile/edit/EditProfile.jsx`、`src/components/**` | `bash scripts/verify-3530.sh r2` | `docs/evidence/3530/R2-h5-taro-didshow-scan.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_SCAN_H5_TARO_BAD_IMPORTS=0`、`R3530_SCAN_PAGES_WEAPP_IMPORTS=1`、`R3530_SCAN_PAGESHELL_H5_REFS=0`、`R3530_SCAN_EDIT_PROFILE_PLATFORM=1` | H5 可达源码再次出现 `useDidShow` 来自 `@tarojs/taro` → `R3530_SCAN_H5_TARO_BAD_IMPORTS` 非 0 判红；新增第二个 H5→pages-weapp 薄壳 → `R3530_SCAN_PAGES_WEAPP_IMPORTS` 非 1 判红；H5 入口引用 `PageShell` → `R3530_SCAN_PAGESHELL_H5_REFS` 非 0 判红；`EditProfile` 未从 `platform` 导入 → `R3530_SCAN_EDIT_PROFILE_PLATFORM 取值为 0` 判红 | 同上 |
| G0-R3 | 改动源文件 `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3530.sh r3` | `docs/evidence/3530/R3-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_ESLINT_EXIT=0`、`R3530_ESLINT_NO_UNDEF=0`、`R3530_ESLINT_FILES=1` | ESLint 报 `no-undef` → `R3530_ESLINT_NO_UNDEF` 非 0 判红；退出码非 0 → `R3530_ESLINT_EXIT` 非 0 判红；被检查文件缺失 → `R3530_ESLINT_FILES` 非 1 判红 | 同上 |
| G0-R4 | 修后工作树全部 page-smoke 用例（含本单新增与既有用例） | `bash scripts/verify-3530.sh r4` | `docs/evidence/3530/R4-smoke.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_SMOKE_EXIT=0`、`R3530_SMOKE_PASSED_FILES_POSITIVE=1`、`R3530_SMOKE_FAILED_TOKENS=0` | `npm run smoke` 退出码非 0 → `R3530_SMOKE_EXIT` 非 0 判红；存在 failed 汇总行 → `R3530_SMOKE_FAILED_TOKENS` 非 0 判红；无通过文件汇总 → `R3530_SMOKE_PASSED_FILES_POSITIVE 取值为 0` 判红 | 同上 |
| G0-R5 | 修后工作树 H5 Vite 生产构建 | `bash scripts/verify-3530.sh r5` | `docs/evidence/3530/R5-h5-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_H5_BUILD_EXIT=0`、`R3530_H5_BUILD_BUNDLE=1` | 构建失败 → `R3530_H5_BUILD_EXIT` 非 0 判红；`dist/index.html` 或 assets JS 缺失 → `R3530_H5_BUILD_BUNDLE 取值为 0` 判红 | 同上 |
| G0-R6 | 修后工作树 weapp Taro 构建 | `bash scripts/verify-3530.sh r6` | `docs/evidence/3530/R6-weapp-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_WEAPP_BUILD_EXIT=0`、`R3530_WEAPP_DIST=1` | weapp 构建失败 → `R3530_WEAPP_BUILD_EXIT` 非 0 判红；`dist-weapp/pages-weapp/profile/edit/index.js` 缺失 → `R3530_WEAPP_DIST 取值为 0` 判红 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3530.sh r1` | `docs/evidence/3530/R1-h5-edit-profile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_H5_TARO_NO_DIDSHOW=1`、`R3530_H5_PREFIX_SHAPE_FAILS=1`、`R3530_H5_RENDER_NO_FATAL=1`、`R3530_H5_RENDER_SHELL_LOADED=1`、`R3530_H5_RENDER_FIELDS=1`、`R3530_H5_RENDER_UPLOAD_SLOTS=1`、`R3530_H5_SAVE_PUT_NICKNAME=1`、`R3530_H5_VISIBILITY_REFETCH=1`、`R3530_H5_PREFIX_TARO_IMPORT=0`、`R3530_H5_PLATFORM_IMPORT=1`、`R3530_R1_VITEST_EXIT=0` | assert 列 11 个 token 全为期望值 | 修前从 `@tarojs/taro` 导入 `useDidShow` → `R3530_H5_PREFIX_TARO_IMPORT` 非 0 或 `R3530_H5_RENDER_NO_FATAL 取值为 0` 判红；未改走 `platform` → `R3530_H5_PLATFORM_IMPORT 取值为 0` 或 `R3530_H5_VISIBILITY_REFETCH 取值为 0` 判红；删除 `useDidShow` 调用 → `R3530_H5_VISIBILITY_REFETCH 取值为 0` 判红；保存未携带修改后的昵称 → `R3530_H5_SAVE_PUT_NICKNAME 取值为 0` 判红；薄壳加载失败 → `R3530_H5_RENDER_SHELL_LOADED 取值为 0` 判红；定向测试非 0 → `R3530_R1_VITEST_EXIT` 非 0 判红 | dev |
| R2 | `bash scripts/verify-3530.sh r2` | `docs/evidence/3530/R2-h5-taro-didshow-scan.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_SCAN_H5_TARO_BAD_IMPORTS=0`、`R3530_SCAN_PAGES_WEAPP_IMPORTS=1`、`R3530_SCAN_PAGESHELL_H5_REFS=0`、`R3530_SCAN_EDIT_PROFILE_PLATFORM=1` | assert 列 4 个 token 全为期望值 | H5 可达源码出现 `useDidShow` 来自 `@tarojs/taro` → `R3530_SCAN_H5_TARO_BAD_IMPORTS` 非 0 判红；H5 对 pages-weapp 的 import 数不为 1 → `R3530_SCAN_PAGES_WEAPP_IMPORTS` 非 1 判红；H5 入口引用 `PageShell` → `R3530_SCAN_PAGESHELL_H5_REFS` 非 0 判红；`EditProfile` 平台导入行缺 `useDidShow` → `R3530_SCAN_EDIT_PROFILE_PLATFORM 取值为 0` 判红 | dev |
| R3 | `bash scripts/verify-3530.sh r3` | `docs/evidence/3530/R3-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_ESLINT_EXIT=0`、`R3530_ESLINT_NO_UNDEF=0`、`R3530_ESLINT_FILES=1` | assert 列 3 个 token 全为期望值 | ESLint 报任一 `no-undef` → `R3530_ESLINT_NO_UNDEF` 非 0 判红；ESLint 退出码非 0 → `R3530_ESLINT_EXIT` 非 0 判红；被检查文件缺失 → `R3530_ESLINT_FILES` 非 1 判红 | dev |
| R4 | `bash scripts/verify-3530.sh r4` | `docs/evidence/3530/R4-smoke.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_SMOKE_EXIT=0`、`R3530_SMOKE_PASSED_FILES_POSITIVE=1`、`R3530_SMOKE_FAILED_TOKENS=0` | assert 列 3 个 token 全为期望值 | `npm run smoke` 退出码非 0 → `R3530_SMOKE_EXIT` 非 0 判红；汇总存在 failed → `R3530_SMOKE_FAILED_TOKENS` 非 0 判红；无通过文件汇总 → `R3530_SMOKE_PASSED_FILES_POSITIVE 取值为 0` 判红 | dev |
| R5 | `bash scripts/verify-3530.sh r5` | `docs/evidence/3530/R5-h5-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_H5_BUILD_EXIT=0`、`R3530_H5_BUILD_BUNDLE=1` | assert 列 2 个 token 全为期望值 | Vite 构建失败 → `R3530_H5_BUILD_EXIT` 非 0 判红；`dist/index.html` 或 assets JS 缺失 → `R3530_H5_BUILD_BUNDLE 取值为 0` 判红 | dev |
| R6 | `bash scripts/verify-3530.sh r6` | `docs/evidence/3530/R6-weapp-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3530_WEAPP_BUILD_EXIT=0`、`R3530_WEAPP_DIST=1` | assert 列 2 个 token 全为期望值 | weapp 构建失败 → `R3530_WEAPP_BUILD_EXIT` 非 0 判红；`dist-weapp/pages-weapp/profile/edit/index.js` 缺失 → `R3530_WEAPP_DIST 取值为 0` 判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3530/R1-h5-edit-profile-render.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3530/R2-h5-taro-didshow-scan.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3530/R3-eslint.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3530/R4-smoke.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3530/R5-h5-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3530/R6-weapp-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 六份产物首行由 `verify_lib_provenance 3530` 生成，`dirty=false` 需在 fix 提交后的干净 worktree 采集；`scripts/verify-3530.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3530` 收尾；首次执行 `bash scripts/verify-3530.sh all` 生成 6 份产物并自动 finalize；若分步执行则先跑齐 `r1`..`r6` 后再执行 `bash scripts/verify-3530.sh finalize` 统一对账。

## 依赖

无

### Files（变更文件清单）

- 实现：`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- 测试：`frontend-mobile/scripts/page-smoke/edit-profile-did-show-3530.test.jsx`、`frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx`、`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`
- 证据脚本：`scripts/verify-3530.sh`
- 计划/证据：`docs/evidence/3530/plan.md`、`docs/evidence/3530/R1-h5-edit-profile-render.txt`、`docs/evidence/3530/R2-h5-taro-didshow-scan.txt`、`docs/evidence/3530/R3-eslint.txt`、`docs/evidence/3530/R4-smoke.txt`、`docs/evidence/3530/R5-h5-build.txt`、`docs/evidence/3530/R6-weapp-build.txt`、`docs/evidence/3530/evidence.json`、`docs/evidence/3530/pre-ready-3530.json`

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 缺陷现场 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:2`、`:6`、`:149` | `@tarojs/taro` 命名导入 `useDidShow`；已有 `../../../platform` 导入；调用点 `useDidShow(() => { fetchUser() })` |
| H5 路由与薄壳 | `frontend-mobile/src/App-H5.jsx:74`、`:285`；`frontend-mobile/src/pages/profile/edit/index.tsx:1` | H5 `/profile/edit` 直接复用 weapp `EditProfile`，`src/pages/**` 唯一 pages-weapp 导入 |
| 平台层契约 | `frontend-mobile/src/platform/browser.js:8-25`、`index.js:1`、`index.weapp.js:14` | H5 `useDidShow` 可用；weapp `useDidShow === Taro.useDidShow` 等价 |
| 测试环境盲区 | `frontend-mobile/vitest.config.js:12`、`scripts/page-smoke/taro-stub.js:16-23` | vitest alias 的 taro stub 自带 `useDidShow`，既有测试全绿无法暴露 H5 运行时缺口 |
| 既有用例 mock | `identity-card-lines-3071.test.jsx:44-54`、`second-doc-retired-3162.test.jsx:54` 等 6 个 EditProfile 用例 | `identity-card-lines-3071` 缺 `useDidShow`（补 no-op）；`second-doc-retired-3162` 为同步调用 callback 写法（改 no-op 防 render 循环）；其余含 no-op 或走真实 platform |
| 构建与标定 | `Makefile:37-39`、`:88-94`；`frontend-mobile/package.json` | H5=`npm run build`（Vite）；weapp=`npm run build:weapp`；smoke=`npm run smoke`；Node 22 |
| 共享检查模块 | selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check` | 已按选中模块执行；未选中模块以内联最小步骤承担并登记 `SKIP:CHECK_NOT_SELECTED` |

### 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）

1. `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:2` 仍从 `@tarojs/taro` 命名导入 `useDidShow`，第 6 行仍从 `../../../platform` 导入且列表不含 `useDidShow`。
2. `frontend-mobile/src/pages/profile/edit/index.tsx` 仍为唯一 H5→pages-weapp 薄壳导入（`git grep -n "from '.*pages-weapp/" -- frontend-mobile/src/pages` 恰 1 行）。
3. `frontend-mobile/scripts/page-smoke/` 尚无 `edit-profile-did-show-3530.test.jsx`；若已存在同名文件先核对是否同题，避免覆盖。
4. `frontend-mobile/scripts/page-smoke/identity-card-lines-3071.test.jsx` 的平台 mock 仍不含 `useDidShow`（修复后需补 no-op）；`frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx:54` 仍是 `useDidShow: (cb) => { if (cb) cb() }`（修复后需改 no-op）。
5. `frontend-mobile/src/components/PageShell.jsx` 仍仅有 weapp 包装层引用，H5 入口零引用。
6. Node 22 可用（`nvm` / `NODE22_BIN`），`frontend-mobile/node_modules` 已安装。

### 损坏输入拒绝规则（负例设计依据）

1. `@tarojs/taro` mock 必须确实不提供命名 `useDidShow`（`undefined`），否则 R1 退化为灰绿、无法复现 H5 运行时；验证方式：R3530_H5_TARO_NO_DIDSHOW=1 与 R3530_H5_PREFIX_SHAPE_FAILS=1。
2. `EditProfile.jsx` 的 `@tarojs/taro` 导入行不得出现 `useDidShow`，`../../../platform` 导入行必须出现 `useDidShow`；任一不满足 R1/R2 判红。
3. H5 渲染后必须有四个可编辑输入框、昵称等于夹具值、三个证件照上传槽位；任一缺失 R3530_H5_RENDER_FIELDS 或 R3530_H5_RENDER_UPLOAD_SLOTS 为 0 判红。
4. `visibilitychange` 后用户资料 `GET` 次数必须增加；若仅删除 hook 或未走平台 `useDidShow` → R3530_H5_VISIBILITY_REFETCH 取值为 0 判红。
5. 任一证据行命令失败或 token 缺失/取值不符必须 `RESULT: FAIL`（exit 1）；缺 Node 22/依赖等基础设施错误 exit 2，不得 SKIP 充 PASS。
6. D3 的两个既有 page-smoke 用例中 `useDidShow` mock 必须是 no-op（`() => {}`），不得写成立即调用 callback；若 mock 在 render 期间同步触发 `fetchUser()` → `RESULT: FAIL`（R4 超时/挂起属不可接受状态）。

### 工具盲区（登记）

1. jsdom 不做真实浏览器布局/视觉渲染；本单缺陷是运行时导入崩溃与交互行为，jsdom `render(` + `fireEvent` + DOM 输入/按钮断言足以复现 TypeError 与迁移后的 hook 行为；真实预生产浏览器复验由部署/验收阶段承担。
2. `taro stub` 与 `@tarojs/taro` 真实包不同形：新用例显式用不含 `useDidShow` 的 mock 复现 H5 形态；未修改 `taro-stub.js` 以免影响其它 weapp 形态用例。
3. weapp 具体真机交互不在本单执行；weapp 侧 `useDidShow` 来自 `platform/index.weapp.js` 的 `Taro.useDidShow`，以 R6 weapp 构建 + R4 既有 weapp page-smoke 兜底。
4. H5 可达性扫描是源码级静态检查（R2），不替代 R1 的真实入口渲染；两者互补。
5. 既有 page-smoke 的手动 platform mock 与真实 `browser.js` 行为不同：mock 只提供调用接口（no-op），真实 hook 行为由 R1 覆盖；因此 R4 全量 smoke 测的是其余契约回归，不承担 `visibilitychange` 重取断言。

## Decision Lock

| # | 决策 | Owner | 备选与否决理由 |
|---|---|---|---|
| **DL-1** | `EditProfile.jsx` 仅把 `useDidShow` 改从 `../../../platform` 导入，保留 `Taro` 默认导入及所有调用点 | Architect | Issue 根因与 `AGENTS.md` 跨端规则明确要求走 `platform`；平台层 H5/weapp 双实现已存在（`browser.js` / `index.weapp.js`）。备选「直接删除 `useDidShow` 调用」会丢失返回页面刷新实名状态的行为；备选「页面内写 env 分支」违反项目规则且重复平台实现 |
| **DL-2** | 其他 `@tarojs/taro` 导入 `useDidShow` 的文件（`components/PageShell.jsx`、其余 `pages-weapp/*.jsx`）不动 | Architect | 只读核对确认它们不在 H5 可达路径（PageShell 仅被 `pages-weapp/*` 包装层引用，`src/pages/**` 与 `App-H5.jsx` 零引用）；本单只修 H5 可达缺陷，避免扩大 weapp 页面改动面 |
| **DL-3** | 新增回归用例使用不含 `useDidShow` 的 `@tarojs/taro` mock 并动态导入 H5 薄壳；不修改全局 `taro-stub.js` | Architect | 全局 stub 被大量 weapp 形态用例依赖；本单用例局部 mock 才能复现 H5 运行时缺口且不影响其他用例 |
| **DL-4** | 同步给既有 `identity-card-lines-3071.test.jsx` 与 `second-doc-retired-3162.test.jsx` 的 platform mock 补/改 `useDidShow: () => {}`（no-op） | Architect | 两个测试手动 mock 平台层：前者缺字段会在修复导入源后报错；后者同步调用 callback 会在每次 render 触发 `fetchUser()` → `setState` → re-render 无限循环（R4 挂起，见 Investigation Packet #2）。no-op 只补接口不改断言/期望；真实 `useDidShow` 行为由 R1 经真实 `browser.js` 覆盖 |
| **DL-5** | 无核心文档更新（`[Core Update Required]` 不触发） | Architect | `AGENTS.md` 跨端规则与 `docs/spec/ui/ui.md` 已要求走 `platform` 且无冲突；本单向既有规则对齐，无规则变更 |
| **DL-6** | `WARN:CHECK_UNKNOWN_TAG status:todo/mobile/frontend/H5/size:S` 登记为状态/规模/非索引标签 | Architect | selector 对非索引标签告警；`bug` 已触发 Bug Reflection Matrix，不静默忽略 |
| **DL-7** | R2 为源码结构与可达性静态断言（非 UI 行为行；Owner 豁免：不适用 UI render 约束） | Architect | 源码导入来源与 H5 入口可达性是确定性字符串/路径关系，真实行为由 R1 渲染用例承担；R2 防同类误导入复发 |
| **DL-8** | 证据采用 6 条 JS 侧证据（R1 渲染/交互/红绿、R2 静态可达性、R3 ESLint、R4 全量 smoke、R5 H5 构建、R6 weapp 构建），不跑 Go 命令 | Architect | 本单为纯前端导入修复，无 Go/API/DB 变更；全量 smoke 与双端构建在单 Issue 内完成 |

## Out of Scope

- 不修改 `frontend-mobile/src/components/PageShell.jsx` 及任何 `pages-weapp/*.jsx` 的 `@tarojs/taro` 导入（仅 weapp 路径可达，非 H5 可达；本单静态扫描登记其不可达）。
- 不修改 `frontend-mobile/src/platform/browser.js` / `index.weapp.js` / `taro-stub.js` 的 `useDidShow` 实现与全局测试 stub。
- 不修改 `EditProfile.jsx` 的表单字段、证件照上传/删除逻辑、实名认证面板、保存校验、样式或文案。
- 不修改任何 API 端点/请求体/响应契约、后端、数据库/迁移、Core 文档。
- 背景 Refs `#3506`、`#3486`、`#3314`、`#2267` 不在本单处理范围。
- 不执行部署、`make release`、小程序上传；真实预生产浏览器复验由后续验收/部署流程承担。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 预生产 H5 打开「我的 → 个人资料」（`/profile/edit`）页面崩溃，Console 报 `TypeError: pk.useDidShow is not a function` |
| trigger | 浏览器打开 H5 `/profile/edit`；H5 路由薄壳复用 `pages-weapp/profile/edit/EditProfile.jsx`，其从 `@tarojs/taro` 命名导入 `useDidShow` 并在组件内调用 |
| root cause | H5 运行时 `@tarojs/taro` 不提供命名导出 `useDidShow`（仅类型声明存在）；项目跨端规则要求走 `src/platform`（H5 `browser.js` 实现 + weapp `index.weapp.js` 映射 `Taro.useDidShow`），该文件误从 `@tarojs/taro` 导入 |
| test blind spot | `vitest.config.js` 全局把 `@tarojs/taro` alias 到 `scripts/page-smoke/taro-stub.js`，stub 自带 `useDidShow` → 既有 EditProfile 用例/全量 smoke 全绿却掩盖 H5 真实运行时缺口；无 H5 薄壳入口在「taro 无 useDidShow」形态下的渲染用例 |
| same-class paths | 全仓 `useDidShow` 来自 `@tarojs/taro` 的文件：`components/PageShell.jsx`（仅 `pages-weapp/*` 包装层引用，H5 入口零引用）与 `pages-weapp/{Detail,Home,MyLeases,Profile,order-detail/OrderDetail,payment/Payment,profile/edit/EditProfile}.jsx`；其中仅 `profile/edit/EditProfile.jsx` 被 H5 薄壳复用（`src/pages/**` 唯一 pages-weapp import）；R2 静态扫描兜底 |
| fix layer | 共享跨端平台抽象层 `src/platform` 的 `useDidShow`（H5=`browser.js`，weapp=`index.weapp.js`），不在页面写 env 分支、不重复实现 hook |
| red-green | R1 负例确认 `@tarojs/taro` mock 无 `useDidShow` 时调用抛 `TypeError`（可复现 H5 现象）；修前 `EditProfile.jsx` 从 `@tarojs/taro` 导入时该用例加载/渲染失败；修后走 platform `useDidShow` 渲染无致命错误、昵称预填、保存 PUT、visibilitychange 重取均绿 |
| prevention | 新增 R1 渲染回归（真实 H5 薄壳 + 无 `useDidShow` 的 taro mock）+ R2 源码可达性扫描（H5 入口区禁止 `useDidShow` 来自 `@tarojs/taro`，PageShell 保持 H5 不可达）+ R4 全量 smoke 固化；后续新增 H5 复用 pages-weapp 页面时 R2 的 pages-weapp import 计数变化会提示复核 |
| blast radius | 仅 `EditProfile.jsx` 导入来源变化；weapp 下 `platform.useDidShow` 等价于原 `Taro.useDidShow`；H5 下从必崩变为正常挂载并在页面可见/bcache 返回时刷新；既有手动 platform mock 的两处 EditProfile smoke（`identity-card-lines-3071` 补 no-op、`second-doc-retired-3162` 改 no-op）消除 render 循环；通过 R4 全量 smoke（含 6 个既有 EditProfile 契约用例）+ R5 H5 构建 + R6 weapp 构建回归兜底 |
| observability | 无新增埋点；回归信号为 R1 token（渲染无致命错误、字段/槽位/保存/可见性重取）与 R2 导入扫描 token |
| rollback | 回滚 `EditProfile.jsx` 第 2/6 行导入即可（无数据/配置/API 变更）；测试 mock 与 verify 脚本可随修复一并回滚 |

### Workload

- Size: S
- Basis: 1 个生产源文件（1 行导入拆分）+ 1 个新增 page-smoke 用例 + 2 个既有用例 platform mock 同步（补字段/改 no-op）+ 1 个 verify 脚本 + 6 条证据行；无 API/DB/weapp 生产源码变更
- Confidence: high

*Model: deepseek/deepseek-flash*


