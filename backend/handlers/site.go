package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type SiteHandler struct{}

func NewSiteHandler() *SiteHandler {
	return &SiteHandler{}
}

// GET /api/common/sites - List sites
func (h *SiteHandler) ListSites(c *gin.Context) {
	var sites []models.Site
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	query := db.Model(&models.Site{}).Where("tenant_id = ?", tenantID)

	// Apply org scope for data isolation (site_member only sees their org)
	if scopedDB, err := middleware.ApplyOrgScope(query, c.Request.Context()); err == nil {
		query = scopedDB
	}

	if status := c.Query("status"); status != "" {
		// Note: city filter would require city field in Site model
		// Skipping for now as not in current model
	}

	if status := c.Query("status"); status != "" {
		query = query.Where("status = ?", status)
	} else {
		query = query.Where("status = ?", "active")
	}

	var total int64
	query.Count(&total)

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	offset := (page - 1) * pageSize
	query.WithContext(c.Request.Context()).Offset(offset).Limit(pageSize).Find(&sites)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  sites,
			"total": total,
		},
	})
}

// GET /api/common/sites/nearby - Find nearby sites
func (h *SiteHandler) GetNearbySites(c *gin.Context) {
	latStr := c.Query("lat")
	lngStr := c.Query("lng")
	radiusStr := c.DefaultQuery("radius", "5000")

	if latStr == "" || lngStr == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少位置信息",
		})
		return
	}

	lat, _ := strconv.ParseFloat(latStr, 64)
	lng, _ := strconv.ParseFloat(lngStr, 64)
	radius, _ := strconv.Atoi(radiusStr)

	var sites []models.Site
	db := database.GetDB().WithContext(c.Request.Context())

	// Haversine formula to calculate distance
	subQuery := db.Select("*, (6371 * acos(cos(radians(?)) * cos(radians(latitude)) * cos(radians(longitude) - radians(?)) + sin(radians(?)) * sin(radians(latitude)))) AS distance", lat, lng, lat)

	err := db.Raw("SELECT * FROM (?) AS sites_with_distance WHERE distance <= ? ORDER BY distance", subQuery, float64(radius)/1000).Find(&sites).Error

	if err != nil {
		log.Printf("[GetNearbySites] query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "获取附近网点失败",
		})
		return
	}

	// Calculate distances for response
	type NearbySite struct {
		models.Site
		Distance float64 `json:"distance"`
	}

	var result []NearbySite
	for _, site := range sites {
		distance := calculateDistance(lat, lng, site.Latitude, site.Longitude)
		result = append(result, NearbySite{
			Site:     site,
			Distance: distance * 1000, // Convert to meters
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": result},
	})
}

// GET /api/common/sites/:id - Get site details
func (h *SiteHandler) GetSiteDetail(c *gin.Context) {
	siteID := c.Param("id")
	if siteID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少网点信息",
		})
		return
	}

	var site models.Site
	db := database.GetDB().WithContext(c.Request.Context())

	if err := db.First(&site, "id = ?", siteID).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "未找到网点",
			})
			return
		}
		log.Printf("[GetSiteDetail] query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "获取网点信息失败",
		})
		return
	}

	// Get stock status - this would be aggregated from instruments
	// Mock response for now
	stockStatus := map[string]interface{}{
		"piano": map[string]int{
			"available":   12,
			"renting":     8,
			"maintenance": 2,
		},
		"violin": map[string]int{
			"available":   5,
			"renting":     3,
			"maintenance": 0,
		},
	}

	// Get images
	var images []string
	db.WithContext(c.Request.Context()).Raw("SELECT url FROM site_images WHERE site_id = ? ORDER BY sort_order", siteID).Scan(&images)

	// Get manager info if manager_id exists
	var managerInfo *map[string]interface{}
	if site.ManagerID != nil {
		user, err := lookupOrSyncManager(c, db, site.ManagerID.String())
		if err != nil {
			fmt.Printf("[WARN] Failed to lookup manager %s: %v\n", site.ManagerID.String(), err)
		} else if user != nil {
			// Prioritize email, fallback to phone if email is empty
			displayContact := user.Email
			if displayContact == "" {
				displayContact = user.Phone
			}
			siteDisplay := loadDisplayNames(c.Request.Context(), db, tenantForDisplayRow(site.TenantID, middleware.GetTenantID(c.Request.Context())), displayAudience(c.Request.Context()), []models.User{*user})
			m := map[string]interface{}{
				"id":           user.ID,
				"name":         user.Name,
				"display_name": siteDisplay[user.ID],
				"email":        user.Email,
				"phone":        user.Phone,
			}
			managerInfo = &m
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"site":         site,
			"manager":      managerInfo, // 新增：负责人信息
			"stock_status": stockStatus,
			"images":       images,
		},
	})
}

// compensateSiteOrg2649 removes the IAM organization that CreateSite created when the
// local site insert fails, so an aborted create cannot leave an orphan organization
// behind (#2649 R12; same contract as #2552 D5 — best-effort, no retry).
//
// #2743：删除 IAM 组织不再在这里自己拼路径/升级凭据，统一复用
// deleteIAMOrganization（Decision Lock D2）。补偿失败只记 CRITICAL，不改变对外
// 409 语义（#2649 契约不变）。
//
// The compensation never touches pre-existing organizations: when IAM omits org_id the
// handler falls back to the merchant anchor org, which this request did not create.
func compensateSiteOrg2649(c *gin.Context, iamClient *services.IAMClient, createdOrgID, anchorOrgID string) {
	orgID := strings.TrimSpace(createdOrgID)
	if orgID == "" || orgID == strings.TrimSpace(anchorOrgID) {
		return
	}
	if err := deleteIAMOrganization(c, iamClient, orgID, true); err != nil {
		log.Printf("[CreateSite] CRITICAL: orphan org compensation failed org=%s: %v", orgID, err)
		return
	}
	log.Printf("[CreateSite] compensated orphan org=%s after local create failure", orgID)
}

