<script setup>
import { ref, reactive, computed, watch, onMounted, onBeforeUnmount, nextTick } from 'vue'
import { supabase, logErrorToCloud } from '../api/supabase'
import { ATTRIBUTE_PAIRS, createClothesEntryFormState, normalizeClothingTags } from '../utils/gameConstants'
import { buildClothingScoresFromForm } from '../utils/clothingScores'
import { createScopedDraftKey, readFreshDraft, removeDraft, writeDraft } from '../utils/draftStorage'
import ClothesEntryForm from './ClothesEntryForm.vue'



// 1. 接收父组件传递的缺失数组与套装池
// 使用 defineModel 可以让子组件过滤名字时，父组件的统计数据同步更新
const lastNotFoundNames = defineModel({ type: Array, required: true })
// 🌟 把它赋值给 props 变量
const props = defineProps({
  availableSuits: { type: Array, required: true },
  prefills: { type: Object, default: () => ({}) },
  isLoggedIn: { type: Boolean, default: false },
  userId: { type: String, default: '' }
})

// 2. 100% 移入原版本所需的独立表单状态
const displayNotFoundNames = computed(() => lastNotFoundNames.value.slice(0, 3))
const activeContribution = ref(null)
const isSubmittingContrib = ref(false)
const suitSearchText = ref('')
const submitHint = ref('')
const DRAFT_PREFIX = 'nikki.missingItemDraft.v2:'
const DRAFT_TTL_MS = 24 * 60 * 60 * 1000
const DRAFT_SAVE_DELAY_MS = 300
const SUBMIT_TIMEOUT_MS = 12000
const SLOW_REQUEST_HINT_MS = 5000
let draftSaveTimer = null
let isRestoringDraft = false

const createContributionFormState = (name = '') => {
  const prefill = props.prefills[name] || null
  return createClothesEntryFormState({
    name: prefill ? (prefill.name || '') : name,
    category: prefill?.category || '连衣裙',
    game_id: prefill?.game_id || ''
  })
}

const contribForm = reactive(createContributionFormState())

const getDraftKey = (name, userId = props.userId) => createScopedDraftKey(DRAFT_PREFIX, userId, name)

const readContributionDraft = (name, userId = props.userId) => {
  return readFreshDraft(localStorage, getDraftKey(name, userId), DRAFT_TTL_MS)
}

const saveContributionDraft = (name, userId = props.userId) => {
  if (!name) return
  writeDraft(localStorage, getDraftKey(name, userId), {
    form: JSON.parse(JSON.stringify(contribForm)),
    suitSearchText: suitSearchText.value
  })
}

const flushContributionDraft = (name = activeContribution.value, userId = props.userId) => {
  if (draftSaveTimer) {
    clearTimeout(draftSaveTimer)
    draftSaveTimer = null
  }
  if (name) saveContributionDraft(name, userId)
}

const scheduleContributionDraftSave = (name, userId = props.userId) => {
  if (isRestoringDraft) return
  if (draftSaveTimer) clearTimeout(draftSaveTimer)
  draftSaveTimer = setTimeout(() => {
    draftSaveTimer = null
    saveContributionDraft(name, userId)
  }, DRAFT_SAVE_DELAY_MS)
}

const clearContributionDraft = (name, userId = props.userId) => {
  if (!name) return
  removeDraft(localStorage, getDraftKey(name, userId))
}

const withTimeout = (promise, timeoutMs = SUBMIT_TIMEOUT_MS) => Promise.race([
  promise,
  new Promise((_, reject) => {
    setTimeout(() => reject(new Error('网络请求超时')), timeoutMs)
  })
])

const restoreContributionDraft = (name, userId = props.userId) => {
  isRestoringDraft = true
  submitHint.value = ''
  suitSearchText.value = ''
  Object.assign(contribForm, createContributionFormState(name || ''))
  const draft = readContributionDraft(name, userId)
  if (draft?.form) {
    Object.assign(contribForm, draft.form)
    suitSearchText.value = draft.suitSearchText || ''
    submitHint.value = '已恢复你在 24 小时内保存的补录草稿，请确认内容后再提交。'
  }
  nextTick(() => { isRestoringDraft = false })
}

