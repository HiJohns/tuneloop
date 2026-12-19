// #2546 R16：checkPermission 的 businessRoles 分支（node --test，PC 无组件测试运行器）。
//
// 商户管理员（businessRole=merchant_admin，sys_perm=1073740800 = bit 10-29）不含
// tenant_list/view/update 位，必须靠 businessRoles 才能进入 /merchants；平台专属
// 路由（/merchants/new）不得带 businessRoles。
import test from 'node:test';
import assert from 'node:assert/strict';

import { checkPermission, REPAIR_LIST_PERMISSION } from './menuPermissions.js';

const MERCHANT_ADMIN_SYS_PERM = 1073740800; // bit 10-29
const PLATFORM_SYS_PERM = 0b11 | (1 << 5) | (1 << 6) | (1 << 8); // namespace_admin 位图
const merchantAdmin = { businessRole: 'merchant_admin' };
const platformAdmin = { businessRole: 'system_admin' };

const merchantMenuPermission = { sysPermBits: [6], businessRoles: ['merchant_admin'] };
const merchantDetailPermission = { sysPermBits: [5], businessRoles: ['merchant_admin'] };
const newMerchantPermission = { sysPermBits: [5] };

test('CHECKPERM_MA：商户管理员命中 businessRoles → 商户菜单/详情可进入', () => {
  assert.equal(
    checkPermission(merchantMenuPermission, MERCHANT_ADMIN_SYS_PERM, 0, {}, merchantAdmin),
    true,
  );
  assert.equal(
    checkPermission(merchantDetailPermission, MERCHANT_ADMIN_SYS_PERM, 0, {}, merchantAdmin),
    true,
  );
});

test('CHECKPERM_PLATFORM：平台管理员仍有 sys_perm 位 → 商户菜单/详情可进入', () => {
  assert.equal(
    checkPermission(merchantMenuPermission, PLATFORM_SYS_PERM, 0, {}, platformAdmin),
    true,
  );
  assert.equal(
    checkPermission(merchantDetailPermission, PLATFORM_SYS_PERM, 0, {}, platformAdmin),
    true,
  );
});

test('NEW_ROUTE_PLATFORM_ONLY：/merchants/new 对商户管理员仍拒绝', () => {
  assert.equal(
    checkPermission(newMerchantPermission, MERCHANT_ADMIN_SYS_PERM, 0, {}, merchantAdmin),
    false,
  );
  assert.equal(
    checkPermission(newMerchantPermission, PLATFORM_SYS_PERM, 0, {}, platformAdmin),
    true,
  );
});

test('无 businessRole 命中且无 sys/cus 位 → 拒绝（不因新增字段而放行所有人）', () => {
  assert.equal(
    checkPermission({ businessRoles: ['merchant_admin'] }, MERCHANT_ADMIN_SYS_PERM, 0, {}, { businessRole: 'site_admin' }),
    false,
  );
  assert.equal(checkPermission({ businessRoles: ['merchant_admin'] }, 0, 0, {}, {}), false);
});

test('既无 sys/cus 也无 businessRoles → 放行（既有语义不变）', () => {
  assert.equal(checkPermission({}, 0, 0, {}, {}), true);
  assert.equal(checkPermission(null, 0, 0, {}, {}), true);
});

test('requireAll 与 businessRoles 并存时，businessRoles 命中即放行（OR）', () => {
  assert.equal(
    checkPermission(
      { sysPermBits: [10], cusPermCodes: ['instrument:read'], requireAll: true, businessRoles: ['merchant_admin'] },
      MERCHANT_ADMIN_SYS_PERM,
      0,
      { 'instrument:read': 0 },
      merchantAdmin,
    ),
    true,
  );
});

// #3656：functionalRoles（JWT fn_roles）为 OR 判据；未命中 fail-closed。
test('CHECKPERM_FUNCTIONAL_ROLES：功能角色命中放行，未命中拒绝（不因新增字段放行所有人）', () => {
  const perm = { functionalRoles: ['repair_technician'] };
  assert.equal(checkPermission(perm, 0, 0, {}, { roles: ['repair_technician'] }), true);
  assert.equal(checkPermission(perm, 0, 0, {}, { roles: ['merchant_staff'] }), false);
  assert.equal(checkPermission(perm, 0, 0, {}, {}), false);
  // requireAll 与 functionalRoles 组合：功能角色命中即 OR 放行
  assert.equal(
    checkPermission(
      { sysPermBits: [10], cusPermCodes: ['repair:read'], requireAll: true, functionalRoles: ['repair_technician'] },
      0,
      0,
      { 'repair:read': 1 },
      { roles: ['repair_technician'] },
    ),
    true,
  );
  // 未命中时仍需按 sys/cus 语义判定（不回退为无条件放行）
  assert.equal(
    checkPermission(
      { sysPermBits: [10], cusPermCodes: ['repair:read'], requireAll: true, functionalRoles: ['repair_technician'] },
      0,
      0,
      { 'repair:read': 1 },
      { roles: ['merchant_staff'] },
    ),
    false,
  );
});

// #3656 Rev2：REPAIR_LIST_PERMISSION 对店员功能角色放行（site_member 不再隐藏），无能力 fail-closed。
test('CHECKPERM_REPAIR_LIST_PERMISSION：店员/技术员功能角色放行，未命中拒绝，requireAll 不误放行', () => {
  for (const role of ['site_member', 'site_admin', 'merchant_staff', 'merchant_admin', 'repair_technician']) {
    assert.equal(
      checkPermission(REPAIR_LIST_PERMISSION, 0, 1 << 0, { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2 }, {
        roles: [role],
        businessRole: 'site_member',
        role: 'STAFF',
      }),
      true,
      `expected ${role} visible`,
    );
  }
  assert.equal(
    checkPermission(REPAIR_LIST_PERMISSION, 0, 1 << 0, { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2 }, {
      roles: [],
      role: 'USER',
      businessRole: 'customer',
    }),
    false,
  );
  assert.equal(
    checkPermission(
      { ...REPAIR_LIST_PERMISSION, requireAll: true },
      0,
      0,
      { 'repair:read': 1, 'instrument:price_config': 2 },
      { roles: ['site_member'], role: 'STAFF' },
    ),
    true,
  );
});
