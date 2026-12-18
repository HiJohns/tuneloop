// Package bindmsg renders request-body binding failures as user-facing Chinese
// messages.
//
// It is the single exit for `c.ShouldBindJSON` failures (#2603): handlers must
// never concatenate `err.Error()` (Go `encoding/json` / validator wording) into
// an API response. The raw text leaks internal phrasing such as
// `invalid character '\x17' in string`, which the PC/H5 clients treat as "no
// specific reason" and replace with a generic fallback — the user then cannot
// tell which field is wrong.
//
// The package is a leaf (no gin dependency) so it can be unit-tested directly.
package bindmsg

import (
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"unicode"

	"github.com/go-playground/validator/v10"
)

const (
	// messagePrefix opens every field-scoped message.
	messagePrefix = "参数不合法："
	// SyntaxMessage is used for malformed JSON bodies (control characters,
	// truncation, stray commas). It never names a field because the body as a
	// whole is unusable.
	SyntaxMessage = "请求体格式不正确，请检查后重试"
	// FallbackMessage is used when the error carries nothing we can name
	// (empty body, nil error, unknown decoder errors).
	FallbackMessage = "参数不合法，请检查后重试"
)

// Scope disambiguates JSON names whose user-facing wording differs by domain
// (#2604 D4). The global table keeps a single owner; a scope only overrides the
// few names that genuinely mean different things (`code` = 优惠码 in coupons but
// 角色编码 in roles; `name` = 名称 / 姓名 / 角色名称).
type Scope int

const (
	// ScopeDefault is the global wording (organization / content domain).
	ScopeDefault Scope = iota
	// ScopePerson covers person records: name→姓名, company→工作单位, title→职务.
	ScopePerson
	// ScopeRole covers role management: name→角色名称, code→角色编码.
	ScopeRole
	// ScopeWx covers WeChat login codes: code→微信授权码 (#2605 D4).
	ScopeWx
	// ScopeCategory covers category ordering payloads: items→分类列表 (#2605 D4).
	ScopeCategory
)

// scopeLabels holds the scoped overrides (5 entries, #2604 D3/D4). It is checked
// before the global table and never duplicates the global wording.
var scopeLabels = map[Scope]map[string]string{
	ScopePerson: {
		"name":    "姓名",
		"company": "工作单位",
		"title":   "职务",
	},
	ScopeRole: {
		"name": "角色名称",
		"code": "角色编码",
	},
	// #2605: the wx.login `code` and the category ordering `items` must not read
	// as 优惠码 / 乐器列表.
	ScopeWx: {
		"code": "微信授权码",
	},
	ScopeCategory: {
		"items": "分类列表",
	},
}

// Message translates a request-body binding error into a Chinese message that
// names the offending field. It never returns the original error text.
//
// Optional scopes (added by #2604) select domain-specific wording; with no
// scope the behaviour is byte-identical to #2603.
//
// Mapping (locked by #2603 Decision Lock D2):
//
//	validator `required`                        → 参数不合法：<称呼>不能为空
//	validator `email`                           → 参数不合法：<称呼>格式不正确
//	validator `uuid` / `uuid4`                  → 参数不合法：<称呼>不是合法的唯一标识
//	validator numeric tags (`gte`/`lte`/…)      → 参数不合法：<称呼>取值不合法
//	validator `oneof`                           → 参数不合法：<称呼>取值不在允许范围内
//	validator other tags                        → 参数不合法：<称呼>不合法
//	*json.UnmarshalTypeError                    → 参数不合法：<称呼>类型不正确
//	*json.SyntaxError                           → 请求体格式不正确，请检查后重试
//	anything else (io.EOF, unexpected EOF, nil) → 参数不合法，请检查后重试
func Message(err error, scopes ...Scope) string {
	return render(joinScope(scopes), "", err)
}

// MessageScoped renders a binding failure with endpoint-scoped field labels.
//
// Scoped labels only override fields whose JSON name carries a different
// meaning in the given endpoint (#2608): `items` is 乐器列表 for
// `inventory.BatchUpdateRent` but 权益项 for
// `membership_benefits.UpdateLevelBenefits`. The global table stays the single
// owner; a scope only supplies overrides. An unknown/empty scope falls back to
// the global table, so `Message(err)` keeps the exact #2603 semantics.
func MessageScoped(scope string, err error) string {
	return render(ScopeDefault, scope, err)
}