watch(activeContribution, (newVal, oldVal) => {
  if (oldVal && lastNotFoundNames.value.includes(oldVal)) flushContributionDraft(oldVal)
  restoreContributionDraft(newVal)
})

watch(
  () => ({
    active: activeContribution.value,
    suitSearchText: suitSearchText.value,
    form: { ...contribForm }
  }),
  (draft) => {
    if (draft.active) scheduleContributionDraftSave(draft.active)
  },
  { deep: true }
)

watch(lastNotFoundNames, (names) => {
  if (activeContribution.value && !names.includes(activeContribution.value)) {
    if (draftSaveTimer) {
      clearTimeout(draftSaveTimer)
      draftSaveTimer = null
    }
    clearContributionDraft(activeContribution.value)
    activeContribution.value = null
  }
})

const handleBeforeUnload = () => flushContributionDraft()

onMounted(() => window.addEventListener('beforeunload', handleBeforeUnload))

onBeforeUnmount(() => {
  window.removeEventListener('beforeunload', handleBeforeUnload)
  flushContributionDraft()
})

// 🌟 新增：玩家点击“一键申请并应用”时的逻辑
const applyShadowSuit = (name) => {
  const cleanName = name.replace(/[《》]/g, '').trim();
  contribForm.suit_id = ''; // 故意留空，触发影子模式
  contribForm.suit_status = 'new';
  suitSearchText.value = `《${cleanName}》`;
}

// 🌟 新增：点击“去补录”前先校验登录态
const openContribution = (name) => {
  if (!props.isLoggedIn) {
    alert('请先登录后再提交图鉴补录。')
    return
  }
  activeContribution.value = name
}

