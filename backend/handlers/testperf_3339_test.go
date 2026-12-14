package handlers

// #3339: profiling fixture for the per-test reset path plus two regression
// guards that pin its semantics.
//
//   * TestPerf3339FixturePhases            — opt-in (TUNELOOP_PERF_3339=1) sampling
//     of the five reset phases; only scripts/verify-3339.sh turns it on, so the
//     full gate never pays for it.
//   * TestTestDBResetClearsRows_3339        — reset must empty rows in a legal FK
//     graph (users -> orders) and still keep the baseline seed.
//   * TestTestDBResetRebuildsMissingTable_3339 — a dropped table must be rebuilt by
//     the fail-closed DDL branch, and that branch must also clear rows.

import (
	"fmt"
	"os"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// perf3339Rounds is the sample size per phase.
const perf3339Rounds = 20

// perf3339Phases is the fixed phase set (5 rows) the evidence contract expects.
var perf3339Phases = []string{"schema_probe", "empty_probe", "truncate", "seed", "total"}

// TestPerf3339FixturePhases samples the per-test reset phases. It is skipped
// unless TUNELOOP_PERF_3339=1, so it adds no cost to the regular gate.
func TestPerf3339FixturePhases(t *testing.T) {
	if os.Getenv("TUNELOOP_PERF_3339") != "1" {
		t.Skip("set TUNELOOP_PERF_3339=1 (scripts/verify-3339.sh) to profile the reset path")
	}
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	samples := make(map[string][]float64, len(perf3339Phases))
	testfixtures.SetPerfPhaseObserver(func(phase string, d time.Duration) {
		samples[phase] = append(samples[phase], float64(d.Microseconds())/1000.0)
	})
	t.Cleanup(func() { testfixtures.SetPerfPhaseObserver(nil) })

	for i := 0; i < perf3339Rounds; i++ {
		// One row in an FK-free table so the TRUNCATE phase actually has work.
		require.NoError(t, db.Create(&models.Coupon{
			ID:     uuid.New().String(),
			Code:   "perf3339-" + uuid.New().String()[:8],
			Type:   "waive",
			Value:  1,
			Active: true,
		}).Error)
		testfixtures.SetupTestDB(t)
	}

	for _, phase := range perf3339Phases {
		values := append([]float64(nil), samples[phase]...)
		if len(values) == 0 {
			t.Fatalf("PERF339: phase %s produced no samples", phase)
		}
		sort.Float64s(values)
		name := strings.ToUpper(phase)
		t.Logf("PERF339_%s_P50_MS=%d", name, percentile3339(values, 0.50))
		t.Logf("PERF339_%s_P90_MS=%d", name, percentile3339(values, 0.90))
	}
}

// percentile3339 returns the nearest-rank percentile of an ascending slice, in ms.
func percentile3339(sortedMs []float64, q float64) int {
	if len(sortedMs) == 0 {
		return 0
	}
	idx := int(float64(len(sortedMs))*q+0.999999) - 1
	if idx < 0 {
		idx = 0
	}
	if idx >= len(sortedMs) {
		idx = len(sortedMs) - 1
	}
	return int(sortedMs[idx] + 0.5)
}

// TestTestDBResetClearsRows_3339 pins the reset semantics: every business row is
// gone after SetupTestDB (including rows reached through FKs) and the baseline
// seed survives.
func TestTestDBResetClearsRows_3339(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	instrumentID := uuid.New().String()
	orderID := uuid.New().String()
	couponID := uuid.New().String()

	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedMembershipLevelFK(t, db, 1)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)

	startDate := "2026-01-01"
	endDate := "2026-01-31"
	order := models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrumentID,
		Level:        "entry",
		LeaseTerm:    30,
		MonthlyRent:  models.FromYuan(100),
		Deposit:      models.FromYuan(20),
		CashPaid:     models.FromYuan(100),
		Status:       "reserved",
		StartDate:    &startDate,
		EndDate:      &endDate,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	require.NoError(t, db.Create(&models.Coupon{
		ID:     couponID,
		Code:   "guard3339-" + uuid.New().String()[:8],
		Type:   "waive",
		Value:  1,
		Active: true,
	}).Error)

	// Precondition: the rows really exist, otherwise "0 rows after reset"
	// would pass for the wrong reason.
	for name, count := range map[string]struct {
		model interface{}
		id    string
	}{
		"users":   {&models.User{}, userID},
		"orders":  {&models.Order{}, orderID},
		"coupons": {&models.Coupon{}, couponID},
	} {
		var n int64
		require.NoError(t, db.Model(count.model).Where("id = ?", count.id).Count(&n).Error)
		require.Equalf(t, int64(1), n, "precondition: %s row must exist before reset", name)
	}

	testfixtures.SetupTestDB(t)

	for name, count := range map[string]struct {
		model interface{}
		id    string
	}{
		"users":   {&models.User{}, userID},
		"orders":  {&models.Order{}, orderID},
		"coupons": {&models.Coupon{}, couponID},
	} {
		var n int64
		require.NoError(t, db.Model(count.model).Where("id = ?", count.id).Count(&n).Error)
		require.Equalf(t, int64(0), n, "reset must clear %s rows", name)
	}

	var seeds int64
	require.NoError(t, db.Model(&models.PricingTemplate{}).
		Where("is_system_default = ?", true).Count(&seeds).Error)
	require.Equal(t, int64(1), seeds, "reset must keep exactly one system-default pricing template")

	fmt.Println("RESET_CLEARS_ROWS=1")
}

