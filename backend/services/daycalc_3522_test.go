package services

import (
	"testing"
	"time"
)

// #3522: 2026-12-14T16:30:00Z is 2026-12-15 00:30 in Asia/Shanghai.
// Truncate(24h) truncates at UTC midnight and yields the previous day.
func TestBusinessDateIn_ShanghaiEarlyMorning(t *testing.T) {
	sh := time.FixedZone("Asia/Shanghai", 8*3600)
	instant := time.Date(2026, 12, 14, 16, 30, 0, 0, time.UTC)

	got := BusinessDateIn(instant, sh)
	want := "2026-12-15"
	t.Logf("SCHED_TZ_EARLY_MORNING_DATE_OK=%d", boolToken(got == want))
	if got != want {
		t.Fatalf("BusinessDateIn(%v, Asia/Shanghai) = %q, want %q", instant, got, want)
	}
	if old := instant.Truncate(24 * time.Hour).Format("2006-01-02"); old != "2026-12-14" {
		t.Fatalf("negative control: old Truncate(24h) = %q, want 2026-12-14", old)
	}
}

func TestBusinessDateStartIn_UsesCalendarDay(t *testing.T) {
	sh := time.FixedZone("Asia/Shanghai", 8*3600)
	instant := time.Date(2026, 12, 14, 16, 30, 0, 0, time.UTC)

	got := BusinessDateStartIn(instant, sh)
	want := time.Date(2026, 12, 15, 0, 0, 0, 0, sh)
	if !got.Equal(want) {
		t.Fatalf("BusinessDateStartIn(%v, Asia/Shanghai) = %v, want %v", instant, got, want)
	}
}

func boolToken(v bool) int {
	if v {
		return 1
	}
	return 0
}
