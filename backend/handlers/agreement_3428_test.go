package handlers

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// #3428 定向测试：签署件上传 / 幂等 / 审核状态机 / 鉴权与私有存储 / 待审队列。
//
// 契约 token 由用例以 `#3428 NAME=VALUE` 打印（`t.Logf`），证据 runner
// （scripts/verify-3428.sh）抓取后写入 docs/evidence/3428/R*.txt；
// token 的唯一源是计划（docs/evidence/3428/plan.md）的 Evidence Contract。
//
// 夹具契约：数据访问只经 testfixtures.SetupTestDB(t)（禁止自建连接 / 局部 DDL / TRUNCATE）。

const (
	ag3428PDF  = "%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<<>>\n%%EOF\n"
	ag3428JPEG = "\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
)

func ag3428PNG() []byte {
	return []byte("\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89")
}

func ag3428Ptr(s string) *string { return &s }

func ag3428SHA(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// ag3428Multipart 构造 multipart 请求体（字段名固定为 file）。
func ag3428Multipart(t *testing.T, fileName string, data []byte) (*bytes.Buffer, string) {
	t.Helper()
	body := &bytes.Buffer{}
	w := multipart.NewWriter(body)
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

type ag3428Fixture struct {
	db           *gorm.DB
	tenantID     string
	orgID        string
	otherTenant  string
	customerID   string
	customerSub  string
	otherCustID  string
	otherCustSub string
	staffID      string
	staffSub     string
	instrument   string
	signedDir    string
}

func ag3428Setup(t *testing.T) *ag3428Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := &ag3428Fixture{db: db}
	f.tenantID = uuid.New().String()
	f.orgID = uuid.New().String()
	f.otherTenant = uuid.New().String()

	// 签署件私有目录：每个用例独立临时目录（静态根 ./uploads 之外）。
	f.signedDir = t.TempDir()
	t.Setenv("AGREEMENT_SIGNED_DIR", f.signedDir)
	t.Setenv("STORAGE_MODE", "local")

	require.NoError(t, db.Create(&models.Tenant{ID: f.tenantID, Name: "担保协议商户", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Tenant{ID: f.otherTenant, Name: "他租户", Status: "active"}).Error)

	f.customerID = uuid.New().String()
	f.customerSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.customerID, IAMSub: f.customerSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-customer", Name: "张三", Phone: "13800000001", Status: "active",
	}).Error)

	f.otherCustID = uuid.New().String()
	f.otherCustSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.otherCustID, IAMSub: f.otherCustSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-other-customer", Name: "李四", Phone: "13800000002", Status: "active",
	}).Error)

	f.staffID = uuid.New().String()
	f.staffSub = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: f.staffID, IAMSub: f.staffSub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "agreement-staff", Name: "员工甲", Status: "active",
	}).Error)

	f.instrument = uuid.New().String()
	require.NoError(t, db.Create(&models.Instrument{
		ID: f.instrument, TenantID: f.tenantID, SN: "AG3428-SN-001",
		CategoryName: "吉他", StockStatus: "available",
	}).Error)

	return f
}

// customer 是生产语义的顾客身份：JWT 的 tid 为空（AGENTS.md「customer 的 oid/tid 为空」）。
// 若给顾客填 tenant，工单会被当作员工上下文（含上传 403），掩盖归属校验缺陷。
func (f *ag3428Fixture) customer() testutil.TestActor {
	return testutil.TestActor{UserID: f.customerSub, Role: "USER"}
}

// customerActor 允许指定「非标准」顾客上下文（如 role claim 为空）。
func (f *ag3428Fixture) customerActor(role string) testutil.TestActor {
	return testutil.TestActor{UserID: f.customerSub, Role: role}
}

func (f *ag3428Fixture) staff() testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

func (f *ag3428Fixture) foreignStaff() testutil.TestActor {
	return testutil.TestActor{TenantID: f.otherTenant, OrgID: f.otherTenant, UserID: uuid.New().String(), Role: "ADMIN", SysPerm: -1, CusPerm: -1}
}

