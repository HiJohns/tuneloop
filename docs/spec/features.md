根据您提供的《乐器租赁小程序功能报价清单-26.3.16》，我为您整理了一份标准格式的 Markdown 功能需求文档。该文档将功能划分为用户端（小程序）、商家管理端（PC端）和平台运营端三个核心部分。

---

# 乐器租赁系统功能需求规格说明书 (v26.3.16)

> 版本: v26.3.16（与标题报价清单版本一致）
> 最后更新: 2026-09-14
> 来源: 《乐器租赁小程序功能报价清单-26.3.16》

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端必须分列现金退款/乐币退还/退款合计。

## 一、 用户端（微信小程序）

用户端面向最终租机用户，重点在于商品展示、便捷租赁及维保服务闭环。

### 1. 注册与登录
* **微信快捷登录**：支持微信授权获取手机号一键登录/注册。
* **注册中断恢复（#2308/#2307）**：支付成功但微信绑定失败时，会话进入 `needs_rebind`，用户可在支付页重新授权微信完成注册；`init` 预留用户的安全清理不得删除已有支付记录的会话。
* **实名核身与证件审核**：注册必交身份证正/反面 + 自拍/视频核身批次；支付完成后回首页并提示「可稍后完成实名认证」（**不**强制进入核身页，见 `docs/spec/ui/ui.md` §2.6.2a-1）。**强制实名 = 不能下单，不是不能浏览**（#3004 纠正 #2202）：**浏览/加购全程放行**，`id_verify_status ∈ {none, uploaded, rejected}` 只在**下单/支付入口**拦截（`40310` → 可关闭对话框 + 暂存订单 + 「去实名认证」，见 §2.6.2a-1 与 `docs/spec/ui/ui.md`）；前端**不得**因核身状态做全局 redirect；核身页任何状态均可退出（不阻断浏览）；`pending_review` 可浏览不可下单，下单/发货须 `verified`；实名认证按 2027-01-01 定稿五场景统一（场景1 证件照不齐/2 身份证未认证/3 仅第二证件照未提交/4 仅第二证件照未认证/5 完成认证）：场景1/2 禁止所有新租赁，场景3/4 仅完整押金可租、零/差额押金禁止（第二证件不扩大至完整押金），场景5 正常可租；上传与显式提交分离（上传只存草稿，显式提交创建唯一合并认证会话），不再注册完成自动建独立 `second_doc` 批次；身份证是第一前提；删除/替换/拒绝级联撤销第二证件认证并取消/降级会话，审核会话采用一次性 Token CAS（TTL 15 分钟，过期/材料变化返回 409/40904 零写入）；审核后按 #3827 2027-01-03 口径仅清理自拍/视频（证件照保留/归档）且状态快照不回退；详细契约见 `docs/cases/id-photos.md` 新章节（旧独立 `second_doc`/`identity` 回流条款为历史兼容）。**差额押金下单要求第二证件已审核**；第一证件（身份证正/反）替换或删除会作废实名（`face_verified=false`），既存订单不受影响（#3161）。**第二证件类型选择恢复（#3562，取代 #3162 退役口径；#3823 编辑资料交互调整）**：第二证件类型枚举 `student | teacher | work | other`（学生证/教职工证/工作证/其他）；注册页（weapp `ProfileComplete` + H5 `Register`）维持选择前类型门禁与提交前校验，编辑资料页（`EditProfile`）允许先选图后选类型（本地预览、选类型后自动上传、保存/上传前类型必选、不丢已选图片），无类型不可上传/保存；类型随第二证件持久化到 `users.id_photo_other_type`（`GET /api/users/me` 返回，替换第二证件同步更新并重新进入 `second_doc` 复审）；删除第二证件清除照片与 `id_photo_other_type`（2027-01-01 目标语义）；驳回保留用户所选类型供重提（重进页面 Picker 保持原选择）；驳回后旧缩略图隐藏并显示失效提示「原证件照已失效，请重新上传」+ 重提 CTA，重提需选类型/携类型上传并展示新缩略图（#3823）；PC 实名审核页队列/弹窗/历史只读展示用户所选类型并写入审核快照；历史无类型数据只读兼容（显示「未指定（历史数据）」，不阻塞审核）；介绍信与推荐信仍维持 #3162 退役（`intro_letter_url` 历史只读）。**认证非一次性（#3517/#3836/#3827）**：身份证正/反面照片替换或删除视为身份信息变更，重置 `face_verified` 并作废 pending 人脸批次（`证件已变更，请重新采集`，`second_doc` pending 保留）；派生优先级（#3827）：`face_verified=true` 优先派生 `verified`，真实驳回保留 `rejected`+原因，其余才按缺照派生 `none`（未认证且 front/back 任一缺失，待上传），#3836 起主证件替换/删除后不再回流 `pending_review`，双面齐统一派生 `uploaded`，必须重新完成人脸采集（`POST /api/user/face-capture`）并审核通过后才恢复 `face_verified=true`，旧人脸批次不参与新审核/恢复；编辑资料页显示「待完成人脸识别」+「发起人脸识别」CTA 与失效提示条；审核接口对无本次新采集素材的 approve 返回 `409/40900` 兜底；用户/管理员上传删除与资料保存（含清空/替换）所有入口一致；同值重提交不误重置；第二证件替换/删除只重置第二证件认证态并重审，不影响 `face_verified`。**第二证件复审体验（#3518/#3823）**：第二证件驳回后编辑资料隐藏旧缩略图并显示「第二证件审核未通过」+ 驳回原因 + 失效提示「原证件照已失效，请重新上传」+「重新提交第二证件照」（新 pending、不重做人脸、不影响 `face_verified` 与五态、重提时同样必选类型/携保留类型并展示新缩略图）；PC `second_doc` 通过弹窗展示用户姓名、第二证件照与最近核身批次自拍照片/视频（来源批次+时间，无则「无」），不新增视频上传。**证件照删除规则（#3561）**：存在未归还租赁订单（状态 `in_lease`/`returning`/`expired`）时禁止删除身份证照片/第二证件照（后端返回 `409` + `40900`「您有乐器未归还，不允许删除」，前端同文案提示且不弹确认/不发请求）；删除确认按认证状态分档（已认证：「删除后您将无法租赁乐器，确认吧？」；身份证未认证/申请中：「删除后您提交的身份证认证申请将自动作废，是否确认？」；第二证件申请中：「删除后您提交的第二证件认证申请将自动作废，是否确认？」）；删除即撤回 pending 审核申请（身份证 `registration`/`identity`、第二证件 `second_doc`）并重置认证态（第二证件不影响 `face_verified`），成功后刷新 `/users/me`。**实名材料留存与删除（#3827，Owner 2027-01-03 口径确认，取代 2026-12-30 全量删除口径）**：审核完成后**仅自拍照片/动态视频等 `face_capture` 原始素材立即删除（零宽限期）**；**身份证正反面与第二证件照保留在用户当前材料与存储中，不因人工审核完成删除**（审核拒绝/删除/替换时当前有效证件照失效并进入 3 年受限归档 `identity_media_archives`，账户注销或实名失效后保留 3 年，期满删除/匿名化）。`face_capture` 清理沿用 `identity_media_purge_tasks`（`idempotency_key='batch:'+batchId`、`purge_prefix='face_captures/{userID}/'`、唯一幂等键/attempts/last_error），事务提交后同步执行 + 5 分钟调度重试，失败打 `ERROR:IDENTITY_MEDIA_PURGE_FAILED`（不含原始 key）不静默吞错，耗尽 10 次转 `failed` + `audit_logs action=identity_media_purge_failed` + `ERROR:IDENTITY_MEDIA_PURGE_EXHAUSTED`；若同用户仍有待审身份证审核则自拍延后至该次审核完成再删；任何 `purge` 任务仅允许 `source_type=face_capture` 且 key 位于 `face_captures/` 前缀，禁止删除 `id_photo_*`。归档台账 `identity_media_archives`（`archived_at`/`expires_at=archived_at+3 年`/`status=archived|purged|failed`）在审核拒绝、用户/管理员上传替换或删除、`PUT /api/users/me`、管理员 `PUT`、`RejectIdPhotos`、身份信息变更、账户注销时同事务写入；到期由调度任务删除对象、清理 `media_assets`、匿名化 `storage_key` 并写审计 `identity_media_archive_purged`，失败重试耗尽写 `identity_media_archive_purge_failed` + `ERROR:IDENTITY_ARCHIVE_PURGE_EXHAUSTED`。审计快照保留 `media_purge`（`policy:"delete_face_capture_after_review"`，仅列被删 `face_capture` 摘要 `{source_type,file_type,size_bytes,sha256,key_ref}`）与 `media_archive`（`policy:"archive_after_invalidation"`，仅列本次归档 `id_photo` 摘要 `{side,source_type,file_type,size_bytes,sha256,key_ref,expires_at}`），均不含原始 storage key/URL；`face_verified=true` 优先派生 `verified`、真实驳回保留 `rejected`+原因，**存量兼容**：历史 #3827 已清理证件照不回溯恢复、`face_verified` 豁免（`side=other` 正反面前置/下单/免押）保留。`#3836` 证件变更后重新人脸核身、`#3876` 合并审核会话/Token CAS/行级决策、`#3887` 已认证且旧列空重新上传必须触发实名失效，全部保留；不误删其他用户/非实名业务媒体，既有 30 天孤儿 GC 与未审核自拍豁免不变，归档/当前证件照保留期内 GC 豁免。
* **状态保持**：支持 30 天免登录，提升用户回访体验。

