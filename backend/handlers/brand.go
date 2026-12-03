package handlers

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// BrandConfig is the internal lookup row used by the built-in brand defaults.
// It is deliberately NOT the wire shape: `GET /api/common/brand-config` responds
// with brandConfigResponse so the documented contract (docs/spec/api/api.md §3.1,
// exactly four fields) cannot leak `id`/`client_id` (#2955).
type BrandConfig struct {
	ID           uint   `json:"id"`
	ClientID     string `json:"client_id"`
	PrimaryColor string `json:"primary_color"`
	LogoURL      string `json:"logo_url"`
	BrandName    string `json:"brand_name"`
	SupportPhone string `json:"support_phone"`
}

// brandConfigResponse is the wire contract of docs/spec/api/api.md §3.1.
// Adding a field here is a contract change and must update that document.
type brandConfigResponse struct {
	PrimaryColor string `json:"primary_color"`
	LogoURL      string `json:"logo_url"`
	BrandName    string `json:"brand_name"`
	SupportPhone string `json:"support_phone"`
}

// brandConfigDefaults are the built-in defaults for the public brand theme.
// #2955 D4: no table read and no tenant filtering yet — `brand_configs.tenant_id`
// was renamed to `tenant_id_deprecated` (#2643 P4 batch 1) and the cross-tenant
// brand semantics are undefined. DB-backed configuration is a separate Issue.
var brandConfigDefaults = map[string]BrandConfig{
	"default": {
		ID:           1,
		ClientID:     "default",
		PrimaryColor: "#6366F1",
		LogoURL:      "/logo.png",
		BrandName:    "TuneLoop",
		SupportPhone: "400-123-4567",
	},
	"tuneloop-pro": {
		ID:           2,
		ClientID:     "tuneloop-pro",
		PrimaryColor: "#1E40AF",
		LogoURL:      "/pro-logo.png",
		BrandName:    "TuneLoop Pro",
		SupportPhone: "400-888-9999",
	},
}

// toBrandConfigResponse maps the lookup row onto the documented wire shape.
// It is the single place that decides which fields are exposed (#2955 D3).
func toBrandConfigResponse(config BrandConfig) brandConfigResponse {
	return brandConfigResponse{
		PrimaryColor: config.PrimaryColor,
		LogoURL:      config.LogoURL,
		BrandName:    config.BrandName,
		SupportPhone: config.SupportPhone,
	}
}

// GetBrandConfig serves the public, read-only brand theme
// (GET /api/common/brand-config, docs/spec/api/api.md §3.1).
//
// Contract:
//   - public: registered on the no-cache public group, usable before login
//     (brand theming is a pre-login resource and exposes no sensitive data);
//   - `client_id` is only a lookup key: empty or unknown values fall back to
//     `default` (never 404/500);
//   - response `data` carries exactly the four documented fields (no `id`).
func GetBrandConfig(c *gin.Context) {
	clientID := c.Query("client_id")
	if clientID == "" {
		clientID = "default"
	}

	config, exists := brandConfigDefaults[clientID]
	if !exists {
		config = brandConfigDefaults["default"]
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": toBrandConfigResponse(config),
	})
}
