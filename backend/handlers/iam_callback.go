package handlers

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type CallbackEvent struct {
	Action    string      `json:"action"`
	Timestamp string      `json:"timestamp"`
	Payload   interface{} `json:"payload"`
}

var (
	idempotentCache = sync.Map{}
	idempotentTTL   = 5 * time.Minute
)

func HandleIAMCallback(c *gin.Context) {
	// Parse body
	body, err := io.ReadAll(c.Request.Body)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "failed to read body"})
		return
	}

	// Verify HMAC signature
	secret := os.Getenv("IAM_CALLBACK_SECRET")
	if secret == "" {
		log.Println("[IAMCallback] IAM_CALLBACK_SECRET not configured")
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "callback not configured"})
		return
	}
	signature := c.GetHeader("X-IAM-Signature")
	eventID := c.GetHeader("X-IAM-Event-ID")
	if signature == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "missing signature"})
		return
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write(body)
	expected := "sha256=" + hex.EncodeToString(mac.Sum(nil))
	if !hmac.Equal([]byte(signature), []byte(expected)) {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "invalid signature"})
		return
	}

	// Idempotency check
	if eventID != "" {
		if _, loaded := idempotentCache.LoadOrStore(eventID, time.Now()); loaded {
			c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "already processed"})
			return
		}
		time.AfterFunc(idempotentTTL, func() { idempotentCache.Delete(eventID) })
	}

	// Parse event
	var event CallbackEvent
	if err := json.Unmarshal(body, &event); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "invalid event body"})
		return
	}

	payloadBytes, _ := json.Marshal(event.Payload)
	var payload map[string]interface{}
	json.Unmarshal(payloadBytes, &payload)

	switch event.Action {
	case "user.registered":
		handleUserRegistered(payload, c)
		evictIdempotentOnFailure(c, eventID)
		return
	case "user.org_bound":
		handleUserOrgBound(payload, c)
		evictIdempotentOnFailure(c, eventID)
		return
	case "user.activated":
		// #2228 P1：IAM 邮件邀请激活（/confirm → status=active）——完成本侧邀请绑定
		handleUserActivated(payload, c)
		evictIdempotentOnFailure(c, eventID)
		return
	case "user.account_merged":
		// #2445：IAM X→Y 合并完成——把本地员工身份表（site_members /
		// merchant_members / technician_profiles）从 X 迁到 Y。
		handleUserAccountMerged(payload, c)
		evictIdempotentOnFailure(c, eventID)
		return
	default:
		log.Printf("[IAMCallback] unknown action: %s (ignored)", event.Action)
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "unknown action, ignored"})
	}
}

// evictIdempotentOnFailure（#2228 审计修复）：处理以 5xx 结束时驱逐幂等标记。
// 否则 IAM 以同一 Event-ID 在 31s 退避窗口内重试（< 5min TTL）会被缓存吞成
// 200 "already processed" → 处理结果永久丢失（如 user.activated 的邀请绑定）。
// 仅 5xx（可重试失败）驱逐；确定性 4xx（输入非法）重试无意义，保留标记以
// 终止 IAM 重试循环（重试得到 200 already processed，无副作用）。
func evictIdempotentOnFailure(c *gin.Context, eventID string) {
	if eventID != "" && c.Writer.Status() >= http.StatusInternalServerError {
		idempotentCache.Delete(eventID)
	}
}

