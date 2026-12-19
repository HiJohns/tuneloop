---
id: R-01
domain: repair
flow: 维修工单（v3 legacy，创建已废弃 #2055）
visibility: 仅员工/维修师可见（创建入口已废弃，由接收/归还定损「有损坏」自动置乐器 repair_status=repair_pending 驱动，维修师工作台处理）；顾客侧**保留只读历史/在途单**（#2050）；#3656 Rev2 统一可见性：店员（含 `site_member`/`site_admin`/`merchant_staff`/`merchant_admin`）见本网点/本商户工单；维修师见 `worker_id` 本人 + 未认领（`worker_id` 空且非终态）工单；跨商户隔离（PC `/repair/requests`、移动端 `/my-repairs`）
---
steps:
  - seq: 1
    action: 创建维修工单（已废弃 #2055）
    status: deprecated
    note: "顾客手选「商户-网点」的创建流程已删除（页面 `/create-repair` + 端点 `POST /repair-requests`）。新路径：顾客选维修师 → 创建维修服务单（见 repair-service.md）；员工/维修师侧「乐器维修」由接收/归还定损「有损坏」自动置 `instrument.repair_status='repair_pending'` 驱动。顾客仅保留只读历史/在途单。"
  - seq: 2
    action: 查看报价并接受
    frontend:
      - platform: [weapp, h5]
        page: /repair-request/:id
        role: [customer]
        gate: "状态 = pending_assessment"
        reach: "维修工单 → 报价列表"
        controls: [报价卡片, 接受报价按钮]
        displays: [材料费, 服务费, 物流费, 工期, 评论]
        ops:
          - {type: api, method: POST, path: /repair-requests/:id/quotes/:qid/accept}
          - {type: navigate, target: /payment}
    api: {method: POST, path: /repair-requests/:id/quotes/:qid/accept, params: []}
  - seq: 3
    action: 支付维修费
    frontend:
      - platform: [weapp, h5]
        page: /payment
        role: [customer]
        gate: "状态 = pending_payment"
        reach: "接受报价 → 支付"
        controls: [点数抵扣, 优惠码输入, 确认支付按钮]
        displays: [材料费, 服务费, 物流费, 合计, 优惠后金额]
        ops:
          - {type: api, method: POST, path: /pay/prepay}
    api: {method: POST, path: /pay/prepay, params: [order_type=repair, order_id, amount, coupon_code]}
  - seq: 4
    action: 填写寄送物流
    frontend:
      - platform: [weapp, h5]
        page: /repair-request/:id
        role: [customer]
        gate: "状态 = pending_ship"
        reach: ""
        controls: [物流公司, 单号输入]
        displays: [收货地址(系统给), 中转地址+转入单号]
        ops:
          - {type: api, method: PUT, path: /repair-requests/:id/tracking}
    api: {method: PUT, path: /repair-requests/:id/tracking, params: [tracking_company, tracking_number]}
  - seq: 5
    action: 确认收货
    frontend:
      - platform: [weapp, h5]
        page: /repair-request/:id
        role: [customer]
        gate: "状态 = returned"
        reach: ""
        controls: [确认收货按钮]
        displays: [维修结果]
        ops:
          - {type: api, method: POST, path: /repair-requests/:id/confirm-receipt}
    api: {method: POST, path: /repair-requests/:id/confirm-receipt, params: []}
---

# R-01 客户维修工单（v3）

## 前置条件

> **金额表示法（#1728）**：API/存储一律分（int64，1 元 = 100 分）；前端显示 ÷100。
- 顾客已登录，自有乐器

## 流程
1. 创建维修工单（SN 防抖回填 → 唯一性 → 选商户）
2. 待估价：查看报价（受控仅见单号）→ 择一接受
3. 待付款：支付（材料+服务+物流）
4. 待发送：填物流 → 网点收货 → 维修中
5. 已发回 → 确认收货 → 评价/申诉

## 关键规则
- 5 工作日未接受报价 → 自动关闭（到期前 24h 提醒）
- 合作商户经中转网点扇出竞价
- 报价单跨网点互不可见

## 验收
- `go test -run TestCreateRepairRequest|TestGetRepairRequest|TestListRepairRequest ./handlers/ -v`（v3 维修工单；原 `TestIntegration_Scenario3_MaintenanceProcess` 随遗留维保模块于 #1886 移除）

---
id: R-02
domain: repair
flow: 维修报价调整（requote）
steps:
  - seq: 1
    action: 收到重新报价通知
    frontend:
      - platform: [weapp, h5]
        page: /repair-request/:id
        role: [customer]
        gate: "状态 = repairing 且存在 requote"
        reach: "通知 → 维修工单"
        controls: [新报价卡片, 接受按钮, 拒绝按钮(待前端接入)]
        displays: [原报价, 新报价, 差额, 材料/服务/物流费对比]
        ops:
          - {type: api, method: POST, path: /repair-requests/:id/quotes/:qid/accept}
          - {type: navigate, target: /payment}
    api: {method: POST, path: /repair-requests/:id/quotes/:qid/accept, params: []}
---

# R-02 维修报价调整

## 前置条件
- 维修中维修师重新报价（仅一次）

## 流程
1. 维修师 requote → 通知顾客
2. 顾客接受 → 补差款 → 维修继续
3. 拒绝 → 回退结算 → return_pending

## 关键规则
- 拒绝后仅付检查费+物流+中转费，多余退款封底 0
- 关联 Issue: #1577（新旧报价对比确认页）

---
