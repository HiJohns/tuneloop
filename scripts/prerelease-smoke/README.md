# 预生产发布冒烟（prerelease-smoke）

每次 `make release`（预生产部署）后跑一遍，**90 秒**完成「服务活着 / 版本对 / 路由在 / 鉴权对 / 页面能渲染」的自动核验。

> 定位：**发布后冒烟**，不是业务验收。API 全部 stub（`smoke.mjs`）或不带账号（`api-smoke.sh`），
> 因此**验不出业务正确性**（下单金额、支付回调、库存扣减等仍需真实账号 + 业务数据，见文末「不覆盖」）。

## 1. API / 服务冒烟（无账号依赖）

```bash
# 在能访问预生产后端的主机上跑（cadenza 内网可用 localhost:5563）
ssh cadenza "bash -s" < scripts/prerelease-smoke/api-smoke.sh
# 或本机有隧道时：
bash scripts/prerelease-smoke/api-smoke.sh http://localhost:5563 https://preweb.cadenzayueqi.com
```

**判定项**

| 组 | 断言 |
|---|---|
| 版本 | `/api/config` 的 `code=20000`，并打印 `version` / `build`（与发布包比对） |
| 公开端点 | `/api/public/instruments` → 200 |
| 鉴权 | `/api/instruments`、`/api/merchants`、`/api/merchant/self`、`/api/staff`、`/api/sites/tree`、`/api/admin/transit-sites`、`/api/admin/iam-orphans`、`/api/users/me`、`/api/categories`、`/api/common/sites` → **401**（不是 404/500：404 说明路由丢了，500 说明鉴权链路炸了） |
| 可选鉴权 | `/api/orders` 匿名必须「401 或 200 且 `total=0`」（**不得**返回数据） |
| 路由完整性 | 未知路由 → 404 |
| 静态资源 | PC/H5 HTML 200；HTML 引用的 PC JS 资源 200 |
| 延迟 | `/api/config` < 1s |

**输出**：逐项 `KEY=PASS/FAIL(...)` + `RESULT: PASS|FAIL (FAILURES=n)`；exit 0/1。

## 2. 页面渲染冒烟（Playwright）

```bash
# 依赖（可选、不入 package.json）：
cd /tmp/opencode/pw-smoke && npm i playwright-core
export PW_MODULE_DIR=/tmp/opencode/pw-smoke   # ESM 不认 NODE_PATH，用该变量兜底解析 playwright-core

node scripts/prerelease-smoke/smoke.mjs                     # 默认打 preweb
node scripts/prerelease-smoke/smoke.mjs --base https://preweb.cadenzayueqi.com --json /tmp/smoke.json
```

**判定**：每条路由需同时满足 200 / 非空白（正文 ≥20 字符）/ **无 uncaught `pageerror`** / 无 `[object Object]` / 无 `Failed to fetch|Load failed` 文本。

**覆盖 15 条主线**：`/`、商户管理、乐器列表、库存监控、订单列表、库管工作台、人员管理、网点管理、用户管理、商户资料、定价配置、租赁台账、审计日志、维修工单、财务配置。

**为什么值得跑**：React 渲染期抛错会被静默吞掉（回退上次渲染），表现为「页面空白/卡加载」，而构建、文案 grep、接口 200 全都正常——这类问题只有真渲染才能暴露。

**缺依赖时**：输出 `SKIP:playwright-missing` / `SKIP:chromium-missing` 并以 **exit 78** 退出；**不得**据此判 PASS 或 FAIL。

## 3. 部署后日志冒烟（1 条命令）

```bash
ssh cadenza "systemctl is-active tuneloop-pre; systemctl show tuneloop-pre -p NRestarts --value; \
  sudo journalctl -u tuneloop-pre --since '10 min ago' --no-pager | grep -icE 'FATAL|panic'"
```

期望：`active` / `NRestarts` 不增长 / 计数为 `0`。

## 失败怎么处理

| 失败项 | 先看什么 |
|---|---|
| `CONFIG_CODE` / `VERSION` / `BUILD` 不符 | 部署是否真的切了软链接（`ls -l /opt/tuneloop-pre/apps/tuneloop-pre/service`）、是否被旧快照覆盖 |
| 任一 `AUTH_*` 返回 404 | 路由被删/改名 → 对照 `backend/main.go` |
| 任一 `AUTH_*` 返回 500 | 鉴权中间件或 DB 连接问题 → `journalctl -u tuneloop-pre` 找首个错误 |
| `LATENCY_OK=0` | DB 连接池/慢查询，先看 `pg_stat_activity` |
| 渲染冒烟某路由 FAIL（pageerror） | 前端接线崩溃，优先本地复现（该路由 + 同一 stub 形状），再决定回滚 |
| 整体 | 回滚：`ssh cadenza 'cd /opt/flow && ./deploy.sh <上一个包名>'` |

## 不覆盖（自动化边界）

- **业务结果**：下单金额/押金档位/支付回调/收货/归还验收/维修报价——需真实 JWT 与业务数据
- **写操作与授权类**：迁移 up/down、`--apply`、存量回填
- **weapp 真机**：无真机与体验版控制权（`make weapp-build-pre` + 手工设体验版后人工走查）
- **导出文件内容、批量操作后的 DB 读数**：需人工核对

## 变更记录

- 2026-11-30：入库（#2701）。实测基线 1.0.106 / `302b8942b`：API `FAILURES=0`，渲染 `15/15 PASS`。
  顺带修正一处手顺错误：`/api/sites` 不存在，正解为 `/api/sites/tree`、`/api/common/sites`。
