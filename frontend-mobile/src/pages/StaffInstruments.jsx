import { useState, useEffect, useCallback, useRef } from 'react'
import { useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text, Image, Button, ScrollView, Input } from '@tarojs/components'
import { apiFetch } from '../services/api'
import { Search, Truck } from 'lucide-react'
import H5PageHeader from '../components/H5PageHeader'
import { env, storage, getInputValue } from '../platform'
import { photoSrc } from '../utils/media'
import { safeBottomPadding } from '../utils/safeArea'
import OptionSheet from '../components/OptionSheet'
import { useInventoryManagerRole } from '../hooks/useInventoryManagerRole'

const PAGE_SIZE = 20

const PLACEHOLDER_IMAGE = 'data:image/svg+xml,' + encodeURIComponent(`
  <svg xmlns="http://www.w3.org/2000/svg" width="200" height="160" viewBox="0 0 200 160">
    <rect fill="#f3f4f6" width="200" height="160"/>
    <text x="100" y="80" text-anchor="middle" fill="#9ca3af" font-size="14">无图片</text>
  </svg>
`)

function parseImages(images) {
  if (!images) return []
  if (Array.isArray(images)) return images
  if (typeof images === 'string') {
    try { return JSON.parse(images) } catch { return [] }
  }
  return []
}

const buildInstrumentsUrl = (baseUrl, { page, pageSize, categoryId, sn }) => {
  let url = `${baseUrl}/instruments?page=${page}&pageSize=${pageSize}`
  if (categoryId) {
    url += `&category_id=${encodeURIComponent(categoryId)}`
  }
  if (sn) {
    url += `&sn=${encodeURIComponent(sn)}`
  }
  return url
}

const mergeUniqueInstruments = (prev, incoming) => {
  const seen = new Set(prev.map(inst => String(inst.id)))
  const merged = [...prev]
  for (const inst of incoming) {
    const key = String(inst.id)
    if (seen.has(key)) continue
    seen.add(key)
    merged.push(inst)
  }
  return merged
}

