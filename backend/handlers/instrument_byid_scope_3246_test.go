package handlers

// #3246: by-ID instrument read/write endpoints must reuse the single visibility
// predicate introduced by #3241 (loadInstrumentForWrite / resolveInstrumentScope).
// Same-tenant out-of-scope targets return 403/40300 (zero writes); cross-tenant
// targets keep 404 (no existence leak); batch endpoints stay 200 partial-success
// with failed[].reason="access denied"; lost/restore unify unknown/cross-tenant/
// out-of-scope at 403 and never fail-open on NULL current_site_id.
//
// Machine-readable tokens (verified by scripts/verify-3246.sh):
//   R1 ST_* / BST_*          R2 BP_*
//   R3 SC_*                  R4 MW_*
//   R5 LR_* / RS_*           R6 RD_*
//   R7 NW_*                  R8 DI_*

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"github.com/xuri/excelize/v2"
)

func token3246(name string, v int) { fmt.Printf("%s=%d\n", name, v) }

func flag3246(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

type byIDScopeFixture3246 struct {
	tenantID string
	orgA     string
	orgB     string
	siteA    string
	siteB    string
	staffA   string
	staffB   string
	adminA   string
	multi    string
}

func newByIDScopeFixture3246(t *testing.T) (byIDScopeFixture3246, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Fatal("test database unavailable")
	}
	fx := byIDScopeFixture3246{
		tenantID: uuid.NewString(),
		orgA:     uuid.NewString(),
		orgB:     uuid.NewString(),
		siteA:    uuid.NewString(),
		siteB:    uuid.NewString(),
		staffA:   uuid.NewString(),
		staffB:   uuid.NewString(),
		adminA:   uuid.NewString(),
		multi:    uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, fx.tenantID)
	for _, s := range []struct{ id, org, name string }{
		{fx.siteA, fx.orgA, "3246-A"},
		{fx.siteB, fx.orgB, "3246-B"},
	} {
		require.NoError(t, db.Create(&models.Site{
			ID: s.id, TenantID: fx.tenantID, OrgID: s.org, Name: s.name, Type: "normal", Status: "active",
		}).Error)
	}
	for _, u := range []struct{ id, org, name string }{
		{fx.staffA, fx.orgA, "staffA"},
		{fx.staffB, fx.orgB, "staffB"},
		{fx.adminA, fx.orgA, "adminA"},
		{fx.multi, fx.orgA, "multi"},
	} {
		require.NoError(t, db.Create(&models.User{
			ID: u.id, IAMSub: u.id, TenantID: fx.tenantID, OrgID: u.org,
			Username: "u3246" + uuid.NewString()[:6], Name: u.name, Role: "STAFF", Status: "active",
		}).Error)
	}
	mkMember := func(siteID, userID string) {
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: fx.tenantID, SiteID: siteID, UserID: userID,
			Role: "site_member", Roles: []string{"site_member"}, Status: "active",
		}).Error)
	}
	mkMember(fx.siteA, fx.staffA)
	mkMember(fx.siteB, fx.staffB)
	mkMember(fx.siteA, fx.multi)
	mkMember(fx.siteB, fx.multi)
	return fx, db
}

func siteUUID3246(s string) *uuid.UUID {
	parsed, err := uuid.Parse(s)
	if err != nil {
		return nil
	}
	return &parsed
}

func newInstrument3246(t *testing.T, db *gorm.DB, tenantID, orgID, siteID, sn, status string) string {
	t.Helper()
	org := orgID
	id := uuid.NewString()
	require.NoError(t, db.Create(&models.Instrument{
		ID: id, TenantID: tenantID, OrgID: &org, SN: sn + "-" + uuid.NewString()[:6],
		StockStatus: status, SiteID: siteUUID3246(siteID), CurrentSiteID: siteUUID3246(siteID),
	}).Error)
	return id
}

func actorMemberA3246(fx byIDScopeFixture3246) testutil.TestActor {
	return testutil.MakeSiteMember(fx.tenantID, fx.orgA, fx.staffA)
}
func actorMemberB3246(fx byIDScopeFixture3246) testutil.TestActor {
	return testutil.MakeSiteMember(fx.tenantID, fx.orgB, fx.staffB)
}
func actorAdminA3246(fx byIDScopeFixture3246) testutil.TestActor {
	return testutil.MakeSiteAdmin(fx.tenantID, fx.orgA, fx.adminA)
}

