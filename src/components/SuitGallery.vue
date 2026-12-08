<script setup>
import { ref, computed, onMounted, watch } from 'vue'
import { suitService } from '../api/suitService'
import { getBroadCategory } from '../composables/useScoreEngine'
import { createSwipePager, useMobileViewport } from '../composables/useMobileViewport'
import { formatScoresForDisplay } from '../utils/scoreDisplay'

const props = defineProps({
  wardrobe: { type: Array, required: true },
  ownedIds: { type: Array, required: true },
  isLoggedIn: { type: Boolean, default: false }
})

const emit = defineEmits(['update:ownedIds', 'save-cloud', 'refresh-catalog', 'open-correction'])

// 合体图鉴模式：suits（套装图鉴） / parts（部件图鉴）
const galleryMode = ref('suits')
const searchQuery = ref('')
const isSuitListLoading = ref(false)
const suitListError = ref('')

const { isMobile } = useMobileViewport()
const suitFilterStatus = ref('all') // all / completed / incomplete
const partFilterStatus = ref('all') // all / owned / unowned
const partCategoryFilter = ref('all')
const PART_CATEGORIES = ['发型', '连衣裙', '外套', '上装', '下装', '袜子', '鞋子', '饰品', '妆容', '萤光之灵']

const currentPage = ref(1)
const pageSize = computed(() => {
  if (galleryMode.value === 'parts') return isMobile.value ? 12 : 30
  return isMobile.value ? 8 : 24
})

const selectedSuit = ref(null)
const selectedPart = ref(null)
const localOwnedIds = ref([])
const dbSuitList = ref([])

const ownedSet = computed(() => new Set(props.ownedIds))

watch([galleryMode, searchQuery, suitFilterStatus, partFilterStatus, partCategoryFilter, pageSize], () => {
  currentPage.value = 1
})

watch(selectedSuit, newSuit => {
  if (newSuit) localOwnedIds.value = [...props.ownedIds]
})

const refreshSuits = async () => {
  isSuitListLoading.value = true
  suitListError.value = ''
  try {
    dbSuitList.value = await suitService.getAllSuits()
  } catch (err) {
    console.error('加载套装列表失败:', err)
    suitListError.value = '图鉴刷新失败，请重试'
  } finally {
    isSuitListLoading.value = false
  }
}

const refreshGallery = async () => {
  emit('refresh-catalog', { immediate: true })
  await refreshSuits()
}

onMounted(() => {
  void refreshSuits()
})

// ====== 套装图鉴数据聚合 ======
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
        suitMap.set(key, { id: item.suit_id || null, name: sName, parts: [] })
      }
      suitMap.get(key).parts.push(item)
    }
  })

  return Array.from(suitMap.values()).map(suit => {
    const parts = suit.parts
    const partIds = parts.map(p => p.id)
    const ownedCount = partIds.filter(id => ownedSet.value.has(id)).length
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
  const q = searchQuery.value.trim().toLowerCase()
  if (q) result = result.filter(s => s.name.toLowerCase().includes(q))
  if (suitFilterStatus.value === 'completed') result = result.filter(s => s.isComplete)
  else if (suitFilterStatus.value === 'incomplete') result = result.filter(s => !s.isComplete)
  return result
})

// ====== 部件图鉴数据筛选 ======
const filteredParts = computed(() => {
  const q = searchQuery.value.trim().toLowerCase()
  return props.wardrobe.filter(item => {
    if (!item?.id) return false
    if (partCategoryFilter.value !== 'all' && getBroadCategory(item.category) !== partCategoryFilter.value) {
      return false
    }
    const isOwned = ownedSet.value.has(item.id)
    if (partFilterStatus.value === 'owned' && !isOwned) return false
    if (partFilterStatus.value === 'unowned' && isOwned) return false
    if (q) {
      const nameHit = String(item.name || '').toLowerCase().includes(q)
      const idHit = String(item.game_id || '').toLowerCase().includes(q)
      const suitHit = String(item.suit_name || '').toLowerCase().includes(q)
      if (!nameHit && !idHit && !suitHit) return false
    }
    return true
  })
})

const totalCount = computed(() => (
  galleryMode.value === 'suits' ? filteredSuits.value.length : filteredParts.value.length
))

const totalPages = computed(() => Math.max(1, Math.ceil(totalCount.value / pageSize.value)))

const paginatedSuits = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return filteredSuits.value.slice(start, start + pageSize.value)
})

const paginatedParts = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return filteredParts.value.slice(start, start + pageSize.value)
})

