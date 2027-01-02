# WeChat Pay 集成架构设计

> 版本: v1 (2026-07-13)
> 状态: 设计稿，待评审

---

## 一、手动配置清单（微信开发平台）

### 1.1 商户平台 `pay.weixin.qq.com`

| # | 配置项 | 平台路径 | 用途 |
|---|--------|---------|------|
| 1 | **商户号 mchID** | 账户中心 → 商户信息 → 微信支付商户号 | 商户身份标识 |
| 2 | **APIv3 密钥** | 账户中心 → API 安全 → APIv3 密钥 → 设置 | 回调签名验证 |
| 3 | **商户证书** | 账户中心 → API 安全 → API 证书 → 下载证书 | API 请求签名 |
| 4 | **证书序列号** | 证书下载页显示（或用 `openssl x509 -in apiclient_cert.pem -noout -serial`） | Authorization 头 |
| 5 | **支付回调域名（域名白名单）** | 产品中心 → JSAPI 支付 → 开发配置 → 支付回调域名 | 填入 `wx.cadenzayueqi.com`（仅域名，非完整 URL）。**
完整回调 URL 由代码在调用微信统一下单/退款 API 时通过 `notify_url` 参数动态传入，不需也无法在平台预配置。** |
| 7 | **产品授权：JSAPI 支付** | 产品中心 → JSAPI 支付 → 申请开通 | 小程序内支付 |
| 8 | **产品授权：H5 支付** | 产品中心 → H5 支付 → 申请开通 | 微信外浏览器支付 |
| 9 | **产品授权：Native 支付** | 产品中心 → Native 支付 → 申请开通 | PC 端扫码支付 |

### 1.2 小程序后台 `mp.weixin.qq.com`

| # | 配置项 | 平台路径 | 说明 |
|---|--------|---------|------|
| 1 | **开通微信支付** | 功能 → 微信支付 → 开通 | 基础功能开关 |
| 2 | **关联商户号** | 功能 → 微信支付 → 关联商户号 | 输入 mchID 绑定 |
| 3 | **配置 request 合法域名** | 开发 → 开发设置 → 服务器域名 → request 合法域名 | 添加 `https://wx.cadenzayueqi.com`（已有） |

### 1.3 开放平台 `open.weixin.qq.com`（如涉及 H5 支付）

| # | 配置项 | 平台路径 | 说明 |
|---|--------|---------|------|
| 1 | **AppID 与商户号关联** | 管理中心 → 网站应用 → 开发 → 微信支付 → 关联商户号 | H5 支付需要开放平台 AppID 而非小程序 AppID |

### 1.4 产品授权（视业务需要）

| # | 产品 | 用途 | 是否需要额外申请 |
|---|------|------|:---:|
| 1 | JSAPI 支付 | 小程序内：租赁支付、维修工单支付、买点 | ✅ |
| 2 | H5 支付 | 移动端 H5：租赁支付 | ✅ |
| 3 | Native 支付 | PC 端扫码 | ✅ |
| 4 | **委托代扣** | 逾期自动扣款 | ✅ 需额外签约（人工审核） |
| 5 | **退款** | 押金退款、结算退款 | ✅ |

---

## 二、服务器端配置

新增 `.env` 变量（回调 URL 由 tuneloop 代码固定，不在 .env 中）：

```bash
# WeChat Pay API v3
WECHAT_PAY_MCH_ID=            # 商户号
WECHAT_PAY_API_V3_KEY=        # APIv3 密钥 (32位)
WECHAT_PAY_CERT_SERIAL_NO=    # 证书序列号
WECHAT_PAY_PRIVATE_KEY_PATH=  # 商户私钥路径 (apiclient_key.pem)
# AppID 复用现有 WX_APPID，不新增变量
```

---

## 三、架构总图

### 3.1 小程序支付流程（JSAPI — 租赁/维修/买点）

```
[用户] → 点击"支付"按钮
    │
    ▼
[前端] → POST /api/pay/prepay { order_id, type(rent|repair|points), amount }
    │
    ▼
[后端] → 校验订单状态、金额
    │ → 生成商户订单号 (out_trade_no)
    │ → 调用 WeChat Pay API: POST /v3/pay/transactions/jsapi
    │ → 接收 prepay_id
    │ → 签名生成 package 串
    │ → 返回 { prepay_id, nonceStr, timeStamp, signType, paySign }
    │
    ▼
[前端] → wx.requestPayment({ timeStamp, nonceStr, package, signType, paySign })
    │
    ▼
[微信客户端] → 弹出支付确认 → 用户确认 → 扣款成功
    │
    ▼
[微信支付服务端] → POST 回调到 https://wx.cadenzayueqi.com/api/wechatpay/notify
    │
    ▼
[后端] → 验签 → 更新订单状态 paid → 更新余额 → 记录 transaction_id
```

### 3.2 PC 扫码支付流程（Native）

