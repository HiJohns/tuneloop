import { View, Text } from '@tarojs/components'
import { env } from '../platform'

// #3765: single owner for the H5 page title bar (H5 has no native navigation bar).
// Shared pages are also rendered by weapp thin shells; weapp keeps its native
// navigation bar (index.config.ts), so this component renders null there.
export default function H5PageHeader({
  title,
  onBack,
  right = null,
  testId = 'h5-page-header',
  titleTestId = 'h5-page-title',
  backTestId = 'h5-page-back',
  style,
  titleStyle,
}) {
  if (env.isMiniProgram) return null
  const showBack = typeof onBack === 'function'

  return (
    <View
      data-testid={testId}
      data-h5-page-header="1"
      style={{
        height: 'calc(48px + env(safe-area-inset-top, 0px))',
        paddingTop: 'env(safe-area-inset-top, 0px)',
        paddingLeft: 12,
        paddingRight: 12,
        boxSizing: 'border-box',
        flexShrink: 0,
        width: '100%',
        backgroundColor: '#FFFFFF',
        borderBottom: '1px solid #F4F4F5',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        position: 'relative',
        ...(style || {}),
      }}
    >
      {showBack ? (
        <View
          data-testid={backTestId}
          role="button"
          aria-label="返回"
          onClick={onBack}
          style={{
            width: 44,
            height: 44,
            flexShrink: 0,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            cursor: 'pointer',
          }}
        >
          <Text style={{ fontSize: 24, lineHeight: '24px', color: '#18181B', fontWeight: 700 }}>‹</Text>
        </View>
      ) : (
        <View style={{ width: 44, height: 44, flexShrink: 0 }} />
      )}
      <Text
        data-testid={titleTestId}
        style={{
          flex: 1,
          minWidth: 0,
          textAlign: 'center',
          fontSize: 16,
          fontWeight: 700,
          color: '#18181B',
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          whiteSpace: 'nowrap',
          ...(titleStyle || {}),
        }}
      >
        {title}
      </Text>
      {right ? (
        <View style={{ minWidth: 44, height: 44, flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'flex-end' }}>
          {right}
        </View>
      ) : (
        <View style={{ width: 44, height: 44, flexShrink: 0 }} />
      )}
    </View>
  )
}
