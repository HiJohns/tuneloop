package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"strings"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// #1974 T1 师傅档案（直属商户，2026-09-18 设计变更）：
// 管理端 CRUD（PC）+ 顾客侧列表/详情（RS-API-1/8）+ 活跃会话计数（RS-API-9）。

type TechnicianProfileHandler struct{}

// writeTechProfileAudit #2059: 档案变更审计留痕。
// fire-and-forget：写入失败仅记日志，**不阻断业务主流程**（对齐 face_review/smtp_config 既有容错口径）。
func writeTechProfileAudit(ctx context.Context, db *gorm.DB, action, resourceID string, details map[string]interface{}) {
	// #2062: 收敛到统一 writeAuditLog（jsonb 合法 JSON 保证 + 容错口径单点维护）
	writeAuditLog(db, middleware.GetTenantID(ctx), middleware.GetUserID(ctx),
		action, "technician_profile", resourceID, details)
}

func NewTechnicianProfileHandler() *TechnicianProfileHandler { return &TechnicianProfileHandler{} }

type technicianExperience struct {
	Craft string `json:"craft"`
	Years int    `json:"years"`
}

func marshalExperience(exp []technicianExperience) string {
	if exp == nil {
		return "[]"
	}
	b, err := json.Marshal(exp)
	if err != nil {
		return "[]"
	}
	return string(b)
}

func technicianNameByUserID(ctx context.Context, db *gorm.DB, tenantID, userID string) string {
	if strings.TrimSpace(userID) == "" {
		return ""
	}
	names := loadDisplayNamesByIDsForTenant(ctx, db, tenantID, displayAudience(ctx), []string{userID})
	if name := names[userID]; name != "" {
		return name
	}
	// #3302 D5：解析失败/缺失时回退个人姓名（不返回空串）。
	var u models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Select("id, name").Where("id = ?", userID).First(&u).Error; err == nil {
		return strings.TrimSpace(u.Name)
	}
	return ""
}

// technicianDisplayNames 批量解析技师展示名（按受众；每租户一次 LoadTenantNicknames）。
func technicianDisplayNames(ctx context.Context, db *gorm.DB, rows []models.TechnicianProfile) map[string]string {
	out := make(map[string]string, len(rows))
	if len(rows) == 0 {
		return out
	}
	ids := make([]string, 0, len(rows))
	tenantByUser := map[string]string{}
	for _, p := range rows {
		if p.UserID == "" {
			continue
		}
		if _, ok := tenantByUser[p.UserID]; !ok {
			ids = append(ids, p.UserID)
			tenantByUser[p.UserID] = p.TenantID
		}
	}
	if len(ids) == 0 {
		return out
	}
	var users []models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).
		Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
		Where("id IN ?", ids).Find(&users).Error; err != nil {
		log.Printf("[TechnicianProfile] WARN: load users for display_name failed: %v", err)
		// #3302 D5：显式 WARN 后回退个人姓名查询，不得让 name 变空串。
		if ferr := db.WithContext(database.IdentityCtx(ctx)).
			Select("id, name").Where("id IN ?", ids).Find(&users).Error; ferr != nil {
			log.Printf("[TechnicianProfile] WARN: fallback personal names failed: %v", ferr)
			return out
		}
		for _, u := range users {
			out[u.ID] = strings.TrimSpace(u.Name)
		}
		return out
	}
	groups := map[string][]models.User{}
	for _, u := range users {
		tid := tenantByUser[u.ID]
		if isNilAttribution(tid) {
			tid = displayTenantIDFor(ctx, u.TenantID)
		}
		if isNilAttribution(tid) {
			tid = ""
		}
		groups[tid] = append(groups[tid], u)
	}
	for tid, group := range groups {
		resolved := loadDisplayNames(ctx, db, tid, displayAudience(ctx), group)
		for _, u := range group {
			name := resolved[u.ID]
			if strings.TrimSpace(name) == "" {
				name = strings.TrimSpace(u.Name)
			}
			out[u.ID] = name
		}
	}
	return out
}

