#!/usr/bin/env bash
# wait-confirm-daemon.sh — waitForConfirm 堆积 → 自动发布 + 批量放行 (#accepted)
#
# 触发条件（满足任一）：
#   1) open 的 `status:waitForConfirm` 数量 > WAIT_CONFIRM_MIN_COUNT（默认 5）；
#   2) 最早一条的 updatedAt 距今 >= WAIT_CONFIRM_MAX_WAIT_MIN 分钟（默认 10）。
#
# 触发后（--apply）：
#   - 若 origin/develop 领先 origin/main，或预生产 build != origin/main：
#       合并 develop → main → bump VERSION(patch) → push → make release（预生产）
#   - 若本版改动触及 frontend-mobile/src：make weapp-build-pre + weapp-upload-dev
#   - 部署确认（/api/config build == 新 main）后，调用标准放行命令：
#       ~/.config/opencode/scripts/ready-for-confirm.sh --repo <repo> --apply --reason ...
#     （即 /readyForConfirm 的实现；它只做 status:waitForConfirm → status:readyForConfirm）
#
# 用法：
#   scripts/wait-confirm-daemon.sh            # dry-run（默认，不写任何东西）
#   scripts/wait-confirm-daemon.sh --apply    # 实际执行
#   scripts/wait-confirm-daemon.sh --force    # 忽略冷却时间
#
# 关键 env（测试/运维可覆盖）：
#   WAIT_CONFIRM_STATE_DIR     状态与日志目录（默认 ~/.local/state/opencode/wait-confirm）
#   WAIT_CONFIRM_MIN_COUNT     数量阈值（默认 5）
#   WAIT_CONFIRM_MAX_WAIT_MIN  最早等待阈值分钟（默认 10）
#   WAIT_CONFIRM_COOLDOWN_MIN  两次发布最小间隔分钟（默认 20）
#   WAIT_CONFIRM_QUIET_WINDOWS 高峰静默窗口（默认 09:00-12:00,14:00-18:00）
#   WAIT_CONFIRM_QUIET_TZ      静默时区（默认 Asia/Shanghai）
#   WAIT_CONFIRM_IGNORE_QUIET  1=忽略静默（默认 0，遵循 Peak-Hour Silence Policy）
#   WAIT_CONFIRM_RELEASE_CMD   构建命令（默认 make release，测试注入）
#   WAIT_CONFIRM_WEAPP=0       1=总是构建 weapp；0=按 frontend-mobile/src 变化自动判断
#   READY_BIN                  放行脚本（默认 ~/.config/opencode/scripts/ready-for-confirm.sh）
#   GH_BIN                     默认 gh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 2

MODE="dry-run"
FORCE=0
for arg in "$@"; do
  case "$arg" in
    --apply) MODE="apply" ;;
    --dry-run) MODE="dry-run" ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR: unknown arg: $arg" >&2; exit 2 ;;
  esac
done

GH_BIN="${GH_BIN:-gh}"
READY_BIN="${READY_BIN:-$HOME/.config/opencode/scripts/ready-for-confirm.sh}"
STATE_DIR="${WAIT_CONFIRM_STATE_DIR:-$HOME/.local/state/opencode/wait-confirm}"
MIN_COUNT="${WAIT_CONFIRM_MIN_COUNT:-5}"
MAX_WAIT_MIN="${WAIT_CONFIRM_MAX_WAIT_MIN:-10}"
COOLDOWN_MIN="${WAIT_CONFIRM_COOLDOWN_MIN:-20}"
QUIET_WINDOWS="${WAIT_CONFIRM_QUIET_WINDOWS:-09:00-12:00,14:00-18:00}"
QUIET_TZ="${WAIT_CONFIRM_QUIET_TZ:-Asia/Shanghai}"
IGNORE_QUIET="${WAIT_CONFIRM_IGNORE_QUIET:-0}"
RELEASE_CMD="${WAIT_CONFIRM_RELEASE_CMD:-make release}"
PREPROD_HOST="${WAIT_CONFIRM_PREPROD_HOST:-cadenza}"
PREPROD_PORT="${WAIT_CONFIRM_PREPROD_PORT:-5563}"
WEAPP_MODE="${WAIT_CONFIRM_WEAPP:-auto}"

mkdir -p "$STATE_DIR" || exit 2
LOG="$STATE_DIR/daemon.log"
STATE="$STATE_DIR/state.json"

log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$LOG" >&2; }
die() { log "ABORT: $*"; exit 2; }

# 单飞：同一时刻只允许一个实例
exec 9>"$STATE_DIR/lock" || die "cannot open lock"
flock -n 9 || { log "SKIP:locked"; exit 0; }

