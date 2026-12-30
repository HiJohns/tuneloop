import { BrowserRouter, Routes, Route } from 'react-router-dom'
import { useEffect, useState } from 'react'
import { message } from 'antd'
import { getToken, initPermissionMapping, publicRoutes, request } from './services/api'
import { storage, session, navigation, env } from './platform'
import { initializeApp, storeToken, parseJWT, cachePermissions, getWXConfig, showLoginReason, setInitDeps } from './platform/init'
import DialogHost from './components/DialogHost'
import PathParamRedirect from './routes/PathParamRedirect'

setInitDeps(initPermissionMapping, publicRoutes)

// #2320: H5 生产端 JS 错误上报（weapp 另立）。只上报 message/stack/route/version/UA，
// 上报失败静默；同 message+route 每分钟最多一次，避免刷爆后端。
const CLIENT_ERROR_WINDOW_MS = 60 * 1000
const clientErrorSentAt = new Map()

function sanitizeClientErrorText(value, limit) {
  return String(value || '')
    .replace(/(Bearer\s+)[A-Za-z0-9._~+/-]+=*/gi, '$1[redacted]')
    .replace(/((?:token|access_token|refresh_token|phone|id_card|id_card_no|password)\s*[=:]\s*)[^\s,;]+/gi, '$1[redacted]')
    .replace(/\b1[3-9]\d{9}\b/g, '[redacted-phone]')
    .replace(/\b\d{17}[\dXx]\b/g, '[redacted-id]')
    .slice(0, limit)
}

function reportClientError(rawMessage, rawStack) {
  try {
    if (typeof window === 'undefined' || typeof navigator === 'undefined') return
    const errorMessage = sanitizeClientErrorText(rawMessage, 1024) || 'unknown client error'
    const route = sanitizeClientErrorText(window.location.pathname + window.location.search, 512)
    const key = errorMessage + '|' + route
    const now = Date.now()
    if (now - (clientErrorSentAt.get(key) || 0) < CLIENT_ERROR_WINDOW_MS) return
    clientErrorSentAt.set(key, now)

    const payload = {
      message: errorMessage,
      stack: sanitizeClientErrorText(rawStack, 8192),
      route,
      version: String(env.version || '').slice(0, 64),
      user_agent: String(navigator.userAgent || '').slice(0, 500),
    }
    const url = `${env.apiBaseUrl}/client-error`
    const body = JSON.stringify(payload)
    if (navigator.sendBeacon) {
      const blob = new Blob([body], { type: 'application/json' })
      if (navigator.sendBeacon(url, blob)) return
    }
    fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body, keepalive: true }).catch(() => {})
  } catch {
    // 错误上报不得影响页面
  }
}

if (typeof window !== 'undefined') {
  window.addEventListener('error', (event) => {
    reportClientError(event?.message || 'window.onerror', event?.error?.stack || '')
  })
  window.addEventListener('unhandledrejection', (event) => {
    const reason = event?.reason
    reportClientError(reason?.message || String(reason || 'unhandledrejection'), reason?.stack || '')
  })
}

import Home from './pages/Home'
import ContentPage from './pages/ContentPage'
import Setting from './pages/Setting'
import About from './pages/About'
import AccountCancel from './pages/AccountCancel'
import Detail from './pages/Detail'
import Checkout from './pages/Checkout'
import Success from './pages/Success'
import Profile from './pages/Profile'
import EditProfile from './pages/profile/edit'
import FaceVerify from './pages/FaceVerify'
import AccountSelect from './pages/account-select'
import ReceiveConfirm from './pages/ReceiveConfirm'
import ReturnConfirm from './pages/ReturnConfirm'
import MyLeases from './pages/MyLeases'
import Mall from './pages/Mall'
import Invoice from './pages/Invoice'
import InvoiceConfirm from './pages/InvoiceConfirm'
import Messages from './pages/Messages'
import MessageDetail from './pages/MessageDetail'
import PaymentComplete from './pages/PaymentComplete'
import Payment from './pages/Payment'
import BatchPayment from './pages/BatchPayment'
import CreditAssessment from './pages/CreditAssessment'
import Renewal from './pages/Renewal'
import StaffInstruments from './pages/StaffInstruments'
import StaffInstrumentDetail from './pages/StaffInstrumentDetail'
import StaffInstrumentForm from './pages/StaffInstrumentForm'
import StaffReceiveConfirm from './pages/StaffReceiveConfirm'
import StaffDeliverConfirm from './pages/StaffDeliverConfirm'
import ShippingInterface from './pages/ShippingInterface'
import Search from './pages/Search'
import ReceivingInterface from './pages/ReceivingInterface'
import Cart from './pages/Cart'
import StaffOrders from './pages/StaffOrders'
import MyRepairs from './pages/MyRepairs'
import TechRepairWorkbench from './pages/TechRepairWorkbench'
import RepairServiceCreate from './pages/RepairServiceCreate'
import RepairServiceComplete from './pages/RepairServiceComplete'
import RepairServiceDetail from './pages/RepairServiceDetail'
import InstrumentLossManage from './pages/InstrumentLossManage'
import InstrumentLossRegister from './pages/InstrumentLossRegister'
import InstrumentLossDetail from './pages/InstrumentLossDetail'
import TechDetail from './pages/TechDetail'
import TechList from './pages/TechList'
import RepairWorkflow from './pages/RepairWorkflow'
import RepairRequestDetail from './pages/RepairRequestDetail'
import ReceivingRepairScan from './pages/ReceivingRepairScan'
import RepairQuote from './pages/RepairQuote'
import RepairPaymentComplete from './pages/RepairPaymentComplete'
import RepairScan from './pages/RepairScan'
import OrderDetail from './pages/OrderDetail'
import ReturnSettlement from './pages/ReturnSettlement'
import MembershipCenter from './pages/MembershipCenter'
import MembershipHandbook from './pages/MembershipHandbook'
import TransitWorkbench from './pages/TransitWorkbench'
import TransitReceive from './pages/TransitReceive'
import TransitShip from './pages/TransitShip'
import Register from './pages/Register'