// technicianThumbURL 由原图 URL 推导缩略图 URL（#2049，`{base}_thumb.jpg`）。
// 仅**本管线**命名的 `technician_{id}.webp` 才有 `_thumb.jpg` 变体；存量旧 `/upload` 键
// （`{UnixNano}_{hex}.webp`）没有缩略图 → 返回 ""（前端回退原图，避免裂图）。
// 空 / 无扩展名 / 非 technician_ 前缀 → ""。
func technicianThumbURL(photo string) string {
	if photo == "" {
		return ""
	}
	base := photo
	if slash := strings.LastIndex(photo, "/"); slash >= 0 {
		base = photo[slash+1:]
	}
	if !strings.HasPrefix(base, "technician_") {
		return ""
	}
	dot := strings.LastIndex(photo, ".")
	if dot < 0 {
		return ""
	}
	return photo[:dot] + "_thumb.jpg"
}

// technicianProfileScope #3123：档案读端点的归属范围解析（商户级）。
// 与 List 的 #2247 / #2379 口径一致，抽成共享函数供 List 与 Options 复用：
//   - tenant 为空 → (nil, false)，调用方回 40300；
//   - 归属锚 = 商户 org（merchantConfigDB + resolveOperatorMerchant2247）；
//   - 未解析到商户时回退 tenant 过滤。
func technicianProfileScope(c *gin.Context) (*gorm.DB, bool) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tid := middleware.GetTenantID(ctx)
	if tid == "" {
		return nil, false
	}
	opOrg := middleware.GetOrgID(ctx)
	// #2379（同 #2367）：org 分支不能被自动 tenant scope 追加恒假过滤；仅本次解析放宽。
	merchant, hasMerchant := resolveOperatorMerchant2247(merchantConfigDB(ctx), opOrg, tid)
	query := db.Model(&models.TechnicianProfile{})
	if hasMerchant {
		query = query.Where("tenant_id IN ?", merchantScopeIDs2247(db, merchant))
	} else {
		query = query.Where("tenant_id = ?", tid)
	}
	return query, true
}

// List GET /api/technician-profiles（管理端，租户范围）
func (h *TechnicianProfileHandler) List(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	query, ok := technicianProfileScope(c)
	if !ok {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
		return
	}
	if st := c.Query("status"); st != "" {
		query = query.Where("status = ?", st)
	}
	// #2393：可选 user_id 过滤（成员详情按 user_id 读取历史档案，1:1）。
	// UUID 非法 → 400/40002；不改变商户/租户范围解析。
	if raw := strings.TrimSpace(c.Query("user_id")); raw != "" {
		uid, err := uuid.Parse(raw)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "无效的用户 ID"})
			return
		}
		query = query.Where("user_id = ?", uid)
	}
	// #2169: 服务端分页 + total
	var total int64
	query.Count(&total)
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	var rows []models.TechnicianProfile
	if err := query.Order("created_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list technician profiles"})
		return
	}
	displayNames := technicianDisplayNames(ctx, db, rows)
	list := make([]gin.H, 0, len(rows))
	for _, p := range rows {
		list = append(list, gin.H{
			"id": p.ID, "user_id": p.UserID, "tenant_id": p.TenantID,
			"name":  displayNames[p.UserID],
			"photo": p.Photo, "photo_thumb": technicianThumbURL(p.Photo), "bio": p.Bio, "experience": p.Experience,
			"status": p.Status, "created_at": p.CreatedAt, "updated_at": p.UpdatedAt,
		})
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list, "total": total, "page": page, "page_size": pageSize}})
}

