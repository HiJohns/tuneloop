## Accepted Plan (Rev 1)

Issue: #3573 — [Bug][weapp] FaceVerify 的 `<Text onClick>` 在重渲染时触发 Taro 4.2.0 removeEventListener 崩溃（Cannot read properties of undefined (reading '_num')）
Checks-Index: v1

Tags: bug, code:js, frontend-ux

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M" --files "frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/src/platform/taroRuntimeCompat.js,frontend-mobile/src/app.tsx,frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx,frontend-mobile/scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx,scripts/verify-3573.sh,docs/evidence/3573/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` 为流程/规模标签，非任务特征（登记于 Decision Lock D-5）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与依赖源码阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` / `docs/spec/features.md` 相关段落；本单为 weapp 运行时崩溃修复，不改变产品口径、字段、路由或文案，无与核心文档冲突，**不需要 `## Core Update`**。

## 现状核对（只读，baseline `origin/develop` @ `875d456cf`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `FaceVerify.jsx` weapp 出口仍有两个 `<Text onClick>`：静态/自动态通用 `renderExitControls()` 的「暂不实名认证？前往退出登录」，以及手动采集态顶部「返回」「暂不实名认证？前往退出登录」 | `frontend-mobile/src/pages/FaceVerify.jsx:282-299`（L291-297 为 `<Text data-testid onClick>`）、`1138-1149`（L1139-1148 两个 `<Text data-testid onClick>`）；其余出口/返回按钮已用 `<View onClick><Text>`（L284-290、L1124、L1300、L1312） |
| 2 | `getComponentsAlias` 的 extraList 只有 `StaticView/StaticImage/StaticText/PureView/CatchView/ClickView`，没有 `pure-text` / `pure-image`；`Text` 元件在 `data-testid`/`style`/`class` 之外无其他提取属性时 `isHasExtractProp=false` → `removeEventListener` 计算 `pure-${name}` 后查 `componentsAlias[value]._num` 会读取 `undefined._num` | `frontend-mobile/node_modules/@tarojs/shared/dist/index.cjs.js:955-966`；`frontend-mobile/node_modules/@tarojs/runtime/dist/dom/element.js:296-310`（`value = pure-${name}` 于 L303，`componentsAlias[value]._num` 于 L304） |
| 3 | `@tarojs/react@4.2.0` 的 `setEvent` 在替换 handler 时给 `removeEventListener` 传 `false`，但**移除 handler 的 else 分支（新值为非函数，如 `onClick` 消失）仍以 2 参调用默认 `sideEffect=true`**；且本 Issue 记录的真机栈来自运行时 `removeEventListener` 的副作用分支（按 HTML/JS 描述是 options 对象/非 false 触发路径）。只要 `sideEffect !== false` 命中 `<Text>`/`<Image>` 且无提取属性，即稳定抛 `_num` | `frontend-mobile/node_modules/@tarojs/react/dist/react.esm.js:401-412`（L403 传 `false`；L411 两参调用）；`frontend-mobile/node_modules/@tarojs/runtime/dist/dom/element.js:296-310`；#3070 评论附件截图（`TypeError: Cannot read properties of undefined (reading '_num')`，栈含 `commitUpdate`） |
| 4 | 仓库内还有大量 weapp 可达的 `<Text onClick>` / `<Image onClick>`（`AgreementCheckbox.jsx`、`TechRepairSections.jsx`、`pages-weapp/Checkout.jsx`、`pages-weapp/Success.jsx`、`pages-weapp/login/Login.jsx`、`pages-weapp/profile-complete/ProfileComplete.jsx`、`pages-weapp/search/Search.jsx` 以及多个 `pages/*.jsx`）；仅逐页改写 FaceVerify 不能防同族复现 | `git grep -nE "<<Text\|<Image>[^>]*onClick" -- frontend-mobile/src`（Issue 正文已列举主路径；本单不改这些页面 JSX，由共享运行时兼容层统一覆盖） |
| 5 | 现有 page-smoke 通过 `vitest.config.js` 把 `@tarojs/components` alias 到 `src/taro-shim.js`（View→div / Text→span）、`@tarojs/taro` alias 到 `taro-stub.js`，**完全不执行 `@tarojs/runtime` 的 `TaroElement` 事件方法**，因此既有 render 测试发现不了 `_num` 崩溃 | `frontend-mobile/vitest.config.js:7-15`；`frontend-mobile/src/taro-shim.js:4-9,108-112` |
| 6 | `app.tsx` 是 weapp/H5 共用入口，顶部按顺序 import polyfill 与 platform；weapp 构建使用真实 `@tarojs/components`（字符串 tag）与 `@tarojs/runtime`，可在入口同步安装运行时兼容层（H5 构建为空操作） | `frontend-mobile/src/app.tsx:1-15`；`frontend-mobile/config/index.js:26-59`；`@tarojs/components/mini/index.js`（`Text = 'text'`） |
| 7 | `@tarojs/runtime@4.2.0` 公开导出 `TaroElement` 与 `getComponentsAlias()`（后者返回缓存别名对象，且 `pure-text` 缺失可被补映射为已有 `static-text` 别名而不改变既有 `_num` 编号）；`@tarojs/taro` 的 H5 入口同样 require `@tarojs/runtime`，H5 侧 import 该包安全 | `frontend-mobile/node_modules/@tarojs/runtime/dist/dom/element.js:311-312`、`dist/utils/index.js:87-93`、`dist/index.js:13,32`；`frontend-mobile/node_modules/@tarojs/taro/index.js:1`；`frontend-mobile/node_modules/@tarojs/runtime/dist/runtime.esm.js` 导出 `TaroElement`/`getComponentsAlias` |
| 8 | 结果回执路径：修复后自动核身表单输入应触发 `POST /api/user/face-verify/token`；该端点在本地路由注册存在，无需改后端 | `backend/main.go:827`（`userOptionalAuth.POST("/user/face-verify/token", ...)`）；`bash scripts/api-endpoint-check.sh --check` 对 `POST /api/user/face-verify/token` 返回 `OK=1 UNKNOWN=0` |

