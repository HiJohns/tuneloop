package models

import (
	"github.com/google/uuid"
	"github.com/lib/pq"
	"gorm.io/gorm"
	"time"
)

type User struct {
	ID            string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	IAMSub        string `gorm:"type:varchar(255);not null;-:migration" json:"iam_sub"`
	TenantID      string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID         string `gorm:"type:uuid;index;not null" json:"org_id"`
	Username      string `gorm:"type:varchar(255)" json:"username"`
	Nickname      string `gorm:"type:varchar(64)" json:"nickname"`
	Name          string `gorm:"type:varchar(255)" json:"name"`
	Phone         string `gorm:"type:varchar(50)" json:"phone"`
	Email         string `gorm:"type:varchar(255)" json:"email"`
	CreditScore   int    `gorm:"default:600" json:"credit_score"`
	DepositMode   string `gorm:"type:varchar(20);default:'standard'" json:"deposit_mode"` // 已弃用，仅用于兼容旧数据，勿写入新值
	IsShadow      bool   `gorm:"default:true" json:"is_shadow"`
	IsSystemAdmin bool   `gorm:"default:false" json:"is_system_admin"`
	Status        string `gorm:"type:varchar(20);default:'pending'" json:"status"`
	Position      string `gorm:"type:varchar(100)" json:"position"`
	// #2626: Role 是派生主角色（兼容旧读路径，禁止独立赋值）；Roles 是 IAM
	// functional_roles ∪ 派生主角色的多值镜像 —— 派生自 IAM，禁止独立写。
	Role                string   `gorm:"type:varchar(50)" json:"role"`
	Roles               []string `gorm:"type:jsonb;serializer:json;not null;default:'[]'" json:"roles"`
	ForcePasswordChange bool     `gorm:"default:false" json:"force_password_change"`
	AvatarURL           string   `gorm:"type:varchar(500)" json:"avatar"`
	IsProfileCompleted  bool     `gorm:"default:false" json:"is_profile_completed"`
	MembershipLevelID   *int     `gorm:"type:int" json:"membership_level_id"`
	TotalSpending       Cents    `gorm:"type:bigint;default:0" json:"total_spending"`
	PrepaidPoints       Cents    `gorm:"type:bigint;default:0" json:"-"` // deprecated (#1531)
	// PromoPoints removed in #1983 (stage 2): points balance = SUM(point_batches.remaining_cents).
	OnboardingCompleted  bool       `gorm:"default:false" json:"onboarding_completed"`
	IdPhotoFront         *string    `gorm:"type:varchar(500)" json:"id_photo_front"`
	IdPhotoBack          *string    `gorm:"type:varchar(500)" json:"id_photo_back"`
	IdPhotoOther         *string    `gorm:"type:varchar(500)" json:"id_photo_other"`
	IdPhotoOtherType     *string    `gorm:"type:varchar(50)" json:"id_photo_other_type"`  // #1807: 第三证件类型（student/teacher/work/other）
	IntroLetterURL       *string    `gorm:"type:varchar(500)" json:"intro_letter_url"`    // #2057 裁定3: 学生证作为第二证件时的介绍信
	Bio                  string     `gorm:"type:text" json:"bio"`                         // #2073: 全员富文本简介
	IdPhotoOtherVerified bool       `gorm:"default:false" json:"id_photo_other_verified"` // #1924: 第二证件审核通过（类型由审核员指定）
	RealName             *string    `gorm:"type:varchar(64)" json:"real_name"`
	IdCardNo             *string    `gorm:"type:varchar(18)" json:"id_card_no"`
	IdCardExpire         *string    `gorm:"type:varchar(20)" json:"id_card_expire"`     // #1807: 身份证有效期（YYYY-MM-DD 或「长期」），员工审核时按证件照填写
	IdCardAuthority      *string    `gorm:"type:varchar(100)" json:"id_card_authority"` // #1807: 签发机关（员工审核填写）
	IdCardAddress        *string    `gorm:"type:varchar(200)" json:"id_card_address"`   // #1807: 证件住址（员工审核填写）
	FaceVerified         bool       `gorm:"default:false" json:"face_verified"`
	FaceVerifiedAt       *time.Time `gorm:"column:face_verified_at" json:"face_verified_at"`
	FaceVerifyMethod     *string    `gorm:"type:varchar(10)" json:"face_verify_method"` // #1789 T1: tencent=自动比对 / manual=人工审核（信息变更时清除）
	RefCode              string     `gorm:"type:varchar(16)" json:"ref_code"`
	DeletedAt            *time.Time `gorm:"index" json:"deleted_at"`
	CreatedAt            time.Time  `json:"created_at"`
	UpdatedAt            time.Time  `json:"updated_at"`
}

// FaceCaptureBatch (#1789 T1): 实名核身自拍采集批次（人工审核用）。
// 状态机：pending（待审核）→ approved（通过）/ rejected（驳回可重新采集）。
type FaceCaptureBatch struct {
	ID           string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID       string     `gorm:"type:uuid;not null;index:idx_face_capture_batches_user" json:"user_id"`
	Status       string     `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`    // draft/pending/approved/rejected
	Kind         string     `gorm:"type:varchar(20);not null;default:'registration'" json:"kind"` // #1924: registration / second_doc (+ legacy identity)
	RejectReason *string    `gorm:"type:text" json:"reject_reason,omitempty"`
	SubmittedAt  time.Time  `gorm:"not null;default:now()" json:"submitted_at"`
	ReviewedBy   *string    `gorm:"type:varchar(255)" json:"reviewed_by,omitempty"` // 平台员工（本地 users 缓存 name/ID）
	ReviewedAt   *time.Time `json:"reviewed_at,omitempty"`
	CreatedAt    time.Time  `json:"created_at"`

	// #3876 merged identity review session + row-level decisions + token CAS.
	IncludesSecondDoc      bool       `gorm:"column:includes_second_doc;not null;default:false" json:"includes_second_doc"`
	ReviewSessionTokenHash *string    `gorm:"column:review_session_token_hash;type:varchar(64)" json:"-"`
	ReviewSessionExpiresAt *time.Time `gorm:"column:review_session_expires_at" json:"review_session_expires_at,omitempty"`
	ReviewerID             *string    `gorm:"column:reviewer_id;type:varchar(255)" json:"reviewer_id,omitempty"`
	ReviewOpenedAt         *time.Time `gorm:"column:review_opened_at" json:"review_opened_at,omitempty"`
	PrimaryDecision        *string    `gorm:"column:primary_decision;type:varchar(16)" json:"primary_decision,omitempty"`
	SecondDocDecision      *string    `gorm:"column:second_doc_decision;type:varchar(16)" json:"second_doc_decision,omitempty"`
	PrimaryRejectCode      *string    `gorm:"column:primary_reject_code;type:varchar(40)" json:"primary_reject_code,omitempty"`
	PrimaryRejectReason    *string    `gorm:"column:primary_reject_reason;type:text" json:"primary_reject_reason,omitempty"`
	SecondDocRejectCode    *string    `gorm:"column:second_doc_reject_code;type:varchar(40)" json:"second_doc_reject_code,omitempty"`
	SecondDocRejectReason  *string    `gorm:"column:second_doc_reject_reason;type:text" json:"second_doc_reject_reason,omitempty"`
}

type Category struct {
	ID       string  `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID string  `gorm:"type:uuid;index;not null" json:"tenant_id"`
	Name     string  `gorm:"type:varchar(100);not null" json:"name"`
	Icon     string  `json:"icon"`
	ParentID *string `gorm:"type:uuid" json:"parent_id"`
	Level    int     `gorm:"default:1" json:"level"`
	// #2133: tag aligned with the actual DB column default (integer DEFAULT 0).
	// sort is a pure ordering value and takes no part in visibility.
	Sort      int       `gorm:"default:0" json:"sort"`
	Visible   bool      `gorm:"default:true" json:"visible"`
	CreatedAt time.Time `json:"created_at"`
}

type Instrument struct {
	ID           string  `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string  `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID        *string `gorm:"type:uuid;index" json:"org_id"`
	CategoryID   *string `gorm:"type:uuid;index" json:"category_id"`
	CategoryName string  `gorm:"type:varchar(100)" json:"category_name"`
	// Brand 字段已删除 - 遗留字段
	Level           string           `gorm:"type:varchar(20)" json:"level"`      // deprecated, use LevelID instead
	LevelName       string           `gorm:"type:varchar(50)" json:"level_name"` // deprecated
	LevelID         *uuid.UUID       `gorm:"type:uuid;index" json:"level_id"`
	InstrumentLevel *InstrumentLevel `gorm:"foreignKey:LevelID" json:"instrument_level,omitempty"`
	// Model 字段已删除 - 遗留字段
	SN                 string     `gorm:"type:varchar(100)" json:"sn"`
	Site               string     `gorm:"type:varchar(255)" json:"site"` // legacy, 建议用 SiteID
	SiteID             *uuid.UUID `gorm:"type:uuid;index" json:"site_id"`
	CurrentSiteID      *uuid.UUID `gorm:"type:uuid;index" json:"current_site_id"`
	Description        string     `gorm:"type:text" json:"description"`
	Images             string     `gorm:"type:jsonb;default:'[]'" json:"images"`
	Video              string     `gorm:"type:varchar(500)" json:"video"`
	Poster             string     `gorm:"type:text" json:"poster"`
	CoverImage         string     `gorm:"type:text" json:"cover_image"`
	Deposit            *Cents     `gorm:"type:bigint;default:0" json:"deposit"`
	DepositReduced     *Cents     `gorm:"type:bigint" json:"deposit_reduced"` // #2321: 差额押金（分）；NULL=无差额档，0=差额 0
	Specifications     string     `gorm:"type:jsonb;default:'{}'" json:"specifications"`
	Pricing            string     `gorm:"type:jsonb;default:'{}'" json:"pricing"`
	TotalPrice         *Cents     `gorm:"type:bigint" json:"total_price"`
	BaseDailyRate      *Cents     `gorm:"type:bigint" json:"base_daily_rate"`
	PricingOverrides   string     `gorm:"type:jsonb;default:'{}'" json:"pricing_overrides"`
	StockStatus        string     `gorm:"type:varchar(20);default:'available'" json:"stock_status"`
	RepairStatus       string     `gorm:"type:varchar(20)" json:"repair_status"`
	RepairWorkerID     *string    `gorm:"type:uuid;index" json:"repair_worker_id"`
	Properties         string     `gorm:"type:jsonb;default:'{}'" json:"properties"`
	MinMembershipLevel *int       `gorm:"type:int" json:"min_membership_level"`
	SortOrder          int        `gorm:"default:0;index" json:"sort_order"` // #1797: 子分类内排序（0=未排序，退化 created_at 序）
	CreatedAt          time.Time  `json:"created_at"`
	UpdatedAt          time.Time  `json:"updated_at"`
}

type Referral struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	ReferrerID string    `gorm:"type:uuid;not null" json:"referrer_id"`
	RefereeID  string    `gorm:"type:uuid;not null;uniqueIndex" json:"referee_id"`
	RefCode    string    `gorm:"size:16;not null" json:"ref_code"`
	Status     string    `gorm:"size:20;not null;default:registered" json:"status"`
	CreatedAt  time.Time `json:"created_at"`
}

const (
	StockStatusAvailable   = "available"
	StockStatusRented      = "rented"
	StockStatusMaintenance = "maintenance"
	StockStatusArchived    = "archived"
	StockStatusLost        = "lost"
	StockStatusSold        = "sold"
)

const (
	DepositTierFull    = "full"
	DepositTierReduced = "reduced"
	DepositTierZero    = "zero"
)

// #2327 D13: 下单时选择的信用路径。
//   - internal：走 #1867 内部免押资格（默认，兼容旧客户端）
//   - payscore：走微信支付分（reduced 需 2 担保人、无推荐信；zero 由支付分担保）
const (
	DepositCreditPathInternal = "internal"
	DepositCreditPathPayscore = "payscore"
)

const (
	OrderStatusReserved              = "reserved"
	OrderStatusPaid                  = "paid"
	OrderStatusPendingShipment       = "pending_shipment"
	OrderStatusInTransit             = "in_transit"
	OrderStatusShipped               = "shipped"
	OrderStatusInLease               = "in_lease"
	OrderStatusReturning             = "returning"
	OrderStatusReturned              = "returned"
	OrderStatusCompleted             = "completed"
	OrderStatusCancelled             = "cancelled"
	OrderStatusDepositRefunding      = "deposit_refunding"
	OrderStatusDamageAppealing       = "damage_appealing"
	OrderStatusPendingDamageResponse = "pending_damage_response"
	OrderStatusExpired               = "expired"
	OrderStatusTransferred           = "transferred"
)

const (
	LeaseStatusActive          = "active"
	LeaseStatusReturnRequested = "return_requested"
	LeaseStatusCompleted       = "completed"
	LeaseStatusCancelled       = "cancelled"
)

const (
	MerchantTypeFull       = "full"
	MerchantTypeControlled = "controlled"
)

const (
	ForwardingStatusPending   = "pending"
	ForwardingStatusInTransit = "in_transit"
	ForwardingStatusReceived  = "received"
	ForwardingStatusReady     = "ready"
	ForwardingStatusLastMile  = "last_mile"
	ForwardingStatusDelivered = "delivered"
	ForwardingStatusCompleted = "completed"
	ForwardingStatusLost      = "lost"
	ForwardingStatusCancelled = "cancelled"
	ForwardingStatusException = "exception"
)

const (
	ForwardingDirectionOutbound = "outbound"
	ForwardingDirectionReturn   = "return"
)

const (
	// #3824: notification audience — customer personal notices vs staff work
	// notices scoped to a login organization. Empty/NULL rows are legacy data.
	NotificationAudienceCustomer = "customer"
	NotificationAudienceStaff    = "staff"
)

// Notification 通知消息表
type Notification struct {
	ID       string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID    string `gorm:"type:uuid;index" json:"org_id"`
	UserID   string `gorm:"type:uuid;not null;index" json:"user_id"`
	// #3824: audience=customer|staff; NULL/empty = legacy (pre-#3824 rows).
	Audience   string    `gorm:"type:varchar(16);index" json:"audience"`
	Type       string    `gorm:"type:varchar(64);not null;index" json:"type"`
	Title      string    `gorm:"type:varchar(255);not null" json:"title"`
	Content    string    `gorm:"type:text" json:"content"`
	RefID      string    `gorm:"type:uuid;index" json:"ref_id"`
	RefType    string    `gorm:"type:varchar(50)" json:"ref_type"`
	ActionType string    `gorm:"type:varchar(20);default:'info'" json:"action_type"`
	ActionData *string   `gorm:"type:jsonb" json:"action_data,omitempty"`
	Status     string    `gorm:"type:varchar(20);default:'unread';index" json:"status"`
	CreatedAt  time.Time `json:"created_at"`
	UpdatedAt  time.Time `json:"updated_at"`

	// #3824: computed response fields for notification source labels.
	SourceGroup string `gorm:"-" json:"source_group"`
	SourceType  string `gorm:"-" json:"source_type"`
	SourceName  string `gorm:"-" json:"source_name"`
	SourceID    string `gorm:"-" json:"source_id"`
}

// InstrumentPhotoSpec 乐器拍照要求规范表
// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type InstrumentPhotoSpec struct {
	ID                string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID          string    `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	CategoryID        string    `gorm:"type:uuid;index;not null" json:"category_id"`
	PhotoRequirements string    `gorm:"type:jsonb;default:'[]'" json:"photo_requirements"`
	CreatedAt         time.Time `json:"created_at"`
	UpdatedAt         time.Time `json:"updated_at"`
}

