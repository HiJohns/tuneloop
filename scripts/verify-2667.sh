#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2667.sh — evidence runner for #2667
#   [Ops-Followup of #2634] 预生产 PC「扫码验收」复验：消除 delivery 的 SN 死端
#   + 无摄像头可执行的确定性复验协议
#
# 用法：bash scripts/verify-2667.sh <r1|r2|r3|r4|selfcheck>
#   r1  docs/evidence/2667/R1-deploy-artifact.txt
#       部署期锚定 + 部署产物双分支探针（只做 curl + 文本解析，不改仓库文件）：
#       PREWEB_REACHABLE / PREWEB_VERSION_FORMAT_OK / PREWEB_BUILD_IN_REPO /
#       DEPLOY_BUNDLE_SCAN_DIALOG / DEPLOY_SHIPPED_BRANCH / DEPLOY_RETURNING_BRANCH /
#       DEPLOY_SN_TOOLTIP
#   r2  docs/evidence/2667/R2-wiring.txt
#       修后源码接线断言 + `tmp/` 注入负例：
#       SCAN_DELIVERY_SN_GATE_HITS / SCAN_INSPECT_SN_GATE_HITS /
#       SCAN_DELIVERY_NO_SN_PAYLOAD / SCAN_RETURN_TOOLTIP_UPDATED /
#       LIST_DELIVERY_PROMPT_UNCHANGED / R2_INJECT_SN_GATE_HITS
#   r3  docs/evidence/2667/R3-build-lint.txt
#       构建 + 定向 ESLint + 构建产物探针：
#       PC_BUILD_EXIT / LINT_EXIT / BUNDLE_SCAN_ENTRY / BUNDLE_DELIVERY_ACTION /
#       BUNDLE_RETURN_ACTIONS / BUILD_LINT_OK
#   r4  docs/evidence/2667/R4-retest-checklist.txt
#       复验协议文档结构断言：
#       CHECKLIST_MARKER / CHECKLIST_ITEMS / CHECKLIST_CAMERA_BRANCHES /
#       CHECKLIST_OFFLINE_STEPS / CHECKLIST_REQUIRED_FIELDS
#
# 约定：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`
#     （由 verify-lib 的合同对账产出，不手写）；断言失败时不得追加 `RESULT: PASS`。
#   * 证据形态 = static / build（Owner exemption D5，PC 无组件测试基建）；
#     真实点击链与相机/离线由 Ops 按 docs/evidence/2667/retest-checklist.md 回评。
#   * 网络/工具缺失 = INFRA（exit 2），不得当 PASS 也不得当 FAIL。
#   * 重命令（npm run build / npx eslint）经 heavy-run.sh 取 host 锁，只覆盖命令本身。
#   * `--dir`/多模式下，合同对账覆盖全部 R 行；首轮生成时先跑 r4/r1/r2、最后跑 r3，
#     再用便宜模式复跑一次即可让四份产物都落到 RESULT: PASS（r3 只构建一次）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="06028855a0c41e8e31f01a84c7f2ad4a78b8caa3"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=2667
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR"

SRC_REL="frontend-pc/src/pages/WarehouseManagement.jsx"
SRC="$REPO/$SRC_REL"
CHECKLIST_REL="docs/evidence/2667/retest-checklist.md"
CHECKLIST="$REPO/$CHECKLIST_REL"
PREWEB="${PREWEB:-https://preweb.cadenzayueqi.com}"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"
NET_TIMEOUT="${NET_TIMEOUT:-60}"

# selfcheck：只做接线自检（provenance + 合同对账），不触发网络/构建，不写产物。
if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "${FIX_REF:-}" ] || FIX_REF="$HEAD_SHA"
FIX_SHA="$(git rev-parse "${FIX_REF}^{commit}")" || { echo "ERROR: FIX_REF=$FIX_REF 不存在" >&2; exit 2; }
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "ERROR: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 2
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

infra() { echo "INFRA_MISSING:$*" >&2; exit 2; }

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"
  else
    "$@"
  fi
}

