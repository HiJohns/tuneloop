package handlers

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// #3427 定向测试：模板上传/启用并发/实例 PDF/要素缺失/鉴权私有存储/版本停用。
//
// 契约 token 由用例以 `#3427 NAME=VALUE` 打印（t.Logf），证据 runner
// （scripts/verify-3427.sh）抓取后写入 docs/evidence/3427/R*.txt。
// 夹具契约：数据访问只经 testfixtures.SetupTestDB(t)（禁止自建连接/DDL/TRUNCATE）。

const (
	ag3427PDF  = "%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<<>>\n%%EOF\n"
	ag3427OLE2 = "\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1legacy-doc-bytes"
)

func ag3427Token(t *testing.T, name string, value interface{}) {
	t.Helper()
	t.Logf("#3427 %s=%v", name, value)
}

func ag3427Bit(v bool) int {
	if v {
		return 1
	}
	return 0
}

func ag3427SHA(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// ag3427Docx 生成含必需占位符（默认含六类要素）的最小 docx。
func ag3427Docx(t *testing.T, paragraphs ...string) []byte {
	t.Helper()
	if len(paragraphs) == 0 {
		paragraphs = []string{
			"担保协议",
			"订单号：{{order_no}}，承租人：{{customer_name}}",
			"乐器序列号：{{instrument_sn}}，租期：{{lease_term}}",
			"月租：{{monthly_rent}}，押金：{{deposit_amount}}",
			"担保人：{{guarantor_names}}",
		}
	}
	var body strings.Builder
	for _, p := range paragraphs {
		body.WriteString("<w:p><w:r><w:t>")
		r := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;")
		body.WriteString(r.Replace(p))
		body.WriteString("</w:t></w:r></w:p>")
	}
	xml := `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>` +
		`<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>` +
		body.String() + `</w:body></w:document>`
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("word/document.xml")
	require.NoError(t, err)
	_, err = w.Write([]byte(xml))
	require.NoError(t, err)
	require.NoError(t, zw.Close())
	return buf.Bytes()
}

func ag3427FakeDocxZip(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("word/other.xml")
	require.NoError(t, err)
	_, err = w.Write([]byte("<x/>"))
	require.NoError(t, err)
	require.NoError(t, zw.Close())
	return buf.Bytes()
}

func ag3427Multipart(t *testing.T, fileName string, data []byte, fields map[string]string) (*bytes.Buffer, string) {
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

type ag3427Fixture struct {
	db           *gorm.DB
	tenantID     string
	orgID        string
	otherTenant  string
	customerID   string
	customerSub  string
	otherCustID  string
	otherCustSub string
	staffSub     string
	instrument   string
	privateDir   string
}

func ag3427Setup(t *testing.T) *ag3427Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := &ag3427Fixture{db: db}
	f.privateDir = t.TempDir()
	t.Setenv("AGREEMENT_SIGNED_DIR", f.privateDir)
	t.Setenv("STORAGE_MODE", "local")

	f.tenantID = uuid.New().String()
	f.orgID = uuid.New().String()
	f.otherTenant = uuid.New().String()
	require.NoError(t, db.Create(&models.Tenant{ID: f.tenantID, Name: "协议模板商户", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Tenant{ID: f.otherTenant, Name: "他租户", Status: "active"}).Error)

	f.customerID = uuid.New().String()
	f.customerSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.customerID, IAMSub: f.customerSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement3427-customer", Name: "张三", Phone: "13800000011", Status: "active",
	}).Error)

	f.otherCustID = uuid.New().String()
	f.otherCustSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.otherCustID, IAMSub: f.otherCustSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement3427-other", Name: "李四", Phone: "13800000012", Status: "active",
	}).Error)

	f.staffSub = uuid.New().String()
	f.instrument = uuid.New().String()
	require.NoError(t, db.Create(&models.Instrument{
		ID: f.instrument, TenantID: f.tenantID, SN: "AG3427-SN-001",
		CategoryName: "吉他", StockStatus: "available",
	}).Error)
	return f
}

func (f *ag3427Fixture) customerActor() testutil.TestActor {
	return testutil.TestActor{UserID: f.customerSub, Role: "USER"}
}

func (f *ag3427Fixture) staffActor() testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

