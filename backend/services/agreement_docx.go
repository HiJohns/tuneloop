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

// #3164：担保协议实例渲染（docx 占位符填充）。
//
// 设计约束（Accepted Plan D2）：
//   - 只接受 `.docx`（zip + `word/document.xml`）；PDF 模板/实例不在本单；
//   - 占位符按**段落级文本**匹配：Word 常把 `{{order_no}}` 拆到多个 `<w:t>`
//     （run 拆分）里，逐 run 匹配会漏替换——本实现把段落内所有 `<w:t>` 拼接后
//     定位 token，再按字符归属把替换写回**首个 run** 并删除后续 run 中属于该
//     token 的字符；
//   - 未知 token 原样保留并计入 `unresolved`（不静默删除、不静默留空）；
//   - 重打包沿用原 entry 的 Name/Method/Modified 与顺序 → 同一输入两次渲染
//     字节一致（sha256 可复现，R2 合同行）。
//
// 盲区（与计划一致，模板作者需规避）：图片内文字、域代码 `w:instrText`
// 不在 `w:t` 中，不参与替换。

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

// isAgreementTextPart 判断 zip entry 是否参与占位符替换。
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

// agreementDocxParts 返回 docx 内所有参与替换的 XML 原文（key = zip entry 名）。
func agreementDocxParts(template []byte) (map[string]string, *zip.Reader, error) {
	zr, err := zip.NewReader(bytes.NewReader(template), int64(len(template)))
	if err != nil {
		return nil, nil, fmt.Errorf("agreement docx: not a zip archive: %w", err)
	}
	parts := map[string]string{}
	hasDocument := false
	for _, f := range zr.File {
		if !isAgreementTextPart(f.Name) {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			return nil, nil, fmt.Errorf("agreement docx: open %s: %w", f.Name, err)
		}
		content, err := io.ReadAll(rc)
		rc.Close()
		if err != nil {
			return nil, nil, fmt.Errorf("agreement docx: read %s: %w", f.Name, err)
		}
		parts[f.Name] = string(content)
		if f.Name == "word/document.xml" {
			hasDocument = true
		}
	}
	if !hasDocument {
		return nil, nil, fmt.Errorf("agreement docx: missing word/document.xml")
	}
	return parts, zr, nil
}

// ExtractAgreementTokens 返回模板中出现的占位符名（去重、保持出现顺序）。
//
// 上传校验用：模板必须含 RequiredAgreementTokens。
func ExtractAgreementTokens(template []byte) ([]string, error) {
	parts, _, err := agreementDocxParts(template)
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	var tokens []string
	for _, name := range []string{"word/document.xml"} {
		collectAgreementTokens(parts[name], seen, &tokens)
	}
	// headers/footers 只在存在时补充（顺序稳定：按 name 排序）。
	var rest []string
	for name := range parts {
		if name == "word/document.xml" {
			continue
		}
		rest = append(rest, name)
	}
	sort.Strings(rest)
	for _, name := range rest {
		collectAgreementTokens(parts[name], seen, &tokens)
	}
	return tokens, nil
}

// walkAgreementSegments 按段落（`</w:p>`）切分 XML，对每段调用 fn。
//
// `</w:pPr>` / `</w:pStyle>` 不会匹配 `</w:p>`，因此这里只按真正的段落边界切分。
func walkAgreementSegments(xmlDoc string, fn func(segment string) string) string {
	var out strings.Builder
	prev := 0
	offset := 0
	found := false
	for {
		rel := strings.Index(xmlDoc[offset:], "</w:p>")
		if rel < 0 {
			break
		}
		end := offset + rel + len("</w:p>")
		found = true
		out.WriteString(fn(xmlDoc[prev:end]))
		prev = end
		offset = end
	}
	if !found {
		return fn(xmlDoc)
	}
	if prev < len(xmlDoc) {
		out.WriteString(fn(xmlDoc[prev:]))
	}
	return out.String()
}

