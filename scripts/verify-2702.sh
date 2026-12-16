#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2702.sh — 证据生成器（#2702 导出/导入模板只含一个工作表）
#
# 缺陷形态（旧写法）：`excelize.NewFile()` 自带默认工作表，代码又 `NewSheet(目标名)`
#   → 工作簿有 2 张表（空默认表 + 数据表），用户打开落在空表上。
# 修复：改名复用默认表（`GetSheetList()[0]` → `SetSheetName`）。
#
# 用法：bash scripts/verify-2702.sh <r1..r4>
#   r1 docs/evidence/2702/R1-red.txt             修前红样（BASE_REF 静态计数）+ 旧写法运行期探针
#   r2 docs/evidence/2702/R2-export-sheets.txt   生产导出入口单表 + 表头/数据行
#   r3 docs/evidence/2702/R3-template-sheets.txt 导入模板单表 + 表名/首格
#   r4 docs/evidence/2702/R4-build.txt           build / vet / 编译冒烟 / 既有导出与导入回归
#
# 产物首行 provenance：`# build=1.0.<短码> # commit=<sha> # dirty=<bool>`；末行 `# RESULT=PASS|FAIL`。
# 重命令一律经 heavy-run.sh 取锁（AGENTS #2651）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="19f95a7723736f734313981e6fd9608d50765907"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="19f95a7723736f734313981e6fd9608d50765907"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "usage: $0 <r1..r4>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2702
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
SVC="backend/service/instrument.go"
IMPORT="backend/handlers/instrument_import.go"
NEW_TEST="backend/handlers/instrument_sheets_2702_test.go"

# 测试库：一次性 PostgreSQL（#2341 口径，不使用 jobmaster-postgres）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # log tokens...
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

