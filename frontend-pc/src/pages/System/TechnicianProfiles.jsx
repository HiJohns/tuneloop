import { useState, useEffect } from 'react'
import { Card, Table, Tag, Button, Space, Modal, Form, Input, InputNumber, Select, Image, message, Popconfirm } from 'antd'
import { PlusOutlined, EditOutlined } from '@ant-design/icons'
import ReactQuill from 'react-quill'
import PhotoUploader from '../../components/PhotoUploader'
import FormConflictAlert from '../../components/FormConflictAlert'
import { conflictText, isBusinessCorrectableConflict } from '../../utils/formConflict'
import 'react-quill/dist/quill.snow.css'
import { technicianApi, staffApi } from '../../services/api'
import { formatBeijingDateTimeShort } from '../../utils/date'
import { userFacingErrorMessage } from '../../services/apiError';
// #1974 T4 维修师档案维护页（直属商户）：照片/介绍/专长年限 + 新增/编辑/停用
// #2049：照片改走媒体管线端点 `/technician-profiles/:id/photo`（原图+缩略图）；
//        简介 bio 为富文本（react-quill，前端渲染 RichContent/富文本）。
// 注意：照片上传必须走 api.uploadFile / technicianApi.uploadPhoto（FormData），不可用 api.post（#1967 教训）

function parseExperience(v) {
  if (!v) return []
  if (Array.isArray(v)) return v
  try { return JSON.parse(v) } catch { return [] }
}

