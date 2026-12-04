#!/usr/bin/env bash
# check-doc-paths-3018.sh — fence first-line path gate for docs/spec/ui/ui.md (#3018)
#
# Background (#3018): `docs/spec/ui/ui.md` carried 11 fenced code examples whose
# first line names a file path. Two were real (§3.4/§3.5 menu owners, fixed by
# #3001); nine pointed at files that do not exist, so readers treated
# unimplemented design drafts (§3.6 PricingMatrix, §3.7 AssetTrail, §3.8 AssetsMap,
# §3.9 ShadowUserBadge, §4.2 AssetCard ×2, §4.3 OwnershipProgressBar ×2) and one
# stale as-built path (§3.3 Dashboard) as real code coordinates.
#
# Contract (Accepted Plan #3018 Rev 1, Decision Lock D1):
#   a fence first line that names a file path must either
#     (a) resolve in the fix-commit tree (`git cat-file -e`), or
#     (b) carry `doc-example: illustrative` plus a reason (`未实现` / `已废弃`)
#         and a `需求来源：` reference.
#
#   r1  HEAD fence inventory + semantic landing points
#   r2  red/green: the same scanner on the fix parent (9 unresolved) vs HEAD (0)
#   r3  scope guard: no product code, only the declared doc face, #3001 untouched,
#       the six phantom component/page directories still absent
#
# Usage: check-doc-paths-3018.sh r1|r2|r3 [--doc PATH] [--out-dir DIR] [--base REF]
# Defaults: --doc docs/spec/ui/ui.md, --out-dir docs/evidence/3018.
# Every artifact starts with `# build=<v> # commit=<sha> # dirty=<bool>` and ends
# with `# RESULT=PASS|FAIL`. Exit 0 = PASS, 1 = FAIL, 2 = usage/infrastructure.
set -uo pipefail

MODE=""
DOC="docs/spec/ui/ui.md"
OUT_DIR="docs/evidence/3018"
BASE_REF=""

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    r1|r2|r3) MODE="$1"; shift ;;
    --doc) DOC="${2:-}"; shift 2 ;;
    --out-dir) OUT_DIR="${2:-}"; shift 2 ;;
    --base) BASE_REF="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[ -n "$MODE" ] || { usage >&2; exit 2; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR:not a git repository" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd -P)" || exit 2
cd "$ROOT" || exit 2

