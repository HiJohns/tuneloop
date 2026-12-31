package handlers

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"path"
	"sort"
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

// #3428：担保协议签署件上传与审核状态机。
//
// 端点（唯一权威是 backend/main.go 的路由注册）：
//   GET  /api/orders/:id/agreement
//   POST /api/orders/:id/agreement/signed
//   GET  /api/orders/:id/agreement/signed
//   GET  /api/agreements/pending-review
//   POST /api/orders/:id/agreement/review
//
// 唯一写入口（D2）：上传/重传/审核都只在本文件写 `order_agreements.status`。
// 业务码：40002 参数/状态非法、40003 文件类型/大小非法、40100 未登录、
// 40300 越权、40400 订单/协议不存在（不新增 #3429 的门禁码）。
//
// 签署件是合规材料：**不得**下发任何存储路径，读取只经鉴权端点
// `GET /api/orders/:id/agreement/signed`（`/uploads` 由 nginx 直接回文件，Go 层
// 403 拦不住，所以存储层就必须私有 —— 见 services/agreement_storage.go）。

const (
	// agreementSignedMaxBytes 是签署件大小上限（D5：10MiB）。
	agreementSignedMaxBytes = 10 << 20
	// agreementMaxPageSize 是待审队列的分页上限（走 clampPageSize）。
	agreementDefaultPageSize = 20
)

// agreementRequiredStatuses 是需要协议的订单状态集合（历史/终态订单不要求）。
var agreementRequiredStatuses = map[string]bool{
	models.OrderStatusReserved:        true,
	models.OrderStatusPaid:            true,
	models.OrderStatusPendingShipment: true,
}

// agreementSignedMIMETypes 是签署件允许的 magic-byte 类型（不信扩展名，D5）。
var agreementSignedMIMETypes = map[string]string{
	"application/pdf": ".pdf",
	"image/jpeg":      ".jpg",
	"image/png":       ".png",
}

// 唯一的中文可行动文案 owner（前端只消费后端 message，禁止各写一套）。
const (
	agreementNoTemplateMsg = "该订单无需签署担保协议"
	agreementNotUploadMsg  = "请先上传担保协议签字件（可拍照或从相册选择）"
	agreementPendingMsg    = "担保协议审核中，审核通过后才能继续"
	agreementRejectedMsg   = "担保协议审核未通过，请按驳回原因修改后重新上传"
	// agreementStateErrorMsg 是 DB 错误（fail-closed）时的文案 owner。
	agreementStateErrorMsg = "协议状态校验失败，请稍后重试"
	// agreementStorageErrorMsg 是私有存储构造/写入失败时的文案 owner。
	agreementStorageErrorMsg = "签字件保存失败，请稍后重试"
)

// ===== 共享判定（供 #3429 复用，禁止其重复实现同语义查询） =====

// AgreementRequirementFor 返回该订单当前适用的启用模板（ok=false = 无需协议）。
//
// 判定（D-Design 3 / D4）：
//  1. 订单状态 ∈ {reserved, paid, pending_shipment}；
//  2. 存在 is_enabled 的 deposit_tier 模板，其 scope_value ∈ {order.deposit_tier, all}；
//  3. 存量豁免：`enabled_at` 为空 → 要求；`order.created_at >= enabled_at` → 要求；
//     否则该订单早于模板启用 → 不要求（存量单不追溯）。
//
// 模板选择（#3481）：先取全部候选，剔除存量豁免不适用的候选（不适用候选不得遮蔽
// 仍适用的候选），再按确定性顺序取第一条——档位模板优先于 all → `enabled_at` 晚者
// 优先（nil 排最后）→ `version` 大者优先 → `id` 升序兜底。排序在 Go 侧完成，
// 不依赖数据库方言（`NULLS LAST`）或平局时的返回顺序。
//
// 错误语义（fail-closed）：`gorm.ErrRecordNotFound` → (nil, false, nil)；
// 其它 DB 错误 → (nil, false, err)，调用方 500 且**不写任何状态**。
func AgreementRequirementFor(db *gorm.DB, order *models.Order) (*models.AgreementTemplate, bool, error) {
	if db == nil || order == nil || order.ID == "" {
		return nil, false, nil
	}
	if !agreementRequiredStatuses[order.Status] {
		return nil, false, nil
	}
	values := []string{models.AgreementScopeValueAll}
	if order.DepositTier != "" {
		values = append(values, order.DepositTier)
	}
	var candidates []models.AgreementTemplate
	err := db.Where("scope_type = ? AND scope_value IN ? AND is_enabled = ?",
		models.AgreementScopeTypeDepositTier, values, true).
		Find(&candidates).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, false, nil
		}
		return nil, false, fmt.Errorf("query enabled agreement templates: %w", err)
	}
	chosen := selectAgreementTemplate(order, candidates)
	if chosen == nil {
		return nil, false, nil
	}
	return chosen, true, nil
}

