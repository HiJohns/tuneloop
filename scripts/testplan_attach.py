#!/usr/bin/env python3
"""testplan-attach.py — 把 status:readyForConfirm 的 Issue 编入 testPlan（约定见 docs/ops/testplan-convention.md）

用法:
    python3 scripts/testplan_attach.py --repo DIR [--apply] [--json]
                                       [--since ISO8601] [--max-items 10] [--max-age-days 7]

默认 dry-run。行为：
  1. 取 open 且带 `status:readyForConfirm` 的 Issue（旧 bare `readyForConfirm` 已废弃）（排除 testPlan）；
  2. 已在任一 open 计划 `<!-- testplan-items -->` / Refs 中的跳过（幂等）；
  3. 按「平台 → 主题桶」分组：api/pc/weapp 同 key 才合并；ops/ext 按平台合并；
     组内 <3 项时并入 `<platform>-mixed`（api 兜底为 api-ungrouped）；
  4. 有同 key 的 open 计划且 items<max 且 ≤max_age_days → 追加；否则新建
     `[TestPlan] <key> <YYYY-MM-DD>`（label 仅 testPlan）；
  5. 原单加 `grouped`（保留已有 status:readyForConfirm 状态），并留一条并入评论。

约定：docs/ops/testplan-convention.md（本脚本由 `/prerelease` 与 `scripts/testplan_result.py` 共用）。
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

PLATFORMS = ("api", "pc", "weapp", "ops", "ext")

TOPIC_RULES: list[tuple[str, str]] = [
    (r"iam[_-]?sub|iam 主体|IAM 主体|unbind|bind|permission|权限|归属|attribution|"
     r"performSiteTransfer|transfer|中转|membershipAttribution", "iam-subject"),
    (r"instrument|乐器|报价|quote|租价|rent-setting|pricing|价格", "instruments"),
    (r"payscore|credit|评测|信用|免押|deposit", "payscore"),
    (r"注销|delete|account|注册|register|password|密码|二次确认", "account"),
    (r"order|订单|结算|settlement|退款|refund", "orders"),
    (r"id[-_ ]?photo|证件|核身|实名|face|人脸", "identity"),
    (r"technician|维修师|tech[-_ ]?list|布局|layout|页面|UI|样式", "ui"),
    (r"migrate|迁移|migration|backfill|回填|reconcile|脚本|SQL|数据库|DB|psql|运维", "ops-script"),
]


def run(cmd: list[str], check: bool = True) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if check and proc.returncode != 0:
        raise RuntimeError(f"command failed: {' '.join(cmd)}\n{proc.stderr[:500]}")
    return proc.stdout


def gh_json(args: list[str]):
    return json.loads(run(["gh", *args]) or "null")


def classify(issue: dict) -> tuple[str, str]:
    title = issue.get("title") or ""
    body = issue.get("body") or ""
    labels = {l["name"] for l in issue.get("labels", [])}
    api_re = r"\b(GET|POST|PUT|DELETE|PATCH|HEAD)\s+/api/|/api/|端点|接口|endpoint|handler"

    if "needs-env" in labels or re.search(r"外部|external|beaconiam#|微信后台|腾讯云|e证通|商务准入", title, re.I):
        platform = "ext"
    elif re.match(r"\[Ops(?![a-zA-Z])", title):
        if re.search(r"小程序|weapp|体验版|真机", title, re.I):
            platform = "weapp"
        elif re.search(r"\bPC\b|preweb|浏览器", title, re.I):
            platform = "pc"
        else:
            platform = "ops"
    elif re.search(api_re, title, re.I):
        platform = "api"
    elif re.search(r"migrate|迁移|migration|脚本|backfill|回填|数据库|SQL|psql|DB|运维", title, re.I):
        platform = "ops"
    elif re.search(r"frontend-mobile|pages-weapp|Taro", body, re.I):
        platform = "weapp"
    elif re.search(r"frontend-pc|preweb", body, re.I):
        platform = "pc"
    elif re.search(r"小程序|weapp|体验版|真机", body, re.I):
        platform = "weapp"
    elif re.search(api_re, body, re.I):
        platform = "api"
    elif re.search(r"\bPC\b|浏览器|页面|布局|样式|React|Antd", title, re.I):
        platform = "pc"
    elif re.search(r"迁移|migration|migrate|backfill|回填|reconcile|脚本|数据库|DB|psql|运维|SQL", body, re.I):
        platform = "ops"
    else:
        platform = "api"

    topic = "mixed"
    for pattern, name in TOPIC_RULES:
        if re.search(pattern, title, re.I) or re.search(pattern, body, re.I):
            topic = name
            break
    if platform in ("ops", "ext"):
        topic = "mixed"
    return platform, topic


def plan_items(body: str) -> list[int]:
    m = re.search(r"<!--\s*testplan-items:\s*([0-9, ]*)\s*-->", body or "")
    if m:
        return [int(x) for x in re.findall(r"\d+", m.group(1))]
    items = [int(x) for x in re.findall(r"^\s*-\s*\[\s*\]\s*#(\d+)", body or "", re.M)]
    if items:
        return items
    m = re.search(r"##\s*Refs\s*\n+([^\n]+)", body or "")
    if m:
        return [int(x) for x in re.findall(r"#(\d+)", m.group(1))]
    return []


def plan_key(title: str) -> str:
    m = re.match(r"\[TestPlan\]\s+(\S+)\s+\d{4}-\d{2}-\d{2}", title or "")
    return m.group(1) if m else ""


def plan_date(title: str) -> datetime | None:
    m = re.search(r"(\d{4}-\d{2}-\d{2})", title or "")
    if not m:
        return None
    try:
        return datetime.strptime(m.group(1), "%Y-%m-%d").replace(tzinfo=timezone.utc)
    except ValueError:
        return None


def expectation(issue: dict) -> str:
    body = issue.get("body") or ""
    m = re.search(r"(?:验收口径|期望|验收)\s*[:：]\s*(.{0,180})", body, re.S)
    if m:
        line = " ".join(m.group(1).split())
        return line[:160]
    return (issue.get("title") or "")[:120]


def checklist_block(issues: list[dict]) -> str:
    lines = []
    for it in issues:
        platform, _ = classify(it)
        mode = {"api": "auto", "pc": "human", "weapp": "human", "ops": "ops", "ext": "ops"}.get(platform, "human")
        evidence = {
            "api": "curl/响应体 + 断言结果（可用 acceptance_api.py）",
            "pc": "真实浏览器截图 + Network 响应",
            "weapp": "真机截图/录屏 + 版本号",
            "ops": "命令回执 + 改动前后查询",
            "ext": "外部单号/回执",
        }.get(platform, "截图/日志")
        lines.append(
            f"- [ ] #{it['number']} {it['title']}\n"
            f"  - 验收方式：{mode}\n"
            f"  - 期望：{expectation(it)}\n"
            f"  - 证据：{evidence}"
        )
    return "\n".join(lines)


def make_body(key: str, issues: list[dict]) -> str:
    platform = next((p for p in PLATFORMS if key.startswith(p)), "api")
    platform_label = {
        "api": "curl / 后端 API", "pc": "PC 浏览器（preweb）", "weapp": "weapp 真机 / H5",
        "ops": "DB / 运维（cadenza）", "ext": "外部依赖",
    }.get(platform, platform)
    prereq = {
        "api": "预生产 preweb + 对应角色 token（只读优先；mutation 需夹具与还原）",
        "pc": "preweb + 对应角色账号（多组织/单组织按项说明）",
        "weapp": "预生产体验版 + 真机（iOS/Android 按项说明）",
        "ops": "cadenza 访问 + Owner 授权（写操作逐项确认）",
        "ext": "外部单号/回执（不可判 PASS/FAIL 时走 SKIP[external]）",
    }.get(platform, "-")
    nums = ",".join(str(i["number"]) for i in issues)
    refs = " ".join(f"#{i['number']}" for i in issues)
    minutes = min(60, max(15, len(issues) * 6))
    return f"""## 测试计划：{key}

