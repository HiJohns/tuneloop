# 租赁域用例（Lease Domain）

> 来源: cases.md §2 迁移 | 用例编号: L-01 ~ L-04 | YAML 前置块供 AI 静态检查

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端必须分列现金退款/乐币退还/退款合计。

---

id: L-00
domain: lease
flow: 登录分流（购物车提交/立即租赁触发）
steps:
  - seq: 1
    action: 未登录触发登录分流（来源 B）
    frontend:
      - platform: [weapp]
        page: /checkout
        role: [guest]
        gate: "未登录且点击提交订单/立即租赁"
        reach: "Detail「立即租赁」/ Cart「去结算」点击时先检查 token（getToken）；无 token → 记 post_auth_redirect 目标 → redirectToLogin('checkout') → wx.login → GET /auth/wx-accounts"
        controls: [提交订单按钮, 立即租赁按钮]
        displays: []
        ops:
          - {type: api, method: GET, path: /auth/wx-accounts, params: [code]}
    api: {method: GET, path: /auth/wx-accounts, params: [code]}
  - seq: 2
    action: 有顾客账户直接登录回目标页
    frontend:
      - platform: [weapp]
        page: /checkout
        role: [guest]
        gate: "accounts 含 is_customer=true"
        reach: "wx-accounts → 有顾客 → wx-login-select 登录 → 回目标页"
        controls: []
        displays: []
        ops:
          - {type: api, method: POST, path: /auth/wx-login-select, params: [code, user_id]}
          - {type: navigate, target: /checkout, gate: "登录成功后回原页面"}
    api: {method: POST, path: /auth/wx-login-select, params: [code, user_id]}
  - seq: 3
    action: 无顾客账户弹注册提示
    frontend:
      - platform: [weapp]
        page: /checkout
        role: [guest]
        gate: "无顾客账户（0 账户或只有员工）"
        reach: "wx-accounts → 无顾客 → 弹「您尚未注册会员，要注册吗？」"
        controls: [注册提示弹窗, 确认按钮, 取消按钮]
        displays: []
        ops:
          - {type: navigate, target: "/profile-complete?mode=member", gate: "弹窗选「是」"}
          - {type: navigate, target: /checkout, gate: "弹窗选「否」→ 停留原页"}
    api: {}
  - seq: 4
    action: 购物车合并去重（登录后）
    frontend:
      - platform: [weapp]
        page: /cart
        role: [customer]
        gate: "登录完成"
        reach: "游客 cart 与 cart_${userId} 合并去重（instrument_id + 租期）→ 清空游客 cart"
        controls: []
        displays: []
        ops: []
    api: {}
  - seq: 5
    action: 注册完成后回跳原页面（#1690）
    frontend:
      - platform: [weapp]
        page: /payment
        role: [guest]
        gate: "注册支付完成且存在 post_auth_redirect"
        reach: "会员费支付完成（finishMembershipFlow）→ 读 session.post_auth_redirect（如 /checkout?id=xx）→ 清除标记 → 跳转回原页面；无标记则默认个人中心"
        controls: []
        displays: []
        ops:
          - {type: navigate, target: "post_auth_redirect（详情/结算页）", gate: "有标记"}
          - {type: navigate, target: /profile, gate: "无标记"}
    api: {}
---

id: L-00B
domain: lease
flow: 购物车乐器已被租走的处理
steps:
  - seq: 1
    action: 购物车条目渲染已租出状态
    frontend:
      - platform: [weapp, h5]
        page: /cart
        role: [customer, guest]
        gate: "乐器 stock_status != available（已被租走/锁定）"
        reach: "购物车加载 → 校验条目库存状态 → 非 available 标记已租出"
        controls: []
        displays: [已租出条目（封面图黑白 + 「已被租出」标记）]
        ops: []
    api: {method: GET, path: /public/instruments/:id, params: [stock_status]}
  - seq: 2
    action: 已租出条目不可选中/不可提交
    frontend:
      - platform: [weapp, h5]
        page: /cart
        role: [customer, guest]
        gate: "条目已租出"
        reach: "已租出条目 checkbox 禁用；选中集不含该条目；grandTotal 不含其价格"
        controls: [勾选框（禁用）]
        displays: []
        ops: []
    api: {}
  - seq: 3
    action: 提交订单后端校验库存 + 加锁
    frontend:
      - platform: [weapp, h5]
        page: /checkout
        role: [customer]
        gate: "提交 POST /user/orders"
        reach: "后端校验乐器 stock_status == available，否则拒绝；通过后创建订单（reserved 待支付）即加锁"
        controls: [提交订单按钮]
        displays: []
        ops:
          - {type: api, method: POST, path: /user/orders}
    api: {method: POST, path: /user/orders, params: [instrument_id, ...]}
  - seq: 4
    action: 锁释放（与待支付状态同步）
    frontend:
      - platform: [backend]
        page: ""
        role: [system]
        gate: "订单 reserved 超 payment_deadline 未支付"
        reach: "reserved_order_scheduler 超时释放 → 订单取消 → 乐器 stock_status 恢复 available"
        controls: []
        displays: []
        ops: []
    api: {}
---

# L-00B 购物车乐器已被租走的处理

## 前置条件
- 购物车条目对应乐器 `stock_status` 非 available（已被他人租走/锁定/维修等）

## 流程
1. 购物车加载时校验每件乐器库存状态（`GET /public/instruments/:id` 或列表接口含 stock_status）
2. 非 available 条目：封面图黑白 + 显示「已被租出」标记；checkbox 禁用、不可选中、不计入小计
3. 提交订单（POST /user/orders）：后端**再次校验** `stock_status == available`，非 available 拒绝（409/400 + 提示「该乐器已被租出」）
4. 校验通过创建订单（reserved 待支付）即**加锁**（乐器不可再被下单）
5. 锁释放：reserved 超 `payment_deadline` 未支付 → scheduler 取消订单 → 恢复 available

## 关键规则
- **前端校验是体验优化，后端校验是安全底线**（并发/绕过前端均以后端为准）
- 加锁 = 创建 reserved 订单（乐器的 stock_status 在订单有效期内视为锁定）
- 锁释放与现有 `reserved_order_scheduler.go` 的 payment_deadline 机制同步（复用，不新造）

## 验收
- 已租出条目：黑白封面 + 不可选 + 不计价
- 提交订单时后端拒绝已租出乐器
- reserved 超时后乐器恢复可租
- Go 测试：后端校验 + 加锁 + 释放

---

id: L-01
domain: lease
flow: 正常租赁
steps:
  - seq: 1
    action: 提交订单
    frontend:
      - platform: [weapp, h5]
        page: /checkout
        role: [customer]
        gate: ""
        reach: "Detail 页 → 立即租赁 → Checkout"
        controls: [乐器卡片, 租期调节器, 优惠码输入, 提交订单按钮]
        displays: [租金明细, 押金, 合计]
        ops:
          - {type: api, method: POST, path: /user/orders}
          - {type: navigate, target: /payment}
    api: {method: POST, path: /user/orders, params: [instrument_id, start_date, end_date, rent_days]}
    # 关联子 API（L-01 主流程的前置/附属操作）
    related:
      - {method: GET, path: /user/instruments}
      - {method: GET, path: /user/instruments/:id}
      - {method: GET, path: /user/addresses}
      - {method: POST, path: /user/addresses}
      - {method: DELETE, path: /user/addresses/:id}
      - {method: GET, path: /user/guarantors}
      - {method: POST, path: /user/guarantors}
      - {method: DELETE, path: /user/guarantors/:id}
      - {method: GET, path: /categories}
      - {method: GET, path: /public/instruments/:id/pricing-v2}
  - seq: 2
    action: 支付
    frontend:
      - platform: [weapp, h5]
        page: /payment
        role: [customer]
        gate: "订单状态 = reserved"
        reach: "Checkout 提交 → Payment"
        controls: [点数抵扣滑块, 优惠码输入, 确认支付按钮]
        displays: [租金, 押金, 应付总额, 乐币可用上限, 现金应付额, 优惠后金额]
        ops:
          - {type: api, method: POST, path: /pay/prepay}
          - {type: navigate, target: /success}
    api: {method: POST, path: /pay/prepay, params: [order_id, order_type, amount, gift_points_used, coupon_code]}
  - seq: 3
    action: 发货（员工）
    frontend:
      - platform: [pc]
        page: /staff/orders
        role: [staff]
        gate: "订单状态 = paid/pending_shipment"
        reach: "PC 订单列表 → 发货"
        controls: [物流单号输入, 快递公司选择, 物流费输入, 提交按钮]
        displays: [订单信息, 物流费]
        ops:
          - {type: api, method: PUT, path: /warehouse/orders/:id/shipping}
    api: {method: PUT, path: /warehouse/orders/:id/shipping, params: [tracking_number, company, shipped_at, shipping_fee]}
  - seq: 3b
    action: 发货（员工，移动端跨端入口）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = paid/pending_shipment 且 isStaff"
        reach: "员工工作台 → 订单详情 → 发货按钮 → 跳转独立发货页（L-07 seq2）"
        controls: [发货按钮]
        displays: [订单信息]
        ops:
          - {type: navigate, target: "/staff/shipping?order=:id"}
    api: {method: PUT, path: /warehouse/orders/:id/shipping, params: [tracking_number, company, shipped_at, shipping_fee]}
    # 预期失败项（#1614/#1613）：/staff/shipping 需在 weappPages 注册（#1610 实现后通过）
  - seq: 4
    action: 确认收货
    frontend:
      - platform: [weapp, h5]
        page: /order-detail
        role: [customer]
        gate: "订单状态 = shipped/in_transit"
        reach: "MyLeases 列表 → 订单详情 → 确认收货"
        controls: [确认收货按钮]
        displays: [订单状态, 物流信息]
        ops:
          - {type: api, method: PUT, path: /warehouse/orders/:id/delivery}
    api: {method: PUT, path: /warehouse/orders/:id/delivery, params: [delivered_at]}
  - seq: 5
    action: 归还
    frontend:
      - platform: [weapp, h5]
        page: /my-leases
        role: [customer]
        gate: "订单状态 = in_lease/expired"
        reach: "MyLeases → 订单详情 → 归还"
        controls: [归还按钮]
    # 物流信息输入位于归还确认页（return-confirm），归还后跳转
    return_confirm:
      - platform: [weapp, h5]
        page: /return-confirm
        role: [customer]
        gate: ""
        controls: [物流公司选择, 快递单号输入]
        displays: [订单信息]
        ops:
          - {type: api, method: POST, path: /orders/:id/return}
          - {type: navigate, target: /return-settlement}
    api: {method: POST, path: /orders/:id/return, params: [courier_company, tracking_number]}
  - seq: 6
    action: 验收（员工）
    frontend:
      - platform: [pc]
        page: /staff/receiving
        role: [staff]
        gate: "订单状态 = returning"
        reach: "PC 收货界面 → 扫码 → 验收"
        # #3566：PC 库管工作台 /warehouse returning 行与扫码验收弹窗动作按钮为「无损坏」/「有损坏」
        # #3820：两入口打开同一统一验收弹窗（弹窗内选择无损坏/有损坏），赔偿金额为数字输入（拒绝汉字，最多两位小数）
        controls: [扫码输入, 拍照, 无损坏/有损坏, 提交按钮]
        displays: [乐器信息, 租赁信息]
        ops:
          - {type: api, method: PUT, path: /warehouse/orders/:id/return-inspect}
    api: {method: PUT, path: /warehouse/orders/:id/return-inspect, params: [instrument_sn, scan_time, condition, photos]}
  - seq: 7
    action: 查看结算退款
    frontend:
      - platform: [weapp, h5]
        page: /order-detail
        role: [customer]
        gate: "订单状态 = completed（已完成/done）"
        reach: "订单详情 → 费用信息/收支明细"
        controls: [费用信息区, 合同快照展开]
        displays: [实际租期, 实际租金, 乐币抵扣, 现金实付, 退款明细, 退款合计]
        ops: []
    api: {method: GET, path: /orders/:id, params: []}
