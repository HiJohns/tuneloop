#!/usr/bin/env bash
# scan-ascii-messages.sh — 「用户可见错误文案不得新增纯 ASCII」类级闸（#2771）。
#
# 口径（Decision Lock D4）：
#   - 扫描 backend/handlers/*.go + backend/middleware/*.go（排除 *_test.go）
#   - 命中形态：`"message": "<literal>"`，且整串**不含 CJK**（即纯 ASCII 文案）
#   - 基线语义：存量冻结（docs/ops/ascii-message-baseline.txt），本闸只禁止**新增**；
#     存量清理归 #2778
#
# 用法：
#   bash scripts/scan-ascii-messages.sh --check             # 对比基线；NEW>0 → exit 1
#   bash scripts/scan-ascii-messages.sh --update-baseline   # 原子写基线（幂等）
#   bash scripts/scan-ascii-messages.sh --self-test         # 夹具自检：脏样本必须判红、干净样本必须放行
#   bash scripts/scan-ascii-messages.sh --report            # 仅打印统计
#
# 输出（机器可判定）：
#   CURRENT_TOTAL=<命中次数> CURRENT_ROWS=<唯一 (file,message) 数>
#   BASELINE_ROWS=<基线条目数> NEW=<新增唯一键数> REMOVED=<基线中已消失的键数>
#
# 退出码：0 通过 / 1 新增 ASCII 文案 / 2 用法或基线非法（不静默当 0）
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# ASCII_SCAN_ROOT 覆盖扫描根目录（用于从 <fix>^ 生成「修前」基线）；默认仓库根。
SCAN_ROOT="${ASCII_SCAN_ROOT:-$ROOT}"

BASELINE="${ASCII_BASELINE:-docs/ops/ascii-message-baseline.txt}"
TARGETS=("backend/handlers" "backend/middleware")
PATTERN='"message": *"[^"]*"'

MODE="--check"
case "${1:---check}" in
  --check|--report|--update-baseline|--self-test) MODE="$1" ;;
  -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "usage: $0 [--check|--report|--update-baseline|--self-test]" >&2; exit 2 ;;
esac

has_cjk() { LC_ALL=C.UTF-8 grep -qP '[\x{4e00}-\x{9fff}]' <<<"$1"; }

# collect <dir...> — print "<file>\t<message>\t<count>" for pure-ASCII message literals.
collect() {
  local dirs=("$@")
  local files
  mapfile -t files < <(find "${dirs[@]}" -maxdepth 1 -name '*.go' ! -name '*_test.go' 2>/dev/null | sort)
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

collect_root > "$temp_current"

if [ "$MODE" = "--self-test" ]; then
  fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/ascii-self.XXXXXX")"
  trap 'rm -rf "$fixture_dir"; rm -f "$temp_current" "${temp_current}".*' EXIT

  mkdir -p "$fixture_dir/dirty" "$fixture_dir/clean"
  cat > "$fixture_dir/dirty/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40000, "message": "legacy english copy"}
GO
  cat > "$fixture_dir/clean/sample.go" <<'GO'
package sample

var x = gin.H{"code": 40000, "message": "中文业务文案"}
GO

  collect "$fixture_dir/dirty" > "$temp_current.dirty"
  collect "$fixture_dir/clean" > "$temp_current.clean"
  dirty_hits="$(current_rows "$temp_current.dirty")"
  clean_hits="$(current_rows "$temp_current.clean")"

  detected=0
  [ "$dirty_hits" -gt 0 ] && detected=1
  printf 'SELF_TEST_DETECTED=%d\n' "$detected"
  printf 'SELF_TEST_CLEAN=%s\n' "$clean_hits"
  [ "$detected" = "1" ] && [ "$clean_hits" = "0" ] && exit 0 || exit 1
fi

if [ "$MODE" = "--update-baseline" ]; then
  mkdir -p "$(dirname "$BASELINE")"
  tmp_out="${BASELINE}.tmp.$$"
  { write_baseline_header; cat "$temp_current"; } > "$tmp_out" || { echo "ERROR: cannot write baseline" >&2; exit 2; }
  mv "$tmp_out" "$BASELINE" || exit 2
  printf 'BASELINE_ROWS=%s\n' "$(current_rows "$temp_current")"
  printf 'CURRENT_TOTAL=%s\n' "$(current_total "$temp_current")"
  exit 0
fi

# --check / --report 需要可读基线
if [ ! -f "$BASELINE" ]; then
  echo "ERROR: baseline missing: $BASELINE" >&2
  exit 2
fi
baseline_rows="$(grep -vc '^#' "$BASELINE" 2>/dev/null || true)"
if [ -z "$baseline_rows" ] || [ "$baseline_rows" -le 0 ] 2>/dev/null; then
  echo "ERROR: baseline has no data rows (refusing to treat it as 0)" >&2
  exit 2
fi

grep -v '^#' "$BASELINE" | cut -f1-2 | sort -u > "$temp_current.base_keys"
cut -f1-2 "$temp_current" | sort -u > "$temp_current.cur_keys"
new_keys="$(comm -23 "$temp_current.cur_keys" "$temp_current.base_keys")"
removed_keys="$(comm -13 "$temp_current.cur_keys" "$temp_current.base_keys")"
new_count="$(printf '%s' "$new_keys" | grep -c . || true)"
removed_count="$(printf '%s' "$removed_keys" | grep -c . || true)"

printf 'CURRENT_TOTAL=%s\n' "$(current_total "$temp_current")"
printf 'CURRENT_ROWS=%s\n' "$(current_rows "$temp_current")"
printf 'BASELINE_ROWS=%s\n' "$baseline_rows"
printf 'NEW=%s\n' "$new_count"
printf 'REMOVED=%s\n' "$removed_count"

if [ "$MODE" = "--report" ]; then
  printf 'NEW_ASCII=%s\n' "$new_count"
  exit 0
fi

printf 'NEW_ASCII=%s\n' "$new_count"
if [ "$new_count" != "0" ]; then
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    printf 'NEW_ASCII: %s\n' "$(printf '%s' "$key" | tr '\t' '|')"
  done <<< "$new_keys"
  exit 1
fi
exit 0