## 变更设计（实现前锁定）

### D1 FaceVerify weapp 出口改为 View 承载点击（立即止血，不改变文案/导航）

- `frontend-mobile/src/pages/FaceVerify.jsx`：
  - `renderExitControls()` 中 `<Text data-testid="face-verify-exit-profile" onClick={goToProfile}>…</Text>` 改为外层 `<View data-testid="face-verify-exit-profile" onClick={goToProfile}>` 包内层 `<Text>`（保留原 marginTop 间距语义：`marginTop: 10` 放外层 View；内层 Text 保留原字号/颜色/文案）。
  - 手动采集态顶部出口的 `<Text data-testid="face-verify-exit-back" onClick={goBack}>返回</Text>` 与 `<Text data-testid="face-verify-exit-profile" onClick={goToProfile}>暂不实名认证？前往退出登录</Text>` 同样改为 `<View onClick data-testid><Text>…</Text></View>`，原 `marginRight: 16` 移到返回按钮外层 View。
  - 保持 `data-testid` 仍在可点击元素上，现有 `face-verify-exit-3006` / `face-verify-eid-fallback-3065` / `face-verify-resume-3491` / `id-photo-flow-3160` 测试选择器与点击语义不倒退；H5 分支不修改。
  - 结果：FaceVerify 中不再存在 `<Text onClick>` / `<Image onClick>`；`View` 的 `pure-view`/`static-view`/`click-view` 别名齐全，不再命中缺失别名路径。

### D2 共享运行时兼容层（系统性防复发，覆盖所有页面）

- 新增 `frontend-mobile/src/platform/taroRuntimeCompat.js`，导出 `installTaroRuntimeCompat()`：
  1. **别名兜底**：通过 `getComponentsAlias()` 取缓存别名表（先初始化再原地补键，**不重建映射、不改变既有组件的 `_num` 编号**）：
     - 若缺 `pure-text` 且存在 `static-text`（或 `text`），写入 `alias['pure-text'] = alias['static-text'] || alias['text']`；
     - 若缺 `pure-image` 且存在 `static-image`（或 `image`），写入 `alias['pure-image'] = alias['static-image'] || alias['image']`。
  2. **第三参归一**：包装 `TaroElement.prototype.removeEventListener`（仅一次，函数上打非枚举/属性标记避免重复包装）：若第 3 参是对象则按 `sideEffect !== false` 归一为布尔；其余（`false` / `true` / 省略）原样透传给原实现（省略时保留默认 `true` 语义）。**禁止吞异常**：包装器必须调用原实现并让原异常继续抛出（不 `try/catch` 吃掉）。
  3. **幂等与环境守卫**：模块级/函数内幂等；`process.env.TARO_ENV !== 'weapp'` 时直接 no-op 返回（H5 构建不产生行为变化）；若运行时导出缺失则显式返回 `false` 不报错崩溃（防御性 feature-detect，无副作用 no-op）。
- `frontend-mobile/src/app.tsx`：在 `import './platform/polyfill'` 之后、任何 UI 渲染之前静态 import 并调用 `installTaroRuntimeCompat()`，保证所有 weapp 页面（含 FaceVerify、AgreementCheckbox、TechRepairSections、Checkout、Success、Login、ProfileComplete、Search 等）在 React 首次渲染前完成兼容。
- 兼容层在 4.2.0 之后若 Taro 修复该 bug 也安全：别名已存在时不覆盖，包装器只做参数归一后透传。

### D3 测试与证据（红绿可证）

- 新增 `frontend-mobile/scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx`（**真实加载 `@tarojs/runtime` 的 `TaroElement`/`getComponentsAlias`**，不经过 shim）：
  - 红：在调用兼容层前，对带 `data-testid` 的 `text` 元素执行 options 对象（`{isCapture:false, sideEffect:false}`）removeEventListener 与 2 参 removeEventListener，均捕获 `_num` TypeError；记录 `WRT_RAW_OPTIONS_THROWS=1`、`WRT_RAW_MISSING_ALIAS_THROWS=1`。
  - 绿：调用 `installTaroRuntimeCompat()` 后，同一两种 remove 调用均不抛错、`__handlers` 清空（handler 真正移除），`getComponentsAlias()['pure-text']` 与 `['pure-image']` 存在且分别与 `static-text`/`static-image` 同 `_num`；记录 `WRT_PATCHED_OPTIONS_SAFE=1`、`WRT_PATCHED_MISSING_ALIAS_SAFE=1`、`WRT_HANDLER_REMOVED=1`、`WRT_ALIAS_FALLBACK_OK=1`。
  - 幂等性：二次调用安装不重复包装、行为不变（断言仍通过）。
