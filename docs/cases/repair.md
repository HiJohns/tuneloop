---
id: R-01
domain: repair
flow: 维修工单（v3 legacy，创建已废弃 #2055）
visibility: 仅员工/维修师可见（创建入口已废弃，由接收/归还定损「有损坏」自动置乐器 repair_status=repair_pending 驱动，维修师工作台处理）；顾客侧**保留只读历史/在途单**（#2050）；#3656 Rev3 当前登录组织上下文可见性：商户员工见本商户全部（`scope=all`）与未分配（`scope=unassigned`）；纯维修师见 `worker_id` 本人（`scope=mine`，不含本人创建）+ 未分配非终态；网点级见严格本网点 `all` 与 `created_by` 本人 `mine`；组合身份三者并集；平台管理员/顾客不可见；PC 认领 `POST /api/repair-requests/:id/claim` 并发安全；跨商户隔离（PC `/repair/requests`、移动端 `/my-repairs`）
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

## 可见性与范围（#3656 Rev3）

- **角色仅按当前登录组织上下文**：商户级 `merchant_admin`/`merchant_staff`/`repair_technician`，网点级 `site_admin`/`site_member`；禁止合并其它组织/本地 `site_members`/`users.roles` 放大；平台/系统管理员不参与（入口隐藏、接口 403）。
- **工单 `scope=all|mine|unassigned`**：商户员工 `all`（本商户全部，含各网点+无网点归属；排除他商户站点+本商户 tenant 异常行）/`unassigned`；纯维修师 `mine`（`worker_id` 本人，不含本人创建）/`unassigned`（`worker_id` 空且状态排除 `closed/cancelled`）；组合 `all|mine|unassigned`（`mine` 按维修师规则）；网点级 `all`（严格本网点）/`mine`（本站点 `created_by` 本人）；越权 403，未知 400。服务单无 `unassigned`。
- **历史无创建人**：`repair_requests.created_by` 为可空列且**不回填**；`created_by IS NULL` 历史行仅出现在 `all`，不进入任何人的网点 `mine`；新创建路径写创建人 IAM sub。
- **PC 认领**：`POST /api/repair-requests/:id/claim` 仅当前商户维修师/组合可认领未分配非终态工单；条件 UPDATE 保并发（双请求仅一个 200、一个 409/40900「工单已被其他维修师认领」）；本人重复认领幂等 200；已结束 409；跨商户/误归属 404；不改变状态，开始/结束维修仍在微信小程序。
- **列表/分页/排序/时间**：PC 列表端点 `GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services` 固定 `created_at DESC`、`page_size` 白名单 `25/50` 默认 25、`start/end` 过滤 `created_at`（移动兼容端点保留既有形状与 `updated_at` 窗口）；筛选/时间/按钮组变更回第 1 页。
- **移动端 `/my-repairs`**：只消费 `repair_access`；商户员工默认服务单 `scope=all`；网点级仅工单且不请求服务单接口；纯维修师默认服务单 `scope=mine` + 工单 `scope=mine`/`scope=unassigned`；组合两者皆有；403 显式中文错误+重试。

## 验收
- `go test -run TestRepair3656_ ./handlers/ ./database/ -v`（Rev3 角色上下文/scope/认领/迁移工件/守卫）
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
