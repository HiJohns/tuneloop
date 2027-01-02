## Accepted Plan (Rev 1)

Issue: #3879 — [Bug][H5] 人脸核身提交后返回在 /profile/edit 与 /face-verify 间循环跳转，无法退出
Checks-Index: v1
Tags: bug, status:todo, size:M, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M,code:js,ui" --files "frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx,scripts/verify-3879.sh,docs/spec/ui/ui.md,docs/cases/id-photos.md" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/frontend-diag.md` / `prompts/checks/diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`（流程/工作量标签，不是 checks 模块；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤覆盖并记录 `SKIP:CHECK_NOT_SELECTED`：`render-smoke-check` / `frontend-ui-interaction-check` / `ux-walkthrough` 由 R1–R3 真实 jsdom `render(` + `fireEvent` + `screen` + `@testing-library/react` DOM 断言承担；`reachability` / `silent-error-check` 由 R1/R2 拒绝回弹与 replace/back 断言承担；`core-doc-check` / `core-update-audit` 由 `docs/spec/ui/ui.md` 与 `docs/cases/id-photos.md` 的 R5 静态断言承担；`contract-check` / `api-path-check` / `migration-audit` / `i18n-scan` / `presentation-contract` 不触发（本单不改 API/后端/DB/模型，不新增 locale 键或 section/export 体系）；`fn-contract-check` / `rich-content-check` / `external-api-check` / `import-removal` / `test-and-audit-card` / `e2e-replay-assertion` / `replay-equivalence` / `multi-node-collaboration` 与本单无关。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `vitest` / `node` / `npm run build` / `eslint` / `make` / 全量 pre-ready，未创建 worktree、未修改业务代码；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 缺失/不适用 → `WARN:BLOG_RECENT_UNAVAILABLE`；已核对 `docs/blog.md` 与当前 Issue 上下文，无与 #3879 相反的既有裁定。
> * **Core Update Required**：否。Issue 与核心文档不冲突——`docs/spec/ui/ui.md` 现有「返回」语义仅描述 weapp 栈内/栈空，本单在既有 H5 `H5PageHeader` 返回契约上补齐 H5 history 语义并同步 `docs/cases/id-photos.md`（正常文档同步，非核心语义变更）。
> * **不拆分**：单一缺陷（FaceVerify H5 导航语义）改动 1 个业务源文件 + 1 个回归测试 + 1 个证据 runner + 2 份文档，属 `size:M`；不拆分子任务。
> * **前端 Bug 预诊断（frontend-diag / diag-feasibility）**：Owner 已给出可复现现象与根因（push 污染 history 栈），无 JS 运行时错误、无白屏/Console 报错需要诊断日志；按「direct-fix shortcut」直接生成定位修复计划，不添加 `console.log`/`alert` 诊断代码。

## 0. 现状核对（只读，baseline `origin/develop` @ `fe892b0ea`）

