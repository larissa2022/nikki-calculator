<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { supabase } from '../api/supabase'
import { createCorrectionEvidenceSignedUrl } from '../api/correctionEvidenceService'
import {
  castReviewCheck,
  fetchCurrentAdmins,
  fetchRecentAdminDecisions,
  fetchUnifiedReviewQueue,
  revertAdminReviewDecision,
  submitAdminPermanentBlock,
  submitAdminReviewAction,
  voteRemoveAdmin
} from '../api/unifiedReviewService'
import { getCorrectionFieldLabel } from '../utils/correctionRules'
import { formatScoresForDisplay, formatScoresSummaryText } from '../utils/scoreDisplay'

const props = defineProps({
  isLoggedIn: { type: Boolean, default: true },
  isAdminProp: { type: Boolean, default: false },
  isSuperAdminProp: { type: Boolean, default: false },
  initialPanel: { type: String, default: 'queue' }
})

const emit = defineEmits(['catalog-updated'])

// 顶部面板切换：queue（待核对大厅） / logs（审核记录一键撤销） / admins（本月管理员罢免）
const activePanel = ref(props.initialPanel || 'queue')
const activeFilter = ref('all')

const isLoading = ref(false)
const isActing = ref(false)
const errorMessage = ref('')
const toastNotice = ref(null)
let toastTimer = null

const isAdmin = ref(props.isAdminProp)
const isSuperAdmin = ref(props.isSuperAdminProp)
const queueItems = ref([])
const currentIndex = ref(0)

const decisions = ref([])
const adminsList = ref([])
const loadingSubPanel = ref(false)

// 可选截图按需签名预览
const evidenceUrls = ref({})
const lightboxUrl = ref('')

// 通用底部输入 Sheet 状态（替代阻塞式 window.prompt）
const sheetState = ref({
  open: false,
  mode: '',
  title: '',
  hint: '',
  placeholder: '',
  required: true,
  confirmText: '确认提交',
  danger: false,
  presets: [],
  reason: '',
  payload: null
})

// 移动端横向滑动切卡手势
const touchStartX = ref(0)
const touchStartY = ref(0)

const showToast = (type, message) => {
  if (toastTimer) clearTimeout(toastTimer)
  toastNotice.value = { type, message }
  toastTimer = setTimeout(() => {
    toastNotice.value = null
  }, 3600)
}

const currentItem = computed(() => queueItems.value[currentIndex.value] || null)

const effectiveIsAdmin = computed(() => isAdmin.value || props.isAdminProp || props.isSuperAdminProp)
const effectiveIsSuperAdmin = computed(() => isSuperAdmin.value || props.isSuperAdminProp)

const filterOptions = [
  { key: 'all', label: '全部' },
  { key: 'new', label: '新录入' },
  { key: 'fix', label: '纠错补全' }
]

const activeScoresList = computed(() => {
  const payload = currentItem.value?.payload
  return formatScoresForDisplay(payload?.scores, payload?.category || '')
})

const formatSuitText = payload => {
  if (!payload) return '纯散件'
  if (payload.needs_suit_review) return '所属套装待确认'
  if (payload.suit_name) return `《${payload.suit_name}》`
  if (payload.temp_suit_name) return `新套装：${payload.temp_suit_name}`
  return '纯散件'
}

const formatDiffValue = (value, fieldKey) => {
  if (value === null || value === undefined || value === '') return '（空）'
  if (fieldKey === 'suit' && typeof value === 'object') {
    if (value.needs_suit_review) return '所属套装待确认'
    if (value.temp_suit_name) return `新套装：${value.temp_suit_name}`
    return value.suit_id ? `已关联套装` : '纯散件'
  }
  if (fieldKey === 'scores' && typeof value === 'object') {
    const category = currentItem.value?.payload?.category || ''
    return formatScoresSummaryText(value, category)
  }
  if (typeof value === 'object') {
    return formatScoresSummaryText(value, currentItem.value?.payload?.category || '')
  }
  return String(value)
}

const formatDateTime = value => {
  if (!value) return ''
  const d = new Date(value)
  if (Number.isNaN(d.getTime())) return ''
  return new Intl.DateTimeFormat('zh-CN', {
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit'
  }).format(d)
}

const loadEvidenceForCurrent = async () => {
  const path = currentItem.value?.evidenceImagePath
  if (!path || evidenceUrls.value[path]) return
  try {
    const signed = await createCorrectionEvidenceSignedUrl(supabase, path)
    if (signed) {
      evidenceUrls.value = { ...evidenceUrls.value, [path]: signed }
    }
  } catch (err) {
    console.warn('读取可选图鉴截图失败:', err?.message || err)
  }
}

