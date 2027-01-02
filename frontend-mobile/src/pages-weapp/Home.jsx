import { useState, useEffect, useCallback, useRef, useMemo, memo } from 'react'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, Image, ScrollView, Input } from '@tarojs/components'
import { apiFetch, getToken, getCartKey, redirectToLogin, resolveLogin } from '../services/api'
import { env, dialog, getWindowSize, storage, session, getSafeAreaBottomInset, getViewportHeight } from '../platform'
import { isStaffRole } from '../utils/role'
import { NAV_FALLBACK_HEIGHT, computeBottomInset, computeContentMinHeight, shouldLoadMore } from '../utils/scrollLayout'
import {
  SORT_MODE,
  SORT_LABEL,
  SORT_PAGE_SIZE,
  SORT_QUERY,
  HOME_LIST_FIELDS,
  nextSortMode,
  computeMenuAvailWidth,
  getHomeDisplayPrice,
  normalizeHomeInstrumentPages,
  trimHomeInstruments,
} from '../utils/homeSort'
import { createHomeListCache, homeListCacheKey } from '../utils/homeListCache'
import { createHomePerfMeter, isHomePerfEnabled } from '../utils/homePerf'
import { resolveBannerImageMode, computeBannerBottom } from '../utils/bannerLayout'
import BottomNav from '../components-weapp/BottomNav'

// #3048: page append shares the dedupe rule of normalizeHomeInstrumentPages.
function mergeInstrumentPages(previous, next) {
  const seen = new Set((previous || []).map(item => item.id))
  return [...(previous || []), ...(next || []).filter(item => !seen.has(item.id))]
}

const IMG_BASE = env.apiBaseUrl.replace(/\/api$/, '')
const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? IMG_BASE + url : url
const blurUrl = (url) => {
  if (!url) return ''
  if (url.startsWith('data:')) return url
  const base = url.startsWith('http') ? '' : IMG_BASE
  return base + url.replace(/\.\w+$/, '_blur.jpg')
}

const INSTRUMENT_PLACEHOLDER = 'data:image/svg+xml,' + encodeURIComponent(
  '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 96 96"><rect fill="#f0f0f0" width="96" height="96"/><text x="48" y="54" text-anchor="middle" fill="#ccc" font-size="24">🎸</text></svg>'
)

function parseImages(images) {
  if (!images) return []
  if (Array.isArray(images)) return images
  if (typeof images === 'string') {
    try { return JSON.parse(images) } catch { return [] }
  }
  return []
}

// Banner image with aspect-ratio-aware sizing.
// If image W/H >= screen W/H → fill height, center (aspectFill)
// If image W/H < screen W/H → fill width, top align (widthFix)
function BannerImage({ src, aspectRatio, onClick }) {
  const scrW = getWindowSize().width, scrH = getViewportHeight()
  // #3874: invalid/missing aspect_ratio falls back to 750/456 and renders as
  // a wide (widthFix) banner — never heightFix full-screen stretch.
  const { isWide } = resolveBannerImageMode({ aspectRatio, screenWidth: scrW, screenHeight: scrH })

  if (isWide) {
    return (
      <Image src={fixImg(src)}
        style={{ width: '100%', height: 'auto', position: 'relative' }}
        mode="widthFix" onClick={onClick} />
    )
  }
  return (
    <View style={{ height: '100%', display: 'flex', justifyContent: 'center', overflow: 'hidden' }}>
      <Image src={fixImg(src)}
        style={{ height: '100%' }}
        mode="heightFix" onClick={onClick} />
    </View>
  )
}

