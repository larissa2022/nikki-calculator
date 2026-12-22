<script setup>
import { ref } from 'vue'
import AuthBar from '../components/AuthBar.vue'
import Calculator from '../components/Calculator.vue'
import ImportZone from '../components/ImportZone.vue'
import WardrobeGrid from '../components/WardrobeGrid.vue'
import SuitGallery from '../components/SuitGallery.vue'
import UserProfile from '../components/UserProfile.vue'

const props = defineProps({
  currentUser: Object, 
  userProfile: Object, // 🌟 接收全局档案数据
  isAdmin: Boolean, 
  userQuota: Number,
  fullWardrobeData: Array, 
  myWardrobeIds: Array, 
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
  }
})

const emit = defineEmits(['open-login', 'go-admin', 'update:ownedIds', 'save-cloud', 'refresh-profile', 'profile-updated', 'refresh-catalog'])
const currentTab = ref('calculator')

const switchTab = (tab) => {
  currentTab.value = tab
  if (tab === 'suits') emit('refresh-catalog')
}
</script>

<template>
  <div class="app-container">
    <AuthBar 
      :user="currentUser" 
      :profile="userProfile" 
      @open-login="emit('open-login')" 
      @open-profile="currentTab = 'profile'" 
    />

    <header>
      <h1>✨ 奇迹暖暖极速搭配器 ✨</h1>
      <nav class="tabs">
        <button :class="{ active: currentTab === 'calculator' }" @click="switchTab('calculator')">搭配计算</button>
        <button :class="{ active: currentTab === 'import' }" @click="switchTab('import')">录入衣柜</button>
        <button :class="{ active: currentTab === 'wardrobe' }" @click="switchTab('wardrobe')">我的衣柜</button>
        <button :class="{ active: currentTab === 'suits' }" @click="switchTab('suits')">套装图鉴</button>
        <button v-if="isAdmin" :class="{ active: currentTab === 'admin' }" @click="emit('go-admin')" class="admin-tab-btn">图鉴管理</button>
      </nav>
    </header>

    <div v-if="isLoading" class="loading-state">
      <h2>⏳ 奇迹载入中...</h2>
      <div class="loading-progress-track" role="progressbar" :aria-valuenow="loadingProgress?.percent || 0" aria-valuemin="0" aria-valuemax="100">
        <div class="loading-progress-fill" :style="{ width: `${Math.max(4, Math.min(100, loadingProgress?.percent || 0))}%` }"></div>
      </div>
      <p class="loading-progress-text">{{ loadingProgress?.message || '正在同步云端图鉴，首次加载后会自动缓存至本地...' }}</p>
      <p v-if="loadingDebugMessage" class="debug-loading-message">诊断：{{ loadingDebugMessage }}</p>
    </div>

    <div v-else-if="loadError && (!fullWardrobeData || fullWardrobeData.length === 0)" class="load-error-state" role="alert">
      <h3>⚠️ 图鉴加载未完成</h3>
      <p class="load-error-text">{{ loadError }}</p>
      <button type="button" class="retry-load-btn" @click="emit('refresh-catalog', { immediate: true })">
        🔄 重新加载图鉴
      </button>
    </div>
    
    <main v-else>
      <Calculator v-if="currentTab === 'calculator'" :wardrobe="fullWardrobeData" :ownedIds="myWardrobeIds" :stages="stagesData" />
      <ImportZone v-if="currentTab === 'import'" :wardrobe="fullWardrobeData" :ownedIds="myWardrobeIds" :quota="userQuota" :isLoggedIn="!!currentUser" @update:ownedIds="emit('update:ownedIds', $event)" @save-cloud="emit('save-cloud', $event)" @refresh-profile="emit('refresh-profile')" />
      <WardrobeGrid v-if="currentTab === 'wardrobe'" :wardrobe="fullWardrobeData" :ownedIds="myWardrobeIds" :isLoggedIn="!!currentUser" @update:ownedIds="emit('update:ownedIds', $event)" @save-cloud="emit('save-cloud')" />
      <SuitGallery v-if="currentTab === 'suits'" :wardrobe="fullWardrobeData" :ownedIds="myWardrobeIds" :isLoggedIn="!!currentUser" @update:ownedIds="emit('update:ownedIds', $event)" @save-cloud="emit('save-cloud', $event)" @refresh-catalog="emit('refresh-catalog')" />
      
      <UserProfile 
        v-if="currentTab === 'profile'" 
        :profileData="userProfile" 
        @refresh-data="emit('refresh-profile')" 
        @profile-updated="emit('profile-updated', $event)"
      />
    </main>
  </div>
</template>

<style scoped>
/* 这里原本在 App.vue 里关于导航栏的样式，以后就归 MainView 管了 */
header { text-align: center; margin-bottom: 25px; animation: slideDown 0.5s ease-out; }
h1 { color: #f472b6; font-size: 24px; margin-bottom: 20px; font-weight: 900; letter-spacing: 1px; text-shadow: 0 2px 4px rgba(244, 114, 182, 0.2); }
.tabs { display: flex; justify-content: center; gap: 10px; flex-wrap: wrap; }
.tabs button { background: rgba(255, 255, 255, 0.6); border: 2px solid #fbcfe8; padding: 10px 18px; border-radius: 12px; cursor: pointer; font-size: 14px; font-weight: bold; color: #db2777; transition: all 0.3s; }
.tabs button.active { background: linear-gradient(135deg, #f472b6 0%, #d946ef 100%); color: white; border-color: transparent; box-shadow: 0 4px 15px rgba(244, 114, 182, 0.3); transform: translateY(-2px); }
.tabs button:hover:not(.active) { background: #fdf2f8; transform: translateY(-1px); }
.admin-tab-btn { background: #f3e8ff !important; border-color: #d8b4fe !important; color: #9333ea !important; }
.admin-tab-btn.active { background: linear-gradient(135deg, #a855f7 0%, #7c3aed 100%) !important; color: white !important; }
.loading-state { text-align: center; padding: 40px 16px; color: #f472b6; }
.loading-progress-track { width: 100%; max-width: 320px; height: 10px; margin: 14px auto 10px; background: #fce7f3; border-radius: 999px; overflow: hidden; }
.loading-progress-fill { height: 100%; background: linear-gradient(90deg, #f472b6 0%, #a855f7 100%); border-radius: 999px; transition: width 0.25s ease; }
.loading-progress-text { margin: 0 auto; max-width: 380px; color: #9d174d; font-size: 13px; font-weight: 600; line-height: 1.6; }
.load-error-state { text-align: center; padding: 36px 20px; background: #fff1f2; border: 1.5px solid #fecdd3; border-radius: 18px; color: #9f1239; }
.load-error-state h3 { margin: 0 0 10px; font-size: 17px; }
.load-error-text { margin: 0 auto 16px; max-width: 420px; font-size: 13px; line-height: 1.6; color: #881337; word-break: break-word; }
.retry-load-btn { background: linear-gradient(135deg, #f472b6 0%, #d946ef 100%); color: #fff; border: none; border-radius: 999px; padding: 10px 22px; font-size: 14px; font-weight: 800; cursor: pointer; box-shadow: 0 4px 12px rgba(219, 39, 119, 0.25); }
.debug-loading-message { margin: 12px auto 0; max-width: 420px; color: #64748b; font-size: 13px; line-height: 1.7; word-break: break-word; }
@keyframes slideDown { from { opacity: 0; transform: translateY(-20px); } to { opacity: 1; transform: translateY(0); } }
</style>
