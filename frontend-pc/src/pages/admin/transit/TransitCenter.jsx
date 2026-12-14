// 中转中心（#1931/#1935/#1936）— 平台级中转网点管理 + 成员 + 路由配置
import { useCallback, useEffect, useState } from 'react'
import { Button, Card, Form, Input, Modal, Select, Space, Table, Tag, message, Typography } from 'antd'
import { PlusOutlined } from '@ant-design/icons'
import { api } from '../../../services/api'
import { resolveErrorMessage } from '../../../services/errorMessages'
import SiteMemberManagement from '../../../components/SiteMemberManagement'
import FormConflictAlert from '../../../components/FormConflictAlert'
import { conflictText, isBusinessCorrectableConflict } from '../../../utils/formConflict'
// #3261：网点类型标签唯一判定源（本页列表复用，禁止再内联枚举映射）。
import { siteTypeLabel } from '../../../utils/siteType'

const { Text } = Typography

// #2597：本页所有失败提示走唯一出口（#2497/#2489 口径）——5xx 中文内部诊断不透传，
// 业务码走 code_map、可读中文透传；ASCII 机器串不外溢。
// 页面禁止直出 r.message / e.message（后端技术串会原样到达用户）。
const showError = (err, fallback) => {
  const isObject = err && typeof err === 'object'
  const code = isObject ? err.code : undefined
  const msg = isObject ? err.message : String(err || '')
  message.error(resolveErrorMessage({ code, message: msg }, fallback))
}

// #1938: 中转成员角色仅两类，静态注入（不复用 /admin/roles——其权限门与中转中心不同）
const TRANSIT_ROLES = [
  { code: 'site_admin', name: '中转网点管理员' },
  { code: 'site_member', name: '中转网点员工' },
]

