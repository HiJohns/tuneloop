package handlers

// #2680：请求期取数据库连接的唯一入口。
//
// 缺陷背景：`ExportInstruments` / `ImportInstruments` 原先只读 `c.Get("db")`，而**生产从不**
// `c.Set("db", …)`（`main.go` 只在启动期 `database.SetDB(db)` 安装全局连接），于是生产恒 500
// 且无日志；单测因中间件手工注入 `c.Set("db", db)` 而全绿 —— 测试注入掩盖了生产缺陷。
//
// 本文件把「取连接」收敛为一处，避免两个 handler 再次漂移。

import (
	"errors"
	"log"
	"net/http"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/database"
)

// errDBUnavailable 表示请求期取不到任何数据库连接（注入连接与全局连接都不可用）。
var errDBUnavailable = errors.New("database connection unavailable")

// handlerDB 返回 handler 使用的数据库连接。
//
// 优先级（#2680 D1）：
//  1. `c.Get("db")` —— 仅测试/特定中间件注入时存在（生产无注入中间件）；
//  2. `database.GetDBOrNil()` —— 生产启动期安装的全局连接（nil-safe，未初始化不 panic）；
//  3. 两者皆不可用 → 返回 errDBUnavailable，由 respondDBUnavailable 统一 500 + 日志。
func handlerDB(c *gin.Context) (*gorm.DB, error) {
	if v, ok := c.Get("db"); ok {
		if db, ok := v.(*gorm.DB); ok && db != nil {
			return db, nil
		}
	}
	if db := database.GetDBOrNil(); db != nil {
		return db, nil
	}
	return nil, errDBUnavailable
}

// respondDBUnavailable 统一「取不到连接」的失败输出：**先记日志**（禁止无日志 500，#2680 D3/D4），
// 再返回既有契约 `500 / 50001 / "Database connection not available"`（前端与既有单测口径不变）。
func respondDBUnavailable(c *gin.Context, err error) {
	path, method := "", ""
	if c.Request != nil {
		path = c.Request.URL.Path
		method = c.Request.Method
	}
	log.Printf("[ERROR] database connection unavailable: handler=%s path=%s method=%s: %v",
		c.FullPath(), path, method, err)
	c.JSON(http.StatusInternalServerError, gin.H{
		"code":    50001,
		"message": "Database connection not available",
	})
}
