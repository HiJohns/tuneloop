package handlers

// #3623：网点成员转出申请 → 商户管理员审批。
//
// 网点管理员不再直接移除成员，只能对本网点的 active 成员提交「转出申请」。
// 商户管理员在审批时点重新判定目标当前身份：
//   - 仅申请网点一个身份 → single → 商户级开除（解绑商户 org + 全部网点 org + 回收技师能力，保留 users 为顾客）；
//   - 存在其它网点/商户直属/维修师身份 → multi → 仅解除申请网点。
//
// 身份判定、审批分流与审计都收敛在本文件；商户直接移除复用 dismissMerchantMember。

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

const (
	transferStatusPending  = "pending"
	transferStatusApproved = "approved"
	transferStatusRejected = "rejected"

	transferScopeSiteOnly        = "site_only"
	transferScopeMerchantDismiss = "merchant_dismiss"

	transferIdentitySingle = "single"
	transferIdentityMulti  = "multi"

	transferAuditRequested = "SITE_MEMBER_TRANSFER_REQUESTED"
	transferAuditApproved  = "SITE_MEMBER_TRANSFER_APPROVED"
	transferAuditRejected  = "SITE_MEMBER_TRANSFER_REJECTED"
	transferAuditOffboard  = "OFFBOARD_MEMBER"

	transferResourceRequest = "site_member_transfer_request"
	transferResourceMember  = "site_member"

	transferSourceSiteTransfer   = "site_transfer_request"
	transferSourceMerchantRemove = "merchant_member_remove"
	transferRefTypeRequest       = "site_member_transfer_request"
)

var (
	errDismissRevokeFailed   = errors.New("dismiss merchant member: revoke technician capability failed")
	errDismissUnbindFailed   = errors.New("dismiss merchant member: iam unbind failed")
	errDismissAlreadyDecided = errors.New("transfer request already decided")
)

type siteMemberTransferError struct {
	Status  int
	Code    int
	Message string
	Err     error
}

func (e *siteMemberTransferError) Error() string {
	if e.Err != nil {
		return e.Message + ": " + e.Err.Error()
	}
	return e.Message
}

func transferOutputError(status, code int, message string, err error) *siteMemberTransferError {
	return &siteMemberTransferError{Status: status, Code: code, Message: message, Err: err}
}

// unbindUserFromOrgForTransfer 调用 IAM 解绑；404（关系/用户/组织已不存在）按幂等成功处理，
// 其它错误显式返回（禁止静默吞错，#3623 D3）。
func unbindUserFromOrgForTransfer(token, iamSub, orgID, operatorID string) error {
	orgID = strings.TrimSpace(orgID)
	if orgID == "" {
		return nil
	}
	err := services.NewIAMClient().UnbindUserFromOrganizationWithToken(token, iamSub, orgID, operatorID)
	if err != nil {
		if errors.Is(err, services.ErrIAMUnbindNotFound) {
			log.Printf("[SiteMemberTransfer] WARN unbind not found treated as idempotent user=%s org=%s", iamSub, orgID)
			return nil
		}
		return err
	}
	return nil
}

func transferSiteIdentityLabel(roles []string, role string) string {
	effective := roles
	if len(effective) == 0 && role != "" {
		effective = []string{role}
	}
	for _, r := range effective {
		if normalizeRole(r) == "site_admin" {
			return "网点管理员"
		}
	}
	return "网点员工"
}

func transferMerchantIdentityLabel(role string) string {
	switch strings.ToLower(strings.TrimSpace(role)) {
	case services.RoleMerchantAdmin:
		return "商户管理员"
	case services.RoleRepairTechnician:
		return "维修师傅"
	case services.RoleMerchantStaff:
		return "商户直属员工"
	default:
		return "商户成员"
	}
}

// loadMerchantMemberIdentities 是身份判定的唯一实现（审批与详情同源）。
func loadMerchantMemberIdentities(db *gorm.DB, merchantOrgID, merchantID, siteID, userID string) ([]models.MemberIdentity, error) {
	identities := make([]models.MemberIdentity, 0, 4)
	if strings.TrimSpace(merchantOrgID) == "" || strings.TrimSpace(userID) == "" {
		return identities, nil
	}

	var siteMembers []models.SiteMember
	if err := db.Where("user_id = ? AND tenant_id = ? AND (status = ? OR status = '' OR status IS NULL)",
		userID, merchantOrgID, "active").
		Order("created_at ASC").Find(&siteMembers).Error; err != nil {
		return nil, fmt.Errorf("load site_members identities: %w", err)
	}
	siteCache := map[string]models.Site{}
	for _, sm := range siteMembers {
		site, ok := siteCache[sm.SiteID]
		if !ok {
			if err := db.Select("id, name, org_id, tenant_id").Where("id = ?", sm.SiteID).First(&site).Error; err != nil {
				return nil, fmt.Errorf("load site %s: %w", sm.SiteID, err)
			}
			siteCache[sm.SiteID] = site
		}
		roles := sm.EffectiveRoles()
		primary := normalizeRole(sm.Role)
		if primary == "" && len(roles) > 0 {
			primary = normalizeRole(roles[0])
		}
		identities = append(identities, models.MemberIdentity{
			Kind:      "site_member",
			SiteID:    sm.SiteID,
			SiteName:  site.Name,
			SiteOrgID: site.OrgID,
			OrgID:     site.OrgID,
			Role:      primary,
			Roles:     roles,
			Label:     transferSiteIdentityLabel(roles, sm.Role),
		})
	}

	if strings.TrimSpace(merchantID) != "" {
		var merchantMembers []models.MerchantMember
		if err := db.Where("user_id = ? AND tenant_id = ? AND merchant_id = ? AND (status = ? OR status = '' OR status IS NULL)",
			userID, merchantOrgID, merchantID, "active").
			Order("created_at ASC").Find(&merchantMembers).Error; err != nil {
			return nil, fmt.Errorf("load merchant_members identities: %w", err)
		}
		for _, mm := range merchantMembers {
			if !services.IsDirectMerchantRole(mm.Role) {
				continue
			}
			identities = append(identities, models.MemberIdentity{
				Kind:  "merchant_member",
				OrgID: merchantOrgID,
				Role:  mm.Role,
				Roles: []string{mm.Role},
				Label: transferMerchantIdentityLabel(mm.Role),
			})
		}
	}

	var techProfiles []models.TechnicianProfile
	if err := db.Where("user_id = ? AND tenant_id = ? AND status = ?", userID, merchantOrgID, "active").
		Order("created_at ASC").Find(&techProfiles).Error; err != nil {
		return nil, fmt.Errorf("load technician_profiles identities: %w", err)
	}
	for range techProfiles {
		identities = append(identities, models.MemberIdentity{
			Kind:  "technician",
			OrgID: merchantOrgID,
			Role:  services.RoleRepairTechnician,
			Roles: []string{services.RoleRepairTechnician},
			Label: "维修师傅",
		})
	}
	return identities, nil
}

