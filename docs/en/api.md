# TuneLoop API Design Document

> Version: v2.1 (Permission control: sys_perm + cus_perm)
> Last updated: 2026-05-03

### 1.1 Purpose
This document defines all backend API endpoints for the TuneLoop instrument rental management system, including endpoint definitions, request parameters, response formats, and error code specifications.

### 1.2 Base Specifications
- **Base URL**: `/api`
- **Authentication**: Bearer Token (JWT)
- **Content Type**: `application/json`
- **Unified Response Format**:
```json
{
  "code": 20000,
  "message": "success",
  "data": { ... }
}
```

### 1.3 Error Code Specifications
| Code | Description |
|------|-------------|
| 20000 | Success |
| 20100 | Created Successfully |
| 40001 | Invalid Request Parameters |
| 40002 | Business Logic Error |
| 40100 | Unauthorized |
| 40101 | Token Expired |
| 40300 | Forbidden |
| 40400 | Resource Not Found |
| 50000 | Internal Server Error |

### 1.4 Permission Model (v2.1)

Two-layer bitmap-based permission control via JWT:

**System Permissions (sys_perm)** — IAM built-in, bits 0-24:

| Bit | Code | TuneLoop Usage |
|-----|------|---------------|
| 0 | namespace_view | Client management |
| 5-9 | tenant_* | Merchant CRUD |
| 10-14 | organization_* | Site CRUD / IAM org sync |
| 15-19 | user_* | Staff management / IAM user sync |
| 20-24 | role_* | Role & permission config |

**Customer Permissions (cus_perm)** — TuneLoop-defined, registered at startup:

| Code | Purpose |
|------|---------|
| instrument:create/edit/delete | Instrument CRUD |
| category:manage | Category config |
| property:manage | Property config |
| inventory:view/manage | Inventory management |
| rent:setting | Rental pricing |
| order:view/manage | Order/lease management |
| maintenance:view/assign/complete | Maintenance workflows |
| finance:config | Finance config |
| appeal:handle | Appeal processing |

**Menu Visibility Rule**: `sys_perm + cus_perm + businessRole` combined judgment.
Namespace admin (`sys_perm > 0 && cus_perm = 0`) sees only Dashboard + Merchants + Client Management.

---

## 2. Authentication APIs

### 2.1 OAuth Callback
```
GET /api/auth/callback
POST /api/auth/callback
```

### 2.2 Login
```
POST /api/auth/login
```

### 2.3 Refresh Token
```
POST /api/auth/refresh
```

---

## 3. Instrument Management APIs

### 3.1 List Instruments
```
GET /api/instruments
```

### 3.2 Get Instrument
```
GET /api/instruments/:id
```

### 3.3 Create Instrument
```
POST /api/instruments
```

**Important Changes** (2026-04-16):
- Instruments no longer have `name`, `brand`, `model` fields
- Brand, model, etc. are passed via `properties` dynamic field

**Request Body**:
```json
{
  "sn": "SN123456",
  "category_id": "uuid",
  "site_id": "uuid",
  "level_id": "uuid",
  "description": "Description",
  "images": ["url1", "url2"],
  "video": "url",
  "poster": "url",
  "properties": {
    "Brand": "Yamaha",
    "Model": "U1",
    "Color": ["Black", "White"],
    "Year": "2020"
  }
}
```

### 3.4 Update Instrument
```
PUT /api/instruments/:id
```

### 3.5 Check SN Availability
```
GET /api/instruments/check?sn=xxx
```

### 3.6 Get Instrument Levels
```
GET /api/instruments/levels
```

### 3.7 Get Instrument Pricing
```
GET /api/instruments/:id/pricing
```

### 3.8 Update Instrument Status
```
PUT /api/instruments/:id/status
```

---

## 4. Category Management APIs

Category resources are **platform-level** — readable by all authenticated users, writable only by namespace_admin (`category:manage` cus_perm).

### 4.1 List Categories
```
GET /api/categories
```
**Auth**: logged in (any role)

