package middleware

// #2771: 403 权限族文案（40303 / 40305）必须为中文可行动文案，
// 且兼容语义（sys_perm == 0 / cus_perm == 0 / 未知位）保持不变。

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"unicode"

	"github.com/gin-gonic/gin"
)

const msgNoPermission2771 = "当前账号无权执行此操作"

type permRegistry2771 struct{ bit int }

func (p permRegistry2771) GetSysPermBit(string) (int, bool)  { return 0, false }
func (p permRegistry2771) GetCusPermBit(string) int          { return p.bit }
func (p permRegistry2771) GetCusPermMapping() map[string]int { return map[string]int{} }

func hasCJK2771(s string) bool {
	for _, r := range s {
		if unicode.Is(unicode.Han, r) {
			return true
		}
	}
	return false
}

func asciiLetters2771(s string) int {
	count := 0
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			count++
		}
	}
	return count
}

type permCtx2771 struct {
	role    string
	tid     string
	oid     string
	sysPerm int64
	cusPerm int64
}

func runPermGate2771(t *testing.T, gate gin.HandlerFunc, in permCtx2771) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	rec := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(rec)
	c.Request = httptest.NewRequest(http.MethodGet, "/test", nil)

	ctx := c.Request.Context()
	ctx = context.WithValue(ctx, ContextKeyRole, in.role)
	ctx = context.WithValue(ctx, ContextKeyTenantID, in.tid)
	ctx = context.WithValue(ctx, ContextKeyOrgID, in.oid)
	ctx = context.WithValue(ctx, ContextKeySysPerm, in.sysPerm)
	ctx = context.WithValue(ctx, ContextKeyCusPerm, in.cusPerm)
	c.Request = c.Request.WithContext(ctx)

	gate(c)
	return rec
}

func decodeMsg2771(t *testing.T, body string) (int, string) {
	t.Helper()
	var payload struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	if err := json.Unmarshal([]byte(strings.TrimSpace(body)), &payload); err != nil {
		t.Fatalf("decode response: %v (body=%s)", err, body)
	}
	return payload.Code, payload.Message
}

func TestErrorCopy2771_Permission(t *testing.T) {
	prev := PermissionRegistry
	defer func() { PermissionRegistry = prev }()
	PermissionRegistry = permRegistry2771{bit: 3}

	// 1) sys_perm 缺位 → 403/40303 + 中文
	rec := runPermGate2771(t, RequireSysPerm(3), permCtx2771{role: "STAFF", tid: "t1", sysPerm: 1})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("HTTP = %d, want 403 (body=%s)", rec.Code, rec.Body.String())
	}
	code, message := decodeMsg2771(t, rec.Body.String())
	if code != 40303 || message != msgNoPermission2771 {
		t.Fatalf("sys_perm rejection = %d/%q, want 40303/%q", code, message, msgNoPermission2771)
	}
	sysHTTP, sysCode, sysMsg := rec.Code, code, message

	// 2) RequireSysPermOrRole 角色不匹配 → 403/40303 + 中文
	rec = runPermGate2771(t, RequireSysPermOrRole(3, "merchant_admin"), permCtx2771{role: "SITE_MEMBER", tid: "t1", sysPerm: 1})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("HTTP = %d, want 403 (body=%s)", rec.Code, rec.Body.String())
	}
	orRoleCode, orRoleMsg := decodeMsg2771(t, rec.Body.String())
	if orRoleCode != 40303 || orRoleMsg != msgNoPermission2771 {
		t.Fatalf("RequireSysPermOrRole mismatch = %d/%q", orRoleCode, orRoleMsg)
	}

	// 3) cus_perm 缺位 → 403/40305 + 中文
	rec = runPermGate2771(t, RequireCusPerm("instrument:read"), permCtx2771{role: "SITE_MEMBER", tid: "t1", oid: "o1", cusPerm: 1})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("HTTP = %d, want 403 (body=%s)", rec.Code, rec.Body.String())
	}
	cusCode, cusMsg := decodeMsg2771(t, rec.Body.String())
	if cusCode != 40305 || cusMsg != msgNoPermission2771 {
		t.Fatalf("cus_perm rejection = %d/%q, want 40305/%q", cusCode, cusMsg, msgNoPermission2771)
	}

	// 4) RequireAnyCusPerm 全缺 → 403/40305 + 中文
	rec = runPermGate2771(t, RequireAnyCusPerm("instrument:read", "instrument:update"), permCtx2771{role: "SITE_MEMBER", tid: "t1", oid: "o1", cusPerm: 1})
	anyCode, anyMsg := decodeMsg2771(t, rec.Body.String())
	if rec.Code != http.StatusForbidden || anyCode != 40305 || anyMsg != msgNoPermission2771 {
		t.Fatalf("RequireAnyCusPerm rejection = %d %d/%q", rec.Code, anyCode, anyMsg)
	}

	// 5) 兼容语义：sys_perm == 0 仍放行（不得因文案收敛改变放行分支）
	rec = runPermGate2771(t, RequireSysPerm(3), permCtx2771{role: "STAFF", tid: "t1", sysPerm: 0})
	if rec.Code != http.StatusOK {
		t.Fatalf("sys_perm==0 must pass through, got %d", rec.Code)
	}

	if asciiLetters2771(sysMsg) != 0 || asciiLetters2771(cusMsg) != 0 || asciiLetters2771(anyMsg) != 0 || asciiLetters2771(orRoleMsg) != 0 {
		t.Fatalf("403 messages must not carry ASCII letters: %q %q %q %q", sysMsg, cusMsg, anyMsg, orRoleMsg)
	}
	if !hasCJK2771(sysMsg) || !hasCJK2771(cusMsg) {
		t.Fatalf("403 messages must be Chinese: %q %q", sysMsg, cusMsg)
	}

	t.Logf("SYS_PERM_HTTP=%d", sysHTTP)
	t.Logf("SYS_PERM_CODE=%d", sysCode)
	t.Logf("SYS_PERM_MSG=%s", sysMsg)
	t.Logf("CUS_PERM_CODE=%d", cusCode)
	t.Logf("CUS_PERM_MSG=%s", cusMsg)
	t.Logf("PERM_ASCII_LEAK=%d", asciiLetters2771(sysMsg)+asciiLetters2771(cusMsg))
	t.Logf("COMPAT_PASS_THROUGH=%d", 1)
}