# 高峰静默（Peak-Hour Silence Policy）：默认遵循，可用 env 显式覆盖
if [ "$IGNORE_QUIET" != "1" ]; then
  now_hm="$(TZ="$QUIET_TZ" date +%H:%M)"
  dow="$(TZ="$QUIET_TZ" date +%u)"
  if [ "$dow" -le 5 ]; then
    IFS=',' read -r -a windows <<<"$QUIET_WINDOWS"
    for w in "${windows[@]:-}"; do
      [ -n "$w" ] || continue
      start="${w%%-*}"; end="${w##*-}"
      if [[ "$now_hm" > "$start" || "$now_hm" == "$start" ]] && [[ "$now_hm" < "$end" ]]; then
        log "SKIP:quiet now=$now_hm ($QUIET_TZ) window=$w"
        exit 0
      fi
    done
  fi
fi

# ---- 1) 采集 waitForConfirm ----
issues_json="$("$GH_BIN" issue list --state open --label status:waitForConfirm --limit 500 \
  --json number,updatedAt,title 2>/dev/null)" || die "gh issue list failed"
count="$(jq 'length' <<<"$issues_json")"
oldest="$(jq -r 'sort_by(.updatedAt) | .[0].updatedAt // empty' <<<"$issues_json")"
age_min=0
if [ -n "$oldest" ]; then
  oldest_epoch="$(date -d "$oldest" +%s 2>/dev/null || echo 0)"
  [ "$oldest_epoch" -gt 0 ] && age_min=$(( ( $(date +%s) - oldest_epoch ) / 60 ))
fi
trigger=0
[ "$count" -gt "$MIN_COUNT" ] && trigger=1
[ "$count" -ge 1 ] && [ "$age_min" -ge "$MAX_WAIT_MIN" ] && trigger=1
# 无等待项且未触发时不写日志，避免每分钟刷屏；有等待项或触发时留痕。
if [ "$trigger" -eq 0 ] && [ "$count" -eq 0 ]; then exit 0; fi
log "count=$count oldest_age_min=$age_min trigger=$trigger mode=$MODE"
[ "$trigger" -eq 1 ] || exit 0

# ---- 2) 冷却 ----
if [ "$FORCE" != "1" ] && [ -f "$STATE" ]; then
  last_epoch="$(jq -r '.released_at_epoch // 0' "$STATE" 2>/dev/null || echo 0)"
  [ "$last_epoch" -gt 0 ] || last_epoch=0
  since=$(( ( $(date +%s) - last_epoch ) / 60 ))
  if [ "$last_epoch" -gt 0 ] && [ "$since" -lt "$COOLDOWN_MIN" ]; then
    log "SKIP:cooldown since=${since}m < ${COOLDOWN_MIN}m"
    exit 0
  fi
fi

# ---- 3) 判断是否需要发布 ----
git fetch origin --prune -q 2>/dev/null || die "git fetch failed"
deployed="$(ssh "$PREPROD_HOST" "curl -s localhost:${PREPROD_PORT}/api/config" 2>/dev/null \
  | jq -r '.data.build // .build // empty' 2>/dev/null)"
main_sha="$(git rev-parse --short origin/main)"
develop_sha="$(git rev-parse --short origin/develop)"
need_release=0
if [ "$deployed" != "$main_sha" ]; then need_release=1; fi
if ! git merge-base --is-ancestor origin/main origin/develop; then need_release=1; fi
log "deployed_build=${deployed:-unknown} origin_main=$main_sha origin_develop=$develop_sha need_release=$need_release"

if [ "$MODE" = "dry-run" ]; then
  "$READY_BIN" --repo "$REPO_ROOT" 2>&1 | sed 's/^/WOULD: /' | tee -a "$LOG" >&2
  log "DRY_RUN: would_release=$need_release"
  exit 0
fi

# ---- 4) 发布（service） ----
released_version=""
released_build=""
stashed=0
if [ "$need_release" -eq 1 ]; then
  dirty="$(git status --porcelain --untracked-files=no)"
  if [ -n "$dirty" ]; then
    # 只容忍证据/临时产物的脏改动；其余一律拒绝自动发布
    if printf '%s\n' "$dirty" | grep -vqE '^.. (docs/evidence/|tmp/)'; then
      die "tracked changes outside docs/evidence|tmp; refuse auto-release: $(printf '%s' "$dirty" | head -3 | tr '\n' ';')"
    fi
    git stash push -q -m "wait-confirm-daemon autostash $(date -u +%FT%TZ)" -- docs/evidence \
      || die "autostash failed"
    stashed=1
    log "autostashed evidence/tmp changes"
  fi
  git rev-parse --abbrev-ref HEAD | grep -qx 'main' || die "not on main branch"
  if ! git merge-base --is-ancestor origin/main origin/develop; then
    git merge --no-ff origin/develop -m "Merge origin/develop into main (auto wait-confirm release)" >/dev/null 2>&1 \
      || die "merge origin/develop failed (conflict?)"
  fi
  old_version="$(tr -d '[:space:]' <VERSION)"
  IFS='.' read -r major minor patch <<<"$old_version"
  new_version="${major}.${minor}.$((patch + 1))"
  printf '%s\n' "$new_version" >VERSION
  git add VERSION
  git commit -q -m "chore(release): bump VERSION to ${new_version}" -m "Model: wait-confirm-daemon" \
    || die "version commit failed"
  git push origin main >/dev/null 2>&1 || die "git push main failed"
  released_version="$new_version"
  log "release: version=$new_version commit=$(git rev-parse --short HEAD)"

  # 构建并部署（本机 /opt/flow 不存在，用覆盖目录）
  TMPDIR="${WAIT_CONFIRM_TMPDIR:-/home/coder/var/tmp}" \
  ${RELEASE_CMD} \
    RELEASE_BUILD="${WAIT_CONFIRM_RELEASE_BUILD:-/home/coder/build/tuneloop-release-$(date +%Y%m%d-%H%M%S)}" \
    RELEASE_DIR="${WAIT_CONFIRM_RELEASE_DIR:-/home/coder/build/releases}" \
    >>"$LOG" 2>&1 || die "release build failed (see $LOG)"
