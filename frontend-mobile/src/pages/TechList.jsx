import { useState, useEffect } from 'react'
import { useNavigate } from 'react-router-dom'
import { photoSrc } from '../utils/media'
import Taro from '@tarojs/taro'
import { View, Text, Image, ScrollView, Button } from '@tarojs/components'
import { apiFetch, getToken } from '../services/api'
import { dialog, env, toWeappRoute } from '../platform'
import { isStaffRole } from '../utils/role'
import { summarizePlainText } from '../utils/content'
import BottomNav from '../components/BottomNav'
import BottomNavWeapp from '../components-weapp/BottomNav'
import H5PageHeader from '../components/H5PageHeader'

// #1976 T2 维修 Tab 首屏 = 师傅列表（样式参照乐器列表）
// 右上角『我的维修』→ /my-repairs?tab=service（顾客的维修服务单）
// #2050 角色互斥：本页仅顾客可见（员工进入则跳 /my-repairs）；已移除「维修工单」入口（内部维修工单仅员工）

// #3227 列表卡片：右栏 craft 固定 3 行槽位；简介按句截断至 4 行（56 字留边）。
const TECH_CRAFT_SLOTS = 3
const TECH_BIO_MAX_CHARS = 56

function parseExperience(v) {
  if (!v) return []
  if (Array.isArray(v)) return v
  try { return JSON.parse(v) } catch { return [] }
}

