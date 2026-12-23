<script setup>
import { ref, computed, watch } from 'vue'
import {
  CALCULATOR_STATE,
  resolveCalculatorState,
  selectCalculatorClothes
} from '../utils/calculatorState'
import { calculateBestOutfit } from '../utils/outfitCalculator'
import { useMobileViewport } from '../composables/useMobileViewport'

const props = defineProps({
  wardrobe: { type: Array, required: true },
  ownedIds: { type: Array, required: true },
  stages: { type: Array, required: true },
  isLoggedIn: { type: Boolean, default: false },
  isAuthInitialized: { type: Boolean, default: false },
  wardrobeStatus: { type: String, default: 'idle' }
})

const emit = defineEmits(['open-import', 'retry-wardrobe'])

const selectedTheme = ref('')
const { isMobile } = useMobileViewport()
// 手机端默认先展示基础部件（通常 7~8 件一屏看完），点一下切饰品或全部，避免超长上下滚动
const outfitViewTab = ref(isMobile.value ? 'base' : 'all')

watch(isMobile, (mobile) => {
  if (!mobile && outfitViewTab.value === 'base') outfitViewTab.value = 'all'
})

const calculatorState = computed(() => resolveCalculatorState({
  isAuthInitialized: props.isAuthInitialized,
  isLoggedIn: props.isLoggedIn,
  wardrobeStatus: props.wardrobeStatus,
  ownedCount: props.ownedIds.length
}))

const stateMessage = computed(() => {
  if (calculatorState.value === CALCULATOR_STATE.AUTH_LOADING) {
    return { title: '正在确认登录状态…', detail: '确认后将使用你的衣柜进行计算。' }
  }
  if (calculatorState.value === CALCULATOR_STATE.WARDROBE_LOADING) {
    return { title: '正在读取你的云端衣柜…', detail: '读取完成前不会使用全图鉴代替你的衣柜。' }
  }
  if (calculatorState.value === CALCULATOR_STATE.WARDROBE_ERROR) {
    return { title: '暂时无法读取你的衣柜', detail: '请重新读取；仍然失败时可刷新页面后再试。' }
  }
  if (calculatorState.value === CALCULATOR_STATE.WARDROBE_EMPTY) {
    return { title: '你的衣柜还是空的', detail: '先录入已拥有的服装，就能获得只属于你的高分搭配。' }
  }
  return null
})

watch(() => props.stages, (newStages) => {
  if (newStages.length > 0 && !selectedTheme.value) {
    selectedTheme.value = newStages[0].name
  }
}, { immediate: true })

// 一键复制
const copiedId = ref(null)
const copyError = ref('')
let copyErrorTimer = null

const copyName = async (item) => {
  try {
    await navigator.clipboard.writeText(item.name)
    copyError.value = ''
    copiedId.value = item.id
    setTimeout(() => {
      if (copiedId.value === item.id) copiedId.value = null
    }, 1500)
  } catch (err) {
    copyError.value = '复制失败，可能是浏览器权限限制，请长按名称手动复制'
    clearTimeout(copyErrorTimer)
    copyErrorTimer = setTimeout(() => { copyError.value = '' }, 2600)
  }
}

// 搭配计算
const outfitResult = computed(() => {
  if (props.wardrobe.length === 0 || props.stages.length === 0) {
    return { items: [], totalScore: 0, penaltyRate: 100, accCount: 0 }
  }

  const currentStage = props.stages.find(s => s.name === selectedTheme.value)
  if (!currentStage || !currentStage.weights) return { items: [], totalScore: 0, penaltyRate: 100, accCount: 0 }

  const themeWeights = currentStage.weights

  const availableClothes = selectCalculatorClothes({
    wardrobe: props.wardrobe,
    ownedIds: props.ownedIds,
    isLoggedIn: props.isLoggedIn,
    calculatorState: calculatorState.value
  })

  return calculateBestOutfit(availableClothes, themeWeights, {
    themeName: currentStage.name
  })
})

