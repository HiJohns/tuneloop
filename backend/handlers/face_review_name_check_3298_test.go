package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

// #3298: 实名认证人工审核必须显式确认「姓名与身份证一致」+ 结构化驳回类型
// + 审计/历史可追溯。
//
// 本文件是 R1/R2/R3 的运行期证据来源（scripts/verify-3298.sh r1|r2|r3）：
// 每个被测形态都打印 `TOKEN=<int>`，runner 只从日志计数取值（合同 token 的唯一源
// 是 docs/evidence/3298/plan.md 的 `## Evidence Contract`）。

func tokenBool(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

// historyResp 解析 GET /admin/face-review/history 的响应体。
type historyResp3298 struct {
	Code int `json:"code"`
	Data struct {
		List []struct {
			BatchID         string `json:"batch_id"`
			Result          string `json:"result"`
			RejectReason    string `json:"reject_reason"`
			RejectCode      string `json:"reject_code"`
			NameChecked     bool   `json:"name_checked"`
			NameCheckedAt   string `json:"name_checked_at"`
			NameConsistency string `json:"name_consistency"`
			ReviewedBy      string `json:"reviewed_by"`
		} `json:"list"`
		Total int `json:"total"`
	} `json:"data"`
}

// TestFaceReviewNameCheck_ApproveRequiresConfirm_3298: 已采录/未采录两条分支都必须显式
// 确认姓名一致；缺失/显式 false → 400；true → 200 且审计含结论+时间；批次 reviewed_by 落库。
func TestFaceReviewNameCheck_ApproveRequiresConfirm_3298(t *testing.T) {
	// --- 已有采录（real_name/id_card_no 由用户详情维护） ---
	collectedUser, collectedBatch, db := setupReviewUserCollected(t)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, collectedBatch, map[string]interface{}{"action": "approve"})
	missingCollected := tokenBool(w.Code == http.StatusBadRequest)
	t.Logf("R1_MISSING_CONFIRM_COLLECTED_400=%d", missingCollected)
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "name_matches_id_card must be true")

	w = postReview(t, router, collectedBatch, map[string]interface{}{
		"action": "approve", "name_matches_id_card": false,
	})
	falseConfirm := tokenBool(w.Code == http.StatusBadRequest)
	t.Logf("R1_FALSE_CONFIRM_400=%d", falseConfirm)
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())

	w = postReview(t, router, collectedBatch, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	t.Logf("R1_CONFIRMED_APPROVED=%d", tokenBool(w.Code == http.StatusOK))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var approved models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", collectedBatch).First(&approved).Error)
	t.Logf("R1_BATCH_REVIEWED_BY_SET=%d", tokenBool(approved.Status == "approved" &&
		approved.ReviewedBy != nil && *approved.ReviewedBy != ""))
	assert.Equal(t, "approved", approved.Status)

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", collectedUser).
		First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	matched := tokenBool(snap["name_consistency"] == "matched")
	checked := tokenBool(snap["name_checked"] == true)
	atRaw, _ := snap["name_checked_at"].(string)
	_, atErr := time.Parse(time.RFC3339, atRaw)
	checkedAt := tokenBool(checked == 1 && atErr == nil)
	t.Logf("R1_AUDIT_NAME_CONSISTENCY_MATCHED=%d", matched)
	t.Logf("R1_AUDIT_NAME_CHECKED_AT_SET=%d", checkedAt)
	assert.Equal(t, 1, matched, "审计必须记录一致性结论")
	assert.Equal(t, 1, checkedAt, "审计必须记录确认时间（RFC3339）")

	// --- 未采录（员工按证件照抄录 5 项） ---
	_, uncollectedBatch, _ := setupReviewUser(t)
	w = postReview(t, router, uncollectedBatch, map[string]interface{}{
		"action": "approve", "real_name": "赵六", "id_card_no": "110101199004041234",
		"id_card_expire": "2036-04-04", "id_card_authority": "北京市公安局",
		"id_card_address": "北京市海淀区XX路4号",
	})
	t.Logf("R1_MISSING_CONFIRM_UNCOLLECTED_400=%d", tokenBool(w.Code == http.StatusBadRequest))
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "name_matches_id_card must be true",
		"5 项齐全但缺确认 → 必须报确认缺失（顺序：5 项在前，确认在后）")

	// 顺序锁定：5 项缺失时仍报 5 项文案（既有语义不变）。
	w = postReview(t, router, uncollectedBatch, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(),
		"real_name, id_card_no, id_card_expire, id_card_authority and id_card_address are required")
}

