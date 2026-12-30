## Accepted Plan (Rev 1)

Issue: #3833 — [Bug][Finance] 购物车批量结算只跳首单支付页：4 件合计 21960 元仅显示首单 30 元，其余 3 单未支付
Checks-Index: v1
Tags: bug, status:todo, size:L, code:js, code:go, api-contract, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:L" --files "frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/src/pages/BatchPayment.jsx,frontend-mobile/src/utils/creditFlow.mjs,frontend-mobile/src/utils/batchPayment.mjs,backend/handlers/order.go" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG size:L`（工作量标签不是 checks 模块名；登记于 Decision Lock D9，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`render-smoke-check` 由 R2/R3/R4 真实 jsdom `render(` + `fireEvent` + `screen` + DOM 与 R6 双端 fresh build 承担；`frontend-ui-interaction-check` 由 R2/R3 的按钮可达性/跳转断言承担；`ux-walkthrough` 由 R2/R3/R4 的逐单支付/评测可达路径与 R2 缺失参数负例承担；`contract-check` 无新端点/新 DTO 破坏（仅 GET 详情 additive 字段）；`db-migration-check` 无模型/迁移变更；`i18n-scan` 无新增 locale/翻译键（文案沿用项目中文/既有 t()）；`presentation-contract` 无 section/locale/export 体系变更；`frontend-diag` 已按源码根因直修（非模糊 Console 报错）。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `sed` / `grep` / selector / `api-endpoint-check.sh`），未运行 `go build`/`go test`/`npm`/`vitest`/`eslint`/`make`/全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 尾部近期上下文（#3819/#3818 等，无与 #3833 冲突的既有结论）。
> * `[Core Update Required]`：无（Issue 与核心文档不冲突；核心文档对多单支付尚无口径，计划按一致性要求同步补充 `docs/spec/features.md` / `docs/spec/ui/ui.md` / `docs/spec/api/api.md`，属正常文档同步，非核心修改冲突）。

## 0. 现状核对（只读，baseline 当前 HEAD `bcec60e3f` / 预生产 build `2ad235b5c`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | H5 批量下单成功分支只取 `orders[0].order_id` 与 `orders[0].requires_assessment` 调 `resolvePostOrderRoute`，直接 `navigate('/payment?type=rent&id=<首单>')`；其余订单成为 `reserved` 且无后续支付引导 | `frontend-mobile/src/pages/Checkout.jsx:950-966`；`frontend-mobile/src/utils/creditFlow.mjs:193-203` | 首单金额被当成购物车合计；其余订单无支付/评测入口 |
| F2 | weapp 批量下单成功分支同样只取 `orders[0]` 并 `Taro.redirectTo` 首单支付/评测页 | `frontend-mobile/src/pages-weapp/Checkout.jsx:874-891` | weapp 同缺陷；两端独立副本必须同批修 |
| F3 | 后端 `POST /api/user/orders/batch` 每件生成独立订单，响应 `data.orders[]` 含每单 `order_id/amount/status/requires_assessment` 与 `total_amount`；`amount` 为元（`orderAmount := rentSubtotal + deposit + shippingFee`，`deposit` 为元），而 `GET /api/orders/:id` 金额为分（`deposit` 为 Cents、`pricing_breakdown.total_amount` 为分） | `backend/handlers/user_rental.go:1436,1562-1570,1578-1585`；`backend/handlers/payment_calculate.go::loadRentPayment` | 缺多单聚合展示与逐单状态；前端不能把批量响应 `amount` 与支付页分口径混用 |
| F4 | `GET /api/orders/:id` 已有 `order_no/instrument_name/status/deposit/shipping_fee/pricing_breakdown/credit_state/deposit_tier/deposit_credit_path`，但未返回 `requires_assessment`、应付合计（分）与 `payment_deadline`；后台唯一应付口径 `rentOrderPayableCents`（= 租金 + deposit + shipping）与 `services.RequiresCreditAssessment` 已存在 | `backend/handlers/order.go:850-905`；`backend/handlers/payment_calculate.go:171-183`；`backend/services/payscore_gate.go:40-52` | 批量汇总页需要逐单展示应付金额/是否需要评测/支付截止；只能各自前端重算，违反「单一权威」 |
| F5 | 支付页成功后落点固定：H5 `/success?order_id=...`（除 membership/repair_service），weapp `/pages-weapp/success/index?order_id=...`；无 `return_path` 回跳能力 | `frontend-mobile/src/pages/Payment.jsx:414-432`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:470-527` | 逐单支付完无法回到批量汇总继续支付其余订单 |
| F6 | 评测页已支持 `return_path`（`buildAssessmentRoute` 编码 + `decodeReturnPath` 解码 + `toWeappRoute` 映射）；`resolvePostOrderRoute` 已有 #3172 唯一判定但只接受单订单入参 | `frontend-mobile/src/utils/creditFlow.mjs:180-215`；`frontend-mobile/src/pages/CreditAssessment.jsx:34-85` | 可复用 `return_path` 机制实现批量汇总页回跳；但需新增多单路由判定 |
| F7 | 路由/页面注册：H5 `App-H5.jsx` React Router + app.config `h5Pages` 需配套 `pages/<kebab>/index.tsx` 薄壳；weapp `app.config.ts` 的 `weappPages` + `pages-weapp/<kebab>/index.tsx` + `index.config.ts`；跨端路径映射唯一源 `platform/navigation.js` 的 `ROUTE_MAP` | `frontend-mobile/src/App-H5.jsx:301-304`；`frontend-mobile/src/app.config.ts:1-120`；`frontend-mobile/src/platform/navigation.js:1-60`；`AGENTS.md`「页面注册一致性（#1989）」 | 新批量支付页必须两端同步注册 + 映射，否则 weapp 导航静默失败/H5 构建失败 |
| F8 | 既有测试盲区：`checkout-post-order-3172.test.jsx` 的批量用例只构造 1 个订单 `orders:[{order_id:'o-3172'}]`，未覆盖 4 件多单；无批量支付汇总页渲染、无 `return_path` 支付回跳、无 GetOrder 应付/评测字段接口回归 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:126-158` | 缺陷因单订单夹具漏过；需新增多单 H5/weapp 渲染 + 接口 + 构建探针证据 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 批量结算后支付确认页展示全部 4 单及合计 21960 元 | 新增共享批量支付汇总页（H5 `/batch-payment?order_ids=...` / weapp `/pages-weapp/batch-payment/index`）：Checkout 批量创建返回 >1 个有效订单时跳该页；页面逐单拉取 `GET /api/orders/:id`（`logs_limit=0`），展示每单乐器/订单号/金额/状态，并展示「订单合计」与「待支付合计」；R2/R3 渲染断言 4 行与 `¥21960.00` |
| 支持一次完成全部订单支付（或明确展示每单待付并提供可达的逐单支付入口） | 按 Issue 允许的第二种方案（D1）：逐单入口可达——每单按状态与信用评测态显示「去支付」或「去评测」，点击走既有支付/评测页（`/payment?type=rent&id=<id>&return_path=...` 或 `/credit-assessment?order_id=<id>&return_path=...`）；已支付/已取消行不显示支付动作；全部支付后显示完成态与「查看我的订单」；不新增合单微信支付事务 |
| 不得静默只支付首单、把其余订单留在未支付态 | 删除 Checkout 两端“只取 `orders[0]` 跳首单”路径，改为 `resolveOrdersPostOrderRoute`：>1 单必进汇总页；汇总页不依赖首单金额，展示全量订单与合计；支付成功带 `return_path` 回汇总页并重新拉取状态；R2/R3 负例断言路由不是首单 `/payment?type=rent&id=o1` |
| 若不允许混合/多单一次支付，需在下单前拆单并明确提示，不得创建多单后只跳首单 | 不拆单（服务端 batch 事务保持原子建单语义）；采用明确的「批量支付汇总 + 逐单可达入口」方案，D1 记录该决策 |
| 补齐 H5/weapp 真实渲染与接口回归测试，覆盖 4 件混合押金购物车场景 | R1 纯逻辑表驱动（4 单混合押金/混合评测/合计/负例）；R2 H5 真实 `render(` Checkout 路由 + 汇总页 4 行/合计/动作；R3 weapp 真实 `render(`（含 Taro 导航）Checkout 路由 + 汇总页；R4 支付 `return_path` 回跳（H5/weapp）；R5 `GET /api/orders/:id` additive 字段 Go 接口回归；R6 ESLint + fresh H5/weapp 构建 + wxml 原生标签/禁区类探针；R7 文档同步静态审计 |

