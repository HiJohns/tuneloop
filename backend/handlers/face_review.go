package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"sort"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// FaceReviewHandler (#1791 T3): 实名核身人工审核队列。
// 权限：平台员工/系统管理员（SysPermUserUpdate），非 org 隔离（全用户可见）。
type FaceReviewHandler struct{}

// platformDB returns a DB instance exempt from tenant query scoping.
// Face review is a platform-level feature that must see ALL users including
// customers with empty tenant_id (00000000-...). Without this, the global
// addTenantScope callback filters out zero-tenant users (bug #1812).
func (h *FaceReviewHandler) platformDB(c *gin.Context) *gorm.DB {
	ctx := context.WithValue(c.Request.Context(), database.TenantIDKey, "")
	return database.GetDB().WithContext(ctx)
}

const faceReviewEmptyMaterialRejectReason = "证件照缺失，审核申请已自动撤回"

// faceReviewValidMaterialSQL is the shared "pending batch has valid ID photo
// material" predicate (#3560). An empty/whitespace-only photo column or a
// missing user row counts as no material. second_doc needs id_photo_other;
// registration/identity/(empty/unknown) need front or back.
const faceReviewValidMaterialSQL = `((face_capture_batches.kind = ? AND BTRIM(COALESCE(u.id_photo_other, ''), E' \t\n\r\f\v') <> '')
 OR (face_capture_batches.kind IS DISTINCT FROM ? AND (BTRIM(COALESCE(u.id_photo_front, ''), E' \t\n\r\f\v') <> '' OR BTRIM(COALESCE(u.id_photo_back, ''), E' \t\n\r\f\v') <> '')))`

// faceReviewValidMaterialWhere restricts a face_capture_batches query to rows
// that still have valid photo material for their kind (#3560). Queue Count and
// Find share it so total and list stay consistent.
func faceReviewValidMaterialWhere(q *gorm.DB) *gorm.DB {
	return q.Where(
		"EXISTS (SELECT 1 FROM users u WHERE u.id = face_capture_batches.user_id AND "+faceReviewValidMaterialSQL+")",
		faceCaptureKindSecondDoc, faceCaptureKindSecondDoc,
	)
}

// #3562: second-document type enum shared by upload/registration/profile/review paths.
// student | teacher | work | other (历史中文值由展示端只读 fallback)。
const secondDocTypeRequiredMessage = "second_doc_type 必填且需为 student/teacher/work/other"

func validSecondDocType(t string) bool {
	switch t {
	case "student", "teacher", "work", "other":
		return true
	}
	return false
}

// #3828: 第二证件类型中文标签唯一来源（与前端 SECOND_DOC_LABELS 对齐）。
// known enum → 中文；空值/未知历史值 → 泛称回退，绝不输出内部英文码。
func secondDocTypeLabel(raw string) string {
	switch strings.TrimSpace(raw) {
	case "student":
		return "学生证"
	case "teacher":
		return "教职工证"
	case "work":
		return "工作证"
	case "other":
		return "其他证件"
	default:
		return "第二证件"
	}
}

// WithdrawEmptyPendingReviewBatches idempotently rejects legacy pending
// batches that no longer have valid ID photo material (#3560). It is called
// once at startup after BootstrapDatabase so pre-existing empty rows are
// cleaned up; Queue also filters them out as a read-side safety net.
func WithdrawEmptyPendingReviewBatches(db *gorm.DB) (int64, error) {
	res := db.Model(&models.FaceCaptureBatch{}).
		Where(
			"status = ? AND NOT EXISTS (SELECT 1 FROM users u WHERE u.id = face_capture_batches.user_id AND "+faceReviewValidMaterialSQL+")",
			"pending", faceCaptureKindSecondDoc, faceCaptureKindSecondDoc,
		).
		Updates(map[string]interface{}{
			"status":        "rejected",
			"reject_reason": faceReviewEmptyMaterialRejectReason,
		})
	if res.Error != nil {
		return 0, res.Error
	}
	return res.RowsAffected, nil
}

// withdrawPendingPhotoReviewBatches rejects pending review batches that match
// the deleted/cleared ID photo side (#3560). Deleting a second document
// withdraws pending second_doc batches; deleting a primary side withdraws all
// pending non-second_doc batches. Errors are returned to the caller so the
// surrounding transaction can roll back (never swallowed).
func withdrawPendingPhotoReviewBatches(tx *gorm.DB, userID, side string) error {
	q := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending")
	reason := faceReviewEmptyMaterialRejectReason
	if side == "other" {
		q = q.Where("kind = ?", faceCaptureKindSecondDoc)
		reason = secondDocDeletedRejectReason
	} else {
		q = q.Where(faceBatchKindPredicate, faceCaptureKindSecondDoc)
	}
	if err := q.Updates(map[string]interface{}{
		"status":        "rejected",
		"reject_reason": reason,
	}).Error; err != nil {
		return fmt.Errorf("withdraw pending photo review batches: %w", err)
	}
	return nil
}

// faceReviewItem 审核队列条目（含用户证件照三张 + 自拍素材 URL + 实名信息采集状态）。
type faceReviewItem struct {
	BatchID         string   `json:"batch_id"`
	UserID          string   `json:"user_id"`
	UserName        string   `json:"user_name"`
	IDPhotos        []string `json:"id_photos"`
	SelfieURLs      []string `json:"selfie_urls"`
	SubmittedAt     string   `json:"submitted_at"`
	Kind            string   `json:"kind"`                        // #1924: registration / second_doc
	HasSecondDoc    bool     `json:"has_second_doc"`              // #1924: 用户已提交第二证件
	OtherVerified   bool     `json:"id_photo_other_verified"`     // #1924: 第二证件认证态
	OtherType       string   `json:"id_photo_other_type"`         // #1924: 审核员指定类型（未定时为空）
	IntroLetterURL  string   `json:"intro_letter_url"`            // #2057 裁定3: 学生证介绍信（已传时返回可访问 URL）
	FaceVerified    bool     `json:"face_verified"`               // #1924: 身份证实名是否已认证
	IDInfoCollected bool     `json:"id_info_collected"`           // #1822: 实名信息已采录
	RealName        string   `json:"real_name,omitempty"`         // #1822: 已采录时展示姓名
	IDCardNoMasked  string   `json:"id_card_no_masked,omitempty"` // #1822: 身份证号后四位掩码
	IDCardExpire    string   `json:"id_card_expire,omitempty"`    // #1822: 已采录摘要（弹窗只读核对）
	IDCardAuthority string   `json:"id_card_authority,omitempty"` // #1822: 已采录摘要
	IDCardAddress   string   `json:"id_card_address,omitempty"`   // #1822: 已采录摘要
	// #3518: 仅 second_doc 队列条目返回用户最近一次核身/注册核身批次的
	// 自拍照片与视频（来源 batch_id/kind/提交时间）；无可取批次时缺省。
	LatestFaceCapture *latestFaceCapture `json:"latest_face_capture,omitempty"`
	// #3825: 第一证件（身份证正/反 + 实名核身）审核是否通过（deriveIdVerifyStatus == verified）。
	// 始终序列化（false 不省略），second_doc 等待态判定依赖该字段。
	FirstDocApproved bool `json:"first_doc_approved"`
	// #3825: 仅 kind=second_doc 且 id_photo_front 非空时返回身份证正面 URL，供审核比对；
	// 不返回反面或其他资料。
	IDFrontPhoto string `json:"id_front_photo,omitempty"`
	// #3876 merged review session fields.
	IncludesSecondDoc  bool   `json:"includes_second_doc"`
	SecondDocType      string `json:"second_doc_type"`
	SecondDocTypeLabel string `json:"second_doc_type_label"`
	ReviewTarget       string `json:"review_target"`
}

// latestFaceCapture is the latest non-second_doc/non-identity capture batch
// attached to a second_doc queue item (#3518).
type latestFaceCapture struct {
	BatchID     string   `json:"batch_id"`
	Kind        string   `json:"kind"`
	SubmittedAt string   `json:"submitted_at"`
	SelfieURLs  []string `json:"selfie_urls"`
}