case "$DOC" in /*) DOC_ABS="$DOC" ;; *) DOC_ABS="$ROOT/${DOC#./}" ;; esac
case "$OUT_DIR" in /*) OUT_ABS="$OUT_DIR" ;; *) OUT_ABS="$ROOT/${OUT_DIR#./}" ;; esac
[ -f "$DOC_ABS" ] || { echo "ERROR:doc not found: $DOC" >&2; exit 2; }

case "$MODE" in
  r1) ARTIFACT="R1-ui-fences.txt" ;;
  r2) ARTIFACT="R2-baseline-red.txt" ;;
  r3) ARTIFACT="R3-scope-guard.txt" ;;
esac

HEAD_SHA="$(git rev-parse HEAD)"
BUILD="1.0.$(git rev-parse --short HEAD)"
mkdir -p "$ROOT/tmp"
DIRTY_LINES="$(git status --porcelain 2>/dev/null | grep -Ev '^(..|\?\?) (docs/evidence/3018/|tmp/)' || true)"
if [ -n "$DIRTY_LINES" ]; then DIRTY=true; else DIRTY=false; fi
PROVENANCE="# build=$BUILD # commit=$HEAD_SHA # dirty=$DIRTY"

BODY="$(mktemp "$ROOT/tmp/doc3018-${MODE}.XXXXXX")"
trap 'rm -f "$BODY"' EXIT

RC=0
{
  printf '%s\n' "$PROVENANCE"
  printf '# issue=3018 mode=%s doc=%s head=%s\n\n' "$MODE" "${DOC#"$ROOT"/}" "$(git rev-parse --short HEAD)"
  python3 - "$MODE" "$DOC_ABS" "$DOC" "$BASE_REF" <<'PY'
import re
import subprocess
import sys

mode, doc_abs, doc_rel, base_ref = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]

TOKEN_RE = re.compile(r"[A-Za-z0-9_@./-]+\.(?:jsx|tsx|js|ts|mjs|wxml|html)\b")
ILLUSTRATIVE = "doc-example: illustrative"
PHANTOM = [
    "frontend-pc/src/pages/PricingMatrix",
    "frontend-pc/src/pages/AssetTrail",
    "frontend-pc/src/pages/AssetsMap",
    "frontend-pc/src/components/ShadowUserBadge",
    "frontend-pc/src/components/AssetCard",
    "frontend-pc/src/components/OwnershipProgressBar",
]
PRODUCT_PREFIXES = ("frontend-pc/", "frontend-mobile/", "backend/")
ALLOWED_PREFIXES = ("docs/evidence/3018/",)
ALLOWED_EXACT = {"docs/spec/ui/ui.md", "scripts/check-doc-paths-3018.sh"}


def git(*args):
    res = subprocess.run(["git", *args], capture_output=True, text=True)
    return res.returncode, res.stdout, res.stderr


def text_at(ref, path):
    rc, out, _ = git("show", f"{ref}:{path}")
    return out if rc == 0 else None


def path_exists(ref, path):
    rc, _, _ = git("cat-file", "-e", f"{ref}:{path}")
    return rc == 0


def parse_fences(text):
    fences = []
    in_fence = False
    section = ""
    cur = None
    first = True
    for lineno, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("```"):
            if not in_fence:
                in_fence = True
                first = True
                cur = {"open": lineno, "section": section, "first_line": "", "head": []}
            else:
                in_fence = False
                if cur is not None:
                    fences.append(cur)
                cur = None
            continue
        if not in_fence:
            m = re.match(r"^#{2,4}\s+(.*)$", line)
            if m:
                section = m.group(1).strip()
            continue
        if first:
            cur["first_line"] = line.strip()
            first = False
        if len(cur["head"]) < 3:
            cur["head"].append(line.strip())
    return fences


def classify(fence, ref):
    first = fence["first_line"]
    head = "\n".join(fence["head"])
    toks = TOKEN_RE.findall(first)
    if ILLUSTRATIVE in head:
        reasoned = ("未实现" in head or "已废弃" in head) and "需求来源：" in head
        return "illustrative", toks, reasoned, []
    if not toks:
        return "prose", [], True, []
    missing = [t for t in toks if not path_exists(ref, t)]
    return ("unresolved" if missing else "real"), toks, True, missing


def scan(text, ref):
    rows = []
    for idx, fence in enumerate(parse_fences(text), 1):
        kind, toks, reasoned, missing = classify(fence, ref)
        rows.append({
            "n": idx,
            "section": fence["section"],
            "first_line": fence["first_line"],
            "kind": kind,
            "tokens": toks,
            "reasoned": reasoned,
            "missing": missing,
        })
    return rows


def r1(doc_path):
    text = open(doc_path, encoding="utf-8").read()
    rows = scan(text, "HEAD")
    counted = [r for r in rows if r["kind"] in ("real", "illustrative", "unresolved")]
    total = len(counted)
    real = sum(1 for r in counted if r["kind"] == "real")
    illustrative = sum(1 for r in counted if r["kind"] == "illustrative")
    unresolved = sum(1 for r in counted if r["kind"] == "unresolved")
    unreasoned = sum(1 for r in counted if r["kind"] == "illustrative" and not r["reasoned"])

    for row in counted:
        detail = ",".join(row["missing"]) if row["missing"] else " ".join(row["tokens"])
        print(f"FENCE={row['n']} SECTION={row['section']} KIND={row['kind']} RESULT={row['kind']} {detail}")

    parse_suspect = 1 if total < 9 else 0

    print(f"UI_FENCE_TOTAL={total}")
    print(f"UI_FENCE_PARSE_SUSPECT={parse_suspect}")
    print(f"UI_FENCE_REAL_PATHS={real}")
    print(f"UI_FENCE_ILLUSTRATIVE={illustrative}")
    print(f"UI_FENCE_UNRESOLVED={unresolved}")
    print(f"UI_ILLUSTRATIVE_UNREASONED={unreasoned}")

    # §3.3 must point at the real Dashboard page.
    sec_303 = " ".join(
        r["first_line"] for r in counted if r["section"].startswith("3.3 ")
    )
    ui_303 = 1 if (
        "frontend-pc/src/pages/Dashboard.jsx" in sec_303
        and path_exists("HEAD", "frontend-pc/src/pages/Dashboard.jsx")
    ) else 0
    print(f"UI_303_ASBUILT_PATH={ui_303}")

    # 6 designed sections whose first fence is marked illustrative.
    want = ("3.6 ", "3.7 ", "3.8 ", "3.9 ", "4.2 ", "4.3 ")
    marked = set()
    for prefix in want:
        first = next((r for r in counted if r["section"].startswith(prefix)), None)
        if first is not None and first["kind"] == "illustrative" and first["reasoned"]:
            marked.add(prefix.strip())
    print(f"UI_MARKED_SECTIONS={len(marked)}")

    sec_37 = " ".join(
        r["first_line"] for r in counted if r["section"].startswith("3.7 ")
    )
    print(f"UI_37_SUPERSEDED={1 if 'ActivityLogTab' in sec_37 else 0}")

    design_note = any(
        "原子组件" in line and "未实现" in line and "设计稿" in line
        for line in text.splitlines()
    )
    print(f"UI_41_DESIGN_ONLY_NOTE={1 if design_note else 0}")

    header = "\n".join(text.splitlines()[:40])
    rule = 1 if (ILLUSTRATIVE in header and "fence" in header) else 0
    print(f"UI_RULE_DOCUMENTED={rule}")

    ok = (
        total == 11
        and parse_suspect == 0
        and real == 3
        and illustrative == 8
        and unresolved == 0
        and unreasoned == 0
        and ui_303 == 1
        and len(marked) == 6
        and "ActivityLogTab" in sec_37
        and design_note
        and rule == 1
    )
    print(f"R1_OK={1 if ok else 0}")
    return 0 if ok else 1


def fix_parent():
    rc, out, _ = git("log", "--format=%H", "--grep=^fix(issue-3018)", "-1")
    fix = out.strip() if rc == 0 else ""
    if not fix:
        rc, out, _ = git("log", "--format=%H", "--grep=issue-3018", "--reverse")
        fix = out.splitlines()[0].strip() if rc == 0 and out.strip() else ""
    if not fix:
        return "", "", "none"
    rc, out, _ = git("rev-parse", f"{fix}^")
    return fix, out.strip(), "parent"


def r2():
    fix, base, kind = fix_parent()
    if base_ref:
        rc, out, _ = git("rev-parse", base_ref)
        cand = out.strip() if rc == 0 else ""
        base = cand
        kind = "parent" if cand and fix and cand == _parent_of(fix) else ("explicit" if cand else "none")
    if not base:
        print("R2_BASE_KIND=none")
        print("R2_BASE_FENCE_UNRESOLVED=-1")
        print("R2_BASE_ILLUSTRATIVE=-1")
        print("R2_HEAD_FENCE_UNRESOLVED=-1")
        print("R2_RED_GREEN=0")
        print("R2_OK=0")
        return 1

    base_text = text_at(base, doc_rel)
    head_text = text_at("HEAD", doc_rel)
    if base_text is None or head_text is None:
        print(f"R2_BASE_KIND={kind}")
        print("R2_BASE_FENCE_UNRESOLVED=-1")
        print("R2_BASE_ILLUSTRATIVE=-1")
        print("R2_HEAD_FENCE_UNRESOLVED=-1")
        print("R2_RED_GREEN=0")
        print("R2_OK=0")
        return 1

    base_rows = scan(base_text, base)
    head_rows = scan(head_text, "HEAD")
    base_unresolved = sum(1 for r in base_rows if r["kind"] == "unresolved")
    base_illustrative = sum(1 for r in base_rows if r["kind"] == "illustrative")
    head_unresolved = sum(1 for r in head_rows if r["kind"] == "unresolved")
    red_green = 1 if (
        kind == "parent" and base_unresolved == 9 and base_illustrative == 0 and head_unresolved == 0
    ) else 0

    print(f"R2_BASE={base[:9]}")
    print(f"R2_BASE_KIND={kind}")
    print(f"R2_BASE_FENCE_UNRESOLVED={base_unresolved}")
    print(f"R2_BASE_ILLUSTRATIVE={base_illustrative}")
    print(f"R2_HEAD_FENCE_UNRESOLVED={head_unresolved}")
    print(f"R2_RED_GREEN={red_green}")
    ok = red_green == 1
    print(f"R2_OK={1 if ok else 0}")
    return 0 if ok else 1


def _parent_of(ref):
    rc, out, _ = git("rev-parse", f"{ref}^")
    return out.strip() if rc == 0 else ""


def r3():
    fix, base, _ = fix_parent()
    if base_ref:
        rc, out, _ = git("rev-parse", base_ref)
        base = out.strip() if rc == 0 else base
    if not base:
        base = "HEAD"
    rc, out, _ = git("diff", "--name-only", f"{base}..HEAD")
    changed = [p for p in out.splitlines() if p.strip()]

    product = sum(1 for p in changed if p.startswith(PRODUCT_PREFIXES))
    forbidden = 0
    for p in changed:
        if p in ALLOWED_EXACT:
            continue
        if any(p.startswith(pref) for pref in ALLOWED_PREFIXES):
            continue
        forbidden += 1

    touched_3001 = any(
        p == "scripts/check-doc-paths-3001.sh" or p.startswith("docs/evidence/3001/")
        for p in changed
    )
    phantom = 0
    for path in PHANTOM:
        rc, out, _ = git("ls-tree", "HEAD", "--", path)
        if rc == 0 and out.strip():
            phantom += 1

    for p in changed:
        print(f"CHANGED={p}")
    print(f"SCOPE_PRODUCT_CODE={product}")
    print(f"SCOPE_FORBIDDEN_FILES={forbidden}")
    print(f"SCOPE_3001_UNTOUCHED={0 if touched_3001 else 1}")
    print(f"UI_PHANTOM_DIRS={phantom}")
    ok = product == 0 and forbidden == 0 and not touched_3001 and phantom == 0
    print(f"R3_OK={1 if ok else 0}")
    return 0 if ok else 1


if mode == "r1":
    sys.exit(r1(doc_abs))
elif mode == "r2":
    sys.exit(r2())
elif mode == "r3":
    sys.exit(r3())
else:
    sys.exit(2)
PY
} > "$BODY" 2>&1
RC=$?

if [ "$RC" = "0" ] && [ "$DIRTY" = "false" ]; then
  printf '# RESULT=PASS\n' >> "$BODY"
else
  printf '# RESULT=FAIL\n' >> "$BODY"
  RC=1
fi
if [ "$DIRTY" = "true" ]; then
  printf '# WARN=dirty-tree\n' >> "$BODY"
fi

mkdir -p "$OUT_ABS"
cp "$BODY" "$OUT_ABS/$ARTIFACT"
cat "$BODY"
exit "$RC"
