## Accepted Plan (Rev 1)

Issue: #3766 — [Follow-up of #3612] [Bug][H5] 注销账号页登录密码输入框高度/内边距偏小
Checks-Index: v1

Tags: bug, code:js, frontend-layout, cross-platform

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,frontend-layout,cross-platform" --files "frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3766.test.jsx,scripts/verify-3766.sh,docs/evidence/3766/plan.md,docs/evidence/3766/R1-input-baseline-render.txt,docs/evidence/3766/R2-lint-build-regression.txt" --list`
> → 输出：`WARN:CHECK_UNKNOWN_TAG frontend-layout`、`WARN:CHECK_UNKNOWN_TAG cross-platform`；保留 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`（baseline 三项齐全，cap 后 5 个）。
> - `WARN:CHECK_UNKNOWN_TAG frontend-layout` / `cross-platform` 为仓库自定义描述标签，不派生检查模块，登记于 Decision Lock D6。
> - `WARN:CHECK_CAP dropped=...` 未选模块按「未选中即不打开」执行内联最小步骤，登记：
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` → 内联替代：§1.5 角色×状态流程表（本单不改角色/入口/文案，仅修 H5 已有密码输入框自身尺寸）+ R1 真实 `render(`/`fireEvent`/`screen` 断言 H5 与 weapp 分支。
>   - `SKIP:CHECK_NOT_SELECTED render-smoke-check` → 内联替代：R1 用 `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` 断言输入框内联尺寸、安全输入类型、40923 行内错误块与修前形态可证伪负例；R2 跑 ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` → 内联替代：已读 `AGENTS.md` 核心文档清单、`docs/spec/ui/ui.md` §2.26 与 §1.6（Taro 布局/输入框准则）、`docs/cases/h5-weapp-differences.md` A34；现有文档已定义 H5 保留可选密码框（`type=password`）、weapp 不渲染密码框、40923 密码行内错误，本单仅让实现对齐既有表单输入基准，无冲突，无需 `## Core Update`。
>   - `SKIP:CHECK_NOT_SELECTED api-path-check` → 内联替代：本单不改 API 调用；Input Truth 仍列 `GET /api/users/me` 与 `POST /api/user/account/cancel` 两份端点注册表来源并执行 `scripts/api-endpoint-check.sh`。
>   - 其余 dropped 模块与本单输入框布局修复无交集，不适用。
> - `frontend-diag`：本单不是 JS runtime 报错（无 ReferenceError/TypeError/白屏），根因为 H5 `<Input>` 自身无 width/height/padding、外层 `p-3` 仅装饰外框不放大原生 input 可点区域；由源码 + `frontend-mobile/src/taro-shim.js` 组件映射直接定位，无需用户 Console 截图。
> - `diag-feasibility`：本单不新增任何 `console.log`/`console.warn`/`console.error` 诊断（仅测试文件用 `console.info` 输出契约 token），不适用。
> - 本轮 `/analyze` 只读：`gh` / `git` / `grep` / `sed` / `bash ~/.config/opencode/scripts/select-checks.sh` / `bash scripts/api-endpoint-check.sh --extract` / `bash ~/.config/opencode/scripts/plan-lint.sh`。**未运行** `go build/test`、`npm build/smoke`、`make`、全量 pre-ready，未创建 worktree。运行期/渲染/构建证据全部由 `/work` 在 heavy 结点生成。

> 核心文档一致性：`docs/spec/ui/ui.md` §2.26 定义 H5 保留可选登录密码输入框（占位「登录密码（微信登录账户可留空）」，`type="password"`；留空提交 `{}`，非空才携带 `password`）、weapp 不渲染密码框（A34）、40923 H5 密码框下行内错误；`docs/spec/ui/ui.md` §1.6 表单准则要求显式 `boxSizing` 与可点高度基准；`docs/cases/h5-weapp-differences.md` A34 定义 H5/weapp 平台差异。本单只修 H5 密码输入框自身尺寸/内边距，使其符合既有表单基准，不改变任何文案/平台显隐/错误映射，无冲突，无需 `## Core Update`。

## 0. 任务真实性核对（只读，baseline `origin/develop` = `0e80b5bdd`）

