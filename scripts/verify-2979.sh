#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2979.sh — 证据生成器（#2979 重复地址：专属结构 + 自动选中 + await）
#
# 行定义（Accepted Plan #2979 Rev 1 / Decision Lock D1–D8）：
#   r1  后端重复地址契约：409 + data.address_id + 中文文案 + 不新增行；detail 不同正常新增
#                                       → docs/evidence/2979/R1-duplicate-contract.txt
#   r2  共享分流真值表（node --test）     → docs/evidence/2979/R2-address-flow.txt
#   r3  H5 结算页渲染（409 不建单 + 自动选中 + 弹窗 await）→ docs/evidence/2979/R3-h5-checkout.txt
#   r4  weapp 副本渲染（同口径）          → docs/evidence/2979/R4-weapp-checkout.txt
#   r5  构建与静态门禁                    → docs/evidence/2979/R5-build.txt
#   r6  文档口径（api.md §8.10.2 / ui.md #2774 段）→ docs/evidence/2979/R6-docs.txt
#
# 用法：bash scripts/verify-2979.sh r1|r2|r3|r4|r5|r6
# 产物首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       次行 `GENERATED_AT_HEAD=<sha>`；末行 `# RESULT=PASS|FAIL`
# 只输出 TOKEN=VALUE 与 --- PASS/FAIL，不回显裸 go test 命令行（P20）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="913ab93e1c56aff7212411728401a0707d704d27"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2979
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/.nvm/versions/node/v22.23.5/bin:/usr/local/go/bin:$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

# ---- 固定测试环境（与 #2971/#2963 同口径的一次性 PG） ----
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2979}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2979}"
# 本机 /tmp 是 tmpfs（配额紧张）：构建缓存与临时目录必须落在大盘上。
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tmp}"
mkdir -p "$GOCACHE" "$TMPDIR" 2>/dev/null || true

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

API_DOC="docs/spec/api/api.md"
UI_DOC="docs/spec/ui/ui.md"
FE_DIR="frontend-mobile"
EP_FILE="tmp/ep-2979b.txt"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$TMPDIR/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$TMPDIR/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG" "$RAW"' EXIT
: > "$LOG"

finish() {
  local art="$OUT_DIR/$1"
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n%s\n' "$PROV" "GENERATED_AT_HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

extract_tokens() { # raw-log
  # go test -v 的 t.Logf 带 `    file_test.go:NN: ` 前缀，vitest/node 则是裸行；
  # 统一用 -o 提取 TOKEN=VALUE 再排序去重。
  grep -oE '(CASE|SAVE|VALID|H5|WEAPP)_[A-Z0-9_]+=[A-Za-z0-9_]+' "$1" | sort -u || true
}

run_go_test() { # -run pattern raw-log
  local pattern=$1 out=$2
  ( cd backend && heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$out" 2>&1
  echo $?
}

case "$MODE" in
r1)
  rc="$(run_go_test '^TestUserAddressDuplicate2979$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestUserAddressDuplicate2979' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  # 注：计划矩阵写作 CASE_DIFF_HTTP=200，实际 CreateAddress 以 201 Created + code 20000
  # 返回成功（api.md §8.10.2 只登记业务码）。产物记录真实状态码并另给成功语义 token。
  require_tokens "$LOG" "GREEN_TEST_EXIT=0" \
    "CASE_DUP_HTTP=409" "CASE_DUP_CODE=40900" "CASE_DUP_ADDRESS_ID_MATCH=1" \
    "CASE_DUP_ROWS=1" "CASE_DUP_MSG_CJK=1" "CASE_DUP_MSG_NO_CONFLICT=1" "CASE_DUP_IS_DEFAULT=0" \
    "CASE_DIFF_SUCCESS=1" "CASE_DIFF_ROWS=2"
  if [ "$RC" = "0" ]; then echo "R1_OK=1" >> "$LOG"; else echo "R1_OK=0" >> "$LOG"; fi
  finish "R1-duplicate-contract.txt"
  ;;
r2)
  ( cd "$FE_DIR" && node src/utils/addressFlow.test.mjs ) > "$RAW" 2>&1
  rc=$?
  echo "NODE_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^# (tests|pass|fail) ' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "NODE_TEST_EXIT=0" \
    "SAVE_409_SELECT=1" "SAVE_409_NO_ORDER=1" "SAVE_409_NOID_BLOCK=1" \
    "SAVE_40002_BLOCK=1" "SAVE_NETWORK_CONTINUE=1" "SAVE_FALLBACK_MESSAGE=1" "SAVE_OK=1"
  if [ "$RC" = "0" ]; then echo "R2_OK=1" >> "$LOG"; else echo "R2_OK=0" >> "$LOG"; fi
  finish "R2-address-flow.txt"
  ;;
