#!/usr/bin/env python3
"""Fixture tests for migrated /testplan result (scripts/testplan_result.py)."""
from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]

FAKE_GH = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
p = Path(os.environ["FAKE_GH_STATE"])
s = json.loads(p.read_text())
args = sys.argv[1:]
Path(os.environ["FAKE_CALLS"]).open("a").write("gh " + " ".join(args) + "\n")
def save(): p.write_text(json.dumps(s, ensure_ascii=False, indent=2))
def find(n):
    for i in s["issues"]:
        if int(i["number"]) == int(n): return i
    return None
if args[:2] == ["repo", "view"]:
    print("HiJohns/tuneloop"); sys.exit(0)
if args[:2] == ["issue", "view"]:
    i = find(args[2])
    if not i: print("{}"); sys.exit(1)
    print(json.dumps(i, ensure_ascii=False)); sys.exit(0)
if args[:2] == ["issue", "comment"]:
    i = find(args[2])
    body = Path(args[args.index("--body-file")+1]).read_text() if "--body-file" in args else args[args.index("--body")+1]
    cid = s.get("next_comment", 1000); s["next_comment"] = cid + 1
    i.setdefault("comments", []).append({"body": body, "url": f"https://github.com/x/y/issues/{args[2]}#issuecomment-{cid}", "id": cid})
    save(); sys.exit(0)
if args[:2] == ["issue", "close"]:
    find(args[2])["state"] = "CLOSED"; save(); sys.exit(0)
if args[:2] == ["issue", "reopen"]:
    find(args[2])["state"] = "OPEN"; save(); sys.exit(0)
if args[:2] == ["issue", "edit"]:
    i = find(args[2]); cur = {l["name"] if isinstance(l, dict) else l for l in i.get("labels", [])}
    for idx, a in enumerate(args):
        if a == "--remove-label": cur.discard(args[idx+1])
        if a == "--add-label": cur.add(args[idx+1])
    i["labels"] = [{"name": x} for x in sorted(cur)]
    save(); sys.exit(0)
if args[:2] == ["label", "list"]:
    print(json.dumps([{"name": "status:todo"}])); sys.exit(0)
if args[:1] == ["api"]:
    print(json.dumps({"body": "## Test Results\n#1 PASS", "url": "x", "id": 1})); sys.exit(0)
