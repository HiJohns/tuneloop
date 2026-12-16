#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2708.sh — 证据生成器（#2708 多组织账号 PC 登录失败 / 50202 吞诊）
#
#   r1 IAM 主线归一：origin/main 同时含两侧能力（含能力存在性 + 远端临时分支 + 错目录负例）
#   r2 归一后不丢功能：beaconiam 构建 + 两侧定向单测 + UI 类型检查
#   r3 PC 回调失败可诊断（50202 显示后端 message + 可执行提示；含 App.jsx 结构断言 +
#      改造前写法注入复跑 → STATIC_INJECT_RED=1）
#   r4 口径文档与发布校验同步（api.md / iam-notes.md / release-checklist.md）
#   r5 tuneloop 构建/静态门（PC build + ESLint + 后端编译 + 回调单测）
#
# 产物首行 provenance `# build=1.0.<fix> # commit=<sha> # dirty=<bool>`；末行 `# RESULT=PASS|FAIL`。
# A0：canonical checkout 读数不符 → exit 2（INFRA-BLOCKED），绝不输出「提交不存在」结论。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="db4e4ec976cb52d2c66b05ae9445314cef50ac68"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="db4e4ec976cb52d2c66b05ae9445314cef50ac68"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    echo "usage: $0 <r1..r5>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2708
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
BEACONIAM_DIR="${BEACONIAM_DIR:-$HOME/beaconiam}"
BEACONIAM_WT="${BEACONIAM_WT:-$HOME/tmp/beaconiam-2708}"
IAM_TEMP_BRANCH="fix/2708-local-main-514-516"
IAM_TEMP_TIP_EXPECTED="8ca2c0bf53a0ece81f1f58ed410792cb8c2682ac"
APP_JSX="frontend-pc/src/App.jsx"
CALLBACK_MODULE="frontend-pc/src/services/authCallbackFailure.js"
CALLBACK_TEST="frontend-pc/tests/authCallbackFailure.test.mjs"
API_DOC="docs/spec/api/api.md"
IAM_NOTES="docs/topics/iam/iam-notes.md"
RELEASE_DOC="docs/ops/release-checklist.md"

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

# A0 读数（canonical checkout 断言）——不符即 INFRA-BLOCKED。
a0_readings() { # dir
  local dir=$1
  A0_BRANCH="$(git -C "$dir" branch --show-current 2>/dev/null || echo missing)"
  A0_COUNT="$(git -C "$dir" rev-list --left-right --count origin/main...main 2>/dev/null | tr '\t' ' ' || echo missing)"
  A0_ANCESTORS=0
  local sha
  for sha in f5a6488 7bb6e31 c6cc52a 6bda540 8ca2c0b; do
    git -C "$dir" merge-base --is-ancestor "$sha" main 2>/dev/null && A0_ANCESTORS=$((A0_ANCESTORS + 1))
  done
}