# count_in <text> <literal> — occurrence count (0 when absent)
count_in() {
  local text="$1" lit="$2"
  printf '%s' "$text" | grep -oF -- "$lit" | wc -l | tr -d ' '
}

# slice_between <file> <start-literal> <end-literal> — 按字面量子串切片（含起止行，end 行不重复计数）
slice_between() {
  awk -v s="$2" -v e="$3" '
    on == 0 && index($0, s) { on = 1 }
    on { print }
    on && index($0, e) && !index($0, s) { on = 0; exit }
  ' "$1"
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" provline lib_rc=0
  provline="$(FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE")" || {
    echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2
    exit 2
  }
  { printf '%s\n' "$provline"; cat "$LOG"; } > "$art"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in

# ---------------------------------------------------------------------------
# r1 — 部署期锚定 + 部署产物双分支探针
# ---------------------------------------------------------------------------
r1)
  command -v python3 >/dev/null 2>&1 || infra python3
  command -v curl >/dev/null 2>&1 || infra curl

  cfg="$WORK/config.json"
  code="$(curl -s -o "$cfg" -w '%{http_code}' -m "$NET_TIMEOUT" "$PREWEB/api/config" 2>"$WORK/curl.err")" || {
    cat "$WORK/curl.err" >> "$LOG" 2>/dev/null || true
    infra "preweb-unreachable:$PREWEB/api/config"
  }
  if [ "$code" != "200" ]; then
    note "PREWEB_HTTP=$code"
    infra "preweb-http-$code"
  fi
  note "PREWEB_REACHABLE=1"

  version="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["data"].get("version",""))' "$cfg" 2>/dev/null || true)"
  build="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["data"].get("build",""))' "$cfg" 2>/dev/null || true)"
  note "PREWEB_VERSION=${version}"
  note "PREWEB_BUILD=${build}"

  if printf '%s' "$version" | grep -qE '^1\.0\.[0-9]+$'; then
    note "PREWEB_VERSION_FORMAT_OK=1"
  else
    note "PREWEB_VERSION_FORMAT_OK=0"
    fail "version 不符合 1.0.<digits>：${version:-<empty>}"
  fi

  if [ -n "$build" ] && git cat-file -e "${build}^{commit}" 2>/dev/null; then
    if git merge-base --is-ancestor "$build" origin/develop 2>/dev/null ||
       git merge-base --is-ancestor "$build" HEAD 2>/dev/null; then
      note "PREWEB_BUILD_IN_REPO=1"
    else
      note "PREWEB_BUILD_IN_REPO=0"
      fail "build=$build 在本地仓库但不在 origin/develop/HEAD 祖先链上（无法锚定版本）"
    fi
  else
    note "PREWEB_BUILD_IN_REPO=0"
    fail "build=${build:-<empty>} 不在本地仓库（版本无法锚定）"
  fi

  index_html="$WORK/index.html"
  curl -s -m "$NET_TIMEOUT" -o "$index_html" "$PREWEB/" || infra "preweb-index-unreachable"
  bundle_path="$(grep -oE 'assets/index-[A-Za-z0-9_.-]+\.js' "$index_html" | head -1)"
  [ -n "$bundle_path" ] || infra "preweb-index-has-no-bundle"
  note "DEPLOY_BUNDLE=${bundle_path}"

  bundle="$WORK/bundle.js"
  curl -s -m "$NET_TIMEOUT" -o "$bundle" "$PREWEB/$bundle_path" || infra "preweb-bundle-unreachable"
  [ -s "$bundle" ] || infra "preweb-bundle-empty"

  # 归一化成单行，便于按字符窗口定位扫码弹窗块（原始 2.7MB bundle 不入库）。
  python3 - "$bundle" "$WORK/bundle.oneline" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, encoding='utf-8', errors='replace').read()
open(dst, 'w', encoding='utf-8').write(data.replace('\n', ' ').replace('\r', ' '))
PY

  probe="$WORK/probe.txt"
  python3 - "$WORK/bundle.oneline" > "$probe" <<'PY'
