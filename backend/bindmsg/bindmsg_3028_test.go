package bindmsg

// #3028: the 11 `binding:"required"` fields that still fell back to their ASCII
// JSON name.
//
// The Accepted Plan Rev 2 §2.1 pins one 称呼 per field. Those fields are
// required-tagged *and* their binding failure already exits through
// `bindmsg.Message*(err)` (#2881), yet `bindFieldLabels` had no entry, so
// `fieldLabel` fell through to the JSON snake name and the user saw
// `参数不合法：leg不能为空` / `参数不合法：category_id不能为空`.
//
// Contract tests (R1 of the Evidence Contract):
//   - 11 rows resolve to the agreed 称呼 under both spellings (JSON name and Go
//     field name, the latter through camelToSnake)
//   - the required face renders `<称呼>不能为空` and the type-error face renders
//     `<称呼>类型不正确`, both driven by real errors (validator / encoding/json),
//     never by hand-built structs
//   - the whole label table (global + scoped + enum scopes) stays free of ASCII
//   - an unregistered field still falls back to its JSON name (negative probe)
//
// The label table (backend/bindmsg/bindmsg.go) stays the single owner; this file
// only pins the §2.1 expectation and never duplicates the wording at call sites.

import (
	"encoding/json"
	"reflect"
	"testing"

	"github.com/go-playground/validator/v10"
)

// bind3028Row is one row of the Accepted Plan Rev 2 §2.1 table.
type bind3028Row struct {
	field  string // JSON name as it appears in the request body
	goName string // Go struct field name (both spellings must resolve)
	want   string // agreed 称呼 (§2.1)
}

// bind3028Rows is the fixture of the 11 §2.1 rows. The count assertion below
// guards against an accidental silent drop (a dropped row would otherwise make
// the artifact look greener, not redder).
var bind3028Rows = []bind3028Row{
	{field: "category_id", goName: "CategoryID", want: "分类"},
	{field: "technician_id", goName: "TechnicianID", want: "维修师傅"},
	{field: "encrypted_data", goName: "EncryptedData", want: "手机号密文"},
	{field: "iv", goName: "IV", want: "加密向量"},
	{field: "leg", goName: "Leg", want: "物流段数"},
	{field: "new_quote_cents", goName: "NewQuoteCents", want: "新报价金额"},
	{field: "incurred_cents", goName: "IncurredCents", want: "已发生金额"},
	{field: "rating", goName: "Rating", want: "评分"},
	{field: "days", goName: "Days", want: "租赁天数"},
	{field: "refresh_token", goName: "RefreshToken", want: "刷新令牌"},
	{field: "merge_ticket", goName: "MergeTicket", want: "合并凭证"},
}

// bind3028RequiredErr builds a one-field struct at runtime carrying the same
// `validate:"required"` tag a handler struct carries, then asks the real
// validator for the empty-value failure. reflect.StructOf keeps the fixture
// table-driven without 11 hand-written struct literals, and — more importantly —
// the error under test is produced by validator, not synthesised.
func bind3028RequiredErr(v *validator.Validate, goField, jsonField string) error {
	structType := reflect.StructOf([]reflect.StructField{{
		Name: goField,
		Type: reflect.TypeOf(""),
		Tag:  reflect.StructTag(`json:"` + jsonField + `" validate:"required"`),
	}})
	return v.Struct(reflect.New(structType).Interface())
}

// bind3028TypeErr decodes a JSON number into a string field so that
// encoding/json itself produces the *json.UnmarshalTypeError the handlers see
// on a wrong-typed body field.
func bind3028TypeErr(jsonField string) error {
	structType := reflect.StructOf([]reflect.StructField{{
		Name: "Probe",
		Type: reflect.TypeOf(""),
		Tag:  reflect.StructTag(`json:"` + jsonField + `"`),
	}})
	target := reflect.New(structType).Interface()
	return json.Unmarshal([]byte(`{"`+jsonField+`":123}`), target)
}