// render is the single rendering path shared by Message / MessageScoped: one
// error → one Chinese sentence, with the field 称呼 resolved by `label`.
func render(scope Scope, endpoint string, err error) string {
	if err == nil {
		return FallbackMessage
	}
	label := func(field string) string { return fieldLabel(scope, endpoint, field) }

	var validationErrs validator.ValidationErrors
	if errors.As(err, &validationErrs) && len(validationErrs) > 0 {
		fe := validationErrs[0]
		fieldLabel := label(fe.Field())
		switch fe.Tag() {
		case "required":
			return messagePrefix + fieldLabel + "不能为空"
		case "email":
			return messagePrefix + fieldLabel + "格式不正确"
		case "uuid", "uuid4":
			return messagePrefix + fieldLabel + "不是合法的唯一标识"
		case "numeric", "number", "gte", "lte", "gt", "lt", "min", "max":
			return messagePrefix + fieldLabel + "取值不合法"
		case "oneof":
			return messagePrefix + fieldLabel + "取值不在允许范围内"
		default:
			return messagePrefix + fieldLabel + "不合法"
		}
	}

	var typeErr *json.UnmarshalTypeError
	if errors.As(err, &typeErr) {
		field := strings.TrimSpace(typeErr.Field)
		if field == "" {
			return FallbackMessage
		}
		return messagePrefix + label(field) + "类型不正确"
	}

	var syntaxErr *json.SyntaxError
	if errors.As(err, &syntaxErr) {
		return SyntaxMessage
	}

	return FallbackMessage
}

// FieldLabel returns the user-facing Chinese name of a request field.
//
// `field` may be a JSON name (`instrument_sn`) or a Go struct field name
// (`InstrumentSN`); both resolve to the same label. Unregistered fields fall
// back to the JSON snake_case name so that a freshly added field still reads as
// an API name — never as a Go identifier such as `ManagerPhone`.
func FieldLabel(field string, scopes ...Scope) string {
	return fieldLabel(joinScope(scopes), "", field)
}

// FieldLabelScoped is FieldLabel with endpoint-scoped overrides applied first.
// Scoped labels win only for fields listed in bindFieldLabelsScoped[scope];
// everything else resolves through the global table (#2608 D6).
func FieldLabelScoped(scope, field string) string {
	return fieldLabel(ScopeDefault, scope, field)
}

// fieldLabel resolves one field name to its 称呼. Precedence:
// endpoint override (#2608) → enum scope override (#2604/#2605) → global table.
func fieldLabel(scope Scope, endpoint, field string) string {
	field = strings.TrimSpace(field)
	if field == "" {
		return ""
	}
	// validator reports dive elements as `IDs[0]`; the label belongs to the
	// slice itself (#2604 D9 — controlled exception to #2603 D4, reachable only
	// because instrument.go binds `required,dive,required`).
	if base, ok := stripIndexSuffix(field); ok {
		field = base
	}
	resolve := func(key string) (string, bool) {
		if endpoint != "" {
			if scoped, ok := bindFieldLabelsScoped[endpoint]; ok {
				if label, ok := scoped[key]; ok && label != "" {
					return label, true
				}
			}
		}
		if label, ok := scopeLabels[scope][key]; ok {
			return label, true
		}
		if label, ok := bindFieldLabels[key]; ok {
			return label, true
		}
		return "", false
	}
	if label, ok := resolve(field); ok {
		return label
	}
	snake := camelToSnake(field)
	if label, ok := resolve(snake); ok {
		return label
	}
	return snake
}

// joinScope returns the last explicitly provided scope (callers pass at most
// one). Unknown scopes fall back to the global wording.
func joinScope(scopes []Scope) Scope {
	if len(scopes) == 0 {
		return ScopeDefault
	}
	return scopes[len(scopes)-1]
}

// stripIndexSuffix turns `IDs[0]` / `IDs[12]` into `IDs`.
func stripIndexSuffix(field string) (string, bool) {
	open := strings.IndexByte(field, '[')
	if open <= 0 || !strings.HasSuffix(field, "]") {
		return field, false
	}
	if _, err := strconv.Atoi(field[open+1 : len(field)-1]); err != nil {
		return field, false
	}
	return field[:open], true
}

