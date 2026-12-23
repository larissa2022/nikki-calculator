<script setup>
import { ref, computed, watch } from 'vue'
import { createSwipePager, useMobileViewport } from '../composables/useMobileViewport'

const props = defineProps({
  wardrobe: { type: Array, required: true },
  ownedIds: { type: Array, required: true },
  isLoggedIn: { type: Boolean, default: false }
})

const emit = defineEmits(['update:ownedIds', 'save-cloud'])

// ====== 基础状态 ======
const searchQuery = ref('')
const isSelectMode = ref(false)
const selectedIds = ref([])
const activeCategory = ref('全部')
const categories = ['全部', '发型', '连衣裙', '外套', '上装', '下装', '袜子', '鞋子', '饰品', '妆容', '萤光之灵']

const { isMobile } = useMobileViewport()
const currentPage = ref(1)
// 手机端 3 列 × 6 行 = 18 件适屏展示，PC 端保持 40 件
const pageSize = computed(() => (isMobile.value ? 18 : 40))

const goPrevPage = () => {
  if (currentPage.value > 1) currentPage.value -= 1
}
const goNextPage = () => {
  if (currentPage.value < totalPages.value) currentPage.value += 1
}
const swipePager = createSwipePager({ onPrev: goPrevPage, onNext: goNextPage })

// ====== 🌟 核心：收集进度计算 (用于顶部展示) ======
// ====== 🌟 核心：收集进度计算 (用于顶部展示) ======
const collectionStats = computed(() => {
  const ownedSet = new Set(props.ownedIds)
  
  // 计算当前分类的 总数 和 已拥有数
  let totalInCat = 0
  let ownedInCat = 0
  
  props.wardrobe.forEach(item => {
    // 🌟 核心修复：从 === 改为 includes，让统计系统也能识别二、三级精细分类
    const isTargetCat = activeCategory.value === '全部' || (item.category && item.category.includes(activeCategory.value))
    
    if (isTargetCat) {
      totalInCat++
      if (ownedSet.has(item.id)) ownedInCat++
    }
  })

  const percent = totalInCat > 0 ? Math.floor((ownedInCat / totalInCat) * 100) : 0
  return { owned: ownedInCat, total: totalInCat, percent }
})



// ====== 排序与过滤逻辑 ======
const filteredClothes = computed(() => {
  const ownedSet = new Set(props.ownedIds);
  const searchStr = searchQuery.value.trim().toLowerCase();
  
  // 1. 过滤逻辑
  const result = props.wardrobe.filter(c => {
    // 必须是已拥有的部件
    if (!ownedSet.has(c.id)) return false;

    // 分类模糊匹配（支持把 饰品-头饰-发饰 归入 饰品）
    if (activeCategory.value !== '全部' && (!c.category || !c.category.includes(activeCategory.value))) return false;

    // 搜索词匹配（名字或编号）
    if (searchStr && !(
      String(c.name || '').toLowerCase().includes(searchStr) ||
      (c.game_id && String(c.game_id).toLowerCase().includes(searchStr))
    )) return false;

    return true;
  });

  // 2. 🌟 恢复灵魂排序：按 game_id 数字大小升序排列
  return result.sort((a, b) => {
    const getVal = (id) => {
      if (!id || id === 'N') return 999999;
      const m = id.match(/\d+/);
      return m ? parseInt(m[0], 10) : 999999;
    };
    return getVal(a.game_id) - getVal(b.game_id);
  });
});

// 🌟 新增 1：智能判断当前是否已经全选了（基于当前过滤后的列表）
const isAllSelected = computed(() => {
  return filteredClothes.value.length > 0 && selectedIds.value.length === filteredClothes.value.length
})

// 🌟 新增 2：一键全选/反选触发器
const toggleSelectAll = () => {
  if (isAllSelected.value) {
    selectedIds.value = [] // 已经全选？那就一键清空
  } else {
    // 还没全选？把当前筛选出来的所有衣服 ID 塞进去
    selectedIds.value = filteredClothes.value.map(item => item.id)
  }
}

