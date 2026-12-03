#!/usr/bin/env bash
# fixtures/gtg-synthetic-executor.sh — 生成 4 个合成证据执行器（#2918 R2）。
#
# 用法：bash scripts/fixtures/gtg-synthetic-executor.sh <output-dir>
#
# 生成（每个都 source 共享守卫后调用真实 middleware 包测试）：
#   real.sh   真选择器（^TestAuditRouteTransferOwnership_2546$）→ 期望 exit 0
#   dead.sh   死选择器（^TestNoSuchGuardFixture_9999$）          → 期望守卫判 FAIL
#   full.sh   无选择器全包（go test ./middleware）               → 期望 exit 0
#   smoke.sh  编译冒烟（-run '^$'）                              → 期望 exempt、exit 0
#
# 生成的文件只写 <output-dir>（调用方通常给 tmp/），不会进入仓库。
set -uo pipefail

OUT="${1:-}"
if [ -z "$OUT" ]; then
  echo "usage: $0 <output-dir>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "$OUT" || exit 2

write_caller() { # <name> <test-args>
  local name="$1" args="$2"
  {
    printf '#!/usr/bin/env bash\n'
    printf '# 合成证据执行器（#2918 R2）：接线前的调用形态与真实执行器一致。\n'
    printf 'set -uo pipefail\n'
    printf 'REPO_ROOT=%q\n' "$ROOT"
    printf '. "$REPO_ROOT/scripts/go-test-guard.sh"\n'
    printf '( cd "$REPO_ROOT/backend" && go test ./middleware %s )\n' "$args"
  } > "$OUT/$name.sh"
  chmod +x "$OUT/$name.sh"
}

write_caller real "-run '^TestAuditRouteTransferOwnership_2546\$' -count=1 -v"
write_caller dead "-run '^TestNoSuchGuardFixture_9999\$' -count=1 -v"
write_caller full "-count=1"
write_caller smoke "-run '^\$' -count=1"

echo "GENERATED_DIR=$OUT"
echo "GENERATED=real.sh,dead.sh,full.sh,smoke.sh"
