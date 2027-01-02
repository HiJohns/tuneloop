package handlers

// #3562: 恢复第二证件类型选择 —— Go handler 集成/单元证据（R1/R2）。
// R1: 上传 / 注册会话 / 注册完成强制类型并持久化（缺类型/非法类型 40002 零副作用）。
// R2: /users/me 读写、已认证锁、审核队列展示、快照记录类型、历史空类型只读兼容。

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func emit3562(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3562 %s=%d", name, v)
}

func bodyCode3562(t *testing.T, w *httptest.ResponseRecorder) int {
	t.Helper()
	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp.Code
}

func postReview3562(t *testing.T, router *gin.Engine, batchID string, body map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	return postReviewCompat3876(t, router, batchID, body)
}

func faceReviewRouter3562(operatorID string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.GET("/api/admin/face-review/queue", h.Queue)
	router.POST("/api/admin/face-review/:batchId/open", h.OpenSession)
	router.POST("/api/admin/face-review/:batchId", h.Review)
	router.GET("/api/admin/face-review/history", h.History)
	return router
}

func TestSecondDocType3562UploadAndRegistration(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)
	uploadRouter := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))

	countPending := func(t *testing.T, uid string) int64 {
		t.Helper()
		var n int64
		require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND kind = ? AND status = ?", uid, "second_doc", "pending").Count(&n).Error)
		return n
	}
	reload := func(t *testing.T, uid string) models.User {
		t.Helper()
		var u models.User
		require.NoError(t, db.Where("id = ?", uid).First(&u).Error)
		return u
	}

	// 缺类型 → 400/40002，零副作用。
	w := postSecondDoc(t, uploadRouter, nil)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3562(t, w))
	u := reload(t, userID)
	missingRejected := u.IdPhotoOther == nil && u.IdPhotoOtherType == nil && countPending(t, userID) == 0
	emit3562(t, "R1_MISSING_TYPE_REJECTED", missingRejected)
	require.True(t, missingRejected)

	// 非法类型 → 400/40002，零副作用。
	w = postSecondDoc(t, uploadRouter, map[string]string{"second_doc_type": "bogus"})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3562(t, w))
	u = reload(t, userID)
	invalidRejected := u.IdPhotoOther == nil && u.IdPhotoOtherType == nil && countPending(t, userID) == 0
	emit3562(t, "R1_INVALID_TYPE_REJECTED", invalidRejected)
	require.True(t, invalidRejected)

	// 合法 student（介绍信字段仍忽略）→ 类型/照片落库、认证态重置、pending=1。
	w = postSecondDoc(t, uploadRouter, map[string]string{
		"second_doc_type":  "student",
		"intro_letter_url": "id_photos/legacy_intro_3562.jpg",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	u = reload(t, userID)
	uploadPersisted := u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "student" &&
		u.IdPhotoOther != nil && !u.IdPhotoOtherVerified && countPending(t, userID) == 0
	emit3562(t, "R1_UPLOAD_TYPE_PERSISTED", uploadPersisted)
	require.True(t, uploadPersisted)
	introRetired := u.IntroLetterURL == nil

	// 替换 teacher → 类型更新，pending 保持 1。
	w = postSecondDoc(t, uploadRouter, map[string]string{"second_doc_type": "teacher"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	u = reload(t, userID)
	replaceUpdated := u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "teacher" && countPending(t, userID) == 0
	emit3562(t, "R1_REPLACE_TYPE_UPDATED", replaceUpdated)
	require.True(t, replaceUpdated)

	// 缺身份证正反面 → 仍 40902。
	_, tenantGate, userGate := setupIdPhotoTestDB(t)
	gateRouter := idPhotoRouter(testutil.MakeCustomer(tenantGate, userGate))
	w = postSecondDoc(t, gateRouter, map[string]string{"second_doc_type": "student"})
	frontBackGate := w.Code == http.StatusForbidden && bodyCode3562(t, w) == 40902
	emit3562(t, "R1_FRONT_BACK_GATE_KEPT", frontBackGate)
	require.True(t, frontBackGate, w.Body.String())

	// 注册会话创建/上传/完成链路。
	newUserID := "6d1e2c3a-0000-4000-8000-000000003562"
	srv := newRegisterMockServer(t, newUserID, "SecondDoc3562")
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	rs := NewRegistrationSessionHandler(db)
	regRouter := gin.New()
	regRouter.POST("/api/auth/registration-sessions", rs.CreateRegistrationSession)
	regRouter.POST("/api/auth/registration-sessions/:id/id-photo", rs.UploadSessionIDPhoto)
	createSession := func(payload map[string]interface{}) *httptest.ResponseRecorder {
		body, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPost, "/api/auth/registration-sessions", strings.NewReader(string(body)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		regRouter.ServeHTTP(w, req)
		return w
	}
	base := func() map[string]interface{} {
		return map[string]interface{}{
			"agreed_terms":   true,
			"nickname":       "微信昵称",
			"name":           "张会员",
			"phone":          "13800133562",
			"email":          "member3562@test.com",
			"exchange_token": "exch-3562",
		}
	}
	p := base()
	p["id_photo_other_type"] = "bogus"
	w = createSession(p)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3562(t, w))
	p = base()
	p["id_photos"] = map[string]string{"other": "id_photos/pending_other.jpg"}
	w = createSession(p)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3562(t, w))

	p = base()
	p["id_photo_other_type"] = "student"
	w = createSession(p)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var created struct {
		Data struct {
			SessionID string `json:"session_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &created))
	sid := created.Data.SessionID
	require.NotEmpty(t, sid)
	sessionTypeOK := sessionForm3162(t, db, sid).IdPhotoOtherType == "student"

	// 会话上传 side=other 无类型 → 40002；带 teacher → 200 并写 form_data。
	w = postSessionPhoto3162(t, regRouter, sid, "other", nil)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3562(t, w))
	require.Equal(t, "student", sessionForm3162(t, db, sid).IdPhotoOtherType)
	w = postSessionPhoto3162(t, regRouter, sid, "other", map[string]string{"second_doc_type": "teacher"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	sessionTypeOK = sessionTypeOK && sessionForm3162(t, db, sid).IdPhotoOtherType == "teacher"
	// side=intro 仍接受但不落介绍信。
	w = postSessionPhoto3162(t, regRouter, sid, "intro", nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	introRetired = introRetired && sessionForm3162(t, db, sid).IntroLetterURL == ""
	emit3562(t, "R1_SESSION_TYPE_PERSISTED", sessionTypeOK)

	// 注册完成（legacy applySideEffects）：类型随第二证件照落 users.id_photo_other_type。
	doneIAMID := "6d1e2c3a-0000-4000-8000-000000003563"
	srvDone := newRegisterMockServer(t, doneIAMID, "SecondDoc3562Done")
	defer srvDone.Close()
	services.SetIAMInternalURLForTesting(srvDone.URL)
	doneForm := registerForm{
		Nickname:         "微信用户",
		Name:             "测试会员",
		Phone:            "13800133563",
		IdPhotoOtherType: "student",
		IntroLetterURL:   "id_photos/pending_intro_3562.jpg",
		IDPhotos: map[string]string{
			"front": "id_photos/pending_front_3562.jpg",
			"back":  "id_photos/pending_back_3562.jpg",
			"other": "id_photos/pending_other_3562.jpg",
		},
	}
	s := models.RegistrationSession{
		ID:            uuid.New().String(),
		ExchangeToken: "exch-3562-done",
		FormData:      marshalForm(doneForm),
		Amount:        models.FromYuan(99),
		Status:        "pending",
	}
	require.NoError(t, db.Create(&s).Error)
	record := models.OrderPaymentRecord{
		ID:          uuid.New().String(),
		TenantID:    "00000000-0000-0000-0000-000000000000",
		UserID:      "someone",
		OrderType:   "membership",
		OutTradeNo:  strPtr("msess-3562-done"),
		Amount:      models.FromYuan(99),
		Type:        "payment",
		Status:      "paid",
		SessionID:   &s.ID,
		RawResponse: strPtr(`{"session_id":"` + s.ID + `","original_amount":99}`),
		CreatedAt:   time.Now(),
		UpdatedAt:   time.Now(),
	}
	require.NoError(t, applySideEffects(db, &record, time.Now()), "legacy registration completion")
	var doneUser models.User
	require.NoError(t, db.Where("iam_sub = ?", doneIAMID).First(&doneUser).Error)
	registerDoneOK := doneUser.IdPhotoOtherType != nil && *doneUser.IdPhotoOtherType == "student" &&
		doneUser.IdPhotoOther != nil && countPending(t, doneUser.ID) == 0
	emit3562(t, "R1_REGISTER_DONE_TYPE_PERSISTED", registerDoneOK)
	require.True(t, registerDoneOK)
	introRetired = introRetired && doneUser.IntroLetterURL == nil
	emit3562(t, "R1_INTRO_LETTER_STILL_RETIRED", introRetired)
	require.True(t, introRetired)
}

func TestSecondDocType3562UsersMeAndReview(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg", "face_verified": true}).Error)

	// IAM mock for PUT /api/users/me.
	srv := newRegisterMockServer(t, userID, "SecondDoc3562Me")
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	uploadRouter := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))
	w := postSecondDoc(t, uploadRouter, map[string]string{"second_doc_type": "student"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	meRouter := gin.New()
	meRouter.Use(func(c *gin.Context) {
		ctx := testutil.MakeCustomer(tenantID, userID).InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &UserStaffHandler{}
	meRouter.GET("/api/users/me", h.GetCurrentUser)
	meRouter.PUT("/api/users/me", h.UpdateCurrentUser)

	getMe := func() map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
		w := httptest.NewRecorder()
		meRouter.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int                    `json:"code"`
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data
	}
	putMe := func(body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader([]byte(body)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		meRouter.ServeHTTP(w, req)
		return w
	}
	reload := func(uid string) models.User {
		var u models.User
		require.NoError(t, db.Where("id = ?", uid).First(&u).Error)
		return u
	}

	me := getMe()
	emit3562(t, "R2_USERS_ME_TYPE", me["id_photo_other_type"] == "student")

	// PUT 合法更新 work → 200，落库并回显。
	w = putMe(`{"id_photo_other_type":"work"}`)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var putResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &putResp))
	u := reload(userID)
	putValid := putResp.Code == 20000 && putResp.Data["id_photo_other_type"] == "work" &&
		u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "work"
	emit3562(t, "R2_PUT_TYPE_VALID", putValid)
	require.True(t, putValid)

	// PUT 非法 → 400/40002 且不写库。
	w = putMe(`{"id_photo_other_type":"bad"}`)
	putInvalid := w.Code == http.StatusBadRequest && bodyCode3562(t, w) == 40002 &&
		reload(userID).IdPhotoOtherType != nil && *reload(userID).IdPhotoOtherType == "work"
	emit3562(t, "R2_PUT_TYPE_INVALID_400", putInvalid)
	require.True(t, putInvalid, w.Body.String())

	// 已有第二证件照时清空类型 → 400/40002。
	w = putMe(`{"id_photo_other_type":""}`)
	putClear := w.Code == http.StatusBadRequest && bodyCode3562(t, w) == 40002 &&
		reload(userID).IdPhotoOtherType != nil && *reload(userID).IdPhotoOtherType == "work"
	emit3562(t, "R2_PUT_CLEAR_BLOCKED", putClear)
	require.True(t, putClear, w.Body.String())

	// 已认证改类型 → 409/40903 且原值不变。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Update("id_photo_other_verified", true).Error)
	w = putMe(`{"id_photo_other_type":"teacher"}`)
	putLocked := w.Code == http.StatusConflict && bodyCode3562(t, w) == 40903 &&
		reload(userID).IdPhotoOtherType != nil && *reload(userID).IdPhotoOtherType == "work"
	emit3562(t, "R2_PUT_VERIFIED_LOCKED", putLocked)
	require.True(t, putLocked, w.Body.String())

	operatorID := uuid.New().String()
	frRouter := faceReviewRouter3562(operatorID)

	// 队列展示 second_doc 条目返回用户类型 work。
	req := httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page_size=50&user_id="+userID, nil)
	qw := httptest.NewRecorder()
	frRouter.ServeHTTP(qw, req)
	require.Equal(t, http.StatusOK, qw.Code, qw.Body.String())
	var queue struct {
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(qw.Body.Bytes(), &queue))
	var batchID string
	queueShown := false
	for _, item := range queue.Data.List {
		if item["user_id"] == userID && item["kind"] == "second_doc" {
			batchID, _ = item["batch_id"].(string)
			queueShown = item["id_photo_other_type"] == "work"
		}
	}
	require.NotEmpty(t, batchID, "pending second_doc batch must be queued")
	emit3562(t, "R2_QUEUE_TYPE_SHOWN", queueShown)
	require.True(t, queueShown)

	// approve 不带请求类型 → 200，只置认证态、不改 face_verified、快照记录 second_doc_type=work。
	beforeApprove := reload(userID)
	otherKey3562 := ""
	if beforeApprove.IdPhotoOther != nil {
		otherKey3562 = *beforeApprove.IdPhotoOther
	}
	require.NotEmpty(t, otherKey3562)
	w = postReview3562(t, frRouter, batchID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	u = reload(userID)
	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", userID).
		Order("created_at DESC").First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	_, hasOldSnapshotPhoto := snap["second_doc_photo"]
	purgeSnap, _ := snap["media_purge"].(map[string]interface{})
	purgeHasIDPhotoRef := false
	if list, ok := purgeSnap["media"].([]interface{}); ok {
		for _, entry := range list {
			m, _ := entry.(map[string]interface{})
			if m["key_ref"] == services.IdentityMediaPurgeKeyRef(otherKey3562) {
				purgeHasIDPhotoRef = true
			}
		}
	}
	archiveSnap, _ := snap["media_archive"].(map[string]interface{})
	archiveList, _ := archiveSnap["media"].([]interface{})
	snapshotOK := u.IdPhotoOtherVerified && u.FaceVerified &&
		snap["second_doc_type"] == "work" && !hasOldSnapshotPhoto && !purgeHasIDPhotoRef &&
		len(archiveList) == 0 && u.IdPhotoOther != nil && *u.IdPhotoOther == otherKey3562
	snapshotOK = snapshotOK && !strings.Contains(*audit.Details, otherKey3562)
	emit3562(t, "R2_SNAPSHOT_TYPE_RECORDED", snapshotOK)
	require.True(t, snapshotOK)

	// 旧客户端传 second_doc_type：接受但忽略，不覆盖用户类型。
	// #3827: 上一次 approve 已清空 id_photo_other，重提流程需重新上传再建 pending 批次。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"id_photo_other":          "id_photos/resubmit_3562.jpg",
			"id_photo_other_verified": false,
		}).Error)
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error)
	req = httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page_size=50&user_id="+userID, nil)
	qw = httptest.NewRecorder()
	frRouter.ServeHTTP(qw, req)
	require.NoError(t, json.Unmarshal(qw.Body.Bytes(), &queue))
	batchID = ""
	for _, item := range queue.Data.List {
		if item["user_id"] == userID && item["kind"] == "second_doc" {
			batchID, _ = item["batch_id"].(string)
		}
	}
	require.NotEmpty(t, batchID)
	w = postReview3562(t, frRouter, batchID, map[string]interface{}{
		"action": "approve", "second_doc_type": "student",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	u = reload(userID)
	require.NotNil(t, u.IdPhotoOtherType)
	assert.Equal(t, "work", *u.IdPhotoOtherType, "审核请求 second_doc_type 不得覆盖用户类型")
	snapshotOK = u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "work" && snap["second_doc_type"] == "work"
	emit3562(t, "R2_SNAPSHOT_TYPE_RECORDED", snapshotOK)

	// 历史空类型用户：队列返回空类型、approve 仍 200 不被阻塞、快照不写 second_doc_type。
	legacyID := uuid.New().String()
	legacyOther := "id_photos/legacy_other_3562.jpg"
	legacyFront := "id_photos/legacy_front_3562.jpg"
	legacyBack := "id_photos/legacy_back_3562.jpg"
	require.NoError(t, db.Create(&models.User{
		ID: legacyID, IAMSub: legacyID, TenantID: tenantID, OrgID: tenantID,
		Username: "legacy-" + legacyID[:8], Status: "active", Role: "USER",
		IdPhotoFront: &legacyFront, IdPhotoBack: &legacyBack, FaceVerified: true,
		IdPhotoOther: &legacyOther,
	}).Error)
	legacyBatch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: legacyID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&legacyBatch).Error)

	req = httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page_size=50&user_id="+legacyID, nil)
	qw = httptest.NewRecorder()
	frRouter.ServeHTTP(qw, req)
	require.Equal(t, http.StatusOK, qw.Code, qw.Body.String())
	require.NoError(t, json.Unmarshal(qw.Body.Bytes(), &queue))
	legacyQueueEmpty := false
	for _, item := range queue.Data.List {
		if item["user_id"] == legacyID && item["kind"] == "second_doc" {
			val, ok := item["id_photo_other_type"]
			legacyQueueEmpty = ok && val == ""
		}
	}
	w = postReview3562(t, frRouter, legacyBatch.ID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	legacyUser := reload(legacyID)
	var legacyAudit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", legacyID).
		Order("created_at DESC").First(&legacyAudit).Error)
	require.NotNil(t, legacyAudit.Details)
	var legacySnap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*legacyAudit.Details), &legacySnap))
	_, hasLegacyType := legacySnap["second_doc_type"]
	legacyNotBlocked := legacyQueueEmpty && legacyUser.IdPhotoOtherVerified && !hasLegacyType
	emit3562(t, "R2_LEGACY_EMPTY_NOT_BLOCKED", legacyNotBlocked)
	require.True(t, legacyNotBlocked)

	// 审核历史返回快照中的 second_doc_type。
	req = httptest.NewRequest(http.MethodGet, "/api/admin/face-review/history?page_size=50&user_id="+userID, nil)
	hw := httptest.NewRecorder()
	frRouter.ServeHTTP(hw, req)
	require.Equal(t, http.StatusOK, hw.Code, hw.Body.String())
	var history struct {
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(hw.Body.Bytes(), &history))
	historyType := false
	for _, item := range history.Data.List {
		if item["kind"] == "second_doc" && item["second_doc_type"] == "work" {
			historyType = true
		}
	}
	emit3562(t, "R2_HISTORY_TYPE", historyType)
	require.True(t, historyType)
}