## Decision Lock

| # | 决策 | 决策人 | 依据 / 锁定条件 |
|---|---|---|---|
| D1 | **支付方案选型**：采用 Issue 明确允许的「明确展示每单待付并提供可达的逐单支付入口」——新增批量支付汇总页列出全部订单及合计，逐单进入既有支付/评测页；**不做**单笔微信合单支付事务（需新支付产品接入、跨订单分账/回调分发，超出本单） | Architect | Issue 正文「或明确展示每单待付并提供可达的逐单支付入口」；既有 `POST /api/pay/prepay` 按订单建 `out_trade_no` 与回调记账，单笔合单会改支付模型 |
| D2 | **多单路由唯一判定**：`creditFlow.mjs` 新增 `resolveOrdersPostOrderRoute({ orders })`：有效订单 id >1 → `{kind:'batch', path:'/batch-payment?order_ids=id1,id2,...'}`；==1 → 复用既有 `resolvePostOrderRoute` 保持单订单/单件行为不变；0 个有效 id → 回退既有单订单判定（缺失 id 走 fail-closed 评测页） | Architect | #3172 D1 要求「下单后路由唯一判定」；现有 4 调用点复用同一 helper；单订单既有用例保持绿 |
| D3 | **后端只做 additive 只读扩展**：`GET /api/orders/:id` 的 `data` 追加 `requires_assessment`（`services.RequiresCreditAssessment(order.DepositTier, order.DepositCreditPath, orderDepositCents(&order), wechatpay.CreditAssessmentEnabled())`）、`payable_amount`（分，`rentOrderPayableCents(order)`，无 `pricing_breakdown` 时回落 `order.Deposit+order.ShippingFee`，与 `POST /api/pay/calculate` 的 `amount` 同源）、`payment_deadline`（RFC3339 或 null）；不新增端点、不改既有字段语义/可见性 | Architect | #3515 D-9 additive 先例；`rentOrderPayableCents` 已是 #3516 D-4 应付唯一权威；批量汇总页只消费该字段，禁止前端复制金额公式 |
| D4 | **混合评测态按单处理**：汇总页每行独立判定——`status=reserved` 且 `assessmentEnabled && requires_assessment===true && credit_state !== 'approved'` → 动作「去评测/查看评测/重新评测」跳 `/credit-assessment`（带 `return_path` 回汇总页）；其余 reserved → 「去支付」跳 `/payment`；`cancelled` 显示已取消；非 reserved 非 cancelled 显示已支付/后续态且无支付动作。`requires_assessment` 缺失或旧后端时保守落到支付页（支付页自身 `/pay/calculate` + `credit-status` 仍会做 40320/credits 闸门），不因单行状态阻塞其他行 | Architect | #3172 D2/D3（能力位缺 key 按启用、停用放行）；旧后端兼容；Issue「不得静默…其余 3 单」 |
| D5 | **支付/评测回跳**：支付页新增可选 `return_path`（H5 query / weapp router params；`safeReturnPath` 仅接受单斜杠开头相对路径，拒绝 `//` 与外部 URL）。仅当 `pType==='rent'` 且合法 `return_path` 时支付成功后跳回该路径（H5 `navigate(returnPath,{replace:true})` / weapp `redirectTo(toWeappRoute(returnPath))` 失败兜底成功页）；无 `return_path` 保持 `/success?order_id=...` 既有行为。租金支付页内的评测入口也携带原 `return_path` 链（`buildPaymentRoute({orderId, returnPath})`），评测通过后回支付页再回汇总页 | Architect | 既有 #2411 `decodeReturnPath` / `toWeappRoute` 机制；不改变其它支付类型（membership/repair_service/damage）落点 |
| D6 | **汇总页数据与入口约定**：批量创建后响应 `orders` 的顺序仅用于生成 `order_ids`；汇总页以 `order_ids` 为唯一输入（query，不落本地 storage 快照），逐单 `GET /api/orders/:id?logs_limit=0` 取实时状态/金额/评测态；页面刷新或重进可恢复（URL 可重放）；单请求失败该行显示加载失败且不阻塞其它行；缺失/非法 `order_ids` 显示「缺少订单信息」+ 返回我的订单入口 | Architect | #1674 query 参数约定；避免本地快照过期/伪造；接口幂等 |
| D7 | **前端平台一致性**：新增共享页 `frontend-mobile/src/pages/BatchPayment.jsx`（唯一业务逻辑源，H5 与 weapp 共用），只使用 Taro `View/Text/Button/ScrollView` + platform API；weapp 薄壳 `pages-weapp/batch-payment/index.tsx`（`useIdentityGuard` + `PageShell`）与 H5 薄壳 `pages/batch-payment/index.tsx`；两端 `app.config.ts`/App-H5 路由/`ROUTE_MAP` 同批注册；样式只用内联样式，不新增 weapp 禁区 class/原生 HTML 交互标签 | Architect | AGENTS.md 跨端复用架构、页面注册一致性 #1989、weapp 样式禁区 #1831、流程可达性审计 |
| D8 | **文档口径同步**：`docs/cases/cart.md` 新增「批量结算支付（#3833）」；`docs/cases/cases.md` §1.5 批量下单更新多单落点；`docs/spec/ui/ui.md` 新增批量支付汇总页章节；`docs/spec/api/api.md` §6.5 GetOrder additive 字段；`docs/spec/features.md` §6 批量下单流程说明。五份文档均以本计划验收口径为 target_semantics | Architect | Core Document Consistency 扫描；Issue 期望即权威 |
| D9 | **未知标签登记**：selector 报 `WARN:CHECK_UNKNOWN_TAG size:L`；`size:*` 是工作量标签（由 `workload-label.sh` 管理），不是 checks 模块名。未选模块按上文 SKIP 最小步骤执行，不静默忽略 | Architect | checks index 规则（#346） |

