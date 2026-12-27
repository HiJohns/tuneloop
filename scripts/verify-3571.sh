#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3571.sh — Evidence Contract runner for #3571
#   [Follow-up of #3568] mobile staff entry role-boundary closure
#
# Usage: bash scripts/verify-3571.sh <r1|r2|r3|r4|r5|r6>
#   r1 -> docs/evidence/3571/R1-role-authority.txt
#   r2 -> docs/evidence/3571/R2-staff-loss-role-guards.txt
#   r3 -> docs/evidence/3571/R3-form-price-gate.txt
#   r4 -> docs/evidence/3571/R4-detail-price-gate.txt
#   r5 -> docs/evidence/3571/R5-docs-routes-static.txt
#   r6 -> docs/evidence/3571/R6-mobile-build-regression.txt
#
# Contract tokens live in docs/evidence/3571/plan.md (single source of truth).
# Heavy commands run one at a time through heavy-run.sh (host scope).
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3571
EDIR="$REPO/docs/evidence/$ISSUE"
FE="$REPO/frontend-mobile"
TEST_REL="scripts/page-smoke/staff-instrument-role-3571.test.jsx"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.23.5/bin" "$HOME/.nvm/versions/node/v22.22.3/bin" "$HOME/.nvm/versions/node/v22.21.1/bin" "$HOME/.nvm/versions/node/v22.20.0/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
if [ -z "$NODE_BIN" ] && command -v node >/dev/null 2>&1; then
  ver="$(node -v 2>/dev/null || true)"
  case "$ver" in v22.*) NODE_BIN="$(dirname "$(command -v node)")" ;; esac
fi
if [ -z "$NODE_BIN" ]; then
  echo "INFRA_MISSING: Node 22 not found" >&2
  exit 2
fi
export PATH="$NODE_BIN:$PATH"

mkdir -p "$EDIR"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

