package handlers

// #3297：扫码绑定（账户合并 X→Y）后，人员管理员工列表展示的名字必须是
// 「管理员创建员工账号时设定的姓名」。
//
//   R1 姓名随员工身份转移：IAM 授权该组织 → Y.name = X.name（X.name 不变），
//      审计 details.name_transfer=migrated，重放幂等；IAM 未授权 → 不改名。
//   R2 生产入口 GET /api/admin/personnel（merchant_admin）：列表读 users.name，
//      搜索同列，改名即时生效（证明不是读已废止的 X 行）。
//   R3 IAM 账户名镜像：syncMergedAccountLocal 在本地事务后 PUT IAM；
//      镜像失败显式返回 error 且本地姓名保留；重放重试镜像。
//
// 每条用例把机器可判定取值打到 t.Logf（`T3297_LOG_<TOKEN>=<int>`），由
// scripts/verify-3297.sh 归一为计划 `## Evidence Contract` 的 token。

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// 3297AdminName 是夹具里管理员创建员工账号时设定的姓名。
const adminName3297 = "原员工C"

// 3297PersonalName 是顾客账户自填的姓名（合并前人员管理显示的旧值）。
const personalName3297 = "顾客A"

// log3297 输出一条可被 runner 归一为合同 token 的取值行。
func log3297(t *testing.T, token string, value int) {
	t.Helper()
	t.Logf("T3297_LOG_%s=%d", token, value)
}

// tok3297 把布尔判定折叠成 1/0（合同 token 只接受整数）。
func tok3297(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// loadUser3297 读回一行用户（避免使用夹具里的内存快照）。
func loadUser3297(t *testing.T, id string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, database.GetDB().Where("id = ?", id).First(&u).Error)
	return u
}

// mergeAudits3297 读回 ACCOUNT_MERGE 审计行。
func mergeAudits3297(t *testing.T) []models.AuditLog {
	t.Helper()
	var audits []models.AuditLog
	require.NoError(t, database.GetDB().Where("action = ?", "ACCOUNT_MERGE").Find(&audits).Error)
	return audits
}

// auditDetails3297 解析审计 details。
func auditDetails3297(t *testing.T, audit models.AuditLog) map[string]interface{} {
	t.Helper()
	require.NotNil(t, audit.Details)
	var details map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &details))
	return details
}

// R1：姓名随员工身份转移（授权态）+ 重放幂等。
func TestAccountMergeTransfersAdminAssignedName_3297(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, iamAuthority2794(env.tenantID, env.orgID)))

	retired := loadUser3297(t, env.x.ID)
	survivor := loadUser3297(t, env.y.ID)

	log3297(t, "R1_SURVIVOR_NAME_IS_ADMIN", tok3297(survivor.Name == adminName3297))
	log3297(t, "R1_RETIRED_NAME_UNCHANGED", tok3297(retired.Name == adminName3297))
	log3297(t, "R1_RETIRED_OBSOLETE", tok3297(retired.Status == "obsolete"))
	log3297(t, "R1_SURVIVOR_ACTIVE", tok3297(survivor.Status == "active"))

	audits := mergeAudits3297(t)
	require.Len(t, audits, 1, "合并必须且只写一条 ACCOUNT_MERGE 审计")
	details := auditDetails3297(t, audits[0])
	log3297(t, "R1_AUDIT_NAME_TRANSFER_MIGRATED", tok3297(details["name_transfer"] == "migrated"))
	log3297(t, "R1_AUDIT_COUNT", len(audits))

	// 重放：姓名稳定，审计不重复（status CAS 仍是幂等键）。
	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, iamAuthority2794(env.tenantID, env.orgID)))
	replayed := loadUser3297(t, env.y.ID)
	log3297(t, "R1_REPLAY_NAME_STABLE", tok3297(replayed.Name == adminName3297))
	assert.Len(t, mergeAudits3297(t), 1, "重放不得再写审计")

	assert.Equal(t, adminName3297, survivor.Name, "存活账户必须继承管理员设定的姓名")
	assert.Equal(t, adminName3297, retired.Name, "被废止账户姓名保持不变")
}

// R1 负例：IAM 未授权该组织 → staff 行不跟随、姓名不改、审计记 none。
func TestAccountMergeNameSkippedWithoutIAMGrant_3297(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, nil))

	survivor := loadUser3297(t, env.y.ID)
	log3297(t, "R1_SKIP_NO_GRANT_NAME_UNCHANGED", tok3297(survivor.Name == personalName3297))

	audits := mergeAudits3297(t)
	require.Len(t, audits, 1, "合并必须且只写一条 ACCOUNT_MERGE 审计")
	details := auditDetails3297(t, audits[0])
	log3297(t, "R1_SKIP_NO_GRANT_AUDIT_NONE", tok3297(details["name_transfer"] == "none"))

	// 未授权时 staff 行留在已废止的 X（fail-closed，与 #2794 D3 同一谓词）。
	var rowsOnRetired int64
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("user_id = ?", env.x.ID).Count(&rowsOnRetired).Error)
	assert.EqualValues(t, 1, rowsOnRetired, "未授权时商户成员行必须留在 X")
}