## Out of Scope

- 微信支付合单/一次扣款事务、跨订单 `out_trade_no` 合并与回调分发（D1 选型排除；如 Owner 要求合单支付另立 Issue）。
- 批量下单前拆单/拆单提示产品方案（不采用；保持批量事务建单）。
- PC 管理后台批量支付/订单汇总页（PC 不作顾客下单端）。
- 改变单件下单/单订单（`orders.length===1`）的下单后路由、评测 fail-closed 判定与既有 #3172 用例断言（保持）。
- 其它支付类型（membership/repair_service/repair/damage/refund/payment_shortfall/renewal）的支付落点与 `return_path` 行为（仅 `pType==='rent'` 生效）。
- 预生产/生产发布、真机人工走查与微信支付后台操作（部署侧，工作完成后由预生产冒烟/人工验收承担）。
- 修改既有支付金额公式、押金档位、信用评测规则、批量下单事务/定价语义。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 购物车勾选 4 件下单后只进入首单支付页，金额仅 ¥30（合计 21960） | H5 批量结算提交成功后 | `Checkout.jsx` 批量成功分支只取 `orders[0]` 调 `resolvePostOrderRoute` | `checkout-post-order-3172.test.jsx` 批量夹具只有 1 个订单 | weapp `pages-weapp/Checkout.jsx` 批量成功分支（独立副本） | `creditFlow.mjs::resolveOrdersPostOrderRoute` + 两端 Checkout 调用点 | R1 纯逻辑：4 单→batch 路由、旧首单逻辑负例；R2/R3 真实渲染断言路由非首单 | 多单夹具进入渲染回归；唯一路由 helper 覆盖 orders[] |
| weapp 同样只跳首单支付页 | weapp 批量结算提交成功后 | weapp Checkout 复制了 `orders[0]` 逻辑 | 与 F1 相同（单订单夹具） | H5 副本；未来任何 batchCreate 调用点 | 两端同批改为 `resolveOrdersPostOrderRoute` + `toWeappRoute` | R3 weapp jsdom 渲染断言 `Taro.redirectTo` 落 `/pages-weapp/batch-payment/index?order_ids=...` | H5/weapp 双测试文件；`ROUTE_MAP` 注册 `/batch-payment` 并断言 |
| 其余 3 单停留在 reserved 且前端无任何支付入口/提醒 | 用户只支付首单或离开支付页 | 无批量支付汇总页；支付成功固定落 `/success` | 无多单汇总页渲染/回跳/接口回归测试 | 单订单支付页、MyLeases 待支付入口（不承担汇总） | 新增共享 `BatchPayment.jsx` + `batchPayment.mjs` 逐单动作/合计；`return_path` 回跳 | R2/R3 断言 4 行 + `¥21960.00` + 逐单动作数；R4 支付成功后回汇总页非 `/success` | 汇总页以 `order_ids` 实时拉取状态；测试覆盖混合状态与全部已支付 |
| 混合 `requires_assessment`（部分待评测/部分已通过/部分无需评测）导致整批被首单状态误路由 | 4 件混合押金购物车（0 押金与高押金混合） | 只读取 `orders[0].requires_assessment`；#3172 计划已明示混合态留待后续 | 既有用例无混合评测态 | 单件下单（只需单订单判定）；评测页/支付页各自闸门 | 汇总页逐行根据 `requires_assessment`+`credit_state`+`assessmentEnabled` 选「去评测/去支付」；`GET /api/orders/:id` 下发权威 `requires_assessment` | R1 表驱动混合态计数=2 pay + 2 assess；R2/R3 行级动作断言 | 后端复用 `RequiresCreditAssessment` 唯一谓词；测试固定混合夹具 |
| 汇总页金额与支付页/购物车合计不一致（元/分混用或前端重算） | 汇总页尝试从批量响应 `amount`/详情字段自行拼金额 | 批量响应 `amount` 为元，详情/支付页为分；缺少后端单一应付字段 | 无接口字段/金额口径回归测试 | 支付页 `loadRentPayment` / `rentOrderPayableCents`；订单详情金额展示 | `GET /api/orders/:id` 追加 `payable_amount`（分，复用 `rentOrderPayableCents`）与 `payment_deadline`；前端只 `formatCents(payable_amount)` | R5 Go 接口测试断言 `BACKEND_PAYABLE_CENTS=627000` 与无 PB 回落 `600000`；R1/R2 断言合计 2196000 分→`¥21960.00` | additive 字段走单一权威函数；计划锁死单位（分） |
| 逐单支付完成后无法继续支付剩余订单，再次只看到成功页 | 点首单「去支付」成功后被送到 `/success` | 支付成功落点硬编码 `/success?order_id=...`，无回跳参数 | 无支付 `return_path` 回归 | H5 `Payment.jsx`、weapp `pages-weapp/payment/Payment.jsx`、评测页已有 `return_path` 机制 | 两端支付页支持安全 `return_path`（仅 rent），成功后回汇总页；评测链保留原 return_path | R4 真实渲染：带 return_path 落汇总页、无 return_path 落 `/success`（H5/weapp 各 1 正 1 默认） | 汇总页每次显示重新拉取状态；测试覆盖默认落点不回归 |
| 汇总页部署后 weapp 点击无反应/H5 构建缺模块（页面未注册） | 新路由只加 H5 React Router 或只加页面文件 | 未同步 app.config `weappPages/h5Pages`、薄壳、`ROUTE_MAP`、原生导航标题 | 既有 smoke 只检查临界页，未含新页 | 其它共享页（CreditAssessment）注册模式 | 同步注册 `pages/batch-payment` 与 `pages-weapp/batch-payment`（含 `index.config.ts`）、App-H5 route、`ROUTE_MAP`；共享页只用 Taro 组件+内联样式 | R6 断言 APP_CONFIG_PAGES_OK=1、fresh build:h5/weapp 成功、wxml 原生标签=0、禁区类=0 | 页面注册清单检查 + 双端 build 探针；AGENTS #1989 规则 |
| 汇总页缺失/非法 `order_ids` 或单个订单接口失败时白屏/死路 | 外部直链、截断分享、订单被取消/接口 5xx | 页面直接解构 params/批量 Promise 无兜底 | 无负例渲染用例 | 其它 query 参数页（Payment #3394 / Detail #3395 的缺参直达） | `parseOrderIds` 去重去空；缺参渲染「缺少订单信息」+ 返回我的订单；单行失败隔离不阻塞其他行 | R1 解析负例；R2 缺参渲染断言 `H5_BATCH_MISSING_IDS=1` | 测试覆盖缺参/空串/重复 id/非 UUID 脏值 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 多单路由/汇总纯逻辑 | `frontend-mobile/src/utils/creditFlow.mjs` / `frontend-mobile/src/utils/batchPayment.mjs` | `resolveOrdersPostOrderRoute` / `resolveBatchOrderRow` / `summarizeBatchOrders`（node --test） | 4 单混合押金 30/6270/9390/6270 元 + 混合 requires_assessment/credit_state | H5+weapp 共用纯逻辑 | 4 单→batch 路由含 4 个 id 且非首单支付；单订单保持原 payment/assessment；合计 2196000 分；2 pay + 2 assess 动作；缺参/重复 id 解析正确 | `bash scripts/verify-3833.sh r1` → `docs/evidence/3833/R1-batch-logic.txt` |
| R2 H5 批量路由与汇总真实渲染 | `frontend-mobile/src/pages/Checkout.jsx` / `frontend-mobile/src/pages/BatchPayment.jsx` | H5 `/checkout` → `/batch-payment?order_ids=...`（MemoryRouter + jsdom render） | 4 单批量成功返回；汇总页 4 单混合状态 + 1 单已支付；缺失 order_ids | H5（render + fireEvent + screen + DOM） | Checkout 落 `/batch-payment?order_ids=o1,o2,o3,o4` 而非首单 `/payment`；汇总页渲染 4 行 + `¥21960.00` + 2 个去支付 + 2 个去评测且带编码 return_path；已支付行无支付按钮；缺参显示缺少订单信息 | `bash scripts/verify-3833.sh r2` → `docs/evidence/3833/R2-h5-batch-payment.txt` |
| R3 weapp 批量路由与汇总真实渲染 | `frontend-mobile/src/pages-weapp/Checkout.jsx` / `frontend-mobile/src/pages/BatchPayment.jsx` | weapp Checkout `Taro.redirectTo` → `/pages-weapp/batch-payment/index?order_ids=...`；汇总页 `Taro.navigateTo`（jsdom render + fireEvent + DOM） | 4 单批量成功；汇总页 4 单混合状态；点击去支付/去评测；1 单已支付 | weapp（render + fireEvent + screen + DOM；env.isMiniProgram mock） | 重定向 url 为 weapp 批量页且含全部 4 id；汇总页 4 行 + `¥21960.00`；点击去支付 navigateTo weapp 支付页含 return_path；点击去评测 navigateTo weapp 评测页含 return_path；已支付行无支付动作 | `bash scripts/verify-3833.sh r3` → `docs/evidence/3833/R3-weapp-batch-payment.txt` |
| R4 支付成功按 return_path 回汇总页 | `frontend-mobile/src/pages/Payment.jsx` / `frontend-mobile/src/pages-weapp/payment/Payment.jsx` | `/payment?type=rent&id=...&return_path=...` 与 weapp `/weapp-payment?...&return_path=...`（jsdom render + fireEvent） | rent 支付成功带合法 return_path / 不带 return_path | H5 + weapp | H5 带 return_path 落 `/batch-payment?order_ids=o1,o2` 而非 `/success`；weapp redirectTo `/pages-weapp/batch-payment/index?order_ids=o1,o2`；两端默认仍落各自 `/success?order_id=...` | `bash scripts/verify-3833.sh r4` → `docs/evidence/3833/R4-payment-return.txt` |
| R5 订单详情 additive 应付/评测/截止字段 | `backend/handlers/order.go` | `GET /api/orders/:id`（Go handler 接口回归） | 订单 deposit=600000 分、PB total_amount=27000 分、full/payscore；PAYSCORE_ENFORCE=true/false；无 PB 历史单 | backend Go | 200/20000；启用时 requires_assessment=true、payable_amount=627000 分、payment_deadline 非空；停用时 requires_assessment=false；无 PB 回落 payable_amount=600000 分 | `bash scripts/verify-3833.sh r5` → `docs/evidence/3833/R5-backend-order-fields.txt` |
| R6 前端 lint/双端构建/产物探针 | `frontend-mobile/src/pages/BatchPayment.jsx` / `frontend-mobile/src/app.config.ts` / `frontend-mobile/src/App-H5.jsx` | Node 22 ESLint + fresh `npm run build:h5` + `npm run build:weapp` + wxml DOM 探针 + 页面注册断言 | fix commit 后干净工作树 | H5 + weapp 构建产物 | ESLint exit 0 且 no-undef=0；H5/weapp build exit 0；dist-weapp 不含原生 HTML 交互/媒体标签（排除 base.wxml）；新页面新增禁区类=0；app.config/App-H5/ROUTE_MAP/薄壳注册齐全 | `bash scripts/verify-3833.sh r6` → `docs/evidence/3833/R6-build-probe.txt` |
| R7 文档口径同步 | `docs/cases/cart.md` / `docs/cases/cases.md` / `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/spec/features.md` | 静态文档审计（grep 关键契约句） | 文档已写入 #3833 口径 | 文档 | 五份文档均含多单路由/汇总页/逐单入口/return_path/additive 字段/批量流程说明；缺失任一关键句相应 token 归零 | `bash scripts/verify-3833.sh r7` → `docs/evidence/3833/R7-docs-sync.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） |
|---|---|---|---|
| R1 | node --test：4 单 `{o1:30,o2:6270,o3:9390,o4:6270}`（分 3000/627000/939000/627000），mixed requires_assessment + credit_state，单价/多单/重复/空值/缺字段；旧首单逻辑负例 | `bash scripts/verify-3833.sh r1`（`node --test src/utils/creditFlow.test.mjs src/utils/batchPayment.test.mjs`） | `docs/evidence/3833/R1-batch-logic.txt` |
| R2 | jsdom MemoryRouter：批量 mock 返回 4 orders；`GET /api/orders/:id` 4 个详情（混合 assess/paid/payable_amount）+ 缺参入口 | `bash scripts/verify-3833.sh r2`（vitest `scripts/page-smoke/batch-payment-h5-3833.test.jsx`） | `docs/evidence/3833/R2-h5-batch-payment.txt` |
| R3 | jsdom（weapp env mock）：4 单批量 mock + 4 个详情；Taro navigateTo/redirectTo spy | `bash scripts/verify-3833.sh r3`（vitest `scripts/page-smoke/batch-payment-weapp-3833.test.jsx`） | `docs/evidence/3833/R3-weapp-batch-payment.txt` |
| R4 | H5/weapp Payment jsdom：`type=rent` 0 元或 prepay 成功桩；带 `return_path=/batch-payment?order_ids=o1,o2` 与不带两组 | `bash scripts/verify-3833.sh r4`（vitest `scripts/page-smoke/batch-payment-return-3833.test.jsx`） | `docs/evidence/3833/R4-payment-return.txt` |
| R5 | `testfixtures.SetupTestDB` + `SeedOrderParents`：订单 deposit=600000 分、PB `total_amount=27000`、full/payscore、PaymentDeadline；`PAYSCORE_ENFORCE=true/false`；无 PB 历史单 | `bash scripts/verify-3833.sh r5`（`cd backend && go test ./handlers -run 'TestGetOrder_PayableAssessment_3833' -count=1 -v`） | `docs/evidence/3833/R5-backend-order-fields.txt` |
| R6 | fix commit 后干净工作树；Node 22 + node_modules；变更源文件列表；清空 dist-h5/dist-weapp 后 fresh build；扫描 dist-weapp/**/*.wxml（排除 base.wxml）与新页面禁区类 | `bash scripts/verify-3833.sh r6`（ESLint + fresh H5/weapp build + 探针） | `docs/evidence/3833/R6-build-probe.txt` |
| R7 | 五份文档写入 #3833 关键契约句；grep 逐份断言 | `bash scripts/verify-3833.sh r7`（文档静态审计） | `docs/evidence/3833/R7-docs-sync.txt` |

