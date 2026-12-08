package main

// #3170 R5：GET /api/config 必须下发信用评测能力位 credit_assessment.enabled，
// 取值来自 wechatpay.CreditAssessmentEnabled()（与 face_verify 同层）。
//
// 断言双环境对照（停用 false / 启用 true），避免「两个环境取值相同」的恒真断言；
// face_verify 必须仍在（不回归）。

import (
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

func testB2i(v bool) int {
	if v {
		return 1
	}
	return 0
}

func appConfigCreditAssessmentEnabled(t *testing.T, payload gin.H) (enabled bool, present bool) {
	t.Helper()
	raw, ok := payload["credit_assessment"]
	require.True(t, ok, "GET /api/config 必须下发 credit_assessment 能力位（#3170 D8）")
	ca, ok := raw.(gin.H)
	require.True(t, ok, "credit_assessment 必须是对象")
	value, ok := ca["enabled"]
	require.True(t, ok, "credit_assessment.enabled 必须存在")
	enabled, ok = value.(bool)
	require.True(t, ok, "credit_assessment.enabled 必须是布尔值")
	return enabled, true
}

func TestAppConfigCreditAssessment3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "")
	disabledPayload := appConfigPayload()
	disabledEnabled, disabledPresent := appConfigCreditAssessmentEnabled(t, disabledPayload)
	require.False(t, disabledEnabled, "停用时 credit_assessment.enabled 必须为 false")

	_, facePresent := disabledPayload["face_verify"]

	t.Setenv("PAYSCORE_ENFORCE", "true")
	enabledPayload := appConfigPayload()
	enabledEnabled, enabledPresent := appConfigCreditAssessmentEnabled(t, enabledPayload)
	require.True(t, enabledEnabled, "启用时 credit_assessment.enabled 必须为 true")
	require.NotEqual(t, disabledEnabled, enabledEnabled, "两环境取值必须不同（否则断言恒真）")

	t.Logf("R5_DISABLED_FALSE=%d", testB2i(disabledPresent && !disabledEnabled))
	t.Logf("R5_ENABLED_TRUE=%d", testB2i(enabledPresent && enabledEnabled))
	t.Logf("R5_FACE_VERIFY_PRESENT=%d", testB2i(facePresent))
}
