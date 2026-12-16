#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2733.sh — Evidence Contract 执行器（#2733）
#
# IAM 未部署 /api/v1/users/orphans 时，请求被 /users/:id 抢占 → 上游 400
# {"error":"invalid user id"}；客户端旧判据只认 404/405 → 面板整体 502，且 handler
# 把上游 JSON 拼进用户可见 message。本脚本按 Accepted Plan 的 Evidence Contract
# 逐行生成证据，只消费实现与测试，不改判据。
#
# 用法：bash scripts/verify-2733.sh <r1|r2|r3|r4>
#   r1 → docs/evidence/2733/R1-orphan-client.txt   （go build + services 定向测试 + 修前/修后锚点）
#   r2 → docs/evidence/2733/R2-handler-no-leak.txt （handlers 定向测试，含哨兵串泄漏断言）
#   r3 → docs/evidence/2733/R3-pc-wiring.txt       （PC 接线守卫 + 注入劣化片段判红）
#   r4 → docs/evidence/2733/R4-docs.txt            （api.md / iam-notes.md 口径断言）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=<bool>`
# 随后 `# tree=<HEAD sha>`，末行 `# RESULT=PASS|FAIL`；中间追加可 grep 的 TOKEN=VALUE。
#
# 环境（可用环境变量覆盖）：
#   POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user
#   POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
# 重命令（go build / go test）经 scripts/heavy-run.sh 取 host 锁。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="98b5370f1b5dd55090599092c6c9a6758b028779"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4>" >&2
    exit 2
    ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 2
cd "$ROOT" || exit 2

ISSUE=2733
EDIR="docs/evidence/$ISSUE"
mkdir -p "$EDIR" "$ROOT/tmp"

export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

# ---- provenance（锚定本单 fix commit，证据提交后 HEAD 后移不影响） -------------
HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD=$HEAD_SHA 的祖先（先把 fix commit 与证据对齐）" >&2
  exit 3
}
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EDIR" ":(exclude)tmp")" ]; then
  DIRTY=true
fi
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
TREE_LINE="# tree=$HEAD_SHA"

# ---- node v22（R3 需要；缺失记 RISK 并失败，不静默跳过） ----------------------
NODE_BIN=""
if [ -x "$HOME/.nvm/versions/node/v22.23.5/bin/node" ]; then
  NODE_BIN="$HOME/.nvm/versions/node/v22.23.5/bin"
else
  NODE_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22.*/bin 2>/dev/null | sort -V | tail -1)"
fi
[ -n "$NODE_BIN" ] && export PATH="$NODE_BIN:$PATH"

# ---- helpers -----------------------------------------------------------------
finish() { # <artifact> <mode>
  local artifact=$1 mode=$2
  if [ "$RC" != "0" ]; then
    printf '# RESULT=FAIL\n' >> "$artifact"
    echo "RESULT: FAIL ($mode)" >&2
    exit 1
  fi
  printf '# RESULT=PASS\n' >> "$artifact"
  echo "ARTIFACT=$artifact"
  echo "RESULT: PASS ($mode)"
}

fail() { RC=1; echo "ASSERT_FAIL: $*" >&2; }

require_tokens() { # <artifact> TOK=VALUE...
  local artifact=$1; shift
  local tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$artifact" || fail "missing token [$tok]"
  done
}

emit_tokens() { # <log>
  grep -E '[A-Z][A-Z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Z0-9_]+=' \
    | awk '!seen[$0]++'
}

provenance_header() { # <artifact>
  {
    printf '%s\n' "$PROV"
    printf '%s\n' "$TREE_LINE"
    printf '# generated_at=%s HEAD=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$HEAD_SHA"
  } > "$1"
}

RC=0

