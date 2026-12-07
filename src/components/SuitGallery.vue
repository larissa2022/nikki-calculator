<script setup>
import { ref, computed, onMounted, watch } from 'vue'
import { contributionService } from '../api/contributionService'
import { supabase } from '../api/supabase'
import { suitService } from '../api/suitService'
import { createSwipePager, useMobileViewport } from '../composables/useMobileViewport'

const props = defineProps({
  wardrobe: { type: Array, required: true }, 
  ownedIds: { type: Array, required: true },
  isLoggedIn: { type: Boolean, default: false }
})

const emit = defineEmits(['update:ownedIds', 'save-cloud', 'refresh-catalog'])

const importText = ref('')
const searchQuery = ref('')
const isRecognizing = ref(false)
const isSuitListLoading = ref(false)
const suitListError = ref('')

const { isMobile } = useMobileViewport()
const showBatchImport = ref(false)
const filterStatus = ref('all') 
const currentPage = ref(1)
// 手机端 2 列 × 4 行 = 8 套适屏展示，PC 端保持 24 套
const pageSize = computed(() => (isMobile.value ? 8 : 24))

const goPrevPage = () => {
  if (currentPage.value > 1) currentPage.value -= 1
}
const goNextPage = () => {
  if (currentPage.value < totalPages.value) currentPage.value += 1
}
const swipePager = createSwipePager({ onPrev: goPrevPage, onNext: goNextPage })

// 🌟 弹窗与临时状态管理
const selectedSuit = ref(null)
const localOwnedIds = ref([]) // 用于在弹窗中暂存勾选状态
const dbSuitList = ref([])

watch([searchQuery, filterStatus, pageSize], () => {
  currentPage.value = 1
})

// 🌟 监听弹窗打开，克隆一份当前的拥有状态
watch(selectedSuit, (newSuit) => {
  if (newSuit) {
    localOwnedIds.value = [...props.ownedIds]
  }
})

const refreshSuits = async () => {
  isSuitListLoading.value = true
  suitListError.value = ''
  try {
    dbSuitList.value = await suitService.getAllSuits()
  } catch (err) {
    console.error('加载套装列表失败:', err)
    suitListError.value = '套装列表刷新失败，请稍后重试。'
  } finally {
    isSuitListLoading.value = false
  }
}

const refreshGallery = async () => {
  emit('refresh-catalog', { immediate: true })
  await refreshSuits()
}

onMounted(async () => {
  await refreshSuits()
})

// ====== 🌟 新增：单件点击切换逻辑 ======
const togglePart = (partId) => {
  const index = localOwnedIds.value.indexOf(partId)
  if (index > -1) {
    localOwnedIds.value.splice(index, 1) // 已有则移除
  } else {
    localOwnedIds.value.push(partId) // 未有则添加
  }
}

// ====== 🌟 新增：确认并保存修改（已登录走悲观云端保存，防止失败分叉） ======
const confirmSuitChanges = () => {
  const nextIds = [...localOwnedIds.value]
  if (props.isLoggedIn) {
    emit('save-cloud', { mode: 'replace', ids: nextIds })
  } else {
    emit('update:ownedIds', nextIds)
  }
  selectedSuit.value = null // 关闭弹窗
}

