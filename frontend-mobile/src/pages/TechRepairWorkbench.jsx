// #1956 阶段3b / #2084：师傅工作台独立页（RS-02 deep link 保留）。
// 区块内容抽取为共享组件 TechRepairSections（MyRepairs 内联复用）。
import Taro from '@tarojs/taro'
import { useNavigate } from 'react-router-dom'
import { View, Text, ScrollView } from '@tarojs/components'
import { dialog, env, toWeappRoute } from '../platform'
import TechRepairSections from '../components/TechRepairSections'
import H5PageHeader from '../components/H5PageHeader'

export default function TechRepairWorkbench() {
  const navigate = useNavigate()
  const nav = (to) => {
    if (!env.isMiniProgram) return navigate(to)
    if (to === -1) return Taro.navigateBack()
    const route = toWeappRoute(to)
    if (!route) { dialog.alert('该功能请在 H5 端使用'); return }
    return Taro.navigateTo({ url: route.url })
  }

  return (
    <View style={{ backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', height: '100vh' }}>
      <H5PageHeader title="维修服务 · 维修师工作台" onBack={() => nav(-1)} />

      <ScrollView data-testid="tech-workbench-scroll" scrollY
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
        <View style={{ padding: '12px 16px 96px', boxSizing: 'border-box' }}>
          <TechRepairSections />
        </View>
      </ScrollView>
    </View>
  )
}
