## Accepted Plan (Rev 1)

Issue: #3139 — [Bug] 网点/中转网点成员创建：全部失败仍 201/20100 且跨租户闸门误判商户锚用户（#3136 同类）
Checks-Index: v1

### 0. 结论与范围

本单收口 #3136 明确排除的**网点 / 中转网点成员创建**同类缺陷（#3136 D6：「网点/中转网点路径同类缺陷不在本单，另立 #3139」）。claim base `db9583d6c`（= `origin/develop`）实测定位：

| 编号 | 缺陷 | 位置（claim base `db9583d6c`） |
|------|------|-------------------------------|
| SD1 | 网点入口「全部失败」仍 `201/20100` + `data.bind_errors`（静默部分成功，红线） | `backend/handlers/site_member.go:133-139` |
| SD2 | 中转网点入口「全部失败」仍 `200/20000` + `data.bind_errors`（同上，状态码不同） | `backend/handlers/transit_site_admin.go:464-467` |
| SD3 | 网点跨租户闸门用**单值**比较 `target.TenantID != tenantID`，用户缓存写锚是商户 org（#2274）/ 平台租户（中转路径把 `site.TenantID` 传给 `addMembersCore`）时把自家人判成跨商户 | `backend/handlers/site_member.go:96-116`（判定在 `:108`） |

本单交付：

1. 两个入口的「全部失败」统一改为 `502/50000` + 固定中文（与 #3136 D3 逐字同口径）；「部分成功」保持原状态码 + `bind_errors`；`site`/`transit` 的**成功**状态码不变（`201/20100` / `200/20000`）；
2. 网点跨租户闸门改为**锚点集合**谓词（`{JWT tenant, sites.tenant_id, merchants.org_id}`，并沿用 #3136 引入的 `merchantMemberScopeAllowed` 作为唯一判定实现；本单只装配锚点，不写第二份等价谓词）；
3. `docs/spec/api/api.md` 补记两个端点的失败语义与锚点集合（澄清既有「三个成员创建端点同构」口径，不新增 API）；
4. 回归测试 `backend/handlers/site_member_3139_test.go` + 证据 runner `scripts/verify-3139.sh`（`-overlay` 修前红样）。

**不做**：`addMembersCore` 的幂等语义（「已是成员」仍 `400/40001`，与 #3136 RC4 不同步，见 Out of Scope）；`users.tenant_id` 写锚重构与存量回填；中转入口新增跨租户闸门（当前无闸门，非本单缺陷）；前端改动；IAM（beaconiam）改动。

#### 0.1 可达性前置（Issue 正文的复现口径需要修正）

- `hasSiteAccess`（`backend/handlers/site_member.go:403-421`）要求 `sites.tenant_id = JWT tid`，**先于**闸门执行（`:83`）。
- 生产主形态是 `sites.tenant_id = merchants.org_id`（#2266；`docs/spec/api/api.md` §7「网点归属」）。因此 Issue 正文复现 ② 写的「操作者 JWT `tid` = 共享 tenant + `sites.tenant_id` = 商户 org」会在 `hasSiteAccess` 直接 `404`，**到不了闸门**，不是 `40911`。
- 闸门误判真实可达的两种形态（本单各自一个 fixture）：
  - **A（中转→网点）**：中转网点成员由 `addMembersCore(..., site.TenantID, ...)` 建缓存（`site_member_common.go:286-296` 写 `users.tenant_id = tenantID` 参数），中转站点 `sites.tenant_id` = 平台租户（`docs/spec/api/api.md` §7「中转网点的组织域」#2552），故该用户 `users.tenant_id` = 平台租户；把它加入**普通网点**（`sites.tenant_id` = 商户 org = JWT `tid`）→ 旧闸门 `平台租户 != 商户 org` → 误 `40911`。
  - **B（存量/平台代建网点）**：`#2266` 之前创建的网点 `sites.tenant_id` 可能是平台租户（#2266 背景：「平台代建时若 tid 为平台租户 → 网点 tenant 锚为平台值」），此时加入**商户直属成员**（`users.tenant_id` = 商户 org，#2274）→ 旧闸门误 `40911`。
- 缺陷 SD1/SD2 可达性无前置：`addMembersCore` 在任何 IAM bind 失败（`site_member_common.go:394-402`）或 `CreateOrGetUser` 失败（`:263-271`）时返回 `DirectlyAdded` 空 + `BindErrors` 非空，两个入口直接落到成功分支。

#### 0.2 依赖与口径一致性（前置事实，不是假设）

- Issue 正文「`#3136`（同源，已修商户成员路径）」**与当前事实不符**：`#3136` 状态为 `status:accepted`，claim base `db9583d6c` 上**没有**任何 `fix(issue-3136)` 提交（`git log --all --grep='3136'` 为空），`merchantMemberScopeAllowed` 尚不存在（`grep -rn merchantMemberScopeAllowed backend/handlers` 无命中）。
- 因此本单把 #3136 列为**硬前置**（`## Dependencies`）：谓词实现由 #3136 提供，本单只消费；`502/50000` 文案与状态码与 #3136 D3 逐字一致。`/work` 在前置未 `status:done` 时必须 HOLD（`work_deps.sh` 语义），不得先写一份临时谓词。

### 1. Input Truth & Tool Preflight