func findTransferSiteIdentity(identities []models.MemberIdentity, siteID string) *models.MemberIdentity {
	for i := range identities {
		if identities[i].Kind == "site_member" && identities[i].SiteID == siteID {
			return &identities[i]
		}
	}
	return nil
}

func transferPrediction(siteName string, identities []models.MemberIdentity, siteID string) (stale bool, action string, outcome string) {
	target := findTransferSiteIdentity(identities, siteID)
	if target == nil {
		return true, "stale", "该成员已不在本网点，无法执行转出"
	}
	if len(identities) == 1 {
		return false, transferScopeMerchantDismiss,
			"审批通过后将执行商户级开除：解除商户及该商户下全部网点关系，保留账号为顾客"
	}
	if siteName == "" {
		siteName = target.SiteName
	}
	return false, transferScopeSiteOnly,
		fmt.Sprintf("审批通过后仅解除「%s」身份，保留其余 %d 个身份与权限", siteName, len(identities)-1)
}

func ptrText3623(v *string) string {
	if v == nil {
		return ""
	}
	return *v
}

func transferIdentityResult(identities []models.MemberIdentity) string {
	if len(identities) == 1 {
		return transferIdentitySingle
	}
	if len(identities) > 1 {
		return transferIdentityMulti
	}
	return ""
}

func transferIdentitySnapshotValue(identities []models.MemberIdentity) []models.MemberIdentity {
	if identities == nil {
		return []models.MemberIdentity{}
	}
	return identities
}

func transferOperatorID(c *gin.Context, db *gorm.DB) string {
	ctx := c.Request.Context()
	if localID, err := middleware.LocalUserID(ctx, db.WithContext(database.IdentityCtx(ctx))); err == nil && localID != "" {
		return localID
	}
	return middleware.GetUserID(ctx)
}

func transferActorLocalUser(c *gin.Context, db *gorm.DB) (models.User, error) {
	ctx := c.Request.Context()
	localID, err := middleware.LocalUserID(ctx, db.WithContext(database.IdentityCtx(ctx)))
	if err != nil || localID == "" {
		return models.User{}, err
	}
	var user models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("id = ?", localID).First(&user).Error; err != nil {
		return models.User{}, err
	}
	return user, nil
}

func transferSiteAdminForSite(c *gin.Context, db *gorm.DB, siteID string) (models.User, bool, error) {
	actor, err := transferActorLocalUser(c, db)
	if err != nil {
		return models.User{}, false, nil
	}
	var rows []models.SiteMember
	if err := db.WithContext(database.IdentityCtx(c.Request.Context())).
		Where("user_id = ? AND site_id = ? AND (status = ? OR status = '' OR status IS NULL)",
			actor.ID, siteID, "active").
		Find(&rows).Error; err != nil {
		return models.User{}, false, err
	}
	if len(rows) == 0 {
		return actor, false, nil
	}
	for _, row := range rows {
		if siteMemberIsAdmin(row) {
			return actor, true, nil
		}
	}
	return actor, false, nil
}

// prepareTransferRequestDisplay 批量装载转出申请列表的站点名、用户行与展示名
// （#3302 Bug 2：每租户一次 LoadTenantNicknames，禁止逐行查询造成 N+1）。
// 供 ListSiteTransferRequests 与 ListMerchantTransferRequests 共用。
func prepareTransferRequestDisplay(ctx context.Context, db *gorm.DB, rows []models.SiteMemberTransferRequest) (map[string]string, map[string]models.User, map[string]string) {
	siteNames := map[string]string{}
	siteIDs := make([]string, 0)
	seenSite := map[string]bool{}
	userIDs := make([]string, 0)
	seenUser := map[string]bool{}
	tenantByUser := map[string]string{}
	for _, row := range rows {
		if row.SiteID != "" && !seenSite[row.SiteID] {
			seenSite[row.SiteID] = true
			siteIDs = append(siteIDs, row.SiteID)
		}
		if row.UserID != "" {
			if !seenUser[row.UserID] {
				seenUser[row.UserID] = true
				userIDs = append(userIDs, row.UserID)
			}
			tenantByUser[row.UserID] = row.TenantID
		}
		if row.RequestedBy != "" {
			if !seenUser[row.RequestedBy] {
				seenUser[row.RequestedBy] = true
				userIDs = append(userIDs, row.RequestedBy)
			}
			tenantByUser[row.RequestedBy] = row.TenantID
		}
	}
	if len(siteIDs) > 0 {
		var sites []models.Site
		if err := db.Select("id, name").Where("id IN ?", siteIDs).Find(&sites).Error; err == nil {
			for _, s := range sites {
				siteNames[s.ID] = s.Name
			}
		}
	}
	var users []models.User
	if len(userIDs) > 0 {
		db.Select("id, iam_sub, name, nickname, username, tenant_id, org_id, phone, email").
			Where("id IN ?", userIDs).Find(&users)
	}
	userCache := make(map[string]models.User, len(users))
	for _, u := range users {
		userCache[u.ID] = u
	}
	// #3302：工作场景展示名批量解析（每租户一次 LoadTenantNicknames，禁止 N+1）。
	userNames := loadDisplayNamesForRowTenants(ctx, db, middleware.GetTenantID(ctx), displayAudience(ctx), users, tenantByUser)
	return siteNames, userCache, userNames
}