import sys
s = open(sys.argv[1], encoding='utf-8', errors='replace').read()
hint = s.find('暂不支持自动识别')
out = {'HINT_AT': hint}
if hint >= 0:
    j = s.find('status==="shipped"', hint)
    out['SHIPPED_AT'] = j
    out['SHIPPED_DELTA'] = (j - hint) if j >= 0 else -1
    if j >= 0:
        win = s[j:j + 2500]
        out['WINDOW_HAS_DELIVER'] = int('确认收货' in win)
        out['WINDOW_HAS_RETURNING'] = int('status==="returning"' in win)
        out['WINDOW_HAS_PASS'] = int('通过' in win)
        out['WINDOW_HAS_REJECT'] = int('拒绝' in win)
        out['WINDOW_HAS_SN_TOOLTIP'] = int('缺少乐器序列号' in win)
        out['WINDOW_HAS_QUERY'] = int('查询并定位' in s[hint - 2000:hint + 2500])
for k, v in out.items():
    print(f'{k}={v}')
PY

  val() { sed -n "s/^$1=//p" "$probe" | head -1; }
  hint_at="$(val HINT_AT)"
  [ "${hint_at:-'-1'}" != "-1" ] || fail "部署产物内未找到扫码弹窗提示（暂不支持自动识别）"

  if [ "$(val WINDOW_HAS_QUERY)" = "1" ]; then
    note "DEPLOY_BUNDLE_SCAN_DIALOG=1"
  else
    note "DEPLOY_BUNDLE_SCAN_DIALOG=0"
    fail "部署产物缺扫码弹窗块（提示/查询并定位 未共存）"
  fi

  if [ "$(val WINDOW_HAS_DELIVER)" = "1" ]; then
    note "DEPLOY_SHIPPED_BRANCH=1"
  else
    note "DEPLOY_SHIPPED_BRANCH=0"
    fail "部署产物 shipped 分支缺「确认收货」（复验版可能不含 #2634 的弹窗）"
  fi

  if [ "$(val WINDOW_HAS_RETURNING)" = "1" ] &&
     [ "$(val WINDOW_HAS_PASS)" = "1" ] && [ "$(val WINDOW_HAS_REJECT)" = "1" ]; then
    note "DEPLOY_RETURNING_BRANCH=1"
  else
    note "DEPLOY_RETURNING_BRANCH=0"
    fail "部署产物 returning 分支缺「通过/拒绝」（复验版可能只剩单一状态分支）"
  fi

  if [ "$(val WINDOW_HAS_SN_TOOLTIP)" = "1" ]; then
    note "DEPLOY_SN_TOOLTIP=1"
  else
    note "DEPLOY_SN_TOOLTIP=0"
    fail "部署产物扫码弹窗块内未见 SN 提示文案（锚点窗口可能已漂移）"
  fi

  note "SHIPPED_DELTA=$(val SHIPPED_DELTA)"
  note "--- deployed shipped/returning context (window head) ---"
  python3 - "$WORK/bundle.oneline" >> "$LOG" <<'PY'
import sys
s = open(sys.argv[1], encoding='utf-8', errors='replace').read()
hint = s.find('暂不支持自动识别')
j = s.find('status==="shipped"', hint) if hint >= 0 else -1
print(s[j:j + 700] if j >= 0 else '<not found>')
PY

  expect_token PREWEB_REACHABLE 1
  expect_token PREWEB_VERSION_FORMAT_OK 1
  expect_token PREWEB_BUILD_IN_REPO 1
  expect_token DEPLOY_BUNDLE_SCAN_DIALOG 1
  expect_token DEPLOY_SHIPPED_BRANCH 1
  expect_token DEPLOY_RETURNING_BRANCH 1
  expect_token DEPLOY_SN_TOOLTIP 1
  finish "R1-deploy-artifact.txt"
  ;;

