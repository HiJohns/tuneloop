package handlers

// #3255 R1/R6：商户转让的 `owner ⇒ admin` 不变量 + 既有 owner 守卫回归。
//
//   R1 目标非 merchant_admin → 400/40002，0 次 IAM 调用、本地 admin_uid 不变；
//      目标已是 merchant_admin → 200 且所有人指针切换。
//   R6 既有商户 owner 改/删守卫码值与文案不变（400/40002、403/40303）。
//
// 机器可判定 token（scripts/verify-3255.sh 逐行过滤成 artifact）：
//
//	TRANSFER_TARGET_NOT_ADMIN_STATUS / _CODE / _IAM / _LOCAL_UNCHANGED
//	TRANSFER_TARGET_ADMIN_STATUS / TRANSFER_TARGET_ADMIN_OWNER_MOVED
//	MERCHANT_OWNER_UPDATE_STATUS / MERCHANT_OWNER_REMOVE_STATUS

import (
	"net/http"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

func TestTransferOwnershipTargetMustBeAdmin3255(t *testing.T) {
	f := seedOwnershipFixture2546(t)
	mock := &ownershipIAMMock2546{}
	setupOwnershipIAMMock2546(t, mock)
	r := ownershipRouter2546(t, f.orgID, f.orgID)

	// 目标 = merchant_staff：不变量拒绝，且不得调用 IAM。
	wNonAdmin := doOwnershipRequest2546(t, r, http.MethodPost,
		"/merchants/"+f.merchantID+"/transfer-ownership", `{"user_id":"`+f.staffID+`"}`)
	respNonAdmin := decodeOwnership2546(t, wNonAdmin)

	mock.mu.Lock()
	iamAfterNonAdmin := mock.transferCalls
	mock.mu.Unlock()

	var merchant models.Merchant
	require.NoError(t, database.GetDB().Where("id = ?", f.merchantID).First(&merchant).Error)
	localUnchanged := merchant.AdminUID == f.ownerID

	require.Equal(t, http.StatusBadRequest, wNonAdmin.Code, wNonAdmin.Body.String())
	assert.Equal(t, 40002, respNonAdmin.Code)
	assert.Equal(t, merchantTransferTargetNotAdminMessage, respNonAdmin.Message)
	assert.Equal(t, 0, iamAfterNonAdmin, "不变量的拒绝路径不得调用 IAM")

	// 目标 = merchant_admin：放行，IAM 转让一次，本地指针切换。
	wAdmin := doOwnershipRequest2546(t, r, http.MethodPost,
		"/merchants/"+f.merchantID+"/transfer-ownership", `{"user_id":"`+f.adminID+`"}`)
	respAdmin := decodeOwnership2546(t, wAdmin)

	mock.mu.Lock()
	iamAfterAdmin := mock.transferCalls
	mock.mu.Unlock()

	require.NoError(t, database.GetDB().Where("id = ?", f.merchantID).First(&merchant).Error)
	ownerMoved := merchant.AdminUID == f.adminID

	// 先 log token、后断言（#3255 D7）：缺陷版（R1.patch 去掉前置校验）运行时
	// 仍需产出 NEG_ 前缀的实测 token。
	t.Logf("TRANSFER_TARGET_NOT_ADMIN_STATUS=%d", wNonAdmin.Code)
	t.Logf("TRANSFER_TARGET_NOT_ADMIN_CODE=%d", respNonAdmin.Code)
	t.Logf("TRANSFER_TARGET_NOT_ADMIN_IAM=%d", iamAfterNonAdmin)
	t.Logf("TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED=%d", tokenBool3255(localUnchanged))
	t.Logf("TRANSFER_TARGET_ADMIN_STATUS=%d", wAdmin.Code)
	t.Logf("TRANSFER_TARGET_ADMIN_OWNER_MOVED=%d", tokenBool3255(ownerMoved))

	require.Equal(t, http.StatusBadRequest, wNonAdmin.Code, wNonAdmin.Body.String())
	assert.Equal(t, 40002, respNonAdmin.Code)
	assert.Equal(t, merchantTransferTargetNotAdminMessage, respNonAdmin.Message)
	assert.Equal(t, 0, iamAfterNonAdmin, "不变量的拒绝路径不得调用 IAM")

	require.Equal(t, http.StatusOK, wAdmin.Code, wAdmin.Body.String())
	assert.Equal(t, 20000, respAdmin.Code)
	assert.Equal(t, 1, iamAfterAdmin, "放行路径只调用一次 IAM 转让")
	require.True(t, ownerMoved, "所有人指针必须切到目标")

	assert.Equal(t, 1, tokenBool3255(localUnchanged))
	assert.Equal(t, 1, tokenBool3255(ownerMoved))
}

func TestMerchantOwnerGuardRegression3255(t *testing.T) {
	f := seedOwnershipFixture2546(t)
	mock := &ownershipIAMMock2546{}
	setupOwnershipIAMMock2546(t, mock)
	r := ownershipRouter2546(t, f.orgID, f.orgID)

	// 既有守卫（#2546）：改 OWNER 角色 400/40002、删 OWNER 403/40303，码值与文案不变。
	wUpdateOwner := doOwnershipRequest2546(t, r, http.MethodPut,
		"/admin/merchants/"+f.merchantID+"/members/"+f.ownerID, `{"role":"merchant_staff"}`)
	respUpdateOwner := decodeOwnership2546(t, wUpdateOwner)

	wRemoveOwner := doOwnershipRequest2546(t, r, http.MethodDelete,
		"/admin/merchants/"+f.merchantID+"/members/"+f.ownerID, "")
	respRemoveOwner := decodeOwnership2546(t, wRemoveOwner)

	var ownerRow models.MerchantMember
	require.NoError(t, database.GetDB().
		Where("merchant_id = ? AND user_id = ?", f.merchantID, f.ownerID).First(&ownerRow).Error)

	require.Equal(t, http.StatusBadRequest, wUpdateOwner.Code, wUpdateOwner.Body.String())
	assert.Equal(t, 40002, respUpdateOwner.Code)
	require.Equal(t, http.StatusForbidden, wRemoveOwner.Code, wRemoveOwner.Body.String())
	assert.Equal(t, 40303, respRemoveOwner.Code)
	assert.Equal(t, "merchant_admin", ownerRow.Role, "既有 owner 守卫不得退化")

	t.Logf("MERCHANT_OWNER_UPDATE_STATUS=%d", wUpdateOwner.Code)
	t.Logf("MERCHANT_OWNER_REMOVE_STATUS=%d", wRemoveOwner.Code)
}
