package services

import (
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"tuneloop-backend/models"

	"gorm.io/gorm"
)

// PendingObligation is the single structured shape returned by the
// platform-wide pending-obligation gate (#3710). Only two kinds are real
// obligations: pending payment_shortfall records and overdue unreturned
// orders (expired, plus the in_lease + end_date < today scheduler-delay
// fallback).
type PendingObligation struct {
	Type    string `json:"type"` // payment_shortfall | overdue_order
	OrderID string `json:"order_id"`
	OrderNo string `json:"order_no,omitempty"`
	Amount  int64  `json:"amount"` // cents; 0 for overdue_order
	Status  string `json:"status"` // pending | expired
	EndDate string `json:"end_date,omitempty"`
}

type pendingShortfallRow struct {
	ID          string
	TenantID    string
	UserID      string
	OrderID     *string
	Amount      models.Cents
	CreatedAt   time.Time
	OrderStatus string
	OrderNo     string
}

func asInt64(v interface{}) (int64, bool) {
	switch n := v.(type) {
	case int:
		return int64(n), true
	case int32:
		return int64(n), true
	case int64:
		return n, true
	case float64:
		return int64(n), true
	case models.Cents:
		return int64(n), true
	default:
		return 0, false
	}
}

// isStaleShortfallRow implements the #1838 residue predicate: a pending
// payment_shortfall obligation row is historical residue when a later settled
// shortfall/damage record exists for the same order, when the latest
// settlement snapshot says net_cash >= 0 (no current cash shortfall), or when
// the order is cancelled/transferred. A timeout-closed prepay attempt carries
// out_trade_no and is NOT settlement evidence; only paid records (including a
// waived payment) or a later closed obligation row (no out_trade_no) count.
// Legacy pending rows without a settlement snapshot are treated as real
// unless such settled evidence exists.
func isStaleShortfallRow(db *gorm.DB, row pendingShortfallRow) (bool, error) {
	if row.OrderID == nil || *row.OrderID == "" {
		return true, nil
	}
	if row.OrderStatus == models.OrderStatusCancelled || row.OrderStatus == models.OrderStatusTransferred {
		return true, nil
	}
	var later int64
	if err := db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND id <> ? AND order_type IN ? AND created_at >= ? AND (status = ? OR (status = ? AND (out_trade_no IS NULL OR out_trade_no = '')))",
			*row.OrderID, row.ID, []string{"payment_shortfall", "damage"}, row.CreatedAt, "paid", "closed").
		Count(&later).Error; err != nil {
		return false, fmt.Errorf("check later settled shortfall records: %w", err)
	}
	if later > 0 {
		return true, nil
	}
	var st models.Settlement
	err := db.Where("order_id = ?", *row.OrderID).Order("created_at DESC").First(&st).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return false, nil
	}
	if err != nil {
		return false, fmt.Errorf("load settlement for shortfall residue check: %w", err)
	}
	if st.Breakdown == "" || st.Breakdown == "{}" || st.Breakdown == "null" {
		return false, nil
	}
	var bd map[string]interface{}
	if err := json.Unmarshal([]byte(st.Breakdown), &bd); err != nil {
		return false, nil
	}
	if ca, ok := bd["cash_account"].(map[string]interface{}); ok {
		if v, ok := asInt64(ca["net_cash_cents"]); ok && v >= 0 {
			return true, nil
		}
		return false, nil
	}
	if v, ok := asInt64(bd["net_cash_cents"]); ok && v >= 0 {
		return true, nil
	}
	if v, ok := asInt64(bd["net_cash"]); ok && v >= 0 {
		return true, nil
	}
	return false, nil
}

func queryPendingShortfallRows(db *gorm.DB, localUserID string) ([]pendingShortfallRow, error) {
	var rows []pendingShortfallRow
	err := db.Table("order_payment_records AS r").
		Select("r.id, r.tenant_id, r.user_id, r.order_id, r.amount, r.created_at, o.status AS order_status, o.order_no AS order_no").
		Joins("JOIN orders o ON o.id = r.order_id").
		Where("o.user_id = ? AND r.order_type = ? AND r.status = ? AND r.type = ?",
			localUserID, "payment_shortfall", "pending", "payment").
		Order("o.created_at ASC, r.created_at ASC").
		Scan(&rows).Error
	if err != nil {
		return nil, fmt.Errorf("query pending payment_shortfall rows: %w", err)
	}
	return rows, nil
}

