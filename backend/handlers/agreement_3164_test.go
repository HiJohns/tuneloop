package handlers

import (
	"archive/zip"
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// #3164 定向测试：模板生命周期 / 实例渲染 / 签署件状态机 / 三入口门禁。
//
// 契约 token 由用例以 `#3164 NAME=VALUE` 打印，证据 runner（scripts/verify-3164.sh）
// 抓取后写入 docs/evidence/3164/R*.txt；token 的唯一源是计划 Evidence Contract。

// ===== fixtures =====

func ag3164Docx(t *testing.T, document string) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	entries := []struct{ name, body string }{
		{"[Content_Types].xml", `<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>`},
		{"word/document.xml", document},
		{"word/styles.xml", `<?xml version="1.0" encoding="UTF-8"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"/>`},
	}
	for _, e := range entries {
		hdr := &zip.FileHeader{Name: e.name, Method: zip.Deflate}
		hdr.Modified = time.Date(2026, 12, 7, 0, 0, 0, 0, time.UTC)
		w, err := zw.CreateHeader(hdr)
		require.NoError(t, err)
		_, err = w.Write([]byte(e.body))
		require.NoError(t, err)
	}
	require.NoError(t, zw.Close())
	return buf.Bytes()
}

const ag3164Document = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
<w:p><w:r><w:t>订单号：{{order_no}}</w:t></w:r></w:p>
<w:p><w:r><w:t>承租人：{{customer_name}}</w:t></w:r></w:p>
<w:p><w:r><w:t>担保人：{{guar</w:t></w:r><w:r><w:t>antor_names}}</w:t></w:r></w:p>
<w:p><w:r><w:t>未来字段：{{future_token}}</w:t></w:r></w:p>
</w:body></w:document>`

const ag3164DocumentV2 = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
<w:p><w:r><w:t>V2 订单号：{{order_no}}</w:t></w:r></w:p>
<w:p><w:r><w:t>V2 承租人：{{customer_name}}</w:t></w:r></w:p>
</w:body></w:document>`

func ag3164Multipart(t *testing.T, fields map[string]string, fileName string, data []byte) (*bytes.Buffer, string) {
	t.Helper()
	body := &bytes.Buffer{}
	w := multipart.NewWriter(body)
	for k, v := range fields {
		require.NoError(t, w.WriteField(k, v))
	}
	hdr := make(textproto.MIMEHeader)
	hdr.Set("Content-Disposition", fmt.Sprintf(`form-data; name="file"; filename="%s"`, fileName))
	hdr.Set("Content-Type", "application/octet-stream")
	fw, err := w.CreatePart(hdr)
	require.NoError(t, err)
	_, err = fw.Write(data)
	require.NoError(t, err)
	require.NoError(t, w.Close())
	return body, w.FormDataContentType()
}

type ag3164Fixture struct {
	db          *gorm.DB
	tenantID    string
	orgID       string
	customerID  string
	customerSub string
	staffID     string
	staffSub    string
	otherTid    string
	instrument  string
	uploaded    []string
}

func ag3164Setup(t *testing.T) *ag3164Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := &ag3164Fixture{db: db}
	f.tenantID = uuid.New().String()
	f.orgID = uuid.New().String()
	f.otherTid = uuid.New().String()

	require.NoError(t, db.Create(&models.Tenant{ID: f.tenantID, Name: "协议测试商户", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Tenant{ID: f.otherTid, Name: "他租户", Status: "active"}).Error)

	f.customerID = uuid.New().String()
	f.customerSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.customerID, IAMSub: f.customerSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-customer", Name: "张三", Phone: "13800000000", Status: "active",
		FaceVerified: true, IdPhotoFront: ag3164Ptr("id-front"), IdPhotoBack: ag3164Ptr("id-back"),
	}).Error)

	f.staffID = uuid.New().String()
	f.staffSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.staffID, IAMSub: f.staffSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-staff", Name: "员工甲", Status: "active",
	}).Error)

	instID := uuid.New().String()
	f.instrument = instID
	require.NoError(t, db.Create(&models.Instrument{
		ID: instID, TenantID: f.tenantID, SN: "AG3164-SN-001",
		CategoryName: "吉他", StockStatus: "available",
	}).Error)

	t.Cleanup(func() {
		storage := services.NewMediaStorage()
		for _, key := range f.uploaded {
			_ = storage.Delete(context.Background(), key)
		}
	})
	return f
}

func ag3164Ptr(s string) *string { return &s }

func (f *ag3164Fixture) track(key string) string {
	f.uploaded = append(f.uploaded, key)
	return key
}

func (f *ag3164Fixture) router(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	register(r)
	return r
}

func (f *ag3164Fixture) customer() testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantID, UserID: f.customerSub, OrgID: "", Role: "USER"}
}

func (f *ag3164Fixture) staff() testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

