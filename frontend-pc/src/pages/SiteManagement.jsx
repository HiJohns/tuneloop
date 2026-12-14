import { useState, useEffect } from 'react'
import { Card, Tree, Descriptions, Button, Modal, Form, Input, Select, message, Spin, Empty, Space, Popconfirm, Tabs, Tag } from 'antd'
import { PlusOutlined, EditOutlined, DeleteOutlined, TeamOutlined, UserOutlined, EnvironmentOutlined, SearchOutlined, UploadOutlined } from '@ant-design/icons'
import { useNavigate, useParams, useLocation } from 'react-router-dom'
import { sitesApi, api } from '../services/api'
import Logger from '../utils/logger'
import SiteMemberManagement from '../components/SiteMemberManagement'
import FormConflictAlert from '../components/FormConflictAlert'
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict'
import { isMerchantAdminRole, readCachedBusinessRole } from '../utils/businessRole'
// #3261：网点类型（sites.type）唯一判定源——标签映射、下拉选项、提交 payload 都从这里出。
import { siteTypeLabel, buildTypeOptions, buildSitePayload, FRANCHISE_CLOSED_HINT } from '../utils/siteType'
import { userFacingErrorMessage } from '../services/apiError';
 
const { Option } = Select

export default function SiteManagement() {
  const navigate = useNavigate()
  const { id } = useParams()
  const location = useLocation()

  // Sync URL → state
  useEffect(() => {
    if (location.pathname === '/organization/sites/new') {
      setViewMode('form')
      setFormMode('create')
      setEditingSite({ parent_id: null })
      form.resetFields()
      setManagerInfo({ name: '', id: null, email: '', phone: '' })
      resetManagerState()
    } else if (location.pathname.includes('/edit')) {
      setViewMode('form')
      setFormMode('edit')
    } else if (location.pathname.includes('/new')) {
      setViewMode('form')
      setFormMode('create')
      if (id && selectedSite) {
        setEditingSite({ parent_id: id })
      }
    } else if (id) {
      setViewMode('detail')
    } else {
      setViewMode('detail')
    }
  }, [location.pathname, id])
  const [treeData, setTreeData] = useState([])
  const [selectedSite, setSelectedSite] = useState(null)
  const [editingSite, setEditingSite] = useState(null)
  const [loading, setLoading] = useState(true)
  const [form] = Form.useForm()
  const [saving, setSaving] = useState(false)
  const [managerInfo, setManagerInfo] = useState({ name: '', id: null, email: '', phone: '' })
  const [createUserModalVisible, setCreateUserModalVisible] = useState(false)
  const [createUserForm] = Form.useForm()
  const [viewMode, setViewMode] = useState('detail') // 'detail' | 'form'
  const [formMode, setFormMode] = useState('create') // 'create' | 'edit'
  const [lookupLoading, setLookupLoading] = useState(false)
  const [lookupError, setLookupError] = useState({ message: '', visible: false })
  const [expandedKeys, setExpandedKeys] = useState([])
  const [selectedKeys, setSelectedKeys] = useState([])
  const [transitSites, setTransitSites] = useState([])
  const [userRole, setUserRole] = useState('')
  const [searchText, setSearchText] = useState('')
  const [searchResults, setSearchResults] = useState([])
  const [conflictMessage, setConflictMessage] = useState('')
  // #2480 v2（D5/D8）：业务可纠正冲突（40900 等）用持久提示，不用 3 秒 toast。
  const [formConflict, setFormConflict] = useState('')
  const [isMerchantAdmin, setIsMerchantAdmin] = useState(false)
  const [merchantOptions, setMerchantOptions] = useState([])

  useEffect(() => {
    // Load user role from localStorage
    const userInfo = localStorage.getItem('user_info')
    if (userInfo) {
      try {
        const info = JSON.parse(userInfo)
        setUserRole(info.role || '')
        // #2686 D1：商户管理员判定取权威业务角色（来源 GET /users/me 的
        // business_role），不再用 user_info 的「租户等于组织」结构特征推断。
        const merchantAdmin = isMerchantAdminRole(readCachedBusinessRole())
        setIsMerchantAdmin(merchantAdmin)
        if (!merchantAdmin) {
          // #2266：平台代建需选择目标商户（后端仍做越权校验）
          api.get('/merchants?pageSize=100').then((res) => {
            if (res?.code === 20000) setMerchantOptions(res.data?.list || [])
          }).catch(() => {})
        }
      } catch (e) {
        setUserRole('')
      }
    }
    fetchSiteTree()
    loadTransitSites()
  }, [])

  const loadTransitSites = async () => {
    try {
      const res = await fetch('/api/public/sites?type=transit')
      const json = await res.json()
      if (json.code === 20000) setTransitSites(json.data?.list || [])
    } catch (e) {
      console.error('Failed to load transit sites:', e)
    }
  }

  const fetchSiteTree = async () => {
    Logger.state('SiteManagement', { status: 'fetchSiteTree', action: 'START' })
    try {
      setLoading(true)
      Logger.api('/sites/tree', 'GET', { action: 'fetchSiteTree' })
      const result = await sitesApi.getTree()
      if (result.code === 20000) {
        const sites = result.data?.list || []
        Logger.state('SiteManagement', { sitesCount: sites.length, treeNodesCount: sites.length })
        setTreeData(sites.map(site => convertToTreeNode(site)))
      } else {
        Logger.warn('SITE', 'Unexpected result code:', result.code)
      }
    } catch (err) {
      Logger.error('SITE', 'fetchSiteTree error:', err)
      message.error(userFacingErrorMessage(err, '加载网点数据失败'))
    } finally {
      setLoading(false)
      Logger.state('SiteManagement', { status: 'fetchSiteTree', action: 'END' })
    }
  }

  const convertToTreeNode = (site) => ({
    key: site.id,
    title: site.name,
    icon: site.hasChildren ? <TeamOutlined /> : <EnvironmentOutlined />,
    data: site,
    isLeaf: !site.hasChildren,
  })

  const loadChildren = async (siteId) => {
    try {
      const result = await sitesApi.getTree(siteId)
      if (result.code === 20000) {
        return (result.data?.list || []).map(convertToTreeNode)
      }
      return []
    } catch (err) {
      Logger.error('SITE', 'Failed to load children:', err)
      return []
    }
  }

  const onSelect = (selectedKeys) => {
    setSelectedKeys(selectedKeys)
    if (selectedKeys.length > 0) {
      navigate('/organization/sites/' + selectedKeys[0])
      const findSite = (nodes, id) => {
        for (const node of nodes) {
          if (node.key === id) return node.data
          if (node.children) {
            const found = findSite(node.children, id)
            if (found) return found
          }
        }
        return null
      }
      const site = findSite(treeData, selectedKeys[0])
      setSelectedSite(site)
    } else {
      setSelectedSite(null)
    }
  }

  const refreshAndSelectTreeNode = async (siteId) => {
    Logger.state('SiteManagement', { action: 'refreshAndSelectTreeNode', siteId })
    
    const result = await sitesApi.getTree()
    const sites = result.data?.list || []
    setTreeData(sites.map(site => convertToTreeNode(site)))
    setSelectedKeys([siteId])
    
    const freshSite = sites.find(s => s.id === siteId)
    if (freshSite) setSelectedSite(freshSite)
    
    setExpandedKeys(prev => [...new Set([...prev, siteId])])
  }

  const resetManagerState = () => {
    setSearchResults([])
    setConflictMessage('')
  }

  const handleCreateTopLevel = () => {
    navigate('/organization/sites/new')
    setEditingSite({ parent_id: null })
    setFormMode('create')
    form.resetFields()
    setManagerInfo({ name: '', id: null, email: '', phone: '' })
    setViewMode('form')
    setLookupError({ message: '', visible: false })
    resetManagerState()
  }

  const handleCreateSubSite = () => {
    if (!selectedSite) {
      message.warning('请先选择一个网点')
      return
    }
    navigate('/organization/sites/' + selectedSite.id + '/new')
    Logger.state('SiteManagement', { action: 'handleCreateSubSite', parentId: selectedSite.id })
    setEditingSite({ parent_id: selectedSite.id })
    setFormMode('create')
    form.resetFields()
    setManagerInfo({ name: '', id: null, email: '', phone: '' })
    setViewMode('form')
    setLookupError({ message: '', visible: false })
    resetManagerState()
  }

  const handleEdit = () => {
    if (!selectedSite) return
    navigate('/organization/sites/' + selectedSite.id + '/edit')
    setEditingSite({ ...selectedSite })
    setFormMode('edit')
    form.setFieldsValue(selectedSite)
    resetManagerState()
    if (selectedSite.manager?.id) {
      setManagerInfo({ 
        name: selectedSite.manager.name, 
        id: selectedSite.manager.id,
        email: selectedSite.manager.email || '',
        phone: selectedSite.manager.phone || ''
      })
    } else {
      setManagerInfo({ name: '', id: null, email: '', phone: '' })
    }
    setViewMode('form')
    setLookupError({ message: '', visible: false })
  }

  const handleDelete = async () => {
    if (!selectedSite) return
    try {
      await sitesApi.delete(selectedSite.id)
      message.success('删除成功')
      setSelectedSite(null)
      fetchSiteTree()
    } catch (err) {
      message.error(userFacingErrorMessage(err, '删除失败'))
    }
  }

  const handleSubmit = async () => {
    try {
      const values = await form.validateFields()
      
      Logger.state('SiteManagement', { action: 'handleSubmit', editingSite, values })
      
      const siteData = buildSitePayload({ values, mode: formMode, editingSite })
      
      Logger.log('SITE', 'siteData:', siteData)
      
      setSaving(true)
      setConflictMessage('')
      setFormConflict('') // #2480 D8：提交开始即清空陈旧冲突提示
      
      let result;
      if (formMode === 'edit' && editingSite?.id) {
        result = await sitesApi.update(editingSite.id, siteData);
      } else {
        result = await sitesApi.create(siteData);
      }

      if (result.code === 40901 && result.data?.conflicts) {
        const options = result.data.conflicts.map(u => ({
          value: u.id,
          label: `${u.name || ''} (${u.email || ''}) - ${(u.matched_fields || []).join(', ')}`,
          user: u,
        }))
        setSearchResults(options)
        setConflictMessage('以下用户已存在，请选择：')
        return
      }
      
      // #2480 v2：409 业务冲突改为表单内持久提示（D7 共享件），并清除旧提示后重新设置。
      if (isBusinessCorrectableConflict(result)) {
        setFormConflict(conflictText(result, '网点名称已存在'))
        return
      }
      
      if (formMode === 'edit') {
        if (result.data?.updated) {
          message.success('更新成功')
          setFormConflict('') // #2480 D8：成功后清空
          setViewMode('detail')
        }
      } else if (result.data?.id) {
        Logger.state('SiteManagement', { action: 'siteCreated', siteId: result.data.id })
        await refreshAndSelectTreeNode(result.data.id)
        setFormConflict('') // #2480 D8：成功后清空
        setViewMode('detail')
      }
      
      form.resetFields()
      setEditingSite(null)
      
    } catch (err) {
      if (err.errorFields) return
      Logger.error('SITE', 'handleSubmit error:', err)
      // #2563：HTTP 400 的业务可纠正冲突（如参数不合法、商户 org 缺失、锚点网点禁止改名，
      // 对应 backend/handlers/site.go:233/273/277/608 的 40002）在传输层以 Error 抛出并带 code，
      // 这里用共享 rubric 判定后落到表单内持久提示；其余错误保持瞬时 toast。
      // 注意：网点重名走 HTTP 409 + 40900（site.go 的 duplicate name 分支 / IAM org 名冲突），
      // 由 handleSubmit 的 try 内分支处理，不进入本 catch。
      if (isBusinessCorrectableConflict(err)) {
        setFormConflict(conflictText(err, '请修改后重新提交'))
        return
      }
      message.error(userFacingErrorMessage(err, '操作失败'))
    } finally {
      setSaving(false)
    }
  }

  const renderEmptyState = () => (
    <div className="flex flex-col items-center justify-center h-full text-gray-400">
      <TeamOutlined style={{ fontSize: 64, marginBottom: 16 }} />
      <p className="text-lg mb-4">暂无网点数据</p>
      <Button type="primary" icon={<PlusOutlined />} onClick={handleCreateTopLevel}>
        创建顶级网点
      </Button>
    </div>
  )

  if (loading) {
    return (
      <div className="flex items-center justify-center h-64">
        <Spin size="large" />
      </div>
    )
  }

  return (
    <div>
      <div className="flex gap-4" style={{ minHeight: 'calc(100vh - 160px)' }}>
        <Card 
          title="网点结构" 
          className="w-1/3"
          extra={
            <Space>
              <Button 
                type="primary" 
                size="small" 
                icon={<PlusOutlined />} 
                onClick={handleCreateTopLevel}
              >
                创建顶级网点
              </Button>
              <Button
                size="small"
                icon={<UploadOutlined />}
                onClick={() => navigate('/organization/sites/bulk-import')}
              >
                批量导入
              </Button>

            </Space>
          }
        >
          {treeData.length === 0 ? (
            renderEmptyState()
          ) : (
            <>
              <Input
                prefix={<SearchOutlined />}
                placeholder="搜索网点"
                allowClear
                size="small"
                style={{ marginBottom: 12 }}
                value={searchText}
                onChange={(e) => setSearchText(e.target.value)}
              />
              <Tree
                showIcon
                treeData={treeData}
                selectedKeys={selectedKeys}
                expandedKeys={expandedKeys}
                onSelect={onSelect}
                onExpand={setExpandedKeys}
filterTreeNode={(node) => {
                  if (!searchText) return true
                  return String(node.title).toLowerCase().includes(searchText.toLowerCase())
                }}
                loadData={async (node) => {
                  const children = await loadChildren(node.key)
                  const updateTree = (nodes) => {
                    return nodes.map((n, i) => {
                      if (n.key === node.key) {
                        return { ...n, children }
                      }
                      if (n.children) {
                        return { ...n, children: updateTree(n.children) }
                      }
                      return n
                    })
                  }
                  setTreeData(updateTree(treeData))
                }}
              />
            </>
          )}
        </Card>

        <div className="flex-1">
          {viewMode === 'detail' && selectedSite ? (
            <>
              <Card className="mb-4">
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', flexWrap: 'wrap', gap: 12 }}>
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <Space align="center" wrap>
                      <h2 style={{ margin: 0, fontSize: 18, fontWeight: 600 }}>{selectedSite.name}</h2>
                      {selectedSite.type && <Tag color="blue">{siteTypeLabel(selectedSite.type)}</Tag>}
                    </Space>
                  </div>
                  <Space wrap>
                    <Button type="primary" icon={<PlusOutlined />} onClick={handleCreateSubSite}>创建下级网点</Button>
                    <Button icon={<EditOutlined />} onClick={handleEdit}>编辑</Button>
                    <Popconfirm
                      title="确定要删除该网点吗？"
                      onConfirm={handleDelete}
                      okText="确定"
                      cancelText="取消"
                    >
                      <Button danger icon={<DeleteOutlined />}>删除</Button>
                    </Popconfirm>
                  </Space>
                </div>
              </Card>

              <Card>
                <Tabs defaultActiveKey="info">
                  <Tabs.TabPane tab="基本信息" key="info">
                    <Descriptions column={2} bordered size="small">
                      <Descriptions.Item label="网点ID">{selectedSite.id}</Descriptions.Item>
                      <Descriptions.Item label="网点名称">{selectedSite.name}</Descriptions.Item>
                      <Descriptions.Item label="网点类型">{siteTypeLabel(selectedSite.type)}</Descriptions.Item>
                      <Descriptions.Item label="地址" span={2}>{selectedSite.address || '-'}</Descriptions.Item>
                       <Descriptions.Item label="联系电话">{selectedSite.phone || '-'}</Descriptions.Item>
                       <Descriptions.Item label="父级网点">
                        {selectedSite.parent_id ? '有' : '顶级网点'}
                      </Descriptions.Item>
                    </Descriptions>
                  </Tabs.TabPane>
                  
                  <Tabs.TabPane tab="成员管理" key="members">
                    <SiteMemberManagement 
                      siteId={selectedSite.id} 
                      onRefresh={() => {}}
                    />
                  </Tabs.TabPane>
                </Tabs>
              </Card>
            </>
          ) : viewMode === 'detail' && !selectedSite ? (
            <Empty description="请选择左侧网点查看详情" />
          ) : null}
          
          {viewMode === 'form' && (
            <Card 
              title={formMode === 'edit' ? '编辑网点' : '创建网点'}
              extra={
                <Space>
                  <Button onClick={() => {
                    navigate('/organization/sites')
                    form.resetFields()
                    setManagerInfo({ name: '', id: null, email: '', phone: '' })
                    setLookupError({ message: '', visible: false })
                    setConflictMessage('')
                    setFormConflict('') // #2480 D8：取消时清空
                  }}>取消</Button>
                  <Button 
                    type="primary" 
                    onClick={handleSubmit}
                    loading={lookupLoading || saving}
                    disabled={lookupLoading || saving}
                  >
                    提交
                  </Button>
                </Space>
              }
            >
              <Form form={form} layout="vertical" data-testid="site-form" onFinish={handleSubmit} initialValues={{ type: 'direct' }}>
                <Form.Item
                  name="name"
                  label="网点名称"
                  rules={[{ required: true, message: '请输入网点名称' }]}
                  data-testid="site-form-name"
                >
                  <Input
                    placeholder="请输入网点名称"
                    onChange={() => { if (formConflict) setFormConflict('') }} // #2480 D8：改名即清空
                  />
                </Form.Item>

                {/* #2480 v2：业务冲突持久提示（D7 共享件；40900 不再走 toast） */}
                <FormConflictAlert text={formConflict} testId="site-form-conflict" />

                {!isMerchantAdmin && (
                  <Form.Item
                    name="merchant_id"
                    label="目标商户"
                    data-testid="site-form-merchant"
                    extra="平台代建时必须选择目标商户；商户管理员无需填写"
                  >
                    <Select placeholder="请选择目标商户" allowClear showSearch optionFilterProp="children">
                      {merchantOptions.map(m => (
                        <Option key={m.id} value={m.id}>
                          {m.name}{m.org_id ? `（${m.org_id.slice(0, 8)}…）` : ''}
                        </Option>
                      ))}
                    </Select>
                  </Form.Item>
                )}

                <Form.Item
                  name="type"
                  label="网点类型"
                  data-testid="site-form-type"
                  extra={FRANCHISE_CLOSED_HINT}
                >
                  <Select
                    placeholder="请选择网点类型"
                    allowClear={formMode === 'create'}
                    disabled={formMode === 'edit'}
                    options={buildTypeOptions({ mode: formMode, currentValue: editingSite?.type })}
                  />
                </Form.Item>

                <Form.Item
                  name="address"
                  label="地址"
                  data-testid="site-form-address"
                >
                  <Input placeholder="请输入地址" />
                </Form.Item>

                <Form.Item
                  name="phone"
                  label="联系电话"
                  data-testid="site-form-phone"
                >
                   <Input placeholder="请输入联系电话" />
                 </Form.Item>

                 <Form.Item
                   name="postal_code"
                   label="邮编"
                   data-testid="site-form-postal"
                 >
                   <Input placeholder="请输入邮编" />
                 </Form.Item>

                 <Form.Item
                   name="transit_site_id"
                   label="中转网点"
                   data-testid="site-form-transit"
                 >
                   <Select placeholder="请选择中转网点" allowClear>
                     {transitSites.map(s => (
                       <Option key={s.id} value={s.id}>
                         {s.name}（{s.address || ''}）
                       </Option>
                     ))}
                   </Select>
                 </Form.Item>
               </Form>
            </Card>
          )}
        </div>
      </div>
    </div>
  )
}