// order 创建订单（默认承租人 = 顾客甲）。
func (f *ag3428Fixture) order(t *testing.T, status, tier string) models.Order {
	t.Helper()
	return f.orderFor(t, status, tier, f.customerID)
}

func (f *ag3428Fixture) orderFor(t *testing.T, status, tier, userID string) models.Order {
	t.Helper()
	order := models.Order{
		ID: uuid.New().String(), TenantID: f.tenantID, OrgID: f.orgID,
		UserID: userID, InstrumentID: f.instrument, Level: "standard",
		LeaseTerm: 12, Status: status, DepositTier: tier,
		OrderNo:     "YL20261213-" + strings.ToUpper(uuid.New().String()[:6]),
		MonthlyRent: models.FromYuan(500), Deposit: models.FromYuan(1000),
		StartDate: ag3428Ptr("2026-12-15"), EndDate: ag3428Ptr("2027-12-14"),
	}
	require.NoError(t, f.db.Create(&order).Error)
	return order
}

// enableTemplate 直接落一条启用模板（模板管理端点属 #3427，本单不实现）。
func (f *ag3428Fixture) enableTemplate(t *testing.T, scopeValue string) models.AgreementTemplate {
	t.Helper()
	now := time.Now()
	tpl := models.AgreementTemplate{
		ID: uuid.New().String(), ScopeType: models.AgreementScopeTypeDepositTier,
		ScopeValue: scopeValue, Version: 1, Title: "担保协议 V1",
		StorageKey: "agreement_template_test.docx", FileName: "template.docx",
		FileSize: 1024, FileSHA256: strings.Repeat("a", 64),
		IsEnabled: true, EnabledAt: &now, CreatedAt: now, UpdatedAt: now,
	}
	require.NoError(t, f.db.Create(&tpl).Error)
	return tpl
}

