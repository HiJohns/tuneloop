package main

// #2683：请求期/后台期「数据库连接未安装」的 fail-fast 验收。
//
// 为什么必须走生产接线函数 `newAPIGroup`：守卫若只装在测试自建链上，生产可能根本没接
// （#2680 的教训：测试注入 `c.Set("db")` 掩盖了「生产无注入」）——本测试用同一个
// `newAPIGroup` 构造 `/api` 组，所以「测试绿」=「生产组上有守卫」。
//
// 全部断言不需要 PostgreSQL：`database.SetDB(nil)` 即「连接不可用」的确定状态。
// 红样本（去掉守卫）必须实测 12 次 panic，用来区分「前置拦截」与「Recovery 兜底」。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers"
	"tuneloop-backend/middleware"
)

// panicCounter2683 统计 gin 链路中被 Recovery 捕获的 panic 次数。
//
// 用途：守卫组必须 0 次（前置拦截，handler 未执行）；无守卫红样本必须 12 次
// （证明这些 handler 在无保护时必然 panic）。
type panicCounter2683 struct{ n int32 }

func (p *panicCounter2683) count() int { return int(atomic.LoadInt32(&p.n)) }

// countedEngine2683 返回 gin 引擎：Recovery 只计数 + 500，不回写 body，
// 因此「响应体里有 50001」只能来自前置守卫，不能来自 Recovery。
func countedEngine2683(pc *panicCounter2683) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		defer func() {
			if rec := recover(); rec != nil {
				atomic.AddInt32(&pc.n, 1)
				c.AbortWithStatus(http.StatusInternalServerError)
			}
		}()
		c.Next()
	})
	return r
}

// captureLog2683 把标准库日志重定向到缓冲区（中间件与服务均用 log.Printf）。
func captureLog2683(t *testing.T) *bytes.Buffer {
	t.Helper()
	buf := &bytes.Buffer{}
	prev := log.Writer()
	log.SetOutput(buf)
	t.Cleanup(func() { log.SetOutput(prev) })
	return buf
}

func decodeBody2683(t *testing.T, body []byte) map[string]interface{} {
	t.Helper()
	var m map[string]interface{}
	if err := json.Unmarshal(body, &m); err != nil {
		t.Fatalf("decode body %q: %v", string(body), err)
	}
	return m
}

// doGet2683 发出一次 GET 请求。
func doGet2683(engine *gin.Engine, path string) *httptest.ResponseRecorder {
	w := httptest.NewRecorder()
	engine.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
	return w
}

// domainProbe2683 是 R3 的 12 域代表（#2683 D9：每域 1 个「首句取连接」的导出 handler）。
type domainProbe2683 struct {
	id     string
	name   string
	path   string
	handle gin.HandlerFunc
}

var domainProbes2683 = []domainProbe2683{
	{"D01", "rental-orders", "/probe/d01", (&handlers.UserRentalHandler{}).ListContracts},
	{"D02", "instruments", "/probe/d02", handlers.GetInstrumentLevels},
	{"D03", "repair", "/probe/d03", handlers.ListMerchantRepairServices},
	{"D04", "staff", "/probe/d04", (&handlers.UserStaffHandler{}).ListStaff},
	{"D05", "roles", "/probe/d05", handlers.GetMyRoles},
	{"D06", "merchants", "/probe/d06", (&handlers.MerchantHandler{}).ListMerchants},
	{"D07", "banners", "/probe/d07", (&handlers.BannerHandler{}).ListBanners},
	{"D08", "warnings", "/probe/d08", handlers.ListWarnings},
	{"D09", "membership", "/probe/d09", handlers.ListMembershipLevels},
	{"D10", "payments", "/probe/d10", handlers.ListPayments},
	{"D11", "warehouse", "/probe/d11", (&handlers.WarehouseHandler{}).ListOrders},
	{"D12", "transit", "/probe/d12", handlers.ListTransitOrders},
}