| # | 事实（可复现） | 位置（baseline） | 影响 |
|---|---|---|---|
| F1 | 编辑资料页「发起人脸识别」H5 用 `navigate('/face-verify')` push 进入核身页（正常入口，保持） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:69-77` | H5 历史栈：`/profile/edit` → `/face-verify`（需要可返回） |
| F2 | `goBack()` 在 H5 无条件 `navigate('/profile/edit')`（push），不是 `history.back()` / replace；页头返回与内部返回都叠加新历史条目 | `frontend-mobile/src/pages/FaceVerify.jsx:259-273`（H5 分支 260），H5 页头 `H5PageHeader onBack={goBack}` 在 `:1315` | 在 `/face-verify` 点返回 push 新 `/profile/edit`；浏览器后退又回旧 `/face-verify` → 两页循环 |
| F3 | 提交成功回调在 H5 于 800ms 后 `navigate('/profile/edit')`（push），历史栈变成 `... → /profile/edit → /face-verify → /profile/edit` | `frontend-mobile/src/pages/FaceVerify.jsx:1334-1348`（核心 1342-1345） | 提交成功后返回仍会回到 `/face-verify`，无法退出循环 |
| F4 | H5 两个逃生/跳转入口 `goUploadId` 与 `goToProfile` 均用 `navigate(...)`（push） | `frontend-mobile/src/pages/FaceVerify.jsx:275-289` | 从 `/face-verify` 去上传证件照或去 `/profile` 后，浏览器后退重新进入 `/face-verify` |
| F5 | weapp 语义必须保持：`goBack` 栈>1 → `Taro.navigateBack()`，栈≤1 → `Taro.reLaunch('/pages-weapp/profile/index')`；`goUploadId` → `Taro.navigateTo('/pages-weapp/profile/edit/index?section=id-photo')`；`goToProfile` → `Taro.switchTab('/pages-weapp/profile/index')`；`finishSubmit` 800ms 后调用 `goBack()` | `frontend-mobile/src/pages/FaceVerify.jsx:260-289,519-533` | 本单只改 H5 分支，weapp 现有导航与页面栈语义不得回归 |
| F6 | React Router v6 `BrowserRouter` 在 `window.history.state` 维护 `{ usr, key, idx }`；`idx` 为应用内历史深度，初始直开页面为 `0`，push 后递增 | `frontend-mobile/src/App-H5.jsx:271`（`BrowserRouter`）；`frontend-mobile/node_modules/@remix-run/router`（react-router-dom 6.30.3）只读核对 | H5 可据此判断「有应用内上级」→ `navigate(-1)`；无上级（直接访问 `/face-verify`）→ `navigate('/profile/edit', { replace: true })`，不依赖不可靠的 `window.history.length` |
| F7 | 既有 H5/weapp FaceVerify smoke 只覆盖 weapp 出口点击、状态渲染、上传取消/恢复与 H5 部分失败；没有断言 H5 真实 history 栈或提交成功后的落地/回退路径 | `frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx`、`face-verify-exit-3006.test.jsx`、`face-verify-resume-3491.test.jsx`、`face-verify-ux-3486.test.jsx`、`id-photo-face-cta-3531.test.jsx` | 测试盲区：push 循环在单页 smoke 中无法暴露 |
| F8 | `docs/spec/ui/ui.md` 的「返回」语义仅写 weapp 栈内/栈空；H5 无显式 history/替换语义；`docs/cases/id-photos.md` 未记录 H5 提交后返回栈行为 | `docs/spec/ui/ui.md:1085`；`docs/cases/id-photos.md`（实名核身页/编辑资料相关章节） | 需同步 H5 返回与 replace 语义，防止后续页面复制 push 返回模式 |
| F9 | 关联单 #3876 正在重整实名认证流程（`status:wip`），可能触碰 `EditProfile.jsx`/后端实名文件；本单只改 `FaceVerify.jsx` 导航逻辑，不改 `EditProfile.jsx`、不改后端 | Issue #3879「关联」；`gh issue view 3876`（只读） | 若 #3876 后续也改 `FaceVerify.jsx`，以本单 H5 history 语义为准合并，不改变 #3876 状态机 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 根因 | 具体处置步骤 |
|---|---|
| 提交成功后替换当前页或回到上一层，不在历史中留下可再次进入 `/face-verify` 的栈条目；点击返回/浏览器后退稳定回 `/profile/edit` 或 `/profile`，不再回弹 | D1：`onSubmitSuccess` H5 分支改为 `navigate('/profile/edit', { replace: true })`（replace 移除 `/face-verify` 当前条目）；R1 真实 BrowserRouter history 栈断言提交后后退不再回到 `/face-verify` |
| `/face-verify` 返回按钮优先 `history.back()` / replace 语义；直接打开（无上级历史）fallback 到 `/profile/edit` | D2：`goBack` H5 分支检查 `window.history.state?.idx`：`idx > 0` → `navigate(-1)`；否则 `navigate('/profile/edit', { replace: true })`；R2 覆盖有上级与直接打开两条路径 |
| 从 `/profile/edit` 进入 `/face-verify` 正常；提交、取消、直接访问均有可用出口 | 保留 `EditProfile.jsx:75` H5 push 进入；`goBack`/`goToProfile`/`goUploadId` 在 H5 均可用；直接访问与取消（返回）有 fallback 出口；R1/R2 覆盖进入、提交、返回、直接打开、去上传证件照、逃生去个人中心 |
| `goUploadId`（FaceVerify.jsx:276）与 `goToProfile`（FaceVerify.jsx:285）同类历史栈污染风险 | D3：H5 分支分别改为 `navigate('/profile/edit?section=id-photo', { replace: true })` 与 `navigate('/profile', { replace: true })`；R2 断言离开后浏览器后退不回到 `/face-verify` |
| 补 H5 真实 history 栈回归测试：`/profile/edit → /face-verify → 提交成功 → 返回` 后落在 `/profile/edit` 或 `/profile`，且继续后退不再回到 `/face-verify`；weapp 现有 `navigateBack`/`reLaunch` 语义不回归 | 新增 `frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx`：R1 使用 `BrowserRouter` + jsdom 真实 `window.history`（含 `idx`）驱动真实 `EditProfile` CTA → 真实 `FaceVerify` → mock `FaceCaptureUploader` 触发 `onSubmitSuccess` → 真实 `window.history.back()`；R2 覆盖返回/直接访问/replace 入口；R3 在 weapp 平台 mock 下断言 `Taro.navigateBack`/`Taro.reLaunch`/`Taro.navigateTo`/`Taro.switchTab` 与既有 FaceVerify smoke 回归 |

## 1. 实现设计（实现前锁定）

### D1 `onSubmitSuccess` H5 提交成功改用 replace（`frontend-mobile/src/pages/FaceVerify.jsx`）

- 在 H5 `FaceCaptureUploader` 的 `onSubmitSuccess` 回调中：
  - 保留 `deleteResumeMarker()`、`setResumeMarker(null)`、`setCaptureOverride(false)`、`setStatus('pending_review')`、`setRejectReason('')`、`dialog.toast('提交成功，等待审核')` 与 `setTimeout(..., 800)` 及 `unmountedRef.current` 守卫不变；
  - 将 `navigate('/profile/edit')` 改为 `navigate('/profile/edit', { replace: true })`。
- 结果：`/profile`(idx0) → `/profile/edit`(idx1) → `/face-verify`(idx2) 提交成功后当前 idx2 条目替换为 `/profile/edit`（历史栈 idx0 `/profile`、idx1 `/profile/edit`、idx2 `/profile/edit`），`window.history.back()` 落在 `/profile/edit`，再后退落在 `/profile`，永不回到 `/face-verify`；不新增历史条目。
- weapp 不受影响：weapp 提交成功走 `finishSubmit` → `goBack()`（`navigateBack`/`reLaunch`）保持原逻辑。

### D2 `goBack` H5 优先应用内回退，无上级时 replace fallback（`frontend-mobile/src/pages/FaceVerify.jsx`）

- 新增只读判定（组件内常量/函数，避免依赖 `window.history.length`）：
  - `const canH5GoBack = () => typeof window !== 'undefined' && Boolean(window.history && window.history.state && typeof window.history.state.idx === 'number' && window.history.state.idx > 0)`。
- `goBack()` H5 分支：
  - `if (!env.isMiniProgram) { if (canH5GoBack()) { navigate(-1); return } navigate('/profile/edit', { replace: true }); return }`
- weapp 分支保持现状：`Taro.getCurrentPages()` 栈 > 1 → `Taro.navigateBack()`；否则 `Taro.reLaunch({ url: '/pages-weapp/profile/index' }).catch(() => {})`。
- 语义验证：
  - `/profile/edit` → `/face-verify`（`idx` 1→2）点返回 → `navigate(-1)` 回到 `/profile/edit`，不 push；
  - 直接打开 `/face-verify`（`idx` 0）点返回 → `navigate('/profile/edit', { replace: true })`，当前条目替换为 `/profile/edit`，历史深度不增加；
  - 提交成功后当前页为 `/profile/edit`，若再点返回：`idx > 0` 时 `navigate(-1)` 回到上一应用页（`/profile/edit` 或 `/profile`），不再回 `/face-verify`。

### D3 `goUploadId` / `goToProfile` H5 改用 replace（`frontend-mobile/src/pages/FaceVerify.jsx`）

- `goUploadId`：H5 分支 `navigate('/profile/edit?section=id-photo', { replace: true })`；weapp 分支保留 `Taro.navigateTo({ url: '/pages-weapp/profile/edit/index?section=id-photo' }).catch(() => {})`。
- `goToProfile`：H5 分支 `navigate('/profile', { replace: true })`；weapp 分支保留 `Taro.switchTab({ url: '/pages-weapp/profile/index' })`。
- 结果：从核身页通过「去上传身份证」/「暂不实名认证？前往退出登录」离开后，浏览器后退不会重新进入 `/face-verify`（历史栈污染根除）。

### D4 文档同步（`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`）

- `docs/spec/ui/ui.md`（§2.6.2a-1「核身页出口」附近）：
  - 在「返回」语义段落后追加 H5 规则（标注 `#3879`）：H5 `goBack` 当 `window.history.state.idx > 0` 时 `navigate(-1)` 回退，直接打开（`idx <= 0`/无应用内上级）时 `navigate('/profile/edit', { replace: true })` fallback；H5 提交成功回 `/profile/edit`、`goUploadId` 回 `/profile/edit?section=id-photo`、`goToProfile` 去 `/profile` 均使用 `replace`，不在历史栈留下可再次进入 `/face-verify` 的条目；weapp `navigateBack`/`reLaunch`/`navigateTo`/`switchTab` 语义保持不变。
