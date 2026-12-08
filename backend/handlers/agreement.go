package handlers

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// #3164：担保协议接口（模板管理 / 订单下载 / 签署件上传 / 审核）。
//
// 端点（唯一权威是 backend/main.go 的路由注册）：
//   GET    /api/admin/agreement-templates
//   POST   /api/admin/agreement-templates
//   POST   /api/admin/agreement-templates/:id/enable
//   POST   /api/admin/agreement-templates/:id/disable
//   GET    /api/admin/agreement-templates/:id/file
//   GET    /api/orders/:id/agreement
//   GET    /api/orders/:id/agreement/instance
//   GET    /api/orders/:id/agreement/signed
//   POST   /api/orders/:id/agreement/signed
//   GET    /api/agreements/pending-review
//   POST   /api/orders/:id/agreement/review
//
// 上传失败必须显式报错（400 + 40003 / 40002），禁止静默落库或返回 200。

const (
	agreementTemplateMaxBytes = 20 << 20 // 20MB
	agreementSignedMaxBytes   = 10 << 20 // 10MB

	agreementDocxMIME = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
)

// agreementScopeValues 是模板适用范围的可选值（D4）。
var agreementScopeValues = map[string]bool{
	"full":                        true,
	"reduced":                     true,
	"zero":                        true,
	models.AgreementScopeValueAll: true,
}

// agreementSignedMIMETypes 是签署件允许的 magic-byte 类型（不信扩展名，D5）。
var agreementSignedMIMETypes = map[string]string{
	"application/pdf": ".pdf",
	"image/jpeg":      ".jpg",
	"image/png":       ".png",
}

// ===== 列表 / 上传 / 启停 / 模板下载 =====

// ListAgreementTemplates GET /api/admin/agreement-templates
func ListAgreementTemplates(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var templates []models.AgreementTemplate
	if err := db.Order("scope_type ASC, scope_value ASC, version DESC").Find(&templates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询协议模板失败，请稍后重试"})
		return
	}
	list := make([]gin.H, 0, len(templates))
	for i := range templates {
		list = append(list, agreementTemplatePayload(&templates[i]))
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list, "total": len(list)}})
}

