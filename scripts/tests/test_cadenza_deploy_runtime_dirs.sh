#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_cadenza_deploy_runtime_dirs.sh — #3288 behavior regression
#
# 在生产入口 `scripts/cadenza/deploy.sh` 上验证运行期目录属主保障：
#   * beaconiam / beaconiam-pre → `$TARGET_DIR` 本体 + `tmp` + `debug`，全部 755
#   * tuneloop / tuneloop-pre → `tmp` + `uploads_private`，全部 755（不建 debug）
#   * 目标是缺失目录 / symlink / 缺参 → exit 1（不静默创建、不跟随 symlink）
#   * `uploads_private` 是 symlink → exit 1 且零写入（#3635）
#   * 连跑幂等；路径含空格安全
#
# 用法：bash scripts/tests/test_cadenza_deploy_runtime_dirs.sh
#
# fixture 完全落在仓库 `tmp/`（gitignored），不需要 root：PATH 前置一个 `install`
# shim，它先把原始参数（含 `-o deploy -g deploy`）记到 `install-calls.log`，再把
# `-o/-g` 的取值替换成当前用户/组后 `exec /usr/bin/install`。因此断言能看到
# “脚本确实显式指定了 deploy”这一事实，同时沙箱内可以真实建目录。
#
# 输出契约：每个断言打印 `#3288 <TOKEN>=<int>`，脚本末行 `RESULT: PASS|FAIL`。
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3288
DEPLOY="scripts/cadenza/deploy.sh"

[ -f "$DEPLOY" ] || { echo "ERROR: missing $DEPLOY" >&2; exit 2; }

TMP="$(mktemp -d "$REPO/tmp/deploy-runtime-dirs-$ISSUE.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

SELF_USER="$(id -un)"
SELF_GROUP="$(id -gn)"

FAILED=0
fail() { FAILED=1; printf 'FAIL: %s\n' "$*"; }
tok() { printf '#3288 %s=%s\n' "$1" "$2"; }

# expect <token> <expected> <actual>
expect() {
  local name="$1" wanted="$2" actual="$3"
  if [ "$wanted" = "$actual" ]; then
    tok "$name" "$actual"
  else
    tok "$name" FAIL
    fail "$name expected=$wanted actual=$actual"
  fi
}

owner_of() { stat -c '%U:%G' "$1" 2>/dev/null || echo "MISSING"; }
mode_of() { stat -c '%a' "$1" 2>/dev/null || echo "MISSING"; }

# ---------------------------------------------------------------------------
# install shim: record raw argv, then run the real install as the current user
# ---------------------------------------------------------------------------
SHIM_DIR="$TMP/shim"
mkdir -p "$SHIM_DIR" || exit 2
cat > "$SHIM_DIR/install" <<'SHIM'
#!/usr/bin/env bash
# #3288 test shim: log the original argv, then swap -o/-g to the sandbox user.
set -uo pipefail
: "${FIXTURE_STATE:?FIXTURE_STATE not set}"
printf '%s\n' "$*" >> "$FIXTURE_STATE/install-calls.log"
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -o|--owner) args+=("$1" "$(id -un)"); shift 2 ;;
    -g|--group) args+=("$1" "$(id -gn)"); shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
exec /usr/bin/install "${args[@]}"
SHIM
chmod +x "$SHIM_DIR/install" || exit 2

# run_deploy <state-dir> <log> <args...> → exit code
run_deploy() {
  local state="$1" log="$2"
  shift 2
  FIXTURE_STATE="$state" PATH="$SHIM_DIR:$PATH" \
    bash "$DEPLOY" "$@" > "$log" 2>&1
}

calls_of() { # <state-dir> → call count
  local f="$1/install-calls.log"
  if [ -f "$f" ]; then wc -l < "$f" | tr -d ' '; else echo 0; fi
}

all_calls_use_deploy() { # <state-dir> → 1/0
  local f="$1/install-calls.log"
  [ -f "$f" ] || { echo 0; return; }
  if [ ! -s "$f" ]; then echo 0; return; fi
  local line
  while IFS= read -r line; do
    case "$line" in
      *"-o deploy"*"-g deploy"*) ;;
      *) echo 0; return ;;
    esac
  done < "$f"
  echo 1
}

