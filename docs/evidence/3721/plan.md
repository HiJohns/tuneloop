## Accepted Plan (Rev 1)

Issue: #3721 — [Bug][H5][维修服务] 切换窗口/标签页后未提交的加价表单被清空（#3697 useDidShow 整页重载）
Checks-Index: v1

Tags: bug, code:js, ui, doc

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx,scripts/verify-3721.sh,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/evidence/3721/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S` 为流程/规模标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,evidence-provenance.md,multi-node-collaboration.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。
> **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`，未运行 `npm`、`vitest`、`eslint`、`go`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **frontend-diag 应用**：本单不是 Console 运行时错误（无 `ReferenceError`/`TypeError`/白屏），根因已由源码定位为「#3697 在 `useDidShow` 回调里先 `setLoading(true)`，H5 `visibilitychange` 触发时整页渲染 `加载中...` 分支，卸载整棵详情/表单子树，子组件本地 state（如 `RepairServiceAdjustForm`）被清空」；不新增 `console.log`/`alert` 诊断代码，直接按根因修复。
> **api-path-check 应用**：本单不新增/不修改 API 调用路径或请求工具；复用既有 `apiFetch` + `env.apiBaseUrl` 访问既有 `GET /api/user/repair-services/:id`（`scripts/api-endpoint-check.sh --check` 实测 `OK=1 UNKNOWN=0 TOTAL=1`），无 `/api/api` 双前缀或缺失前缀风险。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.25（L3650 的 #3697 条目明确写「刷新期间显示加载态避免旧操作区可点击」，与本单期望「再次显示静默刷新、不置整页 loading、不卸载/清空表单」直接冲突）、`docs/cases/repair-service.md` RS-03（L114 #3697 条目未写静默刷新与表单保留）、`docs/cases/h5-weapp-differences.md` A5（生命周期刷新机制差异已登记：H5 `visibilitychange`/`pageshow`，weapp `useDidShow`，要求「何时刷新」语义等价；本单两端共用 platform `useDidShow`，不新增差异条目）、`docs/spec/api/api.md`（不改 API 契约）、`docs/spec/features.md`（无相关条目）、`docs/spec/permissions.md`（无角色变更）、`docs/topics/iam/iam.md`（symlink，不改）、`README.md`（无相关描述）。任务 body 未含 `## Core Update` / `## 核心修改`，但本单必须翻转 ui.md 的旧「刷新期间显示加载态」口径并补齐 repair-service.md 表单保留/禁用陈旧动作契约 → 按 **`[Core Update Required]`** 处理：先修订文档，再改代码（见 `## Core Update`）。

## 0. 现状与根因（只读核对，baseline `origin/develop` @ `31db6c676`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | #3697 在详情页用 platform `useDidShow` 替换挂载 effect，但回调先 `setLoading(true)` 再 `loadDetail()` | `frontend-mobile/src/pages/RepairServiceDetail.jsx:224-227` | 首次挂载 `loading` 初始即 `true`；再次显示时再次置 `true`，进入 `if (loading) return 加载中...`（L470-478） |
| F2 | H5 `useDidShow` 监听 `pageshow(persisted)` 与 `document.visibilitychange` 可见；切窗口/标签页回来即触发回调 | `frontend-mobile/src/platform/browser.js:6-25` | 用户切窗回来重跑回调；weapp 为 `Taro.useDidShow`（`frontend-mobile/src/platform/index.weapp.js:14`），返回页面栈同样触发 |
| F3 | `loading` 分支提前 return 只渲染「加载中...」，整棵详情/表单子树被卸载；`RepairServiceAdjustForm` / `RepairServiceQuoteForm` 本地 state 随卸载丢失；其他页面内表单（拒绝备注、评价草稿、寄出信息等）在重新挂载/刷新窗口内也不可靠保留 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:470-478,1020-1060,1131-1157`；`frontend-mobile/src/components/RepairServiceAdjustForm.jsx:31-36`；`frontend-mobile/src/components/RepairServiceQuoteForm.jsx:24-26` | 加价表单被清空是直接后果；拒绝报价弹层/评价/寄出字段同属该页未提交输入，不能被整页 loading 卸载 |
| F4 | 详情页动作按钮在 `pending_payment + quote_status=pending` 渲染「接受报价并支付 / 拒绝报价」，仅在 `disabled={busy}` 控制；#3697 的旧按钮风险靠整页 loading 遮挡 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:700-740,1131-1157` | 去掉整页 loading 后，必须在后台刷新期间显式禁用陈旧报价动作并阻止其点击，才能保持 #3697 目标 |
| F5 | `loadDetail` 每次调用结尾统一 `setLoading(false)`，并被初次加载与多个动作成功回调复用 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:125-140` | 需要区分「初次加载/动作后刷新」（维护 `loading`）与「页面再次显示静默刷新」（维护 `refreshing`，不碰 `loading`、不清空 detail/表单） |
| F6 | #3697 新增的 H5/weapp 刷新测试只断言再次显示后 GET 次数、拒绝报价消失、去支付可见；未触发「表单已填写且刷新在途」场景，未断言无「加载中...」整页态 | `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`；`frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx` | 回归盲区：整页加载清空表单在 #3697 自身测试中不可见；本单补 H5/weapp 双端真实 render 表单保留与刷新在途断言 |
| F7 | 现有 11 个维修服务 page-smoke 测试（含 #3661 初次挂载 GET=1、#3622/#3662/#3681 加价表单、#3657/#3673/#3677/#3680/#3689）均未 mock `visibilitychange`/`Taro.__fireDidShow` 后表单保留 | `frontend-mobile/scripts/page-smoke/repair-service-*.test.jsx` | 保持既有测试全部通过（不修改既有断言），新增 2 个 3721 回归文件 |
| F8 | 文档旧口径写「#3697 刷新期间显示加载态避免旧操作区可点击」；cases 未规定再次显示时保留未提交表单与禁用陈旧动作 | `docs/spec/ui/ui.md:3650`（origin/develop）；`docs/cases/repair-service.md:114` | Core Update：改为静默刷新 + 表单保留 + 刷新期间禁用陈旧报价动作；保留 #3697 关键词以不破坏 #3697 文档静态回归 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 维修师在 H5 维修服务详情打开「发起加价」填写未提交，切窗口/标签页再切回后表单被自动清空，且先出现整页「加载中...」 | `RepairServiceDetail.jsx`：`useDidShow` 区分首次显示与再次显示；首次仍 `loadDetail()`（`loading` 初始 true，仅 1 次 GET）；再次显示调用 `loadDetail({ silent: true })`，只置 `refreshing=true`，不置 `loading=true`，不进入整页 loading 分支、不卸载子树；成功后仅 `setDetail` 覆盖数据并 `setRefreshing=false`，加价表单本地 state 与页面内所有未提交输入保持不动 |
| 2. 同页面其他未提交表单状态（报价表单、拒绝报价备注、评价草稿等）也存在被清空风险 | 同一根因一次性消除：再次显示永不卸载详情/表单子树；H5 新测试覆盖加价表单（子组件 state）、维修师报价表单（子组件 state）、拒绝报价弹层备注（父 state + 弹层可见）、评价草稿（父 state），均断言刷新在途与刷新完成后输入值保留、无「加载中...」 |
| 3. 保持 #3697 目标：接受报价后返回详情，旧「拒绝报价」按钮不得显示/可点击（刷新完成前可禁用相关动作或先刷新再更新数据，不清空正在编辑的表单） | 新增 `refreshing` 状态：刷新在途时报价卡按钮（「接受报价并支付」「拒绝报价」「去支付」）与拒绝弹层「确认拒绝报价」禁用（`busy or refreshing`）；`acceptQuote` / `submitDecline` / 打开拒绝弹层入口在 `refreshing` 时直接返回，防止程序化触发；刷新返回 `quote_status=accepted` 后旧「拒绝报价」消失并显示「去支付」；不修改后端/报价卡渲染条件 |
| 4. 回归：H5 切窗保留表单；接受报价返回详情刷新正常；weapp 页面 onShow 行为不回归 | H5 新测试覆盖 `visibilitychange(visible)` 与 `pageshow(persisted=true)` 后表单保留 + 接受报价后状态切换；weapp 新测试覆盖 `Taro.__fireDidShow()` 后表单保留 + 接受报价后状态切换（请求走 `Taro.request` stub）；R3 跑现有 11 个维修服务定向 render 回归（含 #3697 双端刷新、#3661 初次挂载 GET=1） |
| 5. 文档与实现口径一致（ui.md 旧文写刷新期间显示加载态） | Core Update 先改 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`：记录再次显示静默刷新、不置整页 loading、不卸载/保留未提交输入、刷新期间禁用陈旧报价动作；保留 #3697 词条；不改 `docs/cases/h5-weapp-differences.md`（A5 已覆盖两端机制差异，本单语义等价） |

