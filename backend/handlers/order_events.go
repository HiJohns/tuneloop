package handlers

// orderEventLabel returns the user-facing Chinese label for an order timeline event.
// Single source of truth (#3515 D-4) — PC consumes the backend event_label field and
// must not duplicate the mapping.
func orderEventLabel(event string) string {
	switch event {
	case "created":
		return "下单"
	case "paid":
		return "已付款"
	case "pending_shipment":
		return "待发货"
	case "shipped":
		return "已发货"
	case "in_transit":
		return "运输中"
	case "delivered":
		return "已收货"
	case "in_lease":
		return "租赁中"
	case "returning":
		return "归还中"
	case "returned":
		return "已归还"
	case "completed":
		return "已完成"
	case "cancelled":
		return "已取消"
	case "expired":
		return "已超期"
	case "settlement_confirmed":
		return "结算确认"
	case "renewed":
		return "已续期"
	case "pickup_confirmed":
		return "已提货"
	case "damage_assessed":
		return "定损完成"
	case "return_inspected":
		return "验货完成"
	case "reserved":
		return "未支付"
	case "deposit_refunding":
		return "押金退款中"
	case "damage_appealing":
		return "定损申诉"
	case "pending_damage_response":
		return "待回应定损"
	case "transferred":
		return "已过户"
	case "amount_edited":
		return "修改金额"
	default:
		// Explicit order_logs may already store human-readable Chinese copy.
		return event
	}
}