### Assertions

- **R1**：`BATCH_ROUTE_KIND_BATCH=1`、`BATCH_ROUTE_IDS=4`、`BATCH_ROUTE_SINGLE_PAY=1`、`BATCH_ROUTE_SINGLE_ASSESS=1`、`BATCH_TOTAL_CENTS=2196000`、`BATCH_PAY_ACTION_COUNT=2`、`BATCH_ASSESS_ACTION_COUNT=2`、`BATCH_RETURN_PATH_PRESERVED=1`、`BATCH_NEG_FIRST_ONLY_DIFF=1`、`R1_NODE_TEST_EXIT=0`；用户面语义：4 单混合押金合计 21960 元（分 2196000），路由指向批量汇总而非首单支付。
- **R2**：`H5_CHECKOUT_BATCH_ROUTE=1`、`H5_CHECKOUT_NOT_FIRST_ONLY=1`、`H5_BATCH_ROWS=4`、`H5_BATCH_TOTAL_OK=1`、`H5_BATCH_PAY_ACTIONS=2`、`H5_BATCH_ASSESS_ACTIONS=2`、`H5_BATCH_PAY_RETURN_PATH=1`、`H5_BATCH_PAID_ROW=1`、`H5_BATCH_MISSING_IDS=1`、`H5_VITEST_EXIT=0`；用户面语义：render DOM 含 4 个乐器行与 `¥21960.00`，每行待付/待评测按钮可见且链接含全部 order_ids 的 return_path。
- **R3**：`WEAPP_CHECKOUT_BATCH_ROUTE=1`、`WEAPP_CHECKOUT_NOT_FIRST_ONLY=1`、`WEAPP_BATCH_ROWS=4`、`WEAPP_BATCH_TOTAL_OK=1`、`WEAPP_BATCH_PAY_NAV=1`、`WEAPP_BATCH_ASSESS_NAV=1`、`WEAPP_BATCH_PAID_ROW=1`、`WEAPP_VITEST_EXIT=0`；用户面语义：weapp render DOM 含 4 行与 `¥21960.00`，点击去支付/去评测调用 Taro.navigateTo 到完整 `/pages-weapp/...` 路径且带 return_path。
- **R4**：`H5_PAYMENT_RETURN_BATCH=1`、`H5_PAYMENT_DEFAULT_SUCCESS=1`、`WEAPP_PAYMENT_RETURN_BATCH=1`、`WEAPP_PAYMENT_DEFAULT_SUCCESS=1`、`R4_VITEST_EXIT=0`；用户面语义：带 return_path 的租金支付成功落批量汇总页，不带 return_path 仍落成功页。
- **R5**：`BACKEND_REQUIRES_ASSESS_TRUE=1`、`BACKEND_REQUIRES_ASSESS_FALSE=1`、`BACKEND_PAYABLE_CENTS=627000`、`BACKEND_LEGACY_PAYABLE_CENTS=600000`、`BACKEND_DEADLINE_EMITTED=1`、`BACKEND_GO_TEST_EXIT=0`；接口语义：additive 字段与 `/api/pay/calculate` 同源分口径。
- **R6**：`LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`BUILD_H5_EXIT=0`、`BUILD_WEAPP_EXIT=0`、`WXML_NATIVE_TAGS=0`、`WEAPP_FORBIDDEN_CLASSES=0`、`APP_CONFIG_PAGES_OK=1`。
- **R7**：`DOCS_CASES_CART=1`、`DOCS_CASES_BATCH=1`、`DOCS_UI_SPEC=1`、`DOCS_API_SPEC=1`、`DOCS_FEATURES=1`、`DOCS_SYNC_EXIT=0`。
- **provenance**：7 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3833` 对账。证据在 fix commit 之后、干净工作树重生成。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R2/R3/R4 的真实 `render(`/`fireEvent` 证据；不得在产物留下全量 `go test ./...` 或全量 smoke 痕迹。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3833/R1-batch-logic.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R2-h5-batch-payment.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R3-weapp-batch-payment.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R4-payment-return.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R5-backend-order-fields.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R6-build-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/R7-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3833/pre-ready-3833.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3833.sh r1` | `docs/evidence/3833/R1-batch-logic.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BATCH_ROUTE_KIND_BATCH=1` `BATCH_ROUTE_IDS=4` `BATCH_ROUTE_SINGLE_PAY=1` `BATCH_ROUTE_SINGLE_ASSESS=1` `BATCH_TOTAL_CENTS=2196000` `BATCH_PAY_ACTION_COUNT=2` `BATCH_ASSESS_ACTION_COUNT=2` `BATCH_RETURN_PATH_PRESERVED=1` `BATCH_NEG_FIRST_ONLY_DIFF=1` `R1_NODE_TEST_EXIT=0` | 10 个 token 取断言列值 | 把 `resolveOrdersPostOrderRoute` 改回首单逻辑 → `BATCH_ROUTE_KIND_BATCH=0`/`BATCH_ROUTE_IDS=1`；把金额改回元混用 → `BATCH_TOTAL_CENTS` 非 2196000；缺 return_path 保留 → `BATCH_RETURN_PATH_PRESERVED=0`；node --test 失败 → `R1_NODE_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3833.sh r2` | `docs/evidence/3833/R2-h5-batch-payment.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_CHECKOUT_BATCH_ROUTE=1` `H5_CHECKOUT_NOT_FIRST_ONLY=1` `H5_BATCH_ROWS=4` `H5_BATCH_TOTAL_OK=1` `H5_BATCH_PAY_ACTIONS=2` `H5_BATCH_ASSESS_ACTIONS=2` `H5_BATCH_PAY_RETURN_PATH=1` `H5_BATCH_PAID_ROW=1` `H5_BATCH_MISSING_IDS=1` `H5_VITEST_EXIT=0` | 10 个 token 取断言列值 | Checkout 仍跳首单 → `H5_CHECKOUT_NOT_FIRST_ONLY=0`；汇总页只渲染首单 → `H5_BATCH_ROWS=1`；金额不显示 21960.00 → `H5_BATCH_TOTAL_OK=0`；动作分类错/缺 return_path → 对应 token 为 0；缺参白屏 → `H5_BATCH_MISSING_IDS=0`；vitest 失败 → `H5_VITEST_EXIT` 非 0；旧首单路径以真实 render 负例自证伪 | dev |
| R3 | `bash scripts/verify-3833.sh r3` | `docs/evidence/3833/R3-weapp-batch-payment.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_CHECKOUT_BATCH_ROUTE=1` `WEAPP_CHECKOUT_NOT_FIRST_ONLY=1` `WEAPP_BATCH_ROWS=4` `WEAPP_BATCH_TOTAL_OK=1` `WEAPP_BATCH_PAY_NAV=1` `WEAPP_BATCH_ASSESS_NAV=1` `WEAPP_BATCH_PAID_ROW=1` `WEAPP_VITEST_EXIT=0` | 8 个 token 取断言列值 | weapp 重定向仍为 `/pages-weapp/payment/index` 首单 → `WEAPP_CHECKOUT_BATCH_ROUTE=0`；汇总页点击走 H5 路径或未导航到 `/pages-weapp/...` → `WEAPP_BATCH_PAY_NAV=0`/`WEAPP_BATCH_ASSESS_NAV=0`；只渲染首单/金额错/已支付行仍有支付动作 → 对应 token 为 0；vitest 失败 → `WEAPP_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3833.sh r4` | `docs/evidence/3833/R4-payment-return.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_PAYMENT_RETURN_BATCH=1` `H5_PAYMENT_DEFAULT_SUCCESS=1` `WEAPP_PAYMENT_RETURN_BATCH=1` `WEAPP_PAYMENT_DEFAULT_SUCCESS=1` `R4_VITEST_EXIT=0` | 5 个 token 取断言列值 | 带 return_path 仍落 `/success` → `*_RETURN_BATCH=0`；无 return_path 被误改落批量页 → `*_DEFAULT_SUCCESS=0`；vitest 失败 → `R4_VITEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3833.sh r5` | `docs/evidence/3833/R5-backend-order-fields.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_REQUIRES_ASSESS_TRUE=1` `BACKEND_REQUIRES_ASSESS_FALSE=1` `BACKEND_PAYABLE_CENTS=627000` `BACKEND_LEGACY_PAYABLE_CENTS=600000` `BACKEND_DEADLINE_EMITTED=1` `BACKEND_GO_TEST_EXIT=0` | 6 个 token 取断言列值 | GetOrder 未下发 `requires_assessment`/`payable_amount`/`payment_deadline` → token 缺失或 0；金额用元而非分 → `BACKEND_PAYABLE_CENTS` 非 627000；旧单回落缺失 → `BACKEND_LEGACY_PAYABLE_CENTS` 非 600000；Go 测试失败 → `BACKEND_GO_TEST_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3833.sh r6` | `docs/evidence/3833/R6-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LINT_EXIT=0` `LINT_NO_UNDEF=0` `BUILD_H5_EXIT=0` `BUILD_WEAPP_EXIT=0` `WXML_NATIVE_TAGS=0` `WEAPP_FORBIDDEN_CLASSES=0` `APP_CONFIG_PAGES_OK=1`；DOM 探针扫描 dist-weapp wxml（排除 base.wxml）与页面注册静态断言 | 7 个 token 取断言列值 | 任一变更源文件 no-undef>0 或 eslint 非 0；H5/weapp fresh build 失败或复用旧 dist；wxml 命中 `<div/span/img/button/input/textarea/p/select/a>`（排除 base.wxml）→ `WXML_NATIVE_TAGS` 非 0；新页面出现 weapp 禁区类（space-y/space-x/w-1/2/任意值/变体/透明度）→ `WEAPP_FORBIDDEN_CLASSES` 非 0；漏注册 app.config/App-H5/ROUTE_MAP/薄壳 → `APP_CONFIG_PAGES_OK=0` | dev |
| R7 | `bash scripts/verify-3833.sh r7` | `docs/evidence/3833/R7-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOCS_CASES_CART=1` `DOCS_CASES_BATCH=1` `DOCS_UI_SPEC=1` `DOCS_API_SPEC=1` `DOCS_FEATURES=1` `DOCS_SYNC_EXIT=0` | 6 个 token 取断言列值 | 任一文档未写入多单汇总/逐单入口/return_path/additive 字段关键句 → 对应 token 为 0；只改代码不改文档 → `DOCS_SYNC_EXIT` 非 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3833 正文：4 件购物车批量下单金额 30/6270/9390/6270 元合计 21960 元；支付页仅显示首单 30 元、其余 3 单 `reserved` 无支付入口；期望「展示全部 4 单及合计 21960 元，并支持一次完成全部订单支付（或明确展示每单待付并提供可达的逐单支付入口）；不得静默只支付首单；补齐 H5/weapp 真实渲染与接口回归测试」。
  2. 实现真值（当前 HEAD `bcec60e3f`）：`frontend-mobile/src/pages/Checkout.jsx:950-966`（H5 批量只取 `orders[0]`）、`frontend-mobile/src/pages-weapp/Checkout.jsx:874-891`（weapp 同缺陷）、`frontend-mobile/src/utils/creditFlow.mjs:180-203`（`buildAssessmentRoute`/`resolvePostOrderRoute`）、`frontend-mobile/src/pages/Payment.jsx:414-432` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:470-527`（成功落点）、`backend/handlers/user_rental.go:1436,1562-1585`（批量响应与元/分口径）、`backend/handlers/order.go:850-905`（GetOrder 响应 map）、`backend/handlers/payment_calculate.go:171-183`（应付唯一权威 `rentOrderPayableCents` 与 `loadRentPayment`）、`backend/services/payscore_gate.go:40-52`（`RequiresCreditAssessment` 唯一谓词）。
  3. 路由/页面注册真值：`frontend-mobile/src/App-H5.jsx:301-304`（payment/credit-assessment route 模式）、`frontend-mobile/src/app.config.ts`（weappPages/h5Pages 清单）、`frontend-mobile/src/platform/navigation.js`（`ROUTE_MAP` 与 `toWeappRoute`）、`AGENTS.md`「页面注册一致性（#1989）」「跨端代码复用架构」「weapp 样式禁区」「前端流程可达性审计」。
  4. 核心文档真值：`docs/spec/features.md:58-61`（§6 购物车与批量下单，仅写一键下单）、`docs/cases/cart.md:93-125`（批量结算取数 #3108）、`docs/cases/cases.md:631-665`（§1.5 批量下单仍写自动跳单支付页）、`docs/spec/ui/ui.md:1625-1669`（§2.14 订单支付）、`docs/spec/api/api.md:3958-4008`（§6.5 GetOrder additive 先例）、`docs/spec/api/api.md:3829-3870`（§6.3 批量创建）。
  5. 测试/证据框架真值：`frontend-mobile/vitest.config.js`（jsdom、`scripts/page-smoke/**/*.test.jsx`、Taro shim/stub）；`frontend-mobile/scripts/page-smoke/mock-platform.js`、`fixtures.js`、`taro-stub.js`；`frontend-mobile/src/utils/creditFlow.test.mjs`（node --test）；`scripts/verify-lib.sh`、`scripts/verify-3819.sh`（runner/provenance/对账模式）；`backend/handlers/order_delivery_address_2010_test.go`、`fee_summary_1756_test.go`（GetOrder 测试夹具）；`scripts/api-endpoint-check.sh --extract` 已核对 `GET /api/orders/:id`、`POST /api/user/orders/batch`、`POST /api/pay/calculate`、`POST /api/pay/prepay`、`GET /api/orders/:id/credit-status`、`POST /api/orders/:id/credit-assessment` 均存在。
