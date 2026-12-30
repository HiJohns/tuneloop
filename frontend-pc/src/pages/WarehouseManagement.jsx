import { useState, useEffect, useRef } from 'react';
import { Table, Tag, Button, Card, Typography, Space, Modal, Descriptions, Steps, message, Select, Upload, Input, Tooltip, DatePicker, Alert } from 'antd';
import { TruckOutlined, CheckCircleOutlined, EyeOutlined, QrcodeOutlined, DownloadOutlined } from '@ant-design/icons';
import { api, fetchBlob } from '../services/api';
import { formatBeijingDateTimeShort } from '../utils/date';
import { formatCents } from '../utils/money';
import { userFacingErrorMessage } from '../services/apiError';
import { resolveErrorMessage } from '../services/errorMessages';
import { resolveScanCandidates, SCAN_CANDIDATE_LIMIT } from '../utils/scanResolve';
import { uploadToApi } from '../utils/upload';
import { buildDeliveryBody, buildReturnInspectBody, collectPhotoUrls, resolveInspectInstrumentSn } from '../utils/warehouseAcceptance';
import ShippingModal from '../components/ShippingModal';
import OrderAcceptanceModal from '../components/OrderAcceptanceModal';

const { Title } = Typography;
const { RangePicker } = DatePicker;