// ====== 引擎 1：动态聚合出所有套装 ======
const allSuits = computed(() => {
  const suitMap = new Map()

  dbSuitList.value.forEach(suit => {
    if (!suit?.name) return
    suitMap.set(suit.id || suit.name, {
      id: suit.id || null,
      name: suit.name.trim(),
      parts: []
    })
  })
  
  props.wardrobe.forEach(item => {
    const sName = item.suit_name?.trim()
    if (sName) {
      const key = item.suit_id || sName
      if (!suitMap.has(key)) {
        suitMap.set(key, {
          id: item.suit_id || null,
          name: sName,
          parts: []
        })
      }
      suitMap.get(key).parts.push(item)
    }
  })

  const ownedSet = new Set(props.ownedIds)

  return Array.from(suitMap.values()).map(suit => {
    const parts = suit.parts
    const partIds = parts.map(p => p.id)
    const ownedCount = partIds.filter(id => ownedSet.has(id)).length
    const total = parts.length
    return {
      id: suit.id,
      name: suit.name,
      parts,
      partIds,
      total,
      owned: ownedCount,
      isComplete: total > 0 && ownedCount === total,
      percent: total > 0 ? Math.floor((ownedCount / total) * 100) : 0,
      hasParts: total > 0
    }
  }).sort((a, b) => {
    if (a.hasParts !== b.hasParts) return a.hasParts ? -1 : 1
    if (a.isComplete === b.isComplete) return b.percent - a.percent
    return a.isComplete ? 1 : -1
  })
})

const filteredSuits = computed(() => {
  let result = allSuits.value
  const query = searchQuery.value.trim()
  if (query) result = result.filter(s => s.name.includes(query))
  if (filterStatus.value === 'completed') result = result.filter(s => s.isComplete)
  else if (filterStatus.value === 'incomplete') result = result.filter(s => !s.isComplete)
  return result
})

const totalPages = computed(() => Math.max(1, Math.ceil(filteredSuits.value.length / pageSize.value)))
const paginatedSuits = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return filteredSuits.value.slice(start, start + pageSize.value)
})

// ====== AI 扫描与批量导入 ======
const compressImage = (file) => {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(new Error('图片读取失败，请重新选择有效图片'))
    reader.onabort = () => reject(new Error('图片读取已取消'))
    reader.onload = (e) => {
      const img = new Image()
      img.onerror = () => reject(new Error('图片格式损坏或不受支持'))
      img.onload = () => {
        const canvas = document.createElement('canvas')
        const MAX_WIDTH = 800
        let width = img.width
        let height = img.height
        if (width > MAX_WIDTH) {
          height = Math.round((height * MAX_WIDTH) / width)
          width = MAX_WIDTH
        }
        canvas.width = width
        canvas.height = height
        const ctx = canvas.getContext('2d')
        ctx.drawImage(img, 0, 0, width, height)
        resolve(canvas.toDataURL('image/jpeg', 0.7))
      }
      img.src = e.target.result
    }
    reader.readAsDataURL(file)
  })
}

const onFileChange = async (event) => {
  const file = event.target.files[0]
  if (!file) return
  isRecognizing.value = true
  try {
    const compressedBase64 = await compressImage(file)
    const data = await contributionService.recognizeImage(compressedBase64, 'suit')
    importText.value = data?.names || ''
    handleSuitImport()
  } catch (err) {
    alert(`识别失败: ${err.message}`)
  } finally {
    isRecognizing.value = false
    event.target.value = ''
  }
}

const handleSuitImport = () => {
  const inputNames = importText.value.split(/[,，\s\n]+/).map(n => n.trim()).filter(n => n !== '')
  if (inputNames.length === 0) return alert('请输入套装名字哦~')
  let addedCount = 0
  const notFound = []
  const noPartSuits = []
  const updatedOwnedIds = [...props.ownedIds]

  inputNames.forEach(name => {
    const suit = allSuits.value.find(s => s.name === name)
    if (suit) {
      if (suit.partIds.length === 0) {
        noPartSuits.push(name)
        return
      }
      suit.partIds.forEach(id => {
        if (!updatedOwnedIds.includes(id)) {
          updatedOwnedIds.push(id)
          addedCount++
        }
      })
    } else { notFound.push(name) }
  })

  if (addedCount > 0) {
    if (props.isLoggedIn) {
      emit('save-cloud', { mode: 'merge', ids: updatedOwnedIds })
    } else {
      emit('update:ownedIds', updatedOwnedIds)
    }
    alert(`✨ 琉璃共鸣！已提交录入 ${addedCount} 个套装部件！`)
  } else if (noPartSuits.length > 0) {
    alert(`⚠️ 以下套装已收录，但暂无部件数据，暂时无法一键集齐：\n${noPartSuits.join('、')}`)
  } else if (notFound.length === 0) {
    alert('没有录入新部件，可能是已经集齐啦。')
  }

  if (notFound.length > 0) {
    const missingStr = notFound.join('、')
    const wantToSubmit = confirm(`⚠️ 以下套装数据库里还没有：\n${missingStr}\n\n是否要向管理员提报收录这些新套装？`)
    if (wantToSubmit) submitMissingSuits(notFound)
  }
  importText.value = ''
}