function ProtectedRoute({ children, requireAuth = true }) {
  const token = getToken()
  const location = navigation.getCurrentPath()
  // #3004（纠正 #2202）：不再因 id_verify_status 做全局 redirect——浏览路径完全放行，
  // 拦截只发生在下单/支付调用点（40310 → 可关闭对话框，见 #3005）。

  if (!requireAuth) {
    session.removeItem('guest_degradation')
    return children
  }

  if (!token && !publicRoutes.includes(location)) {
    if (session.getItem('guest_degradation')) {
      navigation.redirect('/')
      return null
    }
    session.setItem('post_auth_redirect', location)
    const config = getWXConfig()
    const redirectUri = encodeURIComponent(`${navigation.getOrigin()}/callback`)
    const authUrl = `${config.iamExternalUrl}/oauth/authorize?client_id=${config.iamClientId}&redirect_uri=${redirectUri}&response_type=code`
    navigation.redirect(authUrl)
    return null
  }

  // Block USER role from accessing /staff/* routes
  if (token && location.startsWith('/staff/')) {
    try {
      const payload = parseJWT(token)
      if (payload?.role === 'USER' && !payload?.oid && !payload?.tid) {
        navigation.redirect('/')
        return null
      }
    } catch {}
  }

  return children
}

// GuestRoute — for pages that must be reachable WITHOUT login (register).
// Logged-in users are redirected to home; guests see the children directly
// (no IAM OAuth redirect, unlike ProtectedRoute) (#1597).
function GuestRoute({ children }) {
  const token = getToken()
  if (token) {
    navigation.redirect('/')
    return null
  }
  return children
}

let oauthCallbackExecuted = false

function OAuthCallback() {
  const [loading] = useState(true)

  useEffect(() => {
    if (oauthCallbackExecuted) return
    oauthCallbackExecuted = true

    const params = navigation.getQueryParams()
    const code = params.code
    const error = params.error

    if (error) {
      console.error('OAuth error:', error)
      navigation.redirect('/')
      return
    }

    if (!code) {
      navigation.redirect('/')
      return
    }

    // Prevent re-exchanging the same code (persists across remounts)
    if (session.getItem('oauth_code') === code) {
      navigation.redirect('/')
      return
    }
    session.setItem('oauth_code', code)

    const exchangeCodeForToken = async () => {
      try {
        const result = await request('/auth/callback', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ code, client_type: 'wx' }),
        })

        const tokenData = result.data || result

        if (tokenData.access_token) {
          storeToken(tokenData.access_token, tokenData.expires_in || 3600, tokenData.refresh_token)

          if (tokenData.user_info) {
            storage.setJSON('user_info', tokenData.user_info)
          }

          cachePermissions(parseJWT(tokenData.access_token))

          const reason = session.getItem('login_reason')
          if (reason) {
            session.removeItem('login_reason')
            session.setItem('show_login_reason', reason)
          }

          let redirectTo = session.getItem('post_auth_redirect') || '/'
          session.removeItem('post_auth_redirect')
          navigation.redirect(redirectTo)
        } else {
          throw new Error('No access token in response')
        }
      } catch (err) {
        console.error('Token exchange failed:', err)
        navigation.redirect('/')
      }
    }

    exchangeCodeForToken()
  }, [])

  if (loading) {
    return (
      <div className="flex items-center justify-center h-screen">
        <div className="text-center">
          <div className="text-lg mb-2">正在完成登录...</div>
        </div>
      </div>
    )
  }

  return null
}

