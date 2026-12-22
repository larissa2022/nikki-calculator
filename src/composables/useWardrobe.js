import { ref, computed } from 'vue'
import { supabase } from '../api/supabase'
import { createLatestIdentityRequestGuard } from '../utils/latestIdentityRequest'
import { CLOTHES_CATALOG_SELECT, fetchRowsConcurrently } from '../utils/catalogPagination'

const SUPABASE_PAGE_SIZE = 1000
const SUPABASE_PAGE_CONCURRENCY = 6
const SUPABASE_PAGE_TIMEOUT_MS = 15000
const SUPABASE_PAGE_RETRY_LIMIT = 2
const SUPABASE_RETRY_BACKOFF_MS = 400
const INDEXED_DB_TIMEOUT_MS = 3000
const CLOTHES_COUNT_TIMEOUT_MS = 5000
const CATALOG_CACHE_TTL_MS = 15 * 60 * 1000 // 15 分钟自动后台校验更新，避免就地纠错/关卡修改永不刷新
const FORCE_REFRESH_MIN_INTERVAL_MS = 30 * 1000

const isDebugMode = () => {
  if (typeof window === 'undefined') return false
  try {
    const params = new URLSearchParams(window.location.search)
    return params.get('debug') === '1' || params.get('debug') === 'true'
  } catch (err) {
    return false
  }
}

const withPageTimeout = (promise, label) => new Promise((resolve, reject) => {
  let settled = false
  const finish = (handler, value) => {
    if (settled) return
    settled = true
    clearTimeout(timer)
    handler(value)
  }

  const timer = setTimeout(() => {
    finish(reject, new Error(`${label}超时`))
  }, SUPABASE_PAGE_TIMEOUT_MS)

  Promise.resolve(promise).then(
    value => finish(resolve, value),
    err => finish(reject, err)
  )
})

const sleep = (ms) => new Promise(resolve => setTimeout(resolve, ms))

const fetchPageWithRetry = async (queryFactory, { table, from, onRetry }) => {
  let retryCount = 0

  while (true) {
    try {
      const result = await withPageTimeout(queryFactory(), `${table} offset ${from}`)
      if (result?.error) throw result.error
      return result
    } catch (err) {
      if (retryCount >= SUPABASE_PAGE_RETRY_LIMIT) {
        if (onRetry) onRetry(retryCount, SUPABASE_PAGE_RETRY_LIMIT, err, true)
        throw new Error(`${table} offset ${from} 下载失败：${err?.message || String(err)}`)
      }

      retryCount += 1
      if (onRetry) onRetry(retryCount, SUPABASE_PAGE_RETRY_LIMIT, err)
      await sleep(SUPABASE_RETRY_BACKOFF_MS * retryCount)
    }
  }
}

const fetchAllRows = async (table, selectColumns, applyQuery = query => query, callbacks = {}) => {
  return fetchRowsConcurrently({
    pageSize: SUPABASE_PAGE_SIZE,
    concurrency: callbacks.concurrency || SUPABASE_PAGE_CONCURRENCY,
    totalCount: callbacks.totalCount ?? null,
    onProgress: callbacks.onProgress,
    fetchPage: async (from, to) => {
      const queryFactory = () => {
        let query = supabase
          .from(table)
          .select(selectColumns)
          .range(from, to)

        return applyQuery(query)
      }

      if (callbacks.onPageStart) callbacks.onPageStart(from)
      const { data } = await fetchPageWithRetry(queryFactory, {
        table,
        from,
        onRetry: (retryCount, retryLimit, err, failed = false) => {
          if (failed && callbacks.onPageFailure) callbacks.onPageFailure(from, err)
          else if (callbacks.onPageRetry) callbacks.onPageRetry(from, retryCount, retryLimit, err)
        }
      })

      return data || []
    }
  })
}

const fetchClothesCountWithFallback = async () => {
  let settled = false

  return new Promise(resolve => {
    const finish = result => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      resolve(result)
    }

    const timer = setTimeout(() => {
      finish({ count: null, error: null, timedOut: true })
    }, CLOTHES_COUNT_TIMEOUT_MS)

    supabase
      .from('clothes')
      .select('id', { count: 'exact' })
      .limit(1)
      .then(
        result => finish({
          count: result?.count ?? null,
          error: result?.error || null,
          timedOut: false
        }),
        error => finish({ count: null, error, timedOut: false })
      )
  })
}