# fixture: <dir> [service] → apps/<service> + release snapshot + service symlink
make_tree() { # <root> [service]
  local root="$1" service="${2:-beaconiam}"
  mkdir -p "$root/apps/$service" "$root/flow/rel/$service/service" || return 1
  chmod 755 "$root/apps/$service" || return 1
  printf '#!/bin/sh\ntrue\n' > "$root/flow/rel/$service/service/$service" || return 1
  chmod 755 "$root/flow/rel/$service/service/$service" || return 1
  ln -sfn "$root/flow/rel/$service/service" "$root/apps/$service/service" || return 1
  return 0
}

# ---------------------------------------------------------------------------
# s1 — beaconiam 正常路径（生产入口 --runtime-dirs-only）
# ---------------------------------------------------------------------------
s1() {
  local root="$TMP/s1" state="$TMP/s1-state" log="$TMP/s1.log"
  mkdir -p "$state" || return 2
  make_tree "$root" || { fail "s1 fixture build failed"; return 2; }

  local link_before release_before link_after release_after rc
  link_before="$(readlink "$root/apps/beaconiam/service")"
  release_before="$(owner_of "$root/flow/rel/beaconiam") $(mode_of "$root/flow/rel/beaconiam")"

  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/beaconiam" beaconiam
  rc=$?

  link_after="$(readlink "$root/apps/beaconiam/service" 2>/dev/null || echo GONE)"
  release_after="$(owner_of "$root/flow/rel/beaconiam") $(mode_of "$root/flow/rel/beaconiam")"

  expect S1_RC 0 "$rc"
  expect S1_INSTALL_CALLS 3 "$(calls_of "$state")"
  expect S1_OWNER_ALL 1 "$(all_calls_use_deploy "$state")"
  expect S1_TARGET_MODE 755 "$(mode_of "$root/apps/beaconiam")"
  expect S1_TMP_MODE 755 "$(mode_of "$root/apps/beaconiam/tmp")"
  expect S1_DEBUG_MODE 755 "$(mode_of "$root/apps/beaconiam/debug")"
  expect S1_UPLOADS_PRIVATE_DIRS 0 "$(find "$root/apps/beaconiam" -maxdepth 1 -type d -name uploads_private 2>/dev/null | wc -l | tr -d ' ')"
  if [ "$(owner_of "$root/apps/beaconiam")" = "$SELF_USER:$SELF_GROUP" ]; then
    expect S1_TARGET_OWNER_OK 1 1
  else
    expect S1_TARGET_OWNER_OK 1 0
  fi
  if [ "$link_after" = "$link_before" ]; then
    expect S1_SYMLINK_INTACT 1 1
  else
    expect S1_SYMLINK_INTACT 1 0
  fi
  if [ "$release_after" = "$release_before" ]; then
    expect S1_RELEASE_UNCHANGED 1 1
  else
    expect S1_RELEASE_UNCHANGED 1 0
  fi
  # 负例前置：shim 记录里必须能看到字面量 deploy（否则“属主保障”是假的）
  if grep -q -- '-o deploy' "$state/install-calls.log" 2>/dev/null; then
    expect S1_DEPLOY_LITERAL_LOGGED 1 1
  else
    expect S1_DEPLOY_LITERAL_LOGGED 1 0
  fi
}

# ---------------------------------------------------------------------------
# s2 — service=tuneloop：建 tmp + uploads_private，不建 debug（#3635）
# ---------------------------------------------------------------------------
s2() {
  local root="$TMP/s2" state="$TMP/s2-state" log="$TMP/s2.log"
  mkdir -p "$state" || return 2
  make_tree "$root" || { fail "s2 fixture build failed"; return 2; }

  local rc debug_total
  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/beaconiam" tuneloop
  rc=$?
  debug_total="$(find "$root" -type d -name debug 2>/dev/null | wc -l | tr -d ' ')"

  expect S2_RC 0 "$rc"
  expect S2_INSTALL_CALLS 2 "$(calls_of "$state")"
  expect S2_TMP_MODE 755 "$(mode_of "$root/apps/beaconiam/tmp")"
  expect S2_UPLOADS_PRIVATE_MODE 755 "$(mode_of "$root/apps/beaconiam/uploads_private")"
  expect S2_OWNER_ALL 1 "$(all_calls_use_deploy "$state")"
  expect S2_DEBUG_DIRS 0 "$debug_total"
}