case "$MODE" in
r1)
  ARTIFACT="$EDIR/R1-orphan-client.txt"
  LOG="$ROOT/tmp/verify-2733-r1.log"
  META="$ROOT/tmp/verify-2733-r1.meta"
  : > "$LOG"; : > "$META"
  provenance_header "$ARTIFACT"

  # 修前/修后条件锚点（红绿对照，不复制旧实现）。
  BASE_REF="${BASE_REF:-$(git merge-base origin/develop HEAD)}"
  BASE_LACKS="$(git show "$BASE_REF:backend/services/iam_failure.go" 2>/dev/null | grep -c 'func IAMEndpointShadowed' || true)"
  HEAD_HAS="$(grep -c 'func IAMEndpointShadowed' backend/services/iam_failure.go 2>/dev/null || true)"
  if [ "${BASE_LACKS:-0}" = "0" ]; then echo "BASE_LACKS_SHADOW=1" >> "$META"; else echo "BASE_LACKS_SHADOW=0" >> "$META"; fi
  if [ "${HEAD_HAS:-0}" -ge 1 ] 2>/dev/null; then echo "HEAD_HAS_SHADOW=1" >> "$META"; else echo "HEAD_HAS_SHADOW=0" >> "$META"; fi
  echo "BASE_REF=$BASE_REF" >> "$META"

  ( cd backend && run_heavy go build ./... ) >> "$LOG" 2>&1
  BUILD_RC=$?
  echo "GO_BUILD=$BUILD_RC" >> "$META"

  ( cd backend && run_heavy go test ./services \
      -run 'TestIAMEndpointShadowed_2733|TestListOrphanCandidatesShadowed_2733' -count=1 -v ) >> "$LOG" 2>&1
  SERVICE_RC=$?
  echo "SERVICE_TEST_EXIT=$SERVICE_RC" >> "$META"

  cat "$META" >> "$ARTIFACT"
  { echo '# ---- go build / go test 原始输出 ----'; cat "$LOG"; } >> "$ARTIFACT"
  emit_tokens "$LOG" >> "$ARTIFACT"

  require_tokens "$ARTIFACT" \
    "GO_BUILD=0" "SERVICE_TEST_EXIT=0" \
    "SHADOW_400=1" "SHADOW_400_UPPER=1" "SHADOW_OTHER_400=0" "SHADOW_422=0" "SHADOW_200=0" \
    "CLIENT_FALLBACK_UNSUPPORTED=1" "CLIENT_FALLBACK_PATH_PENDING=1" "CLIENT_NO_ERROR=1" \
    "CLIENT_OTHER_400_NO_FALLBACK=1" \
    "BASE_LACKS_SHADOW=1" "HEAD_HAS_SHADOW=1"
  finish "$ARTIFACT" "$MODE"
  ;;

r2)
  ARTIFACT="$EDIR/R2-handler-no-leak.txt"
  LOG="$ROOT/tmp/verify-2733-r2.log"
  META="$ROOT/tmp/verify-2733-r2.meta"
  : > "$LOG"; : > "$META"
  provenance_header "$ARTIFACT"

  ( cd backend && run_heavy go test ./handlers \
      -run 'TestIAMOrphan2733' -count=1 -v ) >> "$LOG" 2>&1
  HANDLER_RC=$?
  echo "HANDLER_TEST_EXIT=$HANDLER_RC" >> "$META"

  cat "$META" >> "$ARTIFACT"
  { echo '# ---- go test 原始输出 ----'; cat "$LOG"; } >> "$ARTIFACT"
  emit_tokens "$LOG" >> "$ARTIFACT"

  require_tokens "$ARTIFACT" \
    "HANDLER_TEST_EXIT=0" \
    "SHADOW_FALLBACK_HTTP=200" "FALLBACK_FLAG=1" "ENDPOINT_PENDING=1" \
    "LIST_NO_UPSTREAM_LEAK=1" "LIST_MESSAGE_CHINESE=1" \
    "PURGE_NO_UPSTREAM_LEAK=1" "LOG_HAS_UPSTREAM=1"
  finish "$ARTIFACT" "$MODE"
  ;;

