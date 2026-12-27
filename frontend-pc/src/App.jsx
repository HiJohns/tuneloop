import { useState, useEffect, useRef } from 'react'
import { BrowserRouter, Routes, Route, useNavigate, useLocation, useSearchParams, Navigate, useParams } from 'react-router-dom'
import { Layout, Menu, Breadcrumb, Spin, Modal } from 'antd'
import { Tabs } from 'antd'
import {
  ShoppingOutlined,
  SettingOutlined,
  LogoutOutlined,
  UserOutlined,
  ToolOutlined,
  AppstoreOutlined,
  TeamOutlined
} from '@ant-design/icons'

import { ProtectedRoute, AuthGuard, getToken, storeToken } from './components/ProtectedRoute'
import { api, initPermissionMapping, reportPCActivity } from './services/api'
import { userFacingErrorMessage } from './services/apiError'
import { CALLBACK_FAILURE_COPY, MISSING_CODE_MESSAGE, describeCallbackFailure, describeOAuthErrorParam } from './services/authCallbackFailure'
import { startActivityTracking } from './utils/pcSession'
import { saveCurrentPostAuthRedirect, consumePostAuthRedirect, clearPostAuthRedirect } from './utils/authRedirect'
import { readCachedBusinessRole, writeCachedBusinessRole } from './utils/businessRole'
import { buildTopbarIdentity } from './utils/identity'
import { SysPermBits, checkPermission, isNamespaceAdmin, getNamespaceAdminMenuKeys, TECHNICIAN_PROFILES_PERMISSION, AGREEMENT_REVIEW_PERMISSION, AGREEMENT_TEMPLATE_PERMISSION, INVENTORY_STOCK_PERMISSION, REPAIR_LIST_PERMISSION, REPAIR_MENU_LABEL, REPAIR_ROUTE_TITLE } from './config/menuPermissions'
import Dashboard from './pages/Dashboard'
import FinanceConfig from './pages/FinanceConfig'
import WorkOrderList from './pages/WorkOrderList'
import OrderManagement from './pages/OrderManagement'
import OrderDetail from './pages/OrderDetail' // #3515 PC 订单详情
import LeaseLedger from './pages/LeaseLedger'
import IAMSyncPage from './pages/IAMSyncPage'
import DepositFlow from './pages/DepositFlow'
import OverdueAlerts from './pages/OverdueAlerts'
import SupplierDB from './pages/SupplierDB'
import InstrumentStock from './pages/InstrumentStock'
import SiteManagement from './pages/SiteManagement'
import StaffManagement from './pages/StaffManagement'
import StaffEdit from './pages/StaffEdit'
import StaffResetPassword from './pages/StaffResetPassword'
import InviteManagement from './pages/InviteManagement'
import DirectMemberManagement from './pages/DirectMemberManagement'
import NotificationCenter from './components/NotificationCenter'
import PermissionManage from './pages/admin/PermissionManage'
import AppealManagement from './pages/AppealManagement'
import RepairConfigPage from './pages/admin/repair/RepairConfigPage'
import MerchantRepairList from './pages/admin/repair/MerchantRepairList'
import TechnicianProfiles from './pages/System/TechnicianProfiles'
import AgreementReview from './pages/admin/agreement/AgreementReview' // #3428 担保协议审核
import AgreementTemplates from './pages/admin/agreement/AgreementTemplates' // #3427 担保协议模板管理
import WarningManagement from './pages/admin/warnings/WarningManagement'
import WarningSettings from './pages/admin/warnings/WarningSettings'
import SmtpSettings from './pages/admin/warnings/SmtpSettings'
import NotificationSettings from './pages/merchant/NotificationSettings'
import MerchantProfile from './pages/merchant/MerchantProfile'
import TransitCenter from './pages/admin/transit/TransitCenter'
import PaymentList from './pages/admin/payments/PaymentList'
import BillingDashboard from './pages/admin/billing/BillingDashboard'
import WarehouseManagement from './pages/WarehouseManagement'
import LogoutPage from './pages/LogoutPage'
import InstrumentListUser from './pages/InstrumentListUser'
import InstrumentDetailUser from './pages/InstrumentDetailUser'
import OrderPayment from './pages/OrderPayment'
import ContractView from './pages/ContractView'
import CategoryList from './pages/admin/category/List'
import InstrumentList from './pages/admin/instrument/List'
import InstrumentForm from './pages/admin/instrument/Form'
import InstrumentDetail from './pages/admin/instrument/Detail'
import BatchImport from './pages/admin/instrument/BatchImport'
import SiteBulkImport from './pages/SiteBulkImport'
import StaffBulkImport from './pages/StaffBulkImport'
import UserProfile from './pages/UserProfile'
import ChangePassword from './pages/ChangePassword'

import PropertyList from './pages/admin/property/List'
import Setup from './pages/Setup'
import MerchantManagement from './pages/MerchantManagement'
import AuditLogPage from './pages/System/AuditLogPage'
import BannerManagePage from './pages/System/BannerManagePage'
import ContentEdit from './pages/admin/ContentEdit'
import MembershipLevelsPage from './pages/System/MembershipLevelsPage'
import MembershipHandbookPage from './pages/System/MembershipHandbookPage'
import GiftPolicies from './pages/System/GiftPolicies'
import UserManagement from './pages/System/UserManagement'
import FaceReviewPage from './pages/admin/face-review'
import PlatformStaffPage from './pages/admin/platform-staff'

import RentSetting from './pages/admin/inventory/RentSetting'
import MerchantPricingConfig from './pages/admin/pricing/MerchantPricingConfig'
import InvoiceList from './pages/admin/invoice/InvoiceList'

const { Header, Content, Sider } = Layout

const BRAND_COLOR = '#002140'
const API_BASE_URL = import.meta.env.VITE_API_BASE_URL || '/api'

// #1714: single builder for the IAM authorize URL (cold start, session
// loss re-login and active logout all use it).
function buildIAMLoginURL() {
  const iamUrl = window.APP_CONFIG?.pc?.iamExternalUrl || import.meta.env.VITE_BEACONIAM_EXTERNAL_URL || ''
  const clientId = window.APP_CONFIG?.pc?.iamClientId
  if (!clientId) { alert('无法获取配置，请刷新页面重试'); return null }
  const redirectUri = encodeURIComponent(window.location.origin + '/callback')
  return iamUrl + '/oauth/authorize?prompt=login&client_id=' + clientId + '&redirect_uri=' + redirectUri + '&response_type=code&noRegister=1'
}

function handleLogout() {
  // #3782: active logout clears any saved deep-link target
  clearPostAuthRedirect()
  // Clear localStorage
  localStorage.removeItem('token')
  localStorage.removeItem('token_expiry')
  localStorage.removeItem('user_info')
  localStorage.removeItem('user_role')
  localStorage.removeItem('user_sys_perm')
  localStorage.removeItem('user_cus_perm')
  localStorage.removeItem('user_cus_perm_ext')
  localStorage.removeItem('user_is_owner')
  localStorage.removeItem('refresh_token')
  
  // Clear cookies
  document.cookie = 'token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/;'
  document.cookie = 'refresh_token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/;'

  // Redirect to IAM login for proper logout with redirect back
  const url = buildIAMLoginURL()
  if (url) window.location.href = url
}

