package services

import "strings"

// #3260（父单 #3256）：sites.type 枚举契约与归一。
//
// 目标枚举 = {direct, franchise, transit}；direct 为默认。partner（合作店）
// 不在枚举内。本单只开放直营店建店：franchise 建店依赖 IAM 组织独立性模型
// （HiJohns/beaconiam#509），在就绪前一律拒绝。
//
// 常量与纯函数放在 services 里，handlers 与 services 共用同一口径
// （services 不能 import handlers）。三个函数都不碰 DB / IAM，便于表驱动测试。

const (
	SiteTypeDirect    = "direct"
	SiteTypeFranchise = "franchise"
	SiteTypeTransit   = "transit"
)

const (
	MsgSiteTypeDirectWithOwner = "直营店不允许指定负责人"
	MsgSiteTypeFranchiseClosed = "加盟店建店暂未开放（待 IAM 组织独立性模型就绪）"
	MsgSiteTypeUnsupported     = "不支持的网点类型"
	MsgSiteTypeImmutable       = "该网点类型不支持变更"
)

// legacySiteTypeDirect 是迁移前的中文直营店取值，批量导入仍可能收到它。
const legacySiteTypeDirect = "直营店"

// NormalizeSiteTypeCreate 归一建店请求的 type。
//
//	缺省/空白      → direct（默认值）
//	direct        → direct
//	franchise     → 拒绝（MsgSiteTypeFranchiseClosed）
//	其余（transit/partner/直营店/加盟店/任意值）→ 拒绝（MsgSiteTypeUnsupported）
//
// 取值严格小写：`Direct` 视为不支持，不做大小写宽松（Decision Lock D-2）。
func NormalizeSiteTypeCreate(raw string) (typ string, rejectMsg string) {
	switch strings.TrimSpace(raw) {
	case "":
		return SiteTypeDirect, ""
	case SiteTypeDirect:
		return SiteTypeDirect, ""
	case SiteTypeFranchise:
		return "", MsgSiteTypeFranchiseClosed
	default:
		return "", MsgSiteTypeUnsupported
	}
}

// NormalizeSiteTypeUpdate 归一编辑请求的 type。
//
//	缺省/空白 → 保留库中原值（write=false，不写 type 列）
//	direct   且 current ∈ {franchise, transit} → 拒绝（MsgSiteTypeImmutable）
//	direct   其他情形 → 写入 direct
//	其余取值  → 拒绝（MsgSiteTypeUnsupported）
func NormalizeSiteTypeUpdate(raw, current string) (typ string, write bool, rejectMsg string) {
	switch strings.TrimSpace(raw) {
	case "":
		return current, false, ""
	case SiteTypeDirect:
		switch current {
		case SiteTypeFranchise, SiteTypeTransit:
			return "", false, MsgSiteTypeImmutable
		}
		return SiteTypeDirect, true, ""
	default:
		return "", false, MsgSiteTypeUnsupported
	}
}

// NormalizeSiteTypeImport 归一批量导入行的 type。
//
//	缺省/空白/直营店/direct → direct
//	加盟店/franchise        → 拒绝（MsgSiteTypeFranchiseClosed）
//	其余（合作店/partner/transit/merchant/任意值）→ 拒绝（MsgSiteTypeUnsupported）
func NormalizeSiteTypeImport(raw string) (typ string, rejectReason string) {
	switch strings.TrimSpace(raw) {
	case "", SiteTypeDirect, legacySiteTypeDirect:
		return SiteTypeDirect, ""
	case SiteTypeFranchise, "加盟店":
		return "", MsgSiteTypeFranchiseClosed
	default:
		return "", MsgSiteTypeUnsupported
	}
}

// SiteTypeImportDowngradeRejected 判断导入行是否把已有的 franchise/transit
// 站点改成 direct（与编辑端点 D-4 同口径：存量非直营网点不可降级）。
func SiteTypeImportDowngradeRejected(current, next string) bool {
	if next != SiteTypeDirect {
		return false
	}
	return current == SiteTypeFranchise || current == SiteTypeTransit
}
