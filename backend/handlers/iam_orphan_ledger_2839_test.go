package handlers

// #2839 R2/R3：IAM 孤儿台账 purge 对「业务 404」收敛为 resolved，
// 403 / 5xx / transport 404 保持 open（#2773 D5 的显式修订，D2 判据唯一）。
//
// 机器可判定 token（scripts/verify-2839.sh r2/r3）：
//
//	R2: PURGED=0 RESOLVED_IAM_NOT_FOUND=1 LEDGER_STATUS_RESOLVED=1
//	    RESOLVED_BY_PREFIX=1 FAILED_RESOLVED_FLAG=1 NOTES_HAS_ID=1 SECOND_LIST_ABSENT=1
//	R3: FORBIDDEN_OPEN=1 SERVER_ERROR_OPEN=1 TRANSPORT_404_OPEN=1
//	    R3_RESOLVED_COUNT=0 R3_MISMATCH=0

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// startOrphanPurgeMock2839：/users/orphans 返回空列表（台账行本身是 purge 候选），
// purge DELETE 端点按 userID 返回业务 404 / 403 / 500 / transport 404。
func startOrphanPurgeMock2839(t *testing.T) {
	t.Helper()
	startIAMMock2364(t, func(mux *http.ServeMux) {
		mux.HandleFunc("/api/v1/users/orphans", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{
				"users": []interface{}{}, "total": 0, "scanned_pending": 0, "page_size": 100,
			})
		})
		mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{"users": []interface{}{}, "page_size": 100})
		})
		mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
			if r.Method != http.MethodDelete {
				w.WriteHeader(http.StatusNotFound)
				writeJSON2364(w, map[string]string{"error": "not found"})
				return
			}
			id := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/api/v1/users/"), "/purge")
			switch {
			case strings.Contains(id, "notfound"):
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusNotFound)
				_ = json.NewEncoder(w).Encode(map[string]string{"error": "user not found"})
			case strings.Contains(id, "forbidden"):
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusForbidden)
				_ = json.NewEncoder(w).Encode(map[string]string{"error": "only namespace admin can purge users"})
			case strings.Contains(id, "boom"):
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusInternalServerError)
				_ = json.NewEncoder(w).Encode(map[string]string{"error": "boom"})
			case strings.Contains(id, "transport"):
				// transport 404：空体/纯文本（路由缺失），不是业务错误体。
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte("404 page not found"))
			default:
				writeJSON2364(w, map[string]string{"status": "purged"})
			}
		})
	})
}

func TestIAMOrphanPurgeLedgerNotFound2839(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)
	startOrphanPurgeMock2839(t)

	id := "iam-ledger-2839-notfound"
	seedLedger2773(t, db, id, services.OrphanReasonBindFailed, services.OrphanRecordOpen, time.Now().Add(-2*time.Hour))

	tenantID := uuid.New().String()
	operatorID := uuid.New().String()
	router := orphanListRouter2773(t, tenantID, operatorID, "NAMESPACE_ADMIN")

	code, data := purgeOrphans2773(t, router, []string{id})
	require.Equal(t, http.StatusOK, code)

	purged := 0
	if v, ok := data["purged"].(float64); ok {
		purged = int(v)
	}
	resolvedCount := 0
	if v, ok := data["resolved_iam_not_found"].(float64); ok {
		resolvedCount = int(v)
	}

	var row models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", id).First(&row).Error)
	statusResolved := 0
	if row.Status == services.OrphanRecordResolved {
		statusResolved = 1
	}
	prefixOK := 0
	if strings.HasPrefix(row.ResolvedBy, "iam-not-found:") && row.ResolvedAt != nil {
		prefixOK = 1
	}

	failedList, _ := data["failed"].([]interface{})
	failedResolved := 0
	if len(failedList) == 1 {
		if entry, ok := failedList[0].(map[string]interface{}); ok {
			if v, _ := entry["resolved"].(bool); v {
				failedResolved = 1
			}
		}
	}

	notesHasID := 0
	if notes, ok := data["notes"].([]interface{}); ok {
		for _, n := range notes {
			if s, _ := n.(string); strings.Contains(s, id) {
				notesHasID = 1
			}
		}
	}

	// 第二次 List：已 resolved 行不再出现
	after := listOrphans2773(t, router)
	secondAbsent := 1
	if list, _ := after["list"].([]interface{}); len(list) > 0 {
		for _, raw := range list {
			item, _ := raw.(map[string]interface{})
			if item != nil && item["id"] == id {
				secondAbsent = 0
			}
		}
	}

	fmt.Printf("PURGED=%d\n", purged)
	fmt.Printf("RESOLVED_IAM_NOT_FOUND=%d\n", resolvedCount)
	fmt.Printf("LEDGER_STATUS_RESOLVED=%d\n", statusResolved)
	fmt.Printf("RESOLVED_BY_PREFIX=%d\n", prefixOK)
	fmt.Printf("FAILED_RESOLVED_FLAG=%d\n", failedResolved)
	fmt.Printf("NOTES_HAS_ID=%d\n", notesHasID)
	fmt.Printf("SECOND_LIST_ABSENT=%d\n", secondAbsent)

	require.Equal(t, 0, purged, "404 不计 purged")
	require.Equal(t, 1, resolvedCount)
	require.Equal(t, 1, statusResolved, "业务 404 → 台账行 resolved")
	require.Equal(t, 1, prefixOK, "resolved_by 前缀 iam-not-found:")
	require.Equal(t, 1, failedResolved, "failed[] 条目必须带 resolved=true")
	require.Equal(t, 1, notesHasID, "notes 必须记录 ID")
	require.Equal(t, 1, secondAbsent, "第二次 List 不得再出现该行")
}

