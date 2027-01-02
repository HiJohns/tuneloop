package handlers

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strconv"
	"strings"
	"time"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// registerForm mirrors the registration form persisted in
// registration_sessions.form_data. Kept parallel to PostRegister's request
// struct — the two-phase flow (#1663) runs side-by-side with the legacy
// register endpoint (which is untouched).
type registerForm struct {
	Nickname         string                 `json:"nickname"`
	Name             string                 `json:"name"`
	Phone            string                 `json:"phone"`
	Email            string                 `json:"email"`
	Ref              string                 `json:"ref"`
	Address          map[string]interface{} `json:"address"`
	IDPhotos         map[string]string      `json:"id_photos"`
	IdPhotoOtherType string                 `json:"id_photo_other_type"` // #3562: user-selected second-doc type
	IntroLetterURL   string                 `json:"intro_letter_url"`    // #3162: retired, accepted but ignored
}

// createIAMUserWithBind creates the IAM user and binds the WeChat identity
// (exchange_token preferred, wx_code fallback — mirroring PostRegister
// #1640/#1644). Returns the IAM user id and bound openid. Any WxBind failure
// surfaces as an error (red-line #1637: never swallow external API errors).
func createIAMUserWithBind(iamService *services.IAMService, form *registerForm, password, exchangeToken, wxCode string) (userID, openid string, err error) {
	userName := form.Phone
	iamClient := services.NewIAMClient()
	createReq := &services.CreateUserRequest{
		Username:       userName,
		Name:           form.Name,
		Phone:          form.Phone,
		Email:          form.Email,
		Password:       password,
		SkipActivation: true,
	}
	if form.Nickname != "" {
		n := form.Nickname
		createReq.Nickname = &n
	}
	createResp, createErr := iamClient.CreateUser(createReq)
	if createErr != nil {
		return "", "", fmt.Errorf("create IAM user: %w", createErr)
	}
	if createResp.UserID == "" {
		return "", "", fmt.Errorf("empty user_id returned from IAM CreateUser")
	}

	if exchangeToken != "" || wxCode != "" {
		bindResult, bindErr := iamService.WxBind(exchangeToken, wxCode, createResp.UserID)
		if bindErr != nil {
			// #1637 red-line fix: never swallow the bind failure. Unlike
			// PostRegister there is no purge here — the membership fee has
			// already been paid, the session is marked failed for manual
			// handling instead.
			return "", "", fmt.Errorf("wx-bind failed for user %s: %w", createResp.UserID, bindErr)
		}
		openid = bindResult.WxOpenid
	}
	return createResp.UserID, openid, nil
}

// activateReservedUser activates the init user reserved at session creation
// (#1682): UpdateUser(status → active) then WxBind via the session's
// exchange_token. Returns the IAM user id and bound openid. Any failure
// surfaces as an error (red-line #1637: never swallow external API errors).
func activateReservedUser(iamService *services.IAMService, session *models.RegistrationSession) (userID, openid string, err error) {
	userID = *session.IAMUserID
	iamClient := services.NewIAMClient()
	if err := iamClient.UpdateUser(userID, &services.UpdateUserRequest{
		Status:     "active",
		OperatorID: userID,
	}); err != nil {
		return "", "", fmt.Errorf("activate IAM user: %w", err)
	}

	if session.ExchangeToken != "" {
		bindResult, bindErr := iamService.WxBind(session.ExchangeToken, "", userID)
		if bindErr != nil {
			return "", "", fmt.Errorf("wx-bind failed for user %s: %w", userID, bindErr)
		}
		openid = bindResult.WxOpenid
	}

	// #2031 B（B1）: weapp 两阶段注册建户 = 顾客意图 → 授予 customer 零权限角色
	// （附着于根组织 member 关系；无组织创建；tid 保持空）。失败显式返回，
	// 不静默吞错（红线 #1637）。
	if err := iamClient.GrantCustomerRole(userID); err != nil {
		return "", "", fmt.Errorf("grant customer role for %s: %w", userID, err)
	}
	return userID, openid, nil
}

