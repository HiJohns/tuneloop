package bindmsg

// #2883 (S4 of #2863): the remaining 称呼 gap of the binding-error family.
//
// 28 rows are locked by the Accepted Plan Rev 2 §0:
//   - 23 global entries (semantically unique or cross-domain neutral fields)
//   - 5 endpoint-scoped overrides (同名异义: level_id / ids / code / identifier)
//
// Contract tests:
//   - TestFieldLabelCoverageForMigrationFamily  28 rows, no ASCII label, exact 称呼
//   - TestScopedOverridesWin                    scoped wins 5, global unchanged 4
//   - TestUnknownFieldStillFallsBack            unregistered field keeps the JSON name
//
// The label table (backend/bindmsg/bindmsg.go) is the single owner; these tests
// never pin ASCII raw names and never duplicate the table at the call sites.

import (
	"strings"
	"testing"
)

// migrationFamilyRow is one row of the #2883 Rev 2 §0 table. An empty scope
// means the wording comes from the global table (bindFieldLabels).
type migrationFamilyRow struct {
	field string // JSON name as it appears in the request body
	scope string // endpoint scope for 同名异义 fields; "" = global
	want  string // agreed 称呼 (Accepted Plan §0)
}

// migrationFamilyRows is the single fixture of the 28 rows. Both the coverage
// test and the R5 inventory (scripts/verify-2883.sh) consume it, so the count
// can never drift between the plan and the evidence.
var migrationFamilyRows = []migrationFamilyRow{
	// 23 global entries (#2883 §0)
	{field: "sub", want: "用户主体标识"},
	{field: "tenant_id", want: "租户"},
	{field: "org_id", want: "组织"},
	{field: "new_password", want: "新密码"},
	{field: "to", want: "收件邮箱"},
	{field: "experience", want: "工作经历"},
	{field: "direction", want: "方向"},
	{field: "worker_id", want: "维修师傅"},
	{field: "video_url", want: "视频地址"},
	{field: "desensitized_description", want: "脱敏描述"},
	{field: "forwarded_to", want: "转发对象"},
	{field: "key", want: "键名"},
	{field: "property_resolutions", want: "属性处理项"},
	{field: "sn", want: "乐器序列号"},
	{field: "responsible_party", want: "责任方"},
	{field: "controlled_site_id", want: "受控网点"},
	{field: "tracking_company", want: "物流公司"},
	{field: "order_ids", want: "订单列表"},
	{field: "groups", want: "分组"},
	{field: "source_label_ids", want: "来源标签"},
	{field: "target_label_id", want: "目标标签"},
	{field: "token", want: "令牌"},
	{field: "action", want: "操作"},

	// 5 endpoint-scoped overrides (#2883 §0; #2608 D6)
	{field: "level_id", scope: "instrument", want: "乐器级别"},
	{field: "ids", scope: "user_batch", want: "用户列表"},
	{field: "code", scope: "staff_invite", want: "邀请码"},
	{field: "identifier", scope: "staff_invite", want: "手机号或邮箱"},
	{field: "identifier", scope: "member_invite", want: "手机号或邮箱"},
}

// labelOf resolves one fixture row through the owner table.
func (r migrationFamilyRow) labelOf() string {
	if r.scope == "" {
		return FieldLabel(r.field)
	}
	return FieldLabelScoped(r.scope, r.field)
}

