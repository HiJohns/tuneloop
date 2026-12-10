package handlers

// #3245: 测试协议档位自证 —— 同一段 SQL 在扩展协议（生产默认）上失败、在 simple
// protocol（`TestMain` 档位）上成功，证明「测试全绿」≠「生产可用」。
//
// 表达式取自 #3244 的折扣 CASE：`THEN $3` 的值槽没有类型上下文，扩展协议下
// PostgreSQL 把该槽推断成 `text`（OID 25），绑定 int 时 pgx 编码失败；simple
// protocol 把参数按文本内联，因此同一表达式不会失败。两侧成对断言才能把失败
// 归因到协议档位，而不是 SQL 本身写错。
//
// 断言 token 以 `EXT3245_TOKEN <name>=<value>` 形式 t.Logf 输出，由
// `scripts/verify-3245.sh r1` 逐项断言（缺 token 视为失败）。

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"
)

const (
	ext3245TokenPrefix = "EXT3245_TOKEN "
	// ext3245EncodeErrorFragment 是 pgx 在参数无法按推断类型编码时给出的稳定片段。
	ext3245EncodeErrorFragment = "unable to encode"
	// ext3245UntypedCaseSQL 是 #3244 的缺陷形态：`THEN $3` 无类型上下文。
	// 外层 `count(*)` 包裹避免 numeric 扫描类型干扰，只保留参数编码这一个变量。
	ext3245UntypedCaseSQL = "SELECT count(*) FROM (SELECT (CASE $1::uuid WHEN $2::uuid THEN $3 END)::numeric AS v) s"
	// ext3245CastedCaseSQL 是修复形态：值槽带显式 cast，扩展协议下按 numeric 编码。
	ext3245CastedCaseSQL = "SELECT count(*) FROM (SELECT (CASE $1::uuid WHEN $2::uuid THEN $3::numeric END)::numeric AS v) s"
)

func ext3245Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", ext3245TokenPrefix, name, value)
}

func ext3245BoolToken(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

// TestExtendedProtocol3245 依次验证：扩展档未类型化值槽必须编码失败（红）、带
// cast 必须成功（绿）、simple 档同一未类型化 SQL 必须成功（对照）。
func TestExtendedProtocol3245(t *testing.T) {
	// 确保隔离测试库 schema 就绪（与 #3244 用例共用夹具引导）。
	_ = testfixtures.SetupTestDB(t)

	ext := testutil.OpenExtendedDB(t)
	t.Logf("EXT3245_TOKEN %s", "PG_MODE="+testutil.ExtendedQueryExecMode)

	tenantA := sort3181TenantIDs["TA"]
	tenantB := sort3181TenantIDs["TB"]
	require.NotEmpty(t, tenantA, "夹具缺少租户 TA")
	require.NotEmpty(t, tenantB, "夹具缺少租户 TB")

	// 步骤 1（红）：扩展协议 + 无类型值槽 → pgx 必须报参数编码失败。
	var n int64
	err := ext.Raw(ext3245UntypedCaseSQL, tenantA, tenantB, 0).Scan(&n).Error
	untypedFails := err != nil && strings.Contains(err.Error(), ext3245EncodeErrorFragment)
	ext3245Emit(t, "UNTYPED_FAILS", ext3245BoolToken(untypedFails))
	if err == nil {
		t.Fatalf("未类型化的值槽在扩展协议连接上竟然成功（说明连接不是扩展协议）: n=%d", n)
	}
	require.True(t, untypedFails, "扩展协议的报错不是参数编码失败（无法归因到类型推断）: %v", err)

	// 步骤 2（绿）：同一表达式补显式 cast → 扩展协议下必须成功。
	n = 0
	err = ext.Raw(ext3245CastedCaseSQL, tenantA, tenantB, 0).Scan(&n).Error
	castOK := err == nil && n == 1
	ext3245Emit(t, "CAST_OK", ext3245BoolToken(castOK))
	require.NoError(t, err, "显式 cast 的表达式在扩展协议连接上应成功")
	require.EqualValues(t, 1, n, "CASE 表达式应返回 1 行")

	// 步骤 3（对照）：TestMain 的 simple 档全局池上，同一未类型化 SQL 必须成功。
	// 这条断言把「失败原因 = 协议档位」钉死：SQL 文本没有写错。
	n = 0
	err = database.GetDB().Raw(ext3245UntypedCaseSQL, tenantA, tenantB, 0).Scan(&n).Error
	simpleOK := err == nil && n == 1
	ext3245Emit(t, "SIMPLE_UNTYPED_OK", ext3245BoolToken(simpleOK))
	require.NoError(t, err, "simple protocol 下同一未类型化 SQL 应成功（对照失败）")
	require.EqualValues(t, 1, n, "CASE 表达式应返回 1 行")
}
