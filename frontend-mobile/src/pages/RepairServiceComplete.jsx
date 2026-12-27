// RepairServiceComplete — 创建维修服务单「成功」独立页（#2219 从 RepairServiceCreate.jsx 拆出）
import { useMemo } from 'react'
import Taro from '@tarojs/taro'
import { View, Text, Button } from '@tarojs/components'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { dialog, env, toWeappRoute } from '../platform'
import H5PageHeader from '../components/H5PageHeader'

export default function RepairServiceComplete() {
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()
  // #2225: 双源读取（H5 searchParams + weapp Taro params）。依赖用稳定的字符串
  // 原语 idParam/codeParam，而非 searchParams 对象——避免身份抖动导致 useMemo 无谓重算。
  const idParam = searchParams.get('id') || ''
  const codeParam = searchParams.get('code') || ''
  const { id, code } = useMemo(() => {
    let rid = idParam
    let rcode = codeParam
    try {
      const p = Taro.getCurrentInstance()?.router?.params || {}
      if (!rid) rid = p.id || ''
      if (!rcode) rcode = p.code || ''
    } catch {}
    return { id: rid, code: rcode }
  }, [idParam, codeParam])

  const navReplace = (to) => {
    if (!env.isMiniProgram) return navigate(to, { replace: true })
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    return Taro.redirectTo({ url: route.url })
  }
  const goBack = () => { if (env.isMiniProgram) Taro.navigateBack(); else navigate(-1) }

  return (
    <View style={{ backgroundColor: '#FDFBF7', minHeight: '100vh' }}>
      <H5PageHeader title="创建成功" onBack={goBack} />
      <View style={{ padding: 16, display: 'flex', flexDirection: 'column', gap: 14 }}>
        <View style={{ backgroundColor: '#FFFFFF', borderRadius: 12, padding: 20, display: 'flex', flexDirection: 'column', gap: 10, alignItems: 'center' }}>
          <Text style={{ fontSize: 13, color: '#71717A' }}>您的维修编码</Text>
          <Text style={{ fontSize: 40, fontWeight: 'bold', color: '#18181B', letterSpacing: 6 }}>{code}</Text>
          <Text style={{ fontSize: 12, color: '#D97706', textAlign: 'center' }}>请将该编码写在物流单信息栏，作为唯一标记</Text>
        </View>
        <Button onClick={() => navReplace(`/repair-service-detail?order_id=${id}`)}
          style={{ width: '100%', margin: 0, height: 46, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#171717', color: '#FFFFFF', borderRadius: 10, fontSize: 15, fontWeight: 'bold' }}>
          查看维修单
        </Button>
        <Button onClick={() => navReplace('/my-repairs')}
          style={{ width: '100%', margin: 0, height: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#F4F4F5', color: '#3F3F46', borderRadius: 10, fontSize: 13, fontWeight: 'bold' }}>
          返回维修列表
        </Button>
      </View>
    </View>
  )
}
