package services

// #2690 R2：`IAMClient` 的 4 个「调用方给角色」写入口必须统一归一后才下发。
//
// 为什么在 services 层断言 payload：调用方（handlers）传什么码不可控（#2690 列出 N1–N7），
// 唯一可靠的位置是写入口本身。fake IAM 捕获 `PUT …/bind` 与 `PUT …/role` 的请求体，
// 逐一断言 `payload.role ∈ IAMRelationRoles`；负例：任一 payload 出现 `member`/`user`/
// `merchant_admin` 原样下发 → FAIL。
//
// 注：`CheckMembership` / `BindUserToOrg` 用字面量 `OWNER`（本就是规范码），
// `UnbindUserFromOrganization*` 不带 role，因此「调用方给角色」的入口恰为 4 个。

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"
)

type rolePayloadCall2690 struct {
	Method string
	Path   string
	Role   string
}

type roleFakeIAM2690 struct {
	mu    sync.Mutex
	calls []rolePayloadCall2690
}

func (f *roleFakeIAM2690) record(method, path, role string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, rolePayloadCall2690{Method: method, Path: path, Role: role})
}

func (f *roleFakeIAM2690) snapshot() []rolePayloadCall2690 {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]rolePayloadCall2690, len(f.calls))
	copy(out, f.calls)
	return out
}

func installRoleFakeIAM2690(t *testing.T) *roleFakeIAM2690 {
	t.Helper()
	t.Setenv("IAM_NAMESPACE", "test-ns-2690")
	t.Setenv("IAM_SECRET", "test-secret-2690")

	f := &roleFakeIAM2690{}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "tok-2690",
			"expires_in":   3600,
			"token_type":   "Bearer",
		})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body struct {
			Role string `json:"role"`
		}
		_ = json.Unmarshal(raw, &body)
		if strings.HasSuffix(r.URL.Path, "/bind") || strings.HasSuffix(r.URL.Path, "/role") {
			f.record(r.Method, r.URL.Path, body.Role)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"code":20000}`)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
	return f
}

func TestIAMRoleWriteEntrypoints_2690(t *testing.T) {
	fake := installRoleFakeIAM2690(t)
	client := NewIAMClient()

	const (
		orgID2690 = "org-2690"
		user2690  = "user-2690"
	)
	entrypoints := []struct {
		name string
		call func(role string) error
	}{
		{"BindUserToOrganization", func(role string) error {
			return client.BindUserToOrganization(user2690, orgID2690, role, "op-2690")
		}},
		{"BindUserToOrganizationWithToken", func(role string) error {
			return client.BindUserToOrganizationWithToken("user-token-2690", user2690, orgID2690, role, "op-2690")
		}},
		{"UpdateUserRoleInOrg", func(role string) error {
			return client.UpdateUserRoleInOrg(orgID2690, user2690, role)
		}},
		{"UpdateUserRoleInOrgWithToken", func(role string) error {
			return client.UpdateUserRoleInOrgWithToken("user-token-2690", orgID2690, user2690, role)
		}},
	}

	inputs := []string{"member", "user", "site_member", "merchant_admin", "owner", "ADMIN", "repair_technician", ""}

	rows, nonWhitelist, rawUnknown := 0, 0, 0
	for _, ep := range entrypoints {
		for _, in := range inputs {
			require.NoErrorf(t, ep.call(in), "%s 调用失败（input=%q）", ep.name, in)
			calls := fake.snapshot()
			require.NotEmptyf(t, calls, "%s 未下发 role 请求（input=%q）", ep.name, in)
			payload := calls[len(calls)-1].Role

			_, inWhitelist := IAMRelationRoles[payload]
			if !inWhitelist {
				nonWhitelist++
			}
			_, inputWhitelist := IAMRelationRoles[in]
			if in != "" && !inputWhitelist && payload == in {
				rawUnknown++
			}
			rows++
			fmt.Printf("ENTRYPOINT_CASE=%s input=%q payload=%s in_whitelist=%d\n",
				ep.name, in, payload, intToken2690(inWhitelist))
		}
	}

	fmt.Printf("ENTRYPOINTS=%d\n", len(entrypoints))
	fmt.Printf("PAYLOAD_ROWS=%d\n", rows)
	fmt.Printf("BIND_NON_WHITELIST=%d\n", nonWhitelist)
	fmt.Printf("RAW_UNKNOWN_PAYLOAD=%d\n", rawUnknown)

	require.Equal(t, 4, len(entrypoints), "ENTRYPOINTS=4")
	require.Equal(t, 32, rows, "PAYLOAD_ROWS=32")
	require.Zero(t, nonWhitelist, "BIND_NON_WHITELIST=0（任一 payload 不在白名单即失败）")
	require.Zero(t, rawUnknown, "RAW_UNKNOWN_PAYLOAD=0（未知码不得原样下发）")
}
