package handlers

import (
	"archive/zip"
	"context"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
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

var importSessions = make(map[string]*ImportSession)

type PropertyResolution struct {
	PropertyID        string       `json:"property_id"`
	PropertyName      string       `json:"property_name"`
	PropertyCaption   string       `json:"property_caption"`
	Value             string       `json:"value"`
	Status            string       `json:"status"`
	ResolvedValue     string       `json:"resolved_value,omitempty"`
	ScopeType         string       `json:"scope_type"`
	ScopeCategoryID   string       `json:"scope_category_id,omitempty"`
	ScopeCategoryName string       `json:"scope_category_name,omitempty"`
	ScopeParentValue  string       `json:"scope_parent_value,omitempty"`
	ExistingOptions   []OptionItem `json:"existing_options,omitempty"`
}

type OptionItem struct {
	Value     string `json:"value"`
	Status    string `json:"status,omitempty"`
	Frequency int    `json:"frequency,omitempty"`
}

type ImportSession struct {
	ID          string
	TenantID    string
	Instruments []map[string]interface{}
	Images      map[string][]string
	CreatedAt   time.Time
}

type RowValidation struct {
	Row    int                    `json:"row"`
	SN     string                 `json:"sn"`
	Fields map[string]interface{} `json:"fields"`
	Errors []string               `json:"errors,omitempty"`
	Valid  bool                   `json:"valid"`
	Images []string               `json:"images,omitempty"`
}

type PropertyResolutionReq struct {
	PropertyName  string `json:"property_name" binding:"required"`
	Value         string `json:"value" binding:"required"`
	CategoryID    string `json:"category_id,omitempty"`
	ParentValue   string `json:"parent_value,omitempty"`
	Action        string `json:"action" binding:"required"`
	ResolvedValue string `json:"resolved_value,omitempty"`
}

// DownloadCSVTemplate generates a CSV template with dynamic property columns
// GET /api/instruments/import/template
func DownloadCSVTemplate(c *gin.Context) {
	db := database.GetDB().WithContext(c.Request.Context())

	var properties []models.Property
	// #2251：属性为平台级共享资源，不得按操作者 tenant 过滤（否则商户管理员查空）
	db.Where("status = ?", "active").Find(&properties)

	headers := []string{"识别码*", "分类名称*", "网点名称*", "级别名称*", "描述", "原价", "日租金", "押金", "逾期租金"}

	for _, prop := range properties {
		headers = append(headers, prop.Caption)
	}

	c.Header("Content-Type", "text/csv; charset=utf-8")
	c.Header("Content-Disposition", "attachment; filename=\"instrument_import_template.csv\"")

	c.Writer.Write([]byte{0xEF, 0xBB, 0xBF})

	writer := csv.NewWriter(c.Writer)
	writer.Write(headers)

	sampleData := []string{"SN001", "钢琴", "北京旗舰店", "入门", "测试描述", "", "", "", "", ""}
	for range properties {
		sampleData = append(sampleData, "")
	}
	writer.Write(sampleData)

	notes := []string{
		"说明:",
		"- 识别码为必填项，且不可重复",
		"- 分类名称、网点名称、级别名称必须与系统中的名称完全一致",
		"- 带星号(*)的列为必填项",
		"- 动态属性列根据系统属性配置自动生成",
		"- 图片文件命名格式: 识别码_序号.jpg (如 SN001_1.jpg)",
	}
	for _, note := range notes {
		writer.Write([]string{note})
	}

	writer.Flush()
}

// PreviewBatchImport parses CSV file and validates rows
// POST /api/instruments/batch-import/preview
func PreviewBatchImport(c *gin.Context) {
	tenantID := middleware.GetTenantID(c.Request.Context())
	if tenantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "当前账号缺少商户上下文，请重新登录"})
		return
	}

	file, header, err := c.Request.FormFile("file")
	if err != nil {
		log.Printf("[BatchImport] file upload failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "文件上传失败，请重试"})
		return
	}
	defer file.Close()

	if !strings.HasSuffix(strings.ToLower(header.Filename), ".csv") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "仅支持逗号分隔（.csv）文件"})
		return
	}

	reader := csv.NewReader(file)
	records, err := reader.ReadAll()
	if err != nil {
		log.Printf("[BatchImport] parse csv failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "解析 CSV 文件失败，请检查格式后重试"})
		return
	}

	if len(records) < 2 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40005, "message": "CSV 文件为空或没有数据行"})
		return
	}

	csvHeaders := records[0]
	if len(csvHeaders) > 0 {
		csvHeaders[0] = strings.TrimPrefix(csvHeaders[0], "\ufeff")
	}
	db := database.GetDB().WithContext(c.Request.Context())

	var properties []models.Property
	// #2251：属性为平台级共享资源，不得按操作者 tenant 过滤（否则商户管理员查空）
	db.Where("status = ?", "active").Find(&properties)
	propNameMap := make(map[string]string)
	for _, prop := range properties {
		propNameMap[prop.Caption] = prop.Name
	}

	existingSNs := make(map[string]bool)
	var existingInstruments []models.Instrument
	db.Where("tenant_id = ?", tenantID).Select("sn").Find(&existingInstruments)
	for _, inst := range existingInstruments {
		if inst.SN != "" {
			existingSNs[inst.SN] = true
		}
	}

	seenSNs := make(map[string]int)
	var validations []RowValidation
	validCount := 0
	errorCount := 0

	for i, record := range records[1:] {
		rowNum := i + 2
		if isEmptyRow(record) {
			continue
		}

		fields := make(map[string]interface{})
		var errors []string
		sn := ""
		categoryName := ""
		siteName := ""
		levelName := ""

		for j, val := range record {
			if j >= len(csvHeaders) {
				break
			}
			val = strings.TrimSpace(val)
			headerLower := strings.TrimSpace(csvHeaders[j])

			switch headerLower {
			case "识别码*", "识别码", "sn", "serial_number":
				sn = val
				fields["sn"] = val
			case "分类名称*", "分类名称", "分类", "类别", "category_name":
				categoryName = val
				fields["category_name"] = val
			case "网点名称*", "网点名称", "存放网点", "site_name":
				siteName = val
				fields["site_name"] = val
			case "级别名称*", "级别名称", "级别", "等级", "level_name":
				levelName = val
				fields["level_name"] = val
			case "描述", "备注", "description":
				fields["description"] = val
			case "日租金", "base_daily_rate", "daily_rate":
				if val != "" {
					fields["base_daily_rate"] = val
				}
			case "押金", "deposit":
				if val != "" {
					fields["deposit"] = val
				}
			case "逾期租金", "逾期日费", "overdue_daily_fee":
				if val != "" {
					fields["overdue_daily_fee"] = val
				}
			case "原价", "total_price":
				if val != "" {
					fields["total_price"] = val
				}
			default:
				if val != "" {
					propName := propNameMap[headerLower]
					if propName != "" {
						fields["prop_"+propName] = val
					} else {
						fields[headerLower] = val
					}
				}
			}
		}

		if sn == "" {
			errors = append(errors, "识别码不能为空")
		} else if existingSNs[sn] {
			errors = append(errors, fmt.Sprintf("识别码 '%s' 已存在", sn))
		} else if prevRow, exists := seenSNs[sn]; exists {
			errors = append(errors, fmt.Sprintf("识别码 '%s' 与第 %d 行重复", sn, prevRow))
		} else {
			seenSNs[sn] = rowNum
		}

		if categoryName == "" {
			errors = append(errors, "分类名称不能为空")
		} else {
			catID, err := lookupCategoryID(categoryName)
			if err != nil {
				errors = append(errors, fmt.Sprintf("分类 '%s' 不存在", categoryName))
			} else {
				fields["category_id"] = catID
			}
		}

		if siteName == "" {
			errors = append(errors, "网点名称不能为空")
		} else {
			siteID, err := lookupSiteID(siteName, db, tenantID)
			if err != nil {
				errors = append(errors, fmt.Sprintf("网点 '%s' 不存在", siteName))
			} else {
				fields["site_id"] = siteID
			}
		}

		if levelName != "" {
			levelID, err := lookupLevelID(levelName, db, tenantID)
			if err != nil {
				fields["_warning_level"] = fmt.Sprintf("级别 '%s' 不存在", levelName)
			} else {
				fields["level_id"] = levelID
			}
		}

		valid := len(errors) == 0
		if valid {
			validCount++
		} else {
			errorCount++
		}

		validations = append(validations, RowValidation{
			Row:    rowNum,
			SN:     sn,
			Fields: fields,
			Errors: errors,
			Valid:  valid,
		})
	}

	resolutions := buildPropertyResolutions(validations, properties, db, tenantID)

	sessionID := uuid.New().String()
	importSessions[sessionID] = &ImportSession{
		ID:          sessionID,
		TenantID:    tenantID,
		Instruments: convertValidationsToMaps(validations),
		Images:      make(map[string][]string),
		CreatedAt:   time.Now(),
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"session_id":           sessionID,
			"total_count":          len(validations),
			"valid_count":          validCount,
			"error_count":          errorCount,
			"rows":                 validations,
			"can_import":           validCount > 0,
			"csv_headers":          csvHeaders,
			"property_resolutions": resolutions,
		},
	})
}

