import { useState, useEffect } from 'react'
import { useNavigate } from 'react-router-dom'
import { Table, Input, Button, Space, Modal, Form, InputNumber, Select, Switch, message, Tag, Typography, Collapse, Image, Divider, Alert, Radio, Empty, Spin, Tooltip } from 'antd'
import { DownloadOutlined, IdcardOutlined, ScanOutlined, CheckCircleOutlined, WarningOutlined, QuestionCircleOutlined } from '@ant-design/icons'
import { api, faceReviewApi, fetchBlob } from '../../services/api'
import IdPhotoDisplay from '../../components/IdPhotoDisplay'
import FormConflictAlert from '../../components/FormConflictAlert'
import { conflictText, isBusinessCorrectableConflict } from '../../utils/formConflict'
import { formatBeijingDate, formatBeijingDateTimeShort } from '../../utils/date'
import { shouldShowWarning, orphanTitle, orphanEmptyText, isEmptyState } from '../../utils/orphanPanel'
import { resolveIdCardEditState } from '../../utils/idCardInfo'
import { userFacingErrorMessage } from '../../services/apiError';

const { Text } = Typography

const SECOND_DOC_LABELS = { student: '学生证', teacher: '教职工证', work: '工作证', other: '其他' }

const VERIFY_STATUS = {
  none: { label: '未上传证件照', color: 'default' },
  uploaded: { label: '已上传证件照', color: 'blue' },
  pending_review: { label: '审核中', color: 'gold' },
  verified: { label: '已核身', color: 'green' },
  rejected: { label: '审核驳回', color: 'red' },
}

// #2773：孤儿面板「来源 / 原因」两列的唯一文案映射。
// ledger = 创建回滚失败时登记的台账行（active + 已带组织关系，IAM 扫描永远看不到）；
// iam_scan = 旧四条判定命中的 IAM 扫描行。
const ORPHAN_SOURCE_LABELS = { ledger: '台账', iam_scan: 'IAM 扫描' }
const ORPHAN_REASON_LABELS = { bind_failed: '绑定组织失败', local_tx_failed: '本地事务失败' }

function idCardStatus(user) {
  if (!user) return 'none'
  if (user.face_verified) return 'verified'
  if (user.real_name) return 'collected'
  if (user.id_photo_front || user.id_photo_back || user.id_photo_other) return 'provided'
  return 'none'
}