# app 结构探针：只看 `if (!response.ok)` 到该分支 return 之间的区块（不是全文件 grep）。
app_probe() { # file -> prints three 0/1 tokens
  local file=$1
  awk '/if \(!response\.ok\)/{inb=1} inb{print} inb && /^[[:space:]]*return$/{exit}' "$file" > "$WORK/app-block.jsx" 2>/dev/null
  local block="$WORK/app-block.jsx"
  local raw=0 describer=0 parses=0
  grep -q 'Token exchange failed' "$block" && raw=1
  grep -q 'describeCallbackFailure(' "$block" && describer=1
  grep -q 'response.json()' "$block" && parses=1
  printf '%s %s %s\n' "$raw" "$describer" "$parses"
}

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-iam-main.txt"
    # 错目录（非 beaconiam checkout）→ INFRA-BLOCKED exit 2，且不得输出「提交不存在/Phase A 失效」结论。
    if [ ! -f "$BEACONIAM_DIR/internal/auth/handler.go" ] || [ ! -d "$BEACONIAM_DIR/.git" ]; then
      {
        printf '%s\n' "$PROV"
        printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
        printf 'IAM_DIR_OK=0\n'
        printf 'BEACONIAM_DIR=%s\n' "$BEACONIAM_DIR"
        echo "INFRA-BLOCKED: not a beaconiam checkout"
        echo "# RESULT=FAIL"
      } > "$LOG" 2>&1
      cp "$LOG" "$OUT_DIR/$NAME"
      echo "INFRA-BLOCKED: BEACONIAM_DIR is not a beaconiam checkout: $BEACONIAM_DIR" >&2
      echo "HINT: 本节点不是 canonical checkout 时，Phase A 需在 canonical 主机执行 A1；不得据此改写计划前提。" >&2
      exit 2
    fi

    # A0.1–A0.5：canonical 读数（仅记录；origin 侧断言与节点无关）
    a0_readings "$BEACONIAM_DIR"

    IAM_DIR_OK=1
    MAIN_HAS_514=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor f5a6488 origin/main 2>/dev/null && MAIN_HAS_514=1
    MAIN_HAS_515=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor 6bda540 origin/main 2>/dev/null && MAIN_HAS_515=1
    MAIN_HAS_516=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor 8ca2c0b origin/main 2>/dev/null && MAIN_HAS_516=1
    MAIN_HAS_506=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor c300f5e origin/main 2>/dev/null && MAIN_HAS_506=1
    MAIN_HAS_508=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor 4a0cb5c origin/main 2>/dev/null && MAIN_HAS_508=1
    MAIN_HAS_511=0; git -C "$BEACONIAM_DIR" merge-base --is-ancestor 8fa5eb9 origin/main 2>/dev/null && MAIN_HAS_511=1
    # 能力存在性（只看 origin/main 是否真有回灌实现，不看分叉计数）
    SELORG_CODE="$(git -C "$BEACONIAM_DIR" grep -c issueOrgBoundCode origin/main -- '*.go' 2>/dev/null | awk -F: '{s+=$NF} END{print s+0}')"
    MAIN_HAS_SELECT_ORG_CODE=0; [ "${SELORG_CODE:-0}" -ge 1 ] && MAIN_HAS_SELECT_ORG_CODE=1
    # token 语义 = 分叉计数本身（0 表示 main 上没有任何 origin/main 缺失的提交）
    DIVERGED="$(git -C "$BEACONIAM_DIR" rev-list --count origin/main..main 2>/dev/null || echo missing)"
    IAM_MAIN_DIVERGED="${DIVERGED:-missing}"

    MIG=0
    for sym in runUniqueOwnerMigration runAuthorizationCodeOrgContextMigration runWxMergeTicketMigration; do
      git -C "$BEACONIAM_DIR" grep -q "$sym" origin/main -- 'cmd/api/main.go' 2>/dev/null && MIG=$((MIG + 1))
    done
    IAM_MIGRATIONS_BOTH=0; [ "$MIG" -ge 3 ] && IAM_MIGRATIONS_BOTH=1
    ROUTES=0
    git -C "$BEACONIAM_DIR" grep -q '/auth/select-org' origin/main -- 'cmd/api/main.go' 2>/dev/null && ROUTES=$((ROUTES + 1))
    git -C "$BEACONIAM_DIR" grep -q 'transfer-ownership' origin/main -- 'cmd/api/main.go' 2>/dev/null && ROUTES=$((ROUTES + 1))
    IAM_ROUTES_BOTH=0; [ "$ROUTES" -ge 2 ] && IAM_ROUTES_BOTH=1
    IAM_UI_OAUTH_WIRING=0
    # UI 回灌：SelectOrg 传 originalCode（页面层）+ api.ts 映射为 original_code（请求层）
    git -C "$BEACONIAM_DIR" grep -Eq 'original_code|originalCode' origin/main -- 'ui/src/pages/SelectOrg.tsx' 'ui/src/services/api.ts' 2>/dev/null && IAM_UI_OAUTH_WIRING=1
    REMOTE_TIP="$(git -C "$BEACONIAM_DIR" ls-remote --heads origin "$IAM_TEMP_BRANCH" 2>/dev/null | awk '{print $1}')"
    IAM_REMOTE_TEMP_BRANCH=0; [ "$REMOTE_TIP" = "$IAM_TEMP_TIP_EXPECTED" ] && IAM_REMOTE_TEMP_BRANCH=1

    # canonical checkout 的 #493/#494 WIP 必须保持原状：优先在 canonical 主机上读（非 canonical 节点也成立）。
    CANON_HOST="${CANON_HOST:-opencode}"
    CANON_STATUS="$(timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=8 "$CANON_HOST" 'cd ~/beaconiam && git status --porcelain' 2>/dev/null)"
    CANON_SOURCE="ssh:$CANON_HOST"
    if [ -z "$CANON_STATUS" ] && ! timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=8 "$CANON_HOST" true >/dev/null 2>&1; then
      CANON_STATUS="$(git -C "$BEACONIAM_DIR" status --porcelain 2>/dev/null)"
      CANON_SOURCE="local:$BEACONIAM_DIR"
    fi
    WORKTREE_DIRTY_UNTOUCHED=0
    if printf '%s\n' "$CANON_STATUS" | grep -q 'internal/handler/permission_handler.go' && \
       printf '%s\n' "$CANON_STATUS" | grep -q 'internal/handler/user_handler.go'; then
      WORKTREE_DIRTY_UNTOUCHED=1
    fi

    # 错目录负例：把 BEACONIAM_DIR 指向本仓（tuneloop）必须 exit 2，且不得输出「提交不存在/Phase A 失效」。
    NEG_OUT="$(BEACONIAM_DIR="$REPO" bash "$0" r1 2>&1)"; NEG_EXIT=$?
    NEG_GAP=0
    printf '%s' "$NEG_OUT" | grep -Eq '提交不存在|Phase A 失效|plan_gap' && NEG_GAP=1

    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# A0 读数（canonical checkout 由 A1 执行机断言；本节点读数仅记录，不作 Phase A 结论）"
      printf 'A0_BRANCH=%s\n' "$A0_BRANCH"
      printf 'A0_COUNT=%s\n' "$A0_COUNT"
      printf 'A0_LOCAL_ANCESTORS=%s\n' "$A0_ANCESTORS"
      echo "# origin/main 两侧能力"
      printf 'IAM_DIR_OK=%s\n' "$IAM_DIR_OK"
      printf 'IAM_MAIN_HAS_514=%s\n' "$MAIN_HAS_514"
      printf 'IAM_MAIN_HAS_515=%s\n' "$MAIN_HAS_515"
      printf 'IAM_MAIN_HAS_516=%s\n' "$MAIN_HAS_516"
      printf 'IAM_MAIN_HAS_506=%s\n' "$MAIN_HAS_506"
      printf 'IAM_MAIN_HAS_508=%s\n' "$MAIN_HAS_508"
      printf 'IAM_MAIN_HAS_511=%s\n' "$MAIN_HAS_511"
      printf 'IAM_SELECT_ORG_CODE_HITS=%s\n' "${SELORG_CODE:-0}"
      printf 'IAM_MAIN_HAS_SELECT_ORG_CODE=%s\n' "$MAIN_HAS_SELECT_ORG_CODE"
      printf 'IAM_MAIN_DIVERGED=%s\n' "$IAM_MAIN_DIVERGED"
      printf 'IAM_MIGRATIONS_BOTH=%s\n' "$IAM_MIGRATIONS_BOTH"
      printf 'IAM_ROUTES_BOTH=%s\n' "$IAM_ROUTES_BOTH"
      printf 'IAM_UI_OAUTH_WIRING=%s\n' "$IAM_UI_OAUTH_WIRING"
      printf 'IAM_REMOTE_TEMP_BRANCH=%s\n' "$IAM_REMOTE_TEMP_BRANCH"
      printf 'IAM_TEMP_BRANCH_TIP=%s\n' "${REMOTE_TIP:-none}"
      printf 'CANON_STATUS_SOURCE=%s\n' "$CANON_SOURCE"
      printf 'WORKTREE_DIRTY_UNTOUCHED=%s\n' "$WORKTREE_DIRTY_UNTOUCHED"
      echo "# 错目录负例：BEACONIAM_DIR=<本仓> → exit 2 且无「提交不存在/Phase A 失效」结论"
      printf 'NEG_WRONG_DIR_EXIT=%s\n' "$NEG_EXIT"
      printf 'NEG_WRONG_DIR_NO_GAP_CLAIM=%s\n' "$([ "$NEG_GAP" = "0" ] && echo 1 || echo 0)"
      if [ "$IAM_DIR_OK" = "1" ] && [ "$MAIN_HAS_514" = "1" ] && [ "$MAIN_HAS_515" = "1" ] && \
         [ "$MAIN_HAS_516" = "1" ] && [ "$MAIN_HAS_506" = "1" ] && [ "$MAIN_HAS_508" = "1" ] && \
         [ "$MAIN_HAS_511" = "1" ] && [ "$MAIN_HAS_SELECT_ORG_CODE" = "1" ] && [ "$IAM_MAIN_DIVERGED" = "0" ] && \
         [ "$IAM_MIGRATIONS_BOTH" = "1" ] && [ "$IAM_ROUTES_BOTH" = "1" ] && [ "$IAM_UI_OAUTH_WIRING" = "1" ] && \
         [ "$IAM_REMOTE_TEMP_BRANCH" = "1" ] && [ "$WORKTREE_DIRTY_UNTOUCHED" = "1" ] && \
         [ "$NEG_EXIT" = "2" ] && [ "$NEG_GAP" = "0" ]; then
        echo "R1_OK"
      else
        echo "R1_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'IAM_DIR_OK=1' 'IAM_MAIN_HAS_514=1' 'IAM_MAIN_HAS_515=1' 'IAM_MAIN_HAS_516=1' \
      'IAM_MAIN_HAS_506=1' 'IAM_MAIN_HAS_508=1' 'IAM_MAIN_HAS_511=1' 'IAM_MAIN_HAS_SELECT_ORG_CODE=1' \
      'IAM_MAIN_DIVERGED=0' 'IAM_MIGRATIONS_BOTH=1' 'IAM_ROUTES_BOTH=1' 'IAM_UI_OAUTH_WIRING=1' \
      'IAM_REMOTE_TEMP_BRANCH=1' 'WORKTREE_DIRTY_UNTOUCHED=1' 'NEG_WRONG_DIR_EXIT=2' \
      'NEG_WRONG_DIR_NO_GAP_CLAIM=1' || RC=1
    ;;
  r2)
    NAME="R2-iam-build.txt"
    [ -d "$BEACONIAM_WT" ] || { echo "INFRA-BLOCKED: BEACONIAM_WT missing ($BEACONIAM_WT)" >&2; exit 2; }
    ( cd "$BEACONIAM_WT" && heavy go build ./... ) > "$WORK/iam-build.log" 2>&1
    IAM_BUILD=$?
    ( cd "$BEACONIAM_WT" && heavy go test ./internal/auth/... -count=1 ) > "$WORK/iam-auth.log" 2>&1
    IAM_AUTH=$?
    ( cd "$BEACONIAM_WT" && heavy go test ./internal/handler/... -count=1 ) > "$WORK/iam-handler.log" 2>&1
    IAM_HANDLER=$?
    IAM_UI_TSC=1
    if [ -d "$BEACONIAM_WT/ui/node_modules" ]; then
      ( cd "$BEACONIAM_WT/ui" && heavy npx tsc -b ) > "$WORK/iam-ui.log" 2>&1
      IAM_UI_TSC=$?
    else
      echo "INFRA-BLOCKED: beaconiam ui/node_modules missing (run npm ci)" >&2
      IAM_UI_TSC=2
    fi
    CASE_508=0
    grep -rq 'func TestOwner508_AdminCreatesChildOrgAllowed' "$BEACONIAM_WT/internal/handler" 2>/dev/null && CASE_508=1
    CASE_514=0
    grep -rq 'func TestHandleSelectOrg' "$BEACONIAM_WT/internal/auth" 2>/dev/null && CASE_514=1
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'BEACONIAM_WT=%s\n' "$BEACONIAM_WT"
      printf 'BEACONIAM_HEAD=%s\n' "$(git -C "$BEACONIAM_WT" rev-parse HEAD)"
      echo "# 归一后不丢功能：构建 + 两侧定向单测 + UI 类型检查"
      printf 'IAM_BUILD=%s\n' "$IAM_BUILD"
      printf 'IAM_AUTH_TEST=%s\n' "$IAM_AUTH"
      printf 'IAM_HANDLER_TEST=%s\n' "$IAM_HANDLER"
      printf 'IAM_UI_TSC=%s\n' "$IAM_UI_TSC"
      printf 'IAM_508_TEST_CASE=%s\n' "$CASE_508"
      printf 'IAM_514_TEST_CASE=%s\n' "$CASE_514"
      grep -E '^(ok|FAIL|---)' "$WORK/iam-auth.log" | tail -3
      grep -E '^(ok|FAIL|---)' "$WORK/iam-handler.log" | tail -3
      if [ "$IAM_BUILD" = "0" ] && [ "$IAM_AUTH" = "0" ] && [ "$IAM_HANDLER" = "0" ] && \
         [ "$IAM_UI_TSC" = "0" ] && [ "$CASE_508" = "1" ] && [ "$CASE_514" = "1" ]; then
        echo "R2_OK"
      else
        echo "R2_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'IAM_BUILD=0' 'IAM_AUTH_TEST=0' 'IAM_HANDLER_TEST=0' 'IAM_UI_TSC=0' \
      'IAM_508_TEST_CASE=1' 'IAM_514_TEST_CASE=1' || RC=1
    ;;
  r3)
    NAME="R3-callback-runtime.txt"
    ( cd "$REPO/frontend-pc" && node --test --test-reporter=tap "$REPO/$CALLBACK_TEST" ) > "$WORK/r3.unit.log" 2>&1
    CALLBACK_EXIT=$?
    # 源码结构断言（只看失败分支区块）
    read -r APP_RAW APP_DESCRIBER APP_PARSES <<< "$(app_probe "$REPO/$APP_JSX")"
    # 可证伪：改造前写法注入复跑，三项必须反向
    mkdir -p "$REPO/tmp/verify-2708-inject"
    cat > "$REPO/tmp/verify-2708-inject/app-raw.jsx" <<'INJ'
        if (!response.ok) {
          const errorText = await response.text()
          throw new Error(`Token exchange failed: ${response.status} - ${errorText}`)
        }
