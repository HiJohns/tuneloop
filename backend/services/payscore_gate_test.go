package services

import (
	"testing"

	"tuneloop-backend/models"
)

// TestAssertOrderPayableIfEnforced 覆盖 #2327 D4/D12/D13 / #2980：
//   - enforce=false 时一律放行（线上行为不变）；
//   - zero 档区分 payscore 新单（需评测，标的=乐器原价）与历史空路径订单（豁免）。
func TestAssertOrderPayableIfEnforced(t *testing.T) {
	cases := []struct {
		name    string
		tier    string
		path    string
		state   string
		deposit int64
		enforce bool
		ok      bool
	}{
		{"enforce 关闭时 reduced 未评估也放行", "reduced", "payscore", "", 50000, false, true},
		{"enforce 关闭时 zero 未评估也放行", "zero", "payscore", "", 50000, false, true},
		{"enforce 开启 reduced 已通过", "reduced", "payscore", "approved", 50000, true, true},
		{"enforce 开启 reduced 未评估拒绝", "reduced", "payscore", "", 50000, true, false},
		{"enforce 开启 zero(payscore,押金>0) 未评估拒绝", "zero", "payscore", "", 50000, true, false},
		{"enforce 开启 zero(payscore,押金>0) 已通过", "zero", "payscore", "approved", 50000, true, true},
		// #2980（Owner 2026-12-04）：乐器本身零押金不豁免评测，标的=乐器原价；
		// 仅历史空路径订单（#2418 R3）继续放行。
		{"enforce 开启 zero(payscore,押金=0) 未评估拒绝", "zero", "payscore", "", 0, true, false},
		{"enforce 开启 zero(payscore,押金=0) 已通过", "zero", "payscore", "approved", 0, true, true},
		{"enforce 开启 乐器零押金(历史空路径) 放行", "zero", "", "", 0, true, true},
		{"enforce 开启 internal reduced 未评估拒绝", "reduced", "internal", "", 50000, true, false},
		// #2418 F1：full 档同样要求 approved（不再按路径豁免）。
		{"enforce 开启 full(payscore) 未评估拒绝", "full", "payscore", "", 50000, true, false},
		{"enforce 开启 full(internal) 未评估拒绝", "full", "internal", "", 50000, true, false},
		{"enforce 开启 full(payscore) 已通过", "full", "payscore", "approved", 50000, true, true},
	}
	for _, tc := range cases {
		err := AssertOrderPayableIfEnforced(tc.tier, tc.path, tc.state, tc.deposit, tc.enforce)
		if tc.ok && err != nil {
			t.Fatalf("%s: unexpected error %v", tc.name, err)
		}
		if !tc.ok && err == nil {
			t.Fatalf("%s: expected rejection", tc.name)
		}
	}
}

func TestResolveCreditRiskAmount(t *testing.T) {
	// full=5000, reduced=2000, price=12000（分）
	cases := []struct {
		tier string
		want int64
	}{
		{"full", 0},
		{"reduced", 3000},
		{"zero", 12000},
	}
	for _, tc := range cases {
		got, err := ResolveCreditRiskAmount(tc.tier, 5000, 2000, 12000)
		if err != nil {
			t.Fatalf("%s: %v", tc.tier, err)
		}
		if got != tc.want {
			t.Fatalf("%s = %d, want %d", tc.tier, got, tc.want)
		}
	}
	// 负例：reduced > full
	if _, err := ResolveCreditRiskAmount("reduced", 2000, 5000, 12000); err == nil {
		t.Fatal("reduced>full must fail")
	}
}

// #2418 R2：internal 全额档同样要求信用评测（Owner 三档一致口径）。
func TestAssertOrderPayableInternalFull_2418(t *testing.T) {
	if err := AssertOrderPayableIfEnforced("full", "internal", "", 50000, true); err == nil {
		t.Fatal("full + internal + 未评测 must be rejected")
	}
}

// #2418 R3：历史空路径形态（zero + path="" + 押金 0）与信用无关，必须放行（兼容历史订单）。
func TestAssertOrderPayableZeroDeposit_2418(t *testing.T) {
	if err := AssertOrderPayableIfEnforced("zero", "", "", 0, true); err != nil {
		t.Fatalf("legacy free zero-deposit instrument must be payable: %v", err)
	}
}

// #2418 R6（复审 F1）：full + payscore 未评测必须拒绝（Owner 三档一致）；已通过放行。
func TestAssertOrderPayableFullPayscore_2418(t *testing.T) {
	if err := AssertOrderPayableIfEnforced("full", "payscore", "", 50000, true); err == nil {
		t.Fatal("full + payscore + 未评测 must be rejected")
	}
	if err := AssertOrderPayableIfEnforced("full", "payscore", "approved", 50000, true); err != nil {
		t.Fatalf("full + payscore + approved must be payable: %v", err)
	}
}