| 项 | 事实（analyze 阶段实测） | 复现命令 / 依据 |
|----|--------------------------|-----------------|
| SD1 现状 | `DirectlyAdded` 空且 `BindErrors` 空才 `400/40001`，否则一律 `201/20100` + `bind_errors` | `grep -n "" backend/handlers/site_member.go` → `:133-139` |
| SD2 现状 | 同上形态；成功码是 `200/20000`（与 site 不同） | `grep -n "" backend/handlers/transit_site_admin.go` → `:464-467`、`:485` |
| SD3 现状 | 闸门 `target.TenantID != tenantID` 单值比较，`40911` + `data.need_invite`，且**在载入 site 之前**执行 | `backend/handlers/site_member.go:96-125` |
| 站点访问前置 | `hasSiteAccess` 要求 `sites.tenant_id = JWT tid`，非 UUID 直接 400 | `backend/handlers/site_member.go:403-421` |
| 用户写锚 | 网点 `CreateSite` 的经理写 `users.tenant_id = merchant.OrgID`；中转 `addMembersCore` 收 `site.TenantId` | `backend/handlers/site.go:516`、`:533`；`backend/handlers/transit_site_admin.go:459` |
| 站点租户语义 | 普通网点 = 商户 org（#2266）；中转网点 = 平台租户（#2552） | `docs/spec/api/api.md:145`、`:7190` |
| 商户解析唯一实现 | `merchantForSite(db, siteOrgID, siteTenantID)`：`merchants.org_id = sites.tenant_id` → `merchants.tenant_id = sites.tenant_id`（必须唯一）→ `merchants.org_id = sites.org_id`；歧义/0 行 fail-closed | `backend/handlers/merchant_name_resolve.go:87-97` |
| 谓词唯一实现（前置） | #3136 计划 §2.1 新增 `merchantMemberScopeAllowed(u models.User, merchant models.Merchant, tenantID string)`，锚集合 `{JWT tenant, merchants.tenant_id, merchants.org_id}` | `docs/evidence/3136/plan.md` §2.1 / D2 |
| 全失败文案（前置） | #3136 D3：`502/50000` + `添加成员失败：身份服务暂时不可用，请稍后重试` | `docs/evidence/3136/plan.md` §2.5 |
| 路由作用域 | `POST /api/sites/:id/members` 挂 `middleware.ExplicitTenantScope()`（关闭自动 tenant 过滤，闸门能看到 users 行） | `backend/main.go:572` |
| 端点注册表 | 本单引用的全部端点已在注册表（`OK=4 UNKNOWN=0`） | `bash scripts/api-endpoint-check.sh --check tmp/ep-3139.txt` |
| 既有断言（保持，不翻转） | `TestSiteAddMemberCrossTenantBlocked_2428`、`TestP1Gate2114_*`（4 例）、`TestSiteMember2934_AddMemberGates`、`TestTransitMemberScope2552_*` | `grep -rn 'TestSiteAddMemberCrossTenantBlocked_2428\|TestP1Gate2114_' backend/handlers` |
| 夹具可复用 | `testfixtures.SetupTestDB` / `SeedTenantFK` / `SeedUserFK`、`setupMockIAMAndDB`、`newMockIAMServer`、`services.SetIAMInternalURLForTesting` 均可用 | `backend/handlers/iam_integration_test.go:346-400`、`member_invite_2114_iam_test.go:57-105` |
| IAM bind 端点形态 | 谓词/失败夹具通过 mock 的 bind 路径注入 500：`bind` 方法打 `/api/v1/organizations/{org}/users/{uid}/bind`（上游路径，不在本仓注册表） | `backend/services/iam_client.go:1777-1801` |

**Source of truth 优先级**：`docs/spec/api/api.md` §12「成员创建（三个端点同构）」+ §7「网点归属/中转组织域」+ #3136 Accepted Plan（D2/D3 口径）> handler 实现 > 既有测试。三源在「全部失败仍 2xx」「闸门单值锚」两处不一致，本单按 §12 + #3136 口径收敛。

**冲突处理**：`/work` 阶段若发现与计划矛盾的既有断言（例如某既有用例正好断言全失败 2xx），按 `root_cause: plan_gap` + `plan_delta:` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不得就地改断言或放宽矩阵。

**核心文档一致性（AGENTS.md `## Core Documents`）**：`docs/spec/api/api.md` 现有「三个成员创建端点**同构**」与「网点归属 = 商户 org」两条口径，与本单收敛方向一致（本单让 site/transit 的失败语义与 merchant 路径对齐，并向 api.md 补记），**无冲突**，不需要 Issue 正文 `## Core Update` 章节；文档修改按 §2.4 的逐条清单执行。

**损坏输入拒绝规则**：mock / 夹具中以下形态必须分别走到显式分支，禁止静默当「无冲突」——(a) 商户表 0 行（网点无商户归属）→ 闸门只用 `{tid, sites.tenant_id}` 且不得 panic；(b) 共享租户下 ≥2 个商户 → `merchantForSite` 歧义 → fail-closed（保持 `40911`）；(c) `users.tenant_id` 为空串 / nil UUID → 恒拦截（不得被「空锚也算命中」放行）。

**工具预检**：`-overlay` 只替换声明的产品文件（r1 只换 `site_member.go`，r2 只换 `transit_site_admin.go`，r3 只换 `site_member.go`），测试文件与另一处修复保持工作树版本；`-overlay` 后若产品文件被其它新代码引用而编译失败，视为 `fixture_mismatch` 升级，不得删用例。盲区：mock IAM 不模拟真实 IAM 的组织树，故 P1 门控（`#2114`）在夹具里通过「商户管理员/系统管理员 actor（`adminLevel=true`）」绕过，不测 P1 语义本身（既有 `TestP1Gate2114_*` 覆盖）。

### 2. 变更点与实现

#### 2.1 `backend/handlers/site_member.go` — 全部失败不得 2xx（SD1）

`:133-139` 改为：

```go
if len(res.DirectlyAdded) == 0 {
	if len(res.BindErrors) > 0 {
		// #3139（与 #3136 D3 同口径）：全部 bind 失败不得伪装成成功；
		// 上游原文只进日志（#2887/#2729 口径），用户侧只给中文可行动文案。
		log.Printf("[SiteAddMember] all bind failed site=%s tenant=%s errors=%d", siteID, tenantID, len(res.BindErrors))
		c.JSON(http.StatusBadGateway, gin.H{
			"code":    50000,
			"message": "添加成员失败：身份服务暂时不可用，请稍后重试",
		})
		return
	}
	c.JSON(http.StatusBadRequest, gin.H{
		"code":    40001,
		"message": "No valid users to add",
	})
	return
}
```

- `bind_errors` / `initial_passwords` **只在部分成功**（`201 + bind_errors`）时下发；全失败响应不含 `data` 字段。
- 部分成功（`DirectlyAdded >= 1`）分支逐字保持。

#### 2.2 `backend/handlers/transit_site_admin.go` — 全部失败不得 2xx（SD2）

`:464-467` 改为同一结构（保留中转既有 `40002` 文案与 `200/20000` 成功码）：

```go
if len(res.DirectlyAdded) == 0 {
	if len(res.BindErrors) > 0 {
		log.Printf("[TransitSiteAddMember] all bind failed site=%s errors=%d", siteID, len(res.BindErrors))
		c.JSON(http.StatusBadGateway, gin.H{
			"code":    50000,
			"message": "添加成员失败：身份服务暂时不可用，请稍后重试",
		})
		return
	}
	c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该用户已是本中转网点成员或无可添加用户"})
	return
}
```

#### 2.3 `backend/handlers/site_member.go` — 跨租户闸门改锚点集合（SD3）

1. **顺序**：把 `var site models.Site` 的载入（当前 `:118-125`）移到闸门之前（紧跟 `ShouldBindJSON`），闸门用它装配锚点。语义影响：站点不存在时返回 `404/40400` 优先于 `409/40911`（`hasSiteAccess` 已在更前面做过同类校验，属既有口径的重复确认，见「既有断言影响」）。
2. **新增（本文件）**：

```go
// #3139：网点域跨租户闸门的锚点集合判定。
// users.tenant_id 的写入锚有两类：商户 org（#2274 直属成员 / CreateSite 经理）与
// 平台租户（中转 addMembersCore 传 site.TenantID）。单值比较会把自家人判成跨商户。
// 判定实现复用 #3136 的 merchantMemberScopeAllowed（不另写等价谓词），本函数只装配锚点。
func siteUserScopeAllowed(db *gorm.DB, site models.Site, target models.User, tenantID string) bool {
	if strings.TrimSpace(target.TenantID) == "" {
		return false // 零/空锚仍拦截（不放宽）
	}
	if m, ok := merchantForSite(db, site.OrgID, site.TenantID); ok {
		if merchantMemberScopeAllowed(target, m, tenantID) {
			return true
		}
	}
	return target.TenantID == tenantID || (site.TenantID != "" && target.TenantID == site.TenantID)
}
```

