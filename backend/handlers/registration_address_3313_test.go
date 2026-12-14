package handlers

// #3313: 两阶段注册提交的收货地址必须落 user_addresses（此前只停在
// registration_sessions.form_data，注册完成后「我的 → 收货地址」为空）。
//
// 用例覆盖 Accepted Plan 的 R1–R5，全部走真实生产入口
// （applySideEffects → completeRegistrationFromSession，事务内）与真实 Postgres：
//   R1 落库 + 字段映射 + 首条默认
//   R2 回调重放 / 建户前已有同地址 → 不产生重复行
//   R3 未填地址 → 不建行，会话照常 completed
//   R4 地址写库失败 → savepoint 隔离，不阻断建户 + 审计留痕
//   R5 is_default 仅在用户无地址时置真
//
// 每个用例把机器可判定的 TOKEN 打到 stdout，由 scripts/verify-3313.sh 抽取。
//
// #3363（夹具契约，见 AGENTS.md「测试夹具契约」）：R4 的写库失败注入不再删表/重建表
// （局部 DDL 会让后续用例依赖本用例的重建时序）。改为对 `user_addresses` 的 INSERT
// 注入 Postgres 侧真实错误（detail 越过 varchar(500) → SQLSTATE 22001）：事务因此进入
// aborted 态，savepoint 隔离仍被真实检验，且测试库结构全程不变。

import (
	"fmt"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

const regAddrTestTenant = "00000000-0000-0000-0000-000000000000"

// regAddrScenario 是一次「会话 + 预留本地用户 + 已支付记录」的最小现场。
type regAddrScenario struct {
	Session     models.RegistrationSession
	LocalUserID string
	Record      models.OrderPaymentRecord
	Now         time.Time
}

// setupRegAddrScenario 复用既有注册夹具口径（seedSession 的形状），但把 form 参数化，
// 以便携带 address；IAM 侧用既有 register mock（激活 + wx-bind + customer 角色）。
func setupRegAddrScenario(t *testing.T, db *gorm.DB, form registerForm) regAddrScenario {
	t.Helper()
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	iamUserID := uuid.New().String()
	srv := newRegisterMockServer(t, iamUserID, form.Name)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	localUserID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID:                 localUserID,
		IAMSub:             iamUserID,
		TenantID:           regAddrTestTenant,
		OrgID:              regAddrTestTenant,
		Username:           form.Phone,
		Name:               form.Name,
		Phone:              form.Phone,
		Role:               "USER",
		Status:             "init",
		IsProfileCompleted: true,
	}).Error)

	sessionID := uuid.New().String()
	openID := "openid-addr-" + sessionID[:8]
	exchangeToken := "exchange-addr-" + sessionID[:8]
	session := models.RegistrationSession{
		ID:            sessionID,
		OpenID:        openID,
		ExchangeToken: exchangeToken,
		IAMUserID:     &iamUserID,
		LocalUserID:   &localUserID,
		FormData:      marshalForm(form),
		Amount:        models.FromYuan(99),
		Status:        "pending",
	}
	require.NoError(t, db.Create(&session).Error)

	record := models.OrderPaymentRecord{
		ID:         uuid.New().String(),
		TenantID:   regAddrTestTenant,
		UserID:     iamUserID,
		OrderType:  "membership",
		OutTradeNo: strPtr("msess-" + sessionID[:13]),
		Amount:     models.FromYuan(99),
		Type:       "payment",
		Status:     "paid",
		SessionID:  &session.ID,
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	require.NoError(t, db.Create(&record).Error)

	return regAddrScenario{Session: session, LocalUserID: localUserID, Record: record, Now: time.Now()}
}

// runRegAddrSideEffects 走生产事务边界（applySideEffectsAndRecord 的 tx 语义）：
// 地址落库与建户/会话完成必须在同一事务内提交。
func runRegAddrSideEffects(t *testing.T, db *gorm.DB, rec *models.OrderPaymentRecord, now time.Time) error {
	t.Helper()
	return db.Transaction(func(tx *gorm.DB) error {
		return applySideEffects(tx, rec, now)
	})
}

