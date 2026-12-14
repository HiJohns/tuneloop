package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"gorm.io/gorm"
)

// #3328: 人脸重新提交只作废人脸（kind != second_doc）的 pending 批次，
// second_doc（第二证件）复审批次独立存续；唯一不变式由「每用户 1 个 pending」
// 放宽为「每 (user_id, kind) 1 个 pending」。
//
// 每个用例末尾输出 `#3328 TOKEN=<int>` 供 scripts/verify-3328.sh 取值。

const (
	facePendingMigrationUp3328        = "../database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql"
	facePendingMigrationDown3328      = "../database/migrations/20261211001_face_capture_pending_per_kind_3328.down.sql"
	facePendingIndexPerKind3328       = "uq_face_capture_batches_user_kind_pending"
	facePendingIndexLegacySingle3328  = "uq_face_capture_batches_user_pending"
	faceResubmitRejectReason3328      = "已重新提交"
	faceSecondDocKind3328             = "second_doc"
	faceRegistrationKindDefault3328   = "registration"
	faceCaptureTestIdentityPhoto3328  = "/uploads/media/front-3328.jpg"
	faceCaptureTestSecondDocPhoto3328 = "/uploads/media/other-3328.jpg"
)

// seedFaceBatch3328 建一条批次（fixtures 命名约定 seed*/setup*）。
func seedFaceBatch3328(t *testing.T, db *gorm.DB, userID, kind, status string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	batch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	require.NoError(t, db.Create(&batch).Error)
	return batch
}

// seedSecondDocUser3328 建一个已上传证件照、带 second_doc pending 批次的用户。
func seedSecondDocUser3328(t *testing.T, db *gorm.DB) (models.User, models.FaceCaptureBatch) {
	t.Helper()
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "sd-3328-" + uuid.NewString()[:6], Status: "active",
		IdPhotoFront: strPtr(faceCaptureTestIdentityPhoto3328),
	}
	require.NoError(t, db.Create(&user).Error)
	batch := seedFaceBatch3328(t, db, user.ID, faceSecondDocKind3328, "pending", time.Now().Add(-time.Hour))
	return user, batch
}

// submitFaceCapture3328 以创建模式提交一次人脸采集，返回 HTTP 状态码。
func submitFaceCapture3328(t *testing.T, router *gin.Engine) int {
	t.Helper()
	body, contentType := multipartBody(t, false)
	req := httptest.NewRequest("POST", "/user/face-capture", body)
	req.Header.Set("Content-Type", contentType)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code
}

// R1：用户仅有 second_doc pending 时提交人脸 → 第二证件批次不被驳回，
// 新建人脸批次 pending，pending 总数 2（#3328 缺陷本体）。
func TestFaceSubmitKeepsSecondDocPending3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user, secondDocBatch := seedSecondDocUser3328(t, db)
	router := faceCaptureRouter(t, user.IAMSub)

	httpCode := submitFaceCapture3328(t, router)

	var kept models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", secondDocBatch.ID).First(&kept).Error)
	survives := 0
	if kept.Status == "pending" {
		survives = 1
	}
	reasonEmpty := 0
	if kept.RejectReason == nil {
		reasonEmpty = 1
	}
	var pendingReg int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind <> ? AND status = ?", user.ID, faceSecondDocKind3328, "pending").
		Count(&pendingReg).Error)
	regCreated := 0
	if pendingReg == 1 {
		regCreated = 1
	}
	var pendingTotal int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", user.ID, "pending").
		Count(&pendingTotal).Error)

	fmt.Printf("#3328 R1_SUBMIT_HTTP=%d\n", httpCode)
	fmt.Printf("#3328 R1_SECOND_DOC_SURVIVES=%d\n", survives)
	fmt.Printf("#3328 R1_SECOND_DOC_REJECT_REASON_EMPTY=%d\n", reasonEmpty)
	fmt.Printf("#3328 R1_REG_PENDING_CREATED=%d\n", regCreated)
	fmt.Printf("#3328 R1_PENDING_TOTAL=%d\n", pendingTotal)

	require.Equal(t, http.StatusOK, httpCode, "提交人脸必须 200（旧索引下会撞唯一键 500）")
	require.Equal(t, "pending", kept.Status, "second_doc 批次必须保持 pending")
	require.Nil(t, kept.RejectReason, "second_doc 不得带驳回原因")
	require.EqualValues(t, 1, pendingReg, "必须新建 1 条人脸 pending 批次")
	require.EqualValues(t, 2, pendingTotal, "人脸 + 第二证件 pending 共存")
}