const unlockSingleSuit = (suit) => {
  if (!suit.partIds.length) {
    return alert('该套装已收录，但暂无部件数据，暂时无法一键补齐。')
  }
  const updatedOwnedIds = [...props.ownedIds]
  suit.partIds.forEach(id => {
    if (!updatedOwnedIds.includes(id)) updatedOwnedIds.push(id)
  })
  if (props.isLoggedIn) {
    emit('save-cloud', { mode: 'merge', ids: updatedOwnedIds })
  } else {
    emit('update:ownedIds', updatedOwnedIds)
  }
}

const submitMissingSuits = async (namesArray) => {
  if (!props.isLoggedIn) return alert('请先登录后再提报新套装哦~')
  
  // 🌟 新增防呆拦截：如果一次性提报超过 20 个，直接弹回！
  if (namesArray.length > 20) {
    return alert('⚠️ 提报数量太多啦！请确认你提报的是【套装】而不是【散件】哦！一次最多提报 20 个套装。')
  }

  try {
    const { data: { user } } = await supabase.auth.getUser()
    await contributionService.submitMissingSuits(namesArray, user.id)
    alert('✅ 提报成功！已发送给管理员审核，感谢你的贡献！')
    importText.value = '' // 提交成功后顺手清空输入框
  } catch (err) {
    alert(err.message)
  }
}
</script>

