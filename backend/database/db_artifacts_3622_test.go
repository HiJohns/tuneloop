package database

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// #3622：维修服务加价类型/说明列迁移工件登记完整性（纯数据断言，不依赖数据库）。
// 缺登记 → 启动校验无法发现「schema_migrations 已记录但实列缺失」（#1986 教训）。
func TestMigrationArtifacts3622Registered(t *testing.T) {
	want := map[string]bool{
		"adjust_type": false,
		"adjust_note": false,
	}
	for _, a := range defaultMigrationArtifacts {
		if a.Version != 20261218001 || a.Table != "repair_requests" {
			continue
		}
		if _, ok := want[a.Column]; ok {
			want[a.Column] = true
		}
	}
	for col, ok := range want {
		if !ok {
			t.Fatalf("migration artifact 20261218001 repair_requests.%s not registered", col)
		}
	}
}

// 负例：未登记的合成列必须被识别为缺失。
func TestMigrationArtifacts3622DetectsMissing(t *testing.T) {
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20261218001 && a.Column == "adjust_type_bogus" {
			t.Fatal("synthetic column must not be registered")
		}
	}
}

// 迁移文件必须 up/down 成对存在且列关键字对称（#1913 迁移完整性纪律）。
func TestMigrationFiles3622Paired(t *testing.T) {
	dir := "migrations"
	base := "20261218001_repair_service_adjust_type_3622"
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
	for _, col := range []string{"adjust_type", "adjust_note"} {
		if !strings.Contains(upLower, "add column if not exists "+col) {
			t.Fatalf("%s must add column %s", upPath, col)
		}
		if !strings.Contains(downLower, "drop column if exists "+col) {
			t.Fatalf("%s must drop column %s", downPath, col)
		}
	}
}