// ReapStaleShortfallRecords closes pending payment_shortfall rows that are
// historical residue (#1838) for one user. Idempotent: only rows still
// status='pending' are updated, and only rows failing the real-outstanding
// predicate are touched.
func ReapStaleShortfallRecords(db *gorm.DB, localUserID string) (int64, error) {
	if db == nil || localUserID == "" {
		return 0, nil
	}
	rows, err := queryPendingShortfallRows(db, localUserID)
	if err != nil {
		return 0, err
	}
	var closed int64
	for _, row := range rows {
		stale, err := isStaleShortfallRow(db, row)
		if err != nil {
			return closed, err
		}
		if !stale {
			continue
		}
		res := db.Model(&models.OrderPaymentRecord{}).
			Where("id = ? AND status = ?", row.ID, "pending").
			Update("status", "closed")
		if res.Error != nil {
			return closed, fmt.Errorf("reap stale shortfall row %s: %w", row.ID, res.Error)
		}
		closed += res.RowsAffected
	}
	return closed, nil
}

// HasPendingShortfallForOrder reports whether the order has a real pending
// payment_shortfall obligation (using the same residue predicate).
func HasPendingShortfallForOrder(db *gorm.DB, orderID string) (bool, error) {
	if db == nil || orderID == "" {
		return false, nil
	}
	var rows []pendingShortfallRow
	err := db.Table("order_payment_records AS r").
		Select("r.id, r.tenant_id, r.user_id, r.order_id, r.amount, r.created_at, o.status AS order_status, o.order_no AS order_no").
		Joins("JOIN orders o ON o.id = r.order_id").
		Where("o.id = ? AND r.order_type = ? AND r.status = ? AND r.type = ?",
			orderID, "payment_shortfall", "pending", "payment").
		Scan(&rows).Error
	if err != nil {
		return false, fmt.Errorf("query order pending shortfall: %w", err)
	}
	for _, row := range rows {
		stale, err := isStaleShortfallRow(db, row)
		if err != nil {
			return false, err
		}
		if !stale {
			return true, nil
		}
	}
	return false, nil
}

func parseObligationDate(s string) (time.Time, bool) {
	if s == "" {
		return time.Time{}, false
	}
	for _, layout := range []string{"2006-01-02", time.RFC3339, "2006-01-02T15:04:05"} {
		if t, err := time.Parse(layout, s); err == nil {
			return t, true
		}
	}
	return time.Time{}, false
}

// ListPendingObligations returns the unified platform-wide obligations for a
// local user id. All queries are fail-closed: any DB error is returned to the
// caller (which must reject the action with 500 rather than proceeding).
func ListPendingObligations(db *gorm.DB, localUserID string, now time.Time) ([]PendingObligation, error) {
	if db == nil {
		return nil, fmt.Errorf("obligation query: nil db")
	}
	if localUserID == "" {
		return []PendingObligation{}, nil
	}
	if _, err := ReapStaleShortfallRecords(db, localUserID); err != nil {
		return nil, err
	}
	rows, err := queryPendingShortfallRows(db, localUserID)
	if err != nil {
		return nil, err
	}
	items := make([]PendingObligation, 0, len(rows))
	seenShortfall := map[string]bool{}
	for _, row := range rows {
		if row.OrderID == nil || *row.OrderID == "" {
			continue
		}
		stale, err := isStaleShortfallRow(db, row)
		if err != nil {
			return nil, err
		}
		if stale || seenShortfall[*row.OrderID] {
			continue
		}
		seenShortfall[*row.OrderID] = true
		items = append(items, PendingObligation{
			Type:    "payment_shortfall",
			OrderID: *row.OrderID,
			OrderNo: row.OrderNo,
			Amount:  int64(row.Amount),
			Status:  "pending",
		})
	}

	var orders []models.Order
	if err := db.Where("user_id = ? AND status IN ?", localUserID,
		[]string{models.OrderStatusExpired, models.OrderStatusInLease}).
		Order("created_at ASC").Find(&orders).Error; err != nil {
		return nil, fmt.Errorf("query overdue orders: %w", err)
	}
	today := BusinessDateStart(now)
	for _, o := range orders {
		overdue := o.Status == models.OrderStatusExpired
		endDate := ""
		if o.EndDate != nil {
			endDate = *o.EndDate
		}
		if !overdue && o.Status == models.OrderStatusInLease {
			if dt, ok := parseObligationDate(endDate); ok {
				overdue = dt.Before(today)
			}
		}
		if !overdue {
			continue
		}
		items = append(items, PendingObligation{
			Type:    "overdue_order",
			OrderID: o.ID,
			OrderNo: o.OrderNo,
			Amount:  0,
			Status:  "expired",
			EndDate: endDate,
		})
	}
	return items, nil
}
