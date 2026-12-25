import { useState, useEffect, useRef } from 'react'
import { Card, Tabs, Button, message } from 'antd'
import { SaveOutlined } from '@ant-design/icons'
import { api } from '../../services/api'
import RichTextEditor from '../../components/RichTextEditor'

// #1840: display order is the canonical 10-item sequence (user-confirmed);
// rental_notice removed from the admin list (its setting data stays in DB).
const KEYS = [
  { key: 'contact_us', title: '联系我们' },
  { key: 'cooperation', title: '商务合作' },
  { key: 'platform_rules', title: '平台规则文档' },
  { key: 'rental_agreement', title: '租用服务协议' },
  { key: 'damage_standard', title: '《乐器损耗与赔偿标准》细则' },
  { key: 'user_agreement', title: '个人信息查询授权书' },
  { key: 'privacy_policy', title: '个人信息保护政策' },
  { key: 'digital_certificate', title: '数字证书授权使用协议' },
  { key: 'merchant_audit_requirements', title: '平台入驻审核要求与规范' },
  { key: 'merchant_agreement', title: '商家入驻协议' },
]

export default function ContentEdit() {
  const [loading, setLoading] = useState({})
  // #1927 R2: 保存中状态独立于 loading —— loading 控制编辑器挂载
  // （`loading[k.key] !== false` 时渲染「加载中」占位并卸载 ReactQuill），
  // 若 save() 复用 loading，保存会卸载→重挂编辑器并依旧 defaultValue 初始化，
  // 导致「编辑→保存后内容回退」。saving 仅驱动按钮 loading。
  const [saving, setSaving] = useState({})
  const [values, setValues] = useState({})
  // #1687: keystrokes must NOT re-render the parent — any re-render rebuilds
  // the Quill editor and the box disappears. onChange writes to this ref only;
  // save() reads from it.
  const draftRefs = useRef({})

  useEffect(() => {
    KEYS.forEach(k => load(k.key))
  }, [])

  const load = async (key) => {
    setLoading(prev => ({ ...prev, [key]: true }))
    try {
      const res = await api.get(`/public/settings/${key}`)
      if (res.code === 20000) {
        setValues(prev => ({ ...prev, [key]: res.data?.value || '' }))
      }
    } catch { message.error(`加载${key}失败`) }
    setLoading(prev => ({ ...prev, [key]: false }))
  }

  const save = async (key) => {
    setSaving(prev => ({ ...prev, [key]: true }))
    try {
      const res = await api.put(`/admin/content/${key}`, { value: draftRefs.current[key] ?? values[key] ?? '' })
      if (res.code === 20000) {
        message.success(`${KEYS.find(k => k.key === key)?.title}已保存`)
        // #1927 R2: 保存成功后同步 values，避免未来 Tabs 挂载策略变化
        // （destroyInactiveTabPane/条件渲染）导致编辑器重挂时 defaultValue 回旧值。
        // defaultValue 不在 react-quill 的 dirty/cleanProps，此 setState 不会触发
        // 编辑器 re-render/regenerate，仅一次父组件 diff，无性能/资源代价。
        setValues(prev => ({ ...prev, [key]: draftRefs.current[key] ?? prev[key] ?? '' }))
      } else { message.error(res.message || '保存失败') }
    } catch { message.error('保存失败') }
    setSaving(prev => ({ ...prev, [key]: false }))
  }

  const items = KEYS.map(k => ({
    key: k.key,
    label: k.title,
    children: (
      <div>
        {loading[k.key] !== false ? <div style={{ padding: 24, color: '#999' }}>加载中...</div> : (
        <RichTextEditor
          // Uncontrolled (#1687 regression): controlled value+onChange causes
          // the editor to rebuild on every keystroke — the box disappears.
          defaultValue={values[k.key] || ''}
          onChange={val => { draftRefs.current[k.key] = val }}
          placeholder={`请输入${k.title}内容`}
          height={300}
        />
        )}
        <div style={{ height: 48 }} />
        <Button type="primary" icon={<SaveOutlined />} onClick={() => save(k.key)} loading={!!loading[k.key] || !!saving[k.key]}>
          保存
        </Button>
      </div>
    ),
  }))

  return (
    <div className="p-6">
      <Card title="内容编辑">
        <Tabs items={items} />
      </Card>
    </div>
  )
}
