#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3246.sh — evidence runner for #3246
#   By-ID instrument write/read endpoints reuse the single visibility predicate
#   introduced by #3241 (loadInstrumentForWrite / resolveInstrumentScope):
#   same-tenant out-of-scope -> 403/40300 (zero writes), cross-tenant -> 404,
#   batch -> failed[].reason=access denied, lost/restore unified 403 and no
#   fail-open on NULL current_site_id.
#
# Usage: bash scripts/verify-3246.sh <r1..r11|selfcheck>
#   r1  docs/evidence/3246/R1-status.txt            status endpoints
#   r2  docs/evidence/3246/R2-batch-pricing.txt     batch-pricing endpoint
#   r3  docs/evidence/3246/R3-scrap.txt             scrap endpoint
#   r4  docs/evidence/3246/R4-media-writes.txt      media write endpoints (6)
#   r5  docs/evidence/3246/R5-loss-restore.txt      lost / restore predicate
#   r6  docs/evidence/3246/R6-read-paths.txt        by-ID read endpoints (6)
#   r7  docs/evidence/3246/R7-promo-and-photos.txt  promo overrides + photos upload
#   r8  docs/evidence/3246/R8-org-integrity.txt     site move org sync + import org + backfill
#   r9  docs/evidence/3246/R9-regression.txt        targeted regression + build + compile smoke
#   r10 docs/evidence/3246/R10-docs.txt             docs contract updates
#   r11 docs/evidence/3246/R11-ascii-gate.txt       attributed ascii message gate
# =============================================================================
set -uo pipefail
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|selfcheck) ;;
  *)
    sed -n '3,22p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3246
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3246}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3246-verify}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE"

export FIX_REF="${FIX_REF:-HEAD}"
HEAD_SHA="$(git rev-parse HEAD)"
FIX_SHA="$(git rev-parse "${FIX_REF}^{commit}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 2
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

go_case() { # pkg run-regex raw-log
  local pkg=$1 pattern=$2 raw=$3
  ( cd "$REPO/backend" && heavy go test "$pkg" -count=1 -v -run "$pattern" ) > "$raw" 2>&1
}

finish() { # artifact-basename
  local art="$OUT_DIR/$1" body="$WORK/artifact.body" lib_rc=0 provline
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$body"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" >> "$body" 2>&1
    lib_rc=$?
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$body"
    verify_lib_result fail >> "$body"
    lib_rc=1
  fi
  cat "$body" > "$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    return 1
  fi
  return 0
}

run_row() { # mode-suffix test-regex artifact
  local suffix=$1 pattern=$2 artifact=$3 raw="$WORK/$1.log" test_rc
  go_case ./handlers "$pattern" "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "${suffix}_TEST_EXIT=$test_rc"
  if [ "$test_rc" != "0" ]; then
    fail "定向用例未通过（见 ${suffix}_TEST_EXIT）"
    tail -60 "$raw" >> "$LOG"
  fi
  expect_token "${suffix}_TEST_EXIT" 0
  finish "$artifact" || exit 1
}

