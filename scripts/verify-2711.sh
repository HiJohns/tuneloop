#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2711.sh — 证据生成器（#2711 批量设价补「差额押金」）
#
# 行定义（Accepted Plan #2711 Rev.2 / Decision Lock D1–D12）：
#   r1  后端写入语义 + 请求级/逐项校验 + no_fields 守卫 + B3 → docs/evidence/2711/R1-backend.txt
#   r2  前端依赖态/缩进/提交体（纯函数运行时 + 三份 test 一次跑） → docs/evidence/2711/R2-frontend-logic.txt
#   r3  两页共用同一渲染 owner + PC 构建/静态门            → docs/evidence/2711/R3-wiring-build.txt
#   r4  契约文档同步（api/ui，含历史句追加）                 → docs/evidence/2711/R4-docs.txt
#   r5  他单证据脚本（verify-2519 r10）语义已翻转且冻结产物未改 → docs/evidence/2711/R5-legacy-harness.txt
#
# 用法：bash scripts/verify-2711.sh <r1..r5>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a8d68cfdfc099e9c67c6a15aa9fe59a6a46463a8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *) echo "usage: $0 <r1..r5>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2711
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/go/bin:/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2711}"
# 构建缓存放在 HOME（仓内 tmp/ 可能落在 tmpfs 上，链接期会触发配额）。
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-2711}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/gobuild-2711}"
export GOCACHE="${GOCACHE:-$HOME/.cache/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