// POST /api/merchant/sites - Create site
func (h *SiteHandler) CreateSite(c *gin.Context) {
	var req struct {
		Name            string  `json:"name" binding:"required"`
		Address         string  `json:"address"`
		Type            string  `json:"type"`
		Latitude        float64 `json:"latitude"`
		Longitude       float64 `json:"longitude"`
		Phone           string  `json:"phone"`
		PostalCode      string  `json:"postal_code"`
		BusinessHours   string  `json:"business_hours"`
		ParentID        *string `json:"parent_id"`
		ManagerID       *string `json:"manager_id"`
		ManagerName     string  `json:"manager_name"`
		ManagerUsername string  `json:"manager_username"`
		ManagerEmail    string  `json:"manager_email"`
		ManagerPhone    string  `json:"manager_phone"`
		TransitSiteID   string  `json:"transit_site_id"`
		MerchantID      string  `json:"merchant_id"` // #2266: 平台代建时指定目标商户
		// #3260：owner_user_id 在本端点只用于拒绝（直营店不允许指定负责人）；
		// 加盟店建店（独立组织 + OWNER 绑定）属父单 #3256，本单不实现。
		OwnerUserID string `json:"owner_user_id"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2603：绑定错误翻中文（点名字段），不得回传 Go/JSON 内部措辞
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #2477：网点名归一化（trim + 连续空白折叠，含 U+3000 全角空白/制表/换行）。
	// 重名判定权威 = IAM（Owner 2026-11-26 裁 B）：本处不做本地预检，只保证
	// IAM 组织名与本地 sites.name 写入的是同一个归一化串（D3）。
	// 归一化后为空 → 400/40002，且在调用 IAM 之前返回（D4）。
	siteName := NormalizeSiteName(req.Name)
	if siteName == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "网点名称不能为空",
		})
		return
	}

	// #3260：sites.type 枚举白名单 + 直营建店口径。所有拒绝都发生在
	// CreateOrganization 之前，保持 #2455/#2581「IAM 未放行即不写本地」。
	siteType, typeReject := services.NormalizeSiteTypeCreate(req.Type)
	if typeReject != "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": typeReject,
		})
		return
	}
	if strings.TrimSpace(req.OwnerUserID) != "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": services.MsgSiteTypeDirectWithOwner,
		})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)

	iamClient := services.NewIAMClient()
	userToken := services.ExtractUserToken(c)

	// #2266：网点归属锚 = 目标商户 org（优先解析操作者商户；平台代建须指定 merchant_id）。
	merchant, hasMerchant := resolveOperatorMerchant2247(merchantConfigDB(ctx), orgID, tenantID)
	if !hasMerchant {
		if req.MerchantID == "" || !isPlatformOrg2247(iamClient, orgID) {
			c.JSON(http.StatusForbidden, gin.H{
				"code":    40301,
				"message": "无商户归属：平台代建需指定 merchant_id",
			})
			return
		}
		if err := merchantConfigDB(ctx).Where("id = ? AND status = 'active'", req.MerchantID).First(&merchant).Error; err != nil || merchant.OrgID == "" {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "merchant_id 无效或商户未激活",
			})
			return
		}
	} else if req.MerchantID != "" && req.MerchantID != merchant.ID {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40301,
			"message": "无权为其他商户创建网点",
		})
		return
	}
	anchorOrgID := merchant.OrgID
	if anchorOrgID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "商户 org 缺失，无法创建网点"})
		return
	}
	if _, err := uuid.Parse(anchorOrgID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "商户 org 非法"})
		return
	}

	// #2455 / D2+D7（Owner 2026-11-27 裁定 B）：重名判定权威 = IAM，**不做本地预检**。
	// 创建请求始终先发 IAM CreateOrganization（#2457 顺序）；IAM 判重名 → 409/40900 中文
	// （#2581 已实现，本单只回归）。
	// #2477：名称归一化只有一个入口（本函数开头的 siteName = NormalizeSiteName）——
	// 这里不再二次 trim，否则 req.Name 会退回「仅去首尾空白」的旧口径，后续任何新增
	// 读取 req.Name 的代码都会绕过本单的空白折叠，重新造出「视觉重名」。
	var parentUUID *uuid.UUID
	if req.ParentID != nil && *req.ParentID != "" {
		uuidVal, err := uuid.Parse(*req.ParentID)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "invalid parent_id format: " + err.Error(),
			})
			return
		}
		parentUUID = &uuidVal
	}

	var managerUUID *uuid.UUID
	if req.ManagerID != nil && *req.ManagerID != "" {
		uuidVal, err := uuid.Parse(*req.ManagerID)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "invalid manager_id format: " + err.Error(),
			})
			return
		}
		managerUUID = &uuidVal
	}

	// #3233 W6：建网点时的负责人绑定是第 6 条身份授予面（`manager_id` 直接落一条
	// `site_members`）。守卫必须早于 adminInfo 解析与 CreateOrganizationWithToken：
	// IAM 组织先建后被拒会留下孤儿组织（compensateSiteOrg2649 只覆盖本地 sites 落库失败）。
	// 命中时：IAM 组织 0 次创建、sites 0 行、site_members 0 行、审计 1 行。
	if managerUUID != nil {
		if rejectCrossMerchantIdentity(c, db, anchorOrgID, managerUUID.String(),
			map[string]interface{}{"entry": "POST /api/merchant/sites"}) {
			return
		}
	}

	// Resolve admin info for cascading bind (IAM #330)
	var adminInfo *services.OrganizationAdmin
	if req.ManagerID != nil && *req.ManagerID != "" {
		var mgrUser models.User
		if err := db.Where("id = ?", *req.ManagerID).First(&mgrUser).Error; err == nil {
			adminInfo = &services.OrganizationAdmin{
				Name:     mgrUser.Name,
				Username: mgrUser.Username,
				Email:    mgrUser.Email,
				Phone:    mgrUser.Phone,
			}
		}
	} else if req.ManagerName != "" && req.ManagerEmail != "" {
		adminInfo = &services.OrganizationAdmin{
			Name:     req.ManagerName,
			Username: req.ManagerUsername,
			Email:    req.ManagerEmail,
			Phone:    req.ManagerPhone,
		}
	}

	// #3233 W6（manager_name/manager_username/manager_email 绑定路径）：未传
	// manager_id 时，IAM 会按 admin_info 复用既有账号并在随后落本地
	// users/site_members。先用同一组标识解析本地账号并跑唯一谓词；命中必须在
	// CreateOrganizationWithToken 之前 409，做到 IAM 组织 0 次、本地 0 行。
	if managerUUID == nil && adminInfo != nil {
		candidateIDs, lookupErr := localUserIDsByIdentity(ctx, db, req.ManagerUsername, req.ManagerEmail, req.ManagerPhone)
		if lookupErr != nil {
			log.Printf("[CreateSite] cross-merchant identity lookup failed: %v", lookupErr)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "无法校验账号的商户归属，请稍后重试",
			})
			return
		}
		for _, candidateID := range candidateIDs {
			if rejectCrossMerchantIdentity(c, db, anchorOrgID, candidateID,
				map[string]interface{}{"entry": "POST /api/merchant/sites"}) {
				return
			}
		}
	}

	iamReq := &services.CreateOrganizationRequest{
		Name:             siteName,
		ParentID:         anchorOrgID,
		NamespaceID:      middleware.GetNamespaceID(c.Request.Context()),
		Address:          req.Address,
		NotificationLang: middleware.GetCulture(c),
		AdminInfo:        adminInfo,
		CallbackURL:      os.Getenv("EXTERNAL_WEB_URL"),
		OperatorID:       middleware.GetUserID(c.Request.Context()),
	}

	orgResp, err := iamClient.CreateOrganizationWithToken(userToken, iamReq)
	if err != nil {
		log.Printf("[CreateSite] IAM CreateOrganization failed: %v", err)
		// #2581：重名判定以哨兵 errors.Is(err, ErrOrganizationNameConflict) 为准（#2552 口径），
		// 保留字符串匹配兜底以兼容历史 IAM message；message 必须是含 CJK 的具体原因，
		// 否则前端「CJK 优先透传」口径会把 40900 降级成通用「数据冲突，请刷新后重试」。
		if errors.Is(err, services.ErrOrganizationNameConflict) ||
			strings.Contains(err.Error(), "name conflict") || strings.Contains(err.Error(), "already exists") {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": fmt.Sprintf("该商户下已存在同名网点「%s」，请换一个名称", siteName),
			})
			return
		}
		// #2602：IAM 权限不足（403/401）→ 403/40300 + 中文可行动提示。
		// 严禁把 IAM 英文原文塞进 5xx：前端按 #2497 会把 5xx 的英文降级成
		// 「服务器开小差了」，用户无法得知这是权限问题。
		if errors.Is(err, services.ErrIAMForbidden) {
			c.JSON(http.StatusForbidden, gin.H{
				"code":    40300,
				"message": "权限不足：当前账号无权在该商户下创建网点",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "创建网点组织失败，请稍后再试",
		})
		return
	}

	siteOrgID := orgResp.OrgID
	if siteOrgID == "" {
		siteOrgID = anchorOrgID
	}

	// Admin ID from IAM cascading bind response
	adminID := strings.TrimSpace(orgResp.AdminID)
	// #2479：未指定负责人时 IAM 返回 nil UUID（非空串，旧守卫只判空串），
	// 空白/非法值同样不得作为 AssignRoleTemplate 的目标（不把非法值传给 IAM）。
	// 判空口径与 merchant.go 的 nil UUID 判定保持一致。
	hasAdmin := adminID != "" && adminID != uuid.Nil.String()
	if hasAdmin {
		if _, parseErr := uuid.Parse(adminID); parseErr != nil {
			hasAdmin = false
		}
	}

	// #3233 W6（IAM 解析的 admin_id 兜底）：manager_name 路径的本地标识查找可能
	// 未命中（本地缓存缺失/漂移），IAM 仍可能返回他商户既有账号作为 admin_id，
	// 随后 handler 会无条件写本地 users/site_members。在落任何本地行之前再跑一次
	// 唯一谓词；命中则补偿删除刚创建的组织，并返回 409/40904（不得只拦 manager_id）。
	if hasAdmin && (managerUUID == nil || adminID != managerUUID.String()) {
		status, body, blocked := crossMerchantRejection(c, db, anchorOrgID, adminID,
			map[string]interface{}{"entry": "POST /api/merchant/sites"})
		if blocked {
			compensateSiteOrg2649(c, iamClient, orgResp.OrgID, anchorOrgID)
			c.JSON(status, body)
			return
		}
	}

	// #2842 B1：角色分配结果累加器（形状与 merchant.go / 三成员端点同构）。
	// roleErrors 只保留真实失败；pending 账号的顺延记 deferredRoles。
	var roleErrors []gin.H
	var deferredRoles []gin.H
	// #2842 B1/D1：IAM 真值判定（唯一入口 pendingActivationGuard，#2815）。
	// 该入口没有 bind 调用，拿不到 #2819 的 queued 信号，只能看 IAM 用户状态。
	adminPending := false

	if !hasAdmin {
		log.Printf("[CreateSite] skip role template assignment: no admin (site=%s org=%s)", siteName, siteOrgID)
	} else {
		adminPending = pendingActivationGuard(iamClient, adminID)
		if adminPending {
			// #2842 B1/D2：pending 账号在 IAM 侧没有 active 组织关系，分配模板必 404；
			// 顺延（不调用 assign、不进入重试循环），不写入 role_errors。
			// deferred_roles.user_id 语义：本地 users.id 优先（D5）。
			deferredUserID := ""
			if managerUUID != nil {
				deferredUserID = managerUUID.String()
			}
			if deferredUserID == "" {
				deferredUserID = adminID
			}
			log.Printf("[CreateSite] WARN role assignment deferred: pending activation user=%s org=%s code=site_admin", adminID, siteOrgID)
			deferredRoles = append(deferredRoles, deferredRoleEntry(deferredUserID, "site_admin"))
		} else {
			nsID := middleware.GetNamespaceID(c.Request.Context())
			if templates, err := iamClient.ListRoleTemplates(nsID); err == nil {
				for _, t := range templates {
					if t.Code == "site_admin" {
						// Retry loop: IAM may not yet propagate the user
						var assignErr error
						for attempt := 0; attempt < 3; attempt++ {
							if attempt > 0 {
								time.Sleep(500 * time.Millisecond)
							}
							if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, adminID, siteOrgID, t.Code); err != nil {
								assignErr = err
								log.Printf("[CreateSite] AssignRoleTemplate attempt %d failed for admin %s: %v", attempt+1, adminID, err)
								continue
							}
							assignErr = nil
							break
						}
						if assignErr != nil {
							log.Printf("[CreateSite] AssignRoleTemplate failed after retries for admin %s: %v", adminID, assignErr)
							// #2842 B1/D3：真实失败必须可见（不再只打日志）。
							roleErrors = append(roleErrors, gin.H{
								"user_id":       adminID,
								"template_code": "site_admin",
								"error":         assignErr.Error(),
							})
						}
						break
					}
				}
			} else {
				log.Printf("[CreateSite] ListRoleTemplates failed: %v", err)
				roleErrors = append(roleErrors, gin.H{
					"error": "failed to list role templates: " + err.Error(),
				})
			}
		}
	}

	// #2842 B2/D4：本地 users.status 取 IAM 真值 —— 邀请（pending）账号不得谎报 active。
	localStatus := "active"
	if hasAdmin && adminPending {
		localStatus = "pending"
	}

	// Create local user record for FK constraint
	if managerUUID != nil {
		var mgrUser models.User
		if err := db.Where("id = ?", managerUUID.String()).First(&mgrUser).Error; err != nil {
			// #2479：manager_id 由调用方给出、但 IAM 未返回有效负责人（nil UUID /
			// 空白 / 非法值）时，users.iam_sub 不得落 nil UUID（D5 同一判定）。
			iamSub := ""
			if hasAdmin {
				iamSub = adminID
			}
			localUser := models.User{
				ID:       managerUUID.String(),
				IAMSub:   iamSub,
				TenantID: anchorOrgID,
				OrgID:    siteOrgID,
				Name:     req.ManagerName,
				Role:     "site_admin",
				Status:   localStatus,
			}
			if err := db.Create(&localUser).Error; err != nil {
				log.Printf("[CreateSite] Failed to create local user record for manager %s: %v", managerUUID.String(), err)
			}
		}
	} else if hasAdmin && req.ManagerName != "" {
		uuidVal, parseErr := uuid.Parse(adminID)
		if parseErr == nil {
			managerUUID = &uuidVal
			localUser := models.User{
				ID:       adminID,
				IAMSub:   adminID,
				TenantID: anchorOrgID,
				OrgID:    siteOrgID,
				Name:     req.ManagerName,
				Email:    req.ManagerEmail,
				Phone:    req.ManagerPhone,
				Role:     "site_member",
				Status:   localStatus,
			}
			if err := db.Create(&localUser).Error; err != nil {
				log.Printf("[CreateSite] Failed to create local user for manager %s: %v", adminID, err)
			}
		}
	}

	// Controlled merchant: require transit_site_id（merchant 已在 #2266 锚解析时载入）
	{
		if merchant.MerchantType == "controlled" && req.TransitSiteID == "" {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "transit_site_id is required for controlled merchant",
			})
			return
		}
		if req.TransitSiteID != "" {
			var transitSite models.Site
			if err := db.Where("id = ? AND type = 'transit'", req.TransitSiteID).First(&transitSite).Error; err != nil {
				c.JSON(http.StatusBadRequest, gin.H{
					"code":    40002,
					"message": "transit site not found or not a transit type",
				})
				return
			}
		}
	}

	site := models.Site{
		Name:          siteName,
		TenantID:      anchorOrgID,
		OrgID:         siteOrgID,
		Address:       req.Address,
		Type:          siteType,
		Latitude:      req.Latitude,
		Longitude:     req.Longitude,
		Phone:         req.Phone,
		PostalCode:    req.PostalCode,
		BusinessHours: req.BusinessHours,
		ParentID:      parentUUID,
		ManagerID:     managerUUID,
		Status:        "active",
	}

	if err := db.Create(&site).Error; err != nil {
		// #2649 R12：本地落库失败时 IAM 组织已成孤儿，必须 best-effort 补偿删除
		// （口径同 #2552 D5）。补偿失败只记 CRITICAL，不改变对外语义。
		compensateSiteOrg2649(c, iamClient, orgResp.OrgID, anchorOrgID)
		// #2455：IAM 判重名与本地写入之间仍可能被并发插入同名（两个请求几乎同时通过
		// IAM 组织名唯一性检查，或导入脚本绕行），由 uq_sites_tenant_name 兜底；
		// 唯一冲突必须映射为 409/40900（可读业务冲突），不得冒 500。
		if isUniqueViolation(err) {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": "同商户已存在同名网点",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create site: " + err.Error(),
		})
		return
	}

	if managerUUID != nil {
		siteMember := models.SiteMember{
			SiteID:   site.ID,
			UserID:   managerUUID.String(),
			TenantID: anchorOrgID,
			Role:     "manager",
			Roles:    []string{"manager"}, // #2034 多重角色（集）
		}
		if err := db.Create(&siteMember).Error; err != nil {
			log.Printf("[CreateSite] Failed to add manager as site member: %v", err)
		}
	}

	if req.TransitSiteID != "" {
		transitRoute := models.TransitRoute{
			ID:               uuid.New().String(),
			ControlledSiteID: site.ID,
			TransitSiteID:    req.TransitSiteID,
			IsDefault:        true,
			CreatedAt:        time.Now(),
		}
		if err := db.Create(&transitRoute).Error; err != nil {
			log.Printf("[CreateSite] Failed to create transit route: %v", err)
		}
	}

	// #2842 B3：可选信号 —— pending 负责人角色顺延 / 真实角色分配失败。
	// 网点与组织已建，两者都不改变创建成功语义（仍 201/20000）；
	// 形状与 merchant.go 同构：仅在非空时透出。
	responseData := gin.H{
		"id":           site.ID,
		"site":         site,
		"iam_org_id":   siteOrgID,
		"iam_admin_id": orgResp.AdminID,
	}
	if len(deferredRoles) > 0 {
		responseData["deferred_roles"] = deferredRoles
	}
	if len(roleErrors) > 0 {
		responseData["role_errors"] = roleErrors
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20000,
		"data": responseData,
	})
}

// PUT /api/merchant/sites/:id - Update site
func (h *SiteHandler) UpdateSite(c *gin.Context) {
	siteID := c.Param("id")
	if siteID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "site id is required",
		})
		return
	}

	var req struct {
		Name          string  `json:"name"`
		Address       string  `json:"address"`
		Type          string  `json:"type"`
		Latitude      float64 `json:"latitude"`
		Longitude     float64 `json:"longitude"`
		Phone         string  `json:"phone"`
		PostalCode    string  `json:"postal_code"`
		BusinessHours string  `json:"business_hours"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2603：绑定错误翻中文（点名字段），不得回传 Go/JSON 内部措辞
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	// #2261 B3-C：显式租户过滤（关闭自动范围后仍不可跨租户更新）
	tenantID := middleware.GetTenantID(c.Request.Context())

	// #2457: IAM organizations.name 是组织名权威源，sites.name 只是本地镜像。
	// 改名必须先写 IAM，成功后才写本地缓存；IAM 失败不得落本地（否则二次漂移）。
	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "site not found",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to load site: " + err.Error(),
		})
		return
	}

	// #3260：type 白名单 + 保留原值 + 禁止把 franchise/transit 降级为 direct。
	// 拒绝发生在改名守卫与 IAM 调用之前，库中原值不变。
	typeValue, writeType, typeReject := services.NormalizeSiteTypeUpdate(req.Type, site.Type)
	if typeReject != "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": typeReject,
		})
		return
	}

	// #2457 v4（Findings A）：名称规范化单一真值。
	// 请求值与当前值有差异（含仅前后空格）→ 先过全部守卫（防止「加空格绕过锚点/绑定/重名」）；
	// 再以归一化后的 newName 作为 IAM body 与本地写库的唯一值；归一化后与现值相同则
	// 视为未改名（不写 name 列、不调 IAM），避免制造 sites.name ≠ organizations.name 漂移。
	// #2477：归一化逻辑收敛到 NormalizeSiteName（把 #2457 的 TrimSpace 升级为
	// trim + 连续空白折叠），rawChanged/nameChanged 的判定语义不翻转（D6）。
	newName := NormalizeSiteName(req.Name)
	rawChanged := req.Name != site.Name
	nameChanged := newName != site.Name
	if rawChanged {
		// 名称变更前置校验（全部在 IAM 调用之前，Decision Lock D2/D5）。
		if newName == "" {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "site name must not be empty",
			})
			return
		}
		if strings.TrimSpace(site.OrgID) == "" {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "该网点未绑定 IAM 组织，无法改名（禁止本地单边改名）",
			})
			return
		}
		if strings.TrimSpace(site.OrgID) == strings.TrimSpace(site.TenantID) {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "该网点是商户/命名空间锚点网点，禁止改名",
			})
			return
		}

		var duplicate int64
		if countErr := db.Model(&models.Site{}).
			Where("tenant_id = ? AND id <> ? AND deleted_at IS NULL AND lower(name) = lower(?)", tenantID, siteID, newName).
			Count(&duplicate).Error; countErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "failed to check duplicate site name: " + countErr.Error(),
			})
			return
		}
		if duplicate > 0 {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": "网点名已存在",
			})
			return
		}
	}

	// 仅当归一化后的名称真正变化时才写 IAM（空格补丁视为未改名，#2457 D1 幂等）。
	if nameChanged {
		iamClient := services.NewIAMClient()
		userToken := bearerTokenOf(c)
		var iamErr error
		if userToken == "" {
			// 无调用者令牌（内部调用/测试）：直接使用服务凭据。
			_, iamErr = iamClient.UpdateOrganizationName(site.OrgID, newName)
		} else {
			_, iamErr = iamClient.UpdateOrganizationNameWithToken(userToken, site.OrgID, newName)
			if iamErr != nil && errors.Is(iamErr, services.ErrIAMForbidden) &&
				middleware.GetSysPerm(c.Request.Context())&(1<<middleware.SysPermOrganizationUpdate) != 0 {
				// D3: 用户令牌被 IAM 拒绝但本地已通过 organization_update 位图 →
				// 用服务凭据重试一次（不静默只改本地），并留审计日志。
				log.Printf("[UpdateSite] IAM rename escalated to service credentials user=%s org=%s",
					middleware.GetUserID(c.Request.Context()), site.OrgID)
				_, iamErr = iamClient.UpdateOrganizationName(site.OrgID, newName)
			}
		}
		if iamErr != nil {
			log.Printf("[UpdateSite] IAM organization rename failed org_id=%s: %v", site.OrgID, iamErr)
			// #2707：端点缺失（上游未部署该路由）先于 ErrIAMOrgNotFound 分流，
			// 避免把「IAM 版本旧」说成「组织不存在」。
			if status, code, message, ok := iamEndpointMissingFailure(iamErr); ok {
				c.JSON(status, gin.H{"code": code, "message": message})
				return
			}
			switch {
			case errors.Is(iamErr, services.ErrIAMForbidden):
				c.JSON(http.StatusForbidden, gin.H{
					"code":    40301,
					"message": "IAM 拒绝修改组织名（权限不足）",
				})
			case errors.Is(iamErr, services.ErrIAMOrgNotFound):
				c.JSON(http.StatusNotFound, gin.H{
					"code":    40400,
					"message": "IAM 组织不存在（org_id 失效）",
				})
			case errors.Is(iamErr, services.ErrIAMOrgNameConflict):
				c.JSON(http.StatusConflict, gin.H{
					"code":    40900,
					"message": "网点名已存在（IAM 组织名冲突）",
				})
			default:
				c.JSON(http.StatusBadGateway, gin.H{
					"code":    50000,
					"message": "IAM 更新组织名失败，请稍后重试",
				})
			}
			// IAM 失败 → 不写本地（D3）。
			return
		}
		log.Printf("[UpdateSite] IAM organization renamed org_id=%s name=%q", site.OrgID, newName)
	}

	updates := map[string]interface{}{
		"address":        req.Address,
		"latitude":       req.Latitude,
		"longitude":      req.Longitude,
		"phone":          req.Phone,
		"postal_code":    req.PostalCode,
		"business_hours": req.BusinessHours,
		"updated_at":     gorm.Expr("NOW()"),
	}
	// #3260：type 列只在显式给出且值确实变化时写入；缺省/空串保留库中原值
	// （旧实现无条件 `"type": req.Type` 会把不传字段的编辑写成空串）。
	if writeType && typeValue != site.Type {
		updates["type"] = typeValue
	}
	// 名称列只在「归一化后真正改名」时写入，且写入值恒为 newName（与 IAM body 同一真值）。
	if nameChanged {
		updates["name"] = newName
	}
	result := db.Model(&models.Site{}).Where("id = ? AND tenant_id = ?", siteID, tenantID).Updates(updates)

	if result.Error != nil {
		if nameChanged {
			// IAM 已改名、本地失败：显式告知可重试（重试走同名分支补本地，D4）。
			// #2497：改名已生效但本地写入失败，detail 只进日志。
			log.Printf("[UpdateSite] local sync after IAM rename failed site=%s: %v", siteID, result.Error)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "IAM 已改名，本地同步失败，请重试",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to update site: " + result.Error.Error(),
		})
		return
	}

	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "site not found",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"updated": true},
	})
}

