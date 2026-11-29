package middleware

// #2683：请求期「数据库连接已安装」前置不变量。
//
// 缺陷背景：#2680 只把导出/导入两个入口收敛到 handlerDB(c)，其余 448 处请求期
// `database.GetDB()` 仍各自承担 panic 风险（`backend/handlers` 99 个生产文件）。
// gin 的 Recovery 只能给出**无 body 的 500**，客户端无法判定、日志也没有端点上下文。
//
// 本中间件把该前置条件收敛到**一处**：`/api` 组构造时安装（main.newAPIGroup），
// 连接不可用即拦截，handler 不执行，因此不会触发 GetDB() 的 panic。
// 输出契约与 #2680 `handler_db.go` 逐字一致（500 / 50001 / "Database connection not
// available"），由 main_2683_test.go 的两路响应体对拍防漂移。

import (
	"log"
	"net/http"

	"github.com/gin-gonic/gin"

	"tuneloop-backend/database"
)

const (
	// DBUnavailableCode 是「请求期取不到数据库连接」的错误码（#2680 D3 冻结）。
	DBUnavailableCode = 50001
	// DBUnavailableMessage 是该错误的用户可见文案（#2680 D3 冻结）。
	DBUnavailableMessage = "Database connection not available"
)

// RequireDatabase 是 `/api` 路由组的数据库前置校验中间件。
//
// 行为：
//   - 全局连接已安装（生产常态）：直接放行，行为与现状完全一致；
//   - 全局连接不可用：记结构化日志 + 500/50001 可判定响应 + Abort，handler 不执行。
//
// 注意：不使用 GetDB()（会 panic），只读 GetDBOrNil()（nil-safe，#2680）。
func RequireDatabase() gin.HandlerFunc {
	return func(c *gin.Context) {
		if database.GetDBOrNil() != nil {
			c.Next()
			return
		}

		path, method := "", ""
		if c.Request != nil {
			path = c.Request.URL.Path
			method = c.Request.Method
		}
		log.Printf("[ERROR] database connection unavailable: stage=api-middleware handler=%s path=%s method=%s",
			c.FullPath(), path, method)

		c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{
			"code":    DBUnavailableCode,
			"message": DBUnavailableMessage,
		})
	}
}
