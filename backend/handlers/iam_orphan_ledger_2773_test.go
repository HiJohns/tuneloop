package handlers

// #2773：IAM 孤儿台账（Owner 决策 A）。
//
//   R1 迁移与启动校验：表存在、模型进入 modelsToValidate、迁移工件已登记、down 可回滚。
//   R2 绑定失败写台账：CreateUser 建号 200 → bind 404 → purge 403 → 500 + orphan=true
//      + 台账 1 行（reason=bind_failed），重复触发不产生第二行（upsert）。
//   R3 List 合并台账：台账 open 行 + IAM 扫描行同时出现（source 区分），resolved 行不出现。
//   R4 Purge 台账行：成功置 resolved（resolved_by 留痕、再次 List 为空）；IAM 拒绝保持 open；
//      非 system_admin 403。
//
// 每条用例把机器可判定 token 打到 t.Logf，由 scripts/verify-2773.sh 抓取。

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// clearLedger2773 清空台账。ResetTestDB 实际会 TRUNCATE pg_tables 中有数据的全部表
// （含 iam_orphan_records），这里显式清一次只是防御：直接调用 SetupTestDB 而未
// reset 的用例仍能得到干净台账。
func clearLedger2773(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t, db.Exec("DELETE FROM iam_orphan_records").Error)
}

// seedLedger2773 写一条台账行。
func seedLedger2773(t *testing.T, db *gorm.DB, iamUserID, reason, status string, createdAt time.Time) models.IAMOrphanRecord {
	t.Helper()
	rec := models.IAMOrphanRecord{
		ID:          uuid.NewString(),
		IAMUserID:   iamUserID,
		Username:    "ledger_" + iamUserID,
		Email:       iamUserID + "@example.test",
		Name:        "台账行",
		Reason:      reason,
		TargetOrgID: uuid.NewString(),
		Status:      status,
		CreatedAt:   createdAt,
	}
	if status == services.OrphanRecordResolved {
		resolved := time.Now()
		rec.ResolvedAt = &resolved
		rec.ResolvedBy = "operator-2773"
	}
	require.NoError(t, db.Create(&rec).Error)
	return rec
}

// R1：迁移/启动校验（表 + 模型清单 + 工件登记 + down/up 可回滚）。
func TestIAMOrphanMigration_2773(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	tableExists := 1
	if !db.Migrator().HasTable(&models.IAMOrphanRecord{}) {
		tableExists = 0
	}

	modelRegistered := 0
	for _, m := range database.ModelsToValidateForTest() {
		if _, ok := m.(*models.IAMOrphanRecord); ok {
			modelRegistered = 1
			break
		}
	}
	artifactRegistered := 0
	if database.MigrationArtifactRegisteredForTest(20261202001, "iam_orphan_records", "") {
		artifactRegistered = 1
	}

	// 真实上下行：down 后表不存在 → 再 up 恢复（测试库 only）。
	downDropped := 0
	migDir := filepath.Join("..", "database", "migrations")
	downSQL, err := os.ReadFile(filepath.Join(migDir, "20261202001_iam_orphan_records.down.sql"))
	require.NoError(t, err, "down migration must exist")
	upSQL, err := os.ReadFile(filepath.Join(migDir, "20261202001_iam_orphan_records.up.sql"))
	require.NoError(t, err, "up migration must exist")

	execSQL2773(t, db, string(downSQL))
	if !db.Migrator().HasTable("iam_orphan_records") {
		downDropped = 1
	}
	execSQL2773(t, db, string(upSQL))
	require.True(t, db.Migrator().HasTable("iam_orphan_records"), "up migration must recreate the ledger table")

	t.Logf("TABLE_EXISTS=%d MODEL_REGISTERED=%d ARTIFACT_REGISTERED=%d DOWN_DROPPED=%d",
		tableExists, modelRegistered, artifactRegistered, downDropped)
}

// execSQL2773 执行迁移文件中的多条语句（去掉注释行后按分号切分）。
func execSQL2773(t *testing.T, db *gorm.DB, script string) {
	t.Helper()
	lines := strings.Split(script, "\n")
	kept := make([]string, 0, len(lines))
	for _, line := range lines {
		if strings.HasPrefix(strings.TrimSpace(line), "--") {
			continue
		}
		kept = append(kept, line)
	}
	for _, stmt := range strings.Split(strings.Join(kept, "\n"), ";") {
		if strings.TrimSpace(stmt) == "" {
			continue
		}
		require.NoError(t, db.Exec(stmt).Error, "exec migration statement: %s", stmt)
	}
}