// CreateAgreementTemplate POST /api/admin/agreement-templates
//
// multipart：file（.docx）、scope_value（full|reduced|zero|all）、title。
// 落库为**未启用草稿**，版本在同 scope 内自增；校验失败显式 400。
func CreateAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	scopeValue := strings.TrimSpace(c.PostForm("scope_value"))
	title := strings.TrimSpace(c.PostForm("title"))
	if scopeValue == "" {
		scopeValue = models.AgreementScopeValueAll
	}
	if !agreementScopeValues[scopeValue] {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "适用范围无效（仅支持 full/reduced/zero/all）"})
		return
	}

	fileHeader, err := c.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请上传协议模板文件（.docx）"})
		return
	}
	if fileHeader.Size > agreementTemplateMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件超过 20MB 上限，请压缩后重试"})
		return
	}
	if !strings.EqualFold(path.Ext(fileHeader.Filename), ".docx") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板仅支持 .docx 格式，请将 .doc/.pdf 另存为 .docx 后上传"})
		return
	}
	src, err := fileHeader.Open()
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	defer src.Close()
	data, err := io.ReadAll(io.LimitReader(src, agreementTemplateMaxBytes+1))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	if len(data) > agreementTemplateMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件超过 20MB 上限，请压缩后重试"})
		return
	}
	tokens, err := services.ExtractAgreementTokens(data)
	if err != nil {
		// 非 zip / 缺 word/document.xml —— 显式拒绝，不落库（禁止静默接受坏模板）。
		// 注意：英文底层错误只作为 data.detail 透出，message 必须是中文可行动文案
		// （#2866 ASCII 表达式闸：禁止把 err.Error() 直接拼进 message）。
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "模板文件无效：必须是包含 word/document.xml 的 .docx 文件",
			"data":    gin.H{"detail": err.Error()},
		})
		return
	}
	missing := missingAgreementTokens(tokens)
	if len(missing) > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "模板缺少必需占位符：" + strings.Join(missing, "、"),
			"data":    gin.H{"missing_tokens": missing},
		})
		return
	}

	var maxVersion int
	db.Model(&models.AgreementTemplate{}).
		Where("scope_type = ? AND scope_value = ?", models.AgreementScopeTypeDepositTier, scopeValue).
		Select("COALESCE(MAX(version), 0)").Scan(&maxVersion)

	id := newAgreementID()
	storageKey := "agreement_template_" + id + ".docx"
	sha := sha256Hex(data)
	storage := services.NewMediaStorage()
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(data), agreementDocxMIME); err != nil {
		log.Printf("[Agreement] upload template storage failed: key=%s err=%v", storageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件保存失败，请稍后重试"})
		return
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementTemplate, id, int64(len(data)), "document"); err != nil {
		log.Printf("[Agreement] register template asset failed: key=%s err=%v", storageKey, err)
	}

	tokenSet, _ := json.Marshal(tokens)
	tokenSetStr := string(tokenSet)
	template := models.AgreementTemplate{
		ID:         id,
		ScopeType:  models.AgreementScopeTypeDepositTier,
		ScopeValue: scopeValue,
		Version:    maxVersion + 1,
		Title:      title,
		StorageKey: storageKey,
		FileName:   fileHeader.Filename,
		FileSize:   int64(len(data)),
		FileSHA256: sha,
		TokenSet:   &tokenSetStr,
		IsEnabled:  false,
		CreatedBy:  middleware.GetUserID(ctx),
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	if err := db.Create(&template).Error; err != nil {
		log.Printf("[Agreement] create template failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板保存失败，请稍后重试"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": agreementTemplatePayload(&template)})
}

// EnableAgreementTemplate POST /api/admin/agreement-templates/:id/enable
//
// 单事务：先停同 scope 的旧启用版本，再启用本版本（DB 部分唯一索引兜底）。
func EnableAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var template models.AgreementTemplate
	if err := db.Where("id = ?", c.Param("id")).First(&template).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "协议模板不存在"})
		return
	}
	if err := db.Transaction(func(tx *gorm.DB) error {
		now := time.Now()
		if err := tx.Model(&models.AgreementTemplate{}).
			Where("scope_type = ? AND scope_value = ? AND is_enabled = ? AND id <> ?",
				template.ScopeType, template.ScopeValue, true, template.ID).
			Updates(map[string]interface{}{"is_enabled": false, "disabled_at": now, "updated_at": now}).Error; err != nil {
			return err
		}
		return tx.Model(&models.AgreementTemplate{}).Where("id = ?", template.ID).
			Updates(map[string]interface{}{"is_enabled": true, "enabled_at": now, "disabled_at": nil, "updated_at": now}).Error
	}); err != nil {
		log.Printf("[Agreement] enable template failed: id=%s err=%v", template.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "启用协议模板失败，请稍后重试"})
		return
	}
	if err := db.Where("id = ?", template.ID).First(&template).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取协议模板失败，请稍后重试"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": agreementTemplatePayload(&template)})
}

// DisableAgreementTemplate POST /api/admin/agreement-templates/:id/disable
// 停用后历史版本只读可查（不删除行）。
func DisableAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var template models.AgreementTemplate
	if err := db.Where("id = ?", c.Param("id")).First(&template).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "协议模板不存在"})
		return
	}
	now := time.Now()
	if err := db.Model(&models.AgreementTemplate{}).Where("id = ?", template.ID).
		Updates(map[string]interface{}{"is_enabled": false, "disabled_at": now, "updated_at": now}).Error; err != nil {
		log.Printf("[Agreement] disable template failed: id=%s err=%v", template.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "停用协议模板失败，请稍后重试"})
		return
	}
	if err := db.Where("id = ?", template.ID).First(&template).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取协议模板失败，请稍后重试"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": agreementTemplatePayload(&template)})
}

// DownloadAgreementTemplate GET /api/admin/agreement-templates/:id/file
func DownloadAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var template models.AgreementTemplate
	if err := db.Where("id = ?", c.Param("id")).First(&template).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "协议模板不存在"})
		return
	}
	data, err := services.NewMediaStorage().Read(ctx, template.StorageKey)
	if err != nil {
		log.Printf("[Agreement] read template file failed: key=%s err=%v", template.StorageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件读取失败，请稍后重试"})
		return
	}
	writeAgreementDownload(c, data, agreementDocxMIME, templateFileName(&template))
}

// ===== 订单侧：状态 / 下载实例 / 上传签署件 / 审核 =====

