import { useState, useEffect, useCallback } from 'react'
import { useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { notificationApi, apiFetch } from '../services/api'
import { dialog, env, eventBus, useDidShow } from '../platform'
import { formatBeijingDateTimeShort } from '../utils/format'
import { Bell } from 'lucide-react'
import H5PageHeader from '../components/H5PageHeader'
import { View, Text, ScrollView } from '@tarojs/components'
const typeConfig = {
  damage: { bgColor: '#fee2e2', textColor: '#dc2626', label: '定损通知' },
  appeal: { bgColor: '#ffedd5', textColor: '#ea580c', label: '申诉通知' },
  refund: { bgColor: '#dcfce7', textColor: '#16a34a', label: '退款通知' },
  payment: { bgColor: '#dbeafe', textColor: '#2563eb', label: '支付通知' },
  order: { bgColor: '#f4f4f5', textColor: '#52525b', label: '系统通知' },
  invoice: { bgColor: '#f3e8ff', textColor: '#9333ea', label: '发票通知' },
  repair: { bgColor: '#fef3c7', textColor: '#d97706', label: '维修通知' }, // #2090
  staff_invite: { bgColor: '#eef2ff', textColor: '#4338ca', label: '加入邀请' },
}

// #3824: message views — current login context (default) vs all own messages.
const VIEW_SCOPE_CURRENT = 'current'
const VIEW_SCOPE_ALL = 'all'
const GROUP_OPTIONS = [
  { key: 'all', label: '全部' },
  { key: 'customer', label: '顾客' },
  { key: 'org', label: '组织' },
  { key: 'legacy', label: '历史' },
]

export default function Messages() {
  const navigate = useNavigate()
  const [notifications, setNotifications] = useState([])
  const [loading, setLoading] = useState(true)
  const [inviteBusy, setInviteBusy] = useState('') // #2052
  const [scope, setScope] = useState(VIEW_SCOPE_CURRENT)
  const [group, setGroup] = useState('all')
  const [currentUnread, setCurrentUnread] = useState(0)
  const [allUnread, setAllUnread] = useState(0)

  const fetchNotifications = useCallback(async (nextScope = scope, nextGroup = group) => {
    setLoading(true)
    try {
      const params = nextScope === VIEW_SCOPE_ALL
        ? { scope: VIEW_SCOPE_ALL, ...(nextGroup && nextGroup !== 'all' ? { group: nextGroup } : {}) }
        : { scope: VIEW_SCOPE_CURRENT }
      const resp = await notificationApi.list(params)
      // #1807: api.js request → processApiResponse 已将 {code,data:{list}} 解包为
      // 数组返回（data.data.list 分支）——resp 本身就是数组；res?.data?.list
      // 会得到 undefined → 空列表（此前误改导致消息页「暂无消息」）。
      setNotifications(Array.isArray(resp) ? resp : [])
    } catch (err) {
      console.error('Failed to fetch notifications:', err)
      setNotifications([])
    }
    setLoading(false)
  }, [scope, group])

  const fetchUnreadCounts = useCallback(async () => {
    try {
      const [currentResp, allResp] = await Promise.all([
        notificationApi.unreadCount({ scope: VIEW_SCOPE_CURRENT }),
        notificationApi.unreadCount({ scope: VIEW_SCOPE_ALL }),
      ])
      setCurrentUnread(currentResp?.data?.count ?? 0)
      setAllUnread(allResp?.data?.count ?? 0)
    } catch (err) {
      console.error('Failed to fetch unread counts:', err)
    }
  }, [])

  useEffect(() => {
    fetchUnreadCounts()
    fetchNotifications(VIEW_SCOPE_CURRENT, 'all')
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // #1807: weapp 从详情页返回（navigateBack）时列表不重新挂载——
  // useDidShow 在页面每次显示时刷新，打开详情后返回未读标记才消失。
  useDidShow(() => {
    if (env.isMiniProgram) {
      fetchUnreadCounts()
      fetchNotifications()
    }
  })

  const switchScope = (nextScope) => {
    setScope(nextScope)
    const nextGroup = nextScope === VIEW_SCOPE_ALL ? group : 'all'
    if (nextScope !== VIEW_SCOPE_ALL) setGroup('all')
    fetchNotifications(nextScope, nextGroup)
    fetchUnreadCounts()
  }

  const switchGroup = (nextGroup) => {
    setGroup(nextGroup)
    fetchNotifications(VIEW_SCOPE_ALL, nextGroup)
  }

  const markRead = async (id) => {
    try {
      await notificationApi.markRead(id)
      setNotifications(prev => prev.map(n => n.id === id ? { ...n, status: 'read' } : n))
      eventBus.emit('unreadSync') // #2135：通知个人中心等订阅方刷新未读数
      fetchUnreadCounts()
    } catch (err) {
      console.error('Failed to mark read:', err)
    }
  }

  const markAllRead = async () => {
    try {
      const params = scope === VIEW_SCOPE_ALL
        ? { scope: VIEW_SCOPE_ALL, ...(group && group !== 'all' ? { group } : {}) }
        : { scope: VIEW_SCOPE_CURRENT }
      await notificationApi.markAllRead(params)
      setNotifications(prev => prev.map(n => ({ ...n, status: 'read' })))
      eventBus.emit('unreadSync') // #2135：立即同步个人中心未读角标
      fetchUnreadCounts()
      dialog.toast('已全部标记为已读')
    } catch (err) {
      console.error('Failed to mark all read:', err)
    }
  }

  // #2052: 接受/拒绝加入邀请（notif.ref_id = 邀请 id）
  const respondInvite = async (notif, action) => {
    if (inviteBusy) return
    setInviteBusy(notif.id)
    try {
      const resp = await apiFetch(`${env.apiBaseUrl}/user/invitations/${notif.ref_id}/${action}`, { method: 'POST' })
      const result = await resp.json()
      if (result.code === 20000) {
        markRead(notif.id)
        dialog.toast(action === 'accept' ? '已接受邀请，已加入该网点' : '已拒绝邀请')
      } else {
        dialog.alert(result.message || '操作失败')
      }
    } catch (e) {
      dialog.alert(e?.message || '网络错误')
    }
    setInviteBusy('')
  }

  const handleClick = (notif) => {
    // #2052: 加入邀请由卡片内「接受/拒绝」按钮处理，点击卡片本身不跳转
    if (notif.type === 'staff_invite') return
    // #2102：缺 id 的通知不跳详情（防 404 详情页灰屏）
    if (!notif.id) return
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: `/pages-weapp/message-detail/index?id=${notif.id}` })
    } else {
      navigate(`/message-detail?id=${notif.id}`)
    }
  }

  const unreadInList = notifications.filter(n => n.status === 'unread').length
  const unreadForView = scope === VIEW_SCOPE_CURRENT ? currentUnread : allUnread

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen pb-20">
      <H5PageHeader
        title="消息"
        onBack={() => navigate(-1)}
        right={(unreadForView > 0 || unreadInList > 0) ? (
          <Text data-testid="messages-mark-all-read" className="text-sm text-brand-primary cursor-pointer" onClick={markAllRead}>全部已读</Text>
        ) : null}
      />
      <View style={{ padding: '12px 16px 0', display: 'flex', alignItems: 'center', gap: 12 }}>
        <View data-testid="messages-tab-current" onClick={() => switchScope(VIEW_SCOPE_CURRENT)}
          style={{ padding: '6px 12px', borderRadius: 16, backgroundColor: scope === VIEW_SCOPE_CURRENT ? '#915F38' : '#F4F4F5' }}>
          <Text style={{ fontSize: 13, fontWeight: '700', color: scope === VIEW_SCOPE_CURRENT ? '#fff' : '#52525b' }}>
            {`当前身份${currentUnread > 0 ? ` (${currentUnread})` : ''}`}
          </Text>
        </View>
        <View data-testid="messages-tab-all" onClick={() => switchScope(VIEW_SCOPE_ALL)}
          style={{ padding: '6px 12px', borderRadius: 16, backgroundColor: scope === VIEW_SCOPE_ALL ? '#915F38' : '#F4F4F5' }}>
          <Text style={{ fontSize: 13, fontWeight: '700', color: scope === VIEW_SCOPE_ALL ? '#fff' : '#52525b' }}>
            {`全部消息${allUnread > 0 ? ` (${allUnread})` : ''}`}
          </Text>
        </View>
      </View>
      {scope === VIEW_SCOPE_ALL && (
        <View style={{ padding: '10px 16px 0', display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
          {GROUP_OPTIONS.map(opt => (
            <View key={opt.key} data-testid={`messages-group-${opt.key}`} onClick={() => switchGroup(opt.key)}
              style={{ padding: '4px 10px', borderRadius: 12, backgroundColor: group === opt.key ? '#FDF4E7' : '#fff', border: '1px solid #F4F4F5' }}>
              <Text style={{ fontSize: 12, color: group === opt.key ? '#915F38' : '#71717a', fontWeight: group === opt.key ? '700' : '400' }}>{opt.label}</Text>
            </View>
          ))}
        </View>
      )}
      {env.isMiniProgram && (unreadForView > 0 || unreadInList > 0) && (
        <View style={{ padding: '12px 16px 0', display: 'flex', justifyContent: 'flex-end' }}>
          <Text style={{ fontSize: 14, color: '#915F38', cursor: 'pointer' }} onClick={markAllRead}>全部已读</Text>
        </View>
      )}

      <ScrollView style={{ flex: 1 }}>
        <View style={{ padding: 16, boxSizing: 'border-box' }}>
        {loading ? (
          <Text style={{ textAlign: 'center', padding: '32px 0', color: '#71717a', display: 'block' }}>加载中...</Text>
        ) : notifications.length === 0 ? (
          <View style={{ textAlign: 'center', padding: '64px 0' }}>
            <Bell size={48} style={{ color: '#d1d5db', margin: '0 auto 16px' }} />
            <Text style={{ color: '#71717a' }}>暂无消息</Text>
          </View>
        ) : (
          <View>
            {unreadInList > 0 && (
              <Text style={{ fontSize: 14, color: '#71717a', marginBottom: 8 }}>{unreadInList} 条未读</Text>
            )}
            <View>
              {notifications.map(notif => {
                const type = typeConfig[notif.type] || typeConfig.order
                return (
                  <View
                    key={notif.id}
                    style={{ backgroundColor: '#fff', borderRadius: 12, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)', marginBottom: 12, maxWidth: 600, marginLeft: 'auto', marginRight: 'auto', boxSizing: 'border-box', overflow: 'hidden',
                      borderLeft: notif.status === 'unread' ? '4px solid #915F38' : 'none' }}
                    onClick={() => handleClick(notif)}
                  >
                    <View style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: 4 }}>
                      <View style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                        <Text style={{ fontSize: 12, paddingHorizontal: 8, paddingVertical: 2, borderRadius: 4, backgroundColor: type.bgColor || '#f4f4f5', color: type.textColor || '#71717a' }}>
                          {type.label}
                        </Text>
                        {notif.source_name && (
                          <Text data-testid={`message-source-${notif.id}`} style={{ fontSize: 11, paddingHorizontal: 6, paddingVertical: 2, borderRadius: 4, backgroundColor: '#F4F4F5', color: '#52525b' }}>
                            {notif.source_name}
                          </Text>
                        )}
                      </View>
                      {notif.status === 'unread' && (
                        <View style={{ width: 8, height: 8, borderRadius: 4, backgroundColor: '#915F38' }} />
                      )}
                    </View>
                    <Text style={{ fontWeight: '500', fontSize: 14, marginTop: 4 }}>{notif.title}</Text>
                    <Text style={{ color: '#71717a', fontSize: 14, marginTop: 4, overflow: 'hidden', textOverflow: 'ellipsis', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical' }}>{notif.content}</Text>
                    <Text style={{ color: '#a1a1aa', fontSize: 12, marginTop: 8 }}>{formatBeijingDateTimeShort(notif.created_at)}</Text>
                    {notif.type === 'staff_invite' && (
                      <View style={{ display: 'flex', flexDirection: 'row', gap: 8, marginTop: 10 }}>
                        <View onClick={(e) => { if (e?.stopPropagation) e.stopPropagation(); respondInvite(notif, 'accept') }}
                          style={{ flex: 1, height: 34, borderRadius: 17, backgroundColor: '#915F38', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                          <Text style={{ color: '#fff', fontSize: 13, fontWeight: '700' }}>{inviteBusy === notif.id ? '处理中...' : '接受'}</Text>
                        </View>
                        <View onClick={(e) => { if (e?.stopPropagation) e.stopPropagation(); respondInvite(notif, 'reject') }}
                          style={{ height: 34, paddingLeft: 18, paddingRight: 18, borderRadius: 17, backgroundColor: '#F4F4F5', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                          <Text style={{ color: '#71717A', fontSize: 13 }}>拒绝</Text>
                        </View>
                      </View>
                    )}
                  </View>
                )
              })}
            </View>
          </View>
        )}
        </View>
      </ScrollView>
    </View>
  )
}