WORK="$(mktemp -d "$HOME/.cache/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# ensure_frontend_deps：干净 worktree 里没有 node_modules（被 gitignore）。
# 优先复用主工作树（git-common-dir 的父目录）已安装的依赖（避免在 tmpfs 上再复制
# 一份 ~336MB），否则退回 npm ci。pre-ready 的干净 worktree 同样适用。
ensure_frontend_deps() {
  [ -d "$REPO/frontend-pc/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-pc" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

NAME=""; RC=0
LOG="$WORK/$MODE.log"; : > "$LOG"
ART="$OUT_DIR"

finish() {
  local name=$1
  local art="$ART/$name"
  { printf '%s\n%s\n' "$PROV" "# generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ) HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then echo "RESULT: FAIL ($MODE)" >&2; exit 1; fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

require_tokens_artifact() { # artifact tokens... (后端 token 行位于 artifact 内，直接读)
  require_tokens "$@"
}

# ---------------------------------------------------------------- r1 后端
BACKEND_TOKENS=(
  'REDUCED_COL=100000'
  'FULL_COL=200000'
  'ZERO_COL=0'
  'ABSENT_UNCHANGED=30000'
  'DISABLED_UNCHANGED=30000'
  'EXCEED_STATUS=400'
  'EXCEED_CODE=40002'
  'EXCEED_MSG_PREFIX=1'
  'EXCEED_MSG_FIELD=1'
  'EXCEED_DB_UNCHANGED=1'
  'NEGATIVE_STATUS=400'
  'NEGATIVE_MSG_PREFIX=1'
  'TRUE_WITHOUT_VALUE_STATUS=400'
  'TRUE_WITHOUT_VALUE_MSG_PREFIX=1'
  'PER_ITEM_EXCEED_REASON=invalid_deposit_reduced'
  'PER_ITEM_EXCEED_DB_UNCHANGED=1'
  'PER_ITEM_OTHER_UPDATED=1'
  'DEPOSIT_NOT_CONFIGURED_REASON=deposit_not_configured'
  'REDUCED_ONLY_UPDATED=1'
  'GO_TEST_EXIT=0'
)

# node_probe_r2() → 纯函数运行时探针（依赖态/缩进/提交体），逐行打印 token。
node_probe_r2() {
  ( cd "$REPO/frontend-pc" && node --input-type=module -e '
import {
  BATCH_PRICE_FIELDS,
  buildBatchPricingPayload,
  dependentFieldKeys,
  emptyBatchPricingValues,
  isBatchPricingFieldEditable,
} from "./src/utils/batchPricing.js";

const reduced = BATCH_PRICE_FIELDS.find((f) => f.key === "deposit_reduced");
const deposit = BATCH_PRICE_FIELDS.find((f) => f.key === "deposit");

const off = emptyBatchPricingValues();
const editableWhenParentOff = isBatchPricingFieldEditable(off, reduced);
off.deposit = { enabled: true, value: 2000 };
const editableWhenParentOn = isBatchPricingFieldEditable(off, reduced);

const indentOk = !!(reduced && reduced.dependsOn === "deposit" && reduced.indent === 24);
const resetOk = dependentFieldKeys("deposit").includes("deposit_reduced");

const exceed = buildBatchPricingPayload(["x"], { deposit: { enabled: true, value: 1000 }, deposit_reduced: { enabled: true, value: 2000 } }).error || "";
const negative = buildBatchPricingPayload(["x"], { deposit: { enabled: true, value: 1000 }, deposit_reduced: { enabled: true, value: -1 } }).error || "";
const orphan = buildBatchPricingPayload(["x"], { deposit_reduced: { enabled: true, value: 100 } }).error || "";
const emptyAmount = buildBatchPricingPayload(["x"], { deposit: { enabled: true, value: 1000 }, deposit_reduced: { enabled: true, value: undefined } }).error || "";

const absent = buildBatchPricingPayload(["x"], { deposit: { enabled: true, value: 2000 } });
const absentItem = absent.payload ? absent.payload.items[0] : {};
const absentOk = !("deposit_reduced" in absentItem) && !("deposit_reduced_enabled" in absentItem);

const zero = buildBatchPricingPayload(["x"], { deposit: { enabled: true, value: 0 }, deposit_reduced: { enabled: true, value: 0 } });
const zeroItem = zero.payload ? zero.payload.items[0] : {};
const zeroOk = zeroItem.deposit_reduced === 0 && zeroItem.deposit_reduced_enabled === true;

// 朴素实现（修复前：无依赖态、无上界校验）——用于证明 fixture 能区分缺陷实现。
const naive = (ids, values) => {
  const fields = {};
  for (const f of BATCH_PRICE_FIELDS) {
    const entry = values ? values[f.key] : null;
    if (!entry || !entry.enabled) continue;
    fields[f.key] = Number(entry.value);
  }
  return { items: ids.map((id) => ({ id, ...fields })) };
};
const naiveOrphanAllowed = naive(["x"], { deposit_reduced: { enabled: true, value: 100 } }).items[0].deposit_reduced === 100;
const naiveExceedAllowed = naive(["x"], { deposit: { enabled: true, value: 1000 }, deposit_reduced: { enabled: true, value: 5000 } }).items[0].deposit_reduced === 5000;
const naiveLeak = naiveOrphanAllowed && naiveExceedAllowed && !!orphan && !!exceed;

const flag = (c) => (c ? 1 : 0);
console.log("OK_DEP_STATE=" + flag(editableWhenParentOff === false));
console.log("OK_DEP_ON_EDITABLE=" + flag(editableWhenParentOn === true));
console.log("OK_INDENT=" + flag(indentOk));
console.log("OK_DEP_OFF_RESET=" + flag(resetOk));
console.log("OK_EXCEED=" + flag(exceed === "差额押金不能大于全额押金"));
console.log("OK_NEGATIVE=" + flag(negative === "差额押金不能为负数"));
console.log("OK_REQUIRES_DEPOSIT=" + flag(orphan === "差额押金需先开启押金（全额）"));
console.log("OK_ABSENT=" + flag(absentOk));
console.log("OK_ZERO=" + flag(zeroOk));
console.log("OK_FIELD_LIST=" + BATCH_PRICE_FIELDS.length);
console.log("OK_DEPOSIT_LABEL=" + flag(deposit && deposit.label === "押金（全额）"));
console.log("MSG_REQUIRES=" + emptyAmount);
console.log("MSG_NEGATIVE=" + negative);
console.log("MSG_EXCEED=" + exceed);
console.log("NAIVE_LEAK=" + flag(naiveLeak));
' 2>&1 )
}

case "$MODE" in
r1)
  NAME="R1-backend.txt"
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestBatchPricingReduced2711' -count=1 -v -timeout 15m ) > "$WORK/go.log" 2>&1
  T=$?
  grep -E '^R1 ' "$WORK/go.log" | sed 's/^/R1_RAW /' >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  # token 行同时写入 artifact 本体（合同断言按 artifact 复核）。
  grep -E '^R1 ' "$WORK/go.log" >> "$LOG"
  require_tokens "$LOG" "${BACKEND_TOKENS[@]}"
  ;;

r2)
  NAME="R2-frontend-logic.txt"
  ( cd "$REPO/frontend-pc" && node --test --test-reporter=tap \
      tests/batchPricingFields.test.mjs tests/batchPricingToggles.test.mjs tests/batchPricing.test.mjs ) > "$WORK/node.log" 2>&1
  T=$?
  PASS_N="$(sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' "$WORK/node.log" | tail -1)"
  FAIL_N="$(sed -n 's/^# fail \([0-9][0-9]*\)$/\1/p' "$WORK/node.log" | tail -1)"
  echo "NODE_TEST_EXIT=$T" >> "$LOG"
  echo "TESTS_PASS=${PASS_N:-0}" >> "$LOG"
  echo "TESTS_FAIL=${FAIL_N:-missing}" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "${FAIL_N:-1}" = "0" ] || RC=1
  [ "${PASS_N:-0}" -ge 20 ] && echo "TESTS_PASS_MIN=20" >> "$LOG" || { echo "TESTS_PASS_MIN=0" >> "$LOG"; RC=1; }

  PROBE="$(node_probe_r2)"
  printf '%s\n' "$PROBE" | grep -E '^[A-Z_]+=' >> "$LOG"
  printf '%s\n' "$PROBE" | grep -q '^OK_DEP_STATE=1$' || RC=1

  # 文案对齐：前端实际产出的三条提示必须逐字出现在后端 handler 中（前缀一致，D5）。
  MSG_ALIGNED=0
  get_msg() { printf '%s\n' "$PROBE" | sed -n "s/^$1=//p" | tail -1; }
  for pair in 'MSG_REQUIRES:差额押金必须填写金额' 'MSG_NEGATIVE:差额押金不能为负数' 'MSG_EXCEED:差额押金不能大于全额押金'; do
    key="${pair%%:*}"; expect="${pair#*:}"
    actual="$(get_msg "$key")"
    if [ "$actual" = "$expect" ] && grep -Fq -- "$expect" "$REPO/backend/handlers/pricing.go"; then
      MSG_ALIGNED=$((MSG_ALIGNED + 1))
    fi
  done
  echo "MSG_ALIGNED=$MSG_ALIGNED" >> "$LOG"
  [ "$MSG_ALIGNED" = "3" ] || RC=1

  require_tokens "$LOG" \
    'NODE_TEST_EXIT=0' 'TESTS_PASS_MIN=20' 'OK_DEP_STATE=1' 'OK_DEP_ON_EDITABLE=1' 'OK_INDENT=1' \
    'OK_DEP_OFF_RESET=1' 'OK_EXCEED=1' 'OK_NEGATIVE=1' 'OK_REQUIRES_DEPOSIT=1' 'OK_ABSENT=1' \
    'OK_ZERO=1' 'OK_FIELD_LIST=4' 'OK_DEPOSIT_LABEL=1' 'MSG_ALIGNED=3' 'NAIVE_LEAK=1'
  ;;

r3)
  NAME="R3-wiring-build.txt"
  ensure_frontend_deps || echo "WARN:frontend-deps-missing" >> "$LOG"
  STOCK="$REPO/frontend-pc/src/pages/InstrumentStock.jsx"
  LIST="$REPO/frontend-pc/src/pages/admin/instrument/List.jsx"
  COMPONENT="$REPO/frontend-pc/src/components/BatchPricingFields.jsx"
  UTIL="$REPO/frontend-pc/src/utils/batchPricing.js"

  STOCK_USES="$(grep -c '<BatchPricingFields' "$STOCK" || true)"
  LIST_USES="$(grep -c '<BatchPricingFields' "$LIST" || true)"
  COMPONENT_IMPORTS=$( { grep -c "import BatchPricingFields" "$STOCK" || true; grep -c "import BatchPricingFields" "$LIST" || true; } | paste -sd+ - | bc)
  DUPLICATE_FIELD_LOOP=$( { grep -c 'BATCH_PRICE_FIELDS.map' "$STOCK" || true; grep -c 'BATCH_PRICE_FIELDS.map' "$LIST" || true; } | paste -sd+ - | bc)
  DUPLICATE_INFO_ALERT=$( { grep -c 'type="info"' "$STOCK" || true; grep -c 'type="info"' "$LIST" || true; } | paste -sd+ - | bc)
  FIELD_SPEC_DEPENDS_ON=0; grep -q "dependsOn: 'deposit'" "$UTIL" && FIELD_SPEC_DEPENDS_ON=1
  FIELD_SPEC_INDENT=0; grep -q 'indent: 24' "$UTIL" && FIELD_SPEC_INDENT=1
  COMPONENT_EXISTS=0; [ -f "$COMPONENT" ] && COMPONENT_EXISTS=1
  COMPONENT_INDENT_CONSUMED=0; grep -q 'field.indent' "$COMPONENT" && COMPONENT_INDENT_CONSUMED=1
  COMPONENT_DEP_CONSUMED=0; grep -q 'isBatchPricingFieldEditable' "$COMPONENT" && COMPONENT_DEP_CONSUMED=1

  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/build.log" 2>&1; PC_BUILD_EXIT=$?
  ( cd "$REPO/frontend-pc" && heavy npx eslint \
      src/utils/batchPricing.js \
      src/components/BatchPricingFields.jsx \
      src/pages/InstrumentStock.jsx \
      src/pages/admin/instrument/List.jsx \
      tests/batchPricingFields.test.mjs \
      tests/batchPricingToggles.test.mjs \
      tests/batchPricing.test.mjs ) > "$WORK/eslint.log" 2>&1; LINT_EXIT=$?
  LINT_NO_UNDEF="$(grep -c 'no-undef' "$WORK/eslint.log" || true)"

  {
    echo "STOCK_USES_COMPONENT=$STOCK_USES"
    echo "LIST_USES_COMPONENT=$LIST_USES"
    echo "COMPONENT_IMPORTS=$COMPONENT_IMPORTS"
    echo "COMPONENT_EXISTS=$COMPONENT_EXISTS"
    echo "COMPONENT_INDENT_CONSUMED=$COMPONENT_INDENT_CONSUMED"
    echo "COMPONENT_DEP_CONSUMED=$COMPONENT_DEP_CONSUMED"
    echo "DUPLICATE_FIELD_LOOP=$DUPLICATE_FIELD_LOOP"
    echo "DUPLICATE_INFO_ALERT=$DUPLICATE_INFO_ALERT"
    echo "FIELD_SPEC_DEPENDS_ON=$FIELD_SPEC_DEPENDS_ON"
    echo "FIELD_SPEC_INDENT=$FIELD_SPEC_INDENT"
    echo "PC_BUILD_EXIT=$PC_BUILD_EXIT"
    echo "LINT_EXIT=$LINT_EXIT"
    echo "LINT_NO_UNDEF=$LINT_NO_UNDEF"
    tail -5 "$WORK/build.log"
    tail -10 "$WORK/eslint.log"
  } >> "$LOG"

  [ "$STOCK_USES" = "1" ] || RC=1
  [ "$LIST_USES" = "1" ] || RC=1
  [ "$COMPONENT_IMPORTS" = "2" ] || RC=1
  [ "$COMPONENT_EXISTS" = "1" ] || RC=1
  [ "$COMPONENT_INDENT_CONSUMED" = "1" ] || RC=1
  [ "$COMPONENT_DEP_CONSUMED" = "1" ] || RC=1
  [ "$DUPLICATE_FIELD_LOOP" = "0" ] || RC=1
  [ "$DUPLICATE_INFO_ALERT" = "0" ] || RC=1
  [ "$FIELD_SPEC_DEPENDS_ON" = "1" ] || RC=1
  [ "$FIELD_SPEC_INDENT" = "1" ] || RC=1
  [ "$PC_BUILD_EXIT" = "0" ] || RC=1
  [ "$LINT_EXIT" = "0" ] || RC=1
  [ "$LINT_NO_UNDEF" = "0" ] || RC=1

  require_tokens "$LOG" \
    'STOCK_USES_COMPONENT=1' 'LIST_USES_COMPONENT=1' 'COMPONENT_IMPORTS=2' \
    'DUPLICATE_FIELD_LOOP=0' 'DUPLICATE_INFO_ALERT=0' 'FIELD_SPEC_DEPENDS_ON=1' \
    'FIELD_SPEC_INDENT=1' 'PC_BUILD_EXIT=0' 'LINT_EXIT=0' 'LINT_NO_UNDEF=0'
  ;;

r4)
  NAME="R4-docs.txt"
  API_DOC="$REPO/docs/spec/api/api.md"
  UI_DOC="$REPO/docs/spec/ui/ui.md"

  API_HAS_REDUCED_FIELDS=0
  grep -q 'deposit_reduced_enabled' "$API_DOC" && grep -q 'deposit_reduced`（差额押金' "$API_DOC" && API_HAS_REDUCED_FIELDS=1
  API_HAS_REDUCED_NOOP=0
  grep -q '不改' "$API_DOC" && grep -q '刻意不同' "$API_DOC" && API_HAS_REDUCED_NOOP=1
  API_HAS_REDUCED_BOUNDS=0
  grep -q '上界比较基准解析顺序' "$API_DOC" && grep -q 'deposit_not_configured' "$API_DOC" && API_HAS_REDUCED_BOUNDS=1
  API_HAS_PER_ITEM_REASONS=0
  grep -q 'invalid_deposit_reduced' "$API_DOC" && grep -q '请求级' "$API_DOC" && API_HAS_PER_ITEM_REASONS=1
  API_HAS_2711_HISTORY=0
  grep -q '#2711 起为四项' "$API_DOC" && API_HAS_2711_HISTORY=1
  UI_HAS_DEPENDENCY=0
  grep -q '前置依赖' "$UI_DOC" && grep -q 'disabled' "$UI_DOC" && UI_HAS_DEPENDENCY=1
  UI_HAS_INDENT=0
  grep -q 'paddingLeft: 24px' "$UI_DOC" && UI_HAS_INDENT=1
  STALE_THREE_FIELDS="$(grep -c '三个显式字段' "$API_DOC" || true)"

  {
    echo "API_HAS_REDUCED_FIELDS=$API_HAS_REDUCED_FIELDS"
    echo "API_HAS_REDUCED_NOOP=$API_HAS_REDUCED_NOOP"
    echo "API_HAS_REDUCED_BOUNDS=$API_HAS_REDUCED_BOUNDS"
    echo "API_HAS_PER_ITEM_REASONS=$API_HAS_PER_ITEM_REASONS"
    echo "API_HAS_2711_HISTORY=$API_HAS_2711_HISTORY"
    echo "UI_HAS_DEPENDENCY=$UI_HAS_DEPENDENCY"
    echo "UI_HAS_INDENT=$UI_HAS_INDENT"
    echo "STALE_THREE_FIELDS=$STALE_THREE_FIELDS"
  } >> "$LOG"

  [ "$API_HAS_REDUCED_FIELDS" = "1" ] || RC=1
  [ "$API_HAS_REDUCED_NOOP" = "1" ] || RC=1
  [ "$API_HAS_REDUCED_BOUNDS" = "1" ] || RC=1
  [ "$API_HAS_PER_ITEM_REASONS" = "1" ] || RC=1
  [ "$API_HAS_2711_HISTORY" = "1" ] || RC=1
  [ "$UI_HAS_DEPENDENCY" = "1" ] || RC=1
  [ "$UI_HAS_INDENT" = "1" ] || RC=1
  [ "$STALE_THREE_FIELDS" = "0" ] || RC=1

  require_tokens "$LOG" \
    'API_HAS_REDUCED_FIELDS=1' 'API_HAS_REDUCED_NOOP=1' 'API_HAS_REDUCED_BOUNDS=1' \
    'API_HAS_PER_ITEM_REASONS=1' 'API_HAS_2711_HISTORY=1' 'UI_HAS_DEPENDENCY=1' \
    'UI_HAS_INDENT=1' 'STALE_THREE_FIELDS=0'
  ;;

