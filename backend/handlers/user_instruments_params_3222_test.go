package handlers

// #3222 R3 契约测试：GET /api/user/instruments 的 UUID 筛选参数必须 fail-closed。
//
// 旧行为（负例）：非法 category_id / site_id 直接进 Where → PG `uuid` 列报 22P02，
// 而 Count/Find 的 error 被丢弃 → 200 + 空列表 + total=0，把「参数写错」伪装成
// 「店里没有这个乐器」。本用例同时断言合法值过滤生效与非法值 400/40002。
//
// 测试库由环境变量提供（TUNELOOP_TEST_DB / POSTGRES_*）；不可达时
// testfixtures.GetTestDB 直接 Fatal（禁止 TUNELOOP_TEST_ALLOW_SKIP 假绿）。

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

type userInstruments3222Response struct {
	Code int `json:"code"`
	Data struct {
		List  []map[string]interface{} `json:"list"`
		Total int64                    `json:"total"`
	} `json:"data"`
}

func setupUserInstruments3222(t *testing.T, tenantID string) (*gin.Engine, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SeedTenantFK(t, db, tenantID)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", handler.ListInstruments)
	return router, db
}

func seedCategory3222(t *testing.T, db *gorm.DB, tenantID string) string {
	t.Helper()
	id := uuid.New().String()
	require.NoError(t, db.Create(&models.Category{
		ID:       id,
		TenantID: tenantID,
		Name:     "分类-" + id[:8],
		Level:    1,
		Visible:  true,
	}).Error)
	return id
}

// seedInstrument3222 建一件可租乐器，可指定分类与网点。
func seedInstrument3222(t *testing.T, db *gorm.DB, tenantID, sn string, categoryID, siteID string) string {
	t.Helper()
	id := uuid.New().String()
	inst := models.Instrument{
		ID:          id,
		TenantID:    tenantID,
		SN:          sn,
		StockStatus: "available",
		Pricing:     `{}`,
	}
	if categoryID != "" {
		category := categoryID
		inst.CategoryID = &category
	}
	if siteID != "" {
		site, err := uuid.Parse(siteID)
		require.NoError(t, err)
		inst.SiteID = &site
	}
	require.NoError(t, db.Create(&inst).Error)
	return id
}

func getInstruments3222(t *testing.T, router *gin.Engine, query string) (int, userInstruments3222Response) {
	t.Helper()
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/user/instruments?page=1&pageSize=50"+query, nil)
	router.ServeHTTP(w, req)

	var resp userInstruments3222Response
	// 错误响应没有 data.list/total；结构体零值容忍，只取 code。
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func TestUserInstrumentsParamValidation3222(t *testing.T) {
	tenantID := uuid.New().String()
	router, db := setupUserInstruments3222(t, tenantID)

	category1 := seedCategory3222(t, db, tenantID)
	category2 := seedCategory3222(t, db, tenantID)

	site1 := uuid.New().String()
	site2 := uuid.New().String()
	testfixtures.SeedSiteFK(t, db, site1, tenantID)
	testfixtures.SeedSiteFK(t, db, site2, tenantID)

	// A/B 属 C1+S1，C 属 C2+S2。
	seedInstrument3222(t, db, tenantID, "SN-PARAM-3222-A", category1, site1)
	seedInstrument3222(t, db, tenantID, "SN-PARAM-3222-B", category1, site1)
	seedInstrument3222(t, db, tenantID, "SN-PARAM-3222-C", category2, site2)

	code, all := getInstruments3222(t, router, "")
	require.Equal(t, http.StatusOK, code)
	require.Equal(t, int64(3), all.Data.Total, "fixture sanity: three available instruments")

	code, byCategory := getInstruments3222(t, router, "&category_id="+category1)
	require.Equal(t, http.StatusOK, code)
	token3222(t, "Q3_VALID_CATEGORY_TOTAL", byCategory.Data.Total, int64(2))

	code, bySite := getInstruments3222(t, router, "&site_id="+site1)
	require.Equal(t, http.StatusOK, code)
	token3222(t, "Q3_VALID_SITE_TOTAL", bySite.Data.Total, int64(2))

	badCategoryHTTP, badCategory := getInstruments3222(t, router, "&category_id=not-a-uuid")
	token3222(t, "Q3_BAD_CATEGORY_HTTP", badCategoryHTTP, http.StatusBadRequest)
	token3222(t, "Q3_BAD_CATEGORY_CODE", badCategory.Code, 40002)

	badSiteHTTP, badSite := getInstruments3222(t, router, "&site_id=not-a-uuid")
	token3222(t, "Q3_BAD_SITE_HTTP", badSiteHTTP, http.StatusBadRequest)
	token3222(t, "Q3_BAD_SITE_CODE", badSite.Code, 40002)

	// 负例：非法参数仍 200 且 total=0（旧行为「静默空列表」）的命中数必须为 0。
	silentEmpty := 0
	for _, c := range []struct {
		http  int
		total int64
	}{
		{badCategoryHTTP, badCategory.Data.Total},
		{badSiteHTTP, badSite.Data.Total},
	} {
		if c.http == http.StatusOK && c.total == 0 {
			silentEmpty++
		}
	}
	token3222(t, "Q3_BAD_PARAM_SILENT_EMPTY", silentEmpty, 0)
	token3222(t, "Q3_OK", 1, 1)
}

// 编译期守卫：token3222 由 rental_quote_3222_test.go 提供，本文件只消费。
var _ = assert.Equal