// latestFaceCaptureBatch returns the user's most recent eligible face-capture
// batch excluding second_doc (#3162/#3314), legacy identity (#3836) and batches
// submitted at or before the most recent primary-ID invalidation (#3836).
func latestFaceCaptureBatch(db *gorm.DB, userID string) (*models.FaceCaptureBatch, error) {
	var batch models.FaceCaptureBatch
	if err := applyFaceBatchEligibility(
		db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", userID),
	).Order("submitted_at DESC").First(&batch).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			return nil, nil
		}
		return nil, err
	}
	return &batch, nil
}

// faceCaptureMediaAssets returns the media_assets bound to a face_capture batch.
func faceCaptureMediaAssets(db *gorm.DB, batchID string) ([]models.MediaAsset, error) {
	var assets []models.MediaAsset
	if err := db.Where("source_id = ? AND source_type = ?", batchID, "face_capture").
		Order("created_at ASC").Find(&assets).Error; err != nil {
		return nil, err
	}
	return assets, nil
}

func identityMediaKeyVariants(raw string) []string {
	trimmed := strings.TrimSpace(raw)
	normalized := services.NormalizeIdentityMediaKey(trimmed)
	seen := map[string]bool{}
	var out []string
	for _, v := range []string{trimmed, normalized, "/uploads/media/" + normalized, "uploads/media/" + normalized} {
		if v == "" || seen[v] {
			continue
		}
		seen[v] = true
		out = append(out, v)
	}
	return out
}

func mediaAssetSummary(asset models.MediaAsset) services.IdentityMediaPurgeSummary {
	sha := "unavailable"
	if asset.ContentSHA256 != nil && strings.TrimSpace(*asset.ContentSHA256) != "" {
		sha = strings.TrimSpace(*asset.ContentSHA256)
	}
	return services.IdentityMediaPurgeSummary{
		SourceType: asset.SourceType,
		FileType:   asset.FileType,
		SizeBytes:  asset.FileSize,
		SHA256:     sha,
		KeyRef:     services.IdentityMediaPurgeKeyRef(asset.StorageKey),
	}
}

// collectIdentityMediaPurgeItems builds the deterministic purge list for one
// completed review from the user columns and media_assets registry (#3827).
func collectIdentityMediaPurgeItems(db *gorm.DB, user models.User, batch models.FaceCaptureBatch) ([]services.IdentityMediaPurgeItem, []string, error) {
	items := map[string]services.IdentityMediaPurgeItem{}
	addAsset := func(asset models.MediaAsset) {
		key := services.NormalizeIdentityMediaKey(asset.StorageKey)
		if key == "" {
			return
		}
		sha := "unavailable"
		if asset.ContentSHA256 != nil && strings.TrimSpace(*asset.ContentSHA256) != "" {
			sha = strings.TrimSpace(*asset.ContentSHA256)
		}
		items[key] = services.IdentityMediaPurgeItem{
			Key:        key,
			SourceType: asset.SourceType,
			SourceID:   asset.SourceID,
			FileType:   asset.FileType,
			SizeBytes:  asset.FileSize,
			SHA256:     sha,
			KeyRef:     services.IdentityMediaPurgeKeyRef(key),
		}
	}
	addColumnKey := func(raw string) {
		key := services.NormalizeIdentityMediaKey(raw)
		if key == "" {
			return
		}
		if _, ok := items[key]; ok {
			return
		}
		items[key] = services.IdentityMediaPurgeItem{
			Key:        key,
			SourceType: services.SourceTypeIDPhoto,
			SourceID:   user.ID,
			FileType:   "image",
			SizeBytes:  0,
			SHA256:     "unavailable",
			KeyRef:     services.IdentityMediaPurgeKeyRef(key),
		}
	}

	var batchIDs []string
	if batch.Kind == faceCaptureKindSecondDoc {
		// #3825 D17: 第二证件审核完成时一并清理保留的身份证正面（id_photo_front）+ 第二证件照。
		for _, rawPtr := range []*string{user.IdPhotoOther, user.IdPhotoFront} {
			if rawPtr == nil || strings.TrimSpace(*rawPtr) == "" {
				continue
			}
			raw := strings.TrimSpace(*rawPtr)
			addColumnKey(raw)
			var assets []models.MediaAsset
			if err := db.Where("source_type = ? AND storage_key IN ?", services.SourceTypeIDPhoto, identityMediaKeyVariants(raw)).
				Find(&assets).Error; err != nil {
				return nil, nil, err
			}
			for _, a := range assets {
				addAsset(a)
			}
		}
	} else {
		for _, rawPtr := range []*string{user.IdPhotoFront, user.IdPhotoBack} {
			if rawPtr == nil || strings.TrimSpace(*rawPtr) == "" {
				continue
			}
			raw := strings.TrimSpace(*rawPtr)
			addColumnKey(raw)
			var assets []models.MediaAsset
			if err := db.Where("source_type = ? AND storage_key IN ?", services.SourceTypeIDPhoto, identityMediaKeyVariants(raw)).
				Find(&assets).Error; err != nil {
				return nil, nil, err
			}
			for _, a := range assets {
				addAsset(a)
			}
		}
		if err := db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", user.ID).
			Pluck("id", &batchIDs).Error; err != nil {
			return nil, nil, err
		}
		if len(batchIDs) > 0 {
			var assets []models.MediaAsset
			if err := db.Where("source_type = ? AND source_id IN ?", services.SourceTypeFaceCapture, batchIDs).
				Find(&assets).Error; err != nil {
				return nil, nil, err
			}
			for _, a := range assets {
				addAsset(a)
			}
		}
	}

	keys := make([]string, 0, len(items))
	for k := range items {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]services.IdentityMediaPurgeItem, 0, len(keys))
	for _, k := range keys {
		out = append(out, items[k])
	}
	return out, batchIDs, nil
}

func deleteMediaAssetsForPurge(db *gorm.DB, user models.User, batch models.FaceCaptureBatch, items []services.IdentityMediaPurgeItem, batchIDs []string) error {
	if len(batchIDs) > 0 {
		if err := db.Where("source_type = ? AND source_id IN ?", services.SourceTypeFaceCapture, batchIDs).
			Delete(&models.MediaAsset{}).Error; err != nil {
			return err
		}
	}
	idPhotoVariants := map[string]bool{}
	for _, item := range items {
		if item.SourceType != services.SourceTypeIDPhoto {
			continue
		}
		for _, v := range identityMediaKeyVariants(item.Key) {
			idPhotoVariants[v] = true
		}
	}
	// Also cover the user columns directly (legacy variants) even when asset metadata is missing.
	cols := []*string{user.IdPhotoFront, user.IdPhotoBack}
	if batch.Kind == faceCaptureKindSecondDoc {
		// #3825 D17: second_doc 完成清理第二证件照 + 保留的身份证正面（不触碰 back）。
		cols = []*string{user.IdPhotoOther, user.IdPhotoFront}
	}
	for _, col := range cols {
		if col == nil || strings.TrimSpace(*col) == "" {
			continue
		}
		for _, v := range identityMediaKeyVariants(*col) {
			idPhotoVariants[v] = true
		}
	}
	if len(idPhotoVariants) > 0 {
		variants := make([]string, 0, len(idPhotoVariants))
		for v := range idPhotoVariants {
			variants = append(variants, v)
		}
		if err := db.Where("source_type = ? AND storage_key IN ?", services.SourceTypeIDPhoto, variants).
			Delete(&models.MediaAsset{}).Error; err != nil {
			return err
		}
	}
	return nil
}

func createIdentityMediaPurgeTaskTx(tx *gorm.DB, batch models.FaceCaptureBatch, items []services.IdentityMediaPurgeItem, now time.Time) (*models.IdentityMediaPurgeTask, error) {
	payload, err := json.Marshal(items)
	if err != nil {
		return nil, fmt.Errorf("marshal purge payload: %w", err)
	}
	idempotencyKey := "batch:" + batch.ID
	task := models.IdentityMediaPurgeTask{
		ID:             uuid.New().String(),
		IdempotencyKey: idempotencyKey,
		UserID:         batch.UserID,
		BatchID:        batch.ID,
		Kind:           batch.Kind,
		Payload:        string(payload),
		Status:         services.IdentityMediaPurgeStatusPending,
		CreatedAt:      now,
		UpdatedAt:      now,
	}
	if err := tx.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "idempotency_key"}},
		DoNothing: true,
	}).Create(&task).Error; err != nil {
		return nil, fmt.Errorf("create purge task: %w", err)
	}
	var stored models.IdentityMediaPurgeTask
	if err := tx.Where("idempotency_key = ?", idempotencyKey).First(&stored).Error; err != nil {
		return nil, fmt.Errorf("load purge task: %w", err)
	}
	return &stored, nil
}

