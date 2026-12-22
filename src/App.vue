<script setup>
import { defineAsyncComponent, ref, onMounted, watch } from 'vue'
import { useAuth } from './composables/useAuth'
import { useWardrobe } from './composables/useWardrobe'

import MainView from './views/MainView.vue'

// 非首屏重型视图与弹窗按需懒加载，显著压低移动端首屏 JS 体积
const AuthModal = defineAsyncComponent(() => import('./components/AuthModal.vue'))
const AdminView = defineAsyncComponent(() => import('./views/AdminView.vue'))
const LowRiskAdminView = defineAsyncComponent(() => import('./views/LowRiskAdminView.vue'))

const { currentUser, userProfile, adminCapabilities, isAdmin, isAuthInitialized, initAuth, fetchProfile } = useAuth()
const { fullWardrobeData, myWardrobeIds, wardrobeSyncStatus, stagesData, isLoading, loadingDebugMessage, loadingProgress, loadError, loadData, syncWardrobeFromCloud, resetWardrobeSession, saveWardrobeToCloud, FORCE_REFRESH_MIN_INTERVAL_MS } = useWardrobe()

const currentMode = ref('main')
const isAuthModalOpen = ref(false)
const cloudSaveNotice = ref(null)
let cloudSaveNoticeSequence = 0

const showCloudSaveNotice = (type, message) => {
  const sequence = ++cloudSaveNoticeSequence
  cloudSaveNotice.value = { type, message }
  setTimeout(() => {
    if (sequence === cloudSaveNoticeSequence) cloudSaveNotice.value = null
  }, 5000)
}

// 只监听用户 ID 变化，避免切回标签页或 Token 自动刷新导致同账号衣柜被清空重拉
watch(() => currentUser.value?.id || null, (newUserId, previousUserId) => {
  if (newUserId === previousUserId) return
  currentMode.value = 'main'
  if (newUserId) syncWardrobeFromCloud(newUserId)
  else resetWardrobeSession()
}, { flush: 'sync' })

onMounted(() => {
  initAuth().catch(err => console.error('初始化登录状态失败:', err))
  loadData()
})

const handleSaveCloud = async (payload = {}) => {
  try {
    await saveWardrobeToCloud(currentUser.value?.id, payload.ids || null, { mode: payload.mode || 'replace' })
    showCloudSaveNotice('success', '保存成功，衣柜数据已同步至云端。')
  } catch (err) {
    showCloudSaveNotice('error', `保存失败：${err.message}`)
  }
}

const handleRefreshCatalog = async (options = {}) => {
  const minIntervalMs = options?.immediate ? 0 : FORCE_REFRESH_MIN_INTERVAL_MS
  await loadData({ force: true, minIntervalMs })
  if (currentUser.value && options?.immediate) {
    await syncWardrobeFromCloud(currentUser.value.id)
  }
}

const handleRetryWardrobe = () => {
  if (currentUser.value?.id) void syncWardrobeFromCloud(currentUser.value.id)
}

const handleProfileUpdated = (updatedProfile) => {
  userProfile.value = {
    ...(userProfile.value || {}),
    ...(updatedProfile || {})
  }
}
</script>

<template>
  <div class="root-wrapper">
    <AuthModal v-if="isAuthModalOpen" @close="isAuthModalOpen = false" />
    
    <AdminView
      v-if="currentMode === 'admin' && adminCapabilities.is_super_admin"
      @back-to-main="currentMode = 'main'"
      @catalog-updated="handleRefreshCatalog({ immediate: true })"
    />

    <LowRiskAdminView
      v-else-if="currentMode === 'admin' && isAdmin"
      :admin-capabilities="adminCapabilities"
      @back-to-main="currentMode = 'main'"
      @catalog-updated="handleRefreshCatalog({ immediate: true })"
    />

    <MainView 
      v-else
      :currentUser="currentUser"
      :authInitialized="isAuthInitialized"
      :userProfile="userProfile" 
      :isAdmin="isAdmin"
      :adminCapabilities="adminCapabilities"
      :fullWardrobeData="fullWardrobeData"
      :myWardrobeIds="myWardrobeIds"
      :wardrobeSyncStatus="wardrobeSyncStatus"
      :stagesData="stagesData"
      :isLoading="isLoading"
      :loadingDebugMessage="loadingDebugMessage"
      :loadingProgress="loadingProgress"
      :loadError="loadError"
      :cloudSaveNotice="cloudSaveNotice"
      @open-login="isAuthModalOpen = true"
      @go-admin="currentMode = 'admin'"
      @update:ownedIds="myWardrobeIds = $event"
      @save-cloud="handleSaveCloud"
      @refresh-profile="fetchProfile"
      @profile-updated="handleProfileUpdated"
      @refresh-catalog="handleRefreshCatalog"
      @retry-wardrobe="handleRetryWardrobe"
    />
    </div>
</template>
