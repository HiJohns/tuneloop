package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// #3491 R1: GET /user/face-capture/status 的 latest_batch 暴露 has_image / has_video，
// 且追加视频（含重复重试）不新建批次、不产生重复 asset 行。

func strPtr3491(s string) *string { return &s }

func newFaceCaptureUser3491(t *testing.T, db *gorm.DB, label string) (string, *models.User) {
	t.Helper()
	iamSub := uuid.New().String()
	u := models.User{
		ID: uuid.New().String(), IAMSub: iamSub,
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "facecap3491-" + label + "-" + uuid.NewString()[:6], Status: "active",
		IdPhotoFront: strPtr3491("/uploads/media/face3491-front.jpg"),
		IdPhotoBack:  strPtr3491("/uploads/media/face3491-back.jpg"),
	}
	require.NoError(t, db.Create(&u).Error)
	return iamSub, &u
}

type submitResp3491 struct {
	Code int `json:"code"`
	Data struct {
		BatchID    string `json:"batch_id"`
		Status     string `json:"status"`
		VideoSaved bool   `json:"video_saved"`
	} `json:"data"`
}

type statusResp3491 struct {
	Code int `json:"code"`
	Data struct {
		IdVerifyStatus string `json:"id_verify_status"`
		LatestBatch    struct {
			ID       string `json:"id"`
			Status   string `json:"status"`
			HasImage bool   `json:"has_image"`
			HasVideo bool   `json:"has_video"`
		} `json:"latest_batch"`
	} `json:"data"`
}

func postFaceCaptureImage3491(t *testing.T, router *gin.Engine) submitResp3491 {
	t.Helper()
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	fw, err := mw.CreateFormFile("image", "selfie.jpg")
	require.NoError(t, err)
	_, err = fw.Write([]byte("fake-jpeg-bytes"))
	require.NoError(t, err)
	require.NoError(t, mw.Close())

	req := httptest.NewRequest("POST", "/user/face-capture", &buf)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp submitResp3491
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.NotEmpty(t, resp.Data.BatchID)
	return resp
}

func postFaceCaptureVideoAppend3491(t *testing.T, router *gin.Engine, batchID string) submitResp3491 {
	t.Helper()
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	vw, err := mw.CreateFormFile("video", "selfie.mp4")
	require.NoError(t, err)
	_, err = vw.Write([]byte("fake-mp4-bytes"))
	require.NoError(t, err)
	require.NoError(t, mw.WriteField("batch_id", batchID))
	require.NoError(t, mw.Close())

	req := httptest.NewRequest("POST", "/user/face-capture", &buf)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp submitResp3491
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp
}

func getFaceCaptureStatus3491(t *testing.T, router *gin.Engine) statusResp3491 {
	t.Helper()
	req := httptest.NewRequest("GET", "/user/face-capture/status", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp statusResp3491
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp
}

func TestFaceCaptureStatusAssets_3491(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	// A：仅 image 建批 → has_image=true, has_video=false。
	iamSubA, userA := newFaceCaptureUser3491(t, db, "a")
	routerA := faceCaptureRouter(t, iamSubA)
	batchA := postFaceCaptureImage3491(t, routerA).Data.BatchID
	statusA := getFaceCaptureStatus3491(t, routerA)
	a1 := statusA.Data.LatestBatch.ID == batchA &&
		statusA.Data.LatestBatch.HasImage && !statusA.Data.LatestBatch.HasVideo

	// B：image 建批 → 带 batch_id append video → has_video=true，且不新建批次。
	iamSubB, userB := newFaceCaptureUser3491(t, db, "b")
	routerB := faceCaptureRouter(t, iamSubB)
	batchB := postFaceCaptureImage3491(t, routerB).Data.BatchID
	appendB := postFaceCaptureVideoAppend3491(t, routerB, batchB)
	statusB := getFaceCaptureStatus3491(t, routerB)
	a2 := statusB.Data.LatestBatch.ID == batchB &&
		statusB.Data.LatestBatch.HasImage && statusB.Data.LatestBatch.HasVideo
	var batchCountB int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", userB.ID).Count(&batchCountB).Error)
	a3 := appendB.Data.BatchID == batchB && batchCountB == 1

	// C：image 建批 → 同一 batch_id 连续 append video 两次（重试）→ 不新建批次、
	// 不产生重复 asset 行，状态仍为 has_image && has_video。
	iamSubC, userC := newFaceCaptureUser3491(t, db, "c")
	routerC := faceCaptureRouter(t, iamSubC)
	batchC := postFaceCaptureImage3491(t, routerC).Data.BatchID
	firstC := postFaceCaptureVideoAppend3491(t, routerC, batchC)
	secondC := postFaceCaptureVideoAppend3491(t, routerC, batchC)
	statusC := getFaceCaptureStatus3491(t, routerC)
	var batchCountC, assetCountC, videoAssetCountC int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", userC.ID).Count(&batchCountC).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("source_type = ? AND source_id = ?", "face_capture", batchC).Count(&assetCountC).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("source_type = ? AND source_id = ? AND file_type = ?", "face_capture", batchC, "video").
		Count(&videoAssetCountC).Error)
	a4 := firstC.Data.BatchID == batchC && secondC.Data.BatchID == batchC &&
		batchCountC == 1 && assetCountC == 2 && videoAssetCountC == 1 &&
		statusC.Data.LatestBatch.HasImage && statusC.Data.LatestBatch.HasVideo && userA.ID != userB.ID

	emitBool := func(name string, ok bool) {
		v := 0
		if ok {
			v = 1
		}
		fmt.Printf("%s=%d\n", name, v)
	}
	emitBool("A1_IMAGE_ONLY_FLAGS", a1)
	emitBool("A2_APPEND_VIDEO_FLAG", a2)
	emitBool("A3_APPEND_SAME_BATCH", a3)
	emitBool("A4_RETRY_NO_DUP_ASSET", a4)
}

// TestFaceCaptureStatusAssets_3491_SecondDocExcluded 保持 #3314 语义：只有 second_doc
// 批次时 latest_batch 缺省（不会出现 has_image/has_video）。
func TestFaceCaptureStatusAssets_3491_SecondDocExcluded(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	iamSub, user := newFaceCaptureUser3491(t, db, "seconddoc")
	router := faceCaptureRouter(t, iamSub)
	now := time.Now()
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: user.ID, Kind: "second_doc", Status: "pending",
		SubmittedAt: now, CreatedAt: now,
	}).Error)

	req := httptest.NewRequest("GET", "/user/face-capture/status", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			LatestBatch json.RawMessage `json:"latest_batch"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Empty(t, resp.Data.LatestBatch, "second_doc-only batch must not expose latest_batch")
}