// R2：bind_failed 孤儿写台账 + upsert 去重，且不改变 500/orphan 响应语义。
func TestIAMOrphanLedgerWrite_2773(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op2773", Role: "ADMIN", Status: "active",
	}).Error)

	iamUserID := uuid.New().String()
	purgeCalls := 0
	startIAMMock2364(t, func(mux *http.ServeMux) {
		// bind 404 → 绑定失败分支（#2766 的真实形态）
		mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusNotFound)
			writeJSON2364(w, map[string]string{"error": "organization not found"})
		})
		mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{"data": map[string]interface{}{
				"user_id": iamUserID, "status": "pending",
			}})
		})
		mux.HandleFunc("/api/v1/users/"+iamUserID+"/purge", func(w http.ResponseWriter, r *http.Request) {
			purgeCalls++
			w.WriteHeader(http.StatusForbidden)
			writeJSON2364(w, map[string]string{"error": "only namespace admin can purge users"})
		})
	})

	router := gin.New()
	router.Use(injectActor2364(tenantID, tenantID, operatorID, "ADMIN"))
	h := &UserStaffHandler{}
	router.POST("/users", h.CreateUser)

	create := func() *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]interface{}{
			"user_type":     "merchant_direct",
			"username":      "orphan_2773",
			"name":          "绑定失败孤儿",
			"phone":         "13800002773",
			"email":         "orphan2773@example.test",
			"auto_generate": true,
		})
		req := httptest.NewRequest(http.MethodPost, "/users", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	w := create()
	status := w.Code
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	data, _ := resp["data"].(map[string]interface{})
	orphanFlag := 0
	if data != nil && data["orphan"] == true {
		orphanFlag = 1
	}

	rows := 0
	var stored []models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", iamUserID).Find(&stored).Error)
	rows = len(stored)
	reason := ""
	rowStatus := ""
	if rows == 1 {
		reason = stored[0].Reason
		rowStatus = stored[0].Status
	}

	// 同一账号再次失败：upsert，不产生第二行。
	w = create()
	require.Equal(t, http.StatusInternalServerError, w.Code, "body=%s", w.Body.String())
	var dedupRows int64
	require.NoError(t, db.Model(&models.IAMOrphanRecord{}).Where("iam_user_id = ?", iamUserID).Count(&dedupRows).Error)

	assert.Equal(t, http.StatusInternalServerError, status, "响应语义不得改变")
	assert.Equal(t, 1, orphanFlag, "必须保留 data.orphan=true")
	assert.Equal(t, 1, rows, "台账必须恰 1 行")
	assert.Equal(t, services.OrphanReasonBindFailed, reason)
	assert.Equal(t, services.OrphanRecordOpen, rowStatus)
	assert.EqualValues(t, 1, dedupRows, "重复触发不得产生第二行")

	t.Logf("HTTP_STATUS=%d ORPHAN_FLAG=%d LEDGER_ROWS=%d REASON=%s LEDGER_STATUS=%s DEDUP_ROWS=%d PURGE_CALLS=%d",
		status, orphanFlag, rows, reason, rowStatus, dedupRows, purgeCalls)
}

