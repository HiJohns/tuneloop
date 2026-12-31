#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3869.sh — evidence runner for #3869
#   Sync English mirrors and topic/ops docs with #3173 current rules
#
# 用法：bash scripts/verify-3869.sh <r1|...|r5> [<row> ...]
#   r1  docs/evidence/3869/R1-en-api.txt
#       docs/en/api.md current deposit tiers / double-document zero deposit /
#       Pay Score paused+enabled contract; legacy terms absent.
#   r2  docs/evidence/3869/R2-en-ui.txt
#       docs/en/ui.md paused hidden entry + direct payment, enabled three-tier
#       consistent gate, zero-deposit double-document copy; legacy terms absent.
#   r3  docs/evidence/3869/R3-payscore-topic.txt
#       docs/topics/wechat/wechat-payscore-deposit-waiver.md current semantics +
#       history marked; legacy terms absent.
#   r4  docs/evidence/3869/R4-i18n-inventory.txt
#       i18n inventory manual rows marked historical + deterministic rebuild
#       (build --self-test + verify parity/supplemental/md).
#   r5  docs/evidence/3869/R5-global-endpoint.txt
#       global legacy-term scan + endpoint check on changed lines + full-file
#       baseline comparison + no business code changes.
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL；
#     token 的唯一源是 docs/evidence/3869/plan.md 的 ## Evidence Contract。
#   * node 调用经 heavy-run.sh（host 锁只覆盖单条命令）与 Node 22 探测。
#   * 临时文件只写 tmp/；结束 trap 清理。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3869.sh <r1..r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3869.sh <r1..r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3869
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

EN_API="docs/en/api.md"
EN_UI="docs/en/ui.md"
TOPIC="docs/topics/wechat/wechat-payscore-deposit-waiver.md"

OLD_TERM_RE='DEPOSIT_WAIVER_MIN_CREDIT|recommendation_letter|recommendation letter|credit_score|min_credit_score|credit_below_threshold|/api/user/orders/|内部信用分|推荐信'
DOUBLE_DOC_FIELDS=(
  'id_card_ready'
  'id_photo_front'
  'id_photo_back'
  'face_verified'
  'id_photo_other'
  'id_photo_other_verified'
)
DOUBLE_DOC_REASONS=(
  'id_card_photos_missing'
  'face_not_verified'
  'second_doc_missing'
  'second_doc_not_verified'
)

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body"

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

emit() {
  if ! verify_lib_emit "$1=$2" >> "$BODY"; then
    echo "EMIT_FAILED:$1=$2" >&2
  fi
}

info() { printf '# %s\n' "$*" >> "$BODY"; }

has_all() { # <file> <literal>...
  local file="$1"; shift
  local p
  for p in "$@"; do
    if ! grep -Fq -- "$p" "$file" 2>/dev/null; then return 1; fi
  done
  return 0
}

count_old_term_hits() { # <file>...
  local f n total=0 hits
  for f in "$@"; do
    n="$(grep -Eo -- "$OLD_TERM_RE" "$f" 2>/dev/null | wc -l | tr -d ' ')"
    [ -n "$n" ] || n=0
    if [ "$n" != "0" ]; then
      hits="$(grep -En -- "$OLD_TERM_RE" "$f" 2>/dev/null | head -5)"
      info "old_term_hits file=$f count=$n sample=$(printf '%s' "$hits" | tr '\n' ';')"
    fi
    total=$((total + n))
  done
  printf '%s\n' "$total"
}

all_double_doc_fields() { # <file>
  has_all "$1" "${DOUBLE_DOC_FIELDS[@]}"
}

