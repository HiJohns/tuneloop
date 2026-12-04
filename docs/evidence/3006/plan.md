## Accepted Plan — #3006 核身页任何状态可退出 + 注册落地页不再强制进核身页（Rev 3）

Tags: bug, code:frontend, code:cross-platform, doc

> **Rev 3 更正（发布后自检，接替 Rev 2）**：Rev 2 正文有内部矛盾——§0 第 5 行与 F1 把「相机错误态」写成要补齐逃生入口，
> 而 B1 只有 4 个调用点、D9 声明相机链路不动。本 Rev 明确：**相机错误态（`cameraErr`）与相机采集态保持不动**
> （二者已有可见出口「返回」，采集态另有逃生入口），需统一渲染器的静态分支只有 4 段
> （status-only / 能力加载中 / auto / 桌面微信），R1 的 7 个 render 状态不变。

> **Rev 2 修订（回应 `root_cause: plan_gap`）**：Rev 1 的 B1 只覆盖 `:549-560` 的四状态卡片，
> 漏掉同在 weapp 分支内、同样**零出口**的 `!capabilityLoaded`（`:561-571`）与 `autoAvailable`
> （`:574-608`），与 Issue 验收 1（「loading / status-only / **auto** / 待上传 / 失败 / `pending_review` 任一状态都能一键离开」）
> 及 B3 的文档口径自相矛盾。
>
> **裁定：采用方案 (a) 扩 B1**（不裁掉 auto）：核身页 weapp **所有静态状态**统一走同一个出口控件渲染器
> （`renderExitControls()`），共 **7 个 render 状态**（新增 `!capabilityLoaded`、`autoAvailable`、`isDesktopWeapp`）；
> 桌面微信提示（`:618-630`）原本只有「返回」，按 Issue「出口 = 返回 + 暂不实名认证」补齐并改为共用渲染器；
> 相机错误态（`cameraErr`，`:636-642`）与相机采集态（`:645-770`）**保持不动**——二者已有可见出口「返回」（采集态另有逃生入口，见 D9）。
> 相机采集态（idle/photo_done/recording/blink/uploading/fail）不动（`:645-770`，已有「返回」+ 逃生入口，见 D9）。
> 证据行 R1 的状态计数由 4 → 7（`FY_STATES=7`），Files 不变。

> **Architect 裁定摘要（develop @ `75471be28`）**
>
> 1. **缺陷确认（代码为据）**：`frontend-mobile/src/pages/FaceVerify.jsx` 的 weapp 静态分支中有 **3 段零出口**：
>    status-only（`:549-560`，覆盖 `loading` / `verified` / `!hasIdPhoto` / `pending_review`）、
>    `!capabilityLoaded`（`:561-571`）、`autoAvailable`（`:574-608`，微信自动核身表单）；
>    桌面微信提示（`:618-630`）只有「返回」；相机错误态（`:636-642`）与相机采集态已有「返回」，保持不动（D9）。
>    本页常以 `redirectTo`/`reLaunch` 进入（`pages-weapp/profile-complete/ProfileComplete.jsx:160`、
>    `pages/Payment.jsx:395`、`pages-weapp/payment/Payment.jsx:365`），栈内无上级页 → 微信原生返回箭头缺席 → 用户被锁死。
> 2. **落地页强制跳转**：`ProfileComplete.jsx:160`（`doResumeRebind` 成功后）直接 `Taro.redirectTo` 到核身页，没有「稍后认证」分支，
>    与 Owner 2026-12-04 口径（「未实名可以自由浏览，只在下单/支付拦截」）冲突。
> 3. **本单边界**：只改「核身页自身出口 + 注册落地页落点 + `ui.md §2.6.2a-1` 口径」。全局跳转判据层 #3004（已 `status:done`），
>    `40310` 调用点对话框是 #3005，上传链路是 #3007（依赖本单合入后再动 `FaceVerify.jsx`）。
> 4. **证据形态**：weapp 静态状态与 H5 卡片态用 page-smoke 真实 `render()`（mock `platform`、
>    内存 `MemoryRouter`、`Taro` 导航 spy；平台实现取 `src/platform/index.weapp`，沿用
>    `scripts/page-smoke/cart-item-nav-2963.test.jsx` 的 `platformMock.__envState` 手法）；
>    `ProfileComplete` 落地跳转用源码接线守卫 + 两条注入负例，**UI static exemption**（见 D6）。