// TestFieldLabel3028 is the R1 row of the Evidence Contract: 11 rows × two
// spellings × two render faces, plus the whole-table ASCII scan and the
// unregistered-field negative probe.
func TestFieldLabel3028(t *testing.T) {
	validate := validator.New()

	checked, requiredMsgs, typeMsgs, failures, asciiLeaks := 0, 0, 0, 0, 0

	for _, row := range bind3028Rows {
		checked++

		// (1) both spellings resolve to the agreed 称呼. JSON name first, then
		// the Go field name — the handler struct hands validator the Go name,
		// so the camelToSnake fallback inside fieldLabel is part of the contract.
		//
		// ROW_3028 logs the *resolved* label, not the fixture: dropping a table
		// row must make the artifact read `ROW_3028 leg=leg` (fallback) instead
		// of `ROW_3028 leg=物流段数`, otherwise the negative case would be
		// invisible in the evidence.
		jsonLabel := FieldLabel(row.field)
		goLabel := FieldLabel(row.goName)
		t.Logf("ROW_3028 %s=%s", row.field, jsonLabel)
		if jsonLabel != row.want {
			t.Errorf("%s: FieldLabel(%q) = %q, want %q", row.field, row.field, jsonLabel, row.want)
			failures++
		}
		if goLabel != row.want {
			t.Errorf("%s: FieldLabel(%q) = %q, want %q", row.field, row.goName, goLabel, row.want)
			failures++
		}
		for _, resolved := range []string{jsonLabel, goLabel} {
			if hasASCIILetter(resolved) {
				asciiLeaks++
			}
		}

		// (2) the 11 names are global-only (D2): no endpoint scope may bend them.
		for _, scope := range []string{"instrument", "user_batch", "staff_invite", "member_invite"} {
			if got := FieldLabelScoped(scope, row.field); got != row.want {
				t.Errorf("%s: FieldLabelScoped(%q, %q) = %q, want %q",
					row.field, scope, row.field, got, row.want)
				failures++
			}
		}

		// (3) required face: `<称呼>不能为空`.
		reqErr := bind3028RequiredErr(validate, row.goName, row.field)
		if reqErr == nil {
			t.Errorf("%s: validator returned no required error for the Go field %q", row.field, row.goName)
			failures++
		} else if got, want := Message(reqErr), messagePrefix+row.want+"不能为空"; got != want {
			t.Errorf("%s: required message = %q, want %q", row.field, got, want)
			failures++
		} else {
			requiredMsgs++
		}

		// (4) type-error face: `<称呼>类型不正确`.
		typeErr := bind3028TypeErr(row.field)
		if typeErr == nil {
			t.Errorf("%s: encoding/json returned no UnmarshalTypeError", row.field)
			failures++
		} else if got, want := Message(typeErr), messagePrefix+row.want+"类型不正确"; got != want {
			t.Errorf("%s: type message = %q, want %q", row.field, got, want)
			failures++
		} else {
			typeMsgs++
		}
	}

	// (5) whole-table ASCII scan: no 称呼 anywhere (global table, endpoint-scoped
	// overrides, enum scopes) may contain a Latin letter — that is exactly the
	// user-visible defect this Issue closes.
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

	// (6) negative probe: an unregistered field must still fall back to the JSON
	// name, otherwise "registered" would stop meaning anything.
	const probe = "totally_unregistered_probe_field"
	unknownFallback := 0
	if FieldLabel(probe) == probe && FieldLabelScoped("instrument", probe) == probe {
		unknownFallback = 1
	} else {
		t.Errorf("unregistered field %q must still fall back to the JSON name", probe)
		failures++
	}

	t.Logf("LABELS_3028=%d", checked)
	t.Logf("LABEL_ASCII_LEAK=%d", asciiLeaks)
	t.Logf("LABELS_TOTAL=%d", len(bindFieldLabels))
	t.Logf("REQUIRED_MSGS=%d", requiredMsgs)
	t.Logf("TYPE_MSGS=%d", typeMsgs)
	t.Logf("UNKNOWN_FALLBACK=%d", unknownFallback)

	if checked != 11 {
		t.Fatalf("LABELS_3028=%d, want 11 (fixture drift)", checked)
	}
	if requiredMsgs != 11 || typeMsgs != 11 {
		t.Fatalf("REQUIRED_MSGS=%d TYPE_MSGS=%d, want 11/11", requiredMsgs, typeMsgs)
	}
	if asciiLeaks != 0 || unknownFallback != 1 || failures != 0 {
		t.Fatalf("LABEL_ASCII_LEAK=%d UNKNOWN_FALLBACK=%d FAILURES=%d",
			asciiLeaks, unknownFallback, failures)
	}
}