const loadQueue = async ({ silent = false } = {}) => {
  if (!props.isLoggedIn) {
    queueItems.value = []
    return
  }
  if (!silent) isLoading.value = true
  errorMessage.value = ''
  try {
    const res = await fetchUnifiedReviewQueue(activeFilter.value, supabase)
    isAdmin.value = res.isAdmin
    isSuperAdmin.value = res.isSuperAdmin
    queueItems.value = res.items
    if (currentIndex.value >= res.items.length) {
      currentIndex.value = Math.max(0, res.items.length - 1)
    }
    void loadEvidenceForCurrent()
  } catch (err) {
    errorMessage.value = err?.message || '读取待核对大厅失败，请稍后重试。'
  } finally {
    isLoading.value = false
  }
}

const loadDecisions = async () => {
  if (!effectiveIsAdmin.value) return
  loadingSubPanel.value = true
  errorMessage.value = ''
  try {
    decisions.value = await fetchRecentAdminDecisions(30, supabase)
  } catch (err) {
    errorMessage.value = err?.message || '读取审核记录失败。'
  } finally {
    loadingSubPanel.value = false
  }
}

const loadAdmins = async () => {
  if (!effectiveIsAdmin.value) return
  loadingSubPanel.value = true
  errorMessage.value = ''
  try {
    adminsList.value = await fetchCurrentAdmins(supabase)
  } catch (err) {
    errorMessage.value = err?.message || '读取本月管理员名单失败。'
  } finally {
    loadingSubPanel.value = false
  }
}

const switchPanel = panel => {
  activePanel.value = panel
  errorMessage.value = ''
  if (panel === 'queue') void loadQueue()
  else if (panel === 'logs') void loadDecisions()
  else if (panel === 'admins') void loadAdmins()
}

const switchFilter = key => {
  if (activeFilter.value === key) return
  activeFilter.value = key
  currentIndex.value = 0
  void loadQueue()
}

const stepCard = delta => {
  const total = queueItems.value.length
  if (total <= 1) return
  currentIndex.value = (currentIndex.value + delta + total) % total
}

const onTouchStart = event => {
  const touch = event.touches?.[0]
  if (!touch) return
  touchStartX.value = touch.clientX
  touchStartY.value = touch.clientY
}

const onTouchEnd = event => {
  const touch = event.changedTouches?.[0]
  if (!touch) return
  const dx = touch.clientX - touchStartX.value
  const dy = touch.clientY - touchStartY.value
  if (Math.abs(dx) >= 54 && Math.abs(dx) > Math.abs(dy) * 1.4) {
    stepCard(dx < 0 ? 1 : -1)
  }
}

const openSheet = config => {
  sheetState.value = {
    open: true,
    mode: config.mode,
    title: config.title,
    hint: config.hint || '',
    placeholder: config.placeholder || '请输入简短说明…',
    required: config.required !== false,
    confirmText: config.confirmText || '确认提交',
    danger: Boolean(config.danger),
    presets: config.presets || [],
    reason: config.initialReason || '',
    payload: config.payload || null
  }
}

const closeSheet = () => {
  sheetState.value.open = false
}

// 普通用户：核对无误 (+2 终审结算)
const handleConfirmCheck = async () => {
  const item = currentItem.value
  if (!item || isActing.value) return
  isActing.value = true
  try {
    const res = await castReviewCheck({
      targetType: item.targetType,
      targetKey: item.targetKey,
      verdict: 'confirm'
    }, supabase)
    if (res?.auto_resolved) {
      showToast('success', '已凑齐 3 人确认，数据已自动生效并结算 +2 分！')
      emit('catalog-updated')
    } else if (res?.idempotent) {
      showToast('info', '你已确认过该条内容。')
    } else {
      showToast('success', `已确认 (${res?.confirm_count || item.confirmCount + 1}/3)，通过后自动结算 +2 分。`)
    }
    await loadQueue({ silent: true })
  } catch (err) {
    showToast('error', err?.message || '核对操作失败，请稍后重试。')
  } finally {
    isActing.value = false
  }
}

// 普通用户：有问题 (累计 3 人自动退回)
const openFlagSheet = () => {
  const item = currentItem.value
  if (!item || isActing.value) return
  openSheet({
    mode: 'flag',
    title: '标记数据有问题',
    hint: '累计 3 位不同用户标记“有问题”将自动退回提交者修改（本操作不扣提交者分）。',
    placeholder: '可选填写哪一项填错了（如：星级不对 / 名称有错字）',
    required: false,
    confirmText: '确认标记有问题',
    danger: true,
    presets: ['名称或编号有误', '星级/属性不对', '所属套装不对'],
    payload: item
  })
}

// 管理员：单人直接通过 (+2 当场结算)
const handleAdminApprove = async () => {
  const item = currentItem.value
  if (!item || isActing.value) return
  isActing.value = true
  try {
    await submitAdminReviewAction({
      targetType: item.targetType,
      targetKey: item.targetKey,
      action: 'approve'
    }, supabase)
    showToast('success', `已审核通过《${item.title}》，获得 +2 分！`)
    emit('catalog-updated')
    await loadQueue({ silent: true })
  } catch (err) {
    showToast('error', err?.message || '通过失败，请刷新确认最新状态。')
  } finally {
    isActing.value = false
  }
}

