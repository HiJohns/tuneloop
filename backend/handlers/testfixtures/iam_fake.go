package testfixtures

// #3356：handlers 用例的**进程内 hermetic IAM stub**（唯一实现点）。
//
// 背景：`backend/services/iam.go` 在**包初始化**时读取 `BEACONIAM_INTERNAL_URL`
// （`iamInternalURL = os.Getenv(...)`），`GetIAMInternalURL()` 再回落
// `BEACONIAM_EXTERNAL_URL` / `IAM_URL`。因此 `t.Setenv` 与 `TestMain` 里的
// `os.Setenv` 都改不到该变量，只有 `services.SetIAMInternalURLForTesting` 有效。
// 没有 ambient IAM 的节点上，任何走 IAM 的 handler 都会得到
// `unsupported protocol scheme ""` → 500，用例恒红（#3340 验收时登记的缺口）。
//
// 本夹具的契约（plan D1/D2/D10）：
//   - **进程内** `httptest.Server`，零外部网络、零 provisioning；
//   - 结束时**恢复上一个基址**（不是清空），避免覆盖同一进程内后置用例自己的 stub；
//   - 未覆盖的 `METHOD path` 一律 **404** 并记入 `Unhandled()`，`AssertNoUnhandled`
//     在 cleanup 时判红 —— 上游调用漂移必须显形，禁止用「静默 200」把它藏起来。
//
// 边界：只验证客户端调用形状（路径/方法/请求体/顺序），**不**证明真实 beaconiam
// 的权限语义；真实 IAM 互操作仍由 `iam_integration_test.go`（`skipIfNoIAM`）承担。
//
// 并发：`backend/handlers` 内没有 `t.Parallel()`，基址是包级变量，禁止并行使用。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/services"
)

// FakeIAMToken 是 stub 从 `/api/v1/auth/token` 下发的固定访问令牌。
const FakeIAMToken = "fake-iam-token"

// fakeIAMRoute 是 stub 覆盖的六个 IAM 端点（plan §1.1 端点表的机器标签）。
const (
	fakeIAMRouteToken        = "POST /api/v1/auth/token"
	fakeIAMRouteUserGet      = "GET /api/v1/users/{id}"
	fakeIAMRouteRolesAssign  = "POST /api/v1/users/{id}/roles"
	fakeIAMRouteRoleRemove   = "DELETE /api/v1/users/{id}/roles/{code}"
	fakeIAMRouteBind         = "PUT /api/v1/organizations/{id}/users/{uid}/bind"
	fakeIAMRouteTransfer     = "POST /api/v1/organizations/{id}/transfer-ownership"
	fakeIAMUnhandledErrorKey = "fake IAM: unhandled METHOD path"
)

// FakeRelation 是一条用户-组织关系（`WithRelations` 的输入）。
//
// OrgID 必填（空值会让 `GetUserRelations` 跳过该行，属于夹具错误）；Role 是
// IAM 关系角色（OWNER / ADMIN / STAFF / WORKER / member）；FunctionalRoles 是
// 能力码（repair_technician / merchant_staff / …）。
type FakeRelation struct {
	OrgID           string
	Role            string
	FunctionalRoles []string
}

// FakeIAM 是一个运行中的 stub 实例。
type FakeIAM struct {
	Server *httptest.Server

	mu        sync.Mutex
	relations map[string]map[string]*FakeRelation // userID -> orgID -> relation
	unhandled []string
	hits      map[string]int
}

// FakeIAMOption 是 StartFakeIAM 的可选项。
type FakeIAMOption func(*FakeIAM)

// WithSeedRelations 在启动时预置关系（等价于启动后逐个调用 WithRelations）。
func WithSeedRelations(seed map[string][]FakeRelation) FakeIAMOption {
	return func(f *FakeIAM) {
		for userID, rels := range seed {
			f.WithRelations(userID, rels...)
		}
	}
}

// StartFakeIAM 启动进程内 IAM stub，并把 services 的 IAM 基址指向它。
//
// 清理顺序（t.Cleanup，LIFO）：先关服务，再恢复上一个基址 —— 恢复的是
// `services.GetIAMInternalURL()` 的**当前值**而不是硬编码空串，这样同一进程内
// 后置用例（自带 `httptest` 的 2546/2729 等）不会被前一个夹具清空。
func StartFakeIAM(t *testing.T, opts ...FakeIAMOption) *FakeIAM {
	t.Helper()

	f := &FakeIAM{
		relations: make(map[string]map[string]*FakeRelation),
		hits:      make(map[string]int),
	}
	for _, opt := range opts {
		opt(f)
	}

	f.Server = httptest.NewServer(http.HandlerFunc(f.handle))
	previous := services.GetIAMInternalURL()
	services.SetIAMInternalURLForTesting(f.Server.URL)

	t.Cleanup(func() {
		f.Server.Close()
		services.SetIAMInternalURLForTesting(previous)
		// D10：未覆盖端点必须显形。自测用例可以用 ResetUnhandled 先自行核对。
		f.AssertNoUnhandled(t)
	})
	return f
}

