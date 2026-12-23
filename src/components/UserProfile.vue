<script setup>
import { ref, computed, onBeforeUnmount, watch } from 'vue'
import { supabase } from '../api/supabase'
import { fetchMyLevelBenefits } from '../api/pointsService.js'
import { USER_LEVELS, getDisplayUsername, getUserRankAndPrivilege } from '../composables/useUserPrivilege'
import {
  fetchMyRejectedClothingSubmissions,
  leaveCurrentAdminTerm
} from '../api/adminCapabilitiesService'

const props = defineProps({
  profileData: { type: Object, default: () => ({}) },
  adminCapabilities: { type: Object, default: () => ({}) }
})
const emit = defineEmits(['refresh-data', 'profile-updated'])

const localProfile = ref(null)
const displayProfile = computed(() => localProfile.value || props.profileData)
const totalPoints = ref(null)
const levelBenefits = ref(null)
const isPointsLoading = ref(false)
const pointsLoadError = ref(false)
const myRank = computed(() => (
  totalPoints.value === null ? null : getUserRankAndPrivilege(totalPoints.value)
))
const levelMilestones = USER_LEVELS.filter(level => level.level > 0)

const newUsername = ref('')
const isUpdatingName = ref(false)
const isModalOpen = ref(false)
const isMilestoneModalOpen = ref(false)
const rejectedSubmissions = ref([])
const activeDetailTab = ref('points')
let pointsRequestId = 0

const sourceLabels = {
  clothing_contribution: '新部件入库 / 补空白',
  suit_contribution: '新套装入库',
  correction_request: '图鉴纠错通过',
  review_check: '参与核对通过',
  admin_review: '管理员快速审核',
  re_review_candidate: '历史重审修正',
  jury_vote: '历史陪审投票',
  level_bonus: '历史等级奖励',
  reversal: '历史积分扣回'
}