### 2. 乐器租赁中心
* **分类与列表**：支持一级（乐器品类）与二级（品牌/型号）分类；支持按租金、品牌、库存状态等条件筛选排序。
* **详情展示**：多图轮播及视频介绍；详细展示参数（材质、尺寸、适用人群等）。
* **计费联动**：
    * **规格选择**：不同规格对应不同租金/押金。
    * **阶梯定价**：支持入门/专业/大师级分级定价。
    * **租期折扣**：支持 3/6/12 个月租期选择，12 个月自动触发 95 折。
* **租转售 (Rent-to-Own)**：明确标注“租满 12 个月归个人所有”的核心逻辑。

### 3. 订单与支付
* **押金三态与信用评测导入流程（#2327 S4 / #2352；#3163 评测暂停现行口径，取代 #2321 的确认页选择器方案）**：
  * **评测暂停（`PAYSCORE_ENFORCE=0` / 未设置，默认现行口径）**：`GET /api/config` 下发 `credit_assessment.enabled=false`；确认订单页只展示租金 + 乐器全额押金（**不含**信用评测文案/评测入口）→ 提交订单后**直接进入支付页**（不跳评测页、不展示评测入口/文案）；三档（`full` / `reduced` / `zero`）均不要求评测；`requires_assessment=false`；`POST /api/orders/:id/credit-assessment` 返回 HTTP 400 / `40002`「信用评测已停用」；支付闸门放行（不返回 `40320`）。
  * **恢复条件（启用期）**：Owner/ops 配置 `PAYSCORE_ENFORCE=true`（并完成 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 等支付分配置）后恢复启用期流程：确认页不含评测 → 提交订单后进入**独立信用评测页**（H5 `/credit-assessment?order_id=…`；weapp `pages-weapp/credit-assessment/index`）→ 评测完成进支付页；**评测标的金额 = 乐器原价**（固定值，不随档位变化）；状态落库 `credit_state`（pending/approved/rejected/expired）；三档一致要求 `approved`，未通过支付闸门返回 HTTP 403 / `40320`；该评测页 URL 作为**微信支付分申请提交地址**（S0 #2328）。
  * **三场景**：全额（押金=全额，小票有押金项）／零押金（**仅乐器全额押金=0 且通过零押金双证资格**，押金 0，**小票无押金项**）／差额（押金=`deposit_reduced`，**需 ≥2 位担保人**，小票有押金项）；未配置 `deposit_reduced` 或差额 ≥ 全额时不提供差额选项；`deposit_reduced=0` 是有效的零差额档（仍需 ≥2 位担保人）。
  * **确认页担保人材料（#3520 / #3585）**：确认页差额担保人新增表单必传「担保合同」照片（第三槽文案「担保合同*」，缺失提示「请上传担保合同」），并在担保人信息区提供「下载担保合同模板」入口（静态模板 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`）；**担保人身份证正/反面与担保合同照片均走通用上传 `POST /api/upload`**，不调用 `POST /api/user/id-photo` / `DELETE /api/user/id-photo`，不写入/不重置顾客本人身份证与实名审核状态；#3427 订单协议实例下载仍属独立链路，推荐信退役口径不变。
  * **资格**：
    - **零押金双证资格（#3163 / #3171 / #3827）**：乐器全额押金 = 0 **且** 顾客双证齐全 —— `id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 均非空）+ `face_verified=true` + `id_photo_other` 已上传 + `id_photo_other_verified=true`；不合格下单返回 HTTP 403 / `40301` + `data.reasons`（`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified` / `user_not_found` / `profile_not_ready`；前端降级 `load_failed`）；`id_photo_other_type`（`student` / `teacher` / `work` / `other`）仅作第二证件类型标签，不参与资格判定。
    - **差额档资格**：实名（身份证正/反 + 人脸核身）+ 第二证件已审核（未审核返回 HTTP 403 / `40313`）+ ≥2 担保人 + 支付差额（#3161），担保人在确认订单页选择并随下单提交；`deposit_credit_path` 由服务端固定为 `payscore`（单件与批量一致，客户端传值被忽略）。证件变更后新单需重新核身（既存订单豁免、照常支付/续期/归还/退款）。历史订单不追溯。差额档的担保人/担保协议新流程（模板/订单实例/签署审核，归属 #3427 / #3428 / #3429）保持现状、归属另一 Issue，本单不改其流程。
    - **#1867 内部免押资格：历史口径，已停用**（旧 internal 路径仅保留历史订单/旧客户端兼容；新 payscore 路径不再以内部资格作为零押金条件）。
  * **协议材料链（#3428/#3427）**：担保协议模板（按押金档启用，仅 `.docx` 可启用，同适用范围唯一启用版本）→ 服务端生成订单实例 PDF（含订单号/乐器/租期/金额/承租人/担保人六类要素，两端一致、可留痕；首次下载冻结，要素缺失 5xx）→ 担保人签字扫描件（PDF/图片 ≤10MB，顾客在签署页上传，weapp 支持相册/拍照）→ 员工 PC 审核（通过/驳回 + 驳回原因；重传回待审、幂等、旧原因归档）。模板与实例文件均存私有存储、仅经鉴权端点读取（禁止 `/uploads` 公开路径）；实例下载入口在订单详情「担保协议」卡片（#3427），签署件上传审核属 #3428，未通过审核的支付/发货门禁属 #3429。