func (f *ag3164Fixture) foreignStaff() testutil.TestActor {
	return testutil.TestActor{TenantID: f.otherTid, OrgID: f.otherTid, UserID: uuid.New().String(), Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

func (f *ag3164Fixture) order(t *testing.T, status, tier, userID string) models.Order {
	t.Helper()
	return f.orderWithInstrument(t, status, tier, userID, f.instrument)
}

// orderWithInstrument 允许指定乐器（R2 的必需真值负例需要跨租户乐器）。
func (f *ag3164Fixture) orderWithInstrument(t *testing.T, status, tier, userID, instrumentID string) models.Order {
	t.Helper()
	order := models.Order{
		ID: uuid.New().String(), TenantID: f.tenantID, OrgID: f.orgID,
		UserID: userID, InstrumentID: instrumentID, Level: "standard",
		LeaseTerm: 12, Status: status, DepositTier: tier,
		OrderNo:     "YL20261207-" + strings.ToUpper(uuid.New().String()[:4]),
		MonthlyRent: models.FromYuan(500), Deposit: models.FromYuan(1000),
		StartDate: ag3164Ptr("2026-12-10"), EndDate: ag3164Ptr("2027-12-09"),
	}
	require.NoError(t, f.db.Create(&order).Error)
	return order
}

// ag3164CreateTemplate 直接经 handler 上传模板（与生产同一入口）。
func (f *ag3164Fixture) createTemplate(t *testing.T, scope string, docx []byte) (int, map[string]interface{}) {
	t.Helper()
	body, contentType := ag3164Multipart(t, map[string]string{
		"scope_value": scope,
		"title":       "担保协议模板 " + scope,
	}, "agreement.docx", docx)
	r := f.router(f.staff(), func(r *gin.Engine) {
		r.POST("/api/admin/agreement-templates", CreateAgreementTemplate)
	})
	req := httptest.NewRequest(http.MethodPost, "/api/admin/agreement-templates", body)
	req.Header.Set("Content-Type", contentType)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec.Code, ag3164JSON(t, rec.Body.Bytes())
}

func ag3164JSON(t *testing.T, raw []byte) map[string]interface{} {
	t.Helper()
	var out map[string]interface{}
	_ = json.Unmarshal(raw, &out)
	return out
}

func ag3164Data(t *testing.T, payload map[string]interface{}) map[string]interface{} {
	t.Helper()
	data, _ := payload["data"].(map[string]interface{})
	return data
}

func (f *ag3164Fixture) enable(t *testing.T, templateID string) {
	t.Helper()
	r := f.router(f.staff(), func(r *gin.Engine) {
		r.POST("/api/admin/agreement-templates/:id/enable", EnableAgreementTemplate)
	})
	req := httptest.NewRequest(http.MethodPost, "/api/admin/agreement-templates/"+templateID+"/enable", nil)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
}

func (f *ag3164Fixture) uploadSigned(t *testing.T, actor testutil.TestActor, orderID, fileName string, data []byte) *httptest.ResponseRecorder {
	t.Helper()
	body, contentType := ag3164Multipart(t, nil, fileName, data)
	r := f.router(actor, func(r *gin.Engine) {
		r.POST("/api/orders/:id/agreement/signed", UploadSignedAgreement)
	})
	req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/agreement/signed", body)
	req.Header.Set("Content-Type", contentType)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec
}

func (f *ag3164Fixture) review(t *testing.T, actor testutil.TestActor, orderID, decision, reason string) *httptest.ResponseRecorder {
	t.Helper()
	payload, _ := json.Marshal(map[string]string{"decision": decision, "reason": reason})
	r := f.router(actor, func(r *gin.Engine) {
		r.POST("/api/orders/:id/agreement/review", ReviewAgreement)
	})
	req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/agreement/review", bytes.NewReader(payload))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec
}

// ag3164PDF 返回最小合法 PDF 字节（magic 判定为 application/pdf）。
func ag3164PDF(t *testing.T, marker string) []byte {
	t.Helper()
	return []byte("%PDF-1.4\n1 0 obj<</Type /Catalog>>endobj\n% " + marker + "\n%%EOF\n")
}

// ===== R1：模板生命周期与校验 =====

func TestAgreementTemplateLifecycle3164(t *testing.T) {
	f := ag3164Setup(t)

	status, created := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164Document))
	require.Equal(t, http.StatusOK, status)
	data := ag3164Data(t, created)
	templateID, _ := data["id"].(string)
	require.NotEmpty(t, templateID)
	if key := data["storage_key"]; key != nil {
		f.track(key.(string))
	}
	f.uploaded = append(f.uploaded, "agreement_template_"+templateID+".docx")
	var draft models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", templateID).First(&draft).Error)
	t.Logf("#3164 R1_DRAFT_DISABLED=%d", ag3164BoolInt(!draft.IsEnabled))
	t.Logf("#3164 R1_ENABLE_VERSION=%d", int(ag3164Num(data["version"])))

	f.enable(t, templateID)
	var enabled models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", templateID).First(&enabled).Error)
	require.True(t, enabled.IsEnabled)

	// 同 scope 再上传一版并启用 → v1 自动停用，启用版本恒为 1。
	_, created2 := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164DocumentV2))
	data2 := ag3164Data(t, created2)
	template2ID, _ := data2["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+template2ID+".docx")
	f.enable(t, template2ID)

	var prev, active models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", templateID).First(&prev).Error)
	require.NoError(t, f.db.Where("id = ?", template2ID).First(&active).Error)
	t.Logf("#3164 R1_ENABLE_DISABLES_PREV=%d", ag3164BoolInt(!prev.IsEnabled && active.IsEnabled))

	var activeCount int64
	f.db.Model(&models.AgreementTemplate{}).
		Where("scope_type = ? AND scope_value = ? AND is_enabled = ?", models.AgreementScopeTypeDepositTier, "reduced", true).
		Count(&activeCount)
	t.Logf("#3164 R1_ACTIVE_COUNT=%d", activeCount)

	// 负例 1：.pdf 模板被拒。
	statusPDF, _ := f.createTemplateRaw(t, "reduced", "agreement.pdf", ag3164PDF(t, "x"))
	// 负例 2：.exe 被拒。
	statusEXE, _ := f.createTemplateRaw(t, "reduced", "agreement.exe", []byte("MZ binary"))
	// 负例 3：超 20MB 被拒。
	oversize := ag3164Docx(t, ag3164Document)
	oversize = append(oversize, make([]byte, agreementTemplateMaxBytes+1024)...)
	statusBig, _ := f.createTemplateRaw(t, "reduced", "agreement.docx", oversize)
	// 负例 4：缺 {{order_no}} 被拒。
	noToken := ag3164Docx(t, `<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
<w:p><w:r><w:t>承租人：{{customer_name}}</w:t></w:r></w:p></w:body></w:document>`)
	statusNoToken, _ := f.createTemplateRaw(t, "reduced", "agreement.docx", noToken)

	t.Logf("#3164 R1_REJECT_PDF=%d", statusPDF)
	t.Logf("#3164 R1_REJECT_EXE=%d", statusEXE)
	t.Logf("#3164 R1_REJECT_OVERSIZE=%d", statusBig)
	t.Logf("#3164 R1_REJECT_NO_TOKEN=%d", statusNoToken)

	var templateCount int64
	f.db.Model(&models.AgreementTemplate{}).Count(&templateCount)
	ok := draft.IsEnabled == false &&
		activeCount == 1 &&
		prev.IsEnabled == false && active.IsEnabled &&
		statusPDF == http.StatusBadRequest && statusEXE == http.StatusBadRequest &&
		statusBig == http.StatusBadRequest && statusNoToken == http.StatusBadRequest &&
		templateCount == 2 // 四个坏输入均未落库
	if ok {
		t.Logf("#3164 R1_OK=1")
	} else {
		t.Logf("#3164 R1_OK=0")
	}
	require.True(t, ok, "template lifecycle assertions failed")
}

