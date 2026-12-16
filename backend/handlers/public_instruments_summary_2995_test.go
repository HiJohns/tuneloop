package handlers

// #2995: `GET /api/public/instruments?fields=summary` 卡片投影 + publicGroup 透明 gzip。
//
// 投影契约来自真实 PG 查询 + JSON 序列化：
//  1. summary 恰好 10 个卡片键（与前端 HOME_CARD_FIELDS 对应的服务端子集）；
//  2. full 与 summary 的排序序列、total/page/pageSize、pricing/daily_rate_cents/
//     stock_status 逐件相同；共享夹具的 display_price_yuan 仍是唯一价格期望；
//  3. images 保持 JSON 数组字符串且最多 1 项，坏数据/非数组降级 "[]" 不 500；
//  4. 未知 fields 走 full 21 键；
//  5. 50 条 summary 响应经 NoCache + Gzip：gzip/明文往返一致、保留 no-store、
//     q=0 不压缩、压缩体积 < 原始 50%。
//
// token 以 `SUMMARY2995_TOKEN <name>=<value>` / `GZIP2995_TOKEN <name>=<value>`
// 输出，由 scripts/verify-2995.sh r1/r2 逐项断言（缺 token 视为失败）。

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

const (
	summary2995TokenPrefix = "SUMMARY2995_TOKEN "
	gzip2995TokenPrefix    = "GZIP2995_TOKEN "
	summary2995MultiID     = "00000000-0000-4000-8000-000000002995"
	summary2995BadID       = "00000000-0000-4000-8000-000000002996"
	summary2995R2ExtraRows = 30
)

var summary2995Keys = []string{
	"id", "sn", "category_name", "level_name", "cover_image",
	"thumbnail", "images", "daily_rate_cents", "pricing", "stock_status",
}

var summary2995Forbidden = []string{
	"description", "site_id", "site_name", "site_address", "site_phone",
	"tenant_id", "tenant_name", "category_id", "level_id",
	"base_daily_rate", "total_price",
}

func summary2995Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", summary2995TokenPrefix, name, value)
}

func gzip2995Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", gzip2995TokenPrefix, name, value)
}

func summary2995Instrument(tenantID, id, sn, images, description string, baseYuan float64, createdAt time.Time) models.Instrument {
	cents := models.ToCentsPtr(&baseYuan)
	return models.Instrument{
		ID:               id,
		TenantID:         tenantID,
		SN:               sn,
		Level:            "entry",
		LevelName:        "入门级",
		CategoryName:     "小提琴",
		StockStatus:      models.StockStatusAvailable,
		Images:           images,
		Description:      description,
		Pricing:          fmt.Sprintf(`{"daily_rent":%.2f}`, baseYuan),
		PricingOverrides: "{}",
		Specifications:   "{}",
		Properties:       "{}",
		BaseDailyRate:    cents,
		CreatedAt:        createdAt,
		UpdatedAt:        createdAt,
	}
}

func summary2995Qty(v interface{}) int {
	list, ok := v.([]interface{})
	if !ok {
		return -1
	}
	return len(list)
}

// seedSummary2995Extras 在共享排序夹具之上补充站点/商户/长描述/多图/坏 images/足量行。
func seedSummary2995Extras(t *testing.T) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	tenantID := sort3181TenantIDs["TA"]

	siteID := seedN1Site(t, db, tenantID, "2995 网点", "上海市测试路 2995 号", "021-29950000")
	merchantID := uuid.New().String()
	seedN1Merchant(t, db, merchantID, tenantID, models.MerchantTypeControlled, "受控中转地址 2995")

	base := time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)
	parsedSite, err := uuid.Parse(siteID)
	require.NoError(t, err)

	// 多图 + 长描述 + 站点/商户富化字段：专门用于证明 summary 裁剪且 full 保持富化。
	longDesc := strings.Repeat("长描述", 400)
	multi := summary2995Instrument(tenantID, summary2995MultiID, "SUM-2995-A",
		`["https://example.com/2995-a.jpg","https://example.com/2995-b.jpg","https://example.com/2995-c.jpg"]`,
		longDesc, 100, base.Add(1*time.Hour))
	multi.SiteID = &parsedSite
	require.NoError(t, db.Create(&multi).Error)

	// 非数组 images（jsonb object）：summary 必须降级 "[]" 且不 500。
	bad := summary2995Instrument(tenantID, summary2995BadID, "SUM-2995-B", "{}", "bad images", 80, base.Add(2*time.Hour))
	require.NoError(t, db.Create(&bad).Error)

	// 30 条补充行：让 sort=price_asc 下页内达到 50 条 summary 响应（压缩比证据）。
	for i := 0; i < summary2995R2ExtraRows; i++ {
		id := fmt.Sprintf("00000000-0000-4000-8000-%012x", 0x299500+i)
		inst := summary2995Instrument(tenantID, id, fmt.Sprintf("SUM-2995-X%02d", i),
			`["https://example.com/sum-2995.jpg"]`, strings.Repeat("x", 120),
			float64(10+i), base.Add(time.Duration(3+i)*time.Hour))
		require.NoError(t, db.Create(&inst).Error)
	}
}