const normalizeOwnedIds = (ownedClothes) => {
  if (!Array.isArray(ownedClothes)) return []
  return [...new Set(ownedClothes.filter(Boolean).map(id => String(id)))]
}

const shouldBlockUnsafeShrink = (currentIds, nextIds) => {
  const currentCount = currentIds.length
  const nextCount = nextIds.length
  return currentCount >= 500 && currentCount - nextCount >= 100 && nextCount < currentCount * 0.5
}

// ====== 🌟 本地硬盘 (IndexedDB) 驱动逻辑 ======
const withCacheTimeout = (promise, label) => new Promise(resolve => {
  let settled = false
  const finish = value => {
    if (settled) return
    settled = true
    clearTimeout(timer)
    resolve(value)
  }

  const timer = setTimeout(() => {
    console.warn(`${label}超时，已降级跳过本地缓存`)
    finish(null)
  }, INDEXED_DB_TIMEOUT_MS)

  Promise.resolve(promise).then(
    finish,
    err => {
      console.warn(`${label}失败，已降级跳过本地缓存`, err)
      finish(null)
    }
  )
})

const dbPromise = withCacheTimeout(new Promise(resolve => {
  if (typeof indexedDB === 'undefined') {
    console.warn('IndexedDB不可用，已降级跳过本地缓存')
    resolve(null)
    return
  }

  try {
    const request = indexedDB.open('NikkiCacheDB', 1)
    request.onupgradeneeded = e => {
      const db = e.target.result
      if (!db.objectStoreNames.contains('cache')) db.createObjectStore('cache')
    }
    request.onsuccess = e => resolve(e.target.result)
    request.onerror = () => {
      console.warn('IDB初始化失败，已降级跳过本地缓存', request.error)
      resolve(null)
    }
    request.onblocked = () => {
      console.warn('IDB初始化被阻塞，已降级跳过本地缓存')
      resolve(null)
    }
  } catch (err) {
    console.warn('IDB初始化异常，已降级跳过本地缓存', err)
    resolve(null)
  }
}), 'IDB初始化')

const runCacheTransaction = async (mode, action, label) => {
  const db = await dbPromise
  if (!db) return null

  return withCacheTimeout(new Promise(resolve => {
    try {
      const tx = db.transaction('cache', mode)
      const store = tx.objectStore('cache')

      tx.onabort = () => {
        console.warn(`${label}中断，已降级跳过本地缓存`, tx.error)
        resolve(null)
      }
      tx.onerror = () => {
        console.warn(`${label}失败，已降级跳过本地缓存`, tx.error)
        resolve(null)
      }

      action(store, resolve)
    } catch (err) {
      console.warn(`${label}异常，已降级跳过本地缓存`, err)
      resolve(null)
    }
  }), label)
}

const saveToLocal = async (key, data) => {
  try {
    const pureData = JSON.parse(JSON.stringify(data)) // 脱离 Vue Proxy 魔法
    await runCacheTransaction('readwrite', (store, resolve) => {
      const req = store.put(pureData, key)
      req.onsuccess = () => resolve(true)
      req.onerror = () => {
        console.warn(`写入本地缓存 ${key} 失败，已跳过`, req.error)
        resolve(null)
      }
    }, `写入本地缓存 ${key}`)
  } catch (err) {
    console.warn(`写入本地缓存 ${key} 异常，已跳过`, err)
  }
}

const getFromLocal = async (key) => {
  try {
    return await runCacheTransaction('readonly', (store, resolve) => {
      const req = store.get(key)
      req.onsuccess = () => resolve(req.result || null)
      req.onerror = () => {
        console.warn(`读取本地缓存 ${key} 失败，已改走云端`, req.error)
        resolve(null)
      }
    }, `读取本地缓存 ${key}`)
  } catch (err) {
    console.warn(`读取本地缓存 ${key} 异常，已改走云端`, err)
    return null
  }
}

// ====== 👗 衣柜核心逻辑（模块级单例，避免 App.vue 与子组件状态割裂） ======
const fullWardrobeData = ref([])
const myWardrobeIds = ref([])
const wardrobeSyncStatus = ref('idle')
const wardrobeSyncError = ref('')
const stagesData = ref([])
const isLoading = ref(false)
const loadingDebugMessage = ref('')
const loadingProgress = ref({ loadedPages: 0, totalPages: 0, percent: 0, message: '' })
const loadError = ref('')
const isSaving = ref(false) // 防抖与防并发写的全局锁
const wardrobeRequestGuard = createLatestIdentityRequestGuard()
const myWardrobeSet = computed(() => new Set(myWardrobeIds.value))
let lastCatalogFetchedAt = 0
let catalogRefreshPromise = null

