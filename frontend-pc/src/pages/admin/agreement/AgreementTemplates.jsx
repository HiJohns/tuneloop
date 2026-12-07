import { useEffect, useState } from 'react'
import { Card, Table, Tag, Button, Space, Modal, Form, Input, Select, Upload, message } from 'antd'
import { UploadOutlined, DownloadOutlined } from '@ant-design/icons'
import { agreementApi } from '../../../services/api'
import { userFacingErrorMessage } from '../../../services/apiError'

// #3164：担保协议模板管理（平台级）。
// 同一适用范围同一时刻只有一个启用版本（后端 enable 自动停旧 + DB 部分唯一索引兜底）；
// 历史版本只读可查（停用不删除）。权限位复用平台配置位 banner:manage（D7）。

const SCOPE_OPTIONS = [
  { value: 'all', label: '全部押金档' },
  { value: 'full', label: '全额押金' },
  { value: 'reduced', label: '差额押金' },
  { value: 'zero', label: '免押金' },
]

const scopeLabel = (value) => (SCOPE_OPTIONS.find((o) => o.value === value) || {}).label || value

function openBlob(blob, filename) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename || 'agreement.docx'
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
  const [form] = Form.useForm()

  const fetchList = async () => {
    setLoading(true)
    try {
      const resp = await agreementApi.listTemplates()
      if (resp.code === 20000) setList(resp.data?.list || [])
      else message.error(resp.message || '加载协议模板失败')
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
    form.setFieldsValue({ scope_value: 'reduced' })
    setModalOpen(true)
  }

  const submitUpload = async () => {
    const values = await form.validateFields()
    if (!file) {
      message.error('请选择协议模板文件（.docx）')
      return
    }
    const formData = new FormData()
    formData.append('file', file)
    formData.append('scope_value', values.scope_value)
    formData.append('title', values.title || '')
    setSubmitting(true)
    try {
      const resp = await agreementApi.uploadTemplate(formData)
      if (resp.code === 20000) {
        message.success('模板已上传（未启用草稿），请确认后启用')
        setModalOpen(false)
        fetchList()
      } else {
        message.error(resp.message || '模板上传失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '模板上传失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const enable = async (row) => {
    try {
      const resp = await agreementApi.enableTemplate(row.id)
      if (resp.code === 20000) {
        message.success('已启用（同适用范围旧版本已自动停用）')
        fetchList()
      } else message.error(resp.message || '启用失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '启用失败'))
    }
  }

  const disable = async (row) => {
    try {
      const resp = await agreementApi.disableTemplate(row.id)
      if (resp.code === 20000) {
        message.success('已停用（历史版本仍可查询）')
        fetchList()
      } else message.error(resp.message || '停用失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '停用失败'))
    }
  }

  const download = async (row) => {
    try {
      const blob = await agreementApi.downloadTemplate(row.id)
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
    {
      title: '状态',
      dataIndex: 'is_enabled',
      width: 100,
      render: (enabled) => (enabled ? <Tag color="green">启用中</Tag> : <Tag>已停用</Tag>),
    },
    { title: '创建人', dataIndex: 'created_by', width: 160, ellipsis: true, render: (v) => v || '-' },
    {
      title: '创建时间',
      dataIndex: 'created_at',
      width: 180,
      render: (v) => (v ? new Date(v).toLocaleString() : '-'),
    },
    {
      title: '操作',
      key: 'actions',
      width: 240,
      render: (_, row) => (
        <Space>
          <Button size="small" icon={<DownloadOutlined />} onClick={() => download(row)}>下载</Button>
          {row.is_enabled ? (
            <Button size="small" danger onClick={() => disable(row)}>停用</Button>
          ) : (
            <Button size="small" type="primary" onClick={() => enable(row)}>启用</Button>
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
        pagination={false}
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
          <Form.Item label="模板文件（.docx，≤20MB）" required>
            <Upload
              accept=".docx"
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
    </Card>
  )
}
