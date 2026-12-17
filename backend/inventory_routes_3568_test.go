package main

import (
	"fmt"
	"os"
	"strings"
	"testing"
)

const inventoryManagerGuard3568 = `middleware.RequireRole("ADMIN", "OWNER", "site_admin")`

func inventoryRouteLine3568(src, method, path string) string {
	needles := []string{
		"authRequired." + method + "(\"" + path + "\"",
		"authRequired." + method + "(\"" + path + "\",",
	}
	for _, line := range strings.Split(src, "\n") {
		trimmed := strings.TrimSpace(line)
		for _, needle := range needles {
			if strings.HasPrefix(trimmed, needle) {
				return trimmed
			}
		}
	}
	return ""
}

func TestInventoryRoutes3568(t *testing.T) {
	raw, err := os.ReadFile("main.go")
	if err != nil {
		t.Fatalf("read main.go: %v", err)
	}
	src := string(raw)

	guardedRoutes := []struct{ method, path string }{
		{"DELETE", "/instruments/:id"},
		{"DELETE", "/instruments/batch"},
		{"POST", "/instruments/:id/lost"},
		{"POST", "/instruments/:id/restore"},
		{"GET", "/instrument-loss"},
		{"GET", "/instrument-loss/:id"},
		{"GET", "/instruments/:id/pricing"},
		{"GET", "/instruments/:id/pricing-v2"},
		{"POST", "/instruments/import"},
		{"GET", "/instruments/import/template"},
		{"GET", "/instruments/batch-import/template"},
		{"POST", "/instruments/batch-import"},
		{"POST", "/instruments/batch-import/preview"},
		{"POST", "/instruments/batch-import/media"},
		{"PUT", "/instruments/batch-pricing"},
	}
	missing := make([]string, 0)
	for _, route := range guardedRoutes {
		line := inventoryRouteLine3568(src, route.method, route.path)
		if line == "" {
			t.Fatalf("route not found in main.go: %s %s", route.method, route.path)
		}
		if !strings.Contains(line, inventoryManagerGuard3568) {
			missing = append(missing, route.method+" "+route.path)
		}
	}

	// inventoryRequired group must carry the manager guard at group level.
	inventoryGroupGuarded := false
	lines := strings.Split(src, "\n")
	for i, line := range lines {
		if strings.Contains(line, `inventoryRequired := authRequired.Group("")`) {
			for j := i + 1; j < len(lines) && j <= i+5; j++ {
				if strings.Contains(lines[j], "inventoryRequired.Use("+inventoryManagerGuard3568+")") {
					inventoryGroupGuarded = true
					break
				}
			}
			break
		}
	}
	if !inventoryGroupGuarded {
		missing = append(missing, "inventoryRequired group Use")
	}

	guardsPresent := 0
	if len(missing) == 0 {
		guardsPresent = 1
	}
	fmt.Printf("ROUTE_MANAGER_GUARDS_PRESENT=%d\n", guardsPresent)
	if guardsPresent == 0 {
		t.Fatalf("routes missing manager guard: %s", strings.Join(missing, "; "))
	}

	warehouseRoutes := []struct{ method, path string }{
		{"GET", "/warehouse/orders"},
		{"PUT", "/warehouse/orders/:id/shipping"},
		{"PUT", "/warehouse/orders/:id/return-inspect"},
	}
	warehouseBad := make([]string, 0)
	for _, route := range warehouseRoutes {
		line := inventoryRouteLine3568(src, route.method, route.path)
		if line == "" {
			t.Fatalf("warehouse route not found: %s %s", route.method, route.path)
		}
		if strings.Contains(line, inventoryManagerGuard3568) {
			warehouseBad = append(warehouseBad, route.method+" "+route.path)
		}
	}
	warehouseUnchanged := 0
	if len(warehouseBad) == 0 {
		warehouseUnchanged = 1
	}
	fmt.Printf("ROUTE_WAREHOUSE_UNCHANGED=%d\n", warehouseUnchanged)
	if warehouseUnchanged == 0 {
		t.Fatalf("warehouse routes must stay unchanged without manager guard: %s", strings.Join(warehouseBad, "; "))
	}
}