// router 构造带 actor 上下文的 gin 引擎并挂载生产 handler。
func (f *ag3428Fixture) router(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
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

func ag3428Routes(r *gin.Engine) {
	r.GET("/api/orders/:id/agreement", GetOrderAgreement)
	r.POST("/api/orders/:id/agreement/signed", UploadSignedAgreement)
	r.GET("/api/orders/:id/agreement/signed", GetSignedAgreement)
	r.GET("/api/agreements/pending-review", ListPendingAgreementReviews)
	r.POST("/api/orders/:id/agreement/review", ReviewAgreement)
}

type ag3428Resp struct {
	status int
	body   map[string]interface{}
	raw    []byte
	header http.Header
}

func (r ag3428Resp) code() int {
	if v, ok := r.body["code"].(float64); ok {
		return int(v)
	}
	return 0
}

func (r ag3428Resp) data() map[string]interface{} {
	if v, ok := r.body["data"].(map[string]interface{}); ok {
		return v
	}
	return map[string]interface{}{}
}

func ag3428Do(t *testing.T, r *gin.Engine, method, target string, body *bytes.Buffer, contentType string) ag3428Resp {
	t.Helper()
	var rdr io.Reader
	if body != nil {
		rdr = body
	}
	req := httptest.NewRequest(method, target, rdr)
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	out := ag3428Resp{status: w.Code, raw: w.Body.Bytes(), header: w.Header().Clone()}
	_ = json.Unmarshal(out.raw, &out.body)
	return out
}

func (f *ag3428Fixture) upload(t *testing.T, actor testutil.TestActor, orderID, fileName string, data []byte) ag3428Resp {
	t.Helper()
	body, ct := ag3428Multipart(t, fileName, data)
	return ag3428Do(t, f.router(actor, ag3428Routes), http.MethodPost,
		"/api/orders/"+orderID+"/agreement/signed", body, ct)
}

func (f *ag3428Fixture) review(t *testing.T, actor testutil.TestActor, orderID, payload string) ag3428Resp {
	t.Helper()
	return ag3428Do(t, f.router(actor, ag3428Routes), http.MethodPost,
		"/api/orders/"+orderID+"/agreement/review", bytes.NewBufferString(payload), "application/json")
}

func (f *ag3428Fixture) getAgreement(t *testing.T, actor testutil.TestActor, orderID string) ag3428Resp {
	t.Helper()
	return ag3428Do(t, f.router(actor, ag3428Routes), http.MethodGet, "/api/orders/"+orderID+"/agreement", nil, "")
}

func (f *ag3428Fixture) getSigned(t *testing.T, actor testutil.TestActor, orderID string) ag3428Resp {
	t.Helper()
	return ag3428Do(t, f.router(actor, ag3428Routes), http.MethodGet, "/api/orders/"+orderID+"/agreement/signed", nil, "")
}

func (f *ag3428Fixture) queue(t *testing.T, actor testutil.TestActor) ag3428Resp {
	t.Helper()
	return ag3428Do(t, f.router(actor, ag3428Routes), http.MethodGet, "/api/agreements/pending-review", nil, "")
}

func ag3428Token(t *testing.T, name string, value interface{}) {
	t.Helper()
	t.Logf("#3428 %s=%v", name, value)
}

func (f *ag3428Fixture) countRows(t *testing.T, model interface{}, where string, args ...interface{}) int64 {
	t.Helper()
	var n int64
	q := f.db.Model(model)
	if where != "" {
		q = q.Where(where, args...)
	}
	require.NoError(t, q.Count(&n).Error)
	return n
}

// TestAgreement3428Upload 覆盖 R1：成功路径 + 坏输入拒绝（类型/大小/无模板/非本人）。
func TestAgreement3428Upload(t *testing.T) {
	f := ag3428Setup(t)
	f.enableTemplate(t, "reduced")
	order := f.order(t, models.OrderStatusReserved, "reduced")

	pdf := f.upload(t, f.customer(), order.ID, "signed.pdf", []byte(ag3428PDF))
	ag3428Token(t, "R1_PDF", pdf.status)
	require.Equal(t, http.StatusOK, pdf.status, "PDF 应上传成功: %s", string(pdf.raw))
	ag3428Token(t, "R1_STATUS", pdf.data()["status"])
	require.Equal(t, models.AgreementStatusPendingReview, pdf.data()["status"])

	jpeg := f.upload(t, f.customer(), order.ID, "signed.jpg", []byte(ag3428JPEG))
	ag3428Token(t, "R1_JPEG", jpeg.status)
	require.Equal(t, http.StatusOK, jpeg.status, "JPEG 应上传成功: %s", string(jpeg.raw))

	// .exe：magic byte 不是白名单类型。
	exe := f.upload(t, f.customer(), order.ID, "signed.exe", []byte("MZ\x90\x00executable-bytes"))
	ag3428Token(t, "R1_EXE", exe.code())
	require.Equal(t, http.StatusBadRequest, exe.status)
	require.Equal(t, 40003, exe.code())

	// 伪装扩展名：文件名 .png 但内容是文本 → 必须按内容判红。
	fake := f.upload(t, f.customer(), order.ID, "signed.png", []byte("this is definitely not a png"))
	ag3428Token(t, "R1_FAKE_EXT", fake.code())
	require.Equal(t, http.StatusBadRequest, fake.status)
	require.Equal(t, 40003, fake.code())

	// 超限：11MiB。
	big := make([]byte, 11<<20)
	copy(big, ag3428PNG())
	tooLarge := f.upload(t, f.customer(), order.ID, "signed.png", big)
	ag3428Token(t, "R1_TOO_LARGE", tooLarge.code())
	require.Equal(t, http.StatusBadRequest, tooLarge.status)
	require.Equal(t, 40003, tooLarge.code())

	// 无适用模板（未启用 zero 档模板）→ 40002。
	noTemplateOrder := f.order(t, models.OrderStatusReserved, "zero")
	noTpl := f.upload(t, f.customer(), noTemplateOrder.ID, "signed.pdf", []byte(ag3428PDF))
	ag3428Token(t, "R1_NO_TEMPLATE", noTpl.code())
	require.Equal(t, http.StatusBadRequest, noTpl.status)
	require.Equal(t, 40002, noTpl.code())

	// 他人订单（顾客乙不属于该订单）→ 404。
	otherOrder := f.orderFor(t, models.OrderStatusReserved, "reduced", f.otherCustID)
	otherActor := testutil.TestActor{UserID: f.customerSub, Role: "USER"}
	notOwner := f.upload(t, otherActor, otherOrder.ID, "signed.pdf", []byte(ag3428PDF))
	ag3428Token(t, "R1_NOT_OWNER", notOwner.status)
	require.Equal(t, http.StatusNotFound, notOwner.status)

	// 匿名 → 401。
	anon := f.upload(t, testutil.TestActor{}, order.ID, "signed.pdf", []byte(ag3428PDF))
	ag3428Token(t, "R1_ANON", anon.status)
	require.Equal(t, http.StatusUnauthorized, anon.status)

	ag3428Token(t, "R1_OK", 1)
}

// TestAgreement3428Idempotent 覆盖 R2：同订单连续上传 2 次 → 仅 1 条待审记录。
func TestAgreement3428Idempotent(t *testing.T) {
	f := ag3428Setup(t)
	f.enableTemplate(t, "reduced")
	order := f.order(t, models.OrderStatusReserved, "reduced")

	first := []byte(ag3428JPEG)
	second := append([]byte(ag3428JPEG), []byte("second-copy")...)

	require.Equal(t, http.StatusOK, f.upload(t, f.customer(), order.ID, "a.jpg", first).status)
	secondResp := f.upload(t, f.customer(), order.ID, "b.jpg", second)
	require.Equal(t, http.StatusOK, secondResp.status)

	rows := f.countRows(t, &models.OrderAgreement{}, "order_id = ?", order.ID)
	ag3428Token(t, "R2_ROWS", rows)
	require.EqualValues(t, 1, rows, "同订单只能有一行（order_id 唯一）")

	var agreement models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&agreement).Error)
	ag3428Token(t, "R2_UPLOAD_COUNT", agreement.UploadCount)
	require.Equal(t, 2, agreement.UploadCount)

	queue := f.queue(t, f.staff())
	items, _ := queue.data()["list"].([]interface{})
	ag3428Token(t, "R2_QUEUE_ROWS", len(items))
	require.Equal(t, 1, len(items), "待审队列只能有 1 条")

	logs := f.countRows(t, &models.AgreementReviewLog{}, "order_id = ? AND action = ?", order.ID, models.AgreementActionUpload)
	ag3428Token(t, "R2_UPLOAD_LOGS", logs)
	require.EqualValues(t, 2, logs)

	shaSecond := ag3428SHA(second)
	ag3428Token(t, "R2_SHA_SECOND", ag3428BoolInt(agreement.SignedSHA256 == shaSecond))
	require.Equal(t, shaSecond, agreement.SignedSHA256, "signed_sha256 必须是第二次的内容")

	ag3428Token(t, "R2_OK", 1)
}