export default function TechnicianProfiles() {
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(true)
  const [page, setPage] = useState(1)
  const [pageSize, setPageSize] = useState(20)
  const [total, setTotal] = useState(0)
  const [users, setUsers] = useState([])
  const [modalOpen, setModalOpen] = useState(false)
  const [editing, setEditing] = useState(null) // null=新增
  const [submitting, setSubmitting] = useState(false)
  const [photoUrl, setPhotoUrl] = useState('')
  const [pendingPhoto, setPendingPhoto] = useState(null) // #2049 待上传文件（保存时走媒体管线）
  const [form] = Form.useForm()
  // #2487 / #2480 v2：业务可纠正冲突（40900 该用户已是维修师 / 40002 关联必填）走模态框内持久提示。
  const [formConflict, setFormConflict] = useState('')

  const fetchList = async () => {
    setLoading(true)
    try {
      const resp = await technicianApi.list({ page, page_size: pageSize })
      if (resp.code === 20000) {
        setList(resp.data?.list || [])
        setTotal(resp.data?.total || 0)
      }
      else message.error(resp.message || '加载失败')
    } finally { setLoading(false) }
  }

  useEffect(() => { fetchList() }, [page, pageSize])

  const openCreate = async () => {
    setEditing(null)
    setPhotoUrl('')
    setPendingPhoto(null)
    setFormConflict('') // #2480 D8：打开表单即清空
    form.resetFields()
    form.setFieldsValue({ experience: [{ craft: '', years: undefined }] })
    setModalOpen(true)
    // 可选：拉取员工列表（取姓名用于选择关联维修师）
    try {
      const resp = await staffApi.list({ page: 1, pageSize: 200 })
      if (resp.code === 20000) setUsers(resp.data?.list || [])
    } catch { /* 非阻塞：可手填 user_id */ }
  }

  const openEdit = (row) => {
    setEditing(row)
    setPhotoUrl(row.photo || '')
    setPendingPhoto(null)
    setFormConflict('') // #2480 D8：打开表单即清空
    form.setFieldsValue({
      user_id: row.user_id,
      bio: row.bio,
      experience: parseExperience(row.experience).length ? parseExperience(row.experience) : [{ craft: '', years: undefined }],
    })
    setModalOpen(true)
  }

  // #2049：暂存所选文件（本地预览），保存时经 `/technician-profiles/:id/photo` 走媒体管线
  const uploadPhoto = async (file) => {
    setPendingPhoto(file)
    setPhotoUrl(URL.createObjectURL(file))
    return false
  }

  const submit = async () => {
    const v = await form.validateFields()
    const experience = (v.experience || [])
      .filter(e => e && e.craft)
      .map(e => ({ craft: e.craft, years: Number(e.years) || 0 }))
    setSubmitting(true)
    setFormConflict('') // #2480 D8：提交开始即清空旧提示
    // #2049：先保存档案（bio/experience），再经媒体管线上传照片（需 profile id）
    const savePhoto = async (id) => {
      if (!pendingPhoto || !id) return
      const fd = new FormData()
      fd.append('file', pendingPhoto)
      const up = await technicianApi.uploadPhoto(id, fd)
      if (up.code !== 20000) message.error(up.message || '照片上传失败')
    }
    try {
      let resp
      if (editing) {
        resp = await technicianApi.update(editing.id, { bio: v.bio || '', experience })
        if (resp.code === 20000) await savePhoto(editing.id)
      } else {
        resp = await technicianApi.create({ user_id: v.user_id, bio: v.bio || '', experience })
        if (resp.code === 20000) await savePhoto(resp.data?.id)
      }
      if (resp.code === 20000) {
        message.success(editing ? '已更新' : '已新增')
        setFormConflict('') // #2480 D8：成功后清空
        setModalOpen(false)
        setPendingPhoto(null)
        fetchList()
      } else if (isBusinessCorrectableConflict(resp)) {
        // #2487：先拿回 code 再分类（technician_profile.go:171 同一商户下重复关联 → 409 + 40900）。
        setFormConflict(conflictText(resp, '该员工已是维修师，请选择其他人'))
      } else {
        // 40003（账号不可用/不在本商户）等非 rubric 错误保持瞬时提示
        message.error(resp.message || '保存失败')
      }
    } catch (e) {
      // #2563 起 400 族以带 code 的 Error 抛出（services/apiError.js），按共享 rubric 判定。
      if (isBusinessCorrectableConflict(e)) {
        setFormConflict(conflictText(e, '该员工已是维修师，请选择其他人'))
      } else {
        message.error(userFacingErrorMessage(e, '保存失败'))
      }
    }
    setSubmitting(false)
  }

  const toggleStatus = async (row) => {
    const next = row.status === 'active' ? 'inactive' : 'active'
    const resp = await technicianApi.setStatus(row.id, next)
    if (resp.code === 20000) { message.success(next === 'active' ? '已启用' : '已停用'); fetchList() }
    else message.error(resp.message || '操作失败')
  }

  const columns = [
    {
      title: '照片', dataIndex: 'photo_thumb', width: 80,
      render: (v, r) => (v || r.photo) ? <Image src={v || r.photo} width={48} height={48} style={{ objectFit: 'cover', borderRadius: 6 }} /> : '-',
    },
    { title: '姓名', dataIndex: 'name', width: 120, render: (v, r) => v || r.user_id?.slice(0, 8) || '-' },
    {
      title: '经验', dataIndex: 'experience', render: v => {
        const exp = parseExperience(v)
        return exp.length ? exp.map(e => `${e.craft} ${e.years} 年`).join(' · ') : '-'
      },
    },
    { title: '介绍', dataIndex: 'bio', ellipsis: true, render: v => v || '-' },
    {
      title: '状态', dataIndex: 'status', width: 90,
      render: v => <Tag color={v === 'active' ? 'green' : 'default'}>{v === 'active' ? '启用' : '停用'}</Tag>,
    },
    { title: '更新时间', dataIndex: 'updated_at', width: 170, render: v => v ? formatBeijingDateTimeShort(v) : '-' },
    {
      title: '操作', width: 160,
      render: (_, r) => (
        <Space>
          <Button type="link" size="small" icon={<EditOutlined />} onClick={() => openEdit(r)}>编辑</Button>
          <Popconfirm title={r.status === 'active' ? '停用后顾客列表不再出现，确认？' : '确认启用？'} onConfirm={() => toggleStatus(r)}>
            <Button type="link" size="small" danger={r.status === 'active'}>{r.status === 'active' ? '停用' : '启用'}</Button>
          </Popconfirm>
        </Space>
      ),
    },
  ]

  return (
    <Card
      title="维修师档案"
      extra={<Button type="primary" icon={<PlusOutlined />} onClick={openCreate}>新增维修师</Button>}
    >
      <Table rowKey="id" loading={loading} dataSource={list} columns={columns}
        pagination={{
          current: page, pageSize, total, showSizeChanger: true,
          showTotal: (t) => `共 ${t} 条`,
          onChange: (p, ps) => { setPage(p); setPageSize(ps) },
        }}
      />

      <Modal
        title={editing ? '编辑维修师档案' : '新增维修师档案'}
        open={modalOpen}
        onCancel={() => { setModalOpen(false); setFormConflict('') }}
        onOk={submit}
        confirmLoading={submitting}
        width={640}
        okText="保存"
      >
        <Form
          form={form}
          layout="vertical"
          onValuesChange={() => { if (formConflict) setFormConflict('') }} // #2480 D8：改输入即清空
        >
          {/* #2487：业务可纠正冲突的持久提示（共享件，禁止本地 Alert） */}
          <FormConflictAlert text={formConflict} testId="technician-form-conflict" />
          {!editing && (
            <Form.Item name="user_id" label="关联维修师（用户）" rules={[{ required: true, message: '请选择或填写维修师 user_id' }]}>
              {users.length > 0 ? (
                <Select
                  showSearch
                  placeholder="选择员工"
                  optionFilterProp="label"
                  options={users.map(u => ({ value: u.id, label: `${u.name || u.username || u.id.slice(0, 8)}（${u.id.slice(0, 8)}）` }))}
                />
              ) : (
                <Input placeholder="维修师 user_id（UUID）" />
              )}
            </Form.Item>
          )}
          <Form.Item label="个人照片">
            {/* #2070: 照片控件抽为共享组件（选择即预览 / 编辑回显） */}
            <PhotoUploader photoUrl={photoUrl} onSelect={uploadPhoto} />
          </Form.Item>
          <Form.Item name="bio" label="详细介绍">
            <ReactQuill theme="snow" style={{ background: '#fff' }} placeholder="如：钢琴维修 12 年 · 小提琴维修 8 年，擅长音色调整" />
          </Form.Item>
          <Form.Item label="专长与年限">
            <Form.List name="experience">
              {(fields, { add, remove }) => (
                <>
                  {fields.map(({ key, name, ...rest }) => (
                    <Space key={key} style={{ display: 'flex', marginBottom: 8 }} align="baseline">
                      <Form.Item {...rest} name={[name, 'craft']} rules={[{ required: true, message: '填写专长' }]} style={{ marginBottom: 0 }}>
                        <Input placeholder="专长（如 钢琴）" style={{ width: 200 }} />
                      </Form.Item>
                      <Form.Item {...rest} name={[name, 'years']} style={{ marginBottom: 0 }}>
                        <InputNumber placeholder="年限" min={0} max={80} style={{ width: 100 }} />
                      </Form.Item>
                      <Button type="link" danger onClick={() => remove(name)}>删除</Button>
                    </Space>
                  ))}
                  <Button type="dashed" onClick={() => add({ craft: '', years: undefined })} icon={<PlusOutlined />}>添加专长</Button>
                </>
              )}
            </Form.List>
          </Form.Item>
        </Form>
      </Modal>
    </Card>
  )
}
