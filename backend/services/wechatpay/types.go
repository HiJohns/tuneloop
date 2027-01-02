package wechatpay

import "context"

type JSAPIParams struct {
	OutTradeNo  string
	OpenID      string
	TotalAmount int64 // cents
	Description string
	NotifyURL   string
}

type NativeParams struct {
	OutTradeNo  string
	TotalAmount int64
	Description string
	NotifyURL   string
}

type H5Params struct {
	OutTradeNo  string
	TotalAmount int64
	Description string
	NotifyURL   string
}

type JSAPIResult struct {
	PrepayID  string `json:"prepay_id"`
	Sign      string `json:"sign"`
	TimeStamp string `json:"time_stamp"`
	NonceStr  string `json:"nonce_str"`
	Package   string `json:"package"`
	SignType  string `json:"sign_type"`
}

type NativeResult struct {
	CodeURL string `json:"code_url"`
}

type H5Result struct {
	H5URL string `json:"h5_url"`
}

type QueryResult struct {
	TradeState    string `json:"trade_state"`    // SUCCESS / REFUND / NOTPAY / CLOSED / REVOKED
	TransactionID string `json:"transaction_id"` // 微信支付单号
	OutTradeNo    string `json:"out_trade_no"`
	Amount        int64  `json:"amount"` // cents
	PaidAt        string `json:"paid_at"`
}

type CallbackResult struct {
	OutTradeNo    string `json:"out_trade_no"`
	TransactionID string `json:"transaction_id"`
	Amount        int64  `json:"amount"`
	Success       bool   `json:"success"`
	EventType     string `json:"event_type"`    // TRANSACTION.SUCCESS / REFUND.SUCCESS
	OutRefundNo   string `json:"out_refund_no"` // 退款单号（仅退款回调有值）
	RefundID      string `json:"refund_id"`     // 微信退款单号（仅退款回调有值）
	OpenID        string `json:"openid"`        // payer.openid（仅 TRANSACTION.SUCCESS 有值，#1731）
	// #3880 合单支付回调：combine_out_trade_no + sub_orders[] + combine_payer_info.openid
	CombineOutTradeNo string             `json:"combine_out_trade_no,omitempty"`
	SubOrders         []CallbackSubOrder `json:"sub_orders,omitempty"`
}

type RefundParams struct {
	OutTradeNo   string
	OutRefundNo  string
	TotalAmount  int64 // cents, total amount of original order
	RefundAmount int64 // cents, amount to refund
	Reason       string
	NotifyURL    string
}

type RefundResult struct {
	RefundID string `json:"refund_id"`
	Status   string `json:"status"` // PROCESSING / SUCCESS / CLOSED / ABNORMAL
}

type Client interface {
	CreateJSAPIOrder(ctx context.Context, params JSAPIParams) (*JSAPIResult, error)
	CreateNativeOrder(ctx context.Context, params NativeParams) (*NativeResult, error)
	CreateH5Order(ctx context.Context, params H5Params) (*H5Result, error)
	QueryOrder(ctx context.Context, outTradeNo string) (*QueryResult, error)
	CloseOrder(ctx context.Context, outTradeNo string) error
	Refund(ctx context.Context, params RefundParams) (*RefundResult, error)
	QueryRefund(ctx context.Context, outRefundNo string) (*RefundResult, error)
	VerifyPaymentCallback(ctx context.Context, body []byte, signature, serial, timestamp, nonce string) (*CallbackResult, error)
}

// ---- 微信支付分（免押租借，#2327 S1）----

type PayScoreRiskFund struct {
	Name        string `json:"name"`
	Amount      int64  `json:"amount"` // 分
	Description string `json:"description,omitempty"`
}

type PayScoreTimeRange struct {
	StartTime string `json:"start_time"`
	EndTime   string `json:"end_time"`
}

type PayScoreCreateParams struct {
	ServiceID  string            `json:"service_id"`
	OutOrderNo string            `json:"out_order_no"`
	AppID      string            `json:"appid"`
	RiskFund   PayScoreRiskFund  `json:"risk_fund"`
	TimeRange  PayScoreTimeRange `json:"time_range"`
	NotifyURL  string            `json:"notify_url"`
	OpenID     string            `json:"openid,omitempty"`
}

type PayScoreModifyParams struct {
	ServiceID  string             `json:"service_id"`
	OutOrderNo string             `json:"out_order_no"`
	RiskFund   *PayScoreRiskFund  `json:"risk_fund,omitempty"`
	TimeRange  *PayScoreTimeRange `json:"time_range,omitempty"`
}

type PayScoreSyncParams struct {
	ServiceID  string `json:"service_id"`
	OutOrderNo string `json:"out_order_no"`
	Type       string `json:"type"`
	Detail     string `json:"detail,omitempty"`
}

