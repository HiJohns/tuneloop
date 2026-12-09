package handlers

// #3219：`users.iam_sub` 唯一索引把空串当成一个普通值 —— 同包全量里一旦有两处
// 夹具同时占空槽，就会 `duplicate key value violates unique constraint
// "users_iam_sub_key"`（SQLSTATE 23505）。
//
// 本用例给空槽协议本身立回归：
//   - 约束真实：直接第二次写空串必须被唯一索引拒绝（负例，防「索引被弱化」掩盖）；
//   - 协议有效：`ClaimEmptyIAMSub` 停放遗留行后取槽，目标行空、全库空行恰好 1；
//   - 归还有效：`restore()` 后目标行非空、全库空行 0（空槽不跨用例泄漏）；
//   - 索引未弱化：`users_iam_sub_key` 仍是全表唯一索引（不是部分索引）。
//
// Token lines use fmt.Printf so scripts/verify-3219.sh can grep them from `go test -v`.

import (
	"fmt"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// countEmptyIAMSub3219 返回全库「未激活」（空 sub）行数。
func countEmptyIAMSub3219(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`SELECT count(*) FROM users WHERE COALESCE(iam_sub, '') = ''`).Scan(&n).Error)
	return n
}

// iamSub3219 读取单行 iam_sub（COALESCE 归一，避免 nil 干扰）。
func iamSub3219(t *testing.T, db *gorm.DB, userID string) string {
	t.Helper()
	var sub string
	require.NoError(t, db.Raw(`SELECT COALESCE(iam_sub, '') FROM users WHERE id = ?`, userID).Scan(&sub).Error)
	return sub
}

// seedUser3219 建一个用户行；iamSub 由调用方指定（空串 = 未激活）。
func seedUser3219(t *testing.T, db *gorm.DB, tenantID, iamSub, name string) string {
	t.Helper()
	id := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID:       id,
		IAMSub:   iamSub,
		TenantID: tenantID,
		OrgID:    tenantID,
		Username: name + "-" + id[:8],
		Name:     name,
		Email:    name + "-" + id[:8] + "@example.com",
		Role:     "merchant_staff",
		Status:   "pending",
	}).Error)
	return id
}

func TestEmptyIAMSubSlot3219(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	// 负例故意触发唯一约束，用 Discard 会话避免把 PostgreSQL 错误刷进日志。
	quiet := db.Session(&gorm.Session{Logger: logger.Discard})

	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)

	legacy := seedUser3219(t, db, tenantID, "", "legacy3219")
	target := seedUser3219(t, db, tenantID, testfixtures.UniqueIAMSub("slot3219"), "target3219")
	require.EqualValues(t, 1, countEmptyIAMSub3219(t, db), "夹具前提：全库恰好一行空 sub")

	// 断言 A（红 / 约束真实）：直接第二次写空串必须被 users_iam_sub_key 拒绝。
	directConflicts := 0
	if err := quiet.Exec(`UPDATE users SET iam_sub = '' WHERE id = ?`, target).Error; err == nil {
		t.Logf("#3219 negative case: second blank iam_sub was accepted (unique index missing?)")
	} else if strings.Contains(err.Error(), "users_iam_sub_key") {
		directConflicts = 1
	}
	require.Equal(t, 1, directConflicts,
		"第二次写入空 iam_sub 必须被 users_iam_sub_key 拒绝；否则测试库索引被弱化")

	// 断言 B（绿 / 协议）：停放遗留行 + 取槽。
	restore := testfixtures.ClaimEmptyIAMSub(t, db, target)
	slotParked := 0
	legacyAfterClaim := iamSub3219(t, db, legacy)
	if iamSub3219(t, db, target) == "" && legacyAfterClaim != "" &&
		strings.HasPrefix(legacyAfterClaim, "iam-parked-") && countEmptyIAMSub3219(t, db) == 1 {
		slotParked = 1
	}
	require.Equal(t, 1, slotParked,
		"ClaimEmptyIAMSub 必须停放遗留行并让目标行独占空槽（legacy=%q）", legacyAfterClaim)

	// 断言 C（归还）：restore 后目标行非空、空槽彻底释放。
	restore()
	slotRestored := 0
	if iamSub3219(t, db, target) != "" && countEmptyIAMSub3219(t, db) == 0 {
		slotRestored = 1
	}
	require.Equal(t, 1, slotRestored, "restore() 必须归还槽位且不残留空 sub 行")

	// 断言 D（未弱化索引）：users_iam_sub_key 仍是全表唯一索引（无 WHERE）。
	var indexDef string
	require.NoError(t, db.Raw(`SELECT indexdef FROM pg_indexes WHERE indexname = 'users_iam_sub_key'`).
		Scan(&indexDef).Error)
	uniqueIndexIntact := 0
	if strings.Contains(indexDef, "UNIQUE INDEX") &&
		!strings.Contains(strings.ToUpper(indexDef), " WHERE ") {
		uniqueIndexIntact = 1
	}
	require.Equal(t, 1, uniqueIndexIntact, "users_iam_sub_key 必须保持全表唯一索引（indexdef=%q）", indexDef)

	fmt.Printf("#3219 R2_DIRECT_SECOND_BLANK_CONFLICTS=%d\n", directConflicts)
	fmt.Printf("#3219 R2_SLOT_PARKED=%d\n", slotParked)
	fmt.Printf("#3219 R2_SLOT_RESTORED=%d\n", slotRestored)
	fmt.Printf("#3219 R2_UNIQUE_INDEX_INTACT=%d\n", uniqueIndexIntact)
}