// TestGuardContract2683 — R1：连接缺失时 /api 请求得到可判定 500 + 日志，handler 不执行，
// 且响应体与 #2680 handlerDB 路径逐字一致（防契约漂移）。
func TestGuardContract2683(t *testing.T) {
	gin.SetMode(gin.TestMode)
	database.SetDB(nil)

	var pc panicCounter2683
	var handlerCalls int32
	logBuf := captureLog2683(t)

	// 生产接线：newAPIGroup 就是 setupAPIRoutes 用的那个函数。
	engine := countedEngine2683(&pc)
	api := newAPIGroup(engine)
	api.GET("/probe/guard", func(c *gin.Context) {
		atomic.AddInt32(&handlerCalls, 1)
		c.JSON(http.StatusOK, gin.H{"ok": true})
	})

	w := doGet2683(engine, "/api/probe/guard")
	if w.Code != http.StatusInternalServerError {
		t.Fatalf("GUARD_HTTP=%d (want 500)", w.Code)
	}
	body := decodeBody2683(t, w.Body.Bytes())
	code, _ := body["code"].(float64)
	msg, _ := body["message"].(string)
	if int(code) != middleware.DBUnavailableCode {
		t.Fatalf("GUARD_CODE=%v (want %d)", body["code"], middleware.DBUnavailableCode)
	}
	if msg != middleware.DBUnavailableMessage {
		t.Fatalf("GUARD_MESSAGE=%q (want %q)", msg, middleware.DBUnavailableMessage)
	}
	if got := atomic.LoadInt32(&handlerCalls); got != 0 {
		t.Fatalf("HANDLER_CALLS=%d (want 0 — 守卫必须 Abort，handler 不得执行)", got)
	}
	logText := logBuf.String()
	if !strings.Contains(logText, "database connection unavailable") || !strings.Contains(logText, "stage=api-middleware") {
		t.Fatalf("GUARD_LOG_MISSING: %q", logText)
	}
	fmt.Printf("GUARD_HTTP=500\nGUARD_CODE=%d\nGUARD_MESSAGE_OK=1\nGUARD_LOG_HIT=1\nHANDLER_NOT_CALLED=1\n",
		middleware.DBUnavailableCode)

	// 契约对拍：#2680 handlerDB 路径（无守卫，直接打到 handler）的响应体必须与守卫一致。
	var hdbPc panicCounter2683
	hdbEngine := countedEngine2683(&hdbPc)
	hdbEngine.POST("/api/instruments/export", handlers.ExportInstruments)
	req := httptest.NewRequest(http.MethodPost, "/api/instruments/export", nil)
	req = req.WithContext(context.WithValue(req.Context(), middleware.ContextKeyTenantID, "probe-tenant-2683"))
	hdbW := httptest.NewRecorder()
	hdbEngine.ServeHTTP(hdbW, req)
	if hdbW.Code != http.StatusInternalServerError {
		t.Fatalf("HANDLERDB_HTTP=%d (want 500)", hdbW.Code)
	}
	hdbBody := decodeBody2683(t, hdbW.Body.Bytes())
	if fmt.Sprint(hdbBody["code"]) != fmt.Sprint(code) || hdbBody["message"] != msg {
		t.Fatalf("CONTRACT_DRIFT: guard=%v handlerDB=%v", body, hdbBody)
	}
	fmt.Printf("CONTRACT_MATCH=1\n")
}

// TestNonAPIPassthrough2683 — R2：非 /api 路径（静态资源 / SPA fallback）不被守卫拦截。
func TestNonAPIPassthrough2683(t *testing.T) {
	gin.SetMode(gin.TestMode)
	database.SetDB(nil)

	var pc panicCounter2683
	engine := countedEngine2683(&pc)
	api := newAPIGroup(engine)
	api.GET("/probe/guard", func(c *gin.Context) { c.JSON(http.StatusOK, gin.H{"ok": true}) })

	engine.GET("/uploads/probe.txt", func(c *gin.Context) { c.String(http.StatusOK, "ok") })
	engine.NoRoute(func(c *gin.Context) { c.String(http.StatusOK, "spa") })

	staticW := doGet2683(engine, "/uploads/probe.txt")
	if staticW.Code != http.StatusOK || staticW.Body.String() != "ok" {
		t.Fatalf("NONAPI_HTTP=%d NONAPI_BODY=%q (want 200/ok)", staticW.Code, staticW.Body.String())
	}
	spaW := doGet2683(engine, "/orders/42")
	if spaW.Code != http.StatusOK || spaW.Body.String() != "spa" {
		t.Fatalf("SPA_HTTP=%d SPA_BODY=%q (want 200/spa)", spaW.Code, spaW.Body.String())
	}
	apiW := doGet2683(engine, "/api/probe/guard")
	if apiW.Code != http.StatusInternalServerError {
		t.Fatalf("API_HTTP=%d (want 500 — 守卫必须只作用于 /api)", apiW.Code)
	}
	fmt.Printf("NONAPI_HTTP=200\nNONAPI_BODY=ok\nGUARD_SCOPE_API_ONLY=1\n")
}