# count_sites <base-ref> <marker> → 含该标记的文件数（仅本单两处生产建表文件）
count_sites() {
  local ref=$1 marker=$2 n=0 f
  for f in "$SVC" "$IMPORT"; do
    if git show "$ref:$f" 2>/dev/null | grep -Fq -- "$marker"; then
      n=$((n + 1))
    fi
  done
  printf '%s' "$n"
}

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-red.txt"
    # 红样基线：本单第一个 fix 提交的父提交（只读 `git show`，不动工作树）。
    if [ -z "${BASE_REF:-}" ]; then
      BASE_REF="$(git rev-parse "$(git rev-parse "${FIX_SHA}")^" 2>/dev/null || true)"
    fi
    [ -n "${BASE_REF:-}" ] || { echo "FATAL: cannot resolve BASE_REF" >&2; exit 3; }
    RED_NEWFILE="$(count_sites "$BASE_REF" 'excelize.NewFile()')"
    RED_NEWSHEET="$(count_sites "$BASE_REF" 'NewSheet(')"
    RED_RENAME="$(count_sites "$BASE_REF" 'SetSheetName(')"
    # 旧写法运行期探针：证明「表数 = 1」断言能捕获本缺陷（断言器不盲）。
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestOldPatternDoubleSheet2702' -count=1 -v -timeout 5m ) \
      > "$WORK/r1.neg.log" 2>&1
    NEG_RC=$?
    NEG_SHEETS="$(sed -n 's/^ *\([a-z_]*\)\.go:[0-9]*: NEG_OLD_PATTERN_SHEETS=\([0-9]*\)$/\2/p' "$WORK/r1.neg.log" | head -1)"
    [ -n "$NEG_SHEETS" ] || NEG_SHEETS="$(sed -n 's/.*NEG_OLD_PATTERN_SHEETS=\([0-9]*\).*/\1/p' "$WORK/r1.neg.log" | head -1)"
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'BASE_REF=%s\n' "$BASE_REF"
      echo "# 修前红样：$BASE_REF 下两处生产 Excel 建表文件仍为 NewFile()+NewSheet() 旧写法"
      printf 'RED_NEWFILE_SITES=%s\n' "$RED_NEWFILE"
      printf 'RED_NEWSHEET_SITES=%s\n' "$RED_NEWSHEET"
      printf 'RED_NEWFILE_NEWSHEET_SITES=%s\n' "$RED_NEWFILE"
      printf 'RED_SET_SHEETNAME_SITES=%s\n' "$RED_RENAME"
      echo "# 旧写法运行期探针（断言器不盲）：NewFile()+NewSheet(\"Instruments\") 必得 2 张表"
      printf 'NEG_GO_TEST_EXIT=%s\n' "$NEG_RC"
      grep -E 'NEG_OLD_PATTERN_(SHEETS|SHEET_NAMES)=' "$WORK/r1.neg.log" | sed 's/^ *//'
      printf 'NEG_OLD_PATTERN_SHEETS=%s\n' "${NEG_SHEETS:-0}"
      if [ "$RED_NEWFILE" = "2" ] && [ "$RED_RENAME" = "0" ] && [ "$NEG_RC" = "0" ] && \
         [ "${NEG_SHEETS:-0}" = "2" ]; then
        echo "R1_OK"
      else
        echo "R1_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'RED_NEWFILE_NEWSHEET_SITES=2' 'RED_SET_SHEETNAME_SITES=0' \
      'NEG_OLD_PATTERN_SHEETS=2' 'NEG_GO_TEST_EXIT=0' || RC=1
    ;;
  r2)
    NAME="R2-export-sheets.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestExportSingleSheet2702' -count=1 -v -timeout 10m ) \
      > "$WORK/r2.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# GET /api/instruments/export?fields=sn,category_name,status（site_admin, fixture siteA A+B）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E 'EXPORT_(HTTP|SHEET_COUNT|SHEET_NAME|ACTIVE_SHEET_INDEX|HEADER|DATA_ROWS|SNS)=' "$WORK/r2.test.log" | sed 's/^ *//'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r2.test.log" | sed 's/^ *//'
      if [ "$TEST_RC" = "0" ]; then echo "R2_OK"; else echo "R2_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'EXPORT_HTTP=200' 'EXPORT_SHEET_COUNT=1' \
      'EXPORT_SHEET_NAME=Instruments' 'EXPORT_ACTIVE_SHEET_INDEX=0' \
      'EXPORT_HEADER=识别码,分类名称,状态' 'EXPORT_DATA_ROWS=2' 'EXPORT_SNS=CVZ-104,CVZ-105' || RC=1
    ;;
  r3)
    NAME="R3-template-sheets.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestImportTemplateSingleSheet2702' -count=1 -v -timeout 5m ) \
      > "$WORK/r3.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# handlers.DownloadImportTemplate（当前未挂路由，按函数入口验证）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E 'TEMPLATE_(HTTP|SHEET_COUNT|SHEET_NAME|HEADER_FIRST|CONTENT_TYPE)=' "$WORK/r3.test.log" | sed 's/^ *//'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r3.test.log" | sed 's/^ *//'
      if [ "$TEST_RC" = "0" ]; then echo "R3_OK"; else echo "R3_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'TEMPLATE_HTTP=200' 'TEMPLATE_SHEET_COUNT=1' \
      'TEMPLATE_SHEET_NAME=Template' 'TEMPLATE_HEADER_FIRST=乐器名称' \
      'TEMPLATE_CONTENT_TYPE=application/octet-stream' || RC=1
    ;;
  r4)
    NAME="R4-build.txt"
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "BUILD_CMD=cd backend && go build ./..."
      ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/gobuild.out" 2>&1
      BUILD=$?
      tail -3 "$WORK/gobuild.out"
      printf 'BUILD_EXIT=%s\n' "$BUILD"
      echo "VET_CMD=cd backend && go vet ./service ./handlers"
      ( cd "$REPO/backend" && heavy go vet ./service ./handlers ) > "$WORK/govet.out" 2>&1
      VET=$?
      tail -3 "$WORK/govet.out"
      printf 'VET_EXIT=%s\n' "$VET"
      echo "COMPILE_SMOKE_CMD=cd backend && go test ./... -run '^\$' -count=1"
      ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$WORK/gosmoke.out" 2>&1
      SMOKE=$?
      tail -5 "$WORK/gosmoke.out"
      printf 'COMPILE_SMOKE_EXIT=%s\n' "$SMOKE"
      echo "EXPORT_2578_CMD=cd backend && go test ./handlers -run 'TestExportScope2578|TestExportInstruments' -count=1"
      ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestExportScope2578|TestExportInstruments' \
          -count=1 -timeout 10m ) > "$WORK/exp.out" 2>&1
      EXPORT_RC=$?
      tail -3 "$WORK/exp.out"
      printf 'EXPORT_2578_EXIT=%s\n' "$EXPORT_RC"
      echo "IMPORT_CMD=cd backend && go test ./handlers -run 'TestImportInstruments|TestDownloadImportTemplate|TestImportInstrumentsWithoutDBInjection2680' -count=1"
      ( cd "$REPO/backend" && heavy go test ./handlers \
          -run 'TestImportInstruments|TestDownloadImportTemplate|TestImportInstrumentsWithoutDBInjection2680' \
          -count=1 -timeout 10m ) > "$WORK/imp.out" 2>&1
      IMPORT_RC=$?
      tail -3 "$WORK/imp.out"
      printf 'IMPORT_EXIT=%s\n' "$IMPORT_RC"
      if [ "$BUILD" = "0" ] && [ "$VET" = "0" ] && [ "$SMOKE" = "0" ] && \
         [ "$EXPORT_RC" = "0" ] && [ "$IMPORT_RC" = "0" ]; then
        echo "R4_OK"
      else
        echo "R4_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'BUILD_EXIT=0' 'VET_EXIT=0' 'COMPILE_SMOKE_EXIT=0' \
      'EXPORT_2578_EXIT=0' 'IMPORT_EXIT=0' || RC=1
    ;;
esac

if [ "$RC" = "0" ]; then
  echo "# RESULT=PASS" >> "$LOG"
else
  echo "# RESULT=FAIL" >> "$LOG"
fi

ART="$OUT_DIR/$NAME"
cp "$LOG" "$ART"
echo "ARTIFACT=$ART"
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)"