type Order struct {
	ID                   string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID             string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID                string `gorm:"type:uuid;index" json:"org_id"`
	UserID               string `gorm:"type:uuid;not null;index" json:"user_id"`
	InstrumentID         string `gorm:"type:uuid;not null" json:"instrument_id"`
	Level                string `gorm:"type:varchar(20);not null" json:"level"`
	LeaseTerm            int    `gorm:"not null" json:"lease_term"`
	DepositMode          string `gorm:"type:varchar(20);default:'standard'" json:"deposit_mode"`
	MonthlyRent          Cents  `gorm:"type:bigint;not null" json:"monthly_rent"`
	Deposit              Cents  `gorm:"type:bigint;default:0" json:"deposit"`
	DepositTier          string `gorm:"type:varchar(10)" json:"deposit_tier"`                                                       // #2321: full|reduced|zero；历史订单为空
	DepositCreditPath    string `gorm:"column:deposit_credit_path;type:varchar(16);not null;default:''" json:"deposit_credit_path"` // #2327 D13: internal|payscore；空=历史订单
	DepositFull          *Cents `gorm:"type:bigint" json:"deposit_full"`
	DepositReduced       *Cents `gorm:"type:bigint" json:"deposit_reduced"`
	DepositWaived        bool   `gorm:"column:deposit_waived;not null;default:false" json:"deposit_waived"`
	RecommendationLetter string `gorm:"column:recommendation_letter;type:varchar(500);not null;default:''" json:"recommendation_letter"` // #1867: deposit-free application letter URL
	// #2327: 微信支付分（免押租借）信用状态快照；空 = 未走支付分通道
	CreditState           string     `gorm:"column:credit_state;type:varchar(20);not null;default:''" json:"credit_state"`
	CreditRiskAmountCents int64      `gorm:"column:credit_risk_amount_cents;not null;default:0" json:"credit_risk_amount_cents"`
	CreditServiceOrderNo  string     `gorm:"column:credit_service_order_no;type:varchar(64);not null;default:''" json:"credit_service_order_no"`
	CreditAssessedAt      *time.Time `gorm:"column:credit_assessed_at" json:"credit_assessed_at,omitempty"`
	CreditPackage         string     `gorm:"column:credit_package;type:text;not null;default:''" json:"credit_package"`
	CreditPackageExpireAt *time.Time `gorm:"column:credit_package_expire_at" json:"credit_package_expire_at,omitempty"`
	ShippingFee           Cents      `gorm:"type:bigint;default:0" json:"shipping_fee"`
	AccumulatedMonths     int        `gorm:"default:0" json:"accumulated_months"`
	// #1965 业务订单号：`YL<YYYYMMDD>-<NNN>`（当日第 N 单），唯一索引
	OrderNo                 string     `gorm:"type:varchar(24)" json:"order_no"`            // #1981: uniqueness enforced by migration partial index (WHERE order_no IS NOT NULL AND order_no <> ''), not AutoMigrate
	DeliveryAddress         *string    `gorm:"type:text" json:"delivery_address,omitempty"` // #2010 S2: 收货地址并入 orders（原 lease_sessions.delivery_address）
	Status                  string     `gorm:"type:varchar(40);default:'reserved';index" json:"status"`
	ReferralLevelID         *int       `gorm:"type:int" json:"referral_level_id,omitempty"` // #2282 P4c: 下单时推荐人等级快照
	StartDate               *string    `gorm:"type:date" json:"start_date"`
	EndDate                 *string    `gorm:"type:date" json:"end_date"`
	TrackingNumber          *string    `gorm:"type:varchar(100);index" json:"tracking_number"`
	CourierCompany          *string    `gorm:"type:varchar(100)" json:"courier_company"`
	ShippedAt               *time.Time `gorm:"type:timestamp" json:"shipped_at"`
	DeliveredAt             *time.Time `gorm:"type:timestamp" json:"delivered_at"`
	ReturnedAt              *time.Time `gorm:"type:timestamp" json:"returned_at"`
	DepositRefunded         bool       `gorm:"column:deposit_refunded;default:false" json:"deposit_refunded"`
	PricingBreakdown        *string    `gorm:"type:jsonb" json:"pricing_breakdown"`
	CashPaid                Cents      `gorm:"type:bigint;not null;default:0" json:"cash_paid"`
	PrepaidPointsUsed       Cents      `gorm:"type:bigint;not null;default:0" json:"prepaid_points_used"`
	GiftPointsUsed          Cents      `gorm:"type:bigint;not null;default:0" json:"gift_points_used"`
	PointsPolicySnapshot    *string    `gorm:"type:jsonb" json:"points_policy_snapshot"`
	RequestSnapshot         *string    `gorm:"type:jsonb" json:"request_snapshot"`
	PricingConfigSnapshot   *string    `gorm:"type:jsonb" json:"pricing_config_snapshot"`
	CouponCode              *string    `gorm:"type:varchar(32)" json:"coupon_code,omitempty"`
	CouponDiscount          Cents      `gorm:"type:bigint;not null;default:0" json:"coupon_discount"` // #1744: 优惠码折扣金额（分）
	InvoiceApplied          bool       `gorm:"not null;default:false" json:"invoice_applied"`
	InvoiceAppliedAt        *time.Time `gorm:"type:timestamptz" json:"invoice_applied_at"`
	CurrentPaymentSessionID *string    `gorm:"type:uuid" json:"current_payment_session_id,omitempty"`
	PaymentDeadline         *time.Time `json:"payment_deadline"`
	CreatedAt               time.Time  `json:"created_at"`
	UpdatedAt               time.Time  `json:"updated_at"`
}

type MerchantSettlementConfig struct {
	ID                    string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID              string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	ReceiverType          string    `gorm:"type:varchar(20);not null;default:'merchant'" json:"receiver_type"`
	ReceiverAccount       string    `gorm:"type:varchar(128);not null" json:"receiver_account"`
	ReceiverName          string    `gorm:"type:varchar(64);not null;default:''" json:"receiver_name"`
	ReceiverAccountMasked string    `gorm:"type:varchar(64);not null;default:''" json:"receiver_account_masked"`
	ProfitShareRatio      float64   `gorm:"type:decimal(5,2);not null;default:0" json:"profit_share_ratio"`
	IsEnabled             bool      `gorm:"not null;default:true" json:"is_enabled"`
	PaymentTimeout        *int      `gorm:"type:integer" json:"payment_timeout"`
	CreatedAt             time.Time `json:"created_at"`
	UpdatedAt             time.Time `json:"updated_at"`
}

type Settlement struct {
	ID                  string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID             string    `gorm:"type:uuid;not null;index" json:"order_id"`
	ActualRentDays      int       `gorm:"not null;default:0" json:"actual_rent_days"`
	ActualRentAmount    Cents     `gorm:"type:bigint;not null;default:0" json:"actual_rent_amount"`
	OriginalRentAmount  Cents     `gorm:"type:bigint;not null;default:0" json:"original_rent_amount"`
	GiftPointsRefunded  Cents     `gorm:"type:bigint;not null;default:0" json:"gift_points_refunded"`
	CashRefundable      Cents     `gorm:"type:bigint;not null;default:0" json:"cash_refundable"`
	PrepaidRefunded     Cents     `gorm:"type:bigint;not null;default:0" json:"prepaid_refunded"`
	RefundMethod        string    `gorm:"type:varchar(20);not null;default:'prepaid'" json:"refund_method"`
	RefundStatus        string    `gorm:"type:varchar(20);not null;default:'pending'" json:"refund_status"`
	OverdueChargesTotal Cents     `gorm:"type:bigint;not null;default:0" json:"overdue_charges_total"`
	Breakdown           string    `gorm:"type:jsonb;not null;default:'{}'" json:"breakdown"`
	CreatedAt           time.Time `json:"created_at"`
	UpdatedAt           time.Time `json:"updated_at"`
}

