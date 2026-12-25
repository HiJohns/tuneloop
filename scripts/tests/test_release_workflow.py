#!/usr/bin/env python3
"""Fixture tests for prerelease/release automation (no network/prod side effects)."""
from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import textwrap
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]


def write_exec(path: Path, content: str) -> None:
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


FAKE_GH = r'''#!/usr/bin/env python3
import json, os, sys, re
from pathlib import Path
state_path = Path(os.environ["FAKE_GH_STATE"])
state = json.loads(state_path.read_text())
calls = Path(os.environ.get("FAKE_CALLS", str(state_path) + ".calls"))
def log(args):
    with calls.open("a") as f: f.write("gh " + " ".join(args) + "\n")
args = sys.argv[1:]
log(args)
def save():
    state_path.write_text(json.dumps(state, ensure_ascii=False, indent=2))
def find_issue(n):
    for i in state["issues"]:
        if int(i["number"]) == int(n): return i
    return None
def labels_of(i): return [l["name"] if isinstance(l, dict) else l for l in i.get("labels", [])]
if args[:2] == ["repo", "view"]:
    print("HiJohns/tuneloop"); sys.exit(0)
if args[:2] == ["label", "create"]:
    sys.exit(0)
if args[:2] == ["label", "list"]:
    print("[]"); sys.exit(0)
if args[:2] == ["issue", "list"]:
    state_name = "OPEN"
    label = None
    search = None
    if "--label" in args: label = args[args.index("--label")+1]
    if "--search" in args: search = args[args.index("--search")+1]
    if "--state" in args and args[args.index("--state")+1] == "all": state_name = "ALL"
    out = []
    for i in state["issues"]:
        if state_name == "OPEN" and i.get("state","OPEN") != "OPEN": continue
        if label and label not in labels_of(i): continue
        if search:
            q = search.strip('"').split(" in:title")[0]
            if q not in i.get("title",""): continue
        out.append({k: i.get(k,"") for k in ("number","title","body","state","labels","updatedAt","createdAt")})
    print(json.dumps(out)); sys.exit(0)
if args[:2] == ["issue", "create"]:
    title = args[args.index("--title")+1]
    body_path = args[args.index("--body-file")+1]
    body = Path(body_path).read_text()
    labs = []
    if "--label" in args:
        labs.append({"name": args[args.index("--label")+1]})
    num = state.get("next", 100)
    state["next"] = num + 1
    state["issues"].append({"number": num, "title": title, "body": body, "state": "OPEN", "labels": labs, "comments": []})
    save(); print(f"https://github.com/HiJohns/tuneloop/issues/{num}"); sys.exit(0)
if args[:2] == ["issue", "edit"]:
    n = args[2]; i = find_issue(n)
    if "--body-file" in args:
        i["body"] = Path(args[args.index("--body-file")+1]).read_text()
    cur = set(labels_of(i))
    for idx, a in enumerate(args):
        if a == "--remove-label" and idx+1 < len(args):
            cur.discard(args[idx+1])
        if a == "--add-label" and idx+1 < len(args):
            if args[idx+1]: cur.add(args[idx+1])
    i["labels"] = [{"name": x} for x in sorted(cur)]
    save(); sys.exit(0)
if args[:2] == ["issue", "comment"]:
    n = args[2]; i = find_issue(n)
    if "--body-file" in args:
        body = Path(args[args.index("--body-file")+1]).read_text()
    elif "--body" in args:
        body = args[args.index("--body")+1]
    else: body = ""
    i.setdefault("comments", []).append({"body": body, "url": f"x/{state.get('next',1)}", "id": state.get("next",1)})
    save(); print("comment ok"); sys.exit(0)
if args[:2] == ["issue", "view"]:
    n = args[2]; i = find_issue(n)
    if not i:
        print("{}"); sys.exit(1)
    print(json.dumps({k: i.get(k,"") for k in ("number","title","body","state","labels","comments","updatedAt","createdAt")})); sys.exit(0)
if args[:2] == ["issue", "close"]:
    i = find_issue(args[2]); i["state"] = "CLOSED"; save(); sys.exit(0)
if args[:2] == ["issue", "reopen"]:
    i = find_issue(args[2]); i["state"] = "OPEN"; save(); sys.exit(0)
if args[:1] == ["api"]:
    sys.exit(1)
print("unsupported gh args: " + " ".join(args), file=sys.stderr); sys.exit(2)
'''