func regAddrRows(t *testing.T, db *gorm.DB, userID string) []models.UserAddress {
	t.Helper()
	var rows []models.UserAddress
	require.NoError(t, db.Where("user_id = ?", userID).Order("created_at ASC").Find(&rows).Error)
	return rows
}

func regAddrSessionStatus(t *testing.T, db *gorm.DB, sessionID string) string {
	t.Helper()
	var session models.RegistrationSession
	require.NoError(t, db.Where("id = ?", sessionID).First(&session).Error)
	return session.Status
}

func regAddrAuditRows(t *testing.T, db *gorm.DB, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", registrationAddressAuditAction, userID).
		Count(&n).Error)
	return n
}

// regAddrAuditDetails 只读取该用户最近一条地址审计行的 details（jsonb 文本）。
func regAddrAuditDetails(t *testing.T, db *gorm.DB, userID string) string {
	t.Helper()
	var row models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", registrationAddressAuditAction, userID).
		Order("created_at DESC").First(&row).Error)
	if row.Details == nil {
		return ""
	}
	return *row.Details
}

// regAddrInjectAddressWriteFailure 让 `user_addresses` 的 INSERT 在 Postgres 侧真实失败
// （detail 越过 varchar(500) → SQLSTATE 22001），使所在事务进入 aborted 态 —— 这正是
// savepoint 隔离必须生效的场景。#3363：禁用局部 DDL（不删表、不重建表），失败注入只借
// `Create` 回调改一列，测试库结构全程不变。
//
// 返回值是「注入命中次数」读取器：调用方必须断言命中恰一次，否则「注入静默失效 + 恰好
// 没有地址行」会被误判为红（假绿）。
func regAddrInjectAddressWriteFailure(t *testing.T, db *gorm.DB) func() int32 {
	t.Helper()
	var fires int32
	const cbName = "test:inject3313_user_address_write"
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register(cbName, func(tx *gorm.DB) {
		if tx.Statement == nil || tx.Statement.Schema == nil || tx.Statement.Schema.Table != "user_addresses" {
			return
		}
		addr, ok := tx.Statement.Dest.(*models.UserAddress)
		if !ok {
			return
		}
		atomic.AddInt32(&fires, 1)
		addr.Detail = strings.Repeat("x", 501) // varchar(500) 越界 → 22001（value too long）
	}))
	t.Cleanup(func() { _ = db.Callback().Create().Remove(cbName) })
	return func() int32 { return atomic.LoadInt32(&fires) }
}

func regAddrToken(name string, value int64) {
	fmt.Printf("%s=%d\n", name, value)
}

func regAddrBoolToken(v bool) int64 {
	if v {
		return 1
	}
	return 0
}

// R1: 两阶段建户落地址（字段映射 + 首条为默认）。
func TestRegistrationAddress3313R1Persist(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	form := registerForm{
		Nickname: "微信用户",
		Name:     "测试会员",
		Phone:    "13800139000",
		Address: map[string]interface{}{
			"province":    "上海市",
			"city":        "徐汇区",
			"district":    "",
			"detail":      "五角场",
			"postal_code": "200001",
		},
	}
	sc := setupRegAddrScenario(t, db, form)
	require.NoError(t, runRegAddrSideEffects(t, db, &sc.Record, sc.Now))

	rows := regAddrRows(t, db, sc.LocalUserID)
	regAddrToken("REG_ADDR_PERSISTED", int64(len(rows)))
	regAddrToken("REG_ADDR_IS_DEFAULT", regAddrBoolToken(len(rows) == 1 && rows[0].IsDefault))
	require.Len(t, rows, 1, "form_data.address must be persisted to user_addresses")

	row := rows[0]
	assert.Equal(t, form.Name, row.RecipientName, "recipient_name falls back to the form name")
	assert.Equal(t, form.Phone, row.Phone, "phone comes from the registration form")
	assert.Equal(t, "上海市", row.Province)
	assert.Equal(t, "徐汇区", row.City)
	assert.Equal(t, "", row.District, "district is optional (D2)")
	assert.Equal(t, "五角场", row.Detail)
	assert.Equal(t, "200001", row.PostalCode)
	assert.True(t, row.IsDefault, "the first address of a new user is the default one")
	assert.Equal(t, "completed", regAddrSessionStatus(t, db, sc.Session.ID))
}

