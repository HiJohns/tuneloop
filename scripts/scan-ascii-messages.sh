#!/usr/bin/env bash
# scan-ascii-messages.sh — 「用户可见错误文案不得新增纯 ASCII / 上游原文直出」类级闸（#2771 / #2866）。
#
# 口径（Decision Lock D2/D4；表达式形态见 #2887）：
#   - 扫描 backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go）
#   - 字面量形态：`"message": "<literal>"`，且整串**不含 CJK**（即纯 ASCII 文案）；
#   - 表达式形态（#2866 / #2887）：`"message": <expr>`，取值**分隔符感知**（见下），
#     风险 = `code_view` 匹配 `\.Error\b` / `string(` / `\berrs?\b`
#     （即把 DB/驱动/上游英文原文直出给用户，如 `err.Error()`、`string(body)`、
#     `fmt.Sprintf("... %v", err)`）；`bindmsg.Message(...)` / `MessageScoped(...)`
#     是唯一认可的中文出口，豁免。
#   - 基线语义：存量冻结（字面量 docs/ops/ascii-message-baseline.txt；
#     表达式 docs/ops/ascii-message-expr-baseline.txt），本闸只禁止**新增/增量**；
#     存量清理另计（字面量归 #2778，表达式见表达式基线头注释）
#
# 表达式取值算法（#2887 F1：不再用 `[^,}]*` 在第一个逗号处截断）：
#   定位 `"message"` 后的冒号 → 跳过空白（可跨行）→ 若不是 `"` 字面量，则从值起点扫描，
#   `"`/`'`/反引号进入字符串（处理 `\` 转义；反引号不转义），`(`/`[`/`{` 深度加一，
#   `)`/`]`/`}` 先判顶层终止再减深度，`,` **仅在同一深度为 0 时终止**。
#   取值做 `\s+`→单空格归一后，再生成 `code_view`（字符串/字符字面量整体替换为 ""）判风险。
#
# 第三形态（#2942）：`"message": "<含 CJK 的前缀>" + err.Error()` 拼接。
#   触发条件 = 值以**含 CJK 的字符串字面量开头且紧跟 `+`**，此后按上面同一状态机取值、
#   同一 RISK_RE 判定（`code_view` 会把该中文前缀抹成 ""，因此 `+ err.Error()` 仍被命中）。
#   - ASCII 前缀拼接（`"failed: " + err.Error()`）**不**进入表达式基线（D2）：仍只由字面量
#     基线计数，避免一次改动把上百条既有行变成 NEW_EXPR 噪音。
#   - 纯字面量、`"中文 " + 非风险变量`（如 `item.InstrumentID`）仍放行。
#   - 豁免：`bindmsg.Message*`（既有）与 `"<中文前缀>" + iamErrorMessage(err)`（#2243 决议：
#     IAM 4xx 保留可读 message；mapper 透传不是 `err` 转换，收敛需 Owner 另立 Issue）。
#
# 工具盲区（改闸门前必读）：
#   1. `code_view` 只抹字面量，不做类型推导；`transferErr.Message` / `perr.Message`
#      这类本地中文业务错误对象字段按设计不匹配（`\berrs?\b` 是整词匹配）。
#   2. 整词 `err`/`errs` 之外的上游文本（如 `resp.Body`）不静态判定。
#   3. 跨行 `"message":` 已覆盖（取值可跨行）；注释块内同形文本仍可能被计入（不新增解析器）。
#   4. 只扫 `backend/handlers` + `backend/middleware`（ASCII_SCAN_ROOT 可覆盖）。
#   5. 取值时字符串未闭合 / 括号不闭合 → `PARSE_ERROR>0` 且 exit 2（禁止静默当 0）；
#      `--check` / `--report` / `--update-baseline` 共用 `require_parse_ok`，写盘前判定。
#   6. 拼接形态只在**首段**是含 CJK 字面量时判定；首段为变量（`x + "中文：" + err.Error()`）
#      本来就走表达式路径，不受影响（#2942）。
#
# 用法：
#   bash scripts/scan-ascii-messages.sh --check             # 对比基线；NEW>0 或 NEW_EXPR>0 → exit 1
#   bash scripts/scan-ascii-messages.sh --update-baseline   # 原子写两份基线（幂等；解析失败 → exit 2 且不改写任何基线）
#   bash scripts/scan-ascii-messages.sh --self-test         # 夹具自检：脏样本必须判红、干净样本必须放行
#   bash scripts/scan-ascii-messages.sh --report            # 仅打印统计
#
# 输出（机器可判定）：
#   CURRENT_TOTAL=<命中次数> CURRENT_ROWS=<唯一 (file,message) 数>
#   BASELINE_ROWS=<基线条目数> NEW=<新增唯一键数> REMOVED=<基线中已消失的键数>
#   EXPR_TOTAL=<表达式命中次数> EXPR_KEYS=<唯一 (file,expr) 数>
#   EXPR_BASELINE_ROWS=<表达式基线条目数> NEW_EXPR=<新增键数 + 计数增加键数>
#   NEW_ASCII=<新增纯 ASCII 字面量键数> PARSE_ERROR=<取值解析失败数>
#
# 退出码：0 通过 / 1 新增（字面量或表达式）/ 2 用法、基线非法或取值解析失败（不静默当 0）
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# ASCII_SCAN_ROOT 覆盖扫描根目录（用于从 <fix>^ 生成「修前」基线）；默认仓库根。
SCAN_ROOT="${ASCII_SCAN_ROOT:-$ROOT}"

