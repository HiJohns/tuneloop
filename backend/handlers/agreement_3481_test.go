package handlers

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// #3481 定向测试：AgreementRequirementFor 模板选择的确定性。
//
// 覆盖三种缺陷形态（计划 R1–R3）：
//   - R1 档位优先：档位模板与 `all` 同时启用时，`all` 的高版本不得压过档位模板；
//   - R2 同版本平局：`tier` 与 `all` 同版本并存、且两种插入顺序相反时结果恒定；
//   - R3 存量豁免不遮蔽：最高版本候选因 `enabled_at` 晚于订单而不适用时，
//     必须回退到次高但适用的候选；全不适用返回 not_required；DB 错误 fail-closed。
//
// 契约 token 由用例以 `#3481 NAME=VALUE` 打印（`t.Logf`），证据 runner
// （scripts/verify-3481.sh）抓取后写入 docs/evidence/3481/R*.txt；
// token 的唯一源是计划（docs/evidence/3481/plan.md）的 Evidence Contract。
//
// 夹具契约：数据访问只经 testfixtures.SetupTestDB(t)（禁止自建连接 / 局部 DDL / TRUNCATE）；
// 用例间清库用 testfixtures.ResetTestDB(t)。
//
// 说明：`AgreementRequirementFor` 只读取传入的 order 结构体（不查 orders 表），
// 这里仍落库订单行 + 其 NOT NULL 外键父行（tenant/user/instrument），保证夹具与
// 生产数据形态一致（订单行真实存在，`created_at` 显式指定）。

type ag3481Fixture struct {
	db           *gorm.DB
	t0           time.Time
	tenantID     string
	orgID        string
	userID       string
	instrumentID string
	seq          int
}

func ag3481Setup(t *testing.T) *ag3481Fixture {
	t.Helper()
	// t0 为 24h 前；R1/R2 的订单创建于 t0+2h（晚于两个候选的 enabled_at，均适用），
	// R3 的订单创建于 t0（早于 t0+48h 的晚启用模板 → 存量豁免不适用）。
	f := &ag3481Fixture{db: testfixtures.SetupTestDB(t)}
	f.t0 = time.Now().UTC().Add(-24 * time.Hour).Truncate(time.Second)
	f.seedGraph(t)
	return f
}

// seedGraph 创建 orders 的 NOT NULL 外键父行（tenant / user / instrument）。
// `testfixtures.ResetTestDB(t)` 会清空全部业务表，清库后需重新调用。
func (f *ag3481Fixture) seedGraph(t *testing.T) {
	t.Helper()
	f.tenantID = uuid.New().String()
	f.orgID = uuid.New().String()
	f.userID = uuid.New().String()
	f.instrumentID = uuid.New().String()
	require.NoError(t, f.db.Create(&models.Tenant{
		ID: f.tenantID, Name: "协议模板选择商户", Status: "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.User{
		ID: f.userID, IAMSub: uuid.New().String(), TenantID: f.tenantID, OrgID: f.orgID,
		Username: "ag3481-customer", Name: "顾客甲", Phone: "13800000301", Status: "active",
	}).Error)
	require.NoError(t, f.db.Create(&models.Instrument{
		ID: f.instrumentID, TenantID: f.tenantID, SN: "AG3481-SN-001",
		CategoryName: "吉他", StockStatus: "available",
	}).Error)
}

// order 落一条 `reserved` 订单（协议要求状态之一），`created_at` 显式指定。
func (f *ag3481Fixture) order(t *testing.T, tier string, createdAt time.Time) models.Order {
	t.Helper()
	f.seq++
	order := models.Order{
		ID: uuid.New().String(), TenantID: f.tenantID, OrgID: f.orgID, UserID: f.userID,
		InstrumentID: f.instrumentID, Level: "standard", LeaseTerm: 12,
		Status: "reserved", DepositTier: tier,
		OrderNo:     "YL20261215-" + strings.ToUpper(uuid.New().String()[:6]),
		MonthlyRent: models.FromYuan(500), Deposit: models.FromYuan(1000),
		CreatedAt: createdAt,
	}
	require.NoError(t, f.db.Create(&order).Error)
	return order
}

