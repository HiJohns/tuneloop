## Accepted Plan (Rev 1)

Issue: #3574 — [Bug][H5] AppDialog/DialogHost 弹窗展示约 1.5s 后自动消失（fallback 超时未在宿主接管时清除）
Checks-Index: v1

Tags: bug, code:js, frontend-ux

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/components/AppDialog.jsx,frontend-mobile/src/utils/dialogHostQueue.mjs,frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx,scripts/verify-3574.sh,docs/evidence/3574/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签，非任务特征（登记于 Decision Lock D-5）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；渲染、构建与 ESLint 证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单；本单为移动端 H5 自绘对话框 fallback timer 缺陷修复，不改变产品口径、字段、路由、权限或文案，无与核心文档冲突，**不需要 `## Core Update`**。

## 现状核对（只读，baseline `origin/develop` @ `d44a8e698`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `showDialog()` 无条件为每个入队项设置 fallback timer（`timeoutMs` 缺省 `1500`）；到点仅检查 `queue.indexOf(item) < 0`，否则 `queue.splice` + 调 `onTimeout`（无则 `undefined`）+ `item.resolve` + `notify()`，不判断宿主是否已接管/展示 | `frontend-mobile/src/components/AppDialog.jsx:45-61` |
| 2 | `DialogHost` 的 `sync()` 在 `notify` 时把 `queue[0]` 设为 `current` 展示，但**没有清除/停用 `item.timer`，也没有把该 item 标记为已消费**；`close()` 才会 `clearTimeout`；non-toast（alert/confirm/editable）除 fallback timer 外没有任何自动关闭定时器 | `frontend-mobile/src/components/AppDialog.jsx:64-107` |
| 3 | H5 `platform/browser.js` 的 `dialog.alert` / `dialog.confirm` 在 `isDialogHostMounted()` 为 true 时调用 `showDialog({ type, title, message })`，**不传 `timeoutMs`、也不传 `onTimeout`** → 1500ms 后 fallback 把 item 从队列移除并 resolve `undefined`，宿主 `current` 变 `null`，弹窗消失、效果等同自动取消 | `frontend-mobile/src/platform/browser.js:151-163`；Issue 实测 dialog 963ms 出现、2344ms 消失（约 1.4s） |
| 4 | weapp `platform/index.weapp.js` 在 `preferAppDialog()` 时给 `showDialog` 传 `onTimeout: () => nativeShowDialog(options)`；H5 无 `onTimeout`。因此 fallback 语义本身需保留给「真正无宿主可接管」路径（weapp 原生降级/页面卸载） | `frontend-mobile/src/platform/index.weapp.js:161-218` |
| 5 | `dialogHostQueue.mjs` 已定义纯函数 `DIALOG_HOST_TIMEOUT_MS = 1500` 与 `shouldFallbackOnTimeout({ consumed })`，但 `AppDialog.jsx` **完全没有 import/使用**它们；纯 helper 与实现漂移 | `frontend-mobile/src/utils/dialogHostQueue.mjs:1-14`；`git grep -n "shouldFallbackOnTimeout\|DIALOG_HOST_TIMEOUT_MS" -- frontend-mobile/src` 仅命中该 util 与测试 |
| 6 | 队列中后续项的 fallback timer 从 **入队时** 起算：若第一项被宿主正常展示并等待用户操作超过 1500ms，第二项的 timer 会在排队期间触发（未消费）并把它从队列移除/resolve（即使宿主可用）。修复必须同时覆盖「排队等待期不被 fallback 误杀」 | `frontend-mobile/src/components/AppDialog.jsx:45-61`；当前 `showDialog` 对 `queue.length > 1` 无任何 timer 暂停逻辑 |
| 7 | 既有测试仅在 1500ms 内快速点击，或在无宿主场景使用显式 `timeoutMs: 10`，没有断言「宿主已展示的 confirm/alert 超过 3s 仍在」「排队第二项不在第一项展示期间超时」「宿主卸载后 fallback 恢复」 | `frontend-mobile/scripts/page-smoke/app-dialog-2415.test.jsx:25-155`（render 后立即 click，无 >1500ms advance）；`frontend-mobile/scripts/page-smoke/dialog-host-2437.test.jsx:19-32`（仅 `timeoutMs: 10` 无宿主）；toast 用 `duration: 30` 真实等待 80ms |
| 8 | page-smoke 使用 vitest + jsdom + `@testing-library/react` 真实 `render(`，`@tarojs/components` alias 到 `src/taro-shim.js`；可用 `vi.useFakeTimers()` + `act(() => vi.advanceTimersByTime(...))` 对 DialogHost 展示态与 promise 结果做确定性断言 | `frontend-mobile/vitest.config.js:1-27`；`frontend-mobile/scripts/page-smoke/taro-stub.js`；`frontend-mobile/scripts/page-smoke/app-dialog-2415.test.jsx:1-24` |
| 9 | 本单不涉及后端/API/DB；`browser.js` 调用路径与端点保持不变 | `frontend-mobile/src/platform/browser.js:151-174`（`showDialog` 本地订阅式 API，无 HTTP 请求） |

## 变更设计（实现前锁定）

### D1 fallback timer 唯一判定：`consumed` + 宿主可用性（复用既有纯 helper）

- `frontend-mobile/src/utils/dialogHostQueue.mjs`：
  - `shouldFallbackOnTimeout({ consumed = false, hostAvailable = false } = {})` 返回 `!consumed && !hostAvailable`（默认 `hostAvailable=false`，保持既有调用 `shouldFallbackOnTimeout({ consumed: false }) === true` 语义不变）。
  - 明确语义：**只有「未被宿主消费」且「当前没有可用宿主可接管」时才允许 fallback**；宿主已接管（`consumed=true`）或宿主可用但正忙（排队等待）都不得 fallback。
