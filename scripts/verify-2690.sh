#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2690.sh — 证据生成器（#2690 IAM 关系角色写入侧归一；#3257 起口径为 fail-closed）
#
# 用法：bash scripts/verify-2690.sh <r1..r5>
#
#   r1 docs/evidence/2690/R1-normalize-table.txt        ResolveIAMRelationRole 表驱动（4 规范值通过 / 8 非规范值拒绝）
#   r2 docs/evidence/2690/R2-iam-entrypoints.txt        4 个角色写入口 × 8 非规范输入 → 全部拒绝且零 IAM 请求（fail-closed）
#   r3 docs/evidence/2690/R3-handler-reachability.txt   生产入口 PUT /api/sites/:id/members/:uid（role=member）
#   r4 docs/evidence/2690/R4-build-test.txt             go build / vet / 定向测试 / 编译冒烟
#   r5 docs/evidence/2690/R5-write-path-invariant.txt   角色写路径结构不变量（services 唯一收口）
#
# 产物首行 provenance（P14 要求严格三 token，故 `# issue=2690` 落在第二行）：
#   `# build=1.0.<fix短码> # commit=<40位> # dirty=false`
#   第 2 行 `# issue=2690`
#
# 重命令一律经 heavy-run.sh 取 host 锁（AGENTS #2651）。
#
# 复跑（#3265）：默认产物目录是已关闭 Issue 的归档 `docs/evidence/2690/`，
# 复跑会覆盖证据快照。复跑请显式指定临时目录，例如：
#   OUT_DIR=tmp/verify-2690 bash scripts/verify-2690.sh r1
# 断言口径已随 #3257 翻转为 fail-closed（`ResolveIAMRelationRole`），
# 旧口径 `NormalizeIAMRelationRole` 的断言已删除。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ca2832a3cd25357cd509f0976b40a1ab9c185fde"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="ca2832a3cd25357cd509f0976b40a1ab9c185fde"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    echo "usage: $0 <r1..r5>" >&2
    exit 2
    ;;
esac

case ":$PATH:" in
  *":/usr/local/go/bin:"*) ;;
  *) [ -d /usr/local/go/bin ] && PATH="/usr/local/go/bin:$PATH" && export PATH ;;
esac
case ":$PATH:" in
  *":$HOME/bin:"*) ;;
  *) [ -d "$HOME/bin" ] && PATH="$HOME/bin:$PATH" && export PATH ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2690
HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || {
  echo "FATAL: FIX_REF $FIX_SHA is not ancestor of HEAD $HEAD_SHA" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"; mkdir -p "$OUT_DIR"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)${EVIDENCE_DIR}")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

# #2341 一次性 PostgreSQL（handlers 包 TestMain 建模板库）：库在 15433，用户 tuneloop_user。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

# /tmp 是受限 tmpfs：Go 链接大测试二进制会 EDQUOT（"mapping output file failed"）。
# 本机把 Go 临时目录放在 home 侧（与 lib-2341-env.sh 的 TMPDIR 同义，但避开 tmpfs 容量）。
GO_TMP_DIR="${GO_TMP_DIR:-$HOME/.cache/gotmp-$ISSUE}"
mkdir -p "$GO_TMP_DIR" 2>/dev/null || true
export TMPDIR="$GO_TMP_DIR"
export GOTMPDIR="$GO_TMP_DIR"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # file tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
  return 0
}

go_test_2690() { # run-regex out
  local re="$1" out="$2"
  ( cd "$REPO/backend" && heavy go test ./services -run "$re" -count=1 -v -timeout 15m ) > "$out" 2>&1
  return $?
}

go_test_handlers_2690() { # run-regex out
  local re="$1" out="$2"
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$re" -count=1 -v -timeout 20m ) > "$out" 2>&1
  return $?
}

emit() { # mode artifact  (stdout + file)
  local mode="$1" artifact="$2"
  {
    printf '%s\n' "$PROV"
    printf '# issue=%s\n' "$ISSUE"
    cat "$WORK/body.txt"
  } | tee "$OUT_DIR/$artifact"
}

NAME=""
RC=0
: > "$WORK/body.txt"

