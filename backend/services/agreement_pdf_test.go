package services

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

// #3427 服务层定向测试：段落装配纯函数 + PDF 确定性 + 字体缺失 fail-closed。

func ag3427Docx(t *testing.T, paragraphs ...string) []byte {
	t.Helper()
	var body strings.Builder
	for _, p := range paragraphs {
		// 模拟 Word 把占位符拆进多个 run：按 `{{` / `}}` 切分。
		parts := strings.Split(p, "{{")
		body.WriteString(`<w:p>`)
		if len(parts) == 1 {
			body.WriteString(`<w:r><w:t>` + xmlTestEsc(p) + `</w:t></w:r>`)
		} else {
			body.WriteString(`<w:r><w:t>` + xmlTestEsc(parts[0]) + `</w:t></w:r>`)
			for _, rest := range parts[1:] {
				body.WriteString(`<w:r><w:t>{{</w:t></w:r>`)
				sub := strings.SplitN(rest, "}}", 2)
				body.WriteString(`<w:r><w:t>` + xmlTestEsc(sub[0]) + `</w:t></w:r>`)
				if len(sub) == 2 {
					body.WriteString(`<w:r><w:t>}}</w:t></w:r><w:r><w:t>` + xmlTestEsc(sub[1]) + `</w:t></w:r>`)
				}
			}
		}
		body.WriteString(`</w:p>`)
	}
	xml := `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>` +
		`<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>` +
		body.String() + `</w:body></w:document>`

	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("word/document.xml")
	require.NoError(t, err)
	_, err = w.Write([]byte(xml))
	require.NoError(t, err)
	require.NoError(t, zw.Close())
	return buf.Bytes()
}

func xmlTestEsc(s string) string {
	r := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;")
	return r.Replace(s)
}

// TestAgreement3427PDFFont 是 P0 预检：fpdf + 内嵌 CJK 字体可产出中文 PDF（%PDF- 且含 /FontFile2）。
func TestAgreement3427PDFFont(t *testing.T) {
	lines := []string{"担保协议", "承租人：张三", "订单号：YL20261213-001"}
	meta := AgreementPDFMeta{OrderNo: "YL20261213-001", TemplateSHA256: strings.Repeat("a", 64), GeneratedAt: time.Unix(1765766400, 0).UTC()}
	pdf, err := RenderAgreementPDF("担保协议模板", 1, lines, meta)
	require.NoError(t, err)
	require.True(t, bytes.HasPrefix(pdf, []byte("%PDF-")), "must start with %PDF-")
	require.GreaterOrEqual(t, len(pdf), 2048, "pdf bytes must be at least 2KiB")
	require.Contains(t, string(pdf), "/FontFile2", "CJK font must be embedded")
}

func TestAgreement3427ParagraphAssembly(t *testing.T) {
	docx := ag3427Docx(t,
		"担保协议",
		"订单号：{{order_no}}，承租人：{{customer_name}}",
		"租期 {{lease_term}}，月租 {{monthly_rent}}，押金 {{deposit_amount}}",
		"担保人：{{guarantor_names}}（{{unknown_token}}）",
	)
	tokens, err := ExtractAgreementTokens(docx)
	require.NoError(t, err)
	require.Contains(t, tokens, "order_no")
	require.Contains(t, tokens, "customer_name")
	require.Contains(t, tokens, "unknown_token")

	lines, err := ParseAgreementParagraphs(docx)
	require.NoError(t, err)
	require.Len(t, lines, 4)
	require.Contains(t, lines[1], "{{order_no}}")

	values := AgreementTokenValues(AgreementTokenInput{
		OrderNo:          "YL20261213-001",
		CustomerName:     "张三",
		InstrumentSN:     "SN-42",
		LeaseTerm:        12,
		MonthlyRent:      50000,
		DepositAmount:    100000,
		GuarantorNames:   []string{"李四", "王五"},
		GuarantorPhones:  []string{"13800000002", "13800000003"},
		DepositTierLabel: AgreementDepositTierLabel("reduced"),
		GeneratedAt:      time.Unix(1765766400, 0).UTC(),
	})
	filled, unresolved := FillAgreementValues(lines, values)
	joined := strings.Join(filled, "\n")
	require.Contains(t, joined, "YL20261213-001")
	require.Contains(t, joined, "张三")
	require.Contains(t, joined, "12 个月")
	require.Contains(t, joined, "¥500.00")
	require.Contains(t, joined, "¥1,000.00")
	require.Contains(t, joined, "李四、王五")
	require.Contains(t, joined, "{{unknown_token}}")
	require.Equal(t, []string{"unknown_token"}, unresolved)
}

func TestAgreement3427PDFDeterministic(t *testing.T) {
	lines := []string{"担保协议", "承租人：张三", "订单号：YL20261213-001"}
	meta := AgreementPDFMeta{OrderNo: "YL20261213-001", TemplateSHA256: strings.Repeat("b", 64), GeneratedAt: time.Unix(1765766400, 0)}
	first, err := RenderAgreementPDF("担保协议", 1, lines, meta)
	require.NoError(t, err)
	second, err := RenderAgreementPDF("担保协议", 1, lines, meta)
	require.NoError(t, err)
	sum1 := sha256.Sum256(first)
	sum2 := sha256.Sum256(second)
	require.Equal(t, hex.EncodeToString(sum1[:]), hex.EncodeToString(sum2[:]), "same input must render identical bytes")
}

func TestAgreement3427PDFFontMissingFailClosed(t *testing.T) {
	t.Setenv("AGREEMENT_PDF_FONT", "/nonexistent/agreement-font.ttf")
	_, err := RenderAgreementPDF("担保协议", 1, []string{"正文"}, AgreementPDFMeta{OrderNo: "X", GeneratedAt: time.Unix(1, 0)})
	require.Error(t, err, "missing custom font must fail-closed")
}