print("unsupported: " + " ".join(args), file=sys.stderr); sys.exit(2)
'''


def write_exec(path: Path, content: str) -> None:
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


def main() -> int:
    tmp = Path(tempfile.mkdtemp(prefix="testplan-result-", dir="/tmp/opencode"))
    failed = False
    try:
        repo = tmp / "repo"; repo.mkdir()
        (repo / "tmp").mkdir()
        bindir = tmp / "bin"; bindir.mkdir()
        write_exec(bindir / "gh", FAKE_GH)
        reopen_log = tmp / "reopen.log"
        fake_opencode = tmp / "opencode_gh.sh"
        write_exec(fake_opencode, """#!/usr/bin/env bash
echo "$*" >> "$REOPEN_LOG"
python3 - "$2" <<'PYEOF'
import json, os, sys
from pathlib import Path
p = Path(os.environ["FAKE_GH_STATE"])
s = json.loads(p.read_text())
for i in s["issues"]:
    if int(i["number"]) == int(sys.argv[1]):
        i["state"] = "OPEN"
        labs = {l["name"] if isinstance(l, dict) else l for l in i.get("labels", [])}
        labs.discard("status:done"); labs.add("status:todo")
        i["labels"] = [{"name": x} for x in sorted(labs)]
p.write_text(json.dumps(s, ensure_ascii=False, indent=2))
PYEOF
""")
        gh_state = {
            "next_comment": 1000,
            "issues": [
                {"number": 5, "title": "[TestPlan] pc-test 2026-01-01", "state": "OPEN", "body": "<!-- testplan-items: 10,11,12,13,14 -->", "labels": [{"name": "testPlan"}], "comments": [
                    {"id": 1, "url": "u/1", "body": "## Test Results\n#10 PASS\n#11 FAIL: 按钮无反应\n#12 SKIP[external]: 等待外部\n#13 DEFER: blocked_by=#20\n#14 SKIP[config]: 缺配置\n"}
                ]},
                {"number": 10, "title": "item pass", "state": "OPEN", "body": "", "labels": [{"name": "status:readyForConfirm"}], "comments": []},
                {"number": 11, "title": "[Follow-up of #8] item fail", "state": "OPEN", "body": "Parent: #8\n", "labels": [{"name": "status:readyForConfirm"}], "comments": []},
                {"number": 12, "title": "item skip", "state": "OPEN", "body": "", "labels": [{"name": "status:readyForConfirm"}], "comments": []},
                {"number": 13, "title": "item defer", "state": "OPEN", "body": "", "labels": [{"name": "status:readyForConfirm"}], "comments": []},
                {"number": 14, "title": "item invalid skip", "state": "OPEN", "body": "", "labels": [{"name": "status:readyForConfirm"}], "comments": []},
                {"number": 8, "title": "root issue", "state": "CLOSED", "body": "", "labels": [{"name": "status:done"}], "comments": []},
                {"number": 20, "title": "blocker", "state": "OPEN", "body": "", "labels": [], "comments": []},
            ],
        }
        state_path = tmp / "gh.json"; state_path.write_text(json.dumps(gh_state, ensure_ascii=False))
        calls = tmp / "calls.log"
        env = os.environ.copy()
        env.update({
            "PATH": f"{bindir}:{env['PATH']}",
            "GH_BIN": str(bindir / "gh"),
            "FAKE_GH_STATE": str(state_path),
            "FAKE_CALLS": str(calls),
            "OPENCODE_GH_BIN": str(fake_opencode),
            "REOPEN_LOG": str(reopen_log),
        })
        def run(args):
            return subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "testplan_result.py"), "--repo", str(repo), *args],
                                  env=env, text=True, capture_output=True)
        # invalid skip must block all writes and keep plan open
        p = run(["5", "apply"])
        print("--- invalid apply ---")
        print(p.stdout, p.stderr)
        if p.returncode == 0 or "INVALID_SKIP=1" not in p.stdout:
            print("FAIL: invalid skip should block"); failed = True
        state = json.loads(state_path.read_text())
        if next(i for i in state["issues"] if i["number"] == 10)["state"] != "OPEN":
            print("FAIL: invalid skip wrote issue state"); failed = True
        # fix result comment: replace #14 with PASS in a later comment
        state["issues"][0]["comments"].append({"id": 2, "url": "u/2", "body": "## Test Results\n#14 PASS\n#11 FAIL: 按钮无反应\n"})
        state_path.write_text(json.dumps(state, ensure_ascii=False))
        p = run(["5", "apply", "--no-issue-close"])
        print("--- no-issue-close apply ---")
        print(p.stdout, p.stderr)
        if p.returncode != 0 or "PLAN_CLOSED=1" not in p.stdout or "NOOP" not in p.stdout:
            print("FAIL: no-issue-close should close plan"); failed = True
        state = json.loads(state_path.read_text())
        if next(i for i in state["issues"] if i["number"] == 5)["state"] != "CLOSED":
            print("FAIL: plan not closed"); failed = True
        if next(i for i in state["issues"] if i["number"] == 10)["state"] != "OPEN":
            print("FAIL: no-issue-close changed acceptance issue"); failed = True
        # second fixture for full apply including root reopen
        # reset plan open and state
        state["issues"][0]["state"] = "OPEN"
        state_path.write_text(json.dumps(state, ensure_ascii=False))
        # remove summary close comment? use new plan issue 6
        state["issues"].append({"number": 6, "title": "[TestPlan] pc-test2 2026-01-02", "state": "OPEN",
            "body": "<!-- testplan-items: 10,11,12,13,14 -->", "labels": [{"name": "testPlan"}], "comments": [
                {"id": 3, "url": "u/3", "body": "## Test Results\n#10 PASS\n#11 FAIL: 按钮无反应\n#12 SKIP[external]: 等待外部\n#13 DEFER: blocked_by=#20\n#14 PASS\n"}]})
        state_path.write_text(json.dumps(state, ensure_ascii=False))
        p = run(["6", "apply"])
        print("--- full apply ---")
        print(p.stdout, p.stderr)
        if p.returncode != 0 or "PLAN_CLOSED=1" not in p.stdout or "REOPENED=1" not in p.stdout:
            print("FAIL: full apply failed"); failed = True
        state = json.loads(state_path.read_text())
        by = {i["number"]: i for i in state["issues"]}
        if by[10]["state"] != "CLOSED" or by[11]["state"] != "CLOSED" or by[12]["state"] != "CLOSED" or by[13]["state"] != "OPEN":
            print("FAIL: acceptance issue dispositions wrong", {k: by[k]["state"] for k in (10, 11, 12, 13)}); failed = True
        if by[8]["state"] != "OPEN" or by[6]["state"] != "CLOSED":
            print("FAIL: root reopen or plan close wrong", by[8]["state"], by[6]["state"]); failed = True
        if not reopen_log.exists() or "reopen 8" not in reopen_log.read_text():
            print("FAIL: opencode reopen not called"); failed = True
        print("RESULT:", "FAIL" if failed else "PASS")
        return 1 if failed else 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
