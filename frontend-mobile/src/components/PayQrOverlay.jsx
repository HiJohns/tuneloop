import { useEffect, useState } from 'react'
import { View, Text, Image, Button } from '@tarojs/components'
import QRCode from 'qrcode'

import { apiFetch } from '../services/api'
import { env } from '../platform'
import { t } from '../i18n'
import { formatCents } from '../utils/money'

// #2185/#3880: H5 Native 扫码支付浮层（从 Payment.jsx 抽取为共享组件）——
// code_url 生成二维码 + 轮询 /pay/query 判定成功；批量支付页与支付页共用。
export default function PayQrOverlay({ pay, onClose, onPaid }) {
  const [img, setImg] = useState('')
  useEffect(() => {
    let cancelled = false
    QRCode.toDataURL(pay.code_url, { width: 220, margin: 1 }, (err, url) => {
      if (!cancelled && !err) setImg(url)
    })
    return () => { cancelled = true }
  }, [pay.code_url])

  useEffect(() => {
    let stopped = false
    let timer = null
    const tick = async () => {
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/pay/query`, {
          method: 'POST',
          body: JSON.stringify({ out_trade_no: pay.out_trade_no }),
        })
        const r = await resp.json()
        if (!stopped && r.code === 20000 && r.data?.paid) {
          stopped = true
          if (timer) clearInterval(timer)
          onPaid()
        }
      } catch { /* 查单失败静默，交由下一次轮询或取消 */ }
    }
    timer = setInterval(tick, 3000)
    tick()
    return () => { stopped = true; if (timer) clearInterval(timer) }
  }, [pay.out_trade_no])

  return (
    <View
      data-testid="pay-qr-overlay"
      style={{ position: 'fixed', inset: 0, zIndex: 50, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: 'rgba(0,0,0,0.5)' }}
    >
      <View style={{ backgroundColor: '#fff', borderRadius: 16, padding: 24, display: 'flex', flexDirection: 'column', alignItems: 'center', width: 300 }}>
        <Text style={{ fontSize: 16, fontWeight: 700, color: '#000', marginBottom: 4 }}>{t("微信扫码支付")}</Text>
        <Text style={{ fontSize: 14, color: '#71717a', marginBottom: 12 }}>{`¥${formatCents(Number(pay.amount))}`}</Text>
        {img ? (
          <Image
            data-testid="pay-qr-image"
            src={img}
            alt={t("支付二维码")}
            style={{ width: 220, height: 220 }}
          />
        ) : (
          <View style={{ width: 220, height: 220, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ fontSize: 14, color: '#a1a1aa' }}>{t("生成中...")}</Text>
          </View>
        )}
        <Text style={{ fontSize: 12, color: '#a1a1aa', marginTop: 12, textAlign: 'center' }}>{t("请用微信「扫一扫」；同一手机可长按二维码识别")}</Text>
        <Button
          data-testid="pay-qr-cancel"
          onClick={onClose}
          style={{ marginTop: 16, fontSize: 14, color: '#71717a', background: 'none', border: 'none', lineHeight: '20px', padding: 0, height: 'auto', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          <Text style={{ fontSize: 14, color: '#71717a' }}>{t("取消支付")}</Text>
        </Button>
      </View>
    </View>
  )
}
