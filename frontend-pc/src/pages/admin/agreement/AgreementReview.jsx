import { useEffect, useState } from 'react'
import { Card, Table, Tag, Button, Space, Modal, Input, message } from 'antd'
import { FileSearchOutlined, CheckOutlined, CloseOutlined } from '@ant-design/icons'
import { agreementApi, fetchBlob, getToken } from '../../../services/api'
import { userFacingErrorMessage } from '../../../services/apiError'

// #3164：担保协议审核（员工侧）。
// 队列取本租户 pending_review；通过 / 驳回（驳回原因必填，400/40002 由后端判定）。
// 门禁/审核文案只消费后端 message（禁止页面自写 40330 中文串）。

const TIER_LABEL = { full: '全额押金', reduced: '差额押金', zero: '免押金' }

function openBlob(blob) {
  const url = URL.createObjectURL(blob)
  window.open(url, '_blank', 'noopener')
  setTimeout(() => URL.revokeObjectURL(url), 60000)
}

export default function AgreementReview() {
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(true)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [rejecting, setRejecting] = useState(null)
  const [rejectReason, setRejectReason] = useState('')
  const [submitting, setSubmitting] = useState(false)

  const fetchList = async () => {
    setLoading(true)
    try {
      const resp = await agreementApi.listPending({ page, page_size: pageSize })
      if (resp.code === 20000) {
        setList(resp.data?.list || [])
        setTotal(resp.data?.total || 0)
      } else message.error(resp.message || '加载待审协议失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '加载待审协议失败'))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => { fetchList() }, [page, pageSize])

  // 签字件预览：签字扫描件经现有媒体静态路由提供（fetch 带 token，不落公共缓存）。
  const previewSigned = async (row) => {
    if (!row.signed_file_url) {
      message.warning('该订单暂无签字件')
      return
    }
    try {
      const token = getToken()
      const resp = await fetch(row.signed_file_url, {
        headers: token ? { Authorization: `Bearer ${token}` } : {},
      })
      if (!resp.ok) throw new Error('预览失败')
      openBlob(await resp.blob())
    } catch (e) {
      message.error(userFacingErrorMessage(e, '签字件预览失败'))
    }
  }

  // 协议实例预览（含订单要素的服务端产物，fetchBlob 走鉴权）。
  const previewInstance = async (row) => {
    try {
      const blob = await agreementApi.downloadInstance(row.order_id)
      openBlob(blob)
    } catch (e) {
      message.error(userFacingErrorMessage(e, '协议实例下载失败'))
    }
  }

  const approve = async (row) => {
    setSubmitting(true)
    try {
      const resp = await agreementApi.review(row.order_id, { decision: 'approve' })
      if (resp.code === 20000) {
        message.success(resp.data?.message || '协议审核通过')
        fetchList()
      } else message.error(resp.message || '审核提交失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '审核提交失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const submitReject = async () => {
    const reason = rejectReason.trim()
    if (!reason) {
      message.error('驳回时必须填写驳回原因')
      return
    }
    if (!rejecting) return
    setSubmitting(true)
    try {
      const resp = await agreementApi.review(rejecting.order_id, { decision: 'reject', reason })
      if (resp.code === 20000) {
        message.success(resp.data?.message || '协议已驳回')
        setRejecting(null)
        setRejectReason('')
        fetchList()
      } else message.error(resp.message || '审核提交失败')
    } catch (e) {
      message.error(userFacingErrorMessage(e, '审核提交失败'))
    } finally {
      setSubmitting(false)
    }
  }

  const columns = [
    { title: '订单号', dataIndex: 'order_no', width: 180, render: (v) => v || '-' },
    { title: '顾客', dataIndex: 'customer_name', width: 120, render: (v, row) => v || row.customer_phone || '-' },
    { title: '乐器 SN', dataIndex: 'instrument_sn', width: 160, render: (v) => v || '-' },
    { title: '乐器类别', dataIndex: 'instrument_category', width: 130, render: (v) => v || '-' },
    {
      title: '押金档',
      dataIndex: 'deposit_tier',
      width: 110,
      render: (v, row) => TIER_LABEL[v] || row.deposit_tier_label || '-',
    },
    {
      title: '上传时间',
      dataIndex: 'uploaded_at',
      width: 180,
      render: (v) => (v ? new Date(v).toLocaleString() : '-'),
    },
    { title: '上传次数', dataIndex: 'upload_count', width: 100 },
    {
      title: '状态',
      dataIndex: 'status',
      width: 120,
      render: () => <Tag color="orange">待审核</Tag>,
    },
    {
      title: '操作',
      key: 'actions',
      width: 300,
      render: (_, row) => (
        <Space>
          <Button size="small" icon={<FileSearchOutlined />} onClick={() => previewSigned(row)}>预览签字件</Button>
          <Button size="small" onClick={() => previewInstance(row)}>下载协议实例</Button>
          <Button size="small" type="primary" icon={<CheckOutlined />} loading={submitting} onClick={() => approve(row)}>通过</Button>
          <Button size="small" danger icon={<CloseOutlined />} onClick={() => { setRejecting(row); setRejectReason('') }}>驳回</Button>
        </Space>
      ),
    },
  ]

  return (
    <Card title="担保协议审核">
      <Table
        rowKey="order_agreement_id"
        size="small"
        loading={loading}
        columns={columns}
        dataSource={list}
        pagination={{
          current: page,
          pageSize,
          total,
          showSizeChanger: true,
          onChange: (p, ps) => { setPage(p); setPageSize(ps) },
        }}
      />
      <Modal
        title={`驳回协议（订单 ${rejecting?.order_no || ''}）`}
        open={!!rejecting}
        onCancel={() => setRejecting(null)}
        onOk={submitReject}
        confirmLoading={submitting}
        okText="确认驳回"
        okButtonProps={{ danger: true }}
        destroyOnClose
      >
        <Input.TextArea
          rows={4}
          value={rejectReason}
          onChange={(e) => setRejectReason(e.target.value)}
          placeholder="请填写驳回原因（必填，顾客需按此原因重新上传）"
          maxLength={500}
          showCount
        />
      </Modal>
    </Card>
  )
}
