package handlers

import (
	"net/http"
	"sort"
	"strings"
	"time"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
)

type activityEvent struct {
	Event     string `json:"event"`
	StatusKey string `json:"status_key"`
	Time      string `json:"time"`
	Operator  string `json:"operator"`
	Media     []struct {
		URL       string `json:"url"`
		BatchType string `json:"batch_type"`
		FileType  string `json:"file_type"`
	} `json:"media"`
}

type activitySession struct {
	OrderID   string          `json:"order_id"`
	Status    string          `json:"status"`
	StartDate string          `json:"start_date"`
	EndDate   string          `json:"end_date"`
	Events    []activityEvent `json:"events"`
}

// statusToBatchType maps order status transitions to their relevant batch_type.
var statusToBatchType = map[string]string{
	" → pending_shipment": "",
	" → paid":             "",
	" → shipped":          "shipping",
	" → in_lease":         "",
	" → returning":        "",
	" → returned":         "receiving",
	" → completed":        "",
	" → cancelled":        "",
	" → assessed":         "receiving",
	" → maintenance":      "repaired",
}

// transitionToBatchType holds precise from → to transitions (#3617).
// It takes precedence over the suffix fallback above so unrelated flows
// ending in the same target state (e.g. deposit_refunding → completed) do not
// inherit inspection photos.
var transitionToBatchType = map[string]string{
	"in_lease → returning":                "returning",
	"expired → returning":                 "returning",
	"returning → pending_damage_response": "receiving",
	"returning → completed":               "receiving",
	"returning → returned":                "receiving",
	"returned → assessed":                 "receiving",
	"pending_damage_response → assessed":  "receiving",
}

func activityBatchType(from, to string) string {
	if bt, ok := transitionToBatchType[from+" → "+to]; ok {
		return bt
	}
	return statusToBatchType[" → "+to]
}