FAKE_SSH = r'''#!/usr/bin/env python3
import json, os, sys, re
from pathlib import Path
from datetime import datetime
state_path = Path(os.environ["FAKE_SSH_STATE"])
state = json.loads(state_path.read_text())
calls = Path(os.environ.get("FAKE_CALLS", str(state_path) + ".calls"))
args = sys.argv[1:]
# ssh [-o X] host command
cmd = args[-1] if args else ""
with calls.open("a") as f: f.write("ssh " + cmd + "\n")
def save(): state_path.write_text(json.dumps(state, ensure_ascii=False, indent=2))
def jcfg(env):
    e = state.get(env, {})
    healthy = e.get("healthy_cfg", True)
    return json.dumps({"code": 20000 if healthy else 50000, "data": {"version": e.get("version",""), "build": e.get("build","")}})
if cmd.startswith("bash -s"):
    sys.stdin.read()
    print("RESULT: PASS (FAILURES=0)")
    sys.exit(0)
if "curl -s --max-time 10 http://localhost:" in cmd:
    if "5563" in cmd: print(jcfg("preprod")); sys.exit(0)
    if "5558" in cmd: print(jcfg("prod")); sys.exit(0)
if "readlink -f /opt/tuneloop-pre/apps/tuneloop-pre/service" in cmd:
    e = state.get("preprod", {})
    snap = e.get("snapshot", "tuneloop-pre_20260101-000000_0000000")
    print(f"SERVICE=/opt/flow/{snap}/tuneloop-pre/service\nSNAPSHOT=/opt/flow/{snap}\nTITLE={snap}\nZIP=/opt/flow/{snap}.zip")
    sys.exit(0)
if "readlink -f /opt/tuneloop/apps/tuneloop/service" in cmd:
    e = state.get("prod", {})
    snap = e.get("snapshot", "tuneloop_20260101-000000_0000000")
    print(f"SERVICE=/opt/flow/{snap}/tuneloop/service\nSNAPSHOT=/opt/flow/{snap}\nTITLE={snap}\nZIP=/opt/flow/{snap}.zip")
    sys.exit(0)
if "systemctl is-active" in cmd:
    print("active"); sys.exit(0)
if "systemctl show" in cmd and "NRestarts" in cmd:
    print("0"); sys.exit(0)
if "journalctl" in cmd:
    if "FATAL|panic" in cmd and "grep" in cmd:
        print(state.get("fatal_log", "")); sys.exit(0)
    print(""); sys.exit(0)
if "test -f /opt/flow/" in cmd:
    print("OK"); sys.exit(0)
if "./release.sh" in cmd:
    # promote preprod snapshot/config to prod, keeping prev for rollback
    state["prod_prev"] = dict(state.get("prod", {}))
    p = state["preprod"]
    state["prod"] = {"version": p["version"], "build": p["build"], "snapshot": p["snapshot"].replace("tuneloop-pre_", "tuneloop_", 1), "healthy_cfg": p.get("healthy_cfg", True)}
    if state.get("fail_prod_after_release"):
        state["prod"]["healthy_cfg"] = False
    save(); print("PRODUCTION DEPLOYED"); sys.exit(0)
if "./deploy.sh" in cmd:
    m = re.search(r"/opt/flow/(tuneloop(?:-pre)?_[^ ]+?)\.zip", cmd)
    if m:
        if m.group(1).startswith("tuneloop-pre"):
            prev = state.get("preprod_prev")
            if prev: state["preprod"] = prev
        else:
            prev = state.get("prod_prev")
            if prev: state["prod"] = prev
        save()
    print("Deploy complete"); sys.exit(0)
print(""); sys.exit(0)
'''