- 新增 `frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx`（真实 `render(` + `fireEvent` + `waitFor`，复用现有 Taro.request stub）：
  - 自动核身分支（`face_verify.auto_enabled=true`）：两个出口存在；`face-verify-exit-profile` / `face-verify-exit-back` 的宿主元素是 View（shim 下为 `div`，不是 `span`），内层包含原中文文案；点击逃生入口触发 `Taro.switchTab({ url: '/pages-weapp/profile/index' })`；在自动表单输入姓名与身份证号后 input.value 更新且「发起微信核身」按钮不再 disabled；断言旧结构 `span[data-testid="face-verify-exit-profile"]` 计数为 0。
  - 手动采集态分支（`auto_enabled=false` + uploaded + 证件照齐 + devtools）：两个出口宿主元素同为 `div`（非 `span`）；点击返回触发 `navigateBack`；点击逃生入口触发 `switchTab`。
  - 记录 `FY3573_AUTO_EXIT_WRAPPED=1`、`FY3573_MANUAL_EXIT_WRAPPED=1`、`FY3573_TEXT_DIRECT_CLICK=0`、`FY3573_AUTO_INPUT_NAME=1`、`FY3573_AUTO_INPUT_ID=1`、`FY3573_AUTO_SUBMIT_ENABLED=1`、`FY3573_AUTO_PROFILE_NAV=1`。