BASELINE="${ASCII_BASELINE:-docs/ops/ascii-message-baseline.txt}"
# 表达式基线：显式覆盖 → （ASCII_BASELINE 被覆盖时）同级目录 → 仓库默认。
if [ -n "${ASCII_EXPR_BASELINE:-}" ]; then
  EXPR_BASELINE="$ASCII_EXPR_BASELINE"
elif [ -n "${ASCII_BASELINE:-}" ]; then
  EXPR_BASELINE="$(dirname "$ASCII_BASELINE")/ascii-message-expr-baseline.txt"
else
  EXPR_BASELINE="docs/ops/ascii-message-expr-baseline.txt"
fi

TARGETS=("backend/handlers" "backend/middleware")
PATTERN='"message": *"[^"]*"'

MODE="--check"
case "${1:---check}" in
  --check|--report|--update-baseline|--self-test) MODE="$1" ;;
  -h|--help) sed -n '2,29p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "usage: $0 [--check|--report|--update-baseline|--self-test]" >&2; exit 2 ;;
esac

has_cjk() { LC_ALL=C.UTF-8 grep -qP '[\x{4e00}-\x{9fff}]' <<<"$1"; }

go_files_in() { # dirs...
  local dirs=("$@")
  find "${dirs[@]}" -maxdepth 1 -name '*.go' ! -name '*_test.go' 2>/dev/null | sort
}