// GetOrderAgreement GET /api/orders/:id/agreement
func GetOrderAgreement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrder(c, db, c.Param("id"))
	if !ok {
		return
	}
	required, status, statusErr := AgreementStatusFor(db, order)
	if statusErr != nil {
		log.Printf("[Agreement] load status failed: order=%s err=%v", order.ID, statusErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
		return
	}
	payload := gin.H{
		"order_id":           order.ID,
		"order_no":           order.OrderNo,
		"required":           required,
		"status":             status,
		"required_by_status": agreementGateStatuses[order.Status],
		"deposit_tier":       order.DepositTier,
		"deposit_tier_label": services.AgreementDepositTierLabel(order.DepositTier),
		"can_pay":            !required || status == models.AgreementStatusApproved,
	}
	if !required {
		payload["message"] = agreementNoTemplateMsg
	} else if status != models.AgreementStatusApproved {
		payload["message"] = agreementMessageFor(status)
	}

	if required {
		template, ok, tplErr := AgreementRequirementFor(db, order)
		if tplErr != nil {
			log.Printf("[Agreement] load template failed: order=%s err=%v", order.ID, tplErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
			return
		}
		if ok {
			payload["template"] = gin.H{
				"id":          template.ID,
				"version":     template.Version,
				"title":       template.Title,
				"file_sha256": template.FileSHA256,
			}
		}
	}

	var agreement models.OrderAgreement
	if err := db.Where("order_id = ?", order.ID).First(&agreement).Error; err == nil {
		payload["agreement"] = agreementStatePayload(&agreement)
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": payload})
}

// GetAgreementInstance GET /api/orders/:id/agreement/instance
//
// 下载**含订单要素的实例 docx**（首次生成即冻结模板版本并持久化)。
func GetAgreementInstance(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrder(c, db, c.Param("id"))
	if !ok {
		return
	}
	data, agreement, err := ensureAgreementInstance(ctx, db, order)
	if err != nil {
		var coded agreementError
		if asAgreementError(err, &coded) {
			c.JSON(coded.Status, gin.H{"code": coded.Code, "message": coded.Message})
			return
		}
		log.Printf("[Agreement] render instance failed: order=%s err=%v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "协议生成失败，请稍后重试"})
		return
	}
	name := "担保协议_" + orderNoOrDefault(order) + ".docx"
	_ = agreement
	writeAgreementDownload(c, data, agreementDocxMIME, name)
}

// GetSignedAgreement GET /api/orders/:id/agreement/signed
//
// Rev 3（Bug 1）：签署件是合规材料，**只能经鉴权端点回字节**（`MediaStorage.Read`），
// 不得走 `/uploads` 静态路由（`backend/main.go` 的 `Static("/uploads", ...)` 无鉴权中间件）。
// 归属：承租人本人 / 本租户员工（复用 `loadAgreementOrder` 的同款规则）；匿名 401。
func GetSignedAgreement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrder(c, db, c.Param("id"))
	if !ok {
		return
	}
	var agreement models.OrderAgreement
	if err := db.Where("order_id = ?", order.ID).First(&agreement).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该订单尚无签字件"})
		return
	}
	if agreement.SignedStorageKey == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该订单尚未上传签字件"})
		return
	}
	data, err := services.NewMediaStorage().Read(ctx, agreement.SignedStorageKey)
	if err != nil {
		// 禁止静默吞错：读取失败必须显式 500 并留日志（不得回空体 200）。
		log.Printf("[Agreement] read signed file failed: order=%s key=%s err=%v",
			order.ID, agreement.SignedStorageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "签字件读取失败，请稍后重试"})
		return
	}
	contentType := agreement.SignedMIME
	if contentType == "" {
		contentType = http.DetectContentType(data)
	}
	writeAgreementDownload(c, data, contentType, agreementSignedDisplayName(&agreement))
}

