package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #3171: deposit-free (zero tier) eligibility = ID card front+back, face
// verification and an uploaded + staff-approved second certificate. Credit score
// and the student/teacher identity type are no longer conditions.
//
// The token lines (#3171 <NAME>=<n>) are the evidence source of
// docs/evidence/3171/R*.txt; the runner greps them out of `go test -v`.

func emit3171(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3171 %s=%d", name, value)
}

func boolInt3171(v bool) int {
	if v {
		return 1
	}
	return 0
}

func hasReason3171(reasons []string, want string) bool {
	for _, r := range reasons {
		if r == want {
			return true
		}
	}
	return false
}

// seed3171Instrument creates an instrument whose full deposit is fullYuan
// (0 → the order resolves to the zero tier regardless of the requested tier).
func seed3171Instrument(t *testing.T, db *gorm.DB, tenantID, orgID string, fullYuan float64) string {
	t.Helper()
	instID := uuid.New().String()
	full := models.FromYuan(fullYuan)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instID, TenantID: tenantID, OrgID: &orgID,
		SN: "3171-INST-" + instID[:8], StockStatus: "available",
		Deposit: &full,
		Pricing: `[{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 300.0, "deposit": 0.0}]`,
	}).Error)
	return instID
}

func clearUserPhoto3171(t *testing.T, db *gorm.DB, userID, column string) {
	t.Helper()
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Update(column, nil).Error)
}

func orderRows3171(t *testing.T, db *gorm.DB, userID string) int64 {
	t.Helper()
	var count int64
	require.NoError(t, db.Model(&models.Order{}).Where("user_id = ?", userID).Count(&count).Error)
	return count
}

// --- R1: the eligibility rules themselves ----------------------------------