fi

# ---- 5) 部署确认 ----
target_sha="$(git rev-parse --short HEAD)"
if [ "$need_release" -eq 1 ]; then
  ok=0
  for _ in $(seq 1 20); do
    now_build="$(ssh "$PREPROD_HOST" "curl -s localhost:${PREPROD_PORT}/api/config" 2>/dev/null \
      | jq -r '.data.build // .build // empty' 2>/dev/null)"
    if [ "$now_build" = "$target_sha" ]; then ok=1; break; fi
    sleep 3
  done
  [ "$ok" -eq 1 ] || die "deploy not confirmed (want=$target_sha got=${now_build:-unknown})"
  released_build="$target_sha"
  log "deploy confirmed: build=$released_build"
fi

# ---- 6) weapp（改动触及 frontend-mobile/src 时） ----
weapp_archive=""
weapp_needed=0
if [ "$WEAPP_MODE" = "1" ]; then
  weapp_needed=1
elif [ -n "$deployed" ]; then
  base_sha="$deployed"
  if git cat-file -e "${base_sha}^{commit}" 2>/dev/null; then
    if [ -n "$(git diff --name-only "${base_sha}" HEAD -- frontend-mobile/src 2>/dev/null | head -1)" ]; then
      weapp_needed=1
    fi
  fi
fi
if [ "$weapp_needed" -eq 1 ]; then
  log "weapp: build+upload"
  TMPDIR="${WAIT_CONFIRM_TMPDIR:-/home/coder/var/tmp}" make weapp-build-pre >>"$LOG" 2>&1 \
    || die "weapp build failed"
  weapp_archive="$(ls -1d releases/weapp-pre/* 2>/dev/null | sort | tail -1 | xargs -r basename)"
  [ -n "$weapp_archive" ] || die "weapp archive not found"
  make weapp-upload-dev VERSION="$weapp_archive" APP_VERSION=1.0.0-dev \
    DESC="auto wait-confirm release ${released_version:-$target_sha}" >>"$LOG" 2>&1 \
    || die "weapp upload failed"
  log "weapp: uploaded $weapp_archive (set as 体验版 manually)"
fi

if [ "$stashed" = "1" ]; then
  git stash pop -q >>"$LOG" 2>&1 || die "autostash pop failed (stash kept; resolve manually)"
  stashed=0
  log "autostash restored"
fi

# ---- 7) 标准放行 ----
reason="auto wait-confirm daemon: preprod version=${released_version:-$target_sha} build=${released_build:-$target_sha}"
[ -n "$weapp_archive" ] && reason="$reason; weapp=$weapp_archive (体验版需后台手动设置)"
"$READY_BIN" --repo "$REPO_ROOT" --apply --reason "$reason" >>"$LOG" 2>&1 \
  || die "ready-for-confirm failed"
log "ready: done"

# 6.5) 编入测试计划（约定见 docs/ops/testplan-convention.md；幂等）
if [ "${WAIT_CONFIRM_TESTPLAN:-1}" = "1" ]; then
  ATTACH="${WAIT_CONFIRM_TESTPLAN_BIN:-$REPO_ROOT/scripts/testplan_attach.py}"
  if [ -f "$ATTACH" ]; then
    python3 "$ATTACH" --repo "$REPO_ROOT" --apply >>"$LOG" 2>&1 \
      || log "WARN:testplan attach failed (see log); issues stay ungrouped"
  else
    log "WARN:testplan_attach.py missing; skip grouping"
  fi
fi

# ---- 8) 状态 ----
jq -n --argjson at "$(date +%s)" --arg ver "$released_version" --arg build "${released_build:-$target_sha}" \
  --arg weapp "$weapp_archive" --argjson cnt "$count" \
  '{released_at_epoch:$at, version:$ver, build:$build, weapp:$weapp, waiters:$cnt}' >"$STATE"
log "DONE: version=${released_version:-none} build=${released_build:-$target_sha} weapp=${weapp_archive:-none} waiters_before=$count"
