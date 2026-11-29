# Work Summary — #2459 Rev.6 + Round 2 fixreview（商户改名先写 IAM + 双通道 + 本地写失败统一出口）

**Plan**: Rev.6（+ Rev.6.1/6.2 补登），plan_sha256=65e06e5bb68b48daca5ea86980da4e81bafd4d01db5cf0e71c594650aaf02353
**Round 2 fix commit**: d59c220ad（本轮新增；上一轮 fix commit 0705d2d7 已在 origin/develop）

## 本轮修复（Round 2 审计）

| # | 审计项 | 修复 |
|---|---|---|
| 1（阻断） | 平台通道「IAM 已改名、本地写失败」返回 500 + Failed to update merchant: <DB 原始错误>，而 self 通道返回 502 + 固定文案；同一语义两套口径且 DB 细节外泄（违反 #2592） | 新增 respondMerchantLocalWriteFailure 作为**唯一出口**：改名分支 500/50000 + 「IAM 已改名，本地同步失败，请重试」；未改名分支 500/50000 + 「更新商户信息失败，请稍后重试」；DB 错误只进日志。平台通道与 self 通道共用（self 通道 502 → 500，与计划变更点 1.5 及 docs/spec/api/api.md 同口径） |
| 2（低风险） | 计划变更点 7 / Files 登记了 frontend-pc/src/services/api.js（merchantApi updateSelf），但该文件未改动（页面直连 get/put），Files 条目悬空 | 按计划落地 merchantApi 的 getSelf/updateSelf，MerchantProfile 改用 helper；scripts/verify-2459.sh 的 r22 断言 helper 接线（export const merchantApi + 页面两处调用） |

> 未扩面：未新增矩阵行 / Evidence Contract 行 / Files 条目（Acceptance Freeze）；docs/spec/api/api.md 12.3.3.1 补「IAM 成功、本地写失败 → 500/50000」一行，属计划变更点 8 的既有文档义务。

## 红绿实证

新增用例（backend/handlers/merchant_update_iam_first_2459_test.go，gorm 回调注入 merchants 表 UPDATE 失败）：

- TestUpdateMerchant_LocalSyncFailureAfterIAMRename_2459（平台通道改名分支）
- TestUpdateMerchant_LocalUpdateFailureWithoutRename_2459（平台通道未改名字段分支）
- TestUpdateSelfMerchant_LocalSyncFailureAfterIAMRename_2459（self 通道）

缺陷版（backend/handlers/merchant.go 回退到上一轮 fix commit 状态）与修复版对照：

```
=== RED（缺陷版）
--- FAIL: TestUpdateMerchant_LocalSyncFailureAfterIAMRename_2459
    expected: "IAM 已改名，本地同步失败，请重试"
    actual  : "Failed to update merchant: sentinel2459: injected merchants update failure"
--- FAIL: TestUpdateMerchant_LocalUpdateFailureWithoutRename_2459
    expected: "更新商户信息失败，请稍后重试"
    actual  : "Failed to update merchant: sentinel2459: injected merchants update failure"
--- FAIL: TestUpdateSelfMerchant_LocalSyncFailureAfterIAMRename_2459
    expected: 500
    actual  : 502
=== GREEN（d59c220ad）
ok  tuneloop-backend/handlers  （三条用例 PASS；go test ./handlers -run '_2459$' 全绿 27s）
```

完整日志：tmp/red-2459-round2.log、tmp/green-2459-round2.log。

go build ./... + go vet ./handlers ./services + npx eslint src/pages/merchant/MerchantProfile.jsx src/services/api.js 全部 0 error。

## 涉及文件（本轮）

- backend/handlers/merchant.go
- backend/handlers/merchant_update_iam_first_2459_test.go
- frontend-pc/src/services/api.js
- frontend-pc/src/pages/merchant/MerchantProfile.jsx
- scripts/verify-2459.sh
- docs/spec/api/api.md
- docs/evidence/2459/（R1–R22 重新生成、evidence.json、pre-ready-2459.json、summary.md）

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