# collect <dir...> — print "<file>\t<message>\t<count>" for pure-ASCII message literals.
collect() {
  local dirs=("$@")
  local files
  mapfile -t files < <(go_files_in "${dirs[@]}")
  [ "${#files[@]}" -gt 0 ] || return 0

  local hit file line message
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    file="${hit%%:*}"
    line="${hit#*:}"
    message="$(printf '%s' "$line" | sed -E 's/.*"message": *"([^"]*)".*/\1/')"
    if has_cjk "$message"; then
      continue
    fi
    printf '%s\t%s\n' "${file#"$SCAN_ROOT"/}" "$message"
  done < <(grep -oE "$PATTERN" --with-filename --line-number "${files[@]}" 2>/dev/null) \
    | sort \
    | uniq -c \
    | sed -E 's/^[[:space:]]*([0-9]+)[[:space:]]+/\1\t/' \
    | awk -F'\t' '{print $2 "\t" $3 "\t" $1}' \
    | sort
}

# collect_expr <dir...> — print "<file>\t<expr>\t<count>" for `"message": <expr>`
# where the expression statically implies upstream text output.
#
# #2887 F1/F2: 取值改为**分隔符感知**（逗号只在顶层终止），风险判定在 `code_view`
# （字面量抹空）上匹配 `\.Error\b|string\(|\berrs?\b`，`bindmsg.Message*` 豁免。
# 解析失败（字符串/括号不闭合）写入 $PARSE_ERROR_FILE，由调用方判 exit 2。
collect_expr() {
  local dirs=("$@")
  local files=()
  mapfile -t files < <(go_files_in "${dirs[@]}")
  [ "${#files[@]}" -gt 0 ] || return 0

  ASCII_SCAN_ROOT="$SCAN_ROOT" \
  ASCII_TARGET_DIRS="$(printf '%s\n' "${dirs[@]}")" \
  ASCII_PARSE_ERR="$PARSE_ERROR_FILE" \
    python3 - <<'PY'
import os, pathlib, re

scan_root = pathlib.Path(os.environ['ASCII_SCAN_ROOT'])
dirs = [d for d in os.environ.get('ASCII_TARGET_DIRS', '').splitlines() if d]
parse_err_path = os.environ['ASCII_PARSE_ERR']

MSG_RE = re.compile(r'"message"\s*:\s*')
RISK_RE = re.compile(r'\.Error\b|string\(|\berrs?\b')
EXEMPT_RE = re.compile(r'^bindmsg\.(?:Message|MessageScoped)\(')
# #2942 D3：`"<中文前缀>" + iamErrorMessage(err)` 是 #2243 的显式决议（IAM 4xx 保留可读
# message，不再一律 500）。`iamErrorMessage` 是 mapper 而不是 `err` 转换，按同族显式豁免；
# 若要收敛该文案，须 Owner 另立 Issue（本单不改）。
CONCAT_EXEMPT_RE = re.compile(r'^"(?:[^"\\]|\\.)*"\s*\+\s*iamErrorMessage\(')
CJK_RE = re.compile(r'[\u4e00-\u9fff]')


def scan_expression(text, begin):
    """从 begin 起按分隔符感知规则扫描一个表达式值（逗号仅在深度 0 终止）。"""
    i, n = begin, len(text)
    depth = 0
    while i < n:
        ch = text[i]
        if ch in '"\'':
            quote = ch
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == quote:
                    break
                i += 1
            if i >= n:
                return None, 'unterminated-string'
            i += 1
            continue
        if ch == '`':
            i += 1
            while i < n and text[i] != '`':
                i += 1
            if i >= n:
                return None, 'unterminated-raw-string'
            i += 1
            continue
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            if depth == 0:
                return text[begin:i], None
            depth -= 1
        elif ch == ',' and depth == 0:
            return text[begin:i], None
        i += 1
    return None, 'eof'


def extract_value(text, start):
    i, n = start, len(text)
    while i < n and text[i] in ' \t\r\n':
        i += 1
    if i >= n:
        return None, 'eof'
    if text[i] == '"':
        # #2942：首段是字面量时，若「含 CJK 且紧跟 +」则整段按表达式判定（第三形态）；
        # 其余（纯字面量、ASCII 前缀拼接）维持原语义返回 'literal'（D2：不双计基线）。
        begin = i
        j = i + 1
        while j < n:
            if text[j] == '\\':
                j += 2
                continue
            if text[j] == '"':
                break
            j += 1
        if j >= n:
            return None, 'literal'  # 未闭合：保持既有语义（不计解析失败）
        literal = text[i:j+1]
        k = j + 1
        while k < n and text[k] in ' \t\r\n':
            k += 1
        if k < n and text[k] == '+' and CJK_RE.search(literal):
            return scan_expression(text, begin)
        return None, 'literal'
    return scan_expression(text, i)


def code_view(value):
    out = []
    i, n = 0, len(value)
    while i < n:
        ch = value[i]
        if ch in '"\'':
            quote = ch
            i += 1
            while i < n:
                if value[i] == '\\':
                    i += 2
                    continue
                if value[i] == quote:
                    break
                i += 1
            i += 1
            out.append('""')
            continue
        if ch == '`':
            i += 1
            while i < n and value[i] != '`':
                i += 1
            i += 1
            out.append('""')
            continue
        out.append(ch)
        i += 1
    return ''.join(out)


def display_path(path):
    try:
        return str(path.relative_to(scan_root))
    except ValueError:
        return str(path)


rows = {}
parse_errors = []
for d in dirs:
    for path in sorted(pathlib.Path(d).glob('*.go')):
        if path.name.endswith('_test.go'):
            continue
        text = path.read_text()
        for m in MSG_RE.finditer(text):
            value, err = extract_value(text, m.end())
            if err == 'literal':
                continue
            if err is not None:
                parse_errors.append(
                    f"{display_path(path)}:{text[:m.start()].count(chr(10)) + 1}:{err}")
                continue
            expr = ' '.join(value.split())
            if not expr:
                continue
            if RISK_RE.search(code_view(expr)) and not EXEMPT_RE.match(expr) \
                    and not CONCAT_EXEMPT_RE.match(expr):
                key = (display_path(path), expr)
                rows[key] = rows.get(key, 0) + 1

with open(parse_err_path, 'w') as fh:
    fh.write('\n'.join(parse_errors))
    if parse_errors:
        fh.write('\n')

for (f, e), c in sorted(rows.items()):
    print(f'{f}\t{e}\t{c}')
PY
}

write_baseline_header() {
  cat <<EOF
# docs/ops/ascii-message-baseline.txt — #2771 类级闸基线（勿手改，使用 --update-baseline）
#
# 扫描口径：backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go），
#           命中 \`"message": "<literal>"\` 且整串不含 CJK 的**纯 ASCII** 用户可见文案。
# 语义：增量冻结（禁止新增）；存量清理归 #2778 决策。
# 列：file<TAB>message<TAB>count
EOF
}

write_expr_baseline_header() {
  cat <<EOF
# docs/ops/ascii-message-expr-baseline.txt — #2866 / #2887 类级闸表达式基线（勿手改，使用 --update-baseline）
#
# 扫描口径：backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go），
#           命中 \`"message": <expr>\` 且 code_view（字面量抹空）匹配
#           \`\.Error\b\` / \`string(\` / \`\berrs?\b\`
#           （即把 DB/驱动/上游英文原文直出给用户）；\`bindmsg.Message*\` 豁免。
# 取值：#2887 起为分隔符感知（逗号只在顶层终止；字符串内/嵌套调用内的逗号不截断），
#       不再是 \`[^,}]*\` 的「首个逗号截断」。
# 语义：增量冻结——**新增键**或**同键计数增加**即判红；删除/减少放行。
# 盲区：
#   1. \`code_view\` 不做类型推导；\`transferErr.Message\` / \`perr.Message\` 等本地中文
#      业务错误对象字段按设计不匹配（\`\berrs?\b\` 是整词匹配）。
#   2. 整词 \`err\`/\`errs\` 之外的上游文本（如 \`resp.Body\`）不静态判定。
#   3. 注释块内同形文本仍可能被计入（与 #2866 一致，不新增解析器）。
#   4. 取值解析失败（字符串/括号不闭合）→ \`PARSE_ERROR>0\` 且 exit 2。
# 存量清理：本基线即债单（打包见本文件各行），按批次排期处理，不在闸门补盲单内清洗。
# 列：file<TAB>expr<TAB>count
EOF
}

current_rows() { wc -l < "$1" | tr -d ' '; }
current_total() { awk -F'\t' '{sum+=$3} END {print sum+0}' "$1"; }

temp_current="$(mktemp "${TMPDIR:-/tmp}/ascii-msgs.XXXXXX")"
PARSE_ERROR_FILE="$temp_current.parse"
: > "$PARSE_ERROR_FILE"
trap 'rm -f "$temp_current" "${temp_current}".*' EXIT
collect_root() {
  local dirs=()
  local t
  for t in "${TARGETS[@]}"; do
    dirs+=("$SCAN_ROOT/$t")
  done
  collect "${dirs[@]}"
}
collect_expr_root() {
  local dirs=()
  local t
  for t in "${TARGETS[@]}"; do
    dirs+=("$SCAN_ROOT/$t")
  done
  collect_expr "${dirs[@]}"
}

collect_root > "$temp_current"
collect_expr_root > "$temp_current.expr"
parse_error_count="$(grep -c . "$PARSE_ERROR_FILE" 2>/dev/null || true)"
parse_error_count="${parse_error_count:-0}"

# #2887: 取值解析失败（字符串/括号不闭合）在任何模式下都不得被当成「扫描成功」。
# 唯一判定放在这里，--check / --report / --update-baseline 共用：先输出
# PARSE_ERROR=<n> 与逐条明细，再 exit 2；调用方必须在**写盘之前**调用它。
require_parse_ok() {
  [ "${parse_error_count:-0}" -gt 0 ] 2>/dev/null || return 0
  printf 'PARSE_ERROR=%s\n' "$parse_error_count"
  while IFS= read -r pe; do
    [ -n "$pe" ] || continue
    printf 'PARSE_ERROR: %s\n' "$pe"
  done < "$PARSE_ERROR_FILE"
  exit 2
}

if [ "$MODE" = "--self-test" ]; then
  fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/ascii-self.XXXXXX")"
  trap 'rm -rf "$fixture_dir"; rm -f "$temp_current" "${temp_current}".*' EXIT

  mkdir -p "$fixture_dir/dirty" "$fixture_dir/clean" "$fixture_dir/dirty_expr" "$fixture_dir/clean_expr"
  mkdir -p "$fixture_dir/expr_sprintf" "$fixture_dir/expr_err_arg" "$fixture_dir/expr_comma" \
           "$fixture_dir/expr_fmt_clean" "$fixture_dir/expr_typed" "$fixture_dir/expr_broken"
  cat > "$fixture_dir/dirty/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40000, "message": "legacy english copy"}
GO
  cat > "$fixture_dir/clean/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40000, "message": "中文业务文案"}
GO
  cat > "$fixture_dir/dirty_expr/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": err.Error()}
GO
  cat > "$fixture_dir/clean_expr/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40002, "message": bindmsg.Message(err)}
GO
  # #2887: Sprintf 内含 .Error()（旧口径在首个逗号处截断 → 漏判）
  cat > "$fixture_dir/expr_sprintf/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": fmt.Sprintf("Failed to add member %s: %s", userID, result.Error.Error())}