```
[PC 前端] → 展示支付二维码（调用后端获取 code_url）
    │
[用户] → 用微信扫描二维码 → 支付
    │
[微信] → 回调同上
```

### 3.3 退款流程（押金退款 / 结算退款）

```
[后端] → POST /v3/refund/domestic/refunds
    │     { out_trade_no, out_refund_no, amount, reason }
    │
[微信] → 异步处理退款
    │
[微信] → POST 回调到 /api/wechatpay/refund-notify
    │
[后端] → 验签 → 更新退款状态
```

### 3.3.1 退款调用点全景（#1729 沉淀）

**微信"先结算后发货"机制**：用户支付金额不直接转商户，**发货后才结算**。因此：

| 场景 | 是否调退款接口 | 说明 |
|------|:---:|------|
| 未发货取消订单 | ❌ 不调 | 资金自动原路退回（微信机制），`order.go` CancelOrderByCustomer/StaffCancelOrder 仍会调（无碍，但微信侧直接退回） |
| 发货后退押金 / 提前归还退租金 | ✅ 必须主动调 | 资金已结算给商户 → `POST /v3/refund/domestic/refunds` |

**主动退款调用点**（发货后路径）：

| 调用点 | 文件 | 说明 |
|--------|------|------|
| `executeRefund`（订单 completed 自动结算退款） | backend/handlers/user_settlement.go | #1530 引入，幂等：settlement 存在且非 failed 即短路 |
| 押金退款调度器 `closeOrder` | backend/services/deposit_refund_scheduler.go | 每 5 分钟扫描 deposit_refunding 超时订单 |
| 顾客/员工取消订单 | backend/handlers/order.go:996/1144 | 未发货场景，微信自动退回为主 |

### 3.3.2 退款红线（#1729 教训）

1. **严禁 `Refund(nil, ...)`**：`client.Refund` 第一个参数必须传 `context.Background()`（或 `c.Request.Context()`）。传 nil → `net/http: nil Context` 必现失败。曾致发货后退款全军覆没（user_settlement.go:343、deposit_refund_scheduler.go:105 两处）。
2. **金额防护**：调接口前必须校验 `paymentRecord.Amount > 0`（历史/测试数据存在 amount=0 的 paid 记录 → 微信 400 PARAM_ERROR "原订单金额低于最小值 1"）；`Amount <= 0` 时标记 refundRecord=refunded 跳过，不调微信。
3. **失败可重试**：executeRefund 的 existing 短路必须排除 `RefundStatus == "failed"`（failed 时复用结算数据仅重试现金退款，不重复退 gift points）。
4. **幂等性**：`out_refund_no` 唯一（前缀 sttl_/can_/refund_ + 订单短码 + 时间戳），微信侧重复调用同 out_refund_no 返回原退款结果。

### 3.4 逾期自动扣款流程（委托代扣 — 远期）

```
[用户] → 首次使用前，需完成代扣签约
    │     wx.navigateToMiniProgram({ appId: 'wxbd687630cd02ce1d', path: 'pages/index/index' })
    │
[微信] → 签约回调 → 后端存储 contract_id
    │
[定时任务] → 扫描逾期订单
    │ → POST /v3/papay/transactions/apply-contract (委托代扣)
    │
[微信] → 扣款结果通知
```

---

## 四、代码模块规划

### 4.1 新增文件

```
backend/services/wechatpay/
├── client.go           — WeChat Pay HTTP Client（签名、请求、验签）
├── config.go           — 从 .env 加载配置
├── orders.go           — 统一下单（JSAPI / H5 / Native）
├── refunds.go          — 退款
└── notify.go           — 回调验签 + 解密

backend/handlers/
├── wechatpay_prepay.go      — POST /api/pay/prepay（前端获取支付参数）
└── wechatpay_callback.go    — POST /api/wechatpay/notify（支付回调）
                              — POST /api/wechatpay/refund-notify（退款回调）
```

### 4.2 新增数据库表