r3)
  ( cd "$FE_DIR" && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-address-save-2774.test.jsx ) > "$RAW" 2>&1
  rc=$?
  echo "VITEST_H5_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^ +(✓|×) ' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "VITEST_H5_EXIT=0" \
    "H5_409_ALERT_CJK=1" "H5_409_ALERT_TEXT=1" "H5_409_NO_ORDER=1" "H5_409_SELECTED=1" \
    "H5_409_BUTTON_RESTORED=1" "H5_NET_ALERT_AWAITED=1" "H5_40002_NO_ORDER=1" "H5_CASES=4"
  if [ "$RC" = "0" ]; then echo "R3_OK=1" >> "$LOG"; else echo "R3_OK=0" >> "$LOG"; fi
  finish "R3-h5-checkout.txt"
  ;;
r4)
  ( cd "$FE_DIR" && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-duplicate-address-2979.test.jsx ) > "$RAW" 2>&1
  rc=$?
  echo "VITEST_WEAPP_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^ +(✓|×) ' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "VITEST_WEAPP_EXIT=0" \
    "WEAPP_409_ALERT_TEXT=1" "WEAPP_409_ALERT_AWAITED=1" "WEAPP_409_NO_ORDER=1" \
    "WEAPP_409_SELECTED=1" "WEAPP_409_BUTTON_RESTORED=1"
  if [ "$RC" = "0" ]; then echo "R4_OK=1" >> "$LOG"; else echo "R4_OK=0" >> "$LOG"; fi
  finish "R4-weapp-checkout.txt"
  ;;
r5)
  ( cd backend && heavy go build ./... ) > "$RAW" 2>&1
  build_rc=$?
  echo "GO_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  ( cd backend && heavy go test ./handlers -run '^$' -count=1 ) > "$RAW" 2>&1
  compile_rc=$?
  echo "COMPILE_SMOKE_EXIT=$compile_rc" >> "$LOG"
  [ "$compile_rc" = "0" ] || RC=1

  rc="$(run_go_test '^TestUserAddress' "$RAW")"
  echo "TARGETED_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1

  gofmt_out="$(gofmt -l backend/handlers/user_address.go backend/handlers/user_address_dup_2979_test.go 2>&1 | sed '/^$/d' | wc -l)"
  echo "GOFMT_DIFF=$gofmt_out" >> "$LOG"
  [ "$gofmt_out" = "0" ] || RC=1

  ( cd "$FE_DIR" && npx eslint src/utils/addressFlow.mjs src/services/api.js src/pages/Checkout.jsx src/pages-weapp/Checkout.jsx src/utils/addressFlow.test.mjs scripts/page-smoke/checkout-address-save-2774.test.jsx scripts/page-smoke/checkout-duplicate-address-2979.test.jsx ) > "$RAW" 2>&1
  eslint_rc=$?
  echo "ESLINT_EXIT=$eslint_rc" >> "$LOG"
  [ "$eslint_rc" = "0" ] || RC=1

  # 组件冒烟：整包 vitest。既有基线失败（cart-item-nav-2963：购物车条目导航，
  # 归属 Follow-up #2967/#2968，与地址链路无关）单独测量、逐条登记，不计入本行判据；
  # 其余用例必须全绿。
  BASE_FILE="scripts/page-smoke/cart-item-nav-2963.test.jsx"
  ( cd "$FE_DIR" && heavy npx vitest run --config vitest.config.js --exclude "$BASE_FILE" ) > "$RAW" 2>&1
  vitest_rc=$?
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  grep -E '^ +Test Files|^ +Tests ' "$RAW" >> "$LOG" || true
  [ "$vitest_rc" = "0" ] || RC=1

  ( cd "$FE_DIR" && npx vitest run --config vitest.config.js "$BASE_FILE" ) > "$RAW" 2>&1
  base_file_rc=$?
  base_failed="$(sed -n 's/^ *Tests *\([0-9]*\) failed.*/\1/p' "$RAW" | tail -1)"
  echo "VITEST_BASELINE_EXCLUDED=$BASE_FILE" >> "$LOG"
  echo "VITEST_BASELINE_FILE_EXIT=$base_file_rc" >> "$LOG"
  echo "VITEST_BASELINE_FAIL=${base_failed:-0}" >> "$LOG"
  echo "VITEST_BASELINE_OWNER=#2967" >> "$LOG"

  ( cd "$FE_DIR" && heavy npm run build:weapp --silent ) > "$RAW" 2>&1
  weapp_rc=$?
  echo "WEAPP_BUILD_EXIT=$weapp_rc" >> "$LOG"
  [ "$weapp_rc" = "0" ] || RC=1

  rawhtml="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l)"
  echo "WXML_RAW_HTML_FILES=$rawhtml" >> "$LOG"
  [ "$rawhtml" = "0" ] || RC=1

  bash scripts/api-endpoint-check.sh --check "$EP_FILE" > "$RAW" 2>&1
  ep_rc=$?
  ep_total="$(sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p' "$RAW" | tail -1)"
  ep_unknown="$(sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p' "$RAW" | tail -1)"
  echo "ENDPOINT_TOTAL=${ep_total:-0}" >> "$LOG"
  echo "ENDPOINT_UNKNOWN=${ep_unknown:-1}" >> "$LOG"
  echo "ENDPOINT_EXIT=$ep_rc" >> "$LOG"
  [ "$ep_rc" = "0" ] || RC=1
  [ "${ep_total:-0}" = "2" ] || RC=1
  [ "${ep_unknown:-1}" = "0" ] || RC=1

  if [ "$RC" = "0" ]; then echo "R5_OK=1" >> "$LOG"; else echo "R5_OK=0" >> "$LOG"; fi
  finish "R5-build.txt"
  ;;