GO
  # #2887: Sprintf 内含 %v + err（旧口径判据只看 .Error() / string( → 漏判）
  cat > "$fixture_dir/expr_err_arg/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": fmt.Sprintf("boom %v", err)}
GO
  # #2887: 格式串内部含逗号，值是嵌套调用（取值必须在顶层逗号处才终止）
  cat > "$fixture_dir/expr_comma/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": fmt.Sprintf("a, b: %v", err)}
GO
  # 净样本：纯 %d，无上游文本直出
  cat > "$fixture_dir/expr_fmt_clean/sample.go" <<'GO'
package sample

var x = gin.H{"code": 20000, "message": fmt.Sprintf("order %d created", id)}
GO
  # 净样本：本地中文业务错误对象（\berrs?\b 是整词匹配，不得误报）
  cat > "$fixture_dir/expr_typed/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40001, "message": transferErr.Message}
GO
  # #2887 F1：取值解析失败（括号未闭合）→ 必须计入 PARSE_ERROR，不得静默当 0
  cat > "$fixture_dir/expr_broken/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": fmt.Sprintf("x", err
GO

  # #2942 第三形态夹具：CJK 前缀 + 上游原文（真实历史样本逐字取自 banner.go 修复前）
  mkdir -p "$fixture_dir/concat_real" "$fixture_dir/concat_string" "$fixture_dir/concat_ascii_expr" \
           "$fixture_dir/concat_ascii_literal" "$fixture_dir/concat_var" "$fixture_dir/concat_exempt" \
           "$fixture_dir/concat_noop"
  cat > "$fixture_dir/concat_real/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": "创建横幅失败：" + err.Error()}