r3)
  ARTIFACT="$EDIR/R3-pc-wiring.txt"
  LOG="$ROOT/tmp/verify-2733-r3.log"
  : > "$LOG"
  provenance_header "$ARTIFACT"

  NODE_VERSION="$(node -v 2>/dev/null || echo missing)"
  echo "NODE_VERSION=$NODE_VERSION" >> "$LOG"
  case "$NODE_VERSION" in
    v22.*) ;;
    *)
      echo "RISK:no-node-v22（需要 nvm v22.*；当前 $NODE_VERSION）" >> "$LOG"
      echo "PC_WIRING_TEST_EXIT=78" >> "$LOG"
      cat "$LOG" >> "$ARTIFACT"
      fail "RISK:no-node-v22"
      finish "$ARTIFACT" "$MODE"
      ;;
  esac

  node --test frontend-pc/tests/orphanFallbackWiring-2733.test.mjs >> "$LOG" 2>&1
  WIRING_RC=$?
  echo "PC_WIRING_TEST_EXIT=$WIRING_RC" >> "$LOG"

  cat "$LOG" >> "$ARTIFACT"
  emit_tokens "$LOG" >> "$ARTIFACT"

  require_tokens "$ARTIFACT" \
    "PC_WIRING_TEST_EXIT=0" \
    "FLAG_MAPPING_STRICT=1" "ALERT_GATE_PRESENT=1" "ALERT_TEXT_CAPABILITY=1" "NAIVE_INJECT_RED=1"
  finish "$ARTIFACT" "$MODE"
  ;;

r4)
  ARTIFACT="$EDIR/R4-docs.txt"
  LOG="$ROOT/tmp/verify-2733-r4.log"
  : > "$LOG"
  provenance_header "$ARTIFACT"

  API_DOC="docs/spec/api/api.md"
  IAM_NOTES="docs/topics/iam/iam-notes.md"

  # 四种触发形态齐全（404/405/400 invalid user id/协议缺字段）。
  if grep -Fq 'invalid user id' "$API_DOC" \
     && grep -Fq '被 `GET /users/:id` 抢占' "$API_DOC" \
     && grep -Fq '`404`' "$API_DOC" \
     && grep -Fq '`405`' "$API_DOC" \
     && grep -Fq '响应缺 `users` 字段' "$API_DOC"; then
    echo "API_SHADOW_TRIGGER=1" >> "$LOG"
  else
    echo "API_SHADOW_TRIGGER=0" >> "$LOG"
  fi

  # 50200 = 瞬时固定中文；不再写「message 为失败原因」。
  if grep -Fq '`50200`：**瞬时失败**' "$API_DOC" \
     && grep -Fq '身份服务暂时不可用，请稍后重试' "$API_DOC" \
     && grep -Fq '不含上游原文/上游 JSON' "$API_DOC"; then
    echo "API_50200_FIXED_COPY=1" >> "$LOG"
  else
    echo "API_50200_FIXED_COPY=0" >> "$LOG"
  fi
  if grep -Fq '`message` 为该次调用失败原因' "$API_DOC"; then
    echo "API_OLD_COPY_GONE=0" >> "$LOG"
  else
    echo "API_OLD_COPY_GONE=1" >> "$LOG"
  fi

  # 50015 = 持久配置固定中文。
  if grep -Fq '`50015`：**持久配置失败**' "$API_DOC" \
     && grep -Fq '身份服务配置异常，请联系平台管理员处理' "$API_DOC"; then
    echo "API_50015_PERSISTENT=1" >> "$LOG"
  else
    echo "API_50015_PERSISTENT=0" >> "$LOG"
  fi

  # iam-notes 同步抢占形态、唯一判据与 2026-11-30 留痕。
  if grep -Fq 'invalid user id' "$IAM_NOTES" \
     && grep -Fq 'IAMEndpointShadowed' "$IAM_NOTES" \
     && grep -Fq '2026-11-30 预生产实测' "$IAM_NOTES"; then
    echo "IAM_NOTES_SHADOW=1" >> "$LOG"
  else
    echo "IAM_NOTES_SHADOW=0" >> "$LOG"
  fi

  cat "$LOG" >> "$ARTIFACT"
  require_tokens "$ARTIFACT" \
    "API_SHADOW_TRIGGER=1" "API_50200_FIXED_COPY=1" "API_OLD_COPY_GONE=1" \
    "API_50015_PERSISTENT=1" "IAM_NOTES_SHADOW=1"
  echo "DOCS_EXIT=$RC" >> "$ARTIFACT"
  finish "$ARTIFACT" "$MODE"
  ;;
esac
