#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2729.sh — 证据生成器（#2729 409 冲突文案 + 可纠正码集合）
#
# 行定义（Accepted Plan #2729 / Decision Lock D1–D7）：
#   r1  共享 rubric 红绿（修前实现 vs 修后实现 + 纯函数单测） → docs/evidence/2729/R1-rubric-redgreen.txt
#   r2  后端文案（维修师重复关联 / 平台员工 IAM 失败）生产入口夹具 → docs/evidence/2729/R2-go-conflict-copy.txt
#   r3  三页接线静态结构断言（rubric 先于 toast、共享件复用） → docs/evidence/2729/R3-wiring-static.txt
#   r4  文档口径同步（api.md 白名单/双语义/ASCII 禁令 + ui.md 码表） → docs/evidence/2729/R4-docs.txt
#   r5  定向回归 + 构建/格式化/编译冒烟               → docs/evidence/2729/R5-regression-build.txt
#
# 用法：bash scripts/verify-2729.sh <r1|r2|r3|r4|r5>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a7b71331fcf0786947c433118f3d9034cec40d28"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2729
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2729}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
# 构建缓存放 HOME（仓内 tmp/ 可能是 tmpfs，链接期会触发配额）。
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-2729}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/gobuild-2729}"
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
# 优先复用主工作树已安装的依赖，否则退回 npm ci。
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

