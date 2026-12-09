package handlers

import (
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3175：IAM 调用必须使用 users.iam_sub（本地 id ≠ IAM id 的账号直接传本地 id → 502
// user or organization not found）。零值/未知 id 保持原值回退。
func TestResolveIAMSub3175(t *testing.T) {
	db := database.GetDB()
	tenantID, orgID := uuid.NewString(), uuid.NewString()

	withSub := &models.User{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		Email: "with-sub-3175@test.local", Name: "with-sub",
		Status: "pending", Role: "merchant_staff",
		IAMSub: "b4d758de-be86-4f5f-9a30-f56e1d4242cb",
	}
	require.NoError(t, db.Create(withSub).Error)

	withoutSub := &models.User{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		Email: "without-sub-3175@test.local", Name: "without-sub",
		Status: "pending", Role: "site_member",
	}
	require.NoError(t, db.Create(withoutSub).Error)

	t.Cleanup(func() {
		db.Where("id IN ?", []string{withSub.ID, withoutSub.ID}).Delete(&models.User{})
	})

	assert.Equal(t, "b4d758de-be86-4f5f-9a30-f56e1d4242cb", resolveIAMSub(db, withSub.ID),
		"IAM subject must be users.iam_sub")
	assert.Equal(t, withoutSub.ID, resolveIAMSub(db, withoutSub.ID),
		"legacy row without iam_sub falls back to local id")
	assert.Equal(t, "not-a-local-user", resolveIAMSub(db, "not-a-local-user"),
		"unknown id falls back to the given value")
}