3. **闸门**（`:106-116`）改为：

```go
for _, uid := range checkIDs {
	var target models.User
	if err := db.Where("id = ? AND deleted_at IS NULL", uid).First(&target).Error; err == nil &&
		!siteUserScopeAllowed(db, site, target, tenantID) {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40911,
			"message": "该用户属于其他商户，请发送加入邀请，由本人确认加入",
			"data":    gin.H{"need_invite": true},
		})
		return
	}
}
```

- 真正跨商户（`users.tenant_id` = 另一商户 org，且不在锚集合）仍 `409/40911 + data.need_invite`，响应逐字不变。
- 商户解析歧义（共享租户 ≥2 商户）或 0 行时只保留 `{tid, sites.tenant_id}` 两个锚 → fail-closed（沿用 `merchantForSite` 的歧义纪律 #2248/#2338），行为由 R3 的 `AMBIGUOUS_TENANT_STATUS=409` 钉死。
- 平台租户锚放行（`merchantMemberScopeAllowed` 含 `merchants.tenant_id`）与 #3136 D2 同口径：这是「中转/平台域缓存用户可加入本网点」的正向能力，负例（另一商户 org）由 R3 `CROSS_MERCHANT_*` 钉死。

#### 2.4 `docs/spec/api/api.md` — 契约补记（Core Update，澄清非变更）

在 §12「成员创建与角色变更」小节（现 `docs/spec/api/api.md:525`「三个成员创建端点同构」）追加：

- **失败语义（三个端点统一）**：`directly_added` 为空且 `bind_errors` 非空 → `502` + code `50000` + 「添加成员失败：身份服务暂时不可用，请稍后重试」，响应**不含** `data.bind_errors` / `data.initial_passwords`；部分成功保持各端点既有成功码（`POST /api/sites/:id/members` = `201/20100`、`POST /api/admin/transit-sites/:id/members` = `200/20000`、`POST /api/admin/merchants/:id/members` = `201/20100`）+ `data.bind_errors`。
- **跨租户闸门（网点入口）**：判定 = 锚点集合 `{JWT tenant, sites.tenant_id, merchants.org_id}`（商户由 `sites.tenant_id → merchants.org_id` 唯一解析）；命中集合放行，否则 `409/40911` + `data.need_invite=true`；`users.tenant_id` 为空的用户一律拦截。真正跨商户文案不变。
- 在条目中标注来源 `#3139`（与 `#3136` 商户路径同源），并写明「幂等（已是成员）语义仍为中转/网点 `400/40001|40002`，与商户路径 `already_member` 不同——另立 Issue」。

#### 2.5 回归测试 `backend/handlers/site_member_3139_test.go`（新，仅走 HTTP）

统一写法：每个观测值先 `t.Logf("#3139 <TOKEN>=%d", v)`，再做 `require`（红样运行靠日志取值，见 §2.6）。

| 用例 | 夹具（精确） | 断言（token → 期望） |
|------|--------------|----------------------|
| `TestSiteAddMemberAllFail3139` | site `{tenant_id: shared, org_id: siteOrg, type: normal}`；actor `{tid: shared, oid: nsOrg, role: NAMESPACE_ADMIN}`（→ `adminLevel=true`，绕过 #2114 P1）；目标用户 `{tenant_id: shared}`；mock bind 返回 500；body `{"user_ids":[{"user_id":"<目标>","role":"staff"}]}`；(b) 部分成功：两个用户，第一个 bind 200、第二个 500 | (a) `ALLFAIL_SITE_STATUS=502`、`ALLFAIL_SITE_CODE=50000`、`ALLFAIL_SITE_MSG_CJK=1`、`ALLFAIL_SITE_BIND_ERRORS_FIELD=0`、`ALLFAIL_SITE_MEMBERS=0`；(b) `PARTIAL_SITE_STATUS=201`、`PARTIAL_SITE_DIRECT=1`、`PARTIAL_SITE_BIND_ERRORS=1`、`PARTIAL_SITE_MEMBERS=1` |
| `TestTransitAddMemberAllFail3139` | transit site `{tenant_id: platform, org_id: branchOrg, type: transit}`；目标用户 `{tenant_id: platform}`；mock bind 500；body `{"user_ids":[{"user_id":"<目标>","role":"site_member"}]}` | `ALLFAIL_TRANSIT_STATUS=502`、`ALLFAIL_TRANSIT_CODE=50000`、`ALLFAIL_TRANSIT_MSG_CJK=1`、`ALLFAIL_TRANSIT_DATA_FIELD=0`、`ALLFAIL_TRANSIT_MEMBERS=0` |
| `TestSiteAddMemberScope3139` | 子用例各自独立 DB（`SetupTestDB` 每例 TRUNCATE）：<br>(a) 普通网点 `{tenant_id: merchantOrg, org_id: siteOrg}` + merchant `{tenant_id: platform, org_id: merchantOrg}` + 用户 `{tenant_id: platform}`（中转域缓存）+ actor `{tid: merchantOrg, oid: merchantOrg, role: OWNER}`；<br>(b) 存量网点 `{tenant_id: platform, org_id: siteOrg}` + 同一 merchant + 用户 `{tenant_id: merchantOrg}` + actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}`（`adminLevel=true`，避免落到 #2114 P1 门控）；<br>(c) 跨商户：同 (a) 网点，用户 `{tenant_id: otherMerchantOrg}`（无对应 merchant 行）；<br>(d) 空锚：用户 `{tenant_id: ""}`；<br>(e) 歧义：网点 `{tenant_id: platform}` + 两个 merchant 均 `{tenant_id: platform}` + 用户 `{tenant_id: <merchantA org>}` + actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}`（商户解析歧义 → fail-closed） | (a) `PLATFORM_USER_STATUS=201`、`PLATFORM_USER_CODE=20100`、`PLATFORM_USER_MEMBERS=1`；(b) `LEGACY_SITE_STATUS=201`、`LEGACY_SITE_CODE=20100`、`LEGACY_SITE_MEMBERS=1`；(c) `CROSS_MERCHANT_STATUS=409`、`CROSS_MERCHANT_CODE=40911`、`CROSS_MERCHANT_NEED_INVITE=1`、`CROSS_MERCHANT_MEMBERS=0`、`CROSS_MERCHANT_IAM_BINDS=0`；(d) `EMPTY_TENANT_STATUS=409`、`EMPTY_TENANT_CODE=40911`；(e) `AMBIGUOUS_TENANT_STATUS=409` |

