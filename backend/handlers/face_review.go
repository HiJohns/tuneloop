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
		item := faceReviewItem{
			BatchID:          b.ID,
			UserID:           user.ID,
			UserName:         user.Name,
			SubmittedAt:      b.SubmittedAt.Format(time.RFC3339),
			Kind:             b.Kind,
			HasSecondDoc:     user.IdPhotoOther != nil && *user.IdPhotoOther != "",
			OtherVerified:    user.IdPhotoOtherVerified,
			FaceVerified:     user.FaceVerified,
			FirstDocApproved: deriveIdVerifyStatus(db, &user) == IdVerifyStatusVerified,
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
		// #3548: 证件照按批次 kind 分组，避免同用户两条待审互相污染照片标签。
		//   second_doc → 仅第二证件照（id_photo_other）
		//   registration / identity / 缺省 → 仅身份证正反面（front、back 顺序）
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

// Review handles POST /admin/face-review/:batchId.
// action: approve → users.face_verified=true + face_verify_method=manual + 批次 approved
//
//	reject → 批次 rejected + reason
//
// 留痕双写（R2 M4）：face_capture_batches.reviewed_by/at + audit_logs。
func (h *FaceReviewHandler) Review(c *gin.Context) {
	ctx := c.Request.Context()
	db := h.platformDB(c)
	operatorID := middleware.GetUserID(ctx)
	batchID := c.Param("batchId")

	var req struct {
		Action          string `json:"action" binding:"required,oneof=approve reject"`
		Reason          string `json:"reason"`
		RealName        string `json:"real_name"` // #1807: 员工根据身份证照核对填写（approve 时）
		IdCardNo        string `json:"id_card_no"`
		IdCardExpire    string `json:"id_card_expire"`    // #1807: 有效期（YYYY-MM-DD 或「长期」）
		IdCardAuthority string `json:"id_card_authority"` // #1807: 签发机关
		IdCardAddress   string `json:"id_card_address"`   // #1807: 证件住址
		SecondDocType   string `json:"second_doc_type"`   // #3562: 兼容旧客户端字段，接受但忽略（用户所选类型为唯一权威）
		// #3298: 员工已核对「证件照上的姓名 == 待确认姓名」。注册核身批次
		// （kind != second_doc）approve 必须为 true；缺失/显式 false 一律 400。
		NameMatchesIDCard bool `json:"name_matches_id_card"`
		// #3298: 结构化驳回类型（reject 必填，5 值枚举，唯一判定见 validRejectCode）。
		RejectCode string `json:"reject_code"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// #3298/#3547 校验顺序锁定：reject_code → other 的 reason → batch(404) → second_doc → 5 项实名 → 姓名确认。
	// 标准 4 类（name_mismatch/id_photo_unclear/selfie_mismatch/id_expired）reason 选填（空串/空白接受）；
	// 仅 reject_code=other 时 reason 必填（保持既有文案，bind_migration_2880_test.go 依赖该文案）。
	if req.Action == "reject" && !validRejectCode(req.RejectCode) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": rejectCodeRequiredMessage})
		return
	}
	if req.Action == "reject" && req.RejectCode == "other" && strings.TrimSpace(req.Reason) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "reason is required for reject"})
		return
	}

	now := time.Now()
	var batch models.FaceCaptureBatch
	if err := db.Where("id = ? AND status = ?", batchID, "pending").First(&batch).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "batch not found or already reviewed"})
		return
	}

	// #1807/#1822: approve 时实名信息校验。
	// - 已采录（用户详情已录 real_name + id_card_no）：审核 = 证/人一致性核验，
	//   approve 无需携带 5 项字段（复用已存，弹窗呈只读摘要），也不得覆盖已存字段
	// - 未采录：员工必须填写 5 项实名信息（按证件照抄录，防顾客手输伪造）
	// 目标用户（#1924：审核涉及第二证件状态）。
	var targetUser models.User
	targetUserFound := db.Select("id, tenant_id, real_name, id_card_no, id_card_expire, id_card_authority, id_card_address, id_photo_front, id_photo_back, id_photo_other, id_photo_other_type, id_photo_other_verified, intro_letter_url, face_verified").
		Where("id = ?", batch.UserID).First(&targetUser).Error == nil
	secondDocPresent := targetUserFound && targetUser.IdPhotoOther != nil && *targetUser.IdPhotoOther != ""
	// #3825: second_doc 复审的前置门禁——第一证件（身份证正反面 + 实名核身）审核通过后才可审核。
	// 第一证件未提交/已上传/待审/驳回均返回 409/40902，批次保持 pending、无写入/审计/通知。
	if batch.Kind == faceCaptureKindSecondDoc && deriveIdVerifyStatus(db, &targetUser) != IdVerifyStatusVerified {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40902,
			"message": "请先完成身份证照审核后再审核第二证件",
			"data": gin.H{
				"reasons": []string{"first_doc_not_approved"},
			},
		})
		return
	}

	collected := false
	if req.Action == "approve" {
		if batch.Kind == "second_doc" {
			// #3562: 第二证件复审只复核证件照并置认证态 —— 类型由用户提交，审核员不改类型。
			if !secondDocPresent {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "user has no second document to review"})
				return
			}
		} else {
			collected = targetUserFound && userHasCompleteIDInfo(&targetUser)
			if !collected && (strings.TrimSpace(req.RealName) == "" || strings.TrimSpace(req.IdCardNo) == "" ||
				strings.TrimSpace(req.IdCardExpire) == "" || strings.TrimSpace(req.IdCardAuthority) == "" ||
				strings.TrimSpace(req.IdCardAddress) == "") {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "real_name, id_card_no, id_card_expire, id_card_authority and id_card_address are required for approve (user has no existing ID info)"})
				return
			}
			// #3298: 人工审核不得「未核对即通过」——已采录/未采录两条分支都必须显式确认
			// 姓名与身份证一致（bool 零值与显式 false 语义相同）。
			if !req.NameMatchesIDCard {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": nameMatchesRequiredMessage})
				return
			}
		}
	}

	// #3836: approve 的服务端兜底——没有本次证件变更后新采集的人脸素材时
	// 禁止通过实名。legacy kind=identity 一律拒绝；存在主证件失效审计时，
	// 批次必须提交于失效之后且带至少一条 face_capture 媒体素材。
	if req.Action == "approve" && batch.Kind != faceCaptureKindSecondDoc {
		if batch.Kind == IdentityReviewKind {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核"})
			return
		}
		invalidatedAt, _, invalidated, err := latestIdentityInvalidationStrict(db, batch.UserID)
		if err != nil {
			log.Printf("[FaceReview] identity invalidation lookup failed for %s: %v", batch.UserID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核校验失败，请稍后重试"})
			return
		}
		if invalidated {
			if !batch.SubmittedAt.After(invalidatedAt) {
				c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "证件已变更，该批次人脸素材已失效，请重新采集人脸后审核"})
				return
			}
			var assetCount int64
			if err := db.Model(&models.MediaAsset{}).
				Where("source_id = ? AND source_type = ?", batch.ID, services.SourceTypeFaceCapture).
				Count(&assetCount).Error; err != nil {
				log.Printf("[FaceReview] media asset count failed for batch %s: %v", batch.ID, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审核校验失败，请稍后重试"})
				return
			}
			if assetCount == 0 {
				c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "未找到本次证件变更后新采集的人脸素材，禁止通过实名审核"})
				return
			}
		}
	}

	// #3162: 介绍信门禁（40912）随类型退役一并删除。

	// #3298/#3547: 结构化驳回 → 顾客可见文案（标准 4 类 = 标签 + 指引；仅 other 追加审核备注），落库/通知/快照同源。
	// #3604: 文案按批次 kind 分流——second_doc 使用第二证件语义，其余 kind 保持既有人脸核身口径。
	secondDocLabel := secondDocTypeLabel(trimmedDeref(targetUser.IdPhotoOtherType))
	rejectText := ""
	if req.Action == "reject" {
		rejectText = rejectReasonTextForKind(batch.Kind, trimmedDeref(targetUser.IdPhotoOtherType), req.RejectCode, req.Reason)
	}

	// 操作人姓名（本地 users 缓存，audit 留痕用）。
	operatorName := operatorID
	var opUser models.User
	if err := db.Select("name").Where("iam_sub = ?", operatorID).First(&opUser).Error; err == nil && opUser.Name != "" {
		operatorName = opUser.Name
	}

	if !targetUserFound {
		log.Printf("[FaceReview] target user %s not found", batch.UserID)
	}

	// #3825 D17: 第一证件 approve 且存在未认证第二证件（有待审/待复核第二证件）时，
	// 保留身份证正面（列/文件/media_assets）供第二证件审核比对；仍清 back + 自拍。
	retainFrontForSecondDoc := batch.Kind != faceCaptureKindSecondDoc &&
		req.Action == "approve" && secondDocPresent && !targetUser.IdPhotoOtherVerified

	tx := db.Begin()

	// #3827: derive the purge list before clearing user columns (same tx).
	// #3825 D17: 保留正面时以副本（IdPhotoFront=nil）收集清理项，避免误收集/误删正面。
	purgeUser := targetUser
	if retainFrontForSecondDoc {
		purgeUser.IdPhotoFront = nil
	}
	purgeItems, purgeBatchIDs, err := collectIdentityMediaPurgeItems(tx, purgeUser, batch)
	if err != nil {
		tx.Rollback()
		log.Printf("[FaceReview] collect identity media purge items failed for batch %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "身份媒体清理准备失败，请稍后重试"})
		return
	}

	if req.Action == "approve" {
		// 批准：face_verified=true + method=manual + 实名信息（#1807/#1822）。
		// - 已采录（id_info_collected）：仅更新 face_verified 相关字段，保留已存实名信息
		// - 未采录：员工填写 5 项实名信息一并落库
		userUpdates := map[string]interface{}{}
		if batch.Kind == "second_doc" {
			// #3562: 第二证件复审只落认证态；类型来自用户提交（审核请求忽略）。
			userUpdates["id_photo_other_verified"] = true
			// #3827: 审核完成即删第二证件照（保留类型/认证态）。
			userUpdates["id_photo_other"] = ""
			// #3825 D17: 第二证件审核完成，一并清理保留的身份证正面（不触碰 back）。
			userUpdates["id_photo_front"] = ""
			userUpdates["updated_at"] = now
		} else {
			userUpdates["face_verified"] = true
			userUpdates["face_verify_method"] = "manual"
			userUpdates["face_verified_at"] = now
			// #3827: 审核完成即删身份证正反面（不触碰第二证件）。
			// #3825 D17: 存在未认证第二证件时保留正面至第二证件审核完成，仅清反面。
			if !retainFrontForSecondDoc {
				userUpdates["id_photo_front"] = ""
			}
			userUpdates["id_photo_back"] = ""
			userUpdates["updated_at"] = now
			// 未采录：员工填写 5 项实名信息一并写入；已采录：仅更新 face_verified。
			if !collected {
				userUpdates["real_name"] = req.RealName
				userUpdates["id_card_no"] = req.IdCardNo
				userUpdates["id_card_expire"] = req.IdCardExpire
				userUpdates["id_card_authority"] = req.IdCardAuthority
				userUpdates["id_card_address"] = req.IdCardAddress
			}
		}
		if err := tx.Model(&models.User{}).Where("id = ?", batch.UserID).
			Updates(userUpdates).Error; err != nil {
			tx.Rollback()
			log.Printf("[FaceReview] approve user update failed for %s: %v", batch.UserID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to approve"})
			return
		}
		if err := tx.Model(&batch).Updates(map[string]interface{}{
			"status": "approved", "reviewed_by": operatorName, "reviewed_at": now,
		}).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update batch"})
			return
		}
		// #2435：实名通过时若用户已上传第二证件但尚未核定类型，补建独立的
		// second_doc 复审批次（幂等）——否则类型会永久停留在「未定」
		// （#1924/#2311 裁定：类型只能由 second_doc 批次指定）。
		if batch.Kind != "second_doc" && secondDocPresent && !targetUser.IdPhotoOtherVerified {
			ensureSecondDocBatch(tx, batch.UserID)
		}
	} else {
		// 驳回：批次 rejected + 结构化文案（#3298：员工只能从 5 类中选择，顾客看到标签+指引）。
		if err := tx.Model(&batch).Updates(map[string]interface{}{
			"status": "rejected", "reject_reason": rejectText,
			"reviewed_by": operatorName, "reviewed_at": now,
		}).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update batch"})
			return
		}
		rejectUserUpdates := map[string]interface{}{"updated_at": now}
		if batch.Kind == faceCaptureKindSecondDoc {
			rejectUserUpdates["id_photo_other"] = ""
			rejectUserUpdates["id_photo_other_verified"] = false
			// #3825 D17: 第二证件驳回同样结束保留正面生命周期（清理保留的 id_photo_front）。
			rejectUserUpdates["id_photo_front"] = ""
			// #3823: 驳回保留用户所选类型（与删除保留类型一致）；#3827 清理照片文件。
		} else {
			rejectUserUpdates["id_photo_front"] = ""
			rejectUserUpdates["id_photo_back"] = ""
		}
		if err := tx.Model(&models.User{}).Where("id = ?", batch.UserID).
			Updates(rejectUserUpdates).Error; err != nil {
			tx.Rollback()
			log.Printf("[FaceReview] reject user media clear failed for %s: %v", batch.UserID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "驳回失败，请稍后重试"})
			return
		}
	}

	// #3827: clear media_assets registry rows and persist the durable purge task
	// in the same transaction; physical deletion runs after commit.
	if err := deleteMediaAssetsForPurge(tx, purgeUser, batch, purgeItems, purgeBatchIDs); err != nil {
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

	// audit_logs 留痕（R2 M4）。平台员工审核为全租户操作（无 tenant 上下文），
	// tenant_id 用 UUID 零值（列 not null + uuid 类型，空字符串触发 22P02）；
	// details 为 jsonb 列，必须是合法 JSON。
	// #2242：审批快照（历史留存）——记录当时核准的实名信息（证件号仅后四位），
	// 供后台历史查询逐条核对；不改变字段边界（禁止明文证件号）。
	snapshot := map[string]interface{}{
		"method":   "manual",
		"batch_id": batch.ID,
		"kind":     batch.Kind,
	}
	name, idNo, expire, authority, addr := "", "", "", "", ""
	if req.Action == "approve" && batch.Kind != "second_doc" && !collected {
		name, idNo, expire, authority, addr = req.RealName, req.IdCardNo, req.IdCardExpire, req.IdCardAuthority, req.IdCardAddress
	} else {
		if targetUser.RealName != nil {
			name = *targetUser.RealName
		}
		if targetUser.IdCardNo != nil {
			idNo = *targetUser.IdCardNo
		}
		if targetUser.IdCardExpire != nil {
			expire = *targetUser.IdCardExpire
		}
		if targetUser.IdCardAuthority != nil {
			authority = *targetUser.IdCardAuthority
		}
		if targetUser.IdCardAddress != nil {
			addr = *targetUser.IdCardAddress
		}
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
	// #3827: 审计快照仅保留安全摘要（key_ref/sha256/size/type），新快照不再
	// 写原始 second_doc_photo / latest_face_capture_media_keys（历史快照只读兼容）。
	// media_purge.media 只列出本次审核实际进入删除任务的媒体摘要；最近核身
	// 批次素材（second_doc 范围下保留、不删除）放在独立只读上下文字段。
	snapshotMedia := make([]services.IdentityMediaPurgeSummary, 0, len(purgeItems))
	for _, item := range purgeItems {
		snapshotMedia = append(snapshotMedia, item.PurgeSummary())
	}
	if batch.Kind == faceCaptureKindSecondDoc {
		if docType := trimmedDeref(targetUser.IdPhotoOtherType); docType != "" {
			snapshot["second_doc_type"] = docType
		}
		if captureBatch, err := latestFaceCaptureBatch(tx, batch.UserID); err != nil {
			log.Printf("[FaceReview] snapshot latest face capture query failed for user %s: %v", batch.UserID, err)
		} else if captureBatch != nil {
			snapshot["latest_face_capture_batch_id"] = captureBatch.ID
			if captureAssets, err := faceCaptureMediaAssets(tx, captureBatch.ID); err != nil {
				log.Printf("[FaceReview] snapshot latest face capture media query failed for batch %s: %v", captureBatch.ID, err)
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
	snapshot["media_purge"] = map[string]interface{}{
		"policy":     "delete_after_review",
		"grace_days": 0,
		"media":      snapshotMedia,
	}
	if req.Action == "approve" {
		snapshot["result"] = "approved"
		// #3298: 注册核身审批记录「姓名一致性核对」结论与确认时间（可追溯）。
		// second_doc 复审批次无姓名核对对象（D1），不写这三个键。
		// #3162: 第二证件类型已退役，不再进入 audit 快照。
		if batch.Kind != "second_doc" {
			snapshot["name_checked"] = true
			snapshot["name_checked_at"] = now.Format(time.RFC3339)
			snapshot["name_consistency"] = "matched"
		}
	} else {
		snapshot["result"] = "rejected"
		snapshot["reject_reason"] = rejectText
		snapshot["reject_code"] = req.RejectCode
		// #3547: 标准 4 类可选备注不展示给顾客，但仍写入审计快照便于追溯（trimmed，空则省略该键）。
		if note := strings.TrimSpace(req.Reason); note != "" {
			snapshot["reject_note"] = note
		}
	}
	action := "face_review_approve"
	if req.Action == "reject" {
		action = "face_review_reject"
	}
	detailsJSON, _ := json.Marshal(snapshot)
	detailStr := string(detailsJSON)
	// #3298 (D3): 审计失败 fail-closed——审计是「未核对即通过」的证明，写不进去就不能算审批成功。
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

	tx.Commit()

	// #3827: 事务提交后同步尝试物理删除；失败保留 pending 任务并由
	// IdentityMediaPurgeScheduler 重试（绝不静默吞错，审核结果不回滚）。
	if err := services.PurgeIdentityMediaByTask(purgeTask.ID); err != nil {
		log.Printf("[FaceReview] identity media purge deferred task=%s: %v", purgeTask.ID, err)
	}

	// #1816: 审核通过/驳回后通知顾客（ntype=id_verify，与 user_management_idcard.go 一致）。
	// #3545: second_doc（第二证件复审批次）使用第二证件语义，不得声称人脸核身/实名认证结果；
	// 其余 kind（registration / identity / 历史空值）逐字保留既有人脸核身文案。
	if targetUser.ID != "" {
		if batch.Kind == "second_doc" {
			if req.Action == "approve" {
				services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondDocLabel+"认证已通过",
					"您的"+secondDocLabel+"已审核通过", targetUser.ID, "user")
			} else {
				services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "您的"+secondDocLabel+"审核未通过，请重新提交",
					"您的"+secondDocLabel+"审核未通过，请重新提交。原因："+rejectText, targetUser.ID, "user")
			}
		} else if req.Action == "approve" {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "实名认证已通过",
				"您的人脸核身已审核通过，实名认证已完成", targetUser.ID, "user")
		} else {
			services.NotifyCustomer(db, targetUser.TenantID, targetUser.ID, "id_verify", "实名认证未通过，请重新采集",
				"您的人脸核身审核未通过，请重新采集。原因："+rejectText, targetUser.ID, "user")
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"status": batch.Status},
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
		NameChecked     bool   `json:"name_checked"`
		NameCheckedAt   string `json:"name_checked_at"`
		NameConsistency string `json:"name_consistency"`
		RejectCode      string `json:"reject_code"`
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
			BatchID:     b.ID,
			UserID:      b.UserID,
			Kind:        b.Kind,
			SubmittedAt: b.SubmittedAt.Format(time.RFC3339),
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
