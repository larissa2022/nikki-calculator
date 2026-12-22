<script setup>
import { computed, defineAsyncComponent, nextTick, ref, watch } from 'vue'
import AuthBar from '../components/AuthBar.vue'
import Calculator from '../components/Calculator.vue'
import HomepageMonthlyThanks from '../components/HomepageMonthlyThanks.vue'
import MomoDonateWidget from '../components/MomoDonateWidget.vue'
import {
  COMMUNITY_SUB_TABS,
  ME_SUB_TABS,
  PRIMARY_NAV_ITEMS,
  WARDROBE_SUB_TABS,
  getPrimaryNavKey,
  normalizeMainTabForSession,
  readMainTab,
  writeMainTab
} from '../utils/navigationState'

// 次级业务模块全部按需懒加载，保持移动端首屏极轻
const ImportZone = defineAsyncComponent(() => import('../components/ImportZone.vue'))
const WardrobeGrid = defineAsyncComponent(() => import('../components/WardrobeGrid.vue'))
const SuitGallery = defineAsyncComponent(() => import('../components/SuitGallery.vue'))
const ContributorGallery = defineAsyncComponent(() => import('../components/ContributorGallery.vue'))
const PointsLeaderboard = defineAsyncComponent(() => import('../components/PointsLeaderboard.vue'))
const CorrectionRequestBoard = defineAsyncComponent(() => import('../components/CorrectionRequestBoard.vue'))
const UnifiedReviewHall = defineAsyncComponent(() => import('../components/UnifiedReviewHall.vue'))
const UserProfile = defineAsyncComponent(() => import('../components/UserProfile.vue'))
const AboutProject = defineAsyncComponent(() => import('../components/AboutProject.vue'))
const DonationSupport = defineAsyncComponent(() => import('../components/DonationSupport.vue'))
const FeatureRequestBoard = defineAsyncComponent(() => import('../components/FeatureRequestBoard.vue'))

const props = defineProps({
  currentUser: Object,
  authInitialized: Boolean,
  userProfile: Object,
  isAdmin: Boolean,
  adminCapabilities: { type: Object, default: () => ({}) },
  fullWardrobeData: Array,
  myWardrobeIds: Array,
  wardrobeSyncStatus: { type: String, default: 'idle' },
  stagesData: Array,
  isLoading: Boolean,
  loadingDebugMessage: String,
  loadingProgress: {
    type: Object,
    default: () => ({ loadedPages: 0, totalPages: 0, percent: 0, message: '' })
  },
  loadError: {
    type: String,
    default: ''
  },
  cloudSaveNotice: Object
})

const emit = defineEmits([
  'open-login',
  'go-admin',
  'update:ownedIds',
  'save-cloud',
  'refresh-profile',
  'profile-updated',
  'refresh-catalog',
  'retry-wardrobe'
])

const currentTab = ref(normalizeMainTabForSession(
  readMainTab(),
  Boolean(props.currentUser),
  props.authInitialized
))

const shellMainRef = ref(null)
const isLockedTab = computed(() => ['calculator', 'wardrobe', 'suits', 'jury', 'profile'].includes(currentTab.value))
const primaryNav = computed(() => getPrimaryNavKey(currentTab.value))
const isWardrobeSection = computed(() => primaryNav.value === 'wardrobe')
const visibleWardrobeSubTabs = computed(() => (
  props.currentUser
    ? WARDROBE_SUB_TABS
    : WARDROBE_SUB_TABS.filter(sub => sub.key !== 'import')
))
const isCommunitySubPage = computed(() => COMMUNITY_SUB_TABS.has(currentTab.value))
const isMeSubPage = computed(() => ME_SUB_TABS.has(currentTab.value))

const SUB_PAGE_TITLES = {
  jury: '待核对大厅',
  corrections: '图鉴报错',
  leaderboard: '积分排行',
  contributors: '贡献名录',
  suggestions: '优化建议',
  profile: '个人资料与积分荣誉',
  about: '关于项目',
  donate: '自愿打赏'
}

const currentSubPageTitle = computed(() => SUB_PAGE_TITLES[currentTab.value] || '')
const displayUserName = computed(() => props.userProfile?.username || props.currentUser?.email || '未命名玩家')

const switchTab = (tab) => {
  const nextTab = writeMainTab(tab)
  currentTab.value = nextTab
  nextTick(() => shellMainRef.value?.scrollTo?.({ top: 0 }))
  if (nextTab === 'suits') emit('refresh-catalog')
}

