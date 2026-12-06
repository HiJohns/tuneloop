# P2 顾客可直连端点族 —— ASCII 文案收口范围与冻结清单（权威）

> 来源：父单 #2778（Owner 决策 P2：只清理**顾客可直连**的 `/api/user/*`、`/api/orders/*`、
> `/api/public/*` 三前缀端点族，其余保持基线冻结）。
> 本文件是该范围的**唯一权威文档**：P2 全集、冻结清单、零命中登记三块缺一不可。
> 扫描口径 = `scripts/scan-ascii-messages.sh`（`backend/handlers/*.go` + `backend/middleware/*.go`，
> 排除 `*_test.go`；命中 `"message": "<literal>"` 且整串不含 CJK），计数可逐条复现。

## 1. P2 全集（4 批）

| 批次 | Issue | 文件数 | unique | occ | 路由依据 |
|------|-------|-------:|-------:|----:|----------|
| P2-1 订单/支付/租赁 | #2797 | 8 | 79 | — | `/api/orders/*` 族 |
| P2-2 用户自助/注册登录 | #2798 | 6 | 90 | — | `/api/user/*` 族 |
| P2-3 公开端点 | #2799 | 3 | 25 | — | `/api/public/*` 族 |
| P2-4 顾客主流程残留（本单） | #2827 | 19 | 131 | 202 | 三前缀剩余 handler（逐文件见 §1.1 / §3） |
| **合计** | — | — | **325** | **499** | 194+131 / 297+202 |

> 口径说明：`#2797`/`#2798`/`#2799` 的 unique 为父单拆分时登记的数值（194/297 为其文件集合计）；
> 本单 131 unique / 202 occ 为在 `develop` @ `1163deae9` 上以 `scripts/scan-ascii-messages.sh` 逐条复核的结果。
> 文件数一列不参与判定：父单按「手写文件清单」枚举（#2827 立项原因即该缺陷），
> 本单按「路由族 → handler → 文件」推导得到 19 个文件（12 个有 ASCII 文案 + 7 个零命中），
> 与父单登记的 17 个已拆文件之和为 36，**不是**同一口径的加法，故不并入合计行。

### 1.1 本单 19 个文件（12 改动 + 7 零命中）

| 文件 | unique | occ | 处置 |
|------|-------:|----:|------|
| `backend/handlers/repair_service.go` | 57 | 100 | 收口 |
| `backend/handlers/user_settlement.go` | 18 | 23 | 收口 |
| `backend/handlers/appeal.go` | 11 | 19 | 收口 |
| `backend/handlers/guarantor.go` | 9 | 12 | 收口 |
| `backend/handlers/face_capture.go` | 8 | 10 | 收口 |
| `backend/handlers/face_verify.go` | 8 | 11 | 收口 |
| `backend/handlers/settings.go` | 6 | 10 | 收口 |
| `backend/handlers/ownership.go` | 5 | 7 | 收口 |
| `backend/handlers/assessment.go` | 5 | 6 | 收口 |
| `backend/handlers/renewal.go` | 2 | 2 | 收口 |
| `backend/handlers/deposit_waiver.go` | 1 | 1 | 收口 |
| `backend/handlers/payscore_handler.go` | 1 | 1 | 收口 |
| `backend/handlers/customer_role.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/invoice.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/outbound.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/pending_order.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/staff_invite.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/user_change_password.go` | 0 | 0 | 零命中（见 §3） |
| `backend/handlers/user_reset_password.go` | 0 | 0 | 零命中（见 §3） |

L1 映射豁免（保持英文，Decision Lock D1，共 9 个键，均在
`frontend-pc/src/services/errorMessages.js` 与 `frontend-mobile/src/services/errorMessages.js`
的 `ERROR_MESSAGE_MAP` 中）：`appeal not found`、`failed to create payment record`、`invalid request`、
`invalid request body`、`order id is required`、`order not found`、`setting key is required`、
`user not found`、`user sync failed`。

