package handlers

import (
	"bytes"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// #3427：担保协议模板管理（上传 / 版本自增 / 启用唯一性 / 停用 / 鉴权下载）。
//
// 端点（唯一权威是 backend/main.go 的路由注册；均挂 banner:manage 权限组）：
//
//	GET  /api/admin/agreement-templates
//	POST /api/admin/agreement-templates
//	POST /api/admin/agreement-templates/:id/enable
//	POST /api/admin/agreement-templates/:id/disable
//	GET  /api/admin/agreement-templates/:id/file
//
// 私有存储：模板原件写入 services.NewAgreementFileStorage()（key 前缀
// `agreements_template/`，公开 `/uploads` 不可达），只经鉴权端点回字节。
// 对外载荷（agreementTemplatePayload）**不含** storage_key。

const (
	agreementTemplateMaxBytes = 20 << 20 // 20MiB
	agreementTemplatePageSize = 20
	agreementDocxMIME         = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
	agreementPDFMIME          = "application/pdf"
	agreementDocMIME          = "application/msword"
)

// agreementScopeValues 是模板适用范围可选值（D3/D8）。
var agreementScopeValues = map[string]bool{
	"full":                        true,
	"reduced":                     true,
	"zero":                        true,
	models.AgreementScopeValueAll: true,
}

// agreementTemplateExtMIME 按扩展名映射回传 Content-Type。
var agreementTemplateExtMIME = map[string]string{
	".docx": agreementDocxMIME,
	".doc":  agreementDocMIME,
	".pdf":  agreementPDFMIME,
}

var (
	errAgreementEnableConflict = errors.New("agreement template enable conflict")
	agreementOLE2Magic         = []byte{0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1}
	agreementZipMagic          = []byte{'P', 'K', 0x03, 0x04}
)

// agreementTemplatePayload 是模板的对外表示（含历史版本只读字段，不含 storage_key）。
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
	tokens := []string{}
	if t.TokenSet != nil && *t.TokenSet != "" {
		var parsed []string
		if err := json.Unmarshal([]byte(*t.TokenSet), &parsed); err == nil {
			tokens = parsed
		}
	}
	payload["token_set"] = tokens
	return payload
}

func agreementTemplateFileName(t *models.AgreementTemplate) string {
	if t.FileName != "" {
		return t.FileName
	}
	return "agreement_template_" + t.ID + ".docx"
}

func agreementTemplateExt(t *models.AgreementTemplate) string {
	ext := strings.ToLower(path.Ext(t.FileName))
	if ext == "" {
		ext = strings.ToLower(path.Ext(t.StorageKey))
	}
	return ext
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

func detectAgreementTemplateExt(data []byte) string {
	switch {
	case bytes.HasPrefix(data, []byte("%PDF-")):
		return ".pdf"
	case len(data) >= len(agreementOLE2Magic) && bytes.Equal(data[:len(agreementOLE2Magic)], agreementOLE2Magic):
		return ".doc"
	case len(data) >= len(agreementZipMagic) && bytes.Equal(data[:len(agreementZipMagic)], agreementZipMagic):
		return ".docx"
	default:
		return ""
	}
}

// agreementTemplateScopeLockKey 返回同适用范围串行化锁键。
func agreementTemplateScopeLockKey(scopeType, scopeValue string) string {
	return scopeType + ":" + scopeValue
}

// agreementTemplateAdvisoryLock 在事务内串行化同 scope 的版本分配 / 启用切换。
func agreementTemplateAdvisoryLock(tx *gorm.DB, scopeType, scopeValue string) error {
	return tx.Exec("SELECT pg_advisory_xact_lock(hashtext(?), hashtext('agreement_templates'))",
		agreementTemplateScopeLockKey(scopeType, scopeValue)).Error
}

func isAgreementUniqueViolation(err error) bool {
	if err == nil {
		return false
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "23505") || strings.Contains(msg, "duplicate key")
}

// ListAgreementTemplates GET /api/admin/agreement-templates
func ListAgreementTemplates(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	if page < 1 {
		page = 1
	}
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", strconv.Itoa(agreementTemplatePageSize)))
	pageSize = clampPageSize(pageSize, agreementTemplatePageSize, maxPageSize)

	query := db.Model(&models.AgreementTemplate{})
	var total int64
	if err := query.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询协议模板失败，请稍后重试"})
		return
	}
	var templates []models.AgreementTemplate
	if err := query.Order("scope_type ASC, scope_value ASC, version DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).Find(&templates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询协议模板失败，请稍后重试"})
		return
	}
	list := make([]gin.H, 0, len(templates))
	for i := range templates {
		list = append(list, agreementTemplatePayload(&templates[i]))
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"list":     list,
		"total":    total,
		"page":     page,
		"pageSize": pageSize,
	}})
}