// syncLocalUserAndRewards mirrors PostRegister's local users cache sync
// (iam_sub, ref_code, registration gift points, referral bonus). Best-effort
// for the local cache; IAM remains the source of truth.
func syncLocalUserAndRewards(db *gorm.DB, iamUserID, tenantID, orgID, openid string, form *registerForm) *models.User {
	if tenantID == "" {
		tenantID = "00000000-0000-0000-0000-000000000000"
	}
	if orgID == "" {
		orgID = "00000000-0000-0000-0000-000000000000"
	}
	newUser := models.User{
		IAMSub:              iamUserID,
		TenantID:            tenantID,
		OrgID:               orgID,
		Username:            form.Phone,
		Name:                form.Name,
		Nickname:            form.Nickname,
		Phone:               form.Phone,
		Email:               form.Email,
		Role:                "USER",
		Status:              "active",
		IsProfileCompleted:  true,
		OnboardingCompleted: true,
	}
	if err := db.Create(&newUser).Error; err != nil {
		log.Printf("[register helper] failed to create local user for iam_sub %s: %v", iamUserID, err)
		return nil
	}

	grantRegistrationRewards(db, &newUser, form)
	// #3876: registration no longer auto-creates an independent second_doc batch;
	// photos stay as draft until the user explicitly submits identity review.
	return &newUser
}

// grantRegistrationRewards credits ref_code, registration gift points and
// the referral bonus on a local user (shared by the legacy create path and
// the #1688 reserved-user activation path).
// #2311: 注册完成时若已提交第二证件，幂等创建独立的 second_doc 复审批次。
// #3328：唯一索引已放宽为 (user_id, kind) WHERE status='pending'——每 (user_id, kind)
// 至多一个 pending，second_doc 与人脸批次互不阻塞（不延后创建）。
func ensureSecondDocBatch(db *gorm.DB, userID string) {
	// #3876: only verified-primary users with an uploaded unverified second
	// document may get a single pending second_doc session.
	var u models.User
	if err := db.Select("id, face_verified, id_photo_other, id_photo_other_verified").Where("id = ?", userID).First(&u).Error; err != nil {
		return
	}
	if !u.FaceVerified || u.IdPhotoOther == nil || strings.TrimSpace(*u.IdPhotoOther) == "" || u.IdPhotoOtherVerified {
		return
	}
	var n int64
	if err := db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending").
		Count(&n).Error; err != nil {
		log.Printf("[register helper] second_doc pending check failed for %s: %v", userID, err)
		return
	}
	if n > 0 {
		return
	}
	if err := db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Status: "pending", Kind: "second_doc",
		IncludesSecondDoc: true, SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error; err != nil {
		log.Printf("[register helper] create second_doc batch failed for %s: %v", userID, err)
	}
}

// findActiveReferrerByRefCode returns the live referrer holding refCode, or nil.
// #3590: models.User.DeletedAt is a plain *time.Time (not gorm.DeletedAt), so
// GORM does not add deleted_at IS NULL automatically; both registration paths
// must use this helper instead of inline ref_code queries.
func findActiveReferrerByRefCode(db *gorm.DB, refCode string) *models.User {
	if refCode == "" {
		return nil
	}
	var referrer models.User
	if err := db.Where("ref_code = ? AND deleted_at IS NULL AND status <> ?", refCode, "deleted").
		First(&referrer).Error; err == nil {
		return &referrer
	}
	return nil
}

func grantRegistrationRewards(db *gorm.DB, user *models.User, form *registerForm) {
	refCode := user.ID[:8]
	db.Model(user).Update("ref_code", refCode)

	// Membership registration gift points (#1533/#3402): single source helper.
	giftPoints := getMembershipGiftPoints(db)
	if giftPoints > 0 {
		giftPointsCents := models.FromYuan(giftPoints) // cents (1 点 = 1 分)
		// #1947 Sub-D / #1983: 建乐币批次（批次 SUM 为余额唯一真源）
		if _, berr := services.CreatePointsBatch(db, user.ID, services.PointBatchSourceSignup, "registration", giftPointsCents); berr != nil {
			log.Printf("[register helper] create signup points batch failed: %v", berr)
		}
		db.Create(&models.PointsTransaction{
			ID:          uuid.New().String(),
			UserID:      user.ID,
			TenantID:    user.TenantID,
			Type:        "registration",
			Amount:      giftPointsCents,
			Description: "会员注册赠点",
			CreatedAt:   time.Now(),
		})
	}

	// Referral (#1496/#1534): only when the ref param was provided.
	if form.Ref != "" && form.Ref != refCode {
		if referrer := findActiveReferrerByRefCode(db, form.Ref); referrer != nil {
			db.Create(&models.Referral{
				ReferrerID: referrer.ID,
				RefereeID:  user.ID,
				RefCode:    form.Ref,
				Status:     "registered",
			})
			if policy := services.GetGiftPolicyByLevel(db, levelIDOrZero(referrer.MembershipLevelID)); policy != nil && policy.ReferralRegPoints > 0 {
				regCents := models.FromYuan(policy.ReferralRegPoints)
				// #1947 Sub-D / #1983: 建推荐奖励批次（批次 SUM 为余额唯一真源）
				if _, berr := services.CreatePointsBatch(db, referrer.ID, services.PointBatchSourceReferral, "referral_reg", regCents); berr != nil {
					log.Printf("[register helper] create referral points batch failed: %v", berr)
				}
				db.Create(&models.PointsTransaction{
					ID:          uuid.New().String(),
					UserID:      referrer.ID,
					TenantID:    referrer.TenantID,
					Type:        "referral_reg",
					Amount:      regCents,
					Description: fmt.Sprintf("介绍新用户注册奖励 %s", user.Username),
					CreatedAt:   time.Now(),
				})
			}
		}
	}
}

