---
id: RS-00
domain: repair-service
flow: 维修服务改版总纲（#1942）
source: 用户需求 2026-09-17（维修是单项服务，类似一件商品；可选维修师；可咨询）
related: "#1943（咨询，holdon）｜docs/cases/repair.md（v3 维修工单，并存）"
---

# RS-00 维修服务总纲

## 权威术语（#2054，全仓唯一来源）

| 概念 | 底层 | **统一术语** | 停用叫法 |
|------|------|-------------|---------|
| 顾客选维修师创建的单 | `repair_requests.type='service'` + `technician_id` | **维修服务单** | 维修工单 / 维修工单 / 我的维修 |
| 维修师承接的维修（定损驱动） | `instruments.repair_status`（`repair_pending`→`repair_in_progress`→`repair_completed`） | **乐器维修** | 维修工单 |
| v3 存量单（商户-网点维度，创建已废弃 #2055） | `repair_requests.type <> 'service'`（含 `''`/`warranty`） | 顾客侧只读=**历史维修工单**；员工处理界面=**维修工单**（列表过滤 #2098，service 单不得漏入） | 维修工单 |
| 承接人 | `technician_profiles` | **维修师** | 师傅（指代承接人时；IAM 角色标签 `repair_technician` 仍作「维修师傅」） |

### 两条独立链路（**无外键关联**，禁止混用统计/串联）

| 链路 | 创建方 | 载体 | 入口 |
|------|--------|------|------|
| 顾客「维修服务单」 | 顾客（选维修师） | `repair_requests.type='service'` + `technician_id` | `/tech-list` → `/tech-detail` → `/repair-service-create?technician_id=` |
| 员工/维修师「乐器维修」 | 系统（接收/归还**定损有损坏**自动置位，`assessment.go`/`warehouse.go`） | `instruments.repair_status` + `repair_worker_id` | 维修师 `/my-repairs`（`/repair/pending` → 接单）/ `/tech-repair-workbench` |


> **#2050 角色互斥**：维修服务（本流程）**仅顾客可见**；员工入口已收敛为乐器维修/维修工单（`docs/cases/repair.md`），双方不互链。判定见 `frontend-mobile/src/utils/role.js`。

> **#2051 下单路径（首屏=维修师列表）**：顾客维修入口 → **维修师列表**（`/tech-list`：照片/占位符 + 姓名 + 简介摘要 + 专长）→ 点维修师 → 维修师详情（`/tech-detail`）→「创建维修订单」→ `repair-service-create?technician_id=…` → 创建页**锁定该维修师**（只读卡）。**创建维修单不再作为首屏主入口**。顾客唯一创建入口 = 底部「维修」tab → `/tech-list`（NAV-01）；`MyRepairs` 顾客区原「选择维修师」过渡按钮已移除（#2107，与同一 tab 目的地重复）。
> **`repair-service-create` 参数规则**：有 `technician_id`（weapp router param / H5 query 双源）→ 渲染锁定卡（`维修师：{name || '未选定'}`）；**无** → 渲染**维修师选择器**（`/common/repair-technicians`），选中后视为锁定。提交时无维修师 → `请选择维修师` 并停留本页（**不再退回** 列表）。

> **#2049 维修师档案字段**：`technician_profiles` = 照片（媒体管线：原图 `technician_{id}.webp` + 缩略图 `technician_{id}_thumb.jpg`）+ 富文本简介 `bio`（HTML，移动端 `RichContent` 渲染）+ 专长/年限 `experience`。存量**不迁移**，支持 PC 编辑补录；无照片 → 人像占位符。

> **定位变化**：维修从「已出租乐器的维修工单流程」重构为「**可独立购买的服务商品**」——用户选择维修师、可咨询、不绑定租赁乐器。
> **并存策略**：既有 v3 维修工单（已租琴维修）流程保留，入口区分「维修工单」与「维修服务」；存量 pending 单继续走 v3。

## 与 v3 维修工单的差异

| 维度 | v3 维修工单（repair.md） | 维修服务（本文件） |
|------|---------------------|-------------------|
| 对象 | 已出租的乐器（租赁订单关联） | 任意乐器（无需租赁关系） |
| 商业形态 | 工单（定损/赔偿/结算） | 服务商品（报价→支付→履约） |
| 计费 | 定损金额 | **维修师报价（修理费+料钱+物流费）+ 加价** |
| 物流 | 网点/中转安排 | 用户自寄出（编码标记）+ 网点员工发回（**分段物流费**） |
| 评价 | 无 | 评分/留言/拍照，PC 后台可见 |

## RS-01 创建维修单（用户，weapp）——**入口经维修师详情**（2026-09-18 设计变更）

- **入口链路**：「维修」Tab → **维修师列表**（RS-02）→ 点击维修师 → **维修师详情页**（RS-02）→ 下方「**创建维修订单**」按钮 → **维修单创建页**
- **创建页要点**：**维修师锁定 = 刚才查看的维修师**（只读展示维修师头像/姓名）；**无需选择商户与网点**
- **登录门禁（#2112，2026-09-30）**：未登录进入创建页 → 弹窗「请先登录后再提交维修服务单」→ 确认后**直跳个人中心**（weapp `Taro.switchTab` 清空页面栈 / H5 `navigate('/profile')` 走 ProtectedRoute 引导）；**不再压栈 account-select**（原链路登录成功仍需逐层退出，体验繁琐）
- 表单：描述（必填）+ 照片（≤6）+ **视频（可选，≤1 段，试奏，#2060）**——**不填识别码**
- **送修方式说明与返程地址（#3727）**：试奏视频块之后、`提交维修服务单` 按钮之前展示 `乐器送修方式*`：第一段 `自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递` + 高亮 `到付` + `寄回。`；第二段 `预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由` + 高亮 `用户承担` + `。`；仅 `到付`/`用户承担` 用 `#C21838` 高亮。说明之后必须通过共享地址选择器选择 `返程地址`（内联未选 `返程地址 *` + `选择返程地址` + `用于维修完成后的寄回`；已选摘要 + `修改`；弹窗列表/新增/取消保留/确认回填，详见 `docs/spec/ui/ui.md` §3.25）；未选提交弹 `请选择返程地址` 并阻止创建；提交 `POST /api/user/repair-services` 带必填 `return_address` 快照（`formatAddressSnapshot` 生成，格式与租赁 `orders.delivery_address` 一致）。
- **视频（试奏）规则（#2060，2026-09-24 用例先行）**：
  - **可选**（描述+照片已必填；视频为增强信息）；最多 **1 段**，复用 `repair_requests.video_url`（varchar(500)，legacy 列，零迁移）
  - 用途：试奏/故障复现录屏，供维修师接单前判断故障（比照片直观）
  - 上传：`POST /api/upload`（现有视频分支：mp4/webm/mov，大小受 `video_max_size` 系统设置约束）→ 取返回 `file_key` 填入 `video`
  - 双端选片：weapp `Taro.chooseMedia({mediaType:['video']})`（可设 `maxDuration`）；H5 `<input type="file" accept="video/*">`；已传可预览/删除（替换）
  - 展示：维修单详情（用户 RS-12）与维修师工作台均可**播放**（weapp `<video>` 组件）；无视频时不渲染播放区
  - 存储：沿用统一媒体管线（当前 LocalStorage；如启用 `STORAGE_MODE=dual/oss` 则视频同样进 OSS，无需改用例）
- 提交后系统分配 **6 位唯一编码**（数字+大写字母，`repair_code` uniqueIndex，冲突重试），界面展示并提示「请将该编码写在物流单信息栏」
- **调用 / 获取**
  - `POST /api/user/repair-services {description, photos[], video?, technician_id, return_address}`（**创建即锁定维修师**；`return_address` 必填快照，trim 后空/缺失返回 `40002`「请选择返程地址」，>500 返回 `40002`「返程地址过长（≤500）」；历史老单快照为空）→ `{id, repair_code, status}`
  - 照片上传：`POST /api/upload`（现有）→ 取返回 url 填入 `photos`
  - 服务单归属 = **维修师直属商户**（`tenant_id` 回填；**不再有 site 维度**，见 RS-13）