> **#3089（P2-B1 user 家族残留收尾）补充**：上述 L1 键中的 `user not found`、`user sync failed`、
> `order not found`，以及同为两端 L1 键的 `failed to query pricing config`，已被 #3089 在
> **`userOptionalAuth` 顾客可达 emitter** 上改为中文（新文案逐字等于两端 L1 中文值，顾客可见文本零变化）。
> 这四个键**仍保留**在两端 `ERROR_MESSAGE_MAP`，供批外 emitter（`warehouse.go` / `appeal.go` /
> `instrument.go` / `repair.go` 等）使用，不得删除。staff/admin 分支
> （`GetUserIdPhotos` / `AdminUploadIDPhoto` / `AdminDeleteIdPhoto` / `StaffRefundOrder`）仍为英文；
> 本节计数表与 §2 冻结数字**零改动**（未扩围）。

## 2. 冻结清单（Owner 决策「其余保持基线冻结」）

三前缀之外、但顾客可直连的 15 个 handler 文件（合计 246 unique / 345 occ；
计数时点 = #2827 fix commit `427b66f09`，逐文件可复算：`scripts/verify-2827.sh r5` 会按该提交重算并逐行比对），
**P2 之外，冻结；扩围需新 Owner 决策另立 Issue**，禁止静默遗漏：

| 文件 | unique | occ |
|------|-------:|----:|
| `backend/handlers/user_staff.go` | 46 | 77 |
| `backend/handlers/repair_request.go` | 49 | 67 |
| `backend/handlers/instrument_media.go` | 34 | 51 |
| `backend/handlers/technician_profile.go` | 23 | 28 |
| `backend/handlers/api.go` | 24 | 26 |
| `backend/handlers/warehouse.go` | 17 | 26 |
| `backend/handlers/site.go` | 15 | 22 |
| `backend/handlers/quote.go` | 13 | 15 |
| `backend/handlers/repair_admin.go` | 12 | 13 |
| `backend/handlers/notification.go` | 7 | 13 |
| `backend/handlers/client_error.go` | 4 | 5 |
| `backend/handlers/coupon_pricing.go` | 1 | 1 |
| `backend/handlers/discount.go` | 0 | 0 |
| `backend/handlers/membership_benefits.go` | 1 | 1 |
| `backend/handlers/role.go` | 0 | 0 |

合计 246 unique / 345 occ。冻结语义：这些文件的 ASCII 文案**不在本批范围**，
新增仍受 `scripts/scan-ascii-messages.sh --check` 的增量冻结约束（`NEW=0`），
清理需 Owner 新决策后另立 Issue，不得随本族批次静默扩围。

> **冻结口径注释（P2-B4 #3092，路由枚举补充批次）**：上表 15 行是 #2827 fix commit
> `427b66f09` 的**时点快照**，本单不改其中任何数字（含合计行）。补充批次按 `backend/main.go`
> 路由枚举收口了其中 2 个文件的**顾客可直连分支**：
> `backend/handlers/site.go`（`GET /api/common/sites/nearby` + `GET /api/common/sites/:id`，
> `GetNearbySites` / `GetSiteDetail` 共 5 处）与 `backend/handlers/technician_profile.go`
> （`GET /api/common/repair-technicians` + `GET /api/common/repair-technicians/:id`，
> `PublicList` / `PublicGet` 共 3 处）。**同文件其余 admin/staff 分支仍按本清单冻结**，
> 不得因补充批次顺手扩面。`scripts/verify-2827.sh r5` 的冻结重算存在时间耦合缺陷
> （`row_r5()` 扫 HEAD 而非固定提交），修复另立 **#3093**，本单不改验收工具。

## 3. 零命中登记（0 unique / 0 occ，不是「没扫到」）

以下 7 个文件属三前缀可达范围，但其 `"message"` 字面量**全部为中文**，
因此扫描器命中数为 0；登记在此以免与「扫描未覆盖」混淆：

`customer_role.go`、`invoice.go`、`outbound.go`、`pending_order.go`、`staff_invite.go`、
`user_change_password.go`、`user_reset_password.go` —— 7 个文件 / 0 unique / 0 occ。

复核方式：`grep -c '"message"' backend/handlers/<file>` 可确认这些文件确实有 `"message"` 字面量，
只是整串含 CJK（例如 `"message": "无权访问该用户乐器"`），因此不属于 ASCII 收口对象。