export default function TransitCenter() {
  const [sites, setSites] = useState([])
  const [routes, setRoutes] = useState([])
  const [controlledSites, setControlledSites] = useState([])
  const [loading, setLoading] = useState(false)

  const [siteModalOpen, setSiteModalOpen] = useState(false)
  const [editingSite, setEditingSite] = useState(null)
  const [siteForm] = Form.useForm()

  const [memberModalOpen, setMemberModalOpen] = useState(false)
  const [memberSite, setMemberSite] = useState(null)

  const [routeModalOpen, setRouteModalOpen] = useState(false)
  const [routeForm] = Form.useForm()

  // #2489（沿用 #2480 D8）：业务可纠正冲突用表单内持久提示，不用 3 秒 toast。
  const [siteConflict, setSiteConflict] = useState('')
  const [routeConflict, setRouteConflict] = useState('')

  const fetchAll = useCallback(async () => {
    setLoading(true)
    try {
      // #1936 audit Bug1: GET /api/sites 不存在 → 改用平台级受控网点列表端点
      const [s, r, cs] = await Promise.all([
        api.get('/admin/transit-sites'),
        api.get('/transit-routes'),
        api.get('/admin/controlled-sites'),
      ])
      if (s.code === 20000) setSites(s.data?.list || [])
      if (r.code === 20000) setRoutes(r.data?.list || [])
      // 后端已按 controlled 商户 + 非中转类型过滤，前端无需再筛
      if (cs.code === 20000) setControlledSites(cs.data?.list || [])
    } catch (e) {
      showError(e, '加载失败，请重试')
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => { fetchAll() }, [fetchAll])

  const openCreate = () => {
    setEditingSite(null)
    setSiteConflict('') // #2489 D8：打开表单即清空陈旧冲突提示
    siteForm.resetFields()
    setSiteModalOpen(true)
  }

  const openEdit = (site) => {
    setEditingSite(site)
    setSiteConflict('')
    siteForm.setFieldsValue(site)
    setSiteModalOpen(true)
  }

  const handleSiteSubmit = async () => {
    const values = await siteForm.validateFields()
    setSiteConflict('') // #2489 D8：提交开始即清空陈旧冲突提示
    const isEdit = Boolean(editingSite)
    try {
      // #2674 D8：创建/编辑共用一条「先判响应码、再决定成功」的路径。
      // 编辑分支此前不看响应码（`await api.put(...)` 后无条件 success）→ 409/40002
      // 这类可纠正冲突会被显示成「已更新」，用户以为改名成功（名称真值已分裂）。
      const r = isEdit
        ? await api.put(`/admin/transit-sites/${editingSite.id}`, values)
        : await api.post('/admin/transit-sites', values)
      if (r.code !== 20000) {
        // #2489：业务可纠正冲突（409 / 40002）落表单内常驻提示，不用瞬时 toast。
        if (isBusinessCorrectableConflict(r)) {
          setSiteConflict(conflictText(r, isEdit ? '更新失败，请调整后重试' : '创建失败，请调整后重试'))
          return
        }
        message.error(r.message || (isEdit ? '更新失败' : '创建失败'))
        return
      }
      message.success(isEdit ? '已更新' : '中转网点已创建')
      setSiteConflict('')
      setSiteModalOpen(false)
      fetchAll()
    } catch (e) {
      // 400/403/5xx 由传输层抛出（#2563 契约），异常文案唯一出口 = userFacingErrorMessage。
      if (isBusinessCorrectableConflict(e)) {
        setSiteConflict(conflictText(e, isEdit ? '更新失败，请调整后重试' : '创建失败，请调整后重试'))
        return
      }
      // #2597：命名空间主组织配置异常（50014）属持久配置问题，重试无用 → 常驻提示条而非瞬时 toast。
      if (Number(e?.code) === 50014) {
        setSiteConflict(e.message || '命名空间主组织配置异常（应为 1 个），请联系平台管理员处理')
        return
      }
      showError(e, isEdit ? '更新失败，请重试' : '创建失败，请重试')
    }
  }

  const handleDeactivate = async (site) => {
    try {
      const r = await api.delete(`/admin/transit-sites/${site.id}`)
      if (r.code === 20000) { message.success('已停用'); fetchAll() }
      else showError(r, '停用失败，请先解除路由引用')
    } catch (e) {
      showError(e, '停用失败，请先解除路由引用')
    }
  }

  const openMembers = (site) => {
    setMemberSite(site)
    setMemberModalOpen(true)
  }

  const handleRouteCreate = async () => {
    const values = await routeForm.validateFields()
    setRouteConflict('') // #2489 D8：提交开始即清空
    try {
      const r = await api.post('/transit-routes', values)
      if (r.code === 20000) {
        message.success('路由已创建')
        setRouteConflict('')
        setRouteModalOpen(false)
        routeForm.resetFields()
        fetchAll()
        return
      }
      if (isBusinessCorrectableConflict(r)) {
        setRouteConflict(conflictText(r, '创建失败，请调整后重试'))
        return
      }
      message.error(r.message || '创建路由失败，请重试')
    } catch (e) {
      // #2597：5xx/4xx 由 apiError 抛 ApiError（含 code），必须接住，否则用户看不到提示。
      if (isBusinessCorrectableConflict(e)) {
        setRouteConflict(conflictText(e, '创建失败，请调整后重试'))
        return
      }
      if (Number(e?.code) === 50014) {
        setRouteConflict(e.message || '命名空间主组织配置异常（应为 1 个），请联系平台管理员处理')
        return
      }
      showError(e, '创建路由失败，请重试')
    }
  }

  const handleRouteDelete = async (routeId) => {
    try {
      const r = await api.delete(`/transit-routes/${routeId}`)
      if (r.code === 20000) { message.success('路由已删除'); fetchAll() }
      else showError(r, '删除路由失败，请重试')
    } catch (e) {
      showError(e, '删除路由失败，请重试')
    }
  }

  return (
    <div style={{ padding: 24 }}>
      <Card title="中转网点（平台直辖）" extra={
        <Button type="primary" icon={<PlusOutlined />} onClick={openCreate}>创建中转网点</Button>
      } style={{ marginBottom: 16 }}>
        <Table
          rowKey="id"
          loading={loading}
          dataSource={sites}
          columns={[
            { title: '名称', dataIndex: 'name', key: 'name' },
            { title: '类型', dataIndex: 'type', key: 'type', render: v => <Tag color="purple">{siteTypeLabel(v)}</Tag> },
            { title: '地址', dataIndex: 'address', key: 'address' },
            { title: '电话', dataIndex: 'phone', key: 'phone' },
            { title: '路由引用', dataIndex: 'route_count', key: 'route_count', render: v => <Tag color={v > 0 ? 'blue' : 'default'}>{v} 条</Tag> },
            { title: '成员', dataIndex: 'member_count', key: 'member_count' },
            { title: '状态', dataIndex: 'status', key: 'status', render: v => <Tag color={v === 'active' ? 'green' : 'default'}>{v === 'active' ? '启用' : '停用'}</Tag> },
            { title: '操作', key: 'ops', render: (_, s) => (
              <Space>
                <Button size="small" onClick={() => openEdit(s)}>编辑</Button>
                <Button size="small" onClick={() => openMembers(s)}>成员</Button>
                {s.status === 'active' && <Button size="small" danger onClick={() => handleDeactivate(s)}>停用</Button>}
              </Space>
            )},
          ]}
          pagination={false}
        />
      </Card>

      <Card title="中转路由（受控网点 ↔ 中转网点）" extra={
        <Button type="primary" icon={<PlusOutlined />} onClick={() => setRouteModalOpen(true)}>新增路由</Button>
      }>
        <Table
          rowKey="id"
          loading={loading}
          dataSource={routes}
          columns={[
            { title: '受控网点', dataIndex: 'controlled_site_id', key: 'cs', render: v => <Text code>{String(v).slice(0, 8)}</Text> },
            { title: '中转网点', dataIndex: 'transit_site_id', key: 'ts', render: v => {
              const s = sites.find(x => x.id === v)
              return s ? s.name : <Text code>{String(v).slice(0, 8)}</Text>
            }},
            { title: '默认', dataIndex: 'is_default', key: 'is_default', render: v => v ? <Tag color="green">默认</Tag> : '-' },
            { title: '优先级', dataIndex: 'priority', key: 'priority' },
            { title: '操作', key: 'ops', render: (_, r) => <Button size="small" danger onClick={() => handleRouteDelete(r.id)}>删除</Button> },
          ]}
          pagination={false}
        />
      </Card>

      {/* 创建/编辑中转网点 */}
      <Modal
        title={editingSite ? '编辑中转网点' : '创建中转网点'}
        open={siteModalOpen}
        onOk={handleSiteSubmit}
        onCancel={() => { setSiteConflict(''); setSiteModalOpen(false) }}
        destroyOnClose
      >
        <FormConflictAlert text={siteConflict} testId="transit-site-conflict" />
        {/* #2489 D8（Round 9）：字段编辑即清空陈旧冲突提示。 */}
        <Form form={siteForm} layout="vertical" onValuesChange={() => { if (siteConflict) setSiteConflict('') }}>
          <Form.Item name="name" label="名称" rules={[{ required: true, message: '请输入名称' }]}>
            <Input placeholder="如 北京中转站" />
          </Form.Item>
          <Form.Item name="address" label="地址（必填，物流面单用）" rules={[{ required: true, message: '请输入地址' }]}>
            <Input placeholder="详细地址" />
          </Form.Item>
          <Form.Item name="phone" label="电话（必填）" rules={[{ required: true, message: '请输入电话' }]}>
            <Input placeholder="联系电话" />
          </Form.Item>
          <Form.Item name="contact_name" label="联系人（可选）">
            <Input placeholder="联系人姓名" />
          </Form.Item>
        </Form>
      </Modal>

      {/* 成员管理（#1938：复用网点成员管理组件 SiteMemberManagement） */}
      <Modal
        title={`成员管理 — ${memberSite?.name || ''}`}
        open={memberModalOpen}
        footer={null}
        onCancel={() => setMemberModalOpen(false)}
        width={720}
        destroyOnClose
      >
        {memberSite && (
          <SiteMemberManagement
            siteId={memberSite.id}
            membersBase="/admin/transit-sites"
            roles={TRANSIT_ROLES}
            onRefresh={fetchAll}
          />
        )}
      </Modal>

      {/* 新增路由 */}
      <Modal
        title="新增中转路由（受控网点 → 中转网点）"
        open={routeModalOpen}
        onOk={handleRouteCreate}
        onCancel={() => { setRouteConflict(''); setRouteModalOpen(false) }}
        destroyOnClose
      >
        <FormConflictAlert text={routeConflict} testId="transit-route-conflict" />
        {/* #2489 D8（Round 9）：字段编辑即清空陈旧冲突提示。 */}
        <Form form={routeForm} layout="vertical" onValuesChange={() => { if (routeConflict) setRouteConflict('') }}>
          <Form.Item name="controlled_site_id" label="受控网点" rules={[{ required: true, message: '请选择受控网点' }]}>
            <Select placeholder="选择受控网点" options={controlledSites.map(s => ({ value: s.id, label: s.name }))} />
          </Form.Item>
          <Form.Item name="transit_site_id" label="中转网点" rules={[{ required: true, message: '请选择中转网点' }]}>
            <Select placeholder="选择中转网点" options={sites.map(s => ({ value: s.id, label: s.name }))} />
          </Form.Item>
          <Form.Item name="is_default" label="设为默认" initialValue={false}>
            <Select options={[{ value: true, label: '是' }, { value: false, label: '否' }]} />
          </Form.Item>
        </Form>
      </Modal>
    </div>
  )
}