// SettlementCalculation (#1738 P2): append-only audit trail of every
// settlement computation (preview via GET calculate, confirm via POST).
// Stores the order input snapshot and the computed result (cents JSONB)
// so any displayed amount can be traced to a persisted calculation.
type SettlementCalculation struct {
	ID            string  `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID       string  `gorm:"type:uuid;not null;uniqueIndex:idx_settlement_calc_version" json:"order_id"`
	TenantID      string  `gorm:"type:uuid;index" json:"tenant_id"`
	Trigger       string  `gorm:"type:varchar(20);not null;uniqueIndex:idx_settlement_calc_version" json:"trigger"` // preview | confirm
	InputSnapshot *string `gorm:"type:jsonb" json:"input_snapshot,omitempty"`
	// Result is TEXT (not JSONB): #1738 audit contract requires the stored
	// bytes to be byte-identical to what the handler responded — JSONB
	// normalization (key reorder + whitespace) would break that guarantee.
	Result        *string `gorm:"type:text" json:"result,omitempty"`
	ActualDays    int     `gorm:"not null;default:0" json:"actual_days"`
	LedgerVersion int64   `gorm:"not null;default:0;uniqueIndex:idx_settlement_calc_version" json:"ledger_version"` // #2282 P4b: 幂等键组成部分

	// #2360（v2.2 §9/§12）：结算版本化 + 状态机 + 算法/比例/价格快照 + 分账户金额。
	// status 参与订单级唯一约束：UNIQUE(order_id) WHERE status IN
	// ('confirmed','processing','succeeded','partially_succeeded','failed_retryable')。
	SettlementVersion int64      `gorm:"not null;default:1;index:idx_settlement_order_version" json:"settlement_version"`
	Status            string     `gorm:"type:varchar(24);not null;default:'calculated';index" json:"status"`
	AlgorithmVersion  string     `gorm:"type:varchar(40);not null;default:''" json:"algorithm_version"`
	RatioNum          *int       `gorm:"type:integer" json:"ratio_num,omitempty"`
	RatioDen          *int       `gorm:"type:integer" json:"ratio_den,omitempty"`
	RatioSource       string     `gorm:"type:varchar(20);not null;default:''" json:"ratio_source"` // snapshot | history | unresolved
	CalculatedAt      *time.Time `json:"calculated_at,omitempty"`
	// AccountsJSON 保存完整分账户明细（§12 全字段）；下钻金额列提供索引/查询能力。
	AccountsJSON *string `gorm:"type:jsonb" json:"accounts_json,omitempty"`

	// 分账户金额（分）：租金/押金现金实收只能来自 order_payment_allocations。
	RentCashPaidNetCents         Cents `gorm:"type:bigint;not null;default:0" json:"rent_cash_paid_net_cents"`
	DepositCashCollectedNetCents Cents `gorm:"type:bigint;not null;default:0" json:"deposit_cash_collected_net_cents"`
	DepositHeldCents             Cents `gorm:"type:bigint;not null;default:0" json:"deposit_held_cents"`

	// 费用分类 + 凭证（#2360 范围 4）：分别落库，凭证关联定损单/物流单。
	OverduePenaltyCents Cents   `gorm:"type:bigint;not null;default:0" json:"overdue_penalty_cents"`
	DamageFeeCents      Cents   `gorm:"type:bigint;not null;default:0" json:"damage_fee_cents"`
	LogisticsFeeCents   Cents   `gorm:"type:bigint;not null;default:0" json:"logistics_fee_cents"`
	DamageReportID      *string `gorm:"type:uuid" json:"damage_report_id,omitempty"`
	LogisticsRef        string  `gorm:"type:varchar(100);not null;default:''" json:"logistics_ref"`

	// 价格规则快照（#2360 范围 5）：结算按冻结快照重算阶梯，不读当前政策。
	PricingPolicySnapshot *string `gorm:"type:jsonb" json:"pricing_policy_snapshot,omitempty"`
	PricingPolicyVersion  string  `gorm:"type:varchar(40);not null;default:''" json:"pricing_policy_version"`

	// 历史数据标记（#2360 D1）：legacy_derived_rent_cash | legacy_policy_unresolved |
	// legacy_underpaid | ''（不重算，只标记）。
	LegacyMarker string `gorm:"type:varchar(40);not null;default:''" json:"legacy_marker"`

	// Supersedes 指向被本行冲正的旧结算行（#2361）：旧行 status→superseded、
	// 金额不变；新行 calculated + supersedes=旧 id，active 唯一索引不冲突。
	Supersedes *string `gorm:"type:uuid" json:"supersedes,omitempty"`

	CreatedAt time.Time `json:"created_at"`
}

type OverdueCharge struct {
	ID                  string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID             string    `gorm:"type:uuid;not null;index" json:"order_id"`
	ChargeDate          string    `gorm:"type:date;not null;index" json:"charge_date"`
	Amount              Cents     `gorm:"type:bigint;not null" json:"amount"`
	DeductedFromDeposit Cents     `gorm:"type:bigint;not null;default:0" json:"deducted_from_deposit"`
	DeductedFromPrepaid Cents     `gorm:"type:bigint;not null;default:0" json:"deducted_from_prepaid"`
	RemainingBalance    float64   `gorm:"type:decimal(10,2);not null;default:0" json:"remaining_balance"`
	Status              string    `gorm:"type:varchar(20);not null;default:'success';index" json:"status"`
	FailureReason       *string   `gorm:"type:varchar(500)" json:"failure_reason"`
	CreatedAt           time.Time `json:"created_at"`
}

type OrderLog struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID      string    `gorm:"type:uuid;not null;index" json:"order_id"`
	Event        string    `gorm:"type:varchar(50);not null" json:"event"`
	OperatorID   *string   `gorm:"type:varchar(255)" json:"operator_id"`
	OperatorName *string   `gorm:"type:varchar(255)" json:"operator_name"`
	Detail       *string   `gorm:"type:jsonb" json:"detail"`
	CreatedAt    time.Time `json:"created_at"`
}

// PaymentSession 统一支付会话表（替代 OrderPaymentRecord + OrderRefundRecord）
type PaymentSession struct {
	ID             string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID       string    `gorm:"type:uuid;index:idx_payment_sessions_tenant;not null" json:"tenant_id"`
	UserID         string    `gorm:"type:uuid;index:idx_payment_sessions_user;not null" json:"user_id"`
	Type           string    `gorm:"type:varchar(20);not null;default:'payment'" json:"type"`
	Status         string    `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`
	Amount         Cents     `gorm:"type:bigint;not null" json:"amount"`
	Breakdown      *string   `gorm:"type:jsonb" json:"breakdown,omitempty"`
	WalletSnapshot *string   `gorm:"type:jsonb" json:"wallet_snapshot,omitempty"`
	OutTradeNo     *string   `gorm:"type:varchar(32);uniqueIndex" json:"out_trade_no"`
	TransactionID  *string   `gorm:"type:varchar(64)" json:"transaction_id"`
	Method         *string   `gorm:"type:varchar(20)" json:"method"`
	FailReason     *string   `gorm:"type:text" json:"fail_reason"`
	RawResponse    *string   `gorm:"type:jsonb" json:"raw_response"`
	RefundFromID   *string   `gorm:"type:uuid" json:"refund_from_id,omitempty"`
	CreatedAt      time.Time `json:"created_at"`
	UpdatedAt      time.Time `json:"updated_at"`
}

// SessionOrderLink 支付会话与订单的多对多关联（支持合并付款）
type SessionOrderLink struct {
	SessionID string `gorm:"type:uuid;primaryKey;not null" json:"session_id"`
	OrderID   string `gorm:"type:varchar(32);primaryKey;not null" json:"order_id"`
}

// OrderPaymentRecord 支付记录表（包含完整审计字段）— 已废弃，由 PaymentSession 替代
type OrderPaymentRecord struct {
	ID         string  `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID   string  `gorm:"type:uuid;index:idx_payment_tenant;not null" json:"tenant_id"`
	OrgID      *string `gorm:"type:uuid" json:"org_id,omitempty"`
	UserID     string  `gorm:"type:uuid;index:idx_payment_user;not null" json:"user_id"`
	OrderID    *string `gorm:"type:uuid;index:idx_payment_order" json:"order_id,omitempty"`
	SessionID  *string `gorm:"type:uuid" json:"session_id,omitempty"` // two-phase registration session (#1663) — survives the callback (RawResponse is overwritten by the callback result)
	OrderType  string  `gorm:"type:varchar(20);not null" json:"order_type"`
	OutTradeNo *string `gorm:"type:varchar(32);uniqueIndex" json:"out_trade_no"`
	// #3880: 合单支付总单号（同组合单子单共享；单笔支付为 NULL）
	CombineOutTradeNo *string    `gorm:"column:combine_out_trade_no;type:varchar(32);index:idx_payment_combine" json:"combine_out_trade_no,omitempty"`
	TransactionID     *string    `gorm:"type:varchar(64)" json:"transaction_id"`
	OpenID            string     `gorm:"column:openid;type:varchar(128)" json:"openid"` // payer.openid from payment callback (#1731)
	Amount            Cents      `gorm:"type:bigint;not null" json:"amount"`
	Type              string     `gorm:"type:varchar(20);not null;default:'payment'" json:"type"`
	Status            string     `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`
	Method            *string    `gorm:"type:varchar(20)" json:"method"`
	PrepayID          *string    `gorm:"type:varchar(64)" json:"prepay_id"`
	CodeURL           *string    `gorm:"type:text" json:"code_url"`
	FailReason        *string    `gorm:"type:text" json:"fail_reason"`
	RawResponse       *string    `gorm:"type:jsonb" json:"raw_response"`
	RemindedAt        *time.Time `gorm:"type:timestamp" json:"reminded_at,omitempty"`           // #1749 L-04D: 催缴幂等标记
	Days              *int       `gorm:"type:integer" json:"days,omitempty"`                    // #1802 T1: 续费天数独立持久化（RawResponse 会被微信回调覆盖）
	CouponCode        *string    `gorm:"type:varchar(32)" json:"coupon_code,omitempty"`         // #1853: 本笔支付优惠码（逐笔入库）
	CouponDiscount    Cents      `gorm:"type:bigint;not null;default:0" json:"coupon_discount"` // #1853: 本笔支付折扣（分，无码 0）
	// #3521: 乐币抵扣（分）。独立列, 不随微信回调覆盖 raw_response 丢失。
	GiftPointsUsed Cents `gorm:"type:bigint;not null;default:0" json:"gift_points_used"`
	// #2308: side effect（如注册 WxBind）状态。支付成功不得因 side effect 失败而回滚。
	SideEffectStatus   string    `gorm:"type:varchar(20);not null;default:'none'" json:"side_effect_status"`
	SideEffectError    *string   `gorm:"type:text" json:"side_effect_error,omitempty"`
	SideEffectAttempts int       `gorm:"type:integer;not null;default:0" json:"side_effect_attempts"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

// OrderRefundRecord 退款记录表（支持部分退款，与支付记录一对多）
type OrderRefundRecord struct {
	ID              string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID        string    `gorm:"type:uuid;not null" json:"tenant_id"`
	OrderID         *string   `gorm:"type:uuid;index" json:"order_id,omitempty"` // #2278: 幂等锚（无 rent 支付单时也可查重）
	PaymentRecordID *string   `gorm:"type:uuid;index" json:"payment_record_id,omitempty"`
	OutRefundNo     *string   `gorm:"type:varchar(32);uniqueIndex" json:"out_refund_no"`
	RefundID        *string   `gorm:"type:varchar(64)" json:"refund_id"`
	Amount          Cents     `gorm:"type:bigint;not null" json:"amount"`
	Reason          *string   `gorm:"type:varchar(200)" json:"reason"`
	Status          string    `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`
	FailReason      *string   `gorm:"type:text" json:"fail_reason"`
	RawResponse     *string   `gorm:"type:jsonb" json:"raw_response"`
	CreatedAt       time.Time `json:"created_at"`
	UpdatedAt       time.Time `json:"updated_at"`
}

type Site struct {
	ID               string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID         string     `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID            string     `gorm:"type:uuid;index" json:"org_id"`
	OrganizationCode string     `gorm:"type:varchar(255);index" json:"organization_code"`
	ParentID         *uuid.UUID `gorm:"type:uuid;index" json:"parent_id"`
	ManagerID        *uuid.UUID `gorm:"column:manager_id;type:uuid;index" json:"manager_id"`
	Name             string     `gorm:"type:varchar(255);not null" json:"name"`
	Address          string     `gorm:"type:varchar(500)" json:"address"`
	Type             string     `gorm:"type:varchar(50)" json:"type"`
	Latitude         float64    `gorm:"type:decimal(10,6)" json:"latitude"`
	Longitude        float64    `gorm:"type:decimal(10,6)" json:"longitude"`
	Phone            string     `gorm:"type:varchar(50)" json:"phone"`
	ContactName      string     `gorm:"type:varchar(255)" json:"contact_name"` // #1935: 中转网点联系人（audit Bug4：模型缺列致 Update 500）
	PostalCode       string     `gorm:"type:varchar(20)" json:"postal_code"`
	BusinessHours    string     `gorm:"type:varchar(100)" json:"business_hours"`
	Status           string     `gorm:"type:varchar(20);default:'active'" json:"status"`
	ManagerPending   bool       `gorm:"default:false" json:"manager_pending"`
	DeletedAt        *time.Time `gorm:"index" json:"deleted_at"`
	CreatedAt        time.Time  `json:"created_at"`
	UpdatedAt        time.Time  `json:"updated_at"`
}

const (
	TicketStatusPending    = "PENDING"
	TicketStatusProcessing = "PROCESSING"
	TicketStatusCompleted  = "COMPLETED"
)

// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type MaintenanceTicket struct {
	ID                 string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID           string     `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	OrgID              string     `gorm:"type:uuid;index" json:"org_id"`
	OrderID            string     `gorm:"type:uuid;not null" json:"order_id"`
	InstrumentID       string     `gorm:"type:uuid;not null" json:"instrument_id"`
	UserID             string     `gorm:"type:uuid;not null;index" json:"user_id"`
	ProblemDescription string     `gorm:"type:text" json:"problem_description"`
	Images             string     `gorm:"type:jsonb;default:'[]'" json:"images"`
	ServiceType        string     `gorm:"type:varchar(20)" json:"service_type"`
	Status             string     `gorm:"type:varchar(20);default:'PENDING';index" json:"status"`
	AssignedSiteID     string     `gorm:"type:uuid" json:"assigned_site_id"`
	TechnicianID       string     `gorm:"type:uuid;index" json:"technician_id"`
	ProgressNotes      string     `gorm:"type:text" json:"progress_notes"`
	RepairReport       string     `gorm:"type:text" json:"repair_report"`
	RepairPhotos       string     `gorm:"type:jsonb;default:'[]'" json:"repair_photos"`
	EstimatedCost      Cents      `gorm:"type:bigint;default:0" json:"estimated_cost"`
	AcceptedAt         *time.Time `json:"accepted_at"`
	CompletionNotes    string     `gorm:"type:text" json:"completion_notes"`
	CompletionPhotos   string     `gorm:"type:jsonb;default:'[]'" json:"completion_photos"`
	CreatedAt          time.Time  `json:"created_at"`
	UpdatedAt          time.Time  `json:"updated_at"`
	CompletedAt        *time.Time `gorm:"index" json:"completed_at,omitempty"`
}

// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type BrandConfig struct {
	ID           uint      `gorm:"primaryKey" json:"id"`
	TenantID     string    `gorm:"type:uuid;index;column:tenant_id_deprecated" json:"tenant_id"`
	ClientID     string    `gorm:"type:varchar(100)uniqueIndexnot null" json:"client_id"`
	PrimaryColor string    `gorm:"type:varchar(20);default:'#6366F1'" json:"primary_color"`
	LogoURL      string    `gorm:"type:varchar(500)" json:"logo_url"`
	BrandName    string    `gorm:"type:varchar(100)" json:"brand_name"`
	SupportPhone string    `gorm:"type:varchar(50)" json:"support_phone"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type OwnershipCertificate struct {
	ID             string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID       string    `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	OrgID          string    `gorm:"type:uuid;index" json:"org_id"`
	OrderID        string    `gorm:"type:uuiduniqueIndexnot null" json:"order_id"`
	UserID         string    `gorm:"type:uuid;index" json:"user_id"`
	InstrumentID   string    `gorm:"type:uuid;index" json:"instrument_id"`
	TransferDate   time.Time `json:"transfer_date"`
	CertificateURL string    `gorm:"type:varchar(500)" json:"certificate_url"`
	CreatedAt      time.Time `json:"created_at"`
}

type Technician struct {
	ID       string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID    string `gorm:"type:uuid;index" json:"org_id"`
	SiteID   string `gorm:"type:uuid;index" json:"site_id"`
	Name     string `gorm:"type:varchar(100)" json:"name"`
	Phone    string `gorm:"type:varchar(50)" json:"phone"`
}

// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type SiteImage struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string    `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	SiteID    string    `gorm:"type:uuid;not null" json:"site_id"`
	URL       string    `gorm:"type:varchar(500);not null" json:"url"`
	SortOrder int       `gorm:"default:0" json:"sort_order"`
	CreatedAt time.Time `json:"created_at"`
}

// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type InventoryTransfer struct {
	ID          string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID    string     `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	OrgID       string     `gorm:"type:uuid;index" json:"org_id"`
	AssetID     string     `gorm:"type:uuid;index;not null" json:"asset_id"`
	FromSiteID  string     `gorm:"type:uuid;not null" json:"from_site_id"`
	ToSiteID    string     `gorm:"type:uuid;not null" json:"to_site_id"`
	Reason      string     `gorm:"type:text" json:"reason"`
	Status      string     `gorm:"type:varchar(20);default:'pending'" json:"status"`
	CreatedBy   string     `gorm:"type:uuid" json:"created_by"`
	CreatedAt   time.Time  `json:"created_at"`
	CompletedAt *time.Time `json:"completed_at,omitempty"`
}

type Client struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	ClientID     string    `gorm:"type:varchar(100)uniqueIndexnot null" json:"client_id"`
	ClientSecret string    `gorm:"type:varchar(255)" json:"client_secret"`
	Name         string    `gorm:"type:varchar(100)" json:"name"`
	RedirectURIs string    `gorm:"type:text" json:"redirect_uris"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

type Lease struct {
	ID            string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID      string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	UserID        string    `gorm:"type:uuid;index;not null" json:"user_id"`
	InstrumentID  string    `gorm:"type:uuid;index;not null" json:"instrument_id"`
	StartDate     string    `gorm:"type:date;not null" json:"start_date"`
	EndDate       string    `gorm:"type:date;not null" json:"end_date"`
	MonthlyRent   Cents     `gorm:"type:bigint;not null" json:"monthly_rent"`
	DepositAmount Cents     `gorm:"type:bigint;not null" json:"deposit_amount"`
	Status        string    `gorm:"type:varchar(20);default:'active';index" json:"status"`
	CreatedAt     time.Time `json:"created_at"`
	UpdatedAt     time.Time `json:"updated_at"`
}

type Deposit struct {
	ID              string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID        string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	LeaseID         string    `gorm:"type:uuid;index;not null" json:"lease_id"`
	UserID          string    `gorm:"type:uuid;index;not null" json:"user_id"`
	Amount          Cents     `gorm:"type:bigint;not null" json:"amount"`
	Type            string    `gorm:"type:varchar(20);not null" json:"type"`
	Status          string    `gorm:"type:varchar(20);default:'pending';index" json:"status"`
	TransactionDate string    `gorm:"type:date;not null" json:"transaction_date"`
	Notes           string    `gorm:"type:text" json:"notes"`
	CreatedAt       time.Time `json:"created_at"`
	UpdatedAt       time.Time `json:"updated_at"`
}

// UserInstrument represents an instrument owned by a user (for repair requests).
type UserInstrument struct {
	ID             string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID         string    `gorm:"type:varchar(255);index;not null" json:"user_id"`
	SN             string    `gorm:"type:varchar(255);index;not null" json:"sn"`
	InstrumentType string    `gorm:"type:varchar(100)" json:"instrument_type"`
	Brand          string    `gorm:"type:varchar(100)" json:"brand"`
	Model          string    `gorm:"type:varchar(100)" json:"model"`
	CreatedAt      time.Time `json:"created_at"`
	UpdatedAt      time.Time `json:"updated_at"`
}

// RepairRequestStatus constants
// v3: added transit_processing, transit_in, transit_out
//
//	deprecated inspecting, quoted, pending_cancel
const (
	RepairReqStatusPendingShip       = "pending_ship"
	RepairReqStatusPendingAssessment = "pending_assessment"
	RepairReqStatusShipping          = "shipping"
	RepairReqStatusInspecting        = "inspecting" // Deprecated: v3, use pending_assessment
	RepairReqStatusQuoted            = "quoted"     // Deprecated: v3, use pending_assessment
	RepairReqStatusPendingPay        = "pending_payment"
	RepairReqStatusPendingCancel     = "pending_cancel" // Deprecated: v3
	RepairReqStatusRepairing         = "repairing"
	RepairReqStatusReturnPend        = "return_pending"
	RepairReqStatusReturned          = "returned"
	RepairReqStatusClosed            = "closed"
	RepairReqStatusAppealing         = "appealing"
	RepairReqStatusTransitProcessing = "transit_processing"
	RepairReqStatusTransitIn         = "transit_in"
	RepairReqStatusTransitOut        = "transit_out"
	// #1942 维修服务（type='service'）状态
	RepairReqStatusPendingQuote  = "pending_quote"
	RepairReqStatusPaid          = "paid"
	RepairReqStatusAdjustPending = "adjust_pending"
	RepairReqStatusPendingRepair = "pending_repair" // #2116：员工代收货后、师傅开始维修前
	RepairReqStatusDoneRepair    = "done_repair"
	RepairReqStatusCancelled     = "cancelled" // #2093：顾客拒绝报价（终态）
	// #3622：维修服务加价类型枚举（模型层唯一来源）
	RepairAdjustTypeMandatory = "mandatory" // 必选加价（不加价无法继续维修）
	RepairAdjustTypeOptional  = "optional"  // 可选增项（不接受仍按原报价继续）
)

// RepairRequest represents a customer repair request.
type RepairRequest struct {
	ID                   string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID             string     `gorm:"type:uuid;index" json:"tenant_id"`
	SiteID               string     `gorm:"type:uuid;index" json:"site_id"`
	UserID               string     `gorm:"type:varchar(255);index;not null" json:"user_id"`
	UserInstrumentID     string     `gorm:"type:uuid;index" json:"user_instrument_id"`
	Status               string     `gorm:"type:varchar(20);default:'pending_ship'" json:"status"`
	MerchantType         string     `gorm:"type:varchar(10);default:'full'" json:"merchant_type"` // v3: full / controlled
	TransitSiteID        *string    `gorm:"type:uuid;index" json:"transit_site_id"`               // v3: selected transit site (controlled path)
	ControlledSiteID     *string    `gorm:"type:uuid;index" json:"controlled_site_id"`            // v3: accepted quote's controlled site
	AcceptedQuoteID      *string    `gorm:"type:uuid;index" json:"accepted_quote_id"`             // v3
	CheckFeeSnapshot     *Cents     `json:"check_fee_snapshot"`                                   // v3: system check_fee at payment time
	PaidAmount           *Cents     `gorm:"type:bigint" json:"paid_amount"`                       // v3: total amount paid
	ExpireAt             *time.Time `json:"expire_at"`                                            // v3: pending_assessment expiry
	ReminderSent         bool       `gorm:"default:false" json:"reminder_sent"`                   // v3: 24h reminder sent flag
	Description          string     `gorm:"type:text" json:"description"`
	Photos               string     `gorm:"type:jsonb;default:'[]'" json:"photos"`
	VideoURL             string     `gorm:"type:varchar(500)" json:"video_url"`
	ReturnAddress        string     `gorm:"type:varchar(500);not null;default:''" json:"return_address"` // #3727: 返程地址快照（创建必填；历史老单为空）
	QuoteAmount          *Cents     `json:"quote_amount"`                                                // Deprecated: v3, use repair_quotes
	InspectionFee        *Cents     `json:"inspection_fee"`                                              // Deprecated: v3, use check_fee_snapshot
	ShippingFee          *Cents     `json:"shipping_fee"`
	TrackingCompany      string     `gorm:"type:varchar(100)" json:"tracking_company"`
	TrackingNumber       string     `gorm:"type:varchar(100)" json:"tracking_number"`
	ReturnCompany        string     `gorm:"type:varchar(100)" json:"return_company"`
	ReturnTrackingNumber string     `gorm:"type:varchar(100)" json:"return_tracking_number"`
	ReceivePhotos        string     `gorm:"type:jsonb;default:'[]'" json:"receive_photos"` // #2116: 收货拍照留档
	ReceivedBy           *string    `gorm:"type:uuid" json:"received_by"`                  // #2116: 收货人（师傅本人/代收员工）
	ReceivedAt           *time.Time `json:"received_at"`                                   // #2116: 收货时间
	WorkerID             *string    `gorm:"type:varchar(255)" json:"worker_id"`
	CreatedBy            *string    `gorm:"type:varchar(255);index" json:"created_by"` // #3656 创建人 IAM sub（可空，历史不回填）
	// #1942 维修服务（单项服务商品）：type='service' 分支字段
	Type                 string     `gorm:"type:varchar(20);default:'warranty';index" json:"type"`
	RepairCode           *string    `gorm:"type:varchar(6);uniqueIndex" json:"repair_code"` // 6 位唯一编码（数字+大写字母），warranty 为 NULL
	TechnicianID         *string    `gorm:"type:uuid;index" json:"technician_id"`           // 师傅指派
	QuoteRepairCents     *Cents     `gorm:"type:bigint" json:"quote_repair_cents"`          // 报价：修理费
	QuoteLogisticsCents  *Cents     `gorm:"type:bigint" json:"quote_logistics_cents"`       // 报价：物流费预估
	QuoteMaterialCents   *Cents     `gorm:"type:bigint" json:"quote_material_cents"`        // #2085 报价：料钱
	QuoteDeclineReason   *string    `gorm:"type:varchar(30)" json:"quote_decline_reason"`   // #2093 拒绝报价理由（枚举 code）
	QuoteDeclineNote     *string    `gorm:"type:text" json:"quote_decline_note"`            // #2093 拒绝报价备注
	QuoteStatus          string     `gorm:"type:varchar(20);default:''" json:"quote_status"`
	AdjustedQuoteCents   *Cents     `gorm:"type:bigint" json:"adjusted_quote_cents"`   // 加价后新总价
	AdjustLaborCents     *Cents     `gorm:"type:bigint" json:"adjust_labor_cents"`     // #3662 加价后新工时费（拆分加价记录；历史/旧 payload 为 NULL）
	AdjustMaterialCents  *Cents     `gorm:"type:bigint" json:"adjust_material_cents"`  // #3662 加价后新物料费（拆分加价记录；历史/旧 payload 为 NULL）
	AdjustLogisticsCents *Cents     `gorm:"type:bigint" json:"adjust_logistics_cents"` // #3720 加价后新物流费（全量绝对值；未传该字段的历史/旧 payload 为 NULL，旧 payload 显式传入时落库）
	IncurredRepairCents  *Cents     `gorm:"type:bigint" json:"incurred_repair_cents"`  // 到此为止修理费
	AdjustType           string     `gorm:"type:varchar(20)" json:"adjust_type"`       // #3622 加价类型 mandatory|optional（历史为空）
	AdjustNote           string     `gorm:"type:text" json:"adjust_note"`              // #3622 加价说明/费用依据
	CreatedAt            time.Time  `json:"created_at"`
	UpdatedAt            time.Time  `json:"updated_at"`
	ClosedAt             *time.Time `json:"closed_at"`
}

