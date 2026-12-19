package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// #3662：维修服务加价拆分列（adjust_labor_cents / adjust_material_cents）迁移工件登记完整性。
func TestMigrationArtifacts3662Registered(t *testing.T) {
	want := map[string]bool{
		"adjust_labor_cents":    false,
		"adjust_material_cents": false,
	}
	for _, a := range defaultMigrationArtifacts {
		if a.Version != 20261219001 || a.Table != "repair_requests" {
			continue
		}
		if _, ok := want[a.Column]; ok {
			want[a.Column] = true
		}
	}
	for col, ok := range want {
		if !ok {
			t.Fatalf("migration artifact 20261219001 repair_requests.%s not registered", col)
		}
	}
}

// 负例（可证伪）：scratch schema 建 repair_requests 后真实调用 verifyArtifacts；
// 登记集合必须恰为两列，合成缺失列必须被检测出并报错（去掉/改错 db.go 登记即失败）。
func TestMigrationArtifacts3662DetectsMissing(t *testing.T) {
	db, _ := openScratch2360(t)
	require.NoError(t, db.Exec(
		`CREATE TABLE IF NOT EXISTS repair_requests (id bigint, adjust_labor_cents bigint, adjust_material_cents bigint)`,
	).Error)

	var arts []migrationArtifact
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261219001 && a.Table == "repair_requests" {
			arts = append(arts, a)
		}
	}
	require.Len(t, arts, 2, "expected exactly 2 registered artifacts for 20261219001 repair_requests")
	cols := map[string]bool{}
	for _, a := range arts {
		cols[a.Column] = true
	}
	require.Equal(t, map[string]bool{
		"adjust_labor_cents":    true,
		"adjust_material_cents": true,
	}, cols, "registered column set must be exactly {adjust_labor_cents, adjust_material_cents}")

	require.NoError(t, verifyArtifacts(db, 20261219001, arts), "positive: registered artifacts must exist in scratch schema")

	bad := append(append([]migrationArtifact{}, arts...), migrationArtifact{
		Version: 20261219001,
		Table:   "repair_requests",
		Column:  "adjust_labor_cents_missing_3662",
		Desc:    "synthetic missing column negative case",
	})
	err := verifyArtifacts(db, 20261219001, bad)
	require.Error(t, err, "negative: synthetic missing column must be detected by verifyArtifacts")
	require.Contains(t, err.Error(), "adjust_labor_cents_missing_3662")
	fmt.Println("MIGRATION_NEGATIVE_MISSING_DETECTED=1")
}

// 迁移文件必须 up/down 成对存在且列关键字对称（#1913 迁移完整性纪律）。
func TestMigrationFiles3662Paired(t *testing.T) {
	dir := "migrations"
	base := "20261219001_repair_service_adjust_split_3662"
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
	for _, col := range []string{"adjust_labor_cents", "adjust_material_cents"} {
		if !strings.Contains(upLower, "add column if not exists "+col) {
			t.Fatalf("%s must add column %s", upPath, col)
		}
		if !strings.Contains(downLower, "drop column if exists "+col) {
			t.Fatalf("%s must drop column %s", downPath, col)
		}
	}
}
