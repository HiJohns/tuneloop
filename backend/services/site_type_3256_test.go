package services

// #3260：sites.type 归一纯函数（table-driven）。

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

func TestNormalizeSiteTypeCreate_3260(t *testing.T) {
	cases := []struct {
		name       string
		raw        string
		wantType   string
		wantReject string
	}{
		{"absent", "", SiteTypeDirect, ""},
		{"blank", "   ", SiteTypeDirect, ""},
		{"direct", SiteTypeDirect, SiteTypeDirect, ""},
		{"franchise", SiteTypeFranchise, "", MsgSiteTypeFranchiseClosed},
		{"transit", SiteTypeTransit, "", MsgSiteTypeUnsupported},
		{"partner", "partner", "", MsgSiteTypeUnsupported},
		{"zh-direct", "直营店", "", MsgSiteTypeUnsupported},
		{"zh-franchise", "加盟店", "", MsgSiteTypeUnsupported},
		{"case-sensitive", "Direct", "", MsgSiteTypeUnsupported},
		{"unknown", "store", "", MsgSiteTypeUnsupported},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			typ, reject := NormalizeSiteTypeCreate(tc.raw)
			assert.Equal(t, tc.wantType, typ)
			assert.Equal(t, tc.wantReject, reject)
		})
	}
}

func TestNormalizeSiteTypeUpdate_3260(t *testing.T) {
	cases := []struct {
		name       string
		raw        string
		current    string
		wantType   string
		wantWrite  bool
		wantReject string
	}{
		{"absent-keeps-direct", "", SiteTypeDirect, SiteTypeDirect, false, ""},
		{"absent-keeps-franchise", "", SiteTypeFranchise, SiteTypeFranchise, false, ""},
		{"blank-keeps", "  ", SiteTypeTransit, SiteTypeTransit, false, ""},
		{"explicit-direct-on-direct", SiteTypeDirect, SiteTypeDirect, SiteTypeDirect, true, ""},
		{"explicit-direct-on-franchise", SiteTypeDirect, SiteTypeFranchise, "", false, MsgSiteTypeImmutable},
		{"explicit-direct-on-transit", SiteTypeDirect, SiteTypeTransit, "", false, MsgSiteTypeImmutable},
		{"franchise-rejected", SiteTypeFranchise, SiteTypeDirect, "", false, MsgSiteTypeUnsupported},
		{"partner-rejected", "partner", SiteTypeDirect, "", false, MsgSiteTypeUnsupported},
		{"zh-rejected", "直营店", SiteTypeDirect, "", false, MsgSiteTypeUnsupported},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			typ, write, reject := NormalizeSiteTypeUpdate(tc.raw, tc.current)
			assert.Equal(t, tc.wantType, typ)
			assert.Equal(t, tc.wantWrite, write)
			assert.Equal(t, tc.wantReject, reject)
		})
	}
}

func TestNormalizeSiteTypeImport_3260(t *testing.T) {
	cases := []struct {
		raw        string
		wantType   string
		wantReject string
	}{
		{"", SiteTypeDirect, ""},
		{" ", SiteTypeDirect, ""},
		{SiteTypeDirect, SiteTypeDirect, ""},
		{"直营店", SiteTypeDirect, ""},
		{SiteTypeFranchise, "", MsgSiteTypeFranchiseClosed},
		{"加盟店", "", MsgSiteTypeFranchiseClosed},
		{"合作店", "", MsgSiteTypeUnsupported},
		{"partner", "", MsgSiteTypeUnsupported},
		{"transit", "", MsgSiteTypeUnsupported},
		{"merchant", "", MsgSiteTypeUnsupported},
	}
	for _, tc := range cases {
		t.Run(tc.raw, func(t *testing.T) {
			typ, reject := NormalizeSiteTypeImport(tc.raw)
			assert.Equal(t, tc.wantType, typ)
			assert.Equal(t, tc.wantReject, reject)
		})
	}
}

func TestSiteTypeImportDowngradeRejected_3260(t *testing.T) {
	assert.True(t, SiteTypeImportDowngradeRejected(SiteTypeFranchise, SiteTypeDirect))
	assert.True(t, SiteTypeImportDowngradeRejected(SiteTypeTransit, SiteTypeDirect))
	assert.False(t, SiteTypeImportDowngradeRejected(SiteTypeDirect, SiteTypeDirect))
	assert.False(t, SiteTypeImportDowngradeRejected(SiteTypeFranchise, SiteTypeFranchise))
}
