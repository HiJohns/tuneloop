# #3244 同类审计：表达式位置的未 cast 绑定参数（pgx extended protocol）

- Issue：#3244（Parent #3181）
- 审计对象：`backend/**/*.go`（排除 `_test.go`）
- 审计日期：2026-12-10（dev，HEAD 见各证据产物首行 provenance）
- 结论：**`AUDIT_UNSAFE_LEFT=0`** —— 除本单修复点外，仓库内其余绑定参数都位于
  「类型由列/操作数决定」的位置，没有第二处表达式位置的未 cast 参数。

## 1. 同类定义与判据

**同类缺陷**：绑定参数出现在**缺少类型上下文**的表达式位置，extended protocol 下
pgx 只能按 PG 推断出的 OID 编码参数，推断成 `text` 时绑定 `int`/数值即失败
（预生产日志：`unable to encode args[1]: unable to encode 0 into text format for text (OID 25)`）。

| 位置形态 | 判据 | 结论 |
|---|---|---|
| `WHERE col = ?` / `col <> ?` / `col IN (?)` | 参数类型由比较对象列决定 | 安全 |
| `SET col = ?` / `INSERT ... VALUES (?)` | 参数类型由目标列决定 | 安全 |
| `WHERE distance <= ?`（子查询别名） | 参数类型由别名表达式（`double precision`）决定 | 安全 |
| `CASE ... WHEN ? THEN ? ELSE ? END` | `THEN/ELSE` 值槽无类型上下文 → 推断 `text` | **必须显式 cast** |
| 函数参数、`SELECT` 列表、裸算术表达式 | 无列上下文 | **必须显式 cast** |

## 2. 清点命令与原始计数

```bash
# 1) CASE 分支参数
grep -rn "THEN ?\|ELSE ?\|WHEN ?" backend --include='*.go' | grep -v _test
# 2) clause.Expr（ORDER BY / SELECT 表达式）使用 Vars
grep -rn 'clause.Expr{' backend --include='*.go' | grep -v _test
# 3) Raw/Exec 中含绑定参数
grep -rnE '(Raw|Exec)\(' backend --include='*.go' | grep -v _test | grep '?' | wc -l
# 4) 已有显式 cast（写法基准）
grep -rn '\?::' backend --include='*.go' | grep -v _test | wc -l
```

| 命令 | 实测 | 说明 |
|---|---|---|
| 1) `THEN ?/ELSE ?/WHEN ?` | 3 行（1 处注释 + 2 处代码，均在 `public.go`） | 本单根因；修复后代码只剩 `?::uuid` / `?::numeric` 形态 |
| 2) `clause.Expr{` | 4 处 | 其中 2 处以 `Vars` 承载 ORDER BY SQL（`public.go`、`user_rental.go`），另 2 处是 JSONB 编码返回值（无绑定参数） |
| 3) `Raw/Exec` 含 `?` | **33 处** | 逐条分类见 §3 |
| 4) 已有 `?::` cast | 15 行（含 5 行注释，代码站点 10 处） | 写法基准：`?::jsonb` / `?::text` / `?::text[]` |

## 3. Raw/Exec 逐条分类（33 处）

判定列取值：`安全`（类型由列/操作数决定，无需改动）/ `已 cast`（显式 cast，本单同款写法）/ `需修复`（表达式位置未 cast，必须改）。

<!-- audit-table:start -->