r6)
  awk '/^#### 8\.10\.2/{on=1} on && /^#### 8\.10\.3/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- '重复地址' "$RAW"; then echo "DOC_API_DUP_PRESENT=1" >> "$LOG"; else echo "DOC_API_DUP_PRESENT=0" >> "$LOG"; RC=1; fi
  if grep -Fq -- 'address_id' "$RAW"; then echo "DOC_API_DUP_ADDRESS_ID=1" >> "$LOG"; else echo "DOC_API_DUP_ADDRESS_ID=0" >> "$LOG"; RC=1; fi
  # 契约 token 形如 DOC_API_DUP_CODE=40900（与计划逐字一致）
  if grep -Fq -- '40900' "$RAW"; then echo "DOC_API_DUP_CODE=40900" >> "$LOG"; else echo "DOC_API_DUP_CODE=0" >> "$LOG"; RC=1; fi

  if grep -Fq -- '该地址已存在，已为您选中' "$UI_DOC" && grep -Fq -- '自动选中' "$UI_DOC"; then
    echo "DOC_UI_DUP_SELECT=1" >> "$LOG"
  else
    echo "DOC_UI_DUP_SELECT=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- '中止本次提交' "$UI_DOC"; then
    echo "DOC_UI_DUP_NO_ORDER=1" >> "$LOG"
  else
    echo "DOC_UI_DUP_NO_ORDER=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- '提示必须 `await`' "$UI_DOC"; then
    echo "DOC_UI_ALERT_AWAIT=1" >> "$LOG"
  else
    echo "DOC_UI_ALERT_AWAIT=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "DOC_API_DUP_PRESENT=1" "DOC_API_DUP_ADDRESS_ID=1" "DOC_API_DUP_CODE=40900" \
    "DOC_UI_DUP_SELECT=1" "DOC_UI_DUP_NO_ORDER=1" "DOC_UI_ALERT_AWAIT=1"
  if [ "$RC" = "0" ]; then echo "R6_OK=1" >> "$LOG"; else echo "R6_OK=0" >> "$LOG"; fi
  finish "R6-docs.txt"
  ;;
esac
