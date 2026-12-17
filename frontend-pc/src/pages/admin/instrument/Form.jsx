import { useState, useEffect, useCallback, useRef } from 'react'
import { useParams, useNavigate } from 'react-router-dom'
import { Modal, Form, Input, Select, TreeSelect, Upload, Switch, message, Button, InputNumber, Row, Col, Divider, Space, Card, Progress, AutoComplete, Tag } from 'antd'
import { UploadOutlined, PlusOutlined, DeleteOutlined, DragOutlined, ReloadOutlined, CheckCircleOutlined, CloseCircleOutlined, LoadingOutlined, LinkOutlined } from '@ant-design/icons'
import { arrayMove } from '@dnd-kit/sortable';
import { DndContext, PointerSensor, useSensor, useSensors } from '@dnd-kit/core';
import { SortableContext, verticalListSortingStrategy } from '@dnd-kit/sortable';
import { useSortable } from '@dnd-kit/sortable';
import { CSS } from '@dnd-kit/utilities';
import { api, sitesApi, instrumentsApi, staffApi, propertiesApi } from '../../../services/api'
import { toYuan } from '../../../utils/money'
import { uploadToApi, antdUploadProps } from '../../../utils/upload'
import { checkPermission } from '../../../config/menuPermissions'
import { isInventoryManagerRole, readCachedBusinessRole } from '../../../utils/businessRole'
import { userFacingErrorMessage } from '../../../services/apiError';

const { Option } = Select
const { TextArea } = Input

// Sortable image item component
const SortableImageItem = ({ file, onRemove, uploadStatus, onRetry }) => {
  const {
    attributes,
    listeners,
    setNodeRef,
    transform,
    transition,
    isDragging,
  } = useSortable({ id: file.uid });

  const style = {
    transform: CSS.Transform.toString(transform),
    transition,
    opacity: isDragging ? 0.5 : 1,
  };

  const progress = uploadStatus.progress[file.uid];
  const isFailed = uploadStatus.failedFiles.includes(file.uid);

  return (
    <div
      ref={setNodeRef}
      style={style}
      className="relative inline-block m-2"
    >
      <img src={file.url} alt={file.name} className="w-24 h-24 object-cover rounded" />
      
      {/* Progress bar for uploading files */}
      {progress && progress.percent < 100 && (
        <div className="absolute bottom-0 left-0 right-0 bg-black bg-opacity-50 rounded-b">
          <Progress 
            percent={progress.percent} 
            showInfo={false}
            strokeColor="#52c41a"
          />
        </div>
      )}
      
      {/* Status overlay */}
      {isFailed && (
        <div className="absolute inset-0 bg-red-500 bg-opacity-50 flex items-center justify-center rounded">
          <CloseCircleOutlined style={{ color: 'white', fontSize: 24 }} />
        </div>
      )}
      {progress && progress.percent === 100 && (
        <div className="absolute inset-0 bg-green-500 bg-opacity-50 flex items-center justify-center rounded">
          <CheckCircleOutlined style={{ color: 'white', fontSize: 24 }} />
        </div>
      )}
      
      <div className="absolute top-0 right-0 flex">
        <Button
          size="small"
          icon={<DragOutlined />}
          {...attributes}
          {...listeners}
          className="cursor-move"
        />
        {isFailed ? (
          <Button
            size="small"
            icon={<ReloadOutlined />}
            onClick={() => onRetry(file)}
            type="primary"
          />
        ) : (
          <Button
            size="small"
            icon={<DeleteOutlined />}
            onClick={() => onRemove(file.uid)}
            danger
          />
        )}
      </div>
    </div>
  );
};

