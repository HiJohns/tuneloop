#!/usr/bin/env bash
# #2612 证据生成器 — PC 端 117 处 catch 直出 e.message 收敛到 userFacingErrorMessage。
#
# 用法：bash scripts/verify-2612.sh <r1..r6|r1b|r8|gate>
#   r1  docs/evidence/2612/R1-triage-table.txt   判定表（tier/reachable/fallback 全覆盖）
#   r2  docs/evidence/2612/R2-batch-b1b2.txt      B1+B2 批（52 行 / 10 文件）
#   r3  docs/evidence/2612/R3-batch-b3b4.txt      B3+B4 批（65 行 / 27 文件）
#   r4  docs/evidence/2612/R4-residual-scan.txt   全仓残留 + 改动文件集一致性
#   r5  docs/evidence/2612/R5-build-lint.txt      PC 构建 + ESLint
#   r6  docs/evidence/2612/R6-state-family.txt    state→UI 第二族（S1–S3，7 处 / 7 文件）
#   r1b docs/evidence/2612/R7-tier-sum.txt        tier 六项真实求和（Rev.4 ⑥a / R7）
#   r8  docs/evidence/2612/R8-fallback-regex.txt  补文案表按模式正则匹配（Rev.4 ⑥b / R8）
#   gate                                          定向回归（r1+r2+r3+r4+r6 断言，供 pre-ready P4）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，次行 `# tree=<HEAD sha>`。
# 站点口径唯一实现 = scripts/scan-catch-guard-2609.sh（本单新增 --table / --base）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="89f8d434f676398bf0e3b2aa5786955973fb64f1"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="fce5ce63afb51774dc1e56475c699bb1d7c1b392"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r1b|r2|r3|r4|r5|r6|r8|gate) ;;
  *)
    echo "usage: $0 <r1..r6|r1b|r8|gate>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
mkdir -p "$REPO/tmp"
ISSUE=2612
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_COMMIT:-}" ]; then
  FIX_COMMIT="${FIX_COMMIT:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_COMMIT:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: fix commit not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
# Rev.3 D8：PRE_REF（最早 fix 的父提交 = 修前快照 + diff 基座）与 FIX_REF（最新 fix = provenance）分离。
if [ -z "${PRE_REF:-}" ]; then
  PRE_REF="$(git rev-parse "${FIX_FIRST_PIN}^" 2>/dev/null || true)"
fi
[ -n "$PRE_REF" ] || { echo "FATAL: cannot resolve PRE_REF" >&2; exit 3; }
git merge-base --is-ancestor "$PRE_REF" "$HEAD_SHA" || { echo "FATAL: PRE_REF not ancestor of HEAD" >&2; exit 3; }
BASE_REF="${BASE_REF:-$PRE_REF}"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ':(exclude)tmp')" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
TREE_LINE="# tree=$HEAD_SHA"
PRE_LINE="# pre_ref=$PRE_REF"

SCANNER="scripts/scan-catch-guard-2609.sh"
SRC="frontend-pc/src"

# 批次文件清单（与 #2612 正文 / 判定表 FILES= 同口径）
B1_FILES="$SRC/pages/System/UserManagement.jsx $SRC/pages/System/GiftPolicies.jsx $SRC/pages/System/AuditLogPage.jsx $SRC/pages/System/TechnicianProfiles.jsx"
B2_FILES="$SRC/pages/admin/instrument/Detail.jsx $SRC/pages/admin/instrument/List.jsx $SRC/pages/admin/property/List.jsx $SRC/pages/admin/category/List.jsx $SRC/pages/admin/instrument/BatchImport.jsx $SRC/pages/admin/instrument/Form.jsx"
B3_FILES="$SRC/pages/admin/inventory/RentSetting.jsx $SRC/pages/admin/face-review/index.jsx $SRC/pages/admin/warnings/WarningSettings.jsx $SRC/pages/admin/warnings/SmtpSettings.jsx $SRC/pages/admin/platform-staff/index.jsx $SRC/pages/admin/pricing/MerchantPricingConfig.jsx $SRC/pages/admin/audit/DamageAssessment.jsx $SRC/pages/admin/transit/TransitCenter.jsx $SRC/pages/admin/payments/PaymentList.jsx $SRC/pages/admin/billing/BillingDashboard.jsx"
B4_FILES="$SRC/pages/StaffManagement.jsx $SRC/pages/WarehouseManagement.jsx $SRC/pages/merchant/NotificationSettings.jsx $SRC/pages/StaffBulkImport.jsx $SRC/pages/SiteManagement.jsx $SRC/pages/SiteBulkImport.jsx $SRC/pages/LeaseLedger.jsx $SRC/pages/InviteManagement.jsx $SRC/pages/DirectMemberManagement.jsx $SRC/pages/DepositFlow.jsx $SRC/components/IdPhotoDisplay.jsx $SRC/pages/StaffResetPassword.jsx $SRC/pages/StaffEdit.jsx $SRC/pages/MerchantManagement.jsx $SRC/pages/IAMSyncPage.jsx $SRC/pages/FinanceConfig.jsx $SRC/components/MerchantMemberManagement.jsx"
B1B2_FILES="$B1_FILES $B2_FILES"
B3B4_FILES="$B3_FILES $B4_FILES"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

