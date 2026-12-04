<script setup>
import { ref, computed, watch } from 'vue'
import {
  CALCULATOR_STATE,
  resolveCalculatorState,
  selectCalculatorClothes
} from '../utils/calculatorState'
import { calculateBestOutfit } from '../utils/outfitCalculator'

// 1. 接收从 App.vue (父组件) 传过来的数据
const props = defineProps({
  wardrobe: { type: Array, required: true }, // 完整图鉴数据
  ownedIds: { type: Array, required: true }, // 用户拥有的衣服 ID 列表
  stages: { type: Array, required: true },   // 竞技场主题关卡数据
  isLoggedIn: { type: Boolean, default: false },
  isAuthInitialized: { type: Boolean, default: false },
  wardrobeStatus: { type: String, default: 'idle' }
})

const emit = defineEmits(['open-import', 'retry-wardrobe'])

const selectedTheme = ref('')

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

// 🌟 监听：当关卡数据加载完毕时，自动选中第一个主题
watch(() => props.stages, (newStages) => {
  if (newStages.length > 0 && !selectedTheme.value) {
    selectedTheme.value = newStages[0].name
  }
}, { immediate: true })

// ====== 🌟 新增：一键复制功能 ======
const copiedId = ref(null) // 用于记录当前哪个部件显示“已复制”
const copyError = ref('')
let copyErrorTimer = null

const copyName = async (item) => {
  try {
    // 调用现代浏览器原生剪贴板 API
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

// 2. 🌟 终极搭配计算引擎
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

  return calculateBestOutfit(availableClothes, themeWeights)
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
      
      <div class="item-list">
        <div class="item-card" :class="{ 'is-acc': item.isAcc, 'is-copied': copiedId === item.id }" v-for="item in outfitResult.items" :key="item.id" @click="copyName(item)">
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
    <Transition name="fade">
      <div v-if="copyError" class="copy-toast" role="status">{{ copyError }}</div>
    </Transition>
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
.score-board { display: flex; justify-content: space-between; align-items: flex-end; background: linear-gradient(135deg, var(--nk-pink-50), var(--nk-lilac-50)); padding: 12px 16px; border-radius: var(--nk-radius-md); margin-bottom: 12px; border: 1px solid var(--nk-pink-100); }
.score-item { display: flex; flex-direction: column; }
.acc-info { align-items: flex-end; font-size: 14px; }
.label { color: var(--nk-text-soft); margin-bottom: 2px; font-size: 12px; font-weight: 700; }
.huge-score { font-size: 34px; line-height: 1.1; font-weight: 900; color: var(--nk-primary); font-variant-numeric: tabular-nums; letter-spacing: -0.5px; }
.value { font-weight: 900; color: var(--nk-text-strong); font-variant-numeric: tabular-nums; }

/* 搭配卡片 */
.item-list { display: flex; flex-direction: column; gap: 8px; }
.item-card { display: flex; align-items: center; gap: 8px; min-height: var(--nk-tap-min); padding: 8px 12px; background: var(--nk-pink-50); border-radius: var(--nk-radius-sm); border: 1px solid var(--nk-pink-100); border-left: 4px solid var(--nk-pink-400); cursor: pointer; transition: transform 0.15s var(--nk-ease), background 0.2s, box-shadow 0.2s; }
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
.btn-copy { background: none; border: none; cursor: pointer; min-width: 36px; min-height: 36px; padding: 4px; display: flex; align-items: center; justify-content: center; border-radius: var(--nk-radius-sm); transition: all 0.2s; flex-shrink: 0; }
.icon-copy { filter: grayscale(1); opacity: 0.45; font-size: 14px; transition: all 0.2s; }
.btn-copy:hover { background: #fff; }
.btn-copy:hover .icon-copy { opacity: 1; transform: scale(1.1); filter: none; }
.icon-success { font-size: 12px; font-weight: 800; color: #fff; background: var(--nk-pink-400); padding: 3px 8px; border-radius: var(--nk-radius-pill); white-space: nowrap; animation: popIn 0.3s cubic-bezier(0.175, 0.885, 0.32, 1.275); }

/* 复制失败柔和提示 */
.copy-toast { position: fixed; left: 50%; bottom: calc(var(--nk-bottom-nav-height) + env(safe-area-inset-bottom, 0px) + 16px); transform: translateX(-50%); max-width: calc(100vw - 32px); padding: 10px 16px; border-radius: var(--nk-radius-pill); background: rgba(59, 51, 64, 0.92); color: #fff; font-size: 13px; font-weight: 700; text-align: center; box-shadow: var(--nk-shadow-soft); z-index: 1000; }
</style>