// RepairLogisticsFee 维修服务分段物流费（#1942，RS-05）：每段发运时经手员工实填
type RepairLogisticsFee struct {
	ID          string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	RepairID    string    `gorm:"type:uuid;index;not null" json:"repair_id"`
	Leg         int       `gorm:"not null" json:"leg"`
	AmountCents Cents     `gorm:"type:bigint;not null;default:0" json:"amount_cents"`
	FilledBy    string    `gorm:"type:varchar(255)" json:"filled_by"`
	CreatedAt   time.Time `json:"created_at"`
}

// RepairReview 维修服务评价（#1942，RS-09）：评分/留言/拍照，PC 后台可见
type RepairReview struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	RepairID  string    `gorm:"type:uuid;uniqueIndex;not null" json:"repair_id"`
	UserID    string    `gorm:"type:uuid;index;not null" json:"user_id"`
	Rating    int       `gorm:"not null" json:"rating"`
	Message   string    `gorm:"type:text" json:"message"`
	Photos    string    `gorm:"type:jsonb;default:'[]'" json:"photos"`
	CreatedAt time.Time `json:"created_at"`
}

// RepairRequestRecord stores logs for a repair request.
type RepairRequestRecord struct {
	ID              string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	RepairRequestID string    `gorm:"type:uuid;index;not null" json:"repair_request_id"`
	WorkerID        string    `gorm:"type:varchar(255)" json:"worker_id"`
	Comment         string    `gorm:"type:text" json:"comment"`
	Photos          string    `gorm:"type:jsonb;default:'[]'" json:"photos"`
	RecordType      string    `gorm:"type:varchar(20)" json:"record_type"`
	CreatedAt       time.Time `json:"created_at"`
}

type PointsTransaction struct {
	ID                  string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID              string    `gorm:"type:uuid;not null;index" json:"user_id"`
	TenantID            string    `gorm:"type:uuid;not null;index" json:"tenant_id"`
	Type                string    `gorm:"type:varchar(20);not null;index" json:"type"`
	Amount              Cents     `gorm:"type:bigint;not null" json:"amount"`
	BalanceAfterPrepaid Cents     `gorm:"type:bigint;not null;default:0" json:"balance_after_prepaid"`
	BalanceAfterPromo   float64   `gorm:"type:decimal(10,2);not null;default:0" json:"balance_after_promo"`
	OrderID             *string   `gorm:"type:uuid;index" json:"order_id"`
	Description         string    `gorm:"type:varchar(500)" json:"description"`
	CreatedAt           time.Time `json:"created_at"`
}

// PointBatch 乐币批次（#1947 Sub-D）：发放建批次，按 FIFO 消费；expires_at NULL=不过期。
type PointBatch struct {
	ID             string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID         string     `gorm:"type:uuid;not null;index" json:"user_id"`
	SourceType     string     `gorm:"type:varchar(20);not null;index" json:"source_type"` // signup|referral|fission|purchase|activity|migration|manual
	SourceRef      string     `gorm:"type:varchar(64)" json:"source_ref"`
	AmountCents    Cents      `gorm:"type:bigint;not null" json:"amount_cents"`
	RemainingCents Cents      `gorm:"type:bigint;not null" json:"remaining_cents"`
	AcquiredAt     time.Time  `gorm:"type:timestamptz;not null" json:"acquired_at"`
	ExpiresAt      *time.Time `gorm:"type:timestamptz;index" json:"expires_at"` // NULL=不过期
	ExpiredCents   Cents      `gorm:"type:bigint;not null;default:0" json:"expired_cents"`
	ExpiredAt      *time.Time `gorm:"type:timestamptz" json:"expired_at"`
	CreatedAt      time.Time  `json:"created_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
}

// PointBatchConsumption 批次扣减留痕（#1947 Sub-D）：一次消费可跨多批次。
type PointBatchConsumption struct {
	ID            string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TransactionID string    `gorm:"type:uuid;not null;index" json:"transaction_id"`
	BatchID       string    `gorm:"type:uuid;not null;index" json:"batch_id"`
	AmountCents   Cents     `gorm:"type:bigint;not null" json:"amount_cents"`
	ConsumedAt    time.Time `gorm:"type:timestamptz;not null" json:"consumed_at"`
}

// Label represents a normalized tag/label for instruments
type Label struct {
	ID             string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID       string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	Name           string    `gorm:"type:varchar(100);not null;index" json:"name"`
	Alias          string    `gorm:"type:jsonb;default:'[]'" json:"alias"`
	AuditStatus    string    `gorm:"type:varchar(20);default:'pending'" json:"audit_status"`
	NormalizedToID *string   `gorm:"type:uuid;index" json:"normalized_to_id"`
	CreatedAt      time.Time `json:"created_at"`
	UpdatedAt      time.Time `json:"updated_at"`
}

type Tenant struct {
	ID          string    `gorm:"type:uuid;primaryKey" json:"id"`
	Name        string    `gorm:"type:varchar(100);not null" json:"name"`
	Status      string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	Description string    `gorm:"type:text" json:"description"`
	CreatedAt   time.Time `json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}

// InstrumentLevel represents the skill level for instruments
type InstrumentLevel struct {
	ID        uuid.UUID `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	Caption   string    `gorm:"type:varchar(50);uniqueIndex;not null" json:"caption"`
	Code      string    `gorm:"type:varchar(20);uniqueIndex;not null" json:"code"`
	SortOrder int       `gorm:"default:0" json:"sort_order"`
	CreatedAt time.Time `json:"created_at"`
}

type Property struct {
	ID                string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID          string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	Name              string    `gorm:"type:varchar(100);not null" json:"name"`
	PropertyType      string    `gorm:"type:varchar(20);not null" json:"property_type"`
	IsRequired        bool      `gorm:"default:false" json:"is_required"`
	Unit              string    `gorm:"type:varchar(50)" json:"unit"`
	Caption           string    `gorm:"type:varchar(100);not null" json:"caption"`
	ScopeType         string    `gorm:"type:varchar(20);default:'global'" json:"scope_type"`
	RelatedCategoryID *string   `gorm:"type:uuid;index" json:"related_category_id"`
	RelatedPropertyID *string   `gorm:"type:uuid;index" json:"related_property_id"`
	Description       string    `gorm:"type:text" json:"description"`
	Status            string    `gorm:"type:varchar(20);default:'active';not null" json:"status"`
	CreatedAt         time.Time `json:"created_at"`
	UpdatedAt         time.Time `json:"updated_at"`
}

type PropertyOption struct {
	ID               string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID         string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	PropertyName     string    `gorm:"type:varchar(100);index" json:"property_name"`
	Value            string    `gorm:"type:varchar(255);not null" json:"value"`
	Status           string    `gorm:"type:varchar(20);default:'pending'" json:"status"`
	Alias            *string   `gorm:"type:uuid;index" json:"alias"`
	ScopeCategoryID  *string   `gorm:"type:uuid;index" json:"scope_category_id"`
	ScopeParentValue *string   `gorm:"type:varchar(255)" json:"scope_parent_value"`
	SubmitterID      string    `gorm:"type:varchar(255)" json:"submitter_id"`
	SiteID           *string   `gorm:"type:uuid" json:"site_id"`
	MerchantID       string    `gorm:"type:uuid" json:"merchant_id"`
	InstrumentID     string    `gorm:"type:uuid" json:"instrument_id"`
	CreatedAt        time.Time `json:"created_at"`
	UpdatedAt        time.Time `json:"updated_at"`
}

type InstrumentProperty struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	InstrumentID string    `gorm:"type:uuid;index;not null" json:"instrument_id"`
	PropertyName string    `gorm:"type:varchar(100);index" json:"property_name"`
	Value        string    `gorm:"type:varchar(255)" json:"value"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

// MaintenanceWorker 维修师傅表
// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type MaintenanceWorker struct {
	ID        string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string     `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	OrgID     string     `gorm:"type:uuid;index" json:"org_id"`
	SiteID    *string    `gorm:"type:uuid;index" json:"site_id"`
	Name      string     `gorm:"type:varchar(100);not null" json:"name"`
	Phone     string     `gorm:"type:varchar(50)" json:"phone"`
	JoinDate  *time.Time `json:"join_date"`
	Status    string     `gorm:"type:varchar(20);default:'active'" json:"status"`
	CreatedAt time.Time  `json:"created_at"`
	UpdatedAt time.Time  `json:"updated_at"`
	DeletedAt *time.Time `gorm:"index" json:"deleted_at,omitempty"`
}

// MaintenanceSession 维修会话表
// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type MaintenanceSession struct {
	ID                  string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID            string     `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	OrgID               string     `gorm:"type:uuid;index" json:"org_id"`
	MaintenanceTicketID string     `gorm:"type:uuid;not null" json:"maintenance_ticket_id"`
	WorkerID            *string    `gorm:"type:uuid;index" json:"worker_id"`
	Status              string     `gorm:"type:varchar(20);default:'pending';index" json:"status"`
	StartTime           *time.Time `json:"start_time"`
	EndTime             *time.Time `json:"end_time"`
	ProgressNotes       string     `gorm:"type:text" json:"progress_notes"`
	CompletionNotes     string     `gorm:"type:text" json:"completion_notes"`
	InspectionResult    string     `gorm:"type:varchar(20)" json:"inspection_result"`
	InspectionComment   string     `gorm:"type:text" json:"inspection_comment"`
	CreatedAt           time.Time  `json:"created_at"`
	UpdatedAt           time.Time  `json:"updated_at"`
}

// MaintenanceSessionRecord 维修记录表
// #2643: TenantID 列已改名 tenant_id_deprecated（P4 批 1，迁移 20261128002）；Go 字段名与 JSON 契约不变。
type MaintenanceSessionRecord struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID   string    `gorm:"type:uuid;index;not null;column:tenant_id_deprecated" json:"tenant_id"`
	SessionID  string    `gorm:"type:uuid;index;not null" json:"session_id"`
	RecordType string    `gorm:"type:varchar(20)" json:"record_type"`
	Content    string    `gorm:"type:text" json:"content"`
	CreatedAt  time.Time `json:"created_at"`
}

// RepairRecord stores individual repair session records (comments + photos)
type RepairRecord struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	InstrumentID string    `gorm:"type:uuid;not null;index" json:"instrument_id"`
	WorkerID     string    `gorm:"type:varchar(255);not null" json:"worker_id"`
	Comment      string    `gorm:"type:text" json:"comment"`
	Photos       string    `gorm:"type:jsonb;default:'[]'" json:"photos"`
	CreatedAt    time.Time `json:"created_at"`
}

// ForwardingSession 转发会话表
type ForwardingSession struct {
	ID               string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID         string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID            string `gorm:"type:uuid;index" json:"org_id"`
	LeaseSessionID   string `gorm:"type:uuid;not null;index" json:"lease_session_id"`
	OrderID          string `gorm:"type:uuid;index" json:"order_id"`
	MerchantID       string `gorm:"type:uuid;index" json:"merchant_id"`
	ForwardingSiteID string `gorm:"type:uuid;index" json:"forwarding_site_id"`
	Direction        string `gorm:"type:varchar(20);not null" json:"direction"`
	Status           string `gorm:"type:varchar(20);default:'pending';index" json:"status"`
	SessionCode      string `gorm:"type:varchar(6);uniqueIndex" json:"session_code"`
	InstrumentID     string `gorm:"type:uuid;index" json:"instrument_id"`
	TrackingNumbers  string `gorm:"type:jsonb" json:"tracking_numbers"`
	// #1934: 段级物流留痕（中转发货回填 / 中转收货拍照）
	TrackingCompany   string    `gorm:"type:varchar(100);not null;default:''" json:"tracking_company"`
	TrackingNumber    string    `gorm:"type:varchar(100);not null;default:''" json:"tracking_number"`
	Photos            *string   `gorm:"type:jsonb" json:"photos"`
	LogisticsFeeCents Cents     `gorm:"type:bigint;not null;default:0" json:"logistics_fee_cents"`
	Notes             string    `gorm:"type:text" json:"notes"`
	CreatedAt         time.Time `json:"created_at"`
	UpdatedAt         time.Time `json:"updated_at"`
}

// TransitShippingFee 受控商户中转物流费分段（#1934，docs/cases/transit.md v1）：
// 承担矩阵 —— 顾客承担 ①(受控→中转, outbound) + ②(中转→顾客, outbound) + ③(顾客→中转, return)；
// 商户承担 ④(中转→受控, return)。订单详情「物流费」= SUM(paid_by='customer')。
type TransitShippingFee struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID    string    `gorm:"type:uuid;index;not null" json:"order_id"`
	Direction  string    `gorm:"type:varchar(20);not null" json:"direction"` // outbound / return
	Segment    int       `gorm:"not null" json:"segment"`                    // 1..4（矩阵编号）
	Amount     Cents     `gorm:"type:bigint;not null;default:0" json:"amount"`
	PaidBy     string    `gorm:"type:varchar(20);not null" json:"paid_by"` // customer / merchant
	RecordedBy string    `gorm:"type:varchar(255);not null" json:"recorded_by"`
	CreatedAt  time.Time `json:"created_at"`
}

