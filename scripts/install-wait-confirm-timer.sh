#!/usr/bin/env bash
# install-wait-confirm-timer.sh — 安装 waitForConfirm 自动发布守护（cron，每分钟）
#
# 用法：
#   install-wait-confirm-timer.sh [--print|--apply|--uninstall]
#       [--repo DIR] [--interval "* * * * *"]
#
# 默认 --print 只打印将写入的 cron 行；--apply 仅替换带 marker 的那一行。
# 日志：$STATE_DIR/daemon.log（默认 ~/.local/state/opencode/wait-confirm）
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
INTERVAL="* * * * *"
MODE="print"
MARKER="# opencode-wait-confirm-daemon"
STATE_DIR="${WAIT_CONFIRM_STATE_DIR:-$HOME/.local/state/opencode/wait-confirm}"

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --print) MODE="print"; shift ;;
    --apply) MODE="apply"; shift ;;
    --uninstall) MODE="uninstall"; shift ;;
    --repo) REPO="${2:-}"; shift 2 || usage ;;
    --interval) INTERVAL="${2:-}"; shift 2 || usage ;;
    --help|-h) usage ;;
    *) usage ;;
  esac
done

DAEMON="$REPO/scripts/wait-confirm-daemon.sh"
[ -f "$DAEMON" ] || { echo "ERROR:daemon not found: $DAEMON" >&2; exit 2; }
[ -n "$INTERVAL" ] || usage

CRON_PATH="/home/coder/.nvm/versions/node/v22.23.5/bin:/usr/local/go/bin:/usr/local/bin:/usr/bin:/bin"
LINE="$INTERVAL . \$HOME/.local/state/opencode/watchers.env 2>/dev/null; PATH=$CRON_PATH:\$PATH; cd $REPO && WAIT_CONFIRM_STATE_DIR=$STATE_DIR bash scripts/wait-confirm-daemon.sh --apply >> $STATE_DIR/daemon.log 2>&1 $MARKER"

case "$MODE" in
  print)
    echo "$LINE"
    ;;
  apply)
    mkdir -p "$STATE_DIR" || exit 2
    current="$(crontab -l 2>/dev/null || true)"
    filtered="$(printf '%s\n' "$current" | grep -vF "$MARKER" || true)"
    { [ -n "$filtered" ] && printf '%s\n' "$filtered"; printf '%s\n' "$LINE"; } | crontab - \
      || { echo "ERROR:crontab update failed" >&2; exit 1; }
    echo "INSTALLED:$MARKER"
    echo "LOG:$STATE_DIR/daemon.log"
    ;;
  uninstall)
    current="$(crontab -l 2>/dev/null || true)"
    if printf '%s\n' "$current" | grep -qF "$MARKER"; then
      filtered="$(printf '%s\n' "$current" | grep -vF "$MARKER" || true)"
      if [ -n "$filtered" ]; then printf '%s\n' "$filtered" | crontab -; else crontab -r 2>/dev/null || true; fi
      echo "UNINSTALLED:$MARKER"
    else
      echo "NOOP:not-installed"
    fi
    ;;
esac