| # | 核对项 | 实测（可复现） | 结论 |
|---|--------|----------------|------|
| F1 | Issue 报告代码是否仍在当前 develop | `git log -1 --oneline origin/develop` → `0e80b5bdd docs: update blog for batch completion`；`frontend-mobile/src/pages/AccountCancel.jsx:379-387` 仍为 `<View className="mt-3 border border-zinc-200 rounded-xl p-3"><Input className="text-sm text-zinc-800" type="password" ... /></View>`；`git status --short -- frontend-mobile/src/pages/AccountCancel.jsx` 为空 | 缺陷仍在当前 develop：外层 `View` 有 border+`p-3`，内部原生 `<input>` 自身没有任何宽度/高度/内边距样式 |
| F2 | 根因（H5 真实 DOM 形态） | `frontend-mobile/src/taro-shim.js:4-5,104-112`：`View='div'`、`Input` 渲染为原生 `input`（`password` 为真时映射 `type="password"`）；当前 `Input` 仅带 `className="text-sm text-zinc-800"`，无 `w-full`/`height`/`padding`/`boxSizing`；H5 Tailwind preflight 会清零 input 默认 padding，原生 input 仅剩文本行高（~20px）可点，外层 `p-3`（12px）区域是 div 内边距，点击不会聚焦 input | 同行 Owner 反馈：视觉偏小且实际可点区域小于外框；需把高度/内边距/全宽显式落到 `<Input>` 自身（单一控件盒），不能只留外层 `p-3` |
| F3 | 全站表单输入基准 | `frontend-mobile/src/components/AddressSelector.jsx:24-32`：`width:'100%'`、`boxSizing:'border-box'`、`height:44`、`padding:'8px 12px'`；`frontend-mobile/src/pages/Register.jsx:210`：`w-full border rounded-lg px-4 py-3`（约 46px）；`frontend-mobile/src/pages-weapp/Checkout.jsx:551`：`width:100% height:44 boxSizing:border-box padding:'8px 12px'`；`docs/spec/ui/ui.md:181`：输入框禁止 `100% + padding` 无边界盒处理，推荐显式 `boxSizing`/左右 padding；`docs/spec/ui/ui.md:182`：主操作基准 48px | 既有表单基准为 44–48px 可点高度 + 横向内边距 + `boxSizing:'border-box'`；本单选 48px 与同页 48px 提交按钮对齐，且不改变 `type="password"` |
| F4 | 同类路径扫描 | `grep -rn "type=\"password\"" frontend-mobile/src/pages/AccountCancel.jsx` → 仅 1 处（H5 分支 `:380-387`）；`grep -rn '<Input' frontend-mobile/src/pages --include='*.jsx'` 其余页面已各自带 `w-full`/显式 `style`（Register `w-full border ... px-4 py-3`，InvoiceConfirm 显式 height 40，InstrumentLoss 显式 height 36，AddressSelector height 44）；本页其它 `<Input>` 仅 H5 密码框 1 个 | 本页同类缺陷仅这一处；不扩面改其他页面（Owner 仅报注销页） |
| F5 | 既有测试盲区 | `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx:242-260`、`account-cancel-3169.test.jsx:242-251`、`account-cancel-3630.test.jsx:188-190` 只断言密码输入框存在/`type="password"`/可输入，不检查其自身 `style` 高度/宽度/内边距/盒模型；当前缺陷在 jsdom 下既有测试全绿 | 新增专用 3766 布局测试，断言输入框自身内联尺寸 + 包装去 `p-3` + 修前形态可证伪负例 |
| F6 | 目标口径是否与现有文档/平台差异冲突 | `docs/spec/ui/ui.md:2230-2232`、`docs/cases/h5-weapp-differences.md:60` A34：H5 保留可选密码框、weapp 不渲染密码框、H5 40923 行内密码错误；`#3630` 已为密码错误行加上独立块级 `View`（`account-cancel-password-error-block`，`mt-2`） | 不改变任何平台显隐/文案/错误映射；仅改 H5 密码 `<Input>` 自身盒样式与外层 `View` 包装；`#3630` 独立错误行保持 |
| F7 | 是否触碰后端/API/数据库/端点 | `bash scripts/api-endpoint-check.sh --extract` → `GET /api/users/me`、`POST /api/user/account/cancel` 均存在；本单不改 `backend/`，仅改共享 JSX 样式与测试 | 无 API/DB/migration/响应结构变更；仅只读引用既有端点 |
| F8 | 跨端共享与原生标签约束 | 页面为 `frontend-mobile/src/pages/AccountCancel.jsx`（H5 `/account-cancel` 与 weapp `pages-weapp/account-cancel/index` 同一共享 JSX）；`!env.isMiniProgram` 分支边界当前正确（weapp 无密码标签/输入/错误）；修复只使用 Taro `View`/`Input`，不新增原生 HTML 标签、weapp 样式禁区类或 inline borderWidth | 满足 AGENTS 前端流程可达性/weapp 红线；R2 用 fresh `build:weapp` + wxml 原生 HTML 探针兜底 |

## 1. 变更设计（实现前锁定）

### 1.1 共享页 `frontend-mobile/src/pages/AccountCancel.jsx`

只调整 H5 密码输入框一组 JSX（`!env.isMiniProgram` 分支内，`:379-387`），不改任何状态/提交/错误映射/平台显隐/文案：

当前：
```jsx
<View className="mt-3 border border-zinc-200 rounded-xl p-3">
  <Input
    className="text-sm text-zinc-800"
    type="password"
    value={password}
    placeholder="登录密码（微信登录账户可留空）"
    onInput={(e) => setPassword(getInputValue(e))}
    data-testid="account-cancel-password-input"
  />
</View>
```

改为单控件边框盒（外层只保留块级间距，不再用 `p-3` 装饰框制造“外框大、input 小”的落差）：
```jsx
<View className="mt-3">
  <Input
    className="w-full border border-zinc-200 rounded-xl text-sm text-zinc-800"
    style={{ width: '100%', height: 48, paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box' }}
    type="password"
    value={password}
    placeholder="登录密码（微信登录账户可留空）"
    onInput={(e) => setPassword(getInputValue(e))}
    data-testid="account-cancel-password-input"
  />
</View>
```

- 48px 在 Issue「44–48px 可点区域」区间内，并与同页 48px 提交按钮对齐；`width:'100%'` + 明确 `paddingLeft/paddingRight: 12` + `boxSizing:'border-box'` 满足 `docs/spec/ui/ui.md:181` 输入框准则。
- 边框/圆角/字号仍在可见控件自身（`border border-zinc-200 rounded-xl text-sm text-zinc-800`），点击控件任意位置都聚焦 input；不再保留外层 `p-3` + 外边框（避免双框叠加造成高度 >72px 或可点区域与视觉分离）。
- 保留 `type="password"`（H5 安全键盘/遮罩）、`value`/`onInput`、占位文案、`data-testid="account-cancel-password-input"`；保留外层 `<View>` 作为块级行容器且不引入 weapp 渲染（分支严格留在 `!env.isMiniProgram` 内，A34 不变）。
- `#3630` 的 `account-cancel-password-label` 块级容器与 `account-cancel-password-error-block`（`mt-2` 独立行）原样保留；不改 `passwordError` 映射/文案。
- 不新增 Tailwind 任意值/变体/space-y/透明度类；不写 inline `borderWidth`（不会触发 `check-inline-border-style.sh`）；不改其它文件与代码路径。

### 1.2 新增布局渲染测试 `frontend-mobile/scripts/page-smoke/account-cancel-3766.test.jsx`

复用 `account-cancel-3630.test.jsx` 的 platform mock / `MemoryRouter` / `@testing-library/react` 模式，使用真实 `render(` + `fireEvent` + `screen`（jsdom + `src/taro-shim.js`：`View`→`div`、`Input`→原生 `input`）：

