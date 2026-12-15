package handlers

import (
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// TestOverdueScheduler_TransitionToExpiredOnly verifies #1492: the overdue
// scheduler only transitions in_lease → expired and no longer creates
// overdue_charges (daily auto-deduction removed).
func TestOverdueScheduler_TransitionToExpiredOnly(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	// Ensure needed tables exist for this test.
	require.NoError(t, testfixtures.AutoMigrateMissingTables(db, []interface{}{&models.Order{}, &models.Instrument{}, &models.OverdueCharge{}, &models.OrderStatusHistory{}, &models.OrderLog{}}))

	tenantID := "00000000-0000-0000-0000-0000000000c1"
	orgID := "00000000-0000-0000-0000-0000000000c2"
	userID := "00000000-0000-0000-0000-0000000000c3"

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "OD-" + time.Now().Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(10)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	yesterday := time.Now().AddDate(0, 0, -1).Format("2006-01-02")
	startDate := time.Now().AddDate(0, 0, -5).Format("2006-01-02")
	order := models.Order{
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		StartDate:    &startDate,
		EndDate:      &yesterday,
		LeaseTerm:    5,
		Status:       models.OrderStatusInLease,
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	// Run the scheduler's overdue processing.
	s := services.NewOverdueDeductionScheduler()
	s.SetDBForTest(db)
	s.ProcessOverdueForTest()

	// Order must transition to expired.
	var updated models.Order
	require.NoError(t, db.First(&updated, "id = ?", order.ID).Error)
	require.Equal(t, models.OrderStatusExpired, updated.Status, "in_lease order past end_date must become expired")

	// No overdue_charges may be created (daily deduction removed).
	var chargeCount int64
	db.Model(&models.OverdueCharge{}).Where("order_id = ?", order.ID).Count(&chargeCount)
	require.Zero(t, chargeCount, "no overdue_charges may be created after deduction removal")
}

// TestOverdueScheduler_NoTransitionWhenNotDue verifies an order still in its
// lease term is not touched.
func TestOverdueScheduler_NoTransitionWhenNotDue(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	require.NoError(t, testfixtures.AutoMigrateMissingTables(db, []interface{}{&models.Order{}, &models.Instrument{}, &models.OverdueCharge{}, &models.OrderStatusHistory{}, &models.OrderLog{}}))

	tenantID := "00000000-0000-0000-0000-0000000000d1"
	orgID := "00000000-0000-0000-0000-0000000000d2"
	userID := "00000000-0000-0000-0000-0000000000d3"

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "OD2-" + time.Now().Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(10)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	future := time.Now().AddDate(0, 0, 5).Format("2006-01-02")
	startDate := time.Now().AddDate(0, 0, -5).Format("2006-01-02")
	order := models.Order{
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		StartDate:    &startDate,
		EndDate:      &future,
		LeaseTerm:    10,
		Status:       models.OrderStatusInLease,
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	s := services.NewOverdueDeductionScheduler()
	s.SetDBForTest(db)
	s.ProcessOverdueForTest()

	var updated models.Order
	require.NoError(t, db.First(&updated, "id = ?", order.ID).Error)
	require.Equal(t, models.OrderStatusInLease, updated.Status, "order not past end_date must stay in_lease")
}

// TestOverdueScheduler_EndDateTodayStaysInLease verifies #3522: end_date is
// inclusive, so a 1-day lease delivered today (end_date == business today)
// must stay in_lease and remain returnable.
func TestOverdueScheduler_EndDateTodayStaysInLease(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	require.NoError(t, testfixtures.AutoMigrateMissingTables(db, []interface{}{&models.Order{}, &models.Instrument{}, &models.OverdueCharge{}, &models.OrderStatusHistory{}, &models.OrderLog{}}))

	tenantID := "00000000-0000-0000-0000-0000000000e1"
	orgID := "00000000-0000-0000-0000-0000000000e2"
	userID := "00000000-0000-0000-0000-0000000000e3"

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            time.Now().Format("20060102150405.000000") + "-ODTODAY",
		BaseDailyRate: models.ToCentsPtr(float64Ptr(10)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	today := services.BusinessDate(time.Now())
	order := models.Order{
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		StartDate:    &today,
		EndDate:      &today,
		LeaseTerm:    1,
		Status:       models.OrderStatusInLease,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	s := services.NewOverdueDeductionScheduler()
	s.SetDBForTest(db)
	s.ProcessOverdueForTest()

	var updated models.Order
	require.NoError(t, db.First(&updated, "id = ?", order.ID).Error)
	stillInLease := 0
	if updated.Status == models.OrderStatusInLease {
		stillInLease = 1
	}
	t.Logf("SCHED_END_TODAY_IN_LEASE=%d", stillInLease)
	require.Equal(t, models.OrderStatusInLease, updated.Status, "end_date == business today is not overdue")
}

// TestOverdueScheduler_EndDateYesterdayExpires verifies #3522: only a business
// day strictly after end_date transitions in_lease → expired.
func TestOverdueScheduler_EndDateYesterdayExpires(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	require.NoError(t, testfixtures.AutoMigrateMissingTables(db, []interface{}{&models.Order{}, &models.Instrument{}, &models.OverdueCharge{}, &models.OrderStatusHistory{}, &models.OrderLog{}}))

	tenantID := "00000000-0000-0000-0000-0000000000f1"
	orgID := "00000000-0000-0000-0000-0000000000f2"
	userID := "00000000-0000-0000-0000-0000000000f3"

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            time.Now().Format("20060102150405.000000") + "-ODYEST",
		BaseDailyRate: models.ToCentsPtr(float64Ptr(10)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	yesterday := services.BusinessDateStart(time.Now()).AddDate(0, 0, -1).Format("2006-01-02")
	order := models.Order{
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		StartDate:    &yesterday,
		EndDate:      &yesterday,
		LeaseTerm:    1,
		Status:       models.OrderStatusInLease,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	s := services.NewOverdueDeductionScheduler()
	s.SetDBForTest(db)
	s.ProcessOverdueForTest()

	var updated models.Order
	require.NoError(t, db.First(&updated, "id = ?", order.ID).Error)
	expired := 0
	if updated.Status == models.OrderStatusExpired {
		expired = 1
	}
	t.Logf("SCHED_END_YESTERDAY_EXPIRED=%d", expired)
	require.Equal(t, models.OrderStatusExpired, updated.Status, "end_date yesterday must become expired")
}