// R2：唯一索引改为 (user_id, kind) WHERE status='pending'——up/down 安全、并发幂等仍在。
func TestFaceCapturePendingIndexPerKind3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	up, err := os.ReadFile(facePendingMigrationUp3328)
	require.NoError(t, err)
	down, err := os.ReadFile(facePendingMigrationDown3328)
	require.NoError(t, err)

	// 模板库已重放本迁移；down 会退到旧口径，用例结束必须复原（同包后续用例依赖双 pending）。
	t.Cleanup(func() {
		require.NoError(t, db.Exec(string(up)).Error, "cleanup: 恢复 per-kind 索引")
	})

	indexDefFor := func(name string) string {
		var def string
		require.NoError(t, db.Raw(
			"SELECT indexdef FROM pg_indexes WHERE schemaname = current_schema() AND indexname = ?", name,
		).Scan(&def).Error)
		return strings.TrimSpace(def)
	}

	indexDef := indexDefFor(facePendingIndexPerKind3328)
	indexFound := 0
	if indexDef != "" {
		indexFound = 1
	}
	indexUnique := boolToken3328(strings.Contains(indexDef, "UNIQUE INDEX"))
	indexColumns := boolToken3328(strings.Contains(indexDef, "user_id") && strings.Contains(indexDef, "kind"))
	indexPartial := boolToken3328(strings.Contains(indexDef, "pending"))
	oldAbsent := boolToken3328(indexDefFor(facePendingIndexLegacySingle3328) == "")

	// up 幂等：重复执行必须成功。
	upIdempotent := boolToken3328(db.Exec(string(up)).Error == nil)

	// 并发幂等仍在：同一 (user_id, kind) 的第二条 pending 必须被唯一索引拒绝。
	dupUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "dup-reg-3328", Status: "active",
	}
	require.NoError(t, db.Create(&dupUser).Error)
	seedFaceBatch3328(t, db, dupUser.ID, faceRegistrationKindDefault3328, "pending", time.Now().Add(-2*time.Minute))
	dupRegErr := db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: dupUser.ID, Kind: faceRegistrationKindDefault3328,
		Status: "pending", SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error
	dupRegRejected := boolToken3328(dupRegErr != nil)
	require.Error(t, dupRegErr, "同 kind 第二条 pending 必须报唯一冲突: %v", dupRegErr)

	dupSecondUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "dup-sd-3328", Status: "active",
	}
	require.NoError(t, db.Create(&dupSecondUser).Error)
	seedFaceBatch3328(t, db, dupSecondUser.ID, faceSecondDocKind3328, "pending", time.Now().Add(-2*time.Minute))
	dupSecondErr := db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: dupSecondUser.ID, Kind: faceSecondDocKind3328,
		Status: "pending", SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error
	dupSecondRejected := boolToken3328(dupSecondErr != nil)
	require.Error(t, dupSecondErr, "同 kind（second_doc）第二条 pending 必须报唯一冲突: %v", dupSecondErr)

	// 不同 kind 可共存。
	coexistUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "coexist-3328", Status: "active",
	}
	require.NoError(t, db.Create(&coexistUser).Error)
	seedFaceBatch3328(t, db, coexistUser.ID, faceRegistrationKindDefault3328, "pending", time.Now().Add(-time.Hour))
	coexistErr := db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: coexistUser.ID, Kind: faceSecondDocKind3328,
		Status: "pending", SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error
	require.NoError(t, coexistErr, "不同 kind 的两个 pending 必须共存: %v", coexistErr)

	// down：先收敛重复 pending，再恢复旧索引。
	require.NoError(t, db.Exec(string(down)).Error, "down migration must apply")
	var coexistPending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", coexistUser.ID, "pending").
		Count(&coexistPending).Error)
	var keptKind string
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", coexistUser.ID, "pending").
		Pluck("kind", &keptKind).Error)
	downConverged := boolToken3328(coexistPending == 1 && keptKind == faceSecondDocKind3328)
	downIndexRestored := boolToken3328(indexDefFor(facePendingIndexLegacySingle3328) != "" &&
		indexDefFor(facePendingIndexPerKind3328) == "")

	fmt.Printf("#3328 R2_INDEX_FOUND=%d\n", indexFound)
	fmt.Printf("#3328 R2_INDEX_UNIQUE=%d\n", indexUnique)
	fmt.Printf("#3328 R2_INDEX_COLUMNS=%d\n", indexColumns)
	fmt.Printf("#3328 R2_INDEX_PARTIAL=%d\n", indexPartial)
	fmt.Printf("#3328 R2_OLD_INDEX_ABSENT=%d\n", oldAbsent)
	fmt.Printf("#3328 R2_UP_IDEMPOTENT=%d\n", upIdempotent)
	fmt.Printf("#3328 R2_DUP_REG_REJECTED=%d\n", dupRegRejected)
	fmt.Printf("#3328 R2_DUP_SECOND_DOC_REJECTED=%d\n", dupSecondRejected)
	fmt.Printf("#3328 R2_DOWN_CONVERGED=%d\n", downConverged)
	fmt.Printf("#3328 R2_DOWN_INDEX_RESTORED=%d\n", downIndexRestored)

	require.Equal(t, 1, indexFound, "索引必须存在: %s", indexDef)
	require.Equal(t, 1, indexUnique, "必须是唯一索引: %s", indexDef)
	require.Equal(t, 1, indexColumns, "索引列必须含 user_id + kind: %s", indexDef)
	require.Equal(t, 1, indexPartial, "必须是部分索引（status = 'pending'）: %s", indexDef)
	require.Equal(t, 1, oldAbsent, "旧单 pending 索引必须已删除")
	require.Equal(t, 1, upIdempotent, "up 必须幂等")
	require.Equal(t, 1, downConverged, "down 必须把每用户 pending 收敛为 1 条（保留最新）")
	require.Equal(t, 1, downIndexRestored, "down 后旧索引恢复、新索引消失")
}

