package services

import (
	"archive/zip"
	"bytes"
	"fmt"
	"io"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"tuneloop-backend/models"
)

// #3427：担保协议模板解析（docx → 段落文本 → 占位符填充）。
//
// 设计约束（Accepted Plan D5）：
//   - 不再重打包 docx（#3164 的 RenderAgreementDocx 已裁剪），实例统一渲染为 PDF；
//   - 模板只解析 `word/document.xml` + `word/header*`/`word/footer*` 的可见文本；
//   - 占位符按**段落级文本**匹配（Word 常把 `{{order_no}}` 拆到多个 `<w:t>` run 里）；
//   - 表格内段落按文档顺序展平（`</w:p>` 切分天然覆盖）；
//   - 未知 token 原样保留并计入 unresolved（不静默删除、不静默留空）。
//   - 盲区：图片内文字、域代码 `w:instrText` 不参与解析。

// AgreementTokenKeys 是占位符白名单（token 词表唯一源，文档与前端引用同一清单）。
var AgreementTokenKeys = []string{
	"order_no",
	"customer_name",
	"customer_phone",
	"instrument_sn",
	"instrument_category",
	"lease_term",
	"start_date",
	"end_date",
	"monthly_rent",
	"deposit_amount",
	"deposit_tier_label",
	"guarantor_names",
	"guarantor_phones",
	"tenant_name",
	"generated_at",
}

// RequiredAgreementTokens 是模板上传时必须存在的占位符（缺失 → 400/40003）。
var RequiredAgreementTokens = []string{"order_no", "customer_name"}

var agreementTokenRe = regexp.MustCompile(`\{\{([a-z0-9_]+)\}\}`)

func agreementTokenKeySet() map[string]bool {
	keys := make(map[string]bool, len(AgreementTokenKeys))
	for _, k := range AgreementTokenKeys {
		keys[k] = true
	}
	return keys
}

// isAgreementTextPart 判断 zip entry 是否参与文本解析。
func isAgreementTextPart(name string) bool {
	if name == "word/document.xml" {
		return true
	}
	if strings.HasSuffix(name, ".xml") &&
		(strings.HasPrefix(name, "word/header") || strings.HasPrefix(name, "word/footer")) {
		return true
	}
	return false
}

type agreementTextPart struct {
	name string
	xml  string
}

// agreementDocxTextParts 读取 docx 内参与解析的 XML 文本（document.xml 在前，
// header/footer 按名称排序，保证顺序确定）。
func agreementDocxTextParts(template []byte) ([]agreementTextPart, error) {
	zr, err := zip.NewReader(bytes.NewReader(template), int64(len(template)))
	if err != nil {
		return nil, fmt.Errorf("agreement docx: not a zip archive: %w", err)
	}
	byName := map[string]string{}
	hasDocument := false
	for _, f := range zr.File {
		if !isAgreementTextPart(f.Name) {
			continue
		}
		rc, openErr := f.Open()
		if openErr != nil {
			return nil, fmt.Errorf("agreement docx: open %s: %w", f.Name, openErr)
		}
		content, readErr := io.ReadAll(rc)
		rc.Close()
		if readErr != nil {
			return nil, fmt.Errorf("agreement docx: read %s: %w", f.Name, readErr)
		}
		byName[f.Name] = string(content)
		if f.Name == "word/document.xml" {
			hasDocument = true
		}
	}
	if !hasDocument {
		return nil, fmt.Errorf("agreement docx: missing word/document.xml")
	}
	parts := make([]agreementTextPart, 0, len(byName))
	parts = append(parts, agreementTextPart{name: "word/document.xml", xml: byName["word/document.xml"]})
	rest := make([]string, 0, len(byName)-1)
	for name := range byName {
		if name == "word/document.xml" {
			continue
		}
		rest = append(rest, name)
	}
	sort.Strings(rest)
	for _, name := range rest {
		parts = append(parts, agreementTextPart{name: name, xml: byName[name]})
	}
	return parts, nil
}