// activateReservedLocalUser (#1688): the local users cache was reserved with
// status=init at session creation — activate it (status→active, bind openid)
// and grant the registration rewards. Best-effort cache; IAM is authoritative.
func activateReservedLocalUser(db *gorm.DB, session *models.RegistrationSession, openid string, form *registerForm) *models.User {
	if session.LocalUserID == nil {
		return nil
	}
	var user models.User
	if err := db.Where("id = ?", *session.LocalUserID).First(&user).Error; err != nil {
		log.Printf("[register helper] reserved local user %s not found: %v", *session.LocalUserID, err)
		return nil
	}
	updates := map[string]interface{}{
		"status":               "active",
		"onboarding_completed": true,
		"updated_at":           time.Now(),
	}
	// #3162: 介绍信/第二证件类型已退役 —— 注册完成不再写 intro_letter_url。
	db.Model(&user).Updates(updates)
	grantRegistrationRewards(db, &user, form)
	return &user
}

// #3313: 两阶段注册（profile-complete → 会员费支付 → 回调建户）表单里的收货地址
// 必须落 user_addresses。
//
// 会话创建时 address 已原样存进 registration_sessions.form_data，但此前没有任何
// 消费点 —— 地址只停留在 form_data，注册完成后「我的 → 收货地址」永远为空。
// 落库点在建户收敛点 completeRegistrationFromSession（支付回调与 rebind 共用），
// 因此地址与账户激活在同一事务内提交。

// registrationAddressSavepoint 隔离「选填地址」的写库失败：Postgres 事务内任一语句
// 失败都会 abort 整事务，若不回滚到 savepoint，已支付的建户/会话完成会被一起打回。
const registrationAddressSavepoint = "sp_registration_address"

// registrationAddressAuditAction 是地址落库失败的审计动作名（可离线追溯；红线：
// 禁止只 log.Printf 后无痕）。
const registrationAddressAuditAction = "registration_address_persist_failed"

// addressRequestFromRegisterForm 把 form_data.address 映射为 CreateAddress 使用的
// 同一写请求类型（字段口径复用 user_address.go，禁止第二份定义）。
//
// ok=false 表示未填或填得不完整：选填项，调用方静默跳过（不建行、不报错）。
// recipient_name/phone 不在 address 子对象里 —— 取表单姓名/手机号，空则回退本地缓存。
func addressRequestFromRegisterForm(form *registerForm, user *models.User) (addressWriteRequest, bool) {
	if form == nil || len(form.Address) == 0 {
		return addressWriteRequest{}, false
	}
	read := func(key string) string {
		if v, ok := form.Address[key].(string); ok {
			return strings.TrimSpace(v)
		}
		return ""
	}
	req := addressWriteRequest{
		RecipientName: strings.TrimSpace(form.Name),
		Phone:         strings.TrimSpace(form.Phone),
		Province:      read("province"),
		City:          read("city"),
		District:      read("district"),
		Detail:        read("detail"),
		PostalCode:    read("postal_code"),
	}
	if user != nil {
		if req.RecipientName == "" {
			req.RecipientName = strings.TrimSpace(user.Name)
		}
		if req.Phone == "" {
			req.Phone = strings.TrimSpace(user.Phone)
		}
	}
	// 必填口径 = CreateAddress 的同一谓词（recipient_name/phone/province/city/detail；
	// district 可空 —— 直辖市/特别行政区无区级，D2）。不完整就不建行。
	if firstBlankAddressField(req) != "" {
		return addressWriteRequest{}, false
	}
	return req, true
}