<template>
  <div class="suit-gallery">
    
    <div class="batch-import-collapsible">
      <button
        type="button"
        class="batch-toggle-btn"
        :aria-expanded="showBatchImport"
        @click="showBatchImport = !showBatchImport"
      >
        <span>🎁 批量导入 / 扫码唤醒套装</span>
        <span class="batch-toggle-arrow">{{ showBatchImport ? '收起 ▲' : '展开 ▼' }}</span>
      </button>

      <div v-if="showBatchImport" class="batch-import-zone">
        <div class="ai-scan-zone">
          <label class="btn-scan" :class="{ 'scanning': isRecognizing }">
            <span v-if="!isRecognizing">📸 上传【套装图鉴】截图识别</span>
            <span v-else>🔍 AI 正在提取套装基因...</span>
            <input type="file" accept="image/*" @change="onFileChange" :disabled="isRecognizing" hidden />
          </label>
        </div>

        <div class="import-controls">
          <textarea v-model="importText" rows="2" placeholder="或者在这里直接输入套装名字（如：星之海, 韶颜倾城），用逗号或空格隔开..."></textarea>
          <button class="btn-primary" @click="handleSuitImport">一键全部集齐</button>
        </div>
      </div>
    </div>

    <div class="visual-gallery-zone">
      <div class="gallery-header-row">
        <h3>✨ 套装典藏馆</h3>
        <div class="header-controls">
          <div class="filter-tabs">
            <button :class="{ active: filterStatus === 'all' }" @click="filterStatus = 'all'">全部</button>
            <button :class="{ active: filterStatus === 'completed' }" @click="filterStatus = 'completed'">已集齐</button>
            <button :class="{ active: filterStatus === 'incomplete' }" @click="filterStatus = 'incomplete'">未集齐</button>
          </div>
          <button class="btn-refresh" :disabled="isSuitListLoading" @click="refreshGallery">
            {{ isSuitListLoading ? '刷新中...' : '刷新' }}
          </button>
          <input type="text" v-model="searchQuery" class="search-box" placeholder="搜索套装..." />
        </div>
      </div>

      <div v-if="isSuitListLoading" class="gallery-loading">
        正在刷新套装数据...
      </div>

      <div v-else-if="suitListError" class="empty-state error-state">
        <p>{{ suitListError }}</p>
        <button class="btn-refresh" @click="refreshGallery">重试</button>
      </div>

      <template v-else-if="paginatedSuits.length > 0">
        <div class="suit-top-pager" v-if="totalPages > 1">
          <span class="suit-pager-hint">左右滑或点按钮切页</span>
          <div class="suit-inline-pager">
            <button type="button" :disabled="currentPage === 1" @click="goPrevPage" aria-label="上一页">‹</button>
            <span>{{ currentPage }} / {{ totalPages }}</span>
            <button type="button" :disabled="currentPage === totalPages" @click="goNextPage" aria-label="下一页">›</button>
          </div>
        </div>

        <div
          class="suit-grid"
          @touchstart.passive="swipePager.onTouchStart"
          @touchend.passive="swipePager.onTouchEnd"
        >
        <div 
          v-for="suit in paginatedSuits" 
          :key="suit.name" 
          class="suit-card" 
          :class="{ 'is-complete': suit.isComplete }"
          @click="selectedSuit = suit"
        >
          <div class="card-top">
            <span class="suit-name">{{ suit.name }}</span>
            <span class="suit-badge" v-if="suit.isComplete">已集齐</span>
          </div>
          
          <div class="progress-section">
            <div class="progress-info">
            <span class="percent-num">{{ suit.percent }}%</span>
              <span class="count-num">{{ suit.hasParts ? `${suit.owned}/${suit.total}` : '暂无部件' }}</span>
            </div>
            <div class="progress-track">
              <div class="progress-fill" :style="{ width: suit.percent + '%' }"></div>
            </div>
          </div>

          <div v-if="!suit.hasParts" class="no-parts-note">已收录套装，待补部件</div>
          <button class="btn-unlock" v-else-if="!suit.isComplete" @click.stop="unlockSingleSuit(suit)">一键补齐部件</button>
        </div>
        </div>
      </template>

      <div v-else class="empty-state"><p>没有找到符合条件的套装哦~</p></div>

      <div class="pagination" v-if="totalPages > 1">
        <button class="page-btn" :disabled="currentPage === 1" @click="currentPage--">◀ 上一页</button>
        <div class="page-info"><span class="current">{{ currentPage }}</span> / <span class="total">{{ totalPages }}</span></div>
        <button class="page-btn" :disabled="currentPage === totalPages" @click="currentPage++">下一页 ▶</button>
      </div>
    </div>


    <Teleport to="body">
      <Transition name="fade">
        <div v-if="selectedSuit" class="modal-overlay" @click.self="selectedSuit = null">
          <div class="modal-content detail-modal">
            <div class="modal-header">
              <h3>《{{ selectedSuit.name }}》部件清单</h3>
              <button class="btn-close" @click="selectedSuit = null">×</button>
            </div>
            
            <div class="modal-subtitle">
              {{ selectedSuit.hasParts ? '点击部件可快速切换拥有状态' : '该套装已收录，部件数据仍待补全' }}
            </div>

            <div v-if="selectedSuit.hasParts" class="parts-list">
              <div 
                v-for="part in selectedSuit.parts" 
                :key="part.id" 
                class="part-item clickable-part"
                :class="{ 'owned': localOwnedIds.includes(part.id) }"
                @click="togglePart(part.id)"
              >
                <div class="part-status-dot"></div>
                <span class="part-cat">[{{ part.category }}]</span>
                <span class="part-name">{{ part.name }}</span>
                <span class="owned-tag" v-if="localOwnedIds.includes(part.id)">已拥有</span>
                <span class="unowned-tag" v-else>未拥有</span>
              </div>
            </div>
            <div v-else class="modal-empty-state">
              暂无部件清单。等部件通过图鉴审核并关联到该套装后，这里会自动显示进度。
            </div>

            <div v-if="selectedSuit.hasParts" class="modal-actions">
              <button class="btn-primary" @click="confirmSuitChanges">
                ✅ 确认并保存修改
              </button>
              <button 
                class="btn-outline" 
                v-if="localOwnedIds.filter(id => selectedSuit.partIds.includes(id)).length < selectedSuit.total"
                @click="localOwnedIds.push(...selectedSuit.partIds.filter(id => !localOwnedIds.includes(id)))"
              >
                ✨ 一键补齐当前套装
              </button>
            </div>
          </div>
        </div>
      </Transition>
    </Teleport>

  </div>