// maskIDCardNo（#2242）：证件号仅保留后四位（与队列展示同口径）。
func maskIDCardNo(cardNo string) string {
	if len(cardNo) > 4 {
		return "****" + cardNo[len(cardNo)-4:]
	}
	return cardNo
}

// trimmedDeref returns the trimmed string value of a nullable user field.
func trimmedDeref(p *string) string {
	if p == nil {
		return ""
	}
	return strings.TrimSpace(*p)
}

// userHasCompleteIDInfo 判断用户 5 项实名信息是否完整（#3519）：
// real_name / id_card_no / id_card_expire / id_card_authority / id_card_address
// TrimSpace 后均非空。仅姓名+证号（如自动核身 token 预写）或任何缺项 = 未采录，
// 必须由员工在人工审核弹窗按证件照补齐 5 项。
func userHasCompleteIDInfo(u *models.User) bool {
	if u == nil {
		return false
	}
	return trimmedDeref(u.RealName) != "" &&
		trimmedDeref(u.IdCardNo) != "" &&
		trimmedDeref(u.IdCardExpire) != "" &&
		trimmedDeref(u.IdCardAuthority) != "" &&
		trimmedDeref(u.IdCardAddress) != ""
}

// resolveSelfieURL 组装核身素材（自拍/证件照）访问 URL。
// #1993：统一经 MediaStorage.GetURL——OSS 模式下私有前缀（face_captures/）返回
// 签名 URL，本地模式返回 /uploads/media/<key>；防历史双前缀脏值 404（#1807）。
func resolveSelfieURL(ctx context.Context, key string) string {
	if key == "" {
		return ""
	}
	if strings.HasPrefix(key, "http://") || strings.HasPrefix(key, "https://") {
		return key
	}
	// 先归一化（兼容历史脏值 /uploads/media//uploads/media/...，#1807/#1814），
	// 再经 MediaStorage（OSS 私有前缀 → 签名 URL；本地 → 相对路径）。
	clean := normalizeMediaKey(key)
	url, err := services.NewMediaStorage().GetURL(ctx, clean)
	if err != nil || url == "" {
		return mediaURLPrefix + clean
	}
	return url
}

// Queue handles GET /admin/face-review/queue.
func (h *FaceReviewHandler) Queue(c *gin.Context) {
	db := h.platformDB(c)

	var batches []models.FaceCaptureBatch
	q := db.Model(&models.FaceCaptureBatch{}).Where("status = ?", "pending")
	// #3836: legacy kind=identity pending batches are not listed nor counted
	// (they are withdrawn at startup and never produced anymore).
	q = q.Where("kind IS DISTINCT FROM ?", IdentityReviewKind)
	// #3560: only pending batches that still have valid photo material for
	// their kind are listed/counted (empty legacy rows are hidden).
	q = faceReviewValidMaterialWhere(q)
	// #1813: optional user_id filter for single-user focus from user management detail.
	if uid := c.Query("user_id"); uid != "" {
		q = q.Where("user_id = ?", uid)
	}
	// #2163: 服务端分页 + total
	var total int64
	if err := q.Count(&total).Error; err != nil {
		log.Printf("[FaceReview] count failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count review queue"})
		return
	}
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	if err := q.Order("submitted_at ASC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&batches).Error; err != nil {
		log.Printf("[FaceReview] queue query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load review queue"})
		return
	}

	items := make([]faceReviewItem, 0, len(batches))
	for _, b := range batches {
		var user models.User
		if err := db.Select("id, name, id_photo_front, id_photo_back, id_photo_other, real_name, id_card_no, id_card_expire, id_card_authority, id_card_address, id_photo_other_verified, id_photo_other_type, intro_letter_url, face_verified").
			Where("id = ?", b.UserID).First(&user).Error; err != nil {
			continue // 用户不存在（可能已删除）跳过
		}
		includesSecond := b.Kind == faceCaptureKindSecondDoc || b.IncludesSecondDoc
		docType := trimmedDeref(user.IdPhotoOtherType)
		item := faceReviewItem{
			BatchID:            b.ID,
			UserID:             user.ID,
			UserName:           user.Name,
			SubmittedAt:        b.SubmittedAt.Format(time.RFC3339),
			Kind:               b.Kind,
			HasSecondDoc:       includesSecond || (user.IdPhotoOther != nil && *user.IdPhotoOther != ""),
			OtherVerified:      user.IdPhotoOtherVerified,
			FaceVerified:       user.FaceVerified,
			FirstDocApproved:   deriveIdVerifyStatus(db, &user) == IdVerifyStatusVerified,
			IncludesSecondDoc:  includesSecond,
			SecondDocType:      docType,
			SecondDocTypeLabel: secondDocTypeLabel(docType),
			ReviewTarget:       reviewTargetLabel(b, &user),
		}
		if b.Kind == faceCaptureKindSecondDoc && user.IdPhotoFront != nil && *user.IdPhotoFront != "" {
			item.IDFrontPhoto = resolveSelfieURL(c.Request.Context(), *user.IdPhotoFront)
		}
		if user.IdPhotoOtherType != nil {
			item.OtherType = *user.IdPhotoOtherType // #2057: 用户自报/审核指定类型
		}
		if user.IntroLetterURL != nil && *user.IntroLetterURL != "" {
			item.IntroLetterURL = resolveSelfieURL(c.Request.Context(), *user.IntroLetterURL) // #2057
		}
		// #1822/#3519: 实名信息采集状态（仅 5 项完整视为已采录，展示脱敏摘要）。
		if userHasCompleteIDInfo(&user) {
			item.IDInfoCollected = true
			if user.RealName != nil {
				item.RealName = *user.RealName
			}
			if user.IdCardNo != nil {
				item.IDCardNoMasked = maskIDCardNo(*user.IdCardNo)
			}
			if user.IdCardExpire != nil {
				item.IDCardExpire = *user.IdCardExpire
			}
			if user.IdCardAuthority != nil {
				item.IDCardAuthority = *user.IdCardAuthority
			}
			if user.IdCardAddress != nil {
				item.IDCardAddress = *user.IdCardAddress
			}
		}
		// #3876: merged session photos follow session contents: primary-only shows
		// front/back; merged session adds second-doc photo; second-only shows only other.
		if b.Kind == "second_doc" {
			if user.IdPhotoOther != nil && *user.IdPhotoOther != "" {
				item.IDPhotos = append(item.IDPhotos, resolveSelfieURL(c.Request.Context(), *user.IdPhotoOther))
			}
		} else {
			if user.IdPhotoFront != nil && *user.IdPhotoFront != "" {
				item.IDPhotos = append(item.IDPhotos, resolveSelfieURL(c.Request.Context(), *user.IdPhotoFront))
			}
			if user.IdPhotoBack != nil && *user.IdPhotoBack != "" {
				item.IDPhotos = append(item.IDPhotos, resolveSelfieURL(c.Request.Context(), *user.IdPhotoBack))
			}
			if includesSecond && user.IdPhotoOther != nil && *user.IdPhotoOther != "" {
				item.IDPhotos = append(item.IDPhotos, resolveSelfieURL(c.Request.Context(), *user.IdPhotoOther))
			}
		}
		// 自拍素材（media_assets source_id=batch_id，#1790 M5 关联键）。
		var assets []models.MediaAsset
		db.Where("source_id = ? AND source_type = ?", b.ID, "face_capture").
			Order("created_at ASC").Find(&assets)
		for _, a := range assets {
			item.SelfieURLs = append(item.SelfieURLs, resolveSelfieURL(c.Request.Context(), a.StorageKey))
		}
		// #3518: second_doc 条目附带最近核身/注册核身批次的自拍照片与视频。
		if b.Kind == faceCaptureKindSecondDoc {
			captureBatch, err := latestFaceCaptureBatch(db, b.UserID)
			if err != nil {
				log.Printf("[FaceReview] latest face capture batch query failed for user %s: %v", b.UserID, err)
			} else if captureBatch != nil {
				captureAssets, err := faceCaptureMediaAssets(db, captureBatch.ID)
				if err != nil {
					log.Printf("[FaceReview] latest face capture media query failed for batch %s: %v", captureBatch.ID, err)
				}
				urls := make([]string, 0, len(captureAssets))
				for _, a := range captureAssets {
					urls = append(urls, resolveSelfieURL(c.Request.Context(), a.StorageKey))
				}
				item.LatestFaceCapture = &latestFaceCapture{
					BatchID:     captureBatch.ID,
					Kind:        captureBatch.Kind,
					SubmittedAt: captureBatch.SubmittedAt.Format(time.RFC3339),
					SelfieURLs:  urls,
				}
			}
		}
		items = append(items, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": items, "total": total, "page": page, "page_size": pageSize},
	})
}