// R3：连续两次创建模式提交 → 只作废上一条人脸批次，second_doc 不受影响。
func TestFaceResubmitRejectsOnlyFaceBatch3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user, secondDocBatch := seedSecondDocUser3328(t, db)
	router := faceCaptureRouter(t, user.IAMSub)

	firstCode := submitFaceCapture3328(t, router)
	require.Equal(t, http.StatusOK, firstCode)
	var firstBatch models.FaceCaptureBatch
	require.NoError(t, db.Where("user_id = ? AND kind <> ? AND status = ?",
		user.ID, faceSecondDocKind3328, "pending").Order("submitted_at DESC").First(&firstBatch).Error)

	secondCode := submitFaceCapture3328(t, router)
	require.Equal(t, http.StatusOK, secondCode)

	var oldFace models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", firstBatch.ID).First(&oldFace).Error)
	oldRejected := boolToken3328(oldFace.Status == "rejected")
	oldReason := boolToken3328(oldFace.RejectReason != nil && *oldFace.RejectReason == faceResubmitRejectReason3328)

	var keptSecondDoc models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", secondDocBatch.ID).First(&keptSecondDoc).Error)
	secondDocPending := boolToken3328(keptSecondDoc.Status == "pending")

	var pendingReg, pendingSecondDoc int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind <> ? AND status = ?", user.ID, faceSecondDocKind3328, "pending").
		Count(&pendingReg).Error)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", user.ID, faceSecondDocKind3328, "pending").
		Count(&pendingSecondDoc).Error)

	fmt.Printf("#3328 R3_OLD_REG_REJECTED=%d\n", oldRejected)
	fmt.Printf("#3328 R3_OLD_REG_REASON=%d\n", oldReason)
	fmt.Printf("#3328 R3_SECOND_DOC_STILL_PENDING=%d\n", secondDocPending)
	fmt.Printf("#3328 R3_PENDING_REG_COUNT=%d\n", pendingReg)
	fmt.Printf("#3328 R3_PENDING_SECOND_DOC_COUNT=%d\n", pendingSecondDoc)

	require.Equal(t, 1, oldRejected, "旧人脸批次必须 rejected")
	require.Equal(t, 1, oldReason, "旧人脸批次 reason 必须是「已重新提交」")
	require.Equal(t, 1, secondDocPending, "重提人脸不得驳回 second_doc 批次")
	require.EqualValues(t, 1, pendingReg, "人脸 pending 只保留最新 1 条")
	require.EqualValues(t, 1, pendingSecondDoc, "second_doc pending 保持 1 条")
}

