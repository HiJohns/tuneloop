package handlers

import (
	"log"
	"time"
	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type AutoConfirmService struct {
	db     *gorm.DB
	ticker *time.Ticker
	done   chan bool
}

func NewAutoConfirmService() *AutoConfirmService {
	return &AutoConfirmService{
		done: make(chan bool),
	}
}

// Start 启动每小时自动确认服务。
//
// #2683 D7/D8：连接不可用时用 GetDBOrNil() 短路（goroutine 内 panic 不被 Recovery 捕获，
// 会直接终止进程）；未真正启动时 Stop() 必须立即返回，否则「连接缺失」场景会变成关机挂死。
func (s *AutoConfirmService) Start() {
	db := database.GetDBOrNil()
	if db == nil {
		log.Println("[AutoConfirm] database unavailable; service not started")
		return
	}
	s.db = db
	s.ticker = time.NewTicker(1 * time.Hour)
	go func() {
		s.process()
		for {
			select {
			case <-s.ticker.C:
				s.process()
			case <-s.done:
				s.ticker.Stop()
				return
			}
		}
	}()
	log.Println("AutoConfirm service started - checks every hour for shipped orders > 48h")
}

func (s *AutoConfirmService) Stop() {
	if s.ticker == nil {
		return
	}
	s.done <- true
}

func (s *AutoConfirmService) process() {
	now := time.Now()
	var orders []models.Order
	if err := s.db.Where("status = ? AND shipped_at < NOW() - INTERVAL '48 hours'", models.OrderStatusShipped).Find(&orders).Error; err != nil {
		log.Printf("[AutoConfirm] Failed to query orders: %v", err)
		return
	}

	for _, order := range orders {
		if err := s.db.Model(&order).Updates(map[string]interface{}{
			"status":       models.OrderStatusInLease,
			"delivered_at": now,
		}).Error; err != nil {
			log.Printf("[AutoConfirm] Failed to update order %s: %v", order.ID, err)
			continue
		}

		// Update instrument stock status
		if order.InstrumentID != "" {
			s.db.Table("instruments").Where("id = ?", order.InstrumentID).Update("stock_status", models.StockStatusRented)
		}

		// Create OrderStatusHistory
		s.db.Create(&models.OrderStatusHistory{
			ID:         uuid.New().String(),
			TenantID:   order.TenantID,
			OrderID:    order.ID,
			StatusFrom: models.OrderStatusShipped,
			StatusTo:   models.OrderStatusInLease,
			Notes:      "系统自动确认（48h 未手动确认）",
			ChangedAt:  now,
		})

		log.Printf("[AutoConfirm] Auto-confirmed order %s (shipped -> in_lease)", order.ID)
	}
}