---

# L-00C 下单前置条件与待提交订单（#2037 / #2040 / #2041）

## 前置条件（下单必须满足）
- `users.id_photo_front` 与 `id_photo_back` **已上传**
- `users.face_verified = true`（**员工审核放行**后才可下单）

## 不满足时的交互（缓存订单）
- 后端返回专用错误码 **40310 `need_identity`**（`reasons: ["no_id_photo"|"not_verified"]`）
- 前端：提示原因 → **将当前订单写入 `pending_orders`（可多条）** → 跳转 `/profile/edit` 完成证件/实名
- 实名通过通知（`id_verify`）点击 → **消息详情页**（#2178；此前曾直达「待提交订单」列表）；「继续提交」回跳结算页（`?resume_pending=<id>`）仍保留
- 续提前**校验乐器仍可租**：已被他人租出（`stock_status !== 'available'`）→ 提示「暂存订单已失效」并清理该条
- 已实名用户直接「继续提交」；未实名用户按钮为「完成实名后提交」（引导 `/profile/edit`，暂存保留）
- 提交成功后清理该 pending（标记 `submitted`）
- 零押金订单：先过本前置（40310），再过零押金双证资格（40301），两码并存；差额档过 40313 第二证件门禁（`40313` 先于担保人缺失 `40002`）

## 验收
- 未实名/缺证件照 → 40310 且订单进入待提交列表；实名通过后可一键继续提交成功
- 已实名用户下单不受影响

---

# L-01 正常租赁

> **金额表示法（#1728）**：API/存储一律分（int64，1 元 = 100 分）；前端显示 ÷100。

## 前置条件
- 用户已登录（顾客 token，oid/tid 为空）
- 乐器库存状态 = available，有定价配置

## 流程
1. 首页 → 乐器列表 → 筛选（类别/网点/级别/可租状态）
2. 点选乐器 → 详情页（图片/品牌/型号/租金/押金）
3. 点击下单 → Checkout：选租期（日/周/月）、收货地址
4. 提交 → POST /user/orders → 跳转 Payment
5. 支付 → POST /pay/prepay（微信支付）→ 乐器进入 reserved→paid
6. 员工发货（填物流费）→ shipped
7. 顾客确认收货 → in_lease
8. 租赁期满归还 → returning
9. 员工验收（good）→ completed → 自动结算退款

## 关键规则
- 物流费：发货时员工填写（#1541），下单时不显示（#1570）
- **押金口径（2026-11-20 紧急修订，覆盖 #2406 的「0=未配置」）**：
  - `instruments.deposit` **非空即权威**，`0` 为**显式零押金**（可创建/编辑为 0）；仅 `NULL` 或历史未配置形态（`deposit=0` 且 `pricing.deposit>0`/缺失）才回落到定价结果；
  - `instruments.deposit_reduced` 非空即已配置，`0` 为**显式零差额档**（差额档资格：实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，#3161）；`NULL` 才是未配置；
  - 零押金档仍仅由「全额押金=0」触发，不得凭信用免掉全额押金；确认页（pricing-v2）与下单校验（`resolveDepositTier`）必须同源。
- 结算：**分账户**（租金 / 押金 / 额外费用）分别核算，执行层按净额一次收付 —— 公式见 **L-06 v2**
- **乐币抵扣（仅 rent/renewal 通用）**：仅 `rent`（初次付款）与 `renewal`（续期/续租）可使用乐币；`A0 ≤ floor(R_after_coupon × ratio_snapshot)`（**券在前、不含押金**；比例取**下单快照** `points_policy_snapshot` 的 `ratio_snapshot`，不溯既往；1 乐币 = 1 元、整点使用）；押金、物流费、补缴、维修、定损、丢失赔偿、会员费、罚金等一律禁止；现金 `C0 = R_after_coupon_cents − PointsToCashCents(A0)`（现金一律分、乐币一律点），押金 `De` 单列
- **退款差额**：提前归还按实际租期券后租金 `R_after_coupon_actual` 重算 `cap_actual = floor(R_after_coupon_actual × ratio_snapshot)`；`p_consumed = min(p_used, cap_actual)`、`p_refund = p_used − p_consumed`（整点，超额才退，少用不折现、不补发）；**正常返还只退押金**（押金不含乐币，不涉及退乐币）；租金现金差额与押金退款分账户核算（详见 **L-06 v2**）
- **累计花销口径**：`total_spending` 按 `C1`（实付现金）累计，不含乐币面值——避免乐币循环放大（详见 L-06）

---
id: L-02
domain: lease
flow: 提前归还
steps:
  - seq: 1
    action: 归还（租期内）
    frontend:
      - platform: [weapp, h5]
        page: /my-leases
        role: [customer]
        gate: "订单状态 = in_lease 且 today < end_date"
        reach: "MyLeases → 订单详情 → 归还"
        controls: [归还按钮]
    # 物流信息输入位于归还确认页（return-confirm），归还后跳转
    return_confirm:
      - platform: [weapp, h5]
        page: /return-confirm
        role: [customer]
        gate: ""
        controls: [物流公司选择, 快递单号输入]
        displays: [订单信息]
        ops:
          - {type: api, method: POST, path: /orders/:id/return}
          - {type: navigate, target: /return-settlement}
    api: {method: POST, path: /orders/:id/return, params: [courier_company, tracking_number]}
  - seq: 2
    action: 查看预估结算
    frontend:
      - platform: [weapp, h5]
        page: /return-settlement
        role: [customer]
        gate: "订单状态 = returning"
        reach: "归还提交 → ReturnSettlement"
        controls: [返回按钮]
        # #1764: 费用更新页逐项方向化——fee_items 逐项（租金/押金/物流费/
        # 逾期费/损坏赔偿）按方向显示：amount>0 → 待退{项目}（绿），
        # amount<0 → 待补缴{项目}（红），amount=0 隐藏；服务端输出
        # {item, direction, amount}，前端只读禁止自算；总方向与
        # #1745 L-04C 分流判定一致（总应付>总已付 → 补缴；< → 退回）。
        # 感谢语商户名动态（GetOrder.merchant_name，fallback 云租吧）。
        # 按钮纯导航「返回」→ 订单详情（未定损态禁止任何后台操作，#1765）。
        displays: [费用更新（预估）, fee_items 逐项（待退租金/待退押金/待补缴物流费/待补缴逾期费/待补缴损坏赔偿）, 实际租期, 实际租金, 押金]
        ops: []
    api: {method: GET, path: /user/settlements/:id/calculate, params: []}
---

# L-02 提前归还

## 前置条件
- 订单 in_lease，租期未满

## 流程
1. 租期内点归还 → returning
2. 员工验收（good）→ completed → 自动结算
3. 退款含 `early_return_rebate = Ra - Re`（未用天数按阶梯折算退回）

## 关键规则
- 实际天数 = CalculateDays(start_date, returned_at)
- 退款按 **L-06 v2 分账户**：租金账户差额（`R_after_coupon_actual` 券后租金重算）+ 押金账户退款（无逾期/损坏时全额）+ 提前归还超额乐币退回；正常返还只退押金（押金不含乐币，不涉及退乐币）
- **乐币差额**：提前归还 `cap_actual = floor(R_after_coupon_actual × ratio_snapshot)`、`p_consumed = min(p_used, cap_actual)`、`p_refund = p_used − p_consumed`（整点；少用不补、不折现）