function InstrumentCard({ instrument, onClick }) {
  const images = parseImages(instrument.images)
  // #1842/#2355: 卡片价格 = 阶梯最低日均价（元）+「起」；无 pricing 时回退
  // daily_rate_cents 基准日租（不加「起」）。排序复用同一 helper。
  const { value: priceValue, showFrom } = getHomeDisplayPrice(instrument)
  const priceDisplay = priceValue ?? 0
  const levelName = instrument.level_name || ''
  const thumb = fixImg(instrument.cover_image || instrument.thumbnail || images[0] || INSTRUMENT_PLACEHOLDER)

  const levelBg = levelName.includes('大师') ? '#8A2BE2'
    : levelName.includes('专业') ? '#0084FF'
    : levelName.includes('入门') ? '#FF6B00'
    : '#71717a'

  return (
    <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 12, display: 'flex', alignItems: 'center', boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', marginBottom: 16, overflow: 'hidden' }} onClick={onClick}>
      <View style={{ width: 80, height: 80, backgroundColor: '#fafafa', borderRadius: 12, overflow: 'hidden', flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
        <Image src={thumb} style={{ width: 72, height: 72 }} mode="widthFix" />
      </View>
      <View style={{ flex: '1 1 0%', marginLeft: 12, display: 'flex', justifyContent: 'space-between', alignItems: 'center', minWidth: 0 }}>
        <View style={{ display: 'flex', flexDirection: 'column', justifyContent: 'space-between', paddingTop: 2, paddingBottom: 2, flex: '1 1 0%', minWidth: 0, overflow: 'hidden' }}>
          <View style={{ width: '100%', overflow: 'hidden' }}>
            {/* #1842: 标题单行省略——weapp Text 必须显式 display/overflow/宽度约束，
                否则长名称把右侧价格挤出边界（缺 minWidth:0 + ellipsis 无效）。 */}
            <Text style={{ fontSize: 22, lineHeight: '26px', fontWeight: '900', color: '#000', letterSpacing: '0.025em', display: 'block', width: '100%', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{instrument.name || instrument.sn}</Text>
            <Text style={{ fontSize: 14, color: '#71717a', fontWeight: '700', display: 'block', marginTop: 8 }}>{instrument.category_name}</Text>
          </View>
          {levelName && (
            <View style={{ backgroundColor: levelBg, color: '#fff', fontSize: 14, padding: '2px 10px', borderRadius: 999, fontWeight: '900', alignSelf: 'flex-start', boxShadow: '0 1px 2px rgba(0,0,0,0.05)', marginTop: 3, whiteSpace: 'nowrap' }}>
              {levelName}
            </View>
          )}
        </View>
        <View style={{ height: '100%', display: 'flex', flexDirection: 'column', justifyContent: 'flex-end', textAlign: 'right', alignSelf: 'flex-end', marginLeft: 8, flexShrink: 0, whiteSpace: 'nowrap' }}>
          {instrument.stock_status === 'available' ? (
            <View style={{ alignItems: 'flex-end' }}>
              <Text style={{ color: '#C21838', fontWeight: '900', fontSize: 26, letterSpacing: '-0.025em' }}>{priceDisplay}</Text>
              <Text style={{ fontSize: 12, color: 'rgba(194,24,56,0.7)', fontWeight: '700' }}>{showFrom ? '/日起' : '/日'}</Text>
            </View>
          ) : (
            <Text style={{ color: '#a1a1aa', fontWeight: '700', fontSize: 16 }}>租赁中</Text>
          )}
        </View>
      </View>
    </View>
  )
}

export default function Home() {
  // #2066：useCallback 稳定引用——供 memo 子组件（HomeBannerLayer/HomeInstrumentList）
  // 在滚动帧间跳过重渲染（props 引用不变）
  const nav = useCallback((url) => {
    if (Taro.getCurrentPages().length >= 9) {
      Taro.reLaunch({ url })
    } else {
      Taro.navigateTo({ url })
    }
  }, [])
  const instance = Taro.getCurrentInstance()
  const routerParams = instance.router?.params || {}
  const [tenant, setTenant] = useState(routerParams.tenant || null)
  const categoryFromUrl = routerParams.category_id || null

  const [categories, setCategories] = useState([])
  // #3080 D2/D6: category lifecycle is a first-class state so the list request
  // can be gated on it (loading/empty must not fall through to "全库").
  const [categoryState, setCategoryState] = useState('loading')
  const [instruments, setInstruments] = useState([])
  const [loading, setLoading] = useState(true)
  const [loadingMore, setLoadingMore] = useState(false)
  const [hasMore, setHasMore] = useState(true)
  const [selectedCategory, setSelectedCategory] = useState(categoryFromUrl)
  const [sortMode, setSortMode] = useState(SORT_MODE.DEFAULT)
  const [sortLoading, setSortLoading] = useState(false)
  const [listScrollIntoView, setListScrollIntoView] = useState('')
  const pageRef = useRef(1)
  const hasMoreRef = useRef(true)
  const loadingMoreRef = useRef(false)
  const sortLoadingRef = useRef(false)
  const sortModeRef = useRef(SORT_MODE.DEFAULT)
  const instrumentsRef = useRef([])
  const requestSeqRef = useRef(0)
  // #3048 R2: identity of the list currently on screen (tenant|category|sort).
  // A page append may only merge while the list it was requested for is still
  // the active one.
  const listKeyRef = useRef('')
  // #2993 D4: instance-scoped cache; weapp keeps this page alive, so
  // `useDidShow` clears it before refetching on return-to-page.
  const listCacheRef = useRef(null)
  if (!listCacheRef.current) listCacheRef.current = createHomeListCache()
  // #2993 D8: timing marks are off unless `storage.home_perf === '1'`.
  const perfRef = useRef(null)
  if (!perfRef.current) perfRef.current = createHomePerfMeter(isHomePerfEnabled(storage))
  // R7（Rev 3）：t3 必须落在提交之后 —— 用 state 触发 effect，再在 nextTick 里打点。
  const [renderMarkTick, setRenderMarkTick] = useState(0)
  const didShowRef = useRef(false)
  const [banners, setBanners] = useState([])
  const [currentBanner, setCurrentBanner] = useState(0)
  const [jumpReset, setJumpReset] = useState(false)
  const [catOffsetX, setCatOffsetX] = useState(0)
  const scrollYRef = useRef(0)
  const [scrolled, setScrolled] = useState(false)
  const [menuScroll, setMenuScroll] = useState(0)
  const [subMenuCat, setSubMenuCat] = useState(null)
  const [blurVisible, setBlurVisible] = useState(false)
  const scrolledRef = useRef(false)
  const menuScrollRef = useRef(0)
  const scrollTimerRef = useRef(null)
  const blurTimerRef = useRef(null)
  const correctTimerRef = useRef(null)

  // Custom navigation bar layout (weapp only): align search bar with the
  // native capsule button and push content below the status bar.
  const getNavBarLayout = () => {
    try {
      const sys = Taro.getSystemInfoSync()
      const menu = Taro.getMenuButtonBoundingClientRect()
      return {
        statusBarHeight: sys.statusBarHeight || 20,
        menuTop: menu.top,
        menuHeight: menu.height,
        menuRight: menu.right,
        windowWidth: sys.windowWidth || 375,
        navHeight: (menu.top - (sys.statusBarHeight || 20)) * 2 + menu.height + (sys.statusBarHeight || 20),
      }
    } catch {
      return { statusBarHeight: 20, menuTop: 10, menuHeight: 32, menuRight: 0, windowWidth: 375, navHeight: 44 }
    }
  }
  const navBar = useMemo(() => getNavBarLayout(), [])
  const searchTop = navBar.menuTop
  const menuTop = navBar.menuTop + navBar.menuHeight + 8
  const stickyMenuHeight = 48 // MenuContent: outer padding 4×2 + item padding 10×2 + text 18 + border 2
  const contentTop = menuTop + stickyMenuHeight
  const safeBottom = useMemo(() => getSafeAreaBottomInset(), [])
  const viewportHeight = useMemo(() => Math.max(0, getViewportHeight() - contentTop), [contentTop])

  const [bottomInset, setBottomInset] = useState(NAV_FALLBACK_HEIGHT)

  // #2343: 底栏高度运行时测量（#bottom-nav），失效时用 60 fallback。
  const measureBottomInset = useCallback(() => {
    const measure = () => {
      try {
        const query = Taro.createSelectorQuery && Taro.createSelectorQuery()
        if (!query || !query.select) return
        query.select('#bottom-nav').boundingClientRect(rect => {
          setBottomInset(computeBottomInset({
            windowHeight: getWindowSize().height,
            navTop: rect && rect.top,
          }))
        }).exec()
      } catch { /* 保持 fallback（smoke/H5 环境无 selector query） */ }
    }
    if (Taro.nextTick) Taro.nextTick(measure)
    else measure()
  }, [])

  // Stable reference (#2223): keep this array memoized, otherwise every render
  // creates a new array and breaks the HomeMenu/MenuContent memo chain.
  const topCategories = useMemo(() => categories.filter(c => !c.parent_id).map(cat => ({
    ...cat,
    sub_categories: categories.filter(c => c.parent_id === cat.id).sort((a, b) => (a.sort ?? 0) - (b.sort ?? 0))
  })), [categories])
  // #3080 D1/D8: 默认分类 = 分类响应里第一个一级分类（服务端已按 sort 排序，
  // 前端不重排）。wapp 无 URL，显式选择来自页面实例 state；不在集合内 → 回落默认。
  const defaultCategoryId = topCategories.length > 0 ? topCategories[0].id : null
  const urlCategoryKnown = Boolean(selectedCategory) && categories.some(c => c.id === selectedCategory)
  const activeCategoryId = categoryState === 'ready'
    ? (urlCategoryKnown ? selectedCategory : defaultCategoryId)
    : null
  const catTouchStartRef = useRef({ x: 0, offset: 0 })
  const bannerTouchStartXRef = useRef(0)
  const lastSwipeRef = useRef(0)

  const baseUrl = env.apiBaseUrl
  const imageBaseUrl = baseUrl.replace(/\/api$/, '')
  const normalizedBannerIdx = currentBanner < 0 ? banners.length - 1 : currentBanner >= banners.length ? 0 : currentBanner

  const bannerBottom = useMemo(() => {
    const fallbackBottom = menuTop + 100 + stickyMenuHeight
    if (banners.length === 0) return fallbackBottom
    // #3874: share the bannerLayout normalization with BannerImage so 0 /
    // missing ratios resolve to the same 750/456 bottom edge.
    return computeBannerBottom({
      aspectRatio: banners[normalizedBannerIdx]?.aspect_ratio,
      windowWidth: getWindowSize().width,
      viewportHeight: getViewportHeight(),
      fallbackBottom,
    })
  }, [banners, normalizedBannerIdx, menuTop, stickyMenuHeight])

  // 菜单跟手行程：从 banner 底滚到吸顶停靠位（menuTop）的距离，即 spacer 高。
  const menuTravel = Math.max(0, bannerBottom - menuTop)
  const cartItemCount = (() => {
    try {
      const d = storage.getJSON(getCartKey(), {items: []})
      return d.items?.length || 0
    } catch { return 0 }
  })()

  // #2962：购物车是顾客域功能；员工身份（isStaffRole）不渲染入口（与 H5 首页同构）。
  const isStaff = isStaffRole()

  const handleCartClick = async () => {
    if (isStaff) return
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', '/pages-weapp/cart/index')
      const ok = await resolveLogin('checkout')
      if (ok) Taro.reLaunch({ url: '/pages-weapp/cart/index' })
      return
    }
    nav('/pages-weapp/cart/index')
  }

  const fetchCategories = useCallback(async () => {
    try {
      const res = await apiFetch(`${baseUrl}/public/categories${tenant ? `?tenant=${tenant}` : ''}`)
      const result = await res.json()
      if (result.code !== 20000) {
        // #3080 D6: 请求失败 → 回退全库 + 轻提示（不得当成空分类）。
        setCategories([])
        setCategoryState('failed')
        return
      }
      const list = result.data?.list
      if (!Array.isArray(list)) {
        setCategories([])
        setCategoryState('failed')
        return
      }
      setCategories(list)
      // #3080 D6: 成功但没有一级分类 → 空态（不发乐器请求，不回退全库）。
      setCategoryState(list.some(cat => cat && !cat.parent_id) ? 'ready' : 'empty')
    } catch {
      setCategories([])
      setCategoryState('failed')
    }
  }, [baseUrl, tenant])


  // #3048 D1: the server owns the price ordering (`sort=price_asc|price_desc`),
  // so the default mode and the price modes share ONE paginated read path.
  const buildListUrl = useCallback((pageNum, mode) => {
    let url = `${baseUrl}/public/instruments?page=${pageNum}&pageSize=${SORT_PAGE_SIZE}`
    const sort = SORT_QUERY[mode]
    if (sort) url += `&sort=${sort}`
    if (activeCategoryId) url += `&category_id=${activeCategoryId}`
    if (tenant) url += `&tenant=${tenant}`
    url += `&fields=${HOME_LIST_FIELDS}`
    return url
  }, [baseUrl, tenant, activeCategoryId])

  const readListPage = useCallback(async (pageNum, mode) => {
    const res = await apiFetch(buildListUrl(pageNum, mode))
    const result = await res.json()
    if (result.code !== 20000) throw new Error('list request failed')
    const list = Array.isArray(result.data?.list) ? result.data.list : []
    return { list, total: Number(result.data?.total) || 0 }
  }, [buildListUrl])

  const fetchInstruments = useCallback(async (pageNum = 1, append = false, options = {}) => {
    const mode = options.mode || sortModeRef.current
    const seq = append ? requestSeqRef.current : ++requestSeqRef.current
    const cache = listCacheRef.current
    const cacheKey = homeListCacheKey({ tenant, categoryId: activeCategoryId, sort: SORT_QUERY[mode] || '' })
    try {
      if (append) setLoadingMore(true)
      const { list, total } = await readListPage(pageNum, mode)
      // #3048 R2: drop every stale response, append included. Letting an append
      // from the previous mode/category merge into the new first page shows
      // unsorted (or other-category) rows and poisons the instance cache.
      if (seq !== requestSeqRef.current) return
      if (append && listKeyRef.current !== cacheKey) return
      // #3048 R2: only a page that is actually applied may claim the list
      // identity. A failed or dropped first page must leave the identity of the
      // list still on screen untouched, otherwise its pagination is silently
      // discarded by the append guard above.
      if (!append) listKeyRef.current = cacheKey
      // #2993 D7: a fresh default page means cached payloads may be stale
      // (price/stock changed) → drop every instance snapshot first.
      if (!append && mode === SORT_MODE.DEFAULT) cache.clear()
      // #2993 D6: trim to the card whitelist before it reaches state.
      const pageItems = trimHomeInstruments(normalizeHomeInstrumentPages([list]))
      const merged = append ? mergeInstrumentPages(instrumentsRef.current, pageItems) : pageItems
      instrumentsRef.current = merged
      setInstruments(merged)
      pageRef.current = pageNum
      const more = pageNum * SORT_PAGE_SIZE < total
      hasMoreRef.current = more
      setHasMore(more)
      cache.set(cacheKey, { items: merged, page: pageNum, total, hasMore: more })
    } catch (error) {
      if (options.throwOnError) throw error
    } finally {
      if (append) setLoadingMore(false)
    }
  }, [readListPage, tenant, activeCategoryId])

  const loadMore = useCallback(() => {
    // #3080 D2: same gate as H5 — the scroll path must not paginate the whole
    // library while the category request is still in flight (`loading`) or when
    // the category collection is empty. Only `ready` / `failed` may paginate.
    if (categoryState !== 'ready' && categoryState !== 'failed') return
    if (sortLoadingRef.current) return
    if (!hasMoreRef.current || loadingMoreRef.current) return
    loadingMoreRef.current = true
    fetchInstruments(pageRef.current + 1, true).finally(() => { loadingMoreRef.current = false })
  }, [categoryState, fetchInstruments])

  // #3080: `useDidShow` is a page lifecycle that is registered once, so it must
  // read the LIVE category state / fetcher instead of the first-render closure
  // (otherwise return-to-page keeps the pre-resolution category state and would
  // refetch without the resolved `category_id`).
  const categoryStateRef = useRef(categoryState)
  categoryStateRef.current = categoryState
  const fetchInstrumentsRef = useRef(fetchInstruments)
  fetchInstrumentsRef.current = fetchInstruments

  const fetchBanners = useCallback(async () => {
    try {
      const res = await apiFetch(`${baseUrl}/public/banners`)
      const result = await res.json()
      if (result.code === 20000 && result.data?.list?.length > 0) {
        const list = result.data.list.map(b => ({
          ...b,
          image_url: b.image_url.startsWith('http') ? b.image_url : `${imageBaseUrl}${b.image_url}`
        }))
        setBanners(list)
      } else {
        setBanners([])
      }
    } catch {
      setBanners([])
    }
  }, [baseUrl, imageBaseUrl])

  // #3080 D9: categories / banners / bottom inset are set up once per mount —
  // the list effect below must not re-pull categories on every category switch.
  useEffect(() => {
    fetchCategories()
    fetchBanners()
    measureBottomInset()
  }, [fetchCategories, fetchBanners, measureBottomInset])

  // #3080 D2: gate the list on the resolved category. While the category request
  // is in flight (`loading`) we must not fetch the whole library; `empty` has no
  // category to filter on.
  useEffect(() => {
    if (categoryState === 'loading') return
    if (categoryState === 'empty') {
      setLoading(false)
      return
    }
    fetchInstruments().finally(() => setLoading(false))
  }, [categoryState, activeCategoryId, fetchInstruments])

  // #3080 D8: a category_id that is no longer in the collection falls back to the
  // default category (page state cleared; the router param is left as-is).
  useEffect(() => {
    if (categoryState !== 'ready') return
    if (selectedCategory && !urlCategoryKnown) setSelectedCategory(null)
  }, [categoryState, selectedCategory, urlCategoryKnown])

  // Unmount cleanup (#2223): clear all pending scroll debounce timers.
  useEffect(() => () => {
    if (correctTimerRef.current) clearTimeout(correctTimerRef.current)
    if (scrollTimerRef.current) clearTimeout(scrollTimerRef.current)
    if (blurTimerRef.current) clearTimeout(blurTimerRef.current)
  }, [])

  // switchTab cannot carry query params; restore tenant persisted by the
  // previous tab page (e.g. share-landing from Profile/MyLeases).
  useDidShow(() => {
    try {
      const tp = Taro.getStorageSync('tab_params')
      if (tp?.tenant && !routerParams.tenant) setTenant(tp.tenant)
    } catch {}
    // #2203: 推广二维码落地首页——捕获邀请码（scene=ref=<code> / ref），存本地供注册消费。
    // scene 经 getEnterOptionsSync（tabBar 页扫码入口）优先，兜底 launch/router。
    try {
      const enter = (Taro.getEnterOptionsSync && Taro.getEnterOptionsSync()) || {}
      const launch = (Taro.getLaunchOptionsSync && Taro.getLaunchOptionsSync()) || {}
      const eq = enter.query || {}
      const lq = launch.query || {}
      let code = routerParams.ref || eq.ref || lq.ref || ''
      const scene = routerParams.scene || eq.scene || lq.scene || ''
      if (!code && scene) {
        const decoded = decodeURIComponent(scene)
        if (decoded.startsWith('ref=')) code = decoded.slice(4)
      }
      if (code) {
        storage.setItem('ref_code', code)
        storage.setItem('ref_code_ts', String(Date.now()))
      }
    } catch { /* 捕获失败不影响首页 */ }
    measureBottomInset()
    // First show is covered by the mount effect above. Subsequent shows mean
    // the user returned to the home tab (search/detail/checkout), so refresh
    // the list with the current sort mode without resetting the sort state.
    // #3080: only when the category is resolved — a pending/failed/empty
    // category state must not slip into an unfiltered (全库) request.
    if (!didShowRef.current) {
      didShowRef.current = true
      return
    }
    if (categoryStateRef.current !== 'ready' && categoryStateRef.current !== 'failed') return
    // #2993: returning to the page must never be served by the instance cache
    // (price/stock may have changed) → clear before refetching.
    listCacheRef.current.clear()
    fetchInstrumentsRef.current().catch(() => {})
  })

  useEffect(() => {
    if (!banners.length) return
    const timer = setInterval(() => {
      if (Date.now() - lastSwipeRef.current < 4000) return
      setCurrentBanner(prev => {
        const next = prev >= banners.length ? 0 : prev < banners.length - 1 ? prev + 1 : banners.length
        return next
      })
    }, 4000)
    return () => clearInterval(timer)
  }, [banners.length])

  // Stable callback (#2223): memoized so it does not break the MenuContent memo.
  const handleCategoryChange = useCallback((catId) => {
    setSelectedCategory(catId)
  }, [])

  const resetHomeListScroll = useCallback(() => {
    scrollYRef.current = 0
    setListScrollIntoView('')
    if (Taro.nextTick) Taro.nextTick(() => setListScrollIntoView('home-list-top'))
    else setListScrollIntoView('home-list-top')
  }, [])

  // R7（Rev 3）：提交后打点。weapp 用 Taro.nextTick（无则 setTimeout(0)），
  // 确保 t3 反映「渲染 / SETDATA 完成」，而不是排序同步块内的时刻。
  useEffect(() => {
    if (!renderMarkTick) return undefined
    const perf = perfRef.current
    const mark = () => {
      perf.mark('t3_rendered')
      perf.dump()
    }
    if (Taro && typeof Taro.nextTick === 'function') {
      Taro.nextTick(mark)
    } else {
      setTimeout(mark, 0)
    }
    return undefined
  }, [renderMarkTick])

  const handleSortToggle = useCallback(async () => {
    if (loading || sortLoadingRef.current || instruments.length === 0) return
    const previous = sortModeRef.current
    const next = nextSortMode(previous)
    const perf = perfRef.current
    perf.mark('t0_sort_click')
    sortLoadingRef.current = true
    setSortLoading(true)
    try {
      // #3048 D3: the cache key carries the sort mode, so asc/desc (and the
      // default list) never serve each other's rows.
      const sortValue = SORT_QUERY[next] || ''
      const cached = listCacheRef.current.get(
        homeListCacheKey({ tenant, categoryId: activeCategoryId, sort: sortValue })
      )
      if (cached && Array.isArray(cached.items)) {
        // Cache hit → 0 requests, restore the cached page window as well.
        // #3048 R2: the visible list changes without a request, so bump the
        // sequence here too — an in-flight append from the previous mode must be
        // dropped instead of merging into the cached rows.
        requestSeqRef.current += 1
        listKeyRef.current = homeListCacheKey({ tenant, categoryId: activeCategoryId, sort: sortValue })
        instrumentsRef.current = cached.items
        setInstruments(cached.items)
        pageRef.current = Number(cached.page) || 1
        const more = Boolean(cached.hasMore)
        hasMoreRef.current = more
        setHasMore(more)
      } else {
        await fetchInstruments(1, false, { mode: next, throwOnError: true })
        // #3048 R2: the first page may have been dropped by the sequence guard
        // (a category switch changed the visible list while it was in flight).
        // Committing the label / scroll reset / perf marks then would advertise a
        // sort state that never took effect → only commit when this list identity
        // is the one actually applied.
        if (listKeyRef.current !== homeListCacheKey({
          tenant, categoryId: activeCategoryId, sort: sortValue
        })) return
      }
      perf.mark('t1_pages_loaded')
      perf.mark('t2_sorted')
      sortModeRef.current = next
      setSortMode(next)
      resetHomeListScroll()
      // t3 不在本同步块打点（React 提交发生在此之后），交由提交后 effect + nextTick 打点
      setRenderMarkTick(tick => tick + 1)
    } catch {
      sortModeRef.current = previous
      setSortMode(previous)
      dialog.toast('排序失败，请重试')
    } finally {
      sortLoadingRef.current = false
      setSortLoading(false)
    }
  }, [loading, instruments.length, fetchInstruments, resetHomeListScroll, tenant, activeCategoryId])

  return (
    <View style={{ height: '100vh', width: '100vw', position: 'relative' }}>
      <HomeBannerLayer banners={banners} currentBanner={currentBanner} jumpReset={jumpReset} scrolled={scrolled} normalizedBannerIdx={normalizedBannerIdx} setCurrentBanner={setCurrentBanner} setJumpReset={setJumpReset} nav={nav} />

      {/* Swipe layer — always present (no DOM reflow). z-index drops to 0
          when scrolled so underlying menu receives taps (#1540). */}
      {banners.length > 0 && (
        <View style={{ position: 'absolute', top: 0, left: 0, right: 0, height: 240, zIndex: scrolled ? 0 : 10002 }}
          onTouchStart={(e) => { bannerTouchStartXRef.current = e.touches[0].clientX }}
          onTouchEnd={(e) => {
            const diff = e.changedTouches[0].clientX - bannerTouchStartXRef.current
            if (Math.abs(diff) > 50) {
              lastSwipeRef.current = Date.now()
              if (diff < 0) {
                setCurrentBanner(prev => prev < banners.length - 1 ? prev + 1 : banners.length)
              } else {
                setCurrentBanner(prev => prev > 0 ? prev - 1 : -1)
              }
            } else {
              const currentItem = banners[currentBanner >= 0 && currentBanner < banners.length ? currentBanner : 0]
              if (currentItem?.link_url) nav(currentItem.link_url)
            }
          }}
        />
      )}

      {/* A: Search button — fixed near top, aligned below capsule.
          #2354: must sit ABOVE the swipe layer (10002) or taps in this band are
          swallowed by the banner gesture handler. H5 already uses 10003. */}
      <View style={{ position: 'fixed', left: 0, right: 0, zIndex: 10003, display: 'flex', justifyContent: 'center', top: searchTop, paddingRight: navBar.menuRight ? Math.max(0, navBar.windowWidth - navBar.menuRight + 8) : 0 }}>
        <View onClick={() => nav('/pages-weapp/search/index')} style={{ width: 150, height: Math.max(24, navBar.menuHeight - 2), borderRadius: 999, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 4, paddingTop: 0, paddingBottom: 0, backgroundColor: 'rgba(255,255,255,0.45)', border: '1px solid rgba(255,255,255,0.55)', boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text style={{ fontSize: 14, color: 'rgba(0,0,0,0.75)', textShadow: '0 1px 2px rgba(255,255,255,0.3)' }}>🔍</Text>
          <Text style={{ fontSize: 13, color: 'rgba(0,0,0,0.75)', textShadow: '0 1px 2px rgba(255,255,255,0.3)' }}>搜索乐器</Text>
        </View>
      </View>

      {/* Menu — fixed, follows scroll (top = bannerBottom - min(s, menuTravel)), stops at m.
          List viewport (clip container) starts at m+h, so the menu region
          m..m+h is never overlapped by list cards. */}
        <HomeMenu menuTravel={menuTravel} menuTop={menuTop} bannerBottom={bannerBottom} menuScroll={menuScroll} stickyMenuHeight={stickyMenuHeight} categories={topCategories} selectedCategory={activeCategoryId} categoryState={categoryState} onCategoryChange={handleCategoryChange} catOffsetX={catOffsetX} setCatOffsetX={setCatOffsetX} scrolled={true} subMenuCat={subMenuCat} onSetSubMenuCat={setSubMenuCat} windowWidth={navBar.windowWidth} sortMode={sortMode} sortDisabled={loading || sortLoading || instruments.length === 0} onSortToggle={handleSortToggle} />

      {/* B: clip container — fixed, wraps ScrollView + BottomNav */}
      <View style={{ position: 'fixed', left: 0, right: 0, zIndex: 100, top: contentTop, bottom: 0 }}>
        <ScrollView id="home-scroll" style={{ height: '100%', backgroundColor: 'transparent' }}
          scrollY scrollWithAnimation={false} scrollIntoView={listScrollIntoView || undefined} showScrollbar={false}
          onScroll={e => {
            const newY = e.detail?.scrollTop ?? 0
            scrollYRef.current = newY

            // Blur: show 300ms after scroll starts
            if (newY >= 20 && !blurTimerRef.current) {
              blurTimerRef.current = setTimeout(() => setBlurVisible(true), 300)
            }
            // Hide blur when back near top (< 20px)
            if (newY < 20) {
              if (blurTimerRef.current) { clearTimeout(blurTimerRef.current); blurTimerRef.current = null }
              if (blurVisible) setBlurVisible(false)
            }

            // Menu: follow scroll (capped at menuTravel so it stops at menuTop).
            // Sync immediately — list viewport clips at m+h so cards can never
            // enter the menu region; no swap animation needed.
            const ms = Math.min(newY, menuTravel)
            if (ms !== menuScrollRef.current) { menuScrollRef.current = ms; setMenuScroll(ms) }

            // Scroll-end correction (#2223): the final sampled event can be
            // coalesced/lost (fast fling back to top, list reset) leaving
            // menuScroll stuck mid-way with no further events. Re-read the real
            // scrollTop after settle and clamp with the same formula.
            if (correctTimerRef.current) clearTimeout(correctTimerRef.current)
            correctTimerRef.current = setTimeout(() => {
              Taro.createSelectorQuery().select('#home-scroll').scrollOffset(res => {
                const oy = res?.scrollTop
                const realY = typeof oy === 'number' ? oy : scrollYRef.current
                const cs = Math.min(realY, menuTravel)
                if (cs !== menuScrollRef.current) { menuScrollRef.current = cs; setMenuScroll(cs) }
              }).exec()
            }, 120)

            // Search, dots: debounced after scroll stops
            if (scrollTimerRef.current) clearTimeout(scrollTimerRef.current)
            scrollTimerRef.current = setTimeout(() => {
            const ns = scrollYRef.current > 50
            if (ns !== scrolledRef.current) { scrolledRef.current = ns; setScrolled(ns) }
            }, 500)

            // Infinite scroll (#2139): near list end → load next page.
            // #2343: no fixed bottom spacer; threshold is measured against the
            // real scroll height minus LOAD_MORE_THRESHOLD.
            const sh = e.detail?.scrollHeight ?? 0
            if (shouldLoadMore({ scrollTop: newY, viewportHeight, scrollHeight: sh })) loadMore()
          }}>
          <View style={{ minHeight: computeContentMinHeight(viewportHeight), boxSizing: 'border-box', paddingBottom: bottomInset }}>
          <View id="home-list-top" style={{ height: `${menuTravel}px` }}></View>

        <View style={{ paddingLeft: 16, paddingRight: 16, paddingTop: 16, paddingBottom: 80 }}>
        <HomeInstrumentList loading={loading} instruments={instruments} tenant={tenant} nav={nav} emptyText={categoryState === 'empty' ? '暂无分类' : activeCategoryId ? '该分类暂无可用乐器' : '暂无乐器'} />
        </View>
        {/* Footer: fixed height + opacity (no && conditional — #1540 anti-rebound) */}
        <View style={{ height: 24, display: 'flex', alignItems: 'center', justifyContent: 'center', opacity: (instruments.length > 0 && (loadingMore || !hasMore)) ? 1 : 0 }}>
          <Text style={{ color: 'rgba(255,255,255,0.6)', fontSize: 12 }}>
            {loadingMore ? '加载中…' : '已全部加载'}
          </Text>
        </View>
          </View>
      </ScrollView>
      {/* #2962：员工身份不渲染购物车入口（顾客/游客可见）。 */}
      {!isStaff && (
      <View data-testid="home-cart-entry" onClick={handleCartClick} style={{ position: 'fixed', bottom: 96 + safeBottom, right: 16, backgroundColor: '#002140', padding: 12, borderRadius: 999, boxShadow: '0 4px 6px rgba(0,0,0,0.1)', zIndex: 50 }}>
        <Text style={{ fontSize: 20 }}>🛒</Text>
        {cartItemCount > 0 && (
          <Text style={{ position: 'absolute', top: -4, right: -4, backgroundColor: '#ef4444', color: '#fff', fontSize: 10, width: 20, height: 20, borderRadius: 999, display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 'bold' }}>
            {cartItemCount}
          </Text>
        )}
      </View>
      )}
      <BottomNav active="home" tenant={tenant} />
    </View>
    </View>
  )
}

// #2223：memo 化——滚动帧仅更新 HomeMenu 外层 top，跳过整排分类 Text 的重渲染
const MenuContent = memo(function MenuContent({ categories, selectedCategory, categoryState = 'ready', onCategoryChange, catOffsetX, setCatOffsetX, scrolled, subMenuCat, onSetSubMenuCat, windowWidth = 375, sortMode = SORT_MODE.DEFAULT, sortDisabled, onSortToggle }) {
  // #3080 D5/D7: 顶部分类行不再有硬编码的「全部」，首项即第一个一级分类。
  // 二级菜单里的「全部」（父分类）保留（D4）。
  const items = categories || []
  const localTouchRef = useRef({ x: 0, offset: 0, dragged: false })

  const displayItems = subMenuCat
    ? [{ id: '__back__', name: '← 返回' }, { id: subMenuCat.id, name: '全部', sub_categories: [] }, ...(subMenuCat.sub_categories || [])]
    : items

  // Estimate item width from text length (fontSize 18, CJK ≈ 18px, ASCII ≈ 10px)
  // + 12px horizontal padding + 32px marginRight — replaces the hardcoded
  // 120px/item and 375px screen width that left the last item unreachable (#1667).
  const estimateWidth = (name) => {
    let w = 0
    for (const ch of String(name || '')) {
      w += ch.charCodeAt(0) > 255 ? 18 : 10
    }
    return w + 44
  }
  const totalWidth = displayItems.reduce((sum, it) => sum + estimateWidth(it.name), 0)
  const availWidth = computeMenuAvailWidth(windowWidth)
  const maxOffset = Math.min(0, -(totalWidth - availWidth))

  const handleItemClick = (item) => {
    if (item.id === '__back__') {
      onSetSubMenuCat(null)
      setCatOffsetX(0)
      return
    }
    const cat = categories.find(c => c.id === item.id)
    if (!subMenuCat && cat && (cat.sub_categories || []).length > 0) {
      onCategoryChange(cat.id)
      onSetSubMenuCat(cat)
      setCatOffsetX(0)
    } else {
      onCategoryChange(item.id)
    }
  }

  const stopSortTouch = (e) => {
    if (e && e.stopPropagation) e.stopPropagation()
  }

  return (
    <View style={{ width: '100%', height: 48, boxSizing: 'border-box', overflow: 'hidden', position: 'relative', display: 'flex', alignItems: 'center', paddingLeft: 16, paddingRight: 16, backgroundColor: 'rgba(0,0,0,0.2)' }}>
      <View
        style={{ width: availWidth, overflow: 'hidden' }}
        onTouchStart={e => {
          localTouchRef.current = { x: e.touches[0].clientX, offset: catOffsetX, dragged: false }
        }}
        onTouchMove={e => {
          const dx = e.touches[0].clientX - localTouchRef.current.x
          if (Math.abs(dx) > 5) {
            localTouchRef.current.dragged = true
            setCatOffsetX(Math.min(0, Math.max(localTouchRef.current.offset + dx, maxOffset)))
          }
        }}
      >
        {categoryState === 'loading' ? (
          // #3080 D2: 分类未就绪 → 4 根灰条占位（不发乐器请求）。外层 48px 不变。
          <View data-testid="home-category-skeleton" style={{ display: 'flex', alignItems: 'center', height: '100%' }}>
            {Array(4).fill(0).map((_, i) => (
              <View
                key={i}
                data-testid="home-category-skeleton-bar"
                style={{ width: 72, height: 16, borderRadius: 8, backgroundColor: 'rgba(255,255,255,0.28)', marginRight: 12 }}
              />
            ))}
          </View>
        ) : categoryState === 'failed' ? (
          // #3080 D6: 分类请求失败 → 回退全库 + 轻提示，列表照常可用。
          <Text data-testid="home-category-failed" style={{ fontSize: 12, color: 'rgba(255,255,255,0.85)', textShadow: '0 1px 4px rgba(0,0,0,0.6)' }}>
            分类加载失败
          </Text>
        ) : (
        <View style={{ display: 'inline-flex', alignItems: 'center', whiteSpace: 'nowrap', transform: `translateX(${catOffsetX}px)` }}>
          {displayItems.map(item => (
            <Text
              key={item.id}
              style={{
                fontSize: 18,
                whiteSpace: 'nowrap',
                textShadow: '0 1px 4px rgba(0,0,0,0.6)',
                marginRight: 32,
                paddingLeft: 6,
                paddingRight: 6,
                paddingTop: 10,
                paddingBottom: 10,
                fontWeight: selectedCategory === item.id ? '900' : '700',
                borderBottom: selectedCategory === item.id ? '2px solid #fff' : 'none',
                color: item.id === '__back__' ? 'rgba(255,255,255,0.6)' : selectedCategory === item.id ? '#fff' : 'rgba(255,255,255,0.8)'
              }}
              onClick={() => {
                handleItemClick(item)
              }}
            >
              {item.name}
            </Text>
          ))}
        </View>
        )}
      </View>
      <View
        onTouchStart={stopSortTouch}
        onTouchMove={stopSortTouch}
        onClick={sortDisabled ? undefined : onSortToggle}
        style={{
          position: 'absolute',
          right: 8,
          top: '50%',
          transform: 'translateY(-50%)',
          width: 52,
          height: 32,
          borderRadius: 999,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          backgroundColor: 'rgba(255,255,255,0.18)',
          border: '1px solid rgba(255,255,255,0.35)',
          zIndex: 2,
          opacity: sortDisabled ? 0.5 : 1,
        }}
      >
        <Text style={{ fontSize: 12, lineHeight: '16px', fontWeight: '900', color: '#fff', textShadow: '0 1px 4px rgba(0,0,0,0.6)' }}>
          {SORT_LABEL[sortMode] || SORT_LABEL[SORT_MODE.DEFAULT]}
        </Text>
      </View>
    </View>
  )
})

const HomeMenu = memo(function HomeMenu({ menuTravel, menuTop, bannerBottom, menuScroll, stickyMenuHeight, categories, selectedCategory, categoryState, onCategoryChange, catOffsetX, setCatOffsetX, scrolled, subMenuCat, onSetSubMenuCat, windowWidth, sortMode, sortDisabled, onSortToggle }) {
  const top = menuTravel === 0 ? `${menuTop}px` : `${Math.max(0, bannerBottom - menuScroll)}px`
  return (
    <View style={{ position: 'fixed', left: 0, right: 0, zIndex: 10002, backgroundColor: 'transparent', top, height: stickyMenuHeight, overflow: 'hidden' }}>
      <MenuContent categories={categories} selectedCategory={selectedCategory} categoryState={categoryState} onCategoryChange={onCategoryChange} catOffsetX={catOffsetX} setCatOffsetX={setCatOffsetX} scrolled={scrolled} subMenuCat={subMenuCat} onSetSubMenuCat={onSetSubMenuCat} windowWidth={windowWidth} sortMode={sortMode} sortDisabled={sortDisabled} onSortToggle={onSortToggle} />
    </View>
  )
})

// #2066：Banner 层 memo——滚动帧（menuScroll 高频 setState）跳过该大子树重渲染
const HomeBannerLayer = memo(function HomeBannerLayer({ banners, currentBanner, jumpReset, scrolled, normalizedBannerIdx, setCurrentBanner, setJumpReset, nav }) {
  return (
    <>
      {/* Z=0: Carousel — original visible on top, blur replaces on scroll */}
      <View style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, zIndex: 0, backgroundColor: banners.length === 0 ? '#915F38' : 'transparent' }}>
        {/* Original carousel */}
        <View style={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0, opacity: scrolled ? 0 : 1, transition: 'opacity 0.3s' }}>
        {banners.length > 0 && (
          <View style={{ display: 'flex', flexDirection: 'column', height: '100%' }}>
            {/* Image track: 220px clipped */}
            <View style={{ flex: 1 }}>
              <View style={{ display: 'flex', flexDirection: 'row', height: '100%', width: `${(banners.length + 2) * 100}%`, transform: `translateX(-${(currentBanner + 1) * (100 / (banners.length + 2))}%)`, transition: jumpReset ? 'none' : 'transform 0.5s ease-in-out' }}
                onTransitionEnd={() => {
                  if (currentBanner === -1) {
                    setJumpReset(true)
                    setCurrentBanner(banners.length - 1)
                    setTimeout(() => setJumpReset(false), 50)
                  } else if (currentBanner === banners.length) {
                    setJumpReset(true)
                    setCurrentBanner(0)
                    setTimeout(() => setJumpReset(false), 50)
                  }
                }}>
                {banners.length > 0 && (
                  <View key="clone-last" style={{ height: '100%', width: `${100 / (banners.length + 2)}%`, backgroundColor: banners[banners.length - 1].bg_color || '#915F38' }}>
                    <BannerImage src={banners[banners.length - 1].image_url} aspectRatio={banners[banners.length - 1].aspect_ratio} />
                  </View>
                )}
                {banners.map((item, i) => (
                  <View key={i} style={{ height: '100%', width: `${100 / (banners.length + 2)}%`, backgroundColor: item.bg_color || '#915F38' }} onClick={() => item.link_url && nav(item.link_url)}>
                    <BannerImage src={item.image_url} aspectRatio={item.aspect_ratio} />
                    {item.title ? (
                      <View style={{ position: 'absolute', bottom: 0, left: 0, right: 0, backgroundColor: 'rgba(0,0,0,0.4)', paddingLeft: 16, paddingRight: 16, paddingTop: 8, paddingBottom: 8 }}>
                        <Text style={{ color: '#fff', fontSize: 14 }}>{item.title}</Text>
                      </View>
                    ) : null}
                  </View>
                ))}
                {banners.length > 0 && (
                  <View key="clone-first" style={{ height: '100%', width: `${100 / (banners.length + 2)}%`, backgroundColor: banners[0].bg_color || '#915F38' }}>
                    <BannerImage src={banners[0].image_url} aspectRatio={banners[0].aspect_ratio} />
                  </View>
                )}
              </View>
            </View>
          </View>
        )}
        {banners.length === 0 && (
          <View style={{ width: '100%', height: '100%', backgroundColor: '#915F38' }} />
        )}
      </View>

      <View style={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0, opacity: scrolled ? 1 : 0, transition: 'opacity 0.3s', backgroundColor: banners.length > 0 ? (banners[normalizedBannerIdx]?.bg_color || '#915F38') : 'transparent' }}>
        {banners.length > 0 && (
            <BannerImage src={blurUrl(banners[normalizedBannerIdx]?.image_url)} aspectRatio={banners[normalizedBannerIdx]?.aspect_ratio} />
        )}
      </View>
    </View>

      {/* Carousel dots — fade on scroll */}
        <View style={{ position: 'absolute', left: 0, right: 0, zIndex: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', bottom: 8, opacity: scrolled ? 0 : 1 }}>
          <View style={{ display: 'flex', alignItems: 'center' }}>
            {(banners.length > 0 ? banners : Array.from({ length: 3 })).map((_, i) => {
              const r = currentBanner < 0 ? banners.length - 1 : currentBanner >= banners.length ? 0 : currentBanner
              return <View key={i} style={{
                width: i === r ? 12 : 6,
                height: 6,
                borderRadius: 999,
                backgroundColor: i === r ? '#fff' : 'rgba(255,255,255,0.4)',
                marginLeft: i > 0 ? 6 : 0
              }} />
            })}
          </View>
        </View>

    </>
  )
})

// #2066：乐器列表 memo——滚动帧跳过 InstrumentCard 列表重渲染
const HomeInstrumentList = memo(function HomeInstrumentList({ loading, instruments, tenant, nav, emptyText = '暂无乐器' }) {
  return (
    <>
        {loading ? (
          Array(3).fill(0).map((_, i) => (
            <View key={i} style={{ backgroundColor: '#fff', borderRadius: 16, padding: 12, display: 'flex', boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', marginBottom: 16 }}>
              <View style={{ width: 80, height: 80, backgroundColor: '#e4e4e7', borderRadius: 12, flexShrink: 0 }}>
                <View style={{ width: 80, height: 80, backgroundColor: '#d4d4d8', borderRadius: 12 }} />
              </View>
              <View style={{ flex: '1 1 0%', marginLeft: 12 }}>
                <View style={{ height: 20, backgroundColor: '#e4e4e7', borderRadius: 4, width: '75%', marginBottom: 8 }} />
                <View style={{ height: 16, backgroundColor: '#e4e4e7', borderRadius: 4, width: '50%' }} />
              </View>
            </View>
          ))
        ) : instruments.length > 0 ? (
          instruments.map(instrument => (
            <InstrumentCard
              key={instrument.id}
              instrument={instrument}
              onClick={() => { const url = tenant ? `/pages-weapp/detail/index?id=${instrument.id}&tenant=${tenant}` : `/pages-weapp/detail/index?id=${instrument.id}`; nav(url) }}
            />
          ))
        ) : (
          <View style={{ textAlign: 'center', paddingTop: 64, paddingBottom: 64, color: 'rgba(255,255,255,0.6)' }}>
            <Text style={{ fontSize: 48, marginBottom: 16 }}>🎵</Text>
            <Text style={{ fontSize: 18 }}>{emptyText}</Text>
          </View>
        )}
    </>
  )
})