const formatDate = value => {
  if (!value) return ''
  const date = new Date(value)
  return Number.isNaN(date.getTime())
    ? ''
    : new Intl.DateTimeFormat('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).format(date)
}

watch(
  () => props.profileData,
  (profile) => {
    if (profile) localProfile.value = null
  }
)

const loadPoints = async () => {
  const requestId = ++pointsRequestId
  if (!props.profileData?.id) {
    totalPoints.value = null
    levelBenefits.value = null
    isPointsLoading.value = false
    pointsLoadError.value = false
    return
  }

  isPointsLoading.value = true
  pointsLoadError.value = false

  try {
    const benefits = await fetchMyLevelBenefits(supabase)
    if (requestId !== pointsRequestId) return
    levelBenefits.value = benefits
    totalPoints.value = benefits.totalPoints
  } catch (error) {
    if (requestId !== pointsRequestId) return
    console.error('获取当前用户积分汇总失败:', error)
    totalPoints.value = null
    levelBenefits.value = null
    pointsLoadError.value = true
  } finally {
    if (requestId === pointsRequestId) isPointsLoading.value = false
  }
}

const loadRejectedSubmissions = async () => {
  if (!props.profileData?.id) {
    rejectedSubmissions.value = []
    return
  }
  try {
    rejectedSubmissions.value = await fetchMyRejectedClothingSubmissions()
  } catch (error) {
    console.error('获取驳回原因失败:', error)
    rejectedSubmissions.value = []
  }
}

const leaveAdminTerm = async () => {
  if (!window.confirm('确认退出本月管理员权限吗？')) return
  try {
    await leaveCurrentAdminTerm()
    emit('refresh-data')
  } catch (error) {
    window.alert(error.message || '退出任期失败')
  }
}

watch(() => props.profileData?.id, loadPoints, { immediate: true })
watch(() => props.profileData?.id, loadRejectedSubmissions, { immediate: true })
onBeforeUnmount(() => { pointsRequestId++ })

const updateUsername = async () => {
  const cleanName = newUsername.value.trim()
  if (!cleanName) return alert('代号不能为空')
  if (cleanName.startsWith('匿名搭配师_')) return alert('不能使用系统保留格式')

  isUpdatingName.value = true
  try {
    const { data, error } = await supabase.rpc('update_profile_username', {
      p_username: cleanName
    })
    if (error) {
      if (error.code === '23505') throw new Error(`代号 "${cleanName}" 已被使用`)
      throw error
    }
    if (!data) throw new Error('保存失败，请稍后重试')

    const updatedProfile = Array.isArray(data) ? data[0] : data
    localProfile.value = { ...props.profileData, ...updatedProfile }
    newUsername.value = ''
    isModalOpen.value = false
    emit('profile-updated', localProfile.value)
    emit('refresh-data')
  } catch (err) {
    alert('修改失败：' + err.message)
  } finally {
    isUpdatingName.value = false
  }
}

const openEditModal = () => {
  newUsername.value = displayProfile.value?.username || ''
  isModalOpen.value = true
}

const pointsEntries = computed(() => levelBenefits.value?.pointsEntries || [])
const contributions = computed(() => levelBenefits.value?.contributions || [])
</script>

<template>
  <section v-if="displayProfile" class="profile-shell">
    <!-- 顶部单张紧凑英雄卡（合并代号 + 荣誉等级 + 累计积分 + 进度条，零重复） -->
    <div class="hero-card">
      <div class="hero-top">
        <div class="hero-name-wrap">
          <strong class="hero-name">{{ getDisplayUsername(displayProfile) }}</strong>
          <button type="button" class="edit-chip" @click="openEditModal">修改</button>
        </div>
        <div class="hero-points" aria-live="polite">
          <span v-if="isPointsLoading" class="pts-muted">…</span>
          <button v-else-if="pointsLoadError" type="button" class="edit-chip" @click="loadPoints">重试</button>
          <strong v-else>{{ totalPoints ?? 0 }} <small>分</small></strong>
        </div>
      </div>

      <div v-if="myRank" class="hero-rank-row">
        <button type="button" class="rank-pill" @click="isMilestoneModalOpen = true">
          <span>{{ myRank.badgeIcon }}</span>
          <strong>Lv{{ myRank.level }} {{ myRank.title }}</strong>
          <small>›</small>
        </button>
        <span class="rank-next">
          {{ myRank.isMaxLevel ? '最高荣誉' : `距 ${myRank.nextTitle} 差 ${myRank.pointsToNext} 分` }}
        </span>
      </div>

      <div v-if="myRank" class="progress-bar" role="progressbar" :aria-valuenow="myRank.progressPercent" aria-valuemin="0" aria-valuemax="100">
        <span :style="{ width: `${myRank.progressPercent}%` }"></span>
      </div>

      <div class="rule-strip">新入库 +10 · 补录/纠错 +5 · 核对 +2 · 全员一人一票</div>

      <div v-if="adminCapabilities.term_id" class="term-strip">
        <span>🛡️ 本月管理员 · 至 {{ formatDate(adminCapabilities.term_ends_at) }}</span>
        <button type="button" class="term-leave" @click="leaveAdminTerm">退出</button>
      </div>
    </div>

    <!-- 中间简洁分段 Tab -->
    <div class="detail-tabs" role="tablist">
      <button
        type="button"
        role="tab"
        :aria-selected="activeDetailTab === 'points'"
        class="detail-tab"
        :class="{ active: activeDetailTab === 'points' }"
        @click="activeDetailTab = 'points'"
      >
        积分明细 ({{ pointsEntries.length }})
      </button>
      <button
        type="button"
        role="tab"
        :aria-selected="activeDetailTab === 'contributions'"
        class="detail-tab"
        :class="{ active: activeDetailTab === 'contributions' }"
        @click="activeDetailTab = 'contributions'"
      >
        我的贡献 ({{ contributions.length }})
      </button>
      <button
        v-if="rejectedSubmissions.length"
        type="button"
        role="tab"
        :aria-selected="activeDetailTab === 'rejected'"
        class="detail-tab detail-tab--warn"
        :class="{ active: activeDetailTab === 'rejected' }"
        @click="activeDetailTab = 'rejected'"
      >
        待修改 ({{ rejectedSubmissions.length }})
      </button>
    </div>

    <!-- 唯一内滚明细区（单屏零整页滚动） -->
    <div class="detail-scroll">
      <template v-if="activeDetailTab === 'points'">
        <p v-if="isPointsLoading" class="empty-tip">读取中…</p>
        <p v-else-if="pointsEntries.length === 0" class="empty-tip">暂无积分记录</p>
        <ul v-else class="compact-list">
          <li v-for="(entry, index) in pointsEntries" :key="`${entry.occurred_at}-${index}`">
            <span class="item-label">{{ sourceLabels[entry.source_type] || '积分事件' }}</span>
            <time>{{ formatDate(entry.occurred_at) }}</time>
            <strong :class="{ negative: Number(entry.delta) < 0 }">
              {{ Number(entry.delta) > 0 ? '+' : '' }}{{ entry.delta }}
            </strong>
          </li>
        </ul>
      </template>

      <template v-else-if="activeDetailTab === 'contributions'">
        <p v-if="contributions.length === 0" class="empty-tip">暂无有效贡献记录</p>
        <ul v-else class="compact-list">
          <li v-for="(entry, index) in contributions" :key="`${entry.contributed_at}-${index}`">
            <span class="item-label">{{ entry.clothes_name }} · {{ entry.category || '未分类' }}</span>
            <time>{{ formatDate(entry.contributed_at) }}</time>
            <strong>#{{ entry.contribution_rank || '-' }}</strong>
          </li>
        </ul>
      </template>

      <template v-else-if="activeDetailTab === 'rejected'">
        <ul class="compact-list">
          <li v-for="item in rejectedSubmissions" :key="item.pending_id" class="rejected-row">
            <div>
              <strong>{{ item.name || '未命名服装' }} · {{ item.category }} #{{ item.game_id }}</strong>
              <p>退回原因：{{ item.reason }}</p>
            </div>
          </li>
        </ul>
      </template>
    </div>

    <!-- 改名弹窗 -->
    <Teleport to="body">
      <div v-if="isModalOpen" class="modal-overlay" @click.self="isModalOpen = false">
        <div class="modal-content">
          <div class="modal-head">
            <h3>修改专属代号</h3>
            <button type="button" class="close-btn" @click="isModalOpen = false">✕</button>
          </div>
          <input
            type="text"
            v-model="newUsername"
            placeholder="输入新代号（全站唯一）"
            class="custom-input"
            @keyup.enter="updateUsername"
          />
          <button type="button" @click="updateUsername" :disabled="isUpdatingName" class="btn-primary">
            {{ isUpdatingName ? '保存中…' : '确认修改' }}
          </button>
        </div>
      </div>

      <!-- 4 级荣誉里程碑轻弹窗 -->
      <div v-if="isMilestoneModalOpen" class="modal-overlay" @click.self="isMilestoneModalOpen = false">
        <div class="modal-content">
          <div class="modal-head">
            <h3>荣誉等级里程碑</h3>
            <button type="button" class="close-btn" @click="isMilestoneModalOpen = false">✕</button>
          </div>
          <ul class="milestone-list">
            <li v-for="lv in levelMilestones" :key="lv.level" :class="{ unlocked: (myRank?.level || 0) >= lv.level }">
              <span>{{ lv.badgeIcon }} Lv{{ lv.level }} · {{ lv.title }}</span>
              <strong>{{ lv.threshold }} 分</strong>
            </li>
          </ul>
        </div>
      </div>
    </Teleport>
  </section>
</template>

<style scoped>
.profile-shell {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  overflow: hidden;
  gap: 8px;
  max-width: 720px;
  width: 100%;
  margin: 0 auto;
}

.hero-card {
  flex-shrink: 0;
  padding: 12px 14px;
  border-radius: 16px;
  background: #fff;
  border: 1px solid #f3e6ee;
  box-shadow: 0 4px 12px rgba(219, 39, 119, 0.05);
  display: grid;
  gap: 8px;
}

.hero-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}

