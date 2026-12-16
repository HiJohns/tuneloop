#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2643.sh — 证据生成器（#2643 P4-S2 批 1：12 张零引用表 tenant_id 列改名）
#
# 口径（Accepted Plan Rev.2）：
#   迁移 20261128002 把 S1 inventory §4 的 12 张表 tenant_id 改名为
#   tenant_id_deprecated（3 张 bak_2211_* + 9 张模型表）；本单只做 rename，
#   不删列/不删字段/不删表（D1/D2）。工件断言只登记 9 张模型表（D4）。
#   租户自动作用域列名改为 gorm tag 派生（D6），JSON 契约不变（D7）。
#
# 用法：bash scripts/verify-2643.sh <r1..r7>
#   r1  docs/evidence/2643/R1-batch1-list.txt   批 1 清单三源一致（纯静态）
#   r2  docs/evidence/2643/R2-migration-up.txt  up：12 表改名 + DEFAULT/行/索引保留 + 幂等 + 漂移 fail-fast
#   r3  docs/evidence/2643/R3-migration-down.txt down 回滚等价 + 二次 up
#   r4  docs/evidence/2643/R4-startup-validation.txt 模型 tag ↔ 列 + 工件 9 行 + 负例
#   r5  docs/evidence/2643/R5-tenant-scope.txt  改名列上自动作用域仍生效 + 旧字面量 42703
#   r6  docs/evidence/2643/R6-refscan-gate.txt  gate_refs 零引用 + 逐表 --require-zero + 迁移覆盖
#   r7  docs/evidence/2643/R7-build.txt         go build / 定向测试 / 编译冒烟 / 越界改动
#   --dry-run  打印将执行的命令与目标 DSN（不执行 DDL、不生成证据）
#
# Provenance（P14）：每个产物首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，
# 次行 `GENERATED_AT_HEAD=<sha>`；锚点 = 本单 fix commit（FIX_REF 可覆盖）。
# 重命令（go build / go test）一律经 heavy-run.sh 取锁（D10），锁只覆盖单条命令。
# DB 演练固定一次性 PostgreSQL（默认 127.0.0.1:15433，随机 scratch schema，结束即
# DROP SCHEMA ... CASCADE），不触碰共享 dev 库定义。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="245e4f51788510d951551a3e60036351b3d119d5"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|--dry-run|dry-run) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2643
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"
mkdir -p "$OUT_DIR" "$REPO/tmp"

MIGRATION="20261128002_tenant_id_p4_batch1"
MIGRATION_UP="backend/database/migrations/${MIGRATION}.up.sql"
MIGRATION_DOWN="backend/database/migrations/${MIGRATION}.down.sql"
SCANNER="scripts/tenant-id-refscan.sh"
INVENTORY_DOC="docs/ops/tenant-id-p4-inventory.md"
INVENTORY_TSV="docs/evidence/2642/R1-inventory.tsv"
BASE_REF="${BASE_REF:-origin/issue-2642}"

# 批 1 清单（逐表抄录 inventory §4；r1 会与文档/TSV 机械重算结果比对）。
EXPECTED_BATCH1=(
  bak_2211_order_payment_records
  bak_2211_points_transactions
  bak_2211_users
  brand_configs
  instrument_photo_specs
  inventory_transfers
  maintenance_session_records
  maintenance_sessions
  maintenance_tickets
  maintenance_workers
  ownership_certificates
  site_images
)

# 一次性 PostgreSQL（#2341 口径：never jobmaster-postgres / 共享 dev 库）。
# 演练库必须含 9 张 rename 表的 public 形态：默认取 testfixtures 模板库
# tuneloop_test_template（由迁移链整链重放构建）。本机 tuneloop 库已被其它
# 任务重建为 18 张表的子集（不再含这 9 张），故不用它（见 R2 证据头说明）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_template}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
export TENANT_ID_DRILL_STRICT="${TENANT_ID_DRILL_STRICT:-1}"

DSN_DESC="host=$POSTGRES_HOST port=$POSTGRES_PORT user=$POSTGRES_USER dbname=$TUNELOOP_DB sslmode=disable (scratch schema per test, DROP SCHEMA CASCADE on exit)"

if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
export TMPDIR GOCACHE

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # <log> <token...>
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