# ---------------------------------------------------------------------------
# s3 — 目标目录缺失：exit 1 且不静默创建
# ---------------------------------------------------------------------------
s3() {
  local root="$TMP/s3" state="$TMP/s3-state" log="$TMP/s3.log"
  local missing="$root/apps/beaconiam"
  mkdir -p "$state" || return 2
  mkdir -p "$root/apps" || return 2

  local rc created
  run_deploy "$state" "$log" --runtime-dirs-only "$missing" beaconiam
  rc=$?
  [ -d "$missing" ] && created=1 || created=0

  expect S3_RC 1 "$rc"
  expect S3_CREATED 0 "$created"
  expect S3_INSTALL_CALLS 0 "$(calls_of "$state")"
}

# ---------------------------------------------------------------------------
# s4 — 目标是 symlink：exit 1，且不得跟随修改 release 目录
# ---------------------------------------------------------------------------
s4() {
  local root="$TMP/s4" state="$TMP/s4-state" log="$TMP/s4.log"
  mkdir -p "$state" || return 2
  mkdir -p "$root/apps" "$root/flow/real/beaconiam" || return 2
  chmod 750 "$root/flow/real/beaconiam" || return 2
  ln -sfn "$root/flow/real/beaconiam" "$root/apps/beaconiam" || return 2

  local before after rc still depends
  before="$(owner_of "$root/flow/real/beaconiam") $(mode_of "$root/flow/real/beaconiam")"

  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/beaconiam" beaconiam
  rc=$?

  after="$(owner_of "$root/flow/real/beaconiam") $(mode_of "$root/flow/real/beaconiam")"
  [ -L "$root/apps/beaconiam" ] && still=1 || still=0
  [ -e "$root/flow/real/beaconiam/debug" ] && depends=1 || depends=0

  expect S4_RC 1 "$rc"
  expect S4_RELEASE_UNCHANGED "$([ "$before" = "$after" ] && echo 1 || echo 0)" 1
  expect S4_LINK_STILL_SYMLINK 1 "$still"
  expect S4_RELEASE_DEBUG_CREATED 0 "$depends"
  expect S4_INSTALL_CALLS 0 "$(calls_of "$state")"
}

# ---------------------------------------------------------------------------
# s5 — 幂等（root 重部署语义）：连跑两次仍 exit 0、仍显式 deploy、模式不变
# ---------------------------------------------------------------------------
s5() {
  local root="$TMP/s5" state="$TMP/s5-state"
  mkdir -p "$state" || return 2
  make_tree "$root" || { fail "s5 fixture build failed"; return 2; }

  local rc1 rc2
  run_deploy "$state" "$TMP/s5-1.log" --runtime-dirs-only "$root/apps/beaconiam" beaconiam
  rc1=$?
  run_deploy "$state" "$TMP/s5-2.log" --runtime-dirs-only "$root/apps/beaconiam" beaconiam
  rc2=$?

  expect S5_RC1 0 "$rc1"
  expect S5_RC2 0 "$rc2"
  expect S5_INSTALL_CALLS 6 "$(calls_of "$state")"
  expect S5_OWNER_ALL 1 "$(all_calls_use_deploy "$state")"
  expect S5_TMP_MODE 755 "$(mode_of "$root/apps/beaconiam/tmp")"
  expect S5_DEBUG_MODE 755 "$(mode_of "$root/apps/beaconiam/debug")"
}

# ---------------------------------------------------------------------------
# s6 — 路径含空格：exit 0（`--` + 引号）
# ---------------------------------------------------------------------------
s6() {
  local root="$TMP/s6 with space" state="$TMP/s6-state" log="$TMP/s6.log"
  mkdir -p "$state" || return 2
  make_tree "$root" || { fail "s6 fixture build failed"; return 2; }

  local rc
  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/beaconiam" beaconiam
  rc=$?

  expect S6_RC 0 "$rc"
  expect S6_TMP_MODE 755 "$(mode_of "$root/apps/beaconiam/tmp")"
  expect S6_DEBUG_MODE 755 "$(mode_of "$root/apps/beaconiam/debug")"
}

