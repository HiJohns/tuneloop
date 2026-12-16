## Accepted Plan (Rev 1)

Issue: #3402 — [Follow-up] 会员费支付页 VIP 权益提示卡：weapp 硬编码「99 赠点」+ 请求不存在的 /user/points，H5 无该卡
Checks-Index: v1

Tags: bug, frontend, api-contract

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,api-contract" --files "frontend-mobile/src/components/MembershipBenefitsCard.jsx,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/src/utils/membershipBenefits.mjs,frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx,backend/handlers/user_points.go,backend/handlers/user_points_gift_3402_test.go,docs/spec/api/api.md,docs/cases/h5-weapp-differences.md,scripts/verify-3402.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend`：标签不在 `prompts/checks/index.tsv`，按 **D11** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：未选中的模块一律不打开，改为内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增任何交互控件**，只把已存在的只读卡片抽成共享组件 + 换数据源；卡片无按钮/输入/上传，可达性由 R1/R2 的 `render(` 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：缺陷形态已由 Issue 正文 + 事实 #1–#6 复现为「硬编码字面量 + 错误路由 + 静默 `catch {}`」，无需再走前端诊断流程）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单**消除**一处静默吞错——原 `/user/points` 的 `catch {}` 被替换为「显式记录 + 明确回退」，见 D4）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：入口 = 注册漏斗末跳的 canonical 路由 `App-H5.jsx:296` 与 `app.config.ts` 注册的 `pages-weapp/payment/index`，见「可达性」）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：零 `backend/database/migrations/` diff、零模型字段）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，正确性由渲染文本 + 请求 URL 计数断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `go build` / `go test` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。
> - `WARN:BLOG_RECENT_UNAVAILABLE`：本仓当前 `docs/blog.recent.md` 不存在（renderer 未产出窗口文件）；按 core instructions 的 fallback 只读取 `docs/blog.md` 的最近条目，不阻塞本单。

## 事实口径与现状核对（只读，`origin/main` @ `ca5b8ccd2`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | weapp 会员费权益卡整块在 `Payment.jsx:699-711`：标题 `:702`、解锁行 `:704`、赠点行 `:707`、比例行 `:708` | `awk 'NR>=699 && NR<=711' frontend-mobile/src/pages-weapp/payment/Payment.jsx` |
| 2 | 赠点是**源码字面量**：`t("· 获赠 99 赠点，可用于抵扣租金")`（`:707`），i18n 字典同样固化为含 `99` 的键 | `grep -n "获赠 99" frontend-mobile/src/pages-weapp/payment/Payment.jsx frontend-mobile/src/i18n/locales/zh-CN.json` → `Payment.jsx:707`、`zh-CN.json:21` |
| 3 | 比例来自 `Math.round(r * 100)`（`:708`；`r` 为 `maxPayRatio` 或兜底 `0.3`），`maxPayRatio` 初值写死 `0.3`（`:79`） | `grep -n "maxPayRatio" frontend-mobile/src/pages-weapp/payment/Payment.jsx` → `:79`、`:114`、`:708` |
| 4 | 数据源请求的是**不存在的路由** `${baseUrl}/user/points`（`:112`），失败被 `catch {}` 静默吞掉（`:115`） | `backend/main.go` 无 `"/user/points"` 精确注册（`grep -c '"/user/points"' backend/main.go` → `0`） |
| 5 | 真实路由是 `GET /api/user/points/balance`（`userOptionalAuth` 组，顾客域） | `backend/main.go:812`（`userOptionalAuth.GET("/user/points/balance", userPointsHandler.GetBalance)`）；`bash scripts/api-endpoint-check.sh --check` → `OK=3 UNKNOWN=0 TOTAL=3` |
| 6 | 该接口**已**返回 `max_pay_ratio`（按当前等级 `gift_policies.pay_ratio`，默认 `0.3`），但**不返回**赠点数 | `backend/handlers/user_points.go:41-58`（`maxPayRatio := 0.3` + `services.GetGiftPolicyByLevel(...).PayRatio` + 响应 `gin.H` 三个字段） |
| 7 | 赠点真源 = `system_settings.membership_gift_points`（默认 `99` 元），注册发放处**两处重复同一默认值** | `backend/handlers/registration_helpers.go:186-191`、`backend/handlers/auth.go:617-623`（两段 `giftPoints := 99.0` + 同款 `First(&giftSetting)`） |
| 8 | 同文件已有「设置项 + 默认值」的单一函数先例，可直接照抄口径 | `backend/handlers/registration_helpers.go:265-278`（`getMembershipFee(db)`，`membership_fee` 默认 99） |
| 9 | H5 支付页**没有** membership 卡片，且 membership 装载分支由 **#3400** 负责（含 `#3400-BEGIN/END` 标记） | `grep -n "membership" frontend-mobile/src/pages/Payment.jsx` → 仅 `:392-394`（支付成功跳转判断） |
| 10 | 两端都是同一份 canonical 入口：H5 `/payment`（`App-H5.jsx:296`）、weapp `pages-weapp/payment/index`（薄壳 `pages-weapp/payment/index.tsx`） | `frontend-mobile/src/App-H5.jsx:296`；`frontend-mobile/src/pages-weapp/payment/index.tsx`（`useIdentityGuard` + `PageShell`） |
| 11 | 客户端已有 canonical 包装 `pointsApi.balance()`，且 `request()` 会自动前置 `env.apiBaseUrl` → 不会出现双前缀 | `frontend-mobile/src/services/api.js:687`、`:475`；现状 `pointsApi` 在页面侧**零调用**（`grep -rn "pointsApi" frontend-mobile/src/pages*` → 0 命中） |
| 12 | weapp 页面可在 jsdom 渲染（`window.history.replaceState` 传 router params），已有先例 | `frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx:100-115`；`scripts/page-smoke/setup.js` 自动装 fetch 桩、`mock-platform.js` 提供 `customerToken()` |
| 13 | H5↔weapp 差异清单 §4 现有 C1/C3/C4/C5，**C7 行由 #3400 计划 §1.5 创建**（本单只把 C7 标为已收敛） | `docs/cases/h5-weapp-differences.md` §4；`docs/evidence/3400/plan.md` §1.5 + R6（`M3400_DOC_C7`） |
| 14 | API 文档的 balance 响应**只写** `promo_points`，`max_pay_ratio` 与赠点均未登记 → 契约文档落后于实现 | `docs/spec/api/api.md:5264-5274` |
| 15 | 用例文档把余额来源写作 `/user/points`（旧文档写法；该路由不存在，正确为 `GET /api/user/points/balance`） | `docs/cases/cases.md:1632` |
| 16 | 本机默认 Node 为 v24，Taro/vitest 必须 Node 22 | `node -v` → `v24.13.0`；`ls ~/.nvm/versions/node/` → `v22.22.3`；`AGENTS.md` §Node.js 版本要求 |
| 17 | 现有测试面：`scripts/page-smoke/` 无任何用例断言该卡片（无既有断言需翻转） | `grep -rln -e 获赠 -e 会员权益 -e MembershipBenefits frontend-mobile/scripts/page-smoke/` → 0 命中 |

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| weapp 注册完成 → 会员费支付页 | `?type=membership&amount=99` | 卡片显示**硬编码** `99 赠点` + `30%`；同时发一次必然 404 的 `/user/points` | 卡片显示服务端 `membership_gift_points` + `max_pay_ratio`；只发一次 `/user/points/balance` |
| H5 注册完成 → 会员费支付页（#3400 之后） | `?type=membership&amount=9900` | **无卡片**（用户看不到任何 VIP 权益说明） | 与 weapp 同一组件、同一数值来源、同一回退 |
| 用户重试/返回该页 | 同上 | 同上（`useState(0.3)` 使其恒回退默认值，与后台配置脱钩） | 每次进入按当时配置取值 |
| 未登录/顾客行缺失（接口 40400） | 同上 | 恒显示 `99` / `30%`（与配置无关） | 卡标题 + 静态权益行照常，两个数值行隐藏（不发明数值，见 D4） |

- 上游前置条件：`GET /api/user/points/balance` 在 `userOptionalAuth` 组（`backend/main.go:812`），前端 `request()` 自动带 token（`services/api.js:471-478`）；注册完成后本地 `users` 行已由 `PostRegister` 创建（事实 #7 同函数域）。即使 token/用户缺失，接口返回 `40400`，前端按 D4 降级为「静态行」→ **不存在「新逻辑不可达」风险**。

## 变更设计（实现前锁定）

### D1 单一 owner：新增共享组件 `MembershipBenefitsCard`（自取数、自回退）

- 新文件 `frontend-mobile/src/components/MembershipBenefitsCard.jsx`：**唯一**拥有「VIP 权益卡」的文案、数值口径与回退策略；两端页面只渲染 `<MembershipBenefitsCard />`。
- 只用 Taro 组件（`View` / `Text`）+ `t()`，**禁用原生 HTML 交互/媒体标签**（AGENTS §前端流程可达性审计）；`lineHeight` 一律写字符串像素（AGENTS lineHeight 陷阱）。
- 组件自己取数（`useEffect(..., [])`）：页面无需新增 effect，**减少与 #3400 在同一文件的改动面**（这对 D2 的合并顺序很关键）。

### D2 两页只做「替换/插入一行」，不碰 #3400 的装载分支

- weapp `frontend-mobile/src/pages-weapp/payment/Payment.jsx`：删除 `:699-711` 整块 + 删除 `maxPayRatio` 状态（`:79`）与错误请求块（`:110-115`），改为 `{pType === 'membership' && <MembershipBenefitsCard />}`。
- H5 `frontend-mobile/src/pages/Payment.jsx`：在 #3400 落地的 membership 收据卡之后插入同一行；**不修改 `#3400-BEGIN/#3400-END` 区间内部**（若标记不存在 → `plan_gap`，见 D8）。
- 删除后源码内不得残留 `获赠 99`、`|| 0.3`、以及 `/user/points`（不带 `/balance`）字面量（R6 静态断言）。

### D3 数值来源：赠点补到既有 balance 接口，比例沿用 `max_pay_ratio`

- `backend/handlers/user_points.go` 的 `GetBalance` 响应 `data` 增一个字段 `membership_gift_points`（数值，单位元/乐币，与 `membership_gift_points` 设置同口径），值来自新函数 `getMembershipGiftPoints(db)`。
- 比例继续用接口已有的 `max_pay_ratio`（当前等级 `gift_policies.pay_ratio`），**不新增第二套比例口径**：这与钱包展示/支付计算同源（事实 #6）。
- 赠点默认值收敛到**一个函数**：新增 `getMembershipGiftPoints(db)`（`registration_helpers.go`，与 `getMembershipFee` 同款形态），并把 `registration_helpers.go:186-191` 与 `auth.go:617-623` 两段内联块改为调用它 → 卡片显示值与实际发放值不可能再分叉（R6 断言 `giftPoints := 99.0` 字面量命中数 0）。
- 不改数据库、不改模型、不加迁移（`system_settings` 已存在）。

### D4 回退口径（接口失败/缺值时不发明数值）

- 取数失败或字段缺失：`console.warn('[membership-benefits] balance fetch failed', ...)` 显式记录（**不再 `catch {}` 静默吞错**），组件保持 `giftPoints=null` / `payRatio=null`。
- 渲染口径：卡标题 + `· 解锁全部乐器租赁服务` **始终渲染**；`获赠 {points} 赠点` 行仅在 `giftPoints > 0` 时渲染；`（每次最多抵扣租金的 {ratio}%）` 行仅在 `0 < payRatio <= 1` 时渲染。
- 即「宁可少一行，不显示可能错误的默认值」——这是本单要消灭的原始缺陷形态（`|| 0.3` / 字面量 `99`）。

### D5 纯函数抽离（可脱离 DOM 测）

- 新文件 `frontend-mobile/src/utils/membershipBenefits.mjs`：`normalizeMembershipBenefits(payload)`（全响应 `{code,data}` → `{giftPoints, payRatio}`，非法/越界/缺字段 → `null`）、`formatGiftPoints(v)`（`150` → `"150"`、`99.5` → `"99.5"`）、`formatPayRatioPercent(0.5)` → `50`。
- 组件只消费这三个函数 → 归一化逻辑有确定性单测（`node --test`），渲染层只验证「文本 + 请求次数」。

### D6 文档收口（含核心文档）

- `docs/spec/api/api.md` §8.11：balance 响应补 `max_pay_ratio` 与 `membership_gift_points` 两个字段的说明与示例（现状只写 `promo_points`，事实 #14）。
- `docs/cases/h5-weapp-differences.md` §4：把 #3400 创建的 **C7** 行更新为「已收敛（#3402：共享组件 + 服务端数值 + 同一回退）」。
- `docs/cases/cases.md:1632`：把旧写法 `/user/points`（未注册）更正为 `GET /api/user/points/balance`，并说明赠点来自 `system_settings.membership_gift_points`（事实 #15）。

### D7 比例语义边界（本单不扩面）

- 卡片比例的取值 = **当前等级** `gift_policies.pay_ratio`（接口 `max_pay_ratio`）；这与 Issue 正文指定的口径一致（「赠点数与抵扣比例改为服务端取值（`GET /api/user/points/balance` 的 `max_pay_ratio`）」）。
- 「按 `membership_fee` 匹配**支付后将激活等级**的比例」是另一套服务端判定（`MinAmount` 匹配 + 该等级 policy），属产品口径变更 → **Out of Scope**，需要时另立 Issue；本单不静默发明该投影。

### D8 依赖 #3400，且不在同一文件与其抢写

- H5 的 membership 装载分支由 **#3400** 落地（含 `#3400-BEGIN/END` 标记与 C7 登记行）。本单的 H5 半场（卡片可见/可渲染）以前置为条件 → `## Dependencies: #3400`。
- `/work` 在本单执行前必须先确认 #3400 已 `status:done`（`work_deps.sh` 判定）；未满足 → HOLD，不得先落 H5 侧并在终端态下伪造证据。
- 若 #3400 合入后 `Payment.jsx` 的 `#3400-BEGIN/END` 标记缺失 → `root_cause: plan_gap`（`escalation_router.sh`），不自行改造该区块。

### D9 证据形态（8 行，全部由 `scripts/verify-3402.sh` 生成）

- R1/R2 = 两端真实 `render(`（`@testing-library/react`；weapp 用 `window.history.replaceState` 传参，事实 #12）。
- R3 = 回退口径（接口 500 → 数值行消失、标题保留、`console.warn` 有记录）。
- R4 = 红绿实证（内联复刻修前形态：字面量 `99` + 请求 `/user/points` → 同断言必判红）。
- R5 = 后端接口字段（默认/配置/非法值三态 + 比例来自 policy）；R6 = 静态口径扫描 + ESLint；R7 = weapp 构建 + wxml 原生标签探针 + 组件产物存在；R8 = 全量 `npm run smoke` 回归。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3402`（#3046）。

### D10 语义权威 = `target_semantics`

- 目标口径：卡片数值**只能**来自服务端配置，缺值即隐藏；不引用「历史上显示 99/30%」的基线口径。

### D11 `WARN:CHECK_UNKNOWN_TAG frontend`（登记，不静默忽略）

- `frontend` 只标注领域，不派生检查模块 → 已登记；跨端可达性由 R7（weapp 构建 + 探针）与 R1/R2（渲染）覆盖。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 会员费支付页「VIP 权益」提示卡两端不一致：weapp 恒显示 `获赠 99 赠点` + `30%`（与后台配置无关），H5 完全没有该卡 |
| trigger | weapp 注册完成跳 `/pages-weapp/payment/index?type=membership&amount=99`（`Register`/两阶段注册末跳）；H5 注册完成跳 `/payment?type=membership&amount=…`（#3400 后） |
| root cause | ① 赠点是源码字面量（`Payment.jsx:707` + i18n 键 `zh-CN.json:21`）；② 比例来自 `maxPayRatio` 初值 `0.3`（`:79`）→ 请求失败时恒回退；③ 请求打到**不存在的** `/user/points`（`:112`）且失败被 `catch {}` 静默吞掉（`:115`）= 「请求必然失败 + 失败不可见 + 回退值写死」三重叠加；④ 服务端从未暴露赠点数，前端只能硬编码 |
| test blind spot | `scripts/page-smoke/` 对「权益卡」零用例（事实 #17）；`/user/points` 的 404 被 `catch {}` 吞掉，构建/Console 均无信号 → 数值错误不进任何断言 |
| same-class paths | 同类「前端硬编码业务数值」口径：`payment-return-notice-3084` 之前也有 `|| 0.3` 类回退；本单只收敛**权益卡**这一处，其它页面（`MembershipCenter` 手册正文、PC 会员级别管理）已走服务端，不扩面 |
| fix layer | 前端：抽共享组件 + 删本地字面量 + 改正确路由；后端：只在既有 balance 响应**增**一个字段 + 收敛赠点默认值的单一函数。无 DB/迁移/模型改动 |
| red-green | 红：内联复刻修前形态（字面量 99 + `/user/points`）在服务端给 150/0.5 的 fixture 下必然渲染 `99` 且调用错误路由（`M3402_RG_LEGACY_GIFT_TEXT=99`、`M3402_RG_LEGACY_WRONG_ROUTE=1`）；绿：修复版同 fixture 渲染 `150` / `50%` 且错误路由调用 0（`M3402_RG_FIXED_GIFT_TEXT=150`、`M3402_RG_FIXED_WRONG_ROUTE=0`） |
| prevention | ① 组件单测覆盖归一化/格式化边界；② 两端渲染用例断言「服务端值 → 屏幕文本」，并用 ≠ 默认值的 fixture（150/0.5）使「写死 99/0.3」必判红；③ 静态扫描断言源码内无 `获赠 99`、无 `0.3` 兜底字面量、无裸 `/user/points`；④ 后端断言 `giftPoints := 99.0` 字面量只允许存在 0 处 |
| blast radius | weapp/H5 会员费支付页各一处渲染块；后端 `GetBalance` 响应**新增**字段（向后兼容，前端 `pointsApi` 现有零调用，事实 #11）；注册发放路径等价重构（同值同默认）；不触碰 `/pay/calculate`、prepay 与任何订单类支付页 |
| semantics authority | `target_semantics`（目标口径 = 数值必须服务端下发、缺值即隐藏；不引用历史基线） |
| observability | 取数失败走 `console.warn`（替代原 `catch {}`），前端无既有埋点通道 → 只做「可定位」不新增上报，登记为已知边界 |
| rollback | 前端：还原两页渲染块 + 删除组件/工具文件；后端：移除响应字段与 helper（纯增量）→ 单次 revert 即回到原行为，无数据迁移 |
| follow-ups | 依赖 #3400（H5 会员费装载分支 + C7 登记）；比例「激活后等级投影」口径见 D7/Out of Scope，需要时另立 Issue |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 会员费页权益卡：标题 + 「获赠 150 赠点」+「50%」全部来自服务端；只请求 `/api/user/points/balance` 一次，不再请求裸 `/user/points` | `frontend-mobile/src/components/MembershipBenefitsCard.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/utils/membershipBenefits.mjs`、`frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx` | `bash scripts/verify-3402.sh r1`（`vitest run -t R1`，`@testing-library/react` `render(`，路由 `/payment?type=membership&amount=9900`） | fetch 桩返回 `{promo_points:9900,max_pay_ratio:0.5,membership_gift_points:150}`；顾客 token | H5（jsdom 渲染真实 `Payment.jsx`） | `M3402_H5_CARD_TITLE=1`、`M3402_H5_GIFT_POINTS=150`、`M3402_H5_RATIO_PERCENT=50`、`M3402_H5_BALANCE_CALLS=1`、`M3402_H5_WRONG_ROUTE_CALLS=0`、`M3402_R1_EXIT=0` | `docs/evidence/3402/R1-h5-card-render.txt` |
| R2 weapp 会员费页同一组件同一数值，且原错误路由被彻底移除 | `frontend-mobile/src/components/MembershipBenefitsCard.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx` | `bash scripts/verify-3402.sh r2`（`vitest run -t R2`，`window.history.replaceState` + `render(` 渲染 `pages-weapp/payment/Payment`） | 同上；`?type=membership&amount=99`；`taro-stub` 从 `window.location.search` 读参 | weapp（jsdom 渲染真实 weapp 页面） | `M3402_WEAPP_CARD_TITLE=1`、`M3402_WEAPP_GIFT_POINTS=150`、`M3402_WEAPP_RATIO_PERCENT=50`、`M3402_WEAPP_BALANCE_CALLS=1`、`M3402_WEAPP_WRONG_ROUTE_CALLS=0`、`M3402_R2_EXIT=0` | `docs/evidence/3402/R2-weapp-card-render.txt` |
| R3 回退口径：接口 500 时卡标题保留、两个数值行消失、失败被显式记录（不静默吞错、不发明 99/0.3） | `frontend-mobile/src/components/MembershipBenefitsCard.jsx`、`frontend-mobile/src/utils/membershipBenefits.mjs`、`frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx` | `bash scripts/verify-3402.sh r3`（`vitest run -t R3`，`render(` 组件 + 失败桩） | fetch 桩对 `/user/points/balance` 返回 500；另测 `data` 缺字段 | H5 + weapp 共用组件（jsdom） | `M3402_FALLBACK_CARD_TITLE=1`、`M3402_FALLBACK_GIFT_LINE=0`、`M3402_FALLBACK_RATIO_LINE=0`、`M3402_FALLBACK_WARN=1`、`M3402_R3_EXIT=0` | `docs/evidence/3402/R3-fallback.txt` |
| R4 红绿实证：复刻修前形态（字面量 99 + 裸 `/user/points`）在同 fixture 下必判红，修复版判绿 | `frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx`、`frontend-mobile/src/components/MembershipBenefitsCard.jsx` | `bash scripts/verify-3402.sh r4`（`vitest run -t R4`，缺陷副本 + 修复版各渲染一次） | 同一 fetch 桩（150/0.5）；缺陷副本复用旧 JSX 与旧请求 | H5（jsdom） | `M3402_RG_LEGACY_GIFT_TEXT=99`、`M3402_RG_LEGACY_WRONG_ROUTE=1`、`M3402_RG_FIXED_GIFT_TEXT=150`、`M3402_RG_FIXED_WRONG_ROUTE=0`、`M3402_R4_EXIT=0` | `docs/evidence/3402/R4-redgreen.txt` |
| R5 后端 `GET /api/user/points/balance` 下发 `membership_gift_points`（默认 99 / 配置 150 / 非法值回落 99），`max_pay_ratio` 来自 gift policy | `backend/handlers/user_points.go`、`backend/handlers/registration_helpers.go`、`backend/handlers/auth.go`、`backend/handlers/user_points_gift_3402_test.go` | `bash scripts/verify-3402.sh r5`（runner 内部执行 `cd backend && go test ./handlers -run 'TestUserPointsBalanceGift3402' -count=1`） | 测试库 seed：`system_settings.membership_gift_points` 三态 + `gift_policies{level_id:0,pay_ratio:0.5}` + 顾客 `users` 行 | backend（Go，httptest，`testutil.MakeCustomer`） | `M3402_GIFT_DEFAULT=99`、`M3402_GIFT_CONFIGURED=150`、`M3402_GIFT_INVALID=99`、`M3402_RATIO_FROM_POLICY_PCT=50`、`M3402_GO_TEST_EXIT=0` | `docs/evidence/3402/R5-backend-gift-points.txt` |
| R6 静态口径扫描 + 改动源文件 ESLint：源码内无 `获赠 99`、无裸 `/user/points`、无 `0.3` 兜底字面量，后端默认值只剩 1 处 helper；`no-undef` 为 0 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/components/MembershipBenefitsCard.jsx`、`frontend-mobile/src/utils/membershipBenefits.mjs`、`backend/handlers/registration_helpers.go` | `bash scripts/verify-3402.sh r6`（`grep -c` 静态计数 + `npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp + backend 共用源 | `M3402_LITERAL_GIFT_HITS=0`、`M3402_WRONG_ROUTE_LITERAL_HITS=0`、`M3402_RATIO_FALLBACK_LITERAL_HITS=0`、`M3402_BACKEND_DEFAULT_DUPES=0`、`M3402_ESLINT_EXIT=0`、`M3402_ESLINT_NO_UNDEF=0`、`M3402_ESLINT_FILES=5`、`M3402_R6_EXIT=0` | `docs/evidence/3402/R6-static-eslint.txt` |
| R7 weapp 构建通过、产物无原生 HTML 交互标签、共享卡组件进入 weapp 产物 | `frontend-mobile/src/components/MembershipBenefitsCard.jsx`、`scripts/verify-3402.sh` | `bash scripts/verify-3402.sh r7`（`npm run build:weapp` + wxml 探针 + 组件产物存在，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `M3402_WEAPP_BUILD_EXIT=0`、`M3402_WEAPP_NATIVE_TAGS=0`、`M3402_WEAPP_CARD_BUNDLE=1`、`M3402_R7_EXIT=0` | `docs/evidence/3402/R7-weapp-probe.txt` |
| R8 冒烟全量回归通过（含本单新增用例与既有 weapp 支付页用例） | `frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx`、`scripts/verify-3402.sh` | `bash scripts/verify-3402.sh r8`（`npm run smoke`，Node 22） | 修后工作树 | H5 + weapp（jsdom 全量） | `M3402_SMOKE_EXIT=0`、`M3402_SMOKE_PASSED_FILES_POSITIVE=1`、`M3402_SMOKE_FAILED_TOKENS=0`、`M3402_R8_EXIT=0` | `docs/evidence/3402/R8-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | `installFetchMock()` + 包装 fetch：`/user/points/balance` → `{code:20000,data:{promo_points:9900,max_pay_ratio:0.5,membership_gift_points:150}}`；`localStorage.token=customerToken()`；`window.history.replaceState('', '', '/payment?type=membership&amount=9900')` | `render(<MemoryRouter initialEntries={['/payment?type=membership&amount=9900']}><Routes><Route path="/payment" element={<Payment/>}/></Routes></MemoryRouter>)` | `docs/evidence/3402/R1-h5-card-render.txt`（文本） | 见 Assertions R1 | 组件改回字面量 / `0.3` 兜底 → `M3402_H5_GIFT_POINTS` 变 `99`、`M3402_H5_RATIO_PERCENT` 变 `30`；请求改回裸 `/user/points` → `M3402_H5_WRONG_ROUTE_CALLS` 变 `1`、`M3402_H5_BALANCE_CALLS` 变 `0` |
| R2 | 同 R1 桩；`window.history.replaceState('', '', '/weapp-payment?type=membership&amount=99')`（`taro-stub` 从 search 读参） | `render(<MemoryRouter initialEntries={['/weapp-payment?type=membership&amount=99']}></MemoryRouter>)` 渲染 `src/pages-weapp/payment/Payment` | `docs/evidence/3402/R2-weapp-card-render.txt`（文本） | 见 Assertions R2 | 保留旧请求块 → `M3402_WEAPP_WRONG_ROUTE_CALLS` 变 `1`；保留 `maxPayRatio` 的 `0.3` 兜底换算 → `M3402_WEAPP_RATIO_PERCENT` 变 `30` |
| R3 | 桩对 `/user/points/balance` 返回 HTTP 500；第二例返回 `{code:20000,data:{}}`；`vi.spyOn(console,'warn')` | `render(<MembershipBenefitsCard/>)`（组件级渲染，两种坏输入各一次） | `docs/evidence/3402/R3-fallback.txt`（文本） | 见 Assertions R3 | 恢复 `catch {}` 静默 → `M3402_FALLBACK_WARN` 变 `0`；加回默认值回退 → `M3402_FALLBACK_GIFT_LINE` / `M3402_FALLBACK_RATIO_LINE` 变 `1` |
| R4 | 同 R1 桩；`LegacyBenefitCard`（内联复刻 `:699-711` + `maxPayRatio` 初值 `0.3` + 裸 `/user/points` 请求） | 同 R1 入口渲染 `LegacyBenefitCard` 一次 + 修复版 `MembershipBenefitsCard` 一次 | `docs/evidence/3402/R4-redgreen.txt`（文本） | 见 Assertions R4 | 缺陷副本若也显示 150 → `M3402_RG_LEGACY_GIFT_TEXT` 不为 `99`（说明判定恒真/失效）；修复版若仍请求裸路由 → `M3402_RG_FIXED_WRONG_ROUTE` 变 `1` |
| R5 | 测试库：`system_settings{setting_key:'membership_gift_points', setting_value:'150'}`、`'abc'`、无行；`gift_policies{level_id:0,pay_ratio:0.5,is_active:true}`；`users{iam_sub:<uuid>}` | `router.GET("/api/user/points/balance", GetBalance)`（`testutil.MakeCustomer` 注入顾客 claims） | `docs/evidence/3402/R5-backend-gift-points.txt`（文本） | 见 Assertions R5 | 响应漏字段 → `M3402_GIFT_DEFAULT` 变 `-`；把默认值写回调用点 → `M3402_BACKEND_DEFAULT_DUPES` 非 `0`；比例改读错来源 → `M3402_RATIO_FROM_POLICY_PCT` 变 `30` |
| R6 | 修后 fix commit 工作树 + Node 22 | `grep -c` 静态计数 + `npx eslint`（5 个改动源文件：2 页面 + 1 组件 + 1 工具 + 1 工具单测） | `docs/evidence/3402/R6-static-eslint.txt`（文本） | 见 Assertions R6 | 漏删字面量 → `M3402_LITERAL_GIFT_HITS` 非 `0`；漏删旧请求 → `M3402_WRONG_ROUTE_LITERAL_HITS` 非 `0`；漏 import → `M3402_ESLINT_NO_UNDEF` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + `grep -rlE` wxml 原生标签探针（`div`/`span`/`img`/`button`/`input`/`textarea`/`p`/`select`/`a` 任一命中即失败）+ 组件产物存在 | `docs/evidence/3402/R7-weapp-probe.txt`（文本） | 见 Assertions R7 | 卡片误用原生 `div/span` → `M3402_WEAPP_NATIVE_TAGS` 非 `0`；组件未被 weapp 编译收录 → `M3402_WEAPP_CARD_BUNDLE` 变 `0` |
| R8 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量 | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3402/R8-smoke.txt`（文本） | 见 Assertions R8 | 既有 weapp 支付页用例回归（`payment-return-notice-3084` / `staff-order-gate-2964`）→ `M3402_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `M3402_SMOKE_PASSED_FILES_POSITIVE` 变 `0` |

### Assertions

- **R1**：`M3402_H5_CARD_TITLE=1`、`M3402_H5_GIFT_POINTS=150`、`M3402_H5_RATIO_PERCENT=50`、`M3402_H5_BALANCE_CALLS=1`、`M3402_H5_WRONG_ROUTE_CALLS=0`、`M3402_R1_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的 DOM 文本 + 真实请求 URL**。`waitFor` 后 `screen.getByText('成为 VIP 会员后，你将获得以下权益：')` 命中；卡片内赠点行文本为 `· 获赠 150 赠点，可用于抵扣租金`（服务端值，≠ 默认 99）；比例行含 `50`（`max_pay_ratio=0.5`）。
  - 请求口径：fetch 桩记录里「以 `/api/user/points/balance` 结尾」的调用数 = `1`；「以 `/api/user/points` 结尾」的调用数 = `0`（精确结尾匹配，避免误把 `/balance` 计入）。
- **R2**：`M3402_WEAPP_CARD_TITLE=1`、`M3402_WEAPP_GIFT_POINTS=150`、`M3402_WEAPP_RATIO_PERCENT=50`、`M3402_WEAPP_BALANCE_CALLS=1`、`M3402_WEAPP_WRONG_ROUTE_CALLS=0`、`M3402_R2_EXIT=0`。
  - 与 R1 同文案同数值（同一 `.jsx`），证明两端**同文同源**；weapp 页面不再发裸 `/user/points`。
- **R3**：`M3402_FALLBACK_CARD_TITLE=1`、`M3402_FALLBACK_GIFT_LINE=0`、`M3402_FALLBACK_RATIO_LINE=0`、`M3402_FALLBACK_WARN=1`、`M3402_R3_EXIT=0`。
  - 500 与 `{}` 两种坏输入下：标题与 `· 解锁全部乐器租赁服务` 仍在；`queryByText(/获赠/)` 与 `queryByText(/每次最多抵扣租金的/)` 均为 `null`；`console.warn` 至少被调用 1 次且参数含 `membership-benefits`。
- **R4**：`M3402_RG_LEGACY_GIFT_TEXT=99`、`M3402_RG_LEGACY_WRONG_ROUTE=1`、`M3402_RG_FIXED_GIFT_TEXT=150`、`M3402_RG_FIXED_WRONG_ROUTE=0`、`M3402_R4_EXIT=0`。
  - 同 fixture 下缺陷副本渲染 `99` 且调用裸 `/user/points` → 证明 R1/R2 的判据可被修前形态证伪（非恒真）。
- **R5**：`M3402_GIFT_DEFAULT=99`、`M3402_GIFT_CONFIGURED=150`、`M3402_GIFT_INVALID=99`、`M3402_RATIO_FROM_POLICY_PCT=50`、`M3402_GO_TEST_EXIT=0`。
  - 三态：无设置行 → `99`（与发放默认一致，事实 #7）；`'150'` → `150`；`'abc'` → `99`（解析失败不发明值）。比例断言为**测试里配置的** `gift_policies.pay_ratio=0.5`（折算百分比 50），证明来源是 policy 而非硬编码 `0.3`。
- **R6**：`M3402_LITERAL_GIFT_HITS=0`、`M3402_WRONG_ROUTE_LITERAL_HITS=0`、`M3402_RATIO_FALLBACK_LITERAL_HITS=0`、`M3402_BACKEND_DEFAULT_DUPES=0`、`M3402_ESLINT_EXIT=0`、`M3402_ESLINT_NO_UNDEF=0`、`M3402_ESLINT_FILES=5`、`M3402_R6_EXIT=0`。
  - 扫描根显式：`frontend-mobile/src/`、`backend/handlers/`（不用裸 `.`）。
  - `M3402_BACKEND_DEFAULT_DUPES` = `grep -c 'giftPoints := 99.0' backend/handlers/*.go` 之和 → 必须 `0`（默认值只剩 `getMembershipGiftPoints` 内 1 处）。
- **R7**：`M3402_WEAPP_BUILD_EXIT=0`、`M3402_WEAPP_NATIVE_TAGS=0`、`M3402_WEAPP_CARD_BUNDLE=1`、`M3402_R7_EXIT=0`。
  - wxml 探针输出必须为空（`base.wxml` 除外）；`dist-weapp/components/MembershipBenefitsCard/` 产物存在（组件进入 weapp 编译图）。
- **R8**：`M3402_SMOKE_EXIT=0`、`M3402_SMOKE_PASSED_FILES_POSITIVE=1`、`M3402_SMOKE_FAILED_TOKENS=0`、`M3402_R8_EXIT=0`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3402` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3402/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3402/R1-h5-card-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R2-weapp-card-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R3-fallback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R4-redgreen.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R5-backend-gift-points.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R6-static-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3402/R8-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3402.sh r1` | `docs/evidence/3402/R1-h5-card-render.txt` | exit 0；首行 provenance；`vitest run -t R1` + `render(` DOM 断言 `M3402_H5_CARD_TITLE=1`、`M3402_H5_GIFT_POINTS=150`、`M3402_H5_RATIO_PERCENT=50`、`M3402_H5_BALANCE_CALLS=1`、`M3402_H5_WRONG_ROUTE_CALLS=0`、`M3402_R1_EXIT=0`；末行 `RESULT: PASS` | `M3402_H5_CARD_TITLE=1`、`M3402_H5_GIFT_POINTS=150`、`M3402_H5_RATIO_PERCENT=50`、`M3402_H5_BALANCE_CALLS=1`、`M3402_H5_WRONG_ROUTE_CALLS=0`、`M3402_R1_EXIT=0` | 改回字面量 99 / `0.3` 兜底 → `M3402_H5_GIFT_POINTS` 变 `99`、`M3402_H5_RATIO_PERCENT` 变 `30`；改回裸 `/user/points` → `M3402_H5_WRONG_ROUTE_CALLS` 变 `1`、`M3402_H5_BALANCE_CALLS` 变 `0` | dev |
| R2 | `bash scripts/verify-3402.sh r2` | `docs/evidence/3402/R2-weapp-card-render.txt` | exit 0；首行 provenance；`vitest run -t R2` + weapp 页面 `render(` 断言 `M3402_WEAPP_CARD_TITLE=1`、`M3402_WEAPP_GIFT_POINTS=150`、`M3402_WEAPP_RATIO_PERCENT=50`、`M3402_WEAPP_BALANCE_CALLS=1`、`M3402_WEAPP_WRONG_ROUTE_CALLS=0`、`M3402_R2_EXIT=0`；末行 `RESULT: PASS` | `M3402_WEAPP_CARD_TITLE=1`、`M3402_WEAPP_GIFT_POINTS=150`、`M3402_WEAPP_RATIO_PERCENT=50`、`M3402_WEAPP_BALANCE_CALLS=1`、`M3402_WEAPP_WRONG_ROUTE_CALLS=0`、`M3402_R2_EXIT=0` | 保留旧请求块 → `M3402_WEAPP_WRONG_ROUTE_CALLS` 变 `1`；保留 `maxPayRatio` 初值 → `M3402_WEAPP_RATIO_PERCENT` 变 `30` | dev |
| R3 | `bash scripts/verify-3402.sh r3` | `docs/evidence/3402/R3-fallback.txt` | exit 0；首行 provenance；`vitest run -t R3` + 组件 `render(` 断言 `M3402_FALLBACK_CARD_TITLE=1`、`M3402_FALLBACK_GIFT_LINE=0`、`M3402_FALLBACK_RATIO_LINE=0`、`M3402_FALLBACK_WARN=1`、`M3402_R3_EXIT=0`；末行 `RESULT: PASS` | `M3402_FALLBACK_CARD_TITLE=1`、`M3402_FALLBACK_GIFT_LINE=0`、`M3402_FALLBACK_RATIO_LINE=0`、`M3402_FALLBACK_WARN=1`、`M3402_R3_EXIT=0` | 恢复 `catch {}` → `M3402_FALLBACK_WARN` 变 `0`；加回默认值 → `M3402_FALLBACK_GIFT_LINE` / `M3402_FALLBACK_RATIO_LINE` 变 `1` | dev |
| R4 | `bash scripts/verify-3402.sh r4` | `docs/evidence/3402/R4-redgreen.txt` | exit 0；首行 provenance；`vitest run -t R4` 缺陷副本 + 修复版双渲染断言 `M3402_RG_LEGACY_GIFT_TEXT=99`、`M3402_RG_LEGACY_WRONG_ROUTE=1`、`M3402_RG_FIXED_GIFT_TEXT=150`、`M3402_RG_FIXED_WRONG_ROUTE=0`、`M3402_R4_EXIT=0`；末行 `RESULT: PASS` | `M3402_RG_LEGACY_GIFT_TEXT=99`、`M3402_RG_LEGACY_WRONG_ROUTE=1`、`M3402_RG_FIXED_GIFT_TEXT=150`、`M3402_RG_FIXED_WRONG_ROUTE=0`、`M3402_R4_EXIT=0` | 缺陷副本显示 150 → `M3402_RG_LEGACY_GIFT_TEXT` 不为 `99`（判定失效）；修复版仍请求裸路由 → `M3402_RG_FIXED_WRONG_ROUTE` 变 `1` | dev |
| R5 | `bash scripts/verify-3402.sh r5`（内部 `go test ./handlers -run 'TestUserPointsBalanceGift3402' -count=1`） | `docs/evidence/3402/R5-backend-gift-points.txt` | exit 0；首行 provenance；`go test ./handlers -run 'TestUserPointsBalanceGift3402' -count=1` 断言 `M3402_GIFT_DEFAULT=99`、`M3402_GIFT_CONFIGURED=150`、`M3402_GIFT_INVALID=99`、`M3402_RATIO_FROM_POLICY_PCT=50`、`M3402_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | `M3402_GIFT_DEFAULT=99`、`M3402_GIFT_CONFIGURED=150`、`M3402_GIFT_INVALID=99`、`M3402_RATIO_FROM_POLICY_PCT=50`、`M3402_GO_TEST_EXIT=0` | 响���漏字段 → `M3402_GIFT_DEFAULT` 变 `-`；比例来源写死 → `M3402_RATIO_FROM_POLICY_PCT` 变 `30`；测试失败 → `M3402_GO_TEST_EXIT` 非 `0` | dev |
| R6 | `bash scripts/verify-3402.sh r6` | `docs/evidence/3402/R6-static-eslint.txt` | exit 0；首行 provenance；静态计数 + `npx eslint` 断言 `M3402_LITERAL_GIFT_HITS=0`、`M3402_WRONG_ROUTE_LITERAL_HITS=0`、`M3402_RATIO_FALLBACK_LITERAL_HITS=0`、`M3402_BACKEND_DEFAULT_DUPES=0`、`M3402_ESLINT_EXIT=0`、`M3402_ESLINT_NO_UNDEF=0`、`M3402_ESLINT_FILES=5`、`M3402_R6_EXIT=0`；末行 `RESULT: PASS` | `M3402_LITERAL_GIFT_HITS=0`、`M3402_WRONG_ROUTE_LITERAL_HITS=0`、`M3402_RATIO_FALLBACK_LITERAL_HITS=0`、`M3402_BACKEND_DEFAULT_DUPES=0`、`M3402_ESLINT_EXIT=0`、`M3402_ESLINT_NO_UNDEF=0`、`M3402_ESLINT_FILES=5`、`M3402_R6_EXIT=0` | 漏删字面量 → `M3402_LITERAL_GIFT_HITS` 非 `0`；漏删旧请求 → `M3402_WRONG_ROUTE_LITERAL_HITS` 非 `0`；少 lint 一个文件 → `M3402_ESLINT_FILES` 变 `4` | dev |
| R7 | `bash scripts/verify-3402.sh r7` | `docs/evidence/3402/R7-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` + wxml 探针 + 组件产物断言 `M3402_WEAPP_BUILD_EXIT=0`、`M3402_WEAPP_NATIVE_TAGS=0`、`M3402_WEAPP_CARD_BUNDLE=1`、`M3402_R7_EXIT=0`；末行 `RESULT: PASS` | `M3402_WEAPP_BUILD_EXIT=0`、`M3402_WEAPP_NATIVE_TAGS=0`、`M3402_WEAPP_CARD_BUNDLE=1`、`M3402_R7_EXIT=0` | 卡片误用原生 `div/span` → `M3402_WEAPP_NATIVE_TAGS` 非 `0`；组件未进产物 → `M3402_WEAPP_CARD_BUNDLE` 变 `0`；Node 24 构建 → `M3402_WEAPP_BUILD_EXIT` 非 `0` | dev |
| R8 | `bash scripts/verify-3402.sh r8` | `docs/evidence/3402/R8-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 断言 `M3402_SMOKE_EXIT=0`、`M3402_SMOKE_PASSED_FILES_POSITIVE=1`、`M3402_SMOKE_FAILED_TOKENS=0`、`M3402_R8_EXIT=0`；末行 `RESULT: PASS` | `M3402_SMOKE_EXIT=0`、`M3402_SMOKE_PASSED_FILES_POSITIVE=1`、`M3402_SMOKE_FAILED_TOKENS=0`、`M3402_R8_EXIT=0` | 既有用例回归 → `M3402_SMOKE_EXIT` 非 `0`；新用例未收录 → `M3402_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `M3402_SMOKE_FAILED_TOKENS` 非 `0` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 渲染真实 H5 `Payment.jsx`，断言 DOM 文本与请求 URL |
| R2 | render | 同上，渲染真实 weapp 页面（`window.history.replaceState` 提供 router params） |
| R3 | render | 组件级 `render(` + 失败桩，断言回退形态与 `console.warn` |
| R4 | render | 缺陷副本 / 修复版双渲染对照（红绿可证伪） |
| R5 | test | Go httptest 打真实路由（测试库 seed，三态设置值） |
| R6 | static | `grep -c` 静态口径扫描 + ESLint（改动源文件） |
| R7 | build | weapp 构建 + wxml 原生标签探针 + 组件产物存在 |
| R8 | render | jsdom 冒烟全量（既有 + 新增用例） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| weapp 卡片现状 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:699-711`（标题 `:702`、解锁 `:704`、赠点 `:707`、比例 `:708`） | 已逐行核对（事実 #1–#3） |
| 赠点配置真源 | `backend/handlers/registration_helpers.go:186-191`、`backend/handlers/auth.go:617-623` | 两处同款 `giftPoints := 99.0` + `system_settings.membership_gift_points` |
| 同款设置读取先例 | `backend/handlers/registration_helpers.go:265-278`（`getMembershipFee`） | 默认 99、`ParseFloat` 失败保留默认 —— 本单照抄形态 |
| 比例真源 | `backend/handlers/user_points.go:41-58` | `GetGiftPolicyByLevel(level).PayRatio`，默认 `0.3`，已作为 `max_pay_ratio` 下发 |
| 真实余额路由 | `backend/main.go:812` | `userOptionalAuth` 组；`bash scripts/api-endpoint-check.sh --check` → `OK=3 UNKNOWN=0 TOTAL=3` |
| 客户端既有包装 | `frontend-mobile/src/services/api.js:687`（`pointsApi.balance`）、`:475`（`request` 前置 baseUrl） | 无双前缀风险；`pointsApi` 页面侧零调用 |
| H5 入口 | `frontend-mobile/src/App-H5.jsx:296`（`/payment`，`ProtectedRoute`） | 路由已注册；membership 装载分支由 #3400 负责（D8） |
| weapp 入口 | `frontend-mobile/src/pages-weapp/payment/index.tsx`（`useIdentityGuard` + `PageShell`） | 薄壳直引 `./Payment` |
| 测试基建 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`taro-stub.js` | include `**/*.test.jsx`；fetch 桩自动安装；`customerToken()`；`taro-stub` 从 `window.location.search` 读参 |
| Node 版本 | `node -v` → `v24.13.0`；`~/.nvm/versions/node/v22.22.3` | 所有前端重命令必须 pin Node 22 |
| 文档真身 | `docs/spec/api/api.md:5264-5274`、`docs/cases/h5-weapp-differences.md` §4、`docs/cases/cases.md:1632` | 三处口径需同步（D6） |

**差异核对与损坏输入拒绝**

- Issue 正文行号（`:700-712`）与 `origin/main` 实际块（`:699-711`）有 1 行漂移，**缺陷形态不变**（事实 #1）→ 以实际行号为准，不改范围。
- Issue 正文写「真实为 `GET /api/user/points/balance`」——已用 `backend/main.go:812` 与端点校验器双重核对（事实 #5）。
- Issue 正文「赠点与抵扣比例来自 `max_pay_ratio` + 会员政策/手册」：`membership_handbook` 是富文本，不可作为机器可读数值源 → 赠点必须由接口下发（D3），不解析富文本。
- 夹具必须让「服务端值」与「默认值」**互斥可判**（150/0.5 vs 99/0.3）；不接受「源码里出现某字符串」这类代理证据作为主判据（静态扫描仅为补充行 R6）。
- 若实现时 `#3400-BEGIN/END` 标记不存在或结构不符 → 按 `plan_gap` 升级，不自行改写 #3400 的装载区块（D8）。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git fetch/log/show`、`grep`、`sed`、`awk`、`ls`、`bash ~/.config/opencode/scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`。
- `/work` 的重命令（`vitest` / `npm run smoke` / `npm run build:weapp` / `npx eslint` / `go test`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），前端命令统一 `NODE22_BIN`（`~/.nvm/versions/node/v22.22.3/bin`）。
- 盲区：jsdom 不做布局计算，R1–R4 只证明文本/请求语义，不证明视觉位置；weapp 真机视觉不在本单（D9）；静态扫描是正则计数（非 AST），因此每处静态断言都与一条渲染断言成对。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 权益卡抽成共享组件（自取数、自回退），两端只渲染一行 | Architect | 同一语义只能有一份实现；自取数可让页面零改动（减少与 #3400 抢写同一 region） | 若审计要求页面侧取数 → 回 Architect（会重新引入两端各写一份回退口径） |
| **D2** weapp 删除 `:699-711` + `maxPayRatio` 状态与错误请求；H5 只在 membership 收据块后插一行 | Architect | 现状字面量/错误路由集中在 weapp；H5 的装载分支属 #3400（D8） | 若审计要求 H5 顺手补装载 → 回 Architect（与 #3400 范围冲突） |
| **D3** 赠点通过既有 `GET /api/user/points/balance` 增 `membership_gift_points`；默认值收敛为 `getMembershipGiftPoints(db)` 单函数 | Architect | 接口已承担 `max_pay_ratio` 同类配置（事实 #6）；Issue 正文也指向该接口；单一函数消除「卡片值与实际发放值分叉」 | 若审计要求独立端点 → 回 Architect（新增路由/文档面，且与 Issue 指向不符） |
| **D4** 回退口径 = 「缺值不显示数值行，保留标题与静态权益行」，失败走 `console.warn` | Architect | 本单原始缺陷正是「失败 + 写死默认值」；宁可少一行也不显示可能错误的值 | 若产品要求展示默认文案 → 需 Owner 决策（会重新引入未配置时的错误数值风险） |
| **D5** 比例语义 = 当前等级 `gift_policies.pay_ratio`（接口 `max_pay_ratio`），不投影「激活后等级」 | Architect | 与 Issue 正文指定口径一致；投影需 `MinAmount` 匹配的另一套判定（D7） | 若 Owner 要求展示激活后比例 → 另立 Issue（本单不扩面） |
| **D6** 文档同步：`api.md` §8.11、`h5-weapp-differences` §4 C7、`cases.md:1632` | Architect | `api.md` 属 `AGENTS.md` Core Documents；C7 行由 #3400 创建（本单只改状态）；`cases.md` 记录了不存在的路径 | 若审计要求新增 §2.1 行 → 回 Architect 扩 Files（先改文档再实现） |
| **D7** `## Dependencies: #3400`，未 done 时 `/work` HOLD | Architect | H5 半场以 #3400 的装载分支为前置；同文件并行会互相覆盖 | 若被要求先落 #3402 → 回 Architect（会产出不可验收的 H5 证据） |
| **D8** 不改 #3400 的 `#3400-BEGIN/END` 区块；结构不符 → `plan_gap` | Architect | 同一文件两个 owner 会引入静默覆盖；`plan_gap` 是既有升级路径 | 缺失标记且强行改造 → 审计判 REJECT（越权修改他人范围） |
| **D9** weapp 证据 = 构建 + wxml 探针，不做真机 | Architect | 组件纯渲染、无平台 API；真机视觉属 Out of Scope | 记录为已知边界，不当 PASS 声明 |
| **D10** 语义权威 = `target_semantics` | Architect | 目标口径：数值只来自服务端、缺值隐藏；Bug Reflection Matrix 已声明 | 若按历史基线评 → 会把「显示 99/30%」当既有行为放过 |
| **D11** `WARN:CHECK_UNKNOWN_TAG frontend` | Architect | 标签只标注领域，不派生检查模块 | 已登记 |

## Out of Scope

- **不改 #3400 的范围**：H5 会员费装载分支、prepay `membership` 的 Native/JSAPI 分派、`api.md` §8.11.2 的定价权威（D8）。
- **不新增独立端点**：不新建 `/membership/fee-config` 之类路由（D3 已锁定复用 balance）。
- **不做「激活后等级比例」投影**：`MinAmount` 匹配 + 该等级 policy 的口径属产品变更，需要时另立 Issue（D5/D7）。
- **不改 `/pay/calculate`、`/pay/prepay`、订单类支付页、`points_policies` 兼容回退**（`backend/handlers/payment_calculate.go` 零 diff）。
- **不改数据库/模型/迁移**：`backend/database/migrations/`、`backend/models/` 零 diff。
- **不解析 `membership_handbook` 富文本取数值**（不可机器判定）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts`、`App-H5.jsx` 零改动。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 组件产物存在（D9）。

## Files（变更文件清单）

- `frontend-mobile/src/components/MembershipBenefitsCard.jsx`
- `frontend-mobile/src/utils/membershipBenefits.mjs`
- `frontend-mobile/src/utils/membershipBenefits3402.test.mjs`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/i18n/locales/zh-CN.json`
- `frontend-mobile/scripts/page-smoke/membership-benefits-3402.test.jsx`
- `backend/handlers/user_points.go`
- `backend/handlers/registration_helpers.go`
- `backend/handlers/auth.go`
- `backend/handlers/user_points_gift_3402_test.go`
- `docs/spec/api/api.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/cases/cases.md`
- `scripts/verify-3402.sh`
- `docs/evidence/3402/plan.md`
- `docs/evidence/3402/evidence.json`
- `docs/evidence/3402/pre-ready-3402.json`
- `docs/evidence/3402/R1-h5-card-render.txt`
- `docs/evidence/3402/R2-weapp-card-render.txt`
- `docs/evidence/3402/R3-fallback.txt`
- `docs/evidence/3402/R4-redgreen.txt`
- `docs/evidence/3402/R5-backend-gift-points.txt`
- `docs/evidence/3402/R6-static-eslint.txt`
- `docs/evidence/3402/R7-weapp-probe.txt`
- `docs/evidence/3402/R8-smoke.txt`

### Workload

- Size: L
- Basis: 9 个实现/测试文件（1 新组件 + 1 新工具 + 1 工具单测 + 2 页面 + 1 i18n 字典 + 1 页面渲染用例 + 2 后端 handler + 1 后端测试）+ 3 个文档 + 1 个证据 runner；8 条证据行（4 渲染、1 Go 测试、1 静态+lint、1 weapp 构建探针、1 全量冒烟）；跨端（H5 + weapp）+ 一处 API 响应新增字段；无 migration / 无模型字段 / 无新依赖；不拆分的原因：权益卡是**一个 UI 单元**，两端各拆一单会让「同文同源同回退」无法在单次验收内证明，且后端字段是两端共同前置
- Confidence: medium（weapp jsdom 渲染依赖既有 `3084` 先例；真机视觉留验收阶段）

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 属 `AGENTS.md` §Core Documents 的 API 接口文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §8.11 balance 响应示例只有 `promo_points`（`:5264-5274`），`max_pay_ratio` 与赠点均未登记 | 响应示例补 `max_pay_ratio`（0~1，当前等级 `gift_policies.pay_ratio`，默认 0.3）与 `membership_gift_points`（数值，`system_settings.membership_gift_points`，默认 99，单位同乐币元）+ 一句「前端会员费权益卡以这两个字段为唯一数值源，缺值不显示」 | 本单新增响应字段并把它变成用户可见数值源；不登记则契约与实现相反（其它调用方会继续自造默认值） |
| `docs/cases/h5-weapp-differences.md` | §4 由 #3400 新增 C7（「会员费权益卡差异，收敛中，关联 #3402」） | 把 C7 行改为「已收敛（#3402：共享 `MembershipBenefitsCard` + 服务端数值 + 同一回退口径）」 | AGENTS.md「H5 ↔ weapp 强制同步要求」：本单消灭该真分歧，状态必须回写 |
| `docs/cases/cases.md` | `:1632` 写作「旧路径 `/user/points`（未注册）返回当前级别 `pay_ratio`」（该路由不存在） | 更正为 `GET /api/user/points/balance` 的 `max_pay_ratio`，并说明赠点来自 `system_settings.membership_gift_points`（默认 99） | 用例文档记录了不存在的端点，会把后续实现再次带偏（本单缺陷的同源成因） |

## Dependencies

#3400

*Model: DeepSeek V4.1 Flash 1017*

