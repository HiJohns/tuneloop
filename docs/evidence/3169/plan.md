## Accepted Plan (Rev 2)

Issue: #3169 — [Sub-task of #3167] S2 前端：我的→设置→注销账号入口与独立二次确认页（H5 + weapp）
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:js,ui" --files "frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/src/pages/account-cancel/index.tsx,frontend-mobile/src/pages-weapp/account-cancel/index.tsx,frontend-mobile/src/pages-weapp/account-cancel/index.config.ts,frontend-mobile/src/pages/Setting.jsx,frontend-mobile/src/App-H5.jsx,frontend-mobile/src/app.config.ts,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,scripts/verify-3169.sh,docs/spec/ui/ui.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `diag-feasibility` / `fn-contract-check`（baseline 三项齐全，cap 后保留 5 个）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：状态机标签，不派生检查模块，**登记不忽略**（不影响计划）。
> - `WARN:CHECK_CAP dropped=...`（含 `frontend-ui-interaction-check.md` / `reachability.md` / `silent-error-check.md` / `contract-check.md` / `render-smoke-check.md` / `presentation-contract.md`）：按「未选中即禁止打开」执行内联最小步骤并登记：
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` → 内联替代：§3「角色 × 状态流程沙盘」+ D2 控件清单，可达性由 R2/R3/R4/R5/R6 渲染断言 + R7 产物探针承担。
>   - `SKIP:CHECK_NOT_SELECTED reachability` → 内联替代：§1 事实 1–3（入口/路由/登记）+ R1 点击跳转断言 + R7 页面 bundle 断言。
>   - `SKIP:CHECK_NOT_SELECTED silent-error-check` → 内联替代：D2 错误映射表逐码落位（40002/40921/40922/40923/42900/42300/40924/40303/50000），R4/R5 断言每个分支都有可见文案。
>   - `SKIP:CHECK_NOT_SELECTED contract-check` → 内联替代：§2 后端契约逐码核对（`backend/handlers/user_account_cancel.go`、`backend/handlers/auth_attempt_throttle.go`、`backend/handlers/auth.go`）。
>   - `SKIP:CHECK_NOT_SELECTED render-smoke-check` → 内联替代：R2–R6 全部为 `@testing-library` 真实 `render(` 断言。
>   - `SKIP:CHECK_NOT_SELECTED presentation-contract` → 内联替代：本单不新增/修改任何共享 section/label/locale/export 契约；提交按钮复用 `primaryButtonStyle()` 共享契约（D5）。
> - 本轮只读：`gh` / `git log` / `git grep` / `grep` / `sed` / `awk` / `ls` / `bash scripts/api-endpoint-check.sh`。**未运行** `npm run build` / `npm run smoke` / `npx eslint` / `go build` / 全量 pre-ready，**未创建** worktree（light 边界）。运行期证据全部由 `/work` 在 heavy worker 生成。

---

## Rev 2 变更摘要（应 comment #7 的 `root_cause: plan_gap`）

Rev 1 已被 `/work` 执行到证据阶段，`pre-ready-check.sh` 的 P16 判红并上报两条计划层缺口；Rev 2 只改计划文本，不改业务语义：

| # | 缺口（comment #7） | Rev 2 处置 | 定位 |
|---|---|---|---|
| 1 | R7 是 UI 行（矩阵行含「页面」+ 文件列为 `frontend-*` jsx），但没有 `### Evidence Types` 段，也没有 Owner 豁免口径 → pre-ready P16 `E_UI_RENDER` | 新增 `### Evidence Types` 段（含 `evidence_type` 字面量与 `\| R7 \| static \|` 行）；`## Decision Lock` 新增 D14，显式写「Owner 豁免（UI static exemption）」 | `### Evidence Types` / D14 |
| 2 | §D2 第 6 条 H5 分支跳 `/order?id=<id>`，但 `App-H5.jsx` 只注册 `/order/:id`（无 `/order` 查询态路由、无 catch-all）→ 点击「去处理账单」落到未匹配路由（空白页、无报错），正文要求 3 在 H5 不成立 | H5 分支改为已注册路由 `/order/<id>`（`App-H5.jsx:329`）；weapp 保持 `/pages-weapp/order-detail/index?id=`（`pages/OrderDetail.jsx:96-98` 读 `searchParams.get('id')`）；R4 期望结果补「点击『去处理账单』必须到达订单详情路由」，并把它落成机器 token `R4_BILL_JUMP=1` | §D2 第 6 条 / R4 |
| 3 | 同 #2：跳转不可断言（只有「按钮存在」） | R4 断言新增 `R4_BILL_JUMP=1`（MemoryRouter 挂 `/order/:id` 桩，点击后必须渲染订单详情桩；未到达则用例抛错、R4 token 缺失、`verify-3169.sh` 判红） | R4 合同行 / `### Assertions` |

**证据影响**：计划 hash 变化后需重生成 `docs/evidence/3169/plan.md` 快照与 `evidence.json` 的 `plan_sha256`；R4 因新增 `R4_BILL_JUMP=1` 需重跑一次（`bash scripts/verify-3169.sh r4`），其余行代码不变、providence 不变可不重跑（重跑亦无害）。

---

## 0. 任务真实性核对（只读）

| # | 核对项 | 实测 | 结论 |
|---|---|---|---|
| 1 | 注销功能是否已存在 | `grep -rn "注销账号\|account-cancel\|account/cancel" frontend-mobile/src docs/spec` → 仅 `backend/**` 与 `docs/spec/api/api.md` 命中，**前端零命中** | 功能不存在，需实现 |
| 2 | 「设置」页是否已存在且两端同源 | `frontend-mobile/src/pages/Setting.jsx`（协议列表 8 行）；`pages-weapp/setting/index.tsx` 薄壳 + `PageShell` | 入口载体已存在 |
| 3 | 最新评论是否变更需求 | #4 / #5 追加 42900 频控口径；#3 为 S1 Rev 2 契约变更（删除 `iam_cleanup`、新增 `40924`） | 需求有效，按最新契约实现 |
| 4 | 上游 S1 是否合入 | #3168 `status:done` + `state=CLOSED`；`backend/main.go:745` 已注册 `POST /api/user/account/cancel` | 依赖已满足（见 `## Dependencies`） |
| 5 | 频控 / 锁定契约来源 | #3214（42900，`status:done`）与 #3270（42300，`status:waitForConfirm`）的契约均已在仓库落地：`backend/handlers/auth_attempt_throttle.go:361-378`、`backend/handlers/auth.go:356-388`、`docs/spec/api/api.md:802-803,885-892` | 契约已可消费；#3270 验收态不阻塞本单（不列硬依赖） |
| 6 | 最新评论（#7）是否变更需求 | #7 是 `/work` 上报的 `root_cause: plan_gap`（P16 静态证据段缺失 + R4 H5 跳转 URL 无路由），**不改业务语义**；Rev 2 已按该缺口修正三处（见「Rev 2 变更摘要」） | 需求不变，计划补全 |
| 7 | R4 跳转路由是否真实存在（Rev 2 复核） | `App-H5.jsx:292` `<Route path="/my-leases" .../>`、`:329` `<Route path="/order/:id" .../>`；**无** `/order` 查询态路由、无 catch-all。weapp 侧 `pages-weapp/my-leases/index`、`pages-weapp/order-detail/index` 均已注册 | 跳转必须用 `/order/<id>`（Rev 2 D2 第 6 条） |

## 1. 现状核对（只读，实测）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 「设置」页是 H5 与 weapp **共用同一份 jsx**，weapp 走薄壳 + `PageShell` + `useIdentityGuard` | `frontend-mobile/src/pages/Setting.jsx`、`frontend-mobile/src/pages-weapp/setting/index.tsx` |
| 2 | `nav()` 的 weapp 白名单**只有 `/content`**；缺项会 `navigate` 原始短路径 → weapp 跳错前缀且**静默失败**（#1665） | `Setting.jsx:16-19` |
| 3 | H5 路由是显式登记表（`/setting` 已在 `App-H5.jsx`） | `frontend-mobile/src/App-H5.jsx:273` |
| 4 | `h5Pages` 登记是**按需**：`pages/about/index` 已登记，`pages/setting/index`（薄壳存在）未登记；`#1989` 要求**登记项必须有薄壳** | `frontend-mobile/src/app.config.ts:109`、`frontend-mobile/src/pages/about/index.tsx`、`frontend-mobile/src/pages/setting/index.tsx` |
| 5 | weapp 页面标题配置只在 `pages-weapp/*/index.config.ts` 生效 | `pages-weapp/setting/index.config.ts`、`pages-weapp/about/index.config.ts` |
| 6 | 48px 提交按钮有**共享契约**，禁止 per-Issue 自写 pin | `frontend-mobile/src/utils/buttonStyles.mjs` → `primaryButtonStyle()`（height 48 / margin 0 / lineHeight '48px'） |
| 7 | 成功态原语跨端等价：`dialog.toast()`、`navigation.resetToHome()`（H5 `location='/'`、weapp `switchTab('/pages-weapp/home/index')`） | `platform/browser.js:139,156`、`platform/index.weapp.js:185,211` |
| 8 | `request()` 把非 2xx 结构化错误抛出为 `Error`，带 `.code` 与 `.data`（40921/40922/42900/42300 可直接消费）；401 + `40104` 时**返回 `[]`**（不抛错） | `frontend-mobile/src/services/api.js:506-529`、`:486-488` |
| 9 | 既有退出登录的会话键集合（注销应复用同一集合，另加权限缓存） | `frontend-mobile/src/pages/Profile.jsx:301-309`（`token` / `token_expiry` / `refresh_token` / `login_contexts` / `login_context` / `wx_accounts_prefetched`）、`services/api.js:294-312`（`user_sys_perm` / `user_cus_perm` / `user_cus_perm_ext`） |
| 10 | `degradeToGuest()` **不可复用**：它写 `guest_degradation` / `logged_out_due_expiry` 并触发 App-H5 的「会话失效」提示，会把主动注销误报成掉线 | `services/api.js:300-311`、`App-H5.jsx:127-133` |
| 11 | `/users/me` 的 `needs_credentials` 语义 = `username == "" or username == phone`（**缺用户名**），不是「有密码」，不能用来判定密码框 | `backend/handlers/user_staff.go:2730-2737`（`needsCredentialsSetup`）、`:2079` |
| 12 | 跨端参数读取范式：订单详情 `searchParams.get('id')` 优先，weapp 传 `?id=` | `frontend-mobile/src/pages/OrderDetail.jsx:96-98`、`pages-weapp/MyLeases.jsx:202` |
| 13 | 组件渲染测试基座成熟：jsdom + `@testing-library` + `vi.mock('../../src/platform')` + `console.info`/`process.stdout` 输出 token | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/bind-failure-2601.test.jsx:18-41` |
| 14 | 既有 `dist-weapp/**/*.wxml`（排除 `base.wxml`）**不含**原生 HTML 交互标签；Taro `<Button>` 走 `base.wxml` 模板，安全 | 本地 `grep -rlE '<(div\|span\|img\|button\|input\|textarea\|p\|select\|a)\b' dist-weapp --include='*.wxml'`（排除 base）→ 空 |
| 15 | 构建必须 Node 22（Taro v4 在 Node 24 下 `module is not defined in ES module scope`） | `AGENTS.md` §Node.js 版本要求 |

## 2. 后端契约核对（S1 已合入，前端按此实现，不改字段名）

端点登记自检（唯一权威 = `backend/main.go`）：`tmp/ep-3169.txt` 内容为单行端点引用，`--check` 输出：

```
OK: POST /api/user/account/cancel
OK=1 UNKNOWN=0 TOTAL=1
```

| 场景 | HTTP | code | `data` | 前端落位（实测源码） |
|---|---|---|---|---|
| 成功 | 200 | 20000 | `{user_id, cancelled_at, wx_unbound, face_batches_rejected, token_revoked}` | 清会话 + toast + 回首页；**不展示** `iam_cleanup`（Rev 2 已删除） |
| `confirm_text` 缺失/不匹配 | 400 | 40002 | `{message:"请输入「注销账号」以确认"}` | 行内（确认框下） |
| 无微信绑定账户缺密码 | 400 | 40002 | `{message:"请输入登录密码以确认注销"}` | 行内（密码框下） |
| 进行中订单 | 409 | 40921 | `{reason,count,orders:[{id,order_no,status}]}` | 阻断区：订单号 + 状态中文 + 「去处理订单」 |
| 未结清账单 | 409 | 40922 | `{reason,count,items:[{type,order_id,amount,status}]}` | 阻断区：类型中文 + `¥金额` + 状态 + 「去处理账单」 |
| 密码不正确 | 409 | 40923 | `{message:"注销确认失败，请重新输入密码"}` | 行内（密码框下），保留表单，可立即重试 |
| 凭据频控 | 429 | 42900 | `{reason:"too_many_attempts",dimension,retry_after_seconds}` + `Retry-After` | 顶部错误 + 倒计时，按钮倒计时内禁用；**不清空表单、不当作密码错误** |
| IAM 锁定窗口 | 423 | 42300 | `{reason:"account_locked",retry_after_seconds}` + `Retry-After` | 顶部错误 + 倒计时（与 40923 互斥） |
| IAM 拒绝终止（不可重试） | 409 | 40924 | `{reason:"iam_forbidden",message}` | 顶部错误「注销需要人工协助，请联系客服处理」+ **不提供重试** |
| 员工上下文 | 403 | 40303 | `{message:"员工账户不支持自助注销，请联系管理员处理"}` | 顶部错误 + 终态禁用 |
| IAM 写失败/复核未达终态 | 502 | 50000 | `{message}` | 顶部错误，可重试 |
| 本地提交失败 | 500 | 50000 | `{message:"注销未完成，请联系客服处理"}` | 顶部错误，可重试（文案取服务端） |

源码依据：`backend/handlers/user_account_cancel.go:222-410`（40921/40922/40923/40924/502/500/200）、`backend/handlers/auth_attempt_throttle.go:361-378`（42900）、`backend/handlers/auth.go:356-388`（42300）、`docs/spec/api/api.md:758-820`（契约文档）。

## 3. 角色 × 状态流程沙盘（前端可达性审计，内联替代 `frontend-ui-interaction-check`）

**入口**：我的 → 设置（`/setting`；weapp `pages-weapp/setting/index`）→ 危险区块「注销账号」→ 独立页 `/account-cancel`（weapp `pages-weapp/account-cancel/index`）。

| 步骤 | 顾客（可自助注销） | 触发状态 | 应看到的控件 | 控件落位 |
|---|---|---|---|---|
| 进入 | ✅ | 已登录（`getToken()` 非空） | 「注销账号」入口行 | `Setting.jsx` 新增危险区块（D1） |
| 影响说明 | ✅ | 页面打开 | 4 条说明（软删 / 历史订单与发票保留 / 余额乐币等级不继承 / 微信解绑） | D2 区块 1 |
| 逐字确认 | ✅ | 页面打开 | `Input` 确认框（占位「请输入「注销账号」以确认」） | D2 区块 2 |
| 密码（可选） | ✅ | 页面打开 | `Input password`「登录密码（微信登录账户可留空）」 | D2 区块 3 |
| 提交 | ✅ | 确认词匹配且无阻断 | `Button`「注销账号」（48px，`margin:0`） | D2 按钮（`primaryButtonStyle()`） |
| 阻断：订单 | ✅ | 40921 | 订单号 + 状态中文 + 「去处理订单」按钮 | D2 区块 4a |
| 阻断：账单 | ✅ | 40922 | 类型中文 + `¥金额` + 状态 + 「去处理账单」按钮 | D2 区块 4b |
| 密码错 | ✅ | 40923 | 密码框下行内错误，表单保留 | D2 区块 3 |
| 限流 / 锁定 | ✅ | 42900 / 42300 | 顶部错误 + 剩余秒数，倒计时内按钮禁用 | D2 区块 5 |
| 人工协助 | ✅ | 40924 | 顶部错误「联系客服」+ 无重试 | D2 区块 5 |
| 员工账户 | 员工（非本单目标人群） | 40303 | 顶部错误 + 终态禁用 | D2 区块 5 |
| 成功 | ✅ | 200 / 20000 | toast「账号已注销」→ 回首页 | D2 成功分支 |

**平台差异**：两端同一份 jsx、同一套文案、同一业务语义 → **不新增** `docs/cases/h5-weapp-differences.md` 条目（仅剩通用导航机制差异，已由 A3/A4 既有口径覆盖）。

## 4. 变更设计（实现前锁定）

### D1 入口行（`frontend-mobile/src/pages/Setting.jsx`）

在协议列表卡片**之外**追加独立危险区块（列表卡片加 `data-testid="agreement-list"`，危险区块加 `data-testid="account-cancel-entry-danger"`，入口行加 `data-testid="account-cancel-entry"`）：

```jsx
{/* 危险操作：#3169 我的 → 设置 → 注销账号（独立页二次确认） */}
<View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-entry-danger">
  <View
    className="flex justify-between items-center py-3.5"
    data-testid="account-cancel-entry"
    onClick={() => nav('/account-cancel')}
  >
    <View className="flex items-center gap-2">
      <Text className="text-lg">⚠️</Text>
      <Text className="text-base font-bold" style={{ color: '#ef4444' }}>注销账号</Text>
    </View>
    <Text className="text-sm text-zinc-300">❯</Text>
  </View>
</View>
```

同时把 `nav()` 白名单扩为两项（否则 weapp 跳 `/pages/account-cancel/index` 静默失败）：

```jsx
const page = { '/content': 'content', '/account-cancel': 'account-cancel' }[path]
```

禁用禁区类（weapp 静默失效）：`bg-[#..]` / `hover:` / `text-[10px]` / 透明度类（#1831）。

### D2 页面 `frontend-mobile/src/pages/AccountCancel.jsx`（唯一业务逻辑源）

**导入**（跨端禁止原生 HTML 交互控件，全部 Taro 组件或平台封装）：

```jsx
import { useEffect, useState } from 'react'
import Taro from '@tarojs/taro'
import { useNavigate } from 'react-router-dom'
import { View, Text, Input, ScrollView, Button } from '@tarojs/components'
import { api } from '../services/api'
import { env, dialog, navigation, storage, session, getInputValue } from '../platform'
import { primaryButtonStyle } from '../utils/buttonStyles.mjs'
import { formatCents } from '../utils/money'
```

**常量**（不放组件内联，便于断言与复用）：

- `CONFIRM_TEXT = '注销账号'`
- `NOTICE_ITEMS`（4 条）：`注销后账户立即进入删除状态，且不可恢复` / `历史订单与发票记录保留，并归属原账户` / `账户余额、乐币与会员等级不随注销继承` / `微信绑定将解绑，可用同一手机号重新注册`
- `ORDER_STATUS_LABELS`：覆盖 40921 的 11 个状态（`reserved` 未支付 / `paid` 待发货 / `pending_shipment` 待发货 / `in_transit` 运输中 / `shipped` 已发货 / `in_lease` 租赁中 / `returning` 归还中 / `returned` 已归还 / `deposit_refunding` 押金退款中 / `damage_appealing` 定损申诉 / `pending_damage_response` 待回应定损），未知值回落原值
- `BILL_TYPE_LABELS = { payment_shortfall: '欠款', settlement_refund: '退款待处理' }`；`BILL_STATUS_LABELS = { pending: '待处理' }`

**行为**（逐分支，验收按此断言）：

1. 客户端逐字校验：`confirmText.trim() !== CONFIRM_TEXT` → 设确认行内错误「请输入「注销账号」以确认」，**不发起请求**。
2. 提交：`api.post('/user/account/cancel', body)`，`body.confirm_text = trim(confirmText)`，**仅当密码非空**才带 `password`（微信绑定账户无需密码，契约 `password` 可选）。
3. 成功：`res && !Array.isArray(res) && res.code === 20000` → `clearSession()` → `dialog.toast('账号已注销')` → `navigation.resetToHome()`。
   - `Array.isArray(res)`（= `request()` 对 `401 + 40104` 的返回）→ 顶部错误「登录状态已失效，请重新登录」。
4. `clearSession()`（复用既有会话键集合 + 权限缓存；**不复用** `degradeToGuest()`，见 §1 事实 10）：
   `storage.removeItem` 依次 `token` / `token_expiry` / `refresh_token` / `login_contexts` / `login_context` / `user_sys_perm` / `user_cus_perm` / `user_cus_perm_ext`；`session.removeItem` 依次 `token` / `wx_accounts_prefetched`。
5. 错误映射（`catch (err)`，读 `err.code` / `err.data` / `err.message`）：

| code | 落位 | 文案 | 表单/按钮 |
|---|---|---|---|
| 40002 | 行内（`message` 含「密码」→ 密码框下，否则确认框下） | 服务端 `message` | 保留表单，可重试 |
| 40921 | 阻断区（订单） | 「存在进行中的订单，暂时无法注销」+ `order_no · 状态中文` | 关闭 loading，按钮可点 |
| 40922 | 阻断区（账单） | 「存在未结清的账单，暂时无法注销」+ `类型中文 ¥金额 状态中文` | 关闭 loading，按钮可点 |
| 40923 | 密码行内 | `err.message`（回落「注销确认失败，请重新输入密码」） | 保留表单，可立即重试 |
| 42900 | 顶部 + 倒计时 | 「操作过于频繁，请稍后再试（剩余 N 秒）」 | 保留表单；倒计时内按钮禁用 |
| 42300 | 顶部 + 倒计时 | 「账号已锁定，请在 N 秒后重试」 | 保留表单；倒计时内按钮禁用 |
| 40924 | 顶部 | 「注销需要人工协助，请联系客服处理」 | **终态禁用**，无重试 |
| 40303 | 顶部 | 服务端 `message` | **终态禁用** |
| 其他（含 50000 / 50001） | 顶部 | `err.message` 回落「注销失败，请稍后再试」 | 可重试 |

- 倒计时秒数取 `Number(err.data?.retry_after_seconds)`，`< 1` 时回落 60；`useEffect` + `setInterval(1000)` 递减，归零清定时器。
- `amount` 单位为**分**，必须经 `formatCents()` 渲染为 `¥12.00`（禁止内联 `/100`）。

6. 跨端导航（两端页面名不同，禁止裸短路径）：

```jsx
const goOrders = () => env.isMiniProgram
  ? Taro.navigateTo({ url: '/pages-weapp/my-leases/index' })
  : navigate('/my-leases')

const goBillDetail = (orderId) => {
  if (!orderId) return goOrders()
  return env.isMiniProgram
    ? Taro.navigateTo({ url: `/pages-weapp/order-detail/index?id=${encodeURIComponent(orderId)}` })
    : navigate(`/order/${encodeURIComponent(orderId)}`)
}
```

（**Rev 2 修正**：H5 分支必须是 `/order/<id>` 路径参数，不得写 `/order?id=<id>` —— `App-H5.jsx:329` 只注册了 `<Route path="/order/:id" ... />`，仓库内无 `/order` 查询态路由也无 catch-all，按查询态实现会落到未匹配路由（空白页、无报错）。两端参数来源不同但都读同一个 `OrderDetail`：H5 路径参数 `pathId`，weapp query `?id=`，`pages/OrderDetail.jsx:96-98` 为 `searchParams.get('id') || pathId`，两端同时成立。既有 H5 跳转（`MyLeases.jsx` / `Payment.jsx` / `ReturnSettlement.jsx` / `MessageDetail.jsx`）统一用 `/order/<id>`。`/my-leases` 亦已在 `App-H5.jsx:292` 注册。）

7. 提交按钮：`<Button style={primaryButtonStyle()} data-testid="account-cancel-submit" disabled={submitting || cooldown > 0 || terminal} onClick={handleSubmit}>{submitting ? '处理中...' : '注销账号'}</Button>`；进行中文案统一「处理中...」（AGENTS 提交按钮规范）。

**DOM 钩子（R2–R6 断言用，文本用 `screen.getByText` 亦可）**：`account-cancel-notice` × 4、`account-cancel-confirm-input`、`account-cancel-password-input`、`account-cancel-confirm-error`、`account-cancel-password-error`、`account-cancel-error`、`account-cancel-blocking-order`、`account-cancel-blocking-bill`、`account-cancel-go-orders`、`account-cancel-go-bills`、`account-cancel-submit`。

### D3 H5 薄壳、路由与登记

- `frontend-mobile/src/pages/account-cancel/index.tsx`：`export { default } from '../AccountCancel'`
- `frontend-mobile/src/App-H5.jsx`：`import AccountCancel from './pages/AccountCancel'`；`<Route path="/account-cancel" element={<ProtectedRoute><AccountCancel /></ProtectedRoute>} />`（默认 `requireAuth` = 需要登录；注销必须已登录）
- `frontend-mobile/src/app.config.ts`：`weappPages` 追加 `'pages-weapp/account-cancel/index'`；`h5Pages` 追加 `'pages/account-cancel/index'`（`#1989`：登记项必须有薄壳，本单同一提交内补齐）

### D4 weapp 薄壳与页面配置

- `frontend-mobile/src/pages-weapp/account-cancel/index.tsx`（照 `pages-weapp/about/index.tsx` 范式）：

```jsx
import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import AccountCancel from '../../pages/AccountCancel'
import PageShell from '../../components/PageShell'
export default function AccountCancelWithGuard() {
  useIdentityGuard()
  return <PageShell><AccountCancel /></PageShell>
}
```

- `frontend-mobile/src/pages-weapp/account-cancel/index.config.ts`：

```ts
export default definePageConfig({
  navigationBarTitleText: '注销账号',
})
```

### D5 共享契约复用（禁止 per-Issue 自写 pin）

- 提交按钮：`primaryButtonStyle()`（48px / `margin:0` / `lineHeight:'48px'`），不新增本地 pin。
- 金额：`formatCents()`（`utils/money.js`），禁止内联 `/100`。
- toast / 回首页：`dialog.toast()` / `navigation.resetToHome()`，不直写 `window.location` 或 `Taro.switchTab`。

### D6 文档

- `docs/spec/ui/ui.md` 新增 `### 2.26 我的 → 设置 → 注销账号（#3169）`（取号接续 2.25）：入口位置（设置页协议列表下方独立危险区块，红色「注销账号」）、二次确认字段（逐字确认 + 可选密码）、阻断文案（订单 / 账单 / 频控 / 锁定 / 人工协助）、成功跳转（toast + 回首页）、40924 不提供重试。
- `docs/cases/h5-weapp-differences.md`：**不新增 A 行**（D7）。

### D7 旧断言与语义变更：无

本单为新增功能，`frontend-mobile/scripts/page-smoke/` 无 `Setting` / `AccountCancel` 既有用例（`grep -rln "Setting\|AccountCancel" scripts/page-smoke` → 空），**无既有断言需要翻转**；`Setting.jsx` 的 8 条协议行文案与顺序在本单保持不变（R1 断言入口在协议卡片之外，不依赖顺序）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|--------|-----------|-----------|----------|----------|----------|------|
| R1 设置页危险入口（`frontend-mobile/src/pages/Setting.jsx`） | `frontend-mobile/src/pages/Setting.jsx` | `/setting` 与 `pages-weapp/setting/index` | 已登录顾客打开设置页 | H5（jsdom `render(` + `fireEvent`） | 协议卡片之外渲染「注销账号」入口行；点击后跳转 `/account-cancel`；协议 8 行不变 | `bash scripts/verify-3169.sh r1` → `docs/evidence/3169/R1-setting-entry.txt`（`@testing-library`） |
| R2 确认页渲染（`frontend-mobile/src/pages/AccountCancel.jsx`） | `frontend-mobile/src/pages/AccountCancel.jsx` | `/account-cancel` 与 `pages-weapp/account-cancel/index` | 页面首次打开 | H5（jsdom `render(`） | 4 条影响说明 + 逐字确认输入框 + 密码输入框 + 48px 提交按钮全部可见，零渲染错误 | `bash scripts/verify-3169.sh r2` → `docs/evidence/3169/R2-page-render.txt` |
| R3 逐字确认客户端拦截 | `frontend-mobile/src/pages/AccountCancel.jsx` | 同上 | 确认词为空或错字 vs 逐字匹配 | H5（`fireEvent` 点击提交） | 不匹配 → 零网络请求 + 确认行内错误；匹配 → 发起 1 次请求 | `bash scripts/verify-3169.sh r3` → `docs/evidence/3169/R3-confirm-guard.txt` |
| R4 阻断态 40921 / 40922 | `frontend-mobile/src/pages/AccountCancel.jsx` | 同上 | 服务端返回 40921（含 1 单）或 40922（含 1 账单） | H5（`render(` + `fireEvent`） | 订单号与状态中文可见；账单类型中文 + `¥12.00` + 状态可见；均给出「去处理」按钮；提交按钮恢复可点；**点击「去处理账单」必须到达订单详情路由**（`/order/:id` 桩渲染，未到达即用例失败） | `bash scripts/verify-3169.sh r4` → `docs/evidence/3169/R4-blockers.txt` |
| R5 错误分支 40923 / 42900 / 42300 / 40924 / 50000 | `frontend-mobile/src/pages/AccountCancel.jsx` | 同上 | 依次返回 40923、42900（60 秒）、42300（30 秒）、40924、502-50000 | H5（`render(` + `fireEvent`） | 40923 密码行内且表单保留；42900 展示剩余 60 秒且按钮禁用；42300 展示锁定 30 秒；40924 无重试按钮且终态禁用；50000 可重试 | `bash scripts/verify-3169.sh r5` → `docs/evidence/3169/R5-error-branches.txt` |
| R6 成功态（清会话 + toast + 回首页） | `frontend-mobile/src/pages/AccountCancel.jsx` | 同上 | 服务端返回 200 / 20000 | H5（`render(` + `fireEvent`） | `token` 与权限缓存等会话键全部清除；`dialog.toast('账号已注销')` 被调用 1 次；`navigation.resetToHome()` 被调用 1 次；零渲染错误 | `bash scripts/verify-3169.sh r6` → `docs/evidence/3169/R6-success.txt` |
| R7 weapp 产物（页面注册 + 原生标签探针） | `frontend-mobile/src/pages-weapp/account-cancel/index.tsx`、`frontend-mobile/src/pages-weapp/account-cancel/index.config.ts`、`frontend-mobile/src/app.config.ts` | `pages-weapp/account-cancel/index` | `npm run build:weapp`（Node 22） | weapp | 构建 exit 0；`dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 交互标签命中 0；页面产物 `dist-weapp/pages-weapp/account-cancel/index.js` 存在 | `bash scripts/verify-3169.sh r7` → `docs/evidence/3169/R7-weapp-probe.txt` |
| R8 H5 构建（薄壳 + `h5Pages` 登记） | `frontend-mobile/src/pages/account-cancel/index.tsx`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/app.config.ts` | `/account-cancel` | `npm run build:h5`（Node 22） | H5 | 构建 exit 0（含 `pages/account-cancel/index` 薄壳解析） | `bash scripts/verify-3169.sh r8` → `docs/evidence/3169/R8-h5-build.txt` |
| R9 ESLint 零 `no-undef` | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/src/pages/Setting.jsx`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/app.config.ts` | 改动文件 | `npx eslint` 逐文件 | H5 + weapp 源码 | exit 0；`no-undef` 命中 0；检查文件数 4 | `bash scripts/verify-3169.sh r9` → `docs/evidence/3169/R9-eslint.txt` |
| R10 ui.md 章节（evidence_type: static） | `docs/spec/ui/ui.md` | `### 2.26` | 文档静态检查 | 文档 | 章节标题存在；含逐字确认字段说明；含 40921/40922/40923/42900/42300/40924 阻断文案口径；含成功跳转 | `bash scripts/verify-3169.sh r10` → `docs/evidence/3169/R10-ui-doc.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 平台 mock（`env.isMiniProgram=false`）+ `MemoryRouter` 路由表 `/setting` → `/account-cancel` | `frontend-mobile/src/pages/Setting.jsx` 真实 `render(` + 点击 | `docs/evidence/3169/R1-setting-entry.txt`（token 文本） |
| R2 | 平台 mock（平台 `request` 不被调用）+ 空依赖 | `frontend-mobile/src/pages/AccountCancel.jsx` 真实 `render(` | `docs/evidence/3169/R2-page-render.txt` |
| R3 | 平台 mock，`request` 记录调用；确认词 `注销`（错）与 `注销账号`（对） | 提交按钮 `fireEvent.click` | `docs/evidence/3169/R3-confirm-guard.txt` |
| R4 | 平台 mock 返回 409/40921（`order_no=T2026120001`, `status=in_lease`）与 409/40922（`type=payment_shortfall`, `amount=1200`, `status=pending`） | 提交按钮 `fireEvent.click` | `docs/evidence/3169/R4-blockers.txt` |
| R5 | 平台 mock 依次返回 409/40923、429/42900（`retry_after_seconds=60`）、423/42300（30）、409/40924、502/50000 | 提交按钮 `fireEvent.click` | `docs/evidence/3169/R5-error-branches.txt` |
| R6 | 平台 mock 返回 200/20000；`localStorage` 预置 `token` 与权限缓存 | 提交按钮 `fireEvent.click` | `docs/evidence/3169/R6-success.txt` |
| R7 | 干净 worktree + Node 22 `npm run build:weapp` | `pages-weapp/account-cancel/index` | `docs/evidence/3169/R7-weapp-probe.txt` |
| R8 | 干净 worktree + Node 22 `npm run build:h5` | `/account-cancel` 薄壳 | `docs/evidence/3169/R8-h5-build.txt` |
| R9 | 干净 worktree + Node 22 `npx eslint`（4 文件） | `frontend-mobile/src/**` | `docs/evidence/3169/R9-eslint.txt` |
| R10 | 仓库文件 | `docs/spec/ui/ui.md` | `docs/evidence/3169/R10-ui-doc.txt` |

### Assertions

- 每个 artifact 首行 provenance（`# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`），末行 `RESULT: PASS`；token 唯一源 = `## Evidence Contract`。
- R1：`R1_RENDER_ERRORS=0`、`R1_ENTRY_PRESENT=1`、`R1_ENTRY_NAV=1`、`R1_AGREEMENT_ROWS=8`。
- R2：`R2_RENDER_ERRORS=0`、`R2_NOTICE_ITEMS=4`、`R2_CONFIRM_INPUT=1`、`R2_PASSWORD_INPUT=1`、`R2_SUBMIT_BUTTON=1`、`R2_SUBMIT_HEIGHT=48`。
- R3：`R3_NO_REQUEST_ON_MISMATCH=1`、`R3_CONFIRM_INLINE_ERROR=1`、`R3_REQUEST_ON_MATCH=1`。
- R4：`R4_ORDERS_RENDERED=1`、`R4_ORDER_STATUS_CN=1`、`R4_ORDER_JUMP=1`、`R4_BILLS_RENDERED=1`、`R4_BILL_AMOUNT_YUAN=1`、`R4_BILL_TYPE_CN=1`、`R4_BILL_JUMP=1`、`R4_SUBMIT_ENABLED=1`。
- R5：`R5_PASSWORD_RETAINED=1`、`R5_THROTTLE_SECONDS=60`、`R5_THROTTLE_SUBMIT_DISABLED=1`、`R5_LOCKED_SECONDS=30`、`R5_FORBIDDEN_NO_RETRY=1`、`R5_SERVER_ERROR_RETRY=1`。
- R6：`R6_RENDER_ERRORS=0`、`R6_TOKEN_CLEARED=1`、`R6_PERMS_CLEARED=1`、`R6_TOAST_CALLS=1`、`R6_HOME_RESET_CALLS=1`。
- R7：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1`。
- R8：`R8_H5_BUILD_EXIT=0`。
- R9：`R9_ESLINT_EXIT=0`、`R9_ESLINT_NO_UNDEF=0`、`R9_ESLINT_FILES=4`。
- R10：`R10_UI_DOC_SECTION=1`、`R10_UI_DOC_FIELDS=2`、`R10_UI_DOC_BLOCKERS=6`、`R10_UI_DOC_SUCCESS=1`。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`；`docs/evidence/3169/` 内不得出现无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3169/R1-setting-entry.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R2-page-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R3-confirm-guard.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R4-blockers.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R5-error-branches.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R6-success.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R8-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R9-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3169/R10-ui-doc.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3169.sh r1` | `docs/evidence/3169/R1-setting-entry.txt` | exit 0；首行 provenance；`@testing-library` 单文件 `vitest run` 真实 `render(` + `fireEvent` 断言 `R1_RENDER_ERRORS=0`、`R1_ENTRY_PRESENT=1`、`R1_ENTRY_NAV=1`、`R1_AGREEMENT_ROWS=8`；末行 `RESULT: PASS` | `R1_RENDER_ERRORS=0`、`R1_ENTRY_PRESENT=1`、`R1_ENTRY_NAV=1`、`R1_AGREEMENT_ROWS=8` | 入口未渲染或点击无跳转 → `R1_ENTRY_PRESENT` 或 `R1_ENTRY_NAV` 变 0；误删协议行 → `R1_AGREEMENT_ROWS` 非 8；渲染崩溃 → `R1_RENDER_ERRORS` 非 0 | dev |
| R2 | `bash scripts/verify-3169.sh r2` | `docs/evidence/3169/R2-page-render.txt` | exit 0；首行 provenance；`render(` 后断言 `R2_RENDER_ERRORS=0`、`R2_NOTICE_ITEMS=4`、`R2_CONFIRM_INPUT=1`、`R2_PASSWORD_INPUT=1`、`R2_SUBMIT_BUTTON=1`、`R2_SUBMIT_HEIGHT=48`；末行 `RESULT: PASS` | `R2_RENDER_ERRORS=0`、`R2_NOTICE_ITEMS=4`、`R2_CONFIRM_INPUT=1`、`R2_PASSWORD_INPUT=1`、`R2_SUBMIT_BUTTON=1`、`R2_SUBMIT_HEIGHT=48` | 漏影响说明条目 → `R2_NOTICE_ITEMS` 非 4；用原生 input 代替 Taro Input（weapp 不渲染）→ `R2_CONFIRM_INPUT` 变 0；按钮未复用 48px 共享契约 → `R2_SUBMIT_HEIGHT` 非 48 | dev |
| R3 | `bash scripts/verify-3169.sh r3` | `docs/evidence/3169/R3-confirm-guard.txt` | exit 0；首行 provenance；`fireEvent` 提交断言 `R3_NO_REQUEST_ON_MISMATCH=1`、`R3_CONFIRM_INLINE_ERROR=1`、`R3_REQUEST_ON_MATCH=1`；末行 `RESULT: PASS` | `R3_NO_REQUEST_ON_MISMATCH=1`、`R3_CONFIRM_INLINE_ERROR=1`、`R3_REQUEST_ON_MATCH=1` | 错字仍发请求 → `R3_NO_REQUEST_ON_MISMATCH` 变 0；不显示行内错误 → `R3_CONFIRM_INLINE_ERROR` 变 0；正确词不发请求 → `R3_REQUEST_ON_MATCH` 变 0 | dev |
| R4 | `bash scripts/verify-3169.sh r4` | `docs/evidence/3169/R4-blockers.txt` | exit 0；首行 provenance；`@testing-library` 渲染断言 `R4_ORDERS_RENDERED=1`、`R4_ORDER_STATUS_CN=1`、`R4_ORDER_JUMP=1`、`R4_BILLS_RENDERED=1`、`R4_BILL_AMOUNT_YUAN=1`、`R4_BILL_TYPE_CN=1`、`R4_BILL_JUMP=1`、`R4_SUBMIT_ENABLED=1`；末行 `RESULT: PASS` | `R4_ORDERS_RENDERED=1`、`R4_ORDER_STATUS_CN=1`、`R4_ORDER_JUMP=1`、`R4_BILLS_RENDERED=1`、`R4_BILL_AMOUNT_YUAN=1`、`R4_BILL_TYPE_CN=1`、`R4_BILL_JUMP=1`、`R4_SUBMIT_ENABLED=1` | 只弹通用 toast 不展示明细 → `R4_ORDERS_RENDERED` 或 `R4_BILLS_RENDERED` 变 0；金额按分显示（1200 而非 ¥12.00）→ `R4_BILL_AMOUNT_YUAN` 变 0；阻断后按钮仍禁用 → `R4_SUBMIT_ENABLED` 变 0；H5 写 `/order?id=`（未注册路由）或点击后未渲染订单详情桩 → `R4_BILL_JUMP` 变 0 | dev |
| R5 | `bash scripts/verify-3169.sh r5` | `docs/evidence/3169/R5-error-branches.txt` | exit 0；首行 provenance；`render(` + `fireEvent` 断言 `R5_PASSWORD_RETAINED=1`、`R5_THROTTLE_SECONDS=60`、`R5_THROTTLE_SUBMIT_DISABLED=1`、`R5_LOCKED_SECONDS=30`、`R5_FORBIDDEN_NO_RETRY=1`、`R5_SERVER_ERROR_RETRY=1`；末行 `RESULT: PASS` | `R5_PASSWORD_RETAINED=1`、`R5_THROTTLE_SECONDS=60`、`R5_THROTTLE_SUBMIT_DISABLED=1`、`R5_LOCKED_SECONDS=30`、`R5_FORBIDDEN_NO_RETRY=1`、`R5_SERVER_ERROR_RETRY=1` | 把 42900 当密码错误并清空输入框 → `R5_PASSWORD_RETAINED` 变 0；不展示剩余秒数 → `R5_THROTTLE_SECONDS` 非 60；40924 仍可重试 → `R5_FORBIDDEN_NO_RETRY` 变 0 | dev |
| R6 | `bash scripts/verify-3169.sh r6` | `docs/evidence/3169/R6-success.txt` | exit 0；首行 provenance；`render(` + `fireEvent` 断言 `R6_RENDER_ERRORS=0`、`R6_TOKEN_CLEARED=1`、`R6_PERMS_CLEARED=1`、`R6_TOAST_CALLS=1`、`R6_HOME_RESET_CALLS=1`；末行 `RESULT: PASS` | `R6_RENDER_ERRORS=0`、`R6_TOKEN_CLEARED=1`、`R6_PERMS_CLEARED=1`、`R6_TOAST_CALLS=1`、`R6_HOME_RESET_CALLS=1` | 只清 token 不清权限缓存 → `R6_PERMS_CLEARED` 变 0；未 toast → `R6_TOAST_CALLS` 非 1；未回首页 → `R6_HOME_RESET_CALLS` 变 0 | dev |
| R7 | `bash scripts/verify-3169.sh r7` | `docs/evidence/3169/R7-weapp-probe.txt` | exit 0；首行 provenance；`evidence_type: static` 产物结构断言（构建退出码 + wxml 原生标签探针 + 页面 bundle 存在）`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1`；末行 `RESULT: PASS` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1` | 引入原生 `div/img/button/input` 做可达控件 → `R7_WEAPP_NATIVE_TAGS` 非 0；漏 `weappPages` 登记 → `R7_WEAPP_PAGE_BUNDLE` 变 0；Node 24 构建 → 失败 | dev |
| R8 | `bash scripts/verify-3169.sh r8` | `docs/evidence/3169/R8-h5-build.txt` | exit 0；首行 provenance；Node 22 `npm run build:h5` 退出码进 token `R8_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R8_H5_BUILD_EXIT=0` | 漏 H5 薄壳或 `h5Pages` 登记 → 构建失败；Node 24 构建 → 失败 | dev |
| R9 | `bash scripts/verify-3169.sh r9` | `docs/evidence/3169/R9-eslint.txt` | exit 0；首行 provenance；`npx eslint` 退出码 + `no-undef` 命中数 + 检查文件数 `R9_ESLINT_EXIT=0`、`R9_ESLINT_NO_UNDEF=0`、`R9_ESLINT_FILES=4`；末行 `RESULT: PASS` | `R9_ESLINT_EXIT=0`、`R9_ESLINT_NO_UNDEF=0`、`R9_ESLINT_FILES=4` | 漏 import（如 `getInputValue`）→ `R9_ESLINT_NO_UNDEF` 非 0；只 lint 3 文件 → `R9_ESLINT_FILES` 非 4 | dev |
| R10 | `bash scripts/verify-3169.sh r10` | `docs/evidence/3169/R10-ui-doc.txt` | exit 0；首行 provenance；`evidence_type: static` 文档断言 `R10_UI_DOC_SECTION=1`、`R10_UI_DOC_FIELDS=2`、`R10_UI_DOC_BLOCKERS=6`、`R10_UI_DOC_SUCCESS=1`；末行 `RESULT: PASS` | `R10_UI_DOC_SECTION=1`、`R10_UI_DOC_FIELDS=2`、`R10_UI_DOC_BLOCKERS=6`、`R10_UI_DOC_SUCCESS=1` | 未新增 `### 2.26` → `R10_UI_DOC_SECTION` 变 0；缺字段说明 → `R10_UI_DOC_FIELDS` 非 2；缺阻断口径 → `R10_UI_DOC_BLOCKERS` 非 6 | dev |

### Evidence Types

本表声明每行的 `evidence_type`（形状见 `prompts/checks/verification-matrix.md` §9.1）。`evidence_type` 只有四种取值：`render` / `static` / `batch` / `manual`；本单无 `batch`（无后端全量套件）与 `manual`（无真机/运维回执）。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + `fireEvent`：设置页危险入口渲染 + 点击跳转断言 |
| R2 | render | jsdom 真实 `render(`：4 条说明 + 确认框 + 密码框 + 48px 按钮可见性/样式值 |
| R3 | render | `fireEvent` 提交：错字零请求 + 行内错误；匹配词发起 1 次请求 |
| R4 | render | `fireEvent`：40921/40922 明细渲染 + 两条真实跳转断言（`/my-leases`、`/order/:id`） |
| R5 | render | `fireEvent`：40923/42900/42300/40924/50000 逐码落位与按钮状态 |
| R6 | render | `fireEvent`：成功态清会话 + toast + 回首页调用计数 |
| R7 | static | weapp 构建产物结构断言（构建退出码 + `dist-weapp/**/*.wxml` 原生标签探针 + 页面 bundle 存在）；非 `render(` 形状，渲染门禁由 R1–R6 承担，属 D14 的 **Owner 豁免（UI static exemption）** |
| R8 | static | H5 构建退出码（薄壳 + `h5Pages` 登记是否可解析）；非 UI 行为行 |
| R9 | static | ESLint 退出码 + `no-undef` 命中数；源码结构断言 |
| R10 | static | 文档口径静态断言（`docs/spec/ui/ui.md`），非 UI 运行行 |

- `evidence_type: static` 两行（R7/R10）的豁免依据见 `## Decision Lock` D14（含 `Owner 豁免` / `UI static exemption` 字面量）。
- R7 不满足 `render(` 形状是**结构性**的：它的断言对象是构建产物（wxml/bundle），不是可渲染组件；若强行用 `render(` 代替会退化成「只证明组件可渲染」，丢失 weapp 可达性门禁（#2122 教训）。


## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 端点注册表 | `backend/main.go:745` | `userOptionalAuth.POST("/user/account/cancel", ...)`；`api-endpoint-check.sh --check` → `OK=1 UNKNOWN=0 TOTAL=1` |
| 端点行为与响应 | `backend/handlers/user_account_cancel.go:158-410` | 40921/40922 在频控与二次确认**之前**；40923 只在 IAM 401；40924 只在 IAM 403/404；502/500 两态文案不同 |
| 频控契约 | `backend/handlers/auth_attempt_throttle.go:361-378` | `429` + `42900` + `data.retry_after_seconds` + `Retry-After` |
| 锁定契约 | `backend/handlers/auth.go:356-388` | `423` + `42300` + `data.retry_after_seconds` |
| 契约文档 | `docs/spec/api/api.md:758-820`、`:885-892` | 与源码一致（含 429/423 两行） |
| 密码判定 | `backend/handlers/user_account_cancel.go:296-340` | 密码必填条件 = **无微信绑定**（`ResolveUserOpenid` 为空）；前端不可预知 → D2 采用「可选密码框 + 服务端 40002 兜底」 |
| `needs_credentials` 语义 | `backend/handlers/user_staff.go:2079`、`:2730-2737` | = `username=='' or username==phone`，**不能**用作密码框判据（正文该前提不成立，D3 记录） |
| 设置页与入口模式 | `frontend-mobile/src/pages/Setting.jsx`、`pages-weapp/setting/index.tsx` | 同一 jsx；`nav()` 白名单仅 `/content` |
| 路由与登记 | `App-H5.jsx:273`、`app.config.ts:3,64,127` | `/setting` 已登记；`h5Pages` 按需 |
| 共享契约 | `utils/buttonStyles.mjs`、`utils/money.js` | 48px 按钮契约；分↔元转换唯一入口 |
| 平台原语 | `platform/browser.js`、`platform/index.weapp.js` | `dialog.toast` / `navigation.resetToHome` / `getInputValue` 双端齐备 |
| 错误透出 | `services/api.js:486-529` | 非 2xx → `Error{code,data}`；`401 + 40104` → 返回 `[]` |
| 会话键 | `Profile.jsx:301-309`、`services/api.js:294-312` | 复用同一集合；`degradeToGuest` 不可用于主动注销 |
| 测试基座 | `vitest.config.js`、`scripts/page-smoke/{setup.js,mock-platform.js,bind-failure-2601.test.jsx}` | jsdom + `@testing-library` + 平台 mock 范式 |
| 产物探针 | 本地 `dist-weapp` 实测 | 排除 `base.wxml` 后无原生交互标签；Taro `<Button>` 走 base 模板 |

**差异核对与损坏输入拒绝**

- 正文第 2 条「密码框依据 `/users/me` 的 `needs_credentials`」**前提不成立**（事实 11）→ D3 以「可选密码框 + 服务端 40002 判定」替代；若实现时改用 `needs_credentials`，会让微信直登账户被强制要密码（错）且已设用户名未设密码的账户不显示密码框（错）。
- 正文未列 42900 / 42300 / 40924 / 40303 四码，评论 #3/#4/#5 与 `docs/spec/api/api.md` 已冻结 → R5 覆盖；缺任一字面量即判 FAIL。
- 40921 的 `status` 是**原始枚举值**，必须先经 `ORDER_STATUS_LABELS` 映射为中文再渲染；直接渲染原值 → `R4_ORDER_STATUS_CN` 变 0。
- 40922 的 `amount` 是**分**；`formatCents` 是唯一转换入口（内联 `/100` → `R4_BILL_AMOUNT_YUAN` 断言失效）。
- fixture 必须与真实响应同形：错误分支的 `data` 必须带 `orders` / `items` / `retry_after_seconds`，不得用 `{}`（否则断言恒真、失去意义）。
- **Rev 2 追加**：任何跨端跳转的 URL 必须先在 `App-H5.jsx` / `app.config.ts` 找到注册项再写进计划（本次 `/order?id=` 即为反例：未注册路由 → 空白页且无报错）；R4 以 MemoryRouter 桩路由 + 真实 `fireEvent.click` 断言到达，禁止只断言「按钮存在」。
- **Rev 2 追加**：UI 行若断言对象是构建产物（非组件渲染），必须同时在 `### Evidence Types` 标注 `static` 并在 Decision Lock 写明 `Owner 豁免`（P16 口径），不得只在断言文本里写 `evidence_type: static`（plan-lint 与 pre-ready P16 判据不同）。

**工具预检（light 边界）**

- 本轮只读命令：`gh issue view` / `git log` / `grep` / `sed` / `awk` / `ls` / `bash scripts/api-endpoint-check.sh --check`。
- `/work` 的重命令（`vitest` / `npm run build:h5` / `npm run build:weapp` / `npx eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算 → R2 只证明控件存在与 48px 内联样式值，不证明像素位置；weapp 真机视觉/真机点击不在本单（Out of Scope）。R7 只证明构建通过 + 产物无原生交互标签 + 页面 bundle 存在，不证明运行期文本。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 不新增独立结果页：成功 = `dialog.toast('账号已注销')` + `navigation.resetToHome()` + 清会话 | Architect | 正文第 4 条要求显式裁定；注销后 token 已失效，任何结果页都要在无会话下渲染，且无后续数据可展示 | 若 Owner 要求结果页 → 需新增页面/路由/登记并改 R6 与 Files，Developer 不得自行加 |
| **D2** 密码框**恒定渲染为可选**（占位「登录密码（微信登录账户可留空）」），服务端 `40002` 兜底 | Architect | 密码必填条件 = 无微信绑定（服务端 `ResolveUserOpenid`），前端无法预知；正文「依据 `needs_credentials`」前提不成立（事实 11） | 若要求「按账户状态显示/隐藏」→ 需 S1 暴露新只读字段（另立 Issue，本单 Out of Scope） |
| **D3** 正文「密码框依据 `/users/me` 的 `needs_credentials`」不采用 | Architect | `needsCredentialsSetup` 语义 = 缺用户名/用户名=手机号，与「有密码」无关；采用会产生两类误判 | 审计若坚持按原文实现 → 回 Architect 修订，且须先补后端字段 |
| **D4** 入口 = 设置页协议列表**之外**的独立危险区块，红色 `#ef4444`；`nav()` 白名单扩为两项 | Architect | #1840 入口分层（个人中心承载功能、设置页承载协议）与正文第 1 条「协议列表下方独立区块」 | 若要求并入协议卡片 → 改 R1 断言与 DOM 结构 |
| **D5** 提交按钮/金额/toast/回首页全部复用共享契约（`primaryButtonStyle` / `formatCents` / `dialog.toast` / `navigation.resetToHome`） | Architect | #2432 按钮高度 + `utils/money.js` 唯一转换入口；禁止 per-Issue pin | 自写 pin → R2/R4 断言失效且 weapp 高度漂移 |
| **D6** 阻断文案：40921/40922 明细**页面内展示**（不只用 toast），并提供「去处理订单」/「去处理账单」 | Architect | 正文第 3 条；`request()` 已透出 `data.orders` / `data.items`（事实 8） | 只弹 toast → R4 判红 |
| **D7** `docs/cases/h5-weapp-differences.md` 不新增 A 行 | Architect | 两端同一份 jsx、同一文案、同业务语义；仅剩通用导航机制差异（A3/A4 既有口径） | 若审计认为引入新差异 → 先补文档条目再实现（AGENTS 强制同步） |
| **D8** 40924 终态禁用无重试；40303 终态禁用；50000 可重试 | Architect | 契约语义互斥（不可重试 vs 可重试），评论 #3 明确 | 给 40924 重试 → R5 判红 |
| **D9** 42900 / 42300 都用**倒计时禁用**（秒数取 `data.retry_after_seconds`），不清空表单 | Architect | 评论 #4/#5 与 `api.md` §2.4.3/§2.4.4；与 40923「可立即重试」互斥 | 当密码错处理 → R5 判红 |
| **D10** 证据 10 行全部由 `scripts/verify-3169.sh` 生成（`source scripts/verify-lib.sh` + `verify_lib_finish 3169`），token 唯一源 = 本计划合同 | Architect | #3046 规则；新 runner 不得写入 `verify-runners-allowlist.txt` | 手写 token → P12 `MISS:`/`VALUE_MISMATCH:` 判红 |
| **D11** R10 为文档静态证据（`evidence_type: static`），Architect 豁免渲染要求；UI 运行期由 R1–R6 承担 | Architect | `verification-matrix` §2.1 rule 3 对文档行允许静态证据；渲染门禁由 R1–R6 的 `render(` 断言覆盖 | 若要求 R10 渲染证据 → 无法映射到生产入口，需拆行 |
| **D12** `WARN:CHECK_UNKNOWN_TAG status:todo` 登记不忽略 | Architect | 状态标签不派生检查模块（selector 输出） | 静默忽略 → 计划不完整 |
| **D13** 本单不再拆分 | Architect | 父单已完成 S1/S2 拆分；本单是「入口 + 页面 + 路由 + 登记 + 文档」的最小可验收闭环，再拆会把同一流程切成两个不可独立验收的 Issue（入口点击即失败） | 若坚持拆分 → 需重新定义 R1–R6 的可独立验收边界 |
| **D14** **Owner 豁免（UI static exemption）**：R7（weapp 构建产物探针）与 R10（`docs/spec/ui/ui.md` 文档口径）以 `evidence_type: static` 收口，不使用 `render(` / `fireEvent` / `screen` / `@testing-library` / `DOM` 形状 | Architect（R7/R10 的断言对象是构建产物与文档，不可映射到生产入口渲染；UI 运行期门禁由 R1–R6 的 jsdom `render(` 真实断言承担；与 `docs/evidence/3359/plan.md` D6 已通过的写法一致） | 若审计要求 R7/R10 也提供渲染证据 → 无法映射生产入口，须拆行或改判据（回 Architect，不得由 Developer 在实现期自行降级） |

## Out of Scope

- **后端零改动**：不改 `backend/**`（端点、响应、频控、锁定、文案均由 S1/#3214/#3270 冻结）；不新增 `/users/me` 字段（D2/D3，需另立 Issue）。
- **IAM 唯一性收口**：`external:HiJohns/beaconiam#530`（父单）。
- **员工侧批量删除入口**：仍走 PC 管理后台（正文 Out of Scope）。
- **注销结果页**：D1 裁定不新增。
- **weapp 真机视觉/真机点击验证**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 页面 bundle 存在。
- **`docs/cases/h5-weapp-differences.md` 变更**：D7 判定无新差异。
- **i18n 全量改造 / 统一 `t()`**：既有 `Setting.jsx` 未使用 `t()`，本单保持一致；i18n 扫描归独立 Issue。
- **`pages/setting/index` 补登记 `h5Pages`**：与注销无关的历史不一致，另立（本单只登记 `pages/account-cancel/index`）。
- **验收工具/规则零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**`、`frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/setup.js`、`mock-platform.js` 零 diff。

## Dependencies

- #3168
- #3214

## Files（变更文件清单）

- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/src/pages/account-cancel/index.tsx`
- `frontend-mobile/src/pages-weapp/account-cancel/index.tsx`
- `frontend-mobile/src/pages-weapp/account-cancel/index.config.ts`
- `frontend-mobile/src/pages/Setting.jsx`
- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/app.config.ts`
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`
- `scripts/verify-3169.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/3169/plan.md`
- `docs/evidence/3169/evidence.json`
- `docs/evidence/3169/pre-ready-3169.json`
- `docs/evidence/3169/R1-setting-entry.txt`
- `docs/evidence/3169/R2-page-render.txt`
- `docs/evidence/3169/R3-confirm-guard.txt`
- `docs/evidence/3169/R4-blockers.txt`
- `docs/evidence/3169/R5-error-branches.txt`
- `docs/evidence/3169/R6-success.txt`
- `docs/evidence/3169/R7-weapp-probe.txt`
- `docs/evidence/3169/R8-h5-build.txt`
- `docs/evidence/3169/R9-eslint.txt`
- `docs/evidence/3169/R10-ui-doc.txt`

### Workload

- Size: M
- Basis: **Rev 2 重估（未被冻结、首次 review 前）**：7 个产品源文件（1 新增页面 + 2 薄壳 + 1 页面配置 + 3 登记/路由）+ 1 个页面渲染用例 + 1 个证据 runner + 1 处文档；10 条证据行（6 行渲染/交互、weapp 构建+探针、H5 构建、ESLint、文档静态）；Rev 2 只新增 1 个 R4 token（`R4_BILL_JUMP`）+ 1 个 `### Evidence Types` 段 + 1 条 Decision Lock，未增加文件数与工作流数；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖
- Confidence: high

Model: DeepSeek V4.1 Flash 1017