# rubric_persist_mode <file>
# 输出 "<persist> <toast>"：
#   persist>0 = 每个 rubric 分支（`if (isBusinessCorrectableConflict(...))`）的**首个动作**是
#               持久提示 setter（set*Conflict(...)）；
#   toast>0   = 某个 rubric 分支的首个动作是 message.error（退回 3 秒 toast = 缺陷形态）。
# 只统计分支行（含 `if (`/`else if (`），不统计 import 行。
rubric_persist_mode() {
  awk '
    /if \(isBusinessCorrectableConflict\(/ { pending = 1; n = 0; next }
    pending {
      if ($0 ~ /^[[:space:]]*\/\// || $0 ~ /^[[:space:]]*$/) next
      n++
      if ($0 ~ /message\.error\(/) { toast++; pending = 0; next }
      if ($0 ~ /set[A-Za-z]*Conflict\(/) { persist++; pending = 0; next }
      if ($0 ~ /^[[:space:]]*\}[[:space:]]*(else|$)/) { pending = 0; next }
      if (n >= 8) pending = 0
      next
    }
    END { printf "%d %d\n", (persist + 0), (toast + 0) }
  ' "$1"
}

case "$MODE" in
r1)
  NAME="R1-rubric-redgreen.txt"
  UTF_DIR="$WORK/red"; mkdir -p "$UTF_DIR"
  OLD="$UTF_DIR/formConflict.old.mjs"
  if git show "${FIX_SHA}^:frontend-pc/src/utils/formConflict.js" > "$OLD" 2>/dev/null; then
    echo "RED_SAMPLE=git show ${FIX_SHA}^:frontend-pc/src/utils/formConflict.js" >> "$LOG"
  else
    echo "RED_SAMPLE_MISSING=1" >> "$LOG"; RC=1
  fi

  # 红样：修前实现必须「40911 判 false」且「ASCII message 原样外溢」。
  node --input-type=module -e "
    import { isBusinessCorrectableConflict as I, conflictText as C } from 'file://$OLD';
    const bit = (v) => (v ? 1 : 0);
    console.log('RED_40911_RUBRIC=' + bit(I({ code: 40911 })));
    console.log('RED_ASCII_LEAK=' + bit(C({ code: 40900, message: 'technician profile already exists' }, '数据冲突，请刷新后重试') === 'technician profile already exists'));
  " >> "$LOG" 2>&1

  ensure_frontend_deps
  ( cd "$REPO/frontend-pc" && node --test tests/formConflict.test.mjs ) > "$WORK/node.log" 2>&1
  NODE_RC=$?
  cp "$WORK/node.log" "$WORK/node-copy.log"
  grep -E '^(# )?GREEN_' "$WORK/node.log" >> "$LOG"
  echo "NODE_TEST_EXIT=$NODE_RC" >> "$LOG"
  [ "$NODE_RC" = "0" ] || RC=1

  require_tokens "$LOG" \
    'RED_40911_RUBRIC=0' 'RED_ASCII_LEAK=1' \
    'GREEN_40911_RUBRIC=1' 'GREEN_40913_RUBRIC=1' 'GREEN_40914_RUBRIC=1' \
    'GREEN_40910_EXCLUDED=1' 'GREEN_40901_EXCLUDED=1' 'GREEN_40902_EXCLUDED=1' \
    'GREEN_ASCII_GUARD=1' 'GREEN_CJK_KEPT=1' 'GREEN_CHAIN_TEXT_MATCH=1' \
    'NODE_TEST_EXIT=0'
  R1_OK=0
  [ "$RC" = "0" ] && R1_OK=1
  echo "R1_OK=$R1_OK" >> "$LOG"
  [ "$R1_OK" = "1" ] || RC=1
  ;;

r2)
  NAME="R2-go-conflict-copy.txt"
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestConflictCopy2729_' -count=1 -v -timeout 20m ) \
    > "$WORK/go.log" 2>&1
  GO_RC=$?
  grep -E '^(TECH_|PLAT_|R2_)' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$GO_RC" >> "$LOG"
  grep -E '^(--- (PASS|FAIL)|ok |FAIL)' "$WORK/go.log" >> "$LOG"
  [ "$GO_RC" = "0" ] || RC=1

  require_tokens "$LOG" \
    'TECH_DUP_HTTP=409' 'TECH_DUP_CODE=40900' 'TECH_DUP_MSG_MATCH=1' \
    'TECH_DUP_ASCII_LEAK=0' 'TECH_DUP_REFRESH_ADVICE=0' 'TECH_DUP_ROWS_AFTER=1' \
    'PLAT_DUP_HTTP=409' 'PLAT_DUP_CODE=40900' 'PLAT_DUP_MSG_MATCH=1' \
    'PLAT_DUP_ASCII_LEAK=0' 'PLAT_DUP_ROWS_AFTER=0' \
    'PLAT_DISABLE_HTTP=409' 'PLAT_DISABLE_MSG_CJK=1' 'PLAT_DISABLE_ASCII_LEAK=0' \
    'GO_TEST_EXIT=0'
  R2_OK=0
  [ "$RC" = "0" ] && R2_OK=1
  echo "R2_OK=$R2_OK" >> "$LOG"
  [ "$R2_OK" = "1" ] || RC=1
  ;;

r3)
  NAME="R3-wiring-static.txt"
  STAFF="$REPO/frontend-pc/src/pages/StaffManagement.jsx"
  PLAT="$REPO/frontend-pc/src/pages/admin/platform-staff/index.jsx"
  TECH="$REPO/frontend-pc/src/pages/System/TechnicianProfiles.jsx"
  pages=("$STAFF" "$PLAT" "$TECH")

  read -r sp st <<< "$(rubric_persist_mode "$STAFF")"
  read -r pp pt <<< "$(rubric_persist_mode "$PLAT")"
  read -r tp tt <<< "$(rubric_persist_mode "$TECH")"

  SHARED_ALERT_REUSE=0
  for f in "${pages[@]}"; do
    grep -q '<FormConflictAlert' "$f" && SHARED_ALERT_REUSE=$((SHARED_ALERT_REUSE + 1))
  done

  PAGE_LOCAL_CODE_LIST=0
  for f in "${pages[@]}"; do
    n=$(grep -cE '\[[^]]*(40900|40911|40913|40914)[^]]*\]' "$f" 2>/dev/null || true)
    PAGE_LOCAL_CODE_LIST=$((PAGE_LOCAL_CODE_LIST + ${n:-0}))
  done

  CONFLICT_REFRESH_ADVICE=0
  for f in "${pages[@]}"; do
    n=$(grep -c '请刷新后重试' "$f" 2>/dev/null || true)
    CONFLICT_REFRESH_ADVICE=$((CONFLICT_REFRESH_ADVICE + ${n:-0}))
  done

  STAFF_RUBRIC_BEFORE_TOAST=$([ "$sp" -ge 1 ] && [ "$st" = "0" ] && echo 1 || echo 0)
  PLATFORM_STAFF_PERSIST=$([ "$pp" -ge 1 ] && [ "$pt" = "0" ] && echo 1 || echo 0)
  TECH_PERSIST_RUBRIC=$([ "$tp" -ge 1 ] && [ "$tt" = "0" ] && echo 1 || echo 0)

  {
    echo "STAFF_RUBRIC_PERSIST_RAW=$sp STAFF_RUBRIC_TOAST_RAW=$st"
    echo "PLATFORM_RUBRIC_PERSIST_RAW=$pp PLATFORM_RUBRIC_TOAST_RAW=$pt"
    echo "TECH_RUBRIC_PERSIST_RAW=$tp TECH_RUBRIC_TOAST_RAW=$tt"
    echo "STAFF_RUBRIC_BEFORE_TOAST=$STAFF_RUBRIC_BEFORE_TOAST"
    echo "PLATFORM_STAFF_PERSIST=$PLATFORM_STAFF_PERSIST"
    echo "TECH_PERSIST_RUBRIC=$TECH_PERSIST_RUBRIC"
    echo "SHARED_ALERT_REUSE=$SHARED_ALERT_REUSE"
    echo "PAGE_LOCAL_CODE_LIST=$PAGE_LOCAL_CODE_LIST"
    echo "CONFLICT_REFRESH_ADVICE=$CONFLICT_REFRESH_ADVICE"
    grep -n 'isBusinessCorrectableConflict' "$STAFF" | head -3
    grep -n 'isBusinessCorrectableConflict' "$PLAT" | head -3
    grep -n 'isBusinessCorrectableConflict' "$TECH" | head -3
  } >> "$LOG"

  require_tokens "$LOG" \
    'STAFF_RUBRIC_BEFORE_TOAST=1' 'PLATFORM_STAFF_PERSIST=1' 'TECH_PERSIST_RUBRIC=1' \
    'SHARED_ALERT_REUSE=3' 'PAGE_LOCAL_CODE_LIST=0' 'CONFLICT_REFRESH_ADVICE=0'
  [ "$STAFF_RUBRIC_BEFORE_TOAST" = "1" ] || RC=1
  [ "$PLATFORM_STAFF_PERSIST" = "1" ] || RC=1
  [ "$TECH_PERSIST_RUBRIC" = "1" ] || RC=1
  [ "$SHARED_ALERT_REUSE" = "3" ] || RC=1
  [ "$PAGE_LOCAL_CODE_LIST" = "0" ] || RC=1
  [ "$CONFLICT_REFRESH_ADVICE" = "0" ] || RC=1
  R3_OK=0
  [ "$RC" = "0" ] && R3_OK=1
  echo "R3_OK=$R3_OK" >> "$LOG"
  [ "$R3_OK" = "1" ] || RC=1
  ;;

r4)
  NAME="R4-docs.txt"
  API="$REPO/docs/spec/api/api.md"
  UI="$REPO/docs/spec/ui/ui.md"

  # 白名单句：同一行必须同时出现 40002/40900 与新码 40911/40913/40914。
  WHITELIST_LINE="$(grep -n '业务可纠正冲突' "$API" | grep '40911' | grep '40913' | grep '40914' | head -1)"
  API_DOC_WHITELIST_2729=$([ -n "$WHITELIST_LINE" ] && echo 1 || echo 0)
  # 码表 40911 行必须写明双语义（need_invite + rubric 前拦截）。
  API_DOC_40911_DUAL=0
  grep -q '40911.*need_invite' "$API" && API_DOC_40911_DUAL=1
  # ASCII 文案禁令成文（409 冲突 message 必须含 CJK）。
  API_DOC_ASCII_POLICY=0
  grep -q '409 冲突文案禁令' "$API" && grep -q '禁止.*ASCII' "$API" && API_DOC_ASCII_POLICY=1
  # ui.md 冲突提示行含三新码 + 禁建议刷新。
  UI_DOC_CODES_2729=0
  UI_LINE="$(grep -n '冲突/错误提示' "$UI" | head -1)"
  if printf '%s' "$UI_LINE" | grep -q '40911' && printf '%s' "$UI_LINE" | grep -q '40913' \
     && printf '%s' "$UI_LINE" | grep -q '40914' && printf '%s' "$UI_LINE" | grep -q '刷新后重试'; then
    UI_DOC_CODES_2729=1
  fi

  {
    echo "API_WHITELIST_LINE=${WHITELIST_LINE:-missing}"
    echo "UI_CONFLICT_LINE=${UI_LINE:-missing}"
    echo "API_DOC_WHITELIST_2729=$API_DOC_WHITELIST_2729"
    echo "API_DOC_40911_DUAL=$API_DOC_40911_DUAL"
    echo "API_DOC_ASCII_POLICY=$API_DOC_ASCII_POLICY"
    echo "UI_DOC_CODES_2729=$UI_DOC_CODES_2729"
  } >> "$LOG"

  require_tokens "$LOG" \
    'API_DOC_WHITELIST_2729=1' 'API_DOC_40911_DUAL=1' 'API_DOC_ASCII_POLICY=1' 'UI_DOC_CODES_2729=1'
  [ "$API_DOC_WHITELIST_2729" = "1" ] || RC=1
  [ "$API_DOC_40911_DUAL" = "1" ] || RC=1
  [ "$API_DOC_ASCII_POLICY" = "1" ] || RC=1
  [ "$UI_DOC_CODES_2729" = "1" ] || RC=1
  R4_OK=0
  [ "$RC" = "0" ] && R4_OK=1
  echo "R4_OK=$R4_OK" >> "$LOG"
  [ "$R4_OK" = "1" ] || RC=1
  ;;