func (f *ag3427Fixture) foreignStaffActor() testutil.TestActor {
	return testutil.TestActor{TenantID: f.otherTenant, OrgID: f.otherTenant, UserID: uuid.New().String(), Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

func (f *ag3427Fixture) router(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	r := gin.New()
	if actor.TenantID != "" || actor.UserID != "" || actor.Role != "" {
		r.Use(func(c *gin.Context) {
			c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
			c.Next()
		})
	}
	register(r)
	return r
}

func (f *ag3427Fixture) defaultRoutes(r *gin.Engine) {
	r.GET("/admin/agreement-templates", ListAgreementTemplates)
	r.POST("/admin/agreement-templates", CreateAgreementTemplate)
	r.POST("/admin/agreement-templates/:id/enable", EnableAgreementTemplate)
	r.POST("/admin/agreement-templates/:id/disable", DisableAgreementTemplate)
	r.GET("/admin/agreement-templates/:id/file", DownloadAgreementTemplate)
	r.GET("/orders/:id/agreement", GetOrderAgreement)
	r.GET("/orders/:id/agreement/instance", GetAgreementInstance)
}

func ag3427Do(r *gin.Engine, method, target string, body *bytes.Buffer, contentType string) *httptest.ResponseRecorder {
	var reader *bytes.Reader
	if body != nil {
		reader = bytes.NewReader(body.Bytes())
	} else {
		reader = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, target, reader)
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func (f *ag3427Fixture) uploadTemplate(t *testing.T, actor testutil.TestActor, fileName string, data []byte, scope string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	body, ct := ag3427Multipart(t, fileName, data, map[string]string{"scope_value": scope, "title": "担保协议 " + fileName})
	return ag3427Do(r, http.MethodPost, "/admin/agreement-templates", body, ct)
}

func (f *ag3427Fixture) enableTemplate(t *testing.T, actor testutil.TestActor, id, query string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	target := "/admin/agreement-templates/" + id + "/enable"
	if query != "" {
		target += "?" + query
	}
	return ag3427Do(r, http.MethodPost, target, nil, "")
}

func (f *ag3427Fixture) disableTemplate(t *testing.T, actor testutil.TestActor, id string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	return ag3427Do(r, http.MethodPost, "/admin/agreement-templates/"+id+"/disable", nil, "")
}

func (f *ag3427Fixture) listTemplates(t *testing.T, actor testutil.TestActor) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	return ag3427Do(r, http.MethodGet, "/admin/agreement-templates", nil, "")
}

func (f *ag3427Fixture) downloadTemplate(t *testing.T, actor testutil.TestActor, id string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	return ag3427Do(r, http.MethodGet, "/admin/agreement-templates/"+id+"/file", nil, "")
}

func (f *ag3427Fixture) getInstance(t *testing.T, actor testutil.TestActor, orderID string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	return ag3427Do(r, http.MethodGet, "/orders/"+orderID+"/agreement/instance", nil, "")
}

func (f *ag3427Fixture) getAgreement(t *testing.T, actor testutil.TestActor, orderID string) *httptest.ResponseRecorder {
	t.Helper()
	r := f.router(actor, f.defaultRoutes)
	return ag3427Do(r, http.MethodGet, "/orders/"+orderID+"/agreement", nil, "")
}

func ag3427ParseID(t *testing.T, rec *httptest.ResponseRecorder) (string, int) {
	t.Helper()
	var body struct {
		Code int `json:"code"`
		Data struct {
			ID string `json:"id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &body))
	return body.Data.ID, body.Code
}

// ag3427CreateOrder 创建订单（可选创建缺失的关联行由调用方控制）。
func ag3427CreateOrder(t *testing.T, db *gorm.DB, tenantID, userID, instrumentID, tier, orderNo string) models.Order {
	t.Helper()
	start, end := "2026-12-15", "2027-12-14"
	order := models.Order{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(),
		UserID: userID, InstrumentID: instrumentID, Level: "standard",
		LeaseTerm: 12, Status: models.OrderStatusReserved, DepositTier: tier,
		OrderNo: orderNo, MonthlyRent: models.FromYuan(500), Deposit: models.FromYuan(1000),
		StartDate: &start, EndDate: &end,
	}
	require.NoError(t, db.Create(&order).Error)
	return order
}

func ag3427AddGuarantors(t *testing.T, db *gorm.DB, orderID, userID string, names ...string) {
	t.Helper()
	for i, name := range names {
		g := models.Guarantor{
			ID: uuid.New().String(), UserID: userID,
			Name: name, Phone: fmt.Sprintf("1390000%04d", i+1),
		}
		require.NoError(t, db.Create(&g).Error)
		require.NoError(t, db.Create(&models.OrderGuarantor{OrderID: orderID, GuarantorID: g.ID}).Error)
	}
}

// ag3427SeedEnabledDocx 上传并启用一份 docx 模板，返回 (template id, docx bytes)。
func ag3427SeedEnabledDocx(t *testing.T, f *ag3427Fixture, scope string, docx []byte) (string, []byte) {
	t.Helper()
	rec := f.uploadTemplate(t, f.staffActor(), "agreement.docx", docx, scope)
	require.Equal(t, http.StatusOK, rec.Code, "upload template body=%s", rec.Body.String())
	id, code := ag3427ParseID(t, rec)
	require.Equal(t, 20000, code)
	en := f.enableTemplate(t, f.staffActor(), id, "")
	require.Equal(t, http.StatusOK, en.Code, "enable template body=%s", en.Body.String())
	return id, docx
}

// TestAgreement3427Upload 覆盖 R1：上传校验/版本自增/sha256/占位符/魔法字节。
func TestAgreement3427Upload(t *testing.T) {
	f := ag3427Setup(t)
	docx := ag3427Docx(t)

	recDocx := f.uploadTemplate(t, f.staffActor(), "agreement.docx", docx, "reduced")
	ag3427Token(t, "R1_DOCX", recDocx.Code)
	require.Equal(t, http.StatusOK, recDocx.Code, recDocx.Body.String())
	tplID, code := ag3427ParseID(t, recDocx)
	require.Equal(t, 20000, code)
	var row models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", tplID).First(&row).Error)
	require.Equal(t, 1, row.Version)
	shaOK := row.FileSHA256 == ag3427SHA(docx) && row.FileSHA256 != ""
	ag3427Token(t, "R1_SHA_RECORDED", ag3427Bit(shaOK))
	require.True(t, shaOK)

	recDocx2 := f.uploadTemplate(t, f.staffActor(), "agreement-v2.docx", docx, "reduced")
	require.Equal(t, http.StatusOK, recDocx2.Code, recDocx2.Body.String())
	tplID2, _ := ag3427ParseID(t, recDocx2)
	var row2 models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", tplID2).First(&row2).Error)
	ag3427Token(t, "R1_VERSION_NEXT", row2.Version)
	require.Equal(t, 2, row2.Version)

	recPDF := f.uploadTemplate(t, f.staffActor(), "agreement.pdf", []byte(ag3427PDF), "reduced")
	ag3427Token(t, "R1_PDF", recPDF.Code)
	require.Equal(t, http.StatusOK, recPDF.Code, recPDF.Body.String())

	recDOC := f.uploadTemplate(t, f.staffActor(), "agreement.doc", []byte(ag3427OLE2), "reduced")
	ag3427Token(t, "R1_DOC", recDOC.Code)
	require.Equal(t, http.StatusOK, recDOC.Code, recDOC.Body.String())

	recExe := f.uploadTemplate(t, f.staffActor(), "malware.exe", []byte("MZfake-exe"), "reduced")
	exeCode := ag3427ErrCode(t, recExe)
	ag3427Token(t, "R1_EXE", exeCode)
	require.Equal(t, http.StatusBadRequest, recExe.Code)
	require.Equal(t, 40003, exeCode)

	recFake := f.uploadTemplate(t, f.staffActor(), "fake.docx", ag3427FakeDocxZip(t), "reduced")
	fakeCode := ag3427ErrCode(t, recFake)
	ag3427Token(t, "R1_FAKEDOCX", fakeCode)
	require.Equal(t, http.StatusBadRequest, recFake.Code)
	require.Equal(t, 40003, fakeCode)

	large := bytes.Repeat([]byte("A"), 21*1024*1024)
	recLarge := f.uploadTemplate(t, f.staffActor(), "big.pdf", large, "reduced")
	largeCode := ag3427ErrCode(t, recLarge)
	ag3427Token(t, "R1_TOO_LARGE", largeCode)
	require.Equal(t, http.StatusBadRequest, recLarge.Code)
	require.Equal(t, 40003, largeCode)

	recScope := f.uploadTemplate(t, f.staffActor(), "agreement.docx", docx, "bad")
	scopeCode := ag3427ErrCode(t, recScope)
	ag3427Token(t, "R1_SCOPE_BAD", scopeCode)
	require.Equal(t, http.StatusBadRequest, recScope.Code)
	require.Equal(t, 40002, scopeCode)

	missingDocx := ag3427Docx(t, "只有订单号 {{order_no}}")
	recMissing := f.uploadTemplate(t, f.staffActor(), "missing.docx", missingDocx, "reduced")
	missingCode := ag3427ErrCode(t, recMissing)
	ag3427Token(t, "R1_MISSING_TOKEN", missingCode)
	require.Equal(t, http.StatusBadRequest, recMissing.Code)
	require.Equal(t, 40003, missingCode)

	ag3427Token(t, "R1_OK", 1)
}

func ag3427ErrCode(t *testing.T, rec *httptest.ResponseRecorder) int {
	t.Helper()
	var body struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &body), "body=%s", rec.Body.String())
	return body.Code
}

// TestAgreement3427EnableConflict 覆盖 R2：启用唯一性 / 并发 409 / replace 原子 / 仅 docx 可启用。
func TestAgreement3427EnableConflict(t *testing.T) {
	f := ag3427Setup(t)
	docx := ag3427Docx(t)

	recA := f.uploadTemplate(t, f.staffActor(), "a.docx", docx, "reduced")
	require.Equal(t, http.StatusOK, recA.Code, recA.Body.String())
	idA, _ := ag3427ParseID(t, recA)
	recB := f.uploadTemplate(t, f.staffActor(), "b.docx", docx, "reduced")
	require.Equal(t, http.StatusOK, recB.Code, recB.Body.String())
	idB, _ := ag3427ParseID(t, recB)

	enA := f.enableTemplate(t, f.staffActor(), idA, "")
	ag3427Token(t, "R2_ENABLE", enA.Code)
	require.Equal(t, http.StatusOK, enA.Code, enA.Body.String())

	enB := f.enableTemplate(t, f.staffActor(), idB, "replace=0")
	ag3427Token(t, "R2_CONFLICT", enB.Code)
	require.Equal(t, http.StatusConflict, enB.Code)
	require.Equal(t, 40900, ag3427ErrCode(t, enB))

	// replace=1：原子替换，旧版本停用且 disabled_at 非空。
	enBReplace := f.enableTemplate(t, f.staffActor(), idB, "replace=1")
	require.Equal(t, http.StatusOK, enBReplace.Code, enBReplace.Body.String())
	var oldRow models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", idA).First(&oldRow).Error)
	oldDisabled := !oldRow.IsEnabled && oldRow.DisabledAt != nil
	ag3427Token(t, "R2_REPLACE_OLD_DISABLED", ag3427Bit(oldDisabled))
	require.True(t, oldDisabled)

	// 仅 docx 可启用。
	recPDF := f.uploadTemplate(t, f.staffActor(), "x.pdf", []byte(ag3427PDF), "full")
	require.Equal(t, http.StatusOK, recPDF.Code, recPDF.Body.String())
	pdfID, _ := ag3427ParseID(t, recPDF)
	enPDF := f.enableTemplate(t, f.staffActor(), pdfID, "replace=0")
	nonDocx := ag3427ErrCode(t, enPDF)
	ag3427Token(t, "R2_NON_DOCX", nonDocx)
	require.Equal(t, http.StatusBadRequest, enPDF.Code)
	require.Equal(t, 40003, nonDocx)

	// 停用：is_enabled=false 且 enabled_at 保留。
	var beforeDisable models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", idB).First(&beforeDisable).Error)
	require.NotNil(t, beforeDisable.EnabledAt)
	dis := f.disableTemplate(t, f.staffActor(), idB)
	ag3427Token(t, "R2_DISABLE", dis.Code)
	require.Equal(t, http.StatusOK, dis.Code, dis.Body.String())
	var afterDisable models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", idB).First(&afterDisable).Error)
	require.False(t, afterDisable.IsEnabled)
	require.NotNil(t, afterDisable.DisabledAt)
	require.NotNil(t, afterDisable.EnabledAt, "enabled_at must be preserved on disable")
	// 停用后再启用（replace=0 无冲突）→ 200。
	reEnable := f.enableTemplate(t, f.staffActor(), idB, "replace=0")
	require.Equal(t, http.StatusOK, reEnable.Code, reEnable.Body.String())

	// 8 并发 replace=0 启用同一 scope（zero）的 8 个草稿 → 恰 1×200 其余 409。
	var drafts []string
	for i := 0; i < 8; i++ {
		rec := f.uploadTemplate(t, f.staffActor(), fmt.Sprintf("zero-%d.docx", i), docx, "zero")
		require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
		id, _ := ag3427ParseID(t, rec)
		drafts = append(drafts, id)
	}
	var wg sync.WaitGroup
	results := make(chan int, len(drafts))
	for _, id := range drafts {
		id := id
		wg.Add(1)
		go func() {
			defer wg.Done()
			r := f.router(f.staffActor(), f.defaultRoutes)
			rec := ag3427Do(r, http.MethodPost, "/admin/agreement-templates/"+id+"/enable?replace=0", nil, "")
			results <- rec.Code
		}()
	}
	wg.Wait()
	close(results)
	okCount, conflictCount := 0, 0
	for code := range results {
		switch code {
		case http.StatusOK:
			okCount++
		case http.StatusConflict:
			conflictCount++
		}
	}
	ag3427Token(t, "R2_CONCURRENT_OK", okCount)
	ag3427Token(t, "R2_CONCURRENT_CONFLICT", conflictCount)
	require.Equal(t, 1, okCount, "exactly one concurrent enable must succeed")
	require.Equal(t, 7, conflictCount, "the other 7 must conflict (409)")
	ag3427Token(t, "R2_OK", 1)
}

// ag3427SeedOrderFixture 创建带 2 位担保人的 reduced 订单，并确保 reduced 模板已启用。
func ag3427SeedOrderFixture(t *testing.T, f *ag3427Fixture, docx []byte) (models.Order, string) {
	t.Helper()
	tplID, _ := ag3427SeedEnabledDocx(t, f, "reduced", docx)
	order := ag3427CreateOrder(t, f.db, f.tenantID, f.customerID, f.instrument, "reduced", "YL20261213-"+strings.ToUpper(uuid.New().String()[:6]))
	ag3427AddGuarantors(t, f.db, order.ID, f.customerID, "担保人甲", "担保人乙")
	return order, tplID
}

// TestAgreement3427InstanceComplete 覆盖 R3：实例 PDF 要素完整 + 冻结幂等。
func TestAgreement3427InstanceComplete(t *testing.T) {
	f := ag3427Setup(t)
	docx := ag3427Docx(t)
	order, _ := ag3427SeedOrderFixture(t, f, docx)

	rec := f.getInstance(t, f.customerActor(), order.ID)
	ag3427Token(t, "R3_INSTANCE", rec.Code)
	require.Equal(t, http.StatusOK, rec.Code, rec.Body.String())
	require.Equal(t, "application/pdf", rec.Header().Get("Content-Type"))
	body := rec.Body.Bytes()
	require.True(t, bytes.HasPrefix(body, []byte("%PDF-")), "instance must be PDF")
	ag3427Token(t, "R3_PDF_MAGIC", 1)
	require.GreaterOrEqual(t, len(body), 2048)
	ag3427Token(t, "R3_PDF_BYTES_MIN", 1)

	// 段落装配产物（绘制输入）含六类要素：订单号/乐器 SN/租期/月租+押金/承租人/担保人。
	values, err := agreementValuesForOrderStrict(f.db, &order)
	require.NoError(t, err)
	lines, err := services.ParseAgreementParagraphs(docx)
	require.NoError(t, err)
	filled, _ := services.FillAgreementValues(lines, values)
	joined := strings.Join(filled, "\n")
	elements := 0
	if strings.Contains(joined, order.OrderNo) {
		elements++
	}
	if strings.Contains(joined, "AG3427-SN-001") {
		elements++
	}
	if strings.Contains(joined, "12 个月") {
		elements++
	}
	if strings.Contains(joined, "¥500.00") && strings.Contains(joined, "¥1,000.00") {
		elements++
	}
	if strings.Contains(joined, "张三") {
		elements++
	}
	if strings.Contains(joined, "担保人甲") && strings.Contains(joined, "担保人乙") {
		elements++
	}
	ag3427Token(t, "R3_ELEMENTS", elements)
	require.Equal(t, 6, elements, "filled=%s", joined)

	var row models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&row).Error)
	shaMatch := row.InstanceSHA256 == ag3427SHA(body) && row.InstanceSHA256 != ""
	ag3427Token(t, "R3_SHA_MATCH", ag3427Bit(shaMatch))
	require.True(t, shaMatch)
	require.NotNil(t, row.InstanceGeneratedAt)
	ag3427Token(t, "R3_GENERATED_AT", 1)

	second := f.getInstance(t, f.customerActor(), order.ID)
	require.Equal(t, http.StatusOK, second.Code, second.Body.String())
	secondEqual := ag3427SHA(second.Body.Bytes()) == ag3427SHA(body)
	ag3427Token(t, "R3_SECOND_SHA_EQUAL", ag3427Bit(secondEqual))
	require.True(t, secondEqual)
	var row2 models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&row2).Error)
	keyStable := row2.InstanceStorageKey == row.InstanceStorageKey && row2.InstanceStorageKey != ""
	ag3427Token(t, "R3_KEY_STABLE", ag3427Bit(keyStable))
	require.True(t, keyStable)
	ag3427Token(t, "R3_OK", 1)
}

// TestAgreement3427InstanceIncomplete 覆盖 R4：要素缺失/DB 读取失败 → 5xx，不落盘。
func TestAgreement3427InstanceIncomplete(t *testing.T) {
	f := ag3427Setup(t)
	docx := ag3427Docx(t)
	ag3427SeedEnabledDocx(t, f, "reduced", docx)

	type scenario struct {
		name  string
		token string
		build func() models.Order
	}
	scenarios := []scenario{
		{
			name:  "no-instrument",
			token: "R4_NO_INSTRUMENT",
			build: func() models.Order {
				tenantID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Tenant{ID: tenantID, Name: "T", Status: "active"}).Error)
				userID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.User{ID: userID, IAMSub: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(), Username: "u-" + userID[:6], Name: "张三", Status: "active"}).Error)
				instrumentID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Instrument{ID: instrumentID, TenantID: tenantID, SN: "SN-" + instrumentID[:6], CategoryName: "吉他", StockStatus: "available"}).Error)
				// 乐器行存在但 SN 缺失（DB FK 阻止删行）：要素缺失必须 5xx。
				require.NoError(t, f.db.Model(&models.Instrument{}).Where("id = ?", instrumentID).Update("sn", "").Error)
				order := ag3427CreateOrder(t, f.db, tenantID, userID, instrumentID, "reduced", "YL-INSTR-"+uuid.New().String()[:6])
				ag3427AddGuarantors(t, f.db, order.ID, userID, "甲", "乙")
				return order
			},
		},
		{
			name:  "no-tenant",
			token: "R4_NO_TENANT",
			build: func() models.Order {
				tenantID := uuid.New().String() // 不建 tenant 行
				userID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.User{ID: userID, IAMSub: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(), Username: "u-" + userID[:6], Name: "张三", Status: "active"}).Error)
				instrumentID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Instrument{ID: instrumentID, TenantID: tenantID, SN: "SN-" + instrumentID[:6], CategoryName: "吉他", StockStatus: "available"}).Error)
				order := ag3427CreateOrder(t, f.db, tenantID, userID, instrumentID, "reduced", "YL-TENANT-"+uuid.New().String()[:6])
				ag3427AddGuarantors(t, f.db, order.ID, userID, "甲", "乙")
				return order
			},
		},
		{
			name:  "no-customer",
			token: "R4_NO_CUSTOMER",
			build: func() models.Order {
				tenantID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Tenant{ID: tenantID, Name: "T", Status: "active"}).Error)
				userID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.User{ID: userID, IAMSub: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(), Username: "u-" + userID[:6], Name: "张三", Status: "active"}).Error)
				// 承租人姓名缺失（DB FK 阻止删行）：要素缺失必须 5xx。
				require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", userID).Update("name", "").Error)
				instrumentID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Instrument{ID: instrumentID, TenantID: tenantID, SN: "SN-" + instrumentID[:6], CategoryName: "吉他", StockStatus: "available"}).Error)
				order := ag3427CreateOrder(t, f.db, tenantID, userID, instrumentID, "reduced", "YL-CUST-"+uuid.New().String()[:6])
				ag3427AddGuarantors(t, f.db, order.ID, userID, "甲", "乙")
				return order
			},
		},
		{
			name:  "no-guarantor",
			token: "R4_NO_GUARANTOR",
			build: func() models.Order {
				tenantID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Tenant{ID: tenantID, Name: "T", Status: "active"}).Error)
				userID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.User{ID: userID, IAMSub: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(), Username: "u-" + userID[:6], Name: "张三", Status: "active"}).Error)
				instrumentID := uuid.New().String()
				require.NoError(t, f.db.Create(&models.Instrument{ID: instrumentID, TenantID: tenantID, SN: "SN-" + instrumentID[:6], CategoryName: "吉他", StockStatus: "available"}).Error)
				order := ag3427CreateOrder(t, f.db, tenantID, userID, instrumentID, "reduced", "YL-GUAR-"+uuid.New().String()[:6])
				ag3427AddGuarantors(t, f.db, order.ID, userID, "仅一位")
				return order
			},
		},
	}

	notPersisted := 1
	noPDFBody := 1
	for _, sc := range scenarios {
		order := sc.build()
		actor := testutil.TestActor{TenantID: order.TenantID, OrgID: order.OrgID, UserID: f.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
		rec := f.getInstance(t, actor, order.ID)
		ag3427Token(t, sc.token, rec.Code)
		require.Equal(t, http.StatusInternalServerError, rec.Code, "%s body=%s", sc.name, rec.Body.String())
		if bytes.Contains(rec.Body.Bytes(), []byte("%PDF")) {
			noPDFBody = 0
		}
		var row models.OrderAgreement
		err := f.db.Where("order_id = ?", order.ID).First(&row).Error
		if err == nil && row.InstanceStorageKey != "" {
			notPersisted = 0
		}
		instanceFile := filepath.Join(f.privateDir, services.AgreementInstanceKey(order.ID))
		if _, statErr := os.Stat(instanceFile); statErr == nil {
			notPersisted = 0
		}
	}
	ag3427Token(t, "R4_NOT_PERSISTED", notPersisted)
	ag3427Token(t, "R4_NO_PDF_BODY", noPDFBody)
	require.Equal(t, 1, notPersisted, "failed generation must not persist any instance file/key")
	require.Equal(t, 1, noPDFBody)
	ag3427Token(t, "R4_OK", 1)
}

// TestAgreement3427AuthzStorage 覆盖 R5：鉴权 / 私有存储 / 公开路径不可达 / 模板下载权限。
func TestAgreement3427AuthzStorage(t *testing.T) {
	f := ag3427Setup(t)
	docx := ag3427Docx(t)
	tplID, _ := ag3427SeedEnabledDocx(t, f, "reduced", docx)
	order := ag3427CreateOrder(t, f.db, f.tenantID, f.customerID, f.instrument, "reduced", "YL-AUTHZ-001")
	ag3427AddGuarantors(t, f.db, order.ID, f.customerID, "甲", "乙")
	require.Equal(t, http.StatusOK, f.getInstance(t, f.customerActor(), order.ID).Code)

	anon := f.getInstance(t, testutil.TestActor{}, order.ID)
	ag3427Token(t, "R5_ANON", anon.Code)
	require.Equal(t, http.StatusUnauthorized, anon.Code)

	other := f.getInstance(t, testutil.TestActor{UserID: f.otherCustSub, Role: "USER"}, order.ID)
	ag3427Token(t, "R5_OTHER_CUSTOMER", other.Code)
	require.Equal(t, http.StatusNotFound, other.Code)

	cross := f.getInstance(t, f.foreignStaffActor(), order.ID)
	ag3427Token(t, "R5_OTHER_TENANT_STAFF", cross.Code)
	require.Equal(t, http.StatusNotFound, cross.Code)

	emptyRole := f.getInstance(t, testutil.TestActor{UserID: f.otherCustSub, Role: ""}, order.ID)
	ag3427Token(t, "R5_EMPTY_ROLE", emptyRole.Code)
	require.Equal(t, http.StatusNotFound, emptyRole.Code)

	var row models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&row).Error)
	var tplRow models.AgreementTemplate
	require.NoError(t, f.db.Where("id = ?", tplID).First(&tplRow).Error)
	prefixOK := strings.HasPrefix(row.InstanceStorageKey, services.AgreementInstanceKeyPrefix) &&
		strings.HasPrefix(tplRow.StorageKey, services.AgreementTemplateKeyPrefix)
	ag3427Token(t, "R5_STORAGE_PREFIX", ag3427Bit(prefixOK))
	require.True(t, prefixOK)

	privateAbs, err := filepath.Abs(f.privateDir)
	require.NoError(t, err)
	staticAbs, err := filepath.Abs("./uploads")
	require.NoError(t, err)
	outside := privateAbs != staticAbs && !strings.HasPrefix(privateAbs, staticAbs+string(filepath.Separator))
	_, instStat := os.Stat(filepath.Join(privateAbs, row.InstanceStorageKey))
	outsideOK := outside && instStat == nil
	ag3427Token(t, "R5_FILE_OUTSIDE_STATIC", ag3427Bit(outsideOK))
	require.True(t, outsideOK)

	staticRouter := f.router(testutil.TestActor{}, func(r *gin.Engine) {
		r.Static("/uploads", staticAbs)
		f.defaultRoutes(r)
	})
	publicStatus := http.StatusNotFound
	probeTargets := []string{
		"/uploads/" + row.InstanceStorageKey,
		"/uploads/" + tplRow.StorageKey,
		"/uploads/media/" + row.InstanceStorageKey,
	}
	for _, target := range probeTargets {
		rec := ag3427Do(staticRouter, http.MethodGet, target, nil, "")
		if rec.Code != http.StatusNotFound {
			publicStatus = rec.Code
		}
	}
	ag3427Token(t, "R5_PUBLIC_UPLOADS", publicStatus)
	require.Equal(t, http.StatusNotFound, publicStatus, "private keys must not be reachable via /uploads")

	statusPayload := f.getAgreement(t, f.customerActor(), order.ID)
	listPayload := f.listTemplates(t, f.staffActor())
	noPath := !bytes.Contains(statusPayload.Body.Bytes(), []byte("storage_key")) &&
		!bytes.Contains(statusPayload.Body.Bytes(), []byte("agreements_instance/")) &&
		!bytes.Contains(listPayload.Body.Bytes(), []byte("storage_key")) &&
		!bytes.Contains(listPayload.Body.Bytes(), []byte("agreements_template/"))
	ag3427Token(t, "R5_PAYLOAD_NO_PATH", ag3427Bit(noPath))
	require.True(t, noPath, "status/list payload must not leak storage keys")

	// 模板下载权限：真实注册表 + RequireCusPerm("banner:manage")；仅有 order:update 的员工 → 403。
	prevRegistry := middleware.PermissionRegistry
	realRegistry := services.NewPermissionRegistry()
	middleware.PermissionRegistry = realRegistry
	t.Cleanup(func() { middleware.PermissionRegistry = prevRegistry })
	orderUpdateBit := realRegistry.GetCusPermBit("order:update")
	require.GreaterOrEqual(t, orderUpdateBit, 0)
	limitedStaff := testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.orgID, UserID: f.staffSub, Role: "ADMIN",
		SysPerm: 0, CusPerm: int64(1) << uint(orderUpdateBit),
	}
	permRouter := f.router(limitedStaff, func(r *gin.Engine) {
		admin := r.Group("")
		admin.Use(middleware.RequireCusPerm("banner:manage"))
		admin.GET("/admin/agreement-templates/:id/file", DownloadAgreementTemplate)
	})
	forbidden := ag3427Do(permRouter, http.MethodGet, "/admin/agreement-templates/"+tplID+"/file", nil, "")
	ag3427Token(t, "R5_TEMPLATE_DOWNLOAD_FORBIDDEN", forbidden.Code)
	require.Equal(t, http.StatusForbidden, forbidden.Code)
	ag3427Token(t, "R5_OK", 1)
}

// TestAgreement3427Versioning 覆盖 R6：历史版本 / 停用语义 / 冻结实例不被换版影响。
func TestAgreement3427Versioning(t *testing.T) {
	f := ag3427Setup(t)
	docxV1 := ag3427Docx(t, "V1 订单号：{{order_no}} 承租人：{{customer_name}} {{instrument_sn}} {{lease_term}} {{monthly_rent}} {{deposit_amount}} {{guarantor_names}}")
	docxV2 := ag3427Docx(t, "V2 订单号：{{order_no}} 承租人：{{customer_name}} {{instrument_sn}} {{lease_term}} {{monthly_rent}} {{deposit_amount}} {{guarantor_names}}")
	tplV1, _ := ag3427SeedEnabledDocx(t, f, "reduced", docxV1)

	order1 := ag3427CreateOrder(t, f.db, f.tenantID, f.customerID, f.instrument, "reduced", "YL-VER-001")
	ag3427AddGuarantors(t, f.db, order1.ID, f.customerID, "甲", "乙")
	first := f.getInstance(t, f.customerActor(), order1.ID)
	require.Equal(t, http.StatusOK, first.Code, first.Body.String())
	sha1 := ag3427SHA(first.Body.Bytes())
	var row1 models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order1.ID).First(&row1).Error)
	require.Equal(t, 1, row1.TemplateVersion)
	key1 := row1.InstanceStorageKey

	// 停用 v1 后，已冻结实例原字节返回、模板版本不变。
	require.Equal(t, http.StatusOK, f.disableTemplate(t, f.staffActor(), tplV1).Code)
	afterDisable := f.getInstance(t, f.customerActor(), order1.ID)
	require.Equal(t, http.StatusOK, afterDisable.Code, afterDisable.Body.String())
	disabledFrozen := ag3427SHA(afterDisable.Body.Bytes()) == sha1
	ag3427Token(t, "R6_DISABLED_FROZEN_SHA", ag3427Bit(disabledFrozen))
	require.True(t, disabledFrozen)
	var row1After models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order1.ID).First(&row1After).Error)
	versionStable := row1After.TemplateVersion == 1 && row1After.InstanceStorageKey == key1
	ag3427Token(t, "R6_TEMPLATE_VERSION_STABLE", ag3427Bit(versionStable))
	require.True(t, versionStable)

	// 启用 v2 后：新订单用 v2；已冻结的 order1 仍为 v1 原字节。
	recV2 := f.uploadTemplate(t, f.staffActor(), "v2.docx", docxV2, "reduced")
	require.Equal(t, http.StatusOK, recV2.Code, recV2.Body.String())
	tplV2, _ := ag3427ParseID(t, recV2)
	enV2 := f.enableTemplate(t, f.staffActor(), tplV2, "replace=0")
	require.Equal(t, http.StatusOK, enV2.Code, enV2.Body.String())

	afterV2 := f.getInstance(t, f.customerActor(), order1.ID)
	require.Equal(t, http.StatusOK, afterV2.Code, afterV2.Body.String())
	newVersionFrozen := ag3427SHA(afterV2.Body.Bytes()) == sha1
	ag3427Token(t, "R6_NEW_VERSION_FROZEN_SHA", ag3427Bit(newVersionFrozen))
	require.True(t, newVersionFrozen)

	order2 := ag3427CreateOrder(t, f.db, f.tenantID, f.customerID, f.instrument, "reduced", "YL-VER-002")
	ag3427AddGuarantors(t, f.db, order2.ID, f.customerID, "甲", "乙")
	second := f.getInstance(t, f.customerActor(), order2.ID)
	require.Equal(t, http.StatusOK, second.Code, second.Body.String())
	var row2 models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order2.ID).First(&row2).Error)
	require.Equal(t, 2, row2.TemplateVersion)
	require.Equal(t, 2, row2.TemplateVersion, "new order uses newly enabled v2")

	// 无启用模板的新订单 → 404 + 40400。
	require.Equal(t, http.StatusOK, f.disableTemplate(t, f.staffActor(), tplV2).Code)
	order3 := ag3427CreateOrder(t, f.db, f.tenantID, f.customerID, f.instrument, "reduced", "YL-VER-003")
	ag3427AddGuarantors(t, f.db, order3.ID, f.customerID, "甲", "乙")
	noTpl := f.getInstance(t, f.customerActor(), order3.ID)
	ag3427Token(t, "R6_NO_TEMPLATE", noTpl.Code)
	require.Equal(t, http.StatusNotFound, noTpl.Code)
	require.Equal(t, 40400, ag3427ErrCode(t, noTpl))

	// 历史 v1 仍在列表且可鉴权下载。
	list := f.listTemplates(t, f.staffActor())
	historyListed := list.Code == http.StatusOK &&
		strings.Contains(list.Body.String(), tplV1) &&
		strings.Contains(list.Body.String(), tplV2)
	dl := f.downloadTemplate(t, f.staffActor(), tplV1)
	historyListed = historyListed && dl.Code == http.StatusOK && bytes.Equal(dl.Body.Bytes(), docxV1)
	ag3427Token(t, "R6_HISTORY_LISTED", ag3427Bit(historyListed))
	require.True(t, historyListed)
	ag3427Token(t, "R6_OK", 1)
}
