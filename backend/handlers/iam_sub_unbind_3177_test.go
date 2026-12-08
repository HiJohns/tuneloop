package handlers

// #3177：中转网点移除成员时 unbind 的 IAM 主体必须是 users.iam_sub。
//
// 缺陷：RemoveTransitSiteMember 把**本地** site_members.user_id 当作 IAM 主体传给
// beaconiam 的 unbind，而本地 id ≠ iam_sub（自注册 / pending / 历史账号）时该请求
// 命中 /api/v1/organizations/{org}/users/{local_id}/bind → 404
// `user or organization not found`，被 best-effort 分支吞掉 → IAM 组织关系残留。
//
// R1：本地 id ≠ iam_sub → unbind 主体 = iam_sub，本地行删除，日志带双 id。
// R2：IAM 404 时仍 200/20000（best-effort 保持），本地行删除，失败日志带双 id。
//
// Token lines are printed with fmt.Printf so scripts/verify-3177.sh can grep them
// regardless of go test -v indentation.

import (
	"bytes"
	"fmt"
	"log"
	"net/http"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// logCapture 截获 handler 的 log 输出，用于断言「双 id 日志」。
type logCapture struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (l *logCapture) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.Write(p)
}

func (l *logCapture) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.String()
}

// captureLogs 在用例期间把标准 logger 重定向到内存缓冲（用例串行执行）。
func captureLogs(t *testing.T) *logCapture {
	t.Helper()
	cap := &logCapture{}
	prevOut := log.Writer()
	prevFlags := log.Flags()
	log.SetOutput(cap)
	log.SetFlags(0)
	t.Cleanup(func() {
		log.SetOutput(prevOut)
		log.SetFlags(prevFlags)
	})
	return cap
}

// seedTransitMember3177 建「本地 id ≠ iam_sub」的中转网点成员（#3177 形态）。
func seedTransitMember3177(t *testing.T, tenantID string, site models.Site) (localID, iamSub string) {
	t.Helper()
	db := database.GetDB()
	localID = uuid.New().String()
	iamSub = uuid.New().String()
	require.NotEqual(t, localID, iamSub, "夹具前提：本地 users.id 必须与 iam_sub 不同")
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: iamSub, TenantID: tenantID, OrgID: site.OrgID,
		Name: "自注册中转成员", Email: "iamsub3177@example.com", Role: "site_member", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: site.ID, UserID: localID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)
	return localID, iamSub
}

// countUnbindCalls 统计 IAM unbind 调用里 user 段等于指定 id 的次数。
func countUnbindCalls(calls []transitOrgCall, userID string) int {
	n := 0
	for _, call := range calls {
		if call.Kind == "bind" && call.Action == "unbind" && call.User == userID {
			n++
		}
	}
	return n
}

func countSiteMemberRows3177(t *testing.T, siteID, localID string) int64 {
	t.Helper()
	var cnt int64
	require.NoError(t, database.GetDB().Model(&models.SiteMember{}).
		Where("site_id = ? AND user_id = ?", siteID, localID).Count(&cnt).Error)
	return cnt
}

