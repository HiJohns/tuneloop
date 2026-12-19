package database

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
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

// 负例：未登记的合成列必须被识别为缺失。
func TestMigrationArtifacts3662DetectsMissing(t *testing.T) {
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261219001 && a.Column == "adjust_labor_cents_bogus" {
			t.Fatal("synthetic column must not be registered")
		}
	}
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