// UserBatches handles GET /admin/face-review/user/:userId.
// Returns ALL batches of one user (pending/approved/rejected history) with
// selfie material URLs — the user-detail dialog module 2 data source (#1810).
type faceReviewBatchItem struct {
	BatchID      string   `json:"batch_id"`
	Kind         string   `json:"kind"`
	Status       string   `json:"status"`
	RejectReason string   `json:"reject_reason,omitempty"`
	SelfieURLs   []string `json:"selfie_urls"`
	SubmittedAt  string   `json:"submitted_at"`
	ReviewedAt   string   `json:"reviewed_at,omitempty"`
}

func (h *FaceReviewHandler) UserBatches(c *gin.Context) {
	db := h.platformDB(c)
	userID := c.Param("userId")

	var user models.User
	if err := db.Select("id").Where("id = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	var batches []models.FaceCaptureBatch
	if err := db.Where("user_id = ?", userID).
		Order("submitted_at DESC").Find(&batches).Error; err != nil {
		log.Printf("[FaceReview] user batches query failed for %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load user batches"})
		return
	}

	items := make([]faceReviewBatchItem, 0, len(batches))
	for _, b := range batches {
		item := faceReviewBatchItem{
			BatchID:     b.ID,
			Kind:        b.Kind,
			Status:      b.Status,
			SubmittedAt: b.SubmittedAt.Format(time.RFC3339),
		}
		if b.RejectReason != nil {
			item.RejectReason = *b.RejectReason
		}
		if b.ReviewedAt != nil {
			item.ReviewedAt = b.ReviewedAt.Format(time.RFC3339)
		}
		var assets []models.MediaAsset
		db.Where("source_id = ? AND source_type = ?", b.ID, "face_capture").
			Order("created_at ASC").Find(&assets)
		for _, a := range assets {
			item.SelfieURLs = append(item.SelfieURLs, resolveSelfieURL(c.Request.Context(), a.StorageKey))
		}
		items = append(items, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": items, "total": len(items)},
	})
}