* **首期汇总**：清晰展示“首月租金 + 押金”的总额。
* **微信支付集成**：支持微信支付（JSAPI 小程序内 / Native 扫码（H5 与 PC 浏览器））。运行时一律真实微信支付（#1719 移除模拟支付）。支付页支持后台配置的 waive/percent 优惠码（所有支付类型通用）：前端经 `/api/coupons/validate` 查询折后金额，最终扣款由后端重算；测试码生产停用。
* **支付记录**：每笔支付记录写入 `order_payment_records` 表，含 `out_trade_no`、`transaction_id`、金额、方式、状态，支持 PC 端 `/admin/payments` 页面对账。
* **退款处理**：押金退还和结算退款通过微信退款 API 原路退回，记录写入 `order_refund_records`。
  * **订单完成触发结算**（#1537）：`InspectReturn` good 验收 → `completed`，自动调用 `computeSettlement` 退款。**正常返还只退押金**（押金不含乐币，不涉及退乐币）；**提前归还**按券后实际租金 `R_after_coupon_actual` × 下单快照 `points_policy_snapshot` 比例重算上限，超额乐币退回原批次，再按分账户退现金；**取消订单**全额退还实际使用乐币为独立合法路径。展示与账本必须分列现金退款/乐币退还/退款合计，`refund_records` 的 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，禁止把两者混加为「退款·微信」。
  * **损坏流程**（#1544 / #3710）：`InspectReturn` damaged → `pending_damage_response`（客户必须响应）。接受 → 定稿即落结算/补缴；净退现金 → `deposit_refunding`（「结算处理中」）等待 `REFUND.SUCCESS` → `completed`，净补缴 → 立即 pending `payment_shortfall` 且 `completed`。拒绝 → `damage_appealing` → 商户管理员终裁 → 同上分流。
* **协议签署**：集成在线租用协议，确保租赁合规。

### 4. 维保服务门户
* **在线维修**：支持上传故障图片、描述问题；支持自送网点或上门取件选择。
* **维保记录**：实时追踪工单进度（已报修、维修中、已修复）。维修工单创建自动生成创建记录；维修过程可追加带照片/视频的进度记录，视频保留最新一条。