// GetInstrumentActivityLog returns the full activity log for an instrument
func GetInstrumentActivityLog(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	db := database.GetDB().WithContext(ctx)

	// #3246 D6: by-ID read uses the same visibility sentinel as writes.
	_, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, instrumentID)
	switch scopeStatus {
	case writeScopeNotFound:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "乐器不存在"})
		return
	case writeScopeForbidden:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该乐器：超出当前账号的数据范围"})
		return
	}

	// Find all orders for this instrument
	var orders []models.Order
	if err := db.Where("instrument_id = ? AND tenant_id = ?", instrumentID, tenantID).
		Order("created_at ASC").Find(&orders).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query orders"})
		return
	}

	// Get all status histories for these orders
	var allHistory []models.OrderStatusHistory
	var orderIDs []string
	for _, o := range orders {
		orderIDs = append(orderIDs, o.ID)
	}
	if len(orderIDs) > 0 {
		db.Where("order_id IN ? AND tenant_id = ?", orderIDs, tenantID).
			Order("changed_at ASC").Find(&allHistory)
	}

	// Group history by order
	historyByOrder := make(map[string][]models.OrderStatusHistory)
	for _, h := range allHistory {
		historyByOrder[h.OrderID] = append(historyByOrder[h.OrderID], h)
	}

	// Get all media for this instrument (oldest first, deterministic order)
	storage := services.MediaStorageFromContext(c)
	var mediaList []models.InstrumentMedia
	db.Where("instrument_id = ? AND tenant_id = ?", instrumentID, tenantID).
		Order("created_at ASC, sort_order ASC").Find(&mediaList)

	// Index media by order link first (#3617): order-linked rows are grouped
	// by order + batch_type; legacy rows without an order link are kept by
	// batch_type and only matched to events inside the ±1h fallback window.
	type mediaInfo struct {
		URL       string
		FileType  string
		BatchType string
		CreatedAt time.Time
	}
	linkedByOrderBatch := make(map[string][]mediaInfo)
	legacyByBatch := make(map[string][]mediaInfo)
	for _, m := range mediaList {
		url := m.StorageKey
		if !strings.HasPrefix(url, "/uploads/") && !strings.HasPrefix(url, "http") {
			if resolved, err := storage.GetURL(ctx, m.StorageKey); err == nil && resolved != "" {
				url = resolved
			} else {
				url = "/uploads/media/" + m.StorageKey
			}
		}
		info := mediaInfo{URL: url, FileType: m.FileType, BatchType: m.BatchType, CreatedAt: m.CreatedAt}
		if m.ObjectType == "order" && m.ObjectID != nil && *m.ObjectID != "" {
			key := *m.ObjectID + "|" + m.BatchType
			linkedByOrderBatch[key] = append(linkedByOrderBatch[key], info)
		} else {
			legacyByBatch[m.BatchType] = append(legacyByBatch[m.BatchType], info)
		}
	}

	// #3302：批量解析操作人展示名（ChangedBy 可能是 users.id 或 IAM sub；system/空保持原样）。
	operatorIDs := make([]string, 0, len(allHistory))
	for _, h := range allHistory {
		if h.ChangedBy != nil && *h.ChangedBy != "" {
			operatorIDs = append(operatorIDs, *h.ChangedBy)
		}
	}
	// #3302 Bug 3：展示租户 = 乐器/请求租户（不是 operator 的 users.tenant_id）。
	operatorNames := loadDisplayNamesByIDsForTenant(ctx, db, tenantID, displayAudience(ctx), operatorIDs)

	// Build sessions
	var sessions []activitySession
	for _, o := range orders {
		histories := historyByOrder[o.ID]

		var events []activityEvent
		for _, h := range histories {
			eventName := h.Notes
			if eventName == "" {
				eventName = h.StatusFrom + " → " + h.StatusTo
			}

			// Determine which batch_type to show for this event
			batchType := activityBatchType(h.StatusFrom, h.StatusTo)

			var mediaItems []struct {
				URL       string `json:"url"`
				BatchType string `json:"batch_type"`
				FileType  string `json:"file_type"`
			}
			if batchType != "" {
				items := linkedByOrderBatch[o.ID+"|"+batchType]
				if len(items) == 0 {
					for _, item := range legacyByBatch[batchType] {
						diff := item.CreatedAt.Sub(h.ChangedAt)
						if diff < 0 {
							diff = -diff
						}
						if diff <= time.Hour {
							items = append(items, item)
						}
					}
				}
				for _, item := range items {
					mediaItems = append(mediaItems, struct {
						URL       string `json:"url"`
						BatchType string `json:"batch_type"`
						FileType  string `json:"file_type"`
					}{URL: item.URL, BatchType: batchType, FileType: item.FileType})
				}
			}

			operator := ""
			if h.ChangedBy != nil {
				raw := strings.TrimSpace(*h.ChangedBy)
				if raw == "system" || raw == "" {
					operator = raw
				} else if resolved := operatorNames[raw]; resolved != "" {
					operator = resolved
				} else {
					operator = raw
				}
			}

			events = append(events, activityEvent{
				Event:     eventName,
				StatusKey: h.StatusFrom + " → " + h.StatusTo,
				Time:      h.ChangedAt.Format(time.RFC3339),
				Operator:  operator,
				Media:     mediaItems,
			})
		}

		startDate := ""
		if o.StartDate != nil {
			startDate = *o.StartDate
		}
		endDate := ""
		if o.EndDate != nil {
			endDate = *o.EndDate
		}

		sessions = append(sessions, activitySession{
			OrderID:   o.ID,
			Status:    o.Status,
			StartDate: startDate,
			EndDate:   endDate,
			Events:    events,
		})
	}

	// Sort sessions by start date descending (newest first)
	sort.Slice(sessions, func(i, j int) bool {
		return sessions[i].StartDate > sessions[j].StartDate
	})

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"sessions": sessions,
		},
	})
}
