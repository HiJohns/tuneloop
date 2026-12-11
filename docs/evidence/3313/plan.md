## Accepted Plan (Rev 1)

Issue: #3313 — [Bug] 两阶段注册提交的收货地址被丢弃（form_data 有、user_addresses 为空）——确认订单页地址为空
Checks-Index: v1
Tags: bug, code:go, code:js, api-contract, doc

[Core Update Required]

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug" --files "backend/handlers/registration_helpers.go,backend/handlers/registration_address_3313_test.go,frontend-mobile/src/pages/Register.jsx,docs/spec/api/api.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_CAP dropped=...`（14 项，含 `frontend-ui-interaction-check` / `db-migration-check` / `core-doc-check` / `reachability` / `e2e-replay-assertion`）：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：H5 侧唯一交互变化是 `dialog.alert` 提示，由 R6 的 `render(` + `fireEvent` 真值用例承担）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：零 `backend/database/migrations/` 变更、零模型/列变更，`user_addresses` 表与模型已存在）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档核对结果见 `## Core Update`，api.md + cases 同批更新）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：新增分支的入口逐条列在 R1–R5 的「入口/路由」列，均由真实 handler 事务入口触发）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非报表/回放链路；正确性由 handler 级真实 Postgres 事务用例判定）。
> - `frontend-diag`：Issue 标题/正文无 `ReferenceError`/`TypeError`/`Console`/白屏类描述，属数据落库缺失而非前端运行时异常，不触发 Step 1 取证流程；H5 侧「静默吞错」的代码事实已在本文件「现状核对」第 10 行给出（`apiFetch` 非 2xx 不抛异常、返回值未检查、catch 只 `console.error`），无需用户补 Console 截图。
> - 本轮未执行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 两阶段注册前端把地址放进 `body.address = { province, city, district, detail, postal_code }` 一并提交会话 | `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:187-188` |
| 2 | 后端把 `address` 原样存进 `registration_sessions.form_data`（`registerForm.Address`） | `backend/handlers/registration_session.go:128,155`；`backend/handlers/registration_helpers.go:21-32` |
| 3 | `registerForm.Address` **零消费点**：`grep -rn "form.Address" backend/handlers/*.go` → 0；`grep -rn "UserAddress" backend/handlers/registration_helpers.go` → 0 | 同左 |
| 4 | 建户收敛点 = `completeRegistrationFromSession`（支付回调 `applySideEffects` 的 `membership` 分支进入；`rebind` 复用同一路径） | `backend/handlers/registration_helpers.go:284`；`backend/handlers/wechatpay_callback.go:363-370`；`backend/handlers/registration_session.go:454` |
| 5 | `if localUser != nil` 块内已有照片迁移/第二证件批次，**没有地址** | `backend/handlers/registration_helpers.go:344-376` |
| 6 | 地址必填口径与去重口径的既有单一权威：`addressRequiredFields`（`district` 故意不入必填，D2）、`firstBlankAddressField`、`CreateAddress` 的去重谓词 | `backend/handlers/user_address.go:84-109,165-179` |
| 7 | `user_addresses` 模型：无唯一索引；`is_default` 默认 false；`recipient_name`/`phone`/`province`/`city`/`district`/`detail`/`postal_code` 均可空（列非 NULL + 空串，校验在应用层） | `backend/models/models.go:1264-1277`；迁移 058 口径见 `user_address.go:96-100` 注释 |
| 8 | 生产路径全部在**事务内**执行（回调 `applySideEffectsAndRecord` 先 `db.Begin()`；优惠全额 waiver 分支同样 `tx := db.Begin()`）；既有 handler 测试直接传 `db`（非事务） | `backend/handlers/wechatpay_callback.go:151-186`；`backend/handlers/wechatpay_prepay.go:378-390`；`backend/handlers/registration_session_test.go:470-533` |
| 9 | **Postgres 事务内单条语句失败会 abort 整事务**（后续语句全部 `current transaction is aborted`）→ 地址写失败若不做 savepoint 隔离，会连带把「session 置 completed / 建户激活」一起打回，违反「选填项失败不得阻断已支付注册」 | 事务语义；仓库内无既有 `SavePoint`/`RollbackTo` 用法（`grep -rn "SavePoint\|RollbackTo" backend --include=*.go` → 0） |
| 10 | H5 旧注册页在 `POST /api/auth/register` 成功后另发 `POST /api/user/addresses`：`apiFetch` 对非 2xx **不抛异常**，返回值未被检查，`catch` 只 `console.error` → 地址保存失败被静默吞掉 | `frontend-mobile/src/pages/Register.jsx:145-158`；`frontend-mobile/src/services/api.js:550-591` |
| 11 | `Register.jsx` 仅被 `App-H5.jsx` 引入，`app.config.ts` 的 `h5Pages`/`weappPages` 均无 register 页 → **仅 H5 可达**；其中的原生 `<select>` 不构成 weapp 可达性问题（weapp 两阶段页用 Taro `Picker`） | `frontend-mobile/src/App-H5.jsx:118,327`；`frontend-mobile/src/app.config.ts:1-110`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:338-369` |
| 12 | 端点均已注册，本单**不新增路由**：`POST /api/auth/registration-sessions`、`GET /api/user/addresses`、`POST /api/user/addresses` | `backend/main.go:195,796-797`；`bash scripts/api-endpoint-check.sh --extract` 命中同三条 |
| 13 | 既有 registration 测试的 `form` 均不含 address（`grep -rn "Address:" backend/handlers/registration*_test.go` → 0）→ 新增落库只在「有地址」时触发，**无需翻转既有断言** | 同左 |
| 14 | 测试库已含 `user_addresses`（`testfixtures.allTables`），`applySideEffects` 用例可直接断言行内容 | `backend/handlers/testfixtures/db.go:40` |
| 15 | 缺陷已复现的会话实例（Issue 正文）：`form_data.address={"province":"上海市","city":"徐汇区","detail":"五角场",...}`、`user_addresses` 行数 0、日志无 `POST /api/user/addresses` | `#3313` 正文「现象」 |

## 变更设计（实现前锁定）

### D1 落库点 = `completeRegistrationFromSession`（唯一建户收敛点）

在 `if localUser != nil {` 块内、照片迁移与 `ensureSecondDocBatch` 之后追加一次调用。选这里而非 `CreateRegistrationSession`：账户在支付回调才建（两阶段），会话创建阶段用户可能永不支付；放回调内可与「账户激活」同一事务提交，且 `rebind` 路径自动复用同一实现。

```go
// #3313: 两阶段注册表单里的收货地址必须落 user_addresses（选填项：
// 写库失败不得阻断已支付建户，但必须留痕）。
persistRegistrationAddressBestEffort(tx, localUser, &form, now)
```

### D2 取值与必填判定：复用现有唯一口径，禁止第二份定义

- `province`/`city`/`detail` 非空才建（与 `firstBlankAddressField` 的必填集一致：`district` 可空，直辖市/特别行政区无区级）。
- 不新写「必填字段列表」：构造 `addressWriteRequest` 后调用 `firstBlankAddressField(req) != ""` → 直接跳过（不建行、不报错、不写审计）。
- `recipient_name` = `form.Name`（trim）→ 空则回退 `localUser.Name`；`phone` = `form.Phone`（trim）→ 空则回退 `localUser.Phone`。
- `map[string]interface{}` 取值只接受 `string`（非 string 视为空）；`postal_code`/`district` 直传。

### D3 幂等：复用 `CreateAddress` 的重复判定谓词（单一权威）

去重谓词 = `user_id + recipient_name + phone + detail`（与 `user_address.go:174-179` 完全一致），命中即跳过。回调重放（同 out_trade_no）本就由 `session.Status == "completed"` 提前返回；本谓词覆盖「会话被重置后重放」「同一用户在别处已建过同一地址」两种情形，且**不会**产出 `POST /api/user/addresses` 会判定为重复(40900) 的行。

### D4 `is_default` 口径

`is_default = true` **当且仅当**该用户当前 `user_addresses` 行数为 0（新建用户的首条地址即默认地址）；已有地址时新行 `is_default=false`，且不修改既有行的 `is_default`。

### D5 失败隔离：SAVEPOINT + ROLLBACK TO + 审计留痕（不得阻断已支付建户）

```go
const addrSavepoint = "sp_registration_address"

// persistRegistrationAddressBestEffort 隔离「选填地址」的写库失败（#3313）：
// Postgres 事务内语句失败会 abort 整事务，必须用 savepoint 回滚到子事务点，
// 否则已支付的建户/会话完成会一起回滚。
func persistRegistrationAddressBestEffort(tx *gorm.DB, user *models.User, form *registerForm, now time.Time) {
	if user == nil {
		return
	}
	isolated := tx.Exec("SAVEPOINT " + addrSavepoint).Error == nil
	err := persistRegistrationAddress(tx, user, form, now)
	if err == nil {
		if isolated {
			if relErr := tx.Exec("RELEASE SAVEPOINT " + addrSavepoint).Error; relErr != nil {
				log.Printf("[register] release address savepoint failed user=%s: %v", user.ID, relErr)
			}
		}
		return
	}
	if isolated {
		if rbErr := tx.Exec("ROLLBACK TO SAVEPOINT " + addrSavepoint).Error; rbErr != nil {
			log.Printf("[register] rollback address savepoint failed user=%s: %v", user.ID, rbErr)
		}
	}
	// 红线：禁止只 log.Printf 后无痕——失败进审计表（同一事务提交，可离线追溯）。
	log.Printf("[register] address persist failed user=%s: %v", user.ID, err)
	writeAuditLog(tx, user.TenantID, user.ID, "registration_address_persist_failed", "user", user.ID,
		map[string]interface{}{"error": err.Error(), "source": "registration_session"})
}
```

`SAVEPOINT` 用 `tx.Exec` 而非 `tx.SavePoint()`：后者把错误累积到同一个 `*gorm.DB` 实例，会污染后续 `tx.Model(&session).Updates(...)`（`getInstance` 复制 `Error`）。生产路径恒在事务内，`SAVEPOINT` 恒可用；若调用方不在事务内（仅历史测试用法），`isolated=false` 时退化为直接写并仍按失败留痕。

### D6 `persistRegistrationAddress`：纯落库，失败即上抛

```go
func persistRegistrationAddress(tx *gorm.DB, user *models.User, form *registerForm, now time.Time) error {
	req, ok := addressRequestFromRegisterForm(form, user)
	if !ok {
		return nil // 未填/填得不完整：选填项，静默跳过（不建行）
	}
	var existing models.UserAddress
	err := tx.Where("user_id = ? AND recipient_name = ? AND phone = ? AND detail = ?",
		user.ID, req.RecipientName, req.Phone, req.Detail).First(&existing).Error
	if err == nil {
		return nil // 幂等：已存在同地址
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return err
	}
	var count int64
	if err := tx.Model(&models.UserAddress{}).Where("user_id = ?", user.ID).Count(&count).Error; err != nil {
		return err
	}
	addr := models.UserAddress{
		ID: uuid.New().String(), UserID: user.ID,
		RecipientName: req.RecipientName, Phone: req.Phone,
		Province: req.Province, City: req.City, District: req.District,
		Detail: req.Detail, PostalCode: req.PostalCode,
		IsDefault: count == 0, CreatedAt: now, UpdatedAt: now,
	}
	return tx.Create(&addr).Error
}
```

### D7 H5 旧注册页：只修「静默吞错」，不改 `/auth/register` 契约

`frontend-mobile/src/pages/Register.jsx` 的地址保存改为**检查结果码**（20000 = 新建、40900 = 已存在，均算成功），失败（含网络异常）用 `dialog.alert` 明确告知并保持注册成功不回滚；`409` 以外的错误码必须可见。

```js
if (province && city && detail) {
  let addrOk = false
  try {
    const addrResp = await apiFetch(`${baseUrl}/user/addresses`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        recipient_name: name.trim(), phone: phone.trim(),
        province, city, district, detail, postal_code: postalCode,
      }),
    })
    const addrBody = await addrResp.json().catch(() => null)
    addrOk = !!addrBody && (addrBody.code === 20000 || addrBody.code === 40900)
  } catch (e) {
    console.error('[Register] address save failed', e)
  }
  if (!addrOk) {
    // #3313: 选填项失败不阻断注册，但必须让用户看到（禁止静默吞错）。
    await dialog.alert('收货地址保存失败，可在「我的 → 收货地址」重新填写')
  }
}
```

不改 `is_default: true` 语义（H5 旧流程的首条地址即默认，与 D4 等价），不改 `POST /api/auth/register` 的请求体（该端点不接收 address；改成后端落库属契约变更，本单不做）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 两阶段建户落地址（字段映射 + 首条为默认） | `backend/handlers/registration_helpers.go`、`backend/handlers/registration_address_3313_test.go` | `applySideEffects` → `completeRegistrationFromSession`（`membership` + `session_id`） | 会话 `form_data` 含完整 `address`（province/city/detail/postal_code） | 后端（真实 Postgres 事务） | `user_addresses` 新增 1 行：`recipient_name`=表单 name、`phone`=表单 phone、province/city/district/detail/postal_code 逐字一致、`is_default=true` | `bash scripts/verify-3313.sh r1` → `docs/evidence/3313/R1-address-persist.txt`（`REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1`） |
| R2 回调重放 / 已存在同地址不产生重复行 | `backend/handlers/registration_helpers.go`、`backend/handlers/registration_address_3313_test.go` | 同一 `applySideEffects` 二次调用 + 预置同地址行 | 首次完成后重放；以及建户前该用户已有同 `recipient/phone/detail` 地址 | 后端（真实 Postgres 事务） | 两种路径下 `user_addresses` 该用户行数恒为 1 | `bash scripts/verify-3313.sh r2` → `docs/evidence/3313/R2-replay-idempotent.txt`（`REG_ADDR_REPLAY_ROWS=1`） |
| R3 未填地址不建行且注册照常完成 | `backend/handlers/registration_helpers.go`、`backend/handlers/registration_address_3313_test.go` | `applySideEffects` → `completeRegistrationFromSession` | `form_data` 无 `address` | 后端（真实 Postgres 事务） | `user_addresses` 行数 0，`registration_sessions.status=completed`，无 `registration_address_persist_failed` 审计行 | `bash scripts/verify-3313.sh r3` → `docs/evidence/3313/R3-skipped-when-absent.txt`（`REG_ADDR_ABSENT_ROWS=0`） |
| R4 地址写库失败不阻断已支付建户 + 审计留痕 | `backend/handlers/registration_helpers.go`、`backend/handlers/registration_address_3313_test.go` | `applySideEffects` → `completeRegistrationFromSession`（落库失败注入：删除 `user_addresses` 表后执行事务） | `form_data` 含完整 `address`，写库必失败 | 后端（真实 Postgres 事务） | `applySideEffects` 返回 nil；`registration_sessions.status=completed`；`audit_logs.action=registration_address_persist_failed` 恰 1 行 | `bash scripts/verify-3313.sh r4` → `docs/evidence/3313/R4-failure-isolated.txt`（`REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1`） |
| R5 `is_default` 仅在用户无地址时置真 | `backend/handlers/registration_helpers.go`、`backend/handlers/registration_address_3313_test.go` | `applySideEffects` → `completeRegistrationFromSession` | 用户预先已有 1 条地址（`is_default=false`） | 后端（真实 Postgres 事务） | 新行 `is_default=false`，既有行 `is_default` 不被改写 | `bash scripts/verify-3313.sh r5` → `docs/evidence/3313/R5-default-flag.txt`（`REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0`） |
| R6 H5 旧注册页地址保存失败必须可见（不再静默吞错） | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx` | H5 `/register` 页（`render(` + `fireEvent` 提交注册表单） | 注册 20000 且 `POST /api/user/addresses` 返回 500；以及地址保存 20000 的对照态 | H5（jsdom 渲染） | 失败态：`dialog.alert` 被调用且文案含「收货地址保存失败」；对照态：不出现该告警；两态均完成跳转 | `bash scripts/verify-3313.sh r6` → `docs/evidence/3313/R6-h5-alert-render.txt`（`REG_ADDR_H5_CASES_PASS=2`） |
| R7 api.md 记录注册会话地址落库语义 | `docs/spec/api/api.md` | `POST /api/auth/registration-sessions` 章节 | 文档静态内容 | 文档 | 新增「收货地址落库（#3313）」段，含必填/去重/默认/失败留痕四条口径 | `bash scripts/verify-3313.sh r7` → `docs/evidence/3313/R7-api-md.txt`（`API_MD_3313=1`） |
| R8 用例文档登记两端地址落库时点 | `docs/cases/registration-h5.md` | `## H5 vs weapp 注册差异` 表「收货地址」行 | 文档静态内容 | 文档 | 该行写明 H5 = 注册后独立 `POST /api/user/addresses`、weapp = 回调建户事务内落库 | `bash scripts/verify-3313.sh r8` → `docs/evidence/3313/R8-cases-registration.txt`（`CASES_REG_3313=1`） |
| R9 平台差异清单登记 A25 条目 | `docs/cases/h5-weapp-differences.md` | §2 可被接受差异清单 | 文档静态内容 | 文档 | 新增 `A25` 行：两端机制不同、注册后收货地址均可用且默认语义一致 | `bash scripts/verify-3313.sh r9` → `docs/evidence/3313/R9-h5weapp-a25.txt`（`H5WEAPP_A25=1`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `seedSession` + `form.Address={province:"上海市",city:"徐汇区",district:"",detail:"五角场",postal_code:"200001"}`；`applySideEffects` 在 `db.Transaction` 内调用 | `completeRegistrationFromSession`（支付回调侧效 `membership` 分支） | `docs/evidence/3313/R1-address-persist.txt` |
| R2 | ① 同一 record 二次 `applySideEffects`（session 已 completed）② 建户前预插同 `recipient/phone/detail` 行 | 同上 | `docs/evidence/3313/R2-replay-idempotent.txt` |
| R3 | `form.Address == nil` | 同上 | `docs/evidence/3313/R3-skipped-when-absent.txt` |
| R4 | 完整 `form.Address` + `db.Migrator().DropTable(&models.UserAddress{})`（`t.Cleanup` 重建） | 同上 | `docs/evidence/3313/R4-failure-isolated.txt` |
| R5 | 预插 1 条 `detail="其他地址"`/`is_default=false` 行 + 完整 `form.Address` | 同上 | `docs/evidence/3313/R5-default-flag.txt` |
| R6 | 表单：name/phone(1[3-9]xxxxxxxxx)/password/confirm/省=上海市/市=徐汇区/详细地址=五角场；`POST /api/auth/register`→20000+token；`POST /api/user/addresses`→①50000 ②20000 | H5 `/register` 页 `fireEvent.click('注  册')` | `docs/evidence/3313/R6-h5-alert-render.txt` |
| R7 | 静态文档内容 | `docs/spec/api/api.md` | `docs/evidence/3313/R7-api-md.txt` |
| R8 | 静态文档内容 | `docs/cases/registration-h5.md` | `docs/evidence/3313/R8-cases-registration.txt` |
| R9 | 静态文档内容 | `docs/cases/h5-weapp-differences.md` | `docs/evidence/3313/R9-h5weapp-a25.txt` |

### Assertions

- headers（R1 artifact）：首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`；末行 `RESULT: PASS`。
- token（唯一源 = 本计划 `## Evidence Contract`）：R1 `REG_ADDR_PERSISTED=1`/`REG_ADDR_IS_DEFAULT=1`、R2 `REG_ADDR_REPLAY_ROWS=1`、R3 `REG_ADDR_ABSENT_ROWS=0`、R4 `REG_ADDR_FAIL_BLOCKED=0`/`REG_ADDR_FAIL_AUDIT_ROWS=1`、R5 `REG_ADDR_FIRST_DEFAULT=1`/`REG_ADDR_SECOND_DEFAULT=0`、R6 `REG_ADDR_H5_CASES_PASS=2`、R7 `API_MD_3313=1`、R8 `CASES_REG_3313=1`、R9 `H5WEAPP_A25=1`。
- row count（R1）：该用户 `user_addresses` 行数 **恰 1**；R2：两种路径下均 **恰 1**；R5：**恰好 2 行**（1 旧 + 1 新），默认行唯一。
- derived values（R1）：`recipient_name == form.Name`、`phone == form.Phone`、`province/city/district/detail/postal_code` 与 `form_data.address` 逐字相等。
- language（R6）：告警文案为中文且含「收货地址保存失败」；不得出现英文原文 `address save failed` 作为唯一提示。
- provenance：artifact 由 post-fix 干净 worktree 生成（`dirty=false`），commit 可解析。
- negative：R1 不得出现 `REG_ADDR_PERSISTED=0`；R3 不得出现 `registration_address_persist_failed` 审计行；R4 不得出现 `REG_ADDR_FAIL_BLOCKED=1`（即会话未被阻断）；R6 失败态不得只 `console.error` 而无 `dialog.alert`（对照态也不得误报告警）。

## Input Truth & Tool Preflight

| 输入 | source of truth | 核对方式 | 冲突处理 |
|------|-----------------|----------|----------|
| 缺陷形态（地址被丢弃） | Issue 正文复现数据（会话 `8427ebe5…`、`form_data.address`、`user_addresses`=0、无 `POST /api/user/addresses` 日志） | 代码核对：`form.Address` 零消费点 + 建户块无地址写入 | 若代码已存在落库点 → 判「任务已达成」，本计划作废 |
| 地址必填/去重口径 | `backend/handlers/user_address.go`（`addressRequiredFields` / `firstBlankAddressField` / `CreateAddress` 去重谓词） | 复用同一函数，不复制列表 | 口径不一致 → 以 `user_address.go` 为准，禁止另写 |
| 事务边界 | `applySideEffectsAndRecord`（`db.Begin()`）与 waiver 分支（`tx := db.Begin()`） | 逐处核对调用点在事务内 | 非事务调用方（仅历史测试）退化为无 savepoint 直写，并仍留痕 |
| 前端可达性 | `App-H5.jsx` / `app.config.ts` | 确认 `Register.jsx` 仅 H5 可达 | 若发现 weapp 也可达 → 必须改用 Taro 控件（本单不做） |
| 端点点位 | `backend/main.go` 路由注册表 | `bash scripts/api-endpoint-check.sh --extract` / `--check` 本计划 | `UNKNOWN>0` → 先改文档，不得按文档补路由 |

工具盲区与替代验证：

- Go 用例只覆盖 handler 事务入口，**不覆盖**微信真实回调网络链路 → 真实链路由既有 `TestPaymentCallback_SessionFlow_RealCallback` 护住，本单不改该路径。
- H5 用例在 jsdom 渲染，**不覆盖** weapp 真机；本单 weapp 侧零前端改动（后端落库）。
- 文档行由 `grep` 静态断言，不做语义评审 → review 阶段由审计员人工核对文案与实际行为一致。

## Decision Lock

| # | 决策 | 取值 | 责任人 / 锁定条件 |
|---|------|------|-------------------|
| D1 | 落库位置 | `completeRegistrationFromSession`（唯一建户收敛点，回调 + rebind 共用） | architect（本计划锁定） |
| D2 | 必填判定 | 复用 `firstBlankAddressField`（`district` 可为空）；`province`/`city`/`detail` 任一空 → 不建行、不报错 | architect（锁定） |
| D3 | 幂等谓词 | `user_id + recipient_name + phone + detail`（与 `CreateAddress` 去重口径一致），命中即跳过 | architect（锁定） |
| D4 | `is_default` | 仅当该用户 `user_addresses` 行数为 0 时置 true；不改写既有行 | architect（锁定） |
| D5 | 失败语义 | savepoint 隔离；失败不回滚建户/会话完成；`audit_logs.action=registration_address_persist_failed` 留痕 + `log.Printf` | architect（锁定，红线「禁止静默吞错」） |
| D6 | H5 旧注册页 | 只修「静默吞错」（检查结果码 + `dialog.alert`）；**不改** `/auth/register` 契约、不改 `is_default` 语义 | architect（锁定） |
| D7 | 历史数据回填 | 不在本单执行；另立 `#3320`（盘点 + 回填，生产写入需 Owner 授权） | owner（执行授权）+ architect（计划） |
| D8 | 归因口径 | 本计划所有「当前实现」描述为 `target_semantics`（以 `docs/spec/api/api.md` + `user_address.go` 为唯一权威）；不涉及历史基线迁移 | architect（锁定） |
| D9 | 测试层级 | 单 Issue 只跑定向用例（`-run`）+ 前端单文件用例；全量回归由父/批次 gate 承担，不作合同行 | architect（锁定） |
| D10 | R6 对照态 | 允许地址保存成功时**不**告警（`REG_ADDR_H5_CASES_PASS=2` 覆盖失败态 + 对照态），防止「永远告警」式伪修复 | architect（锁定） |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 两阶段注册后 `user_addresses` 为空，确认订单页地址为空 | 微信小程序两阶段注册（profile-complete → 会员费支付 → 回调建户） | `form_data.address` 无任何消费点；建户块只迁移照片与第二证件 | 既有 registration 用例的 form 均不带 address，落库缺失不会被任何断言发现 | H5 旧注册页 `POST /api/user/addresses` 同属「注册地址」语义；`wechat_bind.go` 恢复路径 | handler（建户事务内） | 新增 5 个 handler 级用例（R1–R5）；缺陷版 `REG_ADDR_PERSISTED=0`、修复版 =1 | 用例固定断言「form 有地址 → 用户必有 1 行地址」 |
| 建户后地址缺失但日志无任何痕迹 | 同上 | 无落库调用 → 无日志、无审计、无错误 | 只校验 `session.status=completed` 的用例遮蔽了「副作用缺失」 | 照片迁移（已覆盖）/ 第二证件批次（已覆盖） | handler | R1 断言行内容，不只断言 status | 每个 `form_data` 字段都必须有「落库断言」 |
| 地址写库失败时若直接返回 error，会把已支付注册整体打回 | DB 异常 / 表不可用 | Postgres 事务内语句失败会 abort 整事务；未用 savepoint 隔离 | 无失败注入用例 | `activateMembershipLevelForAmount` 等 best-effort 副作用 | handler（savepoint） | R4：删表注入失败 → `REG_ADDR_FAIL_BLOCKED=0` 且审计 1 行 | 选填副作用的失败路径必须有注入用例 |
| 回调重放产生重复地址行 | 微信重复回调 / rebind 重放 | 无幂等判定 | 无重放用例（既有重放用例只看用户数） | `CreateAddress` 重复判定 / `ensureSecondDocBatch` 幂等 | handler | R2：二次调用与预置同地址均仍 1 行 | 一切写库副作用必须声明幂等键 |
| 首条地址不是默认地址 → 结算页选不到 | 新用户首条地址 `is_default=false` | 未设置默认标记 | 既有地址测试只测 API 的 `is_default` 入参 | `SetDefaultAddress` / 结算页默认选择 | handler | R5：首条 =1、第二条 =0 | 默认标记必须与「行数」绑定并有双态用例 |
| H5 注册成功但地址丢失且无任何提示 | `POST /api/user/addresses` 返回 4xx/5xx | `apiFetch` 非 2xx 不抛异常 + 返回值未检查 + catch 只 log | 前端无该失败路径用例 | 其它 `await apiFetch(...)` 未校验结果码的调用点（后续按同类扫描） | 前端页面 | R6 失败态必须有 `dialog.alert`；对照态不告警 | 写操作必须校验 `code`，禁止只 `await` |
| 「地址已存在」被误报为失败 | 用户重复提交同一地址 | 未区分 40900（幂等成功） | 无 | `CreateAddress` 40900 返回 `data.address_id` 的语义 | 前端 | R6 对照态含 20000 不告警；40900 亦视为成功（代码分支） | 结果码白名单显式声明 |
| 同类「提交了但没落库」的可选字段被再次遗漏 | 新增注册字段时 | 缺少「字段 → 落库断言」的通用检查 | 无 | 第二证件类型（#2435 曾同类）/ 介绍信 URL | 流程（用例模板） | 本单 R1–R5 模板可复用 | 新注册字段必须补一行 `form_data` → DB 断言 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3313/R1-address-persist.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R2-replay-idempotent.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R3-skipped-when-absent.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R4-failure-isolated.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R5-default-flag.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R6-h5-alert-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R7-api-md.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R8-cases-registration.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3313/R9-h5weapp-a25.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

每份产物末行为 `RESULT: PASS`（由 `verify_lib_finish` 对账后输出）；首行由 `verify_lib_provenance` 生成，`build`/`commit`/`dirty` 与 `docs/evidence/3313/evidence.json` 一致。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Out of Scope

- **历史数据回填**（修复前已完成注册的用户）：另立 `#3320`（先只读盘点，再按 Owner 授权回填）；本单不做任何存量数据写入。
- **把 H5 旧注册页改为「后端建户事务内落库」**：需要给 `POST /api/auth/register` 增加 `address` 入参与落库语义（契约变更），本单只修静默吞错。
- **地址省/市/区字典与语义修正**（复现数据里 `city="徐汇区"`、`district=""` 的层级错位）：不在本单范围。
- **`user_addresses` 表结构/唯一索引/迁移变更**：零 migration。
- **weapp `ProfileComplete.jsx` 前端改动**：后端落库即可；该页 Picker 已是 Taro 组件。
- **微信真实回调链路与 rebind 联调**：由既有 `TestPaymentCallback_SessionFlow_RealCallback` 与预生产冒烟覆盖，本单不新增链路。
- **全量 `go test ./...` / `npm run build` / `build:weapp` 作为合同行**：由父/批次 gate 承担（D9）。

## Dependencies

无

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `POST /api/auth/registration-sessions` 只描述会话创建/40901 分流，未写地址落库 | 新增段「收货地址落库（#3313）」：`form_data.address` → `user_addresses`；`recipient_name`/`phone` 取值与回退；必填口径（`district` 可空）；去重口径（`user_id+recipient_name+phone+detail`）；`is_default` 仅首条；失败不回滚 + `audit_logs.action=registration_address_persist_failed` | 接口语义变化必须落权威文档，避免下次按「未落库」再判缺陷 |
| `docs/cases/registration-h5.md` | H5 vs weapp 表「收货地址」行只写 ✅/✅，未写落库时点 | 该行写明 H5 = 注册成功后独立 `POST /api/user/addresses`；weapp = 支付回调建户事务内落库（#3313） | 用例文档需可追溯到实现路径 |
| `docs/cases/h5-weapp-differences.md` | §2 无「注册收货地址落库路径」条目 | 新增 `A25`：机制不同（H5 前端 POST / weapp 后端事务内），判定为可接受差异；两端注册后地址均可用、默认语义一致 | AGENTS「强制同步要求」：本次涉及 H5↔weapp 差异，未被清单覆盖必须先补登 |

### Workload

- Size: M
- Basis: 5 个实现/测试文件（后端 2、前端 2、runner 1）+ 3 个文档 + 9 行证据产物；零 migration、零新端点、零新依赖；单后端包定向用例 + 单前端文件用例。
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3313.sh r1 > docs/evidence/3313/R1-address-persist.txt 2>&1` | `docs/evidence/3313/R1-address-persist.txt` | `REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1` | `REG_ADDR_PERSISTED=1`、`REG_ADDR_IS_DEFAULT=1` | 去掉 `persistRegistrationAddress` 调用，或把 `is_default` 恒置 false → 对应 token 变 0 | dev |
| R2 | `bash scripts/verify-3313.sh r2 > docs/evidence/3313/R2-replay-idempotent.txt 2>&1` | `docs/evidence/3313/R2-replay-idempotent.txt` | `REG_ADDR_REPLAY_ROWS=1` | `REG_ADDR_REPLAY_ROWS=1` | 删除去重查询（直接 `Create`）→ 行数变 2，token 变 2 | dev |
| R3 | `bash scripts/verify-3313.sh r3 > docs/evidence/3313/R3-skipped-when-absent.txt 2>&1` | `docs/evidence/3313/R3-skipped-when-absent.txt` | `REG_ADDR_ABSENT_ROWS=0` | `REG_ADDR_ABSENT_ROWS=0` | 把空地址当成零值地址建行（去掉必填判定）→ 行数变 1 | dev |
| R4 | `bash scripts/verify-3313.sh r4 > docs/evidence/3313/R4-failure-isolated.txt 2>&1` | `docs/evidence/3313/R4-failure-isolated.txt` | `REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1` | `REG_ADDR_FAIL_BLOCKED=0`、`REG_ADDR_FAIL_AUDIT_ROWS=1` | 去掉 savepoint 与 `ROLLBACK TO`（失败直接上抛）→ `REG_ADDR_FAIL_BLOCKED` 变 1；把失败只 `log.Printf` 不写审计 → 审计行数变 0 | dev |
| R5 | `bash scripts/verify-3313.sh r5 > docs/evidence/3313/R5-default-flag.txt 2>&1` | `docs/evidence/3313/R5-default-flag.txt` | `REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0` | `REG_ADDR_FIRST_DEFAULT=1`、`REG_ADDR_SECOND_DEFAULT=0` | 把 `is_default` 恒置 true → `REG_ADDR_SECOND_DEFAULT` 变 1 | dev |
| R6 | `bash scripts/verify-3313.sh r6 > docs/evidence/3313/R6-h5-alert-render.txt 2>&1` | `docs/evidence/3313/R6-h5-alert-render.txt` | `REG_ADDR_H5_CASES_PASS=2` | `REG_ADDR_H5_CASES_PASS=2` | 恢复「只 console.error 不告警」→ 失败态无 `dialog.alert`，token 变 1 或 0 | dev |
| R7 | `bash scripts/verify-3313.sh r7 > docs/evidence/3313/R7-api-md.txt 2>&1` | `docs/evidence/3313/R7-api-md.txt` | `API_MD_3313=1` | `API_MD_3313=1` | 删除 api.md 的「收货地址落库（#3313）」段 → token 变 0 | dev |
| R8 | `bash scripts/verify-3313.sh r8 > docs/evidence/3313/R8-cases-registration.txt 2>&1` | `docs/evidence/3313/R8-cases-registration.txt` | `CASES_REG_3313=1` | `CASES_REG_3313=1` | 用例文档「收货地址」行未写明落库时点 → token 变 0 | dev |
| R9 | `bash scripts/verify-3313.sh r9 > docs/evidence/3313/R9-h5weapp-a25.txt 2>&1` | `docs/evidence/3313/R9-h5weapp-a25.txt` | `H5WEAPP_A25=1` | `H5WEAPP_A25=1` | 删除 `A25` 条目 → token 变 0 | dev |

### Files（变更文件清单）

- `backend/handlers/registration_helpers.go`
- `backend/handlers/registration_address_3313_test.go`
- `frontend-mobile/src/pages/Register.jsx`
- `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`
- `scripts/verify-3313.sh`
- `docs/spec/api/api.md`
- `docs/cases/registration-h5.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/evidence/3313/plan.md`
- `docs/evidence/3313/evidence.json`
- `docs/evidence/3313/pre-ready-3313.json`
- `docs/evidence/3313/R1-address-persist.txt`
- `docs/evidence/3313/R2-replay-idempotent.txt`
- `docs/evidence/3313/R3-skipped-when-absent.txt`
- `docs/evidence/3313/R4-failure-isolated.txt`
- `docs/evidence/3313/R5-default-flag.txt`
- `docs/evidence/3313/R6-h5-alert-render.txt`
- `docs/evidence/3313/R7-api-md.txt`
- `docs/evidence/3313/R8-cases-registration.txt`
- `docs/evidence/3313/R9-h5weapp-a25.txt`

*Model: DeepSeek V4.1 Flash 1017*