#### 2.6 `scripts/verify-3139.sh`（新，`source scripts/verify-lib.sh`）

`FIX_REF` = 最新 `fix(issue-3139)` 提交；`BASE_REF` = 首个 `fix(issue-3139)` 的父提交（无 fix 时取 HEAD）。重命令经 `scripts/heavy-run.sh --scope host`；一次性测试库由环境提供（`TUNELOOP_TEST_DB` 默认 `tuneloop_test_3139`，数据库不可达时 `go test` 非 0，禁 skip）。

`-overlay` 红样：生成 overlay JSON 把声明的产品文件映射到 `git show ${BASE_REF}:<path>` 的临时副本，`cd backend && go test ./handlers -run '<选择器>' -count=1 -v`；红样运行**允许该次 `go test` 非 0**，但必须从日志取到「旧行为」取值（`RED_*`），否则 `R*_OK=0`。

token 命名约定（避免计划/用例/runner 三处手写漂移）：测试只输出中性 token `#3139 <NAME>=<int>`（如 `#3139 ALLFAIL_SITE_STATUS=502`）；runner 映射为合同名——**红样加 `RED_` 前缀**（`ALLFAIL_SITE_STATUS` → `RED_ALLFAIL_SITE_STATUS`，`PLATFORM_USER_STATUS` → `RED_PLATFORM_USER_STATUS`），**绿样不加前缀**（`ALLFAIL_SITE_STATUS` → `GREEN_ALLFAIL_SITE_STATUS`；`PLATFORM_USER_*` / `LEGACY_SITE_*` / `CROSS_MERCHANT_*` / `EMPTY_TENANT_*` / `AMBIGUOUS_TENANT_STATUS` 保持原名）。红样运行额外产出的 `RED_PARTIAL_*` 等 token 不在合同内，不影响对账（`contract-tokens.sh --verify` 只校验合同列出的 token）。

| 模式 | artifact | 步骤与 token |
|------|----------|--------------|
| `r1` | `docs/evidence/3139/R1-site-allfail-redgreen.txt` | 红样（overlay `site_member.go` = `BASE_REF`）跑 `TestSiteAddMemberAllFail3139` → `RED_ALLFAIL_SITE_STATUS=201`、`RED_ALLFAIL_SITE_CODE=20100`、`RED_ALLFAIL_SITE_BIND_ERRORS=1`、`RED_ALLFAIL_SITE_MEMBERS=0`；绿样（工作树）→ `GREEN_ALLFAIL_SITE_STATUS=502`、`GREEN_ALLFAIL_SITE_CODE=50000`、`GREEN_ALLFAIL_SITE_MSG_CJK=1`、`GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD=0`、`GREEN_ALLFAIL_SITE_MEMBERS=0`；`R1_OK=1` |
| `r2` | `docs/evidence/3139/R2-transit-allfail-partial.txt` | 红样（overlay `transit_site_admin.go`）跑 `TestTransitAddMemberAllFail3139` → `RED_ALLFAIL_TRANSIT_STATUS=200`、`RED_ALLFAIL_TRANSIT_CODE=20000`、`RED_ALLFAIL_TRANSIT_BIND_ERRORS=1`；绿样 → `GREEN_ALLFAIL_TRANSIT_STATUS=502`、`GREEN_ALLFAIL_TRANSIT_CODE=50000`、`GREEN_ALLFAIL_TRANSIT_MSG_CJK=1`、`GREEN_ALLFAIL_TRANSIT_DATA_FIELD=0`；同次绿样跑 `TestSiteAddMemberAllFail3139` 的部分成功子用例 → `PARTIAL_SITE_STATUS=201`、`PARTIAL_SITE_DIRECT=1`、`PARTIAL_SITE_BIND_ERRORS=1`、`PARTIAL_SITE_MEMBERS=1`；`R2_OK=1` |
| `r3` | `docs/evidence/3139/R3-scope-anchors.txt` | 绿样跑 `TestSiteAddMemberScope3139` → `PLATFORM_USER_*`、`LEGACY_SITE_*`、`CROSS_MERCHANT_*`、`EMPTY_TENANT_*`、`AMBIGUOUS_TENANT_STATUS=409`；红样（overlay `site_member.go`）→ `RED_PLATFORM_USER_STATUS=409`、`RED_PLATFORM_USER_CODE=40911`；`R3_OK=1` |
| `r4` | `docs/evidence/3139/R4-build-neighbors-parity.txt` | `cd backend && go build ./...` → `BUILD_EXIT=0`；`cd backend && go test ./... -run '^$' -count=1`（编译冒烟）→ `COMPILE_SMOKE_EXIT=0`；邻居 6 例（见下）→ `NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`；一致性闸：从 `backend/handlers/merchant_member.go` 抽取 `"message": "添加成员失败：…"` 字面量，验证 `site_member.go` 与 `transit_site_admin.go` 使用**同一字符串** → `PARITY_ALLFAIL_MSG_FILES=3`；`R4_OK=1` |

r4 邻居集（`-run '^(TestSiteAddMemberCrossTenantBlocked_2428|TestP1Gate2114_MemberViaMerchantRoot_DirectAdd|TestP1Gate2114_UnrelatedOrg_NeedsApply|TestSiteMember2934_AddMemberGates|TestTransitMemberScope2552_RepeatedAddKeepsSingleRow|TestTransitMemberScope2552_NewUserTenantIsLocal)$'`）。

### 既有断言影响（翻转清单）

| 文件:行 / 用例 | 旧期望 | 新期望 | 理由 |
|----------------|--------|--------|------|
| — | — | — | **无翻转**：本单不改任何既有断言的期望值。 |

逐条核对（`/work` 必须在 Work Summary 复跑并记录）：

