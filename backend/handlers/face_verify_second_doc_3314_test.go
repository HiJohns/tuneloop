package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"

	"gorm.io/gorm"
)

// #3314: 第二证件复审批次（kind=second_doc）不参与实名核身五态派生。
//
// 证据 token 由本文件的 4 个用例打印到 stdout（R1–R4），scripts/verify-3314.sh
// 只负责把 stdout 里的 token 转成合同行，不重复判定语义。

// newSecondDocUser3314 创建一个带证件照的用户（front/back 是否写入由调用方决定）。
func newSecondDocUser3314(t *testing.T, db *gorm.DB, front, back bool) *models.User {
	t.Helper()
	u := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "seconddoc-" + uuid.NewString()[:8], Status: "active",
	}
	if front {
		u.IdPhotoFront = strPtr("/uploads/media/id-front.jpg")
	}
	if back {
		u.IdPhotoBack = strPtr("/uploads/media/id-back.jpg")
	}
	require.NoError(t, db.Create(&u).Error)
	return &u
}

// newBatch3314 写入一条批次；kind 传 "" 时先建行再把 kind 置空串（模拟存量数据，
// GORM 的 default 标签会让空字符串落回 'registration'，故必须显式 UPDATE）。
func newBatch3314(t *testing.T, db *gorm.DB, userID, kind, status string, submittedAt time.Time) *models.FaceCaptureBatch {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Status: status, Kind: kind,
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	if kind == "" {
		b.Kind = "registration"
		require.NoError(t, db.Create(&b).Error)
		require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).
			Update("kind", "").Error)
		return &b
	}
	require.NoError(t, db.Create(&b).Error)
	return &b
}

func flagStat3314(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func emitToken3314(name string, value int) {
	fmt.Printf("%s=%d\n", name, value)
}

// TestDeriveIdVerifyStatus_SecondDocKind_3314 (R1): 单条派生只认人脸批次。
func TestDeriveIdVerifyStatus_SecondDocKind_3314(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	now := time.Now()

	// ① 只有 second_doc pending（Issue #3314 的真实形态）→ uploaded。
	u1 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u1.ID, "second_doc", "pending", now)

	// ② 只有 second_doc rejected → uploaded（不得派生 rejected）。
	u2 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u2.ID, "second_doc", "rejected", now)

	// ③ 人脸 pending（较新）+ second_doc pending（较旧）→ pending_review。
	// #3328：唯一不变式已收窄为「每 (user_id, kind) 至多一个 pending」
	// （索引 uq_face_capture_batches_user_kind_pending），因此「人脸待审 +
	// 第二证件待审」是真实可构造的组合，不需要再用 rejected 占位。
	u3 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u3.ID, "second_doc", "pending", now.Add(-2*time.Hour))
	newBatch3314(t, db, u3.ID, "registration", "pending", now)

	// ④ 人脸 rejected（较新）+ second_doc pending（较旧）→ rejected。
	u4 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u4.ID, "second_doc", "pending", now.Add(-2*time.Hour))
	newBatch3314(t, db, u4.ID, "registration", "rejected", now)

	// ⑤ 存量 kind='' 的 pending 批次仍按人脸批次处理 → pending_review。
	u5 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u5.ID, "", "pending", now)

	cases := []struct {
		name   string
		token  string
		user   *models.User
		expect string
	}{
		{"second_doc_pending_only", "D1_SECOND_DOC_PENDING", u1, IdVerifyStatusUploaded},
		{"second_doc_rejected_only", "D2_SECOND_DOC_REJECTED", u2, IdVerifyStatusUploaded},
		{"face_pending_wins", "D3_FACE_PENDING_WINS", u3, IdVerifyStatusPendingReview},
		{"face_rejected_wins", "D4_FACE_REJECTED_WINS", u4, IdVerifyStatusRejected},
		{"legacy_empty_kind", "D5_LEGACY_EMPTY_KIND", u5, IdVerifyStatusPendingReview},
	}
	for _, c := range cases {
		got := deriveIdVerifyStatus(db, c.user)
		ok := got == c.expect
		t.Logf("%s: got=%s expect=%s", c.name, got, c.expect)
		require.Equal(t, c.expect, got, c.name)
		emitToken3314(c.token, flagStat3314(ok))
	}
}

