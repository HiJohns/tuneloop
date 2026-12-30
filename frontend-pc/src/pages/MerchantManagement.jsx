import { useEffect, useRef, useState } from 'react';
import { useNavigate, useParams, useLocation } from 'react-router-dom';
import { Alert, Card, Table, Button, Form, Input, Select, Switch, message, Space, Popconfirm, Tag, InputNumber, Tabs, Descriptions, Empty } from 'antd';
import { PlusOutlined, DeleteOutlined } from '@ant-design/icons';
import api from '../services/api';
import { formatBeijingDate } from '../utils/date';
import MerchantMemberManagement from '../components/MerchantMemberManagement';
import { userFacingErrorMessage } from '../services/apiError';
import FormConflictAlert from '../components/FormConflictAlert';
import { conflictText, isBusinessCorrectableConflict } from '../utils/formConflict';
import { isBusinessSuccess } from '../utils/responseCodes';
import { pendingActivationNotice } from '../utils/deferredRoles';
// #3781：分账比例/启用开关文案的唯一来源（页面不重复字面量与边界）。
import {
  SETTLEMENT_RATIO_MIN,
  SETTLEMENT_RATIO_MAX,
  SETTLEMENT_RATIO_REQUIRED_MESSAGE,
  SETTLEMENT_ENABLED_HINT,
  settlementRatioValidatorRule,
  SETTLEMENT_RECEIVER_TYPE_MERCHANT,
  SETTLEMENT_RECEIVER_TYPE_PERSONAL,
  SETTLEMENT_RECEIVER_OPTION_LABELS,
  SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE,
  settlementReceiverAuthStatusMessage,
  personalReceiverAuthError,
  buildSettlementPayload,
} from '../utils/settlementForm';
// #3319：创建失败 ≠ 未创建。失败后先 best-effort 核对服务端结果，命中同名则给
// 「已创建 + 查看该商户」，核对失败且原失败为传输层/5xx 则给「结果未知 + 刷新列表核对」。
import {
  findCreatedMerchant,
  createFailureNotice,
  isAmbiguousCreateFailure,
  MERCHANT_PAGE_SIZE,
} from '../utils/createOutcome';
// #3330：删除 / 分账保存失败 ≠ 未执行（与 #3319 同源缺口）。失败后先 best-effort 核对
// 服务端结果：「已执行」→ 刷新/重读 + toast；「结果未知」→ 页面级持久提示 + 恢复按钮。
import {
  classifyDeleteProbe,
  classifySettlementProbe,
  createOperationNotice,
  DELETE_APPLIED_NOTICE,
  DELETE_UNKNOWN_NOTICE,
  SETTLEMENT_APPLIED_NOTICE,
  SETTLEMENT_UNKNOWN_NOTICE,
} from '../utils/operationOutcome';

// #2489 Rev.9 D9：列表视图（删除这类无输入可改的动作）不做常驻提示，
// 用停留 30 秒的 toast 呈现；表单/弹窗仍用 FormConflictAlert 常驻。
const LIST_TOAST_SECONDS = 30;