// 管理员：单人退回 (+2 当场结算)
const openAdminRejectSheet = () => {
  const item = currentItem.value
  if (!item || isActing.value) return
  openSheet({
    mode: 'admin_reject',
    title: `退回《${item.title}》`,
    hint: '退回后提交者可修改重交；本次审核当场结算 +2 分，操作对其他管理员公开留痕。',
    placeholder: '请简短写明退回原因（必填）',
    required: true,
    confirmText: '确认退回 (+2)',
    danger: true,
    presets: ['属性分值填写有误', '编号或名称与游戏图鉴不符', '已有重复条目', '所属套装信息不准确'],
    payload: item
  })
}

// 管理员：发起或确认永久拉黑（2 位管理员或站长单签）
const openPermanentBlockSheet = () => {
  const item = currentItem.value
  if (!item || isActing.value) return
  const existing = item.pendingBlock
  if (existing && !effectiveIsSuperAdmin.value) {
    openSheet({
      mode: 'permanent_block',
      title: `确认永久拉黑《${item.title}》`,
      hint: `已有 1 位管理员发起永久拉黑（原因：${existing.reason}）。你确认后将立即永久关闭并禁止重复提交。`,
      placeholder: '可直接确认，无需重填原因',
      required: false,
      confirmText: '确认永久拉黑 (2/2)',
      danger: true,
      initialReason: existing.reason,
      payload: item
    })
    return
  }
  openSheet({
    mode: 'permanent_block',
    title: `永久删除 / 拉黑《${item.title}》`,
    hint: effectiveIsSuperAdmin.value
      ? '站长操作立即生效，将彻底关闭并禁止重复提交。'
      : '高危操作需 2 位不同管理员确认后生效；你发起后将等待第 2 位管理员复核。',
    placeholder: '请填写永久拉黑原因（必填）',
    required: true,
    confirmText: effectiveIsSuperAdmin.value ? '站长立即永久拉黑' : '发起永久拉黑 (1/2)',
    danger: true,
    presets: ['恶意灌水或刷屏', '伪造不存在的服装/套装'],
    payload: item
  })
}

// 管理员管事牵制：一键撤销其他管理员决定
const openRevertSheet = decision => {
  if (!decision || isActing.value) return
  openSheet({
    mode: 'revert',
    title: `撤销还原《${decision.targetTitle}》`,
    hint: `将撤销 ${decision.actorName} 的“${decision.actionLabel}”决定，按快照恢复正式图鉴或待审状态，全程留痕。`,
    placeholder: '请写明撤销原因（必填）',
    required: true,
    confirmText: '确认撤销还原',
    danger: true,
    presets: ['核对发现原数据有误', '误操作退回了好数据', '误通过了错误资料'],
    payload: decision
  })
}

// 管理员管人牵制：3 人联名罢免（站长单人撤权）
const openRemoveAdminSheet = admin => {
  if (!admin || isActing.value) return
  openSheet({
    mode: 'remove_admin',
    title: effectiveIsSuperAdmin.value
      ? `撤销 ${admin.displayName} 的管理员权限`
      : `联名罢免 ${admin.displayName}`,
    hint: effectiveIsSuperAdmin.value
      ? '站长操作将立即撤销该用户本月管理员任期。'
      : `当前已有 ${admin.removalVoteCount}/3 位管理员赞成罢免；满 3 票后立即撤销其本月权限且不顺延补位。`,
    placeholder: '请填写罢免原因（必填）',
    required: true,
    confirmText: effectiveIsSuperAdmin.value ? '立即撤销权限' : `投罢免票 (${admin.removalVoteCount + 1}/3)`,
    danger: true,
    presets: ['多次恶意乱通过错误数据', '恶意批量退回正常提交'],
    payload: admin
  })
}

const submitSheet = async () => {
  const s = sheetState.value
  const trimmedReason = s.reason.trim()
  if (s.required && !trimmedReason) {
    showToast('error', '请先填写简短原因。')
    return
  }
  isActing.value = true
  try {
    if (s.mode === 'flag') {
      const res = await castReviewCheck({
        targetType: s.payload.targetType,
        targetKey: s.payload.targetKey,
        verdict: 'flag',
        reason: trimmedReason || null
      }, supabase)
      showToast(
        'success',
        res?.auto_resolved
          ? '累计 3 人标记有问题，已自动退回给提交者修改。'
          : `已标记有问题 (${res?.flag_count || s.payload.flagCount + 1}/3)。`
      )
      closeSheet()
      await loadQueue({ silent: true })
    } else if (s.mode === 'admin_reject') {
      await submitAdminReviewAction({
        targetType: s.payload.targetType,
        targetKey: s.payload.targetKey,
        action: 'reject',
        reason: trimmedReason
      }, supabase)
      showToast('success', '已退回给提交者修改，当场结算 +2 分。')
      closeSheet()
      await loadQueue({ silent: true })
    } else if (s.mode === 'permanent_block') {
      const res = await submitAdminPermanentBlock({
        targetType: s.payload.targetType,
        targetKey: s.payload.targetKey,
        reason: trimmedReason || null
      }, supabase)
      showToast(
        'success',
        res?.status === 'permanent_blocked'
          ? '已执行永久拉黑并禁止重复提交。'
          : '已发起永久拉黑（1/2），等待另一位管理员确认。'
      )
      closeSheet()
      await loadQueue({ silent: true })
    } else if (s.mode === 'revert') {
      await revertAdminReviewDecision({
        actionId: s.payload.actionId,
        reason: trimmedReason
      }, supabase)
      showToast('success', '已按快照成功撤销并还原！')
      emit('catalog-updated')
      closeSheet()
      await loadDecisions()
    } else if (s.mode === 'remove_admin') {
      const res = await voteRemoveAdmin({
        termId: s.payload.termId,
        reason: trimmedReason
      }, supabase)
      showToast(
        'success',
        res?.status === 'revoked'
          ? `已撤销 ${s.payload.displayName} 的本月管理员权限。`
          : `已提交罢免票（${res?.vote_count || 1}/3）。`
      )
      closeSheet()
      await loadAdmins()
    }
  } catch (err) {
    showToast('error', err?.message || '操作失败，请刷新后重试。')
  } finally {
    isActing.value = false
  }
}

