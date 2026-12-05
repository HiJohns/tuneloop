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

## 3. 零命中登记（0 unique / 0 occ，不是「没扫到」）

以下 7 个文件属三前缀可达范围，但其 `"message"` 字面量**全部为中文**，
因此扫描器命中数为 0；登记在此以免与「扫描未覆盖」混淆：

`customer_role.go`、`invoice.go`、`outbound.go`、`pending_order.go`、`staff_invite.go`、
`user_change_password.go`、`user_reset_password.go` —— 7 个文件 / 0 unique / 0 occ。

复核方式：`grep -c '"message"' backend/handlers/<file>` 可确认这些文件确实有 `"message"` 字面量，
只是整串含 CJK（例如 `"message": "无权访问该用户乐器"`），因此不属于 ASCII 收口对象。