export function useWardrobe() {
  const debugEnabled = isDebugMode()

  const setLoadingDebug = (message) => {
    if (debugEnabled) loadingDebugMessage.value = message || ''
  }

  const updateLoadingProgress = ({ loadedPages = 0, totalPages = 0, percent = null, message = '' }) => {
    loadingProgress.value = {
      loadedPages,
      totalPages,
      percent: percent ?? 0,
      message
    }
  }

  const refreshCatalogFromCloud = async ({ background = false, knownClothesCount = null } = {}) => {
    if (catalogRefreshPromise) return catalogRefreshPromise

    catalogRefreshPromise = (async () => {
      if (!background) {
        setLoadingDebug('并发下载 clothes 数据')
        updateLoadingProgress({
          loadedPages: 0,
          totalPages: knownClothesCount ? Math.ceil(knownClothesCount / SUPABASE_PAGE_SIZE) : 0,
          percent: 5,
          message: '正在连接云端图鉴...'
        })
      }

      const clothesPromise = fetchAllRows('clothes', CLOTHES_CATALOG_SELECT, query => query.order('id'), {
        totalCount: knownClothesCount,
        concurrency: SUPABASE_PAGE_CONCURRENCY,
        onPageStart: offset => {
          setLoadingDebug(`正在并发下载 clothes：offset ${offset}`)
        },
        onProgress: ({ loadedPages, totalPages, percent }) => {
          if (background) return
          if (totalPages > 0) {
            updateLoadingProgress({
              loadedPages,
              totalPages,
              percent: Math.max(5, percent ?? 0),
              message: `正在高速同步图鉴 ${loadedPages}/${totalPages}（${Math.max(5, percent ?? 0)}%）...`
            })
          } else {
            updateLoadingProgress({
              loadedPages,
              totalPages: 0,
              percent: Math.min(95, 10 + loadedPages * 2),
              message: `正在高速同步图鉴（已完成 ${loadedPages} 个分片）...`
            })
          }
        },
        onPageRetry: (offset, retryCount, retryLimit) => {
          setLoadingDebug(`clothes offset ${offset} 超时，重试 ${retryCount}/${retryLimit}`)
        },
        onPageFailure: offset => {
          setLoadingDebug(`clothes offset ${offset} 下载失败`)
        }
      })

      if (!background) setLoadingDebug('下载 stages 数据')
      const stagesPromise = fetchAllRows('stages', '*', query => query.order('id'), {
        concurrency: 2,
        onPageStart: offset => {
          setLoadingDebug(`正在下载 stages：offset ${offset}`)
        },
        onPageRetry: (offset, retryCount, retryLimit) => {
          setLoadingDebug(`stages offset ${offset} 超时，重试 ${retryCount}/${retryLimit}`)
        },
        onPageFailure: offset => {
          setLoadingDebug(`stages offset ${offset} 下载失败`)
        }
      })

      const [clothesRows, stageRows] = await Promise.all([clothesPromise, stagesPromise])

      fullWardrobeData.value = clothesRows.map(item => ({
        ...item,
        suit_name: item.suits?.name || null
      }))
      stagesData.value = stageRows
      lastCatalogFetchedAt = Date.now()
      loadError.value = ''

      if (!background) {
        updateLoadingProgress({
          loadedPages: loadingProgress.value.totalPages || 1,
          totalPages: loadingProgress.value.totalPages || 1,
          percent: 100,
          message: '图鉴同步完成'
        })
      }

      setLoadingDebug('写入本地缓存')
      void Promise.all([
        saveToLocal('fullClothesData_v2', fullWardrobeData.value),
        saveToLocal('stagesData', stagesData.value),
        saveToLocal('catalogCacheMeta_v3', {
          savedAt: lastCatalogFetchedAt,
          clothesCount: fullWardrobeData.value.length,
          stagesCount: stagesData.value.length
        })
      ])
    })()

    try {
      await catalogRefreshPromise
    } finally {
      catalogRefreshPromise = null
    }
  }

  // 1. 初始化加载图鉴 (含智能缓存比对 + TTL 自动后台刷新 + 并发分页加速)
  const loadData = async ({ force = false, minIntervalMs = 0 } = {}) => {
    if (
      force
      && minIntervalMs > 0
      && fullWardrobeData.value.length > 0
      && Date.now() - lastCatalogFetchedAt < minIntervalMs
    ) {
      return
    }

    // 已有内存数据时，强制刷新改为后台静默刷新，不阻塞当前页面操作
    const hasMemoryData = fullWardrobeData.value.length > 0 && stagesData.value.length > 0
    if (force && hasMemoryData) {
      setLoadingDebug('已有图鉴数据，后台静默刷新')
      const { count: cloudCount } = await fetchClothesCountWithFallback()
      void refreshCatalogFromCloud({ background: true, knownClothesCount: cloudCount })
        .then(() => setLoadingDebug('后台刷新图鉴完成'))
        .catch(err => {
          console.warn('后台刷新图鉴失败:', err)
          setLoadingDebug(`后台刷新图鉴失败：${err?.message || String(err)}`)
        })
      return
    }

    isLoading.value = true
    loadError.value = ''
    updateLoadingProgress({ loadedPages: 0, totalPages: 0, percent: 5, message: '正在检查本地缓存...' })
    setLoadingDebug('开始加载图鉴')
    try {
      setLoadingDebug('并行查询 clothes count 与本地缓存')
      const [countResult, localClothes, localStages, cacheMeta] = await Promise.all([
        fetchClothesCountWithFallback(),
        getFromLocal('fullClothesData_v2'),
        getFromLocal('stagesData'),
        getFromLocal('catalogCacheMeta_v3')
      ])
      const { count: cloudCount, error: countError, timedOut: countTimedOut } = countResult

      if (countTimedOut) {
        setLoadingDebug('clothes count 超时，跳过缓存校验')
      } else if (countError) {
        console.warn('clothes count 查询失败，已跳过缓存校验', countError)
        setLoadingDebug('clothes count 失败，跳过缓存校验')
      }

      const hasLocalCache = Array.isArray(localClothes) && localClothes.length > 0
        && Array.isArray(localStages) && localStages.length > 0
      const isCacheExpired = !cacheMeta?.savedAt || (Date.now() - Number(cacheMeta.savedAt) >= CATALOG_CACHE_TTL_MS)
      const shouldRefreshCache = cloudCount === null
        || cloudCount === undefined
        || localClothes?.length !== cloudCount
        || isCacheExpired

      if (!force && hasLocalCache) {
        setLoadingDebug('使用本地缓存')
        fullWardrobeData.value = localClothes
        stagesData.value = localStages
        if (cacheMeta?.savedAt && !lastCatalogFetchedAt) {
          lastCatalogFetchedAt = Number(cacheMeta.savedAt)
        }

        if (shouldRefreshCache) {
          setLoadingDebug('使用本地缓存，后台刷新图鉴')
          void refreshCatalogFromCloud({ background: true, knownClothesCount: cloudCount })
            .then(() => setLoadingDebug('后台刷新图鉴完成'))
            .catch(err => {
              console.warn('后台刷新图鉴失败:', err)
              setLoadingDebug(`后台刷新图鉴失败：${err?.message || String(err)}`)
            })
        } else if (!lastCatalogFetchedAt) {
          lastCatalogFetchedAt = Date.now()
        }

        isLoading.value = false
        return
      } else {
        await refreshCatalogFromCloud({ background: false, knownClothesCount: cloudCount })
      }
      setLoadingDebug('加载完成')
    } catch (err) {
      console.error("加载图鉴失败:", err)
      const errMsg = err?.message || String(err)
      setLoadingDebug(`加载失败：${errMsg}`)
      if (fullWardrobeData.value.length === 0) {
        loadError.value = `图鉴数据加载失败（${errMsg}），请检查网络后点击重试。`
      }
    } finally {
      isLoading.value = false
    }
  }

  // 2. 从云端同步我的衣柜
  const syncWardrobeFromCloud = async (userId) => {
    myWardrobeIds.value = []
    wardrobeSyncError.value = ''

    if (!userId) {
      wardrobeSyncStatus.value = 'idle'
      return
    }

    wardrobeSyncStatus.value = 'loading'
    const request = wardrobeRequestGuard.begin(userId)
    const isCurrentRequest = () => wardrobeRequestGuard.isCurrent(request, userId)
    try {
      const { data, error } = await supabase
        .from('user_wardrobes')
        .select('owned_clothes')
        .eq('user_id', userId)
        .maybeSingle()

      if (error && error.code !== 'PGRST116') throw error
      if (!isCurrentRequest()) return

      myWardrobeIds.value = normalizeOwnedIds(data?.owned_clothes)
      wardrobeSyncStatus.value = 'ready'
    } catch (err) {
      if (!isCurrentRequest()) return
      console.error("☁️ 从云端同步衣柜失败:", err.message)
      myWardrobeIds.value = []
      wardrobeSyncError.value = err?.message || '衣柜读取失败'
      wardrobeSyncStatus.value = 'error'
    }
  }

  const resetWardrobeSession = () => {
    wardrobeRequestGuard.invalidate()
    myWardrobeIds.value = []
    wardrobeSyncStatus.value = 'idle'
    wardrobeSyncError.value = ''
  }

  // 3. 🌟 将我的衣柜存入云端 (悲观更新 + 并发防重入 + 跨账号守卫)
  const saveWardrobeToCloud = async (userId, pendingIds = null, options = {}) => {
    if (!userId) throw new Error('用户未登录')
    if (isSaving.value) throw new Error('衣柜正在同步中，请稍候片刻再试。')

    const inputIds = normalizeOwnedIds(pendingIds || myWardrobeIds.value)
    const saveMode = options.mode || 'replace'
    const saveRequest = wardrobeRequestGuard.begin(userId)
    const isCurrentSave = () => wardrobeRequestGuard.isCurrent(saveRequest, userId)

    isSaving.value = true // 🔒 开启全局并发锁

    try {
      // 🛡️ 防御 1：校验会话有效且当前登录账号与写入目标一致
      const { data: { session }, error: authErr } = await supabase.auth.getSession()
      if (authErr || !session) throw new Error('登录状态已过期，请重新登录！')
      if (session.user?.id !== userId || !isCurrentSave()) {
        throw new Error('当前账号状态已切换，本次衣柜保存已取消。')
      }

      const { data: currentWardrobe, error: fetchError } = await supabase
        .from('user_wardrobes')
        .select('owned_clothes')
        .eq('user_id', userId)
        .maybeSingle()

      if (fetchError && fetchError.code !== 'PGRST116') throw fetchError
      if (!isCurrentSave()) {
        throw new Error('当前账号状态已切换，本次衣柜保存已取消。')
      }

      const cloudIds = normalizeOwnedIds(currentWardrobe?.owned_clothes)
      const dataToSave = saveMode === 'merge'
        ? normalizeOwnedIds([...cloudIds, ...inputIds])
        : inputIds

      if (saveMode !== 'merge' && shouldBlockUnsafeShrink(cloudIds, dataToSave)) {
        throw new Error(`本次保存会把云端衣柜从 ${cloudIds.length} 件减少到 ${dataToSave.length} 件，已自动拦截。请刷新页面后重试。`)
      }

      // 🛡️ 防御 2：强行写入数据库
      const { error } = await supabase
        .from('user_wardrobes')
        .upsert(
          { user_id: userId, owned_clothes: dataToSave },
          { onConflict: 'user_id' }
        )

      if (error) throw error
      if (!isCurrentSave()) {
        return dataToSave
      }

      wardrobeSyncStatus.value = 'ready'
      wardrobeSyncError.value = ''

      // 🛡️ 防御 3：只有数据库明确成功且身份未切换，才更新全局前台数组
      if (pendingIds || saveMode === 'merge') {
        myWardrobeIds.value = dataToSave
      }

      return dataToSave
    } catch (err) {
      console.error('保存云端失败:', err)
      throw err
    } finally {
      isSaving.value = false // 🔓 无论成功失败，解开全局锁
    }
  }

  return {
    fullWardrobeData,
    myWardrobeIds,
    wardrobeSyncStatus,
    wardrobeSyncError,
    stagesData,
    isLoading,
    loadingDebugMessage,
    loadingProgress,
    loadError,
    isSaving,
    myWardrobeSet,
    loadData,
    syncWardrobeFromCloud,
    resetWardrobeSession,
    saveWardrobeToCloud,
    FORCE_REFRESH_MIN_INTERVAL_MS
  }
}
