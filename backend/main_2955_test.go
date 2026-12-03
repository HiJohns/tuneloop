package main

// #2955：把 `GetBrandConfig` 接到**生产注册树**上，并用真实 HTTP 断言
// docs/spec/api/api.md §3.1 的四字段契约。
//
// 为什么不测 test-only router：`setupAPIRoutes` 是生产唯一的路由装配函数
// （与 main_2683_test.go 同口径）。只测 handler 会让「生产上根本没注册」这类缺陷
// 继续隐身（#2879 的教训）。
//
// 数据库：本用例需要一次性 PG（`RequireDatabase()` 守卫 + handler 构造）。
// 与 #2949 F5 同思路，测试自举测试库（缺失则建库），绝不连非测试库。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/services"
)

const brandConfigPath2955 = "/api/common/brand-config"

// brandConfigTestDBName2955 resolves the test database like the rest of the
// suite (TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop_test_2955) and refuses
// anything that is not a test namespace.
func brandConfigTestDBName2955() string {
	name := strings.TrimSpace(os.Getenv("TUNELOOP_TEST_DB"))
	if name == "" {
		name = strings.TrimSpace(os.Getenv("TUNELOOP_DB"))
	}
	if name == "" {
		name = "tuneloop_test_2955"
	}
	return name
}

// ensureBrandConfigTestDB2955 creates the test database when it is missing so
// the suite does not depend on another package's TestMain having run first.
func ensureBrandConfigTestDB2955(t *testing.T) {
	t.Helper()
	name := brandConfigTestDBName2955()
	// Safety guard: never create/drop anything outside the test namespace.
	if !strings.HasPrefix(name, "tuneloop_test") {
		t.Fatalf("refusing to run against non-test database %q (must start with tuneloop_test)", name)
	}

	cfg := database.LoadConfig()
	maintenance := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=postgres sslmode=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.Password, cfg.SSLMode)
	admin, err := gorm.Open(gormPostgres.Open(maintenance), &gorm.Config{})
	require.NoError(t, err, "maintenance connection for test DB bootstrap")

	var exists bool
	require.NoError(t, admin.Raw("SELECT EXISTS(SELECT 1 FROM pg_database WHERE datname = ?)", name).
		Scan(&exists).Error)
	if !exists {
		require.NoError(t, admin.Exec(`CREATE DATABASE "`+strings.ReplaceAll(name, `"`, `""`)+`"`).Error,
			"create test database %s", name)
	}
	if sqlDB, dbErr := admin.DB(); dbErr == nil {
		_ = sqlDB.Close()
	}

	// Standalone `go test` runs of the main package have no TestMain to point the
	// config at a test database.
	t.Setenv("TUNELOOP_DB", name)
	t.Setenv("TUNELOOP_TEST_DB", name)
	// NewIAMService log.Fatal()s without credentials (it would kill the process,
	// not fail the test). Provide inert defaults; nothing calls IAM here.
	if os.Getenv("IAM_NAMESPACE") == "" {
		t.Setenv("IAM_NAMESPACE", "test-ns")
	}
	if os.Getenv("IAM_SECRET") == "" {
		t.Setenv("IAM_SECRET", "test-secret-2955")
	}
}

// brandConfigEngine2955 builds the production route tree on top of a real DB.
func brandConfigEngine2955(t *testing.T) *gin.Engine {
	t.Helper()
	ensureBrandConfigTestDB2955(t)
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)
	database.SetDB(db)

	gin.SetMode(gin.TestMode)
	engine := gin.New()
	require.NotPanics(t, func() {
		setupAPIRoutes(engine, services.NewIAMService(), services.NewPermissionRegistry())
	}, "setupAPIRoutes must build the production tree in the test environment")
	return engine
}

func getBrandConfig2955(t *testing.T, engine *gin.Engine, target string) *httptest.ResponseRecorder {
	t.Helper()
	w := httptest.NewRecorder()
	engine.ServeHTTP(w, httptest.NewRequest(http.MethodGet, target, nil))
	return w
}

