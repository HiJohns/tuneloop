# Work Summary — #2459 商户改名先写 IAM + 商户自助通道（Rev.6 闭环）

**Plan**: Rev.6，plan_sha256=de3f3c5a058e5bfc…（与 Accepted Plan 评论逐字一致）
**Fix commit**: 见 Issue 评论（最新 `fix(issue-2459)` 提交，证据首行 `# commit=` 同步）｜**基线**: 集成分支（behind=0，合并 develop 789 提交）

## 修改内容

| 文件 | 改动 |
|---|---|
| 后端商户 handler | UpdateMerchant 恢复 IAM-first：本地 + IAM namespace 唯一预检 → 用户令牌改名（403 且具 tenant_update 时升级服务凭据）→ 409/404/40301/502 映射；IAM 失败一律不落库；平台/系统管理员可改，商户管理员走该路由返回 403/40303（Rev.6 翻转） |
| 同上 | 新增 PUT 自助通道（自助改名）与 GET 自助通道（资料页数据源）：只按 登录态组织标识 定位商户，body 指定他人 org_id → 403/40301 且不调 IAM |
| 同上 | 半态（D14）：名称已按 IAM 权威写入后，所有权变更失败**不回滚名称**，文案前缀「名称已更新，」 |
| 路由 | `backend/main.go` 注册 GET/PUT `/merchant/self`（`ExplicitTenantScope` + `RequireSysPerm(10)` = organization_view 粗门控；写授权在 handler：`business_role=merchant_admin` 且商户组织标识必须等于登录态组织标识（JWT oid 声明）） |
| IAM 客户端 | 分页列表（`PAGES`/`TOTAL_ORGS` 口径）与既有 `ListOrganizations` 并存 |
| 前端 | 新增 `MerchantProfile` 页面（读/改商户名）+ 路由 `/merchant/profile` + 菜单项（`sysPermBits: [10]`） |
| 测试 | R12 断言翻转、平台通道 actor 改 `NAMESPACE_ADMIN`、新增 R19/R20/R21 用例；R19/R20 挂**真实中间件链**（`ExplicitTenantScope` + `RequireSysPerm(10)`），负例（持其它权限位但无 bit 10）→ `403/40303` 且不进 handler |
| 既有用例翻转 | `backend/handlers/merchant_ownership_2546_test.go` 的 `TestUpdateMerchantCombinedFields_2546`：去掉 `name` 字段（名称语义由 R1/R12 覆盖），改为断言名称未被本请求改动；该文件同步补登进 Plan `### Files`（Rev.6.1） |
| 证据脚本 | `scripts/verify-2459.sh` 新增 `r19`–`r22`；R14 口径 22 行 |

## 验证层级

- 独立 Issue：定向测试（handlers `_2459$` 全量用例 + services `_2459$`）+ `go build ./...` + `go vet ./handlers ./services` + 前端 ESLint；
- 全量套件由本单 R14 以 `--full-gate-cmd` 真跑一次（`P5` 不允许 N/A）。

## Verification Matrix 状态

| 变更点 | 状态 |
|---|---|
| 改名 IAM 优先 | PASS |
| IAM 失败不落库 | PASS |
| 同名幂等 | PASS |
| 403 服务凭据升级 | PASS |
| IAM 重名映射 | PASS |
| IAM 组织不存在 | PASS |
| 空名称兼容 | PASS |
| 复用客户端 | PASS |
| 商户漂移清单 | PASS |
| 文档同步 | PASS |
| 构建与静态检查 | PASS |
| 平台/系统管理员可改名（v4 翻转） | PASS |
| 商户管理员自助改名（真实路由 + 真实中间件） | PASS |
| self 通道跨商户拒绝 | PASS |
| 半态一致性（admin 失败不回滚名称） | PASS |
| 前端接线（静态） | PASS |
| 命名空间内商户名唯一预检（同商户） | PASS |
| 跨商户重名必须拦截（用户令牌不可见对方） | PASS |
| SelfOnly 用户令牌不得阻断改名 | PASS |
| 本地跨商户兜底 | PASS |
| IAM 组织列表分页取全 + 既有调用方回归 | PASS |
| gate 四源一致 + 全量套件（读校验） | PASS |


## 风险与边界

- 改名是**权限敏感**操作：平台/系统管理员通道要求 `tenant_update`；商户管理员只能走自助通道且仅能改自己商户（结构性约束，非参数校验）；
- 半态残留：名称已按 IAM 权威更新、管理员变更失败时，本地镜像与 IAM 一致，但管理员仍是旧的——响应文案明确提示可重试；
- 并发窗口：IAM 侧尚无 (namespace_id, lower(name)) 唯一索引，改名并发绕过由 beaconiam 跟踪单收敛（本单已做前置预检）。

### 契约三向核对

| 维度 | 契约来源 | 实现位置 | 一致性 |
|---|---|---|---|
| 名称权威源 = IAM 组织名，`本地商户名` 为镜像 | `docs/spec/api/api.md`（`PUT /api/merchants/:id`） | `商户 handler 文件`（IamFirst 流程） | 一致：先 IAM 成功才写本地 |
| 失败不落库（含 admin_uid） | 同上（502/50000 语义） | 同上（errIam 分支直接返回） | 一致 |
| 幂等：同名不调 IAM | 同上 | 同上（nameChanged 判定） | 一致 |
| 改名权限：平台/系统管理员走 `/merchants/:id`；商户管理员走 `/merchant/self` | 同上 + `docs/spec/permissions.md` | 路由 + handler 双重判定 | 一致（R12/R19/R20） |
| 半态：名称已改、所有权失败不回滚 | 同上（文案「名称已更新」） | `UpdateMerchant` 转让失败分支 | 一致（R21） |
| `namespace` 内唯一（预检 + IAM 409） | 同上（D8） | `findOrganizationNameConflict` + IAM 错误映射 | 一致（R13/R15/R17） |
