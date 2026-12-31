# TuneLoop UI Design Document

> Version: v2.1 (Permission-driven menu visibility)
> Last updated: 2026-05-03

## 1. Overview

### 1.1 Purpose
This document defines the UI design specifications for the TuneLoop instrument rental management system, including page structure, features, interaction logic, and visual design principles.

### 1.2 Permission Model (v2.1)

Menu visibility is driven by JWT bitmaps: `sys_perm` (IAM built-in, bits 0-24) + `cus_perm` (TuneLoop-defined, 15 codes).

| Menu | Namespace Admin | Merchant Admin | Site Admin | Site Staff | Required Permission |
|------|----------------|---------------|------------|-----------|-------------------|
| Dashboard | ✅ | ✅ | ✅ | ✅ | Logged in |
| Merchants | ✅ | ❌ | ❌ | ❌ | sys_perm: tenant_view |
| Clients | ✅ | ❌ | ❌ | ❌ | sys_perm: namespace_view |
| Instruments | ❌ | ✅ | ✅ | ✅ | cus_perm: instrument:create etc |
| Inventory | ❌ | ✅ | ✅ | ❌ | cus_perm: inventory:view |
| Maintenance | ❌ | ✅ | ✅ | ✅ | cus_perm: maintenance:view |
| Organization | ❌ | ✅ | ✅(own site) | ❌ | sys_perm: org_/user_ + biz cus_perm |
| System | ❌ | ✅ | ✅(own site) | ❌ | sys_perm: role_ + cus_perm: appeal |
| Finance | ❌ | ✅ | ❌ | ❌ | cus_perm: finance:config |

**Core files**: `frontend-pc/src/config/menuPermissions.js`, `frontend-pc/src/components/ProtectedRoute.jsx`

### 1.2 Tech Stack
- **Frontend Framework**: React 18 + Vite
- **UI Component Library**: Ant Design 5.x
- **Routing**: React Router 6
- **State Management**: React Hooks
- **Styling**: Tailwind CSS + Ant Design overrides

### 1.3 Page Entry Points
- **PC Admin**: http://localhost:5554
- **Mobile**: http://localhost:5556

---

## 2. Navigation Structure

### 2.1 Sidebar Menu
```
├── Dashboard
├── Instrument Management
│   ├── Instrument List
│   ├── Add Instrument
│   ├── Instrument Categories
│   └── Property Management
├── Order Management
├── Maintenance Tickets
├── Inventory Transfer
├── Lease Ledger
├── Deposit Flow
├── Finance Config
├── Site Management
├── Client Management
├── Role Permission
└── System Settings
```

---

## 3. Page Designs

### 3.0 Setup Wizard

**Route**: `/setup`  
**Permission**: No login required (only accessible when system not initialized)

**Page Flow**:
1. **Status Check**: Call `GET /api/setup/status` on page load
   - If `requires_setup = false` → automatic redirect to login page `/`
   - If `requires_setup = true` → show initialization form
2. **Initialization Form**:
   - Email input field (with format validation)
   - Password input field (with strength indicator)
   - Confirm password input field (consistency validation)
   - 'Create Admin' button (submit)
3. **Submission Handling**:
   - Call `POST /api/setup/init` after form validation
   - Show loading state
   - Backend returns OIDC authorization URL on success
   - Frontend auto-redirects to IAM for first authentication
4. **Error Handling**:
   - System already initialized (403) → show error and redirect to login
   - Parameter error (400) → highlight error fields

**Interaction Details**:
- Real-time form validation feedback
- Password strength visualization (weak/medium/strong)
- Submit button disabled state management

---

### 3.1 Merchant Management

**Routes**:
- List: `/merchants`
- Create: `/merchants/new`
- Detail: `/merchants/:id`

**Permission**: Only `project_admin` role

**Features**:
- Merchant list page (name, code, contact, admin, created_at, status)
- Create merchant form (name, code, contact info, admin assignment)
- Delete merchant (with safety validation prompt)