- `TestSiteAddMemberCrossTenantBlocked_2428`（`backend/handlers/user_check_conflict_2428_test.go:145-185`）：site `{TenantID: tenantA, OrgID: tenantA}`、无 merchants 行、目标 `TenantID: tenantB` → 新谓词锚集合 `{tenantA}`，`tenantB` 不在其中 → **保持 409/40911 + need_invite + members=0**。
- `TestP1Gate2114_*`（`member_invite_2114_iam_test.go`）：目标 `users.tenant_id = tenantID` → `target.TenantID == tenantID` 命中 → **保持**（含 `_PlatformRootOnly_NeedsApply` / `_UnrelatedOrg_NeedsApply` 的 40311 语义：它们是 actor 侧 P1 门控，用户先在闸门放行，再由 P1 判 40311）。
- `TestSiteMember2934_AddMemberGates`（`site_member_2934_test.go:338-360`）：正向 201 + `directly_added=1` + 无 `bind_errors` → **保持**（部分成功分支未改）。
- `TestTransitMemberScope2552_RepeatedAddKeepsSingleRow` / `_NewUserTenantIsLocal`（`transit_site_admin_2552_test.go`）：正向 200 → **保持**（仅全失败分支改状态码）。
- 扫描确认：全仓无断言依赖「site/transit 全失败返回 2xx」——`grep -rn 'bind_errors' backend/handlers/*_test.go` 仅 `site_member_2934_test.go:357`（断言**不得出现**），无旧断言需要翻转。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 网点入口「全部失败」不得 2xx（SD1 红→绿） | `backend/handlers/site_member.go` | `POST /api/sites/:id/members` | IAM bind 全失败（`user_ids` 单用户，mock bind 500） | 后端 | 修前 `201/20100` + `data.bind_errors` + 成员 0 行；修后 `502/50000` + 中文正文 + 无 `bind_errors`/`initial_passwords` 字段 + 成员 0 行 | `bash scripts/verify-3139.sh r1` → `docs/evidence/3139/R1-site-allfail-redgreen.txt` |
| R2 中转入口「全部失败」不得 2xx + 部分成功契约保持（SD2） | `backend/handlers/transit_site_admin.go`、`backend/handlers/site_member.go` | `POST /api/admin/transit-sites/:id/members`、`POST /api/sites/:id/members` | (a) 中转 bind 全失败；(b) 网点两用户一成功一失败 | 后端 | (a) 修前 `200/20000` + `data.bind_errors`；修后 `502/50000` + 中文 + 无 `data` 字段 且成员 0；(b) `201/20100` + `directly_added=1` + `bind_errors=1` + 成员 1 行 | `bash scripts/verify-3139.sh r2` → `docs/evidence/3139/R2-transit-allfail-partial.txt` |
| R3 跨租户闸门锚点集合（SD3 红→绿 + 负例） | `backend/handlers/site_member.go` | `POST /api/sites/:id/members` | (a) 平台租户锚用户 + 商户 org 网点；(b) 存量平台租户网点 + 商户 org 锚用户；(c) 另一商户 org 锚用户；(d) 空 tenant；(e) 共享租户两商户（歧义） | 后端 | (a)(b) `201/20100` + 成员 1 行；(c) `409/40911` + `need_invite` + 成员 0 + 无 IAM bind；(d) `409/40911`；(e) `409`（fail-closed）；修前 (a) 为 `409/40911` | `bash scripts/verify-3139.sh r3` → `docs/evidence/3139/R3-scope-anchors.txt` |
| R4 编译 + 邻居回归 + 三端点失败文案一致性 | `backend/handlers/site_member.go`、`backend/handlers/transit_site_admin.go`（对照 #3136 引入的 merchant_member.go，不修改） | 静态（源码字面量）+ 编译/测试 | 全量编译冒烟；邻居 6 例；merchant/site/transit 三处全失败文案 | 后端 | `go build ./...` 与编译冒烟 exit 0；邻居 6 例全绿；三文件使用同一 `502/50000` 中文文案（计数 3） | `bash scripts/verify-3139.sh r4` → `docs/evidence/3139/R4-build-neighbors-parity.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 一次性测试库 + mock IAM；site `{id: S, tenant_id: shared, org_id: siteOrg, type: normal, status: active}`；actor 上下文 `{ContextKeyTenantID: shared, ContextKeyOrgID: nsOrg, ContextKeyRole: NAMESPACE_ADMIN}`；目标用户 `{tenant_id: shared, org_id: siteOrg}`；mock bind（`/api/v1/organizations/{org}/users/{uid}/bind`）返回 500；body `{"user_ids":[{"user_id":"<目标>","role":"staff"}]}` | `SiteMemberHandler.AddMember`（真实 gin handler，`site_member.go:77`） | `docs/evidence/3139/R1-site-allfail-redgreen.txt` | 首行 provenance；`RED_ALLFAIL_SITE_STATUS=201`、`RED_ALLFAIL_SITE_CODE=20100`、`RED_ALLFAIL_SITE_BIND_ERRORS=1`、`RED_ALLFAIL_SITE_MEMBERS=0`；`GREEN_ALLFAIL_SITE_STATUS=502`、`GREEN_ALLFAIL_SITE_CODE=50000`、`GREEN_ALLFAIL_SITE_MSG_CJK=1`、`GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD=0`、`GREEN_ALLFAIL_SITE_MEMBERS=0`；`R1_OK=1`；末行 `RESULT: PASS` | 只改「两空才 400」而仍返回 `201` → `GREEN_ALLFAIL_SITE_STATUS` 取 201，`R1_OK` 记 0；把全失败也带上 `data.bind_errors` → `GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD` 取 1；修前红样取到 502（`-overlay` 未生效）→ `RED_ALLFAIL_SITE_STATUS` 不是 201，`R1_OK` 记 0 |
| R2 | (a) transit site `{tenant_id: platform, org_id: branchOrg, type: transit}`、目标用户 `{tenant_id: platform}`、mock bind 500、body `{"user_ids":[{"user_id":"<目标>","role":"site_member"}]}`；(b) 普通 site（同 R1）+ 两用户（第一个 bind 200、第二个 500） | `AddTransitSiteMember`（`transit_site_admin.go:419`）、`SiteMemberHandler.AddMember` | `docs/evidence/3139/R2-transit-allfail-partial.txt` | 首行 provenance；`RED_ALLFAIL_TRANSIT_STATUS=200`、`RED_ALLFAIL_TRANSIT_CODE=20000`、`RED_ALLFAIL_TRANSIT_BIND_ERRORS=1`；`GREEN_ALLFAIL_TRANSIT_STATUS=502`、`GREEN_ALLFAIL_TRANSIT_CODE=50000`、`GREEN_ALLFAIL_TRANSIT_MSG_CJK=1`、`GREEN_ALLFAIL_TRANSIT_DATA_FIELD=0`；`PARTIAL_SITE_STATUS=201`、`PARTIAL_SITE_DIRECT=1`、`PARTIAL_SITE_BIND_ERRORS=1`、`PARTIAL_SITE_MEMBERS=1`；`R2_OK=1`；末行 `RESULT: PASS` | 把部分成功也改成 502 → `PARTIAL_SITE_STATUS` 取 502；中转成功码被顺手改成 201 → 邻居 `TestTransitMemberScope2552_*` 转红，`R4` 的 `NEIGHBOR_PASS` 降；中转全失败仍 200 → `GREEN_ALLFAIL_TRANSIT_STATUS` 取 200 |
| R3 | 每子用例独立 `SetupTestDB`（TRUNCATE）：(a) site `{tenant_id: merchantOrg, org_id: siteOrg}` + merchant `{tenant_id: platform, org_id: merchantOrg, status: active}` + 用户 `{tenant_id: platform}` + actor `{tid: merchantOrg, oid: merchantOrg, role: OWNER}`；(b) site `{tenant_id: platform, org_id: siteOrg}` + 同 merchant + 用户 `{tenant_id: merchantOrg}` + actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}`；(c) 同 (a) 网点 + 用户 `{tenant_id: otherOrg}`；(d) 同 (a) 网点 + 用户 `{tenant_id: ""}`；(e) site `{tenant_id: platform}` + merchant A/B 均 `{tenant_id: platform}` + 用户 `{tenant_id: <merchantA org>}` + actor `{tid: platform, oid: nsOrg, role: NAMESPACE_ADMIN}` | `SiteMemberHandler.AddMember`（闸门 `site_member.go:96-116`，判定在 `:108`，改为锚点集合） | `docs/evidence/3139/R3-scope-anchors.txt` | 首行 provenance；`PLATFORM_USER_STATUS=201`、`PLATFORM_USER_CODE=20100`、`PLATFORM_USER_MEMBERS=1`；`LEGACY_SITE_STATUS=201`、`LEGACY_SITE_CODE=20100`、`LEGACY_SITE_MEMBERS=1`；`CROSS_MERCHANT_STATUS=409`、`CROSS_MERCHANT_CODE=40911`、`CROSS_MERCHANT_NEED_INVITE=1`、`CROSS_MERCHANT_MEMBERS=0`、`CROSS_MERCHANT_IAM_BINDS=0`；`EMPTY_TENANT_STATUS=409`、`EMPTY_TENANT_CODE=40911`；`AMBIGUOUS_TENANT_STATUS=409`；`RED_PLATFORM_USER_STATUS=409`、`RED_PLATFORM_USER_CODE=40911`；`R3_OK=1`；末行 `RESULT: PASS` | 谓词放宽成「同 tenant 一律放行」→ `CROSS_MERCHANT_STATUS` 变 201；空锚被放行 → `EMPTY_TENANT_STATUS` 变 201；歧义时退回「任意一个商户」→ `AMBIGUOUS_TENANT_STATUS` 变 201；修前红样取到 201（`-overlay` 未生效）→ `RED_PLATFORM_USER_STATUS` 不是 409 |
| R4 | 工作树（fix commit）+ 主工作树 `tmp/` 作为 `TMPDIR`；邻居 6 个顶层用例；三文件字面量 | `cd backend` 构建/测试 + 源码静态抽取 | `docs/evidence/3139/R4-build-neighbors-parity.txt` | 首行 provenance；`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`PARITY_ALLFAIL_MSG_FILES=3`、`R4_OK=1`；末行 `RESULT: PASS` | #3136 未落地（缺 `merchantMemberScopeAllowed`）→ 编译失败、`BUILD_EXIT` 非 0；只改 site 不改 transit → `PARITY_ALLFAIL_MSG_FILES` 取 2；邻居任一转红 → `NEIGHBOR_PASS` < 6 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3139/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 红/绿运行日志摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **row count**：4 份产物；token 数 R1=10、R2=12、R3=17、R4=6，与合同行逐行对齐。
- **ID set**：`site_members` 行数、`users.tenant_id`、`merchants` 命中数一律从一次性测试库直接读，不用响应体自证；`CROSS_MERCHANT_IAM_BINDS` 由 mock 记录 bind 请求次数得出。
- **language**：全失败响应正文必须含 CJK（`MSG_CJK=1`），不得出现 Go/上游英文原文。
- **derived values**：`PARITY_ALLFAIL_MSG_FILES` = 三文件中含同一 `添加成员失败：…` 字面量的文件数（不得由响应体推断）。
- **negative**：见上表 negative 列（R1 三条、R2 三条、R3 四条、R4 三条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3139.sh r1` | `docs/evidence/3139/R1-site-allfail-redgreen.txt` | exit 0；首行 provenance；含 `RED_ALLFAIL_SITE_STATUS=201`、`RED_ALLFAIL_SITE_CODE=20100`、`RED_ALLFAIL_SITE_BIND_ERRORS=1`、`RED_ALLFAIL_SITE_MEMBERS=0`、`GREEN_ALLFAIL_SITE_STATUS=502`、`GREEN_ALLFAIL_SITE_CODE=50000`、`GREEN_ALLFAIL_SITE_MSG_CJK=1`、`GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD=0`、`GREEN_ALLFAIL_SITE_MEMBERS=0`、`R1_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R1_OK` 为 1 | 全失败仍 201（`GREEN_ALLFAIL_SITE_STATUS` 取 201）或红样取到 502（`RED_ALLFAIL_SITE_STATUS` 不是 201）→ `R1_OK` 取 0；全失败仍下发 `data.bind_errors`（`GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD` 取 1）→ `R1_OK` 取 0 | dev |
| R2 | `bash scripts/verify-3139.sh r2` | `docs/evidence/3139/R2-transit-allfail-partial.txt` | exit 0；首行 provenance；含 `RED_ALLFAIL_TRANSIT_STATUS=200`、`RED_ALLFAIL_TRANSIT_CODE=20000`、`RED_ALLFAIL_TRANSIT_BIND_ERRORS=1`、`GREEN_ALLFAIL_TRANSIT_STATUS=502`、`GREEN_ALLFAIL_TRANSIT_CODE=50000`、`GREEN_ALLFAIL_TRANSIT_MSG_CJK=1`、`GREEN_ALLFAIL_TRANSIT_DATA_FIELD=0`、`PARTIAL_SITE_STATUS=201`、`PARTIAL_SITE_DIRECT=1`、`PARTIAL_SITE_BIND_ERRORS=1`、`PARTIAL_SITE_MEMBERS=1`、`R2_OK=1`；末行 `RESULT: PASS` | 12 个 token 全为期望值且 `R2_OK` 为 1 | 部分成功被改成非 2xx（`PARTIAL_SITE_STATUS` 取 502）→ `R2_OK` 取 0；中转全失败仍 200（`GREEN_ALLFAIL_TRANSIT_STATUS` 取 200）→ `R2_OK` 取 0；红样取到 502（`RED_ALLFAIL_TRANSIT_STATUS` 不是 200）→ `R2_OK` 取 0 | dev |
| R3 | `bash scripts/verify-3139.sh r3` | `docs/evidence/3139/R3-scope-anchors.txt` | exit 0；首行 provenance；含 `PLATFORM_USER_STATUS=201`、`PLATFORM_USER_CODE=20100`、`PLATFORM_USER_MEMBERS=1`、`LEGACY_SITE_STATUS=201`、`LEGACY_SITE_CODE=20100`、`LEGACY_SITE_MEMBERS=1`、`CROSS_MERCHANT_STATUS=409`、`CROSS_MERCHANT_CODE=40911`、`CROSS_MERCHANT_NEED_INVITE=1`、`CROSS_MERCHANT_MEMBERS=0`、`CROSS_MERCHANT_IAM_BINDS=0`、`EMPTY_TENANT_STATUS=409`、`EMPTY_TENANT_CODE=40911`、`AMBIGUOUS_TENANT_STATUS=409`、`RED_PLATFORM_USER_STATUS=409`、`RED_PLATFORM_USER_CODE=40911`、`R3_OK=1`；末行 `RESULT: PASS` | 17 个 token 全为期望值且 `R3_OK` 为 1 | 另一商户 org 用户被放行（`CROSS_MERCHANT_STATUS` 取 201）→ `R3_OK` 取 0；空 tenant 被放行（`EMPTY_TENANT_STATUS` 取 201）→ `R3_OK` 取 0；歧义时误命中单一商户（`AMBIGUOUS_TENANT_STATUS` 取 201）→ `R3_OK` 取 0；红样取到 201（`RED_PLATFORM_USER_STATUS` 不是 409）→ `R3_OK` 取 0 | dev |
| R4 | `bash scripts/verify-3139.sh r4` | `docs/evidence/3139/R4-build-neighbors-parity.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`PARITY_ALLFAIL_MSG_FILES=3`、`R4_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R4_OK` 为 1 | site 与 transit 文案不一致（`PARITY_ALLFAIL_MSG_FILES` 取 2）→ `R4_OK` 取 0；编译失败（`BUILD_EXIT`/`COMPILE_SMOKE_EXIT` 非 0）→ `R4_OK` 取 0；邻居任一失败（`NEIGHBOR_PASS` 小于 6）→ `R4_OK` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 gin handler + 一次性测试库；`-overlay` 修前红样 + 修后绿样（同一用例） |
| R2 | runtime | 中转全失败红绿 + 网点部分成功；DB 行数为断言源 |
| R3 | runtime | 五种归属夹具（平台租户锚 / 存量站点 / 跨商户 / 空锚 / 歧义）+ 修前红样 |
| R4 | runtime+build | `go build ./...` + 编译冒烟 + 邻居 6 例 + 静态文案一致性 |