const goPrevPage = () => {
  if (currentPage.value > 1) currentPage.value -= 1
}
const goNextPage = () => {
  if (currentPage.value < totalPages.value) currentPage.value += 1
}
const swipePager = createSwipePager({ onPrev: goPrevPage, onNext: goNextPage })

// ====== 衣柜拥有态操作 ======
const persistOwnedIds = (nextIds, mode = 'replace') => {
  if (props.isLoggedIn) {
    emit('save-cloud', { mode, ids: nextIds })
  } else {
    emit('update:ownedIds', nextIds)
  }
}

const togglePartInSuitModal = partId => {
  const idx = localOwnedIds.value.indexOf(partId)
  if (idx > -1) localOwnedIds.value.splice(idx, 1)
  else localOwnedIds.value.push(partId)
}

const confirmSuitChanges = () => {
  persistOwnedIds([...localOwnedIds.value], 'replace')
  selectedSuit.value = null
}

const unlockSingleSuit = suit => {
  if (!suit.partIds.length) return alert('该套装暂无部件数据')
  const nextSet = new Set(props.ownedIds)
  suit.partIds.forEach(id => nextSet.add(id))
  persistOwnedIds(Array.from(nextSet), 'merge')
}

const toggleSinglePartOwned = item => {
  const nextSet = new Set(props.ownedIds)
  if (nextSet.has(item.id)) {
    nextSet.delete(item.id)
    persistOwnedIds(Array.from(nextSet), 'replace')
  } else {
    nextSet.add(item.id)
    persistOwnedIds(Array.from(nextSet), 'merge')
  }
}

const selectedPartScores = computed(() => {
  if (!selectedPart.value) return []
  return formatScoresForDisplay(selectedPart.value.scores, selectedPart.value.category)
})
</script>

