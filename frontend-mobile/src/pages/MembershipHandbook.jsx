import { useState, useEffect } from 'react'
import { View, Text, ScrollView } from '@tarojs/components'
import { apiFetch } from '../services/api'
import { env, navigation } from '../platform'
import H5PageHeader from '../components/H5PageHeader'
import RichContent from '../components/RichContent'
import { t } from '../i18n'

// 会员规则与权益手册 — 独立页（#3780，H5 + weapp 共用唯一业务源）。
// 后台可编辑富文本（membership_handbook）优先；未配置或为空时回退静态文案。
const HANDBOOK_SECTIONS = [
  { title: '会员体系', body: '平台设初级 / 中级 / 高级三级会员，按跨商户累计消费金额自动升级，只升不降。' },
  { title: '升级门槛', body: '累计实付消费达到对应档位门槛即自动升级，当前档位门槛见「会员权益」展示。' },
  { title: '返现乐币', body: '每笔实付租单结算完成后，按当前档位返现比例赠送乐币；乐币按元计，可用于后续订单抵扣，具体抵扣上限以当期政策为准。' },
  { title: '乐币使用', body: '下单支付时可使用乐币抵扣租金（抵用比例以当期系统配置为准）；乐币无现金价值、不可转让。' },
  { title: '其他权益', body: '会员专属活动与权益更新，以平台公告及「会员权益」展示为准。' },
]

export default function MembershipHandbook() {
  const [handbookHtml, setHandbookHtml] = useState('')

  useEffect(() => {
    let cancelled = false
    const fetchHandbook = async () => {
      try {
        const res = await apiFetch(`${env.apiBaseUrl}/public/settings/membership_handbook`)
        const r = await res.json()
        if (!cancelled && r.code === 20000 && r.data?.value) setHandbookHtml(r.data.value)
      } catch {}
    }
    fetchHandbook()
    return () => { cancelled = true }
  }, [])

  return (
    <ScrollView
      data-testid="membership-handbook-scroll"
      scrollY
      style={{ backgroundColor: '#FDFBF7', overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      className="h-screen w-screen"
    >
      <H5PageHeader title={t('会员规则与权益手册')} onBack={() => navigation.safeBack('/membership')} />
      <View
        className="mx-4 mt-4 bg-white rounded-2xl shadow-sm p-4 mb-8"
        data-testid="membership-handbook-content"
      >
        {handbookHtml ? (
          <RichContent html={handbookHtml} />
        ) : (
          <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            {HANDBOOK_SECTIONS.map((s, i) => (
              <View key={i}>
                <Text className="text-xs font-bold text-zinc-700 block">{s.title}</Text>
                <Text className="text-xs text-zinc-500 block mt-1" style={{ lineHeight: '1.6' }}>{s.body}</Text>
              </View>
            ))}
          </View>
        )}
      </View>
    </ScrollView>
  )
}
