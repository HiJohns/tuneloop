package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func Test_zzzzz3876ScenarioAndGate(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	type fixtureCase struct {
		name          string
		user          testUser3876
		scenario      int
		substate      string
		copyKey       string
		orderCode     int
		orderReasons  []string
		orderMsgSub   string
		waiverOK      bool
		waiverReasons []string
		waiverMsg     string
		waiverMsgNot  string
	}
	var cases []fixtureCase

	// 1: incomplete ID photos.
	u1 := seedUser3876(t, db, nil)
	cases = append(cases, fixtureCase{name: "1_missing", user: u1, scenario: 1, orderCode: BIZNeedIdentity, orderReasons: []string{"no_id_photo"}})

	// 1: real rejection with cleared photos (#3827).
	u1r := seedUser3876(t, db, nil)
	seedBatch3876(t, db, u1r.ID, "registration", "rejected", func(b *models.FaceCaptureBatch) {
		reason := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
		b.RejectReason = &reason
	})
	cases = append(cases, fixtureCase{name: "1_rejected_cleared", user: u1r, scenario: 1, copyKey: "identity_review_rejected", orderCode: BIZNeedIdentity, orderReasons: []string{"no_id_photo", "not_verified", "id_review_rejected"}})

	// 2a: pair present, no session yet.
	u2a := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
	})
	cases = append(cases, fixtureCase{name: "2a_draft", user: u2a, scenario: 2, substate: "2a", orderCode: BIZNeedIdentity, orderReasons: []string{"not_verified"}})

	// 2b: pair present + pending merged session.
	u2b := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
	})
	seedBatch3876(t, db, u2b.ID, "registration", "pending", nil)
	cases = append(cases, fixtureCase{name: "2b_pending", user: u2b, scenario: 2, substate: "2b", orderCode: BIZNeedIdentity, orderReasons: []string{"not_verified", "id_review_pending"}, orderMsgSub: "审核中"})

	// 2c: pair present + real rejection.
	u2c := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
	})
	seedBatch3876(t, db, u2c.ID, "registration", "rejected", func(b *models.FaceCaptureBatch) {
		reason := "自拍与本人或证件照不符：请重新采集"
		b.RejectReason = &reason
	})
	cases = append(cases, fixtureCase{name: "2c_rejected", user: u2c, scenario: 2, substate: "2c", copyKey: "identity_review_rejected", orderCode: BIZNeedIdentity, orderReasons: []string{"not_verified", "id_review_rejected"}})

	// 3: primary verified, no second document.
	u3 := seedUser3876(t, db, func(u *models.User) {
		u.FaceVerified = true
		method := "manual"
		u.FaceVerifyMethod = &method
	})
	cases = append(cases, fixtureCase{name: "3_second_missing", user: u3, scenario: 3, orderCode: 0, waiverOK: false, waiverReasons: []string{"second_doc_missing"}, waiverMsg: "请先上传第二证件照片并选择类型", waiverMsgNot: "未提供"})

	// 4: primary verified + second pending.
	u4p := seedUser3876(t, db, func(u *models.User) {
		u.FaceVerified = true
		u.IdPhotoOther = strPtr3876("other.jpg")
		u.IdPhotoOtherType = strPtr3876("student")
	})
	seedBatch3876(t, db, u4p.ID, "second_doc", "pending", nil)
	cases = append(cases, fixtureCase{name: "4_second_pending", user: u4p, scenario: 4, copyKey: "second_doc_review_pending", orderCode: 0, waiverOK: false, waiverReasons: []string{"second_doc_not_verified", "second_doc_pending"}, waiverMsg: "第二证件照审核中，请等待审核通过", waiverMsgNot: "未提供"})

	// 4: primary verified + second rejected, photo purged (#3827 snapshot semantics).
	u4r := seedUser3876(t, db, func(u *models.User) {
		u.FaceVerified = true
		u.IdPhotoOtherType = strPtr3876("student")
	})
	seedBatch3876(t, db, u4r.ID, "second_doc", "rejected", func(b *models.FaceCaptureBatch) {
		reason := "学生证照片不清晰或不完整：请重新上传清晰、完整的学生证照片"
		b.RejectReason = &reason
	})
	cases = append(cases, fixtureCase{name: "4_second_rejected", user: u4r, scenario: 4, copyKey: "second_doc_review_rejected", orderCode: 0, waiverOK: false, waiverReasons: []string{"second_doc_not_verified", "second_doc_rejected"}, waiverMsg: "第二证件审核未通过，请重新提交", waiverMsgNot: "未提供"})

	// 5: fully verified, media purged.
	u5 := seedUser3876(t, db, func(u *models.User) {
		u.FaceVerified = true
		u.IdPhotoOtherVerified = true
		u.IdPhotoOtherType = strPtr3876("student")
	})
	cases = append(cases, fixtureCase{name: "5_complete", user: u5, scenario: 5, orderCode: 0, waiverOK: true})

	scenariosSeen := map[int]bool{}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var u models.User
			require.NoError(t, db.Where("id = ?", tc.user.ID).First(&u).Error)
			scenario, substate, copyKey := deriveIdentityScenario(db, &u)
			require.Equal(t, tc.scenario, scenario)
			require.Equal(t, tc.substate, substate)
			if tc.copyKey != "" {
				require.Equal(t, tc.copyKey, copyKey)
			}
			scenariosSeen[scenario] = true

			code, msg, reasons := CheckIdentityForOrder(db, tc.user.ID)
			require.Equal(t, tc.orderCode, code)
			for _, want := range tc.orderReasons {
				require.Contains(t, reasons, want)
			}
			if tc.orderMsgSub != "" {
				require.Contains(t, msg, tc.orderMsgSub)
			}

			elig := EvaluateDepositWaiverEligibility(db, tc.user.ID)
			require.Equal(t, tc.waiverOK, elig.Eligible, "waiver eligible mismatch for %s", tc.name)
			wcode, wmsg, wreasons := checkDepositWaiverEligibility(db, tc.user.ID)
			if tc.waiverOK {
				require.Equal(t, 0, wcode)
			} else {
				require.Equal(t, 40301, wcode)
				for _, want := range tc.waiverReasons {
					require.Contains(t, wreasons, want)
				}
				if tc.waiverMsg != "" {
					require.Equal(t, tc.waiverMsg, wmsg)
				}
				if tc.waiverMsgNot != "" {
					require.NotContains(t, wmsg, tc.waiverMsgNot)
				}
			}
		})
	}

	require.True(t, scenariosSeen[1] && scenariosSeen[2] && scenariosSeen[3] && scenariosSeen[4] && scenariosSeen[5])

	// GET /api/users/me exposes the scenario fields (production handler entry).
	router := identityUserRouter3876(t, u4p.IAMSub)
	req := httptest.NewRequest(http.MethodGet, "/users/me", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var me struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &me))
	require.Equal(t, 20000, me.Code)
	require.Equal(t, float64(4), me.Data["identity_scenario"])
	require.Equal(t, "second_doc_review_pending", me.Data["identity_scenario_copy"])

	// Order detail exposes the same aggregate five-scenario fields (audit Bug 5).
	orderID := uuid.NewString()
	order := models.Order{
		ID: orderID, TenantID: u4p.TenantID, OrgID: u4p.TenantID, UserID: u4p.ID,
		InstrumentID: uuid.NewString(), Level: "entry", LeaseTerm: 1,
		MonthlyRent: models.FromYuan(10), Status: "paid",
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	gin.SetMode(gin.TestMode)
	orderRouter := gin.New()
	orderRouter.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, u4p.TenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, u4p.IAMSub)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "USER")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	orderRouter.GET("/orders/:id", GetOrder)
	orderReq := httptest.NewRequest(http.MethodGet, "/orders/"+orderID, nil)
	orderW := httptest.NewRecorder()
	orderRouter.ServeHTTP(orderW, orderReq)
	require.Equal(t, http.StatusOK, orderW.Code, orderW.Body.String())
	var orderResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(orderW.Body.Bytes(), &orderResp))
	require.Equal(t, float64(4), orderResp.Data["identity_scenario"])
	require.Equal(t, "", orderResp.Data["identity_scenario_substate"])
	require.Equal(t, "second_doc_review_pending", orderResp.Data["identity_scenario_copy"])
	require.Equal(t, "pending", orderResp.Data["id_photo_other_status"])

	// Scenario gate tokens (R2).
	tlog3876(t, "R2_SCENARIO_TESTS_PASS", true)
	t.Logf("R2_SCENARIOS=%d", len(scenariosSeen))

	// Derived tokens for individual scenarios based on actual observed assertions.
	code1, _, _ := CheckIdentityForOrder(db, u1.ID)
	code2, _, _ := CheckIdentityForOrder(db, u2b.ID)
	code3, _, _ := CheckIdentityForOrder(db, u3.ID)
	code4, _, _ := CheckIdentityForOrder(db, u4p.ID)
	code5, _, _ := CheckIdentityForOrder(db, u5.ID)
	tlog3876(t, "R2_SCENARIO1_BLOCKS_ALL", code1 == BIZNeedIdentity)
	tlog3876(t, "R2_SCENARIO2_BLOCKS_ALL", code2 == BIZNeedIdentity)
	_, m3, _ := checkDepositWaiverEligibility(db, u3.ID)
	_, m4, _ := checkDepositWaiverEligibility(db, u4p.ID)
	tlog3876(t, "R2_SCENARIO3_FULL_OK", code3 == 0)
	_ = m3
	el3 := EvaluateDepositWaiverEligibility(db, u3.ID)
	tlog3876(t, "R2_SCENARIO3_REDUCED_BLOCK", code3 == 0 && !el3.Eligible)
	tlog3876(t, "R2_SCENARIO4_FULL_OK", code4 == 0)
	el4 := EvaluateDepositWaiverEligibility(db, u4p.ID)
	tlog3876(t, "R2_SCENARIO4_REDUCED_BLOCK", code4 == 0 && !el4.Eligible)
	tlog3876(t, "R2_SCENARIO5_ALL_OK", code5 == 0 && EvaluateDepositWaiverEligibility(db, u5.ID).Eligible)
	el4r := EvaluateDepositWaiverEligibility(db, u4r.ID)
	_, m4r, _ := checkDepositWaiverEligibility(db, u4r.ID)
	tlog3876(t, "R2_PENDING_COPY_NO_MISSING", !strings.Contains(m4, "未提供") && strings.Contains(m4, "审核中") && !strings.Contains(m4r, "未提供") && !el4r.Eligible)
}