### 4.2 Get Category
```
GET /api/categories/:id
```
**Auth**: logged in (any role)

### 4.3 Create Category
```
POST /api/categories
```
**Auth**: `category:manage` cus_perm required

### 4.4 Update Category
```
PUT /api/categories/:id
```
**Auth**: `category:manage` cus_perm required

### 4.5 Delete Category
```
DELETE /api/categories/:id
```
**Auth**: `category:manage` cus_perm required

### 4.6 Get Child Categories
```
GET /api/categories/:id/children
```
**Auth**: logged in (any role)

### 4.7 Batch Update Sort Order
```
PUT /api/categories/sort
```
**Auth**: `category:manage` cus_perm required

---

## 5. Order/Lease APIs

### 5.1 Preview Order
```
POST /api/orders/preview
```

### 5.2 Create Order
```
POST /api/orders
```
> **Deposit tiers and deposit-free orders (#2327 / #3163 / #3171 / #3173 / #3827)**: `deposit_tier=full|reduced|zero`. `full` is the default. `zero` applies only when the instrument's full deposit is 0 and requires the double-document eligibility gate: `id_card_ready` (`face_verified=true` wins, otherwise both `id_photo_front` and `id_photo_back` must be non-empty) + `face_verified=true` + non-empty `id_photo_other` + `id_photo_other_verified=true`. An ineligible `zero` order is rejected with HTTP 403 / `40301` + `data.reasons`; the real-name gate `40310` precedes `40301` (both may be reported together). `reduced` requires the instrument to configure `deposit_reduced`, a verified real name, a verified second document (`users.id_photo_other_verified=true`), and at least 2 guarantors owned by the user, and the user pays the difference; `40313` (`second_doc_not_verified`) precedes `40002` (missing guarantors). `deposit_waived=true` is a legacy `reduced` alias only and no longer zeroes the deposit. Identity-media retention (Owner, 2027-01-03): ID front/back photos and second-document photos are retained after review until 3 years after account cancellation or real-name invalidation (archived after invalidation/cancellation, then deleted/anonymized); raw face selfie/video captures are deleted immediately after manual review completion (zero grace period), keeping only audit conclusions/summary metadata. The legacy signed-letter request field is accepted but ignored and no longer stored (retired). Eligibility endpoint `GET /api/user/deposit-waiver/eligibility` returns the authoritative double-document decision with `eligible`, `reasons`, `id_card_ready`, `identity_type`, `face_verified`, `id_photo_other_verified`; `identity_type` (`student` / `teacher` / `work` / `other`) is a display label only and does not participate in eligibility; unauthenticated requests return HTTP 401 / `40001`; reasons are `id_card_photos_missing`, `face_not_verified`, `second_doc_missing`, `second_doc_not_verified`, `profile_not_ready`, `user_not_found`, `load_failed` (frontend fallback); there are no score fields or reasons. Top-level `requires_assessment` is `false` during the paused assessment period (`PAYSCORE_ENFORCE` unset or `false`), otherwise it follows `services.RequiresCreditAssessment(...)`, and the same value is mirrored in batch responses as `data.orders[i].requires_assessment`.

### 5.3 List Orders
```
GET /api/orders
```

### 5.4 Get Order
```
GET /api/orders/:id
```

### 5.5 Pay Order
```
POST /api/orders/:id/pay
```

### 5.6 Confirm Pickup
```
POST /api/orders/:id/pickup
```

### 5.7 Confirm Return
```
POST /api/orders/:id/return
```

### 5.8 Cancel Order
```
POST /api/orders/:id/cancel
```

### 5.9 Get Overdue Leases
```
GET /api/overdue-leases
```

### 5.10 Transfer Ownership
```
POST /api/orders/:id/transfer-ownership
```

### 5.11 Terminate Order
```
PUT /api/orders/:id/terminate
```

---

### 5.12 Instrument Photo Storage

**POST /api/instruments/:id/photos/upload**
Upload photos for an instrument batch.

**GET /api/instruments/:id/photos/latest**
Get latest batch photos for an instrument.

**GET /api/instruments/:id/photos/batches**
List all photo batches for an instrument.
```
PUT /api/orders/:id/terminate
```

---

## 6. Maintenance APIs

### 6.1 Submit Repair Request
```
POST /api/maintenance
```

### 6.2 Report Issue
```
POST /api/maintenance/report
```

### 6.3 Get Maintenance Detail
```
GET /api/maintenance/:id
```

### 6.4 Cancel Maintenance
```
PUT /api/maintenance/:id/cancel
```

### 6.5 List Merchant Maintenance
```
GET /api/merchant/maintenance
```

### 6.6 Merchant Accept
```
PUT /api/merchant/maintenance/:id/accept
```

### 6.7 Assign Technician
```
PUT /api/merchant/maintenance/:id/assign
```

### 6.8 Update Progress
```
PUT /api/merchant/maintenance/:id/update
```

### 6.9 Send Quote
```
POST /api/merchant/maintenance/:id/quote
```

### 6.10 List Technician Tickets
```
GET /api/technician/tickets
```

### 6.11 Technician Accept
```
PUT /api/technician/tickets/:id/accept
```

### 6.12 Technician Complete
```
POST /api/technician/tickets/:id/complete
```

---

## 7. Inventory Management APIs

### 7.1 List Inventory
```
GET /api/merchant/inventory
```

### 7.2 Transfer Request
```
POST /api/merchant/inventory/transfer
```

### 7.3 List Transfers
```
GET /api/merchant/inventory/transfers
```

---

## 8. Site Management APIs

### 8.1 List Sites
```
GET /api/common/sites
```

### 8.2 Get Nearby Sites
```
GET /api/common/sites/nearby?lat=xx&lng=xx
```

### 8.3 Get Site Detail
```
GET /api/common/sites/:id
```

### 8.4 Create Site
```
POST /api/merchant/sites
```

### 8.5 Update Site
```
PUT /api/merchant/sites/:id
```

### 8.6 Delete Site
```
DELETE /api/merchant/sites/:id
```

### 8.7 Get Site Tree
```
GET /api/sites/tree
```

---

## 9. Property Management APIs

### 9.1 List Properties
```
GET /api/properties
```

### 9.2 Create Property
```
POST /api/property
```

### 9.3 Update Property
```
PUT /api/property/:id
```

### 9.4 Create Property Option
```
POST /api/property/option
```

### 9.5 Confirm Property Value
```
PUT /api/property/confirm
```

### 9.6 Merge Property Values
```
PUT /api/property/merge
```

---

## 10. Permission Management APIs

### 10.1 Get Permissions
```
GET /api/admin/permissions
```

### 10.2 Get Roles
```
GET /api/admin/roles
```

### 10.3 Get Role Permissions
```
GET /api/admin/roles/:id/permissions
```

### 10.4 Update Role Permissions
```
PUT /api/admin/roles/:id/permissions
```

### 10.5 Create Role
```
POST /api/admin/roles
```

### 10.6 Delete Role
```
DELETE /api/admin/roles/:id
```

---

## Appendix A: Role Permissions

| Role | Description |
|------|-------------|
| ADMIN | Administrator |
| OWNER | Owner |
| USER | Regular User |

---

## Appendix B: Instrument Status

| Status | Description |
|--------|-------------|
| available | Available for Rent |
| rented | Rented Out |
| maintenance | Under Maintenance |

---

## Appendix C: Order Status

| Status | Description |
|--------|-------------|
| pending | Pending Payment |
| paid | Paid |
| in_lease | In Lease |
| completed | Completed |
| cancelled | Cancelled |

---

*Model: glm-5*

---

## Membership Level Benefits API (#1830)

**Admin (cus_perm `membership:manage`)**:
- `GET /api/admin/membership-levels/:id/benefits` — list benefit rows of one level
- `PUT /api/admin/membership-levels/:id/benefits` — bulk replace rows: body `{"items":[{"title":"...","description":"..."}]}` (list order = display order; empty array clears the level)

**Customer**:
- `GET /api/membership/benefits?level_id=N` — benefit rows for the given level (used by Membership Center; `level_id` required)

Response shape: `{ "code": 20000, "data": { "level_id": N, "list": [{ "id", "level_id", "sort_order", "title", "description" }] } }`

Table: `membership_level_benefits` (migration 20260907001, seeded with per-tier draft copy).

*Model: deepseek-v4-flash*

## WeChat Pay Score deposit contract (#2327 S1–S4)

- Order snapshot fields: `deposit_tier` (full/reduced/zero), `credit_state` (empty/pending/approved/rejected/cancelled/failed), `credit_risk_amount_cents` (waiver amount in cents), `credit_service_order_no`, `credit_assessed_at`.
- Endpoints: `POST /api/orders/:id/credit-assessment` creates or reuses the Pay Score service order; `GET /api/orders/:id/credit-status` refreshes the state machine. Both return `credit_state`, `credit_service_order_no`, `risk_amount_cents`, `requires_assessment`.
- `requires_assessment` (#2980 / #3163): decided only by `services.RequiresCreditAssessment(tier, credit_path, deposit, CreditAssessmentEnabled())`. During the paused assessment period (`PAYSCORE_ENFORCE` unset or `false`) it is always `false`; otherwise `full` / `reduced` are `true`, `zero` with `deposit_credit_path=payscore` is `true`, and only a legacy non-payscore zero-deposit order is `false`. The order response, `GET /api/orders/:id/credit-status` and `POST /api/orders/:id/credit-assessment` share this single predicate; batch responses mirror it at `data.orders[i].requires_assessment`.
- Paused assessment period (`PAYSCORE_ENFORCE` unset or `false`, the default current behavior): order creation records `credit_state=''` and `requires_assessment=false`; `POST /api/orders/:id/credit-assessment` returns HTTP 400 / `40002` with message `信用评测已停用` for all tiers (no service order created, no provider call, no DB write); `GET /api/orders/:id/credit-status` returns `requires_assessment=false` without querying the provider; the payment gate passes through (no `40320`); `GET /api/config` exposes `credit_assessment.enabled=false` (missing key / old backend is treated as enabled — fail-closed).
- Enabled assessment period (`PAYSCORE_ENFORCE=true`): the two-phase flow applies (create/reuse service order, state machine transitions). The payment gate requires `credit_state == approved` for all tiers — `full` / `reduced` / `zero` — otherwise HTTP 403 / `40320`; zero-deposit payscore new orders are not exempt (risk amount = instrument price), and only legacy non-payscore zero-deposit orders are exempt.
- `40002` has three trigger conditions: ① calling `POST /api/orders/:id/credit-assessment` during the paused period (message `信用评测已停用`); ② a legacy non-payscore zero-deposit order requesting assessment; ③ instrument price `<= 0` (cannot determine the assessment target — never fake success).
- Config: `PAYSCORE_ENFORCE` (default false = paused assessment period; true = enabled, all three tiers require `approved` and the gate returns 403/`40320`; also drives `CreditAssessmentEnabled()` and `credit_assessment.enabled`), `PAYSCORE_ENABLED` (default false = mock provider), `PAYSCORE_SERVICE_ID`, `PAYSCORE_RISK_MAX_CENTS` (must be >= the waiver amount). Capability bit and recovery: `GET /api/config` exposes `credit_assessment.enabled` from `wechatpay.CreditAssessmentEnabled()` (same source as `PAYSCORE_ENFORCE`); the frontend treats a missing key / old backend as enabled (fail-closed). To re-enable assessment: Owner/ops sets `PAYSCORE_ENFORCE=true` and configures `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS`.
- Risk amount semantics: `credit_risk_amount_cents` is the waiver amount (zero = full deposit; reduced = full - reduced), not the order total.