## Core Update（`[Core Update Required]`，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.25（#3697 条目，origin/develop L3650） | 写「刷新期间显示加载态避免旧操作区可点击」，未区分初次挂载与再次显示 | 将该条改为 `#3697/#3721 维修服务详情再次显示刷新`：首次挂载仍显示加载态且仅 1 次 GET；再次显示为后台静默刷新，不置整页 loading、不卸载页面/表单、保留未提交输入（加价/报价/拒绝备注/评价草稿）；刷新期间禁用陈旧报价操作（接受报价并支付 / 拒绝报价 / 确认拒绝报价），刷新返回后按最新状态渲染（接受报价后显示 `去支付`，不再显示 `拒绝报价`）；直接拒绝流程不变。保留 `#3697`、`useDidShow`、`再次显示`、`去支付`、`拒绝报价` 原词，移除旧短语「刷新期间显示加载态避免旧操作区可点击」 | 核心 UI 文档必须与 #3721 回归修复后的刷新语义一致，并明确禁止再次显示整页重载 |
| `docs/cases/repair-service.md` RS-03（L114） | 只写「详情页再次显示刷新（#3697）」重新拉取与去支付/拒绝报价切换 | 改为 `详情页再次显示刷新（#3697/#3721）`：再次显示为后台静默刷新，不显示整页加载态、不卸载页面表单、保留未提交输入（加价表单/报价表单/拒绝报价备注/评价草稿）；刷新期间禁用陈旧报价操作（「拒绝报价」等）；`quote_status=accepted` 且待支付显示「去支付」不再显示「拒绝报价」；初次挂载仅拉取一次；直接拒绝流程保持正常 | 用例文档同步记录表单保留与陈旧动作禁用口径，避免旧行为再次被当作实现依据 |

> `docs/cases/h5-weapp-differences.md` 核对后不改：A5「生命周期刷新（H5 visibility/pageshow vs weapp useDidShow，刷新时机须语义等价）」已覆盖机制差异；本单两端共用同一 platform `useDidShow` 与静默刷新语义，用户可见结果等价。`docs/spec/api/api.md` 无 API 契约变化不改；`docs/spec/features.md` 无相关条目不改；`docs/spec/permissions.md` 无角色变更不改；`docs/topics/iam/iam.md` 为外部 symlink 不改；`README.md` 无相关描述不改。

## 1. 实现设计（实现前锁定）

### 1.1 详情页静默刷新（`frontend-mobile/src/pages/RepairServiceDetail.jsx`，H5 + weapp）

- 导入 `useRef`（与现有 `useState, useEffect` 同一行）：`import { useState, useEffect, useRef } from 'react'`。
- 状态与 ref：
  - 保留 `const [loading, setLoading] = useState(true)`（仅初次挂载整页加载态）。
  - 新增 `const [refreshing, setRefreshing] = useState(false)`（页面再次显示后台刷新在途标记，不触发整页加载分支）。
  - 新增 `const initialShowDoneRef = useRef(false)`（区分 `useDidShow` 首次显示与后续再次显示）。
- `loadDetail` 增加可选参数（向后兼容所有现有无参调用）：
  ```js
  const loadDetail = async ({ silent = false } = {}) => {
    if (!orderId) {
      setLoading(false)
      dialog.alert('维修单参数缺失，请返回重新进入')
      return
    }
    if (silent) setRefreshing(true)
    try {
      const res = await apiFetch(`${baseUrl}/user/repair-services/${orderId}`)
      const result = await res.json()
      if (result.code === 20000) setDetail(result.data || {})
      else dialog.alert(resolveErrorMessage(result))
    } catch (e) {
      dialog.alert(resolveErrorMessage(e))
    }
    if (silent) setRefreshing(false)
    else setLoading(false)
  }
  ```
  说明：silent 路径绝不 `setLoading(true)`、绝不 `setDetail(null)`，失败/成功都只收尾 `refreshing`；非 silent 路径保持原有 `loading=false` 收尾语义（现有动作成功后的 `loadDetail()` 调用行为不变）。错误提示沿用既有 `dialog.alert` 行为。
- `useDidShow` 替换为：
  ```js
  // #3721：再次显示采用后台静默刷新，不置整页 loading、不卸载表单；
  // 初次挂载仍显示加载态且仅 1 次 GET（保持 #3697/#3661）。
  useDidShow(() => {
    if (!initialShowDoneRef.current) {
      initialShowDoneRef.current = true
      loadDetail()
      return
    }
    loadDetail({ silent: true })
  })
  ```
- 刷新在途禁用陈旧报价动作（保持 #3697 目标）：
  - 报价卡 `pending_payment` 的「去支付」「接受报价并支付」「拒绝报价」按钮的 `disabled` 从 `busy` 改为 `busy || refreshing`（保持原样式/文案/条件不变）。
  - 拒绝弹层「确认拒绝报价」按钮 `disabled` 改为 `declining || !declineReason || refreshing`；`opacity` 同步考虑 `refreshing`（仅在刷新在途时降不透明度，不改静态样式）；「取消」按钮可保持仅 `declining` 禁用（用户可关闭弹层且不丢输入）。
  - `acceptQuote`、`submitDecline` 函数开头加 `if (refreshing) return`；「拒绝报价」按钮 `onClick` 改为 `() => { if (busy || refreshing) return; setDeclineReason(''); setDeclineNote(''); setShowDecline(true) }`（防程序化/事件触发绕过 disabled）。
  - 不改其他表单输入控件、不改渲染条件、不改样式布局、不新增原生 HTML 标签、不引入 weapp 样式禁区类。
- 保留既有 `useEffect`（`retFeeYuan` 初始化仅在 `retFeeYuan === ''` 时执行，已有编辑值不被覆盖；orderId 同步逻辑不变）。

### 1.2 测试：H5 真实平台层（新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx`）

- vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `waitFor` / `screen` / `act`；**不 mock `../../src/platform`**，走真实 `src/platform/index.js → browser.js` 的 `useDidShow`（mount + `visibilitychange(visible)` + `pageshow(persisted)`）；stub `global.fetch` 支持「首次 GET 立即返回 + 后续 GET 可挂起（deferred）」；`dialog.alert` mock resolved；`afterEach` cleanup + unstub + restore mocks；`setToken` 写 `token`/`token_expiry`（顾客用 `customerToken()`，员工用 `makeToken()`）。
- 公共夹具：`REPAIR_ID='repair-3721-h5'`；`buildDetail(repair)` 结构同 #3697；`ok(data)` JSON 响应；`fireVisibilityChange()`（确保 `document.visibilityState === 'visible'` 后 `act` 内 dispatch `visibilitychange`）与 `firePageShowPersisted()`（`Object.defineProperty(ev,'persisted',{value:true})` 后 dispatch `pageshow`）；deferred 包装 `const d = {}; p = new Promise(r => d.resolve = r)`。
- 用例 1（加价表单保留 + 无整页 loading + 静默刷新，主回归）：
  - 员工 token；详情 `repair_code='R3721H'`、`status='repairing'`、`quote_status='pending'`、`quote_repair_cents=20000`、`quote_material_cents=0`、`quote_logistics_cents=5000`；渲染后等待「发起加价」可见，断言 GET=1（`H5_MOUNT_GET_ONCE=1`），点击展开表单；填写「可选增项」、textarea `请说明加价理由/费用依据` 值 `更换琴桥`、input `全量，如 250` 值 `250`、input `全量，如 30` 值 `30`。
  - 将下一次 GET 设为 deferred，触发 `visibilitychange`；等待 `state.gets === 2` 且请求在途（未 resolve）：断言 `screen.queryByText('加载中...') === null`、三个字段/textarea 仍在且值保持（`H5_ADJUST_FORM_PRESERVED=1`、`H5_RESHOW_NO_LOADING=1`）；`act` 内 resolve 返回同状态 `repairing` 且 `description='钢琴维修-已刷新'` 的详情，等待新描述可见；断言表单值仍保持、无「加载中...」、GET 计数精确为 2（`H5_ADJUST_SILENT_REFRESH=1`、`H5_RESHOW_GET_COUNT=2`）。
  - 负例（旧实现可证伪）：若再次显示置 `loading=true`，在途期间「加载中...」可见且加价表单被卸载，`H5_ADJUST_FORM_PRESERVED`/`H5_RESHOW_NO_LOADING`/`H5_ADJUST_SILENT_REFRESH` 为 0。
- 用例 2（陈旧「拒绝报价」在途禁用 + 刷新后已接受切换）：
  - 顾客 token；详情 `status='pending_payment'`、`quote_status='pending'`；渲染后等待「拒绝报价」可见且 GET=1。
  - 下一次 GET deferred，触发 `visibilitychange`，等待 `gets === 2` 且在途：断言无「加载中...」，`screen.getByText('拒绝报价').disabled === true`，点击「拒绝报价」不弹出「请选择拒绝原因」且未产生任何 POST（`H5_STALE_REJECT_DISABLED=1`）。
  - 夹具改为 `quote_status='accepted'`，resolve；等待「拒绝报价」消失且「去支付」可见（`H5_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`）。
- 用例 3（拒绝报价弹层备注保留）：
  - 顾客 token；`pending_payment + quote_status=pending`；点「拒绝报价」→ 点「太贵了」→ 在 placeholder `补充说明（可选）` 输入 `太贵了-备注`；下一次 GET deferred，触发 `visibilitychange`；在途断言无「加载中...」、textarea 值仍是 `太贵了-备注`；resolve 同状态详情后断言值仍保持（`H5_DECLINE_NOTE_PRESERVED=1`）。
- 用例 4（维修师报价表单保留）：
  - 员工 token；详情 `status='pending_quote'`、`technician_id='tech-1'`；渲染后等待「维修师报价」与 placeholder `如 200` 可见；填写 `如 200`=`300`、`如 30`=`40`、`如 50`=`50`；下一次 GET deferred，触发 `pageshow(persisted=true)`；在途断言无「加载中...」且三输入值保持；resolve 同状态详情后值仍保持（`H5_QUOTE_FORM_PRESERVED=1`）。
- 用例 5（评价草稿保留）：
  - 顾客 token；详情 `status='closed'`、`timeline=[{id:'t1',record_type:'settled'}]`、`review=null`；渲染后等待「评价本次维修服务」；在 placeholder `留言（可选）` 输入 `服务很好`；下一次 GET deferred，触发 `visibilitychange`；在途断言无「加载中...」且 textarea 值保持；resolve 同状态详情后值仍保持（`H5_REVIEW_DRAFT_PRESERVED=1`）。
- 测试结束时通过 `process.stdout.write` 输出上述布尔 token（1/0）与 `H5_RESHOW_GET_COUNT=2`；`H5_RESUME_PRESERVE_TEST_EXIT` 由 runner 按 vitest 退出码输出。

### 1.3 测试：weapp 平台层（新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx`）

- 形态同 #3697 weapp 测试：`vi.mock('../../src/platform', async () => { const actual = await import('../../src/platform/index.weapp'); return { ...actual, dialog: { ...actual.dialog, alert: vi.fn().mockResolvedValue(undefined), toast: vi.fn() } } })`；`@tarojs/taro` 由 `vitest.config.js` 别名指向 `scripts/page-smoke/taro-stub.js`，用 `Taro.__fireDidShow()` 触发再次显示；`vi.spyOn(Taro, 'request')` 实现可变夹具并支持第 2 次 GET deferred（保存 `opts.success` 回调，resolve 时调用 `opts.success({ statusCode: 200, data: { code: 20000, data: buildDetail(state.repair), message: 'success' }, header: { 'content-type': 'application/json' } })`）；不依赖 `global.fetch`。
- 公共夹具 `REPAIR_ID='repair-3721-weapp'`、员工 `makeToken()` / 顾客 `customerToken()`、`renderDetail()` `MemoryRouter` 路由 `/repair-service-detail?order_id=...`；`afterEach` cleanup + restore + unstub。
- 用例 1（weapp onShow 加价表单保留）：
  - 员工 token；`status='repairing'` 详情；展开「发起加价」并填写与 H5 用例 1 相同字段；第 2 次 GET deferred，`act` 内 `Taro.__fireDidShow()`；断言 `gets === 2` 且请求在途、无「加载中...」、字段值保持；resolve 返回更新 description 的同状态详情后等待新描述可见、字段值仍保持（`WEAPP_MOUNT_GET_ONCE=1`、`WEAPP_FORM_PRESERVED=1`、`WEAPP_NO_LOADING_ON_RESHOW=1`、`WEAPP_RESHOW_GET_COUNT=2`）。
- 用例 2（weapp onShow 陈旧拒绝报价禁用 + 已接受切换）：
  - 顾客 token；`pending_payment + quote_status=pending`；等待「拒绝报价」可见；第 2 次 `Taro.request` deferred，`Taro.__fireDidShow()`；在途断言无「加载中...」、`screen.getByText('拒绝报价').disabled === true`、点击不弹「请选择拒绝原因」（`WEAPP_STALE_REJECT_DISABLED=1`）；夹具改 `quote_status='accepted'` 并 resolve，等待拒绝报价消失、去支付可见（`WEAPP_STALE_REJECT_GONE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1`）。
- 输出 token；`WEAPP_RESUME_PRESERVE_TEST_EXIT` 由 runner 按 vitest 退出码输出。

### 1.4 文档（Core Update，先文档后代码）

