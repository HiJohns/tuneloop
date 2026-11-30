import { useEffect, useState } from 'react'
import { Card, Form, Input, Button, message, Skeleton } from 'antd'
import { merchantApi } from '../../services/api'
import { userFacingErrorMessage } from '../../services/apiError'

// #2459：商户资料页（商户管理员自助改名）。
// 名称的权威源是 IAM 组织名，merchants.name 只是镜像 —— 保存失败时页面必须展示后端原因，
// 不得本地先改名（后端 D3：IAM 失败不落库）。
export default function MerchantProfile() {
  const [form] = Form.useForm()
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [merchant, setMerchant] = useState(null)

  useEffect(() => {
    let alive = true
    const load = async () => {
      try {
        const res = await merchantApi.getSelf()
        if (!alive) return
        if (res.code === 20000 && res.data) {
          setMerchant(res.data)
          form.setFieldsValue({ name: res.data.name })
        } else {
          message.error(res.message || '读取商户资料失败')
        }
      } catch (e) {
        if (alive) message.error(userFacingErrorMessage(e, '读取商户资料失败'))
      } finally {
        if (alive) setLoading(false)
      }
    }
    load()
    return () => { alive = false }
  }, [form])

  const onFinish = async (values) => {
    const name = (values.name || '').trim()
    if (!name) {
      message.warning('请填写商户名称')
      return
    }
    if (name === merchant?.name) {
      message.info('商户名称未变更')
      return
    }
    setSaving(true)
    try {
      const res = await merchantApi.updateSelf({ name })
      if (res.code === 20000) {
        message.success('商户名称已更新')
        setMerchant(res.data)
        form.setFieldsValue({ name: res.data?.name || name })
      } else {
        message.error(res.message || '保存失败')
      }
    } catch (e) {
      message.error(userFacingErrorMessage(e, '保存失败'))
    } finally {
      setSaving(false)
    }
  }

  return (
    <Card title="商户资料">
      {loading ? (
        <Skeleton active />
      ) : (
        <Form form={form} layout="vertical" onFinish={onFinish} style={{ maxWidth: 480 }}>
          <Form.Item
            label="商户名称"
            name="name"
            rules={[{ required: true, message: '请输入商户名称' }]}
            extra="名称需在平台内唯一；保存后同步更新 IAM 组织名"
          >
            <Input placeholder="请输入商户名称" maxLength={64} />
          </Form.Item>
          <Form.Item>
            <Button type="primary" htmlType="submit" loading={saving}>
              保存
            </Button>
          </Form.Item>
        </Form>
      )}
    </Card>
  )
}