// 🌟 替换：带【智能防重】与【自动自愈刷新】的最终提交逻辑
const submitContribution = async (name) => {
  if (!props.isLoggedIn) {
    return alert('请先登录后再提交图鉴补录。')
  }
  // ==========================================
  // 🛡️ 第一防线：前端格式拦截
  // ==========================================
  const hasPrefill = Boolean(props.prefills[name])
  const itemName = String(contribForm.name || (hasPrefill ? '' : name) || '').trim()
  const typedSuitName = suitSearchText.value.replace(/[《》]/g, '').trim();
  const missingFields = []

  if (!itemName) missingFields.push('服装名称')
  if (!String(contribForm.category || '').trim()) missingFields.push('分类部位')
  if (!contribForm.stars) missingFields.push('星级')
  if (
    !contribForm.suit_id
    && !typedSuitName
    && !['none', 'pending_review'].includes(contribForm.suit_status)
  ) {
    missingFields.push('套装状态')
  }
  ATTRIBUTE_PAIRS.forEach((pair, index) => {
    if (!contribForm[pair.key] || !contribForm[pair.gradeKey]) {
      missingFields.push(`第 ${index + 1} 组属性`)
    }
  })

  if (missingFields.length) {
    return alert(`⚠️ 提交被拦截：请先补全核心字段：${missingFields.join('、')}。\n特殊标签为选填，可不填写。`);
  }

  if (!contribForm.game_id || String(contribForm.game_id).trim() === '') {
    return alert('⚠️ 提交被拦截：短编号为必填项！\n请填写游戏内数字短编号。');
  }

  const gameIdStr = String(contribForm.game_id).trim();
  if (!/^\d+$/.test(gameIdStr)) {
    return alert('⚠️ 提交被拦截：短编号只允许填写数字。');
  }

  // ==========================================
  // 🛡️ 第二防线：套装名的模糊重复查询 (本地秒级计算)
  // ==========================================
  if (!contribForm.suit_id && typedSuitName) {
    const exactMatch = props.availableSuits.find(s => s.name === typedSuitName);
    if (exactMatch) return alert(`🛑 拦截：套装《${typedSuitName}》已存在！请直接在下拉列表中点击选择，无需新建。`);
    
    const cleanTyped = typedSuitName.replace(/[的之与和·\s]/g, '');
    if (cleanTyped.length >= 2) {
      const fuzzyMatches = props.availableSuits.filter(s => {
        if (!s.name) return false;
        const cleanExist = s.name.replace(/[的之与和·\s]/g, '');
        if (cleanExist === cleanTyped) return true; 
        if (cleanTyped.length >= 3 && cleanExist.length >= 3) {
          return cleanExist.includes(cleanTyped) || cleanTyped.includes(cleanExist);
        }
        return false;
      }).slice(0, 3);
      
      if (fuzzyMatches.length > 0) {
        const matchNames = fuzzyMatches.map(m => `《${m.name}》`).join('、');
        const isConfirmed = confirm(`🤔 疑似套装重复：\n\n您申请的新套装《${typedSuitName}》，数据库中找到了名字相似的：\n${matchNames}\n\n确认这是两套不同的衣服吗？\n点击【确定】继续提交，【取消】则中止。`);
        if (!isConfirmed) return; 
      }
    }
  }

  // 锁住按钮，开始转圈圈
  isSubmittingContrib.value = true;
  submitHint.value = '正在连接云端，请稍候...'
  const slowHintTimer = setTimeout(() => {
    if (isSubmittingContrib.value) {
      submitHint.value = '网络响应较慢，可能是页面连接休眠。草稿已自动保存，可稍等或刷新后重试。'
    }
  }, SLOW_REQUEST_HINT_MS)
  
  try {
    const executeSubmitRequest = async () => {
      // ==========================================
      // 🛡️ 第三防线：云端衣服编号精确查重
      // ==========================================
      const { data: existClothes } = await supabase
        .from('clothes')
        .select('name')
        .eq('category', contribForm.category)
        .eq('game_id', gameIdStr)
        .limit(1);

      if (existClothes && existClothes.length > 0) {
        return {
          blocked: true,
          message: `🛑 撞车拦截：\n分类【${contribForm.category}】的短编号【${gameIdStr}】已被占用！\n数据库中已有该服装：《${existClothes[0].name}》`
        }
      }

      // ==========================================
      // 🚀 第四防线：云端提交
      // ==========================================
      const { data: authData, error: authErr } = await supabase.auth.getUser();
      if (authErr || !authData?.user) {
        const sessionErr = new Error('登录状态已失效，请重新登录后再提交。');
        sessionErr.code = 'AUTH_SESSION_MISSING';
        throw sessionErr;
      }
      
      const calculatedScores = buildClothingScoresFromForm(contribForm.category, contribForm);

      // ... 准备 payload ... (保留原有的 payload 定义)
      // ... 前面生成 payload 的代码保持不变 ...
      const payload = {
        name: itemName,
        game_id: gameIdStr,
        category: contribForm.category,
        stars: Number(contribForm.stars),
        scores: calculatedScores,
        suit_id: contribForm.suit_id || null,
        temp_suit_name: contribForm.suit_id ? null : (typedSuitName || null),
        needs_suit_review: contribForm.suit_status === 'pending_review',
        tags: normalizeClothingTags(contribForm.tags) || null
      };

      const { error: submitErr } = await supabase.rpc('submit_clothing_contribution', {
        p_name: payload.name,
        p_game_id: payload.game_id,
        p_category: payload.category,
        p_stars: payload.stars,
        p_scores: payload.scores,
        p_suit_id: payload.suit_id,
        p_temp_suit_name: payload.temp_suit_name,
        p_tags: payload.tags,
        p_needs_suit_review: payload.needs_suit_review
      })

      if (submitErr) throw new Error(submitErr.message)
      return { success: true }
    };

    const result = await withTimeout(executeSubmitRequest());

    if (result?.blocked) {
      isSubmittingContrib.value = false;
      submitHint.value = '';
      return alert(result.message);
    }

    // ==========================================
    // 🌟 成功：先关掉转圈圈，再弹窗
    // ==========================================
    isSubmittingContrib.value = false; 
    submitHint.value = '';
    setTimeout(() => {
      alert(`🎉 提交成功！`);
      if (draftSaveTimer) {
        clearTimeout(draftSaveTimer)
        draftSaveTimer = null
      }
      clearContributionDraft(name);
      lastNotFoundNames.value = lastNotFoundNames.value.filter(n => n !== name);
      activeContribution.value = null;
    }, 50); // 延迟 50 毫秒，确保 Vue 已经把动画从屏幕上移除了

  } catch (err) {
    console.error('上传失败详情:', err);
    
    // ==========================================
    // 🌟 失败：强制先关掉转圈圈，防止卡死！
    // ==========================================
    isSubmittingContrib.value = false;
    submitHint.value = '';
    
    setTimeout(() => {
      const errMsg = String(err?.message || '');
      const isAuthError = err?.code === 'AUTH_SESSION_MISSING'
        || errMsg.includes('登录状态已失效')
        || errMsg.includes('Auth session missing');
      if (isAuthError) {
        alert('⚠️ 登录状态已失效，请重新登录后再提交。\n\n你填写的内容已自动保存在本地草稿中。');
      } else if (errMsg.includes('超时')) {
        const needRefresh = confirm('⚠️ 网络连接可能已休眠，提交没有完成。\n\n你填写的内容已自动保存在本地草稿中。建议刷新页面后重新提交。\n\n是否立即刷新？');
        if (needRefresh) {
          window.location.reload(); // 帮玩家一键刷新网页
        }
      } else {
        alert('❌ 提交失败: ' + (errMsg || '网络异常，请稍后重试'));
      }
    }, 50);

    if (typeof logErrorToCloud === 'function') {
      logErrorToCloud('submit_missing_item', err);
    }
  } finally {
    clearTimeout(slowHintTimer)
  }
}
</script>
<template>
  <div v-if="lastNotFoundNames.length > 0" class="space-y-2">
    <div class="flex items-center gap-1.5 px-1">
      <span class="text-rose-500">⚠️</span>
      <h4 class="font-black text-xs text-slate-700 m-0">图鉴缺失项（点右侧补录）</h4>
    </div>

    <div class="space-y-2">
      <div v-for="name in displayNotFoundNames" :key="name" class="bg-white border border-slate-200 rounded-xl px-3 py-2.5 shadow-sm">
        <div class="flex justify-between items-center gap-3">
          <span class="font-black text-sm text-slate-700 truncate">{{ name }}</span>
          <button
            type="button"
            class="btn btn-xs btn-secondary rounded-full shrink-0 font-black"
            @click="openContribution(name)"
          >
            去补录
          </button>
        </div>
      </div>

      <div v-if="lastNotFoundNames.length > 3" class="text-center py-1.5 text-xs font-bold text-slate-400 bg-slate-50 rounded-xl border border-dashed border-slate-200">
        还有 {{ lastNotFoundNames.length - 3 }} 件缺失项
      </div>
    </div>

    <!-- 全屏单屏两步补录抽屉（彻底避免在结果报告页内长滑动） -->
    <Teleport to="body">
      <div
        v-if="activeContribution"
        class="fixed inset-0 h-[100dvh] z-[1200] bg-white flex flex-col overflow-hidden"
      >
        <div class="px-4 py-3 border-b flex items-center justify-between shrink-0 bg-white">
          <button type="button" class="btn btn-xs btn-ghost font-bold text-slate-600" @click="activeContribution = null">← 返回</button>
          <h4 class="font-black text-sm text-slate-800 m-0 truncate max-w-[60%]">补录：{{ activeContribution }}</h4>
          <span class="w-12" aria-hidden="true"></span>
        </div>

        <div class="flex-1 min-h-0 p-3 overflow-hidden">
          <ClothesEntryForm
            :key="activeContribution"
            :form="contribForm"
            v-model:suitSearchText="suitSearchText"
            :availableSuits="props.availableSuits"
            :isSubmitting="isSubmittingContrib"
            :stepMode="true"
            :showRuleNote="false"
            submitText="🚀 提交补录申请"
            submitLoadingText="提交中..."
            suitNotFoundText="申请新套装"
            :showGameIdWarning="true"
            @submit="submitContribution(activeContribution)"
            @create-suit="applyShadowSuit"
          >
            <template #admin-tips>
              <div v-if="submitHint" class="submit-hint">
                {{ submitHint }}
              </div>
            </template>
          </ClothesEntryForm>
        </div>
      </div>
    </Teleport>
  </div>