// DELETE /api/merchant/sites/:id - Soft delete
//
// #2743：删除是「IAM 权威先行」的两段式（Decision Lock D5），与 #2457 改名同口径：
//
//		锚点守卫 → 依赖守卫 → IAM 停用组织 → 本地 status=closed
//
//	  - IAM `organizations` 是网点组织的权威源；DELETE 在上游是软停用
//	    （`is_active=false`），所以「已删除」的判据是组织不可用，而不是 GET 404（D1）；
//	  - IAM 失败**不写本地**：旧实现先写 `status=closed` 再调 IAM，失败后本地已
//	    不可回退，且只打日志继续返回 200（静默吞错红线）；
//	  - IAM 返回业务 404（组织已不存在）视为幂等成功，继续写本地；
//	  - 端点缺失（上游版本未部署该路由）→ 500/50015，不可重试；
//	  - `org_id == tenant_id` 的锚点网点禁止删除（D4）：修好路径后若无守卫，
//	    删锚点网点会直接停用商户/命名空间根组织。
func (h *SiteHandler) DeleteSite(c *gin.Context) {
	siteID := c.Param("id")
	if siteID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "site id is required",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// 先按 id + tenant_id 载入网点：不存在 → 404/40400（与改造前一致）。
	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "site not found",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to load site: " + err.Error(),
		})
		return
	}

	// Check if site has children
	var childCount int64
	db.Model(&models.Site{}).Where("parent_id = ?", siteID).Count(&childCount)
	if childCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "该网点下存在子网点，无法删除",
		})
		return
	}

	// Enhanced check: Check for available instruments
	var availableCount int64
	db.Model(&models.Instrument{}).
		Where("site_id = ? AND stock_status = ?", siteID, "available").
		Count(&availableCount)
	if availableCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": fmt.Sprintf("该网点下存在 %d 件在库乐器，请先转移资产", availableCount),
		})
		return
	}

	// Enhanced check: Check for rented instruments
	var rentedCount int64
	db.Model(&models.Instrument{}).
		Where("site_id = ? AND stock_status = ?", siteID, "rented").
		Count(&rentedCount)
	if rentedCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": fmt.Sprintf("该网点下存在 %d 件在租乐器，请先处理在租订单", rentedCount),
		})
		return
	}

	// Enhanced check: Check for site members
	var memberCount int64
	db.Model(&models.SiteMember{}).
		Where("site_id = ?", siteID).
		Count(&memberCount)
	if memberCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": fmt.Sprintf("该网点下存在 %d 名成员，请先移除所有成员", memberCount),
		})
		return
	}

	// D4：锚点网点（org_id == tenant_id）是商户/命名空间根组织，删除会停用整个
	// 商户的组织根基。与 UpdateSite 改名守卫同口径，且在 IAM 调用之前拒绝。
	if strings.TrimSpace(site.OrgID) == strings.TrimSpace(site.TenantID) && strings.TrimSpace(site.OrgID) != "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "该网点是商户/命名空间锚点网点，禁止删除",
		})
		return
	}

	// IAM 先行：组织停用成功（或已不存在）之后才允许写本地。
	if strings.TrimSpace(site.OrgID) == "" {
		// 历史数据可能没有绑定 IAM 组织：保持兼容，不阻塞删除，但要留痕。
		log.Printf("[DeleteSite] WARN: site has no IAM organization, skipping IAM delete site=%s", site.ID)
	} else {
		iamClient := services.NewIAMClient()
		// D2/D4：本地已通过 organization_delete 位图时，允许在 IAM 以 403 拒绝
		// 用户令牌后升级到服务凭据（商户管理员在 IAM 是 ADMIN < OWNER）。
		allowServiceFallback := middleware.GetSysPerm(c.Request.Context())&(1<<middleware.SysPermOrganizationDelete) != 0
		if iamErr := deleteIAMOrganization(c, iamClient, site.OrgID, allowServiceFallback); iamErr != nil {
			log.Printf("[DeleteSite] IAM organization delete failed site=%s org=%s: %v", site.ID, site.OrgID, iamErr)
			if errors.Is(iamErr, services.ErrIAMOrgNotFound) {
				// 幂等：组织已不存在（先前删除/上游清理），继续本地收口。
				log.Printf("[DeleteSite] IAM organization already gone site=%s org=%s", site.ID, site.OrgID)
			} else if status, code, message, ok := iamEndpointMissingFailure(iamErr); ok {
				c.JSON(status, gin.H{"code": code, "message": message})
				return
			} else {
				respondIAMFailure(c, iamErr, iamFailureTexts{
					Transient:          "网点未删除：身份服务暂不可用，请稍后重试",
					UserActionAsConfig: true,
				})
				return
			}
		} else {
			log.Printf("[DeleteSite] IAM organization deactivated site=%s org=%s", site.ID, site.OrgID)
		}
	}

	// IAM 成功后写本地；失败则如实报错（重试幂等：IAM 侧已是停用状态）。
	result := db.Model(&models.Site{}).Where("id = ? AND tenant_id = ?", siteID, tenantID).Update("status", "closed")

	if result.Error != nil {
		log.Printf("[DeleteSite] local status update failed site=%s org=%s: %v", site.ID, site.OrgID, result.Error)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "IAM 已停用该网点组织，本地同步失败，请重试",
		})
		return
	}

	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "site not found",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"deleted": true},
	})
}

