import { useState, useEffect } from 'react'
import { Card, Table, Button, Modal, Form, Input, Select, message, Spin, Space, Popconfirm, Tag, Alert, Badge, Tabs } from 'antd'
import { PlusOutlined, EditOutlined, DeleteOutlined, SearchOutlined, UploadOutlined, MailOutlined, ReloadOutlined, TeamOutlined } from '@ant-design/icons'
import ReactQuill from 'react-quill'
import PhotoUploader from '../components/PhotoUploader'
import FormConflictAlert from '../components/FormConflictAlert'
import InviteKindSelect from '../components/InviteKindSelect'
import { DEFAULT_INVITE_KIND, buildMerchantInvitePayload } from '../utils/inviteKind'
import { isBusinessCorrectableConflict } from '../utils/formConflict'
import PasswordSettingFields from '../components/PasswordSettingFields'
import InitialPasswordModal from '../components/InitialPasswordModal'
import CreateTechnicianModal from '../components/CreateTechnicianModal'
import MemberDetailDrawer from '../components/MemberDetailDrawer'
import { resolveCreateFeedback } from '../utils/createFeedback'
import { resetPasswordSummary } from '../utils/resetPasswordSummary'
import { attributionMissingBadge } from '../utils/personnelQuery'
import {
  STAFF_IDENTITY_OPTIONS,
  buildStaffMembersQuery,
  canCreateMemberOnStaffPage,
  canManageInvitesOnStaffPage,
  isPlatformAdminRole,
  resolveStaffScope,
  resolveStaffScopePolicy,
  toStaffMemberRow,
} from '../utils/staffMembersView'
import { isMerchantAdminRole, readCachedBusinessRole } from '../utils/businessRole'
import { isCreateIntent } from '../utils/staffCreateIntent'
import { buildStaffCreatePayload, resolveStaffCreateMode } from '../utils/staffCreateMode'
import { resolveSiteMemberEntries, ADD_MEMBER_LABEL, INVITE_MANAGE_LABEL, SITE_MEMBER_MANAGE_LABEL } from '../utils/siteMemberEntry'
import SiteMemberManagement from '../components/SiteMemberManagement'
import SiteMemberApplyModal from '../components/SiteMemberApplyModal'
import { checkPermission, isSystemLevelRole, SysPermBits } from '../config/menuPermissions'
import { usePermission } from '../hooks/usePermission'
import 'react-quill/dist/quill.snow.css'
import { staffApi, sitesApi, invitesApi, staffMembersApi, transferApi } from '../services/api'
import { resolveErrorMessage } from '../services/errorMessages'
import { useLocation, useNavigate, useSearchParams } from 'react-router-dom'
import { userFacingErrorMessage } from '../services/apiError';

const { Option } = Select