- **差异核对（只读）**：F1–F8 为现状与期望差异；差异落在「API additive 只读字段 + 路由唯一 helper + 新增共享汇总页 + 两端 Checkout/Payment 接线 + 文档」，不改数据库模型/迁移/新端点/支付金额公式/单订单既有路由；若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **工具 Preflight / 盲区**：本轮只读核对使用 `sed/grep/git/gh/selector/api-endpoint-check.sh`；`api-endpoint-check.sh --extract` 已确认提及端点全部存在；未运行任何构建/测试（light 边界）。`plan-lint.sh` / `contract-tokens.sh --lint-plan` 在 accept 前执行；work 阶段由 heavy 结点经 `scripts/heavy-run.sh --scope host` 运行 node --test / vitest / ESLint / Go 定向测试 / fresh H5+weapp 构建；vitest 盲区（Taro 导航用 spy 断言、weapp env 通过 platform mock/窗口参数模拟）由 R3 的 `toWeappRoute` 路径断言与 R6 真实 weapp 构建产物互补；Go 测试连接测试库经 `testfixtures.SetupTestDB` 统一句柄（无局部 DDL/直接连接）。
- **fixture → 状态 → 期望值推演**：R1/R2/R3 4 单金额（分）3000+627000+939000+627000=2196000 → `¥21960.00`；o1/`requires_assessment=false` → 去支付，o2/`requires_assessment=true,credit_state=pending` → 去评测，o3/`requires_assessment=true,credit_state=approved` → 去支付，o4/`requires_assessment=true,credit_state=''` → 去评测 ⇒ 2 支付动作 + 2 评测动作；R5 订单 deposit=600000 + PB 27000 + shipping 0 ⇒ `payable_amount=627000`（6270 元），无 PB 回落 600000；全部与期望值一致。