<template>
  <section class="catalog-shell" aria-label="图鉴">
    <!-- 顶部紧凑 2 行控制条 -->
    <div class="catalog-controls">
      <div class="controls-row">
        <div class="mode-pills" role="tablist" aria-label="图鉴类型">
          <button
            type="button"
            role="tab"
            :aria-selected="galleryMode === 'suits'"
            class="mode-pill"
            :class="{ active: galleryMode === 'suits' }"
            @click="galleryMode = 'suits'"
          >
            套装
          </button>
          <button
            type="button"
            role="tab"
            :aria-selected="galleryMode === 'parts'"
            class="mode-pill"
            :class="{ active: galleryMode === 'parts' }"
            @click="galleryMode = 'parts'"
          >
            部件
          </button>
        </div>

        <input
          v-model="searchQuery"
          type="search"
          class="catalog-search"
          :placeholder="galleryMode === 'suits' ? '搜套装名…' : '搜名称 / 短编号 / 套装…'"
        />

        <button
          type="button"
          class="icon-refresh-btn"
          :disabled="isSuitListLoading"
          aria-label="刷新图鉴"
          @click="refreshGallery"
        >
          ↻
        </button>
      </div>

      <div class="controls-row controls-row--sub">
        <div v-if="galleryMode === 'suits'" class="sub-filters">
          <button type="button" class="chip-btn" :class="{ active: suitFilterStatus === 'all' }" @click="suitFilterStatus = 'all'">全部</button>
          <button type="button" class="chip-btn" :class="{ active: suitFilterStatus === 'completed' }" @click="suitFilterStatus = 'completed'">已集齐</button>
          <button type="button" class="chip-btn" :class="{ active: suitFilterStatus === 'incomplete' }" @click="suitFilterStatus = 'incomplete'">未集齐</button>
        </div>

        <div v-else class="sub-filters">
          <select v-model="partCategoryFilter" class="cat-select" aria-label="按部位筛选">
            <option value="all">全部部位</option>
            <option v-for="cat in PART_CATEGORIES" :key="cat" :value="cat">{{ cat }}</option>
          </select>
          <button type="button" class="chip-btn" :class="{ active: partFilterStatus === 'all' }" @click="partFilterStatus = 'all'">全部</button>
          <button type="button" class="chip-btn" :class="{ active: partFilterStatus === 'owned' }" @click="partFilterStatus = 'owned'">已有</button>
          <button type="button" class="chip-btn" :class="{ active: partFilterStatus === 'unowned' }" @click="partFilterStatus = 'unowned'">未有</button>
        </div>

        <div v-if="totalPages > 1" class="inline-pager">
          <button type="button" :disabled="currentPage === 1" @click="goPrevPage" aria-label="上一页">‹</button>
          <span>{{ currentPage }}/{{ totalPages }}</span>
          <button type="button" :disabled="currentPage === totalPages" @click="goNextPage" aria-label="下一页">›</button>
        </div>
      </div>
    </div>

    <!-- 中间唯一内滚卡片网格区 -->
    <div
      class="catalog-body"
      @touchstart.passive="swipePager.onTouchStart"
      @touchend.passive="swipePager.onTouchEnd"
    >
      <div v-if="isSuitListLoading && galleryMode === 'suits'" class="catalog-empty">加载中…</div>
      <div v-else-if="suitListError && galleryMode === 'suits'" class="catalog-empty">
        <p>{{ suitListError }}</p>
        <button type="button" class="chip-btn active" @click="refreshGallery">重试</button>
      </div>

      <!-- 套装图鉴网格 -->
      <template v-else-if="galleryMode === 'suits'">
        <div v-if="paginatedSuits.length === 0" class="catalog-empty">没有匹配的套装</div>
        <div v-else class="card-grid">
          <article
            v-for="suit in paginatedSuits"
            :key="suit.name"
            class="suit-card"
            :class="{ 'is-complete': suit.isComplete }"
            @click="selectedSuit = suit"
          >
            <div class="card-top">
              <strong class="card-name">{{ suit.name }}</strong>
              <span v-if="suit.isComplete" class="badge-done">已齐</span>
            </div>

            <div class="progress-row">
              <span class="percent">{{ suit.percent }}%</span>
              <span class="count">{{ suit.hasParts ? `${suit.owned}/${suit.total}` : '待补部件' }}</span>
            </div>
            <div class="progress-track">
              <div class="progress-fill" :style="{ width: `${suit.percent}%` }"></div>
            </div>

            <button
              v-if="suit.hasParts && !suit.isComplete"
              type="button"
              class="card-action-btn"
              @click.stop="unlockSingleSuit(suit)"
            >
              一键补齐
            </button>
          </article>
        </div>
      </template>

      <!-- 部件图鉴网格 -->
      <template v-else>
        <div v-if="paginatedParts.length === 0" class="catalog-empty">没有匹配的部件</div>
        <div v-else class="card-grid">
          <article
            v-for="part in paginatedParts"
            :key="part.id"
            class="part-card"
            :class="{ 'is-owned': ownedSet.has(part.id) }"
            @click="selectedPart = part"
          >
            <div class="card-top">
              <span class="cat-tag">{{ part.category }}</span>
              <button
                type="button"
                class="own-toggle-btn"
                :class="{ owned: ownedSet.has(part.id) }"
                @click.stop="toggleSinglePartOwned(part)"
              >
                {{ ownedSet.has(part.id) ? '✓ 已有' : '+ 拥有' }}
              </button>
            </div>
            <strong class="card-name">{{ part.name }}</strong>
            <div class="part-meta">
              <span>#{{ part.game_id || '-' }}</span>
              <span>{{ part.stars ? `${part.stars}星` : '-' }}</span>
              <span class="part-suit-tag">{{ part.suit_name || '纯散件' }}</span>
            </div>
          </article>
        </div>
      </template>
    </div>

    <!-- 套装部件详情弹窗 -->
    <Teleport to="body">
      <div v-if="selectedSuit" class="modal-mask" @click.self="selectedSuit = null">
        <div class="modal-sheet">
          <header class="modal-head">
            <h3>《{{ selectedSuit.name }}》</h3>
            <button type="button" class="close-btn" @click="selectedSuit = null">✕</button>
          </header>

          <div v-if="selectedSuit.hasParts" class="modal-list">
            <div
              v-for="part in selectedSuit.parts"
              :key="part.id"
              class="part-row"
              :class="{ owned: localOwnedIds.includes(part.id) }"
              @click="togglePartInSuitModal(part.id)"
            >
              <span class="row-cat">{{ part.category }}</span>
              <strong class="row-name">{{ part.name }}</strong>
              <span class="row-state">{{ localOwnedIds.includes(part.id) ? '已拥有' : '未拥有' }}</span>
            </div>
          </div>
          <div v-else class="catalog-empty">暂无部件清单</div>

          <footer v-if="selectedSuit.hasParts" class="modal-dock">
            <button
              v-if="localOwnedIds.filter(id => selectedSuit.partIds.includes(id)).length < selectedSuit.total"
              type="button"
              class="dock-btn dock-btn--ghost"
              @click="localOwnedIds.push(...selectedSuit.partIds.filter(id => !localOwnedIds.includes(id)))"
            >
              全选部件
            </button>
            <button type="button" class="dock-btn dock-btn--primary" @click="confirmSuitChanges">
              保存修改
            </button>
          </footer>
        </div>
      </div>

      <!-- 部件详情弹窗（中文 5 维属性 + 一键入柜 / 纠错） -->
      <div v-if="selectedPart" class="modal-mask" @click.self="selectedPart = null">
        <div class="modal-sheet">
          <header class="modal-head">
            <div>
              <h3>{{ selectedPart.name }}</h3>
              <p class="modal-sub">{{ selectedPart.category }} · #{{ selectedPart.game_id || '-' }} · {{ selectedPart.stars || '-' }}星</p>
            </div>
            <button type="button" class="close-btn" @click="selectedPart = null">✕</button>
          </header>

          <div class="part-detail-body">
            <div class="detail-line">
              <small>所属套装</small>
              <strong>{{ selectedPart.suit_name ? `《${selectedPart.suit_name}》` : '纯散件' }}</strong>
            </div>
            <div v-if="selectedPart.tags" class="detail-line">
              <small>特殊标签</small>
              <strong>{{ selectedPart.tags }}</strong>
            </div>
            <div v-if="selectedPartScores.length" class="score-grid">
              <span v-for="s in selectedPartScores" :key="s.key" class="score-chip">
                <span>{{ s.label }}</span>
                <strong>{{ s.displayValue }}</strong>
              </span>
            </div>
          </div>

          <footer class="modal-dock">
            <button
              type="button"
              class="dock-btn dock-btn--ghost"
              @click="selectedPart = null; emit('open-correction')"
            >
              报错纠错
            </button>
            <button
              type="button"
              class="dock-btn dock-btn--primary"
              @click="toggleSinglePartOwned(selectedPart)"
            >
              {{ ownedSet.has(selectedPart.id) ? '移出我的衣柜' : '加入我的衣柜' }}
            </button>
          </footer>
        </div>
      </div>
    </Teleport>
  </section>