- 平台：{platform_label}
- 预计耗时：{minutes} 分钟
- 前置：{prereq}
- 来源：{len(issues)} 个 status:readyForConfirm 单

<!-- testplan-items: {nums} -->

## 数据准备

- 账号/角色/组织：按各条目所需角色准备（见清单）
- 夹具/种子数据：只读优先；需写入的条目使用一次性夹具并在测后清理
- 期望初始状态：按原单「期望」逐条核对
- 准备验证命令：执行前确认预生产 `/api/config` 版本与本计划来源一致
- 测后还原：删除一次性夹具/恢复角色，禁止留下脏数据

## 配置准备

| 配置项 | 当前值 | 需要值 | 提供方 | 验证方式 |
|---|---|---|---|---|
| 预生产版本 | 见 `/api/config` | 含本批 fix 的构建 | 发布执行人 | `curl /api/config` |

## 阻塞分类

- 配置缺失（可补）→ 写出补齐步骤与责任人，**不作为 SKIP**
- 数据缺失 → 归入「数据准备」，**不作为 SKIP**
- 代码未部署 → 先部署再测，**不作为 SKIP**
- 外部依赖（本系统无法提供）→ 可 `SKIP[external]`，须附外部单号/回执与 Owner 确认

## 清单

{checklist_block(issues)}