// TestFaceReviewNameCheck_SecondDocNoConfirm_3298: second_doc 复审批次无姓名录入对象（D1），
// 不要求 name_matches_id_card；#3162 合并后基线 = 类型/介绍信已退役，
// 该批次只复核证件照 → approve 只置认证态，不写类型、不写姓名确认。
//
// R1_SECOND_DOC_UNCHANGED 的语义因此收敛为：**在类型退役基线下，second_doc 仍可在
// 不携带任何姓名确认的情况下通过**（若强行要求确认，token 会变 0 = 判红）。
func TestFaceReviewNameCheck_SecondDocNoConfirm_3298(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "second_doc", true)
	router := faceReviewRouter(t, uuid.New().String())
	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "approve", "second_doc_type": "work", // 旧客户端字段：#3162 接受并忽略
	})
	t.Logf("R1_SECOND_DOC_UNCHANGED=%d", tokenBool(w.Code == http.StatusOK))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.IdPhotoOtherVerified, "second_doc 通过只置认证态")
	assert.Nil(t, user.IdPhotoOtherType, "#3162: 类型已退役，审核请求不得回填历史列")

	// 审计不写 name_* 键（该批次无姓名核对对象），也不写 second_doc_type（类型退役）。
	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", userID).
		First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	_, hasChecked := snap["name_checked"]
	assert.False(t, hasChecked, "second_doc 审批不写 name_checked")
	_, hasType := snap["second_doc_type"]
	assert.False(t, hasType, "#3162: 类型不再进入 audit 快照")
}

// TestFaceReviewNameCheck_RejectCodeRequired_3298: reject 必须带 5 值之一的结构化类型；
// 缺失/非法 → 400，且不落库（批次仍 pending）。
func TestFaceReviewNameCheck_RejectCodeRequired_3298(t *testing.T) {
	_, batchID, db := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reason": "照片与本人不符",
	})
	t.Logf("R2_MISSING_CODE_400=%d", tokenBool(w.Code == http.StatusBadRequest))
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "reject_code is required for reject")

	w = postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reason": "照片与本人不符", "reject_code": "name_mismatch_v2",
	})
	t.Logf("R2_INVALID_CODE_400=%d", tokenBool(w.Code == http.StatusBadRequest))
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	assert.Equal(t, "pending", batch.Status, "被拒的请求不得改变批次状态")

	// #3547 顺序翻转：缺 reject_code（无论有无 reason）先报 code 缺失；other 缺 reason 由 3547 测试覆盖。
	w = postReview(t, router, batchID, map[string]interface{}{"action": "reject"})
	require.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "reject_code is required for reject")
}

// TestFaceReviewNameCheck_RejectStructuredReason_3298: 结构化驳回 → 标签+指引文案落
// reject_reason、通知同文案、审计留 reject_code；通知标题保持既有文案。
func TestFaceReviewNameCheck_RejectStructuredReason_3298(t *testing.T) {
	userID, batchID, db := setupReviewUser(t)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "reject", "reason": "证件与本人不符", "reject_code": "name_mismatch",
	})
	t.Logf("R2_NAME_MISMATCH_REJECTED=%d", tokenBool(w.Code == http.StatusOK))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.NotNil(t, batch.RejectReason)
	reason := *batch.RejectReason
	t.Logf("R2_REASON_HAS_LABEL=%d", tokenBool(strings.Contains(reason, "姓名与身份证不一致")))
	t.Logf("R2_REASON_HAS_GUIDANCE=%d", tokenBool(strings.Contains(reason, "请重新上传本人身份证照片")))
	assert.Equal(t, "rejected", batch.Status)

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", userID, "id_verify").First(&notif).Error)
	t.Logf("R2_NOTIFY_HAS_GUIDANCE=%d", tokenBool(strings.Contains(notif.Content, "请重新上传本人身份证照片")))
	t.Logf("R2_NOTIFY_TITLE_KEPT=%d", tokenBool(notif.Title == "实名认证未通过，请重新采集"))

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", userID).
		First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snap))
	t.Logf("R2_AUDIT_REJECT_CODE=%d", tokenBool(snap["reject_code"] == "name_mismatch"))
}