```sql
CREATE TABLE order_payment_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id UUID NOT NULL,             -- 多租户隔离
    org_id UUID,                         -- 网点隔离
    user_id UUID NOT NULL,               -- 支付用户
    order_id UUID,                       -- 关联的 order / repair_request / damage_report id
    order_type VARCHAR(20) NOT NULL,     -- 'rent' | 'repair' | 'points' | 'damage'
    out_trade_no VARCHAR(32) UNIQUE,     -- 商户订单号
    transaction_id VARCHAR(64),          -- 微信支付订单号（回调后填入）
    amount DECIMAL(10,2) NOT NULL,       -- 支付金额（元，调用微信 API 时 ×100 转分）
    type VARCHAR(20) NOT NULL,           -- 'payment' | 'refund' | 'auto_debit'
    status VARCHAR(20) DEFAULT 'pending',-- 'pending' | 'paid' | 'refunding' | 'refunded' | 'failed' | 'closed'
    method VARCHAR(20),                  -- 'jsapi' | 'h5' | 'native' | 'mock'
    prepay_id VARCHAR(64),               -- JSAPI prepay_id
    code_url TEXT,                       -- Native 二维码 URL
    fail_reason TEXT,                    -- 失败原因（审计追溯）
    raw_response JSONB,                  -- 微信回调原始 JSON（纠纷追溯）
    created_at TIMESTAMP,
    updated_at TIMESTAMP
);

CREATE TABLE order_refund_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id UUID NOT NULL,
    payment_record_id UUID NOT NULL,     -- FK → order_payment_records.id
    out_refund_no VARCHAR(32) UNIQUE,    -- 商户退款单号
    refund_id VARCHAR(64),               -- 微信退款单号
    amount DECIMAL(10,2) NOT NULL,       -- 退款金额（元）
    reason VARCHAR(200),                 -- 退款原因
    status VARCHAR(20) DEFAULT 'pending',-- 'pending' | 'refunding' | 'refunded' | 'failed'
    fail_reason TEXT,
    raw_response JSONB,                  -- 退款回调原始 JSON
    created_at TIMESTAMP,
    updated_at TIMESTAMP
);
```

### 4.3 需要修改的现有端点

| 端点 | 当前 | 改为 |
|------|------|------|
| `POST /api/user/orders` (CreateOrder) | 直接标 `status=paid` | 标 `status=reserved`，返回 `prepay_id` 让前端调支付 |
| `POST /api/orders/:id/pay` (PayOrder) | 模拟状态变更 | 调用 `/api/pay/prepay` 获取支付参数 |
| `POST /api/repair-requests/:id/pay` | 模拟状态变更 | 同上 |
| `POST /api/user/points/purchase` | 直接加余额 | 先创建支付记录，回调后再加余额 |
| `POST /api/appeals/:id/agree` (AgreeDamage) | damage ≥ deposit 直接标 completed | damage ≥ deposit 时创建支付记录，进入支付流程 |
| `PUT /api/appeals/:id/resolve` (ResolveAppeal) | 调整金额后直接完成 | 调整后若金额 > 押金，通知用户支付差额 |
| `deposit_refund_scheduler.go` | 改 DB 状态 | 调用 `POST /v3/refund/domestic/refunds` |
| `user_settlement.go` | 记录 `refund_status=pending` | 发起真实退款 |

### 4.4 路由注册注意事项

- `POST /api/wechatpay/notify` 和 `POST /api/wechatpay/refund-notify` 必须注册在 **`public` 路由组**（无鉴权中间件），因为微信服务器无法携带我们的 JWT
- `POST /api/pay/prepay` 注册在 `userOptionalAuth` 路由组（CUSTOMER token 可访问）
- `GET /api/admin/payments` 注册在 `authRequired` 路由组 + `RequireCusPerm("payment:read")`

### 4.5 SDK 选择

使用官方 `github.com/wechatpay-apiv3/wechatpay-go` SDK，而非从零实现签名/验签。SDK 提供：
- 自动签名 + Authorization 头构造
- 平台证书自动下载与轮换
- 回调通知验签 + AES-256-GCM 解密
- 统一下单 / 查询 / 关单 / 退款 封装

### 4.6 与 #1330 的冲突

#1330 移除了 MyLeases 中的 `reserved`（未支付）筛选器和"立即支付"按钮。WeChat Pay 集成后订单创建时状态为 `reserved`（等支付回调才变 `paid`），该状态回来了。**Phase 1d 必须回退 #1330 中对 MyLeases 的改动**，恢复 `reserved` 筛选器和支付按钮。

---

## 五、8 个对接点的支付方式选择

| # | 对接点 | 支付场景 | 方式 | 备注 |
|---|--------|----------|------|------|
| 1 | 租赁费用 | 小程序内 / H5 / PC | JSAPI / H5 / Native | 三端均可触发 |
| 2 | 维修费用 | 小程序内 | JSAPI | 仅小程序 |
| 3 | 逾期扣款 | 后台自动 | 委托代扣 | 需用户签约（远期） |
| 4 | 会员入会费 | 小程序内 | JSAPI | 注册引导 |
| 5 | 押金退款 | 后台自动 | 退款 API | 原路退回 |
| 6 | 结算退款 | 后台自动 | 退款 API | 原路退回 |
| 7 | 维修工单增补差价 | 小程序内 | JSAPI | renegotiation quote |
| 8 | **定损赔偿** | 小程序内 | JSAPI | 押金不足覆盖时，用户支付差额；申诉调整后再次触发 |

### 5.8 定损赔偿支付流程（对接点 #8）