export default function TechList() {
  const navigate = useNavigate()
  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return Taro.navigateBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    return Taro.navigateTo({ url: route.url })
  }
  // #2050 角色互斥：员工不得进入维修服务（师傅列表）→ 引导回内部维修工单
  const isStaff = isStaffRole()
  const [techs, setTechs] = useState([])
  const [activeCount, setActiveCount] = useState(0)
  const [loading, setLoading] = useState(true)
  const baseUrl = env.apiBaseUrl

  useEffect(() => {
    if (isStaff) { nav('/my-repairs'); return }
    const load = async () => {
      try {
        const res = await apiFetch(`${baseUrl}/common/repair-technicians`)
        const r = await res.json()
        if (r.code === 20000) setTechs(r.data?.list || [])
      } catch (e) {
        dialog.alert('加载维修师失败，请稍后重试')
      }
      // 『我的维修』活跃会话计数（未登录/非师傅 → 0 → 置灰）
      if (getToken()) {
        try {
          const cRes = await apiFetch(`${baseUrl}/common/repair-technicians/active-session-count`)
          const c = await cRes.json()
          if (c.code === 20000) setActiveCount(c.data?.count || 0)
        } catch { /* 忽略：保持置灰 */ }
      }
      setLoading(false)
    }
    load()
  }, [])

  if (isStaff) return null

  const myRepairsAction = (
    <View
      data-testid="tech-my-repairs-entry"
      onClick={() => nav('/my-repairs')}
      style={{
        display: 'flex', alignItems: 'center', gap: 4, padding: '6px 12px', borderRadius: 16,
        backgroundColor: '#915F38',
      }}
    >
      <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#FFFFFF' }}>我的维修</Text>
      {activeCount > 0 && (
        <Text style={{ fontSize: 12, fontWeight: 'bold', color: '#FFFFFF' }}>{activeCount}</Text>
      )}
    </View>
  )

  return (
    <View style={{ backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', height: '100vh' }}>
      <H5PageHeader title="维修" right={myRepairsAction} />
      {env.isMiniProgram && (
        <View
          data-testid="tech-weapp-actions"
          style={{
            backgroundColor: '#FFFFFF',
            padding: '8px 16px',
            borderBottom: '1px solid #F4F4F5',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'flex-end',
            flexShrink: 0,
          }}
        >
          {myRepairsAction}
        </View>
      )}

      <ScrollView data-testid="tech-list-scroll" scrollY
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
        <View style={{ padding: '12px 16px 96px', boxSizing: 'border-box' }}>
          {loading ? (
            <Text style={{ fontSize: 13, color: '#A1A1AA' }}>加载中...</Text>
          ) : techs.length === 0 ? (
            <Text style={{ fontSize: 13, color: '#A1A1AA' }}>暂无维修师</Text>
          ) : techs.map(t => {
            // #3227 固定 3 行 craft 槽位：数据条数不足时留空槽，卡片高度不得塌陷
            const exp = parseExperience(t.experience).slice(0, TECH_CRAFT_SLOTS)
            const craftLines = Array.from({ length: TECH_CRAFT_SLOTS }, (_, i) => (
              exp[i] ? `${exp[i].craft} ${exp[i].years} 年` : ''
            ))
            // #3227 bio 为富文本 → 按句截断纯文本（helper 在 utils/content.js）
            const bioText = summarizePlainText(t.bio, TECH_BIO_MAX_CHARS)
            const avatar = t.avatar_thumb || t.avatar // #2049 列表用缩略图，无则回退原图
            return (
              <View
                key={t.technician_id}
                data-testid="tech-card"
                style={{
                  display: 'flex', flexDirection: 'column', gap: 16,
                  backgroundColor: '#FFFFFF', borderRadius: 12, padding: 16, marginBottom: 10,
                }}
              >
                {/* 上层两栏定高 140（108 头像 + 10 间距 + 22 姓名行）：右栏数据不得撑高卡片 */}
                <View style={{ display: 'flex', gap: 16, height: 140 }}>
                  {/* 左：108px 圆形头像 + 姓名 */}
                  <View style={{ width: 116, flex: '0 0 116px', display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 10 }}>
                    {avatar ? (
                      <Image
                        data-testid="tech-avatar-img"
                        src={photoSrc(avatar)}
                        mode="aspectFill"
                        style={{ width: 108, height: 108, borderRadius: 54 }}
                      />
                    ) : (
                      <View
                        data-testid="tech-avatar-placeholder"
                        style={{ width: 108, height: 108, borderRadius: 54, backgroundColor: '#F4F4F5', border: '1px solid #D4D4D8', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
                      >
                        <Text style={{ fontSize: 36, fontWeight: 'bold', color: '#915F38' }}>师</Text>
                      </View>
                    )}
                    <Text style={{ fontSize: 17, fontWeight: 'bold', color: '#18181B', textAlign: 'center', lineHeight: '22px', maxWidth: 116, wordBreak: 'break-all' }}>
                      {t.name || '维修师'}
                    </Text>
                  </View>
                  {/* 右：3 行 craft 固定槽位 + 简介（最多 4 行） */}
                  <View style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}>
                    {craftLines.map((line, i) => (line ? (
                      <Text
                        key={`craft-${i}`}
                        data-testid="tech-craft-slot"
                        style={{ height: 20, lineHeight: '20px', fontSize: 12, color: '#71717A', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}
                      >{line}</Text>
                    ) : (
                      <View key={`craft-${i}`} data-testid="tech-craft-slot-empty" style={{ height: 20 }} />
                    )))}
                    {bioText ? (
                      <Text
                        data-testid="tech-bio"
                        style={{ marginTop: 4, maxHeight: 72, fontSize: 11, lineHeight: '18px', color: '#A1A1AA', overflow: 'hidden', display: '-webkit-box', WebkitLineClamp: 4, WebkitBoxOrient: 'vertical' }}
                      >{bioText}</Text>
                    ) : null}
                  </View>
                </View>
                {/* 唯一可点入口：底部通栏按钮；整卡不可点（#3227 规格 #1 / #6） */}
                <Button
                  data-testid="tech-detail-cta"
                  onClick={() => nav(`/tech-detail?technician_id=${t.technician_id}`)}
                  style={{
                    width: '100%', margin: 0, padding: 0, height: 48, lineHeight: '48px', borderRadius: 12,
                    border: 'none', outline: 'none', backgroundColor: '#915F38',
                    display: 'flex', alignItems: 'center', justifyContent: 'center',
                  }}
                >
                  <Text style={{ color: '#FFFFFF', fontSize: 16, fontWeight: 'bold', letterSpacing: '0.5px' }}>维修师详情</Text>
                </Button>
              </View>
            )
          })}
        </View>
      </ScrollView>

      {env.isMiniProgram ? (
        <BottomNavWeapp active="service" />
      ) : (
        <BottomNav active="service" navigate={navigate} />
      )}
    </View>
  )
}
