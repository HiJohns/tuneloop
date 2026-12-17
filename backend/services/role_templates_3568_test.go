package services

import (
	"fmt"
	"testing"
)

func boolToken3568(v bool) int {
	if v {
		return 1
	}
	return 0
}

func templateHas3568(role, code string) bool {
	tpl, ok := AllRoleTemplates[role]
	if !ok {
		return false
	}
	for _, c := range tpl.CusPermCodes {
		if c == code {
			return true
		}
	}
	return false
}

// TestRoleTemplates3568 pins the #3568 role-template boundary:
// site_member / merchant_staff must not carry instrument:delete; managers keep
// delete+price; employees keep profile/maintain capabilities.
func TestRoleTemplates3568(t *testing.T) {
	siteMemberHasDelete := templateHas3568("site_member", "instrument:delete")
	merchantStaffHasDelete := templateHas3568("merchant_staff", "instrument:delete")
	siteMemberKeepsCreate := templateHas3568("site_member", "instrument:create")
	siteMemberKeepsRead := templateHas3568("site_member", "instrument:read")
	siteMemberKeepsUpdate := templateHas3568("site_member", "instrument:update")
	siteMemberKeepsMaintain := templateHas3568("site_member", "instrument:maintain")
	siteMemberNoPrice := !templateHas3568("site_member", "instrument:price")
	siteAdminHasDelete := templateHas3568("site_admin", "instrument:delete")
	merchantAdminHasDelete := templateHas3568("merchant_admin", "instrument:delete")
	siteMemberKeepsAmountEdit := templateHas3568("site_member", "order:amount_edit")
	siteAdminKeepsAmountEdit := templateHas3568("site_admin", "order:amount_edit")

	fmt.Printf("SITE_MEMBER_HAS_DELETE=%d\n", boolToken3568(siteMemberHasDelete))
	fmt.Printf("MERCHANT_STAFF_HAS_DELETE=%d\n", boolToken3568(merchantStaffHasDelete))
	fmt.Printf("SITE_MEMBER_KEEPS_CREATE=%d\n", boolToken3568(siteMemberKeepsCreate))
	fmt.Printf("SITE_MEMBER_KEEPS_READ=%d\n", boolToken3568(siteMemberKeepsRead))
	fmt.Printf("SITE_MEMBER_KEEPS_UPDATE=%d\n", boolToken3568(siteMemberKeepsUpdate))
	fmt.Printf("SITE_MEMBER_KEEPS_MAINTAIN=%d\n", boolToken3568(siteMemberKeepsMaintain))
	fmt.Printf("SITE_MEMBER_NO_PRICE=%d\n", boolToken3568(siteMemberNoPrice))
	fmt.Printf("SITE_ADMIN_HAS_DELETE=%d\n", boolToken3568(siteAdminHasDelete))
	fmt.Printf("MERCHANT_ADMIN_HAS_DELETE=%d\n", boolToken3568(merchantAdminHasDelete))

	if siteMemberHasDelete || merchantStaffHasDelete {
		t.Fatalf("site_member/merchant_staff must not include instrument:delete")
	}
	if !siteMemberKeepsCreate || !siteMemberKeepsRead || !siteMemberKeepsUpdate || !siteMemberKeepsMaintain {
		t.Fatalf("site_member must keep create/read/update/maintain")
	}
	if !siteMemberNoPrice {
		t.Fatalf("site_member must not include instrument:price")
	}
	if !siteAdminHasDelete || !merchantAdminHasDelete {
		t.Fatalf("site_admin/merchant_admin must keep instrument:delete")
	}
	if !siteMemberKeepsAmountEdit || !siteAdminKeepsAmountEdit {
		t.Fatalf("site_member/site_admin must keep order:amount_edit from develop")
	}
	if got := len(AllRoleTemplates["site_member"].CusPermCodes); got != 14 {
		t.Fatalf("site_member code count = %d, want 14", got)
	}
	if got := len(AllRoleTemplates["merchant_staff"].CusPermCodes); got != 14 {
		t.Fatalf("merchant_staff code count = %d, want 14", got)
	}
	if templateHas3568("repair_technician", "instrument:delete") {
		t.Fatalf("repair_technician template must remain unchanged (no delete)")
	}
}
