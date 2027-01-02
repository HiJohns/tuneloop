package main

import (
	"flag"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
	"tuneloop-backend/database"
	"tuneloop-backend/handlers"
	"tuneloop-backend/internal/tasks"
	"tuneloop-backend/middleware"
	"tuneloop-backend/services"
	"tuneloop-backend/services/tencentcloud"
	"tuneloop-backend/services/wechatpay"

	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
	"github.com/joho/godotenv"
)

var Version = "dev"

// Build is the git commit short hash injected at release time via ldflags
// (-X main.Build=...). Lets ops identify the exact deployed commit from
// GET /api/config (PC footer shows "v1.0.3 (build abc1234)").
var Build = "dev"

func getEnv(key, defaultValue string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return defaultValue
}

func getAbsPath(relativePath string) string {
	execDir, _ := os.Getwd()
	return filepath.Join(execDir, relativePath)
}

func getWWWPath() string {
	// Check for WWW_PATH env var first (absolute path)
	if wwwPath := os.Getenv("WWW_PATH"); wwwPath != "" {
		return wwwPath
	}
	// Default: relative to service location
	return "../www"
}

func extractPort(urlStr string) string {
	u, err := url.Parse(urlStr)
	if err != nil {
		return "5554"
	}

	if u.Port() != "" {
		return u.Port()
	}

	switch u.Scheme {
	case "https":
		return "443"
	case "http":
		return "80"
	default:
		return "5554"
	}
}

// newAPIGroup 构造生产 `/api` 路由组（#2683）。
//
// 唯一挂载点 + 唯一数据库前置守卫：pc / mobile 两套 router 都经 setupAPIRoutes
// 调用本函数，因此「组上有守卫」= 全部 handler 路由受保护；Static / NoRoute /
// SPA fallback 不在组内，连接不可用时仍可加载页面（#2683 D2）。
// 生产接线即被测函数（main_2683_test.go 不另建测试链）。
func newAPIGroup(r *gin.Engine) *gin.RouterGroup {
	return r.Group("/api", middleware.RequireDatabase())
}

