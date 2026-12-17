package handlers

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func randomDigits3590(t *testing.T, n int) string {
	t.Helper()
	b := make([]byte, n)
	_, err := rand.Read(b)
	require.NoError(t, err)
	out := make([]byte, n)
	for i, v := range b {
		out[i] = byte('0' + int(v)%10)
	}
	return string(out)
}

func randomPhone3590(t *testing.T) string {
	t.Helper()
	return "139" + randomDigits3590(t, 8)
}

func randomEmail3590(t *testing.T) string {
	t.Helper()
	return "ref3590-" + strings.ReplaceAll(uuid.NewString(), "-", "") + "@example.com"
}

func randomRefCode3590(t *testing.T) string {
	t.Helper()
	return strings.ReplaceAll(uuid.NewString(), "-", "")[:8]
}

func seedGiftPolicy3590(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t, db.Create(&models.GiftPolicy{
		ID:                uuid.New().String(),
		LevelID:           1,
		PayRatio:          0.3,
		ReferralRatio:     0,
		ReferralRegPoints: 50,
		IsActive:          true,
		CreatedAt:         time.Now(),
		UpdatedAt:         time.Now(),
	}).Error)
}

func seedReferrer3590(t *testing.T, db *gorm.DB, status string, deletedAt *time.Time, refCode string) models.User {
	t.Helper()
	level := 1
	id := uuid.NewString()
	referrer := models.User{
		ID:                id,
		IAMSub:            id,
		TenantID:          uuid.NewString(),
		OrgID:             uuid.NewString(),
		Username:          "referrer-" + refCode,
		Name:              "Referrer " + refCode,
		Status:            status,
		Role:              "USER",
		RefCode:           refCode,
		MembershipLevelID: &level,
		DeletedAt:         deletedAt,
	}
	require.NoError(t, db.Create(&referrer).Error)
	return referrer
}

func assertReferralOutcome3590(t *testing.T, db *gorm.DB, referrerID, refereeID string, wantReferral bool) {
	t.Helper()
	var referrals int64
	require.NoError(t, db.Model(&models.Referral{}).
		Where("referrer_id = ? AND referee_id = ?", referrerID, refereeID).
		Count(&referrals).Error)
	var txs int64
	require.NoError(t, db.Model(&models.PointsTransaction{}).
		Where("user_id = ? AND type = ?", referrerID, "referral_reg").
		Count(&txs).Error)
	balance := pointsBalance(t, db, referrerID)

	if wantReferral {
		require.Equal(t, int64(1), referrals, "active referrer must get a referral row")
		require.Equal(t, int64(1), txs, "active referrer must get one referral_reg transaction")
		require.Equal(t, models.FromYuan(50), balance, "active referrer must get 50 yuan referral points")
		return
	}
	require.Equal(t, int64(0), referrals, "deleted referrer must not get a referral row")
	require.Equal(t, int64(0), txs, "deleted referrer must not get a referral_reg transaction")
	require.Equal(t, models.Cents(0), balance, "deleted referrer balance must stay zero")
}

func TestReferralDeletedFilter3590PostRegister(t *testing.T) {
	gin.SetMode(gin.TestMode)
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	now := time.Now()
	cases := []struct {
		name         string
		token        string
		status       string
		deletedAt    *time.Time
		wantReferral bool
	}{
		{
			name:         "deleted_both_rejected",
			token:        "R1_DELETED_BOTH_REJECTED",
			status:       "deleted",
			deletedAt:    &now,
			wantReferral: false,
		},
		{
			name:         "status_only_rejected",
			token:        "R1_STATUS_ONLY_REJECTED",
			status:       "deleted",
			deletedAt:    nil,
			wantReferral: false,
		},
		{
			name:         "deleted_at_only_rejected",
			token:        "R1_DELETED_AT_ONLY_REJECTED",
			status:       "active",
			deletedAt:    &now,
			wantReferral: false,
		},
		{
			name:         "active_accepted",
			token:        "R1_ACTIVE_REF_ACCEPTED",
			status:       "active",
			deletedAt:    nil,
			wantReferral: true,
		},
	}

	results := map[string]bool{}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			db := testfixtures.SetupTestDB(t)
			testutil.SetDB(t, db)
			seedGiftPolicy3590(t, db)

			refCode := randomRefCode3590(t)
			referrer := seedReferrer3590(t, db, tc.status, tc.deletedAt, refCode)

			newUserID := uuid.NewString()
			srv := newRegisterMockServer(t, newUserID, "New User")
			defer srv.Close()
			services.SetIAMInternalURLForTesting(srv.URL)
			t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

			router := gin.New()
			router.POST("/api/auth/register", NewAuthHandler(db).PostRegister)

			body, err := json.Marshal(map[string]interface{}{
				"agreed_terms": true,
				"nickname":     "Ref Test",
				"name":         "Ref Test User",
				"phone":        randomPhone3590(t),
				"email":        randomEmail3590(t),
				"password":     "secret123",
				"wx_code":      "wx-" + refCode,
				"ref":          refCode,
			})
			require.NoError(t, err)
			req := httptest.NewRequest("POST", "/api/auth/register", bytes.NewBuffer(body))
			req.Header.Set("Content-Type", "application/json")
			w := httptest.NewRecorder()
			router.ServeHTTP(w, req)

			require.Equal(t, http.StatusOK, w.Code, "register response: %s", w.Body.String())
			var resp struct {
				Code int `json:"code"`
			}
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
			require.Equal(t, 20000, resp.Code)

			var newUser models.User
			require.NoError(t, db.Where("iam_sub = ?", newUserID).First(&newUser).Error,
				"new user must be created")
			assertReferralOutcome3590(t, db, referrer.ID, newUser.ID, tc.wantReferral)
			results[tc.token] = true
		})
	}

	for _, tc := range cases {
		value := 0
		if results[tc.token] {
			value = 1
		}
		t.Logf("%s=%d", tc.token, value)
	}
}

func TestReferralDeletedFilter3590GrantRewards(t *testing.T) {
	now := time.Now()
	cases := []struct {
		name         string
		token        string
		status       string
		deletedAt    *time.Time
		wantReferral bool
	}{
		{
			name:         "deleted_ref_rejected",
			token:        "R2_DELETED_REF_REJECTED",
			status:       "deleted",
			deletedAt:    &now,
			wantReferral: false,
		},
		{
			name:         "active_ref_accepted",
			token:        "R2_ACTIVE_REF_ACCEPTED",
			status:       "active",
			deletedAt:    nil,
			wantReferral: true,
		},
	}

	results := map[string]bool{}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			db := testfixtures.SetupTestDB(t)
			testutil.SetDB(t, db)
			seedGiftPolicy3590(t, db)

			refCode := randomRefCode3590(t)
			referrer := seedReferrer3590(t, db, tc.status, tc.deletedAt, refCode)

			form := &registerForm{
				Nickname: "Grant Test",
				Name:     "Grant Test User",
				Phone:    randomPhone3590(t),
				Email:    randomEmail3590(t),
				Ref:      refCode,
			}
			newUser := syncLocalUserAndRewards(db, uuid.NewString(), uuid.NewString(), uuid.NewString(), "openid-ref-3590", form)
			require.NotNil(t, newUser, "local user must be created")

			assertReferralOutcome3590(t, db, referrer.ID, newUser.ID, tc.wantReferral)
			results[tc.token] = true
		})
	}

	for _, tc := range cases {
		value := 0
		if results[tc.token] {
			value = 1
		}
		t.Logf("%s=%d", tc.token, value)
	}
}