// Options GET /api/technician-options（#3123 窄读选项端点）
//
// 用途：#2229 网点管理员在「待报价」行转派维修单时的目标师傅下拉。转派是**维修操作**
// （守卫 `repair:read`），不是「维修师档案管理」（`member:invite`），因此档案端点收紧后
// 必须有一条只读窄字段的替代路径，否则下拉会变空（RS-15 回归）。
//
// 契约（docs/spec/api/api.md §1.5.5）：
//   - query `status` 缺省 `active`，仅接受 `active`/`inactive`（其它 → 400/40002）；
//   - 归属范围与 List 完全一致（technicianProfileScope）；
//   - 每行投影**恰好** `{id, name}`：`id` = users.id（与 List 的 `user_id`、
//     `PublicList.technician_id`、`repairServices.Reassign` 的 id 口径一致）；
//     不得回吐 photo/bio/experience/tenant_id/user_id。
func (h *TechnicianProfileHandler) Options(c *gin.Context) {
	query, ok := technicianProfileScope(c)
	if !ok {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
		return
	}
	status := c.DefaultQuery("status", "active")
	if status != "active" && status != "inactive" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "状态只能设置为启用或停用"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	var rows []models.TechnicianProfile
	if err := query.Where("status = ?", status).Order("created_at ASC").Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list technician options"})
		return
	}
	displayNames := technicianDisplayNames(ctx, db, rows)
	list := make([]gin.H, 0, len(rows))
	for _, p := range rows {
		list = append(list, gin.H{"id": p.UserID, "name": displayNames[p.UserID]})
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list, "total": len(list)}})
}

// grantTechnicianCapabilityByToken 追加技师能力，并返回「本次是否新增」。
//
// 先读后写：`added` 是**失败补偿的边界**（#3258 audit R1 L1）——只有本次真正新增的
// 能力才可以在本地落库失败时被回收；用户此前已具备该能力（跨路径预置）时回收会
// 误删。读失败 → fail-closed 返回错误，不开始写入（否则无法判断补偿边界）。
func grantTechnicianCapabilityByToken(token, iamSub, orgID string) (bool, error) {
	had, err := services.HasFunctionalRole(iamSub, orgID, services.RoleRepairTechnician)
	if err != nil {
		return false, err
	}
	if err := services.AssignFunctionalRolesWithToken(token, iamSub, orgID, []string{services.RoleRepairTechnician}); err != nil {
		return false, err
	}
	return !had, nil
}

// compensateTechnicianStatusWrite 反向补偿 SetStatus 已成功执行的 IAM 能力写入。
//
// 两条方向（#3258 D-3 第三条失败语义 / audit Round 2 Bug 1）：
//   - 目标 `inactive`（已回收能力）→ 恢复追加；
//   - 目标 `active`（已追加能力）→ 恢复回收。
//
// hadCapability 是写入前 `HasFunctionalRole` 的读取结果，也是**补偿边界**：本次写入
// 没有改变能力集合时（此前已具备 → active 追加是合并 no-op；此前不具备 → inactive
// 删除是幂等 no-op）既不需要也不得补偿，否则会改掉用户原本的能力状态。
//
// 返回 nil 表示补偿成功或不需补偿；非 nil 表示补偿失败 —— 调用方必须按 CRITICAL
// 记录并仍返回 500（禁止静默吞错）。
func compensateTechnicianStatusWrite(token, iamSub, orgID, targetStatus string, hadCapability bool) error {
	if targetStatus == "inactive" {
		if !hadCapability {
			return nil
		}
		return services.AssignFunctionalRolesWithToken(token, iamSub, orgID, []string{services.RoleRepairTechnician})
	}
	if hadCapability {
		return nil
	}
	return services.RemoveFunctionalRoleWithToken(token, iamSub, orgID, services.RoleRepairTechnician)
}

