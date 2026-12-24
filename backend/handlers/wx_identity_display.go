package handlers

// #3243 Phase 3：登录点选择的展示口径（label / 排序 / 角色徽标 / 合并）唯一实现。
//
// 口径来源：Issue #3243（Owner 2026-12-12「登录时选择的是登录点，不是身份」）+
// docs/spec/ui/ui.md §2.24 + docs/spec/api/api.md `GET /api/auth/wx-accounts`。
// 本文件只做纯计算，接线点见 auth.go 的 WxAccounts。
//
// D1 登录点模型：一个登录点 = 一个组织上下文（IAM org_id）或「顾客」。同一账户内
//     org_id 相同的多条上下文合并为一条（BuildLoginContexts 逐关系生成，关系表
//     无唯一约束），徽标取并集；**禁止**按角色拆出多个选项。
// D2 label：基名 = IAM 覆盖 label → org_name → site_name → merchant_name →
//     #<org_id:8>；同一次响应内基名冲突时整体升级为 `商户名 · 基名` →
//     `商户名 · 网点名` → `基名 · #<org_id:6>` → `基名 · #<user_id:4>`，仍重名
//     时按 (user_id, account) 追加 ` · #<序数>`（保证严格唯一）。
// D3 排序：rank（组织 0 / 顾客 1）→ label 码点序 → user_id，三级全序，幂等。
// D4 徽标：role ∪ functional_roles 归一后按固定展示序输出；site_admin 隐含
//     site_member；组织登录点无已知 code → 员工；顾客 → 顾客。
//
// PC「选择组织页」由 IAM 渲染（跨仓跟进单 beaconiam#534），本文件只覆盖 tuneloop
// 的 `/auth/wx-accounts` 响应；两端同文的前提是 PC 主文本也取 IAM 组织名。

import (
	"log"
	"sort"
	"strconv"
	"strings"
)

// 排序档位（D3）。
const (
	wxIdentityRankOrg      = 0
	wxIdentityRankCustomer = 1
)

