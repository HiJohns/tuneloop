package database

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// #3880: 合单支付迁移工件登记 + 文件配对（纯数据断言，不依赖数据库）。
func TestCombine3880MigrationArtifactRegistered(t *testing.T) {
	found := false
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20270102001 && a.Table == "order_payment_records" && a.Column == "combine_out_trade_no" {
			found = true
			break
		}
	}
	if !found {
		t.Fatalf("migration artifact 20270102001 order_payment_records.combine_out_trade_no not registered")
	}
	fmt.Printf("COMBINE_MIGRATION_ARTIFACT=%d\n", 1)
}

// 负例：合成列不得被误登记为工件。
func TestCombine3880MigrationArtifactDetectsMissing(t *testing.T) {
	for _, a := range defaultMigrationArtifacts {
		if a.Version == 20270102001 && a.Table == "order_payment_records" && a.Column == "combine_out_trade_no_bogus" {
			t.Fatal("synthetic column must not be registered")
		}
	}
}

// 迁移文件 up/down 成对存在且添加/删除对称。
func TestCombine3880MigrationFilesPaired(t *testing.T) {
	dir := "migrations"
	base := "20270102001_order_payment_records_combine_out_trade_no"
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
	if !strings.Contains(upLower, "add column if not exists combine_out_trade_no") {
		t.Fatalf("%s must add column combine_out_trade_no", upPath)
	}
	if !strings.Contains(upLower, "create index if not exists idx_payment_combine") {
		t.Fatalf("%s must create index idx_payment_combine", upPath)
	}
	if !strings.Contains(downLower, "drop column if exists combine_out_trade_no") {
		t.Fatalf("%s must drop column combine_out_trade_no", downPath)
	}
	if !strings.Contains(downLower, "drop index if exists idx_payment_combine") {
		t.Fatalf("%s must drop index idx_payment_combine", downPath)
	}
}
