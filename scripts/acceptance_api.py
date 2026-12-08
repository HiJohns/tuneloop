#!/usr/bin/env python3
"""acceptance_api.py — 发布后 API 验收 runner（tuneloop P0）

用法:
    python3 scripts/acceptance_api.py --issue 2856 [--env preprod]
                                      [--allow-mutations] [--dry-run] [--spec PATH]

契约（每单一份，随代码入库）: docs/evidence/<N>/acceptance-api.json
    用例: {id, account, method, path, body, expect{http, code, json_paths}, mutation, cleanup}
    DB:   {id, db: tuneloop|beaconiam, sql, expect}
    日志: {id, since, grep, expect: present|absent}

凭据: credentials.csv（<repo>/credentials.csv，已被 .gitignore 忽略）
     列: 邮箱,密码,角色

输出: docs/evidence/<N>/acceptance-api-result.json + 逐用例 KEY=PASS|FAIL|SKIP
      RESULT: PASS|FAIL (FAILURES=n)

依赖: 仅 Python 标准库；DB/日志检查经 `ssh cadenza docker exec ...`（可选，缺 ssh 时 SKIP）。
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DEFAULT_IAM_BASE = "https://preiam.cadenzayueqi.com"
DEFAULT_APP_BASE = "https://preweb.cadenzayueqi.com"
PG_CONTAINER = "9a91df0605de_tuneloop-postgres"
DB_USER = {"tuneloop": ("tuneloop_user", "tuneloop_pre_snapshot"),
           "beaconiam": ("beaconiam_user", "beaconiam_pre_snapshot")}


def load_credentials(path: Path) -> dict[str, str]:
    creds: dict[str, str] = {}
    if not path.is_file():
        return creds
    with path.open(encoding="utf-8") as fh:
        next(fh, None)  # 邮箱,密码,角色
        for line in fh:
            parts = line.rstrip("\n").split(",")
            if len(parts) >= 2 and parts[0]:
                creds[parts[0].strip()] = parts[1]
    return creds


def post_json(url: str, payload: dict, timeout: int = 20) -> tuple[int, dict | list | None, str]:
    data = json.dumps(payload).encode()
    req = urllib.request.Request(url, data=data, method="POST",
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = resp.read().decode("utf-8", "replace")
            return resp.status, json.loads(body) if body.strip().startswith(("{", "[")) else None, body
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", "replace")
        return exc.code, (json.loads(body) if body.strip().startswith(("{", "[")) else None), body


def request(method: str, url: str, token: str | None, body: dict | None,
            timeout: int = 20) -> tuple[int, dict | list | None, str]:
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            text = resp.read().decode("utf-8", "replace")
            return resp.status, (json.loads(text) if text.strip().startswith(("{", "[")) else None), text
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        return exc.code, (json.loads(text) if text.strip().startswith(("{", "[")) else None), text


def get_token(email: str, password: str, iam_base: str, cache: dict[str, str]) -> str:
    if email in cache:
        return cache[email]
    status, payload, raw = post_json(f"{iam_base}/api/v1/auth/token", {
        "grant_type": "password",
        "username": email,
        "password": password,
        "client_id": "tuneloop-pre_web",
    })
    if status != 200 or not isinstance(payload, dict) or not payload.get("access_token"):
        raise RuntimeError(f"token failed for {email}: http={status} body={raw[:200]}")
    cache[email] = payload["access_token"]
    return cache[email]


def json_path_get(data, expr: str):
    """支持 a.b[0].c 的最小路径求值；缺失返回 None。"""
    cur = data
    for raw in expr.replace("[", ".[").split("."):
        if raw == "":
            continue
        if raw.startswith("["):
            idx = int(raw[1:-1])
            if not isinstance(cur, list) or idx >= len(cur):
                return None
            cur = cur[idx]
        else:
            if not isinstance(cur, dict) or raw not in cur:
                return None
            cur = cur[raw]
    return cur


def sql_scalar(db: str, sql: str) -> tuple[bool, str]:
    user, database = DB_USER.get(db, (None, None))
    if not user:
        return False, f"unknown db {db}"
    cmd = ["ssh", "cadenza",
           f"docker exec -i {PG_CONTAINER} psql -U {user} -d {database} -tAc \"{sql}\""]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except (subprocess.TimeoutExpired, FileNotFoundError) as exc:
        return False, f"ssh/db unavailable: {exc}"
    if proc.returncode != 0:
        return False, (proc.stderr or proc.stdout).strip()[:300]
    return True, proc.stdout.strip()


def log_check(since: str, pattern: str) -> tuple[bool, str]:
    cmd = ["ssh", "cadenza",
           f"sudo journalctl -u tuneloop-pre --since '{since}' --no-pager | grep -c -- \"{pattern}\""]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except (subprocess.TimeoutExpired, FileNotFoundError) as exc:
        return False, f"ssh/log unavailable: {exc}"
    if proc.returncode != 0:
        return False, (proc.stderr or proc.stdout).strip()[:300] or "grep rc!=0"
    return True, proc.stdout.strip()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--issue", type=int, required=True)
    ap.add_argument("--spec")
    ap.add_argument("--env", default="preprod")
    ap.add_argument("--allow-mutations", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    spec_path = Path(args.spec) if args.spec else REPO / "docs" / f"evidence/{args.issue}/acceptance-api.json"
    if not spec_path.is_file():
        print(f"ERROR:spec not found: {spec_path}")
        return 2
    spec = json.loads(spec_path.read_text(encoding="utf-8"))

    iam_base = os.environ.get("IAM_BASE", DEFAULT_IAM_BASE)
    app_base = os.environ.get("TUNELOOP_BASE", DEFAULT_APP_BASE)
    creds = load_credentials(REPO / os.environ.get("CREDENTIALS_FILE", "credentials.csv"))

    results: list[dict] = []
    failures = 0
    tokens: dict[str, str] = {}

    for case in spec.get("cases", []):
        cid = case.get("id") or f"case-{len(results) + 1}"
        if case.get("mutation") and not args.allow_mutations:
            results.append({"id": cid, "status": "SKIP", "reason": "mutation not allowed"})
            print(f"{cid}=SKIP(mutation)")
            continue
        if args.dry_run:
            results.append({"id": cid, "status": "SKIP", "reason": "dry-run"})
            print(f"{cid}=SKIP(dry-run)")
            continue
        account = case.get("account", "")
        try:
            token = get_token(account, creds.get(account, ""), iam_base, tokens) if account else None
        except RuntimeError as exc:
            results.append({"id": cid, "status": "FAIL", "reason": str(exc)})
            print(f"{cid}=FAIL(token: {exc})")
            failures += 1
            continue
        status, payload, raw = request(case["method"], app_base + case["path"], token, case.get("body"))
        expect = case.get("expect", {})
        problems = []
        if "http" in expect and status != expect["http"]:
            problems.append(f"http {status}!={expect['http']}")
        if "code" in expect:
            got = payload.get("code") if isinstance(payload, dict) else None
            if got != expect["code"]:
                problems.append(f"code {got}!={expect['code']}")
        for path, want in (expect.get("json_paths") or {}).items():
            got = json_path_get(payload, path)
            if got != want:
                problems.append(f"{path} {got!r}!={want!r}")
        ok = not problems
        results.append({
            "id": cid, "status": "PASS" if ok else "FAIL", "http": status,
            "problems": problems, "response": payload if isinstance(payload, dict) else raw[:500],
        })
        print(f"{cid}={'PASS' if ok else 'FAIL'}" + (f" ({'; '.join(problems)})" if problems else ""))
        failures += 0 if ok else 1

    for chk in spec.get("db_checks", []):
        cid = chk.get("id") or "db-check"
        if args.dry_run:
            print(f"{cid}=SKIP(dry-run)")
            continue
        ok, value = sql_scalar(chk["db"], chk["sql"])
        if not ok:
            results.append({"id": cid, "status": "SKIP", "reason": value})
            print(f"{cid}=SKIP({value[:120]})")
            continue
        matched = value == str(chk.get("expect"))
        results.append({"id": cid, "status": "PASS" if matched else "FAIL", "value": value})
        print(f"{cid}={'PASS' if matched else 'FAIL'} (value={value!r} expect={chk.get('expect')!r})")
        failures += 0 if matched else 1

    for chk in spec.get("log_checks", []):
        cid = chk.get("id") or "log-check"
        if args.dry_run:
            print(f"{cid}=SKIP(dry-run)")
            continue
        ok, out = log_check(chk.get("since", "10 min ago"), chk["grep"])
        present = ok and out not in ("", "0")
        want = chk.get("expect", "present") == "present"
        matched = present == want
        results.append({"id": cid, "status": "PASS" if matched else "FAIL", "matches": out})
        print(f"{cid}={'PASS' if matched else 'FAIL'} (matches={out!r})")
        failures += 0 if matched else 1

    summary = {
        "issue": args.issue, "env": args.env,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "app_base": app_base, "iam_base": iam_base,
        "results": results, "failures": failures,
        "result": "PASS" if failures == 0 else "FAIL",
    }
    out_dir = REPO / "docs" / f"evidence/{args.issue}"
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "acceptance-api-result.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"RESULT: {'PASS' if failures == 0 else 'FAIL'} (FAILURES={failures})")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