### 5. 个人中心
* **租约管理**：可视化展示当前租约、已租时长及**租转售进度条**。
* **资产所有权**：租满 12 个月后，支持查看/下载“电子所有权转移证明”。
* **我的收藏/地址**：管理意向商品及配送信息。
* **账号注销**：顾客可自助注销账号（`POST /api/user/account/cancel`）：独立确认页点击「注销账号」先弹二次确认对话框（`dialog.confirm`，标题「确认注销账号」，确认按钮「确认注销」），取消不发请求且保留表单，确认后提交（无需填写确认文本或登录密码；只读展示当前账号脱敏手机号与确认提示；H5 保留可选密码框、小程序不显示密码框，见 `docs/cases/h5-weapp-differences.md` A34；兼容旧客户端可选 `confirm_text`/`password`）；注销后 IAM 终态 `deleted`、微信绑定解绑、旧 token 立即失效、进行中订单与未结清账单阻断。语义见 `docs/ops/account-lifecycle.md`「自助注销」，接口见 `docs/spec/api/api.md` §2.4.2。

### 6. 购物车与批量下单 *
* **购物车管理**：支持将多个可租乐器加入购物车，按租户分组显示。
* **批量下单**：购物车中按租户分组，支持一键下单接入现有流程（登录→确认收货地址、支付押金）。
* **批量支付汇总（#3833）**：批量下单生成多笔订单（>1）时进入批量支付汇总页，展示全部订单与合计，并按状态逐单提供去支付/去评测入口（支付成功经 `return_path` 回到汇总页）；不得只跳首单支付页。
* **一键合并支付（#3880）**：批量支付汇总页支持微信支付 APIv3 合单支付（2–10 单），`order_ids` 一次发起并校验 **金额=待支付合计**；H5 合单 Native 二维码 / weapp 合单 JSAPI；**逐单入口保留**，混合评测/超限/加载失败时失败显式提示；合单回调逐子单记账且重放幂等，查询只走合单查询。
* **状态管理**：购物车数据存储于本地（localStorage），下单后自动清空。
* **用户隔离**：
  * 游客购物车：key `cart`
  * 登录用户购物车：key `cart_{user_id}`
  * 不同账户购物车互不影响
* **游客合并**：登录后若游客购物车与用户购物车均非空 → 弹窗询问「是否将之前的乐器合并到当前购物车？」
  * 确认 → 按 `instrument_id` 去重合并，清空游客购物车
  * 取消 → 保持用户购物车，清空游客购物车
* **阶梯计价**：购物车从 `pricing_v2.tiers` 读取阶梯配置，按租期天数分段计算租金

### 7. 公共浏览（游客模式） *
* **游客访问**：无需登录即可浏览乐器列表和详情。
* **租户筛选**：支持 URL 参数 `?tenant=` 过滤指定商户的乐器。

---

## 二、 商家管理端（PC端）

商家端面向具体的直营店或加盟网点，侧重于资产运营与订单处理。

### 1. 资产与库存管理
* **设备台账**：SN 码唯一标识管理，记录乐器分级、型号及折旧情况。
* **库存监控**：库存监控（`/site/stock`）仅 `merchant_admin` / `site_admin` 可见，负责价格/库存定价、删除/丢失恢复、库存管理与导入；实时查看网点在库/在租/维保状态。**库管工作台 `/warehouse` 保留给 `site_member`**（发货/确认收货/归还验收）。乐器列表员工可用，但价格字段与定价写入仅管理角色（`CanViewInstrumentPrice` / 写价格 403）。
* **所有权监控**：标记即将转售（租期满 12 个月）的资产。

### 2. 租赁业务管理
* **租约台账**：查看所有在租订单、到期时间、押金流水。
* **逾期预警**：自动标记逾期未归还资产，支持一键发送提醒。

### 3. 维保调度管理
* **工单列表**：展示网点所有维修工单；支持接单、分配师傅、确认取琴。
* **进度更新**：上传维修过程描述，同步至用户小程序端。
* **报价中心**：针对超出服务包范围的维修项进行线上报价。

### 4. 财务结算
* **佣金明细**：查看本网点租赁/维保业务的佣金结算状态。
* **流水报表**：支持按时间段导出业务收入明细。

### 5. 组织管理
* **网点管理**：树状展示网点列表，懒加载模式，支持创建顶级网点、查看详情、编辑、删除。
* **人员管理**：单入口 + 两 Tab（「直属成员（默认）」/「全体成员」，数据源 `GET /api/staff/members?scope=`；网点角色无 Tab，恒 `all`）；支持按姓名、网点与身份（管理员 / 员工 / 维修师）筛选，负责人可点击跳转至人员详情。**成员详情**：行点击打开成员详情抽屉，承载基础信息、身份、网点与**维修师档案**（bio/专长/照片）查看/编辑/补录；档案段落始终显示；无独立维修师档案入口（`/technician-profiles` 已下线 404）。平台管理员在本页只读（无创建/批量导入/创建维修师、无申请/邀请管理与直属成员管理入口）。

### 6. 用户与权限
* **用户创建**：创建用户时校验邮箱/手机号/登录名唯一性，冲突时弹出选择对话框。支持指定角色（site_member / site_admin / worker），未指定时首成员默认 site_admin，后续默认 site_member。
* **成员添加/邀请（v2 #3122；#3493/#3496/#3499 2026-12-14 修订）**：成员添加/邀请的权威用例见 [`docs/cases/member-invitation-v2.md`](../cases/member-invitation-v2.md)。lookup 分 create（未注册，审批后 IAM 建号；**邮箱选填**，`password_mode=none` 时有邮箱发邀请邮件设密、无邮箱不发邮件并由管理端生成绑定二维码+用户扫码走既有合并流程 X→Y；无绑定账户时先进入邀请专用简化注册页（仅姓名/手机号/协议，**免会员费、无身份证/第二证件/实名**）创建基础顾客 Y 后回 Bind 页确认合并；X 废止、姓名保留为组织昵称；`auto`/`manual` 初始密码直接激活）与 invite（已注册，接受后绑定）；默认需商户审批，`member:add` 可授予网点管理员免审批；同商户邀请免审批；一人可属于多个商户；员工申请表单不含照片；**员工自助开顾客账户**（AccountSelect「注册为顾客」/结算拦截→标准 `profile-complete` 两阶段注册）保留支付会员费。
* **用户编辑**：编辑用户信息，归属网点下拉框采用树状展示。
* **冲突处理**：唯一性冲突时提供选择对话框，支持"继续创建"或"选择已有用户"。
* **状态同步**：用户页面"从 IAM 同步"按钮同步 name、email、phone、role、status 到本地；新建用户默认 status=pending 与 IAM 一致。