r5)
  NAME="R5-legacy-harness.txt"
  HARNESS_OUT="$REPO/tmp/harness-2519"
  rm -rf "$HARNESS_OUT"
  # 只借道 #2519 的脚本校验 r10 断言已翻转，产物写 tmp/（禁止重写 #2519 冻结证据）。
  ( cd "$REPO" && OUT_DIR="$HARNESS_OUT" bash scripts/verify-2519.sh r10 ) > "$WORK/harness.log" 2>&1
  HARNESS_RC=$?
  HARNESS_ART="$(find "$HARNESS_OUT" -name 'R10-frontend-wiring.txt' 2>/dev/null | head -1)"
  LEGACY_SELECTORS="$(sed -n 's/^LEGACY_SELECTORS=//p' "$HARNESS_ART" 2>/dev/null | tail -1)"
  LEGACY_FIELDS="$(sed -n 's/^LEGACY_FIELDS_PRESENT=//p' "$HARNESS_ART" 2>/dev/null | tail -1)"
  FIELDS_CONST="$(sed -n 's/^FIELDS_CONST=//p' "$HARNESS_ART" 2>/dev/null | tail -1)"
  UNTOUCHED=0
  [ -z "$(git status --porcelain -- docs/evidence/2519/)" ] && UNTOUCHED=1

  {
    echo "HARNESS_R10_EXIT=$HARNESS_RC"
    echo "HARNESS_R10_LEGACY_SELECTORS=${LEGACY_SELECTORS:-missing}"
    echo "HARNESS_R10_LEGACY_FIELDS=${LEGACY_FIELDS:-missing}"
    echo "HARNESS_R10_FIELDS_CONST=${FIELDS_CONST:-missing}"
    echo "HARNESS_2519_ARTIFACT_UNTOUCHED=$UNTOUCHED"
    tail -5 "$WORK/harness.log"
  } >> "$LOG"

  [ "$HARNESS_RC" = "0" ] || RC=1
  [ "${LEGACY_SELECTORS:-x}" = "0" ] || RC=1
  [ "${LEGACY_FIELDS:-x}" = "3" ] || RC=1
  [ "$UNTOUCHED" = "1" ] || RC=1

  require_tokens "$LOG" \
    'HARNESS_R10_EXIT=0' 'HARNESS_R10_LEGACY_SELECTORS=0' 'HARNESS_R10_LEGACY_FIELDS=3' \
    'HARNESS_2519_ARTIFACT_UNTOUCHED=1'
  ;;
esac

finish "$NAME"
