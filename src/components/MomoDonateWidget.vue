<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'

const props = defineProps({
  hidden: { type: Boolean, default: false },
  avoidBottomDock: { type: Boolean, default: false }
})

const STORAGE_BOTTOM_KEY = 'nikki-calculator:momo-widget-bottom'
const STORAGE_COLLAPSED_KEY = 'nikki-calculator:momo-widget-collapsed'
const STORAGE_GREETED_KEY = 'nikki-calculator:momo-widget-greeted'

const DEFAULT_BOTTOM_OFFSET = 140
const MIN_BOTTOM_OFFSET = 76
const TOP_VIEWPORT_GUARD = 130
const DRAG_THRESHOLD_PX = 6

const CHANNELS = [
  { key: 'wechat', name: '微信', image: '/donation/wechat-qr.png', accent: 'wechat' },
  { key: 'alipay', name: '支付宝', image: '/donation/alipay-qr.png', accent: 'alipay' }
]

const readStorage = (key) => {
  try {
    return globalThis.localStorage?.getItem(key) ?? null
  } catch {
    return null
  }
}

const writeStorage = (key, value) => {
  try {
    globalThis.localStorage?.setItem(key, value)
  } catch {
    // 浏览器禁用本地存储时保持静默降级
  }
}

const getViewportHeight = () => (
  typeof window !== 'undefined' ? window.innerHeight : 800
)

const clampBottomOffset = (rawValue) => {
  const numeric = Number(rawValue)
  const base = Number.isFinite(numeric) ? numeric : DEFAULT_BOTTOM_OFFSET
  const maxBottom = Math.max(MIN_BOTTOM_OFFSET, getViewportHeight() - TOP_VIEWPORT_GUARD)
  return Math.min(maxBottom, Math.max(MIN_BOTTOM_OFFSET, Math.round(base)))
}

const bottomOffset = ref(clampBottomOffset(readStorage(STORAGE_BOTTOM_KEY) ?? DEFAULT_BOTTOM_OFFSET))
const isCollapsed = ref(readStorage(STORAGE_COLLAPSED_KEY) === '1')
const isDragging = ref(false)
const isHovering = ref(false)
const showIntroBubble = ref(false)
const showDrawer = ref(false)
const activeChannel = ref('wechat')
const edgeImageFailed = ref(false)
const curledImageFailed = ref(false)
const popupImageFailed = ref(false)
const imageFailures = reactive({ wechat: false, alipay: false })

const currentChannel = computed(() => (
  CHANNELS.find(channel => channel.key === activeChannel.value) || CHANNELS[0]
))

const bubbleVisible = computed(() => (
  !props.hidden
  && !isCollapsed.value
  && !showDrawer.value
  && !isDragging.value
  && (showIntroBubble.value || isHovering.value)
))

const edgeAnchorStyle = computed(() => ({
  bottom: `calc(${bottomOffset.value}px + env(safe-area-inset-bottom, 0px))`
}))

let introDelayTimer = null
let introHideTimer = null
let suppressNextClick = false

const dragState = {
  active: false,
  pointerId: null,
  startY: 0,
  startBottom: DEFAULT_BOTTOM_OFFSET,
  moved: false
}

const clearIntroTimers = () => {
  if (introDelayTimer) {
    clearTimeout(introDelayTimer)
    introDelayTimer = null
  }
  if (introHideTimer) {
    clearTimeout(introHideTimer)
    introHideTimer = null
  }
}

const scheduleIntroBubble = () => {
  if (introDelayTimer || props.hidden || isCollapsed.value) return
  if (readStorage(STORAGE_GREETED_KEY) === '1') return

  introDelayTimer = setTimeout(() => {
    introDelayTimer = null
    if (props.hidden || isCollapsed.value || showDrawer.value) return
    showIntroBubble.value = true
    writeStorage(STORAGE_GREETED_KEY, '1')
    introHideTimer = setTimeout(() => {
      introHideTimer = null
      showIntroBubble.value = false
    }, 4000)
  }, 2000)
}

const removePointerListeners = () => {
  window.removeEventListener('pointermove', handlePointerMove)
  window.removeEventListener('pointerup', handlePointerUp)
  window.removeEventListener('pointercancel', handlePointerUp)
}