</template>

<style scoped>
/* ==========================================
   🌟 1. 核心容器排版
   ========================================== */
.suit-gallery { width: 100%; padding: 0; margin: 0; animation: fadeIn 0.4s ease; }
.glass-panel { background: transparent; border: none; padding: 0; box-shadow: none; }

/* ==========================================
   🎁 2. 唤醒套装特区 & 顶部工具栏
   ========================================== */
.zone-header { margin-bottom: 12px; }
.batch-import-collapsible { margin-bottom: 14px; }
.batch-toggle-btn { width: 100%; display: flex; align-items: center; justify-content: space-between; padding: 11px 14px; border-radius: var(--nk-radius-md, 14px); border: 1px solid var(--nk-pink-200, #fbd5e5); background: linear-gradient(135deg, var(--nk-pink-50, #fff7fa), var(--nk-lilac-50, #f9f6ff)); color: var(--nk-primary, #db2777); font-size: 13px; font-weight: 900; cursor: pointer; min-height: 44px; }
.batch-toggle-arrow { font-size: 11px; color: var(--nk-text-soft, #8a8091); }
.batch-import-zone { margin-top: 10px; padding: 12px; border-radius: var(--nk-radius-md, 14px); background: #fff; border: 1px solid var(--nk-line, #f3e6ee); }
.suit-top-pager { display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; gap: 8px; }
.suit-pager-hint { font-size: 11px; color: var(--nk-text-soft, #8a8091); font-weight: 700; }
.suit-inline-pager { display: flex; align-items: center; gap: 8px; }
.suit-inline-pager button { background: #fff; border: 1px solid var(--nk-line, #f3e6ee); width: 32px; height: 32px; border-radius: 50%; color: var(--nk-text-strong, #3b3340); cursor: pointer; font-size: 16px; display: flex; align-items: center; justify-content: center; }
.suit-inline-pager button:disabled { opacity: 0.4; cursor: not-allowed; }
.suit-inline-pager span { font-size: 12px; font-weight: 800; color: var(--nk-text-strong, #3b3340); min-width: 44px; text-align: center; }
.zone-header h2 { margin: 0; color: #db2777; font-size: 18px; font-weight: 900; }
.sub-title { font-size: 11px; color: #94a3b8; font-weight: bold; }

.btn-scan { display: block; width: 100%; text-align: center; background: linear-gradient(135deg, #7c3aed 0%, #f472b6 100%); color: white; padding: 12px; border-radius: 14px; font-size: 13px; font-weight: 800; cursor: pointer; transition: all 0.3s; box-shadow: 0 4px 15px rgba(124, 58, 237, 0.2); margin-bottom: 15px; }
.btn-scan:hover { transform: translateY(-2px); box-shadow: 0 6px 20px rgba(124, 58, 237, 0.3); }
.btn-scan.scanning { filter: grayscale(1); cursor: wait; }

.import-controls { display: flex; flex-direction: column; gap: 10px; }

.divider { display: flex; align-items: center; justify-content: center; margin: 25px 0; position: relative; }
.divider::before, .divider::after { content: ''; flex: 1; height: 1.5px; background: #fbcfe8; }
.heart-deco { margin: 0 15px; color: #f472b6; font-size: 14px; }

/* ==========================================
   ✨ 3. 套装列表网格（精致 4 列版）
   ========================================== */
.gallery-header-row { display: flex; justify-content: space-between; align-items: center; margin-bottom: 20px; flex-wrap: wrap; gap: 15px; }
.gallery-header-row h3 { margin: 0; color: #9333ea; font-size: 16px; font-weight: 900; }
.header-controls { display: flex; gap: 15px; align-items: center; flex-wrap: wrap; }

.filter-tabs { display: flex; background: #f8fafc; padding: 4px; border-radius: 12px; border: 1px solid #e2e8f0; }
.filter-tabs button { background: transparent; border: none; padding: 6px 12px; font-size: 12px; font-weight: bold; color: #64748b; border-radius: 8px; cursor: pointer; transition: all 0.2s; }
.filter-tabs button.active { background: white; color: #9333ea; box-shadow: 0 2px 6px rgba(0,0,0,0.05); }
.btn-refresh { background: #fff; border: 1.5px solid #d8b4fe; color: #9333ea; padding: 7px 12px; border-radius: 12px; font-size: 12px; font-weight: bold; cursor: pointer; transition: all 0.2s; }
.btn-refresh:hover:not(:disabled) { background: #faf5ff; border-color: #a855f7; }
.btn-refresh:disabled { opacity: 0.6; cursor: wait; }

.search-box { padding: 8px 15px; border: 1.5px solid #e9d5ff; border-radius: 20px; font-size: 12px; outline: none; width: 140px; background: #faf5ff; transition: all 0.3s; }
.search-box:focus { border-color: #c084fc; width: 180px; background: #fff; }

.suit-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 12px; }

.suit-card { background: white; border: 1.5px solid #f3e8ff; border-radius: 12px; padding: 12px; display: flex; flex-direction: column; gap: 8px; cursor: pointer; transition: all 0.2s; box-shadow: 0 4px 12px rgba(0,0,0,0.02); }
.suit-card:hover { transform: translateY(-3px); border-color: #d8b4fe; box-shadow: 0 8px 20px rgba(168, 85, 247, 0.1); }
.suit-card.is-complete { background: #fdf2f8; border-color: #fbcfe8; }

.card-top { display: flex; justify-content: space-between; align-items: flex-start; gap: 4px; }
.suit-name { font-size: 13px; font-weight: 900; color: #475569; flex-grow: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.suit-badge { background: #f472b6; color: white; font-size: 9px; font-weight: bold; padding: 2px 4px; border-radius: 6px; flex-shrink: 0;}

.progress-section { display: flex; flex-direction: column; gap: 5px; }
.progress-info { display: flex; justify-content: space-between; align-items: center; }
.percent-num { font-size: 13px; font-weight: 900; color: #a855f7; }
.count-num { font-size: 10px; color: #94a3b8; font-family: monospace; font-weight: bold; }
.progress-track { height: 6px; background: #f1f5f9; border-radius: 10px; overflow: hidden; }
.progress-fill { height: 100%; background: linear-gradient(90deg, #c084fc 0%, #d946ef 100%); border-radius: 10px; transition: width 0.5s ease; }
.is-complete .progress-fill { background: linear-gradient(90deg, #fbcfe8 0%, #f472b6 100%); }

.btn-unlock { background: #fff; border: 1.5px solid #d8b4fe; color: #9333ea; font-size: 11px; font-weight: bold; padding: 6px; border-radius: 8px; cursor: pointer; transition: all 0.2s; margin-top: auto; }
.btn-unlock:hover { background: #9333ea; color: white; }
.no-parts-note { margin-top: auto; background: #f8fafc; border: 1.5px dashed #cbd5e1; color: #94a3b8; font-size: 11px; font-weight: bold; padding: 6px; border-radius: 8px; text-align: center; }
.empty-state { text-align: center; color: #94a3b8; font-size: 13px; padding: 30px 0; grid-column: span 4; }
.gallery-loading { text-align: center; color: #9333ea; background: #faf5ff; border: 1.5px dashed #d8b4fe; border-radius: 14px; padding: 24px; font-size: 13px; font-weight: bold; }
.error-state { color: #e11d48; background: #fff1f2; border: 1.5px dashed #fecdd3; border-radius: 14px; }

.pagination { display: flex; justify-content: center; align-items: center; gap: 20px; margin-top: 30px; }
.page-btn { background: #fff; border: 1.5px solid #e2e8f0; color: #475569; padding: 8px 16px; border-radius: 10px; font-size: 12px; font-weight: bold; cursor: pointer; transition: all 0.2s; }
.page-btn:not(:disabled):hover { border-color: #a855f7; color: #9333ea; box-shadow: 0 4px 10px rgba(168, 85, 247, 0.1); }
.page-btn:disabled { opacity: 0.5; cursor: not-allowed; background: #f8fafc; }
.page-info { font-size: 13px; color: #64748b; font-weight: bold; }
.page-info .current { color: #9333ea; font-size: 15px; }

/* ==========================================
   🖼️ 4. 弹窗与部件列表双列美化
   ========================================== */
.modal-overlay { position: fixed; top: 0; left: 0; width: 100%; height: 100%; background: rgba(0,0,0,0.4); display: flex; align-items: center; justify-content: center; z-index: 2000; backdrop-filter: blur(4px); }
.detail-modal { width: 90%; max-width: 650px; background: white; border-radius: 24px; padding: 25px; box-shadow: 0 20px 50px rgba(0,0,0,0.2); display: flex; flex-direction: column; max-height: 85vh; }
.modal-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 5px; border-bottom: 2px dashed #fdf2f8; padding-bottom: 12px; }
.modal-header h3 { margin: 0; color: #db2777; font-size: 18px; }
.modal-subtitle { font-size: 11px; color: #a855f7; margin-bottom: 15px; font-weight: bold; text-align: center; }
.btn-close { background: #f1f5f9; border: none; font-size: 24px; color: #94a3b8; cursor: pointer; border-radius: 50%; width: 32px; height: 32px; display: flex; align-items: center; justify-content: center; }

.parts-list { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; overflow-y: auto; padding-right: 5px; margin-bottom: 20px; }
.parts-list::-webkit-scrollbar { width: 4px; }
.parts-list::-webkit-scrollbar-thumb { background: #fbcfe8; border-radius: 10px; }
.modal-empty-state { color: #94a3b8; background: #f8fafc; border: 1.5px dashed #e2e8f0; border-radius: 14px; padding: 24px 16px; text-align: center; font-size: 13px; font-weight: bold; margin-bottom: 20px; }

.part-item { display: flex; align-items: center; gap: 8px; padding: 10px 12px; background: #f8fafc; border-radius: 12px; border: 1.5px solid #e2e8f0; transition: all 0.2s; }
.part-item.owned { background: #fdf2f8; border-color: #fbcfe8; }
.part-status-dot { width: 8px; height: 8px; background: #cbd5e1; border-radius: 50%; transition: all 0.2s; flex-shrink: 0;}
.owned .part-status-dot { background: #f472b6; box-shadow: 0 0 8px rgba(244, 114, 182, 0.5); }
.part-cat { font-size: 12px; color: #94a3b8; font-weight: bold; flex-shrink: 0;}
.part-name { font-size: 14px; font-weight: 800; color: #475569; flex-grow: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;}
.owned-tag { font-size: 10px; background: #f472b6; color: white; padding: 3px 6px; border-radius: 8px; font-weight: bold; flex-shrink: 0;}
.unowned-tag { font-size: 10px; background: #f1f5f9; color: #94a3b8; padding: 3px 6px; border-radius: 8px; font-weight: bold; flex-shrink: 0;}

.clickable-part { cursor: pointer; user-select: none; }
.clickable-part:hover { transform: scale(1.02); box-shadow: 0 4px 12px rgba(219, 39, 119, 0.08); border-color: #f472b6; }

.modal-actions { display: flex; flex-direction: column; gap: 10px; }
.btn-outline { background: white; color: #a855f7; border: 1.5px solid #d8b4fe; padding: 12px; border-radius: 14px; font-weight: bold; cursor: pointer; transition: all 0.2s; font-size: 14px;}
.btn-outline:hover { background: #faf5ff; border-color: #a855f7; }

/* ==========================================
   📱 5. 手机端专属适配策略（对齐全局 Design Tokens）
   ========================================== */
@media (max-width: 767px) {
  .suit-gallery { padding: 0; flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .batch-import-collapsible, .gallery-header-row, .suit-top-pager { flex-shrink: 0; }
  .visual-gallery-zone { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  /* 批量导入面板展开时限制高度并内滚，避免顶出套装列表 */
  .batch-import-zone { max-height: 38dvh; overflow-y: auto; -webkit-overflow-scrolling: touch; overscroll-behavior-y: contain; }
  .batch-import-zone textarea { font-size: 16px; }
  /* 分段条已标明“套装图鉴”，手机端隐藏重复标题，控制区压缩为两行 */
  .batch-import-collapsible { margin-bottom: 8px; }
  .batch-toggle-btn { min-height: 38px; padding: 8px 12px; font-size: 12.5px; }
  .gallery-header-row { gap: 6px; margin-bottom: 8px; }
  .gallery-header-row h3 { display: none; }
  .header-controls { width: 100%; display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 6px; }
  .search-box { grid-column: 1; grid-row: 1; width: 100%; font-size: 16px; min-height: 36px; padding: 6px 12px; }
  .search-box:focus { width: 100%; border-color: var(--nk-pink-400, #f08ab4); box-shadow: var(--nk-glow); }
  .btn-refresh { grid-column: 2; grid-row: 1; min-height: 36px; padding: 6px 12px; }
  .filter-tabs { grid-column: 1 / -1; grid-row: 2; padding: 3px; border-radius: 999px; }
  .filter-tabs button { flex: 1; min-height: 32px; padding: 4px 8px; border-radius: 999px; }
  .suit-top-pager { margin-bottom: 6px; }
  .suit-inline-pager button { width: 34px; height: 34px; }
  .suit-grid { flex: 1 1 auto; min-height: 0; overflow-y: auto; overflow-x: hidden; -webkit-overflow-scrolling: touch; overscroll-behavior-y: contain; align-content: start; padding-bottom: 6px; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; touch-action: pan-y; }
  .suit-card { padding: 10px; gap: 6px; border-color: var(--nk-line, #f3e6ee); border-radius: var(--nk-radius-md, 14px); }
  .suit-card:hover { transform: none; }
  .suit-card:active { transform: scale(0.98); }
  .suit-name { font-size: 13px; color: var(--nk-text-strong, #3b3340); }
  .btn-unlock, .no-parts-note { min-height: 32px; padding: 5px; }
  .empty-state { grid-column: 1 / -1; padding: 20px 0; }
  .detail-modal { width: 94% !important; max-width: none; max-height: 82dvh; padding: 18px 16px calc(18px + env(safe-area-inset-bottom, 0px)) !important; border-radius: 20px; }
  .parts-list { grid-template-columns: 1fr; gap: 8px; flex: 1 1 auto; min-height: 0; -webkit-overflow-scrolling: touch; overscroll-behavior-y: contain; margin-bottom: 12px; }
  .modal-header, .modal-subtitle, .modal-actions { flex-shrink: 0; }
  .pagination { display: none; }
  .page-btn { min-height: 36px; padding: 6px 14px; }
}
</style>