watch([activeCategory, searchQuery, pageSize], () => {
  currentPage.value = 1
  selectedIds.value = []
})

const totalPages = computed(() => Math.max(1, Math.ceil(filteredClothes.value.length / pageSize.value)))
const paginatedClothes = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return filteredClothes.value.slice(start, start + pageSize.value)
})

const confirmRemove = (item) => {
  if (confirm(`确定要移除【${item.name}】吗？`)) {
    const updated = props.ownedIds.filter(id => id !== item.id)
    if (props.isLoggedIn) {
      emit('save-cloud', { mode: 'replace', ids: updated })
    } else {
      emit('update:ownedIds', updated)
    }
  }
}

const batchDelete = () => {
  if (selectedIds.value.length === 0) return
  if (confirm(`确认移除选中的 ${selectedIds.value.length} 件服装？`)) {
    const selectedSet = new Set(selectedIds.value)
    const updated = props.ownedIds.filter(id => !selectedSet.has(id))
    selectedIds.value = []
    isSelectMode.value = false
    if (props.isLoggedIn) {
      emit('save-cloud', { mode: 'replace', ids: updated })
    } else {
      emit('update:ownedIds', updated)
    }
  }
}
</script>

<template>
  <div class="wardrobe-gallery">
    <div class="collection-header">
      <div class="stat-card">
        <div class="stat-info">
          <span class="stat-label">{{ activeCategory === '全部' ? '总收集' : activeCategory }}</span>
          <span class="stat-value">
            {{ collectionStats.owned }}/{{ collectionStats.total }}
            <span class="percent-tag">{{ collectionStats.percent }}%</span>
          </span>
        </div>
        <div class="progress-container" role="progressbar" :aria-valuenow="collectionStats.percent" aria-valuemin="0" aria-valuemax="100">
          <div class="progress-bar" :style="{ width: collectionStats.percent + '%' }"></div>
        </div>
      </div>
      
      <div class="header-tools">
        <div class="mini-search">
          <input type="text" v-model="searchQuery" placeholder="搜索名称或编号" enterkeyhint="search" />
        </div>
        <button 
          class="btn btn-sm rounded-full transition-all shadow-sm font-bold batch-toggle"
          :class="isSelectMode ? 'btn-primary' : 'btn-outline btn-secondary'"
          @click="isSelectMode = !isSelectMode"
        >
          {{ isSelectMode ? '✅ 退出管理' : '🛠️ 批量操作' }}
        </button>
      </div>
    </div>

    <div class="category-strip">
      <button 
        v-for="cat in categories" 
        :key="cat"
        class="nav-pill"
        :class="{ active: activeCategory === cat }"
        @click="activeCategory = cat"
      >
        {{ cat }}
      </button>
    </div>
    
    <div class="top-pager-bar" v-if="totalPages > 1">
      <span class="pager-hint">共 {{ filteredClothes.length }} 件 · 左右滑动切页</span>
      <div class="inline-pager">
        <button type="button" :disabled="currentPage === 1" @click="goPrevPage" aria-label="上一页">‹</button>
        <span>{{ currentPage }} / {{ totalPages }}</span>
        <button type="button" :disabled="currentPage === totalPages" @click="goNextPage" aria-label="下一页">›</button>
      </div>
    </div>

    <div
      class="grid-wrapper" :class="{ 'is-select-mode': isSelectMode }"
      v-if="paginatedClothes.length > 0"
      @touchstart.passive="swipePager.onTouchStart"
      @touchend.passive="swipePager.onTouchEnd"
    >
      <div 
        v-for="item in paginatedClothes" 
        :key="item.id" 
        class="cloth-capsule" 
        :class="{ 'is-selected': selectedIds.includes(item.id), 'is-manage': isSelectMode }"
        @click="isSelectMode ? (selectedIds.includes(item.id) ? selectedIds.splice(selectedIds.indexOf(item.id), 1) : selectedIds.push(item.id)) : null"
      >
        <div class="inner-box">
          <div class="box-top">
            <span class="game-id">#{{ item.game_id && item.game_id !== 'N' ? item.game_id : '---' }}</span>
            <button v-if="!isSelectMode" class="btn-close-x" @click.stop="confirmRemove(item)">×</button>
            <div v-else class="check-dot" :class="{ checked: selectedIds.includes(item.id) }"></div>
          </div>

          <div class="box-center">
            <span class="name-text">{{ item.name }}</span>
          </div>

          <div class="box-bottom-deco">
             <div class="line"></div>
             <div class="heart">♥</div>
             <div class="line"></div>
          </div>
        </div>
      </div>
    </div>

    <div v-else class="empty-holder">
      <p>还没有收集到这个分类的部件哦~</p>
    </div>

    <div class="simple-pager" v-if="totalPages > 1">
      <button :disabled="currentPage === 1" @click="currentPage--">‹</button>
      <span>{{ currentPage }} / {{ totalPages }}</span>
      <button :disabled="currentPage === totalPages" @click="currentPage++">›</button>
      
    </div>
    <Teleport to="body">
      <div v-if="isSelectMode" class="batch-bar-overlay fixed bottom-0 left-0 right-0 z-[950] pt-3 px-4 bg-white/95 backdrop-blur-lg border-t border-pink-100 shadow-[0_-10px_30px_rgba(190,120,160,0.16)] animate-slide-up">
        
        <div class="max-w-lg mx-auto flex justify-between items-center">
          <label class="cursor-pointer label gap-3 justify-start p-0">
            <input 
              type="checkbox" 
              class="checkbox checkbox-primary checkbox-md" 
              :checked="isAllSelected" 
              @change="toggleSelectAll" 
            />
            <span class="font-black text-slate-700">
              全选 <span class="text-xs text-primary bg-primary/10 px-2 py-1 rounded-full ml-1">已选 {{ selectedIds.length }}</span>
            </span>
          </label>
          
          <div class="flex gap-2">
            <button class="btn btn-sm btn-ghost font-bold" @click="isSelectMode = false">取消</button>
            <button 
              class="btn btn-sm btn-error shadow-md text-white font-black" 
              :disabled="selectedIds.length === 0" 
              @click="batchDelete"
            >
              🗑️ 删除 ({{ selectedIds.length }})
            </button>
          </div>
        </div>

      </div>
    </Teleport>
  </div>
  
