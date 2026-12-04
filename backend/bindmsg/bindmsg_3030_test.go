package bindmsg

// #3030 (follow-up of #2883): the 72 remaining fields whose *wrong-type* binding
// failure still surfaced their ASCII JSON name.
//
// These fields carry no `required` tag, so the only user-visible path is
// `*json.UnmarshalTypeError`: a client that sends `{"message":123}` used to read
// `参数不合法：message类型不正确`. #2603 D4 keeps the fallback policy for
// *unknown* fields on purpose (a new field must read as its API name, never as a
// Go identifier) — this Issue only registers the 72 fields already known to be
// reachable, so the known surface leaks nothing (D1/D3).
//
// Contract tests (R1 of the Evidence Contract):
//   - 72 rows resolve to the agreed 称呼 under both spellings (JSON snake name and
//     the camelCase Go spelling, the latter through camelToSnake)
//   - each row renders `参数不合法：<称呼>类型不正确` from a *real* error produced by
//     `json.Unmarshal` (no hand-built `UnmarshalTypeError`)
//   - the whole label table (global + scoped + enum scopes) stays free of ASCII
//   - an unregistered field still falls back to its JSON name (negative probe)

import (
	"encoding/json"
	"errors"
	"reflect"
	"testing"
)

// bind3030Row is one row of the Accepted Plan §2.1 table.
type bind3030Row struct {
	field string // JSON name as it appears in the request body
	want  string // agreed 称呼 (§2.1)
}

// bind3030Rows is the fixture of the 72 §2.1 rows; the count assertion below
// guards against an accidental silent drop.
var bind3030Rows = []bind3030Row{
	{field: "alias", want: "别名"},
	{field: "assessed_at", want: "评估时间"},
	{field: "batch_id", want: "批次"},
	{field: "category", want: "类别"},
	{field: "client_type", want: "客户端类型"},
	{field: "compensation_cents", want: "赔偿金额"},
	{field: "confirmed", want: "确认状态"},
	{field: "contact_name", want: "联系人"},
	{field: "context", want: "上下文"},
	{field: "courier_company", want: "快递公司"},
	{field: "damaged", want: "是否损坏"},
	{field: "date_from", want: "起始时间"},
	{field: "date_to", want: "结束时间"},
	{field: "delivery_address", want: "收货地址"},
	{field: "deposit_credit_path", want: "押金抵扣方式"},
	{field: "deposit_waived", want: "免押金标记"},
	{field: "discount_code", want: "优惠码"},
	{field: "duration", want: "工期"},
	{field: "gift_points_used", want: "乐币抵扣数量"},
	{field: "has_damage", want: "是否损坏"},
	{field: "images", want: "图片"},
	{field: "invoice_file", want: "发票文件"},
	{field: "keyword", want: "关键词"},
	{field: "kind", want: "类型"},
	{field: "level", want: "级别"},
	{field: "logistics_fee", want: "物流费"},
	{field: "logistics_fee_cents", want: "物流费"},
	{field: "material_fee", want: "材料费"},
	{field: "message", want: "错误信息"},
	{field: "note", want: "备注"},
	{field: "number", want: "单号"},
	{field: "payload", want: "订单内容"},
	{field: "payment_method", want: "支付方式"},
	{field: "photo", want: "照片"},
	{field: "photo_keys", want: "照片列表"},
	{field: "poster", want: "海报"},
	{field: "pricing", want: "价格配置"},
	{field: "priority", want: "优先级"},
	{field: "properties", want: "属性列表"},
	{field: "quote_logistics_cents", want: "报价物流费"},
	{field: "quote_material_cents", want: "报价材料费"},
	{field: "quote_repair_cents", want: "报价维修费"},
	{field: "recommendation_letter", want: "推荐信"},
	{field: "redirect_url", want: "跳转地址"},
	{field: "refund_method", want: "退款方式"},
	{field: "rent_days", want: "租赁天数"},
	{field: "repack_company", want: "重新包装物流公司"},
	{field: "repack_tracking_number", want: "重新包装物流单号"},
	{field: "reply", want: "回复内容"},
	{field: "resource_type", want: "资源类型"},
	{field: "return_company", want: "发回物流公司"},
	{field: "return_tracking_number", want: "发回物流单号"},
	{field: "returned_at", want: "归还时间"},
	{field: "route", want: "页面路径"},
	{field: "second_doc_type", want: "第二证件类型"},
	{field: "service_fee", want: "服务费"},
	{field: "signature", want: "签名"},
	{field: "specifications", want: "规格"},
	{field: "stack", want: "错误堆栈"},
	{field: "state", want: "状态参数"},
	{field: "total_price", want: "总价"},
	{field: "transit_logistics_fee", want: "中转物流费"},
	{field: "transit_order_number", want: "中转单号"},
	{field: "transit_service_fee", want: "中转服务费"},
	{field: "unpack_photos", want: "拆包照片"},
	{field: "user_agent", want: "客户端标识"},
	{field: "user_burden_cents", want: "用户承担金额"},
	{field: "user_instrument_id", want: "用户乐器"},
	{field: "user_ratio", want: "用户承担比例"},
	{field: "version", want: "版本号"},
	{field: "video", want: "视频"},
	{field: "wx_openid", want: "微信身份标识"},
}

