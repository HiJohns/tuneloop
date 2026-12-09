package testfixtures

// #3219: `users.iam_sub` 上有唯一索引（`users_iam_sub_key`，见
// `database/migrations/038_add_users_iam_sub.up.sql`），空串 `''` 在 PostgreSQL
// 里是一个**普通值**，因此整个测试库同时只能有一行「未激活」（空 sub）用户。
//
// 缺陷形态：某用例的夹具永久留下一行空 sub（2527 的 activatable），另一个用例
// 再把**另一行**改成空 sub（3180 R4）→ SQLSTATE 23505，同包全量必红。
//
// 本文件是空 sub 槽位的**唯一取用出口**（D2）：调用方不要自己写
// `Updates(map[string]interface{}{"iam_sub": ""})`，也不要在夹具里固定留空串。
//
// 前提与禁令：
//   - 同包用例串行执行（`backend/handlers` 内没有 `t.Parallel()`）；并发取槽会互相踩踏。
//   - 只用于「未激活」语义（`IAMSub == ""` → ActivateUser 的待激活分支）。
//   - 停放（parking）只服务测试隔离，不得用来替代产品侧修复。

import (
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// emptyIAMSubParkPrefix 是停放行的前缀：非空且唯一，释放空槽但不伪装成真实 IAM sub。
const emptyIAMSubParkPrefix = "iam-parked-"

// ClaimEmptyIAMSub 让 userID 独占「空 iam_sub」这一唯一槽位。
//
// 步骤：① 把其它仍占用空槽的行停放到 `iam-parked-<uuid>`；② 把 userID 置空；
// ③ 断言全库空槽行恰好 1 行（不静默、不继续）。返回的 restore 幂等：把目标行
// 恢复成取槽前的原值；原值本身为空时改为唯一占位（避免「归还」后又占槽）。
func ClaimEmptyIAMSub(t *testing.T, db *gorm.DB, userID string) func() {
	t.Helper()
	if db == nil {
		t.Fatalf("#3219 claim empty iam_sub: nil db")
	}
	if userID == "" {
		t.Fatalf("#3219 claim empty iam_sub: empty user id")
	}

	var exists int64
	if err := db.Raw(`SELECT count(*) FROM users WHERE id = ?`, userID).Scan(&exists).Error; err != nil {
		t.Fatalf("#3219 claim empty iam_sub: lookup user %s: %v", userID, err)
	}
	if exists != 1 {
		t.Fatalf("#3219 claim empty iam_sub: user %s does not exist", userID)
	}

	var original string
	if err := db.Raw(`SELECT COALESCE(iam_sub, '') FROM users WHERE id = ?`, userID).Scan(&original).Error; err != nil {
		t.Fatalf("#3219 claim empty iam_sub: read iam_sub of %s: %v", userID, err)
	}

	var leftovers []string
	if err := db.Raw(`SELECT id FROM users WHERE COALESCE(iam_sub, '') = '' AND id <> ?`, userID).
		Scan(&leftovers).Error; err != nil {
		t.Fatalf("#3219 claim empty iam_sub: list leftover holders: %v", err)
	}
	for _, id := range leftovers {
		parked := emptyIAMSubParkPrefix + uuid.NewString()
		if err := db.Exec(`UPDATE users SET iam_sub = ? WHERE id = ?`, parked, id).Error; err != nil {
			t.Fatalf("#3219 claim empty iam_sub: park leftover %s as %s: %v", id, parked, err)
		}
	}

	if err := db.Exec(`UPDATE users SET iam_sub = '' WHERE id = ?`, userID).Error; err != nil {
		t.Fatalf("#3219 claim empty iam_sub: claim slot for %s: %v", userID, err)
	}

	var holders int64
	if err := db.Raw(`SELECT count(*) FROM users WHERE COALESCE(iam_sub, '') = ''`).Scan(&holders).Error; err != nil {
		t.Fatalf("#3219 claim empty iam_sub: count holders: %v", err)
	}
	if holders != 1 {
		t.Fatalf("#3219 claim empty iam_sub: slot must be held by exactly 1 row, got %d", holders)
	}

	restored := false
	return func() {
		if restored {
			return
		}
		restored = true
		value := original
		if value == "" {
			value = emptyIAMSubParkPrefix + uuid.NewString()
		}
		if err := db.Exec(`UPDATE users SET iam_sub = ? WHERE id = ?`, value, userID).Error; err != nil {
			t.Errorf("#3219 restore iam_sub of %s: %v", userID, err)
		}
	}
}

// UseEmptyIAMSub 是 ClaimEmptyIAMSub 的一行式封装：取槽并在用例结束时自动归还。
func UseEmptyIAMSub(t *testing.T, db *gorm.DB, userID string) {
	t.Helper()
	t.Cleanup(ClaimEmptyIAMSub(t, db, userID))
}
