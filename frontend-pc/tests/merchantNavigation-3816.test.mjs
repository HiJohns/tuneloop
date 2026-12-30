// #3816 R3：PC 商户管理独立视图（路由驱动）+ 分页 query 规范化 + 页面接线守卫。
// 纯函数边界用例（resolveMerchantView / parseListPagination / buildListSearch / 路径构造）
// 对真实 merchantView.js 求值；接线守卫对真实页面源码与注入旧布局负例同时求值，证明可证伪。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  resolveMerchantView,
  parseListPagination,
  buildListSearch,
  merchantListPath,
  merchantDetailPath,
  merchantEditPath,
  merchantCreatePath,
} from '../src/utils/merchantView.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const here = dirname(fileURLToPath(import.meta.url));
const PAGE = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8');

export function evaluateWiring(src) {
  const resolveView = src.includes('resolveMerchantView(location.pathname, location.search)');
  const listAt = src.indexOf("view === 'list' && (");
  const cardAt = listAt === -1 ? -1 : src.indexOf('title="商户管理"', listAt);
  const tableAt = listAt === -1 ? -1 : src.indexOf('<Table', listAt);
  const listBlockEnd = listAt === -1 ? -1 : src.indexOf('</Card>', listAt);
  const listTableGuarded = listAt !== -1
    && cardAt > listAt
    && tableAt > cardAt
    && listBlockEnd > tableAt
    && src.includes("view === 'detail' && renderDetail()")
    && src.includes("(view === 'create' || view === 'edit') && renderForm()");
  const backButton = src.includes('data-testid="merchant-back-to-list"')
    && src.includes('merchantListPath(location.search)');
  const deepLinkGet = src.includes('api.get(`/merchants/${id}`)')
    && src.includes('未找到该商户')
    && src.includes('data-testid="merchant-detail-not-found"');
  const oldEmptyRemoved = !src.includes('请点击左侧商户查看详情');
  const pathsForwarded = src.includes('merchantDetailPath(record.id, location.search)')
    && src.includes('merchantCreatePath(location.search)')
    && src.includes('merchantEditPath(record.id, location.search)')
    && src.includes('parseListPagination(location.search)')
    && src.includes('buildListSearch(');
  const oldJudgeCount = src.split('resp.code !== 20000').length - 1;
  const reportAt = src.indexOf('const reportSubmitFailure = async ({');
  const reportEnd = reportAt === -1 ? -1 : src.indexOf('\n  };', reportAt);
  const report = reportAt === -1 || reportEnd === -1 ? '' : src.slice(reportAt, reportEnd);
  const foundAt = report.indexOf('if (found)');
  const foundWindow = foundAt === -1 ? '' : report.slice(foundAt, foundAt + 200);
  const legacyPreserved = oldJudgeCount === 2
    && foundWindow.includes('await fetchMerchants({ page: 1 })')
    && foundWindow.includes('setPage(1)');
  return {
    resolveView,
    listTableGuarded,
    backButton,
    deepLinkGet,
    oldEmptyRemoved,
    pathsForwarded,
    legacyPreserved,
  };
}

test('resolveMerchantView maps four views and unknown fallback', () => {
  assert.equal(resolveMerchantView('/merchants', ''), 'list');
  assert.equal(resolveMerchantView('/merchants/', '?page=2&pageSize=20'), 'list');
  assert.equal(resolveMerchantView('/merchants/new', ''), 'create');
  assert.equal(resolveMerchantView('/merchants/new', '?mode=edit'), 'create');
  assert.equal(resolveMerchantView('/merchants/m1', ''), 'detail');
  assert.equal(resolveMerchantView('/merchants/m1', '?page=2&pageSize=20'), 'detail');
  assert.equal(resolveMerchantView('/merchants/m1', '?mode=edit&page=2&pageSize=20'), 'edit');
  assert.equal(resolveMerchantView('/other', ''), 'list');
  emit('R3_VIEW_RESOLVE', 1);
});