| # | 位置 | SQL 形态 | 判定 | 结论 |
|---|---|---|---|---|
| 1 | `backend/handlers/wechat_bind.go:286` | `WHERE tenant_id = ?` | 安全 | 列类型 uuid 决定参数类型 |
| 2 | `backend/handlers/wechat_bind.go:289` | `WHERE org_id = ?` | 安全 | 列类型决定参数类型 |
| 3 | `backend/handlers/warehouse.go:134` | `WHERE id = ?` | 安全 | 主键比较 |
| 4 | `backend/handlers/warehouse.go:1017` | `WHERE id = ?` | 安全 | 主键比较 |
| 5 | `backend/handlers/user_management.go:336` | `WHERE sm.user_id = ?` | 安全 | 列比较（EXISTS 子查询内） |
| 6 | `backend/handlers/testfixtures/template.go:85` | `INSERT ... VALUES (?, ?, 0)` | 安全 | 目标列决定类型（测试辅助） |
| 7 | `backend/handlers/testfixtures/empty_iam_sub.go:43` | `WHERE id = ?` | 安全 | 主键比较（测试辅助） |
| 8 | `backend/handlers/testfixtures/empty_iam_sub.go:51` | `WHERE id = ?` | 安全 | 主键比较（测试辅助） |
| 9 | `backend/handlers/testfixtures/empty_iam_sub.go:56` | `id <> ?` | 安全 | 列比较（测试辅助） |
| 10 | `backend/handlers/testfixtures/empty_iam_sub.go:62` | `SET iam_sub = ? WHERE id = ?` | 安全 | 目标列决定类型（测试辅助） |
| 11 | `backend/handlers/testfixtures/empty_iam_sub.go:67` | `SET iam_sub = '' WHERE id = ?` | 安全 | 主键比较（测试辅助） |
| 12 | `backend/handlers/testfixtures/empty_iam_sub.go:89` | `SET iam_sub = ? WHERE id = ?` | 安全 | 目标列决定类型（测试辅助） |
| 13 | `backend/handlers/testfixtures/db.go:287` | `INSERT ... VALUES (?, ?, 0)` | 安全 | 目标列决定类型（测试辅助） |
| 14 | `backend/handlers/site.go:99` | `FROM (?) ... WHERE distance <= ?` | 安全 | 子查询整体不是绑定参数（gorm 展开）；`distance` 别名类型 double precision 决定半径参数 |
| 15 | `backend/handlers/site.go:178` | `WHERE site_id = ?` | 安全 | 列比较 |
| 16 | `backend/handlers/renewal.go:74` | `WHERE id = ?` | 安全 | 主键比较 |
| 17 | `backend/handlers/permission_manage.go:196` | `SET cus_perm_codes = ?` | 安全 | SET 目标列 jsonb 决定类型；`pq.Array` 按列类型编码 |
| 18 | `backend/handlers/permission_manage.go:318` | `roles = jsonb_build_array(?::text)` | 已 cast | 函数参数显式 cast（写法基准） |
| 19 | `backend/handlers/order.go:134` | `WHERE id = ?` | 安全 | 主键比较 |
| 20 | `backend/handlers/order.go:152` | `WHERE id = ?` | 安全 | 主键比较 |
| 21 | `backend/handlers/order.go:440` | `WHERE id = ?` | 安全 | 主键比较 |
| 22 | `backend/handlers/order.go:476` | `WHERE id = ?` | 安全 | 主键比较 |
| 23 | `backend/handlers/merchant_order.go:150` | `WHERE id = ?` | 安全 | 主键比较 |
| 24 | `backend/handlers/merchant_order.go:156` | `WHERE id = ?` | 安全 | 主键比较 |
| 25 | `backend/handlers/cents_jsonb_migrate.go:51` | `WHERE table_name = ?` | 安全 | information_schema 列比较 |
| 26 | `backend/handlers/cents_jsonb_migrate.go:58` | `WHERE table_name = ? AND column_name = ?` | 安全 | information_schema 列比较 |
| 27 | `backend/handlers/auth.go:972` | `WHERE tenant_id = ?` | 安全 | 列比较 |
| 28 | `backend/database/db.go:544` | `WHERE table_name = ? AND column_name = ?` | 安全 | information_schema 列比较 |
| 29 | `backend/database/db.go:553` | `WHERE table_name = ?` | 安全 | information_schema 列比较 |
| 30 | `backend/database/db.go:606` | `WHERE table_name = ?` | 安全 | information_schema 列比较 |
| 31 | `backend/database/db.go:656` | `WHERE table_name = ? AND column_name IN (?)` | 安全 | IN 展开为参数列表，类型由列决定 |
| 32 | `backend/database/db.go:663` | `WHERE table_name = ? AND column_name = ?` | 安全 | information_schema 列比较 |
| 33 | `backend/database/db.go:870` | `WHERE table_name = ?` | 安全 | information_schema 列比较 |

<!-- audit-table:end -->

## 4. CASE 分支参数（本单根因）

| 位置 | 修复前 | 修复后 | 结论 |
|---|---|---|---|
| `backend/handlers/public.go:155` | `WHEN ? THEN ?` | `WHEN ?::uuid THEN ?::numeric` | 已 cast（D1） |
| `backend/handlers/public.go:158` | `ELSE ? END` | `ELSE ?::numeric END` | 已 cast（D1） |
| `backend/handlers/public.go:142`（空折扣集） | 生成无 `WHEN` 的非法 `CASE ... ELSE ? END` | `(?::numeric)` | 已 cast（D2） |

修复后 `CASE` 值槽的未 cast 数量：`AUDIT_CASE_UNCAST=0`（由 `scripts/verify-3244.sh r4` 现场 grep 断言）。

## 5. `clause.Expr{Vars}` 使用点（2 处承载 SQL）

| 位置 | 用途 | 结论 |
|---|---|---|
| `backend/handlers/public.go:290` | public 列表 ORDER BY（价格排序） | 复用 `publicInstrumentPriceSortOrderSQLWith`，本单修复后值参数全部带 cast |
| `backend/handlers/user_rental.go:226` | 用户端列表 ORDER BY（默认 `sort=price`） | 同上，同一表达式，零改动即被 R3 覆盖 |

另有 2 处 `clause.Expr{` 是 JSONB 编码的**返回值**（`user_roles_jsonb.go:37`、`site_member_common.go:594`），不含绑定参数，不在本类缺陷范围内。

## 6. 已存在显式 cast 的写法基准（10 个代码站点）

| 位置 | 写法 |
|---|---|
| `backend/handlers/user_roles_jsonb.go:39` | `gorm.Expr("?::jsonb", ...)` |
| `backend/handlers/site_member_common.go:596` | `gorm.Expr("?::jsonb", ...)` |
| `backend/handlers/site_member.go:313` | `gorm.Expr("?::jsonb", ...)` |
| `backend/handlers/merchant.go:515` | map Update + `?::jsonb` 注释与写法 |
| `backend/handlers/iam_proxy.go:1253` | map Update + `?::jsonb` |
| `backend/handlers/iam_callback.go:311` | map Update + `?::jsonb` |
| `backend/handlers/staff_members.go:178` | `jsonb_exists_any(..., ?::text[])` |
| `backend/handlers/role_manage.go:240` | `jsonb_build_array(?::text)` |
| `backend/handlers/permission_manage.go:318` | `jsonb_build_array(?::text)` |
| `backend/handlers/public.go:142,155,158` | 本单新增的 `?::uuid` / `?::numeric` |

## 7. 结论

- 33 处 `Raw/Exec` 含参调用全部有判定，没有未分类行；
- 2 处 `clause.Expr{Vars}` 复用同一修复后的 ORDER BY 表达式；
- `CASE` 值槽未 cast 数量为 0；
- 本类缺陷在仓库内**只剩本单修复点**（已修），其余调用点类型由列/操作数决定，
  extended protocol 下不会复现；
- 预生产/生产的部署后端到端回执由 `[Ops-Followup of #3244]` 跟踪单承接（不阻塞本单）。