// UploadBatchMedia handles ZIP media upload and matches images to instruments
// POST /api/instruments/batch-import/media
func UploadBatchMedia(c *gin.Context) {
	ctx := c.Request.Context()
	storage := services.NewMediaStorage()
	sessionID := c.PostForm("session_id")
	session, exists := importSessions[sessionID]
	if !exists || session.TenantID != middleware.GetTenantID(ctx) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "导入会话不存在或已失效，请重新上传文件"})
		return
	}

	file, header, err := c.Request.FormFile("file")
	if err != nil {
		log.Printf("[BatchImport] file upload failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "文件上传失败，请重试"})
		return
	}
	defer file.Close()

	if !strings.HasSuffix(strings.ToLower(header.Filename), ".zip") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "仅支持压缩包（.zip）文件"})
		return
	}

	tempDir := filepath.Join(os.TempDir(), "tuneloop-import", sessionID)
	os.MkdirAll(tempDir, 0755)
	defer os.RemoveAll(tempDir)

	zipReader, err := zip.NewReader(file.(io.ReaderAt), header.Size)
	if err != nil {
		log.Printf("[BatchImport] read zip failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "读取压缩包失败，请检查文件后重试"})
		return
	}

	imageMap := make(map[string][]string)
	var unmatchedFiles []string
	var totalImages int

	snSet := make(map[string]bool)
	for _, inst := range session.Instruments {
		if sn, ok := inst["sn"].(string); ok && sn != "" {
			snSet[sn] = true
		}
	}

	for _, f := range zipReader.File {
		if f.FileInfo().IsDir() || !isImageFile(f.Name) {
			continue
		}

		totalImages++
		baseName := filepath.Base(f.Name)
		nameWithoutExt := strings.TrimSuffix(baseName, filepath.Ext(baseName))

		parts := strings.SplitN(nameWithoutExt, "_", 2)
		sn := parts[0]

		if snSet[sn] {
			rc, err := f.Open()
			if err != nil {
				continue
			}

			imgFileName := fmt.Sprintf("%s_%d%s", uuid.New().String()[:8], time.Now().UnixNano(), filepath.Ext(baseName))
			// #1995：导入暂存图经 MediaStorage 抽象（key=batch/{sessionID}/{file}），
			// 不再直写 ./uploads/batch。
			imgKey := "batch/" + sessionID + "/" + imgFileName

			if err := storage.Upload(ctx, imgKey, rc, contentTypeForKey(imgKey)); err != nil {
				rc.Close()
				log.Printf("[BatchImport] stage image %s failed: %v", imgKey, err)
				continue
			}
			rc.Close()

			imgPath, uerr := storage.GetURL(ctx, imgKey)
			if uerr != nil || imgPath == "" {
				imgPath = "/uploads/media/" + imgKey
			}
			imageMap[sn] = append(imageMap[sn], imgPath)
		} else {
			unmatchedFiles = append(unmatchedFiles, baseName)
		}
	}

	session.Images = imageMap

	matchedCount := 0
	for _, images := range imageMap {
		matchedCount += len(images)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"session_id":      sessionID,
			"total_images":    totalImages,
			"matched_count":   matchedCount,
			"unmatched_count": len(unmatchedFiles),
			"unmatched_files": unmatchedFiles,
			"matched_sn_list": getKeys(imageMap),
		},
	})
}

