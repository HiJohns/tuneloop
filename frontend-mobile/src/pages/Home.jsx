import { useState, useEffect, useCallback, useRef } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { View, Text, Image, ScrollView } from '@tarojs/components'
import { apiFetch, getToken, getCartKey, redirectToLogin } from '../services/api'
import { dialog, env, getWindowSize, storage, session } from '../platform'
import { isStaffRole } from '../utils/role'
import {
  SORT_MODE,
  SORT_LABEL,
  SORT_PAGE_SIZE,
  nextSortMode,
  computeMenuAvailWidth,
  getHomeDisplayPrice,
  normalizeHomeInstrumentPages,
  planPriceFetchPages,
  sortHomeInstruments,
  trimHomeInstruments,
} from '../utils/homeSort'
import { createHomeListCache, homeListCacheKey } from '../utils/homeListCache'
import { createHomePerfMeter, isHomePerfEnabled } from '../utils/homePerf'
import BottomNav from '../components/BottomNav'

const PAGE_SIZE = 50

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

function InstrumentCard({ instrument, onClick }) {
  const images = parseImages(instrument.images)
  // #1842/#2355: 卡片价格 = 阶梯最低日均价（元）+「起」；无 pricing 时回退
  // daily_rate_cents 基准日租（不加「起」）。排序复用同一 helper。
  const { value: priceValue, showFrom } = getHomeDisplayPrice(instrument)
  const priceDisplay = priceValue ?? 0
  const levelName = instrument.level_name || ''
  const thumb = instrument.cover_image || instrument.thumbnail || images[0] || INSTRUMENT_PLACEHOLDER

  const levelBg = levelName.includes('大师') ? '#8A2BE2'
    : levelName.includes('专业') ? '#0084FF'
    : levelName.includes('入门') ? '#FF6B00'
    : '#71717a'

  return (
    <View className="bg-white rounded-2xl p-3 flex items-center shadow-md w-full" onClick={onClick}>
      <View className="w-20 h-20 bg-zinc-50 rounded-xl overflow-hidden flex-shrink-0 flex items-center justify-center">
        <Image src={thumb} className=" object-contain" />
      </View>
      <View className="flex-1 ml-3 h-20 flex justify-between items-start pr-4 overflow-hidden">
        <View className="flex flex-col h-full justify-between py-0.5 min-w-0 flex-1" style={{ gap: 4 }}>
          <View className="w-full min-w-0">
            <Text className="block font-black text-black tracking-wide truncate">{instrument.name || instrument.sn}</Text>
            <Text className="block text-sm text-zinc-500 font-bold truncate">{instrument.category_name}</Text>
          </View>
          {levelName && (
            <View className="inline-block text-white text-sm px-2.5 py-0.5 rounded-full font-black self-start shadow-sm -mt-0.5" style={{ backgroundColor: levelBg }}>
              {levelName}
            </View>
          )}
        </View>
        <View className="h-full flex flex-col justify-end text-right self-end ml-2 flex-shrink-0 whitespace-nowrap">
          {instrument.stock_status === 'available' ? (
            <Text className="font-black tracking-tight" style={{ color: '#C21838' , fontSize: 26}}>
              {priceDisplay}<Text className="text-base font-bold" style={{ color: '#C21838', opacity: 0.7 }}>{showFrom ? '/日起' : '/日'}</Text>
            </Text>
          ) : (
            <Text className="text-zinc-400 font-bold text-base">租赁中</Text>
          )}
        </View>
      </View>
    </View>
  )
}