---
id: L-03
domain: lease
flow: 超期归还
steps:
  - seq: 1
    action: 归还（超期）
    frontend:
      - platform: [weapp, h5]
        page: /my-leases
        role: [customer]
        gate: "订单状态 = in_lease/expired 且 today > end_date"
        reach: "MyLeases → 订单详情 → 归还"
        controls: [归还按钮]
    # 物流信息输入位于归还确认页（return-confirm），归还后跳转
    return_confirm:
      - platform: [weapp, h5]
        page: /return-confirm
        role: [customer]
        gate: ""
        controls: [物流公司选择, 快递单号输入]
        displays: [订单信息, 逾期提示]
        ops:
          - {type: api, method: POST, path: /orders/:id/return}
    api: {method: POST, path: /orders/:id/return, params: [courier_company, tracking_number]}
  - seq: 2
    action: 验收（员工）计算逾期费
    frontend:
      - platform: [pc]
        page: /staff/receiving
        role: [staff]
        gate: "订单状态 = returning"
        reach: "PC 收货界面 → 扫码 → 验收"
        # #3566：PC 库管工作台 /warehouse returning 行与扫码验收弹窗动作按钮为「无损坏」/「有损坏」
        # #3820：PC 统一验收弹窗内选择无损坏/有损坏，赔偿金额为数字输入（拒绝汉字/非数字、最多两位小数）
        controls: [扫码输入, 拍照, 无损坏/有损坏, 提交按钮]
        displays: [乐器信息, 逾期天数]
        ops:
          - {type: api, method: PUT, path: /warehouse/orders/:id/return-inspect}
    api: {method: PUT, path: /warehouse/orders/:id/return-inspect, params: [instrument_sn, scan_time, condition]}
    related:
      - {method: GET, path: /overdue-leases}
      - {method: GET, path: /orders/:id/pickup}
      - {method: POST, path: /orders/:id/cancel}
      - {method: GET, path: /orders/by-trade-no/:out_trade_no}
      - {method: GET, path: /reports/assessment/:order_id}
---

# L-03 超期归还

## 前置条件
- 订单 in_lease/expired，超期归还

## 流程
1. 超期归还 → returning（状态 expired 仅标记不扣款）
2. 员工验收 → InspectReturn 计算 `overdue_fee = overdue_days × overdue_daily_fee`（#1493）→ 从押金扣除
3. completed → 结算退款（押金扣除逾期费后余额参与退款）

## 关键规则
- 逾期费一次性收取（不再每日扣款，#1492）
- **逾期三变量**（v2 口径）：`contract_rent_actual`（合同期内租金）/ `overdue_rent`（逾期期间按日租的额外租金）/ `overdue_penalty`（罚金）；
  `overdue_rent` **计入乐币基数**（属租金，2026-11 确认），`overdue_penalty` 不计入、只进额外费用账户
- 极端欠费线下处理，不挂账
- **乐币差额**：按 L-06 差额结算执行（cap 重算、累计划销、完成通知）

---
id: L-04
domain: lease
flow: 定损与申诉（退款三路径）
steps:
  - seq: 1
    action: 验收定损（员工）
    frontend:
       - platform: [weapp, h5, pc]
         page: /staff/receiving
         role: [staff]
         gate: "订单状态 = returning"
         reach: "员工工作台 → 收货验收（订单详情 → 接收按钮跳转）"
         # #3566：PC 库管工作台 /warehouse returning 动作按钮为「无损坏」/「有损坏」
         # #3820：PC 统一验收弹窗内选择无损坏/有损坏；赔偿金额为数字输入（InputNumber，拒绝汉字/非数字，最多两位小数）；定损金额输入不再接受任意文本
         controls: [扫码输入, 拍照, 无损坏/有损坏, 定损金额输入, 评论输入]
         displays: [乐器信息, 租赁信息]
         ops:
           - {type: api, method: PUT, path: /warehouse/orders/:id/return-inspect}
     api: {method: PUT, path: /warehouse/orders/:id/return-inspect, params: [instrument_sn, scan_time, condition, damage_amount, notes]}
     # 物流费在设计变更后于发货页填写（L-01 seq3），验收页不再录入（#1621 设计修正）
     # #1708/#1709：验收统一写 damage_reports（good 与 damaged 都建；good → status=completed，
     # damaged → status=pending 待顾客决策）；damage_assessments 表已废弃。
     # 员工照片写入 instrument_media（batch_type=receiving, is_display=false），
     # 不再写 assessment.photos JSONB（已废弃）。
     # 路径 1（good）：验收无损坏 → 立即自动结算退款 → 汇聚 seq 8 收据
     # 路径 2/3（damaged）：进入 seq 2 定损决策
  - seq: 2
    action: 收到定损通知并决策（顾客）
    frontend:
      - platform: [weapp, h5]
        page: /message-detail
        role: [customer]
        gate: "订单状态 = pending_damage_response"
        reach: "消息列表 → 定损通知详情"
        controls: [接受按钮, 拒绝按钮(发起申诉)]
        displays: [定损照片, 定损金额, 评论]
        ops:
          - {type: api, method: POST, path: /appeals/:id/agree}
          - {type: api, method: POST, path: /appeals}
      # #1707：订单详情页为死锁自救入口（定损通知可能丢失）——待回应定损态
      # 订单详情展示定损面板（金额/描述/照片）+ 接受/拒绝按钮，与通知按钮一致。
      - platform: [weapp, h5]
        page: /order/:id
        role: [customer]
        gate: "订单状态 = pending_damage_response 或 damage_appealing"
        reach: "订单详情（用户必然可达，无需通知）"
        controls: [接受定损按钮, 拒绝定损按钮(发起申诉), 定损照片缩略图(点击放大/轮换)]
        displays: [定损金额, 定损说明, 定损照片, 费用明细(实际租期/实际租金/赔偿金额/退款)]
        ops:
          - {type: api, method: POST, path: /appeals/:damage_id/agree}
          - {type: api, method: POST, path: /appeals}
    api: {method: POST, path: /appeals/:id/agree, params: []}
  - seq: 3
    action: 用户接受 → 系统通知员工（路径 2）
    frontend:
      - platform: [weapp, h5]
        page: /messages
        role: [staff]
        gate: "订单状态 = deposit_refunding"
        reach: "系统通知 → 员工消息列表 → 通知详情"
        controls: [通知条目, 查看订单按钮]
        displays: [通知标题, 订单号, 乐器 SN]
        ops:
          - {type: api, method: GET, path: /notifications}
          - {type: navigate, target: /order/:id}
    api: {method: GET, path: /notifications, params: []}
  - seq: 4
    action: 员工订单详情点击退款（路径 2）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = deposit_refunding"
        reach: "通知链接 → 订单详情"
        controls: [退款按钮]
        displays: [订单信息, 定损金额, 应付差额预览]
        ops:
          - {type: api, method: POST, path: /orders/:id/refund}
          - {type: navigate, target: "/payment?type=refund"}
    api: {method: POST, path: /orders/:id/refund, params: []}
  - seq: 5
    action: 用户拒绝 → 申诉创建（路径 3 起点）
    frontend:
      - platform: [weapp, h5]
        page: /message-detail
        role: [customer]
        gate: "订单状态 = pending_damage_response"
        reach: "定损通知 → 拒绝 → 申诉表单"
        controls: [申诉原因输入, 提交按钮]
        displays: [定损金额, 申诉填写区]
        ops:
          - {type: api, method: POST, path: /appeals}
    api: {method: POST, path: /appeals, params: [object_type, object_id, description, images]}
  - seq: 6
    action: 申诉终审（网点或商户管理员）
    frontend:
      - platform: [pc]
        page: /appeals
        role: [site_admin, merchant_admin]
        gate: "存在 pending appeal"
        reach: "PC 申诉管理页 → 打开申诉"
        controls: [无损坏按钮, 调整金额输入(可选), 说明输入, 提交按钮]
        displays: [乐器信息, 租金, 图片, 员工定损说明, 顾客申诉理由, 原判金额]
        ops:
          - {type: api, method: PUT, path: /appeals/:id/resolve}
    api: {method: PUT, path: /appeals/:id/resolve, params: [result, amount, notes]}
    # 提交后：系统同时通知顾客（终审结果）与员工（待退款）
  - seq: 7
    action: 员工收到通知 → 订单详情点击退款（路径 3）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = deposit_refunding"
        reach: "员工消息列表 → 终审通知链接 → 订单详情"
        controls: [退款按钮]
        displays: [订单信息, 终审金额, 应付差额预览]
        ops:
          - {type: api, method: POST, path: /orders/:id/refund}
          - {type: navigate, target: "/payment?type=refund"}
    api: {method: POST, path: /orders/:id/refund, params: []}
  - seq: 8
    action: 支付页退款收据（三路径汇聚）
    frontend:
      - platform: [weapp, h5]
        page: /payment
        role: [customer, staff]
        gate: "type = refund"
        reach: "退款执行后自动跳转/通知链接"
        controls: [收据展示区]
        displays: [乐器SN分类, 实际租期, 实际租金, 券后租金, 乐币抵扣, 现金实付, 提前归还退乐币（仅超额时显示）, 正常返还只退押金, 退现金, 退款合计]
        ops: []
    api: {method: GET, path: /pay/calculate, params: [order_id, order_type=refund]}
---

# L-04 定损与申诉（退款三路径）

## 前置条件
- 乐器归还验收（good 或 damaged）

## 三路径总览
| 路径 | 触发 | 退款发起 | 汇聚点 |
|------|------|---------|--------|
| (1) 无损坏 | 验收 good | 定稿即结算：净退现金 → deposit_refunding（结算处理中）等 `REFUND.SUCCESS`；补缴/仅乐币 → completed | seq 8 收据 |
| (2) 损坏-用户接受 | 定损通知 → 接受 | AgreeDamage 同链路 finalizeSettlementTx：净退现金 → deposit_refunding 等回调；净补缴立即 pending `payment_shortfall` 且 completed | seq 8 收据 |
| (3) 损坏-用户申诉 | 定损通知 → 拒绝 → 申诉 → 经理终审 | ResolveAppeal 同链路 finalizeSettlementTx，按 `net_cash` 分流（现金退款等回调 / 补缴立即 completed） | seq 8 收据 |

## 流程
1. 员工验收 damaged → 订单 pending_damage_response，乐器进维修 → 通知顾客
2. 顾客在通知详情选择：
   - **接受** → 定稿即落最终结算快照：`net_cash>0` → 发起现金退款（`refund_status=refunding`，订单 `deposit_refunding`「结算处理中」）→ `REFUND.SUCCESS` 回调 → completed；`net_cash<0` → 立即 pending `payment_shortfall`（L-04C）且订单 completed；仅乐币/无现金退款 → completed
   - **拒绝** → 申诉创建页（填写原因/照片）→ 订单 damage_appealing