# ---------------------------------------------------------------------------
# r2 — 修后源码接线断言 + tmp 注入负例
# ---------------------------------------------------------------------------
r2)
  [ -r "$SRC" ] || infra "missing-source:$SRC_REL"

  shipped="$WORK/shipped.block"
  inspect="$WORK/inspect.block"
  slice_between "$SRC" "scanOrder.status === 'shipped'" "scanOrder.status === 'returning'" > "$shipped"
  slice_between "$SRC" "scanOrder.status === 'returning'" "indexOf(scanOrder.status) === -1" > "$inspect"
  [ -s "$shipped" ] || infra "shipped-block-not-found"
  [ -s "$inspect" ] || infra "inspect-block-not-found"

  delivery_gate="$(grep -cF 'disabled={!hasSn}' "$shipped")"
  inspect_gate="$(grep -cF 'disabled={!hasSn}' "$inspect")"
  note "SCAN_DELIVERY_SN_GATE_HITS=$delivery_gate"
  note "SCAN_INSPECT_SN_GATE_HITS=$inspect_gate"
  [ "$delivery_gate" = "0" ] || fail "shipped 块仍含 SN 门禁（disabled={!hasSn} × $delivery_gate）"
  [ "$inspect_gate" = "2" ] || fail "returning 的 SN 门禁应保留 2 处（实为 $inspect_gate）"

  # delivery 载荷不得含 instrumentSn（后端不接收该字段）。
  if grep -qF 'instrumentSn' "$shipped"; then
    note "SCAN_DELIVERY_NO_SN_PAYLOAD=0"
    fail "shipped 的 openAcceptance 载荷仍含 instrumentSn（隐式契约漂移）"
  else
    note "SCAN_DELIVERY_NO_SN_PAYLOAD=1"
  fi

  tooltip_new="$(grep -cF '缺少乐器序列号，请在列表行补录后验收' "$SRC")"
  tooltip_old="$(grep -cF '缺少乐器序列号，请在列表行手动确认' "$SRC")"
  note "SCAN_RETURN_TOOLTIP_UPDATED=$tooltip_new"
  note "SCAN_RETURN_TOOLTIP_LEGACY=$tooltip_old"
  [ "$tooltip_new" = "2" ] || fail "新 Tooltip 文案应出现 2 处（实为 $tooltip_new）"
  [ "$tooltip_old" = "0" ] || fail "旧 Tooltip 文案仍残留 $tooltip_old 处"

  # 列表行 startDelivery 的 prompt 保持原形态（D3）。
  prompt_list="$(slice_between "$SRC" "const startDelivery = (record) => {" "  };" | grep -cF "prompt('请输入乐器序列号:')")"
  note "LIST_DELIVERY_PROMPT_UNCHANGED=$prompt_list"
  [ "$prompt_list" = "1" ] || fail "列表行 startDelivery 的 prompt 应保持 1 处（实为 $prompt_list）"

  # 注入负例：把 SN 门禁注回 shipped 块（tmp 副本，工作树不动），断言必须变 1。
  injected="$WORK/injected.jsx"
  awk '
    $0 ~ /scanOrder.status === .shipped./ { inblock = 1 }
    $0 ~ /scanOrder.status === .returning./ { inblock = 0 }
    { print }
    inblock == 1 && $0 ~ /type="primary"/ && !done {
      print "                        disabled={!hasSn}"
      done = 1
    }
  ' "$SRC" > "$injected"
  inj_shipped="$WORK/injected.shipped.block"
  slice_between "$injected" "scanOrder.status === 'shipped'" "scanOrder.status === 'returning'" > "$inj_shipped"
  inject_hits="$(grep -cF 'disabled={!hasSn}' "$inj_shipped")"
  note "R2_INJECT_SN_GATE_HITS=$inject_hits"
  [ "$inject_hits" = "1" ] || fail "注入负例未让计数变 1（断言无效/假绿）"

  note "--- shipped block (fixed working tree) ---"
  sed 's/^/  /' "$shipped" >> "$LOG"
  note "--- inspect block (fixed working tree) ---"
  sed 's/^/  /' "$inspect" >> "$LOG"

  expect_token SCAN_DELIVERY_SN_GATE_HITS 0
  expect_token SCAN_INSPECT_SN_GATE_HITS 2
  expect_token SCAN_DELIVERY_NO_SN_PAYLOAD 1
  expect_token SCAN_RETURN_TOOLTIP_UPDATED 2
  expect_token LIST_DELIVERY_PROMPT_UNCHANGED 1
  expect_token R2_INJECT_SN_GATE_HITS 1
  finish "R2-wiring.txt"
  ;;