func transferSiteRequestRow(req models.SiteMemberTransferRequest, siteNames map[string]string, users map[string]models.User, userNames map[string]string) gin.H {
	siteName := siteNames[req.SiteID]
	userName := strings.TrimSpace(userNames[req.UserID])
	if userName == "" {
		userName = users[req.UserID].Name
	}
	requestedByName := strings.TrimSpace(userNames[req.RequestedBy])
	if requestedByName == "" {
		requestedByName = strings.TrimSpace(req.RequestedByName)
	}
	return gin.H{
		"id":                req.ID,
		"site_id":           req.SiteID,
		"site_name":         siteName,
		"user_id":           req.UserID,
		"user_name":         userName,
		"requested_by":      req.RequestedBy,
		"requested_by_name": requestedByName,
		"requested_at":      req.RequestedAt,
		"status":            req.Status,
		"reject_reason":     req.RejectReason,
		"decided_at":        req.DecidedAt,
		"decision_scope":    ptrText3623(req.DecisionScope),
		"identity_result":   ptrText3623(req.IdentityResult),
		"identity_count":    len(req.IdentitySnapshot),
	}
}

// CreateSiteTransferRequest POST /api/sites/:id/members/:uid/transfer-requests
func CreateSiteTransferRequest(c *gin.Context) {
	siteID := c.Param("id")
	userID := c.Param("uid")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	if _, err := uuid.Parse(siteID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "网点 ID 格式不正确"})
		return
	}
	if _, err := uuid.Parse(userID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "用户 ID 格式不正确"})
		return
	}
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}
	if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleSiteAdmin {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "仅网点管理员可提交转出申请"})
		return
	}
	actor, isAdmin, err := transferSiteAdminForSite(c, db, siteID)
	if err != nil {
		log.Printf("[SiteTransfer] actor lookup failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交转出申请失败，请稍后重试"})
		return
	}
	if !isAdmin {
		c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "仅目标网点管理员可提交转出申请"})
		return
	}

	var input struct {
		Note string `json:"note"`
	}
	if err := c.ShouldBindJSON(&input); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "网点不存在"})
		return
	}
	if strings.TrimSpace(site.OrgID) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "网点未绑定组织，无法提交转出申请"})
		return
	}

	var target models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("id = ? AND deleted_at IS NULL", userID).First(&target).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该成员不是本网点成员"})
		return
	}
	var targetMember models.SiteMember
	if err := db.WithContext(database.IdentityCtx(ctx)).
		Where("tenant_id = ? AND site_id = ? AND user_id = ? AND (status = ? OR status = '' OR status IS NULL)",
			site.TenantID, siteID, userID, "active").
		Order("created_at ASC").First(&targetMember).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该成员不是本网点成员"})
		return
	}

	merchantRow, ok := merchantForSite(db, site.OrgID, site.TenantID)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "无法确定所属商户"})
		return
	}

	idb := db.WithContext(database.IdentityCtx(ctx))
	var dup int64
	if err := idb.Model(&models.SiteMemberTransferRequest{}).
		Where("site_id = ? AND user_id = ? AND status = ?", siteID, userID, transferStatusPending).
		Count(&dup).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交转出申请失败，请稍后重试"})
		return
	}
	if dup > 0 {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该成员已有待审批的转出申请"})
		return
	}

	roles := targetMember.EffectiveRoles()
	requestedByName := loadDisplayNames(ctx, idb, tenantID, services.AudienceStaff, []models.User{actor})[actor.ID]
	req := models.SiteMemberTransferRequest{
		ID:               uuid.NewString(),
		TenantID:         tenantID,
		MerchantID:       merchantRow.ID,
		MerchantOrgID:    merchantRow.OrgID,
		SiteID:           siteID,
		SiteOrgID:        site.OrgID,
		UserID:           userID,
		Role:             normalizeRole(targetMember.Role),
		Roles:            roles,
		Status:           transferStatusPending,
		RequestedBy:      actor.ID,
		RequestedByName:  requestedByName,
		RequestNote:      strings.TrimSpace(input.Note),
		RequestedAt:      time.Now(),
		IdentitySnapshot: []models.MemberIdentity{},
		UnbindScope:      []string{},
	}
	if err := idb.Create(&req).Error; err != nil {
		if isDuplicateKeyError(err) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该成员已有待审批的转出申请"})
			return
		}
		log.Printf("[SiteTransfer] create request failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交转出申请失败，请稍后重试"})
		return
	}

	operatorID := actor.ID
	writeAuditLog(idb, tenantID, auditOperatorUUID(operatorID), transferAuditRequested, transferResourceRequest, req.ID, map[string]interface{}{
		"operator_id":     operatorID,
		"request_id":      req.ID,
		"merchant_id":     req.MerchantID,
		"merchant_org_id": req.MerchantOrgID,
		"site_id":         req.SiteID,
		"site_org_id":     req.SiteOrgID,
		"target_user_id":  req.UserID,
		"requested_by":    req.RequestedBy,
	})

	siteName, targetName := transferNotificationSubject(ctx, idb, req)
	content := fmt.Sprintf("网点「%s」申请将 %s 从本网点转出，等待审批", siteName, targetName)
	actionData := fmt.Sprintf(`{"request_id":%q}`, req.ID)
	services.NotifyMerchantAdmins(idb, tenantID, "member_transfer_application", "新的成员转出申请",
		content, req.ID, transferRefTypeRequest, "invite_manage", &actionData)
	services.NotifyStaff(idb, tenantID, req.SiteOrgID, req.UserID, "member_transfer_requested", "转出申请已提交",
		fmt.Sprintf("网点「%s」已提交成员 %s 的转出申请，等待商户管理员审批", siteName, targetName), req.ID, transferRefTypeRequest, "info")

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": gin.H{
			"request_id": req.ID,
			"status":     req.Status,
			"site_id":    req.SiteID,
			"user_id":    req.UserID,
			"created_at": req.CreatedAt,
		},
	})
}