// TestLatestFaceBatchStatuses_3314 (R2): 批量预加载与单条派生同源（排除 second_doc）。
func TestLatestFaceBatchStatuses_3314(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	now := time.Now()

	// A：只有 second_doc pending → 映射里没有该用户。
	ua := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, ua.ID, "second_doc", "pending", now)

	// B：registration approved（旧）+ second_doc pending（新）→ 取 approved。
	ub := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, ub.ID, "registration", "approved", now.Add(-2*time.Hour))
	newBatch3314(t, db, ub.ID, "second_doc", "pending", now)

	// C：存量 kind='' pending → pending（不得被误排除）。
	uc := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, uc.ID, "", "pending", now)

	// D：registration pending（旧）+ second_doc approved（新）→ 取 pending。
	ud := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, ud.ID, "registration", "pending", now.Add(-2*time.Hour))
	newBatch3314(t, db, ud.ID, "second_doc", "approved", now)

	latest, err := latestFaceBatchStatuses(db, []string{ua.ID, ub.ID, uc.ID, ud.ID})
	require.NoError(t, err)

	_, hasA := latest[ua.ID]
	require.False(t, hasA, "A 只有 second_doc 批次，映射里不应出现")
	require.Equal(t, "approved", latest[ub.ID], "B 应取 registration approved，而不是较新的 second_doc")
	require.Equal(t, "pending", latest[uc.ID], "C 的存量空 kind 必须仍参与派生")
	require.Equal(t, "pending", latest[ud.ID], "D 应取 registration pending，而不是较新的 second_doc approved")

	emitToken3314("B1_EXCLUDE_SECOND_DOC", flagStat3314(!hasA))
	emitToken3314("B2_NEWEST_FACE_BATCH", flagStat3314(latest[ub.ID] == "approved"))
	emitToken3314("B3_LEGACY_EMPTY_INCLUDED", flagStat3314(latest[uc.ID] == "pending"))

	// B4：批量与单条逐人一致（同一语义只能有一个出口）。
	parity := true
	for _, u := range []*models.User{ua, ub, uc, ud} {
		single := deriveIdVerifyStatus(db, u)
		bulk := deriveIdVerifyStatusBulk(u, latest[u.ID])
		if single != bulk {
			parity = false
			t.Logf("parity mismatch user=%s single=%s bulk=%s", u.ID, single, bulk)
		}
	}
	require.True(t, parity, "bulk 与单条派生必须逐人一致")
	emitToken3314("B4_BULK_PARITY", flagStat3314(parity))

	// 空 userIDs 必须是空映射且不报错（列表接口的空页路径）。
	empty, err := latestFaceBatchStatuses(db, nil)
	require.NoError(t, err)
	require.Empty(t, empty)
}

// TestCheckIdentityForOrder_SecondDocPending_3314 (R3): 下单门槛的「审核中」
// 文案只由人脸批次 pending 决定。
func TestCheckIdentityForOrder_SecondDocPending_3314(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	now := time.Now()

	// ① 证件照齐 + 只有 second_doc pending → 基础文案（不是「审核中」）。
	u1 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u1.ID, "second_doc", "pending", now)

	// ② 证件照齐 + 人脸 registration pending → 「实名认证审核中」。
	u2 := newSecondDocUser3314(t, db, true, true)
	newBatch3314(t, db, u2.ID, "registration", "pending", now)

	const msgBase = "请先上传身份证照片并完成实名认证（平台审核通过后）再下单"
	const msgReview = "实名认证审核中，请等待审核通过后再下单"

	code1, msg1, reasons1 := CheckIdentityForOrder(db, u1.ID)
	require.Equal(t, BIZNeedIdentity, code1)
	require.Equal(t, msgBase, msg1)
	require.Equal(t, []string{"not_verified"}, reasons1)

	code2, msg2, reasons2 := CheckIdentityForOrder(db, u2.ID)
	require.Equal(t, BIZNeedIdentity, code2)
	require.Equal(t, msgReview, msg2)
	require.Equal(t, []string{"not_verified", "id_review_pending"}, reasons2)

	emitToken3314("G1_SECOND_DOC_ONLY_CODE", code1)
	emitToken3314("G2_SECOND_DOC_ONLY_MSG_BASE", flagStat3314(msg1 == msgBase))
	emitToken3314("G3_FACE_PENDING_MSG_REVIEW", flagStat3314(msg2 == msgReview))
}