---

## 三、 平台运营端（总控端）

平台端面向系统超级管理员，侧重于全局治理、租户管理及财务结算。

### 1. 商家与权限管理
* **商家准入**：审核加盟商家资料，收取入驻押金。
* **商户分类**：支持两种商户类型 —— **全权商户**（full）与 **受控商户**（controlled）。受控商户在商户层面设立中转地址（含电话），用户下单和归还时均使用中转地址，完全隔离消费者与商户之间的直接联系。
* **RBAC 权限**：配置各级组织管理员、网点管理员及维保人员权限。

### 2. 全局计费规则
* **定价矩阵**：配置不同级别乐器的租金系数、押金比例、续租折扣。
* **阶梯房租**：默认定价策略 —— 前 30 天基准价、31–180 天 95 折、180 天后 9 折；逾期按 1.5× 日租金计费（可在 promo_plan_details.overdue_discount 中配置）。
* **押金规则**：押金优先级为用户手动录入 > 总价 × 押金比例（默认 30%）> 日租金 × 押金倍率（默认 7×）。商户管理员可在定价策略中配置比例和倍率。网点管理员可手动覆盖押金金额。
* **维保服务包**：定义各级别乐器包含的免费维保内容（如大师级含专家精调）。

### 3. 支付管理
* **支付方式**：支持微信支付（JSAPI 小程序内 / Native 扫码（H5 与 PC 浏览器）），一律真实支付；支持优惠码（后台配置 waive/percent；前端查询校验接口，服务端重算）。**金额单位为分**（#1728，1 元 = 100 分）。
* **支付配置**：商户号、APIv3 密钥、证书序列号、私钥路径通过 `.env` 配置。回调地址需在微信商户平台设置白名单。
* **对账能力**：PC 端 `/admin/payments` 页面按时间/类别/方式/状态筛选支付记录，支持 CSV 导出，与微信商户平台对账单交叉比对。
* **退款管理**：押金退款和结算退款通过微信退款 API 原路退回，支持部分退款。退款失败触发站内通知 + 邮件告警。

### 4. 财务与结算中心
* **全局结算**：设置平台佣金比例（周结/月结）。
* **押金监管**：监管全平台押金流水，处理押金扣除或原路退还审核。

### 5. 资产全生命周期审计
* **流转轨迹**：查看单台资产从入库到转售的全路径轨迹。
* **统计大屏**：全局在租率、资产总估值、转售转化率等核心指标监控。

### 6. 媒体管理
* **图片/视频上传**：支持 JPEG/PNG/GIF/WebP/MP4/WebM/MOV 格式上传。展示图自动生成 1080×1440 WebP 缩略图；支持封面图（72×72 方形，列表使用）和海报图（max-width 1080px）。所有生成变体统一为 WebP Q0.8。
* **批次管理**：按 shipping/forwarding/accepting/returning/relaying/receiving/repaired 类型分组管理媒体。
* **展示设置**：指定某批次为乐器展示媒体，多图轮播 + 视频介绍。
* **视频缩略图**：上传视频后自动提取第 1 秒帧作为缩略图（需 FFmpeg）。
* **存储模式**：支持本地存储和 OSS 双模式，通过 `OSS_ENDPOINT`/`OSS_BUCKET` 环境变量切换。
* **上传大小限制**：namespace_admin 可配置图片（默认 10MB）/视频（默认 100MB）上限。
* **定时清理**：MediaCleanupService 扫描超期媒体（保留 5 年），输出待清理列表供管理员确认。

### 7. 审计日志
* **操作溯源**：记录所有 CRITICAL 和 HIGH 级别操作的审计日志（用户/商户/订单/站点/权限等变更）。
* **查询检索**：支持按时间范围、操作类型、资源类型、用户筛选。
* **RBAC 可见范围**：普通用户仅本人日志，网点管理员见本组织，租户管理员见全租户。
* **导出能力**：支持 CSV 格式导出审计日志。

---

## 四、 项目开发说明（参考）

* **架构模式**：采用前端分端口（小程序/PC端）+ 后端统一 API 架构。
* **身份底座**：集成 **Lin-IAM** 实现多租户隔离与白标化（White-labeling）适配。
* **核心逻辑**：
    * **租转售状态机**：由系统后台定时器自动执行。
    * **12个月计费计算器**：前端实时计算，后端签名校验防止篡改。

## 五、 会员与促销系统

### 5.1 会员级别

系统支持三级会员（初级/中级/高级），按跨商户累计消费金额自动升级，仅升级不降级。会员级别影响乐器租赁价格计算（loyalty 返点比例）。

**累计消费统计**：由 `services.CheckAndUpgradeLevel` 实时聚合（非 `users.total_spending` 字段，该字段仅作展示缓存）：
- 已完成订单实际租金（`settlements.actual_rent_amount`，已按实际租期折算，提前归还自动扣减）
- 续期支付（order_type='renewal'）
- 会员入会费（order_type='membership'，#1532）
- 维修工单支付（order_type='repair'）
- 扣除退款（`order_refund_records` status='refunded'）

聚合结果与 `membership_levels.min_amount` 比较，仅升级不降级。

**会员权益（#1830）**：三档会员权益文案由 namespace_admin 在 PC「系统管理 → 会员级别管理 → 权益」维护（`membership_level_benefits` 表，每档若干条 标题+说明，整档替换保存）。移动端「会员中心」按当前 `membership_level_id` 读取 `GET /api/membership/benefits` 渲染权益卡，等级变化后内容自动跟随；权益条目标题/说明文本仅作展示，实际返现/赠点数值以 rebate_config / gift_policies 等政策表为准（文案由运营维护，与政策配置可能不一致，需运营人工对齐）。