// R1：unbind 主体 = users.iam_sub（本地 id ≠ iam_sub）+ 本地行删除。
func TestRemoveTransitMemberUnbind3177UsesIAMSub(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("3177aa001100")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitIAMRecorder{primaryID: uuid.New().String(), createMode: "ok", primaries: 1}
	installTransitIAM(t, rec)

	site := seedTransitSite2552(t, tenantID)
	localID, iamSub := seedTransitMember3177(t, tenantID, site)

	logs := captureLogs(t)
	router := transitActorRouter2552()
	status, resp := doTransitJSON2552(t, router, http.MethodDelete,
		"/api/admin/transit-sites/"+site.ID+"/members/"+localID, tenantID, nil)

	require.Equal(t, http.StatusOK, status, "remove member: %v", resp)
	require.EqualValues(t, 20000, resp["code"], "remove member code: %v", resp)

	calls := rec.orgCallsSnapshot()
	subHits := countUnbindCalls(calls, iamSub)
	localHits := countUnbindCalls(calls, localID)
	rowsAfter := countSiteMemberRows3177(t, site.ID, localID)

	out := logs.String()
	logLocal, logIAM := 0, 0
	if bytes.Contains([]byte(out), []byte("local="+localID)) {
		logLocal = 1
	}
	if bytes.Contains([]byte(out), []byte("iam="+iamSub)) {
		logIAM = 1
	}

	fmt.Printf("#3177 REMOVE_STATUS=%d\n", status)
	fmt.Printf("#3177 REMOVE_CODE=%d\n", 20000)
	fmt.Printf("#3177 UNBIND_SUB_HITS=%d\n", subHits)
	fmt.Printf("#3177 UNBIND_LOCAL_HITS=%d\n", localHits)
	fmt.Printf("#3177 LOCAL_ROWS_AFTER=%d\n", rowsAfter)
	fmt.Printf("#3177 LOG_LOCAL=%d\n", logLocal)
	fmt.Printf("#3177 LOG_IAM=%d\n", logIAM)

	require.Equal(t, 1, subHits, "unbind 主体必须是 users.iam_sub（iam=%s）", iamSub)
	require.Equal(t, 0, localHits, "unbind 主体不得是本地 users.id（local=%s）", localID)
	require.EqualValues(t, 0, rowsAfter, "本地 site_members 行必须被删除")
	require.Equal(t, 1, logLocal, "unbind 日志必须带本地 id：%s", out)
	require.Equal(t, 1, logIAM, "unbind 日志必须带 iam_sub：%s", out)
}

// R2：IAM unbind 404 属 best-effort —— 仍 200/20000、本地行删除、失败日志带双 id。
func TestRemoveTransitMemberUnbind3177BestEffort(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("3177aa002200")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitIAMRecorder{
		primaryID: uuid.New().String(), createMode: "ok", primaries: 1,
		unbindStatus: http.StatusNotFound, // #3177：模拟 IAM `user or organization not found`
	}
	installTransitIAM(t, rec)

	site := seedTransitSite2552(t, tenantID)
	localID, iamSub := seedTransitMember3177(t, tenantID, site)

	logs := captureLogs(t)
	router := transitActorRouter2552()
	status, resp := doTransitJSON2552(t, router, http.MethodDelete,
		"/api/admin/transit-sites/"+site.ID+"/members/"+localID, tenantID, nil)

	require.Equal(t, http.StatusOK, status, "IAM 失败不得阻塞移除: %v", resp)
	require.EqualValues(t, 20000, resp["code"], "IAM 失败不得阻塞移除: %v", resp)

	calls := rec.orgCallsSnapshot()
	attempts := countUnbindCalls(calls, iamSub)
	rowsAfter := countSiteMemberRows3177(t, site.ID, localID)

	out := logs.String()
	failLogged := 0
	if bytes.Contains([]byte(out), []byte("UnbindUser failed")) &&
		bytes.Contains([]byte(out), []byte("local="+localID)) &&
		bytes.Contains([]byte(out), []byte("iam="+iamSub)) {
		failLogged = 1
	}

	fmt.Printf("#3177 BESTEFFORT_STATUS=%d\n", status)
	fmt.Printf("#3177 BESTEFFORT_CODE=%d\n", 20000)
	fmt.Printf("#3177 BESTEFFORT_UNBIND_ATTEMPTS=%d\n", attempts)
	fmt.Printf("#3177 BESTEFFORT_ROWS_AFTER=%d\n", rowsAfter)
	fmt.Printf("#3177 BESTEFFORT_FAIL_LOGGED=%d\n", failLogged)

	require.Equal(t, 1, attempts, "unbind 必须恰好尝试 1 次（不重试）")
	require.EqualValues(t, 0, rowsAfter, "best-effort：本地行仍必须删除")
	require.Equal(t, 1, failLogged, "失败日志必须带 UnbindUser failed + 双 id：%s", out)
}