// persistRegistrationAddress 纯落库：未填 → 跳过，重复 → 跳过，其余错误上抛。
//
// 幂等谓词与 CreateAddress 的重复判定完全一致（user_id + recipient_name + phone +
// detail），命中即跳过，避免回调重放/建户前已有同一地址时产生重复行。
// is_default 仅当该用户当前没有任何地址时置 true（新用户首条地址即默认）。
func persistRegistrationAddress(tx *gorm.DB, user *models.User, form *registerForm, now time.Time) error {
	if user == nil {
		return nil
	}
	req, ok := addressRequestFromRegisterForm(form, user)
	if !ok {
		return nil
	}

	var existing models.UserAddress
	err := tx.Where("user_id = ? AND recipient_name = ? AND phone = ? AND detail = ?",
		user.ID, req.RecipientName, req.Phone, req.Detail).First(&existing).Error
	if err == nil {
		return nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return err
	}

	var count int64
	if err := tx.Model(&models.UserAddress{}).Where("user_id = ?", user.ID).Count(&count).Error; err != nil {
		return err
	}

	addr := models.UserAddress{
		ID:            uuid.New().String(),
		UserID:        user.ID,
		RecipientName: req.RecipientName,
		Phone:         req.Phone,
		Province:      req.Province,
		City:          req.City,
		District:      req.District,
		Detail:        req.Detail,
		PostalCode:    req.PostalCode,
		IsDefault:     count == 0,
		CreatedAt:     now,
		UpdatedAt:     now,
	}
	return tx.Create(&addr).Error
}

// persistRegistrationAddressBestEffort 是建户事务内的调用入口：地址是选填项，
// 写库失败不得阻断已支付的注册，但必须留痕（审计 + 日志）。
//
// SAVEPOINT 用 tx.Exec 而非 tx.SavePoint()：后者把错误累积到同一个 *gorm.DB 实例，
// 会污染后续 tx.Model(&session).Updates(...)（getInstance 复制 Error）。
// 只有真正处于事务块内才发 SAVEPOINT（非事务调用方是历史测试用法，Postgres 报
// 25P01）；探测不到事务即 isolated=false，退化为直接写并同样按失败留痕。
func persistRegistrationAddressBestEffort(tx *gorm.DB, user *models.User, form *registerForm, now time.Time) {
	if user == nil {
		return
	}
	isolated := false
	if tx.Statement != nil && tx.Statement.ConnPool != nil {
		if _, isTx := tx.Statement.ConnPool.(*sql.Tx); isTx {
			isolated = tx.Exec("SAVEPOINT "+registrationAddressSavepoint).Error == nil
		}
	}
	err := persistRegistrationAddress(tx, user, form, now)
	if err == nil {
		if isolated {
			if relErr := tx.Exec("RELEASE SAVEPOINT " + registrationAddressSavepoint).Error; relErr != nil {
				log.Printf("[register] release address savepoint failed user=%s: %v", user.ID, relErr)
			}
		}
		return
	}
	if isolated {
		if rbErr := tx.Exec("ROLLBACK TO SAVEPOINT " + registrationAddressSavepoint).Error; rbErr != nil {
			log.Printf("[register] rollback address savepoint failed user=%s: %v", user.ID, rbErr)
		}
	}
	log.Printf("[register] address persist failed user=%s: %v", user.ID, err)
	writeAuditLog(tx, user.TenantID, user.ID, registrationAddressAuditAction, "user", user.ID,
		map[string]interface{}{"error": err.Error(), "source": "registration_session"})
}

// getMembershipGiftPoints returns the membership registration gift points from
// system_settings.membership_gift_points (default 99). Single source for both
// registration crediting and GET /api/user/points/balance (#3402).
func getMembershipGiftPoints(db *gorm.DB) float64 {
	points := 99.0
	var giftSetting models.SystemSetting
	if err := db.Where("setting_key = ?", "membership_gift_points").First(&giftSetting).Error; err == nil {
		if v, perr := strconv.ParseFloat(giftSetting.SettingValue, 64); perr == nil {
			points = v
		}
	}
	return points
}

