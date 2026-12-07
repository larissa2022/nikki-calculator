<script setup>
import { defineAsyncComponent, onMounted, ref } from 'vue'
import UnifiedReviewHall from '../components/UnifiedReviewHall.vue'
import { useAudit } from '../composables/useAudit'

const FeatureRequestAdminBoard = defineAsyncComponent(() => import('../components/FeatureRequestAdminBoard.vue'))
const UserManageBoard = defineAsyncComponent(() => import('../components/UserManageBoard.vue'))
const ClothesEntryForm = defineAsyncComponent(() => import('../components/ClothesEntryForm.vue'))

const emit = defineEmits(['back-to-main', 'catalog-updated'])

// 站长后台收敛为 3 个单屏清晰 Tab：统一审核 / 优化建议 / 用户与直录
const activeTab = ref('review')
const suitSearchText = ref('')
const showDirectEntry = ref(false)

const {
  currentUserId,
  allUsersList,
  suitList,
  isSubmitting,
  newClothes,
  fetchAllData,
  fetchSuits,
  executeSubmit,
  approvePendingSuit
} = useAudit()

const quickCreateSuit = async newSuitName => {
  const cleanName = String(newSuitName || '').replace(/[《》]/g, '').trim()
  if (!cleanName) return
  try {
    await approvePendingSuit(cleanName, { allowWithoutPending: true })
    await fetchSuits()
    const created = suitList.value.find(s => s.name === cleanName)
    if (created) {
      newClothes.suit_status = 'existing'
      newClothes.suit_id = created.id
      newClothes.temp_suit_name = ''
      suitSearchText.value = created.name
    }
    emit('catalog-updated')
  } catch (err) {
    window.alert('极速创建套装失败: ' + (err?.message || err))
  }
}

const submitDirectClothes = async () => {
  try {
    await executeSubmit()
    emit('catalog-updated')
  } catch (err) {
    window.alert(err?.message || '直录图鉴失败')
  }
}

onMounted(() => {
  void fetchAllData()
  void fetchSuits()
})
</script>

<template>
  <div class="super-admin-shell">
    <!-- 顶部紧凑 1 栏导航 -->
    <header class="super-admin-header">
      <div class="super-admin-top">
        <button type="button" class="back-btn" @click="emit('back-to-main')">← 返回前台</button>
        <h2>站长管理台</h2>
        <span class="top-spacer" aria-hidden="true"></span>
      </div>

      <nav class="super-admin-tabs" role="tablist" aria-label="站长后台分区">
        <button
          type="button"
          role="tab"
          :aria-selected="activeTab === 'review'"
          class="tab-pill"
          :class="{ active: activeTab === 'review' }"
          @click="activeTab = 'review'"
        >
          统一审核
        </button>
        <button
          type="button"
          role="tab"
          :aria-selected="activeTab === 'suggestions'"
          class="tab-pill"
          :class="{ active: activeTab === 'suggestions' }"
          @click="activeTab = 'suggestions'"
        >
          优化建议
        </button>
        <button
          type="button"
          role="tab"
          :aria-selected="activeTab === 'tools'"
          class="tab-pill"
          :class="{ active: activeTab === 'tools' }"
          @click="activeTab = 'tools'"
        >
          用户与直录
        </button>
      </nav>
    </header>

    <!-- 单屏锁定主体区 -->
    <main class="super-admin-body" :class="{ 'super-admin-body--scroll': activeTab !== 'review' }">
      <UnifiedReviewHall
        v-if="activeTab === 'review'"
        :is-logged-in="true"
        :is-admin-prop="true"
        :is-super-admin-prop="true"
        @catalog-updated="emit('catalog-updated')"
      />

      <div v-else-if="activeTab === 'suggestions'" class="panel-pad">
        <FeatureRequestAdminBoard />
      </div>

      <div v-else class="panel-pad tools-stack">
        <div class="tool-toggle-card">
          <div>
            <strong>站长快速直录图鉴</strong>
            <p>无需排队，直接写入正式图鉴库。</p>
          </div>
          <button type="button" class="tab-pill active" @click="showDirectEntry = !showDirectEntry">
            {{ showDirectEntry ? '收起表单' : '展开直录' }}
          </button>
        </div>

        <section v-if="showDirectEntry" class="direct-entry-card">
          <ClothesEntryForm
            :form="newClothes"
            v-model:suitSearchText="suitSearchText"
            :availableSuits="suitList"
            :isSubmitting="isSubmitting"
            submitText="🚀 站长直发入库"
            submitLoadingText="正在入库..."
            suitNotFoundText="➕ 秒建套装"
            @submit="submitDirectClothes"
            @create-suit="quickCreateSuit"
          />
        </section>

        <UserManageBoard :allUsersList="allUsersList" :currentUserId="currentUserId || ''" />
      </div>
    </main>
  </div>
</template>

<style scoped>
.super-admin-shell {
  display: flex;
  flex-direction: column;
  height: 100dvh;
  max-width: 1040px;
  margin: 0 auto;
  overflow: hidden;
  background: #f8fafc;
}

.super-admin-header {
  flex-shrink: 0;
  background: #fff;
  border-bottom: 1px solid #e2e8f0;
  padding: 8px 12px 10px;
  display: grid;
  gap: 8px;
}

.super-admin-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.super-admin-top h2 {
  margin: 0;
  font-size: 15px;
  font-weight: 900;
  color: #0f172a;
}

.back-btn {
  padding: 5px 10px;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  background: #f8fafc;
  color: #475569;
  font-size: 12px;
  font-weight: 800;
  cursor: pointer;
}

.top-spacer {
  width: 64px;
}

.super-admin-tabs {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 6px;
}

.tab-pill {
  padding: 7px 10px;
  border: 1px solid #e2e8f0;
  border-radius: 10px;
  background: #f8fafc;
  color: #475569;
  font-size: 12px;
  font-weight: 900;
  cursor: pointer;
}

.tab-pill.active {
  border-color: #7c3aed;
  background: #7c3aed;
  color: #fff;
}

.super-admin-body {
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

.super-admin-body--scroll {
  overflow-y: auto;
  -webkit-overflow-scrolling: touch;
}

.panel-pad {
  padding: 12px;
}

.tools-stack {
  display: grid;
  gap: 12px;
}

.tool-toggle-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 12px 14px;
  border-radius: 14px;
  background: #fff;
  border: 1px solid #e2e8f0;
}
.tool-toggle-card strong { display: block; font-size: 14px; color: #0f172a; }
.tool-toggle-card p { margin: 2px 0 0; font-size: 12px; color: #64748b; }

.direct-entry-card {
  padding: 14px;
  border-radius: 14px;
  background: #fff;
  border: 1px solid #e2e8f0;
}
</style>
