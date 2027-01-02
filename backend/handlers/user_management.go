package handlers

import (
	"context"
	"encoding/csv"
	"fmt"
	"log"
	"net/http"
	"strconv"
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

// UserManagementHandler manages platform-wide registered users (#1545).
// Registered under authRequired with RequireSysPerm(SysPermTenantList).
type UserManagementHandler struct{}

func NewUserManagementHandler() *UserManagementHandler {
	return &UserManagementHandler{}
}

// platformDB returns a DB instance exempt from the tenant query scoping
// (database.addTenantScope). User management is a platform-level feature
// (RequireSysPerm SysPermTenant*) that must list ALL registered users,
// including customers with empty tenant_id (00000000-0000-...).
func (h *UserManagementHandler) platformDB(c *gin.Context) *gorm.DB {
	ctx := context.WithValue(c.Request.Context(), database.TenantIDKey, "")
	return database.GetDB().WithContext(ctx)
}

// ListUserManagement returns paginated registered users with search.
// GET /admin/user-management?page=1&pageSize=20&search=...
func (h *UserManagementHandler) List(c *gin.Context) {
	db := h.platformDB(c)

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)
	search := c.Query("search")

	q := db.Model(&models.User{})
	if search != "" {
		like := "%" + search + "%"
		// #2016 S2: wx_openid 列已废弃（陈旧值），不再作为搜索条件
		q = q.Where("nickname ILIKE ? OR name ILIKE ? OR username ILIKE ? OR phone ILIKE ?",
			like, like, like, like)
	}
	// #3162: 第二证件类型退役 —— `?second_doc_type` 筛选（原 #2435「有照片·类型未定」）
	// 一并删除；参数仍可传入但被忽略，列表按其它条件返回。
	// #2064: 账户管理筛选（全部/顾客/员工+管理员）——员工判定 = 存在任一成员身份
	// #2747：商户行的影子角色（member / site_member / site_admin）不算员工，
	// 与人员管理共用同一白名单（services.DirectMerchantRoles）。
	if pt := c.Query("personnel_type"); pt == "customer" || pt == "staff" {
		staffExists := "EXISTS (SELECT 1 FROM site_members sm WHERE sm.user_id = users.id)" +
			" OR EXISTS (SELECT 1 FROM merchant_members mm WHERE mm.user_id = users.id" +
			" AND LOWER(mm.role) IN (" + directMerchantRoleSQLList() + "))" +
			" OR EXISTS (SELECT 1 FROM technician_profiles tp WHERE tp.user_id = users.id)"
		if pt == "staff" {
			q = q.Where(staffExists)
		} else {
			q = q.Where("NOT (" + staffExists + ")")
		}
	}

	var total int64
	q.Count(&total)

	var users []models.User
	if err := q.Order("created_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query users"})
		return
	}

	// Preload membership level names to avoid N+1 queries.
	var levelIDs []int
	for _, u := range users {
		if u.MembershipLevelID != nil {
			levelIDs = append(levelIDs, *u.MembershipLevelID)
		}
	}
	levelNames := make(map[int]string, len(levelIDs))
	if len(levelIDs) > 0 {
		var levels []models.MembershipLevel
		db.Where("id IN ?", levelIDs).Find(&levels)
		for _, lv := range levels {
			levelNames[lv.ID] = lv.Name
		}
	}

	userIDs := make([]string, 0, len(users))
	for _, u := range users {
		userIDs = append(userIDs, u.ID)
	}
	pointsByUser := sumPointsByUser(db, userIDs)

	list := make([]gin.H, 0, len(users))
	for _, u := range users {
		list = append(list, userSummary(u, levelNames, pointsByUser[u.ID]))
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  list,
			"total": total,
		},
	})
}

// Get returns full detail of one user.
// GET /admin/user-management/:id
func (h *UserManagementHandler) Get(c *gin.Context) {
	db := h.platformDB(c)
	var user models.User
	if err := db.Where("id = ?", c.Param("id")).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": userDetail(user, db)})
}