// bindFieldLabelsScoped is the single owner of endpoint-scoped 称呼 overrides
// (#2608 D6). A field lands here only when the same JSON name means different
// things in different endpoints; the global table must never be bent to one
// endpoint. Rule of Three: one real conflict, one scope.
var bindFieldLabelsScoped = map[string]map[string]string{
	"membership_benefits": {
		"items": "权益项",
	},
	// #2771: 批量导入的 session_id 指「导入会话」，与全局的「支付会话」语义不同
	// （#2608 D6：同名字段不同语义必须走端点作用域覆盖）。
	"instrument_batch_import": {
		"session_id": "导入会话",
	},
	// #2883: 同名字段跨端点语义不同，只能走端点作用域，禁止把全局表弯向某一边
	// （D1/D5：全局 code 仍是优惠码、ids 仍是乐器列表、identifier 仍是登录账号，
	// level_id 仍是会员等级；这里只覆盖对应的邀请/批量/乐器入口）。
	"instrument": {
		"level_id": "乐器级别",
	},
	"user_batch": {
		"ids": "用户列表",
	},
	"staff_invite": {
		"code":       "邀请码",
		"identifier": "手机号或邮箱",
	},
	"member_invite": {
		"identifier": "手机号或邮箱",
	},
}

// bindFieldLabels is the single owner of field→称呼 mapping (#2603 D1/D3).
// Every label must be free of ASCII letters: the response is consumed by
// Chinese users and asserted by R1/R2 with `[A-Za-z]` counting 0.
var bindFieldLabels = map[string]string{
	// 组织 / 网点（site.go）
	"name":             "名称",
	"address":          "地址",
	"type":             "类型",
	"latitude":         "纬度",
	"longitude":        "经度",
	"phone":            "手机号",
	"postal_code":      "邮编",
	"business_hours":   "营业时间",
	"parent_id":        "父级网点",
	"manager_id":       "管理员",
	"manager_name":     "管理员姓名",
	"manager_username": "管理员账号",
	"manager_email":    "管理员邮箱",
	"manager_phone":    "管理员手机号",
	"transit_site_id":  "中转网点",
	"merchant_id":      "商户",

	// 账户 / 组织（iam_proxy.go）
	"email":           "邮箱",
	"username":        "账号",
	"password":        "密码",
	"role":            "角色",
	"skip_activation": "跳过激活",
	"id":              "编号",

	// 乐器（instrument.go）
	"stock_status": "库存状态",
	"quantity":     "数量",

	// 仓储（warehouse.go）
	"tracking_number":         "物流单号",
	"company":                 "物流公司",
	"shipped_at":              "发货时间",
	"shipping_fee":            "物流费",
	"delivered_at":            "收货时间",
	"instrument_sn":           "乐器序列号",
	"scan_time":               "验收时间",
	"condition":               "乐器状况",
	"notes":                   "备注",
	"damage_amount":           "定损金额",
	"damage_description":      "损坏说明",
	"overdue_fee":             "逾期费",
	"additional_shipping_fee": "追加物流费",
	"photos":                  "照片",

	// 库存（inventory.go）
	"asset_id":                "资产",
	"from_site_id":            "调出网点",
	"to_site_id":              "调入网点",
	"items":                   "乐器列表",
	"daily_rent":              "日租金",
	"deposit":                 "押金",
	"deposit_reduced_enabled": "减免押金开关",
	"deposit_reduced":         "减免后押金",
	"overdue_daily_fee":       "逾期日租金",
	"reason":                  "原因",

	// 申诉（appeal.go）
	"decision":         "处理决定",
	"adjust_amount":    "调整金额",
	"comment":          "意见",
	"damage_report_id": "定损单",
	"appeal_reason":    "申诉原因",

	// 属性（property.go）
	"property_type":       "属性类型",
	"unit":                "单位",
	"description":         "描述",
	"options":             "可选值",
	"scope_type":          "取值范围",
	"related_category_id": "关联分类",
	"related_property_id": "关联属性",
	"property_id":         "属性",
	"property_name":       "属性名称",
	"value":               "属性值",
	"new_value":           "新值",
	"source_value":        "原值",
	"target_value":        "目标值",

	// 内容（banner.go / mall_image.go）
	"image_url":  "图片地址",
	"link_url":   "链接地址",
	"title":      "标题",
	"sort_order": "排序",
	"status":     "状态",
	"bg_color":   "背景色",

	// 支付 / 营销（wechatpay_prepay.go / renewal.go / coupon_pricing.go / payment_calculate.go）
	"order_id":        "订单",
	"order_type":      "订单类型",
	"amount":          "金额",
	"open_id":         "微信身份标识",
	"gift_used":       "乐币抵扣",
	"session_id":      "支付会话",
	"coupon_code":     "优惠码",
	"deposit_tier":    "押金档位",
	"guarantor_ids":   "担保人列表",
	"out_trade_no":    "商户订单号",
	"additional_days": "续租天数",
	"code":            "优惠码",
	"amount_cents":    "金额",

	// ---- #2604 扩面：账户 / 注册 ----
	"identifier":     "登录账号",
	"nickname":       "昵称",
	"wx_code":        "微信授权码",
	"exchange_token": "微信授权凭证",
	"ref":            "推荐码",
	"agreed_terms":   "协议同意",

	// ---- #2604 扩面：权限 / 角色 ----
	"cus_perm_codes":        "权限项列表",
	"role_code":             "角色编码",
	"auto_generate":         "自动生成密码",
	"force_password_change": "强制修改密码",

	// ---- #2604 扩面：身份 / 证件 ----
	"biz_token":           "核身凭证",
	"id_card_no":          "身份证号",
	"id_card_expire":      "身份证有效期",
	"id_card_authority":   "身份证签发机关",
	"id_card_address":     "身份证地址",
	"real_name":           "真实姓名",
	"id_photo_front":      "证件正面照",
	"id_photo_back":       "证件反面照",
	"other_cert_photo":    "其它证件照",
	"id_photos":           "证件照",
	"id_photo_other_type": "其它证件类型",
	"storage_key":         "文件标识",
	"side":                "证件面",

	// ---- #2604 扩面：确认 / 结算 ----
	"confirm_type":       "确认方式",
	"confirm_target":     "确认目标",
	"action_type":        "操作类型",
	"action_target_id":   "操作对象",
	"receiver_type":      "收款方类型",
	"receiver_account":   "收款方账号",
	"profit_share_ratio": "分成比例",
	"is_enabled":         "启用开关",

	// ---- #2604 扩面：乐器 / 媒体 / 价格 ----
	"ids":             "乐器列表",
	"batch_type":      "批次类型",
	"is_display":      "展示开关",
	"object_type":     "对象类型",
	"object_id":       "对象标识",
	"files":           "文件列表",
	"file_key":        "文件标识",
	"file_type":       "文件类型",
	"template_id":     "价格模板",
	"config":          "配置项",
	"base_daily_rate": "基础日租金",
	"overrides":       "覆盖项",

	// ---- #2604 扩面：用户 / 地址 ----
	"membership_level_id": "会员等级",
	"recipient_name":      "收件人",
	"province":            "省份",
	"city":                "城市",
	"district":            "区县",
	"detail":              "详细地址",
	"is_default":          "默认地址",

	// ---- #2604 扩面：邮件 ----
	"host":    "邮件服务器",
	"port":    "端口",
	"from":    "发件邮箱",
	"use_tls": "加密传输",
	"enabled": "启用状态",

	// ---- #2604 扩面：通用 ----
	"user_id": "用户编号",

	// ---- #2605 扩面：人员 / 微信 ----
	"position":   "职位",
	"site_id":    "网点",
	"user_type":  "用户类型",
	"bio":        "个人简介",
	"new_users":  "新成员列表",
	"roles":      "角色列表",
	"user_ids":   "用户列表",
	"openid":     "微信身份标识",
	"to_user_id": "目标用户",

	// ---- #2605 扩面：商户 ----
	"merchant_type":        "商户类型",
	"transit_address":      "中转地址",
	"transit_phone":        "中转联系电话",
	"transit_contact_name": "中转联系人",
	"admin_uid":            "管理员标识",
	"admin_name":           "管理员姓名",
	"admin_username":       "管理员账号",
	"admin_email":          "管理员邮箱",
	"admin_phone":          "管理员手机号",

	// ---- #2605 扩面：分类 ----
	"icon":    "图标",
	"visible": "是否可见",
	"sort":    "排序值",

	// ---- #2605 扩面：租约 / 押金 ----
	"instrument_id":    "乐器",
	"start_date":       "起租日期",
	"end_date":         "到期日期",
	"monthly_rent":     "月租金",
	"deposit_amount":   "押金金额",
	"lease_id":         "租约",
	"transaction_date": "交易日期",
	// #2608 回填合并：绑定失败文案覆盖到的字段（本单 14 处站点）
	"rent_discount":               "租金折扣",
	"deposit_discount":            "押金折扣",
	"shipping_discount":           "物流费折扣",
	"max_amount":                  "最高优惠金额",
	"valid_from":                  "生效时间",
	"valid_to":                    "失效时间",
	"policy_id":                   "折扣策略",
	"max_uses":                    "最大使用次数",
	"expires_at":                  "过期时间",
	"level_id":                    "会员等级",
	"pay_ratio":                   "乐币抵扣比例",
	"referral_ratio":              "推荐奖励比例",
	"referral_reg_points":         "推荐注册赠点",
	"is_active":                   "启用状态",
	"pay_ratio_max":               "最高抵扣比例",
	"point_batch_validity_months": "乐币有效期月数",
	"point_expiry_reminder_days":  "到期提醒提前天数",
	"scope_id":                    "作用范围",
	"max_pay_ratio":               "最高抵扣比例",
	"valid_days":                  "有效天数",
	"override_type":               "推广类型",
	"content":                     "推广内容",
	"min_amount":                  "最低消费金额",
	"opt_in":                      "返点开关",
	"emails":                      "收件邮箱",
	"cooldown_minutes":            "冷却间隔",
	"webhook_enabled":             "企业微信通知开关",
	"webhook_url":                 "企业微信通知地址",
	"url":                         "通知地址",

	// ---- #2883 扩面：身份 / 邀请 / 维修 / 发票 / 标签 / 其他 ----
	// 语义唯一或跨域中性的字段走全局表；同名字段跨端点异义的 4 个字段
	// （level_id / ids / code / identifier）只在 bindFieldLabelsScoped 覆盖，
	// 全局条目保持原义（D1/D2/D3）。
	"sub":                      "用户主体标识",
	"tenant_id":                "租户",
	"org_id":                   "组织",
	"new_password":             "新密码",
	"to":                       "收件邮箱",
	"experience":               "工作经历",
	"direction":                "方向",
	"worker_id":                "维修师傅",
	"video_url":                "视频地址",
	"desensitized_description": "脱敏描述",
	"forwarded_to":             "转发对象",
	"key":                      "键名",
	"property_resolutions":     "属性处理项",
	"sn":                       "乐器序列号",
	"responsible_party":        "责任方",
	"controlled_site_id":       "受控网点",
	"tracking_company":         "物流公司",
	"order_ids":                "订单列表",
	"groups":                   "分组",
	"source_label_ids":         "来源标签",
	"target_label_id":          "目标标签",
	"token":                    "令牌",
	"action":                   "操作",

	// ---- #3028 扩面：乐器创建 / 维修指派 / 微信手机号 / 分段物流 / 加价 /
	// 评价 / 续租计算 / 会话续期 / 扫码合并 ----
	// 这 11 个字段都带 `binding:"required"`，绑定失败已经走 bindmsg.Message*(err)
	// （#2881），但表里没有条目 → fieldLabel 回落 JSON snake 名，用户看到的是
	// 「参数不合法：leg不能为空」这类 ASCII 文案。语义唯一（无同名异义），
	// 因此只进全局表，bindFieldLabelsScoped 不动（#3028 D2）。
	"category_id":     "分类",
	"technician_id":   "维修师傅",
	"encrypted_data":  "手机号密文",
	"iv":              "加密向量",
	"leg":             "物流段数",
	"new_quote_cents": "新报价金额",
	"incurred_cents":  "已发生金额",
	"adjust_type":     "加价类型",
	"adjust_note":     "加价说明",
	"rating":          "评分",
	"days":            "租赁天数",
	"refresh_token":   "刷新令牌",
	"merge_ticket":    "合并凭证",

	// ---- #3030 扩面：类型错误面（`*json.UnmarshalTypeError`）称呼收口 ----
	// 这些字段没有 required 标记，但客户端发错 JSON 类型时 bindmsg 会点名；
	// 未登记则回落 JSON snake 名（如「参数不合法：message类型不正确」）。
	// 语义取中性称呼（同名异义两端同样成立），只进全局表，不动
	// bindFieldLabelsScoped（D2）；未登记字段仍回落 JSON 名（D3，政策不变）。
	"alias":                  "别名",
	"assessed_at":            "评估时间",
	"batch_id":               "批次",
	"category":               "类别",
	"client_type":            "客户端类型",
	"compensation_cents":     "赔偿金额",
	"confirmed":              "确认状态",
	"contact_name":           "联系人",
	"context":                "上下文",
	"courier_company":        "快递公司",
	"damaged":                "是否损坏",
	"date_from":              "起始时间",
	"date_to":                "结束时间",
	"delivery_address":       "收货地址",
	"deposit_credit_path":    "押金抵扣方式",
	"deposit_waived":         "免押金标记",
	"discount_code":          "优惠码",
	"duration":               "工期",
	"gift_points_used":       "乐币抵扣数量",
	"has_damage":             "是否损坏",
	"images":                 "图片",
	"invoice_file":           "发票文件",
	"keyword":                "关键词",
	"kind":                   "类型",
	"level":                  "级别",
	"logistics_fee":          "物流费",
	"logistics_fee_cents":    "物流费",
	"material_fee":           "材料费",
	"message":                "错误信息",
	"note":                   "备注",
	"number":                 "单号",
	"payload":                "订单内容",
	"payment_method":         "支付方式",
	"photo":                  "照片",
	"photo_keys":             "照片列表",
	"poster":                 "海报",
	"pricing":                "价格配置",
	"priority":               "优先级",
	"properties":             "属性列表",
	"quote_logistics_cents":  "报价物流费",
	"quote_material_cents":   "报价材料费",
	"quote_repair_cents":     "报价维修费",
	"recommendation_letter":  "推荐信",
	"redirect_url":           "跳转地址",
	"refund_method":          "退款方式",
	"rent_days":              "租赁天数",
	"repack_company":         "重新包装物流公司",
	"repack_tracking_number": "重新包装物流单号",
	"reply":                  "回复内容",
	"resource_type":          "资源类型",
	"return_company":         "发回物流公司",
	"return_tracking_number": "发回物流单号",
	"returned_at":            "归还时间",
	"route":                  "页面路径",
	"second_doc_type":        "第二证件类型",
	"service_fee":            "服务费",
	"signature":              "签名",
	"specifications":         "规格",
	"stack":                  "错误堆栈",
	"state":                  "状态参数",
	"total_price":            "总价",
	"transit_logistics_fee":  "中转物流费",
	"transit_order_number":   "中转单号",
	"transit_service_fee":    "中转服务费",
	"unpack_photos":          "拆包照片",
	"user_agent":             "客户端标识",
	"user_burden_cents":      "用户承担金额",
	"user_instrument_id":     "用户乐器",
	"user_ratio":             "用户承担比例",
	"version":                "版本号",
	"video":                  "视频",
	"wx_openid":              "微信身份标识",
}