.hero-name-wrap {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.hero-name {
  font-size: 17px;
  font-weight: 900;
  color: #db2777;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.edit-chip {
  flex-shrink: 0;
  padding: 3px 9px;
  border: 0;
  border-radius: 999px;
  background: #fdf2f8;
  color: #db2777;
  font-size: 11px;
  font-weight: 800;
  cursor: pointer;
}

.hero-points strong {
  font-size: 20px;
  font-weight: 900;
  color: #7c3aed;
}
.hero-points small { font-size: 12px; font-weight: 800; }
.pts-muted { color: #94a3b8; font-weight: 800; }

.hero-rank-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.rank-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border: 1px solid #e9d5ff;
  border-radius: 999px;
  background: #faf5ff;
  color: #6d28d9;
  font-size: 12px;
  cursor: pointer;
}
.rank-pill strong { font-weight: 900; }
.rank-pill small { opacity: 0.7; }
.rank-next { font-size: 11px; font-weight: 700; color: #64748b; }

.progress-bar {
  height: 6px;
  border-radius: 999px;
  background: #f1f5f9;
  overflow: hidden;
}
.progress-bar span {
  display: block;
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #a855f7, #ec4899);
}

.rule-strip {
  font-size: 11px;
  font-weight: 700;
  color: #64748b;
  text-align: center;
  padding-top: 2px;
}

.term-strip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 6px 10px;
  border-radius: 10px;
  background: #f5f3ff;
  color: #6d28d9;
  font-size: 11px;
  font-weight: 800;
}
.term-leave {
  border: 1px solid #ddd6fe;
  background: #fff;
  color: #6d28d9;
  border-radius: 8px;
  padding: 2px 8px;
  font-size: 11px;
  font-weight: 800;
  cursor: pointer;
}

.detail-tabs {
  flex-shrink: 0;
  display: flex;
  gap: 6px;
}

.detail-tab {
  flex: 1;
  padding: 7px 8px;
  border: 1px solid #e2e8f0;
  border-radius: 10px;
  background: #fff;
  color: #64748b;
  font-size: 12px;
  font-weight: 800;
  cursor: pointer;
}
.detail-tab.active {
  border-color: #7c3aed;
  background: #7c3aed;
  color: #fff;
}
.detail-tab--warn { color: #b45309; border-color: #fde68a; background: #fffbeb; }
.detail-tab--warn.active { background: #d97706; border-color: #d97706; color: #fff; }

.detail-scroll {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  -webkit-overflow-scrolling: touch;
  background: #fff;
  border: 1px solid #f1f5f9;
  border-radius: 14px;
  padding: 8px 10px;
}

.empty-tip {
  margin: 20px 0;
  text-align: center;
  color: #94a3b8;
  font-size: 13px;
  font-weight: 700;
}

.compact-list {
  margin: 0;
  padding: 0;
  list-style: none;
  display: grid;
  gap: 6px;
}

.compact-list li {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto auto;
  align-items: center;
  gap: 8px;
  padding: 8px 10px;
  border-radius: 10px;
  background: #f8fafc;
  font-size: 12px;
}

.item-label {
  color: #334155;
  font-weight: 700;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.compact-list time { color: #94a3b8; font-size: 11px; }
.compact-list strong { color: #7c3aed; font-weight: 900; }
.compact-list strong.negative { color: #e11d48; }

.rejected-row { grid-template-columns: 1fr !important; background: #fffbeb !important; }
.rejected-row strong { display: block; color: #1e293b; font-size: 13px; }
.rejected-row p { margin: 3px 0 0; color: #be123c; font-size: 12px; font-weight: 700; }

.modal-overlay {
  position: fixed;
  inset: 0;
  background: rgba(15, 23, 42, 0.45);
  display: flex;
  align-items: center;
  justify-content: center;
  z-index: 1200;
  padding: 16px;
}

.modal-content {
  width: 100%;
  max-width: 360px;
  background: #fff;
  border-radius: 18px;
  padding: 18px;
  display: grid;
  gap: 12px;
}

.modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.modal-head h3 { margin: 0; font-size: 15px; font-weight: 900; color: #0f172a; }
.close-btn { border: 0; background: transparent; font-size: 16px; color: #64748b; cursor: pointer; }
.custom-input {
  width: 100%;
  padding: 10px 12px;
  border: 2px solid #f1f5f9;
  border-radius: 12px;
  font-size: 14px;
  font-weight: 700;
  box-sizing: border-box;
}
.btn-primary {
  width: 100%;
  padding: 10px;
  border: 0;
  border-radius: 12px;
  background: linear-gradient(135deg, #ec4899, #8b5cf6);
  color: #fff;
  font-size: 14px;
  font-weight: 900;
  cursor: pointer;
}
.milestone-list {
  margin: 0;
  padding: 0;
  list-style: none;
  display: grid;
  gap: 8px;
}
.milestone-list li {
  display: flex;
  justify-content: space-between;
  padding: 9px 12px;
  border-radius: 10px;
  background: #f8fafc;
  color: #64748b;
  font-size: 13px;
  font-weight: 800;
}
.milestone-list li.unlocked {
  background: #faf5ff;
  color: #6d28d9;
}
</style>