if [ "$MODE" = "--dry-run" ] || [ "$MODE" = "dry-run" ]; then
  echo "DRY_RUN=true"
  echo "ISSUE=$ISSUE"
  echo "DSN=$DSN_DESC"
  echo "PLAN_EVIDENCE=$EVIDENCE_DIR"
  echo "MIGRATION_UP=$MIGRATION_UP"
  echo "MIGRATION_DOWN=$MIGRATION_DOWN"
  echo "--- up SQL (first 40 lines) ---"
  sed -n '1,40p' "$MIGRATION_UP"
  echo "--- down SQL (first 20 lines) ---"
  sed -n '1,20p' "$MIGRATION_DOWN"
  echo "--- commands per row ---"
  echo "r1: python3 parse $INVENTORY_DOC §4 + $INVENTORY_TSV + EXPECTED_BATCH1 (static, no DB)"
  echo "r2: cd backend && go test ./database -run 'TestTenantIDP4Batch1MigrationUp|TestTenantIDP4Batch1DriftFailsFast' -count=1 -v"
  echo "r3: cd backend && go test ./database -run 'TestTenantIDP4Batch1MigrationDown' -count=1 -v"
  echo "r4: cd backend && go test ./database -run 'TestTenantIDP4Batch1StartupValidation' -count=1 -v"
  echo "r5: cd backend && go test ./database -run 'TestTenantIDP4Batch1TenantScope' -count=1 -v"
  echo "r6: bash $SCANNER --table <T> --require-zero (12x) + git diff $BASE_REF"
  echo "r7: cd backend && go build ./... ; go test ./database -run 'TestTenantIDP4Batch1' ; go test ./... -run '^$' -timeout 20m"
  echo "DRY_RUN_EXIT=0"
  exit 0
fi

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null \
  || { echo "FATAL: FIX_REF ($FIX_SHA) is not an ancestor of HEAD ($HEAD_SHA)" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
if [ "$DIRTY" = "true" ]; then
  echo "EVIDENCE_DIRTY: working tree has uncommitted changes outside $EVIDENCE_DIR — commit the fix first, then regenerate evidence (plan: 5.3/5.4)" >&2
  exit 1
fi

RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

drill_env() {
  # 只读 drill 环境：一次性 PG + scratch schema（不写共享库定义）。
  echo "DRILL_ENV=host=$POSTGRES_HOST port=$POSTGRES_PORT user=$POSTGRES_USER db=$TUNELOOP_DB strict=$TENANT_ID_DRILL_STRICT"
}

case "$MODE" in
  r1)
    NAME="R1-batch1-list.txt"
    python3 - "$INVENTORY_DOC" "$INVENTORY_TSV" "${EXPECTED_BATCH1[@]}" > "$WORK/r1.out" 2> "$WORK/r1.err" <<'PY'
import re, sys

doc_path, tsv_path = sys.argv[1], sys.argv[2]
expected = sys.argv[3:]

ALLOWED_CLASS = {"backup", "redundant", "metadata"}
ALLOWED_ENV = {"pre", "pre-only"}
ANCHOR_FORBIDDEN = {"clients", "payment_sessions", "system_settings", "order_payment_allocations"}


def section(lines, number):
    start = None
    out = []
    for line in lines:
        if start is None:
            if re.match(r"^##\s+%s\." % re.escape(number), line):
                start = True
            continue
        if re.match(r"^##\s+\d", line):
            break
        out.append(line)
    return out


def matrix(lines):
    """Return (header, rows) for the FIRST markdown table in `lines`.

    A markdown table is contiguous: the first non-table line after data rows ends it.
    Sections in the inventory document carry several tables (§4 + §4.0 progress),
    so the parser must not merge them under the first header.
    """
    header = None
    rows = []
    for line in lines:
        if not line.startswith("|"):
            if header is not None and rows:
                break
            continue
        cells = [c.strip().strip("`").strip() for c in line.strip().strip("|").split("|")]
        if all(re.fullmatch(r"[-: ]*", c) for c in cells):
            continue
        if header is None:
            header = cells
            continue
        if not re.fullmatch(r"[a-z0-9_]+", cells[0]):
            continue
        rows.append(dict(zip(header, cells)))
    return header or [], rows


doc = open(doc_path, encoding="utf-8").read().split("\n")
doc4 = matrix(section(doc, "4"))[1]
doc5 = matrix(section(doc, "5"))[1]
doc_s4 = {r["table"]: r for r in doc4}

