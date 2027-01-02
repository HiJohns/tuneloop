package handlers

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// FaceCaptureHandler (#1790 T2): 自拍采集存储 + GC 豁免。
// 端点注册在 userOptionalAuth 组（顾客 USER 角色 tid/oid 为空，#833 教训）。
type FaceCaptureHandler struct{}

// faceCaptureResponse 提交成功后的响应。
type faceCaptureResponse struct {
	BatchID    string `json:"batch_id"`
	Status     string `json:"status"`
	VideoSaved bool   `json:"video_saved"` // #2105：视频保存失败不再静默（false → 前端提示）
}

// SubmitFaceCapture handles POST /user/face-capture.
// multipart: image（自拍图）+ video（可选，自拍视频）。
// 两种模式（#1792 修复：支持 weapp 分离上传——Taro.uploadFile 一次仅一个文件）：
//   - 无 batch_id（form field）：创建模式——image 必选，建 FaceCaptureBatch
//     {status: pending}，旧 pending **人脸**批次事务内作废
//     （kind IS DISTINCT FROM 'second_doc'，rejected, reason=已重新提交；
//     并发幂等由部分唯一索引兜底 R2 M3）。
//     #3328：second_doc 第二证件复审批次独立存续，不再被附带驳回。
//   - 有 batch_id：追加模式——校验批次存在且属于当前用户且 pending，将素材
//     注册到该批次（image 或 video 至少一个，不创建新批次）
//
// 存储：uploads/media/face_captures/{userID}/{batchID}/（GC 豁免，
// media_assets source_type=face_capture，source_id=batch_id —— #1790 M5 关联键）。
func (h *FaceCaptureHandler) SubmitFaceCapture(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}

	// 可选 batch_id → 追加模式（weapp 分离上传，#1792 修复）。
	appendBatchID := c.PostForm("batch_id")
	isAppend := appendBatchID != ""

	imageFile, imageHeader, imageErr := c.Request.FormFile("image")
	videoFile, videoHeader, videoErr := c.Request.FormFile("video")

	if !isAppend && imageErr != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请上传照片"})
		return
	}
	if isAppend && imageErr != nil && videoErr != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请上传照片或视频"})
		return
	}

	// 校验图片类型（有 image 时）。
	if imageErr == nil {
		imageExt := strings.ToLower(filepath.Ext(imageHeader.Filename))
		if imageExt != ".jpg" && imageExt != ".jpeg" && imageExt != ".png" && imageExt != ".webp" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "图片格式不支持，请使用 JPG、PNG 或 WebP"})
			return
		}
	}

	db := database.GetDB().WithContext(ctx)

	// 解析本地用户 ID（iam_sub → 本地 id，face_capture_batches.user_id 引用 users.id）。
	// #2621 身份查询：查「我自己那行」用身份句柄；db（带租户过滤）继续用于批次等域查询。
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	// 追加模式：校验批次存在且属于当前用户且为草稿（兼容旧 pending，追加时退回 draft）。
	appendWasPending := false
	if isAppend {
		var batch models.FaceCaptureBatch
		if err := db.Where("id = ? AND user_id = ? AND status IN ? AND "+faceBatchKindPredicate,
			appendBatchID, localUser.ID, []string{"draft", "pending"}, faceCaptureKindSecondDoc).
			First(&batch).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "人脸采集批次不存在或已处理"})
			return
		}
		appendWasPending = batch.Status == "pending"
	}

	batchID := appendBatchID
	if !isAppend {
		// #3876: reuse the user's active draft batch when present.
		var draft models.FaceCaptureBatch
		if err := db.Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
			localUser.ID, "draft", faceCaptureKindSecondDoc).
			Order("submitted_at DESC").First(&draft).Error; err == nil && draft.ID != "" {
			batchID = draft.ID
		} else {
			batchID = uuid.New().String()
		}
	}

	// #1995：经 MediaStorage 抽象写入（face_captures/ 前缀 → OSS 私有桶；
	// 本地模式等价路径）。不再绕抽象直写 ./uploads/media。
	storage := services.NewMediaStorage()

	// 保存图片（有 image 时）。
	imageKey := ""
	imageSHA := ""
	if imageErr == nil {
		defer imageFile.Close()
		imageExt := strings.ToLower(filepath.Ext(imageHeader.Filename))
		imageKey = "face_captures/" + localUser.ID + "/" + batchID + "/selfie" + imageExt
		hasher := sha256.New()
		if err := storage.Upload(ctx, imageKey, io.TeeReader(imageFile, hasher), contentTypeForKey(imageKey)); err != nil {
			log.Printf("[FaceCapture] save image failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "保存自拍照片失败"})
			return
		}
		imageSHA = hex.EncodeToString(hasher.Sum(nil))
	}

	// 可选视频：本地临时文件转码 → 经抽象上传 → 清理临时文件（OSS 无目录语义）。
	// #2105：保存失败/格式不支持不再静默——响应 video_saved=false（前端提示），
	// 仅照片仍可提交（视频为可选佐证，不阻断实名主流程）。
	videoKey := ""
	videoSize := int64(0)
	videoSHA := ""
	videoSaved := true
	if videoErr == nil {
		defer videoFile.Close()
		videoExt := strings.ToLower(filepath.Ext(videoHeader.Filename))
		if videoExt == ".mp4" || videoExt == ".mov" || videoExt == ".webm" {
			key, size, sha, err := storeFaceVideo(ctx, storage, localUser.ID, batchID, videoExt, videoFile)
			if err != nil {
				log.Printf("[FaceCapture] save video failed: %v", err)
				videoSaved = false
			} else {
				videoKey = key
				videoSize = size
				videoSHA = sha
			}
		} else {
			log.Printf("[FaceCapture] unsupported video ext %q, dropped", videoExt)
			videoSaved = false
		}
	}

	now := time.Now()
	status := "draft"

	// 创建模式：事务内复用/新建 draft 并作废旧 pending 会话（含 token 清理）；
	// 追加模式：旧 pending 退回 draft 并清 token，草稿保持 draft。
	if !isAppend {
		if err := db.Transaction(func(tx *gorm.DB) error {
			// #3876: single pending invariant — cancel any existing pending face
			// session (merged or legacy) and clear its review token. Verified
			// users' independent second_doc review session is not a face batch
			// and must survive a new face draft upload (#3328).
			if err := tx.Model(&models.FaceCaptureBatch{}).
				Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
					localUser.ID, "pending", faceCaptureKindSecondDoc).
				Updates(map[string]interface{}{
					"status":                    "rejected",
					"reject_reason":             faceBatchResubmittedRejectReason,
					"review_session_token_hash": nil,
					"review_session_expires_at": nil,
					"review_opened_at":          nil,
					"reviewer_id":               nil,
				}).Error; err != nil {
				return err
			}
			var existing models.FaceCaptureBatch
			err := tx.Where("id = ? AND user_id = ? AND status = ?", batchID, localUser.ID, "draft").First(&existing).Error
			if err == nil {
				return tx.Model(&existing).Updates(map[string]interface{}{"submitted_at": now}).Error
			}
			if err != gorm.ErrRecordNotFound {
				return err
			}
			var latestDraft models.FaceCaptureBatch
			if derr := tx.Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
				localUser.ID, "draft", faceCaptureKindSecondDoc).
				Order("submitted_at DESC").First(&latestDraft).Error; derr == nil && latestDraft.ID != "" {
				return tx.Model(&latestDraft).Updates(map[string]interface{}{"submitted_at": now}).Error
			}
			batch := models.FaceCaptureBatch{
				ID:          batchID,
				UserID:      localUser.ID,
				Status:      status,
				Kind:        "registration",
				SubmittedAt: now,
				CreatedAt:   now,
			}
			return tx.Create(&batch).Error
		}); err != nil {
			log.Printf("[FaceCapture] batch create failed for %s: %v", localUser.ID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建人脸采集批次失败"})
			return
		}
	} else if appendWasPending {
		if err := db.Transaction(func(tx *gorm.DB) error {
			// Legacy pending append: move back to draft and clear review token.
			if err := tx.Model(&models.FaceCaptureBatch{}).
				Where("id = ? AND user_id = ?", batchID, localUser.ID).
				Updates(map[string]interface{}{
					"status":                    "draft",
					"submitted_at":              now,
					"review_session_token_hash": nil,
					"review_session_expires_at": nil,
					"review_opened_at":          nil,
					"reviewer_id":               nil,
				}).Error; err != nil {
				return err
			}
			return nil
		}); err != nil {
			log.Printf("[FaceCapture] draft revert failed for %s: %v", localUser.ID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "保存人脸采集草稿失败"})
			return
		}
	}

	// 注册 media_assets（GC 豁免 source_type=face_capture）。
	if imageKey != "" {
		if err := services.NewMediaRegistry().RegisterAsset(ctx, imageKey, services.SourceTypeFaceCapture, batchID, imageHeader.Size, "image", imageSHA); err != nil {
			log.Printf("[FaceCapture] register image asset failed: %v", err)
		}
	}
	if videoKey != "" {
		if err := services.NewMediaRegistry().RegisterAsset(ctx, videoKey, services.SourceTypeFaceCapture, batchID, videoSize, "video", videoSHA); err != nil {
			log.Printf("[FaceCapture] register video asset failed: %v", err)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": faceCaptureResponse{BatchID: batchID, Status: status, VideoSaved: videoSaved},
	})
}

