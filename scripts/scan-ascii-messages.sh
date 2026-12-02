#!/usr/bin/env bash
# scan-ascii-messages.sh — 「用户可见错误文案不得新增纯 ASCII / 上游原文直出」类级闸（#2771 / #2866）。
#
# 口径（Decision Lock D2/D4）：
#   - 扫描 backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go）
#   - 字面量形态：`"message": "<literal>"`，且整串**不含 CJK**（即纯 ASCII 文案）；
#   - 表达式形态（#2866）：`"message": <expr>` 且 expr 含 `.Error()` 或 `string(`，
#     即把 DB/驱动/上游英文原文直出给用户（如 `err.Error()`、`string(body)`）；
#     只覆盖可静态判定的「上游文本直出」，变量形态（`msg` / `bindmsg.Message(err)`）不纳入。
#   - 基线语义：存量冻结（字面量 docs/ops/ascii-message-baseline.txt；
#     表达式 docs/ops/ascii-message-expr-baseline.txt），本闸只禁止**新增/增量**；
#     存量清理另计（字面量归 #2778，表达式见表达式基线头注释）
#
# 用法：
#   bash scripts/scan-ascii-messages.sh --check             # 对比基线；NEW>0 或 NEW_EXPR>0 → exit 1
#   bash scripts/scan-ascii-messages.sh --update-baseline   # 原子写两份基线（幂等）
#   bash scripts/scan-ascii-messages.sh --self-test         # 夹具自检：脏样本必须判红、干净样本必须放行
#   bash scripts/scan-ascii-messages.sh --report            # 仅打印统计
#
# 输出（机器可判定）：
#   CURRENT_TOTAL=<命中次数> CURRENT_ROWS=<唯一 (file,message) 数>
#   BASELINE_ROWS=<基线条目数> NEW=<新增唯一键数> REMOVED=<基线中已消失的键数>
#   EXPR_TOTAL=<表达式命中次数> EXPR_KEYS=<唯一 (file,expr) 数>
#   EXPR_BASELINE_ROWS=<表达式基线条目数> NEW_EXPR=<新增键数 + 计数增加键数>
#   NEW_ASCII=<新增纯 ASCII 字面量键数>
#
# 退出码：0 通过 / 1 新增（字面量或表达式）/ 2 用法或基线非法（不静默当 0）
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
EXPR_PATTERN='"message"[[:space:]]*:[[:space:]]*[^"[:space:]][^,}]*'
EXPR_RISK='\.Error\(\)|string\('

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
# where expr statically implies upstream text output (`.Error()` / `string(`).
collect_expr() {
  local dirs=("$@")
  local files
  mapfile -t files < <(go_files_in "${dirs[@]}")
  [ "${#files[@]}" -gt 0 ] || return 0

  local hit file rest match expr
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    file="${hit%%:*}"
    rest="${hit#*:}"
    match="${rest#*:}"              # `"message": <expr>`
    expr="${match#*:}"              # 去掉 `"message"` 与冒号
    expr="$(printf '%s' "$expr" | tr -s '[:space:]' ' ' | sed -E 's/^ //; s/ $//')"
    [ -n "$expr" ] || continue
    printf '%s\t%s\n' "${file#"$SCAN_ROOT"/}" "$expr"
  done < <(grep -oE "$EXPR_PATTERN" --with-filename --line-number "${files[@]}" 2>/dev/null \
             | grep -E -- "$EXPR_RISK") \
    | sort \
    | uniq -c \
    | sed -E 's/^[[:space:]]*([0-9]+)[[:space:]]+/\1\t/' \
    | awk -F'\t' '{print $2 "\t" $3 "\t" $1}' \
    | sort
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
# docs/ops/ascii-message-expr-baseline.txt — #2866 类级闸表达式基线（勿手改，使用 --update-baseline）
#
# 扫描口径：backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go），
#           命中 \`"message": <expr>\` 且 expr 含 \`.Error()\` 或 \`string(\`
#           （即把 DB/驱动/上游英文原文直出给用户）。
# 语义：增量冻结——**新增键**或**同键计数增加**即判红；删除/减少放行。
# 盲区：跨行 \`"message":\`（值在下一行）、变量形态 \`"message": msg\`（无法静态判定 CJK）。
# 存量清理：本基线即债单（打包见本文件各行），按批次排期处理，不在闸门补盲单内清洗。
# 列：file<TAB>expr<TAB>count
EOF
}

current_rows() { wc -l < "$1" | tr -d ' '; }
current_total() { awk -F'\t' '{sum+=$3} END {print sum+0}' "$1"; }

temp_current="$(mktemp "${TMPDIR:-/tmp}/ascii-msgs.XXXXXX")"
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

if [ "$MODE" = "--self-test" ]; then
  fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/ascii-self.XXXXXX")"
  trap 'rm -rf "$fixture_dir"; rm -f "$temp_current" "${temp_current}".*' EXIT

  mkdir -p "$fixture_dir/dirty" "$fixture_dir/clean" "$fixture_dir/dirty_expr" "$fixture_dir/clean_expr"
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

  collect "$fixture_dir/dirty" > "$temp_current.dirty"
  collect "$fixture_dir/clean" > "$temp_current.clean"
  collect_expr "$fixture_dir/dirty_expr" > "$temp_current.dirty_expr"
  collect_expr "$fixture_dir/clean_expr" > "$temp_current.clean_expr"
  dirty_hits="$(current_rows "$temp_current.dirty")"
  clean_hits="$(current_rows "$temp_current.clean")"
  dirty_expr_hits="$(current_rows "$temp_current.dirty_expr")"
  clean_expr_hits="$(current_rows "$temp_current.clean_expr")"

  detected=0
  [ "$dirty_hits" -gt 0 ] && detected=1
  expr_detected=0
  [ "$dirty_expr_hits" -gt 0 ] && expr_detected=1
  printf 'SELF_TEST_DETECTED=%d\n' "$detected"
  printf 'SELF_TEST_CLEAN=%s\n' "$clean_hits"
  printf 'SELF_TEST_EXPR_DETECTED=%d\n' "$expr_detected"
  printf 'SELF_TEST_EXPR_CLEAN=%s\n' "$clean_expr_hits"
  if [ "$detected" = "1" ] && [ "$clean_hits" = "0" ] &&
     [ "$expr_detected" = "1" ] && [ "$clean_expr_hits" = "0" ]; then
    exit 0
  fi
  exit 1
fi

if [ "$MODE" = "--update-baseline" ]; then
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
