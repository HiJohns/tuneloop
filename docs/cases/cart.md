# C-00 购物车滚动与批量删除（#2042）

- **可滚动**：列表区 `ScrollView scrollY` 需在 weapp 下具备**确定高度**——容器 `h-screen overflow-hidden flex flex-col`，ScrollView 显式 `flex: '1 1 0%'` + `minHeight: 0`（#1514：weapp `flex-basis` 不重置、子元素需 `minHeight:0` 才可收缩）→ 修复「只有一屏不可下滑」
- **批量删除**：复用既有选择集 `selected`（Set<itemId>）；头部在有选择时显示「删除所选(N)」→ `dialog.confirm` → 过滤移除并写回本地购物车 + `eventBus.emit('cartUpdated')`

---
id: C-01
domain: cart
flow: 购物车管理
steps:
  - seq: 1
    action: 进入购物车
    frontend:
      - platform: [weapp, h5]
        page: /cart
        role: [customer, guest]
        gate: "已登录或游客均可（登录后自动合并游客购物车）"
        reach: "首页浮动购物车图标 / 详情页加入购物车后"
        controls: [乐器卡片, 选中框, 租期加减, 删除, 去结算]
        displays: [乐器图/SN/分类, 每日租金, 押金, 租期, 小计, 合计总额]
        ops:
          - {type: interact, feedback: "useDidShow 重新读取 storage（weapp 页面栈返回不重新 mount，必须刷新）"}
    api: {}
  - seq: 2
    action: 调整购物车项
    frontend:
      - platform: [weapp, h5]
        page: /cart
        role: [customer, guest]
        gate: ""
        reach: "购物车内操作"
        controls: [选中/取消选中, 租期加减, 删除按钮]
        displays: [合计总额实时更新, 已租出乐器灰显「已被租出」不可选]
        ops:
          - {type: interact, feedback: "所有变更即时写入 storage（getCartKey），并 eventBus.emit('cartUpdated') 同步首页角标"}
    api: {}
  - seq: 3
    action: 下单后购物车移除已下单项
    frontend:
      - platform: [weapp, h5]
        page: /checkout
        role: [customer]
        gate: "提交订单成功"
        reach: "确认订单页 → 确认支付 → batchCreate 成功"
        controls: []
        displays: []
        ops:
          - {type: api, method: POST, path: /user/orders/batch, gate: "成功 → storage 移除已下单项 + eventBus.emit('cartUpdated')"}
    api: {method: POST, path: /user/orders/batch, params: [items]}
  - seq: 4
    action: 点击条目进入乐器详情
    frontend:
      - platform: [weapp, h5]
        page: /cart
        role: [customer, guest]
        gate: ""
        reach: "购物车列表 → 封面图 / 识别码块 / 阶梯价格块"
        controls: [封面图, 识别码块, 阶梯价格块]
        displays: [乐器详情页（标题单行省略；信息卡「识别码」全文可读、图片、价格）]
        ops:
          - {type: navigate, feedback: "H5 /instrument?id=<instrument_id>；weapp /pages-weapp/detail/index?id=<instrument_id>"}
    api: {}
---

# C-01 购物车管理

## 前置条件
- 购物车数据存本地 storage（key = `getCartKey()`：未登录 `cart` / 登录 `cart_<userId>`）

## 关键规则

### 数据刷新规则（静态检查点，来源 #1665 教训）
- **首页角标**：渲染时实时读 storage（`cartItemCount`）——下单后首页重新渲染即消失
- **购物车页**：weapp 页面栈返回（Checkout→支付→返回购物车）**不重新 mount**，必须 `useDidShow` 重新读 storage（Cart.jsx 已实现）
- **下单后同步**：Checkout `batchCreate` 成功 → 从 storage 移除已下单项 → `eventBus.emit('cartUpdated')` → 首页角标更新；购物车页下次 `useDidShow` 读到最新数据
- H5 每次进入重新 mount（useEffect 读 storage），行为等价