</template>

<style scoped>
.catalog-shell {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  overflow: hidden;
  gap: 8px;
}

.catalog-controls {
  flex-shrink: 0;
  display: grid;
  gap: 6px;
  padding: 8px 10px;
  border-radius: 14px;
  background: #fff;
  border: 1px solid #f3e6ee;
}

.controls-row {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.controls-row--sub {
  justify-content: space-between;
}

.mode-pills {
  flex-shrink: 0;
  display: inline-flex;
  padding: 2px;
  border-radius: 999px;
  background: #fdf2f8;
  border: 1px solid #fbcfe8;
}

.mode-pill {
  padding: 4px 11px;
  border: 0;
  border-radius: 999px;
  background: transparent;
  color: #8a8091;
  font-size: 12px;
  font-weight: 900;
  cursor: pointer;
}
.mode-pill.active {
  background: linear-gradient(135deg, #ec4899, #a855f7);
  color: #fff;
}

.catalog-search {
  flex: 1;
  min-width: 0;
  padding: 6px 10px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  font-size: 13px;
  font-weight: 700;
  color: #1e293b;
  outline: none;
}
.catalog-search:focus { border-color: #f472b6; background: #fff; }

.icon-refresh-btn {
  flex-shrink: 0;
  width: 30px;
  height: 30px;
  border: 1px solid #e2e8f0;
  border-radius: 50%;
  background: #fff;
  color: #475569;
  font-size: 14px;
  font-weight: 900;
  cursor: pointer;
}

.sub-filters {
  display: flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
  overflow-x: auto;
}

.cat-select {
  padding: 4px 8px;
  border: 1px solid #e2e8f0;
  border-radius: 8px;
  background: #f8fafc;
  font-size: 12px;
  font-weight: 800;
  color: #334155;
}

.chip-btn {
  flex-shrink: 0;
  padding: 4px 9px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  color: #64748b;
  font-size: 11px;
  font-weight: 800;
  cursor: pointer;
}
.chip-btn.active {
  border-color: #db2777;
  background: #fdf2f8;
  color: #db2777;
}

.inline-pager {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.inline-pager button {
  width: 26px;
  height: 26px;
  border: 1px solid #e2e8f0;
  border-radius: 50%;
  background: #fff;
  color: #334155;
  font-size: 14px;
  cursor: pointer;
}
.inline-pager button:disabled { opacity: 0.35; cursor: not-allowed; }
.inline-pager span { font-size: 11px; font-weight: 800; color: #64748b; min-width: 34px; text-align: center; }

.catalog-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  -webkit-overflow-scrolling: touch;
  padding-bottom: 6px;
}

.catalog-empty {
  padding: 28px 16px;
  text-align: center;
  color: #94a3b8;
  font-size: 13px;
  font-weight: 700;
}

.card-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}

@media (min-width: 768px) {
  .card-grid {
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 10px;
  }
}

.suit-card,
.part-card {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 10px;
  border-radius: 14px;
  background: #fff;
  border: 1px solid #f1f5f9;
  box-shadow: 0 2px 8px rgba(15, 23, 42, 0.03);
  cursor: pointer;
}
.suit-card.is-complete,
.part-card.is-owned {
  border-color: #fbcfe8;
  background: #fffafc;
}

.card-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 4px;
  min-width: 0;
}

.card-name {
  font-size: 13px;
  font-weight: 900;
  color: #0f172a;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.badge-done {
  flex-shrink: 0;
  padding: 1px 6px;
  border-radius: 999px;
  background: #ecfdf5;
  color: #047857;
  font-size: 10px;
  font-weight: 900;
}

.progress-row {
  display: flex;
  justify-content: space-between;
  font-size: 11px;
  font-weight: 800;
}
.percent { color: #db2777; }
.count { color: #64748b; }

.progress-track {
  height: 5px;
  border-radius: 999px;
  background: #f1f5f9;
  overflow: hidden;
}
.progress-fill {
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #f472b6, #a855f7);
}

.card-action-btn {
  margin-top: 2px;
  padding: 4px 8px;
  border: 1px solid #fbcfe8;
  border-radius: 8px;
  background: #fdf2f8;
  color: #db2777;
  font-size: 11px;
  font-weight: 900;
  cursor: pointer;
}

.cat-tag {
  font-size: 10px;
  font-weight: 800;
  color: #7c3aed;
  background: #f5f3ff;
  padding: 2px 6px;
  border-radius: 6px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.own-toggle-btn {
  flex-shrink: 0;
  padding: 2px 7px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  color: #64748b;
  font-size: 10px;
  font-weight: 900;
  cursor: pointer;
}
.own-toggle-btn.owned {
  border-color: #a7f3d0;
  background: #ecfdf5;
  color: #047857;
}

.part-meta {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  font-weight: 700;
  color: #64748b;
  min-width: 0;
}
.part-suit-tag {
  margin-left: auto;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: #94a3b8;
}

.modal-mask {
  position: fixed;
  inset: 0;
  z-index: 1150;
  background: rgba(15, 23, 42, 0.5);
  display: flex;
  align-items: flex-end;
  justify-content: center;
  padding: 10px;
}

.modal-sheet {
  width: 100%;
  max-width: 520px;
  max-height: 82dvh;
  background: #fff;
  border-radius: 18px;
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  padding: 14px 16px 10px;
  border-bottom: 1px solid #f1f5f9;
}
.modal-head h3 { margin: 0; font-size: 16px; font-weight: 900; color: #0f172a; }
.modal-sub { margin: 3px 0 0; font-size: 12px; font-weight: 700; color: #64748b; }
.close-btn { border: 0; background: transparent; font-size: 16px; color: #64748b; cursor: pointer; }

.modal-list,
.part-detail-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 12px 16px;
  display: grid;
  gap: 8px;
}

.part-row {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr) auto;
  align-items: center;
  gap: 8px;
  padding: 9px 10px;
  border-radius: 10px;
  background: #f8fafc;
  border: 1px solid #e2e8f0;
  cursor: pointer;
}
.part-row.owned { background: #ecfdf5; border-color: #a7f3d0; }
.row-cat { font-size: 11px; font-weight: 800; color: #64748b; }
.row-name { font-size: 13px; font-weight: 800; color: #1e293b; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.row-state { font-size: 11px; font-weight: 900; color: #047857; }
.part-row:not(.owned) .row-state { color: #94a3b8; }

.detail-line {
  display: flex;
  justify-content: space-between;
  padding: 8px 10px;
  border-radius: 10px;
  background: #f8fafc;
  font-size: 12px;
}
.detail-line small { color: #64748b; font-weight: 700; }
.detail-line strong { color: #1e293b; font-weight: 800; }

.score-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px;
}
.score-chip {
  display: flex;
  justify-content: space-between;
  padding: 7px 10px;
  border-radius: 8px;
  background: #f5f3ff;
  color: #5b21b6;
  font-size: 12px;
  font-weight: 700;
}

.modal-dock {
  flex-shrink: 0;
  display: flex;
  gap: 8px;
  padding: 10px 16px 14px;
  border-top: 1px solid #f1f5f9;
}
.dock-btn {
  flex: 1;
  min-height: 40px;
  border-radius: 12px;
  border: 0;
  font-size: 13px;
  font-weight: 900;
  cursor: pointer;
}
.dock-btn--primary { background: linear-gradient(135deg, #ec4899, #8b5cf6); color: #fff; }
.dock-btn--ghost { background: #f1f5f9; color: #475569; }
</style>