// R4：人脸审结（approve）后不得重复造 second_doc 批次。
func TestFaceApproveNoDuplicateSecondDoc3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user, _ := seedSecondDocUser3328(t, db)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).
		Update("id_photo_other", faceCaptureTestSecondDocPhoto3328).Error)
	faceBatch := seedFaceBatch3328(t, db, user.ID, faceRegistrationKindDefault3328, "pending", time.Now())
	router := faceReviewRouter(t, uuid.New().String())

	bodyJSON, _ := json.Marshal(map[string]interface{}{
		"action": "approve", "real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局",
		"id_card_address": "北京市东城区XX街道1号",
		// #3298 契约：人工审核必须显式确认姓名与身份证一致（缺失即 400）。
		"name_matches_id_card": true,
	})
	req := httptest.NewRequest("POST", "/admin/face-review/"+faceBatch.ID, strings.NewReader(string(bodyJSON)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var updated models.User
	require.NoError(t, db.Where("id = ?", user.ID).First(&updated).Error)
	faceVerified := boolToken3328(updated.FaceVerified)

	var secondDocTotal, secondDocPending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ?", user.ID, faceSecondDocKind3328).
		Count(&secondDocTotal).Error)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", user.ID, faceSecondDocKind3328, "pending").
		Count(&secondDocPending).Error)

	fmt.Printf("#3328 R4_APPROVE_HTTP=%d\n", w.Code)
	fmt.Printf("#3328 R4_FACE_VERIFIED=%d\n", faceVerified)
	fmt.Printf("#3328 R4_SECOND_DOC_TOTAL=%d\n", secondDocTotal)
	fmt.Printf("#3328 R4_SECOND_DOC_PENDING=%d\n", secondDocPending)

	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 1, faceVerified, "approve 后 face_verified=true")
	require.EqualValues(t, 1, secondDocTotal, "approve 补建幂等：不得重复造 second_doc 批次")
	require.EqualValues(t, 1, secondDocPending, "原 second_doc pending 保持")
}