### 已租出乐器（#1659 / #3109）
- 购物车**挂载时与每次再次显示**（weapp `useDidShow` / H5 `visibilitychange`·`pageshow`）逐个查询 `GET /api/public/instruments/:id` 的 `stock_status`，非 `available` → 卡片灰显「已被租出」+ 不可选中 + 从选中集合剔除
- **选中集合只含可租条目**：`stock_status === 'available'`（或尚未查询到 = 状态缺失）才可勾选；已租出条目不得进入选中集合，因此「勾选框显示」与「合计口径」一致，不会出现「空框但被计入」
- **同口径聚合**：合计总额 / 网点小计 / 「删除所选(N)」都以该选中集合为唯一来源（再次显示后同样成立）；已租出条目的单行「删除」仍可用
- 再次显示必须**重新查询**库存：用户离开购物车期间乐器被他人租走，返回后不得继续按旧 `available` 计入合计
- 后端 CreateOrder 为硬边界（前端仅 UX）

### 登录合并（#1639）
- 登录后打开购物车自动合并游客 `cart` → `cart_<userId>`（去重：instrument_id + 租期），不再弹确认框
- 合并后选中集合必须同步（否则 grandTotal=0 → 去结算 disabled）

### 去结算（跨端导航，来源 #1665 教训）
- weapp 端跳转必须用完整路径 `/pages-weapp/checkout/index`（Taro shim 会把 `/checkout` 转成不存在的 `/pages/checkout/index`）
- 未登录 → 来源 B 分流（见 account-select.md P-05）

### 批量结算取数（#3108）
- **结算页只包含勾选项**：购物车页写入快照 `cart_checkout`，内容为勾选意图 —— `selected_ids`（勾选的 `instrument_id`）+ 全量购物车指纹 `cart_sig`（键 + 租期）
- **回流当前购物车行**：结算页按 `selected_ids` 从**当前购物车**还原条目，价格/租期取现值；快照内的条目副本不得直接当结算行（否则改租期/改价后仍按旧值结算）
- **过期规则**：`cart_sig` 存在且与当前购物车不匹配 → **整体退回全量**，禁止「交集结算」
- **无快照回退全量**：登录回跳（`post_auth_redirect=/checkout`）、深链、历史链接都没有快照 → 全量
- **旧格式快照回退全量**：升级前的快照只有 items（无 selected_ids / cart_sig），与当前购物车无交集 → 视为过期，整体退回全量，不得渲染「购物车为空」
- **成功后清理**：批量下单成功（生成订单并跳评测页）后，H5 与 weapp 都删除 `cart_checkout`
- **唯一判定**：`frontend-mobile/src/utils/checkoutSelection.mjs`（`itemKey` / `cartSignature` / `buildCheckoutSnapshot` / `resolveCheckoutItems`），H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 只 import 复用，禁止各自复制判定

### 批量结算支付（#3833）
- **多单路由**：批量下单成功且有效订单 > 1 时，H5 与 weapp 都进入批量支付汇总页（H5 `/batch-payment?order_ids=id1,id2,...`；weapp `/pages-weapp/batch-payment/index?order_ids=...`），禁止只取 `orders[0]` 跳首单支付；仅 1 单时保持既有单订单路由判定
- **汇总页展示**：逐单 `GET /api/orders/:id?logs_limit=0` 取实时状态，展示全部订单行、订单合计与待支付合计（金额取后端 `payable_amount` 分口径，前端只 `formatCents` 展示，不得重算）
- **逐单支付入口**：每行按状态独立动作——`reserved` 且需评测未 approved → 「去评测」；其余 `reserved` → 「去支付」；已支付/已取消行无支付动作；点击跳转既有支付/评测页并携带 `return_path` 回汇总页，支付成功后回到汇总页继续支付其余订单
- **完成态与缺参**：全部订单支付后显示「全部订单已支付」+「查看我的订单」；缺失/非法 `order_ids` 显示「缺少订单信息」+ 返回我的订单入口；单行加载失败不阻塞其它行
- **唯一判定**：`resolveOrdersPostOrderRoute`（`frontend-mobile/src/utils/creditFlow.mjs`）+ `parseOrderIds` / `resolveBatchOrderRow` / `summarizeBatchOrders`（`frontend-mobile/src/utils/batchPayment.mjs`），两端 Checkout 只消费