// lookupOrSyncManager looks up a manager by ID, falling back to IAM if not found locally
func lookupOrSyncManager(ctx *gin.Context, db *gorm.DB, managerID string) (*models.User, error) {
	var user models.User

	// First, try to find user in local database (bypass tenant scope)
	if err := database.GetDB().First(&user, "id = ?", managerID).Error; err == nil {
		// User found locally
		return &user, nil
	}

	// User not found locally, query IAM

	// Get IAM base URL
	iamBaseURL := getEnv("BEACONIAM_INTERNAL_URL", "http://localhost:5551")

	// Create IAM lookup request
	url := fmt.Sprintf("%s/api/v1/users/%s", iamBaseURL, managerID)
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return nil, fmt.Errorf("failed to create IAM request: %w", err)
	}

	// Add authentication header if available
	if token, err := ctx.Cookie("token"); err == nil {
		req.Header.Set("Authorization", "Bearer "+token)
	}

	client := &http.Client{}
	resp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("failed to call IAM: %w", err)
	}
	defer resp.Body.Close()

	// Read response body
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, fmt.Errorf("failed to read IAM response: %w", err)
	}

	// Check status code
	if resp.StatusCode == http.StatusNotFound {
		// User not found in IAM either
		return nil, nil
	}

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("IAM returned status %d", resp.StatusCode)
	}

	// Parse IAM response
	var iamResp struct {
		Code int `json:"code"`
		Data struct {
			ID    string `json:"id"`
			Name  string `json:"name"`
			Email string `json:"email,omitempty"`
			Phone string `json:"phone,omitempty"`
		} `json:"data"`
	}

	if err := json.Unmarshal(body, &iamResp); err != nil {
		return nil, fmt.Errorf("failed to parse IAM response: %w", err)
	}

	if iamResp.Code != 20000 {
		return nil, fmt.Errorf("IAM returned code %d", iamResp.Code)
	}

	// Create shadow user in local database
	tenantID := middleware.GetTenantID(ctx.Request.Context())
	orgID := middleware.GetOrgID(ctx.Request.Context())

	user = models.User{
		ID:       iamResp.Data.ID,
		IAMSub:   iamResp.Data.ID, // Use ID as IAM sub for shadow users
		TenantID: tenantID,
		OrgID:    orgID,
		Name:     iamResp.Data.Name,
		Email:    iamResp.Data.Email,
		Phone:    iamResp.Data.Phone,
		IsShadow: true,
	}

	if err := db.Create(&user).Error; err != nil {
		return nil, fmt.Errorf("failed to create shadow user: %w", err)
	}

	_ = managerID
	return &user, nil
}