const handlePointerMove = (event) => {
  if (!dragState.active || event.pointerId !== dragState.pointerId) return
  const deltaY = dragState.startY - event.clientY
  if (!dragState.moved && Math.abs(deltaY) > DRAG_THRESHOLD_PX) {
    dragState.moved = true
    isDragging.value = true
    showIntroBubble.value = false
  }
  if (dragState.moved) {
    bottomOffset.value = clampBottomOffset(dragState.startBottom + deltaY)
  }
}

const handlePointerUp = (event) => {
  if (!dragState.active || event.pointerId !== dragState.pointerId) return
  removePointerListeners()
  if (dragState.moved) {
    suppressNextClick = true
    writeStorage(STORAGE_BOTTOM_KEY, String(bottomOffset.value))
    setTimeout(() => {
      suppressNextClick = false
    }, 0)
  }
  dragState.active = false
  dragState.pointerId = null
  dragState.moved = false
  isDragging.value = false
}

const handlePointerDown = (event) => {
  if (isCollapsed.value) return
  if (event.button && event.button !== 0) return
  dragState.active = true
  dragState.pointerId = event.pointerId
  dragState.startY = event.clientY
  dragState.startBottom = bottomOffset.value
  dragState.moved = false
  window.addEventListener('pointermove', handlePointerMove)
  window.addEventListener('pointerup', handlePointerUp)
  window.addEventListener('pointercancel', handlePointerUp)
}

const openDrawer = () => {
  showIntroBubble.value = false
  isHovering.value = false
  showDrawer.value = true
}

const closeDrawer = () => {
  showDrawer.value = false
}

const collapseWidget = () => {
  clearIntroTimers()
  showIntroBubble.value = false
  isHovering.value = false
  isCollapsed.value = true
  writeStorage(STORAGE_COLLAPSED_KEY, '1')
}

const expandWidget = () => {
  isCollapsed.value = false
  writeStorage(STORAGE_COLLAPSED_KEY, '0')
}

const handleEdgeKittenClick = () => {
  if (suppressNextClick) {
    suppressNextClick = false
    return
  }
  openDrawer()
}

const handleWindowResize = () => {
  bottomOffset.value = clampBottomOffset(bottomOffset.value)
}

const handleWindowKeydown = (event) => {
  if (event.key === 'Escape' && showDrawer.value) {
    closeDrawer()
  }
}

watch(
  () => props.hidden,
  (isHidden) => {
    if (isHidden) {
      clearIntroTimers()
      showIntroBubble.value = false
      showDrawer.value = false
    } else {
      scheduleIntroBubble()
    }
  }
)

onMounted(() => {
  bottomOffset.value = clampBottomOffset(bottomOffset.value)
  window.addEventListener('resize', handleWindowResize)
  window.addEventListener('keydown', handleWindowKeydown)
  scheduleIntroBubble()
})

onBeforeUnmount(() => {
  clearIntroTimers()
  removePointerListeners()
  window.removeEventListener('resize', handleWindowResize)
  window.removeEventListener('keydown', handleWindowKeydown)
})
</script>