// ListSiteTransferRequests GET /api/sites/:id/transfer-requests
func ListSiteTransferRequests(c *gin.Context) {
	siteID := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	if _, err := uuid.Parse(siteID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "网点 ID 格式不正确"})
		return
	}
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	role := middleware.GetBusinessRole(ctx)
	switch role {
	case middleware.BusinessRoleSiteAdmin:
		if _, ok, err := transferSiteAdminForSite(c, db, siteID); err != nil || !ok {
			c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "仅本网点管理员可查看转出申请"})
			return
		}
	case middleware.BusinessRoleMerchantAdmin:
		var site models.Site
		if err := db.Where("id = ?", siteID).First(&site).Error; err == nil {
			merchant, ok := resolveOperatorMerchantConfig(ctx)
			if !ok || merchant.OrgID == "" {
				c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "无权查看该网点转出申请"})
				return
			}
			row, found := merchantForSite(db, site.OrgID, site.TenantID)
			if !found || row.ID != merchant.ID {
				c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "无权查看该网点转出申请"})
				return
			}
		}
	case middleware.BusinessRoleSystemAdmin:
		// allowed
	default:
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "无权查看转出申请"})
		return
	}

	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	q := idb.Model(&models.SiteMemberTransferRequest{}).Where("site_id = ?", siteID)
	if status := strings.TrimSpace(c.Query("status")); status != "" {
		q = q.Where("status = ?", status)
	}
	var total int64
	if err := q.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询转出申请失败"})
		return
	}
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)
	var rows []models.SiteMemberTransferRequest
	if err := q.Order("requested_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询转出申请失败"})
		return
	}
	siteNames, userCache, userNames := prepareTransferRequestDisplay(ctx, idb, rows)
	list := make([]gin.H, 0, len(rows))
	for _, row := range rows {
		list = append(list, transferSiteRequestRow(row, siteNames, userCache, userNames))
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      list,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// requireMerchantAdminTransfer 校验操作者是本商户 merchant_admin，并返回商户上下文。
func requireMerchantAdminTransfer(c *gin.Context) (models.Merchant, string, *siteMemberTransferError) {
	ctx := c.Request.Context()
	if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleMerchantAdmin {
		return models.Merchant{}, "", transferOutputError(http.StatusForbidden, 40301, "仅商户管理员可处理转出申请", nil)
	}
	merchant, ok := resolveOperatorMerchantConfig(ctx)
	if !ok || merchant.ID == "" || merchant.OrgID == "" {
		return models.Merchant{}, "", transferOutputError(http.StatusForbidden, 40303, "未找到商户上下文", nil)
	}
	db := database.GetDB().WithContext(ctx)
	localID, err := middleware.LocalUserID(ctx, db.WithContext(database.IdentityCtx(ctx)))
	if err != nil {
		return models.Merchant{}, "", transferOutputError(http.StatusInternalServerError, 50000, "读取当前登录账号失败，请稍后重试", err)
	}
	return merchant, localID, nil
}

func loadTransferRequestForMerchant(db *gorm.DB, requestID string, merchant models.Merchant) (models.SiteMemberTransferRequest, *siteMemberTransferError) {
	var req models.SiteMemberTransferRequest
	if err := db.Where("id = ?", requestID).First(&req).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return req, transferOutputError(http.StatusNotFound, 40404, "转出申请不存在", err)
		}
		return req, transferOutputError(http.StatusInternalServerError, 50000, "查询转出申请失败，请稍后重试", err)
	}
	if req.MerchantID != merchant.ID || req.MerchantOrgID != merchant.OrgID {
		return req, transferOutputError(http.StatusForbidden, 40303, "无权访问该转出申请", nil)
	}
	return req, nil
}

// ListMerchantTransferRequests GET /api/admin/member-transfer-requests
func ListMerchantTransferRequests(c *gin.Context) {
	ctx := c.Request.Context()
	merchant, _, fail := requireMerchantAdminTransfer(c)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	q := idb.Model(&models.SiteMemberTransferRequest{}).
		Where("merchant_org_id = ? AND merchant_id = ?", merchant.OrgID, merchant.ID)
	if status := strings.TrimSpace(c.Query("status")); status != "" {
		q = q.Where("status = ?", status)
	}
	if siteID := strings.TrimSpace(c.Query("site_id")); siteID != "" {
		q = q.Where("site_id = ?", siteID)
	}
	var total int64
	if err := q.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询转出申请失败"})
		return
	}
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)
	var rows []models.SiteMemberTransferRequest
	if err := q.Order("requested_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询转出申请失败"})
		return
	}
	siteNames, userCache, userNames := prepareTransferRequestDisplay(ctx, idb, rows)
	list := make([]gin.H, 0, len(rows))
	for _, row := range rows {
		siteName := siteNames[row.SiteID]
		user := userCache[row.UserID]
		userName := strings.TrimSpace(userNames[row.UserID])
		if userName == "" {
			userName = user.Name
		}
		requestedByName := strings.TrimSpace(userNames[row.RequestedBy])
		if requestedByName == "" {
			requestedByName = strings.TrimSpace(row.RequestedByName)
		}
		list = append(list, gin.H{
			"id":                row.ID,
			"site_id":           row.SiteID,
			"site_name":         siteName,
			"user_id":           row.UserID,
			"user_name":         userName,
			"user_phone":        user.Phone,
			"user_email":        user.Email,
			"requested_by":      row.RequestedBy,
			"requested_by_name": requestedByName,
			"requested_at":      row.RequestedAt,
			"status":            row.Status,
			"decision_scope":    ptrText3623(row.DecisionScope),
			"identity_result":   ptrText3623(row.IdentityResult),
			"reject_reason":     row.RejectReason,
		})
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      list,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// MerchantTransferPendingCount GET /api/admin/member-transfer-requests/pending-count
func MerchantTransferPendingCount(c *gin.Context) {
	ctx := c.Request.Context()
	merchant, _, fail := requireMerchantAdminTransfer(c)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	var count int64
	if err := idb.Model(&models.SiteMemberTransferRequest{}).
		Where("merchant_org_id = ? AND merchant_id = ? AND status = ?", merchant.OrgID, merchant.ID, transferStatusPending).
		Count(&count).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询转出申请失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"count": count}})
}