// grantTechnicianCapabilityByService 同 grantTechnicianCapabilityByToken，但走服务身份
// （邀请接受链路：受邀人本人 token 无 AssignRoles 权限，见 beaconiam#526）。
func grantTechnicianCapabilityByService(iamSub, orgID string) (bool, error) {
	had, err := services.HasFunctionalRole(iamSub, orgID, services.RoleRepairTechnician)
	if err != nil {
		return false, err
	}
	if err := services.AssignFunctionalRoles(iamSub, orgID, []string{services.RoleRepairTechnician}); err != nil {
		return false, err
	}
	return !had, nil
}

// Create POST /api/technician-profiles（管理端）
func (h *TechnicianProfileHandler) Create(c *gin.Context) {
	var body struct {
		UserID     string                 `json:"user_id" binding:"required"`
		Photo      string                 `json:"photo"`
		Bio        string                 `json:"bio"`
		Experience []technicianExperience `json:"experience"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tid := middleware.GetTenantID(ctx)
	if tid == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
		return
	}
	// #2247：按 id 载入（归属由商户范围判定），并校验账号可用
	idb := db.WithContext(database.IdentityCtx(ctx))
	var u models.User
	if err := idb.Where("id = ?", body.UserID).First(&u).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "user not found"})
		return
	}
	if u.Status != "active" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "该用户账号不可用（未激活/已删除），不能关联为维修师"})
		return
	}
	opOrg := middleware.GetOrgID(ctx)
	merchant, hasMerchant := resolveOperatorMerchant2247(idb, opOrg, tid)
	profileTenant := tid
	if hasMerchant {
		profileTenant = merchant.OrgID
	}
	// #3656 Rev3：维修师是商户级角色——目标 org 为网点域时，在调用 IAM 之前拒绝。
	if isSiteDomain, err := services.IsSiteDomainOrg(idb, profileTenant); err != nil {
		log.Printf("[TechnicianProfile.Create] site-domain check failed org=%s: %v", profileTenant, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "校验维修师归属失败，请稍后重试"})
		return
	} else if isSiteDomain {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}
	// #3233 W4：跨商户身份禁止（唯一谓词）。必须早于「user is not in this merchant」：
	// 后者只看 users 单行缓存，缓存仍指向他商户时会把跨商户授予错报成 400 而不是
	// 409；命中即 409 + 40904，且不写 IAM 能力、不落 technician_profiles。
	if rejectCrossMerchantIdentity(c, db, profileTenant, body.UserID) {
		return
	}
	if hasMerchant {
		if u.TenantID != merchant.OrgID && u.OrgID != merchant.OrgID {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "user is not in this merchant"})
			return
		}
	}
	var cnt int64
	db.Model(&models.TechnicianProfile{}).Where("user_id = ? AND tenant_id = ?", body.UserID, profileTenant).Count(&cnt)
	if cnt > 0 {
		// #2729：重复关联是「改成其他人即可重试」的业务冲突，文案必须是**具体中文原因**。
		// 旧实现回英文 `technician profile already exists` → 前端 L3 落通用
		// 「数据冲突，请刷新后重试」（错误建议刷新，遮蔽真实原因）。HTTP/code 基线不变。
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该员工已是本商户的维修师，请选择其他人"})
		return
	}
	// #3258 D-2：先写 IAM 功能角色（调用者是持 member:invite 的商户管理员，token 满足
	// beaconiam AssignRoles 的 OWNER/ADMIN 要求），再落本地档案 —— 顺序不可交换：
	// 先落本地会出现「本地有档案、IAM 无能力」的半态（技师工作台/跨网点接手不生效）。
	// 本地写失败 → 反向补偿**本次新增**的能力，不留半态（audit R1 L1：已具备则不回收）。
	callerToken := services.ExtractUserToken(c)
	addedCapability, err := grantTechnicianCapabilityByToken(callerToken, u.IAMSub, profileTenant)
	if err != nil {
		log.Printf("[TechnicianProfile.Create] assign functional role failed user=%s org=%s: %v", u.IAMSub, profileTenant, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "授予维修师权限失败，请稍后重试"})
		return
	}
	p := models.TechnicianProfile{
		ID: uuid.New().String(), UserID: body.UserID, TenantID: profileTenant,
		Photo: body.Photo, Bio: body.Bio,
		Experience: marshalExperience(body.Experience), Status: "active",
	}
	if err := db.Create(&p).Error; err != nil {
		log.Printf("[TechnicianProfile.Create] failed: %v", err)
		if addedCapability {
			if rbErr := services.RemoveFunctionalRoleWithToken(callerToken, u.IAMSub, profileTenant, services.RoleRepairTechnician); rbErr != nil {
				log.Printf("[TechnicianProfile.Create] rollback functional role failed user=%s: %v", u.IAMSub, rbErr)
			}
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create technician profile"})
		return
	}
	writeTechProfileAudit(ctx, db, "create_technician_profile", p.ID, map[string]interface{}{"event": "create", "name": u.Name})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": p.ID}})
}

// Update PUT /api/technician-profiles/:id（管理端）
func (h *TechnicianProfileHandler) Update(c *gin.Context) {
	var body struct {
		Photo      *string                `json:"photo"`
		Bio        *string                `json:"bio"`
		Experience []technicianExperience `json:"experience"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tid := middleware.GetTenantID(ctx)
	var p models.TechnicianProfile
	scope := []string{tid}
	if oid := middleware.GetOrgID(c.Request.Context()); oid != "" && oid != tid {
		scope = append(scope, oid)
	}
	if err := db.Where("id = ? AND tenant_id IN ?", c.Param("id"), scope).First(&p).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "technician profile not found"})
		return
	}
	updates := map[string]interface{}{"updated_at": db.NowFunc()}
	if body.Photo != nil {
		updates["photo"] = *body.Photo
	}
	if body.Bio != nil {
		updates["bio"] = *body.Bio
	}
	if body.Experience != nil {
		updates["experience"] = marshalExperience(body.Experience)
	}
	if err := db.Model(&models.TechnicianProfile{}).Where("id = ?", p.ID).Updates(updates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update technician profile"})
		return
	}
	changed := make([]string, 0, 3)
	if body.Photo != nil {
		changed = append(changed, "photo")
	}
	if body.Bio != nil {
		changed = append(changed, "bio")
	}
	if body.Experience != nil {
		changed = append(changed, "experience")
	}
	writeTechProfileAudit(ctx, db, "update_technician_profile", p.ID, map[string]interface{}{"event": "update", "changed": changed})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "updated"})
}

