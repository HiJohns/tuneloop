package handlers

// #3291：定损争议（申诉）读取与结算挂起判定。
//
// 语义权威：docs/cases/settlement-refund-spec-v2.md v2.3 §8 / P6（争议金额挂起、
// 只扣未争议部分）。申诉行形状来自 backend/handlers/appeal.go 实测：
//   Category="damage", ObjectType="damage_report", Status="pending"，
//   DamageReportID / ObjectID 指向 damage_reports.id；
//   damage_reports.lease_id 存的是订单 ID。
//
// fail-closed（Decision Lock D-4）：查询失败绝不当作「无争议」放行，而是按全额
// 挂起并在执行侧返回显式错误（禁止静默吞错）。

import (
	"errors"
	"fmt"

	"gorm.io/gorm"

	"tuneloop-backend/services"
)

// ErrSettlementDisputePending 表示该订单存在待裁决的定损申诉，本期不得执行
// 资金动作（不建 settlements、不退款、不写 order_refund_records）。
var ErrSettlementDisputePending = errors.New("settlement: damage dispute pending")

// orderDispute 是该订单的争议快照。
type orderDispute struct {
	AppealID      string
	Status        string // ""（无争议） | pending | lookup_error
	DisputedCents int64
	LookupErr     error
}

// Pending 表示争议尚未裁决（含查询失败 fail-closed）。
func (d orderDispute) Pending() bool { return d.Status != "" }

// appealStatusResolved / appealStatusClosed 是 appeals.status 的终态。除此之外的
// 任何取值都视为「尚未裁决」——包括 pending/appealing/reviewing/forwarded/open
// 以及未来新增的未知状态（fail-closed）。
//
// #3291 R1 审计 B1：旧实现用白名单 `IN ('pending','appealing')`，而
// ReviewAppeal/ForwardAppeal（repair_admin.go）把申诉推进到 reviewing/forwarded、
// CreateAppeal 写 open，三条路由都不校验 category/object_type，定损申诉因此可以
// 离开白名单 -> 争议被当成「无争议」-> 申诉期全额预扣静默复发。
var appealUnresolvedExclusion = []string{"resolved", "closed"}

// loadOrderDispute 读取该订单**待裁决**的定损申诉；无争议返回零值且不报错。
//
// 只认 category='damage'（维修申诉 object_type=repair_request 不参与租赁结算）。
// 多条待裁决申诉时金额求和后由调用方按定损全额 cap。
func loadOrderDispute(db *gorm.DB, orderID string) (orderDispute, error) {
	if db == nil || orderID == "" {
		return orderDispute{}, nil
	}

	type row struct {
		ID           string
		DamageAmount *int64
	}
	var rows []row
	// damage_report_id 优先，兼容历史上只写 object_id 的申诉行。
	//
	// B2（R2 审计）：`appeals.status` 可空（migration 未加 NOT NULL），SQL 三值
	// 逻辑下 `status NOT IN (...)` 对 NULL 结果为 NULL（非 TRUE）→ 该行被过滤，
	// 未裁决申诉被当成「无争议」。显式 `status IS NULL OR status NOT IN ?`
	// 让 NULL 行同样命中，与注释承诺的 fail-closed 一致。
	err := db.Raw(`
		SELECT a.id AS id, dr.damage_amount AS damage_amount
		FROM appeals a
		JOIN damage_reports dr
		  ON dr.lease_id = ?
		 AND (a.damage_report_id = dr.id
		      OR (a.damage_report_id IS NULL AND a.object_id = dr.id))
		WHERE a.category = 'damage'
		  AND (a.status IS NULL OR a.status NOT IN ?)
		ORDER BY a.submitted_at ASC`, orderID, appealUnresolvedExclusion).Scan(&rows).Error
	if err != nil {
		return orderDispute{}, fmt.Errorf("load order dispute for %s: %w", orderID, err)
	}
	if len(rows) == 0 {
		return orderDispute{}, nil
	}

	var disputed int64
	for _, r := range rows {
		if r.DamageAmount != nil && *r.DamageAmount > 0 {
			disputed += *r.DamageAmount
		}
	}
	return orderDispute{
		AppealID: rows[0].ID,
		// 行存在即「未裁决」：SQL 已排除终态（resolved/closed），任何命中行
		// （含 status 为空串或未来新增状态）都必须挂起。旧实现把空串归一化为
		// 「无争议」（fail-open），这里不再按 status 取值二次判定。
		Status:        services.DisputeStatusPending,
		DisputedCents: disputed,
	}, nil
}

// settlementHoldReason 把挂起状态映射为对外可读原因（无挂起时为空串）。
func settlementHoldReason(hold bool, disputeStatus string) string {
	if !hold {
		return ""
	}
	switch disputeStatus {
	case services.DisputeStatusLookupError:
		return "dispute_lookup_error"
	default:
		return "dispute_pending"
	}
}

// holdForDispute 在资金动作前检查争议：
//   - 有待裁决争议 → 返回包裹 ErrSettlementDisputePending 的错误；
//   - 查询失败 → 返回原始错误（fail-closed，禁止当作「无争议」继续）。
func holdForDispute(db *gorm.DB, orderID string) error {
	dispute, err := loadOrderDispute(db, orderID)
	if err != nil {
		return fmt.Errorf("dispute lookup failed for order %s: %w", orderID, err)
	}
	if dispute.Pending() {
		return fmt.Errorf("%w: order=%s appeal=%s disputed_cents=%d",
			ErrSettlementDisputePending, orderID, dispute.AppealID, dispute.DisputedCents)
	}
	return nil
}
