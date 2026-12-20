package handlers

// #3297 S2 (#3300): 组织昵称（用户 × 租户）写侧唯一实现。
//
// 口径（Owner 2026-12-11，#3297 comment #3/#4）：
//   - 组织昵称只落 tenant_user_profiles(tenant_id, user_id, nickname)；
//   - 不写 users.name / users.nickname，不镜像 IAM 账户名；
//   - 本文件只做读写与按 rune 截断，不包含任何展示优先级判断
//     （解析优先级唯一 owner 是 services/display_name.go，#3299）。

import (
	"database/sql"
	"errors"
	"fmt"
	"log"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const orgNicknameMaxRunes = 64

// truncateRunes 按 rune 截断（varchar(64) 是字符数，不是字节数）。
func truncateRunes(s string, n int) string {
	if n <= 0 {
		return ""
	}
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	log.Printf("[OrgNickname] #3297 WARN: nickname exceeds %d runes; truncated (original=%d runes)", n, len(r))
	return string(r[:n])
}

// lookupTenantNickname 读该租户下的组织昵称；无行 → ("", nil)。
func lookupTenantNickname(tx *gorm.DB, tenantID, userID string) (string, error) {
	var nickname string
	err := tx.Raw(
		"SELECT nickname FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?",
		tenantID, userID,
	).Row().Scan(&nickname)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	if err != nil {
		return "", fmt.Errorf("lookup tenant nickname (tenant=%s user=%s): %w", tenantID, userID, err)
	}
	return nickname, nil
}

// upsertTenantNickname 幂等 upsert（唯一键 tenant_id,user_id）。
func upsertTenantNickname(tx *gorm.DB, tenantID, userID, nickname string) error {
	res := tx.Exec(
		`INSERT INTO tenant_user_profiles (id, tenant_id, user_id, nickname, created_at, updated_at)
		 VALUES (?, ?, ?, ?, now(), now())
		 ON CONFLICT (tenant_id, user_id) DO UPDATE
		 SET nickname = EXCLUDED.nickname, updated_at = now()`,
		uuid.NewString(), tenantID, userID, nickname,
	)
	if res.Error != nil {
		return fmt.Errorf("upsert tenant nickname (tenant=%s user=%s): %w", tenantID, userID, res.Error)
	}
	return nil
}