// GetMerchantTransferRequest GET /api/admin/member-transfer-requests/:id
func GetMerchantTransferRequest(c *gin.Context) {
	ctx := c.Request.Context()
	requestID := c.Param("id")
	if _, err := uuid.Parse(requestID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请求 ID 格式不正确"})
		return
	}
	merchant, _, fail := requireMerchantAdminTransfer(c)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	req, fail := loadTransferRequestForMerchant(idb, requestID, merchant)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	identities, err := loadMerchantMemberIdentities(idb, req.MerchantOrgID, req.MerchantID, req.SiteID, req.UserID)
	if err != nil {
		log.Printf("[SiteTransfer] detail identities failed request=%s: %v", req.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取成员身份失败，请稍后重试"})
		return
	}
	siteName := ""
	var site models.Site
	if err := idb.Select("name").Where("id = ?", req.SiteID).First(&site).Error; err == nil {
		siteName = site.Name
	}
	stale, action, outcome := transferPrediction(siteName, identities, req.SiteID)
	userIDs := make([]string, 0, 2)
	if strings.TrimSpace(req.UserID) != "" {
		userIDs = append(userIDs, req.UserID)
	}
	if strings.TrimSpace(req.RequestedBy) != "" && req.RequestedBy != req.UserID {
		userIDs = append(userIDs, req.RequestedBy)
	}
	var users []models.User
	if len(userIDs) > 0 {
		if err := idb.Select("id, iam_sub, name, nickname, username, tenant_id, org_id, phone, email").
			Where("id IN ?", userIDs).Find(&users).Error; err != nil {
			log.Printf("[SiteTransfer] detail user lookup failed request=%s: %v", req.ID, err)
		}
	}
	userByID := make(map[string]models.User, len(users))
	tenantByUser := make(map[string]string, len(users))
	for _, u := range users {
		userByID[u.ID] = u
		tenantByUser[u.ID] = req.TenantID
	}
	user := userByID[req.UserID]
	// #3302：工作场景展示名经唯一解析器（组织昵称 → 个人姓名），申请人与目标成员都按申请行租户批量解析。
	names := loadDisplayNamesForRowTenants(ctx, idb, middleware.GetTenantID(ctx), displayAudience(ctx), users, tenantByUser)
	userName := strings.TrimSpace(names[req.UserID])
	if userName == "" {
		userName = strings.TrimSpace(user.Name)
	}
	requestedByName := strings.TrimSpace(names[req.RequestedBy])
	if requestedByName == "" {
		requestedByName = strings.TrimSpace(req.RequestedByName)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"id":                     req.ID,
			"site_id":                req.SiteID,
			"site_name":              siteName,
			"user_id":                req.UserID,
			"user_name":              userName,
			"user_phone":             user.Phone,
			"user_email":             user.Email,
			"requested_by":           req.RequestedBy,
			"requested_by_name":      requestedByName,
			"requested_at":           req.RequestedAt,
			"status":                 req.Status,
			"decision_scope":         ptrText3623(req.DecisionScope),
			"identity_result":        ptrText3623(req.IdentityResult),
			"reject_reason":          req.RejectReason,
			"decided_at":             req.DecidedAt,
			"request_note":           req.RequestNote,
			"identities":             identities,
			"identity_count":         len(identities),
			"predicted_action":       action,
			"predicted_outcome_text": outcome,
			"stale":                  stale,
			"identity_snapshot":      req.IdentitySnapshot,
			"unbind_scope":           req.UnbindScope,
		},
	})
}