tsv_cols = None
tsv_rows = []
for line in open(tsv_path, encoding="utf-8"):
    line = line.rstrip("\n")
    if not line or line.startswith("#"):
        continue
    cells = line.split("\t")
    if tsv_cols is None:
        # 首行是 provenance（`# build=...`）与 GENERATED_AT_HEAD，只有 `table` 开头才是表头。
        if cells[0] == "table":
            tsv_cols = cells
        continue
    tsv_rows.append(dict(zip(tsv_cols, cells)))
tsv = {r["table"]: r for r in tsv_rows}

recomputed = {t for t, r in tsv.items()
              if r.get("class") in ALLOWED_CLASS and r.get("gate_refs") == "0"}
expected_set = set(expected)
doc_set = set(doc_s4)
anchor_mixed = sorted(recomputed & {r["table"] for r in doc5})
forbidden = sorted(recomputed & ANCHOR_FORBIDDEN)

list_match = int(recomputed == expected_set == doc_set)

# 逐行断言只取机械源（TSV）+ 文档 §4（class/env/plumbing 的文档口径）。
rows = sorted(recomputed)
classes = {}
plumbing_bad = []
env_bad = []
default_bad = []
class_bad = []
backup_ok = 0
for t in rows:
    tr = tsv[t]
    dr = doc_s4.get(t, {})
    cls = tr.get("class", "")
    classes[cls] = classes.get(cls, 0) + 1
    if cls not in ALLOWED_CLASS:
        class_bad.append(t)
    if tr.get("env") not in ALLOWED_ENV:
        env_bad.append(t)
    if cls == "backup":
        if tr.get("env") == "pre-only" and dr.get("class") == "backup":
            backup_ok += 1
    else:
        if tr.get("plumbing_dep") != "auto-scope" or dr.get("plumbing_dep") != "auto-scope":
            plumbing_bad.append(t)
    # DEFAULT 断言只对 4 张 zero-uuid 表成立（其余为 none）
    if tr.get("db_default") == "zero-uuid":
        default_bad.append(t)

rename = [t for t in rows if tsv[t].get("class") != "backup"]
zero_uuid = default_bad

print("RECOMPUTED_TABLES=%d" % len(recomputed))
print("INVENTORY_DOC_TABLES=%d" % len(doc_set))
print("SCRIPT_EXPECTED_TABLES=%d" % len(expected_set))
print("LIST_MATCH=%d" % list_match)
print("BATCH1_RENAME=%d" % len(rename))
print("BATCH1_BACKUP=%d" % classes.get("backup", 0))
print("BATCH1_CLASS_METADATA=%d" % classes.get("metadata", 0))
print("BATCH1_CLASS_REDUNDANT=%d" % classes.get("redundant", 0))
print("ANCHOR_MIXED=%d" % len(anchor_mixed))
print("FORBIDDEN_RAW_SQL_TABLES=%d" % len(forbidden))
print("CLASS_OUT_OF_SCOPE=%d" % len(class_bad))
print("ENV_OUT_OF_SCOPE=%d" % len(env_bad))
print("BACKUP_CLASS_ENV_OK=%d" % backup_ok)
print("RENAME_PLUMBING_MISMATCH=%d" % len(plumbing_bad))
print("ZERO_UUID_DEFAULT=%d" % len(zero_uuid))
print("BATCH1_TABLES_LIST=%s" % ",".join(rows))
ok = (len(recomputed) == 12 and len(doc_set) == 12 and len(expected_set) == 12
      and list_match == 1 and len(rename) == 9 and classes.get("backup", 0) == 3
      and classes.get("metadata", 0) == 4 and classes.get("redundant", 0) == 5
      and not anchor_mixed and not forbidden and not class_bad and not env_bad
      and backup_ok == 3 and not plumbing_bad and len(zero_uuid) == 4
      and set(rows) == expected_set)