// #2538 D1: 只保留一个乐器详情页 —— 旧的 /site/stock/:id 存根（AssetDetail.jsx）
// 被删除，旧链接/书签/库存监控行点击统一重定向到 /instruments/detail/:id。
function LegacyStockDetailRedirect() {
  const { id } = useParams()
  return <Navigate to={`/instruments/detail/${id}`} replace />
}

function MainLayout() {
  const [collapsed, setCollapsed] = useState(false)
  const navigate = useNavigate()
  const location = useLocation()
  const [userInfo, setUserInfo] = useState(null)
  const [showExpiryWarning, setShowExpiryWarning] = useState(false)
  const [searchParams] = useSearchParams()
  const isFirstLogin = location.pathname === '/user/change-password' && searchParams.get('first_login') === '1'

  const [sessionError, setSessionError] = useState(null)
  const [aboutOpen, setAboutOpen] = useState(false) // #2069: 关于/版本

  // #1714: clear auth state, then either redirect straight to IAM (cold
  // start, direct=true) or stay on the page with a session-expired overlay
  // (session loss — keeps the frontend error scene alive for debugging).
  const redirectToIAMLogin = (direct) => {
    if (direct) saveCurrentPostAuthRedirect()
    localStorage.removeItem('token')
    localStorage.removeItem('token_expiry')
    localStorage.removeItem('refresh_token')
    localStorage.removeItem('user_info')
    localStorage.removeItem('user_role')
    localStorage.removeItem('user_is_owner')
    const cookieDomains = ['', '.cadenzayueqi.com', '.linxdeep.com']
    cookieDomains.forEach(domain => {
      const path = domain ? `; domain=${domain}` : ''
      document.cookie = `token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/${path}`
      document.cookie = `refresh_token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/${path}`
    })
    if (direct) {
      localStorage.setItem('last_logout_reason', 'no_token')
      const url = buildIAMLoginURL()
      if (url) window.location.href = url
      return
    }
    // Session loss: stay on the page with an overlay so console errors stay
    // visible (the 10s /logout detour cleared the scene instead of aiding).
    localStorage.setItem('auth_debug', JSON.stringify({
      reason: 'session_expired',
      time: new Date().toISOString(),
      url: window.location.href,
    }))
    setSessionError({ reason: 'session_expired' })
  }

  // Session expiry warning — check every 30s
  useEffect(() => {
    const checkExpiry = () => {
      if (location.pathname === '/callback') return
      const token = getToken()
      if (!token) {
        redirectToIAMLogin()
        return
      }
      try {
        const payload = JSON.parse(atob(token.split('.')[1]))
        const timeLeft = payload.exp * 1000 - Date.now()
        if (timeLeft < 60000 && timeLeft > 0) {
          setShowExpiryWarning(true)
        }
      } catch (e) {}
    }
    checkExpiry()
    const timer = setInterval(checkExpiry, 30000)
    return () => clearInterval(timer)
  }, [])

  // #2456: PC 后台静置超时 —— 只有显式用户交互才上报活动（60s 节流），
  // 后台 60s 通知轮询 / 30s token 检查都不算活动，否则 idle 永不触发（D3）。
  useEffect(() => {
    const stopActivityTracking = startActivityTracking(reportPCActivity)
    return stopActivityTracking
  }, [])

  // 60s countdown — force redirect when warning is shown
  useEffect(() => {
    if (showExpiryWarning) {
      const redirectTimer = setTimeout(() => {
        redirectToIAMLogin()
      }, 60000)
      return () => clearTimeout(redirectTimer)
    }
  }, [showExpiryWarning])

  const handleExtendSession = async () => {
    setShowExpiryWarning(false)
    try {
      await api.get('/config')
    } catch (e) {
      // DEBUG: temporarily disabled
      // redirectToIAMLogin()
    }
  }

  useEffect(() => {
    const token = getToken()
    console.log('%c[APP DEBUG] userInfo useEffect', 'color: teal;', {
      hasToken: !!token,
      tokenLen: token?.length,
      isJWT: token?.includes('.'),
      hasUserInfo: !!localStorage.getItem('user_info'),
      userInfoLen: localStorage.getItem('user_info')?.length,
      timestamp: new Date().toISOString()
    })

    if (token && token.includes('.')) {
      console.log('%c[APP DEBUG] attempting JWT parse...', 'color: teal;')
      try {
        const payload = JSON.parse(atob(token.split('.')[1]))

        console.log('%c[APP DEBUG] JWT success', 'color: green;', {
          sub: payload.sub,
          tid: payload.tid,
          oid: payload.oid,
          sys_perm: payload.sys_perm || payload.sysPerm,
          cus_perm: payload.cus_perm || payload.cusPerm,
          roles: payload.roles,
          role: payload.role,
          is_owner: payload.is_owner || payload.isOwner,
          timestamp: new Date().toISOString()
        })

        const name = payload.name || payload.username || payload.preferred_username || 
                     payload.displayName || payload.nickName || payload.nickname
        const email = payload.email || payload.mail || ''

        const userName = name || email || payload.sub?.substring(0, 8) || '用户'
        const userId = payload.sub || ''
        const role = (payload.role || payload.roles || payload.authorities || '').toString().toLowerCase()
        
        // Permission bitmaps from JWT (#414)
        // IAM may emit camelCase (sysPerm) or snake_case (sys_perm), read both
        const sysPerm = parseInt(payload.sys_perm || payload.sysPerm) || 0
        const cusPerm = parseInt(payload.cus_perm || payload.cusPerm) || 0
        const cusPermExt = payload.cus_perm_ext || payload.cusPermExt || ''
        const tid = payload.tid || ''
        const oid = payload.oid || ''
        const isOwner = !!(payload.is_owner || payload.isOwner)
        // beaconiam 功能角色 claim 名为 fn_roles（roles 为历史兼容）
        const roles = Array.isArray(payload.fn_roles) ? payload.fn_roles : (Array.isArray(payload.roles) ? payload.roles : [])
        // #2686 D1/D2：业务角色**不在前端推导**——「租户等于组织」这一结构特征
        // 对商户直属员工同样成立，`namespace_admin` 功能角色也不等于商户管理员，
        // 两者都是已废弃的本地镜像。
        // 初始值只读缓存（缺省 site_member 最小权限），随后由 GET /users/me 的
        // 权威 business_role 覆盖（见本 effect 末尾无条件拉取）。
        const businessRole = readCachedBusinessRole()
        
        const { role: _payloadRole, roles: _payloadRoles, ...payloadWithoutRole } = payload
        setUserInfo({
          name: userName,
          email,
          role,
          roles,
          businessRole,
          sysPerm,
          cusPerm,
          cusPermExt,
          isOwner,
          tid,
          oid,
          ...payloadWithoutRole
        })
        localStorage.setItem('user_info', JSON.stringify({ ...payloadWithoutRole, name, email, role, roles, businessRole, sysPerm, cusPerm, cusPermExt, isOwner, tid, oid }))
        localStorage.setItem('user_sys_perm', sysPerm.toString())
        localStorage.setItem('user_cus_perm', cusPerm.toString())
        localStorage.setItem('user_cus_perm_ext', cusPermExt || '')
        localStorage.setItem('user_business_role', writeCachedBusinessRole(businessRole))
        const permVersion = payload.perm_version || payload.permVersion || 0
        localStorage.setItem('perm_version', String(permVersion))

        // #2686 D2：无条件拉取权威业务角色（JWT 无 business_role claim）。以
        // `GET /users/me` 的 data.business_role 覆盖 state 与缓存；请求失败或后端
        // 未返回该字段时**保留缓存值**，绝不回退为本地 tid/oid 推断。
        if (userId) {
          api.get('/users/me').then(resp => {
            if (resp.code !== 20000) return
            const data = resp.data || {}
            const rawRole = typeof data.business_role === 'string' ? data.business_role.trim() : ''
            // #3157：顶栏组织段只取 /users/me 的 tenant_name/site_name（oid/tid 反查），
            // 前端不本地拼接；缺省存空串以清除切换组织前的旧值。
            const tenantName = typeof data.tenant_name === 'string' ? data.tenant_name.trim() : ''
            const siteName = typeof data.site_name === 'string' ? data.site_name.trim() : ''
            const authoritative = rawRole ? writeCachedBusinessRole(rawRole) : ''
            setUserInfo(prev => {
              if (!prev) return prev
              const next = {
                ...prev,
                tenantName,
                siteName,
                ...(authoritative ? { businessRole: authoritative } : {}),
              }
              // 兼容既有行为：JWT 缺姓名/邮箱时用 /users/me 回填展示名。
              if ((!prev.name || !prev.email) && data.name) next.name = data.name
              return next
            })
            // 同步 user_info 缓存（部分页面只在初始化时读 user_info）。
            try {
              const cachedUserInfo = JSON.parse(localStorage.getItem('user_info') || '{}')
              const cachedNext = { ...cachedUserInfo, tenantName, siteName }
              if (authoritative) cachedNext.businessRole = authoritative
              localStorage.setItem('user_info', JSON.stringify(cachedNext))
            } catch (e) {
              // 缓存损坏不阻断 bootstrap
            }
          }).catch(() => {})
        }
        console.log('%c[APP DEBUG] setUserInfo called', 'color: green;', { name: userName, email, role: businessRole, sysPerm, cusPerm })
      } catch (e) {
        console.error('%c[APP DEBUG] JWT parse FAILED', 'color: red;', e.message, e.stack)
      }
    } else if (token) {
      console.log('%c[APP DEBUG] token is opaque (no dots), trying localStorage fallback', 'color: orange;')
      const info = localStorage.getItem('user_info')
      console.log('%c[APP DEBUG] localStorage fallback', 'color: orange;', { hasUserInfo: !!info, infoLen: info?.length })
      if (info) {
        try {
          const parsed = JSON.parse(info)
          console.log('%c[APP DEBUG] setUserInfo from fallback', 'color: green;', parsed)
          setUserInfo(parsed)
        } catch (e) {
          console.error('%c[APP DEBUG] localStorage parse FAILED', 'color: red;', e.message)
        }
      }
    } else {
      console.log('%c[APP DEBUG] no token at all', 'color: red;')
    }
  }, [])

  // Load permission mapping and trigger re-render when ready
  const [permMappingReady, setPermMappingReady] = useState(false)
  useEffect(() => {
    console.log('%c[APP DEBUG] initPermissionMapping starting...', 'color: blue;')
    initPermissionMapping().then(() => {
      const mapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')
      console.log('%c[APP DEBUG] permMappingReady=true', 'color: green;', {
        keys: Object.keys(mapping).length,
        mapping: mapping,
        timestamp: new Date().toISOString()
      })
      setPermMappingReady(true)
    }).catch(() => setPermMappingReady(true))
  }, [])

  // Check force_password_change after userInfo is loaded
  useEffect(() => {
    if (!userInfo || location.pathname === '/user/change-password') return
    api.get('/users/me').then(resp => {
      if (resp.code === 20000 && resp.data?.force_password_change) {
        navigate('/user/change-password?first_login=1')
      }
    }).catch(() => {})
  }, [userInfo])
  
  const menuConfig = [
  {
    key: 'platform',
    icon: <SettingOutlined />,
    label: '平台管理',
    children: [
      // #2546 D13：商户管理员（本商户 OWNER/ADMIN）可进入商户管理（列表收窄到本商户），
      // 平台专属写操作在页面内按 businessRole 隐藏。
      { key: '/merchants', label: '商户管理', permission: { sysPermBits: [6], businessRoles: ['merchant_admin'] } },
      { key: '/system/user-management', label: '账户管理', permission: { sysPermBits: [6] } }, // #2064: 平台级账户管理（全部人员查找+关停），仅 system/namespace admin
      { key: '/face-review', label: '实名审核队列', permission: { sysPermBits: [18] } }, // #1793 T5
      { key: '/platform-staff', label: '平台员工管理', permission: { sysPermBits: [5] } }, // #1795 T6
      { key: '/organization/sites', label: '网点管理', permission: { sysPermBits: [10], cusPermCodes: ['instrument:create', 'instrument:read'], requireAll: true } },
      { key: '/staff', label: '人员管理', permission: { sysPermBits: [15], cusPermCodes: ['instrument:create', 'instrument:read'], requireAll: true } },
      { key: '/technician-profiles', label: '维修师档案', permission: TECHNICIAN_PROFILES_PERMISSION }, // #3123 商户级人员管理（member:invite）
      { key: '/agreement/reviews', label: '担保协议审核', permission: AGREEMENT_REVIEW_PERMISSION }, // #3428 与路由共用同一常量
      { key: '/appeals', label: '申诉处理', permission: { cusPermCodes: ['appeal:read'] } },
      { key: '/organization/iam-sync', label: '与 IAM 同步', permission: { sysPermBits: [10], cusPermCodes: ['instrument:create', 'instrument:read'], requireAll: true } },
      { key: '/system/permissions', label: '权限管理', permission: { sysPermBits: [27] } },
      { key: '/system/warnings', label: '警告管理', permission: { sysPermBits: [5] } },
      { key: '/system/warning-settings', label: '警告配置', permission: { sysPermBits: [5] } },
      { key: '/system/smtp-settings', label: '邮件服务配置', permission: { sysPermBits: [5] } },
      { key: '/merchant/notification-settings', label: '通知设置', permission: { sysPermBits: [10] } },
      { key: '/merchant/profile', label: '商户资料', permission: { sysPermBits: [10] } },
    ]
  },
  {
    key: 'product',
    icon: <AppstoreOutlined />,
    label: '商品管理',
    children: [
      { key: '/instruments/categories', label: '分类设置', permission: { cusPermCodes: ['category:manage'] } },
      { key: '/instruments/properties', label: '属性管理', permission: { cusPermCodes: ['attribute:manage'] } },
      { key: '/instruments/list', label: '乐器列表', permission: { cusPermCodes: ['instrument:create', 'instrument:read', 'instrument:update', 'instrument:delete'] } },
      { key: '/site/stock', label: '库存监控', permission: INVENTORY_STOCK_PERMISSION },
    ]
  },
  {
    key: 'transaction',
    icon: <ToolOutlined />,
    label: '交易管理',
    children: [
      { key: '/orders', label: '订单管理', permission: { cusPermCodes: ['order:read'] } },
      { key: '/lease/ledger', label: '租赁台账', permission: { cusPermCodes: ['instrument:read'] } },
      { key: '/admin/billing', label: '账单报表', permission: { cusPermCodes: ['order:read'] } },
      { key: '/repair/requests', label: REPAIR_MENU_LABEL, permission: REPAIR_LIST_PERMISSION },
      { key: '/warehouse', label: '库管工作台', permission: { cusPermCodes: ['instrument:read', 'instrument:update'] } },
      { key: '/transit-center', label: '中转中心', permission: { sysPermBits: [5] } },
      { key: '/overdue-alerts', label: '逾期告警', permission: { cusPermCodes: ['instrument:read'] } },
      { key: '/merchant/invoices', label: '发票管理', permission: { cusPermCodes: ['order:read'] } },
    ]
  },
  {
    key: 'strategy',
    icon: <SettingOutlined />,
    label: '策略配置',
    children: [
      { key: '/inventory/rent-setting', label: '租金设定', permission: { cusPermCodes: ['instrument:price'] } },
      { key: '/pricing/config', label: '定价策略', permission: { cusPermCodes: ['instrument:price_config'] } },
      { key: '/repair/settings', label: '维修工单设置', permission: { cusPermCodes: ['instrument:price_config'] } },
      { key: '/system/gift-policies', label: '乐币规则', permission: { cusPermCodes: ['rebate:manage'] } },
      { key: '/system/membership-levels', label: '会员级别管理', permission: { cusPermCodes: ['membership:manage'] } },
      { key: '/system/membership-handbook', label: '会员手册编辑', permission: { cusPermCodes: ['membership:manage'] } },
      { key: '/system/banners', label: '轮播图管理', permission: { cusPermCodes: ['banner:manage'] } },
      { key: '/system/agreement-templates', label: '担保协议模板', permission: AGREEMENT_TEMPLATE_PERMISSION }, // #3427 与路由共用同一常量
    ]
  },
  {
    key: 'system',
    icon: <SettingOutlined />,
    label: '系统设置',
    children: [
      { key: '/', label: '仪表盘' },
      { key: '/system/content-edit', label: '内容编辑', permission: { cusPermCodes: ['category:manage'] } },
      { key: '/system/audit-logs', label: '操作日志' },
    ]
  },
  { key: '/user/profile', icon: <UserOutlined />, label: '个人中心' }
]


function onMenuClick(e) {
  navigate(e.key)
}

  const sysPerm = userInfo?.sysPerm || 0
  const cusPerm = userInfo?.cusPerm || 0

  // Permission mapping from localStorage (loaded by api.js)
  const cusPermMapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')

  // Filter menu: children by permission, parent visible if any child visible
  const ownerAtMerchant = userInfo?.tid && userInfo?.tid === userInfo?.oid
  const isNsAdmin = isNamespaceAdmin(userInfo?.roles || [])
  const isItemVisible = (item, parentKey) => {
    const key = item.key || ''
    if (isNsAdmin && getNamespaceAdminMenuKeys().includes(key)) return true
    if (ownerAtMerchant && cusPerm === 0 && sysPerm === 0 && parentKey !== 'platform' && parentKey !== 'system') return true
    return checkPermission(item.permission, sysPerm, cusPerm, cusPermMapping, userInfo)
  }
  const filteredItems = menuConfig
    .map(item => item.children
      ? { ...item, children: item.children.filter(c => isItemVisible(c, item.key)) }
      : item)
    .filter(item => item.children
      ? item.children.length > 0
      : isItemVisible(item, item.key));

  console.log('%c[APP DEBUG] Menu filter result', 'color: purple;', {
    userInfoExists: !!userInfo,
    sysPerm, cusPerm,
    isNsAdmin, ownerAtMerchant,
    permMappingKeys: Object.keys(cusPermMapping).length,
    visibleItems: filteredItems.map(i => i.key),
    totalItems: menuConfig.length,
    timestamp: new Date().toISOString()
  })

  const selectedKeys = location.pathname.startsWith('/merchants')
    ? ['/merchants']
    : [location.pathname]
  let openKeys = []
  if (['/instruments/categories', '/instruments/properties', '/instruments/list', '/site/stock'].includes(location.pathname) || location.pathname.startsWith('/instruments/')) openKeys = ['product']
  else if (['/inventory/rent-setting', '/pricing/config', '/repair/settings', '/system/gift-policies', '/system/membership-levels', '/system/membership-handbook', '/system/banners', '/system/agreement-templates'].includes(location.pathname)) openKeys = ['strategy']
  else if (['/orders', '/warehouse', '/transit-center', '/overdue-alerts', '/merchant/invoices'].includes(location.pathname)) openKeys = ['transaction']
  else if (location.pathname.startsWith('/merchants') || ['/system/user-management', '/organization/sites', '/staff', '/technician-profiles', '/appeals', '/organization/iam-sync', '/system/permissions', '/system/warnings', '/system/warning-settings', '/system/smtp-settings', '/merchant/notification-settings', '/merchant/profile'].includes(location.pathname)) openKeys = ['platform']
  else if (['/', '/system/content-edit', '/system/audit-logs'].includes(location.pathname)) openKeys = ['system']
  else if (location.pathname.startsWith('/user/')) openKeys = []


  let pageTitle = '管理后台'

  // #1843: 详情/编辑页面包屑「乐器列表」→ 回到离开列表前的筛选/页码状态
  //（List.jsx 每次取数把带 query 的列表 URL 写入 sessionStorage；直达场景
  // 无记录时回退普通列表页）。
  const goInstrumentList = () => {
    const saved = sessionStorage.getItem('instrument_list_back')
    navigate(saved && saved.startsWith('/instruments/list') ? saved : '/instruments/list')
  }

  // Make breadcrumb items clickable
  const breadcrumbItems = [
    { title: <a href="#" onClick={(e) => { e.preventDefault(); navigate('/'); }}>TuneLoop</a> }
  ]
  
  const routeMap = {
    '/': { title: '仪表盘 (Dashboard)', parent: '系统设置' },
    '/instruments/categories': { title: '分类设置', parent: '商品管理' },
    '/instruments/properties': { title: '属性管理', parent: '商品管理' },
    '/system/banners': { title: '轮播图管理', parent: '策略配置' },
    '/system/agreement-templates': { title: '担保协议模板', parent: '策略配置' },
    '/system/content-edit': { title: '内容编辑', parent: '系统设置' },
    '/inventory/rent-setting': { title: '租金设定', parent: '策略配置' },
    '/pricing/config': { title: '定价策略', parent: '策略配置' },
    '/repair/settings': { title: '维修工单设置', parent: '策略配置' },
    '/repair/requests': { title: REPAIR_ROUTE_TITLE, parent: '交易管理' },
    '/technician-profiles': { title: '维修师档案', parent: '平台管理' },
    '/agreement/reviews': { title: '担保协议审核', parent: '平台管理' },
    '/system/gift-policies': { title: '乐币规则', parent: '策略配置' },
    '/system/membership-levels': { title: '会员级别管理', parent: '策略配置' },
    '/system/membership-handbook': { title: '会员手册编辑', parent: '策略配置' },
    '/orders': { title: '订单管理', parent: '交易管理' },
    '/instruments/list': { title: '乐器列表', parent: '商品管理' },
    '/site/stock': { title: '库存监控', parent: '商品管理' },
    '/warehouse': { title: '库管工作台', parent: '交易管理' },
    '/transit-center': { title: '中转中心', parent: '交易管理' },
    '/overdue-alerts': { title: '逾期告警', parent: '交易管理' },
    '/merchant/invoices': { title: '发票管理', parent: '交易管理' },
    '/organization/sites': { title: '网点管理', parent: '平台管理' },
    '/organization/sites/new': { title: '新建网点', parent: '网点管理' },
    '/staff': { title: '人员管理', parent: '平台管理' },
    '/appeals': { title: '申诉处理', parent: '平台管理' },
    '/organization/iam-sync': { title: '与 IAM 同步', parent: '平台管理' },
    '/merchants': { title: '商户管理', parent: '平台管理' },
    '/merchants/:id': { title: '商户详情', parent: '商户管理' },
    '/merchants/new': { title: '创建商户', parent: '商户管理' },
    '/system/audit-logs': { title: '操作日志', parent: '系统设置' },
    '/system/user-management': { title: '账户管理', parent: '平台管理' },
    '/system/permissions': { title: '权限管理', parent: '平台管理' },
    '/system/warnings': { title: '警告管理', parent: '平台管理' },
    '/system/warning-settings': { title: '警告配置', parent: '平台管理' },
    '/system/smtp-settings': { title: '邮件服务配置', parent: '平台管理' },
    '/merchant/notification-settings': { title: '通知设置', parent: '平台管理' },
    '/merchant/profile': { title: '商户资料', parent: '平台管理' },
  }


  if (routeMap[location.pathname]) {
    pageTitle = routeMap[location.pathname].title
    // 父级菜单可点击（返回首页）
    if (routeMap[location.pathname].parent === '乐器管理') {
      breadcrumbItems.push({ 
        title: <a href="#" onClick={(e) => { e.preventDefault(); navigate('/'); }}>{routeMap[location.pathname].parent}</a> 
      })
    } else {
      breadcrumbItems.push({ title: routeMap[location.pathname].parent })
    }
    breadcrumbItems.push({ title: pageTitle })
  } else if (location.pathname.startsWith('/merchants/')) {
    pageTitle = location.pathname === '/merchants/new' ? '创建商户' : '商户详情'
    breadcrumbItems.push(
      { title: '平台管理' },
      { title: <a href="#" onClick={(e) => { e.preventDefault(); navigate('/merchants'); }}>商户管理</a> },
      { title: pageTitle }
    )
  } else if (location.pathname.startsWith('/site/stock/')) {
    pageTitle = '资产详情'
    breadcrumbItems.push({ title: '基础数据' }, { title: '乐器库存' }, { title: '资产详情' })
  } else if (location.pathname.startsWith('/instruments/detail/')) {
    pageTitle = '乐器详情'
    breadcrumbItems.push(
      { title: <a href="#" onClick={(e) => { e.preventDefault(); navigate('/'); }}>乐器管理</a> },
      { title: <a href="#" onClick={(e) => { e.preventDefault(); goInstrumentList(); }}>乐器列表</a> },
      { title: '乐器详情' }
    )
  } else if (location.pathname.match(/^\/instruments\/[^/]+\/edit$/)) {
    pageTitle = '编辑乐器'
    breadcrumbItems.push(
      { title: <a href="#" onClick={(e) => { e.preventDefault(); navigate('/'); }}>乐器管理</a> },
      { title: <a href="#" onClick={(e) => { e.preventDefault(); goInstrumentList(); }}>乐器列表</a> },
      { title: '编辑乐器' }
    )
  } else if (location.pathname.match(/^\/instruments\/[^/]+$/) && location.pathname !== '/instruments/list') {
    pageTitle = '乐器详情'
    breadcrumbItems.push({ title: '乐器详情' })
  }

  const tokenBeforeRedirect = getToken()
  console.log('%c[APP DEBUG] render-level token check', 'color: teal;', {
    hasToken: !!tokenBeforeRedirect,
    tokenType: tokenBeforeRedirect ? (tokenBeforeRedirect.includes('.') ? 'JWT' : 'opaque') : 'none',
    pathname: location.pathname,
    localStorageToken: !!localStorage.getItem('token'),
    sessionStorageToken: !!sessionStorage.getItem('token'),
    cookieToken: !!(document.cookie && document.cookie.includes('token')),
    timestamp: new Date().toISOString()
  })

  // #1714: session-expired overlay auto-redirect (30s). Declared BEFORE any
  // conditional return — moving it below the early returns would change the
  // hooks count across renders (React #310 white screen).
  useEffect(() => {
    if (!sessionError) return
    const t = setTimeout(() => redirectToIAMLogin(true), 30000)
    return () => clearTimeout(t)
  }, [sessionError])

  if (!getToken() && location.pathname !== '/callback' && location.pathname !== '/logout') {
    console.log('%c[APP DEBUG] redirecting to IAM (no token)', 'color: red;')
    redirectToIAMLogin(true)
    return null
  }

  if (isFirstLogin) {
    return <ChangePassword />
  }

  if (location.pathname !== '/callback' && (userInfo === null || !permMappingReady)) {
    console.log('%c[APP DEBUG] Waiting for init', 'color: gray;', {
      userInfoExists: !!userInfo, permMappingReady,
      timestamp: new Date().toISOString()
    })
    return <Spin fullscreen tip="正在初始化..." />
  }

  if (sessionError) {
    return (
      <div style={{
        minHeight: '100vh', display: 'flex', flexDirection: 'column',
        alignItems: 'center', justifyContent: 'center', background: '#FDFBF7',
        fontFamily: 'sans-serif', gap: 16,
      }}>
        <h2 style={{ color: '#c0392b', fontSize: 22 }}>会话已过期</h2>
        <p style={{ color: '#666' }}>登录状态已失效，请重新登录（页面已停留，便于检查控制台错误）。</p>
        <div style={{ display: 'flex', gap: 12 }}>
          <button onClick={() => redirectToIAMLogin(true)}
            style={{ padding: '10px 28px', borderRadius: 8, border: 'none', background: '#2A6DF4', color: '#fff', fontSize: 15, fontWeight: 600, cursor: 'pointer' }}>
            立即重新登录
          </button>
          <button onClick={() => setSessionError(null)}
            style={{ padding: '10px 28px', borderRadius: 8, border: '1px solid #d4d4d8', background: '#fff', color: '#666', fontSize: 15, cursor: 'pointer' }}>
            停留调试
          </button>
        </div>
        <p style={{ color: '#aaa', fontSize: 12 }}>30 秒后自动跳转登录页</p>
      </div>
    )
  }

  return (
    <>
    <Layout style={{ minHeight: '100vh' }}>
      <Sider 
        width={220} 
        theme="dark"
        style={{ backgroundColor: BRAND_COLOR }}
        collapsible 
        collapsed={collapsed} 
        onCollapse={(value) => setCollapsed(value)}
      >
        <div className="h-16 flex items-center justify-center text-white font-bold text-lg overflow-hidden whitespace-nowrap" style={{ backgroundColor: 'rgba(255,255,255,0.1)' }}>
          {collapsed ? 'TL' : 'TuneLoop 管理后台'}
        </div>
        <Menu
          theme="dark"
          mode="inline"
          selectedKeys={selectedKeys}
          defaultOpenKeys={openKeys}
          items={filteredItems}
          onClick={onMenuClick}
          style={{ backgroundColor: BRAND_COLOR }}
        />
      </Sider>
      <Layout>
        <Header className="bg-white px-6 shadow flex justify-between items-center h-16">
          <div>
            <Breadcrumb items={breadcrumbItems} className="text-sm text-gray-500" />
          </div>
          <div className="flex items-center gap-4">
            {/* #2114 PC 消息中心（顶栏铃铛 + 未读徽标 + 动作直达） */}
            <NotificationCenter />
            {/* #2069: 关于/版本入口（点击查看后台版本与环境） */}
            <span
              className="text-xs text-gray-400 cursor-pointer hover:text-gray-600"
              onClick={() => setAboutOpen(true)}
              title="关于"
            >
              关于
              {window.APP_CONFIG?.version && window.APP_CONFIG.version !== 'dev'
                ? ` · v${window.APP_CONFIG.version}`
                : ''}
            </span>
            <div>
              {userInfo ? (
                <div className="flex items-center gap-2">
                  <UserOutlined className="text-gray-600 text-lg" />
                  <span className="text-gray-700 font-medium">
                    {buildTopbarIdentity({
                      name: userInfo.name,
                      email: userInfo.email,
                      tenantName: userInfo.tenantName,
                      siteName: userInfo.siteName,
                      businessRole: userInfo.businessRole,
                    })}
                  </span>
                </div>
              ) : (
                <span className="text-gray-500">用户信息加载中...</span>
              )}
            </div>
            <button
              onClick={handleLogout}
              className="flex items-center gap-1 px-3 py-1 text-sm text-gray-600 hover:text-red-600"
            >
              <LogoutOutlined />
              退出
            </button>
          </div>
        </Header>
        <Content className="p-6 bg-gray-100 overflow-y-auto">
          <Routes>
            <Route path="/setup" element={<Setup />} />
            <Route path="/" element={<ProtectedRoute><Dashboard /></ProtectedRoute>} />
            <Route path="/assets" element={<ProtectedRoute><div className="bg-white p-6 rounded shadow">资产管理</div></ProtectedRoute>} />
            <Route path="/lease/ledger" element={<ProtectedRoute><LeaseLedger /></ProtectedRoute>} />
            <Route path="/finance" element={<ProtectedRoute><FinanceConfig /></ProtectedRoute>} />
            <Route path="/finance/quotes" element={<ProtectedRoute><div className="bg-white p-6 rounded shadow">报价单管理</div></ProtectedRoute>} />
            <Route path="/site/stock" element={<ProtectedRoute requiredPermission={INVENTORY_STOCK_PERMISSION}><InstrumentStock /></ProtectedRoute>} />
            <Route path="/site/stock/:id" element={<ProtectedRoute requiredPermission={INVENTORY_STOCK_PERMISSION}><LegacyStockDetailRedirect /></ProtectedRoute>} />
            <Route path="/organization/sites" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10], cusPermCodes: ['instrument:create', 'instrument:read'], requireAllGroups: true }}><SiteManagement /></ProtectedRoute>} />
            <Route path="/organization/sites/new" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><SiteManagement /></ProtectedRoute>} />
            <Route path="/organization/sites/:id/edit" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><SiteManagement /></ProtectedRoute>} />
            <Route path="/organization/iam-sync" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10], cusPermCodes: ['instrument:create', 'instrument:read'], requireAll: true }}><IAMSyncPage /></ProtectedRoute>} />
            <Route path="/organization/sites/:id/new" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><SiteManagement /></ProtectedRoute>} />
            <Route path="/organization/sites/:id" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><SiteManagement /></ProtectedRoute>} />
            {/* #2546 D13：本商户 merchant_admin 可读（数据面收窄），/merchants/new 仍平台专属 */}
            <Route path="/merchants" element={<ProtectedRoute requiredPermission={{ sysPermBits: [6], businessRoles: ['merchant_admin'] }}><MerchantManagement /></ProtectedRoute>} />
            <Route path="/merchants/:id" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5], businessRoles: ['merchant_admin'] }}><MerchantManagement /></ProtectedRoute>} />
            <Route path="/merchants/new" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><MerchantManagement /></ProtectedRoute>} />
            <Route path="/system/audit-logs" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['audit_log:read'] }}><AuditLogPage /></ProtectedRoute>} />
            <Route path="/system/user-management" element={<ProtectedRoute requiredPermission={{ sysPermBits: [6] }}><UserManagement /></ProtectedRoute>} />
            <Route path="/face-review" element={<ProtectedRoute requiredPermission={{ sysPermBits: [18] }}><FaceReviewPage /></ProtectedRoute>} /> {/* #1793 T5 */}
            <Route path="/platform-staff" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><PlatformStaffPage /></ProtectedRoute>} /> {/* #1795 T6 */}
            <Route path="/staff" element={<ProtectedRoute requiredPermission={{ sysPermBits: [15], cusPermCodes: ['instrument:create', 'instrument:read'], requireAllGroups: true }}><StaffManagement /></ProtectedRoute>} />
            <Route path="/staff/:id/edit" element={<ProtectedRoute requiredPermission={{ sysPermBits: [15] }}><StaffEdit /></ProtectedRoute>} />
            <Route path="/staff/:id/reset-password" element={<ProtectedRoute requiredPermission={{ sysPermBits: [15] }}><StaffResetPassword /></ProtectedRoute>} />
            <Route path="/staff/invites" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['member:invite'] }}><InviteManagement /></ProtectedRoute>} /> {/* #2114 */}
            <Route path="/staff/direct" element={<ProtectedRoute requiredPermission={{ sysPermBits: [15], cusPermCodes: ['member:invite'] }}><DirectMemberManagement /></ProtectedRoute>} /> {/* #2114 */}
            <Route path="/appeals" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['appeal:read'] }}><AppealManagement /></ProtectedRoute>} />
            <Route path="/workorders" element={<ProtectedRoute><WorkOrderList /></ProtectedRoute>} />
            <Route path="/repair/settings" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:price_config'] }}><RepairConfigPage /></ProtectedRoute>} />
            <Route path="/repair/requests" element={<ProtectedRoute requiredPermission={REPAIR_LIST_PERMISSION}><MerchantRepairList /></ProtectedRoute>} />
            <Route path="/technician-profiles" element={<ProtectedRoute requiredPermission={TECHNICIAN_PROFILES_PERMISSION}><TechnicianProfiles /></ProtectedRoute>} /> {/* #3123 与菜单共用同一常量 */}
            <Route path="/agreement/reviews" element={<ProtectedRoute requiredPermission={AGREEMENT_REVIEW_PERMISSION}><AgreementReview /></ProtectedRoute>} /> {/* #3428 与菜单共用同一常量 */}
            <Route path="/maintenance/suppliers" element={<ProtectedRoute><SupplierDB /></ProtectedRoute>} />
            <Route path="/system/permissions" element={<ProtectedRoute requiredPermission={{ sysPermBits: [27] }}><PermissionManage /></ProtectedRoute>} />
            <Route path="/system/banners" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['banner:manage'] }}><BannerManagePage /></ProtectedRoute>} />
            <Route path="/system/agreement-templates" element={<ProtectedRoute requiredPermission={AGREEMENT_TEMPLATE_PERMISSION}><AgreementTemplates /></ProtectedRoute>} />
            <Route path="/system/content-edit" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['category:manage'] }}><ContentEdit /></ProtectedRoute>} />
            <Route path="/system/membership-levels" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['membership:manage'] }}><MembershipLevelsPage /></ProtectedRoute>} />
            <Route path="/system/membership-handbook" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['membership:manage'] }}><MembershipHandbookPage /></ProtectedRoute>} />
            <Route path="/system/gift-policies" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['rebate:manage'] }}><GiftPolicies /></ProtectedRoute>} />
            <Route path="/system/warnings" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><WarningManagement /></ProtectedRoute>} />
            <Route path="/system/warning-settings" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><WarningSettings /></ProtectedRoute>} />
            <Route path="/system/smtp-settings" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><SmtpSettings /></ProtectedRoute>} />
            <Route path="/merchant/notification-settings" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><NotificationSettings /></ProtectedRoute>} />
            <Route path="/merchant/profile" element={<ProtectedRoute requiredPermission={{ sysPermBits: [10] }}><MerchantProfile /></ProtectedRoute>} />
            <Route path="/transit-center" element={<ProtectedRoute requiredPermission={{ sysPermBits: [5] }}><TransitCenter /></ProtectedRoute>} />
            <Route path="/inventory/rent-setting" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:price'] }}><RentSetting /></ProtectedRoute>} />
            <Route path="/pricing/config" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:price_config'] }}><MerchantPricingConfig /></ProtectedRoute>} />
            <Route path="/warehouse" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:read', 'instrument:update'] }}><WarehouseManagement /></ProtectedRoute>} />
              <Route path="/overdue-alerts" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:read'] }}><OverdueAlerts /></ProtectedRoute>} />
              <Route path="/merchant/invoices" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['order:read'] }}><InvoiceList /></ProtectedRoute>} />
              <Route path="/admin/payments" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:read'] }}><PaymentList /></ProtectedRoute>} />
              <Route path="/admin/billing" element={<ProtectedRoute><BillingDashboard /></ProtectedRoute>} />
            <Route path="/user/profile" element={<ProtectedRoute><UserProfile /></ProtectedRoute>} />
            <Route path="/user/change-password" element={<ProtectedRoute><ChangePassword /></ProtectedRoute>} />
            <Route path="/instruments" element={<ProtectedRoute><InstrumentListUser /></ProtectedRoute>} />
            <Route path="/instruments/:id" element={<ProtectedRoute><InstrumentDetailUser /></ProtectedRoute>} />
            <Route path="/orders/:id/payment" element={<ProtectedRoute><OrderPayment /></ProtectedRoute>} />
            <Route path="/orders/:id" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['order:read'] }}><OrderDetail /></ProtectedRoute>} /> {/* #3515 PC 订单详情 */}
            <Route path="/orders" element={<ProtectedRoute><OrderManagement /></ProtectedRoute>} />
            <Route path="/user/contracts/:id" element={<ProtectedRoute><ContractView /></ProtectedRoute>} />
          
            <Route path="/instruments/categories" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['category:manage'] }}><CategoryList /></ProtectedRoute>} />
            <Route path="/instruments/categories/:id" element={<ProtectedRoute><CategoryList /></ProtectedRoute>} />
            <Route path="/instruments/categories/:id/edit" element={<ProtectedRoute><CategoryList /></ProtectedRoute>} />
            <Route path="/instruments/categories/new" element={<ProtectedRoute><CategoryList /></ProtectedRoute>} />
            <Route path="/instruments/list" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:create', 'instrument:read', 'instrument:update', 'instrument:delete'] }}><InstrumentList /></ProtectedRoute>} />
             <Route path="/instruments/list/add" element={<ProtectedRoute><InstrumentForm /></ProtectedRoute>} />
             <Route path="/instruments/list/edit/:id" element={<ProtectedRoute><InstrumentForm /></ProtectedRoute>} />
              <Route path="/instruments/detail/:id" element={<ProtectedRoute><InstrumentDetail /></ProtectedRoute>} />
               <Route path="/instruments/batch-import" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['instrument:create'] }}><BatchImport /></ProtectedRoute>} />
                <Route path="/instruments/:id/edit" element={<ProtectedRoute><InstrumentForm /></ProtectedRoute>} />
                <Route path="/instruments/properties" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['attribute:manage'] }}><PropertyList /></ProtectedRoute>} />
                <Route path="/organization/sites/bulk-import" element={<ProtectedRoute requiredPermission={{ sysPermBits: [12] }}><SiteBulkImport /></ProtectedRoute>} />
                <Route path="/staff/bulk-import" element={<ProtectedRoute requiredPermission={{ sysPermBits: [17] }}><StaffBulkImport /></ProtectedRoute>} />
          </Routes>
        </Content>
      </Layout>
    </Layout>
    {/* #2069: 关于 Modal（版本/构建/环境，数据源 /api/config） */}
    <Modal
      title="关于"
      open={aboutOpen}
      onCancel={() => setAboutOpen(false)}
      footer={null}
      width={360}
    >
      {(() => {
        const host = window.location.host || ''
        const env = host.includes('localhost') || host.includes('127.0.0.1')
          ? '开发'
          : host.includes('preweb') ? '预生产'
          : host.includes('cadenzayueqi.com') ? '生产'
          : '未知'
        const version = window.APP_CONFIG?.version || '未知'
        const build = window.APP_CONFIG?.build || import.meta.env.VITE_APP_VERSION || '-'
        return (
          <div className="text-sm text-gray-700 flex flex-col gap-2">
            <div>后台版本：<span className="font-medium">v{version}</span></div>
            <div>构建：<span className="font-mono text-xs">{build}</span></div>
            <div>环境：<span className="font-medium">{env}</span></div>
            <div className="text-xs text-gray-400">TuneLoop 运营后台</div>
          </div>
        )
      })()}
    </Modal>
    {showExpiryWarning && (
      <div
        onClick={handleExtendSession}
        style={{
          position: 'fixed', top: 0, left: 0, right: 0, bottom: 0,
          background: 'rgba(0,0,0,0.6)', zIndex: 9999,
          display: 'flex', alignItems: 'center', justifyContent: 'center',
          cursor: 'pointer',
        }}
      >
        <div style={{
          background: '#fff', padding: '32px 48px', borderRadius: 12,
          textAlign: 'center', boxShadow: '0 4px 20px rgba(0,0,0,0.3)',
        }}>
          <h2 style={{ marginBottom: 12, fontSize: 20 }}>会话即将结束</h2>
          <p style={{ color: '#888', marginBottom: 8 }}>点击任意位置即可继续操作</p>
        </div>
      </div>
    )}
  </>
  )
}