// UploadSignedAgreement POST /api/orders/:id/agreement/signed
//
// 承租人上传签字后的扫描件（PDF/JPEG/PNG，≤10MB，magic 字节判定）。
// 幂等：同一订单只有一行，重复上传回到 pending_review（upload_count++ + 留痕）。
func UploadSignedAgreement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrderForCustomer(c, db, c.Param("id"))
	if !ok {
		return
	}
	template, required, reqErr := AgreementRequirementFor(db, order)
	if reqErr != nil {
		log.Printf("[Agreement] requirement eval failed: order=%s err=%v", order.ID, reqErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
		return
	}
	if !required {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": agreementNoTemplateMsg})
		return
	}

	fileHeader, err := c.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请上传签字后的协议扫描件（PDF 或图片）"})
		return
	}
	if fileHeader.Size > agreementSignedMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "扫描件超过 10MB 上限，请压缩后重试"})
		return
	}
	src, err := fileHeader.Open()
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	defer src.Close()
	data, err := io.ReadAll(io.LimitReader(src, agreementSignedMaxBytes+1))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	if len(data) > agreementSignedMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "扫描件超过 10MB 上限，请压缩后重试"})
		return
	}
	mime := http.DetectContentType(data)
	ext, allowed := agreementSignedMIMETypes[mime]
	if !allowed {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "扫描件仅支持 PDF / JPEG / PNG（按文件内容判定），请重新导出后上传",
		})
		return
	}

	agreement, err := ensureAgreementRow(db, order, template)
	if err != nil {
		log.Printf("[Agreement] ensure row failed: order=%s err=%v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "协议记录初始化失败，请稍后重试"})
		return
	}

	now := time.Now()
	sha := sha256Hex(data)
	uploadCount := agreement.UploadCount + 1
	storageKey := fmt.Sprintf("agreement_signed_%s_%d%s", order.ID, uploadCount, ext)
	storage := services.NewMediaStorage()
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(data), mime); err != nil {
		log.Printf("[Agreement] store signed file failed: key=%s err=%v", storageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "扫描件保存失败，请稍后重试"})
		return
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementSigned, agreement.ID, int64(len(data)), "document"); err != nil {
		log.Printf("[Agreement] register signed asset failed: key=%s err=%v", storageKey, err)
	}

	actor := middleware.GetUserID(ctx)
	err = db.Transaction(func(tx *gorm.DB) error {
		// 已通过的协议再上传 → 回到 pending_review（原审核结论作废，留痕由日志承载）。
		updates := map[string]interface{}{
			"status":             models.AgreementStatusPendingReview,
			"signed_storage_key": storageKey,
			"signed_mime":        mime,
			"signed_size":        int64(len(data)),
			"signed_sha256":      sha,
			"uploaded_by":        actor,
			"uploaded_at":        now,
			"upload_count":       uploadCount,
			"reject_reason":      "",
			"updated_at":         now,
		}
		if err := tx.Model(&models.OrderAgreement{}).Where("id = ?", agreement.ID).Updates(updates).Error; err != nil {
			return err
		}
		return tx.Create(&models.AgreementReviewLog{
			ID:           newAgreementID(),
			AgreementID:  agreement.ID,
			OrderID:      order.ID,
			Action:       models.AgreementActionUpload,
			ActorID:      actor,
			SignedSHA256: sha,
			CreatedAt:    now,
		}).Error
	})
	if err != nil {
		log.Printf("[Agreement] persist signed upload failed: order=%s err=%v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "扫描件登记失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"order_id":      order.ID,
		"status":        models.AgreementStatusPendingReview,
		"upload_count":  uploadCount,
		"uploaded_at":   now,
		"file_name":     agreementSignedFileName(order.ID, uploadCount, ext),
		"signed_sha256": sha,
		"message":       "扫描件已提交，等待员工审核",
	}})
}

