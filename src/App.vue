<script setup>
import { ref, onMounted, watch } from 'vue'
import { useAuth } from './composables/useAuth'
import { useWardrobe } from './composables/useWardrobe'

import AuthModal from './components/AuthModal.vue'
import MainView from './views/MainView.vue'
import AdminView from './views/AdminView.vue'
import LowRiskAdminView from './views/LowRiskAdminView.vue'

const { currentUser, userProfile, adminCapabilities, isAdmin, isAuthInitialized, initAuth, fetchProfile } = useAuth()
const { fullWardrobeData, myWardrobeIds, wardrobeSyncStatus, stagesData, isLoading, loadingDebugMessage, loadData, syncWardrobeFromCloud, resetWardrobeSession, saveWardrobeToCloud, FORCE_REFRESH_MIN_INTERVAL_MS } = useWardrobe()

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
    />

    <LowRiskAdminView
      v-else-if="currentMode === 'admin' && isAdmin"
      :admin-capabilities="adminCapabilities"
      @back-to-main="currentMode = 'main'"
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

<style>
/* 🌟 这里只保留全局底色和最基础的排版 */
body { margin: 0; padding: 0; font-family: 'PingFang SC', 'Microsoft YaHei', sans-serif; background-color: #fdf2f8; background-image: radial-gradient(#fbcfe8 1px, transparent 1px); background-size: 20px 20px; color: #333; }
.root-wrapper { display: flex; justify-content: center; min-height: 100vh; padding: 20px; box-sizing: border-box; }
.app-container { width: 100%; max-width: 680px; background: rgba(255, 255, 255, 0.85); backdrop-filter: blur(12px); border-radius: 24px; box-shadow: 0 10px 30px rgba(219, 39, 119, 0.1); border: 1px solid rgba(255,255,255,0.6); padding: 30px; margin: 0 auto; box-sizing: border-box; }

@media (max-width: 768px) {
  .root-wrapper { padding: 10px; }
  .app-container { padding: 15px; border-radius: 16px; }
}
</style>