```
[员工] → 定损，输入赔偿额 damage_amount
    │
    ▼
[系统] → 通知用户（照片、评论、金额）
    │
    ▼
[用户] → 查看定损详情
    ├── 点击「同意」
    │   ├── damage_amount ≤ deposit → 自动扣除押金，退还差额 → deposit_refunding
    │   └── damage_amount > deposit → 进入支付确认页
    │       ├── 展示：定损金额、押金抵扣、应补差额
    │       ├── 允许输入赠点抵扣（与租赁结算页一致）
    │       ├── 现金差额 = damage_amount - deposit - gift_points_used
    │       └── 调用 WeChat Pay JSAPI 支付现金差额
    │           ├── 支付成功 → order.status = completed, 押金全额扣除
    │           └── 支付失败/超时 → 可重试，超时未完成转申诉
    │
    └── 点击「申诉」→ 输入理由 → 等待处理
        │
        ▼
    [网点/商户管理员] → 审核申诉
        ├── 「无损坏」→ 取消赔款，退还全部押金
        ├── 调整赔偿金额 → new_damage_amount
        │   ├── new_damage_amount ≤ deposit → 自动扣除，退还差额
        │   └── new_damage_amount > deposit → 通知用户支付新差额
        │       └── 用户收到最终定损通知 + 支付按钮 → 同上支付流程
        └── 确定维修 → 乐器进入维修状态
```

**关键设计点**：
- 支付确认页复用租赁结算页组件（费用明细 + 赠点输入 + 现金差额）
- `order_payment_records.order_type = 'damage'`，`order_id` 指向 DamageReport.ID
- 申诉调整后可能产生第二次支付（原始定损支付已发生的不可逆，新的按差额补/退）

---

## 六、.env 配置设计（含测试模式兼容）

### 6.1 环境变量清单

```bash
# ─── WeChat Pay API v3 ───
WECHAT_PAY_MCH_ID=                # 商户号（必填，无 mock 回退）
WECHAT_PAY_API_V3_KEY=            # APIv3 密钥，32 位随机字符串
WECHAT_PAY_CERT_SERIAL_NO=        # 商户证书序列号
WECHAT_PAY_PRIVATE_KEY_PATH=      # 商户私钥文件路径（apiclient_key.pem）
# AppID 复用现有 WX_APPID，不新增变量
```

> **回调 URL 不是微信平台配置项**：完整 URL（如 `https://wx.cadenzayueqi.com/api/wechatpay/notify`）由 tuneloop 代码在调用微信统一下单和退款 API 时通过 `notify_url` 参数动态传递。微信商户平台只需要配置 **域名白名单**（仅 `wx.cadenzayueqi.com`，不加路径），见 §一。

### 6.2 测试模式（已移除，#1719）

模拟支付已移除：`WECHAT_PAY_MOCK_MODE` 不再被读取，运行时一律真实微信支付。测试环境的支付验证方式：

- 真实小额支付（微信 JSAPI 拉起付款，回调完成订单）
- 支付页优惠码（所有支付类型通用）：`OREZ` 全免（走 waive 记账，不调微信）、`ENO` 折至 1%（走真实 JSAPI）——金额由后端 coupons 表服务端重算
- **优惠快照落库（#1744）**：prepay 应用优惠码后回写订单 `orders.coupon_code`（码）与 `orders.coupon_discount`（分，优惠前金额 − 折后实付；waive = 原价全额），无码订单保持 NULL/0——对账/审计可还原实付构成（af3f8cf2 类订单：ENO → coupon_code='ENO'、discount=3564 分）

---

## 七、支付核查体系

### 7.1 数据溯源链路

```
订单创建时:
  pricing_breakdown (JSONB)  → 每段阶梯、折扣、押金计算依据
  points_policy_snapshot      → 当时生效的点数上限政策

支付发生时:
  order_payment_records       → out_trade_no → transaction_id → amount → status

退款发生时:
  order_payment_records       → refund_id → refund_amount → refund_status

核对公式:
  total_amount (pricing_breakdown) = Σ order_payment_records.amount (type='payment')
                                  - Σ order_payment_records.amount (type='refund')
```

### 7.2 支付明细页面设计

**路由**: `/admin/payments`（PC 端）

**筛选条件**:
| 筛选项 | 类型 | 可选值 |
|--------|------|------|
| 时间范围 | date range | 开始日期 ~ 结束日期 |
| 支付类别 | multi-select | 租赁支付 / 维修工单支付 / 退款 / 逾期扣款 |
| 支付方式 | select | 全部 / JSAPI / H5 / Native / 模拟（测试） |
| 支付状态 | select | 全部 / 待支付 / 已支付 / 退款中 / 已退款 / 失败 |
| 商户订单号 | text input | out_trade_no 精确搜索 |
| 微信交易号 | text input | transaction_id 精确搜索 |

**列表字段**:
| 列 | 来源 | 说明 |
|----|------|------|
| 时间 | `created_at` | 支付发起时间 |
| 商户订单号 | `out_trade_no` | 可点击跳转订单详情 |
| 微信交易号 | `transaction_id` | 回调后填入 |
| 类别 | `order_type` | 租赁 / 维修 / 点数 |
| 金额 | `amount` | ¥ |
| 方式 | `method` | JSAPI / Native / mock |
| 状态 | `status` | 颜色标签 |
| 操作 | — | 查单（调用微信查询接口） / 查看关联订单 |