print("R1_EXIT=%d" % (0 if ok else 1))
sys.exit(0 if ok else 1)
PY
    R1_RC=$?
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 批 1 清单三源一致：inventory §4（文档） / 2642 TSV（机械重算 class∈{backup,redundant,metadata} ∧ gate_refs==0） / 脚本 EXPECTED_BATCH1"
      cat "$WORK/r1.out"
      [ -s "$WORK/r1.err" ] && { echo "--- stderr ---"; cat "$WORK/r1.err"; }
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'RECOMPUTED_TABLES=12' 'INVENTORY_DOC_TABLES=12' 'SCRIPT_EXPECTED_TABLES=12' \
      'LIST_MATCH=1' 'BATCH1_RENAME=9' 'BATCH1_BACKUP=3' \
      'BATCH1_CLASS_METADATA=4' 'BATCH1_CLASS_REDUNDANT=5' 'ANCHOR_MIXED=0' \
      'FORBIDDEN_RAW_SQL_TABLES=0' 'CLASS_OUT_OF_SCOPE=0' 'ENV_OUT_OF_SCOPE=0' \
      'BACKUP_CLASS_ENV_OK=3' 'RENAME_PLUMBING_MISMATCH=0' 'ZERO_UUID_DEFAULT=4' \
      'R1_EXIT=0' || RC=1
    ;;

  r2)
    NAME="R2-migration-up.txt"
    ( cd "$REPO/backend" && heavy go test ./database \
        -run 'TestTenantIDP4Batch1MigrationUp|TestTenantIDP4Batch1DriftFailsFast' \
        -count=1 -v -timeout 15m ) > "$WORK/r2.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      drill_env
      echo "# up 迁移（12 表改名）：fixture = 9 张 LIKE public.<t> INCLUDING ALL + 3 张 bak_* 合成（各 1 行）"
      echo "# 断言 all schema-scoped（information_schema 跨 schema，必须带 table_schema）"
      grep -E '^(UP_[A-Z_]+|DOWN_[A-Z_]+|REUP_[A-Z_]+)=' "$WORK/r2.test.log" | sed 's/^[[:space:]]*//'
      grep -E '^(--- (PASS|FAIL)|=== RUN)' "$WORK/r2.test.log" | sed 's/^[[:space:]]*//'
      printf 'R2_TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output (tail) ---"
        tail -60 "$WORK/r2.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'UP_RENAMED_TABLES=12' 'UP_DEPRECATED_COLUMNS=12' 'UP_OLD_COLUMNS=0' \
      'UP_IDEMPOTENT=1' 'UP_BAK_ROWS_PRESERVED=3' 'UP_DEFAULT_PRESERVED=4' \
      'R2_TEST_EXIT=0' || RC=1
    ;;

  r3)
    NAME="R3-migration-down.txt"
    ( cd "$REPO/backend" && heavy go test ./database \
        -run 'TestTenantIDP4Batch1MigrationDown' -count=1 -v -timeout 15m ) > "$WORK/r3.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      drill_env
      echo "# down 回滚等价 + 二次 up（同一 scratch schema，up → down → up）"
      grep -E '^(DOWN_[A-Z_]+|REUP_[A-Z_]+)=' "$WORK/r3.test.log" | sed 's/^[[:space:]]*//'
      grep -E '^(--- (PASS|FAIL)|=== RUN)' "$WORK/r3.test.log" | sed 's/^[[:space:]]*//'
      printf 'R3_TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output (tail) ---"
        tail -60 "$WORK/r3.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'DOWN_RESTORED=12' 'DOWN_DEPRECATED_LEFT=0' 'DOWN_BAK_ROWS=3' 'REUP_OK=1' \
      'R3_TEST_EXIT=0' || RC=1
    ;;

  r4)
    NAME="R4-startup-validation.txt"
    ( cd "$REPO/backend" && heavy go test ./database \
        -run 'TestTenantIDP4Batch1StartupValidation' -count=1 -v -timeout 15m ) > "$WORK/r4.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      drill_env
      echo "# 模型 gorm tag（column:tenant_id_deprecated）↔ scratch 实际列；工件登记 9 行（bak_* 不登记）；工件断言负例"
      grep -E '^(MODEL_[A-Z_]+|EFFECTIVE_[A-Z_]+|VALIDATE_[A-Z_]+|ARTIFACT_[A-Z_]+|VERIFY_[A-Z_]+)=' "$WORK/r4.test.log" | sed 's/^[[:space:]]*//'
      grep -E '^(--- (PASS|FAIL)|=== RUN)' "$WORK/r4.test.log" | sed 's/^[[:space:]]*//'
      printf 'R4_TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output (tail) ---"
        tail -60 "$WORK/r4.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'MODEL_TAG_DEPRECATED=9' 'MODEL_TAG_OLD=0' 'EFFECTIVE_COLUMN_DEPRECATED=9' \
      'VALIDATE_MODELS_OK=9' 'ARTIFACT_ROWS=9' 'ARTIFACT_BAK_ROWS=0' 'VERIFY_ARTIFACTS_NEG=1' \
      'R4_TEST_EXIT=0' || RC=1
    ;;

  r5)
    NAME="R5-tenant-scope.txt"
    ( cd "$REPO/backend" && heavy go test ./database \
        -run 'TestTenantIDP4Batch1TenantScope' -count=1 -v -timeout 15m ) > "$WORK/r5.test.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      drill_env
      echo "# 改名列（brand_configs 副本 2 行 / 2 租户）：addTenantScope 注入 field.DBName；旧硬编码写法 42703 为红例"
      grep -E '^(SCOPE_[A-Z_]+|DB_GO_[A-Z_]+|ZERO_CALL_[A-Z_]+)=' "$WORK/r5.test.log" | sed 's/^[[:space:]]*//'
      grep -E '^(--- (PASS|FAIL)|=== RUN)' "$WORK/r5.test.log" | sed 's/^[[:space:]]*//'
      printf 'R5_TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output (tail) ---"
        tail -60 "$WORK/r5.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'SCOPE_HELPER_COLUMN=tenant_id_deprecated' 'SCOPE_GREEN_ROWS=1' 'SCOPE_FILTER_ROWS=1' \
      'SCOPE_OLD_LITERAL_ERR=42703' 'DB_GO_HARDCODED_COLUMN=0' 'ZERO_CALL_HELPERS=0' \
      'R5_TEST_EXIT=0' || RC=1
    ;;

  r6)
    NAME="R6-refscan-gate.txt"
    # 1) TSV 机械基线：批 1 的 12 行 identity/gate 必须为 0。
    TSV_ZERO=0
    for t in "${EXPECTED_BATCH1[@]}"; do
      row="$(awk -F'\t' -v t="$t" 'NR>1 && $1==t {print; exit}' "$INVENTORY_TSV" 2>/dev/null)"
      if [ -n "$row" ]; then
        refs="$(printf '%s' "$row" | awk -F'\t' '{print $5"/"$6}')"
        [ "$refs" = "0/0" ] && TSV_ZERO=$((TSV_ZERO + 1))
      fi
    done
    # 2) 修后逐表 --require-zero（测试夹具也算：D11）。
    ZERO_OK=0
    ZERO_REFS=0
    : > "$WORK/r6.refscan.log"
    for t in "${EXPECTED_BATCH1[@]}"; do
      out="$(bash "$SCANNER" --table "$t" --require-zero 2>&1)"
      rc=$?
      printf '%s\n' "$out" >> "$WORK/r6.refscan.log"
      [ "$rc" = "0" ] && ZERO_OK=$((ZERO_OK + 1))
      refs="$(printf '%s' "$out" | sed -n 's/^REQUIRE_ZERO_GATE_REFS=//p' | head -1)"
      ZERO_REFS=$((ZERO_REFS + ${refs:-0}))
    done
    # 3) 迁移覆盖：up 文件 ARRAY 里的表名必须恰好是批 1 的 12 张。
    MIG_TABLES="$(sed -n "/^    batch1 text\[\] := ARRAY\[/,/^    \];/p" "$MIGRATION_UP" \
      | sed -n "s/^[[:space:]]*'\([a-z0-9_]*\)'.*/\1/p" | sort -u | tr '\n' ' ')"
    MIG_COUNT="$(printf '%s' "$MIG_TABLES" | wc -w)"
    MIG_MATCH=0
    if [ "$MIG_COUNT" = "12" ]; then
      same=1
      for t in "${EXPECTED_BATCH1[@]}"; do
        case " $MIG_TABLES " in *" $t "*) ;; *) same=0 ;; esac
      done
      MIG_MATCH=$same
    fi
    # 4) 非测试 Go 新增行里的「活」tenant_id 字面量（json 标签属 D7 契约，不计）。
    ADDED_LITERAL=0
    : > "$WORK/r6.added.log"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case "$f" in
        *_test.go) continue ;;
      esac
      git diff "$BASE_REF" -- "$f" | grep -E '^\+' | grep -vE '^\+\+\+' >> "$WORK/r6.added.log" || true
    done < <(git diff --name-only "$BASE_REF" -- 'backend/*.go' | sed '/^$/d')
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      cleaned="$(printf '%s' "$line" | sed 's/json:"tenant_id[^"]*"//g; s/tenant_id_deprecated//g')"
      case "$cleaned" in
        *'"tenant_id"'*) ADDED_LITERAL=$((ADDED_LITERAL + 1)) ;;
      esac
    done < "$WORK/r6.added.log"
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 门禁唯一列 gate_refs（S1 Rev.5 D3）；sql_refs/field_refs 仅诊断"
      printf 'TSV_GATE_REFS_ZERO=%s\n' "$TSV_ZERO"
      printf 'REQUIRE_ZERO_TABLES_OK=%s\n' "$ZERO_OK"
      printf 'REQUIRE_ZERO_GATE_REFS=%s\n' "$ZERO_REFS"
      printf 'MIGRATION_TABLES=%s\n' "$MIG_COUNT"
      printf 'MIGRATION_TABLE_MATCH=%s\n' "$MIG_MATCH"
      printf 'ADDED_QUOTED_TENANT_LITERAL=%s\n' "$ADDED_LITERAL"
      printf 'BASE_REF=%s\n' "$BASE_REF"
      echo "# 逐表 --require-zero（12/12）："
      grep -E '^REQUIRE_ZERO_(TABLE|GATE_REFS)=' "$WORK/r6.refscan.log" | paste - - 2>/dev/null | sed 's/^/  /'
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'TSV_GATE_REFS_ZERO=12' 'REQUIRE_ZERO_TABLES_OK=12' 'REQUIRE_ZERO_GATE_REFS=0' \
      'MIGRATION_TABLES=12' 'MIGRATION_TABLE_MATCH=1' 'ADDED_QUOTED_TENANT_LITERAL=0' || RC=1
    ;;

  r7)
    NAME="R7-build.txt"
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r7.build.log" 2>&1
    BUILD_RC=$?
    ( cd "$REPO/backend" && heavy go test ./database \
        -run 'TestTenantIDP4Batch1' -count=1 -timeout 20m ) > "$WORK/r7.targeted.log" 2>&1
    TARGETED_RC=$?
    ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 -timeout 20m ) > "$WORK/r7.sweep.log" 2>&1
    SWEEP_RC=$?
    # 越界改动：本单 ### Files 之外（docs/evidence/** 除外）。
    ALLOWED_FILES="