const openPrimaryNav = (navItem) => {
  if (navItem.key === 'wardrobe' && isWardrobeSection.value) return
  switchTab(navItem.defaultTab)
}

const openCommunityEntry = (tab, requiresAuth = false) => {
  if (requiresAuth && !props.currentUser) {
    emit('open-login')
    return
  }
  switchTab(tab)
}

const handleSignedOut = () => {
  const nextTab = normalizeMainTabForSession(currentTab.value, false)
  if (nextTab !== currentTab.value) switchTab(nextTab)
}

watch(
  [() => props.currentUser, () => props.authInitialized],
  ([currentUser, authInitialized]) => {
    if (authInitialized && !currentUser) handleSignedOut()
  }
)
</script>

<template>
  <div class="app-container">
    <!-- 顶部极简壳栏：品牌名 + 登录态 -->
    <header class="shell-header">
      <div class="shell-topbar">
        <button type="button" class="brand-title" @click="switchTab('calculator')">
          <span class="brand-mark" aria-hidden="true">✨</span>
          <span>奇暖极速搭配器</span>
        </button>

        <AuthBar
          :user="currentUser"
          :profile="userProfile"
          @open-login="emit('open-login')"
          @open-profile="switchTab('profile')"
          @signed-out="handleSignedOut"
        />
      </div>

      <!-- PC 端主导航（4 主 Tab） -->
      <nav class="desktop-primary-nav" aria-label="主导航">
        <button
          v-for="item in PRIMARY_NAV_ITEMS"
          :key="item.key"
          type="button"
          class="desktop-nav-btn"
          :class="{ active: primaryNav === item.key }"
          @click="openPrimaryNav(item)"
        >
          <span>{{ item.label }}</span>
        </button>
      </nav>
    </header>

    <!-- 新任期管理员提示 -->
    <div
      v-if="adminCapabilities.show_grant_notice"
      class="grant-banner"
      role="status"
    >
      {{ adminCapabilities.term_source === 'monthly' ? '您已自动成为本月社区管理员' : '您已获得社区管理员权限' }}，可前往“待核对大厅”或“我的 → 图鉴管理”快速审核。
    </div>

    <div v-if="isLoading" class="loading-state" role="status">
      <strong>⏳ {{ loadingProgress?.message || '正在加载...' }}</strong>
      <div class="loading-progress-track" role="progressbar" :aria-valuenow="loadingProgress?.percent || 0" aria-valuemin="0" aria-valuemax="100">
        <div class="loading-progress-fill" :style="{ width: `${Math.max(4, Math.min(100, loadingProgress?.percent || 0))}%` }"></div>
      </div>
      <p v-if="loadingDebugMessage" class="debug-loading-message">诊断：{{ loadingDebugMessage }}</p>
    </div>

    <div
      v-else-if="loadError && (!fullWardrobeData || fullWardrobeData.length === 0)"
      class="load-error-banner"
      role="alert"
    >
      <span>⚠️ {{ loadError }}</span>
      <button type="button" class="retry-load-btn" @click="emit('refresh-catalog', { immediate: true })">
        🔄 重新加载
      </button>
    </div>

    <div
      v-if="cloudSaveNotice"
      class="cloud-save-notice"
      :class="`cloud-save-notice--${cloudSaveNotice.type}`"
      role="status"
    >
      {{ cloudSaveNotice.message }}
    </div>

    <!-- 二级导航条：提到滚动区外常驻 -->
    <div v-if="isWardrobeSection" class="segmented-bar" role="tablist" aria-label="衣柜子功能">
      <button
        v-for="sub in visibleWardrobeSubTabs"
        :key="sub.key"
        type="button"
        role="tab"
        :aria-selected="currentTab === sub.key"
        class="segmented-btn"
        :class="{ active: currentTab === sub.key }"
        @click="switchTab(sub.key)"
      >
        {{ sub.label }}
      </button>
    </div>
    <div v-else-if="isCommunitySubPage" class="subpage-bar">
      <button type="button" class="subpage-back" @click="switchTab('community')">← 返回社区</button>
      <span class="subpage-title">{{ currentSubPageTitle }}</span>
    </div>
    <div v-else-if="isMeSubPage" class="subpage-bar">
      <button type="button" class="subpage-back" @click="switchTab('me')">← 返回我的</button>
      <span class="subpage-title">{{ currentSubPageTitle }}</span>
    </div>

    <main ref="shellMainRef" class="shell-main" :class="{ 'shell-main--locked': isLockedTab }">
      <!-- 1. 搭配计算（首屏直达） -->
      <template v-if="currentTab === 'calculator'">
        <HomepageMonthlyThanks />
        <Calculator
          :wardrobe="fullWardrobeData"
          :ownedIds="myWardrobeIds"
          :stages="stagesData"
          :isLoggedIn="Boolean(currentUser)"
          :isAuthInitialized="authInitialized"
          :wardrobeStatus="wardrobeSyncStatus"
          @open-import="openCommunityEntry('import', true)"
          @retry-wardrobe="emit('retry-wardrobe')"
        />
      </template>

      <!-- 2. 衣柜中心（合并：我的衣柜 / 录入衣柜 / 套装图鉴） -->
      <template v-else-if="isWardrobeSection">
        <WardrobeGrid
          v-if="currentTab === 'wardrobe'"
          :wardrobe="fullWardrobeData"
          :ownedIds="myWardrobeIds"
          :isLoggedIn="!!currentUser"
          @update:ownedIds="emit('update:ownedIds', $event)"
          @save-cloud="emit('save-cloud', $event)"
        />
        <ImportZone
          v-else-if="currentTab === 'import' && currentUser"
          :key="currentUser?.id || 'guest'"
          :wardrobe="fullWardrobeData"
          :ownedIds="myWardrobeIds"
          :isLoggedIn="!!currentUser"
          :userId="currentUser?.id || ''"
          @update:ownedIds="emit('update:ownedIds', $event)"
          @save-cloud="emit('save-cloud', $event)"
          @refresh-profile="emit('refresh-profile')"
        />
        <SuitGallery
          v-else-if="currentTab === 'suits'"
          :wardrobe="fullWardrobeData"
          :ownedIds="myWardrobeIds"
          :isLoggedIn="!!currentUser"
          @update:ownedIds="emit('update:ownedIds', $event)"
          @save-cloud="emit('save-cloud', $event)"
          @refresh-catalog="emit('refresh-catalog', $event)"
          @open-correction="openCommunityEntry('corrections', true)"
        />
      </template>

      <!-- 3. 社区枢纽与二级页 -->
      <template v-else-if="currentTab === 'community'">
        <section class="hub-section">
          <div class="hub-intro">
            <h2>社区共建</h2>
          </div>

          <div class="hub-grid">
            <button type="button" class="hub-card" @click="openCommunityEntry('jury', true)">
              <span class="hub-card__icon" aria-hidden="true">✅</span>
              <span class="hub-card__body">
                <strong>待核对大厅</strong>
                <small>{{ currentUser ? '3人确认自动生效 · 核对 +2分' : '登录后参与核对' }}</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="openCommunityEntry('corrections', true)">
              <span class="hub-card__icon" aria-hidden="true">🛠️</span>
              <span class="hub-card__body">
                <strong>图鉴报错</strong>
                <small>{{ currentUser ? '截图可选 · 通过 +5分' : '登录后提交纠错' }}</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="openCommunityEntry('leaderboard', true)">
              <span class="hub-card__icon" aria-hidden="true">🏆</span>
              <span class="hub-card__body">
                <strong>积分排行</strong>
                <small>{{ currentUser ? '总榜 / 当月 / 上月榜' : '登录后查看榜单' }}</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="openCommunityEntry('contributors', false)">
              <span class="hub-card__icon" aria-hidden="true">🌟</span>
              <span class="hub-card__body">
                <strong>贡献名录</strong>
                <small>图鉴共建署名</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="openCommunityEntry('suggestions', false)">
              <span class="hub-card__icon" aria-hidden="true">💡</span>
              <span class="hub-card__body">
                <strong>优化建议</strong>
                <small>提需求与点赞排序</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>
          </div>
        </section>
      </template>

      <template v-else-if="isCommunitySubPage">
        <ContributorGallery v-if="currentTab === 'contributors'" :wardrobe="fullWardrobeData" />
        <FeatureRequestBoard
          v-else-if="currentTab === 'suggestions'"
          :key="currentUser?.id || 'guest'"
          :is-logged-in="Boolean(currentUser)"
          :user-id="currentUser?.id || ''"
        />
        <PointsLeaderboard
          v-else-if="currentTab === 'leaderboard'"
          :key="currentUser?.id || 'guest'"
        />
        <CorrectionRequestBoard
          v-else-if="currentTab === 'corrections'"
          :key="currentUser?.id || 'guest'"
          :isLoggedIn="Boolean(currentUser)"
          :userId="currentUser?.id || ''"
          :wardrobe="fullWardrobeData"
        />
        <UnifiedReviewHall
          v-else-if="currentTab === 'jury'"
          :key="currentUser?.id || 'guest'"
          :is-logged-in="Boolean(currentUser)"
          :is-admin-prop="Boolean(isAdmin)"
          :is-super-admin-prop="adminCapabilities.is_super_admin === true"
          @catalog-updated="emit('refresh-catalog', { immediate: true })"
        />
      </template>

      <!-- 4. 我的中心与二级页 -->
      <template v-else-if="currentTab === 'me'">
        <section class="hub-section">
          <div v-if="currentUser" class="me-hero-card">
            <div class="me-hero-info">
              <div class="me-avatar" aria-hidden="true">🎀</div>
              <div>
                <strong>{{ displayUserName }}</strong>
                <p>已同步 {{ myWardrobeIds?.length || 0 }} 件云端衣柜</p>
              </div>
            </div>
            <button type="button" class="me-hero-btn" @click="switchTab('profile')">积分与资料</button>
          </div>

          <div v-else class="me-hero-card me-hero-card--guest">
            <div>
              <strong>登录同步云端衣柜</strong>
              <p>登录后可只按自己的衣柜算高分，并参与图鉴补录与社区陪审。</p>
            </div>
            <button type="button" class="me-hero-btn" @click="emit('open-login')">去登录</button>
          </div>

          <div class="hub-grid">
            <button
              v-if="isAdmin"
              type="button"
              class="hub-card hub-card--admin"
              @click="emit('go-admin')"
            >
              <span class="hub-card__icon" aria-hidden="true">🛡️</span>
              <span class="hub-card__body">
                <strong>图鉴管理</strong>
                <small>{{ adminCapabilities.is_super_admin ? '统一审核、优化建议与站长兜底' : '快速审核、一键撤销与成员牵制' }}</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button v-if="currentUser" type="button" class="hub-card" @click="switchTab('profile')">
              <span class="hub-card__icon" aria-hidden="true">✨</span>
              <span class="hub-card__body">
                <strong>个人中心</strong>
                <small>代号、积分与贡献记录</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="switchTab('about')">
              <span class="hub-card__icon" aria-hidden="true">📖</span>
              <span class="hub-card__body">
                <strong>关于项目</strong>
                <small>项目说明</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>

            <button type="button" class="hub-card" @click="switchTab('donate')">
              <span class="hub-card__icon" aria-hidden="true">💖</span>
              <span class="hub-card__body">
                <strong>自愿打赏</strong>
                <small>用爱发电 · 随心支持</small>
              </span>
              <span class="hub-card__arrow" aria-hidden="true">›</span>
            </button>
          </div>
        </section>
      </template>

      <template v-else-if="isMeSubPage">
        <UserProfile
          v-if="currentTab === 'profile'"
          :key="currentUser?.id || 'guest'"
          :profileData="userProfile"
          :adminCapabilities="adminCapabilities"
          @refresh-data="emit('refresh-profile')"
          @profile-updated="emit('profile-updated', $event)"
        />
        <AboutProject v-else-if="currentTab === 'about'" @open-donate="switchTab('donate')" />
        <DonationSupport v-else-if="currentTab === 'donate'" />
      </template>
    </main>

    <!-- PC 端页脚声明 -->
    <footer class="site-footer">
      <span>奇迹暖暖极速搭配器将继续免费使用</span>
      <nav aria-label="项目说明">
        <button type="button" @click="switchTab('about')">关于项目</button>
        <button type="button" @click="switchTab('donate')">打赏</button>
      </nav>
    </footer>

    <!-- 移动端底部 4 主 Tab 栏：作为 app-container 末尾 flex 子元素，物理贴底，无需 fixed -->
    <nav class="mobile-bottom-nav" aria-label="底部主导航">
      <button
        v-for="item in PRIMARY_NAV_ITEMS"
        :key="item.key"
        type="button"
        class="mobile-nav-item"
        :class="{ active: primaryNav === item.key }"
        @click="openPrimaryNav(item)"
      >
        <span class="mobile-nav-icon" aria-hidden="true">
          <svg v-if="item.key === 'calculator'" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9z" /><path d="M19 16v4M17 18h4" /></svg>
          <svg v-else-if="item.key === 'wardrobe'" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 4a3 3 0 006 0" /><path d="M9 4L3 8l2.5 3.5L8 10v10h8V10l2.5 1.5L21 8l-6-4" /></svg>
          <svg v-else-if="item.key === 'community'" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20s-7-4.4-7-10a4 4 0 017-2.6A4 4 0 0119 10c0 5.6-7 10-7 10z" /></svg>
          <svg v-else viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="8" r="3.6" /><path d="M4.5 20c.8-3.8 4-5.6 7.5-5.6s6.7 1.8 7.5 5.6" /></svg>
        </span>
        <span class="mobile-nav-label">{{ item.label }}</span>
      </button>
    </nav>

    <MomoDonateWidget :hidden="currentTab === 'donate'" :avoid-bottom-dock="currentTab === 'jury'" />
  </div>