## Replay Availability

- 本单证据均为仓库内可读的确定性 fixture（node --test / jsdom vitest / Go 测试库确定性夹具 / fresh 构建产物探针 / 文档静态审计），不依赖 session/.rpt/.dat/aiaudit；目标节点均可从 Git 读取 `docs/evidence/3833/` 产物并重放同上命令。

### Workload

- Size: L
- Basis: 1 个后端 handler additive 只读字段 + 1 个共享纯逻辑模块（+2 个单测文件）+ 1 个新共享页 + 4 个薄壳/配置文件 + 2 个 Checkout + 2 个 Payment 接线 + 路由/配置注册 + 1 个 Go 接口回归测试 + 3 个 jsdom 渲染测试文件（H5/weapp/回跳）+ 1 个证据 runner（7 行合同/R1–R7 产物）+ 5 份文档同步；无 migration/新端点/外部依赖；重命令均为定向 node --test、vitest、ESLint、Go 定向测试与 fresh H5/weapp 构建。
- Confidence: high（根因唯一且只读核对；既有 `return_path`/`toWeappRoute`/共享页/vitest harness/verify-lib 模板均有先例；混合评测态按单处理边界清晰）。

### Files（变更文件清单）

实现：

- `frontend-mobile/src/utils/creditFlow.mjs`
- `frontend-mobile/src/utils/creditFlow.test.mjs`
- `frontend-mobile/src/utils/batchPayment.mjs`
- `frontend-mobile/src/utils/batchPayment.test.mjs`
- `frontend-mobile/src/pages/BatchPayment.jsx`
- `frontend-mobile/src/pages/batch-payment/index.tsx`
- `frontend-mobile/src/pages/batch-payment/index.config.ts`
- `frontend-mobile/src/pages-weapp/batch-payment/index.tsx`
- `frontend-mobile/src/pages-weapp/batch-payment/index.config.ts`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/platform/navigation.js`
- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/app.config.ts`
- `backend/handlers/order.go`
- `backend/handlers/order_payable_3833_test.go`
- `frontend-mobile/scripts/page-smoke/batch-payment-h5-3833.test.jsx`
- `frontend-mobile/scripts/page-smoke/batch-payment-weapp-3833.test.jsx`
- `frontend-mobile/scripts/page-smoke/batch-payment-return-3833.test.jsx`
- `scripts/verify-3833.sh`