const baseOutfitItems = computed(() => outfitResult.value.items.filter(item => !item.isAcc))
const accOutfitItems = computed(() => outfitResult.value.items.filter(item => item.isAcc))
const displayedOutfitItems = computed(() => {
  if (outfitViewTab.value === 'base') return baseOutfitItems.value
  if (outfitViewTab.value === 'acc') return accOutfitItems.value
  return outfitResult.value.items
})
</script>

<template>
  <div class="calculator-module">
    <div v-if="stateMessage" class="calculator-state" role="status">
      <strong>{{ stateMessage.title }}</strong>
      <p>{{ stateMessage.detail }}</p>
      <button
        v-if="calculatorState === CALCULATOR_STATE.WARDROBE_EMPTY"
        type="button"
        @click="emit('open-import')"
      >去录入衣柜</button>
      <button
        v-else-if="calculatorState === CALCULATOR_STATE.WARDROBE_ERROR"
        type="button"
        @click="emit('retry-wardrobe')"
      >重新读取衣柜</button>
    </div>

    <template v-else>
      <div class="control-panel">
        <label for="theme-select">竞技场主题</label>
        <select id="theme-select" v-model="selectedTheme">
          <option v-for="stage in stages" :key="stage.id" :value="stage.name">
            {{ stage.name }}
          </option>
        </select>
      </div>

      <div class="result-panel">
        <div class="score-board">
          <div class="score-item">
            <span class="label">预计极限总分</span>
            <span class="huge-score">{{ outfitResult.totalScore }}</span>
          </div>
          <div class="score-item acc-info">
            <span class="label">佩戴饰品数 / 系数</span>
            <span class="value">{{ outfitResult.accCount }}件 / {{ outfitResult.penaltyRate }}%</span>
          </div>
        </div>

        <div v-if="accOutfitItems.length > 0" class="outfit-filter-bar" role="tablist" aria-label="搭配部件分组">
          <button
            type="button"
            role="tab"
            :aria-selected="outfitViewTab === 'base'"
            class="outfit-filter-btn"
            :class="{ active: outfitViewTab === 'base' }"
            @click="outfitViewTab = 'base'"
          >基础部件 ({{ baseOutfitItems.length }})</button>
          <button
            type="button"
            role="tab"
            :aria-selected="outfitViewTab === 'acc'"
            class="outfit-filter-btn"
            :class="{ active: outfitViewTab === 'acc' }"
            @click="outfitViewTab = 'acc'"
          >推荐饰品 ({{ accOutfitItems.length }})</button>
          <button
            type="button"
            role="tab"
            :aria-selected="outfitViewTab === 'all'"
            class="outfit-filter-btn"
            :class="{ active: outfitViewTab === 'all' }"
            @click="outfitViewTab = 'all'"
          >全部 ({{ outfitResult.items.length }})</button>
        </div>

        <div class="item-list">
          <div class="item-card" :class="{ 'is-acc': item.isAcc, 'is-copied': copiedId === item.id }" v-for="item in displayedOutfitItems" :key="item.id" @click="copyName(item)">
            <div class="item-category" :class="{'is-acc': item.isAcc}">{{ item.category }}</div>
            <div class="item-info">
              <div class="name-group">
                <span class="item-name" title="点击复制">{{ item.name }}</span>
                <button class="btn-copy" @click.stop="copyName(item)" :title="'复制 ' + item.name" :aria-label="'复制 ' + item.name">
                  <span v-if="copiedId === item.id" class="icon-success">已复制</span>
                  <span v-else class="icon-copy">📋</span>
                </button>
              </div>
              <span class="item-score">{{ item.finalScore }}</span>
            </div>
          </div>
        </div>
      </div>
    </template>
    <Teleport to="body">
      <Transition name="fade">
        <div v-if="copyError" class="copy-toast" role="status">{{ copyError }}</div>
      </Transition>
    </Teleport>
  </div>
</template>