// CreateAgreementTemplate POST /api/admin/agreement-templates
//
// multipart：file（.doc/.docx/.pdf，≤20MiB，按扩展名 + magic-byte 双校验）、
// scope_value（full|reduced|zero|all，缺省 all）、title。
// 落库为未启用草稿；docx 必须含必需占位符；非法输入一律显式 400。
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
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请上传协议模板文件（支持 .doc / .docx / .pdf）"})
		return
	}
	fileName := fileHeader.Filename
	ext := strings.ToLower(path.Ext(fileName))
	if _, ok := agreementTemplateExtMIME[ext]; !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板仅支持 .doc / .docx / .pdf 格式"})
		return
	}
	if fileHeader.Size > agreementTemplateMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件超过 20MB 上限，请压缩后重试"})
		return
	}
	src, err := fileHeader.Open()
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	defer src.Close()
	data, err := readAllLimited(src, agreementTemplateMaxBytes)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "读取上传文件失败，请重试"})
		return
	}
	if len(data) > agreementTemplateMaxBytes {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件超过 20MB 上限，请压缩后重试"})
		return
	}

	// magic-byte 判定：不信扩展名；内容与扩展名必须一致。
	detectedExt := detectAgreementTemplateExt(data)
	if detectedExt == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件内容无法识别，请上传有效的 .doc / .docx / .pdf 文件"})
		return
	}
	if detectedExt != ext {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "模板文件内容与扩展名不匹配，请重新导出后上传"})
		return
	}

	var tokens []string
	if ext == ".docx" {
		parsed, tokErr := services.ExtractAgreementTokens(data)
		if tokErr != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40003,
				"message": "模板文件无效：必须是包含 word/document.xml 的 .docx 文件",
				"data":    gin.H{"detail": tokErr.Error()},
			})
			return
		}
		missing := missingAgreementTokens(parsed)
		if len(missing) > 0 {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40003,
				"message": "模板缺少必需占位符：" + strings.Join(missing, "、"),
				"data":    gin.H{"missing_tokens": missing},
			})
			return
		}
		tokens = parsed
	}

	id := newAgreementID()
	storageKey := services.AgreementTemplateKey(id, ext)
	sha := sha256Hex(data)
	storage, storageErr := services.NewAgreementFileStorage()
	if storageErr != nil {
		log.Printf("[AgreementTemplate] private storage unavailable: id=%s err=%v", id, storageErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件保存失败，请稍后重试"})
		return
	}
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(data), agreementTemplateExtMIME[ext]); err != nil {
		log.Printf("[AgreementTemplate] upload template storage failed: key=%s err=%v", storageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件保存失败，请稍后重试"})
		return
	}

	var tokenSetStr *string
	if ext == ".docx" {
		encoded, _ := json.Marshal(tokens)
		s := string(encoded)
		tokenSetStr = &s
	}

	var template models.AgreementTemplate
	conflict := false
	err = db.Transaction(func(tx *gorm.DB) error {
		if lockErr := agreementTemplateAdvisoryLock(tx, models.AgreementScopeTypeDepositTier, scopeValue); lockErr != nil {
			return lockErr
		}
		var maxVersion int
		if scanErr := tx.Model(&models.AgreementTemplate{}).
			Where("scope_type = ? AND scope_value = ?", models.AgreementScopeTypeDepositTier, scopeValue).
			Select("COALESCE(MAX(version), 0)").Scan(&maxVersion).Error; scanErr != nil {
			return scanErr
		}
		now := time.Now()
		template = models.AgreementTemplate{
			ID:         id,
			ScopeType:  models.AgreementScopeTypeDepositTier,
			ScopeValue: scopeValue,
			Version:    maxVersion + 1,
			Title:      title,
			StorageKey: storageKey,
			FileName:   fileName,
			FileSize:   int64(len(data)),
			FileSHA256: sha,
			TokenSet:   tokenSetStr,
			IsEnabled:  false,
			CreatedBy:  middleware.GetUserID(ctx),
			CreatedAt:  now,
			UpdatedAt:  now,
		}
		if createErr := tx.Create(&template).Error; createErr != nil {
			if isAgreementUniqueViolation(createErr) {
				conflict = true
				return errAgreementEnableConflict
			}
			return createErr
		}
		return nil
	})
	if err != nil {
		// #3427 Low（Audit Round 1）：事务失败不得留下孤儿私有对象/媒体注册记录。
		if delErr := storage.Delete(ctx, storageKey); delErr != nil {
			log.Printf("[AgreementTemplate] cleanup orphan template object failed: key=%s err=%v", storageKey, delErr)
		}
		if conflict || errors.Is(err, errAgreementEnableConflict) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该适用范围模板版本冲突，请刷新后重试"})
			return
		}
		log.Printf("[AgreementTemplate] create template failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板保存失败，请稍后重试"})
		return
	}
	// 仅事务提交成功后登记媒体资产，避免失败事务留下孤儿注册记录。
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementTemplate, id, int64(len(data)), "document"); err != nil {
		log.Printf("[AgreementTemplate] register template asset failed: key=%s err=%v", storageKey, err)
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": agreementTemplatePayload(&template)})
}