require_tokens() { # log tok...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

count_sites() { # "<file list>" [base] -> PRE_SITES of that subset
  local files="$1" base="$2"
  if [ -n "$base" ]; then
    bash "$SCANNER" --table --base "$base" --files "$files" | sed -n 's/^PRE_SITES=//p'
  else
    bash "$SCANNER" --table --files "$files" | sed -n 's/^PRE_SITES=//p'
  fi
}

LOG="$REPO/tmp/verify-2612-${MODE}.log"
: > "$LOG"
RC=0
ART=""
NAME=""

case "$MODE" in
  r1)
    NAME="R1-triage-table.txt"
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "SCAN_CMD=bash $SCANNER --table --base $BASE_REF"
      echo "SCAN_BASE=$BASE_REF"
      bash "$SCANNER" --table --base "$BASE_REF" 2>&1
      echo "SCAN_EXIT=$?"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PRE_SITES=117' 'PRE_FILES=37' 'TIER_ROWS=117' \
      'UNCLASSIFIED_ROWS=0' 'FALLBACK_ASCII_LEAK=0' 'NO_FALLBACK_ROWS=0' \
      'TIER_T1_T6_SUM=117' 'SCAN_EXIT=0' || RC=1
    ;;
  r2|r3)
    if [ "$MODE" = "r2" ]; then
      NAME="R2-batch-b1b2.txt"; FILES="$B1B2_FILES"; WANT="B1_SITES=14 B2_SITES=38 B1B2_GUARDED=52"
    else
      NAME="R3-batch-b3b4.txt"; FILES="$B3B4_FILES"; WANT="B3_SITES=24 B4_SITES=41 B3B4_GUARDED=65"
    fi
    B1_SITES="$(count_sites "$B1_FILES" "$BASE_REF")"
    B2_SITES="$(count_sites "$B2_FILES" "$BASE_REF")"
    B3_SITES="$(count_sites "$B3_FILES" "$BASE_REF")"
    B4_SITES="$(count_sites "$B4_FILES" "$BASE_REF")"
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "SCAN_CMD=bash $SCANNER --files \"<batch files>\""
      echo "B1_SITES=$B1_SITES"
      echo "B2_SITES=$B2_SITES"
      echo "B3_SITES=$B3_SITES"
      echo "B4_SITES=$B4_SITES"
      # shellcheck disable=SC2086
      bash "$SCANNER" --files "$FILES" 2>&1
    } > "$LOG" 2>&1
    GUARDED="$(sed -n 's/^CATCH_GUARDED=//p' "$LOG" | tail -1)"
    RESIDUAL="$(sed -n 's/^CATCH_RAW=//p' "$LOG" | tail -1)"
    if [ "$MODE" = "r2" ]; then
      echo "B1B2_GUARDED=$GUARDED" >> "$LOG"
      echo "B1B2_RESIDUAL=$RESIDUAL" >> "$LOG"
      require_tokens "$LOG" $WANT 'B1B2_GUARDED=52' 'B1B2_RESIDUAL=0' 'CATCH_FALLBACK_OK=52' || RC=1
    else
      echo "B3B4_GUARDED=$GUARDED" >> "$LOG"
      echo "B3B4_RESIDUAL=$RESIDUAL" >> "$LOG"
      require_tokens "$LOG" $WANT 'B3B4_GUARDED=65' 'B3B4_RESIDUAL=0' 'CATCH_FALLBACK_OK=65' || RC=1
    fi
    ;;
  r4)
    NAME="R4-residual-scan.txt"
    TMPD="$REPO/tmp/verify-2612-r4"; mkdir -p "$TMPD"
    # 本单自己的改动集 = 所有 fix(issue-2612) 提交（跳过 merge）触及的文件；