func summary2995KeysOf(item map[string]interface{}) map[string]struct{} {
	out := make(map[string]struct{}, len(item))
	for k := range item {
		out[k] = struct{}{}
	}
	return out
}

func summary2995SameKeys(a, b map[string]interface{}) bool {
	ka, kb := summary2995KeysOf(a), summary2995KeysOf(b)
	if len(ka) != len(kb) {
		return false
	}
	for k := range ka {
		if _, ok := kb[k]; !ok {
			return false
		}
	}
	return true
}

func summary2995ExactKeys(item map[string]interface{}, want []string) bool {
	if len(item) != len(want) {
		return false
	}
	for _, k := range want {
		if _, ok := item[k]; !ok {
			return false
		}
	}
	return true
}

func summary2995ParseImages(t *testing.T, raw interface{}) ([]interface{}, bool) {
	t.Helper()
	s, ok := raw.(string)
	if !ok {
		return nil, false
	}
	var arr []interface{}
	if err := json.Unmarshal([]byte(s), &arr); err != nil {
		return nil, false
	}
	return arr, true
}

func summary2995ByID(list []map[string]interface{}) map[string]map[string]interface{} {
	out := make(map[string]map[string]interface{}, len(list))
	for _, item := range list {
		id, _ := item["id"].(string)
		out[id] = item
	}
	return out
}