- 按 `## Core Update` 表格更新 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`（保留 #3697 关键词与 #3721 新契约；移除 ui.md 旧短语「刷新期间显示加载态避免旧操作区可点击」）；不改其他文档。

### 1.5 证据 runner（新增 `scripts/verify-3721.sh`）

- 结构复用 `scripts/verify-3697.sh` / `scripts/verify-lib.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3721`；末行 `verify_lib_finish 3721`；`verify_lib_dirty` 排除 `docs/evidence/3721` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令（vitest/eslint/build）经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失/依赖缺失 exit 2 不得 PASS；不运行全量 `npm run smoke`/后端测试。
  - `r1`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx`；从日志提取并 emit：`H5_MOUNT_GET_ONCE`、`H5_ADJUST_FORM_PRESERVED`、`H5_ADJUST_SILENT_REFRESH`、`H5_RESHOW_NO_LOADING`、`H5_STALE_REJECT_DISABLED`、`H5_STALE_REJECT_GONE`、`H5_ACCEPTED_PAY_VISIBLE`、`H5_DECLINE_NOTE_PRESERVED`、`H5_QUOTE_FORM_PRESERVED`、`H5_REVIEW_DRAFT_PRESERVED` 均期望 `1`；`H5_RESHOW_GET_COUNT` 期望 `2`；按 vitest 退出码输出 `H5_RESUME_PRESERVE_TEST_EXIT` 期望 `0`；写 `docs/evidence/3721/R1-h5-resume-preserve-render.txt`。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx`；提取/emit：`WEAPP_MOUNT_GET_ONCE`、`WEAPP_FORM_PRESERVED`、`WEAPP_NO_LOADING_ON_RESHOW`、`WEAPP_STALE_REJECT_DISABLED`、`WEAPP_STALE_REJECT_GONE`、`WEAPP_ACCEPTED_PAY_VISIBLE` 期望 `1`；`WEAPP_RESHOW_GET_COUNT` 期望 `2`；按 vitest 退出码输出 `WEAPP_RESUME_PRESERVE_TEST_EXIT` 期望 `0`；写 `docs/evidence/3721/R2-weapp-resume-preserve-render.txt`。
  - `r3`：Node 22 `cd frontend-mobile && ./node_modules/.bin/eslint --no-ignore -f json -o <tmp-json> src/pages/RepairServiceDetail.jsx`，统计 `no-undef` 数，输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`；定向 vitest `render(` 回归（13 个文件）：新增 3721 H5/weapp 两文件 + 3697 H5/weapp 两文件 + `repair-service-detail-3661.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-return-entry-3689.test.jsx`、`repair-service-complete-photo-3673.test.jsx`、`repair-service-paid-coupon-3677.test.jsx`、`repair-service-timeline-labels-3680.test.jsx`、`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-adjust-baseline-3681.test.jsx`，输出 `MOBILE_REGRESSION_EXIT=0`；`rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`（`MOBILE_H5_BUILD_EXIT=0`）、`npm run build:weapp`（`MOBILE_WEAPP_BUILD_EXIT=0`）；weapp wxml 原生 HTML 探针计数必须 0（`WEAPP_RAW_HTML_COUNT=0`）；文档静态断言：`docs/spec/ui/ui.md` 含 `#3697`、`#3721`、`useDidShow`、`静默刷新`、`不卸载`、`保留未提交输入`、`禁用`、`去支付`、`拒绝报价`、`再次显示` 且不含旧短语 `刷新期间显示加载态避免旧操作区可点击` → `DOC_UI_RESUME_PRESERVE=1`；`docs/cases/repair-service.md` 含 `#3697`、`#3721`、`再次显示`、`重新拉取`、`静默刷新`、`不卸载`、`保留未提交输入`、`禁用`、`拒绝报价`、`去支付` → `DOC_CASE_RESUME_PRESERVE=1`；`DOCS_CHECK_EXIT=0`；写 `docs/evidence/3721/R3-regression-build-docs.txt`。
- `/work` 在 fix commit 后于干净 worktree 运行 `bash scripts/verify-3721.sh all` 刷新 R1–R3，生成 `docs/evidence/3721/plan.md`、`docs/evidence/3721/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3721/pre-ready-3721.json`（`pre-ready-check.sh` 持久 gate 报告）。

## 被翻转的既有断言

- 既有自动化测试断言不翻转、不修改：11 个维修服务既有 page-smoke 测试（含 #3697 H5/weapp 刷新断言「初次 GET=1、刷新后拒绝报价消失、去支付可见」与 #3661 初次挂载 GET=1）保持原样通过；本单不修改任何既有测试文件。
- 文档口径翻转：`docs/spec/ui/ui.md` 旧短语「刷新期间显示加载态避免旧操作区可点击」被移除，改为静默刷新 + 禁用陈旧动作；R3 `DOC_UI_RESUME_PRESERVE=1` 同时断言旧短语不存在与新词条存在（含保留 #3697 原词）。
- 负例红绿：基线旧实现（`useDidShow` 内 `setLoading(true)`）在 H5/weapp 新测试的刷新在途与刷新后均会因整页 loading 卸载表单使 `H5_ADJUST_FORM_PRESERVED`、`H5_RESHOW_NO_LOADING`、`H5_ADJUST_SILENT_REFRESH`、`WEAPP_FORM_PRESERVED`、`WEAPP_NO_LOADING_ON_RESHOW` 为 0，且旧按钮在途未禁用使 `H5_STALE_REJECT_DISABLED`/`WEAPP_STALE_REJECT_DISABLED` 为 0。

## 角色 × 表单保留沙盘（前端可达性）