// R2 第二态：本地事务失败（merchant_direct 无商户行）同样写台账，reason=local_tx_failed。
// 与 bind_failed 同属 D3 的「两处 CreateUser 回滚失败」，此前零断言。
func TestIAMOrphanLedgerLocalTxFailed_2773(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op2773l", Role: "ADMIN", Status: "active",
	}).Error)

	iamUserID := uuid.New().String()
	purgeCalls := 0
	startIAMMock2364(t, func(mux *http.ServeMux) {
		// bind 成功（非 GET 返回 success）→ 才能走到本地事务失败分支。
		mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
			if r.Method == http.MethodGet {
				writeJSON2364(w, map[string]interface{}{"id": tenantID, "name": "MerchantOrg", "is_primary": false})
				return
			}
			writeJSON2364(w, map[string]interface{}{"success": true})
		})
		mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{"data": map[string]interface{}{
				"user_id": iamUserID, "status": "pending",
			}})
		})
		mux.HandleFunc("/api/v1/users/"+iamUserID+"/purge", func(w http.ResponseWriter, r *http.Request) {
			purgeCalls++
			w.WriteHeader(http.StatusForbidden)
			writeJSON2364(w, map[string]string{"error": "only namespace admin can purge users"})
		})
		mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusNotFound)
			writeJSON2364(w, map[string]string{"error": "not found"})
		})
	})

	router := gin.New()
	router.Use(injectActor2364(tenantID, tenantID, operatorID, "ADMIN"))
	h := &UserStaffHandler{}
	router.POST("/users", h.CreateUser)

	create := func() *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]interface{}{
			"user_type":     "merchant_direct",
			"username":      "orphan_local_tx_2773",
			"name":          "本地事务失败孤儿",
			"phone":         "13800002774",
			"auto_generate": true,
		})
		req := httptest.NewRequest(http.MethodPost, "/users", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	w := create()
	status := w.Code
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	data, _ := resp["data"].(map[string]interface{})
	orphanFlag := 0
	if data != nil && data["orphan"] == true {
		orphanFlag = 1
	}

	var stored []models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", iamUserID).Find(&stored).Error)
	rows := len(stored)
	reason := ""
	rowStatus := ""
	if rows == 1 {
		reason = stored[0].Reason
		rowStatus = stored[0].Status
	}

	// 同一账号再次失败：upsert，不产生第二行。
	w = create()
	require.Equal(t, http.StatusInternalServerError, w.Code, "body=%s", w.Body.String())
	var dedupRows int64
	require.NoError(t, db.Model(&models.IAMOrphanRecord{}).Where("iam_user_id = ?", iamUserID).Count(&dedupRows).Error)

	assert.Equal(t, http.StatusInternalServerError, status, "响应语义不得改变")
	assert.Equal(t, 1, orphanFlag, "必须保留 data.orphan=true")
	assert.Equal(t, 1, rows, "台账必须恰 1 行")
	assert.Equal(t, services.OrphanReasonLocalTxFailed, reason)
	assert.Equal(t, services.OrphanRecordOpen, rowStatus)
	assert.EqualValues(t, 1, dedupRows, "重复触发不得产生第二行")
	assert.Equal(t, 2, purgeCalls, "每次失败都要尝试 purge（两次请求各一次）")

	t.Logf("LOCAL_TX_HTTP_STATUS=%d LOCAL_TX_ORPHAN_FLAG=%d LOCAL_TX_LEDGER_ROWS=%d LOCAL_TX_REASON=%s LOCAL_TX_LEDGER_STATUS=%s LOCAL_TX_DEDUP_ROWS=%d LOCAL_TX_PURGE_CALLS=%d",
		status, orphanFlag, rows, reason, rowStatus, dedupRows, purgeCalls)
}

// orphanListRouter2773 组装 List/Purge 路由（角色可注入）。
func orphanListRouter2773(t *testing.T, tenantID, operatorID, role string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(injectActor2364(tenantID, tenantID, operatorID, role))
	h := NewIAMOrphanHandler()
	router.GET("/admin/iam-orphans", h.List)
	router.POST("/admin/iam-orphans/purge", h.Purge)
	return router
}

func listOrphans2773(t *testing.T, router *gin.Engine) map[string]interface{} {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/admin/iam-orphans", nil)
	req.Header.Set("Authorization", "Bearer "+orphanToken2470)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	data, _ := resp["data"].(map[string]interface{})
	require.NotNil(t, data)
	return data
}

func purgeOrphans2773(t *testing.T, router *gin.Engine, ids []string) (int, map[string]interface{}) {
	t.Helper()
	body, _ := json.Marshal(map[string]interface{}{"user_ids": ids})
	req := httptest.NewRequest(http.MethodPost, "/admin/iam-orphans/purge", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+orphanToken2470)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp map[string]interface{}
	if w.Body.Len() > 0 {
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	}
	data, _ := resp["data"].(map[string]interface{})
	return w.Code, data
}