// 徽标展示序（D4）：固定顺序，与角色来源无关。
var wxIdentityBadgeOrder = []struct {
	Code  string
	Label string
}{
	{"site_admin", "网点管理员"},
	{"site_member", "员工"},
	{"repair_technician", "维修师傅"},
	{"merchant_admin", "商户管理员"},
	{"merchant_staff", "商户员工"},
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

// wxIdentityEntry 是组合 label / 徽标 / 排序时的内存形态（与 JSON 无关）。
//
// Account 标识它属于响应 `accounts[]` 的第几个账户（合并与分账户排序都按它分组）；
// UserID 是 D3 的第三级排序键（跨账户同名顾客的稳定序）。
type wxIdentityEntry struct {
	Account         int
	UserID          string
	Type            string
	OrgID           string
	OrgName         string
	MerchantName    string
	SiteName        string
	Role            string
	FunctionalRoles []string
	// IAMLabel 是 IAM 给的展示串（`ct.label`）：非空且与 org_name 不同时优先采用
	// （如 primary 组织的「平台总部」覆盖）。顾客上下文同样以它为准。
	IAMLabel string
	// Legacy 账户（IAM 响应无 contexts）只有一个登录点，label 基名按 D2 的 legacy
	// 序列回退，**不得**落成「顾客」（前两轮驳回项 2）。
	Legacy      bool
	AccountName string
	AccountNick string
	// Label 是最终展示文本（消歧后写入）；RoleCodes 是徽标输入的归一角色集合。
	Label     string
	RoleCodes []string
	// RoleBadges 是最终徽标（D4），由 RoleCodes 派生。
	RoleBadges []string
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

// wxIdentityLabelBase 返回 D2 的基名：
// IAM 覆盖 label（非空且 ≠ org_name）→ org_name → site_name → merchant_name →
// `#<org_id 前 8 位>`；全部缺失时返回空串（由调用方兜底，不返回伪造值）。
func wxIdentityLabelBase(iamLabel, orgName, siteName, merchantName, orgID string) string {
	if iamLabel != "" && iamLabel != orgName {
		return iamLabel
	}
	switch {
	case orgName != "":
		return orgName
	case siteName != "":
		return siteName
	case merchantName != "":
		return merchantName
	default:
		// 规格口径：#<org_id 前 8 位>（含 `#`）。org_id 为空时返回空串，由调用方兜底。
		if short := wxIdentityShortOrgID(orgID, 8); short != "" {
			return "#" + short
		}
		return ""
	}
}

// wxIdentityLegacyLabel 返回 legacy 账户（无 contexts）的基名：
// site_name → merchant_name → name → nickname → 「员工登录点」。
// 该序列**永不**产出「顾客」——顾客判定只允许看 type（D2）。
func wxIdentityLegacyLabel(siteName, merchantName, name, nickname string) string {
	switch {
	case siteName != "":
		return siteName
	case merchantName != "":
		return merchantName
	case name != "":
		return name
	case nickname != "":
		return nickname
	default:
		return "员工登录点"
	}
}

// wxIdentityEntryBase 返回某登录点在消歧前的基名（D2）。
func wxIdentityEntryBase(e wxIdentityEntry) string {
	if e.Type == "customer" {
		if e.IAMLabel != "" {
			return e.IAMLabel
		}
		return "顾客"
	}
	if e.Legacy {
		return wxIdentityLegacyLabel(e.SiteName, e.MerchantName, e.AccountName, e.AccountNick)
	}
	return wxIdentityLabelBase(e.IAMLabel, e.OrgName, e.SiteName, e.MerchantName, e.OrgID)
}

// wxIdentityCandidate 返回第 level 级消歧候选。level 0 = 基名；该级不可用
// （缺少必要字段或与上一级同值）时返回空串，调用方保持当前候选。
func wxIdentityCandidate(e wxIdentityEntry, base string, level int) string {
	switch level {
	case 0:
		return base
	case 1:
		if e.MerchantName != "" && base != "" {
			return e.MerchantName + " · " + base
		}
	case 2:
		if e.MerchantName != "" && e.SiteName != "" && e.SiteName != base {
			return e.MerchantName + " · " + e.SiteName
		}
	case 3:
		if short := wxIdentityShortOrgID(e.OrgID, 6); short != "" && base != "" {
			return base + " · #" + short
		}
	case 4:
		// 跨账户同一 org_id（不同用户的同一组织）：靠 user_id 前 4 位区分。
		if short := wxIdentityShortOrgID(e.UserID, 4); short != "" && base != "" {
			return base + " · #" + short
		}
	}
	return ""
}

// disambiguateWxIdentityLabels 为每个 entry 写入 Label，并保证同一次响应内
// 非顾客 label 互不相同（D2）。冲突组**整体**升级（与输入顺序无关），因此同一
// 集合的不同顺序得到同一组 label；重复调用结果不变（幂等）。
//
// 顾客登录点不参与消歧：它的展示文本固定为 IAM label（缺失则「顾客」）。
func disambiguateWxIdentityLabels(entries []wxIdentityEntry) {
	labels := make([]string, len(entries))
	bases := make([]string, len(entries))
	staff := make([]int, 0, len(entries))
	for i, e := range entries {
		bases[i] = wxIdentityEntryBase(e)
		if e.Type == "customer" {
			labels[i] = bases[i]
			continue
		}
		staff = append(staff, i)
		labels[i] = bases[i]
	}

	for level := 1; level <= 4; level++ {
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
			// 该级候选先整组算出：只有真的能「把冲突组拆开」（候选出现 ≥2 个不同
			// 取值）才整体升级；否则保持上一级结果，避免把无法区分的级别串进 label
			// （例：两个 user_id 前 4 位相同 → 第 4 级不产生区分，交给第 5 级兜底）。
			proposed := make(map[int]string, len(idxs))
			distinct := make(map[string]bool, len(idxs))
			for _, i := range idxs {
				next := wxIdentityCandidate(entries[i], bases[i], level)
				if next == "" {
					next = labels[i]
				}
				proposed[i] = next
				distinct[next] = true
			}
			if len(distinct) < 2 {
				continue
			}
			for i, next := range proposed {
				if next != labels[i] {
					labels[i] = next
				}
			}
		}
		if !duplicate {
			break
		}
	}

	for i := range entries {
		entries[i].Label = labels[i]
	}
}

// ensureUniqueWxIdentityLabels 是 D2 的第 5 级兜底（Rev 3）：第 1–4 级消歧后仍
// 重名的组（例如两个用户的 user_id 前 4 位恰好相同），按 `(user_id, account)`
// 升序保持第一条原样，从第 2 条起追加 ` · #<序数>`（序数从 2 起，跳过已被占用的
// 取值），并打一条兜底日志。
//
// 不变量：同一响应内非顾客 label **严格互不相同**；结果与输入顺序无关且幂等
// （第二次调用时已无重名，直接返回）。
func ensureUniqueWxIdentityLabels(entries []wxIdentityEntry) {
	groups := make(map[string][]int, len(entries))
	used := make(map[string]bool, len(entries))
	for i, e := range entries {
		if e.Type == "customer" {
			continue
		}
		groups[e.Label] = append(groups[e.Label], i)
		used[e.Label] = true
	}
	for base, idxs := range groups {
		if len(idxs) < 2 {
			continue
		}
		sort.SliceStable(idxs, func(a, b int) bool {
			ea, eb := entries[idxs[a]], entries[idxs[b]]
			if c := strings.Compare(ea.UserID, eb.UserID); c != 0 {
				return c < 0
			}
			return ea.Account < eb.Account
		})
		for k := 1; k < len(idxs); k++ {
			ordinal := k + 1
			label := base + " · #" + strconv.Itoa(ordinal)
			for used[label] {
				ordinal++
				label = base + " · #" + strconv.Itoa(ordinal)
			}
			used[label] = true
			entries[idxs[k]].Label = label
			log.Printf("[wxAuth] #3243 label ordinal fallback key=%s ordinal=%d", base, ordinal)
		}
	}
}

// normalizeWxIdentityRoleCodes 返回归一后的角色集合（role ∪ functional_roles），
// 顺序 = functional_roles 先、role 后，去重（徽标展示序由 wxIdentityRoleBadges
// 固定，不经由本顺序）。
//
// #3678 Rev2：商户级 ADMIN 兼任 merchant_admin 时（ADMIN + functional_roles 含
// merchant_admin 且不含 site_admin）归一到 merchant_admin，不追加 site_admin，
// 避免登录点误显「网点管理员」；其它 ADMIN 保持 ADMIN→site_admin（#3243）。
func normalizeWxIdentityRoleCodes(role string, functionalRoles []string) []string {
	out := make([]string, 0, len(functionalRoles)+1)
	seen := make(map[string]bool, len(functionalRoles)+1)
	add := func(code string) {
		code = strings.TrimSpace(code)
		if code == "" {
			return
		}
		if normalized, ok := wxIdentityJWTRoleCodes[code]; ok {
			code = normalized
		}
		if seen[code] {
			return
		}
		seen[code] = true
		out = append(out, code)
	}
	hasFunc := func(want string) bool {
		for _, raw := range functionalRoles {
			if strings.EqualFold(strings.TrimSpace(raw), want) {
				return true
			}
		}
		return false
	}
	for _, code := range functionalRoles {
		add(code)
	}
	roleCode := strings.TrimSpace(role)
	if normalized, ok := wxIdentityJWTRoleCodes[roleCode]; ok {
		roleCode = normalized
	}
	if strings.EqualFold(strings.TrimSpace(role), "ADMIN") && hasFunc("merchant_admin") && !hasFunc("site_admin") {
		roleCode = "merchant_admin"
	}
	add(roleCode)
	return out
}

// wxIdentityRoleBadges 把归一角色集合渲染成 D4 徽标：
// 固定展示序（网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工）；
// `site_admin` 隐含 `site_member`（出现 site_admin 时丢弃 site_member）；
// 未知 code 丢弃；组织登录点无已知 code → 「员工」；顾客 → 「顾客」。
func wxIdentityRoleBadges(codes []string, isCustomer bool) []string {
	if isCustomer {
		return []string{"顾客"}
	}
	set := make(map[string]bool, len(codes))
	for _, code := range codes {
		set[code] = true
	}
	if set["site_admin"] {
		delete(set, "site_member")
	}
	out := make([]string, 0, len(wxIdentityBadgeOrder))
	for _, badge := range wxIdentityBadgeOrder {
		if set[badge.Code] {
			out = append(out, badge.Label)
		}
	}
	if len(out) == 0 {
		return []string{"员工"}
	}
	return out
}

// wxIdentityRank 返回 D3 档位：组织登录点 0 / 顾客 1。
func wxIdentityRank(ctxType string) int {
	if ctxType == "customer" {
		return wxIdentityRankCustomer
	}
	return wxIdentityRankOrg
}

// compareWxIdentityPoints 是 D3 的唯一全序谓词：
// rank 升序 → label 码点序升序 → user_id 升序。
// 三级全序（不依赖输入顺序）保证排序幂等，且跨账户可复现。
func compareWxIdentityPoints(a, b wxIdentityEntry) int {
	if ra, rb := wxIdentityRank(a.Type), wxIdentityRank(b.Type); ra != rb {
		if ra < rb {
			return -1
		}
		return 1
	}
	if c := strings.Compare(a.Label, b.Label); c != 0 {
		return c
	}
	return strings.Compare(a.UserID, b.UserID)
}

// sortWxIdentityContexts 按 D3 排序一个登录点集合（原地）。
// 使用 SliceStable + 全序比较，保证同一输入两次排序结果一致（幂等）。
func sortWxIdentityContexts(entries []wxIdentityEntry) {
	sort.SliceStable(entries, func(i, j int) bool { return compareWxIdentityPoints(entries[i], entries[j]) < 0 })
}

// mergeSameOrgWxIdentityPoints 实现 D1：同一账户内 `org_id` 相同的非顾客上下文
// 合并为一条登录点，角色集合取并集（徽标因此包含全部角色）。
// 其余字段取首个可解析值（同组织的关系共享 org_name / 商户 / 网点）。
//
// 合并可观测：命中时打一条日志（不静默），便于排障「为什么只有一条」。
func mergeSameOrgWxIdentityPoints(entries []wxIdentityEntry) []wxIdentityEntry {
	type mergeKey struct {
		Account int
		OrgID   string
	}
	out := make([]wxIdentityEntry, 0, len(entries))
	index := make(map[mergeKey]int, len(entries))
	counts := make(map[mergeKey]int, len(entries))
	for _, e := range entries {
		if e.Type == "customer" || e.OrgID == "" {
			out = append(out, e)
			continue
		}
		key := mergeKey{Account: e.Account, OrgID: e.OrgID}
		pos, ok := index[key]
		if !ok {
			index[key] = len(out)
			counts[key] = 1
			out = append(out, e)
			continue
		}
		merged := &out[pos]
		counts[key]++
		merged.RoleCodes = unionWxIdentityCodes(merged.RoleCodes, e.RoleCodes)
		if merged.OrgName == "" {
			merged.OrgName = e.OrgName
		}
		if merged.MerchantName == "" {
			merged.MerchantName = e.MerchantName
		}
		if merged.SiteName == "" {
			merged.SiteName = e.SiteName
		}
		if merged.Role == "" {
			merged.Role = e.Role
		}
		if merged.Label == "" {
			merged.Label = e.Label
		}
		if len(merged.FunctionalRoles) == 0 && len(e.FunctionalRoles) > 0 {
			merged.FunctionalRoles = e.FunctionalRoles
		}
	}
	for key, n := range counts {
		if n < 2 {
			continue
		}
		log.Printf("[wxAuth] #3243 merged same-org contexts org_id=%s count=%d", key.OrgID, n)
	}
	return out
}

// unionWxIdentityCodes 合并两组归一角色码（去重，保持首次出现顺序）。
func unionWxIdentityCodes(a, b []string) []string {
	seen := make(map[string]bool, len(a)+len(b))
	out := make([]string, 0, len(a)+len(b))
	for _, code := range append(append([]string{}, a...), b...) {
		if code == "" || seen[code] {
			continue
		}
		seen[code] = true
		out = append(out, code)
	}
	return out
}

// finalizeWxIdentityResponse 对整次响应执行 D1–D4：
// 同账户同 org_id 合并 → 响应级消歧 → 徽标派生 → 每账户排序。
//
// 顺序说明：**必须先合并再消歧**。消歧的对象是「登录点」而不是原始关系——同一
// 登录点的两条关系若参与消歧，会被误判为「同名冲突」而加上商户前缀（用户看到
// 一条本该是「新街口店」的登录点变成「卡丹萨 · 新街口店」）。
//
// 消歧作用域必须是「响应」而不是「账户」：移动端登录点页把所有账户的 contexts
// 平铺成同一个列表，按账户各算一次会让页面出现两条相同 label（#2455 回归）。
// 合并作用域则是「账户」：跨账户的同名组织是两个不同用户的登录点，不得合并。
func finalizeWxIdentityResponse(entries []wxIdentityEntry) []wxIdentityEntry {
	merged := mergeSameOrgWxIdentityPoints(entries)
	disambiguateWxIdentityLabels(merged)
	// D2 第 5 级兜底：4 级消歧后仍重名的组按 (user_id, account) 追加序数，
	// 保证「同一响应内非顾客 label 严格互不相同」有实现保证（不依赖 fixture 巧合）。
	ensureUniqueWxIdentityLabels(merged)

	for i := range merged {
		merged[i].RoleBadges = wxIdentityRoleBadges(merged[i].RoleCodes, merged[i].Type == "customer")
	}

	// 每账户排序：账户出现序沿用输入序（api.md：accounts[] 元素顺序 = IAM 返回序）。
	accountOrder := make([]int, 0, len(merged))
	groups := make(map[int][]wxIdentityEntry, len(merged))
	for _, e := range merged {
		if _, ok := groups[e.Account]; !ok {
			accountOrder = append(accountOrder, e.Account)
		}
		groups[e.Account] = append(groups[e.Account], e)
	}
	out := make([]wxIdentityEntry, 0, len(merged))
	for _, acc := range accountOrder {
		group := groups[acc]
		sortWxIdentityContexts(group)
		out = append(out, group...)
	}
	return out
}
