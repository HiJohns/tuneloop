package services

// #2733 R1（客户端）：孤儿端点被 /users/:id 抢占（上游 400 invalid user id）时，
// 必须与 404/405 同义归入「端点不支持」→ 走既有 scoped pending 回退并置
// Unsupported=true，不得把「旧 IAM 没有该端点」升级成 502。
//
// 负例：同样 400 但 error 不是该机器码（真业务错误）必须继续返回 error，
// 禁止「任何 4xx 都静默回退」（D3 fail-closed）。
//
// 复用 #2470 的 mock 基座（同包），只替换上游状态码与 body。

import (
	"bytes"
	"log"
	"net/http"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestListOrphanCandidatesShadowed_2733(t *testing.T) {
	var logBuf bytes.Buffer
	oldWriter := log.Writer()
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(oldWriter) })

	rec := &orphanClientRecorder2470{}
	newOrphanClientMock2470(t, rec, http.StatusBadRequest, `{"error":"invalid user id"}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.NoError(t, err, "400 抢占形态必须走回退，不得返回 error（否则 handler 必 502）")
	require.NotNil(t, result)

	paths, queries := rec.snapshot()
	require.Len(t, paths, 2, "400 invalid user id 后必须回退到旧 pending 列表")
	assert.Equal(t, "/api/v1/users/orphans", paths[0])
	assert.Equal(t, "/api/v1/users", paths[1])
	assert.Equal(t, "pending", queries[1].Get("status"))
	assert.True(t, result.Unsupported, "回退路径必须标记 Unsupported=true（面板据此提示能力缺失）")
	require.Len(t, result.Users, 1)
	assert.Equal(t, orphanClientUserID2470, result.Users[0].ID)
	assert.Contains(t, logBuf.String(), "unsupported", "回退必须日志可见（不静默）")
	assert.Contains(t, logBuf.String(), "status=400", "日志必须记录触发回退的上游状态")

	// 证据合同（R1）机器可判定键
	t.Logf("CLIENT_FALLBACK_UNSUPPORTED=1")
	t.Logf("CLIENT_FALLBACK_PATH_PENDING=1")
	t.Logf("CLIENT_NO_ERROR=1")
}

func TestListOrphanCandidatesShadowed_2733Business400(t *testing.T) {
	rec := &orphanClientRecorder2470{}
	newOrphanClientMock2470(t, rec, http.StatusBadRequest, `{"error":"invalid parameters"}`)

	client := NewIAMClient()
	result, err := client.ListOrphanCandidatesWithToken(orphanClientUserToken2470, 60)
	require.Error(t, err, "非机器码的 400 是真业务错误，必须继续报错")
	require.Nil(t, result)

	paths, _ := rec.snapshot()
	require.Len(t, paths, 1, "真业务错误不得回退（否则真故障被伪装成「IAM 版本旧」）")
	assert.Equal(t, "/api/v1/users/orphans", paths[0])

	t.Logf("CLIENT_OTHER_400_NO_FALLBACK=1")
}

func TestListOrphanCandidatesShadowed_2733EndpointPredicate(t *testing.T) {
	cases := []struct {
		name   string
		status int
		body   string
		want   bool
	}{
		{name: "404", status: http.StatusNotFound, body: `{"error":"not found"}`, want: true},
		{name: "405", status: http.StatusMethodNotAllowed, body: ``, want: true},
		{name: "shadowed_400", status: http.StatusBadRequest, body: `{"error":"invalid user id"}`, want: true},
		{name: "business_400", status: http.StatusBadRequest, body: `{"error":"invalid parameters"}`, want: false},
		{name: "500", status: http.StatusInternalServerError, body: `{"error":"invalid user id"}`, want: false},
	}

	fails := 0
	for _, tc := range cases {
		got := orphanEndpointUnsupported(tc.status, []byte(tc.body))
		gotFlag := 0
		if got {
			gotFlag = 1
		}
		t.Logf("UNSUPPORTED_%s=%d", tc.name, gotFlag)
		if got != tc.want {
			fails++
			t.Errorf("case %s: status=%d body=%q want=%v got=%v", tc.name, tc.status, tc.body, tc.want, got)
		}
	}
	if fails != 0 {
		t.Fatalf("UNSUPPORTED_FAIL=%d", fails)
	}
	t.Logf("UNSUPPORTED_CASES=%d", len(cases))
}
