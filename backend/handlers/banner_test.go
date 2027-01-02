package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func setupBannerRouter(t *testing.T) (*gin.Engine, string, string) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	userID := uuid.New().String()

	handler := NewBannerHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/admin/banners", handler.ListBanners)
	router.POST("/api/admin/banners", handler.CreateBanner)
	router.PUT("/api/admin/banners/:id", handler.UpdateBanner)
	router.DELETE("/api/admin/banners/:id", handler.DeleteBanner)
	router.GET("/api/public/banners", handler.GetPublicBanners)

	return router, tenantID, userID
}

func TestBanner_CRUD(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	if router == nil {
		return
	}

	// Create
	createBody := map[string]interface{}{
		"image_url":  "http://example.com/banner1.jpg",
		"link_url":   "http://example.com/link1",
		"title":      "Banner 1",
		"sort_order": 1,
		"status":     "active",
	}
	jsonBody, _ := json.Marshal(createBody)
	req := httptest.NewRequest("POST", "/api/admin/banners", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusCreated, w.Code)
	var createResp struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &createResp)
	require.NoError(t, err)
	assert.Equal(t, 20000, createResp.Code)
	assert.NotEmpty(t, createResp.Data["id"])
	bannerID := createResp.Data["id"].(string)

	// List
	req = httptest.NewRequest("GET", "/api/admin/banners", nil)
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	assert.Equal(t, http.StatusOK, w.Code)
	var listResp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	err = json.Unmarshal(w.Body.Bytes(), &listResp)
	require.NoError(t, err)
	assert.Equal(t, 20000, listResp.Code)
	assert.Equal(t, 1, len(listResp.Data.List))

	// Update
	updateBody := map[string]interface{}{
		"title": "Updated Banner",
	}
	jsonBody, _ = json.Marshal(updateBody)
	req = httptest.NewRequest("PUT", "/api/admin/banners/"+bannerID, bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	assert.Equal(t, http.StatusOK, w.Code)

	// List active (public)
	req = httptest.NewRequest("GET", "/api/public/banners", nil)
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	assert.Equal(t, http.StatusOK, w.Code)
	var publicResp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	err = json.Unmarshal(w.Body.Bytes(), &publicResp)
	require.NoError(t, err)
	assert.Equal(t, 20000, publicResp.Code)
	assert.Equal(t, 1, len(publicResp.Data.List))
	assert.Equal(t, "Updated Banner", publicResp.Data.List[0]["title"])

	// Delete
	req = httptest.NewRequest("DELETE", "/api/admin/banners/"+bannerID, nil)
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	assert.Equal(t, http.StatusOK, w.Code)

	// Verify empty after delete
	req = httptest.NewRequest("GET", "/api/admin/banners", nil)
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	assert.Equal(t, http.StatusOK, w.Code)
	err = json.Unmarshal(w.Body.Bytes(), &listResp)
	require.NoError(t, err)
	assert.Equal(t, 20000, listResp.Code)
	assert.Equal(t, 0, len(listResp.Data.List))
}

