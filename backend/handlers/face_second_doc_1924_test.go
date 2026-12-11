package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// #1924: second-document review batches — reviewer assigns the type; the
// registration review must also assign it when the customer submitted a
// second document.

func setupSecondDocFixture(t *testing.T, kind string, faceVerified bool) (string, string, *gorm.DB) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "second-" + uuid.NewString()[:6], Status: "active", Name: "第二证件用户",
		IdPhotoFront:         strPtr("/uploads/media/front.jpg"),
		IdPhotoBack:          strPtr("/uploads/media/back.jpg"),
		IdPhotoOther:         strPtr("/uploads/media/other.jpg"),
		FaceVerified:         faceVerified,
		IdPhotoOtherVerified: false,
	}
	require.NoError(t, db.Create(&user).Error)
	batch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: user.ID, Status: "pending", Kind: kind,
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&batch).Error)
	return user.ID, batch.ID, db
}

func postReview(t *testing.T, router *gin.Engine, batchID string, body map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest("POST", "/admin/face-review/"+batchID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// #3162 翻转（原：approve 必带 second_doc_type 且写类型）。
// 第二证件复审只置认证态；旧客户端传类型也被忽略。
func TestFaceReview_SecondDoc_ApproveSetsVerifiedOnly(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "second_doc", true)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "approve",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.IdPhotoOtherVerified, "second document must be marked verified")
	assert.Nil(t, user.IdPhotoOtherType, "#3162: 审核不再回填历史类型列")
	assert.True(t, user.FaceVerified, "second-doc review must not touch face_verified")

	var batch models.FaceCaptureBatch
	require.NoError(t, db.First(&batch, "id = ?", batchID).Error)
	assert.Equal(t, "approved", batch.Status)
}

// #3162 翻转（原：缺 second_doc_type → 40002）。
func TestFaceReview_SecondDoc_NoTypeStillApproved(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "second_doc", true)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{"action": "approve", "second_doc_type": "bogus"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	assert.NotContains(t, w.Body.String(), "second_doc_type")

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.IdPhotoOtherVerified)
	assert.Nil(t, user.IdPhotoOtherType, "非法/旧类型值都不得写入历史列")
}

func TestFaceReview_Registration_ApprovesWithoutSecondDocType(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "registration", false)
	router := faceReviewRouter(t, uuid.New().String())

	idFields := map[string]interface{}{
		"action": "approve", "real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局", "id_card_address": "北京市",
		"name_matches_id_card": true, // #3298: 注册核身 approve 必须确认姓名一致
	}
	w := postReview(t, router, batchID, idFields)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.FaceVerified)
	// #2311: 注册核身只处理实名，不写第二证件类型/认证态。
	assert.False(t, user.IdPhotoOtherVerified)
	assert.Nil(t, user.IdPhotoOtherType)
}

// #2311: registration approve must ignore second_doc_type entirely.
// #3162: the second-doc type no longer has any reviewer-assigned meaning.
func TestFaceReview_Registration_StudentTypeDoesNotRequireIntroLetter(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "registration", false)
	router := faceReviewRouter(t, uuid.New().String())

	body := map[string]interface{}{
		"action": "approve", "real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局", "id_card_address": "北京市",
		"second_doc_type": "student", "name_matches_id_card": true, // #3298
	}
	w := postReview(t, router, batchID, body)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.FaceVerified)
	assert.False(t, user.IdPhotoOtherVerified)
	assert.Nil(t, user.IdPhotoOtherType)
}
