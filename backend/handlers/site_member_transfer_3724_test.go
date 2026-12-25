package handlers

// #3724：转出申请审批结果/申请通知内容与 action_type 验收。

import (
	"net/http"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func transferNotifRows3724(t *testing.T, db *gorm.DB, ntype, userID, refID string) []models.Notification {
	t.Helper()
	var rows []models.Notification
	require.NoError(t, db.Where("type = ? AND user_id = ? AND ref_id = ?", ntype, userID, refID).
		Order("created_at ASC").Find(&rows).Error)
	return rows
}

func oneTransferNotif3724(t *testing.T, db *gorm.DB, ntype, userID, refID string) models.Notification {
	t.Helper()
	rows := transferNotifRows3724(t, db, ntype, userID, refID)
	require.Len(t, rows, 1, "expected exactly one %s notification for user=%s ref=%s", ntype, userID, refID)
	return rows[0]
}

func toInt3724(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestSiteTransferNotifyContent3724(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	_ = newTransferIAMFake3623(t)
	w := seedTransferWorld3623(t, db)
	const siteName = "卡丹萨西铁营"
	require.NoError(t, db.Model(&models.Site{}).Where("id = ?", w.site1ID).Update("name", siteName).Error)

	rAdmin := transferRouter3623(w.siteAdminActor())
	rMerchant := transferRouter3623(w.merchantAdminActor())

	// A: 单身份批准（张利，仅 site1）→ 申请/已提交/通过通知。
	targetA := w.addTarget(t, "张利", w.site1ID)
	reqA := submitTransfer3623(t, w, w.site1ID, targetA.ID)
	applyA := oneTransferNotif3724(t, db, "member_transfer_application", w.merchantAdmin.ID, reqA)
	requestedA := oneTransferNotif3724(t, db, "member_transfer_requested", targetA.ID, reqA)
	applySubjectOK := strings.Contains(applyA.Content, siteName) &&
		strings.Contains(applyA.Content, "张利") &&
		applyA.ActionType == "invite_manage" &&
		applyA.RefType == transferRefTypeRequest
	requestedSubjectOK := strings.Contains(requestedA.Content, siteName) &&
		strings.Contains(requestedA.Content, "张利") &&
		requestedA.ActionType == "info" &&
		requestedA.RefType == transferRefTypeRequest

	respApproveA := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+reqA+"/approve", "{}")
	require.Equal(t, http.StatusOK, respApproveA.Code, respApproveA.Body.String())
	approvedAAdmin := oneTransferNotif3724(t, db, "member_transfer_approved", w.siteAdmin.ID, reqA)
	approvedATarget := oneTransferNotif3724(t, db, "member_transfer_approved", targetA.ID, reqA)
	approveSingleSubjectOK := strings.Contains(approvedAAdmin.Title, "张利") &&
		strings.Contains(approvedAAdmin.Title, siteName) &&
		strings.Contains(approvedAAdmin.Content, siteName) &&
		strings.Contains(approvedAAdmin.Content, "张利") &&
		strings.Contains(approvedAAdmin.Content, "商户级开除") &&
		strings.Contains(approvedAAdmin.Content, "账号保留为顾客") &&
		strings.Contains(approvedATarget.Title, "张利") &&
		strings.Contains(approvedATarget.Title, siteName) &&
		strings.Contains(approvedATarget.Content, siteName) &&
		strings.Contains(approvedATarget.Content, "张利") &&
		strings.Contains(approvedATarget.Content, "商户级开除") &&
		strings.Contains(approvedATarget.Content, "账号保留为顾客") &&
		approvedAAdmin.ActionType == "info" &&
		approvedATarget.ActionType == "info" &&
		approvedAAdmin.RefType == transferRefTypeRequest &&
		approvedATarget.RefType == transferRefTypeRequest

	// B: 多身份批准（李四，site1+site2+merchant_members）。
	targetB := w.addTarget(t, "李四", w.site1ID, w.site2ID)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: w.merchantOrg, MerchantID: w.merchantID,
		UserID: targetB.ID, Role: "merchant_staff", Status: "active",
	}).Error)
	reqB := submitTransfer3623(t, w, w.site1ID, targetB.ID)
	respApproveB := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+reqB+"/approve", "{}")
	require.Equal(t, http.StatusOK, respApproveB.Code, respApproveB.Body.String())
	approvedBAdmin := oneTransferNotif3724(t, db, "member_transfer_approved", w.siteAdmin.ID, reqB)
	approvedBTarget := oneTransferNotif3724(t, db, "member_transfer_approved", targetB.ID, reqB)
	approveMultiSubjectOK := strings.Contains(approvedBAdmin.Title, "李四") &&
		strings.Contains(approvedBAdmin.Title, siteName) &&
		strings.Contains(approvedBAdmin.Content, siteName) &&
		strings.Contains(approvedBAdmin.Content, "李四") &&
		strings.Contains(approvedBAdmin.Content, "解除申请网点身份") &&
		strings.Contains(approvedBAdmin.Content, "其它身份保留") &&
		strings.Contains(approvedBTarget.Title, "李四") &&
		strings.Contains(approvedBTarget.Title, siteName) &&
		strings.Contains(approvedBTarget.Content, siteName) &&
		strings.Contains(approvedBTarget.Content, "李四") &&
		strings.Contains(approvedBTarget.Content, "解除申请网点身份") &&
		strings.Contains(approvedBTarget.Content, "其它身份保留") &&
		approvedBAdmin.ActionType == "info" &&
		approvedBTarget.ActionType == "info"

	// C: 拒绝（王五，仅 site1，原因「业务调整」）。
	targetC := w.addTarget(t, "王五", w.site1ID)
	reqC := submitTransfer3623(t, w, w.site1ID, targetC.ID)
	respRejectC := transferDo3623(t, rMerchant, http.MethodPost, "/admin/member-transfer-requests/"+reqC+"/reject", `{"reason":"业务调整"}`)
	require.Equal(t, http.StatusOK, respRejectC.Code, respRejectC.Body.String())
	rejectedCAdmin := oneTransferNotif3724(t, db, "member_transfer_rejected", w.siteAdmin.ID, reqC)
	rejectedCTarget := oneTransferNotif3724(t, db, "member_transfer_rejected", targetC.ID, reqC)
	rejectSubjectOK := strings.Contains(rejectedCAdmin.Title, "王五") &&
		strings.Contains(rejectedCAdmin.Title, siteName) &&
		strings.Contains(rejectedCAdmin.Content, siteName) &&
		strings.Contains(rejectedCAdmin.Content, "王五") &&
		strings.Contains(rejectedCTarget.Title, "王五") &&
		strings.Contains(rejectedCTarget.Title, siteName) &&
		strings.Contains(rejectedCTarget.Content, siteName) &&
		strings.Contains(rejectedCTarget.Content, "王五") &&
		rejectedCAdmin.ActionType == "info" &&
		rejectedCTarget.ActionType == "info"
	rejectReasonInContent := strings.Contains(rejectedCAdmin.Content, "：业务调整") &&
		strings.Contains(rejectedCTarget.Content, "：业务调整")

	// D: 组织昵称优先（赵六 → 西铁营-赵师傅，工作场景口径）。
	targetD := w.addTarget(t, "赵六", w.site1ID)
	require.NoError(t, db.Create(&models.TenantUserProfile{
		ID: uuid.NewString(), TenantID: w.merchantOrg, UserID: targetD.ID, Nickname: "西铁营-赵师傅",
	}).Error)
	reqD := submitTransfer3623(t, w, w.site1ID, targetD.ID)
	applyD := oneTransferNotif3724(t, db, "member_transfer_application", w.merchantAdmin.ID, reqD)
	requestedD := oneTransferNotif3724(t, db, "member_transfer_requested", targetD.ID, reqD)
	orgNicknameUsed := strings.Contains(applyD.Content, "西铁营-赵师傅") &&
		!strings.Contains(applyD.Content, "赵六") &&
		strings.Contains(requestedD.Content, "西铁营-赵师傅") &&
		!strings.Contains(requestedD.Content, "赵六") &&
		applyD.ActionType == "invite_manage" &&
		requestedD.ActionType == "info"

	actionOK := applyA.ActionType == "invite_manage" &&
		requestedA.ActionType == "info" &&
		approvedAAdmin.ActionType == "info" &&
		approvedATarget.ActionType == "info" &&
		approvedBAdmin.ActionType == "info" &&
		approvedBTarget.ActionType == "info" &&
		rejectedCAdmin.ActionType == "info" &&
		rejectedCTarget.ActionType == "info" &&
		requestedD.ActionType == "info"

	recipientsOK := len(transferNotifRows3724(t, db, "member_transfer_application", w.merchantAdmin.ID, reqA)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_requested", targetA.ID, reqA)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_approved", w.siteAdmin.ID, reqA)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_approved", targetA.ID, reqA)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_approved", w.siteAdmin.ID, reqB)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_approved", targetB.ID, reqB)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_rejected", w.siteAdmin.ID, reqC)) == 1 &&
		len(transferNotifRows3724(t, db, "member_transfer_rejected", targetC.ID, reqC)) == 1

	_ = rAdmin
	t.Logf("T3724_APPLY_SUBJECT_OK=%d", toInt3724(applySubjectOK))
	t.Logf("T3724_REQUESTED_SUBJECT_OK=%d", toInt3724(requestedSubjectOK))
	t.Logf("T3724_APPROVE_SINGLE_SUBJECT_OK=%d", toInt3724(approveSingleSubjectOK))
	t.Logf("T3724_APPROVE_MULTI_SUBJECT_OK=%d", toInt3724(approveMultiSubjectOK))
	t.Logf("T3724_REJECT_SUBJECT_OK=%d", toInt3724(rejectSubjectOK))
	t.Logf("T3724_REJECT_REASON_IN_CONTENT=%d", toInt3724(rejectReasonInContent))
	t.Logf("T3724_ACTION_OK=%d", toInt3724(actionOK))
	t.Logf("T3724_RECIPIENTS_OK=%d", toInt3724(recipientsOK))
	t.Logf("T3724_ORG_NICKNAME_USED=%d", toInt3724(orgNicknameUsed))

	assert.True(t, applySubjectOK, "application notification: %+v", applyA)
	assert.True(t, requestedSubjectOK, "requested notification: %+v", requestedA)
	assert.True(t, approveSingleSubjectOK, "single approval admin=%+v target=%+v", approvedAAdmin, approvedATarget)
	assert.True(t, approveMultiSubjectOK, "multi approval admin=%+v target=%+v", approvedBAdmin, approvedBTarget)
	assert.True(t, rejectSubjectOK, "reject admin=%+v target=%+v", rejectedCAdmin, rejectedCTarget)
	assert.True(t, rejectReasonInContent, "reject reason missing admin=%q target=%q", rejectedCAdmin.Content, rejectedCTarget.Content)
	assert.True(t, actionOK, "action_type mismatch")
	assert.True(t, recipientsOK, "recipient counts mismatch")
	assert.True(t, orgNicknameUsed, "org nickname not used apply=%q requested=%q", applyD.Content, requestedD.Content)
}
