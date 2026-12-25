import { useEffect, useState } from 'react'
import { View, Text, Button, Input, Picker, ScrollView } from '@tarojs/components'
import { addressesApi } from '../services/api'
import { env, dialog } from '../platform'
import { t } from '../i18n'
import regions from '../data/regions.json'
import { NOTICE_BASE } from '../utils/noticeStyles.mjs'
import { addressValidationMessage, saveCheckoutAddress } from '../utils/addressFlow.mjs'

// #3727: 共享地址选择器（H5 / weapp 同一业务文件）
// - 内联态只显示「未选链接」或「当前地址摘要 + 修改」，不铺开地址列表/表单
// - 弹窗内负责地址选择与新增（新建即保存），供维修服务创建页与租赁 Checkout 共用
const EMPTY_FORM = {
  recipient_name: '',
  phone: '',
  province: '',
  city: '',
  district: '',
  detail: '',
  postal_code: '',
}

const H5_INPUT_CLASS = 'w-full border border-gray-300 rounded-lg px-3 py-2 text-sm'
const inputStyle = {
  width: '100%',
  boxSizing: 'border-box',
  border: '1px solid #d4d4d8',
  borderRadius: 8,
  padding: '8px 12px',
  fontSize: 14,
  height: 44,
}

function normalizeAddressList(res) {
  if (Array.isArray(res)) return res
  if (res && res.code === 20000) {
    if (Array.isArray(res.data)) return res.data
    if (Array.isArray(res.data?.list)) return res.data.list
  }
  return []
}

function eventValue(e) {
  if (!e) return ''
  if (e.target && e.target.value !== undefined) return e.target.value
  if (e.detail && e.detail.value !== undefined) return e.detail.value
  return ''
}

function fullAddressText(addr) {
  const a = addr || {}
  return `${a.province || ''}${a.city || ''}${a.district || ''} ${a.detail || ''}`.trim()
}

