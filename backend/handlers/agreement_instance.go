package handlers

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// #3427：订单侧担保协议实例 PDF（服务端生成、首下载冻结、鉴权下载）。
//
// 端点（唯一权威是 backend/main.go 的路由注册）：
//
//	GET /api/orders/:id/agreement/instance
//
// 关键约束：
//   - 模板选择只消费 #3428 的 AgreementRequirementFor（D17），不复制第二套查询；
//   - 六类要素（订单号/乐器 SN/租期/金额/承租人/担保人）严格装配，任一缺失或
//     DB 读取失败 → 500 + 50000，不落盘、不出空字段文书（D7）；
//   - 无适用启用模板 → 404 + 40400；
//   - 首次生成即写入私有存储（agreements_instance/<order>.pdf）并记录
//     instance_sha256 / instance_generated_at；再次下载返回原字节（D6）；
//   - 私有存储与响应载荷均不下发任何存储路径（R5）。

// agreementInstanceError 是带 HTTP/业务码的协议实例错误（如无模板 404）。
type agreementInstanceError struct {
	Status  int
	Code    int
	Message string
}

func (e agreementInstanceError) Error() string { return e.Message }

func agreementOrderNoOrID(order *models.Order) string {
	if order == nil {
		return ""
	}
	if order.OrderNo != "" {
		return order.OrderNo
	}
	return order.ID
}

