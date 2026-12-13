# 测试协议档位：simple protocol 与 extended query protocol

> 来源：#3245（`#3244` 的测试盲区复盘）。`#3244` 的价格排序 SQL 在预生产/生产稳定
> 500，而对应测试 `TestPublicInstrumentsPriceSort3047` 本地 0.59s 通过——原因是测试
> harness 只在 simple protocol 上跑，看不到参数类型推断问题。

## 1. 两档差异

| 维度 | simple protocol | extended query protocol |
|------|-----------------|-------------------------|
| 报文 | 参数按**文本**内联进 SQL | `Parse`/`Bind`：先由服务端推断参数 OID，再按 OID 编码 |
| 类型推断 | **不发生**（`'0'` 就是文本字面量） | 发生（`CASE ... THEN $3` 这类无类型值槽会被推断成 `text` OID 25） |
| 参数编码失败 | 不会出现 | 会出现（如 `unable to encode 0 into text format for text (OID 25)`） |
| prepared statement 缓存 | 无 | 有（`cache_statement` / `cache_describe`） |
| 典型使用 | 测试 harness（共享连接池 + 测试间 DDL） | 生产默认（`backend/database/db.go`） |

结论：**测试跑在 simple protocol 上，SQL 绑定参数的类型错误对测试不可见**。任何
「值槽没有类型上下文」的表达式（`CASE ... THEN ?`、`COALESCE(? , x)`、函数参数等）
都必须在扩展协议档位上验证一次。

## 2. 为什么 `TestMain` 必须保持 simple

`backend/handlers/main_test.go` 的 `TestMain` 全局设置
`TUNELOOP_DB_SIMPLE_PROTOCOL=1`，`database.InitDB` 据此在 DSN 追加
`default_query_exec_mode=simple_protocol`。

原因见 #2288：handlers 测试共享连接池，且用例之间会执行 DDL（`TRUNCATE` /
`DROP` / `CREATE INDEX`）。扩展协议的 prepared statement 缓存遇到结果类型变化会报
`SQLSTATE 0A000: cached plan must not change result type`，测试会随机失败。

**因此不允许为了「让测试更像生产」而摘掉全局 simple 档**，正确做法是按用例换入一条
独立的扩展协议连接（下一节）。

## 3. pgx v5 的合法取值（与反例）

`default_query_exec_mode` 只接受五个取值（`github.com/jackc/pgx/v5@v5.6.0/conn.go`）：

```
cache_statement
cache_describe
describe_exec
exec
simple_protocol
```

生产默认值与本仓库 helper 的取值都是 `default_query_exec_mode=cache_statement`
（即 extended query protocol）。

**反例（常见误写）**：`default_query_exec_mode=extended` **不是合法字面值**——它会被
解析器拒绝（`invalid default_query_exec_mode: extended`），连接直接失败。写 DSN 时
不要凭直觉拼 `extended`。文档里的 `default_query_exec_mode=extended` 仅作为反例存在。

## 4. 共享 helper 用法

`backend/testutil/extended_protocol.go`（#3245）：

```go
ext := testutil.OpenExtendedDB(t)             // 独立连接池，t.Cleanup 自动关闭
err := ext.Raw(sql, args...).Scan(&out).Error // 扩展协议：参数按 OID 编码
```

- `testutil.ExtendedQueryExecMode`：唯一取值来源（`cache_statement`）；
- `testutil.ExtendedDSN(t)`：从 `database.LoadConfig()` 的隔离测试库参数拼 DSN，并
  自证「不含 `simple_protocol`」「含合法 `default_query_exec_mode`」；
- `testutil.OpenExtendedDB(t)`：**连接/拼装失败一律 `t.Fatalf`**，禁止 `t.Skip`——
  跳过会让档位静默失效，比失败更危险；
- 需要把连接换入全局单例时用 `testutil.SetDB(t, ext)`（`t.Cleanup` 自动还原），只在
  该用例内生效。

## 5. 什么时候必须过扩展协议档位

- `Raw` / `Exec` / `clause.Expr` 里带绑定参数，且参数落在**无类型上下文的值槽**：
  `CASE ... THEN ?`、`COALESCE(?, x)`、`GREATEST(?, x)`、函数参数等；
- 新增/修改 `ORDER BY`、`SELECT` 表达式，且用 `?::numeric` 之类显式 cast 兜底；
- 修复过「本地绿、预生产红」的 SQL 缺陷（回归守卫）。

保持 simple 档即可的场景：纯 GORM 链式查询（参数类型由字段定义决定）、无绑定参数
的静态 SQL、DDL/夹具维护。

## 6. 运行方式

```bash
# 红绿自证 + 既有档位回退抽样 + helper 契约 + 文档口径（四行证据）
bash scripts/verify-3245.sh r1   # docs/evidence/3245/R1-protocol-proof.txt
bash scripts/verify-3245.sh r2   # docs/evidence/3245/R2-existing-suites.txt
bash scripts/verify-3245.sh r3   # docs/evidence/3245/R3-helper-contract.txt
bash scripts/verify-3245.sh r4   # docs/evidence/3245/R4-doc.txt

# 单跑扩展协议用例（需要隔离测试库，见 §2 默认端口 15433）
cd backend && POSTGRES_PORT=15433 TUNELOOP_TEST_DB=tuneloop_test_3245 \
  go test ./handlers -count=1 -v -run '^TestExtendedProtocol3245$'
```

gate 接入：#3245 的扩展协议用例是 `backend/handlers` 的普通测试，
`go test ./handlers` 与 P5 全量 `go test ./...` **默认执行**，无需额外的 gate 脚本；
行级证据只跑 `-run` 定向用例（P20 口径）。