// #2980（Owner 2026-12-04，取代 #2418 R7）：zero + payscore + 订单押金=0（乐器本身零押金）
// 同样必须评测，评估标的=乐器原价；仅历史空路径继续豁免。
func TestAssertOrderPayableZeroDepositPayscore_2418(t *testing.T) {
	if err := AssertOrderPayableIfEnforced("zero", "payscore", "", 0, true); err == nil {
		t.Fatal("zero + payscore + 押金=0 + 未评测 must be rejected (#2980)")
	}
	if err := AssertOrderPayableIfEnforced("zero", "payscore", "approved", 0, true); err != nil {
		t.Fatalf("zero + payscore + 押金=0 + approved must be payable: %v", err)
	}
	// 对照：信用免押（押金>0）仍必须评测。
	if err := AssertOrderPayableIfEnforced("zero", "payscore", "", 50000, true); err == nil {
		t.Fatal("zero + payscore + 押金>0 + 未评测 must be rejected")
	}
}

// TestCreditPredicates2980 是 #2980 的唯一判定真值表（Evidence Contract R1）。
//
// 同一谓词服务三处：creditPayload.requires_assessment、CreateAssessment 发起闸门、
// 支付闸门；本测试同时跑 RequiresCreditApprovalForOrder 与 AssertOrderPayableIfEnforced，
// 并输出机器可判定的 R1_* token（verify-2980.sh r1 采集）。
func TestCreditPredicates2980(t *testing.T) {
	b2i := func(v bool) int {
		if v {
			return 1
		}
		return 0
	}
	require := func(name, tier, path string, deposit int64) int {
		got := RequiresCreditApprovalForOrder(tier, path, deposit)
		t.Logf("%s=%d", name, b2i(got))
		return b2i(got)
	}
	payable := func(name, tier, path, state string, deposit int64, enforce bool) int {
		err := AssertOrderPayableIfEnforced(tier, path, state, deposit, enforce)
		t.Logf("%s=%d", name, b2i(err == nil))
		return b2i(err == nil)
	}

	full := require("R1_FULL_REQUIRE", models.DepositTierFull, models.DepositCreditPathPayscore, 0)
	reduced := require("R1_REDUCED_REQUIRE", models.DepositTierReduced, models.DepositCreditPathPayscore, 0)
	zeroPayscore := require("R1_ZERO_PAYSCORE_REQUIRE", models.DepositTierZero, models.DepositCreditPathPayscore, 0)
	zeroLegacyZero := require("R1_ZERO_LEGACY_DEPOSIT0_REQUIRE", models.DepositTierZero, "", 0)
	zeroLegacyPos := require("R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE", models.DepositTierZero, "", 50000)
	unknown := require("R1_UNKNOWN_REQUIRE", "vip", models.DepositCreditPathPayscore, 0)

	// 支付闸门与发起闸门同向：pending 拒绝、approved 放行、enforce=false 放行。
	pendingReject := 0
	if AssertOrderPayableIfEnforced(models.DepositTierZero, models.DepositCreditPathPayscore, CreditStatePending, 0, true) != nil {
		pendingReject = 1
	}
	t.Logf("R1_ZERO_PAYSCORE_PENDING_REJECT=%d", pendingReject)
	approvedPass := payable("R1_ZERO_PAYSCORE_APPROVED_PASS", models.DepositTierZero, models.DepositCreditPathPayscore, CreditStateApproved, 0, true)
	enforceOff := payable("R1_ENFORCE_OFF_PASS", models.DepositTierZero, models.DepositCreditPathPayscore, CreditStatePending, 0, false)

	want := []struct {
		token string
		got   int
		want  int
	}{
		{"R1_FULL_REQUIRE", full, 1},
		{"R1_REDUCED_REQUIRE", reduced, 1},
		{"R1_ZERO_PAYSCORE_REQUIRE", zeroPayscore, 1},
		{"R1_ZERO_LEGACY_DEPOSIT0_REQUIRE", zeroLegacyZero, 0},
		{"R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE", zeroLegacyPos, 1},
		{"R1_UNKNOWN_REQUIRE", unknown, 0},
		{"R1_ZERO_PAYSCORE_PENDING_REJECT", pendingReject, 1},
		{"R1_ZERO_PAYSCORE_APPROVED_PASS", approvedPass, 1},
		{"R1_ENFORCE_OFF_PASS", enforceOff, 1},
	}
	for _, tc := range want {
		if tc.got != tc.want {
			t.Fatalf("%s = %d, want %d", tc.token, tc.got, tc.want)
		}
	}
	t.Logf("R1_OK=1")
}