# ---------------------------------------------------------------------------
# s7 — 缺参 usage：exit 1（不猜目标）
# ---------------------------------------------------------------------------
s7() {
  local state="$TMP/s7-state"
  mkdir -p "$state" || return 2
  local rc rc_extra
  run_deploy "$state" "$TMP/s7.log" --runtime-dirs-only "$TMP/nothing"
  rc=$?
  run_deploy "$state" "$TMP/s7b.log" --runtime-dirs-only
  rc_extra=$?

  expect S7_USAGE_RC 1 "$rc"
  expect S7_USAGE_NOARGS_RC 1 "$rc_extra"
  expect S7_INSTALL_CALLS 0 "$(calls_of "$state")"
}

# ---------------------------------------------------------------------------
# s8 — service=tuneloop-pre：建 tmp + uploads_private，不建 debug（#3635）
# ---------------------------------------------------------------------------
s8() {
  local root="$TMP/s8" state="$TMP/s8-state" log="$TMP/s8.log"
  mkdir -p "$state" || return 2
  make_tree "$root" tuneloop-pre || { fail "s8 fixture build failed"; return 2; }

  local rc debug_total
  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/tuneloop-pre" tuneloop-pre
  rc=$?
  debug_total="$(find "$root" -type d -name debug 2>/dev/null | wc -l | tr -d ' ')"

  expect S8_RC 0 "$rc"
  expect S8_INSTALL_CALLS 2 "$(calls_of "$state")"
  expect S8_OWNER_ALL 1 "$(all_calls_use_deploy "$state")"
  expect S8_UPLOADS_PRIVATE_MODE 755 "$(mode_of "$root/apps/tuneloop-pre/uploads_private")"
  expect S8_DEBUG_DIRS 0 "$debug_total"
}

# ---------------------------------------------------------------------------
# s9 — 负例：uploads_private 是 symlink → exit 1、零写入、不跟随（#3635）
# ---------------------------------------------------------------------------
s9() {
  local root="$TMP/s9" state="$TMP/s9-state" log="$TMP/s9.log"
  mkdir -p "$state" "$root/apps/tuneloop" "$root/flow" || return 2
  chmod 755 "$root/apps/tuneloop" || return 2
  mkdir -p "$root/flow/secret" || return 2
  chmod 750 "$root/flow/secret" || return 2
  ln -sfn "$root/flow/secret" "$root/apps/tuneloop/uploads_private" || return 2

  local target_before secret_before target_after secret_after rc link_intact target_unchanged secret_unchanged
  target_before="$(owner_of "$root/apps/tuneloop") $(mode_of "$root/apps/tuneloop")"
  secret_before="$(owner_of "$root/flow/secret") $(mode_of "$root/flow/secret")"

  run_deploy "$state" "$log" --runtime-dirs-only "$root/apps/tuneloop" tuneloop
  rc=$?

  target_after="$(owner_of "$root/apps/tuneloop") $(mode_of "$root/apps/tuneloop")"
  secret_after="$(owner_of "$root/flow/secret") $(mode_of "$root/flow/secret")"
  [ -L "$root/apps/tuneloop/uploads_private" ] && link_intact=1 || link_intact=0
  if [ "$target_before" = "$target_after" ] && [ ! -e "$root/apps/tuneloop/tmp" ]; then
    target_unchanged=1
  else
    target_unchanged=0
  fi
  [ "$secret_before" = "$secret_after" ] && secret_unchanged=1 || secret_unchanged=0

  expect S9_RC 1 "$rc"
  expect S9_INSTALL_CALLS 0 "$(calls_of "$state")"
  expect S9_SYMLINK_INTACT 1 "$link_intact"
  expect S9_TARGET_UNCHANGED 1 "$target_unchanged"
  expect S9_LINK_TARGET_UNCHANGED 1 "$secret_unchanged"
}

s1 || true
s2 || true
s3 || true
s4 || true
s5 || true
s6 || true
s7 || true
s8 || true
s9 || true

if [ "$FAILED" = "0" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL"
exit 1