// getMembershipFee returns the membership registration fee from
// system_settings (default 99).
func getMembershipFee(db *gorm.DB) float64 {
	fee := 99.0
	var feeSetting models.SystemSetting
	if err := db.Where("setting_key = ?", "membership_fee").First(&feeSetting).Error; err == nil {
		if v, perr := strconv.ParseFloat(feeSetting.SettingValue, 64); perr == nil {
			fee = v
		}
	}
	return fee
}

// completeRegistrationFromSession runs the payment-callback side of the
// two-phase registration (#1663): the membership fee has been paid, so the
// account is created server-side from the session's form_data. Idempotent —
// a completed session is skipped (repeat callbacks only create once).
func completeRegistrationFromSession(tx *gorm.DB, record *models.OrderPaymentRecord, now time.Time) error {
	if record.SessionID == nil || *record.SessionID == "" {
		return fmt.Errorf("registration session id missing")
	}

	var session models.RegistrationSession
	if err := tx.Where("id = ?", *record.SessionID).First(&session).Error; err != nil {
		return fmt.Errorf("registration session not found: %w", err)
	}
	switch session.Status {
	case "completed":
		return nil // idempotent: repeat callback must not create a second account
	case "failed":
		return fmt.Errorf("registration session already failed: %s", session.Error)
	}

	var form registerForm
	if err := json.Unmarshal([]byte(session.FormData), &form); err != nil {
		return fmt.Errorf("invalid session form_data: %w", err)
	}

	// The wx.login code is long expired by callback time; the single-use
	// exchange_token minted at session creation is still valid.
	iamService := services.NewIAMService()
	var userID, openid string
	var err error
	if session.IAMUserID != nil {
		// New path (#1682): the account was reserved with status=init at
		// session creation — activate it (status → active) and bind WeChat.
		userID, openid, err = activateReservedUser(iamService, &session)
	} else {
		// Legacy path: pre-#1682 sessions have no reserved user — create now.
		password := "wx_" + uuid.NewString()[:20]
		userID, openid, err = createIAMUserWithBind(iamService, &form, password, session.ExchangeToken, "")
	}
	if err != nil {
		// Paid but account creation failed → keep a traceable record
		// for manual handling (red-line #1637: error surfaced).
		// #2308: WxBind 过期/合并类错误可重新授权恢复 → needs_rebind。
		status := "failed"
		if isWxRebindError(err) {
			status = "needs_rebind"
		}
		tx.Model(&session).Updates(map[string]interface{}{
			"status":     status,
			"error":      err.Error(),
			"updated_at": now,
		})
		return err
	}

	// Local users cache + registration gift points + referral bonus
	// (best-effort local cache; IAM is the source of truth).
	var localUser *models.User
	if session.LocalUserID != nil {
		// #1688: reserved at session creation — activate the existing cache
		// record (payment record already references this user_id).
		localUser = activateReservedLocalUser(tx, &session, openid, &form)
	} else {
		localUser = syncLocalUserAndRewards(tx, userID, "", "", openid, &form)
	}
	if localUser != nil {
		activateMembershipLevelForAmount(tx, localUser.ID, record.Amount.ToYuan())

		// Transfer ID photos from session form_data to the user record (#1787).
		// The form_data.id_photos is a map of side→storage_key populated by
		// the session-scoped upload endpoint (POST /auth/registration-sessions/:id/id-photo).
		if len(form.IDPhotos) > 0 {
			photoUpdates := map[string]interface{}{}
			for side, key := range form.IDPhotos {
				switch side {
				case "front":
					photoUpdates["id_photo_front"] = key
				case "back":
					photoUpdates["id_photo_back"] = key
				case "other":
					photoUpdates["id_photo_other"] = key
				}
			}
			// #3562: 用户自报的第二证件类型随第二证件照一起持久化；
			// 历史会话缺类型/非法类型保持 NULL（不阻塞已支付建户）。
			if form.IDPhotos["other"] != "" {
				if docType := strings.TrimSpace(form.IdPhotoOtherType); validSecondDocType(docType) {
					photoUpdates["id_photo_other_type"] = docType
				}
			}
			if len(photoUpdates) > 0 {
				tx.Model(&models.User{}).Where("id = ?", localUser.ID).Updates(photoUpdates)
			}
		}
		// #3876: no auto second_doc batch on registration completion.
		// #2435: 类型权威 = 用户自报 + 审核员修正；注册自报已在上方写入。
		// #3313: 表单里的收货地址落 user_addresses（选填项：失败不得阻断建户）。
		persistRegistrationAddressBestEffort(tx, localUser, &form, now)
	}

	return tx.Model(&session).Updates(map[string]interface{}{
		"status":       "completed",
		"completed_at": now,
		"updated_at":   now,
		"error":        "",
	}).Error
}

