# 证据执行器零用例守卫（#2918 / #2852）

> 适用对象：`scripts/verify-*.sh` 这类**证据执行器**（产出 `docs/evidence/<N>/` 产物）。
> 不适用于 `scripts/gate-run.sh` / `batch-gate.sh` / `run-*.sh` 等门禁脚本。

## 1. 要解决的问题

`go test -run '<selector>'` 的选择器**零匹配时并不失败**：

```
ok  	tuneloop-backend/handlers	0.012s [no tests to run]
```

退出码仍是 0。执行器普遍写成 `(... go test ...) 2>&1 | tee "$ART"` + `PIPESTATUS[0]`，
于是产物里**没有任何 `--- PASS:` 行**，却依然「绿色」。用例改名（如 #2816 把
`TestUpdateUserPendingRoleErrors_2375` 改名）后选择器就变成死选择器，历史产物里又留着
改名之前的 PASS 行——「产物绿」与「今天真的跑过」无法从产物本身区分。

同族陷阱还有两种：

- **全 skip**：用例存在但一条断言都没跑（`--- SKIP:` × N，`TESTS_PASSED=0`）。
- **无 test 文件**：`go test ./service` 打印 `?  pkg  [no test files]`，同样 exit 0。

## 2. 判据只有一处

唯一判据是 `scripts/go-test-guard.sh` 的**运行日志计数**，不看选择器文本、不看退出码：

| 形态 | 判定 |
|------|------|
| verbose（有 `=== RUN` / `--- PASS:`） | 沿用 #2852：`TESTS_EXECUTED=0` ⇒ FAIL；全 skip ⇒ FAIL；有 PASS ⇒ PASS |
| `-json`（`"Action":"pass"` + `"Test"`） | 按事件计数，同上三条 |
| 非 verbose（只有 `ok <pkg> <dur>`） | 全部 `ok` 行都带 `[no tests to run]` / `[no test files]`，或无 `ok` 行 ⇒ FAIL；≥1 条「真跑过」的 `ok` 行 ⇒ PASS |

编译冒烟（`-run '^$'`、`-c`、`-o`）显式豁免并打印 `ZERO_CASE_GUARD: exempt (compile-smoke)`。

## 3. 执行器怎么接入（推荐：source-once shim）

在 shebang 之后加两行（顺序固定，紧贴 shebang）：

```bash
#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
```

source 后自动启用 `go()` 运行期包装器：

- 只拦截 `go test`，其余子命令（`go build` / `go vet` / `go env` …）原样透传；
- 测试输出仍走 stdout（调用方的 `| tee "$ART"` 不变），同时旁路复制到 `$GTG_LOG_DIR`
  （默认 `${TMPDIR:-/tmp}/gtg`）供守卫计数；
- 退出码 = 「测试退出码」或「守卫判定失败」，调用方 `PIPESTATUS[0]` 语义不变；
- `export -f go`，因此 `bash -c "… go test …"` 子进程同样被覆盖；
- source 不改变调用方 shell 选项（进入/退出各快照一次）；
- 开关：`GTG_DISABLE=1` 关闭包装器、`GTG_KEEP_LOG=1` 保留临时日志。

优点：接线面 = 每文件 1 行；536+ 处既有调用点（`run_heavy` 包装、`bash -c` 字符串、
`$(…)` 命令替换、`PIPESTATUS`）全部无需改写，未来新增的 `go test` 调用自动被覆盖。

## 4. 包装器不可达时用显式入口

`env` / `command` / `sh -c`（非 bash）/ `exec` 经 `heavy-lock` 等路径无法注入函数，
改用：

```bash
bash scripts/run-go-test-verified.sh --workdir backend --pkg ./handlers \
    --selector '^TestFoo_2435$' --verbose --artifact docs/evidence/2435/R1.txt
```

固定 `-count=1`，tee 到 `--artifact`（可选），并在结束时调用 `gtg_verify_log`；
退出码 = 测试运行失败 或 守卫判定失败。

## 5. 清点工具（report-only）

```bash
python3 scripts/audit-verify-guard.py --ref <git-ref> --out tmp/inventory.tsv   # 逐文件分类
python3 scripts/audit-verify-guard.py --ref <git-ref> --freeze-batches DIR      # 冻结 S/V/F 三批
python3 scripts/audit-verify-guard.py --freeze-batches DIR --verify-batches DIR  # 清单与清点一致性
python3 scripts/audit-verify-guard.py --strict                                  # 未接线 ⇒ exit 1
python3 scripts/audit-verify-guard.py --selectors --allowlist <file>            # 死选择器存活
python3 scripts/audit-verify-guard.py --self-test                               # 检测器自检
```

按 #2852 D1 / #2918 D1，静态清点**不是常驻门禁**（噪声大、动态拼接无法静态证明）：
常驻判据只有第 2 节的运行日志计数。`--strict` / `--selectors` 供人工与批次 gate 使用。

死选择器白名单格式（每行 `<仓库相对路径>\t<选择器>`）：

```
scripts/verify-2454.sh	^TestAuthorizationCodeGrant_BoundOrgContext_500$
```

白名单只用于登记**上游跨仓**（用例尚未合入的外部仓库）gated 选择器；本仓内的死选择器
一律必须修（改名或更新选择器）。

## 6. 常见坑

| 坑 | 现象 | 处理 |
|----|------|------|
| 用 `-run '^$'` 做编译冒烟 | 被判 FAIL | 保持原样即可，守卫按编译冒烟豁免 |
| 选择器写死用例名 | 用例改名后假绿 | 守卫会在下一次真实运行时判红；同时更新选择器 |
| 在 `echo`/注释里写 `go test …` | 静态清点误报 | 工具已跳过注释与 `echo/printf` 显示行 |
| 产物里 `TESTS_EXECUTED=0` 却是绿的 | 只可能来自 `GTG_DISABLE=1` | 检查是否有意关闭守卫 |