# ---------------------------------------------------------------------------
row_r1() {
  local double_doc=0 credit_flow=0 old_absent=0 hits

  if all_double_doc_fields "$EN_API" && has_all "$EN_API" "${DOUBLE_DOC_REASONS[@]}" \
      '40301' '40310' '40313' 'GET /api/user/deposit-waiver/eligibility'; then
    double_doc=1
  fi
  if has_all "$EN_API" \
      'POST /api/orders/:id/credit-assessment' \
      'GET /api/orders/:id/credit-status' \
      'PAYSCORE_ENFORCE' \
      'credit_assessment.enabled' \
      '信用评测已停用' \
      '40320' \
      'requires_assessment' \
      'GET /api/config'; then
    credit_flow=1
  fi
  hits="$(count_old_term_hits "$EN_API")"
  [ "$hits" = "0" ] && old_absent=1

  info "R1 double_doc=$double_doc credit_flow=$credit_flow old_term_hits=$hits"
  emit EN_API_DOUBLE_DOC "$double_doc"
  emit EN_API_CREDIT_FLOW "$credit_flow"
  emit EN_API_OLD_TERM_ABSENT "$old_absent"
  return 0
}

# ---------------------------------------------------------------------------
row_r2() {
  local paused=0 enabled=0 double_doc=0 old_absent=0 hits

  if has_all "$EN_UI" \
      'credit_assessment.enabled=false' \
      'PAYSCORE_ENFORCE=0' \
      'directly to the payment page' \
      'does not block payment' \
      'hidden' \
      'fail-closed'; then
    paused=1
  fi
  if has_all "$EN_UI" \
      'PAYSCORE_ENFORCE=true' \
      'credit_state == approved' \
      'full' 'reduced' 'zero' \
      'all show' \
      'not exempt'; then
    enabled=1
  fi
  if all_double_doc_fields "$EN_UI" && has_all "$EN_UI" "${DOUBLE_DOC_REASONS[@]}"; then
    double_doc=1
  fi
  hits="$(count_old_term_hits "$EN_UI")"
  [ "$hits" = "0" ] && old_absent=1

  info "R2 paused_hidden=$paused enabled_gate=$enabled double_doc=$double_doc old_term_hits=$hits"
  emit EN_UI_PAUSED_HIDDEN "$paused"
  emit EN_UI_ENABLED_GATE "$enabled"
  emit EN_UI_DOUBLE_DOC "$double_doc"
  emit EN_UI_OLD_TERM_ABSENT "$old_absent"
  return 0
}

# ---------------------------------------------------------------------------
row_r3() {
  local double_doc=0 paused=0 history=0 old_absent=0 hits

  if all_double_doc_fields "$TOPIC"; then
    double_doc=1
  fi
  if has_all "$TOPIC" \
      'PAYSCORE_ENFORCE=false' \
      '信用评测已停用' \
      'credit_assessment.enabled=false' \
      'requires_assessment=false'; then
    paused=1
  fi
  if has_all "$TOPIC" '历史方案' '已废止' '#3173' '#3163'; then
    history=1
  fi
  hits="$(count_old_term_hits "$TOPIC")"
  [ "$hits" = "0" ] && old_absent=1

  info "R3 double_doc=$double_doc paused_current=$paused history_marked=$history old_term_hits=$hits"
  emit TOPIC_DOUBLE_DOC "$double_doc"
  emit TOPIC_PAUSED_CURRENT "$paused"
  emit TOPIC_HISTORY_MARKED "$history"
  emit TOPIC_OLD_TERM_ABSENT "$old_absent"
  return 0
}