// bind3030TypeErr asks encoding/json for the real error a wrong-typed body
// produces. The decode target MUST be a struct field — that is the shape gin's
// ShouldBindJSON uses on handler structs — because only a struct field (or a
// nested field stack) reliably carries the offending JSON name through
// `UnmarshalTypeError.Field`. A map target is NOT usable as the fixture basis:
// whether it fills `Field` depends on the Go toolchain (empty on <=1.25, filled
// on >=1.27), so a map-shaped fixture would pass or fail with the compiler
// version rather than with the behaviour under test (#3042). Returns the error
// plus the `Field` it reported so the caller can assert the fixture itself
// produced what the test claims (FIELD_MATCH).
func bind3030TypeErr(field string) (error, string) {
	structType := reflect.StructOf([]reflect.StructField{{
		Name: "Probe",
		Type: reflect.TypeOf(""),
		Tag:  reflect.StructTag(`json:"` + field + `"`),
	}})
	target := reflect.New(structType).Interface()
	err := json.Unmarshal([]byte(`{"`+field+`":123}`), target)

	var typeErr *json.UnmarshalTypeError
	if errors.As(err, &typeErr) {
		return err, typeErr.Field
	}
	return err, ""
}

// TestFieldLabel3030 is the R1 row of the Evidence Contract.
func TestFieldLabel3030(t *testing.T) {
	checked, typeMsgs, dualSpelling, fieldMatch, failures, asciiLeaks := 0, 0, 0, 0, 0, 0

	for _, row := range bind3030Rows {
		checked++

		// (1) JSON snake spelling resolves to the agreed 称呼.
		got := FieldLabel(row.field)
		t.Logf("ROW_3030 %s=%s", row.field, got)
		if got != row.want {
			t.Errorf("%s: FieldLabel(%q) = %q, want %q", row.field, row.field, got, row.want)
			failures++
		}
		if hasASCIILetter(got) {
			asciiLeaks++
		}

		// (2) the camelCase Go spelling resolves to the same 称呼 — the handler
		// structs hand validator/decoder that spelling, so camelToSnake is part of
		// the contract (§0 #7: assessedAt/hasDamage are camelCase JSON names).
		if camel := snakeToCamel(row.field); camel != "" {
			twin := FieldLabel(camel)
			if twin != row.want {
				t.Errorf("%s: FieldLabel(%q) = %q, want %q", row.field, camel, twin, row.want)
				failures++
			} else {
				dualSpelling++
			}
			if hasASCIILetter(twin) {
				asciiLeaks++
			}
		}

		// (3) the wrong-type face renders `<称呼>类型不正确` from a real error.
		typeErr, gotField := bind3030TypeErr(row.field)
		if typeErr == nil {
			t.Errorf("%s: encoding/json returned no UnmarshalTypeError", row.field)
			failures++
			continue
		}
		// The fixture must carry the offending JSON name through
		// UnmarshalTypeError.Field; otherwise the render assertion below would
		// pass for the wrong reason (fallback wording, no field named) — #3042.
		if gotField == row.field {
			fieldMatch++
		} else {
			t.Errorf("%s: fixture reported UnmarshalTypeError.Field = %q, want %q",
				row.field, gotField, row.field)
			failures++
		}
		if want, gotMsg := messagePrefix+row.want+"类型不正确", Message(typeErr); gotMsg != want {
			t.Errorf("%s: type message = %q, want %q", row.field, gotMsg, want)
			failures++
		} else {
			typeMsgs++
		}
	}

	// (4) whole-table ASCII scan: no 称呼 anywhere may contain a Latin letter.
	for key, label := range bindFieldLabels {
		if hasASCIILetter(label) {
			t.Errorf("global label %q = %q contains ASCII letters", key, label)
			asciiLeaks++
		}
	}
	for scope, labels := range bindFieldLabelsScoped {
		for key, label := range labels {
			if hasASCIILetter(label) {
				t.Errorf("scoped label %s.%q = %q contains ASCII letters", scope, key, label)
				asciiLeaks++
			}
		}
	}
	for scope, labels := range scopeLabels {
		for key, label := range labels {
			if hasASCIILetter(label) {
				t.Errorf("enum-scope label %d.%q = %q contains ASCII letters", scope, key, label)
				asciiLeaks++
			}
		}
	}

	// (5) negative probe: an unregistered field must still fall back (D3).
	const probe = "unknown_field_xyz"
	unknownFallback := 0
	if FieldLabel(probe) == probe {
		unknownFallback = 1
	} else {
		t.Errorf("unregistered field %q must still fall back to the JSON name", probe)
		failures++
	}

	// (6) policy probe: a type error whose `Field` is empty must render
	// FallbackMessage instead of naming a field we cannot identify (D3). The
	// error is constructed directly so this assertion depends only on `render`,
	// not on whether a given toolchain fills `Field` for map targets (#3042 B3).
	fieldless := &json.UnmarshalTypeError{Value: "string", Type: reflect.TypeOf(0), Field: ""}
	mapShapedFallback := 0
	if Message(fieldless) == FallbackMessage {
		mapShapedFallback = 1
	} else {
		t.Errorf("empty-Field type error must render FallbackMessage, got %q", Message(fieldless))
		failures++
	}

	t.Logf("LABELS_3030=%d", checked)
	t.Logf("LABEL_ASCII_LEAK=%d", asciiLeaks)
	t.Logf("TYPE_MSGS=%d", typeMsgs)
	t.Logf("FIELD_MATCH=%d", fieldMatch)
	t.Logf("DUAL_SPELLING_OK=%d", dualSpelling)
	t.Logf("UNKNOWN_FALLBACK=%d", unknownFallback)
	t.Logf("MAP_SHAPED_FALLBACK=%d", mapShapedFallback)

	if checked != 72 {
		t.Fatalf("LABELS_3030=%d, want 72 (fixture drift)", checked)
	}
	if typeMsgs != 72 || dualSpelling != 72 || fieldMatch != 72 {
		t.Fatalf("TYPE_MSGS=%d FIELD_MATCH=%d DUAL_SPELLING_OK=%d, want 72/72/72",
			typeMsgs, fieldMatch, dualSpelling)
	}
	if asciiLeaks != 0 || unknownFallback != 1 || mapShapedFallback != 1 || failures != 0 {
		t.Fatalf("LABEL_ASCII_LEAK=%d UNKNOWN_FALLBACK=%d MAP_SHAPED_FALLBACK=%d FAILURES=%d",
			asciiLeaks, unknownFallback, mapShapedFallback, failures)
	}
}
