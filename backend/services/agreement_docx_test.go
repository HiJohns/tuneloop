package services

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

// buildDocxFixture 生成最小可渲染 docx（只为渲染器测试；生产模板由后台上传）。
//
// document.xml 覆盖三种形态：
//   - 单 run 内的 {{order_no}} / {{customer_name}}；
//   - 被拆到两个 <w:t> 的 {{guarantor_names}}（Word 最常见的 run 拆分）；
//   - 未知占位符 {{future_token}}（必须原样保留）。
func buildDocxFixture(t *testing.T) []byte {
	t.Helper()
	document := `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
<w:p><w:r><w:t>订单号：{{order_no}}</w:t></w:r></w:p>
<w:p><w:r><w:t xml:space="preserve">承租人：</w:t></w:r><w:r><w:t>{{customer_name}}</w:t></w:r></w:p>
<w:p><w:r><w:t>担保人：{{guar</w:t></w:r><w:r><w:t>antor_names}}</w:t></w:r></w:p>
<w:p><w:r><w:t>未来字段：{{future_token}}</w:t></w:r></w:p>
</w:body></w:document>`
	header := `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>生成时间 {{generated_at}}</w:t></w:r></w:p></w:hdr>`

	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	entries := []struct {
		name string
		body string
	}{
		{"[Content_Types].xml", `<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>`},
		{"word/document.xml", document},
		{"word/header1.xml", header},
		{"word/styles.xml", `<?xml version="1.0" encoding="UTF-8"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"/>`},
	}
	for _, e := range entries {
		hdr := &zip.FileHeader{Name: e.name, Method: zip.Deflate}
		hdr.Modified = time.Date(2026, 12, 7, 0, 0, 0, 0, time.UTC)
		w, err := zw.CreateHeader(hdr)
		require.NoError(t, err)
		_, err = w.Write([]byte(e.body))
		require.NoError(t, err)
	}
	require.NoError(t, zw.Close())
	return buf.Bytes()
}

func docxPartText(t *testing.T, data []byte, name string) string {
	t.Helper()
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	require.NoError(t, err)
	for _, f := range zr.File {
		if f.Name != name {
			continue
		}
		rc, err := f.Open()
		require.NoError(t, err)
		defer rc.Close()
		var buf bytes.Buffer
		_, err = buf.ReadFrom(rc)
		require.NoError(t, err)
		return buf.String()
	}
	t.Fatalf("docx part %s not found", name)
	return ""
}

func TestRenderAgreementDocx_SubstitutionsAndSplitRuns(t *testing.T) {
	template := buildDocxFixture(t)
	values := AgreementTokenValues(AgreementTokenInput{
		OrderNo:          "YL20261207-001",
		CustomerName:     "张三",
		InstrumentSN:     "SN-0001",
		MonthlyRent:      models.FromYuan(1234.56),
		GuarantorNames:   []string{"李四", "王五"},
		GuarantorPhones:  []string{"13800000001", "13800000002"},
		GeneratedAt:      time.Date(2026, 12, 7, 10, 30, 0, 0, time.UTC),
		DepositTierLabel: "差额押金",
	})

	out, replaced, unresolved, err := RenderAgreementDocx(template, values)
	require.NoError(t, err)

	doc := docxPartText(t, out, "word/document.xml")
	require.Contains(t, doc, "YL20261207-001")
	require.Contains(t, doc, "张三")
	require.Contains(t, doc, "担保人：李四、王五")
	require.NotContains(t, doc, "guarantor_names")
	// 跨 <w:t> 拆分：首个 run 的 `{{guar` 与第二个 run 的 `antor_names}}` 都必须被清掉。
	require.NotContains(t, doc, "{{guar")
	require.NotContains(t, doc, "antor_names")

	// 未知 token 原样保留且计入 unresolved。
	require.Contains(t, doc, "{{future_token}}")
	require.Equal(t, []string{"future_token"}, unresolved)

	// 页眉同样参与替换。
	header := docxPartText(t, out, "word/header1.xml")
	require.Contains(t, header, "2026-12-07 10:30")
	require.NotContains(t, header, "{{generated_at}}")

	require.Equal(t, 1, replaced["order_no"])
	require.Equal(t, 1, replaced["customer_name"])
	require.Equal(t, 1, replaced["guarantor_names"])
	require.Equal(t, 1, replaced["generated_at"])
}