### Files（变更文件清单）

- `backend/handlers/site_member.go`
- `backend/handlers/transit_site_admin.go`
- `backend/handlers/site_member_3139_test.go`
- `scripts/verify-3139.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3139/plan.md`
- `docs/evidence/3139/R1-site-allfail-redgreen.txt`
- `docs/evidence/3139/R2-transit-allfail-partial.txt`
- `docs/evidence/3139/R3-scope-anchors.txt`
- `docs/evidence/3139/R4-build-neighbors-parity.txt`
- `docs/evidence/3139/evidence.json`
- `docs/evidence/3139/pre-ready-3139.json`

### Workload

- Size: M
- Basis: 5 个产品/测试/文档文件（2 个生产 handler + 1 个新测试 + 1 个新 runner + 1 个 API 契约文档）+ 4 条证据行；无 migration；外部前置 = 同仓 Issue #3136
- Confidence: high（三处根因按 `file:line` 定位；端点按注册表写法过 `api-endpoint-check`；夹具复用既有 mock IAM / testfixtures）
- Checks（selector 输出）：`light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`；`WARN:CHECK_UNKNOWN_TAG` = `status:todo`、`size:S`、`scope:backend`（仓库标签词汇，非 check 模块）；`WARN:CHECK_CAP` 丢弃项按内联最小步骤处理（本单无 session/.rpt、无前端、无迁移，未使用 core-doc-check / db-migration-check / frontend-diag 模块，对应判断按 §1/§2.4 内联完成）