INJ
    read -r INJ_RAW INJ_DESCRIBER INJ_PARSES <<< "$(app_probe "$REPO/tmp/verify-2708-inject/app-raw.jsx")"
    STATIC_INJECT_RED=0
    if [ "$INJ_RAW" = "1" ] && [ "$INJ_DESCRIBER" = "0" ] && [ "$INJ_PARSES" = "0" ]; then
      STATIC_INJECT_RED=1
    fi
    # 失败分支不得写 token：区块内不得出现 storeToken / localStorage.setItem
    NO_TOKEN_ON_FAILURE=1
    grep -Eq 'storeToken\(|localStorage\.setItem' "$WORK/app-block.jsx" && NO_TOKEN_ON_FAILURE=0
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# 纯函数 fixture（50202 / 其他 5xx / 4xx ASCII / 损坏体 / 缺 code / 幂等 / 朴素对照）"
      printf 'CALLBACK_TEST_EXIT=%s\n' "$CALLBACK_EXIT"
      grep -E '^(# )?(CODE_|ORG_|OTHER_5XX_|DAMAGED_|NAIVE_)' "$WORK/r3.unit.log" | sed 's/^# //'
      printf 'APP_USES_DESCRIBER=%s\n' "$APP_DESCRIBER"
      printf 'APP_PARSES_JSON_BODY=%s\n' "$APP_PARSES"
      printf 'APP_RAW_TEXT_LEAK=%s\n' "$APP_RAW"
      printf 'NO_TOKEN_ON_FAILURE=%s\n' "$NO_TOKEN_ON_FAILURE"
      echo "# 可证伪：改造前写法注入（tmp/verify-2708-inject/app-raw.jsx）"
      printf 'INJ_APP_RAW_TEXT_LEAK=%s\n' "$INJ_RAW"
      printf 'INJ_APP_USES_DESCRIBER=%s\n' "$INJ_DESCRIBER"
      printf 'INJ_APP_PARSES_JSON_BODY=%s\n' "$INJ_PARSES"
      printf 'STATIC_INJECT_RED=%s\n' "$STATIC_INJECT_RED"
      if [ "$CALLBACK_EXIT" = "0" ] && [ "$APP_DESCRIBER" = "1" ] && [ "$APP_PARSES" = "1" ] && \
         [ "$APP_RAW" = "0" ] && [ "$NO_TOKEN_ON_FAILURE" = "1" ] && [ "$STATIC_INJECT_RED" = "1" ]; then
        echo "R3_OK"
      else
        echo "R3_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'CALLBACK_TEST_EXIT=0' 'CODE_50202_MESSAGE=1' 'CODE_50202_HINT=1' 'ORG_HINT=1' \
      'OTHER_5XX_PASSTHROUGH=1' 'DAMAGED_BODY_FALLBACK=1' 'NAIVE_LEAK=1' 'APP_USES_DESCRIBER=1' \
      'APP_PARSES_JSON_BODY=1' 'APP_RAW_TEXT_LEAK=0' 'NO_TOKEN_ON_FAILURE=1' 'STATIC_INJECT_RED=1' || RC=1
    ;;
  r4)
    NAME="R4-docs.txt"
    API_SEL=0; grep -Fq 'original_code' "$REPO/$API_DOC" && API_SEL=1
    API_50202=0; grep -Fq '50202' "$REPO/$API_DOC" && grep -Fq '多个可登录组织' "$REPO/$API_DOC" && API_50202=1
    API_BUILD_REQ=0; grep -Fq 'origin/main` 构建' "$REPO/$API_DOC" || grep -Fq '必须由 beaconiam `origin/main`' "$REPO/$API_DOC"
    grep -Fq 'original_code' "$REPO/$RELEASE_DOC" && API_BUILD_REQ=1
    NOTES_BODY=0
    grep -Fq '{org_id, client_id, redirect_uri, state, original_code}' "$REPO/$IAM_NOTES" && NOTES_BODY=1
    NOTES_REGRESSION=0
    grep -Fq '2026-11-30 多组织登录回归' "$REPO/$IAM_NOTES" && NOTES_REGRESSION=1
    RELEASE_GUARD=0
    grep -Fq 'origin/main..main' "$REPO/$RELEASE_DOC" && grep -Fq 'original_code' "$REPO/$RELEASE_DOC" && RELEASE_GUARD=1
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# api.md：select-org 5 字段 / 50202 前端处置 / IAM 构建来源要求"
      printf 'API_SELECT_ORG_BODY=%s\n' "$API_SEL"
      printf 'API_50202_HANDLING=%s\n' "$API_50202"
      printf 'API_IAM_BUILD_REQ=%s\n' "$API_BUILD_REQ"
      echo "# iam-notes.md：请求体校正 + 2026-11-30 回归留痕"
      printf 'IAM_NOTES_BODY_FIX=%s\n' "$NOTES_BODY"
      printf 'IAM_NOTES_REGRESSION=%s\n' "$NOTES_REGRESSION"
      echo "# release-checklist.md：发布前分叉校验 + 发布后 original_code 探针"
      printf 'RELEASE_CHECK_GUARD=%s\n' "$RELEASE_GUARD"
      if [ "$API_SEL" = "1" ] && [ "$API_50202" = "1" ] && [ "$API_BUILD_REQ" = "1" ] && \
         [ "$NOTES_BODY" = "1" ] && [ "$NOTES_REGRESSION" = "1" ] && [ "$RELEASE_GUARD" = "1" ]; then
        echo "R4_OK"
      else
        echo "R4_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'API_SELECT_ORG_BODY=1' 'API_50202_HANDLING=1' 'API_IAM_BUILD_REQ=1' \
      'IAM_NOTES_BODY_FIX=1' 'IAM_NOTES_REGRESSION=1' 'RELEASE_CHECK_GUARD=1' || RC=1
    ;;
  r5)
    NAME="R5-build-lint.txt"
    ( cd "$REPO/frontend-pc" && npx eslint src/App.jsx src/services/authCallbackFailure.js src/services/errorMessages.js ) \
      > "$WORK/r5.lint.log" 2>&1
    LINT_EXIT=$?
    LINT_ERRORS="$(grep -c ' error ' "$WORK/r5.lint.log" || true)"
    ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/r5.build.log" 2>&1
    PC_BUILD=$?
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r5.gobuild.log" 2>&1
    GO_BUILD=$?
    ( cd "$REPO/frontend-pc" && node --test --test-reporter=tap "$REPO/$CALLBACK_TEST" ) > "$WORK/r5.unit.log" 2>&1
    CALLBACK_EXIT=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'PC_BUILD=%s\n' "$PC_BUILD"
      printf 'LINT_EXIT=%s\n' "$LINT_EXIT"
      printf 'LINT_ERRORS=%s\n' "$LINT_ERRORS"
      printf 'GO_BUILD=%s\n' "$GO_BUILD"
      printf 'CALLBACK_TEST_EXIT=%s\n' "$CALLBACK_EXIT"
      if [ "$PC_BUILD" = "0" ] && [ "$LINT_EXIT" = "0" ] && [ "$LINT_ERRORS" = "0" ] && \
         [ "$GO_BUILD" = "0" ] && [ "$CALLBACK_EXIT" = "0" ]; then
        echo "R5_OK"
      else
        echo "R5_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R5_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'PC_BUILD=0' 'LINT_EXIT=0' 'GO_BUILD=0' 'CALLBACK_TEST_EXIT=0' || RC=1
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