| 角色 / 详情状态 | 未提交输入 | 操作控件 | 再次显示行为 | 期望 |
|---|---|---|---|---|
| 员工（or 维修师）/ `repairing` | 加价表单：加价类型、加价说明、新工时费、新物料费（`RepairServiceAdjustForm` 本地 state） | 「发起加价」展开/收起、「提交加价申请」（Taro Button/Input/Textarea，跨端可见） | H5 `visibilitychange`/`pageshow` 或 weapp `onShow` 触发 `loadDetail({silent:true})` | 不出现「加载中...」，表单不卸载、输入值保留；刷新完成后数据更新但输入仍保留 |
| 顾客 / `pending_payment + pending` | 拒绝报价弹层：理由单选 + 备注 textarea | 「拒绝报价」「确认拒绝报价」按钮 | 同上静默刷新 | 弹层与备注保留；报价卡「拒绝报价」「接受报价并支付」在途禁用且点击无效；刷新为 accepted 后「拒绝报价」消失、「去支付」可见 |
| 员工 / `pending_quote + technician_id` | 维修师报价表单：修理费/料钱/物流费预估（`RepairServiceQuoteForm` 本地 state） | 输入框 + 「提交报价」 | 同上静默刷新 | 输入值保留、不出现整页 loading |
| 顾客 / `closed + settled` 未评价 | 评价草稿：评分 + 留言 textarea + 照片 | 「提交评价」 | 同上静默刷新 | 留言草稿保留、不出现整页 loading |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 再次显示静默刷新与表单保留（真实 `render(` + `fireEvent` + `screen` + `waitFor`）：加价表单在刷新在途与完成后均保留、无「加载中...」；拒绝报价弹层备注/维修师报价表单/评价草稿保留；刷新在途陈旧「拒绝报价」禁用且点击无效，刷新 accepted 后旧按钮消失、去支付可见；初次挂载仅 1 次 GET | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx`、`scripts/verify-3721.sh` | `bash scripts/verify-3721.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor` + deferred fetch；H5 真实 platform/browser.js `useDidShow`） | 员工 repairing 已填加价表单；顾客 pending_payment 打开拒绝弹层填备注；顾客 pending_payment 刷新在途且夹具切 accepted；员工 pending_quote 已填报价；顾客 closed+settled 已填评价草稿；触发 `visibilitychange` 或 `pageshow(persisted=true)` | mobile H5 共享 `.jsx`（jsdom 真实 DOM 渲染） | 初次 GET=1（`H5_MOUNT_GET_ONCE=1`）；加价表单保留且无整页 loading（`H5_ADJUST_FORM_PRESERVED=1`、`H5_ADJUST_SILENT_REFRESH=1`、`H5_RESHOW_NO_LOADING=1`、`H5_RESHOW_GET_COUNT=2`）；在途拒绝报价禁用且点击无效（`H5_STALE_REJECT_DISABLED=1`），刷新后拒绝报价消失且去支付可见（`H5_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`）；拒绝备注/报价表单/评价草稿保留（`H5_DECLINE_NOTE_PRESERVED=1`、`H5_QUOTE_FORM_PRESERVED=1`、`H5_REVIEW_DRAFT_PRESERVED=1`）；`H5_RESUME_PRESERVE_TEST_EXIT=0` | `bash scripts/verify-3721.sh r1` → `docs/evidence/3721/R1-h5-resume-preserve-render.txt` |
| R2 weapp onShow 静默刷新与表单保留（真实 `render(` + `fireEvent`/`act`/`screen`/`waitFor`）：加价表单在 `Taro.__fireDidShow()` 刷新在途与完成后保留、无「加载中...」；在途陈旧「拒绝报价」禁用，刷新 accepted 后旧按钮消失、去支付可见；初次挂载仅 1 次 GET | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx`、`scripts/verify-3721.sh` | `bash scripts/verify-3721.sh r2`（Node 22 vitest jsdom 真实 `render(`，weapp mock platform/index.weapp + `Taro.__fireDidShow()` + `Taro.request` deferred stub） | 员工 repairing 已填加价表单触发 onShow；顾客 pending_payment 刷新在途且夹具切 accepted 触发 onShow | mobile weapp 共享 `.jsx`（jsdom render shim） | 初次 GET=1（`WEAPP_MOUNT_GET_ONCE=1`）；表单保留、无整页 loading、GET=2（`WEAPP_FORM_PRESERVED=1`、`WEAPP_NO_LOADING_ON_RESHOW=1`、`WEAPP_RESHOW_GET_COUNT=2`）；在途禁用（`WEAPP_STALE_REJECT_DISABLED=1`）；刷新后拒绝报价消失且去支付可见（`WEAPP_STALE_REJECT_GONE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1`）；`WEAPP_RESUME_PRESERVE_TEST_EXIT=0` | `bash scripts/verify-3721.sh r2` → `docs/evidence/3721/R2-weapp-resume-preserve-render.txt` |
| R3 移动端回归与双端构建 + 文档同步：变更源文件 ESLint `no-undef=0`；13 个维修服务定向 vitest `render(` 回归通过（含 #3697 双端刷新与 #3661 挂载 GET=1）；fresh `build:h5`/`build:weapp` 通过；weapp wxml 不含原生 HTML 交互/媒体标签；ui.md/cases 静默刷新与表单保留契约落地且旧加载态短语移除 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx`、`scripts/verify-3721.sh`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3721.sh r3`（Node 22：ESLint JSON 统计 `no-undef` + 13 个定向 vitest `render(` 回归 + fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生标签 grep + 文档 grep 断言） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；文档与代码均更新 | mobile H5 构建产物 + weapp 构建产物 + 文档（DOM render 回归 + 静态契约） | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`DOC_UI_RESUME_PRESERVE=1`、`DOC_CASE_RESUME_PRESERVE=1`、`DOCS_CHECK_EXIT=0`；负例：任一 ESLint/回归/构建非 0、`no-undef>0`、`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签、ui.md 仍含旧加载态短语或两文档缺新契约词即 FAIL | `bash scripts/verify-3721.sh r3` → `docs/evidence/3721/R3-regression-build-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor` 验证 H5 真实 platform/browser.js 下再次显示静默刷新、加价/报价/拒绝备注/评价草稿保留、在途陈旧按钮禁用、accepted 切换 |
| R2 | render | vitest jsdom 真实 `render(` 验证 weapp `platform/index.weapp` + `Taro.__fireDidShow()` 下加价表单保留、无 loading、在途禁用与 accepted 切换 |
| R3 | command+render+static | ESLint 源文件 + 13 个定向 vitest `render(` 回归 + fresh 双端构建 + wxml 探针 + 文档静态契约断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 顾客 `customerToken()` 或员工 `makeToken()`；`REPAIR_ID='repair-3721-h5'`；加价用例 `status='repairing'` 填 可选增项/更换琴桥/250/30；拒绝用例 `status='pending_payment'`、`quote_status='pending'` 随后切 `'accepted'`；拒绝备注填 `太贵了-备注`；报价用例 `status='pending_quote'`、`technician_id='tech-1'` 填 300/40/50；评价用例 `status='closed'`、`timeline=[{id:'t1',record_type:'settled'}]`、`review=null` 填 `服务很好`；第 2 次 GET 由 deferred 挂起后 resolve；事件 `visibilitychange(visible)` / `pageshow(persisted=true)` | H5 真实 `src/platform/browser.js` `useDidShow` + `RepairServiceDetail`（`MemoryRouter /repair-service-detail?order_id=...`）；runner `bash scripts/verify-3721.sh r1` | `docs/evidence/3721/R1-h5-resume-preserve-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`H5_RESUME_PRESERVE_TEST_EXIT=0` `H5_MOUNT_GET_ONCE=1` `H5_ADJUST_FORM_PRESERVED=1` `H5_ADJUST_SILENT_REFRESH=1` `H5_RESHOW_NO_LOADING=1` `H5_STALE_REJECT_DISABLED=1` `H5_STALE_REJECT_GONE=1` `H5_ACCEPTED_PAY_VISIBLE=1` `H5_DECLINE_NOTE_PRESERVED=1` `H5_QUOTE_FORM_PRESERVED=1` `H5_REVIEW_DRAFT_PRESERVED=1` `H5_RESHOW_GET_COUNT=2` | 再次显示仍 `setLoading(true)` → 刷新在途出现「加载中...」且加价表单卸载（`H5_ADJUST_FORM_PRESERVED=0`、`H5_RESHOW_NO_LOADING=0`、`H5_ADJUST_SILENT_REFRESH=0`）；刷新在途未禁用拒绝报价或点击仍弹层（`H5_STALE_REJECT_DISABLED=0`）；刷新后仍显示拒绝报价（`H5_STALE_REJECT_GONE=0`）；去支付不可见（`H5_ACCEPTED_PAY_VISIBLE=0`）；拒绝备注重置/报价表单被卸载/评价草稿清空 → 对应 token 0；初次挂载双请求 → `H5_MOUNT_GET_ONCE=0`；vitest 非 0 → `H5_RESUME_PRESERVE_TEST_EXIT=1` |
| R2 | 员工/顾客 weapp token；`REPAIR_ID='repair-3721-weapp'`；加价用例 `status='repairing'` 填 可选增项/更换琴桥/250/30；拒绝用例 `status='pending_payment'`、`quote_status='pending'` 随后切 `'accepted'`；第 2 次 `Taro.request` deferred 后 resolve；事件 `Taro.__fireDidShow()` | weapp mock `src/platform/index.weapp` + `taro-stub.__fireDidShow()` + `Taro.request` spy；runner `bash scripts/verify-3721.sh r2` | `docs/evidence/3721/R2-weapp-resume-preserve-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_RESUME_PRESERVE_TEST_EXIT=0` `WEAPP_MOUNT_GET_ONCE=1` `WEAPP_FORM_PRESERVED=1` `WEAPP_NO_LOADING_ON_RESHOW=1` `WEAPP_RESHOW_GET_COUNT=2` `WEAPP_STALE_REJECT_DISABLED=1` `WEAPP_STALE_REJECT_GONE=1` `WEAPP_ACCEPTED_PAY_VISIBLE=1` | weapp onShow 仍整页 loading → 表单卸载且出现「加载中...」（`WEAPP_FORM_PRESERVED=0`、`WEAPP_NO_LOADING_ON_RESHOW=0`）；在途未禁用拒绝报价或点击仍弹层（`WEAPP_STALE_REJECT_DISABLED=0`）；刷新 accepted 后仍显示拒绝报价或去支付不可见（`WEAPP_STALE_REJECT_GONE=0` 或 `WEAPP_ACCEPTED_PAY_VISIBLE=0`）；初次挂载双请求 → `WEAPP_MOUNT_GET_ONCE=0`；vitest 非 0 → `WEAPP_RESUME_PRESERVE_TEST_EXIT=1` |
| R3 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceDetail.jsx`；13 个维修服务定向 page-smoke 测试；fresh `dist-h5`/`dist-weapp`；更新后的 ui.md/cases | `bash scripts/verify-3721.sh r3`（ESLint JSON 统计 `no-undef` + 定向 vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep + 文档 grep 静态断言） | `docs/evidence/3721/R3-regression-build-docs.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `DOC_UI_RESUME_PRESERVE=1` `DOC_CASE_RESUME_PRESERVE=1` `DOCS_CHECK_EXIT=0` | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>`；ui.md 仍含旧短语 `刷新期间显示加载态避免旧操作区可点击` 或缺 `#3721`/`静默刷新`/`不卸载`/`保留未提交输入`/`禁用`；cases 缺 `#3721`/`静默刷新`/`不卸载`/`保留未提交输入`/`禁用`；旧 #3697 双端刷新测试或 #3661 回归失败；以全量 `npm run smoke` 或后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3721`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 12 个 token；R2 8 个 token；R3 9 个 token）。
- ID set：R1 tokens = `H5_RESUME_PRESERVE_TEST_EXIT`、`H5_MOUNT_GET_ONCE`、`H5_ADJUST_FORM_PRESERVED`、`H5_ADJUST_SILENT_REFRESH`、`H5_RESHOW_NO_LOADING`、`H5_STALE_REJECT_DISABLED`、`H5_STALE_REJECT_GONE`、`H5_ACCEPTED_PAY_VISIBLE`、`H5_DECLINE_NOTE_PRESERVED`、`H5_QUOTE_FORM_PRESERVED`、`H5_REVIEW_DRAFT_PRESERVED`、`H5_RESHOW_GET_COUNT`；R2 tokens = `WEAPP_RESUME_PRESERVE_TEST_EXIT`、`WEAPP_MOUNT_GET_ONCE`、`WEAPP_FORM_PRESERVED`、`WEAPP_NO_LOADING_ON_RESHOW`、`WEAPP_RESHOW_GET_COUNT`、`WEAPP_STALE_REJECT_DISABLED`、`WEAPP_STALE_REJECT_GONE`、`WEAPP_ACCEPTED_PAY_VISIBLE`；R3 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`DOC_UI_RESUME_PRESERVE`、`DOC_CASE_RESUME_PRESERVE`、`DOCS_CHECK_EXIT`。
- language：用户面中文文案逐字断言「加载中...」「拒绝报价」「去支付」「请选择拒绝原因」「太贵了」「更换琴桥」「维修师报价」「评价本次维修服务」「补充说明（可选）」「留言（可选）」；文档断言使用原词 `#3697`、`#3721`、`useDidShow`、`再次显示`、`重新拉取`、`静默刷新`、`不卸载`、`保留未提交输入`、`禁用`、`去支付`、`拒绝报价`，并断言旧短语 `刷新期间显示加载态避免旧操作区可点击` 不存在。
- derived values：初次 GET 计数精确 1；再次显示后 GET 计数精确 2（deferred resolve 前 `gets===2`）；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`；文档 token 为 1。
- title/section order：H5/weapp 用例均先断言刷新前表单已填写或旧「拒绝报价」可见，再触发再次显示事件并断言在途保留/禁用，最后 resolve 并断言刷新后数据更新且输入仍保留；拒绝报价 accepted 用例先断言在途禁用再断言刷新后拒绝报价消失与去支付可见；直接拒绝不涉及本单改动仅由既有回归覆盖。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3721` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3721/R1-h5-resume-preserve-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3721/R2-weapp-resume-preserve-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3721/R3-regression-build-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3721.sh r1` | `docs/evidence/3721/R1-h5-resume-preserve-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_RESUME_PRESERVE_TEST_EXIT=0` `H5_MOUNT_GET_ONCE=1` `H5_ADJUST_FORM_PRESERVED=1` `H5_ADJUST_SILENT_REFRESH=1` `H5_RESHOW_NO_LOADING=1` `H5_STALE_REJECT_DISABLED=1` `H5_STALE_REJECT_GONE=1` `H5_ACCEPTED_PAY_VISIBLE=1` `H5_DECLINE_NOTE_PRESERVED=1` `H5_QUOTE_FORM_PRESERVED=1` `H5_REVIEW_DRAFT_PRESERVED=1` `H5_RESHOW_GET_COUNT=2`（vitest `render(` 真实 DOM 断言） | 同左 | 再次显示仍 `setLoading(true)` 导致「加载中...」出现与加价表单卸载（`H5_ADJUST_FORM_PRESERVED`/`H5_RESHOW_NO_LOADING`/`H5_ADJUST_SILENT_REFRESH` 为 0）；在途未禁用拒绝报价或点击仍弹层（`H5_STALE_REJECT_DISABLED=0`）；刷新 accepted 后拒绝报价仍在或去支付不可见；拒绝备注/报价表单/评价草稿清空；初次挂载双请求；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3721.sh r2` | `docs/evidence/3721/R2-weapp-resume-preserve-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_RESUME_PRESERVE_TEST_EXIT=0` `WEAPP_MOUNT_GET_ONCE=1` `WEAPP_FORM_PRESERVED=1` `WEAPP_NO_LOADING_ON_RESHOW=1` `WEAPP_RESHOW_GET_COUNT=2` `WEAPP_STALE_REJECT_DISABLED=1` `WEAPP_STALE_REJECT_GONE=1` `WEAPP_ACCEPTED_PAY_VISIBLE=1`（vitest `render(` 真实 DOM 断言） | 同左 | weapp onShow 仍整页 loading 导致表单卸载或「加载中...」（`WEAPP_FORM_PRESERVED`/`WEAPP_NO_LOADING_ON_RESHOW` 为 0）；在途未禁用拒绝报价或点击仍弹层；刷新 accepted 后拒绝报价仍在或去支付不可见；初次挂载双请求；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3721.sh r3` | `docs/evidence/3721/R3-regression-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `DOC_UI_RESUME_PRESERVE=1` `DOC_CASE_RESUME_PRESERVE=1` `DOCS_CHECK_EXIT=0`（含 13 个定向 vitest `render(` 回归与文档静态契约断言） | 同左 | 任一 ESLint/回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；ui.md 仍含旧加载态短语或缺新契约词；cases 缺新契约词；#3697 双端刷新或 #3661 回归失败；以全量 `npm run smoke` 或后端测试为行级命令；任一 token 不符 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3721 正文（Owner 2026-12-24 预生产 1.0.145 H5 复测 #3681：切窗后加价表单清空、先出现整页加载中）；② 详情页实现 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:90,125-140,224-227,470-478,1020-1060,1131-1157`；③ 表单组件本地 state = `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:31-36`、`frontend-mobile/src/components/RepairServiceQuoteForm.jsx:24-26`；④ 平台生命周期 = `frontend-mobile/src/platform/browser.js:6-25`（`useDidShow` = 首次 mount + `pageshow(persisted)` + `visibilitychange(visible)`）、`frontend-mobile/src/platform/index.weapp.js:14`（`Taro.useDidShow`）；⑤ 既有测试 = `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`、`repair-service-detail-refresh-weapp-3697.test.jsx`、`repair-service-detail-3661.test.jsx:157-197` 及 9 个维修服务测试；⑥ 文档真值 = `docs/spec/ui/ui.md:3650`、`docs/cases/repair-service.md:114`、`docs/cases/h5-weapp-differences.md:31`（A5）；⑦ 证据框架 = `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3697.sh`；⑧ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`，stub 提供 `useDidShow` + `__fireDidShow`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对基线与 `origin/develop` 关系（本轮基线 `31db6c676`，当前 checkout `main` @ `14d0839fb` 与 baseline 目标文件/文档一致）；`git grep -n "setLoading(true)" frontend-mobile/src/pages/RepairServiceDetail.jsx` 确认在 `useDidShow` 内存在；`git grep -n "useDidShow" frontend-mobile/src/platform frontend-mobile/src/pages/RepairServiceDetail.jsx` 确认平台钩子可用；若同区域已被他人改动或基线与上述结构不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册，本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 首次挂载与再次显示静默刷新均复用的既有读取入口（不改响应契约） |

  `bash scripts/api-endpoint-check.sh --check <plan-file>` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；工具盲区：jsdom 不执行微信原生页面栈/触摸与真实标签页切换，R1/R2 用 H5 真实 `browser.js` `useDidShow`（`visibilitychange`/`pageshow(persisted)`）与 weapp `platform/index.weapp` + `taro-stub.__fireDidShow()` 双形态真实 `render(` 验证，R3 用 fresh `build:h5`/`build:weapp` + wxml 探针兜底；真实真机/预生产人工复测归部署侧验收，不在本单运行。
- **数据初始化/执行顺序**：先更新文档（`docs/spec/ui/ui.md` → `docs/cases/repair-service.md`）→ 改 `RepairServiceDetail.jsx`（`useRef` + `refreshing` 状态 + `loadDetail({silent})` + `useDidShow` 分支 + 报价动作禁用/守卫）→ 新增 H5 测试 → 新增 weapp 测试 → 新增 `scripts/verify-3721.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3721.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3721/plan.md` / `evidence.json` / `pre-ready-3721.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 刷新分层：`useDidShow` 用 `initialShowDoneRef` 区分首次显示（`loadDetail()` 保持整页 loading、仅 1 次 GET）与再次显示（`loadDetail({ silent: true })` 仅 `refreshing=true`，不置 `loading=true`、不卸载子树、不清空 detail/表单）；silent 成功/失败只收尾 `refreshing`，沿用既有错误提示 | Architect（依据 Issue 期望 + #3697/#3661 约束） | 已锁定：R1 `H5_MOUNT_GET_ONCE=1`、`H5_ADJUST_FORM_PRESERVED=1`、`H5_ADJUST_SILENT_REFRESH=1`、`H5_RESHOW_NO_LOADING=1`、`H5_RESHOW_GET_COUNT=2`；R2 `WEAPP_MOUNT_GET_ONCE=1`、`WEAPP_FORM_PRESERVED=1`、`WEAPP_NO_LOADING_ON_RESHOW=1`、`WEAPP_RESHOW_GET_COUNT=2` | 无 |
| D2 #3697 陈旧动作保护：刷新在途禁用报价卡「接受报价并支付 / 拒绝报价 / 去支付」与拒绝弹层「确认拒绝报价」（`busy or refreshing`），`acceptQuote`/`submitDecline`/打开拒绝弹层入口在 `refreshing` 时 early-return；刷新完成按最新 `quote_status` 切换（accepted → 去支付，拒绝报价消失） | Architect（依据 Issue「刷新完成前可禁用相关动作」+ #3697 目标） | 已锁定：R1 `H5_STALE_REJECT_DISABLED=1`、`H5_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`；R2 `WEAPP_STALE_REJECT_DISABLED=1`、`WEAPP_STALE_REJECT_GONE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1` | 无 |
| D3 范围：只改 `RepairServiceDetail.jsx` + 2 个新测试 + 1 个证据 runner + 2 个文档 + 证据文件；不改后端/API/路由/迁移、不改 `platform/browser.js` 或 `index.weapp.js`、不改 `RepairServiceAdjustForm`/`RepairServiceQuoteForm` 组件、不改报价卡渲染条件与样式布局、不改既有测试 | Architect（依据 Issue 最小修复范围） | 已锁定：Out of Scope 逐项列出；Files 仅列受影响文件 | 无 |
| D4 文档同步：Core Update 更新 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`（先文档后代码）；保留 #3697 关键词，移除 ui.md 旧「刷新期间显示加载态避免旧操作区可点击」；不改 `docs/cases/h5-weapp-differences.md`（A5 已覆盖）、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`、`README.md` | Architect（依据 AGENTS `## Core Documents` 与 A5 语义等价） | 已锁定：R3 `DOC_UI_RESUME_PRESERVE=1`、`DOC_CASE_RESUME_PRESERVE=1`、`DOCS_CHECK_EXIT=0` | 无 |
| D5 验证范围：R1 H5 真实 render（真实 `browser.js`，5 个场景）+ R2 weapp render（mock `index.weapp` + `Taro.__fireDidShow`，2 个场景）+ R3 ESLint 源文件 + 13 个维修服务定向 render 回归 + fresh 双端构建 + wxml 探针 + 文档静态；不把全量 `npm run smoke`/后端测试作为行级命令 | Architect（依据 `verification-matrix.md` 与 #70 验证层级） | 已锁定：R1 12 token、R2 8 token、R3 9 token；R3 回归清单固定 13 文件 | 无 |
| D6 语义权威：采用 `target_semantics`（Issue #3721 期望为目标口径；ui.md 旧「刷新期间显示加载态」为 `historical_baseline` 待翻转）；`[Core Update Required]` 文档先于代码 | Architect（依据 Issue 期望 + Core Update 强制） | 已锁定：R3 `DOC_UI_RESUME_PRESERVE=1` 断言旧短语不存在+新词条存在 | 无 |
| D7 标签/检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签（登记于此）；selector 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`；`checks_applied` 按此写入；被 cap 丢弃模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不修改任何后端 handler/service/model/数据库迁移/API 路由或响应契约（`GET /api/user/repair-services/:id` 仅复用读取，不改后端语义）。
- 不修改 `frontend-mobile/src/platform/browser.js` 的 `useDidShow` 实现、`index.weapp.js`、`RepairServiceAdjustForm`、`RepairServiceQuoteForm`、`RepairServiceDetail` 的报价卡渲染条件/按钮文案/`submitDecline` 请求体/其他面板/样式布局/其他 action；不新增原生 HTML 标签或 weapp 样式禁区类。
- 不修改既有测试文件及其断言（`repair-service-*.test.jsx` 11 个既有文件保持通过，仅新增 2 个 3721 测试文件）；不运行全量 `npm run smoke` 或后端测试作为行级证据（全量回归由批次 gate 承担）。
- 不改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（A5 已覆盖生命周期刷新差异）、`README.md`；不新增页面/路由/weapp 薄壳/迁移。
- 不执行预生产部署、真实微信真机/H5 浏览器人工复测（accept 后人工验收清单另行）；不清理/修改预生产任何数据。

### Workload

- Size: S
- Basis: 1 个前端产品源文件（`RepairServiceDetail.jsx` 静默刷新状态与报价动作守卫）+ 2 个新 page-smoke render 测试（H5 真实 platform + weapp platform mock）+ 1 个证据 runner（3 行合同：H5 render、weapp render、ESLint/回归/双端构建/文档）+ 2 份文档 Core Update + 3 个证据产物 + plan/evidence/pre-ready 文件；无后端/迁移/新增页面/端点
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx`
- `scripts/verify-3721.sh`

文档（Core Update）：

- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3721/plan.md`
- `docs/evidence/3721/R1-h5-resume-preserve-render.txt`
- `docs/evidence/3721/R2-weapp-resume-preserve-render.txt`
- `docs/evidence/3721/R3-regression-build-docs.txt`
- `docs/evidence/3721/evidence.json`
- `docs/evidence/3721/pre-ready-3721.json`

## Dependencies

none

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 加价表单已填写后切换窗口/标签页回来被清空，且先出现整页「加载中...」 | H5 `visibilitychange(visible)` 或 `pageshow(persisted)` 切回详情页 | `useDidShow` 回调 `setLoading(true)` 进入 `if (loading)` 早返回，整棵详情/表单子树卸载，`RepairServiceAdjustForm` 本地 state 丢失 | #3697 测试只断言 GET 次数和按钮切换，未在刷新在途/完成后断言表单值保留与无「加载中...」 | `RepairServiceDetail` 内全部未提交输入（加价/报价/拒绝备注/评价草稿/寄出字段）；其他同样在 `useDidShow` 中置整页 loading 的页面需审计（本页为唯一命中） | `RepairServiceDetail` 的 `useDidShow`/`loadDetail`：首次显示与再次显示分层，再次显示 silent refresh 不碰 `loading` | R1/R2 旧实现刷新在途表单被卸载使保留 token 为 0，新实现保留 token 为 1 | 新增 H5/weapp 双端 render 回归断言刷新在途与完成后表单保留、无整页 loading |
| 去掉整页 loading 后，接受报价返回详情旧「拒绝报价」重新可点击（#3697 回归） | 刷新在途 `quote_status` 仍是旧 `pending`，用户看到旧按钮 | 之前仅靠 `loading` 分支隐藏旧操作区；静默刷新保留旧内容后按钮仍可点 | #3697 测试在 resolve 后断言按钮消失，未断言在途禁用/点击无效 | 报价卡 `pending_payment` 三按钮与拒绝弹层确认按钮 | `refreshing` 状态 + `busy or refreshing` disabled + `acceptQuote`/`submitDecline`/打开弹层 early-return | R1/R2 在途 `拒绝报价` 在旧实现为 enabled（`*_STALE_REJECT_DISABLED=0`），新实现为 disabled 且点击不弹层（=1） | 刷新在途禁用陈旧动作登录合同 token；保留 #3697 刷新后状态切换断言 |
| 刷新在途点击「拒绝报价」仍打开弹层或提交 409 请求 | 在途 `disabled` 未生效或事件绕过 | 仅设置 `disabled` 但缺少 handler 守卫时，程序化/合成事件仍可触发 | 只断言最终 UI 不测点击副作用 | `acceptQuote`、`submitDecline`、拒绝弹层入口 | 事件入口 early-return + disabled 双保险 | R1/R2 点击后断言无「请选择拒绝原因」弹层、无 POST；旧实现弹层可见则 token 0 | 测试点击 disabled 按钮断言无副作用 |
| 同页其他未提交表单（维修师报价、拒绝备注、评价草稿）在切窗后被清空 | H5/weapp 再次显示触发整页 loading | 同一整页 loading 卸载子树根因；父 state 虽保留但重挂载窗口/子组件 state 丢失 | 既有维修服务测试未触发再次显示与已填输入组合 | `RepairServiceQuoteForm`、拒绝弹层 textarea、评价 textarea、寄出表单 | 同一静默刷新方案一次性消除 | R1 旧实现对应表单在途值丢失（token 0），新实现保留（token 1） | H5 用例覆盖四类表单 + weapp 用例覆盖加价表单 + 既有回归 |
| 初次挂载因新增分流逻辑出现双 GET 或一直 loading | `useDidShow` 首次显示与 `useEffect` 并存或 ref 判断错误 | 未用 ref 区分首次与再次显示，或保留旧挂载 effect 造成双请求 | #3661/#3697 断言初次 GET=1 但新测试未同时覆盖 | `useDidShow` 所有调用页 | `initialShowDoneRef` 首次走非 silent，后续走 silent | R1/R2 断言 `H5_MOUNT_GET_ONCE=1`、`WEAPP_MOUNT_GET_ONCE=1` 且加载态在首次响应后结束 | 初次 GET=1 与 `*_RESHOW_GET_COUNT=2` 纳入合同 token |
| weapp `onShow` 行为回归（返回详情不刷新或整页重载） | weapp 页面栈返回触发 `Taro.useDidShow` | 修改共享 `.jsx` 影响 weapp；或错误从 `@tarojs/taro` 命名导入 | 只测 H5 会漏 weapp 平台 mock；只测 #3697 不测表单保留 | 共享详情页 weapp 路径；`platform/index.weapp.js` 的 `useDidShow` | 共享同一 `loadDetail({silent:true})` + `refreshing` 守卫，继续从 `../platform` 导入 `useDidShow` | R2 weapp 旧实现表单在途丢失/在途按钮可点（token 0），新实现全部为 1；R3 既有 weapp #3697 回归保持通过 | 新增 weapp render 用例 + R3 跑 #3697 weapp 回归 |
| silent 刷新失败时页面被清空或表单丢失 | 再次显示 GET 返回错误/抛异常 | 若在 silent 路径 `setDetail(null)` 或 `setLoading` 收尾错误，会破坏已渲染内容/表单 | 现有测试未覆盖刷新失败路径 | `loadDetail` 所有错误分支 | silent 路径仅 `dialog.alert` + `setRefreshing(false)`，保留旧 `detail` 与表单 | 用例在途断言表单保留；失败时仍不进入 loading、输入保留（由用例 1 在途状态覆盖，代码路径明确） | 计划锁定 silent 失败不清空 detail/loading/表单；R1/R2 在途断言 |
| 文档仍写「刷新期间显示加载态」导致后续实现/审计按旧口径放行整页重载 | 仅改代码未更新核心/案例文档 | #3697 文档把整页 loading 记录为契约，未记录表单保留 | 无文档静态断言覆盖旧短语移除 | `docs/spec/ui/ui.md`、`docs/cases/repair-service.md` | Core Update 先文档后代码，翻转旧口径 | R3 旧文档含旧短语则 `DOC_UI_RESUME_PRESERVE=0`，更新后为 1 且新词条齐全 | 文档静态断言纳入 R3 合同 token |

*Model: DeepSeek V4.1 Flash 1214*