func (TransitShippingFee) TableName() string { return "transit_shipping_fees" }

// ElectronicContract 电子合同表
type ElectronicContract struct {
	ID             string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID       string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID          *string   `gorm:"type:uuid;index" json:"org_id"`
	OrderID        string    `gorm:"type:uuid;not null;index" json:"order_id"`
	UserID         string    `gorm:"type:uuid;not null;index" json:"user_id"`
	InstrumentID   string    `gorm:"type:uuid;not null" json:"instrument_id"`
	ContractURL    string    `gorm:"type:varchar(500);not null" json:"contract_url"`
	ContractNumber string    `gorm:"type:varchar(50);unique" json:"contract_number"`
	GeneratedAt    time.Time `json:"generated_at"`
	Status         string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	CreatedAt      time.Time `json:"created_at"`
}

// DamageReport 定损报告表
type DamageReport struct {
	ID                string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID          string     `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID             string     `gorm:"type:uuid;index" json:"org_id"`
	LeaseID           string     `gorm:"type:uuid;not null;index" json:"lease_id"`
	InstrumentID      string     `gorm:"type:uuid;not null" json:"instrument_id"`
	UserID            string     `gorm:"type:uuid;not null;index" json:"user_id"`
	DamageAmount      *Cents     `gorm:"type:bigint" json:"damage_amount,omitempty"`
	DamageDescription string     `gorm:"type:text" json:"damage_description"`
	AssessedBy        *string    `gorm:"type:uuid;index" json:"assessed_by"`
	AssessedAt        *time.Time `json:"assessed_at"`
	DepositDeducted   Cents      `gorm:"type:bigint;default:0" json:"deposit_deducted"`
	Status            string     `gorm:"type:varchar(20);default:'pending';index" json:"status"`
	// 验收字段（#1708 并入）：所有验收（含 good 无损坏）统一
	// 写入 damage_reports（原定损评估表已合并废弃）。
	Condition             string     `gorm:"type:varchar(20)" json:"condition"`
	Notes                 string     `gorm:"type:text" json:"notes"`
	ScanTime              *time.Time `json:"scan_time"`
	OverdueDays           int        `gorm:"default:0" json:"overdue_days"`
	OverdueFee            Cents      `gorm:"type:bigint;default:0" json:"overdue_fee"`
	AdditionalShippingFee Cents      `gorm:"type:bigint;default:0" json:"additional_shipping_fee"` // #1801: 归还时追加物流费
	CreatedAt             time.Time  `json:"created_at"`
	UpdatedAt             time.Time  `json:"updated_at"`
}

// AppealStatus constants
const (
	AppealStatusPending   = "pending"
	AppealStatusReviewing = "reviewing" // v3: transit site employee reviewing/desensitizing
	AppealStatusForwarded = "forwarded" // v3: forwarded to controlled site admin
	AppealStatusClosed    = "closed"
)

// Appeal 申诉记录表
type Appeal struct {
	ID               string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID         string     `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID            string     `gorm:"type:uuid;index" json:"org_id"`
	SiteID           string     `gorm:"type:uuid;index" json:"site_id"`
	Category         string     `gorm:"type:varchar(30)" json:"category"`
	ObjectType       string     `gorm:"type:varchar(30)" json:"object_type"`
	ObjectID         string     `gorm:"type:uuid;index" json:"object_id"`
	AppellantID      string     `gorm:"type:varchar(255)" json:"appellant_id"`
	Description      string     `gorm:"type:text" json:"description"`
	Images           string     `gorm:"type:jsonb;default:'[]'" json:"images"`
	DamageReportID   *string    `gorm:"type:uuid;index" json:"damage_report_id,omitempty"`
	UserID           *string    `gorm:"type:uuid;index" json:"user_id,omitempty"`
	AppealReason     *string    `gorm:"type:text" json:"appeal_reason,omitempty"`
	ReviewerID       string     `gorm:"type:varchar(255)" json:"reviewer_id,omitempty"`                                      // v3: transit site employee reviewing
	DesensitizedDesc string     `gorm:"type:text;column:desensitized_description" json:"desensitized_description,omitempty"` // v3: stripped of user contact info
	ForwardedTo      string     `gorm:"type:varchar(255)" json:"forwarded_to,omitempty"`                                     // v3: controlled site admin
	Status           string     `gorm:"type:varchar(20);default:'pending';index" json:"status"`
	SubmittedAt      time.Time  `json:"submitted_at"`
	ResolvedAt       *time.Time `json:"resolved_at,omitempty"`
	Resolution       string     `gorm:"type:varchar(20)" json:"resolution"`
	FinalAmount      *Cents     `gorm:"type:bigint" json:"final_amount,omitempty"`
	ManagerComment   string     `gorm:"type:text" json:"manager_comment"`
	ResolvedBy       *string    `gorm:"type:uuid" json:"resolved_by"`
	CreatedAt        time.Time  `json:"created_at"`
	UpdatedAt        time.Time  `json:"updated_at"`
	ClosedAt         *time.Time `json:"closed_at"`
}

// OrderStatusHistory 订单状态历史表
type OrderStatusHistory struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID   string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID      *string   `gorm:"type:uuid;index" json:"org_id"`
	OrderID    string    `gorm:"type:uuid;not null;index" json:"order_id"`
	StatusFrom string    `gorm:"type:varchar(40)" json:"status_from"`
	StatusTo   string    `gorm:"type:varchar(40)" json:"status_to"`
	Notes      string    `gorm:"type:text" json:"notes"`
	ChangedBy  *string   `gorm:"type:uuid;index" json:"changed_by"`
	ChangedAt  time.Time `json:"changed_at"`
	CreatedAt  time.Time `json:"created_at"`
	UpdatedAt  time.Time `json:"updated_at"`
}

func (OrderStatusHistory) TableName() string {
	return "order_status_history"
}

// Merchant represents a merchant/organization entity aligned with IAM Organization
type Merchant struct {
	ID                 string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID           string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID              string    `gorm:"type:uuid;index;not null" json:"org_id"`
	Name               string    `gorm:"type:varchar(255);not null" json:"name"`
	Code               string    `gorm:"type:varchar(100)" json:"code"`
	ContactName        string    `gorm:"type:varchar(255)" json:"contact_name"`
	ContactEmail       string    `gorm:"type:varchar(255)" json:"contact_email"`
	ContactPhone       string    `gorm:"type:varchar(50)" json:"contact_phone"`
	Phone              string    `gorm:"type:varchar(50)" json:"phone"`
	Address            string    `gorm:"type:text" json:"address"`
	AdminUID           string    `gorm:"type:uuid;index" json:"admin_uid"`
	AdminPending       bool      `gorm:"default:false" json:"admin_pending"`
	Status             string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	MerchantType       string    `gorm:"type:varchar(20);default:'full'" json:"merchant_type"`
	TransitAddress     string    `gorm:"type:text" json:"transit_address"`
	TransitPhone       string    `gorm:"type:varchar(50)" json:"transit_phone"`
	TransitContactName string    `gorm:"type:varchar(255)" json:"transit_contact_name"`
	RebateOptIn        bool      `gorm:"default:true" json:"rebate_opt_in"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

// SiteMember represents the many-to-many relationship between users and sites
type SiteMember struct {
	ID       string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	SiteID   string `gorm:"type:uuid;not null;index:idx_site_members_unique" json:"site_id"`
	UserID   string `gorm:"type:uuid;not null;index:idx_site_members_unique" json:"user_id"`
	// Role is the primary role (backward compatible). Roles (#2034) carries the
	// full set — a user may hold several roles in one site (e.g. 员工+维修师傅).
	Role      string    `gorm:"type:varchar(20);default:'Staff'" json:"role"`
	Roles     []string  `gorm:"type:jsonb;serializer:json;not null;default:'[]'" json:"roles"`
	Status    string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	IamTaskID string    `gorm:"type:varchar(255)" json:"iam_task_id"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// BeforeCreate 保证 Roles 非 nil（#2034 roles 列为 NOT NULL）：
// 未显式设置时从主 Role 派生，避免 GORM 将 nil 切片序列化为 SQL NULL。
func (m *SiteMember) BeforeCreate(tx *gorm.DB) error {
	if len(m.Roles) == 0 {
		if m.Role != "" {
			m.Roles = []string{m.Role}
		} else {
			m.Roles = []string{}
		}
	}
	return nil
}

// EffectiveRoles returns the full role set, falling back to the primary Role
// for rows written before the multi-role column existed (#2034).
func (s SiteMember) EffectiveRoles() []string {
	if len(s.Roles) > 0 {
		return s.Roles
	}
	if s.Role != "" {
		return []string{s.Role}
	}
	return nil
}

// MemberIdentity is the live identity snapshot used by site member transfer
// approval (#3623). It is stored as JSONB on SiteMemberTransferRequest.
type MemberIdentity struct {
	Kind      string   `json:"kind"` // site_member | merchant_member | technician
	SiteID    string   `json:"site_id,omitempty"`
	SiteName  string   `json:"site_name,omitempty"`
	SiteOrgID string   `json:"site_org_id,omitempty"`
	OrgID     string   `json:"org_id,omitempty"`
	Role      string   `json:"role,omitempty"`
	Roles     []string `json:"roles,omitempty"`
	Label     string   `json:"label"`
}

// SiteMemberTransferRequest records a site admin's request to transfer a member
// out of their site. The merchant admin approves/rejects it (#3623).
type SiteMemberTransferRequest struct {
	ID               string           `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID         string           `gorm:"type:uuid;index;not null" json:"tenant_id"`
	MerchantID       string           `gorm:"type:uuid;index;not null" json:"merchant_id"`
	MerchantOrgID    string           `gorm:"type:uuid;index;not null" json:"merchant_org_id"`
	SiteID           string           `gorm:"type:uuid;index;not null" json:"site_id"`
	SiteOrgID        string           `gorm:"type:uuid" json:"site_org_id"`
	UserID           string           `gorm:"type:uuid;index;not null" json:"user_id"`
	Role             string           `gorm:"type:varchar(20)" json:"role"`
	Roles            []string         `gorm:"type:jsonb;serializer:json;not null;default:'[]'" json:"roles"`
	Status           string           `gorm:"type:varchar(20);not null;default:'pending';index" json:"status"` // pending|approved|rejected
	RequestedBy      string           `gorm:"type:uuid;index" json:"requested_by"`
	RequestedByName  string           `gorm:"type:varchar(255)" json:"requested_by_name"`
	RequestNote      string           `gorm:"type:text" json:"request_note"`
	RequestedAt      time.Time        `gorm:"not null;default:now()" json:"requested_at"`
	DecidedBy        *string          `gorm:"type:uuid" json:"decided_by"`
	DecidedAt        *time.Time       `json:"decided_at"`
	DecisionScope    *string          `gorm:"type:varchar(20)" json:"decision_scope"`  // site_only|merchant_dismiss
	IdentityResult   *string          `gorm:"type:varchar(20)" json:"identity_result"` // single|multi
	IdentitySnapshot []MemberIdentity `gorm:"type:jsonb;serializer:json;not null;default:'[]'" json:"identity_snapshot"`
	UnbindScope      []string         `gorm:"type:jsonb;serializer:json;not null;default:'[]'" json:"unbind_scope"`
	RejectReason     string           `gorm:"type:text" json:"reject_reason"`
	CreatedAt        time.Time        `json:"created_at"`
	UpdatedAt        time.Time        `json:"updated_at"`
}

func (SiteMemberTransferRequest) TableName() string { return "site_member_transfer_requests" }

// StaffInvite is a single-use invite code that lets a person join an org as
// staff under their OWN account (#2031 邀请制自助加入). The admin only issues
// the code; the invitee redeems it while logged in, so no admin代挂 and no SMS
// are required (一人一号).
type StaffInvite struct {
	ID       string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID string `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID    string `gorm:"type:uuid;not null" json:"org_id"`
	// SiteID 网点范围；商户/平台级邀请为 NULL（#2114）
	SiteID *string `gorm:"type:uuid;index" json:"site_id,omitempty"`
	// Kind 邀请类型：site_member | merchant_member | merchant_staff | platform_staff（#2114）
	Kind string `gorm:"type:varchar(20);default:'site_member'" json:"kind"`
	// InviteeUserID 被邀请人（既有用户）本地 ID；#2052 邀请通知据此校验「接受人=被邀请人」
	InviteeUserID *string `gorm:"type:uuid;index" json:"invitee_user_id,omitempty"`
	// InviteeIdentifier 未注册被邀请人（P3）的手机/邮箱（#2114）
	InviteeIdentifier string  `gorm:"type:varchar(255)" json:"invitee_identifier,omitempty"`
	InviteeName       string  `gorm:"type:varchar(255)" json:"invitee_name,omitempty"`
	Role              string  `gorm:"type:varchar(20);not null" json:"role"`
	Code              string  `gorm:"type:varchar(32);not null;uniqueIndex" json:"code"`
	CreatedBy         *string `gorm:"type:uuid" json:"created_by,omitempty"`
	// RequestedBy 网点管理员提交申请的人（#2114，status=pending_approval）
	RequestedBy *string `gorm:"type:uuid;index" json:"requested_by,omitempty"`
	RequestNote string  `gorm:"type:text" json:"request_note,omitempty"`
	// ApprovedBy/ApprovedAt 商户管理员审批留痕（#2114）
	ApprovedBy   *string    `gorm:"type:uuid" json:"approved_by,omitempty"`
	ApprovedAt   *time.Time `json:"approved_at,omitempty"`
	RejectReason string     `gorm:"type:text" json:"reject_reason,omitempty"`
	ExpiresAt    time.Time  `json:"expires_at"`
	Status       string     `gorm:"type:varchar(20);default:'pending'" json:"status"`
	AcceptedBy   *string    `gorm:"type:uuid" json:"accepted_by,omitempty"`
	AcceptedAt   *time.Time `json:"accepted_at"`
	CreatedAt    time.Time  `json:"created_at"`
	UpdatedAt    time.Time  `json:"updated_at"`
}

// PendingOrder 缓存未实名用户被拦截时的下单表单，实名通过后可回跳继续提交
// （#2037/#2041）。一个用户可缓存多条（上限由 handler 控制）。
type PendingOrder struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	UserID    string    `gorm:"type:uuid;index;not null" json:"user_id"`
	Payload   string    `gorm:"type:jsonb;not null" json:"payload"`               // 下单表单（JSON）
	Status    string    `gorm:"type:varchar(20);default:'pending'" json:"status"` // pending/submitted/abandoned
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// MerchantMember is the merchant-level counterpart of SiteMember.
// IAM binding org for a merchant is its own tenant_id.
type MerchantMember struct {
	ID           string         `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string         `gorm:"type:uuid;not null;index:idx_mm_tenant" json:"tenant_id"`
	MerchantID   string         `gorm:"type:uuid;not null;index:idx_mm_merchant" json:"merchant_id"`
	UserID       string         `gorm:"type:uuid;not null;index:idx_mm_unique" json:"user_id"`
	Role         string         `gorm:"type:varchar(20);default:'site_member'" json:"role"`
	Status       string         `gorm:"type:varchar(20);default:'active'" json:"status"`
	CusPermCodes pq.StringArray `gorm:"type:text[];default:'{}'" json:"cus_perm_codes"`
	CreatedAt    time.Time      `json:"created_at"`
	UpdatedAt    time.Time      `json:"updated_at"`
}

func (MerchantMember) TableName() string { return "merchant_members" }

// ConfirmationSession handles user invitation confirmation flow
type ConfirmationSession struct {
	ID             string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID       string     `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID          string     `gorm:"type:uuid;index;not null" json:"org_id"`
	UserID         string     `gorm:"type:uuid;not null;index" json:"user_id"`
	ConfirmType    string     `gorm:"type:varchar(20);not null" json:"confirm_type"`
	ConfirmTarget  string     `gorm:"type:varchar(255);not null" json:"confirm_target"`
	MerchantID     string     `gorm:"type:uuid;index" json:"merchant_id"`
	ActionType     string     `gorm:"type:varchar(50);not null" json:"action_type"`
	ActionTargetID string     `gorm:"type:uuid" json:"action_target_id"`
	IAMSessionID   string     `gorm:"type:varchar(255);index" json:"iam_session_id"`
	CallbackURL    string     `gorm:"type:varchar(500)" json:"callback_url"`
	Status         string     `gorm:"type:varchar(20);default:'waiting';index" json:"status"`
	Message        string     `gorm:"type:text" json:"message"`
	Token          string     `gorm:"type:varchar(100);uniqueIndex" json:"token"`
	ExpiresAt      time.Time  `gorm:"not null" json:"expires_at"`
	ConfirmedAt    *time.Time `json:"confirmed_at"`
	CreatedAt      time.Time  `json:"created_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
}

// InstrumentPhotoBatch stores photo batch metadata for instruments
type InstrumentPhotoBatch struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	InstrumentID string    `gorm:"type:uuid;index;not null" json:"instrument_id"`
	BatchType    string    `gorm:"type:varchar(20);not null;index" json:"batch_type"`
	StoragePath  string    `gorm:"type:varchar(500);not null" json:"storage_path"`
	OperatorID   string    `gorm:"type:uuid;index" json:"operator_id"`
	CreatedAt    time.Time `json:"created_at"`
}

// Role defines a role template with cus_perm codes (IAM cache)
type Role struct {
	ID            string         `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID      string         `gorm:"type:uuid;not null;uniqueIndex:idx_tenant_code" json:"tenant_id"`
	IAMTemplateID string         `gorm:"type:varchar(100)" json:"iam_template_id"`
	Name          string         `gorm:"type:varchar(100);not null" json:"name"`
	Code          string         `gorm:"type:varchar(50);not null;uniqueIndex:idx_tenant_code" json:"code"`
	CusPermCodes  pq.StringArray `gorm:"type:text[];default:'{}'" json:"cus_perm_codes"`
	IsSystem      bool           `gorm:"default:false" json:"is_system"`
	CreatedAt     time.Time      `json:"created_at"`
	UpdatedAt     time.Time      `json:"updated_at"`
}

type PricingTemplate struct {
	ID              string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	Code            string    `gorm:"type:varchar(50);uniqueIndex;not null" json:"code"`
	Name            string    `gorm:"type:varchar(100);not null" json:"name"`
	Description     string    `gorm:"type:text" json:"description"`
	ConfigSchema    string    `gorm:"type:jsonb;not null;default:'{}'" json:"config_schema"`
	IsActive        bool      `gorm:"default:true" json:"is_active"`
	IsSystemDefault bool      `gorm:"default:false" json:"is_system_default"`
	CreatedAt       time.Time `json:"created_at"`
}

type MerchantPricingConfig struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID   string    `gorm:"type:uuid;uniqueIndex;not null" json:"tenant_id"`
	TemplateID string    `gorm:"type:uuid;not null" json:"template_id"`
	Config     string    `gorm:"type:jsonb;not null;default:'{}'" json:"config"`
	UpdatedAt  time.Time `json:"updated_at"`
	UpdatedBy  string    `gorm:"type:varchar(255)" json:"updated_by"`
}