FAKE_MAKE = r'''#!/usr/bin/env python3
import json, os, sys, subprocess
from pathlib import Path
args = sys.argv[1:]
target = args[0] if args else ""
cwd = Path.cwd()
calls = Path(os.environ.get("FAKE_CALLS", "/tmp/fake-calls"))
with calls.open("a") as f: f.write("make " + " ".join(args) + "\n")
def opt(name, default=""):
    for a in args:
        if a.startswith(name + "="): return a.split("=",1)[1]
    return default
ssh_state_path = Path(os.environ["FAKE_SSH_STATE"])
ssh_state = json.loads(ssh_state_path.read_text())
def save_ssh(): ssh_state_path.write_text(json.dumps(ssh_state, ensure_ascii=False, indent=2))
if target == "release":
    short = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=cwd, text=True).strip()
    version = (cwd / "VERSION").read_text().strip()
    rdir = Path(opt("RELEASE_DIR", str(cwd / "releases")))
    rdir.mkdir(parents=True, exist_ok=True)
    pkg = rdir / f"tuneloop-pre_20261225-000000_{short}.zip"
    pkg.write_text("fake-zip")
    print(f"Package: {pkg}")
    old = ssh_state.get("preprod", {})
    ssh_state["preprod_prev"] = dict(old)
    title = f"tuneloop-pre_20261225-000000_{short}"
    mode = os.environ.get("FAKE_FAIL_MODE", "")
    ssh_state["preprod"] = {
        "version": version, "build": "badbuild" if mode == "wrongbuild" else short,
        "snapshot": title, "healthy_cfg": mode != "unhealthy",
    }
    save_ssh(); sys.exit(0)
if target in ("weapp-build-pre", "weapp-build-prod"):
    ver = opt("VERSION", "v")
    rel = Path(opt("WEAPP_RELEASE_DIR", str(cwd / "releases")))
    sub = "weapp-pre" if target.endswith("-pre") else "weapp-prod"
    d = rel / sub / ver / "dist-weapp"
    d.mkdir(parents=True, exist_ok=True)
    (d / "app.js").write_text("//fake")
    print(f"Archived: {d}"); sys.exit(0)
if target in ("weapp-upload-dev", "weapp-upload-prod"):
    if os.environ.get("FAKE_WEAPP_FAIL") == "1":
        print("fake weapp upload failure", file=sys.stderr); sys.exit(1)
    print("upload ok"); sys.exit(0)
print("unsupported make target", target, file=sys.stderr); sys.exit(2)
'''