export default function Home() {
  const navigate = useNavigate()
  const [searchParams, setSearchParams] = useSearchParams()
  const tenant = searchParams.get('tenant')
  const categoryFromUrl = searchParams.get('category_id') || null

  const [categories, setCategories] = useState([])
  const [instruments, setInstruments] = useState([])
  const [loading, setLoading] = useState(true)
  const [loadingMore, setLoadingMore] = useState(false)
  const [hasMore, setHasMore] = useState(true)
  const [selectedCategory, setSelectedCategory] = useState(categoryFromUrl)
  const [sortMode, setSortMode] = useState(SORT_MODE.DEFAULT)
  const [sortLoading, setSortLoading] = useState(false)
  const pageRef = useRef(1)
  const hasMoreRef = useRef(true)
  const loadingMoreRef = useRef(false)
  const sortLoadingRef = useRef(false)
  const sortModeRef = useRef(SORT_MODE.DEFAULT)
  const fullInstrumentsRef = useRef([])
  const requestSeqRef = useRef(0)
  // #2993 D4: cache lives on the component instance (not module scope) so a
  // remount on H5 naturally drops it, while weapp's keep-alive tab page clears
  // it in `useDidShow` (return-to-page must never be served stale data).
  const listCacheRef = useRef(null)
  if (!listCacheRef.current) listCacheRef.current = createHomeListCache()
  // #2993 D8: timing marks are off unless `storage.home_perf === '1'`.
  const perfRef = useRef(null)
  if (!perfRef.current) perfRef.current = createHomePerfMeter(isHomePerfEnabled(storage))
  // R7（Rev 3）：t3 必须落在提交之后 —— 用 state 触发 effect，再在 rAF 里打点。
  const [renderMarkTick, setRenderMarkTick] = useState(0)
  const listScrollRef = useRef(null)
  const viewportHeight = getWindowSize().height - 142
  const [banners, setBanners] = useState([])
  const [currentBanner, setCurrentBanner] = useState(0)
  const [jumpReset, setJumpReset] = useState(false)
  const [catOffsetX, setCatOffsetX] = useState(0)
  const [scrollY, setScrollY] = useState(0)
  const scrolled = scrollY > 50
  const menuScroll = Math.min(scrollY, 140)
  const topCategories = categories.filter(c => !c.parent_id).map(cat => ({
    ...cat,
    sub_categories: categories.filter(c => c.parent_id === cat.id).sort((a, b) => (a.sort ?? 0) - (b.sort ?? 0))
  }))
  const catTouchStartRef = useRef({ x: 0, offset: 0 })
  const bannerTouchStartXRef = useRef(0)
  const lastSwipeRef = useRef(0)

  const baseUrl = env.apiBaseUrl
  const imageBaseUrl = baseUrl.replace(/\/api$/, '')
  const cartItemCount = (() => {
    try {
      const d = storage.getJSON(getCartKey(), {items: []})
      return d.items?.length || 0
    } catch { return 0 }
  })()

  // #2962：购物车是顾客域功能；员工身份（isStaffRole，JWT oid/tid/role）不渲染入口。
  // 判定口径统一走 utils/role.js，不读 /users/me 的 role 快照（缓存可能滞后）。
  const isStaff = isStaffRole()

  const handleCartClick = () => {
    if (isStaff) return
    const token = getToken()
    if (!token) {
      session.setItem('post_auth_redirect', '/cart')
      redirectToLogin('checkout')
      return
    }
    navigate('/cart')
  }

  const fetchCategories = useCallback(async () => {
    try {
      const res = await apiFetch(`${baseUrl}/public/categories${tenant ? `?tenant=${tenant}` : ''}`)
      const result = await res.json()
      if (result.code === 20000) {
        setCategories(result.data?.list || [])
      }
    } catch {}
  }, [baseUrl, tenant])

  const fetchDefaultPage = useCallback(async (pageNum = 1, append = false, throwOnError = false) => {
    const seq = append ? requestSeqRef.current : ++requestSeqRef.current
    try {
      if (append) setLoadingMore(true)
      let url = `${baseUrl}/public/instruments?page=${pageNum}&pageSize=${PAGE_SIZE}`
      if (selectedCategory) url += `&category_id=${selectedCategory}`
      if (tenant) url += `&tenant=${tenant}`
      const res = await apiFetch(url)
      const result = await res.json()
      if (result.code !== 20000) throw new Error('list request failed')
      if (seq !== requestSeqRef.current) return
      // #2993 D7: a fresh default page means the price-mode snapshot may be
      // stale (price/stock changed) → drop the instance cache.
      listCacheRef.current.clear()
      const list = (result.data?.list || []).filter(i => i.stock_status !== 'archived' && i.stock_status !== 'lost')
      setInstruments(prev => {
        if (!append) return list
        const seen = new Set(prev.map(i => i.id))
        return [...prev, ...list.filter(i => !seen.has(i.id))]
      })
      if (!append) fullInstrumentsRef.current = []
      pageRef.current = pageNum
      const total = result.data?.total || 0
      const more = pageNum * PAGE_SIZE < total
      hasMoreRef.current = more
      setHasMore(more)
    } catch (error) {
      if (throwOnError) throw error
    } finally {
      if (append) setLoadingMore(false)
    }
  }, [baseUrl, tenant, selectedCategory])

  const fetchAllSorted = useCallback(async () => {
    const seq = ++requestSeqRef.current
    const cache = listCacheRef.current
    const cacheKey = homeListCacheKey({ tenant, categoryId: selectedCategory })
    // #2993 D5: cache hit = 0 requests (TTL 60s, LRU 3, key = tenant|category_id).
    const cached = cache.get(cacheKey)
    if (cached) return cached

    const buildUrl = (page) => {
      let url = `${baseUrl}/public/instruments?page=${page}&pageSize=${SORT_PAGE_SIZE}`
      if (selectedCategory) url += `&category_id=${selectedCategory}`
      if (tenant) url += `&tenant=${tenant}`
      return url
    }
    const readPage = async (page) => {
      const res = await apiFetch(buildUrl(page))
      const result = await res.json()
      if (result.code !== 20000) throw new Error('list request failed')
      const list = Array.isArray(result.data?.list) ? result.data.list : []
      return { list, total: Number(result.data?.total) || 0 }
    }

    // #2993 D2: page 1 stays serial (it carries `total`), the remaining pages
    // are fetched concurrently → 3 serial rounds become 2.
    const first = await readPage(1)
    if (first.list.length === 0 && first.total > 0) throw new Error('incomplete list')
    const { pages, truncated } = planPriceFetchPages({
      total: first.total,
      pageSize: SORT_PAGE_SIZE,
      firstPageCount: first.list.length,
    })
    if (truncated) throw new Error('too many pages')

    const rest = pages.length > 0 ? await Promise.all(pages.map(page => readPage(page))) : []
    const allPages = [first.list, ...rest.map(entry => entry.list)]
    const received = allPages.reduce((sum, list) => sum + list.length, 0)
    if (received < first.total) throw new Error('incomplete list')
    if (seq !== requestSeqRef.current) return null
    // #2993 D6: trim to the card whitelist before it reaches state.
    const trimmed = trimHomeInstruments(normalizeHomeInstrumentPages(allPages))
    cache.set(cacheKey, trimmed)
    return trimmed
  }, [baseUrl, tenant, selectedCategory])

  const fetchInstruments = useCallback(async (pageNum = 1, append = false, options = {}) => {
    const mode = options.mode || sortModeRef.current
    if (mode !== SORT_MODE.DEFAULT) {
      if (append) return
      try {
        const all = await fetchAllSorted()
        if (!all) return
        fullInstrumentsRef.current = all
        setInstruments(sortHomeInstruments(all, mode))
        hasMoreRef.current = false
        setHasMore(false)
      } catch (error) {
        if (options.throwOnError) throw error
        dialog.toast('排序失败，请重试')
      }
      return
    }
    await fetchDefaultPage(pageNum, append, options.throwOnError)
  }, [fetchAllSorted, fetchDefaultPage])

  const loadMore = useCallback(() => {
    if (sortModeRef.current !== SORT_MODE.DEFAULT || sortLoadingRef.current) return
    if (!hasMoreRef.current || loadingMoreRef.current) return
    loadingMoreRef.current = true
    fetchInstruments(pageRef.current + 1, true).finally(() => { loadingMoreRef.current = false })
  }, [fetchInstruments])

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

  useEffect(() => {
    fetchCategories()
    fetchInstruments().finally(() => setLoading(false))
    fetchBanners()
  }, [fetchCategories, fetchInstruments, fetchBanners])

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

  useEffect(() => {
    const urlCat = searchParams.get('category_id') || null
    if (urlCat !== selectedCategory) {
      setSelectedCategory(urlCat)
    }
  }, [searchParams.get('category_id')])

  const handleCategoryChange = (catId) => {
    setSelectedCategory(catId)
    const params = new URLSearchParams(searchParams)
    if (catId) {
      params.set('category_id', catId)
    } else {
      params.delete('category_id')
    }
    setSearchParams(params)
  }

  // R7（Rev 3）：提交后打点。useEffect 在 DOM 提交后执行，rAF 再等一帧，
  // 确保 t3 反映「渲染完成」，而不是排序同步块内的时刻。
  useEffect(() => {
    if (!renderMarkTick) return undefined
    const perf = perfRef.current
    const mark = () => {
      perf.mark('t3_rendered')
      perf.dump()
    }
    if (typeof requestAnimationFrame === 'function') {
      const raf = requestAnimationFrame(mark)
      return () => { if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(raf) }
    }
    mark()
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
      if (next === SORT_MODE.ASC) {
        const all = await fetchAllSorted()
        if (!all) return
        perf.mark('t1_pages_loaded')
        fullInstrumentsRef.current = all
        setInstruments(sortHomeInstruments(all, SORT_MODE.ASC))
        perf.mark('t2_sorted')
        hasMoreRef.current = false
        setHasMore(false)
      } else if (next === SORT_MODE.DESC) {
        let all = fullInstrumentsRef.current
        if (!all.length) {
          all = await fetchAllSorted()
          if (!all) return
          fullInstrumentsRef.current = all
        }
        perf.mark('t1_pages_loaded')
        setInstruments(sortHomeInstruments(all, SORT_MODE.DESC))
        perf.mark('t2_sorted')
        hasMoreRef.current = false
        setHasMore(false)
      } else {
        await fetchDefaultPage(1, false, true)
        perf.mark('t1_pages_loaded')
        perf.mark('t2_sorted')
      }
      sortModeRef.current = next
      setSortMode(next)
      if (listScrollRef.current) listScrollRef.current.scrollTop = 0
      setScrollY(0)
      // t3 不在本同步块打点（React 提交发生在此之后），交由提交后 effect + rAF 打点
      setRenderMarkTick(tick => tick + 1)
    } catch {
      sortModeRef.current = previous
      setSortMode(previous)
      dialog.toast('排序失败，请重试')
    } finally {
      sortLoadingRef.current = false
      setSortLoading(false)
    }
  }, [loading, instruments.length, fetchAllSorted, fetchDefaultPage])

  const navigateToCategory = (catId) => {
    const url = tenant ? `/instruments?category_id=${catId}&tenant=${tenant}` : `/instruments?category_id=${catId}`
    navigate(url)
  }

  return (
    <View className="h-screen w-screen overflow-hidden flex flex-col relative antialiased">
      {/* Z=0: Full-screen carousel background */}
      <View className="fixed inset-0 w-full h-full z-0">
        {banners.length > 0 && (
          <View className="flex flex-row h-full" style={{
            width: `${(banners.length + 2) * 100}%`,
            transform: `translateX(-${(currentBanner + 1) * (100 / (banners.length + 2))}%)`,
            transition: jumpReset ? 'none' : 'transform 0.5s ease-in-out'
          }}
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
              <View key="clone-last" className="h-full" style={{ width: `${100 / (banners.length + 2)}%`, backgroundColor: banners[banners.length - 1].bg_color || '#915F38' }}>
                <Image src={banners[banners.length - 1].image_url} className="w-full h-full object-contain object-top" mode="aspectFill" />
              </View>
            )}
            {banners.map((item, i) => (
              <View
                key={i}
                className="h-full"
                style={{
                  width: `${100 / (banners.length + 2)}%`,
                  backgroundColor: item.bg_color || '#915F38'
                }}
                onClick={() => item.link_url && navigate(item.link_url)}
              >
                <Image
                  src={item.image_url}
                  className="w-full h-full object-contain object-top"
                  mode="aspectFill"
                />
                {item.title ? (
                  <View className="absolute bottom-0 left-0 right-0 px-4 py-2" style={{ backgroundColor: 'rgba(0,0,0,0.4)' }}>
                    <Text className="text-white text-sm">{item.title}</Text>
                  </View>
                ) : null}
              </View>
            ))}
            {banners.length > 0 && (
              <View key="clone-first" className="h-full" style={{ width: `${100 / (banners.length + 2)}%`, backgroundColor: banners[0].bg_color || '#915F38' }}>
                <Image src={banners[0].image_url} className="w-full h-full object-contain object-top" mode="aspectFill" />
              </View>
            )}
          </View>
        )}
      </View>

      {/* Carousel dots — hide on scroll */}
      {!scrolled && (
        <View className="absolute left-0 right-0 flex items-center justify-center" style={{ bottom: 8 , zIndex: 40}}>
          <View className="flex items-center" style={{ gap: 6 }}>
            {(banners.length > 0 ? banners : Array.from({ length: 3 })).map((_, i) => {
              const r = currentBanner < 0 ? banners.length - 1 : currentBanner >= banners.length ? 0 : currentBanner
              return <View key={i} className={`${i === r ? 'w-3' : 'w-1.5'} h-1.5 rounded-full ${i === r ? 'bg-white' : ''}`} style={i !== r ? { backgroundColor: 'rgba(255,255,255,0.4)' } : undefined} />
            })}
          </View>
        </View>
      )}

        {/* Swipe layer — intercepts touch and mouse over the banner area.
            z drops to 0 once scrolled so the fixed menu becomes clickable (#1572). */}
        {banners.length > 0 && (
          <View className={`absolute top-0 left-0 right-0 ${scrolled ? 'z-0' : ''}`} style={{ height: 240 , zIndex: 10002}}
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
                if (currentItem?.link_url) navigate(currentItem.link_url)
              }
            }}
            onMouseDownCapture={(e) => { bannerTouchStartXRef.current = e.clientX }}
            onMouseUp={(e) => {
              const diff = e.clientX - bannerTouchStartXRef.current
              if (Math.abs(diff) > 50) {
                lastSwipeRef.current = Date.now()
                if (diff < 0) {
                  setCurrentBanner(prev => prev < banners.length - 1 ? prev + 1 : banners.length)
                } else {
                  setCurrentBanner(prev => prev > 0 ? prev - 1 : -1)
                }
              }
            }}
          />
        )}

      {/* E layer: frosted backdrop — transparent→blurs carousel on scroll */}
      <View className={`fixed inset-0 transition-all duration-500 ${scrolled ? '' : 'bg-transparent'}`}
        style={scrolled ? { backdropFilter: 'blur(12px)', WebkitBackdropFilter: 'blur(12px)' } : {}}
      />

      {/* A: Search bar — fixed above carousel, clickable pill to /search */}
      <View className="fixed left-0 right-0 flex items-center justify-center" style={{ top: '16px' , zIndex: 10003}}>
        <View onClick={() => navigate('/search')} className="rounded-full flex items-center px-4 cursor-pointer"
          style={{ backgroundColor: 'rgba(255,255,255,0.7)', border: '1px solid rgba(255,255,255,0.5)', paddingTop: 6, paddingBottom: 6, width: '30%' }}
        >
          <Text className="text-sm mr-2" style={{ color: '#fff' }}>🔍</Text>
          <Text className="text-xs" style={{ color: '#fff' }}>搜索乐器...</Text>
        </View>
      </View>

      {/* Menu — fixed, follows scroll (top = 242 - min(s,140)), stops at 102px.
          inline zIndex (Tailwind arbitrary z-[x] rules are not emitted) so it
          stays above the clip layer and is always clickable. */}
      <View className="fixed left-0 right-0 bg-transparent" style={{ top: `${242 - menuScroll}px`, zIndex: 10004 }}>
        <MenuContent categories={topCategories} selectedCategory={selectedCategory} onCategoryChange={handleCategoryChange} catOffsetX={catOffsetX} setCatOffsetX={setCatOffsetX} scrolled={true} sortMode={sortMode} sortDisabled={loading || sortLoading || instruments.length === 0} onSortToggle={handleSortToggle} />
      </View>

      {/* B: clip layer — wraps both ScrollView and BottomNav, overflow:hidden clips at edges */}
       <View className="fixed left-0 right-0 flex flex-col" style={{ top: '142px', bottom: 0, overflow: 'hidden' , zIndex: 100}}>
        <ScrollView ref={listScrollRef} className="flex-1 min-h-0 overflow-y-auto bg-transparent"
          scrollY scrollWithAnimation enhanced showScrollbar={false}
          onScroll={e => {
            const top = e.detail?.scrollTop ?? e.target?.scrollTop ?? 0
            setScrollY(top)
            const sh = e.detail?.scrollHeight ?? e.target?.scrollHeight ?? 0
            if (sh > 0 && top + viewportHeight >= sh - 300) loadMore()
          }}>
          <View style={{ height: '140px' }}></View>

        <View>
          <View className="px-4 pt-4 pb-20" style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
          {loading ? (
            Array(3).fill(0).map((_, i) => (
              <View key={i} className="bg-white rounded-2xl p-3 flex shadow-md">
                <View className="w-20 h-20 bg-zinc-200 rounded-xl animate-pulse flex-shrink-0" />
                <View className="flex-1 ml-3 pr-4" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                  <View className="h-5 bg-zinc-200 rounded animate-pulse" style={{ width: '75%' }} />
                  <View className="h-4 bg-zinc-200 rounded animate-pulse" style={{ width: '50%' }} />
                </View>
              </View>
            ))
          ) : instruments.length > 0 ? (
            instruments.map(instrument => (
              <InstrumentCard
                key={instrument.id}
                instrument={instrument}
                onClick={() => { const url = tenant ? `/instrument?id=${instrument.id}&tenant=${tenant}` : `/instrument?id=${instrument.id}`; navigate(url) }}
              />
            ))
          ) : (
            <View className="text-center py-16" style={{ color: 'rgba(255,255,255,0.6)' }}>
              <Text className="text-5xl block mb-4">🎵</Text>
              <Text className="text-lg">暂无乐器</Text>
            </View>
          )}
          </View>
        </View>
        {/* Footer: fixed height + opacity (no && conditional — #1540 anti-rebound) */}
        <View className="flex items-center justify-center" style={{ height: '40px', opacity: (instruments.length > 0 && (loadingMore || !hasMore)) ? 1 : 0 }}>
          <Text style={{ color: 'rgba(255,255,255,0.6)', fontSize: '12px' }}>
            {loadingMore ? '加载中…' : '已全部加载'}
          </Text>
        </View>
        </ScrollView>
        <View>
        <BottomNav active="home" tenant={tenant} navigate={navigate} />
        </View>
      </View>

      {/* Floating cart icon — OUTSIDE the B layer (overflow:hidden clip layer).
          Inside the clip layer, weapp strict CSS clips fixed children and the
          z-50 < z-100 stack blocks taps (#1601). Inline zIndex 10004 keeps it
          above the content layer and sibling to the menu.
          #2962: 员工身份不渲染（购物车属顾客域），判定口径 isStaffRole()。 */}
      {!isStaff && (
      <View data-testid="home-cart-entry" onClick={handleCartClick} className="fixed bottom-24 right-4 text-white p-3 rounded-full shadow-lg"
        style={{ zIndex: 10004, backgroundColor: '#002140' }}>
        <Text className="text-xl">🛒</Text>
        {cartItemCount > 0 && (
          <Text className="absolute -top-1 -right-1 bg-red-500 text-white text-xs w-5 h-5 rounded-full flex items-center justify-center font-bold">
            {cartItemCount}
          </Text>
        )}
      </View>
      )}
    </View>
  )
}