case "$MODE" in
  r1)
    NAME="R1-normalize-table.txt"
    go_test_2690 'TestResolveIAMRelationRole_2690|TestNormalizeIAMRelationRoleRemoved_2690' "$WORK/r1.log"; TEST_RC=$?
    {
      echo "# services.ResolveIAMRelationRole 表驱动（4 规范值通过 / 8 非规范值 ErrInvalidIAMRelationRole 拒绝）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^RESOLVE2690_[A-Za-z0-9_]*=' "$WORK/r1.log" | sed 's/^[[:space:]]*//' || true
      [ "$TEST_RC" = "0" ] && echo "R1_OK" || echo "R1_FAIL"
    } > "$WORK/body.txt" 2>&1
    grep -q '^R1_OK$' "$WORK/body.txt" || RC=1
    require_tokens "$WORK/body.txt" 'GO_TEST_EXIT=0' \
      'RESOLVE2690_CANONICAL_ACCEPT=4' 'RESOLVE2690_NONCANONICAL_REJECT=8' || RC=1
    ;;
  r2)
    NAME="R2-iam-entrypoints.txt"
    go_test_2690 'TestIAMRoleWriteEntrypoints_2690' "$WORK/r2.log"; TEST_RC=$?
    {
      echo "# IAMClient 4 个角色写入口 × 8 非规范输入 → 全部返回错误且不下发 IAM 请求（fail-closed）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^FLIP2690_[A-Za-z0-9_]*=' "$WORK/r2.log" \
        | sed 's/^[[:space:]]*//' || true
      [ "$TEST_RC" = "0" ] && echo "R2_OK" || echo "R2_FAIL"
    } > "$WORK/body.txt" 2>&1
    grep -q '^R2_OK$' "$WORK/body.txt" || RC=1
    require_tokens "$WORK/body.txt" 'GO_TEST_EXIT=0' 'FLIP2690_REJECTED=32' \
      'FLIP2690_HTTP_CALLS=0' || RC=1
    ;;
  r3)
    NAME="R3-handler-reachability.txt"
    go_test_handlers_2690 'TestSiteMemberRoleNormalizeAtEntry_2690' "$WORK/r3.log"; TEST_RC=$?
    {
      echo "# 生产入口：PUT /api/sites/:id/members/:uid body={role:member} → IAM /role payload=STAFF，本地 site_members.role=member"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^(UPDATE_ROLE_HTTP|IAM_ROLE_PATH_HIT|IAM_ROLE_PAYLOAD|LOCAL_SITE_MEMBER_ROLE)=' "$WORK/r3.log" \
        | sed 's/^[[:space:]]*//' || true
      [ "$TEST_RC" = "0" ] && echo "R3_OK" || echo "R3_FAIL"
    } > "$WORK/body.txt" 2>&1
    grep -q '^R3_OK$' "$WORK/body.txt" || RC=1
    require_tokens "$WORK/body.txt" 'GO_TEST_EXIT=0' 'UPDATE_ROLE_HTTP=200' 'IAM_ROLE_PATH_HIT=1' \
      'IAM_ROLE_PAYLOAD=STAFF' 'LOCAL_SITE_MEMBER_ROLE=member' || RC=1
    ;;
  r4)
    NAME="R4-build-test.txt"
    cat > "$WORK/r4.steps.sh" <<'STEPS'