func (f *ag3164Fixture) createTemplateRaw(t *testing.T, scope, fileName string, docx []byte) (int, map[string]interface{}) {
	t.Helper()
	body, contentType := ag3164Multipart(t, map[string]string{"scope_value": scope, "title": "raw"}, fileName, docx)
	r := f.router(f.staff(), func(r *gin.Engine) {
		r.POST("/api/admin/agreement-templates", CreateAgreementTemplate)
	})
	req := httptest.NewRequest(http.MethodPost, "/api/admin/agreement-templates", body)
	req.Header.Set("Content-Type", contentType)
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec.Code, ag3164JSON(t, rec.Body.Bytes())
}

func ag3164BoolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

// ag3164Num 取 JSON 数字（float64）为 int。
func ag3164Num(v interface{}) float64 {
	if f, ok := v.(float64); ok {
		return f
	}
	return -1
}

// ===== R2：实例渲染确定性 + 冻结模板版本 =====

func ag3164PartText(t *testing.T, data []byte, name string) string {
	t.Helper()
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	require.NoError(t, err)
	for _, f := range zr.File {
		if f.Name != name {
			continue
		}
		rc, err := f.Open()
		require.NoError(t, err)
		defer rc.Close()
		var buf bytes.Buffer
		_, err = buf.ReadFrom(rc)
		require.NoError(t, err)
		return buf.String()
	}
	t.Fatalf("docx part %s not found", name)
	return ""
}