</template>

<style scoped>
/* ==========================================
   👗 1. 核心容器与顶部统计面板
   ========================================== */
.wardrobe-gallery { animation: fadeIn 0.4s ease; }

.collection-header { display: flex; justify-content: space-between; align-items: center; gap: 10px; margin-bottom: 14px; flex-wrap: wrap; }
.stat-card { background: var(--nk-surface-solid, #fff); border-radius: var(--nk-radius-md, 14px); padding: 10px 14px; border: 1px solid var(--nk-line, #f3e6ee); box-shadow: var(--nk-shadow-soft, 0 4px 16px rgba(190, 120, 160, 0.08)); flex: 1 1 170px; max-width: 240px; }
.stat-info { display: flex; justify-content: space-between; margin-bottom: 6px; }
.stat-label { font-size: 12px; color: var(--nk-primary, #db2777); font-weight: 900; }
.stat-value { font-size: 12px; color: var(--nk-text-soft, #8a8091); font-family: monospace; font-weight: bold; }

.progress-container { height: 12px; background: var(--nk-pink-50, #fff7fa); border-radius: 999px; position: relative; overflow: hidden; border: 1px solid var(--nk-pink-200, #fbd5e5); }
.progress-bar { height: 100%; background: var(--nk-gradient, linear-gradient(90deg, #f08ab4 0%, #db2777 100%)); transition: width 0.5s var(--nk-ease, ease); }
.percent-tag { margin-left: 4px; font-size: 11px; color: var(--nk-primary, #db2777); font-weight: 900; font-family: inherit; }

/* ==========================================
   🛠️ 2. 工具栏与纯净导航条
   ========================================== */
.header-tools { display: flex; gap: 8px; align-items: center; flex: 1 1 auto; justify-content: flex-end; }
.mini-search { flex: 1 1 110px; max-width: 190px; }
.mini-search input { width: 100%; border: 1.5px solid var(--nk-line, #f3e6ee); border-radius: var(--nk-radius-pill, 999px); padding: 8px 12px; font-size: 13px; color: var(--nk-text-strong, #3b3340); background: var(--nk-surface-solid, #fff); outline: none; transition: border-color 0.2s, box-shadow 0.2s; min-height: 38px; }
.mini-search input:focus { border-color: var(--nk-pink-400, #f08ab4); box-shadow: var(--nk-glow, 0 0 0 4px rgba(240, 138, 180, 0.16)); }
.btn-manage-icon { background: var(--nk-surface-solid, #fff); border: 1.5px solid var(--nk-line, #f3e6ee); color: var(--nk-text-soft, #8a8091); width: 38px; height: 38px; border-radius: 50%; cursor: pointer; font-size: 15px; font-weight: bold; flex-shrink: 0; display: grid; place-items: center; transition: all 0.2s; }
.btn-manage-icon.active { color: var(--nk-primary, #db2777); border-color: var(--nk-pink-400, #f08ab4); background: var(--nk-pink-50, #fff7fa); }

.category-strip { display: flex; gap: 6px; overflow-x: auto; padding-bottom: 10px; margin-bottom: 14px; scrollbar-width: none; border-bottom: 1px solid var(--nk-line, #f3e6ee); }
.category-strip::-webkit-scrollbar { display: none; }
.nav-pill { white-space: nowrap; background: var(--nk-surface-solid, #fff); border: 1px solid var(--nk-line, #f3e6ee); padding: 7px 14px; border-radius: var(--nk-radius-pill, 999px); font-size: 12px; color: var(--nk-text-soft, #8a8091); font-weight: 800; cursor: pointer; transition: all 0.2s; min-height: 34px; }
.nav-pill.active { background: var(--nk-gradient, #f472b6); border-color: transparent; color: white; box-shadow: 0 3px 10px rgba(219, 39, 119, 0.2); }

/* ==========================================
   🎴 3. 紧凑型胶囊卡片网格
   ========================================== */
.grid-wrapper { display: grid; grid-template-columns: repeat(auto-fill, minmax(104px, 1fr)); gap: 8px; }
.cloth-capsule { cursor: pointer; transition: transform 0.2s; }
.inner-box { background: var(--nk-surface-solid, #fff); border: 1px solid var(--nk-line, #f3e6ee); border-radius: var(--nk-radius-md, 14px); padding: 7px 9px; min-height: 64px; display: flex; flex-direction: column; justify-content: space-between; box-shadow: 0 2px 8px rgba(190, 120, 160, 0.06); }
.is-selected .inner-box { border-color: var(--nk-pink-400, #f08ab4); background: var(--nk-pink-50, #fff7fa); box-shadow: var(--nk-glow); }

.box-top { display: flex; justify-content: space-between; align-items: center; }
.game-id { font-size: 10px; color: var(--nk-text-soft, #8a8091); font-family: monospace; font-weight: bold; }
.btn-close-x { background: none; border: none; color: #cbd5e1; font-size: 16px; padding: 2px 4px; cursor: pointer; line-height: 1; }
.check-dot { width: 12px; height: 12px; border: 1.5px solid #cbd5e1; border-radius: 50%; }
.check-dot.checked { background: var(--nk-primary, #db2777); border-color: var(--nk-primary, #db2777); }

.box-center { flex-grow: 1; display: flex; align-items: center; justify-content: center; margin: 2px 0; }
.name-text { font-size: 13px; font-weight: 800; color: var(--nk-text-strong, #3b3340); white-space: nowrap; text-overflow: ellipsis; overflow: hidden; }

.box-bottom-deco { display: flex; align-items: center; justify-content: center; gap: 3px; }
.line { height: 1px; background: var(--nk-pink-100, #ffeaf2); flex: 1; }
.heart { font-size: 7px; color: var(--nk-pink-400, #f08ab4); }

/* ==========================================
   📄 4. 极简翻页器与安全区浮层
   ========================================== */
.simple-pager { display: flex; justify-content: center; align-items: center; gap: 14px; margin-top: 18px; }
.simple-pager button { background: var(--nk-surface-solid, #fff); border: 1px solid var(--nk-line, #f3e6ee); width: 38px; height: 38px; border-radius: 50%; color: var(--nk-text-strong, #3b3340); cursor: pointer; font-size: 18px; display: flex; align-items: center; justify-content: center; box-shadow: var(--nk-shadow-soft); }
.simple-pager button:disabled { opacity: 0.4; cursor: not-allowed; }
.simple-pager span { font-size: 12px; color: var(--nk-text-soft, #8a8091); font-weight: 800; }
.top-pager-bar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; gap: 8px; }
.pager-hint { font-size: 11px; color: var(--nk-text-soft, #8a8091); font-weight: 700; }
.inline-pager { display: flex; align-items: center; gap: 8px; }
.inline-pager button { background: var(--nk-surface-solid, #fff); border: 1px solid var(--nk-line, #f3e6ee); width: 32px; height: 32px; border-radius: 50%; color: var(--nk-text-strong, #3b3340); cursor: pointer; font-size: 16px; display: flex; align-items: center; justify-content: center; }
.inline-pager button:disabled { opacity: 0.4; cursor: not-allowed; }
.inline-pager span { font-size: 12px; color: var(--nk-text-strong, #3b3340); font-weight: 800; min-width: 44px; text-align: center; }
.btn-batch-del { border: none !important; width: auto !important; height: auto !important; border-radius: 8px !important; background: #f43f5e !important; color: white !important; padding: 6px 12px !important; font-size: 12px !important; font-weight: bold !important; margin-left: 8px; }
.batch-bar-overlay { padding-bottom: calc(16px + env(safe-area-inset-bottom, 0px)); }

@media (max-width: 767px) {
  /* 顶部控制区紧凑化：统计浓缩为一行薄状态条 + 一行搜索/批量 */
  .collection-header { gap: 6px; margin-bottom: 8px; }
  .stat-card { flex: 1 1 100%; max-width: none; padding: 0 2px; background: transparent; border: 0; box-shadow: none; border-radius: 0; display: flex; align-items: center; gap: 8px; }
  .stat-info { margin-bottom: 0; gap: 6px; flex-shrink: 0; align-items: baseline; }
  .stat-label, .stat-value { font-size: 12px; }
  .progress-container { flex: 1; height: 6px; border: 0; background: var(--nk-pink-100, #ffeaf2); }
  .header-tools { width: 100%; gap: 6px; }
  .mini-search { max-width: none; }
  .mini-search input { font-size: 16px; min-height: 36px; padding: 6px 12px; }
  .batch-toggle { min-height: 36px; height: 36px; padding: 0 12px; flex-shrink: 0; }
  .wardrobe-gallery { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .collection-header, .category-strip, .top-pager-bar { flex-shrink: 0; }
  .category-strip { gap: 5px; padding: 0 0 6px; margin: 0 0 8px; max-width: 100%; }
  .nav-pill { padding: 5px 12px; min-height: 30px; }
  .top-pager-bar { margin-bottom: 6px; }
  .inline-pager button { width: 34px; height: 34px; }
  .grid-wrapper { flex: 1 1 auto; min-height: 0; overflow-y: auto; overflow-x: hidden; -webkit-overflow-scrolling: touch; overscroll-behavior-y: contain; align-content: start; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px; touch-action: pan-y; padding-bottom: 6px; }
  .grid-wrapper.is-select-mode { padding-bottom: calc(84px + env(safe-area-inset-bottom, 0px)); }
  .inner-box { min-height: 58px; padding: 6px 8px; }
  .name-text { font-size: 12.5px; }
  .btn-close-x { padding: 4px 6px; margin: -4px -6px -4px 0; }
  .simple-pager { display: none; }
  .empty-holder { flex: 1; min-height: 0; overflow-y: auto; padding: 24px 0; text-align: center; color: var(--nk-text-soft, #8a8091); font-size: 13px; }
}
</style>