3. 申诉 → 网点或商户管理员在 PC 申诉管理页打开 → 修改赔偿额（可选）→ 提交终审 → 系统通知顾客与员工
4. 终审后系统自动执行差额结算（L-06）：净退现金 → 发起退款 + 结算通知（标题「结算通知」，按账户分列）；净补缴 → 立即 pending `payment_shortfall` + 「订单需补缴」通知（L-04C）；仅乐币/无现金退款直接 completed
5. 三路径最终都呈现标准退款收据（seq 8），差额 = 最初实付 − 实需付款；**三路径退款/补缴通知统一含感谢语 + 收据明细（颗粒度 = 订单详情费用明细：实付金额 / 实际租期与租金 / 结算行（原始租金、实收租金、实际天数、可退现金、退款方式状态）/ 收支明细）**

## 关键规则
- **退款分流判定（#1745 / v2）**：按 **L-06 v2 分账户**计算 `net_cash`：
  - `net_cash > 0` → **自动退款**（净额一次退回；账本保留租金/押金两条分录）
  - `net_cash < 0` → **补缴**（净额一次收取，差额 = `rent_shortfall + other_fee_shortfall`）
  - 申诉进行中的争议金额**挂起不抵扣**，仅结清无争议部分
- 员工退款按钮保留为 `deposit_refunding` 状态的兜底/重试入口（自动发起失败 `failed` 或历史单人工触发，POST /orders/:id/refund；`refunding` 时禁用不重复提交）
- 终审后通知**同时**发顾客（结果）与员工（待退款链接）
- 支付页收据必须含「乐器 SN（分类）」行与乐币/现金分账明细（L-06）
- 退款回调 `REFUND.SUCCESS` 后订单关单 `completed`（已完成/done），`deposit_refunded=true` 仅当无真实 pending shortfall；累计花销按 C1 累计（L-06）；财务/结算路径不写 `instruments.stock_status`（#3710）
- AcceptDamage/RejectDamage 旧端点废弃：前端统一走 `POST /appeals/:id/agree` 与 `POST /appeals`
- #1707 静态检查点：
  - 待回应定损/定损申诉态订单详情（weapp+h5）渲染定损面板：定损金额、说明、照片缩略图（点击 `previewImage` 放大/多幅轮换）、接受/拒绝按钮
  - 费用明细含实际租期/实际租金/赔偿金额/退款（数据来自后端 `order.damage` 对象，前端不自行算退款）
  - 接受按钮调用 `POST /appeals/:damage_id/agree`；拒绝按钮提交 `POST /appeals`（body: damage_report_id + appeal_reason）
  - report 已处理（agreed/appealed）时按钮隐藏、显示状态文案
  - **定损照片数据来源（#1708/#3617 更新）**：`order.damage.photos` **仅**来自 `instrument_media`（batch_type=receiving, file_type=image, is_display=false，storage_key 补 `/uploads/media/` 前缀）；#3617 起为仅本次验收照片（订单关联优先 + legacy 窗口）：优先 `object_type='order'` + `object_id=order.ID`，legacy 无关联则仅在 `damage_report.created_at -1m ~ +5m` 窗口内回退——damage_assessments.photos JSONB 已废弃（#1710/#1711），不再读取
  - **员工端活动日志照片回溯（#3617）**：`GET /api/instruments/:id/activity-log` 按订单隔离媒体（`object_type='order'` + `object_id`）；`in_lease/expired → returning` 显示 `returning` 照片，`returning → pending_damage_response` / `returning → completed` 显示 `receiving` 照片；legacy 无关联媒体按事件 `ChangedAt ±1h` 回退，URL 统一 `/uploads/media/...` 单前缀
  - **静态检查必须验证数据源而非仅 JSX**：displays 的"定损照片"需交叉核对 GetOrder 的 photos 组装（两个来源），防止"前端有渲染、后端无数据"的脱节

## 验收
- `go test` 覆盖：路径(2) 接受 → 定稿即 settlement 快照（净退现金 → deposit_refunding → REFUND.SUCCESS → completed；净补缴 → pending payment_shortfall 且 completed）；路径(3) 申诉 → resolve 同链路；scheduler 只读不提前改状态/押金/库存/通知
- `go test` 覆盖：退款分流判定（应付 ≤ 已付 → 退款 / 应付 > 已付 → 补缴，含免押金场景）
- `go test` 覆盖：GetOrder 待回应定损态返回 `damage` 对象（TestGetOrder_DamagePanel：金额/描述/照片/退款公式）
- checklist-verify.py：L-04 seq 2（订单详情入口）+ seq 3/4/7/8 的 displays 与 MessageDetail/OrderDetail/Payment JSX 交叉验证

### L-04B 定损补差支付（damage，#1719 补充）

**前置条件**：员工同意定损且定损金额 > 押金（`POST /appeals/:damage_id/agree` 返回 `payment_required:true` + amount + out_trade_no）

**流程**：
1. 员工同意定损（押金不足）→ 系统发消息通知顾客（action=payment，action_data 含 payment_required/amount/out_trade_no）
2. 消息详情 → 「去支付」→ 跳转 `/payment?type=damage&id=:order_id`（MessageDetail.jsx:83,127）
3. 支付页（type=damage）→ 可填写优惠码（OREZ 全免 / ENO 1%，服务端重算）→ 微信支付

**关键规则**：
- 四入口同源（#3602）：面板预览（`buildDamagePanelData`）、接受定损（`POST /api/appeals/:id/agree`）、支付页计算（`POST /api/pay/calculate`）与预支付（`POST /api/pay/prepay`）全部经 `computeDamageBreakdown`（折后租金 + 物流 + 未争议定损 − 已付合计含押金）
- `POST /api/pay/prepay` 的 `order_type=damage` 采用服务端定价（忽略客户端 `amount`；无待付金额返回 40900），优惠码在服务端基额上重算
- prepay order_type=damage 金额 = 补差金额（优惠码重算后），openid 由后端按 iam_sub 回填
- OREZ → amount=0 走 waive 记账（applySideEffects damage case → 订单 completed + 结算退款）
- 定损 pending 幂等收敛（#3586）：定损到账（damage 回调）后幂等关闭同订单其余 pending damage 记录（已 paid 记录及金额不变）；重复 damage prepay 只保留最新 pending（旧 pending 置 closed），不产生多条悬空 pending；其它订单及其它 order_type 的 pending 记录不受影响
- 支付完成回调 → 订单 completed → instrument 恢复 available

**验收**：prepay damage 无 open_id 可支付；OREZ/ENO 优惠码生效；回调后订单完成。

---

### L-04C 总账补缴（payment shortfall，全退款路径通用）

> 补充 L-04 退款分流判定的「不足」分支（L-04B 仅覆盖定损补差；本用例覆盖**总账**：实际租金+物流+逾期+赔偿 vs 已付总额，含免押金/优惠码少付场景）。

**触发条件**（三路径任一结算时判定）：应付总额（实际租金 + 物流费 + 逾期费 + 损坏赔偿）> 已付总额（现金实付 + 乐币抵扣 + 押金可抵）。

**流程**：
1. 结算判定不足 → 生成补缴记录（payment record，order_type=payment_shortfall，amount=应付−已付，status=pending，含超时时间戳 created_at）
2. **补缴通知**（action=payment_shortfall，结构化数据）：
   - content：情况说明（「您的订单实际费用超出已付金额，需补缴 ¥xx.xx」）+ 收据明细（颗粒度 = 订单详情费用明细）
   - action_data（结构化 JSON，MessageDetail 渲染用）：`{shortfall_amount, order_id, out_trade_no, breakdown: {rent, shipping_fee, overdue_fee, damage_amount, paid_total}}`
   - 按钮：「去补缴」→ 支付确认页 `/payment?type=payment_shortfall&id=:order_id`
3. **支付确认页**：显示完整明细（应付各项 + 已付总额 + 补缴差额）→ 确认支付（仅优惠码，补缴不可使用乐币，服务端重算）
4. 支付成功回调 → 订单 completed → 结算闭环（executeRefund 幂等）
5. 未支付 → 订单保持当前状态（等待补缴）

**关键规则**：
- 补缴金额 = 应付 − 已付，服务端计算（禁止前端自算）；定损补缴同源 `computeDamageBreakdown`（折后租金 + 物流 + 未争议定损 − 已付合计含押金，优惠券已折入租金不重复计入）
- 定损预支付（`POST /api/pay/prepay`）服务端定价：忽略客户端金额，按 `computeDamageBreakdown` 净缺口生成 pending 记录
- 补缴记录唯一（同一订单未完成补缴时不重复生成；重复支付防重由 out_trade_no 幂等）
- OREZ 全免 / ENO 优惠码对补缴同样生效（服务端重算，waive 走记账路径）
- 补缴完成前订单不关单（completed）

**验收**：
- `go test`：判定公式（应付 vs 已付，含免押金/优惠码少付/正常退款三场景）；补缴通知 action_data 结构化字段；回调结算闭环
- checklist-verify.py：L-04C 的 displays（补缴通知明细 + 支付确认页明细）与 MessageDetail/Payment JSX 交叉验证

---

### L-04D 补缴超时催缴（24h 线下催缴）

**前置条件**：存在超过 24 小时仍未完成补缴的订单（补缴记录 pending 且 created_at < now-24h）。

**流程**：
1. 每日维护事务（Ticker 服务，复用 audit_log_cleaner/deposit_refund_scheduler 模式，周期 1h 内扫描）：
   - 扫描 `order_payment_records`（type=payment_shortfall, status=pending, created_at < now-24h）未完成补缴
2. 生成**催缴报警通知**（action=collect_reminder）：
   - 通知对象：商户管理员（merchant_admin）+ 网点管理员（site_admin）
   - content：顾客/订单/补缴金额/超时时长/联系方式
   - 员工端可见 → 进入**线下催缴**环节（人工联系顾客）
3. 报警幂等：同一订单只报一次（或每 24h 重复提醒——本期只报一次，标记 reminded_at）

**关键规则**：
- 催缴不自动改订单状态（订单保持等待补缴）
- 补缴完成后报警记录标记已处理（或自动忽略：扫描跳过已补缴订单）
- 日志留痕（order_logs：补缴超时催缴事件）