case "$MODE" in
  r1)
    raw="$WORK/r1.log"
    go_case ./handlers '^TestInstrumentByIDScope3246Status$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R1_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "状态端点用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R1_TEST_EXIT 0
    expect_token ST_OWN_HTTP 200
    expect_token ST_OWN_APPLIED 1
    expect_token ST_OTHER_HTTP 403
    expect_token ST_OTHER_UNCHANGED 1
    expect_token BST_OWN_UPDATED 1
    expect_token BST_OTHER_FAILED 1
    expect_token BST_OTHER_UNCHANGED 1
    expect_token BST_OTHER_REASON_AD 1
    finish "R1-status.txt" || exit 1
    ;;
  r2)
    raw="$WORK/r2.log"
    go_case ./handlers '^TestInstrumentByIDScope3246BatchPricing$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R2_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "批量设价用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R2_TEST_EXIT 0
    expect_token BP_OWN_UPDATED 1
    expect_token BP_OWN_RATE_APPLIED 1
    expect_token BP_OTHER_FAILED 1
    expect_token BP_OTHER_RATE_UNCHANGED 1
    expect_token BP_OTHER_REASON_AD 1
    expect_token BP_MERCHANT_ROOT_HTTP 200
    finish "R2-batch-pricing.txt" || exit 1
    ;;
  r3)
    raw="$WORK/r3.log"
    go_case ./handlers '^TestInstrumentByIDScope3246Scrap$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R3_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "报废端点用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R3_TEST_EXIT 0
    expect_token SC_OWN_HTTP 200
    expect_token SC_OWN_ARCHIVED 1
    expect_token SC_OTHER_HTTP 403
    expect_token SC_OTHER_AVAILABLE 1
    expect_token SC_XTENANT_HTTP 404
    finish "R3-scrap.txt" || exit 1
    ;;
  r4)
    raw="$WORK/r4.log"
    go_case ./handlers '^TestInstrumentByIDScope3246MediaWrites$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R4_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "媒体写端点用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R4_TEST_EXIT 0
    expect_token MW_OWN_CREATE_HTTP 200
    expect_token MW_CREATE_OTHER_HTTP 403
    expect_token MW_CREATE_OTHER_ROWS 0
    expect_token MW_DISPLAY_OTHER_HTTP 403
    expect_token MW_DISPLAY_OTHER_UNCHANGED 1
    expect_token MW_DELBATCH_OTHER_HTTP 403
    expect_token MW_DELBATCH_OTHER_KEPT 1
    expect_token MW_DELKEY_OTHER_HTTP 403
    expect_token MW_DELKEY_OTHER_KEPT 1
    expect_token MW_DISPLAYIMG_OTHER_HTTP 403
    expect_token MW_DISPLAYIMG_OTHER_UNCHANGED 1
    expect_token MW_COVER_OTHER_HTTP 403
    expect_token MW_COVER_OTHER_UNCHANGED 1
    finish "R4-media-writes.txt" || exit 1
    ;;
  r5)
    raw="$WORK/r5.log"
    go_case ./handlers '^TestInstrumentByIDScope3246Loss$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R5_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "丢失/找回用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R5_TEST_EXIT 0
    expect_token LR_OWN_HTTP 200
    expect_token LR_OTHER_HTTP 403
    expect_token LR_NULLSITE_OTHER_HTTP 403
    expect_token LR_NULLSITE_UNTOUCHED 1
    expect_token LR_MULTISITE_HTTP 200
    expect_token LR_UNKNOWN_HTTP 403
    expect_token LR_XTENANT_HTTP 403
    expect_token LR_UNKNOWN_MATCHES_XTENANT 1
    expect_token RS_OWN_HTTP 200
    expect_token RS_OTHER_HTTP 403
    finish "R5-loss-restore.txt" || exit 1
    ;;
  r6)
    raw="$WORK/r6.log"
    go_case ./handlers '^TestInstrumentByIDScope3246Reads$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R6_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "读取面用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R6_TEST_EXIT 0
    expect_token RD_GET_OWN_HTTP 200
    expect_token RD_GET_OTHER_HTTP 403
    expect_token RD_MEDIA_OTHER_HTTP 403
    expect_token RD_PHOTOS_OTHER_HTTP 403
    expect_token RD_ACTIVITY_OTHER_HTTP 403
    expect_token RD_PRICINGV2_OTHER_HTTP 403
    expect_token RD_GET_XTENANT_HTTP 404
    expect_token RD_MEDIA_XTENANT_HTTP 404
    expect_token RD_ACTIVITY_XTENANT_HTTP 404
    expect_token RD_PRICING_STUB_HTTP 200
    finish "R6-read-paths.txt" || exit 1
    ;;
  r7)
    raw="$WORK/r7.log"
    go_case ./handlers '^TestInstrumentByIDScope3246PromoAndPhotos$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R7_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "促销覆盖/照片上传用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R7_TEST_EXIT 0
    expect_token NW_PHOTOS_OWN_HTTP 200
    expect_token NW_PHOTOS_OTHER_HTTP 403
    expect_token NW_PHOTOS_OTHER_ROWS 0
    expect_token NW_PROMO_GET_OTHER_HTTP 403
    expect_token NW_PROMO_PUT_OTHER_HTTP 403
    expect_token NW_PROMO_OTHER_UNCHANGED 1
    finish "R7-promo-and-photos.txt" || exit 1
    ;;
  r8)
    raw="$WORK/r8.log"
    go_case ./handlers '^TestInstrumentByIDScope3246OrgIntegrity$' "$raw"
    test_rc=$?
    grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
    note "R8_TEST_EXIT=$test_rc"
    [ "$test_rc" = "0" ] || { fail "数据完整性用例未通过"; tail -60 "$raw" >> "$LOG"; }
    expect_token R8_TEST_EXIT 0
    expect_token DI_MOVE_SITE_APPLIED 1
    expect_token DI_MOVE_ORG_SYNCED 1
    expect_token DI_MOVE_ORG_MATCH 1
    expect_token DI_IMPORT_ORG_SET 1
    expect_token DI_BACKFILL_SITE_ORG_ROWS 2
    expect_token DI_BACKFILL_TENANT_ROWS 1
    expect_token DI_BACKFILL_IDEMPOTENT 1
    expect_token DI_BACKFILL_LEFTOVER 0
    finish "R8-org-integrity.txt" || exit 1
    ;;
  r9)
    SCOPE_SEL='^(TestInstrumentsWrite_ExplicitScope_2276|TestInstrumentMedia_ExplicitScope_2276|TestInstrumentMisc_ExplicitScope_2276|TestInstrumentsLeftovers_ExplicitScope_2276|TestInstrumentsLeftovers_MoreRoutes_2276|TestInstrumentDetail_ExplicitScope_2276|TestInstrumentReadEndpointsPerm2587|TestAuthorizedPassthrough2587|TestScope3234Instruments_MultiSiteStaffCurrentSite|TestExportScope2578|TestBindScoped2883Callsites|TestInstrumentLoss.*)$'
    INSTRUMENT_SEL='^(TestInstrumentCRUD|TestBatchDeleteInstruments|TestBatchUpdateInstrumentStatus_.*_2519|TestUpdateInstrumentStatusRoute_2519|TestBatchSetInstrumentPricing_.*|TestBatchPricingLegacyOverridesCompat3183|TestInstrumentMediaBatchType2764|TestPromoOverride_.*|TestGetInstrument_MediaDisplayStorageKey|TestDeleteSingleMedia_StructuredKey|TestBindMigration2878.*|TestBindMigration2880.*|TestBindErrorMessages2603|TestBindErrorMessages2604|TestBindErrorMessages2608|TestErrorMessages2639)$'

    go_case ./handlers "$SCOPE_SEL" "$WORK/r9-scope.log"
    scope_rc=$?
    note "R9_SCOPE_EXIT=$scope_rc"
    [ "$scope_rc" = "0" ] || { fail "范围相关既有用例族未通过"; tail -60 "$WORK/r9-scope.log" >> "$LOG"; }
    note "REG_SCOPE_SUITE_EXIT=$scope_rc"

    go_case ./handlers "$INSTRUMENT_SEL" "$WORK/r9-instrument.log"
    inst_rc=$?
    note "R9_INSTRUMENT_EXIT=$inst_rc"
    [ "$inst_rc" = "0" ] || { fail "乐器既有用例族未通过"; tail -60 "$WORK/r9-instrument.log" >> "$LOG"; }
    note "REG_INSTRUMENT_SUITE_EXIT=$inst_rc"

    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r9-build.log" 2>&1
    build_rc=$?
    tail -20 "$WORK/r9-build.log" >> "$LOG"
    [ "$build_rc" = "0" ] || fail "go build ./... 未通过"
    note "BUILD_EXIT=$build_rc"

    ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 -timeout 10m ) > "$WORK/r9-compile.log" 2>&1
    compile_rc=$?
    tail -20 "$WORK/r9-compile.log" >> "$LOG"
    [ "$compile_rc" = "0" ] || fail "编译冒烟 go test ./... -run '^$' 未通过"
    note "COMPILE_SMOKE_EXIT=$compile_rc"

    expect_token REG_SCOPE_SUITE_EXIT 0
    expect_token REG_INSTRUMENT_SUITE_EXIT 0
    expect_token BUILD_EXIT 0
    expect_token COMPILE_SMOKE_EXIT 0
    finish "R9-regression.txt" || exit 1
    ;;
  r10)
    API_DOC="$REPO/docs/spec/api/api.md"
    PERM_DOC="$REPO/docs/spec/permissions.md"
    for f in "$API_DOC" "$PERM_DOC"; do
      [ -r "$f" ] || fail "文档缺失：$f"
    done

    section_block() { # file heading-regex
      local file=$1 heading=$2 start
      start="$(grep -nE "$heading" "$file" 2>/dev/null | head -1 | cut -d: -f1)"
      [ -n "$start" ] || return 0
      awk -v s="$start" 'NR >= s { if (NR > s && /^#{3,4} /) exit; print }' "$file"
    }
    has_all() { # haystack needle...
      local hay=$1; shift
      local needle
      for needle in "$@"; do
        printf '%s' "$hay" | grep -qF -- "$needle" || return 1
      done
      return 0
    }

    b_get="$(section_block "$API_DOC" '^### 5\.5 乐器详情')"
    b_pricing_stub="$(section_block "$API_DOC" '^### 5\.6 阶梯定价方案')"
    b_pricingv2="$(section_block "$API_DOC" '^### 5\.6\.1 ')"
    b_batchpricing="$(section_block "$API_DOC" '^### 5\.6\.2 ')"
    b_batchstatus="$(section_block "$API_DOC" '^### 5\.6\.3 ')"
    b_status="$(section_block "$API_DOC" '^#### 5\.7\.2 ')"
    b_photos_upload="$(section_block "$API_DOC" '^#### 5\.9\.1 ')"
    b_photos_latest="$(section_block "$API_DOC" '^#### 5\.9\.2 ')"
    b_media_create="$(section_block "$API_DOC" '^#### 5\.10\.2 ')"
    b_media_display="$(section_block "$API_DOC" '^#### 5\.10\.3 ')"
    b_media_delete="$(section_block "$API_DOC" '^#### 5\.10\.4 ')"
    b_media_read="$(section_block "$API_DOC" '^#### 5\.10\.5 ')"
    b_display_image="$(section_block "$API_DOC" '^#### 5\.10\.7 ')"
    b_activity="$(section_block "$API_DOC" '^#### 5\.10\.8 ')"
    b_promo_get="$(section_block "$API_DOC" '^#### 5\.11\.1 ')"
    b_promo_put="$(section_block "$API_DOC" '^#### 5\.11\.2 ')"
    b_loss="$(section_block "$API_DOC" '^#### 5\.12\.3 ')"
    b_perm="$(section_block "$PERM_DOC" '^### 3\.2\.1 ')"

    doc_get_403=0; has_all "$b_get" '403 / 40300' '数据范围' '404 / 40400' && doc_get_403=1
    doc_status_403=0; has_all "$b_status" 'PUT /api/instruments/:id/status' '403 / 40300' '数据范围' && doc_status_403=1
    doc_scrap_scope=0; has_all "$b_status" 'POST /api/instruments/:id/scrap' '403 / 40300' '数据范围' && doc_scrap_scope=1
    doc_batchstatus_ad=0; has_all "$b_batchstatus" 'access denied' '数据范围' && doc_batchstatus_ad=1
    doc_batchpricing_ad=0; has_all "$b_batchpricing" 'access denied' '数据范围' && doc_batchpricing_ad=1
    doc_media_write_403=0
    if has_all "$b_media_create" '403 / 40300' '数据范围' \
      && has_all "$b_media_display" '403 / 40300' '数据范围' \
      && has_all "$b_media_delete" '403 / 40300' '数据范围'; then doc_media_write_403=1; fi
    doc_media_read_403=0; has_all "$b_media_read" '403 / 40300' '404 / 40400' '数据范围' && doc_media_read_403=1
    doc_photos_403=0
    if has_all "$b_photos_upload" '403 / 40300' '数据范围' && has_all "$b_photos_latest" '403 / 40300' '数据范围'; then doc_photos_403=1; fi
    doc_activity_403=0; has_all "$b_activity" '403 / 40300' '404 / 40400' '数据范围' && doc_activity_403=1
    doc_pricingv2_403=0; has_all "$b_pricingv2" '403 / 40300' '数据范围' && doc_pricingv2_403=1
    doc_promo_403=0
    if has_all "$b_promo_get" '403 / 40300' '数据范围' && has_all "$b_promo_put" '403 / 40300' '数据范围'; then doc_promo_403=1; fi
    doc_cover_scope=0; has_all "$b_display_image" 'cover-image' '403 / 40300' '数据范围' && doc_cover_scope=1
    doc_loss_scope=0; has_all "$b_loss" '403 / 40300' '数据范围' 'current_site_id' && doc_loss_scope=1
    doc_perm_range=0; has_all "$b_perm" '403 / 40300' '数据范围' 'access denied' && doc_perm_range=1
    doc_stub=0; has_all "$b_pricing_stub" '静态桩' '不参与' && doc_stub=1

    contradiction=0
    stale_hits="$(grep -nE '仅 tenant 作用域|仅按租户作用域|无组织级隔离' "$API_DOC" "$PERM_DOC" 2>/dev/null || true)"
    if [ -n "$stale_hits" ]; then
      printf '%s\n' "$stale_hits" >> "$LOG"
      contradiction="$(printf '%s\n' "$stale_hits" | grep -c . || true)"
    fi

    note "DOC_GET_403=$doc_get_403"
    note "DOC_STATUS_403=$doc_status_403"
    note "DOC_BATCHSTATUS_AD=$doc_batchstatus_ad"
    note "DOC_BATCHPRICING_AD=$doc_batchpricing_ad"
    note "DOC_MEDIA_WRITE_403=$doc_media_write_403"
    note "DOC_MEDIA_READ_403=$doc_media_read_403"
    note "DOC_PHOTOS_403=$doc_photos_403"
    note "DOC_ACTIVITY_403=$doc_activity_403"
    note "DOC_PRICINGV2_403=$doc_pricingv2_403"
    note "DOC_PROMO_403=$doc_promo_403"
    note "DOC_SCRAP_SCOPE=$doc_scrap_scope"
    note "DOC_COVER_SCOPE=$doc_cover_scope"
    note "DOC_LOSS_SCOPE=$doc_loss_scope"
    note "DOC_PERM_RANGE=$doc_perm_range"
    note "DOC_PRICING_STUB_NOTE=$doc_stub"
    note "DOC_CONTRADICTION=$contradiction"

    expect_token DOC_GET_403 1
    expect_token DOC_STATUS_403 1
    expect_token DOC_BATCHSTATUS_AD 1
    expect_token DOC_BATCHPRICING_AD 1
    expect_token DOC_MEDIA_WRITE_403 1
    expect_token DOC_MEDIA_READ_403 1
    expect_token DOC_PHOTOS_403 1
    expect_token DOC_ACTIVITY_403 1
    expect_token DOC_PRICINGV2_403 1
    expect_token DOC_PROMO_403 1
    expect_token DOC_SCRAP_SCOPE 1
    expect_token DOC_COVER_SCOPE 1
    expect_token DOC_LOSS_SCOPE 1
    expect_token DOC_PERM_RANGE 1
    expect_token DOC_CONTRADICTION 0
    finish "R10-docs.txt" || exit 1
    ;;
  r11)
    base_ref="${BASE_REF:-}"
    [ -n "$base_ref" ] || base_ref="$(jq -r '.base_sha // empty' "$OUT_DIR/claim-base.json" 2>/dev/null || true)"
    [ -n "$base_ref" ] || base_ref="origin/develop"
    if ! git rev-parse --verify "$base_ref^{commit}" >/dev/null 2>&1; then
      echo "ERROR: base ref not resolvable: $base_ref" >&2
      exit 2
    fi
    base_sha="$(git rev-parse "$base_ref^{commit}")"
    note "BASE_REF=$base_ref"
    note "BASE_SHA=$base_sha"

    branch_log="$WORK/r11-branch.log"
    ( unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
      bash scripts/scan-ascii-messages.sh --check ) > "$branch_log" 2>&1
    br_rc=$?
    note "# ASCII raw_branch rc=$br_rc $(grep -E '^(NEW_ASCII|NEW_EXPR|PARSE_ERROR)=' "$branch_log" | paste -sd' ' -)"
    case "$br_rc" in 0|1) ;; *) echo "ERROR: branch ascii scan unavailable (rc=$br_rc)" >&2; exit 2 ;; esac

    base_dir="$WORK/r11-base"
    mkdir -p "$base_dir"
    for p in scripts/scan-ascii-messages.sh docs/ops/ascii-message-baseline.txt \
             docs/ops/ascii-message-expr-baseline.txt backend/handlers backend/middleware; do
      if ! git archive "$base_sha" "$p" | tar -x -C "$base_dir"; then
        echo "ERROR: cannot extract $p from $base_sha" >&2
        exit 2
      fi
    done
    base_log="$WORK/r11-base.log"
    ( cd "$base_dir" && unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
      bash scripts/scan-ascii-messages.sh --check ) > "$base_log" 2>&1
    base_rc=$?
    note "# ASCII raw_base $base_ref rc=$base_rc $(grep -E '^(NEW_ASCII|NEW_EXPR|PARSE_ERROR)=' "$base_log" | paste -sd' ' -)"
    case "$base_rc" in 0|1) ;; *) echo "ERROR: base ascii scan unavailable (rc=$base_rc, base=$base_sha)" >&2; exit 2 ;; esac
    base_parse="$(sed -n 's/^PARSE_ERROR=//p' "$base_log" | tail -1)"
    if [ "${base_parse:-1}" != "0" ]; then
      echo "ERROR: base ascii scan PARSE_ERROR=${base_parse:-<missing>} (base=$base_sha)" >&2
      exit 2
    fi

    branch_lit="$WORK/r11-branch.lit"; base_lit="$WORK/r11-base.lit"
    branch_expr="$WORK/r11-branch.expr"; base_expr="$WORK/r11-base.expr"
    sed -n 's/^NEW_ASCII: //p' "$branch_log" | LC_ALL=C sort -u > "$branch_lit"
    sed -n 's/^NEW_ASCII: //p' "$base_log" | LC_ALL=C sort -u > "$base_lit"
    sed -n 's/^NEW_EXPR: //p' "$branch_log" | LC_ALL=C sort -u > "$branch_expr"
    sed -n 's/^NEW_EXPR: //p' "$base_log" | LC_ALL=C sort -u > "$base_expr"
    literal_new="$(LC_ALL=C comm -13 "$base_lit" "$branch_lit" | grep -c . || true)"
    expr_new="$(LC_ALL=C comm -13 "$base_expr" "$branch_expr" | grep -c . || true)"
    parse_error="$(sed -n 's/^PARSE_ERROR=//p' "$branch_log" | tail -1)"
    if [ "$literal_new" != "0" ]; then
      LC_ALL=C comm -13 "$base_lit" "$branch_lit" | sed 's/^/BRANCH_ONLY_ASCII: /' >> "$LOG"
    fi
    if [ "$expr_new" != "0" ]; then
      LC_ALL=C comm -13 "$base_expr" "$branch_expr" | sed 's/^/BRANCH_ONLY_EXPR: /' >> "$LOG"
    fi
    scan_exit=0
    if [ "${parse_error:-1}" != "0" ]; then scan_exit=2
    elif [ "$literal_new" != "0" ] || [ "$expr_new" != "0" ]; then scan_exit=1; fi

    note "ASCII_NEW_LITERAL=$literal_new"
    note "ASCII_NEW_EXPR=$expr_new"
    note "ASCII_PARSE_ERROR=${parse_error:-<missing>}"
    note "ASCII_SCAN_EXIT=$scan_exit"
    expect_token ASCII_NEW_LITERAL 0
    expect_token ASCII_NEW_EXPR 0
    expect_token ASCII_PARSE_ERROR 0
    expect_token ASCII_SCAN_EXIT 0
    finish "R11-ascii-gate.txt" || exit 1
    ;;
esac

exec 1>/dev/null 2>/dev/null
exit 0