// TestBanner_PartialUpdatePreservesSortOrder 覆盖 #2215：
// 状态启停（仅 {status}）不得把 sort_order 重置为 0；显式 {sort_order} 仍须生效。
func TestBanner_PartialUpdatePreservesSortOrder(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	if router == nil {
		return
	}

	// 创建 sort_order=5
	createBody := map[string]interface{}{
		"image_url":  "http://example.com/banner-sort.jpg",
		"sort_order": 5,
		"status":     "active",
	}
	jsonBody, _ := json.Marshal(createBody)
	req := httptest.NewRequest("POST", "/api/admin/banners", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusCreated, w.Code)
	var createResp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &createResp))
	bannerID := createResp.Data["id"].(string)

	readSortOrder := func() float64 {
		r := httptest.NewRequest("GET", "/api/admin/banners", nil)
		ww := httptest.NewRecorder()
		router.ServeHTTP(ww, r)
		var resp struct {
			Data struct {
				List []map[string]interface{} `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(ww.Body.Bytes(), &resp))
		require.Equal(t, 1, len(resp.Data.List))
		return resp.Data.List[0]["sort_order"].(float64)
	}

	// 部分更新：仅 status（模拟 PC 状态启停）→ sort_order 必须保持 5
	partial, _ := json.Marshal(map[string]interface{}{"status": "inactive"})
	req = httptest.NewRequest("PUT", "/api/admin/banners/"+bannerID, bytes.NewBuffer(partial))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	assert.Equal(t, float64(5), readSortOrder(), "partial update must preserve sort_order")

	// 显式 sort_order 更新仍生效
	explicit, _ := json.Marshal(map[string]interface{}{"sort_order": 9})
	req = httptest.NewRequest("PUT", "/api/admin/banners/"+bannerID, bytes.NewBuffer(explicit))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	assert.Equal(t, float64(9), readSortOrder(), "explicit sort_order update must apply")
}

// --- #3874: missing/corrupt file fallback ratio, file_exists, stable order ---

func setupBannerMediaDir3874(t *testing.T) string {
	t.Helper()
	orig, err := os.Getwd()
	require.NoError(t, err)
	root := t.TempDir()
	mediaDir := filepath.Join(root, "uploads", "media")
	require.NoError(t, os.MkdirAll(mediaDir, 0o755))
	require.NoError(t, os.Chdir(root))
	t.Cleanup(func() { _ = os.Chdir(orig) })
	return mediaDir
}

func writeBannerPNG3874(t *testing.T, path string, width, height int) {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, width, height))
	f, err := os.Create(path)
	require.NoError(t, err)
	require.NoError(t, png.Encode(f, img))
	require.NoError(t, f.Close())
}

func seedBanner3874(t *testing.T, b models.Banner) {
	t.Helper()
	if b.ID == "" {
		b.ID = uuid.New().String()
	}
	if b.TenantID == "" {
		b.TenantID = uuid.New().String()
	}
	if b.Status == "" {
		b.Status = "active"
	}
	require.NoError(t, database.GetDB().Create(&b).Error)
}

func getPublicBanners3874(t *testing.T, router *gin.Engine) []map[string]interface{} {
	t.Helper()
	req := httptest.NewRequest("GET", "/api/public/banners", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List
}

func getAdminBanners3874(t *testing.T, router *gin.Engine) []map[string]interface{} {
	t.Helper()
	req := httptest.NewRequest("GET", "/api/admin/banners", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List
}

func TestBanner_PublicMissingFileFallbackRatio3874(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	_ = setupBannerMediaDir3874(t)

	seedBanner3874(t, models.Banner{
		ImageURL: "/uploads/media/missing-3874.webp",
		Status:   "active",
	})

	list := getPublicBanners3874(t, router)
	require.Len(t, list, 1)
	ratio, ok := list[0]["aspect_ratio"].(float64)
	good := ok && ratio > 0 && assert.InDelta(t, DefaultBannerAspectRatio, ratio, 1e-6)
	fmt.Printf("#3874 BANNER_MISSING_FILE_FALLBACK_RATIO=%d\n", boolInt3874(good))
	require.True(t, good, "missing file must fall back to 750/456, got %v", list[0]["aspect_ratio"])
}

func TestBanner_PublicDecodeFailureFallbackRatio3874(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	mediaDir := setupBannerMediaDir3874(t)
	require.NoError(t, os.WriteFile(filepath.Join(mediaDir, "corrupt-3874.webp"), []byte("not-an-image"), 0o644))

	seedBanner3874(t, models.Banner{
		ImageURL: "/uploads/media/corrupt-3874.webp",
		Status:   "active",
	})

	list := getPublicBanners3874(t, router)
	require.Len(t, list, 1)
	ratio, ok := list[0]["aspect_ratio"].(float64)
	good := ok && ratio > 0 && assert.InDelta(t, DefaultBannerAspectRatio, ratio, 1e-6)
	fmt.Printf("#3874 BANNER_CORRUPT_FILE_FALLBACK_RATIO=%d\n", boolInt3874(good))
	require.True(t, good, "undecodable file must fall back to 750/456, got %v", list[0]["aspect_ratio"])
}

func TestBanner_PublicValidFileRatio3874(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	mediaDir := setupBannerMediaDir3874(t)
	writeBannerPNG3874(t, filepath.Join(mediaDir, "wide-3874.png"), 750, 456)
	writeBannerPNG3874(t, filepath.Join(mediaDir, "wide3x1-3874.png"), 300, 100)

	idWide := uuid.New().String()
	idThreeOne := uuid.New().String()
	seedBanner3874(t, models.Banner{ID: idWide, ImageURL: "/uploads/media/wide-3874.png", SortOrder: 1, Status: "active"})
	seedBanner3874(t, models.Banner{ID: idThreeOne, ImageURL: "/uploads/media/wide3x1-3874.png", SortOrder: 2, Status: "active"})

	list := getPublicBanners3874(t, router)
	require.Len(t, list, 2)
	byID := map[string]float64{}
	for _, row := range list {
		id, _ := row["id"].(string)
		ratio, _ := row["aspect_ratio"].(float64)
		byID[id] = ratio
	}
	good := assert.InDelta(t, 750.0/456.0, byID[idWide], 1e-6) &&
		assert.InDelta(t, 3.0, byID[idThreeOne], 1e-6)
	fmt.Printf("#3874 BANNER_VALID_FILE_RATIO=%d\n", boolInt3874(good))
	require.True(t, good, "valid files must keep their true ratio, got %v", byID)
}

func TestBanner_AdminListFileExistsFlag3874(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	mediaDir := setupBannerMediaDir3874(t)
	writeBannerPNG3874(t, filepath.Join(mediaDir, "exists-3874.png"), 100, 100)

	seedBanner3874(t, models.Banner{ImageURL: "/uploads/media/missing-admin-3874.webp", SortOrder: 1})
	seedBanner3874(t, models.Banner{ImageURL: "/uploads/media/exists-3874.png", SortOrder: 2})
	seedBanner3874(t, models.Banner{ImageURL: "https://cdn.example.com/ext-3874.jpg", SortOrder: 3})

	list := getAdminBanners3874(t, router)
	require.Len(t, list, 3)

	var missing, exists, external interface{}
	for _, row := range list {
		switch row["image_url"] {
		case "/uploads/media/missing-admin-3874.webp":
			missing = row["file_exists"]
		case "/uploads/media/exists-3874.png":
			exists = row["file_exists"]
		case "https://cdn.example.com/ext-3874.jpg":
			external = row["file_exists"]
		}
	}
	good := missing == false && exists == true && external == true
	fmt.Printf("#3874 BANNER_ADMIN_FILE_EXISTS_FLAG=%d\n", boolInt3874(good))
	require.True(t, good, "file_exists mismatch: missing=%v exists=%v external=%v", missing, exists, external)
}

func TestBanner_ListSortTieBreakStable3874(t *testing.T) {
	router, _, _ := setupBannerRouter(t)
	_ = setupBannerMediaDir3874(t)

	t1 := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	t2 := t1.Add(time.Minute)
	idB := "b0000000-0000-0000-0000-000000000001"
	idA := "a0000000-0000-0000-0000-000000000002"
	idC := "c0000000-0000-0000-0000-000000000003"
	// Same sort_order=0 for all; created_at differs; last two share created_at
	// and are separated by id ascending.
	seedBanner3874(t, models.Banner{ID: idB, ImageURL: "https://cdn.example.com/b-3874.jpg", SortOrder: 0, CreatedAt: t1, UpdatedAt: t1})
	seedBanner3874(t, models.Banner{ID: idC, ImageURL: "https://cdn.example.com/c-3874.jpg", SortOrder: 0, CreatedAt: t2, UpdatedAt: t2})
	seedBanner3874(t, models.Banner{ID: idA, ImageURL: "https://cdn.example.com/a-3874.jpg", SortOrder: 0, CreatedAt: t2, UpdatedAt: t2})

	want := []string{idB, idA, idC}
	admin1 := getAdminBanners3874(t, router)
	admin2 := getAdminBanners3874(t, router)
	// All seeded rows are active, so public must expose the same stable order.
	public1 := getPublicBanners3874(t, router)

	ids := func(rows []map[string]interface{}) []string {
		out := make([]string, 0, len(rows))
		for _, row := range rows {
			id, _ := row["id"].(string)
			out = append(out, id)
		}
		return out
	}
	good := assert.Equal(t, want, ids(admin1)) &&
		assert.Equal(t, want, ids(admin2)) &&
		assert.Equal(t, want, ids(public1))
	fmt.Printf("#3874 BANNER_SORT_TIEBREAK_STABLE=%d\n", boolInt3874(good))
	require.True(t, good, "tie-break order must be stable: admin1=%v admin2=%v public=%v", ids(admin1), ids(admin2), ids(public1))
}

func boolInt3874(v bool) int {
	if v {
		return 1
	}
	return 0
}