func TestIAMOrphanPurgeLedgerKeepOpen2839(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)
	startOrphanPurgeMock2839(t)

	ids := map[string]string{
		"forbidden": "iam-ledger-2839-forbidden",
		"boom":      "iam-ledger-2839-boom",
		"transport": "iam-ledger-2839-transport",
	}
	for _, id := range ids {
		seedLedger2773(t, db, id, services.OrphanReasonBindFailed, services.OrphanRecordOpen, time.Now().Add(-2*time.Hour))
	}

	tenantID := uuid.New().String()
	operatorID := uuid.New().String()
	router := orphanListRouter2773(t, tenantID, operatorID, "NAMESPACE_ADMIN")

	code, data := purgeOrphans2773(t, router, []string{ids["forbidden"], ids["boom"], ids["transport"]})
	require.Equal(t, http.StatusOK, code)

	resolvedCount := 0
	if v, ok := data["resolved_iam_not_found"].(float64); ok {
		resolvedCount = int(v)
	}
	purged := 0
	if v, ok := data["purged"].(float64); ok {
		purged = int(v)
	}

	openCount := 0
	for _, id := range ids {
		var row models.IAMOrphanRecord
		require.NoError(t, db.Where("iam_user_id = ?", id).First(&row).Error)
		if row.Status == services.OrphanRecordOpen {
			openCount++
		}
	}

	failedList, _ := data["failed"].([]interface{})
	flagged := 0
	for _, raw := range failedList {
		if entry, ok := raw.(map[string]interface{}); ok {
			if v, _ := entry["resolved"].(bool); v {
				flagged++
			}
		}
	}

	forbiddenOpen, boomOpen, transportOpen := 0, 0, 0
	for _, key := range []string{"forbidden", "boom", "transport"} {
		var row models.IAMOrphanRecord
		require.NoError(t, db.Where("iam_user_id = ?", ids[key]).First(&row).Error)
		isOpen := row.Status == services.OrphanRecordOpen
		switch key {
		case "forbidden":
			if isOpen {
				forbiddenOpen = 1
			}
		case "boom":
			if isOpen {
				boomOpen = 1
			}
		case "transport":
			if isOpen {
				transportOpen = 1
			}
		}
	}

	mismatch := 0
	if resolvedCount != 0 || flagged != 0 || openCount != 3 || purged != 0 {
		mismatch = 1
	}

	fmt.Printf("FORBIDDEN_OPEN=%d\n", forbiddenOpen)
	fmt.Printf("SERVER_ERROR_OPEN=%d\n", boomOpen)
	fmt.Printf("TRANSPORT_404_OPEN=%d\n", transportOpen)
	fmt.Printf("R3_RESOLVED_COUNT=%d\n", resolvedCount)
	fmt.Printf("R3_MISMATCH=%d\n", mismatch)

	require.Equal(t, 1, forbiddenOpen, "403 必须保持 open")
	require.Equal(t, 1, boomOpen, "500 必须保持 open")
	require.Equal(t, 1, transportOpen, "transport 404 必须保持 open")
	require.Equal(t, 0, resolvedCount, "负例不得计入 resolved_iam_not_found")
	require.Equal(t, 0, flagged, "负例 failed[] 不得带 resolved=true")
	require.Equal(t, 0, mismatch)
}