// Review handles POST /admin/face-review/:batchId (merged row-level confirm).
// It requires a session token from OpenSession and performs an atomic
// compare-and-set as the first write inside the transaction. Stale/expired
// tokens or changed materials return HTTP 409 / code 40904 with zero writes.
func (h *FaceReviewHandler) Review(c *gin.Context) {
	ctx := c.Request.Context()
	db := h.platformDB(c)
	operatorID := middleware.GetUserID(ctx)
	batchID := c.Param("batchId")

	type primaryInput struct {
		Decision        string `json:"decision"`
		RealName        string `json:"real_name"`
		IdCardNo        string `json:"id_card_no"`
		IdCardExpire    string `json:"id_card_expire"`
		IdCardAuthority string `json:"id_card_authority"`
		IdCardAddress   string `json:"id_card_address"`
		RejectCode      string `json:"reject_code"`
		Reason          string `json:"reason"`
	}
	type secondInput struct {
		Decision   string `json:"decision"`
		RejectCode string `json:"reject_code"`
		Reason     string `json:"reason"`
	}
	var req struct {
		SessionToken string       `json:"session_token"`
		Primary      primaryInput `json:"primary"`
		SecondDoc    *secondInput `json:"second_doc"`
		NameMatches  bool         `json:"name_matches_id_card"`
		// #3562 legacy field accepted and ignored.
		SecondDocType string `json:"second_doc_type"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if strings.TrimSpace(req.SessionToken) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先打开审核会话（缺少 session_token）"})
		return
	}
	if req.Primary.Decision != "" && req.Primary.Decision != "accepted" && req.Primary.Decision != "rejected" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "身份证行决策必须为接受或拒绝"})
		return
	}
	if req.SecondDoc != nil && req.SecondDoc.Decision != "" {
		switch req.SecondDoc.Decision {
		case "accepted", "rejected", "retained":
		default:
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "第二证件行决策必须为 accepted/rejected/retained"})
			return
		}
	}
	// Input-shape validation for primary rejection runs before any DB read/CAS
	// so binding/business errors stay deterministic and zero-write.
	if req.Primary.Decision == "rejected" {
		rc := strings.TrimSpace(req.Primary.RejectCode)
		if !validRejectCode(rc) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": rejectCodeRequiredMessage})
			return
		}
		if rc == "other" && strings.TrimSpace(req.Primary.Reason) == "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "reason is required for reject"})
			return
		}
	}

	now := time.Now().UTC()
	tokenHash := hashReviewSessionToken(req.SessionToken)

	var meta models.FaceCaptureBatch
	if err := db.Select("id, user_id").Where("id = ?", batchID).First(&meta).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "批次不存在或已完成审核"})
		return
	}

	tx := db.Begin()
	// CAS must be the first write in the transaction: conditional update only
	// succeeds (RowsAffected == 1) when the session token matches and is unexpired.
	cas := tx.Model(&models.FaceCaptureBatch{}).
		Where("id = ? AND user_id = ? AND status = ? AND review_session_token_hash = ? AND review_session_expires_at IS NOT NULL AND review_session_expires_at > ?",
			batchID, meta.UserID, "pending", tokenHash, now).
		Updates(map[string]interface{}{
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
		})
	if cas.Error != nil {
		tx.Rollback()
		log.Printf("[FaceReview] CAS update failed for batch %s: %v", batchID, cas.Error)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核会话校验失败，请稍后重试"})
		return
	}
	if cas.RowsAffected != 1 {
		tx.Rollback()
		c.JSON(http.StatusConflict, gin.H{
			"code":    reviewSessionStaleBusinessCode,
			"message": reviewSessionStaleMessage,
			"data":    gin.H{"reasons": []string{"review_session_stale"}},
		})
		return
	}

	var batch models.FaceCaptureBatch
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ?", batchID).First(&batch).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
			"data": gin.H{"reasons": []string{"review_session_stale"}}})
		return
	}
	if batch.Kind == IdentityReviewKind {
		tx.Rollback()
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核"})
		return
	}
	var targetUser models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ?", batch.UserID).First(&targetUser).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
			"data": gin.H{"reasons": []string{"review_session_stale"}}})
		return
	}

	kindSecondOnly := batch.Kind == faceCaptureKindSecondDoc
	includesSecond := kindSecondOnly || batch.IncludesSecondDoc
	primaryDecision := strings.TrimSpace(req.Primary.Decision)
	secondDecision := ""
	if includesSecond && req.SecondDoc != nil {
		secondDecision = strings.TrimSpace(req.SecondDoc.Decision)
	}
	if kindSecondOnly {
		primaryDecision = ""
		if secondDecision == "" {
			secondDecision = req.Primary.Decision // tolerate clients that reuse primary for single row
		}
		if secondDecision != "accepted" && secondDecision != "rejected" {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "包含第二证件的会话必须选择第二证件行接受或拒绝"})
			return
		}
	} else {
		if primaryDecision != "accepted" && primaryDecision != "rejected" {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择身份证行接受或拒绝"})
			return
		}
		if includesSecond {
			switch secondDecision {
			case "accepted", "rejected", "retained":
			default:
				tx.Rollback()
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "本次会话包含第二证件，必须明确第二证件行决策"})
				return
			}
			if primaryDecision == "accepted" && secondDecision == "retained" {
				tx.Rollback()
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅当身份证行拒绝时，第二证件行才可选择保留"})
				return
			}
			if primaryDecision == "rejected" && secondDecision == "accepted" {
				tx.Rollback()
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅当身份证行接受时，第二证件行才可选择接受"})
				return
			}
		} else if req.SecondDoc != nil && req.SecondDoc.Decision != "" {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "本次会话不包含第二证件，无法审核第二证件行"})
			return
		}
	}

	// Session material/current-state validation (after CAS, rollback & zero writes on failure).
	if kindSecondOnly {
		if targetUser.IdPhotoOther == nil || strings.TrimSpace(*targetUser.IdPhotoOther) == "" {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
				"data": gin.H{"reasons": []string{"review_session_stale"}}})
			return
		}
		if deriveIdVerifyStatus(tx, &targetUser) != IdVerifyStatusVerified {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": 40902, "message": "请先完成身份证照审核后再审核第二证件",
				"data": gin.H{"reasons": []string{"first_doc_not_approved"}}})
			return
		}
	} else {
		frontPresent := targetUser.IdPhotoFront != nil && strings.TrimSpace(*targetUser.IdPhotoFront) != ""
		backPresent := targetUser.IdPhotoBack != nil && strings.TrimSpace(*targetUser.IdPhotoBack) != ""
		if !frontPresent && !backPresent {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
				"data": gin.H{"reasons": []string{"review_session_stale"}}})
			return
		}
		if includesSecond && (targetUser.IdPhotoOther == nil || strings.TrimSpace(*targetUser.IdPhotoOther) == "") {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
				"data": gin.H{"reasons": []string{"review_session_stale"}}})
			return
		}
	}

	// #3836 (preserved): approve guard for primary identity batches — legacy
	// identity batches and pre-invalidation/no-media face batches are blocked.
	if primaryDecision == "accepted" && !kindSecondOnly {
		if batch.Kind == IdentityReviewKind {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核"})
			return
		}
		invalidatedAt, _, invalidated, ierr := latestIdentityInvalidationStrict(tx, batch.UserID)
		if ierr != nil {
			tx.Rollback()
			log.Printf("[FaceReview] identity invalidation lookup failed for %s: %v", batch.UserID, ierr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核校验失败，请稍后重试"})
			return
		}
		if invalidated {
			if !batch.SubmittedAt.After(invalidatedAt) {
				tx.Rollback()
				c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "证件已变更，该批次人脸素材已失效，请重新采集人脸后审核"})
				return
			}
			var assetCount int64
			if err := tx.Model(&models.MediaAsset{}).
				Where("source_id = ? AND source_type = ?", batch.ID, services.SourceTypeFaceCapture).
				Count(&assetCount).Error; err != nil {
				tx.Rollback()
				log.Printf("[FaceReview] media asset count failed for batch %s: %v", batch.ID, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核校验失败，请稍后重试"})
				return
			}
			if assetCount == 0 {
				tx.Rollback()
				c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "未找到本次证件变更后新采集的人脸素材，禁止通过实名审核"})
				return
			}
		}
	}

	// Row-level decision validation (after CAS; rollback & zero writes on failure).
	collected := userHasCompleteIDInfo(&targetUser)
	primaryRejectCode, primaryRejectReason, primaryRejectText := "", "", ""
	if primaryDecision == "accepted" {
		if !collected && (strings.TrimSpace(req.Primary.RealName) == "" || strings.TrimSpace(req.Primary.IdCardNo) == "" ||
			strings.TrimSpace(req.Primary.IdCardExpire) == "" || strings.TrimSpace(req.Primary.IdCardAuthority) == "" ||
			strings.TrimSpace(req.Primary.IdCardAddress) == "") {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "real_name, id_card_no, id_card_expire, id_card_authority and id_card_address are required for approve (user has no existing ID info)"})
			return
		}
		if !req.NameMatches {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": nameMatchesRequiredMessage})
			return
		}
	}
	if primaryDecision == "rejected" {
		primaryRejectCode = strings.TrimSpace(req.Primary.RejectCode)
		primaryRejectReason = strings.TrimSpace(req.Primary.Reason)
		if !validRejectCode(primaryRejectCode) {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": rejectCodeRequiredMessage})
			return
		}
		if primaryRejectCode == "other" && primaryRejectReason == "" {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "reason is required for reject"})
			return
		}
		primaryRejectText = rejectReasonTextForKind("registration", "", primaryRejectCode, primaryRejectReason)
	}
	docType := trimmedDeref(targetUser.IdPhotoOtherType)
	secondRejectCode, secondRejectReason, secondRejectText := "", "", ""
	if includesSecond && secondDecision == "rejected" {
		if req.SecondDoc == nil {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "拒绝第二证件时必须选择驳回理由"})
			return
		}
		secondRejectCode = strings.TrimSpace(req.SecondDoc.RejectCode)
		secondRejectReason = strings.TrimSpace(req.SecondDoc.Reason)
		if !validRejectCode(secondRejectCode) {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": rejectCodeRequiredMessage})
			return
		}
		if secondRejectCode == "other" && secondRejectReason == "" {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "reason is required for reject"})
			return
		}
		secondRejectText = rejectReasonTextForKind(faceCaptureKindSecondDoc, docType, secondRejectCode, secondRejectReason)
	}

	// Operator display name for audit/reviewed_by.
	operatorName := operatorID
	var opUser models.User
	if err := db.Select("name").Where("iam_sub = ?", operatorID).First(&opUser).Error; err == nil && opUser.Name != "" {
		operatorName = opUser.Name
	}

	// Collect media to purge before clearing user columns (same tx).
	var purgeItems []services.IdentityMediaPurgeItem
	var purgeBatchIDs []string
	var err error
	if kindSecondOnly {
		purgeItems, purgeBatchIDs, err = collectIdentityMediaPurgeItems(tx, targetUser, batch)
	} else {
		purgeItems, purgeBatchIDs, err = collectIdentityMediaPurgeItems(tx, targetUser, batch)
		if includesSecond && secondDecision != "retained" && secondDecision != "" {
			otherItems, _, oerr := collectSecondDocPurgeItems(tx, targetUser, false)
			if oerr != nil {
				err = oerr
			} else {
				purgeItems = mergePurgeItems(purgeItems, otherItems)
			}
		}
	}
	if err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] collect identity media purge items failed for batch %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "身份媒体清理准备失败，请稍后重试"})
		return
	}

	// Build user updates and batch result columns.
	userUpdates := map[string]interface{}{"updated_at": now}
	batchUpdates := map[string]interface{}{
		"reviewed_by":               operatorName,
		"reviewed_at":               now,
		"review_session_token_hash": nil,
		"review_session_expires_at": nil,
		"includes_second_doc":       includesSecond,
	}
	var action string
	primaryResult, secondResult := primaryDecision, secondDecision
	if kindSecondOnly {
		primaryResult = ""
		if secondDecision == "accepted" {
			userUpdates["id_photo_other_verified"] = true
			userUpdates["id_photo_other"] = ""
			userUpdates["id_photo_front"] = ""
			batchUpdates["status"] = "approved"
			batchUpdates["second_doc_decision"] = "accepted"
			batchUpdates["second_doc_reject_code"] = nil
			batchUpdates["second_doc_reject_reason"] = nil
			batchUpdates["reject_reason"] = nil
			action = "face_review_approve"
		} else {
			userUpdates["id_photo_other_verified"] = false
			userUpdates["id_photo_other"] = ""
			userUpdates["id_photo_front"] = ""
			batchUpdates["status"] = "rejected"
			batchUpdates["reject_reason"] = secondRejectText
			batchUpdates["second_doc_decision"] = "rejected"
			batchUpdates["second_doc_reject_code"] = secondRejectCode
			batchUpdates["second_doc_reject_reason"] = secondRejectText
			action = "face_review_reject"
		}
	} else if primaryDecision == "accepted" {
		userUpdates["face_verified"] = true
		userUpdates["face_verify_method"] = "manual"
		userUpdates["face_verified_at"] = now
		userUpdates["id_photo_front"] = ""
		userUpdates["id_photo_back"] = ""
		if !collected {
			userUpdates["real_name"] = strings.TrimSpace(req.Primary.RealName)
			userUpdates["id_card_no"] = strings.TrimSpace(req.Primary.IdCardNo)
			userUpdates["id_card_expire"] = strings.TrimSpace(req.Primary.IdCardExpire)
			userUpdates["id_card_authority"] = strings.TrimSpace(req.Primary.IdCardAuthority)
			userUpdates["id_card_address"] = strings.TrimSpace(req.Primary.IdCardAddress)
		}
		batchUpdates["status"] = "approved"
		batchUpdates["primary_decision"] = "accepted"
		batchUpdates["primary_reject_code"] = nil
		batchUpdates["primary_reject_reason"] = nil
		batchUpdates["reject_reason"] = nil
		if includesSecond {
			if secondDecision == "accepted" {
				userUpdates["id_photo_other_verified"] = true
				userUpdates["id_photo_other"] = ""
				batchUpdates["second_doc_decision"] = "accepted"
				batchUpdates["second_doc_reject_code"] = nil
				batchUpdates["second_doc_reject_reason"] = nil
			} else { // rejected (retained invalid when primary accepted)
				userUpdates["id_photo_other_verified"] = false
				userUpdates["id_photo_other"] = ""
				batchUpdates["second_doc_decision"] = "rejected"
				batchUpdates["second_doc_reject_code"] = secondRejectCode
				batchUpdates["second_doc_reject_reason"] = secondRejectText
			}
		} else {
			batchUpdates["second_doc_decision"] = nil
		}
		action = "face_review_approve"
	} else { // primary rejected
		userUpdates["face_verified"] = false
		userUpdates["face_verify_method"] = nil
		userUpdates["face_verified_at"] = nil
		userUpdates["id_photo_front"] = ""
		userUpdates["id_photo_back"] = ""
		// Primary invalidation always revokes second-certificate verification.
		userUpdates["id_photo_other_verified"] = false
		if includesSecond {
			if secondDecision == "rejected" {
				userUpdates["id_photo_other"] = ""
				batchUpdates["second_doc_decision"] = "rejected"
				batchUpdates["second_doc_reject_code"] = secondRejectCode
				batchUpdates["second_doc_reject_reason"] = secondRejectText
			} else { // retained: keep photo/type unverified
				batchUpdates["second_doc_decision"] = "retained"
				batchUpdates["second_doc_reject_code"] = nil
				batchUpdates["second_doc_reject_reason"] = nil
			}
		}
		batchUpdates["status"] = "rejected"
		batchUpdates["reject_reason"] = primaryRejectText
		batchUpdates["primary_decision"] = "rejected"
		batchUpdates["primary_reject_code"] = primaryRejectCode
		batchUpdates["primary_reject_reason"] = primaryRejectText
		action = "face_review_reject"
	}

	if err := tx.Model(&models.User{}).Where("id = ?", batch.UserID).Updates(userUpdates).Error; err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] user update failed for %s: %v", batch.UserID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核结果保存失败，请刷新后重试"})
		return
	}
	if err := tx.Model(&models.FaceCaptureBatch{}).Where("id = ?", batch.ID).Updates(batchUpdates).Error; err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] batch update failed for %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核结果保存失败，请刷新后重试"})
		return
	}

	if err := deleteMediaAssetsForPurge(tx, targetUser, batch, purgeItems, purgeBatchIDs); err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] delete media assets for purge failed for batch %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "清理身份媒体登记失败，请稍后重试"})
		return
	}
	purgeTask, err := createIdentityMediaPurgeTaskTx(tx, batch, purgeItems, now)
	if err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] create purge task failed for batch %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "身份媒体清理任务创建失败，请稍后重试"})
		return
	}

	// Audit snapshot (safe summaries, no raw keys).
	snapshot := map[string]interface{}{
		"method":              "manual",
		"batch_id":            batch.ID,
		"kind":                batch.Kind,
		"includes_second_doc": includesSecond,
		"primary_decision":    primaryResult,
		"second_doc_decision": secondResult,
	}
	name, idNo, expire, authority, addr := "", "", "", "", ""
	if primaryDecision == "accepted" && !collected {
		name, idNo, expire, authority, addr = req.Primary.RealName, req.Primary.IdCardNo,
			req.Primary.IdCardExpire, req.Primary.IdCardAuthority, req.Primary.IdCardAddress
	} else {
		name, idNo, expire, authority, addr = trimmedDeref(targetUser.RealName), trimmedDeref(targetUser.IdCardNo),
			trimmedDeref(targetUser.IdCardExpire), trimmedDeref(targetUser.IdCardAuthority), trimmedDeref(targetUser.IdCardAddress)
	}
	if name != "" {
		snapshot["real_name"] = name
	}
	if idNo != "" {
		snapshot["id_card_no_masked"] = maskIDCardNo(idNo)
	}
	if expire != "" {
		snapshot["id_card_expire"] = expire
	}
	if authority != "" {
		snapshot["id_card_authority"] = authority
	}
	if addr != "" {
		snapshot["id_card_address"] = addr
	}
	if docType != "" {
		snapshot["second_doc_type"] = docType
	}
	if primaryRejectCode != "" {
		snapshot["primary_reject_code"] = primaryRejectCode
		snapshot["primary_reject_reason"] = primaryRejectText
	}
	if secondRejectCode != "" {
		snapshot["second_doc_reject_code"] = secondRejectCode
		snapshot["second_doc_reject_reason"] = secondRejectText
	}
	snapshotMedia := make([]services.IdentityMediaPurgeSummary, 0, len(purgeItems))
	for _, item := range purgeItems {
		snapshotMedia = append(snapshotMedia, item.PurgeSummary())
	}
	snapshot["media_purge"] = map[string]interface{}{
		"policy":     "delete_after_review",
		"grace_days": 0,
		"media":      snapshotMedia,
	}
	if kindSecondOnly {
		if captureBatch, lerr := latestFaceCaptureBatch(tx, batch.UserID); lerr != nil {
			log.Printf("[FaceReview] snapshot latest face capture query failed for user %s: %v", batch.UserID, lerr)
		} else if captureBatch != nil {
			snapshot["latest_face_capture_batch_id"] = captureBatch.ID
			if captureAssets, aerr := faceCaptureMediaAssets(tx, captureBatch.ID); aerr != nil {
				log.Printf("[FaceReview] snapshot latest face capture media query failed for batch %s: %v", captureBatch.ID, aerr)
			} else {
				captureMedia := make([]services.IdentityMediaPurgeSummary, 0, len(captureAssets))
				for _, asset := range captureAssets {
					captureMedia = append(captureMedia, mediaAssetSummary(asset))
				}
				snapshot["latest_face_capture_media"] = map[string]interface{}{
					"retained": true,
					"media":    captureMedia,
				}
			}
		}
	}
	if action == "face_review_approve" {
		snapshot["result"] = "approved"
	} else {
		snapshot["result"] = "rejected"
	}
	if primaryDecision == "accepted" {
		snapshot["name_checked"] = true
		snapshot["name_checked_at"] = now.Format(time.RFC3339)
		snapshot["name_consistency"] = "matched"
	}
	if primaryDecision == "rejected" {
		snapshot["reject_reason"] = primaryRejectText
		snapshot["reject_code"] = primaryRejectCode
		if note := strings.TrimSpace(req.Primary.Reason); note != "" {
			snapshot["reject_note"] = note
		}
	} else if kindSecondOnly && secondDecision == "rejected" {
		snapshot["reject_reason"] = secondRejectText
		snapshot["reject_code"] = secondRejectCode
		if req.SecondDoc != nil {
			if note := strings.TrimSpace(req.SecondDoc.Reason); note != "" {
				snapshot["reject_note"] = note
			}
		}
	}
	detailsJSON, _ := json.Marshal(snapshot)
	detailStr := string(detailsJSON)
	if err := tx.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     "00000000-0000-0000-0000-000000000000",
		UserID:       operatorID,
		Action:       action,
		ResourceType: "user",
		ResourceID:   batch.UserID,
		Details:      &detailStr,
		CreatedAt:    now,
	}).Error; err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] audit log write failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核结果保存失败，请刷新后重试"})
		return
	}

	if err := tx.Commit().Error; err != nil {
		log.Printf("[FaceReview] commit failed for batch %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核结果保存失败，请刷新后重试"})
		return
	}
	if err := services.PurgeIdentityMediaByTask(purgeTask.ID); err != nil {
		log.Printf("[FaceReview] identity media purge deferred task=%s: %v", purgeTask.ID, err)
	}

	// Customer notifications after commit (row-level, id_verify).
	secondLabel := secondDocTypeLabel(docType)
	if kindSecondOnly {
		if secondDecision == "accepted" {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondLabel+"认证已通过",
				"您的"+secondLabel+"已审核通过", targetUser.ID, "user")
		} else {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondLabel+"审核未通过，请重新提交",
				"您的"+secondLabel+"审核未通过，请重新提交。原因："+secondRejectText, targetUser.ID, "user")
		}
	} else {
		if primaryDecision == "accepted" {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "实名认证已通过",
				"您的人脸核身已审核通过，实名认证已完成", targetUser.ID, "user")
		} else {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "实名认证未通过，请重新采集",
				"您的人脸核身审核未通过，请重新采集。原因："+primaryRejectText, targetUser.ID, "user")
		}
		if includesSecond {
			if secondDecision == "accepted" {
				services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondLabel+"认证已通过",
					"您的"+secondLabel+"已审核通过", targetUser.ID, "user")
			} else if secondDecision == "rejected" {
				services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondLabel+"审核未通过，请重新提交",
					"您的"+secondLabel+"审核未通过，请重新提交。原因："+secondRejectText, targetUser.ID, "user")
			}
		}
	}

	statusResult := "approved"
	if action == "face_review_reject" {
		statusResult = "rejected"
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"status": statusResult},
	})
}

// #3162: 第二证件类型（原 #1924 审核员指定）已退役 —— 校核函数随写入路径一并删除，
// 避免留下无调用方的死代码。

// #3298: 人工审核的请求校验文案（前后端/文档共用同一措辞，避免口径漂移）。
const (
	nameMatchesRequiredMessage = "name_matches_id_card must be true (reviewer must confirm real_name matches the ID card)"
	rejectCodeRequiredMessage  = "reject_code is required for reject and must be one of name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other"
)

// #3298: 结构化驳回类型的唯一判定。前端选项集必须与此逐字一致（R6 码表一致性断言）。
func validRejectCode(code string) bool {
	switch code {
	case "name_mismatch", "id_photo_unclear", "selfie_mismatch", "id_expired", "other":
		return true
	}
	return false
}

// #3298: rejectCodeText 返回（标签, 顾客可见指引）——顾客提示的唯一文案源。
func rejectCodeText(code string) (string, string) {
	switch code {
	case "name_mismatch":
		return "姓名与身份证不一致", "请重新上传本人身份证照片；如证件信息有误，请联系平台客服更正姓名"
	case "id_photo_unclear":
		return "身份证照片不清晰或不完整", "请重新上传清晰、完整的身份证正反面照片"
	case "selfie_mismatch":
		return "自拍与本人或证件照不符", "请重新采集自拍核身素材（确保本人出镜、光线充足）"
	case "id_expired":
		return "身份证已过期", "请更新身份证后重新上传证件照"
	default:
		return "其他（见审核备注）", "请按审核备注补充材料后重新提交"
	}
}

// #3298/#3547: rejectReasonText 拼装写入 face_capture_batches.reject_reason 的顾客可见文案：
// 标准 4 类恒为 "<标签>：<指引>"（不追加审核备注）；仅 other 追加 "（审核备注：<reason>）"。
func rejectReasonText(code, note string) string {
	label, guidance := rejectCodeText(code)
	text := label + "：" + guidance
	if code == "other" && strings.TrimSpace(note) != "" {
		text += "（审核备注：" + strings.TrimSpace(note) + "）"
	}
	return text
}

// #3604/#3828: secondDocRejectCodeText 返回第二证件复审批次（kind=second_doc）的驳回（标签, 顾客指引）。
// label 为 secondDocTypeLabel 解析后的具体证件类型名（空/未知回退「第二证件」）。
// wire 值保持与 validRejectCode 相同的 5 个枚举（兼容旧客户端/历史记录），文案不得出现身份证/人脸/实名认证口径。
func secondDocRejectCodeText(label, code string) (string, string) {
	switch code {
	case "name_mismatch":
		return label + "信息与提交信息不一致", "请核对并重新上传本人" + label + "照片"
	case "id_photo_unclear":
		return label + "照片不清晰或不完整", "请重新上传清晰、完整的" + label + "照片"
	case "selfie_mismatch":
		return label + "照片与提交信息不符", "请重新上传清晰、完整的" + label + "照片"
	case "id_expired":
		return label + "已过期", "请更新有效" + label + "后重新上传证件照"
	default:
		return "其他（见审核备注）", "请按审核备注补充材料后重新提交"
	}
}

// #3604/#3828: rejectCodeTextForKind 按批次 kind 选择驳回文案；仅 second_doc 使用第二证件口径
// （类型名由 docType 经 secondDocTypeLabel 解析），其余 kind（registration / identity / 历史空值等）
// 逐字沿用既有人脸核身口径。
func rejectCodeTextForKind(kind, docType, code string) (string, string) {
	if kind == faceCaptureKindSecondDoc {
		return secondDocRejectCodeText(secondDocTypeLabel(docType), code)
	}
	return rejectCodeText(code)
}

// #3604/#3828: rejectReasonTextForKind 按批次 kind 拼装顾客可见驳回文案（规则与 rejectReasonText 一致）。
func rejectReasonTextForKind(kind, docType, code, note string) string {
	label, guidance := rejectCodeTextForKind(kind, docType, code)
	text := label + "：" + guidance
	if code == "other" && strings.TrimSpace(note) != "" {
		text += "（审核备注：" + strings.TrimSpace(note) + "）"
	}
	return text
}

// faceReviewHistoryItem（#2242）：实名审核历史行（含审批时留存快照）。
type faceReviewHistoryItem struct {
	BatchID         string `json:"batch_id"`
	UserID          string `json:"user_id"`
	UserName        string `json:"user_name"`
	RealName        string `json:"real_name,omitempty"`
	Kind            string `json:"kind"`
	Result          string `json:"result"` // approve / reject
	RejectReason    string `json:"reject_reason,omitempty"`
	RejectCode      string `json:"reject_code,omitempty"`      // #3298: 结构化驳回类型（旧记录为空）
	NameChecked     bool   `json:"name_checked"`               // #3298: 员工已确认姓名一致（旧记录 false，不推断）
	NameCheckedAt   string `json:"name_checked_at,omitempty"`  // #3298: 确认时间
	NameConsistency string `json:"name_consistency,omitempty"` // #3298: 一致性结论（matched）
	ReviewedBy      string `json:"reviewed_by,omitempty"`
	ReviewedAt      string `json:"reviewed_at,omitempty"`
	SubmittedAt     string `json:"submitted_at,omitempty"`
	IDCardNoMasked  string `json:"id_card_no_masked,omitempty"`
	IDCardExpire    string `json:"id_card_expire,omitempty"`
	IDCardAuthority string `json:"id_card_authority,omitempty"`
	IDCardAddress   string `json:"id_card_address,omitempty"`
	SecondDocType   string `json:"second_doc_type,omitempty"`
	// #3876 merged row-level decisions / reasons (read-only history).
	IncludesSecondDoc     bool   `json:"includes_second_doc"`
	PrimaryDecision       string `json:"primary_decision,omitempty"`
	SecondDocDecision     string `json:"second_doc_decision,omitempty"`
	PrimaryRejectCode     string `json:"primary_reject_code,omitempty"`
	PrimaryRejectReason   string `json:"primary_reject_reason,omitempty"`
	SecondDocRejectCode   string `json:"second_doc_reject_code,omitempty"`
	SecondDocRejectReason string `json:"second_doc_reject_reason,omitempty"`
}

// History GET /api/admin/face-review/history（#2242）——审核历史 + 按实名姓名搜索。
// 数据源：face_capture_batches（approved/rejected）+ users（real_name 展示/搜索）
// + audit_logs（审批快照，按 details.batch_id 匹配）。字段边界：证件号仅掩码。
func (h *FaceReviewHandler) History(c *gin.Context) {
	db := h.platformDB(c)

	q := db.Model(&models.FaceCaptureBatch{}).Where("status IN ?", []string{"approved", "rejected"})
	if uid := c.Query("user_id"); uid != "" {
		q = q.Where("user_id = ?", uid)
	}
	switch c.Query("action") {
	case "approve":
		q = q.Where("status = ?", "approved")
	case "reject":
		q = q.Where("status = ?", "rejected")
	}
	if rn := strings.TrimSpace(c.Query("real_name")); rn != "" {
		// #2242 审计修复：搜索覆盖**审批快照姓名**（改名后仍可按当时姓名检索）
		userSub := db.Model(&models.User{}).Select("id").Where("real_name ILIKE ?", "%"+rn+"%")
		// resource_id 为 varchar，需显式转 uuid 与 batches.user_id 比较
		snapSub := db.Table("audit_logs").Select("resource_id::uuid").
			Where("resource_type = ? AND action IN ?", "user",
				[]string{"face_review_approve", "face_review_reject"}).
			Where("details->>'real_name' ILIKE ?", "%"+rn+"%")
		q = q.Where("user_id IN (?) OR user_id IN (?)", userSub, snapSub)
	}
	// #3298: 结构化驳回类型过滤（非法值 → 400，不静默返回空）。
	if rc := strings.TrimSpace(c.Query("reject_code")); rc != "" {
		if !validRejectCode(rc) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": rejectCodeRequiredMessage})
			return
		}
		// #3298 审计修复（Bug 1）：过滤必须精确到「被驳回的那一批次」。同一用户
		// 可能有多批核身（驳回后重新提交），按用户（resource_id）过滤会把该用户
		// 后续已通过批次 / 其他驳回类型的批次一并返回 → 历史结果错误。
		// 快照 details.batch_id 即被驳回批次的 id；正则约束避免历史脏值触发
		// uuid 转换错误（22P02），缺失 batch_id 的旧记录自然不命中。
		codeSub := db.Table("audit_logs").Select("(details->>'batch_id')::uuid").
			Where("resource_type = ? AND action = ?", "user", "face_review_reject").
			Where("details->>'reject_code' = ?", rc).
			Where("details->>'batch_id' ~ ?", "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
		q = q.Where("id IN (?)", codeSub)
	}

	var total int64
	if err := q.Count(&total).Error; err != nil {
		log.Printf("[FaceReviewHistory] count failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count history"})
		return
	}
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	var batches []models.FaceCaptureBatch
	if err := q.Order("reviewed_at DESC NULLS LAST, submitted_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).Find(&batches).Error; err != nil {
		log.Printf("[FaceReviewHistory] query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load history"})
		return
	}

	userIDs := make([]string, 0, len(batches))
	for _, b := range batches {
		userIDs = append(userIDs, b.UserID)
	}
	usersByID := map[string]models.User{}
	if len(userIDs) > 0 {
		var users []models.User
		db.Select("id, name, real_name, id_card_no, id_card_expire, id_card_authority, id_card_address").
			Where("id IN ?", userIDs).Find(&users)
		for _, u := range users {
			usersByID[u.ID] = u
		}
	}

	// 审批快照：audit_logs（resource_id=user_id，details.batch_id 精确匹配；desc 取最新）
	type snapshot struct {
		RealName        string `json:"real_name"`
		IDCardNoMasked  string `json:"id_card_no_masked"`
		IDCardExpire    string `json:"id_card_expire"`
		IDCardAuthority string `json:"id_card_authority"`
		IDCardAddress   string `json:"id_card_address"`
		SecondDocType   string `json:"second_doc_type"`
		BatchID         string `json:"batch_id"`
		// #3298: 姓名一致性核对留痕（旧记录缺失 → 零值，UI 显示「未记录」）。
		NameChecked           bool   `json:"name_checked"`
		NameCheckedAt         string `json:"name_checked_at"`
		NameConsistency       string `json:"name_consistency"`
		RejectCode            string `json:"reject_code"`
		PrimaryDecision       string `json:"primary_decision"`
		SecondDocDecision     string `json:"second_doc_decision"`
		PrimaryRejectCode     string `json:"primary_reject_code"`
		PrimaryRejectReason   string `json:"primary_reject_reason"`
		SecondDocRejectCode   string `json:"second_doc_reject_code"`
		SecondDocRejectReason string `json:"second_doc_reject_reason"`
	}
	snapByBatch := map[string]snapshot{}
	if len(userIDs) > 0 {
		var logs []models.AuditLog
		db.Where("resource_type = ? AND resource_id IN ? AND action IN ?", "user", userIDs,
			[]string{"face_review_approve", "face_review_reject"}).
			Order("created_at DESC").Find(&logs)
		for _, lg := range logs {
			if lg.Details == nil {
				continue
			}
			var snap snapshot
			if json.Unmarshal([]byte(*lg.Details), &snap) != nil || snap.BatchID == "" {
				continue
			}
			if _, ok := snapByBatch[snap.BatchID]; !ok {
				snapByBatch[snap.BatchID] = snap
			}
		}
	}

	items := make([]faceReviewHistoryItem, 0, len(batches))
	for _, b := range batches {
		item := faceReviewHistoryItem{
			BatchID:             b.ID,
			UserID:              b.UserID,
			Kind:                b.Kind,
			SubmittedAt:         b.SubmittedAt.Format(time.RFC3339),
			IncludesSecondDoc:   b.IncludesSecondDoc,
			PrimaryDecision:     trimmedDeref(b.PrimaryDecision),
			SecondDocDecision:   trimmedDeref(b.SecondDocDecision),
			PrimaryRejectCode:   trimmedDeref(b.PrimaryRejectCode),
			SecondDocRejectCode: trimmedDeref(b.SecondDocRejectCode),
		}
		if u, ok := usersByID[b.UserID]; ok {
			item.UserName = u.Name
			// #3519: 旧审批快照缺字段时回退 users 当前值（仅展示，不回写快照）；
			// 快照已有值时下方快照赋值优先。
			if u.RealName != nil {
				item.RealName = *u.RealName
			}
			if trimmedDeref(u.IdCardNo) != "" {
				item.IDCardNoMasked = maskIDCardNo(*u.IdCardNo)
			}
			if trimmedDeref(u.IdCardExpire) != "" {
				item.IDCardExpire = *u.IdCardExpire
			}
			if trimmedDeref(u.IdCardAuthority) != "" {
				item.IDCardAuthority = *u.IdCardAuthority
			}
			if trimmedDeref(u.IdCardAddress) != "" {
				item.IDCardAddress = *u.IdCardAddress
			}
		}
		if b.Status == "approved" {
			item.Result = "approve"
		} else {
			item.Result = "reject"
			if b.RejectReason != nil {
				item.RejectReason = *b.RejectReason
			}
		}
		if b.ReviewedBy != nil {
			item.ReviewedBy = *b.ReviewedBy
		}
		if b.ReviewedAt != nil {
			item.ReviewedAt = b.ReviewedAt.Format(time.RFC3339)
		}
		if snap, ok := snapByBatch[b.ID]; ok {
			// #3519: 快照已有值永远优先；仅空字段回退 users 当前值（见上方）。
			if snap.IDCardNoMasked != "" {
				item.IDCardNoMasked = snap.IDCardNoMasked
			}
			if snap.IDCardExpire != "" {
				item.IDCardExpire = snap.IDCardExpire
			}
			if snap.IDCardAuthority != "" {
				item.IDCardAuthority = snap.IDCardAuthority
			}
			if snap.IDCardAddress != "" {
				item.IDCardAddress = snap.IDCardAddress
			}
			item.SecondDocType = snap.SecondDocType
			// #3298: 确认结论/时间/驳回码（旧快照无这些键 → 零值，不推断为已确认）。
			item.NameChecked = snap.NameChecked
			item.NameCheckedAt = snap.NameCheckedAt
			item.NameConsistency = snap.NameConsistency
			item.RejectCode = snap.RejectCode
			if snap.PrimaryDecision != "" {
				item.PrimaryDecision = snap.PrimaryDecision
			}
			if snap.SecondDocDecision != "" {
				item.SecondDocDecision = snap.SecondDocDecision
			}
			if snap.PrimaryRejectCode != "" {
				item.PrimaryRejectCode = snap.PrimaryRejectCode
			}
			if snap.PrimaryRejectReason != "" {
				item.PrimaryRejectReason = snap.PrimaryRejectReason
			}
			if snap.SecondDocRejectCode != "" {
				item.SecondDocRejectCode = snap.SecondDocRejectCode
			}
			if snap.SecondDocRejectReason != "" {
				item.SecondDocRejectReason = snap.SecondDocRejectReason
			}
			// #2242 审计修复：实名姓名以**审批快照**为准（后续改名不影响历史），
			// 仅旧审批无快照时回退 users 当前值。
			if snap.RealName != "" {
				item.RealName = snap.RealName
			}
		}
		items = append(items, item)
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"list": items, "total": total, "page": page, "page_size": pageSize,
	}})
}
