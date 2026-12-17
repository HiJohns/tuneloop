import { useState, useEffect } from 'react'
import { formatCents, toYuan } from '../../../utils/money'
import { useParams, useNavigate } from 'react-router-dom'
import { Card, Descriptions, Tag, Image, Row, Col, Button, Space, Divider, Tabs, Table, Spin, Empty, message, Popconfirm, Input, InputNumber, Form, Select, TreeSelect, Switch } from 'antd'
import { ArrowLeftOutlined, DeleteOutlined, EditOutlined, DollarOutlined, UserOutlined, EnvironmentOutlined, CalendarOutlined, TruckOutlined } from '@ant-design/icons'
import { api, pricingApi, instrumentsApi, request } from '../../../services/api'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../../../utils/date'
// #2538: 页头摘要（唯一详情页）+ 与列表同源的取图 helper（禁止第二份实现）。
import {
  INSTRUMENT_IMAGE_PLACEHOLDER,
  instrumentImageSrc,
} from '../../../utils/instrumentDisplay'
import { buildAssetSummary } from '../../../utils/assetSummary'
import { userFacingErrorMessage } from '../../../services/apiError';
import { isInventoryManagerRole, readCachedBusinessRole } from '../../../utils/businessRole'

function parsePricing(pricing) {
  if (!pricing) return null
  if (Array.isArray(pricing)) return pricing[0] || null
  if (typeof pricing === 'string') {
    try { const arr = JSON.parse(pricing); return Array.isArray(arr) ? (arr[0] || null) : null } catch { return null }
  }
  if (typeof pricing === 'object') return pricing
  return null
}