- helper `isBaselinePasswordInput(el)`（断言 `el.tagName === 'INPUT'`、`el.type === 'password'`、`height` 在 44–48px 区间、`style.width === '100%'`、`style.boxSizing === 'border-box'`、`paddingLeft >= 12`、`paddingRight >= 12`、`className` 含 `w-full`/`border`/`rounded-xl`/`border-zinc-200`）。
- helper `isSoleControlInUnthemedWrapper(el)`（断言 `el.parentElement.tagName === 'DIV'`、父级 `className` 含 `mt-3` 且不含 `p-3`/`border`、父级仅 1 个子元素且就是该 `input`）。
- helper `blockOwned(el, cls)` 复用 #3630 语义（错误行位于独立块级 `View` 容器，父容器带 `mt-2` 且只承载该行文本）。
- **AC3766-H5-INPUT-BASELINE**（`env.isMiniProgram=false`，`/users/me` 返回 `phone=13800008926`）：
  - 等待只读账号加载为 `138****8926`；断言 `account-cancel-password-input` 存在、`type === 'password'`、`isBaselinePasswordInput(input)` 为真、`isSoleControlInUnthemedWrapper(input)` 为真；
  - 断言 `input.style.height === '48px'`、`paddingLeft/Right` 各 `12px`、`boxSizing === 'border-box'`；`fireEvent.input(input, {target:{value:'pw-3766'}})` 后 `input.value === 'pw-3766'`；
  - 触发 40923：点击提交（mock `dialog.confirm` 返回 true + POST 返回 409/40923）→ `waitFor` `account-cancel-password-error` 可见且文本含「请重新输入密码」；断言 `blockOwned(error, 'mt-2')` 为真、`account-cancel-password-error-block` 为独立块级行且不嵌套进 input 的父容器（密码错误行与输入框分行）；
  - 输出 token：`CANCEL3766_H5_RENDER_ERRORS=0`、`CANCEL3766_H5_INPUT_PRESENT=1`、`CANCEL3766_H5_INPUT_TYPE_PASSWORD=1`、`CANCEL3766_H5_INPUT_HEIGHT_PX=48`、`CANCEL3766_H5_INPUT_BOXSIZING=1`、`CANCEL3766_H5_INPUT_FULL_WIDTH=1`、`CANCEL3766_H5_INPUT_PADDING_PX=12`、`CANCEL3766_H5_INPUT_BORDERED=1`、`CANCEL3766_H5_WRAPPER_NO_P3=1`、`CANCEL3766_H5_PASSWORD_VALUE_OK=1`、`CANCEL3766_H5_PASSWORD_ERROR_BLOCK=1`。
- **AC3766-H5-LEGACY-NEGATIVE**（可证伪负例）：内联定义 `LegacySmallPasswordInput`，复刻修前结构（`<View className="mt-3 border border-zinc-200 rounded-xl p-3"><Input className="text-sm text-zinc-800" type="password" data-testid="legacy-password-input" /></View>`）；同一 `isBaselinePasswordInput` 必须为 false 且 `isSoleControlInUnthemedWrapper` 为 false（父级含 `p-3`/`border`），输出 `CANCEL3766_H5_LEGACY_SMALL_RED=1`，证明 R1 断言不是恒真。
- **AC3766-WEAPP-A34**（`env.isMiniProgram=true`）：渲染页面，断言 `account-cancel-password-input` / `account-cancel-password-label` / `account-cancel-password-error-block` / `account-cancel-password-error` 均不存在（A34 无密码区）、`renderErrors=0`；输出 `CANCEL3766_WEAPP_RENDER_ERRORS=0`、`CANCEL3766_WEAPP_PASSWORD_ABSENT=1`。
- token 由 `console.info` 输出，由 `scripts/verify-3766.sh r1` 采集；不修改既有 `account-cancel-3614/3169/3630/3693` 测试文件。

### 1.3 新增证据 runner `scripts/verify-3766.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance`（dirty 只统计 tracked 产品代码，排除 `docs/evidence/3766` 与 `tmp`）；末行由 `verify_lib_finish 3766` 对账后输出 `RESULT: PASS|FAIL`；支持 `r1` / `r2` / `all`；重命令逐条经 `heavy-run.sh --scope host`（Node 22，不跑全量套件避免 P20 `E_LOCAL_FULL_SUITE`）；产物只写 `docs/evidence/3766/R*.txt`。
- `r1`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/account-cancel-3766.test.jsx -t AC3766 --reporter=verbose`；采集并核对全部 R1 token 与 `CANCEL3766_VITEST_EXIT=0` → `docs/evidence/3766/R1-input-baseline-render.txt`。
- `r2`：Node 22：ESLint（`--no-ignore src/pages/AccountCancel.jsx scripts/page-smoke/account-cancel-3766.test.jsx`，`no-undef=0`）→ 定向 vitest 回归（`account-cancel-3766.test.jsx` + 既有 `account-cancel-3614.test.jsx` / `account-cancel-3169.test.jsx` / `account-cancel-3630.test.jsx` / `account-cancel-3693.test.jsx`）→ fresh `npm run build:h5` → fresh `npm run build:weapp` → `dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 交互/媒体标签探针；采集并核对 `CANCEL3766_ESLINT_EXIT=0`、`CANCEL3766_ESLINT_UNDEF=0`、`CANCEL3766_REGRESSION_VITEST_EXIT=0`、`CANCEL3766_H5_BUILD_EXIT=0`、`CANCEL3766_WEAPP_BUILD_EXIT=0`、`CANCEL3766_WEAPP_RAW_HTML_COUNT=0` → `docs/evidence/3766/R2-lint-build-regression.txt`。
- `docs/evidence/3766/plan.md`、`docs/evidence/3766/evidence.json`、`docs/evidence/3766/pre-ready-3766.json` 在 fix commit 后由 `/work` 生成并持久化；`checks_applied` 含 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。

### 1.4 跨端/角色可达性说明（内联最小步骤）

| 角色 | 进入条件 | 看到的密码区 | 可操作控件 | 判定 |
|------|---------|-------------|-----------|------|
| 已登录顾客（H5） | 我的 → 会员中心 → 注销账号（`/account-cancel`）；`ProtectedRoute` | 「登录密码」标签 + 可选密码输入框（48px 全宽、边框圆角、`type=password`、占位「登录密码（微信登录账户可留空）」） | 可在任意位置点击输入密码；错误时密码框下方独立错误行 | 本单只改输入框自身尺寸/内边距，控件更易见易点，流程不变 |
| 已登录顾客（weapp） | 我的 → 会员中心 → 注销账号（`pages-weapp/account-cancel/index`） | 无密码区（A34） | 无密码输入控件；保留 4 条说明 + 只读账号 + 48px 提交按钮 | 不渲染密码区（负向断言保留） |
| 员工账户 | 同入口，服务端返回 40303 | 页面同上 | 终态提示禁用提交 | 行为不变 |