type InstrumentMedia struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	OrgID        string    `gorm:"type:uuid;index" json:"org_id"`
	InstrumentID *string   `gorm:"type:uuid;index" json:"instrument_id"`
	ObjectType   string    `gorm:"type:varchar(30)" json:"object_type"`
	ObjectID     *string   `gorm:"type:uuid;index" json:"object_id"`
	BatchID      string    `gorm:"type:uuid;index;not null" json:"batch_id"`
	BatchType    string    `gorm:"type:varchar(20);not null" json:"batch_type"`
	FileName     string    `gorm:"type:varchar(255);not null" json:"file_name"`
	FileType     string    `gorm:"type:varchar(10);not null" json:"file_type"`
	FileSize     int64     `gorm:"default:0" json:"file_size"`
	StorageKey   string    `gorm:"type:varchar(500);not null" json:"storage_key"`
	IsDisplay    bool      `gorm:"default:false" json:"is_display"`
	SortOrder    int       `gorm:"default:0" json:"sort_order"`
	CreatedAt    time.Time `json:"created_at"`
}

// UserAddress stores user's shipping addresses
type UserAddress struct {
	ID            string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID        string    `gorm:"type:uuid;index;not null" json:"user_id"`
	RecipientName string    `gorm:"type:varchar(100)" json:"recipient_name"`
	Phone         string    `gorm:"type:varchar(50)" json:"phone"`
	Province      string    `gorm:"type:varchar(50)" json:"province"`
	City          string    `gorm:"type:varchar(50)" json:"city"`
	District      string    `gorm:"type:varchar(50)" json:"district"`
	Detail        string    `gorm:"type:varchar(500)" json:"detail"`
	PostalCode    string    `gorm:"type:varchar(20)" json:"postal_code"`
	IsDefault     bool      `gorm:"default:false" json:"is_default"`
	CreatedAt     time.Time `json:"created_at"`
	UpdatedAt     time.Time `json:"updated_at"`
}

type SystemSetting struct {
	ID           string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID     string    `gorm:"type:uuid;index;not null;uniqueIndex:idx_setting_tenant_key" json:"tenant_id"`
	SettingKey   string    `gorm:"type:varchar(100);not null;uniqueIndex:idx_setting_tenant_key" json:"setting_key"`
	SettingValue string    `gorm:"type:text;not null;default:''" json:"setting_value"`
	UpdatedAt    time.Time `json:"updated_at"`
	UpdatedBy    string    `gorm:"type:varchar(255)" json:"updated_by"`
}

// MediaAsset tracks every physical file written under uploads/media/ for
// orphan detection and periodic cleanup. instrument_media remains the
// authoritative source for business media; MediaAsset is a unified index only.
type MediaAsset struct {
	ID               string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	StorageKey       string    `gorm:"type:varchar(500);not null;uniqueIndex:uq_media_assets_storage_key" json:"storage_key"`
	SourceType       string    `gorm:"type:varchar(30);not null" json:"source_type"`
	SourceID         string    `gorm:"type:varchar(100)" json:"source_id"`
	IsReferenced     bool      `gorm:"not null;default:true" json:"is_referenced"`
	RefCount         int       `gorm:"not null;default:1" json:"ref_count"`
	FileSize         int64     `gorm:"type:bigint" json:"file_size"`
	FileType         string    `gorm:"type:varchar(10)" json:"file_type"`
	ContentSHA256    *string   `gorm:"column:content_sha256;type:varchar(64);->" json:"content_sha256,omitempty"`
	CreatedAt        time.Time `json:"created_at"`
	LastReferencedAt time.Time `json:"last_referenced_at"`
}