**验收**：
- `go test`：扫描查询正确（24h 阈值/状态过滤）；报警通知创建（顾客 id 解析）；幂等（不重复报警）
- checklist-verify.py：L-04D 报警通知 displays 与 MessageDetail JSX 交叉验证

---

id: L-05
domain: lease
flow: 乐币规则配置
steps:
  - seq: 1
    action: 打开乐币规则管理页
    frontend:
      - platform: [pc]
        page: /system/gift-policies
        role: [namespace_admin]
        gate: "sys_perm 乐币规则权限位（或 rebate:manage）"
        reach: "系统管理 → 乐币规则"
        controls: [会员级别列表, 抵扣比例输入, 裂变比例输入, 邀请奖输入, 启用开关, 保存按钮, 全局参数卡片]
        displays: [级别名称, 当前抵扣比例, 当前裂变比例, 当前邀请奖, 生效状态, 全局参数]
        ops:
          - {type: api, method: GET, path: /admin/gift-policies}
          - {type: api, method: PUT, path: /admin/gift-policies/:level_id}
          - {type: api, method: GET, path: /admin/point-settings}
          - {type: api, method: PUT, path: /admin/point-settings}
    api: {method: PUT, path: /admin/gift-policies, params: [level_id, pay_ratio, referral_ratio, referral_reg_points, is_active]}
  - seq: 2
    action: 修改某级别比例并保存
    frontend:
      - platform: [pc]
        page: /system/gift-policies
        role: [namespace_admin]
        gate: ""
        reach: "乐币规则页 → 编辑行 → 保存"
        controls: [比例输入, 保存按钮]
        displays: [保存成功提示]
        ops:
          - {type: api, method: PUT, path: /admin/gift-policies/:level_id}
    api: {method: PUT, path: /admin/gift-policies, params: [level_id, pay_ratio, referral_ratio, referral_reg_points, is_active]}
  - seq: 3
    action: 支付页按新比例生效（顾客）
    frontend:
      - platform: [weapp, h5]
        page: /payment
        role: [customer]
        gate: ""
        reach: "支付页加载 → 按下单快照 points_policy_snapshot 取比例"
        controls: [点数抵扣滑块]
        displays: [乐币可用上限=floor(券后租金×下单快照比例)]
        ops:
          - {type: api, method: GET, path: /pay/calculate}
    api: {method: GET, path: /pay/calculate, params: [order_id, order_type]}
  - seq: 4
    action: 修改全局参数并即时生效
    frontend:
      - platform: [pc]
        page: /system/gift-policies
        role: [namespace_admin]
        gate: "rebate:manage"
        reach: "乐币规则页 → 全局参数卡片 → 保存全局参数"
        controls: [抵扣上限输入, 乐币有效期输入, 到期提醒提前量输入, 保存按钮]
        displays: [保存成功提示]
        ops:
          - {type: api, method: PUT, path: /admin/point-settings}
    api: {method: PUT, path: /admin/point-settings, params: [pay_ratio_max, point_batch_validity_months, point_expiry_reminder_days]}
---

# L-05 乐币规则配置

## 前置条件
- namespace_admin 登录 PC
- `membership_levels` 表有数据（级别主数据）

## 流程
1. 系统管理 → 乐币规则 → 列表展示各会员级别配置：
   - `pay_ratio`（抵扣比例）：仅 `rent`/`renewal` 可使用乐币，抵扣 ≤ floor(R_after_coupon × ratio_snapshot)（券在前、不含押金；比例取订单快照 `points_policy_snapshot`，整点使用，不溯既往）
   - `referral_ratio`（裂变比例）：被推荐人产生租金时，推荐人返佣 = floor(租金 × referral_ratio)
   - `referral_reg_points`（邀请奖）：被推荐人注册成功后发放给推荐人的乐币数
2. 全局参数卡片：抵扣上限 `pay_ratio_max`、乐币有效期 `point_batch_validity_months`、到期提醒提前量 `point_expiry_reminder_days` → 保存 → PUT /admin/point-settings（即时生效）
3. 编辑某级别 → 保存 → PUT /admin/gift-policies（`level_id=0` 兜底行可编辑）
4. 支付页与结算页按下单快照 `points_policy_snapshot` 取比例（新单加载最新策略并写入快照，历史订单不溯既往）

## 关键规则
- **一套规则，三处消费**：pay_ratio 管支付抵扣（L-01 seq2），referral_ratio 管裂变返佣（M-04），referral_reg_points 管邀请奖（注册时）
- **全局上限约束**：级别 pay_ratio ≤ `pay_ratio_max`（默认 1.0，硬上限 1.0）
- **不再有"退款返点给自己"**（`refund_ratio` 随 #1945 移除，L-06 同步）
- **分会员级别独立设置**：默认级别兜底（level_id=0）
- 归并旧体系：`points_policies.max_pay_ratio` 与 `membership_gift_ratios` 迁移至本策略，旧表退役
- 修改后仅影响**新发生的支付/退款**，历史订单快照不变
- **#1757 单位契约**：乐币账户（批次 `remaining_cents` 合计）与交易记录（`points_transactions.amount`）以**分**存储与传输（cents；1 乐币 = 1 元 = 100 分 = 1 整点；前端/支付页按乐币整点显示与提交，接口分值 `÷100` 换算为乐币）；比例（pay_ratio/referral_ratio）为 0~1 小数，基数分运算（抵扣 = floor(券后租金分 × ratio_snapshot)；返佣 = floor(租金分 × referral_ratio)）

## 数据模型
```sql
gift_policies
├── id (uuid)
├── level_id (int, unique, FK → membership_levels)  -- 0 = 默认兜底
├── pay_ratio (decimal)              -- 抵扣比例 0.00~1.00
├── referral_ratio (decimal)         -- 裂变比例 0.00~1.00
├── referral_reg_points (decimal)    -- 邀请奖乐币（flat）
├── is_active (bool)
├── created_at / updated_at

system_settings（全局参数，tenant_id = nil UUID）
├── pay_ratio_max                    -- 抵扣上限，默认 1.0
├── point_batch_validity_months      -- 乐币有效期（月），默认 24
├── point_expiry_reminder_days       -- 到期提醒提前量（天），默认 30
```

## 验收
- `go test` 覆盖：PUT 更新 → GET 回读 → /pay/calculate 按新比例返回 max_gift_amount；全局参数（pay_ratio_max/有效期/提醒）越界与即时生效
- checklist-verify.py：L-05 displays 与 PC GiftPolicies 页面交叉验证

---
id: L-06
domain: lease
flow: 退款差额结算
steps:
  - seq: 1
    action: 员工触发退款
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = deposit_refunding"
        reach: "通知链接 → 订单详情 → 退款按钮"
        controls: [退款按钮, 差额预览区]
        displays: [应付差额预览(R_after_coupon_actual, p_consumed, 提前归还退乐币（仅超额时）, 退现金)]
        ops:
          - {type: api, method: POST, path: /orders/:id/refund}
    api: {method: POST, path: /orders/:id/refund, params: []}
  - seq: 2
    action: 系统差额结算（内部）
    frontend: []
    api: {method: POST, path: /orders/:id/refund, params: [], internal: "L-06 v2 分账户：cap_actual=floor(R_after_coupon_actual_cents×ratio_num/(100×ratio_den)); p_consumed=min(p_used,cap_actual); p_refund=p_used−p_consumed; rent_cash_paid=分配账本读取（禁止 cash_paid−deposit 反推）; rent_cash_due=R_after_coupon_actual_cents−PointsToCashCents(p_consumed); rent_refund=max(0,rent_cash_paid−rent_cash_due); rent_shortfall=max(0,rent_cash_due−rent_cash_paid); deposit_refund=deposit_held−min(deposit_held,deductions); other_fee_shortfall=max(0,deductions−deposit_held); net_cash=rent_refund+deposit_refund−rent_shortfall−other_fee_shortfall"}
  - seq: 3
    action: 关单并累计花销（内部）
    frontend: []
    api: {method: POST, path: /orders/:id/refund, params: [], internal: "order.status=completed; total_spending+=C1"}
  - seq: 4
    action: 完成通知客户（顾客）
    frontend:
      - platform: [weapp, h5]
        page: /message-detail
        role: [customer]
        gate: ""
        reach: "消息列表 → 订单完成通知"
        controls: [完整收据展示区, 会员中心按钮/链接]
        displays: [订单完成标题, 感谢语, 标准收据(含乐器SN), 提前归还退乐币（仅超额时）, 正常返还只退押金, 退现金, 退款合计, 会员中心入口]
        ops:
          - {type: api, method: GET, path: /notifications/:id}
          - {type: navigate, target: /membership}
    api: {method: GET, path: /notifications/:id, params: []}
---

# L-06 退款差额结算

## 前置条件
- 金额定稿（InspectReturn good / AgreeDamage / ResolveAppeal / ConfirmSettlement）自动发起；员工可在 `deposit_refunding`（结算处理中）兜底/失败重试