// agreementTextRun 是一段 `<w:t>` 的原文位置（textStart/textEnd 为内部文本区间）。
type agreementTextRun struct {
	openStart int
	textStart int
	textEnd   int
}

// findAgreementTextRuns 定位 XML 中所有 `<w:t ...>text</w:t>` 的内部文本区间。
//
// 注意：`<w:tbl>` / `<w:tc>` / `<w:tr>` 同样以 `<w:t` 开头，必须按「标签名后
// 紧跟 `>` 或空白」判定，否则会把表格标签当成文本节点。
func findAgreementTextRuns(xmlDoc string) []agreementTextRun {
	var runs []agreementTextRun
	i := 0
	for i < len(xmlDoc) {
		rel := strings.Index(xmlDoc[i:], "<w:t")
		if rel < 0 {
			break
		}
		start := i + rel
		after := start + len("<w:t")
		if after < len(xmlDoc) {
			c := xmlDoc[after]
			if c != '>' && c != ' ' && c != '\t' && c != '\n' && c != '\r' {
				i = after
				continue
			}
		} else {
			break
		}
		gt := strings.IndexByte(xmlDoc[start:], '>')
		if gt < 0 {
			break
		}
		textStart := start + gt + 1
		closeRel := strings.Index(xmlDoc[textStart:], "</w:t>")
		if closeRel < 0 {
			break
		}
		textEnd := textStart + closeRel
		runs = append(runs, agreementTextRun{openStart: start, textStart: textStart, textEnd: textEnd})
		i = textEnd + len("</w:t>")
	}
	return runs
}

// agreementSegmentTexts 返回 XML 中每个段落的可见文本（拼接段内全部 `<w:t>`）。
func agreementSegmentTexts(xmlDoc string) []string {
	var segs []string
	offset := 0
	for {
		rel := strings.Index(xmlDoc[offset:], "</w:p>")
		if rel < 0 {
			break
		}
		end := offset + rel + len("</w:p>")
		seg := xmlDoc[offset:end]
		offset = end
		runs := findAgreementTextRuns(seg)
		if len(runs) == 0 {
			continue
		}
		var b strings.Builder
		for _, r := range runs {
			b.WriteString(seg[r.textStart:r.textEnd])
		}
		text := strings.TrimSpace(b.String())
		if text != "" {
			segs = append(segs, text)
		}
	}
	return segs
}

// ExtractAgreementTokens 返回模板中出现的占位符名（去重、保持出现顺序）。
//
// 上传校验用：模板必须含 RequiredAgreementTokens。
func ExtractAgreementTokens(template []byte) ([]string, error) {
	parts, err := agreementDocxTextParts(template)
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	var tokens []string
	for _, part := range parts {
		for _, seg := range agreementSegmentTexts(part.xml) {
			for _, m := range agreementTokenRe.FindAllStringSubmatch(seg, -1) {
				if seen[m[1]] {
					continue
				}
				seen[m[1]] = true
				tokens = append(tokens, m[1])
			}
		}
	}
	return tokens, nil
}

// ParseAgreementParagraphs 把 docx 模板解析为段落文本列表（含 `{{token}}`）。
//
// 段落顺序：`word/document.xml` 段落（含表格展平）在前，header/footer 按名称
// 排序追加；空段落被跳过。纯函数、无 DB。
func ParseAgreementParagraphs(template []byte) ([]string, error) {
	parts, err := agreementDocxTextParts(template)
	if err != nil {
		return nil, err
	}
	var lines []string
	for _, part := range parts {
		lines = append(lines, agreementSegmentTexts(part.xml)...)
	}
	// 文档全是空段落时仍返回空切片（由调用方决定是否拒绝）。
	if lines == nil {
		lines = []string{}
	}
	return lines, nil
}