// TestAgreement3428Review 覆盖 R3：审核状态机（通过/驳回/必填原因/重传清空并归档）。
func TestAgreement3428Review(t *testing.T) {
	f := ag3428Setup(t)
	f.enableTemplate(t, "reduced")
	order := f.order(t, models.OrderStatusReserved, "reduced")

	require.Equal(t, http.StatusOK, f.upload(t, f.customer(), order.ID, "a.pdf", []byte(ag3428PDF)).status)

	approve := f.review(t, f.staff(), order.ID, `{"decision":"approve"}`)
	ag3428Token(t, "R3_APPROVE", approve.data()["status"])
	require.Equal(t, http.StatusOK, approve.status, "通过应成功: %s", string(approve.raw))
	require.Equal(t, models.AgreementStatusApproved, approve.data()["status"])

	// 非 pending_review 的审核 → 40002（已通过不能重复审核）。
	nonPending := f.review(t, f.staff(), order.ID, `{"decision":"approve"}`)
	ag3428Token(t, "R3_NON_PENDING", nonPending.code())
	require.Equal(t, http.StatusBadRequest, nonPending.status)
	require.Equal(t, 40002, nonPending.code())

	// 重传 → 回到 pending_review。
	reupload := f.upload(t, f.customer(), order.ID, "b.pdf", []byte(ag3428PDF+"rev2"))
	require.Equal(t, http.StatusOK, reupload.status)
	var afterFirstReupload models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&afterFirstReupload).Error)
	ag3428Token(t, "R3_REUPLOAD_STATUS", afterFirstReupload.Status)
	require.Equal(t, models.AgreementStatusPendingReview, afterFirstReupload.Status)

	// 驳回但无原因 → 40002。
	noReason := f.review(t, f.staff(), order.ID, `{"decision":"reject"}`)
	ag3428Token(t, "R3_REJECT_NO_REASON", noReason.code())
	require.Equal(t, http.StatusBadRequest, noReason.status)
	require.Equal(t, 40002, noReason.code())

	// 驳回 + 原因 → rejected 且原因落库。
	reject := f.review(t, f.staff(), order.ID, `{"decision":"reject","reason":"签字不清"}`)
	ag3428Token(t, "R3_REJECT", reject.data()["status"])
	require.Equal(t, models.AgreementStatusRejected, reject.data()["status"])

	var afterReject models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&afterReject).Error)
	ag3428Token(t, "R3_REJECT_REASON_STORED", ag3428BoolInt(afterReject.RejectReason == "签字不清"))
	require.Equal(t, "签字不清", afterReject.RejectReason)

	// 再上传 → pending_review 且 reject_reason 清空；旧原因保留在日志。
	require.Equal(t, http.StatusOK, f.upload(t, f.customer(), order.ID, "c.pdf", []byte(ag3428PDF+"rev3")).status)
	var afterReupload models.OrderAgreement
	require.NoError(t, f.db.Where("order_id = ?", order.ID).First(&afterReupload).Error)
	ag3428Token(t, "R3_REJECT_REASON_CLEARED", ag3428BoolInt(afterReupload.RejectReason == ""))
	require.Equal(t, "", afterReupload.RejectReason)
	require.Equal(t, models.AgreementStatusPendingReview, afterReupload.Status)

	archived := f.countRows(t, &models.AgreementReviewLog{},
		"order_id = ? AND action = ? AND reason = ?", order.ID, models.AgreementActionReject, "签字不清")
	ag3428Token(t, "R3_REJECT_LOG_ARCHIVED", ag3428BoolInt(archived >= 1))
	require.GreaterOrEqual(t, archived, int64(1), "旧驳回原因必须归档在 agreement_review_logs")

	// 重传后再通过。
	approveAgain := f.review(t, f.staff(), order.ID, `{"decision":"approve"}`)
	ag3428Token(t, "R3_APPROVE_AFTER_REUPLOAD", approveAgain.data()["status"])
	require.Equal(t, models.AgreementStatusApproved, approveAgain.data()["status"])

	ag3428Token(t, "R3_OK", 1)
}