export default function StaffManagement() {
  const navigate = useNavigate()
  const [staffList, setStaffList] = useState([])
  const [loading, setLoading] = useState(false)
  const [pagination, setPagination] = useState({ current: 1, pageSize: 10, total: 0 })
  const [searchParams, setSearchParams] = useState({}) // #2427: 只存规范化后的查询参数（空值已被省略）
  const [siteTree, setSiteTree] = useState([])
  const [viewMode, setViewMode] = useState('list') // 'list' | 'create'
  // #2766：创建类型按 business_role 派生，不再保留独立的 userType state（单一来源）。
  // `/users/me` 是权威来源（business_role / site_id / site_name）；登录时落盘的
  // `user_business_role` 只作为该请求返回前的兜底。
  const [meContext, setMeContext] = useState({ businessRole: '', siteId: '', siteName: '' })
  const [createPhotoFile, setCreatePhotoFile] = useState(null) // #2073: 创建照片文件（头像，创建后上传）
  const [createPhotoUrl, setCreatePhotoUrl] = useState('') // #2073: 本地预览 URL（选择即预览）
  const [createFormKey, setCreateFormKey] = useState(0) // #2074: 创建表单重挂载 key（清空 ReactQuill 等非受控残留）
  // #2480 v2（D5/D8）：业务可纠正冲突（40900 等）在创建表单内持久提示，不用 3 秒 toast。
  const [formConflict, setFormConflict] = useState('')
  const [createUserForm] = Form.useForm()
  // #2427：搜索表单实例——「只看直属员工」开关需要读取当前表单值后即时重查。
  const [searchForm] = Form.useForm()
  // #2372：密码模式（默认自动生成 + 强制改密，D1）；邀请模式仅「有邮箱且未设密码」时由后端走邮件。
  const [createAutoGenerate, setCreateAutoGenerate] = useState(true)
  const [createForcePasswordChange, setCreateForcePasswordChange] = useState(true)
  const [initialPasswords, setInitialPasswords] = useState([])
  const [passwordModalOpen, setPasswordModalOpen] = useState(false)
  const [lockedSiteId, setLockedSiteId] = useState(null)
  // #2766 / #3492：`/users/me` 的 business_role 是权威来源，localStorage 缓存仅作
  // 请求返回前的兜底（入口派生、站点列裁剪、维修师入口共用同一口径）。
  const effectiveBusinessRole = meContext.businessRole || readCachedBusinessRole()
  // #2934：创建模式由业务角色派生——site_admin / site_member → blockedReason=role
  // （不提供创建入口）；其余/未知 → 商户直属员工。类型无第二来源。
  const createMode = resolveStaffCreateMode({
    businessRole: effectiveBusinessRole,
    siteId: meContext.siteId || lockedSiteId || '',
  })
  // #2934 / #3492：按 business_role 派生人员管理入口——网点管理员只有「网点成员管理」+ 唯一
  // 「添加成员」（直接添加/申请双语义同处说明，不依赖 sys_perm bit10）。
  const siteEntries = resolveSiteMemberEntries(effectiveBusinessRole)
  // #3686：商户审批计数端点为 member:invite 商户级权限，请求与入口/徽标同源门控。
  // 仅 merchant_admin 为真（platform_admin 只读、site_admin/site_member/未知均为假）。
  const canManageInvites = siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)
  // #2391 D2/D3：人员管理 IA 壳——Tab 策略与 `?scope=` 同步（唯一判定在 utils/staffMembersView）。
  // 角色取 `/users/me` 的权威值，落盘缓存只作请求返回前的兜底（与 siteEntries 同源）。
  const scopePolicy = resolveStaffScopePolicy(effectiveBusinessRole)
  const [urlSearchParams, setUrlSearchParams] = useSearchParams()
  const activeScope = resolveStaffScope(urlSearchParams.get('scope'), scopePolicy)
  // #3492：唯一页面级「添加成员」弹窗（成员管理 Modal 内嵌 SiteMemberManagement
  // 时传 showAddButton={false} 去重）；申请走 POST /sites/:id/members/apply。
  const [memberManageOpen, setMemberManageOpen] = useState(false)
  const [addOpen, setAddOpen] = useState(false)
  // #2679：创建维修师对话框（与 /staff/direct 复用同一共享件 CreateTechnicianModal）。
  const [techOpen, setTechOpen] = useState(false)
  // #2393：成员详情抽屉（行点击打开，承载基础信息/身份/网点/维修师档案）。
  const [detailMember, setDetailMember] = useState(null)

  const [userRole, setUserRole] = useState('')
  const [isMerchantAdmin, setIsMerchantAdmin] = useState(false)
  const [invitePending, setInvitePending] = useState(0) // #2114 待审批徽标
  const [transferPending, setTransferPending] = useState(0) // #3623 转出待审批徽标
  const [selectedRowKeys, setSelectedRowKeys] = useState([])
  const [batchLoading, setBatchLoading] = useState(false)
  const location = useLocation()

  useEffect(() => {
    staffApi.getMe().then(res => {
      if (res.code !== 20000 || !res.data) return
      const businessRole = (res.data.business_role || '').toLowerCase()
      // #2766：创建模式（类型 + 归属）由 /users/me 的权威角色派生；
      // self site 同时回填表单并锁定，网点管理员无法改到兄弟网点。
      setMeContext({
        businessRole,
        siteId: res.data.site_id || '',
        siteName: res.data.site_name || '',
      })
      if (res.data.site_id && (businessRole === 'site_admin' || businessRole === 'site_member')) {
        createUserForm.setFieldsValue({ site_id: res.data.site_id })
        setLockedSiteId(res.data.site_id)
      }
    }).catch(() => {})
  }, [createUserForm])

  useEffect(() => {
    // #2686 D1：商户管理员判定读权威缓存（`GET /users/me` 的 business_role 落
    // localStorage），不再用 user_info 的「租户等于组织」结构特征推断——商户直属
    // 员工同样满足该特征（#2681 已把后端判定改为员工优先）。
    setIsMerchantAdmin(isMerchantAdminRole(readCachedBusinessRole()))
    const userInfo = localStorage.getItem('user_info')
    if (userInfo) {
      try {
        const info = JSON.parse(userInfo)
        setUserRole(info.role || '')
      } catch (e) {
        setUserRole('')
      }
    }
  }, [])

  // #2934：无创建权限的角色（网点管理员 / 网点成员）不得停留在创建视图——
  // 直链、截图还原或上一会话残留的 viewMode='create' 会留下「能填但必被 403」的死表单。
  useEffect(() => {
    if (!siteEntries.canCreateStaff && viewMode === 'create') setViewMode('list')
  }, [siteEntries.canCreateStaff, viewMode])

  useEffect(() => {
    fetchStaffList()
    fetchSiteTree()
  }, [location])

  // #3686：待审批计数只在商户管理员（canManageInvites）下发起；网点管理员/员工/
  // 平台只读账号不请求商户审批端点（后端 member:invite 会返回 403/40305）。
  useEffect(() => {
    if (!canManageInvites) {
      setInvitePending(0)
      setTransferPending(0)
      return
    }
    // #2114: 待审批徽标（失败不影响页面；商户管理员场景）
    invitesApi.pendingCount().then(res => {
      if (res.code === 20000) setInvitePending(res.data?.count || 0)
    }).catch(() => {})
    // #3623: 转出申请待审批徽标（与邀请待审批并发；失败不影响邀请徽标）
    transferApi.pendingCount().then(res => {
      if (res.code === 20000) setTransferPending(res.data?.count || 0)
    }).catch(() => {})
  }, [location, canManageInvites])

  useEffect(() => {
    fetchStaffList()
    // #2391 D3：Tab（URL `?scope=`）变化必须重查当前页数据。
  }, [pagination.current, pagination.pageSize, searchParams, activeScope])

  // #2065: 人员管理三视图——数据源按角色感知（merchant/site/system）；
  // #2391 D1：列表数据源唯一化为 `GET /api/staff/members`（scope 由 Tab / 角色策略决定），
  // 列裁剪沿用文件既有 isSiteLevel 逻辑（按 site_name 键过滤，覆盖 site_member）
  const fetchStaffList = async () => {
    setLoading(true)
    try {
      // #2391 D5：查询参数唯一出口（空值省略、scope 恒有值），响应行经 toStaffMemberRow 适配。
      const params = buildStaffMembersQuery({
        scope: activeScope,
        identity: searchParams.identity,
        siteId: searchParams.site_id,
        keyword: searchParams.name,
        page: pagination.current,
        pageSize: pagination.pageSize,
      })
      const result = await staffMembersApi.list(params)
      if (result.code === 20000) {
        const list = (result.data?.list || []).map(toStaffMemberRow).filter(Boolean)
        setStaffList(list)
        setPagination({
          ...pagination,
          total: result.data?.total || 0
        })
      }
    } catch (error) {
      // D9：失败不得静默——回传后端中文 message，不以空列表兜底。
      message.error(userFacingErrorMessage(error, '加载人员列表失败'))
    } finally {
      setLoading(false)
    }
  }

  const fetchSiteTree = async () => {
    try {
      const result = await sitesApi.getTree()
      if (result.code === 20000) {
        setSiteTree(result.data?.list || [])
      }
    } catch (error) {
      console.error('加载网点数据失败:', error)
    }
  }

  const convertSitesToOptions = (sites, parentPath = '') => {
    let options = []
    sites.forEach(site => {
      const path = parentPath ? `${parentPath} / ${site.name}` : site.name
      options.push({
        label: path,
        value: site.id,
        key: site.id
      })
      if (site.children && site.children.length > 0) {
        options = options.concat(convertSitesToOptions(site.children, path))
      }
    })
    return options
  }

  // #2391 D3：Tab 切换只写 URL（`replace` 不新增历史项；非法值由 resolveStaffScope 回落），
  // 列表重查由 `activeScope` 变更驱动，并回到第 1 页。
  const handleScopeChange = (key) => {
    const next = resolveStaffScope(key, scopePolicy)
    const params = new URLSearchParams(urlSearchParams)
    params.set('scope', next)
    setUrlSearchParams(params, { replace: true })
    setPagination(prev => ({ ...prev, current: 1 }))
  }

  // #2427 D1：筛选即时生效——用当前表单值重查并回到第 1 页；「搜索」按钮保留。
  const handleSearch = (values = {}) => {
    setSearchParams({
      ...(values.name && values.name.trim() ? { name: values.name.trim() } : {}),
      ...(values.siteId ? { site_id: values.siteId } : {}),
      ...(values.identity ? { identity: values.identity } : {}),
    })
    setPagination(prev => ({ ...prev, current: 1 }))
  }

  const handleTableChange = (newPagination) => {
    setPagination({
      ...pagination,
      current: newPagination.current,
      pageSize: newPagination.pageSize
    })
  }

  // #2072: 创建表单状态重置（表单字段 + 照片预览）；四出口统一调用
  // #2766：创建类型不再是表单状态（由 createMode 派生），此处不再重置类型。
  // #2400 D1：本函数**不触碰**一次性密码弹窗状态——成功分支先开后关会把弹窗立即关掉。
  const resetCreateForm = () => {
    createUserForm.resetFields()
    setCreateAutoGenerate(true)
    setCreateForcePasswordChange(true)
    setCreatePhotoFile(null)
    setCreatePhotoUrl('')
    setCreateFormKey(k => k + 1) // #2074: 强制重挂载（ReactQuill 忽略 value=undefined，仅 resetFields 清不掉编辑器）
  }

  // 全量重置（表单 + 一次性弹窗）；用于入口/取消/无弹窗路径，弹窗关闭由 onClose 清理。
  const resetCreateState = () => {
    resetCreateForm()
    setInitialPasswords([])
    setPasswordModalOpen(false)
    setFormConflict('') // #2480 D8：入口/取消/成功后清空冲突提示
  }

  // #2478：消费跨页「创建员工」一次性意图（直属成员管理单击即进创建表单）。
  // 命中后立即 replace 清掉 state，刷新/前进后退不会重复打开表单；
  // 返回列表后再从直属成员管理点击会带上新的 state，仍然生效。
  useEffect(() => {
    if (!isCreateIntent(location.state)) return
    resetCreateState()
    setViewMode('create')
    navigate(location.pathname, { replace: true, state: null })
  }, [location.state])

  const handleCreateUser = async (values) => {
    setFormConflict('') // #2480 D8：提交开始即清空陈旧冲突提示
    try {
      // #2372：无邮箱时必须给出登录名（后端 #2376 以 username 为唯一必填登录标识）。
      if (!values.username?.trim()) {
        message.error('请填写登录名')
        return
      }
      // #2934：无创建权限时不提交（按钮已禁用，此处兜底防直调）。
      if (createMode.blockedReason) {
        message.error('当前账号无权创建员工')
        return
      }
      // #2766 D4：user_type / site_id 只由 createMode 决定（创建类型不再有第二来源）。
      const payload = buildStaffCreatePayload(values, createMode, {
        autoGenerate: createAutoGenerate,
        forcePasswordChange: createForcePasswordChange,
      })
      const checkResult = await staffApi.checkUserExists(values.phone, values.email, values.username)
      if (checkResult.code === 20000 && checkResult.data?.exists) {
        // #2402 Rev.2：撞库不自动发邀请；先提示冲突，由管理员显式选择。
        const users = checkResult.data.users || []
        const existing = users[0] || {}
        const who = existing.display_name || existing.name || existing.phone || existing.email || ''
        const identifier = values.phone || values.email || values.username || ''
        let merchantId = null
        if (createMode.userType === 'merchant_direct') {
          try {
            const m = await invitesApi.myMerchant()
            if (m.code === 20000) merchantId = m.data?.id || null
          } catch { /* 无商户上下文 → 禁用邀请按钮 */ }
        }
        // #2934：创建类型只剩「商户直属员工」一种（site_staff / repair_technician 直建路径
        // 已下线），邀请统一走商户级邀请；无商户上下文 → 禁用邀请按钮。
        const canInvite = !!merchantId
        const inviteHint = canInvite
          ? '将向该账号发送「加入邀请」，由本人在系统消息中接受；请先选择邀请身份。'
          : '当前上下文无法发送邀请，请到「负责人管理 / 邀请管理」操作。'
        // #3276：撞库分支本质是「既有账号 → 发加入邀请」（Owner comment #4 第 1 点覆盖
        // 的第二处入口），邀请身份必须与直属成员管理一致（同一 util + 同一控件）。
        let inviteKindChoice = DEFAULT_INVITE_KIND
        Modal.confirm({
          title: '该手机号/邮箱已注册',
          width: 520,
          content: (
            <div>
              <p>已有账户{who ? `（${who}）` : ''}使用该手机号/邮箱/登录名。</p>
              <p>{inviteHint}</p>
              <div style={{ marginTop: 8 }}>
                <div style={{ marginBottom: 4 }}>邀请身份</div>
                <InviteKindSelect
                  defaultValue={DEFAULT_INVITE_KIND}
                  disabled={!canInvite}
                  style={{ width: '100%' }}
                  onChange={(value) => { inviteKindChoice = value }}
                />
              </div>
            </div>
          ),
          okText: '发送加入邀请',
          okButtonProps: { disabled: !canInvite },
          cancelText: '修改信息',
          onOk: async () => {
            if (!canInvite) return
            const resp = await invitesApi.inviteToMerchant(
              merchantId,
              buildMerchantInvitePayload({ identifier, kind: inviteKindChoice }),
            )
            if (resp.code === 20100) {
              message.success('邀请已发出，待对方接受')
              resetCreateState()
              setViewMode('list')
            } else {
              message.error(resp.message || '发送邀请失败')
            }
          },
          onCancel: () => {
            // #2428 G2：按 matched_fields 精确清空；无匹配则清空全部标识字段。
            const fields = existing.matched_fields || []
            if (fields.length === 0) {
              createUserForm.setFieldsValue({ phone: '', email: '', username: '' })
            } else {
              const next = {}
              if (fields.includes('phone')) next.phone = ''
              if (fields.includes('email')) next.email = ''
              if (fields.includes('username')) next.username = ''
              createUserForm.setFieldsValue(next)
            }
            createUserForm.scrollToField('phone')
            setTimeout(() => document.getElementById('staff-create_phone')?.focus(), 0)
          },
        })
        return
      }

      const result = await staffApi.createUser(payload)
      if (result.code === 20000) {
        // #2372：密码模式（手动/自动生成）→ 一次性展示；否则保留邀请文案（有邮箱走 IAM 邮件）。
        // #2388：按创建通道分支（禁止再用「是否有 initial_password」猜模式）。
        const feedback = resolveCreateFeedback({
          autoGenerate: createAutoGenerate,
          password: values.password,
          email: values.email,
          username: values.username,
        })
        // #2400：成功分支不得在打开弹窗后调用会清空弹窗的 resetCreateState。
        let passwordModalOpened = false
        if (feedback.kind === 'password_auto') {
          const plain = result.data?.initial_password
          const list = (result.data?.initial_passwords || []).map(p => ({
            identifier: p.identifier || p.email || p.username || '',
            password: p.password,
          }))
          if (plain) {
            list.push({ identifier: values.username || values.email || '', password: plain })
          }
          if (!feedback.identifier) {
            console.error('[create-feedback] password_auto without identifier')
          }
          setInitialPasswords(list)
          setPasswordModalOpen(true)
          passwordModalOpened = list.length > 0
        } else if (feedback.kind === 'password_manual') {
          message.success('已创建，账号可用用户名 + 你设置的密码登录')
        } else if (feedback.kind === 'invite') {
          Modal.info({
            title: '已创建并发送邀请',
            width: 480,
            content: (
              <div>
                <p><b>邀请邮件</b>已发送至 {values.email}。</p>
                <p>请其查收 → 点击链接完成激活并设置密码；亦可从系统消息查看；激活前不可登录。</p>
              </div>
            ),
          })
        } else {
          Modal.error({ title: '无法创建', content: '请填写邮箱（走邀请）或设置密码（自动生成/手动设置）' })
        }
        if (result.data?.role_errors?.length > 0) {
          message.warning('已创建，但部分角色权限分配失败，可在成员详情中重新分配')
        }
        // #2073: 全类型照片 → 头像（创建后经管理员媒体管线上传）
        if (result.data?.id && createPhotoFile) {
          try {
            const fd = new FormData()
            fd.append('file', createPhotoFile)
            await staffApi.uploadUserAvatar(result.data.id, fd)
          } catch (e) {
            message.warning('照片上传失败，可在后续编辑中重试')
          }
        }
        // #2400 D1：有一次性密码弹窗时只重置表单，保留弹窗与明文；弹窗关闭由 onClose 清理。
        if (passwordModalOpened) {
          resetCreateForm()
        } else {
          resetCreateState() // #2072
        }
        setViewMode('list')
        fetchStaffList()
      } else if (isBusinessCorrectableConflict(result)) {
        // #2480 v2：业务冲突改为表单内持久提示（D7 共享件），不再用 3 秒 toast。
        const users = Array.isArray(result.data) ? result.data : []
        const names = users.map(u => `${u.display_name || u.name}(${u.phone})`).join(', ')
        setFormConflict(
          names
            ? `创建员工失败：姓名、手机号或邮箱与以下员工冲突: ${names}`
            : (result.message || '创建员工失败：该员工信息与已有员工冲突，请修改后重试'),
        )
      } else {
        // #2290：4091x（IAM 字段冲突）等未显式处理的 code 不得静默
        message.error(resolveErrorMessage(result, '创建员工失败，请稍后重试'))
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '创建员工失败'))
    }
  }

  // #2114 §8.4: 补齐原先未定义的处理函数（原删除/激活/重设密码按钮会抛 ReferenceError）
  const handleDeleteUser = async (record) => {
    try {
      const res = await staffApi.batchDelete([record.id])
      if (res.code === 20000) {
        message.success('员工已删除')
        fetchStaffList()
      } else {
        message.error(res.message || '删除失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '删除失败'))
    }
  }

  const handleActivateUser = async (record) => {
    try {
      const res = await staffApi.activateUser(record.id)
      if (res.code === 20000) {
        message.success('员工已激活')
        fetchStaffList()
      } else {
        message.error(res.message || '激活失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '激活失败'))
    }
  }

  const handleResetPassword = async (userIds) => {
    if (!userIds || userIds.length === 0) {
      message.warning('请先选择要重设密码的员工')
      return
    }
    // #2389 Rev.3：混合批量先过滤无邮箱行；全部无邮箱则只提示、不发请求。
    const noEmail = staffList.filter(u => userIds.includes(u.id) && !(u.email || '').trim())
    const withEmail = userIds.filter(id => !noEmail.some(u => u.id === id))
    if (withEmail.length === 0) {
      // #2389 Rev.4：无邮箱时引导先补邮箱（跳转编辑页）；不发起 reset-password 请求。
      const target = noEmail[0]?.id
      Modal.confirm({
        title: '该账号未配置邮箱',
        content: '无法通过邮件重置密码。可先为其补充邮箱后再重置；管理员直接设置密码功能正在对接中。',
        okText: '去补充邮箱',
        cancelText: '知道了',
        onOk: () => { if (target) navigate(`/staff/${target}/edit`) },
      })
      return
    }
    try {
      const res = await staffApi.resetPassword(withEmail)
      if (res.code === 20000) {
        // #2527：响应新增 skipped_invisible / skipped_missing / skipped_no_email，
        // 必须消费（否则归属缺失行被跳过后界面仍是「已发送」= 静默）。
        const summary = resetPasswordSummary({
          ...res.data,
          skipped_no_email: (res.data?.skipped_no_email?.length
            ? res.data.skipped_no_email
            : noEmail.map(u => u.id)),
        })
        if (summary.level === 'success') {
          message.success(summary.text)
        } else {
          message.warning(summary.text)
        }
        setSelectedRowKeys([])
      } else {
        message.error(res.message || '重设密码失败')
      }
    } catch (err) {
      message.error(userFacingErrorMessage(err, '重设密码失败'))
    }
  }

  const handleBatchDelete = () => {
    if (selectedRowKeys.length === 0) {
      message.warning('请先选择要删除的员工')
      return
    }
    Modal.confirm({
      title: '批量删除确认',
      content: `确定要删除选中的 ${selectedRowKeys.length} 个员工吗？此操作不可恢复。`,
      okText: '确定删除',
      cancelText: '取消',
      okButtonProps: { danger: true },
      onOk: async () => {
        setBatchLoading(true)
        try {
          const result = await staffApi.batchDelete(selectedRowKeys)
          if (result.code === 20000) {
            message.success(`已成功删除 ${result.data.deleted} 个员工`)
            setSelectedRowKeys([])
            fetchStaffList()
          } else {
            throw new Error(result.message || '批量删除失败')
          }
        } catch (error) {
          message.error(userFacingErrorMessage(error, '批量删除失败'))
        } finally {
          setBatchLoading(false)
        }
      }
    })
  }

  const handleBatchResetPassword = async () => {
    if (selectedRowKeys.length === 0) {
      message.warning('请先选择要重设密码的员工')
      return
    }
    setBatchLoading(true)
    try {
      await handleResetPassword(selectedRowKeys)
      setSelectedRowKeys([])
    } finally {
      setBatchLoading(false)
    }
  }

  const handleRowSelection = {
    selectedRowKeys,
    onChange: (selectedKeys) => setSelectedRowKeys(selectedKeys)
  }

  const allColumns = [
    {
      title: '展示名',
      dataIndex: 'display_name',
      key: 'display_name',
      width: 160,
      ellipsis: true,
      render: (displayName, record) => displayName || record.name || '-'
    },
    {
      title: '姓名',
      dataIndex: 'name',
      key: 'name',
      width: 120
    },
    {
      title: '邮箱',
      dataIndex: 'email',
      key: 'email',
      width: 220,
      ellipsis: true
    },
    {
      title: '手机号',
      dataIndex: 'phone',
      key: 'phone',
      width: 120
    },
    {
      title: '所属网点',
      dataIndex: 'site_name',
      key: 'site_name',
      width: 150,
      // #2526：归属缺失（users.tenant_id/org_id 为 nil UUID）的存量行在网点名后加标记，
      // 避免用户点进编辑才发现归属异常。
      render: (siteName, record) => {
        const badge = attributionMissingBadge(record)
        if (!badge) return siteName || '-'
        return (
          <span>
            {siteName || '-'}
            <Tag color={badge.color} title={badge.title} style={{ marginLeft: 6 }}>{badge.label}</Tag>
          </span>
        )
      }
    },
    {
      title: '身份',
      key: 'identities',
      width: 170,
      // #2391 D5：`identities[]` 已由 toStaffMemberRow 映射为中文标签（去重保序）；
      // 缺身份数据时回落到主角色码，避免出现空列。
      render: (_, record) => {
        const labels = record.identity_labels || []
        if (labels.length > 0) return labels.join('、')
        const roleMap = { site_admin: '网点管理员', site_member: '网点员工', merchant_staff: '商户员工', repair_technician: '维修师傅', STAFF: '成员', WORKER: '员工' }
        return roleMap[record.role] || record.role || '-'
      }
    },
    {
      title: '职位',
      dataIndex: 'position',
      key: 'position',
      width: 120,
      render: (position, record) => {
        if (position) return position
        const roleMap = { 'site_admin': '管理员', 'site_member': '成员', 'merchant_staff': '商户直属员工', 'STAFF': '成员', 'repair_technician': '维修师傅', 'WORKER': '员工' }
        return record.is_technician ? '维修师傅' : (roleMap[record.role] || record.role || '-')
      }
    },
    {
      title: '状态',
      key: 'status',
      width: 80,
      render: (_, record) => {
        // #2391 D5：新数据源用派生字段 `has_iam`（旧 `iam_sub` 不在聚合响应里）。
        if (!record.has_iam) return <Tag color="red">未激活</Tag>
        if (record.status === 'pending') return <Tag color="orange">待确认</Tag>
        if (record.status === 'active') return <Tag color="green">正常</Tag>
        return <Tag color="red">禁用</Tag>
      }
    },
    {
      title: '操作',
      key: 'action',
      width: 280,
      fixed: 'right',
      render: (_, record) => (
        <Space>
          <Button 
            type="link" 
            size="small" 
            icon={<EditOutlined />}
            onClick={() => navigate(`/staff/${record.id}/edit`, { state: { user: record } })}
          >
            编辑
          </Button>
          {!record.has_iam && (
            <Button
              type="link"
              size="small"
              icon={<ReloadOutlined />}
              onClick={() => handleActivateUser(record)}
            >
              激活
            </Button>
          )}
          <Button
            type="link"
            size="small"
            icon={<MailOutlined />}
            onClick={() => {
              // #2389 Rev.3：无邮箱账号不跳转，弹 Modal.warning（按钮保持可点）。
              if (!String(record.email || '').trim()) {
                Modal.warning({
                  title: '该账号未配置邮箱',
                  content: '无法通过邮件重置密码。请使用「直接设置密码」功能（对接中）；在此之前可由管理员在成员详情中重置。',
                  okText: '知道了',
                })
                return
              }
              navigate(`/staff/${record.id}/reset-password`, { state: { user: record } })
            }}
          >
            重设密码
          </Button>
          <Popconfirm
            title={`确定删除员工「${record.name}」？`}
            onConfirm={() => handleDeleteUser(record)}
            okText="确定"
            cancelText="取消"
            okButtonProps={{ danger: true }}
          >
            <Button
              type="link"
              size="small"
              danger
              icon={<DeleteOutlined />}
            >
              删除
            </Button>
          </Popconfirm>
        </Space>
      )
    }
  ]

  // Hide site column for site-level roles (they only see their own site)
  // #2391 D2：业务角色与 Tab 策略同源（`/users/me` 权威值 → 缓存兜底），不再单独读 localStorage。
  const businessRole = effectiveBusinessRole
  const isSiteLevel = businessRole === 'site_admin' || businessRole === 'site_member'

  // #2447：「前往网点管理」入口仅对可访问 /organization/sites 的角色显示（与路由同一判定）；
  // 网点管理员只有 user_view(bit15)，点进去会被 ProtectedRoute 拦截 → 不渲染提示与入口。
  const canManageSites = (() => {
    try {
      const userInfo = JSON.parse(localStorage.getItem('user_info') || '{}')
      if (isSystemLevelRole(userInfo)) return true
      const sysPerm = parseInt(localStorage.getItem('user_sys_perm') || '0')
      const cusPerm = parseInt(localStorage.getItem('user_cus_perm') || '0')
      const mapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')
      return checkPermission(
        { sysPermBits: [SysPermBits.organization_view], cusPermCodes: ['instrument:create', 'instrument:read'], requireAll: true },
        sysPerm,
        cusPerm,
        mapping
      )
    } catch {
      return false
    }
  })()

  // #2679 R1 → #2391 D4：「创建维修师」入口 = (merchant_admin | system_admin) 且具备 instrument:update；
  // #2391 起再与 `!isPlatformAdmin` 合取——平台管理员在本页只读（该入口对其本就是 40310 死路）。
  const { hasCusPerm } = usePermission()
  const isPlatformAdmin = isPlatformAdminRole(businessRole)
  const techRoleAllowed = (isMerchantAdmin || businessRole === 'system_admin') && !isPlatformAdmin
  const techPermAllowed = isSystemLevelRole({ businessRole }) || hasCusPerm('instrument:update')
  const canCreateTechnician = techRoleAllowed && techPermAllowed

  // #2391 D4/D8：创建员工 / 批量导入的唯一门控（平台管理员不下发；网点角色沿用 #2934）。
  const canCreateMember = canCreateMemberOnStaffPage(businessRole)
  // #2391 D4/D8：申请/邀请管理与直属成员管理入口同样受平台管理员只读约束
  // （canManageInvites 已在顶部由 siteEntries + canManageInvitesOnStaffPage 派生，#3686）。

  const columns = isSiteLevel
    ? allColumns.filter(col => col.key !== 'site_name')
    : allColumns

  const findSiteById = (sites, id) => {
    for (const site of sites) {
      if (site.id === id) return site
      if (site.children) {
        const found = findSiteById(site.children, id)
        if (found) return found
      }
    }
    return null
  }

  const siteOptions = convertSitesToOptions(siteTree)

  return (
    <div className="p-6">
      {viewMode === 'list' ? (
      <Card 
        title="人员管理" 
        extra={
          <Space>
            {/* #2114 / #3492 / #2391 D4: 申请/邀请管理 + 直属成员管理入口（商户管理员；平台管理员只读不下发） */}
            {canManageInvites && (
              <>
                <Badge count={invitePending + transferPending} size="small">
                  <Button icon={<TeamOutlined />} onClick={() => navigate('/staff/invites')}>
                    {INVITE_MANAGE_LABEL}
                  </Button>
                </Badge>
                <Button icon={<TeamOutlined />} onClick={() => navigate('/staff/direct')}>
                  直属成员管理
                </Button>
              </>
            )}
            {/* #2934 / #3492：网点管理员没有创建/批量导入入口（后端 POST /users、
                POST /admin/bulk-import/accounts 对其返回 403/40301）；改为
                「网点成员管理」+ 唯一「添加成员」，两个入口都内联在本页，不依赖
                sys_perm bit10（`/organization/sites` 对其是死链，#2447）。 */}
            {siteEntries.canCreateStaff && canCreateMember && (
              <Button
                icon={<UploadOutlined />}
                onClick={() => navigate('/staff/bulk-import')}
              >
                批量导入
              </Button>
            )}
            {siteEntries.canCreateStaff && canCreateMember && (
              <Button
                type="primary"
                icon={<PlusOutlined />}
                onClick={() => { resetCreateState(); setViewMode('create') }} // #2072: 进入即重置
              >
                创建员工
              </Button>
            )}
            {siteEntries.canManageOwnSite && (
              <Button
                icon={<TeamOutlined />}
                disabled={!meContext.siteId}
                onClick={() => setMemberManageOpen(true)}
              >
                {SITE_MEMBER_MANAGE_LABEL}
              </Button>
            )}
            {siteEntries.canAddSiteMember && (
              <Button
                type="primary"
                icon={<PlusOutlined />}
                disabled={!meContext.siteId}
                onClick={() => setAddOpen(true)}
              >
                {ADD_MEMBER_LABEL}
              </Button>
            )}
            {/* #2679：维修师创建入口（内联对话框；不再需要先跳「直属成员管理」） */}
            {canCreateTechnician && (
              <Button icon={<PlusOutlined />} onClick={() => setTechOpen(true)}>
                创建维修师
              </Button>
            )}
          </Space>
        }
      >
        {/* #2934：没有归属网点的网点管理员无法管理成员/提交申请——显式说明，
            不让入口「点了没反应」。 */}
        {(siteEntries.canManageOwnSite || siteEntries.canAddSiteMember) && !meContext.siteId && (
          <Alert
            type="warning"
            showIcon
            className="mb-4"
            message="未找到您的归属网点，「网点成员管理」「添加成员」暂不可用。请让商户管理员在「网点管理 → 成员」中核对您的网点归属。"
          />
        )}

        {/* #2391 D2/D3：单入口 + 两 Tab（直属成员默认 / 全体成员）。
            网点角色没有 Tab（后端已把 all 收敛到本人网点）；Tab 值写 URL `?scope=`。 */}
        {scopePolicy.tabs && (
          <Tabs
            activeKey={activeScope}
            onChange={handleScopeChange}
            className="mb-2"
            items={[
              { key: 'direct', label: '直属成员' },
              { key: 'all', label: '全体成员' },
            ]}
          />
        )}

        <Form
          form={searchForm} /* #2427: 供筛选即时读取当前值 */
          name="staff-search" /* #2072: 命名空间化字段 id，避免与创建表单同名 id 致浏览器自动填充 */
          layout="inline"
          className="mb-4"
          onFinish={handleSearch}
        >
          <Form.Item name="name">
            <Input placeholder="搜索姓名" prefix={<SearchOutlined />} autoComplete="off" />
          </Form.Item>
          <Form.Item name="siteId">
            <Select 
              placeholder="选择网点" 
              style={{ width: 200 }}
              allowClear
            >
              {siteOptions.map(option => (
                <Option key={option.key} value={option.value}>
                  {option.label}
                </Option>
              ))}
            </Select>
          </Form.Item>
          {/* #2391 D1：原「只看直属员工（含维修师傅）」checkbox 被 Tab 取代；
              取而代之的是身份筛选（管理员 / 员工 / 维修师），对全部角色可用。 */}
          <Form.Item name="identity">
            <Select placeholder="身份" style={{ width: 140 }} allowClear>
              {STAFF_IDENTITY_OPTIONS.map(option => (
                <Option key={option.value} value={option.value}>
                  {option.label}
                </Option>
              ))}
            </Select>
          </Form.Item>
          <Form.Item>
            <Button type="primary" htmlType="submit">
              搜索
            </Button>
          </Form.Item>
        </Form>

        {selectedRowKeys.length > 0 && (
          <Alert
            className="mb-4"
            type="info"
            showIcon
            message={
              <div className="flex justify-between items-center">
                <span>已选择 <strong>{selectedRowKeys.length}</strong> 项</span>
                <Space>
                  <Button
                    size="small"
                    icon={<MailOutlined />}
                    onClick={handleBatchResetPassword}
                    loading={batchLoading}
                  >
                    重设密码
                  </Button>
                  <Button
                    size="small"
                    danger
                    onClick={handleBatchDelete}
                    loading={batchLoading}
                  >
                    批量删除
                  </Button>
                  <Button size="small" onClick={() => setSelectedRowKeys([])}>取消选择</Button>
                </Space>
              </div>
            }
          />
        )}

        <style>{`.ant-table-row-inactive { background-color: #fff1f0 !important; } .ant-table-row-inactive:hover > td { background-color: #ffccc7 !important; }`}</style>
        <Table
          columns={columns}
          dataSource={staffList}
          rowKey="id"
          loading={loading}
          rowClassName={(record) => record.has_iam ? '' : 'ant-table-row-inactive'}
          rowSelection={handleRowSelection}
          onRow={(record) => ({
            onClick: (e) => {
              if (e.target?.closest?.('button, a, .ant-checkbox-wrapper, .ant-table-selection-column, .ant-popconfirm, .ant-modal, input, select, textarea')) return
              setDetailMember(record)
            },
          })}
          pagination={{
            ...pagination,
            showSizeChanger: true,
            showTotal: (total) => `共 ${total} 条记录`
          }}
          onChange={handleTableChange}
          scroll={{ x: 1400 }}
        />
      </Card>
      ) : (
      <Card 
        title="创建员工" 
        extra={
          <Button onClick={() => { resetCreateState(); setViewMode('list') }}>
            返回列表
          </Button>
        }
        className="mb-4" 
        size="small"
      >
        {/* #2934：网点管理员/网点成员没有创建权限——表单即便被强制打开也不得提交。
            创建类型只有 merchant_direct 一种口径（site_staff 路径已随 #2934 下线）。 */}
        {createMode.blockedReason === 'role' && (
          <Alert
            type="warning"
            showIcon
            className="mb-3"
            message="仅商户管理员可创建/邀请，请提交申请"
          />
        )}
        {/* #2390/#2447：网点员工创建统一走「网点管理 → 成员」；该提示与死链仅对有网点管理
            权限的角色显示（网点管理员自身走上面的派生路径）。 */}
        {createMode.userType === 'merchant_direct' && canManageSites && (
          <Alert
            type="info"
            showIcon
            className="mb-3"
            message="网点员工请在「网点管理 → 成员」中创建"
            action={<Button size="small" type="link" onClick={() => navigate('/organization/sites')}>前往网点管理</Button>}
          />
        )}
        <Form
          key={createFormKey}
          name="staff-create" /* #2072: 命名空间化字段 id */
          form={createUserForm}
          layout="vertical"
          onFinish={handleCreateUser}
        >
          {/* #2480 v2：业务冲突持久提示（D7 共享件；40900 不再走 toast） */}
          <FormConflictAlert text={formConflict} testId="staff-form-conflict" />

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
            <Form.Item name="name" label="姓名" rules={[{ required: true, message: '请输入姓名' }]}>
              <Input
                placeholder="姓名"
                onChange={() => { if (formConflict) setFormConflict('') }} // #2480 D8：改输入即清空
              />
            </Form.Item>
            <Form.Item
              name="username"
              label="登录名"
              rules={[{ required: true, message: '请填写登录名' }]}
              extra="仅用于登录，平台内唯一。员工姓名请填「姓名」。"
            >
              <Input placeholder="登录名" autoComplete="off" />
            </Form.Item>
            <Form.Item name="email" label="邮箱（选填）">
              <Input
                placeholder="留空则用下方密码模式直接创建"
                onChange={() => { if (formConflict) setFormConflict('') }} // #2480 D8：改输入即清空
              />
            </Form.Item>
            <Form.Item name="phone" label="手机号" rules={[{ required: true, message: '请输入手机号' }]}>
              <Input
                placeholder="手机号"
                onChange={() => { if (formConflict) setFormConflict('') }} // #2480 D8：改输入即清空
              />
            </Form.Item>
          </div>

          {/* #2372：密码模式（自动生成默认 / 手动）；「无邮箱邀请」由后端按模式推导 */}
          <PasswordSettingFields
            autoGenerate={createAutoGenerate}
            forcePasswordChange={createForcePasswordChange}
            onAutoGenerateChange={setCreateAutoGenerate}
            onForcePasswordChangeChange={setCreateForcePasswordChange}
          />

          {/* #2934：创建类型只有「商户直属员工」一种（site_staff 路径已下线），
              归属网点由后端按 merchant_direct 处理，页面不再提供网点选择。 */}
          {/* 商户直属员工：职位 */}
          {createMode.userType === 'merchant_direct' && (
            <Form.Item name="position" label="职位">
              <Input placeholder="如：客服 / 运营" />
            </Form.Item>
          )}

          {/* #2073: 简介（富文本）与照片对**所有类型**开放（照片=头像，创建后经媒体管线上传） */}
          <Form.Item name="bio" label="简介（富文本）">
            <ReactQuill theme="snow" placeholder="如：钢琴维修 12 年 · 小提琴维修 8 年" style={{ background: '#fff' }} />
          </Form.Item>
          <Form.Item label="照片（头像）">
            <PhotoUploader
              photoUrl={createPhotoUrl}
              onSelect={(f) => { setCreatePhotoFile(f); setCreatePhotoUrl(URL.createObjectURL(f)) }}
            />
            <div style={{ fontSize: 12, color: '#999', marginTop: 4 }}>
              照片将在创建成功后上传；也可稍后在员工编辑中更换。
            </div>
          </Form.Item>

          {/* #2372：密码模式默认自动生成；「有邮箱且未设密码」时后端保留邀请（邮件）语义 */}
          <Space>
            {/* #2934：无创建权限时禁用提交（提示见上方 Alert） */}
            <Button type="primary" htmlType="submit" disabled={!!createMode.blockedReason}>创建员工</Button>
            <Button onClick={() => { resetCreateState(); setViewMode('list') }}>取消</Button>
          </Space>
        </Form>

      </Card>
      )}

      <InitialPasswordModal
        open={passwordModalOpen}
        title="已创建 · 初始密码仅显示一次"
        passwords={initialPasswords}
        onClose={() => { setPasswordModalOpen(false); setInitialPasswords([]) }}
      />

      {/* #2934：「网点成员管理」——内嵌共享件，归属网点锁定 `/users/me.site_id`，
          角色字典注入，组件内不再外调 `/admin/roles`（避免 site_admin 无 bit10 权限）。 */}
      {siteEntries.canManageOwnSite && (
        <Modal
          title={`网点成员管理${meContext.siteName ? ` · ${meContext.siteName}` : ''}`}
          open={memberManageOpen}
          onCancel={() => setMemberManageOpen(false)}
          footer={null}
          width={720}
          destroyOnClose
        >
          <SiteMemberManagement
            siteId={meContext.siteId}
            showAddButton={false}
            roles={[
              { code: 'site_admin', name: '网点管理员' },
              { code: 'site_member', name: '网点员工' },
            ]}
          />
        </Modal>
      )}

      {/* #3492：唯一「添加成员」弹窗——直接添加本商户成员立即生效；非本商户/新用户
          提交申请后由商户管理员审批（弹窗内显示审批角色与入口）。 */}
      {siteEntries.canAddSiteMember && (
        <SiteMemberApplyModal
          open={addOpen}
          siteId={meContext.siteId}
          siteName={meContext.siteName}
          roles={[
            { code: 'site_admin', name: '网点管理员' },
            { code: 'site_member', name: '网点员工' },
          ]}
          onClose={() => setAddOpen(false)}
          onAdded={fetchStaffList}
        />
      )}

      {/* #2679：创建维修师对话框（与「直属成员管理」同一实现） */}
      <CreateTechnicianModal
        open={techOpen}
        onCancel={() => setTechOpen(false)}
        onCreated={fetchStaffList}
      />

      {/* #2393：成员详情抽屉（维修师档案随成员详情承载，独立档案页已下线） */}
      <MemberDetailDrawer
        open={!!detailMember}
        member={detailMember}
        businessRole={businessRole}
        onClose={() => setDetailMember(null)}
      />

      {/* #2052：原「员工已存在」冲突选择对话框已移除 —— 改为发送邀请通知 */}

    </div>
  )
}