func TestAgreementInstanceRender3164(t *testing.T) {
	f := ag3164Setup(t)

	_, created := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164Document))
	templateID := ag3164Data(t, created)["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+templateID+".docx")
	f.enable(t, templateID)

	order := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	// 两位担保人（实例里必须出现两个名字）。
	for _, name := range []string{"李四", "王五"} {
		gid := uuid.New().String()
		require.NoError(t, f.db.Create(&models.Guarantor{ID: gid, UserID: f.customerID, Name: name, Phone: "13800000001"}).Error)
		require.NoError(t, f.db.Create(&models.OrderGuarantor{OrderID: order.ID, GuarantorID: gid}).Error)
	}
	f.track("agreement_instance_" + order.ID + ".docx")

	download := func() *httptest.ResponseRecorder {
		r := f.router(f.customer(), func(r *gin.Engine) {
			r.GET("/api/orders/:id/agreement/instance", GetAgreementInstance)
		})
		req := httptest.NewRequest(http.MethodGet, "/api/orders/"+order.ID+"/agreement/instance", nil)
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		return rec
	}

	rec1 := download()
	require.Equal(t, http.StatusOK, rec1.Code, rec1.Body.String())
	rec2 := download()
	require.Equal(t, http.StatusOK, rec2.Code, rec2.Body.String())

	doc := ag3164PartText(t, rec1.Body.Bytes(), "word/document.xml")
	t.Logf("#3164 R2_SUBST_ORDER_NO=%d", ag3164BoolInt(strings.Contains(doc, order.OrderNo) && !strings.Contains(doc, "{{order_no}}")))
	t.Logf("#3164 R2_SUBST_CUSTOMER=%d", ag3164BoolInt(strings.Contains(doc, "承租人：张三") && !strings.Contains(doc, "{{customer_name}}")))
	t.Logf("#3164 R2_SUBST_GUARANTORS=%d", ag3164BoolInt(strings.Contains(doc, "李四、王五")))
	t.Logf("#3164 R2_SPLIT_RUN_REPLACED=%d", ag3164BoolInt(!strings.Contains(doc, "{{guar") && !strings.Contains(doc, "antor_names")))
	t.Logf("#3164 R2_UNKNOWN_TOKEN_KEPT=%d", ag3164BoolInt(strings.Contains(doc, "{{future_token}}")))
	t.Logf("#3164 R2_SHA_STABLE=%d", ag3164BoolInt(sha256Hex(rec1.Body.Bytes()) == sha256Hex(rec2.Body.Bytes())))

	var agreement models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	t.Logf("#3164 R2_INSTANCE_PERSISTED=%d", ag3164BoolInt(agreement.InstanceStorageKey != "" && agreement.InstanceSHA256 != ""))

	// 启用 v2 后再次下载：已冻结订单仍拿 v1（内容含 v1 文案，不含 V2 文案）。
	_, created2 := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164DocumentV2))
	template2ID := ag3164Data(t, created2)["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+template2ID+".docx")
	f.enable(t, template2ID)

	rec3 := download()
	require.Equal(t, http.StatusOK, rec3.Code, rec3.Body.String())
	doc3 := ag3164PartText(t, rec3.Body.Bytes(), "word/document.xml")
	frozen := strings.Contains(doc3, order.OrderNo) && !strings.Contains(doc3, "V2") &&
		sha256Hex(rec3.Body.Bytes()) == sha256Hex(rec1.Body.Bytes())
	t.Logf("#3164 R2_FROZEN_TEMPLATE=%d", ag3164BoolInt(frozen))

	// Rev 3（Bug 3）：必需真值（承租人/乐器/租户）缺失不得静默渲染成空串。
	// 订单 C 的乐器属于**另一租户**（FK 只要求行存在，允许跨租户引用），因此按租户
	// 作用域查乐器真值时查不到 → agreementValuesForOrder 必须报错（500），且不得落
	// instance_storage_key / instance_sha256。
	foreignInstrument := uuid.New().String()
	require.NoError(t, f.db.Create(&models.Instrument{
		ID: foreignInstrument, TenantID: f.otherTid, SN: "AG3164-SN-FOREIGN",
		CategoryName: "吉他", StockStatus: "available",
	}).Error)
	missingOrder := f.orderWithInstrument(t, models.OrderStatusReserved, "reduced", f.customerID, foreignInstrument)
	missingRec := func() *httptest.ResponseRecorder {
		r := f.router(f.staff(), func(r *gin.Engine) {
			r.GET("/api/orders/:id/agreement/instance", GetAgreementInstance)
		})
		req := httptest.NewRequest(http.MethodGet, "/api/orders/"+missingOrder.ID+"/agreement/instance", nil)
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		return rec
	}()
	var missingRow models.OrderAgreement
	missingRowErr := f.db.Where("order_id = ?", missingOrder.ID).First(&missingRow).Error
	missingTruthOK := missingRec.Code != http.StatusOK &&
		(missingRowErr != nil || (missingRow.InstanceStorageKey == "" && missingRow.InstanceSHA256 == ""))
	t.Logf("#3164 R2_MISSING_TRUTH_ERRORS=%d", ag3164BoolInt(missingTruthOK))

	if frozen && missingTruthOK {
		t.Logf("#3164 R2_OK=1")
	} else {
		t.Logf("#3164 R2_OK=0")
	}
	require.True(t, frozen, "frozen template version assertion failed")
	require.True(t, missingTruthOK, "missing required truth must fail instead of rendering empty strings")
}

// ===== R3：上传 / 审核状态机与幂等 =====