// TestTestDBResetRebuildsMissingTable_3339 pins the fail-closed DDL branch: when a
// table is missing, SetupTestDB rebuilds the schema and clears leftover rows.
//
// fixture-guard:allow-ddl -- dropping one table is the scenario under test; the
// SetupTestDB call below rebuilds the whole schema, so no state leaks out.
func TestTestDBResetRebuildsMissingTable_3339(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	// The fail-closed DDL fallback rebuilds every table from the GORM models,
	// which is *not* byte-identical to the migration-built template (e.g. the
	// models mark users.org_id NOT NULL while the migrations allow NULL). That
	// divergence would leak into every later test in the package, so restore the
	// run database from the template once this guard is done.
	t.Cleanup(func() {
		cfg := database.LoadConfig()
		opts := testfixtures.TemplateOptions{
			Host: cfg.Host, Port: cfg.Port, User: cfg.User,
			Password: cfg.Password, SSLMode: cfg.SSLMode,
			TemplateName: testfixtures.TemplateDBName,
		}
		if err := testfixtures.CloneTemplate(opts, cfg.DBName); err != nil {
			t.Errorf("restore run db from template after the DDL-fallback guard: %v", err)
			return
		}
		if err := testfixtures.ReconnectTestDB(); err != nil {
			t.Errorf("reconnect the shared pool after the DDL-fallback guard: %v", err)
		}
	})

	// Marker row in a table that survives the DROP below, so "rows were cleared"
	// is observable after the rebuild.
	markerTenant := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, markerTenant)
	require.NoError(t, db.Create(&models.Coupon{
		ID:     uuid.New().String(),
		Code:   "rebuild3339-" + uuid.New().String()[:8],
		Type:   "waive",
		Value:  1,
		Active: true,
	}).Error)

	require.NoError(t, db.Exec(`DROP TABLE coupons CASCADE`).Error)
	require.False(t, db.Migrator().HasTable(&models.Coupon{}), "precondition: coupons must be gone")

	db = testfixtures.SetupTestDB(t)
	require.NotNil(t, db)
	require.True(t, db.Migrator().HasTable(&models.Coupon{}), "reset must rebuild the dropped table")

	var couponRows int64
	require.NoError(t, db.Model(&models.Coupon{}).Count(&couponRows).Error)
	require.Equal(t, int64(0), couponRows, "rebuilt table must be empty")

	var markerRows int64
	require.NoError(t, db.Model(&models.Tenant{}).Where("id = ?", markerTenant).Count(&markerRows).Error)
	require.Equal(t, int64(0), markerRows, "rebuild branch must clear leftover rows")

	// And the regular truncate path must still work afterwards.
	testfixtures.ResetTestDB(t)

	fmt.Println("RESET_REBUILDS_AFTER_DROP=1")
}