产物：docs/evidence/2459/ 下 R1–R22 共 22 份 artifact（首行 provenance 锚定 d59c220a，dirty=false），R14 含全量 gate 与四源校验。

逐行对照：

- 审计项 1（本地写失败口径）→ 实现 backend/handlers/merchant.go（respondMerchantLocalWriteFailure）→ 修复后证据：go test ./handlers -run '_2459$' 全绿（R14 全量 gate 内）+ 上述 GREEN 段。
- 审计项 2（api.js 悬空条目）→ 实现 frontend-pc/src/services/api.js + frontend-pc/src/pages/merchant/MerchantProfile.jsx → 修复后证据：docs/evidence/2459/R22-frontend-wiring.txt（ROUTE_OK=1 MENU_BIT=10 API_CALL=1）+ ESLint 0 error。
- 未完成行：无。

## 根因分类

- [ ] 计划 / [ ] 输入 / [ ] 工具 / [x] 执行（同类路径只修一处：self 通道改了出口，平台通道仍是旧文案）
- 计划/输入/工具根因 → 无（未回 Architect）。

### 契约三向核对

| 维度 | 契约来源 | 实现位置 | 一致性 |
|---|---|---|---|
| 名称权威源 = IAM 组织名，本地商户名仅为镜像 | docs/spec/api/api.md 12.3.3 | backend/handlers/merchant.go（renameMerchantOrgName + IAM 改名先行） | 一致：IAM 成功才写本地 |
| IAM 失败不落库（含 admin_uid） | docs/spec/api/api.md 12.3.3（502/50000 语义） | 同文件（iamErr 分支直接返回） | 一致 |
| 幂等：同名不调 IAM | docs/spec/api/api.md 12.3.3 | 同文件（nameChanged 判定） | 一致 |
| 改名权限双通道（平台 bit 8 / 商户管理员 bit 10 + oid 绑定） | docs/spec/api/api.md 12.3.3 + 12.3.3.1、docs/spec/permissions.md | backend/main.go 路由 + handler 判定 | 一致（R12/R19/R20） |
| **IAM 成功、本地写失败 → 500/50000 + 固定文案**（两条通道同口径） | docs/spec/api/api.md 12.3.3 注记 + 12.3.3.1 表（本轮补登） | backend/handlers/merchant.go（respondMerchantLocalWriteFailure，平台/self 共用） | 一致（本轮阻断项修复 + 3 条定向用例） |
| 半态：名称已改、所有权失败不回滚 | docs/spec/api/api.md 12.3.3（「名称已更新，」文案） | UpdateMerchant 转让失败分支 | 一致（R21） |
| namespace 内唯一（预检 + IAM 409） | docs/spec/api/api.md 12.3.3（D8） | findOrganizationNameConflict + IAM 错误映射 | 一致（R13/R15/R17） |
| 前端读写自助通道经 merchantApi helper | 计划变更点 7 | frontend-pc/src/services/api.js + frontend-pc/src/pages/merchant/MerchantProfile.jsx | 一致（R22 API_CALL=1） |

## Acceptance Gaps (split out)

- none

## 部署侧遗留（沿用既有跟踪单，不新建）

- #2695 预生产改名回执（IAM 组织名 ↔ 本地商户名镜像）
- #2696 PC 商户资料页浏览器验证（R22 运行时补充）
- #2697 存量商户名漂移只读清单核对（MERCHANT_DRIFT）

## 验证层级

- 独立 Issue（无 Parent）：go test ./handlers -run '_2459$' + go test ./services -run '_2459$' + 一次全量 gate（R14：cd backend && go build ./... && KEEP_TEST_DB=1 go test ./handlers -count=1 -timeout 30m && go test ./services -count=1 -timeout 15m）。
- 测试库按节点隔离（OPENCODE_NODE_ID → TUNELOOP_TEST_DB 派生），避免与他节点共享默认测试库的 DDL 竞争。

---
*Model: DeepSeek V4.1 Flash 1017*