// agreementValuesForOrderStrict 严格装配订单要素；任何必需行缺失/DB 错误、
// 或档位要求担保人却不足 2 位 → 返回 error（调用方 500，不落盘）。
func agreementValuesForOrderStrict(db *gorm.DB, order *models.Order) (map[string]string, error) {
	if order == nil {
		return nil, fmt.Errorf("agreement instance: nil order")
	}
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
		Order("guarantors.created_at ASC, guarantors.id ASC").
		Find(&guarantors).Error; err != nil {
		// D7：担保人查询失败不得静默降级为空集合 → 显式 error（500）。
		return nil, fmt.Errorf("load agreement guarantors (order=%s): %w", order.ID, err)
	}
	if err := requiredAgreementElements(order, &customer, &instrument, guarantors); err != nil {
		return nil, err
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
		OrderNo:            agreementOrderNoOrID(order),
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

// requiredAgreementElements 校验六类要素完整性（D7）：
// 订单号 / 承租人姓名 / 乐器 SN / 租期 / 金额 / 担保人（差额档要求 ≥2 位且姓名非空）。
func requiredAgreementElements(order *models.Order, customer *models.User, instrument *models.Instrument, guarantors []models.Guarantor) error {
	if order == nil || strings.TrimSpace(order.OrderNo) == "" {
		return fmt.Errorf("agreement instance: missing order_no")
	}
	if customer == nil || strings.TrimSpace(customer.Name) == "" {
		return fmt.Errorf("agreement instance: missing customer_name")
	}
	if instrument == nil || strings.TrimSpace(instrument.SN) == "" {
		return fmt.Errorf("agreement instance: missing instrument_sn")
	}
	if order.LeaseTerm <= 0 {
		return fmt.Errorf("agreement instance: missing lease_term")
	}
	if order.MonthlyRent < 0 || order.Deposit < 0 {
		return fmt.Errorf("agreement instance: invalid amount")
	}
	if order.DepositTier == "reduced" && len(guarantors) < 2 {
		return fmt.Errorf("agreement instance: reduced tier requires at least 2 guarantors (got %d)", len(guarantors))
	}
	if len(guarantors) > 0 {
		for _, g := range guarantors {
			if strings.TrimSpace(g.Name) == "" {
				return fmt.Errorf("agreement instance: missing guarantor name")
			}
		}
	}
	return nil
}

// ensureAgreementInstance 返回订单协议实例 PDF 字节（首次生成即冻结并持久化）。
func ensureAgreementInstance(ctx context.Context, db *gorm.DB, order *models.Order) ([]byte, *models.OrderAgreement, error) {
	storage, storageErr := services.NewAgreementFileStorage()
	if storageErr != nil {
		return nil, nil, fmt.Errorf("private agreement storage unavailable: %w", storageErr)
	}

	var existing models.OrderAgreement
	hasRow := db.Where("order_id = ?", order.ID).First(&existing).Error == nil
	if hasRow && existing.InstanceStorageKey != "" {
		// 已冻结实例：直接返回持久化原字节（模板换版/停用不影响已生成实例）。
		data, err := storage.Read(ctx, existing.InstanceStorageKey)
		if err == nil {
			return data, &existing, nil
		}
		log.Printf("[AgreementInstance] read frozen instance failed, regenerating: order=%s key=%s err=%v",
			order.ID, existing.InstanceStorageKey, err)
	}

	var template *models.AgreementTemplate
	if hasRow && existing.TemplateID != "" {
		var frozen models.AgreementTemplate
		if err := db.Where("id = ?", existing.TemplateID).First(&frozen).Error; err == nil {
			template = &frozen
		} else if !errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, nil, fmt.Errorf("load frozen agreement template (id=%s): %w", existing.TemplateID, err)
		}
	}
	if template == nil {
		tpl, ok, reqErr := AgreementRequirementFor(db, order)
		if reqErr != nil {
			return nil, nil, reqErr
		}
		if !ok {
			return nil, nil, agreementInstanceError{
				Status:  http.StatusNotFound,
				Code:    40400,
				Message: "该订单暂无可用担保协议模板",
			}
		}
		template = tpl
	}

	agreement, err := ensureAgreementRow(db, order, template)
	if err != nil {
		var coded agreementInstanceError
		if errors.As(err, &coded) {
			return nil, nil, coded
		}
		if errors.Is(err, errAgreementNoTemplate) {
			return nil, nil, agreementInstanceError{Status: http.StatusNotFound, Code: 40400, Message: "该订单暂无可用担保协议模板"}
		}
		return nil, nil, fmt.Errorf("ensure agreement row: %w", err)
	}

	templateBytes, err := storage.Read(ctx, template.StorageKey)
	if err != nil {
		return nil, nil, fmt.Errorf("read template file (key=%s): %w", template.StorageKey, err)
	}
	values, err := agreementValuesForOrderStrict(db, order)
	if err != nil {
		return nil, nil, err
	}
	now := time.Now()
	values["generated_at"] = now.Format("2006-01-02 15:04")

	lines, err := services.ParseAgreementParagraphs(templateBytes)
	if err != nil {
		return nil, nil, fmt.Errorf("parse agreement template: %w", err)
	}
	filled, unresolved := services.FillAgreementValues(lines, values)
	if len(unresolved) > 0 {
		log.Printf("[AgreementInstance] template %s has unresolved tokens: %v", template.ID, unresolved)
	}
	pdfBytes, err := services.RenderAgreementPDF(template.Title, template.Version, filled, services.AgreementPDFMeta{
		OrderNo:        agreementOrderNoOrID(order),
		TemplateSHA256: template.FileSHA256,
		GeneratedAt:    now,
	})
	if err != nil {
		return nil, nil, fmt.Errorf("render agreement pdf: %w", err)
	}

	sha := sha256Hex(pdfBytes)
	storageKey := services.AgreementInstanceKey(order.ID)
	if err := storage.Upload(ctx, storageKey, bytes.NewReader(pdfBytes), agreementPDFMIME); err != nil {
		return nil, nil, fmt.Errorf("store instance pdf: %w", err)
	}
	registry := services.NewMediaRegistry()
	if err := registry.RegisterAsset(ctx, storageKey, services.SourceTypeAgreementInstance, agreement.ID, int64(len(pdfBytes)), "document"); err != nil {
		log.Printf("[AgreementInstance] register instance asset failed: key=%s err=%v", storageKey, err)
	}
	if err := db.Model(&models.OrderAgreement{}).Where("id = ?", agreement.ID).Updates(map[string]interface{}{
		"instance_storage_key":  storageKey,
		"instance_sha256":       sha,
		"instance_generated_at": now,
		"template_id":           template.ID,
		"template_version":      template.Version,
		"updated_at":            now,
	}).Error; err != nil {
		return nil, nil, fmt.Errorf("persist agreement instance: %w", err)
	}
	agreement.InstanceStorageKey = storageKey
	agreement.InstanceSHA256 = sha
	agreement.InstanceGeneratedAt = &now
	agreement.TemplateID = template.ID
	agreement.TemplateVersion = template.Version
	return pdfBytes, agreement, nil
}

// GetAgreementInstance GET /api/orders/:id/agreement/instance
//
// 鉴权：复用 loadAgreementOrder（匿名 401；他人顾客/跨租户员工/无本地用户 404）。
// 成功返回 application/pdf 字节；无模板 404+40400；要素缺失/DB 失败 500+50000。
func GetAgreementInstance(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	order, ok := loadAgreementOrder(c, db, c.Param("id"))
	if !ok {
		return
	}
	data, _, err := ensureAgreementInstance(ctx, db, order)
	if err != nil {
		var coded agreementInstanceError
		if errors.As(err, &coded) {
			c.JSON(coded.Status, gin.H{"code": coded.Code, "message": coded.Message})
			return
		}
		log.Printf("[AgreementInstance] generate failed: order=%s err=%v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "协议生成失败，请稍后重试"})
		return
	}
	name := "担保协议_" + agreementOrderNoOrID(order) + ".pdf"
	writeAgreementDownload(c, data, agreementPDFMIME, name)
}