- `docs/cases/id-photos.md`（人脸识别/核身页相关章节）：
  - 追加 H5 返回/提交后历史栈用例：`/profile/edit → /face-verify → 提交成功 → 返回` 落在 `/profile/edit` 或 `/profile`，继续后退不再回 `/face-verify`；直接打开 `/face-verify` 点返回落 `/profile/edit`；weapp 原导航不回归（`#3879`）。

### D5 回归测试与证据脚本

- 新增 `frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx`：
  - **R1 H5 真实 history 栈（`BrowserRouter` + jsdom 真实 `window.history`）**：初始 `window.history.replaceState(null, '', '/profile')`，渲染真实 `EditProfile`（mock `IdPhotoUploader`/`AddressManager` 保持与既有 #3531 测试一致的最小桩）与真实 `FaceVerify`（mock `FaceCaptureUploader` 提供可点击的提交按钮并调用 `onSubmitSuccess()`）；点击 `/profile` 上的进入按钮 → 真实 EditProfile CTA `edit-face-verify-cta` → `/face-verify`；点击 mock 提交按钮；等待 800ms 后路径为 `/profile/edit` 且 `history.state.idx` 不因提交增加；然后真实 `window.history.back()` 断言落点不为 `/face-verify`（应为 `/profile/edit`），再 `back()` 断言落 `/profile`；输出 token。
  - **R2 H5 返回/直接访问/replace 入口**：
    - 有上级：`/profile/edit`(idx0) push `/face-verify`(idx1)，点击 `[data-testid="h5-page-back"]` → 路径 `/profile/edit` 且 `history.state.idx` 回到 0；
    - 直接打开：`replaceState(null, '', '/face-verify')` 渲染（idx0），点击返回 → 路径 `/profile/edit` 且 `history.state.idx` 仍为 0；点击浏览器回退不会到 `/face-verify`；
    - 无证件照状态（`/users/me` 返回无 id_photo_front/back）显示「去上传身份证 ›」：点击后路径 `/profile/edit?section=id-photo` 且回退不为 `/face-verify`；
    - 逃生入口「暂不实名认证？前往退出登录」：点击后路径 `/profile` 且回退不为 `/face-verify`。
  - **R3 weapp 回归（平台 mock `index.weapp`）**：`/users/me` 有证件照 + `face_verify.auto_enabled=false` 渲染手动通道；点击 `face-verify-exit-back` 且 `Taro.getCurrentPages()` 返回 2 项 → `Taro.navigateBack` 调用 1 次；`getCurrentPages()` 返回 1 项 → `Taro.reLaunch` 调用 `/pages-weapp/profile/index`；无证件照状态点击「去上传身份证 ›」→ `Taro.navigateTo` 调用 `/pages-weapp/profile/edit/index?section=id-photo`；点击逃生入口 → `Taro.switchTab` 调用 `/pages-weapp/profile/index`；输出 token；同时 runner 运行既有 FaceVerify page-smoke 回归。
