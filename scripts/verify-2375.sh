#!/usr/bin/env bash
# #2375 Rev.3：角色分配/变更 + 非阻断告警 + 角色列。
# 用法：bash scripts/verify-2375.sh <r1-role-errors|r2-role-update|r3-forbidden|r4-list-role|r5-pending|r6-iam-params|r7-role-column>
set -uo pipefail
MODE="${1:-}"
case "$MODE" in
  r1-role-errors) FILE="R1-role-errors.txt"; TEST='^TestCreateUserRoleErrors_2375$' ;;
  r2-role-update) FILE="R2-role-update.txt"; TEST='^TestUpdateUserRole_2375$' ;;
  r3-forbidden) FILE="R3-forbidden.txt"; TEST='^TestUpdateUserRoleForbidden_2375$' ;;
  r4-list-role) FILE="R4-list-role.txt"; TEST="" ;;
  r5-pending) FILE="R5-update-pending.txt"; TEST='^TestUpdateUserUnknownStatusKeepsRoleErrors_2375$' ;;
  r6-iam-params) FILE="R6-iam-mapping.txt"; TEST='^TestUpdateUserRoleIAMPayload_2375$' ;;
  r7-role-column) FILE="R7-role-column.md"; TEST="" ;;
  *) echo "usage: $0 <r1-role-errors|r2-role-update|r3-forbidden|r4-list-role|r5-pending|r6-iam-params|r7-role-column>" >&2; exit 2 ;;
esac
REPO_ROOT="$(git rev-parse --show-toplevel)"; cd "$REPO_ROOT"
# #2852 Rev.2 / D8：产物目录可覆盖，回归与重跑不得改写其它 Issue 已提交的产物。
EVID="${VERIFY_2375_EVID_DIR:-$REPO_ROOT/docs/evidence/2375}"
ART="$EVID/$FILE"
# #2852：零用例守卫（选择器零匹配时 go test 仍 exit 0 → 必须显式判失败）。
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/go-test-guard.sh
. "$SCRIPT_DIR/go-test-guard.sh"
export PATH="/usr/local/go/bin:${PATH}"
export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO_ROOT/tmp/gocache}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_verify2375}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
mkdir -p "$TMPDIR" "$GOCACHE" "$EVID"
BUILD="1.0.$(git rev-parse --short HEAD)"; COMMIT="$(git rev-parse HEAD)"; DIRTY=false
# #2852 Rev.2 / D10：只排除本次产物目录与 tmp/（不排除整棵 docs/evidence），
# 否则跨 Issue 改写历史产物在 provenance 上不可见。
EVID_REL="$(realpath --relative-to="$REPO_ROOT" "$EVID" 2>/dev/null || printf '%s' "$EVID")"
# 调用方（如 verify-2852.sh）可用 EVID_EXTRA_EXCLUDE=<a:b> 声明「同一次证据运行的其它产物目录」，
# 仍然只排除产物目录（不排除整棵 docs/evidence），跨 Issue 改写照样可见。
EXCL=(":(exclude)$EVID_REL" ":(exclude)tmp")
if [ -n "${EVID_EXTRA_EXCLUDE:-}" ]; then
  IFS=':' read -r -a _extra <<< "$EVID_EXTRA_EXCLUDE"
  for _e in "${_extra[@]}"; do [ -n "$_e" ] && EXCL+=(":(exclude)$_e"); done
fi
if [ -n "$(git status --porcelain --untracked-files=no -- . "${EXCL[@]}" || true)" ]; then DIRTY=true; fi

if [ "$MODE" = "r7-role-column" ]; then
  f="$ART"
  if grep -q 'executor: user' "$f" && grep -q 'RESULT: PASS' "$f"; then echo "MANUAL_OK: $f"; exit 0; fi
  echo "MANUAL_PENDING: $f（Owner 角色列回执未签）"; exit 1
fi

{
  # #2852 Rev.2：provenance 首行必须与 evidence-artifacts.sh 的判定正则同形（字段间 ` # `）。
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$DIRTY"
  case "$MODE" in
    r1-role-errors|r2-role-update|r3-forbidden|r5-pending|r6-iam-params)
      cd "$REPO_ROOT/backend"
      go test ./handlers/ -run "$TEST" -count=1 -v
      ;;
    r4-list-role)
      cd "$REPO_ROOT/frontend-pc"
      npm run build
      ;;
  esac
} 2>&1 | tee "$ART"
rc="${PIPESTATUS[0]}"
# #2852：证据只有在「真的执行了用例」时才算数；零用例一律 FAIL（不改 go test 的退出码语义）。
case "$MODE" in
  r1-role-errors|r2-role-update|r3-forbidden|r5-pending|r6-iam-params)
    if ! gtg_require_ran "$ART" "2375-$MODE" >> "$ART"; then
      echo 'RESULT: FAIL' >> "$ART"
      exit 1
    fi
    ;;
esac
exit "$rc"