// GetFaceCaptureStatus handles GET /user/face-capture/status.
// 返回本人最新批次状态（submitted_at DESC LIMIT 1）。
func (h *FaceCaptureHandler) GetFaceCaptureStatus(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	// #2621 身份查询：同上（批次查询仍用 db）。
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	// 派生五态（复用 T1 派生函数）。
	idVerifyStatus := deriveIdVerifyStatus(db, &localUser)

	var batch models.FaceCaptureBatch
	// #3314/#3836：latest_batch 只取有效人脸批次（排除 second_doc/identity，
	// 且忽略最近主证件失效前的旧批次），与五态派生同源谓词；无有效批次时不返回。
	batchFound := applyFaceBatchEligibility(
		db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", localUser.ID),
	).Order("submitted_at DESC").First(&batch).Error == nil

	data := gin.H{
		"id_verify_status":   idVerifyStatus,
		"face_verify_method": localUser.FaceVerifyMethod,
	}
	if batchFound {
		// #3491：暴露批次素材完整度（has_image / has_video），由 media_assets 派生。
		// 查询失败显式 50000，不得静默回退 false（前端据此决定是否展示恢复入口）。
		var assetTypes []string
		if err := db.Model(&models.MediaAsset{}).
			Where("source_type = ? AND source_id = ?", services.SourceTypeFaceCapture, batch.ID).
			Pluck("file_type", &assetTypes).Error; err != nil {
			log.Printf("[FaceCapture] status assets query failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询人脸采集素材状态失败"})
			return
		}
		hasImage, hasVideo := false, false
		for _, ft := range assetTypes {
			switch ft {
			case "image":
				hasImage = true
			case "video":
				hasVideo = true
			}
		}
		data["latest_batch"] = gin.H{
			"id":            batch.ID,
			"status":        batch.Status,
			"reject_reason": batch.RejectReason,
			"submitted_at":  batch.SubmittedAt,
			"has_image":     hasImage,
			"has_video":     hasVideo,
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// transcodeFaceVideo re-encodes the just-uploaded liveness video to a capped
// bitrate H.264 MP4 (audio dropped — liveness clips need no sound). weapp
// storeFaceVideo 将上传视频写入本地临时文件，转码（best-effort，#1822）后经
// MediaStorage 抽象上传，返回 (key, size)；临时文件始终清理（#1995）。
func storeFaceVideo(ctx context.Context, storage services.MediaStorage, userID, batchID, ext string, src io.Reader) (string, int64, string, error) {
	// #2105：使用系统临时目录的独立子目录（绝对路径）——不再依赖
	// WorkingDirectory 相对路径与部署目录属主（曾致 tmp/ root:root 不可写时静默丢视频）。
	tmpDir, err := os.MkdirTemp("", "face-video-")
	if err != nil {
		return "", 0, "", fmt.Errorf("create tmp dir: %w", err)
	}
	defer os.RemoveAll(tmpDir)
	tmp, err := os.CreateTemp(tmpDir, "face-video-*"+ext)
	if err != nil {
		return "", 0, "", fmt.Errorf("create temp video: %w", err)
	}
	tmpPath := tmp.Name()
	defer os.Remove(tmpPath)
	if _, err := io.Copy(tmp, src); err != nil {
		tmp.Close()
		return "", 0, "", fmt.Errorf("save temp video: %w", err)
	}
	tmp.Close()

	// 转码原地重写 tmpPath（失败非致命，保留原文件）。
	transcodeFaceVideo(tmpPath)

	f, err := os.Open(tmpPath)
	if err != nil {
		return "", 0, "", fmt.Errorf("open temp video: %w", err)
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil {
		return "", 0, "", fmt.Errorf("stat temp video: %w", err)
	}

	key := "face_captures/" + userID + "/" + batchID + "/selfie" + ext
	hasher := sha256.New()
	if err := storage.Upload(ctx, key, io.TeeReader(f, hasher), contentTypeForKey(key)); err != nil {
		return "", 0, "", fmt.Errorf("upload video: %w", err)
	}
	return key, fi.Size(), hex.EncodeToString(hasher.Sum(nil)), nil
}

// <Camera resolution=low> outputs 480p at a wasteful ~4.8Mbps VBR; 800kbps is
// visually sufficient at 480p and shrinks a 5s clip to ~0.5MB.
//
// Failure is deliberately non-fatal: ffmpeg missing or a transcode error
// keeps the original upload — face verification must never break because
// compression failed (pre-prod incident 2026-09-06, #1822).
func transcodeFaceVideo(videoPath string) {
	ff, err := exec.LookPath("ffmpeg")
	if err != nil {
		log.Printf("[FaceCapture] ffmpeg not found, keep original video %s", videoPath)
		return
	}
	tmpPath := videoPath + ".transcode.mp4"
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, ff,
		"-y",
		"-i", videoPath,
		"-an",
		"-c:v", "libx264",
		"-preset", "veryfast",
		"-b:v", "800k",
		"-maxrate", "900k",
		"-bufsize", "1800k",
		"-pix_fmt", "yuv420p",
		"-movflags", "+faststart",
		tmpPath)
	if out, err := cmd.CombinedOutput(); err != nil {
		os.Remove(tmpPath)
		msg := strings.TrimSpace(string(out))
		if len(msg) > 300 {
			msg = msg[:300]
		}
		log.Printf("[FaceCapture] transcode failed for %s: %v: %s", videoPath, err, msg)
		return
	}
	if err := os.Rename(tmpPath, videoPath); err != nil {
		os.Remove(tmpPath)
		log.Printf("[FaceCapture] transcode rename failed for %s: %v", videoPath, err)
		return
	}
	if fi, err := os.Stat(videoPath); err == nil {
		log.Printf("[FaceCapture] transcoded %s -> %d bytes", videoPath, fi.Size())
	}
}