// ApproveTransferRequest POST /api/admin/member-transfer-requests/:id/approve
func ApproveTransferRequest(c *gin.Context) {
	ctx := c.Request.Context()
	requestID := c.Param("id")
	if _, err := uuid.Parse(requestID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请求 ID 格式不正确"})
		return
	}
	merchant, operatorLocalID, fail := requireMerchantAdminTransfer(c)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	req, fail := loadTransferRequestForMerchant(idb, requestID, merchant)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	if req.Status != transferStatusPending {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
		return
	}
	if req.RequestedBy != "" && operatorLocalID != "" && req.RequestedBy == operatorLocalID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "不能审批本人提交的转出申请"})
		return
	}

	identities, err := loadMerchantMemberIdentities(idb, req.MerchantOrgID, req.MerchantID, req.SiteID, req.UserID)
	if err != nil {
		log.Printf("[SiteTransfer] approve identities failed request=%s: %v", req.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取成员身份失败，请稍后重试"})
		return
	}
	if findTransferSiteIdentity(identities, req.SiteID) == nil {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该成员已不在本网点，无法执行转出"})
		return
	}

	operatorID := operatorLocalID
	if operatorID == "" {
		operatorID = middleware.GetUserID(ctx)
	}
	token := services.ExtractUserToken(c)
	iamSub := resolveIAMSub(idb, req.UserID)

	if len(identities) == 1 {
		result, err := dismissMerchantMember(ctx, idb, merchant, req.UserID, dismissMerchantMemberOptions{
			Source:          transferSourceSiteTransfer,
			Request:         &req,
			OperatorID:      operatorID,
			IAMSub:          iamSub,
			Token:           token,
			Identities:      identities,
			IdentityResult:  transferIdentitySingle,
			EmailTargetUser: true,
		})
		if err != nil {
			writeTransferDismissError(c, err)
			return
		}
		notifyTransferApproved(ctx, req, identities, transferScopeMerchantDismiss, result.UnbindOrgs)
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"request_id":      req.ID,
				"status":          transferStatusApproved,
				"decision_scope":  transferScopeMerchantDismiss,
				"identity_result": transferIdentitySingle,
				"identity_count":  len(identities),
				"unbind_org_ids":  result.UnbindOrgs,
			},
		})
		return
	}

	// multi：仅解绑申请网点 org。
	siteOrgID := strings.TrimSpace(req.SiteOrgID)
	if siteOrgID == "" {
		var site models.Site
		if err := idb.Select("org_id").Where("id = ?", req.SiteID).First(&site).Error; err == nil {
			siteOrgID = strings.TrimSpace(site.OrgID)
		}
	}
	unbindOrgs := []string{}
	if siteOrgID != "" {
		unbindOrgs = append(unbindOrgs, siteOrgID)
		if err := unbindUserFromOrgForTransfer(token, iamSub, siteOrgID, operatorID); err != nil {
			log.Printf("[SiteTransfer] approve unbind failed request=%s user=%s org=%s: %v", req.ID, req.UserID, siteOrgID, err)
			c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "解除网点关系失败，请稍后重试"})
			return
		}
	}

	now := time.Now()
	identitySnapshotJSON, _ := json.Marshal(transferIdentitySnapshotValue(identities))
	unbindScopeJSON, _ := json.Marshal(unbindOrgs)
	err = idb.Transaction(func(tx *gorm.DB) error {
		del := tx.Where("tenant_id = ? AND site_id = ? AND user_id = ?", req.MerchantOrgID, req.SiteID, req.UserID).
			Delete(&models.SiteMember{})
		if del.Error != nil {
			return fmt.Errorf("delete site_members: %w", del.Error)
		}
		upd := tx.Model(&models.SiteMemberTransferRequest{}).
			Where("id = ? AND status = ?", req.ID, transferStatusPending).
			Updates(map[string]interface{}{
				"status":            transferStatusApproved,
				"decision_scope":    transferScopeSiteOnly,
				"identity_result":   transferIdentityMulti,
				"decided_by":        operatorID,
				"decided_at":        now,
				"identity_snapshot": string(identitySnapshotJSON),
				"unbind_scope":      string(unbindScopeJSON),
				"updated_at":        now,
			})
		if upd.Error != nil {
			return fmt.Errorf("update transfer request: %w", upd.Error)
		}
		if upd.RowsAffected != 1 {
			return errDismissAlreadyDecided
		}
		if err := reconcileUserCache(tx, req.UserID); err != nil {
			return fmt.Errorf("reconcile user cache: %w", err)
		}
		writeAuditLog(tx, req.MerchantOrgID, auditOperatorUUID(operatorID), transferAuditApproved, transferResourceMember, req.UserID, map[string]interface{}{
			"operator_id":     operatorID,
			"request_id":      req.ID,
			"merchant_id":     req.MerchantID,
			"merchant_org_id": req.MerchantOrgID,
			"site_id":         req.SiteID,
			"site_org_id":     req.SiteOrgID,
			"target_user_id":  req.UserID,
			"identity_result": transferIdentityMulti,
			"identity_count":  len(identities),
			"identities":      identities,
			"unbind_scope":    unbindOrgs,
			"local_removed":   map[string]interface{}{"site_members": del.RowsAffected},
		})
		return nil
	})
	if err != nil {
		if errors.Is(err, errDismissAlreadyDecided) {
			c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
			return
		}
		log.Printf("[SiteTransfer] approve multi local tx failed request=%s: %v", req.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批转出申请失败，请稍后重试"})
		return
	}

	// Update req in memory for notification helpers.
	req.Status = transferStatusApproved
	scopeVal := transferScopeSiteOnly
	identityVal := transferIdentityMulti
	req.DecisionScope = &scopeVal
	req.IdentityResult = &identityVal
	req.DecidedBy = &operatorID
	req.DecidedAt = &now
	req.IdentitySnapshot = transferIdentitySnapshotValue(identities)
	req.UnbindScope = unbindOrgs
	notifyTransferApproved(ctx, req, identities, transferScopeSiteOnly, unbindOrgs)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"request_id":      req.ID,
			"status":          transferStatusApproved,
			"decision_scope":  transferScopeSiteOnly,
			"identity_result": transferIdentityMulti,
			"identity_count":  len(identities),
			"unbind_org_ids":  unbindOrgs,
		},
	})
}

func writeTransferDismissError(c *gin.Context, err error) {
	var te *siteMemberTransferError
	if errors.As(err, &te) {
		c.JSON(te.Status, gin.H{"code": te.Code, "message": te.Message})
		return
	}
	switch {
	case errors.Is(err, errDismissAlreadyDecided):
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
	case errors.Is(err, errDismissRevokeFailed):
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除维修师能力失败，请稍后重试"})
	case errors.Is(err, errDismissUnbindFailed):
		c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "解除成员关系失败，请稍后重试"})
	default:
		log.Printf("[SiteTransfer] dismiss failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批转出申请失败，请稍后重试"})
	}
}

// transferNotificationSubject 解析转出通知使用的网点名与目标成员展示名（#3724）。
// 目标展示名经唯一适配层按工作场景口径解析（组织昵称 → 个人姓名）；
// 查询失败只回退 ID，不阻断审批主流程；禁止 handler 自拼 phone/email 回退链。
func transferNotificationSubject(ctx context.Context, idb *gorm.DB, req models.SiteMemberTransferRequest) (siteName, targetName string) {
	siteName = strings.TrimSpace(req.SiteID)
	if siteID := strings.TrimSpace(req.SiteID); siteID != "" {
		var site models.Site
		if err := idb.Select("name").Where("id = ?", siteID).First(&site).Error; err == nil {
			if v := strings.TrimSpace(site.Name); v != "" {
				siteName = v
			}
		}
	}
	targetName = strings.TrimSpace(req.UserID)
	if userID := strings.TrimSpace(req.UserID); userID != "" {
		var user models.User
		if err := idb.Select("id, name, nickname, username, tenant_id, org_id").
			Where("id = ?", userID).First(&user).Error; err == nil {
			names := loadDisplayNamesForRowTenants(ctx, idb, req.TenantID, services.AudienceStaff, []models.User{user}, map[string]string{user.ID: req.TenantID})
			if v := strings.TrimSpace(names[user.ID]); v != "" {
				targetName = v
			}
		}
	}
	return siteName, targetName
}

