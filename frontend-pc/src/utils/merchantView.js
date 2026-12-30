// #3816: PC 商户管理信息架构（路由驱动的独立列表/详情/创建/编辑视图 + 分页 query 规范化）。
// 纯函数模块（无 React 依赖），供 page 与 node --test 共用。
export const DEFAULT_PAGE = 1;
export const DEFAULT_PAGE_SIZE = 20;

function toPositiveInt(value, fallback) {
  if (typeof value === 'number') {
    return Number.isInteger(value) && value > 0 ? value : fallback;
  }
  if (typeof value !== 'string') return fallback;
  const trimmed = value.trim();
  if (!/^[1-9][0-9]*$/.test(trimmed)) return fallback;
  const parsed = Number(trimmed);
  return Number.isSafeInteger(parsed) && parsed > 0 ? parsed : fallback;
}

// 仅接受正整数 page/pageSize；非法/缺失/非数字回退 1 / 20，不抛错。
export function parseListPagination(search = '') {
  const params = new URLSearchParams(search || '');
  return {
    page: toPositiveInt(params.get('page'), DEFAULT_PAGE),
    pageSize: toPositiveInt(params.get('pageSize'), DEFAULT_PAGE_SIZE),
  };
}

// 默认 1/20 返回空串（列表 URL 保持 /merchants），否则规范化 query。
export function buildListSearch({ page, pageSize } = {}) {
  const p = toPositiveInt(page, DEFAULT_PAGE);
  const ps = toPositiveInt(pageSize, DEFAULT_PAGE_SIZE);
  if (p === DEFAULT_PAGE && ps === DEFAULT_PAGE_SIZE) return '';
  return `?page=${p}&pageSize=${ps}`;
}

function normalizedListSearch(search) {
  const { page, pageSize } = parseListPagination(search);
  return buildListSearch({ page, pageSize });
}

// 路由驱动的视图：/merchants/new → create；/merchants/:id?mode=edit → edit；
// /merchants/:id → detail；/merchants 及其它 → list（兜底）。
export function resolveMerchantView(pathname = '', search = '') {
  const path = String(pathname || '').replace(/\/+$/, '') || '/';
  if (path === '/merchants') return 'list';
  if (path === '/merchants/new') return 'create';
  const match = path.match(/^\/merchants\/([^/]+)$/);
  if (match) {
    const params = new URLSearchParams(search || '');
    return params.get('mode') === 'edit' ? 'edit' : 'detail';
  }
  return 'list';
}

export function merchantListPath(search = '') {
  return `/merchants${normalizedListSearch(search)}`;
}

export function merchantDetailPath(id, search = '') {
  return `/merchants/${id}${normalizedListSearch(search)}`;
}

export function merchantEditPath(id, search = '') {
  const { page, pageSize } = parseListPagination(search);
  const pagination = buildListSearch({ page, pageSize });
  return `/merchants/${id}?mode=edit${pagination ? `&${pagination.slice(1)}` : ''}`;
}

export function merchantCreatePath(search = '') {
  return `/merchants/new${normalizedListSearch(search)}`;
}