set +e
cd backend || exit 2
go build ./...                                  ; echo "STEP_BUILD_RC=$?"
go vet ./services                               ; echo "STEP_VET_RC=$?"
go test ./services -run '2690' -count=1 -timeout 15m ; echo "STEP_SERVICES_TEST_RC=$?"
go vet ./...                                    ; echo "STEP_COMPILE_SMOKE_RC=$?"
go test ./handlers -run '2690' -count=1 -timeout 20m ; echo "STEP_HANDLERS_TEST_RC=$?"
exit 0
STEPS
    heavy bash "$WORK/r4.steps.sh" > "$WORK/r4.log" 2>&1
    step_rc() { sed -n "s/^STEP_$1_RC=//p" "$WORK/r4.log" | tail -1; }
    BUILD_EXIT="$(step_rc BUILD)"
    VET_EXIT="$(step_rc VET)"
    SERVICES_EXIT="$(step_rc SERVICES_TEST)"
    SMOKE_EXIT="$(step_rc COMPILE_SMOKE)"
    HANDLERS_EXIT="$(step_rc HANDLERS_TEST)"
    {
      echo "# go build ./... + go vet ./services + go test ./services -run 2690 + go vet ./... + go test ./handlers -run 2690"
      printf 'BUILD_EXIT=%s\n' "${BUILD_EXIT:-missing}"
      printf 'VET_EXIT=%s\n' "${VET_EXIT:-missing}"
      printf 'SERVICES_TEST_EXIT=%s\n' "${SERVICES_EXIT:-missing}"
      printf 'COMPILE_SMOKE_EXIT=%s\n' "${SMOKE_EXIT:-missing}"
      printf 'HANDLERS_TARGETED_EXIT=%s\n' "${HANDLERS_EXIT:-missing}"
      echo "--- test tokens ---"
      grep -E '^(RESOLVE2690_|FLIP2690_|IAM_ROLE_PAYLOAD|LOCAL_SITE_MEMBER_ROLE)=' "$WORK/r4.log" \
        | sed 's/^[[:space:]]*//' || true
      echo "--- diagnostics (non-token lines) ---"
      grep -vE '^STEP_[A-Z_]+_RC=' "$WORK/r4.log" \
        | grep -vE '^(RESOLVE2690_|FLIP2690_|IAM_ROLE_|LOCAL_SITE_MEMBER_ROLE)' \
        | grep -vE '^(=== RUN|--- PASS|--- FAIL|PASS|FAIL|ok )' | grep -v '^$' | tail -20 || true
      if [ "$BUILD_EXIT" = "0" ] && [ "$VET_EXIT" = "0" ] && [ "$SERVICES_EXIT" = "0" ] && \
         [ "$SMOKE_EXIT" = "0" ] && [ "$HANDLERS_EXIT" = "0" ]; then
        echo "R4_OK"
      else
        echo "R4_FAIL"
      fi
    } > "$WORK/body.txt" 2>&1
    require_tokens "$WORK/body.txt" 'BUILD_EXIT=0' 'VET_EXIT=0' 'SERVICES_TEST_EXIT=0' \
      'COMPILE_SMOKE_EXIT=0' 'HANDLERS_TARGETED_EXIT=0' 'R4_OK' || RC=1
    ;;
  r5)
    NAME="R5-write-path-invariant.txt"
    IAM_CLIENT="backend/services/iam_client.go"
    # 4 个「调用方给角色」的写入口（CheckMembership / BindUserToOrg 用字面量 OWNER，
    # UnbindUserFromOrganization* 不带 role，故不计入分母）。
    ENTRYPOINTS_2690=(BindUserToOrganization BindUserToOrganizationWithToken UpdateUserRoleInOrg UpdateUserRoleInOrgWithToken)
    # #3265：`BindUserToOrganizationWithToken` 是 #2788 引入的**委派薄封装**——它不构造
    # role payload，真正写入点是 `...Detailed`。因此判定按「该入口的角色写路径是否解析
    # 关系角色」：函数体直接调用 `ResolveIAMRelationRole(role)`（direct），或仅委派到
    # 已解析的被调方（delegated）。委派目标必须**同时**存在且自身已解析，否则计入 PENDING
    # ——薄封装若改为自行写 payload，这里会立刻判红（不是放宽断言）。
    DECLARED_DELEGATES_2690=(BindUserToOrganizationWithToken:BindUserToOrganizationWithTokenDetailed)
    fn_body() { awk -v f="func (c *IAMClient) $1(" 'index($0, f) > 0 {p=1} p {print} p && /^}/ {exit}' "$IAM_CLIENT"; }
    body_resolves() { grep -Fq 'ResolveIAMRelationRole(role)' <<<"$1"; }
    CLIENT_ROLE_WRITE_PATHS=0
    RESOLVE_AT_ENTRYPOINTS=0
    PENDING=""
    for fn in "${ENTRYPOINTS_2690[@]}"; do
      body="$(fn_body "$fn")"
      if [ -z "$body" ]; then
        PENDING="$PENDING ${fn}(missing)"
        continue
      fi
      CLIENT_ROLE_WRITE_PATHS=$((CLIENT_ROLE_WRITE_PATHS + 1))
      mode="none"
      if body_resolves "$body"; then
        mode="direct"
      else
        for pair in "${DECLARED_DELEGATES_2690[@]}"; do
          src="${pair%%:*}"; dst="${pair#*:}"
          [ "$fn" = "$src" ] || continue
          if grep -Fq "${dst}(" <<<"$body" && body_resolves "$(fn_body "$dst")"; then
            mode="delegated"
          fi
        done
      fi
      if [ "$mode" = "none" ]; then
        PENDING="$PENDING $fn"
      else
        RESOLVE_AT_ENTRYPOINTS=$((RESOLVE_AT_ENTRYPOINTS + 1))
      fi
    done
    HANDLER_RAW_ROLE_WRITE_PATHS="$(git grep -n -E 'users/%s/(bind|role)' -- 'backend/handlers/*.go' ':(exclude)backend/handlers/*_test.go' 2>/dev/null | wc -l | tr -d ' ')"
    {
      echo "# 角色写 HTTP 路径只允许出现在 backend/services/iam_client.go（handler 禁止自建写路径）"
      printf 'CLIENT_ROLE_WRITE_PATHS=%s\n' "$CLIENT_ROLE_WRITE_PATHS"
      printf 'HANDLER_RAW_ROLE_WRITE_PATHS=%s\n' "$HANDLER_RAW_ROLE_WRITE_PATHS"
      printf 'RESOLVE_AT_ENTRYPOINTS=%s\n' "$RESOLVE_AT_ENTRYPOINTS"
      echo "--- entrypoints ---"
      for fn in "${ENTRYPOINTS_2690[@]}"; do
        body="$(fn_body "$fn")"
        mode="none"
        if [ -n "$body" ] && body_resolves "$body"; then
          mode="direct"
        elif [ -n "$body" ]; then
          for pair in "${DECLARED_DELEGATES_2690[@]}"; do
            src="${pair%%:*}"; dst="${pair#*:}"
            [ "$fn" = "$src" ] || continue
            if grep -Fq "${dst}(" <<<"$body" && body_resolves "$(fn_body "$dst")"; then
              mode="delegated"
            fi
          done
        fi
        if [ "$mode" = "none" ]; then
          printf 'ENTRYPOINT %s resolve=0 via=none\n' "$fn"
        else
          printf 'ENTRYPOINT %s resolve=1 via=%s\n' "$fn" "$mode"
        fi
      done
      echo "--- handler role-write path scan (must be empty) ---"
      git grep -n -E 'users/%s/(bind|role)' -- 'backend/handlers/*.go' ':(exclude)backend/handlers/*_test.go' 2>/dev/null || true
      if [ -z "$PENDING" ] && [ "$CLIENT_ROLE_WRITE_PATHS" = "4" ] && \
         [ "$RESOLVE_AT_ENTRYPOINTS" = "4" ] && [ "$HANDLER_RAW_ROLE_WRITE_PATHS" = "0" ]; then
        echo "R5_OK"
      else
        echo "ENTRYPOINT_PENDING:${PENDING:- none}"
        echo "R5_FAIL"
      fi
    } > "$WORK/body.txt" 2>&1
    require_tokens "$WORK/body.txt" 'CLIENT_ROLE_WRITE_PATHS=4' 'HANDLER_RAW_ROLE_WRITE_PATHS=0' \
      'RESOLVE_AT_ENTRYPOINTS=4' 'R5_OK' || RC=1
    ;;
esac

emit "$MODE" "$NAME"
echo
if [ "$RC" = "0" ]; then
  printf '%s_RESULT=PASS artifact=%s\n' "${MODE^^}" "$NAME"
else
  printf '%s_RESULT=FAIL artifact=%s\n' "${MODE^^}" "$NAME"
fi
exit "$RC"