GO
  cat > "$fixture_dir/concat_string/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": "解析响应失败：" + string(body)}
GO
  # 净样本：ASCII 前缀拼接维持字面量口径（D2，不得计入表达式基线）
  cat > "$fixture_dir/concat_ascii_expr/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": "failed: " + err.Error()}
GO
  # 净样本：纯 ASCII 字面量仍由字面量基线计数（collect 命中 1 行）
  cat > "$fixture_dir/concat_ascii_literal/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40000, "message": "legacy english copy"}
GO
  # 净样本：中文前缀 + 非风险变量（无 err/.Error()/string(）
  cat > "$fixture_dir/concat_var/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40001, "message": "乐器 " + item.InstrumentID + " 暂不可租"}
GO
  # 净样本：mapper 透传豁免（#2243 决议）
  cat > "$fixture_dir/concat_exempt/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40001, "message": "创建用户失败（IAM）：" + iamErrorMessage(err)}
GO
  # 净样本：字面量 + 字面量，无上游文本
  cat > "$fixture_dir/concat_noop/sample.go" <<'GO'
package sample

var x = gin.H{"code": 50000, "message": "创建失败：" + "请稍后重试"}
GO

  collect "$fixture_dir/dirty" > "$temp_current.dirty"
  collect "$fixture_dir/clean" > "$temp_current.clean"
  collect_expr "$fixture_dir/dirty_expr" > "$temp_current.dirty_expr"
  collect_expr "$fixture_dir/clean_expr" > "$temp_current.clean_expr"
  collect_expr "$fixture_dir/expr_sprintf" > "$temp_current.expr_sprintf"
  collect_expr "$fixture_dir/expr_err_arg" > "$temp_current.expr_err_arg"
  collect_expr "$fixture_dir/expr_comma" > "$temp_current.expr_comma"
  collect_expr "$fixture_dir/expr_fmt_clean" > "$temp_current.expr_fmt_clean"
  collect_expr "$fixture_dir/expr_typed" > "$temp_current.expr_typed"
  # 解析失败夹具：只看本次 collect 新增的 PARSE_ERROR 行数（前序扫描可能已有行）。
  parse_before="$(grep -c . "$PARSE_ERROR_FILE" 2>/dev/null || true)"
  parse_before="${parse_before:-0}"
  collect_expr "$fixture_dir/expr_broken" > "$temp_current.expr_broken"
  parse_after="$(grep -c . "$PARSE_ERROR_FILE" 2>/dev/null || true)"
  parse_after="${parse_after:-0}"
  broken_parse=$((parse_after - parse_before))
  [ "$broken_parse" -gt 0 ] 2>/dev/null && broken_parse=1 || broken_parse=0
  dirty_hits="$(current_rows "$temp_current.dirty")"
  clean_hits="$(current_rows "$temp_current.clean")"
  dirty_expr_hits="$(current_rows "$temp_current.dirty_expr")"
  clean_expr_hits="$(current_rows "$temp_current.clean_expr")"
  sprintf_hits="$(current_rows "$temp_current.expr_sprintf")"
  err_arg_hits="$(current_rows "$temp_current.expr_err_arg")"
  comma_hits="$(current_rows "$temp_current.expr_comma")"
  fmt_clean_hits="$(current_rows "$temp_current.expr_fmt_clean")"
  typed_clean_hits="$(current_rows "$temp_current.expr_typed")"

  # #2942：第三形态夹具（CJK 前缀 + 上游原文）红/绿对照
  collect_expr "$fixture_dir/concat_real" > "$temp_current.concat_real"
  collect_expr "$fixture_dir/concat_string" > "$temp_current.concat_string"
  collect_expr "$fixture_dir/concat_ascii_expr" > "$temp_current.concat_ascii_expr"
  collect "$fixture_dir/concat_ascii_literal" > "$temp_current.concat_ascii_literal"
  collect_expr "$fixture_dir/concat_var" > "$temp_current.concat_var"
  collect_expr "$fixture_dir/concat_exempt" > "$temp_current.concat_exempt"
  collect_expr "$fixture_dir/concat_noop" > "$temp_current.concat_noop"
  concat_real_hits="$(current_rows "$temp_current.concat_real")"
  concat_string_hits="$(current_rows "$temp_current.concat_string")"
  concat_ascii_expr_hits="$(current_rows "$temp_current.concat_ascii_expr")"
  concat_ascii_literal_hits="$(current_rows "$temp_current.concat_ascii_literal")"
  concat_var_hits="$(current_rows "$temp_current.concat_var")"
  concat_exempt_hits="$(current_rows "$temp_current.concat_exempt")"
  concat_noop_hits="$(current_rows "$temp_current.concat_noop")"

  detected=0
  [ "$dirty_hits" -gt 0 ] && detected=1
  expr_detected=0
  [ "$dirty_expr_hits" -gt 0 ] && expr_detected=1
  sprintf_red=0
  [ "$sprintf_hits" -gt 0 ] && sprintf_red=1
  err_arg_red=0
  [ "$err_arg_hits" -gt 0 ] && err_arg_red=1
  comma_red=0
  [ "$comma_hits" -gt 0 ] && comma_red=1
  printf 'SELF_TEST_DETECTED=%d\n' "$detected"
  printf 'SELF_TEST_CLEAN=%s\n' "$clean_hits"
  printf 'SELF_TEST_EXPR_DETECTED=%d\n' "$expr_detected"
  printf 'SELF_TEST_EXPR_CLEAN=%s\n' "$clean_expr_hits"
  printf 'SELF_TEST_EXPR_SPRINTF_RED=%d\n' "$sprintf_red"
  printf 'SELF_TEST_EXPR_ERR_ARG_RED=%d\n' "$err_arg_red"
  printf 'SELF_TEST_EXPR_COMMA_IN_STRING_RED=%d\n' "$comma_red"
  printf 'SELF_TEST_EXPR_FMT_CLEAN=%s\n' "$fmt_clean_hits"
  printf 'SELF_TEST_EXPR_TYPEDMSG_CLEAN=%s\n' "$typed_clean_hits"
  printf 'SELF_TEST_EXPR_PARSE_ERROR_RED=%d\n' "$broken_parse"
  # #2942：第三形态 token（红样本必须命中；净样本必须 0；ASCII 字面量仍计 1 行）
  printf 'SELF_TEST_CONCAT_REAL_RED=%d\n' "$([ "$concat_real_hits" -gt 0 ] && echo 1 || echo 0)"
  printf 'SELF_TEST_CONCAT_STRING_RED=%d\n' "$([ "$concat_string_hits" -gt 0 ] && echo 1 || echo 0)"
  printf 'SELF_TEST_CONCAT_ASCII_EXPR_CLEAN=%s\n' "$concat_ascii_expr_hits"
  printf 'SELF_TEST_CONCAT_ASCII_LITERAL=%s\n' "$concat_ascii_literal_hits"
  printf 'SELF_TEST_CONCAT_VAR_CLEAN=%s\n' "$concat_var_hits"
  printf 'SELF_TEST_CONCAT_EXEMPT_CLEAN=%s\n' "$concat_exempt_hits"
  printf 'SELF_TEST_CONCAT_NOOP_CLEAN=%s\n' "$concat_noop_hits"
  if [ "$detected" = "1" ] && [ "$clean_hits" = "0" ] &&
     [ "$expr_detected" = "1" ] && [ "$clean_expr_hits" = "0" ] &&
     [ "$sprintf_red" = "1" ] && [ "$err_arg_red" = "1" ] && [ "$comma_red" = "1" ] &&
     [ "$fmt_clean_hits" = "0" ] && [ "$typed_clean_hits" = "0" ] &&
     [ "$broken_parse" = "1" ] &&
     [ "$concat_real_hits" -gt 0 ] && [ "$concat_string_hits" -gt 0 ] &&
     [ "$concat_ascii_expr_hits" = "0" ] && [ "$concat_ascii_literal_hits" = "1" ] &&
     [ "$concat_var_hits" = "0" ] && [ "$concat_exempt_hits" = "0" ] &&
     [ "$concat_noop_hits" = "0" ]; then
    printf 'SELFTEST_EXIT=0\n'
    exit 0
  fi
  printf 'SELFTEST_EXIT=1\n'
  exit 1
