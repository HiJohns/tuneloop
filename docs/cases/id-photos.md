---
id: P-04
domain: profile
flow: 身份证照片全流程管理
steps:
  # ── 上传入口 ──
  - seq: 1
    action: H5 注册时上传身份证
    frontend:
      - platform: [h5]
        page: /register
        role: [guest]
        gate: ""
        reach: "注册页 → 身份证区域（可选）"
        controls: [正面上传区域, 反面上传区域, 预览及删除按钮]
        displays: [已选图片预览]
        ops:
          - {type: api, method: POST, path: /user/id-photo}
    api: {method: POST, path: /user/id-photo, params: [file, side]}
  - seq: 2
    action: H5 引导页上传身份证
    frontend:
      - platform: [h5]
        page: /onboarding
        role: [customer]
        gate: "onboarding_completed=false"
        reach: "登录后 → /onboarding → 身份证区域（可选）"
        controls: [正面上传区域, 反面上传区域, 预览及删除按钮]
        displays: [已选图片预览]
        ops:
          - {type: api, method: POST, path: /user/id-photo}
    api: {method: POST, path: /user/id-photo, params: [file, side]}
  - seq: 3
    action: weapp 注册时上传身份证
    frontend:
      - platform: [weapp]
        page: /pages-weapp/profile-complete/index
        role: [guest]
        gate: ""
        reach: "注册页 → 身份证区域（可选）"
        controls: [正面上传区域, 反面上传区域, 第二证件照上传区域, 第二证件类型选择器]
        displays: [已选图片预览, 第二证件类型提示]
        ops:
          - {type: api, method: POST, path: /auth/registration-sessions/:id/id-photo}
    api:
      - {method: POST, path: /auth/registration-sessions/:id/id-photo, params: [file, side, second_doc_type]}
    rule: "#3562: 布局正反面一行 + 第二证件单独一行（**第二证件类型必选**，四选项学生证/教职工证/工作证/其他；无介绍信控件）；无类型上传/提交提示「请先选择第二证件类型」并零请求；证件照延迟上传到注册 session（会话端点，带 second_doc_type），创建 session 携带 id_photo_other_type；注册完成回调时转移照片并持久化 users.id_photo_other_type；介绍信仍维持 #3162 退役（历史列只读不写）"

  # ── 查看/替换入口（顾客自助） ──
  - seq: 4
    action: 移动端编辑资料查看和替换身份证
    frontend:
      - platform: [weapp, h5]
        page: /profile/edit
        role: [customer]
        gate: ""
        reach: "个人中心 → 编辑资料 → 身份证区域"
        controls: [当前正面预览, 当前反面预览, 第二证件预览, 替换按钮, 删除按钮, 重新提交第二证件照, 第二证件类型选择器]
        displays: [已上传的正面图, 已上传的反面图, 未上传时的占位, 第二证件类型预填/占位, 第二证件审核状态与驳回原因]
        ops:
          - {type: api, method: GET, path: /user/id-photos}
          - {type: api, method: POST, path: /user/id-photo}
          - {type: api, method: DELETE, path: /user/id-photo}
    api:
      - {method: GET, path: /user/id-photos}
      - {method: POST, path: /user/id-photo, params: [file, side, second_doc_type]}
      - {method: DELETE, path: /user/id-photo, params: [side]}
      - {method: PUT, path: /users/me, params: [id_photo_other_type]}
    rule: "#3562: 布局正反面一行（各 ~48%）+ 第二证件单独一行（标题「第二证件照（可选）」；恢复第二证件类型 Picker 四选项，GET /users/me id_photo_other_type 预填；历史照片无类型时显示「历史数据未指定类型，请选择」）；已有照片/新照但类型为空 → 保存 toast「请先选择第二证件类型」且零 PUT；#3823: 编辑资料允许先选图（本地预览、无 alert、零上传），类型与选图解耦（holdUpload），选类型后自动上传并携带 second_doc_type；PUT body 在 secondDocType 非空时始终携带 id_photo_other_type（无照片时用户主动切换类型也可持久化）；删除第二证件保留 id_photo_other_type，重选图片直接上传；驳回态隐藏旧缩略图并显示「原证件照已失效，请重新上传」+ 重提 CTA，重提后显示新缩略图；已认证时仍可选类型，仅类型变化由后端 40903 拦截；无介绍信控件（#3162 维持退役）；实名认证区块隐藏「姓名/身份证号输入框」——实名信息由员工在审核流程根据身份证照核对填写；「发起人脸识别」入口按 id_verify_status 状态显示；#3518: 第二证件驳回时显示「第二证件审核未通过」+ 驳回原因 +「重新提交第二证件照」CTA（data-testid=second-doc-resubmit），重提前必须选择类型，点击上传 side=other 后转「第二证件照审核中」，不重做人脸、不影响 face_verified/五态；#3825: 第一证件（身份证照+实名认证）未审核通过（id_verify_status !== verified）时，第二证件区展示「请先提交身份证照并完成实名认证」（data-testid=second-doc-first-id-hint）；第二证件 pending 且第一证件未通过时展示「等待身份证照审核结果」（data-testid=second-doc-waiting-first-doc）替代「第二证件照审核中」；第一证件通过后隐藏引导并恢复既有审核中/已认证/驳回重提状态；存量 pending 待第一证件通过后自动恢复可审核；#3561: 删除分档（在租禁止删除提示「您有乐器未归还，不允许删除」；已认证→「删除后您将无法租赁乐器，确认吧？」；身份证未认证/待审→「删除后您提交的身份证认证申请将自动作废，是否确认？」；第二证件 pending→「删除后您提交的第二证件认证申请将自动作废，是否确认？」），取消/失败零副作用，成功后刷新 /users/me 同步 face_verified/id_verify_status/id_photo_other_status/none/unverified"

  # ── 查看/替换入口（PC 管理员） ──
  - seq: 5
    action: PC 用户管理页查看和替换身份证
    frontend:
      - platform: [pc]
        page: /system/user-management
        role: [namespace_admin]
        gate: "sys_perm bit[16]"
        reach: "系统管理 → 用户管理 → 详情 Modal → 身份证区域"
        controls: [正面预览, 反面预览, 替换按钮, 删除按钮]
        displays: [已上传的正面图, 已上传的反面图, 未上传时的占位]
        ops:
          - {type: api, method: GET, path: /admin/user-management/:id}
          - {type: api, method: POST, path: /admin/user-management/:id/id-photo}
          - {type: api, method: DELETE, path: /admin/user-management/:id/id-photo}
    api:
      - {method: GET, path: /admin/user-management/:id, params: []}
      - {method: POST, path: /admin/user-management/:id/id-photo, params: [file, side]}
      - {method: DELETE, path: /admin/user-management/:id/id-photo, params: [side]}

  # ── 业务场景查看入口 ──
  - seq: 6
    action: 发货/收货时查看用户身份证
    frontend:
      - platform: [pc]
        page: /orders/:id
        role: [site_admin, site_member]
        gate: ""
        reach: "订单详情 → 出库/入库环节 → 查看用户身份证"
        controls: [正面缩略图, 反面缩略图, 点击放大查看]
        displays: [身份证正面图, 身份证反面图]
        ops:
          - {type: api, method: GET, path: /user/:userId/id-photos}
    api: {method: GET, path: /user/:userId/id-photos, params: [userId]}

  # ── 移动端业务场景 ──
  - seq: 7
    action: 移动端员工发货/收货时查看身份证
    frontend:
      - platform: [weapp, h5]
        page: /repair-request
        role: [site_admin, site_member, repair_technician]
        gate: ""
        reach: "维修工单/租赁详情 → 员工操作面板 → 查看用户身份证"
        controls: [正面缩略图, 反面缩略图, 点击放大查看]
        displays: [身份证正面图, 身份证反面图]
        ops:
          - {type: api, method: GET, path: /user/:userId/id-photos}
    api: {method: GET, path: /user/:userId/id-photos, params: [userId]}

  # ── 核身状态消费场景（#1787 补充设计） ──
  - seq: 8
    action: 顾客下单确认页检查核身状态（警告/提示 + 跳转；页面不禁用提交按钮，提交由后端 40310 拦截）
    frontend:
      - platform: [weapp, h5]
        page: /checkout
        role: [customer]
        gate: ""
        reach: "购物车 → 确认订单 → 核身状态区"
        controls: [警告条, 跳转编辑资料按钮]
        displays: [未上传提示（去上传身份证）, 已上传未提交自拍提示（去编辑资料）]
        ops:
          - {type: api, method: GET, path: /users/me}
    api: {method: GET, path: /users/me, params: []}
    rule: "#3004/#3005/#3103：页面不禁用提交按钮（只给警告/提示），但未核身不能下单——提交后由后端 40310 need_identity 拦截（data.reasons ∈ {no_id_photo, not_verified}）；前端以可关闭对话框处理：先 POST /api/user/pending-orders 暂存本次表单，关闭后停留当前页、表单与暂存订单保留；pending_review 可浏览不可下单（下单/发货均须 verified）；状态五态：none / uploaded / rejected / pending_review / verified；#1807：跳转目标为编辑资料提交自拍，非人脸核身"
  - seq: 9
    action: 顾客订单详情页检查核身状态（警告 + 跳转）
    frontend:
      - platform: [weapp, h5]
        page: /order/:id
        role: [customer]
        gate: "订单未发货"
        reach: "我的订单 → 订单详情 → 核身状态区"
        controls: [警告条, 跳转编辑资料按钮]
        displays: [未上传提示, 已上传未提交自拍提示]
        ops:
          - {type: api, method: GET, path: /users/me}
    api: {method: GET, path: /users/me, params: []}
    rule: "订单已发货后不再展示警告（履约已开始）；#1807：跳转目标为编辑资料提交自拍，非人脸核身"
  - seq: 10
    action: 员工待发货订单核身拦截（前端置灰 + 后端强制）
    frontend:
      - platform: [weapp, h5]
        page: /staff/shipping, /orders/:id
        role: [site_admin, site_member]
        gate: "order.status=paid"
        reach: "待发货列表 → 订单详情 → 发货按钮"
        controls: [发货按钮（未核身置灰）, 未核身角标]
        displays: [未核身标记, 置灰发货按钮]
        ops:
          - {type: api, method: GET, path: /orders/:id, params: []}
    api:
      - {method: GET, path: /orders/:id, params: []}
      - {method: PUT, path: /warehouse/orders/:id/shipping, params: [], gate: "id_verify_status=verified，无豁免"}
    rule: "后端强制校验：非 verified 拒绝发货（40002，message=user id verification required）；前端置灰仅为 UX"
  - seq: 11
    action: 核身超时订单自动取消退款（H8，用户决策 2026-08-29：A 超时自动取消，3 天）
    actor: 系统定时任务
    gate: "order.status ∈ {paid, pending_shipment} 且 id_verify_status != verified 且 支付完成 > FACE_VERIFY_TIMEOUT_HOURS(默认72)"
    steps:
      - "扫描满足条件订单"
      - "订单 status → cancelled"
      - "按实付金额发起微信退款（order_refund_records，reason=核身超时自动取消退款）"
      - "乐器 stock_status → available"
      - "⚠️ 必须生成审计日志（强制，禁止静默取消）：order_logs Event=核身超时自动取消 + audit_logs action=auto_cancel_verify_timeout（details 含 trigger/timeout_hours/退款单号）+ 顾客站内通知"
    rule: "幂等：已取消/已退款订单跳过；任何自动取消必须可追溯"
  - seq: 12
    action: 平台员工审核队列 — 根据身份证照填写实名信息（5 项）并通过/驳回（#1807 扩充）
    frontend:
      - platform: [pc]
        page: /face-review
        role: [platform_staff, system_admin]
        gate: "SysPermUserUpdate"
        reach: "平台管理 → 实名审核队列 → 待审核批次"
        controls: [行内唯一开始审核按钮（打开审核对话框，无行内通过/驳回按钮；#3825 第一证件未通过时显示等待文案且无开始审核按钮）, 证件照三张预览, 证件照对照（正面/反面并排、可放大）, 自拍图/视频预览, 姓名一致确认勾选框（默认不勾选）, 真实姓名输入框, 身份证号输入框, 有效期输入框, 签发机关输入框, 住址输入框, 审核对话框通过按钮（未勾选确认时禁用，直接提交通过）, 审核对话框拒绝按钮（叠出驳回对话框）, 驳回对话框（必选类型；仅「其他（见审核备注）」时必填原因；取消只关闭驳回框返回审核对话框）, 驳回类型选择（5 类；#3604 second_doc 仅 2 类）, 确认驳回按钮]
        displays: [认证对象（身份证 / 第二证件所选类型 / 历史未指定类型）, 用户姓名, 提交时间, 待确认姓名, 证件照正反面]
        ops:
          - {type: api, method: GET, path: /admin/face-review/queue}
          - {type: api, method: POST, path: /admin/face-review/:batchId, params: [action, name_matches_id_card, reject_code, real_name, id_card_no, id_card_expire, id_card_authority, id_card_address, reason]}
    api:
      - {method: GET, path: /admin/face-review/queue, params: []}
      - {method: POST, path: /admin/face-review/:batchId, params: [action], gate: "approve（注册核身）必填 name_matches_id_card=true（缺失/false → 40002）+ 未采录时必填 real_name+id_card_no+id_card_expire+id_card_authority+id_card_address（宽松校验：非空即可）；approve（second_doc）不要求姓名确认、不要求 second_doc_type（#3562 用户类型为权威，请求字段接受并忽略）；reject 必选 reject_code（5 值之一，缺失/非法 → 40002）；仅 reject_code=other 时必填 reason（缺失/空白 → 40002）；标准 4 类 reason 选填（空串接受）"}
    rule: "#1807/#3298/#3519: 实名信息（真实姓名/身份证号/有效期/签发机关/住址 5 项）由员工根据身份证照核对填写；**仅姓名+身份证号视为未采录，员工需按证件照补录完整 5 项**（`id_info_collected` 仅在 5 项齐全时为 true）；**姓名必须与身份证一致**，员工需显式勾选确认（默认不勾选、未勾选禁用通过），不一致只能选「姓名与身份证不一致」驳回，不允许未核对即通过；审计记录 name_checked/name_checked_at/name_consistency，驳回记录 reject_code（#3547 另写可选 reject_note 保留员工备注）；顾客可见文案由服务端生成（类型标签+处理指引），如「姓名与身份证不一致：请重新上传本人身份证照片…」；#3547：标准 4 类顾客文案不带「（审核备注：…）」后缀、仅 reject_code=other 追加审核备注；字段边界：审核队列不返回身份证号明文，仅证件照供核对；**#3604 第二证件驳回语义**：`kind=second_doc` 驳回选项仅 `id_photo_unclear`（标签「第二证件照片不清晰或不完整」）与 `other`（「其他（见审核备注）」），顾客可见 `reject_reason`/通知/快照使用第二证件语义（如「第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片」），不含「身份证」文案；**#3828 第二证件通知按类型展示**：审核通过/驳回通知与 `reject_reason` 使用用户所选类型名（`student`/`teacher`/`work`/`other` → 学生证/教职工证/工作证/其他证件，如通知「您的学生证认证已通过」/「您的教职工证审核未通过，请重新提交」、驳回原因「工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片」），不再使用「第二证件」泛称；历史空/未知类型回退「第二证件」且不显示内部英文码；`registration`/`identity` 原口径不变；wire `reject_code` 五值枚举不变（`name_mismatch`/`id_photo_unclear`/`selfie_mismatch`/`id_expired`/`other`）；`registration`/`identity` 保持 5 类与既有身份证/人脸口径不变（如 `id_photo_unclear` → `身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片`）；**#3562/#3603 第二证件复审**：PC 队列最左合并「认证对象」列只读展示（有类型显示所选类型中文标签，历史未指定类型显示「第二证件（未指定类型）」，不阻塞审核；不再有独立「第二证件类型」列/前缀）；通过/驳回弹窗与审核历史只读展示类型（空值「未指定（历史数据）」，`second-doc-history-type` / `second-doc-type-unset`），不提供类型选择控件，介绍信仍退役（40912/40902 no_intro_letter 均不返回）；审核快照在用户类型非空时记录 second_doc_type；**错误信息全局透传**：未知 code 的后端 message 不得被通用 fallback（「数据冲突，请刷新后重试」）遮蔽；**#3825 第二证件审核前置门禁**：第一证件（身份证正/反 + 实名核身）审核通过（`deriveIdVerifyStatus == verified`，即正反面齐全且 `face_verified=true`）是第二证件审核的前置条件——`id_verify_status` 为 none/uploaded/pending_review/rejected 时第二证件不能先审核；PC 第二证件行不渲染「开始审核」按钮，仅显示「等待身份证照审核结果」，通过/驳回接口返回 HTTP 409 + code 40902 + data.reasons=['first_doc_not_approved']（零写入/零审计/零通知）；第一证件通过后第二证件行才出现「开始审核」入口（审核对话框通过/拒绝，拒绝叠出驳回框），审核对话框与叠出的驳回对话框均与**身份证正面**比对（`id_front_photo`，仅正面，不比对反面或其他资料）；存量 pending second_doc 且第一证件未通过的不迁移、不自动驳回、不隐藏，仅显示等待态，第一证件通过后同一 pending 行自动恢复可审核"
---

# P-04 身份证照片全流程管理

## 前置条件
- 系统已运行，media storage 可用
- `users` 表需添加 `id_photo_front`、`id_photo_back`、`id_photo_other` 列
- 腾讯云慧眼 FaceID 已配置（可选，未配置时降级为纯照片模式）

## 流程概览

```
上传端                              消费端
─────                              ─────
注册页 (H5/weapp)                   编辑资料 (H5/weapp)
引导页 (H5 onboarding)          ←   编辑资料 (PC 管理员)
编辑资料 (H5/weapp)                 发货/收货 (PC 员工)
用户管理 (PC 管理员)                 维修工单详情 (移动端员工)
```

## 数据模型变更

### users 表新增列
```sql
ALTER TABLE users ADD COLUMN id_photo_front  VARCHAR(500);
ALTER TABLE users ADD COLUMN id_photo_back   VARCHAR(500);
ALTER TABLE users ADD COLUMN id_photo_other  VARCHAR(500);  -- #1787 第三张照片
ALTER TABLE users ADD COLUMN id_photo_other_type VARCHAR(50); -- #1807 第三证件类型（#3162 起历史只读，不再写入）
ALTER TABLE users ADD COLUMN real_name       VARCHAR(100);  -- #1787 实名姓名（#1807 起由员工审核填写）
ALTER TABLE users ADD COLUMN id_card_no      VARCHAR(20);   -- #1787 身份证号（明文，#1807 起由员工审核填写）
ALTER TABLE users ADD COLUMN id_card_expire  VARCHAR(20);   -- #1807 身份证有效期（YYYY-MM-DD 或「长期」，员工审核填写）
ALTER TABLE users ADD COLUMN id_card_authority VARCHAR(100); -- #1807 签发机关（员工审核填写）
ALTER TABLE users ADD COLUMN id_card_address VARCHAR(200);  -- #1807 证件住址（员工审核填写）
ALTER TABLE users ADD COLUMN face_verified   BOOLEAN DEFAULT FALSE;  -- #1787 人脸识别是否通过
ALTER TABLE users ADD COLUMN face_verified_at TIMESTAMPTZ;  -- #1787 人脸识别通过时间
```

### API 端点

| 方法 | 路径 | 用途 | 权限 |
|------|------|------|------|
| POST | `/api/user/id-photo` | 上传（FormData: file + side=front\|back\|other） | 已登录用户 |
| GET | `/api/user/id-photos` | 获取自己的三张照片 URL | 已登录用户 |
| DELETE | `/api/user/id-photo?side=front\|back\|other` | 删除自己的一面 | 已登录用户 |
| GET | `/api/user/:userId/id-photos` | 员工查看用户的身份证 | STAFF + tenant 隔离 |
| POST | `/api/admin/user-management/:id/id-photo` | 管理员替用户上传 | namespace_admin |
| DELETE | `/api/admin/user-management/:id/id-photo?side=front\|back\|other` | 管理员替用户删除 | namespace_admin |
| POST | `/api/auth/registration-sessions/:id/id-photo` | 注册阶段上传（会话级匿名端点） | 无需认证 |
| POST | `/api/user/face-verify/token` | 获取腾讯云慧眼核身 Token | 已登录用户 |
| POST | `/api/user/face-verify/result` | 轮询核身结果 | 已登录用户 |

### 存储路径
- 文件存储: `id_photos/{userID}_{timestamp}.{ext}`（media storage）
- 列值: storage_key（如 `id_photos/abc123_1691234567890.jpg`）
- 前端访问: 通过 `MediaStorage.GetURL()` 获取签名/公开 URL

## 关键规则

### 审核提示（#2044）

- 注册页（H5 `Register.jsx` / weapp `ProfileComplete.jsx`）证件上传区下方必须展示提示：
  「实名信息将由平台审核；完成微信核身的可即时生效，人工审核约需 1-2 个工作日，结果将通过**系统消息**通知您」（#2112：兼顾微信自动核身即时路径）
- 目的：避免用户上传后不知需审核/不知何时完成实名

### 编辑资料页实名提示（#2103 优化口径）

- **醒目**：未完成/未通过/审核中 三个警告态标题统一**红色**（`#dc2626`，粗体 700），底卡淡黄保留
- **分行**：提示区所有文本 `display:'block'`（H5 Taro shim 的 `<Text>`→inline span，不块级化会并作一行）
- **动作 CTA**：去上传身份证 / 发起人脸识别 → 实心按钮（`#fde68a` 底、`#92400e` 粗体、全宽 36 高）+ 文案尾部 `👉`
- **返回即刷新**：`EditProfile` 以 `useDidShow` + 挂载双触发重取（人脸核验页返回后即呈「审核中」，无需退出重进；#2095 同款模式）

### 自动核身（E证通，weapp，#2109）

- **入口**：weapp `FaceVerify` 页「微信自动核身（腾讯云）」区块（仅小程序端；H5 不显示，走人工通道）
- **流程**：填 姓名+身份证号（已有实名信息自动预填）→ 点「发起微信核身」→ `POST /user/face-verify/token` 取 EidToken → `startEid`（**必须按钮点击**）跳「eID 数字身份」小程序（AppID `wx0e2cb0b052a91c92`）→ 完成回调 → `POST /user/face-verify/result` → `passed=true` → 状态即时「已认证」
- **失败分支**（#3065）：平台拦截/跳转失败（如「由于小程序违规，该功能暂时无法使用」）→ 文案**区分取消与失败**（用户取消仍提示「已取消核身」）→ 页面展示「改走人工通道」→ 手动采集（自拍/视频 → `POST /api/user/face-capture`）+ 人工审核（1–2 个工作日）；默认仍仅显示自动通道，失败后才出现兜底入口
- **失败/取消**：toast 提示，可重试；服务端未配置（40012）→ 隐藏自动区块，人工通道兜底
- **前置**：微信后台 request 合法域名含 `eid.faceid.qq.com`；调试用微信开发者工具「预览」模式（勿用真机调试）
- **后端环境**：`TENCENTCLOUD_SECRET_ID/KEY` + `EID_MERCHANT_ID` + `FACE_VERIFY_PROVIDER=eid`

### 上传规则
- 仅接受 JPEG、PNG、WebP
- 单张 ≤ 5MB
- **前置规则（#2037/R1，前端拦截见 #3160）**：`other`（第二证件）的提交以 `front`/`back` **均已上传**为前提；未提供身份证照时**不得提交第二证件**（后端拒绝 + 前端引导）。前端在编辑资料页 `gateSecondDoc` **先行拦截，不发请求**（提示「请先上传身份证正反面，再上传第二证件」）；#3823：编辑资料页该前置仅保留身份证正反面判断，第二证件类型改为在保存/上传前校验（允许先选图本地预览、不丢图），注册页仍保留选择前类型门禁；后端 `40902` 仍是权威。
- **一致性规则（#2037/R2）**：第二证件照须与身份证照**对照一致**——列为员工审核（实名队列 / 第二证件复审）的**评审项**；自动校验暂缺（长期目标，本期人工）
- **第二证件类型必选（#3562 恢复，取代 #3162 类型退役口径）**：第二证件枚举 `student | teacher | work | other`（学生证/教职工证/工作证/其他）；介绍信仍维持 #3162 退役
  - 写入：注册页（H5 Register / weapp ProfileComplete）与编辑资料页提交/上传/保存前必须已选类型；#3823：编辑资料允许先选图后选类型（本地预览、选类型后自动上传），注册页维持选择前类型门禁；类型随上传/注册完成写入 `users.id_photo_other_type`；替换/重提同步更新类型、重置 `id_photo_other_verified=false` 并重新进入 `second_doc` 复审；删除第二证件保留用户所选类型（`id_photo_other_type`），重选/重进页面 Picker 保持原选择；`PUT /api/users/me` 未认证时更新类型（无照片时也可保存合法类型），已认证改类型 `40903`
  - 校验：`side=other` 缺类型/非法类型 → `40002`（先于文件保存，零副作用），旧客户端不传类型同样拒绝；`PUT /api/users/me` 已有第二证件照时清空类型 → `40002`
  - 历史兼容：历史无类型数据只读可读（PC 显示「未指定（历史数据）」、审核 approve 不阻塞）；介绍信 `intro_letter_url` 仍接受并忽略（不落库、不返回 `40902 no_intro_letter` / `40912`）
  - 已退役表述（保留追溯）：~~`student` 且未传介绍信 → `40902` + `data.reasons=["no_intro_letter"]`~~、~~员工指定 `student` 而用户无介绍信 → `40912`~~、~~介绍信经 `POST /api/upload` 落 `users.intro_letter_url`~~
- front/back 可独立上传（须同时具备才允许 other）
- 上传覆盖：新上传自动替换对应面（覆盖旧文件 + 更新列值）
- 上传后立即持久化 URL 到对应 DB 列

### 上传失败与重试口径（#3007）

> 来源：#2978「证件照上传静默失败」——真机选图后网络层零请求、页面无任何提示，用户却看到「保存成功」。

- **注册期真实链路（勿混端点）**：注册页证件照走 `POST /api/auth/registration-sessions/:id/id-photo`（**会话级匿名端点**，前端 `IdPhotoUploader` 的 `defer` + `uploadPending(sid)`），**不是** `/api/user/id-photo`；会话转正（注册完成）后才回填 `users.id_photo_front/back/other`。因此排查「没有请求」必须同时检索 `registration-sessions` / `id-photo` / `face-capture` 与 `GET /api/users/me`，只 grep `/api/user/id-photo` 会漏掉注册期上传。
- **失败必须显式**：`chooseImage` / `chooseMedia` 失败（取消、权限拒绝、其他）→ 一律显示**中文原因** toast，禁止空 `catch` 静默吞掉；`uploadFile` 失败 → 显示中文原因（登录态失效 / 网络 / 服务端文案），**不得**把失败当成「未选图（skip）」。失败时不得调用 `onChange`（父组件状态不得记为已上传）。
- **文案优先级的执行顺序（#3160）**：非 2xx 响应必须**先解析响应体**（weapp `JSON.parse(resp.data)`、H5 `await resp.json()`），再判定失败；服务端 CJK `message` **原样展示**（如「请先上传身份证正反面，再提交第二证件」），已知 ASCII message 走 `errorMessages` 码表，只有响应体缺失/非 JSON 或网络层失败才用通用中文兜底。**ASCII 原始错误**（`Failed to fetch` / `NetworkError` / 裸 `upload failed`）**不得外溢**给用户。禁止按错误码白名单硬映射固定文案（同一 `40002`/`40902` 承载多种语义）。
- **编辑资料保存门禁**：已选图但上传未成功时点「保存」→ **阻断保存**并提示「证件照上传未成功（身份证正面/反面/第二证件），请重新上传后再保存」，不得出现「保存成功」；上传进行中 → 提示「证件照正在上传，请稍候再保存」。避免「保存成功但 DB 无证件照」的假成功。
- **成功可核验**：用户主动上传成功后 `users.id_photo_front/back/other` 非空；人脸素材提交成功后 `id_verify_status=pending_review`（注册期以「会话转正后回填」为准）。

### 查看规则
- 顾客只能查看/替换/删除自己的身份证
- 员工（site_admin/site_member/repair_technician）可查看所辖用户身份证（tenant 隔离）
- PC 管理员（namespace_admin）可查看和替换任意用户身份证
- 无身份证时显示「未上传」占位，不显示空白或错误
- **删除规则（#3160/#3561）**：删除证件照必须**二次确认**（文案 owner = `docs/spec/ui/ui.md` §2.25，按认证/审核状态分档）；取消时零副作用（不发 `DELETE`）。**#3561 在租拦截**：`GET /api/users/me` 的 `has_unreturned_rental=true`（订单状态 `in_lease` / `returning` / `expired`）时点击删除只提示「您有乐器未归还，不允许删除」，不弹确认、不发 `DELETE`、保留预览；后端所有删除/清空入口同样返回 `409` + `40900` + 同一文案并零副作用。**#3561 分档确认**：身份证已认证 / 第二证件已认证 →「删除后您将无法租赁乐器，确认吧？」；身份证未认证/上传/待审/驳回 →「删除后您提交的身份证认证申请将自动作废，是否确认？」；第二证件非 approved（pending）→「删除后您提交的第二证件认证申请将自动作废，是否确认？」。**删除即撤回/重置**：删除身份证任一面（即使只删正面或反面）撤回 pending `registration`/`identity` 申请并重置 `face_verified`/method/at；第二证件 pending 删除同事务作废 pending `second_doc` 并重置 `id_photo_other_verified=false`（不影响 `face_verified`），**保留用户所选 `id_photo_other_type`（#3823）**；删除成功后刷新 `/api/users/me`，UI 同步 `none`/未认证状态且 Picker 保持原类型；纯本地待上传预览（未上传）点 ✕ 仅清本地预览，不发 `DELETE`（#3823）。**删除失败**（非 `20000` 或网络错误）时照片**不得消失**、`onChange`/`onClear`/上传态均不变，并给出中文原因（含服务端 409 文案）；仅 `code === 20000` 才清空预览，且清空后必须清除该槽的上传失败态（否则保存门禁永久阻断）。
- **用户详情补录（#3519）**：已核身缺字段可补录 3 项（有效期/签发机关/住址，姓名/证号锁定），保存后补齐；补齐后历史快照展示回退补齐（快照缺字段回退 users 当前值，仅展示不回写）；已核身且 5 项完整只读。

### 人脸识别核身规则（#1787，#1807 修订）

> #1807 调整：**实名信息（真实姓名/身份证号）不由顾客输入**，改为员工在人工审核流程根据身份证照核对填写。#1811 调整：编辑资料页按 `id_verify_status` 细分文案，「发起人脸识别」链接始终可见（按状态显示不同引导）。

- **实名信息填写方**：平台员工（人工审核时填写，见人工审核流程）——顾客端不再提供 real_name/id_card_no 输入框
- **通过后**：`users.face_verified = true, face_verified_at = now(), real_name, id_card_no`（员工填写值），编辑资料页显示「已实名」绿标（姓名 + 掩码身份证）
- **身份证号存储**：明文（腾讯云 API 需原文）；GET /users/me 返回掩码 `110***********1234`
- **人脸识别入口**（#1811）：编辑资料页实名认证模块按状态显示文案与链接：`none`→「请先在上方上传身份证照片」（无链接）；`uploaded`/`rejected`→「发起人脸识别」链接进入人脸识别页；`pending_review`→黄色审核中提示；`verified`→绿色已认证
- **H5 返回/提交后历史栈（#3879）**：`/profile/edit → /face-verify → 提交成功 → 返回` 落在 `/profile/edit` 或 `/profile`，继续后退不再回到 `/face-verify`（提交成功与离开入口统一 `replace`）；有上级时返回按钮走 `navigate(-1)`，直接打开 `/face-verify` 时 fallback `replace` 到 `/profile/edit`；weapp 现有 `navigateBack`/`reLaunch` 导航语义不回归

### 配置降级与人工审核兜底（#1787 补充设计）

> **#1807 阶段1 决策（2026-08-31）**：自动核身采用 **腾讯云 E证通**（跳转官方「e证通」小程序核身，公安权威库比对）。E证通商户 ID `00EI2608281323113956` + CA 已通过；服务端调用需 API 密钥（CAM `TENCENTCLOUD_SECRET_ID/KEY`，同一密钥复用 OCR）。启用开关：`FACE_VERIFY_PROVIDER=eid`（或 `faceid` 慧眼站内插件模式），**默认 `manual`（人工审核）**。身份信息来源：**OCR 预填 + 顾客确认**（复用 idcard_ocr_real.go，需开通腾讯云「文字识别」产品）。E证通 client 手写（腾讯云未发布 eid 拆分 SDK 包），复用 common.Client TC3 签名（services/tencentcloud/eid_real.go）。

**原则：腾讯云配置未就位不阻塞注册/测试；采集与存储始终可用。**

| 能力 | 有配置（腾讯云） | 无配置（降级） |
|------|-----------------|----------------|
| 证件照上传（三张） | ✅ | ✅ |
| 自拍采集界面（图+视频） | ✅ | ✅（小程序相机组件，采集照常） |
| 自拍数据存储 `face_captures/{userID}/` | ✅ 审核完成后删除（零宽限期，未审核期间保留且 GC 豁免；#3827） | ✅ 同左 |
| 身份证信息提取（OCR，#1782） | ✅（腾讯云 OCR） | ❌ 跳过（人工看照片） |
| 生物特征比对（人脸） | ✅（E证通跳转 / 慧眼 FaceID） | ❌ 跳过 → **人工审核** |
| 核身确认 | 自动（method=tencent） | 人工（method=manual） |

**人工审核流程**（#1807 修订：员工填写 5 项实名信息）：
1. 顾客提交自拍 → `uploaded → pending_review`（新增待审核态）
2. PC「实名审核队列」（**平台员工/系统管理员**，SysPerm user 类权限，非 org 隔离）：查看证件照三张 + 自拍图/视频
3. **员工根据身份证照核对填写 真实姓名 + 身份证号 + 身份证有效期 + 签发机关 + 住址**（宽松校验：非空即可；有效期 `YYYY-MM-DD` 或「长期」；OCR 可用时预填辅助）→ 通过（approve 必填 5 项）；驳回（reject 必填原因）→ 顾客重新采集。**#3519：仅姓名+身份证号视为未采录**（自动核身 token 预写姓名+证号留下的半采录），队列 `id_info_collected=false`，员工需按证件照补录完整 5 项后通过
4. 通过 → `verified`（method=manual）+ 5 项实名信息一并落库（审批快照同步写入完整 5 项）；驳回 → `rejected` + 原因
5. 自动比对（tencent）失败**不自动降级**人工——慧眼失败 ≠ 自拍无效，由顾客重新发起

**客户（商户）需完成的外部配置**（未完成时功能自动降级，不阻塞）：
1. 腾讯云控制台：注册账号 → 实名认证（企业）→ 开通「人脸核身」服务（按次计费）→ 创建 API 密钥（SecretId/SecretKey）
2. 开通「文字识别 OCR」（#1782 身份证信息提取用，可选）
3. 微信小程序后台：添加「慧眼人脸核身」插件（需企业主体，审核 1-3 工作日）
4. `.env` 配置 `TENCENTCLOUD_SECRET_ID` / `TENCENTCLOUD_SECRET_KEY` / `TENCENTCLOUD_FACEID_REGION`（三环境各一份）

### 核身状态派生与消费（#1787 补充设计）

**五态状态机**（后端提供 `id_verify_status`，前端禁止自行推导）：

```
none（未上传证件照）
  → uploaded（证件照已传，未提交自拍）
  → pending_review（已提交自拍，待人工审核）← 人工兜底引入的状态
  → verified（核身通过）
  → rejected（审核驳回，可重新采集提交）→ 回到 pending_review
```

| 状态 | 判定 | 顾客端展示 | 员工端 |
|------|------|-----------|--------|
| `none` | 未认证（`face_verified=false`）且身份证 front/back 任一缺失（front/back 任一缺失；#3517/#3827：`face_verified=true` 优先 `verified`，真实驳回保留 `rejected`） | 编辑资料页缺正反面时显示置灰占位「上传身份证正反面后开启实名认证」，**无自指「去上传身份证」按钮 / 无可点 CTA**（#3486） | 待发货列表角标「未核身」 |
| `uploaded` | 有照片未提交自拍 | 正反面齐（或首帧空值）显示「身份证照片已上传 / 待完成人脸识别」（琥珀色，非红）+ CTA「发起人脸识别」→ 人脸识别页（weapp 全屏 Camera 引导采集 / H5 卡片式上传）；不得出现「审核未通过」/「重新发起」 | 角标「未核身」+ 发货按钮置灰 |
| `pending_review` | 自拍已提交，审核中 | 琥珀色标题「⏳ 实名认证待审核」+ 审核中说明（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）；常规**无 CTA**，不显示「审核未通过」/「重新发起」；当后端存在未完成批次（`latest_batch.status=pending && has_image=true && has_video=false`）时显示「查看实名认证进度」入口（`edit-face-verify-resume-cta`）进入核身页继续上传视频/重新采集/仅提交照片，不自动跳转（#3605） | 角标「审核中」（发货按钮置灰） |
| `verified` | 审核/比对通过 | 无警告 | 正常发货 |
| `rejected` | 审核驳回 | 红色标题「⚠️ 审核未通过」+「驳回原因：<id_verify_reject_reason>」（空时回落「请重新发起人脸识别」）+ CTA「发起人脸识别」；与待审核明确区分 | 角标「未核身」+ 发货按钮置灰 |

**证件照上传/删除后刷新与核身页断网文案（#3486）**：

- 上传/删除正反面成功后服务端立即持久化（无需额外点「保存」），编辑资料页同页重取 `GET /api/users/me` 刷新 `id_verify_status` + `id_verify_reject_reason`（离开再回来照片仍在；正反面齐后立即出现对应状态与核身入口）；上传成功后页面显示「证件照已保存」状态提示，且该局部刷新不得覆盖用户未保存的姓名/昵称/手机号/邮箱输入。
- 核身页取数失败（`/api/users/me` 失败 / 证件照状态 `unknown`）显示「加载失败，请稍后重试」，**文案与重试入口分行**，重试入口点击后恢复真实状态；不得把失败态伪装为「没上传证件照」。

**上传离开与恢复（#3491）**：

- 上传中用户可离开/取消：weapp 显示「可离开本页」文案与「取消上传并返回」；H5 显示「正在上传，可离开本页；返回后可查看上传状态」与「取消上传」（取消后提示「已取消上传，可重试」）。取消/卸载只 abort 本地上传并保留本地恢复标记 `face_capture_upload_resume_v1`（`{ videoPath, startedAt }`；H5 `videoPath` 为空），不承诺离开后继续后台上传。
- 返回/切回前台（platform `useDidShow`）重新查询 `GET /api/users/me` 与 `GET /api/user/face-capture/status`；批次素材完整度唯一来源为后端 `latest_batch.has_image` / `has_video`（由 `media_assets` 中 `source_type=face_capture` + `source_id=batch_id` 的 `file_type` 派生）。
- `pending_review` + 后端批次 `pending` + `has_image=true` + `has_video=false` → 显示恢复面板「实名认证上传未完成」（面板可见性仅由后端完整度决定，不要求本地 marker）；可「继续上传视频」（仅 weapp 有可用临时视频路径时，带 `batch_id` 追加既有批次）、「重新采集」或「仅提交照片」；marker 缺失或路径为空时仍显示面板并显式提示「原视频临时文件已失效，请重新采集视频或仅提交照片。」，隐藏「继续上传视频」、保留「重新采集」「仅提交照片」；点「仅提交照片」后本次会话关闭面板（`resumeDismissed`）；`has_video=true` 不显示面板（#3605）。
- 编辑资料页 `pending_review` 且存在上述不完整批次时，提供「查看实名认证进度」入口进入核身页恢复面板（常规 pending 与查询失败/无批次不显示入口，不自动跳转；#3605）。
- 状态查询失败 / `has_image`/`has_video` 缺失或非布尔 → 显示「上传状态查询失败，请重试」+ 重试入口，不显示恢复面板、不猜测完成；`latest_batch` 缺省视为无批次并清除陈旧 marker。
- H5 `video_saved=false`：持久展示「视频保存失败，仅照片已提交」+「重试视频」（仅 video + batch_id 追加）或「仅提交照片」，不得静默成功。五态派生 / 审核队列 / `second_doc` 排除口径不变。

**证件照上传中/失败入口门禁与离页恢复（#3531）**：

- 入口门禁：任意证件照槽位上传中或存在失败未重试时，编辑资料页「发起人脸识别」CTA 置灰弱化且点击不跳转（上传中提示「证件照正在上传，请稍候」，失败提示「证件照上传未成功（…），请重新上传后再发起人脸识别」）；仅上传成功且无失败时可跳转。
- 持久提示：证件照区显示「证件照正在上传，请稍候」（`edit-id-photo-uploading`）与「证件照上传未成功（{names}），请重新上传后再保存（{reason}）」（`edit-id-photo-upload-failed`，无原因时省略括号段）；重试成功后失败态清除并恢复「证件照已保存」。
- 离页恢复：模块级上传态 store 保留上传中/失败/已保存状态，离开编辑资料页再返回时恢复提示与 CTA 门禁；上传完成返回后刷新照片 URL 与 `id_verify_status`；不持久化到 localStorage，整页刷新/杀进程后以 `GET /api/users/me` 服务端状态为准。
- 边界：#3491 覆盖人脸视频/自拍上传离页恢复/进度/取消；本小节省略该范围，仅覆盖证件照上传与「发起人脸识别」入口交互。

**批次 kind 与五态的关系（#3314）**：`face_capture_batches.kind` 有两类——`registration`（人脸/自拍批次）与 `second_doc`（第二证件复审批次，注册时上传第二证件后由 `ensureSecondDocBatch` 自动创建）。**`second_doc` 批次不参与本表派生**：五态只由「最新人脸批次」决定；第二证件状态另由 `users.id_photo_other_verified` 承载（审批通过不写 `face_verified`）。因此「只上传了证件照（含第二证件）、从未做人脸采集」的用户必须是 `uploaded`，不得因第二证件待审被派生为 `pending_review`。同理，下单门槛的「实名认证审核中，请等待审核通过后再下单」（`40310`）只由**人脸**批次的 `pending` 触发；`GET /api/user/face-capture/status` 的 `latest_batch` 也只返回人脸批次（详见 `docs/spec/api/api.md`）。

**审核角色**：平台员工 + 系统管理员（SysPerm user 类权限，如 `SysPermUserUpdate`）——商户侧员工无权审核（用户对商户不可见，架构约束）。平台员工由 `PLATFORM_ROOT_ORG_ID`（env）标识，`GetBusinessRole` 在 merchant_admin 判定前分支识别。

**核身来源标记**：`face_verified=true` 时同时记录 `face_verify_method`（`tencent`=自动比对 / `manual`=人工审核）与 `face_verified_at`；信息变更（real_name/id_card_no）重置验证并清除来源标记，**同时作废该用户非 `second_doc` 的 pending 人脸批次**（rejected, reason="身份信息已变更，请重新采集"，`second_doc` pending 保留；#3517）——防止审核基于旧身份信息提交的批次。

**信息变更判定（#1807 修订）**：仅当提交值与现值**实际不同**才视为身份变更（`identityChanged` 做值比较）——顾客编辑资料（EditProfile）会原样重提交已上传的 `id_photo_front/back`，若按"字段存在"判定会误作废 pending 批次（真实事故：顾客提交自拍后再次保存资料 → 批次被作废 → 审核队列空）。同值重提交：保留 face_verified、保留 pending 批次。

**核身采集入口**（#1811 修订）：
- 「发起人脸识别」：上传成功且无失败时始终可用——编辑资料页按 `id_verify_status` 显示链接（uploaded/rejected 态可点击），进入人脸识别页；证件照上传中提示「证件照正在上传，请稍候」并阻断跳转，上传失败未重试提示「证件照上传未成功（…），请重新上传后再发起人脸识别」并阻断跳转
- 人脸识别页（weapp）：全屏 Camera 前摄预览 + 快门（拍照帧 → 过渡界面[确认照片 + 重新拍摄/继续录视频] → 录像 5s → 最后 2s 随机动作引导 → 停止）→ 分离上传 → 自动返回编辑资料页
- 人脸识别页（H5）：卡片式上传（FaceCaptureUploader，自拍照片 + 动态视频，下期统一为前摄引导）

**隐私声明**（注册/核身页明示）：自拍数据用途（实名核身）+ 存储期限（**审核完成后删除，零宽限期**；未审核期间保留，见 #3827）+ 隐私政策链接；生物特征数据合规留存（审核结论/摘要元数据长期保留，原始照片/视频不长期保留）。

**采集界面一致性**：无论腾讯云是否配置，顾客端核身页均出现自拍采集界面（#1811：weapp 全屏 Camera 前摄引导 + 快门拍照录像；H5 卡片式上传，自拍照片 + 可选视频）；weapp 在拍照与录像之间新增过渡界面（确认照片 + 点击继续），录像阶段随机提示 1 个动作（眨眨眼/左右转头/张嘴/微笑）；自拍数据上传至 `face_captures/{userID}/`（**未审核期间保留且 GC 豁免；审核完成（通过或驳回）后立即删除，#3827**），配置缺失时采集照常进行，仅跳过自动比对。

**动作池与随机规则**（#1815）：
- weapp 人脸核身采集使用随机动作提示替代固定眨眼引导，用于活体防伪（防录制固定眨眼视频绕过检测）
- 动作池：`请眨眨眼` / `请左右转头` / `请张嘴` / `请微笑`
- 随机逻辑：用户点击「继续录视频」开始录像时，从前端动作池随机抽取 1 项，存入当前采集会话状态
- 提示时机：录像最后 2s 显示随机抽中的动作文案（替代原固定「请眨眨眼」）
- 范围：仅 weapp 全屏模式；H5 卡片式上传不涉及（自带用户控制节点）

**人工审核流程**（腾讯云未配置或自动比对兜底，#1807 修订）：
1. 顾客提交自拍 → 状态 `uploaded → pending_review`
2. **平台员工/系统管理员**（PC「实名审核队列」，SysPerm user 类权限）查看证件照三张 + 自拍图/视频
3. **员工根据身份证照填写 5 项实名信息**（real_name + id_card_no + id_card_expire + id_card_authority + id_card_address，approve 必填，宽松校验）→ 通过 → `verified`（method=manual）+ 实名信息落库；驳回 → `rejected` + 原因，顾客重新采集
4. 自动比对失败不自动降级人工（慧眼失败 ≠ 自拍无效，由顾客重新发起）
5. 审核动作双写留痕：`face_capture_batches.reviewed_by/at` + `audit_logs`（action=face_review_approve/reject）

**订单接口买家核身状态边界**：`GET /orders/:id` / 员工订单列表仅返回买家 `id_verify_status`（聚合状态，角标/校验数据源）；**禁止返回** real_name/id_card_no/证件照/自拍素材——用户对商户不可见原则。

**消费点规则**：
1. **订单确认页（/checkout）**：`none/uploaded/rejected` → 警告条 + 「去核身」跳转按钮；`pending_review` → 审核中提示按 `docs/spec/ui/ui.md` §2.6.2b 呈现（「实名认证审核中」）。**页面不禁用提交按钮**（≠ 下单可成功）：未核身时提交被**后端 `40310 need_identity`** 拦截（`data.reasons ∈ {no_id_photo, not_verified}`），前端以**可关闭对话框**处理（原因 + 「去实名认证」+ 先 `POST /api/user/pending-orders` 暂存本次表单），关闭后停留当前页、表单与**暂存订单**保留（`docs/spec/ui/ui.md` §2.6.2a-1「下单/支付拦截口径」、`docs/spec/api/api.md` 40310）。`pending_review` **可浏览不可下单**，下单/发货均须 `verified`
2. **订单详情页（/order/:id）**：订单未发货时同警告；已发货后不再展示（履约已开始）
3. **员工发货（PUT /warehouse/orders/:id/shipping）**：**后端强制校验** `id_verify_status=verified` → 否则拒绝（错误码 40002，message=`user id verification required`，前端映射「用户未完成实名核身，请联系平台运营完成审核」）；前端按钮置灰仅为 UX，不能替代后端校验；**无豁免**（无存量真实用户，全量强制）
4. **待发货列表**：非 verified 订单显示角标（未核身/审核中），便于员工识别
5. **错误展示**：员工 weapp/H5 发货页（ShippingInterface）点击发货被拒 → toast/弹窗展示后端 40002 错误信息（**非静默**）；员工端不展示买家敏感字段（仅聚合状态）

### 注册阶段照片上传（#1787）
- weapp 注册页使用会话级匿名端点 `POST /auth/registration-sessions/:id/id-photo`
- H5 注册页使用已登录端点 `POST /user/id-photo`
- 注册完成时 `completeRegistrationFromSession` 自动将 form_data.id_photos 转移到 users 表

## 全局审计：所有需修改的页面

| # | 平台 | 页面 | 角色 | 动作 | 当前状态 |
|---|------|------|------|------|:---:|
| 1 | H5 | `/register` | guest | 注册时上传（3 张） | **已实现** |
| 2 | H5 | `/onboarding` | customer | 登录后上传 | 上传可用但**不持久化** |
| 3 | weapp | `/pages-weapp/profile-complete/index` | guest | 注册时上传（3 张 + 会话端点） | **已实现** |
| 4 | H5 | `/profile/edit` | customer | 查看+替换+删除（3 张；#3562 第二证件类型必选）；实名信息员工审核填写 | **已实现** |
| 5 | weapp | `/pages-weapp/profile/edit/index` | customer | 查看+替换+删除（3 张；#3562 第二证件类型必选）；实名信息员工审核填写 | **已实现** |
| 6 | PC | `/system/user-management` | namespace_admin | 查看+替换+删除 | **缺失**（P-02 已建页但无此区域） |
| 7 | PC | `/orders/:id` | site_admin/member | 发货/收货时查看 | **缺失** |
| 8 | H5 | `/repair-request` | staff | 操作时查看 | **缺失** |
| 9 | weapp | `/repair-request` | staff | 操作时查看 | **缺失** |
| 10 | weapp+h5 | `/checkout` | customer | 核身警告/提示 + 跳转；提交由后端 40310 拦截（可关闭对话框 + 暂存订单） | **已实现**（#1787/#1807） |
| 11 | weapp+h5 | `/order/:id` | customer | 订单详情核身警告 + 跳转 | **已实现**（#1787/#1807） |
| 12 | weapp+h5 | `/staff/shipping` | site_admin/member | 发货按钮置灰 + 后端强制校验 | **已实现**（#1787） |
| 13 | PC | `/face-review` | 平台员工/系统管理员 | 审核队列：查看证件照+自拍 → **填写 real_name/id_card_no** → 通过/驳回 | **已实现**（#1793/#1807） |

## 验收
- Go test: POST id-photo → DB 列值非空，GET id-photos → 返回 URL，DELETE → 列值清空
- Go test: face-verify token/result → 40012 (未配置) / 20000 (通过/失败)
- checklist-verify.py: P-04 displays 与 GET /users/me、GET /user/:userId/id-photos 响应交叉验证
- 端到端: 注册上传 → 编辑资料可见 → 替换 → 编辑资料更新 → 删除 → 编辑资料显示未上传
- weapp 人脸核身采集流程：拍照后出现过渡界面（确认照片 + 重新拍摄/继续录视频）；「继续录视频」后录像 5s + 最后 2s 随机动作提示
- weapp 连续多次采集应观察到不同动作提示（随机性可被观察）
- weapp 重拍路径：照片不满意可重拍，不残留旧照片（photoPathRef 清空）
- weapp 「继续录视频」前无录像启动（无后台录音）
- weapp 提交后审核队列（PC「实名审核队列」）应能看到**自拍图 + 视频**两项素材（非仅图片）——分离上传两步均成功：image 建批次 + video 按 batch_id 追加（#1815 后曾因 `stopRecord` 读错字段 `tempFilePath`→`tempVideoPath` 导致视频静默丢失，仅图片上传，人工测试才暴露）

## 关联 Issue
- 后端数据层 (DB + API)：[tuneloop#1598](https://github.com/HiJohns/tuneloop/issues/1598)
- 前端全平台接入：[tuneloop#1599](https://github.com/HiJohns/tuneloop/issues/1599)
- H5 注册页（含身份证上传入口）：[tuneloop#1597](https://github.com/HiJohns/tuneloop/issues/1597)
- 身份证三处上传 + 人脸识别核身：[tuneloop#1787](https://github.com/HiJohns/tuneloop/issues/1787)

## 已知缺口
- 未定义身份证过期/重新认证机制（首次上传即永久有效）——#1807 起记录有效期 id_card_expire（员工填写），到期提醒/重认证机制未定义
- 未定义 OCR 自动识别（身份信息全靠人工查看）→ #1782 已 accepted
- 未定义存储清理策略（旧文件被替换后残留于 media storage）——#3827 仅覆盖**审核完成后**的身份媒体主动删除；替换/删除旧文件的孤儿回收仍由既有媒体登记/GC 机制承担（存量历史审核完成数据不回溯，见下）

## 审核完成后媒体删除（#3827，Owner 2026-12-30 规则变更）

> **规则变更**：此前提到的「长期保存/GC 豁免」仅适用于**未审核（pending）**期间。审核完成后（approve 或 reject 结果提交）立即删除实名认证上传的照片与视频。**零宽限期**，无申诉保留窗口/延期删除；本规则取代旧文档中「审核后仍长期保留」的表述。**存量不回溯**：本规则只对部署后新完成的审核生效；部署前已审核完成的历史媒体不回溯清理（需 Owner 另行授权与执行计划）。

- **删除时机**：`POST /api/admin/face-review/:batchId` 的 approve/reject 在审核结果落库的同一 DB 事务中完成媒体列清空、`media_assets` 登记删除与清理任务写入；事务提交后同步尝试物理删除。零宽限期（`grace_days=0`）。
- **删除范围（按 `face_capture_batches.kind`）**：
  - `registration` / `identity` / 空或未知（primary）：清空 `users.id_photo_front`、`users.id_photo_back`，删除该用户 `face_capture_batches.id` 关联的 `media_assets(source_type='face_capture')` 对象与该用户前缀 `face_captures/{userID}/` 下的对象；不触碰 `id_photo_other`。**#3825 保留例外（D17）**：primary approve 且用户存在未认证的第二证件（`id_photo_other` 非空且 `id_photo_other_verified=false`，含已有 pending `second_doc` 或本次 approve 后补建）时，**保留 `users.id_photo_front` 及其存储文件与 `media_assets(source_type='id_photo')` 登记**，仅清空/删除 `id_photo_back` 与 `face_captures/` 自拍素材；无第二证件待审时仍按 #3827 立即清理正反面；primary reject 无条件清理正反面（不保留）。
  - `second_doc`：清空 `users.id_photo_other` 并删除对应 `media_assets(source_type='id_photo')` 对象；**#3825（D17）第二证件审核完成（approve 或 reject）一并清理保留的 `users.id_photo_front`**（清列、删除其存储文件与 `media_assets` 登记，`media_purge.media` 摘要含 `id_photo_other` + 保留的 `id_photo_front`，不含原始 key）；`id_photo_back` 不主动触碰，`face_captures/` 不触碰；删除第二证件（`side=other`）且用户 `face_verified=true` 时同步清空并删除保留的 `id_photo_front`（未认证用户不清理其正反面）。
- **保留元数据**：审核结论、批次状态/审核人/时间、驳回原因/驳回类型、实名 5 项、`id_photo_other_verified` / `id_photo_other_type`（second_doc approve/reject 保留用户类型）、实名五态与第二证件状态派生结果保留；媒体仅保留摘要 `{source_type, file_type, size_bytes, sha256, key_ref}`，写入审计快照 `media_purge`（`{policy:"delete_after_review", grace_days:0, media:[...]}`；`media` 仅列本次删除项，`second_doc` 的最近核身素材另放 `latest_face_capture_media:{retained:true, media:[...]}` 只读上下文）。`key_ref` 为存储键 SHA-256 前 16 位摘要，**不含原始存储 key/URL**；新快照不再写原始 `second_doc_photo` / `latest_face_capture_media_keys`（历史快照只读兼容）。
- **持久化任务与失败语义**：清理任务落表 `identity_media_purge_tasks`（`idempotency_key='batch:'+batch_id` 唯一、`payload`、`status=pending|done|failed`、`attempts`、`last_error`、`completed_at`）。物理删除失败时保留 `pending`、`attempts++`、记录 `last_error`，并打印 `ERROR:IDENTITY_MEDIA_PURGE_FAILED`（含 `task`/`user`/`key_ref`，不含原始 key），由 5 分钟调度器重试；重试耗尽（`attempts >= 10`）转 `failed`，写 `audit_logs action=identity_media_purge_failed` 并打 `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED`。**绝不静默吞错**；存储删除失败不回滚已提交的审核业务结果（列已清、任务持久化、可观测可重试）。
- **驳回后重传**：驳回同样立即删除旧媒体；编辑资料页不残留旧缩略图，显示「审核未通过 + 驳回原因 + 重新提交/发起人脸识别 CTA」。实名派生优先级：`face_verified=true` → `verified`（媒体已清理仍保持已认证）；最新有效人脸批次为真实 `rejected`（非自动作废 reason）→ `rejected` + 原原因（即使证件照已清理）；其余才按证件正反面是否齐全派生 `none`。第二证件：`id_photo_other_verified=true` → `approved`；最新 `second_doc` 真实驳回 → `rejected` + 原因（即使 `id_photo_other` 已清空）；再按空照片 → `none` 等。
- **已认证用户重提第二证件（`face_verified` 豁免）**：`POST /api/user/id-photo` `side=other` 的前置「需先上传身份证正反面」对 `face_verified=true` 用户**豁免**（正反面已因审核完成被删除）；未认证用户仍保持 #2039 原前置。前端 `gateSecondDoc` 与提示同步对 `face_verified=true` 豁免，避免已认证用户被卡死。
- **与媒体 GC 边界**：仅按 kind/source_type/source_id 与 `face_captures/{userID}/` 精确/前缀删除；既有 30 天孤儿 GC 与 agreement 豁免不变，未审核身份素材继续 GC 豁免；不误删其他用户、`content_image`/`avatar`/`instrument_media` 等非实名业务资产。
- **迁移**：新增表 `identity_media_purge_tasks` 与 `media_assets.content_sha256`（可空，历史数据可 `unavailable`），up/down 成对，模型加入 `modelsToValidate` 与 `defaultMigrationArtifacts`（版本 `20261230002`，严格大于已被 #3824 占用的 `20261230001`）。

---

*Last updated: 2026-08-27*

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 第二证件独立复审（#2311）

1. 用户注册时提交第二证件（session form_data.id_photos.other 非空）。
2. 注册完成（支付回调/legacy register）→ 服务端幂等创建 `kind=second_doc`、`status=pending` 批次；重复回调/重试不产生重复批次。
3. 注册核身批次 approve：只写 `face_verified`/`face_verify_method=manual` 与实名 5 项；不要求 `second_doc_type`，不写 `id_photo_other_verified`。
4. 独立 second_doc 批次 approve（#3562）：用户类型为唯一权威 —— 请求体不要求也不采用 `second_doc_type`（传了也忽略），只写 `id_photo_other_verified=true`；队列/弹窗只读展示用户所选类型（历史空值显示「未指定（历史数据）」不阻塞）；审计快照在用户类型非空时记录 `second_doc_type`。
4a. 驳回后重提（#3518/#3562/#3823）：`second_doc` 驳回后用户在编辑资料看到「第二证件审核未通过」+ 驳回原因 + 失效提示「原证件照已失效，请重新上传」+「重新提交第二证件照」；**驳回态旧缩略图不展示**（`initialUrl=''` + 状态 `key` 重挂，占位标签「重新上传第二证件」），重提前必须选择类型/携保留类型，入口触发 `POST /api/user/id-photo` `side=other` 带 `second_doc_type` → 类型同步更新、新建 pending `second_doc` 批次、旧 rejected 保留、重提成功后显示新缩略图、`face_verified` 与五态不变。
5. 删除第二证件（`side=other`，#3561/#3823）：同一事务内清空 `id_photo_other`、`intro_letter_url`，重置 `id_photo_other_verified=false`，**保留 `id_photo_other_type`**（#2311 历史兼容；目标语义以文末 2027-01-01 章节为准：删除第二证件清除照片与类型），并把 pending `second_doc` 批次置 `rejected`（reason=`second document deleted`），失败显式 5xx 回滚；不残留空待审行、`id_photo_other_status` 转 `none`；有未归还乐器（`in_lease`/`returning`/`expired`）时先返回 `409/40900`「您有乐器未归还，不允许删除」零副作用；不改 `face_verified`。
6. 断言：实名通过后第二证件仍可为未认证；第二证件通过/驳回不影响 `face_verified`。
7. **人脸重提只作废人脸批次（#3328）**：`POST /api/user/face-capture` 创建模式只把 `kind != 'second_doc'` 的 pending 置 `rejected`（reason「已重新提交」）；`second_doc` pending **保留**并由 face-review 队列独立审结。唯一不变式是**每 (user_id, kind) 至多一个 pending**（索引 `uq_face_capture_batches_user_kind_pending`），因此「人脸待审 + 第二证件待审」可共存；人脸审结后 `ensureSecondDocBatch` 幂等，不重复造批。批量 requeue 也按 kind 判定：人脸 pending 不再阻塞第二证件批次入队。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 第二证件审核前置门禁（#3825）

**前置条件**：第一证件审核通过是第二证件审核的前置条件——唯一判定 `deriveIdVerifyStatus(db, user) == verified`（身份证正反面均非空且 `face_verified=true`）；`id_verify_status` 的 `none` / `uploaded` / `pending_review` / `rejected` 均视为未通过。

- **后端门禁（权威）**：`POST /api/admin/face-review/:batchId` 对 `kind=second_doc` 的 approve 与 reject，在第一证件非 `verified` 时一律返回 HTTP `409` + `{"code":40902,"message":"请先完成身份证照审核后再审核第二证件","data":{"reasons":["first_doc_not_approved"]}}`；批次保持 `pending`、用户字段不变、无 `audit_logs`、无通知（零副作用）。仅 `second_doc` 受限，`registration` / `identity` 行为不变。
- **审核队列**：`GET /api/admin/face-review/queue` 每条返回 `first_doc_approved`（布尔，始终序列化；由 `deriveIdVerifyStatus == verified` 派生）；`kind=second_doc` 且 `id_photo_front` 非空时返回 `id_front_photo`（仅身份证正面解析 URL，不含反面或其他资料）。等待态行仍留在队列（不隐藏、不自动驳回）。
- **PC 队列与弹窗**：`second_doc` 且 `first_doc_approved === false` 时操作列不渲染「开始审核」按钮（无任何行内操作按钮），仅显示「等待身份证照审核结果」（`data-testid="second-doc-waiting-first-doc"`）；`first_doc_approved === true` 时才出现唯一「开始审核」按钮（打开审核对话框：拒绝/通过→拒绝叠出驳回框）；审核对话框与叠出的驳回对话框均展示 `身份证正面` + `第二证件照` 比对区（`data-testid="second-doc-compare"`，仅正面，缺失正面显示「未返回身份证正面照片」占位）。
- **移动端编辑资料（H5/weapp 共用）**：第一证件未通过时第二证件区展示「请先提交身份证照并完成实名认证」（`data-testid="second-doc-first-id-hint"`）；第二证件 `pending` 且第一证件未通过时显示「等待身份证照审核结果」（`data-testid="second-doc-waiting-first-doc"`）；第一证件 `verified` 后引导隐藏并恢复既有「第二证件照审核中 / 第二证件已认证 / 驳回重提」。
- **存量 pending 处理规则**：已存在 `second_doc` pending 而第一证件未提交/未通过时，不迁移数据、不自动驳回、不隐藏队列行；PC 无按钮显示等待文案、服务端禁审、移动端显示等待文案；第一证件后续通过（人工审核或自动核身 `face_verified=true` 且正反面齐全）后同一 pending 行自动恢复可审核，无需重新提交第二证件；第一证件后续失效（`face_verified=false`）时待审第二证件行自动回到等待态。
- **正面保留生命周期与存量占位（#3825 D17/D18）**：第一证件人工 approve 且存在未认证的第二证件时，按 #3827 保留例外**保留 `id_photo_front`**（列/文件/登记）直至**第二证件审核完成**（`second_doc` approve 或 reject）或第二证件被删除（`side=other` 且 `face_verified=true`）后立即清理；无待审第二证件仍按 #3827 审核完成即删；第二证件完成清理 `id_photo_other` + 保留的 `id_photo_front`，`media_purge.media` 摘要含两者。**存量占位（D18）**：已被 #3827 清理正面照的存量 `pending` `second_doc`（`id_photo_front` 为空、媒体不可恢复）不迁移、不自动驳回、不隐藏、不阻塞审核；队列省略 `id_front_photo`，PC 审核对话框/驳回对话框显示「未返回身份证正面照片」占位；正常路径（D17）必须返回真实身份证正面 URL 并展示真实图片，不得以占位掩盖。

## 第二证件类型（#2435 恢复 → #3562；取代 #3162 类型退役口径）

> **#3562（Owner 2026-12-17 明确要求）**：恢复第二证件类型选择。注册页（weapp `ProfileComplete` + H5 `Register`）与个人资料页（`EditProfile`，含驳回后重提/替换）一致**必选**类型后才能提交；类型随第二证件持久化并重入 `second_doc` 复审；PC 审核页只读展示用户所选类型；历史无类型数据只读兼容。
> **#3823（Owner 2026-12-30 交互调整）**：编辑资料允许先选图后选类型（本地预览、选类型后自动上传）；删除第二证件保留 `id_photo_other_type`（重选/重进页面 Picker 保持原选择）；驳回后旧缩略图隐藏并显示失效提示/重提 CTA；注册页保持 #3562 选择前类型门禁不变。

**现行口径（target_semantics）**：

- 枚举唯一真值：`student | teacher | work | other`（学生证 / 教职工证 / 工作证 / 其他）；历史未知值只读展示回退原串，新写入非法值 `40002`。
- 提交：注册页/会话上传/`PUT /api/users/me` 与 `POST /api/user/id-photo` 均强制类型；无类型（含旧客户端不传）→ `40002`（上传先于文件保存，零副作用）；`PUT /api/users/me` 已有第二证件照时清空类型 → `40002`；已认证改类型 → `40903`（须替换第二证件照重审）；#3823：编辑资料允许先选图（本地暂存、不丢失），类型在上传/保存前必选并随自动上传携带，保存门禁阻断零 PUT；注册页维持 #3562 选择前类型校验。
- 持久化：`POST /api/user/id-photo` `side=other`、注册会话 `form_data.id_photo_other_type`、注册完成（预留+legacy）、`PUT /api/users/me`（未认证，含无照片时仅更新类型）写 `users.id_photo_other_type`；`GET /api/users/me` 返回当前值（历史空值可为 null）；#3823：删除 `side=other`（用户/管理员）保留 `id_photo_other_type`，仅清 `id_photo_other`/`intro_letter_url` 并重置 `id_photo_other_verified=false`。
- 展示：用户侧三入口 Picker 四选项 + `GET /users/me` 预填；历史照片空类型显示「历史数据未指定类型，请选择」并要求补选；#3823：删除第二证件后 Picker 保持用户原选择，重选图片直接上传；驳回态旧缩略图不展示，显示「原证件照已失效，请重新上传」（`data-testid="second-doc-rejected-expired"`）+ 驳回原因 + 重提 CTA，重提成功后显示新缩略图；PC 审核队列合并后的「认证对象」列（身份证显示「身份证」；第二证件显示所选类型中文，历史未指定类型显示「第二证件（未指定类型）」；无独立「第二证件类型」列/前缀）+ 通过/驳回弹窗只读行 + 历史详情展示类型（空值「未指定（历史数据）」）；不提供审核员类型选择控件；快照记录用户当前类型（空类型省略键）。
- 介绍信：`users.intro_letter_url` 仍为历史只读列（#3162 退役），任何入口不再写入，不恢复 `40912` / `40902 no_intro_letter`。

**展示状态（现行）**：

| 状态 | 条件 | 现行展示 / 行为 |
|---|---|---|
| 有类型 | `id_photo_other` 有值且 `id_photo_other_type` 非空 | Picker 显示中文类型；PC 队列「认证对象」列只读显示所选类型中文，弹窗/历史只读中文标签；快照记录该值 |
| 空类型（历史） | `id_photo_other` 有值且类型为空 | Picker 占位「请选择第二证件类型」+「历史数据未指定类型，请选择」；保存/上传/重提前必须补选；PC 队列「认证对象」列显示「第二证件（未指定类型）」（不空白/不显示 `-`/不误显身份证），弹窗/历史显示「未指定（历史数据）」，审核不被阻塞 |
| 删除后/无照片保留类型（历史兼容） | `id_photo_other` 为空且 `id_photo_other_type` 非空 | #3823 旧行为；目标语义删除第二证件清除类型（见文末目标章节），重选图片直接带该类型上传；`PUT /api/users/me` 无照片时允许保存合法类型 |
| 无照片 | `id_photo_other` 为空 | 第二证件照仍选填；Picker 可预选，不强制保存类型 |
| 已认证 | `id_photo_other_verified=true` | 显示「已认证」；类型只读语义由后端 40903 保障（更换类型须替换照片） |

**历史追溯**：~~#3162（Owner 2026-12-07）第二证件不再区分类型、类型与介绍信均为历史只读列、所有入口忽略类型~~ —— 该口径已于 #3562 被 Owner 2026-12-17 新要求取代；介绍信退役部分继续沿用。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 审核队列类型区分与照片分组（#3548）

同一用户同时存在 `registration` 与 `second_doc` 两条 `pending` 批次时，PC 实名审核队列按 `kind` 区分展示与分组照片：

- **审核类型列**：独立「审核类型」列行级显示——`registration` →「实名核身审核（身份证+人脸）」、`second_doc` →「第二证件复审（仅第二证件照）」、`identity` →「身份证复审（身份证正反面）」；同用户两条待审行标签不同，可一眼区分。
- **照片分组**：`GET /api/admin/face-review/queue` 的 `id_photos` 按批次 `kind` 返回——`registration` / `identity` 仅返回身份证正面/反面（`id_photo_front` / `id_photo_back`，2 张），`second_doc` 仅返回第二证件照（`id_photo_other`，1 张），不再把三张混入同一数组。
- **弹窗**：标题随类型变化——`second_doc`：「通过第二证件复审」/「驳回第二证件复审」；注册核身：「通过实名核身审核」/「驳回实名核身审核」；`identity`：「通过身份证复审」/「驳回身份证复审」。弹窗内展示审核类型标签；`second_doc` 照片标签仅「第二证件照」，注册核身照片标签为「证件照正面」「证件照反面」；不再显示「通过核身申请」/「驳回核身申请」。
- **自拍列**：`second_doc` 行自拍照片/自拍视频显示「不适用」。
- **第二证件弹窗素材（#3518）**：`second_doc` 通过/驳回弹窗展示用户姓名、第二证件照、第二证件类型只读（有值中文/空值「未指定（历史数据）」）与「最近核身/注册核身批次自拍照片与视频」——来源批次+提交时间、自拍照片可放大预览、自拍视频可播放，无素材/无批次显示「无」（`无则「无」`）；不展示 front/back，无类型选择控件；审核快照记录 `second_doc_photo`/`latest_face_capture_batch_id`/`latest_face_capture_media_keys`，并在用户类型非空时记录 `second_doc_type`。
- **认证对象合并列（#3560/#3603）**：队列仅有最左「认证对象」纯文本列（`data-testid="queue-review-target"`，无独立「第二证件类型」列/无 `第二证件类型：` 前缀，不注册 `queue-second-doc-type`）——`registration` / `identity` / 空或未知显示「身份证」；`second_doc` 只读显示用户所选类型（学生证/教职工证/工作证/其他，未知历史值回退原串）；历史未指定类型显示「第二证件（未指定类型）」（不空白/不显示 `-`/不误显身份证）；审核员不选择/不修正类型；通过/驳回弹窗与审核历史仍只读展示类型（`second-doc-history-type` / `second-doc-type-unset`，空值「未指定（历史数据）」）。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 审核队列认证对象与空素材清理（#3560）

PC 实名审核队列（`/face-review`）的展示列与待审集合按以下口径收敛：

- **认证对象纯文本列**：队列最左侧为唯一「认证对象」纯文本列（不使用 Tag/不加多余标签）——`second_doc` → 用户所选类型（学生证/教职工证/工作证/其他，历史空类型「第二证件（未指定类型）」；历史 #3560 曾显示「第二证件」），`registration` / `identity` / 空或未知 →「身份证」；同一用户多行待审时首列不同可一眼区分。
- **移除旧标签**：表格不再展示旧版实名采集状态标签、第二证件认证状态标签以及原「审核类型」Tag 列；每行只对应其审核对象：身份证行只展示身份证正反面与自拍素材、行内不出现第二证件信息/素材；第二证件行只展示第二证件照，自拍照片/自拍视频列显示「不适用」。
- **空素材待审行不展示**：`GET /api/admin/face-review/queue` 只返回仍有有效证件照素材的 pending 批次——`second_doc` 需 `id_photo_other` 非空；`registration` / `identity` 需 `id_photo_front` 或 `id_photo_back` 非空；无有效素材或用户不存在的 pending 不返回且不计入 `total`。
- **证件照删除/清空撤回申请**：删除身份证正面/反面时撤回该用户所有非 `second_doc` 的 pending 申请（即使旧值为空/重复清除也撤回）；删除第二证件时撤回 pending `second_doc`；管理员清空证件照沿用既有 invalidation/requeue 撤回；服务启动时幂等清理存量异常空行。
- **不回退既有口径**：保留 #3548 弹窗标题/类型标签/照片分组（`second_doc` 仅「第二证件照」，注册核身「证件照正面」「证件照反面」）与 #3518 第二证件弹窗最近核身素材区块。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 证件变更后重新人脸核身（#3836，取代 #3166 回流）

- `kind` 词表：`registration`（注册核身，缺省）/ `second_doc`（第二证件复审）；`identity` 仅为历史存量（legacy，不再产生）。
- 不再投递 `kind=identity` 批次：主证件替换/删除后不创建任何新 pending 批次，必须重新完成人脸采集（`POST /api/user/face-capture`，新建 `registration` pending 批次）并审核通过后才恢复 `face_verified=true`。
- 覆盖入口（全部一致）：`POST /api/user/id-photo`、`DELETE /api/user/id-photo`、`POST /api/admin/user-management/:id/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me`（照片键实际变化）、`PUT /api/admin/user-management/:id`（照片值实际变化；同值 200 no-op）。主证件替换/删除同事务失效 + 审计 + 通知，随后双面齐派生 `uploaded`、任一面缺失派生 `none`。
- 旧人脸批次不参与新审核/恢复：存在 `identity_invalidated` 审计时，仅接受 `submitted_at` 晚于最近失效时间的人脸批次；旧 `approved` / 真实 `rejected` / 旧 `pending` 批次与 `kind=identity` 均不参与状态派生、批量派生、`/user/face-capture/status` 的 `latest_batch` 与下单 `hasPendingFaceBatch`。
- 审核兜底：`POST /api/admin/face-review/:batchId` 的 approve 对 `kind=identity` 一律 `409/40900`；存在主证件失效时要求批次提交晚于失效且带至少一条 `face_capture` 媒体素材，否则 `409/40900`（固定文案），不写 `face_verified`、批次保持 `pending`。
- 历史存量 `kind=identity` pending：启动时 `WithdrawLegacyIdentityReviewBatches` 幂等置 `rejected`（固定 reason `证件复审已改为重新人脸核身，请重新完成人脸识别`）；审核队列不展示也不计入 `total`。
- 审核通过（有效新采集批次）：恢复 `face_verified=true`、`face_verify_method=manual`、`face_verified_at=now`；重传后下单 `40310` 文案为普通未认证提示，不再出现「审核中」。
- 编辑资料页（H5 + weapp 共享 `EditProfile.jsx`）：重传后显示「身份证照片已上传 / 待完成人脸识别」+「发起人脸识别」CTA 与失效提示条，不得显示「⏳ 实名认证待审核 / 已提交人脸采样」；`pending_review` 仅在真实新的人脸采集批次待审时显示。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 证件照变更与认证重置（#3517）

1. **已认证后替换/删除 front 或 back**（全部入口一致：用户 `POST/DELETE /api/user/id-photo`、管理员 `POST/DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/users/me` 含清空/替换、`PUT /api/admin/user-management/:id`）：同事务重置 `face_verified=false`、`face_verified_at=nil`、`face_verify_method=nil`；作废 `kind IS DISTINCT FROM 'second_doc'` 的 pending 人脸批次（reason `证件已变更，请重新采集`；`second_doc` pending 保留）；写 `identity_invalidated` 审计（reason `id_photo_<side>_changed|deleted`）并通知「证件已变更，需重新核身」；**不创建新批次**（#3836，取消 #3166 回流），必须重新完成人脸采集并审核通过后才恢复实名。
2. **删除任一面后状态回退**：`id_photo_front`/`id_photo_back` 任一缺失（front/back 任一缺失）派生 `none`，不满足实名条件；编辑资料页立即显示置灰占位「上传身份证正反面后开启实名认证」，无已认证绿卡。**例外（#3827）**：审核完成后媒体清理导致证件照缺失时，`face_verified=true` 仍派生 `verified`（不退化 `none`）；真实驳回后的 `rejected` + 原因同样保留，不因照片清理丢失。
3. **替换后状态**：双面齐 → `id_verify_status=uploaded`（等待重新人脸采集），任一面缺失 → `none`；仅当新的 `POST /api/user/face-capture` 批次提交（晚于最近失效）后派生 `pending_review`；`GET /api/users/me` 即时反映。
4. **第二证件（other）独立**：替换第二证件 → `id_photo_other_verified=false` + 待审核 `second_doc` 批次（幂等保留 pending），**不改变 `face_verified`**；删除第二证件 → 清空照片 + `id_photo_other_verified=false` + 拒绝 pending `second_doc` 批次，**保留 `id_photo_other_type`（#3823）**，**不改变 `face_verified`**；编辑资料页删除/替换第二证件刷新 `/api/users/me` 并保留已认证绿卡。
5. **同值不误重置**：`PUT /api/users/me` 与管理员 `PUT /api/admin/user-management/:id` 按归一化 key 比较，同值重提交不写列、不重置、不写审计/通知、不新建批次（#1807 语义保持）；管理员 PUT 仅有同值照片字段时返回 `code:20000` 成功 no-op。
6. **作废 reason 忽略**：派生/批量派生时，`rejected` 批次若 `reject_reason` 为 `证件已变更，请重新采集` 或 `身份信息已变更，请重新采集`，视为无效批次（不显示审核未通过）；真实审核驳回原因保持 `rejected` + 原原因（#3486）。
7. **未认证首次上传链路不变**：首次上传（该侧旧值为空）不触发失效/审计/通知；#3836 起任何入口均不产生 `kind=identity` 批次；`second_doc` 不影响 `face_verified`（#3314 保持）。

> **历史兼容（historical_baseline，只读存量说明）**：本节的独立 `second_doc` 会话、按 kind 分行队列、第二证件独立先审、删除保留类型、旧版通过/驳回双按钮等条款，与 2027-01-01 定稿的「实名认证流程重整」冲突时，一律以文末目标语义章节为准；新实现/测试不得沿用本节旧口径。

## 实名审核队列审核交互（#3826）

Owner 明确（2026-12-30，A10 审核界面）：PC「平台管理 → 实名审核队列」表格行内不再并排显示「通过」「驳回」双按钮（表格仅可见缩略图，交互割裂易误操作），改为「开始审核 → 审核对话框内通过/拒绝 → 拒绝再弹驳回框」流程。

- **行内唯一入口**：待审核表格操作列只渲染一个「开始审核」按钮（`data-testid="queue-start-review"`），不渲染行内「通过」「驳回」按钮；点「开始审核」打开现有审核对话框（展示全部审核资料：证件照对照、自拍图/视频、未采录 5 项输入或已采录只读摘要、姓名一致确认勾选框、`second_doc` 只读类型与最近核身素材）。
- **审核对话框标题**：按 `kind` 为「审核实名核身」（`registration`/缺省/未知）、「审核身份证复审」（`identity`）、「审核第二证件复审」（`second_doc`），不再使用旧「通过…」标题；驳回对话框标题保持「驳回实名核身审核」/「驳回身份证复审」/「驳回第二证件复审」。
- **审核对话框按钮**：底部仅「拒绝」（`data-testid="review-reject"`）与「通过」（`data-testid="approve-submit"`）两个操作按钮；「通过」保留既有门控与载荷——注册核身必须勾选姓名一致（默认未勾选、未勾选禁用）、未采录批次必填 5 项实名信息、`second_doc` 无需姓名确认（既有规则）；点击通过直接提交通过并关闭审核对话框、刷新队列。
- **拒绝再弹驳回框**：点「拒绝」叠出既有驳回对话框（审核对话框仍保留在下层）；驳回类型/原因/文案不变（注册核身与身份证复审 5 类、`second_doc` 仅 2 类；仅「其他（见审核备注）」必填原因）；取消驳回只关闭驳回对话框并回到审核对话框；确认驳回成功后关闭两层对话框并刷新队列。
- **不变量**：待审核列表/认证对象列/审核历史/状态文案、权限（`SysPermUserUpdate`）与审计留痕不变；顾客侧文案与通知不变；前置门禁（第一证件未通过时第二证件无审核入口）不变；审核后媒体删除由 #3827 实现（见「审核完成后媒体删除（#3827）」）；既有历史用例 #1807/#3298/#3547/#3560/#3603/#3604 语义保持。

## 实名认证流程重整（2027-01-01 定稿，待实施；目标语义）

> **权威口径**：本节经 Owner 2027-01-01 定稿，描述实名认证流程重整后的目标行为；与本文前述关于“身份证/第二证件两个独立审核会话”“`identity` 自动回流待审”“第二证件可独立先认证”“`second_doc` 队列独立行”等条款冲突时，以本节的合并认证与级联规则为准（对应 Issue 实施时同步清理旧段落及 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` 规格）。

### 1. 五场景状态与租赁门禁（唯一判定）

判定按优先级自上而下，命中即停（不得同时输出两个场景）：

| 优先级 | 条件 | 场景 | 用户侧状态/动作 | 新租赁门禁 |
|---:|---|---|---|---|
| 1 | 身份证正面/反面任一缺失（未提交/不齐/被清空/被驳回） | **1 证件照不齐** | 「证件照不齐」→ 个人中心补全全部证件；已上传的第二证件照保留但视为**未认证** | **禁止所有新租赁** |
| 2 | 身份证正反面已齐，但未完成认证（含未发起人脸核身/人脸未提交/审核中/被驳回） | **2 身份证未认证** | 细分：**2a** 已上传未提交人脸/视频→可点击进入实名认证；**2b** 已提交申请待审核→显示「认证处理中」，不可重复提交；**2c** 驳回→按拒绝规则清照片后回 1 或 3 | **禁止所有新租赁** |
| 3 | 身份证已认证，第二证件照未提交 | **3 仅第二证件照未提交** | 个人中心可见全部已上传证件照；提示补传第二证件照并选择类型（学生证/教职工证/工作证/其他）；上传后自动创建第二证件审核会话，无需用户再次提交 | 完整押金可租；**零押金/差额押金**禁止（提示缺少第二证件照） |
| 4 | 身份证已认证，第二证件照已提交但未认证（待审核/被驳回后尚未重提） | **4 仅第二证件照未认证** | 显示第二证件照及类型、审核中/需重提状态；仅在第二证件照存在时可重提（重提自动创建第二证件审核会话） | 完整押金可租；**零押金/差额押金**禁止（提示第二证件照尚未审核通过/审核中） |
| 5 | 身份证与第二证件照均已认证通过 | **5 完成认证** | 显示已认证 | 可正常租赁（含零押金/差额押金） |

**不变量**

- `id_photo_other_verified=true` 必须同时满足：身份证正反面齐全、`face_verified=true`（身份证已认证）、`id_photo_other` 非空。身份证未认证/被删除/被替换/被拒绝时，**第二证件认证态必须强制为 false**，并取消/作废相关待审会话。
- 身份证是第一前提：即使已上传第二证件照，只要身份证未认证，按场景 1/2 处理，**不得单独进入第二证件审核**。
- 场景 3/4 仍可租完整押金订单；第二证件照仅作为**零押金/差额押金**资格门禁，不扩大到普通完整押金租赁。
- 已有订单按 #3161 原则不受证件变更影响；#3561「有未归还乐器时禁止删除身份证照」守卫保留。

### 2. 上传与提交分离

- 证件照上传仅保存已上传材料（草稿态），不再因“上传照片”自动创建待审核会话或把状态伪装为 `pending_review`。
- 用户完成照片上传 + 人脸采集/视频并**显式提交认证**后，服务端创建**唯一一次合并认证会话**（同一会话同时审核本次提交的身份证与第二证件照，如已提交）；认证期间同一用户至多一个待审合并会话。
- 若用户仅提交身份证照（未提交第二证件照），合并会话只包含身份证审核；审核通过后进入场景 3，之后单独上传第二证件照时自动创建第二证件审核会话（无需二次提交）。
- 若第二证件照已提交且用户只提交了身份证（例如身份证未认证阶段），审核员只看到身份证审核行；重新提交身份证认证时，已保留的第二证件照自动随同进入本次合并会话待审（无需用户再传一次）。
- 证件照类型 `id_photo_other_type` 必填（`student|teacher|work|other`）；第二证件照以身份证正反面已上传为前提；替换照片视同“删除旧照片 + 上传新照片”，遵循级联失效规则。

### 3. 合并认证会话审核对话框（PC `实名校验队列`）

审核队列应聚合**同一用户本次待审合并会话**为一条记录，最左「认证对象」列展示：

- 同时含身份证与第二证件：`身份证和【第二证件类型名称】`（如「身份证和学生证」）；
- 仅含身份证（未提交第二证件）：`身份证`；
- 后续用户在审核期间删除第二证件照时，会话降级为身份证单独审核，队列「认证对象」自动变为「身份证」，不再出现第二证件行。

对话框布局与交互：

1. **顶部素材区**：依次展示本次认证照/自拍照片 + 视频；下方为身份证正反面行；第二证件行仅当本次会话存在第二证件照时出现。若本次仅提交身份证，不渲染第二证件行。
2. **身份证行**：左侧身份证正面、反面竖排；右侧第一行为 `接受 / 拒绝`：
   - 选「接受」→ 下方显示身份证信息表单（真实姓名、身份证号、有效期、签发机关、住址，按既有规则校验；员工根据证件照核对填写）；
   - 选「拒绝」→ 下方切换为身份证拒绝理由表单（沿用现行身份证/实名驳回类型与文案规则）。
3. **第二证件行**：左侧第二证件照 + 证件类型只读；右侧无信息表单：
   - 身份证行为「接受」时：显示 `接受 / 拒绝`，选「拒绝」时下方切换为第二证件拒绝理由表单（沿用第二证件驳回类型/文案）；
   - 身份证行为「拒绝」时：该行切换为 **`保留 / 拒绝`**（原接受选择清除），用于独立决定第二证件去留——`保留`：第二证件照保留但认证态为未认证；`拒绝`：清除第二证件照，并填写第二证件拒绝理由。
4. **底部按钮**：`确认 / 取消`。取消关闭不写库、不清照片、不改变用户状态；确认按下方矩阵原子执行。第二证件行存在时必须有明确选择（接受/拒绝或保留/拒绝），否则「确认」禁用；身份证行未选择或信息/理由校验未通过时「确认」禁用。
5. **拒绝理由**：选择任一「拒绝」入口时，表单显示对应对象的现有拒绝理由选择器/备注要求（身份证 5 类、第二证件 2 类）；若身份证与第二证件同时拒绝，分别填写两份拒绝理由；拒绝后保留审核历史与系统通知（说明被拒对象是身份证还是具体第二证件类型及原因），被拒绝的照片直接清除。

**确认结果矩阵**

| 身份证 | 第二证件（如有） | 结果 |
|---|---|---|
| 接受 | 接受 | 身份证认证通过 + 第二证件认证通过；无第二证件时仅身份证通过→场景3；有则场景5 |
| 接受 | 拒绝（填第二证件理由） | 身份证认证通过；删除第二证件照；场景3 |
| 拒绝（填身份证理由） | 保留 | 删除身份证照；第二证件照保留、认证态未认证；删除本次人脸/自拍；场景1 |
| 拒绝（填身份证理由） | 拒绝（填第二证件理由） | 删除身份证照与第二证件照；删除本次人脸/自拍；场景1 |
| 拒绝（填身份证理由） | 未提交第二证件 | 删除身份证照；删除本次人脸/自拍；场景1 |

拒绝/通过完成后（#3827 隐私口径）：审核完成的人脸/自拍/视频素材按清理策略删除；仅第二证件被拒绝而身份证仍需单独继续审核时，保留继续审核身份证所需的人脸材料；被拒照片直接清空并刷新用户端状态。

### 4. 删除、替换与审核中变更

| 当前状态/动作 | 结果 |
|---|---|
| 场景5 已认证，删除第二证件照 | 清除第二证件照/类型与认证态，身份证认证保持→场景3；按需创建/等待第二证件重审（如有待审取消） |
| 场景5 已认证，删除身份证任一正/反面 | 清除身份证照（按删除面实际清空），重置 `face_verified=false`/方法/时间；撤销第二证件认证态但**保留第二证件照**（未认证）；删除相关联的人脸/自拍；取消相关合并会话；回到场景1 |
| 场景2（身份证未认证）删除身份证照 | 取消当前会话、清除对应身份证照、删除本次人脸/自拍；已上传的第二证件照保留但未认证→场景1 |
| 合并审核中删除身份证照 | 取消本次合并认证会话、清除身份证照、删除本次人脸/自拍；第二证件照保留但未认证→场景1；审核 Token 失效 |
| 合并审核中只删除第二证件照 | **降级为身份证单独审核**（不取消身份证审核，保留本次人脸/自拍）；队列认证对象改为「身份证」；第二证件照清除；审核 Token 失效，审核员需刷新重开会话 |
| 仅第二证件审核中删除第二证件照 | 取消第二证件审核会话、清除第二证件照/类型→场景3（身份证认证保持） |
| 场景2/审核中替换身份证照 | 等同“删除旧身份证照 + 上传新照片”，旧审核会话取消、旧人脸/自拍删除、审计与通知留痕；第二证件照保留但认证态失效，按新身份证重新提交时一并审核 |
| 替换/删除第二证件照 | 清除旧照并置 `id_photo_other_verified=false`；第二证件待审会话作废/重建；不影响身份证认证态（除非身份证本未认证） |
| 管理员上传/删除用户证件照 | 与用户侧删除/替换走同一级联失效/会话取消/Token 清除逻辑（禁止旁路） |
| 有未归还租赁时删除身份证照 | 维持 #3561：拒绝删除（409/40900「您有乐器未归还，不允许删除」）零副作用 |

删除/拒绝均按证件粒度执行：拒绝哪个清除哪个；身份证被拒绝/删除时清除身份证照并级联撤销第二证件认证，但保留未被拒绝的第二证件照片（未认证），待用户补齐新身份证照、重新完成人脸核身提交后随合并会话一并认证。

### 5. 审核会话 Token 与原子性（Compare-And-Set）

为避免两个审核窗口/用户在审核期间删除或替换证件造成并发写入错误，审核采用会话 Token 互锁：

1. 前端打开某用户审核弹窗时调用 `open review session` 类接口；服务端为当前用户/待审合并会话生成并发回一次性随机 `session_token`（保存在服务端该用户的审核会话状态中，绑定 `user_id` + `batch/session_id` + `reviewer_id` + 过期时间 TTL，建议 10–15 分钟）。
2. 前端将 Token 保存在当前弹窗状态；点击「确认」提交审核决定（身份证/第二证件各自的接受/拒绝、信息表单、拒绝理由）时必须携带 `session_token`。
3. **写入必须原子比较**：服务端在一个数据库事务内执行条件更新/行锁，等价于 `UPDATE ... WHERE user_id=? AND review_session_token=? AND review_session_id=?`（或等价的 CAS/乐观锁语义），只有受影响行数恰为 1 才继续写审核结果、照片清理、用户认证态、审计/通知；**禁止先 SELECT 校验再无条件 UPDATE 的两段写法**（防止审核期间用户删除照片或另一审核员覆盖 Token 的竞态）。任一条件不满足 → 返回明确的 409/会话失效业务码，**零写入**，前端提示「证件材料已变化或审核会话已被其他窗口接管，请刷新后重试」并刷新队列/关闭或重开弹窗。
4. **Token 失效/清除条件**（同事务或先于/随材料变更原子清除）：
   - 用户删除/替换任一证件照（证件照写操作与 Token 清除同事务）；
   - 管理员删除/替换用户证件照；
   - 用户重新提交人脸/自拍/视频或身份信息变更导致会话/材料变化；
   - 另一审核员或同一审核员另一窗口打开同一用户审核会话→新 Token 覆写旧 Token（旧窗口提交必失败）；
   - Token 过期；
   - 审核确认成功（事务提交时清除 Token）。
5. `取消`仅清前端本地 Token，服务端 Token 保留至 TTL 或被下一次打开覆写（若提供显式释放接口，必须仅当提交 Token 仍与当前 Token 一致时才允许清除，避免误清另一个窗口的新 Token）。
6. 旧窗口收到 Token 失效应刷新队列；若证件已被删除导致会话降级（如第二证件被删→身份证-only），刷新后按最新会话展示。

### 6. 存量迁移与文档同步要求

- 实施前先同步 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` 及本文件旧冲突段落；评审通过后再改代码与证据。
- 存量数据：启动/迁移时归一化旧双会话待审数据（旧 `registration`/`identity`/`second_doc` pending 不得与新合并会话并存造成重复审核；按用户/证件现状迁移或安全取消并保留通知）；修复 `id_photo_other_verified=true` 但身份证未认证/照片缺失的违例行（强制置 false），并保留审计记录。
- 现有订单不追溯；上线后新建订单/续期按第 1 节门禁与既有 #3161 口径执行。

### 7. 验收用例清单（目标）

- 场景 1~5 的 `GET /api/users/me` 状态、下单拦截提示与跳转目标分别正确；场景 3/4 完整押金可下单、零/差额押金被拦，场景 1/2 禁止所有新租赁。
- 仅上传未提交 → 不产生待审会话；提交人脸后产生唯一合并会话；仅上传身份证时审核对话框不出现第二证件行。
- 审核对话框行级接受/拒绝、身份证接受表单、拒绝理由表单、身份证拒绝时第二证件行切换为保留/拒绝、确认/取消、部分拒绝结果与照片清理/保留矩阵全部覆盖。
- 删除/替换各阶段证件照的级联失效、合并会话降级为身份证-only、队列认证对象标签变化、人脸/自拍清理与第二证件保留/清除断言。
- 审核会话 Token CAS：并发打开审核会话（旧 Token 失败零写入）、审核期间用户删除/替换照片（提交失败零写入）、Token 过期、确认成功后 Token 清除；并发测试必须证明不存在读后写窗口（用数据库影响行数/唯一约束/行锁测试）。
- 旧待审会话迁移、存量不变量修复、通知/审计与中英文文档同步。


### 8. 实施契约（API / 门禁 / 迁移锚点）

- `GET /api/users/me` 返回 `identity_scenario`（1..5）、`identity_scenario_substate`（`""|2a|2b|2c`）、`identity_scenario_copy`、`id_photo_other_status` 与新兼容字段；五场景唯一判定优先级命中即停。
- `POST /api/user/id-photo` 上传只保存草稿（已认证后上传第二证件按 §2 自动创建第二证件会话）；显式提交走 `POST /api/user/identity/submit`，创建唯一合并认证会话；`POST /api/user/face-capture` 只建/更新 `draft` 批次。
- PC 审核会话：`POST /api/admin/face-review/:batchId/open` 返回一次性 `session_token`（TTL 15 分钟，服务端只存 sha256）；确认走 `POST /api/admin/face-review/:batchId`，必须携带 `session_token` 与行级 decisions，条件原子更新 `RowsAffected == 1`，Token 失效/过期/材料变化返回 HTTP 409 + `code=40904` + 文案「证件材料已变化或审核会话已被其他窗口接管，请刷新后重试」且零写入。
- 队列聚合：同用户至多一个 `pending` 合并会话，认证对象为「身份证和【第二证件类型名称】」或「身份证」；审核中删除第二证件会降级为身份证-only 并清除 Token。
- 删除/替换/管理员/`PUT /api/users/me` 统一级联：删除/替换/拒绝主证件级联 `id_photo_other_verified=false`（保留第二证件照未认证）、取消会话、清除 Token、删除人脸/自拍并写审计/通知；删除第二证件清除照片与类型；`#3561` 未归还租赁守卫保留。
- 迁移 `20270102001_identity_review_merged_3876` 归一化旧 `registration`/`identity`/`second_doc` pending、修复 `id_photo_other_verified` 违例、替换唯一索引为 `(user_id) WHERE status='pending'`，保留 `#3827` 审核后清理快照豁免并写审计/通知。
- 文档同步：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` 已按本目标语义更新；实现与测试以本节为唯一权威（`target_semantics`）。
