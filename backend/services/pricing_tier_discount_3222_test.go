package services

// #3222 R5 契约测试：档位折扣必须随 CalculatePricing 结果透传。
//
// 旧行为（负例）：TierPrice 只有折后 DailyRate，报价侧无法还原 discount_percent，
// 只能写 0，于是响应出现「discount_percent=0 但 effective_rate 已打折」。
// 本用例同时断言正向（0/5/30）与负例计数（该形态的档位数必须为 0）。

import (
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestCalculatePricingCarriesTierDiscount3222(t *testing.T) {
	const config = `{"tiers":[
		{"days_max":30,"discount_percent":0},
		{"days_max":180,"discount_percent":5},
		{"days_max":-1,"discount_percent":30}
	]}`

	pricing := CalculatePricing(100, 50000, config, `{}`)
	require.NotNil(t, pricing)
	require.Len(t, pricing.Tiers, 3, "three configured tiers must surface as three rows")

	wantDiscounts := []int{0, 5, 30}
	carried := 0
	missing := 0
	for i, tier := range pricing.Tiers {
		if tier.DiscountPercent == wantDiscounts[i] {
			carried++
		}
		// 负例（旧行为）：折扣为 0 却给出低于基准的日租——折扣没有随结果透传。
		if tier.DiscountPercent == 0 && tier.DailyRate < pricing.BaseDailyRate {
			missing++
		}
	}

	assert.Equal(t, 0, pricing.Tiers[0].DiscountPercent)
	assert.Equal(t, 5, pricing.Tiers[1].DiscountPercent)
	assert.Equal(t, 30, pricing.Tiers[2].DiscountPercent)
	// 折算金额不变：折后日租仍由同一 discount 推出。
	assert.InDelta(t, 100.0, pricing.Tiers[0].DailyRate, 1e-9)
	assert.InDelta(t, 95.0, pricing.Tiers[1].DailyRate, 1e-9)
	assert.InDelta(t, 70.0, pricing.Tiers[2].DailyRate, 1e-9)

	assert.Equal(t, 3, carried, "every tier must carry its configured discount")
	assert.Equal(t, 0, missing, "no tier may report 0%% while its rate is already discounted")

	// 透传字段不得泄漏到公开 pricing JSON（FormatPricingResult 白名单，D1）。
	for _, row := range FormatPricingResult(pricing)["tiers"].([]map[string]interface{}) {
		_, leaked := row["discount_percent"]
		assert.False(t, leaked, "public pricing JSON keeps its days_max/daily_rate whitelist")
	}

	// 损坏输入：discount_percent 越界时，报告的折扣与参与计算的日租必须同源。
	// 反例（修复前）：负折扣被原样透传，rate 用 `discount > 0` 判定后仍按
	// `1 - (-10)/100 = 1.1` 加价 → discount_percent=-10 而 daily_rate=110（基准 100）。
	const outOfRangeConfig = `{"tiers":[{"days_max":-1,"discount_percent":-10}]}`
	negative := CalculatePricing(100, 50000, outOfRangeConfig, `{}`)
	require.Len(t, negative.Tiers, 1)
	assert.Equal(t, 0, negative.Tiers[0].DiscountPercent,
		"negative configured discount must be clamped to 0, never surfaced as-is")
	assert.InDelta(t, 100.0, negative.Tiers[0].DailyRate, 1e-9,
		"clamped tier must not turn a discount into a surcharge")

	const overHundredConfig = `{"tiers":[{"days_max":-1,"discount_percent":150}]}`
	over := CalculatePricing(100, 50000, overHundredConfig, `{}`)
	require.Len(t, over.Tiers, 1)
	assert.Equal(t, 100, over.Tiers[0].DiscountPercent, "discount above 100 clamps to 100")
	assert.InDelta(t, 0.0, over.Tiers[0].DailyRate, 1e-9, "clamped tier must never produce a negative rate")

	t.Logf("USER3222_TOKEN Q5_TIER_DISCOUNT_CARRIED=%d", carried)
	t.Logf("USER3222_TOKEN Q5_TIER_MISSING_DISCOUNT=%d", missing)
	t.Logf("USER3222_TOKEN Q5_OK=1")
}