// router3246 mounts handlers behind an identity + ExplicitTenantScope middleware
// chain and injects a temp-dir media storage so tests never touch repo uploads.
func router3246(t *testing.T, actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	t.Helper()
	r := gin.New()
	storage := services.NewLocalStorageAt(t.TempDir())
	r.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Set("media_storage", storage)
		if db := testfixtures.GetTestDB(t); db != nil {
			c.Set("db", db)
		}
		c.Next()
	}, middleware.ExplicitTenantScope())
	register(r)
	return r
}

func callJSON3246(t *testing.T, r *gin.Engine, method, path, body string) (int, []byte) {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w.Code, w.Body.Bytes()
}

func instrumentRows3246(t *testing.T, db *gorm.DB, id string) models.Instrument {
	t.Helper()
	var row models.Instrument
	require.NoError(t, db.Where("id = ?", id).First(&row).Error)
	return row
}

func seedMedia3246(t *testing.T, db *gorm.DB, tenantID, orgID, instID, batchID, storageKey string) {
	t.Helper()
	require.NoError(t, db.Create(&models.InstrumentMedia{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, InstrumentID: &instID,
		BatchID: batchID, BatchType: "display", FileName: "a.jpg", FileType: "image",
		StorageKey: storageKey, IsDisplay: false,
	}).Error)
}

func instrumentationPng3246() []byte {
	// 1x1 transparent PNG; enough for multipart validity checks.
	return []byte{
		0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
		0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
		0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
		0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
		0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
		0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
	}
}

func multipartFile3246(t *testing.T, fields map[string]string, fileField, filename string, content []byte) (*bytes.Buffer, string) {
	t.Helper()
	var buf bytes.Buffer
	w := multipart.NewWriter(&buf)
	for k, v := range fields {
		require.NoError(t, w.WriteField(k, v))
	}
	part, err := w.CreateFormFile(fileField, filename)
	require.NoError(t, err)
	_, err = io.Copy(part, bytes.NewReader(content))
	require.NoError(t, err)
	require.NoError(t, w.Close())
	return &buf, w.FormDataContentType()
}

func callMultipart3246(t *testing.T, r *gin.Engine, method, path string, body io.Reader, contentType string) (int, []byte) {
	t.Helper()
	req := httptest.NewRequest(method, path, body)
	req.Header.Set("Content-Type", contentType)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w.Code, w.Body.Bytes()
}