// FillAgreementValues 用 values 替换段落中白名单内的 `{{token}}` 占位符。
//
//   - 只替换 AgreementTokenKeys 内且 values 提供的 token；
//   - 未知 token（不在白名单）或白名单内但 values 缺失的 token 原样保留，
//     并去重排序写入 unresolved（调用方写日志，不静默删除/静默留空）。
func FillAgreementValues(lines []string, values map[string]string) (filled []string, unresolved []string) {
	allowed := agreementTokenKeySet()
	unresolvedSet := map[string]bool{}
	filled = make([]string, 0, len(lines))
	for _, line := range lines {
		out := agreementTokenRe.ReplaceAllStringFunc(line, func(match string) string {
			sub := agreementTokenRe.FindStringSubmatch(match)
			if len(sub) < 2 {
				return match
			}
			name := sub[1]
			if !allowed[name] {
				unresolvedSet[name] = true
				return match
			}
			value, ok := values[name]
			if !ok {
				unresolvedSet[name] = true
				return match
			}
			return value
		})
		filled = append(filled, out)
	}
	unresolved = make([]string, 0, len(unresolvedSet))
	for name := range unresolvedSet {
		unresolved = append(unresolved, name)
	}
	sort.Strings(unresolved)
	return filled, unresolved
}

// AgreementTokenInput 是渲染实例所需的订单要素（只读快照，不回写订单）。
type AgreementTokenInput struct {
	OrderNo            string
	CustomerName       string
	CustomerPhone      string
	InstrumentSN       string
	InstrumentCategory string
	LeaseTerm          int
	StartDate          string
	EndDate            string
	MonthlyRent        models.Cents
	DepositAmount      models.Cents
	DepositTierLabel   string
	GuarantorNames     []string
	GuarantorPhones    []string
	TenantName         string
	GeneratedAt        time.Time
}

// AgreementTokenValues 把订单要素映射为占位符值（纯函数，便于单测）。
func AgreementTokenValues(in AgreementTokenInput) map[string]string {
	generatedAt := in.GeneratedAt
	if generatedAt.IsZero() {
		generatedAt = time.Now()
	}
	leaseTerm := ""
	if in.LeaseTerm > 0 {
		leaseTerm = strconv.Itoa(in.LeaseTerm) + " 个月"
	}
	return map[string]string{
		"order_no":            in.OrderNo,
		"customer_name":       in.CustomerName,
		"customer_phone":      in.CustomerPhone,
		"instrument_sn":       in.InstrumentSN,
		"instrument_category": in.InstrumentCategory,
		"lease_term":          leaseTerm,
		"start_date":          in.StartDate,
		"end_date":            in.EndDate,
		"monthly_rent":        FormatAgreementMoney(in.MonthlyRent),
		"deposit_amount":      FormatAgreementMoney(in.DepositAmount),
		"deposit_tier_label":  in.DepositTierLabel,
		"guarantor_names":     joinOrNone(in.GuarantorNames),
		"guarantor_phones":    joinOrNone(in.GuarantorPhones),
		"tenant_name":         in.TenantName,
		"generated_at":        generatedAt.Format("2006-01-02 15:04"),
	}
}

// AgreementDepositTierLabel 返回档位中文标签（模板展示用）。
func AgreementDepositTierLabel(tier string) string {
	switch tier {
	case "full":
		return "全额押金"
	case "reduced":
		return "差额押金"
	case "zero":
		return "免押金"
	default:
		return "标准押金"
	}
}

// FormatAgreementMoney 把分格式化为 `¥1,234.56`。
func FormatAgreementMoney(c models.Cents) string {
	negative := c < 0
	value := int64(c)
	if negative {
		value = -value
	}
	yuan := value / 100
	cents := value % 100
	digits := strconv.FormatInt(yuan, 10)
	var grouped strings.Builder
	for i, d := range digits {
		if i > 0 && (len(digits)-i)%3 == 0 {
			grouped.WriteByte(',')
		}
		grouped.WriteRune(d)
	}
	sign := ""
	if negative {
		sign = "-"
	}
	return fmt.Sprintf("%s¥%s.%02d", sign, grouped.String(), cents)
}

func joinOrNone(items []string) string {
	cleaned := make([]string, 0, len(items))
	for _, item := range items {
		if v := strings.TrimSpace(item); v != "" {
			cleaned = append(cleaned, v)
		}
	}
	if len(cleaned) == 0 {
		return "（无）"
	}
	return strings.Join(cleaned, "、")
}
