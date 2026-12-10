package services

// #3291：结算争议金额隔离的单一公式出口。
//
// docs/cases/settlement-refund-spec-v2.md v2.3 §8 / P6 要求「争议金额挂起，只扣
// 未争议部分」。此前该减法在 SettlementCalculator 内联实现，生产 handler 侧完全
// 没有等价逻辑（`computeSettlement` 直接取定损全额），形成两套口径长期分叉。
//
// 本文件提供唯一实现：calculator 与生产 handler 都必须经它计算
// `undisputed = total − disputed`，不得各自内联减法。

import "fmt"

// 争议状态（对外可见，随 breakdown 一起返回）。
const (
	// DisputeStatusPending 申诉已提交、待裁决。
	DisputeStatusPending = "pending"
	// DisputeStatusLookupError 争议查询失败 → fail-closed，按全额挂起。
	DisputeStatusLookupError = "lookup_error"
)

// SplitDisputedDeductions 返回本期实际扣款（分）= totalCents − disputedCents。
//
// 约束：0 <= disputedCents <= totalCents。负数或越界返回
// ErrSettlementInvalidInput（不 clamp、不静默降级为「无争议」）——调用方必须先
// 明确处理越界语义，而不是把争议金额悄悄抹平。
func SplitDisputedDeductions(totalCents, disputedCents int64) (int64, error) {
	if totalCents < 0 {
		return 0, fmt.Errorf("%w: total deductions must be >= 0 (got %d)", ErrSettlementInvalidInput, totalCents)
	}
	if disputedCents < 0 {
		return 0, fmt.Errorf("%w: disputed amount must be >= 0 (got %d)", ErrSettlementInvalidInput, disputedCents)
	}
	if disputedCents > totalCents {
		return 0, fmt.Errorf("%w: disputed amount %d exceeds total deductions %d", ErrSettlementInvalidInput, disputedCents, totalCents)
	}
	return totalCents - disputedCents, nil
}