def setup_fixture(root: Path) -> dict:
    origin = root / "origin.git"
    repo = root / "repo"
    subprocess.run(["git", "init", "--bare", "-q", str(origin)], check=True)
    subprocess.run(["git", "clone", "-q", str(origin), str(repo)], check=True)
    subprocess.run(["git", "-C", str(repo), "config", "user.email", "test@example.com"], check=True)
    subprocess.run(["git", "-C", str(repo), "config", "user.name", "Test"], check=True)
    subprocess.run(["git", "-C", str(repo), "checkout", "-q", "-b", "main"], check=True)
    (repo / "VERSION").write_text("1.0.0\n")
    (repo / ".gitignore").write_text("releases/\ntmp/\n__pycache__/\n")
    (repo / "backend").mkdir()
    (repo / "backend" / "a.txt").write_text("one\n")
    (repo / "frontend-mobile" / "src").mkdir(parents=True)
    (repo / "frontend-mobile" / "src" / "Home.jsx").write_text("h1\n")
    (repo / "docs").mkdir()
    (repo / "docs" / "x.md").write_text("doc1\n")
    (repo / "scripts" / "prerelease-smoke").mkdir(parents=True)
    (repo / "scripts" / "prerelease-smoke" / "api-smoke.sh").write_text("#!/bin/sh\necho RESULT: PASS\n")
    (repo / "scripts" / "release-data-gate.sh").write_text("#!/bin/sh\necho RESULT: PASS\necho GATE_RESULT=PASS\nexit 0\n")
    (repo / "scripts" / "testplan_attach.py").write_text("#!/usr/bin/env python3\nimport os,sys\nopen(os.environ['FAKE_CALLS'],'a').write('testplan ' + ' '.join(sys.argv[1:]) + '\\n')\nprint('RESULT created=0 appended=0 candidates=0 applied=1')\n")
    (repo / "scripts" / "worktree-post-create.sh").write_text("#!/bin/sh\nexit 0\n")
    subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
    subprocess.run(["git", "-C", str(repo), "commit", "-qm", "initial"], check=True)
    main_sha = subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip()
    subprocess.run(["git", "-C", str(repo), "push", "-q", "-u", "origin", "main"], check=True)
    subprocess.run(["git", "-C", str(repo), "checkout", "-q", "-b", "develop"], check=True)
    subprocess.run(["git", "-C", str(repo), "push", "-q", "-u", "origin", "develop"], check=True)
    main_short = subprocess.check_output(["git", "-C", str(repo), "rev-parse", "--short", "HEAD"], text=True).strip()

    bindir = root / "bin"
    bindir.mkdir()
    write_exec(bindir / "gh", FAKE_GH)
    write_exec(bindir / "ssh", FAKE_SSH)
    write_exec(bindir / "make", FAKE_MAKE)

    fake_ready = root / "ready.sh"
    write_exec(fake_ready, "#!/bin/sh\necho \"ready $*\" >> \"$FAKE_CALLS\"\necho SUMMARY:ready=1\n")

    gh_state = {
        "next": 50,
        "issues": [
            {"number": 1, "title": "[Release Dashboard] tuneloop", "state": "OPEN",
             "labels": [{"name": "release-dashboard"}], "comments": []},
            {"number": 10, "title": "[Bug] test fix", "state": "OPEN",
             "labels": [{"name": "status:waitForConfirm"}], "comments": []},
        ],
    }
    # initialize dashboard body with preprod weapp state at initial main
    sys.path.insert(0, str(REPO_ROOT / "scripts"))
    from release_lib import Dashboard
    dash = Dashboard(str(repo), 1, Dashboard.initial_body())
    dash.parse()
    dash.set_weapp_state("preprod_weapp", {"version": "1.0.0-dev", "archive": "old_archive", "commit": main_sha, "frontend_version": f"1.0.{main_short}"})
    dash.render()
    gh_state["issues"][0]["body"] = dash.body
    gh_state_path = root / "gh_state.json"
    gh_state_path.write_text(json.dumps(gh_state, ensure_ascii=False, indent=2))
    ssh_state = {
        "preprod": {"version": "1.0.0", "build": main_short, "snapshot": f"tuneloop-pre_20261225-000000_{main_short}", "healthy_cfg": True},
        "prod": {"version": "0.9.0", "build": main_short, "snapshot": f"tuneloop_20261225-000000_{main_short}", "healthy_cfg": True},
    }
    ssh_state_path = root / "ssh_state.json"
    ssh_state_path.write_text(json.dumps(ssh_state, ensure_ascii=False, indent=2))
    calls = root / "calls.log"
    return {
        "root": root, "repo": repo, "bindir": bindir, "gh_state": gh_state_path,
        "ssh_state": ssh_state_path, "calls": calls, "ready": fake_ready,
        "main_short": main_short, "main_sha": main_sha,
    }


def run_core(fx: dict, script: str, args: list[str], extra_env: dict | None = None) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    env.update({
        "PATH": f"{fx['bindir']}:{env['PATH']}",
        "GH_BIN": str(fx["bindir"] / "gh"),
        "SSH_BIN": str(fx["bindir"] / "ssh"),
        "MAKE_BIN": str(fx["bindir"] / "make"),
        "READY_BIN": str(fx["ready"]),
        "FAKE_GH_STATE": str(fx["gh_state"]),
        "FAKE_SSH_STATE": str(fx["ssh_state"]),
        "FAKE_CALLS": str(fx["calls"]),
        "OPENCODE_MODEL": "test",
        "RELEASE_POLL_ATTEMPTS": "1",
        "RELEASE_POLL_INTERVAL": "0",
        "RELEASE_WORKTREE_BASE": str(fx["root"] / "wt"),
    })
    if extra_env:
        env.update(extra_env)
    return subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / script), "--repo", str(fx["repo"]), *args],
                          env=env, text=True, capture_output=True)


