package handlers

// #3257 R9（D-15）：迁移 API 幂等 —— 存量 5 行迁移走
// `PUT /api/admin/users/:id/roles {"role_code":"merchant_staff"}`（runbook §3.3）。
// 对同一用户连续两次下发同一目标角色必须：
//   - 两次都 200（不因关系已存在而失败）；
//   - 下发的 IAM 关系角色恒为 `STAFF`（`merchant_staff → STAFF`，#3257 D-2）；
//   - fake IAM 侧最终只有一条关系（重复 PUT 是 update，不是新建）；
//   - 不改 `functional_roles`（技师身份由 fn 承载，迁移只改关系角色）；
//   - 失败调用 0。
//
// 机器可判定 token（scripts/verify-3257.sh r9）：
//
//	MIGRATION_IDEMPOTENT_PUTS=2
//	MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=1
//	MIGRATION_DUPLICATE_RELATIONS=0
//	MIGRATION_FAILED_CALLS=0
//	MIGRATION_MISMATCH=0

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// iamRelations3257 是**有状态** fake IAM：把 (user, org) 关系按 upsert 语义保存，
// 于是「第二次 PUT 不会新建关系」可被机器判定（len(orgs) 恒为 1）。
type iamRelations3257 struct {
	mu       sync.Mutex
	orgs     map[string]map[string]string // sub → org → role
	rolePuts int
	fnWrites int
	failures int
}

func newIAMRelations3257(t *testing.T) *iamRelations3257 {
	t.Helper()
	m := &iamRelations3257{orgs: map[string]map[string]string{}}
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-3257", "expires_in": 3600})
	})
	// GET /api/v1/users/{sub} → active（pendingActivationGuard 走真实路径）
	// POST /api/v1/users/{sub}/roles → 模板分配（本用例必须 0 次）
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 5 && parts[4] == "roles" {
			m.mu.Lock()
			m.fnWrites++
			m.mu.Unlock()
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		sub := ""
		if len(parts) >= 4 {
			sub = parts[3]
		}
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"id": sub, "status": "active"}})
	})
	// PUT /api/v1/organizations/{org}/users/{sub}/role → upsert 关系角色
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if r.Method == http.MethodPut && len(parts) >= 7 && parts[4] == "users" && parts[6] == "role" {
			org, sub := parts[3], parts[5]
			var req struct {
				Role string `json:"role"`
			}
			_ = json.NewDecoder(r.Body).Decode(&req)
			m.mu.Lock()
			m.rolePuts++
			if m.orgs[sub] == nil {
				m.orgs[sub] = map[string]string{}
			}
			m.orgs[sub][org] = req.Role
			m.mu.Unlock()
			if req.Role == "" {
				m.mu.Lock()
				m.failures++
				m.mu.Unlock()
				w.WriteHeader(http.StatusBadRequest)
				writeJSON(w, map[string]string{"error": "empty role"})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{{"id": "tmpl-repair_technician", "code": "repair_technician"}})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-3257"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	return m
}

func (m *iamRelations3257) relationCount(sub string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.orgs[sub])
}

func (m *iamRelations3257) finalRole(sub string) string {
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.orgs[sub]) != 1 {
		return ""
	}
	for _, role := range m.orgs[sub] {
		return role
	}
	return ""
}

func TestSetUserRoleMigrationIdempotent3257(t *testing.T) {
	gin.SetMode(gin.TestMode)
	mock := newIAMRelations3257(t)

	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)

	// 商户级技师（存量 4 行的形态）：本地 role=repair_technician，无 site_members 行。
	localID := uuid.NewString()
	iamSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: iamSub, TenantID: tenantID, OrgID: tenantID,
		Username: "tech3257" + uuid.NewString()[:6], Name: "商户技师", Role: "repair_technician", Status: "active",
	}).Error)

	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: uuid.NewString(), Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewPermissionManageHandler(database.GetDB(), services.NewIAMClient(), nil)
	r.PUT("/admin/users/:id/roles", h.SetUserRole)

	put := func() *httptest.ResponseRecorder {
		b, _ := json.Marshal(map[string]interface{}{"role_code": "merchant_staff"})
		req := httptest.NewRequest(http.MethodPut, "/admin/users/"+localID+"/roles", bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer tok-3257")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}

	w1 := put()
	w2 := put()

	puts := 0
	for _, w := range []*httptest.ResponseRecorder{w1, w2} {
		if w.Code == http.StatusOK {
			puts++
		} else {
			t.Logf("PUT failed: http=%d body=%s", w.Code, w.Body.String())
		}
	}

	finalRole := mock.finalRole(iamSub)
	duplicates := mock.relationCount(iamSub) - 1
	if duplicates < 0 {
		duplicates = 0
	}
	mock.mu.Lock()
	rolePuts, fnWrites, failures := mock.rolePuts, mock.fnWrites, mock.failures
	mock.mu.Unlock()

	mismatch := 0
	if puts != 2 {
		mismatch++
		t.Errorf("idempotent puts = %d, want 2 (w1=%d w2=%d)", puts, w1.Code, w2.Code)
	}
	if finalRole != "STAFF" {
		mismatch++
		t.Errorf("final relation role = %q, want STAFF", finalRole)
	}
	if duplicates != 0 {
		mismatch++
		t.Errorf("duplicate relations = %d, want 0", duplicates)
	}
	if failures != 0 {
		mismatch++
		t.Errorf("iam failures = %d, want 0", failures)
	}
	if rolePuts != 2 {
		mismatch++
		t.Errorf("role puts = %d, want 2", rolePuts)
	}
	if fnWrites != 0 {
		mismatch++
		t.Errorf("functional role writes = %d, want 0 (迁移只改关系角色)", fnWrites)
	}

	fmt.Printf("MIGRATION_IDEMPOTENT_PUTS=%d\n", puts)
	fmt.Printf("MIGRATION_FINAL_RELATION_ROLE_IS_STAFF=%d\n", boolToken3257(finalRole == "STAFF"))
	fmt.Printf("MIGRATION_DUPLICATE_RELATIONS=%d\n", duplicates)
	fmt.Printf("MIGRATION_FAILED_CALLS=%d\n", failures)
	fmt.Printf("MIGRATION_FN_WRITES=%d\n", fnWrites)
	fmt.Printf("MIGRATION_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("migration idempotency mismatch=%d", mismatch)
	}
}

func boolToken3257(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