// TestAgreement3428Authz 覆盖 R4：鉴权 / 私有存储 / 公开路径不可达 / 目录守卫。
func TestAgreement3428Authz(t *testing.T) {
	f := ag3428Setup(t)
	f.enableTemplate(t, "reduced")
	order := f.order(t, models.OrderStatusReserved, "reduced")

	require.Equal(t, http.StatusOK, f.upload(t, f.customer(), order.ID, "a.pdf", []byte(ag3428PDF)).status)

	// 匿名读状态 / 读签字件 → 401。
	apiAnon := f.getAgreement(t, testutil.TestActor{}, order.ID)
	ag3428Token(t, "R4_API_ANON", apiAnon.status)
	require.Equal(t, http.StatusUnauthorized, apiAnon.status)

	signedAnon := f.getSigned(t, testutil.TestActor{}, order.ID)
	ag3428Token(t, "R4_SIGNED_ANON", signedAnon.status)
	require.Equal(t, http.StatusUnauthorized, signedAnon.status)

	// 他人顾客读本人不可见的订单 → 404。
	otherCustomer := testutil.TestActor{UserID: f.otherCustSub, Role: "USER"}
	otherCust := f.getAgreement(t, otherCustomer, order.ID)
	ag3428Token(t, "R4_OTHER_CUSTOMER", otherCust.status)
	require.Equal(t, http.StatusNotFound, otherCust.status)

	// 他租户员工 → 404。
	otherTenant := f.getAgreement(t, f.foreignStaff(), order.ID)
	ag3428Token(t, "R4_OTHER_TENANT_STAFF", otherTenant.status)
	require.Equal(t, http.StatusNotFound, otherTenant.status)

	// role claim 为空的顾客 token 读他人订单 → 仍必须 404（旧实现按 role=='USER' 才过滤 → 可绕过）。
	emptyRole := testutil.TestActor{UserID: f.otherCustSub, Role: ""}
	emptyRoleResp := f.getAgreement(t, emptyRole, order.ID)
	ag3428Token(t, "R4_EMPTY_ROLE_OTHER_ORDER", emptyRoleResp.status)
	require.Equal(t, http.StatusNotFound, emptyRoleResp.status)

	// 承租人本人可读签字件（鉴权读取成功）。
	readOK := f.getSigned(t, f.customer(), order.ID)
	ag3428Token(t, "R4_READ_AUTH_OK", readOK.status)
	require.Equal(t, http.StatusOK, readOK.status)
	require.Equal(t, ag3428PDF, string(readOK.raw))

	// 落盘目录在静态根之外。
	privAbs, err := filepath.Abs(f.signedDir)
	require.NoError(t, err)
	staticAbs, err := filepath.Abs("./uploads")
	require.NoError(t, err)
	outside := !strings.HasPrefix(privAbs, staticAbs+string(filepath.Separator)) && privAbs != staticAbs
	storedKey := services.AgreementSignedKey(order.ID, 1, ".pdf")
	_, statErr := os.Stat(filepath.Join(privAbs, storedKey))
	ag3428Token(t, "R4_FILE_OUTSIDE_STATIC_ROOT", ag3428BoolInt(outside && statErr == nil))
	require.True(t, outside, "私有目录必须在静态根之外")
	require.NoError(t, statErr, "签字件必须落在私有目录")

	// 公开静态路径不可达：gin.Static 挂真实静态根，签名 key 在 /uploads 下必须 404。
	staticRouter := f.router(testutil.TestActor{}, func(r *gin.Engine) {
		r.Static("/uploads", staticAbs)
		ag3428Routes(r)
	})
	publicHits := []string{"/uploads/" + storedKey, "/uploads/media/" + storedKey}
	publicStatus := http.StatusNotFound
	for _, target := range publicHits {
		resp := ag3428Do(t, staticRouter, http.MethodGet, target, nil, "")
		if resp.status != http.StatusNotFound {
			publicStatus = resp.status
		}
	}
	ag3428Token(t, "R4_PUBLIC_UPLOADS_PATH", publicStatus)
	require.Equal(t, http.StatusNotFound, publicStatus, "签署件不得经 /uploads 公开路径读取")

	// 载荷不含存储路径。
	payload := f.getAgreement(t, f.customer(), order.ID)
	noPath := !bytes.Contains(payload.raw, []byte("agreements_signed/")) &&
		!bytes.Contains(payload.raw, []byte("signed_storage_key"))
	ag3428Token(t, "R4_PAYLOAD_NO_STORAGE_PATH", ag3428BoolInt(noPath))
	require.True(t, noPath, "状态载荷不得下发存储路径")

	// 目录守卫：AGREEMENT_SIGNED_DIR 指向静态根内 → 构造 error（fail-closed），
	// 且上传端点 500、公开目录里不产生任何文件。
	guardDir := filepath.Join(staticAbs, "private-signed-guard")
	t.Setenv("AGREEMENT_SIGNED_DIR", guardDir)
	_, guardErr := services.NewSignedAgreementStorage()
	ag3428Token(t, "R4_DIR_GUARD", ag3428BoolInt(guardErr != nil))
	require.Error(t, guardErr, "私有目录落在静态根内必须 fail-closed")

	guardOrder := f.order(t, models.OrderStatusReserved, "reduced")
	guardResp := f.upload(t, f.customer(), guardOrder.ID, "a.pdf", []byte(ag3428PDF))
	require.Equal(t, http.StatusInternalServerError, guardResp.status)
	_, leaked := os.Stat(guardDir)
	require.True(t, os.IsNotExist(leaked), "守卫失败时不得在公开静态根内创建目录")

	ag3428Token(t, "R4_OK", 1)
}