// R2: 回调重放 / 已存在同地址 → 恒为 1 行。
func TestRegistrationAddress3313R2ReplayIdempotent(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	form := registerForm{
		Nickname: "微信用户",
		Name:     "测试会员",
		Phone:    "13800139001",
		Address: map[string]interface{}{
			"province":    "上海市",
			"city":        "徐汇区",
			"detail":      "五角场",
			"postal_code": "200001",
		},
	}

	// 路径 A：首次完成后再重放同一支付记录（会话已 completed → 不重复建户）。
	scA := setupRegAddrScenario(t, db, form)
	require.NoError(t, runRegAddrSideEffects(t, db, &scA.Record, scA.Now))
	rowsA := int64(len(regAddrRows(t, db, scA.LocalUserID)))
	require.NoError(t, runRegAddrSideEffects(t, db, &scA.Record, scA.Now.Add(time.Minute)))
	rowsA = int64(len(regAddrRows(t, db, scA.LocalUserID)))

	// 路径 B：建户前该用户已有同一地址（recipient/phone/detail 相同）→ 去重跳过。
	scB := setupRegAddrScenario(t, db, form)
	require.NoError(t, db.Create(&models.UserAddress{
		ID:            uuid.New().String(),
		UserID:        scB.LocalUserID,
		RecipientName: form.Name,
		Phone:         form.Phone,
		Province:      "上海市",
		City:          "徐汇区",
		Detail:        "五角场",
		PostalCode:    "200001",
		IsDefault:     true,
		CreatedAt:     time.Now(),
		UpdatedAt:     time.Now(),
	}).Error)
	require.NoError(t, runRegAddrSideEffects(t, db, &scB.Record, scB.Now))
	rowsB := int64(len(regAddrRows(t, db, scB.LocalUserID)))

	worst := rowsA
	if rowsB > worst {
		worst = rowsB
	}
	regAddrToken("REG_ADDR_REPLAY_ROWS", worst)

	require.Equal(t, int64(1), rowsA, "replaying a completed session must not add a row")
	require.Equal(t, int64(1), rowsB, "an already existing identical address must not be duplicated")
}

// R3: 未填地址 → 不建行，注册照常完成，且无失败审计行。
func TestRegistrationAddress3313R3SkippedWhenAbsent(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	form := registerForm{Nickname: "微信用户", Name: "测试会员", Phone: "13800139002"}
	sc := setupRegAddrScenario(t, db, form)
	require.NoError(t, runRegAddrSideEffects(t, db, &sc.Record, sc.Now))

	rows := regAddrRows(t, db, sc.LocalUserID)
	regAddrToken("REG_ADDR_ABSENT_ROWS", int64(len(rows)))
	regAddrToken("REG_ADDR_ABSENT_AUDIT_ROWS", regAddrAuditRows(t, db, sc.LocalUserID))

	require.Empty(t, rows, "no address submitted → no row")
	assert.Equal(t, "completed", regAddrSessionStatus(t, db, sc.Session.ID), "registration still completes")
	assert.Equal(t, int64(0), regAddrAuditRows(t, db, sc.LocalUserID), "skipping is not a failure")
}