export default function AddressSelector({
  mode = 'checkout',
  value = null,
  onChange,
  autoSelectDefault = false,
  required = false,
}) {
  const isReturn = mode === 'return'
  const [open, setOpen] = useState(false)
  const [loading, setLoading] = useState(false)
  const [loadError, setLoadError] = useState('')
  const [addresses, setAddresses] = useState([])
  const [pendingId, setPendingId] = useState('')
  const [showForm, setShowForm] = useState(false)
  const [form, setForm] = useState(EMPTY_FORM)
  const [saving, setSaving] = useState(false)

  // Checkout: 首次挂载自动选中默认地址（只在尚无当前选择时）
  useEffect(() => {
    if (!autoSelectDefault) return undefined
    let cancelled = false
    addressesApi.list()
      .then((res) => {
        if (cancelled) return
        const list = normalizeAddressList(res)
        if (!value) {
          const def = list.find((a) => a.is_default)
          if (def) onChange(def)
        }
      })
      .catch(() => { /* 弹窗打开时会再次加载并显示错误 */ })
    return () => { cancelled = true }
    }, [autoSelectDefault])

  const provinceNames = regions.map((r) => r.name)
  const selectedProvince = regions.find((r) => r.name === form.province)
  const cityNames = selectedProvince ? selectedProvince.children.map((c) => c.name) : []
  const selectedCity = selectedProvince ? selectedProvince.children.find((c) => c.name === form.city) : null
  const districtNames = selectedCity ? selectedCity.children.map((d) => d.name) : []
  const hasDistrict = districtNames.length > 0
  const effectiveForm = hasDistrict ? form : { ...form, district: '' }
  const provinceIdx = form.province ? provinceNames.indexOf(form.province) : -1
  const cityIdx = form.city ? cityNames.indexOf(form.city) : -1
  const districtIdx = form.district ? districtNames.indexOf(form.district) : -1

  const loadAddresses = async () => {
    setLoading(true)
    setLoadError('')
    try {
      const res = await addressesApi.list()
      const list = normalizeAddressList(res)
      setAddresses(list)
      if (list.length === 0) {
        setShowForm(true)
        setForm(EMPTY_FORM)
        setPendingId('')
      } else {
        setPendingId((prev) => {
          if (prev && list.some((a) => a.id === prev)) return prev
          if (value && list.some((a) => a.id === value.id)) return value.id
          const def = list.find((a) => a.is_default)
          return def ? def.id : ''
        })
      }
    } catch (err) {
      const raw = (err && err.message) || ''
      setLoadError(/[\u4e00-\u9fff]/.test(raw) ? raw : t('地址加载失败，请重试'))
      setAddresses([])
    } finally {
      setLoading(false)
    }
  }

  const openModal = async () => {
    setOpen(true)
    setShowForm(false)
    setPendingId(value?.id || '')
    await loadAddresses()
  }

  const closeModal = () => {
    setOpen(false)
    setShowForm(false)
    setLoadError('')
  }

  const confirmSelection = () => {
    const chosen = addresses.find((a) => a.id === pendingId)
    if (!chosen) return
    if (typeof onChange === 'function') onChange(chosen)
    setOpen(false)
    setShowForm(false)
  }

  const openNewForm = () => {
    setLoadError('')
    setForm(EMPTY_FORM)
    setShowForm(true)
  }

  const handleSave = async () => {
    const invalid = addressValidationMessage(effectiveForm)
    if (invalid) {
      await dialog.alert(invalid)
      return
    }
    if (effectiveForm.postal_code && !/^\d{6}$/.test(String(effectiveForm.postal_code))) {
      await dialog.alert(t('邮编格式不正确，请输入6位数字'))
      return
    }
    setSaving(true)
    try {
      const result = await saveCheckoutAddress({ address: effectiveForm, createAddress: addressesApi.create })
      if (result.duplicate && result.addressId) {
        await dialog.alert(result.message || t('该地址已存在，已为您选中'))
        let refreshed = addresses
        try {
          const res = await addressesApi.list()
          refreshed = normalizeAddressList(res)
          setAddresses(refreshed)
        } catch { /* 刷新失败时用当前列表/表单兜底 */ }
        const existing = refreshed.find((a) => a.id === result.addressId) || { ...effectiveForm, id: result.addressId }
        setPendingId(result.addressId)
        if (typeof onChange === 'function') onChange(existing)
        setShowForm(false)
        setOpen(false)
        return
      }
      if (result.blocked) {
        await dialog.alert(result.message || t('地址加载失败，请重试'))
        return
      }
      if (!result.created) {
        await dialog.alert(result.message || t('地址加载失败，请重试'))
        return
      }
      const created = { ...effectiveForm, ...(result.address || {}) }
      setAddresses((prev) => {
        const next = prev.filter((a) => !created.id || a.id !== created.id)
        return [...next, created]
      })
      setPendingId(created.id || '')
      if (typeof onChange === 'function') onChange(created)
      setShowForm(false)
      setOpen(false)
    } finally {
      setSaving(false)
    }
  }

  const selectLinkText = isReturn ? t('选择返程地址') : t('选择收货地址')
  const linkColor = isReturn ? NOTICE_BASE.color : '#915F38'

  return (
    <View data-testid="address-selector" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
      {isReturn && (
        <Text style={{ fontSize: 12, color: '#52525B', fontWeight: '500' }}>{t('返程地址 *')}</Text>
      )}
      {value ? (
        <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, border: '1px solid #e4e4e7', borderRadius: 8, padding: '8px 10px', backgroundColor: '#FFFFFF' }}>
          <View style={{ display: 'flex', flexDirection: 'column', gap: 2, flex: '1 1 0%', minWidth: 0 }}>
            <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>
              {value.recipient_name || ''} {value.phone || ''}
            </Text>
            <Text style={{ fontSize: 12, color: '#71717A' }}>{fullAddressText(value)}</Text>
          </View>
          <Button onClick={openModal} style={{ margin: 0, padding: '4px 10px', height: 32, lineHeight: '20px', fontSize: 12, color: linkColor, backgroundColor: '#FFFFFF', border: `1px solid ${linkColor}`, borderRadius: 6 }}>
            {t('修改')}
          </Button>
        </View>
      ) : (
        <View style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
          <Text onClick={openModal} style={{ fontSize: 13, fontWeight: 'bold', color: linkColor }}>{selectLinkText}</Text>
          {isReturn && (
            <Text style={{ fontSize: 11, color: '#71717A' }}>{t('用于维修完成后的寄回')}</Text>
          )}
        </View>
      )}

      {open && (
        <View data-testid="address-selector-modal" style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, zIndex: 1000, backgroundColor: 'rgba(0,0,0,0.45)', display: 'flex', alignItems: 'flex-end' }}>
          <View style={{ width: '100%', maxHeight: '85vh', backgroundColor: '#FFFFFF', borderTopLeftRadius: 16, borderTopRightRadius: 16, padding: 16, boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: 10 }}>
            <Text style={{ fontSize: 15, fontWeight: 'bold', color: '#18181B' }}>
              {isReturn ? t('选择返程地址') : t('选择收货地址')}
            </Text>

            {loading && (
              <Text style={{ fontSize: 12, color: '#71717A' }}>{t('加载中...')}</Text>
            )}

            {!loading && loadError && (
              <View style={{ display: 'flex', flexDirection: 'column', gap: 8, padding: '12px 0' }}>
                <Text style={{ fontSize: 13, color: '#B91C1C' }}>{loadError}</Text>
                <Button onClick={loadAddresses} style={{ margin: 0, height: 36, fontSize: 13, backgroundColor: '#171717', color: '#FFFFFF', borderRadius: 8 }}>
                  {t('重试')}
                </Button>
              </View>
            )}

            {!loading && !loadError && !showForm && (
              <>
                <ScrollView scrollY data-testid="address-selector-list" style={{ maxHeight: '50vh', overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 8 }}>
                  {addresses.map((addr) => {
                    const active = pendingId === addr.id
                    return (
                      <View
                        key={addr.id}
                        data-testid={`address-option-${addr.id}`}
                        data-selected={active ? '1' : '0'}
                        onClick={() => setPendingId(addr.id)}
                        style={{ display: 'flex', alignItems: 'flex-start', gap: 8, padding: 10, borderRadius: 8, border: active ? '1px solid #915F38' : '1px solid #e4e4e7', backgroundColor: active ? '#eff6ff' : '#FFFFFF' }}
                      >
                        <View style={{ width: 14, height: 14, borderRadius: 999, border: '1px solid #d4d4d8', marginTop: 3, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                          {active && <View style={{ width: 8, height: 8, borderRadius: 999, backgroundColor: '#915F38' }} />}
                        </View>
                        <View style={{ display: 'flex', flexDirection: 'column', gap: 2, flex: '1 1 0%' }}>
                          <Text style={{ fontSize: 14, fontWeight: 'bold', color: '#18181B' }}>
                            {addr.recipient_name} · {addr.phone}
                            {addr.is_default ? ` ${t('默认')}` : ''}
                          </Text>
                          <Text style={{ fontSize: 12, color: '#71717A' }}>{fullAddressText(addr)}</Text>
                        </View>
                      </View>
                    )
                  })}
                </ScrollView>
                <Button onClick={openNewForm} style={{ margin: 0, height: 36, fontSize: 13, backgroundColor: '#FFFFFF', color: '#915F38', border: '1px solid #915F38', borderRadius: 8 }}>
                  {t('+ 新增地址')}
                </Button>
              </>
            )}

            {!loading && !loadError && showForm && (
              <ScrollView scrollY style={{ maxHeight: '55vh', overflowY: 'auto' }}>
                <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                  <View className="grid grid-cols-2 gap-2">
                    <View>
                      <Text style={{ fontSize: 12, color: '#52525B' }}>{t('收货人')}</Text>
                      {env.isMiniProgram ? (
                        <Input style={inputStyle} value={form.recipient_name} onInput={(e) => setForm((p) => ({ ...p, recipient_name: eventValue(e) }))} placeholder={t('姓名')} />
                      ) : (
                        <input className={H5_INPUT_CLASS} value={form.recipient_name} onChange={(e) => setForm((p) => ({ ...p, recipient_name: e.target.value }))} placeholder={t('姓名')} />
                      )}
                    </View>
                    <View>
                      <Text style={{ fontSize: 12, color: '#52525B' }}>{t('电话')}</Text>
                      {env.isMiniProgram ? (
                        <Input style={inputStyle} type="number" value={form.phone} onInput={(e) => setForm((p) => ({ ...p, phone: eventValue(e) }))} placeholder={t('手机号')} />
                      ) : (
                        <input className={H5_INPUT_CLASS} value={form.phone} onChange={(e) => setForm((p) => ({ ...p, phone: e.target.value }))} placeholder={t('手机号')} />
                      )}
                    </View>
                  </View>

                  {env.isMiniProgram ? (
                    <View style={{ display: 'flex', gap: 6 }}>
                      <View style={{ flex: '1 1 0%' }}>
                        <Text style={{ fontSize: 12, color: '#52525B' }}>{t('省')}</Text>
                        <Picker mode="selector" range={provinceNames} value={provinceIdx >= 0 ? provinceIdx : 0}
                          onChange={(e) => { const v = provinceNames[Number(e.detail.value)]; setForm((p) => ({ ...p, province: v, city: '', district: '' })) }}>
                          <View style={{ ...inputStyle, display: 'flex', alignItems: 'center' }}>{form.province || t('省')}</View>
                        </Picker>
                      </View>
                      <View style={{ flex: '1 1 0%' }}>
                        <Text style={{ fontSize: 12, color: '#52525B' }}>{t('市')}</Text>
                        <Picker mode="selector" range={cityNames} value={cityIdx >= 0 ? cityIdx : 0}
                          onChange={(e) => { const v = cityNames[Number(e.detail.value)]; setForm((p) => ({ ...p, city: v, district: '' })) }}>
                          <View style={{ ...inputStyle, display: 'flex', alignItems: 'center' }}>{form.city || t('市')}</View>
                        </Picker>
                      </View>
                      {hasDistrict && (
                        <View style={{ flex: '1 1 0%' }}>
                          <Text style={{ fontSize: 12, color: '#52525B' }}>{t('区')}</Text>
                          <Picker mode="selector" range={districtNames} value={districtIdx >= 0 ? districtIdx : 0}
                            onChange={(e) => { const v = districtNames[Number(e.detail.value)]; setForm((p) => ({ ...p, district: v })) }}>
                            <View style={{ ...inputStyle, display: 'flex', alignItems: 'center' }}>{form.district || t('区')}</View>
                          </Picker>
                        </View>
                      )}
                    </View>
                  ) : (
                    <View className={`grid ${hasDistrict ? 'grid-cols-3' : 'grid-cols-2'} gap-2`}>
                      <select className={H5_INPUT_CLASS} value={form.province} onChange={(e) => setForm((p) => ({ ...p, province: e.target.value, city: '', district: '' }))}>
                        <option value="">{t('省')}</option>
                        {regions.map((r, i) => <option key={i} value={r.name}>{r.name}</option>)}
                      </select>
                      <select className={H5_INPUT_CLASS} value={form.city} onChange={(e) => setForm((p) => ({ ...p, city: e.target.value, district: '' }))}>
                        <option value="">{t('市')}</option>
                        {cityNames.map((c, i) => <option key={i} value={c}>{c}</option>)}
                      </select>
                      {hasDistrict && (
                        <select className={H5_INPUT_CLASS} value={form.district} onChange={(e) => setForm((p) => ({ ...p, district: e.target.value }))}>
                          <option value="">{t('区')}</option>
                          {districtNames.map((d, i) => <option key={i} value={d}>{d}</option>)}
                        </select>
                      )}
                    </View>
                  )}

                  <View>
                    <Text style={{ fontSize: 12, color: '#52525B' }}>{t('详细地址')}</Text>
                    {env.isMiniProgram ? (
                      <Input style={inputStyle} value={form.detail} onInput={(e) => setForm((p) => ({ ...p, detail: eventValue(e) }))} placeholder={t('详细地址')} />
                    ) : (
                      <input className={H5_INPUT_CLASS} value={form.detail} onChange={(e) => setForm((p) => ({ ...p, detail: e.target.value }))} placeholder={t('详细地址')} />
                    )}
                  </View>
                  <View>
                    <Text style={{ fontSize: 12, color: '#52525B' }}>{t('邮编')}</Text>
                    {env.isMiniProgram ? (
                      <Input style={inputStyle} type="number" value={form.postal_code} onInput={(e) => setForm((p) => ({ ...p, postal_code: eventValue(e) }))} placeholder={t('邮编')} maxlength={6} />
                    ) : (
                      <input className={H5_INPUT_CLASS} value={form.postal_code} onChange={(e) => setForm((p) => ({ ...p, postal_code: e.target.value }))} placeholder={t('邮编')} maxLength={6} />
                    )}
                  </View>
                  <View style={{ display: 'flex', gap: 8 }}>
                    <Button disabled={saving} onClick={handleSave} style={{ margin: 0, flex: '1 1 0%', height: 40, fontSize: 14, backgroundColor: '#171717', color: '#FFFFFF', borderRadius: 8 }}>
                      {saving ? t('处理中...') : t('保存地址')}
                    </Button>
                    {addresses.length > 0 && (
                      <Button onClick={() => setShowForm(false)} style={{ margin: 0, height: 40, fontSize: 14, backgroundColor: '#FFFFFF', color: '#52525B', border: '1px solid #d4d4d8', borderRadius: 8 }}>
                        {t('返回列表')}
                      </Button>
                    )}
                  </View>
                </View>
              </ScrollView>
            )}

            <View style={{ display: 'flex', gap: 8, paddingTop: 4 }}>
              <Button onClick={closeModal} style={{ margin: 0, flex: '1 1 0%', height: 42, fontSize: 14, backgroundColor: '#F4F4F5', color: '#3F3F46', borderRadius: 8 }}>
                {t('取消')}
              </Button>
              <Button disabled={!pendingId || loading || saving || showForm || !!loadError} onClick={confirmSelection}
                style={{ margin: 0, flex: '1 1 0%', height: 42, fontSize: 14, backgroundColor: (!pendingId || loading || saving || showForm || !!loadError) ? '#A1A1AA' : '#171717', color: '#FFFFFF', borderRadius: 8 }}>
                {t('确认')}
              </Button>
            </View>
          </View>
        </View>
      )}
    </View>
  )
}