func TestPublicInstrumentsSummary2995(t *testing.T) {
	router, fx := sort3047Setup(t)
	seedSummary2995Extras(t)

	fxRowByID := make(map[string]sort3047Row, len(fx.Rows))
	for _, row := range fx.Rows {
		fxRowByID[row.ID] = row
	}

	modes := []string{"", PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc}
	orderMatch := true
	priceMatch := true
	keysOK := len(fx.Rows) > 0
	imagesMax1 := true
	fieldsAbsent := true
	keysCount := 0

	for _, mode := range modes {
		fullQuery := "pageSize=100&page=1"
		summaryQuery := "pageSize=100&page=1&fields=summary"
		if mode != "" {
			fullQuery += "&sort=" + mode
			summaryQuery += "&sort=" + mode
		}
		full := sort3047Get(t, router, fullQuery)
		summary := sort3047Get(t, router, summaryQuery)

		fullIDs := sort3047IDs(full)
		summaryIDs := sort3047IDs(summary)
		if !equalStringSlices(fullIDs, summaryIDs) {
			orderMatch = false
			t.Errorf("mode=%q summary/full id 序列不一致:\nfull=%v\nsum=%v", mode, fullIDs, summaryIDs)
		}
		if full.Data.Total != summary.Data.Total || full.Data.Page != summary.Data.Page || full.Data.PageSize != summary.Data.PageSize {
			orderMatch = false
			t.Errorf("mode=%q 分页元数据不一致 full=%+v summary=%+v", mode, full.Data, summary.Data)
		}
		if mode != "" {
			filtered := make([]string, 0, len(summaryIDs))
			for _, id := range summaryIDs {
				if _, ok := fxRowByID[id]; ok {
					filtered = append(filtered, id)
				}
			}
			if !equalStringSlices(filtered, fx.SortModes[mode]) {
				orderMatch = false
				t.Errorf("mode=%q summary 夹具子序列与共享夹具不一致:\n got=%v\nwant=%v", mode, filtered, fx.SortModes[mode])
			}
		}

		fullByID := summary2995ByID(full.Data.List)
		summaryByID := summary2995ByID(summary.Data.List)
		if len(full.Data.List) == 0 {
			t.Fatalf("mode=%q 响应为空", mode)
		}
		if len(summary.Data.List) == 0 {
			t.Fatalf("mode=%q summary 响应为空", mode)
		}
		keysCount = len(summary.Data.List[0])

		for _, item := range summary.Data.List {
			if !summary2995ExactKeys(item, summary2995Keys) {
				keysOK = false
				t.Errorf("summary 键集合不符: %v", item)
			}
			for _, forbidden := range summary2995Forbidden {
				if _, ok := item[forbidden]; ok {
					fieldsAbsent = false
					t.Errorf("summary 含禁止键 %s (id=%v)", forbidden, item["id"])
				}
			}
			id, _ := item["id"].(string)
			fullItem, ok := fullByID[id]
			if !ok {
				priceMatch = false
				t.Errorf("summary id=%s 不在 full 响应中", id)
				continue
			}
			for _, field := range []string{"pricing", "daily_rate_cents", "stock_status"} {
				if item[field] != fullItem[field] {
					priceMatch = false
					t.Errorf("mode=%q id=%s 字段 %s 与 full 不一致: summary=%v full=%v", mode, id, field, item[field], fullItem[field])
				}
			}
			summaryImages, okSummary := summary2995ParseImages(t, item["images"])
			fullImages, okFull := summary2995ParseImages(t, fullItem["images"])
			if !okSummary || len(summaryImages) > 1 {
				imagesMax1 = false
				t.Errorf("mode=%q id=%s summary images 非数组或超过 1 项: %v", mode, id, item["images"])
			}
			if okSummary && okFull && len(fullImages) > 0 && len(summaryImages) > 0 && summaryImages[0] != fullImages[0] {
				imagesMax1 = false
				t.Errorf("mode=%q id=%s summary 首图与 full 不一致", mode, id)
			}
			if row, isFixture := fxRowByID[id]; isFixture {
				gotPrice, priced := sort3047DisplayPrice(item)
				if row.DisplayPriceYuan == nil {
					if priced {
						priceMatch = false
						t.Errorf("mode=%q id=%s 无价夹具行被 summary 派生出价格 %v", mode, id, gotPrice)
					}
				} else if !priced || gotPrice != *row.DisplayPriceYuan {
					priceMatch = false
					t.Errorf("mode=%q id=%s summary 展示价=%v(%v) != fixture=%v", mode, id, gotPrice, priced, *row.DisplayPriceYuan)
				}
			}
		}
		// summary 保留的行必须与 full 同一集合（上面逐 id 已校验顺序/字段）。
		for id := range summaryByID {
			if _, ok := fullByID[id]; !ok {
				orderMatch = false
				t.Errorf("summary id=%s 存在于 summary 但不在 full", id)
			}
		}
	}

	// 分页：summary 与 full 的第二页 id 序列 / total / page / pageSize 相同。
	pagedFull := sort3047Get(t, router, "pageSize=10&page=2&sort=price_asc")
	pagedSummary := sort3047Get(t, router, "pageSize=10&page=2&sort=price_asc&fields=summary")
	paginationSame := equalStringSlices(sort3047IDs(pagedFull), sort3047IDs(pagedSummary)) &&
		pagedFull.Data.Total == pagedSummary.Data.Total &&
		pagedFull.Data.Page == pagedSummary.Data.Page &&
		pagedFull.Data.PageSize == pagedSummary.Data.PageSize
	if !paginationSame {
		t.Errorf("summary 分页行为与 full 不一致: full=%+v summary=%+v", pagedFull.Data, pagedSummary.Data)
	}

	// 未知 fields / fields=full → 保持 full 21 键（键集合与缺省逐字一致）。
	fullDefault := sort3047Get(t, router, "pageSize=100")
	unknownFields := sort3047Get(t, router, "pageSize=100&fields=unknown")
	namedFull := sort3047Get(t, router, "pageSize=100&fields=full")
	unknownFull := len(fullDefault.Data.List) > 0 && len(unknownFields.Data.List) > 0 && len(namedFull.Data.List) > 0 &&
		summary2995SameKeys(fullDefault.Data.List[0], unknownFields.Data.List[0]) &&
		summary2995SameKeys(fullDefault.Data.List[0], namedFull.Data.List[0]) &&
		len(unknownFields.Data.List[0]) == 21 && len(namedFull.Data.List[0]) == 21
	if !unknownFull {
		t.Errorf("未知 fields 未回退 full 21 键: unknown=%v named=%v", unknownFields.Data.List[0], namedFull.Data.List[0])
	}

	// 坏 images：非数组 jsonb object → 200 + "[]"；非法 JSON/空串直接走 helper 降级。
	summaryDefault := sort3047Get(t, router, "pageSize=100&fields=summary")
	badItem, hasBad := summary2995ByID(summaryDefault.Data.List)[summary2995BadID]
	badImagesOK := hasBad && badItem["images"] == "[]" &&
		truncatePublicInstrumentImages("{not-json") == "[]" &&
		truncatePublicInstrumentImages("") == "[]" &&
		truncatePublicInstrumentImages("{}") == "[]"
	if !badImagesOK {
		t.Errorf("坏 images 未降级: hasBad=%v item=%v", hasBad, badItem)
	}
	// 多图行 summary 必须恰好 1 张，且 full 保留 3 张（裁剪只在 summary）。
	multiItem, hasMulti := summary2995ByID(summaryDefault.Data.List)[summary2995MultiID]
	multiImages, _ := summary2995ParseImages(t, multiItem["images"])
	if !hasMulti || len(multiImages) != 1 {
		imagesMax1 = false
		t.Errorf("多图行 summary images 未截断为 1: %v", multiItem)
	}

	summary2995Emit(t, "SUMMARY_KEYS", strconv.Itoa(keysCount))
	summary2995Emit(t, "SUMMARY_SORT_ORDER_MATCH", sort3047Bool(orderMatch))
	summary2995Emit(t, "SUMMARY_PRICE_MATCH", sort3047Bool(priceMatch))
	summary2995Emit(t, "SUMMARY_IMAGES_MAX1", sort3047Bool(imagesMax1))
	summary2995Emit(t, "SUMMARY_FIELDS_ABSENT", sort3047Bool(fieldsAbsent))
	summary2995Emit(t, "SUMMARY_PAGINATION_SAME", sort3047Bool(paginationSame))
	summary2995Emit(t, "SUMMARY_UNKNOWN_FIELDS_FULL", sort3047Bool(unknownFull))
	summary2995Emit(t, "SUMMARY_BAD_IMAGES_OK", sort3047Bool(badImagesOK))

	require.True(t, keysOK, "summary 键集合断言失败")
	require.Equal(t, 10, keysCount, "summary 必须恰好 10 键")
	require.True(t, orderMatch, "summary 排序序列不一致")
	require.True(t, priceMatch, "summary 价格字段与 full/夹具不一致")
	require.True(t, imagesMax1, "summary images 必须 ≤1 且首图一致")
	require.True(t, fieldsAbsent, "summary 含禁止键")
	require.True(t, paginationSame, "summary 分页不一致")
	require.True(t, unknownFull, "未知 fields 未回退 full 21 键")
	require.True(t, badImagesOK, "坏 images 未降级")
}