详细设计见 `docs/domains/membership.md`（域索引）。

### 5.2 乐币规则（Gift Policies）

> **用户可见命名（#1922）**：移动端/PC 界面统一展示为「**乐币**」（此前展示为「积分」）；内部字段名（`promo_points`、`gift_points_refunded` 等）与后端接口**不变**。

乐币规则是平台统一管理的点数规则配置，由 namespace_admin 在 PC「系统管理 → 乐币规则」维护（原「赠点策略」，#1945 合并），**分会员级别独立设置**（`level_id=0` 默认行兜底）。数值均为可调整配置，禁止硬编码（#1939 准则）。

> **余额口径（#1947/#1983）**：乐币余额 = **未过期批次 `point_batches.remaining_cents` 之和**（按 FIFO——先到期先扣消费；发放批次按「获取 + 有效期」归一化到次月首日 00:00 北京时间到期）。`users.promo_points` 快照列已在 #1983 阶段 2 **删除**，读路径统一 `SUM(未过期批次)`。
>
> **人工加赠（#1982）**：管理员在 PC 用户管理页「加赠乐币」（`POST /admin/user-management/:id/points-grant`）→ 新增 `source_type=manual` 批次，受同一有效期政策约束；操作人/原因写入乐币明细留痕。**原直接编辑 promo_points 已移除**。

**三项级别配置**（`gift_policies`）：
| 配置 | 说明 | 消费点 |
|------|------|--------|
| `pay_ratio` | 抵扣比例：仅 `rent`/`renewal` 可使用乐币；抵扣上限 ≤ floor(券后租金 `R_after_coupon` × 下单快照 `points_policy_snapshot` 比例)，且 ≤ 全局抵扣上限；整点使用；非 `rent`/`renewal` 类型 `max_gift_amount = 0` | 支付页抵扣上限 |
| `referral_ratio` | 裂变比例：被推荐人产生租金时，推荐人返佣 = floor(租金 × 推荐人级别 referral_ratio) | 被推荐人付款时发放 |
| `referral_reg_points` | 邀请奖：被推荐人注册成功后，发放给推荐人的乐币数（flat） | 注册完成时发放 |

**全局参数**（`system_settings`，PC「乐币规则」页全局参数卡片，`rebate:manage`，即时生效）：
| 配置键 | 默认 | 说明 |
|--------|------|------|
| `pay_ratio_max` | `1.0` | 抵扣上限，级别 `pay_ratio` 校验不得超过此值（硬上限 1.0） |
| `point_batch_validity_months` | `24` | 乐币有效期（月）；发放批次按 `获取 + 有效期` 归一化到次月首日 00:00（北京时间）后到期失效 |
| `point_expiry_reminder_days` | `30` | 到期提醒提前量（天） |

**退款差额结算规则**（付款 `R0 = C0 + A0` → 退款按实际租期重算券后租金 `R_after_coupon_actual`）：
- 仅 `rent`/`renewal` 可使用乐币；比例取下单快照 `points_policy_snapshot` 的 `ratio_snapshot`，1 乐币 = 1 元、整点使用；押金、物流费、补缴、维修、定损、丢失赔偿、会员费、罚金等一律禁止
- **正常返还只退押金**（押金不含乐币，不涉及退乐币，`gift_points_refunded = 0`）；**提前归还**：`p_cap = floor(R_after_coupon_actual × ratio_snapshot)`，`p_consumed = min(p_used, p_cap)`，`p_refund = p_used − p_consumed`（整点），超额乐币退回原批次（按消费逆序恢复，保留原到期日），现金按分账户核算
- **取消订单**全额退还实际使用乐币（整点）为独立合法路径，不套用提前归还差额法
- 展示/账本：API `cash_refundable` = 现金退款毛额、API `payable_shortfall` = 毛额缺口、`net_cash` = 执行口径（>0 退款、<0 补缴、=0 直接 completed）；落库 `settlements.cash_refundable` = 实际现金净退款；`gift_points_refunded` = 乐币退还面值；`total_refund` = API `cash_refundable`（现金退款毛额）+ 乐币退还面值；`refund_records` 的 `method=wechat_pay` 仅包含实际微信现金退款，乐币退还单列 `method=gift_points`，前端分列现金退款/乐币退还/退款合计，禁止混加为「退款·微信」
- 累计花销 `total_spending` 按 **C1（实付现金）** 累计，不含乐币面值（行业惯例：航司里程/信用卡积分均按实付；防乐币循环放大）
- **不再发放"退款返点给自己"**（`refund_ratio` 随 #1945 移除；旧 `points_policies.max_pay_ratio` 与 `membership_gift_ratios` 并入本策略）

> **权威口径**：会员晋升/乐币获取/使用/效期/裂变/退款结算/违约判定全部规则见 `docs/cases/membership.md`（M-00~M-08，手册权威，凡与旧文档冲突以该文件为准）。表结构见 `docs/spec/database/database.md` §2.45（gift_policies）。

---

## 六、 租金计算系统

### 6.1 计算引擎

租金计算由 `backend/services/rent_calculator.go` 和 `services/pricing.go`（v3 阶梯累加引擎）统一处理。

### v3 按天分段累加算法

租金不再采用单一折扣率×总天数，而是**按阶梯分段累加**：

```
总租金 = Σ(阶梯i的日费率 × 该阶梯覆盖的天数)
```

**示例**：租 70 天，日租金 ¥100，默认阶梯 [1-30 天 0% of, 31-180 天 5% of, 181+ 10% of]：
- 第 1 阶（1-30 天）：¥100 × 30 = ¥3,000
- 第 2 阶（31-70 天）：¥95 × 40 = ¥3,800
- **总计**：¥6,800