// SetStatus PUT /api/technician-profiles/:id/status（管理端）
func (h *TechnicianProfileHandler) SetStatus(c *gin.Context) {
	var body struct {
		Status string `json:"status" binding:"required"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if body.Status != "active" && body.Status != "inactive" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "状态只能设置为启用或停用"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tid := middleware.GetTenantID(ctx)
	var p models.TechnicianProfile
	scope := []string{tid}
	if oid := middleware.GetOrgID(c.Request.Context()); oid != "" && oid != tid {
		scope = append(scope, oid)
	}
	if err := db.Where("id = ? AND tenant_id IN ?", c.Param("id"), scope).First(&p).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "technician profile not found"})
		return
	}
	// #3656 Rev3：active 分支写入 repair_technician 之前校验目标为商户 org（非网点域），
	// 且必须在任何 IAM 调用之前拒绝；inactive 回收路径不受影响。
	if body.Status == "active" {
		siteDB := db.WithContext(database.IdentityCtx(ctx))
		if isSiteDomain, err := services.IsSiteDomainOrg(siteDB, p.TenantID); err != nil {
			log.Printf("[TechnicianProfile.SetStatus] site-domain check failed org=%s: %v", p.TenantID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "校验维修师归属失败，请稍后重试"})
			return
		} else if isSiteDomain {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
			return
		}
	}
	// #3258 D-3：停用/启用必须与 IAM 能力双向同步，且**先 IAM、后本地**：
	//   - inactive → 回收 repair_technician（保留 merchant_staff 等其它能力）；
	//   - active   → 追加 repair_technician（合并语义，不覆盖既有能力）；
	//   - IAM 失败 → 本地 status 不更新（fail-closed），否则会出现「本地停用、IAM 仍有能力」
	//     或「本地启用、IAM 无能力」的半态。
	var targetUser models.User
	// #3258 D-3：按 id 载入目标账号必须走身份句柄 —— 停用技师在镜像收敛后
	// 可能已无 membership 归属（tenant/org 归零），带自动 tenant scope 的查询会查不到行，
	// 导致「停用一次后无法再启用」。profile 行本身已在上面按租户范围校验过。
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("id = ?", p.UserID).First(&targetUser).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加载维修师账号失败，请稍后重试"})
		return
	}
	if targetUser.IAMSub == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "维修师账号尚未同步到 IAM，请稍后重试"})
		return
	}
	callerToken := services.ExtractUserToken(c)
	// #3258 D-3（audit Round 2 Bug 1）：写入前先读「目标能力此前是否已具备」——
	// 这是**失败补偿的边界**（与 Create / bindInvitee 同构）。读失败 → fail-closed，
	// 不开始写入（否则本地失败时无法判断该不该反向补偿）。
	hadCapability, err := services.HasFunctionalRole(targetUser.IAMSub, p.TenantID, services.RoleRepairTechnician)
	if err != nil {
		log.Printf("[TechnicianProfile.SetStatus] read functional role failed user=%s org=%s: %v", targetUser.IAMSub, p.TenantID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取维修师权限失败，请稍后重试"})
		return
	}
	if body.Status == "inactive" {
		if err := services.RemoveFunctionalRoleWithToken(callerToken, targetUser.IAMSub, p.TenantID, services.RoleRepairTechnician); err != nil {
			log.Printf("[TechnicianProfile.SetStatus] remove functional role failed user=%s org=%s: %v", targetUser.IAMSub, p.TenantID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "停用维修师失败，请稍后重试"})
			return
		}
	} else {
		if err := services.AssignFunctionalRolesWithToken(callerToken, targetUser.IAMSub, p.TenantID, []string{services.RoleRepairTechnician}); err != nil {
			log.Printf("[TechnicianProfile.SetStatus] assign functional role failed user=%s org=%s: %v", targetUser.IAMSub, p.TenantID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "启用维修师失败，请稍后重试"})
			return
		}
	}
	// #3258 D-6 + #3343：本地状态与 `users.role` 派生在同一事务内收敛（`reconcileUserCache`），
	// 避免「档案停用但仍派生为技师」的窗口（停用技师不得再被派单）。
	// `users.roles` 的唯一 owner 是 `services.DeriveRoles`，本链路刻意不写该列，
	// 它在下一次派生（登录/角色变更）时收敛（#2647/#2657）。
	if err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.TechnicianProfile{}).Where("id = ?", p.ID).
			Updates(map[string]interface{}{"status": body.Status, "updated_at": tx.NowFunc()}).Error; err != nil {
			return err
		}
		return reconcileUserCache(tx, p.UserID)
	}); err != nil {
		log.Printf("[TechnicianProfile.SetStatus] local update failed profile=%s: %v", p.ID, err)
		// #3258 D-3 第三条失败语义（audit Round 2 Bug 1）：本地写失败 → 反向补偿本次
		// 已执行的 IAM 变更并返回 500，不留「本地未变、IAM 已变」的半态（与
		// Create / bindInvitee 三条链路一致）。补偿失败必须 CRITICAL 显式记录。
		if compErr := compensateTechnicianStatusWrite(callerToken, targetUser.IAMSub, p.TenantID, body.Status, hadCapability); compErr != nil {
			log.Printf("CRITICAL: [TechnicianProfile.SetStatus] IAM compensation failed user=%s org=%s status=%s: %v", targetUser.IAMSub, p.TenantID, body.Status, compErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "本地状态更新失败且 IAM 回滚失败，请联系管理员"})
			return
		}
		log.Printf("[TechnicianProfile.SetStatus] IAM compensation ok user=%s org=%s status=%s had_capability=%t", targetUser.IAMSub, p.TenantID, body.Status, hadCapability)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "本地状态更新失败，已回滚 IAM 能力，请稍后重试"})
		return
	}
	writeTechProfileAudit(ctx, db, "set_technician_profile_status", p.ID, map[string]interface{}{"event": "set_status", "status": body.Status})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": p.ID, "status": body.Status}})
}

// UploadPhoto POST /api/technician-profiles/:id/photo（管理端，#2049）
// 师傅照片走统一媒体管线（docs/topics/media/media_directory.md）：
//   - 原图 → technician_{profileID}.webp（≤800，WebP，详情/大图用）
//   - 缩略图 → technician_{profileID}_thumb.jpg（128，列表用）
//
// 两者登记 media_assets（source_type=technician）；photo 字段存原图 URL。
func (h *TechnicianProfileHandler) UploadPhoto(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tid := middleware.GetTenantID(ctx)
	if tid == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
		return
	}
	var p models.TechnicianProfile
	scope := []string{tid}
	if oid := middleware.GetOrgID(c.Request.Context()); oid != "" && oid != tid {
		scope = append(scope, oid)
	}
	if err := db.Where("id = ? AND tenant_id IN ?", c.Param("id"), scope).First(&p).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "technician profile not found"})
		return
	}
	file, _, err := c.Request.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "file required"})
		return
	}
	defer file.Close()
	fileData, err := io.ReadAll(file)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to read file"})
		return
	}
	displayData, err := services.GenerateThumbnailWebP(fileData, 800, 800)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to process image"})
		return
	}
	thumbData, err := services.GenerateThumbnail(fileData, 128)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to process thumbnail"})
		return
	}
	storage := services.NewMediaStorage()
	displayKey := "technician_" + p.ID + ".webp"
	thumbKey := "technician_" + p.ID + "_thumb.jpg"
	if err := storage.Upload(ctx, displayKey, bytes.NewReader(displayData), "image/webp"); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to upload photo"})
		return
	}
	if err := storage.Upload(ctx, thumbKey, bytes.NewReader(thumbData), "image/jpeg"); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to upload thumbnail"})
		return
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, displayKey, services.SourceTypeTechnician, p.ID, int64(len(displayData)), "image"); err != nil {
		log.Printf("[MediaRegistry] register technician photo %s failed: %v", displayKey, err)
	}
	if err := registry.RegisterAsset(ctx, thumbKey, services.SourceTypeTechnician, p.ID, int64(len(thumbData)), "image"); err != nil {
		log.Printf("[MediaRegistry] register technician thumb %s failed: %v", thumbKey, err)
	}
	photoURL := "/uploads/media/" + displayKey
	if err := db.Model(&models.TechnicianProfile{}).Where("id = ?", p.ID).
		Updates(map[string]interface{}{"photo": photoURL, "updated_at": db.NowFunc()}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save photo"})
		return
	}
	writeTechProfileAudit(ctx, db, "upload_technician_profile_photo", p.ID, map[string]interface{}{"event": "upload_photo", "photo": displayKey})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"photo": photoURL,
		"thumb": "/uploads/media/" + thumbKey,
	}})
}

// PublicList GET /api/common/repair-technicians（RS-API-1 重写，顾客上下文）
// 数据源 = technician_profiles(status='active')（**直属商户，去 site 维度**）；
// 顾客 JWT 无 tid/oid → 不按 JWT 过滤（公共口径，同 /common/sites/nearby）。
func (h *TechnicianProfileHandler) PublicList(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	var rows []models.TechnicianProfile
	// #2228（Q7）：仅暴露**已激活用户**的师傅档案——邀请预建（status=init）的维修师
	// 在接受/激活前不得出现在顾客侧列表。
	if err := db.Joins("JOIN users ON users.id = technician_profiles.user_id").
		Where("technician_profiles.status = ? AND users.status = ?", "active", "active").
		Order("technician_profiles.created_at ASC").Find(&rows).Error; err != nil {
		log.Printf("[TechnicianProfile.PublicList] query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加载维修师傅列表失败"})
		return
	}
	// #2076: 批量取 users.avatar_url —— 档案照为空时回退头像（#2073 创建照片=头像），
	// 否则新建师傅在列表无图可显示。批量查询防 N+1。
	avatarByUser := map[string]string{}
	userIDs := make([]string, 0, len(rows))
	for _, p := range rows {
		userIDs = append(userIDs, p.UserID)
	}
	if len(userIDs) > 0 {
		var us []models.User
		db.Select("id, avatar_url").Where("id IN ?", userIDs).Find(&us)
		for _, u := range us {
			avatarByUser[u.ID] = u.AvatarURL
		}
	}
	publicNames := technicianDisplayNames(ctx, db, rows)
	list := make([]gin.H, 0, len(rows))
	for _, p := range rows {
		// 展示图：优先档案照，回退头像；缩略图仅对 technician_ 键有效（否则用展示图本身）
		photo := p.Photo
		thumb := technicianThumbURL(p.Photo)
		if photo == "" {
			photo = avatarByUser[p.UserID]
			thumb = photo // 头像无缩略图变体 → 原图当缩略图（Image 缩放显示）
		}
		list = append(list, gin.H{
			"technician_id": p.UserID, // 与 Create(锁定) / select-technician 口径一致（users.id）
			"name":          publicNames[p.UserID],
			"avatar":        photo,
			"avatar_thumb":  thumb,
			"bio":           p.Bio,
			"experience":    p.Experience,
			"tenant_id":     p.TenantID,
		})
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list, "total": len(list)}})
}

// PublicGet GET /api/common/repair-technicians/:id（RS-API-8，顾客上下文）
// :id = technician_id（users.id，与列表输出一致）
func (h *TechnicianProfileHandler) PublicGet(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	var p models.TechnicianProfile
	// #2228（Q7）：未激活（init/pending）用户等同不可见 → 404
	var cnt int64
	if err := db.Model(&models.User{}).Where("id = ? AND status = ?", c.Param("id"), "active").Count(&cnt).Error; err != nil || cnt == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到维修师傅"})
		return
	}
	if err := db.Where("user_id = ? AND status = ?", c.Param("id"), "active").First(&p).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到维修师傅"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"technician_id": p.UserID,
		"name":          technicianNameByUserID(ctx, db, p.TenantID, p.UserID),
		"avatar":        p.Photo,
		"avatar_thumb":  technicianThumbURL(p.Photo),
		"bio":           p.Bio,
		"experience":    p.Experience,
		"tenant_id":     p.TenantID,
	}})
}

// ActiveSessionCount GET /api/common/repair-technicians/active-session-count（RS-API-9）
// 师傅本人（JWT 必填）：technician_id=我 且 status != 'closed' 的服务单计数。
func (h *TechnicianProfileHandler) ActiveSessionCount(c *gin.Context) {
	ctx := c.Request.Context()
	sub := middleware.GetUserID(ctx)
	if sub == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "authentication required"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	me := localUserIDBySub(db, sub)
	if me == "" {
		me = sub
	}
	var count int64
	if err := db.Model(&models.RepairRequest{}).
		Where("type = ? AND technician_id = ? AND status <> ?", "service", me, models.RepairReqStatusClosed).
		Count(&count).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count sessions"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"count": count}})
}
