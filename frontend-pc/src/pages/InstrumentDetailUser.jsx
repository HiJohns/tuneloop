import { useState, useEffect } from 'react'
import { useParams, useNavigate } from 'react-router-dom'
import { Card, Button, Space, Tag, Image, Descriptions, message, Modal, Alert } from 'antd'
import { ShoppingCartOutlined, ArrowLeftOutlined, FileTextOutlined } from '@ant-design/icons'
import { api, getToken } from '../services/api'
import { ERROR_CODE_MAP } from '../services/errorMessages'
import { userFacingErrorMessage } from '../services/apiError'
import { isStaffRole } from '../utils/role'
import { formatCents } from '../utils/money'

export default function InstrumentDetailUser() {
  const { id } = useParams()
  const navigate = useNavigate()
  // #2998：顾客域下单身份前置。判据 = PC 侧唯一 owner utils/role.js::isStaffRole
  // （镜像后端 middleware.IsStaffContext）；文案 = ERROR_CODE_MAP[40312]（唯一 owner）。
  // #3783：PC 后台引导 H5/微信小程序。
  // fail-open：无/过期 token → 判顾客，由后端门控 + 传输层错误兜底（D5）。
  const staffBlocked = isStaffRole(getToken())
  const staffBlockedHint = ERROR_CODE_MAP[40312]
  const [instrument, setInstrument] = useState(null)
  const [loading, setLoading] = useState(false)
  const [selectedImage, setSelectedImage] = useState(0)
  const [orderModalVisible, setOrderModalVisible] = useState(false)
  const [rentalDays, setRentalDays] = useState(7)
  // #3204 D4: 确认框金额唯一来源 = 后端 POST /api/rental/calculate（§8.12）。
  // 页面禁止自造「日租 × 天数」公式；失败不回落本地金额，而是阻塞提交（L6）。
  const [quote, setQuote] = useState({ status: 'idle', data: null })
  const [quoteNonce, setQuoteNonce] = useState(0)

  useEffect(() => {
    fetchInstrumentDetail()
  }, [id])

  useEffect(() => {
    if (!orderModalVisible || !id) return undefined
    let cancelled = false
    setQuote({ status: 'loading', data: null })
    api
      .post('/rental/calculate', { instrument_id: id, days: rentalDays })
      .then((resp) => {
        if (cancelled) return
        setQuote({ status: 'ready', data: resp?.data ?? null })
      })
      .catch((error) => {
        if (cancelled) return
        console.error('Failed to calculate rent:', error)
        setQuote({ status: 'error', data: null })
      })
    return () => {
      cancelled = true
    }
  }, [orderModalVisible, rentalDays, id, quoteNonce])

  const fetchInstrumentDetail = async () => {
    setLoading(true)
    try {
      const data = await api.get(`/user/instruments/${id}`)
      setInstrument(data?.data)
    } catch (error) {
      console.error('Failed to fetch instrument:', error)
      message.error('加载乐器详情失败')
    } finally {
      setLoading(false)
    }
  }

  const handleRent = async () => {
    // #2998 D3：守卫先于构造 orderData 与 POST——按钮被绕过（Modal/未来入口）也不发请求。
    if (staffBlocked) {
      message.warning(staffBlockedHint)
      return
    }
    // #3204：报价未就绪（加载中/失败）不得提交——否则用户看到的金额与实收无关。
    if (quote.status !== 'ready') {
      message.warning('价格尚未计算完成，请稍后重试')
      return
    }
    try {
      // Calculate dates
      const startDate = new Date()
      const endDate = new Date()
      // #3204 D3：提交 rent_days，服务端权威重算 end_date = start + (rent_days − 1)
      // (#1762)；这里按同一口径给出 end_date，避免「弹窗 N 天 = 实收 N+1 天」。
      endDate.setDate(startDate.getDate() + (rentalDays - 1))

      const orderData = {
        instrument_id: id,
        start_date: startDate.toISOString().split('T')[0],
        end_date: endDate.toISOString().split('T')[0],
        rent_days: rentalDays,
      }

      if (instrument.transit_info) {
        orderData.delivery_address = {
          street: instrument.transit_info.address,
          phone: instrument.transit_info.phone,
        }
      }
      
      const response = await api.post('/user/orders', orderData)
      message.success('订单创建成功，跳转到支付页面...')
      
      // Navigate to payment page
      navigate(`/orders/${response.data.order_id}/payment`)
    } catch (error) {
      console.error('Failed to create order:', error)
      // #2998 D4 / #3783：ApiError 透传后端中文文案（40312 → PC 侧 H5/微信小程序引导）；非 ApiError 回落兜底串。
      message.error(userFacingErrorMessage(error, '创建订单失败'))
    }
  }

  if (loading || !instrument) {
    return (
      <div className="p-6 text-center">
        <div className="text-lg text-gray-500">加载中...</div>
      </div>
    )
  }

  const images = (() => {
    if (!instrument.images) return instrument.poster ? [instrument.poster] : []
    const parsed = Array.isArray(instrument.images)
      ? instrument.images
      : (() => { try { return JSON.parse(instrument.images) } catch { return [] } })()
    return instrument.poster ? [instrument.poster, ...parsed.filter(u => u !== instrument.poster)] : parsed
  })()

  return (
    <div className="p-6">
      <Button 
        icon={<ArrowLeftOutlined />} 
        className="mb-6"
        onClick={() => navigate('/instruments')}
      >
        返回列表
      </Button>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-8">
        {/* Images Section */}
        <Card>
          <div className="space-y-4">
            {/* Main Image */}
            <div className="aspect-square bg-gray-100 rounded-lg overflow-hidden">
              {images.length > 0 ? (
                <Image
                  src={images[selectedImage]}
                  alt={instrument.sn}
                  className="w-full h-full object-cover"
                  preview={{
                    mask: <div className="text-white">点击查看大图</div>
                  }}
                />
              ) : (
                <div className="w-full h-full flex items-center justify-center">
                  <div className="text-gray-400 text-center">
                    <div className="text-6xl mb-4">🎸</div>
                    <div>暂无图片</div>
                  </div>
                </div>
              )}
            </div>
            
            {/* Thumbnail Images */}
            {images.length > 1 && (
              <div className="flex gap-2 overflow-x-auto">
                {images.map((img, idx) => (
                  <div
                    key={idx}
                    className={`flex-shrink-0 w-20 h-20 rounded-lg overflow-hidden cursor-pointer border-2 ${
                      selectedImage === idx ? 'border-blue-500' : 'border-gray-200'
                    }`}
                    onClick={() => setSelectedImage(idx)}
                  >
                    <Image
                      src={img}
                      alt={`${instrument.sn || '乐器'} ${idx + 1}`}
                      className="w-full h-full object-cover"
                      preview={false}
                    />
                  </div>
                ))}
              </div>
            )}
          </div>
        </Card>

        {/* Info Section */}
        <Space direction="vertical" size="large" className="w-full">
          <Card>
            <div className="mb-4">
              <h1 className="text-3xl font-bold mb-2">
                {instrument.brand || instrument.sn}
              </h1>
              <div className="text-gray-600">
                {instrument.category_name} | {instrument.level_name}
              </div>
            </div>

            <Descriptions bordered column={1}>
              <Descriptions.Item label="品牌">{instrument.brand}</Descriptions.Item>
              <Descriptions.Item label="型号">{instrument.model || '-'}</Descriptions.Item>
              <Descriptions.Item label="序列号">{instrument.sn || '-'}</Descriptions.Item>
              <Descriptions.Item label="库存状态">
                <Tag color={instrument.stock_status === 'available' ? 'green' : 'red'}>
                  {instrument.stock_status === 'available' ? '可租' : '已租出'}
                </Tag>
              </Descriptions.Item>
              <Descriptions.Item label="当前位置">{instrument.site_name || '-'}</Descriptions.Item>
            </Descriptions>
          </Card>

          {/* Pricing Card */}
          <Card>
            <div className="text-center mb-6">
              <div className="text-4xl font-bold text-blue-600 mb-2">
                ¥{instrument.daily_rent}
                <span className="text-lg text-gray-500 ml-2">/天</span>
              </div>
              <div className="text-sm text-gray-500">
                周租 ¥{instrument.weekly_rent} | 月租 ¥{instrument.monthly_rent}
              </div>
              <div className="text-sm text-gray-500 mt-1">
                押金 ¥{instrument.deposit}
              </div>
            </div>

            <div className="space-y-4">
              <div>
                <div className="text-sm text-gray-600 mb-2">租赁天数</div>
                <div className="flex gap-2">
                  {[3, 7, 15, 30].map(days => (
                    <Button
                      key={days}
                      type={rentalDays === days ? 'primary' : 'default'}
                      onClick={() => setRentalDays(days)}
                    >
                      {days}天
                    </Button>
                  ))}
                </div>
              </div>

              <Button
                type="primary"
                size="large"
                block
                icon={<ShoppingCartOutlined />}
                disabled={instrument.stock_status !== 'available' || staffBlocked}
                onClick={() => setOrderModalVisible(true)}
                className="h-12 text-lg"
              >
                {instrument.stock_status === 'available' ? '立即租赁' : '暂不可租'}
              </Button>
              {staffBlocked && (
                <Alert
                  data-testid="staff-order-blocked-hint"
                  type="warning"
                  showIcon
                  message={staffBlockedHint}
                  className="mt-3"
                />
              )}
            </div>
          </Card>
        </Space>
      </div>

      {/* Order Confirmation Modal */}
      <Modal
        title="确认租赁"
        open={orderModalVisible}
        onCancel={() => setOrderModalVisible(false)}
        onOk={handleRent}
        okText="确认订单"
        cancelText="取消"
        okButtonProps={{ disabled: quote.status !== 'ready' }}
      >
        <div className="space-y-4">
          <div className="text-center">
            <div className="text-lg font-semibold">
              {instrument.brand || instrument.sn}
            </div>
            <div className="text-gray-600">
              租赁 {rentalDays} 天
            </div>
          </div>

          <div className="bg-gray-50 p-4 rounded" data-testid="rental-quote">
            {quote.status === 'loading' && (
              <div className="text-gray-500" data-testid="rental-quote-loading">计算中...</div>
            )}

            {quote.status === 'error' && (
              <div className="text-red-500" data-testid="rental-quote-error">
                <div className="mb-2">价格计算失败，请重试</div>
                <Button size="small" onClick={() => setQuoteNonce((n) => n + 1)}>重试</Button>
              </div>
            )}

            {quote.status === 'ready' && quote.data && (
              <>
                <div data-testid="rental-quote-tiers">
                  {(quote.data.tiers || []).map((tier, idx) => (
                    <div key={idx} className="flex justify-between mb-1">
                      <span>
                        {tier.days_in_tier} 天 × ¥{Number(tier.effective_rate || 0).toFixed(2)}/天
                      </span>
                      <span>¥{formatCents(tier.subtotal)}</span>
                    </div>
                  ))}
                </div>
                <div className="flex justify-between font-bold text-lg" data-testid="rental-quote-total">
                  <span>总计:</span>
                  <span className="text-blue-600">
                    ¥{formatCents((quote.data.total_rent || 0) + (quote.data.deposit || 0))}
                  </span>
                </div>
                <div className="text-sm text-gray-500 mt-2">
                  租金 ¥{formatCents(quote.data.total_rent)} + 押金 ¥{formatCents(quote.data.deposit)}（还琴后退还）
                </div>
                <div className="text-sm text-gray-500 mt-1">
                  * 物流费在归还验收时结算
                </div>
              </>
            )}
          </div>
        </div>
      </Modal>
    </div>
  )
}