const MerchantManagement = () => {
  const navigate = useNavigate();
  const { id } = useParams();
  const location = useLocation();
  // #2546 D13：商户管理员（本商户 OWNER/ADMIN）只读本商户；平台专属写操作隐藏。
  const businessRole = localStorage.getItem('user_business_role') || '';
  const isMerchantAdmin = businessRole === 'merchant_admin';
  const [merchants, setMerchants] = useState([]);
  // #2154：服务端分页
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(20);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(false);
  const [editingMerchant, setEditingMerchant] = useState(null);
  const [merchantType, setMerchantType] = useState('full');
  const [settlementMerchant, setSettlementMerchant] = useState(null);
  const [settlementForm] = Form.useForm();
  const [settlementLoading, setSettlementLoading] = useState(false);
  // #3817：个人接收方扫码授权状态（页面仅消费固定中文文案，不渲染原始 openid）。
  const [settlementReceiverType, setSettlementReceiverType] = useState(SETTLEMENT_RECEIVER_TYPE_MERCHANT);
  const [receiverAuthState, setReceiverAuthState] = useState(null);
  const [receiverAuthError, setReceiverAuthError] = useState('');
  const [receiverAuthLoading, setReceiverAuthLoading] = useState(false);
  const [savedPersonalReceiver, setSavedPersonalReceiver] = useState(null);
  const receiverAuthPollRef = useRef(null);
  const receiverAuthSeqRef = useRef(0);
  const [selectedMerchant, setSelectedMerchant] = useState(null);
  const [viewMode, setViewMode] = useState('detail'); // 'detail' | 'form'
  const [formMode, setFormMode] = useState('create'); // 'create' | 'edit'
  const [form] = Form.useForm();
  const [saving, setSaving] = useState(false);
  // #2489（沿用 #2480 D8）：业务可纠正冲突用表单内持久提示，不用 3 秒 toast。
  // 409 语义由后端（#2459 IAM 优先 + namespace 唯一）决定，本页只消费共享判定，不自写 code 白名单。
  const [formConflict, setFormConflict] = useState('');
  const [settlementConflict, setSettlementConflict] = useState('');
  // #3319：创建失败后的结果核对结论（null | { status, text, merchantId }）。
  // 页面级持久提示，跨 viewMode 常驻（表单视图会接管列表区，用户原本看不到列表）。
  const [createOutcome, setCreateOutcome] = useState(null);
  // #3330：删除 / 分账保存失败后的「结果未知」结论（null | { source, status, text }）。
  // 与 createOutcome 同形态的页面级持久提示，带恢复按钮（不自动跳转）。
  const [operationOutcome, setOperationOutcome] = useState(null);

  useEffect(() => {
    fetchMerchants();
  }, [page, pageSize]);

  // #3817：组件卸载时清理个人接收方授权轮询定时器。
  useEffect(() => () => {
    receiverAuthSeqRef.current += 1;
    if (receiverAuthPollRef.current) {
      clearInterval(receiverAuthPollRef.current);
      receiverAuthPollRef.current = null;
    }
  }, []);

  // Sync URL → state (detail or create form)
  useEffect(() => {
    const params = new URLSearchParams(location.search);
    if (location.pathname === '/merchants/new') {
      setViewMode('form');
      setFormMode('create');
      setEditingMerchant(null);
      form.resetFields();
      setMerchantType('full');
    } else if (params.get('mode') === 'edit' && id) {
      setViewMode('form');
      setFormMode('edit');
      const found = merchants.find(m => m.id === id);
      if (found) {
        setEditingMerchant(found);
        form.setFieldsValue(found);
        setMerchantType(found.merchant_type || 'full');
      }
    } else if (id) {
      setViewMode('detail');
      setFormMode('create');
      const found = merchants.find(m => m.id === id);
      if (found) setSelectedMerchant(found);
    } else {
      setViewMode('detail');
      setSelectedMerchant(null);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id, location.pathname, location.search]);

  const fetchMerchants = async (opts = {}) => {
    // #3319 D5：opts.page / opts.pageSize 显式覆盖当前分页（结果核对固定 page=1）；
    // 既有 useEffect([page, pageSize]) 调用点行为不变。返回 list 供核对/恢复入口复用，
    // 失败返回 null（不抛错）。
    const targetPage = opts.page ?? page;
    const targetPageSize = opts.pageSize ?? pageSize;
    setLoading(true);
    try {
      const response = await api.get('/merchants', { params: { page: targetPage, pageSize: targetPageSize } });
      const list = response?.data?.list || [];
      setMerchants(list);
      setTotal(response?.data?.total || 0); // #2154
      return list;
    } catch (error) {
      message.error('获取商户列表失败');
      console.error('Fetch error:', error);
      return null;
    } finally {
      setLoading(false);
    }
  };

  // #3319：best-effort 核对「上一次提交是否其实已创建」。永不抛错。
  const reconcileCreatedMerchant = async (submittedName) => {
    try {
      const response = await api.get('/merchants', { params: { page: 1, pageSize: MERCHANT_PAGE_SIZE } });
      if (!isBusinessSuccess(response)) return { found: null, reconcileFailed: true };
      return { found: findCreatedMerchant(response?.data?.list, submittedName), reconcileFailed: false };
    } catch (error) {
      // 红线：核对失败不得静默吞错——留痕后降级为「核对失败」，由调用方决定提示形态。
      console.error('Reconcile error:', error);
      return { found: null, reconcileFailed: true };
    }
  };

  // #3319：失败处理的唯一入口（编辑路径零行为变化，创建路径先核对再提示）。
  const reportSubmitFailure = async ({ values, failureText, ambiguous, error, asConflict }) => {
    // 与 handleSubmit 选 POST/PUT 的谓词同一口径：只有「编辑模式且有目标商户」才算编辑。
    const isEditMode = formMode === 'edit' && Boolean(editingMerchant);
    if (isEditMode) {
      if (asConflict) setFormConflict(failureText);
      else message.error(failureText);
      return;
    }

    const { found, reconcileFailed } = await reconcileCreatedMerchant(values?.name);
    if (found) {
      // Rev 2 / D14：刷新第 1 页的同时同步分页 state，否则列表是第 1 页数据而
      // Table 的 current 仍是旧页（翻页后内容与页码不一致）。
      await fetchMerchants({ page: 1 });
      setPage(1);
    }

    const notice = createFailureNotice({
      found,
      reconcileFailed,
      ambiguous,
      error,
      fallback: failureText,
      failureText,
    });
    if (notice.status === 'failed') {
      if (asConflict) setFormConflict(notice.text);
      else message.error(notice.text);
      return;
    }
    // 结果已判定（created / unknown）：撤掉「商户名已存在」这类旧文案，改挂页面级持久提示。
    setFormConflict('');
    setCreateOutcome(notice);
  };

  // #3319 D8：恢复入口不做自动跳转——命中后刷新列表并进入该商户详情，由用户点击触发。
  const openCreatedMerchant = async () => {
    const outcome = createOutcome;
    setCreateOutcome(null);
    const list = await fetchMerchants({ page: 1 });
    setPage(1);
    const target = outcome?.merchantId && Array.isArray(list)
      ? list.find((item) => String(item?.id) === outcome.merchantId)
      : null;
    if (target) {
      setSelectedMerchant(target);
      setViewMode('detail');
      navigate('/merchants/' + target.id);
      return;
    }
    setViewMode('detail');
    navigate('/merchants');
  };

  const openMerchantListForCheck = async () => {
    setCreateOutcome(null);
    setOperationOutcome(null);
    await fetchMerchants({ page: 1 });
    setPage(1);
    setViewMode('detail');
    navigate('/merchants');
  };

  // #3330：分账「结果未知」的恢复入口——重新读取服务端配置（由用户点击触发，D9）。

  const handleCreate = () => {
    navigate('/merchants/new');
  };

  const handleEdit = (record) => {
    setEditingMerchant(record);
    setViewMode('form');
    setFormMode('edit');
    form.setFieldsValue(record);
    setMerchantType(record.merchant_type || 'full');
    navigate('/merchants/' + record.id + '?mode=edit');
  };

  const handleBackToList = () => {
    setSelectedMerchant(null);
    navigate('/merchants');
  };

  // #3330：best-effort 核对「上一次删除是否其实已执行」。永不抛错。
  const reconcileDelete = async (merchantId) => {
    try {
      const response = await api.get(`/merchants/${merchantId}`);
      return classifyDeleteProbe(response);
    } catch (error) {
      // 红线：核对失败不得静默吞错——留痕后降级为「核对失败」，由调用方决定提示形态。
      console.error('Delete reconcile error:', error);
      return { state: 'unknown', probeFailed: true };
    }
  };

  // #3330：删除失败处理的唯一入口（handleDelete 的两条失败分支都委托它）。
  const reportDeleteFailure = async ({ merchantId, failureText, ambiguous }) => {
    const { state } = await reconcileDelete(merchantId);
    const notice = createOperationNotice({
      state,
      ambiguous,
      failureText,
      appliedText: DELETE_APPLIED_NOTICE,
      unknownText: DELETE_UNKNOWN_NOTICE,
    });
    if (notice.status === 'applied') {
      // D8：已执行按成功收口——toast + 刷新列表核对（不做自动前置跳转）。
      message.success(notice.text, LIST_TOAST_SECONDS);
      await fetchMerchants();
      if (selectedMerchant?.id === merchantId) {
        setSelectedMerchant(null);
        navigate('/merchants');
      }
      return;
    }
    if (notice.status === 'unknown') {
      setOperationOutcome({ source: 'delete', status: 'unknown', text: notice.text });
      return;
    }
    // D4：核对确认未执行 / 明确 4xx → 既有失败文案口径不变（#2489 D9 30 秒 toast）。
    message.error(notice.text, LIST_TOAST_SECONDS);
  };

  const handleDelete = async (merchantId) => {
    setOperationOutcome(null); // #3330：新一轮操作清空上一轮的结果核对结论
    try {
      const resp = await api.delete(`/merchants/${merchantId}`);
      // #2489 Rev.9：DELETE 的真实契约是 40400（商户不存在）/ 40002（还有网点或未完成订单）。
      // 传输层（#2563）对 404/409 返回对象而不抛错 —— 不判 code 就会「假成功」。
      if (resp && resp.code !== 20000) {
        const failureText = isBusinessCorrectableConflict(resp) ? conflictText(resp, '删除商户失败') : (resp.message || '删除商户失败');
        await reportDeleteFailure({ merchantId, failureText, ambiguous: false });
        return;
      }
      message.success('商户删除成功');
      fetchMerchants();
      if (selectedMerchant?.id === merchantId) {
        setSelectedMerchant(null);
        navigate('/merchants');
      }
    } catch (error) {
      // 400 族由传输层抛 ApiError（code/message 挂在 error 上，无 response 属性）。
      const failureText = isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : userFacingErrorMessage(error, '删除商户失败');
      await reportDeleteFailure({ merchantId, failureText, ambiguous: isAmbiguousCreateFailure(error) });
    }
  };

  // #3817：个人接收方扫码授权面板的创建/轮询/清理唯一实现。
  const stopReceiverAuthPolling = () => {
    receiverAuthSeqRef.current += 1;
    if (receiverAuthPollRef.current) {
      clearInterval(receiverAuthPollRef.current);
      receiverAuthPollRef.current = null;
    }
  };

  const startReceiverAuthPolling = (merchantId, authId) => {
    stopReceiverAuthPolling();
    const seq = receiverAuthSeqRef.current;
    const poll = async () => {
      if (seq !== receiverAuthSeqRef.current) return;
      try {
        const resp = await api.get(`/admin/merchant/${merchantId}/settlement/receiver-auth/${authId}`);
        if (seq !== receiverAuthSeqRef.current) return;
        if (!resp || !resp.data || Number(resp.code) !== 20000) {
          stopReceiverAuthPolling();
          setReceiverAuthState((prev) => ({ ...(prev || { authId }), authId, status: 'poll_failed' }));
          setReceiverAuthError(SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE);
          return;
        }
        const nextStatus = resp.data.status;
        setReceiverAuthState((prev) => ({
          ...(prev || { authId }),
          authId,
          status: nextStatus,
          receiverName: resp.data.receiver_name || (prev && prev.receiverName) || '',
          receiverAccountMasked: resp.data.receiver_account_masked || (prev && prev.receiverAccountMasked) || '',
        }));
        if (nextStatus === 'authorized') {
          stopReceiverAuthPolling();
          setReceiverAuthError('');
          settlementForm.setFieldsValue({ receiver_auth_id: authId, keep_existing_receiver: false });
        } else if (nextStatus === 'expired' || nextStatus === 'cancelled') {
          stopReceiverAuthPolling();
          setReceiverAuthError(settlementReceiverAuthStatusMessage(nextStatus));
        } else {
          setReceiverAuthError('');
        }
      } catch {
        if (seq !== receiverAuthSeqRef.current) return;
        stopReceiverAuthPolling();
        setReceiverAuthState((prev) => ({ ...(prev || { authId }), authId, status: 'poll_failed' }));
        setReceiverAuthError(SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE);
      }
    };
    receiverAuthPollRef.current = setInterval(poll, 2000);
  };

  const startReceiverAuth = async (merchantId) => {
    if (!merchantId) return;
    stopReceiverAuthPolling();
    const seq = receiverAuthSeqRef.current;
    setReceiverAuthError('');
    setReceiverAuthLoading(true);
    setSavedPersonalReceiver(null);
    settlementForm.setFieldsValue({ receiver_auth_id: '', keep_existing_receiver: false });
    try {
      const resp = await api.post(`/admin/merchant/${merchantId}/settlement/receiver-auth`);
      if (seq !== receiverAuthSeqRef.current) return;
      if (resp && resp.code === 20000 && resp.data && resp.data.auth_id) {
        const authId = resp.data.auth_id;
        setReceiverAuthState({
          authId,
          status: resp.data.status || 'pending',
          wxacodeBase64: resp.data.wxacode_base64 || '',
          receiverName: resp.data.receiver_name || '',
          receiverAccountMasked: resp.data.receiver_account_masked || '',
          expiresAt: resp.data.expires_at || null,
        });
        startReceiverAuthPolling(merchantId, authId);
      } else {
        setReceiverAuthState({ status: 'create_failed', wxacodeBase64: '' });
        setReceiverAuthError(settlementReceiverAuthStatusMessage('create_failed'));
      }
    } catch (error) {
      if (seq !== receiverAuthSeqRef.current) return;
      setReceiverAuthState({ status: 'create_failed', wxacodeBase64: '' });
      setReceiverAuthError(settlementReceiverAuthStatusMessage('create_failed'));
    } finally {
      setReceiverAuthLoading(false);
    }
  };

  const handleSettlementValuesChange = (changed) => {
    if (settlementConflict) setSettlementConflict('');
    if (!Object.prototype.hasOwnProperty.call(changed, 'receiver_type')) return;
    const nextType = changed.receiver_type;
    setSettlementReceiverType(nextType);
    stopReceiverAuthPolling();
    setReceiverAuthError('');
    setReceiverAuthState(null);
    settlementForm.setFieldsValue({ receiver_auth_id: '', keep_existing_receiver: false });
    if (nextType === SETTLEMENT_RECEIVER_TYPE_PERSONAL) {
      if (savedPersonalReceiver) {
        settlementForm.setFieldsValue({ keep_existing_receiver: true });
      } else if (settlementMerchant?.id) {
        startReceiverAuth(settlementMerchant.id);
      }
    }
  };

  const restartReceiverAuth = () => {
    if (!settlementMerchant?.id) return;
    setSavedPersonalReceiver(null);
    settlementForm.setFieldsValue({ receiver_auth_id: '', keep_existing_receiver: false });
    startReceiverAuth(settlementMerchant.id);
  };

  const openSettlement = async (record) => {
    setSettlementMerchant(record);
    stopReceiverAuthPolling();
    setSettlementReceiverType(SETTLEMENT_RECEIVER_TYPE_MERCHANT);
    setReceiverAuthState(null);
    setReceiverAuthError('');
    setReceiverAuthLoading(false);
    setSavedPersonalReceiver(null);
    settlementForm.setFieldsValue({ receiver_auth_id: '', keep_existing_receiver: false });
    setSettlementLoading(true);
    try {
      const resp = await api.get(`/admin/merchant/${record.id}/settlement`)
      if (resp.code === 20000 && resp.data) {
        const data = resp.data
        settlementForm.setFieldsValue(data)
        setSettlementReceiverType(data.receiver_type || SETTLEMENT_RECEIVER_TYPE_MERCHANT)
        if (data.receiver_type === SETTLEMENT_RECEIVER_TYPE_PERSONAL) {
          setSavedPersonalReceiver({
            receiverName: data.receiver_name || '微信用户',
            receiverAccountMasked: data.receiver_account_masked || '',
          })
          settlementForm.setFieldsValue({
            receiver_account: '',
            receiver_auth_id: '',
            keep_existing_receiver: true,
          })
        } else {
          settlementForm.setFieldsValue({ receiver_auth_id: '', keep_existing_receiver: false })
        }
      } else {
        settlementForm.resetFields()
        setSettlementReceiverType(SETTLEMENT_RECEIVER_TYPE_MERCHANT)
      }
    } catch {
      settlementForm.resetFields()
      setSettlementReceiverType(SETTLEMENT_RECEIVER_TYPE_MERCHANT)
    }
    setSettlementLoading(false)
  };

  // #3330：分账「结果未知」的恢复入口——重新读取服务端配置（由用户点击触发，D9）。
  const reopenSettlementConfig = async () => {
    setOperationOutcome(null);
    if (settlementMerchant?.id) await openSettlement(settlementMerchant);
  };

  // #3330：best-effort 核对「上一次分账保存是否其实已落库」。永不抛错。
  const reconcileSettlement = async (merchantId, values) => {
    try {
      const response = await api.get(`/admin/merchant/${merchantId}/settlement`);
      return classifySettlementProbe(response, values);
    } catch (error) {
      console.error('Settlement reconcile error:', error);
      return { state: 'unknown', probeFailed: true };
    }
  };

  // #3330：分账保存失败处理的唯一入口（saveSettlement 的两条失败分支都委托它）。
  const reportSettlementFailure = async ({ values, failureText, ambiguous, asConflict }) => {
    const merchantId = settlementMerchant?.id;
    const { state } = await reconcileSettlement(merchantId, values);
    const notice = createOperationNotice({
      state,
      ambiguous,
      failureText,
      appliedText: SETTLEMENT_APPLIED_NOTICE,
      unknownText: SETTLEMENT_UNKNOWN_NOTICE,
    });
    if (notice.status === 'applied') {
      // D8：已执行按成功收口——toast + 重新读取服务端配置（用户看到的就是库里的值）。
      setSettlementConflict('');
      message.success(notice.text);
      await openSettlement(settlementMerchant);
      return;
    }
    if (notice.status === 'unknown') {
      setOperationOutcome({ source: 'settlement', status: 'unknown', text: notice.text });
      return;
    }
    // D4：核对确认未执行 / 明确 4xx → 既有落点不变（表单内持久提示 or toast）。
    if (asConflict) setSettlementConflict(notice.text);
    else message.error(notice.text);
  };

  const saveSettlement = async () => {
    let values;
    let payload;
    try {
      setSettlementConflict('') // #2489 D8：提交开始即清空
      setOperationOutcome(null) // #3330：新一轮保存清空上一轮的结果核对结论
      const currentValues = settlementForm.getFieldsValue()
      const authError = personalReceiverAuthError({
        receiverType: currentValues.receiver_type,
        receiverAuthId: currentValues.receiver_auth_id,
        keepExistingReceiver: currentValues.keep_existing_receiver === true,
      })
      if (authError) {
        setReceiverAuthError(authError)
        return
      }
      values = await settlementForm.validateFields()
      payload = buildSettlementPayload(values)
      const resp = await api.put(`/admin/merchant/${settlementMerchant.id}/settlement`, payload)
      // #2489 Round 9：传输层（#2563）对 404/409 **返回对象**（不抛错），不判 code 会
      // 直接落到下方 message.success —— 即「假成功」（404 merchant not found 可达）。
      if (resp && resp.code !== 20000) {
        const asConflict = isBusinessCorrectableConflict(resp)
        const failureText = asConflict
          ? conflictText(resp, '保存失败，请调整后重试')
          : (resp.message || '保存失败')
        await reportSettlementFailure({ values: payload, failureText, ambiguous: false, asConflict })
        return
      }
      setSettlementConflict('')
      message.success('分账配置保存成功')
    } catch (err) {
      if (err.errorFields) return // validation error
      const failureValues = payload || {}
      // #2489 Round 9：400/403/5xx 由传输层抛 ApiError，code/message/data 直接挂在
      // 错误对象上（**不带** response 属性）；取 response.data 会让本分支恒为死代码。
      if (isBusinessCorrectableConflict(err)) {
        // #2489：分账比例/账号等业务冲突改为表单内持久提示。
        await reportSettlementFailure({
          values: failureValues,
          failureText: conflictText(err, '保存失败，请调整后重试'),
          ambiguous: isAmbiguousCreateFailure(err),
          asConflict: true,
        })
        return
      }
      await reportSettlementFailure({
        values: failureValues,
        failureText: userFacingErrorMessage(err, '保存失败'),
        ambiguous: isAmbiguousCreateFailure(err),
        asConflict: false,
      })
    }
  };

  // #3781：InputNumber 在 min/max 下对「输入中越界值」不会回调 onChange（失焦时会被
  // 静默 clamp 成 100）。onInput 拿到原始文本，把越界/非数字值显式同步到表单值，
  // 交给 settlementRatioError validator 显示中文错误并阻断保存（配合 changeOnBlur=false）。
  const handleSettlementRatioInput = (raw) => {
    if (typeof raw !== 'string' || raw === '') return;
    const parsed = Number(raw);
    if (!Number.isFinite(parsed) || parsed < SETTLEMENT_RATIO_MIN || parsed > SETTLEMENT_RATIO_MAX) {
      settlementForm.setFields([{ name: 'profit_share_ratio', value: Number.isFinite(parsed) ? parsed : raw }]);
    }
  };

  const handleSubmit = async (values) => {
    setSaving(true);
    setFormConflict(''); // #2489 D8：提交开始即清空陈旧冲突提示
    setCreateOutcome(null); // #3319：新一轮提交清空上一轮的结果核对结论
    try {
      // #2489 R6 CODE_FIRST：传输层（#2563 services/apiError.js）对 409 返回对象，
      // 不判 code 会直接落到下方 message.success —— 即「假成功」。
      // #3319：编辑判定与 reportSubmitFailure 早退共用同一谓词。
      const isEditMode = formMode === 'edit' && Boolean(editingMerchant);
      const resp = isEditMode
        ? await api.put(`/merchants/${editingMerchant.id}`, values)
        : await api.post('/merchants', values);
      // #2841 D2：成功码判定收敛到单一谓词（创建类端点返回 20100，查询/更新 20000）。
      if (!isBusinessSuccess(resp)) {
        // #3319：服务端已应答（非成功码）——结果确定，但仍需核对是否已落库
        // （40002 重名可能是上一次提交实际成功所致）。
        const asConflict = isBusinessCorrectableConflict(resp);
        const failureText = asConflict
          ? conflictText(resp, '操作失败，请调整后重试')
          : (resp?.message || '操作失败');
        await reportSubmitFailure({ values, failureText, ambiguous: false, error: null, asConflict });
        return;
      }
      message.success(formMode === 'edit' && editingMerchant ? '商户更新成功' : '商户创建成功');
      // #2841 D3：pending 管理员的角色顺延不是失败——只经单一来源判定并走 message.info。
      const pendingNotice = pendingActivationNotice(resp?.data);
      if (pendingNotice) message.info(pendingNotice);
      setFormConflict('');
      setViewMode('detail');
      fetchMerchants();
      navigate('/merchants');
    } catch (error) {
      // #2489 Round 9：400/403/5xx 为抛出的 ApiError（code/message/data 挂在 error 上，无 response）。
      // #3319：传输层失败（断网/中断/响应丢失）不等于未创建——ambiguous 形态由
      // isAmbiguousCreateFailure 判定，先核对服务端结果再决定提示。
      const correctable = isBusinessCorrectableConflict(error);
      const failureText = correctable
        ? conflictText(error, '操作失败，请调整后重试')
        : userFacingErrorMessage(error, '操作失败');
      await reportSubmitFailure({
        values,
        failureText,
        ambiguous: isAmbiguousCreateFailure(error),
        error,
        asConflict: correctable,
      });
    } finally {
      setSaving(false);
    }
  };

  const columns = [
    {
      title: '名称',
      dataIndex: 'name',
      key: 'name',
      render: (name, record) => (
        <Button type="link" style={{ padding: 0 }} onClick={() => { setSelectedMerchant(record); navigate('/merchants/' + record.id); }}>
          {name}
        </Button>
      ),
    },
    {
      title: '联系电话',
      dataIndex: 'phone',
      key: 'phone',
    },
    {
      title: '地址',
      dataIndex: 'address',
      key: 'address',
    },
    {
      title: '类型',
      dataIndex: 'merchant_type',
      key: 'merchant_type',
      render: (type) => (
        <Tag color={type === 'controlled' ? 'orange' : 'blue'}>
          {type === 'controlled' ? '受控商户' : '全权商户'}
        </Tag>
      ),
    },
    {
      title: '状态',
      dataIndex: 'status',
      key: 'status',
      render: (status, record) => (
        <Space size={4}>
          <span style={{ color: status === 'active' ? 'green' : 'red' }}>
            {status === 'active' ? '启用' : '停用'}
          </span>
          {record.admin_pending && <Tag color="orange">管理员待确认</Tag>}
        </Space>
      ),
    },
    {
      title: '创建时间',
      dataIndex: 'created_at',
      key: 'created_at',
      render: (date) => formatBeijingDate(date),
    },
  ];

  // Detail panel with tabs
  const renderDetail = () => {
    if (!selectedMerchant) {
      return <Empty description="请点击左侧商户查看详情" style={{ marginTop: 80 }} />;
    }
    const m = selectedMerchant;
    return (
      <>
        <Card className="mb-4">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', flexWrap: 'wrap', gap: 12 }}>
            <div style={{ flex: 1, minWidth: 0 }}>
              <Space align="center" wrap>
                <h2 style={{ margin: 0, fontSize: 18, fontWeight: 600 }}>{m.name}</h2>
                <Tag color={m.merchant_type === 'controlled' ? 'orange' : 'blue'}>
                  {m.merchant_type === 'controlled' ? '受控商户' : '全权商户'}
                </Tag>
                <Tag color={m.status === 'active' ? 'green' : 'red'}>{m.status === 'active' ? '启用' : '停用'}</Tag>
              </Space>
            </div>
            <Space wrap>
              {!isMerchantAdmin && (
                <Popconfirm
                  title="确定要删除此商户吗？"
                  onConfirm={() => handleDelete(m.id)}
                  okText="确定"
                  cancelText="取消"
                >
                  <Button danger icon={<DeleteOutlined />}>删除</Button>
                </Popconfirm>
              )}
            </Space>
          </div>
        </Card>

        <Card>
          <Tabs defaultActiveKey={isMerchantAdmin ? 'members' : 'info'} onChange={(key) => { if (key === 'settlement') openSettlement(m); }}>
            <Tabs.TabPane tab="编辑信息" key="info">
              <Descriptions column={2} bordered size="small">
                <Descriptions.Item label="商户ID">{m.id}</Descriptions.Item>
                <Descriptions.Item label="商户名">{m.name}</Descriptions.Item>
                <Descriptions.Item label="联系电话">{m.phone || '-'}</Descriptions.Item>
                <Descriptions.Item label="地址" span={2}>{m.address || '-'}</Descriptions.Item>
                <Descriptions.Item label="商户类型">{m.merchant_type === 'controlled' ? '受控商户' : '全权商户'}</Descriptions.Item>
                <Descriptions.Item label="参与返点">{m.rebate_opt_in ? '是' : '否'}</Descriptions.Item>
              </Descriptions>
              {!isMerchantAdmin && (
                <div style={{ marginTop: 16 }}>
                  <Button type="primary" onClick={() => handleEdit(m)}>编辑基本信息</Button>
                </div>
              )}
            </Tabs.TabPane>

            {!isMerchantAdmin && (
            <Tabs.TabPane tab="分账配置" key="settlement">
              <Form
                form={settlementForm}
                layout="vertical"
                onFinish={saveSettlement}
                // #2489 D8（Round 9）：字段编辑即清空陈旧冲突提示（与提交开始/取消/成功共四处）。
                onValuesChange={handleSettlementValuesChange}
              >
                <FormConflictAlert text={settlementConflict} testId="merchant-settlement-conflict" />
                <Form.Item name="receiver_type" label="接收方类型" rules={[{ required: true, message: '请选择类型' }]}>
                  <Select>
                    <Select.Option value={SETTLEMENT_RECEIVER_TYPE_MERCHANT}>
                      {SETTLEMENT_RECEIVER_OPTION_LABELS.merchant}
                    </Select.Option>
                    <Select.Option value={SETTLEMENT_RECEIVER_TYPE_PERSONAL}>
                      {SETTLEMENT_RECEIVER_OPTION_LABELS.personal_openid}
                    </Select.Option>
                  </Select>
                </Form.Item>
                {settlementReceiverType !== SETTLEMENT_RECEIVER_TYPE_PERSONAL && (
                  <Form.Item name="receiver_account" label="接收方账号" rules={[{ required: true, message: '请输入账号' }]}>
                    <Input placeholder="请输入商户号" />
                  </Form.Item>
                )}
                <Form.Item
                  name="receiver_auth_id"
                  hidden
                  rules={[{
                    validator: () => {
                      const vals = settlementForm.getFieldsValue();
                      const err = personalReceiverAuthError({
                        receiverType: vals.receiver_type,
                        receiverAuthId: vals.receiver_auth_id,
                        keepExistingReceiver: vals.keep_existing_receiver === true,
                      });
                      return err ? Promise.reject(new Error(err)) : Promise.resolve();
                    },
                  }]}
                >
                  <Input />
                </Form.Item>
                <Form.Item name="keep_existing_receiver" hidden valuePropName="checked">
                  <Switch />
                </Form.Item>
                {settlementReceiverType === SETTLEMENT_RECEIVER_TYPE_PERSONAL && (
                  <div data-testid="settlement-receiver-auth-panel" style={{ marginBottom: 16 }}>
                    {receiverAuthState && receiverAuthState.status === 'pending' && receiverAuthState.wxacodeBase64 && (
                      <div style={{ marginBottom: 12 }}>
                        <img
                          data-testid="settlement-receiver-qr"
                          alt="微信授权二维码"
                          src={`data:image/png;base64,${receiverAuthState.wxacodeBase64}`}
                          style={{ width: 180, height: 180, display: 'block' }}
                        />
                      </div>
                    )}
                    {receiverAuthState && receiverAuthState.status === 'pending' && (
                      <div data-testid="settlement-receiver-auth-status" style={{ marginBottom: 12 }}>
                        {settlementReceiverAuthStatusMessage('pending')}
                      </div>
                    )}
                    {receiverAuthState && receiverAuthState.status === 'authorized' && (
                      <div style={{ marginBottom: 12 }}>
                        <Tag color="green">已授权</Tag>
                        <div data-testid="settlement-receiver-name">{receiverAuthState.receiverName}</div>
                        <div data-testid="settlement-receiver-masked">{receiverAuthState.receiverAccountMasked}</div>
                      </div>
                    )}
                    {!receiverAuthState && savedPersonalReceiver && (
                      <div style={{ marginBottom: 12 }}>
                        <Tag color="green">已授权</Tag>
                        <div data-testid="settlement-receiver-name">{savedPersonalReceiver.receiverName}</div>
                        <div data-testid="settlement-receiver-masked">{savedPersonalReceiver.receiverAccountMasked}</div>
                      </div>
                    )}
                    {receiverAuthError && (
                      <div data-testid="settlement-receiver-auth-error" style={{ color: '#b45309', marginBottom: 12 }}>
                        {receiverAuthError}
                      </div>
                    )}
                    {receiverAuthState && receiverAuthState.status === 'authorized' ? (
                      <Button
                        data-testid="settlement-receiver-auth-rescan"
                        onClick={restartReceiverAuth}
                        loading={receiverAuthLoading}
                      >
                        重新扫码授权
                      </Button>
                    ) : !receiverAuthState && savedPersonalReceiver ? (
                      <Button
                        data-testid="settlement-receiver-auth-rescan"
                        onClick={restartReceiverAuth}
                        loading={receiverAuthLoading}
                      >
                        重新扫码授权
                      </Button>
                    ) : (
                      <Button
                        data-testid="settlement-receiver-auth-refresh"
                        onClick={restartReceiverAuth}
                        loading={receiverAuthLoading}
                      >
                        刷新二维码
                      </Button>
                    )}
                  </div>
                )}
                <Form.Item
                  name="profit_share_ratio"
                  label="分账比例（%）"
                  tooltip="平台分给商户的分成比例"
                  rules={[
                    { required: true, message: SETTLEMENT_RATIO_REQUIRED_MESSAGE },
                    settlementRatioValidatorRule(),
                  ]}
                >
                  <InputNumber
                    min={SETTLEMENT_RATIO_MIN}
                    max={SETTLEMENT_RATIO_MAX}
                    step={1}
                    addonAfter="%"
                    placeholder="0–100"
                    data-testid="settlement-ratio-input"
                    changeOnBlur={false}
                    onInput={handleSettlementRatioInput}
                    style={{ width: '100%' }}
                  />
                </Form.Item>
                <Form.Item
                  name="is_enabled"
                  label="启用分账配置"
                  valuePropName="checked"
                  initialValue={true}
                  extra={<span data-testid="settlement-enabled-hint">{SETTLEMENT_ENABLED_HINT}</span>}
                >
                  <Switch />
                </Form.Item>
                <Button type="primary" htmlType="submit" loading={settlementLoading}>保存分账配置</Button>
              </Form>
            </Tabs.TabPane>
            )}

            <Tabs.TabPane tab="所有人" key="members">
              <MerchantMemberManagement merchantId={m.id} businessRole={businessRole} onRefresh={() => {}} />
            </Tabs.TabPane>
          </Tabs>
        </Card>
      </>
    );
  };

  // Create/edit form view
  const renderForm = () => (
    <Card
      title={
        <Space>
          {formMode === 'create' ? '创建商户' : `编辑商户：${editingMerchant?.name || ''}`}
          {formMode === 'edit' && editingMerchant && (
            <>
              <Tag color={editingMerchant.merchant_type === 'controlled' ? 'orange' : 'blue'}>
                {editingMerchant.merchant_type === 'controlled' ? '受控商户' : '全权商户'}
              </Tag>
              <Tag color={editingMerchant.status === 'active' ? 'green' : 'red'}>
                {editingMerchant.status === 'active' ? '启用' : '停用'}
              </Tag>
            </>
          )}
        </Space>
      }
    >
      <Form
        form={form}
        onFinish={handleSubmit}
        layout="vertical"
        style={{ maxWidth: 600 }}
        // #2489 D8（Round 9）：任一字段编辑即清空陈旧冲突提示（不再只靠 name 的 onChange）。
        onValuesChange={() => { if (formConflict) setFormConflict(''); }}
      >
        <FormConflictAlert text={formConflict} testId="merchant-form-conflict" />
        <Form.Item
          name="name"
          label="商户名"
          rules={[{ required: true, message: '请输入商户名' }]}
        >
          <Input placeholder="输入商户名称" onChange={() => { if (formConflict) setFormConflict(''); }} />
        </Form.Item>

        <Form.Item name="phone" label="联系电话">
          <Input placeholder="输入联系电话" />
        </Form.Item>

        <Form.Item name="address" label="地址">
          <Input placeholder="输入地址" />
        </Form.Item>

        <Form.Item
          name="merchant_type"
          label="商户类型"
          initialValue="full"
        >
          <Select
            onChange={(value) => setMerchantType(value)}
            options={[
              { value: 'full', label: '全权商户' },
              { value: 'controlled', label: '受控商户' },
            ]}
          />
        </Form.Item>

        {merchantType === 'controlled' && (
          <>
            <Form.Item
              name="transit_address"
              label="中转地址（可选）"
              tooltip="零售订单收寄件地址展示用（可选）；维修工单中转请配置「中转网点 + 路由」"
            >
              <Input placeholder="输入中转地址（可选）" />
            </Form.Item>

            <Form.Item
              name="transit_phone"
              label="中转电话（可选）"
              tooltip="零售订单收寄件电话展示用（可选）"
            >
              <Input placeholder="输入中转电话（可选）" />
            </Form.Item>

            <Form.Item name="transit_contact_name" label="中转联系人（可选）">
              <Input placeholder="输入中转联系人（可选）" />
            </Form.Item>
          </>
        )}

        <Form.Item name="rebate_opt_in" label="参与返点" valuePropName="checked" initialValue={true}>
          <Switch />
        </Form.Item>

        <Space>
          <Button type="primary" htmlType="submit" loading={saving}>
            {formMode === 'create' ? '创建商户' : '保存修改'}
          </Button>
          <Button onClick={() => { setFormConflict(''); setViewMode('detail'); if (editingMerchant) navigate('/merchants/' + editingMerchant.id); else navigate('/merchants'); }}>取消</Button>
        </Space>
      </Form>
    </Card>
  );

  return (
    <div style={{ padding: 24 }}>
      {/* #3319：页面级持久提示（跨 viewMode 常驻）。表单视图会接管列表区，
          失败后用户原本既看不到列表，也无从判断是否已创建。 */}
      {createOutcome && (
        <Alert
          type="warning"
          showIcon
          data-testid="merchant-create-outcome"
          style={{ marginBottom: 16 }}
          message={createOutcome.text}
          action={createOutcome.status === 'created'
            ? <Button size="small" onClick={openCreatedMerchant}>查看该商户</Button>
            : <Button size="small" onClick={openMerchantListForCheck}>刷新列表核对</Button>}
        />
      )}
      {/* #3330：删除 / 分账保存的「结果未知」持久提示 + 恢复入口（与 #3319 同形态）。 */}
      {operationOutcome && (
        <Alert
          type="warning"
          showIcon
          data-testid="merchant-operation-outcome"
          style={{ marginBottom: 16 }}
          message={operationOutcome.text}
          action={operationOutcome.source === 'delete'
            ? <Button size="small" onClick={openMerchantListForCheck}>刷新列表核对</Button>
            : <Button size="small" onClick={reopenSettlementConfig}>重新读取分账配置</Button>}
        />
      )}
      <Card
        title="商户管理"
        extra={
          !isMerchantAdmin && (
            <Button type="primary" icon={<PlusOutlined />} onClick={handleCreate}>
              创建商户
            </Button>
          )
        }
      >
        <Table
          columns={columns}
          dataSource={merchants}
          loading={loading}
          rowKey="id"
          pagination={{
            current: page, pageSize, total, showSizeChanger: true,
            showTotal: (t) => `共 ${t} 条`,
            onChange: (p, ps) => { setPage(p); setPageSize(ps); },
          }}
          onRow={(record) => ({
            onClick: () => { setSelectedMerchant(record); navigate('/merchants/' + record.id); },
            style: { cursor: 'pointer' },
          })}
        />
      </Card>

      {viewMode === 'detail' && (
        <div style={{ marginTop: 24 }}>
          {renderDetail()}
        </div>
      )}
      {viewMode === 'form' && (
        <div style={{ marginTop: 24 }}>
          {renderForm()}
        </div>
      )}
    </div>
  );
};

export default MerchantManagement;