**Form Validation**:
- Merchant code: allow only letters, numbers, hyphens
- Email: standard email format
- Phone: 11-digit mobile number

---

### 3.2 User Selection Dialog

**Component Type**: Reusable modal dialog

**Usage Scenarios**:
- Merchant creation: selecting admin
- Site management: adding members
- Staff management: assigning sites

**Dialog Structure**:

1. **Search Area**:
   - Input field (placeholder: "Enter username, name, email or phone")
   - 'Search' button

2. **Result Display** (different states based on search results):

   **State A: User exists and belongs to current merchant**
   ```
   ┌─────────────────────────────┐
   │ ✓ User found                │
   │ Name: Zhang San             │
   │ Email: zhangsan@example.com │
   │                             │
   │ [Confirm Selection]         │
   └─────────────────────────────┘
   ```

   **State B: User exists in platform but not in this merchant**
   ```
   ┌──────────────────────────────────────┐
   │ ⚠ User exists in Tuneloop            │
   │ Name: Li Si                          │
   │ Email: lisi@example.com              │
   │                                      │
   │ Invite to join this merchant?        │
   │ [Cancel] [Invite & Select]           │
   └──────────────────────────────────────┘
   ```

   **State C: User does not exist**
   ```
   ┌──────────────────────────────────────┐
   │ ✗ User not found                     │
   │                                      │
   │ Create new user now?                 │
   │                                      │
   │ Name: [________]                     │
   │ Email: [________]                    │
   │ Phone: [________]                    │
   │ Initial Password: [________]         │
   │                                      │
   │ [Cancel] [Create & Select]           │
   └──────────────────────────────────────┘
   ```

3. **Action Buttons**:
   - Cancel: Close dialog
   - Confirm/Invite/Create: Execute action and return user_id + user_name

**Interaction Details**:
- Enter key for quick search
- Form real-time validation
- Email/phone uniqueness validation when creating user

### 3.3 Dashboard

**Route**: `/dashboard`

**Features**:
- Key business metric cards
  - Total instruments
  - Available instruments
  - In-lease instruments
  - Pending maintenance tickets
- Lease trend chart
- Near-expiry lease list
- Recently added instruments

### 3.2 Instrument List

**Route**: `/instruments/list`

**Features**:
- Instrument table display
  - Image thumbnail
  - Serial number (SN)
  - Category name
  - Instrument level
  - Site
  - Status badge
- Toolbar
  - Import/Export
  - Search box
  - Category filter
  - Status filter
- Batch operations
  - Batch enable/disable
  - Batch price update
  - Batch delete
- Action buttons
  - Edit
  - Delete
  - View detail

### 3.3 Instrument Form

**Routes**: 
- New: `/instruments/new`
- Edit: `/instruments/:id/edit`

**Features**:

1. **Basic Information**
   - Serial Number (sn) - **unique identifier**, auto-validates uniqueness on input
   - Category - tree select with lazy loading, link to category management
   - Level - dropdown (Beginner, Professional, Master)
   - Site - tree select
     - **Tenant Admin**: Can select any site
     - **Site Manager/Member**: Auto-locked to current site, non-editable

2. **Dynamic Properties**
   - Dynamically rendered based on property definitions from property management
   - Dropdown selection OR direct input
   - **Dropdown shows top 3 most-used values by default**
   - Real-time search filtering shows top 3 results containing input
   - Link to property management

3. **Description**
   - Text input field

4. **Media Upload**
   - Images: Max 6, drag-to-sort
   - Videos: Max 1 (**file upload supported**, not just URL)
   - Upload progress bar
   - Auto-retry on failure
   - **Flow**: Upload media first → Get UUID → Submit form with UUID

**Form Validation**:
- Serial Number: Required, unique validation
- Category: Required
- Level: Required
- Site: Required (auto-locked for site manager/member)
- Dynamic Properties: Optional