### 1.5 既有断言/文档契约

- **既有自动化断言**：无翻转。不修改 `account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx`、`account-cancel-3630.test.jsx`、`account-cancel-3693.test.jsx`；新增 `account-cancel-3766.test.jsx`，R2 将如前五项作为回归套件运行。
- **既有文档契约**：不翻转。`docs/spec/ui/ui.md` §2.26 行 2230 已声明 H5 可选密码框/`type=password`/占位，A34 已声明 weapp 不显示密码框；本次不改变任何平台差异或文案，无需 `## Core Update`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 注销页「登录密码」输入框视觉偏小、文字贴边 | H5 `/account-cancel` 打开，用户看到密码框被包在 12px padding 的外框里，里面原生 input 只有一行文字高 | `AccountCancel.jsx:379-380` 只有外层 `<View className="... p-3">`，内部 `<Input className="text-sm text-zinc-800">` 没有 width/height/padding/boxSizing | #3614/#3169/#3630 只断言密码框存在、`type=password`、可输入与错误文本，不查 input 自身尺寸样式 | 本页仅此 1 处 `type=password` 输入；其他页面 Input 多已显式 height/padding（AddressSelector 44px、InvoiceConfirm 40px、Register `px-4 py-3`） | `AccountCancel.jsx` 把 48px 高度、全宽、横向 padding、`boxSizing` 与边框圆角放到 `<Input>` 自身，外层仅留 `mt-3` 块级行容器 | R1 `AC3766-H5-INPUT-BASELINE` 断言 input 自身 `height=48px`/`width=100%`/`padding=12px`/`boxSizing=border-box`；`AC3766-H5-LEGACY-NEGATIVE` 复刻旧 `p-3` 包装 + 裸 input，同一断言必须判红 `LEGACY_SMALL_RED=1` | R1 渲染级 DOM/内联样式断言 + R2 ESLint/vitest 回归 + fresh build；issue 验收阶段人工截图对照（deployment-side） |
| 点击外框 padding 区域不聚焦输入（可点区域小于视觉外框） | 用户点密码框外框边缘/四角，未聚焦 input，光标不出现 | 边框与 `p-3` 在外层 `View`（div），点击 div 不会把焦点传给内部 `<input>`；原生 input 实际可点区域只有其自身体积 | 旧测试用 `fireEvent.input(input, ...)` 直接驱动 input，未测量可点元素与视觉框是否同一控件 | H5 密码区仅 1 处；其他页面直接给 Input 加 border/padding（点击控件即聚焦） | 同上：删除外层 `p-3`/border 装饰壳，把 border/圆角/全宽/48px 高度/横向 padding 全部落在 `<Input>` 自身 | R1 `isSoleControlInUnthemedWrapper` 断言 input 父级 `mt-3` 无 `p-3`/border 且父级仅含该 input；`WRAPPER_NO_P3=1`；旧结构下父级带 `p-3`/border 断言为 false | R1 DOM 结构断言（父级 class 与子元素唯一性）+ 真实 `render(`；验收阶段真机/浏览器点按检查 |
| 添加 padding 后宽度按 content-box 溢出或文字右侧贴边 | Tailwind/preflight 在 H5 虽有 border-box reset，但 weapp 无 preflight；未来若复用生成 class 可能 content-box 计算 | 依赖 `width:100% + padding` 而未显式 `boxSizing:'border-box'`（`docs/spec/ui/ui.md:181` 反例） | 仅看源码 class/构建成功无法发现运行期总宽超出卡片 | 其他输入框（AddressSelector 已显式 boxSizing；部分页面依赖 `w-full px-*`） | 在 `<Input>` 内联显式 `width:'100%'`、`paddingLeft/Right:12`、`boxSizing:'border-box'`、`height:48`（对齐既有表单基准写法） | R1 断言 `style.boxSizing === 'border-box'`、`width === '100%'`、左右 padding 各 12px、`INPUT_BOXSIZING=1` / `INPUT_FULL_WIDTH=1` / `INPUT_PADDING_PX=12`；旧结构缺 style 即判红 | R1 内联样式断言 + 计划 Decision Lock 明确推荐写法；不新增 Tailwind 任意值类 |
| 修密码框时破坏密码错误行独立布局（#3630 回归） | POST 返回 409/40923，密码错误红字出现在输入框同一行/紧贴无间距 | 重排密码区 JSX 时误删 `passwordError` 的 `View` 包裹或把它塞进 input 容器 | 既有 #3630 测试只校验错误文本存在与 `blockOwned`，本轮若不回归运行可能被新结构破坏 | `account-cancel-password-error-block`、`account-cancel-password-label`（#3630 产物） | 保持 #3630 独立块级 `View` 不动；仅替换输入控件包装，不触碰错误块与标签块 | R1 在 40923 场景断言 `blockOwned(error,'mt-2')` 且错误块是 input 所在行容器的兄弟行（`PASSWORD_ERROR_BLOCK=1`）；R2 回归运行 #3630 测试 | R1 交互+布局断言 + R2 定向回归清单包含 `account-cancel-3630.test.jsx` |
| 修 H5 输入框时误改平台分支，weapp 重新出现密码区 | 编辑 JSX 时移动 `!env.isMiniProgram` 边界或把新 `<View>` 放到分支外 | 跨端共享 JSX 条件分支边界粗心（A34 要求 weapp 不显示密码框与标签） | 既有测试有 weapp 断言，但不同版本 mock/渲染变化可能漏掉新包装 | `!env.isMiniProgram` 分支（标签/输入/错误块）与 weapp 薄壳 `pages-weapp/account-cancel/index` | 仅修改分支内部 `<Input>` 与其紧邻外层 `View`；保持 `!env.isMiniProgram ? (...) : null` 完全不变 | R1 weapp 用例断言 4 个密码相关 testid 均不存在且 `WEAPP_RENDER_ERRORS=0` / `WEAPP_PASSWORD_ABSENT=1`；R2 fresh weapp build + wxml 探针 | R1 双端渲染（`isMiniProgram` false/true）+ R2 weapp 构建探针 + Out of Scope 明确不改 A34 |
| 安全输入类型退化（明文输入/键盘类型变化） | 调整 JSX 时误删 `type="password"` 或改成 `password` 布尔 prop 在 H5 shim 行为差异 | H5 原生 `<input>` 需要 `type="password"` 才有遮罩与密码键盘；Taro weapp 用布尔 `password`，本分支为 H5-only 继续用 `type="password"` | 仅断言可输入值/文案不能证明输入框仍是密码掩码类型 | 旧代码 `Input ... type="password"`；H5 shim `taro-shim.js:108-112` 当 `password` 布尔时也映射为 password | 保留 `type="password"` 原样不动，仅新增 className/style | R1 断言 `input.type === 'password'`（`H5_INPUT_TYPE_PASSWORD=1`）且 `fireEvent.input` 后值正确（`PASSWORD_VALUE_OK=1`）；R2 既有 3614/3169 密码回归 | R1 类型+交互断言 + R2 回归套件覆盖 3169/3614/3630/3693 |
| 引入 weapp 样式禁区类/原生 HTML 标签导致编译后静默失效或 wxml 探针失败 | 使用 `h-[48px]`/`hover:`/`space-y-*` 等禁区类或原生 `div/input` 替代 Taro 组件 | 误把 H5 调试写法带入共享 JSX，或为放大输入框改用原生标签 | 仅 jsdom 渲染不体现 weapp 编译产物；旧测试未跑 wxml 探针 | 共享页所有控件与样式（仅 Taro `View`/`Text`/`Input`/`Button`/`ScrollView`） | 新样式使用内联 `style` 与既有安全 Tailwind 类（`w-full border border-zinc-200 rounded-xl text-sm text-zinc-800`），不新增禁区类/原生标签；保持 Taro `Input` | R2 fresh `build:weapp` exit 0 + `dist-weapp/**/*.wxml` 原生 HTML 探针 `WEAPP_RAW_HTML_COUNT=0` + fresh `build:h5` exit 0 | R2 构建+探针；代码评审检查新增行无 `[...]`/变体/space-y 类与原生标签 |
| 样式改动引入 JS/JSX 语法错误或 `no-undef`（测试 helper 未定义等） | 手改 JSX props/样式对象语法错误，或新测试引用未定义 helper/import | 编辑错误/测试 mock 不全 | 只跑旧测试或缓存可能漏检 | `frontend-mobile/src/pages/AccountCancel.jsx`、新 `account-cancel-3766.test.jsx` | R2 ESLint 覆盖两个变更文件并跑定向 vitest（新测试 + 既有 3614/3169/3630/3693 回归） | R2 `ESLINT_EXIT=0`、`ESLINT_UNDEF=0`、`REGRESSION_VITEST_EXIT=0`；任一非 0 即判红 | R2 合同行 + pre-ready gate |
| 修复被扩大到其他页面/共享组件，改变无关页面布局（回归面扩大） | 为统一基准改共享 Input 组件或其他路由页面 | 把单页缺陷误判为全局重构（Issue 仅报告注销账号 H5 页） | 本次矩阵只验证注销页；若扩面则无对应证据 | Register/AddressSelector/InvoiceConfirm/Checkout 等既有 Input 写法各不相同，均已有独立用例/验收 | 限制修复在 `AccountCancel.jsx` H5 密码框单组 JSX，不新增共享组件、不改其他页面 | R2 回归清单覆盖 4 个既有注销页测试文件与双端构建；Files 仅列本单 3 个实现/测试/runner 文件 + 证据 | Decision Lock D1/D2 与 Out of Scope 锁定范围；评审 diff 仅允许目标页与新增测试/runner |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 注销页密码输入框改为自身全宽 48px 高、左右 12px padding、`boxSizing:border-box` 的单控件边框盒（外层仅 `mt-3` 无 `p-3`/border）；保留 `type=password` 与值输入；40923 密码错误仍在 input 下方独立 `mt-2` 块级行；修前 `p-3` 包装 + 裸 input 负例被同一断言判红；weapp 仍无密码区（A34）；`render(` + `fireEvent` + `screen` 断言 | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3766.test.jsx` | `bash scripts/verify-3766.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`，`MemoryRouter` `/account-cancel`，`@testing-library/react`） | H5 `isMiniProgram=false` + `/users/me` 返回 `phone=13800008926` + 409/40923；weapp `isMiniProgram=true`；`LegacySmallPasswordInput` 修前负例 | mobile H5 + weapp 共享 JSX（jsdom 双分支渲染，`View`→`div` / `Input`→原生 `input` 与 `taro-shim.js` 一致） | H5：input 存在且 `type=password`；`style.height=48px`、`width=100%`、`boxSizing=border-box`、左右 padding 各 12px；className 含 `w-full`/`border`/`rounded-xl`/`border-zinc-200`；父级为 `mt-3` 且无 `p-3`/border 且仅含该 input；输入 `pw-3766` 后值保留；40923 错误文本含「请重新输入密码」且在 `mt-2` 独立块级容器内、不嵌套于 input 容器；旧结构负例 `isBaselinePasswordInput=false`；weapp：密码 label/input/error 全不存在且 0 渲染错误 | `bash scripts/verify-3766.sh r1` → `docs/evidence/3766/R1-input-baseline-render.txt` |
| R2 变更源文件与新增测试 ESLint（`no-undef=0`）+ 定向 vitest 回归（新 3766 + 既有 3614/3169/3630/3693，含真实 `render(` 用例）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `scripts/verify-3766.sh`、`frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3766.test.jsx` | `bash scripts/verify-3766.sh r2`（Node 22；重命令经 `heavy-run.sh --scope host`） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5 + weapp 构建与移动端定向回归渲染 | ESLint exit 0 且 `no-undef=0`；定向 vitest exit 0；`build:h5` / `build:weapp` exit 0；`dist-weapp` wxml（排除 `base.wxml`）原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3766.sh r2` → `docs/evidence/3766/R2-lint-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` 断言 H5 密码输入框自身尺寸样式、去 `p-3` 包装、40923 错误独立块级行、weapp 无密码区与修前旧结构可证伪负例 |
| R2 | render+command | ESLint + 定向 vitest 回归（新 3766 + 既有 3614/3169/3630/3693，含真实 `render(` 渲染用例）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | jsdom + `MemoryRouter` `/account-cancel` + platform mock；H5 `isMiniProgram=false`，`/users/me` 返回 `phone=13800008926`；`dialog.confirm` 返回 true；POST 返回 409/40923（`message='注销确认失败，请重新输入密码'`）；weapp `isMiniProgram=true`；`LegacySmallPasswordInput` 负例（`p-3` 外框 + 裸 input） | `bash scripts/verify-3766.sh r1`（vitest `account-cancel-3766.test.jsx -t AC3766`） | `docs/evidence/3766/R1-input-baseline-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CANCEL3766_H5_RENDER_ERRORS=0` `CANCEL3766_H5_INPUT_PRESENT=1` `CANCEL3766_H5_INPUT_TYPE_PASSWORD=1` `CANCEL3766_H5_INPUT_HEIGHT_PX=48` `CANCEL3766_H5_INPUT_BOXSIZING=1` `CANCEL3766_H5_INPUT_FULL_WIDTH=1` `CANCEL3766_H5_INPUT_PADDING_PX=12` `CANCEL3766_H5_INPUT_BORDERED=1` `CANCEL3766_H5_WRAPPER_NO_P3=1` `CANCEL3766_H5_PASSWORD_VALUE_OK=1` `CANCEL3766_H5_PASSWORD_ERROR_BLOCK=1` `CANCEL3766_H5_LEGACY_SMALL_RED=1` `CANCEL3766_WEAPP_RENDER_ERRORS=0` `CANCEL3766_WEAPP_PASSWORD_ABSENT=1` `CANCEL3766_VITEST_EXIT=0` | input 仍无自身 height/width/padding（回到旧 `p-3` + 裸 input 结构）→ `*_HEIGHT_PX`/`CANCEL3766_H5_INPUT_BOXSIZING`/`*_FULL_WIDTH`/`*_PADDING_PX`/`*_WRAPPER_NO_P3`/`*_BORDERED` 归零；输入值丢失 → `PASSWORD_VALUE_OK` 归零；40923 错误行不独立或文本缺失 → `PASSWORD_ERROR_BLOCK` 归零；`type=password` 丢失 → `INPUT_TYPE_PASSWORD` 归零；旧结构负例被误判通过 → `LEGACY_SMALL_RED` 归零；weapp 出现密码区 → `WEAPP_PASSWORD_ABSENT` 归零；vitest 失败 → `VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22；`AccountCancel.jsx` + `account-cancel-3766.test.jsx`；定向 vitest 回归（3766 + 3614 + 3169 + 3630 + 3693）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3766.sh r2`（ESLint + 定向 vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3766/R2-lint-build-regression.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CANCEL3766_ESLINT_EXIT=0` `CANCEL3766_ESLINT_UNDEF=0` `CANCEL3766_REGRESSION_VITEST_EXIT=0` `CANCEL3766_H5_BUILD_EXIT=0` `CANCEL3766_WEAPP_BUILD_EXIT=0` `CANCEL3766_WEAPP_RAW_HTML_COUNT=0` | ESLint 失败或 `no-undef>0` → `ESLINT_EXIT` / `ESLINT_UNDEF` 非期望值；定向或回归 vitest 失败 → `REGRESSION_VITEST_EXIT` 非 0；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT` 非 0；wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT` 非 0；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3766`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在该产物内出现且值等于合同期望值。
- ID set：R1 为 15 个 token `{CANCEL3766_H5_RENDER_ERRORS, CANCEL3766_H5_INPUT_PRESENT, CANCEL3766_H5_INPUT_TYPE_PASSWORD, CANCEL3766_H5_INPUT_HEIGHT_PX, CANCEL3766_H5_INPUT_BOXSIZING, CANCEL3766_H5_INPUT_FULL_WIDTH, CANCEL3766_H5_INPUT_PADDING_PX, CANCEL3766_H5_INPUT_BORDERED, CANCEL3766_H5_WRAPPER_NO_P3, CANCEL3766_H5_PASSWORD_VALUE_OK, CANCEL3766_H5_PASSWORD_ERROR_BLOCK, CANCEL3766_H5_LEGACY_SMALL_RED, CANCEL3766_WEAPP_RENDER_ERRORS, CANCEL3766_WEAPP_PASSWORD_ABSENT, CANCEL3766_VITEST_EXIT}`；R2 为 6 个 token `{CANCEL3766_ESLINT_EXIT, CANCEL3766_ESLINT_UNDEF, CANCEL3766_REGRESSION_VITEST_EXIT, CANCEL3766_H5_BUILD_EXIT, CANCEL3766_WEAPP_BUILD_EXIT, CANCEL3766_WEAPP_RAW_HTML_COUNT}`。
- language：用户文案逐字断言「登录密码」「注销确认失败，请重新输入密码」（错误展示文本含「请重新输入密码」）；占位文案保持「登录密码（微信登录账户可留空）」；不得出现确认输入框/确认错误节点。
- derived values：高度为 48px（允许区间 44–48px，本单锁定 48），左右 padding 12px（`PADDING_PX=12`），盒模型 `border-box`，布尔标志为 1 或 0，退出码为 0。
- title/section order：R1 先等待 `/users/me` 只读账号加载（`138****8926`）再断言输入框与包装；40923 场景先 `fireEvent.input` 输入 `pw-3766` 再 `fireEvent.click` 提交并 `waitFor` 错误节点；weapp 用例在 `env.isMiniProgram=true` 下独立渲染。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3766` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`build` 包含该 commit 短码。
- negative：见各 G0 行 negative 列；任一反例出现，对应 token 非期望值或 `contract-tokens.sh --verify` 判 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3766.sh r1` | `docs/evidence/3766/R1-input-baseline-render.txt` | `CANCEL3766_H5_RENDER_ERRORS=0` `CANCEL3766_H5_INPUT_PRESENT=1` `CANCEL3766_H5_INPUT_TYPE_PASSWORD=1` `CANCEL3766_H5_INPUT_HEIGHT_PX=48` `CANCEL3766_H5_INPUT_BOXSIZING=1` `CANCEL3766_H5_INPUT_FULL_WIDTH=1` `CANCEL3766_H5_INPUT_PADDING_PX=12` `CANCEL3766_H5_INPUT_BORDERED=1` `CANCEL3766_H5_WRAPPER_NO_P3=1` `CANCEL3766_H5_PASSWORD_VALUE_OK=1` `CANCEL3766_H5_PASSWORD_ERROR_BLOCK=1` `CANCEL3766_H5_LEGACY_SMALL_RED=1` `CANCEL3766_WEAPP_RENDER_ERRORS=0` `CANCEL3766_WEAPP_PASSWORD_ABSENT=1` `CANCEL3766_VITEST_EXIT=0` | 同左 | input 自身无 height/width/padding/boxSizing/border 或仍在 `p-3` 包装内；输入值丢失；40923 错误不独立分行或文本缺失；`type=password` 丢失；旧结构负例未被判红；weapp 渲染密码区；vitest 非 0，均使对应 token 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3766.sh r2` | `docs/evidence/3766/R2-lint-build-regression.txt` | `CANCEL3766_ESLINT_EXIT=0` `CANCEL3766_ESLINT_UNDEF=0` `CANCEL3766_REGRESSION_VITEST_EXIT=0` `CANCEL3766_H5_BUILD_EXIT=0` `CANCEL3766_WEAPP_BUILD_EXIT=0` `CANCEL3766_WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 `no-undef>0`；定向/回归 vitest 失败；H5/weapp 构建失败；wxml 命中原生 HTML 交互/媒体标签；跑全量套件触发 P20 `E_LOCAL_FULL_SUITE` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3766/R1-input-baseline-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3766/R2-lint-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 当前实现 = `frontend-mobile/src/pages/AccountCancel.jsx:379-387`（外层 `p-3` 盒 + 无尺寸样式的 `<Input className="text-sm text-zinc-800" type="password">`）；② H5 渲染映射 = `frontend-mobile/src/taro-shim.js:4-5,104-112`（`View`→`div`，`Input`→原生 `input` 且 `password`/`type` 保留）；③ 全站表单输入基准 = `frontend-mobile/src/components/AddressSelector.jsx:24-32`（`width:100% boxSizing:border-box height:44 padding:8px 12px`）、`frontend-mobile/src/pages/Register.jsx:210`（`w-full border rounded-lg px-4 py-3`）、`frontend-mobile/src/pages-weapp/Checkout.jsx:551`（height 44）；④ UI 目标口径 = `docs/spec/ui/ui.md` §2.26（H5 可选密码框 `type=password`、weapp 不渲染密码框）与 §1.6 输入框准则（`boxSizing` / 高度基准）；⑤ 平台差异权威 = `docs/cases/h5-weapp-differences.md:60` A34；⑥ 既有回归 = `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx`、`account-cancel-3630.test.jsx`、`account-cancel-3693.test.jsx`（不修改，R2 运行）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log -1 -- frontend-mobile/src/pages/AccountCancel.jsx`；`git grep -n 'CANCEL3766_' origin/develop`（应 0 命中）；若开工时发现该页密码输入框已自带 48px/全宽/boxSizing 样式（他人已落地同修复），按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖；若发现 `env.isMiniProgram` 分支已被改成 weapp 渲染密码区，按 plan_gap 回 Architect，不自行改变 A34。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/main.go` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行；`AccountCancel.jsx` 既有只读账号请求 | 只读引用（R1 测试 mock 该路径；不改端点/响应结构） |
| `POST /api/user/account/cancel` | `backend/main.go` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行；`AccountCancel.jsx` 既有注销请求 | 只读引用（R1 测试 mock 409/40923；不改请求体/端点） |

  `bash scripts/api-endpoint-check.sh --extract | grep -E '^(GET|POST) /api/(users/me|user/account/cancel)$'` 输出上述 2 条完整路径，均存在于 `backend/main.go`；`bash scripts/api-endpoint-check.sh --check tmp/plan-3766.md` 要求 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：页面 smoke 使用 vitest + jsdom + `@tarojs/components` → `src/taro-shim.js` + `@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；**盲区**：jsdom 不加载 Tailwind 计算样式，也不执行真实微信原生渲染/真机，因此 R1 断言内联样式属性（`height/width/padding/boxSizing`）与 DOM 父子结构（`Input` 自身即唯一控件盒、无 `p-3` 装饰壳），并把 className 边框/圆角作为静态属性一并断言；R2 以 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真机/浏览器视觉与点击区域截图属 issue 验收阶段（deployment-side/manual），不在本单自动证据内。`select-checks.sh` 输出见头部；未选模块按内联最小步骤处理，记录 `SKIP:CHECK_NOT_SELECTED` 与未识别标签于 Decision Lock D6。analyze 阶段只读，未运行任何重命令。
- **损坏输入拒绝规则**：`/users/me` 失败或无手机号时沿用 #3614 回退「当前登录账号」且不得阻断提交；40923 仅在 H5 落 `passwordError`、weapp 落顶部 `formError`（既有语义，R1 验证 H5 40923 独立错误行）；不引入新的输入解析逻辑；清空密码框仍发送 `{}`（既有 #3614 语义，R2 回归覆盖）。
- **数据初始化/执行顺序**：修改 `AccountCancel.jsx` H5 密码输入框 JSX → 新增 `account-cancel-3766.test.jsx` → 新增 `scripts/verify-3766.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3766.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3766/evidence.json` 与 `docs/evidence/3766/pre-ready-3766.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复点锁定为 `AccountCancel.jsx` H5 密码输入框单组 JSX：外层 `<View className="mt-3">` 去 `border`/`p-3`；`<Input>` 自身 `className="w-full border border-zinc-200 rounded-xl text-sm text-zinc-800"` + 内联 `width:'100%'`、`height:48`、`paddingLeft:12`、`paddingRight:12`、`boxSizing:'border-box'`；保留 `type="password"`/`value`/`onInput`/placeholder/`data-testid` | Architect（Issue #3766 期望：44–48px 可点区域、显式 `boxSizing`；`docs/spec/ui/ui.md` §2.26 与 §1.6；同页 48px 提交按钮基准） | 已锁定：48px 在 44–48 区间，全宽 border-box 单控件盒 | 开工发现更严格全站输入高度规格/design token → 回 Architect 更新计划，不自行改区间 |
| D2 不改后端/API/DB/migration/其他页面/共享 Input 组件/文案与平台显隐逻辑；`env.isMiniProgram` 分支与 A34 保持 #3614 口径；`#3630` 独立 `passwordError` 块与标签块原样保留 | Architect（Issue #3766 仅 H5 注销页密码框尺寸；A34 保持 weapp 无密码框） | 已锁定：`## Out of Scope` 显式排除后端、端点、文档、其他页面、weapp 密码区 | 开工发现平台分支或错误块已被改动 → 按 plan_gap/plan_stale 回 Architect，不改 A34 |
| D3 测试必须真实 `render(` + `fireEvent` + `screen` 断言 H5 input 自身尺寸/盒模型/包装去 `p-3`/错误独立行/weapp 无密码区，并带修前 `p-3` + 裸 input 负例；禁止只用构建/字符串扫描代替布局验证；R2 补齐 ESLint + 定向回归 + fresh 双端构建 + wxml 探针 | Architect（verification-matrix §2.1 UI 行与 `AGENTS.md` 前端流程可达性） | 已锁定：R1 含 15 个 token 与 `LegacySmallPasswordInput` 负例；R2 为 lint/build/回归/探针，不冒充布局证据 | 无 |
| D4 不修改核心文档（`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`docs/spec/api/api.md`）：现有文档已定义 H5 可选密码框/weapp 无密码区/40923 行内错误与表单输入基准，属实现对齐而非规格变更 | Architect | 已锁定：无 `## Core Update`，Files 不含文档；若评审要求把 48px 写入 §2.26，另立 Follow-up 不阻塞本单 | 无 |
| D5 不翻转既有断言：不修改 `account-cancel-3614.test.jsx` / `account-cancel-3169.test.jsx` / `account-cancel-3630.test.jsx` / `account-cancel-3693.test.jsx`；新增专用 `account-cancel-3766.test.jsx`；R2 运行五者定向回归；不跑全量 `npm run smoke` / `go test ./...` / 全量 pre-ready | Architect | 已锁定：R2 只跑定向回归 + ESLint + 双端 fresh build + wxml 探针；全量回归由批次 gate 承担 | 既有回归失败 → 核对是否本单引入，不修改既有断言 |
| D6 标签与检查模块：标签 `frontend-layout` / `cross-platform` 为 `WARN:CHECK_UNKNOWN_TAG`（自定义描述标签，不派生模块），`status:todo`/`bug` 为流程/缺陷标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤（`SKIP:CHECK_NOT_SELECTED`）；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility` | Architect | 已登记；无未知业务标签；本单不新增 console 诊断，`diag-feasibility` 内联结论为不适用 | 无 |
| D7 证据 runner 按 #3046 契约：`scripts/verify-3766.sh` `source scripts/verify-lib.sh`，产物写 `docs/evidence/3766/R*.txt`（非 tmp），首行 provenance 末行 `RESULT: PASS`，重命令经 `heavy-run.sh --scope host`；`docs/evidence/3766/plan.md`、`evidence.json`、`pre-ready-3766.json` 持久化并在 Files 列出 | Architect | 已锁定：Evidence Contract / Artifact Provenance / Files 均按此声明 | 对账失败按 `verify_lib_finish` 返回 FAIL，不放行 |

## Out of Scope

- 不改后端任何代码（`backend/` 无 diff）：不改 `user_account_cancel.go` 的请求字段/错误码/频控/锁定/IAM 终态写；不改 `GET /api/users/me` 响应结构、API 契约、模型、数据库/migration。
- 不改 `AccountCancel.jsx` 的只读账号展示文案/脱敏规则/`/users/me` 请求逻辑、错误映射/阻断卡片（40921/40922）/跳转路由/倒计时/终态按钮、二次确认弹窗逻辑、提交 body 与成功清理会话逻辑。
- 不改变 weapp 分支（A34：无密码标签/输入/错误区）；不恢复 #3614 已移除的逐字确认输入框/`confirmError`。
- 不改 `docs/spec/ui/ui.md` / `docs/cases/h5-weapp-differences.md` / `docs/spec/api/api.md` 等核心文档；不新增 H5↔weapp 平台差异。
- 不改其他页面或共享 Input 组件（不改 Register/AddressSelector/Checkout/InvoiceConfirm 等页面的输入框写法）；不处理同批其他 follow-up（如 #3765 非入口 H5 页面标题栏/返回按钮、#3764 员工个人中心金刚区布局）；不新增「设置」入口。
- 不修改 `account-cancel-3614.test.jsx` / `account-cancel-3169.test.jsx` / `account-cancel-3630.test.jsx` / `account-cancel-3693.test.jsx`。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate；全量回归由批次 gate 承担；analyze 阶段不运行任何重命令。
- 不含预生产部署/小程序上传/真机复测/浏览器截图对照（属 issue 验收阶段人工核对；本单自动证据为 R1 渲染结构 + 内联样式断言与 R2 双端构建/回归，不冒充截图）。

### Workload

- Size: S
- Basis: 1 个前端源文件（`AccountCancel.jsx` H5 密码框单组 JSX）+ 1 个新 page-smoke 布局测试 + 1 个新证据 runner + 2 条证据合同行；无后端/迁移/文档/配置改动
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3766.test.jsx`
- `scripts/verify-3766.sh`

证据产物：

- `docs/evidence/3766/plan.md`
- `docs/evidence/3766/R1-input-baseline-render.txt`
- `docs/evidence/3766/R2-lint-build-regression.txt`
- `docs/evidence/3766/evidence.json`
- `docs/evidence/3766/pre-ready-3766.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