// TestAgreement3428Queue 覆盖 R5：员工待审队列（租户隔离 + 字段完整）。
func TestAgreement3428Queue(t *testing.T) {
	f := ag3428Setup(t)
	// 模板是平台级的：同一 scope 只允许一个启用版本，本用例内只启用一次。
	tpl := f.enableTemplate(t, "reduced")

	mine := f.order(t, models.OrderStatusReserved, "reduced")
	require.Equal(t, http.StatusOK, f.upload(t, f.customer(), mine.ID, "a.pdf", []byte(ag3428PDF)).status)

	// 他租户的待审行（直接落库：本单不提供跨租户写入入口），复用同一份平台模板。
	otherUserID := uuid.New().String()
	require.NoError(t, f.db.Create(&models.User{
		ID: otherUserID, IAMSub: uuid.New().String(), TenantID: f.otherTenant, OrgID: f.otherTenant,
		Username: "agreement-foreign-customer", Name: "他租户顾客", Status: "active",
	}).Error)
	otherOrder := models.Order{
		ID: uuid.New().String(), TenantID: f.otherTenant, OrgID: f.otherTenant,
		UserID: otherUserID, InstrumentID: f.instrument, Level: "standard",
		LeaseTerm: 12, Status: models.OrderStatusReserved, DepositTier: "reduced",
		OrderNo: "YL20261213-OTHER", MonthlyRent: models.FromYuan(500), Deposit: models.FromYuan(1000),
	}
	require.NoError(t, f.db.Create(&otherOrder).Error)
	require.NoError(t, f.db.Create(&models.OrderAgreement{
		ID: uuid.New().String(), OrderID: otherOrder.ID, TenantID: f.otherTenant,
		TemplateID: tpl.ID, TemplateVersion: 1,
		Status: models.AgreementStatusPendingReview, SignedStorageKey: "agreements_signed/other/1.pdf",
		UploadCount: 1, CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)

	queue := f.queue(t, f.staff())
	require.Equal(t, http.StatusOK, queue.status, "队列应成功: %s", string(queue.raw))
	total, _ := queue.data()["total"].(float64)
	ag3428Token(t, "R5_QUEUE_TOTAL", int(total))
	require.Equal(t, 1, int(total), "只应看到本租户 1 条")
	ag3428Token(t, "R5_TENANT_ONLY", ag3428BoolInt(int(total) == 1))

	items, _ := queue.data()["list"].([]interface{})
	require.Len(t, items, 1)
	item, _ := items[0].(map[string]interface{})
	required := []string{"order_no", "customer_name", "instrument_sn", "deposit_tier", "upload_count", "has_signed_file"}
	fieldsOK := true
	for _, key := range required {
		if _, ok := item[key]; !ok {
			fieldsOK = false
			t.Logf("队列字段缺失: %s", key)
		}
	}
	ag3428Token(t, "R5_FIELDS", ag3428BoolInt(fieldsOK))
	require.True(t, fieldsOK)
	require.Equal(t, "张三", item["customer_name"])
	require.Equal(t, "AG3428-SN-001", item["instrument_sn"])
	require.Equal(t, true, item["has_signed_file"])

	noPath := !bytes.Contains(queue.raw, []byte("agreements_signed/")) &&
		!bytes.Contains(queue.raw, []byte("signed_storage_key"))
	ag3428Token(t, "R5_NO_STORAGE_PATH", ag3428BoolInt(noPath))
	require.True(t, noPath)

	// 无 tid 的员工上下文 → 403。
	noTenant := f.queue(t, testutil.TestActor{UserID: f.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1})
	ag3428Token(t, "R5_NO_TENANT", noTenant.status)
	require.Equal(t, http.StatusForbidden, noTenant.status)

	// 顾客调用审核 → 403（非员工）。
	nonStaff := f.review(t, f.customer(), mine.ID, `{"decision":"approve"}`)
	ag3428Token(t, "R5_NON_STAFF", nonStaff.status)
	require.Equal(t, http.StatusForbidden, nonStaff.status)

	ag3428Token(t, "R5_OK", 1)
}

func ag3428BoolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}