// template 直接落一条启用模板（模板管理端点属 #3427，本单不实现）。
func (f *ag3481Fixture) template(t *testing.T, scopeValue string, version int, enabledAt *time.Time) models.AgreementTemplate {
	t.Helper()
	tpl := models.AgreementTemplate{
		ID: uuid.New().String(), ScopeType: models.AgreementScopeTypeDepositTier,
		ScopeValue: scopeValue, Version: version, Title: "担保协议模板",
		StorageKey: "agreement_template_3481.docx", FileName: "template.docx",
		FileSize: 1024, FileSHA256: strings.Repeat("b", 64),
		IsEnabled: true, EnabledAt: enabledAt,
		CreatedAt: f.t0, UpdatedAt: f.t0,
	}
	require.NoError(t, f.db.Create(&tpl).Error)
	return tpl
}

func ag3481Flag(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// TestAgreement3481TierPriority（R1）：档位模板优先于 `all`，即使 `all` 版本更高。
func TestAgreement3481TierPriority(t *testing.T) {
	f := ag3481Setup(t)
	// 订单创建晚于两个模板的 enabled_at，使 tier v1 与 all v2 都通过 D4 存量豁免
	// 过滤并真正进入排序（否则只剩一个适用候选，档位优先比较器不参与决策）。
	order := f.order(t, models.DepositTierReduced, f.t0.Add(2*time.Hour))

	tierEnabled := f.t0
	allEnabledLater := f.t0.Add(time.Hour)
	tierTpl := f.template(t, models.DepositTierReduced, 1, &tierEnabled)
	allTpl := f.template(t, models.AgreementScopeValueAll, 2, &allEnabledLater)

	chosen, required, err := AgreementRequirementFor(f.db, &order)
	require.NoError(t, err)
	require.NotNil(t, chosen)

	tierSelected := ag3481Flag(chosen.ID == tierTpl.ID &&
		chosen.ScopeValue == models.DepositTierReduced && chosen.Version == 1)
	allIgnored := ag3481Flag(chosen.ID != allTpl.ID)
	t.Logf("#3481 R1_TIER_SELECTED=%d", tierSelected)
	t.Logf("#3481 R1_ALL_V2_IGNORED=%d", allIgnored)
	t.Logf("#3481 R1_REQUIRED=%d", ag3481Flag(required))
	t.Logf("#3481 R1_DONE=1")

	require.Equal(t, 1, tierSelected, "档位模板必须优先于 all（got scope=%s version=%d）", chosen.ScopeValue, chosen.Version)
	require.Equal(t, 1, allIgnored, "all v2 不得被选中")
	require.True(t, required)
}

// TestAgreement3481TieDeterminism（R2）：tier 与 all 同版本并存时，两种插入顺序 + 重复调用结果恒定。
func TestAgreement3481TieDeterminism(t *testing.T) {
	f := ag3481Setup(t)

	// 组 1：先插 `all` v1，再插档位 v1（且 `all` 的 enabled_at 更晚——若缺档位优先键，
	// enabled_at 次级排序会把 `all` 排到前面）。订单创建晚于两个模板的 enabled_at，
	// 保证两候选都通过 D4 过滤并进入排序。
	orderA := f.order(t, models.DepositTierReduced, f.t0.Add(2*time.Hour))
	allEnabled := f.t0.Add(time.Minute)
	tierEnabled := f.t0
	f.template(t, models.AgreementScopeValueAll, 1, &allEnabled)
	tierA := f.template(t, models.DepositTierReduced, 1, &tierEnabled)

	firstA := ""
	stableA := 1
	orderIndependent := 1
	for i := 0; i < 10; i++ {
		chosen, required, err := AgreementRequirementFor(f.db, &orderA)
		require.NoError(t, err)
		require.True(t, required)
		require.NotNil(t, chosen)
		if i == 0 {
			firstA = chosen.ID
		} else if chosen.ID != firstA {
			stableA = 0
		}
		if chosen.ID != tierA.ID {
			orderIndependent = 0
		}
	}

	// 组 2：清库后反向插入（先档位 v1，后 `all` v1）。
	testfixtures.ResetTestDB(t)
	f.seedGraph(t)
	orderB := f.order(t, models.DepositTierReduced, f.t0.Add(2*time.Hour))
	tierB := f.template(t, models.DepositTierReduced, 1, &tierEnabled)
	f.template(t, models.AgreementScopeValueAll, 1, &allEnabled)

	stableB := 1
	firstB := ""
	for i := 0; i < 10; i++ {
		chosen, required, err := AgreementRequirementFor(f.db, &orderB)
		require.NoError(t, err)
		require.True(t, required)
		require.NotNil(t, chosen)
		if i == 0 {
			firstB = chosen.ID
		} else if chosen.ID != firstB {
			stableB = 0
		}
		if chosen.ID != tierB.ID {
			orderIndependent = 0
		}
	}

	repeatStable := ag3481Flag(stableA == 1 && stableB == 1)
	t.Logf("#3481 R2_ORDER_INDEPENDENT=%d", orderIndependent)
	t.Logf("#3481 R2_REPEAT_STABLE=%d", repeatStable)
	t.Logf("#3481 R2_DONE=1")

	require.Equal(t, 1, orderIndependent, "两种插入顺序都必须选中档位模板")
	require.Equal(t, 1, repeatStable, "同一候选集的重复调用必须返回同一模板")
}

// TestAgreement3481ApplicableNotShadowed（R3）：存量豁免不适用的候选不得遮蔽适用候选；
// 全不适用 → not_required；DB 错误 → fail-closed。
//
// 注意：`agreement_templates` 上的 `uq_agreement_templates_single_enabled` 部分唯一索引
// 允许「同一 scope_value 只有一个启用版本」，因此每个场景用独立候选集
// （ResetTestDB + 重新 seed）。
func TestAgreement3481ApplicableNotShadowed(t *testing.T) {
	f := ag3481Setup(t)
	early := f.t0
	late := f.t0.Add(48 * time.Hour) // 晚于订单创建 → 存量豁免不适用

	// 场景 ①：档位模板更高版本但晚启用（不适用）→ 必须回退到 all v1（适用）。
	order := f.order(t, models.DepositTierReduced, f.t0)
	f.template(t, models.DepositTierReduced, 2, &late)
	allV1 := f.template(t, models.AgreementScopeValueAll, 1, &early)

	chosen, required, err := AgreementRequirementFor(f.db, &order)
	require.NoError(t, err)
	require.NotNil(t, chosen)
	fallbackScopeAll := ag3481Flag(chosen.ID == allV1.ID &&
		chosen.ScopeValue == models.AgreementScopeValueAll && chosen.Version == 1)
	require.True(t, required)

	// 场景 ②：all v2 晚启用（不适用）+ 档位 v1 适用 → 必须选档位 v1，而不是 not_required。
	testfixtures.ResetTestDB(t)
	f.seedGraph(t)
	order2 := f.order(t, models.DepositTierReduced, f.t0)
	tierV1 := f.template(t, models.DepositTierReduced, 1, &early)
	f.template(t, models.AgreementScopeValueAll, 2, &late)

	chosen2, required2, err := AgreementRequirementFor(f.db, &order2)
	require.NoError(t, err)
	require.NotNil(t, chosen2)
	fallbackApplicable := ag3481Flag(chosen2.ID == tierV1.ID && required2)

	// 场景 ③：订单早于唯一的启用模板（全部不适用）→ not_required。
	testfixtures.ResetTestDB(t)
	f.seedGraph(t)
	staleOrder := f.order(t, models.DepositTierReduced, f.t0.Add(-100*time.Hour))
	f.template(t, models.DepositTierReduced, 2, &late)

	chosen3, required3, err := AgreementRequirementFor(f.db, &staleOrder)
	require.NoError(t, err)
	noApplicableNotRequired := ag3481Flag(chosen3 == nil && !required3)

	// 场景 ④：DB 错误必须经 error 通道上报，不得当成 not_required（fail-closed）。
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	chosen4, required4, err4 := AgreementRequirementFor(f.db.WithContext(ctx), &staleOrder)
	failClosed := ag3481Flag(err4 != nil && chosen4 == nil && !required4)

	t.Logf("#3481 R3_FALLBACK_APPLICABLE=%d", fallbackApplicable)
	t.Logf("#3481 R3_FALLBACK_SCOPE_ALL=%d", fallbackScopeAll)
	t.Logf("#3481 R3_NO_APPLICABLE_NOT_REQUIRED=%d", noApplicableNotRequired)
	t.Logf("#3481 R3_FAIL_CLOSED_ERROR=%d", failClosed)
	t.Logf("#3481 R3_DONE=1")

	require.Equal(t, 1, fallbackScopeAll, "最高版本不适用时必须回退到适用的 all 模板")
	require.Equal(t, 1, fallbackApplicable, "适用候选存在时必须返回它（不得返回 not_required）")
	require.Equal(t, 1, noApplicableNotRequired, "全部不适用时必须返回 not_required")
	require.Equal(t, 1, failClosed, "DB 错误必须经 error 通道上报")
}
