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

// #3548 + #3876: 同一用户提交身份证与第二证件时只产生一个合并 pending 会话，
// 队列一行返回全部素材（front/back/other），认证对象标签覆盖身份证 + 第二证件。
func TestFaceReviewQueueKindPhotos3548(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	front := "/uploads/media/id_photos/3548_front.jpg"
	back := "/uploads/media/id_photos/3548_back.jpg"
	other := "/uploads/media/id_photos/3548_other.jpg"
	otherType := "student"
	user := models.User{
		ID:               uuid.New().String(),
		IAMSub:           uuid.New().String(),
		TenantID:         uuid.New().String(),
		OrgID:            uuid.New().String(),
		Username:         "kind3548-" + uuid.NewString()[:6],
		Status:           "active",
		Name:             "双证件合并用户",
		IdPhotoFront:     &front,
		IdPhotoBack:      &back,
		IdPhotoOther:     &other,
		IdPhotoOtherType: &otherType,
	}
	require.NoError(t, db.Create(&user).Error)

	now := time.Now()
	batch := models.FaceCaptureBatch{
		ID:                uuid.New().String(),
		UserID:            user.ID,
		Status:            "pending",
		Kind:              "registration",
		IncludesSecondDoc: true,
		SubmittedAt:       now,
		CreatedAt:         now,
	}
	require.NoError(t, db.Create(&batch).Error)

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
				BatchID           string   `json:"batch_id"`
				UserID            string   `json:"user_id"`
				Kind              string   `json:"kind"`
				IncludesSecondDoc bool     `json:"includes_second_doc"`
				ReviewTarget      string   `json:"review_target"`
				IDPhotos          []string `json:"id_photos"`
			} `json:"list"`
			Total int `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, 1, resp.Data.Total, "merged session must be one queue row")
	require.Len(t, resp.Data.List, 1)
	item := resp.Data.List[0]
	require.Equal(t, user.ID, item.UserID)
	require.Equal(t, batch.ID, item.BatchID)
	require.Equal(t, "registration", item.Kind)
	require.True(t, item.IncludesSecondDoc)
	require.Equal(t, "身份证和学生证", item.ReviewTarget)
	require.Equal(t, []string{front, back, other}, item.IDPhotos, "merged session returns front/back/other")

	t.Logf("R1_MERGED_ROWS=%d", len(resp.Data.List))
	t.Logf("R1_MERGED_PHOTOS=%d", len(item.IDPhotos))
	t.Logf("R1_MERGED_TARGET_BOTH=%d", boolInt3548(item.ReviewTarget == "身份证和学生证"))
}

func boolInt3548(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