test('pagination query normalization and path builders preserve pagination', () => {
  assert.deepEqual(parseListPagination(''), { page: 1, pageSize: 20 });
  assert.deepEqual(parseListPagination('?page=2&pageSize=20'), { page: 2, pageSize: 20 });
  assert.deepEqual(parseListPagination('?page=0&pageSize=-5'), { page: 1, pageSize: 20 });
  assert.deepEqual(parseListPagination('?page=abc&pageSize='), { page: 1, pageSize: 20 });
  assert.deepEqual(parseListPagination('?page=3.5&pageSize=1e3'), { page: 1, pageSize: 20 });

  assert.equal(buildListSearch({ page: 1, pageSize: 20 }), '');
  assert.equal(buildListSearch({ page: 2, pageSize: 20 }), '?page=2&pageSize=20');
  assert.equal(buildListSearch({ page: 1, pageSize: 50 }), '?page=1&pageSize=50');

  assert.equal(merchantListPath(''), '/merchants');
  assert.equal(merchantListPath('?page=2&pageSize=20'), '/merchants?page=2&pageSize=20');
  assert.equal(merchantDetailPath('m1', '?page=2&pageSize=20'), '/merchants/m1?page=2&pageSize=20');
  assert.equal(merchantEditPath('m1', '?page=2&pageSize=20'), '/merchants/m1?mode=edit&page=2&pageSize=20');
  assert.equal(merchantEditPath('m1', ''), '/merchants/m1?mode=edit');
  assert.equal(merchantCreatePath('?page=2&pageSize=20'), '/merchants/new?page=2&pageSize=20');
  assert.equal(merchantDetailPath('m1', '?page=0&pageSize=bad'), '/merchants/m1');
  emit('R3_LIST_QUERY_PRESERVE', 1);
});

test('real page wiring: independent views + back/deep-link + legacy guards green', () => {
  const wiring = evaluateWiring(PAGE);
  assert.equal(wiring.resolveView, true, 'page must derive view from resolveMerchantView(pathname, search)');
  assert.equal(wiring.listTableGuarded, true, 'list Table must render only under view === list; detail/form are independent views');
  assert.equal(wiring.backButton, true, 'detail must expose back-to-list button navigating with list pagination');
  assert.equal(wiring.deepLinkGet, true, 'detail/edit deep link must GET /api/merchants/:id and show 未找到该商户');
  assert.equal(wiring.oldEmptyRemoved, true, 'old prompt 请点击左侧商户查看详情 must be removed');
  assert.equal(wiring.pathsForwarded, true, 'detail/create/edit paths must forward current pagination');
  assert.equal(wiring.legacyPreserved, true, 'resp.code !== 20000 count stays 2 and found branch keeps fetch+setPage(1)');
  emit('R3_WIRING_GUARDS', 1);
});

test('negative: old layout (table always rendered + detail below) is rejected', () => {
  const oldLayout = `
  const MerchantManagement = () => {
    const renderDetail = () => {
      if (!selectedMerchant) return <Empty description="请点击左侧商户查看详情" />;
      return <Card>detail</Card>;
    };
    return (
      <div style={{ padding: 24 }}>
        <Card title="商户管理">
          <Table columns={columns} dataSource={merchants} />
        </Card>
        <div style={{ marginTop: 24 }}>{renderDetail()}</div>
      </div>
    );
  };
`;
  const wiring = evaluateWiring(oldLayout);
  const mustBeRed = ['resolveView', 'listTableGuarded', 'backButton', 'deepLinkGet', 'oldEmptyRemoved', 'pathsForwarded', 'legacyPreserved'];
  for (const key of mustBeRed) {
    assert.equal(wiring[key], false, `old layout must stay red: ${key}`);
  }
  emit('R3_NEGATIVE_GUARD', 1);
});