### 0. 现状判定（逐条）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `pages/FaceVerify.jsx:549-560` | weapp status-only 卡片（`loading` / `verified` / `!hasIdPhoto` / `pending_review`）**零出口**（`goBack`/`goToProfile` 计数 0/0） | 本单主缺口 |
| 2 | `pages/FaceVerify.jsx:561-571` | weapp `!capabilityLoaded`（能力未加载，显示「加载中…」）**零出口**（0/0） | 本单缺口（Rev 2 补） |
| 3 | `pages/FaceVerify.jsx:574-608` | weapp `autoAvailable`（微信自动核身表单：姓名/证号/发起核身）**零出口**（0/0） | 本单缺口（Rev 2 补） |
| 4 | `pages/FaceVerify.jsx:618-630` | weapp 桌面微信提示「请使用手机微信」只有「返回」（1/0） | 补齐「暂不实名认证」 |
| 5 | `pages/FaceVerify.jsx:636-642` | weapp 相机错误态（`cameraErr`）只有「返回」（1/0） | **保持**（已有可见出口；相机链路不改，D9） |
| 6 | `pages/FaceVerify.jsx:108-126` | `goBack()`：栈内有上级 → `navigateBack`；无上级 → `reLaunch('/pages-weapp/profile/index')`（#2238 已解决框架错误） | **复用**，不新写导航逻辑 |
| 7 | `pages/FaceVerify.jsx:130-136` | `goToProfile()`：weapp `switchTab('/pages-weapp/profile/index')`，H5 `navigate('/profile')` | **复用**（逃生通道 #2202） |
| 8 | `pages/FaceVerify.jsx:645-770` | weapp 相机采集态（idle/photo_done/recording/blink/uploading/fail）已有「返回」语义（快门失败重试 + 顶部逃生入口） | 保持（D9） |
| 9 | `pages/FaceVerify.jsx:786-820` | H5 卡片：标题条返回 + 逃生入口 | 保持，补回归断言 |
| 10 | `pages-weapp/face-verify/index.config.ts` | 仅 `navigationBarTitleText`（原生导航栏，未 custom） | **保持**（不改成 custom，见方法论 7） |
| 11 | `pages-weapp/profile-complete/ProfileComplete.jsx:160` | `doResumeRebind` 成功后 `Taro.redirectTo('/pages-weapp/face-verify/index')` | **翻转**为回首页 + 提示「可稍后实名」 |
| 12 | `pages/Checkout.jsx:429-441`、`pages-weapp/Checkout.jsx:370` | 已有 `40310` → `dialog.confirm` + 「订单已为您暂存」 | **不在本单**（#3005） |
| 13 | `hooks/useIdentityGuard.js`、`services/api.js` 40310 跳转、`App-H5.jsx` `idBlocked` | 全局拉回判据 | **已由 #3004 移除**（`status:done`）；R1「静态状态可退出」不再依赖它 |
| 14 | `docs/spec/ui/ui.md §2.6.2a-1`（`:896-908`，#2202 节） | 门控阈值仍写「拉回（强制）… → **全局拉回**核身页」+ 豁免页；出口只写「保留系统返回」 | 改写为「下单/支付入口拦截 + 任何状态可退出」（B3） |