// Update edits editable fields (membership_level_id, promo_points, status).
// PUT /admin/user-management/:id
func (h *UserManagementHandler) Update(c *gin.Context) {
	var req struct {
		MembershipLevelID *int    `json:"membership_level_id"`
		Status            *string `json:"status"`
		IdPhotoFront      *string `json:"id_photo_front"`
		IdPhotoBack       *string `json:"id_photo_back"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	db := h.platformDB(c)
	var user models.User
	if err := db.Where("id = ?", c.Param("id")).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	// #3561: clearing an existing front/back photo is the same destructive
	// operation as DELETE, so block it while the user has an unreturned rental.
	// Replacing with a new photo is allowed.
	if nextClearsExistingPhoto(user.IdPhotoFront, req.IdPhotoFront) ||
		nextClearsExistingPhoto(user.IdPhotoBack, req.IdPhotoBack) {
		if !guardUnreturnedRentalForDelete(c, db, user.ID, "UserManagement.Update") {
			return
		}
	}

	updates := map[string]interface{}{}
	if req.MembershipLevelID != nil {
		updates["membership_level_id"] = *req.MembershipLevelID
	}
	// #1983 阶段 2：管理员直接改 promo_points 已移除；人工加赠乐币改由
	// 「加赠乐币」批次入口承接（#1982）。
	if req.Status != nil {
		if *req.Status != "active" && *req.Status != "disabled" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "用户状态必须是启用或停用"})
			return
		}
		updates["status"] = *req.Status
	}
	frontChanged := false
	backChanged := false
	frontHadValue := false
	backHadValue := false
	frontOldKey := ""
	backOldKey := ""
	frontVerb := ""
	backVerb := ""
	if req.IdPhotoFront != nil {
		cur := ""
		if user.IdPhotoFront != nil {
			cur = *user.IdPhotoFront
		}
		next := normalizeMediaKey(*req.IdPhotoFront)
		if normalizeMediaKey(cur) != next {
			updates["id_photo_front"] = next
			frontChanged = true
			if normalizeMediaKey(cur) != "" {
				frontHadValue = true
				frontOldKey = cur
			}
			if next == "" {
				frontVerb = "deleted"
			} else {
				frontVerb = "changed"
			}
		}
	}
	if req.IdPhotoBack != nil {
		cur := ""
		if user.IdPhotoBack != nil {
			cur = *user.IdPhotoBack
		}
		next := normalizeMediaKey(*req.IdPhotoBack)
		if normalizeMediaKey(cur) != next {
			updates["id_photo_back"] = next
			backChanged = true
			if normalizeMediaKey(cur) != "" {
				backHadValue = true
				backOldKey = cur
			}
			if next == "" {
				backVerb = "deleted"
			} else {
				backVerb = "changed"
			}
		}
	}
	// #3887: re-upload while face_verified=true (old column empty) also invalidates.
	frontInvalidated := frontChanged && (frontHadValue || user.FaceVerified)
	backInvalidated := backChanged && (backHadValue || user.FaceVerified)
	hasPhotoField := req.IdPhotoFront != nil || req.IdPhotoBack != nil
	if len(updates) == 0 {
		if hasPhotoField {
			// #3517: same-value photo resubmission is a successful no-op.
			c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "success"})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "未提供可修改的内容"})
		return
	}

	primaryInvalidated := false
	var purgeTaskIDs []string
	if err := db.Transaction(func(tx *gorm.DB) error {
		if frontHadValue && frontOldKey != "" {
			if _, err := services.ArchiveIdentityPhotoTx(tx, user.ID, "front", frontOldKey, "id_photo_front_"+frontVerb, time.Now()); err != nil {
				return err
			}
		}
		if backHadValue && backOldKey != "" {
			if _, err := services.ArchiveIdentityPhotoTx(tx, user.ID, "back", backOldKey, "id_photo_back_"+backVerb, time.Now()); err != nil {
				return err
			}
		}
		if err := tx.Model(&user).Updates(updates).Error; err != nil {
			return err
		}
		if frontInvalidated {
			ids, err := invalidatePrimaryIdentity(tx, user.ID, user.TenantID, "front", frontVerb, user.FaceVerified)
			if err != nil {
				return err
			}
			purgeTaskIDs = append(purgeTaskIDs, ids...)
			primaryInvalidated = true
		} else if frontChanged && !frontHadValue && frontVerb == "" {
			// no-op first upload
		}
		if backInvalidated {
			ids, err := invalidatePrimaryIdentity(tx, user.ID, user.TenantID, "back", backVerb, user.FaceVerified)
			if err != nil {
				return err
			}
			purgeTaskIDs = append(purgeTaskIDs, ids...)
			primaryInvalidated = true
		}
		// #3836: no kind=identity requeue after a primary ID photo change.
		return nil
	}); err != nil {
		log.Printf("[UserManagement.Update] update failed for %s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update user"})
		return
	}
	purgeIdentityMediaTasks(purgeTaskIDs)
	if primaryInvalidated {
		notifyPrimaryIdentityInvalidated(db, user.TenantID, user.ID)
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "success"})
}

// Export returns all matching users as CSV.
// GET /admin/user-management/export?search=...
func (h *UserManagementHandler) Export(c *gin.Context) {
	db := h.platformDB(c)

	search := c.Query("search")
	q := db.Model(&models.User{})
	if search != "" {
		like := "%" + search + "%"
		// #2016 S2: wx_openid 列已废弃（陈旧值），不再作为搜索条件
		q = q.Where("nickname ILIKE ? OR name ILIKE ? OR username ILIKE ? OR phone ILIKE ?",
			like, like, like, like)
	}

	var users []models.User
	if err := q.Order("created_at DESC").Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query users"})
		return
	}

	levelIDs := make([]int, 0)
	for _, u := range users {
		if u.MembershipLevelID != nil {
			levelIDs = append(levelIDs, *u.MembershipLevelID)
		}
	}
	exportLevelNames := make(map[int]string, len(levelIDs))
	if len(levelIDs) > 0 {
		var levels []models.MembershipLevel
		db.Where("id IN ?", levelIDs).Find(&levels)
		for _, lv := range levels {
			exportLevelNames[lv.ID] = lv.Name
		}
	}

	c.Header("Content-Type", "text/csv")
	c.Header("Content-Disposition", fmt.Sprintf("attachment; filename=users_%d.csv", time.Now().Unix()))

	exportUserIDs := make([]string, 0, len(users))
	for _, u := range users {
		exportUserIDs = append(exportUserIDs, u.ID)
	}
	exportPoints := sumPointsByUser(db, exportUserIDs)

	w := csv.NewWriter(c.Writer)
	defer w.Flush()
	w.Write([]string{"nickname", "username", "phone", "level", "points", "registered_at", "last_active", "status"})
	for _, u := range users {
		s := userSummary(u, exportLevelNames, exportPoints[u.ID])
		w.Write([]string{
			fmt.Sprintf("%v", s["nickname"]),
			fmt.Sprintf("%v", s["username"]),
			fmt.Sprintf("%v", s["phone"]),
			fmt.Sprintf("%v", s["level"]),
			fmt.Sprintf("%v", s["points"]),
			fmt.Sprintf("%v", s["registered_at"]),
			fmt.Sprintf("%v", s["last_active"]),
			fmt.Sprintf("%v", s["status"]),
		})
	}
}

// sumPointsByUser 批量聚合用户乐币余额（未过期批次 remaining 之和，#1983）。
func sumPointsByUser(db *gorm.DB, userIDs []string) map[string]models.Cents {
	out := make(map[string]models.Cents, len(userIDs))
	if len(userIDs) == 0 {
		return out
	}
	var rows []struct {
		UserID string
		Total  int64
	}
	db.Model(&models.PointBatch{}).
		Where("user_id IN ? AND remaining_cents > 0 AND (expires_at IS NULL OR expires_at >= ?)", userIDs, time.Now()).
		Select("user_id, COALESCE(SUM(remaining_cents), 0) AS total").
		Group("user_id").Scan(&rows)
	for _, r := range rows {
		out[r.UserID] = models.Cents(r.Total)
	}
	return out
}

func userSummary(u models.User, levelNames map[int]string, points models.Cents) gin.H {
	levelName := ""
	if u.MembershipLevelID != nil {
		levelName = levelNames[*u.MembershipLevelID]
	}
	return gin.H{
		"id":                  u.ID,
		"nickname":            u.Nickname,
		"username":            u.Username,
		"phone":               u.Phone,
		"level":               levelName,
		"membership_level_id": u.MembershipLevelID,
		"points":              points,
		"registered_at":       u.CreatedAt,
		"last_active":         u.UpdatedAt,
		"status":              u.Status,
	}
}

func userDetail(u models.User, db *gorm.DB) gin.H {
	levelNames := make(map[int]string)
	if u.MembershipLevelID != nil {
		var lv models.MembershipLevel
		if err := db.Where("id = ?", *u.MembershipLevelID).First(&lv).Error; err == nil {
			levelNames[*u.MembershipLevelID] = lv.Name
		}
	}
	points, _ := services.GetUserPointsBalance(db, u.ID)
	s := userSummary(u, levelNames, points)
	s["name"] = u.Name
	s["email"] = u.Email
	s["nickname"] = u.Nickname
	s["is_shadow"] = u.IsShadow
	s["total_spending"] = u.TotalSpending
	s["role"] = u.Role
	s["tenant_id"] = u.TenantID
	s["org_id"] = u.OrgID
	s["created_at"] = u.CreatedAt
	s["id_photo_front"] = resolveStorageKey(db.Statement.Context, u.IdPhotoFront)
	s["id_photo_back"] = resolveStorageKey(db.Statement.Context, u.IdPhotoBack)
	s["id_photo_other"] = resolveStorageKey(db.Statement.Context, u.IdPhotoOther)
	s["id_photo_other_type"] = u.IdPhotoOtherType
	// #1810: 实名核身区块字段（模块 1 身份证信息 + 模块 2 人脸信息）。
	s["real_name"] = u.RealName
	s["id_card_no"] = u.IdCardNo
	s["id_card_expire"] = u.IdCardExpire
	s["id_card_authority"] = u.IdCardAuthority
	s["id_card_address"] = u.IdCardAddress
	s["face_verified"] = u.FaceVerified
	s["face_verify_method"] = u.FaceVerifyMethod
	s["face_verified_at"] = u.FaceVerifiedAt
	s["id_verify_status"] = deriveIdVerifyStatus(db, &u)
	// #2108: 介绍信（URL 化，与证件照同口径）；人员类型（#2064 staffExists 口径
	// ——任一成员身份=员工），供前端隐藏顾客专属资料区块。
	s["intro_letter_url"] = resolveStorageKey(db.Statement.Context, u.IntroLetterURL)
	s["personnel_type"] = isStaffPerson(db, u.ID)
	return s
}

// isStaffPerson 复用 #2064 List 的员工判定（site_members/merchant_members/
// technician_profiles 任一成员身份），供 Get 详情与前端区块门控。
//
// #2747：商户行只认直属角色（与列表同一白名单），影子角色落 customer。
func isStaffPerson(db *gorm.DB, userID string) string {
	var isStaff bool
	if err := db.Raw("SELECT EXISTS (SELECT 1 FROM site_members sm WHERE sm.user_id = ?)"+
		" OR EXISTS (SELECT 1 FROM merchant_members mm WHERE mm.user_id = ?"+
		" AND LOWER(mm.role) IN ("+directMerchantRoleSQLList()+"))"+
		" OR EXISTS (SELECT 1 FROM technician_profiles tp WHERE tp.user_id = ?)",
		userID, userID, userID).Scan(&isStaff).Error; err != nil {
		// #2108 审计观察：判定失败不得静默按 customer 处理——至少留痕（保守回落 false）
		log.Printf("[UserManagement] personnel type check failed for %s: %v", userID, err)
	}
	if isStaff {
		return "staff"
	}
	return "customer"
}

// directMerchantRoleSQLList 把 services.DirectMerchantRoles() 渲染成 SQL 字面量列表
// （#2747）：账户管理的员工判定要与人员管理共用同一份白名单，避免两处内联漂移。
//
// 角色码来自编译期常量，不含用户输入；仍做单引号转义以防未来扩面引入拼接。
func directMerchantRoleSQLList() string {
	roles := services.DirectMerchantRoles()
	quoted := make([]string, 0, len(roles))
	for _, role := range roles {
		quoted = append(quoted, "'"+strings.ReplaceAll(role, "'", "''")+"'")
	}
	return strings.Join(quoted, ",")
}

// resolveStorageKey converts a stored media storage key into an accessible URL.
func resolveStorageKey(ctx context.Context, key *string) string {
	return resolveMediaURL(ctx, key)
}

var _ = middleware.GetTenantID

// GrantPoints adds a manual points batch (admin gift) for a user (#1982).
// POST /admin/user-management/:id/points-grant
// Body: {amount: <元>, reason: <必填>}
// 加赠进入 point_batches 台账（source=manual），受统一有效期政策约束；
// 操作人/原因写入 points_transactions 留痕。批次 SUM 为余额唯一真源（#1983）。
// MarkDeleted handles POST /admin/user-management/:id/mark-deleted
// (#2028 Step 4 / #2025 D4). 解除全部关联 + 标记；用户记录保留、可重新加回。
// IAM 为权威：beaconiam DeactivateUser（status→inactive + 停用全部 relation + 吊销 token）。
func (h *UserManagementHandler) MarkDeleted(c *gin.Context) {
	db := h.platformDB(c)
	var user models.User
	if err := db.Where("id = ?", c.Param("id")).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}
	if user.IAMSub == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "该用户未与 IAM 同步，无法标记删除"})
		return
	}
	// #3275 D-3/D4：账号停用前**先**回收全部租户的维修师能力。
	// 失败方向必须落在「能力已撤、账号仍活」（最小权限），不得落在「账号已停、fn 残留」。
	if _, err := revokeTechnicianCapability(c.Request.Context(), db, technicianRevoke{
		UserID: user.ID,
		Source: techRevokeSourceAccountDisable,
	}); err != nil {
		log.Printf("[MarkDeleted] revoke technician capability failed user=%s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除维修师能力失败，请稍后重试"})
		return
	}
	if err := services.NewIAMClient().DeleteUser(user.IAMSub); err != nil {
		// #2497：detail 只进日志（单一来源，避免同一次失败打两遍）。
		log.Printf("[MarkDeleted] IAM deactivate failed user=%s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "标记删除失败，请稍后再试"})
		return
	}
	// 本地缓存同步（IAM 为权威）：标记 + 解除组织关联
	db.Model(&models.User{}).Where("id = ?", user.ID).Update("status", "inactive")
	db.Where("user_id = ?", user.ID).Delete(&models.SiteMember{})
	db.Where("user_id = ?", user.ID).Delete(&models.MerchantMember{})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"user_id": user.ID, "status": "inactive"}})
}

func (h *UserManagementHandler) GrantPoints(c *gin.Context) {
	var req struct {
		Amount float64 `json:"amount"` // yuan
		Reason string  `json:"reason"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	req.Reason = strings.TrimSpace(req.Reason)
	if req.Reason == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写赠送原因"})
		return
	}
	amountCents := models.FromYuan(req.Amount)
	if amountCents <= 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "赠送金额必须大于 0"})
		return
	}

	db := h.platformDB(c)
	var user models.User
	if err := db.Where("id = ?", c.Param("id")).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	operator := middleware.GetUserID(c.Request.Context())
	// #1982 audit fix: truncate by runes, not bytes. PostgreSQL varchar(64)
	// counts characters; byte-slicing multibyte text (Chinese) splits a rune
	// → invalid UTF-8 → SQLSTATE 22021. Full reason is kept in the ledger
	// description (varchar 500); source_ref only carries the short note.
	sourceRefRunes := []rune(req.Reason)
	if len(sourceRefRunes) > 64 {
		sourceRefRunes = sourceRefRunes[:64]
	}
	sourceRef := string(sourceRefRunes)

	var batch *models.PointBatch
	var balance models.Cents
	err := db.Transaction(func(tx *gorm.DB) error {
		b, berr := services.CreatePointsBatch(tx, user.ID, services.PointBatchSourceManual, sourceRef, amountCents)
		if berr != nil {
			return berr
		}
		batch = b
		bal, berr := services.GetUserPointsBalance(tx, user.ID)
		if berr != nil {
			return berr
		}
		balance = bal
		return tx.Create(&models.PointsTransaction{
			ID:                uuid.New().String(),
			UserID:            user.ID,
			TenantID:          user.TenantID,
			Type:              "manual_grant",
			Amount:            amountCents,
			BalanceAfterPromo: float64(bal),
			Description:       fmt.Sprintf("管理员加赠乐币: %s（操作人: %s）", req.Reason, operator),
			CreatedAt:         time.Now(),
		}).Error
	})
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to grant points: " + err.Error()})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"batch_id":     batch.ID,
		"amount_cents": amountCents,
		"expires_at":   batch.ExpiresAt,
		"balance":      balance,
	}})
}