## Input Truth & Tool Preflight（摘要）

- **Source of truth**：`docs/spec/api/api.md` §12（三个成员创建端点同构）+ §7（网点归属 = 商户 org / 中转 = 平台租户）+ #3136 Accepted Plan（D2 锚集合 / D3 全失败 502）> handler 实现 > 既有测试；三者在「全失败 2xx」「闸门单值锚」两处不一致，本单按目标口径收敛。
- **差异核对**：Issue 正文复现 ② 的行序与 `hasSiteAccess` 冲突（会先 404），已在 §0.1 更正并给出真实可达形态 A/B；正文「#3136 已修」更正为「#3136 计划已接受、未落地 → 硬前置」。
- **损坏输入拒绝规则**：见 §1「损坏输入拒绝规则」（0 行商户 / 歧义 / 空 tenant 三种必须分别走到显式分支）。
- **工具预检**：`-overlay` 仅替换声明文件；红样运行允许非 0 但必须取到旧行为 token；mock IAM 不模拟组织树 → P1 门控通过 actor 角色绕过，由既有 `TestP1Gate2114_*` 覆盖。
- **重命令边界**：runner 内只有 `go build ./...`、`go test ./handlers -run '<选择器>'`、`go test ./... -run '^$'`（编译冒烟），全部经 `scripts/heavy-run.sh`；不跑全量 `go test ./...`（P20：产物不得含全量痕迹）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 全失败 = `502/50000` + 固定中文「添加成员失败：身份服务暂时不可用，请稍后重试」，且**不带** `data.bind_errors`/`initial_passwords`；部分成功保持各端点原成功码 + `bind_errors`（`target_semantics`）；现状 2xx 记作 `historical_baseline` | Architect（Owner 可改判） | 本计划接受即锁定 | 若把部分成功也改非 2xx，会让 PC 端既有 `bind_errors` 分支失效（`frontend-pc` 需同批改动）→ 另立；若给 502 加 `data`，会与 #3136 逐字口径分叉 → `R4` 一致性闸判红 |
| D2 网点闸门锚集合 = `{JWT tenant, sites.tenant_id, merchants.org_id, merchants.tenant_id}`（末项随 #3136 `merchantMemberScopeAllowed` 口径，`target_semantics`）；单值比较记作 `historical_baseline` | Architect | 本计划接受即锁定 | 不含 `merchants.tenant_id` 时 §0.1 形态 A（中转域缓存用户加入普通网点）仍被误判 → 该可达缺陷无法收口；放宽成「同 tenant 一律放行」会让另一商户用户被绑定 → R3(c) 判红 |
| D3 判定实现单一 owner = #3136 的 `merchantMemberScopeAllowed`；本单只加 `siteUserScopeAllowed`（装配锚点 + 空锚拦截 + `sites.tenant_id` 兜底），不得复制第二份等价谓词 | Architect | #3136 落地后按其真实签名复用（命名/签名可变，语义不可分叉）。本单 R3(a) 的正向能力依赖 #3136 D2 的 `merchants.tenant_id` 锚；若 #3136 评审中收窄该锚，按 `root_cause: plan_gap` 升级补计划 | #3136 未落地 → `/work` HOLD（依赖未满足），不得临时实现一份「稍后替换」的谓词 |
| D4 商户解析歧义 / 0 行 → fail-closed（只用 `{tid, sites.tenant_id}`），沿用 `merchantForSite` 的歧义纪律（#2248/#2338） | Architect | 本计划接受即锁定 | 歧义时猜一个商户会让另一商户成员被绑定；代价是「共享租户 + 平台租户网点」的少数组合仍可能误 409——已由 `AMBIGUOUS_TENANT_STATUS=409` 显式钉死，风险记录在案 |
| D5 闸门顺序 = 先载入 site 再判定（站点不存在时 404 优先于 409） | Architect | 本计划接受即锁定 | 若要求保持 409 优先，则锚点缺 `sites.tenant_id`，形态 A 无法收口；既有用例无此顺序断言（§既有断言影响） |
| D6 不改 `users.tenant_id` 写锚（保持 #2274 的 org 锚 / 中转的 `site.TenantID`），不做存量回填 | Architect | 本计划接受即锁定 | 改写锚属 DDL 级回填 + 多处读取面核查，另立 |
| D7 全量回归不在本单行级执行（#2651）：行级只跑受影响用例族 + 编译冒烟，全量由 Gate-Board #2450 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D8 「已是成员」幂等语义不在本单（网点/中转仍 `400/40001|40002`，与商户路径 `already_member` 不同） | Architect + Owner | 本计划接受即锁定 | 若在本单同步实现，需改共享 `addMembersCore`（影响 merchant/site/transit 三入口）→ 文件数与验收面超限，另立 Follow-up |
| D9 `#3136` 是本单硬前置（谓词 + 逐字文案），`/work` 必须 `work_deps.sh` 校验后 HOLD 等待 | Architect | #3136 `status:done` 且 `merchantMemberScopeAllowed` 在 claim base 可见 | 前置未完成即开工 → 会写出第二份谓词或文案不一致，`R4` 必红 |