文档：

- `docs/cases/cart.md`
- `docs/cases/cases.md`
- `docs/spec/features.md`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`

证据与计划元数据：

- `docs/evidence/3833/plan.md`
- `docs/evidence/3833/evidence.json`
- `docs/evidence/3833/R1-batch-logic.txt`
- `docs/evidence/3833/R2-h5-batch-payment.txt`
- `docs/evidence/3833/R3-weapp-batch-payment.txt`
- `docs/evidence/3833/R4-payment-return.txt`
- `docs/evidence/3833/R5-backend-order-fields.txt`
- `docs/evidence/3833/R6-build-probe.txt`
- `docs/evidence/3833/R7-docs-sync.txt`
- `docs/evidence/3833/pre-ready-3833.json`

## 实施步骤（work 执行清单）

1. **共享纯逻辑**：`creditFlow.mjs` 新增 `buildPaymentRoute({orderId, returnPath})`、`safeReturnPath(raw)`、`buildBatchPaymentPath(orderIds)`、`resolveOrdersPostOrderRoute({orders})`（D2）；`resolvePostOrderRoute` 复用 `buildPaymentRoute` 保持精确输出；`batchPayment.mjs` 新增 `parseOrderIds` / `resolveBatchOrderRow` / `summarizeBatchOrders`（D3/D4/D6，纯函数零依赖）；补 `creditFlow.test.mjs` / `batchPayment.test.mjs` 覆盖 R1（含混合评测/合计/单订单/缺参/重复/旧首单负例）。
2. **后端 additive 字段**：`backend/handlers/order.go` GetOrder 响应 map 追加 `requires_assessment`、`payable_amount`（分，`rentOrderPayableCents`，无 PB 回落 `Deposit+ShippingFee`）、`payment_deadline`（D3）；新增 `order_payable_3833_test.go`（`testfixtures.SetupTestDB` + `SeedOrderParents`，打印 R5 token）覆盖启用/停用评测、分口径、无 PB 回落、deadline。
3. **新增共享汇总页**：`frontend-mobile/src/pages/BatchPayment.jsx`（Taro `View/Text/Button/ScrollView` + inline style，H5PageHeader title「批量支付」，weapp 原生导航标题「批量支付」；`order_ids` 解析→逐单 `GET /api/orders/:id?logs_limit=0`；展示全部订单行、订单合计/待支付合计、每行去支付/去评测/已支付/已取消/失败态、全部已支付完成态「查看我的订单」；缺参终止态；用 `useDidShow` 刷新状态；导航统一 `nav()`：H5 react-router `navigate` / weapp `toWeappRoute`+`Taro.navigateTo`）；新建 H5/weapp 薄壳与 `index.config.ts`，`App-H5.jsx` route、`app.config.ts` 双列表、`platform/navigation.js` `ROUTE_MAP` 同批注册（D7）。
4. **Checkout 两端接线**：H5 `Checkout.jsx` 批量成功分支与 weapp `pages-weapp/Checkout.jsx` 批量成功分支改为 `resolveOrdersPostOrderRoute({ orders })`，按返回 path 导航（H5 `navigate`、weapp `toWeappRoute`+`Taro.redirectTo`）；保留单订单/缺参既有行为与测试。
5. **Payment 两端回跳**：H5 `Payment.jsx` / weapp `pages-weapp/payment/Payment.jsx` 读取可选 `return_path`（D5），仅在 `pType==='rent'` 且 `safeReturnPath` 合法时支付成功后跳回（H5 `navigate(returnPath,{replace:true})`，weapp `Taro.redirectTo(toWeappRoute(returnPath))` 失败兜底成功页）；无 return_path 保持既有 `/success`；租金评测入口的 return_path 保留原链（`buildPaymentRoute`）。
6. **测试**：新增 `batch-payment-h5-3833.test.jsx`（H5 Checkout 4 单路由 + 汇总页 render/动作/合计/已支付/缺参 + 旧首单负例）、`batch-payment-weapp-3833.test.jsx`（weapp Checkout + 汇总页 render/Taro 导航断言）、`batch-payment-return-3833.test.jsx`（H5/weapp Payment return_path 正/默认落点）；保持既有 `checkout-post-order-3172.test.jsx` 不变且回归通过（可纳入 R2/R3 的 runner 回归列表，但不改断言）。
7. **文档同步**：按 D8 更新五份文档（不新增要求未定义的功能，只写清多单路由、汇总页展示/逐单入口、return_path、GetOrder additive 字段与批量流程）。
8. **证据与 gate**：新建 `scripts/verify-3833.sh`（source `scripts/verify-lib.sh`，`verify_lib_provenance 3833` / `verify_lib_finish 3833`，支持 `r1..r7|all`，重命令经 `heavy-run.sh --scope host`）；`/work` 在 fix commit 后干净工作树按 plan.md 生成 `docs/evidence/3833/R1..R7`、`evidence.json`（含 `checks_applied` 含 baseline 三模块 + selected 模块）与 `pre-ready-3833.json`，跑 `pre-ready-check.sh 3833` PASS 后才可 `status:ready`。

*Model: deepseek/deepseek-flash*

