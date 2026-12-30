import { useCallback, useEffect, useRef, useState } from 'react'
import { Badge, Button, Empty, List, Popover, Spin, Tag, Typography } from 'antd'
import { BellOutlined, CheckOutlined } from '@ant-design/icons'
import { useNavigate } from 'react-router-dom'
import { notificationsApi } from '../services/api'
import { resolveNotificationRoute } from '../utils/notificationRoute'

// #2114 PC 消息中心：顶栏铃铛 + 未读徽标 + 下拉列表 + 按 action_type 动作直达。
// 复用既有 /notifications 端点（notifications 表）。
// #3656：维修服务通知（repair_svc_* / ref_type=repair_service）统一由
// resolveNotificationRoute 解析并直达 /repair/requests?tab=service&order_id=...
// #3724：member_transfer_application 由路由直达 /staff/invites?tab=transfer；
// member_transfer_requested/approved/rejected 返回 null（信息通知不展示「去处理」、不跳转）。
// #3824：默认只展示当前登录组织上下文（scope=current），可切换「全部消息」
// （scope=all，本人跨组织/顾客通知）并显示来源标注；全部已读按当前 scope 传参。

const TYPE_TAG = {
  invite_application: { color: 'orange', text: '邀请申请' },
  invite_rejected: { color: 'red', text: '申请被拒' },
  staff_invite: { color: 'blue', text: '加入邀请' },
  member_transfer_application: { color: 'orange', text: '转出申请' },
  member_transfer_requested: { color: 'blue', text: '转出申请已提交' },
  member_transfer_approved: { color: 'green', text: '转出通过' },
  member_transfer_rejected: { color: 'red', text: '转出被拒' },
}

const SCOPE_CURRENT = 'current'
const SCOPE_ALL = 'all'