watch(currentItem, () => {
  void loadEvidenceForCurrent()
})

watch(() => props.isLoggedIn, loggedIn => {
  if (loggedIn) void loadQueue()
  else queueItems.value = []
})

onMounted(() => {
  if (props.isLoggedIn) {
    if (activePanel.value === 'logs') void loadDecisions()
    else if (activePanel.value === 'admins') void loadAdmins()
    else void loadQueue()
  }
})
</script>

<template>
  <section class="review-hall" aria-label="统一待核对大厅">
    <!-- 仅 1 层极简顶部控制条：筛选胶囊 + 管理员双牵制轻入口 + 刷新 -->
    <div class="hall-toolbar">
      <div v-if="activePanel === 'queue'" class="filter-pills" role="tablist" aria-label="待核对分类">
        <button
          v-for="opt in filterOptions"
          :key="opt.key"
          type="button"
          role="tab"
          :aria-selected="activeFilter === opt.key"
          class="pill-btn"
          :class="{ active: activeFilter === opt.key }"
          @click="switchFilter(opt.key)"
        >
          {{ opt.label }}
        </button>
      </div>
      <div v-else class="panel-back-row">
        <button type="button" class="pill-btn active" @click="switchPanel('queue')">← 返回待核对</button>
        <span class="panel-heading">{{ activePanel === 'logs' ? '审核记录（可撤销）' : '本月管理员（联名罢免）' }}</span>
      </div>

      <div class="toolbar-actions">
        <template v-if="effectiveIsAdmin && activePanel === 'queue'">
          <button type="button" class="mini-tool-btn" @click="switchPanel('logs')">记录</button>
          <button type="button" class="mini-tool-btn" @click="switchPanel('admins')">成员</button>
        </template>
        <button
          type="button"
          class="mini-tool-btn"
          :disabled="isLoading || loadingSubPanel"
          aria-label="刷新"
          @click="activePanel === 'queue' ? loadQueue() : (activePanel === 'logs' ? loadDecisions() : loadAdmins())"
        >
          ↻
        </button>
      </div>
    </div>

    <!-- 轻提示条 -->
    <div v-if="toastNotice" class="hall-toast" :class="`hall-toast--${toastNotice.type}`" role="status">
      {{ toastNotice.message }}
    </div>

    <!-- 主内容滚动区（唯一内滚容器） -->
    <div class="hall-body">
      <div v-if="!isLoggedIn" class="hall-empty">
        <strong>请先登录</strong>
        <p>登录后可参与核对（+2 分）</p>
      </div>

      <div v-else-if="errorMessage" class="hall-error">
        <p>{{ errorMessage }}</p>
        <button type="button" class="pill-btn active" @click="switchPanel(activePanel)">重试</button>
      </div>

      <!-- 视图 1：待核对队列 -->
      <template v-else-if="activePanel === 'queue'">
        <div v-if="isLoading" class="hall-empty">正在加载待核对内容…</div>

        <div v-else-if="queueItems.length === 0" class="hall-empty">
          <strong>🎉 暂无待核对</strong>
          <p>当前队列已全部处理完毕</p>
        </div>

        <div
          v-else-if="currentItem"
          class="review-card-shell"
          @touchstart.passive="onTouchStart"
          @touchend.passive="onTouchEnd"
        >
          <!-- 极薄切卡条 -->
          <div class="card-pager">
            <button type="button" class="pager-btn" :disabled="queueItems.length <= 1" @click="stepCard(-1)">‹ 上一条</button>
            <span class="pager-index">{{ currentIndex + 1 }} / {{ queueItems.length }}</span>
            <button type="button" class="pager-btn" :disabled="queueItems.length <= 1" @click="stepCard(1)">下一条 ›</button>
          </div>

          <article class="review-card">
            <header class="card-head">
              <div class="card-title-row">
                <span class="type-tag" :class="`type-tag--${currentItem.targetType}`">{{ currentItem.typeLabel }}</span>
                <h3>{{ currentItem.title }}</h3>
              </div>
              <p v-if="currentItem.subtitle" class="card-sub">{{ currentItem.subtitle }}</p>
            </header>

            <!-- 进度与双签状态行 -->
            <div class="progress-strip">
              <span class="progress-chip progress-chip--ok">
                已确认 {{ currentItem.confirmCount }} / {{ currentItem.requiredConfirmCount }}
              </span>
              <span v-if="currentItem.flagCount > 0" class="progress-chip progress-chip--warn">
                有问题 {{ currentItem.flagCount }} / {{ currentItem.requiredFlagCount }}
              </span>
              <span v-if="currentItem.myVerdict === 'confirm'" class="progress-chip progress-chip--mine">我已确认</span>
              <span v-else-if="currentItem.myVerdict === 'flag'" class="progress-chip progress-chip--mine">我已标错</span>
            </div>

            <div v-if="effectiveIsAdmin && currentItem.pendingBlock" class="block-alert">
              <strong>⚠️ 已有管理员发起永久拉黑（{{ currentItem.pendingBlock.signatureCount }}/2）</strong>
              <span>原因：{{ currentItem.pendingBlock.reason }}</span>
            </div>

            <!-- 纠错对比区 -->
            <div v-if="currentItem.targetType === 'correction' && currentItem.diff" class="diff-box">
              <div class="diff-field">修改字段：<strong>{{ getCorrectionFieldLabel(currentItem.diff.field_key) }}</strong></div>
              <div class="diff-row diff-row--old">
                <small>原图鉴值</small>
                <span>{{ formatDiffValue(currentItem.diff.old_value, currentItem.diff.field_key) }}</span>
              </div>
              <div class="diff-row diff-row--new">
                <small>建议改为</small>
                <span>{{ formatDiffValue(currentItem.diff.new_value, currentItem.diff.field_key) }}</span>
              </div>
              <p v-if="currentItem.payload?.reason" class="diff-reason">说明：{{ currentItem.payload.reason }}</p>
            </div>

            <!-- 新部件 / 补空白紧凑资料区 -->
            <div v-else-if="currentItem.targetType === 'clothes_new' || currentItem.targetType === 'clothes_complete'" class="compact-facts">
              <div class="fact-line">
                <small>所属套装</small>
                <strong>{{ formatSuitText(currentItem.payload) }}</strong>
              </div>
              <div v-if="currentItem.payload?.tags" class="fact-line">
                <small>特殊标签</small>
                <strong>{{ currentItem.payload.tags }}</strong>
              </div>
              <div v-if="activeScoresList.length" class="score-chips">
                <span v-for="s in activeScoresList" :key="s.key" class="score-chip">
                  <span>{{ s.label }}</span>
                  <strong>{{ s.displayValue }}</strong>
                </span>
              </div>
            </div>

            <!-- 新套装展示 -->
            <div v-else-if="currentItem.targetType === 'suit_new'" class="suit-box">
              <small>申请新增正式套装</small>
              <strong>《{{ currentItem.title }}》</strong>
              <p>已有 {{ currentItem.submitterCount }} 位玩家提交此套装名</p>
            </div>

            <!-- 可选截图缩略图 -->
            <div v-if="currentItem.evidenceImagePath" class="evidence-wrap">
              <button
                v-if="evidenceUrls[currentItem.evidenceImagePath]"
                type="button"
                class="evidence-thumb-btn"
                @click="lightboxUrl = evidenceUrls[currentItem.evidenceImagePath]"
              >
                <img :src="evidenceUrls[currentItem.evidenceImagePath]" alt="报错附带图鉴截图" />
                <span>点击查看大图</span>
              </button>
              <span v-else class="evidence-loading">正在加载附带截图…</span>
            </div>
          </article>
        </div>
      </template>

      <!-- 视图 2：管事牵制 —— 审核记录与一键撤销 -->
      <template v-else-if="activePanel === 'logs'">
        <div v-if="loadingSubPanel" class="hall-empty">正在读取审核记录…</div>
        <div v-else-if="decisions.length === 0" class="hall-empty">暂无近期审核记录。</div>
        <ul v-else class="sub-list">
          <li v-for="d in decisions" :key="d.actionId" class="sub-item">
            <div class="sub-item-main">
              <div class="sub-item-head">
                <span class="action-badge" :class="`action-badge--${d.action}`">{{ d.actionLabel }}</span>
                <strong>{{ d.targetTitle }}</strong>
              </div>
              <p class="sub-item-meta">{{ d.actorName }} · {{ formatDateTime(d.createdAt) }}</p>
              <p v-if="d.reason" class="sub-item-reason">{{ d.reason }}</p>
              <p v-if="d.revertedByActionId" class="sub-item-reverted">该决定已被撤销还原</p>
            </div>
            <button
              v-if="d.canRevert"
              type="button"
              class="revert-btn"
              :disabled="isActing"
              @click="openRevertSheet(d)"
            >
              撤销还原
            </button>
          </li>
        </ul>
      </template>

      <!-- 视图 3：管人牵制 —— 本月管理员与 3 人联名罢免 -->
      <template v-else-if="activePanel === 'admins'">
        <div v-if="loadingSubPanel" class="hall-empty">正在读取本月管理员…</div>
        <div v-else-if="adminsList.length === 0" class="hall-empty">当前暂无生效中的普通管理员（每月 1 日自动授予上月积分前 5 名）。</div>
        <ul v-else class="sub-list">
          <li v-for="a in adminsList" :key="a.termId" class="sub-item">
            <div class="sub-item-main">
              <div class="sub-item-head">
                <strong>{{ a.displayName }}</strong>
                <span v-if="a.isSelf" class="self-tag">本人</span>
                <span class="source-tag">{{ a.source === 'monthly' ? '月度前5' : '手动任期' }}</span>
              </div>
              <p class="sub-item-meta">到期：{{ formatDateTime(a.scheduledEndAt) }}</p>
              <p v-if="a.removalVoteCount > 0" class="sub-item-warn">
                联名罢免进度：{{ a.removalVoteCount }} / {{ a.requiredRemovalVotes }}
              </p>
            </div>
            <button
              v-if="!a.isSelf"
              type="button"
              class="revert-btn"
              :disabled="isActing || (!effectiveIsSuperAdmin && a.iVotedRemove)"
              @click="openRemoveAdminSheet(a)"
            >
              {{ effectiveIsSuperAdmin ? '撤销权限' : (a.iVotedRemove ? `已投(${a.removalVoteCount}/3)` : '联名罢免') }}
            </button>
          </li>
        </ul>
      </template>
    </div>

    <!-- 物理吸底操作栏（绝不被挤出首屏！） -->
    <footer v-if="isLoggedIn && activePanel === 'queue' && currentItem" class="hall-dock">
      <template v-if="effectiveIsAdmin">
        <button
          type="button"
          class="dock-btn dock-btn--ghost"
          :disabled="isActing"
          @click="openPermanentBlockSheet"
        >
          {{ currentItem.pendingBlock ? `确认拉黑(${currentItem.pendingBlock.signatureCount}/2)` : '永久拉黑' }}
        </button>
        <button
          type="button"
          class="dock-btn dock-btn--danger"
          :disabled="isActing"
          @click="openAdminRejectSheet"
        >
          退回 (+2)
        </button>
        <button
          type="button"
          class="dock-btn dock-btn--primary"
          :disabled="isActing"
          @click="handleAdminApprove"
        >
          {{ isActing ? '处理中…' : '通过 (+2)' }}
        </button>
      </template>
      <template v-else>
        <button
          type="button"
          class="dock-btn dock-btn--danger"
          :disabled="isActing || Boolean(currentItem.myVerdict)"
          @click="openFlagSheet"
        >
          {{ currentItem.myVerdict === 'flag' ? '已标有问题' : '有问题' }}
        </button>
        <button
          type="button"
          class="dock-btn dock-btn--primary"
          :disabled="isActing || Boolean(currentItem.myVerdict)"
          @click="handleConfirmCheck"
        >
          {{ currentItem.myVerdict === 'confirm' ? '已点核对无误' : (isActing ? '提交中…' : '核对无误 (+2)') }}
        </button>
      </template>
    </footer>

    <!-- 移动端友好底部输入 Sheet -->
    <div v-if="sheetState.open" class="sheet-mask" @click.self="closeSheet">
      <div class="sheet-panel" role="dialog" aria-modal="true">
        <div class="sheet-head">
          <h4>{{ sheetState.title }}</h4>
          <button type="button" class="sheet-close" @click="closeSheet">✕</button>
        </div>
        <p v-if="sheetState.hint" class="sheet-hint">{{ sheetState.hint }}</p>
        <div v-if="sheetState.presets.length" class="preset-row">
          <button
            v-for="preset in sheetState.presets"
            :key="preset"
            type="button"
            class="preset-chip"
            @click="sheetState.reason = preset"
          >
            {{ preset }}
          </button>
        </div>
        <textarea
          v-model="sheetState.reason"
          class="sheet-textarea"
          rows="3"
          maxlength="200"
          :placeholder="sheetState.placeholder"
        />
        <div class="sheet-actions">
          <button type="button" class="dock-btn dock-btn--ghost" :disabled="isActing" @click="closeSheet">取消</button>
          <button
            type="button"
            class="dock-btn"
            :class="sheetState.danger ? 'dock-btn--danger-solid' : 'dock-btn--primary'"
            :disabled="isActing || (sheetState.required && !sheetState.reason.trim())"
            @click="submitSheet"
          >
            {{ isActing ? '提交中…' : sheetState.confirmText }}
          </button>
        </div>
      </div>
    </div>

    <!-- 截图全屏灯箱 -->
    <div v-if="lightboxUrl" class="sheet-mask" @click="lightboxUrl = ''">
      <img :src="lightboxUrl" alt="图鉴截图大图" class="lightbox-img" />
    </div>
  </section>