function MenuContent({ categories, selectedCategory, onCategoryChange, catOffsetX, setCatOffsetX, scrolled, sortMode = SORT_MODE.DEFAULT, sortDisabled, onSortToggle }) {
  const items = [{ id: null, name: '全部', sub_categories: [] }, ...(categories || [])]
  const localTouchRef = useRef({ x: 0, offset: 0 })
  const [subMenuCat, setSubMenuCat] = useState(null)

  const displayItems = subMenuCat
    ? [{ id: '__back__', name: '← 返回' }, { id: subMenuCat.id, name: '全部', sub_categories: [] }, ...(subMenuCat.sub_categories || [])]
    : items

  // Estimate item width from text length (text-lg ≈ 18px, CJK ≈ 18px,
  // ASCII ≈ 10px) + 40px gap — replaces the hardcoded 120px/item and 375px
  // screen width that left the last item unreachable (#1667).
  const estimateWidth = (name) => {
    let w = 0
    for (const ch of String(name || '')) {
      w += ch.charCodeAt(0) > 255 ? 18 : 10
    }
    return w + 40
  }
  const winWidth = getWindowSize().width
  const totalWidth = displayItems.reduce((sum, it) => sum + estimateWidth(it.name), 0)
  const availWidth = computeMenuAvailWidth(winWidth)
  const maxOffset = Math.min(0, -(totalWidth - availWidth))

  const handleItemClick = (item) => {
    if (item.id === '__back__') {
      setSubMenuCat(null)
      setCatOffsetX(0)
      return
    }
    const cat = categories.find(c => c.id === item.id)
    if (!subMenuCat && cat && (cat.sub_categories || []).length > 0) {
      // Entering sub-menu: auto-select the parent category
      onCategoryChange(cat.id)
      setSubMenuCat(cat)
      setCatOffsetX(0)
    } else {
      // Selecting a filter item (or "全部" in sub-menu)
      onCategoryChange(item.id)
    }
  }

  const stopSortTouch = (e) => {
    if (e && e.stopPropagation) e.stopPropagation()
  }

  return (
    <View className="w-full overflow-hidden"
      style={{ position: 'relative', height: 48, boxSizing: 'border-box', display: 'flex', alignItems: 'center', paddingLeft: 16, paddingRight: 16, backgroundColor: 'rgba(0,0,0,0.2)' }}
    >
      <View
        style={{ width: availWidth, overflow: 'hidden' }}
        onTouchStart={e => {
          localTouchRef.current = { x: e.touches[0].clientX, offset: catOffsetX }
        }}
        onTouchMove={e => {
          const dx = e.touches[0].clientX - localTouchRef.current.x
          if (Math.abs(dx) > 5) {
            setCatOffsetX(Math.min(0, Math.max(localTouchRef.current.offset + dx, maxOffset)))
          }
        }}
      >
        <View className="inline-flex items-center"
          style={{ transform: `translateX(${catOffsetX}px)`, whiteSpace: 'nowrap', gap: '40px' }}
        >
          {displayItems.map(item => (
            <Text
              key={item.id || 'all'}
              className={`text-lg whitespace-nowrap ${selectedCategory === item.id ? `font-black border-b-2 pb-0.5 text-white border-white` : `font-bold`}`}
              style={{ textShadow: '0 1px 4px rgba(0,0,0,0.6)', ...(selectedCategory !== item.id ? { color: 'rgba(255,255,255,0.8)' } : {}) }}
              onClick={() => handleItemClick(item)}
            >
              {item.name}
            </Text>
          ))}
        </View>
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
}