### 策略优先级

1. **商户自定义策略**（`MerchantPricingConfig`）— 优先采用
2. **系统默认策略**（`PricingTemplate` + `is_system_default=true`）— 无商户策略时使用

### 费用明细展示

支付确认页需展示：各阶明细（天数范围 × 日费 × 折扣 = 小计）→ 总租金 → 押金 → 物流费 → 乐币抵扣上限（仅 rent/renewal，基于券后租金）→ 现金差额

### 折扣要素
| 折扣类型 | 来源 | 说明 |
|---------|------|------|
| 阶梯折扣 | 阶梯定义 | 按天数分段累加（非统一折扣率），见 `docs/domains/membership.md` |
| 促销折扣 | promo_plan_details | 按 instrument_promo_overrides 判断是否适用 |
| 逾期费率 | promo_plan_details (overdue_discount) | 默认 1.5× 日租金 |

### 6.2 租金结算与点数

点数钱包、订单支付点数抵扣详见 `docs/domains/membership.md` 与 `docs/cases/membership.md` M-03。

**实际租金展示口径（#1918）**：订单详情「实际租金」天数——未归还订单按**下单租期**（含尾自然日，与下单定价 `CalculateDays` 一致）展示；已归还订单按实际占用天数（`delivered → returned`，`CalculateLeaseDays` ceil-hours/24、基数 1，#1738 统一口径）。「全部订单」列表总金额 = 租金 + 押金 + 运费，**含运费时列表项标注「含运费 ¥xx」**避免与用户"租金+押金"记忆不符。

**逾期费收取**：逾期费在**归还验收时统一收取**（`InspectReturn` 计算，`overdue_daily_fee` 或默认 1.5× 日租金），从押金扣除。不再有每日 01:00 自动扣款（`OverdueDeductionScheduler` 仅做 `expired` 状态转移），不产生 `overdue_charges` 挂账。详见 `docs/cases/cases.md §2.5`。

**订单完成结算（#3710 状态机与义务解耦）**：金额定稿入口（`AgreeDamage` / `ResolveAppeal` / `InspectReturn(good)` / `ConfirmSettlement` / `StaffRefundOrder`）在同一链路落最终结算快照 `settlements`：`net_cash<0` 立即幂等创建唯一 pending `payment_shortfall`（不再创建 pending `damage`），订单直接 `completed`（补缴不阻塞完成，完成后仍可见可付）；`net_cash>0` 发起现金退款后 `settlement.refund_status=refunding`、订单 `deposit_refunding`（「结算处理中」）等待 `REFUND.SUCCESS` 回调置 `completed`；仅乐币恢复成功/无现金退款直接 `completed`。`orders.deposit_refunded` 仅在退款侧完成且无真实 pending shortfall 时置 true。**正常返还只退押金**（押金不含乐币，不涉及退乐币，`p_refund = 0`）；**提前归还**按券后实际租金 `R_after_coupon_actual` × 下单快照 `points_policy_snapshot` 的 `ratio_snapshot` 重算上限 `p_cap = floor(R_after_coupon_actual × ratio_snapshot)`，`p_refund = p_used − min(p_used, p_cap)`（整点），超额乐币退回原批次（保留原到期日），乐币恢复 fail-closed（恢复额必须等于应退点数，失败回滚整个事务）；剩余现金按分账户走微信原路退款；取消订单全额退还实际使用乐币为独立合法路径；展示/账本分列现金退款/乐币退还/退款合计，`refund_records` 的 `method=wechat_pay` 仅含实际微信现金退款、乐币退还单列 `method=gift_points`；关单后 `total_spending += C1`（实付现金口径）；**不再发放退款返点**（#1945 取消"返点给自己"）。通知标题统一「结算通知」并按实际账户分列退乐币/退现金/补现金（不写「仅」），补缴通知仅围绕补缴义务、补缴成功独立幂等；财务/结算路径不再改写 `instruments.stock_status`（库存只由物理生命周期控制）；统一义务谓词仅含 pending `payment_shortfall` 与 `overdue_order`，账号注销 40922、新租/批量下单 409/40922 硬拦截，续租仅提示不阻断。`DepositRefundScheduler` 仅只读观察，不提前改订单/押金/库存/通知。详见 `docs/cases/cases.md §2.7` 与 `docs/cases/lease.md L-06`。

---

## 七、 通知设计规范（Notification Contract）

> 来源: #1595 续期通知不明确审计。所有通知生成点必须遵循 4 项规范。

### 7.1 强制清单

每条通知必须包含 4 项：

| # | 项目 | 说明 | 反例 |
|---|------|------|------|
| 1 | **Title 清晰** | 可辨识通知类型（"定损通知"、"续期成功"） | "系统通知" |
| 2 | **Content 含业务上下文** | 至少含乐器 SN 或关联信息 | "续期 30 天成功"（无乐器） |
| 3 | **ActionType + ActionData** | 前端可跳转查看详情 | 无 ActionType → 只读文字 |
| 4 | **RefID + RefType** | 关联业务实体（order/repair_request） | 空 |

### 7.2 ActionType 约定

| ActionType | 前端行为（MessageDetail.jsx） | 示例通知 |
|-----------|------|------|
| `order` | 查看订单详情按钮 | 续期成功、租赁完成、归还验收 |
| `damage_accept_reject` | 接受/拒绝定损按钮 | 定损通知 |
| `payment` | 支付按钮 | 需补付通知 |
| `repair_request` | 查看维修工单详情 | 报价、发回、重新报价 |
| `info` | 无按钮（纯信息） | 申诉结果（ref_type=appeal 时有"查看申诉结果"） |

### 7.3 ActionData JSON 约定

