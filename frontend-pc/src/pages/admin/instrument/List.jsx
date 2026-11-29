import { useState, useEffect, useRef } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { Table, Button, Input, Space, Tag, Image, message, Popconfirm, Select, Modal, Form, InputNumber, Checkbox, Alert } from 'antd'
import { Row, Col } from 'antd'
import { PlusOutlined, SearchOutlined, EditOutlined, DeleteOutlined, ArrowUpOutlined, ArrowDownOutlined, DollarOutlined, ImportOutlined, ExportOutlined, CloseCircleFilled } from '@ant-design/icons'
import { api, instrumentsApi, fetchBlob, pricingApi } from '../../../services/api'
import { formatBeijingDate } from '../../../utils/date'
import { resolveErrorMessage } from '../../../services/errorMessages'
import {
  BATCH_PRICE_OPERATOR_OPTIONS,
  BATCH_PRICE_TYPE_OPTIONS,
  batchPricingFeedback,
  buildBatchPricingPayload,
} from '../../../utils/batchPricing'
import InstrumentForm from './Form'
import PermissionGate from '../../../components/PermissionGate'
import {
  INSTRUMENT_IMAGE_PLACEHOLDER,
  instrumentImageSrc,
} from '../../../utils/instrumentDisplay'
import { userFacingErrorMessage } from '../../../services/apiError';

const { Option } = Select