### 一键合并支付（#3880）

- **一键合并支付（#3880）**：汇总页在无加载失败、无待评测行、可支付行 2–10 单时提供「一键支付全部（N单） ¥X」入口，**金额=待支付合计**（取待支付行 `payableCents` 之和）；点击 `POST /api/pay/prepay` 传 `order_type=rent` + `order_ids`（2–10 单），由后端合单支付协议一次拉起。
- **合单支付 2–10 单**：采用微信支付 APIv3 合单支付（普通商户，每单独立 `order_payment_records` 并共享 `combine_out_trade_no`）；H5 走合单 Native 二维码，weapp 走合单 JSAPI `Taro.requestPayment`。
- **逐单入口保留**：阻塞态（**存在待评测行/超过 10 单/加载失败**）不显示一键按钮并给出**失败显式提示**（如「请先完成 N 单信用评测」「单次合并支付最多支持 10 笔订单，请逐单支付」），逐行「去支付/去评测」保持可达。
- **合单回调与查询**：合单回调按 `sub_orders[]` 逐单校验并记账（全部子单完成才成功，重放幂等、过期金额拒绝）；支付查询对 `combine_out_trade_no` 只调合单查询接口（禁止对合单号调单笔查单）；调度器超时调合单关单并关闭同组 pending 记录/取消 reserved 订单。

### 条目点击与识别码全文（#2963）
- **可点进详情**：封面图、识别码块（SN + 等级/类别）、阶梯价格块 → 该乐器详情页（H5 `/instrument?id=<instrument_id>`；weapp `/pages-weapp/detail/index?id=<instrument_id>`）
- **不导航**：勾选热区、租期 `+`/`−`、单项删除、头部动作（返回 / 批量删除）、「去结算」
- **`stock_status` 不门控浏览**：已租出乐器（封面「已被租出」覆盖条）同样可进详情——`#1659` 只禁选中与提交，详情页自身按 `isRentable` 关闭租赁/加购
- **识别码全文展示**：购物车标题列 SN 不得单行省略 → 去 `truncate`，`whiteSpace: 'normal'` + `wordBreak: 'break-all'`；长码即便无可断点也折行，全部字符可见（仅靠「可点击进详情」不能保证读全码）
- **脏条目**：缺 `instrument_id`/`id` 的条目点击不导航（不得拼 `?id=undefined`）

### 详情页识别码全文（#2967）
- 详情页标题 = `name || sn`，保持**单行省略**（H5 `truncate`；weapp `nowrap` + `ellipsis`），#1842「标题与押金不交叠」不回退
- 公开详情接口 `/api/public/instruments/:id` 不返回 `name` → 顾客端标题即识别码 → 读全码落在信息卡**只读「识别码」行**
- 该行口径：`whiteSpace: 'normal'` + `wordBreak: 'break-all'`，长码即便无可断点也折行展示全文（`data-testid="detail-sn"`）
- 同一用户语义（识别码可读性）跨页不同落点：购物车在标题列（#2963），详情页在信息卡只读行（#2967）

## 验收
- [ ] 下单成功后：首页角标消失 + 购物车页（返回/重进）不再显示已下单乐器
- [ ] weapp 从 Checkout 返回购物车页数据为最新（useDidShow）
- [ ] 已租出乐器灰显不可选，合计不包含
- [ ] 取消勾选 / 再次显示（weapp 返回、H5 切回标签页、bfcache 返回）后：已租出乐器不在合计内，勾选框显示与合计口径一致（不会出现「空框但被计入」）
- [ ] 游客/登录购物车合并后选中同步，去结算可用
- [ ] 勾选 1 件 → 结算页只结算该 1 件（勾选 2 件 → 2 件；勾选 0 件 → 去结算 disabled）
- [ ] 过期快照不被复用：勾选后购物车变过（`cart_sig` 不匹配）→ 结算回到全量
- [ ] 旧格式快照（只有 items）与购物车无交集 → 结算页回落全量，不出现「购物车为空」

---
