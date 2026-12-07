export const UNIFIED_REVIEW_TIMEOUT_MS = 15000

export const TARGET_TYPE_LABELS = Object.freeze({
  clothes_new: '新部件',
  clothes_complete: '补空白',
  suit_new: '新套装',
  correction: '纠错'
})

export const ACTION_LABELS = Object.freeze({
  approve: '通过',
  reject: '退回',
  permanent_block: '永久拉黑',
  revert: '撤销还原'
})

const createTimeoutError = () => {
  const error = new Error('请求等待时间过长，请刷新页面确认最新状态。')
  error.code = 'UNIFIED_REVIEW_TIMEOUT'
  error.isTimeout = true
  return error
}

const callRpc = async (client, name, params = {}, { timeoutMs = UNIFIED_REVIEW_TIMEOUT_MS } = {}) => {
  if (!client) throw new Error('缺少数据库服务连接')

  let timeoutId
  try {
    const request = client.rpc(name, params)
    const timeout = new Promise((_, reject) => {
      timeoutId = setTimeout(() => reject(createTimeoutError()), timeoutMs)
    })
    const { data, error } = await Promise.race([request, timeout])
    if (error) throw error
    return data
  } finally {
    clearTimeout(timeoutId)
  }
}

export const normalizeUnifiedReviewItem = row => ({
  targetType: String(row?.target_type || ''),
  targetKey: String(row?.target_key || ''),
  typeLabel: TARGET_TYPE_LABELS[row?.target_type] || '待核对',
  title: String(row?.title || '未命名条目'),
  subtitle: String(row?.subtitle || ''),
  payload: row?.payload && typeof row.payload === 'object' ? row.payload : {},
  diff: row?.diff && typeof row.diff === 'object' ? row.diff : null,
  evidenceImagePath: row?.evidence_image_path ? String(row.evidence_image_path) : '',
  submitterCount: Number(row?.submitter_count || 0),
  confirmCount: Number(row?.confirm_count || 0),
  requiredConfirmCount: Number(row?.required_confirm_count || 3),
  flagCount: Number(row?.flag_count || 0),
  requiredFlagCount: Number(row?.required_flag_count || 3),
  myVerdict: row?.my_verdict ? String(row.my_verdict) : null,
  pendingBlock: row?.pending_block && typeof row.pending_block === 'object'
    ? {
        blockId: String(row.pending_block.block_id || ''),
        reason: String(row.pending_block.reason || ''),
        signatureCount: Number(row.pending_block.signature_count || 0),
        iSigned: row.pending_block.i_signed === true
      }
    : null,
  createdAt: row?.created_at || null
})

export const normalizeAdminDecisionItem = row => ({
  actionId: String(row?.action_id || ''),
  targetType: String(row?.target_type || ''),
  typeLabel: TARGET_TYPE_LABELS[row?.target_type] || '审核',
  targetKey: String(row?.target_key || ''),
  targetTitle: String(row?.target_title || '未命名条目'),
  action: String(row?.action || ''),
  actionLabel: ACTION_LABELS[row?.action] || '处理',
  actorRole: String(row?.actor_role || ''),
  actorName: String(row?.actor_name || '未知'),
  isMine: row?.is_mine === true,
  reason: String(row?.reason || ''),
  revertedByActionId: row?.reverted_by_action_id ? String(row.reverted_by_action_id) : null,
  revertsActionId: row?.reverts_action_id ? String(row.reverts_action_id) : null,
  canRevert: row?.can_revert === true,
  createdAt: row?.created_at || null
})

export const normalizeCurrentAdminItem = row => ({
  termId: String(row?.term_id || ''),
  userId: String(row?.user_id || ''),
  displayName: String(row?.display_name || '管理员'),
  source: String(row?.source || 'monthly'),
  startsAt: row?.starts_at || null,
  scheduledEndAt: row?.scheduled_end_at || null,
  isSelf: row?.is_self === true,
  removalVoteCount: Number(row?.removal_vote_count || 0),
  requiredRemovalVotes: Number(row?.required_removal_votes || 3),
  iVotedRemove: row?.i_voted_remove === true
})

export const fetchUnifiedReviewQueue = async (filter = 'all', client) => {
  const data = await callRpc(client, 'list_unified_review_queue', { p_filter: filter })
  const items = Array.isArray(data?.items)
    ? data.items.map(normalizeUnifiedReviewItem).filter(item => item.targetKey)
    : []
  return {
    isAdmin: data?.is_admin === true,
    isSuperAdmin: data?.is_super_admin === true,
    items
  }
}

export const castReviewCheck = (
  { targetType, targetKey, verdict, reason = null },
  client
) => callRpc(client, 'cast_review_check', {
  p_target_type: targetType,
  p_target_key: targetKey,
  p_verdict: verdict,
  p_reason: reason || null
})

export const submitAdminReviewAction = (
  { targetType, targetKey, action, reason = null },
  client
) => callRpc(client, 'admin_review_action', {
  p_target_type: targetType,
  p_target_key: targetKey,
  p_action: action,
  p_reason: reason || null
})

export const submitAdminPermanentBlock = (
  { targetType, targetKey, reason = null },
  client
) => callRpc(client, 'admin_permanent_block', {
  p_target_type: targetType,
  p_target_key: targetKey,
  p_reason: reason || null
})

export const fetchRecentAdminDecisions = async (limit = 30, client) => {
  const data = await callRpc(client, 'list_recent_admin_decisions', { p_limit: limit })
  return (Array.isArray(data) ? data : [])
    .map(normalizeAdminDecisionItem)
    .filter(item => item.actionId)
}

export const revertAdminReviewDecision = (
  { actionId, reason },
  client
) => callRpc(client, 'revert_admin_review_decision', {
  p_action_id: actionId,
  p_reason: reason
})

export const fetchCurrentAdmins = async (client) => {
  const data = await callRpc(client, 'list_current_admins', {})
  return (Array.isArray(data) ? data : [])
    .map(normalizeCurrentAdminItem)
    .filter(item => item.termId)
}

export const voteRemoveAdmin = (
  { termId, reason },
  client
) => callRpc(client, 'vote_remove_admin', {
  p_term_id: termId,
  p_reason: reason
})

export const submitSuitContribution = (name, client) => callRpc(
  client,
  'submit_suit_contribution',
  { p_name: String(name || '').trim() }
)