func TestInstrumentByIDScope3246Status(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "ST-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "ST-IB", models.StockStatusAvailable)

	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.PUT("/instruments/:id/status", UpdateInstrumentStatus)
		r.PUT("/instruments/batch/status", BatchUpdateInstrumentStatus)
	})

	code, _ := callJSON3246(t, memberRouter, http.MethodPut, "/instruments/"+ia+"/status", `{"stock_status":"maintenance"}`)
	token3246("ST_OWN_HTTP", code)
	rowIA := instrumentRows3246(t, db, ia)
	token3246("ST_OWN_APPLIED", flag3246(rowIA.StockStatus == models.StockStatusMaintenance))

	code, _ = callJSON3246(t, memberRouter, http.MethodPut, "/instruments/"+ib+"/status", `{"stock_status":"maintenance"}`)
	token3246("ST_OTHER_HTTP", code)
	rowIB := instrumentRows3246(t, db, ib)
	token3246("ST_OTHER_UNCHANGED", flag3246(rowIB.StockStatus == models.StockStatusAvailable))

	// site_admin A (no site_members row, org scope) must also be denied on site B.
	adminRouter := router3246(t, actorAdminA3246(fx), func(r *gin.Engine) {
		r.PUT("/instruments/:id/status", UpdateInstrumentStatus)
	})
	adminCode, _ := callJSON3246(t, adminRouter, http.MethodPut, "/instruments/"+ib+"/status", `{"stock_status":"maintenance"}`)
	require.Equal(t, http.StatusForbidden, adminCode, "site_admin of org A must be denied on site B")

	code, body := callJSON3246(t, memberRouter, http.MethodPut, "/instruments/batch/status",
		`{"ids":["`+ia+`","`+ib+`"],"status":"archived"}`)
	require.Equal(t, http.StatusOK, code, string(body))
	var batchResp struct {
		Data struct {
			Updated int `json:"updated"`
			Failed  []struct {
				ID     string `json:"id"`
				Reason string `json:"reason"`
			} `json:"failed"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &batchResp))
	token3246("BST_OWN_UPDATED", flag3246(batchResp.Data.Updated == 1))
	otherFailed, reasonAD := 0, 0
	for _, f := range batchResp.Data.Failed {
		if f.ID == ib {
			otherFailed = 1
			if f.Reason == "access denied" {
				reasonAD = 1
			}
		}
	}
	token3246("BST_OTHER_FAILED", otherFailed)
	rowIB = instrumentRows3246(t, db, ib)
	token3246("BST_OTHER_UNCHANGED", flag3246(rowIB.StockStatus == models.StockStatusAvailable))
	token3246("BST_OTHER_REASON_AD", reasonAD)

	require.Equal(t, http.StatusOK, code)
	require.Equal(t, 1, batchResp.Data.Updated)
	require.Equal(t, 1, otherFailed)
	require.Equal(t, 1, reasonAD)
}

func TestInstrumentByIDScope3246BatchPricing(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "BP-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "BP-IB", models.StockStatusAvailable)

	// Merchant root (merchant_admin: tid==oid==OM, no site) owns IM.
	orgM := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, orgM)
	org := orgM
	im := uuid.NewString()
	require.NoError(t, db.Create(&models.Instrument{
		ID: im, TenantID: orgM, OrgID: &org, SN: "BP-IM-" + uuid.NewString()[:6],
		StockStatus: models.StockStatusAvailable,
	}).Error)

	adminRouter := router3246(t, actorAdminA3246(fx), func(r *gin.Engine) {
		r.PUT("/instruments/batch-pricing", BatchSetInstrumentPricing)
	})
	callBatch := func(r *gin.Engine, body string) (int, []byte) {
		return callJSON3246(t, r, http.MethodPut, "/instruments/batch-pricing", body)
	}
	type batchPricingResp3246 struct {
		Code int `json:"code"`
		Data struct {
			Updated int `json:"updated"`
			Failed  []struct {
				ID     string `json:"id"`
				Reason string `json:"reason"`
			} `json:"failed"`
		} `json:"data"`
	}

	code, body := callBatch(adminRouter, `{"items":[{"id":"`+ia+`","base_daily_rate":55}]}`)
	require.Equal(t, http.StatusOK, code, string(body))
	var resp batchPricingResp3246
	require.NoError(t, json.Unmarshal(body, &resp))
	token3246("BP_OWN_UPDATED", flag3246(resp.Data.Updated == 1))
	rowIA := instrumentRows3246(t, db, ia)
	token3246("BP_OWN_RATE_APPLIED", flag3246(rowIA.BaseDailyRate != nil && *rowIA.BaseDailyRate == models.FromYuan(55)))

	rowIBBefore := instrumentRows3246(t, db, ib)
	resp = batchPricingResp3246{}
	code, body = callBatch(adminRouter, `{"items":[{"id":"`+ib+`","base_daily_rate":77}]}`)
	require.Equal(t, http.StatusOK, code, string(body))
	require.NoError(t, json.Unmarshal(body, &resp))
	otherFailed, reasonAD := 0, 0
	for _, f := range resp.Data.Failed {
		if f.ID == ib {
			otherFailed = 1
			if f.Reason == "access denied" {
				reasonAD = 1
			}
		}
	}
	token3246("BP_OTHER_FAILED", otherFailed)
	rowIBAfter := instrumentRows3246(t, db, ib)
	token3246("BP_OTHER_RATE_UNCHANGED", flag3246(rowIBBefore.BaseDailyRate == nil && rowIBAfter.BaseDailyRate == nil))
	token3246("BP_OTHER_REASON_AD", reasonAD)

	merchant := testutil.TestActor{TenantID: orgM, OrgID: orgM, UserID: uuid.NewString(), Role: "OWNER"}
	merchantRouter := router3246(t, merchant, func(r *gin.Engine) {
		r.PUT("/instruments/batch-pricing", BatchSetInstrumentPricing)
	})
	code, body = callBatch(merchantRouter, `{"items":[{"id":"`+im+`","base_daily_rate":100}]}`)
	token3246("BP_MERCHANT_ROOT_HTTP", code)
	require.Equal(t, http.StatusOK, code, string(body))
	resp = batchPricingResp3246{}
	require.NoError(t, json.Unmarshal(body, &resp))
	require.Equal(t, 1, resp.Data.Updated, "merchant_admin must update its root-org instrument")
}

func TestInstrumentByIDScope3246Scrap(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "SC-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "SC-IB", models.StockStatusAvailable)

	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.POST("/instruments/:id/scrap", ScrapInstrument)
	})
	code, _ := callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ia+"/scrap", `{}`)
	token3246("SC_OWN_HTTP", code)
	rowIA := instrumentRows3246(t, db, ia)
	token3246("SC_OWN_ARCHIVED", flag3246(rowIA.StockStatus == models.StockStatusArchived))

	code, _ = callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/scrap", `{}`)
	token3246("SC_OTHER_HTTP", code)
	rowIB := instrumentRows3246(t, db, ib)
	token3246("SC_OTHER_AVAILABLE", flag3246(rowIB.StockStatus == models.StockStatusAvailable))

	otherTenant := uuid.NewString()
	otherOrg := uuid.NewString()
	crossActor := testutil.MakeSiteAdmin(otherTenant, otherOrg, uuid.NewString())
	crossRouter := router3246(t, crossActor, func(r *gin.Engine) {
		r.POST("/instruments/:id/scrap", ScrapInstrument)
	})
	code, _ = callJSON3246(t, crossRouter, http.MethodPost, "/instruments/"+ib+"/scrap", `{}`)
	token3246("SC_XTENANT_HTTP", code)

	require.Equal(t, http.StatusNotFound, code)
}

func TestInstrumentByIDScope3246MediaWrites(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "MW-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "MW-IB", models.StockStatusAvailable)
	batchA, batchB := uuid.NewString(), uuid.NewString()
	keyA, keyB := "media-ia.jpg", "media-ib.jpg"
	seedMedia3246(t, db, fx.tenantID, fx.orgA, ia, batchA, keyA)
	seedMedia3246(t, db, fx.tenantID, fx.orgB, ib, batchB, keyB)

	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.POST("/instruments/:id/media", CreateInstrumentMedia)
		r.PUT("/instruments/:id/media/display", SetMediaDisplay)
		r.DELETE("/instruments/:id/media/:batch_id", DeleteMediaBatch)
		r.DELETE("/instruments/:id/media/key/*storage_key", DeleteSingleMedia)
		r.POST("/instruments/:id/display-image", UploadDisplayImage)
		r.POST("/instruments/:id/cover-image", UploadCoverImage)
	})

	code, body := callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ia+"/media",
		`{"batch_type":"shipping","files":[{"file_key":"own-3246.jpg","file_type":"image","sort_order":1}]}`)
	token3246("MW_OWN_CREATE_HTTP", code)
	require.Equal(t, http.StatusOK, code, string(body))

	var ibMediaBefore int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ?", ib).Count(&ibMediaBefore).Error)
	code, _ = callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/media",
		`{"batch_type":"shipping","files":[{"file_key":"other-3246.jpg","file_type":"image","sort_order":1}]}`)
	token3246("MW_CREATE_OTHER_HTTP", code)
	var ibMediaAfter int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ?", ib).Count(&ibMediaAfter).Error)
	token3246("MW_CREATE_OTHER_ROWS", int(ibMediaAfter-ibMediaBefore))

	code, _ = callJSON3246(t, memberRouter, http.MethodPut, "/instruments/"+ib+"/media/display",
		`{"batch_id":"`+batchB+`"}`)
	token3246("MW_DISPLAY_OTHER_HTTP", code)
	var ibMedia models.InstrumentMedia
	require.NoError(t, db.Where("instrument_id = ? AND batch_id = ?", ib, batchB).First(&ibMedia).Error)
	token3246("MW_DISPLAY_OTHER_UNCHANGED", flag3246(!ibMedia.IsDisplay))

	ibBefore := instrumentRows3246(t, db, ib)

	code, _ = callJSON3246(t, memberRouter, http.MethodDelete, "/instruments/"+ib+"/media/"+batchB, "")
	token3246("MW_DELBATCH_OTHER_HTTP", code)
	var keptBatch int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ? AND batch_id = ?", ib, batchB).Count(&keptBatch).Error)
	token3246("MW_DELBATCH_OTHER_KEPT", flag3246(keptBatch == 1))

	code, _ = callJSON3246(t, memberRouter, http.MethodDelete, "/instruments/"+ib+"/media/key/"+keyB, "")
	token3246("MW_DELKEY_OTHER_HTTP", code)
	var keptKey int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ? AND storage_key = ?", ib, keyB).Count(&keptKey).Error)
	token3246("MW_DELKEY_OTHER_KEPT", flag3246(keptKey == 1))

	imgBody, imgCT := multipartFile3246(t, nil, "image", "display.png", instrumentationPng3246())
	code, _ = callMultipart3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/display-image", imgBody, imgCT)
	token3246("MW_DISPLAYIMG_OTHER_HTTP", code)
	var ibMediaAfterImg int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ?", ib).Count(&ibMediaAfterImg).Error)
	ibAfterImg := instrumentRows3246(t, db, ib)
	token3246("MW_DISPLAYIMG_OTHER_UNCHANGED",
		flag3246(ibMediaAfterImg == ibMediaBefore && ibAfterImg.CoverImage == ibBefore.CoverImage))

	coverBody, coverCT := multipartFile3246(t, nil, "file", "cover.png", instrumentationPng3246())
	code, _ = callMultipart3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/cover-image", coverBody, coverCT)
	token3246("MW_COVER_OTHER_HTTP", code)
	var ibMediaAfterCover int64
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("instrument_id = ?", ib).Count(&ibMediaAfterCover).Error)
	ibAfterCover := instrumentRows3246(t, db, ib)
	token3246("MW_COVER_OTHER_UNCHANGED",
		flag3246(ibMediaAfterCover == ibMediaBefore && ibAfterCover.CoverImage == ibBefore.CoverImage))
}

func TestInstrumentByIDScope3246Loss(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "LR-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "LR-IB", models.StockStatusAvailable)
	ix := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "LR-IX", models.StockStatusAvailable)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", ix).Update("current_site_id", nil).Error)

	handler := NewInstrumentLossHandler()
	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.POST("/instruments/:id/lost", handler.Register)
		r.POST("/instruments/:id/restore", handler.Restore)
	})
	memberBRouter := router3246(t, actorMemberB3246(fx), func(r *gin.Engine) {
		r.POST("/instruments/:id/lost", handler.Register)
	})
	multiActor := testutil.MakeSiteMember(fx.tenantID, fx.orgA, fx.multi)
	multiRouter := router3246(t, multiActor, func(r *gin.Engine) {
		r.POST("/instruments/:id/lost", handler.Register)
	})

	lossBody := `{"description":"lost","responsible_party":"user","user_ratio":100,"compensation_cents":0}`

	code, _ := callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ia+"/lost", lossBody)
	token3246("LR_OWN_HTTP", code)

	code, _ = callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/lost", lossBody)
	token3246("LR_OTHER_HTTP", code)

	code, _ = callJSON3246(t, memberBRouter, http.MethodPost, "/instruments/"+ix+"/lost", lossBody)
	token3246("LR_NULLSITE_OTHER_HTTP", code)
	rowIX := instrumentRows3246(t, db, ix)
	var ixLoss int64
	require.NoError(t, db.Model(&models.InstrumentLossRecord{}).Where("instrument_id = ?", ix).Count(&ixLoss).Error)
	token3246("LR_NULLSITE_UNTOUCHED", flag3246(rowIX.StockStatus == models.StockStatusAvailable && ixLoss == 0))

	code, _ = callJSON3246(t, multiRouter, http.MethodPost, "/instruments/"+ix+"/lost", lossBody)
	token3246("LR_MULTISITE_HTTP", code)

	unknown := uuid.NewString()
	codeUnknown, bodyUnknown := callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+unknown+"/lost", lossBody)
	token3246("LR_UNKNOWN_HTTP", codeUnknown)

	otherTenant := uuid.NewString()
	otherOrg := uuid.NewString()
	crossActor := testutil.MakeSiteAdmin(otherTenant, otherOrg, uuid.NewString())
	crossRouter := router3246(t, crossActor, func(r *gin.Engine) {
		r.POST("/instruments/:id/lost", handler.Register)
	})
	codeXT, bodyXT := callJSON3246(t, crossRouter, http.MethodPost, "/instruments/"+ia+"/lost", lossBody)
	token3246("LR_XTENANT_HTTP", codeXT)
	token3246("LR_UNKNOWN_MATCHES_XTENANT", flag3246(codeUnknown == codeXT && bytes.Equal(bodyUnknown, bodyXT)))

	code, _ = callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ia+"/restore", `{"damaged":false}`)
	token3246("RS_OWN_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/restore", `{"damaged":false}`)
	token3246("RS_OTHER_HTTP", code)
}

func TestInstrumentByIDScope3246Reads(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "RD-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "RD-IB", models.StockStatusAvailable)
	batchA, batchB := uuid.NewString(), uuid.NewString()
	seedMedia3246(t, db, fx.tenantID, fx.orgA, ia, batchA, "rd-ia.jpg")
	seedMedia3246(t, db, fx.tenantID, fx.orgB, ib, batchB, "rd-ib.jpg")
	// Seed one activity log row per instrument (order + status history).
	for _, x := range []struct{ inst, org string }{{ia, fx.orgA}, {ib, fx.orgB}} {
		oid := uuid.NewString()
		ord := models.Order{ID: oid, TenantID: fx.tenantID, OrgID: x.org, UserID: uuid.NewString(),
			InstrumentID: x.inst, Level: "entry", LeaseTerm: 30, Status: "paid"}
		testfixtures.SeedOrderParents(t, db, &ord)
		require.NoError(t, db.Create(&ord).Error)
		require.NoError(t, db.Create(&models.OrderStatusHistory{
			ID: uuid.NewString(), TenantID: fx.tenantID, OrderID: oid, StatusFrom: "reserved", StatusTo: "paid",
		}).Error)
	}

	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.GET("/instruments/:id", GetInstrumentByID)
		r.GET("/instruments/:id/media", GetInstrumentMedia)
		r.GET("/instruments/:id/photos/latest", GetLatestInstrumentPhotos)
		r.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
		r.GET("/instruments/:id/pricing-v2", GetInstrumentPricingV2)
		r.GET("/instruments/:id/pricing", GetInstrumentPricing)
	})

	code, _ := callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ia, "")
	token3246("RD_GET_OWN_HTTP", code)

	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib, "")
	token3246("RD_GET_OTHER_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/media", "")
	token3246("RD_MEDIA_OTHER_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/photos/latest", "")
	token3246("RD_PHOTOS_OTHER_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/activity-log", "")
	token3246("RD_ACTIVITY_OTHER_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/pricing-v2", "")
	token3246("RD_PRICINGV2_OTHER_HTTP", code)

	otherTenant := uuid.NewString()
	otherOrg := uuid.NewString()
	crossActor := testutil.MakeSiteAdmin(otherTenant, otherOrg, uuid.NewString())
	crossRouter := router3246(t, crossActor, func(r *gin.Engine) {
		r.GET("/instruments/:id", GetInstrumentByID)
		r.GET("/instruments/:id/media", GetInstrumentMedia)
		r.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
	})
	code, _ = callJSON3246(t, crossRouter, http.MethodGet, "/instruments/"+ia, "")
	token3246("RD_GET_XTENANT_HTTP", code)
	code, _ = callJSON3246(t, crossRouter, http.MethodGet, "/instruments/"+ia+"/media", "")
	token3246("RD_MEDIA_XTENANT_HTTP", code)
	code, _ = callJSON3246(t, crossRouter, http.MethodGet, "/instruments/"+ia+"/activity-log", "")
	token3246("RD_ACTIVITY_XTENANT_HTTP", code)

	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/pricing", "")
	token3246("RD_PRICING_STUB_HTTP", code)
}

func TestInstrumentByIDScope3246PromoAndPhotos(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "NW-IA", models.StockStatusAvailable)
	ib := newInstrument3246(t, db, fx.tenantID, fx.orgB, fx.siteB, "NW-IB", models.StockStatusAvailable)
	enabled := true
	for _, x := range []struct{ inst, tenant, org string }{{ia, fx.tenantID, fx.orgA}, {ib, fx.tenantID, fx.orgB}} {
		require.NoError(t, db.Create(&models.InstrumentPromoOverride{
			ID: uuid.NewString(), TenantID: x.tenant, InstrumentID: x.inst,
			OverrideType: "rent_to_own", Enabled: &enabled, Content: "orig",
		}).Error)
	}

	memberRouter := router3246(t, actorMemberA3246(fx), func(r *gin.Engine) {
		r.GET("/instruments/:id/promo-overrides", GetInstrumentPromoOverrides)
		r.PUT("/instruments/:id/promo-overrides", UpdateInstrumentPromoOverride)
		r.POST("/instruments/:id/photos/upload", UploadInstrumentPhotos)
	})

	// Own legacy photo upload must still succeed (200).
	t.Cleanup(func() {
		_ = os.RemoveAll(filepath.Join("uploads", "photos", fx.tenantID))
		_ = os.RemoveAll(filepath.Join("uploads", "media", "photos", fx.tenantID))
	})
	ownBody, ownCT := multipartFile3246(t, map[string]string{"batch_type": "outbound"}, "photos", "own.jpg", instrumentationPng3246())
	code, body := callMultipart3246(t, memberRouter, http.MethodPost, "/instruments/"+ia+"/photos/upload", ownBody, ownCT)
	token3246("NW_PHOTOS_OWN_HTTP", code)
	require.Equal(t, http.StatusOK, code, string(body))

	var ibPhotosBefore int64
	require.NoError(t, db.Model(&models.InstrumentPhotoBatch{}).Where("instrument_id = ?", ib).Count(&ibPhotosBefore).Error)
	otherBody, otherCT := multipartFile3246(t, map[string]string{"batch_type": "outbound"}, "photos", "other.jpg", instrumentationPng3246())
	code, _ = callMultipart3246(t, memberRouter, http.MethodPost, "/instruments/"+ib+"/photos/upload", otherBody, otherCT)
	token3246("NW_PHOTOS_OTHER_HTTP", code)
	var ibPhotosAfter int64
	require.NoError(t, db.Model(&models.InstrumentPhotoBatch{}).Where("instrument_id = ?", ib).Count(&ibPhotosAfter).Error)
	token3246("NW_PHOTOS_OTHER_ROWS", int(ibPhotosAfter-ibPhotosBefore))

	code, _ = callJSON3246(t, memberRouter, http.MethodGet, "/instruments/"+ib+"/promo-overrides", "")
	token3246("NW_PROMO_GET_OTHER_HTTP", code)
	code, _ = callJSON3246(t, memberRouter, http.MethodPut, "/instruments/"+ib+"/promo-overrides",
		`{"override_type":"rent_to_own","enabled":false,"content":"hijack"}`)
	token3246("NW_PROMO_PUT_OTHER_HTTP", code)
	var override models.InstrumentPromoOverride
	require.NoError(t, db.Where("instrument_id = ? AND override_type = ?", ib, "rent_to_own").First(&override).Error)
	unchanged := override.Enabled != nil && *override.Enabled && override.Content == "orig"
	token3246("NW_PROMO_OTHER_UNCHANGED", flag3246(unchanged))
}

func TestInstrumentByIDScope3246OrgIntegrity(t *testing.T) {
	fx, db := newByIDScopeFixture3246(t)
	ia := newInstrument3246(t, db, fx.tenantID, fx.orgA, fx.siteA, "DI-IA", models.StockStatusAvailable)

	adminRouter := router3246(t, actorAdminA3246(fx), func(r *gin.Engine) {
		r.PUT("/instruments/:id", UpdateInstrument)
	})
	code, body := callJSON3246(t, adminRouter, http.MethodPut, "/instruments/"+ia, `{"site_id":"`+fx.siteB+`"}`)
	require.Equal(t, http.StatusOK, code, string(body))
	moved := instrumentRows3246(t, db, ia)
	moveApplied := moved.SiteID != nil && moved.SiteID.String() == fx.siteB
	token3246("DI_MOVE_SITE_APPLIED", flag3246(moveApplied))
	orgSynced := moved.OrgID != nil && *moved.OrgID != fx.orgA
	token3246("DI_MOVE_ORG_SYNCED", flag3246(orgSynced))
	orgMatch := moved.OrgID != nil && *moved.OrgID == fx.orgB
	token3246("DI_MOVE_ORG_MATCH", flag3246(orgMatch))

	// Import one row without a site column: org must be the operator org.
	importActor := actorAdminA3246(fx)
	importRouter := router3246(t, importActor, func(r *gin.Engine) {
		r.POST("/api/instruments/import", ImportInstruments)
	})
	xlsx := excelize.NewFile()
	sheet := xlsx.GetSheetName(0)
	for i, h := range []string{"识别码", "分类名称", "级别", "状态"} {
		cell, err := excelize.CoordinatesToCellName(i+1, 1)
		require.NoError(t, err)
		require.NoError(t, xlsx.SetCellValue(sheet, cell, h))
	}
	importSN := "DI-IMPORT-" + uuid.NewString()[:8]
	for i, v := range []interface{}{importSN, "钢琴3246", "entry", "available"} {
		cell, err := excelize.CoordinatesToCellName(i+1, 2)
		require.NoError(t, err)
		require.NoError(t, xlsx.SetCellValue(sheet, cell, v))
	}
	var xbuf bytes.Buffer
	require.NoError(t, xlsx.Write(&xbuf))
	impBody, impCT := multipartFile3246(t, nil, "file", "import-3246.xlsx", xbuf.Bytes())
	code, body = callMultipart3246(t, importRouter, http.MethodPost, "/api/instruments/import", impBody, impCT)
	require.Equal(t, http.StatusOK, code, string(body))
	var impResp struct {
		Code int `json:"code"`
		Data struct {
			Success int `json:"success"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &impResp))
	require.Equal(t, 20000, impResp.Code)
	require.Equal(t, 1, impResp.Data.Success)
	var imported models.Instrument
	require.NoError(t, db.Where("tenant_id = ? AND sn = ?", fx.tenantID, importSN).First(&imported).Error)
	importOrgSet := imported.OrgID != nil && *imported.OrgID == fx.orgA
	token3246("DI_IMPORT_ORG_SET", flag3246(importOrgSet))

	// Backfill migration: two dirty rows tied to site B (stale org, NULL org) and
	// one no-site NULL-org row. Idempotent on repeated execution.
	mkDirty := func(sn string, siteID string, orgID *string) {
		org := orgID
		require.NoError(t, db.Create(&models.Instrument{
			ID: uuid.NewString(), TenantID: fx.tenantID, OrgID: org, SN: sn,
			StockStatus: models.StockStatusAvailable, SiteID: siteUUID3246(siteID),
		}).Error)
	}
	staleOrg := fx.orgA
	mkDirty("DI-D1-"+uuid.NewString()[:6], fx.siteB, &staleOrg)
	mkDirty("DI-D2-"+uuid.NewString()[:6], fx.siteB, nil)
	mkDirty("DI-D3-"+uuid.NewString()[:6], "", nil)

	upPath := "../database/migrations/20261222001_instrument_org_backfill_3246.up.sql"
	downPath := "../database/migrations/20261222001_instrument_org_backfill_3246.down.sql"
	upSQL, err := os.ReadFile(upPath)
	require.NoError(t, err)
	downSQL, err := os.ReadFile(downPath)
	require.NoError(t, err)
	require.NotEmpty(t, strings.TrimSpace(string(downSQL)))
	runUp := func() (int64, int64) {
		var siteRows, tenantRows int64
		for _, stmt := range strings.Split(string(upSQL), ";") {
			if strings.TrimSpace(stmt) == "" {
				continue
			}
			res := db.Exec(stmt)
			require.NoError(t, res.Error)
			if strings.Contains(stmt, "FROM sites") {
				siteRows += res.RowsAffected
			} else if strings.Contains(stmt, "tenant_id") {
				tenantRows += res.RowsAffected
			}
		}
		return siteRows, tenantRows
	}
	siteRows1, tenantRows1 := runUp()
	token3246("DI_BACKFILL_SITE_ORG_ROWS", int(siteRows1))
	token3246("DI_BACKFILL_TENANT_ROWS", int(tenantRows1))
	siteRows2, tenantRows2 := runUp()
	token3246("DI_BACKFILL_IDEMPOTENT", flag3246(siteRows2 == 0 && tenantRows2 == 0))
	var leftovers int64
	require.NoError(t, db.Model(&models.Instrument{}).Where("org_id IS NULL").Count(&leftovers).Error)
	token3246("DI_BACKFILL_LEFTOVER", int(leftovers))
}