</template>

<style scoped>
.review-hall {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  overflow: hidden;
  background: #f8fafc;
}

.hall-toolbar {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  background: #fff;
  border-bottom: 1px solid #e2e8f0;
}

.filter-pills,
.panel-back-row,
.toolbar-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.pill-btn {
  padding: 5px 11px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  color: #475569;
  font-size: 12px;
  font-weight: 800;
  white-space: nowrap;
  cursor: pointer;
}

.pill-btn.active {
  border-color: #7c3aed;
  background: #7c3aed;
  color: #fff;
}

.panel-heading {
  font-size: 13px;
  font-weight: 900;
  color: #1e293b;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.mini-tool-btn {
  padding: 5px 9px;
  border: 1px solid #e2e8f0;
  border-radius: 8px;
  background: #fff;
  color: #475569;
  font-size: 12px;
  font-weight: 800;
  cursor: pointer;
}

.hall-toast {
  flex-shrink: 0;
  padding: 8px 12px;
  font-size: 12px;
  font-weight: 800;
  text-align: center;
}
.hall-toast--success { background: #ecfdf5; color: #047857; }
.hall-toast--error { background: #fff1f2; color: #be123c; }
.hall-toast--info { background: #eff6ff; color: #1d4ed8; }

.hall-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  -webkit-overflow-scrolling: touch;
  padding: 10px 12px 14px;
}

.hall-empty,
.hall-error {
  margin-top: 24px;
  padding: 24px 16px;
  border-radius: 16px;
  background: #fff;
  border: 1px solid #e2e8f0;
  text-align: center;
  color: #64748b;
}
.hall-empty strong { display: block; color: #1e293b; font-size: 15px; margin-bottom: 6px; }
.hall-empty p, .hall-error p { margin: 0 0 10px; font-size: 13px; }

.review-card-shell {
  max-width: 680px;
  margin: 0 auto;
}

.card-pager {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 8px;
}

.pager-btn {
  padding: 4px 10px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #fff;
  color: #475569;
  font-size: 12px;
  font-weight: 800;
  cursor: pointer;
}
.pager-btn:disabled { opacity: 0.4; cursor: not-allowed; }
.pager-index { font-size: 12px; font-weight: 900; color: #64748b; }

.review-card {
  padding: 14px;
  border-radius: 16px;
  background: #fff;
  border: 1px solid #e2e8f0;
  box-shadow: 0 4px 14px rgba(15, 23, 42, 0.04);
  display: grid;
  gap: 10px;
}

.card-title-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.card-title-row h3 {
  margin: 0;
  font-size: 17px;
  font-weight: 900;
  color: #0f172a;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.card-sub { margin: 4px 0 0; font-size: 12px; font-weight: 700; color: #64748b; }

.type-tag {
  flex-shrink: 0;
  padding: 2px 8px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 900;
}
.type-tag--clothes_new { background: #ede9fe; color: #6d28d9; }
.type-tag--clothes_complete { background: #dbeafe; color: #1d4ed8; }
.type-tag--suit_new { background: #fce7f3; color: #be185d; }
.type-tag--correction { background: #fef3c7; color: #b45309; }

.progress-strip { display: flex; flex-wrap: wrap; gap: 6px; }
.progress-chip {
  padding: 3px 9px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 800;
}
.progress-chip--ok { background: #ecfdf5; color: #047857; }
.progress-chip--warn { background: #fff1f2; color: #be123c; }
.progress-chip--mine { background: #f1f5f9; color: #334155; }

.block-alert {
  padding: 8px 10px;
  border-radius: 10px;
  background: #fff1f2;
  border: 1px solid #fecdd3;
  color: #9f1239;
  font-size: 12px;
  display: grid;
  gap: 2px;
}

.diff-box { display: grid; gap: 6px; }
.diff-field { font-size: 12px; color: #475569; }
.diff-row {
  padding: 8px 10px;
  border-radius: 10px;
  display: grid;
  gap: 2px;
  font-size: 13px;
  font-weight: 700;
  word-break: break-word;
}
.diff-row small { font-size: 11px; font-weight: 800; opacity: 0.78; }
.diff-row--old { background: #fff1f2; color: #9f1239; }
.diff-row--new { background: #ecfdf5; color: #065f46; }
.diff-reason { margin: 2px 0 0; font-size: 12px; color: #64748b; }

.compact-facts { display: grid; gap: 8px; }
.fact-line {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 8px;
  padding: 7px 10px;
  border-radius: 10px;
  background: #f8fafc;
  font-size: 12px;
}
.fact-line small { color: #64748b; font-weight: 700; }
.fact-line strong { color: #1e293b; font-weight: 800; text-align: right; }

.score-chips {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px;
}
.score-chip {
  display: flex;
  justify-content: space-between;
  padding: 6px 10px;
  border-radius: 8px;
  background: #f5f3ff;
  color: #5b21b6;
  font-size: 12px;
  font-weight: 700;
}

.suit-box {
  padding: 14px;
  border-radius: 12px;
  background: #fdf2f8;
  text-align: center;
  display: grid;
  gap: 4px;
}
.suit-box small { font-size: 11px; color: #9d174d; font-weight: 800; }
.suit-box strong { font-size: 18px; color: #831843; }
.suit-box p { margin: 0; font-size: 12px; color: #be185d; }

.evidence-wrap { margin-top: 2px; }
.evidence-thumb-btn {
  display: flex;
  align-items: center;
  gap: 10px;
  width: 100%;
  padding: 6px;
  border: 1px solid #e2e8f0;
  border-radius: 10px;
  background: #f8fafc;
  cursor: pointer;
}
.evidence-thumb-btn img {
  width: 56px;
  height: 56px;
  object-fit: cover;
  border-radius: 8px;
}
.evidence-thumb-btn span { font-size: 12px; font-weight: 800; color: #475569; }
.evidence-loading { font-size: 12px; color: #94a3b8; }

.sub-list {
  max-width: 680px;
  margin: 0 auto;
  padding: 0;
  list-style: none;
  display: grid;
  gap: 8px;
}
.sub-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 12px;
  border-radius: 14px;
  background: #fff;
  border: 1px solid #e2e8f0;
}
.sub-item-main { min-width: 0; display: grid; gap: 3px; }
.sub-item-head { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.sub-item-head strong { font-size: 14px; color: #0f172a; }
.sub-item-meta { margin: 0; font-size: 11px; color: #64748b; }
.sub-item-reason { margin: 0; font-size: 12px; color: #334155; }
.sub-item-reverted { margin: 0; font-size: 11px; font-weight: 800; color: #94a3b8; }
.sub-item-warn { margin: 0; font-size: 12px; font-weight: 800; color: #be123c; }

.action-badge, .self-tag, .source-tag {
  padding: 2px 7px;
  border-radius: 999px;
  font-size: 10px;
  font-weight: 900;
}
.action-badge--approve { background: #ecfdf5; color: #047857; }
.action-badge--reject { background: #fef3c7; color: #b45309; }
.action-badge--permanent_block { background: #fff1f2; color: #be123c; }
.action-badge--revert { background: #ede9fe; color: #6d28d9; }
.self-tag { background: #eff6ff; color: #1d4ed8; }
.source-tag { background: #f1f5f9; color: #475569; }

.revert-btn {
  flex-shrink: 0;
  padding: 7px 11px;
  border-radius: 10px;
  border: 1px solid #fecdd3;
  background: #fff1f2;
  color: #be123c;
  font-size: 12px;
  font-weight: 900;
  cursor: pointer;
}
.revert-btn:disabled { opacity: 0.45; cursor: not-allowed; }

.hall-dock {
  flex-shrink: 0;
  display: flex;
  gap: 8px;
  padding: 10px 12px;
  background: #fff;
  border-top: 1px solid #e2e8f0;
  box-shadow: 0 -4px 12px rgba(15, 23, 42, 0.04);
}

.dock-btn {
  flex: 1;
  min-height: 42px;
  padding: 8px 10px;
  border-radius: 12px;
  font-size: 13px;
  font-weight: 900;
  border: none;
  cursor: pointer;
  white-space: nowrap;
}
.dock-btn:disabled { opacity: 0.45; cursor: not-allowed; }
.dock-btn--primary { background: linear-gradient(135deg, #7c3aed, #ec4899); color: #fff; }
.dock-btn--danger { background: #fff1f2; color: #be123c; border: 1px solid #fecdd3; }
.dock-btn--danger-solid { background: #e11d48; color: #fff; }
.dock-btn--ghost { flex: 0.8; background: #f1f5f9; color: #475569; }

.sheet-mask {
  position: fixed;
  inset: 0;
  z-index: 1150;
  background: rgba(15, 23, 42, 0.52);
  display: flex;
  align-items: flex-end;
  justify-content: center;
  padding: 12px 12px calc(12px + env(safe-area-inset-bottom, 0px));
}

.sheet-panel {
  width: 100%;
  max-width: 520px;
  padding: 16px;
  border-radius: 18px;
  background: #fff;
  display: grid;
  gap: 10px;
}
.sheet-head { display: flex; justify-content: space-between; align-items: center; }
.sheet-head h4 { margin: 0; font-size: 15px; font-weight: 900; color: #0f172a; }
.sheet-close { border: none; background: transparent; font-size: 16px; color: #64748b; cursor: pointer; }
.sheet-hint { margin: 0; font-size: 12px; color: #64748b; line-height: 1.5; }
.preset-row { display: flex; flex-wrap: wrap; gap: 6px; }
.preset-chip {
  padding: 4px 10px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  color: #334155;
  font-size: 11px;
  font-weight: 700;
  cursor: pointer;
}
.sheet-textarea {
  width: 100%;
  padding: 10px;
  border: 1px solid #cbd5e1;
  border-radius: 12px;
  font-size: 13px;
  resize: none;
  box-sizing: border-box;
}
.sheet-actions { display: flex; gap: 8px; }
.lightbox-img { max-width: 96vw; max-height: 88vh; border-radius: 12px; align-self: center; }
</style>
