package services

// #3257 R2：`IAMClient` 的 4 个「调用方给角色」写入口必须 **fail-closed**。
//
// 缺陷形态：旧实现先 `NormalizeIAMRelationRole(role)` 再下发——白名单外的码被**静默
// 降级成 STAFF**，于是 `repair_technician` / `site_member` / `staff` 这类客户角色要么被
// 当作关系角色写进 `user_org_relations.role`（#3054 存量 5 行），要么被悄悄改写成语义
// 不同的值（调用方无法感知）。
//
// 本文件断言两件事：
//  1. 合法 4 值（OWNER / ADMIN / STAFF / member）→ NoError，payload 与输入逐字一致；
//  2. 非法 9 类输入 → 返回错误，且 fake IAM **零新增调用**（拒绝必须发生在 doRequest 之前）。
//
// 注：`CheckMembership` 用字面量 `OWNER`（本就是规范码），`UnbindUserFromOrganization*`
// 不带 role，因此「调用方给角色」的入口恰为 4 个。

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

type rolePayloadCall3257 struct {
	Method string
	Path   string
	Role   string
}

type roleFakeIAM3257 struct {
	mu    sync.Mutex
	calls []rolePayloadCall3257
}

func (f *roleFakeIAM3257) record(method, path, role string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, rolePayloadCall3257{Method: method, Path: path, Role: role})
}

func (f *roleFakeIAM3257) snapshot() []rolePayloadCall3257 {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]rolePayloadCall3257, len(f.calls))
	copy(out, f.calls)
	return out
}

func installRoleFakeIAM3257(t *testing.T) *roleFakeIAM3257 {
	t.Helper()
	t.Setenv("IAM_NAMESPACE", "test-ns-3257")
	t.Setenv("IAM_SECRET", "test-secret-3257")

	f := &roleFakeIAM3257{}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "tok-3257",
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

// roleWriteEntrypoints3257 是 4 个「调用方给角色」的写入口（唯一清单）。
func roleWriteEntrypoints3257(client *IAMClient) []struct {
	name string
	call func(role string) error
} {
	const (
		orgID  = "org-3257"
		userID = "user-3257"
	)
	return []struct {
		name string
		call func(role string) error
	}{
		{"BindUserToOrganization", func(role string) error {
			return client.BindUserToOrganization(userID, orgID, role, "op-3257")
		}},
		{"BindUserToOrganizationWithToken", func(role string) error {
			return client.BindUserToOrganizationWithToken("user-token-3257", userID, orgID, role, "op-3257")
		}},
		{"UpdateUserRoleInOrg", func(role string) error {
			return client.UpdateUserRoleInOrg(orgID, userID, role)
		}},
		{"UpdateUserRoleInOrgWithToken", func(role string) error {
			return client.UpdateUserRoleInOrgWithToken("user-token-3257", orgID, userID, role)
		}},
	}
}

func TestIAMRoleWriteEntrypoints_3257(t *testing.T) {
	fake := installRoleFakeIAM3257(t)
	client := NewIAMClient()
	entrypoints := roleWriteEntrypoints3257(client)

	legalInputs := []string{IAMRoleOwner, IAMRoleAdmin, IAMRoleStaff, IAMRoleMember}
	illegalInputs := []string{"staff", "Staff", "owner", "repair_technician", "merchant_admin", "site_member", "user", "", "WORKER"}

	accepted, canonical, rejected, httpLeaks := 0, 0, 0, 0
	for _, ep := range entrypoints {
		for _, in := range legalInputs {
			before := len(fake.snapshot())
			err := ep.call(in)
			calls := fake.snapshot()
			if err != nil {
				t.Errorf("%s(%q) 必须成功：%v", ep.name, in, err)
			} else {
				accepted++
			}
			if len(calls) != before+1 {
				t.Errorf("%s(%q) 必须下发一次请求（before=%d after=%d）", ep.name, in, before, len(calls))
				continue
			}
			payload := calls[len(calls)-1].Role
			if payload == in {
				canonical++
			} else {
				t.Errorf("%s(%q) payload=%q，必须逐字保留规范值", ep.name, in, payload)
			}
			if _, ok := IAMRelationRoles[payload]; !ok {
				t.Errorf("%s(%q) payload=%q 不在写侧白名单内", ep.name, in, payload)
			}
			fmt.Printf("ENTRYPOINT_LEGAL=%s input=%q payload=%s\n", ep.name, in, payload)
		}
		for _, in := range illegalInputs {
			before := len(fake.snapshot())
			err := ep.call(in)
			if err == nil {
				t.Errorf("%s(%q) 必须返回错误（fail-closed）", ep.name, in)
			} else {
				rejected++
			}
			if len(fake.snapshot()) != before {
				httpLeaks++
				t.Errorf("%s(%q) 非法输入不得下发 IAM 请求", ep.name, in)
			}
			fmt.Printf("ENTRYPOINT_ILLEGAL=%s input=%q rejected=%d\n", ep.name, in, intToken3257(err != nil))
		}
	}

	fmt.Printf("ENTRYPOINTS=%d\n", len(entrypoints))
	fmt.Printf("LEGAL_ACCEPTED=%d\n", accepted)
	fmt.Printf("LEGAL_PAYLOAD_CANONICAL=%d\n", canonical)
	fmt.Printf("ILLEGAL_REJECTED=%d\n", rejected)
	fmt.Printf("ILLEGAL_HTTP_CALLS=%d\n", httpLeaks)

	require.Equal(t, 4, len(entrypoints), "ENTRYPOINTS=4")
	require.Equal(t, 16, accepted, "LEGAL_ACCEPTED=16")
	require.Equal(t, 16, canonical, "LEGAL_PAYLOAD_CANONICAL=16")
	require.Equal(t, 36, rejected, "ILLEGAL_REJECTED=36")
	require.Zero(t, httpLeaks, "ILLEGAL_HTTP_CALLS=0（拒绝必须发生在 doRequest 之前）")
}