<template>
  <Teleport to="body">
    <!-- 1. 展开态：始终紧贴屏幕右边缘，收起时沿右缘自然缩回门后，绝不脱离右边界或斜飞 -->
    <Transition name="momo-edge-peek">
      <div
        v-if="!hidden && !isCollapsed"
        class="momo-edge-anchor"
        :class="{ 'is-dragging': isDragging }"
        :style="edgeAnchorStyle"
        @mouseenter="isHovering = true"
        @mouseleave="isHovering = false"
      >
        <Transition name="momo-bubble">
          <button
            v-if="bubbleVisible"
            type="button"
            class="momo-bubble"
            @click="openDrawer"
          >
            喂口五花肉喵~
          </button>
        </Transition>

        <button
          v-if="!isDragging"
          type="button"
          class="momo-collapse-btn"
          aria-label="收起为角落小猫团子"
          title="收起到角落"
          @pointerdown.stop
          @click.stop="collapseWidget"
        >
          ›
        </button>

        <button
          type="button"
          class="momo-kitten-btn"
          aria-label="打开自愿投喂弹窗（可上下拖动调整位置）"
          title="点击投喂，上下拖动调整位置"
          @pointerdown="handlePointerDown"
          @click="handleEdgeKittenClick"
        >
          <span class="momo-kitten-float">
            <img
              v-if="!edgeImageFailed"
              src="/donation/kitten-edge-wave.webp"
              alt="挥爪打招呼的樱花水墨小猫"
              class="momo-kitten-img"
              width="192"
              height="320"
              draggable="false"
              @error="edgeImageFailed = true"
            />
            <span v-else class="momo-kitten-fallback" aria-hidden="true">🐱</span>
          </span>
        </button>
      </div>
    </Transition>

    <!-- 2. 收起态：独立定位在右下角落的小猫团子，安静趴卧不变形、不遮挡，点击后轻巧收起并唤醒右缘小猫 -->
    <Transition name="momo-corner-nest">
      <button
        v-if="!hidden && isCollapsed"
        type="button"
        class="momo-corner-anchor"
        :class="{ 'avoid-dock': avoidBottomDock }"
        aria-label="唤醒打盹的小猫团子"
        title="点击唤醒小猫"
        @click="expandWidget"
      >
        <img
          v-if="!curledImageFailed"
          src="/donation/kitten-curled-ball.webp"
          alt="懒洋洋团成一团打盹的樱花小猫团子"
          class="momo-curled-img"
          width="220"
          height="151"
          draggable="false"
          @error="curledImageFailed = true"
        />
        <span v-else class="momo-curled-fallback" aria-hidden="true">🐱</span>
      </button>
    </Transition>

    <!-- 3. 投喂抽屉 -->
    <Transition name="momo-drawer">
      <div
        v-if="showDrawer"
        class="momo-drawer-mask"
        @click.self="closeDrawer"
      >
        <section
          class="momo-drawer"
          role="dialog"
          aria-modal="true"
          aria-labelledby="momo-drawer-title"
        >
          <button
            type="button"
            class="momo-drawer-close"
            aria-label="关闭投喂抽屉"
            @click="closeDrawer"
          >
            ✕
          </button>

          <header class="momo-drawer-head">
            <img
              v-if="!popupImageFailed"
              src="/donation/kitten-popup-fish.webp"
              alt="端坐抱小鱼干的樱花水墨小猫"
              class="momo-drawer-kitten"
              width="232"
              height="320"
              draggable="false"
              @error="popupImageFailed = true"
            />
            <span v-else class="momo-drawer-kitten-fallback" aria-hidden="true">🐟🐱</span>
            <p class="momo-drawer-eyebrow">VOLUNTARY SUPPORT</p>
            <h3 id="momo-drawer-title">请小猫吃小鱼干</h3>
            <p class="momo-drawer-copy">项目将继续免费开放 · 用爱发电制作不易，有余力的话欢迎投喂支持喵 ♥</p>
            <small class="momo-drawer-note">打赏完全自愿，不与任何积分或功能权限挂钩</small>
          </header>

          <div class="momo-channel-tabs" role="tablist" aria-label="选择投喂方式">
            <button
              v-for="channel in CHANNELS"
              :key="channel.key"
              type="button"
              role="tab"
              :aria-selected="activeChannel === channel.key"
              class="momo-channel-tab"
              :class="[channel.accent, { active: activeChannel === channel.key }]"
              @click="activeChannel = channel.key"
            >
              {{ channel.key === 'wechat' ? '💬' : '💙' }} {{ channel.name }}
            </button>
          </div>

          <div class="momo-qr-card" :class="currentChannel.accent">
            <div class="momo-qr-frame">
              <img
                v-if="!imageFailures[currentChannel.key]"
                :src="currentChannel.image"
                :alt="`${currentChannel.name}收款二维码`"
                @error="imageFailures[currentChannel.key] = true"
              />
              <div v-else class="momo-qr-missing" role="status">
                <span>二维码尚未配置</span>
                <small>请等待项目负责人提供已确认可公开的收款码</small>
              </div>
            </div>
            <p class="momo-qr-tip">移动端可长按保存二维码，再到{{ currentChannel.name }}中识别。</p>
          </div>
        </section>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