func TestAgreementUploadReview3164(t *testing.T) {
	f := ag3164Setup(t)

	_, created := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164Document))
	templateID := ag3164Data(t, created)["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+templateID+".docx")
	f.enable(t, templateID)

	order := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	f.track(fmt.Sprintf("agreement_signed_%s_1.pdf", order.ID))
	f.track(fmt.Sprintf("agreement_signed_%s_2.pdf", order.ID))
	f.track(fmt.Sprintf("agreement_signed_%s_3.pdf", order.ID))
	f.track(fmt.Sprintf("agreement_signed_%s_4.pdf", order.ID))

	rec := f.uploadSigned(t, f.customer(), order.ID, "signed.pdf", ag3164PDF(t, "first"))
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
	payload := ag3164JSON(t, rec.Body.Bytes())
	t.Logf("#3164 R3_UPLOAD_PENDING_REVIEW=%d",
		ag3164BoolInt(ag3164Data(t, payload)["status"] == models.AgreementStatusPendingReview))

	// 第二次上传（换文件）：同一行、upload_count 递增。
	rec = f.uploadSigned(t, f.customer(), order.ID, "signed2.pdf", ag3164PDF(t, "second"))
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())

	// 员工驳回（带原因）——契约 token 在此检查点采集。
	rec = f.review(t, f.staff(), order.ID, "reject", "签字不清")
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())

	var rowCount, logRows int64
	f.db.Model(&models.OrderAgreement{}).Where("order_id = ?", order.ID).Count(&rowCount)
	var agreement models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	f.db.Model(&models.AgreementReviewLog{}).Where("agreement_id = ?", agreement.ID).Count(&logRows)
	t.Logf("#3164 R3_ROW_COUNT=%d", rowCount)
	t.Logf("#3164 R3_UPLOAD_COUNT=%d", agreement.UploadCount)
	t.Logf("#3164 R3_LOG_ROWS=%d", logRows)
	t.Logf("#3164 R3_REJECT_REASON_SAVED=%d", ag3164BoolInt(agreement.RejectReason == "签字不清"))

	// 驳回后再上传 → 回到 pending_review；再通过 → approved。
	f.track(fmt.Sprintf("agreement_signed_%s_5.pdf", order.ID))
	rec = f.uploadSigned(t, f.customer(), order.ID, "signed3.pdf", ag3164PDF(t, "third"))
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	require.Equal(t, models.AgreementStatusPendingReview, agreement.Status)

	rec = f.review(t, f.staff(), order.ID, "approve", "")
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	t.Logf("#3164 R3_APPROVE_APPROVED=%d", ag3164BoolInt(agreement.Status == models.AgreementStatusApproved))

	// 通过后再上传 → 回 pending_review（原审核结论作废）。
	f.track(fmt.Sprintf("agreement_signed_%s_6.pdf", order.ID))
	rec = f.uploadSigned(t, f.customer(), order.ID, "signed4.pdf", ag3164PDF(t, "fourth"))
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	t.Logf("#3164 R3_REUPLOAD_REPENDING=%d", ag3164BoolInt(agreement.Status == models.AgreementStatusPendingReview))

	// 负例：非 PDF/图片（.exe）、超大（11MB）。
	rec = f.uploadSigned(t, f.customer(), order.ID, "evil.exe", []byte("MZ\x90\x00 not a document"))
	t.Logf("#3164 R3_REJECT_EXE=%d", rec.Code)
	bigFile := append(ag3164PDF(t, "big"), make([]byte, agreementSignedMaxBytes+1024)...)
	rec = f.uploadSigned(t, f.customer(), order.ID, "big.pdf", bigFile)
	t.Logf("#3164 R3_REJECT_OVERSIZE=%d", rec.Code)

	// 负例：他人上传 / 顾客审核 / 他租户员工审核。
	otherUserID := uuid.New().String()
	otherSub := uuid.New().String()
	require.NoError(t, f.db.Create(&models.User{
		ID: otherUserID, IAMSub: otherSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-other", Name: "李四", Status: "active",
	}).Error)
	rec = f.uploadSigned(t, testutil.TestActor{TenantID: f.tenantID, UserID: otherSub, Role: "USER"}, order.ID, "other.pdf", ag3164PDF(t, "other"))
	t.Logf("#3164 R3_OTHER_USER_UPLOAD=%d", rec.Code)

	rec = f.review(t, f.customer(), order.ID, "approve", "")
	t.Logf("#3164 R3_CUSTOMER_REVIEW=%d", rec.Code)

	rec = f.review(t, f.foreignStaff(), order.ID, "approve", "")
	t.Logf("#3164 R3_CROSS_TENANT_REVIEW=%d", rec.Code)

	var finalRows int64
	f.db.Model(&models.OrderAgreement{}).Where("order_id = ?", order.ID).Count(&finalRows)
	t.Logf("#3164 R3_FINAL_UPLOAD_COUNT=%d", agreement.UploadCount)
	if finalRows == 1 {
		t.Logf("#3164 R3_OK=1")
	} else {
		t.Logf("#3164 R3_OK=0")
	}
	require.Equal(t, int64(1), finalRows, "重复上传不得产生第二条待审记录")
}

