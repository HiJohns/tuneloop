package services

import "errors"

// WxAuthError maps an IAM wx-auth error to (HTTP status, business code, message).
// #2425：invalid/expired exchange_token 必须是 401/40110（可刷新），不得落 500。
func WxAuthError(err error) (status int, code int, msg string) {
	var iamErr *IAMAPIError
	if errors.As(err, &iamErr) {
		switch iamErr.ErrorCode {
		case "invalid or expired exchange_token":
			return 401, 40110, "登录凭证已过期，请重新进入"
		case "account not active":
			return 403, 40300, "账户已停用，请联系管理员"
		case "wx_user_not_found":
			return 404, 40400, "该微信号尚未注册，请先注册"
		case "invalid wechat code":
			return 400, 40002, "微信登录凭证失效，请重试"
		}
	}
	return 500, 50000, "微信登录失败，请稍后重试"
}

// LoginContextError maps IAM login-context / password-login-select errors to
// (HTTP status, business code, user message) for #3565. Upstream details are
// never echoed to the client.
func LoginContextError(err error) (status int, code int, msg string) {
	var iamErr *IAMAPIError
	if errors.As(err, &iamErr) {
		switch iamErr.ErrorCode {
		case "invalid or expired exchange_token":
			return 401, 40110, "登录凭证已过期，请重新登录"
		case "not a member of this organization", "not a customer",
			"customer context is not available for this application", "unauthorized":
			return 403, 40303, "无权选择该登录点"
		case "invalid context", "context is required", "exchange_token is required",
			"org_id is required", "client_id is required for customer context", "invalid request":
			return 400, 40002, "登录点选择请求无效"
		}
	}
	return 502, 50001, "登录服务暂不可用，请稍后重试"
}
