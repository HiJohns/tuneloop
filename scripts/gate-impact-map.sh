#!/usr/bin/env bash
# =============================================================================
# gate-impact-map.sh — 非 Go 改动映射的唯一分类器（#3357 / V3.1 §5，Decision D9）
#
# 为什么需要它：`--scope changed` 之后，改动集里不只有 Go 包。前端、脚本、
# schema/migration、配置模板、消息结构、未知扩展名都不能「默认忽略」——没有映射
# 规则的一律落到 `unresolved` 并升级 L3（fail-closed），不允许静默通过。
#
# 单一实现、双消费：`scripts/verify-request.sh`（生成 decision）与
# `scripts/gate.sh`（校验 / 证据）都调用本脚本，不得各自手写一份分类规则。
#
# Usage:
#   gate-impact-map.sh --path <repo 相对路径> [--path <path>...]
#       → 每行 `<category>\t<action>`
#   gate-impact-map.sh --file <列表文件> [--file <file>...]
#       → 每行 `<path>\t<category>\t<action>`
#   gate-impact-map.sh --categories
#       → 按固定顺序打印 6 个类别（每行一个）
#   gate-impact-map.sh --action <path>
#       → 只打印 action
#
# 类别 / action（D9）:
#   go_package      l1_candidate         可归属 Go 包的 backend/**/*.go
#   high_risk       escalate_l3          migration/SQL/DDL、docs/spec/api、配置模板、
#                                        部署脚本、事件/队列 schema
#   frontend_manual manual_required      前端改动（Step 1 不跑前端门禁）
#   ops_script      smoke_required       仓库脚本 / Makefile
#   docs_only       l0_ok                文档
#   unresolved      escalate_l3_unknown  其余一切（未知扩展名、backend 下非 Go、
#                                        无法归属的 *.go）
#
# Exit: 0 正常；2 用法错误 / 输入不可读 / 空路径。
# =============================================================================
set -uo pipefail

CATEGORIES="go_package high_risk frontend_manual ops_script docs_only unresolved"

usage() { sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; }

# classify <path> → "<category>\t<action>"
classify() {
  local p="$1"
  # 归一：去掉前导 ./，折叠重复斜杠
  while :; do
    case "$p" in
      ./*) p="${p#./}" ;;
      *) break ;;
    esac
  done
  p="${p//\/\///}"

  # 1) 高风险：schema / migration / 协议 / 配置模板 / 部署脚本 / 事件结构
  case "$p" in
    *.sql|*.ddl)
      printf 'high_risk\tescalate_l3\n'; return 0 ;;
    backend/database/migrations/*)
      printf 'high_risk\tescalate_l3\n'; return 0 ;;
    docs/spec/api/*|docs/spec/events/*|docs/spec/protocol/*)
      printf 'high_risk\tescalate_l3\n'; return 0 ;;
    *.env.example|.env.example|*/.env.example)
      printf 'high_risk\tescalate_l3\n'; return 0 ;;
    scripts/cadenza/*|scripts/release*)
      printf 'high_risk\tescalate_l3\n'; return 0 ;;
  esac

  # 2) Go 包（可归属性由调用方的 `go list` 表复核；这里只做路径映射）
  case "$p" in
    backend/*.go)
      printf 'go_package\tl1_candidate\n'; return 0 ;;
  esac

  # 3) backend 下的非 Go 改动：无法映射到包 → unresolved（升级 L3）
  case "$p" in
    backend/*)
      printf 'unresolved\tescalate_l3_unknown\n'; return 0 ;;
  esac

  # 4) 前端（Step 1 不执行前端门禁 → manual_required / not_verified）
  case "$p" in
    frontend-pc/*|frontend-mobile/*)
      printf 'frontend_manual\tmanual_required\n'; return 0 ;;
  esac

  # 5) 仓库脚本 / Makefile / CI
  case "$p" in
    scripts/*|Makefile|Makefile.*|*.mk|.github/*)
      printf 'ops_script\tsmoke_required\n'; return 0 ;;
  esac

  # 6) 文档
  case "$p" in
    docs/*|*.md|*.rst|LICENSE|NOTICE)
      printf 'docs_only\tl0_ok\n'; return 0 ;;
  esac

  # 7) 其余一切：显式 unresolved，绝不静默丢弃
  printf 'unresolved\tescalate_l3_unknown\n'
}

MODE=""
LIST_FILES=()
PATHS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --path) [ $# -ge 2 ] || { echo "ERROR:--path requires a value" >&2; exit 2; }
            PATHS+=("$2"); shift 2 ;;
    --file) [ $# -ge 2 ] || { echo "ERROR:--file requires a value" >&2; exit 2; }
            LIST_FILES+=("$2"); shift 2 ;;
    --action) MODE=action; shift ;;
    --categories) MODE=categories; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ "$MODE" = "categories" ]; then
  for c in $CATEGORIES; do printf '%s\n' "$c"; done
  exit 0
fi

if [ "${#LIST_FILES[@]}" -eq 0 ] && [ "${#PATHS[@]}" -eq 0 ]; then
  echo "ERROR:gate-impact-map requires --path or --file" >&2
  exit 2
fi

for f in ${LIST_FILES[@]+"${LIST_FILES[@]}"}; do
  if [ ! -r "$f" ]; then
    echo "ERROR:input not readable: $f" >&2
    exit 2
  fi
done

if [ "${#PATHS[@]}" -gt 0 ]; then
  for p in "${PATHS[@]}"; do
    [ -n "$p" ] || { echo "ERROR:empty path" >&2; exit 2; }
    if [ "$MODE" = "action" ]; then
      classify "$p" | cut -f2
    else
      classify "$p"
    fi
  done
fi

for f in ${LIST_FILES[@]+"${LIST_FILES[@]}"}; do
  while IFS= read -r line || [ -n "$line" ]; do
    # 容忍 CRLF 与行尾空白
    line="${line%$'\r'}"
    [ -n "$line" ] || continue
    case "$line" in \#*) continue ;; esac
    classify "$line" | awk -v p="$line" -F'\t' '{ printf "%s\t%s\t%s\n", p, $1, $2 }'
  done <"$f"
done

exit 0
