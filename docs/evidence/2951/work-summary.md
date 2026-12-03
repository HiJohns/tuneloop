## Work Summary — #2951 删除未接线 mock handler `SyncUser` + 三处锚点同批收敛

### 修改内容

- 删除 backend/handlers/user.go（`User` / `SyncUserRequest` / `SyncUserResponse` / `SyncUser` 四个声明）。函数体是每次请求新建 map 的内存 mock（无 DB/IAM 写入、`exists` 恒 false），且 `backend/main.go` 从未注册该路由；真实同步由 `POST /api/iam/users/sync` 承担（D1）。
- `backend/handlers/bind_migration_2879_test.go`：删除 `USER_SYNC` 案例，require.Len(cases, 15) → 14，注释 15 → 14；其余 14 个案例与断言逐字不动（F1/F2）。
- `docs/ops/bind-handwritten-baseline.txt`：删除 user.go:SyncUser 行（站点 88 → 87、合规 15 → 14），文件头登记「站点消失，不是 S2–S5 迁移」（F3）。
- `scripts/verify-2879.sh`：计数随站点删除同步（15→14、88→87、15→14、`-ge 21`→`-ge 20`），断言语义不变（F4/D4）。
- `scripts/verify-2951.sh`（新增）：证据执行器 r1–r3（符号/路由扫描 + 检测器红样；闸门指标 + 旧基线红样；构建/vet/编译冒烟 + 14 例契约测试 + 强度红样 + `--self-test` + 计数同步）。

### Commit / Remote

- 删除提交: `1c0931f3a`（`refactor(issue-2951): delete unrouted mock handler SyncUser and collapse its anchors`）
- Round 1 audit 修复: `24dfdbf17`（R1 检测器递归 + 退出码显式失败 + 目录红样；R2 修前基线样本固定到 prefix tree）
- remote: `origin/issue-2951`；两个提交均 pushed=yes
- plan_sha256: `896e8470eab62d98804e6b0fba06d56d8740cc3ef15c5023ad7e9e32f6b78b5b`（Accepted Plan 评论 id `IC_kwDORm6ATM8AAAABt2Waag`）

### 验证层级

- 本单（Gate Scope local）：`go build ./...`、`go vet ./handlers`、编译冒烟 `go test ./... -run '^$'`、定向契约测试 `go test ./handlers -run '^TestBindMigration2879'` 全部 exit 0；闸门 `scripts/scan-bind-code.sh --report` 与 `--self-test` 复跑。
- 全量 `go test ./...` 由批次看板 #2450 承担，本单不重复。

### 红绿实证

- 红样 1（检测器空转防线，Round 1 audit Bug 1 修复后）：`presence()` 改为 `grep -rEq` 且退出码显式
  （rc=0→1 / rc=1→0 / rc>=2→`ASSERT_FAIL` + exit 1）。红样落在**目录**上（与生产扫描同一条代码路径）：
  红目录 → `RED_DETECT_DEFS=1`、`RED_DETECT_TYPES=1`、`RED_DETECT_ROUTE=1`；干净目录 →
  `RED_CLEAN_DETECT_DEFS=0`、`RED_CLEAN_DETECT_TYPES=0`；正向控制（把修前真实 `user.go` 放进目录）→
  `PREFIX_POSITIVE_DEFS=1`、`PREFIX_POSITIVE_TYPES=1`、`PREFIX_SOURCE_IS_PREFIX_TREE=1`、
  `SCANNER_ERROR=0`（产物不再出现 `Is a directory`）。
  实测反例（旧缺陷）：同一执行器在**修前树**（`e040636f1`，`backend/handlers/user.go` 存在）上运行 →
  `SYNCUSER_DEFS=1`、`SYNCUSER_TYPES=1` → `ASSERT_FAIL`（exit 1）；旧检测器在该树上恒输出 0。
- 红样 2（基线同批防线）：把**修前基线**（88 行，取自 `prefix_tree()` = 删除 `user.go` 提交的父提交
  `e040636f1`）喂给同一扫描器 → `RED_BASELINE_MISS=1`（代码删了基线没删必红）。同类路径同批修正：
  修前基线样本不再取「最新 fix 的父提交」——追加 fix commit 后该树已含修复后的基线，红样会恒为 0。
- 红样 3（断言强度防线）：`git archive` 临时检出里把保留站点 `backend/handlers/client_error.go` 的绑定支回退为手写 40001 → `RED_TEST_EXIT=1`、`RED_BIND_SUBTESTS_FAIL=1`；修后树同用例 PASS。临时检出用后即删，不入库。

### Accepted Plan 对照（5/5）