- `frontend-mobile/src/components/AppDialog.jsx`：
  - `showDialog` 的默认超时改用 `DIALOG_HOST_TIMEOUT_MS`（不再硬编码 1500）；入队 item 增加 `consumed: false`、`owner: null`、`timeoutMs` 记录（用 `Number.isFinite(options.timeoutMs) ? options.timeoutMs : DIALOG_HOST_TIMEOUT_MS`）。
  - 抽出 `armFallbackTimer(item)`（内部使用 `setTimeout`，回调逻辑见下），`showDialog` 入队后调用它。
  - timer 回调（**唯一 fallback 判定点**）：
    1. `item.timer = null`；若 `queue.indexOf(item) < 0` → 直接返回（已被消费/移除）。
    2. 若 `item.consumed === true` → 直接返回（宿主已接管，不 resolve、不 notify、不调用 `onTimeout`）。
    3. 若 `!shouldFallbackOnTimeout({ consumed: item.consumed, hostAvailable: isDialogHostMounted() })` → 说明宿主当前可用但该项仍在排队（前面有正在展示的对话框）→ **重新 arm 同一个 fallback timer 后再返回**，不得把排队项从队列移除或 resolve。
    4. 否则：`queue.splice(idx, 1)` → 调用 `onTimeout(item)`（若为函数）→ `Promise.resolve(fallback).then(item.resolve)` → `notify()`。
  - `claimDialogItem(item, owner)`：当宿主接管 `queue[0]` 时调用；清 `item.timer`（`clearTimeout` 并置 `null`）、设 `item.consumed = true`、`item.owner = owner`。
  - `releaseDialogItem(item, owner)`：仅当 `item.owner === owner` 且 item 仍在 `queue` 中时执行；清 `item.owner = null`、`item.consumed = false`，并重新 arm fallback timer（同一 `timeoutMs` 语义），保证宿主卸载/失去顶层后仍能走 fallback，不会让 promise 永久悬挂。
  - `__resetDialogQueueForTest` 行为保持清除队列与所有 timer；`isDialogHostMounted` 语义保持不变。

### D2 `DialogHost` 宿主接管即消费，卸载/失焦即归还

- `frontend-mobile/src/components/AppDialog.jsx` 的 `DialogHost`：
  - 用 `useRef` 为本宿主实例创建唯一 owner token（每次 mount 一个对象引用，避免多页面宿主/重挂载互相误 release）。
  - `sync()`：维持既有 `pickHostRoute` 顶层归属判定；当计算出的 `next`（`queue[0]`）非空时，在 `setCurrent(next)` 前调用 `claimDialogItem(next, ownerRef.current)`；若本宿主此前持有的 item 已不再是 `next`（例如顶层路由切换给其他宿主），调用 `releaseDialogItem(prevOwned, ownerRef.current)`。
  - 组件 unmount cleanup：先 `releaseDialogItem(ownedRef.current, ownerRef.current)`（若仍归本宿主且还在队列），再移除 listener；不允许卸载时遗留 `consumed=true` 的悬挂 item 或未清理 timer。
  - `close(result)`：保留 `queue.shift()` + `clearTimeout` + `item.resolve(result)` + `notify()`；用户点击后正常 resolve `false`/`true`/`undefined`/字符串，行为与旧版一致。
  - 宿主展示中（`current` 为 alert/confirm/editable）**不得**因 1500ms 或任意超时自动关闭；仅用户点击按钮或宿主卸载归还后由 fallback 处理。

### D3 真 toast 的 `duration` 自动消失保持不变；weapp 原生降级仍可用

- toast 由宿主自己的 `useEffect` 按 `current.duration || 2000` 定时关闭并 resolve `undefined`（既有逻辑保留）；宿主接管会清掉 1500ms fallback，因此 `duration > 1500` 时 toast 不会再被 fallback 提前杀掉，`duration < 1500` 时实际消失时间仍为 `duration`。
- 无宿主（`listeners.size === 0` 或顶层路由无宿主）时，`isDialogHostMounted()` 为 false → timer 到点按既有 fallback 逻辑执行：`onTimeout` 存在则 resolve 其返回值（weapp `nativeShowDialog`），否则 resolve `undefined`。
- 不修改 `browser.js` / `index.weapp.js` / `PageShell.jsx` / `App-H5.jsx` 的调用与挂载语义；`onTimeout` 仅在真正无宿主可接管或宿主卸载时触发。

### D4 测试与证据（真实 render/fireEvent + fake timers，红绿可证）