export default function InstrumentForm({ open: controlledOpen, onCancel, onSubmit = () => {}, initialData = null, categories = [] }) {
  // If no open prop provided, assume page mode and auto-open modal
  const isModalOpen = controlledOpen !== undefined ? controlledOpen : true
  // Page mode when onCancel is not provided (route usage), modal mode when onCancel is provided (List.jsx)
  const isPageMode = !onCancel
  const [form] = Form.useForm()
  const [loading, setLoading] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  const [loadedData, setLoadedData] = useState(null)
  const [fileList, setFileList] = useState([])    
  const [uploadStatus, setUploadStatus] = useState({
    isUploading: false,
    progress: {},
    failedFiles: []
  })
  const [categoryTree, setCategoryTree] = useState([])
  const [categoryNameById, setCategoryNameById] = useState({}) // #2043: 兜底显示分类名（避免 UUID）
  const [siteTree, setSiteTree] = useState([])
  const [properties, setProperties] = useState([])
  const [categoryLoading, setCategoryLoading] = useState(false)
  const [propertiesLoading, setPropertiesLoading] = useState(false)
  const [snChecking, setSnChecking] = useState(false)
  const [snDuplicate, setSnDuplicate] = useState(false)
  const [levels, setLevels] = useState([])
  const [currentUser, setCurrentUser] = useState(null)
  const [siteLocked, setSiteLocked] = useState(false)
  const [videoFileList, setVideoFileList] = useState([])
  const [videoUploading, setVideoUploading] = useState(false)
  const [coverFile, setCoverFile] = useState(null)
  
  // Warn before leaving while uploads are in progress
  useEffect(() => {
    const handler = (e) => {
      if (uploadStatus.isUploading) {
        e.preventDefault()
        e.returnValue = ''
      }
    }
    window.addEventListener('beforeunload', handler)
    return () => window.removeEventListener('beforeunload', handler)
  }, [uploadStatus.isUploading])
  const [hasPricePerm, setHasPricePerm] = useState(false)
  const [merchantPricingConfig, setMerchantPricingConfig] = useState(null)
  const [usingDefaultConfig, setUsingDefaultConfig] = useState(false)
  const [baseDailyRate, setBaseDailyRate] = useState(null)
  const [totalPrice, setTotalPrice] = useState(null)
  const snCheckTimer = useRef(null)
  const lastKeyPressTime = useRef(0)

  // 权限检查 - 用于条件渲染"管理"链接
  const [canManageCategories, setCanManageCategories] = useState(false)
  const [canManageSites, setCanManageSites] = useState(false)
  const [canManageProperties, setCanManageProperties] = useState(false)

  useEffect(() => {
    const sysPerm = parseInt(localStorage.getItem('user_sys_perm') || '0')
    const cusPerm = parseInt(localStorage.getItem('user_cus_perm') || '0')
    const cusPermMapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')

    // 分类管理权限检查
    const canCat = checkPermission(
      { cusPermCodes: ['category:manage'] },
      sysPerm, cusPerm, cusPermMapping
    )
    setCanManageCategories(canCat)

    // 权限检查：仅需 cus_perm 含 instrument:create
    const canSite = checkPermission(
      { cusPermCodes: ['instrument:create'] },
      sysPerm, cusPerm, cusPermMapping
    )
    setCanManageSites(canSite)

    // 属性管理权限：需要 attribute:manage cus_perm
    const canProp = checkPermission(
      { cusPermCodes: ['attribute:manage'] },
      sysPerm, cusPerm, cusPermMapping
    )
    setCanManageProperties(canProp)

    // #3568: pricing fields are controlled by the inventory manager whitelist
    // (same predicate in create and edit modes), not by a cus_perm bit.
    setHasPricePerm(isInventoryManagerRole(readCachedBusinessRole()))
  }, [])

  // Load merchant pricing config for tiered pricing preview
  useEffect(() => {
    if (!hasPricePerm) return
    api.get('/pricing/merchant-config').then(res => {
      if (res.code === 20000 && res.data.configured) {
        const cfg = typeof res.data.config === 'string' ? JSON.parse(res.data.config) : res.data.config
        setMerchantPricingConfig(cfg)
        setUsingDefaultConfig(false)
      } else if (res.code === 20000 && !res.data.configured) {
        setUsingDefaultConfig(true)
      }
    }).catch(() => {})
  }, [hasPricePerm])

  const sensors = useSensors(
    useSensor(PointerSensor, {
      activationConstraint: {
        distance: 8,
      },
    })
  );

  useEffect(() => {
    if (isModalOpen) {
      if (initialData) {
        form.setFieldsValue(initialData)
        // Set file list if images exist
        if (initialData.images && initialData.images.length > 0) {
          setFileList(initialData.images.map((url, index) => ({
            uid: `initial-${index}`,
            name: `image${index}`,
            status: 'done',
            url: url
          })))
        }
      } else {
        form.resetFields()
        setFileList([])
      }
    }
  }, [isModalOpen, initialData])

  useEffect(() => {
    if (isModalOpen) {
      fetchCategoryTree()
      fetchSiteTree()
      fetchProperties()
    }
  }, [isModalOpen])

  // Fetch instrument levels
  useEffect(() => {
    console.log('[DEBUG] Fetching instrument levels...')
    instrumentsApi.getLevels().then(result => {
      console.log('[DEBUG] Instrument levels API response:', result)
      if (result.code === 20000) {
        console.log('[DEBUG] Setting levels:', result.data)
        setLevels(result.data || [])
      } else {
        console.warn('[DEBUG] API returned non-20000:', result)
      }
    }).catch(err => {
      console.error('[DEBUG] Failed to fetch instrument levels:', err)
    })
  }, [])

  // Fetch current user info for site auto-lock
  useEffect(() => {
    staffApi.getMe().then(result => {
      if (result.code === 20000 && result.data) {
        setCurrentUser(result.data)
        const role = (result.data.role || '').toLowerCase()
        const businessRole = (result.data.business_role || '').toLowerCase()
        const isSiteUser = businessRole === 'admin' || businessRole === 'site_admin' ||
                          businessRole === 'staff' || businessRole === 'site_member' ||
                          role === 'site_admin' || role === 'site_member' || role === 'site_manager' || role === 'staff'
        if (isSiteUser && result.data.site_id) {
          setSiteLocked(true)
          form.setFieldsValue({ site_id: result.data.site_id })
        }
      }
    }).catch(err => {
      console.warn('[DEBUG] Failed to fetch current user:', err)
    })
  }, [])

  // Ensure site user's own site appears in the tree even if API filters it out
  useEffect(() => {
    if (currentUser?.site_id && siteLocked) {
      setSiteTree(prev => {
        if (prev.find(s => s.value === currentUser.site_id)) return prev
        return [...prev, {
          key: currentUser.site_id,
          title: currentUser.site_name || currentUser.site_id,
          value: currentUser.site_id
        }]
      })
    }
  }, [currentUser, siteLocked, siteTree.length])

  // Re-apply site value after siteTree is populated to ensure name displays correctly
  useEffect(() => {
    if (siteLocked && currentUser?.site_id && siteTree.length > 0) {
      form.setFieldsValue({ site_id: currentUser.site_id })
    }
  }, [siteTree, siteLocked, currentUser?.site_id])

  // Initial data load on mount
  useEffect(() => {
    console.log('[DEBUG] Component mounted, open:', isModalOpen, 'isPageMode:', isPageMode)
    if (isModalOpen || isPageMode) {
      console.log('[DEBUG] Initial data load triggered')
      fetchCategoryTree()
      fetchSiteTree()
      fetchProperties()
    }
  }, [])

  // Load instrument data when editing (page mode with ID in URL)
  const params = useParams()
  const navigate = useNavigate()

  useEffect(() => {
    if (isPageMode && !initialData) {
      const idFromParams = params.id
      const pathEnd = window.location.pathname.split('/').pop()
      
      if (idFromParams && idFromParams !== 'edit' && idFromParams !== 'new' && pathEnd !== 'new') {
        console.log('[DEBUG] Loading instrument data for ID:', idFromParams)
        loadInstrumentData(idFromParams)
      }
    }
  }, [isPageMode, initialData, params.id])

  useEffect(() => {
    console.log('[DEBUG] categoryTree state updated:', categoryTree)
  }, [categoryTree])

  useEffect(() => {
    // Re-populate property fields when both instrument data and properties are loaded
    if (loadedData && loadedData.properties && properties.length > 0) {
      const propFieldValues = {}
      properties.forEach(prop => {
        if (loadedData.properties[prop.name]) {
          const values = loadedData.properties[prop.name]
          propFieldValues[`prop_${prop.id}`] = Array.isArray(values) ? values[0] || '' : values
        }
      })
      if (Object.keys(propFieldValues).length > 0) {
        form.setFieldsValue(propFieldValues)
      }
    }
  }, [loadedData, properties])

  // #2043: 分类树就绪后重设 category_id —— 修复「首次打开显示 UUID、选中后正常」的时序问题
  //（值先于 treeData 就绪时 TreeSelect 用原始 value 渲染；树加载后重设触发重解析）
  useEffect(() => {
    if (loadedData?.category_id && categoryTree.length > 0) {
      form.setFieldsValue({ category_id: loadedData.category_id })
    }
  }, [categoryTree, loadedData, form])

  const fetchCategoryTree = async () => {
    try {
      console.log('[DEBUG] Fetching categories...')
      setCategoryLoading(true)
      const result = await api.get('/categories')
      console.log('[DEBUG] Categories API response:', result)
      
      // Handle API response format: { code: 20000, data: { list: [...] } }
      const data = result?.data?.list || []
      console.log('[DEBUG] Categories data raw:', JSON.stringify(data))
      console.log('[DEBUG] Categories count:', data.length)
      
      // Build category tree from flat data
      const tree = []
      const categoryMap = new Map()
      
      // First pass: create all category nodes
      // For loadData to work, root nodes should NOT have children array
      // antd will call loadData when expanding if children is not defined
      data.forEach(cat => {
        const node = {
          key: cat.id,
          title: cat.name,
          value: cat.id
          // children NOT set - antd will call loadData when user clicks expand
        }
        categoryMap.set(cat.id, node)
        console.log('[DEBUG] Adding category:', cat.id, cat.name, 'parent_id:', cat.parent_id)
      })
      
      // Second pass: build hierarchy
      data.forEach(cat => {
        const node = categoryMap.get(cat.id)
        if (cat.parent_id) {
          const parent = categoryMap.get(cat.parent_id)
          if (parent) {
            if (!parent.children) parent.children = []
            parent.children.push(node)
            console.log('[DEBUG] Added child:', cat.name, 'to parent:', parent.title)
          } else {
            // Parent not found, add as root
            tree.push(node)
            console.log('[DEBUG] Parent not found for:', cat.name, 'parent_id:', cat.parent_id)
          }
        } else {
          // Root node
          tree.push(node)
        }
      })
      
      console.log('[DEBUG] Final category tree:', JSON.stringify(tree))
      setCategoryTree(tree)
      // #2043: 记录 id→name，供 TreeSelect 兜底解析（分类不在树中时不显示 UUID）
      const nameMap = {}
      data.forEach(c => { nameMap[c.id] = c.name })
      setCategoryNameById(nameMap)
    } catch (err) {
      console.error('Failed to fetch categories:', err)
    } finally {
      setCategoryLoading(false)
    }
  }

  const fetchSiteTree = async () => {
    try {
      console.log('[DEBUG] Fetching site tree...')
      const result = await sitesApi.getTree()
      console.log('[DEBUG] Sites API response:', result)
      
      const data = result?.data?.list || []
      console.log('[DEBUG] Sites raw data:', JSON.stringify(data))
      
      // Issue #239: API now returns only top-level sites (parent_id IS NULL) by default
      // Don't set children - antd will call loadData when user clicks expand
      const tree = data.map(site => ({
        key: site.id,
        title: site.name,
        value: site.id
        // children NOT set - antd will call loadData when user clicks expand
      }))
      
      console.log('[DEBUG] Final site tree:', JSON.stringify(tree))

      // Fallback: ensure site user's own site appears even if API returns empty
      const role = (currentUser?.role || '').toLowerCase()
      const businessRole = (currentUser?.business_role || '').toLowerCase()
      const isSiteUser = businessRole === 'admin' || businessRole === 'staff' ||
                        role === 'site_admin' || role === 'site_member' || role === 'site_manager' || role === 'staff'
      if (isSiteUser && currentUser?.site_id && !tree.find(s => s.value === currentUser.site_id)) {
        tree.push({
          key: currentUser.site_id,
          title: currentUser.site_name || currentUser.site_id,
          value: currentUser.site_id
        })
      }

      setSiteTree(tree)
    } catch (err) {
      console.error('Failed to fetch sites:', err)
    }
  }
  
  // Dynamic load children for site tree
  const loadSiteChildren = async (node) => {
    try {
      console.log('[DEBUG] Loading children for site:', node.key)
      const result = await sitesApi.getTree(node.key)
      console.log('[DEBUG] Site children API result:', JSON.stringify(result))
      const children = result?.data?.list || []
      console.log('[DEBUG] Site children list:', JSON.stringify(children))
      
      const loadedChildren = children.map(site => ({
        key: site.id,
        title: site.name,
        value: site.id
      }))
      
      console.log('[DEBUG] Loaded children for', node.key, ':', JSON.stringify(loadedChildren))
      
      // Manually update treeData to add children to the expanded node
      setSiteTree(prevTree => {
        const updateNodeChildren = (nodes) => {
          return nodes.map(n => {
            if (n.key === node.key) {
              return { ...n, children: loadedChildren }
            }
            if (n.children) {
              return { ...n, children: updateNodeChildren(n.children) }
            }
            return n
          })
        }
        return updateNodeChildren(prevTree)
      })
      
      return loadedChildren
    } catch (err) {
      console.error('Failed to load site children:', err)
      return []
    }
  }

  const fetchProperties = async () => {
    try {
      console.log('[DEBUG] Fetching properties...')
      setPropertiesLoading(true)
      const result = await api.get('/properties')
      console.log('[DEBUG] Properties API response:', result)
      
      // Check if result is an array (direct response) or has data property (wrapped response)
      if (Array.isArray(result)) {
        console.log('[DEBUG] Result is an array, using directly:', result)
        setProperties(result)
        console.log('[DEBUG] Properties state updated, length:', result.length)
      } else if (result.code === 20000) {
        console.log('[DEBUG] Properties data:', result.data)
        setProperties(result.data || [])
        console.log('[DEBUG] Properties state updated, length:', result.data?.length || 0)
      }
    } catch (err) {
      console.error('Failed to fetch properties:', err)
    } finally {
      setPropertiesLoading(false)
    }
  }

  // Load instrument data when editing
  const loadInstrumentData = async (instrumentId) => {
    try {
      console.log('[DEBUG] Loading instrument data for ID:', instrumentId)
      setLoading(true)
      
      const response = await instrumentsApi.get(instrumentId)
        if (response.code === 20000) {
          const instrumentData = response.data
          console.log('[DEBUG] Instrument data loaded:', instrumentData)
          setLoadedData(instrumentData)
        
        // Populate form with existing data
        form.setFieldsValue({
          sn: instrumentData.sn,
          category_id: instrumentData.category_id,
          site_id: instrumentData.site_id,
          level_id: instrumentData.level_id,
          description: instrumentData.description,
          video: instrumentData.video,
          poster: instrumentData.poster,
          status: instrumentData.status || 'active',
          base_daily_rate: toYuan(instrumentData.base_daily_rate),
          total_price: toYuan(instrumentData.total_price),
        })

        if (instrumentData.video) {
          setVideoFileList([{
            uid: 'existing-video',
            name: '视频文件',
            status: 'done',
            url: instrumentData.video
          }])
        }

        // Parse pricing JSONB and populate individual fields
        if (instrumentData.pricing) {
          try {
            const pricingData = typeof instrumentData.pricing === 'string'
              ? JSON.parse(instrumentData.pricing)
              : instrumentData.pricing
            const pricingArr = Array.isArray(pricingData) ? pricingData : [pricingData]
            if (pricingArr.length > 0) {
              const p = pricingArr[0]
              form.setFieldsValue({
                deposit: p.deposit != null ? p.deposit : undefined,
                overdue_daily_fee: p.overdue_daily_fee || p.daily_rent || 0,
              })
            }
          } catch (e) {
            console.warn('[DEBUG] Failed to parse pricing:', e)
          }
        }

        // #2321: top-level deposit is authoritative (cents); 0 = zero-deposit.
        // Fall back to pricing JSON only when the column was never set.
        const topDeposit = instrumentData.deposit != null ? toYuan(instrumentData.deposit) : undefined
        form.setFieldsValue({
          deposit_reduced_enabled: instrumentData.deposit_reduced != null,
          deposit_reduced: instrumentData.deposit_reduced != null ? toYuan(instrumentData.deposit_reduced) : undefined,
          ...(topDeposit !== undefined ? { deposit: topDeposit } : {}),
        })

        // Populate dynamic properties
        // API returns { "品牌": ["value1"], "型号": ["value2"] }
        // Form fields are named prop_{property_id}
        // Need to map property name -> property id to set correct form field
        if (instrumentData.properties && properties.length > 0) {
          const propFieldValues = {}
          properties.forEach(prop => {
            if (instrumentData.properties[prop.name]) {
              const values = instrumentData.properties[prop.name]
              propFieldValues[`prop_${prop.id}`] = Array.isArray(values) ? values[0] || '' : values
            }
          })
          console.log('[DEBUG] Setting property fields:', propFieldValues)
          form.setFieldsValue(propFieldValues)
        }

        // Set images in file list
        if (instrumentData.images && instrumentData.images.length > 0) {
          setFileList(instrumentData.images.map((url, index) => ({
            uid: `existing-${index}`,
            name: `image${index}`,
            status: 'done',
            url: url
          })))
        }
        
        console.log('[DEBUG] Form populated with instrument data')
      } else {
        throw new Error(response.message || 'Failed to load instrument data')
      }
    } catch (error) {
      console.error('Error loading instrument:', error)
      message.error('加载乐器数据失败')
    } finally {
      setLoading(false)
      console.log('[DEBUG] Properties in state:', properties)
      console.log('[DEBUG] Form values after set:', form.getFieldsValue())
    }
  }

const loadCategoryChildren = async (node) => {
    try {
      console.log('[DEBUG] Loading children for category:', node.key)
      const result = await api.get(`/categories/${node.key}/children`)
      console.log('[DEBUG] Category children API result:', JSON.stringify(result))
      const children = result?.data?.list || []
      console.log('[DEBUG] Category children list:', JSON.stringify(children))
      
      const loadedChildren = children.map(cat => ({
        key: cat.id,
        title: cat.name,
        value: cat.id
      }))
      
      console.log('[DEBUG] Loaded children for category', node.key, ':', JSON.stringify(loadedChildren))
      
      // Manually update treeData to add children to the expanded node
      setCategoryTree(prevTree => {
        const updateNodeChildren = (nodes) => {
          return nodes.map(n => {
            if (n.key === node.key) {
              return { ...n, children: loadedChildren }
            }
            if (n.children) {
              return { ...n, children: updateNodeChildren(n.children) }
            }
            return n
          })
        }
        return updateNodeChildren(prevTree)
      })
      
      return loadedChildren
    } catch (err) {
      console.error('Failed to load category children:', err)
      return []
    }
  }
  
  const handleSnChange = (value) => {
    if (snCheckTimer.current) {
      clearTimeout(snCheckTimer.current)
    }
    
    if (!value) {
      setSnDuplicate(false)
      return
    }
    
    // Record the latest key press time
    const currentTime = Date.now()
    lastKeyPressTime.current = currentTime
    
    // Set 2 second check
    snCheckTimer.current = setTimeout(async () => {
      // Check if there's a newer key press within 2 seconds
      const timeSinceLastKeyPress = Date.now() - lastKeyPressTime.current
      
      if (timeSinceLastKeyPress < 2000) {
        // New key press within 2 seconds, skip this search
        console.log('Skipping search due to new input within 2 seconds')
        return
      }
      
      // No new input within 2 seconds, proceed with search
      setSnChecking(true)  // Only set checking when actually starting search
      try {
        const result = await api.get(`/instruments/check?sn=${encodeURIComponent(value)}`)
        if (result.code === 20000 && result.data?.exists) {
          setSnDuplicate(true)
          const conflictInfo = result.data.info || {}
          message.warning(`识别码已存在: ${conflictInfo.site || ''} ${conflictInfo.category || ''}`)
        } else {
          setSnDuplicate(false)
        }
      } catch (err) {
        console.error('SN check failed:', err)
      } finally {
        setSnChecking(false)
      }
    }, 2000)
  }

  const beforeUpload = (file) => {
    console.log('[DEBUG] beforeUpload called for file:', file.name)
    // Generate preview URL using FileReader
    const reader = new FileReader()
    reader.onload = (e) => {
      console.log('[DEBUG] FileReader onload, setting preview URL')
      setFileList(prev => {
        const fileIndex = prev.findIndex(f => f.uid === file.uid)
        if (fileIndex >= 0) {
          const newList = [...prev]
          newList[fileIndex] = { ...newList[fileIndex], url: e.target.result }
          console.log('[DEBUG] Updated fileList with preview URL:', newList[fileIndex])
          return newList
        }
        return prev
      })
    }
    reader.readAsDataURL(file)
    return false // Prevent automatic upload, handle manually
  }

  // #2181: 走统一上传入口（request() 鉴权生命周期 + 进度回调）
  const uploadFileWithProgress = (file, onProgress) =>
    uploadToApi(file.originFileObj || file, { onProgress })

  const handleUploadChange = ({ fileList: newFileList }) => {
    console.log('[DEBUG] handleUploadChange called with fileList:', newFileList)
    
    const processedList = newFileList.map(file => {
      // Handle different response formats from upload API
      if (file.response) {
        console.log('[DEBUG] File response:', file.name, file.response)
        
        // Format 1: { code: 20000, data: { url: "..." } }
        if (file.response.code === 20000 && file.response.data?.url) {
          console.log('[DEBUG] Format 1 detected, URL:', file.response.data.url)
          return { ...file, url: file.response.data.url }
        }
        // Format 2: { success: true, url: "..." }
        else if (file.response.success && file.response.url) {
          console.log('[DEBUG] Format 2 detected, URL:', file.response.url)
          return { ...file, url: file.response.url }
        }
        // Format 3: Direct url in response
        else if (file.response.url) {
          console.log('[DEBUG] Format 3 detected, URL:', file.response.url)
          return { ...file, url: file.response.url }
        }
      }
      return file
    }).filter(file => file.status !== 'error')
    
    console.log('[DEBUG] Processed fileList:', processedList)
    setFileList(processedList)
  }

  const handleDragEnd = (event) => {
    const { active, over } = event;
    if (active.id !== over.id) {
      setFileList((items) => {
        const oldIndex = items.findIndex((item) => item.uid === active.id);
        const newIndex = items.findIndex((item) => item.uid === over.id);
        return arrayMove(items, oldIndex, newIndex);
      });
    }
  }

  const removeImage = (uid) => {
    setFileList(fileList.filter(file => file.uid !== uid))
    setUploadStatus(prev => ({
      ...prev,
      failedFiles: prev.failedFiles.filter(file => file.uid !== uid)
    }))
  }


  const uploadPendingFiles = async () => {
    const pendingFiles = fileList.filter(file => file.status !== 'done')
    const previouslyUploadedImages = fileList
      .filter(file => file.status === 'done' && file.url)
      .map(file => file.url)
    const previouslyUploadedFileKeys = fileList
      .filter(file => file.status === 'done' && file.fileKey)
      .map(file => file.fileKey)
    
    if (pendingFiles.length === 0) {
      return { success: true, uploadedImages: previouslyUploadedImages, fileKeys: previouslyUploadedFileKeys }
    }
    
    const newlyUploadedImages = []
    const newlyUploadedFileKeys = []
    const failedFiles = []
    
    // Initialize progress tracking for all pending files
    setUploadStatus(prev => ({
      ...prev,
      isUploading: true,
      progress: pendingFiles.reduce((acc, file) => ({
        ...acc,
        [file.uid]: { percent: 0, status: 'uploading' }
      }), {}),
      failedFiles: []
    }))
    
    const uploadPromises = pendingFiles.map(async (file) => {
      try {
        const onProgress = (percent) => {
          setUploadStatus(prev => ({
            ...prev,
            progress: {
              ...prev.progress,
              [file.uid]: { percent, status: 'uploading' }
            }
          }))
        }
        
        const uploadResult = await uploadFileWithProgress(file, onProgress)
        newlyUploadedImages.push(uploadResult.url)
        if (uploadResult.fileKey) newlyUploadedFileKeys.push(uploadResult.fileKey)
        
        // Update fileList with uploaded status
        setFileList(prev => prev.map(f => {
          if (f.uid === file.uid) {
            return { ...f, status: 'done', url: uploadResult.url, fileKey: uploadResult.fileKey }
          }
          return f
        }))
        
        // Mark as completed
        setUploadStatus(prev => ({
          ...prev,
          progress: {
            ...prev.progress,
            [file.uid]: { percent: 100, status: 'done' }
          }
        }))
        
        return { success: true, file }
      } catch (error) {
        console.error('Upload failed for', file.name, ':', error)
        failedFiles.push(file)
        
        setUploadStatus(prev => ({
          ...prev,
          progress: {
            ...prev.progress,
            [file.uid]: { percent: 0, status: 'error' }
          },
          failedFiles: [...prev.failedFiles, file]
        }))
        
        return { success: false, file, error }
      }
    })
    
    const results = await Promise.all(uploadPromises)
    const allSuccess = results.every(r => r.success)
    
    setUploadStatus(prev => ({ ...prev, isUploading: false }))
    
    if (!allSuccess) {
      message.error('部分图片上传失败，请重试')
      return { success: false, uploadedImages: [], failedFiles }
    }
    
    return { 
      success: true, 
      uploadedImages: [...previouslyUploadedImages, ...newlyUploadedImages],
      fileKeys: [...previouslyUploadedFileKeys, ...newlyUploadedFileKeys]
    }
  }

  const retryUpload = async (file) => {
    const onProgress = (percent) => {
      setUploadStatus(prev => ({
        ...prev,
        progress: {
          ...prev.progress,
          [file.uid]: { percent, status: 'uploading' }
        }
      }))
    }
    
    try {
      const uploadResult = await uploadFileWithProgress(file, onProgress)
      
      setFileList(prev => prev.map(f => {
        if (f.uid === file.uid) {
          return { ...f, status: 'done', url: uploadResult.url, fileKey: uploadResult.fileKey }
        }
        return f
      }))
      
      setUploadStatus(prev => ({
        ...prev,
        progress: {
          ...prev.progress,
          [file.uid]: { percent: 100, status: 'done' }
        },
        failedFiles: prev.failedFiles.filter(f => f.uid !== file.uid)
      }))
      
      message.success(`${file.name} 上传成功`)
    } catch (error) {
      message.error(`${file.name} 重试失败`)
    }
  }

  const handleSubmit = async () => {
    console.log('[DEBUG] ==== handleSubmit START ====')
    
    try {
      const values = await form.validateFields()
      
      // Check if any files are uploading or failed
      if (uploadStatus.isUploading) {
        message.warning('请等待图像上传完成')
        return
      }
      
      if (uploadStatus.failedFiles.length > 0) {
        message.error('请先处理上传失败的图片')
        return
      }
      
      setSubmitting(true)
      
      console.log('[DEBUG] Form values:', values)
      
      // Validate level is selected
      if (!values.level_id) {
        message.error('请选择乐器分级')
        setSubmitting(false)
        return
      }
      
      // Upload pending files first and get the uploaded image URLs
      let images = []
      let fileKeys = []
      if (fileList.length > 0) {
        const uploadResult = await uploadPendingFiles()
        console.log('[DEBUG] Upload result:', uploadResult)
        if (!uploadResult.success) {
          console.error('[DEBUG] Upload failed, aborting submit')
          setSubmitting(false)
          return
        }
        images = uploadResult.uploadedImages || []
        fileKeys = uploadResult.fileKeys || []
      }
      
      console.log('[DEBUG] Final images array:', images)
      
      // Upload video file if present
      let videoUrl = values.video || ''
      if (videoFileList.length > 0 && videoFileList[0].size) {
        setVideoUploading(true)
        try {
          const videoResult = await uploadFileWithProgress(videoFileList[0], () => {})
          videoUrl = videoResult.url
          if (videoResult.fileKey) fileKeys.push(videoResult.fileKey)
          setVideoFileList([{ ...videoFileList[0], status: 'done', url: videoResult.url, fileKey: videoResult.fileKey }])
        } catch (err) {
          console.error('Video upload failed:', err)
          message.error('视频上传失败')
          setSubmitting(false)
          setVideoUploading(false)
          return
        } finally {
          setVideoUploading(false)
        }
      }
      
      // Prepare form data - add sn, category_id, site_id, level_id, properties
      const formData = {
        sn: values.sn,
        category_id: values.category_id,
        site_id: values.site_id,
        level_id: values.level_id,
        description: values.description,
        images: images,
        video: videoUrl,
        poster: values.poster || '',
        status: initialData ? (values.status || loadedData?.status || 'available') : 'available',
      }

      // #3568: price fields are manager-only. Non-managers omit them entirely so
      // profile edits keep working and existing pricing is preserved.
      if (isInventoryManagerRole(readCachedBusinessRole())) {
        // 解析既有 pricing（编辑模式）用于押金空值兜底（#2045：不支持 0 押金，防 JSONB 覆盖丢键）
        const existingPricingData = (initialData || loadedData)?.pricing
        const existingDeposit = (() => {
          if (!existingPricingData) return undefined
          const parsed = typeof existingPricingData === 'string' ? JSON.parse(existingPricingData) : existingPricingData
          const arr = Array.isArray(parsed) ? parsed : [parsed]
          return arr[0]?.deposit
        })()
        Object.assign(formData, {
          base_daily_rate: values.base_daily_rate || 0,
          total_price: values.total_price || 0,
          deposit: values.deposit != null ? values.deposit : undefined,
          deposit_reduced_enabled: !!values.deposit_reduced_enabled,
          deposit_reduced: values.deposit_reduced_enabled ? (values.deposit_reduced ?? 0) : null,
          pricing: {
            daily_rent: values.base_daily_rate || 0,
            deposit: values.deposit != null ? values.deposit : (existingDeposit ?? undefined),
            overdue_daily_fee: values.overdue_daily_fee || values.base_daily_rate || 0,
          },
        })
      }
      
      // Add dynamic properties
      const instrumentProps = {}
      properties.forEach(prop => {
        const propValue = values[`prop_${prop.id}`]
        if (propValue) {
          instrumentProps[prop.name] = propValue
        }
      })
      if (Object.keys(instrumentProps).length > 0) {
        formData.properties = instrumentProps
      }
      
      console.log('[DEBUG] ==== PREPARING TO SEND POST /api/instruments ====')
      console.log('[DEBUG] Request body (formData):', JSON.stringify(formData, null, 2))
      console.log('[DEBUG] ==== LAUNCHING REQUEST ====')
      
      // Submit to API — #2046: 走 request() 生命周期（滑窗续期/401 重放），
      // endpoint 为相对路径（request() 内拼 API_BASE_URL，防 /api/api 重复）
      const editData = initialData || loadedData
      const endpoint = editData ? `/instruments/${editData.id}` : '/instruments'

      const result = editData
        ? await api.put(endpoint, formData)
        : await api.post(endpoint, formData)

      console.log('[DEBUG] Response code:', result?.code)
      if (result.code === 20000 || result.code === 20100) {
        // Bind uploaded media files to the instrument
        const instrumentId = initialData?.id || editData?.id || result.data?.id
        if (instrumentId && fileKeys.length > 0) {
          try {
            await instrumentsApi.createMedia(instrumentId, {
              batch_type: 'shipping',
              is_display: true,
              files: fileKeys.map((key, i) => {
                const allFiles = [...fileList, ...(videoFileList || [])]
                const f = allFiles.find(f => f.fileKey === key)
                const ext = key.split('.').pop()?.toLowerCase()
                const isVideo = f?.type?.startsWith('video/') || ['mp4', 'webm', 'mov', 'avi', 'mkv'].includes(ext)
                return { file_key: key, file_type: isVideo ? 'video' : 'image', sort_order: i }
              })
            })
          } catch (mediaErr) {
            console.warn('[Media] Failed to bind media:', mediaErr)
          }
        }

        // Upload cover image after instrument creation — #2046: api.uploadFile 走 request()
        // 生命周期（原 api.defaults 死代码导致 TypeError、封面上传必失败）
        if (coverFile && instrumentId) {
          try {
            const coverFormData = new FormData()
            coverFormData.append('file', coverFile)
            const coverResult = await api.uploadFile(`/instruments/${instrumentId}/cover-image`, coverFormData)
            if (coverResult.code === 20000) {
              message.success('封面图已上传')
            } else {
              message.warning('封面图上传失败: ' + (coverResult.message || ''))
            }
          } catch (coverErr) {
            message.warning('封面图上传异常: ' + coverErr.message)
          }
          setCoverFile(null)
        }

        message.success(initialData ? '更新成功' : '创建成功')
        console.log('[DEBUG] onSubmit callback:', onSubmit, 'type:', typeof onSubmit, 'isPageMode:', isPageMode)
        // Check page mode first - in page mode, redirect regardless of onSubmit
        if (isPageMode) {
          console.log('[DEBUG] Page mode, redirecting to /instruments/list')
          navigate('/instruments/list')
        } else if (typeof onSubmit === 'function') {
          console.log('[DEBUG] Calling onSubmit callback, will refresh list')
          onSubmit(result.data)
        } else {
          console.warn('[DEBUG] No onSubmit callback and not page mode, keeping modal open')
        }
        form.resetFields()
        setFileList([])
        setVideoFileList([])
        setUploadStatus({ isUploading: false, progress: {}, failedFiles: [] })
      } else {
        throw new Error(result.message || '提交失败')
      }
    } catch (error) {
      if (error.errorFields) {
        console.error('Validation failed:', error)
      } else {
        message.error(userFacingErrorMessage(error, '提交失败'))
      }
    } finally {
      setSubmitting(false)
    }
  }

  // 检测编辑模式：路由为 /instruments/:id/edit 或 :id/new
  const isEditMode = window.location.pathname.includes('/edit') && !window.location.pathname.includes('/edit/new')
  const title = (initialData || isEditMode) ? '编辑乐器' : '新增乐器'

  // For modal mode (List.jsx), render as Modal. For page mode (routes), render as flat page
  const renderFormContent = () => (
    <Form
      form={form}
      layout="vertical"
      style={{ marginRight: '16px' }}
      initialValues={{
        status: 'active'
      }}
    >
      <Divider orientation="left">基本信息</Divider>
        
        <Row gutter={16}>
          <Col span={12}>
            <Form.Item
              name="sn"
              label="识别码"
              rules={[
                { required: true, message: '请输入识别码' },
                { validator: () => snDuplicate ? Promise.reject('识别码已存在') : Promise.resolve() }
              ]}
              validateTrigger="onBlur"
            >
              <Input 
                placeholder="请输入唯一识别码" 
                suffix={snChecking && <LoadingOutlined />}
                onChange={e => handleSnChange(e.target.value)}
              />
            </Form.Item>
          </Col>
          
          <Col span={12}>
              <Form.Item
                name="category_id"
                label={
                  <span>
                    乐器分类
                    {canManageCategories && (
                      <a href="/instruments/categories" target="_blank" rel="noopener noreferrer" style={{ marginLeft: 8, fontSize: 12 }}>
                        <LinkOutlined /> 管理
                      </a>
                    )}
                  </span>
                }
                rules={[{ required: true, message: '请选择分类' }]}
              >
                <TreeSelect
                  treeData={(() => {
                    // #2043: 当前分类不在树中时补一个仅用于显示分类名的节点（避免展示 UUID）
                    const cid = loadedData?.category_id
                    if (!cid) return categoryTree
                    const stack = [...categoryTree]
                    while (stack.length) {
                      const n = stack.pop()
                      if (n.value === cid) return categoryTree
                      if (n.children) stack.push(...n.children)
                    }
                    const label = categoryNameById[cid] || loadedData?.category_name || '未知分类'
                    return [{ key: cid, title: label, value: cid }, ...categoryTree]
                  })()}
                  placeholder="请选择分类"
                  treeDefaultExpandAll
                  fieldNames={{ title: 'title', value: 'value', children: 'children' }}
                  loadData={loadCategoryChildren}
                  loading={categoryLoading}
                />
              </Form.Item>
          </Col>

          <Col span={12}>
            <Form.Item
              name="level_id"
              label="乐器分级"
              rules={[{ required: true, message: '请选择乐器分级' }]}
            >
              <Select placeholder="请选择乐器分级">
                {levels.map(level => (
                  <Select.Option key={level.id} value={level.id}>
                    {level.caption}
                  </Select.Option>
                ))}
              </Select>
            </Form.Item>
          </Col>
        </Row>

        <Row gutter={16}>
          <Col span={12}>
            <Form.Item
              name="site_id"
              label={
                <span>
                  归属网点
                  {canManageSites && (
                    <a href="/organization/sites" target="_blank" rel="noopener noreferrer" style={{ marginLeft: 8, fontSize: 12 }}>
                      <LinkOutlined /> 管理
                    </a>
                  )}
                </span>
              }
              rules={[{ required: true, message: '请选择网点' }]}
            >
              <TreeSelect
                treeData={siteTree}
                placeholder="请选择归属网点"
                treeDefaultExpandAll
                loadData={loadSiteChildren}
                fieldNames={{ title: 'title', value: 'value', children: 'children' }}
                showSearch
                disabled={siteLocked}
              />
            </Form.Item>
          </Col>

        </Row>
        {console.log('[DEBUG RENDER Form] Properties at render time:', properties, 'Length:', properties?.length)}
        {properties.length > 0 && (
          <>
            <Divider orientation="left">动态属性</Divider>
            <Row gutter={16}>
              {properties.map(prop => (
                <Col span={12} key={prop.id}>
                  <Form.Item
                    name={`prop_${prop.id}`}
                    label={
                      <div>
                        {prop.name}
                        {prop.description && (
                          <div style={{ fontSize: '12px', color: '#8c8c8c', fontWeight: 'normal' }}>
                            ({prop.description})
                          </div>
                        )}
                      </div>
                    }
                    required={prop.is_required}
                  >
                    <AutoComplete 
                      placeholder={`请选择或输入${prop.name}`}
                      allowClear
                      showSearch
                      filterOption={false}
                      onSearch={async (value) => {
                        if (!value || value.length < 1) return
                        try {
                          const scope = {}
                          if (prop.scope_type === 'category') {
                            scope.categoryId = form.getFieldValue('category_id')
                          } else if (prop.scope_type === 'property' && prop.related_property_id) {
                            scope.parentValue = form.getFieldValue(`prop_${prop.related_property_id}`)
                          }
                          const result = await propertiesApi.searchOptions(prop.id, value, 3, scope)
                          if (result.code === 20000 && result.data) {
                            const updatedProps = properties.map(p => {
                              if (p.id === prop.id) {
                                return { ...p, _searchOptions: result.data }
                              }
                              return p
                            })
                            setProperties(updatedProps)
                          }
                        } catch (err) {
                          console.warn('Property search failed:', err)
                        }
                      }}
                      options={(prop._searchOptions || prop.options || []).map(opt => ({
                        value: typeof opt === 'string' ? opt : opt.value,
                        label: typeof opt === 'string' ? opt : (opt.frequency > 0 ? `${opt.value} (${opt.frequency})` : opt.value)
                      }))}
                    >
                    </AutoComplete>
                  </Form.Item>
                </Col>
              ))}
            </Row>
          </>
        )}
        {properties.length === 0 && propertiesLoading && (
          <div>加载动态属性中...</div>
        )}
        {properties.length === 0 && !propertiesLoading && canManageProperties && (
          <>
            <Divider orientation="left">动态属性</Divider>
            <div style={{ padding: '16px', textAlign: 'center', color: '#999' }}>
              <p>暂无动态属性配置</p>
              <Button 
                type="link" 
                onClick={() => window.location.href = '/instruments/properties'}
              >
                前往属性管理页面 →
              </Button>
            </div>
          </>
        )}

        <Form.Item
          name="description"
          label="描述"
          rules={[{ max: 500, message: '描述不能超过500个字符' }]}
        >
          <TextArea rows={3} placeholder="请输入乐器描述" />
        </Form.Item>

        {hasPricePerm && (
          <Card title="定价设置" size="small" style={{ marginBottom: 16 }}>
            <Form.Item label="第一阶梯日均价(¥)" name="base_daily_rate">
              <InputNumber min={0} precision={2} style={{ width: 200 }} placeholder="输入后预览阶梯价格" onChange={(val) => setBaseDailyRate(val)} />
            </Form.Item>
            <Form.Item label="总价(¥)" name="total_price">
              <InputNumber min={0} precision={2} prefix="¥" style={{ width: 200 }} placeholder="乐器总价" onChange={(val) => setTotalPrice(val)} />
            </Form.Item>
             <Form.Item label="押金(¥)" name="deposit" extra="0 = 零押金乐器（无需担保人/推荐信）">
                <InputNumber min={0} precision={2} prefix="¥" style={{ width: 200 }}
                  placeholder={(() => {
                    const fv = form.getFieldsValue()
                    const fp = parseFloat(fv.total_price)
                    const dr = parseFloat(fv.base_daily_rate) || 0
                    if (merchantPricingConfig && typeof merchantPricingConfig === 'object') {
                      if (merchantPricingConfig.deposit_mode === 'ratio') {
                        return fp > 0
                          ? `建议 ¥${(fp * (merchantPricingConfig.deposit_ratio || 0.3)).toFixed(0)} (总价×${merchantPricingConfig.deposit_ratio || 0.3})`
                          : `建议 ¥${(dr * (merchantPricingConfig.deposit_multiplier || 7)).toFixed(0)} (日租金×${merchantPricingConfig.deposit_multiplier || 7})`
                      }
                      return `固定 ¥${merchantPricingConfig.deposit_fixed || 0}`
                    }
                    return fp > 0
                      ? `建议: ¥${(fp * 0.3).toFixed(0)} (总价×0.3)`
                      : `建议: ¥${dr * 7} (日租金×7)`
                  })()} />
             </Form.Item>
             <Form.Item label="差额押金（可选）" style={{ marginBottom: 0 }}>
               <Space align="start">
                 <Form.Item name="deposit_reduced_enabled" valuePropName="checked" noStyle>
                   <Switch />
                 </Form.Item>
                 <Form.Item noStyle shouldUpdate={(prev, cur) => prev.deposit_reduced_enabled !== cur.deposit_reduced_enabled || prev.deposit !== cur.deposit}>
                   {({ getFieldValue }) => getFieldValue('deposit_reduced_enabled') ? (
                     <Form.Item
                       name="deposit_reduced"
                       noStyle
                       rules={[{
                         validator: (_, v) => {
                           const full = getFieldValue('deposit')
                           if (v != null && full != null && Number(v) > Number(full)) {
                             return Promise.reject(new Error('差额押金不能大于全额押金'))
                           }
                           return Promise.resolve()
                         },
                       }]}
                     >
                       <InputNumber min={0} precision={2} prefix="¥" placeholder="0 = 差额 0，仍需资格/担保人" style={{ width: 260 }} />
                     </Form.Item>
                   ) : null}
                 </Form.Item>
               </Space>
             </Form.Item>
            <Form.Item label="逾期日费(¥/天)" name="overdue_daily_fee">
              <InputNumber min={0} precision={2} prefix="¥" style={{ width: 200 }} />
            </Form.Item>

             {(() => {
               const fv = form.getFieldsValue()
               const fp = parseFloat(fv.total_price) || 0
               const dr = parseFloat(fv.base_daily_rate) || 0
               if ((dr <= 0 && fp <= 0) || !merchantPricingConfig || !merchantPricingConfig.tiers) return null
               return (
               <div className="pricing-preview" style={{ background: '#f5f5f5', padding: 12, borderRadius: 4 }}>
                 <p style={{ fontWeight: 500, marginBottom: 8 }}>阶梯价格预览（基于商户定价策略）：</p>
                 {merchantPricingConfig.tiers.map((tier, i) => {
                   const prevDays = i > 0 ? merchantPricingConfig.tiers[i - 1].days_max : 0
                   const daysDisplay = tier.days_max === -1 ? `${prevDays + 1}天以上` : `1-${tier.days_max}天`
                   const rate = tier.discount_percent > 0
                     ? dr * (1 - tier.discount_percent / 100)
                     : dr
                   const dailyRateDisplay = dr > 0 ? rate.toFixed(0) : '-'
                   return (
                     <div key={i} style={{ fontSize: 14, lineHeight: '28px' }}>
                       <span style={{ fontWeight: 500 }}>{tier.name}</span>
                       <span style={{ color: '#999', marginLeft: 8 }}>({daysDisplay})</span>
                       <span style={{ marginLeft: 12 }}>¥{dailyRateDisplay}/天</span>
                       {tier.discount_percent > 0 && <Tag color="green" style={{ marginLeft: 8 }}>{tier.discount_percent}%折扣</Tag>}
                     </div>
                   )
                 })}
                 <div style={{ borderTop: '1px solid #e8e8e8', marginTop: 8, paddingTop: 8, fontSize: 14 }}>
                   押金: ¥{merchantPricingConfig.deposit_mode === 'ratio'
                      ? (fp > 0
                          ? (fp * (merchantPricingConfig.deposit_ratio || 0.3)).toFixed(0)
                          : (dr * (merchantPricingConfig.deposit_multiplier || 7)).toFixed(0))
                      : (merchantPricingConfig.deposit_fixed || 0)}
                 </div>
               </div>
               )
             })()}
             {usingDefaultConfig && <span style={{ color: '#999' }}>使用系统默认定价策略</span>}
             {merchantPricingConfig && <span style={{ color: '#999' }}>使用商户定价策略</span>}
          </Card>
        )}

        {initialData && (
        <>
        <Divider orientation="left">图片和视频</Divider>
        
        <Form.Item
          label="展示图像"
          extra="拖拽可调整图片顺序，建议尺寸 800x600"
        >
          <div>
            <Upload
              listType="picture-card"
              fileList={fileList}
              onChange={handleUploadChange}
              beforeUpload={beforeUpload}
              multiple
              accept="image/*"
              showUploadList={false}
            >
              <div>
                <UploadOutlined />
                <div style={{ marginTop: 8 }}>点击或拖拽上传</div>
              </div>
            </Upload>
            
            {/* Drag and drop sortable image list */}
            {fileList.length > 0 && (
              <DndContext sensors={sensors} onDragEnd={handleDragEnd}>
                <SortableContext items={fileList.map(f => f.uid)} strategy={verticalListSortingStrategy}>
                  <div className="mt-4">
                     {fileList.map((file) => (
                       <SortableImageItem 
                         key={file.uid} 
                         file={file} 
                         onRemove={removeImage}
                         uploadStatus={uploadStatus}
                         onRetry={retryUpload}
                       />
                     ))}
                  </div>
                </SortableContext>
              </DndContext>
            )}
          </div>
        </Form.Item>

        <Form.Item
          name="video"
          label="视频"
        >
          <Upload
            maxCount={1}
            accept="video/*"
            fileList={videoFileList}
            beforeUpload={(file) => {
              setVideoFileList([file])
              return false
            }}
            onRemove={() => {
              setVideoFileList([])
              form.setFieldsValue({ video: '' })
            }}
          >
            <Button icon={<UploadOutlined />}>选择视频文件</Button>
          </Upload>
          {videoUploading && <Progress percent={100} status="active" size="small" style={{ width: 200, marginTop: 8 }} />}
          {form.getFieldValue('video') && (
            <video
              src={form.getFieldValue('video')}
              controls
              style={{ maxWidth: '100%', maxHeight: 200, marginTop: 8 }}
            />
          )}
        </Form.Item>

        <Form.Item label="海报" extra="建议宽度不超过 750px，适配手机阅读">
          <Upload
            maxCount={1}
            accept="image/*"
            showUploadList={false}
            {...antdUploadProps(
              (result) => form.setFieldsValue({ poster: result.url }),
              { onError: (e) => message.error(userFacingErrorMessage(e, '上传失败')) }
            )}
          >
            {form.getFieldValue('poster') ? (
              <div className="relative">
                <img src={form.getFieldValue('poster')} alt="poster" className="w-32 h-20 object-cover rounded border" />
                <div className="absolute top-0 right-0 -mt-1 -mr-1 w-5 h-5 bg-red-500 text-white rounded-full flex items-center justify-center text-xs cursor-pointer"
                  onClick={(e) => { e.stopPropagation(); form.setFieldsValue({ poster: '' }) }}>×</div>
              </div>
            ) : (
              <Button icon={<UploadOutlined />}>选择海报图片</Button>
            )}
          </Upload>
          {form.getFieldValue('poster') && (
            <div className="mt-1 text-xs text-gray-400">点击缩略图可替换</div>
          )}
        </Form.Item>

        <Form.Item label="封面图" extra="72x72 缩略图，建议上传大于 72x72 的图片">
          <Upload
            maxCount={1}
            accept="image/*"
            showUploadList={false}
            beforeUpload={(file) => {
              setCoverFile(file)
              return false
            }}
          >
            {coverFile ? (
              <img src={URL.createObjectURL(coverFile)} alt="cover" className="w-16 h-16 object-cover rounded border" />
            ) : initialData?.cover_image ? (
              <div className="relative">
                <img src={initialData.cover_image} alt="cover" className="w-16 h-16 object-cover rounded border" />
                <div className="absolute top-0 right-0 -mt-1 -mr-1 w-5 h-5 bg-red-500 text-white rounded-full flex items-center justify-center text-xs cursor-pointer"
                  onClick={(e) => { e.stopPropagation(); setCoverFile(null); initialData.cover_image = '' }}>×</div>
              </div>
            ) : (
              <Button icon={<UploadOutlined />}>选择封面图</Button>
            )}
          </Upload>
        </Form.Item>
        </>
        )}

        <Form.Item>
          <Space>
            <Button 
              onClick={() => {
                window.location.href = '/instruments/list'
              }}
            >
              取消
            </Button>
            <Button 
              type="primary"
              onClick={handleSubmit}
               loading={submitting || uploadStatus.isUploading}
               disabled={submitting || uploadStatus.failedFiles.length > 0}
            >
              提交
            </Button>
          </Space>
        </Form.Item>
      </Form>
  )

  return isPageMode ? (
    <div style={{ padding: '24px' }}>
      <Card 
        title={title}
      >
        {renderFormContent()}
      </Card>
    </div>
  ) : (
    <Modal
      title={title}
      open={isModalOpen}
      onCancel={onCancel}
      onOk={handleSubmit}
      confirmLoading={loading || uploadStatus.isUploading}
      okButtonProps={{ 
        disabled: uploadStatus.failedFiles.length > 0,
        loading: uploadStatus.isUploading 
      }}
      width={800}
      styles={{ 
        body: {
          maxHeight: '70vh', 
          overflowY: 'auto', 
          overflowX: 'hidden',
          paddingLeft: '16px'
        }
      }}
    >
      {renderFormContent()}
    </Modal>
  )
}