### 7.3 对账能力

- 后端提供 `GET /api/admin/payments/export` 导出 CSV
- 字段：时间、商户单号、微信单号、类别、金额、方式、状态、关联订单 ID
- 支持按日期 + 类别筛选导出
- 与微信商户平台对账单交叉比对

---

## 八、支付失败处置

### 8.1 前端侧

```
wx.requestPayment 失败回调:
  → Taro.showModal({ title: '支付失败', content: errMsg })
  → 订单状态保持在 reserved，不跳转支付成功页
  → 用户可选择重试或取消

支付超时处理:
  → 30 秒无响应 → 提示"支付处理中，请稍后在订单详情中查看"
  → 提供"查询支付状态"按钮 → 调用 POST /api/pay/query
```

### 8.2 后端侧 — 防漏收

```
创建订单时:
  status = 'reserved'（不是 'paid'）

支付回调验签规则:
  1. 验签失败 → 拒绝更新，记录日志，状态保持 reserved
  2. 金额不匹配 → 拒绝更新，记录异常日志，触发告警
  3. 订单已支付（重复回调）→ 幂等处理，不重复入账
  4. 订单已取消 → 记录异常，发起自动退款

回调超时处理（定时任务，每分钟）:
  扫描 status=reserved 且 created_at > 30 分钟前的订单
  → 调用 POST /v3/pay/transactions/out-trade-no/{out_trade_no} 查询微信侧状态
  → 已支付 → 补更新状态
  → 未支付 → 标记 closed（超时关闭）
```

### 8.3 逾期扣款失败处置

```
扣款失败（委托代扣返回失败 / 赠点余额不足）:
  1. 创建 OverdueCharge 记录 status='failed'
  2. 通知商户管理员（merchant_admin）：
     - 站内通知 + 邮件："订单 #{id} 逾期扣款失败，金额 ¥{amount}"
  3. 通知网点管理员（site_admin）：同上
  4. 在 OverdueAlerts 页面中标红显示
  5. 用户侧：
     - 小程序消息模板推送："您的租约已逾期，请尽快处理"
     - 订单详情页显示逾期金额 + "立即还款"按钮
```

---

## 九、分阶段实施建议

### Phase 1 — 核心支付（1-2 周）
- [ ] 搭建 `wechatpay` 服务模块（client + 签名 + 统一下单 + 回调验签）
- [ ] 完成 1. 租赁费用支付（JSAPI 小程序内 + Native PC 扫码）
- [ ] 支付回调 → 更新订单状态
- [ ] `order_payment_records` 建表

### Phase 2 — 维修 + 入会费（1 周）
- [ ] 2. 维修费用支付
- [ ] 3. 会员入会费支付（注册后引导）
- [ ] `POST /api/pay/prepay` 支持 `order_type=membership`

### Phase 3 — 退款（1 周）
- [ ] 5. 押金退款
- [ ] 6. 结算退款
- [ ] 退款回调处理

### Phase 4 — 核查与告警（1 周）
- [ ] 4a. 支付明细页面（PC 端 `/admin/payments`）
- [ ] 4b. 支付失败前端处理
- [ ] 4c. 逾期扣款失败告警

### Phase 5 — 逾期代扣（远期，需额外商务申请）
- [ ] 5a. 委托代扣签约流程
- [ ] 定时任务集成自动扣款
- [ ] 余额不足通知 + 手动补缴入口