def add_develop_commit(fx: dict, files: dict[str, str], msg: str) -> str:
    repo = fx["repo"]
    subprocess.run(["git", "-C", str(repo), "checkout", "-q", "develop"], check=True)
    for p, content in files.items():
        path = repo / p
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
    subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
    subprocess.run(["git", "-C", str(repo), "commit", "-qm", msg], check=True)
    subprocess.run(["git", "-C", str(repo), "push", "-q", "origin", "develop"], check=True)
    return subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip()


def main() -> int:
    tmp = Path(tempfile.mkdtemp(prefix="release-test-", dir="/tmp/opencode"))
    fx = setup_fixture(tmp)
    failed = False
    try:
        # 1) code change on develop -> release main bump + deploy server + weapp
        add_develop_commit(fx, {
            "backend/a.txt": "two\n",
            "frontend-mobile/src/Home.jsx": "h2\n",
        }, "feat: code change")
        p = run_core(fx, "prerelease_core.py", ["--apply", "--skip-render-smoke", "--source", "test"])
        print("--- prerelease apply output ---")
        print(p.stdout[-2000:])
        print(p.stderr[-1000:])
        if p.returncode != 0 or "PRERELEASE_RESULT=PASS" not in p.stdout:
            print("FAIL: prerelease apply failed"); failed = True
        ssh = json.loads(fx["ssh_state"].read_text())
        if ssh["preprod"]["version"] != "1.0.1" or ssh["preprod"]["build"] == fx["main_short"]:
            print("FAIL: preprod not updated to 1.0.1/new build"); failed = True
        calls = fx["calls"].read_text()
        if "make release" not in calls or "weapp-build-pre" not in calls or "ready " not in calls or "testplan" not in calls:
            print("FAIL: missing expected calls:", calls); failed = True
        gh = json.loads(fx["gh_state"].read_text())
        dash_body = next(i["body"] for i in gh["issues"] if i["number"] == 1)
        if "1.0.1" not in dash_body or "deployed" not in dash_body or "uploaded" not in dash_body:
            print("FAIL: dashboard prerelease row missing"); failed = True
        if "1.0.1" not in subprocess.check_output(["git", "-C", str(fx["repo"]), "show", "origin/main:VERSION"], text=True):
            print("FAIL: main VERSION not bumped/pushed"); failed = True

        # 2) docs-only change -> skip build/deploy, still ready/testplan
        before_calls = fx["calls"].read_text().count("make release")
        before_ready = fx["calls"].read_text().count("ready ")
        add_develop_commit(fx, {"docs/x.md": "doc2\n"}, "docs: change")
        # make sure fake preprod build matches origin/main (first release commit)
        main_short = subprocess.check_output(["git", "-C", str(fx["repo"]), "rev-parse", "--short", "origin/main"], text=True).strip()
        ssh = json.loads(fx["ssh_state"].read_text())
        ssh["preprod"]["build"] = main_short
        fx["ssh_state"].write_text(json.dumps(ssh, ensure_ascii=False, indent=2))
        p = run_core(fx, "prerelease_core.py", ["--apply", "--skip-render-smoke", "--source", "test"])
        if p.returncode != 0 or "MODE=skip_docs_only" not in p.stdout:
            print("FAIL: docs-only did not skip:", p.stdout[-1000:], p.stderr[-500:]); failed = True
        if fx["calls"].read_text().count("make release") != before_calls:
            print("FAIL: docs-only invoked make release"); failed = True
        if fx["calls"].read_text().count("ready ") <= before_ready:
            print("FAIL: docs-only did not call ready"); failed = True

        # 3) server-only change -> weapp skipped
        # update dashboard preprod_weapp state commit to origin/main (first release) already should be; ensure
        add_develop_commit(fx, {"backend/a.txt": "three\n"}, "feat: backend only")
        before_weapp_build = fx["calls"].read_text().count("weapp-build-pre")
        p = run_core(fx, "prerelease_core.py", ["--apply", "--skip-render-smoke", "--source", "test"])
        if p.returncode != 0 or "WEAPP_ACTION=skipped (unchanged)" not in p.stdout:
            print("FAIL: server-only should skip weapp:", p.stdout[-1200:], p.stderr[-800:]); failed = True
        if fx["calls"].read_text().count("weapp-build-pre") != before_weapp_build:
            print("FAIL: server-only built weapp"); failed = True

        # 4) failure rollback -> bad health, rollback preprod, no ready, dashboard failure comment
        add_develop_commit(fx, {"backend/a.txt": "four\n"}, "feat: failing build")
        ssh_before = json.loads(fx["ssh_state"].read_text())["preprod"]
        before_ready = fx["calls"].read_text().count("ready ")
        p = run_core(fx, "prerelease_core.py", ["--apply", "--skip-render-smoke", "--source", "test"],
                     extra_env={"FAKE_FAIL_MODE": "unhealthy"})
        print("--- failure output tail ---")
        print(p.stdout[-1200:]); print(p.stderr[-800:])
        if p.returncode == 0 or "PRERELEASE_RESULT=FAIL" not in p.stdout:
            print("FAIL: failure scenario unexpectedly passed"); failed = True
        if fx["calls"].read_text().count("ready ") != before_ready:
            print("FAIL: ready called on failed release"); failed = True
        ssh_after = json.loads(fx["ssh_state"].read_text())["preprod"]
        if ssh_after["build"] != ssh_before["build"] or ssh_after["version"] != ssh_before["version"]:
            print("FAIL: preprod not rolled back:", ssh_before, ssh_after); failed = True
        gh = json.loads(fx["gh_state"].read_text())
        comments = next(i for i in gh["issues"] if i["number"] == 1).get("comments", [])
        if not any("Prerelease FAILED" in c["body"] for c in comments):
            print("FAIL: dashboard failure comment missing"); failed = True

        # 5) production release path: use a valid prerelease state then apply
        # reset failure flag not set; fix preprod to current main after failed attempt? Existing preprod matches previous release, main has failed commit; create a successful release first.
        # add another backend change and run successful prerelease
        add_develop_commit(fx, {"backend/a.txt": "five\n"}, "feat: release candidate")
        p = run_core(fx, "prerelease_core.py", ["--apply", "--skip-render-smoke", "--source", "test"])
        if p.returncode != 0:
            print("FAIL: recovery prerelease failed:", p.stdout[-1000:], p.stderr[-500:]); failed = True
        # production dry-run
        p = run_core(fx, "release_prod.py", [])
        print("--- release dry-run ---")
        print(p.stdout[-1200:]); print(p.stderr[-800:])
        if p.returncode != 0 or "RELEASE_DRY_RUN=1" not in p.stdout:
            print("FAIL: release dry-run failed"); failed = True
        # production apply
        p = run_core(fx, "release_prod.py", ["--apply", "--confirm-production", "--skip-render-smoke", "--summary", "Test release notes"])
        print("--- release apply ---")
        print(p.stdout[-1600:]); print(p.stderr[-1200:])
        if p.returncode != 0 or "RELEASE_RESULT=PASS" not in p.stdout:
            print("FAIL: release apply failed"); failed = True
        ssh = json.loads(fx["ssh_state"].read_text())
        if ssh["prod"]["build"] != ssh["preprod"]["build"]:
            print("FAIL: prod not promoted to preprod build", ssh["prod"], ssh["preprod"]); failed = True
        gh = json.loads(fx["gh_state"].read_text())
        body = next(i["body"] for i in gh["issues"] if i["number"] == 1)
        if "Test release notes" not in body or "prerelease-rows-end" not in body:
            print("FAIL: release notes not updated"); failed = True
        # prerelease table cleared
        section = body.split("## Prerelease (since last production release)")[1].split("## Release Notes")[0]
        if "1.0." in section:
            print("FAIL: prerelease table not cleared:", section); failed = True
        # weapp prod built
        if "weapp-build-prod" not in fx["calls"].read_text() or "weapp-upload-prod" not in fx["calls"].read_text():
            print("FAIL: prod weapp not built/uploaded"); failed = True

        print("RESULT:", "FAIL" if failed else "PASS")
        return 1 if failed else 0
    finally:
        if os.environ.get("KEEP_TEST_DIR") != "1":
            shutil.rmtree(tmp, ignore_errors=True)
        else:
            print("kept:", tmp)


if __name__ == "__main__":
    raise SystemExit(main())