r5)
  NAME="R5-regression-build.txt"
  ensure_frontend_deps
  ( cd "$REPO/frontend-pc" && node --test tests/siteConflict2581.test.mjs ) > "$WORK/chain.log" 2>&1
  CHAIN_2581_EXIT=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestTechnicianProfile.*2247|^TestCreateUser_PlatformAdminRejected_2247|^TestCreateUser_MerchantAdminProfileAnchored_2247|^TestTechnicianProfileCreate_InactiveUserRejected_2247' -count=1 -timeout 20m ) > "$WORK/tech.log" 2>&1
  TECH_2247_EXIT=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestCreateTechnician2679_' -count=1 -timeout 20m ) > "$WORK/create.log" 2>&1
  CREATE_2679_EXIT=$?
  # 第 4 套：staff_create_iam_conflict_2243_test.go（token 名按合同固定为 IAM_CONFLICT_2290_EXIT）。
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestStaffCreateUser_IAM' -count=1 -timeout 20m ) > "$WORK/iam.log" 2>&1
  IAM_CONFLICT_2290_EXIT=$?
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/build.log" 2>&1
  BUILD_EXIT=$?
  ( cd "$REPO/frontend-pc" && npx eslint -f json \
      src/utils/formConflict.js \
      src/pages/StaffManagement.jsx \
      src/pages/admin/platform-staff/index.jsx \
      src/pages/System/TechnicianProfiles.jsx ) > "$WORK/eslint.json" 2>&1
  ESLINT_EXIT=$?
  ESLINT_ERRORS="$(python3 - "$WORK/eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(f.get("errorCount", 0)) for f in data if isinstance(f, dict)))