// TestDomainSweep2683 — R3：12 域真实 handler 负例。
//
// 绿样（挂守卫）：12/12 返回 500 + 50001，0 panic；
// 红样（同一批 handler，去掉守卫）：12/12 panic（证明它们确实会在无保护时崩）。
func TestDomainSweep2683(t *testing.T) {
	gin.SetMode(gin.TestMode)
	database.SetDB(nil)

	// 绿样：生产接线 newAPIGroup。
	var guardedPc panicCounter2683
	logBuf := captureLog2683(t)
	guardedEngine := countedEngine2683(&guardedPc)
	guardedAPI := newAPIGroup(guardedEngine)
	for _, probe := range domainProbes2683 {
		guardedAPI.GET(probe.path, probe.handle)
	}

	okCount := 0
	for _, probe := range domainProbes2683 {
		w := doGet2683(guardedEngine, "/api"+probe.path)
		if w.Code != http.StatusInternalServerError {
			t.Fatalf("%s %s GUARDED_HTTP=%d (want 500)", probe.id, probe.name, w.Code)
		}
		body := decodeBody2683(t, w.Body.Bytes())
		if fmt.Sprint(body["code"]) != fmt.Sprint(middleware.DBUnavailableCode) {
			t.Fatalf("%s %s DOMAIN_CODE=%v (want %d)", probe.id, probe.name, body["code"], middleware.DBUnavailableCode)
		}
		if body["message"] != middleware.DBUnavailableMessage {
			t.Fatalf("%s %s DOMAIN_MESSAGE=%v", probe.id, probe.name, body["message"])
		}
		okCount++
	}
	logHits := strings.Count(logBuf.String(), "stage=api-middleware")
	if logHits < len(domainProbes2683) {
		t.Fatalf("DOMAIN_LOG_HITS=%d (want >= %d)", logHits, len(domainProbes2683))
	}

	// 红样本：同一批 handler，无守卫 → 每个都必须 panic（Recovery 计数）。
	var redPc panicCounter2683
	redEngine := countedEngine2683(&redPc)
	redAPI := redEngine.Group("/api") // 故意不挂 RequireDatabase
	for _, probe := range domainProbes2683 {
		redAPI.GET(probe.path, probe.handle)
	}
	for _, probe := range domainProbes2683 {
		doGet2683(redEngine, "/api"+probe.path)
	}

	if got := guardedPc.count(); got != 0 {
		t.Fatalf("GUARDED_PANIC=%d (want 0)", got)
	}
	if got := redPc.count(); got != len(domainProbes2683) {
		t.Fatalf("UNGUARDED_PANIC=%d (want %d — 红样本必须全部 panic，不得放宽)", got, len(domainProbes2683))
	}

	fmt.Printf("DOMAINS_TOTAL=%d\nDOMAINS_OK=%d\nGUARDED_PANIC=0\nUNGUARDED_PANIC=%d\nDOMAIN_HTTP_500=%d\nDOMAIN_CODE_50001=%d\nDOMAIN_LOG_HITS_GE_12=1\n",
		len(domainProbes2683), okCount, redPc.count(), okCount, okCount)
}

// TestBackgroundServices2683 — R4：3 个后台服务在连接缺失时不 panic 启动，且 Stop() 不阻塞。
func TestBackgroundServices2683(t *testing.T) {
	gin.SetMode(gin.TestMode)
	database.SetDB(nil)

	logBuf := captureLog2683(t)

	panics := 0
	noPanic := func(label string, fn func()) {
		defer func() {
			if rec := recover(); rec != nil {
				panics++
				t.Fatalf("%s panicked: %v", label, rec)
			}
		}()
		fn()
	}

	autoConfirm := handlers.NewAutoConfirmService()
	noPanic("AutoConfirmService.Start", func() { autoConfirm.Start() })

	logistics := handlers.NewLogisticsMonitor()
	noPanic("LogisticsMonitor.Start", func() { logistics.Start() })

	noPanic("StartReservedOrderScheduler", func() { handlers.StartReservedOrderScheduler() })

	// Stop() 必须在「未启动」时立即返回（否则关机挂死）。
	stopWithin := func(label string, stop func()) {
		done := make(chan struct{})
		go func() {
			defer close(done)
			defer func() {
				if rec := recover(); rec != nil {
					t.Errorf("%s panicked: %v", label, rec)
				}
			}()
			stop()
		}()
		select {
		case <-done:
		case <-time.After(2 * time.Second):
			t.Fatalf("%s blocked >2s (关机挂死风险)", label)
		}
	}
	stopWithin("AutoConfirmService.Stop", autoConfirm.Stop)
	stopWithin("LogisticsMonitor.Stop", logistics.Stop)

	logText := logBuf.String()
	for _, token := range []string{
		"[AutoConfirm] database unavailable; service not started",
		"[LogisticsMonitor] database unavailable; monitor not started",
		"[ReservedOrderScheduler] database unavailable; scheduler not started",
	} {
		if !strings.Contains(logText, token) {
			t.Fatalf("SKIP_LOG_MISSING: %q (log=%q)", token, logText)
		}
	}

	fmt.Printf("AUTOCONFIRM_SKIP=1\nAUTOCONFIRM_STOP_OK=1\nLOGISTICS_SKIP=1\nLOGISTICS_STOP_OK=1\nRESERVED_SKIP=1\nSTART_PANIC=%d\n", panics)
}
