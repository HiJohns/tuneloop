// backfill_user_roles 生成 `users.roles` 镜像的一次性回填 SQL（#2703）。
//
// 缺陷背景：迁移 20261128001 只加列不回填 → 存量员工行 `users.roles` 恒为 `[]`，
// 读路径只能回退单值（编辑页只显示一个角色），改角色时基线取空镜像会丢既有功能角色。
//
// 安全语义（Decision Lock D3）：
//   - **默认 dry-run**：只读聚合 + 打印计数，**不写库**；
//   - `-out <dir>` 写 `up.sql` / `down.sql`（幂等条件更新 + before-image 回滚）；
//   - 实际执行 `psql -f up.sql` 由 ops 在 Owner 授权后完成（DB 写属红线）；
//   - 本工具**未挂任何启动路径**，只能显式执行（与 backfill_transit_site_orgs 同形）。
//
// 用法：
//
//	cd backend
//	go run ./tools/backfill_user_roles                  # dry-run：打印计数
//	go run ./tools/backfill_user_roles -out ../tmp/2703 # 写 up.sql/down.sql
package main

import (
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"

	"tuneloop-backend/database"
	"tuneloop-backend/services"
)

func main() {
	var (
		outDir = flag.String("out", "", "输出目录（写入 up.sql / down.sql；缺省为 dry-run，不写文件）")
		quiet  = flag.Bool("quiet", false, "只打印计数，不逐行打印计划")
	)
	flag.Usage = func() {
		fmt.Fprintf(os.Stderr, "Usage: go run ./tools/backfill_user_roles [-out DIR] [-quiet]\n")
		flag.PrintDefaults()
	}
	flag.Parse()

	db, err := database.InitDB(database.LoadConfig())
	if err != nil {
		log.Fatalf("failed to connect to database: %v", err)
	}

	plan, err := services.PlanUserRolesBackfill(db)
	if err != nil {
		log.Fatalf("plan failed: %v", err)
	}

	fmt.Printf("DRY_RUN=%t\n", *outDir == "")
	fmt.Printf("PLAN_ROWS=%d\n", len(plan.Rows))
	fmt.Printf("PLAN_NEEDS_UPDATE=%d\n", plan.CountNeedsUpdate())
	fmt.Printf("PLAN_SKIP_NO_STAFF=%d\n", plan.CountSkipNoStaff())
	fmt.Printf("PLAN_NOOP=%d\n", plan.CountNoop())

	if !*quiet {
		for _, row := range plan.Rows {
			fmt.Printf("PLAN_ROW user=%s primary=%q before=%v desired=%v needs_update=%t skip_no_staff=%t\n",
				row.UserID, row.Primary, row.Before, row.Desired, row.NeedsUpdate, row.SkipNoStaff)
		}
	}

	sql, err := services.RenderUserRolesBackfillSQL(plan)
	if err != nil {
		log.Fatalf("render sql failed: %v", err)
	}

	if *outDir == "" {
		fmt.Printf("SQL_UP_BYTES=%d SQL_DOWN_BYTES=%d\n", len(sql.Up), len(sql.Down))
		return
	}

	if err := os.MkdirAll(*outDir, 0o755); err != nil {
		log.Fatalf("create out dir failed: %v", err)
	}
	upPath := filepath.Join(*outDir, "up.sql")
	downPath := filepath.Join(*outDir, "down.sql")
	if err := os.WriteFile(upPath, []byte(sql.Up), 0o644); err != nil {
		log.Fatalf("write up.sql failed: %v", err)
	}
	if err := os.WriteFile(downPath, []byte(sql.Down), 0o644); err != nil {
		log.Fatalf("write down.sql failed: %v", err)
	}
	fmt.Printf("WROTE_UP=%s\n", upPath)
	fmt.Printf("WROTE_DOWN=%s\n", downPath)
}