func notifyTransferApproved(ctx context.Context, req models.SiteMemberTransferRequest, identities []models.MemberIdentity, scope string, unbindOrgs []string) {
	db := database.GetDB().WithContext(ctx)
	idb := db.WithContext(database.IdentityCtx(ctx))
	siteName, targetName := transferNotificationSubject(ctx, idb, req)
	title := fmt.Sprintf("转出申请已通过：%s · %s", targetName, siteName)
	content := fmt.Sprintf("商户管理员已同意「%s」成员 %s 的转出申请：已解除申请网点身份，其它身份保留", siteName, targetName)
	if scope == transferScopeMerchantDismiss {
		content = fmt.Sprintf("商户管理员已同意「%s」成员 %s 的转出申请：已执行商户级开除，账号保留为顾客", siteName, targetName)
	}
	if req.RequestedBy != "" {
		services.NotifyStaff(idb, req.TenantID, req.SiteOrgID, req.RequestedBy, "member_transfer_approved", title, content, req.ID, transferRefTypeRequest, "info")
	}
	if req.UserID != "" {
		services.NotifyStaff(idb, req.TenantID, req.SiteOrgID, req.UserID, "member_transfer_approved", title, content, req.ID, transferRefTypeRequest, "info")
	}
}

// RejectTransferRequest POST /api/admin/member-transfer-requests/:id/reject
func RejectTransferRequest(c *gin.Context) {
	ctx := c.Request.Context()
	requestID := c.Param("id")
	if _, err := uuid.Parse(requestID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请求 ID 格式不正确"})
		return
	}
	merchant, operatorLocalID, fail := requireMerchantAdminTransfer(c)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	var input struct {
		Reason string `json:"reason"`
	}
	if err := c.ShouldBindJSON(&input); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	idb := database.GetDB().WithContext(database.IdentityCtx(ctx))
	req, fail := loadTransferRequestForMerchant(idb, requestID, merchant)
	if fail != nil {
		c.JSON(fail.Status, gin.H{"code": fail.Code, "message": fail.Message})
		return
	}
	if req.Status != transferStatusPending {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
		return
	}
	operatorID := operatorLocalID
	if operatorID == "" {
		operatorID = middleware.GetUserID(ctx)
	}
	now := time.Now()
	reason := strings.TrimSpace(input.Reason)
	err := idb.Transaction(func(tx *gorm.DB) error {
		upd := tx.Model(&models.SiteMemberTransferRequest{}).
			Where("id = ? AND status = ?", req.ID, transferStatusPending).
			Updates(map[string]interface{}{
				"status":        transferStatusRejected,
				"reject_reason": reason,
				"decided_by":    operatorID,
				"decided_at":    now,
				"updated_at":    now,
			})
		if upd.Error != nil {
			return upd.Error
		}
		if upd.RowsAffected != 1 {
			return errDismissAlreadyDecided
		}
		writeAuditLog(tx, req.MerchantOrgID, auditOperatorUUID(operatorID), transferAuditRejected, transferResourceRequest, req.ID, map[string]interface{}{
			"operator_id":     operatorID,
			"request_id":      req.ID,
			"merchant_id":     req.MerchantID,
			"merchant_org_id": req.MerchantOrgID,
			"site_id":         req.SiteID,
			"target_user_id":  req.UserID,
			"reason":          reason,
		})
		return nil
	})
	if err != nil {
		if errors.Is(err, errDismissAlreadyDecided) {
			c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
			return
		}
		log.Printf("[SiteTransfer] reject failed request=%s: %v", req.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "拒绝转出申请失败，请稍后重试"})
		return
	}

	siteName, targetName := transferNotificationSubject(ctx, idb, req)
	title := fmt.Sprintf("转出申请被拒绝：%s · %s", targetName, siteName)
	content := fmt.Sprintf("商户管理员已拒绝「%s」成员 %s 的转出申请", siteName, targetName)
	if reason != "" {
		content += "：" + reason
	}
	if req.RequestedBy != "" {
		services.NotifyStaff(idb, req.TenantID, req.SiteOrgID, req.RequestedBy, "member_transfer_rejected", title, content, req.ID, transferRefTypeRequest, "info")
	}
	if req.UserID != "" {
		services.NotifyStaff(idb, req.TenantID, req.SiteOrgID, req.UserID, "member_transfer_rejected", title, content, req.ID, transferRefTypeRequest, "info")
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": transferStatusRejected}})
}

// ---------------------------------------------------------------------------
// 共享商户开除 helper（单身份审批 + 商户管理员直接 DELETE 共用）
// ---------------------------------------------------------------------------

type dismissMerchantMemberOptions struct {
	Source          string
	Request         *models.SiteMemberTransferRequest
	OperatorID      string
	IAMSub          string
	Token           string
	Identities      []models.MemberIdentity
	IdentityResult  string
	EmailTargetUser bool
}

type dismissMerchantMemberResult struct {
	UnbindOrgs        []string
	LocalRemoved      map[string]int64
	TechnicianRevoked int
}

