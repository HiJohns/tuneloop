## Accepted Plan (Rev 1)

Issue: #3528 — [Bug][H5] 注册页密码/确认密码输入框为明文（taro-shim Input 未将 password 转为 type=password）
Checks-Index: v1

Tags: bug, mobile, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug" --files "frontend-mobile/src/taro-shim.js,frontend-mobile/scripts/page-smoke/register-password-3528.test.jsx,scripts/verify-3528.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：状态标签不是任务特征标签；已在 `## Decision Lock` 登记，不静默忽略。
> - 已选中但触发器不匹配：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（Issue 无 JS 异常/白屏/Console 报错，缺陷为 H5 Input 属性映射缺失，确定性由渲染断言判定）、`SKIP:CHECK_TRIGGER_NOT_MATCHED api-path-check`（零 API/URL/参数改动，注册提交沿用既有 `POST /api/auth/register`）。
> - 未选中模块按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：不新增/删除任何控件，仅修正既有 `Input` 的 `password` 属性映射；可达性由 `/register` 页面 jsdom `render(` + DOM `type` 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：R1 新增页面级 `render(` 用例 + R3 全量 `npm run smoke`）、
>   `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：不改任何可见文案）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 与 `docs/spec/ui/ui.md` 均无「H5 密码框可明文」条款，实现向既有密码输入语义对齐，无核心文档冲突；`## Core Update` 不触发）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改 API 契约/模型结构）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无数据库变更）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非报表/数据链路任务）。
> - 本轮未执行 `npm run smoke` / `npm run build` / `npm run build:weapp` / `npx eslint` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `eeb4fba10`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | H5 生产构建走 Vite，`@tarojs/components` alias 到 `src/taro-shim.js` | `frontend-mobile/vite.config.mjs` resolve.alias；`Makefile` `build-mobile` 使用 `npm run build` |
| 2 | `taro-shim.js` 当前 `Input = 'input'`（字符串 DOM 标签），Taro 的 `password` 布尔 prop 无法转换为 DOM `type="password"` | `frontend-mobile/src/taro-shim.js:104` |
| 3 | H5 注册页两处密码输入使用 `<Input ... password ... />` | `frontend-mobile/src/pages/Register.jsx:202`、`:208` |
| 4 | H5 路由 `/register` 渲染 `pages/Register.jsx` | `frontend-mobile/src/App-H5.jsx:120`、`:331` |
| 5 | 既有 H5 页面通过页面级 `type="password"` 规避（不作为本单做法，但须保持可用） | `frontend-mobile/src/pages/AccountCancel.jsx:298-300`、`frontend-mobile/src/pages-weapp/credentials/Credentials.jsx:221-234` |
| 6 | weapp 构建不走 taro-shim（`config/index.js` 的 `mini.webpackChain` 未 alias `@tarojs/components`，使用 Taro 原生 `Input` 的 `password` 属性） | `frontend-mobile/config/index.js:30-50`；`frontend-mobile/src/pages-weapp/login/Login.jsx:160` |
| 7 | 既有 page-smoke 已覆盖注册页渲染与账号注销密码框遮罩断言，可作为相邻回归 | `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`、`account-cancel-3169.test.jsx:206-208` |
| 8 | `vitest.config.js` 同样将 `@tarojs/components` alias 到 taro-shim，可用 jsdom 真实渲染验证 H5 行为 | `frontend-mobile/vitest.config.js:9-12` |
| 9 | ESLint 配置 `no-undef: error`，测试文件在 ignores 中；Taro/Vite 构建使用 Node 22 | `frontend-mobile/eslint.config.mjs:70`、`AGENTS.md` §Node.js 版本要求 |
| 10 | 本单不改任何 API 端点/请求/响应字段，注册提交继续走既有 `POST /api/auth/register`（由既有 R1 提交路径回归覆盖） | 改动仅 `Input` DOM 属性映射，零 API 调用变更 |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/taro-shim.js`：将 `Input` 改为 forwardRef 组件并映射 `password`

- 用 `forwardRef` 组件替代字符串映射：
  - 从 props 解构 `password`，从 DOM props 中剥离该 Taro 专有布尔属性（不得透传到 `<input>`）；
  - `password` 为真时设置 `domProps.type = 'password'`（优先于显式 `type`）；
  - 未传 `password` 时保留调用方传入的 `type`（如 `number` / `digit` 映射原样）与全部既有 props（`className`、`style`、`onInput`、`onChange`、`placeholder`、`value` 等）；
  - `ref` 透传到真实 `<input>` DOM 节点。
- 其它 shim 导出不变，不重构 `ScrollView`/`Textarea` 等无关组件；weapp 构建不经过本文件，行为不变。

### D2 测试（红绿实证）

- 新增 `frontend-mobile/scripts/page-smoke/register-password-3528.test.jsx`：
  - shim 单元渲染：`<Input password>` → `type === 'password'` 且 DOM 无 `password` 属性；`<Input password type="text">` → 仍为 `password`；`<Input type="number">` 与普通 `<Input>` 保持原有 type；`ref` 指向 `HTMLInputElement`；
  - 旧形态负例：以字符串 `'input'` 渲染带 `password` prop 的 DOM 元素 → `type !== 'password'`（复现修前缺陷，证明测试可红）；
  - 真实 H5 `/register` 页面 jsdom `render(`：按 placeholder 取两个密码框，断言 `type === 'password'`；姓名/手机号等非密码框仍为文本框；填写表单并点击注册，断言 `POST /api/auth/register` 请求体包含密码且成功跳转 `/payment?type=membership&amount=...`（输入/校验/提交链路不回退）；token 通过 stdout 输出供 verify 脚本采集。
- 反悔/翻转既有断言：无（既有测试不断言 `Input === 'input'`，`account-cancel-3169` 仍断 `passwordInput.type === 'password'`，保持通过）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 注册页密码/确认密码遮罩 + shim 属性映射 + 注册提交回归（含旧形态负例） | `frontend-mobile/src/taro-shim.js`、`frontend-mobile/scripts/page-smoke/register-password-3528.test.jsx` | `bash scripts/verify-3528.sh r1`（`/register` H5 页面 jsdom `render(` + `fireEvent` DOM 断言；`vitest run -t '^R1'`） | 渲染 `/register`：`<Input password>` 两次；直接渲染 `<Input password>` / `<Input type="number">` / `<Input ref>`；旧形态 `'input'` + `password` 负例；填写表单提交注册 | H5（jsdom + taro-shim） | `R1_SHIM_PASSWORD_TYPE=1`、`R1_SHIM_PASSWORD_ATTR_STRIPPED=1`、`R1_SHIM_TYPE_PRESERVED=1`、`R1_SHIM_REF_DOM=1`、`R1_LEGACY_PASSWORD_PROP_UNMASKED=1`、`R1_REGISTER_PASSWORD_TYPE=1`、`R1_REGISTER_CONFIRM_TYPE=1`、`R1_REGISTER_TEXT_INPUT_UNMASKED=1`、`R1_REGISTER_SUBMIT_OK=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3528/R1-h5-register-password-mask.txt` |
| R2 改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/taro-shim.js`、注册页（验证入口，不改） | `bash scripts/verify-3528.sh r2`（Node 22 `npx eslint` 逐文件） | 修后工作树 | H5 源码 | `P3528_ESLINT_EXIT=0`、`P3528_ESLINT_NO_UNDEF=0`、`P3528_ESLINT_FILES=2` | `docs/evidence/3528/R2-eslint.txt` |
| R3 page-smoke 全量回归通过（含既有注册页/账号注销密码框用例） | `frontend-mobile/scripts/page-smoke/` | `bash scripts/verify-3528.sh r3`（Node 22 `npm run smoke`） | 修后工作树（含本单新增用例与既有全量用例） | H5 + weapp（jsdom 全量） | `P3528_SMOKE_EXIT=0`、`P3528_SMOKE_PASSED_POSITIVE=1`、`P3528_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3528/R3-smoke.txt` |
| R4 H5 生产构建通过 | `frontend-mobile/src/taro-shim.js` | `bash scripts/verify-3528.sh r4`（Node 22 `npm run build`） | 修后工作树 | H5（Vite 生产构建） | `P3528_H5_BUILD_EXIT=0`、`P3528_H5_BUILD_BUNDLE=1` | `docs/evidence/3528/R4-h5-build.txt` |
| R5 weapp 不回归：配置无 taro-shim alias 且 weapp 构建通过 | `frontend-mobile/src/taro-shim.js`（不改 weapp 源码与 weapp 构建配置） | `bash scripts/verify-3528.sh r5`（静态 grep + Node 22 `npm run build:weapp`） | 修后工作树 | weapp（Taro 构建） | `P3528_WEAPP_NO_SHIM_ALIAS=1`、`P3528_WEAPP_BUILD_EXIT=0`、`P3528_WEAPP_DIST=1` | `docs/evidence/3528/R5-weapp-non-regression.txt` |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(` + `fireEvent` + DOM 属性断言（真实 H5 页面与 shim） |
| R2 | command | ESLint 退出码 + `no-undef` 计数 |
| R3 | command | 全量 page-smoke 回归（`npm run smoke`） |
| R4 | command | Vite H5 生产构建退出码 + 产物存在 |
| R5 | command | 静态 alias 检查 + Taro weapp 构建退出码 + 产物存在 |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | H5 jsdom 渲染 `<Input password>`、`<Input password type="text">`、`<Input type="number">`、`<Input ref>`、旧形态 `<input password>` 负例，以及 `/register` 页面填写表单提交（`/auth/register` mock 返回 20000 + `membership_fee=99`） | `bash scripts/verify-3528.sh r1` | `docs/evidence/3528/R1-h5-register-password-mask.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R1_SHIM_PASSWORD_TYPE=1`、`R1_SHIM_PASSWORD_ATTR_STRIPPED=1`、`R1_SHIM_TYPE_PRESERVED=1`、`R1_SHIM_REF_DOM=1`、`R1_LEGACY_PASSWORD_PROP_UNMASKED=1`、`R1_REGISTER_PASSWORD_TYPE=1`、`R1_REGISTER_CONFIRM_TYPE=1`、`R1_REGISTER_TEXT_INPUT_UNMASKED=1`、`R1_REGISTER_SUBMIT_OK=1`、`R1_VITEST_EXIT=0` | 修前 `Input='input'` 时注册页密码框 `type` 为 `text` → `R1_REGISTER_PASSWORD_TYPE=0` / `R1_REGISTER_CONFIRM_TYPE=0` / `R1_SHIM_PASSWORD_TYPE=0` 判红；未剥离 `password` 属性 → `R1_SHIM_PASSWORD_ATTR_STRIPPED=0` 判红；旧形态负例若被误判为 masked → `R1_LEGACY_PASSWORD_PROP_UNMASKED=0` 判红；注册提交流程中断 → `R1_REGISTER_SUBMIT_OK=0` 判红 | `# build=1.0.<fix> # commit=<sha> # dirty=false`（首行 `verify_lib_provenance 3528`） |
| G0-R2 | 改动源文件 `frontend-mobile/src/taro-shim.js`、`frontend-mobile/src/pages/Register.jsx` | `bash scripts/verify-3528.sh r2` | `docs/evidence/3528/R2-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_ESLINT_EXIT=0`、`P3528_ESLINT_NO_UNDEF=0`、`P3528_ESLINT_FILES=2` | ESLint 报 `no-undef` 或语法错误 → `P3528_ESLINT_NO_UNDEF` 非 0 / `P3528_ESLINT_EXIT` 非 0 判红；文件计数缺失 → `P3528_ESLINT_FILES` 非 2 判红 | 同上 |
| G0-R3 | 修后工作树全部 page-smoke 用例（含本单新增与既有用例） | `bash scripts/verify-3528.sh r3` | `docs/evidence/3528/R3-smoke.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_SMOKE_EXIT=0`、`P3528_SMOKE_PASSED_POSITIVE=1`、`P3528_SMOKE_FAILED_TOKENS=0` | 任一用例失败或退出码非 0 → `P3528_SMOKE_EXIT` 非 0 / `P3528_SMOKE_FAILED_TOKENS` 非 0 判红；无用例通过 → `P3528_SMOKE_PASSED_POSITIVE=0` 判红 | 同上 |
| G0-R4 | 修后工作树 H5 Vite 生产构建 | `bash scripts/verify-3528.sh r4` | `docs/evidence/3528/R4-h5-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_H5_BUILD_EXIT=0`、`P3528_H5_BUILD_BUNDLE=1` | 构建失败 → `P3528_H5_BUILD_EXIT` 非 0；`dist/index.html` 或 assets JS 缺失 → `P3528_H5_BUILD_BUNDLE=0` 判红 | 同上 |
| G0-R5 | 修后工作树；`frontend-mobile/config/index.js` 无 taro-shim alias；`npm run build:weapp` | `bash scripts/verify-3528.sh r5` | `docs/evidence/3528/R5-weapp-non-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_WEAPP_NO_SHIM_ALIAS=1`、`P3528_WEAPP_BUILD_EXIT=0`、`P3528_WEAPP_DIST=1` | weapp 配置误引用 taro-shim → `P3528_WEAPP_NO_SHIM_ALIAS=0` 判红；weapp 构建失败 → `P3528_WEAPP_BUILD_EXIT` 非 0；`dist-weapp` 缺失 → `P3528_WEAPP_DIST=0` 判红 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3528.sh r1` | `docs/evidence/3528/R1-h5-register-password-mask.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R1_SHIM_PASSWORD_TYPE=1`、`R1_SHIM_PASSWORD_ATTR_STRIPPED=1`、`R1_SHIM_TYPE_PRESERVED=1`、`R1_SHIM_REF_DOM=1`、`R1_LEGACY_PASSWORD_PROP_UNMASKED=1`、`R1_REGISTER_PASSWORD_TYPE=1`、`R1_REGISTER_CONFIRM_TYPE=1`、`R1_REGISTER_TEXT_INPUT_UNMASKED=1`、`R1_REGISTER_SUBMIT_OK=1`、`R1_VITEST_EXIT=0` | 10 个 token 全为期望值 | 修前 `Input='input'` 注册页密码框 `type=text` → `R1_REGISTER_PASSWORD_TYPE=0` 或 `R1_REGISTER_CONFIRM_TYPE=0`；shim 未映射 `password` → `R1_SHIM_PASSWORD_TYPE=0`；`password` 属性透传 DOM → `R1_SHIM_PASSWORD_ATTR_STRIPPED=0`；`type` 被覆盖/丢失 → `R1_SHIM_TYPE_PRESERVED=0`；ref 未透传 → `R1_SHIM_REF_DOM=0`；旧形态负例未复现 → `R1_LEGACY_PASSWORD_PROP_UNMASKED=0`；非密码框被误遮罩 → `R1_REGISTER_TEXT_INPUT_UNMASKED=0`；提交未发出密码或未跳转 → `R1_REGISTER_SUBMIT_OK=0`；定向测试非 0 → `R1_VITEST_EXIT` 非 0 即判红 | dev |
| R2 | `bash scripts/verify-3528.sh r2` | `docs/evidence/3528/R2-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_ESLINT_EXIT=0`、`P3528_ESLINT_NO_UNDEF=0`、`P3528_ESLINT_FILES=2` | 3 个 token 全为期望值 | ESLint 报任一 `no-undef` → `P3528_ESLINT_NO_UNDEF` 非 0；ESLint 退出码非 0 → `P3528_ESLINT_EXIT` 非 0；被检查文件缺失 → `P3528_ESLINT_FILES` 非 2 即判红 | dev |
| R3 | `bash scripts/verify-3528.sh r3` | `docs/evidence/3528/R3-smoke.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_SMOKE_EXIT=0`、`P3528_SMOKE_PASSED_POSITIVE=1`、`P3528_SMOKE_FAILED_TOKENS=0` | 3 个 token 全为期望值 | `npm run smoke` 退出码非 0 → `P3528_SMOKE_EXIT` 非 0；存在 failed 输出 → `P3528_SMOKE_FAILED_TOKENS` 非 0；无 passing Test Files → `P3528_SMOKE_PASSED_POSITIVE=0` 即判红 | dev |
| R4 | `bash scripts/verify-3528.sh r4` | `docs/evidence/3528/R4-h5-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_H5_BUILD_EXIT=0`、`P3528_H5_BUILD_BUNDLE=1` | 2 个 token 全为期望值 | `npm run build` 失败 → `P3528_H5_BUILD_EXIT` 非 0；`dist/index.html` 或 assets JS 缺失 → `P3528_H5_BUILD_BUNDLE=0` 即判红 | dev |
| R5 | `bash scripts/verify-3528.sh r5` | `docs/evidence/3528/R5-weapp-non-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `P3528_WEAPP_NO_SHIM_ALIAS=1`、`P3528_WEAPP_BUILD_EXIT=0`、`P3528_WEAPP_DIST=1` | 3 个 token 全为期望值 | `config/index.js` 含 taro-shim alias → `P3528_WEAPP_NO_SHIM_ALIAS=0`；`npm run build:weapp` 失败 → `P3528_WEAPP_BUILD_EXIT` 非 0；`dist-weapp` 缺失 → `P3528_WEAPP_DIST=0` 即判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3528/R1-h5-register-password-mask.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3528/R2-eslint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3528/R3-smoke.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3528/R4-h5-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3528/R5-weapp-non-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 五份产物首行由 `verify_lib_provenance 3528` 生成，`dirty=false` 需在 fix 提交后的干净 worktree 采集；`scripts/verify-3528.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3528` 收尾；首次按 `bash scripts/verify-3528.sh all` 生成全部产物后，再跑 `bash scripts/verify-3528.sh finalize` 统一对账（或 `all` 末尾自动 finalize）得到全绿。

## Files（变更文件清单）

- 实现：`frontend-mobile/src/taro-shim.js`
- 测试：`frontend-mobile/scripts/page-smoke/register-password-3528.test.jsx`
- 证据脚本：`scripts/verify-3528.sh`
- 计划/证据：`docs/evidence/3528/plan.md`、`docs/evidence/3528/R1-h5-register-password-mask.txt`、`docs/evidence/3528/R2-eslint.txt`、`docs/evidence/3528/R3-smoke.txt`、`docs/evidence/3528/R4-h5-build.txt`、`docs/evidence/3528/R5-weapp-non-regression.txt`、`docs/evidence/3528/evidence.json`、`docs/evidence/3528/pre-ready-3528.json`

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 预生产 H5 `/register` 页「密码」「确认密码」输入框明文显示，输入内容未掩码 |
| trigger | 浏览器打开 H5 `/register`；`Register.jsx` 给 `<Input password>` 传入 Taro 布尔 prop，H5 经 `taro-shim.js` 映射为原生 `<input>` |
| root cause | `frontend-mobile/src/taro-shim.js` 将 `Input` 直接映射为字符串 `'input'`，Taro 的 `password` 属性未被转换为 DOM `type="password"`（且被当未知属性透传） |
| test blind spot | 既有 page-smoke（#3313）只测注册地址保存与跳转，未断言密码输入框 `type`；`account-cancel-3169` 只断言该页显式 `type="password"`，未覆盖 shim 的 `password` prop 路径；构建/单测全绿 |
| same-class paths | 全仓 `frontend-mobile/src` 仅 `pages/Register.jsx:202,208` 对共享 H5 页面使用 `<Input password>`；`AccountCancel.jsx` / `Credentials.jsx` 已显式 `type="password"` 不受影响；weapp 使用 Taro 原生 `Input` 不经过 shim |
| fix layer | 共享渲染层 `taro-shim.js` 统一处理 `password` prop（forwardRef + 剥离 Taro 属性 + 映射 `type="password"`），不在页面重复写平台分支 |
| red-green | R1 修复前 `Input='input'`：`render(<Input password>)` 与 `/register` 页面两个密码框 `type` 均非 `password`（红）；修复后为 `password`（绿）；旧形态负例 token 固定验证修前行为可复现 |
| prevention | 在 shim 层消除 Taro `password` 语义与 DOM 原生属性的断层，其它 H5 页面再写 `password` 也不会复发；R1 回归用例 + R3 全量 smoke 固化 |
| blast radius | `taro-shim.js` 的 `Input` 改为 forwardRef 组件，影响所有经 Vite/`vitest` alias 使用 `Input` 的 H5 页面；通过保留其余 props/事件/type 与 R3 全量 page-smoke + R4 H5 构建 + R5 weapp 构建回归兜底 |
| semantics authority | **target_semantics**：H5 `Input password` 必须渲染 `type="password"` 且不透传 `password` DOM 属性；**historical_baseline**（字符串 `'input'` 明文）仅用于 R1 负例复现修前缺陷 |
| observability | 无新增埋点；回归信号为 page-smoke 渲染断言与构建结果 |
| rollback | 回滚 `taro-shim.js` 的 `Input` 组件为字符串 `'input'` 即可（无数据/配置变更） |
| follow-ups | 无；`#3400`（预生产未部署导致注册后支付数据不存在）为另一 Issue，不在本单处理 |

### Workload

- Size: S
- Basis: 1 个生产源文件（`taro-shim.js`）+ 1 个 page-smoke 测试 + 1 个 verify 脚本 + 5 条证据行；无 API/DB/weapp 源码变更
- Confidence: high

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| H5 构建 alias | `frontend-mobile/vite.config.mjs` | `@tarojs/components` → `src/taro-shim.js`；`Makefile` `build-mobile` 执行 `npm run build`（Vite） |
| 缺陷现场 | `frontend-mobile/src/taro-shim.js:104`、`frontend-mobile/src/pages/Register.jsx:202,208` | `Input = 'input'`；两处 `<Input ... password>`；H5 `/register` 路由 `App-H5.jsx:331` |
| weapp 构建路径 | `frontend-mobile/config/index.js:30-50` | `mini.webpackChain` 仅 alias `react-router-dom`/`lucide-react`/`antd`/`@ant-design/icons`，不引用 taro-shim |
| 测试与 lint 配置 | `frontend-mobile/vitest.config.js`、`frontend-mobile/eslint.config.mjs` | vitest 同样 alias 到 taro-shim，include `scripts/page-smoke/**/*.test.jsx`；`no-undef: error` |
| 共享检查模块 | selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check` | 已按选中模块执行；未选中模块以内联最小步骤承担并登记 `SKIP:CHECK_NOT_SELECTED` |

### 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）

1. `frontend-mobile/src/taro-shim.js` 仍导出 `export const Input = 'input'`，且 `ScrollView`/其它导出保持现有实现。
2. `frontend-mobile/src/pages/Register.jsx` 两个密码框仍为 `<Input ... password ... />`（`type` 未写死）。
3. `frontend-mobile/config/index.js` 的 `mini.webpackChain` 未把 `@tarojs/components` alias 到 taro-shim。
4. `frontend-mobile/scripts/page-smoke/` 尚无 `register-password-3528.test.jsx`；若已存在同名文件先核对是否同题，避免覆盖。
5. Node 22 可用（`nvm`/`NODE22_BIN`），`frontend-mobile/node_modules` 已安装。

### 损坏输入拒绝规则（负例设计依据）

1. `<Input password>` 渲染结果 `type` 必须严格为 `password`；未传 `password` 时不得把 `type` 改写成 `password`，显式 `type="number"` 必须保留。
2. DOM 上不得残留 `password` 属性（`getAttribute('password') === null`）。
3. 旧形态字符串 `'input'` 带 `password` prop 必须得到非 `password` 的 `type`（负例必须为真，否则测试失去红绿意义）。
4. 任一证据行命令失败或 token 缺失/取值不符必须 `RESULT: FAIL`（exit 1）；缺 Node 22/依赖等基础设施错误 exit 2，不得 SKIP 充 PASS。

### 工具盲区（登记）

1. jsdom 不做真实排版/视觉掩码渲染，只能断言 DOM `type="password"`；浏览器视觉掩码由标准 HTML 语义保证，H5 构建产物存在性由 R4 兜底。
2. R5 的 weapp 构建验证「不回归/可构建」；weapp 具体页面交互不在本单执行真机测试（本单零 weapp 源码改动，weapp 原生 `Input password` 语义未触碰）。
3. 真实预生产 `/register` 复验需部署后人工在浏览器 DevTools 检查；本单以 H5 jsdom 页面渲染 + Vite 生产构建作为确定性证据。

## Decision Lock

| # | 决策 | Owner | 备选与否决理由 |
|---|---|---|---|
| **DL-1** | 在 `taro-shim.js` 统一把 `Input` 改为 forwardRef 组件：`password` 为真 → `type="password"`，并从 DOM props 剥离 `password`；保留其余 props/事件/显式 `type`/ref | Architect | Issue 建议统一避免其它 H5 页面再踩；只改 `Register.jsx` 页面分支会让 `taro-shim` 仍保留同类缺陷（其它页面 `<Input password>` 复发且页面代码需平台条件分支）。组件化需保留 `ref`/类型/事件以不破坏现有页面 |
| **DL-2** | `AccountCancel.jsx` / `Credentials.jsx` 既有显式 `{...(env.isMiniProgram ? { password: true } : { type: 'password' })}` 保持不动 | Architect | 已生效且不依赖 shim 改动；改动无必要、增加回归面；R3 全量 smoke 含 `account-cancel-3169` 保持通过 |
| **DL-3** | 不改任何 weapp 源码；weapp 不经过 taro-shim（`config/index.js` 无该 alias），仅以静态 alias 检查 + `npm run build:weapp` 验证不回退 | Architect | 缺陷位于 H5 Vite alias 层；weapp 原生 `Input password` 语义已正确，无需改动；构建回归足以证明无连带破坏 |
| **DL-4** | 无核心文档更新（`[Core Update Required]` 不触发） | Architect | `AGENTS.md ## Core Documents` / `docs/spec/ui/ui.md` 未规定密码框可明文；本单向标准密码输入语义对齐，无规则变更 |
| **DL-5** | `WARN:CHECK_UNKNOWN_TAG status:todo` 登记为状态管理标签（非任务特征标签），已按 `bug` 触发 Bug Reflection Matrix | Architect | selector 对非特征标签告警；不静默忽略 |
| **DL-6** | 证据采用 5 条 JS 侧证据（R1 渲染/红绿、R2 ESLint、R3 全量 smoke、R4 H5 构建、R5 weapp 构建），不跑 Go 全量；无 Go 变更 | Architect | 本单为纯前端组件映射修复；全量 page-smoke 与 H5/weapp 构建在单 Issue 内完成（#2651 单 Issue 无后端全量需求） |

## Out of Scope

- 不修改 `frontend-mobile/src/pages/Register.jsx` 的表单字段/提交逻辑/样式（仅由 shim 修复命中 `password` prop）。
- 不重构 `taro-shim.js` 的其它组件（`View`/`Text`/`Textarea`/`Picker`/`ScrollView`）或推广 Taro 其它输入属性映射（`maxlength` 等）。
- 不修改 `AccountCancel.jsx`、`Credentials.jsx` 的既有平台条件写法；不修改任何 weapp 页面或 weapp 构建配置。
- 不修改 API/后端/数据库/迁移；不处理 `#3400`（预生产未部署导致注册后支付数据不存在）。
- 不执行部署/`make release`/小程序上传；真实预生产浏览器 DevTools 复验由后续验收/部署流程承担。

*Model: deepseek/deepseek-flash*