note() { printf '%s\n' "$*" >> "$LOG"; }
infra() { echo "INFRA_MISSING:$*" >&2; exit 2; }
heavy() { if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"; else "$@"; fi; }

collect_tokens() {
  local log="$1" re="$2"
  grep -oE "$re" "$log" 2>/dev/null | sort -u >> "$LOG" || true
}

# ---------------------------------------------------------------------------
# r1-r4 — render/page-smoke cases in the shared new test file
# ---------------------------------------------------------------------------
run_case_row() {
  local filter="$1" prefix="$2" regex="$3" log="$WORK/$1.log" rc=0
  ( cd "$FE" && heavy npx vitest run --config vitest.config.js "$TEST_REL" -t "$filter" ) > "$log" 2>&1 || rc=$?
  collect_tokens "$log" "$regex"
  note "${prefix}_VITEST_EXIT=${rc}"
  if [ "$rc" != "0" ]; then
    note "ASSERT_FAIL: vitest exit=$rc"
    grep -E 'AssertionError|FAIL |Error:' "$log" | head -8 >> "$LOG" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# r5 — static source/route/doc assertions
# ---------------------------------------------------------------------------
row_r5() {
  local static_exit=0 val

  # --- routes: H5 + weapp registration/shells
  local h5_ok=1
  for pat in 'path="/staff/instruments"' 'path="/staff/instrument/new"' 'path="/staff/instrument"' \
             'path="/instrument-loss-manage"' 'path="/instrument-loss-register"' 'path="/instrument-loss-detail"'; do
    grep -Fq "$pat" frontend-mobile/src/App-H5.jsx || h5_ok=0
  done
  note "ROUTE_H5_STAFF_LOSS_WIRED=$h5_ok"

  local weapp_ok=1
  for page in staff-instruments staff-instrument-form staff-instrument-detail \
              instrument-loss-manage instrument-loss-register instrument-loss-detail; do
    grep -Fq "'pages-weapp/$page/index'" frontend-mobile/src/app.config.ts || weapp_ok=0
    grep -Fq "'pages/$page/index'" frontend-mobile/src/app.config.ts || weapp_ok=0
    [ -f "frontend-mobile/src/pages-weapp/$page/index.tsx" ] || weapp_ok=0
    [ -f "frontend-mobile/src/pages/$page/index.tsx" ] || weapp_ok=0
  done
  note "ROUTE_WEAPP_STAFF_LOSS_WIRED=$weapp_ok"

  # --- source checks (each helper yields 1/0 and has a negative probe)
  val="$(node - <<'NODE'
const fs = require('fs')
const read = (p) => fs.readFileSync(p, 'utf8')
const util = read('frontend-mobile/src/utils/businessRole.js')
const hook = read('frontend-mobile/src/hooks/useInventoryManagerRole.js')
const pages = [
  'frontend-mobile/src/pages/StaffInstruments.jsx',
  'frontend-mobile/src/pages/StaffInstrumentForm.jsx',
  'frontend-mobile/src/pages/StaffInstrumentDetail.jsx',
  'frontend-mobile/src/pages/InstrumentLossManage.jsx',
  'frontend-mobile/src/pages/InstrumentLossRegister.jsx',
  'frontend-mobile/src/pages/InstrumentLossDetail.jsx',
]
const src = Object.fromEntries(pages.map((p) => [p, read(p)]))

const utilOk = util.includes("Object.freeze(['merchant_admin', 'site_admin'])")
  && util.includes('isInventoryManagerRole')
  && util.includes('normalizeBusinessRole')
const hookOk = hook.includes('/users/me')
  && hook.includes("from '../utils/businessRole'")
  && hook.includes('business_role')
  && hook.includes('isInventoryManagerRole')
const allUse = pages.every((p) => src[p].includes('useInventoryManagerRole'))
const useOk = utilOk && hookOk && allUse

// loss entry: conditional guard before the loss button text
const entryOk = /isInventoryManager\s*&&\s*\([\s\S]{0,500}丢失 \/ 恢复/.test(src[pages[0]])
  && src[pages[0]].includes('useInventoryManagerRole')
// negative probe: unguarded loss entry must fail the same predicate
const naiveEntry = '<Button onClick={goLoss}>丢失 / 恢复</Button>'
const naiveEntryOk = /isInventoryManager\s*&&\s*\([\s\S]{0,500}丢失 \/ 恢复/.test(naiveEntry)

const lossPages = pages.slice(3)
const guardsOk = lossPages.every((p) => {
  const s = src[p]
  return s.includes('useInventoryManagerRole')
    && s.includes('loss-no-permission')
    && s.includes('!isInventoryManager')
    && s.includes('无权限访问该页面')
})

const formOk = /isInventoryManager\s*&&\s*\([\s\S]{0,500}租金设置/.test(src[pages[1]])
  && src[pages[1]].includes('第一阶梯日均价')
  && src[pages[1]].includes('useInventoryManagerRole')

// payload: price keys only assigned inside `if (isInventoryManager)` under handleSubmit
const formSrc = src[pages[1]]
const submitStart = formSrc.indexOf('const handleSubmit')
const submitEnd = formSrc.indexOf('const inputClass')
const submit = submitStart >= 0 && submitEnd > submitStart ? formSrc.slice(submitStart, submitEnd) : ''
const ifIdx = submit.indexOf('if (isInventoryManager)')
const baseIdx = submit.indexOf('body.base_daily_rate')
const pricingIdx = submit.indexOf('body.pricing')
const beforeIf = ifIdx > 0 ? submit.slice(0, ifIdx) : ''
const payloadOk = ifIdx > 0
  && baseIdx > ifIdx && pricingIdx > ifIdx
  && !beforeIf.includes('base_daily_rate')
  && !beforeIf.includes('pricing')
// negative probe: naive body literal with price keys must fail the same predicate
const naiveSubmit = 'const handleSubmit = async () => { const body = { base_daily_rate: 1, pricing: {} } }'
const naiveIf = naiveSubmit.indexOf('if (isInventoryManager)')
const naivePayloadOk = naiveIf > 0 && naiveSubmit.indexOf('base_daily_rate') > naiveIf

const detailOk = /isInventoryManager\s*&&\s*\([\s\S]{0,500}租赁设置/.test(src[pages[2]])
  && src[pages[2]].includes('useInventoryManagerRole')
  && /isInventoryManager \? parsePricing\(instrument\.pricing\) : \[\]/.test(src[pages[2]])
const naiveDetail = '<View><Text>租赁设置</Text></View>'
const naiveDetailOk = /isInventoryManager\s*&&\s*\([\s\S]{0,500}租赁设置/.test(naiveDetail)

const out = {
  SRC_USE_BUSINESS_ROLE_HOOK: useOk ? 1 : 0,
  SRC_LOSS_ENTRY_GATED: entryOk ? 1 : 0,
  SRC_LOSS_PAGES_GUARDED: guardsOk ? 1 : 0,
  SRC_FORM_PRICE_GATED: formOk ? 1 : 0,
  SRC_FORM_PAYLOAD_PRICE_OMITTED: payloadOk ? 1 : 0,
  SRC_DETAIL_PRICE_GATED: detailOk ? 1 : 0,
}
for (const [k, v] of Object.entries(out)) console.log(`${k}=${v}`)
if (naiveEntryOk || naivePayloadOk || naiveDetailOk) console.log('R5_NEGATIVE_PROBE_FAIL=1')
else console.log('R5_NEGATIVE_PROBE_RED=1')
NODE
)"
  printf '%s\n' "$val" | while IFS= read -r line; do [ -n "$line" ] && note "$line"; done
  grep -q '^R5_NEGATIVE_PROBE_FAIL=1' <<< "$val" && static_exit=1

  # --- docs anchors
  local perm_ok=1 ui_ok=1 case_ok=1
  for pat in '移动端员工入口（#3571）' 'loss-no-permission' 'business_role' '租金设置' '租赁设置'; do
    grep -Fq "$pat" docs/spec/permissions.md || perm_ok=0
  done
  for pat in '移动端员工乐器页面角色边界（#3571）' 'loss-no-permission' 'useInventoryManagerRole' '租金设置' '租赁设置'; do
    grep -Fq "$pat" docs/spec/ui/ui.md || ui_ok=0
  done
  for pat in '移动端员工端角色边界（#3571）' '无权限访问该页面' 'business_role' '租金设置' '租赁设置'; do
    grep -Fq "$pat" docs/cases/instrument.md || case_ok=0
  done
  note "DOC_PERMISSIONS_MOBILE=$perm_ok"
  note "DOC_UI_MOBILE=$ui_ok"
  note "DOC_CASE_MOBILE=$case_ok"

  # Negative probe: unmarked/old doc text must fail the anchor check.
  local naive_doc='乐器丢失与恢复入口（员工 weapp + PC 后台）'
  if grep -Fq '移动端员工入口（#3571）' <<< "$naive_doc"; then
    static_exit=1
    note "R5_NEGATIVE_DOC_PROBE_FAIL=1"
  else
    note "R5_NEGATIVE_DOC_PROBE_RED=1"
  fi

  for token in "$h5_ok" "$weapp_ok" "$perm_ok" "$ui_ok" "$case_ok"; do
    [ "$token" = "1" ] || static_exit=1
  done
  # Source tokens must all be 1; parse from collected output.
  for name in SRC_USE_BUSINESS_ROLE_HOOK SRC_LOSS_ENTRY_GATED SRC_LOSS_PAGES_GUARDED \
              SRC_FORM_PRICE_GATED SRC_FORM_PAYLOAD_PRICE_OMITTED SRC_DETAIL_PRICE_GATED; do
    grep -q "^${name}=1$" "$LOG" || static_exit=1
  done

  note "R5_STATIC_EXIT=${static_exit}"
  [ "$static_exit" = "0" ] || note "ASSERT_FAIL: R5 static checks failed"
}

# ---------------------------------------------------------------------------
# r6 — ESLint + targeted vitest + H5/weapp builds + wxml probe
# ---------------------------------------------------------------------------
row_r6() {
  local files=(
    src/utils/businessRole.js
    src/hooks/useInventoryManagerRole.js
    src/pages/StaffInstruments.jsx
    src/pages/StaffInstrumentForm.jsx
    src/pages/StaffInstrumentDetail.jsx
    src/pages/InstrumentLossManage.jsx
    src/pages/InstrumentLossRegister.jsx
    src/pages/InstrumentLossDetail.jsx
    scripts/page-smoke/staff-instrument-role-3571.test.jsx
    scripts/page-smoke/instrument-loss-2615.test.jsx
    scripts/page-smoke/h5-scroll-loss-3375.test.jsx
    scripts/page-smoke/scroll-pagination-3372.test.jsx
  )
  local eslint_log="$WORK/eslint.log" eslint_rc=0
  ( cd "$FE" && heavy npx eslint "${files[@]}" ) > "$eslint_log" 2>&1 || eslint_rc=$?
  local undef
  undef="$(grep -cE 'no-undef' "$eslint_log" 2>/dev/null || true)"
  undef="${undef:-0}"
  note "MOBILE_ESLINT_EXIT=${eslint_rc}"
  note "MOBILE_ESLINT_UNDEF=${undef}"
  if [ "$eslint_rc" != "0" ] || [ "$undef" != "0" ]; then
    note "ASSERT_FAIL: eslint exit=$eslint_rc no-undef=$undef"
    head -30 "$eslint_log" >> "$LOG" 2>/dev/null || true
  fi

  local vt_log="$WORK/vitest.log" vt_rc=0
  ( cd "$FE" && heavy npx vitest run --config vitest.config.js \
      scripts/page-smoke/staff-instrument-role-3571.test.jsx \
      scripts/page-smoke/instrument-loss-2615.test.jsx \
      scripts/page-smoke/h5-scroll-loss-3375.test.jsx \
      scripts/page-smoke/scroll-pagination-3372.test.jsx \
      scripts/page-smoke/staff-instrument-detail-3229.test.jsx \
      scripts/page-smoke/staff-instrument-path-param-3389.test.jsx ) > "$vt_log" 2>&1 || vt_rc=$?
  note "MOBILE_VITEST_EXIT=${vt_rc}"
  if [ "$vt_rc" != "0" ]; then
    note "ASSERT_FAIL: targeted vitest exit=$vt_rc"
    grep -E 'AssertionError|FAIL |Error:' "$vt_log" | head -10 >> "$LOG" 2>/dev/null || true
  fi

  local h5_log="$WORK/h5.log" h5_rc=0
  ( cd "$FE" && heavy npm run build:h5 ) > "$h5_log" 2>&1 || h5_rc=$?
  note "MOBILE_H5_BUILD_EXIT=${h5_rc}"
  if [ "$h5_rc" != "0" ]; then
    note "ASSERT_FAIL: build:h5 exit=$h5_rc"
    tail -20 "$h5_log" >> "$LOG" 2>/dev/null || true
  fi

  local weapp_log="$WORK/weapp.log" weapp_rc=0
  ( cd "$FE" && heavy npm run build:weapp ) > "$weapp_log" 2>&1 || weapp_rc=$?
  note "MOBILE_WEAPP_BUILD_EXIT=${weapp_rc}"
  if [ "$weapp_rc" != "0" ]; then
    note "ASSERT_FAIL: build:weapp exit=$weapp_rc"
    tail -20 "$weapp_log" >> "$LOG" 2>/dev/null || true
  fi

  local raw_count=0
  if [ -d "$FE/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FE/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  else
    note "ASSERT_FAIL: dist-weapp missing after build"
  fi
  note "WEAPP_RAW_HTML_COUNT=${raw_count:-0}"
  [ "${raw_count:-0}" = "0" ] || note "ASSERT_FAIL: weapp wxml contains native HTML tags (${raw_count} files)"
}

case "$MODE" in
  r1) run_case_row 'R1' R1 'ROLE_[A-Z0-9_]+=[0-9]+' ;;
  r2) run_case_row 'R2' R2 '(STAFF_INSTRUMENTS|LOSS)_[A-Z0-9_]+=[0-9]+' ;;
  r3) run_case_row 'R3' R3 'FORM_[A-Z0-9_]+=[0-9]+' ;;
  r4) run_case_row 'R4' R4 'DETAIL_[A-Z0-9_]+=[0-9]+' ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
esac

case "$MODE" in
  r1) ART_REL="R1-role-authority.txt" ;;
  r2) ART_REL="R2-staff-loss-role-guards.txt" ;;
  r3) ART_REL="R3-form-price-gate.txt" ;;
  r4) ART_REL="R4-detail-price-gate.txt" ;;
  r5) ART_REL="R5-docs-routes-static.txt" ;;
  r6) ART_REL="R6-mobile-build-regression.txt" ;;
esac

{ verify_lib_provenance "$ISSUE" || { echo "INFRA: provenance failed" >&2; exit 2; }; cat "$LOG"; } > "$EDIR/$ART_REL"

lib_rc=0
lib_out="$(verify_lib_finish "$ISSUE" 2>&1)" || lib_rc=$?
printf '%s\n' "$lib_out" >> "$EDIR/$ART_REL"

cat "$EDIR/$ART_REL"

rc=0
grep -q '^ASSERT_FAIL' "$LOG" && rc=1
[ "$lib_rc" = "0" ] || rc=1
exit "$rc"