- **兼容**：`POST …/select-technician` 保留（老数据/未锁定单补选），新流程创建时即锁定

## RS-02 维修师列表 / 维修师详情（用户浏览）＋ 报价（维修师，weapp 工作台）

### 维修师列表（维修 Tab 首屏，2026-09-18 变更）
- **样式参照乐器列表**；每项展示：**个人照片** + 姓名 + **详细介绍摘要**（如「钢琴维修 12 年 · 小提琴维修 8 年」）
- **右上角『我的维修』链接**（维修师视角）：
  - **无活跃维修会话 → 置灰（仍可点击）**；**有活跃会话 → 点亮并显示个数**
  - 点击进入「**我的维修**」= **现存维修页（维修师工作台，TechRepairWorkbench）**，查看自己的维修会话
  - **#2084 内联收敛**：工作台区块抽取为共享组件 `TechRepairSections`——① `MyRepairs`「维修服务」Tab 对师傅**直接内联渲染**（**#2148 状态网格看板：顶部 flex-wrap 六 chip 含计数——待报价 / 已报价·待付款(#2088) / 已寄出·待收货(#2116) / 维修中 / 待发回(#2091) / 已完成；#3679 初始分组：个人中心入口映射 待报价→`group=pending_quote`、维修中→`group=working`、已完成→`group=done`（H5/weapp 同参数）；显式 group 白名单（pending_quote / pending_payment / shipping / working / pending_return / done）优先，无/非法 group 保留首个非空组默认逻辑；用户点选后不再自动切换；下方仅渲染选中组列表** + 报价/加价/完成，省一跳）；② 独立页 `/tech-repair-workbench` 保留（本深链不回归）
  - **入口判定（#2082）**：`GET /site-members/me` 的 `roles` = 网点角色 ∪ **JWT `fn_roles`**（过滤顾客角色）；#1974 T1 后维修师傅**直属商户、可无 site_members 行**，不能仅凭网点角色判定 → 否则师傅工作台入口被隐藏（令狐七案例）
- 咨询能力 → #1943（holdon）

### 维修师详情页
- **样式参照乐器详情页**；展示：个人照片、完整介绍（专长与年限列表）、（评分展示待后续）
- **下方固定「创建维修订单」按钮** → 进入创建页（RS-01，维修师锁定）

### 维修师档案与归属（2026-09-18 设计变更，见 RS-13）
- **维修师不再挂靠网点**，**直属商户**（tenant 级）；`tenant_id` 即服务单归属
- 档案字段：`photo`（个人照片）、`bio`（详细介绍）、`experience`（专长与年限，结构化：`[{craft, years}]`）

### 报价（维修师，weapp 工作台 / 详情页）
- 维修师**报价**：`修理费` + `料钱` + `物流费预估`
- **联系信息（#3728）**：待报价卡片展开「填写报价」/报价页面对承接维修师同时展示 `返程地址`（列表行 `return_address`，空值 `未填写`）与 `顾客手机号`（列表行 `customer_phone`，trim 空显示 `未提供`），数据来源 `GET /api/repair-services?scope=mine`
- **入口（#2293）**：① 工作台「待报价」卡片展开「填写报价」；② 已指派技师从卡片进入 `/repair-service-detail?order_id=…` → 「维修师报价」面板。两入口共用组件 `RepairServiceQuoteForm` + 同一 API `POST /repair-services/:id/quote`
  - 直连模式（无中转）：1 段受管物流（**维修师→用户**）
  - 受控组合：3 段受管物流（中转→受控、受控→中转、中转→用户）；**用户→中转段用户自担**
- **调用 / 获取**
  - `GET /api/common/repair-technicians` → 维修师列表（**商户直属**，档案字段；去 site 维度）　**【RS-API-1 修订】**
    - **照片回退（#2076）**：`avatar`/`avatar_thumb` 优先 `technician_profiles.photo`；为**空时回退 `users.avatar_url`**（#2073 创建师徒照片落头像）；头像无缩略图变体 → `avatar_thumb` 用原图
    - **前端渲染（#1876 约定）**：列表/详情 `Image src` 必须经 `photoSrc()` 补全 origin（weapp 不支持相对路径，静默失败）
  - `GET /api/common/repair-technicians/:id` → 维修师详情　**【RS-API-8，新增】**
  - `GET /api/common/repair-technicians/active-session-count`（维修师本人）→ `{count}`（『我的维修』点亮/计数）　**【RS-API-9，新增】**
  - `GET /api/repair-services?scope=mine&status=pending_quote` → 待报价列表　**【RS-API-2】**
  - `POST /api/repair-services/:id/quote {quote_repair_cents, quote_logistics_cents}` → `{id, status, payable}`

## RS-03 用户接受报价并支付（用户，weapp）

- 接受报价 → **虚拟商品支付**（修理费 + 料钱 + 物流费预估；`order_type='repair'`，不绑乐器订单）
- 支付成功 → **会话建立（合约开始）**，状态 `paid`
- **调用 / 获取**
  - `POST /api/user/repair-services/:id/accept` → `{id, payable_cents}`（金额服务端重算）
  - `POST /api/pay/prepay {order_type:"repair", order_id:<维修单id>}`（现有；服务端按状态重算金额，客户端金额不可信）→ JSAPI 参数
  - 回调：虚拟商品路径（无物流上报收货确认）
- **支付跳转参数（#2110 / #3399）**：维修服务→标准支付页 URL 统一使用 `id=<维修单id>`（= 后端 `/pay/calculate` 的 `id` 字段）；weapp 支付页兼容层另接受历史别名 `order_id`（#2110 形态），**H5 不接受**（#3399：写 `order_id` 会以空 id 发请求 → 40002「支付数据不存在」）；`/pay/prepay`（repair 类）与 `/pay/calculate` 强制校验订单 id，缺省报 40002。