// R5：helper / requeue 与 kind 级不变式一致（不再被全局 pending 阻塞）。
func TestSecondDocBatchCoexistsWithFacePending3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	// ① 已有 pending 人脸批次时，ensureSecondDocBatch 必须能建 second_doc 批次。
	coexistUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "ensure-3328", Status: "active",
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&coexistUser).Error)
	seedFaceBatch3328(t, db, coexistUser.ID, faceRegistrationKindDefault3328, "pending", time.Now())

	ensureSecondDocBatch(db, coexistUser.ID)
	var afterEnsure int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", coexistUser.ID, faceSecondDocKind3328, "pending").
		Count(&afterEnsure).Error)
	ensureCoexists := boolToken3328(afterEnsure == 1)

	// 二次调用幂等（不得造第二条）。
	ensureSecondDocBatch(db, coexistUser.ID)
	var afterSecondEnsure int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ?", coexistUser.ID, faceSecondDocKind3328).
		Count(&afterSecondEnsure).Error)
	ensureIdempotent := boolToken3328(afterSecondEnsure == 1)

	// ② requeue：人脸 pending 的用户入队；已有 second_doc pending 的用户跳过。
	facePendingUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "requeue-face-pending-3328", Status: "active",
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&facePendingUser).Error)
	seedFaceBatch3328(t, db, facePendingUser.ID, faceRegistrationKindDefault3328, "pending", time.Now())

	openSecondDocUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "requeue-open-3328", Status: "active",
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&openSecondDocUser).Error)
	seedFaceBatch3328(t, db, openSecondDocUser.ID, faceSecondDocKind3328, "pending", time.Now())

	created, err := RequeueSecondDocBatches(false)
	require.NoError(t, err)
	requeueCreated := int64(created)
	var facePendingUserBatches, openSecondDocUserBatches int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ?", facePendingUser.ID, faceSecondDocKind3328).
		Count(&facePendingUserBatches).Error)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ?", openSecondDocUser.ID, faceSecondDocKind3328).
		Count(&openSecondDocUserBatches).Error)
	openSkipped := boolToken3328(openSecondDocUserBatches == 1)

	fmt.Printf("#3328 R5_ENSURE_COEXISTS=%d\n", ensureCoexists)
	fmt.Printf("#3328 R5_ENSURE_IDEMPOTENT=%d\n", ensureIdempotent)
	fmt.Printf("#3328 R5_REQUEUE_CREATED=%d\n", requeueCreated)
	fmt.Printf("#3328 R5_REQUEUE_OPEN_SKIPPED=%d\n", openSkipped)

	require.Equal(t, 1, ensureCoexists, "helper 不得再被全局 pending 阻塞")
	require.Equal(t, 1, ensureIdempotent, "helper 必须幂等")
	require.EqualValues(t, 1, requeueCreated, "人脸 pending 用户必须被入队（阻断用户不再跳过）")
	require.EqualValues(t, 1, facePendingUserBatches, "被入队的用户恰好 1 条 second_doc 批次")
	require.Equal(t, 1, openSkipped, "已有 second_doc pending 的用户不得重复造批")
}

// R6：人脸批次待审时上传第二证件不再撞唯一索引（存量 500 回归）。
func TestUploadSecondDocWhileFacePending3328(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_front": "/uploads/media/front-3328.jpg",
		"id_photo_back":  "/uploads/media/back-3328.jpg",
	}).Error)
	seedFaceBatch3328(t, db, userID, faceRegistrationKindDefault3328, "pending", time.Now())

	actor := testutil.MakeCustomer(tenantID, userID)
	router := idPhotoRouter(actor)

	body, ctype := uploadForm("other")
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	code := 0
	if v, ok := resp["code"].(float64); ok {
		code = int(v)
	}
	var secondDocPending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, faceSecondDocKind3328, "pending").
		Count(&secondDocPending).Error)
	errorHits := 0
	if strings.Contains(w.Body.String(), "50004") {
		errorHits = 1
	}

	fmt.Printf("#3328 R6_UPLOAD_HTTP=%d\n", w.Code)
	fmt.Printf("#3328 R6_UPLOAD_CODE=%d\n", code)
	fmt.Printf("#3328 R6_SECOND_DOC_PENDING=%d\n", secondDocPending)
	fmt.Printf("#3328 R6_ERROR_50004=%d\n", errorHits)

	require.Equal(t, http.StatusOK, w.Code, "有人脸 pending 时上传第二证件不得 500: %s", w.Body.String())
	require.Equal(t, 20000, code)
	require.EqualValues(t, 1, secondDocPending)
	require.Equal(t, 0, errorHits, "响应不得含 50004（旧索引唯一键冲突）")
}

// boolToken3328 把布尔判定转成合同 token 的 0/1。
func boolToken3328(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