// ===== R4：三入口门禁 =====

func TestAgreementGate3164(t *testing.T) {
	f := ag3164Setup(t)

	_, created := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164Document))
	templateID := ag3164Data(t, created)["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+templateID+".docx")
	f.enable(t, templateID)

	seedAgreement := func(order models.Order, status string) {
		require.NoError(t, f.db.Create(&models.OrderAgreement{
			ID: uuid.New().String(), OrderID: order.ID, TenantID: order.TenantID,
			TemplateID: templateID, TemplateVersion: 1, Status: status,
			CreatedAt: time.Now(), UpdatedAt: time.Now(),
		}).Error)
	}

	payRouter := func(actor testutil.TestActor) *gin.Engine {
		return f.router(actor, func(r *gin.Engine) {
			r.POST("/api/orders/:id/pay", PayOrder)
		})
	}
	pay := func(orderID string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/pay", bytes.NewReader([]byte("{}")))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		payRouter(f.customer()).ServeHTTP(rec, req)
		return rec
	}

	// 1. 无适用模板（full 档，只有 reduced 模板）→ 放行 200。
	fullOrder := f.order(t, models.OrderStatusReserved, "full", f.customerID)
	t.Logf("#3164 R4_NO_TEMPLATE_PAY=%d", pay(fullOrder.ID).Code)

	// 2. not_uploaded → 40330（含机器码 + 中文原因）。
	notUploaded := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	rec := pay(notUploaded.ID)
	blockedPayload := ag3164JSON(t, rec.Body.Bytes())
	t.Logf("#3164 R4_PAY_NOT_UPLOADED=%d", ag3164Code(blockedPayload))

	// 3. pending_review → PrepayOrder 40330（防"支付拦、预支付漏"）。
	pendingOrder := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	seedAgreement(pendingOrder, models.AgreementStatusPendingReview)
	prepayRouter := f.router(f.customer(), func(r *gin.Engine) {
		r.POST("/api/pay/prepay", PrepayOrder)
	})
	prepayBody, _ := json.Marshal(map[string]string{"order_id": pendingOrder.ID, "order_type": "rent"})
	prepayReq := httptest.NewRequest(http.MethodPost, "/api/pay/prepay", bytes.NewReader(prepayBody))
	prepayReq.Header.Set("Content-Type", "application/json")
	prepayRec := httptest.NewRecorder()
	prepayRouter.ServeHTTP(prepayRec, prepayReq)
	prepayPayload := ag3164JSON(t, prepayRec.Body.Bytes())
	t.Logf("#3164 R4_PREPAY_PENDING=%d", ag3164Code(prepayPayload))

	// 4. rejected → UpdateShipping 40330（防发货漏拦）。
	shipRouter := f.router(f.staff(), func(r *gin.Engine) {
		r.PUT("/api/warehouse/orders/:id/shipping", (&WarehouseHandler{}).UpdateShipping)
	})
	ship := func(orderID string) *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]interface{}{
			"tracking_number": "SF1234567890",
			"company":         "顺丰",
			"shipped_at":      "2026-12-08T10:00:00Z",
		})
		req := httptest.NewRequest(http.MethodPut, "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		shipRouter.ServeHTTP(rec, req)
		return rec
	}
	rejectedOrder := f.order(t, models.OrderStatusPaid, "reduced", f.customerID)
	seedAgreement(rejectedOrder, models.AgreementStatusRejected)
	shipRec := ship(rejectedOrder.ID)
	shipPayload := ag3164JSON(t, shipRec.Body.Bytes())
	t.Logf("#3164 R4_SHIP_REJECTED=%d", ag3164Code(shipPayload))

	// 5. approved → 支付 / 发货均放行 200。
	approvedPay := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	seedAgreement(approvedPay, models.AgreementStatusApproved)
	t.Logf("#3164 R4_APPROVED_PAY=%d", pay(approvedPay.ID).Code)

	approvedShip := f.order(t, models.OrderStatusPaid, "reduced", f.customerID)
	seedAgreement(approvedShip, models.AgreementStatusApproved)
	t.Logf("#3164 R4_APPROVED_SHIP=%d", ship(approvedShip.ID).Code)

	// 6. cancelled 订单不需要协议。
	cancelled := f.order(t, models.OrderStatusCancelled, "reduced", f.customerID)
	required, cancelledStatus, cancelErr := AgreementStatusFor(f.db, &cancelled)
	require.NoError(t, cancelErr)
	require.Equal(t, models.AgreementStatusNotRequired, cancelledStatus)
	t.Logf("#3164 R4_CANCELLED_REQUIRED=%d", ag3164BoolInt(required))

	// 7. 机器码 + 中文原因同时存在（三处拒绝形态）。
	reasons := ag3164GateReasonOK(blockedPayload) && ag3164GateReasonOK(prepayPayload) && ag3164GateReasonOK(shipPayload)
	t.Logf("#3164 R4_GATE_REASONS=%d", ag3164BoolInt(reasons))

	ok := ag3164Code(blockedPayload) == BIZAgreementRequired &&
		ag3164Code(prepayPayload) == BIZAgreementRequired &&
		ag3164Code(shipPayload) == BIZAgreementRequired &&
		!required && reasons
	if ok {
		t.Logf("#3164 R4_OK=1")
	} else {
		t.Logf("#3164 R4_OK=0")
	}
	require.True(t, ok, "agreement gate assertions failed")

	// 8. Rev 3（Bug 4）：判定本身失败（DB 错误）必须 fail-closed —— 三入口均非 200，
	// 且订单状态与 updated_at 未被写入。用「连接不可达」的 DB 注入真实查询错误
	// （不关闭共享测试池，避免污染同包其余用例）。
	brokenPay := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	brokenShip := f.order(t, models.OrderStatusPaid, "reduced", f.customerID)
	seedAgreement(brokenPay, models.AgreementStatusApproved)
	seedAgreement(brokenShip, models.AgreementStatusApproved)
	// 以「库内真值」为对照（GORM 写入时结构体时间戳精度高于 PG，不能直接比内存值）。
	var beforePay, beforeShip models.Order
	require.NoError(t, f.db.Where("id = ?", brokenPay.ID).First(&beforePay).Error)
	require.NoError(t, f.db.Where("id = ?", brokenShip.ID).First(&beforeShip).Error)

	prevDB := database.GetDB()
	database.SetDB(ag3164BrokenDB(t))
	payCode := pay(brokenPay.ID).Code
	prepayBodyBroken, _ := json.Marshal(map[string]string{"order_id": brokenPay.ID, "order_type": "rent"})
	prepayReqBroken := httptest.NewRequest(http.MethodPost, "/api/pay/prepay", bytes.NewReader(prepayBodyBroken))
	prepayReqBroken.Header.Set("Content-Type", "application/json")
	prepayRecBroken := httptest.NewRecorder()
	prepayRouter.ServeHTTP(prepayRecBroken, prepayReqBroken)
	prepayCode := prepayRecBroken.Code
	shipCode := ship(brokenShip.ID).Code
	database.SetDB(prevDB)
	t.Logf("#3164 R4_DB_ERROR_CODES pay=%d prepay=%d ship=%d", payCode, prepayCode, shipCode)

	var afterPay, afterShip models.Order
	require.NoError(t, f.db.Where("id = ?", brokenPay.ID).First(&afterPay).Error)
	require.NoError(t, f.db.Where("id = ?", brokenShip.ID).First(&afterShip).Error)
	failClosed := payCode != http.StatusOK && prepayCode != http.StatusOK && shipCode != http.StatusOK &&
		afterPay.Status == beforePay.Status && afterPay.UpdatedAt.Equal(beforePay.UpdatedAt) &&
		afterShip.Status == beforeShip.Status && afterShip.UpdatedAt.Equal(beforeShip.UpdatedAt)
	t.Logf("#3164 R4_DB_ERROR_FAIL_CLOSED=%d", ag3164BoolInt(failClosed))
	require.True(t, failClosed, "agreement gate must fail closed on DB errors")
}

