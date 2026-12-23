package services

import (
	"log"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"gorm.io/gorm"
)

// DepositRefundScheduler is retained as a read-only stale-order observer.
// #3710: financial settlement paths must not mutate instrument stock_status,
// and order completion / deposit_refunded must wait for REFUND.SUCCESS (or
// staff retry). The scheduler therefore no longer force-closes orders, refunds
// raw deposits, writes deposit_refunded, touches stock_status, or emits
// premature "押金已退还" notifications.
type DepositRefundScheduler struct {
	db     *gorm.DB
	ticker *time.Ticker
	done   chan bool
}

func NewDepositRefundScheduler() *DepositRefundScheduler {
	return &DepositRefundScheduler{
		db:   database.GetDB(),
		done: make(chan bool),
	}
}

func (s *DepositRefundScheduler) Start() {
	s.ticker = time.NewTicker(5 * time.Minute)
	go func() {
		s.ProcessOnce()
		for {
			select {
			case <-s.ticker.C:
				if err := s.ProcessOnce(); err != nil {
					log.Printf("[DepositRefundScheduler] error: %v", err)
				}
			case <-s.done:
				s.ticker.Stop()
				return
			}
		}
	}()
	log.Println("[DepositRefundScheduler] started - observes stale deposit_refunding orders without mutating settlement state")
}

func (s *DepositRefundScheduler) Stop() {
	s.done <- true
}

// ProcessOnce runs one observation pass (exported for tests/ops).
func (s *DepositRefundScheduler) ProcessOnce() error {
	return s.process()
}

func (s *DepositRefundScheduler) process() error {
	cutoff := time.Now().Add(-24 * time.Hour)
	var stale []models.Order
	if err := s.db.Where("status = ? AND updated_at < ? AND deposit_refunded = ?",
		models.OrderStatusDepositRefunding, cutoff, false).Find(&stale).Error; err != nil {
		return err
	}
	if len(stale) > 0 {
		log.Printf("[DepositRefundScheduler] WARN: %d stale deposit_refunding orders await REFUND.SUCCESS callback or staff retry (no auto-close/stock mutation)", len(stale))
	}
	return nil
}

func strPtr(s string) *string { return &s }