func TestRenderAgreementDocx_Deterministic(t *testing.T) {
	template := buildDocxFixture(t)
	values := AgreementTokenValues(AgreementTokenInput{
		OrderNo:      "YL20261207-002",
		CustomerName: "李雷",
		GeneratedAt:  time.Date(2026, 12, 7, 11, 0, 0, 0, time.UTC),
	})

	first, _, _, err := RenderAgreementDocx(template, values)
	require.NoError(t, err)
	second, _, _, err := RenderAgreementDocx(template, values)
	require.NoError(t, err)

	require.Equal(t, sha256.Sum256(first), sha256.Sum256(second))
	require.Equal(t, fmt.Sprintf("%x", sha256.Sum256(first)), fmt.Sprintf("%x", sha256.Sum256(second)))
}

func TestRenderAgreementDocx_RejectsNonDocx(t *testing.T) {
	_, _, _, err := RenderAgreementDocx([]byte("not a zip"), map[string]string{})
	require.Error(t, err)

	// 合法 zip 但缺 word/document.xml → 显式报错（禁止静默产出空文件）。
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("hello.txt")
	require.NoError(t, err)
	_, err = w.Write([]byte("hi"))
	require.NoError(t, err)
	require.NoError(t, zw.Close())

	_, _, _, err = RenderAgreementDocx(buf.Bytes(), map[string]string{})
	require.Error(t, err)
	require.Contains(t, err.Error(), "word/document.xml")
}

func TestExtractAgreementTokens(t *testing.T) {
	tokens, err := ExtractAgreementTokens(buildDocxFixture(t))
	require.NoError(t, err)
	require.Equal(t, []string{
		"order_no", "customer_name", "guarantor_names", "future_token", "generated_at",
	}, tokens)
}

func TestAgreementTokenValues_Formatting(t *testing.T) {
	values := AgreementTokenValues(AgreementTokenInput{
		LeaseTerm:       12,
		MonthlyRent:     models.FromYuan(1234.5),
		DepositAmount:   models.FromYuan(6000),
		GuarantorNames:  nil,
		GuarantorPhones: nil,
		GeneratedAt:     time.Date(2026, 12, 7, 9, 5, 0, 0, time.UTC),
	})
	require.Equal(t, "¥1,234.50", values["monthly_rent"])
	require.Equal(t, "¥6,000.00", values["deposit_amount"])
	require.Equal(t, "12 个月", values["lease_term"])
	require.Equal(t, "（无）", values["guarantor_names"])
	require.Equal(t, "2026-12-07 09:05", values["generated_at"])
}

func TestFormatAgreementMoney(t *testing.T) {
	cases := []struct {
		cents models.Cents
		want  string
	}{
		{models.FromYuan(0), "¥0.00"},
		{models.FromYuan(1), "¥1.00"},
		{models.FromYuan(1234567.89), "¥1,234,567.89"},
		{models.Cents(-123456), "-¥1,234.56"},
	}
	for _, c := range cases {
		require.Equal(t, c.want, FormatAgreementMoney(c.cents), "cents=%d", c.cents)
	}
}

func TestAgreementDepositTierLabel(t *testing.T) {
	require.Equal(t, "全额押金", AgreementDepositTierLabel("full"))
	require.Equal(t, "差额押金", AgreementDepositTierLabel("reduced"))
	require.Equal(t, "免押金", AgreementDepositTierLabel("zero"))
	require.Equal(t, "标准押金", AgreementDepositTierLabel(""))
	require.True(t, strings.Contains(AgreementDepositTierLabel("weird"), "押金"))
}