// R3：List = 台账 open 行 ∪ IAM 扫描行（台账优先），resolved 行不出现。
func TestIAMOrphanListMerge_2773(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)

	ledgerID := "iam-ledger-open-2773"
	seedLedger2773(t, db, ledgerID, services.OrphanReasonBindFailed, services.OrphanRecordOpen,
		time.Now().Add(-90*time.Minute))
	resolvedID := "iam-ledger-resolved-2773"
	seedLedger2773(t, db, resolvedID, services.OrphanReasonLocalTxFailed, services.OrphanRecordResolved,
		time.Now().Add(-120*time.Minute))

	scanID := uuid.New().String()
	startOrphanPanelMock2470(t,
		[]map[string]interface{}{orphanUserJSON2470(scanID, "pending", "", 120)},
		http.StatusOK, nil, nil, nil)

	tenantID := uuid.New().String()
	operatorID := uuid.New().String()
	router := orphanListRouter2773(t, tenantID, operatorID, "NAMESPACE_ADMIN")
	data := listOrphans2773(t, router)

	list, _ := data["list"].([]interface{})
	ledgerInList := 0
	sourceLedger := 0
	reasonReadable := 0
	scanRowKept := 0
	resolvedHidden := 1
	for _, raw := range list {
		item, _ := raw.(map[string]interface{})
		if item == nil {
			continue
		}
		id, _ := item["id"].(string)
		switch id {
		case ledgerID:
			ledgerInList = 1
			if item["source"] == orphanSourceLedger {
				sourceLedger = 1
			}
			if item["reason"] == services.OrphanReasonBindFailed {
				reasonReadable = 1
			}
		case scanID:
			if item["source"] == orphanSourceScan {
				scanRowKept = 1
			}
		case resolvedID:
			resolvedHidden = 0
		}
	}

	assert.Equal(t, 1, ledgerInList, "台账行必须出现在面板")
	assert.Equal(t, 1, sourceLedger, "台账行必须标记 source=ledger")
	assert.Equal(t, 1, reasonReadable, "台账行必须带可读 reason")
	assert.Equal(t, 1, scanRowKept, "扫描行不得被去重丢掉")
	assert.Equal(t, 1, resolvedHidden, "已 resolved 行不得出现")

	t.Logf("LEDGER_IN_LIST=%d SOURCE_LEDGER=%d REASON_READABLE=%d SCAN_ROW_KEPT=%d RESOLVED_HIDDEN=%d TOTAL=%d",
		ledgerInList, sourceLedger, reasonReadable, scanRowKept, resolvedHidden, len(list))
}

// startOrphanPurgeMock2773 启动 purge 可控的 IAM mock：purgeStatus[id] 缺省 200。
func startOrphanPurgeMock2773(t *testing.T, scanUsers []map[string]interface{}, purgeStatus map[string]int, deleted *[]string) {
	t.Helper()
	startIAMMock2364(t, func(mux *http.ServeMux) {
		mux.HandleFunc("/api/v1/users/orphans", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{
				"users": scanUsers, "total": len(scanUsers), "scanned_pending": len(scanUsers), "page_size": 100,
			})
		})
		mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
			writeJSON2364(w, map[string]interface{}{"users": scanUsers, "page_size": 100})
		})
		mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
			if r.Method == http.MethodDelete {
				id := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/api/v1/users/"), "/purge")
				if status, ok := purgeStatus[id]; ok && status != http.StatusOK {
					w.WriteHeader(status)
					writeJSON2364(w, map[string]string{"error": "only namespace admin can purge users"})
					return
				}
				if deleted != nil {
					*deleted = append(*deleted, id)
				}
				writeJSON2364(w, map[string]string{"status": "purged"})
				return
			}
			w.WriteHeader(http.StatusNotFound)
			writeJSON2364(w, map[string]string{"error": "not found"})
		})
	})
}