// ExecuteBatchImport creates instruments from validated preview data
// POST /api/instruments/batch-import
func ExecuteBatchImport(c *gin.Context) {
	var req struct {
		SessionID           string                  `json:"session_id" binding:"required"`
		PropertyResolutions []PropertyResolutionReq `json:"property_resolutions"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": bindmsg.MessageScoped("instrument_batch_import", err)})
		return
	}

	session, exists := importSessions[req.SessionID]
	if !exists {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "导入会话不存在或已失效，请重新上传文件"})
		return
	}

	if time.Since(session.CreatedAt) > 30*time.Minute {
		delete(importSessions, req.SessionID)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "导入会话已过期（超过 30 分钟），请重新上传文件"})
		return
	}

	// Build resolution lookup: key = property_name:value:category_id:parent_value -> action+resolved_value
	resolutionMap := make(map[string]PropertyResolutionReq)
	for _, r := range req.PropertyResolutions {
		key := r.PropertyName + ":" + r.Value + ":" + r.CategoryID + ":" + r.ParentValue
		resolutionMap[key] = r
	}

	db := database.GetDB().WithContext(c.Request.Context())
	userID := middleware.GetUserID(c.Request.Context())

	type ImportResult struct {
		ID           string `json:"id"`
		SN           string `json:"sn"`
		CategoryName string `json:"category_name"`
		Status       string `json:"status"`
		Error        string `json:"error,omitempty"`
	}

	var properties []models.Property
	// #2251：属性为平台级共享资源（同上），不按导入会话 tenant 过滤
	db.Where("status = ?", "active").Find(&properties)
	propByName := make(map[string]models.Property)
	propByID := make(map[string]models.Property)
	for _, p := range properties {
		propByName[p.Name] = p
		propByID[p.ID] = p
	}

	var results []ImportResult
	successCount := 0
	failCount := 0

	for _, instData := range session.Instruments {
		sn, _ := instData["sn"].(string)
		result := ImportResult{SN: sn}
		categoryID, _ := instData["category_id"].(string)

		// Build row property values for scope matching
		rowPropValues := make(map[string]string)
		for k, v := range instData {
			if strings.HasPrefix(k, "prop_") {
				propName := strings.TrimPrefix(k, "prop_")
				if val, ok := v.(string); ok && val != "" {
					rowPropValues[propName] = val
				}
			}
		}

		type propScope struct {
			categoryID string
			parentVal  string
		}
		propScopeMap := make(map[string]propScope)
		for propName := range rowPropValues {
			if p, ok := propByName[propName]; ok {
				var ps propScope
				if p.ScopeType == "category" && p.RelatedCategoryID != nil && categoryID != "" {
					ps.categoryID = categoryID
				} else if p.ScopeType == "property" && p.RelatedPropertyID != nil {
					if parentProp, ok2 := propByID[*p.RelatedPropertyID]; ok2 {
						if pv, ok3 := rowPropValues[parentProp.Name]; ok3 {
							ps.parentVal = pv
						}
					}
				}
				propScopeMap[propName] = ps
			}
		}

		for propName := range rowPropValues {
			ps := propScopeMap[propName]
			key := propName + ":" + rowPropValues[propName] + ":" + ps.categoryID + ":" + ps.parentVal
			if res, ok := resolutionMap[key]; ok && res.Action == "use_existing" && res.ResolvedValue != "" {
				rowPropValues[propName] = res.ResolvedValue
			}
		}

		err := db.Transaction(func(tx *gorm.DB) error {
			instrument := models.Instrument{
				TenantID:       session.TenantID,
				SN:             sn,
				StockStatus:    "available",
				Images:         "[]",
				Specifications: "{}",
				Pricing:        "{}",
			}

			if catID, ok := instData["category_id"].(string); ok && catID != "" {
				instrument.CategoryID = &catID
				var cat struct{ Name string }
				if err := tx.Table("categories").Where("id = ?", catID).Select("name").First(&cat).Error; err == nil {
					instrument.CategoryName = cat.Name
				}
			}

			if siteID, ok := instData["site_id"].(string); ok && siteID != "" {
				if siteUUID, err := uuid.Parse(siteID); err == nil {
					instrument.SiteID = &siteUUID
					// #1894: imported instruments must carry the site org, same
					// as the single-create path (ApplyOrgScope visibility).
					instrument.OrgID = resolveSiteOrg(tx, siteID)
				}
			}

			if levelID, ok := instData["level_id"].(string); ok && levelID != "" {
				if parsedID, err := uuid.Parse(levelID); err == nil {
					instrument.LevelID = &parsedID
					var level models.InstrumentLevel
					if err := tx.Where("id = ?", levelID).First(&level).Error; err == nil {
						instrument.LevelName = level.Caption
					}
				}
			}

			if desc, ok := instData["description"].(string); ok {
				instrument.Description = desc
			}

			if images, exists := session.Images[sn]; exists && len(images) > 0 {
				imagesJSON, _ := json.Marshal(images)
				instrument.Images = string(imagesJSON)
			}

			props := make(map[string]interface{})
			for propName, val := range rowPropValues {
				if val != "" {
					props[propName] = []string{val}
				}
			}

			if len(props) > 0 {
				propsJSON, _ := json.Marshal(props)
				instrument.Specifications = string(propsJSON)
			}

			// Handle optional pricing fields
			if rateStr, ok := instData["base_daily_rate"].(string); ok && rateStr != "" {
				if rate, err := strconv.ParseFloat(rateStr, 64); err == nil {
					instrument.BaseDailyRate = models.ToCentsPtr(&rate)
				}
			}
			if instrument.BaseDailyRate == nil || *instrument.BaseDailyRate <= 0 {
				return fmt.Errorf("日租金未填或无效：CSV 中「日租金」列必须填入大于 0 的金额")
			}
			if priceStr, ok := instData["total_price"].(string); ok && priceStr != "" {
				if price, err := strconv.ParseFloat(priceStr, 64); err == nil {
					instrument.TotalPrice = models.ToCentsPtr(&price)
				}
			}
			pricingMap := map[string]float64{}
			loadPricingField := func(key string) {
				if valStr, ok := instData[key].(string); ok && valStr != "" {
					if val, err := strconv.ParseFloat(valStr, 64); err == nil {
						pricingMap[key] = val
					}
				}
			}
			loadPricingField("deposit")
			loadPricingField("overdue_daily_fee")
			if len(pricingMap) > 0 {
				existingPricing := map[string]interface{}{}
				if instrument.Pricing != "" && instrument.Pricing != "{}" {
					json.Unmarshal([]byte(instrument.Pricing), &existingPricing)
				}
				for k, v := range pricingMap {
					existingPricing[k] = v
				}
				pricingJSON, _ := json.Marshal(existingPricing)
				instrument.Pricing = string(pricingJSON)
			}

			if err := tx.Create(&instrument).Error; err != nil {
				return fmt.Errorf("failed to create instrument: %w", err)
			}

			result.ID = instrument.ID
			result.CategoryName = instrument.CategoryName

			// Compute pricing via CalculatePricing if base_daily_rate is set
			if instrument.BaseDailyRate != nil && *instrument.BaseDailyRate > 0 {
				var config models.MerchantPricingConfig
				if tx.Where("tenant_id = ?", session.TenantID).First(&config).Error == nil {
					totalPrice := 0.0
					if instrument.TotalPrice != nil {
						totalPrice = (*instrument.TotalPrice).ToYuan()
					}
					result := services.CalculatePricing((*instrument.BaseDailyRate).ToYuan(), totalPrice, config.Config, instrument.PricingOverrides, instrument.Pricing)
					// Merge the manual daily_rent + overdue fallback keys that the
					// rent-setting page reads (GetRentSetting reads
					// pricing.daily_rent; CalculatePricing only emits
					// base_daily_rate) — #1696. CSV deposit/overdue_daily_fee
					// (already in instrument.Pricing via pricingMap) are
					// preserved by merging instrument.Pricing in first.
					var merged map[string]interface{}
					raw, _ := json.Marshal(result)
					json.Unmarshal(raw, &merged)
					// Re-apply CSV pricingMap keys (CalculatePricing drops them).
					if instrument.Pricing != "" && instrument.Pricing != "{}" {
						var csvPricing map[string]interface{}
						json.Unmarshal([]byte(instrument.Pricing), &csvPricing)
						for k, v := range csvPricing {
							merged[k] = v
						}
					}
					// #1750: pricing JSONB 金额为元语义——BaseDailyRate 是 Cents(分)，
					// 必须 ToYuan 再写（此前分直写导致首页列表价格 100 倍错）。
					merged["daily_rent"] = (*instrument.BaseDailyRate).ToYuan()
					if _, hasOverdue := merged["overdue_daily_fee"]; !hasOverdue {
						merged["overdue_daily_fee"] = (*instrument.BaseDailyRate).ToYuan() // fallback = daily rent
					}
					pricingJSON, _ := json.Marshal(merged)
					tx.Model(&instrument).Update("pricing", string(pricingJSON))
				}
			}

			if len(props) > 0 {
				if err := processPropertiesWithScope(tx, instrument.ID, session.TenantID, userID, props, categoryID, rowPropValues); err != nil {
					log.Printf("[WARN] Properties processing failed for %s: %v", sn, err)
				}
			}

			return nil
		})

		if err != nil {
			result.Status = "failed"
			result.Error = err.Error()
			failCount++
		} else {
			result.Status = "success"
			successCount++
		}

		results = append(results, result)
	}

	delete(importSessions, req.SessionID)

	// #1995：经 MediaStorage 抽象清理导入暂存（key 前缀 batch/{session}/）。
	if err := services.NewMediaStorage().DeletePrefix(c.Request.Context(), "batch/"+req.SessionID+"/"); err != nil {
		log.Printf("[BatchImport] cleanup staging failed: %v", err)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"total":         len(results),
			"success_count": successCount,
			"fail_count":    failCount,
			"results":       results,
		},
	})
}

func isEmptyRow(record []string) bool {
	for _, field := range record {
		if strings.TrimSpace(field) != "" {
			return false
		}
	}
	return true
}

func convertValidationsToMaps(validations []RowValidation) []map[string]interface{} {
	var result []map[string]interface{}
	for _, v := range validations {
		m := make(map[string]interface{})
		for k, val := range v.Fields {
			m[k] = val
		}
		m["sn"] = v.SN
		m["_row"] = v.Row
		m["_valid"] = v.Valid
		if len(v.Errors) > 0 {
			m["_errors"] = v.Errors
		}
		result = append(result, m)
	}
	return result
}

func buildPropertyResolutions(validations []RowValidation, properties []models.Property, db *gorm.DB, tenantID string) []PropertyResolution {
	propByName := make(map[string]models.Property)
	propByID := make(map[string]models.Property)
	for _, p := range properties {
		propByName[p.Name] = p
		propByID[p.ID] = p
	}

	unscopedDB := database.GetDB()
	categoryNames := make(map[string]string)

	seen := make(map[string]bool)
	var resolutions []PropertyResolution

	for _, row := range validations {
		categoryID, _ := row.Fields["category_id"].(string)

		rowPropValues := make(map[string]string)
		for k, v := range row.Fields {
			if strings.HasPrefix(k, "prop_") {
				propName := strings.TrimPrefix(k, "prop_")
				if val, ok := v.(string); ok && val != "" {
					rowPropValues[propName] = val
				}
			}
		}

		if len(rowPropValues) == 0 {
			continue
		}

		for propName, value := range rowPropValues {
			prop, ok := propByName[propName]
			if !ok {
				continue
			}

			scopeCategoryID := ""
			scopeParentValue := ""
			if prop.ScopeType == "category" && prop.RelatedCategoryID != nil && categoryID != "" {
				scopeCategoryID = categoryID
			} else if prop.ScopeType == "property" && prop.RelatedPropertyID != nil {
				if parentProp, ok2 := propByID[*prop.RelatedPropertyID]; ok2 {
					if pv, ok3 := rowPropValues[parentProp.Name]; ok3 {
						scopeParentValue = pv
					}
				}
			}

			// Build unique key for dedup: if category/property scoped, same value under different scope
			// is a separate record
			resKey := propName + ":" + value + ":" + scopeCategoryID + ":" + scopeParentValue
			if seen[resKey] {
				continue
			}
			seen[resKey] = true

			r := PropertyResolution{
				PropertyID:      prop.ID,
				PropertyName:    propName,
				PropertyCaption: prop.Caption,
				Value:           value,
				ScopeType:       prop.ScopeType,
			}
			if scopeCategoryID != "" {
				r.ScopeCategoryID = scopeCategoryID
				if name, ok := categoryNames[scopeCategoryID]; ok {
					r.ScopeCategoryName = name
				} else {
					var cat struct{ Name string }
					if err := db.Table("categories").Select("name").Where("id = ?", scopeCategoryID).First(&cat).Error; err == nil {
						r.ScopeCategoryName = cat.Name
						categoryNames[scopeCategoryID] = cat.Name
					}
				}
			}
			if scopeParentValue != "" {
				r.ScopeParentValue = scopeParentValue
			}

			// Query property_options with scope awareness
			q := unscopedDB.Table("property_options").
				Where("property_name = ? AND value = ?", propName, value)
			if scopeCategoryID != "" {
				q = q.Where("scope_category_id = ?", scopeCategoryID)
			} else {
				q = q.Where("scope_category_id IS NULL")
			}
			if scopeParentValue != "" {
				q = q.Where("scope_parent_value = ?", scopeParentValue)
			} else {
				q = q.Where("scope_parent_value IS NULL")
			}

			var opt models.PropertyOption
			err := q.First(&opt).Error
			if err == nil {
				if opt.Alias != nil {
					// #2284：别名优先——合并后的源值可能仍标记 confirmed，
					// 但 alias 存在即应映射到目标值。
					r.Status = "alias"
					var aliasOption models.PropertyOption
					if err := unscopedDB.Where("id = ?", *opt.Alias).First(&aliasOption).Error; err == nil {
						r.ResolvedValue = aliasOption.Value
					} else {
						r.ResolvedValue = value
					}
				} else if opt.Status == "confirmed" {
					r.Status = "confirmed"
				} else if opt.Status == "pending" {
					r.Status = "pending"
				} else {
					r.Status = "pending"
				}
			} else {
				r.Status = "new"
			}

			// For new/pending values, query existing confirmed options (scoped same way)
			if r.Status == "new" || r.Status == "pending" {
				existingQ := unscopedDB.Table("property_options po").
					Select("po.value, po.status, COALESCE(ip_cnt.cnt, 0) AS frequency").
					Joins("LEFT JOIN (SELECT property_name, value, tenant_id, COUNT(*) AS cnt FROM instrument_properties WHERE tenant_id = ? GROUP BY property_name, value, tenant_id) ip_cnt ON ip_cnt.property_name = po.property_name AND ip_cnt.value = po.value AND ip_cnt.tenant_id = po.tenant_id",
						tenantID).
					Where("po.property_name = ? AND po.status = 'confirmed'", propName)
				if scopeCategoryID != "" {
					existingQ = existingQ.Where("po.scope_category_id = ?", scopeCategoryID)
				} else {
					existingQ = existingQ.Where("po.scope_category_id IS NULL")
				}
				if scopeParentValue != "" {
					existingQ = existingQ.Where("po.scope_parent_value = ?", scopeParentValue)
				} else {
					existingQ = existingQ.Where("po.scope_parent_value IS NULL")
				}
				existingQ = existingQ.Order("frequency DESC, po.value ASC").Limit(6)

				var existingOpts []struct {
					Value     string `json:"value"`
					Status    string `json:"status"`
					Frequency int    `json:"frequency"`
				}
				if err := existingQ.Find(&existingOpts).Error; err == nil {
					for _, eo := range existingOpts {
						r.ExistingOptions = append(r.ExistingOptions, OptionItem{
							Value:     eo.Value,
							Status:    eo.Status,
							Frequency: eo.Frequency,
						})
					}
				}
			}

			resolutions = append(resolutions, r)
		}
	}

	return resolutions
}

func getKeys(m map[string][]string) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	return keys
}

// Cleanup expired import sessions periodically
func init() {
	go func() {
		for {
			time.Sleep(5 * time.Minute)
			now := time.Now()
			for id, session := range importSessions {
				if now.Sub(session.CreatedAt) > 30*time.Minute {
					delete(importSessions, id)
					if err := services.NewMediaStorage().DeletePrefix(context.Background(), "batch/"+id+"/"); err != nil {
						log.Printf("[BatchImport] cleanup expired staging failed: %v", err)
					}
				}
			}
		}
	}()
}

// Legacy compatibility: BatchImportInstruments redirects to ExecuteBatchImport
func BatchImportInstruments(c *gin.Context) {
	tenantID := middleware.GetTenantID(c.Request.Context())
	if tenantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "当前账号缺少商户上下文，请重新登录"})
		return
	}

	file, header, err := c.Request.FormFile("file")
	if err != nil {
		log.Printf("[BatchImport] file upload failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "文件上传失败，请重试"})
		return
	}
	defer file.Close()

	if !strings.HasSuffix(strings.ToLower(header.Filename), ".zip") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "仅支持压缩包（.zip）文件"})
		return
	}

	zipReader, err := zip.NewReader(file.(io.ReaderAt), header.Size)
	if err != nil {
		log.Printf("[BatchImport] read zip failed: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "读取压缩包失败，请检查文件后重试"})
		return
	}

	csvData, _, errors := parseZIPArchive(zipReader)
	if len(errors) > 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40005, "message": "压缩包内容解析失败，请检查后重试", "errors": errors})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	mappedInstruments := mapNamesToIDs(csvData, nil, db, tenantID)

	type ImportResult struct {
		SN     string `json:"sn"`
		Status string `json:"status"`
		Error  string `json:"error,omitempty"`
	}

	var results []ImportResult
	successCount := 0
	failCount := 0

	for _, instData := range mappedInstruments {
		sn, _ := instData["sn"].(string)
		result := ImportResult{SN: sn}

		if instData["_error_category"] != nil || instData["_error_site"] != nil {
			result.Status = "failed"
			errMsgs := []string{}
			if e, ok := instData["_error_category"].(string); ok {
				errMsgs = append(errMsgs, e)
			}
			if e, ok := instData["_error_site"].(string); ok {
				errMsgs = append(errMsgs, e)
			}
			result.Error = strings.Join(errMsgs, "; ")
			failCount++
			results = append(results, result)
			continue
		}

		err := db.Transaction(func(tx *gorm.DB) error {
			instrument := models.Instrument{
				TenantID:       tenantID,
				SN:             sn,
				StockStatus:    "available",
				Images:         "[]",
				Specifications: "{}",
				Pricing:        "{}",
			}

			if catID, ok := instData["category_id"].(string); ok {
				instrument.CategoryID = &catID
				if catName, ok := instData["category_name"].(string); ok {
					instrument.CategoryName = catName
				}
			}
			if siteID, ok := instData["site_id"].(string); ok {
				if siteUUID, err := uuid.Parse(siteID); err == nil {
					instrument.SiteID = &siteUUID
					// #1894: imported instruments must carry the site org, same
					// as the single-create path (ApplyOrgScope visibility).
					instrument.OrgID = resolveSiteOrg(tx, siteID)
				}
			}
			if levelID, ok := instData["level_id"].(string); ok {
				if parsedID, err := uuid.Parse(levelID); err == nil {
					instrument.LevelID = &parsedID
				}
			}
			if desc, ok := instData["description"].(string); ok {
				instrument.Description = desc
			}

			// Handle optional pricing fields (legacy path)
			if rateStr, ok := instData["base_daily_rate"].(string); ok && rateStr != "" {
				if rate, err := strconv.ParseFloat(rateStr, 64); err == nil {
					instrument.BaseDailyRate = models.ToCentsPtr(&rate)
				}
			}
			if instrument.BaseDailyRate == nil || *instrument.BaseDailyRate <= 0 {
				return fmt.Errorf("日租金未填或无效：CSV 中「日租金」列必须填入大于 0 的金额")
			}
			pricingMap := map[string]float64{}
			for _, key := range []string{"deposit", "overdue_daily_fee"} {
				if valStr, ok := instData[key].(string); ok && valStr != "" {
					if val, err := strconv.ParseFloat(valStr, 64); err == nil {
						pricingMap[key] = val
					}
				}
			}
			if len(pricingMap) > 0 {
				json.Unmarshal([]byte(instrument.Pricing), &pricingMap)
				pricingJSON, _ := json.Marshal(pricingMap)
				instrument.Pricing = string(pricingJSON)
			}

			if err := tx.Create(&instrument).Error; err != nil {
				return err
			}

			if metadata, ok := instData["metadata"].(map[string]interface{}); ok && len(metadata) > 0 {
				propsJSON, _ := json.Marshal(metadata)
				instrument.Specifications = string(propsJSON)
				tx.Model(&instrument).Update("specifications", instrument.Specifications)
			}

			return nil
		})

		if err != nil {
			result.Status = "failed"
			result.Error = err.Error()
			failCount++
		} else {
			result.Status = "success"
			successCount++
		}
		results = append(results, result)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"total":         len(results),
			"success_count": successCount,
			"fail_count":    failCount,
			"results":       results,
		},
	})
}

func parseZIPArchive(zipReader *zip.Reader) ([]map[string]interface{}, []string, []string) {
	var csvData []map[string]interface{}
	var imageDirs []string
	var errors []string
	var csvFound bool

	imageDirMap := make(map[string]bool)

	for _, file := range zipReader.File {
		if strings.HasSuffix(strings.ToLower(file.Name), ".csv") {
			csvFound = true
			data, err := parseCSVFromZIP(file)
			if err != nil {
				errors = append(errors, fmt.Sprintf("Failed to parse CSV %s: %v", file.Name, err))
				continue
			}
			csvData = append(csvData, data...)
		}

		if isImageFile(file.Name) {
			dir := filepath.Dir(file.Name)
			if dir != "." {
				imageDirMap[dir] = true
			}
		}
	}

	for dir := range imageDirMap {
		imageDirs = append(imageDirs, dir)
	}

	if !csvFound {
		errors = append(errors, "No CSV file found in ZIP archive")
	}

	return csvData, imageDirs, errors
}

func parseCSVFromZIP(zipFile *zip.File) ([]map[string]interface{}, error) {
	csvReader, err := zipFile.Open()
	if err != nil {
		return nil, err
	}
	defer csvReader.Close()

	reader := csv.NewReader(csvReader)
	headers, err := reader.Read()
	if err != nil {
		return nil, fmt.Errorf("failed to read CSV headers: %w", err)
	}

	var data []map[string]interface{}
	lineNum := 1

	for {
		lineNum++
		record, err := reader.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, fmt.Errorf("error reading line %d: %w", lineNum, err)
		}

		isEmpty := true
		for _, field := range record {
			if strings.TrimSpace(field) != "" {
				isEmpty = false
				break
			}
		}
		if isEmpty {
			continue
		}

		row := make(map[string]interface{})
		metadata := make(map[string]interface{})

		for i, header := range headers {
			if i < len(record) {
				value := strings.TrimSpace(record[i])
				switch strings.ToLower(header) {
				case "sn", "识别码", "serial_number":
					row["sn"] = value
				case "category_name", "分类名称", "类别":
					row["category_name"] = value
				case "site_name", "网点名称", "存放网点":
					row["site_name"] = value
				case "level_name", "级别名称", "等级":
					row["level_name"] = value
				case "description", "描述", "备注":
					row["description"] = value
				default:
					if value != "" {
						metadata[header] = value
					}
				}
			}
		}

		if len(metadata) > 0 {
			row["metadata"] = metadata
		}

		data = append(data, row)
	}

	return data, nil
}

func lookupCategoryID(name string) (string, error) {
	var category struct{ ID string }
	err := database.GetDB().Table("categories").Where("name = ?", name).Select("id").First(&category).Error
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			return "", fmt.Errorf("category not found: %s", name)
		}
		return "", err
	}
	return category.ID, nil
}

// #1894: resolve a site's org so imported instruments carry the same org_id as
// the single-create path (site-scoped staff visibility via ApplyOrgScope).
func resolveSiteOrg(db *gorm.DB, siteID string) *string {
	var site models.Site
	if err := db.Select("org_id").Where("id = ?", siteID).First(&site).Error; err != nil || site.OrgID == "" {
		return nil
	}
	orgID := site.OrgID
	return &orgID
}

func lookupSiteID(name string, db *gorm.DB, tenantID string) (string, error) {
	var site struct{ ID string }
	err := db.Table("sites").Where("name = ? AND tenant_id = ?", name, tenantID).Select("id").First(&site).Error
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			return "", fmt.Errorf("site not found: %s", name)
		}
		return "", err
	}
	return site.ID, nil
}

func lookupLevelID(name string, db *gorm.DB, tenantID string) (string, error) {
	var level struct{ ID string }
	err := db.Table("instrument_levels").Where("caption = ? OR code = ?", name, name).Select("id").First(&level).Error
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			return "", fmt.Errorf("level not found: %s", name)
		}
		return "", err
	}
	return level.ID, nil
}

func isImageFile(filename string) bool {
	ext := strings.ToLower(filepath.Ext(filename))
	for _, imgExt := range []string{".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp"} {
		if ext == imgExt {
			return true
		}
	}
	return false
}

func mapNamesToIDs(instruments []map[string]interface{}, imageDirs []string, db *gorm.DB, tenantID string) []map[string]interface{} {
	var mapped []map[string]interface{}
	for _, instrument := range instruments {
		mappedInst := make(map[string]interface{})
		for k, v := range instrument {
			mappedInst[k] = v
		}

		if categoryName, ok := instrument["category_name"].(string); ok && categoryName != "" {
			categoryID, err := lookupCategoryID(categoryName)
			if err != nil {
				mappedInst["_error_category"] = fmt.Sprintf("分类不存在: %s", categoryName)
			} else {
				mappedInst["category_id"] = categoryID
			}
		}

		if siteName, ok := instrument["site_name"].(string); ok && siteName != "" {
			siteID, err := lookupSiteID(siteName, db, tenantID)
			if err != nil {
				mappedInst["_error_site"] = fmt.Sprintf("网点不存在: %s", siteName)
			} else {
				mappedInst["site_id"] = siteID
			}
		}

		if levelName, ok := instrument["level_name"].(string); ok && levelName != "" {
			levelID, err := lookupLevelID(levelName, db, tenantID)
			if err != nil {
				mappedInst["_warning_level"] = fmt.Sprintf("级别不存在: %s", levelName)
			} else {
				mappedInst["level_id"] = levelID
			}
		}

		mapped = append(mapped, mappedInst)
	}
	return mapped
}