- 新增 `scripts/verify-3573.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3573`，末行 `verify_lib_finish 3573`，支持 `r1..r3`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3573/R*.txt`）：
  - `r1`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx`，从输出收集 R1 tokens。
  - `r2`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/face-verify-exit-click-3573.test.jsx`，从输出收集 R2 tokens。
  - `r3`：Node 22 + 变更源文件 ESLint（`src/platform/taroRuntimeCompat.js`、`src/app.tsx`、`src/pages/FaceVerify.jsx`，`no-undef=0`）+ 定向 vitest（新 R1/R2 测试 + 既有 `face-verify-exit-3006.test.jsx`、`face-verify-eid-fallback-3065.test.jsx`、`face-verify-resume-3491.test.jsx`、`face-verify-status-3314.test.jsx`、`face-verify-ux-3486.test.jsx`、`id-photo-flow-3160.test.jsx`）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针 + 源码静态接线断言（`app.tsx` 调用 `installTaroRuntimeCompat()`；`FaceVerify.jsx` 中 `<Text ... onClick=` 计数为 0）。
- 证据产物固定：`docs/evidence/3573/R1-runtime-compat.txt`、`docs/evidence/3573/R2-faceverify-exit-controls.txt`、`docs/evidence/3573/R3-mobile-build-regression.txt`；`docs/evidence/3573/evidence.json` 与 `docs/evidence/3573/pre-ready-3573.json` 由 `/work` 生成。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 自动核身表单输入/点击即报 `TypeError: Cannot read properties of undefined (reading '_num')`，状态不更新、按钮保持 disabled、后端无 `POST /api/user/face-verify/token` | `FACE_VERIFY_PROVIDER=eid` 自动核身分支首次 `setState`（输入姓名/身份证或点击触发） | `<Text onClick>` 在 React 更新/移除 handler 时进入 Taro `removeEventListener` 副作用分支，`pure-text` 别名不存在 → `componentsAlias['pure-text']._num` 抛错 | page-smoke 把 `@tarojs/components` alias 成 H5 shim，未执行真实 `@tarojs/runtime`；无 `_num`/别名断言 | 全仓 weapp 可达 `<Text onClick>` / `<Image onClick>` 页面（Checkout、Success、Login、Search、ProfileComplete、AgreementCheckbox、TechRepairSections 等） | 共享运行时兼容层（app 入口）+ FaceVerify 出口 View 承载 | R1 原始 runtime 两种 remove 调用抛 `_num` → 安装后不抛且 handler 移除；R2 渲染/交互绿 | 入口统一安装 compat + R1 运行 `@tarojs/runtime` 单测 + R3 定向回归 |
| 手动通道采集态拍照倒计时/阶段切换报同一 `_num` 错误 | 手动通道状态变化引发重渲染，顶部两个 `<Text onClick>` handler 引用变化 | 同上：Text 的 `pure-text` 别名缺失 | 既有 page-smoke 只走 shim，无 Taro runtime 事件层 | 其他页面 Text/Image 可点击元素，含带 `data-testid`/`style` 的 Text | FaceVerify 出口改 View 包裹 + compat 兜底 | R2 手动态出口为 View（div）且点击导航成功；R1 证 runtime 层不再崩 | 出口统一 `View onClick` 包装；R2 断言 `span[data-testid]` 负例为 0 |
| 其它页面修好一个仍可能复现（同族缺陷） | 任意 `<Text>`/`<Image>` 在 `onClick` 被移除或 options 对象传参时触发 `removeEventListener` | Taro 4.2.0 `getComponentsAlias` 仅补 View 的 pure/static/click/catch 别名单，漏掉 Text/Image 的 pure 别名 | 缺少跨页面共享层测试，测试只覆盖单页 | `AgreementCheckbox.jsx`、`TechRepairSections.jsx`、`pages-weapp/Checkout.jsx`、`pages-weapp/Success.jsx`、`pages-weapp/login/Login.jsx`、`pages-weapp/profile-complete/ProfileComplete.jsx`、`pages-weapp/search/Search.jsx` | 应用入口共享 compat（覆盖全部 weapp 页面，无需逐页改 JSX） | R1 运行真实 `@tarojs/runtime` 验证别名补全 + 两种触发形态；R3 源码断言入口接线 | 不逐页局部修补；兼容层是唯一修复点 |
| 兼容层只补别名不归一 options 对象时，React 4.2.0/future 调用传 options 对象仍进入错误副作用分支 | 调用方传 `{isCapture, sideEffect:false}` 对象 | `removeEventListener` 第三参按 boolean 处理，对象 `!== false` 仍视为 sideEffect=true | 若只测“无抛错”而未测 handler 真正移除/别名编号一致，会漏掉语义错误 | 所有通过 React reconciler `setEvent` 更新/移除事件的原生元素 | `installTaroRuntimeCompat` 同时做对象归一与别名兜底 | R1 断言 options 对象与两参调用均安全且 `__handlers` 清空、alias `_num` 与 static 一致 | 包装器只归一参数并委派原实现；不改变 `_num` 既有编号 |
| 兼容层误吞异常/中断原逻辑，导致事件监听泄漏 | 在包装器里 try/catch 吞错或直接 return 不调用原方法 | 错误处理不当会制造隐蔽泄漏 | 只断言“不抛错”会掩盖 handler 未移除 | 通用 prototype 包装/运行时补丁路径 | 包装器显式调用原方法并透传异常 | R1 断言 handler 移除且原始错误可复现（红）；R3 ESLint 无未定义变量 | 代码审查约束 + R1 同时断言移除结果与原始错误 |
| 修复引入 H5 构建失败或 H5 行为变化 | 在共用 `app.tsx` 静态 import `@tarojs/runtime` 并装补丁 | app 入口跨端共享；若直接改写 runtime 或强依赖 TARO_ENV 缺失常量会破坏 H5 | 仅跑 weapp build 会漏 H5 构建回归 | 其他跨端入口文件/共享 polyfills | compat 内以 `TARO_ENV==='weapp'` 守卫且不修改 H5 路径；依赖已在 H5 打包链路中 | R3 fresh `build:h5` + `build:weapp` 均 exit 0 | R3 同时校验两端构建；H5 行为不变列入 Out of Scope |
| 移动 `data-testid` 到 View 后既有 7 静态态/手动态出口测试失败或入口不可点 | 出口结构改为 `<View data-testid onClick><Text>…</Text></View>` | 既有测试依赖 `data-testid` 与点击穿透；布局属性位置变化 | 新测试若不回归既有 3006/3065/3491/3486/3160 用例会漏回归 | 其他依赖 `face-verify-exit-*` / `face-verify-manual-channel` 测试 | FaceVerify 结构调整时保持 testid 在可点击外层 | R2 新结构断言 + R3 既有 face-verify 测试集合全绿 | 保留原 testid/文案/导航行为；R3 定向回归清单覆盖受影响测试 |
| 真机/预生产再次上传后仍复现但本地无证据 | 预生产 weapp 仍运行旧 bundle（未重新构建上传）或环境开关不一致 | 本地修复未进入预生产构建产物 / 部署侧未更新 | 本地 jsdom/构建测试无法覆盖微信真机 JSCore 与线上 bundle 版本 | 其他仅真机复现的 weapp 发布问题 | 本地修复层 + 既有构建流程；真机复验属部署验收 | R3 产出 fresh `dist-weapp` 且 R1/R2 本地可复现；真机复验由 #3070/#3019 验收执行 | 发布/复验不在本单完成，但以 R3 构建产物与回归测试锁定可交付代码 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 运行时兼容层：补 `pure-text`/`pure-image` 别名 + 归一 `removeEventListener` 第三参（DOM 元素监听移除不抛 `_num`，真实 `@tarojs/runtime`） | `frontend-mobile/src/platform/taroRuntimeCompat.js`、`frontend-mobile/scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx` | `bash scripts/verify-3573.sh r1`（vitest jsdom，真实 `@tarojs/runtime` `TaroElement` DOM 元素，不经 shim） | 未安装 compat：带 `data-testid` 的 `text` 元素用 options 对象 / 两参 remove 触发 `_num`；安装后同一调用不抛且 handler 清空，alias 与 static 别名同 `_num`，二次安装幂等 | weapp 运行时（共享兼容层） | 红：raw options 与 raw 两参均抛 `_num`；绿：patched 两种调用均安全、handler 移除、alias 兜底存在 | `bash scripts/verify-3573.sh r1` → `docs/evidence/3573/R1-runtime-compat.txt` |
| R2 FaceVerify 出口改为 View 承载点击 + 自动核身表单输入状态更新（真实 `render(`/`fireEvent`/`waitFor`） | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/src/app.tsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx` | `bash scripts/verify-3573.sh r2`（vitest jsdom 真实 `render(` + `fireEvent`） | weapp 自动核身分支（`auto_enabled=true`）：输入姓名/身份证、点击逃生入口；手动采集态（`auto_enabled=false`）：两个出口点击 | weapp 页面（shim 渲染验证结构/状态/导航） | 两分支 `face-verify-exit-back`/`face-verify-exit-profile` 宿主为 View（div）且非 Text（span）；输入后 input.value 与提交按钮 enabled 更新；点击触发既有 `switchTab`/`navigateBack`；旧 `span[data-testid]` 计数 0 | `bash scripts/verify-3573.sh r2` → `docs/evidence/3573/R2-faceverify-exit-controls.txt` |
| R3 入口接线静态断言 + ESLint + 定向 vitest 回归（render/fireEvent）+ fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针 | `scripts/verify-3573.sh`、`frontend-mobile/src/platform/taroRuntimeCompat.js`、`frontend-mobile/src/app.tsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx` | `bash scripts/verify-3573.sh r3`（Node 22：源码静态接线断言 + 变更源文件 ESLint + 定向 vitest + `build:h5` + `build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；移动依赖可用 | H5/weapp 构建与移动端回归 | 入口已安装 compat；`FaceVerify.jsx` 中 `<Text ... onClick=` 计数 0；ESLint exit 0 且 `no-undef=0`；新测试与既有 face-verify 回归测试 exit 0；H5/weapp 构建 exit 0；weapp 产物 wxml 原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3573.sh r3` → `docs/evidence/3573/R3-mobile-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 运行真实 `@tarojs/runtime` DOM 元素方法（非替代组件 shim），断言红绿与 handler 移除 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 FaceVerify 自动/手动分支并断言出口结构与状态更新 |
| R3 | render+command | 定向 vitest（render/fireEvent）+ 源码静态接线断言 + ESLint + H5/weapp 构建与 wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 真实 `@tarojs/runtime` 的 `TaroElement('text')`：`setAttribute('data-testid','face-verify-exit-profile')`；handler 函数；调用 `removeEventListener('tap', fn, {isCapture:false, sideEffect:false})` 与 `removeEventListener('tap', fn)`；安装 compat 前后各测一次；另查 `getComponentsAlias()` 的 `pure-text`/`pure-image` 与 `static-text`/`static-image` `_num` 相等 | `bash scripts/verify-3573.sh r1`（vitest `weapp-runtime-remove-listener-3573.test.jsx`） | `docs/evidence/3573/R1-runtime-compat.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`WRT_RAW_OPTIONS_THROWS=1` `WRT_RAW_MISSING_ALIAS_THROWS=1` `WRT_PATCHED_OPTIONS_SAFE=1` `WRT_PATCHED_MISSING_ALIAS_SAFE=1` `WRT_ALIAS_FALLBACK_OK=1` `WRT_HANDLER_REMOVED=1` `WRT_VITEST_EXIT=0` | 未安装 compat 的原始调用不抛 `_num` → `WRT_RAW_OPTIONS_THROWS=0` 或 `WRT_RAW_MISSING_ALIAS_THROWS=0`；安装后 options/两参仍抛 → `WRT_PATCHED_OPTIONS_SAFE=0` / `WRT_PATCHED_MISSING_ALIAS_SAFE=0`；alias 缺失或 `_num` 不一致 → `WRT_ALIAS_FALLBACK_OK=0`；handler 未真正移除 → `WRT_HANDLER_REMOVED=0` |
| R2 | FaceVerify 自动核身夹具：`/users/me` `id_verify_status=uploaded` + 证件照前后齐、`/config` `face_verify.auto_enabled=true`、`token` 有效；输入 `张三` 与 `11010119900307001X`；手动夹具：`auto_enabled=false`、platform=devtools、`uploaded` + 证件照齐；点击对应出口 | `bash scripts/verify-3573.sh r2`（vitest `face-verify-exit-click-3573.test.jsx`，真实 `render(` + `fireEvent` + `waitFor`） | `docs/evidence/3573/R2-faceverify-exit-controls.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FY3573_AUTO_EXIT_WRAPPED=1` `FY3573_MANUAL_EXIT_WRAPPED=1` `FY3573_TEXT_DIRECT_CLICK=0` `FY3573_AUTO_INPUT_NAME=1` `FY3573_AUTO_INPUT_ID=1` `FY3573_AUTO_SUBMIT_ENABLED=1` `FY3573_AUTO_PROFILE_NAV=1` `FY3573_VITEST_EXIT=0` | 出口宿主仍是 `span`（Text 直接绑定 onClick）→ `FY3573_*_EXIT_WRAPPED=0` 或 `FY3573_TEXT_DIRECT_CLICK>0`；输入后值/按钮未更新 → `FY3573_AUTO_INPUT_*` 或 `FY3573_AUTO_SUBMIT_ENABLED=0`；点击逃生入口无 `switchTab` → `FY3573_AUTO_PROFILE_NAV=0` |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更源文件 ESLint；定向 vitest 集合（新 R1/R2 测试 + `face-verify-exit-3006.test.jsx`、`face-verify-eid-fallback-3065.test.jsx`、`face-verify-resume-3491.test.jsx`、`face-verify-status-3314.test.jsx`、`face-verify-ux-3486.test.jsx`、`id-photo-flow-3160.test.jsx`）；fresh `dist-h5`/`dist-weapp` 构建；`app.tsx` 与 `FaceVerify.jsx` 静态接线检查 | `bash scripts/verify-3573.sh r3`（静态接线 + ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3573/R3-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`APP_ENTRY_COMPAT_WIRED=1` `FACEVERIFY_TEXT_ONCLICK_COUNT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MOBILE_VITEST_EXIT=0` | `app.tsx` 未接线 → `APP_ENTRY_COMPAT_WIRED=0`；FaceVerify 仍有 `<Text onClick>` → `FACEVERIFY_TEXT_ONCLICK_COUNT>0`；ESLint 失败/`no-undef>0` → 对应 token 非 0；任一构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；定向 vitest 任一失败 → `MOBILE_VITEST_EXIT` 非 0；跑全量 `npm run smoke`/全量 go suite → P20 `E_LOCAL_FULL_SUITE` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3573.sh r1` | `docs/evidence/3573/R1-runtime-compat.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WRT_RAW_OPTIONS_THROWS=1` `WRT_RAW_MISSING_ALIAS_THROWS=1` `WRT_PATCHED_OPTIONS_SAFE=1` `WRT_PATCHED_MISSING_ALIAS_SAFE=1` `WRT_ALIAS_FALLBACK_OK=1` `WRT_HANDLER_REMOVED=1` `WRT_VITEST_EXIT=0` | 7 个 token 取上述值 | 未安装 compat 的原始调用不抛 `_num` → `WRT_RAW_OPTIONS_THROWS=0` 或 `WRT_RAW_MISSING_ALIAS_THROWS=0`；安装后 options/两参仍抛 → `WRT_PATCHED_*_SAFE=0`；alias 缺失或编号不一致 → `WRT_ALIAS_FALLBACK_OK=0`；handler 未移除 → `WRT_HANDLER_REMOVED=0` | dev |
| R2 | `bash scripts/verify-3573.sh r2` | `docs/evidence/3573/R2-faceverify-exit-controls.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FY3573_AUTO_EXIT_WRAPPED=1` `FY3573_MANUAL_EXIT_WRAPPED=1` `FY3573_TEXT_DIRECT_CLICK=0` `FY3573_AUTO_INPUT_NAME=1` `FY3573_AUTO_INPUT_ID=1` `FY3573_AUTO_SUBMIT_ENABLED=1` `FY3573_AUTO_PROFILE_NAV=1` `FY3573_VITEST_EXIT=0` | 8 个 token 取上述值 | 出口宿主仍为 `span` → `FY3573_*_EXIT_WRAPPED=0` 或 `FY3573_TEXT_DIRECT_CLICK>0`；输入/按钮状态未变 → `FY3573_AUTO_INPUT_*` 或 `FY3573_AUTO_SUBMIT_ENABLED=0`；逃生入口无导航 → `FY3573_AUTO_PROFILE_NAV=0` | dev |
| R3 | `bash scripts/verify-3573.sh r3` | `docs/evidence/3573/R3-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`APP_ENTRY_COMPAT_WIRED=1` `FACEVERIFY_TEXT_ONCLICK_COUNT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MOBILE_VITEST_EXIT=0` | 8 个 token 取上述值 | 入口未接线 → `APP_ENTRY_COMPAT_WIRED=0`；仍有 Text onClick → `FACEVERIFY_TEXT_ONCLICK_COUNT>0`；ESLint/构建/vitest 非 0 → 对应 token 非 0；weapp wxml 含原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3573/R1-runtime-compat.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3573/R2-faceverify-exit-controls.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3573/R3-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3573/pre-ready-3573.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `875d456cf`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Issue 现象与根因 | #3573 正文；#3070 评论截图 | 已读正文与截图：真机 TypeError `_num` 栈含 `commitUpdate`；受影响页面 FaceVerify 自动/手动态 |
| FaceVerify 现状 | `frontend-mobile/src/pages/FaceVerify.jsx:282-299,1138-1149` | 逐行核对：仅 3 处 weapp 出口仍是 `<Text onClick>`；其余按钮已是 `<View onClick>` |
| Taro 运行时行为 | `frontend-mobile/node_modules/@tarojs/runtime/dist/dom/element.js:296-310`、`dist/utils/index.js:87-93`、`@tarojs/shared/dist/index.cjs.js:955-966`、`@tarojs/react/dist/react.esm.js:401-412` | 逐行核对：别名 extraList 无 `pure-text`/`pure-image`；L303 `pure-${name}` 与 L304 `. _num` 为崩溃点；`setEvent` L411 两参调用触发默认 sideEffect=true；Issue 叙述中的 options 对象传参同样会被 compat 归一 |
| 运行时导出与构建 | `frontend-mobile/node_modules/@tarojs/runtime/dist/index.js:13,32`、`dist/runtime.esm.js` 导出列表；`frontend-mobile/config/index.js:26-59` | 确认 `TaroElement`/`getComponentsAlias` 可从 `@tarojs/runtime` 导入；确认 weapp/H5 共用 `app.tsx` 与 runtime 解析路径 |
| 入口与测试现状 | `frontend-mobile/src/app.tsx:1-15`；`frontend-mobile/vitest.config.js:7-15`；`frontend-mobile/scripts/page-smoke/face-verify-*.test.jsx` | 确认 app 入口 import 顺序、page-smoke shim 盲区、既有 FaceVerify 夹具可用 `/users/me` + `/config` + `Taro.request` stub |
| 端点权威 | `backend/main.go:827`；`bash scripts/api-endpoint-check.sh --check` | `POST /api/user/face-verify/token` 已注册；本单不改后端 |

**端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/face-verify/token` | `backend/main.go:827`（`userOptionalAuth.POST("/user/face-verify/token", ...)`） | 修复后自动核身表单输入/点击应恢复可达的既有端点（只读引用，不改后端） |

**差异核对与损坏输入拒绝**

- 根因范围：Issue 正文称 `@tarojs/react` 向 `removeEventListener` 传 options 对象；仓库内 4.2.0 tarball（sha512 与 package-lock 一致）`react.esm.js:403` 传 `false`，但 `react.esm.js:411` 两参路径与任何 options 对象路径仍进入 `sideEffect !== false` 分支 → 本单兼容层同时修正 **第三参归一** 与 **缺失 pure-text/pure-image 别名**，不依赖单一触发路径假设；R1 对两种形态都做红绿断言。
- 损坏/缺失输入：运行时导出缺失（`TaroElement`/`getComponentsAlias` 非函数）→ compat 明确 no-op 返回 `false`，不得抛错覆盖原实现；别名表已有 `pure-text`/`pure-image` → 不覆盖、不改编号；`FaceVerify` 出口 DOM 断言缺失/元素非预期 → R2 fail-closed 为 token 0。
- 证据命令任一失败、token 缺失或取值不符、provenance 缺失/自检失败 → `RESULT: FAIL`；缺少 Node 22/依赖/构建环境 → exit 2 基础设施错误，不得当 PASS。
- 开工先 `git fetch origin --prune`；本单无前置依赖，不得顺手升级/修改 Taro 依赖或 `node_modules`（升级属另立依赖升级 Issue）。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 npm/node/vitest/build/make/pre-ready、未创建 worktree；R1–R3 证据全部由 `/work` 在 heavy 结点生成。
- R1 直接 import `@tarojs/runtime` 在 jsdom 环境模拟 TaroElement：需在测试模块加载前设置 `globalThis.ENABLE_* = false` 与 `process.env.TARO_ENV='weapp'`/`TARO_PLATFORM='mini'`（使用 `vi.hoisted`），并断言即使上游未来修复也能识别行为不变；该测试只覆盖 runtime DOM 事件方法，不模拟微信原生渲染层。
- R2 使用 page-smoke 的 `taro-shim`（View→div、Text→span）做真实 React render/fireEvent；它能验证 JSX 组件类型与状态/导航行为，但不等价微信真机，真机验收由 #3070/#3019 承担。
- R3 的静态接线检查使用源码文本断言（`app.tsx` 调用 compat；FaceVerify `<Text ... onClick=` 计数 0），其盲区是动态/间接事件绑定；由 R1 runtime 测试与 R2 render 测试覆盖运行语义；weapp wxml 探针只兜底原生 HTML 控件。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED contract-check`（无 `.rpt`/模型/API 契约结构变更，仅前端运行时事件修复）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（compat 不吞异常，原方法异常透传，R1 断言 handler 真正移除）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R2 真实 render/fireEvent 覆盖出口与自动表单状态；weapp 禁止新增原生 HTML 控件由 R3 wxml 探针验证）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新增用户可见文案/仅复用既有文案）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（无新增表单/字段/API 参数，仅出口 View 包装与运行时兼容）；`SKIP:CHECK_NOT_SELECTED reachability`（既有路由/页面不变，入口接线由 R3 断言 + R2 render）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/label/locale/export）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 修复层次与范围 | Architect | 采用**双保险**：① FaceVerify 3 处 weapp `<Text onClick>` 改 `<View onClick>` 包裹；② app 入口安装 `taroRuntimeCompat` 兼容层覆盖全仓 weapp 的 Text/Image 同族路径。不改 `node_modules`、不升级依赖、不引入 patch-package | 若评审要求仅改单页或仅改库 → 回 Architect 更新计划；同族路径由兼容层覆盖，不得在各页面散落 workaround |
| D-2 别名语义与编号 | Architect | 运行时 `getComponentsAlias()` 缓存对象原地补 `pure-text = static-text`、`pure-image = static-image`（若 static 缺失回退 `text`/`image`）；**禁止**重建映射或改动既有 `_num` 编号（WXML 模板编号在构建期生成） | 若无法在不改编号前提下兜底 → 改为只包装 `removeEventListener` 并短路缺失别名的 enqueueUpdate，回 Architect 修订 |
| D-3 第三参归一语义 | Architect | compat 包装器：对象取 `sideEffect !== false`；boolean/undefined 原样透传；必须调用原实现并透传异常，禁止 try/catch 吞错；重复安装幂等 | 若实现发现原方法不可安全包装 → 仅保留别名兜底并回 Architect 记录限制与测试期望 |
| D-4 H5 零行为变化 | Architect | `installTaroRuntimeCompat()` 以 `process.env.TARO_ENV === 'weapp'` 为守卫；H5 构建允许静态 import runtime（已在 Taro H5 依赖内）但不改变任何 H5 DOM/事件行为；FaceVerify H5 分支不改 | 若 H5 构建因 import 失败 → 回 Architect 改为条件加载方案，仍须保证 weapp 首帧前同步安装 |
| D-5 selector 未知标签 | Architect | `status:todo`/`size:M` 为流程/规模标签非任务特征；已选 5 个模块（baseline 3 + `frontend-diag` + `api-path-check`）；`WARN:CHECK_CAP` 丢弃项按内联最小步骤登记 | 不阻塞；若标签变化按 selector 重选并登记 |
| D-6 Gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 vitest/ESLint/构建/探针，不跑全量 `npm run smoke` 或全量 go suite | 若看板关闭 → 重新确认看板后再 accept |
| D-7 语义权威 | Architect | **target_semantics**：修复后 weapp Text/Image 的 `removeEventListener` 在 options 对象/两参路径均不抛 `_num`，FaceVerify 出口由 View 承载点击且状态更新/导航正常；**historical_baseline**：修复前 `<Text onClick>` 抛 `_num` 仅作现状与红例 | 任一行混用口径时以 target_semantics 为准；旧行为只允许出现在红例/现状核对 |
| D-8 真机/预生产复验归属 | Architect + 验收流程 | 本地可复现证据止于 R1/R2/R3（运行时单测、jsdom render、fresh 构建与 wxml 探针）；预生产 weapp 上传与 Android 真机复验按既有验收流程在 #3070/#3019 或本单确认阶段执行，不计为未完成代码项 | 若验收要求本单提供真机回执 → 需 Owner/ops 侧交付，不阻塞本地 PASS 的代码与测试证据（部署侧 follow-up 单独登记） |
| D-9 Evidence Contract 粒度 | Architect | 3 条合同行一一对应 R1–R3；证据仅写 `docs/evidence/3573/R*.txt`，不写 `tmp/`；runner 必须 source `scripts/verify-lib.sh` 并以 `verify_lib_finish 3573` 收尾 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |

## Out of Scope

- 不改后端任何文件/路由/权限/数据库/迁移；不新增或修改 API；`POST /api/user/face-verify/token` 仅引用。
- 不升级/降级 `@tarojs/*` 依赖、不修改 `frontend-mobile/package.json` / `package-lock.json`、不修改 `node_modules`、不引入 `patch-package` 或新依赖。
- 不逐页批量改写其它页面（`AgreementCheckbox.jsx`、`TechRepairSections.jsx`、`pages-weapp/Checkout.jsx`、`Success.jsx`、`Login.jsx`、`ProfileComplete.jsx`、`Search.jsx` 等）的 `<Text/Image onClick>` 为 `<View>`；它们由共享 `taroRuntimeCompat` 在入口统一覆盖；若后续要做静态收敛另立 Issue。
- 不改 H5 端行为/布局/文案；不重构 FaceVerify 状态机、上传/相机/自动核身逻辑；仅调整 3 处出口的组件包裹与 testid 承载元素。
- 不修改核心文档（`README.md`、`AGENTS.md`、`docs/spec/**` 等）：本单无产品口径/字段/文案/路由变化，不触发 Core Update；不修改 `docs/cases/h5-weapp-differences.md`（不引入新的 H5↔weapp 可接受差异）。
- 不跑全量 `npm run smoke` / 全量 `go test ./...` / `make release` / 不部署预生产/生产、不上传 weapp、不做 Android 真机验收（R1-R3 定向证据 + 既有验收流程承担）。
- 不修改 `docs/evidence/` 以外其它历史证据目录；不触碰工作树中既有未跟踪文件。

## 依赖

无

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 vitest/ESLint/前端构建/静态断言；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: M
- Basis: 3 个前端实现文件（1 新兼容层 + app.tsx 接线 + FaceVerify 3 处出口包裹）+ 2 个新 page-smoke 测试 + 1 个 verify runner + 3 条合同行；无后端/无迁移/无新端点/无新依赖
- Confidence: high

### Files（变更文件清单）

实现（移动端）：

- `frontend-mobile/src/platform/taroRuntimeCompat.js`
- `frontend-mobile/src/app.tsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx`

脚本与证据：

- `scripts/verify-3573.sh`
- `docs/evidence/3573/plan.md`
- `docs/evidence/3573/R1-runtime-compat.txt`
- `docs/evidence/3573/R2-faceverify-exit-controls.txt`
- `docs/evidence/3573/R3-mobile-build-regression.txt`
- `docs/evidence/3573/evidence.json`
- `docs/evidence/3573/pre-ready-3573.json`

## Replay Availability

- 全部证据仓库内可复跑：R1 为 vitest jsdom 直接加载真实 `@tarojs/runtime` 的 `TaroElement`/`getComponentsAlias` 与 `taroRuntimeCompat`（不使用网络/真实账号）；R2 为 vitest jsdom 真实 `render(`/`fireEvent` 渲染 FaceVerify，fetch/Taro.request 由测试内联 stub 驱动；R3 为 Node 22 定向 vitest + 变更源文件 ESLint + fresh `build:h5` / `build:weapp` + wxml 原生 HTML 探针 + 源码静态接线断言。不引用 session/`.rpt`/`.dat`，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`）。

*Model: DeepSeek V4.1 Flash 1214*