## 结果

测试完成后在本单评论 `## Test Results`，然后执行 `/prerelease result <本单号> apply`。

## Refs

{refs}
"""


def append_body(body: str, issues: list[dict]) -> str:
    nums = [i["number"] for i in issues]
    m = re.search(r"(<!--\s*testplan-items:\s*)([0-9, ]*)(\s*-->)", body or "")
    if m:
        existing = [int(x) for x in re.findall(r"\d+", m.group(2))]
        merged = existing + [n for n in nums if n not in existing]
        marker = f"{m.group(1)}{','.join(str(n) for n in merged)}{m.group(3)}"
        body = body[:m.start()] + marker + body[m.end():]
    block = checklist_block(issues)
    if "## 结果" in body:
        body = body.replace("## 结果", f"{block}\n\n## 结果", 1)
    else:
        body = body.rstrip() + "\n\n" + block + "\n"
    refs = " ".join(f"#{n}" for n in nums)
    if "## Refs" in body:
        body = body.rstrip() + "\n" + refs + "\n"
    else:
        body = body.rstrip() + f"\n\n## Refs\n\n{refs}\n"
    src = re.search(r"来源：\d+ 个 (?:status:)?readyForConfirm 单", body)
    if src:
        total = len(set(plan_items(body)))
        body = body.replace(src.group(0), f"来源：{total} 个 status:readyForConfirm 单", 1)
    return body


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=".")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--since", default="")
    ap.add_argument("--max-items", type=int, default=10)
    ap.add_argument("--max-age-days", type=int, default=7)
    args = ap.parse_args()

    repo = str(Path(args.repo).resolve())
    issues = gh_json(["issue", "list", "--state", "open", "--limit", "1000",
                      "--json", "number,title,body,labels,updatedAt,createdAt"])
    plans = [i for i in issues if "testPlan" in {l["name"] for l in i.get("labels", [])}]

    in_plan: set[int] = set()
    for p in plans:
        in_plan.update(plan_items(p.get("body", "")))

    candidates = []
    for it in issues:
        labels = {l["name"] for l in it.get("labels", [])}
        if "testPlan" in labels:
            continue
        if "status:readyForConfirm" not in labels:
            continue
        other_status = {l for l in labels if l.startswith("status:")} - {"status:readyForConfirm"}
        if other_status:
            continue
        if it["number"] in in_plan:
            continue
        if args.since and it.get("updatedAt", "") < args.since:
            continue
        candidates.append(it)

    if not candidates:
        print("NO_CANDIDATES")
        return 0

    # 分组：平台/主题
    buckets: dict[str, list[dict]] = {}
    for it in candidates:
        platform, topic = classify(it)
        key = f"{platform}-{topic}"
        buckets.setdefault(key, []).append(it)

    # <3 项的组并入 <platform>-mixed（api 为 api-ungrouped）
    merged: dict[str, list[dict]] = {}
    for key, items in buckets.items():
        platform = key.split("-", 1)[0]
        if len(items) < 3 and not (platform in ("ops", "ext")):
            fallback = f"{platform}-ungrouped" if platform == "api" else f"{platform}-mixed"
            merged.setdefault(fallback, []).extend(items)
        else:
            merged.setdefault(key, []).extend(items)

    plans_by_key: dict[str, list[dict]] = {}
    for p in plans:
        plans_by_key.setdefault(plan_key(p.get("title", "")), []).append(p)

    now = datetime.now(timezone.utc)
    created, appended, attached = [], [], []
    for key in sorted(merged):
        items = sorted(merged[key], key=lambda x: x["number"])
        platform = key.split("-", 1)[0]
        target = None
        # ops/ext 允许同平台复用；其余要求同 key
        pool = plans_by_key.get(key, [])
        if platform in ("ops", "ext"):
            prefs = []
            if platform == "ops":
                text = "\n".join((i.get("title") or "") + "\n" + (i.get("body") or "") for i in items)
                if re.search(r"预生产|preprod|cadenza|快照|snapshot", text, re.I):
                    prefs.append("prerelease")
                if re.search(r"\b生产\b|宿主|host|production", text, re.I):
                    prefs.append("host-prod")
            candidates_plans = []
            for p in plans:
                pk = plan_key(p.get("title", ""))
                if not pk.startswith(platform + "-"):
                    continue
                if len(plan_items(p.get("body", ""))) >= args.max_items:
                    continue
                d = plan_date(p.get("title", ""))
                if d is not None and (now - d).days > args.max_age_days:
                    continue
                score = 0
                for i, pref in enumerate(prefs):
                    if pref in pk:
                        score = len(prefs) - i + 1
                candidates_plans.append((score, p))
            if candidates_plans:
                candidates_plans.sort(key=lambda x: x[0], reverse=True)
                pool = [candidates_plans[0][1]]
        for p in pool:
            if len(plan_items(p.get("body", ""))) < args.max_items:
                d = plan_date(p.get("title", ""))
                if d is None or (now - d).days <= args.max_age_days:
                    target = p
                    break
        remaining = args.max_items - (len(plan_items(target.get("body", ""))) if target else 0)
        chunks = []
        if target is not None and remaining > 0:
            chunks.append(items[:remaining])
            rest = items[remaining:]
        else:
            rest = items
        for i in range(0, len(rest), args.max_items):
            chunks.append(rest[i:i + args.max_items])
        for chunk in chunks:
            if target is not None and len(plan_items(target.get("body", ""))) < args.max_items:
                if args.apply:
                    body = append_body(target.get("body", ""), chunk)
                    fp = Path("/home/coder/var/tmp") / f"testplan-{target['number']}.md"
                    fp.parent.mkdir(parents=True, exist_ok=True)
                    fp.write_text(body, encoding="utf-8")
                    run(["gh", "issue", "edit", str(target["number"]), "--body-file", str(fp)])
                    run(["gh", "issue", "comment", str(target["number"]), "--body",
                         "追加测试项：" + "、".join(f"#{i['number']}" for i in chunk)])
                appended.append((target["number"], [i["number"] for i in chunk]))
                target = None  # 下一块另开计划，避免超限
            else:
                suffix = ""
                existing_titles = {p.get("title", "") for p in plans}
                base_title = f"[TestPlan] {key} {now.strftime('%Y-%m-%d')}"
                for letter in ("", "-b", "-c", "-d", "-e"):
                    cand = base_title if not letter else f"[TestPlan] {key}{letter} {now.strftime('%Y-%m-%d')}"
                    if cand not in existing_titles:
                        title = cand
                        break
                else:
                    title = base_title + "-z"
                body = make_body(key, chunk)
                if args.apply:
                    fp = Path("/home/coder/var/tmp") / f"testplan-new-{key}-{chunk[0]['number']}.md"
                    fp.parent.mkdir(parents=True, exist_ok=True)
                    fp.write_text(body, encoding="utf-8")
                    out = run(["gh", "issue", "create", "--title", title,
                               "--label", "testPlan", "--body-file", str(fp)])
                    num = int(re.search(r"/issues/(\d+)", out).group(1))
                else:
                    num = 0
                created.append((num, key, [i["number"] for i in chunk]))
    # 原单标记
    for key in sorted(merged):
        for it in merged[key]:
            if not args.apply:
                continue
            run(["gh", "issue", "edit", str(it["number"]), "--add-label", "grouped"])
            run(["gh", "issue", "comment", str(it["number"]), "--body",
                 "已并入测试计划（见对应 `[TestPlan]` 单）；结果由 `/prerelease result` 处理。"])
            attached.append(it["number"])

    result = {
        "candidates": [i["number"] for i in candidates],
        "created": [{"plan": n, "key": k, "items": items} for n, k, items in created],
        "appended": [{"plan": n, "items": items} for n, items in appended],
        "attached": attached,
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        for n, k, items in created:
            print(f"CREATE {k} plan={n if n else 'DRY'} items={','.join(map(str, items))}")
        for n, items in appended:
            print(f"APPEND plan={n} items={','.join(map(str, items))}")
        print(f"RESULT created={len(created)} appended={len(appended)} candidates={len(candidates)} applied={int(args.apply)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