## 流程
1. 定稿自动调用 `finalizeSettlementTx`；员工兜底/重试 → `POST /orders/:id/refund`（`refunding` 时幂等不重复发起，`failed` 可重试）
2. **差额结算（v2 分账户，2026-11 评审后）**：
   - **乐币**：仅 `rent`/`renewal` 可使用乐币；`ratio_snapshot` 取下单快照 `points_policy_snapshot`；`cap_actual = floor(R_after_coupon_actual_cents × ratio_num / (100 × ratio_den))`；`p_consumed = min(p_used, cap_actual)`；`p_refund = p_used − p_consumed`（现金一律分、乐币一律点/整点）
     （**提前归还**超额退点，回原批次并保留原到期日；少用不补发、不折现）
   - **正常返还**：正常返还只退押金，押金不含乐币，不涉及退乐币（`p_refund = 0`、`gift_points_refunded = 0`）
   - **取消订单**：全额退还实际使用乐币为独立合法路径，不套用提前归还差额法
   - **租金账户**：`rent_cash_paid_cents = 分配账本读取（禁止用 cash_paid − deposit 反推）`；`rent_cash_due_cents = R_after_coupon_actual_cents − PointsToCashCents(p_consumed)`；
     `rent_refund_cents = max(0, rent_cash_paid_cents − rent_cash_due_cents)`；`rent_shortfall_cents = max(0, rent_cash_due_cents − rent_cash_paid_cents)`
   - **押金账户**：`deposit_deductions_cents = min(deposit_held_cents, deductions_cents)`（deductions = 逾期 + 定损 + 物流）；
     `deposit_refund_cents = deposit_held_cents − deposit_deductions_cents`；`other_fee_shortfall_cents = max(0, deductions_cents − deposit_held_cents)`
   - **汇总**：`cash_refundable_cents`（毛额；API `cash_refundable` / breakdown `cash_refundable_gross`）`= rent_refund_cents + deposit_refund_cents`；`cash_payable_cents`（毛额）`= rent_shortfall_cents + other_fee_shortfall_cents`；
     `net_cash_cents = cash_refundable_cents − cash_payable_cents`（**执行层按净额一次收/付**；渠道/资金来源/协议不允许时按原交易分笔执行，账务合计仍等于 net_cash_cents；账本保留分账户分录）
   - 校验（守恒）：`net_cash_cents + PointsToCashCents(p_refund) = cash_paid_cents + PointsToCashCents(p_used) − R_after_coupon_actual_cents − deductions_cents`；`现金退款 ≤ 实收现金`、`退款合计 ≤ 实付总额`
   - **押金不得抵扣租金缺口**；**争议金额不抵扣**（申诉中原额挂起，仅结清无争议部分）
3. **状态与关单**：`net_cash>0` 发起现金退款后 `settlement.refund_status=refunding`、订单 `deposit_refunding`（「结算处理中」）、`deposit_refunded=false`；`REFUND.SUCCESS` 回调置 `refund_status=completed`、订单 `completed`、无真实 pending shortfall 时 `deposit_refunded=true`；`net_cash<0` 立即 pending `payment_shortfall` 且订单 `completed`（补缴不阻塞完成）；`net_cash=0`/仅乐币恢复成功直接 `completed`；`total_spending += C1`（实付现金口径）；财务路径不写 `instruments.stock_status`
4. **通知**：结算/退款通知标题统一「结算通知」，按实际账户分列 `退乐币`/`退现金`/`补现金`（有几项写几项，不写「仅」）；补缴义务通知标题「订单需补缴」仅围绕义务；补缴成功「补缴成功」、退款成功/失败通知各自独立幂等；保留收据明细 + 感谢语 + 会员中心链接

## 关键规则
- **三条不可违反的口径（v2）**：① 押金 ≠ 折扣（独立账户、独立退还）；② 应付租金按标价重算（禁止用实付/标价倒推日租）；③ 乐币只退超额（`p_refund = max(0, p_used − cap)`）
- **乐币比例取下单快照**（`points_policy_snapshot`），政策变更不溯既往；缺快照老单 fallback 最新并标 `legacy_policy`
- **新单必须足额收款**：`cash_paid = R_after_coupon_cents − PointsToCashCents(p_used) + deposit_cents`（券在前，Q16）；历史少收单标 `legacy_underpaid`，不追溯
- **净额结清的三条硬约束**：协议授权（押金可扣项须在《租用服务协议》明示）/ 争议不抵扣（申诉挂起）/ 账本分账户（净额只作用于现金动作）
- **对外毛额 / 执行净额（#2424）**：API `cash_refundable` / `payable_shortfall` 为**毛额**；`net_cash` 为**执行口径**（>0 退款、<0 补缴、=0 直接 completed）；`settlements.cash_refundable`（DB 列）存**实际现金净退款**；`gift_points_refunded` = 乐币退还面值；`total_refund` = API `cash_refundable`（现金退款毛额）+ 乐币退还面值，前端必须分列现金退款/乐币退还/退款合计；`refund_records` 中 `method=wechat_pay` 仅包含实际微信现金退款，乐币退还单列 `method=gift_points`，禁止混加为「退款·微信」
- **优惠券权威（#2424 Rev.6）**：逐笔 `order_payment_records.coupon_discount` 为权威（`orders.coupon_discount` 仅 legacy 按段原价占比兜底）；`R_after_coupon = rentPayable − usedCoupon`，`usedCoupon = Σ Usage[i]/Days[i] × segmentCoupon[i]`，乐币只走 `p_used`
- **累计花销口径 = 实付现金租金（`rent_cash_due_cents`，不含押金、不含乐币面值）**：防止乐币循环放大（行业惯例：按实付现金计）
- **不再发放退款返点**（#1945 取消"退款返点给自己"，`refund_ratio`/`refund_rebate` 已移除）
- 支付快照必须存 `points_policy_snapshot`（含 `ratio_num/ratio_den`，修复此前仅存 scope_type/scope_id 导致比例缺失）
- 支付回调使用乐币后必须同步扣减 `cash_paid`（防结算双计）
- `ConfirmSettlement` 手动确认路径同样走 `finalizeSettlementTx`；`deposit_refunded` 仅在退款侧完成且无 pending shortfall 时置 true；乐币恢复 fail-closed（不足/失败回滚事务）；`DepositRefundScheduler` 仅只读观察，不提前改订单/押金/库存/通知

## 验收
- `go test` 覆盖：正常返还只退押金（p_refund=0）/ 提前归还超额乐币分账退回 / 取消订单全额退实际使用乐币 / total_spending=C1 / 无 refund_rebate 产生 / 完成通知含收据+会员中心链接
- checklist-verify.py：L-06 seq1/4 的 displays 与 OrderDetail/MessageDetail JSX 交叉验证

---
id: L-07
domain: lease
flow: 订单详情页行为（角色×状态→控件矩阵）
steps:
  - seq: 1
    action: 顾客视角订单操作
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [customer]
        gate: ""
        reach: "MyLeases → 订单详情"
        controls: [支付按钮(reserved), 取消按钮(paid/pending_shipment), 确认收货按钮(in_transit/shipped), 续期按钮(in_lease/expired), 归还按钮(in_lease/expired)]
        displays: [订单状态, 订单信息, 物流信息, 乐器信息]
        ops:
          - {type: api, method: POST, path: /pay/prepay}
          - {type: api, method: POST, path: /orders/:id/cancel-by-user}
          - {type: api, method: PUT, path: /warehouse/orders/:id/delivery}
    api: {}
  - seq: 2
    action: 员工发货（跳转独立发货页）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = paid/pending_shipment 且 isStaff"
        reach: "员工订单详情 → 发货按钮"
        controls: [发货按钮]
        displays: [订单信息]
        ops:
          - {type: navigate, target: "/staff/shipping?order=:id"}
    api: {}
  - seq: 3
    action: 员工接收并转发（跳转独立发货页）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = in_transit 且 isStaff"
        reach: "员工订单详情 → 接收并转发按钮"
        controls: [接收并转发按钮]
        displays: [订单信息]
        ops:
          - {type: navigate, target: "/staff/shipping?order=:id"}
    api: {}
  - seq: 4
    action: 员工收货验收（跳转独立收货页）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = returning 且 isStaff"
        reach: "员工订单详情 → 接收按钮"
        controls: [接收按钮]
        displays: [订单信息]
        ops:
          - {type: navigate, target: "/staff/receiving?order_id=:id"}
    api: {}
  - seq: 5
    action: 员工退款（#1607）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "订单状态 = deposit_refunding 且 isStaff"
        reach: "员工订单详情 → 退款按钮"
        controls: [退款按钮]
        displays: [订单信息, 定损金额, 应付差额预览]
        ops:
          - {type: api, method: POST, path: /orders/:id/refund}
          - {type: navigate, target: "/payment?type=refund"}
    api: {method: POST, path: /orders/:id/refund, params: []}
  - seq: 6
    action: 员工取消免押金订单（担保人不符）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [staff]
        gate: "order.deposit_waived = true 且 isStaff（担保人卡片内）"
        reach: "员工订单详情 → 担保人卡片 → 取消订单按钮"
        controls: [取消订单按钮]
        displays: [担保人信息]
        ops:
          - {type: api, method: POST, path: /warehouse/orders/:id/staff-cancel}
    api: {method: POST, path: /warehouse/orders/:id/staff-cancel, params: [reason]}
---

# L-07B 续期支付（renewal，#1719 补充）

## 前置条件
- 订单状态 in_lease / expired（顾客可续期）
- 续期金额由 Renewal 页计算（GET /orders/:id/renewal/calculate → total_amount）

## 流程
1. 订单详情（in_lease/expired）→ 点「续期」→ 跳转 Renewal 页（`/renewal?order=:id`，H5）/ `pages-weapp/renewal/index?order=:id`（weapp）
2. Renewal 页计算续期费 → 跳转支付页 `/payment?type=renewal&id=:orderId&amount=:total_amount`（Renewal.jsx:84 / pages-weapp/renewal/Renewal.jsx:80）
3. 支付页（type=renewal）→ 可填写优惠码（OREZ 全免 / ENO 1%，服务端重算）→ 微信支付（openid 由后端从本地 users 缓存回填，前端不传 open_id）

## 关键规则
- **续费押金沿用原押金、不重复收取**（2026-11 确认）；若续费时调整档位（全额→差额等），仅收取差额部分并更新 `deposit_held`
- 续费租金按 `term_versions` 追加（不重写 `pricing_breakdown`），结算时按版本累计重算 `R_actual`
- 优惠码对所有支付类型通用（#1719）：amount 传原金额 + coupon_code，后端 coupons 表重算（waive→0 走记账分支；percent→按比例）
- 无优惠码时 amount = 续期计算总额

## 验收
- prepay order_type=renewal：无 open_id 时后端按 iam_sub 解析微信绑定（`wx_user_bindings`，经 `ResolveUserOpenid`；`users.wx_openid` 已废弃 #2019）回填（不再 400）
- OREZ → amount=0 走 waive 记账（applyRenewalSideEffects）；ENO → 1% 走真实 JSAPI

---

# L-07 订单详情页行为（跨端一致性标准）

## 前置条件
- 用户已登录（顾客或员工）
- 订单详情数据已加载（GET /orders/:id）

## 跨端一致性要求（H5 与 weapp 必须一致）