// ListPendingAgreementReviews GET /api/agreements/pending-review
func ListPendingAgreementReviews(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权访问协议审核队列"})
		return
	}

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	if page < 1 {
		page = 1
	}
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	query := db.Model(&models.OrderAgreement{}).
		Where("tenant_id = ? AND status = ?", tenantID, models.AgreementStatusPendingReview)
	var total int64
	if err := query.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询待审协议失败，请稍后重试"})
		return
	}
	var rows []models.OrderAgreement
	if err := query.Order("updated_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询待审协议失败，请稍后重试"})
		return
	}

	orderIDs := make([]string, 0, len(rows))
	for _, r := range rows {
		orderIDs = append(orderIDs, r.OrderID)
	}
	orders := map[string]models.Order{}
	users := map[string]models.User{}
	instruments := map[string]models.Instrument{}
	if len(orderIDs) > 0 {
		var orderRows []models.Order
		db.Where("id IN ?", orderIDs).Find(&orderRows)
		userIDs := make([]string, 0, len(orderRows))
		instrumentIDs := make([]string, 0, len(orderRows))
		for _, o := range orderRows {
			orders[o.ID] = o
			userIDs = append(userIDs, o.UserID)
			instrumentIDs = append(instrumentIDs, o.InstrumentID)
		}
		if len(userIDs) > 0 {
			var userRows []models.User
			db.Where("id IN ?", userIDs).Find(&userRows)
			for _, u := range userRows {
				users[u.ID] = u
			}
		}
		if len(instrumentIDs) > 0 {
			var instrumentRows []models.Instrument
			db.Where("id IN ?", instrumentIDs).Find(&instrumentRows)
			for _, ins := range instrumentRows {
				instruments[ins.ID] = ins
			}
		}
	}

	list := make([]gin.H, 0, len(rows))
	for i := range rows {
		row := &rows[i]
		order := orders[row.OrderID]
		user := users[order.UserID]
		instrument := instruments[order.InstrumentID]
		item := gin.H{
			"order_agreement_id":  row.ID,
			"order_id":            row.OrderID,
			"order_no":            order.OrderNo,
			"customer_name":       user.Name,
			"customer_phone":      user.Phone,
			"instrument_sn":       instrument.SN,
			"instrument_category": instrument.CategoryName,
			"deposit_tier":        order.DepositTier,
			"deposit_tier_label":  services.AgreementDepositTierLabel(order.DepositTier),
			"status":              row.Status,
			"uploaded_at":         row.UploadedAt,
			"upload_count":        row.UploadCount,
			"signed_file_name":    agreementSignedDisplayName(row),
			"has_signed_file":     row.SignedStorageKey != "",
		}
		list = append(list, item)
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"list":     list,
		"total":    total,
		"page":     page,
		"pageSize": pageSize,
	}})
}