// TestFaceReviewNameCheck_HistoryFields_3298: 历史返回确认结论/时间/驳回码；
// 旧格式快照（无 name_* 键）不得被推断为已确认。
func TestFaceReviewNameCheck_HistoryFields_3298(t *testing.T) {
	env, _ := newFrhEnv(t)

	code, body := frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchA, map[string]interface{}{
		"action": "approve", "real_name": "张三",
		"id_card_no": frhFullIDCard, "id_card_expire": "2030-01-01",
		"id_card_authority": "北京市公安局", "id_card_address": "北京市朝阳区",
		"name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, code, body)

	code, body = frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchR, map[string]interface{}{
		"action": "reject", "reason": "证件模糊", "reject_code": "id_photo_unclear",
	})
	require.Equal(t, http.StatusOK, code, body)

	// 旧格式快照（#3298 之前的审批）：直接写一条无 name_* / reject_code 键的 audit 行 +
	// 一个已审批批次，模拟历史数据。
	conn := getTestDB(t)
	legacyUser := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "legacy-" + uuid.NewString()[:6], Status: "active", Name: "旧记录用户",
	}
	require.NoError(t, conn.Create(&legacyUser).Error)
	legacyBatch := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: legacyUser.ID, Status: "approved",
		SubmittedAt: time.Now(), CreatedAt: time.Now(), ReviewedAt: timePtr3298(time.Now()),
	}
	require.NoError(t, conn.Create(&legacyBatch).Error)
	legacyDetails := `{"method":"manual","batch_id":"` + legacyBatch.ID + `","kind":"","result":"approved","real_name":"旧记录"}`
	require.NoError(t, conn.Create(&models.AuditLog{
		ID: uuid.New().String(), TenantID: "00000000-0000-0000-0000-000000000000",
		UserID: uuid.New().String(), Action: "face_review_approve", ResourceType: "user",
		ResourceID: legacyUser.ID, Details: &legacyDetails, CreatedAt: time.Now(),
	}).Error)

	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?page_size=50", nil)
	require.Equal(t, http.StatusOK, code, body)
	var resp historyResp3298
	require.NoError(t, json.Unmarshal([]byte(body), &resp))

	byBatch := map[string]int{}
	for i, item := range resp.Data.List {
		byBatch[item.BatchID] = i
	}
	idxApprove, okApprove := byBatch[env.batchA]
	require.True(t, okApprove, "新 approve 记录应出现在历史")
	idxReject, okReject := byBatch[env.batchR]
	require.True(t, okReject, "新 reject 记录应出现在历史")
	idxLegacy, okLegacy := byBatch[legacyBatch.ID]
	require.True(t, okLegacy, "旧格式记录应出现在历史")

	approveItem := resp.Data.List[idxApprove]
	rejectItem := resp.Data.List[idxReject]
	legacyItem := resp.Data.List[idxLegacy]

	checkedTrue := tokenBool(approveItem.NameChecked && approveItem.NameConsistency == "matched")
	_, checkedAtErr := time.Parse(time.RFC3339, approveItem.NameCheckedAt)
	checkedAtSet := tokenBool(checkedAtErr == nil)
	t.Logf("R3_HISTORY_NAME_CHECKED_TRUE=%d", checkedTrue)
	t.Logf("R3_HISTORY_NAME_CHECKED_AT_SET=%d", checkedAtSet)
	t.Logf("R3_HISTORY_CONSISTENCY_MATCHED=%d", tokenBool(approveItem.NameConsistency == "matched"))
	t.Logf("R3_HISTORY_REJECT_CODE_MATCH=%d", tokenBool(rejectItem.RejectCode == "id_photo_unclear"))
	t.Logf("R3_LEGACY_NO_NAME_CHECK=%d", tokenBool(!legacyItem.NameChecked && legacyItem.NameCheckedAt == ""))

	// 旧记录不推断：legacy 的 name_checked 必须是 false。
	assert.False(t, legacyItem.NameChecked, "旧审批不得被推断为已确认")
	assert.Empty(t, legacyItem.NameCheckedAt)
}

// TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298: reject_code 过滤命中/未命中；
// 非法过滤值 → 400（不静默返回空）。
//
// #3298 审计 Bug 1 回归：过滤必须精确到「被驳回的那一批次」。同一用户可能有多批
// 核身（驳回后重新提交），按用户过滤会把该用户后续已通过批次 / 其他驳回类型一并
// 返回。这里构造同用户混合夹具：batchR 驳回 id_expired、batchR2 通过、batchR3
// 驳回 selfie_mismatch —— 按用户过滤时 id_expired 命中 3 条（红），按批次过滤命中 1 条。
func TestFaceReviewNameCheck_HistoryRejectCodeFilter_3298(t *testing.T) {
	env, _ := newFrhEnv(t)

	code, body := frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchR, map[string]interface{}{
		"action": "reject", "reason": "证件过期", "reject_code": "id_expired",
	})
	require.Equal(t, http.StatusOK, code, body)

	// 同一用户的第二批：重新提交后审核通过（history 也包含 approved 批次）。
	conn := getTestDB(t)
	// #3876: reject purges primary media, so resubmission re-uploads front/back.
	require.NoError(t, conn.Model(&models.User{}).Where("id = ?", env.userR).Updates(map[string]interface{}{
		"id_photo_front": "id_photos/3298_front2.jpg", "id_photo_back": "id_photos/3298_back2.jpg",
	}).Error)
	batchApproved := uuid.NewString()
	require.NoError(t, conn.Create(&models.FaceCaptureBatch{
		ID: batchApproved, UserID: env.userR, Status: "pending", Kind: "registration", SubmittedAt: time.Now(),
	}).Error)
	code, body = frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+batchApproved, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, code, body)

	// 同一用户的第三批：另一种驳回类型（不得被 id_expired 过滤命中）。
	require.NoError(t, conn.Model(&models.User{}).Where("id = ?", env.userR).Updates(map[string]interface{}{
		"id_photo_front": "id_photos/3298_front3.jpg", "id_photo_back": "id_photos/3298_back3.jpg",
	}).Error)
	batchOtherCode := uuid.NewString()
	require.NoError(t, conn.Create(&models.FaceCaptureBatch{
		ID: batchOtherCode, UserID: env.userR, Status: "pending", Kind: "registration", SubmittedAt: time.Now(),
	}).Error)
	code, body = frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+batchOtherCode, map[string]interface{}{
		"action": "reject", "reason": "自拍不符", "reject_code": "selfie_mismatch",
	})
	require.Equal(t, http.StatusOK, code, body)

	var hit historyResp3298
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?reject_code=id_expired", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &hit))
	t.Logf("R3_HISTORY_FILTER_HITS=%d", len(hit.Data.List))
	assert.Equal(t, 1, len(hit.Data.List), "只返回被驳回的那一批次，不得包含同用户的已通过/其他驳回类型批次")
	assert.Equal(t, 1, hit.Data.Total)
	assert.Equal(t, env.batchR, hit.Data.List[0].BatchID)

	var miss historyResp3298
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?reject_code=name_mismatch", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &miss))
	t.Logf("R3_HISTORY_FILTER_MISS=%d", len(miss.Data.List))
	assert.Equal(t, 0, len(miss.Data.List))
	assert.Equal(t, 0, miss.Data.Total)

	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?reject_code=not_a_code", nil)
	assert.Equal(t, http.StatusBadRequest, code, body)
	assert.Contains(t, body, "reject_code is required for reject")
}

func timePtr3298(t time.Time) *time.Time { return &t }