function App() {
  useEffect(() => {
    initializeApp()

    const reason = showLoginReason()
    if (reason) {
      message.info(reason)
    }
  }, [])

  return (
    <BrowserRouter>
      <Routes>
        <Route path="/callback" element={<OAuthCallback />} />
        <Route path="/" element={<ProtectedRoute requireAuth={false}><Home /></ProtectedRoute>} />
        {/* #3390: legacy path-parameter links fall back to the canonical query form (H5 route layer only). */}
        <Route path="/content/:key" element={<ProtectedRoute requireAuth={false}><PathParamRedirect to="/content" pathParam="key" queryParam="key" /></ProtectedRoute>} />
        <Route path="/content" element={<ProtectedRoute requireAuth={false}><ContentPage /></ProtectedRoute>} />
        <Route path="/setting" element={<ProtectedRoute requireAuth={false}><Setting /></ProtectedRoute>} />
        <Route path="/about" element={<ProtectedRoute requireAuth={false}><About /></ProtectedRoute>} />
        <Route path="/account-cancel" element={<ProtectedRoute><AccountCancel /></ProtectedRoute>} />
        <Route path="/instrument" element={<ProtectedRoute requireAuth={false}><Detail /></ProtectedRoute>} />
        <Route path="/search" element={<ProtectedRoute requireAuth={false}><Search /></ProtectedRoute>} />
        <Route path="/checkout" element={<ProtectedRoute requireAuth={false}><Checkout /></ProtectedRoute>} />
        <Route path="/checkout/:id" element={<ProtectedRoute><PathParamRedirect to="/checkout" pathParam="id" queryParam="id" /></ProtectedRoute>} />
        <Route path="/success" element={<Success />} />
        <Route path="/profile" element={<ProtectedRoute><Profile /></ProtectedRoute>} />
        <Route path="/profile/edit" element={<ProtectedRoute><EditProfile /></ProtectedRoute>} />
        <Route path="/face-verify" element={<ProtectedRoute><FaceVerify /></ProtectedRoute>} />
        <Route path="/account-select" element={<ProtectedRoute requireAuth={false}><AccountSelect /></ProtectedRoute>} />
        <Route path="/receive/:orderId" element={<ProtectedRoute><PathParamRedirect to="/receive" pathParam="orderId" queryParam="order_id" /></ProtectedRoute>} />
        <Route path="/receive" element={<ProtectedRoute><ReceiveConfirm /></ProtectedRoute>} />
        <Route path="/return/:orderId" element={<ProtectedRoute><PathParamRedirect to="/return" pathParam="orderId" queryParam="order_id" /></ProtectedRoute>} />
        <Route path="/return" element={<ProtectedRoute><ReturnConfirm /></ProtectedRoute>} />
        <Route path="/my-leases" element={<ProtectedRoute><MyLeases /></ProtectedRoute>} />
        <Route path="/invoice" element={<ProtectedRoute><Invoice /></ProtectedRoute>} />
        <Route path="/invoice-confirm" element={<ProtectedRoute><InvoiceConfirm /></ProtectedRoute>} />
        <Route path="/mall" element={<ProtectedRoute requireAuth={false}><Mall /></ProtectedRoute>} />
        <Route path="/messages" element={<ProtectedRoute><Messages /></ProtectedRoute>} />
        <Route path="/messages/:id" element={<ProtectedRoute><PathParamRedirect to="/message-detail" pathParam="id" queryParam="id" /></ProtectedRoute>} />
        <Route path="/message-detail" element={<ProtectedRoute><MessageDetail /></ProtectedRoute>} />
        <Route path="/payment-complete" element={<ProtectedRoute><PaymentComplete /></ProtectedRoute>} />
        <Route path="/payment" element={<ProtectedRoute><Payment /></ProtectedRoute>} />
        <Route path="/batch-payment" element={<ProtectedRoute><BatchPayment /></ProtectedRoute>} />
        <Route path="/credit-assessment" element={<ProtectedRoute><CreditAssessment /></ProtectedRoute>} />
        <Route path="/renewal/:orderId" element={<ProtectedRoute><Renewal /></ProtectedRoute>} />
<Route path="/staff/instrument/new" element={<ProtectedRoute><StaffInstrumentForm /></ProtectedRoute>} />
<Route path="/staff/instruments" element={<ProtectedRoute><StaffInstruments /></ProtectedRoute>} />
<Route path="/staff/instrument/:id" element={<ProtectedRoute><PathParamRedirect to="/staff/instrument" /></ProtectedRoute>} />
        <Route path="/staff/instrument" element={<ProtectedRoute><StaffInstrumentDetail /></ProtectedRoute>} />
        <Route path="/staff/receiving/:orderId" element={<ProtectedRoute><PathParamRedirect to="/staff/receive" pathParam="orderId" queryParam="order_id" /></ProtectedRoute>} />
        <Route path="/staff/receive" element={<ProtectedRoute><StaffReceiveConfirm /></ProtectedRoute>} />
        <Route path="/staff/deliver" element={<ProtectedRoute><StaffDeliverConfirm /></ProtectedRoute>} />
        <Route path="/staff/shipping" element={<ProtectedRoute><ShippingInterface /></ProtectedRoute>} />
        <Route path="/staff/receiving" element={<ProtectedRoute><ReceivingInterface /></ProtectedRoute>} />
        <Route path="/staff/orders" element={<ProtectedRoute><StaffOrders /></ProtectedRoute>} />
        <Route path="/staff/orders/:id" element={<ProtectedRoute><OrderDetail /></ProtectedRoute>} />
        <Route path="/my-repairs" element={<ProtectedRoute><MyRepairs /></ProtectedRoute>} />
        <Route path="/tech-repair-workbench" element={<ProtectedRoute><TechRepairWorkbench /></ProtectedRoute>} />
        <Route path="/repair-service-create" element={<ProtectedRoute><RepairServiceCreate /></ProtectedRoute>} />
        <Route path="/repair-service-complete" element={<ProtectedRoute><RepairServiceComplete /></ProtectedRoute>} />
        <Route path="/repair-service-detail" element={<ProtectedRoute><RepairServiceDetail /></ProtectedRoute>} />
        <Route path="/instrument-loss-manage" element={<ProtectedRoute><InstrumentLossManage /></ProtectedRoute>} />
        <Route path="/instrument-loss-register" element={<ProtectedRoute><InstrumentLossRegister /></ProtectedRoute>} />
        <Route path="/instrument-loss-detail" element={<ProtectedRoute><InstrumentLossDetail /></ProtectedRoute>} />
        <Route path="/tech-detail" element={<ProtectedRoute><TechDetail /></ProtectedRoute>} />
        <Route path="/tech-list" element={<ProtectedRoute><TechList /></ProtectedRoute>} />
        <Route path="/repair" element={<ProtectedRoute><RepairWorkflow /></ProtectedRoute>} />
        <Route path="/repair-request" element={<ProtectedRoute><RepairRequestDetail /></ProtectedRoute>} />
        <Route path="/repair-quote" element={<ProtectedRoute><RepairQuote /></ProtectedRoute>} />
        <Route path="/repair-payment-complete" element={<ProtectedRoute><RepairPaymentComplete /></ProtectedRoute>} />
        <Route path="/receiving-repair-scan" element={<ProtectedRoute><ReceivingRepairScan /></ProtectedRoute>} />
        <Route path="/staff/repair-scan" element={<ProtectedRoute><RepairScan /></ProtectedRoute>} />
        <Route path="/order/:id" element={<ProtectedRoute><OrderDetail /></ProtectedRoute>} />
        <Route path="/cart" element={<ProtectedRoute requireAuth={false}><Cart /></ProtectedRoute>} />
        <Route path="/register" element={<GuestRoute><Register /></GuestRoute>} />
        <Route path="/return-settlement/:orderId" element={<ProtectedRoute><PathParamRedirect to="/return-settlement" pathParam="orderId" queryParam="order_id" /></ProtectedRoute>} />
        <Route path="/return-settlement" element={<ProtectedRoute><ReturnSettlement /></ProtectedRoute>} />
        <Route path="/membership" element={<ProtectedRoute><MembershipCenter /></ProtectedRoute>} />
        <Route path="/membership-handbook" element={<ProtectedRoute><MembershipHandbook /></ProtectedRoute>} />
        <Route path="/transit-workbench" element={<ProtectedRoute><TransitWorkbench /></ProtectedRoute>} />
        <Route path="/transit-receive" element={<ProtectedRoute><TransitReceive /></ProtectedRoute>} />
        <Route path="/transit-ship" element={<ProtectedRoute><TransitShip /></ProtectedRoute>} />
      </Routes>
      {/* #2415：H5 全局对话框宿主（与 weapp app.tsx 对称） */}
      <DialogHost />
    </BrowserRouter>
  )
}

export default App