func setupAPIRoutes(r *gin.Engine, iamService *services.IAMService, permRegistry *services.PermissionRegistry) {
	auditWriter := services.NewAuditWriter()
	siteHandler := handlers.NewSiteHandler()
	// New handlers for Issue #345 (Merchant Management + Setup)
	merchantHandler := handlers.NewMerchantHandler()
	merchantMemberHandler := handlers.NewMerchantMemberHandler()
	userManagementHandler := handlers.NewUserManagementHandler()
	setupHandler := handlers.NewSetupHandler()
	siteMemberHandler := handlers.NewSiteMemberHandler()
	iamProxyHandler := handlers.NewIAMProxyHandler()
	staffHandler := &handlers.UserStaffHandler{}
	propertyHandler := handlers.NewPropertyHandler()
	inventoryHandler := handlers.NewInventoryHandler()
	authHandler := handlers.NewAuthHandler(database.GetDB())

	// Face verify provider (#1807 阶段1)：
	//   FACE_VERIFY_PROVIDER=manual（默认）→ NullFaceProvider，人工审核兜底（现状）
	//   FACE_VERIFY_PROVIDER=eid      → 腾讯云 E证通（跳转官方小程序核身）
	//   FACE_VERIFY_PROVIDER=faceid   → 腾讯云慧眼 FaceID（站内插件核身）
	// 仅当 TENCENTCLOUD_SECRET_ID/KEY 配置就绪时切换，否则一律人工审核。
	var faceVerifyProvider tencentcloud.FaceVerifyProvider = tencentcloud.NullFaceProvider{}
	// #2272 Minor：provider 选择与 capability 同源（eid 缺 merchant 时不得实例化 EidProvider）
	if fvProvider, fvAuto := handlers.FaceVerifyCapability(); fvAuto {
		cfg := tencentcloud.LoadConfig()
		switch fvProvider {
		case "eid":
			faceVerifyProvider = tencentcloud.NewEidProvider(cfg)
		case "faceid":
			faceVerifyProvider = tencentcloud.NewRealFaceProvider(cfg)
		}
	}

	fvProvider, fvAuto := handlers.FaceVerifyCapability()
	log.Printf("[FaceVerify] provider=%s auto_enabled=%t configured=%t", fvProvider, fvAuto, tencentcloud.LoadConfig().Configured())

	// New handlers for Issue #299 (Repair, Appeal, Warehouse, User Rental)
	repairHandler := handlers.NewRepairHandler()
	repairReqHandler := handlers.NewRepairRequestHandler()
	repairServiceHandler := handlers.NewRepairServiceHandler()
	appealHandler := handlers.NewAppealHandler()
	iamClient := services.NewIAMClient()
	permManageHandler := handlers.NewPermissionManageHandler(database.GetDB(), iamClient, permRegistry)
	roleManageHandler := handlers.NewRoleManageHandler(database.GetDB(), iamClient, permRegistry)
	warehouseHandler := handlers.NewWarehouseHandler()
	userRentalHandler := handlers.NewUserRentalHandler()
	// #2327: 支付分 provider 默认 mock（PAYSCORE_ENABLED=false），外部资质不阻塞开发
	payScoreCfg := wechatpay.LoadConfig()
	payScoreProvider, payScoreErr := wechatpay.NewPayscoreProvider(payScoreCfg)
	if payScoreErr != nil {
		log.Printf("[payscore] provider init failed, credit assessment disabled: %v", payScoreErr)
		payScoreProvider = nil
	}
	payscoreHandler := handlers.NewPayscoreHandler(database.GetDB(), payScoreProvider, payScoreCfg)
	handlers.SetPayscoreSettlementProvider(payScoreProvider, payScoreCfg.PayScoreServiceID)
	userAddressHandler := handlers.NewUserAddressHandler()
	userOnboardingHandler := handlers.NewUserOnboardingHandler()
	faceVerifyHandler := handlers.NewFaceVerifyHandler(faceVerifyProvider)
	faceCaptureHandler := &handlers.FaceCaptureHandler{}
	faceReviewHandler := &handlers.FaceReviewHandler{}
	platformStaffHandler := &handlers.PlatformStaffHandler{}
	personnelHandler := handlers.NewPersonnelHandler() // #2065
	userSettlementHandler := handlers.NewUserSettlementHandler()
	userPointsHandler := handlers.NewUserPointsHandler()
	guarantorHandler := handlers.NewGuarantorHandler(nil) // nil → use env TENCENTCLOUD config
	bannerHandler := handlers.NewBannerHandler()
	mallImageHandler := handlers.NewMallImageHandler()
	invoiceHandler := handlers.NewInvoiceHandler()
	merchantInvoiceHandler := handlers.NewMerchantInvoiceHandler()

	// Bulk import handler (Issue #423)
	bulkImportHandler := handlers.NewBulkImportHandler(iamClient, permRegistry)

	api := newAPIGroup(r)
	api.Use(middleware.CultureMiddleware())

	api.GET("/health", func(c *gin.Context) {
		c.JSON(200, gin.H{"status": "ok"})
	})

	api.GET("/config", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": appConfigPayload(),
		})
	})

	api.GET("/config/permissions", func(c *gin.Context) {
		cusPermMapping := gin.H{}
		for code, bit := range permRegistry.GetCusPermMapping() {
			cusPermMapping[code] = bit
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"sys_perm_mapping": middleware.SysPermBitNames,
				"cus_perm_mapping": cusPermMapping,
			},
		})
	})

	api.GET("/auth/callback", authHandler.Callback)
	api.POST("/auth/callback", authHandler.Callback)
	api.GET("/auth/oidc/authorization-url", authHandler.GetOIDCAuthorizationURL)
	api.POST("/auth/login", authHandler.PostLogin)
	api.POST("/auth/register", authHandler.PostRegister)
	api.POST("/auth/wx-login", authHandler.WxLogin)
	api.GET("/auth/wx-accounts", authHandler.WxAccounts)
	api.POST("/auth/wx-login-select", authHandler.WxLoginSelect)
	api.POST("/auth/wx-phone-code", authHandler.WxPhoneCode)
	api.POST("/auth/refresh", authHandler.Refresh)
	regSessionHandler := handlers.NewRegistrationSessionHandler(database.GetDB())
	api.POST("/auth/registration-sessions", regSessionHandler.CreateRegistrationSession)
	api.GET("/auth/registration-sessions/me", regSessionHandler.GetMyRegistrationSession)
	api.GET("/auth/registration-sessions/:id/status", regSessionHandler.GetRegistrationSessionStatus)
	api.POST("/auth/registration-sessions/:id/id-photo", regSessionHandler.UploadSessionIDPhoto)
	api.POST("/auth/registration-sessions/:id/rebind", regSessionHandler.RebindRegistrationSession)
	api.POST("/wx/login", authHandler.WxLogin)
	api.POST("/wx/phone", authHandler.WxPhone)
	api.POST("/wechatpay/notify", handlers.WechatPayCallback)
	api.POST("/wechatpay/refund-notify", handlers.WechatPayCallback)
	// Setup routes (public, no auth required)
	api.GET("/setup/status", setupHandler.GetSetupStatus)
	api.POST("/setup/init", setupHandler.InitializeSystem)
	api.POST("/iam/users/:user_id/invite", iamProxyHandler.InviteUserToMerchant)
	// Public browsing routes (no auth required, but no-cache so browsers
	// never serve stale instrument state — e.g. stock_status flips after
	// order cancellation, #1625).
	publicGroup := api.Group("")
	publicGroup.Use(middleware.NoCache(), middleware.Gzip())
	{
		publicGroup.GET("/public/instruments", handlers.GetPublicInstruments)
		publicGroup.GET("/public/instruments/:id", handlers.GetPublicInstrumentByID)
		publicGroup.GET("/public/instruments/:id/pricing-v2", handlers.GetPublicInstrumentPricingV2)
		publicGroup.GET("/public/instruments/:id/media", handlers.GetPublicInstrumentMedia)
		publicGroup.GET("/public/instruments/:id/display-media", handlers.GetPublicInstrumentDisplayMedia)
		publicGroup.GET("/public/categories", handlers.GetPublicCategories)
		publicGroup.GET("/public/sites", handlers.GetPublicSites)
		publicGroup.GET("/public/instruments/lookup", handlers.LookupInstrumentBySN)
		publicGroup.GET("/public/banners", bannerHandler.GetPublicBanners)
		publicGroup.GET("/public/mall-images", mallImageHandler.GetPublicMallImages)
		publicGroup.GET("/public/merchants", handlers.ListPublicMerchants)
		publicGroup.GET("/public/settings/:key", handlers.GetPublicSetting)
		publicGroup.GET("/public/instruments/search", handlers.SearchInstruments)
		// #2955 / docs/spec/api/api.md §3.1: brand theming is a pre-login,
		// read-only resource with no sensitive fields, so it belongs to the
		// no-cache public group rather than authRequired (authenticated-only
		// would make it unusable before login). Unknown/empty client_id falls
		// back to the built-in `default` brand.
		publicGroup.GET("/common/brand-config", handlers.GetBrandConfig)
		// #3817: personal settlement receiver QR authorization (token-only public endpoints).
		publicGroup.POST("/public/settlement-receiver-auth/:token/confirm", handlers.ConfirmSettlementReceiverAuth)
		publicGroup.POST("/public/settlement-receiver-auth/:token/cancel", handlers.CancelSettlementReceiverAuth)
	}
	bindHandler := handlers.NewWechatBindHandler()
	api.POST("/wechat-bind/confirm", bindHandler.ConfirmBind)
	api.POST("/wechat-bind/merge", bindHandler.MergeBind)
	api.GET("/wechat-bind/confirm-page", bindHandler.ConfirmBindPage)
	// #2445: public status polling — the PC session that generated the QR may
	// belong to X, whose token is revoked when the merge completes. The token
	// itself is unguessable and the response only exposes a status string.
	api.GET("/wechat-bind/status/:token", bindHandler.PollBindToken)
	authRequired := api.Group("")
	authRequired.Use(middleware.IAMInterceptor(iamService, iamClient))
	authRequired.Use(middleware.NoCache())
	authRequired.Use(middleware.AuditLogger(auditWriter))
	authRequired.Use(middleware.RequirePasswordNotForceChange())
	{
		// #2456: PC 后台静置活动上报（仅显式用户交互；60s 服务端节流）
		authRequired.POST("/auth/pc-activity", authHandler.PCActivity)

		// IAM Proxy routes
		iamProxyHandler := handlers.NewIAMProxyHandler()
		// #2386: 全体成员聚合视图（只读；权限在 handler 内按业务角色降级/隔离）
		authRequired.GET("/staff/members", handlers.NewStaffMembersHandler().List)
		authRequired.GET("/iam/users/lookup", iamProxyHandler.LookupUser)
		authRequired.GET("/iam/users/search", iamProxyHandler.SearchUsers)
		authRequired.POST("/iam/users", iamProxyHandler.CreateUser)
		authRequired.GET("/iam/organizations", iamProxyHandler.ListOrganizations)
		authRequired.POST("/iam/organizations/sync", middleware.RequireSysPerm(middleware.SysPermOrganizationCreate), iamProxyHandler.SyncOrganizations)
		authRequired.POST("/iam/users/sync", middleware.RequireSysPerm(middleware.SysPermUserCreate), iamProxyHandler.SyncUsers)
		authRequired.PUT("/iam/users/:id", iamProxyHandler.UpdateIAMUser)

		// Confirmation Session routes
		confirmationHandler := handlers.NewConfirmationSessionHandler()
		authRequired.POST("/confirmation-sessions", confirmationHandler.Create)
		authRequired.GET("/confirmation-sessions/:id", confirmationHandler.Get)
		authRequired.POST("/confirmation-sessions/:id/confirm", confirmationHandler.Confirm)
		authRequired.POST("/confirmation-sessions/:id/reject", confirmationHandler.Reject)

		// SMS callback (no auth required)
		api.GET("/confirmation/callback/sms", confirmationHandler.SMSCallback)

		// IAM confirmation callback (no auth required, IAM redirects here)
		api.GET("/iam/confirmation-callback", confirmationHandler.IAMConfirmationCallback)
		// IAM 事件回调（HMAC 签名，无 JWT）——#2228 P1：user.activated 完成邀请绑定
		api.POST("/iam/callback", handlers.HandleIAMCallback)

		// Category reads — any authenticated user
		authRequired.GET("/categories", handlers.GetCategories)
		authRequired.GET("/categories/:id", handlers.GetCategoryByID)
		authRequired.GET("/categories/:id/children", handlers.GetCategoryChildren)

		// Category writes — namespace_admin only (category:manage cus_perm)
		categoryAdmin := authRequired.Group("")
		categoryAdmin.Use(middleware.RequireCusPerm("category:manage"))
		categoryAdmin.POST("/categories", handlers.CreateCategory)
		categoryAdmin.PUT("/categories/:id", handlers.UpdateCategory)
		categoryAdmin.DELETE("/categories/:id", handlers.DeleteCategory)
		categoryAdmin.PUT("/categories/sort", handlers.UpdateCategorySort)

		// Banner writes — namespace_admin only (banner:manage cus_perm)
		bannerAdmin := authRequired.Group("")
		bannerAdmin.Use(middleware.RequireCusPerm("banner:manage"))
		bannerAdmin.GET("/admin/banners", bannerHandler.ListBanners)
		bannerAdmin.POST("/admin/banners", bannerHandler.CreateBanner)
		bannerAdmin.PUT("/admin/banners/:id", bannerHandler.UpdateBanner)
		bannerAdmin.DELETE("/admin/banners/:id", bannerHandler.DeleteBanner)
		// #3427: 担保协议模板管理（平台配置位 banner:manage）
		bannerAdmin.GET("/admin/agreement-templates", handlers.ListAgreementTemplates)
		bannerAdmin.POST("/admin/agreement-templates", handlers.CreateAgreementTemplate)
		bannerAdmin.POST("/admin/agreement-templates/:id/enable", handlers.EnableAgreementTemplate)
		bannerAdmin.POST("/admin/agreement-templates/:id/disable", handlers.DisableAgreementTemplate)
		bannerAdmin.GET("/admin/agreement-templates/:id/file", handlers.DownloadAgreementTemplate)

		// Mall images — namespace_admin only (mall_image:manage cus_perm, #2210)
		mallImageAdmin := authRequired.Group("")
		mallImageAdmin.Use(middleware.RequireCusPerm("mall_image:manage"))
		mallImageAdmin.GET("/admin/mall-images", mallImageHandler.ListMallImages)
		mallImageAdmin.POST("/admin/mall-images", mallImageHandler.CreateMallImage)
		mallImageAdmin.PUT("/admin/mall-images/:id", mallImageHandler.UpdateMallImage)
		mallImageAdmin.DELETE("/admin/mall-images/:id", mallImageHandler.DeleteMallImage)

		// Membership management (system admin)
		membershipAdmin := authRequired.Group("")
		membershipAdmin.GET("/admin/membership-levels", handlers.ListMembershipLevels)
		membershipAdmin.POST("/admin/membership-levels", middleware.RequireCusPerm("membership:manage"), handlers.CreateMembershipLevel)
		membershipAdmin.PUT("/admin/membership-levels/:id", middleware.RequireCusPerm("membership:manage"), handlers.UpdateMembershipLevel)
		membershipAdmin.DELETE("/admin/membership-levels/:id", middleware.RequireCusPerm("membership:manage"), handlers.DeleteMembershipLevel)
		membershipAdmin.GET("/admin/membership-levels/:id/benefits", middleware.RequireCusPerm("membership:manage"), handlers.ListLevelBenefits)
		membershipAdmin.PUT("/admin/membership-levels/:id/benefits", middleware.RequireCusPerm("membership:manage"), handlers.UpdateLevelBenefits)
		membershipAdmin.GET("/admin/gift-policies", middleware.RequireCusPerm("rebate:manage"), handlers.ListGiftPolicies)
		membershipAdmin.PUT("/admin/gift-policies", middleware.RequireCusPerm("rebate:manage"), handlers.UpdateGiftPolicy)
		membershipAdmin.GET("/admin/point-settings", middleware.RequireCusPerm("rebate:manage"), handlers.GetPointSettings)
		membershipAdmin.PUT("/admin/point-settings", middleware.RequireCusPerm("rebate:manage"), handlers.UpdatePointSettings)
		membershipAdmin.POST("/admin/discount-policies", middleware.RequireCusPerm("rebate:manage"), handlers.CreateDiscountPolicy)
		membershipAdmin.GET("/admin/discount-policies", middleware.RequireCusPerm("rebate:manage"), handlers.ListDiscountPolicies)
		membershipAdmin.POST("/admin/discount-codes", middleware.RequireCusPerm("rebate:manage"), handlers.CreateDiscountCode)
		membershipAdmin.GET("/admin/discount-codes", middleware.RequireCusPerm("rebate:manage"), handlers.ListDiscountCodes)
		membershipAdmin.GET("/admin/discount-code-usages", middleware.RequireCusPerm("rebate:manage"), handlers.ListDiscountCodeUsages)

		// Merchant rebate opt-in
		merchantRebate := authRequired.Group("")
		merchantRebate.GET("/merchant/rebate-opt-in", handlers.GetMerchantRebateOptIn)
		merchantRebate.PUT("/merchant/rebate-opt-in", handlers.UpdateMerchantRebateOptIn)

		// Invoice merchant routes (#1786)
		merchantInvoice := authRequired.Group("")
		merchantInvoice.GET("/merchant/invoices", merchantInvoiceHandler.ListApplications)
		merchantInvoice.GET("/merchant/invoices/:id", merchantInvoiceHandler.GetApplication)
		merchantInvoice.POST("/merchant/invoices/:id/reply", merchantInvoiceHandler.Reply)

		// Instrument promo overrides
		instrumentOverride := authRequired.Group("")
		instrumentOverride.Use(middleware.RequireCusPerm("promo:override"))
		instrumentOverride.GET("/instruments/:id/promo-overrides", handlers.GetInstrumentPromoOverrides)
		instrumentOverride.PUT("/instruments/:id/promo-overrides", handlers.UpdateInstrumentPromoOverride)

		// Points policies
		pointsAdmin := authRequired.Group("")
		pointsAdmin.Use(middleware.RequireCusPerm("points:manage"))
		pointsAdmin.GET("/admin/points-policies", handlers.ListPointsPolicies)
		pointsAdmin.POST("/admin/points-policies", handlers.CreatePointsPolicy)
		pointsAdmin.PUT("/admin/points-policies/:id", handlers.UpdatePointsPolicy)
		// Merchant points policies
		merchantPoints := authRequired.Group("")
		merchantPoints.Use(middleware.RequireCusPerm("points:manage"))
		merchantPoints.GET("/merchant/points-policies", handlers.ListPointsPolicies)
		merchantPoints.POST("/merchant/points-policies", handlers.CreatePointsPolicy)
		merchantPoints.PUT("/merchant/points-policies/:id", handlers.UpdatePointsPolicy)
		// Site points policies
		sitePoints := authRequired.Group("")
		sitePoints.Use(middleware.RequireCusPerm("points:manage"))
		sitePoints.GET("/site/points-policies", handlers.ListPointsPolicies)
		sitePoints.POST("/site/points-policies", handlers.CreatePointsPolicy)
		sitePoints.PUT("/site/points-policies/:id", handlers.UpdatePointsPolicy)

		authRequired.GET("/instruments", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.GetInstruments)
		authRequired.GET("/instruments/levels", handlers.GetInstrumentLevels)
		authRequired.GET("/instruments/filter-options", middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentFilterOptions)
		authRequired.GET("/instruments/check", middleware.RequireCusPerm("instrument:read"), handlers.CheckInstrumentSN)
		authRequired.GET("/instruments/:id", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentByID)
		authRequired.PUT("/instruments/:id", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:update"), handlers.UpdateInstrument)
		// #1797: 子分类内排序（行内上移/下移）
		authRequired.PUT("/instruments/:id/sort", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:update"), handlers.SortInstrument)
		authRequired.GET("/reports/assessment/:order_id", handlers.HandleAssessmentReport(database.GetDB()))
		authRequired.GET("/admin/orders/:id/financials", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.AdminOrderFinancials)
		authRequired.GET("/admin/payments", handlers.ListPayments)
		authRequired.GET("/admin/payments/export", handlers.ExportPayments)
		authRequired.POST("/admin/payments/:out_trade_no/query", handlers.QueryPaymentByTradeNo)
		// #1791 T3: 实名核身人工审核队列（平台员工/系统管理员，SysPermUserUpdate）
		authRequired.GET("/admin/face-review/queue", middleware.RequireSysPerm(middleware.SysPermUserUpdate), faceReviewHandler.Queue)
		authRequired.GET("/admin/face-review/history", middleware.RequireSysPerm(middleware.SysPermUserUpdate), faceReviewHandler.History) // #2242 审核历史 + 姓名搜索
		authRequired.POST("/admin/face-review/:batchId/open", middleware.RequireSysPerm(middleware.SysPermUserUpdate), faceReviewHandler.OpenSession)
		authRequired.POST("/admin/face-review/:batchId", middleware.RequireSysPerm(middleware.SysPermUserUpdate), faceReviewHandler.Review)
		// #1810: 详情对话框人脸模块按用户查批次（含历史驳回/通过）。
		authRequired.GET("/admin/face-review/user/:userId", middleware.RequireSysPerm(middleware.SysPermUserUpdate), faceReviewHandler.UserBatches)
		// #1795 T6: 平台员工管理（user 类 sys_perm，非 TenantCreate 类）
		authRequired.GET("/admin/personnel", middleware.RequireSysPerm(middleware.SysPermUserList), personnelHandler.List) // #2065 人员管理三视图
		authRequired.GET("/admin/platform-staff", middleware.RequireSysPerm(middleware.SysPermUserList), platformStaffHandler.List)
		authRequired.POST("/admin/platform-staff", middleware.RequireSysPerm(middleware.SysPermUserCreate), platformStaffHandler.Create)
		authRequired.DELETE("/admin/platform-staff/:id", middleware.RequireSysPerm(middleware.SysPermUserUpdate), platformStaffHandler.Disable)
		// #2114 平台直属成员邀请（handler 内 requireSystemAdmin 二次校验）
		authRequired.POST("/admin/platform-staff/invites", handlers.InvitePlatformStaff)
		// #2369：IAM 孤儿账号诊断/清理（pending + org_id 空 + 本地无 iam_sub + ≥60 分钟）。
		// 权限在 handler 内用 requireSystemAdmin 精确判定（RequireSysPerm 在 sysPerm==0 会放行）。
		iamOrphanHandler := handlers.NewIAMOrphanHandler()
		authRequired.GET("/admin/iam-orphans", iamOrphanHandler.List)
		authRequired.POST("/admin/iam-orphans/purge", iamOrphanHandler.Purge)

		// Instrument CRUD
		authRequired.POST("/instruments", middleware.RequireCusPerm("instrument:create"), handlers.CreateInstrument)
		// #1948 乐器丢失与找回（员工/管理员，双入口之一；归属校验在 handler 内）
		lossHandler := handlers.NewInstrumentLossHandler()
		technicianProfileHandler := handlers.NewTechnicianProfileHandler()
		authRequired.POST("/instruments/:id/lost", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:update"), lossHandler.Register)
		authRequired.POST("/instruments/:id/restore", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:update"), lossHandler.Restore)
		authRequired.GET("/instrument-loss", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:read"), lossHandler.List)
		// #2615 记录详情（列表行点进来；越权/不存在统一 404/40400）
		authRequired.GET("/instrument-loss/:id", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:read"), lossHandler.Get)
		// #1974 T1 师傅档案维护（PC 管理端）
		// #3123：维修师档案属**商户级人员管理**（technician_profiles.tenant_id = 商户 org），
		// 门控由乐器域 `instrument:read/update` 统一改为人员域 `member:invite`（bit 30）。
		// site_admin / site_member 不含该位 → 403/40305；商户管理员与平台角色仍可用。
		authRequired.GET("/technician-profiles", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("member:invite"), technicianProfileHandler.List)
		authRequired.POST("/technician-profiles", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("member:invite"), technicianProfileHandler.Create)
		authRequired.PUT("/technician-profiles/:id", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("member:invite"), technicianProfileHandler.Update)
		authRequired.PUT("/technician-profiles/:id/status", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("member:invite"), technicianProfileHandler.SetStatus)
		// #2049 师傅照片（媒体管线：原图 WebP + _thumb.jpg 缩略图）
		authRequired.POST("/technician-profiles/:id/photo", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("member:invite"), technicianProfileHandler.UploadPhoto)
		// #3123：维修师**选项**（窄读）端点——供 #2229「待报价」转派下拉使用。
		// 守卫 `repair:read`（site_admin 已有）：转派是维修操作，只需 id/name 选项，
		// 与档案管理（`member:invite`）解耦；响应只含 {id, name}，不含档案字段。口径见
		// docs/spec/api/api.md §1.5.5。
		authRequired.GET("/technician-options", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("repair:read"), technicianProfileHandler.Options)
		authRequired.DELETE("/instruments/:id", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:delete"), handlers.DeleteInstrument)
		// #1798: batch delete (static path registered before :id param — httprouter static-first)
		authRequired.DELETE("/instruments/batch", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:delete"), handlers.BatchDeleteInstruments)
		// #2519 D1/D5: 单条状态生产可用（去掉 RequireDebugMode）；批量状态新增端点。
		authRequired.PUT("/instruments/:id/status", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:update"), handlers.UpdateInstrumentStatus)
		authRequired.PUT("/instruments/batch/status", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:update"), handlers.BatchUpdateInstrumentStatus)
		authRequired.PUT("/orders/:id/admin-update", middleware.ExplicitTenantScope(), middleware.RequireDebugMode(), handlers.AdminUpdateOrder)
		authRequired.PUT("/orders/:id/amounts", middleware.ExplicitTenantScope(), middleware.RequireCusPermStrict("order:amount_edit"), handlers.UpdateOrderAmounts)
		authRequired.POST("/instruments/:id/photos/upload", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_upload"), handlers.UploadInstrumentPhotos)
		authRequired.GET("/instruments/:id/photos/latest", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.GetLatestInstrumentPhotos)
		authRequired.POST("/instruments/:id/media", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_upload"), handlers.CreateInstrumentMedia)
		authRequired.PUT("/instruments/:id/media/display", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_display"), handlers.SetMediaDisplay)
		authRequired.DELETE("/instruments/:id/media/:batch_id", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_delete"), handlers.DeleteMediaBatch)
		authRequired.DELETE("/instruments/:id/media/key/*storage_key", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_delete"), handlers.DeleteSingleMedia)
		authRequired.GET("/instruments/:id/media", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentMedia)
		authRequired.POST("/instruments/:id/display-image", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_upload"), handlers.UploadDisplayImage)
		authRequired.POST("/instruments/:id/cover-image", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:media_upload"), handlers.UploadCoverImage)
		authRequired.GET("/instruments/:id/activity-log", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentActivityLog)
		authRequired.GET("/instruments/:id/pricing", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentPricing)
		authRequired.POST("/instruments/import", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.ImportInstruments)
		authRequired.GET("/instruments/export", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:read"), handlers.ExportInstruments)
		authRequired.GET("/instruments/import/template", middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.DownloadCSVTemplate)
		authRequired.GET("/instruments/batch-import/template", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.DownloadCSVTemplate)
		authRequired.POST("/instruments/batch-import", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.ExecuteBatchImport)
		authRequired.POST("/instruments/batch-import/preview", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.PreviewBatchImport)
		authRequired.POST("/instruments/batch-import/media", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:create"), handlers.UploadBatchMedia)
		authRequired.GET("/overdue-leases", handlers.GetOverdueLeases)
		authRequired.GET("/orders/by-trade-no/:out_trade_no", middleware.ExplicitTenantScope(), handlers.GetOrdersByOutTradeNo)
		authRequired.POST("/orders/:id/pickup", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("order:update"), handlers.PickupOrder)
		// #3428：担保协议审核（待审队列 + 通过/驳回）。状态机唯一写入口在
		// handlers/agreement.go；此处仅做租户作用域 + 权限位门控。
		authRequired.GET("/agreements/pending-review", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("order:update"), handlers.ListPendingAgreementReviews)
		authRequired.POST("/orders/:id/agreement/review", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("order:update"), handlers.ReviewAgreement)
		authRequired.POST("/orders/:id/cancel", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("order:cancel"), handlers.CancelOrder)
		authRequired.GET("/merchant/orders", handlers.ListMerchantOrders)

		// Forwarding session routes
		authRequired.GET("/forwarding/sessions", handlers.ListForwardingSessions)
		authRequired.PUT("/forwarding/sessions/:id/ship", handlers.ShipForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/receive", handlers.ReceiveForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/ready", handlers.ReadyForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/last-mile", handlers.LastMileForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/complete", handlers.CompleteForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/lost", handlers.LostForwardingSession)
		authRequired.PUT("/forwarding/sessions/:id/recover", handlers.RecoverForwardingSession)

		// Scrap instrument
		authRequired.POST("/instruments/:id/scrap", middleware.ExplicitTenantScope(), middleware.RequireCusPerm("instrument:update"), handlers.ScrapInstrument)

		// Merchant management routes (require tenant sys_perm + project_admin role)
		// #2546 D13：本商户 merchant_admin 可读（数据面仍按 org 收窄），其余写路由
		// 保持 RequireSysPerm（平台专属）。
		authRequired.GET("/merchants", middleware.ExplicitTenantScope(), middleware.RequireSysPermOrRole(middleware.SysPermTenantList, middleware.BusinessRoleMerchantAdmin), merchantHandler.ListMerchants)
		authRequired.GET("/merchants/:id", middleware.ExplicitTenantScope(), middleware.RequireSysPermOrRole(middleware.SysPermTenantView, middleware.BusinessRoleMerchantAdmin), merchantHandler.GetMerchant)
		authRequired.POST("/merchants", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantCreate), merchantHandler.CreateMerchant)
		authRequired.PUT("/merchants/:id", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantUpdate), merchantHandler.UpdateMerchant)
		// #2459 D13/D15/D16：商户管理员自助改名（只按 jwt.oid 定位商户；不要求 tenant_update）。
		// 中间件只做组织可见性粗门控（bit 10 = organization_view，与 PC 菜单 sysPermBits 一致）；
		// 真正的写授权在 handler 内完成（business_role=merchant_admin 且 org_id 必须等于 jwt.oid）。
		authRequired.GET("/merchant/self", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermOrganizationView), merchantHandler.GetSelfMerchant)
		authRequired.PUT("/merchant/self", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermOrganizationView), merchantHandler.UpdateSelfMerchant)
		authRequired.POST("/merchants/:id/transfer-ownership", middleware.ExplicitTenantScope(), middleware.RequireSysPermOrRole(middleware.SysPermTenantUpdate, middleware.BusinessRoleMerchantAdmin), merchantMemberHandler.TransferOwnership)
		authRequired.DELETE("/merchants/:id", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantDelete), merchantHandler.DeleteMerchant)
		authRequired.GET("/admin/merchants/:id/members", middleware.ExplicitTenantScope(), middleware.RequireSysPermOrRole(middleware.SysPermTenantView, middleware.BusinessRoleMerchantAdmin), merchantMemberHandler.ListMembers)
		authRequired.POST("/admin/merchants/:id/members", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantUpdate), merchantMemberHandler.AddMember)
		authRequired.PUT("/admin/merchants/:id/members/:uid", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantUpdate), merchantMemberHandler.UpdateMemberRole)
		authRequired.DELETE("/admin/merchants/:id/members/:uid", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermTenantUpdate), merchantMemberHandler.RemoveMember)

		// #2114 邀请与成员管理层级：申请 / 审批 / 直接邀请（member:invite）
		authRequired.GET("/admin/my-merchant", middleware.RequireCusPerm("member:invite"), handlers.GetMyMerchant)
		authRequired.GET("/admin/repair-services", middleware.ExplicitTenantScope(), handlers.ListMerchantRepairServices) // #2129/#3656 PC 服务单列表（handler 内统一谓词门控）
		authRequired.GET("/admin/invites", middleware.RequireCusPerm("member:invite"), handlers.ListMerchantInvites)
		authRequired.GET("/admin/invites/pending-count", middleware.RequireCusPerm("member:invite"), handlers.MerchantInvitesPendingCount)
		authRequired.POST("/admin/invites/:id/approve", middleware.RequireCusPerm("member:invite"), handlers.ApproveInvite)
		authRequired.POST("/admin/invites/:id/reject", middleware.RequireCusPerm("member:invite"), handlers.RejectInvite)
		authRequired.POST("/admin/merchants/:id/invites", middleware.RequireCusPerm("member:invite"), handlers.InviteToMerchant)
		// #3623 网点成员转出申请（商户管理员审批）
		authRequired.GET("/admin/member-transfer-requests", middleware.RequireCusPerm("member:invite"), handlers.ListMerchantTransferRequests)
		authRequired.GET("/admin/member-transfer-requests/pending-count", middleware.RequireCusPerm("member:invite"), handlers.MerchantTransferPendingCount)
		authRequired.GET("/admin/member-transfer-requests/:id", middleware.RequireCusPerm("member:invite"), handlers.GetMerchantTransferRequest)
		authRequired.POST("/admin/member-transfer-requests/:id/approve", middleware.RequireCusPerm("member:invite"), handlers.ApproveTransferRequest)
		authRequired.POST("/admin/member-transfer-requests/:id/reject", middleware.RequireCusPerm("member:invite"), handlers.RejectTransferRequest)

		// Platform user management (#1545): list/detail/edit/export users
		authRequired.POST("/admin/users/:id/avatar", middleware.RequireSysPerm(middleware.SysPermUserUpdate), handlers.AdminUploadUserAvatar) // #2073 管理员为用户上传头像
		authRequired.GET("/admin/user-management", middleware.RequireSysPerm(middleware.SysPermTenantList), userManagementHandler.List)
		authRequired.GET("/admin/user-management/export", middleware.RequireSysPerm(middleware.SysPermTenantList), userManagementHandler.Export)
		authRequired.GET("/admin/user-management/:id", middleware.RequireSysPerm(middleware.SysPermTenantView), userManagementHandler.Get)
		authRequired.PUT("/admin/user-management/:id", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userManagementHandler.Update)
		authRequired.POST("/admin/user-management/:id/points-grant", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userManagementHandler.GrantPoints)
		// #2028 Step 4 / D4：标记删除（解除全部关联，用户记录保留可加回）
		authRequired.POST("/admin/user-management/:id/mark-deleted", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userManagementHandler.MarkDeleted)
		authRequired.POST("/admin/user-management/:id/id-photo", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userOnboardingHandler.AdminUploadIDPhoto)
		authRequired.DELETE("/admin/user-management/:id/id-photo", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userOnboardingHandler.AdminDeleteIdPhoto)
		// #1810: 详情对话框实名核身区块（模块 1 身份证信息采集/拒绝采用）。
		authRequired.PUT("/admin/user-management/:id/id-card", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userManagementHandler.UpdateIdCard)
		authRequired.POST("/admin/user-management/:id/id-photo/reject", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), userManagementHandler.RejectIdPhotos)

		siteRequired := authRequired.Group("")
		{
			siteRequired.GET("/common/sites", siteHandler.ListSites)
			siteRequired.POST("/merchant/sites", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermOrganizationCreate), siteHandler.CreateSite)
			siteRequired.PUT("/merchant/sites/:id", middleware.ExplicitTenantScope(), middleware.RequireSysPerm(middleware.SysPermOrganizationUpdate), siteHandler.UpdateSite)
			siteRequired.DELETE("/merchant/sites/:id", middleware.RequireSysPerm(middleware.SysPermOrganizationDelete), siteHandler.DeleteSite)
			siteRequired.GET("/sites/tree", middleware.ExplicitTenantScope(), siteHandler.GetSiteTree)
			// #2114：站点成员管理限站点管理员及以上（ADMIN/OWNER），顾客/员工不可增删成员
			siteRequired.GET("/sites/:id/members", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), siteMemberHandler.ListMembers)
			siteRequired.POST("/sites/:id/members", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), siteMemberHandler.AddMember)
			// #2114 网点申请非本商户成员加入（P2 已注册 / P3 未注册）→ 交商户管理员审批
			siteRequired.POST("/sites/:id/members/apply", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), handlers.ApplySiteMembership)
			// #2031 邀请制自助加入：管理员只发邀请码，本人登录后接受（一人一号）
			// #2216: 匿名邀请码创建已下线（只认定向邀请，见 /user/invitations/pending）。
			siteRequired.POST("/sites/:id/invites/send", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), handlers.SendStaffInvite)
			siteRequired.PUT("/sites/:id/members/:uid", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), siteMemberHandler.UpdateMemberRole)
			siteRequired.DELETE("/sites/:id/members/:uid", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), siteMemberHandler.RemoveMember)
			// #3623 网点管理员提交/查看转出申请（仅本网点，商户管理员审批）
			siteRequired.POST("/sites/:id/members/:uid/transfer-requests", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), handlers.CreateSiteTransferRequest)
			siteRequired.GET("/sites/:id/transfer-requests", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), handlers.ListSiteTransferRequests)
			// Staff/User management routes (Issue #333)
			authRequired.GET("/staff", middleware.RequireRole("ADMIN", "OWNER", "NAMESPACE_ADMIN"), staffHandler.ListStaff)
			authRequired.POST("/users/me/resend-email-confirmation", staffHandler.ResendEmailConfirmation)
			authRequired.POST("/user/reset-password", handlers.ResetPasswordSelf)
			authRequired.POST("/user/change-password", handlers.ChangePasswordSelf)
			authRequired.POST("/users", middleware.RequireSysPerm(middleware.SysPermUserCreate), staffHandler.CreateUser)
			// #2429：编辑页按 id 加载（不依赖前端 state；返回归属网点/直属商户标识）
			authRequired.GET("/admin/staff/:id", middleware.RequireSysPerm(middleware.SysPermUserList), staffHandler.GetStaffUser)
			authRequired.PUT("/users/:id", middleware.RequireSysPerm(middleware.SysPermUserUpdate), staffHandler.UpdateUser)
			authRequired.DELETE("/users/batch", middleware.RequireSysPerm(middleware.SysPermUserDelete), staffHandler.BatchDeleteUsers)
			authRequired.POST("/users/reset-password", middleware.RequireSysPerm(middleware.SysPermUserUpdate), staffHandler.ResetPassword)
			authRequired.GET("/users/check", staffHandler.CheckUserExists)
			authRequired.POST("/users/:id/activate", staffHandler.ActivateUser)
			authRequired.GET("/instrument-photo-specs/:category_id", handlers.GetInstrumentPhotoSpecs)

		}

		propertyRequired := authRequired.Group("")
		{
			propertyRequired.GET("/properties", propertyHandler.ListProperties)
			propertyRequired.GET("/properties/:id/options/search", propertyHandler.SearchPropertyOptions)

			propertyRequiredWithAdmin := propertyRequired.Group("")
			propertyRequiredWithAdmin.Use(middleware.RequireCusPerm("attribute:manage"))
			propertyRequiredWithAdmin.POST("/property", propertyHandler.CreateProperty)
			propertyRequiredWithAdmin.PUT("/property/:id", propertyHandler.UpdateProperty)
			propertyRequiredWithAdmin.POST("/property/option", propertyHandler.CreatePropertyOption)
			propertyRequiredWithAdmin.PUT("/property/confirm", propertyHandler.ConfirmPropertyValue)
			propertyRequiredWithAdmin.PUT("/property/merge", propertyHandler.MergePropertyValues)
		}

		inventoryRequired := authRequired.Group("")
		inventoryRequired.Use(middleware.RequireRole("ADMIN", "OWNER", "site_admin"))
		{
			inventoryRequired.GET("/merchant/inventory", inventoryHandler.ListInventory)
			inventoryRequired.POST("/merchant/inventory/transfer", inventoryHandler.TransferInventory)
			inventoryRequired.GET("/merchant/inventory/transfers", inventoryHandler.ListTransfers)
			inventoryRequired.GET("/inventory/rent-setting", inventoryHandler.GetRentSetting)
			inventoryRequired.PUT("/inventory/rent-setting/batch", inventoryHandler.BatchUpdateRent)
		}

		// Pricing system routes (Issue #689)
		authRequired.GET("/pricing/templates", handlers.ListPricingTemplates)
		authRequired.GET("/pricing/merchant-config", handlers.GetMerchantPricingConfig)
		authRequired.PUT("/pricing/merchant-config", middleware.RequireRole("OWNER"), middleware.RequireCusPerm("instrument:price_config"), handlers.UpdateMerchantPricingConfig)
		authRequired.GET("/instruments/:id/pricing-v2", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), middleware.RequireCusPerm("instrument:read"), handlers.GetInstrumentPricingV2)
		authRequired.PUT("/instruments/batch-pricing", middleware.ExplicitTenantScope(), middleware.RequireRole("ADMIN", "OWNER", "site_admin"), handlers.BatchSetInstrumentPricing)

		userRequired := authRequired.Group("")
		{
			userRequired.GET("/user/ownership/:id", handlers.GetOwnershipInfo)
			userRequired.GET("/user/ownership/:id/download", handlers.DownloadOwnershipCertificate)
			userRequired.POST("/orders/:id/transfer-ownership", handlers.TriggerOwnershipTransfer)
			userRequired.PUT("/orders/:id/terminate", handlers.TerminateOrder)
			userRequired.GET("/user/:userId/id-photos", userOnboardingHandler.GetUserIdPhotos)
			userRequired.POST("/orders/:id/refund", userSettlementHandler.StaffRefundOrder)
		}

		// #1886: legacy maintenance ticket routes removed (deprecated per #1888 R6)
		maintRequired := authRequired.Group("")
		maintRequired.Use(middleware.RequireCusPerm("instrument:maintain"))

		{
			// Outbound confirmation routes for mini-program (must be before /orders/:id)
			outboundHandler := handlers.NewOutboundHandler(database.GetDB())
			authRequired.GET("/orders/:id/outbound-photos", middleware.ExplicitTenantScope(), outboundHandler.GetOutboundPhotos)
			authRequired.POST("/orders/:id/outbound-confirm", middleware.ExplicitTenantScope(), outboundHandler.ConfirmOutbound)

			// Assessment routes for damage comparison (must be before /orders/:id)
			assessmentHandler := handlers.NewAssessmentHandler(database.GetDB())
			authRequired.GET("/orders/:id/assessment", middleware.ExplicitTenantScope(), assessmentHandler.GetAssessmentData)
			authRequired.POST("/orders/:id/assessment", middleware.ExplicitTenantScope(), assessmentHandler.SubmitAssessment)

			// Label management routes for tag normalization
			labelHandler := handlers.NewLabelHandler(database.GetDB())
			authRequired.GET("/labels", labelHandler.GetLabels)
			authRequired.POST("/labels", labelHandler.CreateLabel)
			authRequired.PUT("/labels/:id/approve", labelHandler.ApproveLabel)
			authRequired.PUT("/labels/:id/reject", labelHandler.RejectLabel)
			authRequired.POST("/labels/merge", labelHandler.MergeLabels)

			// New repair state machine API (flat, replacing ticket/session layers)
			// #1882: repair:* permissions with legacy instrument:maintain fallback
			// until IAM role-template bitmaps are resynced and users regranted.
			repairRequired := maintRequired
			repairRequired.POST("/repair/:id/start", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:start", "instrument:maintain"), repairHandler.StartRepair)
			repairRequired.POST("/repair/:id/complete", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:complete", "instrument:maintain"), repairHandler.CompleteRepair)
			repairRequired.POST("/repair/:id/takeover", middleware.ExplicitTenantScope(), repairHandler.TakeoverRepair)
			repairRequired.POST("/repair/:id/reassign", middleware.ExplicitTenantScope(), repairHandler.ReassignRepair)
			repairRequired.POST("/repair/:id/accept", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:accept", "instrument:maintain"), repairHandler.AcceptRepair)
			repairRequired.POST("/repair/:id/reject", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:accept", "instrument:maintain"), repairHandler.RejectRepair)
			repairRequired.POST("/repair/:id/records", middleware.ExplicitTenantScope(), repairHandler.AddRecord)
			repairRequired.GET("/repair/:id/records", middleware.ExplicitTenantScope(), repairHandler.ListRecords)
			repairRequired.GET("/repair/mine", middleware.ExplicitTenantScope(), repairHandler.ListMyRepairs)
			repairRequired.GET("/repair/pending", middleware.ExplicitTenantScope(), repairHandler.ListPendingRepairs)
			repairRequired.GET("/repair/acceptance", middleware.ExplicitTenantScope(), repairHandler.ListAcceptanceRepairs)

			// Warning routes (Issue #1140)
			authRequired.GET("/warnings", handlers.ListWarnings)
			authRequired.POST("/warnings", handlers.CreateWarning)
			authRequired.GET("/warnings/:id", handlers.GetWarning)
			authRequired.PUT("/warnings/:id/status", handlers.UpdateWarningStatus)

			// Warning notification settings (#1898): per-level e-mail recipients.
			authRequired.GET("/warning-settings", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.GetWarningSettings)
			authRequired.PUT("/warning-settings", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.UpdateWarningSettings)

			// Platform WeCom robot test (#1909).
			authRequired.POST("/warning-settings/test-webhook", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.TestPlatformWebhook)

			// Merchant WeCom robot (#1909): merchant admins configure their own.
			authRequired.GET("/merchant/notification-webhook", handlers.GetMerchantWebhook)
			authRequired.PUT("/merchant/notification-webhook", handlers.UpdateMerchantWebhook)
			authRequired.POST("/merchant/notification-webhook/test", handlers.TestMerchantWebhook)

			// SMTP configuration (#1910): UI-managed DirectMail + env fallback.
			authRequired.GET("/admin/smtp-config", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.GetSMTPConfig)
			authRequired.PUT("/admin/smtp-config", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.UpdateSMTPConfig)
			authRequired.POST("/admin/smtp-config/test", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.TestSMTPConfig)

			// Transit route routes (Issue #1133) — #1935 audit Bug3: 补后端权限门
			authRequired.GET("/transit-routes", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.ListTransitRoutes)
			authRequired.POST("/transit-routes", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.CreateTransitRoute)
			authRequired.DELETE("/transit-routes/:id", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.DeleteTransitRoute)
			// #1935: 平台级中转网点管理（中转中心）— 权限门 sys_perm bit5（SysPermTenantView，
			// 与前端 App.jsx sysPermBits:[5] 一致；audit Bug3：此前任意登录用户可调用）
			authRequired.GET("/admin/transit-sites", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.ListAdminTransitSites)
			authRequired.POST("/admin/transit-sites", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.CreateAdminTransitSite)
			authRequired.PUT("/admin/transit-sites/:id", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.UpdateAdminTransitSite)
			authRequired.DELETE("/admin/transit-sites/:id", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.DeleteAdminTransitSite)
			authRequired.GET("/admin/transit-sites/:id/members", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.ListTransitSiteMembers)
			authRequired.POST("/admin/transit-sites/:id/members", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.AddTransitSiteMember)
			authRequired.PUT("/admin/transit-sites/:id/members/:user_id", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.UpdateTransitSiteMemberRole)
			authRequired.DELETE("/admin/transit-sites/:id/members/:user_id", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.RemoveTransitSiteMember)
			// #1936: 受控网点候选列表（中转路由创建下拉；fix audit #1936 Bug1 — GET /sites 不存在）
			authRequired.GET("/admin/controlled-sites", middleware.RequireSysPerm(middleware.SysPermTenantView), handlers.ListControlledSites)

			// Transit order routes (Issue #1134)
			authRequired.GET("/transit-orders", handlers.ListTransitOrders)
			authRequired.POST("/transit-orders/:id/receive", handlers.TransitOrderReceive)
			authRequired.POST("/transit-orders/:id/repack", handlers.TransitOrderRepack)
			authRequired.POST("/transit-orders/:id/ship", handlers.TransitOrderShip)

			// Quote routes (Issue #1148)
			// authRequired quotes routes removed in v3 — moved to userOptionalAuth as nested /repair-requests/:id/quotes

			// Repair request routes (Issue #1110)
			repairReqRequired := authRequired
			repairReqRequired.PUT("/repair-requests/:id/return-shipping", middleware.ExplicitTenantScope(), repairReqHandler.ReturnShipping)
			// v3 repair-request transit routes
			repairReqRequired.POST("/repair-requests/:id/transit-process", middleware.ExplicitTenantScope(), repairReqHandler.TransitProcess)
			repairReqRequired.POST("/repair-requests/:id/receive", middleware.ExplicitTenantScope(), repairReqHandler.Receive)
			repairReqRequired.POST("/repair-requests/:id/complete", middleware.ExplicitTenantScope(), repairReqHandler.CompleteRepairRequest)
			repairReqRequired.POST("/repair-requests/:id/transit-relay", middleware.ExplicitTenantScope(), repairReqHandler.TransitRelay)
			// #1942 阶段2 维修服务（type='service'）师傅/员工端
			// #1950 F7：权限对齐 v3 repair:*（fallback instrument:maintain，师傅角色拥有）
			repairReqRequired.POST("/repair-services/:id/quote", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:accept", "instrument:maintain"), repairServiceHandler.Quote)
			repairReqRequired.POST("/repair-services/:id/legs", middleware.ExplicitTenantScope(), repairServiceHandler.AddLegFee)
			repairReqRequired.POST("/repair-services/:id/adjust", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:accept", "instrument:maintain"), repairServiceHandler.Adjust)
			repairReqRequired.POST("/repair-services/:id/receive", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:complete", "instrument:maintain"), repairServiceHandler.Receive) // #2116 收货确认
			repairReqRequired.POST("/repair-services/:id/start", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:complete", "instrument:maintain"), repairServiceHandler.Start)     // #2116 开始维修
			repairReqRequired.POST("/repair-services/:id/complete", middleware.ExplicitTenantScope(), middleware.RequireAnyCusPerm("repair:complete", "instrument:maintain"), repairServiceHandler.Complete)
			repairReqRequired.POST("/repair-services/:id/dispatch", middleware.ExplicitTenantScope(), repairServiceHandler.Dispatch)
			repairReqRequired.GET("/repair-services/pending-dispatch", repairServiceHandler.ListPendingDispatch)
			// #2229：网点管理员在询价阶段转派给本商户其他维修师（原因必填，留痕时间线+审计）
			repairReqRequired.POST("/repair-services/:id/reassign", middleware.ExplicitTenantScope(), repairServiceHandler.Reassign)
			// #1954 RS-API-2：师傅/员工任务列表（员工上下文，JWT oid 作用域）
			repairReqRequired.GET("/repair-services", repairServiceHandler.ListTasks)

			// Repair config routes (Issue #1118) — merchant_admin only
			authRequired.GET("/config/repair", middleware.ExplicitTenantScope(), middleware.RequireRole("OWNER"), handlers.GetRepairAllSettings)
			authRequired.GET("/config/repair/single", middleware.ExplicitTenantScope(), middleware.RequireRole("OWNER"), handlers.GetRepairSetting)
			authRequired.PUT("/config/repair/single", middleware.ExplicitTenantScope(), middleware.RequireRole("OWNER"), handlers.SetRepairSetting)
			// v3 system-level check_fee (namespace_admin should be used when permission framework in place)
			authRequired.GET("/config/repair/check-fee", handlers.GetCheckFee)
			authRequired.PUT("/config/repair/check-fee", middleware.ExplicitTenantScope(), handlers.SetCheckFee)
			// Home menu config (category visibility/sort for WeChat homepage)
			authRequired.GET("/config/home-menu", handlers.GetHomeMenuConfig)
			authRequired.PUT("/config/home-menu", handlers.SetHomeMenuConfig)
			authRequired.GET("/sites/:id/config/shipping-fee", handlers.GetSiteShippingFee)
			authRequired.PUT("/sites/:id/config/shipping-fee", handlers.SetSiteShippingFee)

			// Repair appeal routes (Issues #1115, #1116, #1119)
			authRequired.GET("/repair-appeals", middleware.ExplicitTenantScope(), handlers.ListAppeals)
			authRequired.POST("/repair-appeals/:id/close", middleware.ExplicitTenantScope(), handlers.CloseAppeal)
			authRequired.POST("/repair-appeals/:id/review", middleware.ExplicitTenantScope(), handlers.ReviewAppeal)
			authRequired.POST("/repair-appeals/:id/forward", middleware.ExplicitTenantScope(), handlers.ForwardAppeal)

			// Issue #305: Appeal Processing Routes
			authRequired.GET("/appeals", appealHandler.ListAppeals)
			authRequired.GET("/appeals/:id", appealHandler.GetAppeal)
			authRequired.PUT("/appeals/:id/resolve", appealHandler.ResolveAppeal)
			authRequired.GET("/user/appeals", appealHandler.ListAppeals)

			// Issue #306: Warehouse Routes
			authRequired.GET("/warehouse/orders", warehouseHandler.ListOrders)
			authRequired.PUT("/warehouse/orders/:id/shipping", warehouseHandler.UpdateShipping)
			authRequired.PUT("/warehouse/orders/:id/return-inspect", warehouseHandler.InspectReturn)
			authRequired.PUT("/warehouse/orders/:id/damage", warehouseHandler.AssessDamage)
			// Issue #1557: Staff cancel (e.g. deposit-free order guarantor fails verification)
			authRequired.POST("/warehouse/orders/:id/staff-cancel", handlers.StaffCancelOrder)

			// Issue #307: User Rental Routes
			// /user/instruments require tenant context (org binding required)
			authRequired.GET("/user/instruments", userRentalHandler.ListInstruments)
			authRequired.GET("/user/instruments/:id", userRentalHandler.GetInstrument)

			// User-friendly routes: auth required but org binding optional (guest support)
			userOptionalAuth := api.Group("")
			userOptionalAuth.Use(middleware.OptionalIAMInterceptor(iamService, iamClient))
			userOptionalAuth.Use(middleware.NoCache())
			userOptionalAuth.Use(middleware.AuditLogger(auditWriter))
			{
				// #2075: /upload 移至顾客可达组——原在 authRequired，顾客上下文（D1，tid="")
				// 的 JWT 会被 40104 拒绝，导致维修服务单/归还等顾客照片上传永远失败。
				// 匿名防护不变：HandleUpload 内显式校验 GetUserID（Optional 拦截器对无 token
				// 请求不注入 claims）。
				userOptionalAuth.POST("/upload", handlers.HandleUpload)
				// #3565: 账密多上下文选择 + 已登录账号上下文查询/切换
				userOptionalAuth.POST("/auth/login-select", authHandler.PostLoginSelect)
				userOptionalAuth.GET("/auth/login-contexts", authHandler.LoginContexts)
				// #2320: H5 生产端 JS 错误上报（匿名可调；只写 audit_logs，不产生业务副作用）
				userOptionalAuth.POST("/client-error", handlers.ClientError)
				userOptionalAuth.POST("/user/orders", userRentalHandler.CreateOrder)
				// #2031 A: 本人自助获得顾客身份（禁止管理员代挂；无组织创建）
				userOptionalAuth.POST("/user/register-as-customer", handlers.RegisterAsCustomer)
				// #3168 S1: 顾客自助注销（软删 + IAM 终态 + 微信解绑 + 核身批次作废）
				userOptionalAuth.POST("/user/account/cancel", handlers.NewAccountCancelHandler().CancelAccount)
				// #2031 邀请制自助加入：本人用邀请码把员工身份加到自己的账户
				userOptionalAuth.POST("/user/accept-invite", handlers.AcceptInvite)
				userOptionalAuth.GET("/user/invitations/pending", handlers.ListMyPendingInvitations)
				userOptionalAuth.POST("/user/invitations/:id/accept", handlers.AcceptInvitation)
				userOptionalAuth.POST("/user/invitations/:id/reject", handlers.RejectInvitation)
				// #2041 待提交订单缓存（未实名被拦截 → 缓存 → 实名通过后回跳继续提交）
				userOptionalAuth.POST("/user/pending-orders", handlers.CreatePendingOrder)
				userOptionalAuth.GET("/user/pending-orders", handlers.ListPendingOrders)
				userOptionalAuth.DELETE("/user/pending-orders/:id", handlers.DeletePendingOrder)
				userOptionalAuth.POST("/user/orders/batch", userRentalHandler.BatchCreateOrder)
				userOptionalAuth.POST("/rental/calculate", userRentalHandler.CalculateRental)
				userOptionalAuth.GET("/user/contracts", userRentalHandler.ListContracts)
				userOptionalAuth.GET("/user/contracts/:id", userRentalHandler.GetContract)
				userOptionalAuth.GET("/user/orders/counts", userRentalHandler.GetOrderCounts)
				userOptionalAuth.GET("/orders", handlers.GetOrders)
				userOptionalAuth.GET("/orders/:id", handlers.GetOrder)
				userOptionalAuth.GET("/orders/:id/logs", handlers.GetOrderLogs)
				// #2327: 微信支付分信用评测（reduced/zero 档）
				if payscoreHandler != nil && payScoreProvider != nil {
					userOptionalAuth.POST("/orders/:id/credit-assessment", payscoreHandler.CreateAssessment)
					userOptionalAuth.GET("/orders/:id/credit-status", payscoreHandler.GetCreditStatus)
				}
				userOptionalAuth.POST("/orders/:id/return", handlers.ReturnOrder)
				userOptionalAuth.POST("/discount-codes/apply", handlers.ApplyDiscountCode)
				userOptionalAuth.POST("/orders/:id/cancel-by-user", handlers.CancelOrderByCustomer)
				// #3428：担保协议（顾客本人读状态 / 上传签字件 / 鉴权读取签字件）。
				// 顾客 tid 为空，必须挂在 userOptionalAuth（#833 教训）。
				userOptionalAuth.GET("/orders/:id/agreement", handlers.GetOrderAgreement)
				userOptionalAuth.GET("/orders/:id/agreement/instance", handlers.GetAgreementInstance)
				userOptionalAuth.POST("/orders/:id/agreement/signed", handlers.UploadSignedAgreement)
				userOptionalAuth.GET("/orders/:id/agreement/signed", handlers.GetSignedAgreement)
				userOptionalAuth.GET("/orders/by-instrument-sn", handlers.GetOrderByInstrumentSN)
				userOptionalAuth.GET("/common/sites/nearby", siteHandler.GetNearbySites)
				// #1974 T1（2026-09-18 设计变更）：师傅**直属商户**——档案驱动
				// RS-API-1 列表 / RS-API-8 详情（顾客上下文，公共口径）
				userOptionalAuth.GET("/common/repair-technicians", technicianProfileHandler.PublicList)
				userOptionalAuth.GET("/common/repair-technicians/:id", technicianProfileHandler.PublicGet)
				// RS-API-9 活跃会话计数（师傅本人；未登录 401——handler 内校验）
				userOptionalAuth.GET("/common/repair-technicians/active-session-count", technicianProfileHandler.ActiveSessionCount)
				userOptionalAuth.GET("/common/sites/:id", siteHandler.GetSiteDetail)
				userOptionalAuth.POST("/orders/:id/pay", handlers.PayOrder)
				userOptionalAuth.POST("/orders/:id/renewal/calculate", handlers.CalculateRenewal)
				userOptionalAuth.POST("/orders/:id/renewal/confirm", handlers.ConfirmRenewal)
				userOptionalAuth.POST("/pay/prepay", handlers.PrepayOrder)
				// #2291: 优惠码预览校验（服务端唯一计算源）
				userOptionalAuth.POST("/coupons/validate", handlers.ValidateCoupon)
				userOptionalAuth.POST("/pay/calculate", handlers.CalculatePayment)
				userOptionalAuth.POST("/pay/query", handlers.QueryPayment)
				userOptionalAuth.GET("/users/me", staffHandler.GetCurrentUser)
				userOptionalAuth.PUT("/users/me", staffHandler.UpdateCurrentUser)
				userOptionalAuth.GET("/membership/benefits", handlers.GetMembershipBenefits)
				// #1790 T2: 自拍采集存储（userOptionalAuth——顾客 USER 角色 tid/oid 空，#833 教训）
				userOptionalAuth.POST("/user/face-capture", faceCaptureHandler.SubmitFaceCapture)
				userOptionalAuth.GET("/user/face-capture/status", faceCaptureHandler.GetFaceCaptureStatus)
				userOptionalAuth.POST("/users/me/avatar", handlers.UploadUserAvatar)
				userOptionalAuth.PUT("/warehouse/orders/:id/delivery", warehouseHandler.ConfirmDelivery)
				userOptionalAuth.GET("/user/addresses", userAddressHandler.ListAddresses)
				userOptionalAuth.POST("/user/addresses", userAddressHandler.CreateAddress)
				userOptionalAuth.PUT("/user/addresses/:id", userAddressHandler.UpdateAddress)
				userOptionalAuth.PUT("/user/addresses/:id/default", userAddressHandler.SetDefaultAddress)
				userOptionalAuth.DELETE("/user/addresses/:id", userAddressHandler.DeleteAddress)
				userOptionalAuth.GET("/user/onboarding", userOnboardingHandler.GetOnboardingStatus)
				userOptionalAuth.PUT("/user/onboarding", userOnboardingHandler.CompleteOnboarding)
				userOptionalAuth.POST("/user/identity/submit", handlers.SubmitIdentityReview)
				userOptionalAuth.POST("/user/id-photo", userOnboardingHandler.UploadIDPhoto)
				userOptionalAuth.GET("/user/id-photos", userOnboardingHandler.GetIdPhotos)
				userOptionalAuth.DELETE("/user/id-photo", userOnboardingHandler.DeleteIdPhoto)

				// Face verification routes (#1787)
				userOptionalAuth.POST("/user/face-verify/token", faceVerifyHandler.Token)
				userOptionalAuth.POST("/user/face-verify/result", faceVerifyHandler.Result)

				// Points wallet routes (prepaid purchase removed #1670)
				userOptionalAuth.GET("/user/points/balance", userPointsHandler.GetBalance)
				userOptionalAuth.GET("/user/points/transactions", userPointsHandler.ListTransactions)
				userOptionalAuth.GET("/user/guarantors", guarantorHandler.ListGuarantors)
				userOptionalAuth.POST("/user/guarantors", guarantorHandler.CreateGuarantor)
				userOptionalAuth.DELETE("/user/guarantors/:id", guarantorHandler.DeleteGuarantor)
				// #1782: ID card OCR for guarantor deposit-free application
				userOptionalAuth.POST("/user/idcard-ocr", guarantorHandler.OCRIDCard)
				// #1867: deposit-free eligibility for the checkout waiver toggle
				userOptionalAuth.GET("/user/deposit-waiver/eligibility", handlers.GetDepositWaiverEligibility)

				// Invoice application routes (#1786)
				// #1942 阶段2 维修服务（type='service'）顾客端
				userOptionalAuth.POST("/user/repair-services", repairServiceHandler.Create)
				userOptionalAuth.GET("/user/repair-services", repairServiceHandler.ListMine)
				userOptionalAuth.GET("/user/repair-services/:id", repairServiceHandler.Get)
				userOptionalAuth.POST("/user/repair-services/:id/select-technician", repairServiceHandler.SelectTechnician)
				userOptionalAuth.POST("/user/repair-services/:id/accept", repairServiceHandler.AcceptQuote)
				userOptionalAuth.POST("/user/repair-services/:id/quote/decline", repairServiceHandler.DeclineQuote) // #2093
				userOptionalAuth.POST("/user/repair-services/:id/ship", repairServiceHandler.Ship)
				userOptionalAuth.POST("/user/repair-services/:id/adjust/accept", repairServiceHandler.AdjustAccept)
				userOptionalAuth.POST("/user/repair-services/:id/adjust/decline", repairServiceHandler.AdjustDecline)
				userOptionalAuth.POST("/user/repair-services/:id/review", repairServiceHandler.Review)

				userOptionalAuth.GET("/user/invoices/eligible", invoiceHandler.ListEligible)
				userOptionalAuth.POST("/user/invoices", invoiceHandler.Submit)
				userOptionalAuth.GET("/user/invoices", invoiceHandler.ListApplications)
				userOptionalAuth.GET("/user/invoices/:id", invoiceHandler.GetApplication)

				userOptionalAuth.GET("/user/settlements/:id/calculate", userSettlementHandler.CalculateSettlement)
				userOptionalAuth.POST("/user/settlements/:id", userSettlementHandler.ConfirmSettlement)
				userOptionalAuth.GET("/user/settlements/:id", userSettlementHandler.GetSettlement)
				userOptionalAuth.GET("/notifications/unread-count", handlers.GetUnreadCount)
				userOptionalAuth.GET("/notifications", handlers.GetNotifications)
				userOptionalAuth.POST("/notifications/mark-all-read", handlers.MarkAllNotificationsRead)
				userOptionalAuth.GET("/notifications/:id", handlers.GetNotificationDetail)
				userOptionalAuth.POST("/notifications/:id/read", handlers.MarkNotificationRead)
				userOptionalAuth.GET("/user-instruments/lookup", repairReqHandler.UserInstrumentLookup)
				userOptionalAuth.GET("/site-members/me", handlers.GetMyRoles)
				userOptionalAuth.POST("/repair-appeals", handlers.CreateAppeal)
				userOptionalAuth.POST("/appeals", appealHandler.SubmitAppeal)
				userOptionalAuth.POST("/appeals/:id/agree", appealHandler.AgreeDamage)
				userOptionalAuth.GET("/repair-requests", repairReqHandler.List)
				userOptionalAuth.GET("/repair-requests/:id", repairReqHandler.Get)
				userOptionalAuth.GET("/repair-requests/:id/records", repairReqHandler.ListRecords)
				userOptionalAuth.POST("/repair-requests/:id/records", repairReqHandler.AddRecord)
				userOptionalAuth.POST("/repair-requests/:id/pay", repairReqHandler.PayRepairRequest)
				userOptionalAuth.PUT("/repair-requests/:id/tracking", repairReqHandler.UpdateTracking)
				userOptionalAuth.POST("/repair-requests/:id/requote", repairReqHandler.Requote)
				userOptionalAuth.POST("/repair-requests/:id/requote-reject", repairReqHandler.RejectRequote)
				// v3 quoting subsystem (nested under repair-requests)
				// #1881: submission requires an authenticated repair technician
				authRequired.POST("/repair-requests/:id/quotes", handlers.SubmitQuote)
				userOptionalAuth.GET("/repair-requests/:id/quotes", handlers.ListQuotes)
				userOptionalAuth.POST("/repair-requests/:id/quotes/:qid/accept", handlers.AcceptQuote)
				userOptionalAuth.POST("/repair-requests/:id/confirm-receipt", repairReqHandler.ConfirmReceipt)
				// Referral / promo QR code system
				referralHandler := handlers.NewReferralHandler()
				userOptionalAuth.GET("/users/me/promo-qrcode", referralHandler.GetPromoQR)
				userOptionalAuth.GET("/users/me/referrals", referralHandler.ListReferrals)
				userOptionalAuth.GET("/ref/landing", referralHandler.LandingPage)
				// WeChat binding (PC → WeChat scan)
				userOptionalAuth.POST("/users/me/wechat-bind", bindHandler.GenBindToken)
				userOptionalAuth.GET("/users/me/wechat-bind/:token", bindHandler.PollBindToken)
				userOptionalAuth.POST("/users/me/wx-bind", staffHandler.WxBindCurrentUser)
				// #2228 P3：一微信一账户——冲突提示合并后，本人确认执行合并（X→Y）
				userOptionalAuth.POST("/users/me/wx-merge", staffHandler.WxMergeCurrentUser)
				userOptionalAuth.POST("/users/me/wechat-unbind", bindHandler.Unbind)
			}

			// #1879/#3656: merchant repair-request list (PC admin; handler-level unified visibility predicate)
			authRequired.GET("/merchant/repair-requests", middleware.ExplicitTenantScope(), handlers.ListMerchantRepairRequests)
			// #3656 Rev3: technician claims an unassigned work order (concurrency-safe conditional UPDATE)
			authRequired.POST("/repair-requests/:id/claim", middleware.ExplicitTenantScope(), handlers.ClaimRepairRequest)

			// Permission Management (merchant admin only, sys_perm bit 26)
			permRequired := authRequired.Group("")
			permRequired.Use(middleware.RequireSysPerm(middleware.SysPermPermissionCreate))
			{
				permRequired.GET("/admin/users", permManageHandler.ListUsers)
				permRequired.PUT("/admin/users/:id/permissions", permManageHandler.SetUserPermissions)
				permRequired.PUT("/admin/users/:id/roles", permManageHandler.SetUserRole)
				permRequired.GET("/admin/roles", roleManageHandler.ListRoles)
				permRequired.POST("/admin/roles", roleManageHandler.CreateRole)
				permRequired.PUT("/admin/roles/:id", roleManageHandler.UpdateRole)
				permRequired.DELETE("/admin/roles/:id", roleManageHandler.DeleteRole)
			}

			systemHandler := handlers.NewSystemHandler()
			authRequired.GET("/system/clients", middleware.RequireSysPerm(middleware.SysPermNamespaceView), systemHandler.GetClients)
			authRequired.GET("/system/tenants", middleware.RequireSysPerm(middleware.SysPermTenantList), systemHandler.GetTenants)
			authRequired.GET("/settings/:key", handlers.GetSetting)
			authRequired.PUT("/settings/:key", middleware.RequireSysPerm(middleware.SysPermTenantUpdate), handlers.UpsertSetting)
			authRequired.PUT("/admin/content/:key", handlers.UpsertGlobalSetting)

			dashboardHandler := handlers.NewDashboardHandler(database.GetDB())
			authRequired.GET("/admin/dashboard/stats", dashboardHandler.GetDashboardStats)
			authRequired.GET("/admin/dashboard/near-transfers", dashboardHandler.GetNearTransfers)
			authRequired.GET("/admin/billing/report", handlers.GetBillingReport)
			authRequired.GET("/admin/merchant/:id/settlement", handlers.GetSettlementConfig)
			authRequired.PUT("/admin/merchant/:id/settlement", handlers.UpsertSettlementConfig)
			authRequired.POST("/admin/merchant/:id/settlement/receiver-auth", handlers.CreateSettlementReceiverAuth)
			authRequired.GET("/admin/merchant/:id/settlement/receiver-auth/:auth_id", handlers.GetSettlementReceiverAuth)

			// Audit Log routes (Issue #598)
			authRequired.GET("/admin/audit-logs", handlers.ListAuditLogs)
			authRequired.GET("/admin/audit-logs/:id", handlers.GetAuditLog)
			authRequired.POST("/admin/audit-logs/export", handlers.ExportAuditLogs)

			// Issue #423: Bulk Import Routes
			authRequired.POST("/admin/bulk-import/organizations", middleware.RequireSysPerm(middleware.SysPermOrganizationCreate), bulkImportHandler.ImportOrganizations)
			authRequired.POST("/admin/bulk-import/accounts", middleware.RequireSysPerm(middleware.SysPermUserCreate), bulkImportHandler.ImportAccounts)
			authRequired.GET("/admin/bulk-import/template/organizations", middleware.RequireSysPerm(middleware.SysPermOrganizationCreate), bulkImportHandler.DownloadOrganizationTemplate)
			authRequired.GET("/admin/bulk-import/template/accounts", middleware.RequireSysPerm(middleware.SysPermUserCreate), bulkImportHandler.DownloadAccountTemplate)

			leaseHandler := handlers.NewLeaseHandler(database.GetDB())
			authRequired.GET("/merchant/leases", leaseHandler.ListLeases)
			authRequired.GET("/merchant/leases/:id", leaseHandler.GetLease)
			authRequired.POST("/merchant/leases", leaseHandler.CreateLease)
			authRequired.PUT("/merchant/leases/:id", leaseHandler.UpdateLease)
			authRequired.DELETE("/merchant/leases/:id", leaseHandler.TerminateLease)

			depositHandler := handlers.NewDepositHandler(database.GetDB())
			authRequired.GET("/merchant/deposits", depositHandler.ListDeposits)
			authRequired.POST("/merchant/deposits", depositHandler.CreateDeposit)
			authRequired.PUT("/merchant/deposits/:id", depositHandler.UpdateDeposit)
		}
	}
}

// appConfigPayload 是 GET /api/config 的唯一 payload 源（#3170 抽出包级函数，
// 便于测试直接断言能力位；注册点与响应外层 {"code":20000,"data":...} 不变）。
func appConfigPayload() gin.H {
	iamExternalURL := os.Getenv("BEACONIAM_EXTERNAL_URL")
	if iamExternalURL == "" {
		iamExternalURL = "http://localhost:5552"
	}

	faceProvider, faceAuto := handlers.FaceVerifyCapability()

	// PC Web configuration — derived from IAM_NAMESPACE + "_web"
	iamNamespace := os.Getenv("IAM_NAMESPACE")
	iamPCClientID := ""
	if iamNamespace != "" {
		iamPCClientID = iamNamespace + "_web"
	}
	if iamPCClientID == "" {
		iamPCClientID = os.Getenv("IAM_PC_CLIENT_ID")
	}
	if iamPCClientID == "" {
		iamPCClientID = "tuneloop-pc"
	}
	iamPCRedirectURI := os.Getenv("EXTERNAL_WEB_URL")
	if iamPCRedirectURI == "" {
		iamPCRedirectURI = "http://localhost:5554"
	}
	iamPCRedirectURI += "/callback"

	// WeChat Mini Program configuration — derived from IAM_NAMESPACE + "_wechat"
	iamWXClientID := ""
	if iamNamespace != "" {
		iamWXClientID = iamNamespace + "_wechat"
	}
	if iamWXClientID == "" {
		iamWXClientID = os.Getenv("IAM_WX_CLIENT_ID")
	}
	if iamWXClientID == "" {
		iamWXClientID = "tuneloop-wx"
	}
	iamWXRedirectURI := os.Getenv("EXTERNAL_MOBILE_URL")
	if iamWXRedirectURI == "" {
		iamWXRedirectURI = "http://localhost:5553"
	}
	iamWXRedirectURI += "/callback"

	return gin.H{
		"face_verify": gin.H{"provider": faceProvider, "auto_enabled": faceAuto},
		// #3170：信用评测能力位（与 face_verify 同层）。停用时前端据此隐藏评测入口。
		"credit_assessment": gin.H{"enabled": wechatpay.CreditAssessmentEnabled()},
		"pc": gin.H{
			"iamExternalUrl": iamExternalURL,
			"iamClientId":    iamPCClientID,
			"iamRedirectUri": iamPCRedirectURI,
		},
		"wx": gin.H{
			"iamExternalUrl": iamExternalURL,
			"iamClientId":    iamWXClientID,
			"iamRedirectUri": iamWXRedirectURI,
		},
		"appName":    "TuneLoop",
		"version":    Version,
		"build":      Build, // git 短码（make release 注入；dev 为 "dev"）
		"debug_mode": os.Getenv("DEBUG_MODE") == "true",
	}
}

func main() {
	// #1759: 显式声明业务时区为北京——服务器本地依赖隐式成立，但必须
	// 显式化防部署环境漂移。DB 迁移到 timestamptz 后，time.Now() 写入
	// 自动转 UTC 存储，JSON 输出带 Z，前端本地化显示。
	if loc, err := time.LoadLocation("Asia/Shanghai"); err == nil {
		time.Local = loc
	} else {
		log.Printf("[WARN] failed to load Asia/Shanghai tz: %v (fallback UTC)", err)
	}

	// Parse command line flags
	var envFile string
	flag.StringVar(&envFile, "env", "", "Path to .env file to load")
	migrateCover := flag.Bool("migrate-cover-images", false, "Generate cover images for instruments without one, then exit")
	migrateWebP := flag.Bool("migrate-display-webp", false, "Convert all display images to WebP, then exit")
	migrateBannerWebP := flag.Bool("migrate-banner-webp", false, "Convert legacy banner images to WebP, then exit")
	migrateBannerBlur := flag.Bool("migrate-banner-blur", false, "Generate blurred _blur.webp for banner images, then exit")

	migrateJSONBCents := flag.Bool("migrate-jsonb-cents", false, "Convert yuan amounts inside JSONB columns to cents (#1727), then exit")
	migrateJSONBCentsReverse := flag.Bool("migrate-jsonb-cents-reverse", false, "Reverse JSONB cents conversion back to yuan (rollback), then exit")
	gcMedia := flag.Bool("gc-media", false, "Garbage-collect orphan media files (unreferenced assets + batch-import dirs), then exit")
	migrateMediaOSS := flag.Bool("migrate-media-oss", false, "Backfill local media to OSS via MediaStorage (#1914 P4), then exit")
	ossConcurrency := flag.Int("oss-concurrency", 4, "Backfill concurrency (default 4)")
	ossResume := flag.String("oss-resume", "", "Only process keys listed in this failure list (JSONL)")
	ossOverwrite := flag.Bool("oss-overwrite", false, "Overwrite OSS objects whose size differs (default: error+skip)")
	previewWebP := flag.Bool("preview-display-webp", false, "Preview how many display images would be converted, then exit")
	requeueSecondDoc := flag.Bool("requeue-second-doc", false, "Requeue second-document review batches for legacy users with untyped second docs (#1921), then exit")
	dryRunFlag := flag.Bool("dry-run", false, "Dry-run mode")
	downloadPlatformCert := flag.Bool("download-platform-cert", false, "Download WeChat platform certificate and exit")
	setOrderDetailPath := flag.String("set-order-detail-path", "", "Set WeChat mini program order detail path (e.g. 'pages-weapp/order-detail/index?out_trade_no=${商品订单号}')")
	siteNameDrift := flag.Bool("site-name-drift", false, "Report sites.name/merchants.name vs IAM organization name drift (read-only dry-run), then exit")
	iamOrphanOrgs := flag.Bool("iam-orphan-orgs", false, "Report IAM organizations with no local site/merchant reference (read-only dry-run), then exit")
	// #3156: replay the LOCAL cache sync of an already finished IAM account merge.
	// The IAM side (user_org_relations.role / functional_roles) is repaired by
	// beaconiam#529; this flag only re-runs the local mirror.
	replayAccountMerge := flag.Bool("replay-account-merge", false,
		"Replay the local cache sync of a finished IAM account merge (X→Y), then exit")
	fromIAMSub := flag.String("from-iam-sub", "", "merged-away (obsolete) IAM subject for --replay-account-merge")
	toIAMSub := flag.String("to-iam-sub", "", "surviving IAM subject for --replay-account-merge")
	flag.Parse()

	// Load environment file if specified
	if envFile != "" {
		if err := godotenv.Load(envFile); err != nil {
			log.Printf("[WARN] Failed to load env file from %s: %v", envFile, err)
		} else {
			log.Printf("[INFO] Loaded configuration from: %s", envFile)
		}
	} else {
		// Try to load .env from current directory
		if err := godotenv.Load(); err == nil {
			log.Printf("[INFO] Loaded configuration from default .env file")
		}
	}

	cfg := database.LoadConfig()
	db, err := database.InitDB(cfg)
	if err != nil {
		panic("failed to initialize database: " + err.Error())
	}
	database.SetDB(db)

	if err := database.BootstrapDatabase(db); err != nil {
		fmt.Printf("FATAL: Database bootstrap failed: %v\n", err)
		fmt.Println("Please check your database connection and migration files.")
		os.Exit(1)
	}

	// #3560: 启动时幂等撤回无有效证件照素材的存量 pending 审核申请；
	// 失败只告警不阻塞启动（Queue 读取侧同样过滤空素材行）。
	if n, err := handlers.WithdrawEmptyPendingReviewBatches(db); err != nil {
		log.Printf("[FaceReview] withdraw empty pending review batches failed: %v", err)
	} else if n > 0 {
		log.Printf("[FaceReview] withdrew %d empty pending review batch(es)", n)
	}
	// #3836: 启动时幂等撤回存量 pending kind=identity 批次（已不再产生）；
	// 失败只告警不阻塞启动（Queue/Review 读取/写入侧同样拦截）。
	if n, err := handlers.WithdrawLegacyIdentityReviewBatches(db); err != nil {
		log.Printf("[FaceReview] withdraw legacy identity review batches failed: %v", err)
	} else if n > 0 {
		log.Printf("[FaceReview] withdrew %d legacy identity pending batch(es)", n)
	}
	// #3876: startup normalization must fail closed (FATAL) if it cannot safely
	// replay the merged-review normalization/invariant repair.
	if err := handlers.NormalizeIdentityReviewSessions(db); err != nil {
		fmt.Printf("FATAL: identity review normalization failed: %v\n", err)
		os.Exit(1)
	}

	// #2457 / #2459: 只读漂移报告（sites.name / merchants.name vs IAM organizations.name）。
	// 没有任何写路径：存量对齐由 Owner 裁定后交 ops 执行（Decision Lock D6）。
	if *siteNameDrift {
		// #2755: 退出码契约下沉到 services.RunSiteNameDriftCLI（文案/退出码/输出流逐字不变）。
		if rc := services.RunSiteNameDriftCLI(db, os.Stdout); rc != 0 {
			os.Exit(rc)
		}
		return
	}

	// #2743: 只读孤儿组织清单（IAM is_active 组织 vs 本地 sites/merchants 引用）。
	// 同样没有任何写路径：清理需 Owner 授权后由运维执行（Decision Lock D6）。
	if *iamOrphanOrgs {
		// #2749: 退出码契约下沉到 services.RunIAMOrphanOrgCLI（文案/退出码/输出流逐字不变）。
		if rc := services.RunIAMOrphanOrgCLI(db, os.Stdout); rc != 0 {
			os.Exit(rc)
		}
		return
	}

	// #3156: 存量合并账户的本地镜像重放（IAM 权威 → 本地 users/staff/roles）。
	// 前置：beaconiam#529 已在 IAM 侧回溯并 apply，否则重放读到的仍是旧权威，
	// 本地不会被「修好」（顺序写死在 docs/ops/user-cache-reconcile.md）。
	if *replayAccountMerge {
		if rc := handlers.RunMergedAccountReplayCLI(db, os.Stdout, *dryRunFlag, *fromIAMSub, *toIAMSub); rc != 0 {
			os.Exit(rc)
		}
		return
	}

	// Initialize WeChat Pay client
	wechatpay.InitGlobal(wechatpay.LoadConfig())

	// Download WeChat platform certificate and exit
	if *downloadPlatformCert {
		if err := wechatpay.DownloadAndSavePlatformCert(); err != nil {
			fmt.Printf("FATAL: Failed to download platform cert: %v\n", err)
			os.Exit(1)
		}
		fmt.Println("Platform certificate downloaded successfully")
		return
	}

	if *setOrderDetailPath != "" {
		if err := services.UpdateOrderDetailPath(*setOrderDetailPath); err != nil {
			fmt.Printf("FATAL: Failed to set order detail path: %v\n", err)
			os.Exit(1)
		}
		fmt.Printf("Order detail path set successfully: %s\n", *setOrderDetailPath)

		path, err := services.GetOrderDetailPath()
		if err != nil {
			fmt.Printf("WARN: Failed to verify order detail path: %v\n", err)
		} else {
			fmt.Printf("Verified order detail path: %s\n", path)
		}
		return
	}

	// One-off migration: generate cover images for instruments without one
	if *migrateCover {
		count, err := handlers.MigrateInstrumentCoverImages(*dryRunFlag)
		if err != nil {
			fmt.Printf("FATAL: Cover image migration failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d instruments would get cover images\n", count)
		} else {
			fmt.Printf("Cover image migration complete: %d cover images generated\n", count)
		}
		os.Exit(0)
	}

	// Preview: count display images that would be converted to WebP
	if *previewWebP {
		total, already, needs, err := handlers.PreviewMigrateDisplayImages()
		if err != nil {
			fmt.Printf("FATAL: WebP preview failed: %v\n", err)
			os.Exit(1)
		}
		fmt.Printf("Display images: %d total, %d already WebP, %d need conversion\n", total, already, needs)
		os.Exit(0)
	}

	// One-off requeue: create second_doc review batches for legacy users
	// with an uploaded but untyped second document (#1921)
	if *requeueSecondDoc {
		count, err := handlers.RequeueSecondDocBatches(*dryRunFlag)
		if err != nil {
			fmt.Printf("FATAL: Second-doc requeue failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d users would get a second_doc review batch\n", count)
		} else {
			fmt.Printf("Second-doc requeue complete: %d review batches created\n", count)
		}
		os.Exit(0)
	}

	// One-off migration: convert display images to WebP
	if *migrateWebP {
		count, err := handlers.MigrateDisplayImagesToWebP(*dryRunFlag)
		if err != nil {
			fmt.Printf("FATAL: WebP migration failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d display images would be converted to WebP\n", count)
		} else {
			fmt.Printf("WebP migration complete: %d display images converted\n", count)
		}
		os.Exit(0)
	}

	// One-off migration: convert legacy banner images to WebP
	if *migrateBannerWebP {
		count, err := handlers.MigrateBannerImagesToWebP(*dryRunFlag)
		if err != nil {
			fmt.Printf("FATAL: Banner WebP migration failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d banners would be converted to WebP\n", count)
		} else {
			fmt.Printf("Banner WebP migration complete: %d banners converted\n", count)
		}
		os.Exit(0)
	}

	// One-off migration: JSONB 复合字段金额 元→分（#1727，fail-fast）。
	if *migrateJSONBCents {
		count, err := handlers.MigrateJSONBCentsWithMode(*dryRunFlag, false)
		if err != nil {
			fmt.Printf("FATAL: JSONB cents migration failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d JSONB records would be converted to cents\n", count)
		} else {
			fmt.Printf("JSONB cents migration complete: %d records converted\n", count)
		}
		os.Exit(0)
	}

	// 回滚：JSONB 分 → 元（P2 过渡期回退用，见 #1727 质疑）。
	if *migrateJSONBCentsReverse {
		count, err := handlers.MigrateJSONBCentsWithMode(*dryRunFlag, true)
		if err != nil {
			fmt.Printf("FATAL: JSONB cents reverse migration failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d JSONB records would be reversed to yuan\n", count)
		} else {
			fmt.Printf("JSONB cents reverse migration complete: %d records reversed\n", count)
		}
		os.Exit(0)
	}

	// One-off GC: reconcile media_assets against uploads/media/ and delete orphans.
	if *gcMedia {
		service := services.NewMediaCleanupService()
		count, err := service.GCOrphans(*dryRunFlag)
		if err != nil {
			fmt.Printf("FATAL: Media GC failed: %v\n", err)
			os.Exit(1)
		}
		if *dryRunFlag {
			fmt.Printf("DRY RUN: %d orphan media files would be deleted\n", count)
		} else {
			fmt.Printf("Media GC complete: %d orphan media files deleted\n", count)
		}
		os.Exit(0)
	}

	// #1914 P4: 历史媒体回填 OSS（幂等；--dry-run 先行）
	if *migrateMediaOSS {
		err := handlers.MigrateMediaOSS(handlers.MediaOSSBackfillOptions{
			DryRun:      *dryRunFlag,
			Concurrency: *ossConcurrency,
			ResumeFile:  *ossResume,
			Overwrite:   *ossOverwrite,
		})
		if err != nil {
			fmt.Printf("FATAL: media OSS backfill failed: %v\n", err)
			os.Exit(1)
		}
		os.Exit(0)
	}

	// One-off migration: generate blurred _blur.webp for banner images
	if *migrateBannerBlur {
		db := database.GetDB()
		handlers.MigrateBannerBlur(db)
		os.Exit(0)
	}

	// Load persisted UUID IAM client credentials (from activation on previous restarts)
	services.LoadIAMClientCredentials(db)

	// Validate banner DB records against actual files
	handlers.ValidateBannerFiles(db)

	// Init permission registry BEFORE BootstrapIAM — it accesses GlobalPermissionRegistry
	namespaceID := os.Getenv("IAM_NAMESPACE")
	if namespaceID == "" {
		namespaceID = "tuneloop"
	}
	permRegistry := services.NewPermissionRegistry()
	services.GlobalPermissionRegistry = permRegistry
	if err := permRegistry.RegisterAndSync(namespaceID); err != nil {
		fmt.Printf("Warning: Customer permission bootstrap failed: %v\n", err)
		log.Printf("[INFO] Continuing with mock permission registry")
	} else {
		log.Printf("[INFO] Customer permissions registered and cached")
		middleware.PermissionRegistry = permRegistry
	}

	if err := services.BootstrapIAM(db); err != nil {
		fmt.Printf("Warning: IAM bootstrap failed: %v\n", err)
	}

	// Sync sys_perm to IAM role templates for each business role.
	// This is independent of cus_perm template management (beaconiam #293
	// only removes customer-permissions APIs, not sys_perm or role-templates).
	{
		iamClient := services.NewIAMClient()
		nsID, nsErr := iamClient.GetNamespaceID()
		if nsErr == nil && nsID != "" {
			log.Printf("[Bootstrap] Syncing role template sys_perm and cus_perm to IAM...")
			for code, template := range services.AllRoleTemplates {
				// Ensure role template exists in IAM before syncing
				templates, _ := iamClient.ListRoleTemplates(nsID)
				exists := false
				for _, t := range templates {
					if t.Code == code {
						exists = true
						break
					}
				}
				if !exists {
					cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(template.CusPermCodes, permRegistry.GetCusPermBit)
					_, err := iamClient.CreateRoleTemplate(nsID, code, template.Name, cusPerm, cusPermExt)
					if err != nil {
						log.Printf("[Bootstrap] Warning: failed to create role template %s: %v", code, err)
						continue
					}
					log.Printf("[Bootstrap] Created role template %s", code)
				}
				if len(template.SysPermBits) > 0 {
					if err := iamClient.SyncRoleTemplateSysPerm(nsID, code, template.SysPermBits); err != nil {
						log.Printf("[Bootstrap] Warning: failed to sync sys_perm for role %s: %v", code, err)
					} else {
						log.Printf("[Bootstrap] Synced sys_perm for role %s: bits=%v", code, template.SysPermBits)
					}
				}
				if len(template.CusPermCodes) > 0 {
					cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(template.CusPermCodes, permRegistry.GetCusPermBit)
					log.Printf("[Bootstrap] Computing cus_perm for %s: codes=%v → value=%d", code, template.CusPermCodes, cusPerm)
					if err := iamClient.SyncRoleTemplateCusPerm(nsID, code, cusPerm, cusPermExt); err != nil {
						log.Printf("[Bootstrap] Warning: failed to sync cus_perm for role %s: %v", code, err)
					} else {
						log.Printf("[Bootstrap] Synced cus_perm for role %s: value=%d, codes=%v", code, cusPerm, template.CusPermCodes)
					}
				}
			}
		} else {
			log.Printf("[Bootstrap] Skipping sys_perm sync: namespace not resolvable (nsErr=%v)", nsErr)
		}
	}

	// Log current configuration
	log.Printf("[INFO] IAM External URL: %s", os.Getenv("BEACONIAM_EXTERNAL_URL"))
	log.Printf("[INFO] IAM PC Client ID: %s", os.Getenv("IAM_PC_CLIENT_ID"))
	log.Printf("[INFO] IAM WX Client ID: %s", os.Getenv("IAM_WX_CLIENT_ID"))
	log.Printf("[INFO] EXTERNAL_WEB_URL: %s", os.Getenv("EXTERNAL_WEB_URL"))
	log.Printf("[INFO] EXTERNAL_MOBILE_URL: %s", os.Getenv("EXTERNAL_MOBILE_URL"))
	log.Printf("[INFO] Working Directory: %s", func() string { dir, _ := os.Getwd(); return dir }())

	iamService := services.NewIAMService()

	wxPort := getEnv("TUNELOOP_WX_PORT", "5556")
	wwwPort := getEnv("TUNELOOP_WWW_PORT", "5557")

	// Log server ports
	log.Printf("[INFO] Mobile server listening on port: %s", wxPort)
	log.Printf("[INFO] PC server listening on port: %s", wwwPort)

	wwwURL := fmt.Sprintf("http://localhost:%s", wwwPort)
	wxURL := fmt.Sprintf("http://localhost:%s", wxPort)

	pcRouter := gin.Default()
	pcRouter.Use(cors.Default())
	setupAPIRoutes(pcRouter, iamService, permRegistry)

	// Serve uploads (user uploaded files)
	pcRouter.Static("/uploads", getAbsPath("./uploads"))

	pcRouter.NoRoute(func(c *gin.Context) {
		path := c.Request.URL.Path

		if strings.HasPrefix(path, "/api/") {
			c.JSON(404, gin.H{
				"code":    40400,
				"message": "endpoint not found: " + path,
			})
			return
		}

		// Return 404 for non-API routes (frontend served by nginx)
		c.Status(404)
	})

	mobileRouter := gin.Default()
	mobileRouter.Use(cors.Default())

	// Mobile frontend from configurable path
	mobileDistPath := getAbsPath(getWWWPath() + "/mobile")
	mobileRouter.GET("/", func(c *gin.Context) {
		c.File(filepath.Join(mobileDistPath, "index.html"))
	})
	mobileRouter.Static("/assets", filepath.Join(mobileDistPath, "assets"))
	mobileRouter.Static("/instruments", filepath.Join(mobileDistPath, "instruments"))
	setupAPIRoutes(mobileRouter, iamService, permRegistry)
	mobileRouter.Static("/uploads", getAbsPath("./uploads"))

	mobileRouter.NoRoute(func(c *gin.Context) {
		path := c.Request.URL.Path

		if strings.HasPrefix(path, "/api/") {
			c.JSON(404, gin.H{
				"code":    40400,
				"message": "endpoint not found: " + path,
			})
			return
		}

		// Check for missing static files (uploads, assets, instruments)
		if strings.HasPrefix(path, "/uploads/") || strings.HasPrefix(path, "/assets/") || strings.HasPrefix(path, "/instruments/") {
			c.Status(404)
			return
		}

		// Serve index.html for SPA routing
		c.File(filepath.Join(mobileDistPath, "index.html"))
	})

	go mobileRouter.Run(":" + wxPort)

	leaseAccumulator := tasks.NewLeaseAccumulator()
	leaseAccumulator.Start()

	auditLogCleaner := services.NewAuditLogCleaner()
	auditLogCleaner.Start()

	autoConfirmSvc := handlers.NewAutoConfirmService()
	autoConfirmSvc.Start()
	defer autoConfirmSvc.Stop()

	depositRefundScheduler := services.NewDepositRefundScheduler()
	depositRefundScheduler.Start()
	defer depositRefundScheduler.Stop()

	// #1749 L-04D: 补缴超时催缴（每小时扫描，24h 阈值）
	collectionReminderScheduler := services.NewCollectionReminderScheduler()
	collectionReminderScheduler.Start()
	defer collectionReminderScheduler.Stop()

	logisticsMonitor := handlers.NewLogisticsMonitor()
	logisticsMonitor.Start()
	defer logisticsMonitor.Stop()

	mediaCleanup := services.NewMediaCleanupService()
	mediaCleanup.Start()
	defer mediaCleanup.Stop()

	// #3827: 审核完成后身份媒体清理任务重试（5 分钟扫描 pending）。
	identityMediaPurgeScheduler := services.NewIdentityMediaPurgeScheduler()
	identityMediaPurgeScheduler.Start()
	defer identityMediaPurgeScheduler.Stop()

	returnReminderScheduler := services.NewReturnReminderScheduler()
	returnReminderScheduler.Start()
	defer returnReminderScheduler.Stop()

	// Overdue scheduler: only transitions in_lease → expired. Daily overdue
	// deduction was removed by design (#1490); overdue fees are collected at
	// return inspection instead of daily auto-charge.
	overdueDeductionScheduler := services.NewOverdueDeductionScheduler()
	overdueDeductionScheduler.Start()
	defer overdueDeductionScheduler.Stop()

	// #1945 Sub-B: 应用「乐币规则」全局参数（乐币有效期 / 到期提醒提前量）
	services.ApplyPointBatchSettingsFromDB(db)

	// #1947 Sub-D: 乐币批次每日清扫（过期失效 + 到期提醒）
	pointBatchScheduler := services.NewPointBatchScheduler()
	pointBatchScheduler.Start()
	defer pointBatchScheduler.Stop()

	go handlers.StartPaymentScheduler(db)
	go handlers.StartInitReservationCleanupScheduler(db)
	go handlers.StartReservedOrderScheduler()

	_ = wwwURL
	_ = wxURL

	pcRouter.Run(":" + wwwPort)
}