### Phase 6 — 小程序购物订单接入（1 周）
> 详见 Issue [#1404](https://github.com/HiJohns/tuneloop/issues/1404)

微信官方提供「小程序购物订单」功能，用户可在「我-小店与卡包-小程序购物订单」查看购物订单。

**步骤**:
1. **人工**：签署订单中心授权协议（微信公众平台）
2. **后端**：调用 `POST /wxa/sec/order/update_order_detail_path`，注册跳转路径
3. **后端**：CLI flag `--set-order-detail-path`，PATH=`pages-weapp/order-detail/index?out_trade_no=${商品订单号}`
4. **后端**：新增 `GET /api/orders/by-trade-no/:out_trade_no` 反查接口
5. **前端**：WeApp `OrderDetail.jsx` 支持 `out_trade_no` 参数
6. **所有**：支付 `description` 改为中文（已随此文档完成）

**验证**：
```bash
# 设置跳转路径
./service/tuneloop --set-order-detail-path "pages-weapp/order-detail/index?out_trade_no=${商品订单号}"

# 验证
curl -X POST -H "Content-Type: application/json" -d '{}' "https://api.weixin.qq.com/wxa/sec/order/get_order_detail_path?access_token=$(your_token)"
```

### Phase 6 补充：无物流订单必须上报虚拟商品发货（#1730）

**机制**：微信「用户交易后，默认资金进入冻结状态」，需完成发货信息录入（upload_shipping_info）后方可结算。租赁（实物）走发货+确认收货；**会员费/续费/定损赔付等无实物交付订单必须用 `logistics_type=3`（虚拟商品）上报发货**，否则资金永久冻结无法收款（QA 实测会员费收款失败）。

**规则**：
- 虚拟商品（logistics_type=3）：无 tracking_no/express_company，**不调用 notify_confirm_receive**
- 线上服务类若不发货，微信 2 天自动结算（不可依赖，必须主动上报）
- 上报位置：支付回调 `applySideEffects`（wechatpay_callback.go:192）各 case 成功后
- repair（维修）需业务确认归类（维修费支付无商家发货动作，倾向虚拟商品）

### Phase 6 补充：发货信息上报红线（2026-08-20 预生产日志沉淀）

微信订单系统的**发货上报**（`POST /wxa/sec/order/upload_shipping_info`，backend/services/wechat_shipping.go）与**确认收货**（`notify_confirm_receive`）在发货/收货时自动调用：

1. **`order_key.order_number_type=1`（商户侧单号形式）必须带 `mchid` 字段**——代码 `shippingOrderKey` 虽有 `Mchid` 字段但 **UploadShippingInfo 从未赋值**（omitempty 导致省略）→ 微信报 `268485196: 商户侧单号形式下 mchid 字段必须设置`。生产 7 天零触发（无发货操作），**首次生产发货必中招**，需在 `UploadShippingInfo` 填充商户号。
2. `notify_confirm_receive` 同链路（`10060014 参数错误` 同上根因）。
3. 上报失败按设计不阻塞业务（非致命），但资金解冻/结算会受影响，日志需监控 `[WechatShipping]` 前缀。**失败自动阶梯重试（立即 + 15s/1min/5min，最多 4 次，见 `UploadShippingInfoWithRetry`）**——支付回调后立即上报可能命中微信侧支付单索引同步延迟（`10060001 支付单不存在`），该延迟通常秒级即消失，15s 首重试即可解冻资金（首版 1min 间隔过保守，2026-09-04 调优）。

### Phase 6 补充：实物发货同步 openid 权威来源 + notify 请求体（#1731）

**问题**：用户反馈"发货后微信后台订单管理仍需手动点发货"——`upload_shipping_info` / `notify_confirm_receive` 实际失败（预生产日志 `10060031 支付单不属于 openid 指定的用户` / `10060014 参数错误`）。

**根因与修复**：
1. **openid 来源不可靠**：发货上报原用 `openidOfUser` 读本地 `users.wx_openid` 缓存（生产仅 5/35 用户有值）→ 微信报 `10060031`。**权威来源改为支付回调的 `payer.openid`**：
   - 回调解析（`wechatpay/real.go` `transactionResult.Payer.OpenID` → `CallbackResult.OpenID`）
   - 回调处理时持久化到 `order_payment_records.openid`（迁移 `20260821001_add_payment_openid`）
   - `reportWechatShipping` / `reportVirtualGoodsShipping` 优先用 `record.OpenID`，`users.wx_openid` 仅兜底
2. **notify_confirm_receive 请求体结构错误**：原发 `{merchant_trade_no, received_time}` 顶层字段 → 微信报 `10060014`。微信要求 `order_key` 对象（`order_number_type` + `mchid` + `out_trade_no`）+ `received_time`，已修复。
3. **成功日志**：`[WechatShipping] upload_shipping_info ok label=... out_trade_no=... transaction_id=...`（#1777 统一日志，实物/虚拟共用）。

**排查关键字**：`journalctl -u tuneloop | grep WechatShipping`——成功：`upload_shipping_info ok`；失败：`upload attempt` / `notify_confirm_receive failed` / `gave up`。

---

## 八、2026-07-17 生产上线调试日志

### 8.1 平台证书下载失败

**问题**: `--download-platform-cert` 返回 `RESOURCE_NOT_EXISTS`

**原因**: 微信支付公钥模式下，`/v3/certificates` 端点不返回证书。商户需要在 `pay.weixin.qq.com` → API安全 → 申请微信支付公钥，上传商户自己的公钥。响应验签使用微信平台公钥（需从商户后台单独下载）。

**解决**: 
1. 从微信商户后台下载平台公钥 PEM 文件
2. 保存到 `WECHAT_PAY_PLATFORM_CERT_PATH` 指向的路径（默认 `/tmp/wechatpay_platform_cert.pem`）
3. 修改 `getPlatformCert()` 同时支持 X509 CERTIFICATE 和 PUBLIC KEY 两种 PEM 格式

### 8.2 平台证书 PEM 格式解析失败

**错误**: `x509: malformed serial number`

**原因**: 从微信下载的平台公钥是 `-----BEGIN PUBLIC KEY-----` 格式（PKIX），非 `-----BEGIN CERTIFICATE-----` 格式。`x509.ParseCertificate()` 无法解析原始公钥。

**解决**: 修改 `backend/services/wechatpay/signer.go:getPlatformCert()`，检查 PEM block type：
- `PUBLIC KEY` → `x509.ParsePKIXPublicKey()` 解析，包装为 `x509.Certificate{PublicKey: ...}`
- `CERTIFICATE` → 沿用 `x509.ParseCertificate()`

### 8.3 响应签名验证失败

**错误**: `crypto/rsa: verification error`

**原因**: 初次将商户自己的公钥（从 `apiclient_cert.pem` 提取）作为平台公钥使用。商户公钥用于 API 请求签名，微信平台公钥用于响应签名验证，两者不同。

**解决**: 将商户后台下载的微信平台公钥部署为 `WECHAT_PAY_PLATFORM_CERT_PATH`。

### 8.4 支付方式始终为 Native（非 JSAPI）

**现象**: `order_payment_records.method = 'native'`, `prepay_id` 为空

**原因**: 微信小程序支付需要 `open_id` 参数。前端 `POST /api/pay/prepay` 未传 `open_id`，后端走 Native 扫码支付路径。

**解决**:
1. **后端**: 新增 `POST /api/wechat/openid` 端点，调用 `https://api.weixin.qq.com/sns/jscode2session` 用 `wx.login()` 的 code 换取 openid。注册在 `backend/main.go:211`
2. **前端**: `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的 `handlePay` 函数中，先调用 `Taro.login()` 获取 code，再调 `/api/wechat/openid` 换 openid，传入 prepay 请求的 `open_id` 字段

### 8.5 requestPayment 报 access denied

**错误**: `requestPayment:fail access denied, appId=wxcb44a1be70e356ed`

**排查过程**:
1. 检查 prepay 返回参数：`prepay_id`, `time_stamp`, `nonce_str`, `package`, `sign_type`, `pay_sign` 全部有值 ✅
2. 检查小程序与商户关联：`mp.weixin.qq.com` → 微信支付 → 已关联 ✅
3. 检查 JSAPI 支付产品：`pay.weixin.qq.com` → 产品中心 → 已开通 ✅
4. 检查 AppID 账号管理：`pay.weixin.qq.com` → JSAPI支付 → AppID账号管理 → `wxcb44a1be70e356ed` 状态为"已关联"，账号类型为"小程序" ✅
5. 检查签名算法：RSA-SHA256，签名原文格式 `appId\ntimeStamp\nnonceStr\npackage\n` ✅
6. 检查 appId 一致性：`project.config.json` 和 `.env` 中的 `WX_APPID` 均为 `wxcb44a1be70e356ed` ✅

**状态**: 截至 2026-07-17，商户侧全部配置已确认正确，`requestPayment` 仍报 access denied。可能原因：
- 微信支付商户账户有待完成的验证或签约流程
- 公钥模式下的兼容性问题

### 8.6 关键代码位置

| 功能 | 文件 | 行号 |
|------|------|------|
| OpenID 交换端点 | `backend/handlers/wechat_bind.go` | `GetOpenID()` |
| OpenID 路由注册 | `backend/main.go` | 211 |
| JSAPI 签名生成 | `backend/services/wechatpay/real.go` | 64-81 |
| 平台证书解析 | `backend/services/wechatpay/signer.go` | 29-54 |
| 公钥提取 + 部署 | `docs/archive/reports/wechat-20260717.md` | 步骤 1 |
| 前置 prepay open_id | `frontend-mobile/src/pages-weapp/payment/Payment.jsx` | `handlePay()` |

## 信用评测导入流程（#2352 Rev.2）

```
确认订单页（无档位选择/无信用 UI/无担保人采集；仅租金 + 全额押金）
  → 提交订单
独立信用评测页（H5 /credit-assessment?order_id=… ；weapp pages-weapp/credit-assessment/index）
  · 评测标的 = 乐器原价（固定，不随档位/押金变化）
  · 该页 URL 作为微信支付分申请提交的页面地址（S0 #2328 使用）
  → 评测完成
支付页（用户自选全额 / 差额；差额需 2 位担保人）
  → 三场景小票
```

| 场景 | 条件 | 实付押金 | 小票押金项 | 担保人 |
|---|---|---|---|---|
| 全额支付 | 乐器全额押金 > 0，选全额 | 全额押金 | 有 | 0 |
| 零押金 | 乐器全额押金 = 0 | 0 | 无 | 0 |
| 差额支付 | 乐器全额押金 > 0，选差额且提供 2 位担保人 | `deposit_reduced` | 有 | 2 位 |

评测页 URL（用于支付分申请）：`/credit-assessment`（H5）、`pages-weapp/credit-assessment/index`（小程序）。

## 微信支付分押金接入（#2327 S1–S4）

- **Provider seam**：`services/wechatpay.NewPayscoreProvider` 默认 mock（`PAYSCORE_ENABLED=false`，零网络请求）；置 true 且配置私钥后走真实微信支付分客户端。业务代码只依赖 `PayScoreProvider` 接口，便于灰度与回滚。
- **配置**：`PAYSCORE_ENABLED`（默认 false）、`PAYSCORE_SERVICE_ID`（S0 商务开通后配置）、`PAYSCORE_RISK_MAX_CENTS`（风险上限，须 >= 单笔减免额度）；与 `WECHAT_PAY_*` 支付配置分离。
- **服务单**：下单后创建/复用 `credit_service_order_no`（幂等）；`pending` 复用同一单，`approved` 直接返回。
- **回调验签**：支付分回调复用微信支付 APIv3 验签与解密链路；回调只推进服务端状态机，客户端上报不采信。
- **H5 拉起**：需 `jweixin` + 公众号 JSAPI（APIv2 密钥）在微信内浏览器打开 `openBusinessView`；微信外浏览器降级普通支付（待 v2/D6）。
- **S3b 结算/退款差异**：`reduced`/`zero` 订单结算时只有实际收取的现金押金可退；支付分减免部分只做服务单 complete/cancel，**绝不返现**（`ResolveSettlementAction`）。
- **上线开关**：S0 商务资质（service_id）就绪后置 `PAYSCORE_ENABLED=true` 并重启；未就绪保持 mock，不影响普通支付。

## 分账个人接收方扫码授权（#3817）

- **链路**：PC 商户详情「分账配置」选择「个人微信（扫码授权）」→ 后端创建授权会话并调用 `getwxacodeunlimit`（`wxacode.getunlimit` 小程序码，scene=`psr_<token>`，page=`pages-weapp/settlement-receiver-auth/index`，`check_path=false`）→ 个人微信扫码打开小程序页 → `wx.login` 取得 code → 小程序提交 `{wx_code, receiver_name}` 到 `POST /api/public/settlement-receiver-auth/:token/confirm` → 服务端通过 IAM `wx-accounts` 接口兑换 openid（不信任任何前端回传 openid）→ 保存 `receiver_name` / `receiver_account_masked` 并标记 `authorized` → PC 轮询到已授权后展示名称与脱敏标识并保存分账配置。
- **安全边界**：`WX_APPID`/`WX_APPSECRET`、IAM 凭据与原始 openid 只存在服务端；PC 与小程序前端不接触 appsecret/私钥/原始 openid，仅展示脱敏标识；公开 confirm/cancel 端点仅以高熵 token 为凭证（无 JWT），confirm 同 openid 幂等、不同 openid 409、过期/取消 400，cancel 重复幂等。
- **配置保存**：`PUT /api/admin/merchant/:id/settlement` 的个人类型必须携带有效 `receiver_auth_id` 或对既有 personal 配置携带 `keep_existing_receiver=true`；手工 `receiver_account` 一律 `400/40002` 拒绝；`GET/PUT` 响应不返回原始 openid。

## 合单支付（#3880）

- **适用场景**：批量支付汇总页「一键合并支付（#3880）」，普通商户 APIv3 合单支付一次拉起 2–10 单子单、只输一次密码；H5 浏览器走合单 Native（`/v3/combine-transactions/native`，`code_url` 二维码），weapp 走合单 JSAPI（`/v3/combine-transactions/jsapi`，`prepay_id` + `Taro.requestPayment`）。
- **协议字段**：请求 `combine_appid` / `combine_out_trade_no` / `combine_mchid` / `scene_info.payer_client_ip` / `sub_orders[].{mchid,attach,out_trade_no,description,amount.{total_amount,currency}}` / `combine_payer_info.openid`（JSAPI）/ `notify_url`；查询 `/v3/combine-transactions/out-trade-no/{combine_out_trade_no}`；关单 `/v3/combine-transactions/out-trade-no/{combine_out_trade_no}/close`（传 `combine_appid` + 全部子单 `mchid/out_trade_no`，整单关闭）。
- **金额与记录**：`POST /api/pay/prepay` additive `order_ids`（2–10 单 rent-only），服务端逐单重算应付，**金额=待支付合计**；每个子单一条 `order_payment_records`（新增可空列 `combine_out_trade_no`），单笔/合单均以订单当前应付为回调校验权威；**逐单入口保留**。
- **合单回调与查询**：成功回调含 `combine_out_trade_no`、`combine_payer_info.openid`、`sub_orders[]`（`out_trade_no`/`transaction_id`/`trade_state`/`amount.total_amount`）；逐子单校验记账、重放幂等、过期金额拒绝；**禁止对合单号调单笔查单/关单**，查询只走合单查询、调度器超时走合单关单并关闭同组 pending 记录/取消 reserved 订单。
- **部署前置与失败显式提示**：商户号需开通合单支付权限（部署/运营侧）；未开通或微信报错时预付显式返回错误（40002/50000），页面显示失败显式提示，逐单支付入口仍可用。阻塞态（混合评测/超过 10 单/加载失败）不显示一键按钮并提示原因。