func TestFieldLabelCoverageForMigrationFamily(t *testing.T) {
	checked, asciiLeaks, unresolved := 0, 0, 0

	for _, row := range migrationFamilyRows {
		checked++
		got := row.labelOf()
		t.Logf("R1_ROW|%s|%s|%s", row.field, row.scope, got)

		if got == "" {
			unresolved++
			t.Errorf("%s (scope=%q): empty 称呼", row.field, row.scope)
			continue
		}
		if got != row.want {
			t.Errorf("%s (scope=%q): 称呼 = %q, want %q", row.field, row.scope, got, row.want)
		}
		if hasASCIILetter(got) {
			asciiLeaks++
			t.Errorf("%s (scope=%q): 称呼 leaks ASCII letters: %q", row.field, row.scope, got)
		}
		// A JSON name and its Go struct field name must resolve to one 称呼.
		if goName := snakeToCamel(row.field); goName != "" && row.scope == "" {
			if alt := FieldLabel(goName); alt != got {
				t.Errorf("%s: Go name %q resolves to %q, JSON name to %q", row.field, goName, alt, got)
			}
		}
	}

	t.Logf("LABELS_CHECKED=%d", checked)
	t.Logf("LABELS_ASCII=%d", asciiLeaks)
	t.Logf("UNRESOLVED=%d", unresolved)

	if checked != 28 {
		t.Fatalf("fixture must hold the 28 locked rows, got %d", checked)
	}
	if asciiLeaks != 0 || unresolved != 0 {
		t.Fatalf("labels ascii=%d unresolved=%d", asciiLeaks, unresolved)
	}
}

func TestScopedOverridesWin(t *testing.T) {
	scopedRows := 0
	for _, row := range migrationFamilyRows {
		if row.scope == "" {
			continue
		}
		scopedRows++
		if got := FieldLabelScoped(row.scope, row.field); got != row.want {
			t.Errorf("scope %q field %q: got %q, want %q", row.scope, row.field, got, row.want)
		}
	}

	// The four names that exist in both worlds must keep their global meaning
	// when no scope is passed (D1: never bend the global table to one endpoint).
	globalUnchanged := 0
	for _, c := range []struct{ field, want string }{
		{"code", "优惠码"},
		{"ids", "乐器列表"},
		{"level_id", "会员等级"},
		{"identifier", "登录账号"},
	} {
		if got := FieldLabel(c.field); got == c.want {
			globalUnchanged++
		} else {
			t.Errorf("global %q = %q, want %q", c.field, got, c.want)
		}
	}

	// An unknown scope falls back to the global wording (Message keeps #2603
	// semantics for every endpoint that does not opt in).
	unknownScope := 0
	if got := FieldLabelScoped("no_such_scope", "level_id"); got == "会员等级" {
		unknownScope = 1
	} else {
		t.Errorf("unknown scope must fall back to the global 称呼, got %q", got)
	}

	t.Logf("SCOPED_WINS=%d", scopedRows)
	t.Logf("GLOBAL_UNCHANGED=%d", globalUnchanged)
	t.Logf("UNKNOWN_SCOPE_FALLBACK=%d", unknownScope)

	if scopedRows != 5 || globalUnchanged != 4 || unknownScope != 1 {
		t.Fatalf("scoped=%d global=%d unknown=%d", scopedRows, globalUnchanged, unknownScope)
	}
}

func TestUnknownFieldStillFallsBack(t *testing.T) {
	const probe = "totally_unregistered_probe_field"
	if got := FieldLabel(probe); got != probe {
		t.Errorf("unregistered field must fall back to the JSON name, got %q", got)
	}
	if got := FieldLabelScoped("instrument", probe); got != probe {
		t.Errorf("unregistered field must fall back to the JSON name under a scope, got %q", got)
	}
	t.Logf("UNKNOWN_FALLBACK=1")
}

// snakeToCamel turns `new_password` into `NewPassword` so the coverage test can
// assert that both spellings resolve through the same table. Names with digits
// are skipped (the handler structs do not use them on these 28 fields).
func snakeToCamel(s string) string {
	for _, r := range s {
		if r >= '0' && r <= '9' {
			return ""
		}
	}
	var b strings.Builder
	upper := true
	for _, r := range s {
		if r == '_' {
			upper = true
			continue
		}
		if upper {
			b.WriteString(strings.ToUpper(string(r)))
			upper = false
			continue
		}
		b.WriteRune(r)
	}
	return b.String()
}