# 不能用 PRE_REF..FIX_SHA 区间——区间里含合并 develop 的 merge commit，会把他人改动算进来。
    FIX_COMMITS="$(git rev-list --no-merges --grep='^fix(issue-2612)' HEAD)"
    DIFF_FILES="$(git show --name-only --format='' $FIX_COMMITS -- "$SRC" | sed '/^$/d' | sort -u)"
    printf '%s\n' "$DIFF_FILES" > "$TMPD/diff.list"
    bash "$SCANNER" --table --base "$BASE_REF" | sed -n 's/^FILES=//p' | tr ' ' '\n' | sed '/^$/d' | sort -u > "$TMPD/catch.list"
    bash "$SCANNER" --state-table --base "$BASE_REF" | sed -n 's/^PRE_STATE_FILES_LIST=//p' | tr ' ' '\n' | sed '/^$/d' | sort -u > "$TMPD/state.list"
    CATCH_FILES="$(wc -l < "$TMPD/catch.list" | tr -d ' ')"
    STATE_FILES="$(wc -l < "$TMPD/state.list" | tr -d ' ')"
    FAMILY_OVERLAP_FILES="$(comm -12 "$TMPD/catch.list" "$TMPD/state.list" | wc -l | tr -d ' ')"
    comm -13 "$TMPD/catch.list" "$TMPD/state.list" > "$TMPD/state-only.list"
    STATE_ONLY="$(wc -l < "$TMPD/state-only.list" | tr -d ' ')"
    cat "$TMPD/catch.list" "$TMPD/state.list" | sort -u > "$TMPD/union.list"
    UNION_FILES="$(wc -l < "$TMPD/union.list" | tr -d ' ')"
    CATCH_DIFF_FILES="$(comm -12 "$TMPD/diff.list" "$TMPD/catch.list" | wc -l | tr -d ' ')"
    STATE_DIFF_FILES="$(comm -12 "$TMPD/diff.list" "$TMPD/state.list" | wc -l | tr -d ' ')"
    STATE_ONLY_DIFF_FILES="$(comm -12 "$TMPD/diff.list" "$TMPD/state-only.list" | wc -l | tr -d ' ')"
    GIT_DIFF_FILES="$(wc -l < "$TMPD/diff.list" | tr -d ' ')"
    FILES_MATCH=0
    [ -z "$(diff "$TMPD/diff.list" "$TMPD/union.list")" ] && FILES_MATCH=1
    # Rev.6 D14：文件集断言 = 分族计数 + allowlist（每项带 Issue 号）。
    # EXTRA_DIFF_ALLOWLIST 只登记「确实超出两族」的文件，格式 `<path>#<issue>`。
    EXTRA_DIFF_ALLOWLIST="${EXTRA_DIFF_ALLOWLIST:-}"
    comm -23 "$TMPD/diff.list" "$TMPD/union.list" > "$TMPD/extra.list"
    EXTRA_DIFF_FILES="$(wc -l < "$TMPD/extra.list" | tr -d ' ')"
    EXTRA_UNLINKED=0
    while IFS= read -r extra; do
      [ -n "$extra" ] || continue
      found=0
      for entry in $EXTRA_DIFF_ALLOWLIST; do
        case "$entry" in
          "$extra"#'#'[0-9]*) found=1 ;;
        esac
      done
      [ "$found" = "1" ] || EXTRA_UNLINKED=$((EXTRA_UNLINKED + 1))
    done < "$TMPD/extra.list"
    # #2609 三页必须未被本单触碰
    EXCL_PAGES="$SRC/pages/System/BannerManagePage.jsx $SRC/pages/System/MallImageManageCard.jsx $SRC/InstrumentStock.jsx"
    EXCL_UNTOUCHED=0
    for p in $EXCL_PAGES; do
      printf '%s\n' "$DIFF_FILES" | grep -Fxq "$p" || EXCL_UNTOUCHED=$((EXCL_UNTOUCHED + 1))
    done
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "SCAN_CMD=bash $SCANNER (full src) + --table/--state-table --base $BASE_REF"
      bash "$SCANNER" 2>&1
      echo "PRE_REF=$PRE_REF"
      echo "FIX_REF=$FIX_SHA"
      echo "CATCH_FILES=$CATCH_FILES"
      echo "STATE_FILES=$STATE_FILES"
      echo "FAMILY_OVERLAP_FILES=$FAMILY_OVERLAP_FILES"
      echo "STATE_ONLY_FILES=$STATE_ONLY"
      echo "UNION_FILES=$UNION_FILES"
      echo "CATCH_DIFF_FILES=$CATCH_DIFF_FILES"
      echo "STATE_DIFF_FILES=$STATE_DIFF_FILES"
      echo "STATE_ONLY_DIFF_FILES=$STATE_ONLY_DIFF_FILES"
      echo "GIT_DIFF_FILES=$GIT_DIFF_FILES"
      echo "FILES_MATCH_TABLE=$FILES_MATCH"
      echo "EXTRA_DIFF_FILES=$EXTRA_DIFF_FILES"
      echo "EXTRA_DIFF_ALLOWLIST=${EXTRA_DIFF_ALLOWLIST:-none}"
      if [ "$EXTRA_UNLINKED" = "0" ]; then
        echo "EXTRA_DIFF_ALLOWLIST_LINKED=1"
      else
        echo "EXTRA_DIFF_ALLOWLIST_LINKED=0"
        echo "EXTRA_DIFF_UNLINKED=$EXTRA_UNLINKED"
      fi
      echo "INSCOPE_EXCLUDE_2609=$EXCL_UNTOUCHED"
      echo "DIFF_FILES:"
      printf '%s\n' "$DIFF_FILES"
    } > "$LOG" 2>&1
    RAW="$(sed -n 's/^CATCH_RAW=//p' "$LOG" | tail -1)"
    echo "RESIDUAL_PC_RAW=$RAW" >> "$LOG"
    if [ "$RAW" = "0" ]; then
      echo "OUT_OF_SCOPE_SITES=0" >> "$LOG"
    else
      echo "OUT_OF_SCOPE_SITES=$RAW" >> "$LOG"
    fi
    require_tokens "$LOG" 'RESIDUAL_PC_RAW=0' 'OUT_OF_SCOPE_SITES=0' \
      'INSCOPE_EXCLUDE_2609=3' 'CATCH_FILES=37' 'STATE_FILES=7' \
      'FAMILY_OVERLAP_FILES=5' 'UNION_FILES=39' 'CATCH_DIFF_FILES=37' \
      'STATE_DIFF_FILES=7' 'STATE_ONLY_FILES=2' 'GIT_DIFF_FILES=39' \
      'FILES_MATCH_TABLE=1' 'EXTRA_DIFF_FILES=0' 'EXTRA_DIFF_ALLOWLIST_LINKED=1' || RC=1
    ;;

  r5)
    NAME="R5-build-lint.txt"
    LINT_FILES="$(git diff --name-only "$BASE_REF"..HEAD -- "$SRC" | grep -E '\.(js|jsx)$' | tr '\n' ' ')"
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "BUILD_CMD=cd frontend-pc && npm run build (via heavy-run.sh)"
      ( cd "$REPO/frontend-pc" && "$HEAVY_RUN" --timeout 1800 -- npm run build ) > "$REPO/tmp/verify-2612-build.log" 2>&1
      PC_BUILD=$?
      echo "PC_BUILD=$PC_BUILD"
      tail -6 "$REPO/tmp/verify-2612-build.log"
      echo "LINT_CMD=cd frontend-pc && npx eslint <changed files>"
      LINT_LOG="$REPO/tmp/verify-2612-eslint.log"
      # shellcheck disable=SC2086
      ( cd "$REPO/frontend-pc" && npx eslint $(printf '%s\n' $LINT_FILES | sed "s#^$SRC/#src/#") ) > "$LINT_LOG" 2>&1
      LINT_RC=$?
      echo "LINT_EXIT=$LINT_RC"
      tail -12 "$LINT_LOG"
      if [ "$PC_BUILD" = "0" ] && [ "$LINT_RC" = "0" ]; then
        echo "BUILD_LINT_OK=1"
      else
        echo "BUILD_LINT_OK=0"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PC_BUILD=0' 'LINT_EXIT=0' 'BUILD_LINT_OK=1' || RC=1
    ;;
  r6)
    NAME="R6-state-family.txt"
    CATCH_OUT="$(bash "$SCANNER" 2>&1)"
    PRE_STATE_OUT="$(bash "$SCANNER" --state-table --base "$BASE_REF" 2>&1)"
    POST_STATE_OUT="$(bash "$SCANNER" --state-table 2>&1)"
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "SCAN_CMD=bash $SCANNER --state-table [--base $BASE_REF]"
      echo "PRE_REF=$PRE_REF"
      echo "FIX_REF=$FIX_SHA"
      echo "--- pre (state family, --base $BASE_REF) ---"
      printf '%s\n' "$PRE_STATE_OUT"
      echo "--- post (state family, working tree) ---"
      printf '%s\n' "$POST_STATE_OUT"
      echo "--- catch family (must stay unpolluted) ---"
      printf '%s\n' "$CATCH_OUT" | grep -E '^(CATCH_SITES|CATCH_RAW|CATCH_GUARDED|CATCH_FALLBACK_OK|CATCH_RAW_FILES|HELPER_GATE|CATCH_MESSAGE|CATCH_NETWORK_FALLBACK)='
      echo "STATE_TIER_SEMANTICS=STATE_TIER_* describe the post-fix expression form; tier split of the defect is PRE_STATE_TIER_*"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PRE_STATE_SITES=7' 'PRE_STATE_FILES=7' \
      'PRE_STATE_TIER_S1=2' 'PRE_STATE_TIER_S2=4' 'PRE_STATE_TIER_S3=1' \
      'STATE_SITES=7' 'STATE_GUARDED=7' 'RESIDUAL_STATE_MSG=0' \
      'STATE_FALLBACK_ASCII_LEAK=0' 'STATE_FALLBACK_MISSING=0' \
      'CATCH_RAW=0' 'CATCH_GUARDED=125' || RC=1
    ;;

  r1b)
    NAME="R7-tier-sum.txt"
    TMP_T="$REPO/tmp/verify-2612-r1b"; mkdir -p "$TMP_T"
    bash "$SCANNER" --table --base "$BASE_REF" > "$TMP_T/table.out" 2>&1
    val() { sed -n "s/^$1=//p" "$TMP_T/table.out" | tail -1; }
    T1="$(val TIER_T1_SUM)"; T2="$(val TIER_T2_SUM)"; T3="$(val TIER_T3_SUM)"
    T4="$(val TIER_T4_SUM)"; T5="$(val TIER_T5_SUM)"; T6="$(val TIER_T6_SUM)"
    REPORTED_SUM="$(val TIER_T1_T6_SUM)"; ROWS="$(val TIER_ROWS)"
    RECOMPUTED=$(( ${T1:-0} + ${T2:-0} + ${T3:-0} + ${T4:-0} + ${T5:-0} + ${T6:-0} ))
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "# R7（Rev.4 ⑥a）：六项 tier 独立计数之和必须等于 TIER_ROWS，不得用 total 自证"
      echo "SCAN_CMD=bash $SCANNER --table --base $BASE_REF"
      grep -E '^(TIER_T[1-6]_SUM|TIER_T1_T6_SUM|TIER_ROWS|SUM_NOT_TOTAL|UNCLASSIFIED_ROWS)=' "$TMP_T/table.out"
      echo "TIER_SUM_RECOMPUTED=$RECOMPUTED"
      echo "TIER_SUM_REPORTED=$REPORTED_SUM"
      echo "TIER_SUM_ROWS=$ROWS"
      if [ "$RECOMPUTED" = "$REPORTED_SUM" ] && [ "$RECOMPUTED" = "$ROWS" ] && [ "$ROWS" -gt 0 ]; then
        echo "TIER_SUM_INDEPENDENT=1"
      else
        echo "TIER_SUM_INDEPENDENT=0"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'TIER_T1_SUM=46' 'TIER_T2_SUM=27' 'TIER_T3_SUM=40' \
      'TIER_T4_SUM=1' 'TIER_T5_SUM=2' 'TIER_T6_SUM=1' 'TIER_T1_T6_SUM=117' \
      'SUM_NOT_TOTAL=1' 'TIER_SUM_INDEPENDENT=1' 'UNCLASSIFIED_ROWS=0' || RC=1
    ;;
  r8)
    NAME="R8-fallback-regex.txt"
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "# R8（Rev.4 ⑥b）：补文案表按模式（文件正则 + 代码片段正则）匹配，禁止 file:line 字面量键"
      echo "FALLBACK_RULES_HEAD:"
      awk '/^FALLBACK_RULES=/{f=1} f{print; n++} n>=6{exit}' "$SCANNER" | sed 's/^/  /'
      bash "$SCANNER" --table --base "$BASE_REF" 2>&1 | grep -E '^FALLBACK_(MATCH_REGEX|LITERAL_PATH|MISSING|PATTERN_HITS)='
      echo "FALLBACK_SITES_REQUIRING_FIX=5"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'FALLBACK_MATCH_REGEX=1' 'FALLBACK_LITERAL_PATH=0' \
      'FALLBACK_MISSING=0' 'FALLBACK_PATTERN_HITS=5' || RC=1
    ;;
  gate)
    NAME=""
    TMPD="$REPO/tmp/verify-2612-gate"; mkdir -p "$TMPD"
    FIX_COMMITS="$(git rev-list --no-merges --grep='^fix(issue-2612)' HEAD)"
    git show --name-only --format='' $FIX_COMMITS -- "$SRC" | sed '/^$/d' | sort -u > "$TMPD/diff.list"
    bash "$SCANNER" --table --base "$BASE_REF" | sed -n 's/^FILES=//p' | tr ' ' '\n' | sed '/^$/d' | sort -u > "$TMPD/catch.list"
    bash "$SCANNER" --state-table --base "$BASE_REF" | sed -n 's/^PRE_STATE_FILES_LIST=//p' | tr ' ' '\n' | sed '/^$/d' | sort -u > "$TMPD/state.list"
    cat "$TMPD/catch.list" "$TMPD/state.list" | sort -u > "$TMPD/union.list"
    UNION_FILES="$(wc -l < "$TMPD/union.list" | tr -d ' ')"
    GIT_DIFF_FILES="$(wc -l < "$TMPD/diff.list" | tr -d ' ')"
    FILES_MATCH=0
    [ -z "$(diff "$TMPD/diff.list" "$TMPD/union.list")" ] && FILES_MATCH=1
    { printf '%s\n%s\n%s\n' "$PROV" "$TREE_LINE" "$PRE_LINE"
      echo "GATE_MODE=directed (catch residual + state family + batch counts + union diff)"
      bash "$SCANNER" --table --base "$BASE_REF" 2>&1 | grep -E '^(PRE_|TIER_|UNCLASSIFIED_|FALLBACK_|NO_FALLBACK_)'
      bash "$SCANNER" 2>&1
      bash "$SCANNER" --state-table --base "$BASE_REF" 2>&1 | grep -E '^PRE_STATE_'
      bash "$SCANNER" --state-table 2>&1 | grep -E '^(STATE_SITES|STATE_RAW|STATE_GUARDED|STATE_FALLBACK_|RESIDUAL_STATE_MSG)='
      echo "B1_SITES=$(count_sites "$B1_FILES" "$BASE_REF")"
      echo "B2_SITES=$(count_sites "$B2_FILES" "$BASE_REF")"
      echo "B3_SITES=$(count_sites "$B3_FILES" "$BASE_REF")"
      echo "B4_SITES=$(count_sites "$B4_FILES" "$BASE_REF")"
      echo "UNION_FILES=$UNION_FILES"
      echo "GIT_DIFF_FILES=$GIT_DIFF_FILES"
      echo "FILES_MATCH_TABLE=$FILES_MATCH"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PRE_SITES=117' 'PRE_FILES=37' 'UNCLASSIFIED_ROWS=0' \
      'FALLBACK_ASCII_LEAK=0' 'NO_FALLBACK_ROWS=0' 'CATCH_RAW=0' \
      'CATCH_NETWORK_FALLBACK=1' 'B1_SITES=14' 'B2_SITES=38' 'B3_SITES=24' 'B4_SITES=41' \
      'PRE_STATE_SITES=7' 'RESIDUAL_STATE_MSG=0' 'STATE_GUARDED=7' \
      'UNION_FILES=39' 'GIT_DIFF_FILES=39' 'FILES_MATCH_TABLE=1' || RC=1
    ;;
esac

if [ -n "$NAME" ]; then
  ART="$OUT_DIR/$NAME"
fi

if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >> "$LOG"
else
  echo "RESULT: PASS ($MODE)" >> "$LOG"
fi
if [ -n "$ART" ]; then
  cp "$LOG" "$ART"
  echo "ARTIFACT=$ART" >&2
fi
tail -1 "$LOG" >&2
if [ "$RC" != "0" ]; then
  exit 1
fi
exit 0
