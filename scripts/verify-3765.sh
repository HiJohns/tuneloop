#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3765.sh — evidence runner for #3765
#   H5 unified page title bar + back control (non-entry pages)
#
# 用法：bash scripts/verify-3765.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3765/R1-h5-header-component.txt
#       vitest jsdom render+fireEvent: H5PageHeader title/back/height+safe-area/
#       no-back/right/testId override/weapp null
#   r2  docs/evidence/3765/R2-h5-header-pages.txt
#       vitest jsdom render+fireEvent: 15 missing/migrated pages title+back,
#       5 entry tabs no back, weapp shared pages no header
#   r3  docs/evidence/3765/R3-header-convergence.txt
#       read-only static audit: migration manifest uses H5PageHeader, raw headers=0,
#       Cart/Home/Profile exceptions preserved, H5/weapp title parity
#   r4  docs/evidence/3765/R4-regression-build.txt
#       Node 22 ESLint(no-undef=0) + npm run smoke + fresh H5/weapp builds + wxml probe
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3765/plan.md。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3765.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3765.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3765
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then printf 'MISSING\n'; else printf '%s\n' "$v"; fi
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-h5-header-component.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-header-pages.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-header-convergence.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-build.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  [ -e "$MOBILE_DIR/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -e "$MOBILE_DIR/node_modules" ]
}

run_vitest() {
  local test_file="$1" pattern="$2" log="$3"
  local rc=0
  if [ -n "$pattern" ]; then
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "scripts/page-smoke/$test_file" -t "$pattern"
    ) > "$log" 2>&1 || rc=$?
  else
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "scripts/page-smoke/$test_file"
    ) > "$log" 2>&1 || rc=$?
  fi
  strip_ansi "$log" > "${log%.log}.clean.log"
  return "$rc"
}

collect_tokens() {
  local clean_log="$1" tokens_file="$2" spec="$3"
  local patterns="" pair name
  for pair in $spec; do
    name="${pair%%=*}"
    if [ -z "$patterns" ]; then patterns="$name"; else patterns="$patterns|$name"; fi
  done
  grep -oE "($patterns)=[0-9-]+" "$clean_log" > "$tokens_file" || true
}