fi

if [ "$MODE" = "--update-baseline" ]; then
  # #2887: 解析失败必须在写盘之前判红（禁止静默丢弃无法解析的行后重写基线）。
  require_parse_ok
  mkdir -p "$(dirname "$BASELINE")"
  tmp_out="${BASELINE}.tmp.$$"
  { write_baseline_header; cat "$temp_current"; } > "$tmp_out" || { echo "ERROR: cannot write baseline" >&2; exit 2; }
  mv "$tmp_out" "$BASELINE" || exit 2

  mkdir -p "$(dirname "$EXPR_BASELINE")"
  tmp_expr="${EXPR_BASELINE}.tmp.$$"
  { write_expr_baseline_header; cat "$temp_current.expr"; } > "$tmp_expr" || { echo "ERROR: cannot write expression baseline" >&2; exit 2; }
  mv "$tmp_expr" "$EXPR_BASELINE" || exit 2

  printf 'BASELINE_ROWS=%s\n' "$(current_rows "$temp_current")"
  printf 'CURRENT_TOTAL=%s\n' "$(current_total "$temp_current")"
  printf 'EXPR_BASELINE_ROWS=%s\n' "$(current_rows "$temp_current.expr")"
  printf 'EXPR_TOTAL=%s\n' "$(current_total "$temp_current.expr")"
  exit 0