func TestPublicInstrumentsSummaryGzip2995(t *testing.T) {
	_, fx := sort3047Setup(t)
	require.NotEmpty(t, fx.Rows)
	seedSummary2995Extras(t)

	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(middleware.NoCache(), middleware.Gzip())
	router.GET("/api/public/instruments", GetPublicInstruments)

	query := "fields=summary&sort=price_asc&pageSize=50&page=1"

	// 无 Accept-Encoding → 明文
	plainReq := httptest.NewRequest("GET", "/api/public/instruments?"+query, nil)
	plainW := httptest.NewRecorder()
	router.ServeHTTP(plainW, plainReq)
	plainBody := plainW.Body.Bytes()
	require.Equal(t, http.StatusOK, plainW.Code, plainBody)

	var plainResp sort3047Response
	require.NoError(t, json.Unmarshal(plainBody, &plainResp))
	require.Len(t, plainResp.Data.List, 50, "gzip 证据需要 50 条 summary 响应")

	// Accept-Encoding: gzip → 压缩
	gzReq := httptest.NewRequest("GET", "/api/public/instruments?"+query, nil)
	gzReq.Header.Set("Accept-Encoding", "gzip")
	gzW := httptest.NewRecorder()
	router.ServeHTTP(gzW, gzReq)
	require.Equal(t, http.StatusOK, gzW.Code)

	gzBody := gzW.Body.Bytes()
	encodingOK := gzW.Header().Get("Content-Encoding") == "gzip"
	varyOK := strings.Contains(strings.ToLower(gzW.Header().Get("Vary")), "accept-encoding")
	noCacheOK := strings.Contains(strings.ToLower(gzW.Header().Get("Cache-Control")), "no-store")

	var unzipped []byte
	roundTrip := false
	zr, err := gzip.NewReader(bytes.NewReader(gzBody))
	if err == nil {
		unzipped, err = io.ReadAll(zr)
		closeErr := zr.Close()
		if err == nil && closeErr == nil && bytes.Equal(unzipped, plainBody) {
			roundTrip = true
		}
	}
	if !encodingOK {
		t.Errorf("gzip 响应缺 Content-Encoding: %q", gzW.Header().Get("Content-Encoding"))
	}
	if !varyOK {
		t.Errorf("gzip 响应缺 Vary: Accept-Encoding: %q", gzW.Header().Get("Vary"))
	}
	if !noCacheOK {
		t.Errorf("gzip 响应丢失 Cache-Control no-store: %q", gzW.Header().Get("Cache-Control"))
	}
	if !roundTrip {
		t.Errorf("gzip 往返解压后与明文不一致 (plain=%d gz=%d err=%v)", len(plainBody), len(gzBody), err)
	}

	// 无头请求：无 Content-Encoding 且为明文 JSON
	noHeaderPlain := plainW.Header().Get("Content-Encoding") == "" && len(plainBody) > 0 &&
		json.Valid(plainBody)
	if !noHeaderPlain {
		t.Errorf("无 Accept-Encoding 时不应压缩，header=%q", plainW.Header().Get("Content-Encoding"))
	}

	// gzip;q=0：拒绝压缩
	q0Req := httptest.NewRequest("GET", "/api/public/instruments?"+query, nil)
	q0Req.Header.Set("Accept-Encoding", "gzip;q=0")
	q0W := httptest.NewRecorder()
	router.ServeHTTP(q0W, q0Req)
	q0Plain := q0W.Header().Get("Content-Encoding") == "" && bytes.Equal(q0W.Body.Bytes(), plainBody)
	if !q0Plain {
		t.Errorf("gzip;q=0 仍被压缩: header=%q", q0W.Header().Get("Content-Encoding"))
	}

	ratioOK := len(plainBody) > 0 && len(gzBody)*2 < len(plainBody)
	if !ratioOK {
		t.Errorf("压缩比不足: original=%d gzip=%d", len(plainBody), len(gzBody))
	}

	gzip2995Emit(t, "GZIP_ENCODING", sort3047Bool(encodingOK))
	gzip2995Emit(t, "GZIP_VARY", sort3047Bool(varyOK))
	gzip2995Emit(t, "GZIP_ROUNDTRIP_MATCH", sort3047Bool(roundTrip))
	gzip2995Emit(t, "GZIP_NO_HEADER_PLAIN", sort3047Bool(noHeaderPlain))
	gzip2995Emit(t, "GZIP_Q0_PLAIN", sort3047Bool(q0Plain))
	gzip2995Emit(t, "GZIP_RATIO_OK", sort3047Bool(ratioOK))

	require.True(t, encodingOK)
	require.True(t, varyOK)
	require.True(t, roundTrip)
	require.True(t, noHeaderPlain)
	require.True(t, q0Plain)
	require.True(t, ratioOK)
}
