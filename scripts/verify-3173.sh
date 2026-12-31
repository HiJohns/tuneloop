#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3173.sh — evidence runner for #3173
#   文档：lease/features/ui/api 同步评测停用与双证门槛
#
# Usage: bash scripts/verify-3173.sh <r1|r2|r3|r4|r5|r6|r7> [row ...]
#   r1  docs/evidence/3173/R1-lease.txt            (docs/cases/lease.md)
#   r2  docs/evidence/3173/R2-features.txt         (docs/spec/features.md)
#   r3  docs/evidence/3173/R3-ui.txt               (docs/spec/ui/ui.md)
#   r4  docs/evidence/3173/R4-api-pause.txt        (docs/spec/api/api.md 停用期/配置)
#   r5  docs/evidence/3173/R5-api-eligibility.txt  (docs/spec/api/api.md 双证资格)
#   r6  docs/evidence/3173/R6-h5-weapp.txt         (docs/cases/h5-weapp-differences.md)
#   r7  docs/evidence/3173/R7-global.txt           (全局矛盾清零 + 字段一致 + 端点检查)
#
# Contract tokens are reconciled against docs/evidence/3173/plan.md
# (`## Evidence Contract`) via scripts/verify-lib.sh. First line provenance,
# last line RESULT: PASS|FAIL.
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3173.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3173.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3173
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

lease="docs/cases/lease.md"
features="docs/spec/features.md"
ui="docs/spec/ui/ui.md"
api="docs/spec/api/api.md"
h5w="docs/cases/h5-weapp-differences.md"

PROV="$(verify_lib_provenance "$ISSUE")" || exit 2
printf '%s\n' "$PROV"

fail=0
assert_token() {
  local name="$1" value="$2"
  verify_lib_emit "${name}=${value}"
  if [ "$value" != "1" ]; then
    echo "# ASSERT_FAIL:${name}=${value}" >&2
    fail=1
  fi
}

has_all() {
  local file="$1"; shift
  local token
  for token in "$@"; do
    grep -qF "$token" "$file" || return 1
  done
  return 0
}

section_6_3b() {
  awk '/^### 6\.3b /{flag=1} /^### 6\.4 /{flag=0} flag' "$api"
}