**Permissions & Behavior**:
| Role | Site Selection | Form Behavior |
|------|---------------|---------------|
| Tenant Admin | Selectable | Normal |
| Site Manager | Locked to current | Non-editable |
| Site Member | Locked to current | Non-editable |

### 3.4 Instrument Detail

**Route**: `/instruments/detail/:id`

**Features**:
- Image gallery
- Basic info card
  - Brand, model
  - Description
  - Category, level
- Pricing information
  - Daily rent (instrument.pricing.daily_rent)
  - Weekly rent (instrument.pricing.weekly_rent, falls back to daily_rent×7×0.9 if undefined)
  - Monthly rent (instrument.pricing.monthly_rent, falls back to daily_rent×30×0.8 if undefined)
  - Deposit information
- Lease history
- Maintenance history
- Current status

### 3.5 Category Management

**Route**: `/instruments/categories`

**Features**:
- Two-column layout
  - Left: Level-1 category selector + Create button
  - Right: Level-2 category list (draggable)
- Create/edit/delete categories
- Drag-to-reorder level-2 categories

### 3.6 Property Management

**Route**: `/instruments/properties`

**Features**:
- Property list
- Create/edit properties
- Property option management
- Property alias merging

### 3.7 Batch Import

**Route**: `/instruments/batch-import`

**Features**:
- Step 1: Upload CSV File
  - Drag-and-drop upload support
  - Template download link
  - Real-time parsing and Grid display
- Step 2: Validation Preview
  - Auto-highlight error rows (duplicate SN, missing required fields)
  - Double-click cell for inline correction
- Step 3: Upload Media (Optional)
  - Upload ZIP file (containing images/videos)
  - Auto-match to instruments (naming: SN_序号.jpg)
  - Unmatched files shown in "Unmatched Zone"
- Step 4: Confirm Import
  - Transactional instrument creation
  - Success/failure summary display

**Interaction**:
- Next/Previous button navigation
- Error row double-click editing
- Progress bar for processing status

**Permissions**: Tenant Admin, Site Manager

### 3.8 Order Management

**Route**: `/orders`

**Features**:
- Order table
- Status filter
- Status transition buttons
  - Pending → Paid
  - Paid → Pickup
  - Pickup → Return
  - Cancel available

### 3.8 Maintenance

**Route**: `/maintenance`

**Features**:
- Ticket list
- Ticket detail
- Merchant actions
- Technician actions

### 3.9 Inventory Transfer

**Route**: `/inventory/transfer`

**Features**:
- Inventory list
- Transfer request form
- Transfer history

### 3.10 Site Management

**Route**: `/sites`

**Permission**: Merchant admin or tenant global permission

**Features**:
- Site tree structure (lazy-loaded)
- Site detail (multi-tab)
  - **Basic Info Tab**: name, type, address, phone, manager
  - **Member Management Tab** (new):
    - Member list table
    - Add member button
    - Member actions (switch role / remove)
- Create/Edit/Delete site

#### 3.10.1 Member Management Tab

**Table columns**:
- Username (clickable)
- Role (Manager/Staff with colored tags)
- Join time
- Actions: switch role, remove member

**Protection rules**:
- Last Manager: disable buttons with tooltip "Last manager cannot be modified"

**Add member**:
- Click 'Add Member'
- Open User Selection Dialog (see §3.2)
- Default role: Staff

#### 3.10.2 Enhanced Site Deletion

**Pre-validation**:
- **Asset check**: Check instruments table
  - If available → Alert: "Transfer assets first"
  - If rented → Alert: "Process in-lease orders first"
- **Member check**: If members exist → Alert: "Remove all members first"

**Flow**:
- Run validation when delete clicked
- Show confirm dialog if all checks pass
- Call DELETE API
- Success: Remove from tree, redirect to `/sites`

---

## 4. Common Components

### 4.1 ProtectedRoute