func TestDepositWaiver3171EligibilityRules(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3171a1b2c3d4")

	// Baseline: dual documents + face verified + approved second doc.
	baseline := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), true, 700)
	got := EvaluateDepositWaiverEligibility(db, baseline)
	require.True(t, got.Eligible, "baseline must be eligible: %v", got.Reasons)
	require.Empty(t, got.Reasons)
	require.True(t, got.IdCardReady)
	emit3171(t, "ELIG_BASELINE", boolInt3171(got.Eligible))

	// #3827 翻转：已认证用户审核后正反面已清理，仍视为证件就绪（不与免押资格冲突）。
	front := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, front, "id_photo_front")
	got = EvaluateDepositWaiverEligibility(db, front)
	assert.True(t, got.Eligible, "verified user with cleared front must stay eligible: %v", got.Reasons)
	assert.True(t, got.IdCardReady)
	assert.False(t, hasReason3171(got.Reasons, "id_card_photos_missing"))
	emit3171(t, "ELIG_FRONT_MISSING", boolInt3171(got.Eligible && got.IdCardReady && !hasReason3171(got.Reasons, "id_card_photos_missing")))

	back := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, back, "id_photo_back")
	got = EvaluateDepositWaiverEligibility(db, back)
	assert.True(t, got.Eligible, "verified user with cleared back must stay eligible: %v", got.Reasons)
	assert.True(t, got.IdCardReady)
	assert.False(t, hasReason3171(got.Reasons, "id_card_photos_missing"))
	emit3171(t, "ELIG_BACK_MISSING", boolInt3171(got.Eligible && got.IdCardReady && !hasReason3171(got.Reasons, "id_card_photos_missing")))

	// #3827 负例：未认证用户缺照仍返回 id_card_photos_missing。
	unverifiedMissing := seed1867User(t, db, tenantID, orgID, uuid.New().String(), false, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, unverifiedMissing, "id_photo_front")
	got = EvaluateDepositWaiverEligibility(db, unverifiedMissing)
	assert.False(t, got.Eligible)
	assert.True(t, hasReason3171(got.Reasons, "id_card_photos_missing"))
	assert.False(t, got.IdCardReady)
	emit3171(t, "ELIG_UNVERIFIED_MISSING", boolInt3171(!got.Eligible && !got.IdCardReady && hasReason3171(got.Reasons, "id_card_photos_missing")))

	face := seed1867User(t, db, tenantID, orgID, uuid.New().String(), false, strPtr1867("student"), true, 700)
	got = EvaluateDepositWaiverEligibility(db, face)
	assert.False(t, got.Eligible)
	assert.True(t, hasReason3171(got.Reasons, "face_not_verified"))
	emit3171(t, "ELIG_FACE_MISSING", boolInt3171(!got.Eligible && hasReason3171(got.Reasons, "face_not_verified")))

	noDoc := seed1867UserNoSecondDoc(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), false, 700)
	got = EvaluateDepositWaiverEligibility(db, noDoc)
	assert.False(t, got.Eligible)
	assert.True(t, hasReason3171(got.Reasons, "second_doc_missing"), "uploaded-or-not must be distinguishable: %v", got.Reasons)
	emit3171(t, "ELIG_SECOND_MISSING", boolInt3171(!got.Eligible && hasReason3171(got.Reasons, "second_doc_missing")))

	unverified := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), false, 700)
	got = EvaluateDepositWaiverEligibility(db, unverified)
	assert.False(t, got.Eligible)
	assert.True(t, hasReason3171(got.Reasons, "second_doc_not_verified"))
	assert.False(t, hasReason3171(got.Reasons, "second_doc_missing"))
	emit3171(t, "ELIG_SECOND_UNVERIFIED", boolInt3171(!got.Eligible && hasReason3171(got.Reasons, "second_doc_not_verified")))

	// #3171 翻转：信用分 599 + 双证齐 = 合格（旧口径 credit_below_threshold）。
	lowCredit := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("student"), true, 599)
	got = EvaluateDepositWaiverEligibility(db, lowCredit)
	assert.True(t, got.Eligible, "credit score must not take part: %v", got.Reasons)
	assert.False(t, hasReason3171(got.Reasons, "credit_below_threshold"))
	emit3171(t, "ELIG_CREDIT_599_ELIGIBLE", boolInt3171(got.Eligible && !hasReason3171(got.Reasons, "credit_below_threshold")))

	// #3171：第二证件类型不再参与判定。
	workType := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("work"), true, 700)
	got = EvaluateDepositWaiverEligibility(db, workType)
	assert.True(t, got.Eligible, "identity type must not take part: %v", got.Reasons)
	assert.False(t, hasReason3171(got.Reasons, "identity_not_student_or_teacher"))
	emit3171(t, "ELIG_TYPE_WORK_ELIGIBLE", boolInt3171(got.Eligible))

	missing := EvaluateDepositWaiverEligibility(db, uuid.New().String())
	assert.False(t, missing.Eligible)
	assert.Equal(t, []string{"user_not_found"}, missing.Reasons, "user_not_found must short-circuit")
	emit3171(t, "ELIG_USER_NOT_FOUND", boolInt3171(len(missing.Reasons) == 1 && missing.Reasons[0] == "user_not_found"))
}

// --- R2: the eligibility endpoint contract ---------------------------------

func eligibilityRaw3171(t *testing.T, iamSub string) (int, int, []byte) {
	t.Helper()
	router := newCustomerOrderRouter(NewUserRentalHandler(), iamSub)
	req := httptest.NewRequest(http.MethodGet, "/api/user/deposit-waiver/eligibility", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var envelope struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &envelope))
	return w.Code, envelope.Code, w.Body.Bytes()
}