# ---------------------------------------------------------------------------
row_r4() {
  local build_log="$WORK/r4-build.log" build_rc
  (
    node22_env >/dev/null || exit 2
    heavy node scripts/i18n-inventory-build.mjs --self-test
  ) > "$build_log" 2>&1
  build_rc=$?

  local verify_log="$WORK/r4-verify.log" verify_rc
  (
    node22_env >/dev/null || exit 2
    heavy node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md
  ) > "$verify_log" 2>&1
  verify_rc=$?

  local idempotent=0 build_pass=0 parity_ok=0 supplemental_ok=0 md_ok=0
  grep -Fq 'IDEMPOTENT: yes' "$build_log" && idempotent=1
  grep -Fq 'RESULT: PASS' "$build_log" && build_pass=1

  local parity_line supp_line md_line
  parity_line="$(grep -E '^PARITY:' "$verify_log" | tail -1 || true)"
  supp_line="$(grep -E '^SUPPLEMENTAL:' "$verify_log" | tail -1 || true)"
  md_line="$(grep -E '^MD:' "$verify_log" | tail -1 || true)"
  if printf '%s' "$parity_line" | grep -Eq 'diff=0([^0-9]|$)'; then parity_ok=1; fi
  if printf '%s' "$supp_line" | grep -Eq 'lost=0([^0-9]|$)'; then supplemental_ok=1; fi
  if [ -n "$md_line" ] && [ "$verify_rc" = "0" ] && grep -Fq 'RESULT: PASS' "$verify_log"; then
    md_ok=1
  fi

  local csv_marked csv_lines md_marked md_lines
  csv_marked="$(grep -c '历史口径' docs/ops/i18n-inventory.csv || true)"
  csv_lines="$(grep '历史口径' docs/ops/i18n-inventory.csv | grep -c '#3173' || true)"
  [ -n "$csv_marked" ] || csv_marked=0
  [ -n "$csv_lines" ] || csv_lines=0
  local csv_ok=0
  if [ "$csv_marked" = "4" ] && [ "$csv_lines" = "4" ]; then csv_ok=1; fi

  md_marked="$(grep -c '历史口径' docs/ops/i18n-inventory.md || true)"
  md_lines="$(grep '历史口径' docs/ops/i18n-inventory.md | grep -c '#3173' || true)"
  [ -n "$md_marked" ] || md_marked=0
  [ -n "$md_lines" ] || md_lines=0
  local md_rows_ok=0
  if [ "$md_marked" = "4" ] && [ "$md_lines" = "4" ]; then md_rows_ok=1; fi

  local manual_ok=0
  if [ "$csv_ok" = "1" ] && [ "$md_rows_ok" = "1" ]; then manual_ok=1; fi

  local inv_parity=0 inv_supp=0
  if [ "$build_rc" = "0" ] && [ "$verify_rc" = "0" ] && [ "$idempotent" = "1" ] \
      && [ "$build_pass" = "1" ] && [ "$parity_ok" = "1" ]; then
    inv_parity=1
  fi
  if [ "$verify_rc" = "0" ] && [ "$supplemental_ok" = "1" ] && [ "$md_ok" = "1" ]; then
    inv_supp=1
  fi

  info "R4 build_rc=$build_rc verify_rc=$verify_rc idempotent=$idempotent csv_marked=$csv_marked md_marked=$md_marked"
  info "R4 parity=[$parity_line] supplemental=[$supp_line] md=[$md_line]"
  emit INV_MANUAL_ROWS_MARKED "$manual_ok"
  emit INV_MD_ROWS_MARKED "$md_rows_ok"
  emit INV_PARITY_OK "$inv_parity"
  emit INV_SUPPLEMENTAL_OK "$inv_supp"
  return 0
}

# ---------------------------------------------------------------------------
parse_endpoint_summary() { # <log>
  grep -E '^OK=[0-9]+ UNKNOWN=[0-9]+ TOTAL=[0-9]+' "$1" | tail -1
}

parse_endpoint_unknown_lines() { # <log>
  sed -nE 's/^(UNKNOWN_ENDPOINT|BAD_PREFIX):.*\(line ([0-9]+)\)$/\2/p' "$1" | sort -n | uniq
}

endpoint_unknown_count() { # <log>
  local summary
  summary="$(parse_endpoint_summary "$1")"
  printf '%s' "$summary" | sed -nE 's/.*(^| )UNKNOWN=([0-9]+).*/\2/p'
}

changed_line_numbers() { # <file>
  git diff -U0 origin/develop -- "$1" | awk '
    /^@@ / {
      s=$3
      sub(/^\+/, "", s)
      if (s ~ /^[0-9]+$/) { print s; next }
      split(s, a, ",")
      start=a[1]; count=a[2]
      for (i = 0; i < count; i++) print start + i
    }
  ' | sort -n | uniq
}