</template>

<style scoped>
.shell-header { margin-bottom: 16px; }
.shell-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding-bottom: 10px;
  border-bottom: 1px solid var(--nk-line);
}
.brand-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: 0;
  padding: 0;
  background: transparent;
  color: var(--nk-primary);
  font-size: 18px;
  font-weight: 900;
  cursor: pointer;
  white-space: nowrap;
}
.brand-mark { font-size: 18px; }

.desktop-primary-nav {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 10px;
  margin-top: 14px;
}
.desktop-nav-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  padding: 10px 12px;
  border-radius: var(--nk-radius-pill);
  border: 1px solid var(--nk-pink-200);
  background: #fff;
  color: var(--nk-pink-400);
  font-size: 14px;
  font-weight: 800;
  cursor: pointer;
  transition: all 0.2s var(--nk-ease);
}
.desktop-nav-btn:hover { background: var(--nk-pink-50); }
.desktop-nav-btn:active { transform: scale(0.97); }
.desktop-nav-btn.active {
  background: var(--nk-gradient);
  color: #fff;
  border-color: transparent;
  box-shadow: 0 4px 14px rgba(219, 39, 119, 0.25);
}

.grant-banner {
  margin-bottom: 12px;
  padding: 12px 14px;
  border-radius: var(--nk-radius-md);
  border: 1px solid #e9d5ff;
  background: var(--nk-accent-soft);
  color: #6b21a8;
  font-size: 13px;
  font-weight: 800;
  line-height: 1.5;
}
.loading-state { margin-bottom: 12px; padding: 10px 12px; border: 1px solid var(--nk-border-pink); border-radius: 12px; background: var(--nk-primary-soft); color: #be185d; font-size: 12px; text-align: center; }
.cloud-save-notice { margin-bottom: 12px; padding: 10px 12px; border: 1px solid; border-radius: 12px; font-size: 13px; font-weight: 800; text-align: center; }
.cloud-save-notice--success { border-color: #bbf7d0; background: #f0fdf4; color: #15803d; }
.cloud-save-notice--error { border-color: #fecaca; background: #fef2f2; color: #b91c1c; }
.debug-loading-message { margin: 8px auto 0; max-width: 420px; color: var(--nk-text-muted); font-size: 12px; word-break: break-word; }
.loading-progress-track { width: 100%; max-width: 280px; height: 7px; margin: 8px auto 0; background: #fce7f3; border-radius: 999px; overflow: hidden; }
.loading-progress-fill { height: 100%; background: var(--nk-gradient); border-radius: 999px; transition: width 0.25s ease; }
.load-error-banner { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 12px; padding: 10px 12px; border: 1px solid #fecdd3; border-radius: 12px; background: #fff1f2; color: #9f1239; font-size: 12.5px; font-weight: 700; }
.retry-load-btn { flex-shrink: 0; border: 0; padding: 6px 14px; border-radius: 999px; background: var(--nk-gradient); color: #fff; font-size: 12px; font-weight: 800; cursor: pointer; }

/* 衣柜内 3 段分段切换器 */
.segmented-bar {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 6px;
  padding: 4px;
  margin-bottom: 14px;
  border-radius: var(--nk-radius-md);
  background: var(--nk-pink-100);
}
.segmented-btn {
  border: 0;
  min-height: 40px;
  padding: 9px 6px;
  border-radius: var(--nk-radius-sm);
  background: transparent;
  color: var(--nk-text-soft);
  font-size: 13px;
  font-weight: 800;
  cursor: pointer;
  transition: all 0.25s var(--nk-ease);
}
.segmented-btn:active { transform: scale(0.96); }
.segmented-btn.active {
  background: #fff;
  color: var(--nk-primary);
  box-shadow: 0 2px 8px rgba(219, 39, 119, 0.14);
}

/* 社区 / 我的 枢纽卡片 */
.hub-section { display: grid; gap: 14px; }
.hub-intro { padding: 4px 2px; }
.hub-intro h2 { margin: 0 0 4px; font-size: 18px; font-weight: 900; color: var(--nk-text); }
.hub-intro p { margin: 0; font-size: 13px; color: var(--nk-text-muted); }
.hub-grid { display: grid; gap: 10px; }
.hub-card {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  padding: 14px 16px;
  border-radius: var(--nk-radius-md);
  border: 1px solid var(--nk-line);
  background: #fff;
  text-align: left;
  cursor: pointer;
  box-shadow: var(--nk-shadow-soft);
  transition: transform 0.18s var(--nk-ease), border-color 0.18s, box-shadow 0.18s;
}
.hub-card:hover { border-color: var(--nk-pink-200); transform: translateY(-1px); }
.hub-card:active { transform: scale(0.98); box-shadow: var(--nk-shadow-press); }
.hub-card--admin { border-color: #d8b4fe; background: linear-gradient(135deg, #faf5ff 0%, #f3e8ff 100%); }
.hub-card__icon { display: grid; place-items: center; width: 40px; height: 40px; border-radius: 12px; background: var(--nk-pink-100); font-size: 20px; flex-shrink: 0; }
.hub-card--admin .hub-card__icon { background: var(--nk-lilac-100); }
.hub-card__body { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.hub-card__body strong { font-size: 15px; font-weight: 900; color: var(--nk-text); }
.hub-card__body small { font-size: 12px; color: var(--nk-text-muted); }
.hub-card__arrow { font-size: 20px; color: var(--nk-pink-200); font-weight: 700; }

.me-hero-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 16px;
  border-radius: var(--nk-radius-md);
  background: linear-gradient(135deg, #fff1f2 0%, #fdf4ff 100%);
  border: 1px solid var(--nk-border-pink);
}
.me-hero-info { display: flex; align-items: center; gap: 12px; min-width: 0; }
.me-avatar {
  width: 44px;
  height: 44px;
  border-radius: 50%;
  background: #fff;
  display: grid;
  place-items: center;
  font-size: 22px;
  box-shadow: 0 2px 8px rgba(219, 39, 119, 0.12);
  flex-shrink: 0;
}
.me-hero-card strong { display: block; font-size: 15px; font-weight: 900; color: var(--nk-text); }
.me-hero-card p { margin: 2px 0 0; font-size: 12px; color: var(--nk-text-muted); }
.me-hero-btn {
  flex-shrink: 0;
  border: 0;
  padding: 9px 14px;
  border-radius: 999px;
  background: var(--nk-gradient);
  color: #fff;
  font-size: 13px;
  font-weight: 800;
  cursor: pointer;
  transition: transform 0.15s var(--nk-ease);
}
.me-hero-btn:active { transform: scale(0.95); }

/* 二级页返回栏 */
.subpage-bar {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-bottom: 12px;
  padding: 8px 12px;
  border-radius: 12px;
  background: #fff;
  border: 1px solid #f1f5f9;
}
.subpage-back {
  border: 0;
  min-height: 36px;
  padding: 6px 12px;
  border-radius: var(--nk-radius-pill);
  background: var(--nk-primary-soft);
  color: var(--nk-primary);
  font-size: 13px;
  font-weight: 800;
  cursor: pointer;
}
.subpage-title { font-size: 14px; font-weight: 900; color: var(--nk-text); }

/* PC 页脚 */
.site-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  margin-top: 24px;
  padding: 14px 4px 2px;
  border-top: 1px solid #f1f5f9;
  color: #94a3b8;
  font-size: 11px;
  font-weight: 700;
}
.site-footer nav { display: flex; gap: 10px; }
.site-footer button { border: 0; background: transparent; color: var(--nk-accent); font-size: 12px; font-weight: 800; cursor: pointer; }

/* 移动端底部固定 4 主 Tab 栏 */
.mobile-bottom-nav { display: none; }

@media (max-width: 767px) {
  .shell-header {
    flex-shrink: 0;
    margin-bottom: 0;
    padding: calc(6px + env(safe-area-inset-top, 0px)) 12px 0;
  }
  .shell-topbar { flex-wrap: nowrap; min-height: 44px; max-height: 48px; padding-bottom: 6px; }
  .shell-main {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    overflow-x: hidden;
    -webkit-overflow-scrolling: touch;
    overscroll-behavior-y: contain;
    padding: 8px 12px 14px;
  }
  .shell-main--locked {
    display: flex;
    flex-direction: column;
    overflow: hidden;
    padding-bottom: 6px;
  }
  .brand-title { font-size: 16px; }
  .brand-mark { font-size: 16px; }
  .desktop-primary-nav { display: none; }
  .site-footer { display: none; }

  .grant-banner,
  .loading-state,
  .cloud-save-notice { flex-shrink: 0; margin: 0 12px 6px; padding: 6px 12px; font-size: 12px; line-height: 1.4; }

  /* 衣柜分段条：压缩高度，把首屏留给卡片 */
  .segmented-bar { flex-shrink: 0; gap: 4px; padding: 3px; margin: 4px 12px 0; border-radius: var(--nk-radius-pill); }
  .segmented-btn { min-height: 34px; padding: 6px 4px; font-size: 13px; border-radius: var(--nk-radius-pill); }

  /* 社区 / 我的：一屏装下 */
  .hub-section { gap: 10px; }
  .hub-intro { padding: 0 2px; }
  .hub-intro h2 { font-size: 16px; margin-bottom: 2px; }
  .hub-intro p { font-size: 12px; line-height: 1.5; }
  .hub-grid { gap: 8px; }
  .hub-card { gap: 10px; padding: 10px 12px; min-height: 56px; }
  .hub-card__icon { width: 36px; height: 36px; border-radius: 10px; font-size: 18px; }
  .hub-card__body strong { font-size: 14px; }
  .hub-card__body small { font-size: 11.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .me-hero-card { padding: 12px; gap: 10px; }
  .me-avatar { width: 40px; height: 40px; font-size: 20px; }
  .me-hero-card p { line-height: 1.45; }
  .me-hero-btn { padding: 8px 12px; font-size: 12px; }

  .subpage-bar { flex-shrink: 0; margin: 4px 12px 0; padding: 4px 8px; }
  .subpage-back { min-height: 34px; padding: 4px 10px; }

  .mobile-bottom-nav {
    position: relative;
    flex-shrink: 0;
    z-index: 900;
    display: grid;
    grid-template-columns: repeat(4, 1fr);
    align-items: stretch;
    box-sizing: border-box;
    height: calc(var(--nk-bottom-nav-height) + env(safe-area-inset-bottom, 0px));
    padding: 4px 6px env(safe-area-inset-bottom, 0px);
    background: rgba(255, 255, 255, 0.97);
    border-top: 1px solid #fce7f3;
    box-shadow: 0 -4px 16px rgba(219, 39, 119, 0.08);
    -webkit-user-select: none;
    user-select: none;
  }
  .mobile-nav-item {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 2px;
    min-height: var(--nk-tap-min);
    border: 0;
    background: transparent;
    color: var(--nk-text-soft);
    font-size: 11px;
    line-height: 1.2;
    font-weight: 800;
    cursor: pointer;
    padding: 2px 0;
    touch-action: manipulation;
    transition: color 0.2s;
  }
  .mobile-nav-icon {
    display: grid;
    place-items: center;
    width: 48px;
    height: 28px;
    border-radius: var(--nk-radius-pill);
    transition: background 0.25s var(--nk-ease), transform 0.2s var(--nk-ease), box-shadow 0.25s;
  }
  .mobile-nav-item:active .mobile-nav-icon { transform: scale(0.9); }
  .mobile-nav-item.active { color: var(--nk-primary); }
  .mobile-nav-item.active .mobile-nav-icon { background: var(--nk-pink-100); box-shadow: 0 0 12px rgba(240, 138, 180, 0.4); }
}
</style>