// handleUserActivated（#2228 P1）：受邀人经 IAM 邮件链接激活后，完成 tuneloop 侧：
//  1. 本地用户补建（预建未同步时的兜底）；
//  2. 该用户所有 pending 定向邀请的绑定（bindInvitee：组织关系 + 职能角色模板 #2032），
//     并标记邀请 accepted（激活即接受——邮件链路本人操作）。
//
// 失败返回 500 让 IAM 重试（bindInvitee/标记均幂等；失败路径同时驱逐幂等标记，
// 保证同 Event-ID 重试真正重新处理——#2228 审计修复）。
func handleUserActivated(payload map[string]interface{}, c *gin.Context) {
	userID, _ := payload["user_id"].(string) // IAM sub
	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "user_id is required"})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	var u models.User
	err := db.Where("iam_sub = ?", userID).First(&u).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		// #2228：tenant_id/org_id 为 uuid NOT NULL——顾客形态用零 UUID（#2078/#2090）
		newUser := models.User{
			IAMSub: userID, Role: "USER", Status: "active",
			TenantID: "00000000-0000-0000-0000-000000000000",
			OrgID:    "00000000-0000-0000-0000-000000000000",
		}
		if email, ok := payload["email"].(string); ok {
			newUser.Email = email
		}
		if name, ok := payload["name"].(string); ok {
			newUser.Name = name
		}
		if phone, ok := payload["phone"].(string); ok {
			newUser.Phone = phone
		}
		if e := db.Create(&newUser).Error; e != nil {
			log.Printf("[IAMCallback] failed to create local user for activated iam_sub=%s: %v", userID, e)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create user"})
			return
		}
		log.Printf("[IAMCallback] created local user for activated iam_sub=%s", userID)
		u = newUser
	} else if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load user"})
		return
	}

	// 匹配 pending 定向邀请（口径同 /user/invitations/pending）
	idents := []string{}
	for _, v := range []string{u.Phone, u.Email} {
		if strings.TrimSpace(v) != "" {
			idents = append(idents, v)
		}
	}
	q := db.Where("status = ? AND expires_at > ?", "pending", time.Now())
	if len(idents) > 0 {
		q = q.Where("invitee_user_id = ? OR (invitee_user_id IS NULL AND invitee_identifier IN ?)", u.ID, idents)
	} else {
		q = q.Where("invitee_user_id = ?", u.ID)
	}
	var invites []models.StaffInvite
	if err := q.Find(&invites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}

	bound := 0
	blocked := 0
	blockedCrossMerchant := 0
	for i := range invites {
		inv := &invites[i]
		if err := bindInvitee(db, inv, &u, inviteBindOpts{}); err != nil {
			log.Printf("[IAMCallback] bind invite %s for user %s failed: %v", inv.ID, u.ID, err)
			// #2849 D7/R8：网点级技师邀请 = 业务拒绝（400 + 40002，保持 pending、不写
			// site_members、不调 IAM）。混合批次不因首个命中中断其余邀请的绑定，
			// 全部处理完再按命中数返回（不静默吞错）。
			if errors.Is(err, services.ErrSiteScopeTechnician) {
				blocked++
				continue
			}
			// #3233 W3：跨商户身份 = **永久拒绝**（不是瞬时故障）：不返回 500，
			// 避免 IAM 无限重试；邀请保持 pending，审计由谓词写入。
			if errors.Is(err, ErrCrossMerchantIdentity) {
				blockedCrossMerchant++
				continue
			}
			// 返回 500 触发 IAM 重试（全链路幂等）；错误如实返回，不静默
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "bind failed: " + err.Error()})
			return
		}
		now := time.Now()
		db.Model(&models.StaffInvite{}).Where("id = ?", inv.ID).Updates(map[string]interface{}{
			"status":          "accepted",
			"accepted_by":     u.ID,
			"accepted_at":     now,
			"invitee_user_id": u.ID,
		})
		bound++
	}

	log.Printf("[IAMCallback] user.activated processed: iam_sub=%s local=%s bound_invites=%d blocked_site_tech=%d blocked_cross_merchant=%d", userID, u.ID, bound, blocked, blockedCrossMerchant)
	if blocked > 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"user_id":                 u.ID,
		"bound_invites":           bound,
		"blocked_cross_merchant":  blockedCrossMerchant,
		"cross_merchant_rejected": blockedCrossMerchant > 0,
	}})
}

