#!/usr/bin/env python3
"""Inspect or initialize the release Dashboard Issue.

The actual state is maintained by scripts/prerelease_core.py and
scripts/release_prod.py through the Dashboard class in release_lib.py.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_lib import Dashboard, ReleaseError, default_repo, Logger  # noqa: E402


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default="")
    ap.add_argument("--apply", action="store_true", help="create the dashboard issue if missing")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()
    repo = args.repo or default_repo()
    try:
        d = Dashboard.ensure(repo, create=args.apply)
        if d is None:
            print("DASHBOARD=missing")
            return 0
        if args.apply:
            # Re-save once to make sure initial body format is normalized.
            d.save()
        if args.json:
            print(json.dumps({
                "number": d.number,
                "url": f"https://github.com/HiJohns/tuneloop/issues/{d.number}",
                "state": d.state,
                "prerelease_rows": d.prerelease_rows,
                "release_rows": d.release_rows,
                "body": d.body,
            }, ensure_ascii=False, indent=2))
        else:
            print(f"DASHBOARD=#{d.number}")
            print(f"PRERELEASE_ROWS={len(d.prerelease_rows)}")
            print(f"RELEASE_ROWS={len(d.release_rows)}")
            print(f"STATE={json.dumps(d.state, ensure_ascii=False, sort_keys=True)}")
        return 0
    except ReleaseError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
