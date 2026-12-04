package handlers

// #2369（#2364 C）：IAM 孤儿账号诊断与人工清理。
//
// 背景：创建用户时本地事务失败 → 回滚尝试 PurgeUser（service 身份）被 IAM 拒绝
// （仅 namespace admin 可 purge）→ 留下 pending 且无本地 users 行的 IAM 账号，
// 同邮箱/用户名重试永远 409。
//
// 孤儿判定（D2，四条缺一不可）：
//  1. IAM status = pending
//  2. IAM user.org_id 为空（未被绑定到具体组织）
//  3. 本地 users 表中不存在 iam_sub = 该 ID 的行（创建后本地事务已回滚）
//  4. 创建时间早于 60 分钟（避免与正在进行的创建流程竞争）
//
// 仅按「无 org 关系」判定是错的：正常邀请制用户在被接受前同样是 pending + org_id 空，
// 但他们有本地 users 行，因此第 3 条是关键区分。

import (
	"errors"
	"fmt"
	"log"
	"net/http"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type IAMOrphanHandler struct{}

func NewIAMOrphanHandler() *IAMOrphanHandler {
	return &IAMOrphanHandler{}
}

// orphanMinAge：创建时间必须早于此值才视为孤儿（D2）。
const orphanMinAge = 60 * time.Minute

// purgeQueueNote：IAM purge 不清理 user_task_queues（D3：tuneloop 不直连 IAM 库）。
const purgeQueueNote = "IAM purge 不会清理 user_task_queues 中遗留的 bind_org/role 任务；" +
	"清理后请按 docs/ops/pending-user-orphan-cleanup.md 在 IAM 侧核对/删除对应队列行。"

type iamOrphanItem struct {
	ID         string     `json:"id"`
	Username   string     `json:"username"`
	Name       string     `json:"name"`
	Email      string     `json:"email"`
	Phone      string     `json:"phone"`
	CreatedAt  *time.Time `json:"created_at,omitempty"`
	AgeMinutes int64      `json:"age_minutes"`
	// #2773：source 区分「台账行」（active + 已带组织关系的绑定失败孤儿）与
	// 「IAM 扫描行」（旧的四条判定命中）；reason 仅台账行有值。
	Source string `json:"source"`
	Reason string `json:"reason,omitempty"`
}

// 面板条目来源（#2773 D4）。
const (
	orphanSourceLedger = "ledger"
	orphanSourceScan   = "iam_scan"
)

// loadOpenOrphanLedger 读取台账中待清理的行（#2773 D4：List/Purge 共用）。
func loadOpenOrphanLedger(db *gorm.DB) ([]models.IAMOrphanRecord, error) {
	var rows []models.IAMOrphanRecord
	err := db.Where("status = ?", services.OrphanRecordOpen).
		Order("created_at ASC").Find(&rows).Error
	if err != nil {
		return nil, fmt.Errorf("load iam_orphan_records: %w", err)
	}
	return rows, nil
}

// orphanItemFromLedger 把台账行投影成面板条目（台账行优先，D4）。
func orphanItemFromLedger(rec *models.IAMOrphanRecord, now time.Time) iamOrphanItem {
	item := iamOrphanItem{
		ID:       rec.IAMUserID,
		Username: rec.Username,
		Name:     rec.Name,
		Email:    rec.Email,
		Phone:    rec.Phone,
		Source:   orphanSourceLedger,
		Reason:   rec.Reason,
	}
	if !rec.CreatedAt.IsZero() {
		created := rec.CreatedAt
		item.CreatedAt = &created
		age := int64(now.Sub(created).Minutes())
		if age < 0 {
			age = 0
		}
		item.AgeMinutes = age
	}
	return item
}

// isEligibleOrphan 是 D2 四条判定的唯一实现（#2470 D4：语义不变）。
//  1. IAM status = pending
//  2. IAM user.org_id 为空
//  3. 本地 users 表无该 iam_sub
//  4. 创建时间早于 orphanMinAge
func isEligibleOrphan(u *services.User, localExists bool, now time.Time) bool {
	if u == nil || u.ID == "" || u.Status != "pending" {
		return false
	}
	if u.OrgID != "" {
		return false
	}
	if localExists {
		return false
	}
	if u.CreatedAt == nil || now.Sub(*u.CreatedAt) < orphanMinAge {
		return false
	}
	return true
}

// orphanFromPending 按 D2 过滤 IAM 候选列表，并用 localIAMSubs 排除本地存在行。
// 抽成纯函数便于单测覆盖过滤语义（不依赖 IAM/Gin）。
func orphanFromPending(pending []services.User, localIAMSubs map[string]bool, now time.Time) []iamOrphanItem {
	items := make([]iamOrphanItem, 0, len(pending))
	for i := range pending {
		u := &pending[i]
		if !isEligibleOrphan(u, localIAMSubs[u.ID], now) {
			continue
		}
		items = append(items, iamOrphanItem{
			ID:         u.ID,
			Username:   u.Username,
			Name:       u.Name,
			Email:      u.Email,
			Phone:      u.Phone,
			CreatedAt:  u.CreatedAt,
			AgeMinutes: int64(now.Sub(*u.CreatedAt).Minutes()),
		})
	}
	return items
}

// eligibleOrphanIDs 在候选列表内按 D2 四条判定逐 ID 复核（Purge 实时校验，
// #2470 D5：List 与 Purge 必须同源判定）。
func eligibleOrphanIDs(ids []string, candidates []services.User, localIAMSubs map[string]bool, now time.Time) map[string]bool {
	byID := make(map[string]*services.User, len(candidates))
	for i := range candidates {
		if candidates[i].ID != "" {
			byID[candidates[i].ID] = &candidates[i]
		}
	}
	eligible := make(map[string]bool, len(ids))
	for _, id := range ids {
		if isEligibleOrphan(byID[id], localIAMSubs[id], now) {
			eligible[id] = true
		}
	}
	return eligible
}

// localIAMSubSet 返回本地 users 表中已登记的 iam_sub 集合（跨租户，D5 误删防护）。
func localIAMSubSet(db *gorm.DB, ids []string) map[string]bool {
	result := make(map[string]bool, len(ids))
	if len(ids) == 0 {
		return result
	}
	var subs []string
	if err := db.Model(&models.User{}).
		Where("iam_sub IN ? AND iam_sub <> ''", ids).
		Pluck("iam_sub", &subs).Error; err != nil {
		log.Printf("[IAMOrphan] local iam_sub lookup failed: %v", err)
		return result
	}
	for _, s := range subs {
		result[s] = true
	}
	return result
}

// iamNotFoundResolvedByPrefix 是「业务 404 自动收敛」写入 resolved_by 的前缀（#2839 D3）。
const iamNotFoundResolvedByPrefix = "iam-not-found:"

// isIAMBusinessNotFound2839 判定 purge 失败是否属于「IAM 明确回答账号不存在」（#2839 D2）。
//
// 判据（唯一实现点，禁止字符串匹配 err.Error()）：
//   - 类型化上游错误 `*services.IAMClientHTTPError` 且 Status == 404；
//   - 且 `services.IAMEndpointMissing(404, body) == false`（业务体 `{"error":"..."}`）。
//
// 403 / 5xx / transport 404（空体 / 纯文本 / HTML）一律返回 false → 台账行保持 open。
func isIAMBusinessNotFound2839(err error) bool {
	var httpErr *services.IAMClientHTTPError
	if !errors.As(err, &httpErr) || httpErr == nil || httpErr.Status != http.StatusNotFound {
		return false
	}
	return !services.IAMEndpointMissing(httpErr.Status, []byte(httpErr.Body))
}

// resolveOrphanLedgerRecord 关闭一条台账行（#2773 D5：仅 purge 成功后调用）。
//
// 必须校验 RowsAffected：0 行说明该 open 行已被并发请求关闭或已被删除，
// 此时不得假装成功（否则「计数 purged 但台账未关闭」会让面板长期残留幽灵行）。
func resolveOrphanLedgerRecord(db *gorm.DB, iamUserID, actor string) error {
	res := db.Model(&models.IAMOrphanRecord{}).
		Where("iam_user_id = ? AND status = ?", iamUserID, services.OrphanRecordOpen).
		Updates(map[string]interface{}{
			"status":      services.OrphanRecordResolved,
			"resolved_at": time.Now(),
			"resolved_by": actor,
		})
	if res.Error != nil {
		return fmt.Errorf("resolve iam_orphan_records: %w", res.Error)
	}
	if res.RowsAffected == 0 {
		return fmt.Errorf("no open iam_orphan_records row for %s (already resolved or removed)", iamUserID)
	}
	return nil
}

// recordIAMOrphanLedger 登记一次「回滚 purge 失败」的 IAM 孤儿（#2773 D2）。
//
// best effort：写入失败只记日志，绝不改变调用方的 HTTP 响应语义（#2773 D2）——
// 「记录失败」不得掩盖原始创建失败的 500 + data.orphan 语义。
func recordIAMOrphanLedger(db *gorm.DB, in services.RecordIAMOrphanInput) bool {
	if err := services.RecordIAMOrphan(db, in); err != nil {
		log.Printf("[IAMOrphan] ledger write failed iam_user_id=%s reason=%s: %v",
			in.IAMUserID, in.Reason, err)
		return false
	}
	return true
}

// List handles GET /admin/iam-orphans.
//
// 返回当前命名空间内所有孤儿（跨页聚合，D6），不修改任何数据。
func (h *IAMOrphanHandler) List(c *gin.Context) {
	if !requireSystemAdmin(c) {
		return
	}
	token := services.ExtractUserToken(c)
	if token == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "missing user token"})
		return
	}

	iamClient := services.NewIAMClient()
	// #2470 D1/D2：走「不被活跃关系过滤」的孤儿端点；旧 IAM 自动回退并标记。
	candidates, err := iamClient.ListOrphanCandidatesWithToken(token, int(orphanMinAge.Minutes()))
	if err != nil {
		// #2733 D4：上游原文只进日志；响应走 #2598 唯一出口（固定中文）。
		log.Printf("[IAMOrphan] ListOrphanCandidatesWithToken failed: %v", err)
		respondIAMFailure(c, err, iamFailureTexts{
			Transient:          "身份服务暂时不可用，请稍后重试",
			UserActionAsConfig: true,
		})
		return
	}
	pending := candidates.Users

	// 跨租户查本地 iam_sub：系统管理员视图必须看到全平台的「已登记」集合，
	// 否则会把其它租户的正常账号误判为孤儿（D5 防线的输入）。
	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	ids := make([]string, 0, len(pending))
	for _, u := range pending {
		if u.ID != "" {
			ids = append(ids, u.ID)
		}
	}
	localSubs := localIAMSubSet(db, ids)

	// #2773 D4：list = 台账 open 行 ∪ IAM 扫描结果，按 iam_user_id 去重、台账行优先。
	// 台账行覆盖「active + 已带组织关系」的绑定失败孤儿（四条判定永不命中）。
	ledgerRows, ledgerErr := loadOpenOrphanLedger(db)
	if ledgerErr != nil {
		// 台账是这类孤儿的唯一发现入口：读取失败必须显式失败，不得静默降级成扫描-only。
		log.Printf("[IAMOrphan] ledger read failed: %v", ledgerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取 IAM 孤儿台账失败"})
		return
	}
	now := time.Now()
	items := make([]iamOrphanItem, 0, len(ledgerRows)+len(pending))
	seen := make(map[string]bool, len(ledgerRows)+len(pending))
	for i := range ledgerRows {
		rec := &ledgerRows[i]
		if rec.IAMUserID == "" || seen[rec.IAMUserID] {
			continue
		}
		seen[rec.IAMUserID] = true
		items = append(items, orphanItemFromLedger(rec, now))
	}
	for _, item := range orphanFromPending(pending, localSubs, now) {
		if seen[item.ID] {
			continue
		}
		seen[item.ID] = true
		item.Source = orphanSourceScan
		items = append(items, item)
	}

	scanned := candidates.ScannedPending
	if scanned <= 0 {
		scanned = len(pending)
	}
	endpoint := "orphans"
	if candidates.Unsupported {
		endpoint = "pending"
	}
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"list":                 items,
			"total":                len(items),
			"scanned":              scanned,
			"min_age_minute":       int64(orphanMinAge.Minutes()),
			"fallback_unsupported": candidates.Unsupported,
			"endpoint":             endpoint,
		},
	})
}