// selectAgreementTemplate 在候选集中选出该订单应使用的模板（nil = 无适用模板）。
//
// 两步（#3481 D1）：
//  1. 剔除 `agreementAppliesToOrder` 为 false 的候选——最高版本模板若因存量豁免
//     不适用，不得遮蔽次高但适用的候选；
//  2. 对剩余候选做确定性排序：档位优先 → `enabled_at DESC`（nil 最后）→
//     `version DESC` → `id ASC`（全序兜底，避免平局依赖 slice/DB 顺序）。
func selectAgreementTemplate(order *models.Order, candidates []models.AgreementTemplate) *models.AgreementTemplate {
	if order == nil || len(candidates) == 0 {
		return nil
	}
	applicable := make([]models.AgreementTemplate, 0, len(candidates))
	for _, candidate := range candidates {
		if agreementAppliesToOrder(&candidate, order) {
			applicable = append(applicable, candidate)
		}
	}
	if len(applicable) == 0 {
		return nil
	}
	sort.SliceStable(applicable, func(i, j int) bool {
		a, b := &applicable[i], &applicable[j]
		aTier := order.DepositTier != "" && a.ScopeValue == order.DepositTier
		bTier := order.DepositTier != "" && b.ScopeValue == order.DepositTier
		if aTier != bTier {
			return aTier
		}
		switch {
		case a.EnabledAt != nil && b.EnabledAt != nil:
			if !a.EnabledAt.Equal(*b.EnabledAt) {
				return a.EnabledAt.After(*b.EnabledAt)
			}
		case a.EnabledAt != nil && b.EnabledAt == nil:
			return true
		case a.EnabledAt == nil && b.EnabledAt != nil:
			return false
		}
		if a.Version != b.Version {
			return a.Version > b.Version
		}
		return a.ID < b.ID
	})
	return &applicable[0]
}

// agreementAppliesToOrder 实现 D4 存量豁免（enabled_at 之后创建的订单才追溯）。
func agreementAppliesToOrder(template *models.AgreementTemplate, order *models.Order) bool {
	if template == nil || order == nil {
		return false
	}
	if template.EnabledAt == nil {
		// 历史数据（未记录启用时间）→ 视为要求，不静默豁免。
		return true
	}
	if order.CreatedAt.IsZero() {
		return true
	}
	return !order.CreatedAt.Before(*template.EnabledAt)
}

// AgreementStatusFor 返回订单的协议要求与当前状态（not_required 为派生值）。
//
// DB 错误必须经 error 通道上报（fail-closed）：调用方不得把「查询失败」
// 当成「无需协议」而放行。
func AgreementStatusFor(db *gorm.DB, order *models.Order) (required bool, status string, err error) {
	_, ok, reqErr := AgreementRequirementFor(db, order)
	if reqErr != nil {
		return false, "", reqErr
	}
	if !ok {
		return false, models.AgreementStatusNotRequired, nil
	}
	var agreement models.OrderAgreement
	if qErr := db.Where("order_id = ?", order.ID).First(&agreement).Error; qErr != nil {
		if errors.Is(qErr, gorm.ErrRecordNotFound) {
			return true, models.AgreementStatusNotUploaded, nil
		}
		return false, "", fmt.Errorf("query order agreement: %w", qErr)
	}
	if agreement.Status == "" {
		return true, models.AgreementStatusNotUploaded, nil
	}
	return true, agreement.Status, nil
}

// agreementMessageFor 返回状态对应的固定中文文案。
func agreementMessageFor(status string) string {
	switch status {
	case models.AgreementStatusPendingReview:
		return agreementPendingMsg
	case models.AgreementStatusRejected:
		return agreementRejectedMsg
	case models.AgreementStatusApproved:
		return "担保协议已通过审核"
	default:
		return agreementNotUploadMsg
	}
}

// ===== 端点 =====