**Function**: Verify login status, redirect to login if not authenticated

### 4.2 SortableImageUpload

**Features**:
- Drag-to-sort
- Upload progress
- Retry on failure
- Image preview

### 4.3 ImportResultModal

**Features**:
- Success count
- Failed count
- Error details

### 4.4 TreeSelect

**Features**:
- Dynamic loading of child nodes
- Used for categories and sites

---

## 5. Design Principles

### 5.1 Layout
- 24-column grid system
- Content padding: 24px
- Card spacing: 16px
- Form item spacing: 24px

### 5.2 Color Palette
- Primary: `#6366F1` (Indigo)
- Success: `#52C41A`
- Warning: `#FAAD14`
- Danger: `#F5222D`
- Info: `#1890FF`
- Text: `#262626` (primary), `#8C8C8C` (secondary)

### 5.3 Status Color Mapping
```
Instrument Status:
  - available: green
  - rented: orange
  - maintenance: red

Order Status:
  - pending: orange
  - paid: blue
  - in_lease: green
  - completed: gray
  - cancelled: gray
```

### 5.4 Responsive Design
- PC: >= 1200px
- Tablet: 768px - 1199px
- Mobile: < 768px

### 5.5 Interaction Feedback
- Button click: slight scale animation
- Loading: Spin component or skeleton
- Success: message.success
- Error: message.error

---

## Appendix A: Route List

| Page | Route | Permission |
|------|-------|------------|
| Login Callback | `/callback` | Public |
| Dashboard | `/dashboard` | Auth |
| Instrument List | `/instruments/list` | Auth |
| New Instrument | `/instruments/new/edit` | OWNER |
| Edit Instrument | `/instruments/:id/edit` | OWNER |
| Instrument Detail | `/instruments/detail/:id` | Auth |
| Categories | `/instruments/categories` | Auth |
| Properties | `/instruments/properties` | Auth |
| Orders | `/orders` | Auth |
| Maintenance | `/maintenance` | Auth |
| Inventory | `/inventory/transfer` | Auth |
| Sites | `/sites` | Auth |
| Clients | `/clients` | Auth |
| Permissions | `/permissions` | ADMIN |
| Tenants | `/tenants` | ADMIN |

---

*Model: glm-5*

---

## Membership Center — Mobile (#1830)

Shared page `frontend-mobile/src/pages/MembershipCenter.jsx` (H5 + weapp), top-to-bottom:

