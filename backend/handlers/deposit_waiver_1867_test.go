package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #1867 / #3171: deposit-free eligibility is decided by the identity documents
// only — ID card front+back, face verification and an approved second
// certificate. The credit score and the student/teacher identity type no longer
// take part (#3171); the gates apply to both order creation paths.

func setup1867Fixture(t *testing.T) (*gorm.DB, *UserRentalHandler) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	return db, NewUserRentalHandler()
}

// seed1867User creates a local user resolvable via iam_sub (EnsureLocalUser).
// otherVerified = users.id_photo_other_verified (#1924/#1925 — second
// document passed staff review).
//
// #3171 D9: the baseline writes id_photo_other as well (dual-document ready).
// "No second document uploaded" is expressed by seed1867UserNoSecondDoc.
func seed1867User(t *testing.T, db *gorm.DB, tenantID, orgID, iamSub string, faceVerified bool, idType *string, otherVerified bool, credit int) string {
	t.Helper()
	userID := uuid.New().String()
	front := "/uploads/media/id-front.jpg"
	back := "/uploads/media/id-back.jpg"
	other := "/uploads/media/second-doc.jpg"
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "u-" + iamSub[:8], Status: "active",
		FaceVerified: faceVerified, IdPhotoFront: &front, IdPhotoBack: &back,
		IdPhotoOther: &other, IdPhotoOtherType: idType,
		IdPhotoOtherVerified: otherVerified, CreditScore: credit,
	}).Error)
	return userID
}

// seed1867UserNoSecondDoc is the baseline user with id_photo_other cleared:
// "second certificate never uploaded" → second_doc_missing (#3171 D9).
func seed1867UserNoSecondDoc(t *testing.T, db *gorm.DB, tenantID, orgID, iamSub string, faceVerified bool, idType *string, otherVerified bool, credit int) string {
	t.Helper()
	userID := seed1867User(t, db, tenantID, orgID, iamSub, faceVerified, idType, otherVerified, credit)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Update("id_photo_other", nil).Error)
	return userID
}

func seed1867Instrument(t *testing.T, db *gorm.DB, tenantID, orgID string) string {
	t.Helper()
	instID := uuid.New().String()
	full := models.FromYuan(500)
	reduced := models.FromYuan(200)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instID, TenantID: tenantID, OrgID: &orgID,
		SN: "1867-INST", StockStatus: "available",
		Deposit: &full, DepositReduced: &reduced,
		Pricing: `[{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 300.0, "deposit": 500.0}]`,
	}).Error)
	return instID
}

// newCustomerOrderRouter builds a customer-domain router with the PRODUCTION
// customer identity (#3126): role=USER with no tid/oid. The order's org is
// derived from the instrument by the handler (resolveOrderOrgID), so the actor
// must not carry org/tenant — otherwise middleware.IsStaffContext (#2964)
// rejects every request with 403/40312 before persistence.
func newCustomerOrderRouter(handler *UserRentalHandler, iamSub string) *gin.Engine {
	actor := testutil.MakeOrderingCustomer(iamSub)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/user/orders", handler.CreateOrder)
	router.POST("/api/user/orders/batch", handler.BatchCreateOrder)
	router.GET("/api/user/deposit-waiver/eligibility", GetDepositWaiverEligibility)
	return router
}

func post1867JSON(t *testing.T, router *gin.Engine, path string, body interface{}) (int, int, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return w.Code, resp.Code, resp.Data
}

func strPtr1867(s string) *string { return &s }