// personnelRows3297 走生产入口 GET /api/admin/personnel。
func personnelRows3297(t *testing.T, env *mergeEnv2567, query string) []map[string]interface{} {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{
				TenantID: env.tenantID, OrgID: env.tenantID, UserID: env.y.ID,
				Role: "ADMIN", SysPerm: -1, CusPerm: -1,
			}.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.GET("/admin/personnel", NewPersonnelHandler().List)

	req := httptest.NewRequest(http.MethodGet, "/admin/personnel?"+query, nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Data struct {
			List []map[string]interface{} `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return resp.Data.List
}

// R2：人员管理列表（生产入口）显示管理员设定的姓名，来源是 users.name。
func TestPersonnelShowsAdminAssignedName_3297(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, iamAuthority2794(env.tenantID, env.orgID)))

	rows := personnelRows3297(t, env, "page=1&page_size=50")
	log3297(t, "R2_LIST_ROW_COUNT", len(rows))
	require.Len(t, rows, 1, "合并后人员管理只剩存活账户一行：%v", rows)

	row := rows[0]
	name, _ := row["name"].(string)
	userID, _ := row["user_id"].(string)
	log3297(t, "R2_LIST_NAME_IS_ADMIN", tok3297(name == adminName3297))
	log3297(t, "R2_LIST_ROW_IS_SURVIVOR", tok3297(userID == env.y.ID))

	hitsAdmin := personnelRows3297(t, env, "page=1&page_size=50&name="+adminName3297)
	hitsPersonal := personnelRows3297(t, env, "page=1&page_size=50&name="+personalName3297)
	log3297(t, "R2_SEARCH_ADMIN_NAME_HITS", len(hitsAdmin))
	log3297(t, "R2_SEARCH_PERSONAL_NAME_HITS", len(hitsPersonal))

	// 列表读的就是 users.name：改这一列，列表立即跟着变（不是 obsolete X 行）。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", env.y.ID).Update("name", "改名后").Error)
	renamed := personnelRows3297(t, env, "page=1&page_size=50")
	renamedOK := false
	if len(renamed) == 1 {
		got, _ := renamed[0]["name"].(string)
		renamedOK = got == "改名后"
	}
	log3297(t, "R2_RENAME_REFLECTED", tok3297(renamedOK))
}

// fakeIAM3297 是 syncMergedAccountLocal 的最小假 IAM：
//   - POST /api/v1/auth/token → 服务令牌
//   - GET  /api/v1/users/{id} → 合并后 Y 的关系（授权 grantOrgID）
//   - PUT  /api/v1/users/{id} → 可切换状态，记录次数与 body
type fakeIAM3297 struct {
	mu        sync.Mutex
	srv       *httptest.Server
	grantOrg  string
	putStatus int
	putCalls  int
	putNames  []string
}

func newFakeIAM3297(t *testing.T, grantOrg string) *fakeIAM3297 {
	t.Helper()
	f := &fakeIAM3297{grantOrg: grantOrg, putStatus: http.StatusOK}
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/v1/auth/token" {
			writeJSON(w, map[string]interface{}{
				"access_token": "fake-service-token-3297", "expires_in": 3600, "token_type": "Bearer",
			})
			return
		}
		f.mu.Lock()
		status := f.putStatus
		switch r.Method {
		case http.MethodGet:
			org := f.grantOrg
			f.mu.Unlock()
			writeJSON(w, map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": org, "role": "STAFF", "is_active": true},
				},
			})
			return
		case http.MethodPut:
			raw, _ := io.ReadAll(r.Body)
			f.putCalls++
			var body struct {
				Name string `json:"name"`
			}
			_ = json.Unmarshal(raw, &body)
			f.putNames = append(f.putNames, body.Name)
			f.mu.Unlock()
			if status != http.StatusOK {
				w.WriteHeader(status)
				_, _ = w.Write([]byte(`{"error":"iam rejected"}`))
				return
			}
			writeJSON(w, map[string]interface{}{"id": strings.TrimPrefix(r.URL.Path, "/api/v1/users/")})
			return
		}
		f.mu.Unlock()
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return f
}

func (f *fakeIAM3297) setPutStatus(status int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.putStatus = status
}

func (f *fakeIAM3297) snapshot() (calls int, names []string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.putCalls, append([]string(nil), f.putNames...)
}

// R3：本地事务后把姓名镜像到 IAM 账户名；失败显式返回，重放重试。
func TestMergedNameMirrorsToIAM_3297(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	fake := newFakeIAM3297(t, env.tenantID)

	require.NoError(t, syncMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub))

	calls, names := fake.snapshot()
	log3297(t, "R3_IAM_PUT_COUNT", calls)
	putNameIsAdmin := calls == 1 && names[0] == adminName3297
	log3297(t, "R3_IAM_PUT_NAME_IS_ADMIN", tok3297(putNameIsAdmin))

	// 负例：IAM 拒绝镜像 → 必须返回 error（不得静默），本地姓名保留。
	fake.setPutStatus(http.StatusInternalServerError)
	err := syncMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub)
	log3297(t, "R3_MIRROR_ERROR_RETURNED", tok3297(err != nil))
	require.Error(t, err, "镜像失败必须返回 error（禁止 log 后继续）")
	localAfterFail := loadUser3297(t, env.y.ID)
	log3297(t, "R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL", tok3297(localAfterFail.Name == adminName3297))

	// 恢复后重放：识别「已转移」并重试镜像。
	fake.setPutStatus(http.StatusOK)
	require.NoError(t, syncMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub))
	replayCalls, _ := fake.snapshot()
	log3297(t, "R3_REPLAY_MIRROR_RETRIED", tok3297(replayCalls == calls+2))
}
