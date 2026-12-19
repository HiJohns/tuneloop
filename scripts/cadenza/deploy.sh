#!/bin/bash
set -euo pipefail

# ---------------------------------------------------------------------------
# Clean up old release packages/snapshots (default: older than 30 days).
# Active symlink targets are never removed (a long-lived production snapshot
# must survive even when older than the retention window).
# ---------------------------------------------------------------------------
cleanup_old_releases() {
    local base="${FLOW_BASE}"
    local days="${RELEASE_RETENTION_DAYS:-30}"
    local keep=""
    local link target name

    for link in /opt/tuneloop/apps/*/* /opt/tuneloop-pre/apps/*/*; do
        [ -L "$link" ] || continue
        target=$(readlink -f "$link" 2>/dev/null) || continue
        case "$target" in
            "$base"/*) keep="${keep} $(echo "$target" | cut -d/ -f4)" ;;
        esac
    done

    local removed=0
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        name=$(basename "$path")
        case " ${keep} " in
            *" ${name} "*) echo "  keep (active): ${name}"; continue ;;
        esac
        rm -rf -- "$path" && removed=$((removed + 1))
    done < <(find "$base" -mindepth 1 -maxdepth 1 -mtime +"$days" \
               \( -name 'tuneloop_*' -o -name 'tuneloop-pre_*' -o -name 'beaconiam_*' -o -name 'unwrap.*' \) 2>/dev/null)

    echo "  cleaned releases older than ${days}d: ${removed} item(s)"
}


# ---------------------------------------------------------------------------
# 运行期目录属主保障（#2105 tmp / #3288 debug / #3635 uploads_private）
# 部署以 root 执行、服务以 deploy 运行：不显式指定 -o/-g 时目录会落 root:root，
# 服务侧 MkdirAll / 写文件被拒并静默丢数据（#2105 人脸视频 / beaconiam#489 确认邮件 /
# #3635 协议模板私有存储 500）。
# 非递归：$TARGET_DIR 下 www/service/database 是指向 release 快照的 symlink，
# `chown -R` 会改到 release 目录属主（禁止）。
# 契约见 docs/ops/cadenza-deploy-runtime-dirs.md。
# ---------------------------------------------------------------------------
ensure_runtime_dirs() { # <target-dir> <service>
    local target="${1:-}" service="${2:-}"
    if [ -z "$target" ] || [ -z "$service" ]; then
        echo "ERROR: ensure_runtime_dirs requires <target-dir> <service>"
        return 1
    fi
    if [ ! -d "$target" ] || [ -L "$target" ]; then
        echo "ERROR: runtime dir target is not a plain directory: $target"
        return 1
    fi
    # #3635：uploads_private 若已是 symlink，fail-closed（不跟随、不做任何写入）
    case "$service" in
        tuneloop|tuneloop-pre)
            if [ -L "$target/uploads_private" ]; then
                echo "ERROR: runtime dir is a symlink: $target/uploads_private"
                return 1
            fi
            ;;
    esac
    # 所有服务（既有 #2105 行为）
    install -d -o deploy -g deploy -m 755 -- "$target/tmp"
    case "$service" in
        tuneloop|tuneloop-pre)
            # #3635：协议模板/实例私有存储缺省目录（#3427），服务以 deploy 运行
            install -d -o deploy -g deploy -m 755 -- "$target/uploads_private"
            ;;
        beaconiam|beaconiam-pre)
            # #3288：应用目录本体 + 邮件调试落盘目录（beaconiam#489）
            install -d -o deploy -g deploy -m 755 -- "$target"
            install -d -o deploy -g deploy -m 755 -- "$target/debug"
            ;;
    esac
    return 0
}


# Deploy a release zip (pre-prod or production)
# Usage: ./deploy.sh <path/to/pkg.zip>
#   OR set SEAFILE_DEPLOY=<download-url>

APPS_BASE="${TUNELOOP_APPS_BASE:-/opt/tuneloop/apps}"
FLOW_BASE="/opt/flow"
UPLOADS_DIR="/opt/uploads"

# 只做运行期目录属主保障（不换版本、不重启服务）：用于既有主机纠偏与本地测试。
# 现场用法：sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop-pre/apps/beaconiam beaconiam
if [ "${1:-}" = "--runtime-dirs-only" ]; then
    TARGET_DIR="${2:-}"
    SERVICE="${3:-}"
    if [ -z "$TARGET_DIR" ] || [ -z "$SERVICE" ]; then
        echo "Usage: $0 --runtime-dirs-only <target-dir> <service>"
        exit 1
    fi
    ensure_runtime_dirs "$TARGET_DIR" "$SERVICE"
    echo "OK: runtime dirs ensured under $TARGET_DIR (service=$SERVICE)"
    exit 0
fi

if [ -n "${1:-}" ]; then
    ZIP_FILE="$1"
elif [ -n "${SEAFILE_DEPLOY:-}" ]; then
    echo "=== Downloading from Seafile ==="
    WRAPPER_ZIP="${FLOW_BASE}/test.zip"
    wget -O "$WRAPPER_ZIP" "$SEAFILE_DEPLOY"
    TMP_DIR=$(mktemp -d -p "$FLOW_BASE" unwrap.XXXXXX)
    unzip -o "$WRAPPER_ZIP" -d "$TMP_DIR"
    ZIP_FILE=$(find "$TMP_DIR" -maxdepth 1 -name "*.zip" ! -name "test.zip" | head -1)
    if [ -z "$ZIP_FILE" ]; then
        echo "ERROR: No deploy package inside test.zip"
        rm -rf "$TMP_DIR"
        exit 1
    fi
    echo "  Unwrapped: $ZIP_FILE"
else
    echo "Usage: $0 <path/to/pkg.zip>"
    echo "  OR set SEAFILE_DEPLOY=<download-url>"
    exit 1
fi

[ ! -f "$ZIP_FILE" ] && { echo "ERROR: $ZIP_FILE not found"; exit 1; }

PKG_NAME=$(basename "$ZIP_FILE")
TITLE="${PKG_NAME%.zip}"
SERVICE=$(echo "$TITLE" | cut -d_ -f1)

# Auto-detect environment:
# - tuneloop-pre_*.zip carries its environment in the package name
# - beaconiam_*.zip is dual-environment; TUNELOOP_APPS_BASE decides the apps
#   dir, and the systemd unit MUST follow it: /opt/tuneloop-pre/apps means the
#   unit is beaconiam-pre (fix: never stop/start the production unit)
if echo "$SERVICE" | grep -q "pre$"; then
    APPS_BASE="/opt/tuneloop-pre/apps"
else
    APPS_BASE="${TUNELOOP_APPS_BASE:-$APPS_BASE}"
fi
case "$APPS_BASE" in
    *"-pre"*)
        if [[ "$SERVICE" != *-pre ]]; then
            SYSTEMD_UNIT="${SERVICE}-pre"
        else
            SYSTEMD_UNIT="$SERVICE"
        fi
        ;;
    *)
        SYSTEMD_UNIT="$SERVICE"
        ;;
esac
TARGET_DIR="$APPS_BASE/$SERVICE"

if [ ! -d "$TARGET_DIR" ]; then
    echo "ERROR: target directory $TARGET_DIR does not exist"
    exit 1
fi

EXTRACT_DIR="$FLOW_BASE/$TITLE"

echo "=========================================="
echo "Deploying: $SERVICE ($PKG_NAME)"
echo "  apps dir : $TARGET_DIR"
echo "  systemd  : $SYSTEMD_UNIT"
echo "=========================================="

rm -rf "$EXTRACT_DIR"
mkdir -p "$EXTRACT_DIR"
unzip -o "$ZIP_FILE" -d "$EXTRACT_DIR"

CONTENT_DIR="$EXTRACT_DIR/$SERVICE"
if [ ! -d "$CONTENT_DIR" ]; then
    CONTENT_DIR=$(find "$EXTRACT_DIR" -maxdepth 1 -type d ! -name . | head -1)
    echo "  Auto-detected content dir: $(basename "$CONTENT_DIR")"
fi
echo "  Content: $CONTENT_DIR"

echo "Stopping $SYSTEMD_UNIT..."
sudo systemctl stop "$SYSTEMD_UNIT" 2>/dev/null || true
sleep 1

echo "Updating symlinks..."
for comp in www mobile service database; do
    if [ -d "$CONTENT_DIR/$comp" ]; then
        rm -f "$TARGET_DIR/$comp"
        ln -sf "$CONTENT_DIR/$comp" "$TARGET_DIR/$comp"
        echo "  $comp -> $(readlink "$TARGET_DIR/$comp")"
    fi
done

case "$SERVICE" in
    tuneloop)
        # Production: uploads -> /opt/uploads
        [ -L "$TARGET_DIR/uploads" ] || ln -sf "$UPLOADS_DIR" "$TARGET_DIR/uploads"
        ;;
    tuneloop-pre)
        # Prerelease: dedicated uploads dir, never link to production
        mkdir -p /opt/tuneloop-pre/uploads/media
        chown -R deploy:deploy /opt/tuneloop-pre/uploads
        [ -L "$TARGET_DIR/uploads" ] && rm -f "$TARGET_DIR/uploads"
        ln -sf /opt/tuneloop-pre/uploads "$TARGET_DIR/uploads"
        ;;
    *)
        echo "  WARN: unknown service $SERVICE, skipping uploads link"
        ;;
esac

# #2105/#3288: 运行期目录属主保障（tmp 全服务；beaconiam 另加应用目录本体 + debug）
ensure_runtime_dirs "$TARGET_DIR" "$SERVICE"

# #1929: 启动前守卫 —— unit 未配置 StartLimit 时提示热循环风险（仅 WARN，不阻断）
if ! systemctl cat "$SYSTEMD_UNIT" 2>/dev/null | grep -q "StartLimitBurst"; then
    echo "WARN: $SYSTEMD_UNIT 未配置 StartLimitBurst —— 启动失败时可能触发热循环（#1913/#1929）。建议执行："
    echo "      sudo systemctl edit $SYSTEMD_UNIT   # [Unit] StartLimitIntervalSec=300 + [Service] StartLimitBurst=10"
    echo "      然后： sudo systemctl daemon-reload"
fi

echo "Starting $SYSTEMD_UNIT..."
sudo systemctl start "$SYSTEMD_UNIT"
sleep 2

# Verify the service binary was updated (binary name differs per service:
# tuneloop for tuneloop/tuneloop-pre, beaconiam for beaconiam/beaconiam-pre)
if [ -L "$TARGET_DIR/service" ]; then
    BIN_TARGET=$(find -L "$TARGET_DIR/service" -maxdepth 1 -type f -perm -u+x ! -name "*.sh" | head -1)
    echo "  Binary: ${BIN_TARGET:-NOT FOUND}"
    if [ -z "$BIN_TARGET" ] || [ ! -f "$BIN_TARGET" ]; then
        echo "ERROR: binary not found under $TARGET_DIR/service"
        exit 1
    fi
fi

if docker ps --format "{{.Names}}" | grep -q "tuneloop-nginx"; then
    echo "Restarting tuneloop-nginx..."
    docker restart tuneloop-nginx
fi

echo ""
echo "=========================================="
echo "Deploy complete: $SERVICE"
echo "=========================================="

# Prune old releases/snapshots (keeps active symlink targets).
cleanup_old_releases