// R4：Purge 台账行——成功置 resolved（不删行）、IAM 拒绝保持 open、非 system_admin 403。
func TestIAMOrphanPurgeLedger_2773(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)

	okID := "iam-ledger-purge-ok-2773"
	failID := "iam-ledger-purge-fail-2773"
	seedLedger2773(t, db, okID, services.OrphanReasonBindFailed, services.OrphanRecordOpen, time.Now().Add(-2*time.Hour))
	seedLedger2773(t, db, failID, services.OrphanReasonLocalTxFailed, services.OrphanRecordOpen, time.Now().Add(-2*time.Hour))

	deleted := make([]string, 0)
	startOrphanPurgeMock2773(t, nil, map[string]int{failID: http.StatusForbidden}, &deleted)

	tenantID := uuid.New().String()
	operatorID := uuid.New().String()
	router := orphanListRouter2773(t, tenantID, operatorID, "NAMESPACE_ADMIN")

	// 成功路径
	code, data := purgeOrphans2773(t, router, []string{okID})
	require.Equal(t, http.StatusOK, code)
	purged, _ := data["purged"].(float64)

	var okRow models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", okID).First(&okRow).Error)
	statusResolved := 0
	if okRow.Status == services.OrphanRecordResolved {
		statusResolved = 1
	}
	resolvedBySet := 0
	if okRow.ResolvedBy != "" && okRow.ResolvedAt != nil {
		resolvedBySet = 1
	}
	// 行仍存在（不删除，留审计）
	var okRows int64
	require.NoError(t, db.Model(&models.IAMOrphanRecord{}).Where("iam_user_id = ?", okID).Count(&okRows).Error)

	// 第二次 List：已清理行不再出现（failID 仍 open，故按 okID 是否消失判定）
	after := listOrphans2773(t, router)
	secondListEmpty := 1
	if list, _ := after["list"].([]interface{}); len(list) > 0 {
		for _, raw := range list {
			item, _ := raw.(map[string]interface{})
			if item != nil && item["id"] == okID {
				secondListEmpty = 0
			}
		}
	}

	// 失败路径：IAM 403 → 保持 open 且进 failed
	code, data = purgeOrphans2773(t, router, []string{failID})
	require.Equal(t, http.StatusOK, code)
	failedList, _ := data["failed"].([]interface{})
	failedHasReason := 0
	if len(failedList) == 1 {
		entry, _ := failedList[0].(map[string]interface{})
		if entry != nil && entry["user_id"] == failID && entry["reason"] == services.OrphanReasonLocalTxFailed {
			failedHasReason = 1
		}
	}
	var failRow models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", failID).First(&failRow).Error)
	failKeepsOpen := 0
	if failRow.Status == services.OrphanRecordOpen {
		failKeepsOpen = 1
	}

	// 非 system_admin：403
	nonAdminRouter := orphanListRouter2773(t, tenantID, operatorID, "ADMIN")
	nonAdminCode, _ := purgeOrphans2773(t, nonAdminRouter, []string{okID})

	assert.EqualValues(t, 1, purged, "purge 成功计数")
	assert.Equal(t, 1, statusResolved, "台账行必须置 resolved")
	assert.Equal(t, 1, resolvedBySet, "resolved_by/resolved_at 必须留痕")
	assert.EqualValues(t, 1, okRows, "台账行不得删除（留审计）")
	assert.Equal(t, 1, secondListEmpty, "已清理行不得再出现在面板")
	assert.Equal(t, 1, failedHasReason, "IAM 拒绝必须逐条返回原因")
	assert.Equal(t, 1, failKeepsOpen, "IAM 拒绝时台账行必须保持 open")
	assert.Equal(t, http.StatusForbidden, nonAdminCode, "非 system_admin 必须 403")

	t.Logf("PURGED=%v STATUS_RESOLVED=%d RESOLVED_BY_SET=%d LEDGER_ROW_KEPT=%d SECOND_LIST_EMPTY=%d FAIL_KEEPS_OPEN=%d FAIL_REASON_RETURNED=%d NON_ADMIN_403=%d NON_ADMIN_CODE=%d DELETED=%d",
		orphanPurgedCount2773(purged), statusResolved, resolvedBySet, okRows, secondListEmpty, failKeepsOpen,
		failedHasReason, boolToInt2773(nonAdminCode == http.StatusForbidden), nonAdminCode, len(deleted))
}

// orphanPurgedCount2773 把 float 计数格式化进 token（保持 token 形态 PURGED=1）。
func orphanPurgedCount2773(v float64) int {
	return int(v)
}

func boolToInt2773(b bool) int {
	if b {
		return 1
	}
	return 0
}

// R4 第三态（Low#2）：台账行在并发窗口内已被关闭/删除时，resolve 必须显式失败
// （RowsAffected==0 不得假装成功），且不得覆盖已有的 resolved 留痕。
func TestIAMOrphanResolveGuard_2773(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	clearLedger2773(t, db)

	// 缺失行：RowsAffected==0 → 必须返回错误。
	missingID := "iam-ledger-resolve-missing-2773"
	missingErr := resolveOrphanLedgerRecord(db, missingID, "operator-2773")
	missingGuard := 0
	if missingErr != nil {
		missingGuard = 1
	}

	// 已关闭行：同样 RowsAffected==0 → 错误，且原 resolved_by 不被覆盖。
	closedID := "iam-ledger-already-closed-2773"
	seedLedger2773(t, db, closedID, services.OrphanReasonBindFailed, services.OrphanRecordResolved,
		time.Now().Add(-3*time.Hour))
	closedErr := resolveOrphanLedgerRecord(db, closedID, "operator-2773-new")
	closedGuard := 0
	if closedErr != nil {
		closedGuard = 1
	}
	var row models.IAMOrphanRecord
	require.NoError(t, db.Where("iam_user_id = ?", closedID).First(&row).Error)
	untouched := 0
	if row.Status == services.OrphanRecordResolved && row.ResolvedBy == "operator-2773" {
		untouched = 1
	}

	assert.Equal(t, 1, missingGuard, "缺失行必须显式失败（RowsAffected==0）")
	assert.Equal(t, 1, closedGuard, "已关闭行必须显式失败（RowsAffected==0）")
	assert.Equal(t, 1, untouched, "已关闭行的 resolved_by 不得被覆盖")

	t.Logf("RESOLVE_GUARD_MISSING=%d RESOLVE_GUARD_CLOSED=%d RESOLVE_GUARD_UNTOUCHED=%d",
		missingGuard, closedGuard, untouched)
}