// IdentityMediaPurgeTask (#3827): durable post-review identity media deletion
// task. Written in the review transaction, then physically deleted after commit
// with scheduler retries on failure.
type IdentityMediaPurgeTask struct {
	ID             string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	IdempotencyKey string     `gorm:"type:varchar(120);not null;uniqueIndex:uq_identity_media_purge_idem" json:"idempotency_key"`
	UserID         string     `gorm:"type:uuid;not null;index:idx_identity_media_purge_user" json:"user_id"`
	BatchID        string     `gorm:"type:uuid" json:"batch_id"`
	Kind           string     `gorm:"type:varchar(20)" json:"kind"`
	PurgePrefix    string     `gorm:"type:varchar(300)" json:"purge_prefix"`
	Payload        string     `gorm:"type:jsonb;not null;default:'[]'" json:"payload"`
	Status         string     `gorm:"type:varchar(20);not null;default:'pending'" json:"status"`
	Attempts       int        `gorm:"not null;default:0" json:"attempts"`
	LastError      string     `gorm:"type:text" json:"last_error"`
	CreatedAt      time.Time  `json:"created_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
	CompletedAt    *time.Time `json:"completed_at,omitempty"`
}

// TransitRoute maps a controlled site to its transit site.
type TransitRoute struct {
	ID               string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	ControlledSiteID string    `gorm:"type:uuid;index;not null" json:"controlled_site_id"`
	TransitSiteID    string    `gorm:"type:uuid;index;not null" json:"transit_site_id"`
	Priority         int       `gorm:"default:0" json:"priority"`
	IsDefault        bool      `gorm:"default:false" json:"is_default"`
	CreatedAt        time.Time `json:"created_at"`
}

// TransitOrderStatus constants
const (
	TransitOrderDispatching = "dispatching"
	TransitOrderArrived     = "arrived"
	TransitOrderRepacked    = "repacked"
	TransitOrderShipped     = "shipped"
)

// TransitOrder links a lease order with its transit workflow.
type TransitOrder struct {
	ID                   string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID              string    `gorm:"type:uuid;index;not null" json:"order_id"`
	TransitSiteID        string    `gorm:"type:uuid;index;not null" json:"transit_site_id"`
	ControlledSiteID     string    `gorm:"type:uuid;index;not null" json:"controlled_site_id"`
	Status               string    `gorm:"type:varchar(20);default:'dispatching'" json:"status"`
	UnpackPhotos         string    `gorm:"type:jsonb;default:'[]'" json:"unpack_photos"`
	RepackCompany        string    `gorm:"type:varchar(100)" json:"repack_company"`
	RepackTrackingNumber string    `gorm:"type:varchar(100)" json:"repack_tracking_number"`
	TransitOrderNumber   string    `gorm:"type:varchar(50)" json:"transit_order_number"`
	CreatedAt            time.Time `json:"created_at"`
	UpdatedAt            time.Time `json:"updated_at"`
}

// RepairTransitStatus constants
// v3: added pending_activation/active/received/relayed; deprecated inbound/transiting/outbound/sent_back
const (
	RepairTransitInbound           = "inbound"    // Deprecated: v3 direction=in, status=active
	RepairTransitTransiting        = "transiting" // Deprecated: v3
	RepairTransitOutbound          = "outbound"   // Deprecated: v3 direction=out, status=active
	RepairTransitSentBack          = "sent_back"  // Deprecated: v3
	RepairTransitPendingActivation = "pending_activation"
	RepairTransitActive            = "active"
	RepairTransitReceived          = "received"
	RepairTransitRelayed           = "relayed"
)

// RepairTransitOrderDirection constants
const (
	RepairTransitDirIn  = "in"
	RepairTransitDirOut = "out"
)

// RepairTransitOrder links a repair request with its transit workflow.
type RepairTransitOrder struct {
	ID                   string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	RepairRequestID      string    `gorm:"type:uuid;index" json:"repair_request_id"`
	TransitSiteID        string    `gorm:"type:uuid;index;not null" json:"transit_site_id"`
	ControlledSiteID     string    `gorm:"type:uuid;index" json:"controlled_site_id"`
	Direction            string    `gorm:"type:varchar(10)" json:"direction"` // v3: in/out
	Status               string    `gorm:"type:varchar(20);default:'pending_activation'" json:"status"`
	TransitServiceFee    *Cents    `gorm:"type:bigint" json:"transit_service_fee"`   // v3
	TransitLogisticsFee  *Cents    `gorm:"type:bigint" json:"transit_logistics_fee"` // v3
	Note                 string    `gorm:"type:text" json:"note"`                    // v3
	UnpackPhotos         string    `gorm:"type:jsonb;default:'[]'" json:"unpack_photos"`
	RepackCompany        string    `gorm:"type:varchar(100)" json:"repack_company"`
	RepackTrackingNumber string    `gorm:"type:varchar(100)" json:"repack_tracking_number"`
	TransitOrderNumber   string    `gorm:"type:varchar(50)" json:"transit_order_number"`
	CreatedAt            time.Time `json:"created_at"`
	UpdatedAt            time.Time `json:"updated_at"`
}

// WarningStatus constants
const (
	WarningStatusOpen         = "open"
	WarningStatusAcknowledged = "acknowledged"
	WarningStatusResolved     = "resolved"
)

// WarningSeverity constants
const (
	WarningSeverityLow    = "low"
	WarningSeverityMedium = "medium"
	WarningSeverityHigh   = "high"
)

// Warning represents an alert record in the warning system.
type Warning struct {
	ID          string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	SiteID      string     `gorm:"type:uuid;index" json:"site_id"`
	MerchantID  string     `gorm:"type:uuid;index" json:"merchant_id"`
	Reason      string     `gorm:"type:varchar(50);not null" json:"reason"`
	Category    string     `gorm:"type:varchar(30)" json:"category"`
	Level       string     `gorm:"type:varchar(10);default:'low'" json:"level"`
	ObjectType  string     `gorm:"type:varchar(30)" json:"object_type"`
	ObjectID    string     `gorm:"type:uuid;index" json:"object_id"`
	Description string     `gorm:"type:text" json:"description"`
	Status      string     `gorm:"type:varchar(20);default:'open'" json:"status"`
	CreatedAt   time.Time  `json:"created_at"`
	ResolvedAt  *time.Time `json:"resolved_at,omitempty"`
	ResolvedBy  *string    `gorm:"type:uuid" json:"resolved_by"`
	// #1898: last time a warning e-mail was sent (cooldown/repeat window).
	LastNotifiedAt *time.Time `gorm:"type:timestamptz" json:"last_notified_at,omitempty"`
}

// Banner stores WeChat homepage carousel images
type Banner struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string    `gorm:"type:uuid;index" json:"tenant_id"`
	ImageURL  string    `gorm:"type:varchar(500);not null" json:"image_url"`
	LinkURL   string    `gorm:"type:varchar(500)" json:"link_url"`
	Title     string    `gorm:"type:varchar(200)" json:"title"`
	SortOrder int       `gorm:"default:0;index" json:"sort_order"`
	Status    string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	BgColor   string    `gorm:"type:varchar(7);default:'#915F38'" json:"bg_color"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// MallImage 商城页图片（#2210）：平台级全站配置，与租户无关
// （读 = 公开 status='active'；写 = namespace_admin `mall_image:manage`）。
type MallImage struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	ImageURL  string    `gorm:"type:varchar(500);not null" json:"image_url"`
	LinkURL   string    `gorm:"type:varchar(500)" json:"link_url"`
	Title     string    `gorm:"type:varchar(200)" json:"title"`
	SortOrder int       `gorm:"default:0;index" json:"sort_order"`
	Status    string    `gorm:"type:varchar(20);default:'active'" json:"status"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

// InvoiceApplication represents a customer's invoice request grouped by merchant.
// One application = one merchant's set of orders from a single submission.
type InvoiceApplication struct {
	ID       string `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID   string `gorm:"type:uuid;not null;index" json:"user_id"`
	TenantID string `gorm:"type:uuid;not null;index" json:"tenant_id"`
	Status   string `gorm:"type:varchar(20);not null;default:'pending'" json:"status"` // pending | replied
	// #1941 发票信息（按商户分组，每个分组=一张发票）
	InvoiceType string     `gorm:"type:varchar(20);not null;default:'普通'" json:"invoice_type"` // 普通 | 专用
	Title       string     `gorm:"type:varchar(255);not null;default:''" json:"title"`         // 发票抬头
	TaxNumber   string     `gorm:"type:varchar(50)" json:"tax_number"`                         // 税号（个人抬头可空）
	TotalAmount Cents      `gorm:"type:bigint;not null;default:0" json:"total_amount"`
	OrderCount  int        `gorm:"not null;default:0" json:"order_count"`
	Reply       *string    `gorm:"type:text" json:"reply"`
	InvoiceFile *string    `gorm:"type:text" json:"invoice_file"`
	RepliedAt   *time.Time `gorm:"type:timestamptz" json:"replied_at"`
	CreatedAt   time.Time  `json:"created_at"`
	UpdatedAt   time.Time  `json:"updated_at"`
	// Orders is a computed join field, not stored in DB
	Orders       []Order `gorm:"-" json:"orders,omitempty"`
	MerchantName string  `gorm:"-" json:"merchant_name,omitempty"`
}

// InstrumentLossRecord 乐器丢失记录（#1948，LS-00）：
// 员工裁量制——责任方/比例/赔偿额由员工填写，系统按 LS-03 分场景结算；
// 冲正/恢复留痕见 LS-05/LS-05a。
type InstrumentLossRecord struct {
	ID                string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID          string     `gorm:"type:uuid;index" json:"tenant_id"`
	InstrumentID      string     `gorm:"type:uuid;index;not null" json:"instrument_id"`
	OrderID           *string    `gorm:"type:uuid;index" json:"order_id"`                    // 关联租约订单（纯库存为 NULL）
	ResponsibleParty  string     `gorm:"type:varchar(20);not null" json:"responsible_party"` // user|logistics|platform|site
	UserRatio         int        `gorm:"not null;default:0" json:"user_ratio"`               // 0-100
	CompensationCents Cents      `gorm:"type:bigint;not null;default:0" json:"compensation_cents"`
	UserBurdenCents   Cents      `gorm:"type:bigint;not null;default:0" json:"user_burden_cents"` // 员工可覆盖
	Description       string     `gorm:"type:text" json:"description"`
	Photos            string     `gorm:"type:jsonb;default:'[]'" json:"photos"`
	SettledAt         *time.Time `json:"settled_at"` // 租约结算完成时间（纯库存 NULL）
	SettleBreakdown   string     `gorm:"type:jsonb;default:'{}'" json:"settle_breakdown"`
	CreatedBy         string     `gorm:"type:varchar(255)" json:"created_by"`
	// 恢复留痕（LS-05）
	RestoredAt         *time.Time `json:"restored_at"`
	RestoredDamaged    bool       `gorm:"default:false" json:"restored_damaged"`
	RestoreDescription string     `gorm:"type:text" json:"restore_description"`
	RestorePhotos      string     `gorm:"type:jsonb;default:'[]'" json:"restore_photos"`
	// ⛔ 冲正留痕 —— **已作废（2026-09-18）**：LS-05a 取消找回冲正，找回仅「恢复上架」。
	// 列保留以兼容历史行，**新流程不再写入**（#1979）。
	ReversedAt          *time.Time `json:"reversed_at"`
	ReversedAmountCents Cents      `gorm:"type:bigint;default:0" json:"reversed_amount_cents"`
	DeductedDamageCents Cents      `gorm:"type:bigint;default:0" json:"deducted_damage_cents"`
	DeductedIdleCents   Cents      `gorm:"type:bigint;default:0" json:"deducted_idle_cents"`
	ReverseNote         string     `gorm:"type:text" json:"reverse_note"`
	CreatedAt           time.Time  `json:"created_at"`
	UpdatedAt           time.Time  `json:"updated_at"`
}

// TechnicianProfile 维修师傅档案（#1974 T1，2026-09-18 设计变更）：
// 师傅**直属商户**（tenant 级，不再挂靠网点）；档案含个人照片/介绍/专长年限。
type TechnicianProfile struct {
	ID         string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	UserID     string    `gorm:"type:uuid;index;not null" json:"user_id"`
	TenantID   string    `gorm:"type:uuid;index;not null" json:"tenant_id"`
	Photo      string    `gorm:"type:varchar(500)" json:"photo"`
	Bio        string    `gorm:"type:text" json:"bio"`
	Experience string    `gorm:"type:jsonb;default:'[]'" json:"experience"` // [{craft, years}]
	Status     string    `gorm:"type:varchar(20);default:'active';index" json:"status"`
	CreatedAt  time.Time `json:"created_at"`
	UpdatedAt  time.Time `json:"updated_at"`
}

// OrderNoPrefix 业务订单号前缀（#1965）：`YL<YYYYMMDD>-<NNN>`（当日第 N 单）
const OrderNoPrefix = "YL"

// OrderTermVersion (#2282 P4a): append-only term snapshot; pricing_breakdown stays immutable.
type OrderTermVersion struct {
	ID              string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID         string    `gorm:"type:uuid;not null;uniqueIndex:idx_term_order_version" json:"order_id"`
	Version         int       `gorm:"not null;uniqueIndex:idx_term_order_version" json:"version"`
	StartDate       *string   `gorm:"type:date" json:"start_date"`
	EndDate         *string   `gorm:"type:date" json:"end_date"`
	Days            int       `gorm:"not null;default:0" json:"days"`
	TierSegments    string    `gorm:"type:jsonb;not null;default:'[]'" json:"tier_segments"`
	TotalAmount     Cents     `gorm:"type:bigint;not null;default:0" json:"total_amount"`
	PaymentRecordID *string   `gorm:"type:uuid" json:"payment_record_id,omitempty"`
	CreatedAt       time.Time `json:"created_at"`
}

// ReferralCommission (#2282 P4c): 结算返点幂等台账（order_id 唯一）。
type ReferralCommission struct {
	ID          string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	OrderID     string    `gorm:"type:uuid;not null;uniqueIndex" json:"order_id"`
	ReferrerID  string    `gorm:"type:uuid;not null;index" json:"referrer_id"`
	AmountCents Cents     `gorm:"type:bigint;not null;default:0" json:"amount_cents"`
	LevelID     *int      `gorm:"type:int" json:"level_id,omitempty"`
	BasisCents  Cents     `gorm:"type:bigint;not null;default:0" json:"basis_cents"`
	CreatedAt   time.Time `json:"created_at"`
}

// PCSession (#2456): PC 管理后台 idle timeout 的会话锚点。
// 仅 PC 入口（OAuth 回调 / 账密登录）写入；H5 与小程序不写本表，因此
// /auth/refresh 仅在 refresh_hash 命中本行时才执行静置超时判定（D5）。
type PCSession struct {
	ID             string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	IAMSub         string     `gorm:"type:varchar(255);not null;index:idx_pc_sessions_iam_sub" json:"iam_sub"`
	RefreshHash    string     `gorm:"type:varchar(64);not null;uniqueIndex:idx_pc_sessions_refresh_hash" json:"refresh_hash"`
	LastActivityAt time.Time  `gorm:"type:timestamptz;not null;default:now()" json:"last_activity_at"`
	RevokedAt      *time.Time `json:"revoked_at,omitempty"`
	CreatedAt      time.Time  `json:"created_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
}

// TenantUserProfile (#3299) 是「用户 × 租户」的组织昵称：商户为该用户设定的展示名。
// 工作场合展示 = 组织昵称 → 个人姓名（users.name）；顾客场合不读本表（个人昵称优先）。
// 唯一键 (tenant_id, user_id) → 单用户在同一商户只有一行，写入即 upsert。
type TenantUserProfile struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string    `gorm:"type:uuid;not null;uniqueIndex:idx_tenant_user_profiles_tenant_user" json:"tenant_id"`
	UserID    string    `gorm:"type:uuid;not null;uniqueIndex:idx_tenant_user_profiles_tenant_user" json:"user_id"`
	Nickname  string    `gorm:"type:varchar(64);not null;default:''" json:"nickname"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}