function OAuthCallback() {
  const [loading, setLoading] = useState(true)
  const [errorMsg, setErrorMsg] = useState(null)
  const [errorHint, setErrorHint] = useState('') // #2708：50202 的可执行提示
  const navigate = useNavigate()
  const exchangedRef = useRef(false)
  
  const getOAuthUrl = () => {
    const config = window.APP_CONFIG?.pc || {
      iamExternalUrl: import.meta.env.VITE_BEACONIAM_EXTERNAL_URL || '',
      iamClientId: null,
      iamRedirectUri: import.meta.env.VITE_IAM_PC_REDIRECT_URI || ''
    }
    const redirectUri = encodeURIComponent(config.iamRedirectUri)
    return `${config.iamExternalUrl}/oauth/authorize?prompt=login&client_id=${config.iamClientId}&redirect_uri=${redirectUri}&response_type=code&noRegister=1`
  }

  useEffect(() => {
    if (exchangedRef.current) return
    exchangedRef.current = true

    const params = new URLSearchParams(window.location.search)
    const code = params.get('code')
    const error = params.get('error')

    if (error) {
      // #2732：ASCII 错误码只进 console，页面展示固定中文说明（文案 owner = authCallbackFailure.js）。
      const oauthError = describeOAuthErrorParam(error)
      console.debug('%c[CALLBACK DEBUG] oauth error param', 'color: red;', { error })
      setErrorMsg(oauthError.message)
      setErrorHint(oauthError.hint)
      setLoading(false)
      setTimeout(() => {
        const url = buildIAMLoginURL()
        if (url) window.location.href = url
      }, 1000)
      return
    }

    if (!code) {
      setErrorMsg(MISSING_CODE_MESSAGE)
      setLoading(false)
      setTimeout(() => {
        const url = buildIAMLoginURL()
        if (url) window.location.href = url
      }, 1000)
      return
    }

    const existingToken = getToken()
    if (existingToken) {
      console.log('%c[CALLBACK DEBUG] Token already exists, skipping exchange', 'color: teal;', { tokenType: existingToken.includes('.') ? 'JWT' : 'opaque' })
      const redirectTo = consumePostAuthRedirect()
      window.location.href = redirectTo
      return
    }

    const exchangeCodeForToken = async () => {
      try {
        setLoading(true)
        
        const response = await fetch(`${API_BASE_URL}/auth/callback`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ code }),
        })

        // Clear code from URL to prevent re-submission on refresh
        if (window.history && window.history.replaceState) {
          const url = new URL(window.location)
          url.searchParams.delete('code')
          url.searchParams.delete('state')
          window.history.replaceState({}, '', url)
        }

        if (!response.ok) {
          // #2708：解析 JSON 失败体（50202 的 message/hint 必须到达用户眼前），
          // 先于任何 storeToken/localStorage 写入；损坏体降级为中文兜底。
          const payload = await response.json().catch(() => null)
          const failure = describeCallbackFailure(response.status, payload)
          console.error('%c[CALLBACK DEBUG] exchange rejected', 'color: red;', { status: response.status, code: failure.code })
          setLoading(false)
          setErrorMsg(failure.message)
          setErrorHint(failure.hint)
          return
        }

        const responseData = await response.json()
        console.log('%c[CALLBACK DEBUG] exchange response', 'color: teal;', { status: response.status, code: responseData.code, hasAccessToken: !!responseData.data?.access_token, hasData: !!responseData.data })

        const tokenData = responseData.data || responseData

        if (tokenData.relogin) {
          console.log('[OAuth] Code already used, redirecting to IAM for new code')
          const cookieDomains = ['', '.cadenzayueqi.com', '.linxdeep.com']
          cookieDomains.forEach(domain => {
            const path = domain ? `; domain=${domain}` : ''
            document.cookie = `token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/${path}`
            document.cookie = `refresh_token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/${path}`
          })
          const url = buildIAMLoginURL()
          if (url) window.location.href = url
          return
        }
        
        if (tokenData.access_token) {
          console.log('%c[CALLBACK DEBUG] got access_token, storing...', 'color: green;', { tokenLen: tokenData.access_token.length, isJWT: tokenData.access_token.includes('.'), hasRefresh: !!tokenData.refresh_token })

          const expiresIn = Math.max(tokenData.expires_in || 3600, 60)
          storeToken(tokenData.access_token, expiresIn)

          console.log('%c[CALLBACK DEBUG] after storeToken', 'color: green;', { localStorageHasToken: !!localStorage.getItem('token'), localStorageHasExpiry: !!localStorage.getItem('token_expiry') })
          if (tokenData.refresh_token) {
            localStorage.setItem('refresh_token', tokenData.refresh_token)
          }

          if (tokenData.user_info) {
            localStorage.setItem('user_info', JSON.stringify(tokenData.user_info))
          }
          if (tokenData.role) {
            localStorage.setItem('user_role', tokenData.role)
          }

          const redirectTo = consumePostAuthRedirect()
          console.log('%c[CALLBACK DEBUG] redirecting to', 'color: green;', { redirectTo, localStorageHasToken: !!localStorage.getItem('token') })
          window.location.href = redirectTo
        } else {
          console.error('%c[CALLBACK DEBUG] no access_token in response', 'color: red;', responseData)
          throw new Error('No access token received')
        }
      } catch (error) {
        console.error('%c[CALLBACK DEBUG] exchange FAILED', 'color: red;', { message: error.message, stack: error.stack })
        setLoading(false)
        setErrorMsg(userFacingErrorMessage(error, CALLBACK_FAILURE_COPY.fallbackMessage))
        localStorage.removeItem('token')
        localStorage.removeItem('token_expiry')
        // Don't auto-redirect — let user see the error and manually retry
      }
    }

    exchangeCodeForToken()
  }, [])

  if (errorMsg) {
    return (
      <div style={{ 
        display: 'flex', 
        justifyContent: 'center', 
        alignItems: 'center', 
        height: '100vh',
        background: '#f0f2f5',
        flexDirection: 'column',
        gap: '16px'
      }}>
        <h2 style={{ color: 'red' }}>{CALLBACK_FAILURE_COPY.title}</h2>
        <p style={{ maxWidth: '600px', wordBreak: 'break-all', textAlign: 'center' }}>{errorMsg}</p>
        {errorHint ? (
          <p style={{ color: '#333', maxWidth: '600px', textAlign: 'center' }}>{errorHint}</p>
        ) : null}
        <p style={{ color: '#666', maxWidth: '600px', textAlign: 'center' }}>{CALLBACK_FAILURE_COPY.guidance}</p>
        <button onClick={() => window.location.href = getOAuthUrl()} style={{ padding: '10px 24px', cursor: 'pointer' }}>
          {CALLBACK_FAILURE_COPY.retryLabel}
        </button>
      </div>
    )
  }

  if (loading) {
    return <Spin fullscreen tip="正在完成登录..." />
  }

  return null
}

function App() {
  const [configReady, setConfigReady] = useState(false)
  useEffect(() => {
    api.get('/config')
      .then(data => {
        if (data) {
          window.APP_CONFIG = data?.data || data
        }
      })
      .catch(err => console.error('Failed to load config:', err))
      .finally(() => setConfigReady(true))
  }, [])
  
  if (!configReady) return <Spin fullscreen tip="正在加载配置..." />
  
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/logout" element={<LogoutPage />} />
        <Route path="/callback" element={<OAuthCallback />} />
        <Route path="*" element={<MainLayout />} />
      </Routes>
    </BrowserRouter>
  )
}

export default App