// Table-driven coverage of the eligibility rules themselves.
// #3171: the credit score and the student/teacher type are no longer conditions
// (flipped assertions below); the identity documents are.
func TestDepositWaiverEligibilityRules(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("1867f1a2b3c4")

	cases := []struct {
		name          string
		faceOK        bool
		idType        *string
		otherVerified bool
		noSecondDoc   bool
		credit        int
		wantOK        bool
		wantReason    string
	}{
		{"dual document baseline passes", true, strPtr1867("student"), true, false, 700, true, ""},
		{"verified teacher passes", true, strPtr1867("teacher"), true, false, 600, true, ""},
		// #3162 翻转：类型不再参与资格，work/nil 与 student/teacher 等价。
		{"work identity now passes", true, strPtr1867("work"), true, false, 700, true, ""},
		{"nil identity now passes", true, nil, true, false, 700, true, ""},
		{"unverified rejected", false, strPtr1867("student"), true, false, 700, false, "face_not_verified"},
		// #3171 翻转：信用分不再是条件（旧断言 credit_below_threshold）。
		{"low credit 599 now passes", true, strPtr1867("student"), true, false, 599, true, ""},
		{"unverified second doc rejected", true, strPtr1867("student"), false, false, 700, false, "second_doc_not_verified"},
		{"unverified second doc teacher rejected", true, strPtr1867("teacher"), false, false, 700, false, "second_doc_not_verified"},
		// #3171 新增：第二证件未上传 ≠ 未审核。
		{"missing second doc rejected", true, strPtr1867("student"), false, true, 700, false, "second_doc_missing"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var userID string
			if tc.noSecondDoc {
				userID = seed1867UserNoSecondDoc(t, db, tenantID, orgID, uuid.New().String(), tc.faceOK, tc.idType, tc.otherVerified, tc.credit)
			} else {
				userID = seed1867User(t, db, tenantID, orgID, uuid.New().String(), tc.faceOK, tc.idType, tc.otherVerified, tc.credit)
			}
			got := EvaluateDepositWaiverEligibility(db, userID)
			assert.Equal(t, tc.wantOK, got.Eligible)
			if tc.wantReason == "" {
				assert.Empty(t, got.Reasons)
			} else {
				assert.Contains(t, got.Reasons, tc.wantReason)
			}
			// 信用分不再是判据，也不再下发。
			assert.NotContains(t, got.Reasons, "credit_below_threshold")
		})
	}
}