**支付走标准支付页（#2096）**：accept → 跳支付确认页（明细分项渲染 + 优惠码 waive/percent + 确认拉起），不再直拉微信支付；`/pay/calculate type=repair_service` 返回 items+total（服务端权威）。**不支付超时 → 订单保持待支付**（#2097，不自动取消，可稍后继续支付）
  - **结算折扣口径**：`Dispatch actual` 扣除已支付 records 的 `coupon_discount` 合计——否则优惠码在「多退少补」中被吞（白用）(#1853 逐笔折扣)
- **支付成功落地（#3405）**：H5 与 weapp 均回维修单详情 `/repair-service-detail?order_id=<维修单id>`（H5 路由见 `App-H5.jsx`；weapp 为 `Taro.redirectTo pages-weapp/repair-service-detail`），**不落通用 `/success`**（该页是租赁口径文案 + 仅「返回首页」，维修单状态推进不可见）
- **详情页再次显示刷新（#3697/#3721）**：顾客接受报价后进入支付页，从支付页返回维修服务详情页（weapp 返回栈 / H5 切回前台或 bfcache）必须重新拉取详情；再次显示为后台静默刷新，不显示整页加载态、不卸载页面表单、保留未提交输入（加价表单/报价表单/拒绝报价备注/评价草稿）；刷新期间禁用陈旧报价操作（「拒绝报价」等）；`quote_status=accepted` 且待支付时显示「去支付」，不再显示「拒绝报价」，避免点击旧按钮触发 409「没有可拒绝的待处理报价」；初次挂载仅拉取一次；直接拒绝待处理报价流程保持正常
- **拒绝报价（#2093）**：报价卡「拒绝报价」→ 理由选择（**太贵了 / 已找别人修了 / 问题已解决 / 其他**，备注可选 ≤200 字）
  - `POST /api/user/repair-services/:id/quote/decline {reason, note?}` → 终态 **`cancelled`**（此阶段无支付 → **无退款**；顾客可另建新单）
  - 理由枚举：`too_expensive` / `found_other` / `solved` / `other`；落 `quote_decline_reason` + `quote_decline_note`；时间线「拒绝报价」
  - 通知师傅「报价被拒绝」（含理由，`repair_svc_declined`，见 RS-14）

## RS-04 用户寄出（用户，weapp）

- 用户自行联系物流寄出（运费自担），**填写物流单号**（物流单信息栏须写 6 位编码）
- **调用 / 获取**
  - 详情页需展示**寄件地址**（所选网点名称/地址/联系人/电话）→ `GET /api/user/repair-services/:id` 需返回 `site` 对象　**【RS-API-3，新增】**
  - `POST /api/user/repair-services/:id/ship {tracking_company, tracking_number}` → 状态 `shipping`

### 角色 × 状态 × 物流面板（2026-10 实测补充）

- 支付成功后状态为 **`paid`**，界面标签「已支付·待寄出」；不是 `pending_ship`。
- **顾客**在 `paid` 时看到「**寄出乐器**」面板：收件地址（商户/网点）+ 收件人（维修师）+ 把 6 位维修编码写在物流单信息栏 + 物流公司/物流单号 + 「确认寄出」。这是 RS-04 顾客自寄，**不是员工面板**。
- **员工/维修师**的「**寄回物流（顾客收件信息）** + 实际物流费 + 确认发回并结算」只在 `done_repair` 且 `isStaffView` 时出现；顾客不显示。
- `shipping`：员工/维修师收货拍照（至少 1 张）→ `repairing`（维修师本人）或 `pending_repair`（商户员工代收）；`pending_repair` 后由维修师「开始维修」。
- 详情页所有动作必须绑定当前维修单 ID（挂载时冻结/使用已加载的 `detail.repair.id`）；不得在重渲染后重新读取可能为空的页面参数，也不得为空 ID 发请求。

## RS-05 分段物流（网点/中转员工，weapp + PC 后台）

- 每段发运时，经手员工**实填本段物流费**（报价预估为参考）
- 受控组合的段序：中转→受控（网点员工）→（维修师修理）→ 受控→中转（受控侧员工）→ 中转→用户（网点员工，**末段触发结算**）
- 每段费用落库：`repair_logistics_fees`（repair_id/leg/amount_cents/filled_by）
- **调用 / 获取（员工）**
  - `POST /api/repair-services/:id/legs {leg, logistics_fee_cents}`
  - 待发回清单：`GET /api/repair-services?scope=site&status=done_repair`　**【RS-API-2】**（现 `GET /api/repair-services/pending-dispatch` 保留兼容）
  - **兼容入口同口径**（#2513）：`pending-dispatch` 与 `scope=site&status=done_repair` 使用同一闸门与同一归属集合（`tenant_id IN 归属集合`，**无 site 过滤**）
  - 两者响应体相同：均为 `data.{list,total}`（`total = len(list)`，无分页游标）；差异仅在入参与上限——`pending-dispatch` 固定 `status=done_repair`、无 200 条上限，`scope=site` 支持 `status/start/end/sort`、`Limit(200)` 且回填 `user_name`。这些差异不影响可见性口径

## RS-06 加价（维修师报价修正，weapp 工作台）

> #3622 定稿：加价区分两类，发起时必须选择类型并填写说明，用户侧按类型决定拒绝后果。

- **必选加价（`adjust_type=mandatory`）**：不加价则原工单完全无法继续维修。
  - 维修师除新修理费**总价**与**加价说明**外，必须同步填写**已产生检测/前置工时费（`incurred_cents`）**（>0 且 ≤ 新总价）。
  - 用户拒绝 → 终止维修进入 `done_repair`（待发回），发回结算时扣除已产生检测/前置工时费（**不允全额退款**），并与回程实际物流费一并结清。
- **可选增项（`adjust_type=optional`）**：发现额外问题，不加价仍可按原定已付费范围继续完成基础维修。
  - 不填写 `incurred_cents`（须省略或 0）；须填写加价说明。
  - 用户拒绝 → 不执行增项，维修师**继续按原报价 `repairing` 维修**，完工后正常发回并按原报价结算。
- **加价金额拆分（#3662/#3681/#3719/#3720，与初始报价一致：新工时费 + 新物料费 + 新物流费，全量绝对值口径）**：请求字段 `{new_quote_cents, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents?, adjust_type, adjust_note, incurred_cents?}`。
  - `adjust_labor_cents`（**新工时费（全量，含原价）**，绝对新值，> 0）与 `adjust_material_cents`（**新物料费（全量，含原价，可空）**，绝对新值，≥ 0）成对必填；`new_quote_cents` 必须等于 `adjust_labor_cents + adjust_material_cents`（新修理费总价，不含物流费）。
  - `adjust_logistics_cents`（#3720，**新物流费（全量，含原预估）**，绝对新值，≥ 0，可空）：加价后新物流费（全量绝对值，含原报价物流预估）；缺省/未传时**沿用**原 `quote_logistics_cents`（历史加价记录无该列值同样回落 `quote_logistics_cents`，不回填）。有效加价后物流费 `effectiveLogistics = adjust_logistics_cents ?? quote_logistics_cents`（nil→0）；全量新总价 = `new_quote_cents + effectiveLogistics`；原报价全量合计 = `quote_repair_cents + quote_material_cents + quote_logistics_cents`。
  - **全量口径与基准（#3681/#3720）**：表单字段标签 `新工时费（全量，含原价）` / `新物料费（全量，含原价，可空）` / `新物流费（全量，含原预估）`，placeholder `全量，如 250` / `全量，如 30` / `全量，如 50`；表单顶部显示当前基准 `原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`；输入时实时显示 `新总价（全量）`（含物流费）与 `本次增加`（`+¥X` / `-¥X`）。
  - **下限校验（#3681/#3720）**：当前有效基准 = 原报价全量合计 `quote_repair_cents + quote_material_cents + quote_logistics_cents`；全量新总价不得低于原报价合计（等于允许），低于时前端红字 `新总价不能低于原报价合计（¥W）` 并禁用提交，后端返回 40002 `新总价不能低于原报价合计（¥W）`（金额含物流费）；允许内部结构调整（单项低于原报价/预估仅提示 `工时费低于原报价 ¥X` / `物料费低于原报价 ¥Y` / `物流费低于原报价 ¥Z`，不拦截）；`adjust_logistics_cents < 0` 返回 40002 `物流费不能为负`。旧 payload 未传 `adjust_logistics_cents` 时回落 `quote_logistics_cents`，等价于 `new_quote_cents >= quote_repair_cents`（拆分等价于 `>= quote_repair_cents + quote_material_cents`）。
  - **表单预填与数字输入（#3719/#3720）**：打开加价表单时预填当前原报价工时费/物料费（金额元，零值可空；如 200/30）与物流费（元，两位小数，如 50.00；零值 0.00），首屏显示 `新总价（全量）` 等于原报价全量合计（含物流费）且 `本次增加` 为 `+¥0.00`，不展示首屏红字；金额输入为数字输入并带 `min=0`/`step=0.01`（H5 `type=number`，weapp `type=digit`），用户修改后低于基准仍红字并禁用提交；预填不放松后端 40002 校验（后端仍拒绝低于原报价合计）。
  - **已接受后禁止再次加价（#3681）**：已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空；初始报价接受时 `adjusted_quote_cents` 为 NULL，不误封首轮）后禁止再次 adjust，后端返回 40900 `该维修单已接受过加价，不能再次发起加价`；前端两入口隐藏「发起加价」并显示 `已接受过加价，不能再次发起加价`。可选增项被拒（`quote_status=declined`）后可再次发起，基准仍为原报价。
  - 旧 payload（两拆分字段均省略）保持 #3622 旧语义兼容（`adjusted_quote_cents = new_quote_cents`，两个拆分列落 NULL；`adjust_logistics_cents` 未传时为 NULL 沿用 `quote_logistics_cents`，旧 payload 显式传入时落库非 NULL 并参与有效物流费计算）；历史记录（两列为 NULL）不回填、按旧口径计算与展示。
  - 拆分请求落库 `adjust_labor_cents`（新工时费）/ `adjust_material_cents`（新物料费）/ `adjust_logistics_cents`（新物流费，未传保持 NULL 回落 `quote_logistics_cents`）/ `adjusted_quote_cents`（新修理费总价 = 工时费 + 物料费，不含物流）；详情响应返回新字段并含 `adjust_logistics_cents`；加价响应追加 `adjust_logistics_cents` 与 `new_total_cents`（全量含物流新总价）。
- **加价说明（`adjust_note`）必填**（trim 后 1–200 字）；必选加价 `incurred_cents`（已产生检测/前置工时费）> 0 且 ≤ 新总价；可选增项省略或 0。
  - 例：报价 200（4h×50/h）+ 物料 0 + 物流预估 50 → 用户已付 250；干了 1h 后发现需加物料 100 → 必选加价：新工时费 200、新物料费 100、新总价 300、已产生检测/前置工时费 50；或可选增项：新工时费 200、新物料费 100、新总价 300、不填工时费。
- 用户选择（两类通用接受）：
  - **继续（接受）** → **立即补差价**：拆分记录 = `max(0, (adjust_labor_cents + adjust_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`（全量新总价 − 原报价全量合计，有效物流费含新物流费，未传回落 `quote_logistics_cents`）；旧 payload/历史记录 = `max(0, (adjusted_quote_cents + quote_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`（未传新物流字段时物流项抵消，等价于 `max(0, adjusted_quote_cents − quote_repair_cents)`）→ 虚拟商品支付 → 维修师继续修理（`repairing`）。
  - **拒绝**：
    - 可选增项 → **可选拒绝继续**：状态保持/回到 `repairing`，按原报价继续基础维修，结算基准 = **原报价修理费**；
    - 必选加价 → 维修师停止修理 → `done_repair`（待发回），结算修理费基准 = **已产生检测/前置工时费（`incurred_cents`）**。
- 加价记录留痕（原报价/新报价/新工时费/新物料费/新物流费/加价类型/说明/用户决定），时间线与通知含类型、说明与拒绝后果；拆分请求时间线/通知含 `新工时费`、`新物料费`、`新物流费`、`新总价`（全量含物流）构成。
- **调用 / 获取**
  - 维修师：`POST /api/repair-services/:id/adjust {new_quote_cents, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents?, adjust_type, adjust_note, incurred_cents?}` → `{id, status, payable_cents(差价), adjust_type, adjust_note, incurred_cents, new_quote_cents, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents, new_total_cents}`
  - 用户接受：`POST /api/user/repair-services/:id/adjust/accept` → `{payable_cents(差价)}`，随后 `POST /api/pay/prepay {order_type:"repair", order_id}` → 回调 `repairing`
  - 用户拒绝：`POST /api/user/repair-services/:id/adjust/decline` → `{status, action}`：可选增项 `{status:"repairing", action:"continue"}`；必选加价 `{status:"done_repair", action:"stopped"}`
  - 校验（40002）：缺类型、缺说明、说明超 200 字、必选缺已产生工时费/为 0/超过新报价、可选携带非零工时费、拆分字段只填其一、工时费或物料费为负、物流费为负（`物流费不能为负`）、工时费 ≤ 0、`new_quote_cents` 与工时费+物料费之和不一致、全量新总价（含有效物流费）低于原报价全量合计（`新总价不能低于原报价合计（¥W）`）。
  - 校验（40900）：非 `repairing` 或缺少报价；已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后再次发起加价（`该维修单已接受过加价，不能再次发起加价`）。

## RS-07 完成修理（维修师，weapp 工作台）

- 维修师点「**完成修理**」→ 乐器进入**待发回**状态
- **必须拍照留档（#3673）**：完成修理前必须上传 ≥1 张、最多 9 张维修留痕照片（走 `POST /api/upload` 取 `file_key`）；直接调接口无照片/空数组返回 40002「请先拍照留档」且状态保持 `repairing`；成功后照片写入 `repair_completed` 时间线记录，并在服务单详情与 PC 维修管理详情时间线可见；历史无照片记录保持可读
- **网点员工接管**：联系物流、填单（填**本段实际物流费**）→ 发回 → **触发结算**
- ops: `POST /repair-services/:id/complete {photos[]}`（维修师，≥1 张且 ≤9 张）；`POST /repair-services/:id/dispatch {tracking_company, tracking_number, logistics_fee_cents}`（员工，末段实填 + 触发结算）

## RS-08 结算（系统，末段发回时触发）

- 结算口径：**预付 vs 实际（修理费基准 + 料钱 + 各段实际物流费合计）**
  - 物流费口径（#3720）：加价中的新物流费（`adjust_logistics_cents`，无值沿用 `quote_logistics_cents`）仅通过「全量新总价 − 原报价全量合计」补差进入预付（`prepaid`）；发回结算 `actual` 仍以实际分段物流费合计 `Σ物流段实填` 对账（多退少补），拒绝分支不收取调整后物流费。
  - 修理费基准（#3622 四支路，#3662/#3720 拆分记录）：
    - 用户**接受**拆分加价（`quote_status=accepted` 且 `adjust_labor_cents`/`adjust_material_cents` 非空）→ 结算实际 = `adjust_labor_cents + adjust_material_cents + Σ物流段实填`（新总价已含新物料费，**不再重复加原 `quote_material_cents`**）；
    - 用户**接受**旧 payload/历史加价（`quote_status=accepted` 且两拆分列为 NULL）→ 旧口径 `adjusted_quote_cents + quote_material_cents + Σ物流段实填`；
    - 用户拒绝**可选增项**（`adjust_type=optional` 且 `quote_status=declined`）→ **原报价修理费 + 原物料费**（可选拒绝继续基础维修，不得用新总价或新物料费）；
    - 用户拒绝**必选加价**（`adjust_type=mandatory` 或历史空类型且 `quote_status=declined`）→ **已产生检测/前置工时费（`incurred_repair_cents`）+ 原物料费**（>0，不允全额退款；不采用加价中的新物料费）；
    - 未加价 → 原报价修理费 + 原物料费。
  - 发回（`Dispatch`）时末段回程**实际物流费**与已产生工时费**一并结清**：实际 < 预付 → 退款（微信原路 + 系统通知）；实际 > 预付 → 补缴。
  - 实际 < 预付 → **退款**（微信原路 + 系统通知）
  - 实际 > 预付 → **补缴**（`order_payment_records(order_type='repair', status='pending')` + 系统通知；**未支付 → 阻止会员升级**，见 membership.md M-08）
- 争议：寄回后线下解决，不进系统
- 修理中丢失：走乐器丢失流程（instrument-loss.md），维修会话终止

## RS-09 评价（用户，weapp）

- 结算完成（发回）后推送「维修完成」通知（含评价邀请）
- 评价：**评分（1-5）+ 留言 + 照片**（≤6）
- **调用 / 获取**
  - 照片上传：`POST /api/upload`（现有）→ url 列表
  - 提交：`POST /api/user/repair-services/:id/review {rating, message, photos[]}`
  - 读取（本人/员工）：`GET /api/user/repair-services/:id` → `{repair, logistics_fees[], review?}`
- 展示：PC 后台维修管理页可见评分/留言/照片

## RS-14 通知（#2090）

> 新服务流通知（创建/报价/加价/拒绝/已寄出；此前 RS 流程完全无通知）。均带操作按钮，点击直达对应页面。

| 触发 | 收件人 | 标题 | action_type | 按钮 → 跳转 |
|------|--------|------|-------------|-------------|
| 创建维修单（`POST /user/repair-services`） | **锁定的维修师**（`rr.TechnicianID`＝本地 users.id） | 有新维修单待报价 | `repair_svc_quote` | 进入维修工作台（`/my-repairs?tab=service`） |
| 提交报价（`POST /repair-services/:id/quote`） | **顾客**（`localUserIDBySub(rr.UserID)`） | 您的维修单已报价 | `repair_svc_review` | 查看报价（`/repair-service-detail?order_id=…`） |
| 加价申请（`POST /repair-services/:id/adjust`） | **顾客** | 维修单有新的加价申请 | `repair_svc_adjust` | 查看加价并确认（同详情页）；通知正文含加价类型（必选加价/可选增项）、说明与拒绝后果 |
| 拒绝报价（`POST /user/repair-services/:id/quote/decline`） | **师傅** | 报价被拒绝 | `repair_svc_declined` | 查看维修单（详情页，已取消态） |
| 顾客已寄出（`POST /user/repair-services/:id/ship`） | **维修师** / **商户管理员** | 顾客已寄出 | `repair_svc_receive` / `info` | 「查看维修单」→ `/repair-service-detail?order_id=…`（`ref_id` 或 `action_data.repair_id`） |

- **「顾客已寄出」双收件人**：维修师 `repair_svc_receive`；商户管理员 `info` + `ref_type='repair_service'`（`action_data.repair_id`）。两端都必须有「查看维修单」入口；空 ID 不渲染按钮。
- **PC 消息中心直达（#3656）**：点击 `repair_svc_quote` / `repair_svc_receive` / `repair_svc_review` / `repair_svc_adjust` / `repair_svc_declined` / `repair_svc_reassign` 或 `ref_type=repair_service`（含 `info`）的通知先 `POST /api/notifications/:id/read`，再跳 `/repair/requests?tab=service&order_id=<ref_id>`（`ref_id` 缺省取 `action_data.repair_id`，仍缺则跳 `/repair/requests?tab=service`；不得仅标已读无导航）。PC/移动端均不得对 403/40305 静默显示空表。
- 通知经 `services.Notify` 创建（`type='repair'`、`ref_type='repair_service'`、`ref_id`＝维修单 ID）；`tenant_id` 为空时跳过不发（not null uuid）
- 前端 `MessageDetail.jsx` 按 `action_type` 渲染按钮；两端导航（weapp `Taro.navigateTo` 完整路由 / H5 `navigate`）
- 通知失败不阻断主流程（`Notify` 内部 log）

### 验收（真机）
- [ ] 创建 → 师傅收到「有新维修单待报价」→ 按钮进工作台
- [ ] 报价 → 顾客收到「您的维修单已报价」→ 按钮打开详情看报价
- [ ] 加价 → 顾客收到「维修单有新的加价申请」→ 按钮打开详情确认

## RS-11 状态机（权威，用户 2026-09-17 明确：维修单须如订单一般有自身状态机）

> **状态集**：`pending_quote` → `pending_payment` → `paid` → `shipping` →（收货：师傅直收 `repairing` / 员工代收 `pending_repair` → 师傅开始维修 `repairing`）→ `done_repair` → `closed`（#2116）；加价分支 `adjust_pending`；**拒绝分支 `pending_payment` → `cancelled`（终态，#2093，无支付无退款；不进师傅工作台）**。**支付超时：不自动取消（#2097 撤回越界行为）——订单保持 `pending_payment` 可续付；PaymentScheduler 仅关闭微信侧订单+支付记录**。

| # | 起始状态 | 动作 | 触发者 | 守卫 | 结束状态 |
|---|---------|------|--------|------|---------|
| 1 | — | 创建维修单 | 用户 | 描述必填；分配 6 位编码 | `pending_quote` |
| 2 | `pending_quote` | 选维修师 | 用户 | 未选师；回填 site/tenant | `pending_quote`（不变） |
| 3 | `pending_quote` | 报价（修理费+物流预估） | 维修师/员工 | **必须已选师**且 JWT 归属匹配；写 `quote_status=pending` | `pending_payment` |
| 4 | `pending_payment` | 接受报价 | 用户 | `quote_status=pending` → `accepted` | `pending_payment`（不变） |
| 5 | `pending_payment` | 支付（初付，服务端重算） | 用户+系统回调 | prepay 仅允许 `pending_payment`/`adjust_pending` | `paid` |
| 6 | `paid` | 寄出（运单号） | 用户 | 详情须展示寄件网点地址 | `shipping` |
| 7 | `repairing` | 发起加价（必选加价/可选增项 + 说明 + 新工时费/新物料费/新物流费/新总价；必选必填已产生检测/前置工时费） | 维修师/员工 | **收货之后维修中才可加价**（#2116 修订）；必须提交 `adjust_type`（`mandatory\|optional`）与 `adjust_note`（≤200 字）；拆分请求 `adjust_labor_cents > 0`、`adjust_material_cents >= 0`、`adjust_logistics_cents >= 0` 且 `new_quote_cents = adjust_labor_cents + adjust_material_cents`（旧 payload 兼容；未传 `adjust_logistics_cents` 沿用 `quote_logistics_cents`）；全量新总价（`new_quote_cents + effectiveLogistics`）不得低于原报价全量合计（`quote_repair_cents + quote_material_cents + quote_logistics_cents`）；必选 `incurred_cents > 0` 且 ≤ 新总价；可选 `incurred_cents` 省略或 0；`quote_status=pending` | `adjust_pending` |
| 8 | `adjust_pending` | 继续并补差价（必选/可选通用） | 用户+系统回调 | 拆分补差 = `max(0, (adjust_labor_cents + adjust_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`；旧记录补差 = `max(0, (adjusted_quote_cents + quote_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents))`（未传新物流字段等价旧公式）；回调置 `quote_status=accepted` | `repairing` |
| 9a | `adjust_pending` | 拒绝可选增项 | 用户 | `adjust_type=optional`；`quote_status=declined`；不执行增项，按原报价继续基础维修 | `repairing` |
| 9b | `adjust_pending` | 拒绝必选加价（或历史空类型） | 用户 | `adjust_type=mandatory`（含历史空类型）；`quote_status=declined`；停修待发回，结算扣除已产生检测/前置工时费 | `done_repair` |
| 6a | `shipping` | 确认收货（拍照留档） | **维修师本人** | 照片≥1；`TechnicianID==caller` | `repairing` |
| 6b | `shipping` | 代收货（拍照留档） | 商户直属员工 | 照片≥1；归属匹配且非师傅本人 | `pending_repair` |
| 6c | `pending_repair` | 开始维修 | **维修师本人** | `TechnicianID==caller` | `repairing` |
| 10 | `repairing` | 完成修理 | 维修师/员工 | **收货后才可完成**（#2116：`shipping` 直达完成已关闭，防跳步） | `done_repair` |
| 11 | `done_repair` | 发回 + 结算 | 员工 | 归属匹配；退款先行（失败 502 不闭单可重试） | `closed` |
| 12 | `closed` | 评价 | 用户 | `settled_at`/closed；一人一评 | `closed`（不变） |
| 13 | `closed` | 补缴支付（少补场景） | 用户+系统回调 | 存在 pending `order_type='repair'` 补缴记录 | `closed`（不变） |

**未实现（已知缺口，勿在实现中臆造）**：超时取消 / 用户主动取消 / 平台强制终止 —— 如需要请先补计划。（#2097：PaymentScheduler 对维修单支付超时**刻意不触碰订单状态**，保持 `pending_payment` 可续付）

## RS-12 维修单详情与分状态列表（用户 2026-09-17 明确为阶段3 必备）

### 详情页（须对齐订单详情的"信息完整度"）
1. **状态时间线**：按时间展示全部状态迁移（含操作者/动作/备注），数据来源 = 维修单时间线记录（**当前缺失，需后端补**）
2. **费用明细**：报价（修理费/物料费/物流费/上门费预估）→ `报价合计（不含物流费）`（= `quote_repair_cents + quote_material_cents`，空值按 0）与 `报价合计（含物流费）`（= 前者 + `quote_logistics_cents`）→ 加价（**加价类型** `必选加价`/`可选增项`、**加价说明**、拆分记录展示 `加价后工时费`/`加价后物料费`/`加价后物流费`（无 `adjust_logistics_cents` 沿用 `quote_logistics_cents`）/`新总价（不含物流费）`（= `adjusted_quote_cents`，不含物流）/`加价后合计（含物流费）`（= `新总价（不含物流费）` + 有效物流费 `adjust_logistics_cents ?? quote_logistics_cents`）；历史记录保留 `加价后修理费`/`新修理费总价`，并展示 `新总价（不含物流费）`（= `adjusted_quote_cents + quote_material_cents`）/`加价后合计（含物流费）`（= 前者 + 有效物流费）；必选时的已产生检测/前置工时费、实际补差；可选拒绝不展示工时费扣减行）→ 分段物流费逐段（段号/金额/经手人/时间）→ **已付合计**（= 实付现金 + 优惠码抵扣；`coupon_discount_cents > 0` 时展示「实付现金 / 优惠码抵扣 / 已付合计」三行，全额优惠已支付不得显示 ¥0.00；PC 服务单列表「已付」同口径并附「优惠抵扣 ¥X」；PC 详情支付汇总与移动端详情一致）→ 结算结果（退款/补缴额）→ 待补缴（若有）。**#3727 术语与地址**：服务线标签统一为 `物流费/上门费预估`、`物流费/上门费校正`、`物流费/上门费补缴`、`物流费/上门费（元）`；基础信息卡始终展示 `返程地址`（值顺序 `return_address` 快照 → 历史 fallback `detail.customer.address` → `未填写`）；员工 `done_repair` 发回面板与维修师工作台待报价卡片同步展示 `返程地址`（快照优先/历史 fallback/`未填写`）；PC `MerchantRepairList` 服务单详情同步 `物流费/上门费预估` 与 `返程地址`。**#3718/#3720 报价合计口径**：初始报价展示 3 分项（`修理费`/`物料费`/`物流费/上门费预估`）+ 双合计；加价后 `加价后合计（含物流费）` 按有效物流费 `adjust_logistics_cents ?? quote_logistics_cents` 计算（补差 `¥W` 同口径）；PC 服务单列表列头 `报价合计（含物流费）`（`quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents`）与 PC 详情 Modal 同口径展示。范围排除：租赁业务线、旧 v3 维修工单、分段物流费（`分段物流费登记`/`分段物流费（实填）`/`第 N 段物流费`）、寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`物流单信息栏`/`寄出物流`/`发回物流`）、共享 `zh-CN.json` 的 `"物流费"` key、AddLegFee 既有错误文案均不变。
3. **物流明细**：用户寄出（公司/单号）→ 各段实填（含中转段）→ 发回（公司/单号/时间）
4. **操作区**：按状态 × 角色（用户/维修师/员工）显示可用动作（即 RS-11 转换表）；用户 `adjust_pending` 响应卡展示加价类型（必选加价/可选增项）、说明、拆分记录的 `加价后工时费`/`加价后物料费`/`加价后物流费`/`新总价（不含物流费）`/`加价后合计（含物流费）`（含有效物流费；历史记录保留 `新修理费总价`，并展示 `新总价（不含物流费）`/`加价后合计（含物流费）`）、必选已产生工时费与拒绝后果，按钮文案按类型区分（可选 `不继续增项，继续原报价维修`；必选 `拒绝加价，终止维修并安排发回`；接受 `继续修理并补差价 ¥X`）；维修师 `repairing` 卡片可展开「发起加价」共享表单（标签 `新工时费（全量，含原价）`/`新物料费（全量，含原价，可空）`/`新物流费（全量，含原预估）`，placeholder `全量，如 250`/`全量，如 30`/`全量，如 50`，顶部 `原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`，实时 `新总价（全量）` 与 `本次增加`，低于基准红字并禁用提交，单项低于原报价/预估提示不拦截）；**#3719/#3720** 打开加价表单预填当前原报价工时费/物料费（金额元，零值可空）与物流费（两位小数，缺省 0.00），首屏显示 `新总价（全量）` 等于原报价全量合计（含物流费）且 `本次增加` 为 `+¥0.00`，不展示首屏红字；金额输入为数字输入并带 `min=0`/`step=0.01`（H5 `type=number`，weapp `type=digit`），用户修改后低于基准仍红字并禁用提交；预填不放松后端 40002 校验（后端仍拒绝低于原报价合计）；已接受过加价后隐藏「发起加价」并显示 `已接受过加价，不能再次发起加价`；`adjust_pending` 提示类型
5. 编码/描述/照片/**视频（试奏，可播放，#2060）**/寄件网点地址/返程地址（`return_address` 快照优先，历史 fallback `customer.address`，仍无显示 `未填写`，#3727）；**#3728**：`isStaffView` 全状态新增「顾客联系信息」卡（`返程地址` 复用同一 fallback + `顾客手机号` 取 `detail.customer.phone` 空值 `未提供`），顾客视角不展示；PC 服务单详情 Modal 同步 `顾客手机号`（`customer.phone` 空值 `未提供`）；列表行 `customer_phone` 与详情 `customer.phone` 同源，手机号仅经既有可见性守卫（`allowsServiceOrder`）返回

### 分状态列表（不再扁平）

> **#2128 角色×面板矩阵与时间窗**：
> - **顾客**「我的维修服务」= **顾客专属**（数据源 `/user/repair-services` 按本人 user_id；员工/技师**不显示**该面板）
> - **技师/员工**任务列表（`scope=mine|site`）**默认近 30 天**：执行端前端传 `start = now-30d`（`end` 省略=至今）；纯维修师 PC `/repair/requests` 服务单列表不传 `start`/`end`（展示本人全部服务单）；后端仅做通用区间过滤——扩展筛选只改前端
> - 技师工作台分组：待报价 / 已报价·待付款 / 已寄出·待收货 / 维修中（含 adjust_pending）/ 待发回 / **已完成（已结算）**——各分组同一时间窗；分组键白名单 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`，显式 `?group=<key>` 决定初始分组（可为空组），无/非法 group 回退首个非空组（`pending_quote → pending_payment → shipping → working → pending_return → done`），用户手动点选后锁定不再自动切换
- **用户**「我的维修服务」：按状态分组（进行中 / 待我处理 / 已完成）+ 状态筛选；每项含编码、状态、关键金额、待办提示（如「待补差价 ¥100」/「待支付」/「待评价」）；拒绝报价后为「**已取消**」（终态，#2093）。列表待补差与详情/后端同口径（`adjust_pending` 拆分记录 = 全量新总价（含有效物流费）− 原报价全量合计（含物流预估）；历史记录 = 新修理费总价 + 有效物流费 − 原修理费 − 原物流费，未传新物流字段等价旧公式），不允许列表沿用旧公式
- **维修师**工作台：待报价 / **已报价·待付款**（`pending_payment`，#2088）/ 维修中（含 `adjust_pending`）/ **待发回**（`done_repair`，#2091，只读「待网点发回结算」）/ 已完成（自己相关）
- **用户详情页评价卡**：仅「真结算」态显示评价表单——`closed` **且时间线含 `settled`**；拒绝报价取消（`cancelled`，#2093）或 `closed` 无 `settled`（存量异常）→ 显示关闭信息卡（无评价表单）
- **员工**工作台：状态筛选（#2053）——「进行中」含待发回 / 进行中（分段实填）；「已完成」为本网点 `closed` 历史单
- **平台（PC）**：状态筛选（已有）+ 详情时间线（增强）

### 新增数据面需求（RS-API 增补）
| # | 端点/字段 | 说明 |
|---|----------|------|
| RS-API-4 | `GET /user/repair-services/:id` 增 `timeline[]` | 状态迁移时间线（所有迁移点写入） |
| RS-API-5 | `GET /user/repair-services/:id` 增 `payments{made_cents, cash_paid_cents, coupon_discount_cents, pending_shortfall_cents, refund_cents, records[]}` | 已付/待补缴/退款汇总（补缴支付入口的前置）；已付合计 = 实付现金 + 优惠码抵扣（与 PC 列表 `GET /api/admin/repair-services` 的 `paid_cents/cash_paid_cents/coupon_discount_cents/shortfall_cents` 同源定义；补缴已支付计入已付） |
| RS-API-6 | `GET /user/repair-services?status=<csv>` | 用户侧列表状态过滤/分组（现仅返回全量） |
| RS-API-7 | prepay 允许 service 单在 `closed` + pending 补缴时按补缴额支付 | 补缴支付（#1955 item 8 缺口） |

## RS-API 端点总表（阶段3 前端实现依据）

> **登录上下文（强制，实现前必读）**：
> - **顾客（USER）**：JWT **无** `tid`/`oid` → 端点必须注册在 **`userOptionalAuth`**（`OptionalIAMInterceptor`），
>   且**不得**用 JWT 推导租户/网点（从**资源或参数**推导：如 repair 单的 `tenant_id/site_id`、`site_id` 查询参数）；
>   否则空 `tid` 触发 40104（#833 教训）。**（#2025 D1 / #2027 B1 确认：顾客身份为 `customer` 零权限角色、载体为 `member` 关系，`tid` 保持空，本规则不变）**
> - **员工 / 维修师**：JWT **有** `tid`/`oid` → 端点注册在 **`authRequired`**（`IAMInterceptor`），
>   **必须**以 JWT `oid`/`tid` 做作用域与归属校验（`repairServiceStaffAllowed`，#688 教训）。
> - 同一资源两种上下文分别开端点（如顾客 `/api/user/repair-services/:id` vs 员工 `/api/repair-services/:id/...`），不复用。

| # | 端点 | 角色（登录上下文） | 路由组 | 用途 / 返回 |
|---|------|------------------|--------|------------|
| — | `POST /api/user/repair-services` | 顾客（无 oid） | userOptionalAuth | 创建 → `{id, repair_code}` |
| RS-API-1 | `GET /api/common/repair-technicians`　**新增** | 顾客（无 oid） | userOptionalAuth | 可选维修师列表 → `{list:[{technician_id,name,avatar,avatar_thumb,bio,experience,tenant_id}]}`（**维修师直属商户，无 site 维度**；**不得**依赖 JWT 租户；按公共口径） |
| — | `POST /api/user/repair-services/:id/select-technician` | 顾客（无 oid） | userOptionalAuth | 选师 → `{id}`（**维修师直属商户，不再挂载网点**；归属校验按 `repair.user_id`） |
| RS-API-2 | `GET /api/repair-services?scope=all\|mine&status=<csv>&start=&end=`　**更新** | 商户上下文维修师/员工（`service_scopes` 非空） | authRequired | 任务列表（`scope=all` 商户员工/组合 → 本商户服务单；`scope=mine` 维修师/组合 → 指派给本人 `technician_id` 双键 Sub/本地 id；纯维修师仅 `mine`；`scope=unassigned` 越权 403；旧 `scope=site`/未知 400/40002；网点上下文/平台/顾客 403/40300）；**`site_id` 不是可见性维度**（服务单归属=维修师直属商户，历史带 `site_id` 行照常可见）；`#2128` 保留可选 `start`/`end`（`updated_at ∈ [start,end)`）；PC 列表端点 `GET /api/admin/repair-services` 使用 `scope=all|mine`、`created_at DESC`、`page_size` 25/50 默认 25、`start/end` 过滤 `created_at` |
| — | `POST /api/repair-services/:id/quote` | 维修师（有 oid） | authRequired | 报价（归属校验 `repairServiceStaffAllowed`） |
| #2229 | `POST /api/repair-services/:id/reassign {technician_id, reason}`　**新增** | **网点管理员**（有 oid） | authRequired | 询价阶段转派（仅 `pending_quote`；**原因必填**；写时间线 `reassigned` + `audit_logs(reassign_repair_service)`；通知原/新师傅；**主状态不变**，仅归属变更；见 RS-15） |
| — | `POST /api/user/repair-services/:id/accept` | 顾客（无 oid） | userOptionalAuth | 接受报价 → `{payable_cents}` |
| — | `POST /api/pay/prepay` | 顾客（无 oid） | userOptionalAuth | 支付（`order_type=repair`，服务端重算；租户从 repair 单推导） |
| RS-API-3 | `GET /api/user/repair-services/:id`　**扩展** | 顾客（无 oid）+ 员工（有 oid） | userOptionalAuth | 详情 + `site`（寄件地址/联系人）；员工可见性按 JWT 归属 |
| — | `POST /api/user/repair-services/:id/ship` | 顾客（无 oid） | userOptionalAuth | 寄出 |
| #2116 | `POST /api/repair-services/:id/receive {photos[]}` | 维修师本人 / 商户直属员工（有 oid） | authRequired | 收货确认（拍照留档写时间线）：师傅→`repairing`；员工→`pending_repair` |
| #2116 | `POST /api/repair-services/:id/start` | 维修师本人 | authRequired | `pending_repair`→`repairing` |
| — | `POST /api/repair-services/:id/legs` | 员工（有 oid） | authRequired | 分段实填物流费 |
| — | `POST /api/repair-services/:id/adjust` | 维修师（有 oid） | authRequired | 加价申请：`{new_quote_cents, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents?, adjust_type, adjust_note, incurred_cents?}`（拆分：新工时费/新物料费成对必填且新总价=两者之和；新物流费可空，缺省沿用 `quote_logistics_cents`；全量新总价（含物流）不得低于原报价全量合计；旧 payload 兼容；必选必填已产生检测/前置工时费；可选不填；响应含类型/说明/工时费及拆分/物流字段与 `new_total_cents`） |
| — | `POST /api/user/repair-services/:id/adjust/accept` | 顾客（无 oid） | userOptionalAuth | 同意加价（两类通用补差价 → 回调 `repairing`，结算按新总价） |
| — | `POST /api/user/repair-services/:id/adjust/decline` | 顾客（无 oid） | userOptionalAuth | 拒绝加价：可选增项→`repairing` 继续原报价；必选加价→`done_repair` 扣除已产生工时费后结算 |

**通知链（#2116 补齐）**：寄出→师傅+网点员工「待收货」；员工代收→师傅「请开始维修」；完成修理→顾客「维修完成，待发回」；发回结算→顾客「已发回+运单号+结算结果」。（原有：报价→师傅 / 已报价→顾客 / 拒单→师傅 / 加价→顾客）
| — | `POST /api/repair-services/:id/complete` | 维修师（有 oid） | authRequired | 完成修理：`{photos[]}` 必填 ≥1 张（最多 9 张）；照片写入 `repair_completed` 时间线并在服务单详情/PC 维修管理详情可见；历史无照片记录保持可读 |
| — | `POST /api/repair-services/:id/dispatch` | 员工（有 oid） | authRequired | 末段发回 + 结算 |
| — | `POST /api/user/repair-services/:id/review` | 顾客（无 oid） | userOptionalAuth | 评价 |
| — | `GET /api/user/repair-services` | 顾客（无 oid） | userOptionalAuth | 我的维修单列表（按 `user_id`） |
| — | `GET /api/repair-services/pending-dispatch` | 员工（有 oid） | authRequired | 待发回（`RS-API-2` 兼容别名） |

> **新增端点归属**：RS-API-1/2/3 属**阶段3 前置后端补丁**（阶段2 实现时未覆盖的数据获取面），
> 在阶段3 首个执行单元中一并实现（3 文件：`handlers/repair_service.go` + `main.go` + 测试）。

## RS-10 与 v3 维修工单的并存与迁移

- 入口区分：小程序「维修」Tab → 「维修工单」（v3 存量，仅员工）/「维修服务」（本文件）
- **#2084 门禁**：「网点维修服务工作台」卡片仅 **site 角色**（`roles` 含 `site_admin`/`site_member`）可见；纯维修师仅见内联的维修师工作台区块
- **#3656 Rev3 角色可见性（Owner 2026-12-20 定稿）**：PC `/repair/requests` 与移动端 `/my-repairs` 只消费 `GET /api/site-members/me` 的 `repair_access`；角色仅按当前登录组织上下文判定，不合并其它组织/本地 `site_members`；服务单优先默认 Tab；`created_at DESC`、分页 25/50 默认 25；时间筛选可移除标签；状态默认「全部状态」。
- 存量 v3 pending 单：继续走 v3 流程至完结，不迁移
- 状态机独立：`repair_requests(type='service')` 或新表（实现阶段定，倾向扩展 type）

## 角色矩阵（#3656 Rev3 当前登录组织上下文）

| 角色 | 能力 |
|------|------|
| 用户（weapp） | 浏览维修师列表/详情 → 创建（维修师锁定）/寄出/支付/加价响应/评价；顾客视图不变 |
| 维修师（weapp，**直属商户**） | 报价 / 加价 / 完成修理；**『我的维修』**（活跃会话计数） |
| 纯维修师（PC/移动，商户 org） | Tab `["service","warranty"]` 默认「服务单」；服务单 `scope=mine`（`GET /api/admin/repair-services`，`technician_id` 双键本人）与移动端工作台 `GET /api/repair-services?scope=mine`；工单 `mine`（`worker_id` 本人）/`unassigned`（未分配非终态），可认领 `POST /api/repair-requests/:id/claim`；PC 只读无报价表单（开始/结束仍在微信小程序） |
| 商户员工（`merchant_admin`/`merchant_staff`） | Tab `["service","warranty"]` 默认服务单；服务单 `all`（本商户）；工单 `all`（本商户全部，含无站点/历史无创建人）/`unassigned`；按钮组单选；`GET /api/admin/repair-services` 顾客信息完整（不脱敏） |
| 组合身份（维修师 + 商户管理/员工） | Tab `["service","warranty"]` 默认服务单；服务单 `all`/`mine`（本商户列表 + 维修师工作台）；工单 `all`/`mine`/`unassigned`；可认领 |
| 网点管理员/网点员工（网点级，weapp + PC） | **仅**「维修工单」Tab（`tabs=["warranty"]`，默认维修工单）；严格本网点，范围 `all`/`mine`（`mine`=本站点 `created_by` 本人，历史 NULL 不入 mine）；**无服务单 Tab，服务单接口拒绝 403**；保留填物流发回/待验收/分段结算/网点管理员转派（RS-15） |
| 平台/系统管理员 | 不在维修管理入口与接口放行范围（`excludeSystemRoles` + 后端拒绝；菜单隐藏/路由权限不足，`repair_access` 空） |
| 通知直达 | PC 消息中心维修通知 `repair_svc_*`/`ref_type=repair_service` 点击先标已读再跳 `/repair/requests?tab=service&order_id=<ref_id>`（缺 id 回退 `/repair/requests?tab=service`），深链直接打开详情 Modal（不受默认筛选限制），不得静默空表 |

## RS-13 维修师档案与归属（2026-09-18 设计变更）

- **归属**：维修师**直属商户**（tenant 级），**不再挂靠网点**。服务单 `tenant_id` = 维修师所属商户；**无 `site_id` 维度**（原「选师后回填网点」作废）
  - 过渡：历史数据中 `technician_id` 来自 `site_members(role=repair_technician)` 的服务单保持原样（不迁移）；新流程以维修师档案为准
- **档案模型**（`technician_profiles` 新表，或 users 扩展——实现时定，见实现 Issue）：
  - `user_id`（维修师，FK users）/ `tenant_id`（直属商户）/ `photo`（个人照片 URL）/ `bio`（详细介绍 text）/ `experience` jsonb（`[{craft, years}]` 专长与年限）/ `status`（active/inactive）/ `created_at/updated_at`
- **物流段执行方不变**：受控/中转模式下的分段发运仍由**网点/中转员工**执行（维修师不离开商户，但其不承担网点职能）
- **入口**：维修师列表（RS-02）仅列 `status='active'` 的档案；**商户管理员**（`member:invite`）在 PC 维护维修师档案（新增/编辑/停用/照片）；网点管理员**不可见**该页（直接访问被拒），仅在转派弹窗读取选项端点（RS-15，#3123）→ 实现 Issue
- **审计留痕（#2059）**：档案的 4 个变更端点（新增 / 编辑 / 停用启用 / 上传照片）均写 `audit_logs`（`resource_type=technician_profile`；`action` = `create_technician_profile` / `update_technician_profile` / `set_technician_profile_status` / `upload_technician_profile_photo`）；只读端点（列表/详情/活跃计数）不记；审计写入失败仅记日志、**不阻断业务**（`details` 为 jsonb，须合法 JSON）

## RS-15 维修单转派（网点管理员 → 其他维修师，2026-10-16 裁定）

**场景**：某维修师业务饱满 / 无法承接 → **网点管理员线下联系顾客**推荐其他师傅（**纯线下沟通，系统不留痕**）→ 顾客同意后，管理员在系统内**转派**该维修单给其他维修师（**此步留痕：必填转派原因**）→ 新维修师**报价** → 顾客**同意** → 合约建立（同 RS-03）。

**规则**
- **触发时机**：维修单处于**询价要求阶段**（待报价 `pending_quote`；顾客尚未接受任何报价）——转派后原师傅不再持有该单
- **操作者**：**网点管理员**（`site_admin`）；目标须为**本商户维修师**（跨网点是否允许 → 实现评审：跨网点可能改变寄件地址/物流段，需评估）
- **留痕（必填）**：转派写**时间线** + `audit_logs`（**原因必填**；记录 原师傅 / 新师傅 / 操作人 / 时间）
- **状态**：**主状态不变**（仍 `pending_quote`，仅归属变更）；通知原师傅、新师傅；顾客侧在新师傅报价时正常确认（RS-03）
- **与 v3 工单转派区分**：`POST /repair/:id/reassign`（#1882 R5：仅 site_admin、仅 `instrument.repair_in_progress`、目标须**同网点**）为**租赁乐器维修**链路；本用例针对**维修服务单（RS 链路）**的询价阶段

**API（新增，提案）**
- `POST /api/repair-services/:id/reassign {technician_id, reason}` → 校验：操作者为该单商户的网点管理员 + 目标为本商户维修师 + 状态为 `pending_quote` → 写时间线/审计 + 通知（原/新师傅）

**可见性口径（2026-10-16 产品澄清，原 G4 系误解）**
- **当前不支持"受控商户"维修**（用户信息对商户不可见的脱敏，是**受控商户**流程的设计）
- 现状口径：**维修师信息对用户可见；用户信息对商户亦可见**（双向可见）
- 因此"线下联系顾客"无权限障碍；`#2129` 列的 `maskPhone2129`/`maskName2129` 脱敏**已移除**（#2229：商户/网点管理员所见为**完整值**）