$MIGRATION_UP
$MIGRATION_DOWN
backend/database/db.go
backend/database/tenant_id_p4_batch1_2643_test.go
backend/models/models.go
scripts/verify-2643.sh
docs/ops/tenant-id-p4-inventory.md
docs/ops/tenant-id-audit.md
"
    OUTSIDE=0
    OUTSIDE_LIST=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case "$f" in
        $EVIDENCE_DIR/*) continue ;;
      esac
      if ! printf '%s\n' "$ALLOWED_FILES" | grep -Fxq "$f"; then
        OUTSIDE=$((OUTSIDE + 1))
        OUTSIDE_LIST="$OUTSIDE_LIST $f"
      fi
    done < <(git diff --name-only "$BASE_REF" | sed '/^$/d')
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 子任务口径（#2651）：go build 全量 + 定向测试 + 编译冒烟；全量 go test 由批次/父任务 gate 承担"
      printf 'GO_BUILD_EXIT=%s\n' "$BUILD_RC"
      printf 'TARGETED_TEST_EXIT=%s\n' "$TARGETED_RC"
      printf 'COMPILE_SWEEP_EXIT=%s\n' "$SWEEP_RC"
      printf 'DIFF_FILES_OUTSIDE_SCOPE=%s\n' "$OUTSIDE"
      printf 'BASE_REF=%s\n' "$BASE_REF"
      [ -n "$OUTSIDE_LIST" ] && echo "OUTSIDE_SCOPE_FILES=$OUTSIDE_LIST"
      echo "--- build (tail) ---"
      tail -5 "$WORK/r7.build.log"
      echo "--- targeted test (tail) ---"
      tail -8 "$WORK/r7.targeted.log"
      echo "--- compile sweep (tail) ---"
      tail -12 "$WORK/r7.sweep.log"
    } > "$LOG" 2>&1
    require_tokens "$LOG" \
      'GO_BUILD_EXIT=0' 'TARGETED_TEST_EXIT=0' 'COMPILE_SWEEP_EXIT=0' \
      'DIFF_FILES_OUTSIDE_SCOPE=0' || RC=1
    ;;

esac

DEST="$OUT_DIR/$NAME"
cp "$LOG" "$DEST"
echo "WROTE:$DEST"
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)"
exit 0