// ag3164BrokenDB 返回一个「连接不可达」的 *gorm.DB：所有查询都会返回真实 DB 错误。
//
// 用于门禁 fail-closed 取证（R4_DB_ERROR_FAIL_CLOSED）。不关闭共享测试连接池，
// 因此不影响同包其他用例。
func ag3164BrokenDB(t *testing.T) *gorm.DB {
	t.Helper()
	sqlDB, err := sql.Open("postgres", "host=127.0.0.1 port=1 user=broken dbname=broken sslmode=disable connect_timeout=2")
	require.NoError(t, err)
	t.Cleanup(func() { _ = sqlDB.Close() })
	broken, err := gorm.Open(postgres.New(postgres.Config{Conn: sqlDB}), &gorm.Config{
		DisableAutomaticPing: true,
		Logger:               logger.Default.LogMode(logger.Silent),
	})
	require.NoError(t, err)
	return broken
}

func ag3164Code(payload map[string]interface{}) int {
	if payload == nil {
		return -1
	}
	if v, ok := payload["code"].(float64); ok {
		return int(v)
	}
	return -1
}

func ag3164GateReasonOK(payload map[string]interface{}) bool {
	if payload == nil {
		return false
	}
	msg, _ := payload["message"].(string)
	data, _ := payload["data"].(map[string]interface{})
	reason, _ := data["reason"].(string)
	status, _ := data["agreement_status"].(string)
	return reason == "agreement_not_approved" && status != "" &&
		strings.Contains(msg, "协议") && strings.Contains(msg, "担保")
}

