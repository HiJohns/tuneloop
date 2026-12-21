import { useEffect, useMemo, useState } from 'react'
import { useParams, useNavigate, useLocation } from 'react-router-dom'
import { Card, Button, Form, Input, Select, AutoComplete, Alert, Space, message } from 'antd'
import { staffApi, sitesApi } from '../services/api'
import {
  resolveStaffFormMode,
  staffFormRules,
  isDualIdentity,
  resolveInitialRole,
  describeRoleSet,
  resolveTechnicianSecondaryRole,
  merchantAffiliationLabel,
  buildStaffUpdatePayload,
} from '../utils/staffForm'
import { ORG_NICKNAME_MAX, initialOrgNickname, buildOrgNicknameUpdate } from '../utils/staffOrgNickname'
import { userFacingErrorMessage } from '../services/apiError';

function convertSitesToOptions(sites, parentPath = '') {
  let options = []
  sites.forEach(site => {
    const path = parentPath ? `${parentPath} / ${site.name}` : site.name
    options.push({ label: path, value: site.id, key: site.id })
    if (site.children && site.children.length > 0) {
      options = options.concat(convertSitesToOptions(site.children, path))
    }
  })
  return options
}

// #2429：职位 = 自由文本（ui.md「职位列取 position，缺失回退 role」），
// 不做封闭枚举；给出常用项建议 + 允许自由输入。
const POSITION_OPTIONS = [
  { value: '客服' }, { value: '运营' }, { value: '教务' },
  { value: '调律' }, { value: '维修' }, { value: '前台' },
]

