package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #1911 → #3234 D2: an operator belonging to multiple sites sees instruments of
// the **currently logged-in site only**. Site membership rows no longer take part
// in instrument visibility (the old "all my sites" aggregation was reverted):
// visibility = middleware.GetVisibleOrgIDs (current login org context, same as
// orders #2621 D8/D9 / inventory / loss ledger).
//
// F1: expectation flipped from {1911-A, 1911-B} to {1911-A}.
// F2: after deleting the site-B membership row the expectation stays {1911-A}
// and is kept as the "membership rows no longer matter" guard (do not delete).
func TestScope3234Instruments_MultiSiteStaffCurrentSite(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID, orgA, _ := testfixtures.NewTenantIDs("1911a1b2c3d4")
	orgB := uuid.New().String()
	siteA := uuid.New().String()
	siteB := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{ID: siteA, TenantID: tenantID, OrgID: orgA, Name: "站点A"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: siteB, TenantID: tenantID, OrgID: orgB, Name: "站点B"}).Error)

	mkInstrument := func(sn, org, site string) {
		siteUUID := uuid.MustParse(site)
		require.NoError(t, db.Create(&models.Instrument{
			ID: uuid.New().String(), TenantID: tenantID, OrgID: &org,
			SiteID: &siteUUID, SN: sn, StockStatus: "available",
		}).Error)
	}
	mkInstrument("1911-A", orgA, siteA)
	mkInstrument("1911-B", orgB, siteB)

	techID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: techID, IAMSub: techID, TenantID: tenantID, OrgID: orgA,
		Username: "tech1911", Name: "技师", Role: "repair_technician", Status: "active",
	}).Error)
	mkMembership := func(site string) {
		testfixtures.SeedTenantFK(t, db, tenantID) // #2443: site_members tenant FK
		require.NoError(t, db.Create(&models.SiteMember{
			TenantID: tenantID, SiteID: site, UserID: techID,
			Role: "repair_technician", Status: "active",
		}).Error)
	}
	mkMembership(siteA)
	mkMembership(siteB)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.TestActor{
			TenantID: tenantID, OrgID: orgA, UserID: techID,
			Role: "repair_technician", SysPerm: -1, CusPerm: -1,
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/instruments", GetInstruments)

	listSNs := func() []string {
		req := httptest.NewRequest(http.MethodGet, "/instruments?page=1&pageSize=50", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		var resp struct {
			Code int `json:"code"`
			Data struct {
				List []struct {
					SN string `json:"sn"`
				} `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		sns := []string{}
		for _, it := range resp.Data.List {
			sns = append(sns, it.SN)
		}
		return sns
	}

	assert.ElementsMatch(t, []string{"1911-A"}, listSNs(), "multi-site staff sees the currently logged-in site only (#3234 D2)")

	require.NoError(t, db.Where("site_id = ? AND user_id = ?", siteB, techID).Delete(&models.SiteMember{}).Error)
	assert.ElementsMatch(t, []string{"1911-A"}, listSNs(), "membership rows no longer affect instrument visibility")
}