func decodeBrandConfig2955(t *testing.T, w *httptest.ResponseRecorder) (int, map[string]interface{}, string) {
	t.Helper()
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "decode body %q", w.Body.String())
	brandName := ""
	if v, ok := resp.Data["brand_name"].(string); ok {
		brandName = v
	}
	return resp.Code, resp.Data, brandName
}

// TestBrandConfig2955_RouteWired proves the endpoint exists on the production
// route tree and answers the documented contract.
func TestBrandConfig2955_RouteWired(t *testing.T) {
	engine := brandConfigEngine2955(t)

	routeFound := 0
	for _, r := range engine.Routes() {
		if r.Method == http.MethodGet && r.Path == brandConfigPath2955 {
			routeFound = 1
		}
	}

	w := getBrandConfig2955(t, engine, brandConfigPath2955)
	code, data, brandName := decodeBrandConfig2955(t, w)

	t.Logf("ROUTES_HAS_BRAND=%d", routeFound)
	t.Logf("HTTP_STATUS=%d", w.Code)
	t.Logf("CODE=%d", code)
	t.Logf("DATA_KEYS=%d", len(data))
	t.Logf("DEFAULT_BRAND_NAME=%s", brandName)

	assert.Equal(t, 1, routeFound, "生产注册树必须含 GET %s", brandConfigPath2955)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	assert.Equal(t, 20000, code, "body=%s", w.Body.String())
	assert.Len(t, data, 4, "文档契约只允许 4 个字段")
	assert.Equal(t, "TuneLoop", brandName)
}

// TestBrandConfig2955_Contract pins the client_id fallback rules and proves the
// wire shape never leaks `id`.
func TestBrandConfig2955_Contract(t *testing.T) {
	engine := brandConfigEngine2955(t)

	docKeys := []string{"primary_color", "logo_url", "brand_name", "support_phone"}
	cases := []struct {
		name string
		url  string
		want string
	}{
		{"empty", brandConfigPath2955, "TuneLoop"},
		{"default", brandConfigPath2955 + "?client_id=default", "TuneLoop"},
		{"pro", brandConfigPath2955 + "?client_id=tuneloop-pro", "TuneLoop Pro"},
		{"unknown", brandConfigPath2955 + "?client_id=does-not-exist", "TuneLoop"},
	}

	unknownFallback := 0
	proName := ""
	idAbsent := 1

	for _, tc := range cases {
		w := getBrandConfig2955(t, engine, tc.url)
		code, data, brandName := decodeBrandConfig2955(t, w)
		require.Equal(t, http.StatusOK, w.Code, "%s: body=%s", tc.name, w.Body.String())
		require.Equal(t, 20000, code, "%s: body=%s", tc.name, w.Body.String())
		assert.Equal(t, tc.want, brandName, "%s: brand_name", tc.name)

		assert.Len(t, data, 4, "%s: 文档契约只允许 4 个字段", tc.name)
		for _, key := range docKeys {
			_, ok := data[key]
			assert.True(t, ok, "%s: response must contain %s", tc.name, key)
		}
		if _, leaked := data["id"]; leaked {
			idAbsent = 0
			t.Errorf("%s: response must not leak id", tc.name)
		}

		switch tc.name {
		case "unknown":
			if brandName == "TuneLoop" {
				unknownFallback = 1
			}
		case "pro":
			proName = brandName
		}
	}

	t.Logf("UNKNOWN_FALLBACK=%d", unknownFallback)
	t.Logf("PRO_BRAND_NAME=%s", proName)
	t.Logf("ID_KEY_ABSENT=%d", idAbsent)

	assert.Equal(t, 1, unknownFallback, "未知 client_id 必须回落 default")
	assert.Equal(t, "TuneLoop Pro", proName)
	assert.Equal(t, 1, idAbsent, "响应不得携带 id")
}