export default function StaffInstruments() {
  const navigate = useNavigate()
  const { isInventoryManager } = useInventoryManagerRole()
  const [instruments, setInstruments] = useState([])
  const [categories, setCategories] = useState([])
  const [selTop, setSelTop] = useState('')
  const [selSub, setSelSub] = useState('')
  const [picker, setPicker] = useState(null)
  const [loading, setLoading] = useState(true)
  const [loadingMore, setLoadingMore] = useState(false)
  const [hasMore, setHasMore] = useState(true)
  const [, setTotal] = useState(0)
  const [searchInput, setSearchInput] = useState('')
  const [activeSn, setActiveSn] = useState('')
  const baseUrl = env.apiBaseUrl

  const reqSeqRef = useRef(0)
  const pageRef = useRef(1)
  const loadingRef = useRef(false)
  const loadingMoreRef = useRef(false)
  const hasMoreRef = useRef(true)

  useEffect(() => {
    const fetchCategories = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/categories`)
        const result = await resp.json()
        if (result.code === 20000) {
          setCategories(result.data?.list || result.data || [])
        }
      } catch {}
    }
    fetchCategories()
  }, [baseUrl])

  // #1893: two-level category filter — top-level select, then its children.
  // /api/categories returns nested top-levels (children under sub_categories);
  // /public/categories (Home) is flat — support both shapes.
  const topCategories = categories.filter(c => !c.parent_id).map(cat => ({
    ...cat,
    sub_categories: (Array.isArray(cat.sub_categories) && cat.sub_categories.length > 0
      ? cat.sub_categories
      : categories.filter(c => c.parent_id === cat.id)
    ).sort((a, b) => (a.sort || 0) - (b.sort || 0)),
  }))
  const selectedTop = topCategories.find(c => c.id === selTop)
  const subCategories = selectedTop?.sub_categories || []
  const effCategory = selSub || selTop

  useEffect(() => {
    const seq = ++reqSeqRef.current
    pageRef.current = 1
    loadingRef.current = true
    loadingMoreRef.current = false
    hasMoreRef.current = true
    setInstruments([])
    setLoading(true)
    setLoadingMore(false)
    setHasMore(true)
    setTotal(0)

    const fetchFirstPage = async () => {
      try {
        const resp = await apiFetch(buildInstrumentsUrl(baseUrl, {
          page: 1,
          pageSize: PAGE_SIZE,
          categoryId: effCategory,
          sn: activeSn,
        }))
        const result = await resp.json()
        if (reqSeqRef.current !== seq) return
        if (result.code === 20000) {
          const list = result.data?.list || []
          const nextTotal = Number(result.data?.total) || 0
          setInstruments(mergeUniqueInstruments([], list))
          setTotal(nextTotal)
          hasMoreRef.current = nextTotal > PAGE_SIZE
          setHasMore(nextTotal > PAGE_SIZE)
        }
      } catch (err) {
        if (reqSeqRef.current !== seq) return
        console.error('Failed to fetch instruments:', err)
      } finally {
        if (reqSeqRef.current === seq) {
          loadingRef.current = false
          setLoading(false)
        }
      }
    }
    fetchFirstPage()
  }, [activeSn, effCategory, baseUrl])

  const loadMore = useCallback(async () => {
    if (loadingRef.current || loadingMoreRef.current || !hasMoreRef.current) return
    const seq = reqSeqRef.current
    const nextPage = pageRef.current + 1
    loadingMoreRef.current = true
    setLoadingMore(true)
    try {
      const resp = await apiFetch(buildInstrumentsUrl(baseUrl, {
        page: nextPage,
        pageSize: PAGE_SIZE,
        categoryId: effCategory,
        sn: activeSn,
      }))
      const result = await resp.json()
      if (reqSeqRef.current !== seq) return
      if (result.code !== 20000) {
        console.error('Failed to load more instruments:', result.message || result.code)
        return
      }
      const list = result.data?.list || []
      const nextTotal = Number(result.data?.total) || 0
      pageRef.current = nextPage
      setInstruments(prev => mergeUniqueInstruments(prev, list))
      setTotal(nextTotal)
      hasMoreRef.current = nextPage * PAGE_SIZE < nextTotal
      setHasMore(nextPage * PAGE_SIZE < nextTotal)
    } catch (err) {
      if (reqSeqRef.current !== seq) return
      console.error('Failed to load more instruments:', err)
    } finally {
      if (reqSeqRef.current === seq) {
        loadingMoreRef.current = false
        setLoadingMore(false)
      }
    }
  }, [baseUrl, activeSn, effCategory])

  const handleSearch = (rawValue) => {
    const next = String(rawValue ?? searchInput).trim()
    if (!next) {
      if (activeSn) setActiveSn('')
      return
    }
    if (next !== activeSn) setActiveSn(next)
  }

  const handleClearSearch = () => {
    setSearchInput('')
    setActiveSn('')
  }

  const statusColor = {
    available: 'bg-green-100 text-green-700',
    rented: 'bg-blue-100 text-blue-700',
    maintenance: 'bg-orange-100 text-orange-700',
    archived: 'bg-gray-100 text-gray-700',
    lost: 'bg-gray-100 text-gray-700',
  }

  const statusLabel = {
    available: '可租',
    rented: '租赁中',
    maintenance: '维修中',
    archived: '已下架',
    lost: '已丢失',
  }

  return (
    <View
      data-testid="staff-instruments-root"
      style={{ backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', height: '100vh' }}
    >
      <H5PageHeader title="乐器管理" onBack={() => navigate(-1)} />

      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4 flex gap-2" style={{ flexShrink: 0 }}>
        {isInventoryManager && (
          <Button
            onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: '/pages-weapp/instrument-loss-manage/index' }) : navigate('/instrument-loss-manage')}
            style={{ margin: 0, height: 36, display: 'flex', alignItems: 'center' }}
            className="px-3 rounded-full text-sm font-black bg-red-50 text-red-600"
          >
            丢失 / 恢复
          </Button>
        )}
        <Button
          onClick={() => setPicker({ kind: 'top' })}
          style={{ margin: 0, height: 36, display: 'flex', alignItems: 'center' }}
          className={`px-3 rounded-full text-sm font-black ${
            selTop ? 'bg-black text-white' : 'bg-zinc-100 text-zinc-600'
          }`}
        >
          {selectedTop?.name || '全部分类'} ▼
        </Button>
        {subCategories.length > 0 && (
          <Button
            onClick={() => setPicker({ kind: 'sub' })}
            style={{ margin: 0, height: 36, display: 'flex', alignItems: 'center' }}
            className={`px-3 rounded-full text-sm font-black ${
              selSub ? 'bg-black text-white' : 'bg-zinc-100 text-zinc-600'
            }`}
          >
            {subCategories.find(c => c.id === selSub)?.name || '全部'} ▼
          </Button>
        )}
      </View>

      <View className="bg-white mx-4 mt-2 rounded-2xl shadow-sm p-3" style={{ flexShrink: 0 }}>
        <View
          data-testid="staff-instruments-search-row"
          style={{ display: 'flex', alignItems: 'center', width: '100%', boxSizing: 'border-box' }}
        >
          <View
            data-testid="staff-instruments-search-input-wrap"
            style={{ flexGrow: 1, flexShrink: 1, flexBasis: '0%', minWidth: 0, position: 'relative', boxSizing: 'border-box' }}
          >
            <Search size={16} className="text-zinc-400" style={{ position: 'absolute', left: 12, top: 12 }} />
            <Input
              data-testid="staff-instruments-search-input"
              value={searchInput}
              onInput={e => {
                const value = getInputValue(e)
                setSearchInput(value)
                if (!String(value).trim() && activeSn) setActiveSn('')
              }}
              placeholder="输入 SN 搜索"
              style={{ width: '100%', height: '40px', boxSizing: 'border-box', paddingLeft: '36px', paddingRight: '12px', fontSize: '14px', backgroundColor: '#FAFAFA', borderRadius: '8px' }}
              {...(env.isMiniProgram
                ? { confirmType: 'search', onConfirm: e => handleSearch(getInputValue(e)) }
                : { onKeyDown: e => e.key === 'Enter' && handleSearch() })}
            />
          </View>
          <View
            data-testid="staff-instruments-search-submit"
            onClick={() => handleSearch()}
            style={{ marginLeft: '8px', height: '40px', paddingLeft: '14px', paddingRight: '14px', backgroundColor: '#000000', borderRadius: '8px', flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}
          >
            <Text className="text-xs font-bold text-white">搜索</Text>
          </View>
          {(searchInput || activeSn) && (
            <View
              data-testid="staff-instruments-search-clear"
              onClick={handleClearSearch}
              style={{ marginLeft: '8px', height: '40px', paddingLeft: '12px', paddingRight: '12px', backgroundColor: '#F4F4F5', borderRadius: '8px', flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }}
            >
              <Text className="text-xs font-bold text-zinc-600">清空</Text>
            </View>
          )}
        </View>
      </View>

      <ScrollView
        data-testid="staff-instruments-scroll"
        scrollY
        onScrollToLower={loadMore}
        lowerThreshold={50}
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
        <View style={{ paddingTop: '12px', paddingRight: '16px', paddingLeft: '16px', paddingBottom: safeBottomPadding(96), boxSizing: 'border-box' }}>
          {loading ? (
            <View className="text-center py-8 text-zinc-500 font-black">加载中...</View>
          ) : instruments.length === 0 ? (
            <View className="text-center py-8 text-zinc-400 font-black">
              {activeSn ? '未找到匹配的乐器' : '暂无乐器'}
            </View>
          ) : (
            <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              {instruments.map(inst => (
                <View
                  key={inst.id}
                  data-instrument-id={inst.id}
                  className="bg-white rounded-2xl p-4 flex gap-3 cursor-pointer"
                  onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: `/pages-weapp/staff-instrument-detail/index?id=${inst.id}` }) : navigate(`/staff/instrument?id=${inst.id}`)}
                >
                  {(() => {
                    const imgSrc = photoSrc(inst.cover_image || inst.thumbnail || inst.poster || parseImages(inst.images)[0]) || PLACEHOLDER_IMAGE
                    return (
                    <Image
                    src={imgSrc}
                    alt={inst.sn}
                    className="w-20 h-20 object-cover rounded-xl bg-zinc-100"
                    onError={(e) => { e.target.onerror = null; e.target.src = PLACEHOLDER_IMAGE }}
                  />
                  )})()}
                  <View className="flex-1">
                    <Text className="font-black text-sm text-black">SN: {inst.sn}</Text>
                    <Text className="text-xs text-zinc-500 font-medium">{inst.category_name || inst.level_name || '-'}</Text>
                    <View className="flex items-center gap-2 mt-1">
                      <Text className={`text-xs px-2 py-0.5 rounded-full font-black ${statusColor[inst.stock_status] || 'bg-gray-100'}`}>
                        {statusLabel[inst.stock_status] || inst.stock_status}
                      </Text>
                      <Text className="text-xs text-zinc-400 font-medium">{inst.site_name}</Text>
                    </View>
                    {inst.stock_status === 'rented' && inst.tracking_number && (
                      <View className="flex items-center gap-1 mt-1 text-xs text-zinc-500 font-medium">
                        <Truck size={12} />
                        <Text>{inst.tracking_number}</Text>
                      </View>
                    )}
                  </View>
                </View>
              ))}
            </View>
          )}

          {loadingMore && (
            <View data-testid="staff-instruments-loading-more" className="text-center py-4 text-zinc-400 font-medium">加载中...</View>
          )}
          {!loading && !loadingMore && !hasMore && instruments.length > 0 && (
            <View data-testid="staff-instruments-no-more" className="text-center py-4 text-zinc-400 font-medium">没有更多了</View>
          )}
        </View>
      </ScrollView>

      {(() => {
        const mapping = storage.getJSON('permission_mapping', {})
        const cusPerm = parseInt(storage.getItem('user_cus_perm') || '0')
        const bit = mapping['instrument:create']
        const ok = bit !== undefined && (cusPerm & (1 << bit)) !== 0
        return ok ? (
          <View
            data-testid="staff-instruments-fab"
            style={{
              position: 'fixed',
              right: '16px',
              bottom: safeBottomPadding(16),
              zIndex: 40,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              boxSizing: 'border-box',
            }}
          >
            <Button
              data-testid="staff-instruments-fab-button"
              onClick={() => env.isMiniProgram ? Taro.navigateTo({ url: '/pages-weapp/staff-instrument-form/index' }) : navigate('/staff/instrument/new')}
              style={{
                width: '56px',
                height: '56px',
                margin: 0,
                padding: 0,
                borderRadius: '28px',
                backgroundColor: '#000000',
                color: '#FFFFFF',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                fontSize: '28px',
                fontWeight: 'bold',
                lineHeight: '28px',
                border: 'none',
                boxShadow: '0 4px 12px rgba(0, 0, 0, 0.25)',
                boxSizing: 'border-box',
              }}
            >
              +
            </Button>
          </View>
        ) : null
      })()}

      {picker?.kind === 'top' && (
        <OptionSheet
          title="选择分类"
          options={[{ id: '', label: '全部分类' }, ...topCategories.map(c => ({ id: c.id, label: c.name }))]}
          onSelect={(id) => { setSelTop(id); setSelSub(''); setPicker(null) }}
          onClose={() => setPicker(null)}
        />
      )}
      {picker?.kind === 'sub' && (
        <OptionSheet
          title={selectedTop?.name || '选择二级分类'}
          options={[{ id: '', label: '全部' }, ...subCategories.map(c => ({ id: c.id, label: c.name }))]}
          onSelect={(id) => { setSelSub(id); setPicker(null) }}
          onClose={() => setPicker(null)}
        />
      )}
    </View>
  )
}