// WithRelations 预置 userID 在若干组织上的关系（重复 OrgID 覆盖旧值）。
//
// 空 userID / 空 OrgID 直接判红：`GetUserRelations` 会静默跳过空 ID，夹具写错时
// 用例只会看到一个「没有关系」的用户，很难定位。
func (f *FakeIAM) WithRelations(userID string, rels ...FakeRelation) *FakeIAM {
	f.mu.Lock()
	defer f.mu.Unlock()
	if strings.TrimSpace(userID) == "" {
		panic("fake IAM: WithRelations requires a non-empty user id")
	}
	if f.relations[userID] == nil {
		f.relations[userID] = make(map[string]*FakeRelation)
	}
	for _, rel := range rels {
		if strings.TrimSpace(rel.OrgID) == "" {
			panic("fake IAM: WithRelations requires a non-empty org id")
		}
		roles := make([]string, len(rel.FunctionalRoles))
		copy(roles, rel.FunctionalRoles)
		f.relations[userID][rel.OrgID] = &FakeRelation{
			OrgID:           rel.OrgID,
			Role:            rel.Role,
			FunctionalRoles: roles,
		}
	}
	return f
}

// Unhandled 返回 stub 收到但未覆盖的 `METHOD path`（按到达顺序）。
func (f *FakeIAM) Unhandled() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]string, len(f.unhandled))
	copy(out, f.unhandled)
	return out
}

// ResetUnhandled 清空未覆盖记录（只给自测用例使用：它故意探测未知路径）。
func (f *FakeIAM) ResetUnhandled() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.unhandled = nil
}

// AssertNoUnhandled 断言没有未覆盖的 IAM 调用（cleanup 时自动执行）。
func (f *FakeIAM) AssertNoUnhandled(t *testing.T) {
	t.Helper()
	if got := f.Unhandled(); len(got) > 0 {
		t.Errorf("fake IAM: unhandled upstream calls (覆盖漂移，请扩展端点表): %v", got)
	}
}

// Hits 返回已命中的端点标签 → 次数（只用于自测/证据）。
func (f *FakeIAM) Hits() map[string]int {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make(map[string]int, len(f.hits))
	for k, v := range f.hits {
		out[k] = v
	}
	return out
}

// EndpointTable 返回 stub 承诺覆盖的端点标签（顺序固定，便于证据比对）。
func (f *FakeIAM) EndpointTable() []string {
	return []string{
		fakeIAMRouteToken,
		fakeIAMRouteUserGet,
		fakeIAMRouteRolesAssign,
		fakeIAMRouteRoleRemove,
		fakeIAMRouteBind,
		fakeIAMRouteTransfer,
	}
}

func (f *FakeIAM) recordHit(route string) {
	f.mu.Lock()
	f.hits[route]++
	f.mu.Unlock()
}

func (f *FakeIAM) recordUnhandled(method, path string) {
	f.mu.Lock()
	f.unhandled = append(f.unhandled, method+" "+path)
	f.mu.Unlock()
}