## 4. 补充批次（P2-B4 #3092）路由枚举扩围

P2 的范围按**路由族**定义（`/api/user/*`、`/api/orders/*`、`/api/public/*`）。`/api/common/*`
下顾客可直连的分支此前未被 §1 / §2 任何条目登记；若不在 §2 之外显式记录，就会成为「静默扩围」。
本单按 `backend/main.go` 的注册行枚举，把下列 5 个顾客可直连函数收口（`publicGroup` +
`userOptionalAuth` 两组），合计 **9 处 / 8 个唯一串 / 3 个文件**：

| 文件 | 路由（`backend/main.go` 注册行） | 函数 | 本批收口 occ | 同文件其余分支 |
|------|--------------------------------|------|------------:|----------------|
| `backend/handlers/settings.go` | `GET /api/public/settings/:key` | `GetPublicSetting` | 1 | 冻结（`GetSetting`/`UpsertGlobalSetting`/`UpsertSetting`，3 occ） |
| `backend/handlers/site.go` | `GET /api/common/sites/nearby` | `GetNearbySites` | 2 | 冻结（17 occ） |
| `backend/handlers/site.go` | `GET /api/common/sites/:id` | `GetSiteDetail` | 3 | 同上 |
| `backend/handlers/technician_profile.go` | `GET /api/common/repair-technicians` | `PublicList` | 1 | 冻结（22 occ） |
| `backend/handlers/technician_profile.go` | `GET /api/common/repair-technicians/:id` | `PublicGet` | 2 | 同上 |

- **两条 5xx 拼接改为「固定中文 + 日志」**：`site.go` 的 `GetNearbySites` / `GetSiteDetail` 原为
  `"failed to query nearby sites: " + err.Error()` / `"failed to get site: " + err.Error()`，
  按 `docs/spec/api/api.md` §1.3（5xx 文案必须是固定字面量，禁止拼接 `err.Error()`）改为
  固定中文文案 + `log.Printf` 记录原始错误；不采用「中文前缀 + `err.Error()`」形态，
  否则会新增表达式基线键（`NEW_EXPR>0`）。
- **本批之后 3 个文件的计数**（权威口径：把 3 个文件落成快照后
  `ASCII_SCAN_ROOT=<快照> bash scripts/scan-ascii-messages.sh --report` 取 `CURRENT_ROWS` /
  `CURRENT_TOTAL`，并与逐文件 unique 交叉核对）：
  `backend/handlers/settings.go` 1 unique / 3 occ、`backend/handlers/site.go` 12 / 17、
  `backend/handlers/technician_profile.go` 18 / 22 → 合计 **31 unique / 42 occ**
  （`CURRENT_ROWS=31`、`CURRENT_TOTAL=42`；修前 36 unique / 51 occ，差值 = 本批收口的
  5 个唯一键 / 9 次出现）。
  > 与下方冻结集合差值的口径区别：§2 的 15 文件集合**不含** `settings.go`，故其差值为
  > `site.go`（−3 unique / −5 occ）+ `technician_profile.go`（−2 unique / −3 occ）
  > = 5 unique / 8 occ；`settings.go` 的 −1 occ 只体现在本行的 3 文件合计里。
- **前端零改动**：8 个旧串中仅 `setting key is required`、`site not found` 是两端
  `ERROR_MESSAGE_MAP` 的 L1 键，且本批之后仍有 admin/staff 分支发射 → **保留键**；
  其余 6 串本就未登记映射键，无键可删。新中文文案对 2 个 L1 键逐字等于映射值
  （`缺少配置项标识`、`未找到网点`），顾客可见文本零变化。
- **基线**：`docs/ops/ascii-message-baseline.txt` 按行为级 scoped 编辑（删 5 行 + 改 3 行计数），
  不做全仓 `--update-baseline`（会顺带删除历史 stale 键）。
- **§2 冻结集合的事实读数**（同一扫描口径，15 文件）：`9bc62c133` 上 231 unique / 327 occ；
  本批后 226 unique / 319 occ —— 差值是本批收口的 5 个唯一键 / 8 次出现，
  不改变 §2 表格的时点快照数字。