row_r5() {
  local hits
  hits="$(count_old_term_hits "$EN_API" "$EN_UI" "$TOPIC")"
  local global_old_hits="$hits"
  [ -n "$global_old_hits" ] || global_old_hits=999

  local consistent=1
  local f
  for f in "$EN_API" "$EN_UI" "$TOPIC"; do
    if ! all_double_doc_fields "$f"; then
      consistent=0
      info "double_doc_missing file=$f"
    fi
  done

  local cur_log="$WORK/r5-cur.log" base_log="$WORK/r5-base.log"
  bash scripts/api-endpoint-check.sh --check "$EN_API" > "$cur_log" 2>&1 || true
  git show origin/develop:"$EN_API" > "$WORK/en-api-baseline.md" 2>/dev/null || true
  bash scripts/api-endpoint-check.sh --check "$WORK/en-api-baseline.md" > "$base_log" 2>&1 || true

  local cur_unknown base_unknown
  cur_unknown="$(endpoint_unknown_count "$cur_log")"
  base_unknown="$(endpoint_unknown_count "$base_log")"
  [ -n "$cur_unknown" ] || cur_unknown=999
  [ -n "$base_unknown" ] || base_unknown=999

  local changed_unknown=0
  local changed="$WORK/changed-lines.txt" unknown_lines="$WORK/unknown-lines.txt"
  changed_line_numbers "$EN_API" > "$changed"
  parse_endpoint_unknown_lines "$cur_log" > "$unknown_lines"
  if [ -s "$changed" ] && [ -s "$unknown_lines" ]; then
    changed_unknown="$(comm -12 "$changed" "$unknown_lines" | wc -l | tr -d ' ')"
  fi
  [ -n "$changed_unknown" ] || changed_unknown=0

  local baseline_ok=0
  if [ "$base_unknown" != "999" ] && [ "$cur_unknown" != "999" ] && [ "$cur_unknown" -le "$base_unknown" ]; then
    baseline_ok=1
  fi

  local business_touched=0
  local changed_files
  changed_files="$(git diff --name-only origin/develop 2>/dev/null || true)"
  if printf '%s\n' "$changed_files" | grep -Eq '^(backend/|frontend-pc/|frontend-mobile/|database/)'; then
    business_touched=1
  fi
  local business_untouched=0
  [ "$business_touched" = "0" ] && business_untouched=1

  info "R5 global_old_term_hits=$global_old_hits consistent=$consistent cur_unknown=$cur_unknown base_unknown=$base_unknown changed_unknown=$changed_unknown business_touched=$business_touched"
  emit GLOBAL_OLD_TERM_HITS "$global_old_hits"
  emit ENDPOINT_CHANGED_UNKNOWN "$changed_unknown"
  emit ENDPOINT_BASELINE_OK "$baseline_ok"
  emit BUSINESS_CODE_UNTOUCHED "$business_untouched"
  emit DOUBLE_DOC_CONSISTENT "$consistent"
  return 0
}

# ---------------------------------------------------------------------------
rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-en-api.txt" ;;
    r2) artifact="$OUT_DIR/R2-en-ui.txt" ;;
    r3) artifact="$OUT_DIR/R3-payscore-topic.txt" ;;
    r4) artifact="$OUT_DIR/R4-i18n-inventory.txt" ;;
    r5) artifact="$OUT_DIR/R5-global-endpoint.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac

  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
  esac
  row_rc=$?

  ART_TMP="$WORK/artifact.$$.tmp"
  {
    verify_lib_provenance "$ISSUE"
    cat "$BODY"
  } > "$ART_TMP"
  # Atomic replace before reconciliation so verify_lib_finish reads the new
  # artifact. If the caller redirected stdout to the same artifact path
  # (Evidence Contract form `... rN > docs/evidence/<N>/R...txt`), its fd keeps
  # pointing at the old inode, so printing the finish summary never truncates
  # the written artifact.
  mv "$ART_TMP" "$artifact"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?
  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$artifact"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$artifact"
  if [ "$row_rc" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