// TestFaceCaptureStatus_SecondDocOnly_3314 (R4): GET /api/user/face-capture/status
// 的 latest_batch 只返回人脸批次。
func TestFaceCaptureStatus_SecondDocOnly_3314(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	now := time.Now()

	// ① 只有 second_doc pending → uploaded + 响应无 latest_batch。
	iamSub1 := uuid.New().String()
	u1 := models.User{
		ID: uuid.New().String(), IAMSub: iamSub1,
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "seconddoc-status-" + uuid.NewString()[:8], Status: "active",
		IdPhotoFront: strPtr("/uploads/media/id-front.jpg"),
		IdPhotoBack:  strPtr("/uploads/media/id-back.jpg"),
	}
	require.NoError(t, db.Create(&u1).Error)
	newBatch3314(t, db, u1.ID, "second_doc", "pending", now)

	// ② 人脸 registration pending → pending_review + latest_batch.status=pending。
	iamSub2 := uuid.New().String()
	u2 := models.User{
		ID: uuid.New().String(), IAMSub: iamSub2,
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "facepending-status-" + uuid.NewString()[:8], Status: "active",
		IdPhotoFront: strPtr("/uploads/media/id-front.jpg"),
		IdPhotoBack:  strPtr("/uploads/media/id-back.jpg"),
	}
	require.NoError(t, db.Create(&u2).Error)
	newBatch3314(t, db, u2.ID, "registration", "pending", now)

	type statusResp struct {
		Code int `json:"code"`
		Data struct {
			IdVerifyStatus string          `json:"id_verify_status"`
			LatestBatch    json.RawMessage `json:"latest_batch"`
		} `json:"data"`
	}
	callStatus := func(t *testing.T, iamSub string) statusResp {
		t.Helper()
		router := faceCaptureRouter(t, iamSub)
		req := httptest.NewRequest("GET", "/user/face-capture/status", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp statusResp
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp
	}

	resp1 := callStatus(t, iamSub1)
	require.Equal(t, IdVerifyStatusUploaded, resp1.Data.IdVerifyStatus)
	require.Empty(t, resp1.Data.LatestBatch, "只有 second_doc 批次时不应返回 latest_batch")

	resp2 := callStatus(t, iamSub2)
	require.Equal(t, IdVerifyStatusPendingReview, resp2.Data.IdVerifyStatus)
	var batch struct {
		Status string `json:"status"`
	}
	require.NoError(t, json.Unmarshal(resp2.Data.LatestBatch, &batch))
	require.Equal(t, "pending", batch.Status)

	emitToken3314("S1_SECOND_DOC_ONLY_STATUS", flagStat3314(resp1.Data.IdVerifyStatus == IdVerifyStatusUploaded))
	emitToken3314("S2_SECOND_DOC_ONLY_NO_BATCH", flagStat3314(len(resp1.Data.LatestBatch) == 0))
	emitToken3314("S3_FACE_PENDING_STATUS", flagStat3314(resp2.Data.IdVerifyStatus == IdVerifyStatusPendingReview))
	emitToken3314("S4_FACE_PENDING_BATCH_PRESENT", flagStat3314(len(resp2.Data.LatestBatch) > 0 && batch.Status == "pending"))
}