// camelToSnake converts a Go struct field name into its JSON snake_case name.
//
// Run-scoped acronyms are kept as one token: `RelatedCategoryID` →
// `related_category_id`, `InstrumentSN` → `instrument_sn`.
//
// Plural acronyms are normalised first (#2604): `IDs` → `ids`, `UserIDs` →
// `user_ids` — without it the final acronym letter before the plural `s` opened
// a new word (`i_ds`), which leaked ASCII into user-visible messages.
func camelToSnake(s string) string {
	if s == "" {
		return ""
	}
	s = normalizePluralAcronym(s)
	runes := []rune(s)
	var b strings.Builder
	b.Grow(len(s) + 4)
	for i, r := range runes {
		if unicode.IsUpper(r) {
			if i > 0 {
				prev := runes[i-1]
				nextIsLower := i+1 < len(runes) && unicode.IsLower(runes[i+1])
				if unicode.IsLower(prev) || unicode.IsDigit(prev) || (unicode.IsUpper(prev) && nextIsLower) {
					b.WriteRune('_')
				}
			}
			b.WriteRune(unicode.ToLower(r))
			continue
		}
		b.WriteRune(r)
	}
	return b.String()
}

// normalizePluralAcronym rewrites a trailing plural acronym so that its last
// uppercase letter does not start a new snake_case word:
//
//	IDs      → Ids      → ids
//	UserIDs  → UserIds  → user_ids
//	URLs     → urls     (all-uppercase words stay one token)
//	TransitSiteID → unchanged (no plural `s`)
func normalizePluralAcronym(s string) string {
	n := len(s)
	if n < 3 || s[n-1] != 's' || !isASCIIUpper(s[n-2]) || !isASCIIUpper(s[n-3]) {
		return s
	}
	allUpper := true
	for i := 0; i < n-1; i++ {
		if !isASCIIUpper(s[i]) {
			allUpper = false
			break
		}
	}
	if allUpper {
		return strings.ToLower(s)
	}
	return s[:n-2] + strings.ToLower(s[n-2:])
}

func isASCIIUpper(b byte) bool { return b >= 'A' && b <= 'Z' }