export default function InstrumentList() {
  const navigate = useNavigate()
  // #1843: 列表筛选/分页 ↔ URL query 双向同步——跳详情后浏览器「返回」可恢复
  // 离开前的筛选条件与页码（useState 初始值取自 URL，mount 即恢复）。
  const [searchParams, setSearchParams] = useSearchParams()
  const [instruments, setInstruments] = useState([])
  const [loading, setLoading] = useState(false)
  const [searchText, setSearchText] = useState(searchParams.get('sn') || '')
  const [categoryFilter, setCategoryFilter] = useState(searchParams.get('category_id') || '')
  const [statusFilter, setStatusFilter] = useState(searchParams.get('stock_status') || '')
  const [formVisible, setFormVisible] = useState(false)
  const [editingInstrument, setEditingInstrument] = useState(null)
  const [categories, setCategories] = useState([])
  const [filterOptions, setFilterOptions] = useState({ categories: [], levels: [], statuses: [], sites: [] })
  const [levelFilter, setLevelFilter] = useState(searchParams.get('level_id') || '')
  const [sortBy, setSortBy] = useState(searchParams.get('sort') || 'sort_order')
  // #2241：组内首/末边界（后端告知后禁用对应方向按钮，避免重复无效点击）
  const [sortBoundary, setSortBoundary] = useState({})
  const [selectedRowKeys, setSelectedRowKeys] = useState([])
  const [batchPriceModalVisible, setBatchPriceModalVisible] = useState(false)
  const [batchPriceForm] = Form.useForm()
  const [expandedRowKeys, setExpandedRowKeys] = useState([])

  const [pagination, setPagination] = useState({
    page: Number(searchParams.get('page')) || 1,
    pageSize: Number(searchParams.get('pageSize')) || 20,
    total: 0
  })
  
  // Import/Export state
  const [exportFieldModalVisible, setExportFieldModalVisible] = useState(false)
  const [selectedExportFields, setSelectedExportFields] = useState(['sn', 'category_name', 'status']) // #2579 D6

  useEffect(() => {
    fetchCategories()
    instrumentsApi.getFilterOptions().then(res => {
      if (res.code === 20000) setFilterOptions(res.data)
    })
    setSelectedExportFields(['brand', 'model', 'category_name', 'stock', 'status'])
  }, [])

  useEffect(() => {
    // #1843: mount 即按 URL 恢复的筛选/页码取数（首次渲染由 URL 驱动）。
    fetchInstruments(pagination.page, pagination.pageSize)
  }, [])

  // #1843: 筛选变化重置到第 1 页；首轮渲染已由 URL 驱动，跳过避免重复请求。
  const firstRenderRef = useRef(true)
  useEffect(() => {
    if (firstRenderRef.current) {
      firstRenderRef.current = false
      return
    }
    fetchInstruments(1, pagination.pageSize)
  }, [categoryFilter, levelFilter, statusFilter])

  const fetchInstruments = async (page = 1, pageSize = 20, overrideSort = null) => {
    setLoading(true)
    setSortBoundary({})
    try {
      const params = { page, pageSize }
      const userInfo = JSON.parse(localStorage.getItem('user_info') || '{}')
      const isAdmin = userInfo.tid && userInfo.tid === userInfo.oid
      if (isAdmin) params.recursive = 'true'
      if (searchText) params.sn = searchText
      if (categoryFilter) params.category_id = categoryFilter
      if (levelFilter) params.level_id = levelFilter
      if (statusFilter) params.stock_status = statusFilter
      params.sort = overrideSort || sortBy
      // #1843: 每次取数将当前筛选/页码写入 URL（replace），浏览器后退可恢复。
      const sp = new URLSearchParams()
      if (categoryFilter) sp.set('category_id', categoryFilter)
      if (levelFilter) sp.set('level_id', levelFilter)
      if (statusFilter) sp.set('stock_status', statusFilter)
      if (searchText) sp.set('sn', searchText)
      const sortVal = overrideSort || sortBy
      if (sortVal && sortVal !== 'sort_order') sp.set('sort', sortVal)
      sp.set('page', String(page))
      sp.set('pageSize', String(pageSize))
      setSearchParams(sp.toString(), { replace: true })
      // #1843: 记忆带筛选的列表 URL，供详情页面包屑「乐器列表」返回当前状态。
      const qs = sp.toString()
      sessionStorage.setItem('instrument_list_back', qs ? `/instruments/list?${qs}` : '/instruments/list')
      const response = await instrumentsApi.list(params)
      const list = response?.data?.list || []
      setInstruments(Array.isArray(list) ? list : [])
      setPagination({
        page: response?.data?.page || page,
        pageSize: response?.data?.pageSize || pageSize,
        total: response?.data?.total || list.length || 0
      })
    } catch (error) {
      message.error(userFacingErrorMessage(error, '加载乐器失败'))
      setInstruments([])
    } finally {
      setLoading(false)
    }
  }

  const debouncedSearch = (value) => {
    setSearchText(value)
    fetchInstruments(1, pagination.pageSize)
  }

  // #1797/#2241: 分类内排序（行内上移/下移，非拖拽）。
  // 移动成功后统一回到「默认组内视图」（表头 created_at 排序与 sort_order 无关，
  // 若保持该视图会看起来“没反应”）。首/末边界为 warning 并禁用该方向。
  const sortInstrument = async (record, direction) => {
    try {
      const result = await instrumentsApi.sortInstrument(record.id, direction)
      if (result.code === 20000) {
        message.success(direction === 'up' ? '已上移' : '已下移')
        setSortBy('sort_order')
        fetchInstruments(pagination.page, pagination.pageSize, 'sort_order')
      } else {
        message.error(result.message || '排序失败')
      }
    } catch (error) {
      if (error.message === '已在最前' || error.message === '已在最后') {
        setSortBoundary((prev) => ({
          ...prev,
          [record.id]: { ...(prev[record.id] || {}), [direction]: true }
        }))
        message.warning(userFacingErrorMessage(error, '排序失败'))
        return
      }
      message.error(userFacingErrorMessage(error, '排序失败'))
    }
  }

  const fetchCategories = async () => {
    try {
      const response = await api.get('/categories')
      setCategories(response?.data?.list || [])
    } catch (error) {
      console.error('Load categories failed:', error)
    }
  }

  const businessRole = localStorage.getItem('user_business_role') || ''
  const isSiteLevelRole = businessRole === 'site_admin' || businessRole === 'site_member'

  const baseColumns = [
    {
      title: '图片',
      dataIndex: 'thumbnail',
      key: 'thumbnail',
      width: 80,
      render: (_, record) => (
        <a 
          onClick={(e) => {
            e.preventDefault()
            navigate(`/instruments/detail/${record.id}`)
          }}
          className="cursor-pointer inline-block"
        >
          <Image
            src={instrumentImageSrc(record)}
            alt="instrument"
            width={50}
            height={50}
            className="object-cover rounded"
            fallback={INSTRUMENT_IMAGE_PLACEHOLDER}
            onError={(e) => { e.currentTarget.src = INSTRUMENT_IMAGE_PLACEHOLDER }}
          />
        </a>
      )
    },
    {
      title: '识别码',
      dataIndex: 'sn',
      key: 'sn',
      width: 140,
      // #2537 D6: 识别码即详情入口（不再有独立「查看」按钮）。
      render: (text, record) => (
        <Button
          type="link"
          size="small"
          style={{ padding: 0, fontFamily: 'monospace', fontSize: 12 }}
          onClick={(e) => {
            e.stopPropagation()
            navigate(`/instruments/detail/${record.id}`)
          }}
        >
          {(text || record.sn) || '-'}
        </Button>
      )
    },
    {
      title: '分类',
      dataIndex: 'category_name',
      key: 'category_name',
      width: 120,
    },
    {
      title: '乐器分级',
      dataIndex: 'level_name',
      key: 'level_name',
      width: 100,
    },
    {
      title: '加入时间',
      dataIndex: 'created_at',
      key: 'created_at',
      width: 120,
      sorter: true,
      render: (text) => text ? formatBeijingDate(text) : '-'
    },
    {
      title: '网点',
      dataIndex: 'site_name',
      key: 'site_name',
      width: 120,
      render: (text, record) => (text || record.site_name) || '-'
    },
    {
      title: '状态',
      dataIndex: 'status',
      key: 'status',
      width: 100,
      render: (status) => {
        const statusMap = {
          available: { color: 'green', text: '可租' },
          rented: { color: 'orange', text: '租赁中' },
          maintenance: { color: 'red', text: '维修中' },
          archived: { color: 'default', text: '已下架' },
          lost: { color: 'default', text: '已丢失' }
        }
        const config = statusMap[status] || { color: 'default', text: status || '未知' }
        return <Tag color={config.color}>{config.text}</Tag>
      }
    },
    // #2537 D2: 乐器列表不再显示标准日租金 / 押金（列口径归库存监控页）。
    {
      title: '操作',
      key: 'action',
      width: 150,
      render: (_, record) => (
        <Space>
          <PermissionGate code="instrument:update">
            <Button
              type="link"
              size="small"
              icon={<ArrowUpOutlined />}
              title={sortBoundary[record.id]?.up ? '已在最前' : '上移'}
              disabled={Boolean(sortBoundary[record.id]?.up)}
              onClick={(e) => {
                e.stopPropagation()
                sortInstrument(record, 'up')
              }}
            />
            <Button
              type="link"
              size="small"
              icon={<ArrowDownOutlined />}
              title={sortBoundary[record.id]?.down ? '已在最后' : '下移'}
              disabled={Boolean(sortBoundary[record.id]?.down)}
              onClick={(e) => {
                e.stopPropagation()
                sortInstrument(record, 'down')
              }}
            />
          </PermissionGate>
          <PermissionGate code="instrument:delete">
            <Popconfirm
              title="确定要删除这个乐器吗？"
              onConfirm={() => deleteInstrument(record.id)}
              okText="确定"
              cancelText="取消"
            >
              <Button type="link" danger icon={<DeleteOutlined />}>
                删除
              </Button>
            </Popconfirm>
          </PermissionGate>
        </Space>
      )
    }
  ]
  const columns = isSiteLevelRole
    ? baseColumns.filter(col => col.key !== 'site_name')
    : baseColumns

  const viewInstrument = (id) => {
    navigate(`/instruments/detail/${id}`)
  }

  const editInstrument = (instrument) => {
    setEditingInstrument(instrument)
    setFormVisible(true)
  }

  const deleteInstrument = async (id) => {
    try {
      const result = await api.delete(`/instruments/${id}`)
      if (result.code === 20000) {
        message.success('删除成功')
        fetchInstruments(pagination.page, pagination.pageSize)
      } else {
        throw new Error(result.message || '删除失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '删除失败'))
    }
  }

  const addInstrument = () => {
    navigate('/instruments/new/edit')
  }

  const handleFormSubmit = (data) => {
    message.success('乐器保存成功')
    fetchInstruments(pagination.page, pagination.pageSize)
    setFormVisible(false)
    setEditingInstrument(null)
  }

  // Batch operations
  const handleRowSelection = {
    selectedRowKeys,
    onChange: (selectedKeys) => setSelectedRowKeys(selectedKeys)
  }

  const batchChangeStatus = async (status) => {
    if (selectedRowKeys.length === 0) {
      message.warning('请先选择要操作的乐器')
      return
    }
    
    try {
      const result = await api.put('/instruments/batch/status', {
        ids: selectedRowKeys,
        status: status
      })
      
      if (result.code === 20000) {
        message.success(`已成功更新 ${selectedRowKeys.length} 个乐器状态`)
        setSelectedRowKeys([])
        fetchInstruments(pagination.page, pagination.pageSize)
      } else {
        throw new Error(result.message || '批量操作失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '批量操作失败'))
    }
  }

  const batchDelete = async () => {
    if (selectedRowKeys.length === 0) {
      message.warning('请先选择要删除的乐器')
      return
    }
    
    Modal.confirm({
      title: '批量删除确认',
      content: `确定要删除选中的 ${selectedRowKeys.length} 个乐器吗？此操作不可恢复！`,
      okText: '确定删除',
      cancelText: '取消',
      okButtonProps: { danger: true },
      onOk: async () => {
        try {
          const result = await api.delete('/instruments/batch', {
            ids: selectedRowKeys
          })
          
          if (result.code === 20000) {
            const deletedCount = (result.deleted || []).length
            const failedItems = result.failed || []
            if (failedItems.length === 0) {
              message.success(`已成功删除 ${deletedCount} 个乐器`)
            } else {
              const reasons = failedItems.map(f => resolveErrorMessage({ message: f.reason }, f.reason)).join('；')
              Modal.warning({
                title: `成功删除 ${deletedCount} 个，${failedItems.length} 个失败`,
                content: reasons,
              })
            }
            setSelectedRowKeys([])
            fetchInstruments(pagination.page, pagination.pageSize)
          } else {
            throw new Error(result.message || '批量删除失败')
          }
        } catch (error) {
          message.error(userFacingErrorMessage(error, '批量删除失败'))
        }
      }
    })
  }

  const showBatchPriceModal = () => {
    if (selectedRowKeys.length === 0) {
      message.warning('请先选择要修改价格的乐器')
      return
    }
    batchPriceForm.resetFields()
    setBatchPriceModalVisible(true)
  }

  // #2514：批量设价走共享构建器 + 后端真实端点（PUT /instruments/batch-pricing）。
  // 原实现自拼 {ids, price_type, amount, operator} 打 /instruments/batch/price → 恒 404。
  const handleBatchPriceSubmit = async () => {
    try {
      const values = await batchPriceForm.validateFields()

      const built = buildBatchPricingPayload(selectedRowKeys, values)
      if (built.error) {
        message.error(built.error)
        return
      }

      const result = await pricingApi.batchSetPricing(built.payload)
      if (result.code !== 20000) {
        message.error(result.message || '批量价格修改失败')
        return
      }

      const feedback = batchPricingFeedback(result, selectedRowKeys.length)
      message[feedback.level](feedback.text)
      setBatchPriceModalVisible(false)
      setSelectedRowKeys([])
      fetchInstruments(pagination.page, pagination.pageSize)
    } catch (error) {
      if (error.errorFields) {
        // Form validation error
        console.error('Validation failed:', error)
      } else {
        message.error(userFacingErrorMessage(error, '批量价格修改失败'))
      }
    }
  }

  // Import/Export handlers
  const downloadTemplate = async () => {
    try {
      const blob = await fetchBlob('/instruments/batch-import/template')
      const link = document.createElement('a')
      link.href = URL.createObjectURL(blob)
      link.download = 'instruments_import_template.csv'
      link.click()
      message.success('模板下载成功')
    } catch (error) {
      message.error(userFacingErrorMessage(error, '下载模板失败'))
    }
  }

  const showExportFieldModal = () => {
    setExportFieldModalVisible(true)
  }

  const handleExport = async () => {
    if (selectedExportFields.length === 0) {
      message.warning('请至少选择一个导出字段')
      return
    }
    
    try {
      const blob = await fetchBlob('/instruments/export', {
        params: { fields: selectedExportFields.join(',') },
      })

      const url = window.URL.createObjectURL(blob)
      const link = document.createElement('a')
      link.href = url
      link.download = `instruments_export_${new Date().toISOString().split('T')[0]}.xlsx`
      link.click()
      window.URL.revokeObjectURL(url)

      setExportFieldModalVisible(false)
      message.success('导出成功')
    } catch (error) {
      message.error(userFacingErrorMessage(error, '导出失败'))
    }
  }

  // #2579 D3/D6：只暴露**有数据源**的导出字段（品牌/型号/库存/月租金已从后端 headerMap 移除），
  // 默认选中识别码 + 分类 + 状态（原默认集全是死字段）。
  const fieldOptions = [
    { label: '识别码', value: 'sn' },
    { label: '分类', value: 'category_name' },
    { label: '级别', value: 'level' },
    { label: '日租金', value: 'daily_rate' },
    { label: '押金', value: 'deposit' },
    { label: '逾期租金', value: 'overdue_daily_fee' },
    { label: '状态', value: 'status' },
    { label: '描述', value: 'description' }
  ]

  return (
    <div className="p-6">
      <style>{`
        .filter-select.ant-select .ant-select-clear {
          opacity: 1 !important;
          visibility: visible !important;
          display: block !important;
          font-size: 16px;
          right: 28px;
          margin-top: -8px;
          width: 16px;
          height: 16px;
        }
        .filter-select.ant-select .ant-select-arrow {
          opacity: 1 !important;
          visibility: visible !important;
          display: block !important;
        }
      `}</style>
      {/* Header */}
      <div className="mb-6">
        <h1 className="text-2xl font-bold text-gray-900">乐器管理</h1>
        <p className="text-gray-600 mt-1">管理可租赁的乐器信息、价格和库存</p>
      </div>

      {/* Batch Operations Toolbar */}
      {selectedRowKeys.length > 0 && (
        <div className="mb-4 p-3 bg-blue-50 border border-blue-200 rounded flex justify-between items-center">
          <div className="flex items-center">
            <span className="mr-4">已选择 <span className="font-bold">{selectedRowKeys.length}</span> 项</span>
            <Space>
              {false && <>
               <Button
                 size="small"
                 icon={<ArrowUpOutlined />}
                 onClick={() => batchChangeStatus('active')}
               >
                 批量上架
               </Button>
               <Button
                 size="small"
                 icon={<ArrowDownOutlined />}
                 onClick={() => batchChangeStatus('inactive')}
               >
                 批量下架
               </Button>
               <Button
                 size="small"
                 icon={<DollarOutlined />}
                 onClick={showBatchPriceModal}
               >
                 批量改价
               </Button>
              </>}
              <Button
                size="small"
                danger
                onClick={batchDelete}
              >
                批量删除
              </Button>
            </Space>
          </div>
          <Button size="small" onClick={() => setSelectedRowKeys([])}>取消选择</Button>
        </div>
      )}

      {/* Toolbar */}
      <div className="mb-4 flex justify-between items-center">
        <Space>
          <Input.Search
            placeholder="搜索识别码..."
            onSearch={debouncedSearch}
            allowClear
            style={{ width: 250 }}
          />
          <Select
            placeholder="选择分类"
            className="filter-select"
            style={{ width: 150 }}
            allowClear={{ clearIcon: <CloseCircleFilled style={{ fontSize: 16 }} /> }}
            onChange={setCategoryFilter}
          >
            {(filterOptions.categories || []).map(cat => (
              <Option key={cat.category_id} value={cat.category_id}>{cat.category_name}</Option>
            ))}
          </Select>
          <Select
            placeholder="乐器分级"
            className="filter-select"
            style={{ width: 150 }}
            allowClear={{ clearIcon: <CloseCircleFilled style={{ fontSize: 16 }} /> }}
            onChange={setLevelFilter}
          >
            {(filterOptions.levels || []).map(lv => (
              <Option key={lv.level_id} value={lv.level_id}>{lv.level_name}</Option>
            ))}
          </Select>
          <Select
            placeholder="选择状态"
            className="filter-select"
            style={{ width: 120 }}
            allowClear={{ clearIcon: <CloseCircleFilled style={{ fontSize: 16 }} /> }}
            onChange={setStatusFilter}
          >
            {(filterOptions.statuses || []).map(st => (
              <Option key={st.value} value={st.value}>
                {st.value === 'available' ? '可租' : st.value === 'rented' ? '已租出' : st.value === 'maintenance' ? '维修中' : st.value === 'shipping' ? '配送中' : st.value === 'reserved' ? '已预订' : st.value}
              </Option>
            ))}
          </Select>
        </Space>
        
        <Space>
          {/* #2586：后端 POST /instruments/batch-import 需要 instrument:create；
              入口按钮同口径门控，避免「按钮可见 → 点进去全 403」的死路（D6）。 */}
          <PermissionGate code="instrument:create">
            <Button
              icon={<ImportOutlined />}
              onClick={() => navigate('/instruments/batch-import')}
            >
              导入
            </Button>
          </PermissionGate>
          <PermissionGate code="instrument:create">
            <Button
              type="primary"
              icon={<PlusOutlined />}
              onClick={addInstrument}
            >
              新增乐器
            </Button>
          </PermissionGate>
        </Space>
      </div>

      {/* Note: Batch price modification removed as prices are now in expandable specifications */}

      {/* Table */}
      <Table
        columns={columns}
        dataSource={instruments}
        rowKey="id"
        loading={loading}
        rowSelection={handleRowSelection}
        onChange={(pag, _filters, sorter) => {
          const s = Array.isArray(sorter) ? sorter[0] : sorter
          const sortVal = s.order
            ? (s.order === 'ascend' ? s.field : `-${s.field}`)
            : '-created_at'
          setSortBy(sortVal)
          fetchInstruments(pag.current, pag.pageSize, sortVal)
        }}
        pagination={{
          current: pagination.page,
          pageSize: pagination.pageSize,
          total: pagination.total,
          showSizeChanger: true,
          showTotal: (total) => `共 ${total} 条`,
          onChange: (page, pageSize) => fetchInstruments(page, pageSize),
        }}
      />
      
      {/* Batch Price Modal */}
      <Modal
        title="批量修改价格"
        open={batchPriceModalVisible}
        onOk={handleBatchPriceSubmit}
        onCancel={() => setBatchPriceModalVisible(false)}
        width={500}
      >
        <Form
          form={batchPriceForm}
          layout="vertical"
        >
          <Alert
            type="info"
            showIcon
            style={{ marginBottom: 16 }}
            message="当前仅支持按日租金批量设置为固定金额"
          />
          <Form.Item
            name="price_type"
            label="价格类型"
            rules={[{ required: true, message: '请选择价格类型' }]}
          >
            <Select placeholder="请选择价格类型">
              {BATCH_PRICE_TYPE_OPTIONS.map((option) => (
                <Option key={option.value} value={option.value}>{option.label}</Option>
              ))}
            </Select>
          </Form.Item>
          
          <Form.Item
            name="operator"
            label="操作"
            rules={[{ required: true, message: '请选择操作' }]}
          >
            <Select placeholder="请选择操作">
              {BATCH_PRICE_OPERATOR_OPTIONS.map((option) => (
                <Option key={option.value} value={option.value}>{option.label}</Option>
              ))}
            </Select>
          </Form.Item>
          
          <Form.Item
            name="amount"
            label="金额（元）"
            rules={[{ required: true, message: '请输入金额' }]}
          >
            <InputNumber min={0} style={{ width: '100%' }} placeholder="输入金额" />
          </Form.Item>
        </Form>
      </Modal>
      
      {/* Export Field Selection Modal */}
      <Modal
        title="选择导出字段"
        open={exportFieldModalVisible}
        onOk={handleExport}
        onCancel={() => setExportFieldModalVisible(false)}
        width={500}
      >
        <Checkbox.Group
          value={selectedExportFields}
          onChange={setSelectedExportFields}
          style={{ width: '100%' }}
        >
          <Row gutter={[8, 8]}>
            {fieldOptions.map(option => (
              <Col span={12} key={option.value}>
                <Checkbox value={option.value}>{option.label}</Checkbox>
              </Col>
            ))}
          </Row>
        </Checkbox.Group>
      </Modal>

      <InstrumentForm
        open={formVisible}
        onCancel={() => {
          setFormVisible(false)
          setEditingInstrument(null)
        }}
        onSubmit={handleFormSubmit}
        initialData={editingInstrument}
        categories={categories}
      />
    </div>
  )
}