<style scoped>
.calculator-module { animation: fadeIn 0.4s ease; }
.control-panel, .result-panel { background: #fff; padding: 18px; border-radius: var(--nk-radius-lg); box-shadow: var(--nk-shadow-soft); margin-bottom: 14px; border: 1px solid var(--nk-line); }
.control-panel { padding: 12px 14px; display: flex; align-items: center; gap: 10px; }
.control-panel label { flex-shrink: 0; font-size: 13px; font-weight: 800; color: var(--nk-text-soft); }
.control-panel select { min-height: var(--nk-tap-min); border-width: 1px; border-color: var(--nk-pink-200); background: var(--nk-pink-50); font-size: 15px; border-radius: var(--nk-radius-pill); padding: 8px 14px; }
.result-panel { padding: 14px; }
.calculator-state { display: grid; gap: 8px; padding: 24px; border: 1px solid var(--nk-pink-200); border-radius: var(--nk-radius-lg); background: linear-gradient(160deg, #fff, var(--nk-pink-50)); color: var(--nk-text-soft); text-align: center; box-shadow: var(--nk-shadow-soft); }
.calculator-state strong { color: var(--nk-primary); font-size: 18px; }
.calculator-state p { margin: 0; font-size: 13px; line-height: 1.7; }
.calculator-state button { justify-self: center; min-height: var(--nk-tap-min); margin-top: 4px; padding: 10px 22px; border: 0; border-radius: var(--nk-radius-pill); background: var(--nk-gradient); color: #fff; font-weight: 900; cursor: pointer; transition: transform 0.15s var(--nk-ease); }
.calculator-state button:active { transform: scale(0.96); }

/* 分数看板 */
.score-board { display: flex; justify-content: space-between; align-items: flex-end; background: linear-gradient(135deg, var(--nk-pink-50), var(--nk-lilac-50)); padding: 12px 16px; border-radius: var(--nk-radius-md); margin-bottom: 10px; border: 1px solid var(--nk-pink-100); }
.score-item { display: flex; flex-direction: column; }
.acc-info { align-items: flex-end; font-size: 14px; }
.label { color: var(--nk-text-soft); margin-bottom: 2px; font-size: 12px; font-weight: 700; }
.huge-score { font-size: 32px; line-height: 1.1; font-weight: 900; color: var(--nk-primary); font-variant-numeric: tabular-nums; letter-spacing: -0.5px; }
.value { font-weight: 900; color: var(--nk-text-strong); font-variant-numeric: tabular-nums; }

/* 部件分组切换（手机端一屏看完基础部件，点一下切饰品） */
.outfit-filter-bar { display: grid; grid-template-columns: repeat(3, 1fr); gap: 6px; padding: 4px; margin-bottom: 10px; border-radius: var(--nk-radius-pill); background: var(--nk-pink-50); border: 1px solid var(--nk-line); }
.outfit-filter-btn { border: 0; min-height: 34px; padding: 6px 4px; border-radius: var(--nk-radius-pill); background: transparent; color: var(--nk-text-soft); font-size: 12px; font-weight: 800; cursor: pointer; transition: all 0.2s var(--nk-ease); white-space: nowrap; }
.outfit-filter-btn.active { background: #fff; color: var(--nk-primary); box-shadow: var(--nk-shadow-soft); }

/* 搭配卡片 */
.item-list { display: flex; flex-direction: column; gap: 6px; }
.item-card { display: flex; align-items: center; gap: 8px; min-height: 40px; padding: 6px 10px; background: var(--nk-pink-50); border-radius: var(--nk-radius-sm); border: 1px solid var(--nk-pink-100); border-left: 4px solid var(--nk-pink-400); cursor: pointer; transition: transform 0.15s var(--nk-ease), background 0.2s, box-shadow 0.2s; }
.item-card.is-acc { background: var(--nk-lilac-50); border-color: var(--nk-lilac-100); border-left-color: var(--nk-lilac-400); }
.item-card:active { transform: scale(0.985); box-shadow: var(--nk-shadow-press); }
.item-card.is-copied { box-shadow: var(--nk-glow); }
.item-category { color: var(--nk-text-soft); font-weight: 800; font-size: 12px; width: 56px; flex-shrink: 0; }
.item-category.is-acc { color: var(--nk-lilac-400); }
.item-info { flex: 1; min-width: 0; display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.item-score { color: var(--nk-pink-400); font-weight: 900; font-family: ui-monospace, monospace; font-size: 15px; flex-shrink: 0; }
.item-card.is-acc .item-score { color: var(--nk-lilac-400); }

/* 一键复制 */
.name-group { display: flex; align-items: center; gap: 4px; min-width: 0; }
.item-name { font-weight: 900; color: var(--nk-text-strong); font-size: 14px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.btn-copy { background: none; border: none; cursor: pointer; min-width: 34px; min-height: 34px; padding: 4px; display: flex; align-items: center; justify-content: center; border-radius: var(--nk-radius-sm); transition: all 0.2s; flex-shrink: 0; }
.icon-copy { filter: grayscale(1); opacity: 0.45; font-size: 14px; transition: all 0.2s; }
.btn-copy:hover { background: #fff; }
.btn-copy:hover .icon-copy { opacity: 1; transform: scale(1.1); filter: none; }
.icon-success { font-size: 12px; font-weight: 800; color: #fff; background: var(--nk-pink-400); padding: 3px 8px; border-radius: var(--nk-radius-pill); white-space: nowrap; animation: popIn 0.3s cubic-bezier(0.175, 0.885, 0.32, 1.275); }

/* 复制失败柔和提示 */
.copy-toast { position: fixed; left: 50%; bottom: calc(var(--nk-bottom-nav-height) + env(safe-area-inset-bottom, 0px) + 16px); transform: translateX(-50%); max-width: calc(100vw - 32px); padding: 10px 16px; border-radius: var(--nk-radius-pill); background: rgba(59, 51, 64, 0.92); color: #fff; font-size: 13px; font-weight: 700; text-align: center; box-shadow: var(--nk-shadow-soft); z-index: 1000; }

/* 手机端紧凑密度：主题选择 + 分数 + 分组切换 + 基础部件尽量一屏呈现 */
@media (max-width: 767px) {
  .calculator-module { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .calculator-module > .control-panel, .score-board, .outfit-filter-bar { flex-shrink: 0; }
  .calculator-module > .calculator-state { flex-shrink: 0; }
  .result-panel { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .item-list { flex: 1 1 auto; min-height: 0; overflow-y: auto; overflow-x: hidden; -webkit-overflow-scrolling: touch; overscroll-behavior-y: contain; }
  .control-panel select { min-width: 0; flex: 1; text-overflow: ellipsis; }
  .control-panel, .result-panel { border-radius: var(--nk-radius-md); margin-bottom: 8px; }
  .control-panel { padding: 6px 6px 6px 12px; gap: 8px; }
  .control-panel label { font-size: 12px; }
  /* 16px 避免 iOS Safari 聚焦时自动放大页面 */
  .control-panel select { min-height: 40px; font-size: 16px; padding: 6px 12px; }
  .result-panel { padding: 10px; }
  .calculator-state { padding: 18px 14px; border-radius: var(--nk-radius-md); }
  .calculator-state strong { font-size: 16px; }
  .score-board { padding: 8px 12px; margin-bottom: 8px; align-items: center; }
  .huge-score { font-size: 28px; }
  .label { font-size: 11px; }
  .acc-info { font-size: 13px; }
  .outfit-filter-bar { gap: 4px; padding: 3px; margin-bottom: 8px; }
  .outfit-filter-btn { min-height: 32px; font-size: 12px; }
  .item-list { gap: 5px; }
  .item-card { min-height: 42px; padding: 4px 4px 4px 10px; }
  .item-category { width: 52px; font-size: 11.5px; }
  .item-name { font-size: 13.5px; }
  .item-score { font-size: 14px; padding-right: 4px; }
  .btn-copy { min-width: 32px; min-height: 32px; }
}
</style>