| 角色 | 状态 | 控件 | 动作 | 交互模式（统一） |
|------|------|------|------|------|
| 顾客 | reserved | 支付 | POST /pay/prepay | 订单详情内嵌 |
| 顾客 | paid/pending_shipment | 取消 | cancel-by-user | 订单详情内嵌 |
| 顾客 | in_transit/shipped | 确认收货 | delivery | 订单详情内嵌 |
| 顾客 | in_lease/expired | 续期/归还 | renewal/return | 订单详情内嵌 |
| 员工 | paid/pending_shipment | 发货 | 跳转发货页 | **跳转独立页** `/staff/shipping` |
| 员工 | in_transit | 接收并转发 | 跳转发货页 | **跳转独立页** `/staff/shipping` |
| 员工 | returning | 收货验收 | 跳转收货页 | **跳转独立页** `/staff/receiving` |
| 员工 | deposit_refunding | 退款/重试退款 | POST /orders/:id/refund（提交后保持「结算处理中/退款处理中」，等 REFUND.SUCCESS 回调后完成；不本地强制 completed） | 订单详情内嵌 |
| 员工 | deposit_waived | 取消订单 | staff-cancel（reason=担保人不符合要求） | 担保人卡片内嵌 |

## 关键规则（决策记录）
- **发货/收货采用跳转独立页模式**（订单详情页只放入口按钮，业务操作在独立页完成）——H5 现行模式，weapp 需对齐（当前 weapp 是内嵌表单，需改造为跳转，见 #1610/#1611）
- 员工取消订单按钮仅出现在免押金订单（deposit_waived）担保人卡片内（#1557）
- 退款按钮仅 deposit_refunding 状态（#1607）；`settlement.refund_status=refunding` 时禁用显示处理中，`failed` 可重试；完成后订单详情仍展示需补缴/去补缴（若存在 pending shortfall）
- weapp 的 OrderDetail 独立副本（pages-weapp/order-detail）需与共享版行为一致——最终目标：**weapp 薄壳引用共享 OrderDetail.jsx**（消除双代码库）

## 押金三态与信用评测导入流程（#2327 S4 / #2352；#3163 评测停用期口径，**取代 #2321 的确认页选择器方案**）

### 流程（档位在确认页决定；默认评测停用期，不跳评测页）

> **评测停用期（默认，`PAYSCORE_ENFORCE=0` 或未设置）**：`GET /api/config` 下发 `credit_assessment.enabled=false`；确认页/支付页不展示评测相关文案/入口；下单响应 `requires_assessment=false`；下单不写 `credit_state=pending`（`credit_state=''`）。**三档（`full` / `reduced` / `zero`）在停用期都不要求评测、都不跳评测页**。
>
> **启用期（`PAYSCORE_ENFORCE=true`）**：恢复独立评测页流程（见「启用期流程」）。

#### 停用期流程（默认，`PAYSCORE_ENFORCE=0`）

1. **确认订单页**：展示租金与全额押金；**乐器全额押金 > 0 时**提供一个「**差额押金**」拉杆——
   打开后显示担保人规则与**已保存担保人列表（可直接勾选，≥2 位）**，并可在本页新增担保人。
   新增担保人前可点击「下载担保合同模板」获取模板（H5 新窗口打开；weapp `downloadFile` + `openDocument`，失败复制链接并 toast）；填写担保人信息后必须上传身份证正反面及必需「担保合同」照片（模板为静态 PDF，担保人三张照片（身份证正反面及担保合同）均走通用上传接口 `POST /api/upload`，不调用 `POST /api/user/id-photo` / `DELETE /api/user/id-photo`，不写入/不失效顾客本人证件与实名状态），保存后选中 ≥2 位担保人。
   全额押金 = 0 的乐器不显示该拉杆（零押金场景）。
   - ~~确认页只展示全额、档位在支付页选~~（#2352 Rev.2 原方案，**#2357 已改判**：支付页选择位于页面最底部，决定过于重要不宜隐藏）。
2. 点「提交订单」→ **建单**（`deposit_credit_path=payscore`，`credit_state=''`）→ **直接进入支付页**
   （H5：`/payment?type=rent&id=…`；weapp：`/pages-weapp/payment/index?…`）。
   - **不跳评测页**：`full` / `reduced` / `zero` 三档均不要求评测、不跳评测页；评测页入口隐藏（停用期不可达）。
   - `POST /api/orders/:id/credit-assessment` → HTTP 400 / `40002`「信用评测已停用」（三档一致，不调 provider、不写库）。
   - 支付闸门放行（不返回 `40320`）；`GET /api/orders/:id/credit-status` 返回 `requires_assessment=false` 且不查 provider。
3. 支付页按订单已定档位直接展示应付金额（**不再二次选择档位**，避免与已提交的担保人/档位不一致）。

#### 启用期流程（`PAYSCORE_ENFORCE=true`）

1. **确认订单页**：同停用期的档位选择与担保人材料。
2. 点「提交订单」→ **建单**（携带所选档位与担保人，`deposit_credit_path=payscore`，`credit_state=pending`）→ 跳转**独立信用评测页**
   （H5：`/credit-assessment?order_id=…`；weapp：`pages-weapp/credit-assessment/index?order_id=…`）。
   - **启用期三档一致进入评测页**（`full` / `reduced` / `zero` 均要求 `approved`）；支付闸门对 `payscore` 新单（含 `zero`，含乐器原价 > 0 的零押金乐器）一律要求 `approved`（见「评测状态与支付闸门」）。
   - **评测标的金额 = 乐器原价**（固定值，不随押金档位/差额变化）。
   - 该评测页 URL 作为**微信支付分申请提交的页面地址**（S0 #2328 使用）。
3. 评测完成后进入**支付页**：按订单已定档位直接展示应付金额（**不再二次选择档位**）。

### 提交即建单（锁库存）与超时释放（#2352 F1/F3，2026-11-15 真机确认）

- 点「提交订单」时**订单已创建**（`status=reserved`），乐器随之锁定（`stock_status=rented`），`payment_deadline` 默认 +10 分钟（`merchant_settlement_configs.payment_timeout` → 系统设置 → 默认 10）。
- 超时由 `ReservedOrderScheduler`（30s 扫描）将订单置 `cancelled`、乐器置回 `available`，并记录 `order_status_history.notes=支付超时自动取消`。
- 用户放弃支付/评测后可在两处继续：**乐器详情页**（本人 `reserved` 单显示「待支付 + 截止倒计时 + 继续评测/去支付」）与**我的租赁 → 未支付**（支付/取消）。
- **评测页在「仍需评测」时显示订单截止时间**（`GET /api/orders/:id/credit-status` 返回 `payment_deadline` / `order_status`），
  并提示「超时订单自动取消」；`credit_state=approved` / `rejected` / `expired` 或 `requires_assessment=false` 时**不再显示该倒计时**
  （`payment_deadline` 支付后不清空，继续显示会让顾客误以为还要评测且订单将取消，#3072）。该倒计时与评测页入口仅启用期适用。
- **服务单补建（仅启用期）**：启用期下单即落 `credit_state=pending`，但 `credit_service_order_no` 为空表示评测尚未真正创建；
  `POST /api/orders/:id/credit-assessment` 在「pending 且无服务单」时必须补建（否则页面误判「评测进行中」而永久轮询，评测标的金额恒为 0 → 显示「待微信返回」）。停用期下单 `credit_state=''`、无服务单，该端点直接返回 HTTP 400 / `40002`「信用评测已停用」。

### 三场景（含小票形态）

| 场景 | 条件 | 实付押金 | 小票押金项 | 担保人 |
|------|------|---------|-----------|-------|
| **全额支付** | 乐器全额押金 > 0，用户选全额 | 全额押金 | **有** | 0 |
| **零押金** | **乐器全额押金 = 0** 且通过零押金双证资格（见下） | 0 | **无**（小票不出现押金项） | 0 |
| **差额支付** | 乐器全额押金 > 0，用户选差额**且已提供 ≥2 位担保人** | `deposit_reduced`（第二档） | **有**（金额=实付差额） | **≥2** |

- 乐器未配置 `deposit_reduced`（或差额 ≥ 全额）→ 不提供差额选项（仅全额/零押金）；`deposit_reduced=0` 属于**已配置的零差额档**，仍要求差额档资格（实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，#3161）。
- 下单接口对档位的校验（#2357）：`full` 恒可；`reduced` 必须已配置第二档且 `< 全额`；`zero` **仅当乐器全额押金 = 0**（`40002` 拒绝）。
- `orders.deposit_tier` ∈ `full` / `reduced` / `zero`；`orders.deposit` = 实付押金（零押金场景为 0，小票据此抑制押金项）。
- **历史**：旧 `deposit_waived=true` 订单不追溯；旧请求字段仅兼容映射为 reduced（仅旧客户端/历史单，新 UI 不再产生 internal 路径订单）。
- **退款/结算**：均以 `orders.deposit` 实付为基准；零押金场景无押金退款项。

### 评测状态与支付闸门

- 评测状态落库 `credit_state` ∈ `''` / `pending` / `approved` / `rejected` / `expired`（随订单记录）；停用期下单为 `''`。
- **停用期（`PAYSCORE_ENFORCE=0` 或未设置，默认现行口径）**：三档均不要求评测；`requires_assessment=false`；`POST /api/orders/:id/credit-assessment` → HTTP 400 / `40002`「信用评测已停用」；`GET /api/orders/:id/credit-status` 返回 `requires_assessment=false` 且不查 provider；支付闸门放行（不返回 `40320`）；评测页入口隐藏（停用期不可达）。
- **启用期（`PAYSCORE_ENFORCE=true`）**：
  - **所有 payscore 新单**（含全额档）未 `approved` → 支付被拦截（403 / 业务码 40320）。
  - **三档一致（#2418 / #2980）**：`full` / `reduced` / `zero` 在 `PAYSCORE_ENFORCE=true` 下**均**要求 `approved`（internal 路径不豁免）。
    payscore 新单（含 zero）不豁免评测——零押金**不**因 `orders.deposit = 0` 而免评测，评估标的 = 乐器原价（Owner 2026-12-04 裁定）。
    - **豁免仅限历史非 payscore 零押金单**：`deposit_credit_path` 非 payscore（历史空路径）且 `orders.deposit = 0` 的旧订单继续放行；
      判据**不是**单纯的「订单押金为 0」（新单一律 `path=payscore`，空路径仅存在于历史单）。
    - **Owner 裁定（2026-11-15）**：全额档**同样**要求评测通过——不存在「改用全额押金即可绕过」的出口；
      被微信判 `rejected` 的用户本单无法支付，需联系客服（`credit_rejected` 文案不得再引导改用全额）。
    - 相应前端：评测页被拒文案、支付页闸门提示均按此口径；`creditFlow.creditGate(rejected).action = 'blocked'`。
