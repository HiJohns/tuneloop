package services

import (
	"bytes"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/go-pdf/fpdf"

	"tuneloop-backend/assets"
)

// #3427：担保协议实例 PDF 渲染（纯 Go，fpdf + 内嵌 CJK TTF）。
//
// 设计约束（Accepted Plan D5）：
//   - 不依赖系统字体 / LibreOffice / 新依赖；
//   - 缺省使用 `assets.AgreementCJKFont`（go:embed，sha256 pin）；
//     `AGREEMENT_PDF_FONT` 可覆盖为运维提供的品牌字体路径；
//   - 字体加载失败 fail-closed（返回 error，调用方 500，禁止产出空白/英文文书）；
//   - 确定性：CreationDate/ModificationDate = meta.GeneratedAt，Producer 固定，
//     CatalogSort=true → 同一输入两次渲染字节一致（sha256 可复现，R3 冻结幂等）。

const agreementPDFFontFamily = "agreementcjk"

// AgreementPDFMeta 是渲染实例 PDF 的可追溯元信息（页脚与文档属性）。
type AgreementPDFMeta struct {
	OrderNo        string
	TemplateSHA256 string
	GeneratedAt    time.Time
}

// loadAgreementPDFFont 返回渲染用字体字节（fail-closed）。
func loadAgreementPDFFont() ([]byte, error) {
	if custom := strings.TrimSpace(os.Getenv("AGREEMENT_PDF_FONT")); custom != "" {
		data, err := os.ReadFile(custom)
		if err != nil {
			return nil, fmt.Errorf("read AGREEMENT_PDF_FONT %q: %w", custom, err)
		}
		if len(data) == 0 {
			return nil, fmt.Errorf("AGREEMENT_PDF_FONT %q is empty", custom)
		}
		return data, nil
	}
	if len(assets.AgreementCJKFont) == 0 {
		return nil, fmt.Errorf("embedded agreement CJK font is empty")
	}
	return assets.AgreementCJKFont, nil
}

// RenderAgreementPDF 把已填充的段落渲染为 A4 PDF（自动换行 / 分页）。
//
// title/version 显示在页首；meta 写入页脚（订单号 / 模板版本 / 模板 sha256 /
// 生成时间）。任何字体或排版错误经 error 返回（fail-closed）。
func RenderAgreementPDF(title string, version int, lines []string, meta AgreementPDFMeta) ([]byte, error) {
	fontBytes, err := loadAgreementPDFFont()
	if err != nil {
		return nil, fmt.Errorf("load agreement pdf font: %w", err)
	}

	generatedAt := meta.GeneratedAt
	if generatedAt.IsZero() {
		generatedAt = time.Now()
	}
	// 冻结时间截断到秒，避免纳秒差异导致重复渲染字节不同。
	generatedAt = generatedAt.Truncate(time.Second)

	pdf := fpdf.New("P", "mm", "A4", "")
	pdf.SetCatalogSort(true)
	pdf.SetProducer("TuneLoop", true)
	pdf.SetCreationDate(generatedAt)
	pdf.SetModificationDate(generatedAt)
	if title != "" {
		pdf.SetTitle(title, true)
	}
	pdf.SetAuthor("TuneLoop", true)
	pdf.SetSubject(fmt.Sprintf("agreement template v%d", version), true)
	pdf.SetCompression(true)
	pdf.SetMargins(20, 20, 20)
	pdf.SetAutoPageBreak(true, 22)

	pdf.AddUTF8FontFromBytes(agreementPDFFontFamily, "", fontBytes)
	pdf.SetFont(agreementPDFFontFamily, "", 12)
	if err := pdf.Error(); err != nil {
		return nil, fmt.Errorf("load agreement pdf font into fpdf: %w", err)
	}

	templateSHA := meta.TemplateSHA256
	if templateSHA == "" {
		templateSHA = "-"
	}
	orderNo := meta.OrderNo
	if orderNo == "" {
		orderNo = "-"
	}
	footerText := fmt.Sprintf("订单号 %s | 模板 v%d | 模板摘要 %s | 生成时间 %s",
		orderNo, version, templateSHA, generatedAt.Format("2006-01-02 15:04:05"))
	pdf.SetFooterFunc(func() {
		pdf.SetY(-15)
		pdf.SetFont(agreementPDFFontFamily, "", 8)
		pdf.SetTextColor(120, 120, 120)
		pdf.CellFormat(0, 6, footerText, "", 0, "L", false, 0, "")
		pdf.CellFormat(0, 6, fmt.Sprintf("第 %d 页", pdf.PageNo()), "", 0, "R", false, 0, "")
		pdf.SetTextColor(0, 0, 0)
	})

	pdf.AddPage()
	heading := title
	if strings.TrimSpace(heading) == "" {
		heading = "担保协议"
	}
	pdf.SetFont(agreementPDFFontFamily, "", 16)
	pdf.MultiCell(0, 9, heading, "", "C", false)
	pdf.Ln(2)
	pdf.SetFont(agreementPDFFontFamily, "", 9)
	pdf.SetTextColor(110, 110, 110)
	pdf.CellFormat(0, 5, fmt.Sprintf("模板版本 v%d", version), "", 1, "C", false, 0, "")
	pdf.SetTextColor(0, 0, 0)
	pdf.Ln(4)

	pdf.SetFont(agreementPDFFontFamily, "", 11)
	for _, line := range lines {
		text := strings.TrimRight(line, "\r\n")
		if strings.TrimSpace(text) == "" {
			pdf.Ln(2)
			continue
		}
		pdf.MultiCell(0, 6.5, text, "", "L", false)
		pdf.Ln(1)
	}

	var buf bytes.Buffer
	if err := pdf.Output(&buf); err != nil {
		return nil, fmt.Errorf("render agreement pdf: %w", err)
	}
	if buf.Len() == 0 {
		return nil, fmt.Errorf("render agreement pdf: empty output")
	}
	return buf.Bytes(), nil
}
