#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3876.sh — evidence runner for #3876
#   r1 docs sync (5 core docs target semantics + legacy conflict cleanup)
#   r2 backend five-scenario derivation + rental/deposit gates
#   r3 merged review session, queue/open/confirm, row matrix + token CAS
#   r4 cascade delete/replace/admin/PUT + migration normalization/invariants
#   r5 PC merged review queue/dialog DOM + node tests + eslint + build
#   r6 mobile five scenarios + draft/submit CTA tests + eslint + builds + wxml probe
#   all  generate r1..r6 in order and reconcile RESULT lines
#
# Usage: bash scripts/verify-3876.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
# Contract tokens are owned by docs/evidence/3876/plan.md (verify-lib, #3046).
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    *)
      echo "usage: bash scripts/verify-3876.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3876.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3876
OUT_DIR="docs/evidence/$ISSUE"
PC_DIR="$REPO/frontend-pc"
MB_DIR="$REPO/frontend-mobile"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

# Deterministic one-off PostgreSQL for handler/database tests.
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3876}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache-3876}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then printf '%s\n' "$cand"; return 0; fi
  done
  echo "MISSING_INFRA: Node 22 not found" >&2
  return 1
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() { # tok <log> <NAME> -> value or 0
  local v
  v="$(strip_ansi "$1" 2>/dev/null | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

collect_expect() { # collect_expect <log> <token=value> ...
  local log="$1"; shift
  local failed=0 spec token expected v
  for spec in "$@"; do
    token="${spec%%=*}"; expected="${spec#*=}"
    v="$(tok "$log" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" "$expected" || failed=1
  done
  return "$failed"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-docs-sync.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-backend-scenario-gate.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-backend-session-cas.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-backend-cascade-migration.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-pc-review-ui.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-mobile-review-ui.txt" ;;
  esac
}

eslint_undef_count() { # eslint_undef_count <dir> <files...>
  local dir="$1"; shift
  local out="$WORK/eslint-$$.json" rc=0
  ( cd "$dir" && heavy ./node_modules/.bin/eslint --format json "$@" ) > "$out" 2>"$WORK/eslint.err" || rc=$?
  node -e '
    const fs=require("fs");
    let arr=[]; try { arr=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); } catch(e) { console.log("999"); process.exit(0); }
    let n=0; for (const f of arr) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++;
    console.log(String(n));
  ' "$out"
}

