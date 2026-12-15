import { useEffect, useState } from 'react'
import { Card, Table, Tag, Button, Space, Modal, Form, Input, Select, Upload, message } from 'antd'
import { UploadOutlined, DownloadOutlined } from '@ant-design/icons'
import { agreementAdminApi } from '../../../services/api'
import { userFacingErrorMessage } from '../../../services/apiError'

// #3427：担保协议模板管理（平台级，权限位复用 banner:manage）。
// 同一适用范围同一时刻只有一个启用版本（enable replace=0 冲突 409 → 前端二次确认
// 后以 replace=1 重发）；历史版本只读可查（停用不删除）。
// 下载走鉴权端点（agreementAdminApi.download → fetchBlob 带 Authorization），
// 禁止拼接 /uploads 公开路径。

const SCOPE_OPTIONS = [
  { value: 'all', label: '全部押金档' },
  { value: 'full', label: '全额押金' },
  { value: 'reduced', label: '差额押金' },
  { value: 'zero', label: '免押金' },
]

const scopeLabel = (value) => (SCOPE_OPTIONS.find((o) => o.value === value) || {}).label || value

const formatBytes = (n) => {
  if (!n || n < 0) return '-'
  if (n < 1024) return `${n} B`
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`
  return `${(n / 1024 / 1024).toFixed(2)} MB`
}

function openBlob(blob, filename) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename || 'agreement_template.docx'
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 4000)
}

export default function AgreementTemplates() {
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(true)
  const [modalOpen, setModalOpen] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  const [file, setFile] = useState(null)
  const [conflictRow, setConflictRow] = useState(null)
  const [replacing, setReplacing] = useState(false)
  const [form] = Form.useForm()

  const fetchList = async () => {
    setLoading(true)
    try {
      const resp = await agreementAdminApi.list()
      if (resp && resp.code === 20000) setList(resp.data?.list || [])
      else message.error((resp && resp.message) || '加载协议模板失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '加载协议模板失败'))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => { fetchList() }, [])

  const openUpload = () => {
    setFile(null)
    form.resetFields()
    form.setFieldsValue({ scope_value: 'all' })
    setModalOpen(true)
  }

  const submitUpload = async () => {
    const values = await form.validateFields()
    if (!file) {
      message.error('请选择协议模板文件（.doc / .docx / .pdf）')
      return
    }
    const formData = new FormData()
    formData.append('file', file)
    formData.append('scope_value', values.scope_value)
    formData.append('title', values.title || '')
    setSubmitting(true)
    try {
      const resp = await agreementAdminApi.upload(formData)
      if (resp && resp.code === 20000) {
        message.success('模板已上传（未启用草稿），请确认后启用')
        setModalOpen(false)
        fetchList()
      } else {
        message.error((resp && resp.message) || '模板上传失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '模板上传失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const enable = async (row, options = {}) => {
    setReplacing(!!options.replace)
    try {
      const resp = await agreementAdminApi.enable(row.id, options)
      if (resp && resp.code === 20000) {
        message.success(options.replace ? '已替换启用（旧版本已停用）' : '已启用')
        setConflictRow(null)
        fetchList()
      } else if (resp && (resp.status === 409 || resp.code === 40900)) {
        // 409 冲突：弹出替换确认，确认后以 replace=1 重发。
        setConflictRow(row)
      } else {
        message.error((resp && resp.message) || '启用失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '启用失败'))
    } finally {
      setReplacing(false)
    }
  }

  const confirmReplace = async () => {
    if (!conflictRow) return
    await enable(conflictRow, { replace: 1 })
  }

  const disable = async (row) => {
    try {
      const resp = await agreementAdminApi.disable(row.id)
      if (resp && resp.code === 20000) {
        message.success('已停用（历史版本仍可查询）')
        fetchList()
      } else {
        message.error((resp && resp.message) || '停用失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '停用失败'))
    }
  }

  const download = async (row) => {
    try {
      const blob = await agreementAdminApi.download(row.id)
      openBlob(blob, row.file_name || `agreement_template_v${row.version}.docx`)
    } catch (e) {
      message.error(userFacingErrorMessage(e, '模板下载失败'))
    }
  }

  const columns = [
    { title: '版本', dataIndex: 'version', width: 80, render: (v) => `v${v}` },
    { title: '适用范围', dataIndex: 'scope_value', width: 120, render: (v) => scopeLabel(v) },
    { title: '标题', dataIndex: 'title', ellipsis: true, render: (v) => v || '-' },
    { title: '文件名', dataIndex: 'file_name', ellipsis: true, render: (v) => v || '-' },
    { title: '大小', dataIndex: 'file_size', width: 100, render: (v) => formatBytes(v) },
    { title: '摘要', dataIndex: 'file_sha256', width: 140, ellipsis: true, render: (v) => (v ? String(v).slice(0, 12) : '-') },
    {
      title: '状态',
      dataIndex: 'is_enabled',
      width: 100,
      render: (enabled) => (enabled ? <Tag color="green">启用中</Tag> : <Tag>未启用</Tag>),
    },
    {
      title: '启用时间',
      dataIndex: 'enabled_at',
      width: 180,
      render: (v) => (v ? new Date(v).toLocaleString() : '-'),
    },
    {
      title: '停用时间',
      dataIndex: 'disabled_at',
      width: 180,
      render: (v) => (v ? new Date(v).toLocaleString() : '-'),
    },
    {
      title: '操作',
      key: 'actions',
      width: 260,
      render: (_, row) => (
        <Space>
          <Button size="small" icon={<DownloadOutlined />} onClick={() => download(row)}>下载</Button>
          {row.is_enabled ? (
            <Button size="small" danger onClick={() => disable(row)}>停用</Button>
          ) : (
            <Button size="small" type="primary" loading={replacing} onClick={() => enable(row)}>启用</Button>
          )}
        </Space>
      ),
    },
  ]

  return (
    <Card
      title="担保协议模板"
      extra={<Button type="primary" icon={<UploadOutlined />} onClick={openUpload}>上传模板</Button>}
    >
      <Table
        rowKey="id"
        size="small"
        loading={loading}
        columns={columns}
        dataSource={list}
        pagination={{ pageSize: 20, showSizeChanger: false }}
      />
      <Modal
        title="上传担保协议模板"
        open={modalOpen}
        onCancel={() => setModalOpen(false)}
        onOk={submitUpload}
        confirmLoading={submitting}
        okText="上传"
        destroyOnClose
      >
        <Form form={form} layout="vertical" preserve={false}>
          <Form.Item name="scope_value" label="适用范围" rules={[{ required: true, message: '请选择适用范围' }]}>
            <Select options={SCOPE_OPTIONS} />
          </Form.Item>
          <Form.Item name="title" label="模板标题">
            <Input placeholder="如：差额押金担保协议 v1" maxLength={200} />
          </Form.Item>
          <Form.Item label="模板文件（.doc / .docx / .pdf，≤20MB；仅 .docx 可启用）" required>
            <Upload
              accept=".doc,.docx,.pdf"
              maxCount={1}
              beforeUpload={(f) => { setFile(f); return false }}
              onRemove={() => setFile(null)}
              fileList={file ? [{ uid: '1', name: file.name, status: 'done' }] : []}
            >
              <Button icon={<UploadOutlined />}>选择文件</Button>
            </Upload>
          </Form.Item>
        </Form>
      </Modal>
      <Modal
        title="替换启用版本"
        open={!!conflictRow}
        onCancel={() => setConflictRow(null)}
        onOk={confirmReplace}
        confirmLoading={replacing}
        okText="替换启用"
        cancelText="取消"
      >
        <p>该适用范围已有启用版本。确认替换后旧版本将自动停用（历史仍可查询）。</p>
      </Modal>
    </Card>
  )
}
