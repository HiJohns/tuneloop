package handlers

import (
	"log"
	"net/http"

	"tuneloop-backend/database"
	"tuneloop-backend/internal/engine"
	"tuneloop-backend/internal/service"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
)

var ownershipEngine = engine.NewOwnershipEngine()

func GetOwnershipInfo(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "order id is required",
		})
		return
	}

	info, err := ownershipEngine.GetOwnershipInfo(orderID)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "所有权记录不存在",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": info,
	})
}

func DownloadOwnershipCertificate(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "order id is required",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())

	var cert models.OwnershipCertificate
	if err := db.First(&cert, "order_id = ?", orderID).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "所有权凭证不存在",
		})
		return
	}

	var instrument models.Instrument
	db.WithContext(c.Request.Context()).First(&instrument, "id = ?", cert.InstrumentID)

	var user models.User
	db.WithContext(c.Request.Context()).First(&user, "id = ?", cert.UserID)

	certData := &service.CertificateData{
		CertificateID:  cert.ID,
		InstrumentName: instrument.SN, // 乐器无名称，使用 SN
		InstrumentSN:   instrument.SN,
		OwnerName:      user.Name,
		OwnerPhone:     user.Phone,
		TransferDate:   cert.TransferDate,
	}

	pdfBytes, err := service.GenerateOwnershipCertificate(certData)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "生成所有权凭证文件失败",
		})
		return
	}

	c.Header("Content-Type", "application/pdf")
	c.Header("Content-Disposition", "attachment; filename=ownership_certificate_"+orderID+".pdf")
	c.Data(http.StatusOK, "application/pdf", pdfBytes)
}

func TriggerOwnershipTransfer(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "order id is required",
		})
		return
	}

	err := ownershipEngine.CheckAndTransfer(orderID)
	if err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Ownership] transfer failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "过户失败，请稍后重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"transfer_completed": true,
			"transferred_at":     "2026-03-21T00:00:00Z",
		},
	})
}