## Out of Scope

- **`addMembersCore` 幂等语义**（「已是成员」是否计入 `directly_added` + `already_member`）：本单不改共享 core，网点/中转重复提交仍 `400/40001` / `40002`；与 #3136 RC4 的对称化另立 Issue（D8）。
- **中转入口新增跨租户闸门**：`AddTransitSiteMember` 当前无闸门（本单只修全失败语义），其越权面判定属独立设计，不在本单。
- **`users.tenant_id` 写锚重构与存量回填**（D6）。
- **前端（`frontend-pc`）改动**：`502` 走 axios `catch` 兜底文案；为逐字段文案需要渲染测试环境，另立。
- **IAM（beaconiam）侧改动**：上游 bind/用户列表接口无需变更。
- **零/空 tenant 放行**：维持拦截语义，不新增放行分支（R3(d) 钉死）。
- **`sites.tenant_id` 历史值清理**（平台租户遗留网点）：属数据迁移，另立。
- **不翻转任何既有断言**（见「既有断言影响」表）。

## Dependencies

- #3136

> 前置内容：唯一锚点谓词 `merchantMemberScopeAllowed`（计划 §2.1 引入，本单只复用）与 `502/50000` 中文文案口径（计划 §2.5）。前置未 `status:done` 时 `/work` 必须 HOLD（`work_deps.sh` 返回 `HOLD`），不得先写临时谓词（Decision Lock D3/D9）。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3139 --summary-file tmp/pre-ready-3139-summary.md --changed-files tmp/pre-ready-3139-changed.txt --evidence-file docs/evidence/3139/evidence.json --report docs/evidence/3139/pre-ready-3139.json`
- 受影响命令（P4）：`bash scripts/verify-3139.sh r1`、`bash scripts/verify-3139.sh r2`、`bash scripts/verify-3139.sh r3`、`bash scripts/verify-3139.sh r4`（本单四条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点加成员「返回 201 但一个人都没加」 | IAM bind 全失败（5xx/超时）或 `new_users` 建号失败 | 成功分支只判「`DirectlyAdded` 与 `BindErrors` 都空」才 400，其余一律 201（`site_member.go:133`） | 既有用例只覆盖全成功路径；无「全失败」断言 | 中转入口（`transit_site_admin.go:464`）、商户入口已被 #3136 覆盖 | handler 响应组装 | 修前全失败 `201/20100` + `bind_errors`；修后 `502/50000` + 中文 + 无 `data` | token 必须分「全失败 / 部分成功」两态（R1/R2 各自独立） |
| 中转加成员「200 但一个人都没加」 | 同上 | 同上（中转成功码是 200/20000） | 无全失败用例 | 网点入口（SD1） | handler 响应组装 | 修前 `200/20000` + `data.bind_errors`；修后 `502/50000` | 三端点文案一致性闸（`PARITY_ALLFAIL_MSG_FILES=3`） |
| 把本商户的人加进本商户网点被判「属于其他商户」 | 用户缓存写锚 = 商户 org / 平台租户，而 JWT `tid` = 另一种锚 | 闸门用 `target.TenantID != tenantID` 单值比较（`site_member.go:108`），身份空间有三种合法锚 | `#2428` 用例的 site/用户/actor 三值相同 → 永远走不到「锚不同」分支 | 商户成员路径（#3136 RC1）；中转入口无闸门 | handler 谓词 | 修前形态 A/B 均 `409/40911`；修后 `201/20100` + 成员 1 行 | 夹具必须让三种锚互不相等（否则缺陷被掩盖） |
| 跨商户用户被顺手放行 | 谓词放宽过度（「同 tenant 即放行」） | 弱谓词 | 既有 2428 用例无 merchants 行，锚集合只剩 tid | 任意放宽点 | handler 谓词 | `CROSS_MERCHANT_STATUS=409` 恒断言 | 负例夹具与目标商户同 tenant、不同 org |
| 空 tenant 用户被绑定 | 锚集合包含空串（`"" == ""`） | 未显式拦截零锚 | 无空锚用例 | 任意租户比较 | handler 谓词 | `EMPTY_TENANT_STATUS=409` | token 独立于跨商户 token |
| 共享租户多商户时误判 | `merchants.tenant_id` 回退不唯一 | 歧义未 fail-closed | 无歧义用例 | `uniqueMerchantName` 同类历史缺陷（#2248/#2338） | 解析层（沿用 `merchantForSite`） | `AMBIGUOUS_TENANT_STATUS=409` | 歧义夹具常驻 R3(e) |
| 闸门顺序掩盖缺陷 | 闸门在 site 载入之前执行 | 锚点需要 `sites.tenant_id`，但原代码先判后载 | 无顺序断言 | 其它「先判后载」入口 | handler 结构 | 修后 `site == nil` 分支不存在；不存在站点返回 404 | 直接读 `site` 结构体，禁止二次查询绕过 |
| 文案/状态码在与商户路径之间漂移 | 三个 handler 各写一份响应 | 无共享常量 | 无跨端点一致性用例 | merchant/site/transit 三入口 | 响应组装（短期靠 token 闸，长期靠共享常量） | `PARITY_ALLFAIL_MSG_FILES=3` | 已在 Out of Scope 记录「抽常量」为后续收敛项 |
| 修好网点、漏掉中转 | 只改被 issue 点名的文件 | 同类分支未并列扫描 | 无「同形态全仓扫描」步骤 | `grep 'DirectlyAdded) == 0 && len(res.BindErrors) == 0'` 只剩 2 处 | 全仓扫描 | R1+R2 各自红绿 | 计划要求「同形态 grep 全仓」写入 Work Summary |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3139/R1-site-allfail-redgreen.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3139/R2-transit-allfail-partial.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3139/R3-scope-anchors.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3139/R4-build-neighbors-parity.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*

