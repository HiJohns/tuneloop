// #3402: 会员费支付页「VIP 权益」提示卡（H5 / weapp 共用唯一实现）。
// 数值只来自服务端 balance 接口；接口失败或字段缺失时保留标题与静态权益行，
// 隐藏数值行（不显示硬编码 99 / 0.3），并用 console.warn 显式记录失败。
import { useEffect, useState } from 'react'
import { View, Text } from '@tarojs/components'
import { pointsApi } from '../services/api'
import { t } from '../i18n'
import {
  normalizeMembershipBenefits,
  formatGiftPoints,
  formatPayRatioPercent,
} from '../utils/membershipBenefits.mjs'

export default function MembershipBenefitsCard() {
  const [benefits, setBenefits] = useState({ giftPoints: null, payRatio: null })

  useEffect(() => {
    let cancelled = false
    ;(async () => {
      try {
        const payload = await pointsApi.balance()
        if (cancelled) return
        const next = normalizeMembershipBenefits(payload)
        if (next.giftPoints == null || next.payRatio == null) {
          console.warn('[membership-benefits] balance fetch failed', payload)
        }
        setBenefits(next)
      } catch (err) {
        if (cancelled) return
        console.warn('[membership-benefits] balance fetch failed', err)
        setBenefits({ giftPoints: null, payRatio: null })
      }
    })()
    return () => { cancelled = true }
  }, [])

  const { giftPoints, payRatio } = benefits
  const giftText = formatGiftPoints(giftPoints)
  const ratioPercent = formatPayRatioPercent(payRatio)

  return (
    <View style={{ backgroundColor: '#fef9ec', margin: 16, borderRadius: 16, padding: 16 }}>
      <Text style={{ fontSize: 13, fontWeight: '700', color: '#92400e', marginBottom: 8 }}>
        {t('成为 VIP 会员后，你将获得以下权益：')}
      </Text>
      <View style={{ marginBottom: 4 }}>
        <Text style={{ fontSize: 12, color: '#92400e', lineHeight: '18px' }}>
          {t('· 解锁全部乐器租赁服务')}
        </Text>
      </View>
      <View>
        {giftText !== '' && (
          <Text style={{ fontSize: 12, color: '#92400e', lineHeight: '18px' }}>
            {t('· 获赠 {points} 赠点，可用于抵扣租金', { points: giftText })}
          </Text>
        )}
        {ratioPercent !== '' && (
          <Text style={{ fontSize: 11, color: '#a16207', lineHeight: '16px', paddingLeft: 12 }}>
            {t('（每次最多抵扣租金的')} {ratioPercent}%
          </Text>
        )}
      </View>
    </View>
  )
}
