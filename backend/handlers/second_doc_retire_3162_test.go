package handlers

// #3162: 第二证件类型与介绍信退役 —— Go 集成/单测证据（R1–R4、R7）。
//
// 语义口径（Accepted Plan §Decision Lock）：
//   - 上传/注册/审核都接受 `second_doc_type`、`intro_letter_url`、`recommendation_letter`
//     但一律忽略（旧客户端兼容，不得 4xx）；
//   - `id_photo_other_type` / `intro_letter_url` 是历史只读列：不写、不清、不回填；
//   - 免押资格去掉「学生/教师」维度，保留实名 + 第二证件已审核；
//   - 推荐信不再作为下单前置，也不再落库。
//
// 每个断言用 `t.Logf("#3162 TOKEN=<int>")` 输出，由 scripts/verify-3162.sh 采集。

import (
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
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func emit3162(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3162 %s=%d", name, value)
}

func boolInt3162(v bool) int {
	if v {
		return 1
	}
	return 0
}

func reloadUser3162(t *testing.T, db *gorm.DB, userID string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	return u
}

func countIntroReason3162(body string) int {
	return strings.Count(body, "no_intro_letter")
}

// bodyCode3162 取响应体业务码（合同 token 口径 = 业务码，不是 HTTP status）。
func bodyCode3162(t *testing.T, w *httptest.ResponseRecorder) int {
	t.Helper()
	var resp struct {
		Code int `json:"code"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode response body: %v (%s)", err, w.Body.String())
	}
	return resp.Code
}

func containsReason3162(reasons []string, want string) bool {
	for _, r := range reasons {
		if r == want {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------
// R1 — POST /api/user/id-photo 上传契约退役
// ---------------------------------------------------------------------------

func TestSecondDocRetire3162Upload(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)
	router := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))

	// #3562: 缺类型/非法类型 → 400/40002，且零副作用（照片/类型/批次均不写）。
	w := postSecondDoc(t, router, nil)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3162(t, w))
	u := reloadUser3162(t, db, userID)
	var pendingCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").Count(&pendingCount).Error)
	emit3162(t, "UPLOAD_NO_TYPE_CODE", bodyCode3162(t, w))
	emit3162(t, "UPLOAD_NO_TYPE_DB_NULL", boolInt3162(u.IdPhotoOtherType == nil && u.IdPhotoOther == nil && pendingCount == 0))

	w = postSecondDoc(t, router, map[string]string{"second_doc_type": "bogus"})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3162(t, w))
	u = reloadUser3162(t, db, userID)
	emit3162(t, "UPLOAD_BAD_TYPE_CODE", bodyCode3162(t, w))
	emit3162(t, "UPLOAD_BAD_TYPE_DB_NULL", boolInt3162(u.IdPhotoOtherType == nil && u.IdPhotoOther == nil))

	// 合法 student（带介绍信字段也忽略）→ 200，类型落库、认证态重置、pending second_doc=1、介绍信不落库。
	w = postSecondDoc(t, router, map[string]string{
		"second_doc_type":  "student",
		"intro_letter_url": "id_photos/legacy_intro.jpg",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	noIntro := countIntroReason3162(w.Body.String())
	require.Equal(t, 20000, bodyCode3162(t, w))
	u = reloadUser3162(t, db, userID)
	require.NotNil(t, u.IdPhotoOtherType)
	require.Equal(t, "student", *u.IdPhotoOtherType)
	require.Nil(t, u.IntroLetterURL, "介绍信仍退役不落库")
	require.False(t, u.IdPhotoOtherVerified, "提交第二证件必须重置认证态")
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(0), pendingCount)
	emit3162(t, "UPLOAD_STUDENT_CODE", bodyCode3162(t, w))
	emit3162(t, "UPLOAD_TYPE_PERSISTED", boolInt3162(u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "student"))
	emit3162(t, "UPLOAD_NO_INTRO_REASON", noIntro)

	// 替换为 teacher → 类型同步更新且 pending 保持 1。
	w = postSecondDoc(t, router, map[string]string{"second_doc_type": "teacher"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	u = reloadUser3162(t, db, userID)
	require.NotNil(t, u.IdPhotoOtherType)
	require.Equal(t, "teacher", *u.IdPhotoOtherType)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(0), pendingCount)
	emit3162(t, "UPLOAD_REPLACE_TYPE", boolInt3162(*u.IdPhotoOtherType == "teacher" && pendingCount == 0))

	// 无身份证正反面 → 仍 40902（前置不得被顺手放宽）。
	_, tenantNoBase, userNoBase := setupIdPhotoTestDB(t)
	routerNoBase := idPhotoRouter(testutil.MakeCustomer(tenantNoBase, userNoBase))
	w = postSecondDoc(t, routerNoBase, map[string]string{"second_doc_type": "student"})
	emit3162(t, "UPLOAD_FRONT_BACK_MISSING", bodyCode3162(t, w))
	require.Equal(t, 40902, bodyCode3162(t, w))

	// 历史用户替换类型：类型随本次提交更新；历史只读介绍信原样保留不覆盖。
	historyUserID := seedHistoryUser3162(t, db, tenantID)
	routerHistory := idPhotoRouter(testutil.MakeCustomer(tenantID, historyUserID))
	w = postSecondDoc(t, routerHistory, map[string]string{
		"second_doc_type":  "teacher",
		"intro_letter_url": "id_photos/new_intro_should_ignore.jpg",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	h := reloadUser3162(t, db, historyUserID)
	require.NotNil(t, h.IdPhotoOtherType)
	require.Equal(t, "teacher", *h.IdPhotoOtherType)
	historyIntro := h.IntroLetterURL != nil && *h.IntroLetterURL == "id_photos/history_intro.jpg"
	emit3162(t, "UPLOAD_HISTORY_INTRO_KEPT", boolInt3162(historyIntro))
}

func seedHistoryUser3162(t *testing.T, db *gorm.DB, tenantID string) string {
	t.Helper()
	userID := uuid.New().String()
	docType := "student"
	intro := "id_photos/history_intro.jpg"
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: tenantID,
		Username: "hist-" + userID[:8], Status: "active", Role: "USER",
		IdPhotoFront: strPtr("front.jpg"), IdPhotoBack: strPtr("back.jpg"),
		IdPhotoOtherType: &docType, IntroLetterURL: &intro,
	}).Error)
	return userID
}

// ---------------------------------------------------------------------------
// R2 — 注册会话创建 / 会话上传 / 注册完成都不写类型与介绍信
// ---------------------------------------------------------------------------

func TestSecondDocRetire3162RegistrationSession(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	newUserID := "6d1e2c3a-0000-4000-8000-000000003162"
	srv := newRegisterMockServer(t, newUserID, "SecondDocRestored")
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	h := NewRegistrationSessionHandler(db)
	router := gin.New()
	router.POST("/api/auth/registration-sessions", h.CreateRegistrationSession)
	router.POST("/api/auth/registration-sessions/:id/id-photo", h.UploadSessionIDPhoto)

	postSession := func(payload map[string]interface{}) *httptest.ResponseRecorder {
		body, _ := json.Marshal(payload)
		req := httptest.NewRequest("POST", "/api/auth/registration-sessions", strings.NewReader(string(body)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}
	basePayload := func() map[string]interface{} {
		return map[string]interface{}{
			"agreed_terms":   true,
			"nickname":       "微信昵称",
			"name":           "张会员",
			"phone":          "13800133162",
			"email":          "member3162@test.com",
			"exchange_token": "exch-3162",
		}
	}

	// (a) 建会话：非法类型 / 带 id_photos.other 无类型 → 40002 零副作用。
	p := basePayload()
	p["id_photo_other_type"] = "bogus"
	w := postSession(p)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3162(t, w))
	emit3162(t, "SESSION_CREATE_BAD_TYPE_CODE", bodyCode3162(t, w))

	p = basePayload()
	p["id_photos"] = map[string]string{"other": "id_photos/pending_other.jpg"}
	w = postSession(p)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3162(t, w))
	emit3162(t, "SESSION_CREATE_NO_TYPE_CODE", bodyCode3162(t, w))

	var sessionCount int64
	require.NoError(t, db.Model(&models.RegistrationSession{}).Count(&sessionCount).Error)
	require.Equal(t, int64(0), sessionCount, "invalid session creation must have zero side effects")

	// (b) 合法类型 → 20000 且 form_data 落类型。
	p = basePayload()
	p["id_photo_other_type"] = "student"
	w = postSession(p)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	emit3162(t, "SESSION_CREATE_TYPE_CODE", bodyCode3162(t, w))
	var created struct {
		Data struct {
			SessionID string `json:"session_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &created))
	sessionID := created.Data.SessionID
	require.NotEmpty(t, sessionID)
	require.Equal(t, "student", sessionForm3162(t, db, sessionID).IdPhotoOtherType)

	// (c) 会话上传 side=other 无类型 → 40002（零副作用）。
	w = postSessionPhoto3162(t, router, sessionID, "other", nil)
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	require.Equal(t, 40002, bodyCode3162(t, w))
	emit3162(t, "SESSION_OTHER_NO_TYPE_CODE", bodyCode3162(t, w))
	require.Equal(t, "student", sessionForm3162(t, db, sessionID).IdPhotoOtherType, "no type upload must not modify form")

	// (d) 会话上传 side=other 带合法 teacher → 20000 且 form_data 更新类型。
	w = postSessionPhoto3162(t, router, sessionID, "other", map[string]string{"second_doc_type": "teacher"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	emit3162(t, "SESSION_OTHER_TYPE_CODE", bodyCode3162(t, w))

	// (e) side=intro → 20000 但不落 intro_letter_url。
	w = postSessionPhoto3162(t, router, sessionID, "intro", nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	emit3162(t, "SESSION_INTRO_SIDE_CODE", bodyCode3162(t, w))

	form := sessionForm3162(t, db, sessionID)
	emit3162(t, "SESSION_FORM_TYPE_TEACHER", boolInt3162(form.IdPhotoOtherType == "teacher"))
	emit3162(t, "SESSION_FORM_LETTER_EMPTY", boolInt3162(form.IntroLetterURL == ""))
	emit3162(t, "SESSION_INTRO_NOT_PERSISTED", boolInt3162(form.IntroLetterURL == ""))
	require.Equal(t, "teacher", form.IdPhotoOtherType)
	require.Contains(t, form.IDPhotos, "other", "其他证件照片仍必须登记")
}

func TestSecondDocRetire3162RegistrationDone(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	newUserID := "6d1e2c3a-0000-4000-8000-000000003163"
	srv := newRegisterMockServer(t, newUserID, "SecondDocRetiredDone")
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// #3562: 用户所选类型随注册完成持久化；介绍信仍退役不写。
	form := registerForm{
		Nickname:         "微信用户",
		Name:             "测试会员",
		Phone:            "13800133163",
		IdPhotoOtherType: "student",
		IntroLetterURL:   "id_photos/pending_intro.jpg",
		IDPhotos: map[string]string{
			"front": "id_photos/pending_front.jpg",
			"back":  "id_photos/pending_back.jpg",
			"other": "id_photos/pending_other.jpg",
		},
	}
	s := models.RegistrationSession{
		ID:            uuid.New().String(),
		ExchangeToken: "exch-3162-done",
		FormData:      marshalForm(form),
		Amount:        models.FromYuan(99),
		Status:        "pending",
	}
	require.NoError(t, db.Create(&s).Error)

	record := models.OrderPaymentRecord{
		ID:          uuid.New().String(),
		TenantID:    "00000000-0000-0000-0000-000000000000",
		UserID:      "someone",
		OrderType:   "membership",
		OutTradeNo:  strPtr("msess-3162-done"),
		Amount:      models.FromYuan(99),
		Type:        "payment",
		Status:      "paid",
		SessionID:   &s.ID,
		RawResponse: strPtr(`{"session_id":"` + s.ID + `","original_amount":99}`),
		CreatedAt:   time.Now(),
		UpdatedAt:   time.Now(),
	}
	require.NoError(t, applySideEffects(db, &record, time.Now()), "registration completion")

	var user models.User
	require.NoError(t, db.Where("iam_sub = ?", newUserID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType, "#3562: 注册完成必须持久化第二证件类型")
	require.Equal(t, "student", *user.IdPhotoOtherType)
	require.Nil(t, user.IntroLetterURL, "介绍信仍退役不写")
	require.NotNil(t, user.IdPhotoOther, "照片键仍必须写入（第二证件仍需人工审核）")
	var pendingCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", user.ID, "second_doc", "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(0), pendingCount)
	emit3162(t, "REGISTER_DONE_TYPE_PERSISTED", boolInt3162(user.IdPhotoOtherType != nil && *user.IdPhotoOtherType == "student"))
	emit3162(t, "REGISTER_DONE_LETTER_NULL", boolInt3162(user.IntroLetterURL == nil))
}

func sessionForm3162(t *testing.T, db *gorm.DB, sessionID string) registerForm {
	t.Helper()
	var s models.RegistrationSession
	require.NoError(t, db.Where("id = ?", sessionID).First(&s).Error)
	var form registerForm
	if s.FormData != "" {
		require.NoError(t, json.Unmarshal([]byte(s.FormData), &form))
	}
	if form.IDPhotos == nil {
		form.IDPhotos = map[string]string{}
	}
	return form
}

func postSessionPhoto3162(t *testing.T, router *gin.Engine, sessionID, side string, extra map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	body, ctype := uploadFormExtra(side, extra)
	req := httptest.NewRequest("POST", "/api/auth/registration-sessions/"+sessionID+"/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// ---------------------------------------------------------------------------
// R3 — 审核 approve 只置认证态；类型为历史只读
// ---------------------------------------------------------------------------

func TestSecondDocRetire3162Review(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "second_doc", true)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{"action": "approve"})
	emit3162(t, "REVIEW_APPROVE_NO_TYPE_CODE", bodyCode3162(t, w))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	no40912 := strings.Count(w.Body.String(), "40912")

	u := reloadUser3162(t, db, userID)
	emit3162(t, "REVIEW_VERIFIED_SET", boolInt3162(u.IdPhotoOtherVerified))
	emit3162(t, "REVIEW_TYPE_STAYS_NULL", boolInt3162(u.IdPhotoOtherType == nil))
	require.True(t, u.FaceVerified, "second-doc approve 不得触碰 face_verified")

	// 历史类型仍可读（队列只读展示）：给同一用户再投一个 pending 批次。
	// #3827: 上一次 approve 已清空 id_photo_other，需重新 seed 素材再建 pending。
	historyType := "student"
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"id_photo_other_type": historyType,
			"id_photo_other":      "id_photos/history_3162.jpg",
		}).Error)
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error)
	qreq := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue?page_size=50", nil)
	qw := httptest.NewRecorder()
	router.ServeHTTP(qw, qreq)
	require.Equal(t, http.StatusOK, qw.Code, qw.Body.String())
	var queue struct {
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(qw.Body.Bytes(), &queue))
	readBack := false
	for _, item := range queue.Data.List {
		if item["user_id"] == userID && item["id_photo_other_type"] == historyType {
			readBack = true
		}
	}
	emit3162(t, "REVIEW_LEGACY_TYPE_READ", boolInt3162(readBack))

	// 旧客户端仍传 second_doc_type：接受并忽略，历史值不被覆盖。
	userID2, batchID2, db2 := setupSecondDocFixture(t, "second_doc", true)
	oldType := "teacher"
	require.NoError(t, db2.Model(&models.User{}).Where("id = ?", userID2).
		Update("id_photo_other_type", oldType).Error)
	w = postReview(t, router, batchID2, map[string]interface{}{
		"action": "approve", "second_doc_type": "student",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	no40912 += strings.Count(w.Body.String(), "40912")
	after := reloadUser3162(t, db2, userID2)
	require.NotNil(t, after.IdPhotoOtherType)
	assert.Equal(t, oldType, *after.IdPhotoOtherType, "历史类型不得被审核请求覆盖")
	emit3162(t, "REVIEW_NO_40912", no40912)

	// 注册批次行为不变（只处理实名）。
	// #3298：注册核身 approve 必须显式确认姓名一致（与本次 #3162 合并后的基线一致）。
	regUserID, regBatchID, regDB := setupSecondDocFixture(t, "registration", false)
	w = postReview(t, router, regBatchID, map[string]interface{}{
		"action": "approve", "real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局", "id_card_address": "北京市",
		"name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	regUser := reloadUser3162(t, regDB, regUserID)
	unchanged := regUser.FaceVerified && !regUser.IdPhotoOtherVerified && regUser.IdPhotoOtherType == nil
	emit3162(t, "REVIEW_REGISTRATION_UNCHANGED", boolInt3162(unchanged))
}

// ---------------------------------------------------------------------------
// R4 — 免押资格去掉「学生/教师」维度
// ---------------------------------------------------------------------------

func TestSecondDocRetire3162Waiver(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3162a1b2c3d4")

	workUser := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, strPtr1867("work"), true, 700)
	work := EvaluateDepositWaiverEligibility(db, workUser)
	emit3162(t, "WAIVER_WORK_TYPE_ELIGIBLE", boolInt3162(work.Eligible))

	// 历史列可为空：nil 类型同样合格。
	iamSub := uuid.New().String()
	nilUser := seed1867User(t, db, tenantID, orgID, iamSub, true, nil, true, 700)
	nilResult := EvaluateDepositWaiverEligibility(db, nilUser)
	emit3162(t, "WAIVER_NIL_TYPE_ELIGIBLE", boolInt3162(nilResult.Eligible))

	studentReason := 0
	for _, reasons := range [][]string{work.Reasons, nilResult.Reasons} {
		for _, r := range reasons {
			if r == "identity_not_student_or_teacher" {
				studentReason++
			}
		}
	}
	emit3162(t, "WAIVER_STUDENT_REASON_COUNT", studentReason)

	faceUser := seed1867User(t, db, tenantID, orgID, uuid.New().String(), false, nil, true, 700)
	face := EvaluateDepositWaiverEligibility(db, faceUser)
	emit3162(t, "WAIVER_FACE_REQUIRED", boolInt3162(containsReason3162(face.Reasons, "face_not_verified")))

	docUser := seed1867User(t, db, tenantID, orgID, uuid.New().String(), true, nil, false, 700)
	doc := EvaluateDepositWaiverEligibility(db, docUser)
	emit3162(t, "WAIVER_SECOND_DOC_REQUIRED", boolInt3162(containsReason3162(doc.Reasons, "second_doc_not_verified")))

	// 端点集成：work 类型合格用户 → 20000 且 eligible。
	router := newCustomerOrderRouter(NewUserRentalHandler(), iamSub)
	req := httptest.NewRequest(http.MethodGet, "/api/user/deposit-waiver/eligibility", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Eligible bool     `json:"eligible"`
			Reasons  []string `json:"reasons"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	emit3162(t, "WAIVER_ENDPOINT_CODE", resp.Code)
	require.True(t, resp.Data.Eligible, "work 类型 + 已认证 + 信用分达标必须合格")
	require.NotContains(t, resp.Data.Reasons, "identity_not_student_or_teacher")

	_, msg, _ := checkDepositWaiverEligibility(db, docUser)
	noStudentTeacher := !strings.Contains(msg, "学生") && !strings.Contains(msg, "教师")
	emit3162(t, "WAIVER_MSG_NO_STUDENT_TEACHER", boolInt3162(noStudentTeacher))
}

// ---------------------------------------------------------------------------
// R7 — 推荐信退役（下单不再要求/落库）
// ---------------------------------------------------------------------------

func TestSecondDocRetire3162Letter(t *testing.T) {
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3162b2c3d4e5")

	// 每个用例独立乐器（避免档期重叠校验干扰），SN 唯一。
	seedInstrument3162 := func(sn string) string {
		instID := uuid.New().String()
		full := models.FromYuan(500)
		reduced := models.FromYuan(200)
		require.NoError(t, db.Create(&models.Instrument{
			ID: instID, TenantID: tenantID, OrgID: &orgID,
			SN: sn, StockStatus: "available",
			Deposit: &full, DepositReduced: &reduced,
			Pricing: `[{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 300.0, "deposit": 500.0}]`,
		}).Error)
		return instID
	}

	newEligibleUser := func(sn string) (string, []string, *gin.Engine) {
		sub := uuid.New().String()
		userID := seed1867User(t, db, tenantID, orgID, sub, true, nil, true, 700)
		g1, g2 := uuid.New().String(), uuid.New().String()
		require.NoError(t, db.Create(&models.Guarantor{ID: g1, UserID: userID, Name: "G1", Phone: "13800000101"}).Error)
		require.NoError(t, db.Create(&models.Guarantor{ID: g2, UserID: userID, Name: "G2", Phone: "13800000102"}).Error)
		return seedInstrument3162(sn), []string{g1, g2}, newCustomerOrderRouter(handler, sub)
	}

	// (a) 内部差额档：无推荐信仍可下单。
	instA, gA, routerA := newEligibleUser("3162-INST-A")
	httpCode, bizCode, data := post1867JSON(t, routerA, "/api/user/orders", map[string]interface{}{
		"instrument_id": instA, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier": "reduced", "guarantor_ids": gA,
	})
	require.Equal(t, http.StatusCreated, httpCode, "create order: %v %v", bizCode, data)
	emit3162(t, "ORDER_REDUCED_NO_LETTER_CODE", bizCode)
	var orderA models.Order
	require.NoError(t, db.Where("id = ?", data["order_id"]).First(&orderA).Error)
	emit3162(t, "ORDER_LETTER_NOT_STORED", boolInt3162(orderA.RecommendationLetter == ""))

	// (b) 旧客户端仍传推荐信：接受并忽略（不落库）。
	instB, gB, routerB := newEligibleUser("3162-INST-B")
	httpCode, bizCode, data = post1867JSON(t, routerB, "/api/user/orders", map[string]interface{}{
		"instrument_id": instB, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier":          "reduced",
		"guarantor_ids":         gB,
		"recommendation_letter": "/uploads/legacy-letter.jpg",
	})
	require.Equal(t, http.StatusCreated, httpCode, "create order with legacy letter: %v %v", bizCode, data)
	emit3162(t, "ORDER_LETTER_FIELD_IGNORED", bizCode)
	var orderB models.Order
	require.NoError(t, db.Where("id = ?", data["order_id"]).First(&orderB).Error)
	require.Equal(t, "", orderB.RecommendationLetter, "推荐信不再落库")

	// (c) 负例：删推荐信前置不得连带放宽担保人校验。
	instC, _, routerC := newEligibleUser("3162-INST-C")
	_, bizCode, _ = post1867JSON(t, routerC, "/api/user/orders", map[string]interface{}{
		"instrument_id": instC, "start_date": "2026-09-15", "end_date": "2026-09-20",
		"deposit_tier": "reduced", "guarantor_ids": []string{},
	})
	emit3162(t, "ORDER_GUARANTORS_REQUIRED", bizCode)
}