- 新增 `scripts/verify-3879.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance`，末行 `verify_lib_finish 3879`；支持 `r1..r5|all`；重命令（vitest / eslint / build）经 `heavy-run.sh --scope host` 单条持锁；产物写 `docs/evidence/3879/R*.txt`；Node 22 与依赖缺失 exit 2，不降级为 PASS；不运行全量 smoke/go 套件。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3879.sh all`，再生成 `docs/evidence/3879/evidence.json` 与 `docs/evidence/3879/pre-ready-3879.json`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 提交后浏览器后退回到 `/face-verify` 并循环 | 从 `/profile/edit` 进入 `/face-verify` 提交成功 | `onSubmitSuccess` 使用 push `navigate('/profile/edit')` 留下可返回的 `/face-verify` 条目 | 既有 FaceVerify smoke 不检查真实 history 栈，只断言组件内状态/文案 | H5 提交成功后自动跳转；任何核身/上传完成回上一页的 setTimeout navigate | 页面导航层：H5 成功跳转改 `{ replace: true }` | R1 修复前提交后 back 会回到 `/face-verify`（FAIL），修复后 back 落 `/profile/edit` 且再 back 落 `/profile`（PASS） | 增加真实 BrowserRouter history 栈回归测试；H5 终态/离开跳转统一使用 replace |
| `/face-verify` 页头返回 push 新 `/profile/edit`，浏览器后退又回旧 `/face-verify` | 在 `/face-verify` 点击页头返回 | `goBack` H5 分支 `navigate('/profile/edit')` 推入新历史而非回退 | 既有 #3006/#3573 测试只覆盖 weapp `navigateBack`/`reLaunch` 出口 | `goUploadId`、`goToProfile` 的 H5 push 跳转；其它页面手写 `navigate('/x')` 返回 | 页面导航层：H5 `goBack` 优先 `navigate(-1)`/fallback replace | R2 修复前有上级点击返回后 `idx` 增长且旧 `/face-verify` 仍在栈（FAIL），修复后回到 `/profile/edit`（PASS） | 将 H5 返回语义写进 ui.md/cases；测试断言 history.state.idx 与后续 back 落点 |
| 直接打开 `/face-verify` 无上级历史，点返回可能离开应用或无效 | 新标签/直达 URL 打开 `/face-verify` 后点返回 | `goBack` H5 未区分有无应用内上级，也没有 fallback | 既有测试均从 MemoryRouter `/face-verify` 初始页渲染，未验证 replace fallback | 所有 H5 二级页直接用 history.back 的风险 | 页面导航层：`window.history.state.idx > 0` 判定 + replace fallback `/profile/edit` | R2 修复前直开点返回 push `/profile/edit` 使 idx 增长（FAIL），修复后 idx 保持 0 且路径 `/profile/edit`（PASS） | `canH5GoBack` 使用 React Router 的 idx 状态，不依赖 `history.length` |
| 从核身页去上传证件照后后退又进入 `/face-verify` | 无证件照用户在 `/face-verify` 点「去上传身份证 ›」 | `goUploadId` H5 使用 push `navigate('/profile/edit?section=id-photo')` | 无 H5 history 栈测试；#3531 只测 CTA 阻断/恢复 | `goToProfile` 逃生入口；其它页面跳转后返回 | 页面导航层：H5 `goUploadId` 改 replace | R2 修复前离开后 back 回 `/face-verify`（FAIL），修复后 back 不回核身页（PASS） | 所有从 `/face-verify` 离开的 H5 跳转统一 replace；测试断言后退路径 |
| 从核身页逃生去 `/profile` 后后退又进入 `/face-verify` | 在 `/face-verify` 点「暂不实名认证？前往退出登录」 | `goToProfile` H5 使用 push `navigate('/profile')` | 既有 #3006 只断言 weapp `switchTab`，H5 仅断言点击进入 `/profile`（未测后退） | `goToProfile` 在 weapp/H5 共用；其它退出入口 | 页面导航层：H5 `goToProfile` 改 replace | R2 修复前离开后 back 回 `/face-verify`（FAIL），修复后 back 不回核身页（PASS） | H5 逃生/完成跳转使用 replace；R2 覆盖 back 断言 |
| weapp 导航语义被 H5 修改误伤 | 修改共享 `goBack`/`goUploadId`/`goToProfile` 分支 | H5 与 weapp 共用函数，若分支条件写错会改变 weapp 行为 | 现有 weapp smoke 有覆盖但未在本次回归集合强制运行 | 共享 `.jsx` 多平台导航函数 | 页面导航层：仅修改 `!env.isMiniProgram` 分支，weapp 分支保持原文 | R3 修复前后 weapp token 均为期望；同时既有 face-verify smoke 全绿（PASS） | R3 显式验证 `navigateBack`/`reLaunch`/`navigateTo`/`switchTab` 四个出口 + 既有 smoke 回归 |
| 用 `window.history.length > 1` 误判可回退 | 浏览器此前访问过其他站点后直达 `/face-verify` | `history.length` 是会话总长度，不代表应用内上级 | 没有针对直达/session 长度 scenario 的断言 | `platform.browser.safeBack` 使用 `window.history.length > 1` | 页面导航层：使用 React Router `history.state.idx` | R2 直接打开场景下 `idx=0` 走 replace fallback（PASS）；错误实现会 push 导致 idx/栈断言失败 | ui.md/cases 记录 idx 判定规则；测试同时断言 `idx` 与路径 |
| 后续开发在 FaceVerify 新增跳转又使用 push 造成回归 | 新功能在核身页增加成功后跳转/返回 | 无统一 H5 history 契约，开发者按 `navigate('/x')` 直觉实现 | 测试只点当前按钮，不检查栈深度/back | 核身页内未来 CTA、上传取消/恢复面板跳转 | 页面导航层 + 文档约束 | 修复后 R1/R2 全 PASS；若新增 push 回退路径，R1/R2 的 back 断言 FAIL | R5 文档同步记录 replace/回退契约；R1/R2 作为长期回归证据 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 提交成功后的 H5 真实 history 栈：`/profile → /profile/edit → /face-verify → 提交成功 → back` 不回弹 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx` | H5 `/profile` → `/profile/edit` → `/face-verify`（`BrowserRouter` + jsdom 真实 `window.history`，`render(` + `fireEvent` + `screen` + DOM）→ `bash scripts/verify-3879.sh r1` | `/users/me` 返回 `id_verify_status=uploaded` 且有正反面照片；点击 `edit-face-verify-cta` 进入；mock `FaceCaptureUploader` 触发 `onSubmitSuccess`；等待 800ms；真实 `window.history.back()` 两次 | H5（真实 history 栈，DOM 断言） | 提交后路径 `/profile/edit`；第一次 back 落点不是 `/face-verify`（`/profile/edit`）；第二次 back 落 `/profile`；全程不再进入 `/face-verify`；token 全为 1 | `bash scripts/verify-3879.sh r1` → `docs/evidence/3879/R1-h5-history-submit.txt` |
| R2 H5 返回/直接访问/去上传证件照/逃生入口 replace 语义，无历史回弹 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx` | H5 `/face-verify`（有上级 `/profile/edit` 与直达两种初始栈；`render(` + `fireEvent` + `screen` + DOM）→ `bash scripts/verify-3879.sh r2` | 有上级点击 `h5-page-back`；直达 `idx=0` 点击 `h5-page-back`；无照片状态点击「去上传身份证 ›」；点击「暂不实名认证？前往退出登录」 | H5（真实 history 栈，DOM 断言） | 有上级返回 `/profile/edit` 且 `idx` 不增加；直达返回 `/profile/edit` 且 `idx=0`（replace 不 push）；去上传证件照落 `/profile/edit?section=id-photo` 后 back 不为 `/face-verify`；逃生去 `/profile` 后 back 不为 `/face-verify`；token 全为 1 | `bash scripts/verify-3879.sh r2` → `docs/evidence/3879/R2-h5-history-back.txt` |
| R3 weapp 现有导航语义不回归 + 既有 FaceVerify smoke 回归 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx` | weapp `/pages-weapp/face-verify/index` 平台 mock（`render(` + `fireEvent` + `screen` + DOM + Taro spy）→ `bash scripts/verify-3879.sh r3` | 栈 2 项点击返回；栈 1 项点击返回；无照片点击「去上传身份证 ›」；点击逃生入口；运行既有 4 个 FaceVerify smoke | weapp（Taro 页面栈 mock） | `Taro.navigateBack` 被调用；空栈 `Taro.reLaunch('/pages-weapp/profile/index')`；`Taro.navigateTo('/pages-weapp/profile/edit/index?section=id-photo')`；`Taro.switchTab('/pages-weapp/profile/index')`；既有 smoke 全部 PASS；token 全为 1/期望值 | `bash scripts/verify-3879.sh r3` → `docs/evidence/3879/R3-weapp-regression.txt` |
| R4 变更源文件 ESLint + fresh H5/weapp 构建 + weapp 原生 HTML 探针 + 既有 page-smoke 回归 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx` | `bash scripts/verify-3879.sh r4`（Node 22 ESLint + `npm run build:h5` + `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针 + 定向既有 smoke） | fix commit 后干净工作树，清空旧 dist | H5 + weapp 构建产物 | ESLint exit 0 且 `no-undef=0`；H5/weapp fresh build exit 0；`dist-weapp` 原生 HTML 标签（排除 `base.wxml`）计数 0；既有 FaceVerify smoke PASS；token 全为期望值 | `bash scripts/verify-3879.sh r4` → `docs/evidence/3879/R4-build-lint.txt` |
| R5 文档同步：H5 返回/替换语义与真实 history 栈用例写入 `ui.md` 与 `id-photos.md` | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md`、`scripts/verify-3879.sh` | `bash scripts/verify-3879.sh r5`（只读文档静态审计） | 文档已写入 #3879 H5 语义与用例 | 文档（仓库静态） | `ui.md` 含 #3879 H5 `idx` 判定 / `navigate(-1)` / replace fallback / 提交与离开 replace 语义；`id-photos.md` 含 H5 提交后返回不再回 `/face-verify` 用例与 weapp 不回归说明；token 全为 1 | `bash scripts/verify-3879.sh r5` → `docs/evidence/3879/R5-docs-sync.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 H5 提交成功 history 栈 | jsdom `window.history.replaceState(null, '', '/profile')`；真实 `EditProfile` + 真实 `FaceVerify`（`/users/me` id photos + uploaded；mock `FaceCaptureUploader` 触发 `onSubmitSuccess`）；`BrowserRouter`；按 `edit-face-verify-cta` → mock submit → `window.history.back()` 两次 | H5 `/profile` → `/profile/edit` → `/face-verify`（经 `scripts/verify-3879.sh r1`） | `docs/evidence/3879/R1-h5-history-submit.txt` |
| R2 H5 返回/直达/replace 出口 | jsdom `window.history` 初始有上级 `/profile/edit` 与直达 `/face-verify` 两组；`/users/me` 有照片/无照片两种；点击 `h5-page-back`、「去上传身份证 ›」、逃生入口；断言 `window.location.pathname`、`window.history.state.idx` 与后续 `back()` | H5 `/face-verify`（经 `scripts/verify-3879.sh r2`） | `docs/evidence/3879/R2-h5-history-back.txt` |
| R3 weapp 导航回归 | weapp 平台 mock（`env.isMiniProgram=true`）；`Taro.getCurrentPages()` 2 项与 1 项；`Taro.navigateBack`/`reLaunch`/`navigateTo`/`switchTab` spies；既有 FaceVerify smoke 夹具 | weapp `/pages-weapp/face-verify/index`（经 `scripts/verify-3879.sh r3`） | `docs/evidence/3879/R3-weapp-regression.txt` |
| R4 构建/lint/探针 | fix commit 后干净工作树；Node 22；`frontend-mobile/node_modules`；清空 `dist-h5`/`dist-weapp` 后 fresh build；ESLint 变更文件；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`）；既有 FaceVerify smoke | `bash scripts/verify-3879.sh r4`（ESLint + fresh build + 探针 + 定向 smoke） | `docs/evidence/3879/R4-build-lint.txt` |
| R5 文档同步 | `docs/spec/ui/ui.md` 与 `docs/cases/id-photos.md` 写入 #3879 关键契约句；grep 逐份断言 | `bash scripts/verify-3879.sh r5`（文档静态审计） | `docs/evidence/3879/R5-docs-sync.txt` |

### Assertions

- **headers**：每份 artifact 首行 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`evidence.json` `schema_version=1`、`dirty=false`、`commit`=最新 fix commit、`build` 匹配 `^1\.0\.[0-9a-f]{7,40}$`、`checks_applied` 含已读 5 个模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）。
- **title/section order**：`docs/spec/ui/ui.md` 保留既有章节顺序，在「核身页出口（#3006）」返回语义处追加 #3879 规则；`docs/cases/id-photos.md` 保留既有章节顺序，在人脸识别/核身页章节追加 #3879 H5 历史栈用例；页面标题保持「人脸识别」，不新增页首/返回控件。
- **row count**：Verification Matrix 与 Evidence Contract 各 5 行（R1–R5 一一对应）；Bug Reflection Matrix 8 行；G0 5 行。
- **ID set**：R1、R2、R3、R4、R5 无重复；contract token 名称与契约单元格逐字一致（禁止增删/改名）；产物不含重复行/别的 Issue 的 token。
- **language**：用户面文案保持原中文（「返回」「去上传身份证 ›」「暂不实名认证？前往退出登录」「提交成功，等待审核」等），不泄漏内部 `idx`/history 术语到可见文本。
- **derived values**：`/profile/edit → /face-verify` 提交成功并回到 `/profile/edit` 后，历史栈中不存在可后退到的 `/face-verify` 条目（`window.history.back()` 路径 ≠ `/face-verify`）；直达 `/face-verify`（`idx=0`）点返回后 `pathname=/profile/edit` 且 `idx=0`（replace 未 push）；有上级返回后 `idx` 递减不增加；weapp `getCurrentPages().length>1 → navigateBack`、`length=1 → reLaunch('/pages-weapp/profile/index')`。
- **provenance**：所有 artifact 在 fix commit 后、干净 worktree 生成；R1–R3 使用真实 `@testing-library/react` `render(`/`fireEvent`/`screen` + jsdom 真实 `window.history`/Taro spy，不以源码 grep 或构建通过替代；R4 为 ESLint + fresh build + wxml 探针 + 既有 smoke 实测。
- **negative**：R1 不得出现提交后 back 落 `/face-verify`（若仍 push 则 FAIL）；R2 不得出现直达点返回后 `idx > 0`/路径非 `/profile/edit`、离开后 back 回 `/face-verify`；R3 不得出现 weapp `navigateBack` 缺失或用 `navigate('/profile/edit')` 替代；R4 不得出现 `no-undef>0`、build 非 0、wxml 原生 HTML 标签>0；R5 不得命中旧口径缺失（任一定义词缺失对应 token=0）；自检输出 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 进入 failures 并使对应行 FAIL。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | H5 jsdom `BrowserRouter` 真实 `window.history` 栈 + `render(`/`fireEvent` 断言 |
| R2 | runtime | H5 jsdom 真实 `window.history` 栈（返回/直达/离开 replace） |
| R3 | runtime | weapp 平台 mock + Taro spy 渲染点击 + 既有 smoke |
| R4 | static+build | ESLint + fresh H5/weapp build + wxml 原生 HTML 探针 + 定向 smoke |
| R5 | static | 文档关键契约句静态审计 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3879.sh r1` | `docs/evidence/3879/R1-h5-history-submit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_STACK_SUBMIT_LANDED=1` `H5_STACK_SUBMIT_PATH_EDIT=1` `H5_STACK_BACK1_NOT_FACE=1` `H5_STACK_BACK2_PROFILE=1` `H5_STACK_NO_LOOP=1` `H5_STACK_R1_EXIT=0` | 6 个 token 取断言列值 | 提交成功仍用 push `navigate('/profile/edit')` → back1 落到 `/face-verify`，`H5_STACK_BACK1_NOT_FACE=0`/`H5_STACK_NO_LOOP=0`；`onSubmitSuccess` 未触发或路径仍 `/face-verify` → `H5_STACK_SUBMIT_LANDED=0`；vitest 失败或超时 → `H5_STACK_R1_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3879.sh r2` | `docs/evidence/3879/R2-h5-history-back.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_BACK_PARENT_RETURNS_EDIT=1` `H5_DIRECT_OPEN_FALLBACK_EDIT=1` `H5_DIRECT_OPEN_REPLACE_NO_PUSH=1` `H5_UPLOAD_ID_REPLACE_CLEARS_FACE=1` `H5_ESCAPE_PROFILE_REPLACE_CLEARS_FACE=1` `H5_STACK_R2_EXIT=0` | 6 个 token 取断言列值 | H5 `goBack` 仍 push（有上级 back 后 `idx` 增加/回 `/profile/edit` 失败）→ `H5_BACK_PARENT_RETURNS_EDIT=0`；直达无上级未 fallback 或 push → `H5_DIRECT_OPEN_FALLBACK_EDIT=0`/`H5_DIRECT_OPEN_REPLACE_NO_PUSH=0`；`goUploadId`/`goToProfile` push 导致 back 回 `/face-verify` → 对应 token=0；vitest 失败 → `H5_STACK_R2_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3879.sh r3` | `docs/evidence/3879/R3-weapp-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_BACK_STACK_NAVIGATE_BACK=1` `WEAPP_BACK_EMPTY_RELAUNCH=1` `WEAPP_UPLOAD_ID_NAVIGATE_TO=1` `WEAPP_ESCAPE_SWITCH_TAB=1` `WEAPP_EXISTING_FACE_SMOKE=1` `R3_VITEST_EXIT=0` | 6 个 token 取断言列值 | weapp 分支被 H5 改动误伤：`navigateBack` 未调用→`WEAPP_BACK_STACK_NAVIGATE_BACK=0`；空栈未 `reLaunch`→`WEAPP_BACK_EMPTY_RELAUNCH=0`；上传未 `navigateTo`→`WEAPP_UPLOAD_ID_NAVIGATE_TO=0`；逃生未 `switchTab`→`WEAPP_ESCAPE_SWITCH_TAB=0`；既有 smoke 失败→`WEAPP_EXISTING_FACE_SMOKE=0`/`R3_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3879.sh r4` | `docs/evidence/3879/R4-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ESLINT_EXIT=0` `ESLINT_NO_UNDEF=0` `BUILD_H5_EXIT=0` `BUILD_WEAPP_EXIT=0` `WXML_NATIVE_TAGS=0` `EXISTING_PAGE_SMOKE_PASS=1` `R4_EXIT=0` | 7 个 token 取断言列值 | ESLint no-undef>0 或非 0 → `ESLINT_NO_UNDEF`/`ESLINT_EXIT` 非期望；fresh build 失败或复用旧 dist → `BUILD_H5_EXIT`/`BUILD_WEAPP_EXIT` 非 0；`dist-weapp/**/*.wxml`（排除 base.wxml）命中原生 HTML 标签（div/span/img/button/input/textarea/p/select/a）→ `WXML_NATIVE_TAGS>0`；既有 smoke 失败 → `EXISTING_PAGE_SMOKE_PASS=0` | dev |
| R5 | `bash scripts/verify-3879.sh r5` | `docs/evidence/3879/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_H5_HISTORY_BACK=1` `DOC_UI_H5_REPLACE_SEMANTICS=1` `DOC_CASES_H5_STACK=1` `DOCS_SYNC_EXIT=0` | 4 个 token 取断言列值 | `ui.md` 缺少 #3879 / `idx` 判定 / `navigate(-1)` / replace fallback → `DOC_UI_H5_HISTORY_BACK=0` 或 `DOC_UI_H5_REPLACE_SEMANTICS=0`；`id-photos.md` 缺少提交后返回不回 `/face-verify` 的 H5 用例 → `DOC_CASES_H5_STACK=0`；文档未同步只改代码 → `DOCS_SYNC_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3879/R1-h5-history-submit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3879/R2-h5-history-back.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3879/R3-weapp-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3879/R4-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3879/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3879/pre-ready-3879.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3879 正文与 Owner 根因：H5 `/profile/edit` 与 `/face-verify` 因 push 历史栈循环跳转；期望返回/replace 语义与真实 history 栈回归测试。
  2. 实现真值（baseline `origin/develop@fe892b0ea`）：`frontend-mobile/src/pages/FaceVerify.jsx:259-289,519-533,1315,1334-1348`（`goBack`/`goUploadId`/`goToProfile`/`finishSubmit`/`onSubmitSuccess`）；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:69-77`（H5 push 进入核身页，保持）；`frontend-mobile/src/components/H5PageHeader.jsx`（H5 返回按钮 `data-testid="h5-page-back"`）；`frontend-mobile/src/App-H5.jsx:271`（`BrowserRouter`）；`frontend-mobile/src/platform/browser.js:319-327`（`env.isMiniProgram`）。
  3. 路由真值：仅 H5 路由 `/profile`、`/profile/edit`、`/face-verify`（`frontend-mobile/src/App-H5.jsx:286-288`）；无后端/API 变更。
  4. History 真值：React Router DOM 6.30.3 `BrowserRouter` 通过 `createBrowserHistory` 在 `window.history.state` 写 `{ usr, key, idx }`（只读核对 `frontend-mobile/node_modules/@remix-run/router/dist/router.cjs.js:213-235,379-429`）；初始直开 `idx=0`，push 递增，replace 保持深度。
  5. 测试真值：`frontend-mobile/vitest.config.js`（jsdom、`scripts/page-smoke/**/*.test.jsx`、`@tarojs/components` → `src/taro-shim.js`、`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`）；既有 `face-verify-exit-click-3573.test.jsx`、`face-verify-exit-3006.test.jsx`、`face-verify-resume-3491.test.jsx`、`face-verify-ux-3486.test.jsx`、`id-photo-face-cta-3531.test.jsx` 的平台 mock 与 API stub 模式。
  6. 文档真值：`docs/spec/ui/ui.md:1075-1085`（核身页出口与返回语义）；`docs/cases/id-photos.md`（实名核身页/编辑资料/人脸识别章节）。
  7. 证据真值：`scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`）、`scripts/contract-tokens.sh`（token 唯一源）、`scripts/verify-3531.sh` / `scripts/verify-3765.sh`（Vitest + ESLint + fresh build runner 范例）。
- **差异核对（只读）**：F1–F9 覆盖根因、同类路径、测试盲区与文档缺口；实现只改 `FaceVerify.jsx` H5 导航分支，不改 `EditProfile.jsx` 进入方式、不改后端/API/DB、不改 weapp 分支；测试与文档按计划补齐。
- **工具 Preflight / 盲区**：本轮只读核对使用 `git show/grep/log/status`、`sed`、`cat`、`rg`、selector、`plan-lint.sh`；未运行 `vitest` / `node` / `npm` / `eslint` / `make` / pre-ready（light 边界）。运行期测试由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 执行。已知盲区：jsdom 的 `window.history.back()` 为异步事件（测试需 `waitFor`/`act` 等待 `popstate` 更新 React Router）；不覆盖真实浏览器视觉/手感（人工预生产验收可选，不阻塞本单代码证据）；不覆盖 #3876 状态机变更。
- **fixture → 状态 → 期望值推演**：
  - R1：初始 `window.history.replaceState(null, '', '/profile')` → `BrowserRouter` 初始化 `idx=0`；点击进入 `/profile/edit` → `idx=1`；点击 `edit-face-verify-cta` → `/face-verify` `idx=2`；点击 mock 提交 → 800ms 后 replace `/profile/edit`（`idx` 仍 2）；`history.back()` → `idx=1` 路径 `/profile/edit`（≠ `/face-verify`）；再 `history.back()` → `idx=0` 路径 `/profile`。
  - R2 有上级：初始 `/profile/edit` `idx=0` → 点击进入/`history.pushState` 到 `/face-verify` `idx=1` → 点击 `h5-page-back` → `navigate(-1)` → `idx=0` 路径 `/profile/edit`；直达：初始 `/face-verify` `idx=0` → 点击 `h5-page-back` → fallback replace → `idx=0` 路径 `/profile/edit`；上传/逃生：`/face-verify` → replace 目标路径，`idx` 不增，后续 `history.back()` 不为 `/face-verify`。
  - R3：weapp `getCurrentPages().length=2` → `Taro.navigateBack()`；`length=1` → `Taro.reLaunch('/pages-weapp/profile/index')`；`Taro.navigateTo` 参数 `/pages-weapp/profile/edit/index?section=id-photo`；`Taro.switchTab` 参数 `/pages-weapp/profile/index`。
- **重命令限制**：R1–R3 为定向 vitest（单文件/指定 `-t`），R4 为 Node 22 ESLint + fresh `build:h5` + fresh `build:weapp` + 定向既有 smoke；均不运行全量 `npm run smoke` / `go test ./...`，由批次 gate 独立承担。

## Decision Lock

| # | 决策 | 责任人 | 依据 / 锁定条件 |
|---|---|---|---|
| D1 | **H5 提交成功路径**：`navigate('/profile/edit', { replace: true })`，不采用 `history.back()`：仍保留现有的 800ms toast 后自动回编辑资料页语义，且 replace 从历史栈彻底删除 `/face-verify` 条目（可满足「不在历史中留下可再次进入 `/face-verify` 的栈条目」） | Architect / Owner 期望 | Issue 期望「提交成功后应替换当前页或回到上一层」；replace 同时满足 `back` 不再回到 `/face-verify` 与直接打开也能到 `/profile/edit` |
| D2 | **H5 返回判定**：使用 `window.history.state?.idx > 0` 判定应用内上级，而非 `window.history.length > 1`；无上级时 `navigate('/profile/edit', { replace: true })` | Architect | React Router 6.30.3 `BrowserRouter` 维护 `idx`（Input Truth 4）；`history.length` 包含其他站点/会话，直达场景会误判（Bug Reflection Matrix 第 7 行） |
| D3 | **H5 其它出口**：`goUploadId` → `/profile/edit?section=id-photo` replace；`goToProfile` → `/profile` replace；`EditProfile.goFaceVerify` 保持 push（正常进入核身页，不阻断返回） | Architect | Issue 明确列出 `goUploadId`/`goToProfile` 同类污染风险；期望「从 `/profile/edit` 进入 `/face-verify` 正常」 |
| D4 | **weapp 零变更**：`goBack`/`goUploadId`/`goToProfile` 的 `env.isMiniProgram` 分支逐字保留；weapp `finishSubmit` 仍走 `goBack()`（`navigateBack`/`reLaunch`） | Architect | Issue 期望「weapp 现有 `navigateBack`/`reLaunch` 语义不回归」；#3006/#3573/#2238 既有契约 |
| D5 | **范围边界**：不改 `EditProfile.jsx` 进入方式、不改后端/API/DB、不改 #3876 状态机、不新增共享导航工具文件（H5 逻辑内聚在 `FaceVerify.jsx` 的 3 处分支） | Architect | 最小修复面 + 避免与 #3876 冲突；不增加未要求的抽象（Rule of Three） |
| D6 | **文档同步**：`docs/spec/ui/ui.md` + `docs/cases/id-photos.md` 追加 #3879 H5 历史栈语义；不改变既有 weapp 规则 | Architect | 核心文档一致性扫描结论：不冲突，需补 H5 口径；R5 静态断言保证同步 |
| D7 | **未知标签登记**：selector 报 `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`；二者为流程/工作量标签，不是 checks 模块；未选模块按上方 `SKIP:CHECK_NOT_SELECTED` 最小步骤覆盖，不静默忽略 | Architect | checks index 规则（#346）；`WARN:CHECK_CAP` 列明 dropped 模块 |
| D8 | **权威语义**：本计划为 `target_semantics`（Issue 期望的 H5 返回/replace 语义 + 既有 weapp 契约保留）；未涉及历史基线/规格混用 | Architect | 无 triage/规格演进；`docs/spec/ui/ui.md` 的 H5 语义为现有页面的补充描述 |

## Out of Scope

- 不修改 `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` 的进入方式（H5 push `/face-verify` 正常，保持现状）；不改 `IdPhotoUploader`/证件上传逻辑。
- 不修改后端/API/DB/模型/迁移；不触及 #3876「实名认证流程重整」的状态机、审核会话与 PC 审核对话框；若 #3876 后续触碰 `FaceVerify.jsx`，以本单 H5 history 语义为准合并。
- 不重构 `platform.browser.navigation.safeBack` 或其他页面的返回逻辑（另立 Issue，不在本单扩大范围）；不新增全局 history 工具库/路由封装。
- 不改 weapp 页面栈/导航 API/页面配置；不改变 `H5PageHeader` 组件样式/标题文案；不新增页面或路由。
- 不处理 #3836（证件照重传后跳过人脸核身）的实名状态机；不验证真实预生产浏览器点击（部署后人工/冒烟可选）。

## Replay Availability

- 本单证据全部为仓库内可读的确定性 fixture：jsdom Vitest 测试（`BrowserRouter` + 真实 `window.history` / Taro spy）、ESLint/fresh 构建产物探针与文档静态审计；不依赖 session / `.rpt` / `.dat` / aiaudit 或现场数据库。目标节点可从 Git 读取 `docs/evidence/3879/` 产物并执行 `bash scripts/verify-3879.sh all` 重放。

### Workload

- Size: M
- Basis: 1 个业务源文件（FaceVerify.jsx）3 处 H5 导航分支 + 1 个新 page-smoke 测试（R1–R3 tokens）+ 1 个证据 runner（5 行合同/R1–R5 产物）+ 2 份文档同步 + plan/evidence/gate 元数据；无后端/API/DB/migration，无新增路由或共享组件；重命令为定向 vitest、ESLint、fresh H5/weapp build + 定向既有 smoke。
- Confidence: high（根因在 Issue 已由 Owner 核对，React Router `idx` 机制已只读确认，既有 FaceVerify/EditProfile 测试夹具可复用，#3876 冲突面仅限 FaceVerify 未来改动）。

### Files（变更文件清单）

实现：

- `frontend-mobile/src/pages/FaceVerify.jsx`

测试/证据脚本：

- `frontend-mobile/scripts/page-smoke/face-verify-history-3879.test.jsx`
- `scripts/verify-3879.sh`

既有回归夹具（仅运行/引用，不修改）：

- `frontend-mobile/scripts/page-smoke/face-verify-exit-click-3573.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-resume-3491.test.jsx`
- `frontend-mobile/scripts/page-smoke/face-verify-ux-3486.test.jsx`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

计划/证据/元数据：

- `docs/evidence/3879/plan.md`
- `docs/evidence/3879/R1-h5-history-submit.txt`
- `docs/evidence/3879/R2-h5-history-back.txt`
- `docs/evidence/3879/R3-weapp-regression.txt`
- `docs/evidence/3879/R4-build-lint.txt`
- `docs/evidence/3879/R5-docs-sync.txt`
- `docs/evidence/3879/evidence.json`
- `docs/evidence/3879/pre-ready-3879.json`


*Model: DeepSeek V4.1 Flash 1214*