// PayScoreOrder 服务订单（微信返回的字段子集，按需扩展）。
type PayScoreOrder struct {
	AppID      string            `json:"appid,omitempty"`
	MchID      string            `json:"mchid,omitempty"`
	ServiceID  string            `json:"service_id"`
	OutOrderNo string            `json:"out_order_no"`
	OrderID    string            `json:"order_id,omitempty"`
	State      string            `json:"state,omitempty"` // CREATED/DOING/DONE/MORDIFY/CANCELED/EXPIRED
	RiskFund   *PayScoreRiskFund `json:"risk_fund,omitempty"`
	OpenID     string            `json:"openid,omitempty"`
	// Package 是创建服务订单后微信返回的拉起凭证（前端 openBusinessView 使用）。
	// mock provider 不返回真实 package（响应里带 mock=true 区分）。
	Package string `json:"package,omitempty"`
}

// PayScoreCallbackEnvelope 是回调外层信封（resource 加密）。
type PayScoreCallbackEnvelope struct {
	ID        string `json:"id"`
	EventType string `json:"event_type"`
	Resource  struct {
		Algorithm      string `json:"algorithm"`
		Ciphertext     string `json:"ciphertext"`
		AssociatedData string `json:"associated_data"`
		Nonce          string `json:"nonce"`
	} `json:"resource"`
}

// PayScoreCallback 是解密后的业务事件。
type PayScoreCallback struct {
	EventType      string `json:"event_type,omitempty"`
	ServiceID      string `json:"service_id,omitempty"`
	OutOrderNo     string `json:"out_order_no,omitempty"`
	OrderID        string `json:"order_id,omitempty"`
	State          string `json:"state,omitempty"`
	RiskFundAmount int64  `json:"risk_fund_amount,omitempty"`
	OpenID         string `json:"openid,omitempty"`
}

// ---- 微信支付 APIv3 合单支付（普通商户，#3880）----
//
// 一次拉起 2–10 笔子单、只输一次密码：小程序走合单 JSAPI，H5 浏览器走合单 Native。
// 普通商户同一 mchid 可作为全部子单 mchid；需商户号开通合单支付权限（部署侧前置）。

// CombineSubOrder 是合单下单请求中的一笔子单（金额单位：分）。
type CombineSubOrder struct {
	MchID       string
	Attach      string
	OutTradeNo  string
	Description string
	TotalAmount int64
}

// CombineJSAPIParams 是合单 JSAPI 下单参数。
type CombineJSAPIParams struct {
	CombineOutTradeNo string
	OpenID            string
	SubOrders         []CombineSubOrder
	NotifyURL         string
	PayerClientIP     string
}

// CombineNativeParams 是合单 Native 下单参数。
type CombineNativeParams struct {
	CombineOutTradeNo string
	SubOrders         []CombineSubOrder
	NotifyURL         string
	PayerClientIP     string
}

// CombineSubOrderResult 是合单查询返回的子单状态。
type CombineSubOrderResult struct {
	OutTradeNo    string `json:"out_trade_no"`
	TransactionID string `json:"transaction_id"`
	TradeState    string `json:"trade_state"`
	Amount        int64  `json:"amount"`
}

// CombineQueryResult 是合单查询结果。
type CombineQueryResult struct {
	CombineOutTradeNo string                  `json:"combine_out_trade_no"`
	TradeState        string                  `json:"trade_state,omitempty"`
	SubOrders         []CombineSubOrderResult `json:"sub_orders"`
}

// CombineCloseSubOrder 是合单关单请求中的子单标识。
type CombineCloseSubOrder struct {
	MchID      string
	OutTradeNo string
}

// CombineCloseParams 是合单关单参数（只能整单关闭，需带全部子单）。
type CombineCloseParams struct {
	CombineOutTradeNo string
	SubOrders         []CombineCloseSubOrder
}

// CallbackSubOrder 是合单支付成功回调中的子单结果。
type CallbackSubOrder struct {
	OutTradeNo    string `json:"out_trade_no"`
	TransactionID string `json:"transaction_id"`
	Amount        int64  `json:"amount"`
}

// CombineClient 是合单支付能力（与单笔 Client 分离，避免既有单笔测试 stub 大面积变更）。
type CombineClient interface {
	CreateCombineJSAPIOrder(ctx context.Context, params CombineJSAPIParams) (*JSAPIResult, error)
	CreateCombineNativeOrder(ctx context.Context, params CombineNativeParams) (*NativeResult, error)
	QueryCombineOrder(ctx context.Context, combineOutTradeNo string) (*CombineQueryResult, error)
	CloseCombineOrder(ctx context.Context, params CombineCloseParams) error
}