export default function WarehouseManagement() {
  const [orders, setOrders] = useState([]);
  const [loading, setLoading] = useState(false);
  // #2156：服务端分页
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(20);
  const [total, setTotal] = useState(0);
  const [selectedOrder, setSelectedOrder] = useState(null);
  const [detailModalVisible, setDetailModalVisible] = useState(false);
  // #3266：发货表单对话框（单号 / 快递公司 / 物流费 三字段同屏）
  const [shipModalVisible, setShipModalVisible] = useState(false);
  const [shipOrder, setShipOrder] = useState(null);
  const [shipError, setShipError] = useState('');
  const [shippingSubmitting, setShippingSubmitting] = useState(false);
  const [statusFilter, setStatusFilter] = useState('');
  const [keyword, setKeyword] = useState('');
  // #2004: 导出全部订单（对账用）——日期范围，留空则导出全部。
  const [exportRange, setExportRange] = useState([]);

  const handleExportAll = async () => {
    // antd RangePicker 清空时 onChange 回调参数为 null；统一归一为数组，避免取下标崩溃。
    const range = exportRange || [];
    try {
      const params = { format: 'csv' };
      if (range[0]) params.start = range[0].format('YYYY-MM-DD');
      if (range[1]) params.end = range[1].format('YYYY-MM-DD');
      const blob = await fetchBlob('/admin/billing/report', { params });
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = 'billing_report.csv';
      link.click();
      window.URL.revokeObjectURL(url);
      message.success('导出成功');
    } catch (error) {
      message.error(userFacingErrorMessage(error, '导出失败'));
    }
  };

  useEffect(() => {
    fetchOrders();
  }, [statusFilter, keyword, page, pageSize]);

  const fetchOrders = async () => {
    setLoading(true);
    try {
      const params = { page, pageSize };
      if (statusFilter) {
        params.status = statusFilter;
      }
      if (keyword.trim()) {
        params.keyword = keyword.trim();
      }
      const data = await api.get('/warehouse/orders', { params });
      setOrders(data?.data?.list || []);
      setTotal(data?.data?.total || 0); // #2156
    } catch (error) {
      console.error('Failed to fetch orders:', error);
      message.error('获取订单列表失败');
    } finally {
      setLoading(false);
    }
  };
  const [scanModalVisible, setScanModalVisible] = useState(false);
  // #2634：扫码验收 = 手动录入 + 相机辅助（零新依赖；自动识别另立评估）。
  const [scanCode, setScanCode] = useState('');
  const [scanCameraError, setScanCameraError] = useState('');
  const [scanKind, setScanKind] = useState('none');
  const [scanCandidates, setScanCandidates] = useState([]);
  // #2634：total = 截断前命中数（候选列表已被截到上限，不能用它判断是否「超过上限」）。
  const [scanTotal, setScanTotal] = useState(0);
  const [scanSelectedId, setScanSelectedId] = useState('');
  const [scanQuerying, setScanQuerying] = useState(false);
  // #2634（Round 3 审计 Bug 1/2）：`''` = 尚未查询或结果已作废；非空 = 已完成一次查询的录入值
  // （trim 后）。它同时充当 `scanQueried` 标记与「结果是否还对应当前录入」的判定基准：
  //   idle（未查询）        → ''  → 不断言「未找到」
  //   queried-none（0 命中）→ 非空 + `scanKind==='none'` → 才允许「未找到匹配订单」
  //   queried-hit（有命中） → 非空 + 候选/摘要/动作可见
  // 录入内容一改（非同一 code），结果立即失效，动作按钮随之消失（不得对上一单执行验收）。
  const [scanQueriedCode, setScanQueriedCode] = useState('');
  // #2634（Round 3 审计 Bug 3）：扫码弹窗会话号。打开/关闭都会自增，使在途 `getUserMedia`
  // 的 resolve 失效，避免把相机流挂到已经关闭（或已被新会话替换）的弹窗上。
  const scanSessionRef = useRef(0);
  // 结果只对产生它的那次查询的录入值有效（派生判定，无需在 onChange 里手动清场）。
  const scanResultsCurrent = scanQueriedCode !== '' && scanQueriedCode === (scanCode || '').trim();

  const stopScanStream = () => {
    const stream = streamRef.current;
    if (stream) {
      // 关闭弹窗/离开页面必须停轨，否则相机指示灯常亮。
      stream.getTracks().forEach((track) => track.stop());
      streamRef.current = null;
    }
    if (videoRef.current) videoRef.current.srcObject = null;
  };

  // 打开与关闭都清空上一次的录入/候选，避免二次打开看到陈旧结果（审计 Round 1 观察项）。
  const resetScanState = () => {
    setScanCode('');
    setScanKind('none');
    setScanCandidates([]);
    setScanTotal(0);
    setScanSelectedId('');
    setScanQuerying(false);
    // 结果基准一并清空 → 回到 idle，不再断言「未找到」（Round 3 Bug 1）。
    setScanQueriedCode('');
  };

  const handleOpenScanner = async () => {
    resetScanState();
    setScanCameraError('');
    setScanModalVisible(true);
    // Round 3 Bug 3：本次打开/关闭/重开各占一个会话号，只有最新会话可以接管相机流。
    scanSessionRef.current += 1;
    const session = scanSessionRef.current;
    if (!navigator.mediaDevices?.getUserMedia) {
      setScanCameraError('当前浏览器不支持相机预览，请手动输入');
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'environment' }
      });
      // Round 3 Bug 3：await 期间弹窗可能已被关闭（或被重新打开）——此时必须立刻停轨，
      // 既不得把流挂到已关闭的弹窗（相机指示灯常亮），也不得覆盖新会话的流（永久泄漏）。
      if (scanSessionRef.current !== session) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        // #2634：只保留相机预览作为辅助；自动识别需另立评估（qr-scanner 依赖未引入）。
      }
    } catch (error) {
      // 弹窗已关闭/已重开：丢弃这次失败，不改新会话的提示状态。
      if (scanSessionRef.current !== session) return;
      // 相机失败不得阻断录入与验收（D6）；文案走唯一解析出口，不直出异常对象。
      setScanCameraError('相机不可用（无权限或被占用），请手动输入');
      message.error(userFacingErrorMessage(error, '相机访问失败'));
    }
  };

  const handleCloseScan = () => {
    // Round 3 Bug 3：先作废在途会话（含正在等待权限弹窗的 getUserMedia），再停轨关窗。
    scanSessionRef.current += 1;
    stopScanStream();
    setScanModalVisible(false);
    resetScanState();
  };

  useEffect(() => () => {
    scanSessionRef.current += 1;
    stopScanStream();
  }, []);

  const handleScanQuery = async () => {
    const code = (scanCode || '').trim();
    if (!code) {
      message.error('请输入订单号或乐器序列号');
      return;
    }
    setScanQuerying(true);
    try {
      const resp = await api.get('/warehouse/orders', { params: { keyword: code, page: 1, pageSize: 20 } });
      if (resp && resp.code !== undefined && resp.code !== 20000) {
        // 失败时清空上一次的候选，避免旧结果与新错误并存。
        setScanKind('none');
        setScanCandidates([]);
        setScanTotal(0);
        setScanSelectedId('');
        // 查询失败 ≠ 0 命中：结果基准保持空，不弹「未找到匹配订单」（Round 3 Bug 1）。
        setScanQueriedCode('');
        // 结果分支走同一 L1–L5 解析出口，不直接外溢后端机器码（api.md §1.3）。
        message.error(resolveErrorMessage({ code: resp.code, message: resp.message }, '查询订单失败'));
        return;
      }
      const resolved = resolveScanCandidates(resp?.data?.list || [], code);
      setScanKind(resolved.kind);
      setScanCandidates(resolved.list);
      setScanTotal(resolved.total);
      setScanSelectedId(resolved.list.length === 1 ? String(resolved.list[0].id) : '');
      // 查询完成 → 记录「结果对应的录入值」，后续录入一改即失效（Round 3 Bug 1/2）。
      setScanQueriedCode(code);
    } catch (error) {
      // 查询失败只给中文可读文案：传输层 ApiError 透传中文化 message，ASCII 技术串回落兜底。
      setScanKind('none');
      setScanCandidates([]);
      setScanTotal(0);
      setScanSelectedId('');
      setScanQueriedCode('');
      message.error(userFacingErrorMessage(error, '查询订单失败'));
    } finally {
      setScanQuerying(false);
    }
  };

  const handleDamageAssessment = async (orderId) => {
    try {
      await api.put(`/warehouse/orders/${orderId}/damage`, damageAssessment);
      message.success("定损处理完成");
      setDamageModalVisible(false);
      fetchOrders();
    } catch (error) {
      message.error("定损处理失败");
    }
  };

  const [damageModalVisible, setDamageModalVisible] = useState(false);
  const [damageAssessment, setDamageAssessment] = useState({ damage_amount: 0, damage_description: '', notes: "" });
  const videoRef = useRef(null);
  const streamRef = useRef(null);

  const handleUpdateShipping = async (payload) => {
    const orderId = shipOrder && shipOrder.id;
    if (!orderId) {
      setShipError('未找到订单，请刷新后重试');
      return false;
    }
    setShippingSubmitting(true);
    setShipError('');
    try {
      const resp = await api.put(`/warehouse/orders/${orderId}/shipping`, payload);
      // #2563/#3266：404/409 由传输层返回对象（不抛），因此不能只看「没有异常」——
      // 只有 code=20000 才是真成功，否则把后端 message 留在对话框内并保持打开。
      if (!resp || resp.code !== 20000) {
        setShipError(resolveErrorMessage({ code: resp && resp.code, message: resp && resp.message }, '发货失败，请重试'));
        return false;
      }
      message.success('发货成功');
      setShipModalVisible(false);
      fetchOrders();
      return true;
    } catch (error) {
      // #1793 T5 / #3266：非静默——后端中文 message（含 40002 核身拒绝）回传到对话框。
      setShipError(userFacingErrorMessage(error, '发货失败，请重试'));
      return false;
    } finally {
      setShippingSubmitting(false);
    }
  };

  const openShipping = (record) => {
    setShipOrder(record);
    setShipError('');
    setShipModalVisible(true);
  };

  const closeShipping = () => {
    setShipModalVisible(false);
    setShipError('');
  };

  // #3267：确认收货 / 归还验收 = 单一录入弹窗（照片必填）+ 唯一提交出口。
  // `acceptance` 非空即弹窗打开；`closeScanOnSuccess` 保留「扫码弹窗成功后再关闭」语义。
  const [acceptance, setAcceptance] = useState(null);
  const [acceptanceError, setAcceptanceError] = useState('');
  const [acceptanceSubmitting, setAcceptanceSubmitting] = useState(false);

  const openAcceptance = (payload) => {
    setAcceptance(payload);
    setAcceptanceError('');
  };

  const closeAcceptance = () => {
    setAcceptance(null);
    setAcceptanceError('');
  };

  // #3567：确认收货契约仅需 delivered_at + photos（docs/spec/api/api.md §6.15），不再 prompt 序列号。
  const startDelivery = (record) => {
    openAcceptance({
      order: record,
      mode: 'delivery',
      decision: 'pass',
      closeScanOnSuccess: false,
    });
  };

  const startInspect = (record, decision, instrumentSn, closeScanOnSuccess) => {
    // #2634 / #3567：扫码路径显式传入 SN；行内操作优先用 record.instrument_sn，仅缺失时 prompt 兜底。
    let sn = resolveInspectInstrumentSn({
      explicitSn: instrumentSn,
      recordSn: record && record.instrument_sn,
    });
    if (!sn) {
      sn = (prompt('请输入乐器序列号:') || '').trim();
    }
    if (!sn) return false;
    openAcceptance({
      order: record,
      mode: 'inspect',
      decision,
      instrumentSn: sn,
      closeScanOnSuccess: !!closeScanOnSuccess,
    });
    return true;
  };

  const submitAcceptance = async (files, damageAmountYuan, notes, selectedDecision) => {
    const current = acceptance;
    if (!current || !current.order || !current.order.id) {
      setAcceptanceError('未找到订单，请刷新后重试');
      return false;
    }
    const isDeliveryRequest = current.mode === 'delivery';
    // #3820：弹窗内切换后的 decision 是提交与成功文案的唯一权威（缺省回退入口初始选择）。
    const effectiveDecision = isDeliveryRequest
      ? 'pass'
      : (selectedDecision === 'reject' || selectedDecision === 'pass'
        ? selectedDecision
        : (current.decision === 'reject' ? 'reject' : 'pass'));
    setAcceptanceSubmitting(true);
    setAcceptanceError('');
    try {
      // 先逐张上传；任一张失败即中止，绝不发出「部分照片 + 业务请求」的中间态。
      const uploadedUrls = [];
      for (const file of files) {
        const uploaded = await uploadToApi(file);
        uploadedUrls.push(uploaded && uploaded.url);
      }
      const photoUrls = collectPhotoUrls(uploadedUrls);
      if (photoUrls.length === 0) {
        setAcceptanceError('照片上传失败，请重试');
        return false;
      }

      const isDelivery = isDeliveryRequest;
      const body = isDelivery
        ? buildDeliveryBody({ deliveredAtIso: new Date().toISOString(), photoUrls })
        : buildReturnInspectBody({
          instrumentSn: current.instrumentSn,
          scanTimeIso: new Date().toISOString(),
          decision: effectiveDecision,
          photoUrls,
          damageAmountYuan,
          notes,
        });
      const path = isDelivery ? 'delivery' : 'return-inspect';
      const resp = await api.put(`/warehouse/orders/${current.order.id}/${path}`, body);
      // #2563/#3266：404/409 由传输层返回对象（不抛），只有 code=20000 才是真成功。
      // #3267 D6：失败文案必须回传后端中文 message，不得折叠成通用串。
      if (!resp || resp.code !== 20000) {
        setAcceptanceError(resolveErrorMessage(
          { code: resp && resp.code, message: resp && resp.message },
          '操作失败，请重试',
        ));
        return false;
      }

      let successText = '操作成功';
      if (isDelivery) {
        successText = '收货确认成功';
      } else if (effectiveDecision === 'pass') {
        const shortfall = resp.data && resp.data.shortfall_amount;
        if (typeof shortfall === 'number' && shortfall > 0) {
          successText = `已发起结算，待顾客补缴 ¥${formatCents(shortfall)}，补缴完成后订单自动完成`;
        } else {
          successText = '验收通过，结算退款已自动发起';
        }
      } else {
        successText = '已提交定损，等待顾客确认';
      }
      message.success(successText);
      setAcceptanceError('');
      setAcceptance(null);
      fetchOrders();
      if (current.closeScanOnSuccess) handleCloseScan();
      return true;
    } catch (error) {
      setAcceptanceError(userFacingErrorMessage(error, '操作失败，请重试'));
      return false;
    } finally {
      setAcceptanceSubmitting(false);
    }
  };

  const handleViewDetails = async (order) => {
    try {
      const data = await api.get(`/orders/${order.id}`);
      setSelectedOrder(data?.data);
      setDetailModalVisible(true);
    } catch (error) {
      console.error('Failed to fetch order details:', error);
      message.error('获取详情失败');
    }
  };

  const getStatusConfig = (status) => {
    // #1965：状态中文全集（含下单/取消/逾期/押金等仓库域全状态）
    const configMap = {
      'reserved': { text: '待支付', color: 'default' },
      'paid': { text: '待发货', color: 'orange' },
      'pending_shipment': { text: '待发货', color: 'orange' },
      'shipped': { text: '运输中', color: 'blue' },
      'in_lease': { text: '已送达', color: 'green' },
      'returning': { text: '归还申请', color: 'orange' },
      'in_store': { text: '归还完成', color: 'green' },
      'deposit_refunding': { text: '结算处理中', color: 'gold' },
      'completed': { text: '已完成', color: 'green' },
      'cancelled': { text: '已取消', color: 'default' },
      'expired': { text: '已逾期', color: 'red' },
      'pending_damage_response': { text: '损坏待响应', color: 'volcano' },
      'damage_appealing': { text: '损坏申诉中', color: 'red' },
      'maintenance': { text: '维修中', color: 'red' }
    };
    return configMap[status] || { text: status, color: 'default' };
  };

  const getStepStatus = (status) => {
    const stepMap = {
      'paid': 0,
      'shipped': 1,
      'in_lease': 2,
      'returning': 2,
      'in_store': 4,
      'maintenance': 3
    };
    return stepMap[status] || 0;
  };

  const columns = [
    {
      title: '订单号',
      dataIndex: 'order_no',
      key: 'order_no',
      render: (no, record) => (
        <Tooltip title={record.id}>
          <span style={{ fontFamily: 'monospace', fontSize: 12 }}>{no || record.id?.slice(0, 8) || '-'}</span>
        </Tooltip>
      )
    },
    {
      title: '乐器',
      key: 'instrument',
      render: (_, r) => (
        <span>{r.instrument_name || r.instrument_category || '-'}{r.instrument_sn ? `（${r.instrument_sn}）` : ''}</span>
      )
    },
    {
      title: '客户',
      key: 'customer',
      render: (_, r) => <span>{r.user_name || '-'}{r.user_phone ? `（${r.user_phone}）` : ''}</span>
    },
    {
      title: '状态',
      dataIndex: 'status',
      key: 'status',
      render: (status, record) => (
        <Space direction="vertical" size={2}>
          <Tag color={getStatusConfig(status).color}>{getStatusConfig(status).text}</Tag>
          {/* #1793 T5: 待发货订单核身角标（仅聚合状态，无敏感字段） */}
          {status === 'paid' && record.user_id_verify_status && record.user_id_verify_status !== 'verified' && (
            <Tag color={record.user_id_verify_status === 'pending_review' ? 'orange' : 'red'}>
              {record.user_id_verify_status === 'pending_review' ? '审核中' : '未核身'}
            </Tag>
          )}
        </Space>
      )
    },
    {
      title: '物流信息',
      dataIndex: 'tracking_number',
      key: 'tracking',
      render: (tracking, record) => (
        tracking ? (
          <span>{record.courier_company}: {tracking}</span>
        ) : '-'
      )
    },
    {
      title: '操作',
      key: 'action',
      render: (_, record) => (
        <Space>
          <Button 
            size="small" 
            icon={<EyeOutlined />} 
            onClick={() => handleViewDetails(record)}
          >
            详情
          </Button>
          {record.status === 'paid' && (
            <Tooltip title={record.user_id_verify_status && record.user_id_verify_status !== 'verified' ? '用户未完成实名核身，请联系平台运营完成审核' : ''}>
              <Button 
                size="small" 
                icon={<TruckOutlined />}
                disabled={!!(record.user_id_verify_status && record.user_id_verify_status !== 'verified')}
                onClick={() => openShipping(record)}
              >
                发货
              </Button>
            </Tooltip>
          )}
          {record.status === 'shipped' && (
              <Button 
                size="small"
                icon={<CheckCircleOutlined />}
                onClick={() => startDelivery(record)}
              >
                确认收货
              </Button>
          )}
          {record.status === 'returning' && (
            <>
              <Button 
                size="small" 
                type="primary"
                onClick={() => startInspect(record, 'pass', record.instrument_sn)}
              >
                无损坏
              </Button>
              <Button 
                size="small" 
                danger
                onClick={() => startInspect(record, 'reject', record.instrument_sn)}
              >
                有损坏
              </Button>
            </>
          )}
        </Space>
      )
    }
  ];

  return (
    <div className="p-6">
      <Card>
        <div className="flex justify-between items-center mb-6">
          <Title level={2}>库管工作台</Title>
          <Space>
            <Select
              placeholder="筛选状态"
              value={statusFilter}
              onChange={(v) => { setStatusFilter(v); setPage(1); }}
              allowClear
              style={{ width: 120 }}
              options={[
                { label: '待发货', value: 'paid' },
                { label: '运输中', value: 'shipped' },
                { label: '已送达', value: 'in_lease' },
                { label: '归还申请', value: 'returning' }
              ]}
            />
        <Input.Search placeholder="订单号 / SN / 客户姓名 / 电话" style={{ width: 260, marginLeft: 8 }} allowClear onSearch={(v) => { setKeyword(v); setPage(1); }} />
            <Button icon={<QrcodeOutlined />} onClick={handleOpenScanner}>扫码验收</Button>
            <Button onClick={fetchOrders}>刷新</Button>
            <RangePicker value={exportRange} onChange={(dates) => setExportRange(dates || [])} style={{ marginLeft: 8 }} />
            <Button icon={<DownloadOutlined />} onClick={handleExportAll}>导出全部订单</Button>
          </Space>
        </div>

        <Table
          columns={columns}
          dataSource={orders}
          loading={loading}
          rowKey="id"
          pagination={{
            current: page, pageSize, total, showSizeChanger: true,
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => { setPage(p); setPageSize(ps); },
          }}
        />
      </Card>

      {/* 详情弹窗 */}
      <Modal
        title="订单详情"
        open={detailModalVisible}
        onCancel={() => setDetailModalVisible(false)}
        footer={[
          <Button key="close" onClick={() => setDetailModalVisible(false)}>
            关闭
          </Button>
        ]}
        width={700}
        destroyOnClose
      >
        {selectedOrder && (
          <div>
            <Steps
              current={getStepStatus(selectedOrder.status)}
              className="mb-6"
              items={[
                { title: '待发货' },
                { title: '运输中' },
                { title: '已送达' },
                { title: '验收' },
                { title: '完成' }
              ]}
            />

            <Descriptions bordered column={2} className="mb-4">
              <Descriptions.Item label="订单号">{selectedOrder.id?.slice(0, 8)}</Descriptions.Item>
              <Descriptions.Item label="状态">
                <Tag color={getStatusConfig(selectedOrder.status).color}>
                  {getStatusConfig(selectedOrder.status).text}
                </Tag>
              </Descriptions.Item>
              <Descriptions.Item label="乐器">{selectedOrder.instrument_name || '-'}</Descriptions.Item>
              <Descriptions.Item label="客户">{selectedOrder.user_name || '-'}</Descriptions.Item>
              <Descriptions.Item label="快递公司">{selectedOrder.courier_company || '-'}</Descriptions.Item>
              <Descriptions.Item label="物流单号">{selectedOrder.tracking_number || '-'}</Descriptions.Item>
              {selectedOrder.shipped_at && (
                <Descriptions.Item label="发货时间">{formatBeijingDateTimeShort(selectedOrder.shipped_at)}</Descriptions.Item>
              )}
              {selectedOrder.delivered_at && (
                <Descriptions.Item label="送达时间">{formatBeijingDateTimeShort(selectedOrder.delivered_at)}</Descriptions.Item>
              )}
              {selectedOrder.transit_info && (
                <Descriptions.Item label="中转地址" span={2}>
                  <div className="bg-blue-50 p-2 rounded">
                    <div>{selectedOrder.transit_info.address}</div>
                    <div>电话: {selectedOrder.transit_info.phone}</div>
                  </div>
                </Descriptions.Item>
              )}
            </Descriptions>
          </div>
        )}
      </Modal>

      {/* 扫码验收 Modal（#2634：手动录入定位 + 复用列表验收动作；相机仅作辅助） */}
      <Modal
        title="扫码验收"
        open={scanModalVisible}
        onCancel={handleCloseScan}
        footer={[
          <Button key="close" onClick={handleCloseScan}>
            关闭
          </Button>
        ]}
        width={640}
      >
        <Space direction="vertical" style={{ width: '100%' }} size="middle">
          <Alert
            type="info"
            showIcon
            message="暂不支持自动识别，请手动输入订单号或乐器序列号"
          />
          {scanCameraError && <Alert type="warning" showIcon message={scanCameraError} />}
          <video
            ref={videoRef}
            style={{
              width: '100%',
              maxWidth: '400px',
              border: '2px dashed #ddd',
              borderRadius: '8px',
              display: scanCameraError ? 'none' : 'block',
            }}
            autoPlay
            muted
            playsInline
          />
          <Space.Compact style={{ width: '100%' }}>
            <Input
              placeholder="输入订单号或乐器序列号"
              value={scanCode}
              onChange={(e) => setScanCode(e.target.value)}
              onPressEnter={handleScanQuery}
              allowClear
            />
            <Button type="primary" loading={scanQuerying} onClick={handleScanQuery}>
              查询并定位
            </Button>
          </Space.Compact>
          {scanResultsCurrent && scanKind === 'fuzzy' && (
            <Alert type="warning" showIcon message="未精确匹配，以下为相近订单，请确认" />
          )}
          {/* Round 3 审计 Bug 1：只有「一次查询返回 0 命中」才允许断言「未找到」；
              尚未查询 / 正在输入（idle）时不得出现该断言。 */}
          {scanResultsCurrent && scanKind === 'none' && scanCandidates.length === 0 && !scanQuerying && (
            <Alert type="error" showIcon message="未找到匹配订单，请确认订单号或乐器序列号" />
          )}
          {/* Round 3 审计 Bug 2：查询后修改了录入内容 → 旧候选/摘要/动作作废，明确提示重新查询。 */}
          {scanQueriedCode !== '' && !scanResultsCurrent && !scanQuerying && (
            <Alert type="warning" showIcon message="录入内容已变更，请重新「查询并定位」后再验收" />
          )}
          {scanResultsCurrent && scanCandidates.length > 1 && (
            <Select
              style={{ width: '100%' }}
              placeholder="选择匹配到的订单"
              value={scanSelectedId || undefined}
              onChange={(v) => setScanSelectedId(String(v))}
              options={scanCandidates.map((o) => ({
                value: String(o.id),
                label: `${o.order_no || '-'} · ${o.instrument_sn || '-'} · ${getStatusConfig(o.status).text}`,
              }))}
            />
          )}
          {scanResultsCurrent && scanTotal > SCAN_CANDIDATE_LIMIT && (
            <Alert
              type="info"
              showIcon
              message={`匹配到 ${scanTotal} 条，仅列出前 ${SCAN_CANDIDATE_LIMIT} 条`}
            />
          )}
          {(() => {
            // Round 3 审计 Bug 2：摘要与三个动作只对「当前录入对应的一次查询结果」生效，
            // 录入变更后立即隐藏（防止对上一个订单执行收货/验收）。
            if (!scanResultsCurrent) return null;
            const scanOrder = scanCandidates.find((o) => String(o.id) === String(scanSelectedId))
              || (scanCandidates.length === 1 ? scanCandidates[0] : null);
            if (!scanOrder) return null;
            const scanSn = (scanOrder.instrument_sn || '').trim();
            const hasSn = scanSn !== '';
            const statusCfg = getStatusConfig(scanOrder.status);
            return (
              <div className="bg-gray-50 p-3 rounded">
                <Descriptions column={1} size="small" bordered>
                  <Descriptions.Item label="订单号">{scanOrder.order_no || '-'}</Descriptions.Item>
                  <Descriptions.Item label="状态">
                    <Tag color={statusCfg.color}>{statusCfg.text}</Tag>
                  </Descriptions.Item>
                  <Descriptions.Item label="乐器 / 序列号">
                    {scanOrder.instrument_name || '-'} / {scanSn || '-'}
                  </Descriptions.Item>
                  <Descriptions.Item label="客户">{scanOrder.user_name || '-'}</Descriptions.Item>
                </Descriptions>
                <Space className="mt-3">
                  {/* #2667：#3267 起 delivery 契约只含 delivered_at + photos
                      （backend/handlers/warehouse.go），SN 与「确认收货」无关 →
                      不再以 SN 作为该动作的前置，避免缺 SN 的 shipped 单出现恒灰按钮死端。 */}
                  {scanOrder.status === 'shipped' && (
                    <Button
                      type="primary"
                      onClick={() => {
                        openAcceptance({
                          order: scanOrder,
                          mode: 'delivery',
                          decision: 'pass',
                          closeScanOnSuccess: true,
                        });
                      }}
                    >
                      确认收货
                    </Button>
                  )}
                  {scanOrder.status === 'returning' && (
                    <>
                      <Tooltip title={hasSn ? '' : '缺少乐器序列号，请在列表行补录后验收'}>
                        <Button
                          type="primary"
                          disabled={!hasSn}
                          onClick={() => startInspect(scanOrder, 'pass', scanSn, true)}
                        >
                          无损坏
                        </Button>
                      </Tooltip>
                      <Tooltip title={hasSn ? '' : '缺少乐器序列号，请在列表行补录后验收'}>
                        <Button
                          danger
                          disabled={!hasSn}
                          onClick={() => startInspect(scanOrder, 'reject', scanSn, true)}
                        >
                          有损坏
                        </Button>
                      </Tooltip>
                    </>
                  )}
                  {['shipped', 'returning'].indexOf(scanOrder.status) === -1 && (
                    <>
                      <Alert type="info" showIcon message={`当前状态「${statusCfg.text}」无需验收`} />
                      <Button
                        onClick={() => {
                          handleCloseScan();
                          handleViewDetails(scanOrder);
                        }}
                      >
                        查看详情
                      </Button>
                    </>
                  )}
                </Space>
              </div>
            );
          })()}
        </Space>
      </Modal>

      {/* 发货表单（#3266：取代连弹 3 次原生 prompt） */}
      <ShippingModal
        open={shipModalVisible}
        order={shipOrder}
        submitting={shippingSubmitting}
        errorMessage={shipError}
        onSubmit={handleUpdateShipping}
        onCancel={closeShipping}
      />

      {/* 收货 / 归还验收（#3267：照片必填 → 上传 → 提交；拒绝必须填赔偿金额） */}
      <OrderAcceptanceModal
        open={!!acceptance}
        mode={acceptance ? acceptance.mode : 'delivery'}
        decision={acceptance ? acceptance.decision : 'pass'}
        orderNo={acceptance && acceptance.order ? (acceptance.order.order_no || acceptance.order.id || '') : ''}
        instrumentSn={acceptance ? resolveInspectInstrumentSn({
          explicitSn: acceptance.instrumentSn,
          recordSn: acceptance.order && acceptance.order.instrument_sn,
        }) : ''}
        submitting={acceptanceSubmitting}
        errorMessage={acceptanceError}
        onSubmit={submitAcceptance}
        onCancel={closeAcceptance}
      />

      {/* Damage Assessment Modal */}
      <Modal
        title="定损处理"
        open={damageModalVisible}
        onCancel={() => setDamageModalVisible(false)}
        onOk={() => {
          const orderId = selectedOrder?.id;
          if (orderId) handleDamageAssessment(orderId);
        }}
        okText="提交定损"
      >
        <div className="space-y-4">
          <div>
            <div className="text-sm font-semibold mb-2">定损金额:</div>
            <Input 
              type="number" 
              prefix="¥"
              value={damageAssessment.damage_amount}
              onChange={(e) => setDamageAssessment({...damageAssessment, damage_amount: parseFloat(e.target.value)})}
              placeholder="请输入定损金额"
            />
          </div>
          <div>
            <div className="text-sm font-semibold mb-2">损坏描述:</div>
            <Input.TextArea
              rows={2}
              value={damageAssessment.damage_description}
              onChange={(e) => setDamageAssessment({...damageAssessment, damage_description: e.target.value})}
              placeholder="请描述损坏情况..."
            />
          </div>
          <div>
            <div className="text-sm font-semibold mb-2">备注:</div>
            <Input.TextArea
              rows={2}
              value={damageAssessment.notes}
              onChange={(e) => setDamageAssessment({...damageAssessment, notes: e.target.value})}
              placeholder="其他备注..."
            />
          </div>
        </div>
      </Modal>
    </div>
  );
}