export default function InstrumentDetail() {
  const { id } = useParams()
  const navigate = useNavigate()
  const isInventoryManager = isInventoryManagerRole(readCachedBusinessRole())
  const [instrument, setInstrument] = useState(null)
  const [loading, setLoading] = useState(true)
  const [leaseData, setLeaseData] = useState(null)
  const [leaseLoading, setLeaseLoading] = useState(false)
  const [debugMode, setDebugMode] = useState(false)
  const [statusEditing, setStatusEditing] = useState(false)
  const [statusEditValue, setStatusEditValue] = useState('')
  const [statusUpdating, setStatusUpdating] = useState(false)

  useEffect(() => {
    api.get('/config').then(res => {
      if (res.code === 20000 && res.data?.debug_mode) setDebugMode(true)
    }).catch(() => {})
  }, [])

  useEffect(() => {
    fetchInstrument()
  }, [id])

  useEffect(() => {
    if (instrument?.sn) fetchLeaseData()
  }, [instrument?.sn])

  useEffect(() => {
    instrumentsApi.getLevels().then(res => {
      if (res.code === 20000) setLevels(res.data || [])
    }).catch(() => {})
    api.get('/categories').then(res => {
      if (res.code === 20000) {
        const mapTree = (nodes) => (nodes || []).map(n => ({
          value: n.id,
          title: n.name,
          children: n.sub_categories?.length > 0 ? mapTree(n.sub_categories) : undefined
        }))
        setCategoryTree(mapTree(res.data?.list || []))
      }
    }).catch(() => {})
  }, [])

  const [pricingV2, setPricingV2] = useState(null)
  const [pricingV2Loading, setPricingV2Loading] = useState(false)

  useEffect(() => {
    // #3568: non-managers never request pricing-v2 (backend route also 403s).
    if (id && isInventoryManager) {
      setPricingV2Loading(true)
      pricingApi.getInstrumentPricingV2(id).then(res => {
        if (res.code === 20000) setPricingV2(res.data)
      }).catch(err => {
        console.warn('Failed to load pricing-v2:', err)
      }).finally(() => {
        setPricingV2Loading(false)
      })
    }
  }, [id, isInventoryManager])

  const [mediaDetail, setMediaDetail] = useState(null)
  const [mediaLoading, setMediaLoading] = useState(false)
  const [editingCard, setEditingCard] = useState(null)
  const [savingCard, setSavingCard] = useState(false)
  const [editingPricing, setEditingPricing] = useState(false)
  const [savingPricing, setSavingPricing] = useState(false)
  const [editValues, setEditValues] = useState({})
  const [levels, setLevels] = useState([])
  const [categoryTree, setCategoryTree] = useState([])
  const [activeTab, setActiveTab] = useState('basic')
  const [allProps, setAllProps] = useState([])
  const [propValues, setPropValues] = useState({})
  const [propsDirty, setPropsDirty] = useState(false)
  const [propsSaving, setPropsSaving] = useState(false)

  useEffect(() => {
    if (!id) return
    setMediaLoading(true)
    instrumentsApi.getMedia(id).then(res => {
      if (res.code === 20000) setMediaDetail(res.data)
    }).catch(err => {
      console.warn('Failed to load media detail:', err)
    }).finally(() => {
      setMediaLoading(false)
    })
  }, [id])

  const handleDeleteBatch = async (batchId) => {
    try {
      const res = await instrumentsApi.deleteMediaBatch(id, batchId)
      if (res.code === 20000) {
        message.success('批次已删除')
        fetchInstrument()
        instrumentsApi.getMedia(id).then(r => { if (r.code === 20000) setMediaDetail(r.data) })
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '删除失败'))
    }
  }

  const handleDeleteSingle = async (storageKey) => {
    try {
      const res = await instrumentsApi.deleteMediaKey(id, storageKey)
      if (res.code === 20000) {
        message.success('图片已删除')
        fetchInstrument()
        instrumentsApi.getMedia(id).then(r => { if (r.code === 20000) setMediaDetail(r.data) })
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '删除失败'))
    }
  }

  const handleDeleteVideo = async () => {
    try {
      await api.put(`/instruments/${id}`, { video: '' })
      message.success('视频已删除')
      fetchInstrument()
    } catch (e) {
      message.error(userFacingErrorMessage(e, '删除失败'))
    }
  }

  const handleDelete = async () => {
    try {
      const result = await api.delete(`/instruments/${id}`)
      if (result.code === 20000) {
        message.success('删除成功')
        navigate(-1)
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '删除失败'))
    }
  }

  const handleSaveCard = async (card, fields) => {
    setSavingCard(true)
    try {
      const result = await api.put(`/instruments/${id}`, fields)
      if (result.code === 20000) {
        message.success('保存成功')
        setEditingCard(null)
        fetchInstrument()
      } else {
        message.error(result.message || '保存失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '保存失败'))
    } finally {
      setSavingCard(false)
    }
  }

  const handleSaveProps = async () => {
    setPropsSaving(true)
    try {
      const res = await api.put(`/instruments/${id}`, { properties: propValues })
      if (res.code === 20000) {
        message.success('属性已更新')
        setPropsDirty(false)
        fetchInstrument()
      } else {
        message.error(res.message || '保存失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '保存失败'))
    }
    setPropsSaving(false)
  }

  const fetchInstrument = async () => {
    setLoading(true)
    try {
      const [data, propsRes] = await Promise.all([
        instrumentsApi.get(id),
        api.get('/properties'),
      ])
      if (data.code === 20000) {
        setInstrument(data.data)
      }
      if (propsRes.code === 20000) {
        const list = propsRes.data?.list || propsRes.data || []
        setAllProps(list)
        const vals = {}
        list.forEach(p => {
          const existing = data.data?.properties?.[p.name]
          vals[p.name] = existing ? (Array.isArray(existing) ? existing.join(', ') : String(existing)) : ''
        })
        setPropValues(vals)
      }
    } catch (error) {
      console.error('Failed to fetch instrument:', error)
    } finally {
      setLoading(false)
    }
  }

  const fetchLeaseData = async () => {
    if (!instrument?.sn) return
    setLeaseLoading(true)
    try {
      const orderResult = await api.get(`/orders/by-instrument-sn?sn=${encodeURIComponent(instrument.sn)}`)
      if (orderResult.code !== 20000 || !orderResult.data?.order_id) {
        setLeaseData(null)
        setLeaseLoading(false)
        return
      }

      const detailResult = await api.get(`/orders/${orderResult.data.order_id}`)
      if (detailResult.code !== 20000) {
        setLeaseData(null)
        setLeaseLoading(false)
        return
      }

      const order = detailResult.data
      let userData = null
      if (order.user_id) {
        const userResult = await api.get(`/users/${order.user_id}`)
        if (userResult.code === 20000) userData = userResult.data
      }

      setLeaseData({ order, user: userData })
    } catch (error) {
      console.error('Failed to fetch lease data:', error)
    }
    setLeaseLoading(false)
  }

  if (loading) {
    return <div className="p-6 flex items-center justify-center h-64"><Spin size="large" /></div>
  }

  if (!instrument) {
    return <div className="p-6">乐器不存在</div>
  }

  const statusMap = {
    available: { color: 'green', text: '可租' },
    rented: { color: 'orange', text: '租赁中' },
    maintenance: { color: 'red', text: '维修中' },
    archived: { color: 'default', text: '已下架' },
    lost: { color: 'default', text: '已丢失' }
  }
  const statusConfig = statusMap[instrument.stock_status] || { color: 'default', text: '未知' }

  const levelMap = {
    beginner: '入门级',
    intermediate: '中级',
    advanced: '高级',
    professional: '专业级'
  }

  const pricing = parsePricing(instrument.pricing)
  // #2315: pricing-v2 返回分；优先用它，旧 instrument.pricing 仅作 fallback。
  const overdueDailyFee = pricingV2?.overdue_daily_fee != null ? toYuan(pricingV2.overdue_daily_fee) : (pricing?.overdue_daily_fee || 0)

  const activeStatuses = ['rented']

  // #2538: 页头主图取源与列表/旧存根同源（instrumentImageSrc），禁止第二份实现。
  const heroImage = instrumentImageSrc({
    thumbnail: instrument.media?.display?.[0]?.url || '',
    poster: instrument.poster,
    images: instrument.images,
  })
  const assetSummary = buildAssetSummary(instrument, pricingV2).filter((item) => (
    isInventoryManager || !['daily_rate', 'overdue_daily_fee', 'deposit', 'deposit_reduced', 'total_price'].includes(item.key)
  ))

  return (
    <div className="p-6">
      {/* Header（#2538：160×160 主图 + 6 项摘要，一屏可见，不必切 tab） */}
      <div className="mb-6 flex justify-between items-start gap-4">
        <div className="flex items-start gap-4">
          <img
            src={heroImage}
            alt={instrument.sn || '乐器'}
            width={160}
            height={160}
            style={{ width: 160, height: 160, objectFit: 'cover', borderRadius: 8, flexShrink: 0 }}
            onError={(e) => { e.currentTarget.src = INSTRUMENT_IMAGE_PLACEHOLDER }}
          />
          <div>
            <Button 
              type="link" 
              icon={<ArrowLeftOutlined />}
              onClick={() => navigate(-1)}
              className="px-0 mb-2"
            >
              返回列表
            </Button>
            <h1 className="text-2xl font-bold text-gray-900">{instrument.sn}</h1>
            <p className="text-gray-600 mt-1 mb-3">
              {instrument.category_name}
            </p>
            <Row gutter={[24, 8]} style={{ maxWidth: 720 }}>
              {assetSummary.map((item) => (
                <Col span={8} key={item.key}>
                  <div className="text-xs text-gray-500">{item.label}</div>
                  <div className="text-sm font-medium text-gray-900">{item.value}</div>
                </Col>
              ))}
            </Row>
          </div>
        </div>
        {isInventoryManager && (
          <Popconfirm title="确定要删除这个乐器吗？" onConfirm={handleDelete}>
            <Button danger icon={<DeleteOutlined />}>
              删除
            </Button>
          </Popconfirm>
        )}
      </div>

      <Tabs activeKey={activeTab} onChange={setActiveTab} items={[
        {
          label: '基本信息',
          key: 'basic',
          children: (
            <Row gutter={16}>
              <Col span={16}>
                <Card title="乐器信息"
                  extra={editingCard === 'basic' ? null : <EditOutlined className="cursor-pointer" onClick={() => { setEditingCard('basic'); setEditValues({}) }} />}
                >
                  {editingCard === 'basic' ? (
                    <div className="space-y-3">
                      <div>
                        <label className="text-sm text-gray-500">识别码</label>
                        <div className="text-sm font-medium py-1 px-2 bg-gray-50 rounded">{instrument.sn}</div>
                      </div>
                      <div>
                        <label className="text-sm text-gray-500">分类</label>
                        <TreeSelect
                          treeData={categoryTree}
                          value={editValues.category_id !== undefined ? editValues.category_id : instrument.category_id}
                          onChange={(val) => setEditValues(prev => ({ ...prev, category_id: val }))}
                          style={{ width: '100%' }}
                          placeholder="选择分类"
                        />
                      </div>
                      <div>
                        <label className="text-sm text-gray-500">级别</label>
                        <Select
                          value={editValues.level_id !== undefined ? editValues.level_id : instrument.level_id}
                          onChange={(val) => setEditValues(prev => ({ ...prev, level_id: val }))}
                          style={{ width: '100%' }}
                          placeholder="选择级别"
                          options={levels.map(l => ({ value: l.id, label: l.caption }))}
                        />
                      </div>
                      <div className="flex gap-2">
                        <Button type="primary" loading={savingCard} onClick={() => {
                          handleSaveCard('basic', {
                            category_id: editValues.category_id !== undefined ? editValues.category_id : instrument.category_id,
                            level_id: editValues.level_id !== undefined ? editValues.level_id : instrument.level_id,
                          })
                        }}>保存</Button>
                        <Button onClick={() => setEditingCard(null)}>取消</Button>
                      </div>
                    </div>
                  ) : (
                  <Descriptions column={2}>
                    <Descriptions.Item label="识别码">{instrument.sn}</Descriptions.Item>
                    <Descriptions.Item label="分类">{instrument.category_name}</Descriptions.Item>
                    <Descriptions.Item label="级别">
                      <Tag color="blue">{instrument.level_name || levelMap[instrument.level] || '未设置'}</Tag>
                    </Descriptions.Item>
                    <Descriptions.Item label="状态">
                      {statusEditing ? (
                        <Space>
                          <Select value={statusEditValue} onChange={setStatusEditValue} style={{ width: 120 }} size="small">
                            <Select.Option value="available">可租</Select.Option>
                            <Select.Option value="rented">租赁中</Select.Option>
                            <Select.Option value="maintenance">维修中</Select.Option>
                            <Select.Option value="archived">已下架</Select.Option>
                            <Select.Option value="lost">已丢失</Select.Option>
                          </Select>
                          <Button size="small" type="primary" loading={statusUpdating} onClick={async () => {
                            setStatusUpdating(true)
                            try {
                              const res = await api.put(`/instruments/${id}/status`, { stock_status: statusEditValue })
                              if (res.code === 20000) {
                                message.success('状态已更新')
                                setStatusEditing(false)
                                const instrRes = await api.get(`/instruments/${id}`)
                                if (instrRes.code === 20000) setInstrument(instrRes.data)
                              } else {
                                message.error(res.message || '更新失败')
                              }
                            } catch { message.error('更新失败') }
                            setStatusUpdating(false)
                          }}>保存</Button>
                          <Button size="small" onClick={() => setStatusEditing(false)}>取消</Button>
                        </Space>
                      ) : (
                        <Space>
                          <Tag color={statusConfig.color}>{statusConfig.text}</Tag>
                          {debugMode && <Button size="small" onClick={() => { setStatusEditValue(instrument.stock_status); setStatusEditing(true) }}>编辑</Button>}
                        </Space>
                      )}
                    </Descriptions.Item>
                    <Descriptions.Item label="评分" span={2}>
                      {instrument.rating} ⭐ ({instrument.review_count} 评价)
                    </Descriptions.Item>
                    <Descriptions.Item label="更新时间" span={2}>
                      {formatBeijingDateTimeShort(instrument.updated_at)}
                    </Descriptions.Item>
                    {instrument.properties && Object.entries(instrument.properties).map(([key, vals]) => (
                      <Descriptions.Item label={key} key={key}>
                        {Array.isArray(vals) ? vals.join(', ') : vals}
                      </Descriptions.Item>
                    ))}
                  </Descriptions>
                  )}
                </Card>
                
                <Card title="描述" className="mt-4"
                  extra={editingCard === 'desc' ? null : <EditOutlined className="cursor-pointer" onClick={() => setEditingCard('desc')} />}
                >
                  {editingCard === 'desc' ? (
                    <div className="space-y-3">
                      <Input.TextArea defaultValue={instrument.description} id="edit-desc" rows={4} />
                      <div className="flex gap-2">
                        <Button type="primary" loading={savingCard} onClick={() => {
                          handleSaveCard('desc', {
                            description: document.getElementById('edit-desc')?.value || ''
                          })
                        }}>保存</Button>
                        <Button onClick={() => setEditingCard(null)}>取消</Button>
                      </div>
                    </div>
                  ) : (
                  <p className="text-gray-700">{instrument.description || '暂无描述'}</p>
                  )}
                </Card>
              </Col>
            </Row>
          )
        },
        ...(isInventoryManager ? [{
          label: '价格策略',
          key: 'pricing',
          children: (
            <Row gutter={16}>
              <Col span={16}>
                <Card title="价格设定"
                  extra={editingPricing ? null : <EditOutlined className="cursor-pointer" onClick={() => {
                    setEditingPricing(true)
                     setEditValues(prev => ({
                       ...prev,
                       // #1755: pricing-v2 returns cents — /100 for the
                       // yuan editing/display; submit keeps yuan semantics.
                       base_daily_rate: pricingV2?.base_daily_rate != null ? toYuan(pricingV2.base_daily_rate) : '',
                       deposit: pricingV2?.deposit != null ? toYuan(pricingV2.deposit) : '',
                       deposit_reduced_enabled: pricingV2?.deposit_reduced != null,
                       deposit_reduced: pricingV2?.deposit_reduced != null ? toYuan(pricingV2.deposit_reduced) : '',
                       overdue_daily_fee: overdueDailyFee || '',
                    }))
                  }} />}
                >
                  {editingPricing ? (
                    <div className="space-y-3">
                      <div>
                        <label className="text-sm text-gray-500">标准日租</label>
                        <InputNumber value={editValues.base_daily_rate} onChange={v => setEditValues(prev => ({ ...prev, base_daily_rate: v }))} style={{ width: '100%' }} min={0} precision={2} prefix="¥" />
                      </div>
                      <div>
                        <label className="text-sm text-gray-500">押金（0=零押金乐器）</label>
                        <InputNumber value={editValues.deposit} onChange={v => setEditValues(prev => ({ ...prev, deposit: v }))} style={{ width: '100%' }} min={0} precision={2} prefix="¥" />
                      </div>
                      <div>
                        <label className="text-sm text-gray-500">差额押金（可选；0=差额0，仍需资格/担保人）</label>
                        <div className="flex items-center gap-2">
                          <Switch checked={!!editValues.deposit_reduced_enabled} onChange={v => setEditValues(prev => ({ ...prev, deposit_reduced_enabled: v, deposit_reduced: v ? (prev.deposit_reduced ?? 0) : '' }))} />
                          {editValues.deposit_reduced_enabled && (
                            <InputNumber value={editValues.deposit_reduced} onChange={v => setEditValues(prev => ({ ...prev, deposit_reduced: v }))} style={{ flex: 1 }} min={0} precision={2} prefix="¥" />
                          )}
                        </div>
                      </div>
                      <div>
                        <label className="text-sm text-gray-500">逾期租金</label>
                        <InputNumber value={editValues.overdue_daily_fee} onChange={v => setEditValues(prev => ({ ...prev, overdue_daily_fee: v }))} style={{ width: '100%' }} min={0} precision={2} prefix="¥" />
                      </div>
                      <div className="flex gap-2">
                        <Button type="primary" loading={savingPricing} onClick={async () => {
                          setSavingPricing(true)
                          try {
                            if (editValues.deposit_reduced_enabled && editValues.deposit != null && Number(editValues.deposit_reduced) > Number(editValues.deposit)) {
                              message.error('差额押金不能大于全额押金')
                              setSavingPricing(false)
                              return
                            }
                            const depositRes = await api.put(`/instruments/${id}`, {
                              deposit: editValues.deposit,
                              deposit_reduced_enabled: !!editValues.deposit_reduced_enabled,
                              deposit_reduced: editValues.deposit_reduced_enabled ? (editValues.deposit_reduced ?? 0) : null,
                            })
                            if (depositRes.code !== 20000) {
                              message.error(depositRes.message || '押金保存失败')
                              setSavingPricing(false)
                              return
                            }
                            // #2519 Rev.7（审计 B1）：批量设价只认显式字段，旧 `overrides`
                            // 已被后端丢弃（会「提示成功但未落库」）。逾期日费必须显式提交。
                            const pricingItem = { id }
                            if (editValues.base_daily_rate) pricingItem.base_daily_rate = editValues.base_daily_rate
                            if (editValues.overdue_daily_fee != null) pricingItem.overdue_daily_fee = editValues.overdue_daily_fee
                            const res = await api.put('/instruments/batch-pricing', {
                              items: [pricingItem],
                            })
                            const failed = Array.isArray(res?.data?.failed) ? res.data.failed : []
                            if (res.code === 20000 && failed.length > 0) {
                              // #2519 D3：逐条失败必须对用户可见，不得报「价格已更新」。
                              const reasons = failed.map((item) => item?.reason || 'unknown').join('，')
                              message.error(`价格未保存（${reasons}）`)
                            } else if (res.code === 20000) {
                              message.success('价格已更新')
                              setEditingPricing(false)
                              // #2047: 刷新 pricingV2 独立于保存 try/catch——保存成功即成功，
                              // 刷新失败只告警，不再弹出误导性的「保存失败」。
                              try {
                                const r = await pricingApi.getInstrumentPricingV2(id)
                                if (r.code === 20000) setPricingV2(r.data)
                              } catch (e) {
                                console.warn('[pricing refresh] failed', e)
                              }
                            } else {
                              message.error(res.message || '保存失败')
                            }
                          } catch { message.error('保存失败') }
                          setSavingPricing(false)
                        }}>保存</Button>
                        <Button onClick={() => setEditingPricing(false)}>取消</Button>
                      </div>
                    </div>
                  ) : (
                  <Descriptions column={2} bordered size="small">
                    {/* #1755: pricing-v2 cents → display yuan (/100) */}
                    <Descriptions.Item label="标准日租金">¥{pricingV2?.base_daily_rate != null ? formatCents(pricingV2.base_daily_rate) : '-'}/天</Descriptions.Item>
                    <Descriptions.Item label="全额押金">¥{pricingV2?.deposit != null ? formatCents(pricingV2.deposit) : '-'}</Descriptions.Item>
                    <Descriptions.Item label="差额押金">{pricingV2?.deposit_reduced != null ? `¥${formatCents(pricingV2.deposit_reduced)}` : '未配置'}</Descriptions.Item>
                    <Descriptions.Item label="押金模式">{pricingV2?.deposit_mode || 'ratio'}</Descriptions.Item>
                    <Descriptions.Item label="逾期租金">¥{overdueDailyFee || '-'}</Descriptions.Item>
                  </Descriptions>
                  )}
                </Card>
                {pricingV2?.tiers?.length > 0 && (
                  <Card title="阶梯折扣" className="mt-4">
                    <Table
                      dataSource={pricingV2.tiers}
                      rowKey={(_, i) => i}
                      pagination={false}
                      size="small"
                      columns={[
                        { title: '天数上限', dataIndex: 'days_max', render: v => v < 0 ? '无上限' : `${v}天` },
                        { title: '日租金', dataIndex: 'daily_rate', render: v => `¥${formatCents(v)}` }, // #1755: cents → yuan
                      ]}
                    />
                  </Card>
                )}
              </Col>
            </Row>
          )
        }] : []),
        {
          label: '多媒体',
          key: 'media',
          children: (
            <Row gutter={16}>
              <Col span={12}>
                <Card title="展示图像"
                  extra={
                    <label className="text-xs text-brand-primary cursor-pointer hover:underline">
                      + 新增
                      <input
                        type="file"
                        accept="image/jpeg,image/png,image/webp"
                        className="hidden"
                        onChange={async (e) => {
                          const file = e.target.files?.[0]
                          if (!file) return
                          try {
                            const res = await instrumentsApi.displayImageUpload(id, file)
                            if (res.code === 20000) {
                              message.success('展示图上传成功')
                              // 乐观更新：直接追加到 display 列表，避免整页 loading 刷新
                              setInstrument(prev => ({
                                ...prev,
                                media: {
                                  ...(prev.media || {}),
                                  display: [...((prev.media?.display) || []), {
                                    id: res.data.id,
                                    url: res.data.url,
                                    file_type: 'image',
                                    width: res.data.width,
                                    height: res.data.height,
                                    storage_key: res.data.url?.replace('/uploads/media/', ''),
                                  }],
                                },
                              }))
                            } else {
                              message.error(res.message || '上传失败')
                            }
                          } catch (err) {
                            message.error(userFacingErrorMessage(err, '上传失败'))
                          }
                          e.target.value = ''
                        }}
                      />
                    </label>
                  }
                >
                  {(() => {
                    const media = instrument.media
                    const displayImages = media?.display?.filter(m => m.file_type === 'image') || []
                    const images = displayImages.length > 0
                      ? displayImages
                      : (instrument.images?.length ? instrument.images.map(u => ({ url: u, file_type: 'image' })) : [])
                    
                    return images.length > 0 ? (
                      <Image.PreviewGroup>
                        {images.map((item, index) => (
                          <div key={index} className="inline-block relative mr-2 mb-2 group">
                            <Image
                              src={item.url || item}
                              alt={`${instrument.sn}-${index}`}
                              width={120}
                              height={120}
                              className="object-cover rounded"
                            />
                            {item.storage_key ? (
                              <Popconfirm title="删除此图片？" onConfirm={() => handleDeleteSingle(item.storage_key)}>
                                <Button size="small" danger className="absolute top-0 right-0 opacity-70 hover:opacity-100" style={{ borderRadius: '0 4px 0 4px' }}>×</Button>
                              </Popconfirm>
                            ) : (
                              <Popconfirm title="删除此图片？" onConfirm={async () => {
                                try {
                                  const updatedImages = (instrument.images || []).filter(u => u !== item.url)
                                  await api.put(`/instruments/${id}`, { images: updatedImages })
                                  message.success('图片已删除')
                                  fetchInstrument()
                                } catch (e) {
                                  message.error(userFacingErrorMessage(e, '删除失败'))
                                }
                              }}>
                                <Button size="small" danger className="absolute top-0 right-0 opacity-70 hover:opacity-100" style={{ borderRadius: '0 4px 0 4px' }}>×</Button>
                              </Popconfirm>
                            )}
                          </div>
                        ))}
                      </Image.PreviewGroup>
                    ) : (
                      <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无展示图片" />
                    )
                  })()}
                </Card>

                <Card title="封面图" className="mt-4"
                  extra={
                    <label className="text-xs text-brand-primary cursor-pointer hover:underline">
                      {instrument.cover_image ? '替换' : '上传'}
                      <input type="file" accept="image/*" className="hidden"
                        onChange={async (e) => {
                          const file = e.target.files?.[0]
                          if (!file) return
                          try {
                            const formData = new FormData()
                            formData.append('file', file)
                            const res = await request(`/instruments/${id}/cover-image`, { method: 'POST', body: formData })
                            if (res.code === 20000) {
                              message.success('封面图更新成功')
                              fetchInstrument()
                            } else { message.error(res?.message || '上传失败') }
                          } catch (err) { message.error(userFacingErrorMessage(err, '上传失败')) }
                          e.target.value = ''
                        }} />
                    </label>
                  }
                >
                  {instrument.cover_image ? (
                    <img src={instrument.cover_image} alt="封面图" style={{ maxWidth: 120, maxHeight: 120, objectFit: 'cover', borderRadius: 8 }} />
                  ) : (
                    <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无封面图" />
                  )}
                </Card>
                <Card title="视频" className="mt-4"
                  extra={
                    <label className="text-xs text-brand-primary cursor-pointer hover:underline">
                      {instrument.video || mediaDetail?.video ? '替换' : '上传'}
                      <input
                        type="file"
                        accept="video/*"
                        className="hidden"
                        onChange={async (e) => {
                          const file = e.target.files?.[0]
                          if (!file) return
                          try {
                            const formData = new FormData()
                            formData.append('file', file)
                            const res = await request('/upload', { method: 'POST', body: formData })
                            const url = res?.data?.url || res?.url || ''
                            if (url) {
                              await api.put(`/instruments/${id}`, { video: url })
                              message.success('视频更新成功')
                              fetchInstrument()
                            } else {
                              message.error(res?.message || '上传失败')
                            }
                          } catch (err) {
                            message.error(userFacingErrorMessage(err, '上传失败'))
                          }
                          e.target.value = ''
                        }}
                      />
                    </label>
                  }
                >
                  {(instrument.video || mediaDetail?.video) ? (
                    <div className="flex items-start gap-4">
                      <video
                        src={instrument.video || mediaDetail?.video?.url}
                        controls
                        width="240"
                        className="rounded"
                      />
                      <Popconfirm title="确定删除此视频？" onConfirm={handleDeleteVideo}>
                        <Button danger size="small">删除</Button>
                      </Popconfirm>
                    </div>
                  ) : (
                    <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无视频" />
                  )}
                </Card>
              </Col>

              <Col span={12}>
                <Card title="海报"
                  extra={
                    <label className="text-xs text-brand-primary cursor-pointer hover:underline">
                      {instrument.poster ? '替换' : '上传'}
                      <input
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={async (e) => {
                          const file = e.target.files?.[0]
                          if (!file) return
                          try {
                            const formData = new FormData()
                            formData.append('file', file)
                            const res = await request('/upload', { method: 'POST', body: formData })
                            const url = res?.data?.url || res?.url || ''
                            if (url) {
                              await api.put(`/instruments/${id}`, { poster: url })
                              message.success('海报更新成功')
                              fetchInstrument()
                            } else {
                              message.error(res?.message || '上传失败')
                            }
                          } catch (err) {
                            message.error(userFacingErrorMessage(err, '上传失败'))
                          }
                          e.target.value = ''
                        }}
                      />
                    </label>
                  }
                >
                  {instrument.poster ? (
                    <img src={instrument.poster} alt="海报" style={{ maxWidth: '100%', maxHeight: 400, objectFit: 'contain', borderRadius: 8 }} />
                  ) : (
                    <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无海报" />
                  )}
                </Card>
              </Col>
            </Row>
          )
        },
        {
          label: '动态属性',
          key: 'properties',
          children: (
            <Card title="动态属性"
              extra={propsDirty ? <Button type="primary" loading={propsSaving} onClick={handleSaveProps}>保存</Button> : <Button disabled>保存</Button>}
            >
              {allProps.length === 0 ? (
                <Empty description="暂无属性定义，请先到属性管理创建" />
              ) : (
                <Form layout="vertical">
                  {allProps.map(p => (
                    <Form.Item key={p.id} label={p.name}>
                      <Input value={propValues[p.name] || ''} onChange={e => {
                        setPropValues(prev => ({ ...prev, [p.name]: e.target.value }))
                        setPropsDirty(true)
                      }} style={{ maxWidth: 400 }} />
                    </Form.Item>
                  ))}
                </Form>
              )}
            </Card>
          )
        },
        {
          label: '当前租赁',
          key: 'lease',
          children: (
            activeStatuses.includes(instrument.stock_status) && leaseData ? (
              <Row gutter={16}>
                <Col span={16}>
                  <Card title="当前租赁">
                    <Descriptions column={1} bordered size="small">
                      <Descriptions.Item label="租赁人">
                        <Space><UserOutlined />{leaseData.user?.name || '-'}</Space>
                      </Descriptions.Item>
                      <Descriptions.Item label="电话">{leaseData.user?.phone || '-'}</Descriptions.Item>
                      <Descriptions.Item label="租期">
                        <Space><CalendarOutlined />{formatBeijingDate(leaseData.order?.start_date)} 至 {formatBeijingDate(leaseData.order?.end_date)}</Space>
                      </Descriptions.Item>
                    </Descriptions>
                    <div className="text-sm text-gray-500 space-y-1 mt-2">
                      <p>月租金: ¥{formatCents(leaseData.order?.monthly_rent || 0)}</p>
                      <p>押金: ¥{formatCents(leaseData.order?.deposit || 0)}</p>
                    </div>
                  </Card>
                </Col>
              </Row>
            ) : (
              <Empty description="当前无租赁记录" style={{ marginTop: 40 }} />
            )
          )
        },
        {
          label: '日志',
          key: 'log',
          children: (
            <ActivityLogTab instrumentId={id} />
          )
        },
        {
          label: '促销覆盖',
          key: 'promo',
          children: (
            <PromoOverrideTab instrumentId={id} />
          )
        }
      ]} />
    </div>
  )
}

function ActivityLogTab({ instrumentId }) {
  const [sessions, setSessions] = useState([])
  const [auditLogs, setAuditLogs] = useState([])
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    if (!instrumentId) return
    setLoading(true)
    Promise.all([
      instrumentsApi.getActivityLog(instrumentId).then(res => {
        if (res.code === 20000) setSessions(res.data?.sessions || [])
      }).catch(() => {}),
      api.get('/admin/audit-logs', { params: { resource_id: instrumentId, pageSize: 50 } }).then(res => {
        if (res.code === 20000) setAuditLogs(res.data?.list || [])
      }).catch(() => {}),
    ]).finally(() => setLoading(false))
  }, [instrumentId])

  if (loading) return <Spin />

  const actionMap = { CREATE: '创建', UPDATE: '编辑', DELETE: '删除' }

  return (
    <div className="space-y-4">
      {auditLogs.length > 0 && (
        <Card title="操作记录" size="small">
          <div className="max-h-60 overflow-y-auto space-y-1">
            {auditLogs.map((log, i) => (
              <div key={log.id || i} className="flex gap-3 items-center py-1.5 px-2 bg-gray-50 rounded text-xs">
                <span className="text-gray-400 w-32 flex-shrink-0">{formatBeijingDateTimeShort(log.created_at)}</span>
                <Tag color={log.action === 'CREATE' ? 'green' : log.action === 'DELETE' ? 'red' : 'blue'}>
                  {actionMap[log.action] || log.action}
                </Tag>
                <span className="text-gray-600">{log.ip_address}</span>
              </div>
            ))}
          </div>
        </Card>
      )}

      {sessions.length > 0 && sessions.map(session => (
        <Card key={session.order_id} size="small"
          title={
            <Space>
              <span className="font-mono text-xs">#{session.order_id.slice(0, 8)}</span>
              <Tag>{session.status}</Tag>
              <span className="text-xs text-gray-400">{formatBeijingDate(session.start_date)} ~ {session.end_date ? formatBeijingDate(session.end_date) : '进行中'}</span>
            </Space>
          }
        >
          {!session.events || session.events.length === 0 ? (
            <Empty description="暂无操作记录" />
          ) : (
            <div className="space-y-2">
              {session.events?.map((event, idx) => (
                <div key={idx} className="flex gap-3 p-2 bg-gray-50 rounded">
                  <div className="w-20 flex-shrink-0 text-xs text-gray-400">{formatBeijingDateTimeShort(event.time)}</div>
                  <div className="flex-1">
                    <p className="text-sm font-medium">{event.event}</p>
                    {event.operator && <p className="text-xs text-gray-400">操作人: {event.operator}</p>}
                    {event.media?.length > 0 && (
                      <div className="flex gap-1 mt-1 flex-wrap">
                        {event.media.filter(m => m.url).map((m, mi) => (
                          <div key={mi} className="relative w-[60px] h-[60px]">
                            <Image src={m.url} width={60} height={60} className="object-cover rounded" preview={{ mask: null }} />
                            {m.file_type === 'video_thumb' && (
                              <div className="absolute inset-0 flex items-center justify-center bg-black/30 rounded">
                                <div className="w-0 h-0 border-t-[8px] border-b-[8px] border-l-[14px] border-t-transparent border-b-transparent border-l-white ml-1" />
                              </div>
                            )}
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                </div>
              ))}
            </div>
          )}
        </Card>
      ))}
    </div>
  )
}

function PromoOverrideTab({ instrumentId }) {
  const [discountEnabled, setDiscountEnabled] = useState(true)
  const [rebateEnabled, setRebateEnabled] = useState(true)
  const [rentToOwnEnabled, setRentToOwnEnabled] = useState(true)
  const [rentToOwnContent, setRentToOwnContent] = useState('')
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    if (!instrumentId) return
    setLoading(true)
    api.get(`/instruments/${instrumentId}/promo-overrides`).then(res => {
      if (res.code === 20000 && res.data) {
        res.data.forEach(o => {
          if (o.override_type === 'discount') setDiscountEnabled(o.enabled)
          if (o.override_type === 'rebate') setRebateEnabled(o.enabled)
          if (o.override_type === 'rent_to_own') {
            setRentToOwnEnabled(o.enabled)
            setRentToOwnContent(o.content || '')
          }
        })
      }
    }).catch(() => {}).finally(() => setLoading(false))
  }, [instrumentId])

  const handleToggle = async (type, value, content) => {
    const body = { override_type: type, enabled: value }
    if (content !== undefined) body.content = content
    const res = await api.put(`/instruments/${instrumentId}/promo-overrides`, body)
    if (res.code === 20000) {
      if (type === 'discount') setDiscountEnabled(value)
      else if (type === 'rebate') setRebateEnabled(value)
      else if (type === 'rent_to_own') { setRentToOwnEnabled(value); if (content !== undefined) setRentToOwnContent(content) }
      message.success('已更新')
    } else {
      message.error(res.message)
    }
  }

  if (loading) return <Spin />

  return (
    <Card title="乐器促销覆盖" size="small">
      <div className="space-y-4">
        <div className="flex items-center justify-between p-3 bg-gray-50 rounded">
          <div>
            <div className="font-medium">会员折扣政策</div>
            <div className="text-xs text-gray-400">开启后该乐器适用会员折扣</div>
          </div>
          <Switch checked={discountEnabled} onChange={v => handleToggle('discount', v)} />
        </div>
        <div className="flex items-center justify-between p-3 bg-gray-50 rounded">
          <div>
            <div className="font-medium">返点政策</div>
            <div className="text-xs text-gray-400">开启后该乐器适用返点政策</div>
          </div>
          <Switch checked={rebateEnabled} onChange={v => handleToggle('rebate', v)} />
        </div>
        <div className="p-3 bg-gray-50 rounded">
          <div className="flex items-center justify-between">
            <div>
              <div className="font-medium">租购转化</div>
              <div className="text-xs text-gray-400">控制乐器详情页「租购转化」模块的显示与文案</div>
            </div>
            <Switch checked={rentToOwnEnabled} onChange={v => handleToggle('rent_to_own', v)} />
          </div>
          <div className="mt-3">
            <div className="text-xs text-gray-500 mb-1">自定义文案（留空显示默认文案）</div>
            <input
              className="w-full border border-gray-300 rounded px-3 py-2 text-sm"
              value={rentToOwnContent}
              onChange={e => setRentToOwnContent(e.target.value)}
              onBlur={() => handleToggle('rent_to_own', rentToOwnEnabled, rentToOwnContent)}
              placeholder="如需购买此乐器，请联系商户"
            />
          </div>
        </div>
      </div>
    </Card>
  )
}