func TestDepositWaiver3171EligibilityEndpoint(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3171b2c3d4e5")

	sub := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("work"), true, 700)

	httpCode, bizCode, body := eligibilityRaw3171(t, sub)
	require.Equal(t, http.StatusOK, httpCode)
	emit3171(t, "EP_OK_CODE", bizCode)

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &resp))
	require.Equal(t, true, resp.Data["eligible"])
	emit3171(t, "EP_OK_ELIGIBLE", boolInt3171(resp.Data["eligible"] == true))
	emit3171(t, "EP_ID_CARD_READY", boolInt3171(resp.Data["id_card_ready"] == true))

	_, okCredit := resp.Data["credit_score"]
	_, okMinCredit := resp.Data["min_credit_score"]
	assert.False(t, okCredit, "credit_score must not be emitted (#3171 D4)")
	assert.False(t, okMinCredit, "min_credit_score must not be emitted (#3171 D4)")
	emit3171(t, "EP_NO_CREDIT_SCORE", boolInt3171(!okCredit))
	emit3171(t, "EP_NO_MIN_CREDIT", boolInt3171(!okMinCredit))

	// #3827 翻转：已认证用户清空正反面后资格接口仍 eligible。
	clearedSub := uuid.New().String()
	cleared := seed1867User(t, db, tenantID, orgID, clearedSub, true, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, cleared, "id_photo_front")
	_, bizCode, body = eligibilityRaw3171(t, clearedSub)
	var clearedResp struct {
		Code int `json:"code"`
		Data struct {
			Eligible    bool     `json:"eligible"`
			Reasons     []string `json:"reasons"`
			IdCardReady bool     `json:"id_card_ready"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &clearedResp))
	require.Equal(t, 20000, bizCode)
	assert.True(t, clearedResp.Data.Eligible, "verified user must remain eligible after media purge")
	assert.Empty(t, clearedResp.Data.Reasons)
	assert.True(t, clearedResp.Data.IdCardReady)
	emit3171(t, "EP_CLEARED_VERIFIED_ELIGIBLE", boolInt3171(clearedResp.Data.Eligible && clearedResp.Data.IdCardReady && len(clearedResp.Data.Reasons) == 0))

	// Ineligible user: 未认证 + 缺照仍返回 id_card_photos_missing。
	ineligibleSub := uuid.New().String()
	ineligible := seed1867User(t, db, tenantID, orgID, ineligibleSub, false, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, ineligible, "id_photo_front")
	_, bizCode, body = eligibilityRaw3171(t, ineligibleSub)
	var ineligibleResp struct {
		Code int `json:"code"`
		Data struct {
			Eligible    bool     `json:"eligible"`
			Reasons     []string `json:"reasons"`
			IdCardReady bool     `json:"id_card_ready"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &ineligibleResp))
	require.Equal(t, 20000, bizCode)
	assert.False(t, ineligibleResp.Data.Eligible)
	assert.ElementsMatch(t, []string{"id_card_photos_missing", "face_not_verified"}, ineligibleResp.Data.Reasons)
	assert.False(t, ineligibleResp.Data.IdCardReady)
	reasonSetOK := len(ineligibleResp.Data.Reasons) == 2 &&
		hasReason3171(ineligibleResp.Data.Reasons, "id_card_photos_missing") &&
		hasReason3171(ineligibleResp.Data.Reasons, "face_not_verified")
	emit3171(t, "EP_REASON_SET", boolInt3171(reasonSetOK))

	// No local profile yet → profile_not_ready (and no credit fields).
	_, bizCode, body = eligibilityRaw3171(t, uuid.New().String())
	require.Equal(t, 20000, bizCode)
	var profileResp struct {
		Code int `json:"code"`
		Data struct {
			Eligible bool     `json:"eligible"`
			Reasons  []string `json:"reasons"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &profileResp))
	assert.Equal(t, []string{"profile_not_ready"}, profileResp.Data.Reasons)
	assert.NotContains(t, string(body), "min_credit_score")
	emit3171(t, "EP_PROFILE_NOT_READY", boolInt3171(len(profileResp.Data.Reasons) == 1 && profileResp.Data.Reasons[0] == "profile_not_ready" && !containsSubstring3171(string(body), "min_credit_score")))

	// Guest (empty IAM sub) → 401 / 40001.
	guestRouter := newCustomerOrderRouter(NewUserRentalHandler(), "")
	req := httptest.NewRequest(http.MethodGet, "/api/user/deposit-waiver/eligibility", nil)
	w := httptest.NewRecorder()
	guestRouter.ServeHTTP(w, req)
	var guest struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &guest))
	assert.Equal(t, http.StatusUnauthorized, w.Code)
	emit3171(t, "EP_GUEST_CODE", guest.Code)
}

func containsSubstring3171(haystack, needle string) bool {
	return strings.Contains(haystack, needle)
}

// post3171JSON posts a body and returns the HTTP status, the business code, the
// top-level message and the `data` object (the message never lives in data).
func post3171JSON(t *testing.T, router *gin.Engine, path string, body interface{}) (int, int, string, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w.Code, resp.Code, resp.Message, resp.Data
}

// --- R3: zero tier gate on the single order path ---------------------------

func TestDepositWaiver3171ZeroGateSingle(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3171c3d4e5f6")

	// Happy path: dual documents complete → zero tier order persisted.
	// 每个场景用一件新乐器（成功下单后 stock_status 置 rented，不可复用）。
	okInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	okSub := uuid.New().String()
	okUser := seed1867User(t, db, tenantID, orgID, okSub, true, strPtr1867("student"), true, 700)
	router := newCustomerOrderRouter(handler, okSub)
	httpCode, bizCode, _, data := post3171JSON(t, router, "/api/user/orders", map[string]interface{}{
		"instrument_id": okInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	require.Equal(t, 20000, bizCode)
	emit3171(t, "ZERO_OK_HTTP", httpCode)
	var okOrder models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", okUser, okInst).First(&okOrder).Error)
	assert.Equal(t, models.DepositTierZero, okOrder.DepositTier)
	assert.Equal(t, models.Cents(0), okOrder.Deposit)
	emit3171(t, "ZERO_OK_TIER_IS_ZERO", boolInt3171(okOrder.DepositTier == models.DepositTierZero))
	emit3171(t, "ZERO_OK_DEPOSIT_YUAN", int(okOrder.Deposit.ToYuan()))

	var blockedRows int64

	// Second doc uploaded but not approved → 403 / 40301 + reason.
	unverifiedSub := uuid.New().String()
	unverifiedUser := seed1867User(t, db, tenantID, orgID, unverifiedSub, true, strPtr1867("student"), false, 700)
	unverifiedInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	routerUnverified := newCustomerOrderRouter(handler, unverifiedSub)
	httpCode, bizCode, _, data = post3171JSON(t, routerUnverified, "/api/user/orders", map[string]interface{}{
		"instrument_id": unverifiedInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusForbidden, httpCode)
	require.Equal(t, 40301, bizCode)
	reasons := reasonsOf3171(data)
	assert.True(t, hasReason3171(reasons, "second_doc_not_verified"), "reasons=%v", reasons)
	emit3171(t, "ZERO_SECOND_UNVERIFIED_CODE", bizCode)
	blockedRows += orderRows3171(t, db, unverifiedUser)

	// Second doc never uploaded → 403 / 40301 + second_doc_missing + message.
	noDocSub := uuid.New().String()
	noDocUser := seed1867UserNoSecondDoc(t, db, tenantID, orgID, noDocSub, true, strPtr1867("student"), false, 700)
	noDocInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	routerNoDoc := newCustomerOrderRouter(handler, noDocSub)
	httpCode, bizCode, msg, data := post3171JSON(t, routerNoDoc, "/api/user/orders", map[string]interface{}{
		"instrument_id": noDocInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusForbidden, httpCode)
	require.Equal(t, 40301, bizCode)
	reasons = reasonsOf3171(data)
	assert.True(t, hasReason3171(reasons, "second_doc_missing"), "reasons=%v", reasons)
	emit3171(t, "ZERO_SECOND_MISSING_CODE", bizCode)
	emit3171(t, "ZERO_SECOND_MISSING_REASON", boolInt3171(hasReason3171(reasons, "second_doc_missing")))
	emit3171(t, "ZERO_MSG_HAS_SECOND_DOC", boolInt3171(containsSubstring3171(msg, "第二证件")))
	noCreditWord := !containsSubstring3171(msg, "信用分") && !containsSubstring3171(msg, "学生") && !containsSubstring3171(msg, "教师")
	emit3171(t, "ZERO_MSG_NO_CREDIT_WORD", boolInt3171(noCreditWord))
	blockedRows += orderRows3171(t, db, noDocUser)

	// Identity gate (40310) stays ahead of the waiver gate (D4).
	// #3827: 未认证用户缺证件照仍由身份门槛拦截（已认证用户清空证件照走 D3 豁免）。
	noBackSub := uuid.New().String()
	noBackUser := seed1867User(t, db, tenantID, orgID, noBackSub, false, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, noBackUser, "id_photo_back")
	noBackInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	routerNoBack := newCustomerOrderRouter(handler, noBackSub)
	httpCode, bizCode, _, _ = post3171JSON(t, routerNoBack, "/api/user/orders", map[string]interface{}{
		"instrument_id": noBackInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	assert.Equal(t, 40310, bizCode)
	emit3171(t, "ZERO_IDENTITY_GATE_CODE", bizCode)
	blockedRows += orderRows3171(t, db, noBackUser)

	// Face not verified → also 40310 (identity gate first).
	noFaceSub := uuid.New().String()
	noFaceUser := seed1867User(t, db, tenantID, orgID, noFaceSub, false, strPtr1867("student"), true, 700)
	noFaceInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	routerNoFace := newCustomerOrderRouter(handler, noFaceSub)
	httpCode, bizCode, _, _ = post3171JSON(t, routerNoFace, "/api/user/orders", map[string]interface{}{
		"instrument_id": noFaceInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	assert.Equal(t, 40310, bizCode)
	blockedRows += orderRows3171(t, db, noFaceUser)

	emit3171(t, "ZERO_BLOCKED_ORDER_ROWS", int(blockedRows))
}

func reasonsOf3171(data map[string]interface{}) []string {
	raw, ok := data["reasons"]
	if !ok {
		return nil
	}
	list, ok := raw.([]interface{})
	if !ok {
		return nil
	}
	out := make([]string, 0, len(list))
	for _, item := range list {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

// --- R4: zero tier gate on the batch path ----------------------------------

func TestDepositWaiver3171ZeroGateBatch(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3171d4e5f6a7")
	zeroA := seed3171Instrument(t, db, tenantID, orgID, 0)
	zeroB := seed3171Instrument(t, db, tenantID, orgID, 0)

	// Ineligible user on a zero-deposit cart → 403 / 40301, zero rows written.
	badSub := uuid.New().String()
	badUser := seed1867UserNoSecondDoc(t, db, tenantID, orgID, badSub, true, strPtr1867("student"), false, 700)
	badRouter := newCustomerOrderRouter(handler, badSub)
	httpCode, bizCode, _ := post1867JSON(t, badRouter, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": zeroA, "start_date": "2026-12-15", "end_date": "2026-12-20"},
			{"instrument_id": zeroB, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
	})
	require.Equal(t, http.StatusForbidden, httpCode)
	require.Equal(t, 40301, bizCode)
	emit3171(t, "BATCH_ZERO_BLOCKED_CODE", bizCode)
	emit3171(t, "BATCH_ZERO_BLOCKED_ORDERS", int(orderRows3171(t, db, badUser)))

	// Eligible user → 201 with two zero-deposit orders (waiverChecked caches the
	// passing result once for the whole batch).
	okSub := uuid.New().String()
	okUser := seed1867User(t, db, tenantID, orgID, okSub, true, strPtr1867("student"), true, 700)
	okRouter := newCustomerOrderRouter(handler, okSub)
	httpCode, bizCode, _ = post1867JSON(t, okRouter, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": zeroA, "start_date": "2026-12-15", "end_date": "2026-12-20"},
			{"instrument_id": zeroB, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)
	emit3171(t, "BATCH_ZERO_OK_HTTP", httpCode)
	emit3171(t, "BATCH_ZERO_OK_ORDERS", int(orderRows3171(t, db, okUser)))

	// Mixed cart (1 reduced + 1 zero deposit instrument) → 201; the reduced item
	// keeps its reduced deposit, the zero item is not blocked.
	fullInst := seed3171Instrument(t, db, tenantID, orgID, 500)
	mixedZeroInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	mixedSub := uuid.New().String()
	mixedUser := seed1867User(t, db, tenantID, orgID, mixedSub, true, strPtr1867("student"), true, 700)
	guarantors := seedEligibleGuarantors(t, db, mixedUser)
	mixedRouter := newCustomerOrderRouter(handler, mixedSub)
	httpCode, bizCode, _ = post1867JSON(t, mixedRouter, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": fullInst, "start_date": "2026-12-15", "end_date": "2026-12-20"},
			{"instrument_id": mixedZeroInst, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
		"deposit_tier":  "full",
		"guarantor_ids": guarantors,
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)
	var fullOrder, zeroOrder models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", mixedUser, fullInst).First(&fullOrder).Error)
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", mixedUser, mixedZeroInst).First(&zeroOrder).Error)
	assert.Equal(t, models.DepositTierFull, fullOrder.DepositTier)
	assert.Equal(t, models.FromYuan(500), fullOrder.Deposit)
	assert.Equal(t, models.DepositTierZero, zeroOrder.DepositTier)
	assert.Equal(t, models.Cents(0), zeroOrder.Deposit)
	mixedOK := fullOrder.DepositTier == models.DepositTierFull && fullOrder.Deposit == models.FromYuan(500) &&
		zeroOrder.DepositTier == models.DepositTierZero
	emit3171(t, "BATCH_MIXED_FULL_UNBLOCKED", boolInt3171(mixedOK))
}

// --- R5: regressions (full tier, reduced internal path, credit score) ------

func TestDepositWaiver3171FullTierRegression(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3171e5f6a7b8")

	// ① full tier is untouched: a user without a second document still pays 500.
	fullInst := seed3171Instrument(t, db, tenantID, orgID, 500)
	fullSub := uuid.New().String()
	fullUser := seed1867UserNoSecondDoc(t, db, tenantID, orgID, fullSub, true, strPtr1867("student"), false, 700)
	fullRouter := newCustomerOrderRouter(handler, fullSub)
	httpCode, bizCode, _ := post1867JSON(t, fullRouter, "/api/user/orders", map[string]interface{}{
		"instrument_id": fullInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)
	var fullOrder models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", fullUser, fullInst).First(&fullOrder).Error)
	assert.Equal(t, models.DepositTierFull, fullOrder.DepositTier)
	assert.Equal(t, models.FromYuan(500), fullOrder.Deposit)
	emit3171(t, "FULL_NO_SECOND_DOC_CODE", bizCode)
	emit3171(t, "FULL_NO_SECOND_DOC_DEPOSIT_YUAN", int(fullOrder.Deposit.ToYuan()))

	// ② reduced tier via the internal credit path inherits the new eligibility.
	reducedInst := seed1867Instrument(t, db, tenantID, orgID)
	reducedSub := uuid.New().String()
	reducedUser := seed1867UserNoSecondDoc(t, db, tenantID, orgID, reducedSub, true, strPtr1867("student"), false, 700)
	guarantors := seedEligibleGuarantors(t, db, reducedUser)
	reducedRouter := newCustomerOrderRouter(handler, reducedSub)
	httpCode, bizCode, _ = post1867JSON(t, reducedRouter, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": reducedInst, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
		"deposit_tier":        "reduced",
		"deposit_credit_path": "internal",
		"guarantor_ids":       guarantors,
	})
	// #3161 flip: batch now fixes the credit path to payscore server-side, so
	// the request hits the reduced-tier second-document gate (40313) before
	// any credit-path eligibility check.
	require.Equal(t, http.StatusForbidden, httpCode)
	require.Equal(t, 40313, bizCode)
	emit3171(t, "REDUCED_INTERNAL_NO_SECOND_CODE", bizCode)
	emit3171(t, "REDUCED_INTERNAL_NO_SECOND_ORDERS", int(orderRows3171(t, db, reducedUser)))

	// ③ credit score 599 + dual documents on a zero-deposit instrument → 201.
	zeroInst := seed3171Instrument(t, db, tenantID, orgID, 0)
	lowCreditSub := uuid.New().String()
	lowCreditUser := seed1867User(t, db, tenantID, orgID, lowCreditSub, true, strPtr1867("student"), true, 599)
	lowCreditRouter := newCustomerOrderRouter(handler, lowCreditSub)
	httpCode, bizCode, _ = post1867JSON(t, lowCreditRouter, "/api/user/orders", map[string]interface{}{
		"instrument_id": zeroInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)
	var zeroOrder models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", lowCreditUser, zeroInst).First(&zeroOrder).Error)
	assert.Equal(t, models.DepositTierZero, zeroOrder.DepositTier)
	assert.Equal(t, models.Cents(0), zeroOrder.Deposit)
	emit3171(t, "CREDIT_599_ZERO_CODE", bizCode)
}