- 切换开关为 `PAYSCORE_ENFORCE`（`GET /api/config` 下发的 `credit_assessment.enabled` 同源）；默认停用（`false`/未设置）。

### 零押金双证资格（#3163 / #3171 / #3827）——取代 #1867 内部免押口径

- **零押金条件**：乐器全额押金 = 0 **且** 顾客双证资格通过：
  - `id_card_ready`：`face_verified=true` 优先（旧 #3827 存量证件照曾清理仍视为身份证就绪；2027-01-03 新口径审核通过后保留证件照，不再产生清理缺口），或 `id_photo_front` 与 `id_photo_back` 均非空；
  - `face_verified=true`（已完成人脸核身）；
  - `id_photo_other` 已上传（第二证件照非空）；
  - `id_photo_other_verified=true`（第二证件已审核通过）。
  - `id_photo_other_type`（`student` / `teacher` / `work` / `other`）仅作第二证件类型标签展示，**不参与资格判定**。
- **不合格下单**：HTTP 403 / `40301` + `data.reasons`：`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified` / `user_not_found` / `profile_not_ready`（前端降级 `load_failed`）。实名门禁 `40310` 先于 `40301`（两码并存）。
- **#1867 历史口径，已停用**：旧 `internal` 内部免押资格（`GET /api/user/deposit-waiver/eligibility`、旧内部信用分与推荐信模板、员工核对担保人+推荐信）仅保留给历史订单与旧客户端兼容，新 UI 不再展示该面板；新 payscore 路径（停用期或启用期）均不再以内部资格作为零押金条件。
- 员工侧「担保人不符合要求 → staff-cancel」流程对差额档**继续适用**（担保人仍由员工联系确认）。

### 担保协议模板与订单实例（#3427）

适用：平台按押金档启用担保协议模板；订单需要签署协议时，顾客/员工在订单详情下载服务端生成的实例 PDF。

流程：
1. 平台（权限 `banner:manage`）在 PC `/system/agreement-templates` 上传模板（`.doc/.docx/.pdf`，≤20MB）并**启用模板**（按押金档 `full`/`reduced`/`zero`/`all`，仅 `.docx` 可启用；同适用范围同一时刻只允许一个启用版本，冲突返回 `409/40900`，确认后以 `replace=1` 替换；历史版本停用不删除、只读可查）；
2. 顾客/员工在订单详情「担保协议」卡片（`required && template`）点击「下载担保协议」**下载实例** PDF：由服务端按启用模板生成，含订单号、乐器 SN、租期、金额、承租人、担保人六类要素；首次下载即冻结（`instance_sha256`/`instance_generated_at` 留痕），后续同字节返回；要素缺失/DB 读取失败返回 `500/50000`，不产出空字段文书；
3. 下载与模板读取均经鉴权端点（私有存储 `agreements_template/`、`agreements_instance/`，禁止 `/uploads` 公开直链；匿名 401、越权 404、缺权限 403）。

> 后续：签署件扫描上传/审核属 #3428；未签门禁属 #3429。

### 差额档担保协议（签署件上传与审核，#3428）

适用：订单满足协议要求（订单状态 ∈ `reserved` / `paid` / `pending_shipment` 且存在启用的 `deposit_tier` 模板；`enabled_at` 之前的存量订单不追溯）。模板管理/订单实例下载属 #3427；未通过审核前的支付/发货门禁属 #3429。

流程：
1. 顾客（订单承租人）在订单详情「担保协议」卡片进入签署页（`/agreement-sign?order_id=…`）；
2. 上传担保人签字的扫描件：PDF / JPEG / PNG，**≤10MB**（按文件内容判定类型，伪装扩展名会被拒绝 `40003`）；
   - weapp：相册选图 / 拍照两条路径均可，也可选会话里的 PDF；H5：文件选择；
3. 上传成功 → 状态 `pending_review`（待审核），顾客侧只读提示「审核中」；
4. 员工在 PC「担保协议审核」队列（`/agreement/reviews`）预览签字件并：
   - 通过 → `approved`；
   - 驳回 → 必须填写驳回原因 → `rejected`（顾客签署页与订单详情展示驳回原因）；
5. 顾客按驳回原因修改后**重新上传** → 回到 `pending_review`（幂等：同一订单只保留一条协议行/一条待审记录，`upload_count` 递增，旧驳回原因清空并归档在审核留痕日志）。

约束：签署件为合规材料，存私有目录/私有桶，**不得**经 `/uploads` 公开路径读取；读取只经鉴权端点，匿名/他人/跨租户一律 401/404。



## 验收
- checklist-verify.py：L-07 各 seq 的 page/controls/api 在 weapp+h5 均通过（配合 #1613 修复）
- H5 与 weapp 订单详情渲染同一控件集（真机对比）

## 已知缺口（待 #1610/#1611 实现）
- weapp 发货/收货跳转目标页面未注册（死链）→ #1610
- weapp 退款按钮缺失 → #1611
- ~~H5 员工取消订单按钮缺失~~ → ✅ 已修复（#1616，commit 682cdd4a）
- weapp 独立副本与共享版行为漂移 → #1611（薄壳化）

---
id: L-08
domain: lease
flow: 员工工作台（跨端入口）
steps:
  - seq: 1
    action: 员工打开工作台
    frontend:
      - platform: [weapp, h5]
        page: /profile
        role: [staff]
        gate: "isStaff（JWT role ≠ USER 且含 oid/tid）"
        reach: "底部导航 → 我的 → 员工工作台金刚区"
        controls: [乐器管理入口, 订单管理入口, 发货入口, 收货入口]
        displays: [员工角色标识, 工作台入口列表]
        ops: []
    api: {}
  - seq: 2
    action: 进入订单管理
    frontend:
      - platform: [weapp, h5]
        page: /staff/orders
        role: [staff]
        gate: ""
        reach: "员工工作台 → 订单管理"
        controls: [订单列表, 状态筛选, 分页加载]
        displays: [订单号, 状态, 租赁人, 创建时间]
        ops:
          - {type: api, method: GET, path: /merchant/orders}
    api: {method: GET, path: /merchant/orders, params: [page, pageSize, status]}
---

# L-08 员工工作台（跨端一致性）

## 前置条件
- 员工登录（site_admin/site_member），JWT 含 oid/tid
- H5 与 weapp Profile 页均已实现员工金刚区

## 流程
1. 底部导航「我的」→ 员工视角显示工作台金刚区（顾客视角显示顾客菜单）
2. 入口：乐器管理 / 订单管理 / 发货 / 收货（与 H5 员工金刚区一致）
3. 订单管理 → 订单列表（GET /merchant/orders，本网点订单）

## 关键规则
- **#2089 金刚区按角色适配**：纯维修师（`isPureTechnician`）显示「待报价（角标）/ 维修中 / 已完成 / 系统通知」；员工兼师傅（site 角色 + `repair_technician`）员工项 + 「待报价」；纯员工保持现状（roles 来自 `GET /site-members/me` = 网点角色 ∪ `fn_roles`，#2082）
- H5 与 weapp 员工工作台入口一致（#1609 调查：weapp Profile 缺员工工作台）
- 员工订单列表在 weapp 需注册 staff-orders 页（#1611）
- 乐器管理在 weapp 需注册 staff-instruments 页（#1612）

## 验收
- checklist-verify：L-08 各 seq 的 page/controls/api 在 weapp+h5 均通过（#1610/#1611/#1612 实现后）

---

### 待支付订单金额修改（#3516）

- **适用**：`reserved`（待支付）订单；后台网点管理员/网点员工（`site_admin` / `site_member`，具备 `order:amount_edit` 权限位）在 PC 订单详情页「金额明细」点击「修改金额」。
- **流程**：弹窗逐项编辑租金/押金/物流费（留空=不改）→ 选择原因分类并填写原因 → 预览「修改前 → 修改后」与应付 → 提交 → 详情与日志刷新。
- **用例**：
  1. `reserved` 订单可改租金/押金/物流费；修改后 `GET /api/orders/:id` 的 `fee_detail` 与应付金额按新值逐分一致（押金改动清空 `deposit_tier`）；
  2. 非 `reserved` 状态（含 `paid`、`in_transit`、`in_lease`、`completed`、`cancelled` 等）→ 409 / `40904`；
  3. 无 `order:amount_edit` 权限（顾客/维修工程师/商户管理员/系统管理员默认无）→ 403 / `40305`；跨网点/跨租户订单 → 404 / `40400`；匿名 401；
  4. 每次修改写 `order_logs`（`event=amount_edited`，`detail` 为 JSON 对象，含 `items[].{field,label,before_cents,after_cents,delta_cents}`、`total_before_cents`/`total_after_cents`、原因、操作人）与 `audit_logs`（`action=order.amount_edited` 同份 details）；未变更项不出现；`GET /api/orders/:id` 与 `GET /api/orders/:id/logs` 返回的 `detail` 为对象；
  5. 重复 `request_id` 幂等返回原结果、不重复写日志/审计/不改订单；负金额、空原因、无变化 → 400 / `40002`；
  6. 改价后旧 `pending` rent 支付记录关闭（`fail_reason=order_amount_edited`）并尽力 `CloseOrder`；用户支付按新应付成交（prepay 忽略客户端旧金额、旧金额/已关闭回调被拒绝且订单保持 `reserved`）；支付页传押金档位不覆盖人工押金。

## 域级参考

- 状态机: `docs/archive/reports/state-machine.md`
- 结算公式: cases.md §2.7（迁移后见本文件历史）
- 展示原则: §2.8 合同快照 vs 实际结算分离
