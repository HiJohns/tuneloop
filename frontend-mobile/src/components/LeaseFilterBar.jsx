// #3790: shared H5/weapp "My Leases" filter bar (main tabs + horizontal chips).
// Uses only Taro components + inline styles so weapp never gets raw HTML controls
// and both platforms render the exact same option order/labels.
import { View, Text, ScrollView } from '@tarojs/components'
import { LEASE_MAIN_TABS, LEASE_SUB_FILTERS } from '../utils/leaseFilters.mjs'

export default function LeaseFilterBar({ mainTab, subFilter, onMainTabChange, onSubFilterChange }) {
  const subFilters = LEASE_SUB_FILTERS[mainTab] || []

  return (
    <View data-testid="leases-filter-bar">
      <View
        data-testid="leases-main-tabs"
        style={{
          display: 'flex',
          flexDirection: 'row',
          alignItems: 'center',
          paddingLeft: 16,
          paddingRight: 16,
          paddingTop: 12,
          paddingBottom: 4,
        }}
      >
        {LEASE_MAIN_TABS.map((tab) => {
          const active = mainTab === tab.key
          return (
            <View
              key={tab.key}
              data-testid={`leases-main-tab-${tab.key}`}
              data-active={active ? '1' : '0'}
              onClick={() => onMainTabChange && onMainTabChange(tab.key)}
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                flexShrink: 0,
                padding: '8px 20px',
                marginRight: 8,
                borderRadius: 999,
                fontSize: 14,
                fontWeight: 900,
                backgroundColor: active ? '#000' : '#fff',
                color: active ? '#fff' : '#71717a',
              }}
            >
              <Text>{tab.label}</Text>
            </View>
          )
        })}
      </View>

      <ScrollView
        scrollX
        enhanced
        showScrollbar={false}
        data-testid="leases-subfilter-scroll"
        style={{
          paddingLeft: 16,
          paddingRight: 16,
          paddingTop: 8,
          paddingBottom: 8,
          width: '100%',
          boxSizing: 'border-box',
        }}
      >
        <View style={{ display: 'flex', flexDirection: 'row', flexWrap: 'nowrap', whiteSpace: 'nowrap' }}>
          {subFilters.map((f, index) => {
            const active = subFilter === f.key
            return (
              <View
                key={f.key || 'all'}
                data-testid={`leases-subfilter-${f.key || 'all'}`}
                data-active={active ? '1' : '0'}
                onClick={() => onSubFilterChange && onSubFilterChange(f.key)}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  flexShrink: 0,
                  padding: '4px 12px',
                  marginRight: index === subFilters.length - 1 ? 0 : 8,
                  borderRadius: 999,
                  fontSize: 12,
                  fontWeight: 700,
                  backgroundColor: active ? '#000' : '#fff',
                  color: active ? '#fff' : '#71717a',
                }}
              >
                <Text>{f.label}</Text>
              </View>
            )
          })}
        </View>
      </ScrollView>
    </View>
  )
}
