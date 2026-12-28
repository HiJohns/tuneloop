import { useState, useEffect } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, ScrollView, Button, Image, Canvas } from '@tarojs/components'
import { apiFetch } from '../services/api'
import { env, dialog, navigation, toWeappRoute } from '../platform'
import H5PageHeader from '../components/H5PageHeader'
import { useNavigate } from 'react-router-dom'
import QRCode from 'qrcode'
import '../utils/text-encoder'
import { t } from '../i18n'

export default function MembershipCenter() {
  const [user, setUser] = useState(null)
  const [loading, setLoading] = useState(true)
  const [qrDataUrl, setQrDataUrl] = useState('')
  const [qrSrc, setQrSrc] = useState('')
  const [showQR, setShowQR] = useState(false)
  const [refCode, setRefCode] = useState('')
  const [benefits, setBenefits] = useState([])
  const navigate = useNavigate()
  // Cross-end navigation (issue-1673): weapp has no react-router short paths;
  // central toWeappRoute maps H5 paths → /pages-weapp/... page urls.
  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return Taro.navigateBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert(t("该功能请在 H5 端使用")); return }
    if (route.type === 'switchTab') return Taro.switchTab({ url: route.url })
    return Taro.navigateTo({ url: route.url })
  }
  const baseUrl = env.apiBaseUrl

  const handleGetPromo = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/users/me/promo-qrcode`)
      const result = await resp.json()
      console.log('[QR DEBUG] API status:', resp.status, 'code:', result.code)
      console.log('[QR DEBUG] wxacode_base64:', result.data?.wxacode_base64 ? `LEN=${result.data.wxacode_base64.length}` : 'NIL')
      console.log('[QR DEBUG] h5_url:', result.data?.h5_url)
      if (result.code === 20000) {
        setRefCode(result.data.ref_code)
        const h5Url = result.data.h5_url
        if (result.data.wxacode_base64) {
          console.log('[QR DEBUG] using wxacode image')
          setQrSrc('data:image/png;base64,' + result.data.wxacode_base64)
          setShowQR(true)
        } else {
          if (env.isMiniProgram) {
            console.log('[QR DEBUG] fallback to canvas, URL=', h5Url)
            generateQRCanvas(h5Url)
          } else {
            QRCode.toString(h5Url, { type: 'svg', width: 256 }, (err, svg) => {
              if (err) { dialog.toast(t("二维码生成失败")); return }
              setQrDataUrl('data:image/svg+xml,' + encodeURIComponent(svg))
              setShowQR(true)
            })
          }
        }
      }
    } catch (err) {
      console.log('[QR DEBUG] API exception:', err.message || err)
      dialog.toast(t("获取推广二维码失败"))
    }
  }

  // Function declaration (hoisted): the fetchUser effect above references
  // this during its callback body — a const arrow here trips
  // no-use-before-define even though runtime order is safe.
  function generateQRCanvas(url) {
    Taro.nextTick(() => {
    console.log('[QR DEBUG] generateQRCanvas called, url=', url)
    const query = Taro.createSelectorQuery()
    query.select('#qrCanvas').fields({ node: true, size: true }).exec((res) => {
      console.log('[QR DEBUG] canvas query result:', JSON.stringify(res))
      if (!res || !res[0] || !res[0].node) {
        console.log('[QR DEBUG] canvas not found, res=', res)
        dialog.toast(t("二维码生成失败"))
        return
      }
      const canvas = res[0].node
      console.log('[QR DEBUG] canvas found, generating QR...')
      const ctx = canvas.getContext('2d')
      canvas.width = 256
      canvas.height = 256
      QRCode.toCanvas(canvas, url, { width: 256, margin: 1 }, (err) => {
        if (err) { console.log('[QR DEBUG] QRCode.toCanvas error:', err); dialog.toast(t("二维码生成失败")); return }
        console.log('[QR DEBUG] QRCode.toCanvas ok, exporting temp file...')
        Taro.canvasToTempFilePath({
          canvas,
          success: (r) => { console.log('[QR DEBUG] canvasToTempFilePath ok, path=', r.tempFilePath); setQrSrc(r.tempFilePath); setShowQR(true) },
          fail: (e) => { console.log('[QR DEBUG] canvasToTempFilePath fail:', JSON.stringify(e)); dialog.toast(t("二维码生成失败")) },
        })
      })
    })
    })
  }

  const fetchUser = async () => {
    try {
      const resp = await apiFetch(`${baseUrl}/users/me`)
      const result = await resp.json()
      if (result.code === 20000) {
        setUser(result.data)
      }
    } catch {}
    setLoading(false)
  }

  useEffect(() => { fetchUser() }, [])

  // Benefits follow the current membership level (#1830)
  useEffect(() => {
    if (!user?.membership_level_id) { setBenefits([]); return }
    let cancelled = false
    ;(async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/membership/benefits?level_id=${user.membership_level_id}`)
        const result = await resp.json()
        if (result.code === 20000 && !cancelled) setBenefits(result.data?.list || [])
      } catch { /* benefits are optional UI; keep card hidden on failure */ }
    })()
    return () => { cancelled = true }
  }, [user?.membership_level_id])

  return (
    <>
    <ScrollView data-testid="membership-scroll" scrollY style={{ backgroundColor: "#FDFBF7", overflowY: 'auto', WebkitOverflowScrolling: 'touch' }} className="h-screen w-screen">
      <H5PageHeader title={t("会员中心")} onBack={() => navigation.safeBack('/profile')} />

      {/* Membership level card */}
      <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-6">
        <View className="items-center">
          <Text className="text-2xl font-bold text-amber-700">
            {user?.membership_level_name || '普通会员'}
          </Text>
        </View>
        <View className="w-full mt-3 pt-3 border-t border-zinc-100">
          <Text className="block text-center text-xs text-amber-700 leading-relaxed">
            {t('请详细阅读页面下方会员规则与权益手册')}
          </Text>
        </View>
      </View>

      {/* Membership benefits card — follows current level (#1830) */}
      {benefits.length > 0 && (
        <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4">
          <View className="flex items-center justify-between mb-3">
            <Text className="text-sm font-bold text-zinc-800">{t("会员权益")}</Text>
            <Text className="text-xs font-bold text-amber-700">{user?.membership_level_name || ''}</Text>
          </View>
          <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            {benefits.map(b => (
              <View key={b.id}>
                <Text className="text-sm font-bold text-zinc-800 block">{b.title}</Text>
                {b.description && <Text className="text-xs text-zinc-500 block mt-1">{b.description}</Text>}
              </View>
            ))}
          </View>
        </View>
      )}

      {/* Stats cards */}
      <View className="mx-4 mt-4">
        <View className="bg-white rounded-2xl shadow-sm p-4">
          <View className="flex justify-between items-center py-3 border-b border-zinc-50">
            <Text className="text-sm text-zinc-500">{t("消费总额")}</Text>
            <Text className="text-base font-bold text-zinc-800">
              ¥{user?.total_spending ? (Number(user.total_spending) / 100).toLocaleString() : '0'}
            </Text>
          </View>
          <View className="flex justify-between items-center py-3">
            <Text className="text-sm text-zinc-500">{t("乐币")}</Text>
            <Text className="text-base font-bold text-zinc-800">
              {user?.promo_points ? Number((Number(user.promo_points) / 100).toFixed(1)).toLocaleString() : '0'}
            </Text>
          </View>
          </View>
        </View>



        {/* 历史记录（#2053 裁定：顾客历史在会员中心查看） */}
      <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4">
        <Text className="text-sm font-bold text-zinc-800 mb-2">{t("历史记录")}</Text>
        <View className="flex justify-between items-center py-3 border-b border-zinc-50" onClick={() => nav('/my-leases?status=completed')}>
          <Text className="text-sm text-zinc-600">{t("租赁历史")}</Text>
          <Text className="text-sm text-zinc-300">❯</Text>
        </View>
        <View className="flex justify-between items-center py-3" onClick={() => nav('/my-repairs?tab=service')}>
          <Text className="text-sm text-zinc-600">{t("维修历史")}</Text>
          <Text className="text-sm text-zinc-300">❯</Text>
        </View>
      </View>

      {/* Promo QR code */}
      <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4">
        <View className="items-center">
          <Button onClick={handleGetPromo}
            style={{ backgroundColor: '#000', color: '#fff', borderRadius: 999, padding: '10px 24px', fontSize: 14, fontWeight: '700', border: 'none' }}>
            {t("获取推广二维码")}
          </Button>
          <Text className="text-xs text-zinc-400 mt-2">{t("邀请好友注册，赚取奖励乐币")}</Text>
        </View>
      </View>

      {/* Off-screen canvas for QR code rendering — must exist before showQR */}
      {env.isMiniProgram && <Canvas type="2d" id="qrCanvas" style="width:256px;height:256px;position:fixed;left:-999px;top:-999px" />}

      {/* QR Code Modal */}
      {showQR && (
        <View className="fixed inset-0 z-50 flex items-center justify-center" style={{ backgroundColor: 'rgba(0,0,0,0.5)' }} onClick={() => setShowQR(false)}>
          <View className="bg-white rounded-2xl p-6 mx-8 flex-col" style={{ display: 'flex', flexDirection: 'column' }} onClick={e => e.stopPropagation()}>
            <Text className="text-sm font-bold text-center mb-4">{t("推广二维码")}</Text>
            <View style={{ alignItems: 'center' }}>
              {env.isMiniProgram ? (qrSrc && <Image src={qrSrc} className="w-48 h-48" mode="aspectFit" />) : (qrDataUrl && <Image src={qrDataUrl} className="w-48 h-48" mode="aspectFit" />)}
            </View>
            <Text className="text-xs text-zinc-400 text-center mt-2">{t("好友扫码注册，你获得奖励")}</Text>
            <Button onClick={() => setShowQR(false)} className="mt-4 py-2 bg-zinc-100 rounded-xl font-bold text-sm text-zinc-600 w-full">
              {t("关闭")}
            </Button>
          </View>
        </View>
      )}

      {/* 危险操作（#3612）：我的 → 会员中心 → 注销账号（独立页二次确认）。
          位于推广二维码卡之后、会员手册入口卡之前，保持 #3377「最后可交互控件 = 手册入口」。 */}
      <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-entry-danger">
        <View
          className="flex justify-between items-center py-3.5"
          data-testid="account-cancel-entry"
          onClick={() => nav('/account-cancel')}
        >
          <View className="flex items-center gap-2">
            <Text className="text-lg">⚠️</Text>
            <Text className="text-base font-bold" style={{ color: '#ef4444' }}>注销账号</Text>
          </View>
          <Text className="text-sm text-zinc-300">❯</Text>
        </View>
      </View>

      {/* 会员规则与权益手册入口卡（#3780：独立页，H5 /membership-handbook；weapp /pages-weapp/membership-handbook/index） */}
      <View className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4 mb-8" data-testid="membership-handbook-entry">
        <View
          className="flex items-center justify-between"
          data-testid="membership-handbook-entry-row"
          onClick={() => nav('/membership-handbook')}
        >
          <Text className="text-sm font-bold text-zinc-800">{t("会员规则与权益手册")}</Text>
          <Text className="text-sm text-zinc-300">❯</Text>
        </View>
      </View>

      {loading && (
        <View className="flex-1 items-center justify-center mt-20">
          <Text className="text-zinc-400">{t("加载中...")}</Text>
        </View>
      )}
    </ScrollView>
    </>
  )
}