/* 展开态右缘锚点：固定贴紧 right: 0，避免切边悬空 */
.momo-edge-anchor {
  position: fixed;
  right: 0;
  z-index: 920;
  display: flex;
  align-items: flex-end;
  user-select: none;
  -webkit-user-select: none;
  will-change: transform, opacity;
}

/* 收起态右下角落独立锚点：不与展开态共用容器，杜绝跨坐标斜飞与高度跳变 */
.momo-corner-anchor {
  position: fixed;
  right: 14px;
  bottom: 14px;
  z-index: 918;
  display: block;
  padding: 2px;
  border: 0;
  background: transparent;
  cursor: pointer;
  user-select: none;
  -webkit-user-select: none;
  touch-action: manipulation;
  -webkit-tap-highlight-color: transparent;
  will-change: transform, opacity;
}

.momo-corner-anchor:hover .momo-curled-img {
  opacity: 1;
  transform: translate3d(0, -2px, 0);
}

.momo-corner-anchor:active .momo-curled-img {
  transform: scale(0.93);
}

.momo-bubble {
  position: absolute;
  right: calc(100% + 6px);
  top: 10px;
  padding: 7px 12px;
  border: 1.5px solid var(--nk-pink-200, #fbd5e5);
  border-radius: 16px 16px 4px 16px;
  background: rgba(255, 255, 255, 0.97);
  color: var(--nk-primary, #db2777);
  font-size: 12px;
  font-weight: 800;
  line-height: 1.3;
  white-space: nowrap;
  cursor: pointer;
  box-shadow: 0 6px 18px rgba(219, 39, 119, 0.16);
}

.momo-bubble::after {
  content: '';
  position: absolute;
  right: -6px;
  bottom: 7px;
  width: 9px;
  height: 9px;
  background: rgba(255, 255, 255, 0.97);
  border-top: 1.5px solid var(--nk-pink-200, #fbd5e5);
  border-right: 1.5px solid var(--nk-pink-200, #fbd5e5);
  transform: rotate(45deg);
}

.momo-collapse-btn {
  position: absolute;
  top: -10px;
  right: 5px;
  z-index: 2;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  padding: 0;
  border: 1px solid var(--nk-pink-200, #fbd5e5);
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.94);
  color: var(--nk-text-soft, #8a8091);
  font-size: 15px;
  font-weight: 900;
  line-height: 1;
  cursor: pointer;
  box-shadow: 0 2px 8px rgba(190, 120, 160, 0.18);
  transition: background 0.18s ease, color 0.18s ease, transform 0.18s ease;
}

.momo-collapse-btn:hover {
  color: var(--nk-primary, #db2777);
  background: #fff;
}

.momo-collapse-btn:active {
  transform: scale(0.92);
}

.momo-kitten-btn {
  display: block;
  padding: 0;
  border: 0;
  background: transparent;
  cursor: pointer;
  touch-action: none;
  -webkit-tap-highlight-color: transparent;
}

.momo-edge-anchor.is-dragging .momo-kitten-btn {
  cursor: grabbing;
}

/* 轻微呼吸浮动：仅做 2.5px 柔和上下轻浮，不做拉伸形变，保持水墨线条干净自然 */
.momo-kitten-float {
  display: block;
  animation: momoGentleFloat 3.6s ease-in-out infinite;
}

.momo-edge-anchor.is-dragging .momo-kitten-float {
  animation: none;
}

.momo-kitten-img {
  display: block;
  width: 64px;
  height: auto;
  pointer-events: none;
  filter: drop-shadow(0 5px 12px rgba(219, 39, 119, 0.15));
}

.momo-curled-img {
  display: block;
  width: 48px;
  height: auto;
  opacity: 0.92;
  pointer-events: none;
  filter: drop-shadow(0 3px 8px rgba(219, 39, 119, 0.14));
  transition: transform 0.18s ease, opacity 0.18s ease;
}

.momo-kitten-fallback {
  display: grid;
  place-items: center;
  width: 48px;
  height: 48px;
  border-radius: 999px 0 0 999px;
  background: #fff;
  border: 1.5px solid var(--nk-pink-200, #fbd5e5);
  border-right: 0;
  font-size: 24px;
}

.momo-curled-fallback {
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.94);
  border: 1.5px solid var(--nk-pink-200, #fbd5e5);
  font-size: 19px;
  box-shadow: 0 4px 10px rgba(219, 39, 119, 0.14);
}

@keyframes momoGentleFloat {
  0%, 100% { transform: translate3d(0, 0, 0); }
  50% { transform: translate3d(0, -2.5px, 0); }
}

/* 右缘挥爪小猫出入场：保持实心不透明，沿屏幕右边缘自然缩回边框后 / 从边框后探头 */
.momo-edge-peek-enter-active {
  transition: transform 0.34s cubic-bezier(0.22, 1, 0.36, 1) 0.12s;
}

.momo-edge-peek-leave-active {
  pointer-events: none;
  transition: transform 0.24s cubic-bezier(0.4, 0, 0.7, 1);
}

.momo-edge-peek-enter-from,
.momo-edge-peek-leave-to {
  transform: translate3d(120%, 0, 0);
}

.momo-edge-peek-leave-active .momo-bubble,
.momo-edge-peek-leave-active .momo-collapse-btn {
  opacity: 0;
  transition: opacity 0.12s ease;
}

/* 角落打盹小猫团子出入场：待右缘小猫缩回边框后，从右下侧轻巧滑入角落趴好 */
.momo-corner-nest-enter-active {
  transition: transform 0.3s cubic-bezier(0.22, 1, 0.36, 1) 0.15s, opacity 0.22s ease 0.15s;
}

.momo-corner-nest-leave-active {
  pointer-events: none;
  transition: transform 0.2s cubic-bezier(0.4, 0, 0.7, 1), opacity 0.16s ease;
}

.momo-corner-nest-enter-from,
.momo-corner-nest-leave-to {
  opacity: 0;
  transform: translate3d(72px, 0, 0);
}

/* 投喂抽屉（底部上拉 / PC 居中弹窗） */
.momo-drawer-mask {
  position: fixed;
  inset: 0;
  z-index: 1200;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 16px;
  background: rgba(15, 23, 42, 0.48);
  backdrop-filter: blur(3px);
}

.momo-drawer {
  position: relative;
  width: 100%;
  max-width: 400px;
  max-height: 90dvh;
  overflow-y: auto;
  padding: 18px 20px 22px;
  border-radius: 24px;
  border: 1px solid var(--nk-pink-200, #fbd5e5);
  background: linear-gradient(180deg, #fff5f9 0%, #ffffff 34%);
  box-shadow: 0 20px 48px rgba(15, 23, 42, 0.22);
}

.momo-drawer-close {
  position: absolute;
  top: 12px;
  right: 12px;
  display: grid;
  place-items: center;
  width: 32px;
  height: 32px;
  border: 0;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.85);
  color: var(--nk-text-soft, #8a8091);
  font-size: 15px;
  font-weight: 800;
  cursor: pointer;
}

.momo-drawer-close:hover {
  color: var(--nk-primary, #db2777);
  background: var(--nk-pink-100, #ffeaf2);
}

.momo-drawer-head {
  display: grid;
  justify-items: center;
  text-align: center;
  gap: 5px;
}

.momo-drawer-kitten {
  display: block;
  width: auto;
  height: 112px;
  object-fit: contain;
  filter: drop-shadow(0 6px 12px rgba(219, 39, 119, 0.14));
}

.momo-drawer-kitten-fallback {
  font-size: 40px;
}

.momo-drawer-eyebrow {
  margin: 2px 0 0;
  color: var(--nk-primary, #db2777);
  font-size: 10px;
  font-weight: 900;
  letter-spacing: 0.14em;
}

.momo-drawer-head h3 {
  margin: 0;
  color: var(--nk-text, #1e293b);
  font-size: 20px;
  font-weight: 900;
}

.momo-drawer-copy {
  margin: 2px 0 0;
  color: #be185d;
  font-size: 13px;
  font-weight: 800;
  line-height: 1.6;
}

.momo-drawer-note {
  color: var(--nk-text-muted, #64748b);
  font-size: 11px;
  font-weight: 700;
}

.momo-channel-tabs {
  display: grid;
  grid-template-columns: repeat(2, 1fr);
  gap: 6px;
  margin-top: 14px;
  padding: 4px;
  border-radius: 999px;
  border: 1px solid var(--nk-line, #f3e6ee);
  background: var(--nk-pink-50, #fff7fa);
}

.momo-channel-tab {
  min-height: 36px;
  border: 0;
  border-radius: 999px;
  background: transparent;
  color: var(--nk-text-soft, #8a8091);
  font-size: 13px;
  font-weight: 800;
  cursor: pointer;
  transition: background 0.2s, color 0.2s, box-shadow 0.2s;
}

.momo-channel-tab.active {
  background: #fff;
  box-shadow: 0 3px 10px rgba(190, 120, 160, 0.14);
}

.momo-channel-tab.wechat.active {
  color: #15803d;
}

.momo-channel-tab.alipay.active {
  color: #0284c7;
}

.momo-qr-card {
  margin-top: 12px;
  padding: 14px;
  border: 1px solid #e2e8f0;
  border-radius: 18px;
  background: #fff;
}

.momo-qr-card.wechat {
  border-top: 4px solid #22c55e;
}

.momo-qr-card.alipay {
  border-top: 4px solid #0ea5e9;
}

.momo-qr-frame {
  display: grid;
  place-items: center;
  aspect-ratio: 1;
  max-width: 210px;
  margin: 0 auto;
  overflow: hidden;
  border: 1px dashed #cbd5e1;
  border-radius: 14px;
  background: #f8fafc;
}

.momo-qr-frame img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: contain;
}

.momo-qr-missing {
  display: grid;
  gap: 6px;
  padding: 16px;
  text-align: center;
}

.momo-qr-missing span {
  color: #64748b;
  font-size: 13px;
  font-weight: 900;
}

.momo-qr-missing small {
  color: #94a3b8;
  font-size: 11px;
  font-weight: 700;
  line-height: 1.5;
}

.momo-qr-tip {
  margin: 10px 0 0;
  color: #64748b;
  font-size: 11.5px;
  font-weight: 700;
  text-align: center;
}

.momo-bubble-enter-active,
.momo-bubble-leave-active {
  transition: opacity 0.22s ease, transform 0.22s var(--nk-ease, cubic-bezier(0.22, 0.8, 0.3, 1));
}

.momo-bubble-enter-from,
.momo-bubble-leave-to {
  opacity: 0;
  transform: translateX(8px) scale(0.92);
}

.momo-drawer-enter-active,
.momo-drawer-leave-active {
  transition: opacity 0.22s ease;
}

.momo-drawer-enter-active .momo-drawer,
.momo-drawer-leave-active .momo-drawer {
  transition: transform 0.25s var(--nk-ease, cubic-bezier(0.22, 0.8, 0.3, 1)), opacity 0.22s ease;
}

.momo-drawer-enter-from,
.momo-drawer-leave-to {
  opacity: 0;
}

.momo-drawer-enter-from .momo-drawer,
.momo-drawer-leave-to .momo-drawer {
  opacity: 0;
  transform: translateY(20px) scale(0.98);
}

@media (max-width: 767px) {
  .momo-corner-anchor {
    right: 6px;
    bottom: calc(var(--nk-bottom-nav-height, 62px) + 4px + env(safe-area-inset-bottom, 0px));
  }

  .momo-corner-anchor.avoid-dock {
    bottom: calc(var(--nk-bottom-nav-height, 62px) + 68px + env(safe-area-inset-bottom, 0px));
  }

  .momo-kitten-img {
    width: 54px;
  }

  .momo-curled-img {
    width: 42px;
  }

  .momo-drawer-mask {
    align-items: flex-end;
    padding: 0;
  }

  .momo-drawer {
    max-width: none;
    border-radius: 24px 24px 0 0;
    border-bottom: 0;
    padding: 16px 16px calc(18px + env(safe-area-inset-bottom, 0px));
  }

  .momo-drawer-enter-from .momo-drawer,
  .momo-drawer-leave-to .momo-drawer {
    transform: translateY(100%);
  }
}

@media (prefers-reduced-motion: reduce) {
  .momo-kitten-float {
    animation: none;
  }
}
</style>