1. **Level card**: current tier name (`/users/me` → `membership_level_name`; fallback "普通会员")
2. **Benefits card** (new): title 会员权益 + current tier; rows fetched from `GET /api/membership/benefits?level_id=current` (admin-configured per tier); hidden when empty; auto-follows level changes; current tier only (no switcher)
3. **Stats card**: 消费总额 (yuan); **积分** = `promo_points ÷ 100` (yuan basis, no unit). The 预付点数 row was removed (prepaid points are no longer supported)
4. **Promo QR card**
5. **Address card**: cross-end form (Taro `Input` + province/city/district `Picker`)
6. **Membership Rules & Benefits Handbook card** (new, bottom; backend-editable since the #1830 follow-up): collapsible title「会员规则与权益手册」; body renders the admin-configured rich text from PC "策略配置-会员手册编辑" (settings key `membership_handbook`, read via `GET /public/settings/:key`, images normalized by `normalizeContentUrls`); falls back to the unified static copy (`HANDBOOK_SECTIONS`) when no admin content exists — identical for all members

*Model: deepseek-v4-flash*

## WeChat Pay Score & three deposit tiers (#2327 S3/S4)

### 8.1 Checkout three deposit tiers and double-document zero deposit

- When the instrument's full deposit > 0, checkout shows the full deposit; when a reduced deposit is configured and the user's second document is verified (`id_photo_other_verified=true`), checkout shows a "reduced deposit" toggle (off by default) that expands saved guarantors (>=2) and an add-guarantor form on the same page. If not eligible, the toggle is hidden and the reason "差额押金需先完成第二证件认证" is shown.
- When the full deposit = 0, checkout hides the tier selector and shows deposit ¥0; if the second document is not verified, submission is blocked with the hint "零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核" (same in H5 and weapp, single and batch). Otherwise zero deposit requires the double-document eligibility contract: `id_card_ready` (`face_verified=true` wins, or both `id_photo_front` and `id_photo_back` are non-empty) + `face_verified=true` + non-empty `id_photo_other` + `id_photo_other_verified=true`. The frontend keeps only the local pre-submit hint for an unverified second document; all other failures come from HTTP 403 / `40301` + `data.reasons` mapped by `waiverReasonCopy.mjs`: `id_card_photos_missing`, `face_not_verified`, `second_doc_missing`, `second_doc_not_verified`.
- Guarantor add form: ID front/back plus the third slot "guarantee contract" (never "other document"); uploading uses the generic `POST /api/upload` endpoint (never `POST /api/user/id-photo` / `DELETE /api/user/id-photo`) and never writes or resets the customer's own ID/second-document or identity-verification state; deletion clears local state only. In weapp the three upload slots are stacked vertically at 100% width (#3631).
- The selected tier travels with order creation as `deposit_tier` + `guarantor_ids` + `deposit_credit_path=payscore`. No internal credit or legacy eligibility copy is shown. On `40313` (reduced-deposit second-document gate) show a closable dialog with the backend message; `load_failed`/unknown eligibility results must not be treated as "ineligible" to block the user.

### 8.2 Paused vs enabled assessment entry

- Paused assessment period (`credit_assessment.enabled=false` / `PAYSCORE_ENFORCE=0`, the default): checkout shows no assessment copy or entry; after placing the order the user goes directly to the payment page; the payment page shows no "WeChat credit assessment" block/entry and does not block payment (`creditGate(..., {assessmentEnabled:false})` yields `canPay=true` / `showEntry=false`); the assessment page entry is hidden and unreachable during the pause; a stray `40320` does not revive the entry; a missing key / old backend is treated as enabled (fail-closed).
- Enabled assessment period (`PAYSCORE_ENFORCE=true`, or capability true/missing): `full`, `reduced` and `zero` tiers all show the "WeChat credit assessment" entry and disable payment until `credit_state == approved`; zero-deposit payscore new orders are not exempt.

### 8.3 Assessment page contract and no-assessment terminal state

- The assessment page takes only `order_id` (the backend supplies `tier` and `risk_amount_cents`); it is the single WeChat hand-off point (`wx.openBusinessView` in weapp); `return_path` is an in-site relative path (default payment page).
- Risk amount = instrument price (`risk_amount_cents`) and is never displayed as "—"; while not returned (`risk_amount_cents <= 0`) show "待微信返回".
- No-assessment terminal state (`requires_assessment=false`) covers all tiers during the paused period and enabled legacy non-payscore zero-deposit orders: show "本单无需信用评测，可直接支付" with the primary button "返回继续支付"; never auto-create an assessment during the pause (the backend returns `40002`). HTTP 400 / `40002` `信用评测已停用` shows that copy plus a clickable back-to-order exit; failures (40002 / 502 / status fetch failure) always provide a clickable "返回订单" exit, never a lone disabled button.
- When `pending` and not `approved`, "返回继续支付" must not be shown. The payment deadline hint is shown only when assessment is still required and the order is in the payment window; it is hidden when `requires_assessment=false` or `credit_state == approved`, using the single rule in `frontend-mobile/src/utils/creditFlow.mjs::shouldShowPaymentDeadlineHint`.

### 8.4 H5 / weapp differences

- Paused period: both H5 and weapp skip the assessment page and hide the entry.
- Enabled period: weapp keeps `wx.openBusinessView`; H5 Pay Score (jweixin + openBusinessView) remains pending v2/D6, and outside WeChat it falls back to normal payment with an explanation.

## Settlement display contract (#3711 / #3745)

> Canonical source: `docs/spec/ui/ui.md` §1.8 (copy/color semantics) and §2.14a (four-section split settlement contract). This section only defines frontend display; backend accounting algorithms are unchanged.

- **Four-section layout (fixed order)**: Paid section (`实付部分`) → Actual payable section (`实际应付部分`) → Split settlement (`分账结算`: Points details (`乐币明细`) → Cash details (`现金明细`)) → Settlement status and actions (`结算状态与操作`). Read-only backend fields: `fee_detail.paid_block` / `payable_block` / `points_account` / `cash_account` / `payable_account`; `settlement.refund_status` / `refund_method` / `payable_shortfall` / `breakdown.prepaid_points_used_cents`; `payment_records` / `refund_records`; preview endpoint `GET /api/user/settlements/:id/calculate`; notification `ref.damage`; `/pay/api` details. Frontend must not compute totals, differences, or direction; direction comes only from `cash_account.net_cash_direction` (`refund|shortfall|none`). Legacy fields `net_block` / `total_refund` / `fee_items` / `discounted_due` are deprecated / superseded.
- **Copy and color semantics**: titles are 「乐币明细」/「现金明细」 — never 「乐币账户」/「现金账户」; 「损坏赔偿」 is unified; user-facing copy does not use 「仅」. Points copy uses 「消耗」/「退还」 without a negative sign and always shows points and face value (e.g. `消耗 1 点（面值 ¥1.00）`, `退还乐币 9 点（面值 ¥9.00）`). Six semantic colors: black `#000000` (neutral facts/totals), gray `#71717a` (details/zero), green `#16a34a` (discount/refund), red `#ef4444` (charges/shortfall), blue `#2563eb` (links only, not amounts), orange `#f59e0b` (status: 待补缴/结算处理中/处理中).
- **Status and action contract**: `net_cash_direction` is the single cash direction; 「应退现金」 and 「应补缴现金」 never appear together. `payable_shortfall > 0` shows the shortfall action in any order status (including `completed`): customer sees 「去补缴」, staff sees 「待顾客补缴」; staff refund button is not disabled by shortfall (only by refunding/loading); after customer payment staff shows 「顾客已补缴 ¥X」. `refund_status` drives 退款处理中 / 已退款 / 退款失败 / 已完成; points-only refund completed synchronously shows 「已完成」; `deposit_refunding` is unified as 「结算处理中」. Final amounts after damage acceptance / final appeal / return inspection are not marked 「预估」.
- **Channel grouping for payment/refund records**: fixed order 「现金退款」 → 「乐币退还」 → 「其他」 (render existing groups only). Mapping: `wechat_pay` → 「现金退款（微信）」, `cash_withdrawal` → 「现金退款」, `gift_points` → 「乐币退还」, `prepaid` → 「预付点」, empty/unknown → 「退款」 (fail-safe, never fallback to WeChat). No mixed 「退款 · 微信」 row; no cross-account 「退款合计」/「净支出」/「净额」 and never add points face value to cash.
- **Page coverage**: mobile `OrderDetail.jsx` (H5 + weapp), `Payment.jsx` (H5 + weapp: `damage` / `payment_shortfall` / `appeal` / `refund` / cancel refund), `ReturnSettlement.jsx`, `MessageDetail.jsx`, staff order detail (`StaffOrderDetail` shares `OrderDetail.jsx`, see §3.12), and PC `OrderDetail` (`frontend-pc/src/pages/OrderDetail.jsx`, see §3.33).
- **Legacy terms superseded**: 「退款合计」/`settlement.total_refund`-driven refund area, `net_block.direction` display direction, 「待退租金」, 「押金退款中」, duplicated 「（折后）应付」 row, and client-side mixed totals are all superseded / deprecated by the contract above.
