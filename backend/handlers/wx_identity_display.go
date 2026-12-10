package handlers

// #3243：登录身份选择的展示口径（label 组成 / 排序）唯一实现。
//
// 口径来源：Issue #3243 + docs/spec/ui/ui.md §2.24 + docs/spec/api/api.md
// `GET /api/auth/wx-accounts`。本文件只做纯计算，接线点见 auth.go 的
// enrichWxContexts2455 / WxAccounts。
//
// D1 label 组成：基名 = IAM 组织名（org_name）→ site_name → merchant_name →
// org_id 前 8 位；同一次响应内基名冲突时按 `商户名 · 基名` → `商户名 · 网点名`
// → ` · #<org_id 前 6 位>` 逐级升级，保证 label 互不相同（#2455 可辨识性）。
// D2 排序：员工 0 → 维修师 1 → 顾客 2，组内按 label 字节序升序，幂等。
//
// PC「选择组织页」由 IAM 渲染（beaconiam#534），本文件只覆盖 tuneloop 的
// `/auth/wx-accounts` 响应；两端 label 同源的关键是 PC 主文本也取 IAM 组织名。

import (
	"sort"
	"strings"
)

// wxIdentityEntry 是组合 label / 排序时的内存形态（与 JSON 无关）。
type wxIdentityEntry struct {
	Type            string
	OrgID           string
	OrgName         string
	MerchantName    string
	SiteName        string
	Role            string
	FunctionalRoles []string
	Label           string
}

// wxIdentityLabelBase 返回 D1 的基名：org_name → site_name → merchant_name →
// org_id 前 8 位；全部缺失时返回空串（由调用方兜底，不返回伪造值）。
func wxIdentityLabelBase(orgName, siteName, merchantName, orgID string) string {
	switch {
	case orgName != "":
		return orgName
	case siteName != "":
		return siteName
	case merchantName != "":
		return merchantName
	default:
		return wxIdentityShortOrgID(orgID, 8)
	}
}

// wxIdentityShortOrgID 取 org_id 前 n 位（不足 n 位时原样返回）。
func wxIdentityShortOrgID(orgID string, n int) string {
	if orgID == "" || n <= 0 {
		return ""
	}
	if len(orgID) <= n {
		return orgID
	}
	return orgID[:n]
}

// wxIdentityCandidate 返回第 level 级消歧候选（0 = 基名）。
// 该级不可用（缺少必要字段）时返回空串，由调用方保持当前候选并尝试下一级。
func wxIdentityCandidate(e wxIdentityEntry, level int) string {
	base := wxIdentityLabelBase(e.OrgName, e.SiteName, e.MerchantName, e.OrgID)
	switch level {
	case 0:
		return base
	case 1:
		if e.MerchantName != "" && base != "" {
			return e.MerchantName + " · " + base
		}
	case 2:
		if e.MerchantName != "" && e.SiteName != "" {
			return e.MerchantName + " · " + e.SiteName
		}
	case 3:
		if short := wxIdentityShortOrgID(e.OrgID, 6); short != "" && base != "" {
			return base + " · #" + short
		}
	}
	return ""
}

// disambiguateWxIdentityLabels 为每个 entry 写入 Label，并保证同一次响应内
// 非顾客 label 互不相同。冲突组整体升级（与输入顺序无关），因此同一集合的
// 不同顺序会得到同一组 label；重复调用结果不变（幂等）。
//
// 顾客 / 无 org_id 的上下文保持 IAM 给的 label，缺失时固定「顾客」。
func disambiguateWxIdentityLabels(entries []wxIdentityEntry) {
	labels := make([]string, len(entries))
	staff := make([]int, 0, len(entries))
	for i, e := range entries {
		if e.Type == "customer" || e.OrgID == "" {
			if e.Label != "" {
				labels[i] = e.Label
			} else {
				labels[i] = "顾客"
			}
			continue
		}
		staff = append(staff, i)
		labels[i] = wxIdentityCandidate(e, 0)
	}

	for round := 0; round < 3; round++ {
		groups := make(map[string][]int, len(staff))
		for _, i := range staff {
			groups[labels[i]] = append(groups[labels[i]], i)
		}
		duplicate := false
		for _, idxs := range groups {
			if len(idxs) < 2 {
				continue
			}
			duplicate = true
			for _, i := range idxs {
				if next := wxIdentityCandidate(entries[i], round+1); next != "" && next != labels[i] {
					labels[i] = next
				}
			}
		}
		if !duplicate {
			break
		}
	}

	for i := range entries {
		if labels[i] == "" {
			labels[i] = wxIdentityCandidate(entries[i], 0)
		}
		entries[i].Label = labels[i]
	}
}

// wxIdentityJWTRoleCodes 归一 IAM JWT 关系角色码（与前端
// `utils/identity.js normalizeIdentityRoleCode` 同口径，#2849）。
var wxIdentityJWTRoleCodes = map[string]string{
	"ADMIN":             "site_admin",
	"OWNER":             "merchant_admin",
	"STAFF":             "site_member",
	"WORKER":            "site_member",
	"repair_technician": "repair_technician",
}

// wxIdentityRoleCodes 返回归一后的角色集合（role ∪ functional_roles）。
func wxIdentityRoleCodes(role string, functionalRoles []string) map[string]bool {
	codes := make(map[string]bool, len(functionalRoles)+1)
	add := func(code string) {
		code = strings.TrimSpace(code)
		if code == "" {
			return
		}
		if normalized, ok := wxIdentityJWTRoleCodes[code]; ok {
			code = normalized
		}
		codes[code] = true
	}
	for _, code := range functionalRoles {
		add(code)
	}
	add(role)
	return codes
}

// wxIdentityRank 返回 D2 分组：员工 0 → 维修师 1 → 顾客 2。
// 未知员工上下文归 0（不得因缺字段落到顾客之后）。
func wxIdentityRank(ctxType, role string, functionalRoles []string) int {
	if ctxType == "customer" {
		return 2
	}
	codes := wxIdentityRoleCodes(role, functionalRoles)
	for _, staffCode := range []string{"site_admin", "site_member", "merchant_admin", "merchant_staff"} {
		if codes[staffCode] {
			return 0
		}
	}
	if codes["repair_technician"] {
		return 1
	}
	return 0
}

// sortWxIdentityContexts 按 D2 排序：rank 升序，组内 label 字节序升序。
// 使用 SliceStable + 全序比较，保证同一输入两次排序结果一致（幂等）。
func sortWxIdentityContexts(entries []wxIdentityEntry) {
	sort.SliceStable(entries, func(i, j int) bool {
		ri := wxIdentityRank(entries[i].Type, entries[i].Role, entries[i].FunctionalRoles)
		rj := wxIdentityRank(entries[j].Type, entries[j].Role, entries[j].FunctionalRoles)
		if ri != rj {
			return ri < rj
		}
		return strings.Compare(entries[i].Label, entries[j].Label) < 0
	})
}
