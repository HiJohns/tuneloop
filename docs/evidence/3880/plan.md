## Accepted Plan (Rev 1)

Issue: #3880 — [UX][Finance] 批量支付页只能逐单支付，缺少一键批量支付流程
Checks-Index: v1
Tags: enhancement, status:todo, size:L, code:go, code:js, code:cross-platform, api-contract, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,size:L,code:go,code:js,code:cross-platform,api-contract,ui" --files "backend/services/wechatpay/types.go,backend/services/wechatpay/real.go,backend/services/wechatpay/mock.go,backend/handlers/wechatpay_prepay.go,backend/handlers/wechatpay_combine.go,backend/handlers/wechatpay_callback.go,backend/models/models.go,backend/database/db.go,backend/database/migrations/20270102001_order_payment_records_combine_out_trade_no.up.sql,frontend-mobile/src/utils/batchPayment.mjs,frontend-mobile/src/pages/BatchPayment.jsx,frontend-mobile/src/components/PayQrOverlay.jsx,frontend-mobile/scripts/page-smoke/batch-pay-combine-h5-3880.test.jsx,scripts/verify-3880.sh,docs/evidence/3880/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG size:L`、`WARN:CHECK_UNKNOWN_TAG code:cross-platform`（领域/工作量/跨端标签不在 `prompts/checks/index.tsv`；登记于 Decision Lock D9，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（render-smoke 由 R2/R3 真实 jsdom `render(` + `fireEvent` + `screen` + DOM 承担；frontend-ui-interaction-check 由 R2/R3 按钮可见可点与混合评测态提示断言承担；frontend-diag 已按源码根因直修；ux-walkthrough 由 R1/R2/R3 的逐单/一键/阻塞提示路径承担；db-migration-check 由 R4 迁移配对+工件登记测试与 `defaultMigrationArtifacts` 断言承担；contract-check 由 R4 外部微信合单字段/DTO 回归与 R1/R2 前后端字段对齐承担；i18n-scan 无新增 locale 键，文案沿用既有 `t()`；presentation-contract 无 section/locale 导出体系变更；其余未选模块不打开）。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `sed` / `grep` / selector / `api-endpoint-check.sh`），未运行 `go build`/`go test`/`npm`/`vitest`/`eslint`/`make`/全量 pre-ready，未创建 worktree、未修改任何业务代码；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 尾部近期上下文（#3875/#3833/#3834 等，无与 #3880 相反的裁定）。
> * **Core Update Required**：否。Issue 与核心文档不冲突——#3833 现行口径是逐单入口（保留），本单在其上 additive 增加「一键合并支付」入口并保留逐单入口；仍需同步更新 `docs/spec/features.md` / `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/cases/cart.md` / `docs/cases/cases.md` / `docs/topics/wechat/wechat-pay-integration.md`（正常文档同步）。
> * **不拆分**：单一支付协议（合单预付/回调/查询/调度）+ 共享汇总页入口，拆开会造成前后端协议半成品；Issue 标签 `size:L`，按单 Issue 交付。

## 0. 现状核对（只读，baseline `origin/develop` @ `fe892b0ea`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | 批量支付汇总页只有逐行 `goRow` → `buildPaymentRoute({ orderId: row.id, returnPath: batchPath })`；汇总卡只展示订单数量/订单合计/待支付合计，没有「一键支付全部/合并支付」按钮 | `frontend-mobile/src/pages/BatchPayment.jsx:1-240`、`frontend-mobile/src/utils/batchPayment.mjs:1-120` | 4 单混合押金购物车仍需逐单点 4 次支付 |
| F2 | 后端 `POST /api/pay/prepay` 只接受单个 `order_id`；`order_payment_records` 只有单笔 `out_trade_no`；回调 `processPaymentCallback` 只按单个 `out_trade_no` 记账；`PaymentScheduler` 只调 `QueryOrder`；`QueryPayment` 只按单笔 `out_trade_no` 查单 | `backend/handlers/wechatpay_prepay.go:28-75,76-170,1000-1035`、`backend/handlers/wechatpay_callback.go:225-330,613-715`、`backend/models/models.go:443-484` | 没有多订单一次发起的支付协议/记录关联/回调分发/查询/超时关闭 |
| F3 | 微信支付 APIv3 **合单支付**（普通商户）支持一次拉起 2–10 笔子单、只输一次密码：支持小程序/JSAPI 与 Native 场景（合单下单接口 `/v3/combine-transactions/jsapi`、`/v3/combine-transactions/native`；合单查询接口 `/v3/combine-transactions/out-trade-no/{combine_out_trade_no}`；合单关单接口 `/v3/combine-transactions/out-trade-no/{combine_out_trade_no}/close`；合单支付成功回调 `TRANSACTION.SUCCESS`，解密含 `combine_out_trade_no`、`combine_payer_info.openid`、`sub_orders[]`（`out_trade_no`/`transaction_id`/`trade_state`/`amount.total_amount`））。普通商户同一商户号可作为全部子单 `mchid`；当前项目正是普通商户单 `WECHAT_PAY_MCH_ID` + `WX_APPID`，浏览器用 Native、weapp 用 JSAPI（`payProviderFor` 单一判定） | 微信支付官方 APIv3 文档（2026-12-30 更新）；`backend/services/wechatpay/config.go:69-105`、`backend/services/wechatpay/real.go:1-120`、`backend/handlers/wechatpay_prepay.go:958-990` | 渠道**支持**多单一次支付；缺口在后端合单协议与前端一键入口，而不是渠道不支持。合单支付需商户号开通合单支付权限（部署侧前置，未开通时微信报错，页面显式提示且逐单入口仍可用） |
| F4 | `order_payment_records` 现有字段可承载每张子单独立记录（`order_id`/`order_type`/`out_trade_no`/`amount`/`status`/`method`/`side_effect_*`），但缺「合单总单号」列关联同组子单；最新迁移版本到 `20261230003`；新增迁移必须 up/down 成对并在 `defaultMigrationArtifacts` 登记（#1986 教训） | `backend/models/models.go:443-484`、`backend/database/db.go:418-600,716-820`、`backend/database/migrations/`（最新 `20261230003_settlement_receiver_auth`） | 需 additive 列 + 索引 + 迁移工件断言；无需新表/新模型 |
| F5 | 汇总页当前按单行 `action`（`pay`/`assess`/`none`）渲染；4 单混合评测态下部分行需评测、部分行可支付；`summarizeBatchOrders` 已给出 `payCount/assessCount/pendingCents/errorCount/allSettled` | `frontend-mobile/src/utils/batchPayment.mjs:45-120`、`frontend-mobile/src/pages/BatchPayment.jsx:90-155` | 一键支付必须明确混合评测/超限/加载失败时的禁用与提示，且支付金额 = 汇总「待支付合计」 |
| F6 | H5 Native 扫码浮层 `PayQrOverlay` 目前内联在 `frontend-mobile/src/pages/Payment.jsx:539-584`（`QRCode.toDataURL` + 轮询 `POST /api/pay/query`）；weapp 支付用 `Taro.requestPayment`（`frontend-mobile/src/pages-weapp/payment/Payment.jsx:560-600`）；批量页是 H5+weapp 共享页 | `frontend-mobile/src/pages/Payment.jsx:1-30,539-584`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx:555-605`、`frontend-mobile/src/pages/BatchPayment.jsx:1-240` | 复用同一二维码轮询实现，避免第二份实现；weapp 一键拉起 `Taro.requestPayment` |
| F7 | 既有文档口径：`docs/cases/cart.md`「批量结算支付（#3833）」只写逐单入口；`docs/cases/cases.md` §1.5 批量支付汇总页只写逐单入口；`docs/spec/ui/ui.md` §2.14「批量支付汇总页（#3833）」只写逐单入口；`docs/spec/features.md` §6 只写逐单入口；`docs/spec/api/api.md` §8.11.2 只写单订单 prepay；`docs/topics/wechat/wechat-pay-integration.md` 无合单支付章节 | 对应文件（见 Files） | 全部需同步 #3880 一键合并支付口径（保留逐单入口） |
| F8 | 既有测试盲区：`batch-payment-h5-3833.test.jsx`/`batch-payment-weapp-3833.test.jsx` 只断言逐行动作；无合单 prepay/回调/查询/调度；无 4 单一次支付后 4 条支付记录与无重复扣款断言；无 H5/weapp 一键支付渲染与请求回归 | `frontend-mobile/scripts/page-smoke/batch-payment-*-3833.test.jsx`、`backend/handlers/*_test.go` | 需新增 R1–R4 测试与 R5/R6 静态/构建证据 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 分析微信支付 H5/JSAPI 是否支持合单支付/多单一次拉起 | F3 已核实普通商户 APIv3 合单支付支持 JSAPI + Native（2–10 子单），当前项目 H5=Native、weapp=JSAPI；D1 选定「合单支付」并锁定协议/边界 |
| 如支持，提供「一键支付全部」并核对支付金额=汇总待支付合计 | D5/D6 + R1/R2/R3：`resolveBatchPayAction` 仅在无加载失败、无待评测行、可支付行数 2–10 时给 `combine`，按钮金额取 `pendingCents`（4 单=2196000 分→`¥21960.00`）；点击 `POST /api/pay/prepay`（additive `order_ids`）由后端用每单 `rentOrderPayableCents` 权威重算并校验合计=子单金额之和；R4 断言总额 2196000 分与 4 条记录 |
| 不默认真假成功、不做只跳首单 | 删除批量页只逐单的局限：新增 `batch-pay-all` 可见按钮（H5 QR / weapp requestPayment）；按钮不可用（有评测行/超过 10 单/加载失败）时显示明确提示并保留逐行动作；预付/微信错误/回调校验失败均显式报错不静默 |
| 如渠道不支持，给产品级方案并经 Owner 确认 | 渠道支持（F3），不触发该分支；D1 仍保留安全降级：合单支付权限未开通或微信报错时显式弹错，逐单入口不受影响 |
| 补 H5/weapp 批量支付真实渲染与支付流程回归，覆盖 4 件混合押金购物车，核对订单/支付记录无漏单、无重复扣款 | R1 纯逻辑混合态；R2 H5 真实 `render(`+`fireEvent` 4 单流程（按钮金额/请求体/QR/轮询/重载/防重复提交/混合评测禁用/逐行仍可点）；R3 weapp 真实渲染+`Taro.requestPayment` 4 单流程；R4 Go 夹具 4 单（3000/627000/939000/627000 分）断言 4 条记录、一次合单回调全部 paid + 4 条日志、回调重放幂等、过期金额拒绝、查单/调度/关单/迁移工件 |

## Decision Lock

| # | 决策 | 决策人 | 依据 / 锁定条件 |
|---|---|---|---|
| D1 | **支付方案选型**：采用微信支付 APIv3 合单支付实现一键支付全部（普通商户 2–10 子单）；H5 浏览器走合单 **Native**（`code_url` 二维码，沿用 #3401 浏览器→Native 单一 owner），weapp 走合单 **JSAPI**（`prepay_id` + `Taro.requestPayment`）。不改成 H5 MWEB、不改单笔支付现有路径 | Architect | Issue 期望「如支持，提供一键支付全部」；F3 官方文档确认普通商户支持 JSAPI/Native 2–10 子单且同一商户号可作全部子单 `mchid`；`payProviderFor` 已有单一判定 |
| D2 | **API 复用 `POST /api/pay/prepay`（不新增端点）**：请求 additive `order_ids []string`（rent-only；去重后 2–10 单；`order_id` 与 `order_ids` 不可同时使用；`coupon_code`/`gift_used`/`deposit_tier`/`guarantor_ids` 非空拒绝 40002）；每个订单校验存在、归属当前用户（`iam_sub→users.id`，影子用户回退 `user_id=iam_sub`）、`status=reserved`、单笔信用闸门、应付 >0；金额逐单以 `rentOrderPayableCents` 为准（无 PB 回落 `Deposit+ShippingFee`，与 `GET /api/orders/:id` `payable_amount` 同源），客户端 `amount` 被忽略。响应 `PrepayData` additive `combine bool` 与 `sub_orders:[{order_id,out_trade_no,amount}]`，`out_trade_no` 为 `combine_out_trade_no`；`code_url`（Native）或 `prepay_id`/签名参数（JSAPI）沿用现有形态 | Architect | 复用现有 `/api/pay/prepay` 避免新增路由/迁移文档端点；现有单笔请求缺 `order_ids` 时行为完全不变（向后兼容）；`rentOrderPayableCents` 是应付唯一权威（#3516 D-4） |
| D3 | **支付记录最小化扩展**：`order_payment_records` 新增可空列 `combine_out_trade_no varchar(32)` + 索引；合单预付为每个子单建一条 `order_payment_records`（`order_id`/`out_trade_no` 唯一/`amount`/`order_type=rent`/`status=pending`/`method=combine_native|combine_jsapi`/同一 `combine_out_trade_no`），不新建表/模型/新链路；同步新增迁移 `20270102001_order_payment_records_combine_out_trade_no.{up,down}.sql`、`models.OrderPaymentRecord.CombineOutTradeNo`、`database.defaultMigrationArtifacts` 登记（版本 20270102001 / order_payment_records / combine_out_trade_no） | Architect | 现有 `applySideEffects`/退款/`/admin/payments` 对账按 `order_id`+`out_trade_no` 工作，子单独立记录可复用；迁移纪律 #1986/#1716 |
| D4 | **回调/查询/调度按合单协议分发**：`VerifyPaymentCallback` 解析合单回调（`combine_out_trade_no` + `sub_orders[]` + `combine_payer_info.openid`）进 `CallbackResult.CombineOutTradeNo/SubOrders`；`WechatPayCallback` 遇合单回调逐子单调同一单笔记录校验核心（记录存在、`combine_out_trade_no` 一致、金额匹配、rent 当前应付一致、已 paid 幂等跳过）并执行 `applySideEffects`；仅当同组全部 pending 记录处理完返回成功；`POST /api/pay/query` 对合单号按 `combine_out_trade_no` 查记录后调合单查询 API（禁止对合单号调单笔查单），全部子单 SUCCESS 才 `paid=true`；`PaymentScheduler` 对合单记录只用合单查询/关单：查询子单 SUCCESS 则记账，超时（>30m 未支付）调用合单关单并关闭同组 pending 记录、取消对应 `reserved` 订单；退款仍走子单 `out_trade_no` 既有逻辑不改 | Architect | 微信文档明确「请勿使用非合单支付的查单接口查询合单订单」；单笔回调核心已是 #3516/#3521/#2308 校验权威，合单复用避免两套校验 |
| D5 | **一键支付可用条件（单一纯逻辑）**：`batchPayment.mjs` 新增 `resolveBatchPayAction(rows)`：`errorCount>0` → `blocked_error`；存在 `assess` 行 → `blocked_assess`（提示「请先完成 N 单信用评测」）；可支付 `pay` 行 >10 → `too_many`（提示「单次合并支付最多支持 10 笔订单，请逐单支付」）；`pay` 行 2–10 且无上述阻塞 → `combine`（`orderIds`、`count`、`amountCents=Σ payableCents`，且等于 `summarizeBatchOrders(rows).pendingCents`）；`pay` 行=1 → `single`；无待付 → `none`。任何阻塞/单笔态不显示一键按钮，逐行「去支付/去评测」保持可达 | Architect | Issue 要求金额=汇总待支付合计；混合评测态 #3833 D4 逐行判定保留；合并上限来自微信文档普通商户 2–10 笔 |
| D6 | **支付页交互与幂等**：汇总卡下方仅 `combine` 态渲染主按钮「一键支付全部（N单） ¥X」（`formatCents`），`isPaying` + `payingRef` 同步防重复提交；点击调 `POST /api/pay/prepay`（header `x-client-platform: h5` 或 `weapp`，body `{order_type:'rent', order_ids}`）；H5 收到 `code_url` 复用共享 `components/PayQrOverlay.jsx`（从 `Payment.jsx` 抽取，原页同步改为 import，保留原行为）展示二维码并轮询 `POST /api/pay/query`；weapp 收到 `prepay_id` 调 `Taro.requestPayment` 传入 `appId/timeStamp/nonceStr/package/signType/paySign`；成功后 `dialog.toast` + 重新 `loadOrders()` 刷新逐单状态/完成态；用户取消/失败复位 `isPaying` 并弹出错误（不伪装成功、不静默落单）；点击后先关闭旧 pending 同组记录（尽力调关单并标记 closed）再创建新合单，防重复待付 | Architect | 现有 H5 Native/weapp JSAPI 协议；防重复扣款与无漏单要求；复用现有组件避免重复实现（AGENTS 前端实现先搜索类似实现） |
| D7 | **不做范围**：合单单笔内的优惠码/乐币/档位/担保人（这些继续在逐单支付页使用）；H5 MWEB provider 切换；>10 单自动分批；自动跳下一单的逐单接力；PC 后台改动；真实微信扣款/商户权限开通（部署侧人工验收） | Architect | Issue 只要求一键支付全部与回归；控制复杂度与支付风险 |
| D8 | **文档同步**：`docs/cases/cart.md`、`docs/cases/cases.md` §1.5、`docs/spec/ui/ui.md` §2.14、`docs/spec/api/api.md` §8.11.2（prepay additive 字段/合单响应 + query 合单语义）、`docs/spec/features.md` §6、`docs/topics/wechat/wechat-pay-integration.md`（新增合单支付章节）六份均以本计划 `target_semantics` 写入，保留 #3833 逐单入口口径并新增一键合并支付 | Architect | Core Document Consistency 与 R6 静态审计 |
| D9 | **未知标签登记**：selector 报 `WARN:CHECK_UNKNOWN_TAG enhancement/size:L/code:cross-platform`；这些是领域/工作量/跨端标签，不是 checks 模块名；未选模块按上方 SKIP 最小步骤执行，不静默忽略 | Architect | checks index 规则（#346） |

## Out of Scope

- 微信支付合单权限开通/商户平台配置、真实微信扣款与真机人工走查（部署侧；由预生产人工验收承担，代码证据只覆盖协议/状态机/渲染与构建）。
- 优惠码/乐币/押金档位/担保人在一键合并支付内的组合（合并支付固定按各单当前应付；需要优惠请使用逐单支付入口）。
- H5 MWEB 合单支付 provider 切换、PC 管理后台批量支付/订单汇总页、超过 10 单的自动分批、逐单自动接力跳转。
- 修改单笔支付既有落点/金额公式/押金档位/信用评测规则/批量下单事务与定价语义、退款流程。
- 其他支付类型（membership/repair/damage/refund/payment_shortfall/renewal/loss/repair_service）的合单支付支持。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 一键合并支付判定纯逻辑（4 件混合押金 + 阻塞/负例） | `frontend-mobile/src/utils/batchPayment.mjs` / `frontend-mobile/src/utils/batchPayment.test.mjs` | `resolveBatchPayAction`（`bash scripts/verify-3880.sh r1`） | 4 单全 pay；2 pay+2 assess；1 pay；11 pay；error 行 | H5+weapp 共用纯逻辑 | 全 pay → combine 4 id 且 `amountCents===pendingCents===2196000`；2 pay+2 assess → blocked_assess；1 pay → single；11 pay → too_many；error → blocked_error；既有 `resolveOrdersPostOrderRoute`/`resolveBatchOrderRow`/`summarizeBatchOrders` 断言不回归 | `bash scripts/verify-3880.sh r1` → `docs/evidence/3880/R1-batch-combine-logic.txt` |
| R2 H5 批量支付真实渲染与一键支付流程 | `frontend-mobile/src/pages/BatchPayment.jsx` / `frontend-mobile/src/components/PayQrOverlay.jsx` / `frontend-mobile/src/pages/Payment.jsx` | H5 `/batch-payment?order_ids=o1,o2,o3,o4`（MemoryRouter + jsdom `render(` + `fireEvent` + `screen` + DOM；`bash scripts/verify-3880.sh r2`） | 4 单 reserved 全可支付；2 pay+2 assess；连续点击两次 | H5（render + fireEvent + screen + DOM） | `render(` 后显示「一键支付全部（4单） ¥21960.00」；点击发 `POST /api/pay/prepay`，body `order_type=rent` + `order_ids` 4 个 + `x-client-platform: h5`；返回 `code_url` 显示「微信扫码支付」浮层，`POST /api/pay/query` 返回 paid 后重载订单并显示「全部订单已支付」；连续点击只调用 1 次 prepay；混合评测态不显示合并按钮并显示「请先完成 2 单信用评测」；逐行「去支付/去评测」仍可见；既有 H5 支付二维码用例回归 | `bash scripts/verify-3880.sh r2` → `docs/evidence/3880/R2-h5-combine-pay.txt` |
| R3 weapp 批量支付真实渲染与一键支付流程 | `frontend-mobile/src/pages/BatchPayment.jsx` / `frontend-mobile/scripts/page-smoke/batch-pay-combine-weapp-3880.test.jsx` | weapp `/pages-weapp/batch-payment/index?order_ids=o1,o2,o3,o4`（jsdom `render(` + `fireEvent` + `screen` + DOM；`bash scripts/verify-3880.sh r3`） | 4 单 reserved 全可支付；点击一键支付；连续点击两次 | weapp（render + fireEvent + screen + DOM；env.isMiniProgram mock） | `render(` 后显示「一键支付全部（4单） ¥21960.00」；点击发 `POST /api/pay/prepay`（header `x-client-platform: weapp`，`order_ids` 4 个）；收到 JSAPI 参数后调用 `Taro.requestPayment`（`appId/timeStamp/nonceStr/package/signType/paySign` 非空）；success 后 toast + 重载订单并显示「全部订单已支付」；连续点击只发起 1 次 prepay/requestPayment；既有 weapp 批量页用例回归 | `bash scripts/verify-3880.sh r3` → `docs/evidence/3880/R3-weapp-combine-pay.txt` |
| R4 后端合单预付/回调/查询/调度与迁移 | `backend/handlers/wechatpay_prepay.go` / `backend/handlers/wechatpay_combine.go` / `backend/handlers/wechatpay_callback.go` / `backend/services/wechatpay/types.go` / `backend/services/wechatpay/real.go` / `backend/services/wechatpay/mock.go` / `backend/models/models.go` / `backend/database/db.go` / `backend/handlers/pay_combine_3880_test.go` / `backend/database/combine_payment_3880_test.go` | `bash scripts/verify-3880.sh r4`（Go handler/database 定向用例 + 编译） | 4 单 mixed deposit（3000/627000/939000/627000 分）；H5 Native/weapp JSAPI；回调/重放/过期金额；查询/超时调度 | backend Go | H5 预付调用合单 Native，4 子单金额合计 2196000 分并落 4 条同 `combine_out_trade_no` 的 pending 记录；weapp 调用合单 JSAPI；无 openid 拒绝 40002；1/11 单、非 rent、带 coupon/gift/deposit_tier/guarantor、非 reserved、非本人订单拒绝；一次合单回调将 4 单置 paid、写 4 条日志、不重复副作用；重放回调幂等；金额/应付变化回调拒绝；`POST /api/pay/query` 对合单号只调合单查询且全部 SUCCESS→paid；调度器只调合单查询、超时调合单关单并关闭同组记录/取消 reserved 订单；迁移工件登记与 up/down 配对 | `bash scripts/verify-3880.sh r4` → `docs/evidence/3880/R4-backend-combine.txt` |
| R5 前端 lint/双端 fresh 构建/weapp 产物探针/端点注册 | `frontend-mobile/src/pages/BatchPayment.jsx` / `frontend-mobile/src/utils/batchPayment.mjs` / `frontend-mobile/src/components/PayQrOverlay.jsx` / `frontend-mobile/src/pages/Payment.jsx` | `bash scripts/verify-3880.sh r5`（Node 22 ESLint + fresh `npm run build:h5` + `npm run build:weapp` + wxml DOM 探针 + 端点注册断言） | fix commit 后干净工作树 | H5 + weapp 构建产物 | ESLint exit 0 且 no-undef=0；H5/weapp fresh build exit 0；dist-weapp 不含原生 HTML 交互/媒体标签（排除 base.wxml）；新增文件 weapp 禁区类=0；`POST /api/pay/prepay` 在路由注册表（无新增路由）；前端不直连微信支付接口域名 | `bash scripts/verify-3880.sh r5` → `docs/evidence/3880/R5-build-probe.txt` |
| R6 六份文档口径同步 | `docs/cases/cart.md` / `docs/cases/cases.md` / `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/spec/features.md` / `docs/topics/wechat/wechat-pay-integration.md` | `bash scripts/verify-3880.sh r6`（只读文档静态审计） | 文档已写入 #3880 口径 | 文档 | 六份文档均含一键合并支付/合单支付 2–10 单/`order_ids`/金额=待支付合计/逐单入口保留/合单回调与查询/失败显式提示关键口径；缺任一关键句对应 token 归零 | `bash scripts/verify-3880.sh r6` → `docs/evidence/3880/R6-docs-sync.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） |
|---|---|---|---|
| R1 | node --test：4 单 `{o1:3000,o2:627000,o3:939000,o4:627000}` 分（全 pay/混合 assess/1 pay/11 pay/error 行/旧路由回归） | `bash scripts/verify-3880.sh r1`（`node --test src/utils/batchPayment.test.mjs src/utils/creditFlow.test.mjs`） | `docs/evidence/3880/R1-batch-combine-logic.txt` |
| R2 | jsdom MemoryRouter：4 单 detail（mixed/全 pay）；`POST /api/pay/prepay` 合单响应 `code_url`；`POST /api/pay/query` paid；支付后 detail 变 paid；连续点击；混合评测态 | `bash scripts/verify-3880.sh r2`（vitest `batch-pay-combine-h5-3880.test.jsx` + 既有 H5 支付二维码回归） | `docs/evidence/3880/R2-h5-combine-pay.txt` |
| R3 | jsdom（weapp env mock）：4 单 detail；prepay 返回 JSAPI `prepay_id/time_stamp/nonce_str/package/sign_type/pay_sign`；`Taro.requestPayment` spy；连续点击；既有 weapp 批量页回归 | `bash scripts/verify-3880.sh r3`（vitest `batch-pay-combine-weapp-3880.test.jsx` + 既有 `batch-payment-weapp-3833.test.jsx`） | `docs/evidence/3880/R3-weapp-combine-pay.txt` |
| R4 | `testfixtures.SetupTestDB` + 4 单（3000/627000/939000/627000 分，同用户、reserved、含 PB）；stub `Client`+`CombineClient`；合单回调/重放/过期金额；`query`/`scheduler`；迁移工件 | `bash scripts/verify-3880.sh r4`（`cd backend && go test ./handlers ./database -run Combine3880 -count=1 -v` + 编译） | `docs/evidence/3880/R4-backend-combine.txt` |
| R5 | fix commit 后干净工作树；Node 22 + node_modules；变更源文件列表；清空 dist-h5/dist-weapp 后 fresh build；扫描 dist-weapp/**/*.wxml（排除 base.wxml）与新增文件禁区类；路由注册表 | `bash scripts/verify-3880.sh r5`（ESLint + fresh H5/weapp build + 探针） | `docs/evidence/3880/R5-build-probe.txt` |
| R6 | 六份文档写入 #3880 关键契约句；grep 逐份断言 | `bash scripts/verify-3880.sh r6`（文档静态审计） | `docs/evidence/3880/R6-docs-sync.txt` |

### Assertions

- **R1**：`BATCH_COMBINE_KIND_OK=1`、`BATCH_COMBINE_IDS=4`、`BATCH_COMBINE_AMOUNT_CENTS=2196000`、`BATCH_COMBINE_BLOCKED_ASSESS=1`、`BATCH_COMBINE_TOO_MANY=1`、`BATCH_COMBINE_SINGLE=1`、`BATCH_COMBINE_ERROR_BLOCK=1`、`BATCH_COMBINE_ROUTE_UNCHANGED=1`、`R1_NODE_TEST_EXIT=0`；用户面语义：4 单混合押金购物车全可支付时一键按钮金额=汇总待支付合计 21960 元；混合评测/超限/加载失败不出现一键入口。
- **R2**：`H5_COMBINE_BUTTON=1`、`H5_COMBINE_AMOUNT_OK=1`、`H5_COMBINE_PREPAY_IDS=4`、`H5_COMBINE_PREPAY_BODY_OK=1`、`H5_COMBINE_HEADER_H5=1`、`H5_COMBINE_QR_OVERLAY=1`、`H5_COMBINE_PAID_RELOAD=1`、`H5_COMBINE_ALL_PAID=1`、`H5_COMBINE_NO_DOUBLE_SUBMIT=1`、`H5_COMBINE_ASSESS_HINT=1`、`H5_COMBINE_PER_ROW_OK=1`、`H5_PAYMENT_QR_REGRESSION=1`、`H5_COMBINE_VITEST_EXIT=0`；用户面语义：render DOM 含「一键支付全部（4单） ¥21960.00」按钮与扫码浮层，点击后发送全部 4 个 order_ids 并在支付后显示完成态。
- **R3**：`WEAPP_COMBINE_BUTTON=1`、`WEAPP_COMBINE_AMOUNT_OK=1`、`WEAPP_COMBINE_PREPAY_IDS=4`、`WEAPP_COMBINE_HEADER_WEAPP=1`、`WEAPP_COMBINE_REQUEST_PAYMENT=1`、`WEAPP_COMBINE_REQUEST_PARAMS_OK=1`、`WEAPP_COMBINE_PAID_RELOAD=1`、`WEAPP_COMBINE_ALL_PAID=1`、`WEAPP_COMBINE_NO_DOUBLE_SUBMIT=1`、`WEAPP_COMBINE_VITEST_EXIT=0`；用户面语义：weapp render DOM 含 4 单汇总与一键按钮，点击调用 `Taro.requestPayment` 并在成功后重载为已支付完成态。
- **R4**：`COMBINE_TOTAL_CENTS=2196000`、`COMBINE_SUBORDERS=4`、`COMBINE_RECORDS=4`、`COMBINE_PROVIDER_NATIVE=1`、`COMBINE_PROVIDER_JSAPI=1`、`COMBINE_WEAPP_NO_OPENID_REJECT=1`、`COMBINE_VALIDATION_NEG=1`、`COMBINE_CALLBACK_ORDERS_PAID=4`、`COMBINE_CALLBACK_LOGS=4`、`COMBINE_CALLBACK_IDEMPOTENT=1`、`COMBINE_STALE_REJECT=1`、`COMBINE_QUERY_COMBINE_API=1`、`COMBINE_SCHEDULER_QUERY=1`、`COMBINE_SCHEDULER_CLOSE=1`、`COMBINE_MIGRATION_ARTIFACT=1`、`COMBINE_GO_BUILD_EXIT=0`、`COMBINE_GO_TEST_EXIT=0`；接口语义：4 条子单记录与合单总单号一致、合计 2196000 分，回调无漏单/无重复副作用。
- **R5**：`LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`BUILD_H5_EXIT=0`、`BUILD_WEAPP_EXIT=0`、`WXML_NATIVE_TAGS=0`、`WEAPP_FORBIDDEN_CLASSES=0`、`ENDPOINT_REGISTRY_OK=1`。
- **R6**：`DOCS_CASES_CART=1`、`DOCS_CASES_BATCH=1`、`DOCS_UI_SPEC=1`、`DOCS_API_SPEC=1`、`DOCS_FEATURES=1`、`DOCS_WECHAT_TOPIC=1`、`DOCS_SYNC_EXIT=0`。
- **provenance**：6 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3880` 对账。证据在 fix commit 之后、干净工作树重生成。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R2/R3 的真实 `render(`/`fireEvent` 证据；不得在产物留下全量 `go test ./...` 或全量 smoke 痕迹。

## Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | node --test 纯逻辑表驱动 |
| R2 | runtime | jsdom render/fireEvent/screen/DOM |
| R3 | runtime | jsdom render/fireEvent/screen/DOM + Taro spy |
| R4 | runtime | Go handler/database 定向测试 + 编译 |
| R5 | static+build | ESLint + fresh H5/weapp build + wxml/class/端点探针 |
| R6 | static | 文档关键契约句静态审计 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3880.sh r1` | `docs/evidence/3880/R1-batch-combine-logic.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BATCH_COMBINE_KIND_OK=1` `BATCH_COMBINE_IDS=4` `BATCH_COMBINE_AMOUNT_CENTS=2196000` `BATCH_COMBINE_BLOCKED_ASSESS=1` `BATCH_COMBINE_TOO_MANY=1` `BATCH_COMBINE_SINGLE=1` `BATCH_COMBINE_ERROR_BLOCK=1` `BATCH_COMBINE_ROUTE_UNCHANGED=1` `R1_NODE_TEST_EXIT=0` | 9 个 token 取断言列值 | 把 combine 判定改成不看 assess 直接合并 → `BATCH_COMBINE_BLOCKED_ASSESS=0`；上限写错允许 11 单 → `BATCH_COMBINE_TOO_MANY=0`；金额取错（元/分混用或非 pending）→ `BATCH_COMBINE_AMOUNT_CENTS` 非 2196000；错把 error 行计入 → `BATCH_COMBINE_ERROR_BLOCK=0`；改坏旧 #3833 路由 → `BATCH_COMBINE_ROUTE_UNCHANGED=0` | dev |
| R2 | `bash scripts/verify-3880.sh r2` | `docs/evidence/3880/R2-h5-combine-pay.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_COMBINE_BUTTON=1` `H5_COMBINE_AMOUNT_OK=1` `H5_COMBINE_PREPAY_IDS=4` `H5_COMBINE_PREPAY_BODY_OK=1` `H5_COMBINE_HEADER_H5=1` `H5_COMBINE_QR_OVERLAY=1` `H5_COMBINE_PAID_RELOAD=1` `H5_COMBINE_ALL_PAID=1` `H5_COMBINE_NO_DOUBLE_SUBMIT=1` `H5_COMBINE_ASSESS_HINT=1` `H5_COMBINE_PER_ROW_OK=1` `H5_PAYMENT_QR_REGRESSION=1` `H5_COMBINE_VITEST_EXIT=0` | 13 个 token 取断言列值 | 仍只逐单（无按钮）→ `H5_COMBINE_BUTTON=0`；金额文案不是 21960.00 → `H5_COMBINE_AMOUNT_OK=0`；只传首单 id → `H5_COMBINE_PREPAY_IDS=1`；缺 header/错 header → `H5_COMBINE_HEADER_H5=0`；无二维码浮层/轮询未重载 → `H5_COMBINE_QR_OVERLAY=0`/`H5_COMBINE_PAID_RELOAD=0`；双点发两次 prepay → `H5_COMBINE_NO_DOUBLE_SUBMIT=0`；混合评测态仍给按钮 → `H5_COMBINE_ASSESS_HINT=0`；逐行入口消失 → `H5_COMBINE_PER_ROW_OK=0`；抽组件破坏原二维码 → `H5_PAYMENT_QR_REGRESSION=0`；vitest 失败 → `H5_COMBINE_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3880.sh r3` | `docs/evidence/3880/R3-weapp-combine-pay.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_COMBINE_BUTTON=1` `WEAPP_COMBINE_AMOUNT_OK=1` `WEAPP_COMBINE_PREPAY_IDS=4` `WEAPP_COMBINE_HEADER_WEAPP=1` `WEAPP_COMBINE_REQUEST_PAYMENT=1` `WEAPP_COMBINE_REQUEST_PARAMS_OK=1` `WEAPP_COMBINE_PAID_RELOAD=1` `WEAPP_COMBINE_ALL_PAID=1` `WEAPP_COMBINE_NO_DOUBLE_SUBMIT=1` `WEAPP_COMBINE_VITEST_EXIT=0` | 10 个 token 取断言列值 | weapp 未渲染按钮 → `WEAPP_COMBINE_BUTTON=0`；金额错/只传首单 id → 对应 token 非 1；未调 `Taro.requestPayment` 或参数缺失 → `WEAPP_COMBINE_REQUEST_PAYMENT=0`/`WEAPP_COMBINE_REQUEST_PARAMS_OK=0`；成功未重载完成态 → `WEAPP_COMBINE_PAID_RELOAD=0`；双点两次支付 → `WEAPP_COMBINE_NO_DOUBLE_SUBMIT=0`；vitest 失败 → `WEAPP_COMBINE_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3880.sh r4` | `docs/evidence/3880/R4-backend-combine.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`COMBINE_TOTAL_CENTS=2196000` `COMBINE_SUBORDERS=4` `COMBINE_RECORDS=4` `COMBINE_PROVIDER_NATIVE=1` `COMBINE_PROVIDER_JSAPI=1` `COMBINE_WEAPP_NO_OPENID_REJECT=1` `COMBINE_VALIDATION_NEG=1` `COMBINE_CALLBACK_ORDERS_PAID=4` `COMBINE_CALLBACK_LOGS=4` `COMBINE_CALLBACK_IDEMPOTENT=1` `COMBINE_STALE_REJECT=1` `COMBINE_QUERY_COMBINE_API=1` `COMBINE_SCHEDULER_QUERY=1` `COMBINE_SCHEDULER_CLOSE=1` `COMBINE_MIGRATION_ARTIFACT=1` `COMBINE_GO_BUILD_EXIT=0` `COMBINE_GO_TEST_EXIT=0` | 17 个 token 取断言列值 | 丢失部分子单→`COMBINE_SUBORDERS`/`COMBINE_RECORDS` 非 4；金额按元/错算→`COMBINE_TOTAL_CENTS` 非 2196000；weapp 无 openid 未拒绝→`COMBINE_WEAPP_NO_OPENID_REJECT=0`；校验漏项→`COMBINE_VALIDATION_NEG=0`；回调漏单/日志重复→`COMBINE_CALLBACK_ORDERS_PAID`/`COMBINE_CALLBACK_LOGS` 非 4；重放回调重复副作用→`COMBINE_CALLBACK_IDEMPOTENT=0`；过期金额被记账→`COMBINE_STALE_REJECT=0`；合单号误调单笔查单→`COMBINE_QUERY_COMBINE_API=0`；调度器用单笔查单/超时不关单→`COMBINE_SCHEDULER_QUERY=0`/`COMBINE_SCHEDULER_CLOSE=0`；漏迁移工件→`COMBINE_MIGRATION_ARTIFACT=0`；Go 失败→`COMBINE_GO_TEST_EXIT`/`COMBINE_GO_BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3880.sh r5` | `docs/evidence/3880/R5-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LINT_EXIT=0` `LINT_NO_UNDEF=0` `BUILD_H5_EXIT=0` `BUILD_WEAPP_EXIT=0` `WXML_NATIVE_TAGS=0` `WEAPP_FORBIDDEN_CLASSES=0` `ENDPOINT_REGISTRY_OK=1` | 7 个 token 取断言列值 | 任一变更文件 no-undef>0 或 eslint 非 0 → `LINT_*` 非 0；fresh build 失败或复用旧 dist → `BUILD_*` 非 0；wxml 命中原生 HTML 标签（排除 base.wxml）→ `WXML_NATIVE_TAGS` 非 0；新增禁区类 → `WEAPP_FORBIDDEN_CLASSES` 非 0；前端直连微信域名或路由缺失 → `ENDPOINT_REGISTRY_OK=0` | dev |
| R6 | `bash scripts/verify-3880.sh r6` | `docs/evidence/3880/R6-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOCS_CASES_CART=1` `DOCS_CASES_BATCH=1` `DOCS_UI_SPEC=1` `DOCS_API_SPEC=1` `DOCS_FEATURES=1` `DOCS_WECHAT_TOPIC=1` `DOCS_SYNC_EXIT=0` | 7 个 token 取断言列值 | 任一文档未写入一键合并支付/2–10 单/order_ids/金额=待支付合计/逐单保留/合单回调查询关键句 → 对应 token 为 0；只改代码不改文档 → `DOCS_SYNC_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3880/R1-batch-combine-logic.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/R2-h5-combine-pay.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/R3-weapp-combine-pay.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/R4-backend-combine.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/R5-build-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/R6-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3880/pre-ready-3880.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3880 正文：批量支付页只能逐单支付；期望「分析微信支付 H5/JSAPI 是否支持合单支付/多单一次拉起；如支持，提供一键支付全部并核对金额=汇总待支付合计；如不支持给产品方案经 Owner 确认；补 H5/weapp 真实渲染与支付流程回归，4 件混合押金购物车无漏单无重复扣款」。
  2. 实现真值（baseline `origin/develop@fe892b0ea`）：`frontend-mobile/src/pages/BatchPayment.jsx`（逐行 `goRow`，无合并按钮）、`frontend-mobile/src/utils/batchPayment.mjs`（`parseOrderIds`/`resolveBatchOrderRow`/`summarizeBatchOrders`）、`frontend-mobile/src/pages/Payment.jsx:539-584`（内联 `PayQrOverlay`）、`frontend-mobile/src/pages-weapp/payment/Payment.jsx:555-605`（`Taro.requestPayment`）。
  3. 后端真值：`backend/handlers/wechatpay_prepay.go:28-75,76-260,560-660,1000-1035`（`PrepayRequest`/`PrepayData`/`PrepayOrder`/`QueryPayment`）、`backend/handlers/wechatpay_callback.go:25-55,225-330,613-715`（回调分发/处理/调度器）、`backend/services/wechatpay/types.go:1-86`（`Client` 接口/`CallbackResult`）、`backend/services/wechatpay/real.go:1-330`、`backend/services/wechatpay/mock.go:1-120`、`backend/models/models.go:443-484`（`OrderPaymentRecord`）、`backend/database/db.go:418-600,716-820`（迁移工件/模型校验）。
  4. 微信支付协议真值（官方文档，2026-12-30 更新）：合单下单接口 `/v3/combine-transactions/jsapi` 与 `/v3/combine-transactions/native`（普通商户 2–10 笔子单；请求字段 `combine_appid`、`combine_out_trade_no`、`combine_mchid`、`scene_info.payer_client_ip`、`sub_orders[].{mchid,attach,out_trade_no,description,amount.{total_amount,currency}}`、`combine_payer_info.openid`（JSAPI）、`notify_url`）；合单查询接口返回 `combine_out_trade_no`、`combine_payer_info.openid`、`sub_orders[].{out_trade_no,transaction_id,trade_state,amount.total_amount}`；合单关单接口要求传 `combine_appid` + 全部 `sub_orders[]`（`mchid`/`out_trade_no`）且只能整单关闭；合单支付成功通知 `event_type=TRANSACTION.SUCCESS`，解密含 `combine_out_trade_no`、`combine_payer_info.openid`、`sub_orders[]`（与查询结构同族）。普通商户同一 `mchid` 可作为多个子单 `mchid`；商户号需开通合单支付权限（运营申请）。
  5. 路由注册真值：`bash scripts/api-endpoint-check.sh --extract` 已确认以下既有端点存在：`POST /api/pay/prepay`、`POST /api/pay/query`、`GET /api/orders/:id`、`POST /api/orders/:id/credit-assessment`、`POST /api/user/orders/batch`、`GET /api/config`；本单**不新增路由**（复用 `POST /api/pay/prepay`），R5 断言 `--extract` 仍含该端点且前端不直连微信域名。
  6. 文档真值：`docs/cases/cart.md:110-125`、`docs/cases/cases.md:631-665`、`docs/spec/ui/ui.md:1668-1673`、`docs/spec/api/api.md:5914-6005`、`docs/spec/features.md:61-65`、`docs/topics/wechat/wechat-pay-integration.md`（无合单支付章节）。
  7. 测试/证据真值：`frontend-mobile/vitest.config.js`（jsdom、`scripts/page-smoke/**/*.test.jsx`、Taro shim/stub）、`frontend-mobile/scripts/page-smoke/{mock-platform.js,fixtures.js,taro-stub.js}`、`frontend-mobile/src/utils/batchPayment.test.mjs`（node --test）、`backend/handlers/testfixtures/{setup.go,db.go,seed.go}`（`SetupTestDB`/`SeedOrderParents`）、`backend/database/db_artifacts_3622_test.go`（迁移工件/文件配对测试范例）、`scripts/verify-lib.sh`、`scripts/verify-3833.sh`。
- **差异核对（只读）**：F1–F8 为现状与期望差距；差异落在「合单支付协议（client/real/mock + 预付/查询/回调/调度）+ `order_payment_records` additive 列迁移 + 共享汇总页一键入口与防重复提交 + H5 QR 组件抽取 + 6 份文档 + 2 份前端测试 + 2 份 Go 测试 + runner/证据」；不改单笔支付既有路径、退款逻辑、数据库既有列语义、其他支付类型。
- **工具 Preflight / 盲区**：本轮只读核对使用 `git show/grep/log/status`、`sed`、selector、`api-endpoint-check.sh --extract/--check`；未运行 `go build`/`go test`/`npm`/`vitest`/`eslint`/`make`/pre-ready（light 边界），由 `/work` 在 heavy 结点经 `scripts/heavy-run.sh --scope host` 运行。`plan-lint.sh` 与 `contract-tokens.sh --lint-plan` 在 accept 前执行；真实微信合单扣款/商户权限为部署侧人工验收（不在本单自动证据行），代码侧以 stub 协议测试 + 真实 HTTP 请求体断言覆盖。Go 测试连接测试库统一经 `testfixtures.SetupTestDB(t)`（无自建连接/局部 DDL）；前端 jsdom 通过 `render(`/`fireEvent`/`screen` 与 Taro spy 验证，weapp 构建通过 fresh build + wxml 探针补齐平台差异盲区。
- **fixture → 状态 → 期望值推演**：R1/R2/R3 4 单金额（分）3000+627000+939000+627000=2196000 → `¥21960.00`；o1/o2/o3/o4 全 `requires_assessment=false` → 4 个 `pay` 行 → `resolveBatchPayAction.kind=combine`、`count=4`、`amountCents=2196000=pendingCents`；若 o2/o3 需评测且未 approved → `blocked_assess`，不显示一键按钮；若 11 个 pay → `too_many`；若 1 个 pay → `single`；若某行请求失败 → `blocked_error`；R4 4 单合单回调后 4 条 payment 记录均为 `paid`、4 条 order log、总额 2196000 分；重放回调因 `record.Status==paid` 短路不重复写日志/副作用；金额变更后的旧应付与回调金额不匹配 → 拒绝。

## Replay Availability

- 本单证据均为仓库内可读的确定性 fixture（node --test / jsdom vitest / Go 测试库 + stub CombineClient / fresh 构建产物探针 / 文档静态审计），不依赖 session/.rpt/.dat/aiaudit；目标节点均可从 Git 读取 `docs/evidence/3880/` 产物并重放同命令。

### Workload

- Size: L
- Basis: 后端 3 个 wechatpay 文件 + 3 个 handler 文件 + 模型/迁移/工件登记 4 文件 + 2 个 Go 测试 + 前端 2 个实现文件 + 1 个共享组件 + 1 个纯逻辑模块与测试 + 2 个 jsdom 测试 + 6 份文档 + 1 个证据 runner（6 行合同/R1–R6 产物）；无新端点（复用 `POST /api/pay/prepay`）、无新表、migration 仅 additive 可空列+索引；重命令均为定向 node --test、vitest、ESLint、Go `-run` 定向测试 + 编译冒烟、fresh H5/weapp 构建。
- Confidence: high（根因唯一、微信官方协议字段与项目现有 Native/JSAPI provider/回调 side effect/迁移工件模式均有先例；一键支付触发条件与混合评测/上限边界明确）。

### Files（变更文件清单）

实现（后端）：

- `backend/services/wechatpay/types.go`
- `backend/services/wechatpay/real.go`
- `backend/services/wechatpay/mock.go`
- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20270102001_order_payment_records_combine_out_trade_no.up.sql`
- `backend/database/migrations/20270102001_order_payment_records_combine_out_trade_no.down.sql`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/wechatpay_combine.go`
- `backend/handlers/wechatpay_callback.go`
- `backend/handlers/pay_combine_3880_test.go`
- `backend/database/combine_payment_3880_test.go`

实现（前端）：

- `frontend-mobile/src/utils/batchPayment.mjs`
- `frontend-mobile/src/utils/batchPayment.test.mjs`
- `frontend-mobile/src/pages/BatchPayment.jsx`
- `frontend-mobile/src/components/PayQrOverlay.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/batch-pay-combine-h5-3880.test.jsx`
- `frontend-mobile/scripts/page-smoke/batch-pay-combine-weapp-3880.test.jsx`

文档：

- `docs/cases/cart.md`
- `docs/cases/cases.md`
- `docs/spec/features.md`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/topics/wechat/wechat-pay-integration.md`

证据与计划元数据：

- `scripts/verify-3880.sh`
- `docs/evidence/3880/plan.md`
- `docs/evidence/3880/evidence.json`
- `docs/evidence/3880/R1-batch-combine-logic.txt`
- `docs/evidence/3880/R2-h5-combine-pay.txt`
- `docs/evidence/3880/R3-weapp-combine-pay.txt`
- `docs/evidence/3880/R4-backend-combine.txt`
- `docs/evidence/3880/R5-build-probe.txt`
- `docs/evidence/3880/R6-docs-sync.txt`
- `docs/evidence/3880/pre-ready-3880.json`

## 实施步骤（work 执行清单）

1. **微信支付合单客户端**：`backend/services/wechatpay/types.go` 新增 `CombineSubOrder`/`CombineJSAPIParams`/`CombineNativeParams`/`CombineQueryResult`/`CombineCloseParams`、`CombineClient` 接口、`CallbackResult` 的 `CombineOutTradeNo`/`SubOrders` 字段（`CallbackSubOrder{OutTradeNo,TransactionID,Amount}`）；`real.go` 实现合单 JSAPI/Native 下单、合单查询、合单关单（请求字段严格按 F3 文档：`combine_appid/combine_out_trade_no/combine_mchid/scene_info.payer_client_ip/sub_orders[].{mchid,attach,out_trade_no,description,amount.{total_amount,currency}}/combine_payer_info.openid/notify_url`；不改单笔 `Client` 接口以避免既有测试 stub 大面积变更）；`VerifyPaymentCallback` 识别合单密文并填充 `CallbackResult`；`mock.go` 实现 `CombineClient` 方法供测试。新增 `var _ CombineClient = (*realClient)(nil)` / `(*mockClient)(nil)` 编译断言。
2. **迁移与模型**：`models.OrderPaymentRecord` 增 `CombineOutTradeNo *string gorm:"type:varchar(32);index:idx_payment_combine"`；新增 `20270102001_order_payment_records_combine_out_trade_no.{up,down}.sql`（up: `ADD COLUMN IF NOT EXISTS combine_out_trade_no VARCHAR(32)` + `CREATE INDEX IF NOT EXISTS idx_payment_combine ON order_payment_records (combine_out_trade_no)` + COMMENT；down: 删索引/列）；`database/db.go` 的 `defaultMigrationArtifacts` 登记 `{20270102001, "order_payment_records", "combine_out_trade_no", "合单支付商户订单号列（#3880）"}`；新增 `backend/database/combine_payment_3880_test.go`（工件登记 + 负例合成列 + up/down 文件配对断言，仿 `db_artifacts_3622_test.go`）。
3. **合单预付**：`wechatpay_prepay.go`：`PrepayRequest` 增 `OrderIDs []string json:"order_ids,omitempty"`；`PrepayData` 增 `Combine bool` 与 `SubOrders []PrepayCombineSubOrder`（`order_id/out_trade_no/amount` 分）；`PrepayOrder` 在通用 `validTypes`/基础校验后、单笔流程前，若 `len(req.OrderIDs)>0` 调 `prepayCombineRent`（新文件 `wechatpay_combine.go`）：校验 rent-only、2–10 单、`order_id` 互斥、禁 coupon/gift/deposit_tier/guarantor；按去重 order_ids 载入订单并校验归属当前用户（`iam_sub→users.id` 回退 `user_id=iam_sub`）、`status=reserved`、逐单 `creditGateError`、逐单 `rentOrderPayableCents`（无 PB 回落 `Deposit+ShippingFee`）>0；关闭该批订单既有 pending rent 记录（single 用 `CloseOrder`、combine 用 `CloseCombineOrder`，尽力关闭并将记录置 closed）；`payProviderFor` 选 Native（H5）/JSAPI（weapp，openid 缺失 40002）；生成 `combine_out_trade_no`（6–32 合法字符）与每子单 `out_trade_no`，调用 `CombineClient` 下合单；成功后在事务内创建 4 条 `order_payment_records`（同 `combine_out_trade_no`、`method=combine_native|combine_jsapi`、`amount=逐单应付`）；响应 `out_trade_no=combine_out_trade_no` 与 `code_url`/JSAPI 签名参数 + `combine:true` + `sub_orders`；微信调用失败保存 failed 记录（如既有单笔模式）并返回 500/50000 显式错误。单笔 `order_id` 路径完全不变。
4. **合单查询/回调/调度**：`wechatpay_combine.go` 实现 `processCombinePaymentCallback(c, result)`：逐 `SubOrders` 定位记录（`out_trade_no` 存在且 `combine_out_trade_no` 一致），调用 `callback.go` 抽出的单笔记录处理核心（保持 amount 精确匹配、rent 当前应付匹配 `rentOrderPayableCents`+gift+coupon、`paid` 幂等、`closed` 拒绝、写 raw/side effect status、`applySideEffects`）；全部子单处理后仍有同组 pending 记录则返回 false（触发微信重试）；`WechatPayCallback` 见 `result.CombineOutTradeNo != ""` 路由到该函数；`QueryPayment` 若 `out_trade_no` 精确记录不存在而 `combine_out_trade_no` 命中记录，则调 `CombineClient.QueryCombineOrder`（不得调 `QueryOrder`），全部子单 `trade_state=SUCCESS` 才返回 `paid:true`；`processPendingRecord` 对 `CombineOutTradeNo != nil` 的记录走 `processPendingCombineRecord`：只调合单查询，子单 SUCCESS 走同一成功记账核心，未付且已超 30 分钟调用 `CloseCombineOrder`（传 combine_appid + 全部子单 mchid/out_trade_no）并将同组 pending 记录置 closed、对应 `reserved` 订单置 cancelled。退款调用点不变（子单 `out_trade_no` 记录仍可走既有 `Refund`）。
5. **前端共享逻辑**：`batchPayment.mjs` 新增 `resolveBatchPayAction(rows)`（D5 规则，含 `blocked_assess`/`too_many`/`blocked_error`/`single`/`combine`/`none`、`orderIds`、`count`、`amountCents`、`message`）；`batchPayment.test.mjs` 新增 R1 用例（4 单全 pay/混合 assess/单行/11 行/error 行/金额=pending/旧路由回归），输出 R1 tokens。
6. **前端汇总页与 QR 组件**：从 `Payment.jsx` 抽取 `PayQrOverlay` 到 `frontend-mobile/src/components/PayQrOverlay.jsx`（导出默认组件，`Payment.jsx` 改 import，保留原行为）；`BatchPayment.jsx` 增加 `isPaying` + `payingRef`、`payAction = resolveBatchPayAction(rows)`、汇总卡下按 `kind==='combine'` 渲染 `data-testid="batch-pay-all"` 按钮「一键支付全部（{count}单） ¥{formatCents(amountCents)}」，`blocked_assess`/`too_many`/`blocked_error` 渲染 `data-testid="batch-combine-hint"` 提示；点击调 `apiFetch(${env.apiBaseUrl}/pay/prepay)` `POST` body `{order_type:'rent', order_ids: payAction.orderIds}` + header `x-client-platform: h5|weapp`；H5 收到 `code_url` `setQrPay({code_url,out_trade_no,amount:payAction.amountCents})` 并复用 `PayQrOverlay`（轮询 `/pay/query`），`onPaid` 关闭浮层 + toast + `loadOrders()`；weapp 收到 `prepay_id` 调 `Taro.requestPayment({appId: pd.app_id || 'wxcb44a1be70e356ed', timeStamp: pd.time_stamp, nonceStr: pd.nonce_str, package: pd.package, signType: pd.sign_type, paySign: pd.pay_sign, success: toast+loadOrders, fail: 复位并 dialog.alert})`；非 20000 / 缺参数 / provider 不匹配均 `dialog.alert` 显式失败，`finally` 以外只成功才保持完成态；逐行 `goRow` 与「去支付/去评测」保留。
7. **前端测试**：新增 `batch-pay-combine-h5-3880.test.jsx`（R2：4 单全 pay 渲染按钮/金额/点击请求体与 header/code_url 浮层/poll paid/重载完成态/连续点击只 1 次/混合评测态隐藏按钮+提示/逐行入口；并运行既有 H5 支付二维码回归 `payment-membership-3400.test.jsx`）；新增 `batch-pay-combine-weapp-3880.test.jsx`（R3：env.isMiniProgram mock + 4 单 detail + prepay JSAPI 响应 + `Taro.requestPayment` spy 参数/成功重载/连续点击/既有 `batch-payment-weapp-3833.test.jsx` 回归）。测试输出对应 tokens。
8. **后端测试**：新增 `backend/handlers/pay_combine_3880_test.go`（全部 `TestCombine3880*`）：4 单夹具 + stub `Client`+`CombineClient`（实现 `CreateCombineNativeOrder`/`CreateCombineJSAPIOrder`/`QueryCombineOrder`/`CloseCombineOrder` 并记录调用参数）+ `wechatpay.SetClientForTesting` + cleanup；覆盖 D2 校验负例、H5 Native/weapp JSAPI 合单、无 openid 拒绝、4 条记录与总额、合单回调 4 单 paid+4 日志+重放幂等+过期金额拒绝、`/api/pay/query` 合单走合单查询、`processPendingRecord` 合单查询/超时关单关闭同组记录取消订单；输出 R4 tokens。
9. **文档同步**：按 D8 更新六份文档（保留 #3833 逐单口径，新增 #3880 一键合单支付、2–10 单限制、混合评测/超限提示、`POST /api/pay/prepay` `order_ids`/响应 additive 字段、合单回调/查询/调度、失败显式提示；微信支付主题文档新增合单支付章节）。
10. **证据与 gate**：新增 `scripts/verify-3880.sh`（source `scripts/verify-lib.sh`，`verify_lib_provenance 3880`/`verify_lib_finish 3880`，支持 `r1..r6|all`；重命令经 `heavy-run.sh --scope host`）；`/work` 在 fix commit 后干净工作树生成 `docs/evidence/3880/R1..R6`、`evidence.json`（含 `checks_applied` baseline 3 + selected 模块）、`pre-ready-3880.json`，跑 `pre-ready-check.sh 3880` PASS 后才可 `status:ready`。

*Model: deepseek/deepseek-flash*

