package handlers

// #2242：实名审核历史留存 + 姓名搜索（审批快照写入 audit_logs；历史端点）。
// 红绿口径：父提交无 /history 端点（404）且 details 无实名快照 → 本测试失败。

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

const frhFullIDCard = "110101199001011234"

type frhEnv struct {
	router *gin.Engine
	batchA string
	batchR string
	userA  string
	userR  string
}

func newFrhEnv(t *testing.T) (frhEnv, func() *gin.Engine) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	operator := uuid.NewString()
	actor := testutil.TestActor{TenantID: "", OrgID: "", UserID: operator, Role: "NAMESPACE_ADMIN"}

	// A：待审核（注册类，用户未采录实名 → approve 时由员工填写 5 项）
	userA := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userA, IAMSub: uuid.NewString(), Name: "历史甲", Phone: "13900004401", Status: "active",
		TenantID:     "00000000-0000-0000-0000-000000000000",
		OrgID:        "00000000-0000-0000-0000-000000000000",
		IdPhotoFront: strPtr3876("/uploads/media/front.jpg"),
		IdPhotoBack:  strPtr3876("/uploads/media/back.jpg"),
	}).Error)
	batchA := uuid.NewString()
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: batchA, UserID: userA, Status: "pending", Kind: "registration", SubmittedAt: time.Now(),
	}).Error)

	// R：待审核（驳回场景）
	userR := uuid.NewString()
	realNameR := "历史乙"
	idNoR := "110101198802021234"
	expireR := "2036-02-02"
	authorityR := "北京市公安局"
	addressR := "北京市海淀区XX路2号"
	require.NoError(t, db.Create(&models.User{
		ID: userR, IAMSub: uuid.NewString(), Name: "历史乙", Phone: "13900004402", Status: "active",
		TenantID:     "00000000-0000-0000-0000-000000000000",
		OrgID:        "00000000-0000-0000-0000-000000000000",
		IdPhotoFront: strPtr3876("/uploads/media/front.jpg"),
		IdPhotoBack:  strPtr3876("/uploads/media/back.jpg"),
		RealName:     &realNameR, IdCardNo: &idNoR,
		IdCardExpire: &expireR, IdCardAuthority: &authorityR, IdCardAddress: &addressR,
	}).Error)
	batchR := uuid.NewString()
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: batchR, UserID: userR, Status: "pending", Kind: "registration", SubmittedAt: time.Now(),
	}).Error)

	h := &FaceReviewHandler{}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/admin/face-review/:batchId/open", h.OpenSession)
	r.POST("/admin/face-review/:batchId", h.Review)
	r.GET("/admin/face-review/history", h.History)

	return frhEnv{router: r, batchA: batchA, batchR: batchR, userA: userA, userR: userR}, nil
}