# ---------------------------------------------------------------------------
# r3 — 构建 + 定向 ESLint + 构建产物探针
# ---------------------------------------------------------------------------
r3)
  command -v npm >/dev/null 2>&1 || infra npm
  [ -d "$REPO/frontend-pc/node_modules" ] || infra frontend-pc-node_modules
  [ -x "$REPO/frontend-pc/node_modules/.bin/eslint" ] || infra frontend-pc-eslint

  build_log="$WORK/build.log"
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$build_log" 2>&1
  build_rc=$?
  note "PC_BUILD_EXIT=$build_rc"
  tail -20 "$build_log" >> "$LOG"
  [ "$build_rc" = "0" ] || fail "npm run build 失败（exit $build_rc）"

  lint_log="$WORK/lint.log"
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint "src/pages/WarehouseManagement.jsx" ) > "$lint_log" 2>&1
  lint_rc=$?
  note "LINT_EXIT=$lint_rc"
  tail -20 "$lint_log" >> "$LOG"
  [ "$lint_rc" = "0" ] || fail "ESLint 报错（exit $lint_rc）"

  dist="$REPO/frontend-pc/dist"
  bundle="$(ls -t "$dist"/assets/index-*.js 2>/dev/null | head -1)"
  [ -n "$bundle" ] || infra "dist-bundle-missing"

  oneline="$WORK/bundle.oneline"
  python3 - "$bundle" "$oneline" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, encoding='utf-8', errors='replace').read()
open(dst, 'w', encoding='utf-8').write(data.replace('\n', ' '))
PY

  if grep -qF '扫码验收' "$oneline"; then note "BUNDLE_SCAN_ENTRY=1"; else note "BUNDLE_SCAN_ENTRY=0"; fail "构建产物缺「扫码验收」入口文案"; fi
  if grep -qF '查询并定位' "$oneline"; then
    :
  else
    fail "构建产物缺「查询并定位」控件文案"
  fi

  # 弹窗块窗口：取 hint 之后的第一个 shipped 分支，断言 delivery/return 动作共存。
  win_probe="$WORK/win.txt"
  python3 - "$oneline" > "$win_probe" <<'PY'