fi

# --check / --report 需要可读基线（缺失/无数据行 = exit 2，不静默当 0）
if [ ! -f "$BASELINE" ]; then
  echo "ERROR: baseline missing: $BASELINE" >&2
  exit 2
fi
baseline_rows="$(grep -vc '^#' "$BASELINE" 2>/dev/null || true)"
if [ -z "$baseline_rows" ] || [ "$baseline_rows" -le 0 ] 2>/dev/null; then
  echo "ERROR: baseline has no data rows (refusing to treat it as 0)" >&2
  exit 2
fi
if [ ! -f "$EXPR_BASELINE" ]; then
  echo "ERROR: expression baseline missing: $EXPR_BASELINE" >&2
  exit 2
fi
expr_baseline_rows="$(grep -vc '^#' "$EXPR_BASELINE" 2>/dev/null || true)"
if [ -z "$expr_baseline_rows" ] || [ "$expr_baseline_rows" -le 0 ] 2>/dev/null; then
  echo "ERROR: expression baseline has no data rows (refusing to treat it as 0)" >&2
  exit 2
fi
if ! awk -F'\t' 'NF && NF != 3 { exit 1 } NF && $3 !~ /^[0-9]+$/ { exit 1 }' <(grep -v '^#' "$EXPR_BASELINE"); then
  echo "ERROR: expression baseline has malformed rows (expected file<TAB>expr<TAB>count)" >&2
  exit 2