// GetOrderAgreement GET /api/orders/:id/agreement
//
// 状态载荷：required/status/message/agreement{…reject_reason…}/template{元信息}。
// 匿名 401、他人 404；**不含任何存储路径**。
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
		"order_id":     order.ID,
		"order_no":     order.OrderNo,
		"required":     required,
		"status":       status,
		"deposit_tier": order.DepositTier,
		"message":      agreementMessageFor(status),
	}
	if !required {
		payload["message"] = agreementNoTemplateMsg
	}
	if required {
		template, tplOK, tplErr := AgreementRequirementFor(db, order)
		if tplErr != nil {
			log.Printf("[Agreement] load template failed: order=%s err=%v", order.ID, tplErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
			return
		}
		if tplOK {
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

// GetSignedAgreement GET /api/orders/:id/agreement/signed
//
// 鉴权回字节（承租人 / 本租户员工）。无文件 404；读取失败 500（禁止空体 200）。
func GetSignedAgreement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrder(c, db, c.Param("id"))
	if !ok {
		return
	}
	var agreement models.OrderAgreement
	if err := db.Where("order_id = ?", order.ID).First(&agreement).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该订单尚无担保协议签字件"})
		return
	}
	if agreement.SignedStorageKey == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "该订单尚未上传担保协议签字件"})
		return
	}
	storage, storageErr := services.NewSignedAgreementStorage()
	if storageErr != nil {
		log.Printf("[Agreement] private storage unavailable: order=%s err=%v", order.ID, storageErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStorageErrorMsg})
		return
	}
	data, err := storage.Read(ctx, agreement.SignedStorageKey)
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
// 承租人上传签字后的扫描件（PDF/JPEG/PNG，≤10MiB，magic 字节判定）。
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
	data, err := readAllLimited(src, agreementSignedMaxBytes)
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
	storageKey := services.AgreementSignedKey(order.ID, uploadCount, ext)

	storage, storageErr := services.NewSignedAgreementStorage()
	if storageErr != nil {
		// fail-closed：拿不到私有存储就拒绝写入（禁止回落公开目录/公共桶）。
		log.Printf("[Agreement] private storage unavailable: order=%s err=%v", order.ID, storageErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStorageErrorMsg})
		return
	}
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(data), mime); err != nil {
		log.Printf("[Agreement] store signed file failed: key=%s err=%v", storageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStorageErrorMsg})
		return
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementSigned, agreement.ID, int64(len(data)), "document"); err != nil {
		// 注册失败只影响 GC 索引（签署件本身已落私有存储），显式留痕即可。
		log.Printf("[Agreement] register signed asset failed: key=%s err=%v", storageKey, err)
	}

	actor := middleware.GetUserID(ctx)
	err = db.Transaction(func(tx *gorm.DB) error {
		updates := map[string]interface{}{
			"status":             models.AgreementStatusPendingReview,
			"signed_storage_key": storageKey,
			"signed_mime":        mime,
			"signed_size":        int64(len(data)),
			"signed_sha256":      sha,
			"uploaded_by":        actor,
			"uploaded_at":        now,
			"upload_count":       uploadCount,
			// 重传清空驳回原因（旧原因永久保留在 agreement_review_logs）。
			"reject_reason": "",
			"updated_at":    now,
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
		"file_name":     path.Base(storageKey),
		"signed_sha256": sha,
		"message":       "扫描件已提交，等待员工审核",
	}})
}