run_row() {
  local row="$1"
  local failed=0 log
  case "$row" in
    r1)
      local docs=(
        docs/cases/id-photos.md
        docs/spec/api/api.md
        docs/spec/ui/ui.md
        docs/spec/features.md
        docs/cases/h5-weapp-differences.md
      )
      local files_ok=0
      for f in "${docs[@]}"; do
        if [ -f "$f" ] && grep -q '2027-01-01' "$f"; then files_ok=$((files_ok+1)); fi
      done
      local docs_ok=0
      [ "$files_ok" -eq 5 ] && docs_ok=1
      local core_ok=1
      grep -q '实名认证流程重整（2027-01-01 定稿' docs/cases/id-photos.md || core_ok=0
      grep -q '实施契约（API' docs/cases/id-photos.md || core_ok=0
      grep -q '实名认证流程重整（2027-01-01 定稿，目标语义）' docs/spec/api/api.md || core_ok=0
      grep -q '40904' docs/spec/api/api.md || core_ok=0
      grep -q '2.6.2c-新' docs/spec/ui/ui.md || core_ok=0
      grep -q '保留 / 拒绝' docs/spec/ui/ui.md || core_ok=0
      grep -q '五场景' docs/spec/features.md || core_ok=0
      grep -q 'Token CAS' docs/spec/features.md || core_ok=0
      grep -q '| A38 |' docs/cases/h5-weapp-differences.md || core_ok=0
      grep -q '两端等价' docs/cases/h5-weapp-differences.md || core_ok=0
      [ "$core_ok" = "1" ] || core_ok=0
      local conflict_ok=1
      local n_marker_id n_marker_api n_marker_ui
      n_marker_id=$(grep -c '历史兼容（historical_baseline' docs/cases/id-photos.md || true)
      n_marker_api=$(grep -c '历史兼容（historical_baseline' docs/spec/api/api.md || true)
      n_marker_ui=$(grep -c '历史兼容（historical_baseline' docs/spec/ui/ui.md || true)
      [ "${n_marker_id:-0}" -ge 3 ] || conflict_ok=0
      [ "${n_marker_api:-0}" -ge 1 ] || conflict_ok=0
      [ "${n_marker_ui:-0}" -ge 1 ] || conflict_ok=0
      if grep -q '注册完成即幂等创建独立 `second_doc` 批次；注册核身只处理实名' docs/spec/features.md; then conflict_ok=0; fi
      info "docs_files=$files_ok/5 core_update=$core_ok old_conflict_cleaned=$conflict_ok"
      emit R1_DOCS_OK "$docs_ok"
      emit R1_DOCS_FILES "$files_ok"
      emit R1_CORE_UPDATE_OK "$core_ok"
      emit R1_OLD_CONFLICT_CLEANED "$conflict_ok"
      expect R1_DOCS_OK "$docs_ok" 1 || failed=1
      expect R1_DOCS_FILES "$files_ok" 5 || failed=1
      expect R1_CORE_UPDATE_OK "$core_ok" 1 || failed=1
      expect R1_OLD_CONFLICT_CLEANED "$conflict_ok" 1 || failed=1
      [ "$failed" -eq 0 ] || return 1
      ;;

    r2)
      log="$WORK/r2.log"; local rc=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestIdentityScenarioAndGate3876$' -count=1 -v -timeout 10m ) > "$log" 2>&1 || rc=$?
      info "r2 go_test_rc=$rc"
      if [ "$rc" -ne 0 ]; then
        tail -80 "$log" >&2
        emit R2_SCENARIO_TESTS_PASS 0; emit R2_SCENARIOS 0
        emit R2_SCENARIO1_BLOCKS_ALL 0; emit R2_SCENARIO2_BLOCKS_ALL 0
        emit R2_SCENARIO3_FULL_OK 0; emit R2_SCENARIO3_REDUCED_BLOCK 0
        emit R2_SCENARIO4_FULL_OK 0; emit R2_SCENARIO4_REDUCED_BLOCK 0
        emit R2_SCENARIO5_ALL_OK 0; emit R2_PENDING_COPY_NO_MISSING 0
        return 1
      fi
      grep -E 'R2_[A-Z0-9_]+=' "$log" | sed -E 's/^[[:space:]]*//' | grep -oE 'R2_[A-Z0-9_]+=[0-9]+' | sort -u > "$WORK/r2.tokens" || true
      cat "$WORK/r2.tokens" >> "$log"
      collect_expect "$log" \
        R2_SCENARIO_TESTS_PASS=1 R2_SCENARIOS=5 \
        R2_SCENARIO1_BLOCKS_ALL=1 R2_SCENARIO2_BLOCKS_ALL=1 \
        R2_SCENARIO3_FULL_OK=1 R2_SCENARIO3_REDUCED_BLOCK=1 \
        R2_SCENARIO4_FULL_OK=1 R2_SCENARIO4_REDUCED_BLOCK=1 \
        R2_SCENARIO5_ALL_OK=1 R2_PENDING_COPY_NO_MISSING=1 || failed=1
      ;;

    r3)
      log="$WORK/r3.log"; local rc=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestIdentity(UploadSubmit|ReviewMatrix|ReviewTokenCAS)3876$' -count=1 -v -timeout 10m ) > "$log" 2>&1 || rc=$?
      info "r3 go_test_rc=$rc"
      if [ "$rc" -ne 0 ]; then
        tail -120 "$log" >&2
        for t in R3_REVIEW_TESTS_PASS R3_UPLOAD_NO_SESSION R3_SUBMIT_SINGLE_SESSION R3_MERGED_AUDIT_DIALOG \
          R3_TOKEN_CAS_ROWS1 R3_STALE_TOKEN_ZERO_WRITE R3_CONCURRENT_OPEN_OLD_FAIL \
          R3_DELETE_DURING_REVIEW_FAIL R3_TOKEN_EXPIRED_FAIL R3_TOKEN_CLEARED_ON_SUCCESS \
          R3_ROW_DECISION_MATRIX_OK R3_REJECT_PURGE_KEEP_RULES_OK; do emit "$t" 0; done
        return 1
      fi
      grep -E 'R3_[A-Z0-9_]+=' "$log" | sed -E 's/^[[:space:]]*//' | grep -oE 'R3_[A-Z0-9_]+=[0-9]+' | sort -u > "$WORK/r3.tokens" || true
      cat "$WORK/r3.tokens" >> "$log"
      collect_expect "$log" \
        R3_REVIEW_TESTS_PASS=1 R3_UPLOAD_NO_SESSION=1 R3_SUBMIT_SINGLE_SESSION=1 \
        R3_MERGED_AUDIT_DIALOG=1 R3_TOKEN_CAS_ROWS1=1 R3_STALE_TOKEN_ZERO_WRITE=1 \
        R3_CONCURRENT_OPEN_OLD_FAIL=1 R3_DELETE_DURING_REVIEW_FAIL=1 \
        R3_TOKEN_EXPIRED_FAIL=1 R3_TOKEN_CLEARED_ON_SUCCESS=1 \
        R3_ROW_DECISION_MATRIX_OK=1 R3_REJECT_PURGE_KEEP_RULES_OK=1 || failed=1
      ;;

    r4)
      local hlog="$WORK/r4-handlers.log" dlog="$WORK/r4-db.log" hrc=0 drc=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestIdentityCascade3876$' -count=1 -v -timeout 10m ) > "$hlog" 2>&1 || hrc=$?
      ( cd "$REPO/backend" && heavy go test ./database -run '^TestIdentityReviewMigration3876$' -count=1 -v -timeout 5m ) > "$dlog" 2>&1 || drc=$?
      info "r4 handlers_rc=$hrc db_rc=$drc"
      cat "$hlog" "$dlog" > "$WORK/r4-all.log"
      if [ "$hrc" -ne 0 ] || [ "$drc" -ne 0 ]; then
        tail -120 "$WORK/r4-all.log" >&2
        for t in R4_CASCADE_TESTS_PASS R4_DELETE_PRIMARY_CASCADE R4_OTHER_DOC_RETAINED_UNVERIFIED \
          R4_MERGED_DELETE_OTHER_DOWNGRADE R4_SECOND_ONLY_DELETE_CANCEL R4_ADMIN_SAME_CASCADE \
          R4_PUT_RESET_SAME_CASCADE R4_MIGRATION_NORMALIZED R4_INVARIANT_REPAIRED \
          R4_MIGRATION_ARTIFACTS_OK R4_MIGRATION_AUDIT_NOTIFY; do emit "$t" 0; done
        return 1
      fi
      grep -E 'R4_[A-Z0-9_]+=' "$WORK/r4-all.log" | sed -E 's/^[[:space:]]*//' | grep -oE 'R4_[A-Z0-9_]+=[0-9]+' | sort -u > "$WORK/r4.tokens" || true
      cat "$WORK/r4.tokens" >> "$WORK/r4-all.log"
      collect_expect "$WORK/r4-all.log" \
        R4_CASCADE_TESTS_PASS=1 R4_DELETE_PRIMARY_CASCADE=1 R4_OTHER_DOC_RETAINED_UNVERIFIED=1 \
        R4_MERGED_DELETE_OTHER_DOWNGRADE=1 R4_SECOND_ONLY_DELETE_CANCEL=1 \
        R4_ADMIN_SAME_CASCADE=1 R4_PUT_RESET_SAME_CASCADE=1 \
        R4_MIGRATION_NORMALIZED=1 R4_INVARIANT_REPAIRED=1 \
        R4_MIGRATION_ARTIFACTS_OK=1 R4_MIGRATION_AUDIT_NOTIFY=1 || failed=1
      ;;

    r5)
      local nlog="$WORK/r5-node.log" uilog="$WORK/r5-ui.log" nrc=0 urc=0
      ( cd "$PC_DIR" && heavy node --test \
          tests/faceReviewStart-3826.test.mjs \
          tests/faceReviewCheck-3298.test.mjs \
          tests/faceReviewCheck-3547.test.mjs \
          tests/faceReviewKind.test.mjs \
          tests/faceReviewSecondDoc-3604.test.mjs \
          tests/faceReviewWiring-3298.test.mjs \
          tests/identityReviewMerged-3876.test.mjs ) > "$nlog" 2>&1 || nrc=$?
      heavy node scripts/verify-3876-pc-ui.mjs > "$uilog" 2>&1 || urc=$?
      local undef pcbuild=0
      undef="$(eslint_undef_count "$PC_DIR" src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewCheck.js src/services/api.js)"
      rm -rf "$PC_DIR/dist"
      ( cd "$PC_DIR" && heavy npm run build ) > "$WORK/r5-build.log" 2>&1 || pcbuild=$?
      info "r5 node_rc=$nrc ui_rc=$urc eslint_undef=$undef build_exit=$pcbuild"
      cat "$nlog" "$uilog" > "$WORK/r5-all.log"
      emit R5_PC_LINT_UNDEF "$undef"
      emit R5_PC_BUILD_EXIT "$pcbuild"
      if [ "$nrc" -ne 0 ] || [ "$urc" -ne 0 ]; then
        tail -100 "$WORK/r5-all.log" >&2
        for t in R5_PC_DOM_TESTS_PASS R5_QUEUE_AGGREGATED R5_TARGET_LABEL_BOTH \
          R5_PRIMARY_ACCEPT_FORM R5_PRIMARY_REJECT_REASON R5_SECOND_SWITCH_RETAIN_REJECT \
          R5_CONFIRM_DISABLED_RULES R5_CANCEL_ZERO_SIDE_EFFECT R5_RESULT_MATRIX_OK \
          R5_STALE_TOKEN_UI_409; do emit "$t" 0; done
        expect R5_PC_LINT_UNDEF "$undef" 0 || failed=1
        expect R5_PC_BUILD_EXIT "$pcbuild" 0 || failed=1
        return 1
      fi
      grep -E 'R5_[A-Z0-9_]+=' "$WORK/r5-all.log" | sed -E 's/^[[:space:]]*//' | grep -oE 'R5_[A-Z0-9_]+=[0-9]+' | sort -u > "$WORK/r5.tokens" || true
      cat "$WORK/r5.tokens" >> "$WORK/r5-all.log"
      collect_expect "$WORK/r5-all.log" \
        R5_PC_DOM_TESTS_PASS=1 R5_QUEUE_AGGREGATED=1 R5_TARGET_LABEL_BOTH=1 \
        R5_PRIMARY_ACCEPT_FORM=1 R5_PRIMARY_REJECT_REASON=1 R5_SECOND_SWITCH_RETAIN_REJECT=1 \
        R5_CONFIRM_DISABLED_RULES=1 R5_CANCEL_ZERO_SIDE_EFFECT=1 R5_RESULT_MATRIX_OK=1 \
        R5_STALE_TOKEN_UI_409=1 || failed=1
      expect R5_PC_LINT_UNDEF "$undef" 0 || failed=1
      expect R5_PC_BUILD_EXIT "$pcbuild" 0 || failed=1
      ;;

    r6)
      local n22 nlog="$WORK/r6-vitest.log" nrc=0 unused=0
      n22="$(node22_env)" || return 2
      ( cd "$MB_DIR" && PATH="$n22:$PATH" heavy npx vitest run --config vitest.config.js \
          scripts/page-smoke/identity-review-3876.test.jsx \
          scripts/page-smoke/verify-warning-scenarios-3876.test.jsx \
          scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx \
          scripts/page-smoke/second-doc-interaction-3823.test.jsx \
          scripts/page-smoke/second-doc-resubmit-3518.test.jsx \
          scripts/page-smoke/id-photo-purged-3827.test.jsx \
          scripts/page-smoke/face-verify-resume-3491.test.jsx \
          scripts/page-smoke/edit-profile-resume-3605.test.jsx \
          scripts/page-smoke/face-verify-status-3314.test.jsx \
          scripts/page-smoke/id-photo-face-cta-3531.test.jsx ) > "$nlog" 2>&1 || nrc=$?
      local undef weapp_exit=0 h5_exit=0 native_tags=999
      undef="$(cd "$MB_DIR" && PATH="$n22:$PATH" heavy ./node_modules/.bin/eslint --format json \
        src/pages-weapp/profile/edit/EditProfile.jsx src/pages/FaceVerify.jsx \
        src/components/FaceCaptureUploader.jsx src/components/VerifyWarningBar.jsx \
        src/pages/Checkout.jsx src/pages/OrderDetail.jsx src/pages/Profile.jsx \
        src/pages-weapp/Profile.jsx src/pages-weapp/Checkout.jsx 2>"$WORK/r6-eslint.err" | node -e '
        let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const arr=JSON.parse(s);let n=0;for(const f of arr)for(const m of(f.messages||[]))if(m.ruleId==="no-undef")n++;console.log(String(n));}catch(e){console.log("999");}});')"
      if [ -z "$undef" ]; then undef=999; fi
      rm -rf "$MB_DIR/dist-weapp"
      ( cd "$MB_DIR" && PATH="$n22:$PATH" heavy npm run build:weapp ) > "$WORK/r6-weapp.log" 2>&1 || weapp_exit=$?
      if [ -d "$MB_DIR/dist-weapp" ]; then
        native_tags="$(find "$MB_DIR/dist-weapp" -name '*.wxml' ! -name 'base.wxml' -exec grep -lE '<(div|span|img|button|input|textarea|p|select|a)\b' {} + 2>/dev/null | wc -l | tr -d ' ')"
      else
        native_tags=999
      fi
      rm -rf "$MB_DIR/dist"
      ( cd "$MB_DIR" && PATH="$n22:$PATH" heavy npm run build:h5 ) > "$WORK/r6-h5.log" 2>&1 || h5_exit=$?
      info "r6 vitest_rc=$nrc eslint_undef=$undef weapp_exit=$weapp_exit h5_exit=$h5_exit native_tags=$native_tags"
      echo "--- r6 vitest output ---"
      tail -80 "$nlog"
      emit R6_WXAPP_NATIVE_TAGS "$native_tags"
      emit R6_BUILD_WEAPP_EXIT "$weapp_exit"
      emit R6_BUILD_H5_EXIT "$h5_exit"
      emit R6_ESLINT_UNDEF "$undef"
      if [ "$nrc" -ne 0 ]; then
        for t in R6_MOBILE_RENDER_PASS R6_SUBMIT_SEPARATE_CTA R6_SCENARIO_COPY_OK \
          R6_PENDING_NO_MISSING_TEXT R6_WX_WXAPP_EQUIV; do emit "$t" 0; done
        expect R6_WXAPP_NATIVE_TAGS "$native_tags" 0 || failed=1
        expect R6_BUILD_WEAPP_EXIT "$weapp_exit" 0 || failed=1
        expect R6_BUILD_H5_EXIT "$h5_exit" 0 || failed=1
        expect R6_ESLINT_UNDEF "$undef" 0 || failed=1
        return 1
      fi
      grep -E 'R6_[A-Z0-9_]+=' "$nlog" | sed -E 's/^[[:space:]]*//' | grep -oE 'R6_[A-Z0-9_]+=[0-9]+' | sort -u > "$WORK/r6.tokens" || true
      cat "$WORK/r6.tokens" >> "$nlog"
      collect_expect "$nlog" \
        R6_MOBILE_RENDER_PASS=1 R6_SUBMIT_SEPARATE_CTA=1 R6_SCENARIO_COPY_OK=1 \
        R6_PENDING_NO_MISSING_TEXT=1 R6_WX_WXAPP_EQUIV=1 || failed=1
      expect R6_WXAPP_NATIVE_TAGS "$native_tags" 0 || failed=1
      expect R6_BUILD_WEAPP_EXIT "$weapp_exit" 0 || failed=1
      expect R6_BUILD_H5_EXIT "$h5_exit" 0 || failed=1
      expect R6_ESLINT_UNDEF "$undef" 0 || failed=1
      ;;
  esac
  [ "$failed" -eq 0 ] || return 1
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"; then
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
  if run_row "$row" > "$body" 2>"$WORK/err-$row.log"; then
    row_rc=0
  else
    row_rc=$?
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$WORK/err-$row.log" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  {
    printf '%s\n' "$PROV"
    cat "$body"
  } > "$target"
done

if [ "${#ROWS[@]}" -eq 6 ] || all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
