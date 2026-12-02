package services

// #2794 R1: IAMClient.GetUserRelations is the single authority input for the
// account-merge mirror. The fake IAM covers the three `functional_roles` wire
// shapes (JSON text / native array / empty string), the tolerated nesting
// (`user.organizations`), and the two failure modes (404 / 500).
//
// Failure must stay an error: an empty relation list means "IAM grants nothing",
// so degrading a 5xx to [] would silently turn an authorized merge into a
// no-grant merge (token REL_EMPTY_ON_ERROR=0).
//
// Machine-readable tokens are logged via t.Logf and collected by
// scripts/verify-2794.sh r1.

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// iamRelationsFake2794 starts a fake IAM serving one user-detail response.
func iamRelationsFake2794(t *testing.T, status int, body interface{}) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "mock-token", "expires_in": 3600, "token_type": "Bearer",
		})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if status != http.StatusOK {
			w.WriteHeader(status)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": "upstream failure"})
			return
		}
		_ = json.NewEncoder(w).Encode(body)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv
}

func TestGetUserRelationsParse2794(t *testing.T) {
	const orgID = "org-2794"
	userBody := func(orgs interface{}) map[string]interface{} {
		return map[string]interface{}{"organizations": orgs}
	}

	t.Run("functional_roles_json_text", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusOK, userBody([]map[string]interface{}{
			{"id": orgID, "role": "STAFF", "functional_roles": `["merchant_staff"]`, "is_active": true},
		}))
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.NoError(t, err)
		require.Len(t, rels, 1)
		assert.Equal(t, orgID, rels[0].OrgID)
		assert.Equal(t, "STAFF", rels[0].Role)
		assert.Equal(t, []string{"merchant_staff"}, rels[0].FunctionalRoles)
		t.Logf("REL_PARSE_TEXT=1")
	})

	t.Run("functional_roles_native_array", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusOK, userBody([]map[string]interface{}{
			{"id": orgID, "role": "ADMIN", "functional_roles": []string{"site_admin", "repair_technician"}},
		}))
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.NoError(t, err)
		require.Len(t, rels, 1)
		assert.Equal(t, []string{"site_admin", "repair_technician"}, rels[0].FunctionalRoles)
		t.Logf("REL_PARSE_ARRAY=1")
	})

	t.Run("empty_functional_roles_is_ok", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusOK, userBody([]map[string]interface{}{
			{"id": orgID, "role": "member", "functional_roles": ""},
		}))
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.NoError(t, err)
		require.Len(t, rels, 1)
		assert.Empty(t, rels[0].FunctionalRoles)
		t.Logf("REL_PARSE_EMPTY_OK=1")
	})

	t.Run("nested_user_organizations", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusOK, map[string]interface{}{
			"user": map[string]interface{}{
				"id": "u-2794",
				"organizations": []map[string]interface{}{
					{"id": orgID, "role": "STAFF", "functional_roles": `["site_member"]`},
				},
			},
		})
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.NoError(t, err)
		require.Len(t, rels, 1)
		assert.Equal(t, orgID, rels[0].OrgID, "nested user.organizations must be tolerated")
		assert.Equal(t, []string{"site_member"}, rels[0].FunctionalRoles)
		t.Logf("REL_PARSE_NESTED=1")
	})

	t.Run("not_found_sentinel", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusNotFound, nil)
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.Error(t, err)
		require.ErrorIs(t, err, ErrUserNotFound)
		assert.Empty(t, rels)
		t.Logf("REL_404_IS_NOT_FOUND=1")
	})

	t.Run("server_error_is_error_not_empty_set", func(t *testing.T) {
		srv := iamRelationsFake2794(t, http.StatusInternalServerError, nil)
		SetIAMInternalURLForTesting(srv.URL)
		t.Cleanup(func() { SetIAMInternalURLForTesting("") })

		rels, err := NewIAMClientWithCredentials("test-ns", "test-secret").GetUserRelations("u-2794")
		require.Error(t, err, "a 5xx must surface as an error")

		// Negative: an error downgraded to an empty authority set would make the
		// merge treat an authorized account as "IAM grants nothing".
		degraded := 0
		if err == nil {
			degraded = 1
		}
		if len(rels) > 0 {
			degraded = 1
		}
		assert.Equal(t, 0, degraded, "REL_EMPTY_ON_ERROR: 5xx must never be reported as an empty relation set")
		t.Logf("REL_500_ERROR=1")
		t.Logf("REL_EMPTY_ON_ERROR=%d", degraded)
	})
}