</template>
<style scoped>
/* =========================================
   1. 滚动条与基础动画 (基础框架)
   ========================================= */
.custom-scroll::-webkit-scrollbar {
  width: 5px;
}

.custom-scroll::-webkit-scrollbar-thumb {
  background: #e2e8f0;
  border-radius: 10px;
}

.custom-scroll::-webkit-scrollbar-track {
  background: transparent;
}

@keyframes fadeIn {
  from {
    opacity: 0;
    transform: translateY(10px);
  }

  to {
    opacity: 1;
    transform: translateY(0);
  }
}

.slide-enter-active,
.slide-leave-active {
  transition: opacity 0.2s ease-out, transform 0.2s ease-out;
}

.slide-enter-from,
.slide-leave-to {
  opacity: 0;
  transform: translateY(-10px);
}

/* =========================================
   2. 沉浸式表单样式 (个性化整合)
   ========================================= */
.mini-form-body {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.form-row {
  display: grid;
  gap: 12px;
}

.form-group {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.form-group label {
  font-size: 12px;
  font-weight: 800;
  color: #64748b;
  padding-left: 2px;
}

/* 极简风输入框 */
.custom-input {
  width: 100%;
  border: 2px solid #f1f5f9;
  border-radius: 12px;
  padding: 8px 12px;
  font-size: 14px;
  font-weight: 800;
  color: #334155;
  transition: all 0.2s;
  outline: none;
  background: #fff;
}

.custom-input:focus {
  border-color: #f472b6;
  box-shadow: 0 0 0 3px rgba(244, 114, 182, 0.1);
}

.custom-input::placeholder {
  color: #cbd5e1;
  font-weight: 600;
}

/* 搜索下拉框体系 */
.searchable-select {
  position: relative;
}

.search-input {
  width: 100%;
  border: 2px solid #f1f5f9;
  border-radius: 12px;
  padding: 8px 12px;
  font-size: 14px;
  font-weight: 800;
  color: #334155;
  outline: none;
  transition: all 0.2s;
  background: #f8fafc;
}

.search-input:focus {
  border-color: #f472b6;
  background: #fff;
}

.select-dropdown {
  position: absolute;
  z-index: 50;
  top: 100%;
  left: 0;
  right: 0;
  margin-top: 6px;
  background: white;
  border: 1px solid #f1f5f9;
  border-radius: 12px;
  box-shadow: 0 10px 25px rgba(0, 0, 0, 0.05);
  max-height: 200px;
  overflow-y: auto;
  padding: 6px;
}

.option {
  padding: 8px 12px;
  font-size: 13px;
  font-weight: 800;
  color: #475569;
  border-radius: 8px;
  cursor: pointer;
  transition: background 0.2s;
}

.option:hover {
  background: #fdf2f8;
  color: #db2777;
}

.empty-option {
  color: #94a3b8;
  text-align: center;
  pointer-events: none;
}

/* 个性化按钮 */
.btn-action-outline {
  border: 2px solid #e2e8f0;
  background: transparent;
  color: #64748b;
  font-weight: 800;
  font-size: 13px;
  border-radius: 12px;
  cursor: pointer;
  transition: all 0.2s;
}

.btn-action-outline:hover {
  border-color: #f472b6;
  color: #f472b6;
  background: #fdf2f8;
}

.btn-submit-contrib {
  background: linear-gradient(135deg, #a855f7, #ec4899);
  color: white;
  border: none;
  font-size: 15px;
  font-weight: 900;
  padding: 12px;
  border-radius: 14px;
  cursor: pointer;
  transition: all 0.2s;
  box-shadow: 0 4px 15px rgba(236, 72, 153, 0.25);
  margin-top: 10px;
}

.btn-submit-contrib:hover:not(:disabled) {
  transform: translateY(-2px);
  box-shadow: 0 6px 20px rgba(236, 72, 153, 0.35);
}

.btn-submit-contrib:disabled {
  opacity: 0.7;
  cursor: not-allowed;
  background: #cbd5e1;
  box-shadow: none;
}

.submit-hint {
  background: #fff7ed;
  border: 1.5px solid #fed7aa;
  color: #c2410c;
  border-radius: 12px;
  padding: 10px 12px;
  font-size: 12px;
  font-weight: 800;
  line-height: 1.5;
}

</style>
