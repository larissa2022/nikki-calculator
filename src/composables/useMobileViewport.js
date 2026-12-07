import { onBeforeUnmount, onMounted, ref } from 'vue'

const MOBILE_QUERY = '(max-width: 767px)'

// 响应式移动端视口判断：让列表页在手机竖屏自动采用适屏条数，避免超长滚动
export function useMobileViewport() {
  const readMatches = () => (
    typeof window !== 'undefined' && typeof window.matchMedia === 'function'
      ? window.matchMedia(MOBILE_QUERY).matches
      : false
  )

  const isMobile = ref(readMatches())
  let mql = null

  const handleChange = (event) => {
    isMobile.value = Boolean(event.matches)
  }

  onMounted(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return
    mql = window.matchMedia(MOBILE_QUERY)
    isMobile.value = mql.matches
    if (typeof mql.addEventListener === 'function') {
      mql.addEventListener('change', handleChange)
    } else if (typeof mql.addListener === 'function') {
      mql.addListener(handleChange)
    }
  })

  onBeforeUnmount(() => {
    if (!mql) return
    if (typeof mql.removeEventListener === 'function') {
      mql.removeEventListener('change', handleChange)
    } else if (typeof mql.removeListener === 'function') {
      mql.removeListener(handleChange)
    }
  })

  return { isMobile }
}

// 明确横向滑动翻页手势（仅当水平位移 >= 52px 且明显大于垂直位移时触发，不干扰上下轻滑）
export function createSwipePager({ onPrev, onNext, threshold = 52 }) {
  let startX = 0
  let startY = 0
  let tracking = false

  const onTouchStart = (event) => {
    const touch = event?.touches?.[0]
    if (!touch) return
    startX = touch.clientX
    startY = touch.clientY
    tracking = true
  }

  const onTouchEnd = (event) => {
    if (!tracking) return
    tracking = false
    const touch = event?.changedTouches?.[0]
    if (!touch) return
    const dx = touch.clientX - startX
    const dy = touch.clientY - startY
    if (Math.abs(dx) < threshold || Math.abs(dx) < Math.abs(dy) * 1.5) return
    if (dx < 0) onNext?.()
    else onPrev?.()
  }

  return { onTouchStart, onTouchEnd }
}