func frhCall(t *testing.T, r *gin.Engine, method, path string, body interface{}) (int, string) {
	t.Helper()
	if method == http.MethodPost && strings.HasPrefix(path, "/admin/face-review/") && body != nil {
		if m, ok := body.(map[string]interface{}); ok {
			if _, has := m["session_token"]; !has {
				batchID := strings.TrimPrefix(path, "/admin/face-review/")
				w := postReviewCompat3876(t, r, batchID, m)
				return w.Code, w.Body.String()
			}
		}
	}
	var raw *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		raw = bytes.NewReader(b)
	} else {
		raw = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, raw)
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func TestFaceReviewHistory_ApproveSnapshotAndSearch_2242(t *testing.T) {
	env, _ := newFrhEnv(t)

	// approve：用户未采录 → 员工填写 5 项
	code, body := frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchA, map[string]interface{}{
		"action": "approve", "real_name": "张三",
		"id_card_no": frhFullIDCard, "id_card_expire": "2030-01-01",
		"id_card_authority": "北京市公安局", "id_card_address": "北京市朝阳区",
		"name_matches_id_card": true, // #3298
	})
	require.Equal(t, http.StatusOK, code, body)

	// 快照落 audit_logs（值级断言 + 掩码负例）
	conn := getTestDB(t)
	var log models.AuditLog
	require.NoError(t, conn.Where("action = ? AND resource_id = ?", "face_review_approve", env.userA).First(&log).Error)
	require.NotNil(t, log.Details)
	assert.Contains(t, *log.Details, "张三")
	assert.Contains(t, *log.Details, "****1234")
	assert.NotContains(t, *log.Details, frhFullIDCard, "快照不得含证件号明文")
	assert.Contains(t, *log.Details, "北京市公安局")

	// 历史列表
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history", nil)
	require.Equal(t, http.StatusOK, code, body)
	var resp struct {
		Data struct {
			List  []map[string]interface{} `json:"list"`
			Total int                      `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	require.Equal(t, 1, resp.Data.Total)
	item := resp.Data.List[0]
	assert.Equal(t, env.batchA, item["batch_id"])
	assert.Equal(t, "approve", item["result"])
	assert.Equal(t, "张三", item["real_name"])
	assert.Equal(t, "****1234", item["id_card_no_masked"])
	assert.NotContains(t, body, frhFullIDCard, "历史响应不得返回证件号明文")

	// 姓名搜索：命中 / 未命中
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?real_name=%E5%BC%A0", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	assert.Equal(t, 1, resp.Data.Total, "按姓名『张』应命中")

	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?real_name=%E4%B8%8D%E5%AD%98%E5%9C%A8", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	assert.Equal(t, 0, resp.Data.Total, "未命中姓名应为 0")
}

func TestFaceReviewHistory_RejectAndActionFilter_2242(t *testing.T) {
	env, _ := newFrhEnv(t)

	code, body := frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchR, map[string]interface{}{
		"action": "reject", "reason": "证件模糊", "reject_code": "id_photo_unclear", // #3298
	})
	require.Equal(t, http.StatusOK, code, body)

	conn := getTestDB(t)
	var log models.AuditLog
	require.NoError(t, conn.Where("action = ? AND resource_id = ?", "face_review_reject", env.userR).First(&log).Error)
	require.NotNil(t, log.Details)
	assert.Contains(t, *log.Details, "证件模糊", "标准码可选备注仍写入审计快照 reject_note")
	assert.Contains(t, *log.Details, "****1234")
	assert.NotContains(t, *log.Details, "110101198802021234", "驳回快照同样不得含明文")

	var resp struct {
		Data struct {
			List  []map[string]interface{} `json:"list"`
			Total int                      `json:"total"`
		} `json:"data"`
	}
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?action=reject", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	require.Equal(t, 1, resp.Data.Total)
	assert.Equal(t, "reject", resp.Data.List[0]["result"])
	assert.NotContains(t, resp.Data.List[0]["reject_reason"], "证件模糊", "#3547 标准码顾客文案不展示审核备注")
	assert.NotContains(t, resp.Data.List[0]["reject_reason"], "审核备注")
	assert.Contains(t, resp.Data.List[0]["reject_reason"], "身份证照片不清晰或不完整")
	assert.Contains(t, resp.Data.List[0]["reject_reason"], "请重新上传清晰、完整的身份证正反面照片")
	assert.Equal(t, "历史乙", resp.Data.List[0]["real_name"])
}

func getTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	return database.GetDB()
}

// #2242 审计修复：改名后历史仍展示/可检索**审批快照姓名**（Bug 1/2 回归）。
func TestFaceReviewHistory_SnapshotNameSurvivesRename_2242(t *testing.T) {
	env, _ := newFrhEnv(t)

	code, body := frhCall(t, env.router, http.MethodPost, "/admin/face-review/"+env.batchA, map[string]interface{}{
		"action": "approve", "real_name": "张三",
		"id_card_no": frhFullIDCard, "id_card_expire": "2030-01-01",
		"id_card_authority": "北京市公安局", "id_card_address": "北京市朝阳区",
		"name_matches_id_card": true, // #3298
	})
	require.Equal(t, http.StatusOK, code, body)

	// 模拟管理员在用户详情改名（审批之后）
	conn := getTestDB(t)
	newName := "李四"
	require.NoError(t, conn.Model(&models.User{}).Where("id = ?", env.userA).Update("real_name", newName).Error)

	var resp struct {
		Data struct {
			List  []map[string]interface{} `json:"list"`
			Total int                      `json:"total"`
		} `json:"data"`
	}
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	require.Equal(t, 1, resp.Data.Total)
	assert.Equal(t, "张三", resp.Data.List[0]["real_name"], "历史必须展示审批快照姓名（改名不影响）")

	// 按审批时姓名可检索；按新姓名不应命中该历史（快照优先）
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?real_name=%E5%BC%A0%E4%B8%89", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	assert.Equal(t, 1, resp.Data.Total, "按审批时姓名『张三』应命中")

	// 搜索口径 = 审批快照名 ∪ 当前实名（审计裁定：快照一并匹配；展示以快照为准）
	code, body = frhCall(t, env.router, http.MethodGet, "/admin/face-review/history?real_name=%E6%9D%8E%E5%9B%9B", nil)
	require.Equal(t, http.StatusOK, code, body)
	require.NoError(t, json.Unmarshal([]byte(body), &resp))
	assert.Equal(t, 1, resp.Data.Total, "按当前实名『李四』也可检索（快照优先展示仍为张三）")
	assert.Equal(t, "张三", resp.Data.List[0]["real_name"])
}

// #2242 审计修复：权限负例（SysPerm 无 bit18 → 40303）。
func TestFaceReviewHistory_RequiresSysPerm_2242(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	_ = db

	noPerm := testutil.TestActor{TenantID: "", OrgID: "", UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: 1 << 0}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(noPerm.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.GET("/admin/face-review/history", middleware.RequireSysPerm(middleware.SysPermUserUpdate), (&FaceReviewHandler{}).History)

	req := httptest.NewRequest(http.MethodGet, "/admin/face-review/history", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	assert.Equal(t, http.StatusForbidden, w.Code)
	assert.Contains(t, w.Body.String(), "40303")
}