export default function NotificationCenter() {
  const navigate = useNavigate()
  const [open, setOpen] = useState(false)
  const [unread, setUnread] = useState(0)
  const [list, setList] = useState([])
  const [loading, setLoading] = useState(false)
  const [scope, setScope] = useState(SCOPE_CURRENT)
  const timerRef = useRef(null)

  // Badge always reflects the current login context, never the all-messages count.
  const refreshCount = useCallback(async () => {
    try {
      const resp = await notificationsApi.unreadCount()
      if (resp.code === 20000) setUnread(resp.data?.count || 0)
    } catch {
      /* non-critical */
    }
  }, [])

  const fetchList = useCallback(async (nextScope = scope) => {
    setLoading(true)
    try {
      const resp = nextScope === SCOPE_ALL
        ? await notificationsApi.list({ scope: SCOPE_ALL })
        : await notificationsApi.list()
      if (resp.code === 20000) setList(resp.data?.list || [])
      else setList([])
    } catch {
      /* non-critical */
    } finally {
      setLoading(false)
    }
  }, [scope])

  useEffect(() => {
    refreshCount()
    timerRef.current = setInterval(refreshCount, 60000)
    return () => clearInterval(timerRef.current)
  }, [refreshCount])

  const handleOpenChange = (next) => {
    setOpen(next)
    if (next) {
      fetchList(scope)
      refreshCount()
    }
  }

  const switchScope = (nextScope) => {
    setScope(nextScope)
    fetchList(nextScope)
  }

  const handleClickItem = async (item) => {
    if (item.status !== 'read') {
      try {
        await notificationsApi.markRead(item.id)
        setList((prev) => prev.map((n) => (n.id === item.id ? { ...n, status: 'read' } : n)))
        setUnread((c) => Math.max(0, c - 1))
      } catch {
        /* non-critical */
      }
    }
    const route = resolveNotificationRoute(item)
    if (route) {
      setOpen(false)
      navigate(route)
    }
  }

  const handleMarkAll = async () => {
    try {
      const params = scope === SCOPE_ALL ? { scope: SCOPE_ALL } : { scope: SCOPE_CURRENT }
      await notificationsApi.markAllRead(params)
      setList((prev) => prev.map((n) => ({ ...n, status: 'read' })))
      setUnread(0)
    } catch {
      /* non-critical */
    }
  }

  const listUnread = list.filter((n) => n.status !== 'read').length
  const markAllDisabled = scope === SCOPE_CURRENT ? unread === 0 : listUnread === 0

  const content = (
    <div style={{ width: 340 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
        <Typography.Text strong>消息中心</Typography.Text>
        <Button type="link" size="small" icon={<CheckOutlined />} onClick={handleMarkAll} disabled={markAllDisabled}>
          全部已读
        </Button>
      </div>
      <div style={{ display: 'flex', gap: 8, marginBottom: 8 }}>
        <span
          data-testid="pc-notifications-tab-current"
          onClick={() => switchScope(SCOPE_CURRENT)}
          style={{ cursor: 'pointer', fontSize: 12, padding: '2px 8px', borderRadius: 4, background: scope === SCOPE_CURRENT ? '#e6f4ff' : 'transparent', color: scope === SCOPE_CURRENT ? '#1677ff' : '#888' }}
        >
          当前组织
        </span>
        <span
          data-testid="pc-notifications-tab-all"
          onClick={() => switchScope(SCOPE_ALL)}
          style={{ cursor: 'pointer', fontSize: 12, padding: '2px 8px', borderRadius: 4, background: scope === SCOPE_ALL ? '#e6f4ff' : 'transparent', color: scope === SCOPE_ALL ? '#1677ff' : '#888' }}
        >
          全部消息
        </span>
      </div>
      {loading ? (
        <div style={{ textAlign: 'center', padding: 24 }}><Spin /></div>
      ) : list.length === 0 ? (
        <Empty image={Empty.PRESENTED_IMAGE_SIMPLE} description="暂无消息" />
      ) : (
        <List
          size="small"
          style={{ maxHeight: 400, overflowY: 'auto' }}
          dataSource={list}
          renderItem={(item) => {
            const tag = TYPE_TAG[item.type] || { color: 'default', text: '' }
            const route = resolveNotificationRoute(item)
            return (
              <List.Item
                key={item.id}
                onClick={() => handleClickItem(item)}
                style={{
                  cursor: 'pointer',
                  background: item.status === 'read' ? 'transparent' : '#f0f7ff',
                  borderRadius: 6,
                  padding: '8px 10px',
                }}
              >
                <List.Item.Meta
                  title={
                    <span style={{ fontSize: 13 }}>
                      {item.status !== 'read' && (
                        <span style={{ display: 'inline-block', width: 6, height: 6, borderRadius: '50%', background: '#1677ff', marginRight: 6, verticalAlign: 'middle' }} />
                      )}
                      {item.title}
                      {tag.text && <Tag color={tag.color} style={{ marginLeft: 6 }}>{tag.text}</Tag>}
                      {item.source_name && (
                        <span data-testid={`pc-notification-source-${item.id}`} style={{ marginLeft: 6 }}>
                          <Tag color="default">{item.source_name}</Tag>
                        </span>
                      )}
                    </span>
                  }
                  description={
                    <span style={{ fontSize: 12, color: '#888' }}>
                      {item.content}
                      {(route || item.action_type === 'staff_invite') && (
                        <span style={{ color: '#1677ff', marginLeft: 4 }}>
                          {route ? '· 去处理' : '· 在「我的 → 系统消息」处理'}
                        </span>
                      )}
                    </span>
                  }
                />
              </List.Item>
            )
          }}
        />
      )}
    </div>
  )

  return (
    <Popover
      content={content}
      trigger="click"
      open={open}
      onOpenChange={handleOpenChange}
      placement="bottomRight"
      overlayInnerStyle={{ padding: 12 }}
    >
      <Badge count={unread} size="small" offset={[-2, 2]}>
        <Button type="text" icon={<BellOutlined style={{ fontSize: 18 }} />} aria-label="消息中心" />
      </Badge>
    </Popover>
  )
}
