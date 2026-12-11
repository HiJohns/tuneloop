package handlers

// #3258 R6 / R7：本地派生与人员列表按 technician_profiles.status='active' 过滤。
//
// 断言（计划 Evidence Contract）：
//   R6  active 档案 → users.role 派生为 repair_technician；inactive 档案 →
//       不派生技师（回填计划同样不产出技师 desired）。
//   R7  GET /api/admin/personnel 只列 active 技师；inactive 技师缺席且 is_technician=false。
//
// token 行格式：`#3258 NAME=<int>`（由 scripts/verify-3258.sh r6/r7 提取）。

import (
	"encoding/json"
	"net/http"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func containsCode3258(codes []string, want string) bool {
	for _, code := range codes {
		if code == want {
			return true
		}
	}
	return false
}

// TestLocalDerivationFiltersInactiveTechnician3258 覆盖 R6。
func TestLocalDerivationFiltersInactiveTechnician3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	activeUser := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "启用技师")
	inactiveUser := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "停用技师")
	// 纯顾客基线：users.role=USER 且无任何 membership。
	require.NoError(t, fx.db.Model(&models.User{}).Where("id = ?", activeUser.ID).Update("role", "USER").Error)
	require.NoError(t, fx.db.Model(&models.User{}).Where("id = ?", inactiveUser.ID).Update("role", "USER").Error)

	seedProfile3258(t, fx, activeUser.ID, "active")
	seedProfile3258(t, fx, inactiveUser.ID, "inactive")

	activeState, err := resolveUserCache(fx.db.Session(&gorm.Session{NewDB: true}), activeUser.ID)
	require.NoError(t, err)
	inactiveState, err := resolveUserCache(fx.db.Session(&gorm.Session{NewDB: true}), inactiveUser.ID)
	require.NoError(t, err)

	activeCandidateTech := 0
	if activeState.Role == services.RoleRepairTechnician {
		activeCandidateTech = 1
	}
	inactiveCandidateTech := 0
	if inactiveState.Role == services.RoleRepairTechnician {
		inactiveCandidateTech = 1
	}
	inactivePrimaryTech := 0
	if inactiveState.Role == services.RoleRepairTechnician {
		inactivePrimaryTech = 1
	}

	plan, err := services.PlanUserRolesBackfill(fx.db.Session(&gorm.Session{NewDB: true}))
	require.NoError(t, err)
	backfillActive, backfillInactive := 0, 0
	for _, row := range plan.Rows {
		switch row.UserID {
		case activeUser.ID:
			if containsCode3258(row.Desired, services.RoleRepairTechnician) {
				backfillActive = 1
			}
		case inactiveUser.ID:
			if containsCode3258(row.Desired, services.RoleRepairTechnician) {
				backfillInactive = 1
			}
		}
	}

	t.Logf("#3258 CACHE_ACTIVE_CANDIDATE_TECH=%d", activeCandidateTech)
	t.Logf("#3258 CACHE_INACTIVE_CANDIDATE_TECH=%d", inactiveCandidateTech)
	t.Logf("#3258 CACHE_INACTIVE_PRIMARY_TECH=%d", inactivePrimaryTech)
	t.Logf("#3258 BACKFILL_INACTIVE_TECH_ROWS=%d", backfillInactive)
	t.Logf("#3258 BACKFILL_ACTIVE_TECH_ROWS=%d", backfillActive)

	assert.Equal(t, 1, activeCandidateTech)
	assert.Equal(t, 0, inactiveCandidateTech)
	assert.Equal(t, 0, inactivePrimaryTech)
	assert.Equal(t, 0, backfillInactive)
	assert.Equal(t, 1, backfillActive)
}

// TestPersonnelFiltersInactiveTechnician3258 覆盖 R7。
func TestPersonnelFiltersInactiveTechnician3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	activeUser := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "启用技师")
	inactiveUser := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "停用技师")
	seedProfile3258(t, fx, activeUser.ID, "active")
	seedProfile3258(t, fx, inactiveUser.ID, "inactive")

	c, w := newCtx3258(t, http.MethodGet, "/api/admin/personnel", "",
		fx.tenantID, fx.tenantID, "OWNER", fx.adminID, []string{"merchant_admin"})
	(&PersonnelHandler{}).List(c)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var payload struct {
		Code int `json:"code"`
		Data struct {
			List []struct {
				UserID       string `json:"user_id"`
				IsTechnician bool   `json:"is_technician"`
			} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &payload))
	require.Equal(t, 20000, payload.Code)

	activeRows, activeIsTech := 0, 0
	inactiveRows, inactiveIsTech := 0, 0
	for _, row := range payload.Data.List {
		switch row.UserID {
		case activeUser.ID:
			activeRows++
			if row.IsTechnician {
				activeIsTech = 1
			}
		case inactiveUser.ID:
			inactiveRows++
			if row.IsTechnician {
				inactiveIsTech = 1
			}
		}
	}

	t.Logf("#3258 PERSONNEL_ACTIVE_TECH_ROWS=%d", activeRows)
	t.Logf("#3258 PERSONNEL_INACTIVE_TECH_ROWS=%d", inactiveRows)
	t.Logf("#3258 PERSONNEL_ACTIVE_IS_TECHNICIAN=%d", activeIsTech)
	t.Logf("#3258 PERSONNEL_INACTIVE_IS_TECHNICIAN=%d", inactiveIsTech)

	assert.Equal(t, 1, activeRows)
	assert.Equal(t, 0, inactiveRows)
	assert.Equal(t, 1, activeIsTech)
	assert.Equal(t, 0, inactiveIsTech)
}