func (f *FakeIAM) writeJSON(w http.ResponseWriter, status int, payload interface{}) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func (f *FakeIAM) handle(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Path
	parts := splitPath(path)

	switch {
	case r.Method == http.MethodPost && path == "/api/v1/auth/token":
		f.recordHit(fakeIAMRouteToken)
		f.writeJSON(w, http.StatusOK, map[string]interface{}{
			"access_token": FakeIAMToken,
			"expires_in":   3600,
			"token_type":   "Bearer",
		})

	case r.Method == http.MethodGet && len(parts) == 4 && parts[0] == "api" && parts[1] == "v1" && parts[2] == "users":
		f.recordHit(fakeIAMRouteUserGet)
		f.writeJSON(w, http.StatusOK, f.userRelationsPayload(parts[3]))

	case r.Method == http.MethodPost && len(parts) == 5 && parts[0] == "api" && parts[1] == "v1" && parts[2] == "users" && parts[4] == "roles":
		f.recordHit(fakeIAMRouteRolesAssign)
		f.assignRoles(w, r, parts[3])

	case r.Method == http.MethodDelete && len(parts) == 6 && parts[0] == "api" && parts[1] == "v1" && parts[2] == "users" && parts[4] == "roles":
		f.recordHit(fakeIAMRouteRoleRemove)
		f.removeRole(w, parts[3], parts[5], r.URL.Query().Get("org_id"))

	case r.Method == http.MethodPut && len(parts) == 7 && parts[0] == "api" && parts[1] == "v1" && parts[2] == "organizations" && parts[4] == "users" && parts[6] == "bind":
		f.recordHit(fakeIAMRouteBind)
		f.writeJSON(w, http.StatusOK, map[string]interface{}{"code": 20000})

	case r.Method == http.MethodPost && len(parts) == 5 && parts[0] == "api" && parts[1] == "v1" && parts[2] == "organizations" && parts[4] == "transfer-ownership":
		f.recordHit(fakeIAMRouteTransfer)
		f.writeJSON(w, http.StatusOK, map[string]interface{}{
			"org_id":            parts[3],
			"previous_owner_id": "",
			"new_owner_id":      "",
		})

	default:
		f.recordUnhandled(r.Method, path)
		f.writeJSON(w, http.StatusNotFound, map[string]string{
			"error": fakeIAMUnhandledErrorKey,
		})
	}
}

// userRelationsPayload 按 beaconiam 的形状回吐关系：`functional_roles` 是 JSON
// **文本**（`COALESCE(functional_roles::text,'')`），客户端两种形状都接受。
func (f *FakeIAM) userRelationsPayload(userID string) map[string]interface{} {
	f.mu.Lock()
	defer f.mu.Unlock()

	orgs := make([]map[string]interface{}, 0, len(f.relations[userID]))
	for _, rel := range f.relations[userID] {
		rolesJSON, _ := json.Marshal(rel.FunctionalRoles)
		orgs = append(orgs, map[string]interface{}{
			"id":               rel.OrgID,
			"role":             rel.Role,
			"functional_roles": string(rolesJSON),
			"is_active":        true,
		})
	}
	return map[string]interface{}{"organizations": orgs}
}

func (f *FakeIAM) assignRoles(w http.ResponseWriter, r *http.Request, userID string) {
	var body struct {
		RoleIDs []string `json:"role_ids"`
		OrgID   string   `json:"org_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		f.writeJSON(w, http.StatusBadRequest, map[string]string{"error": "fake IAM: invalid roles payload"})
		return
	}
	if strings.TrimSpace(body.OrgID) == "" {
		f.writeJSON(w, http.StatusBadRequest, map[string]string{"error": "fake IAM: org_id is required"})
		return
	}

	f.mu.Lock()
	if f.relations[userID] == nil {
		f.relations[userID] = make(map[string]*FakeRelation)
	}
	rel := f.relations[userID][body.OrgID]
	if rel == nil {
		rel = &FakeRelation{OrgID: body.OrgID}
		f.relations[userID][body.OrgID] = rel
	}
	for _, code := range body.RoleIDs {
		code = strings.TrimSpace(code)
		if code == "" {
			continue
		}
		exists := false
		for _, have := range rel.FunctionalRoles {
			if strings.EqualFold(have, code) {
				exists = true
				break
			}
		}
		if !exists {
			rel.FunctionalRoles = append(rel.FunctionalRoles, code)
		}
	}
	f.mu.Unlock()

	f.writeJSON(w, http.StatusCreated, map[string]interface{}{"ok": true})
}

func (f *FakeIAM) removeRole(w http.ResponseWriter, userID, code, orgID string) {
	f.mu.Lock()
	defer f.mu.Unlock()

	rel := f.relations[userID][orgID]
	if rel != nil {
		kept := make([]string, 0, len(rel.FunctionalRoles))
		for _, have := range rel.FunctionalRoles {
			if !strings.EqualFold(strings.TrimSpace(have), strings.TrimSpace(code)) {
				kept = append(kept, have)
			}
		}
		rel.FunctionalRoles = kept
	}
	f.writeJSON(w, http.StatusOK, map[string]interface{}{"ok": true})
}

func splitPath(path string) []string {
	trimmed := strings.Trim(path, "/")
	if trimmed == "" {
		return nil
	}
	return strings.Split(trimmed, "/")
}

// FakeIAMEndpointTable 返回 stub 覆盖的端点标签（未启动实例时也可用）。
func FakeIAMEndpointTable() []string {
	return []string{
		fakeIAMRouteToken,
		fakeIAMRouteUserGet,
		fakeIAMRouteRolesAssign,
		fakeIAMRouteRoleRemove,
		fakeIAMRouteBind,
		fakeIAMRouteTransfer,
	}
}