// ReviewAgreement POST /api/orders/:id/agreement/review
//
// {decision: approve|reject, reason}；驳回必须给原因（400/40002）。
func ReviewAgreement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" || middleware.GetRole(ctx) == "USER" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "仅员工可审核担保协议"})
		return
	}

	var req struct {
		Decision string `json:"decision"`
		Reason   string `json:"reason"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "审核参数无效"})
		return
	}
	decision := strings.ToLower(strings.TrimSpace(req.Decision))
	if decision != "approve" && decision != "reject" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "审核结论无效（approve 或 reject）"})
		return
	}
	reason := strings.TrimSpace(req.Reason)
	if decision == "reject" && reason == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "驳回时必须填写驳回原因"})
		return
	}

	orderID := c.Param("id")
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", orderID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}
	var agreement models.OrderAgreement
	if err := db.Where("order_id = ?", order.ID).First(&agreement).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该订单暂无待审核的担保协议"})
		return
	}
	if agreement.Status != models.AgreementStatusPendingReview {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该协议不处于待审核状态"})
		return
	}

	now := time.Now()
	actor := middleware.GetUserID(ctx)
	newStatus := models.AgreementStatusApproved
	action := models.AgreementActionApprove
	updates := map[string]interface{}{
		"status":      newStatus,
		"reviewer_id": actor,
		"reviewed_at": now,
		"updated_at":  now,
	}
	if decision == "reject" {
		newStatus = models.AgreementStatusRejected
		action = models.AgreementActionReject
		updates["status"] = newStatus
		updates["reject_reason"] = reason
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.OrderAgreement{}).Where("id = ?", agreement.ID).Updates(updates).Error; err != nil {
			return err
		}
		return tx.Create(&models.AgreementReviewLog{
			ID:           newAgreementID(),
			AgreementID:  agreement.ID,
			OrderID:      order.ID,
			Action:       action,
			ActorID:      actor,
			Reason:       reason,
			SignedSHA256: agreement.SignedSHA256,
			CreatedAt:    now,
		}).Error
	})
	if err != nil {
		log.Printf("[Agreement] review failed: order=%s decision=%s err=%v", order.ID, decision, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核提交失败，请稍后重试"})
		return
	}

	message := "协议审核通过"
	if decision == "reject" {
		message = "协议已驳回，顾客需按原因重新上传"
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"order_id":      order.ID,
		"status":        newStatus,
		"reject_reason": reason,
		"reviewed_at":   now,
		"message":       message,
	}})
}

// ===== 内部工具 =====

// agreementError 是带 HTTP 状态码的业务错误（内部渲染/读取失败用）。
type agreementError struct {
	Status  int
	Code    int
	Message string
}

func (e agreementError) Error() string { return e.Message }

func asAgreementError(err error, target *agreementError) bool {
	if err == nil {
		return false
	}
	if e, ok := err.(agreementError); ok {
		*target = e
		return true
	}
	return false
}

// ensureAgreementRow 取或创建订单协议行（order_id 唯一）。
//
// template 传 nil 时按当前启用模板回填（下载实例/上传签署件都会走这里）。
func ensureAgreementRow(db *gorm.DB, order *models.Order, template *models.AgreementTemplate) (*models.OrderAgreement, error) {
	var agreement models.OrderAgreement
	err := db.Where("order_id = ?", order.ID).First(&agreement).Error
	if err == nil {
		return &agreement, nil
	}
	if err != gorm.ErrRecordNotFound {
		return nil, err
	}
	if template == nil {
		tpl, ok, reqErr := AgreementRequirementFor(db, order)
		if reqErr != nil {
			return nil, reqErr
		}
		if !ok {
			return nil, agreementError{Status: http.StatusBadRequest, Code: 40002, Message: agreementNoTemplateMsg}
		}
		template = tpl
	}
	snapshot, _ := json.Marshal(gin.H{
		"template_id": template.ID,
		"version":     template.Version,
		"title":       template.Title,
		"file_sha256": template.FileSHA256,
	})
	snapshotStr := string(snapshot)
	now := time.Now()
	agreement = models.OrderAgreement{
		ID:               newAgreementID(),
		OrderID:          order.ID,
		TenantID:         order.TenantID,
		TemplateID:       template.ID,
		TemplateVersion:  template.Version,
		TemplateSnapshot: &snapshotStr,
		Status:           models.AgreementStatusNotUploaded,
		CreatedAt:        now,
		UpdatedAt:        now,
	}
	if err := db.Create(&agreement).Error; err != nil {
		// 并发创建：唯一索引冲突后回读已存在行（幂等）。
		if rereadErr := db.Where("order_id = ?", order.ID).First(&agreement).Error; rereadErr == nil {
			return &agreement, nil
		}
		return nil, err
	}
	return &agreement, nil
}

// ensureAgreementInstance 返回订单协议实例字节（首次生成即持久化并记 sha256）。
func ensureAgreementInstance(ctx context.Context, db *gorm.DB, order *models.Order) ([]byte, *models.OrderAgreement, error) {
	storage := services.NewMediaStorage()

	var existing models.OrderAgreement
	hasRow := db.Where("order_id = ?", order.ID).First(&existing).Error == nil
	if hasRow && existing.InstanceStorageKey != "" {
		// 已冻结实例：直接返回持久化字节（启用新模板不影响已冻结订单）。
		data, err := storage.Read(ctx, existing.InstanceStorageKey)
		if err == nil {
			return data, &existing, nil
		}
		log.Printf("[Agreement] read frozen instance failed, regenerating: order=%s key=%s err=%v",
			order.ID, existing.InstanceStorageKey, err)
	}

	var template *models.AgreementTemplate
	if hasRow && existing.TemplateID != "" {
		var frozen models.AgreementTemplate
		if err := db.Where("id = ?", existing.TemplateID).First(&frozen).Error; err == nil {
			template = &frozen
		}
	}
	if template == nil {
		tpl, ok, reqErr := AgreementRequirementFor(db, order)
		if reqErr != nil {
			return nil, nil, reqErr
		}
		if !ok {
			return nil, nil, agreementError{Status: http.StatusBadRequest, Code: 40002, Message: agreementNoTemplateMsg}
		}
		template = tpl
	}

	templateBytes, err := storage.Read(ctx, template.StorageKey)
	if err != nil {
		return nil, nil, fmt.Errorf("read template file: %w", err)
	}
	values, buildErr := agreementValuesForOrder(db, order)
	if buildErr != nil {
		return nil, nil, buildErr
	}
	rendered, _, unresolved, err := services.RenderAgreementDocx(templateBytes, values)
	if err != nil {
		return nil, nil, fmt.Errorf("render agreement: %w", err)
	}
	if len(unresolved) > 0 {
		// 未知占位符原样保留（不静默删除），但要在服务端日志可查。
		log.Printf("[Agreement] template %s has unresolved tokens: %v", template.ID, unresolved)
	}

	agreement, err := ensureAgreementRow(db, order, template)
	if err != nil {
		return nil, nil, err
	}
	now := time.Now()
	sha := sha256Hex(rendered)
	storageKey := "agreement_instance_" + order.ID + ".docx"
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(rendered), agreementDocxMIME); err != nil {
		return nil, nil, fmt.Errorf("store instance: %w", err)
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementInstance, agreement.ID, int64(len(rendered)), "document"); err != nil {
		log.Printf("[Agreement] register instance asset failed: key=%s err=%v", storageKey, err)
	}
	if err := db.Model(&models.OrderAgreement{}).Where("id = ?", agreement.ID).Updates(map[string]interface{}{
		"instance_storage_key":  storageKey,
		"instance_sha256":       sha,
		"instance_generated_at": now,
		"updated_at":            now,
	}).Error; err != nil {
		return nil, nil, fmt.Errorf("persist instance: %w", err)
	}
	agreement.InstanceStorageKey = storageKey
	agreement.InstanceSHA256 = sha
	agreement.InstanceGeneratedAt = &now
	return rendered, agreement, nil
}

// agreementValuesForOrder 组装渲染占位符值（只读快照，不回写订单）。
//
// Rev 3（Bug 3）：承租人 / 乐器 / 租户是**必需真值** —— 查询失败必须返回 error
// （调用方 500、不落库、不写 instance_sha256），禁止静默渲染成空串；
// 担保人是可选真值：查询失败显式记日志后按空集合渲染 `（无）`。
func agreementValuesForOrder(db *gorm.DB, order *models.Order) (map[string]string, error) {
	var customer models.User
	if err := db.Where("id = ?", order.UserID).First(&customer).Error; err != nil {
		return nil, fmt.Errorf("load agreement customer (order=%s user=%s): %w", order.ID, order.UserID, err)
	}

	var instrument models.Instrument
	if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err != nil {
		return nil, fmt.Errorf("load agreement instrument (order=%s instrument=%s): %w", order.ID, order.InstrumentID, err)
	}

	var tenant models.Tenant
	if err := db.Where("id = ?", order.TenantID).First(&tenant).Error; err != nil {
		return nil, fmt.Errorf("load agreement tenant (order=%s tenant=%s): %w", order.ID, order.TenantID, err)
	}

	var guarantors []models.Guarantor
	if err := db.Table("guarantors").
		Joins("JOIN order_guarantors ON order_guarantors.guarantor_id = guarantors.id").
		Where("order_guarantors.order_id = ?", order.ID).
		Select("guarantors.*").
		Find(&guarantors).Error; err != nil {
		// 可选真值：不阻断实例生成，但必须显式留痕（禁止静默吞错）。
		log.Printf("[Agreement] load guarantors failed, rendering empty set: order=%s err=%v", order.ID, err)
		guarantors = nil
	}

	names := make([]string, 0, len(guarantors))
	phones := make([]string, 0, len(guarantors))
	for _, g := range guarantors {
		names = append(names, g.Name)
		phones = append(phones, g.Phone)
	}

	startDate := ""
	if order.StartDate != nil {
		startDate = *order.StartDate
	}
	endDate := ""
	if order.EndDate != nil {
		endDate = *order.EndDate
	}

	return services.AgreementTokenValues(services.AgreementTokenInput{
		OrderNo:            orderNoOrDefault(order),
		CustomerName:       customer.Name,
		CustomerPhone:      customer.Phone,
		InstrumentSN:       instrument.SN,
		InstrumentCategory: instrument.CategoryName,
		LeaseTerm:          order.LeaseTerm,
		StartDate:          startDate,
		EndDate:            endDate,
		MonthlyRent:        order.MonthlyRent,
		DepositAmount:      order.Deposit,
		DepositTierLabel:   services.AgreementDepositTierLabel(order.DepositTier),
		GuarantorNames:     names,
		GuarantorPhones:    phones,
		TenantName:         tenant.Name,
		GeneratedAt:        time.Now(),
	}), nil
}

// loadAgreementOrder 按订单详情同款规则加载订单（顾客只能读本人订单，
// 员工按 tenant_id 收口）；失败时已写出错误响应。
func loadAgreementOrder(c *gin.Context, db *gorm.DB, orderID string) (*models.Order, bool) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)
	if tenantID == "" && userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return nil, false
	}

	query := db.Where("id = ?", orderID)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	if middleware.GetRole(ctx) == "USER" && userID != "" {
		var localUser models.User
		if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
			query = query.Where("user_id = ?", localUser.ID)
		} else {
			query = query.Where("user_id = ?", userID)
		}
	}
	var order models.Order
	if err := query.First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return nil, false
	}
	return &order, true
}

// loadAgreementOrderForCustomer 只允许订单承租人本人（上传签署件用）。
func loadAgreementOrderForCustomer(c *gin.Context, db *gorm.DB, orderID string) (*models.Order, bool) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return nil, false
	}
	if middleware.GetRole(ctx) != "" && middleware.GetRole(ctx) != "USER" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "仅订单承租人可上传签署件"})
		return nil, false
	}
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		// 无本地用户（未完成注册）→ 与"订单不存在"同口径，避免泄漏他人订单。
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return nil, false
	}
	var order models.Order
	if err := db.Where("id = ? AND user_id = ?", orderID, localUser.ID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return nil, false
	}
	return &order, true
}

// agreementTemplatePayload 是模板的对外表示（含历史版本只读字段）。
func agreementTemplatePayload(t *models.AgreementTemplate) gin.H {
	payload := gin.H{
		"id":           t.ID,
		"scope_type":   t.ScopeType,
		"scope_value":  t.ScopeValue,
		"version":      t.Version,
		"title":        t.Title,
		"file_name":    t.FileName,
		"file_size":    t.FileSize,
		"file_sha256":  t.FileSHA256,
		"is_enabled":   t.IsEnabled,
		"enabled_at":   t.EnabledAt,
		"disabled_at":  t.DisabledAt,
		"created_by":   t.CreatedBy,
		"created_at":   t.CreatedAt,
		"updated_at":   t.UpdatedAt,
		"download_url": "/api/admin/agreement-templates/" + t.ID + "/file",
	}
	if t.TokenSet != nil && *t.TokenSet != "" {
		var tokens []string
		if err := json.Unmarshal([]byte(*t.TokenSet), &tokens); err == nil {
			payload["tokens"] = tokens
		}
	}
	return payload
}

// agreementStatePayload 是订单协议行对外表示（含审核信息）。
//
// Rev 3（Bug 1）：**不下发任何存储路径**（`signed_file_url` 已删除）——签署件是合规
// 材料，读取必须经鉴权端点 `GET /api/orders/:id/agreement/signed`（`R9_PAYLOAD_NO_PUBLIC_URL`）。
func agreementStatePayload(a *models.OrderAgreement) gin.H {
	return gin.H{
		"id":                a.ID,
		"status":            a.Status,
		"template_id":       a.TemplateID,
		"template_version":  a.TemplateVersion,
		"template_snapshot": a.TemplateSnapshot,
		"instance_sha256":   a.InstanceSHA256,
		"generated_at":      a.InstanceGeneratedAt,
		"has_signed_file":   a.SignedStorageKey != "",
		"signed_file_name":  agreementSignedDisplayName(a),
		"signed_sha256":     a.SignedSHA256,
		"signed_size":       a.SignedSize,
		"uploaded_at":       a.UploadedAt,
		"upload_count":      a.UploadCount,
		"reviewer_id":       a.ReviewerID,
		"reviewed_at":       a.ReviewedAt,
		"reject_reason":     a.RejectReason,
	}
}

func agreementSignedDisplayName(a *models.OrderAgreement) string {
	if a == nil || a.SignedStorageKey == "" {
		return ""
	}
	return path.Base(a.SignedStorageKey)
}

func agreementSignedFileName(orderID string, uploadCount int, ext string) string {
	return fmt.Sprintf("agreement_signed_%s_%d%s", orderID, uploadCount, ext)
}

func templateFileName(t *models.AgreementTemplate) string {
	if t.FileName != "" {
		return t.FileName
	}
	return "agreement_template_" + t.ID + ".docx"
}

func orderNoOrDefault(order *models.Order) string {
	if order == nil {
		return ""
	}
	if order.OrderNo != "" {
		return order.OrderNo
	}
	return order.ID
}

func missingAgreementTokens(tokens []string) []string {
	have := map[string]bool{}
	for _, t := range tokens {
		have[t] = true
	}
	var missing []string
	for _, required := range services.RequiredAgreementTokens {
		if !have[required] {
			missing = append(missing, "{{"+required+"}}")
		}
	}
	return missing
}

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// newAgreementID 生成协议相关行的 UUID 主键。
func newAgreementID() string { return uuid.NewString() }

// writeAgreementDownload 以附件形式回传文件（ASCII 回退名 + RFC 5987 中文名）。
func writeAgreementDownload(c *gin.Context, data []byte, contentType, fileName string) {
	fallback := "agreement" + path.Ext(fileName)
	c.Header("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"; filename*=UTF-8''%s`,
		fallback, url.PathEscape(fileName)))
	c.Data(http.StatusOK, contentType, data)
}