// handleUserAccountMerged (#2445) mirrors an IAM X→Y merge into the local
// staff cache. Idempotent; returns 500 on transient DB errors so IAM retries.
func handleUserAccountMerged(payload map[string]interface{}, c *gin.Context) {
	from, _ := payload["from_user_id"].(string)
	to, _ := payload["to_user_id"].(string)
	if from == "" || to == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "from_user_id and to_user_id are required"})
		return
	}
	db := database.GetDB().WithContext(c.Request.Context())
	if err := syncMergedAccountLocal(db, from, to); err != nil {
		log.Printf("[IAMCallback] user.account_merged failed (from=%s to=%s): %v", from, to, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to migrate local staff data"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "merged local staff data"})
}

func handleUserRegistered(payload map[string]interface{}, c *gin.Context) {
	userID, _ := payload["user_id"].(string)
	email, _ := payload["email"].(string)
	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "user_id is required"})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	var existing models.User
	if err := db.Where("iam_sub = ?", userID).First(&existing).Error; err == nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "user already exists"})
		return
	}

	newUser := models.User{
		IAMSub: userID,
		Email:  email,
		Role:   "USER",
		Status: "active",
		// 同族修复（#2228）：tenant_id/org_id 为 uuid NOT NULL，零值 '' 会 22P02
		TenantID: "00000000-0000-0000-0000-000000000000",
		OrgID:    "00000000-0000-0000-0000-000000000000",
	}
	if name, ok := payload["name"].(string); ok {
		newUser.Name = name
	}
	if phone, ok := payload["phone"].(string); ok {
		newUser.Phone = phone
	}

	if err := db.Create(&newUser).Error; err != nil {
		log.Printf("[IAMCallback] failed to create user %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create user"})
		return
	}

	log.Printf("[IAMCallback] created local user for iam_sub=%s email=%s", userID, email)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "user created"})
}

func handleUserOrgBound(payload map[string]interface{}, c *gin.Context) {
	userID, _ := payload["user_id"].(string)
	orgID, _ := payload["org_id"].(string)
	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "user_id is required"})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	var existing models.User
	if err := db.Where("iam_sub = ?", userID).First(&existing).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found locally"})
		return
	}

	updates := map[string]interface{}{}
	if orgID != "" {
		updates["org_id"] = orgID
	}
	if role, ok := payload["role"].(string); ok {
		// #2626 D1/D2：本地 users.role / users.roles 只是 IAM 的派生镜像 ——
		// 组织角色（payload.role）+ 功能角色（payload.functional_roles[]）由
		// DeriveRoles 统一派生，禁止把 IAM 原文直接写进业务角色列。
		//
		// 说明（Round 1 audit #4）：beaconiam 目前唯一的 `user.org_bound` 派发
		// （internal/auth/handler.go）只发 {user_id,email,status}，不带 role /
		// functional_roles，因此本分支是**防御性/未来事件**路径，不是生产刷新点。
		// 生产可用的刷新路径 = `POST /api/iam/users/sync`（iam_proxy.go SyncUsers，
		// 同样走 DeriveRoles）。若 IAM 侧补齐 payload 字段，本分支立即生效。
		derived := services.DeriveRoles(orgLevelFromPayload(payload), role, stringSlicePayload(payload, "functional_roles"))
		updates["role"] = derived.Primary
		// #2647 R7：map Update 绕过 serializer → users.roles 显式 ?::jsonb；不得静默吞错。
		if err := setUserRolesMirror(updates, derived.All); err != nil {
			log.Printf("[IAMCallback] encode roles mirror failed iam_sub=%s: %v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to encode roles mirror: " + err.Error()})
			return
		}
	}
	if len(updates) > 0 {
		if err := db.Model(&existing).Updates(updates).Error; err != nil {
			log.Printf("[IAMCallback] update user mirror failed iam_sub=%s: %v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update user mirror: " + err.Error()})
			return
		}
	}

	log.Printf("[IAMCallback] updated org for iam_sub=%s org_id=%s", userID, orgID)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "org binding updated"})
}

// orgLevelFromPayload 从 IAM 回调 payload 读取组织级别（不同事件可能带 org_type/org_level）。
// 缺失时返回空串（DeriveRoles 会退化为「只看关系角色 / 功能角色」）。
func orgLevelFromPayload(payload map[string]interface{}) string {
	for _, key := range []string{"org_type", "org_level", "organization_type"} {
		if raw, ok := payload[key].(string); ok && strings.TrimSpace(raw) != "" {
			return services.NormalizeOrgLevel(raw)
		}
	}
	return ""
}

// stringSlicePayload 读取 []string / []interface{} 形态的字符串数组字段（#2626 functional_roles）。
func stringSlicePayload(payload map[string]interface{}, key string) []string {
	raw, ok := payload[key]
	if !ok || raw == nil {
		return nil
	}
	switch v := raw.(type) {
	case []string:
		return v
	case []interface{}:
		out := make([]string, 0, len(v))
		for _, item := range v {
			if s, ok := item.(string); ok {
				out = append(out, s)
			}
		}
		return out
	case string:
		if strings.TrimSpace(v) == "" {
			return nil
		}
		return strings.Split(v, ",")
	default:
		return nil
	}
}