func parseAgreementReplaceFlag(c *gin.Context) bool {
	raw := strings.TrimSpace(c.Query("replace"))
	if raw == "" {
		raw = strings.TrimSpace(c.PostForm("replace"))
	}
	if raw == "" && strings.Contains(strings.ToLower(c.ContentType()), "application/json") {
		var body struct {
			Replace interface{} `json:"replace"`
		}
		if err := c.ShouldBindJSON(&body); err == nil {
			switch v := body.Replace.(type) {
			case bool:
				return v
			case float64:
				return v != 0
			case string:
				raw = strings.TrimSpace(v)
			}
		}
	}
	switch strings.ToLower(raw) {
	case "1", "true", "yes", "on":
		return true
	default:
		return false
	}
}

// agreementEnableGuard 在启用事务内：advisory lock 串行化同范围 + 冲突判定。
// 单点函数便于 R12 变异验证（去掉锁与 409 分支 → 并发/冲突用例必红）。
func agreementEnableGuard(tx *gorm.DB, template *models.AgreementTemplate, replace bool) error {
	if err := agreementTemplateAdvisoryLock(tx, template.ScopeType, template.ScopeValue); err != nil {
		return err
	}
	if replace {
		return nil
	}
	var otherEnabled int64
	if err := tx.Model(&models.AgreementTemplate{}).
		Where("scope_type = ? AND scope_value = ? AND is_enabled = ? AND id <> ?",
			template.ScopeType, template.ScopeValue, true, template.ID).
		Count(&otherEnabled).Error; err != nil {
		return err
	}
	if otherEnabled > 0 {
		return errAgreementEnableConflict
	}
	return nil
}

// EnableAgreementTemplate POST /api/admin/agreement-templates/:id/enable
//
// replace=0（默认）：同范围已有其它启用版本 → 409 + 40900；replace=1：同事务
// 内先停旧再启用新。仅 docx 可启用（pdf/doc 上传即归档，启用 400 + 40003）。
func EnableAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var template models.AgreementTemplate
	if err := db.Where("id = ?", c.Param("id")).First(&template).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "协议模板不存在"})
		return
	}
	if agreementTemplateExt(&template) != ".docx" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "该格式不支持实例生成：仅 .docx 模板可启用"})
		return
	}
	replace := parseAgreementReplaceFlag(c)

	conflict := false
	err := db.Transaction(func(tx *gorm.DB) error {
		if guardErr := agreementEnableGuard(tx, &template, replace); guardErr != nil {
			if errors.Is(guardErr, errAgreementEnableConflict) {
				conflict = true
			}
			return guardErr
		}
		now := time.Now()
		if replace {
			if updateErr := tx.Model(&models.AgreementTemplate{}).
				Where("scope_type = ? AND scope_value = ? AND is_enabled = ? AND id <> ?",
					template.ScopeType, template.ScopeValue, true, template.ID).
				Updates(map[string]interface{}{
					"is_enabled":  false,
					"disabled_at": now,
					"updated_at":  now,
				}).Error; updateErr != nil {
				return updateErr
			}
		}
		if updateErr := tx.Model(&models.AgreementTemplate{}).Where("id = ?", template.ID).
			Updates(map[string]interface{}{
				"is_enabled":  true,
				"enabled_at":  now,
				"disabled_at": nil,
				"updated_at":  now,
			}).Error; updateErr != nil {
			if isAgreementUniqueViolation(updateErr) {
				conflict = true
				return errAgreementEnableConflict
			}
			return updateErr
		}
		return nil
	})
	if err != nil {
		if conflict || errors.Is(err, errAgreementEnableConflict) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该适用范围已有启用版本，请确认后使用替换方式重新启用"})
			return
		}
		log.Printf("[AgreementTemplate] enable template failed: id=%s err=%v", template.ID, err)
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
// 停用后历史版本只读可查（不删除行；enabled_at 保留）。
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
		Updates(map[string]interface{}{
			"is_enabled":  false,
			"disabled_at": now,
			"updated_at":  now,
		}).Error; err != nil {
		log.Printf("[AgreementTemplate] disable template failed: id=%s err=%v", template.ID, err)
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
// 鉴权回模板原件字节；私有存储读取失败 → 500（禁止空体 200）。
func DownloadAgreementTemplate(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var template models.AgreementTemplate
	if err := db.Where("id = ?", c.Param("id")).First(&template).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "协议模板不存在"})
		return
	}
	storage, storageErr := services.NewAgreementFileStorage()
	if storageErr != nil {
		log.Printf("[AgreementTemplate] private storage unavailable: id=%s err=%v", template.ID, storageErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件读取失败，请稍后重试"})
		return
	}
	data, err := storage.Read(ctx, template.StorageKey)
	if err != nil {
		log.Printf("[AgreementTemplate] read template file failed: key=%s err=%v", template.StorageKey, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "模板文件读取失败，请稍后重试"})
		return
	}
	contentType := agreementTemplateExtMIME[agreementTemplateExt(&template)]
	if contentType == "" {
		contentType = http.DetectContentType(data)
	}
	writeAgreementDownload(c, data, contentType, agreementTemplateFileName(&template))
}