// R4: 地址写库失败不阻断已支付建户 + 审计留痕（savepoint 隔离）。
func TestRegistrationAddress3313R4FailureIsolated(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	form := registerForm{
		Nickname: "微信用户",
		Name:     "测试会员",
		Phone:    "13800139003",
		Address: map[string]interface{}{
			"province": "上海市",
			"city":     "徐汇区",
			"detail":   "五角场",
		},
	}
	sc := setupRegAddrScenario(t, db, form)

	// #3363：失败注入落在 Postgres 侧（detail 越过 varchar(500) → 22001），
	// 不用删表/重建表（夹具契约禁止局部 DDL）。
	fires := regAddrInjectAddressWriteFailure(t, db)

	err := runRegAddrSideEffects(t, db, &sc.Record, sc.Now)
	regAddrToken("REG_ADDR_FAIL_BLOCKED", regAddrBoolToken(err != nil))
	auditRows := regAddrAuditRows(t, db, sc.LocalUserID)
	regAddrToken("REG_ADDR_FAIL_AUDIT_ROWS", auditRows)
	details := regAddrAuditDetails(t, db, sc.LocalUserID)
	regAddrToken("REG_ADDR_FAIL_DB_ERROR", regAddrBoolToken(strings.Contains(details, "SQLSTATE 22001")))

	require.Equal(t, int32(1), fires(), "the write-failure injection must hit exactly once")
	require.Empty(t, regAddrRows(t, db, sc.LocalUserID), "the address row must not be persisted")
	require.NoError(t, err, "an optional address failure must not roll back the paid registration")
	assert.Equal(t, "completed", regAddrSessionStatus(t, db, sc.Session.ID), "session still completes")
	assert.Equal(t, int64(1), auditRows, "the failure must leave exactly one audit row")
	assert.Contains(t, details, "SQLSTATE 22001", "the failure must come from Postgres, not from the GORM layer")
}

// R5: is_default 仅在用户无地址时置真（第二条不抢默认，也不改写既有行）。
func TestRegistrationAddress3313R5DefaultFlag(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	// 场景 A：新用户首条地址 → 默认。
	formA := registerForm{
		Nickname: "微信用户",
		Name:     "测试会员",
		Phone:    "13800139004",
		Address: map[string]interface{}{
			"province": "上海市",
			"city":     "徐汇区",
			"detail":   "五角场",
		},
	}
	scA := setupRegAddrScenario(t, db, formA)
	require.NoError(t, runRegAddrSideEffects(t, db, &scA.Record, scA.Now))
	rowsA := regAddrRows(t, db, scA.LocalUserID)
	require.Len(t, rowsA, 1)
	regAddrToken("REG_ADDR_FIRST_DEFAULT", regAddrBoolToken(rowsA[0].IsDefault))

	// 场景 B：用户已有一条非默认地址 → 新行保持非默认，既有行不被改写。
	formB := registerForm{
		Nickname: "微信用户",
		Name:     "测试会员",
		Phone:    "13800139005",
		Address: map[string]interface{}{
			"province": "上海市",
			"city":     "徐汇区",
			"detail":   "五角场",
		},
	}
	scB := setupRegAddrScenario(t, db, formB)
	existingID := uuid.New().String()
	require.NoError(t, db.Create(&models.UserAddress{
		ID:            existingID,
		UserID:        scB.LocalUserID,
		RecipientName: "既有收件人",
		Phone:         "13900139000",
		Province:      "北京市",
		City:          "东城区",
		Detail:        "其他地址",
		IsDefault:     false,
		CreatedAt:     time.Now(),
		UpdatedAt:     time.Now(),
	}).Error)
	require.NoError(t, runRegAddrSideEffects(t, db, &scB.Record, scB.Now))

	rowsB := regAddrRows(t, db, scB.LocalUserID)
	require.Len(t, rowsB, 2, "the new address is appended next to the existing one")
	var newRow models.UserAddress
	for _, row := range rowsB {
		if row.ID != existingID {
			newRow = row
		}
	}
	require.NotEmpty(t, newRow.ID, "the newly persisted row must exist")
	regAddrToken("REG_ADDR_SECOND_DEFAULT", regAddrBoolToken(newRow.IsDefault))

	assert.False(t, newRow.IsDefault, "a non-first address must not become the default")
	for _, row := range rowsB {
		if row.ID == existingID {
			assert.False(t, row.IsDefault, "the existing row keeps its own is_default")
		}
	}
}