import sys
s = open(sys.argv[1], encoding='utf-8', errors='replace').read()
hint = s.find('暂不支持自动识别')
j = s.find('status==="shipped"', hint) if hint >= 0 else s.find('status==="shipped"')
win = s[j:j + 2500] if j >= 0 else ''
print('WINDOW_AT=%s' % j)
print('HAS_DELIVER=%d' % int('确认收货' in win))
print('HAS_RETURNING=%d' % int('status==="returning"' in win))
print('HAS_PASS=%d' % int('通过' in win))
print('HAS_REJECT=%d' % int('拒绝' in win))
print('HAS_SN_TOOLTIP=%d' % int('缺少乐器序列号' in win))
print('SN_TOOLTIP_COUNT=%d' % win.count('缺少乐器序列号'))
print('SN_TOOLTIP_UPDATED_COUNT=%d' % win.count('请在列表行补录后验收'))
PY
  wval() { sed -n "s/^$1=//p" "$win_probe" | head -1; }
  note "BUNDLE_WINDOW_AT=$(wval WINDOW_AT)"
  note "BUNDLE_SN_TOOLTIP_COUNT=$(wval SN_TOOLTIP_COUNT)"
  note "BUNDLE_SN_TOOLTIP_UPDATED_COUNT=$(wval SN_TOOLTIP_UPDATED_COUNT)"
  cat "$win_probe" >> "$LOG"

  if [ "$(wval HAS_DELIVER)" = "1" ]; then note "BUNDLE_DELIVERY_ACTION=1"; else note "BUNDLE_DELIVERY_ACTION=0"; fail "构建产物弹窗块缺「确认收货」动作"; fi
  if [ "$(wval HAS_RETURNING)" = "1" ] && [ "$(wval HAS_PASS)" = "1" ] && [ "$(wval HAS_REJECT)" = "1" ]; then
    note "BUNDLE_RETURN_ACTIONS=1"
  else
    note "BUNDLE_RETURN_ACTIONS=0"
    fail "构建产物弹窗块缺 returning 的「通过/拒绝」动作"
  fi
  # 产物侧同步验证文案改造落到了 bundle（shipped 已无门禁，returning 两处新文案）。
  [ "$(wval SN_TOOLTIP_UPDATED_COUNT)" = "2" ] || fail "构建产物的新 Tooltip 文案应为 2 处（实为 $(wval SN_TOOLTIP_UPDATED_COUNT)）"
  [ "$(wval SN_TOOLTIP_COUNT)" = "2" ] || fail "构建产物内 SN 提示文案应恰为 2 处（实为 $(wval SN_TOOLTIP_COUNT)）"

  if [ "$RC" = "0" ]; then note "BUILD_LINT_OK=1"; else note "BUILD_LINT_OK=0"; fi

  expect_token PC_BUILD_EXIT 0
  expect_token LINT_EXIT 0
  expect_token BUNDLE_SCAN_ENTRY 1
  expect_token BUNDLE_DELIVERY_ACTION 1
  expect_token BUNDLE_RETURN_ACTIONS 1
  expect_token BUILD_LINT_OK 1
  finish "R3-build-lint.txt"
  ;;

# ---------------------------------------------------------------------------
# r4 — 复验协议文档结构断言
# ---------------------------------------------------------------------------
r4)
  [ -r "$CHECKLIST" ] || infra "missing-checklist:$CHECKLIST_REL"

  if grep -qxF '<!-- retest-checklist:v1 -->' "$CHECKLIST"; then
    note "CHECKLIST_MARKER=1"
  else
    note "CHECKLIST_MARKER=0"
    fail "复验清单缺 marker（<!-- retest-checklist:v1 -->）"
  fi

  items="$(awk '/^<!-- items:v1 -->/{on=1;next} /^<!-- items:end -->/{on=0} on && /^\| *[0-9]+ *\|/' "$CHECKLIST" | wc -l | tr -d ' ')"
  note "CHECKLIST_ITEMS=$items"
  [ "$items" = "11" ] || fail "清单项应为 11（实为 $items）"

  cam="$(grep -c '^- 相机分支:' "$CHECKLIST")"
  note "CHECKLIST_CAMERA_BRANCHES=$cam"
  [ "$cam" = "3" ] || fail "相机分支应为 3 个（允许/拒绝/占用，实为 $cam）"

  offline="$(grep -c '^- 离线步骤:' "$CHECKLIST")"
  note "CHECKLIST_OFFLINE_STEPS=$offline"
  [ "$offline" = "1" ] || fail "离线步骤应为 1（实为 $offline）"

  fields="$(grep -c '^- 必录字段:' "$CHECKLIST")"
  note "CHECKLIST_REQUIRED_FIELDS=$fields"
  [ "$fields" = "4" ] || fail "必录字段应为 4（版本/订单号/状态标签/截图，实为 $fields）"

  expect_token CHECKLIST_MARKER 1
  expect_token CHECKLIST_ITEMS 11
  expect_token CHECKLIST_CAMERA_BRANCHES 3
  expect_token CHECKLIST_OFFLINE_STEPS 1
  expect_token CHECKLIST_REQUIRED_FIELDS 4
  finish "R4-retest-checklist.txt"
  ;;
esac