- 新增 `frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `screen` / `act`；每用例 `vi.useFakeTimers()` + `__resetDialogQueueForTest()` + `cleanup()`）：
  - **R1（confirm 持久 + 按钮 resolve）**：`render(<DialogHost />)`，`showDialog({ type: 'confirm', title, message, onTimeout: spy })`；advance 1800ms 后弹窗仍在（`screen.getByText`）；advance 至 3000ms 后仍在且 promise 未 settle、`onTimeout` spy 调用次数为 0；点击「取消」→ resolves `false`；再次打开 confirm advance 3000ms 后点击「确定」→ resolves `true`。输出 tokens：`D3574_CONFIRM_VISIBLE_1800=1`、`D3574_CONFIRM_VISIBLE_3000=1`、`D3574_CONFIRM_UNRESOLVED_3000=1`、`D3574_CONFIRM_ON_TIMEOUT_NOT_CALLED=1`、`D3574_CONFIRM_CANCEL_FALSE=1`、`D3574_CONFIRM_OK_TRUE=1`、`D3574_CONFIRM_PREMATURE_DISMISS=0`。
  - **R2（alert 持久 + 队列第二项不误杀 + toast duration）**：alert advance 3000ms 仍在、点击确定 resolves `undefined`；连续 `showDialog` 两个 confirm，advance 3000ms 后第一项仍在、第二项文案未显示且第二个 promise 未 settle（排队项未被 fallback 移除）；点击第一项取消后第二项出现，advance 3000ms 仍在，点击确定 resolve `true`；toast `duration: 250`，advance 100ms 仍可见、advance 至 260ms 后消失且 resolve `undefined`。输出 tokens：`D3574_ALERT_VISIBLE_3000=1`、`D3574_ALERT_OK_UNDEFINED=1`、`D3574_QUEUE_FIRST_VISIBLE_3000=1`、`D3574_QUEUE_SECOND_HIDDEN=1`、`D3574_QUEUE_SECOND_UNRESOLVED=1`、`D3574_QUEUE_SECOND_VISIBLE_3000=1`、`D3574_QUEUE_SECOND_OK_TRUE=1`、`D3574_TOAST_VISIBLE_HALF=1`、`D3574_TOAST_AUTO_DISMISS=1`。
  - **R3（无宿主 fallback 与宿主卸载归还）**：不渲染宿主，`showDialog({ type: 'alert', message, onTimeout: () => 'native' })`：advance 1499ms 未 resolve，advance 1ms（默认 1500ms）resolve `'native'`；显式 `timeoutMs: 20` 同样按 20ms fallback；`render(<DialogHost />)` 后 `showDialog({ type: 'confirm', message, timeoutMs: 20, onTimeout: () => 'native' })` 先确认弹窗已展示，再 `unmount()`，advance 30ms 后 resolve `'native'`（宿主卸载 release 后 fallback 恢复，不悬挂）。输出 tokens：`D3574_NO_HOST_NOT_BEFORE_1500=1`、`D3574_NO_HOST_DEFAULT_FALLBACK=1`、`D3574_NO_HOST_ON_TIMEOUT_RESULT=1`、`D3574_EXPLICIT_TIMEOUT_FALLBACK=1`、`D3574_UNMOUNT_VISIBLE_BEFORE=1`、`D3574_UNMOUNT_RELEASE_FALLBACK=1`。
- 新增 `scripts/verify-3574.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3574`；末行 `verify_lib_finish 3574`；支持 `r1..r4`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3574/R*.txt`）：
  - `r1`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/app-dialog-persist-3574.test.jsx -t "R1 "`，收集 R1 tokens 并断言 R1 contract 期望值；`r2` / `r3` 同理按 `-t "R2 "` / `-t "R3 "`。
  - `r4`：Node 22 运行变更源文件 ESLint（`src/components/AppDialog.jsx`、`src/utils/dialogHostQueue.mjs`，断言 exit 0 且 `no-undef=0`）+ 定向 vitest 回归（新测试整文件 + 既有 `app-dialog-2415.test.jsx`、`dialog-host-2437.test.jsx`、`dialog-fallback-2431.test.jsx`、`payment-repair-success-3405.test.jsx`）+ 源码静态接线断言（`AppDialog.jsx` 导入并使用 `DIALOG_HOST_TIMEOUT_MS` 与 `shouldFallbackOnTimeout`、存在宿主 claim/clearTimeout 逻辑）+ fresh `build:h5` + fresh `build:weapp` + weapp wxml 原生 HTML 探针；输出 R4 tokens。
- 证据产物固定：`docs/evidence/3574/R1-confirm-persist.txt`、`docs/evidence/3574/R2-alert-queue-toast.txt`、`docs/evidence/3574/R3-fallback-no-host-unmount.txt`、`docs/evidence/3574/R4-regression-build.txt`；`docs/evidence/3574/evidence.json` 与 `docs/evidence/3574/pre-ready-3574.json` 由 `/work` 生成。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5（及 weapp 自绘开启时）所有 `dialog.confirm`/`dialog.alert` 展示约 1.5s 后自动消失，效果等同自动取消（resolve `undefined`） | 点击「提交订单」等触发 `dialog.confirm/alert`，宿主 `DialogHost` 已挂载并展示弹窗，用户未点击 | `showDialog()` 无条件 1500ms fallback timer，`DialogHost.sync()` 接管 `queue[0]` 时未清除 timer / 未标记 `consumed` | 既有 app-dialog 测试 render 后立即点击，未推进 >1500ms 时间；无「展示 3s 仍在」断言 | H5 `browser.js` alert/confirm/可编辑 showDialog；weapp `index.weapp.js` 自绘路径；任意页面 `dialog.showDialog` 调用 | 共享组件层 `AppDialog.jsx`（+ 纯 helper `dialogHostQueue.mjs`） | R1：修复前 advance 1800ms 弹窗消失/`D3574_CONFIRM_VISIBLE_1800=0`；修复后 `=1` 且 `UNRESOLVED_3000=1` | 复用 `DIALOG_HOST_TIMEOUT_MS`/`shouldFallbackOnTimeout` 唯一判定 + R1 持久断言 |
| 排队中的第二个弹窗在第一项展示期间被自己的 1500ms timer 静默移除并 resolve `undefined` | 连续两次 `showDialog`（如错误提示后再次确认），第一项保持展示 >1500ms | 入队即启动 fallback timer，未区分「排队等待」与「无宿主可接管」 | 无队列 + 3s 时间推进测试；既有 queue 测试点击很快 | 连续 `dialog.confirm`/`alert` 队列、toast 排队 | timer 回调改用 `shouldFallbackOnTimeout({ consumed, hostAvailable: isDialogHostMounted() })`，宿主可用但忙时 re-arm 不消费 | R2：修复前第二项 1500ms 后 promise settle / 从队列消失；修复后 `QUEUE_SECOND_UNRESOLVED=1` 且后续展示持久 | `showDialog` 单点 timer 判定 + R2 队列 3s 断言 |
| 真 toast 的 `duration` 被 1500ms fallback 抢先关闭（`duration > 1500` 时提前消失） | `showDialog({ type: 'toast', duration: 2000 })` 或 `dialog.toast` | 与弹窗共用 fallback timer 且未在宿主接管时清除 | 既有 toast 测试 duration=30ms，小于 1500 无法暴露 | 所有 toast 调用（`browser.js` default 2000） | 宿主 claim 清除 fallback，toast 由宿主 effect 按 duration 关闭 | R2：`TOAST_VISIBLE_HALF=1`（duration 一半仍在）且 `TOAST_AUTO_DISMISS=1`（duration 后消失） | toast 保留宿主 duration timer + R2 断言 |
| 无宿主时 weapp 原生弹窗降级/超时回退损坏 | 页面级宿主未挂载或顶层路由无宿主，`showDialog` 带 `onTimeout` | 若一刀切移除 timer 或永远不 fallback | dialog-host-2437 只测显式 `timeoutMs: 10` 且 `shouldFallbackOnTimeout({consumed:false})` 纯函数 | weapp `index.weapp.js` 的 `onTimeout: nativeShowDialog`；H5 无宿主 `undefined` | timer 仍保留，仅 `consumed`/`hostAvailable=false` 时执行 fallback | R3：1499ms 未 resolve、1500ms resolve `native`；显式 timeout 一致 | 复用纯 helper 默认参数保持旧语义 + R3 边界时间断言 |
| 宿主在弹窗展示中卸载/路由切换导致 promise 永久悬挂或 fallback 失效 | 展示 confirm 时用户返回/页面卸载，`DialogHost` unmount | 若 claim 后清 timer 且不归还，item 悬挂；若直接 release 不重 arm timer 也不回退 | 无 unmount 场景测试 | PageShell 页面级宿主卸载、路由切换多宿主 | `useEffect` cleanup 中 `releaseDialogItem`（owner 校验）→ 复位 `consumed=false` 并重新 arm timer | R3：unmount 前弹窗可见、unmount 后 30ms 内 resolve `native` | owner token 防误释放 + R3 unmount 断言 |
| 多宿主/重复挂载时旧宿主误 release 新宿主已消费的项 | 两个 `DialogHost` 同时挂载或路由切换顺序不定 | release 未校验 item 归属（owner） | 既有测试单宿主顺序简单 | 多页面栈 weapp PageShell；H5 App-H5 单宿主 | `claimDialogItem`/`releaseDialogItem` 以 per-mount owner token 校验归属，只在 owner 相同且仍在队列时 release | R3/R4 源码接线断言 + 既有 dialog-host-2437 路由归属回归 | ownerRef 唯一 token + 仅 release 自有项 |
| 修复引入 H5/weapp 构建失败或既有弹窗回归 | 修改共享 `AppDialog.jsx`（两端共用） | 定时器/ref 改动可能破坏 React 生命周期或构建 | 只跑新测试会漏既有 dialog 测试与构建 | 所有 H5/weapp 弹窗调用、weapp 页面壳 | 共享组件层修复 + R4 既有 dialog 回归 + 双端构建 | R4：ESLint exit 0 / `no-undef=0`、定向 vitest exit 0、`build:h5`/`build:weapp` exit 0、wxml 探针 0 | R4 固定回归集合 + 双构建 + 静态接线断言 |
| 预生产复验时仍看到旧行为 | 部署侧未重新构建/上传 H5 1.0.x 包 | 本地修复未进入预生产构建产物 | 本地 jsdom/构建测试不覆盖线上 bundle 版本 | 预生产 H5/weapp 发布链 | 本地修复 + 既有发布流程；线上复验属部署/验收侧 | R4 产出 fresh 构建；预生产复验按验收流程执行（不在本单本地证据内） | 计划声明部署侧复验归属，不与代码证据混淆 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 宿主接管后 confirm 弹窗不自动消失且点击按钮正确 resolve（真实 `render(`/`fireEvent`） | `frontend-mobile/src/components/AppDialog.jsx`、`frontend-mobile/src/utils/dialogHostQueue.mjs`、`frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx` | `bash scripts/verify-3574.sh r1`（vitest jsdom，真实 `render(` + `fireEvent` + fake timers） | `DialogHost` 已挂载展示 confirm：advance 1800ms/3000ms 后仍可见、promise 未 settle、`onTimeout` 未调用；点击取消 → `false`，再次展示点击确定 → `true` | H5 / 共享 DialogHost | 展示超过 3s 仍在；取消/确定分别 resolve `false`/`true`；`onTimeout` 计数 0；旧 1.5s 消失行为不再发生 | `bash scripts/verify-3574.sh r1` → `docs/evidence/3574/R1-confirm-persist.txt` |
| R2 alert 持久 + 队列第二项排队期间不被 fallback 误杀 + toast duration 自动消失（真实 `render(`/`fireEvent`） | `frontend-mobile/src/components/AppDialog.jsx`、`frontend-mobile/src/utils/dialogHostQueue.mjs`、`frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx` | `bash scripts/verify-3574.sh r2`（vitest jsdom，真实 `render(` + `fireEvent` + fake timers） | 单 alert advance 3000ms；两 confirm 连续入队 advance 3000ms；点击第一项取消后第二项出现再 advance 3000ms；toast `duration: 250` advance 100ms/260ms | H5 / 共享 DialogHost | alert 3s 仍在并 resolve `undefined`；第二项等待期未 resolve 未显示、轮到时展示且 3s 仍在、确定 resolve `true`；toast 半程仍可见、duration 后自动消失 resolve `undefined` | `bash scripts/verify-3574.sh r2` → `docs/evidence/3574/R2-alert-queue-toast.txt` |
| R3 无宿主 1500ms fallback 保留 + 宿主卸载归还 fallback（真实 `render(` + unmount） | `frontend-mobile/src/components/AppDialog.jsx`、`frontend-mobile/src/utils/dialogHostQueue.mjs`、`frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx` | `bash scripts/verify-3574.sh r3`（vitest jsdom，真实 `render(` + `unmount` + fake timers） | 无宿主 `showDialog` 带 `onTimeout`：advance 1499ms / 1500ms；显式 `timeoutMs: 20`；宿主展示后 unmount 再 advance 30ms | H5 / weapp 共享 fallback 语义 | 1499ms 未 resolve、1500ms resolve `'native'`；显式 20ms 生效；unmount 前可见、unmount 后 resolve `'native'` 不悬挂 | `bash scripts/verify-3574.sh r3` → `docs/evidence/3574/R3-fallback-no-host-unmount.txt` |
| R4 既有 dialog 回归 + ESLint + 源码接线 + fresh H5/weapp 构建与 wxml 探针 | `frontend-mobile/src/components/AppDialog.jsx`、`frontend-mobile/src/utils/dialogHostQueue.mjs`、`frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx`、`scripts/verify-3574.sh` | `bash scripts/verify-3574.sh r4`（Node 22：静态接线断言 + 变更源文件 ESLint + 定向 vitest `render`/`fireEvent` 回归 + `build:h5` + `build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；移动端依赖可用；新测试 + 4 个既有 dialog 测试文件 | H5/weapp 构建与既有弹窗回归 | 源码使用 `DIALOG_HOST_TIMEOUT_MS`/`shouldFallbackOnTimeout` 且宿主 claim 清 timer；ESLint exit 0 且 `no-undef=0`；5 个 vitest 文件 exit 0；双端构建 exit 0；weapp wxml 原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3574.sh r4` → `docs/evidence/3574/R4-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + fake timers 渲染 DialogHost 并断言 confirm 持久与 resolve 值 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + fake timers 覆盖 alert、队列与 toast duration |
| R3 | render | vitest jsdom 真实 `render(` + `unmount` + fake timers 覆盖无宿主 fallback 与卸载归还 |
| R4 | render+command | 定向 vitest（真实 `render`/`fireEvent` 回归）+ 源码接线静态断言 + ESLint + H5/weapp 构建与 wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 空队列 + `render(<DialogHost />)`；`showDialog({ type: 'confirm', title: '提示', message: '确认继续？', onTimeout: spy })`；fake timers 从 0 起 advance 1800ms 与 3000ms；点击「取消」；再次 `showDialog` advance 3000ms 后点击「确定」 | `bash scripts/verify-3574.sh r1`（vitest `app-dialog-persist-3574.test.jsx` `-t "R1 "`，真实 `render`/`fireEvent`） | `docs/evidence/3574/R1-confirm-persist.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_CONFIRM_VISIBLE_1800=1` `D3574_CONFIRM_VISIBLE_3000=1` `D3574_CONFIRM_UNRESOLVED_3000=1` `D3574_CONFIRM_ON_TIMEOUT_NOT_CALLED=1` `D3574_CONFIRM_CANCEL_FALSE=1` `D3574_CONFIRM_OK_TRUE=1` `D3574_CONFIRM_PREMATURE_DISMISS=0` | advance 1800/3000ms 后弹窗从 DOM 消失或 promise 已 resolve → `D3574_CONFIRM_VISIBLE_1800=0`/`VISIBLE_3000=0`/`UNRESOLVED_3000=0`/`PREMATURE_DISMISS=1`；`onTimeout` 被调用 → `ON_TIMEOUT_NOT_CALLED=0`；取消/确定结果反了 → `CANCEL_FALSE=0`/`OK_TRUE=0` |
| R2 | `render(<DialogHost />)`；单 alert `showDialog({ type:'alert', title:'提示', message:'操作完成' })` advance 3000ms 后点击确定；两个 confirm 入队 `第一条`/`第二条` 不点击 advance 3000ms；点击第一项取消后 advance 3000ms 点击第二项确定；toast `showDialog({ type:'toast', message:'已保存', duration:250 })` advance 100ms/160ms | `bash scripts/verify-3574.sh r2`（vitest `-t "R2 "`，真实 `render`/`fireEvent`） | `docs/evidence/3574/R2-alert-queue-toast.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_ALERT_VISIBLE_3000=1` `D3574_ALERT_OK_UNDEFINED=1` `D3574_QUEUE_FIRST_VISIBLE_3000=1` `D3574_QUEUE_SECOND_HIDDEN=1` `D3574_QUEUE_SECOND_UNRESOLVED=1` `D3574_QUEUE_SECOND_VISIBLE_3000=1` `D3574_QUEUE_SECOND_OK_TRUE=1` `D3574_TOAST_VISIBLE_HALF=1` `D3574_TOAST_AUTO_DISMISS=1` | alert 3s 后消失 → `ALERT_VISIBLE_3000=0`；队列第二项 3000ms 内被 fallback 移除/提前 resolve → `QUEUE_SECOND_HIDDEN=0`/`QUEUE_SECOND_UNRESOLVED=0`；轮到的第二项 3s 消失 → `QUEUE_SECOND_VISIBLE_3000=0`；toast 半程消失或 duration 后仍在 → `TOAST_VISIBLE_HALF=0`/`TOAST_AUTO_DISMISS=0` |
| R3 | 不 render 宿主：`showDialog({ type:'alert', message:'无宿主', onTimeout: () => 'native' })` advance 1499ms/1ms；`showDialog({ type:'confirm', message:'显式超时', timeoutMs:20, onTimeout: () => 'native' })` advance 20ms；`const { unmount } = render(<DialogHost />)` + `showDialog({ type:'confirm', message:'卸载回收', timeoutMs:20, onTimeout: () => 'native' })` 确认可见后 `unmount()` advance 30ms | `bash scripts/verify-3574.sh r3`（vitest `-t "R3 "`，真实 `render`/`unmount`） | `docs/evidence/3574/R3-fallback-no-host-unmount.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_NO_HOST_NOT_BEFORE_1500=1` `D3574_NO_HOST_DEFAULT_FALLBACK=1` `D3574_NO_HOST_ON_TIMEOUT_RESULT=1` `D3574_EXPLICIT_TIMEOUT_FALLBACK=1` `D3574_UNMOUNT_VISIBLE_BEFORE=1` `D3574_UNMOUNT_RELEASE_FALLBACK=1` | 无宿主在 1499ms 前就 resolve → `NO_HOST_NOT_BEFORE_1500=0`；1500ms 未 fallback → `NO_HOST_DEFAULT_FALLBACK=0` 或 `NO_HOST_ON_TIMEOUT_RESULT=0`；显式 timeout 失效 → `EXPLICIT_TIMEOUT_FALLBACK=0`；宿主卸载后 promise 悬挂 → `UNMOUNT_RELEASE_FALLBACK=0`（或 30ms 内未 resolve） |
| R4 | fix commit 后干净工作树、Node 22、`frontend-mobile` 依赖；变更源文件 ESLint；定向 vitest 集合（新 `app-dialog-persist-3574.test.jsx` + `app-dialog-2415.test.jsx` + `dialog-host-2437.test.jsx` + `dialog-fallback-2431.test.jsx` + `payment-repair-success-3405.test.jsx`）；fresh `build:h5`/`build:weapp`；weapp wxml 原生 HTML 探针；源码静态接线检查 | `bash scripts/verify-3574.sh r4`（静态接线 + ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3574/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_SRC_USES_FALLBACK_HELPER=1` `D3574_SRC_CLAIMS_HOST_OWNERSHIP=1` `D3574_ESLINT_EXIT=0` `D3574_ESLINT_UNDEF=0` `D3574_VITEST_EXIT=0` `D3574_H5_BUILD_EXIT=0` `D3574_WEAPP_BUILD_EXIT=0` `D3574_WEAPP_RAW_HTML_COUNT=0` | 源码未用 helper/未在 claim 清 timer → 对应 `SRC_*` 0；ESLint 失败/`no-undef>0` → 对应 token 非 0；任一 vitest 失败 → `D3574_VITEST_EXIT` 非 0；H5/weapp 构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；weapp wxml 含原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 `npm run smoke`/全量 go suite → P20 `E_LOCAL_FULL_SUITE` |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3574.sh r1` | `docs/evidence/3574/R1-confirm-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_CONFIRM_VISIBLE_1800=1` `D3574_CONFIRM_VISIBLE_3000=1` `D3574_CONFIRM_UNRESOLVED_3000=1` `D3574_CONFIRM_ON_TIMEOUT_NOT_CALLED=1` `D3574_CONFIRM_CANCEL_FALSE=1` `D3574_CONFIRM_OK_TRUE=1` `D3574_CONFIRM_PREMATURE_DISMISS=0` | 7 个 token 取上述值 | advance 1800/3000ms 后弹窗消失或 promise 提前 resolve → `D3574_CONFIRM_VISIBLE_1800=0`/`VISIBLE_3000=0`/`UNRESOLVED_3000=0`/`PREMATURE_DISMISS=1`；`onTimeout` 被调用 → `ON_TIMEOUT_NOT_CALLED=0`；取消/确定结果错误 → `CANCEL_FALSE=0`/`OK_TRUE=0` | dev |
| R2 | `bash scripts/verify-3574.sh r2` | `docs/evidence/3574/R2-alert-queue-toast.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_ALERT_VISIBLE_3000=1` `D3574_ALERT_OK_UNDEFINED=1` `D3574_QUEUE_FIRST_VISIBLE_3000=1` `D3574_QUEUE_SECOND_HIDDEN=1` `D3574_QUEUE_SECOND_UNRESOLVED=1` `D3574_QUEUE_SECOND_VISIBLE_3000=1` `D3574_QUEUE_SECOND_OK_TRUE=1` `D3574_TOAST_VISIBLE_HALF=1` `D3574_TOAST_AUTO_DISMISS=1` | 9 个 token 取上述值 | alert 3s 后消失 → `ALERT_VISIBLE_3000=0`；队列第二项 3000ms 内被 fallback 移除/提前 resolve → `QUEUE_SECOND_HIDDEN=0`/`QUEUE_SECOND_UNRESOLVED=0`；轮到第二项 3s 消失 → `QUEUE_SECOND_VISIBLE_3000=0`；toast 半程消失或 duration 后仍在 → `TOAST_VISIBLE_HALF=0`/`TOAST_AUTO_DISMISS=0` | dev |
| R3 | `bash scripts/verify-3574.sh r3` | `docs/evidence/3574/R3-fallback-no-host-unmount.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_NO_HOST_NOT_BEFORE_1500=1` `D3574_NO_HOST_DEFAULT_FALLBACK=1` `D3574_NO_HOST_ON_TIMEOUT_RESULT=1` `D3574_EXPLICIT_TIMEOUT_FALLBACK=1` `D3574_UNMOUNT_VISIBLE_BEFORE=1` `D3574_UNMOUNT_RELEASE_FALLBACK=1` | 6 个 token 取上述值 | 无宿主 1499ms 前 resolve → `NO_HOST_NOT_BEFORE_1500=0`；1500ms 未 fallback → `NO_HOST_DEFAULT_FALLBACK=0`/`NO_HOST_ON_TIMEOUT_RESULT=0`；显式 timeout 失效 → `EXPLICIT_TIMEOUT_FALLBACK=0`；卸载后悬挂 → `UNMOUNT_RELEASE_FALLBACK=0` | dev |
| R4 | `bash scripts/verify-3574.sh r4` | `docs/evidence/3574/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`D3574_SRC_USES_FALLBACK_HELPER=1` `D3574_SRC_CLAIMS_HOST_OWNERSHIP=1` `D3574_ESLINT_EXIT=0` `D3574_ESLINT_UNDEF=0` `D3574_VITEST_EXIT=0` `D3574_H5_BUILD_EXIT=0` `D3574_WEAPP_BUILD_EXIT=0` `D3574_WEAPP_RAW_HTML_COUNT=0` | 8 个 token 取上述值 | 未用 helper/未在 claim 清 timer → `SRC_*` 0；ESLint 失败/`no-undef>0` → 对应 token 非 0；vitest 失败 → `D3574_VITEST_EXIT` 非 0；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT` 非 0；wxml 含原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 smoke/go suite → P20 `E_LOCAL_FULL_SUITE` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3574/R1-confirm-persist.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3574/R2-alert-queue-toast.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3574/R3-fallback-no-host-unmount.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3574/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3574/pre-ready-3574.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `d44a8e698`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| 缺陷现象与根因 | Issue #3574 正文（H5 1.0.133 实测 963ms 出现、2344ms 消失；`AppDialog.jsx` 无条件 1500ms fallback + `DialogHost.sync()` 未清 timer）；Issue 建议修复与回归要求 | `gh issue view 3574`；逐项比对现状表 1-9 |
| 弹窗实现权威 | `frontend-mobile/src/components/AppDialog.jsx`、`frontend-mobile/src/utils/dialogHostQueue.mjs`、`frontend-mobile/src/components/DialogHost.jsx`、`frontend-mobile/src/components/PageShell.jsx`、`frontend-mobile/src/App-H5.jsx` | 逐行读取；确认唯一队列/宿主实现与挂载点，无第二份 DialogHost 逻辑 |
| 平台调用契约 | `frontend-mobile/src/platform/browser.js:151-174`（H5 alert/confirm/toast 调 `showDialog`）、`frontend-mobile/src/platform/index.weapp.js:161-218`（weapp `preferAppDialog` + `onTimeout` 原生降级） | 逐行核对；确认本单只改共享 `AppDialog.jsx` + 纯 helper，不改平台调用签名/端点 |
| 测试与运行环境 | `frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/{setup,taro-stub,app-dialog-2415.test.jsx,dialog-host-2437.test.jsx,dialog-fallback-2431.test.jsx,payment-repair-success-3405.test.jsx}` | 确认 jsdom + `@testing-library/react` + Taro shim；fake timers 可用于时间推进；既有回归集合可定向运行 |
| 构建与 lint 入口 | `frontend-mobile/package.json` scripts（`lint` / `build:h5` / `build:weapp` / `smoke`）、`frontend-mobile/eslint.config.mjs` | 确认 R4 使用 Node 22 + `npx eslint <changed>` + `npm run build:h5` / `build:weapp`；不跑全量 `npm run smoke` |
| 核心文档 | `AGENTS.md` 核心文档清单、`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` | 检索无 DialogHost/AppDialog/1500ms 口径描述；本单不改变 UI 规格/产品用例，无 Core Update、无新增 H5↔weapp 差异 |
| 端点 | 本单不新增/修改 API 调用与端点；`browser.js` 的 dialog 为本地订阅式 API | `git grep` 确认无新增 `METHOD /api/...`；`api-endpoint-check.sh --check` 对本计划 `UNKNOWN=0` |

**差异核对与损坏输入拒绝**

- 弹窗持久语义：宿主已展示的 alert/confirm/editable **不得**因任何 fallback timer 自动关闭或 resolve；仅用户点击或宿主明确 release 后走 fallback。
- 排队语义：`queue` 中非首项在宿主可用期间不得被 fallback 移除/resolve；只有 `shouldFallbackOnTimeout({ consumed, hostAvailable })` 为 true 才执行 fallback。
- 无宿主/卸载语义：`listeners` 为空或顶层路由无宿主（`isDialogHostMounted() === false`）且非 consumed 时，1500ms 默认 fallback 仍触发 `onTimeout`（无则 `undefined`）；宿主从展示态卸载后必须先 release（复位 consumed/重 arm timer），不得悬挂 promise、不得重复 resolve（Promise 只 settle 一次）。
- toast 语义：宿主展示的 toast 由宿主 `duration` 定时关闭（缺省 2000ms）并 resolve `undefined`；不得被 1500ms fallback 抢先移除；`duration` 内不得提前消失。
- timer/owner 约束：禁止在 `claimDialogItem` 之外修改 `consumed`；release 只允许 owner 匹配且 item 仍在队列时生效；禁止吞掉测试/promise 异常。
- 证据命令任一失败、token 缺失或取值不符、provenance 缺失/自检失败 → `RESULT: FAIL`；缺少 Node 22/依赖/构建环境 → exit 2 基础设施错误，不得当 PASS。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 npm/node/vitest/build/make/pre-ready、未创建 worktree；R1–R4 证据全部由 `/work` 在 heavy 结点生成。
- `scripts/verify-3574.sh` 的 r1-r3 只跑新增测试文件对应 `-t "R1 "` / `"R2 "` / `"R3 "` 片段，不跑全量 `npm run smoke`；r4 为变更源文件 ESLint + 5 个定向 vitest 文件 + 源码静态接线 + fresh `build:h5` / `build:weapp` + wxml 探针（重命令经 `heavy-run.sh --scope host` 单条持锁）。
- fake timers 盲区：jsdom 不模拟真实浏览器合成计时/微信原生渲染；R1-R3 用 `vi.useFakeTimers()` 验证 React 状态/定时器逻辑与 promise 结果，真实 H5 预生产复验（#3038 路径）与 weapp 原生弹窗由验收/发布流程承担；R4 通过双端 fresh 构建与 wxml 探针兜底打包/控件形态回归。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新增/修改用户可见文案，复用既有 title/message/按钮文案）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（本地 Promise/定时器修复，无外部 API 调用；timer 回调不吞异常，owner release 失败不掩盖）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R1-R3 真实 `render(`/`fireEvent` 覆盖宿主展示、点击与队列；无新增原生 HTML 控件，R4 wxml 探针验证）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（不改页面/表单/路由，仅恢复既有弹窗的等待交互）；`SKIP:CHECK_NOT_SELECTED reachability`（DialogHost 挂载点 `App-H5.jsx` / `PageShell.jsx` 既有不变，R1-R3 render 直接验证生产入口组件）；`SKIP:CHECK_NOT_SELECTED db-migration-check`/`migration-audit`（无模型/DDL/迁移）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/label/locale/export）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 fallback 唯一判定 | Architect | 复用 `dialogHostQueue.mjs` 的 `shouldFallbackOnTimeout({ consumed, hostAvailable })` 作为唯一判定：只有 `!consumed && !hostAvailable` 才执行 fallback；`showDialog` 默认超时用 `DIALOG_HOST_TIMEOUT_MS`（1500ms） | 若实现另写一份 timer 判定/硬编码 1500 → 回 Architect 修订并补 helper 测试；禁止在 `DialogHost` 与 `showDialog` 各写一套判定 |
| D-2 宿主接管语义 | Architect | `DialogHost.sync()` 在展示 `queue[0]` 前 `claimDialogItem`（clearTimeout + `consumed=true` + owner token）；alert/confirm/editable 展示期间不设任何自动关闭；用户点击 `close` 行为保持旧版 resolve 值 | 若要求 alert 自动关闭或改变 resolve 语义 → 需 Owner 决策并回 Architect 更新 R1/R2 期望；当前锁定为仅用户操作关闭 |
| D-3 排队项与 toast 语义 | Architect | 宿主可用但当前在展示前一项时，排队项的 timer 不得消费该项，只 re-arm 等待；toast 由宿主按 `duration` 自动关闭并 resolve `undefined` | 若评审要求排队项也按入队时间 1500ms 超时 → 回 Architect 明确需求（与本单「宿主可用不得 fallback」冲突），不得静默改测试期望 |
| D-4 宿主卸载/路由失焦归还 | Architect | unmount cleanup 对仍归本宿主的 item 执行 `releaseDialogItem`（复位 consumed=false + 重 arm timer + 清 owner）；owner 不匹配则 no-op；卸载后无宿主接管时按默认 timeout 走 `onTimeout` | 若实现选择卸载直接 resolve `undefined` 而不走 `onTimeout` → 与 weapp 原生降级不符，需回 Architect 修订 R3 断言 |
| D-5 selector 未知标签与模块上限 | Architect | `status:todo`/`size:S` 为流程/规模标签，非任务特征；已选 5 个模块（baseline 3 + `frontend-diag` + `api-path-check`），`WARN:CHECK_CAP` 丢弃项按内联最小步骤登记 | 不阻塞；若后续标签变化按 selector 重选并登记 |
| D-6 Gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 vitest/ESLint/前端构建/静态断言，不跑全量 `npm run smoke` 或全量 go suite | 若看板关闭 → 重新确认看板后再 accept |
| D-7 语义权威 | Architect | **target_semantics**：修复后宿主接管的 alert/confirm 展示超过 3s 仍在、仅用户操作 resolve；无宿主/卸载后 1500ms fallback 仍生效；**historical_baseline**：修复前 1.5s 自动消失/队列项被误杀仅作现状与负例 | 任一行混用口径时以 target_semantics 为准；旧行为只允许出现在现状核对/负例 |
| D-8 预生产复验归属 | Architect + 验收流程 | 本地证据止于 R1–R4（jsdom render + 构建 + lint）；预生产 H5 1.0.x 重新发布与 #3038 路径真机复验属部署/验收侧，不计为未完成代码项 | 若验收要求本单提供预生产截图/回执 → 由 Owner/ops 侧在验收阶段交付，不阻塞本地 PASS 的代码与测试证据 |
| D-9 Evidence Contract 粒度 | Architect | 4 条合同行一一对应 R1–R4；证据仅写 `docs/evidence/3574/R*.txt`，不写 `tmp/`；runner 必须 source `scripts/verify-lib.sh` 并以 `verify_lib_finish 3574` 收尾 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |

## Out of Scope

- 不改后端任何文件/路由/权限/数据库/迁移；不新增或修改 API 端点。
- 不修改 `frontend-mobile/src/platform/browser.js` / `index.weapp.js` 的调用签名/降级策略；不改 `DialogHost.jsx` / `PageShell.jsx` / `App-H5.jsx` / `app.tsx` 的挂载结构。
- 不改弹窗视觉样式、文案、按钮顺序、可编辑输入/滚动行为；不改 `pickHostRoute` 顶层归属语义与 `isDialogHostMounted` 挂载判定。
- 不修改核心文档（`README.md`、`AGENTS.md`、`docs/spec/**` 等）：本单无产品口径/字段/文案/路由变化，不触发 Core Update；不改 `docs/cases/h5-weapp-differences.md`（H5/weapp 共享同一 `.jsx` 与同一修复，不引入新的可接受差异）。
- 不升级/降级 `@tarojs/*` 依赖、不修改 `package.json`/`package-lock.json`/`node_modules`、不引入新依赖。
- 不跑全量 `npm run smoke` / 全量 `go test ./...` / `make release` / 不部署预生产/生产、不上传 weapp、不做真机验收（预生产复验按 D-8 归验收侧）。
- 不修改 `docs/evidence/` 以外其它历史证据目录；不触碰工作树中既有未跟踪/他人未提交文件。

## 依赖

无

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 vitest/ESLint/前端构建/静态断言；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: S
- Basis: 1 个共享组件实现文件（`AppDialog.jsx`）+ 1 个纯 helper（`dialogHostQueue.mjs`）+ 1 个新 page-smoke 测试（R1-R3 render 断言）+ 1 个 verify runner + 4 条合同行；无后端/无迁移/无新端点/无新依赖
- Confidence: high

### Files（变更文件清单）

实现（移动端）：

- `frontend-mobile/src/components/AppDialog.jsx`
- `frontend-mobile/src/utils/dialogHostQueue.mjs`

测试：

- `frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx`

脚本与证据：

- `scripts/verify-3574.sh`
- `docs/evidence/3574/plan.md`
- `docs/evidence/3574/R1-confirm-persist.txt`
- `docs/evidence/3574/R2-alert-queue-toast.txt`
- `docs/evidence/3574/R3-fallback-no-host-unmount.txt`
- `docs/evidence/3574/R4-regression-build.txt`
- `docs/evidence/3574/evidence.json`
- `docs/evidence/3574/pre-ready-3574.json`

## Replay Availability

- 全部证据仓库内可复跑：R1-R3 为 `frontend-mobile/scripts/page-smoke/app-dialog-persist-3574.test.jsx` 的 vitest jsdom 真实 `render(`/`fireEvent`/`unmount` + fake timers 断言（无网络/真实账号/后端依赖）；R4 为 Node 22 定向 vitest + 变更源文件 ESLint + 源码静态接线断言 + fresh `build:h5` / `build:weapp` + wxml 原生 HTML 探针。不引用 session/`.rpt`/`.dat`，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`）。

*Model: DeepSeek V4.1 Flash 1214*