export default function StaffEdit() {
  const { id } = useParams()
  const navigate = useNavigate()
  const location = useLocation()
  const [userForm] = Form.useForm()
  const [loading, setLoading] = useState(false)
  const [fetching, setFetching] = useState(true)
  // 先用列表带来的 state 立即渲染，随后按 id 拉取权威数据（刷新/直达也能加载）
  const [editingUser, setEditingUser] = useState(location.state?.user || null)
  const [siteOptions, setSiteOptions] = useState([])
  const [loadError, setLoadError] = useState('')

  // #2429 D3：字段模式单一出口；双身份 direct 优先。
  const formMode = useMemo(() => resolveStaffFormMode(editingUser || {}), [editingUser])
  const rules = useMemo(() => staffFormRules(formMode), [formMode])
  // #2483：双归属（merchant_members + site_members 并存）时给出持久提示与指引入口。
  const dualIdentity = useMemo(() => isDualIdentity(editingUser || {}), [editingUser])

  useEffect(() => {
    let cancelled = false
    setFetching(true)
    staffApi.getUser(id)
      .then((res) => {
        if (cancelled) return
        if (res.code === 20000 && res.data) {
          setEditingUser(res.data)
          setLoadError('')
        } else {
          setLoadError(res.message || '无法获取用户数据')
        }
      })
      .catch((err) => {
        if (!cancelled) setLoadError(userFacingErrorMessage(err, '无法获取用户数据'))
      })
      .finally(() => { if (!cancelled) setFetching(false) })

    sitesApi.getTree().then(res => {
      if (res.code === 20000) setSiteOptions(convertSitesToOptions(res.data?.list || []))
    }).catch(() => {})

    return () => { cancelled = true }
  }, [id])

  useEffect(() => {
    if (!editingUser) return
    const base = {
      name: editingUser.name,
      org_nickname: initialOrgNickname(editingUser),
      email: editingUser.email,
      phone: editingUser.phone,
      position: editingUser.position,
    }
    if (formMode === 'technician') {
      userForm.setFieldsValue({
        ...base,
        site_id: undefined,
        role: undefined,
        // #3678：维修师编辑页只编辑兼任角色；维修师身份固定保留。
        secondary_role: resolveTechnicianSecondaryRole(editingUser) || undefined,
      })
    } else {
      userForm.setFieldsValue({
        ...base,
        site_id: editingUser.site_id || undefined,
        role: resolveInitialRole(editingUser),
        secondary_role: undefined,
      })
    }
  }, [editingUser, formMode, userForm])

  const handleSubmit = async (values) => {
    setLoading(true)
    try {
      const emailChanged = editingUser.email && values.email && values.email !== editingUser.email
      // #3678：统一由 buildStaffUpdatePayload 生成 payload（维修师提交 roles 完整集合）。
      const payload = buildStaffUpdatePayload(values, editingUser, formMode)
      // #3301：组织昵称只在值变化时提交（未改动绝不提交，避免误清空本商户昵称）
      const orgNicknameUpdate = buildOrgNicknameUpdate(values, editingUser)
      if (orgNicknameUpdate.changed) {
        payload.org_nickname = orgNicknameUpdate.value
      } else {
        delete payload.org_nickname
      }
      const result = await staffApi.updateUser(id, payload)
      if (result.code === 20000) {
        if (emailChanged) {
          try {
            await staffApi.updateIAMUser(editingUser.iam_sub || id, {
              name: values.name,
              email: values.email,
              phone: values.phone,
            })
            message.success('用户更新成功，邮箱变更需确认后生效')
          } catch {
            message.warning('用户更新成功，但邮箱变更请求发送失败')
          }
        } else {
          message.success('更新用户成功')
        }
        if (result.data?.role_errors?.length > 0) {
          message.warning('已保存，但部分角色权限同步失败，可在成员详情中重新分配')
        }
        navigate('/staff')
      } else {
        message.error(result.message || '更新用户失败')
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '更新用户失败'))
    }
    setLoading(false)
  }

  if (loadError) {
    return (
      <div className="p-6">
        <Card title="编辑用户">
          <Alert type="error" showIcon message={loadError} description="请返回列表重试；若持续失败请联系管理员。" />
          <Space style={{ marginTop: 16 }}>
            <Button type="primary" onClick={() => navigate('/staff')}>返回列表</Button>
          </Space>
        </Card>
      </div>
    )
  }

  if (!editingUser) {
    return (
      <div className="p-6">
        <Card title="编辑用户" loading={fetching}>
          <div style={{ height: 120 }} />
        </Card>
      </div>
    )
  }

  return (
    <div className="p-6">
      <Card title="编辑用户" extra={<Button onClick={() => navigate('/staff')}>返回列表</Button>}>
        <Form form={userForm} layout="vertical" onFinish={handleSubmit}>
          <Form.Item name="name" label="姓名" rules={[{ required: true, message: '请输入姓名' }]}>
            <Input placeholder="请输入姓名" />
          </Form.Item>
          <Form.Item
            name="org_nickname"
            label="组织昵称（本商户）"
            extra="只影响本商户；留空则显示个人姓名"
          >
            <Input placeholder="不填写则显示个人姓名" maxLength={ORG_NICKNAME_MAX} showCount />
          </Form.Item>
          <Form.Item name="email" label="邮箱" rules={[{ type: 'email', message: '请输入有效的邮箱地址' }]}>
            <Input placeholder="请输入邮箱" />
          </Form.Item>
          {editingUser?.email && (
            <Alert message="修改邮箱后，系统将发送确认邮件到新邮箱地址，需确认后方可生效。" type="info" showIcon style={{ marginBottom: 16 }} />
          )}
          <Form.Item name="phone" label="手机号" rules={[{ required: true, message: '请输入手机号' }]}>
            <Input placeholder="请输入手机号" />
          </Form.Item>

          {/* #2429：维修师傅无「职位」字段（ui.md L2565：师傅职位即「维修师傅」） */}
          {rules.showPosition && (
            <Form.Item name="position" label="职位" extra="可自由填写；常用项仅供参考（如 客服 / 运营 / 调律）">
              <AutoComplete
                options={POSITION_OPTIONS}
                placeholder="请输入或选择职位"
                filterOption={(input, option) => (option?.value || '').includes(input)}
              />
            </Form.Item>
          )}

          {/* #2483：双归属员工——改网点不会移除直属登记，给出持久提示与指引入口 */}
          {dualIdentity && (
            <Alert
              type="warning"
              showIcon
              style={{ marginBottom: 16 }}
              message="该员工同时登记为商户直属员工"
              description="此处修改归属网点不会移除直属登记；如需退出直属域，请到「直属员工管理」移除。"
              action={<Button size="small" onClick={() => navigate('/staff/direct')}>前往直属员工管理</Button>}
            />
          )}

          {/* #2429 / #3678：直属员工与维修师傅不显示「归属网点」必填（避免 IAM 误绑） */}
          {rules.showMerchantReadonly ? (
            <Form.Item label="归属">
              <Input disabled value={merchantAffiliationLabel(editingUser, formMode)} />
            </Form.Item>
          ) : (
            <Form.Item name="site_id" label="归属网点" rules={[{ required: true, message: '请选择归属网点' }]}>
              <Select placeholder="请选择归属网点" style={{ width: '100%' }} dropdownStyle={{ maxHeight: 300, overflow: 'auto' }}>
                {siteOptions.map(option => (
                  <Select.Option key={option.key} value={option.value}>{option.label}</Select.Option>
                ))}
              </Select>
            </Form.Item>
          )}

          {formMode === 'technician' ? (
            <>
              <Form.Item label="角色">
                <Input disabled value="维修师傅" />
              </Form.Item>
              <Form.Item
                name="secondary_role"
                label="兼任角色"
                extra={`当前角色集合：${describeRoleSet(editingUser || {})}（可兼任商户直属员工或商户管理员，二者互斥）`}
              >
                <Select allowClear placeholder="仅维修师傅">
                  <Select.Option value="merchant_staff">商户直属员工</Select.Option>
                  <Select.Option value="merchant_admin">商户管理员</Select.Option>
                </Select>
              </Form.Item>
            </>
          ) : (
            <Form.Item
              name="role"
              label="角色"
              extra={`当前角色集合：${describeRoleSet(editingUser || {})}（仅支持：管理员 / 成员 / 商户直属员工 / 维修师傅）`}
            >
              <Select allowClear>
                <Select.Option value="site_admin">管理员</Select.Option>
                <Select.Option value="site_member">成员</Select.Option>
                <Select.Option value="merchant_staff">商户直属员工</Select.Option>
                <Select.Option value="repair_technician">维修师傅</Select.Option>
              </Select>
            </Form.Item>
          )}
          <Space>
            <Button type="primary" htmlType="submit" loading={loading}>保存</Button>
            <Button onClick={() => navigate('/staff')}>取消</Button>
          </Space>
        </Form>
      </Card>
    </div>
  )
}