// Purge handles POST /admin/iam-orphans/purge.
//
// 请求：{"user_ids": ["...", "..."]}
// 响应：{"code":20000,"data":{"purged":n,"failed":[{"user_id","error"}],"notes":["..."]}}
//
//	notes 是字符串数组（旧注释误写为字符串，已在 #2470 Rev.4 更正为契约实际形态）。
//
// D5：任何在本地 users 中存在的 ID 一律拒绝（即使 IAM 侧仍为 pending）；
// 非孤儿 ID 不进 purged，而是进 failed（逐条可见，不静默跳过）。
func (h *IAMOrphanHandler) Purge(c *gin.Context) {
	if !requireSystemAdmin(c) {
		return
	}
	var req struct {
		UserIDs []string `json:"user_ids"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(req.UserIDs) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user_ids is required"})
		return
	}
	// 去重（重复 ID 不计两次，避免 purged 计数虚高）。
	seen := make(map[string]bool, len(req.UserIDs))
	ids := make([]string, 0, len(req.UserIDs))
	for _, id := range req.UserIDs {
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		ids = append(ids, id)
	}
	if len(ids) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user_ids contains no valid id"})
		return
	}

	token := services.ExtractUserToken(c)
	if token == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "missing user token"})
		return
	}

	iamClient := services.NewIAMClient()
	// #2470 D5：Purge 复核必须与 List 同源（同一新方法 + 同一回退）。
	candidates, err := iamClient.ListOrphanCandidatesWithToken(token, int(orphanMinAge.Minutes()))
	if err != nil {
		// #2733 D4：Purge 与 List 同病，必须同批走同一出口（上游原文只进日志）。
		log.Printf("[IAMOrphan] purge pre-check list failed: %v", err)
		respondIAMFailure(c, err, iamFailureTexts{
			Transient:          "身份服务暂时不可用，请稍后重试",
			UserActionAsConfig: true,
		})
		return
	}
	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))
	localSubs := localIAMSubSet(db, ids)

	// #2773 D4/D5：台账 open 行与扫描行同为候选（同源判定仍逐 ID 复核）。
	ledgerRows, ledgerErr := loadOpenOrphanLedger(db)
	if ledgerErr != nil {
		log.Printf("[IAMOrphan] ledger read failed (purge): %v", ledgerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取 IAM 孤儿台账失败"})
		return
	}
	ledgerByID := make(map[string]*models.IAMOrphanRecord, len(ledgerRows))
	for i := range ledgerRows {
		if ledgerRows[i].IAMUserID != "" {
			ledgerByID[ledgerRows[i].IAMUserID] = &ledgerRows[i]
		}
	}

	// 逐 ID 复核当前（实时）孤儿状态，避免用过期面板数据误删。
	now := time.Now()
	eligible := eligibleOrphanIDs(ids, candidates.Users, localSubs, now)

	// 回退路径下旧列表被「活跃关系」过滤，真正的无关系孤儿可能不在列表内
	// （#2470 D5）：逐 ID 实时取 IAM 用户，仍按四条判定本地复算，绝不因
	// 「旧列表未命中」直接判 not an orphan。
	if candidates.Unsupported {
		listed := make(map[string]bool, len(candidates.Users))
		for _, u := range candidates.Users {
			listed[u.ID] = true
		}
		for _, id := range ids {
			if listed[id] || eligible[id] || localSubs[id] {
				continue
			}
			u, getErr := iamClient.GetUser(id)
			if getErr != nil {
				log.Printf("[IAMOrphan] fallback realtime verify failed for %s: %v", id, getErr)
				continue
			}
			if isEligibleOrphan(u, localSubs[id], now) {
				eligible[id] = true
			}
		}
	}

	purged := 0
	resolvedIAMNotFound := 0
	failed := make([]gin.H, 0)
	notes := make([]string, 0, 2)
	notes = append(notes, purgeQueueNote)
	actor := middleware.GetUserID(c.Request.Context())
	for _, id := range ids {
		if localSubs[id] {
			failed = append(failed, gin.H{"user_id": id, "error": "user exists locally; refuse to purge (D5)"})
			continue
		}
		rec := ledgerByID[id]
		if !eligible[id] && rec == nil {
			failed = append(failed, gin.H{"user_id": id, "error": "not an orphan (pending/org/age check failed)"})
			continue
		}
		if err := iamClient.PurgeUserWithToken(token, id); err != nil {
			log.Printf("[IAMOrphan] purge failed for %s: %v", id, err)
			entry := gin.H{"user_id": id, "error": err.Error()}
			if rec != nil {
				// D5：台账行清理失败必须显式可见并保持 open（不得假装成功）。
				entry["reason"] = rec.Reason
			}
			// #2839 D1/D2/D5：**仅** IAM 业务 404（明确回答账号不存在）视为已解决。
			// 403 / 5xx / transport 404（路由缺失）继续 open，D5 不被放宽。
			if rec != nil && isIAMBusinessNotFound2839(err) {
				if rerr := resolveOrphanLedgerRecord(db, id, iamNotFoundResolvedByPrefix+actor); rerr != nil {
					// RowsAffected==0（并发已关闭）等必须显式失败，不得假装成功。
					log.Printf("[IAMOrphan] ledger resolve (iam-not-found) failed for %s: %v", id, rerr)
					entry["error"] = "IAM user not found but ledger resolve failed: " + rerr.Error()
					failed = append(failed, entry)
					continue
				}
				entry["resolved"] = true
				resolvedIAMNotFound++
				notes = append(notes, "iam-not-found resolved: "+id)
			}
			failed = append(failed, entry)
			continue
		}
		if rec != nil {
			// #2773 D5：仅 purge 成功后置 resolved；不在失败时关闭台账行。
			if err := resolveOrphanLedgerRecord(db, id, actor); err != nil {
				// IAM 侧已删除但台账未关闭 → 必须显式失败，否则下次面板会对已删账号再报一次。
				log.Printf("[IAMOrphan] ledger resolve failed for %s: %v", id, err)
				failed = append(failed, gin.H{
					"user_id": id,
					"error":   "IAM user purged but ledger resolve failed: " + err.Error(),
					"reason":  rec.Reason,
				})
				continue
			}
		}
		purged++
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"purged":                 purged,
			"failed":                 failed,
			"notes":                  notes,
			"resolved_iam_not_found": resolvedIAMNotFound,
		},
	})
}