emit_and_check() {
  local tokens_file="$1" spec="$2"
  local pair name expected v rc=0
  for pair in $spec; do
    name="${pair%%=*}"
    expected="${pair#*=}"
    v="$(tok "$tokens_file" "$name")"
    emit "$name" "$v"
    if ! expect "$name" "$v" "$expected"; then rc=1; fi
  done
  return "$rc"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest "h5-page-header-3765.test.jsx" "#3765 COMPONENT" "$WORK/r1-vitest.log" || rc=$?
      info "r1 vitest_exit=$rc"
      local log="$WORK/r1-vitest.clean.log" tokens_file="$WORK/r1-tokens.txt"
      collect_tokens "$log" "$tokens_file" \
        "R1_H5_TITLE_RENDER R1_BACK_CLICK_CALLS R1_HEIGHT_SAFEAREA R1_NO_BACK_WHEN_OMITTED R1_RIGHT_SLOT R1_TESTID_OVERRIDE R1_WEAPP_RENDER_NULL"
      emit_and_check "$tokens_file" \
        "R1_H5_TITLE_RENDER=1 R1_BACK_CLICK_CALLS=1 R1_HEIGHT_SAFEAREA=1 R1_NO_BACK_WHEN_OMITTED=1 R1_RIGHT_SLOT=1 R1_TESTID_OVERRIDE=1 R1_WEAPP_RENDER_NULL=1" \
        || failed=1
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R1_COMPONENT_EXIT "$test_exit"
      expect R1_COMPONENT_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest "h5-page-header-pages-3765.test.jsx" "" "$WORK/r2-vitest.log" || rc=$?
      info "r2 vitest_exit=$rc"
      local log="$WORK/r2-vitest.clean.log" tokens_file="$WORK/r2-tokens.txt"
      collect_tokens "$log" "$tokens_file" \
        "R2_MISSING_TITLE_PAGES R2_MISSING_BACK_PAGES R2_MIGRATED_MEMBERSHIP R2_PAGE_OK R2_PAGE_TITLES_OK R2_PAGE_BACK_OK R2_ENTRY_NO_BACK R2_ENTRY_HEADER_OK R2_WEAPP_NO_HEADER R2_WEAPP_TECH_ENTRY"
      emit_and_check "$tokens_file" \
        "R2_MISSING_TITLE_PAGES=10 R2_MISSING_BACK_PAGES=4 R2_MIGRATED_MEMBERSHIP=1 R2_PAGE_OK=15 R2_PAGE_TITLES_OK=15 R2_PAGE_BACK_OK=15 R2_ENTRY_NO_BACK=1 R2_ENTRY_HEADER_OK=1 R2_WEAPP_NO_HEADER=1 R2_WEAPP_TECH_ENTRY=1" \
        || failed=1
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R2_RENDER_EXIT "$test_exit"
      expect R2_RENDER_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      cat > "$WORK/r3-audit.mjs" <<'EOF'
import fs from 'node:fs'
import path from 'node:path'

const repo = process.argv[2]
const mobile = path.join(repo, 'frontend-mobile')
const read = (rel) => fs.readFileSync(path.join(mobile, rel), 'utf8')

// 52 static-audit migration manifest. EditProfile, account-select and
// MembershipCenter are additionally covered by R2 real render assertions.
const migrated = [
  'pages/About.jsx', 'pages/AccountCancel.jsx', 'pages/AgreementSign.jsx',
  'pages/Checkout.jsx', 'pages/ContentPage.jsx', 'pages/CreditAssessment.jsx',
  'pages/Detail.jsx', 'pages/FaceVerify.jsx', 'pages/InstrumentLossDetail.jsx',
  'pages/InstrumentLossManage.jsx', 'pages/InstrumentLossRegister.jsx',
  'pages/Invoice.jsx', 'pages/InvoiceConfirm.jsx', 'pages/Mall.jsx',
  'pages/MessageDetail.jsx', 'pages/Messages.jsx', 'pages/MyLeases.jsx',
  'pages/MyRepairs.jsx', 'pages/OrderDetail.jsx', 'pages/Payment.jsx',
  'pages/PaymentComplete.jsx', 'pages/ReceiveConfirm.jsx',
  'pages/ReceivingInterface.jsx', 'pages/ReceivingRepairScan.jsx',
  'pages/Register.jsx', 'pages/Renewal.jsx', 'pages/RepairPaymentComplete.jsx',
  'pages/RepairQuote.jsx', 'pages/RepairRequestDetail.jsx', 'pages/RepairScan.jsx',
  'pages/RepairServiceComplete.jsx', 'pages/RepairServiceCreate.jsx',
  'pages/RepairServiceDetail.jsx', 'pages/RepairWorkflow.jsx',
  'pages/ReturnConfirm.jsx', 'pages/ReturnSettlement.jsx', 'pages/Search.jsx',
  'pages/Setting.jsx', 'pages/ShippingInterface.jsx', 'pages/StaffDeliverConfirm.jsx',
  'pages/StaffInstrumentDetail.jsx', 'pages/StaffInstrumentForm.jsx',
  'pages/StaffInstruments.jsx', 'pages/StaffOrders.jsx', 'pages/StaffReceiveConfirm.jsx',
  'pages/Success.jsx', 'pages/TechDetail.jsx', 'pages/TechList.jsx',
  'pages/TechRepairWorkbench.jsx', 'pages/TransitReceive.jsx',
  'pages/TransitShip.jsx', 'pages/TransitWorkbench.jsx',
]

let migratedOk = 0
let rawHeaderCount = 0
const rawPatterns = [/❮/, /<ArrowLeft/, /window\.history\.back\(\)/, /‹<\/Text>/]
for (const rel of migrated) {
  const src = read('src/' + rel)
  const importsHeader = /import\s+H5PageHeader\s+from\s+['"][^'"]*H5PageHeader['"]/.test(src)
  const usesHeader = /<H5PageHeader\b/.test(src)
  if (importsHeader && usesHeader) migratedOk += 1
  for (const re of rawPatterns) {
    if (re.test(src)) rawHeaderCount += 1
  }
}

const cart = read('src/pages/Cart.jsx')
const home = read('src/pages/Home.jsx')
const profile = read('src/pages/Profile.jsx')
const entryExceptionsOk = (
  /cart-header/.test(cart) &&
  !/<H5PageHeader/.test(cart) &&
  !/<H5PageHeader/.test(home) &&
  !/<H5PageHeader/.test(profile) &&
  !/h5-page-back/.test(home) &&
  !/h5-page-back/.test(profile)
) ? 1 : 0

const settingCfg = read('src/pages-weapp/setting/index.config.ts')
const receiveCfg = read('src/pages-weapp/receive-confirm/index.config.ts')
const returnCfg = read('src/pages-weapp/return-confirm/index.config.ts')
const lossCfg = read('src/pages-weapp/instrument-loss-manage/index.config.ts')
const repairCfg = read('src/pages-weapp/repair/index.config.ts')
const lossPage = read('src/pages/InstrumentLossManage.jsx')
const repairPage = read('src/pages/RepairWorkflow.jsx')
const myRepairs = read('src/pages/MyRepairs.jsx')
const weappPayment = read('src/pages-weapp/payment/Payment.jsx')
const titleParityOk = (
  settingCfg.includes('平台规则') &&
  receiveCfg.includes('确认收货') &&
  returnCfg.includes('归还乐器') &&
  lossCfg.includes('乐器丢失 / 恢复') &&
  repairCfg.includes('维修') &&
  lossPage.includes('title="乐器丢失 / 恢复"') &&
  repairPage.includes('title="维修"') &&
  myRepairs.includes('Taro.setNavigationBarTitle') &&
  myRepairs.includes("typeof Taro.setNavigationBarTitle === 'function'") &&
  weappPayment.includes('Taro.setNavigationBarTitle') &&
  weappPayment.includes("typeof Taro.setNavigationBarTitle === 'function'")
) ? 1 : 0

process.stdout.write(`R3_MIGRATED_FILES_OK=${migratedOk}\n`)
process.stdout.write(`R3_RAW_HEADER_COUNT=${rawHeaderCount}\n`)
process.stdout.write(`R3_ENTRY_EXCEPTIONS_OK=${entryExceptionsOk}\n`)
process.stdout.write(`R3_TITLE_PARITY_OK=${titleParityOk}\n`)
const ok = migratedOk === 52 && rawHeaderCount === 0 && entryExceptionsOk === 1 && titleParityOk === 1
process.exit(ok ? 0 : 1)
EOF
      local rc=0
      node "$WORK/r3-audit.mjs" "$REPO" > "$WORK/r3-audit.log" 2>&1 || rc=$?
      strip_ansi "$WORK/r3-audit.log" > "$WORK/r3-audit.clean.log"
      info "r3 audit_exit=$rc"
      cat "$WORK/r3-audit.clean.log"
      local tokens_file="$WORK/r3-tokens.txt"
      grep -oE '(R3_MIGRATED_FILES_OK|R3_RAW_HEADER_COUNT|R3_ENTRY_EXCEPTIONS_OK|R3_TITLE_PARITY_OK)=[0-9-]+' \
        "$WORK/r3-audit.clean.log" > "$tokens_file" || true
      emit_and_check "$tokens_file" \
        "R3_MIGRATED_FILES_OK=52 R3_RAW_HEADER_COUNT=0 R3_ENTRY_EXCEPTIONS_OK=1 R3_TITLE_PARITY_OK=1" \
        || failed=1
      local audit_exit=0
      [ "$rc" -eq 0 ] || audit_exit=1
      emit R3_AUDIT_EXIT "$audit_exit"
      expect R3_AUDIT_EXIT "$audit_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      local eslint_log="$WORK/r4-eslint.log" eslint_json="$WORK/r4-eslint.json" eslint_rc=0
      local eslint_files=()
      while IFS= read -r f; do
        case "$f" in
          frontend-mobile/src/*.js|frontend-mobile/src/*.jsx|frontend-mobile/src/*.mjs)
            eslint_files+=("${f#frontend-mobile/}") ;;
        esac
      done < <(git -C "$REPO" diff --name-only origin/develop...HEAD -- frontend-mobile/src 2>/dev/null || true)
      if [ "${#eslint_files[@]}" -eq 0 ]; then
        echo "MISSING_INFRA: no changed product files for ESLint" >&2
        return 2
      fi
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" "${eslint_files[@]}"
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_no_undef
      eslint_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("999"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo 999)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 eslint_rc=$eslint_rc files=${#eslint_files[@]} no_undef=$eslint_no_undef"
      emit R4_ESLINT_EXIT "$eslint_exit"
      emit R4_ESLINT_UNDEF "$eslint_no_undef"
      expect R4_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R4_ESLINT_UNDEF "$eslint_no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then tail -n 60 "$eslint_log" >&2 || true; fi

      local smoke_log="$WORK/r4-smoke.log" smoke_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run smoke -- --retry=2
      ) > "$smoke_log" 2>&1 || smoke_rc=$?
      strip_ansi "$smoke_log" > "$WORK/r4-smoke.clean.log"
      local smoke_exit=0 smoke_pass=0
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      if [ "$smoke_rc" -eq 0 ] \
        && grep -qE '[0-9]+ passed' "$WORK/r4-smoke.clean.log" \
        && ! grep -qE '[0-9]+ failed' "$WORK/r4-smoke.clean.log"; then
        smoke_pass=1
      fi
      info "r4 smoke_rc=$smoke_rc passed=$smoke_pass"
      emit R4_SMOKE_EXIT "$smoke_exit"
      emit R4_SMOKE_TESTS_PASS "$smoke_pass"
      expect R4_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      expect R4_SMOKE_TESTS_PASS "$smoke_pass" 1 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then tail -n 100 "$WORK/r4-smoke.clean.log" >&2 || true; failed=1; fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build_h5_rc=$h5_rc"
      emit R4_H5_BUILD_EXIT "$h5_exit"
      expect R4_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then tail -n 60 "$h5_log" >&2 || true; fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build_weapp_rc=$weapp_rc"
      emit R4_WEAPP_BUILD_EXIT "$weapp_exit"
      expect R4_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then tail -n 60 "$weapp_log" >&2 || true; fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r4 raw_html_count=$raw_html_count"
      emit R4_WEAPP_RAW_HTML "$raw_html_count"
      expect R4_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