- `{"order_id": "..."}` — 订单类通知
- `{"damage_amount": X, "deposit": Y, "order_id": "..."}` — 定损类
- 必须包含跳转所需的最小字段（如 order_id）

### 7.4 通知受众与上下文隔离（#3824）

> 来源：#3824 A10 验收问题——同一账号兼有顾客与员工身份时，顾客侧「第二证件审核未通过」通知出现在员工后台小铃铛。

- **受众字段 `audience`**：`customer`（顾客身份/个人业务通知，含全部 `id_verify` 通知）或 `staff`（当前组织工作通知）；`staff` 必须带目标组织 `org_id`（接收人可登录的网点/商户组织）。存量未标记行（NULL/空）仅作为 `legacy` 兼容，不猜测性回填。
- **当前上下文（`scope=current`，默认）**：服务端按登录上下文过滤——`org_id` 为空（顾客上下文）只返回 `audience=customer`；`org_id` 非空（组织上下文）只返回 `audience=staff AND org_id=当前组织`。`legacy` 永不进入当前上下文，防止历史顾客通知泄漏到员工工作台。
- **全部消息（`scope=all`）**：仅返回当前账号本人的全部通知（跨组织与顾客身份），可按 `group=customer|org|legacy` 筛选；`legacy` 标注为「历史通知」。
- **未读与全部已读同口径**：`unread-count` 与 `mark-all-read` 复用同一查询谓词；默认只作用当前上下文，`scope=all` 为显式全量，标记已读不得影响其他上下文未读。单条详情/已读仅限本人。
- **来源标注**：列表逐项返回 `source_group` / `source_type` / `source_name` / `source_id`（顾客 / 某网点 / 商户 / 组织 / 历史通知）。
- **创建侧强制**：所有生产通知创建点必须显式写入受众与目标组织（`NotifyCustomer` / `NotifyStaff`）；禁止新增不设置 `Audience` 的通知；新增测试必须断言 `Audience` 与 `OrgID`。
- **跨端**：H5 / weapp 共用消息页提供「当前身份」与「全部消息」视图、来源筛选与徽标；PC 消息中心默认当前组织并提供全部消息切换；个人中心未读角标只跟当前上下文，切换登录点后刷新。

---
---

## 八、 新功能文档要求（强制）

> 来源： #1545 新功能审计——新功能完成后漏了 docs/cases 文档。

### 8.1 检查清单

每个新功能/新 API 实现后，Developer 必须确认：

- [ ] docs/cases/ 下是否有对应用例文档（YAML 前置块 + 流程说明）
- [ ] 如有新 API，api-coverage.sh 是否需要更新豁免或覆盖
- [ ] 如有新页面，checklist-verify.py 是否需要补控件映射

**反例**：#1545 平台管理员用户管理实现了 4 个 API + 1 个新页面，首次提交时无 docs/cases 文档，后续补充。

## 九、微信支付分押金与三档押金（#2327 S1–S4；#3163 评测暂停现行口径）

> **评测暂停（`PAYSCORE_ENFORCE=0` / 未设置，默认现行口径）**：信用评测暂停，三档均不要求评测，下单后直接进入支付页；`requires_assessment=false`；`credit_assessment.enabled=false`；评测端点返回 HTTP 400 / `40002`「信用评测已停用」；支付闸门放行。**恢复条件**：Owner/ops 配置 `PAYSCORE_ENFORCE=true`（并完成 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 等支付分配置）后恢复启用期评测流程（下单后进入独立评测页，三档一致要求 `approved`，未通过支付闸门返回 HTTP 403 / `40320`）。

- **三档押金：full / reduced / zero**（`orders.deposit_tier` 快照）：
  - `full` 恒可用；`reduced` 需配置第二档且 `0 < reduced < full`；`zero` 仅当乐器全额押金 = 0 且通过零押金双证资格（`id_card_ready` + `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`；不合格返回 HTTP 403 / `40301` + `data.reasons`，见 §一.3）。
  - 差额档（reduced）需「实名 + 第二证件已审核 + ≥2 担保人 + 支付差额」（#3161，第二证件未审核返回 HTTP 403 / `40313`），担保人在确认订单页选择并随下单提交；`deposit_credit_path` 由服务端固定为 `payscore`（单件与批量一致），客户端传值被忽略。证件变更后新单需重新核身（既存订单豁免）。差额档担保人/担保协议新流程（模板/实例/签署审核）归属另一 Issue（#3427 / #3428 / #3429）。
- **微信支付分评测（启用期，`PAYSCORE_ENFORCE=true`）**：下单后经 `POST /api/orders/:id/credit-assessment` 拉起评测；通过后 `orders.credit_state=approved`，按 `credit_risk_amount_cents`（= 减免额度）免押/减押；不通过则按原档位支付。**停用期（默认）**：`requires_assessment=false`，该端点返回 HTTP 400 / `40002`「信用评测已停用」，闸门放行。
- **零押金失败兜底（D4，仅启用期）**：zero 评测未通过时该订单**不可用**（不得回落到内部免押）；用户需改选 full/reduced 重新下单。
- **零押金资格 = 双证（#3163 / #3171 / #3827）**：`id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`；`id_photo_other_type` 仅类型标签不参与判定。**#1867 内部免押（D1）为历史口径，已停用**（不再以内部信用分或推荐信作为零押金条件）。
- **开关与能力位**：`PAYSCORE_ENFORCE` 默认 false（`false`/未设置 = 评测停用期，`true` = 启用期）；`GET /api/config` 下发 `credit_assessment.enabled` 同源取值（前端缺 key/旧后端按启用 fail-closed）。`PAYSCORE_ENABLED` 默认 false（mock provider，零网络请求）；上线前由 ops 配置 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 并置 true。
- 历史订单无 `deposit_tier` 快照时按 full 处理；不回溯改写已支付订单。


2027-01-01 实名认证重整目标语义（唯一权威）：`docs/cases/id-photos.md` 同名章节。
