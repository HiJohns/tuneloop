package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3720：维修服务加价后新物流费列（adjust_logistics_cents）迁移工件登记完整性。
func TestMigrationArtifacts3720Registered(t *testing.T) {
	want := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224001 && a.Table == "repair_requests" && a.Column == "adjust_logistics_cents" {
			want = true
		}
	}
	if !want {
		t.Fatalf("migration artifact 20261224001 repair_requests.adjust_logistics_cents not registered")
	}
}

// 负例（可证伪）：scratch schema 建 repair_requests 后真实调用 verifyArtifacts；
// 登记集合必须恰为一列，合成缺失列必须被检测出并报错（去掉/改错 db.go 登记即失败）。
func TestMigrationArtifacts3720DetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, adjust_logistics_cents bigint)`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261224001 && a.Table == "repair_requests" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 1, "expected exactly 1 registered artifact for 20261224001 repair_requests")
	require.Equal(t, "adjust_logistics_cents", arts[0].Column,
		"registered column set must be exactly {adjust_logistics_cents}")

	require.NoError(t, verifyArtifacts(db, 20261224001, arts), "positive: registered artifacts must exist in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261224001,
		Table:   "repair_requests",
		Column:  "adjust_logistics_cents_missing_3720",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261224001, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "adjust_logistics_cents_missing_3720")
	fmt.Println("MIGRATION_NEGATIVE_MISSING_DETECTED=1")
}

// 迁移文件必须 up/down 成对存在且列关键字对称（#1913 迁移完整性纪律）。
func TestMigrationFiles3720Paired(t *testing.T) {
	dir := "migrations"
	base := "20261224001_repair_service_adjust_logistics_3720"
	upPath := filepath.Join(dir, base+".up.sql")
	downPath := filepath.Join(dir, base+".down.sql")
	up, err := os.ReadFile(upPath)
	if err != nil {
		t.Fatalf("missing migration file %s: %v", upPath, err)
	}
	down, err := os.ReadFile(downPath)
	if err != nil {
		t.Fatalf("missing migration file %s: %v", downPath, err)
	}
	upLower := strings.ToLower(string(up))
	downLower := strings.ToLower(string(down))
	col := "adjust_logistics_cents"
	if !strings.Contains(upLower, "add column if not exists "+col) {
		t.Fatalf("%s must add column %s", upPath, col)
	}
	if !strings.Contains(downLower, "drop column if exists "+col) {
		t.Fatalf("%s must drop column %s", downPath, col)
	}
}