fi

grep -v '^#' "$BASELINE" | cut -f1-2 | sort -u > "$temp_current.base_keys"
cut -f1-2 "$temp_current" | sort -u > "$temp_current.cur_keys"
new_keys="$(comm -23 "$temp_current.cur_keys" "$temp_current.base_keys")"
removed_keys="$(comm -13 "$temp_current.cur_keys" "$temp_current.base_keys")"
new_count="$(printf '%s' "$new_keys" | grep -c . || true)"
removed_count="$(printf '%s' "$removed_keys" | grep -c . || true)"

# 表达式形态：新增键 或 同键计数增加 → NEW_EXPR（D3）
grep -v '^#' "$EXPR_BASELINE" > "$temp_current.expr_base"
new_expr_details=""
new_expr_count=0
while IFS=$'\t' read -r cur_file cur_expr cur_count; do
  [ -n "${cur_file:-}" ] || continue
  base_count="$(awk -F'\t' -v f="$cur_file" -v e="$cur_expr" '$1 == f && $2 == e { print $3; found = 1 } END { if (!found) print -1 }' "$temp_current.expr_base")"
  if [ "$base_count" = "-1" ] || [ "${cur_count:-0}" -gt "${base_count:-0}" ]; then
    new_expr_count=$((new_expr_count + 1))
    new_expr_details="${new_expr_details}${cur_file}|${cur_expr}"$'\n'
  fi
done < "$temp_current.expr"

printf 'CURRENT_TOTAL=%s\n' "$(current_total "$temp_current")"
printf 'CURRENT_ROWS=%s\n' "$(current_rows "$temp_current")"
printf 'BASELINE_ROWS=%s\n' "$baseline_rows"
printf 'NEW=%s\n' "$new_count"
printf 'REMOVED=%s\n' "$removed_count"
printf 'EXPR_TOTAL=%s\n' "$(current_total "$temp_current.expr")"
printf 'EXPR_KEYS=%s\n' "$(current_rows "$temp_current.expr")"
printf 'EXPR_BASELINE_ROWS=%s\n' "$expr_baseline_rows"
printf 'NEW_EXPR=%s\n' "$new_expr_count"
printf 'NEW_ASCII=%s\n' "$new_count"
printf 'PARSE_ERROR=%s\n' "$parse_error_count"

# #2887: 取值解析失败（字符串/括号不闭合）→ 不静默当 0，直接 exit 2。
require_parse_ok

if [ "$MODE" = "--report" ]; then
  exit 0
fi

if [ "$new_count" != "0" ] || [ "$new_expr_count" != "0" ]; then
  if [ "$new_count" != "0" ]; then
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      printf 'NEW_ASCII: %s\n' "$(printf '%s' "$key" | tr '\t' '|')"
    done <<< "$new_keys"
  fi
  if [ "$new_expr_count" != "0" ]; then
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      printf 'NEW_EXPR: %s\n' "$key"
    done <<< "$new_expr_details"
  fi
  exit 1
fi
exit 0
