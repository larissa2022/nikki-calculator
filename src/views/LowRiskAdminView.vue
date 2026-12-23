<script setup>
import UnifiedReviewHall from '../components/UnifiedReviewHall.vue'

defineProps({
  adminCapabilities: { type: Object, required: true }
})

const emit = defineEmits(['back-to-main', 'catalog-updated'])
</script>

<template>
  <div class="admin-shell">
    <header class="admin-shell-bar">
      <button type="button" class="back-btn" @click="emit('back-to-main')">← 返回前台</button>
      <h2>图鉴管理（社区管理员）</h2>
      <span class="spacer" aria-hidden="true"></span>
    </header>

    <main class="admin-shell-body">
      <UnifiedReviewHall
        :is-logged-in="true"
        :is-admin-prop="true"
        :is-super-admin-prop="adminCapabilities.is_super_admin === true"
        @catalog-updated="emit('catalog-updated')"
      />
    </main>
  </div>
</template>

<style scoped>
.admin-shell {
  display: flex;
  flex-direction: column;
  height: 100dvh;
  max-width: 960px;
  margin: 0 auto;
  overflow: hidden;
  background: #f8fafc;
}

.admin-shell-bar {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 12px;
  background: #fff;
  border-bottom: 1px solid #e2e8f0;
}

.admin-shell-bar h2 {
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

.spacer {
  width: 64px;
}

.admin-shell-body {
  flex: 1;
  min-height: 0;
  overflow: hidden;
}
</style>