// ListPendingAgreementReviews GET /api/agreements/pending-review
//
// 本租户 pending_review 队列（分页）。无 tid → 403；不返回存储路径。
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
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", strconv.Itoa(agreementDefaultPageSize)))
	pageSize = clampPageSize(pageSize, agreementDefaultPageSize, maxPageSize)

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
	var loadedUsers []models.User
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
			loadedUsers = userRows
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

	// #3302：工作场景（审核队列）顾客展示名经唯一解析器（组织昵称 → 个人姓名）。
	agreementTenantByUser := map[string]string{}
	for _, o := range orders {
		agreementTenantByUser[o.UserID] = o.TenantID
	}
	userNames := loadDisplayNamesForRowTenants(ctx, db, tenantID, displayAudience(ctx), loadedUsers, agreementTenantByUser)
	list := make([]gin.H, 0, len(rows))
	for i := range rows {
		row := &rows[i]
		order := orders[row.OrderID]
		user := users[order.UserID]
		customerName := userNames[order.UserID]
		if customerName == "" {
			customerName = user.Name
		}
		instrument := instruments[order.InstrumentID]
		list = append(list, gin.H{
			"order_agreement_id": row.ID,
			"order_id":           row.OrderID,
			"order_no":           order.OrderNo,
			"customer_name":      customerName,
			"instrument_sn":      instrument.SN,
			"deposit_tier":       order.DepositTier,
			"status":             row.Status,
			"uploaded_at":        row.UploadedAt,
			"upload_count":       row.UploadCount,
			"has_signed_file":    row.SignedStorageKey != "",
		})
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
// {decision: approve|reject, reason}；驳回必须给原因（400/40002）；
// 非 pending_review 的审核 → 400/40002（不猜、不改状态）；跨租户 404。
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
	if err := db.Where("order_id = ? AND tenant_id = ?", order.ID, tenantID).First(&agreement).Error; err != nil {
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
		if err := tx.Model(&models.OrderAgreement{}).Where("id = ? AND tenant_id = ?", agreement.ID, tenantID).
			Updates(updates).Error; err != nil {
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

// ensureAgreementRow 取或创建订单协议行（order_id 唯一 = 幂等底座）。
func ensureAgreementRow(db *gorm.DB, order *models.Order, template *models.AgreementTemplate) (*models.OrderAgreement, error) {
	var agreement models.OrderAgreement
	err := db.Where("order_id = ?", order.ID).First(&agreement).Error
	if err == nil {
		return &agreement, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	if template == nil {
		tpl, ok, reqErr := AgreementRequirementFor(db, order)
		if reqErr != nil {
			return nil, reqErr
		}
		if !ok {
			return nil, errAgreementNoTemplate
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

var errAgreementNoTemplate = errors.New("order requires no agreement template")

// loadAgreementOrder 按订单详情同款规则加载订单：员工（tenant_id 非空）按租户
// 收口；顾客上下文（tenant_id 为空）**必须**按本地用户归属收口——不依赖 role
// 字符串（旧实现用 `role == "USER"` 才加过滤，role claim 为空即可绕过）。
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
		query = applyOrderVisibilityScope(query, ctx)
	} else {
		localUser, userErr := localUserForIAMSub(ctx, userID)
		if userErr != nil {
			// 无本地用户（未完成注册）→ 与「订单不存在」同口径，避免泄漏存在性。
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
			return nil, false
		}
		query = query.Where("user_id = ?", localUser.ID)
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
	// 上传只属于承租人（D14）：员工/管理员不得代传。
	if middleware.GetTenantID(ctx) != "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "仅订单承租人可上传签字件"})
		return nil, false
	}
	localUser, err := localUserForIAMSub(ctx, userID)
	if err != nil {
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

// localUserForIAMSub 按 JWT sub 读取本地用户缓存（身份上下文，避免租户自动作用域）。
func localUserForIAMSub(ctx context.Context, iamSub string) (*models.User, error) {
	if strings.TrimSpace(iamSub) == "" {
		return nil, fmt.Errorf("empty iam sub")
	}
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).
		Where("iam_sub = ?", iamSub).First(&localUser).Error; err != nil {
		return nil, err
	}
	return &localUser, nil
}

// agreementStatePayload 是订单协议行对外表示。
//
// **不下发任何存储路径**（签署件读取只经鉴权端点）：只回 has_signed_file /
// signed_file_name / signed_sha256 等元信息。
func agreementStatePayload(a *models.OrderAgreement) gin.H {
	return gin.H{
		"id":                a.ID,
		"status":            a.Status,
		"template_id":       a.TemplateID,
		"template_version":  a.TemplateVersion,
		"template_snapshot": a.TemplateSnapshot,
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

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// readAllLimited 读取至多 limit+1 字节（用于判定超限）。
func readAllLimited(r io.Reader, limit int64) ([]byte, error) {
	return io.ReadAll(io.LimitReader(r, limit+1))
}

// newAgreementID 生成协议相关行的 UUID 主键。
func newAgreementID() string { return uuid.NewString() }

// writeAgreementDownload 以附件形式回传文件（ASCII 回退名 + RFC 5987 中文名）。
func writeAgreementDownload(c *gin.Context, data []byte, contentType, fileName string) {
	if fileName == "" {
		fileName = "agreement"
	}
	fallback := "agreement" + path.Ext(fileName)
	c.Header("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"; filename*=UTF-8''%s`,
		fallback, url.PathEscape(fileName)))
	c.Data(http.StatusOK, contentType, data)
}