func dismissMerchantMember(ctx context.Context, db *gorm.DB, merchant models.Merchant, userID string, opts dismissMerchantMemberOptions) (dismissMerchantMemberResult, error) {
	result := dismissMerchantMemberResult{}
	merchantOrgID := strings.TrimSpace(merchant.OrgID)
	if merchantOrgID == "" {
		return result, fmt.Errorf("dismiss merchant member: merchant org missing")
	}
	idb := db.WithContext(database.IdentityCtx(ctx))

	// 1) Collect unbind orgs: merchant org + all active site orgs of this merchant.
	unbindOrgs := []string{merchantOrgID}
	seenOrgs := map[string]struct{}{merchantOrgID: {}}
	var siteRows []struct {
		SiteID string
		OrgID  string
	}
	if err := idb.Table("site_members").
		Select("site_members.site_id, sites.org_id").
		Joins("JOIN sites ON sites.id = site_members.site_id").
		Where("site_members.user_id = ? AND site_members.tenant_id = ? AND (site_members.status = ? OR site_members.status = '' OR site_members.status IS NULL)",
			userID, merchantOrgID, "active").
		Scan(&siteRows).Error; err != nil {
		return result, fmt.Errorf("dismiss merchant member: load site orgs: %w", err)
	}
	for _, row := range siteRows {
		orgID := strings.TrimSpace(row.OrgID)
		if orgID == "" {
			continue
		}
		if _, ok := seenOrgs[orgID]; ok {
			continue
		}
		seenOrgs[orgID] = struct{}{}
		unbindOrgs = append(unbindOrgs, orgID)
	}
	result.UnbindOrgs = unbindOrgs

	// 2) Revoke technician capability first (fail-closed ordering #3275).
	techSource := opts.Source
	if techSource == "" {
		techSource = "member_remove"
	}
	revoked, err := revokeTechnicianCapability(ctx, idb, technicianRevoke{
		TenantID: merchantOrgID,
		UserID:   userID,
		Source:   techSource,
	})
	if err != nil {
		return result, fmt.Errorf("%w: %v", errDismissRevokeFailed, err)
	}
	result.TechnicianRevoked = revoked

	// 3) Unbind IAM orgs one by one (404 idempotent).
	iamSub := strings.TrimSpace(opts.IAMSub)
	if iamSub == "" {
		iamSub = resolveIAMSub(idb, userID)
	}
	for _, orgID := range unbindOrgs {
		if err := unbindUserFromOrgForTransfer(opts.Token, iamSub, orgID, opts.OperatorID); err != nil {
			return result, fmt.Errorf("%w: org=%s: %v", errDismissUnbindFailed, orgID, err)
		}
	}

	// 4) Single local transaction.
	identities := opts.Identities
	if identities == nil {
		identities = []models.MemberIdentity{}
	}
	identityResult := opts.IdentityResult
	if identityResult == "" {
		identityResult = transferIdentityResult(identities)
	}
	now := time.Now()
	localRemoved := map[string]int64{}
	identitySnapshotJSON, _ := json.Marshal(transferIdentitySnapshotValue(identities))
	unbindScopeJSON, _ := json.Marshal(unbindOrgs)
	err = idb.Transaction(func(tx *gorm.DB) error {
		siteDel := tx.Where("user_id = ? AND tenant_id = ?", userID, merchantOrgID).Delete(&models.SiteMember{})
		if siteDel.Error != nil {
			return fmt.Errorf("delete site_members: %w", siteDel.Error)
		}
		localRemoved["site_members"] = siteDel.RowsAffected

		merchantDel := tx.Where("user_id = ? AND tenant_id = ? AND merchant_id = ?", userID, merchantOrgID, merchant.ID).
			Delete(&models.MerchantMember{})
		if merchantDel.Error != nil {
			return fmt.Errorf("delete merchant_members: %w", merchantDel.Error)
		}
		localRemoved["merchant_members"] = merchantDel.RowsAffected

		techUpd := tx.Model(&models.TechnicianProfile{}).
			Where("user_id = ? AND tenant_id = ? AND status = ?", userID, merchantOrgID, "active").
			Updates(map[string]interface{}{"status": "inactive", "updated_at": now})
		if techUpd.Error != nil {
			return fmt.Errorf("deactivate technician_profiles: %w", techUpd.Error)
		}
		localRemoved["technician_profiles"] = techUpd.RowsAffected

		if err := reconcileUserCache(tx, userID); err != nil {
			return fmt.Errorf("reconcile user cache: %w", err)
		}
		if opts.Request != nil {
			upd := tx.Model(&models.SiteMemberTransferRequest{}).
				Where("id = ? AND status = ?", opts.Request.ID, transferStatusPending).
				Updates(map[string]interface{}{
					"status":            transferStatusApproved,
					"decision_scope":    transferScopeMerchantDismiss,
					"identity_result":   transferIdentitySingle,
					"decided_by":        opts.OperatorID,
					"decided_at":        now,
					"identity_snapshot": string(identitySnapshotJSON),
					"unbind_scope":      string(unbindScopeJSON),
					"updated_at":        now,
				})
			if upd.Error != nil {
				return fmt.Errorf("update transfer request: %w", upd.Error)
			}
			if upd.RowsAffected != 1 {
				return errDismissAlreadyDecided
			}
		}

		requestID := ""
		if opts.Request != nil {
			requestID = opts.Request.ID
		}
		writeAuditLog(tx, merchantOrgID, auditOperatorUUID(opts.OperatorID), transferAuditOffboard, transferResourceMember, userID, map[string]interface{}{
			"source":             opts.Source,
			"request_id":         requestID,
			"merchant_id":        merchant.ID,
			"merchant_org_id":    merchantOrgID,
			"target_user_id":     userID,
			"operator_id":        opts.OperatorID,
			"identity_result":    identityResult,
			"identity_count":     len(identities),
			"identities":         identities,
			"unbind_scope":       unbindOrgs,
			"local_removed":      localRemoved,
			"technician_revoked": revoked,
		})
		return nil
	})
	if err != nil {
		return result, err
	}
	result.LocalRemoved = localRemoved
	return result, nil
}

// auditOperatorUUID keeps audit_logs.user_id valid for synthetic/legacy actor
// identifiers used by tests and some middleware paths; the original operator
// identifier is still preserved in details.operator_id.
func auditOperatorUUID(operatorID string) string {
	id := strings.TrimSpace(operatorID)
	if _, err := uuid.Parse(id); err == nil {
		return id
	}
	return uuid.Nil.String()
}

func isDuplicateKeyError(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, gorm.ErrDuplicatedKey) {
		return true
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "duplicate key") || strings.Contains(msg, "uniq_site_member_transfer_pending")
}