// Helper to get environment variable with default
func getEnv(key, defaultValue string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return defaultValue
}

// GET /api/sites/tree - Get site tree structure
func (h *SiteHandler) GetSiteTree(c *gin.Context) {
	rootID := c.Query("root")
	tenantID := middleware.GetTenantID(c.Request.Context())

	db := database.GetDB().WithContext(c.Request.Context())

	var sites []models.Site
	query := db.Where("tenant_id = ? AND status = 'active'", tenantID)

	if rootID != "" {
		// Return direct children of the given root (not root itself)
		query = query.Where("parent_id = ?", rootID)
	} else {
		// Return top-level sites only
		query = query.Where("parent_id IS NULL")
	}

	if err := query.Find(&sites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to query sites: " + err.Error(),
		})
		return
	}

	type SiteTreeNode struct {
		ID          string                  `json:"id"`
		Name        string                  `json:"name"`
		Address     string                  `json:"address"`
		Phone       string                  `json:"phone"`
		Type        string                  `json:"type"`
		ParentID    *string                 `json:"parent_id"`
		Manager     *map[string]interface{} `json:"manager"`
		IsLeaf      bool                    `json:"isLeaf"`
		HasChildren bool                    `json:"hasChildren"`
		Children    []SiteTreeNode          `json:"children"`
	}

	// #3302：先批量解析负责人展示名（每租户一次 LoadTenantNicknames，禁止逐站点 N+1）。
	managerBySite := map[string]models.User{}
	managerTenantBySite := map[string]string{}
	managerUsersByTenant := map[string][]models.User{}
	seenManagerKey := map[string]bool{}
	for _, site := range sites {
		if site.ManagerID == nil {
			continue
		}
		user, err := lookupOrSyncManager(c, db, site.ManagerID.String())
		if err != nil || user == nil {
			continue
		}
		tid := tenantForDisplayRow(site.TenantID, tenantID)
		managerBySite[site.ID] = *user
		managerTenantBySite[site.ID] = tid
		key := tid + "|" + user.ID
		if !seenManagerKey[key] {
			seenManagerKey[key] = true
			managerUsersByTenant[tid] = append(managerUsersByTenant[tid], *user)
		}
	}
	managerDisplayByKey := map[string]string{}
	for tid, group := range managerUsersByTenant {
		for id, name := range loadDisplayNames(c.Request.Context(), db, tid, displayAudience(c.Request.Context()), group) {
			managerDisplayByKey[tid+"|"+id] = name
		}
	}

	var result []SiteTreeNode
	for _, site := range sites {
		var manager *map[string]interface{}
		if user, ok := managerBySite[site.ID]; ok {
			tid := managerTenantBySite[site.ID]
			displayName := managerDisplayByKey[tid+"|"+user.ID]
			if displayName == "" {
				displayName = user.Name
			}
			m := map[string]interface{}{"id": user.ID, "name": user.Name, "display_name": displayName}
			manager = &m
		}

		var parentID *string
		if site.ParentID != nil {
			pid := site.ParentID.String()
			parentID = &pid
		}

		hasChildren := false
		var childCount int64
		db.Model(&models.Site{}).Where("parent_id = ? AND tenant_id = ? AND status = 'active'", site.ID, tenantID).Count(&childCount)
		if childCount > 0 {
			hasChildren = true
		}

		result = append(result, SiteTreeNode{
			ID:          site.ID,
			Name:        site.Name,
			Address:     site.Address,
			Phone:       site.Phone,
			Type:        site.Type,
			ParentID:    parentID,
			Manager:     manager,
			IsLeaf:      !hasChildren,
			HasChildren: hasChildren,
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": result},
	})
}

// Helper function to calculate distance between two points
func calculateDistance(lat1, lng1, lat2, lng2 float64) float64 {
	const R = 6371 // Earth radius in km

	lat1Rad := lat1 * math.Pi / 180
	lat2Rad := lat2 * math.Pi / 180
	deltaLat := (lat2 - lat1) * math.Pi / 180
	deltaLng := (lng2 - lng1) * math.Pi / 180

	a := math.Sin(deltaLat/2)*math.Sin(deltaLat/2) +
		math.Cos(lat1Rad)*math.Cos(lat2Rad)*
			math.Sin(deltaLng/2)*math.Sin(deltaLng/2)
	c := 2 * math.Atan2(math.Sqrt(a), math.Sqrt(1-a))

	return R * c
}