// Eligibility endpoint: guests get 40001, users get a structured verdict.
func TestDepositWaiverEligibilityEndpoint(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("1867a2b3c4d5")

	sub := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("work"), true, 700)

	router := newCustomerOrderRouter(NewUserRentalHandler(), sub)
	req := httptest.NewRequest(http.MethodGet, "/api/user/deposit-waiver/eligibility", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Eligible bool     `json:"eligible"`
			Reasons  []string `json:"reasons"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	// #3162 翻转：`work` 类型不再被拒绝，且 reason 集合不再含旧维度。
	assert.True(t, resp.Data.Eligible)
	assert.NotContains(t, resp.Data.Reasons, "identity_not_student_or_teacher")
	// #3171 翻转：信用分不再是条件。
	assert.NotContains(t, resp.Data.Reasons, "credit_below_threshold")

	// Guest (no user id in context) → 401/40001
	guestRouter := newCustomerOrderRouter(NewUserRentalHandler(), "")
	req2 := httptest.NewRequest(http.MethodGet, "/api/user/deposit-waiver/eligibility", nil)
	w2 := httptest.NewRecorder()
	guestRouter.ServeHTTP(w2, req2)
	assert.Equal(t, http.StatusUnauthorized, w2.Code)
}

// CreateOrder gate: ineligible → 40301, invalid guarantors → 40002, valid passes
// and persists a zeroed deposit + guarantor links.
// #3162: the recommendation letter is retired — it is neither required nor persisted.
func TestCreateOrder_DepositWaiverGate(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("1867b3c4d5e6")
	iamSub := uuid.New().String()

	instID := seed1867Instrument(t, db, tenantID, orgID)

	// 3a: explicit reduced; `work` type is eligible since #3162, so the reject
	// now comes from invalid (not owned) guarantors → 40002.
	seed1867User(t, db, tenantID, orgID, iamSub, true, strPtr1867("work"), true, 700)
	router := newCustomerOrderRouter(handler, iamSub)
	httpCode, bizCode, _ := post1867JSON(t, router, "/api/user/orders", map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier": "reduced", "guarantor_ids": []string{uuid.New().String(), uuid.New().String()},
		"recommendation_letter": "/uploads/letter.jpg",
	})
	assert.Equal(t, http.StatusBadRequest, httpCode)
	assert.Equal(t, 40002, bizCode)

	// 3b: payscore does not require the internal eligibility, but invalid
	// (not owned) guarantors still reject with 40002; no letter is needed (#3162).
	db.Exec(`DELETE FROM users WHERE iam_sub = ?`, iamSub)
	seed1867User(t, db, tenantID, orgID, iamSub, true, strPtr1867("student"), true, 700)
	httpCode, bizCode, _ = post1867JSON(t, router, "/api/user/orders", map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier": "reduced", "guarantor_ids": []string{uuid.New().String(), uuid.New().String()},
		"recommendation_letter": "",
	})
	assert.Equal(t, http.StatusBadRequest, httpCode)
	assert.Equal(t, 40002, bizCode)

	// 3c: fully eligible → 201/20000, order persisted with zeroed deposit and
	// guarantor links; the letter field is accepted but not persisted (#3162).
	g1, g2 := uuid.New().String(), uuid.New().String()
	sub2 := uuid.New().String()
	userID := seed1867User(t, db, tenantID, orgID, sub2, true, strPtr1867("student"), true, 700)
	require.NoError(t, db.Create(&models.Guarantor{ID: g1, UserID: userID, Name: "G1", Phone: "13800000001"}).Error)
	require.NoError(t, db.Create(&models.Guarantor{ID: g2, UserID: userID, Name: "G2", Phone: "13800000002"}).Error)

	router2 := newCustomerOrderRouter(handler, sub2)
	httpCode, bizCode, data := post1867JSON(t, router2, "/api/user/orders", map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier": "reduced", "guarantor_ids": []string{g1, g2},
		"recommendation_letter": "/uploads/letter-happy.jpg",
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)

	orderID := data["order_id"].(string)
	var order models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	assert.False(t, order.DepositWaived)
	assert.Equal(t, models.DepositTierReduced, order.DepositTier)
	assert.Equal(t, "", order.RecommendationLetter, "#3162: 推荐信不再落库")
	assert.Equal(t, models.FromYuan(200), order.Deposit, "deposit must use the instrument reduced tier")

	var linkCount int64
	db.Model(&models.OrderGuarantor{}).Where("order_id = ?", orderID).Count(&linkCount)
	assert.Equal(t, int64(2), linkCount)
}

// BatchCreateOrder shares the same gate (#1867).
func TestBatchCreateOrder_DepositWaiverGate(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("1867c4d5e6f7")

	instID := seed1867Instrument(t, db, tenantID, orgID)

	// 4a: #3171 翻转 —— `other` 类型 + 第二证件已审核 = 资格通过，拒绝改由
	// 非法（非本人）担保人承担 → 40002。
	iamSub := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, iamSub, true, strPtr1867("other"), true, 900)
	router := newCustomerOrderRouter(handler, iamSub)
	httpCode, bizCode, _ := post1867JSON(t, router, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20"},
		},
		"deposit_tier":          "reduced",
		"guarantor_ids":         []string{uuid.New().String(), uuid.New().String()},
		"recommendation_letter": "/uploads/letter.jpg",
	})
	assert.Equal(t, http.StatusBadRequest, httpCode)
	assert.Equal(t, 40002, bizCode)

	// 4a': second doc uploaded but not verified → 403/40313 (#3161 reduced-tier
	// second-document gate; same flip as #3171 R5-② since creditPath is fixed to
	// payscore server-side).
	subUnverified := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, subUnverified, true, strPtr1867("other"), false, 900)
	routerUnverified := newCustomerOrderRouter(handler, subUnverified)
	httpCode, bizCode, _ = post1867JSON(t, routerUnverified, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20"},
		},
		"deposit_tier":          "reduced",
		"guarantor_ids":         []string{uuid.New().String(), uuid.New().String()},
		"recommendation_letter": "/uploads/letter-4ap.jpg",
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	assert.Equal(t, 40313, bizCode)

	// 4b: eligible → order persisted with zeroed deposit (letter not stored, #3162)
	sub := uuid.New().String()
	userID := seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("teacher"), true, 700)
	g1, g2 := uuid.New().String(), uuid.New().String()
	require.NoError(t, db.Create(&models.Guarantor{ID: g1, UserID: userID, Name: "G1", Phone: "13800000003"}).Error)
	require.NoError(t, db.Create(&models.Guarantor{ID: g2, UserID: userID, Name: "G2", Phone: "13800000004"}).Error)

	router2 := newCustomerOrderRouter(handler, sub)
	httpCode, bizCode, _ = post1867JSON(t, router2, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instID, "start_date": "2026-09-15", "end_date": "2026-09-20"},
		},
		"deposit_tier":          "reduced",
		"guarantor_ids":         []string{g1, g2},
		"recommendation_letter": "/uploads/letter-batch.jpg",
	})
	require.Equal(t, 20000, bizCode)

	var order models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", userID, instID).First(&order).Error)
	assert.False(t, order.DepositWaived)
	assert.Equal(t, models.DepositTierReduced, order.DepositTier)
	assert.Equal(t, "", order.RecommendationLetter, "#3162: 推荐信不再落库")
	assert.Equal(t, models.FromYuan(200), order.Deposit)
}