1. C1 删除 backend/handlers/user.go → 完成
2. C2 契约测试去案例 + 15→14 → 完成
3. C3 冻结基线去行 + 88→87 + 说明 → 完成
4. C4 `scripts/verify-2879.sh` 计数同步（语义不变）→ 完成
5. C5 `scripts/verify-2951.sh` 证据执行器 → 完成

### Verification Matrix（4/4）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 未接线 handler 已删除且无残留引用 | PASS | `docs/evidence/2951/R1-unrouted-removal.txt` |
| R2 手写绑定基线行与站点同批收敛 | PASS | `docs/evidence/2951/R2-bind-gate.txt` |
| R3 编译冒烟 + 契约测试收敛 + 断言强度不降 | PASS | `docs/evidence/2951/R3-build-regression.txt` |
| R4 门禁 | PASS | `docs/evidence/2951/pre-ready-2951.json` |

### Evidence Contract（4/4 PASS）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/2951/R1-unrouted-removal.txt`（`USER_GO_PRESENT=0` / `SYNCUSER_DEFS=0` / `SYNCUSER_TYPES=0` / `HANDLERS_USER_REFS=0` / `ROUTE_USER_SYNC=0` / 红样三 token=1） |
| R2 | PASS | `docs/evidence/2951/R2-bind-gate.txt`（`HANDWRITTEN_BIND_SITES=87` / `HANDWRITTEN_OK=14` / `BASELINE_MISS=0` / `BASELINE_DIFF=14` / `BASELINE_ROW_ABSENT=1` / `RED_BASELINE_MISS=1`） |
| R3 | PASS | `docs/evidence/2951/R3-build-regression.txt`（构建/vet/冒烟全 0，`BIND_CASES=14`、`RED_TEST_EXIT=1`、`SELFTEST_EXIT=0`、`VERIFY2879_*`=1） |
| R4 | PASS | `docs/evidence/2951/pre-ready-2951.json` |

证据包：`docs/evidence/2951/evidence.json`（schema 1，`dirty=false`，每合同行恰好一条 `pass=true`）。

### G0 Golden Acceptance

- R1：fixture = 修后工作树（目录扫描）+ 红符号**目录** + 干净目录 + 修前 `user.go` 目录（正向控制）；
  断言 8 个合同 token（另加 `RED_CLEAN_*` / `PREFIX_POSITIVE_*` / `SCANNER_ERROR`）；负例 = 红样未命中（检测器空转）。
- R2：fixture = 修后 87 行基线 + 修前 88 行基线（取 `prefix_tree()`，即删除 `user.go` 提交的父提交）；断言 11 token；负例 = 旧基线 + 新代码时 `BASELINE_MISS` 必须为 1。
- R3：fixture = 修后 HEAD + 临时检出红树（`backend/handlers/client_error.go` 回退手写）+ 一次性 PG；断言 19 token；负例 = 红树仍绿（断言被削弱）。

### 语义变更 / 保持

- 翻转：`USER_SYNC` 案例删除、require.Len 15→14、基线 88→87、`scripts/verify-2879.sh` 15/88/≥21 → 14/87/≥20。
- 保持：其余 14 例断言与「每站点 400 + 40002 + bindmsg」强度（R3 红样实证）；`scripts/scan-bind-code.sh` 分类逻辑零改动（`SELFTEST_EXIT=0`）；历史证据 `docs/evidence/2879/*` 未重生成。

### 文档 / 端点闸

- 本单零路由改动、零 API 契约变更、零 migration；`docs/spec/api/api.md` 无需同步。
- `docs/ops/bind-handwritten-baseline.txt` 头部说明已登记 #2951 的口径例外（88→87 属站点消失）。

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| 代码 ↔ 路由 | 删除前 `grep -n "SyncUser" backend/main.go` = 0，删除后 `ROUTE_USER_SYNC=0`；真实同步端点 `POST /api/iam/users/sync` 未改动 | 一致 |
| 代码 ↔ 闸门 | 锚点 user.go:SyncUser 与代码同批删除（`BASELINE_MISS=0`），旧基线单独使用必红（`RED_BASELINE_MISS=1`） | 一致 |
| 闸门 ↔ 契约测试 | 契约案例数 14 与扫描器 `HANDWRITTEN_BIND_SITES=87` / `HANDWRITTEN_OK=14` 对齐；回退一个保留站点契约测试必红 | 一致 |

### Pre-ready gate

本单 pre-ready 使用 `--fix-commit 24dfdbf17`（避免证据提交被识别为 fix commit）。结果：

```
RESULT: PASS
```

P12 / P13 / P14 / P17 / P19 / P20 PASS；P5 为 sub-task（全量随看板 #2450）；
P4 以 `--affected-cmd "cd backend && go test ./handlers -run '^TestBindMigration2879' -count=1"` 实测 PASS。

*Model: DeepSeek V4.1 Flash 1017*
