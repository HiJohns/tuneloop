# 测试用 IAM 夹具（handlers）

> #3356：`backend/handlers` 里依赖 IAM 的用例不再要求节点上有可用的 beaconiam。
> 夹具实现：`backend/handlers/testfixtures/iam_fake.go`；自测：`iam_fake_test.go`。
> 与 `docs/ops/test-db-lifecycle.md`（测试库生命周期）分工：本文只管 IAM 依赖。

## 背景

`backend/services/iam.go` 在**包初始化**时读取基址：`iamInternalURL = os.Getenv("BEACONIAM_INTERNAL_URL")`，
`GetIAMInternalURL()` 再依次回落 `BEACONIAM_EXTERNAL_URL` → `IAM_URL`。因此：

- `t.Setenv(...)`、`TestMain` 里的 `os.Setenv(...)` 都**改不到**该包级变量；
- 只有 `services.SetIAMInternalURLForTesting(url)` 有效；
- 没有 ambient IAM 的节点上，`NewIAMClient().baseURL` 为空 → 客户端把相对路径当绝对 URL →
  `Post "/api/v1/auth/token": unsupported protocol scheme ""`，任何走 IAM 的 handler 恒 500。

`testfixtures.StartFakeIAM(t)` 就是这条缺口的唯一出口：进程内 `httptest.Server`，零网络、零 provisioning。

## 夹具 API

| API | 作用 |
|-----|------|
| `StartFakeIAM(t, opts...) *FakeIAM` | 启动 stub 并把 `services` 的 IAM 基址指向它；cleanup 时关闭并**恢复上一个基址** |
| `(*FakeIAM).WithRelations(userID, rels ...FakeRelation)` | 预置用户-组织关系（`OrgID` 必填、空值 panic；`Role` 是关系角色，`FunctionalRoles` 是能力码） |
| `(*FakeIAM).Unhandled() []string` | 返回 stub 收到但未覆盖的 `METHOD path`（按到达顺序） |
| `(*FakeIAM).ResetUnhandled()` | 清空未覆盖记录（只给「故意探测未知路径」的自测用） |
| `(*FakeIAM).AssertNoUnhandled(t)` | 断言没有未覆盖调用；**cleanup 自动执行** |
| `(*FakeIAM).Hits() map[string]int` | 端点标签 → 命中次数（自测/证据用） |
| `FakeIAMToken` | `/api/v1/auth/token` 下发的固定令牌 |

关系是**读后写**的：`POST /api/v1/users/{id}/roles` 追加能力，`DELETE …/roles/{code}` 回收，
随后 `GET /api/v1/users/{id}` 返回的是更新后的集合 —— 因此 `HasFunctionalRole` 的
「先读后写」链路（技师建档 / 启停用的补偿边界）在夹具里是真实可观测的。

## 端点表

未覆盖的路径一律 **404** 并记入 `Unhandled()`；禁止用「静默 200」把上游漂移藏起来。

| 端点（IAM 侧路径） | 方法 | 默认响应 | 消费方 |
|---|---|---|---|
| `/api/v1/auth/token` | POST | `{"access_token":"fake-iam-token","expires_in":3600,"token_type":"Bearer"}` | `GetClientToken` / `doRequest` |
| `/api/v1/users/{id}` | GET | `{"organizations":[{"id","role","functional_roles","is_active"}]}`（默认空；`WithRelations` 可配） | `GetUserRelations` / `HasFunctionalRole` / owner 守卫 |
| `/api/v1/users/{id}/roles` | POST | 201 `{"ok":true}`（按 `role_ids` + `org_id` 合并） | `assignFunctionalRoles` |
| `/api/v1/users/{id}/roles/{code}` | DELETE | 200 `{"ok":true}`（按 `?org_id=` 回收） | `removeFunctionalRole` |
| `/api/v1/organizations/{id}/users/{uid}/bind` | PUT | 200 `{"code":20000}` | `BindUserToOrganization*` |
| `/api/v1/organizations/{id}/transfer-ownership` | POST | 200 `{"org_id":…}` | `TransferOwnershipWithToken` |
| 其它 | * | **404** `{"error":"fake IAM: unhandled METHOD path"}` + 记录 | 漂移检测 |

`functional_roles` 按 beaconiam 的真实形状回吐为 **JSON 文本**（`COALESCE(functional_roles::text,'')`），
客户端的 `parseIAMFunctionalRoles` 同时接受原生数组，两种形状都能解析。

## 为什么必须显式导出空值

`backend/.env`（host-local、未入库）里有真实的 `BEACONIAM_INTERNAL_URL`，而 `services` 包
`init()` 里执行 `godotenv.Load()`。`godotenv` **不覆盖已存在的键**，所以「想让 ambient 归零」
必须由脚本显式导出空值：

```bash
export BEACONIAM_INTERNAL_URL=
export BEACONIAM_EXTERNAL_URL=
export IAM_URL=
```

只 `unset` 是不够的（会被 `.env` 重新填上）；只导出其中一个也不够（`GetIAMInternalURL` 会回落到下一个）。
证据执行器 `scripts/verify-3356.sh` 在跑测试前固定导出这三个空值，并用 `AMBIENT_IAM_ENV`
统计「仍是非空」的数量，必须是 0。

## 使用约定

- 新增/修改依赖 IAM 的 handlers 用例：**必须自带 stub**（`In...` 的夹具里 `StartFakeIAM(t)`），
  不得依赖节点的 ambient IAM，也不得假设「CI 上有 IAM」。
- 断言值不得因夹具而放宽：夹具只补请求形状（关系、token、能力），期望值与错误码一字不改。
- 需要关系角色的用例（owner 守卫、关系回读）用 `WithRelations` 显式声明，不要指望默认值。
- 需要验证客户端**发了什么**（路径/方法/请求体）时，用 `Hits()` / `Unhandled()` 断言，
  不要另起一套 `httptest` 复制端点表。
- `StartFakeIAM` 修改的是**包级**基址：`backend/handlers` 内没有 `t.Parallel()`，禁止并行使用；
  需要自带 `httptest` 的用例（2546/2729 等）可以照旧，cleanup 会恢复上一个基址而不是清空。

## 边界

- 夹具只验证**客户端调用形状**（路径、方法、请求体、顺序），**不**证明真实 beaconiam 的权限语义
  （例如「OWNER ⊇ ADMIN」位运算、AssignRoles 的真实鉴权）。真实互操作用
  `backend/handlers/iam_integration_test.go`（`skipIfNoIAM`，需显式 env）验证，本夹具不改变其门槛。
- 夹具**不**提供默认的「万能 200」：未覆盖即 404 + 记录，避免把「handler 调了新端点」这类漂移藏起来。
- 夹具不 provisioning 任何服务或数据库（Owner 授权红线）。

## 参考

- 上游缺口登记：#3356（#3340 验收时发现 9 条 handlers 用例无本地 IAM 恒红）
- 同类先例：#2457（「只允许注入 fake IAM + 断言不变」）、#2949（2879 actor 形状）
- 测试库生命周期：`docs/ops/test-db-lifecycle.md`
- 夹具自测：`backend/handlers/testfixtures/iam_fake_test.go`