section_15_3() {
  awk '/^### 15\.3 /{flag=1} /^### 15\.4 /{flag=0} flag' "$api"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      local v=0
      if has_all "$lease" '停用期流程（默认，`PAYSCORE_ENFORCE=0`）' '直接进入支付页' '不跳评测页' '评测页入口隐藏（停用期不可达）'; then v=1; fi
      assert_token LEASE_PAUSED_DIRECT_PAY "$v"
      v=0
      if has_all "$lease" '启用期流程（`PAYSCORE_ENFORCE=true`）' '独立信用评测页'; then v=1; fi
      assert_token LEASE_ENABLED_FLOW "$v"
      v=0
      if has_all "$lease" 'id_card_ready' 'id_photo_front' 'id_photo_back' 'face_verified' 'id_photo_other' 'id_photo_other_verified' '40301' 'id_card_photos_missing'; then v=1; fi
      assert_token LEASE_ZERO_DOUBLE_DOC "$v"
      v=0
      if grep -qF '#1867 历史口径，已停用' "$lease"; then v=1; fi
      assert_token LEASE_LEGACY_MARKED "$v"
      v=0
      if ! grep -qF '所有订单进入评测页' "$lease"; then v=1; fi
      assert_token LEASE_OLD_PHRASE_ABSENT "$v"
      ;;
    r2)
      local v=0
      if grep -qF '评测暂停（`PAYSCORE_ENFORCE=0`' "$features"; then v=1; fi
      assert_token FEAT_PAUSED_HEADER "$v"
      v=0
      if has_all "$features" '恢复条件' 'PAYSCORE_ENFORCE=true' '直接进入支付页'; then v=1; fi
      assert_token FEAT_RESUME_CONDITION "$v"
      v=0
      if has_all "$features" 'id_card_ready' 'id_photo_front' 'id_photo_back' 'id_photo_other_verified' '40301'; then v=1; fi
      assert_token FEAT_ZERO_DOUBLE_DOC "$v"
      v=0
      if has_all "$features" '#3427' '#3428' '归属另一 Issue'; then v=1; fi
      assert_token FEAT_REDUCED_OTHER_ISSUE "$v"
      v=0
      if ! grep -qF '所有订单必经' "$features"; then v=1; fi
      assert_token FEAT_OLD_PHRASE_ABSENT "$v"
      ;;
    r3)
      local v=0
      if has_all "$ui" '评测页入口隐藏（停用期不可达）' '不展示评测相关文案/入口'; then v=1; fi
      assert_token UI_PAUSED_HIDDEN "$v"
      v=0
      if grep -qF '下单后直接进入支付页' "$ui"; then v=1; fi
      assert_token UI_PAUSED_ROUTE "$v"
      v=0
      if has_all "$ui" '启用期（`PAYSCORE_ENFORCE=true`' '三档一致'; then v=1; fi
      assert_token UI_ENABLED_FLOW "$v"
      v=0
      if has_all "$ui" 'id_card_ready' 'id_photo_front' 'id_photo_back' 'face_verified' 'id_photo_other' 'id_photo_other_verified'; then v=1; fi
      assert_token UI_ZERO_DOUBLE_DOC "$v"
      v=0
      if has_all "$ui" '能力位缺失/旧后端按启用处理' 'fail-closed'; then v=1; fi
      assert_token UI_CAPABILITY_FALLBACK "$v"
      ;;
    r4)
      local v=0
      if awk '/^### 3\.0 /{f=1} /^### 3\.1 /{f=0} f' "$api" | grep -qF 'credit_assessment.enabled'; then v=1; fi
      assert_token API_CONFIG_CAPABILITY "$v"
      v=0
      if has_all "$api" 'HTTP 400 / `40002`' '信用评测已停用'; then v=1; fi
      assert_token API_PAUSED_40002 "$v"
      v=0
      if has_all "$api" '支付闸门放行' '不返回 `40320`'; then v=1; fi
      assert_token API_PAUSED_GATE "$v"
      v=0
      if section_15_3 | grep -qF 'PAYSCORE_ENFORCE'; then v=1; fi
      assert_token API_153_SWITCH "$v"
      v=0
      if awk '/^### 6\.2 /{f=1} /^### 6\.3 /{f=0} f' "$api" | grep -qF 'requires_assessment'; then v=1; fi
      assert_token API_ORDER_REQUIRES_ASSESSMENT "$v"
      ;;
    r5)
      local s63b v=0
      s63b="$(section_6_3b)"
      if printf '%s\n' "$s63b" | grep -qF 'id_card_ready' && \
         printf '%s\n' "$s63b" | grep -qF 'id_photo_front' && \
         printf '%s\n' "$s63b" | grep -qF 'id_photo_back' && \
         printf '%s\n' "$s63b" | grep -qF 'face_verified' && \
         printf '%s\n' "$s63b" | grep -qF 'id_photo_other' && \
         printf '%s\n' "$s63b" | grep -qF 'id_photo_other_verified'; then v=1; fi
      assert_token API_ELIG_DOUBLE_DOC "$v"
      v=0
      if printf '%s\n' "$s63b" | grep -qF 'id_card_photos_missing' && \
         printf '%s\n' "$s63b" | grep -qF 'face_not_verified' && \
         printf '%s\n' "$s63b" | grep -qF 'second_doc_missing' && \
         printf '%s\n' "$s63b" | grep -qF 'second_doc_not_verified' && \
         printf '%s\n' "$s63b" | grep -qF 'user_not_found' && \
         printf '%s\n' "$s63b" | grep -qF 'profile_not_ready' && \
         printf '%s\n' "$s63b" | grep -qF 'load_failed'; then v=1; fi
      assert_token API_ELIG_REASONS "$v"
      v=0
      if awk '/^### 6\.2 /{f=1} /^### 6\.3 /{f=0} f' "$api" | grep -qF '40301' && \
         printf '%s\n' "$s63b" | grep -qF '40301'; then v=1; fi
      assert_token API_ZERO_40301 "$v"
      v=0
      if ! printf '%s\n' "$s63b" | grep -qE 'credit_below_threshold|credit_score|min_credit_score|DEPOSIT_WAIVER_MIN_CREDIT|identity_not_student_or_teacher'; then v=1; fi
      assert_token API_ELIG_OLD_ABSENT "$v"
      ;;
    r6)
      local a20 v=0
      a20="$(grep -F '| A20 |' "$h5w" || true)"
      if printf '%s\n' "$a20" | grep -qF '启用期' && \
         printf '%s\n' "$a20" | grep -qF '停用期' && \
         printf '%s\n' "$a20" | grep -qF '直接进支付页'; then v=1; fi
      assert_token H5W_A20_PAUSED_SCOPED "$v"
      v=0
      if grep -F '| 入口展示 |' "$h5w" | grep -qF '停用期' && \
         grep -F '| 入口展示 |' "$h5w" | grep -qF '隐藏'; then v=1; fi
      assert_token H5W_ENTRY_SCOPED "$v"
      ;;
    r7)
      local files="$lease $features $ui $api $h5w" v=0
      local hits
      hits="$(grep -hE '所有订单进入评测页|所有订单必经' $files 2>/dev/null | wc -l | tr -d ' ')"
      verify_lib_emit "GLOBAL_OLD_PHRASE_HITS=$hits"
      [ "$hits" = "0" ] || { echo "# ASSERT_FAIL:GLOBAL_OLD_PHRASE_HITS=$hits" >&2; fail=1; }

      hits="$(grep -hE 'credit_below_threshold|DEPOSIT_WAIVER_MIN_CREDIT|identity_not_student_or_teacher|信用分/会员等级' $files 2>/dev/null | wc -l | tr -d ' ')"
      verify_lib_emit "GLOBAL_OLD_TERM_HITS=$hits"
      [ "$hits" = "0" ] || { echo "# ASSERT_FAIL:GLOBAL_OLD_TERM_HITS=$hits" >&2; fail=1; }

      v=0
      local doc ok=1
      for doc in "$lease" "$features" "$ui" "$api"; do
        has_all "$doc" 'id_card_ready' 'id_photo_front' 'id_photo_back' 'face_verified' 'id_photo_other' 'id_photo_other_verified' || ok=0
      done
      [ "$ok" = "1" ] && v=1
      assert_token GLOBAL_DOUBLE_DOC_CONSISTENT "$v"

      hits="$(grep -hE 'second_doc_verified' $files 2>/dev/null | wc -l | tr -d ' ')"
      verify_lib_emit "GLOBAL_SYNONYM_HITS=$hits"
      [ "$hits" = "0" ] || { echo "# ASSERT_FAIL:GLOBAL_SYNONYM_HITS=$hits" >&2; fail=1; }

      local api_out baseline_file baseline_out cur_unknown base_unknown changed_file unknown_file inter v_changed=0 v_base=0
      api_out="$(bash scripts/api-endpoint-check.sh --check "$api" 2>&1 || true)"
      cur_unknown="$(printf '%s\n' "$api_out" | sed -n 's/^OK=[0-9]* UNKNOWN=\([0-9]*\) TOTAL=.*/\1/p' | tail -n 1)"
      printf '%s\n' "$api_out" | grep -E '^(UNKNOWN_ENDPOINT|BAD_PREFIX):' > tmp/api-3173-unknown.txt || true
      git diff -U0 origin/develop -- "$api" 2>/dev/null | awk '
        /^@@/ {
          if (match($0, /\+[0-9]+(,[0-9]+)?/)) {
            s = substr($0, RSTART + 1, RLENGTH - 1);
            split(s, a, ",");
            start = a[1] + 0;
            count = (a[2] == "" ? 1 : a[2] + 0);
            for (i = 0; i < count; i++) print start + i;
          }
        }' | sort -u > tmp/api-3173-changed-lines.txt
      sed -n 's/.*(line \([0-9]*\)).*/\1/p' tmp/api-3173-unknown.txt | sort -u > tmp/api-3173-unknown-lines.txt
      inter="$(comm -12 tmp/api-3173-changed-lines.txt tmp/api-3173-unknown-lines.txt | wc -l | tr -d ' ')"
      if [ "$inter" = "0" ]; then v_changed=1; fi
      verify_lib_emit "ENDPOINT_CHANGED_UNKNOWN=$inter"
      [ "$inter" = "0" ] || { echo "# ASSERT_FAIL:ENDPOINT_CHANGED_UNKNOWN=$inter" >&2; fail=1; }

      baseline_file="tmp/api-3173-baseline.md"
      git show origin/develop:"$api" > "$baseline_file" 2>/dev/null || true
      baseline_out="$(bash scripts/api-endpoint-check.sh --check "$baseline_file" 2>&1 || true)"
      base_unknown="$(printf '%s\n' "$baseline_out" | sed -n 's/^OK=[0-9]* UNKNOWN=\([0-9]*\) TOTAL=.*/\1/p' | tail -n 1)"
      if [ -n "$cur_unknown" ] && [ -n "$base_unknown" ] && [ "$cur_unknown" -le "$base_unknown" ]; then v_base=1; fi
      assert_token ENDPOINT_BASELINE_OK "$v_base"
      rm -f "$baseline_file" tmp/api-3173-unknown.txt tmp/api-3173-changed-lines.txt tmp/api-3173-unknown-lines.txt
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

for row in "${ROWS[@]}"; do
  run_row "$row"
done

if verify_lib_finish "$ISSUE"; then
  :
else
  fail=1
fi
exit "$fail"