except Exception:
    print("parse-error")
PY
)"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/gobuild.log" 2>&1
  GO_BUILD_EXIT=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^$' -count=1 -timeout 20m ) > "$WORK/smoke.log" 2>&1
  COMPILE_SMOKE_EXIT=$?
  GOFMT_DIFF="$(gofmt -l \
      backend/handlers/conflict_copy_2729_test.go \
      backend/handlers/platform_staff.go \
      backend/handlers/technician_profile.go | wc -l | tr -d ' ')"

  {
    echo "CHAIN_2581_EXIT=$CHAIN_2581_EXIT"
    echo "TECH_2247_EXIT=$TECH_2247_EXIT"
    echo "CREATE_2679_EXIT=$CREATE_2679_EXIT"
    echo "IAM_CONFLICT_2290_EXIT=$IAM_CONFLICT_2290_EXIT"
    echo "BUILD_EXIT=$BUILD_EXIT"
    echo "ESLINT_EXIT=$ESLINT_EXIT"
    echo "ESLINT_ERRORS=$ESLINT_ERRORS"
    echo "GO_BUILD_EXIT=$GO_BUILD_EXIT"
    echo "COMPILE_SMOKE_EXIT=$COMPILE_SMOKE_EXIT"
    echo "GOFMT_DIFF=$GOFMT_DIFF"
    tail -3 "$WORK/chain.log"
    tail -3 "$WORK/tech.log"
    tail -3 "$WORK/create.log"
    tail -3 "$WORK/iam.log"
    tail -3 "$WORK/build.log"
    tail -5 "$WORK/gobuild.log"
    tail -3 "$WORK/smoke.log"
  } >> "$LOG"

  for v in "$CHAIN_2581_EXIT" "$TECH_2247_EXIT" "$CREATE_2679_EXIT" "$IAM_CONFLICT_2290_EXIT" \
           "$BUILD_EXIT" "$GO_BUILD_EXIT" "$COMPILE_SMOKE_EXIT" "$GOFMT_DIFF" "$ESLINT_EXIT"; do
    [ "$v" = "0" ] || RC=1
  done
  [ "$ESLINT_ERRORS" = "0" ] || RC=1

  R5_OK=0
  [ "$RC" = "0" ] && R5_OK=1
  echo "R5_OK=$R5_OK" >> "$LOG"
  [ "$R5_OK" = "1" ] || RC=1

  require_tokens "$LOG" \
    'ESLINT_ERRORS=0' 'BUILD_EXIT=0' 'GOFMT_DIFF=0' 'GO_BUILD_EXIT=0' 'COMPILE_SMOKE_EXIT=0' \
    'CHAIN_2581_EXIT=0' 'TECH_2247_EXIT=0' 'CREATE_2679_EXIT=0' 'IAM_CONFLICT_2290_EXIT=0' 'R5_OK=1'
  ;;
esac

finish "$NAME"