export default function UserManagement() {
  const navigate = useNavigate()
  const [list, setList] = useState([])
  const [total, setTotal] = useState(0)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [search, setSearch] = useState('')
  // #2064: 账户管理筛选（all/customer/staff）
  const [personnelType, setPersonnelType] = useState('all')
  const [loading, setLoading] = useState(false)
  const [detailVisible, setDetailVisible] = useState(false)
  const [current, setCurrent] = useState(null)
  const [idPhotos, setIdPhotos] = useState({ front: '', back: '', other: '' })
  const [detail, setDetail] = useState(null)
  const [idCardForm] = Form.useForm()
  // #2487 / #2480 v2：业务可纠正冲突（rubric 40002/40004/40005/40900）的表单内持久提示。
  const [idCardConflict, setIdCardConflict] = useState('')
  const [form] = Form.useForm()
  const [grantVisible, setGrantVisible] = useState(false)
  const [grantForm] = Form.useForm()
  const [granting, setGranting] = useState(false)
  // #2487 Round 2 Bug 2：加赠乐币的 40002（reason 空白 trim 后为空 / amount 非正）是
  // 用户改输入即可重试的业务可纠正冲突 → 与身份证 Tab 同口径用持久提示。
  const [grantConflict, setGrantConflict] = useState('')
  // #2369：IAM 孤儿账号（pending + org_id 空 + 本地无 iam_sub + ≥60 分钟）。
  // 仅系统管理员可访问（后端 requireSystemAdmin 40300）；本地无任何记录，清理即物理删除 IAM 账号。
  const [orphanOpen, setOrphanOpen] = useState(false)
  const [orphans, setOrphans] = useState([])
  const [orphanLoading, setOrphanLoading] = useState(false)
  const [orphanSelected, setOrphanSelected] = useState([])
  const [orphanPurging, setOrphanPurging] = useState(false)
  // #2469: 接住后端扫描统计 + 失败态（供空态文案与错误占位使用）。
  const [orphanScanned, setOrphanScanned] = useState(null)
  const [orphanMinAge, setOrphanMinAge] = useState(null)
  // #2470：旧 IAM 无孤儿端点时后端回退到「可见 pending」，必须中性告知，不能假装全量。
  const [orphanFallback, setOrphanFallback] = useState(false)
  const [orphanError, setOrphanError] = useState('')
  // Module 2: face batches (read-only, review via face-review queue #1813)
  const [batches, setBatches] = useState([])

  const fetchList = async (p = page, ps = pageSize, s = search, pt = personnelType) => {
    setLoading(true)
    try {
      const params = { page: p, pageSize: ps, search: s }
      if (pt && pt !== 'all') params.personnel_type = pt
      const resp = await api.get('/admin/user-management', { params })
      if (resp?.code === 20000) {
        setList(resp.data.list || [])
        setTotal(resp.data.total || 0)
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '加载失败'))
    }
    setLoading(false)
  }

  useEffect(() => { fetchList(1) }, [])

  const handleExport = async () => {
    try {
      const blob = await fetchBlob('/admin/user-management/export', { params: { search } })
      const url = window.URL.createObjectURL(blob)
      const link = document.createElement('a')
      link.href = url
      link.download = `users_${new Date().toISOString().split('T')[0]}.csv`
      link.click()
      window.URL.revokeObjectURL(url)
      message.success('导出成功')
    } catch (error) {
      message.error(userFacingErrorMessage(error, '导出失败'))
    }
  }

  const loadDetail = (userId) => {
    setDetail(null)
    setBatches([])
    api.get(`/admin/user-management/${userId}`).then((resp) => {
      if (resp?.code === 20000 && resp.data) {
        setDetail(resp.data)
        setIdPhotos({
          front: resp.data.id_photo_front || '',
          back: resp.data.id_photo_back || '',
          other: resp.data.id_photo_other || '',
          otherType: resp.data.id_photo_other_type || '',
        })
        idCardForm.setFieldsValue({
          real_name: resp.data.real_name || '',
          id_card_no: resp.data.id_card_no || '',
          id_card_expire: resp.data.id_card_expire || '',
          id_card_authority: resp.data.id_card_authority || '',
          id_card_address: resp.data.id_card_address || '',
        })
      }
    }).catch(() => {})
    // Module 2: face capture batch history (#1810)
    faceReviewApi.userBatches(userId).then((resp) => {
      if (resp?.code === 20000) setBatches(resp.data?.list || [])
    }).catch(() => {})
  }

  const openDetail = (record) => {
    setCurrent(record)
    form.setFieldsValue({
      membership_level_id: record.membership_level_id,
      status: record.status === 'active',
    })
    setIdPhotos({ front: '', back: '', other: '' })
    // #2487 Round 2 Bug 1（#2480 D8）：同一详情 Modal 实例复用于不同用户，
    // 打开时必须清空上一实体残留的持久提示，避免把 A 的错误文案显示在 B 上。
    setIdCardConflict('')
    setDetailVisible(true)
    loadDetail(record.id)
  }

  const handleSave = async () => {
    const values = await form.validateFields()
    try {
      const resp = await api.put(`/admin/user-management/${current.id}`, {
        membership_level_id: values.membership_level_id,
        status: values.status ? 'active' : 'disabled',
      })
      if (resp?.code === 20000) {
        message.success('保存成功')
        setDetailVisible(false)
        fetchList()
      } else {
        message.error(resp?.message || '保存失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '保存失败'))
    }
  }

  const handleGrant = async () => {
    const values = await grantForm.validateFields()
    setGrantConflict('') // #2480 D8：提交开始即清空旧提示
    setGranting(true)
    try {
      const resp = await api.post(`/admin/user-management/${current.id}/points-grant`, {
        amount: values.amount,
        reason: values.reason?.trim(),
      })
      if (resp?.code === 20000) {
        message.success('加赠成功')
        setGrantConflict('') // #2480 D8：成功后清空
        setGrantVisible(false)
        grantForm.resetFields()
        fetchList()
        loadDetail(current.id)
      } else if (isBusinessCorrectableConflict(resp)) {
        // #2487 Round 2 Bug 2：reason 只填空格会通过 antd required（async-validator
        // 仅把 '' 视为空），trim 后走后端 40002「reason is required」——用户改输入即可重试。
        setGrantConflict(conflictText(resp, '加赠信息有误，请修改后重新提交'))
      } else {
        message.error(resp?.message || '加赠失败')
      }
    } catch (err) {
      // #2563 起 400 族以带 code 的 Error 抛出（services/apiError.js），此处按共享 rubric 判定。
      if (isBusinessCorrectableConflict(err)) {
        setGrantConflict(conflictText(err, '加赠信息有误，请修改后重新提交'))
      } else {
        message.error(userFacingErrorMessage(err, '加赠失败'))
      }
    }
    setGranting(false)
  }

  // ---- #2369: IAM orphan accounts ----
  const fetchOrphans = async () => {
    setOrphanLoading(true)
    setOrphanError('')
    try {
      const resp = await api.get('/admin/iam-orphans')
      if (resp?.code === 20000) {
        setOrphans(resp.data?.list || [])
        // #2469: 后端已返回扫描统计，展示层不再丢弃。
        setOrphanScanned(resp.data?.scanned)
        setOrphanMinAge(resp.data?.min_age_minute)
        // #2470：endpoint=pending 表示旧 IAM 回退，面板需显式标注能力缺失。
        setOrphanFallback(resp.data?.fallback_unsupported === true)
      } else {
        setOrphanError(resp?.message || '加载 IAM 孤儿账号失败')
        message.error(resp?.message || '加载 IAM 孤儿账号失败')
      }
    } catch (err) {
      setOrphanError(userFacingErrorMessage(err, '网络异常'))
      message.error(userFacingErrorMessage(err, '加载孤儿账号失败'))
    }
    setOrphanLoading(false)
  }

  const openOrphans = () => {
    setOrphanOpen(true)
    setOrphanSelected([])
    fetchOrphans()
  }

  const purgeOrphans = async (userIds) => {
    if (!userIds || userIds.length === 0) {
      message.warning('请先选择要清理的账号')
      return
    }
    setOrphanPurging(true)
    try {
      const resp = await api.post('/admin/iam-orphans/purge', { user_ids: userIds })
      if (resp?.code === 20000) {
        const purged = resp.data?.purged || 0
        const failed = resp.data?.failed || []
        if (failed.length > 0) {
          message.warning(`已清理 ${purged} 个，${failed.length} 个失败（详见控制台）`)
          // eslint-disable-next-line no-console
          console.warn('[iam-orphans] failed entries', failed)
        } else {
          message.success(`已清理 ${purged} 个 IAM 孤儿账号`)
        }
        setOrphanSelected([])
        fetchOrphans()
      } else {
        message.error(resp?.message || '清理失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '清理失败'))
    }
    setOrphanPurging(false)
  }

  const confirmPurgeOne = (record) => {
    Modal.confirm({
      title: '清理该 IAM 孤儿账号？',
      content: `将永久删除 IAM 账号「${record.username || record.id}」（本地无任何记录，创建时事务已回滚）。此操作不可撤销。`,
      okText: '确认清理',
      okType: 'danger',
      cancelText: '取消',
      onOk: () => purgeOrphans([record.id]),
    })
  }

  const confirmPurgeSelected = () => {
    if (orphanSelected.length === 0) {
      message.warning('请先选择要清理的账号')
      return
    }
    Modal.confirm({
      title: `清理选中的 ${orphanSelected.length} 个 IAM 孤儿账号？`,
      content: '将永久删除这些 IAM 账号（本地无任何记录）。此操作不可撤销。',
      okText: '确认批量清理',
      okType: 'danger',
      cancelText: '取消',
      onOk: () => purgeOrphans(orphanSelected),
    })
  }

  // #2469: 空态互斥与判定条件（四条条件收进 Tooltip，不再以红条正文呈现）
  const orphanEmpty = isEmptyState({ loading: orphanLoading, error: orphanError, list: orphans })
  const orphanMinAgeLabel = Number.isFinite(orphanMinAge) ? orphanMinAge : 60
  const orphanConditions = `孤儿判定：IAM 扫描行需同时满足 ① 本地 users 表无本地记录；② IAM 侧无活跃组织关系；③ 账号状态为 pending；④ 已挂起 ≥ ${orphanMinAgeLabel} 分钟。「来源=台账」行是创建时回滚失败（绑定组织失败/本地事务失败）的 IAM 账号，不受上述四条限制。`

  const orphanColumns = [
    { title: '登录名', dataIndex: 'username', key: 'username', render: v => v || '-' },
    { title: '姓名', dataIndex: 'name', key: 'name', render: v => v || '-' },
    { title: '邮箱', dataIndex: 'email', key: 'email', render: v => v || '-' },
    { title: '手机', dataIndex: 'phone', key: 'phone', render: v => v || '-' },
    { title: '来源', dataIndex: 'source', key: 'source', width: 100, render: v => ORPHAN_SOURCE_LABELS[v] || '-' },
    {
      title: '原因', dataIndex: 'reason', key: 'reason', width: 130,
      render: (v, r) => (r.source === 'ledger' ? (ORPHAN_REASON_LABELS[v] || v || '-') : '-'),
    },
    { title: '创建时间', dataIndex: 'created_at', key: 'created_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '已挂起', dataIndex: 'age_minutes', key: 'age_minutes', render: v => (v != null ? `${v} 分钟` : '-') },
    {
      title: '操作', key: 'actions', width: 100,
      render: (_, r) => (
        <Button danger type="link" size="small" style={{ padding: 0 }} onClick={() => confirmPurgeOne(r)}>清理</Button>
      ),
    },
  ]

  // ---- Module 1: ID card info ----
  const handleMarkDeleted = async (user = current) => {
    if (!user) return
    Modal.confirm({
      title: '标记删除该用户？',
      content: '将解除其全部组织关联并标记为不可用（账户记录保留，可重新加回）。此操作会使其立即无法登录；该用户再次微信登录时将自动恢复原户与关联。',
      okText: '确认标记删除',
      okButtonProps: { danger: true },
      onOk: async () => {
        const resp = await api.post(`/admin/user-management/${user.id}/mark-deleted`)
        if (resp.code === 20000) {
          message.success('已标记删除（账户保留，用户再次登录将自动恢复）')
          setDetailVisible(false)
          fetchList()
        } else {
          message.error(resp.message || '标记删除失败')
        }
      },
    })
  }

  const handleSaveIdCard = async () => {
    const values = await idCardForm.validateFields()
    setIdCardConflict('') // #2480 D8：提交开始即清空旧提示
    try {
      const resp = await api.put(`/admin/user-management/${current.id}/id-card`, {
        real_name: values.real_name?.trim() || '',
        id_card_no: values.id_card_no?.trim() || '',
        id_card_expire: values.id_card_expire?.trim() || '',
        id_card_authority: values.id_card_authority?.trim() || '',
        id_card_address: values.id_card_address?.trim() || '',
      })
      if (resp?.code === 20000) {
        message.success('身份证信息已保存')
        setIdCardConflict('') // #2480 D8：成功后清空
        loadDetail(current.id)
      } else if (isBusinessCorrectableConflict(resp)) {
        // #2487：先把 code 拿回来再分类（40002 身份证号格式等，用户改输入即可重试）。
        setIdCardConflict(conflictText(resp, '身份证信息有误，请修改后重新提交'))
      } else {
        message.error(resp?.message || '保存失败')
      }
    } catch (err) {
      // #2563 起 400 族以带 code 的 Error 抛出（services/apiError.js），此处按共享 rubric 判定。
      if (isBusinessCorrectableConflict(err)) {
        setIdCardConflict(conflictText(err, '身份证信息有误，请修改后重新提交'))
      } else {
        message.error(userFacingErrorMessage(err, '保存失败'))
      }
    }
  }

  const handleRejectIdPhotos = () => {
    Modal.confirm({
      title: '拒绝采用身份证照片？',
      content: '将清除该用户的全部身份证照片与实名信息，并作废待审核的人脸采集批次。该操作不可撤销。',
      okText: '拒绝采用',
      okType: 'danger',
      cancelText: '取消',
      onOk: async () => {
        try {
          const resp = await api.post(`/admin/user-management/${current.id}/id-photo/reject`)
          if (resp?.code === 20000) {
            message.success('已拒绝采用，通知已发送')
            loadDetail(current.id)
          } else {
            message.error(resp?.message || '操作失败')
          }
        } catch (err) {
          message.error(userFacingErrorMessage(err, '操作失败'))
        }
      },
    })
  }

  // ---- Module 2: face review ----


  const columns = [
    {
      title: '昵称', dataIndex: 'nickname', key: 'nickname',
      render: (v, record) => (
        <Button type="link" size="small" style={{ padding: 0 }} onClick={() => openDetail(record)}>
          {v || record.username || record.phone || '-'}
        </Button>
      ),
    },
    { title: '电话', dataIndex: 'phone', key: 'phone', render: v => v || '-' },
    { title: '当前等级', dataIndex: 'level', key: 'level', render: v => v || '-' },
    { title: '当前乐币', dataIndex: 'points', key: 'points', render: v => v != null ? v / 100 : '-' },
    { title: '注册时间', dataIndex: 'registered_at', key: 'registered_at', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '最新活动', dataIndex: 'last_active', key: 'last_active', render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    { title: '状态', dataIndex: 'status', key: 'status', render: v => v === 'disabled'
      ? <Tag color="red">已禁用</Tag>
      : v === 'active'
        ? <Tag color="green">可用</Tag>
        : v === 'deleted'
          ? <Tag color="orange">已删除</Tag>
          : v === 'init'
            ? <Tag color="gold">待激活</Tag>
            : <Tag>{v || '未知'}</Tag> },
    { title: '操作', key: 'actions', width: 150, render: (_, r) => (
      <Space size={0}>
        <Button type="link" size="small" style={{ padding: 0 }} onClick={() => openDetail(r)}>详情</Button>
        <Button danger type="text" size="small" style={{ padding: 0 }} onClick={() => handleMarkDeleted(r)}>标记删除</Button>
      </Space>
    ) },
  ]

  const idCardStatusTag = idCardStatus(detail)
  // #3519：已核身缺项可补录 3 项（姓名/证号锁定）；完整已核身只读。
  const idCardEditState = resolveIdCardEditState(detail)
  const verifyStatus = detail?.id_verify_status || 'none'
  // #2108: 员工（#2064 口径）不展示顾客专属资料区块（身份证照/第二证件照/介绍信/实名核身）
  const isStaffUser = detail?.personnel_type === 'staff'

  return (
    <div>
      <Space style={{ marginBottom: 16 }} wrap>
        <Radio.Group
          value={personnelType}
          onChange={(e) => { setPersonnelType(e.target.value); setPage(1); fetchList(1, pageSize, search, e.target.value) }}
          optionType="button"
          buttonStyle="solid"
          options={[ { label: '全部', value: 'all' }, { label: '顾客', value: 'customer' }, { label: '员工+管理员', value: 'staff' } ]}
        />
        <Input.Search
          placeholder="搜索 昵称/电话/微信号"
          allowClear
          style={{ width: 280 }}
          onSearch={(v) => { setSearch(v); fetchList(1, pageSize, v, personnelType) }}
        />
        <Button icon={<DownloadOutlined />} onClick={handleExport}>导出 CSV</Button>
        {/* #2369：IAM 孤儿账号面板（系统管理员；本地无记录，仅 IAM 侧残留） */}
        <Button icon={<WarningOutlined />} onClick={openOrphans}>IAM 孤儿账号</Button>
      </Space>

      <Table
        rowKey="id"
        loading={loading}
        dataSource={list}
        columns={columns}
        pagination={{
          current: page,
          pageSize,
          total,
          showSizeChanger: true,
          onChange: (p, ps) => { setPage(p); setPageSize(ps); fetchList(p, ps, search) },
        }}
      />

      <Modal
        title={current ? `用户详情: ${current.username}` : '用户详情'}
        open={detailVisible}
        onOk={handleSave}
        onCancel={() => { setDetailVisible(false); setIdCardConflict('') }}
        destroyOnClose
        width={720}
      >
        <Form form={form} layout="vertical">
          <Form.Item label="当前等级" name="membership_level_id">
            <InputNumber min={0} style={{ width: '100%' }} placeholder="等级 ID（见会员级别管理）" />
          </Form.Item>
          <Form.Item label="当前乐币（点，1点=1元）">
            <Space>
              <Text strong>{current?.points != null ? current.points / 100 : '-'}</Text>
              <Button size="small" onClick={() => { grantForm.resetFields(); setGrantConflict(''); setGrantVisible(true) }}>加赠乐币</Button>
            </Space>
          </Form.Item>
          <Form.Item label="禁用/可用" name="status" valuePropName="checked">
            <Switch checkedChildren="可用" unCheckedChildren="禁用" />
          </Form.Item>
          {/* #2028 Step 4 / D4：标记删除——解除全部关联（记录保留，可重新加回） */}
          <Form.Item label="标记删除">
            <Space>
              <Button danger onClick={handleMarkDeleted} disabled={!current}>标记删除（解除全部关联）</Button>
              <Typography.Text type="secondary">账户保留，可重新加回；不等于彻底删除</Typography.Text>
            </Space>
          </Form.Item>
          {detail && current && !isStaffUser && (
            <Form.Item label="身份证照片">
              <div style={{ display: 'flex', gap: 24 }}>
                <IdPhotoDisplay
                  side="front"
                  initialUrl={idPhotos.front}
                  uploadEndpoint={`/admin/user-management/${current.id}/id-photo`}
                  deleteEndpoint={`/admin/user-management/${current.id}/id-photo`}
                />
                <IdPhotoDisplay
                  side="back"
                  initialUrl={idPhotos.back}
                  uploadEndpoint={`/admin/user-management/${current.id}/id-photo`}
                  deleteEndpoint={`/admin/user-management/${current.id}/id-photo`}
                />
              </div>
            </Form.Item>
          )}
          {/* #3162: 类型已退役 —— 仅历史值有值时追加中文类型（只读） */}
          {detail && current && !isStaffUser && idPhotos.other && (
            <Form.Item label={`其他证件照片${idPhotos.otherType ? `（${SECOND_DOC_LABELS[idPhotos.otherType] || idPhotos.otherType}）` : ''}`}>
              <div style={{ display: 'flex', gap: 24 }}>
                <IdPhotoDisplay
                  side="other"
                  label={idPhotos.otherType || '其他证件'}
                  initialUrl={idPhotos.other}
                  uploadEndpoint=""
                  deleteEndpoint=""
                  readOnly
                />
              </div>
            </Form.Item>
          )}

          {current && !isStaffUser && detail?.intro_letter_url && (
            <Form.Item label="介绍信（学生作为第二证件需上传）">
              <Image src={detail.intro_letter_url} width={220} style={{ borderRadius: 6 }} />
            </Form.Item>
          )}

          {/* #1810: 实名核身区块 */}
          {!isStaffUser && <Divider plain style={{ margin: '16px 0' }}>实名核身</Divider>}
          {!isStaffUser && <Collapse
            defaultActiveKey={[]}
            items={[
              {
                key: 'id-card',
                label: (
                  <Space>
                    <IdcardOutlined />
                    <Text strong>身份证信息</Text>
                    {idCardStatusTag === 'verified' && <Tag color="green">已核身</Tag>}
                    {idCardEditState.showIncompleteTag && (
                      <Tag color="gold" data-testid="id-card-incomplete-tag">待补全</Tag>
                    )}
                    {idCardStatusTag === 'collected' && <Tag color="blue">已采集</Tag>}
                    {idCardStatusTag === 'provided' && <Tag color="gold">待采集</Tag>}
                    {idCardStatusTag === 'none' && <Tag>未提供</Tag>}
                  </Space>
                ),
                children: idCardStatusTag === 'none' ? (
                  <Alert type="info" showIcon message="用户未上传证件照，无法采集身份证信息" />
                ) : (
                  <div>
                    <Form
                      form={idCardForm}
                      layout="vertical"
                      disabled={idCardEditState.readOnly}
                      onValuesChange={() => { if (idCardConflict) setIdCardConflict('') }} // #2480 D8：改输入即清空
                    >
                      {/* #2487：业务可纠正冲突的持久提示（共享件，禁止本地 Alert） */}
                      <FormConflictAlert text={idCardConflict} testId="user-idcard-conflict" />
                      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '0 16px' }}>
                        <Form.Item label="真实姓名" name="real_name">
                          <Input placeholder="按证件照填写" disabled={idCardEditState.lockIdentity} />
                        </Form.Item>
                        <Form.Item label="身份证号" name="id_card_no">
                          <Input placeholder="18 位，末位可为 X" maxLength={18} disabled={idCardEditState.lockIdentity} />
                        </Form.Item>
                        <Form.Item label="有效期" name="id_card_expire">
                          <Input placeholder="YYYY-MM-DD 或「长期」" />
                        </Form.Item>
                        <Form.Item label="签发机关" name="id_card_authority">
                          <Input placeholder="按证件照填写" />
                        </Form.Item>
                        <Form.Item label="住址" name="id_card_address" style={{ gridColumn: '1 / -1' }}>
                          <Input placeholder="按证件照填写" />
                        </Form.Item>
                      </div>
                      <Space>
                        {idCardEditState.canSave && (
                          <Button type="primary" onClick={handleSaveIdCard} data-testid="id-card-save">保存</Button>
                        )}
                      </Space>
                    </Form>
                    {/* Bug 3 fix: 拒绝采用按钮移出 Form disabled 包裹，verified 状态下仍可点击 */}
                    <Button danger onClick={handleRejectIdPhotos} style={{ marginTop: 8 }}>拒绝采用</Button>
                  </div>
                ),
              },
              {
                key: 'face',
                label: (
                  <Space>
                    <ScanOutlined />
                    <Text strong>人脸信息采集</Text>
                    {verifyStatus === 'verified' && <Tag color="green">{VERIFY_STATUS[verifyStatus].label}</Tag>}
                    {verifyStatus === 'pending_review' && <Tag color="gold">{VERIFY_STATUS[verifyStatus].label}</Tag>}
                    {verifyStatus === 'rejected' && <Tag color="red">{VERIFY_STATUS[verifyStatus].label}</Tag>}
                    {verifyStatus === 'uploaded' && <Tag color="blue">{VERIFY_STATUS[verifyStatus].label}</Tag>}
                    {verifyStatus === 'none' && <Tag>{VERIFY_STATUS[verifyStatus].label}</Tag>}
                    {detail?.face_verify_method === 'tencent' && <Text type="secondary" style={{ fontSize: 12 }}>自动识别</Text>}
                    {detail?.face_verify_method === 'manual' && <Text type="secondary" style={{ fontSize: 12 }}>人工审核</Text>}
                  </Space>
                ),
                children: (
                  <div>
                    {batches.length === 0 && (
                      <Alert type="info" showIcon message="用户未提交人脸采集素材" />
                    )}
                    {batches.map((b) => (
                      <div key={b.batch_id} style={{ marginBottom: 12, padding: 12, background: '#fafafa', borderRadius: 6 }}>
                        <Space style={{ marginBottom: 8 }}>
                          <Tag color={b.status === 'approved' ? 'green' : b.status === 'pending' ? 'gold' : 'red'}>
                            {b.status === 'approved' ? '已通过' : b.status === 'pending' ? '待审核' : '已驳回'}
                          </Tag>
                          <Text type="secondary" style={{ fontSize: 12 }}>提交于 {formatBeijingDateTimeShort(b.submitted_at)}</Text>
                          {b.reviewed_at && <Text type="secondary" style={{ fontSize: 12 }}>审核于 {b.reviewed_at}</Text>}
                        </Space>
                        {b.reject_reason && <Alert type="error" showIcon message={`驳回原因：${b.reject_reason}`} style={{ marginBottom: 8 }} />}
                        <Space direction="vertical" size={8}>
                          <Space size={8} wrap>
                            {(b.selfie_urls || []).map((url, i) => (
                              url.endsWith('.mp4') || url.endsWith('.mov') || url.endsWith('.webm')
                                ? <video key={i} src={url} controls style={{ width: 96, height: 64, borderRadius: 4, background: '#f4f4f5' }} />
                                : <Image key={i} src={url} width={64} height={64} style={{ objectFit: 'cover', borderRadius: 4 }} />
                            ))}
                            {(b.selfie_urls || []).length === 0 && <Text type="secondary">无自拍素材</Text>}
                          </Space>
                          {b.status === 'pending' && detail?.face_verify_method !== 'tencent' && (
                            <Button type="link" size="small" onClick={() => navigate(`/face-review?user_id=${current?.id}`)}>
                              去实名审核队列处理 ›
                            </Button>
                          )}
                          {b.status === 'approved' && detail?.face_verified && (
                             <Text type="success"><CheckCircleOutlined /> 已核身{detail?.face_verified_at ? `（${formatBeijingDateTimeShort(detail.face_verified_at)}）` : ''}</Text>
                          )}
                        </Space>
                      </div>
                    ))}
                  </div>
                ),
              },
            ]}
          />}
        </Form>
      </Modal>

      {/* #1982: 管理员加赠乐币（批次入口，替代原直接编辑） */}
      <Modal
        title={`加赠乐币${current ? ` · ${current.username || current.nickname || ''}` : ''}`}
        open={grantVisible}
        onOk={handleGrant}
        confirmLoading={granting}
        okText={granting ? '处理中...' : '加赠乐币'}
        cancelText="取消"
        onCancel={() => { setGrantVisible(false); setGrantConflict('') }}
        destroyOnClose
      >
        <Form form={grantForm} layout="vertical" onValuesChange={() => { if (grantConflict) setGrantConflict('') }}>
          {/* #2487 Round 2 Bug 2：加赠弹窗内业务可纠正冲突的持久提示（共享件） */}
          <FormConflictAlert text={grantConflict} testId="user-points-conflict" />
          <Form.Item label="加赠数量（点，1点=1元）" name="amount" rules={[{ required: true, message: '请输入加赠数量' }]}>
            <InputNumber min={0.01} precision={2} style={{ width: '100%' }} placeholder="如 10" />
          </Form.Item>
          <Form.Item label="加赠原因" name="reason" rules={[{ required: true, message: '请输入加赠原因' }]}>
            <Input.TextArea rows={3} maxLength={200} placeholder="用于台账留痕，如：客服补偿" />
          </Form.Item>
          <Alert type="info" showIcon message="加赠将新增一条乐币批次，有效期按全局规则（默认获取后 2 年，次月首日到期）。" />
        </Form>
      </Modal>

      {/* #2369: IAM 孤儿账号（pending + org_id 空 + 本地无 iam_sub + ≥60 分钟） */}
      <Modal
        title={orphanTitle(orphans, orphanScanned)}
        open={orphanOpen}
        onCancel={() => setOrphanOpen(false)}
        footer={[
          <Button key="refresh" onClick={fetchOrphans} loading={orphanLoading}>刷新</Button>,
          <Button key="batch" danger disabled={orphanSelected.length === 0} loading={orphanPurging} onClick={confirmPurgeSelected}>
            批量清理（{orphanSelected.length}）
          </Button>,
          <Button key="close" onClick={() => setOrphanOpen(false)}>关闭</Button>,
        ]}
        width={900}
        destroyOnClose
      >
        {/* #2469 R5 加载中：只显示扫描中，不渲染表格/空态（避免先闪「未发现」） */}
        {orphanLoading && (
          <div style={{ padding: '48px 0', textAlign: 'center' }}>
            <Spin tip="正在扫描 IAM 账号…">
              <div style={{ height: 32 }} />
            </Spin>
          </div>
        )}

        {/* #2470：旧 IAM 回退（endpoint=pending）时中性提示能力缺失，不静默 */}
        {!orphanLoading && orphanFallback && (
          <Alert
            type="info"
            showIcon
            style={{ marginBottom: 12 }}
            message="当前 IAM 版本不支持全量孤儿扫描（仅显示可见 pending）"
          />
        )}

        {/* #2469 R5 失败态：不得显示「未发现孤儿账号」 */}
        {!orphanLoading && orphanError && orphans.length === 0 && (
          <Alert
            type="error"
            showIcon
            message="加载失败，请点击刷新重试"
            description={orphanError}
          />
        )}

        {/* #2469 R2 空态：不渲染表头/全选，改为中性 Empty + 扫描说明 */}
        {orphanEmpty && (
          <Empty
            image={Empty.PRESENTED_IMAGE_SIMPLE}
            style={{ padding: '32px 0' }}
            description={(
              <div>
                <div style={{ fontSize: 15, color: 'rgba(0, 0, 0, 0.85)', marginBottom: 6 }}>未发现孤儿账号</div>
                <div style={{ fontSize: 12, color: 'rgba(0, 0, 0, 0.45)' }}>
                  {orphanEmptyText(orphanScanned, orphanMinAge)}
                </div>
              </div>
            )}
          >
            <Button onClick={fetchOrphans} loading={orphanLoading}>刷新</Button>
          </Empty>
        )}

        {/* #2469 R3 有数据：一行不可撤销提示（判定条件收进 Tooltip）+ 正常表格 */}
        {shouldShowWarning(orphans) && (
          <>
            <Alert
              type="warning"
              showIcon
              style={{ marginBottom: 12 }}
              message={(
                <Space size={4}>
                  <span>清理会物理删除 IAM 账号，不可撤销。</span>
                  <Tooltip title={orphanConditions}>
                    <QuestionCircleOutlined style={{ cursor: 'help' }} />
                  </Tooltip>
                </Space>
              )}
            />
            <Table
              rowKey="id"
              size="small"
              loading={orphanLoading}
              dataSource={orphans}
              columns={orphanColumns}
              rowSelection={{
                selectedRowKeys: orphanSelected,
                onChange: (keys) => setOrphanSelected(keys),
              }}
              pagination={false}
            />
          </>
        )}
      </Modal>
    </div>
  )
}
