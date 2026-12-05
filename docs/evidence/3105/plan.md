## Accepted Plan (Rev 1)

Issue: #3105 — [Follow-up] `docs/spec/ui/ui.md` §2.6.2b 要求 `/checkout` 在 `id_verify_status=pending_review` 时显示审核中提示条，实现只 `return null`
Checks-Index: v1
Core Update: [Core Update Required] — 见 `## Core Update`（`docs/spec/ui/ui.md` §2.6.2b）

> **Architect 裁定摘要（只读核对：`origin/develop` @ `9467072002af`）**
>
> 1. **缺口已复现（内容锚定，非行号猜测）**
>    - `frontend-mobile/src/components/VerifyWarningBar.jsx:11` 的 `if (status === 'verified' || status === 'pending_review') return null` → `pending_review` 恒不渲染；
>    - H5 结算页两处消费点 `frontend-mobile/src/pages/Checkout.jsx:476`（单件）与 `:1136`（批量）只传 `status={user?.id_verify_status}`，因此 `pending_review` 下整块消失；
>    - 订单详情两处消费点 `frontend-mobile/src/pages/OrderDetail.jsx:490` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:455` 同样被组件短路；
>    - **额外缺口**：weapp 结算页 `frontend-mobile/src/pages-weapp/Checkout.jsx` 完全没有核身警告条（`grep -n VerifyWarningBar` = 0 命中；`SingleCheckout` 起于 `:87`、`BatchCheckout` 起于 `:821`，两处 `return (` 在 `:482` / `:1133`），故 weapp 端任何 `id_verify_status` 都无提示。Follow-up 正文明确要求「H5 + weapp」，且 `docs/cases/h5-weapp-differences.md` 未登记该差异 → 本单必须补齐（否则丢给用户的主渠道仍是旧行为）。
> 2. **规格权威 = `docs/spec/ui/ui.md` §2.6.2b（`:958-969`）**：`/checkout` + `pending_review` → 文案「实名认证审核中，请等待审核通过后再下单」+ 操作「查看审核状态」→ 编辑资料页（`:965`）；`/order/:id` + `pending_review` → 仅「实名认证审核中」、操作列为 `—`（`:967`）。Follow-up 正文的 `proposed_acceptance` 把两页写成同一形态（都带「查看审核状态」），与 `:967` 冲突；**以 core doc 为准**（Decision Lock D2），订单详情不新增按钮。
> 3. **唯一实现 = 共享组件 `VerifyWarningBar` + `surface` 入参**（`checkout`（默认）/ `order`），禁止在页面里各写一份提示条副本（AGENTS.md「先搜索类似实现 / 同业务域复用同一控件」）。这样 H5 两处消费点零改动（默认值即 checkout），只有订单详情两处需显式传 `surface="order"`。
> 4. **weapp 结算页复用同一组件**，不引入原生 HTML 标签：组件已只用 `View` / `Text`（`@tarojs/components`），weapp 构建产物探针口径不受影响；跳转沿用组件既有分支（`env.isMiniProgram` → `Taro.navigateTo('/pages-weapp/profile/edit/index')`，H5 → `navigate('/profile/edit')`）。
> 5. **文案唯一源 = 规格 + 组件常量**：本单一并消除既有「规格 1 句 vs 实现 3 句」漂移——实现自 #2040 起对 `none/uploaded/rejected` 分别给出阻断语义文案（「请先完成实名认证与证件上传后才能下单」/「实名认证审核中，审核通过后才能下单」/「实名核身审核未通过，请重新采集后下单」），而 `ui.md:964` 仍写单一旧句。本单把 §2.6.2b 更新为 as-built 三分行 + 标注两端适用范围（Core Update），使「文档 == 实现」可被 R4 静态断言守住。
> 6. **零后端 / 零 API / 零 DB / 零 migration**：`user_id_verify_status` 已由 `backend/handlers/order.go:642` 下发，`GET /api/users/me` 已下发 `id_verify_status`；本单只改前端展示层 + 规格文档 + 证据。
> 7. **证据 = jsdom 渲染级**（R1 H5 结算页、R2 weapp 结算页单品 + 批量、R3 订单详情两端），R4 为「文档 ↔ 源码文案」静态断言 + ESLint；不跑全量套件（Gate-Board #2450 波次承担）。

### 0. 现状判定（逐条，内容锚定）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/components/VerifyWarningBar.jsx` 首行守卫 `if (status === 'verified' \|\| status === 'pending_review') return null` | `pending_review` 与 `verified` 同被短路 | **本单改**：只短路 `verified`；`pending_review` 按 `surface` 渲染长/短文案 |
| 2 | 同一文件 `none/uploaded/rejected` 分支（`isRejected`/`status === 'uploaded'`/else 三句文案）与「去核身」按钮 | 已实现、文案固定 | **保持**（零改动；R1 的 `H5_REJECTED_BAR=1` 守护 #2837 渲染契约） |
| 3 | `frontend-mobile/src/pages/Checkout.jsx:476` / `:1136`（H5 单件 / 批量） | 传 `status` + `navigate`，无 `surface` | **本单不改**（默认 `surface='checkout'` 即规格要求） |
| 4 | `frontend-mobile/src/pages/OrderDetail.jsx:490` | 传 `status={order.user_id_verify_status}` + `navigate`，无 `surface` | **本单改**：追加 `surface="order"`（短文案、无按钮） |
| 5 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:455` | 同上（weapp 副本） | **本单改**：追加 `surface="order"` |
| 6 | `frontend-mobile/src/pages-weapp/Checkout.jsx`（`SingleCheckout` `:87` / `BatchCheckout` `:821`） | 无 `VerifyWarningBar`、全文件无「核身 / 实名」提示（仅 `:31` 的 40310 对话框） | **本单改**：两处结算主体各插入一次共享组件（默认 checkout 形态） |
| 7 | `docs/spec/ui/ui.md` §2.6.2b 表（`:958-969`） | `pending_review` 两行已写目标形态；`none/uploaded/rejected` 行仍为单一旧句「请先完成实名核身，以免影响发货」；未标注两端范围 | **本单改**（Core Update）：`none/uploaded/rejected` 拆为 as-built 三行、`pending_review` 两行保持原义、表头下补「H5 `/checkout` + weapp 结算页共用 `VerifyWarningBar`」说明 |
| 8 | `frontend-mobile/scripts/page-smoke/verify-warning-bar-2837.test.jsx` | 只断言 `rejected` 与默认态边框/底色/文案 | **保持**（不修改；R1 用同形态断言 `rejected` 仍为红条 + 「重新采集」） |
| 9 | `docs/cases/id-photos.md:392`（#3103 落地口径） | 已写「`pending_review` → 审核中提示按 `docs/spec/ui/ui.md` §2.6.2b 呈现」 | **保持**（本单实现后该句成立，零改动） |
| 10 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:358` / `src/pages/FaceVerify.jsx:566` | 各有既存「⚠️ 实名认证审核中」提示 | **保持**（「查看审核状态」的落点，本单不改） |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 规格：`docs/spec/ui/ui.md` §2.6.2b（`:958-969`，本单改后即 as-built 真值）；
  2. 状态语义：`docs/cases/id-photos.md`（五态 `none/uploaded/pending_review/verified/rejected`，`pending_review` = 自拍已提交待人工审核，可浏览不可下单，#3004/#3005/#3103）；
  3. 数据来源：`GET /api/users/me` 的 `id_verify_status`（结算页）与 `GET /api/orders/:id` 的 `user_id_verify_status`（订单详情，`backend/handlers/order.go:642`）；
  4. 渲染宿主：`frontend-mobile/src/components/VerifyWarningBar.jsx`（3 处 import、4 处消费：H5 checkout ×2、H5 order ×1、weapp order ×1；weapp checkout 本单新增 ×2）；
  5. 测试设施：`frontend-mobile/vitest.config.js`（`include: scripts/page-smoke/**/*.test.jsx`，`@tarojs/components → src/taro-shim.js`，`@tarojs/taro → scripts/page-smoke/taro-stub.js`）+ `mock-platform.js`（`fixtures.user.id_verify_status='verified'`、`fixtures.order` 无 `user_id_verify_status`）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect / HOLD）**
  1. `grep -c "status === 'verified' || status === 'pending_review'" frontend-mobile/src/components/VerifyWarningBar.jsx` = 1（修前短路形态仍在）；
  2. `grep -c "VerifyWarningBar" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0（weapp 结算页仍无该组件）；
  3. `grep -c "VerifyWarningBar status={order.user_id_verify_status}" frontend-mobile/src/pages/OrderDetail.jsx frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 两个文件各 1（均无 `surface`）；
  4. `grep -c "getMenuButtonBoundingClientRect" frontend-mobile/src/components/VerifyWarningBar.jsx` = 0（组件不依赖导航栏布局）；
  5. `test ! -f scripts/verify-3105.sh` 且 `test ! -f frontend-mobile/scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx`（修前不存在）；
  6. `grep -c "pending_review" docs/spec/ui/ui.md` 的非零命中包含 `:965` 与 `:967` 两行（规格前置仍在）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 状态为空串 / `undefined` → 不得渲染任何条（`VerifyWarningBar` 的 `!status` 分支只服务 none，必须由页面传 `user?.id_verify_status || ''`；空串不得被当成 `none` 之外的第三态）；
  2. `verified` → 必须零渲染（含 `pending_review` 文案与按钮都不出现）；
  3. 订单已发货（`shipped` 等）→ 页面门控必须继续拦住（`status === 'paid' || status === 'pending_shipment'` 不改），不得因本单把待发货门控放宽；
  4. 订单详情的 `pending_review` 必须**不**出现 checkout 长文案与「查看审核状态」（`ui.md:967` 操作列为 `—`）；
  5. weapp 端 `env.isMiniProgram=true` 时点击按钮必须走 `Taro.navigateTo('/pages-weapp/profile/edit/index')`，不得落 `navigate()` 短路径（AGENTS.md「weapp 裸短路径静默失败」禁令）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom ≠ 真机 wxml**：R1–R3 断言的是 jsdom 渲染出的 DOM 文本/可点元素，不是微信真机观感；本单不新增原生 HTML 交互标签（沿用 `View`/`Text`），真机像素观感由 Owner 在预体验版回评（Out of Scope）。
  2. **`taro-shim` 把 `Text` 映射为 `span`**：因此 jsdom 无法区分 weapp `<text>` 与 H5 `<span>`；R2 的「可点」证据是 `onClick` 处理器实际触发导航（`Taro.navigateTo` spy 被调用），不是标签名断言。
  3. **`env.isMiniProgram` 在 vitest 中恒 false**（`src/platform/index.js` 静态导出 `browser`）：R2 用 `Object.defineProperty(env, 'isMiniProgram', { get, configurable })` 逐用例切换（沿用 `face-verify-exit-3006.test.jsx:23` 手法），不改产品代码。
  4. **上游状态可能缺失**：后端若未下发 `user_id_verify_status`（老订单/字段缺失）则订单详情不渲染（既有门控 `&& order.user_id_verify_status`），本单不改变该 fail-safe。
  5. **selector 告警登记**：`select-checks.sh` 本次返回 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag` 5 个模块；被 cap 丢弃的模块（`frontend-ui-interaction-check`、`render-smoke-check`、`ux-walkthrough`、`core-doc-check`、`i18n-scan`、`presentation-contract`、`rich-content-check`、`diag-feasibility`、`fn-contract-check`）以 `SKIP:CHECK_NOT_SELECTED <module>` 登记，并按内联最小步骤执行（render 级证据、核心文档一致性、H5↔weapp 同步），不静默忽略。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `VerifyWarningBar` 对 `status === 'pending_review'` 的渲染 | 恒 `return null` | **翻转**：`checkout` 形态渲染长文案 + 「查看审核状态」；`order` 形态渲染短文案、无按钮 | `ui.md:965/967` + Issue 主体 |
| F2 | weapp 结算页核身提示 | 无任何提示（任何状态） | **翻转**：`pending_review` 长文案 + 按钮；`none/uploaded/rejected` 沿用组件既有文案 + 「去核身」 | Follow-up「H5 + weapp」；`h5-weapp-differences.md` 无此豁免条目 |
| F3 | 订单详情 `pending_review` | 无提示 | **翻转**：短文案「实名认证审核中」 | `ui.md:967` |
| F4 | `none/uploaded/rejected` 文案 | 三句阻断语义文案（#2040） | **保持**（本单零改动；文档改为 as-built） | #2040 已接受改判，勿翻转 |
| F5 | `verified` 无警告 | `return null` | **保持** | `ui.md:969` |
| F6 | 订单详情展示门控（`paid` / `pending_shipment`） | 已发货不展示 | **保持**（本单不动该条件） | `ui.md:968` |
| F7 | `verify-warning-bar-2837.test.jsx`（rejected 边框/底色/文案） | 绿 | **保持**（文件零改动；R1 复用同形态断言） | 验收规则不得随实现一起改 |
| F8 | `docs/spec/ui/ui.md:964` 的单一旧文案 | 「请先完成实名核身，以免影响发货」 | **翻转（文档侧）**：拆为 as-built 三分行 | §2 F4 + Core Update |

- **被翻转的既有产品断言清单**：**无测试断言**。`grep -rn "pending_review" frontend-mobile/scripts/page-smoke` 命中仅 `face-verify-exit-3006.test.jsx`（核身页出口）与 `identity-browse-3004.test.jsx`（`useIdentityGuard` 五态），均不断言结算页/订单详情警告条 → 本单不修改任何既有测试文件（R1 的 `H5_REJECTED_BAR=1`、`R3` 的已发货负例即回归守卫）。
- **必须保持的跨单语义**：`none/uploaded/rejected` 文案与「去核身」跳转（#2040/#1920）；`verified` 无条；`40310` 拦截与暂存对话框（#3004/#3005）——本单零接触。

### 3. 变更点（逐项，含验证方式）

- **B1 组件（`frontend-mobile/src/components/VerifyWarningBar.jsx`）**
  1. 首行守卫改为只短路 `verified`：`if (status === 'verified') return null`；
  2. 新增模块级常量（文案唯一源）：`PENDING_REVIEW_TEXT = '实名认证审核中，请等待审核通过后再下单'`、`PENDING_REVIEW_SHORT_TEXT = '实名认证审核中'`、`PENDING_REVIEW_ACTION = '查看审核状态'`；
  3. 新增 `surface = 'checkout'` 入参；`pending_review` 分支：`surface === 'checkout'` → 长文案 + 可点「查看审核状态」；否则（`order`）→ 短文案、无按钮；配色沿用警告黄（`#fffbeb` / `#fde68a` / 文字 `#92400e`）；
  4. 跳转复用同一目标：`env.isMiniProgram` → `Taro.navigateTo({ url: '/pages-weapp/profile/edit/index' })`；否则 `navigate && navigate('/profile/edit')`（与既有 `goVerify` 完全一致，抽为同一函数 `goProfileEdit`，禁止两份跳转实现）；
  5. 既有 `none/uploaded/rejected` 分支与其样式**逐字保持**。
  验证：R1（H5）、R2（weapp）、R3（order 形态）。
- **B2 weapp 结算页（`frontend-mobile/src/pages-weapp/Checkout.jsx`）**
  1. 顶部 `import VerifyWarningBar from '../components/VerifyWarningBar'`；
  2. `SingleCheckout`：在 `:484` 的外层 padding 容器内、`租赁乐器` 卡片**之前**插入 `<VerifyWarningBar status={user?.id_verify_status \|\| ''} />`；
  3. `BatchCheckout`：在 `:1135` 的 `ScrollView` 内、应付合计卡片**之前**插入同样的 `<View style={{ padding: '12px 16px 0' }}><VerifyWarningBar status={user?.id_verify_status \|\| ''} /></View>`；
  4. 不传 `navigate`（weapp 由组件内 `env.isMiniProgram` 分支负责跳转）。
  验证：R2（单品 + 批量两形态）。
- **B3 H5 订单详情（`frontend-mobile/src/pages/OrderDetail.jsx:490`）**：追加 `surface="order"`。
  验证：R3。
- **B4 weapp 订单详情（`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:455`）**：追加 `surface="order"`。
  验证：R3。
- **B5 规格（`docs/spec/ui/ui.md` §2.6.2b）**：见 `## Core Update`。
  验证：R4。
- **B6 渲染用例（新增 `frontend-mobile/scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx`）**
  - R1 describe：`render(` H5 `src/pages/Checkout`（`/checkout?id=inst-1` + `LocationProbe`），`/users/me` 桩 `id_verify_status='pending_review'`（`role:'USER'` + 顾客 token）；`screen` 断言长文案与「查看审核状态」；`fireEvent.click` 后 `pathname === '/profile/edit'`；同条内断言「去核身」不出现；另两个用例：`verified` → 零条、`rejected` → 红条 + 「重新采集」（#2837 回归）。
  - R2 describe：weapp `src/pages-weapp/Checkout` 单品（`?id=inst-1`）与批量（无 id + `cart_user-1`，`setup.js` 已 seed）各渲染一次，`env.isMiniProgram=true`；`vi.spyOn(Taro,'navigateTo')` 断言点击后调用 `{ url: '/pages-weapp/profile/edit/index' }`；另加 `uploaded` 用例断言既有文案（证明条不是 pending-only 特例）。
  - R3 describe：H5 `src/pages/OrderDetail`（`/order/order-1`）与 weapp `src/pages-weapp/order-detail`（`/weapp-order-detail?id=order-1`），订单桩 `status='paid'` + `user_id_verify_status='pending_review'` → 短文案存在、checkout 长文案与按钮均不存在；`status='shipped'` → 零条。
  - 全部 token 走 `process.stdout.write('NAME=value')`（`setup.js` 已 mock `console.log`），并含「修前形态自证」用例（`PREFIX_RED`：按修前规则 `pending_review → null` 渲染同名组件的朴素副本必须无文案 → 证明断言具备判别力）。
  验证：R1/R2/R3。
- **B7 证据执行器（新增 `scripts/verify-3105.sh`）**：`source scripts/verify-lib.sh`，`r1..r4` 各产出一份 artifact（首行 `verify_lib_provenance 3105`，末行 `verify_lib_finish 3105` 对账）；vitest 与 ESLint 经 `~/.config/opencode/scripts/heavy-run.sh` 持 host 锁；`r4` 用 `grep`/`sed` 做文档↔源码静态断言。验证：R1–R4 的命令列。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 结算页 `pending_review` 提示条：长文案 + 「查看审核状态」可点并跳 `/profile/edit`；不出现「去核身」；`verified` 零条；`rejected` 仍为既有红条（#2837 回归） | `frontend-mobile/src/components/VerifyWarningBar.jsx`、`frontend-mobile/scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx` | H5 `/checkout?id=inst-1`（jsdom `render(` + `screen` + `fireEvent`） | `id_verify_status ∈ {pending_review, verified, rejected}` | H5（`@tarojs/components` → `taro-shim`） | 长文案出现且按钮可点后 `pathname=/profile/edit`；「去核身」不出现；verified 无条；rejected 文案含「重新采集」 | `docs/evidence/3105/R1-h5-checkout.txt` |
| R2 weapp 结算页两形态（单品 + 批量）`pending_review` 提示条：同一文案 + 「查看审核状态」→ `Taro.navigateTo('/pages-weapp/profile/edit/index')`；`uploaded` 仍走既有文案 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/VerifyWarningBar.jsx`、`frontend-mobile/scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx` | weapp 结算页 `src/pages-weapp/Checkout.jsx`（`SingleCheckout` / `BatchCheckout`，jsdom `render(` + `screen`） | `id_verify_status ∈ {pending_review, uploaded}` | weapp 源实现（`env.isMiniProgram=true`） | 两形态各出现长文案与按钮；点击调用 `Taro.navigateTo` 且 URL 为完整 `/pages-weapp/profile/edit/index`；uploaded 出现「审核通过后才能下单」 | `docs/evidence/3105/R2-weapp-checkout.txt` |
| R3 订单详情两端 `pending_review`：仅短文案「实名认证审核中」，无「查看审核状态」、无 checkout 长文案；已发货状态零条 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/components/VerifyWarningBar.jsx` | H5 `/order/order-1` 与 weapp `/weapp-order-detail?id=order-1`（jsdom `render(` + `screen`） | `status='paid'` + `pending_review`；`status='shipped'` + `pending_review` | H5 + weapp | 短文案出现、长文案与按钮不存在；shipped 零条 | `docs/evidence/3105/R3-order-detail.txt` |
| R4 文档口径与源码文案一致（静态结构断言）+ 变更文件 lint：`ui.md` §2.6.2b 记录 checkout 长文案/「查看审核状态」、order 短文案/`—`、三态 as-built 文案与两端范围；组件源码含同一组字符串且不再对 `pending_review` 早退 | `docs/spec/ui/ui.md`、`frontend-mobile/src/components/VerifyWarningBar.jsx`、`scripts/verify-3105.sh` | `bash scripts/verify-3105.sh r4` | 修后 HEAD（干净树） | 仓库（文档 + 源码静态断言 + ESLint） | 5 条文档 token + 2 条源码 token 均命中；`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | `docs/evidence/3105/R4-doc-lint.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 顾客 token（`customerToken()`）+ `/users/me` 桩 `{...fixtures.user, role:'USER', oid:'', tid:'', id_verify_status:'pending_review'}`；`fixtures.instrument` 走 `?id=inst-1`；同文件另两组分别 `verified` / `rejected` | `render(` `frontend-mobile/src/pages/Checkout.jsx`（H5 路由 `/checkout`，`MemoryRouter` + `LocationProbe`） | `docs/evidence/3105/R1-h5-checkout.txt` | 长文案「实名认证审核中，请等待审核通过后再下单」出现；`screen` 可见「查看审核状态」；`fireEvent.click` 后 `pathname=/profile/edit`；该条内不含「去核身」；`verified` 零条；`rejected` 含「重新采集」且按钮为「去核身」；渲染期无 fatal console 错误 | 组件仍对 `pending_review` 早退 → `H5_PENDING_BAR` 变 0；只加文案不加按钮 → `H5_PENDING_ACTION` 变 0；按钮调 `navigate` 到错路径 → `H5_PENDING_NAV` 变 0；把 `pending_review` 当 rejected → `H5_PENDING_GOVERIFY_ABSENT` 变 0；对 `verified` 也渲染 → `H5_VERIFIED_BAR` 变 1 |
| R2 | 顾客 token + `/users/me` 桩 `pending_review`（另 `uploaded` 一组）；`env.isMiniProgram=true`；批量态依赖 `setup.js` seed 的 `cart_user-1`（`fixtures.cartItem`） | `render(` `frontend-mobile/src/pages-weapp/Checkout.jsx`（`SingleCheckout` `/weapp-checkout?id=inst-1`；`BatchCheckout` `/weapp-checkout`） | `docs/evidence/3105/R2-weapp-checkout.txt` | 单品与批量各出现长文案 + 「查看审核状态」；`Taro.navigateTo` 被调用且参数字面量为 `/pages-weapp/profile/edit/index`；`uploaded` 出现「实名认证审核中，审核通过后才能下单」；渲染期无 fatal console 错误 | 只在 H5 补而未改 weapp → `WEAPP_SINGLE_BAR` 与 `WEAPP_BATCH_BAR` 变 0；weapp 用短路径 `/pages/profile/edit/index` → `WEAPP_PENDING_NAV` 变 0；按钮缺失 → `WEAPP_PENDING_ACTION` 变 0；把 `uploaded` 也换成 pending 文案 → `WEAPP_UPLOADED_BAR` 变 0 |
| R3 | 顾客 token + `/orders/order-1` 桩 `{...fixtures.order, status:'paid', user_id_verify_status:'pending_review'}`（另一组 `status:'shipped'`）；weapp 侧 `window.history.replaceState` 提供 `?id=order-1` | `render(` `frontend-mobile/src/pages/OrderDetail.jsx`（H5 `/order/order-1`）与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`（`/weapp-order-detail?id=order-1`） | `docs/evidence/3105/R3-order-detail.txt` | 两端各出现「实名认证审核中」；两端均不含「请等待审核通过后再下单」；两端均无「查看审核状态」；`shipped` 两端零条；渲染期无 fatal console 错误 | 订单详情误用 checkout 形态 → `ORDER_NO_LONG_TEXT` 或 `ORDER_ACTION_ABSENT` 变 0；漏改 weapp 副本 → `ORDER_WEAPP_BAR` 变 0；放宽已发货门控 → `ORDER_SHIPPED_BAR` 变 1 |
| R4 | 修后 `docs/spec/ui/ui.md` §2.6.2b 表 + `frontend-mobile/src/components/VerifyWarningBar.jsx` + 4 个改动前端文件 | `bash scripts/verify-3105.sh r4`（`grep`/`sed` 静态断言 + `heavy-run` 包裹的 ESLint） | `docs/evidence/3105/R4-doc-lint.txt` | 文档：checkout 行含长文案与「查看审核状态」；order 行含短文案与 `—`；三态 as-built 文案各命中；表头下含两端范围句；源码：长/短/按钮标签三串命中，且不再存在 `'verified' \|\| status === 'pending_review'` 早退；`ESLINT_EXIT=0`；`LINT_NO_UNDEF=0` | 只改代码不改文档 → `DOC_CHECKOUT_PENDING_ROW` 变 0；文档仍写单一旧句 → `DOC_THREE_STATES` 变 0；源码文案与文档不一致（改字稿） → `SRC_PENDING_TEXT_MATCH` 变 0；仍保留 pending 早退 → `SRC_PENDING_NOT_NULL` 变 0；ESLint 报 `no-undef` → `LINT_NO_UNDEF` 大于 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3105`）；`dirty=true` 视为证据无效，须在 fix commit 后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 末行由 `verify_lib_finish 3105` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先按 `r1 → r2 → r3 → r4` 各跑一次落盘，再重跑一遍即全绿；中间态出现 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：H5 结算页行为只由 R1 承担；weapp 结算页只由 R2；订单详情两端只由 R3；文档↔源码一致与 lint 只由 R4。禁止用「构建通过」「源码 grep 到文案」替代 R1–R3 的 `render(` 证据，也禁止用 R1 的 H5 结果代替 R2 的 weapp 结果。
- **用户面语义**：R1–R3 断言的是用户可见文本与可点控件（长/短文案、「查看审核状态」、「去核身」），不是 `className`/实现细节。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 波次承担）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(` + `screen` + `fireEvent`（H5 结算页） |
| R2 | render | jsdom `render(` + `screen` + `fireEvent`（weapp 结算页两形态） |
| R3 | render | jsdom `render(` + `screen`（订单详情 H5 + weapp） |
| R4 | static | 文档口径 + 源码字符串静态结构断言 + ESLint 退出码（非 UI 行） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3105.sh r1 > docs/evidence/3105/R1-h5-checkout.txt` | `docs/evidence/3105/R1-h5-checkout.txt` | exit 0；首行 provenance；vitest `render(` + `screen` 用例通过；含 `H5_PENDING_BAR=1`、`H5_PENDING_TEXT=1`、`H5_PENDING_ACTION=1`、`H5_PENDING_NAV=1`、`H5_PENDING_GOVERIFY_ABSENT=1`、`H5_VERIFIED_BAR=0`、`H5_REJECTED_BAR=1`、`H5_PREFIX_RED=1`、`H5_RENDER_ERRORS=0`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 组件仍对 `pending_review` 早退 → `H5_PENDING_BAR` 变 0；缺按钮 → `H5_PENDING_ACTION` 变 0；跳错路径 → `H5_PENDING_NAV` 变 0；pending 混入「去核身」→ `H5_PENDING_GOVERIFY_ABSENT` 变 0；verified 也渲染 → `H5_VERIFIED_BAR` 变 1；rejected 样式/文案被改坏 → `H5_REJECTED_BAR` 变 0；自证用例失去判别力 → `H5_PREFIX_RED` 变 0；渲染抛错 → `H5_RENDER_ERRORS` 大于 0 | dev |
| R2 | `bash scripts/verify-3105.sh r2 > docs/evidence/3105/R2-weapp-checkout.txt` | `docs/evidence/3105/R2-weapp-checkout.txt` | exit 0；首行 provenance；vitest `render(` + `screen` 用例通过；含 `WEAPP_SINGLE_BAR=1`、`WEAPP_BATCH_BAR=1`、`WEAPP_PENDING_TEXT=1`、`WEAPP_PENDING_ACTION=1`、`WEAPP_PENDING_NAV=1`、`WEAPP_UPLOADED_BAR=1`、`WEAPP_PREFIX_RED=1`、`WEAPP_RENDER_ERRORS=0`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 只改 H5 未改 weapp → `WEAPP_SINGLE_BAR` 或 `WEAPP_BATCH_BAR` 变 0；weapp 用短路径 → `WEAPP_PENDING_NAV` 变 0；缺按钮 → `WEAPP_PENDING_ACTION` 变 0；uploaded 文案被换成 pending 文案 → `WEAPP_UPLOADED_BAR` 变 0；自证用例失去判别力 → `WEAPP_PREFIX_RED` 变 0；渲染抛错 → `WEAPP_RENDER_ERRORS` 大于 0 | dev |
| R3 | `bash scripts/verify-3105.sh r3 > docs/evidence/3105/R3-order-detail.txt` | `docs/evidence/3105/R3-order-detail.txt` | exit 0；首行 provenance；vitest `render(` + `screen` 用例通过；含 `ORDER_H5_BAR=1`、`ORDER_WEAPP_BAR=1`、`ORDER_SHORT_TEXT=1`、`ORDER_NO_LONG_TEXT=1`、`ORDER_ACTION_ABSENT=1`、`ORDER_SHIPPED_BAR=0`、`ORDER_RENDER_ERRORS=0`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | 订单详情误用 checkout 形态 → `ORDER_NO_LONG_TEXT` 变 0 或 `ORDER_ACTION_ABSENT` 变 0；漏改 weapp 副本 → `ORDER_WEAPP_BAR` 变 0；放宽已发货门控 → `ORDER_SHIPPED_BAR` 变 1；短文案被替换 → `ORDER_SHORT_TEXT` 变 0；渲染抛错 → `ORDER_RENDER_ERRORS` 大于 0 | dev |
| R4 | `bash scripts/verify-3105.sh r4 > docs/evidence/3105/R4-doc-lint.txt` | `docs/evidence/3105/R4-doc-lint.txt` | exit 0；首行 provenance；静态结构断言命中；含 `DOC_CHECKOUT_PENDING_ROW=1`、`DOC_PENDING_ACTION=1`、`DOC_ORDER_PENDING_ROW=1`、`DOC_THREE_STATES=1`、`DOC_BOTH_PLATFORMS=1`、`SRC_PENDING_TEXT_MATCH=1`、`SRC_PENDING_NOT_NULL=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 文档未写 checkout 长文案行 → `DOC_CHECKOUT_PENDING_ROW` 变 0；缺「查看审核状态」→ `DOC_PENDING_ACTION` 变 0；order 行缺短文案或 `—` → `DOC_ORDER_PENDING_ROW` 变 0；三态文案未记录 → `DOC_THREE_STATES` 变 0；未标注两端范围 → `DOC_BOTH_PLATFORMS` 变 0；源码文案与文档不一致 → `SRC_PENDING_TEXT_MATCH` 变 0；仍保留 pending 早退 → `SRC_PENDING_NOT_NULL` 变 0；ESLint 报 `no-undef` → `LINT_NO_UNDEF` 大于 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3105/R1-h5-checkout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3105/R2-weapp-checkout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3105/R3-order-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3105/R4-doc-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3105/pre-ready-3105.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3105/evidence.json`：`schema_version=1`、`issue=3105`、`build`/`commit`/`dirty=false`；每行 `command`/`assert`/`expected`/`negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`（selector 本次返回的 5 个模块）。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|---|
| D1 | **规格唯一权威 = `docs/spec/ui/ui.md` §2.6.2b**：`/checkout` 长文案 + 「查看审核状态」→ 编辑资料页；`/order/:id` 短文案 + 操作 `—` | Architect | 本计划接受即锁定 | 若按 Follow-up 正文把两页做成同一形态，会与 `ui.md:967` 直接冲突并制造第二套口径（`E_SEMANTICS_AUTHORITY`）；R3 的 `ORDER_ACTION_ABSENT=1` 守护 |
| D2 | **Follow-up 正文与规格的冲突以规格为准**：`proposed_acceptance` 写「`/checkout` 与 `/order/:id` … + 「查看审核状态」控件」，与 `ui.md:967`（订单详情操作列 `—`）矛盾；按 core doc 实现，正文的「两页同形态」不采纳 | Architect（Owner 复核） | 本计划接受即锁定 | 若 Owner 要求订单详情也带按钮 → 先改 `ui.md:967`（新 Issue），再在本单或 follow-up 实现；本单不得先斩后奏 |
| D3 | **唯一实现 = 共享组件 + `surface` 入参**（`checkout`(默认) / `order`）；H5 结算页两处消费点零改动；weapp 结算页复用同一组件，禁止页面内自带提示条副本 | Architect | 本计划接受即锁定 | 各页自写一份会再次产生 #3103 类规格漂移；R2 的 `WEAPP_*_BAR=1` 与 R4 的 `SRC_PENDING_TEXT_MATCH=1` 守护 |
| D4 | **`none/uploaded/rejected` 文案保持 #2040 的 as-built 三句**，同时把 `ui.md:964` 更新为三分行（不翻转产品行为，只消除文档漂移） | #2040 已接受改判 + Architect | 本计划接受即锁定 | 若把实现改成 `ui.md:964` 旧单句，等于撤销 #2040 的「文案对齐阻断语义」判断且无 Owner 决策；R1 的 `H5_REJECTED_BAR=1` 与 R4 的 `DOC_THREE_STATES=1` 守护 |
| D5 | **口径唯一权威标注**：`target_semantics` = 本计划 §2 F1–F3 + `ui.md` §2.6.2b 表；`historical_baseline` = 修前「`pending_review` 恒 `return null`」与「weapp 结算页无条」，只作为被翻转记录，不参与正向断言 | Architect | 本计划接受即锁定 | 两套口径混用 → `E_SEMANTICS_AUTHORITY` |
| D6 | **不跑全量套件**（#2651）：行级只跑 `bash scripts/verify-3105.sh r1..r4` + 定向 ESLint；全量 `npm run smoke` / `go test ./...` 由 Gate-Board #2450 波次承担（`Gate Scope: local` + `Gate-Board: #2450`） | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch`（已核对：OPEN / `type:batch`） | 看板关闭/换波时 `/work` 需重新绑定，否则 `E_GATE_SCOPE_UNBOUND` |
| D7 | **UI static exemption**：R4 的断言对象是文档与源码字符串（`evidence_type: static`），不适用 `render(` 形状要求；本豁免由 Architect 在计划中显式给出（Owner 复核）。R1–R3 仍是行为级 `render(` 证据 | Architect + Owner 复核 | 本计划接受即锁定 | 若 R4 被按 UI 行判红，等价于要求对文档做渲染断言（不可能）；R1–R3 不受影响 |
| D8 | **H5 ↔ weapp 不新增可接受差异**：两端消费同一 `VerifyWarningBar`，weapp 结算页由「无条」变为「有条」；不新增 `docs/cases/h5-weapp-differences.md` 条目 | Architect | 本计划接受即锁定 | 若实现中出现两端文案/形态差异，必须先更新该权威清单再继续（AGENTS.md 强制同步要求） |
| D9 | **不引入原生 HTML 交互/媒体标签**：`pending_review` 分支只用 `View` / `Text` / `onClick`，与既有分支同构 | Architect | 本计划接受即锁定 | weapp 端控件不渲染即核心流程不可达（AGENTS.md 硬红线）；R2 的可点证据是实际调用 `Taro.navigateTo` |

## Out of Scope

- **核身页（`FaceVerify`）与编辑资料页（`EditProfile`）的状态展示**：`pending_review` 的黄色「审核中」提示已存在（`src/pages/FaceVerify.jsx:566`、`src/pages-weapp/profile/edit/EditProfile.jsx:358`），本单只把「查看审核状态」指过去，不改落点页面。
- **`none/uploaded/rejected` 的文案改判**：保持 #2040 as-built（D4），本单只把文档更新为三分行。
- **提交按钮禁用/门控语义**：`pending_review` 仍可点提交、由后端 `40310` 拦截（#3004/#3005），本单不加 disable。
- **员工/管理员提醒**：发货页 `ShippingInterface` 的核身置灰、待发货列表角标（§2.6.2d）不在本单。
- **PC 管理后台**：`frontend-pc` 的实名审核队列/用户详情不在本单（Issue 只涉及移动端 H5 + weapp）。
- **微信真机像素观感**：R1–R3 是 jsdom 渲染证据；真机（预体验版）视觉确认由 Owner 回评，不写成已完成。
- **全量 `npm run smoke` / `go test ./...` / `go build ./...`**：由 Gate-Board #2450 波次承担（D6）。
- **`docs/cases/h5-weapp-differences.md`**：不新增条目（本单消除而非新增差异，D8）。
- **DB 结构/迁移/数据回填/后端接口**：无（纯展示层 + 文档）。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.6.2b（`:958-969`）表：`/checkout` 的 `none/uploaded/rejected` 合写为一行「请先完成实名核身，以免影响发货」；`pending_review` 两行已写目标形态；表内未标注 H5 / weapp 范围，也未说明两端共用哪个组件 | ①`none/uploaded/rejected` 拆为三行，逐行记录 as-built 文案（`none`「请先完成实名认证与证件上传后才能下单」、`uploaded`「实名认证审核中，审核通过后才能下单」、`rejected`「实名核身审核未通过，请重新采集后下单」），操作统一「去核身」→ 编辑资料页；②`pending_review` 两行保持原义（checkout 长文案 +「查看审核状态」；order 短文案 + `—`），并显式标注该行由 #3105 实现；③表头下补一句：两端共用 `frontend-mobile/src/components/VerifyWarningBar.jsx`（`surface='checkout'` / `'order'`），weapp 结算页（`pages-weapp/checkout`）与 H5 `/checkout` 同文案同操作 | 本单把 `pending_review` 实现补齐后，该节必须同时收口两件事：一是登记 pending 行的实现归属（Follow-up 要求「择一留痕」），二是消除既有「规格 1 句 vs 实现 3 句」漂移（否则下一次审计会以同一理由再立 Follow-up）。文档是两端共同的唯一口径，不写会继续分叉 |

## Dependencies

- 无

### Files（变更文件清单）

- `frontend-mobile/src/components/VerifyWarningBar.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `docs/spec/ui/ui.md`
- `frontend-mobile/scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx`
- `scripts/verify-3105.sh`
- `docs/evidence/3105/plan.md`
- `docs/evidence/3105/R1-h5-checkout.txt`
- `docs/evidence/3105/R2-weapp-checkout.txt`
- `docs/evidence/3105/R3-order-detail.txt`
- `docs/evidence/3105/R4-doc-lint.txt`
- `docs/evidence/3105/evidence.json`
- `docs/evidence/3105/work-summary.md`
- `docs/evidence/3105/changed-files.txt`
- `docs/evidence/3105/pre-ready-3105.json`

只读引用（本单**不修改**，仅被矩阵行引用为输入/守卫对象）：

- `frontend-mobile/src/pages/Checkout.jsx`（H5 结算页两处消费点，默认 `surface='checkout'`，本单零改动）
- `frontend-mobile/scripts/page-smoke/verify-warning-bar-2837.test.jsx`（#2837 既有渲染用例，保持绿）
- `frontend-mobile/scripts/page-smoke/setup.js` / `fixtures.js` / `mock-platform.js` / `taro-stub.js`（渲染证据设施，本单不改）
- `docs/cases/id-photos.md`（`:392` 已写 pending 呈现口径，本单不改）
- `docs/cases/h5-weapp-differences.md`（本单不新增条目）
- `backend/handlers/order.go:642`（`user_id_verify_status` 下发口径，本单不改）

### Workload

- Size: M
- Basis: 5 个实现/文档文件（组件 1 + 页面 3 + 规格 1）+ 1 个新增渲染用例 + 1 个证据执行器 + 4 条证据行；零后端、零 API、零 DB、零 migration、零新依赖
- Confidence: high（组件已有 3 处消费点与既有 `goVerify` 跳转分支可复用；`ui.md` 两行已给出目标文案；`render(` 证据沿用 `scripts/page-smoke` + `mock-platform` 既有设施；weapp 结算页缺条已由 `grep` 实证）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3105.sh r1` / `r2` / `r3` / `r4`（各产出一份 artifact，由 `verify_lib_finish 3105` 逐行对账；首次按 r1→r4 顺序落盘后重跑即全绿）
- 语料一致性：`bash scripts/contract-tokens.sh --plan docs/evidence/3105/plan.md --issue 3105 --verify`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3105 --summary-file docs/evidence/3105/work-summary.md --changed-files docs/evidence/3105/changed-files.txt --evidence-file docs/evidence/3105/evidence.json --report docs/evidence/3105/pre-ready-3105.json --affected-cmd "cd frontend-mobile && npx eslint src/components/VerifyWarningBar.jsx src/pages/Checkout.jsx src/pages/OrderDetail.jsx src/pages-weapp/Checkout.jsx src/pages-weapp/order-detail/OrderDetail.jsx"`
- 全量：`npm run smoke` 与 `go test ./...` 由 Gate-Board #2450 波次承担（D6）。
- 部署侧：无（本单不改 DB/迁移/外部服务；真机视觉由 Owner 回评，不进本单 gate）。

*Model: DeepSeek V4.1 Flash 1017*