// agreementSegmentTexts 返回 XML 中每个段落的可见文本（拼接段内全部 `<w:t>`）。
func agreementSegmentTexts(xmlDoc string) []string {
	var segs []string
	walkAgreementSegments(xmlDoc, func(segment string) string {
		runs := findAgreementTextRuns(segment)
		if len(runs) == 0 {
			return segment
		}
		var b strings.Builder
		for _, r := range runs {
			b.WriteString(segment[r.textStart:r.textEnd])
		}
		segs = append(segs, b.String())
		return segment
	})
	return segs
}

func collectAgreementTokens(xmlDoc string, seen map[string]bool, tokens *[]string) {
	for _, seg := range agreementSegmentTexts(xmlDoc) {
		for _, m := range agreementTokenRe.FindAllStringSubmatch(seg, -1) {
			if seen[m[1]] {
				continue
			}
			seen[m[1]] = true
			*tokens = append(*tokens, m[1])
		}
	}
}

// RenderAgreementDocx 用 values 替换模板占位符，返回渲染后的 docx。
//
// replaced 记录每个 token 的实际替换次数；unresolved 返回模板中出现但 values
// 未提供的 token（原样保留在产物里，调用方据此提示"模板含未知占位符"）。
func RenderAgreementDocx(template []byte, values map[string]string) (out []byte, replaced map[string]int, unresolved []string, err error) {
	parts, zr, err := agreementDocxParts(template)
	if err != nil {
		return nil, nil, nil, err
	}

	replaced = map[string]int{}
	unresolvedSet := map[string]struct{}{}
	rendered := map[string]string{}
	for name, xmlDoc := range parts {
		rendered[name] = renderAgreementXML(xmlDoc, values, replaced, unresolvedSet)
	}

	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for _, f := range zr.File {
		rc, openErr := f.Open()
		if openErr != nil {
			return nil, nil, nil, fmt.Errorf("agreement docx: reopen %s: %w", f.Name, openErr)
		}
		content, readErr := io.ReadAll(rc)
		rc.Close()
		if readErr != nil {
			return nil, nil, nil, fmt.Errorf("agreement docx: reread %s: %w", f.Name, readErr)
		}
		if text, ok := rendered[f.Name]; ok {
			content = []byte(text)
		}
		// 沿用原 entry 的名字/压缩方式/时间戳与顺序 → 渲染结果字节可复现。
		hdr := &zip.FileHeader{
			Name:          f.Name,
			Comment:       f.Comment,
			Method:        f.Method,
			Modified:      f.Modified,
			NonUTF8:       f.NonUTF8,
			ExternalAttrs: f.ExternalAttrs,
		}
		w, createErr := zw.CreateHeader(hdr)
		if createErr != nil {
			return nil, nil, nil, fmt.Errorf("agreement docx: write %s: %w", f.Name, createErr)
		}
		if _, writeErr := w.Write(content); writeErr != nil {
			return nil, nil, nil, fmt.Errorf("agreement docx: write %s: %w", f.Name, writeErr)
		}
	}
	if err := zw.Close(); err != nil {
		return nil, nil, nil, fmt.Errorf("agreement docx: finalize archive: %w", err)
	}

	unresolved = make([]string, 0, len(unresolvedSet))
	for token := range unresolvedSet {
		unresolved = append(unresolved, token)
	}
	sort.Strings(unresolved)
	return buf.Bytes(), replaced, unresolved, nil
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

// renderAgreementXML 对单个 XML part 做段落级占位符替换。
func renderAgreementXML(xmlDoc string, values map[string]string, replaced map[string]int, unresolved map[string]struct{}) string {
	if !strings.Contains(xmlDoc, "{{") {
		return xmlDoc
	}
	return walkAgreementSegments(xmlDoc, func(segment string) string {
		return renderAgreementSegment(segment, values, replaced, unresolved)
	})
}

// renderAgreementSegment 处理一个段落（或尾部残片）的替换。
func renderAgreementSegment(segment string, values map[string]string, replaced map[string]int, unresolved map[string]struct{}) string {
	runs := findAgreementTextRuns(segment)
	if len(runs) == 0 || !strings.Contains(segment, "{{") {
		return segment
	}

	// 拼接段落内所有 <w:t> 的文本，并记录每个字符归属的 run 与 run 内偏移。
	var concat strings.Builder
	runTexts := make([]string, len(runs))
	owners := make([]int, 0, len(segment))
	offsets := make([]int, 0, len(segment))
	for idx, r := range runs {
		text := segment[r.textStart:r.textEnd]
		runTexts[idx] = text
		concat.WriteString(text)
		for k := 0; k < len(text); k++ {
			owners = append(owners, idx)
			offsets = append(offsets, k)
		}
	}
	joined := concat.String()

	matches := agreementTokenRe.FindAllStringSubmatchIndex(joined, -1)
	if len(matches) == 0 {
		return segment
	}

	// 逐字符生成每个 run 的新文本：命中 token 的字符丢弃，token 首字符处写入替换值。
	// 插入点按全局位置记账，因此同一 run 内多个 token 各自回到自己的位置。
	insertAt := map[int]string{}
	dropped := make([]bool, len(joined))
	for _, m := range matches {
		name := joined[m[2]:m[3]]
		start, end := m[0], m[1]
		repl, ok := values[name]
		if !ok {
			unresolved[name] = struct{}{}
			continue
		}
		for k := start; k < end; k++ {
			dropped[k] = true
		}
		insertAt[start] = xmlEscapeText(repl)
		replaced[name]++
	}

	newTexts := make([]string, len(runs))
	var current strings.Builder
	currentRun := 0
	for pos := range owners {
		if owners[pos] != currentRun {
			newTexts[currentRun] = current.String()
			current.Reset()
			currentRun = owners[pos]
		}
		if repl, ok := insertAt[pos]; ok {
			current.WriteString(repl)
		}
		if dropped[pos] {
			continue
		}
		current.WriteByte(joined[pos])
	}
	if len(runs) > 0 {
		newTexts[currentRun] = current.String()
	}

	// 重建 XML：按位置替换 <w:t> 内部文本。
	var out strings.Builder
	cursor := 0
	for idx, r := range runs {
		out.WriteString(segment[cursor:r.textStart])
		if newTexts[idx] != runTexts[idx] {
			out.WriteString(newTexts[idx])
		} else {
			out.WriteString(segment[r.textStart:r.textEnd])
		}
		cursor = r.textEnd
	}
	out.WriteString(segment[cursor:])
	return preserveAgreementSpaces(out.String())
}

// preserveAgreementSpaces 给首尾含空白的 <w:t> 补 xml:space="preserve"，
// 避免 Word 丢弃替换值前后的空格（合同金额/名称两侧常见）。
func preserveAgreementSpaces(xmlDoc string) string {
	runs := findAgreementTextRuns(xmlDoc)
	if len(runs) == 0 {
		return xmlDoc
	}
	var out strings.Builder
	cursor := 0
	changed := false
	for _, r := range runs {
		text := xmlDoc[r.textStart:r.textEnd]
		trimmed := strings.TrimSpace(text)
		needsPreserve := text != trimmed && trimmed != ""
		if !needsPreserve {
			continue
		}
		open := xmlDoc[r.openStart:r.textStart]
		if strings.Contains(open, "xml:space") {
			continue
		}
		// 在开标签的 `>` 前插入 xml:space="preserve"。
		gtRel := strings.LastIndex(open, ">")
		if gtRel < 0 {
			continue
		}
		out.WriteString(xmlDoc[cursor:r.openStart])
		out.WriteString(open[:gtRel])
		out.WriteString(` xml:space="preserve"`)
		out.WriteString(open[gtRel:])
		cursor = r.textStart
		changed = true
	}
	if !changed {
		return xmlDoc
	}
	// cursor 停在最后一个被改写的开标签之后（即其文本起点），继续拷贝剩余内容。
	out.WriteString(xmlDoc[cursor:])
	return out.String()
}

// xmlEscapeText 转义 XML 文本节点的特殊字符。
func xmlEscapeText(s string) string {
	r := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;")
	return r.Replace(s)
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