// StartInitReservationCleanupScheduler periodically releases stale init
// reservations (#1682): a registration session whose reserved user stayed in
// status=init for over initReservationTTL (24h) means the user never paid —
// purge the IAM user (frees email/phone) and fail the session so the form
// can be resubmitted.
const initReservationTTL = 24 * time.Hour

func StartInitReservationCleanupScheduler(db *gorm.DB) {
	go func() {
		ticker := time.NewTicker(1 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			cleanupStaleInitReservations(db)
		}
	}()
	log.Println("[InitReservationScheduler] started (1h interval)")
}

func cleanupStaleInitReservations(db *gorm.DB) {
	cutoff := time.Now().Add(-initReservationTTL)

	var sessions []models.RegistrationSession
	if err := db.Where("status IN ? AND created_at < ?", []string{"pending", "failed", "needs_rebind"}, cutoff).
		Find(&sessions).Error; err != nil {
		log.Printf("[InitReservationScheduler] query failed: %v", err)
		return
	}

	iamClient := services.NewIAMClient()
	for _, s := range sessions {
		// #2307: 已支付/支付中的会话不得清理（避免删除已付费账户）。
		var paid, pending int64
		if err := db.Model(&models.OrderPaymentRecord{}).Where("session_id = ? AND status = ?", s.ID, "paid").Count(&paid).Error; err != nil {
			log.Printf("[InitReservationScheduler] paid check failed for session %s: %v", s.ID, err)
			continue
		}
		if err := db.Model(&models.OrderPaymentRecord{}).Where("session_id = ? AND status = ?", s.ID, "pending").Count(&pending).Error; err != nil {
			log.Printf("[InitReservationScheduler] pending check failed for session %s: %v", s.ID, err)
			continue
		}
		if paid > 0 || pending > 0 {
			log.Printf("[InitReservationScheduler] skip paid/paying session=%s paid=%d pending=%d", s.ID, paid, pending)
			continue
		}
		// Release the reserved IAM user (init → purge). Best-effort: if IAM
		// already removed it, the purge is a no-op error we tolerate. Legacy
		// pre-#1682 sessions have no reserved user — just fail the session.
		if s.IAMUserID != nil {
			if err := iamClient.PurgeUser(*s.IAMUserID); err != nil {
				log.Printf("[InitReservationScheduler] purge failed for user %s: %v", *s.IAMUserID, err)
				continue
			}
			log.Printf("[InitReservationScheduler] released stale init reservation: session=%s user=%s", s.ID, *s.IAMUserID)
		}
		// #1688: drop the reserved local users cache alongside the IAM user.
		if s.LocalUserID != nil {
			if err := db.Where("id = ?", *s.LocalUserID).Delete(&models.User{}).Error; err != nil {
				log.Printf("[InitReservationScheduler] local cache delete failed for %s: %v", *s.LocalUserID, err)
			}
		}
		if err := db.Model(&s).Update("status", "failed").Error; err != nil {
			log.Printf("[InitReservationScheduler] fail session %s failed: %v", s.ID, err)
		}
	}
}

// activateMembershipLevelForAmount activates the highest membership level
// whose MinAmount <= paid amount (mirrors the legacy membership callback
// branch, #1532/#1575).
func activateMembershipLevelForAmount(db *gorm.DB, localUserID string, amount float64) {
	var levels []models.MembershipLevel
	db.Order("min_amount ASC").Find(&levels)
	newLevelID := 0
	for _, l := range levels {
		if models.FromYuan(amount) >= l.MinAmount {
			newLevelID = l.ID
		}
	}
	if newLevelID > 0 {
		if err := db.Model(&models.User{}).Where("id = ?", localUserID).
			Update("membership_level_id", newLevelID).Error; err != nil {
			log.Printf("[completeRegistration] membership level activate failed: %v", err)
		}
	}
}