// ===== R9：签署件鉴权下载（第 11 个端点）+ 载荷无公开直链 =====

func TestAgreementSignedDownload3164(t *testing.T) {
	f := ag3164Setup(t)

	_, created := f.createTemplate(t, "reduced", ag3164Docx(t, ag3164Document))
	templateID := ag3164Data(t, created)["id"].(string)
	f.uploaded = append(f.uploaded, "agreement_template_"+templateID+".docx")
	f.enable(t, templateID)

	// 订单 A：承租人 U1（fixture customer），已上传 PDF 签署件。
	orderA := f.order(t, models.OrderStatusReserved, "reduced", f.customerID)
	f.track(fmt.Sprintf("agreement_signed_%s_1.pdf", orderA.ID))
	up := f.uploadSigned(t, f.customer(), orderA.ID, "signed.pdf", ag3164PDF(t, "r9"))
	require.Equal(t, http.StatusOK, up.Code, up.Body.String())

	// 订单 B：另一位承租人 U2（同租户），无签署件行。
	otherUserID := uuid.New().String()
	otherSub := uuid.New().String()
	require.NoError(t, f.db.Create(&models.User{
		ID: otherUserID, IAMSub: otherSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-r9-other", Name: "李四", Status: "active",
	}).Error)
	orderB := f.order(t, models.OrderStatusReserved, "reduced", otherUserID)

	signed := func(actor testutil.TestActor, orderID string) *httptest.ResponseRecorder {
		r := f.router(actor, func(r *gin.Engine) {
			r.GET("/api/orders/:id/agreement/signed", GetSignedAgreement)
		})
		req := httptest.NewRequest(http.MethodGet, "/api/orders/"+orderID+"/agreement/signed", nil)
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		return rec
	}

	ownerRec := signed(f.customer(), orderA.ID)
	t.Logf("#3164 R9_SIGNED_OWNER=%d", ownerRec.Code)
	t.Logf("#3164 R9_SIGNED_OTHER_USER=%d",
		signed(testutil.TestActor{TenantID: f.tenantID, UserID: otherSub, Role: "USER"}, orderA.ID).Code)
	t.Logf("#3164 R9_SIGNED_CROSS_TENANT_STAFF=%d", signed(f.foreignStaff(), orderA.ID).Code)
	t.Logf("#3164 R9_SIGNED_ANON=%d", signed(testutil.TestActor{}, orderA.ID).Code)
	t.Logf("#3164 R9_SIGNED_EMPTY=%d", signed(f.customer(), orderB.ID).Code)

	contentType := ownerRec.Header().Get("Content-Type")
	disposition := ownerRec.Header().Get("Content-Disposition")
	contentOK := contentType == "application/pdf" &&
		strings.Contains(disposition, "agreement_signed_"+orderA.ID+"_1.pdf") &&
		bytes.Contains(ownerRec.Body.Bytes(), []byte("%PDF-1.4"))
	t.Logf("#3164 R9_SIGNED_CONTENT_TYPE=%d", ag3164BoolInt(contentOK))

	// 载荷不得下发任何存储路径/公开直链（顾客载荷 + 待审队列两处）。
	customerPayload := func() string {
		r := f.router(f.customer(), func(r *gin.Engine) {
			r.GET("/api/orders/:id/agreement", GetOrderAgreement)
		})
		req := httptest.NewRequest(http.MethodGet, "/api/orders/"+orderA.ID+"/agreement", nil)
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
		return rec.Body.String()
	}()
	queuePayload := func() string {
		r := f.router(f.staff(), func(r *gin.Engine) {
			r.GET("/api/agreements/pending-review", ListPendingAgreementReviews)
		})
		req := httptest.NewRequest(http.MethodGet, "/api/agreements/pending-review", nil)
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
		return rec.Body.String()
	}()
	noPublicURL := !strings.Contains(customerPayload, "signed_file_url") &&
		!strings.Contains(customerPayload, "/uploads/") &&
		!strings.Contains(queuePayload, "signed_file_url") &&
		!strings.Contains(queuePayload, "/uploads/") &&
		strings.Contains(customerPayload, "has_signed_file")
	t.Logf("#3164 R9_PAYLOAD_NO_PUBLIC_URL=%d", ag3164BoolInt(noPublicURL))

	ok := ownerRec.Code == http.StatusOK &&
		signed(testutil.TestActor{TenantID: f.tenantID, UserID: otherSub, Role: "USER"}, orderA.ID).Code == http.StatusNotFound &&
		signed(f.foreignStaff(), orderA.ID).Code == http.StatusNotFound &&
		signed(testutil.TestActor{}, orderA.ID).Code == http.StatusUnauthorized &&
		signed(f.customer(), orderB.ID).Code == http.StatusNotFound &&
		contentOK && noPublicURL
	if ok {
		t.Logf("#3164 R9_OK=1")
	} else {
		t.Logf("#3164 R9_OK=0")
	}
	require.True(t, ok, "signed download authorization assertions failed")
}