**结论**：本单 = 补齐 weapp **静态状态**的统一出口（7 个 render 状态）+ 去掉注册落地页的强制跳转 + 规格口径同步；不改导航基础设施、不改相机采集链路、不改后端。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 既有导航口径 = `pages/FaceVerify.jsx` 的 `goBack`（`:108-126`）与 `goToProfile`（`:130-136`）；
  2. 「任何状态都可退出」= B3 改写后的 `ui.md §2.6.2a-1` 文本（含 5 类状态出口表）；
  3. 注册落地 = `ProfileComplete.jsx` 的 `doResumeRebind`（`:139-161`）；
  4. 渲染夹具手法 = `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（MemoryRouter + `platformMock.__envState` + `Taro` spy）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**（develop @ `75471be28` 实测）：
  1. `grep -n "loading || status === 'verified' || !hasIdPhoto || status === 'pending_review'" frontend-mobile/src/pages/FaceVerify.jsx` 命中 1 处（`:549`）；
  2. 该分支内 `goBack|goToProfile` 计数 = **0**（缺口仍在）；
  3. `!capabilityLoaded` 分支（`:561-571`）与 `autoAvailable` 分支（`:574-608`）内 `goBack|goToProfile` 计数各 = **0**（Rev 1 漏项，本 Rev 覆盖）；
  4. `grep -n "face-verify/index" frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx` 命中 1 处（`:160`）；
  5. `grep -n "拉回（强制）" docs/spec/ui/ui.md` 命中 1 处（`:901`，旧口径仍在）。
- **损坏输入拒绝规则**：
  1. 若为「让状态态有出口」把 weapp 分支改成 custom 导航栏 → 拒绝（违反 `prompts/instructions.md` §方法论 7「普通页用原生导航栏」）；
  2. 若把 `goBack` 改成无条件 `navigateBack` → 拒绝（会复现 #2238 的 `_WeixinJSCore.invokeHandler2` 框架错误）；
  3. 若 `pending_review` 被改成「可再次提交」→ 拒绝（重复提交审核属产品语义变更，需另立 Issue）；
  4. 若只补 `status-only` 一处、把 `autoAvailable` / `!capabilityLoaded` 留给「后续」→ 拒绝（Owner 口径「任何状态可退出」，`auto` 明确在列）。
- **工具盲区（登记）**：
  1. page-smoke 需 mock `../../src/platform`（取 `index.weapp` 实现 + 可切换 `env.isMiniProgram`）、
     `Taro`（`getCurrentPages` 注入 1/2 页栈）、`fetch`（`/api/users/me` 与 `/api/config` 分别打桩）；
     **`taro-stub` 的 `reLaunch/navigateBack/switchTab` 是 `noop` 返回 `undefined`**，而 `goBack` 里写了
     `Taro.reLaunch({...}).catch(...)` → 用例必须 `vi.spyOn(Taro,'reLaunch').mockResolvedValue({})`，否则会因 `.catch` of undefined 抛错；
  2. `FaceVerify` 顶层调用 `useNavigate()` → 所有 render 必须包 `MemoryRouter`（H5 断言用真实路由，weapp 断言用 `Taro` spy）；
  3. `mp_ecard_sdk/main` 仅在被点击时访问 `wx.*`，jsdom 导入安全；真机相机（`Camera`/`createCameraContext`）不在 jsdom 覆盖内；
  4. `data-testid` 仅作测试锚点（weapp 产物中作为 `data-*` 属性保留，无样式/行为影响，与 `Cart.jsx` 既有用法一致）；
  5. 真机 iOS/Android 复验（状态态出口可点、重开不被拉回）归部署侧（D7），不作为合同行。

### 2. 变更点（逐文件）

**B1. `frontend-mobile/src/pages/FaceVerify.jsx` —— weapp 静态状态统一出口**

在 `goToProfile`（`:130-136`）之后新增一个页内渲染器（Rule of Three：4 处调用，抽一处避免复制）：

```jsx
// #3006：weapp 静态状态统一出口——任何状态都能离开，无需先完成认证
const renderExitControls = () => (
  <View style={{ marginTop: 16, display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
    <View data-testid="face-verify-exit-back" onClick={goBack} style={{ paddingLeft: 24, paddingRight: 24, height: 40, borderRadius: 20, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
      <Text style={{ fontSize: 14, color: '#fff' }}>返回</Text>
    </View>
    <Text data-testid="face-verify-exit-profile" onClick={goToProfile} style={{ marginTop: 10, fontSize: 12, color: '#71717a' }}>暂不实名认证？前往退出登录</Text>
  </View>
)
```

四个调用点（每个静态分支都必须渲染这两个控件）：

1. `:549-560` status-only 卡片：`{renderStatusBar()}` 之后插入 `{renderExitControls()}`；
2. `:561-571` `!capabilityLoaded` 卡片：`加载中…` 文本之后插入 `{renderExitControls()}`；
3. `:574-608` `autoAvailable` 卡片：绿色自动核身框 `</View>` 之后（卡片内）插入 `{renderExitControls()}`；
4. `:618-630` 桌面微信提示：把现有单个「返回」`View`（`onClick={goBack}`）替换为 `{renderExitControls()}`（保留 `goBack` 语义，补逃生入口）。

**不改**：相机采集态与相机错误态（`:636-770`，含 `cameraErr` 的「返回」与上传/重试逻辑，D9）、H5 分支（`:786-820`，
R2 用文案选择器回归，不新增源码锚点）、`goBack` / `goToProfile` 实现、`index.config.ts`。

**B2. `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx` —— 落地不再强制核身**

`doResumeRebind()` 末尾（`:160`）由：

```js
Taro.redirectTo({ url: '/pages-weapp/face-verify/index', fail: () => Taro.switchTab({ url: '/pages-weapp/home/index', fail: () => {} }) })
```

改为「回首页 + 可稍后认证」：

```js
dialog.toast(t('注册完成，可稍后完成实名认证'), { duration: 2000 })
Taro.switchTab({ url: '/pages-weapp/home/index', fail: () => Taro.reLaunch({ url: '/pages-weapp/home/index', fail: () => {} }) })
```

- **不改**其它分支（`action==='pay'` / `'restart'` / 新建会话 → 支付页）；
- 文件内 `face-verify` 命中数必须为 **0**（R3 守卫）。

**B3. `docs/spec/ui/ui.md` §2.6.2a-1（#2202 节，`:896-908`）—— 口径改写**

替换为以下四段（标题改为「实名核身门控与退出（#2202 → #3006）」）：

1. **门控位置**：核身只在**履约入口**拦截——下单/支付命中 `40310` 时提示「请先完成实名认证」，并提供「去实名认证」与
   「暂不认证（订单已为您暂存）」（调用点口径见 #3005）；`pending_review` 同样不可下单（必须 `verified`）。
2. **禁止条款**：**不得**因 `id_verify_status` 做全局 `redirect`（含关闭小程序重开后自动跳回核身页）；未实名用户可自由浏览/加购。
3. **核身页出口（#3006）**：核身页**任何状态都必须有可见出口**，无需先完成认证——5 类状态表：
   `loading / 能力加载中`、`status-only（verified / 未上传证件照 / pending_review）`、`自动核身表单（weapp auto_enabled=true）`、
   `桌面微信提示`、`相机采集态 / 采集失败态`；前四类=「返回」+「暂不实名认证？前往退出登录」，相机两类=「返回」（采集态另有逃生入口）。
   「返回」：栈内有上级 → `navigateBack`；无上级 → 回「我的」（不得无条件 `navigateBack`，#2238）。
4. **豁免规则（保留）**：仅纯顾客（`role==='USER' && !oid && !tid`）；员工/管理员豁免；桌面微信阻断相机采集并提示用手机微信（提示页须有出口）。

**B4. 测试（新增 2 个文件）**

1. `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx`（vitest + page-smoke，真实 `render()`；R1/R2）：
   - **R1 七个 weapp 静态状态**（`__envState.miniProgram = true`；每个 fixture 清空 `app_config` 后按需 seed）：
     S1 `loading`（`/api/users/me` 永不 resolve）→ status-only；
     S2 `verified`；S3 `status=none` 且无 `id_photo_*`（`!hasIdPhoto`）；S4 `pending_review`（有证件照）→ status-only；
     S5 能力加载中（无 `app_config` 缓存 + `/api/config` 永不 resolve + `status=uploaded` + 有证件照）→ `!capabilityLoaded`；
     S6 自动核身（`localStorage.app_config = {"face_verify":{"auto_enabled":true}}` + `status=uploaded` + 有证件照）→ `autoAvailable`；
     S7 桌面微信（`app_config.face_verify.auto_enabled=false` + `status=uploaded` + 有证件照 + `Taro.getSystemInfoSync` → `platform:'mac'`）→ `isDesktopWeapp`。
     每个状态断言 `[data-testid="face-verify-exit-back"]` 与 `[data-testid="face-verify-exit-profile"]` 各存在 1 个（累计 7/7）；
   - **点击行为**（在 S4 上）：`getCurrentPages` 返回 2 项 → 点 back → `Taro.navigateBack` 被调用 1 次且 `Taro.reLaunch` 0 次；
     改为 1 项 → 点 back → `Taro.reLaunch` 收到 `{ url: '/pages-weapp/profile/index' }` 且 `navigateBack` 0 次；
     点 profile → `Taro.switchTab` 收到 `{ url: '/pages-weapp/profile/index' }`；
   - **负例（断言有鉴别力）**：渲染一个无出口的桩组件 → 两个选择器均查不到（`FY_NEG_CONTROL_EMPTY=1`）。
   - **R2 H5 回归**（`miniProgram=false`，`status=rejected`，`MemoryRouter` + `/profile` 路由）：
     逃生入口文案「暂不实名认证？前往退出登录」存在，点击后落到 `/profile` 路由元素。
2. `frontend-mobile/scripts/page-smoke/rebind-landing-3006.test.jsx`（R3，源码接线守卫 + 注入负例）：
   - 读取 `src/pages-weapp/profile-complete/ProfileComplete.jsx`，抽取 `doResumeRebind` 函数体：断言 `face-verify` 命中 0、`/pages-weapp/home/index` 命中 ≥1、`switchTab` 命中 ≥1；
   - 负例 1（修前片段）：把旧 `Taro.redirectTo({ url: '/pages-weapp/face-verify/index' ... })` 注入函数体 → 守卫必须判红；
   - 负例 2（只 toast 不导航）：删掉 `switchTab` 行只留 toast → 守卫必须判红（防「删了跳转但没落点」）。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | weapp 静态状态（status-only / 能力加载中 / auto / 桌面微信）出口缺失或不全 | 现状 | **翻转**为「4 段静态分支统一渲染 2 个出口（桌面微信补齐逃生入口）」；相机错误/采集态已有「返回」**保持**（D9） | §0 第 1–5 条 |
| F2 | 相机采集态（idle/photo_done/recording/blink/uploading/fail）与 H5 卡片已有出口 | 现状 | **保持**（只补回归用例） | §0 第 8–9 条 |
| F3 | 注册/rebind 完成 → 强制核身页 | 现状 | **翻转**为回首页 + 可稍后认证 | §0 第 11 条 |
| F4 | `goBack` 的「无上级页 → reLaunch 我的」 | #2238 修复 | **保持**（禁止改成无条件 navigateBack） | §0 第 6 条 |
| F5 | `pending_review` 语义（等待人工审核，不可重复提交） | 现状 | **保持** | §0 第 1 条 |
| F6 | 原生导航栏（非 custom） | 现状 | **保持** | 方法论 7 |
| F7 | `40310` 调用点对话框 / 全局跳转移除 / 上传链路 | 其它子任务 | **不在本单** | D1 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 weapp 七个静态状态（loading / verified / 无证件照 / pending_review / 能力加载中 / 自动核身 / 桌面微信）各自同时具备「返回」与「暂不实名认证」出口，且点击行为符合 `goBack`/`goToProfile` | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx` | `bash scripts/verify-3006.sh r1` | `__envState.miniProgram=true`；`/api/users/me` 与 `/api/config` 按 fixture 打桩/挂起；`getCurrentPages()` 长度 1 与 2 | weapp（jsdom 垫片，真实 render） | `FY_STATES=7`、`FY_EXIT_BACK=7`、`FY_EXIT_PROFILE=7`、`FY_BACK_NAV=1`、`FY_BACK_RELAUNCH=1`、`FY_PROFILE_NAV=1`、`FY_NEG_CONTROL_EMPTY=1`、`R1_OK=1` | R1 |
| R2 H5 卡片态与逃生入口不退化，点击回「我的」 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx` | `bash scripts/verify-3006.sh r2` | `__envState.miniProgram=false`；`status=rejected`；MemoryRouter | H5（jsdom 垫片，真实 render） | `H5_EXIT_PROFILE=1`、`H5_PROFILE_NAV=1`、`R2_OK=1` | R2 |
| R3 注册/rebind 落地不再强制进核身页，且落到首页（不留在原地） | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/scripts/page-smoke/rebind-landing-3006.test.jsx` | `bash scripts/verify-3006.sh r3` | 源码接线守卫 + 两条注入片段（修前 redirect / 只 toast 不导航） | weapp（源码接线断言） | `REBIND_FACE_VERIFY_HITS=0`、`REBIND_HOME_SWITCH=1`、`REBIND_NAIVE_REDIRECT_RED=1`、`REBIND_NO_NAV_RED=1`、`R3_OK=1` | R3 |
| R4 `ui.md §2.6.2a-1` 口径：仅下单/支付拦截、禁止全局 redirect、任何状态可退出且 5 类状态列全（含 auto / 能力加载中） | `docs/spec/ui/ui.md` | `bash scripts/verify-3006.sh r4` | 修后文档 | 文档 | `DOC_UI_NO_FORCE_PULLBACK=1`、`DOC_UI_ORDER_ONLY_GATE=1`、`DOC_UI_ANY_STATE_EXIT=1`、`DOC_UI_EXIT_STATES=5`、`R4_OK=1` | R4 |
| R5 pre-ready 门禁（静态 + 证据 + 批次绑定） | `docs/evidence/3006/pre-ready-3006.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3006 --summary-file docs/evidence/3006/work-summary.md --changed-files docs/evidence/3006/changed-files.txt --evidence-file docs/evidence/3006/evidence.json --report docs/evidence/3006/pre-ready-3006.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3006` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R5 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3006.sh r1` | `docs/evidence/3006/R1-weapp-exits.txt` | exit 0；首行 provenance；含 `FY_STATES=7`、`FY_EXIT_BACK=7`、`FY_EXIT_PROFILE=7`、`FY_BACK_NAV=1`、`FY_BACK_RELAUNCH=1`、`FY_PROFILE_NAV=1`、`FY_NEG_CONTROL_EMPTY=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 8 个 token 全为期望值 | 任一静态状态缺出口（`FY_EXIT_BACK`/`FY_EXIT_PROFILE` 小于 7）、点击无导航（`FY_BACK_NAV`/`FY_PROFILE_NAV` 为 0）、无出口桩未判空（`FY_NEG_CONTROL_EMPTY` 为 0）→ 失败 | dev |
| R2 | `bash scripts/verify-3006.sh r2` | `docs/evidence/3006/R2-h5-exit.txt` | exit 0；含 `H5_EXIT_PROFILE=1`、`H5_PROFILE_NAV=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 3 个 token 全为期望值 | H5 逃生入口被删或点击未落到 `/profile` → 失败 | dev |
| R3 | `bash scripts/verify-3006.sh r3` | `docs/evidence/3006/R3-rebind-landing.txt` | exit 0；含 `REBIND_FACE_VERIFY_HITS=0`、`REBIND_HOME_SWITCH=1`、`REBIND_NAIVE_REDIRECT_RED=1`、`REBIND_NO_NAV_RED=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 落地仍跳核身页、未落到首页、两条注入片段未判红 → 失败 | dev |
| R4 | `bash scripts/verify-3006.sh r4` | `docs/evidence/3006/R4-docs.txt` | exit 0；含 `DOC_UI_NO_FORCE_PULLBACK=1`、`DOC_UI_ORDER_ONLY_GATE=1`、`DOC_UI_ANY_STATE_EXIT=1`、`DOC_UI_EXIT_STATES=5`、`R4_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 文档仍写「拉回（强制）」、未写禁全局 redirect、5 类状态漏任一类（尤其 auto / 能力加载中）→ 失败 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3006 --summary-file docs/evidence/3006/work-summary.md --changed-files docs/evidence/3006/changed-files.txt --evidence-file docs/evidence/3006/evidence.json --report docs/evidence/3006/pre-ready-3006.json` | `docs/evidence/3006/pre-ready-3006.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `platformMock.__envState.miniProgram=true`；7 个 fixture：`/users/me` = 挂起 / `verified` / `none`+无证件照 / `pending_review`；无 `app_config` + `/config` 挂起 + `uploaded`；`app_config.auto_enabled=true` + `uploaded`；`app_config.auto_enabled=false` + `uploaded` + `platform:'mac'`；`getCurrentPages()` 1/2 两种 | `npx vitest run --config vitest.config.js scripts/page-smoke/face-verify-exit-3006.test.jsx`（包装于 `scripts/verify-3006.sh r1`） | `docs/evidence/3006/R1-weapp-exits.txt` |
| R2 | `__envState.miniProgram=false`；`status=rejected`；点击逃生入口 | 同一用例文件的 H5 分组（`verify-3006.sh r2`） | `docs/evidence/3006/R2-h5-exit.txt` |
| R3 | 修后 `ProfileComplete.jsx` + 两条注入片段（修前 `redirectTo` 版；只 toast 不导航版） | `npx vitest run --config vitest.config.js scripts/page-smoke/rebind-landing-3006.test.jsx`（包装于 `scripts/verify-3006.sh r3`） | `docs/evidence/3006/R3-rebind-landing.txt` |
| R4 | 修后 `docs/spec/ui/ui.md` §2.6.2a-1 | `bash scripts/verify-3006.sh r4` | `docs/evidence/3006/R4-docs.txt` |
| R5 | 修后 HEAD（干净树、已 push `origin/issue-3006`） | `pre-ready-check.sh` | `docs/evidence/3006/pre-ready-3006.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 逐字一致（P14）。
- **自检结论**：每份文本产物末行 `# RESULT=PASS` 且 `<RN>_OK=1`。
- **R1**：7 个状态各渲染 2 个出口（每个状态下两个选择器各命中 1 个；累计 7/7）；点击 back 产生「栈>1 → `navigateBack`」与「栈=1 → `reLaunch('/pages-weapp/profile/index')`」两种互斥结果；点击 profile 产生 `switchTab('/pages-weapp/profile/index')`；无出口桩组件两选择器均 0（负例控制）。
- **R2**：H5 卡片逃生入口存在且点击进入 `/profile`（回归 #2202）。
- **R3**：`doResumeRebind` 内 `face-verify` 命中 0，`/pages-weapp/home/index` + `switchTab` 命中 ≥1；两条注入片段必须判红。
- **R4**：文档含「不得因 `id_verify_status` 全局 redirect」「仅下单/支付 `40310` 拦截」「任何状态都必须有可见出口」，且出口章节命中 5 类状态关键字（`loading`、`status-only`、`自动核身`、`桌面微信`、`相机采集`）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3006/R1-weapp-exits.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3006/R2-h5-exit.txt` | 同上 |
| `docs/evidence/3006/R3-rebind-landing.txt` | 同上 |
| `docs/evidence/3006/R4-docs.txt` | 同上 |
| `docs/evidence/3006/pre-ready-3006.json` | gate JSON（`provenance.build/commit/dirty`） |

- `docs/evidence/3006/evidence.json`：`schema_version=1`、`issue=3006`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行 `command`/`assert`/`expected`/`negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render()` 七个 weapp 静态状态 + 点击导航断言 + 无出口负例控制 |
| R2 | render | jsdom 真实 `render()` H5 卡片态 + 逃生入口点击路由 |
| R3 | static | 源码接线守卫 + 两条注入负例（UI static exemption，Owner 豁免见 D6） |
| R4 | doc | `ui.md §2.6.2a-1` 口径断言（含 5 类状态关键字） |
| R5 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 本单只改核身页自身出口 + 注册落地页 + `ui.md §2.6.2a-1`；全局跳转判据（#3004，已 done）、`40310` 对话框（#3005）、上传链路（#3007）不在本单 | 子任务边界 |
| D2 | weapp 静态状态出口 = **页内两个控件**（返回 / 暂不实名认证），由单个 `renderExitControls()` 统一渲染；不改 `index.config.ts` 为 custom 导航 | 方法论 7 + 无上级页场景 |
| D3 | `goBack` 语义不变（栈>1 → `navigateBack`；否则 `reLaunch` 我的），禁止无条件 `navigateBack`（#2238 框架错误） | §0 第 6 条 |
| D4 | 注册/rebind 落地 = 回首页 + toast「可稍后完成实名认证」；不得「只 toast 不导航」 | 用户可继续浏览（Owner 口径） |
| D5 | `pending_review` 不可重复提交（保持等待审核语义） | §0 第 1 条 |
| D6 | R3 证据 = 源码接线断言 + 注入负例，**UI static exemption（Owner 豁免）**沿用 #2674 D9 / #2703 D6 / #2733 D6；R1/R2 必须有真实 render 证据 | Architect / Owner |
| D7 | 真机 iOS/Android 复验（状态态出口可点、重开不被拉回）归部署侧 `[Ops-Followup of #3006]`（`waitForConfirm`，无 `status:*`），不作为合同行 | Architect / ops |
| D8 | `historical_baseline` = 修前 status-only/能力加载中/auto 三段零出口、桌面微信仅返回、落地强制核身；`target_semantics` = 七个静态状态各有两出口 + 落地回首页（相机错误/采集态维持「返回」，D9） | 本计划锁定 |
| D9 | 相机采集态（idle → fail，`:645-770`）与 H5 卡片既有出口 **保持不动**：它们已有「返回」语义（采集态另有逃生入口），本单不为它们重排视觉 | 本计划锁定（避免相机链路回归） |
| D10 | `auto`（微信自动核身）**在本单范围内**：它是 Issue 验收 1 明确列举的状态，且真机可达（`/api/config` 的 `face_verify.auto_enabled`）；不得以「不在 Rev 1 矩阵」为由排除 | 本 Rev 修订依据 |
| D11 | 全量 page-smoke / `build:weapp` 由批次 gate #2450 承担；行级只跑两个定向用例文件 | #2651 吞吐规则 |

### 10. Out of Scope

- 不改 `hooks/useIdentityGuard.js`、`services/api.js`、`App-H5.jsx`（#3004，已 done）。
- 不改 `Checkout*` / `Payment*` 的 `40310` 分支（#3005）。
- 不改支付成功后的 `navigate('/face-verify')` / `Taro.redirectTo('/pages-weapp/face-verify/index')` 落点（`pages/Payment.jsx:395`、`pages-weapp/payment/Payment.jsx:365`）——核身页获得出口后不再构成「锁死」，其产品口径归注册闭环与 #3005；如 Owner 要求同样改为可跳过，另立 Issue。
- 不改上传链路（`IdPhotoUploader` / `FaceCaptureUploader` / `FaceVerify` 的上传函数）（#3007）。
- 不改后端（`backend/handlers/identity_gate.go`、`face_capture.go`、`face_review.go`）。
- 不改 `index.config.ts` 为 custom 导航栏；不重排相机态/H5 视觉样式。
- 不跑全量 `npm run smoke` / `npm run build:weapp`（批次 gate 承担）。

### Dependencies

- #3004

### 10.1 依赖说明

「关闭小程序重开不再被拉回」依赖 #3004 移除全局跳转（已合入 develop）；本单的 R1 七状态出口不依赖它，但 `docs/spec/ui/ui.md` 的禁止条款与其实现保持一致。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 用户在核身页无法退出（关闭小程序重开又回来） | `redirectTo` 进入核身页 + 静态卡片无出口 | 静态分支只渲染信息卡，未带导航控件 | 无「每个状态都有出口」的 render 断言 | 相机态/H5 已有出口 | 页面层 | 修前 R1 七状态命中 0 个出口锚点；修后 7×2 | R1 七状态断言 |
| **自动核身（auto）用户被锁死（Rev 1 漏项）** | `auto_enabled=true` → 仅渲染自动核身表单 | Rev 1 的矩阵只枚举 status-only 4 态 | 计划没把分支枚举完整，代码缺口就此漏过 | `!capabilityLoaded` 加载中态 | 页面层 | 修前 auto 分支出口计数 0；修后 2 | D10 + R1 S5/S6 两 fixture |
| 桌面微信提示只有「返回」，缺「暂不实名认证」 | 桌面微信提示（`isDesktopWeapp`） | 该分支是早期单独写的返回按钮，未纳入统一出口 | 无跨分支一致性断言 | 相机错误态（有「返回」，D9 保持） | 页面层 | 修前桌面 1/0；修后 2 | R1 S7 + 桌面分支替换为共用渲染器 |
| 注册完成被强制拉进核身页 | rebind 成功分支 `redirectTo` | 把「强制实名」误解为「强制进入页面」 | 无「落地落点」断言 | `Payment.jsx:395`（Out of Scope） | 页面层 | R3 修前守卫判红 → 修后 `REBIND_FACE_VERIFY_HITS=0` | R3 守卫 + 注入负例 |
| 「删了跳转但没落点」用户停在空白页 | 只删 `redirectTo` 不补导航 | 修复只做减法 | 仅断言「不跳核身」会放过 | 其它「终止流程」改动 | 页面层 | R3 负例 2 判红 | 正向断言「落到首页」 |
| 无条件 `navigateBack` 触发微信框架错误 | 栈内无上级页 | 忘记 #2238 的栈长判断 | 无导航分支断言 | 其它 `redirectTo` 进入的页面 | 导航实现 | R1 `FY_BACK_RELAUNCH=1`（栈=1 走 reLaunch） | D3 锁定 |
| 规格继续写「全局拉回」导致下次又实现成小黑屋 | 文档未同步 | 规格与 Owner 口径脱节 | 无文档断言 | `features.md` / `api.md`（#3004 已改） | 文档层 | R4 五段断言 | 文档断言纳入合同 |
| `pending_review` 被改成可重复提交 | 「让用户能操作」的过度解读 | 状态语义被改 | 无状态语义断言 | 审核流转 | 页面层 | D5 锁定 + R1 S4 fixture 断言状态渲染 | D5 |
| 真机表现与 jsdom 不一致（无截图） | 只跑 jsdom | 证据层级不足 | 无部署侧回评 | 全部 Taro 页面 | 部署侧 | D7 Ops-Followup | 收口时建 `waitForConfirm` |

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/FaceVerify.jsx`（weapp 静态状态统一出口：`renderExitControls()` + 4 个调用点）
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`（rebind 落地改回首页 + 可稍后认证）
- `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx`（新增：R1 七状态 + 点击 + 负例控制 / R2 H5）
- `frontend-mobile/scripts/page-smoke/rebind-landing-3006.test.jsx`（新增：R3 接线守卫 + 注入负例）
- `docs/spec/ui/ui.md`（§2.6.2a-1 口径改写）
- `scripts/verify-3006.sh`（新增：r1–r4 证据生成器）
- `docs/evidence/3006/R1-weapp-exits.txt`
- `docs/evidence/3006/R2-h5-exit.txt`
- `docs/evidence/3006/R3-rebind-landing.txt`
- `docs/evidence/3006/R4-docs.txt`
- `docs/evidence/3006/pre-ready-3006.json`
- `docs/evidence/3006/evidence.json`
- `docs/evidence/3006/plan.md`
- `docs/evidence/3006/work-summary.md`
- `docs/evidence/3006/changed-files.txt`

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.6.2a-1（#2202 节） | 门控阈值写成「拉回（强制）`none/uploaded/rejected` → 全局拉回核身页」+ 豁免页 `profile`/`face-verify`；出口仅写「保留系统返回」 | ① 门控只在**下单/支付入口**（`40310` → 可关闭对话框 + 暂存订单）；② 明确**禁止**因 `id_verify_status` 做全局 `redirect`；③ 核身页 **任何状态**（loading / 能力加载中 / status-only / 自动核身 / 桌面微信 / 相机采集与失败）都要有可见出口，前四类同时具备「返回」与「暂不实名认证」 | 现状把「未实名不能下单」实现成「不能看也不能退出」；Rev 2 额外修正出口枚举漏 `auto` 的问题（与 Issue 验收 1 对齐） |

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: M
- Basis: 2 个产品文件（核身页 4 段静态分支 + 注册落地页）+ 2 个 page-smoke 用例文件（7 个 render fixture + H5 回归 + 守卫负例）+ 1 份规格小节 + 1 个证据脚本 + 5 条证据行；无后端、无 migration、无 API 契约变更
- Confidence: high（三段零出口与桌面微信出口计数均静态可证；`autoAvailable` 由 `/api/config` 下发、真机可达）

*Model: DeepSeek V4.1 Flash 1017*


