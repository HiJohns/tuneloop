package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// #3548: 同一用户同时存在 registration 与 second_doc 两条 pending 批次时，
// GET /api/admin/face-review/queue 的 id_photos 按批次 kind 分组返回。
func TestFaceReviewQueueKindPhotos3548(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	front := "/uploads/media/id_photos/3548_front.jpg"
	back := "/uploads/media/id_photos/3548_back.jpg"
	other := "/uploads/media/id_photos/3548_other.jpg"
	user := models.User{
		ID:           uuid.New().String(),
		IAMSub:       uuid.New().String(),
		TenantID:     uuid.New().String(),
		OrgID:        uuid.New().String(),
		Username:     "kind3548-" + uuid.NewString()[:6],
		Status:       "active",
		Name:         "双批次用户",
		IdPhotoFront: &front,
		IdPhotoBack:  &back,
		IdPhotoOther: &other,
	}
	require.NoError(t, db.Create(&user).Error)

	now := time.Now()
	batchReg := models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      user.ID,
		Status:      "pending",
		Kind:        "registration",
		SubmittedAt: now,
		CreatedAt:   now,
	}
	batchSecond := models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      user.ID,
		Status:      "pending",
		Kind:        "second_doc",
		SubmittedAt: now.Add(time.Second),
		CreatedAt:   now.Add(time.Second),
	}
	require.NoError(t, db.Create(&batchReg).Error)
	require.NoError(t, db.Create(&batchSecond).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.GET("/admin/face-review/queue", h.Queue)

	req := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue?user_id="+user.ID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []struct {
				BatchID  string   `json:"batch_id"`
				UserID   string   `json:"user_id"`
				Kind     string   `json:"kind"`
				IDPhotos []string `json:"id_photos"`
			} `json:"list"`
			Total int `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	var regPhotos, secondPhotos []string
	var regKind, secondKind string
	for _, item := range resp.Data.List {
		require.Equal(t, user.ID, item.UserID, "same user owns both rows")
		switch item.Kind {
		case "registration":
			regKind = item.Kind
			regPhotos = item.IDPhotos
		case "second_doc":
			secondKind = item.Kind
			secondPhotos = item.IDPhotos
		}
	}

	regNoOther := 1
	for _, p := range regPhotos {
		if p == other || p == "" {
			regNoOther = 0
		}
	}
	secondOnlyOther := 1
	if len(secondPhotos) != 1 || secondPhotos[0] != other {
		secondOnlyOther = 0
	}
	sameUserTwoRows := 0
	if regKind == "registration" && secondKind == "second_doc" && len(resp.Data.List) == 2 {
		sameUserTwoRows = 1
	}

	t.Logf("R1_REG_PHOTOS=%d", len(regPhotos))
	t.Logf("R1_SECOND_PHOTOS=%d", len(secondPhotos))
	t.Logf("R1_REG_NO_OTHER=%d", regNoOther)
	t.Logf("R1_SECOND_ONLY_OTHER=%d", secondOnlyOther)
	t.Logf("R1_SAME_USER_TWO_ROWS=%d", sameUserTwoRows)

	require.Equal(t, 1, sameUserTwoRows, "expected two pending rows for the same user (registration + second_doc)")
	require.Equal(t, []string{front, back}, regPhotos, "registration photos = front + back only")
	require.Equal(t, []string{other}, secondPhotos, "second_doc photos = other only")
}
