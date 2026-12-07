import assert from 'node:assert/strict'
import test from 'node:test'

import {
  castReviewCheck,
  fetchCurrentAdmins,
  fetchRecentAdminDecisions,
  fetchUnifiedReviewQueue,
  revertAdminReviewDecision,
  submitAdminPermanentBlock,
  submitAdminReviewAction,
  submitSuitContribution,
  voteRemoveAdmin
} from '../src/api/unifiedReviewService.js'
import { submitCorrectionRequest } from '../src/api/correctionService.js'

const createMockClient = responses => {
  const calls = []
  return {
    calls,
    rpc(name, params = {}) {
      calls.push({ name, params })
      const next = responses[name]
      return Promise.resolve(next || { data: null, error: null })
    }
  }
}

test('统一待核对大厅队列规范化并保留双签进度与差异字段', async () => {
  const client = createMockClient({
    list_unified_review_queue: {
      data: {
        is_admin: true,
        is_super_admin: false,
        items: [{
          target_type: 'correction',
          target_key: 'correction:req-1',
          title: '星光长裙',
          subtitle: '纠错 · stars · 连衣裙',
          payload: { clothes_id: 'c-1', field_key: 'stars', reason: '游戏内是5星' },
          diff: { field_key: 'stars', old_value: '4', new_value: '5' },
          evidence_image_path: null,
          submitter_count: 1,
          confirm_count: 2,
          required_confirm_count: 3,
          flag_count: 1,
          required_flag_count: 3,
          my_verdict: null,
          pending_block: {
            block_id: 'blk-1',
            reason: '恶意重复',
            signature_count: 1,
            i_signed: false
          },
          created_at: '2026-12-07T12:00:00Z'
        }]
      },
      error: null
    }
  })

  const res = await fetchUnifiedReviewQueue('fix', client)
  assert.equal(res.isAdmin, true)
  assert.equal(res.isSuperAdmin, false)
  assert.equal(res.items.length, 1)
  assert.equal(res.items[0].typeLabel, '纠错')
  assert.equal(res.items[0].confirmCount, 2)
  assert.equal(res.items[0].pendingBlock.signatureCount, 1)
  assert.deepEqual(client.calls[0], {
    name: 'list_unified_review_queue',
    params: { p_filter: 'fix' }
  })
})

test('核对、管理员单审、双签拉黑、管事撤销与管人罢免均调用固定受控 RPC', async () => {
  const client = createMockClient({
    cast_review_check: { data: { status: 'approved', auto_resolved: true }, error: null },
    admin_review_action: { data: { status: 'approved', action_id: 'act-1' }, error: null },
    admin_permanent_block: { data: { status: 'awaiting_cosign', signature_count: 1 }, error: null },
    list_recent_admin_decisions: {
      data: [{
        action_id: 'act-1',
        target_type: 'clothes_new',
        target_key: 'clothes_pending:10',
        target_title: '测试长裙',
        action: 'approve',
        actor_role: 'admin',
        actor_name: '管理员甲',
        is_mine: false,
        reason: '核对通过',
        can_revert: true,
        created_at: '2026-12-07T12:10:00Z'
      }],
      error: null
    },
    revert_admin_review_decision: { data: { status: 'reverted' }, error: null },
    list_current_admins: {
      data: [{
        term_id: 'term-1',
        user_id: 'u-1',
        display_name: '管理员甲',
        source: 'monthly',
        is_self: false,
        removal_vote_count: 2,
        required_removal_votes: 3,
        i_voted_remove: false
      }],
      error: null
    },
    vote_remove_admin: { data: { status: 'revoked', vote_count: 3 }, error: null },
    submit_suit_contribution: { data: { auto_approved: false, confirmed_count: 1 }, error: null }
  })

  await castReviewCheck({ targetType: 'clothes_new', targetKey: 'clothes_pending:10', verdict: 'confirm' }, client)
  await submitAdminReviewAction({ targetType: 'clothes_new', targetKey: 'clothes_pending:10', action: 'approve' }, client)
  await submitAdminPermanentBlock({ targetType: 'suit_new', targetKey: 'suit:测试', reason: '灌水' }, client)
  const logs = await fetchRecentAdminDecisions(20, client)
  assert.equal(logs[0].canRevert, true)
  assert.equal(logs[0].actionLabel, '通过')
  await revertAdminReviewDecision({ actionId: 'act-1', reason: '误通过' }, client)
  const admins = await fetchCurrentAdmins(client)
  assert.equal(admins[0].removalVoteCount, 2)
  await voteRemoveAdmin({ termId: 'term-1', reason: '多次乱审' }, client)
  await submitSuitContribution('  仲夏星辰  ', client)

  assert.deepEqual(client.calls.map(c => c.name), [
    'cast_review_check',
    'admin_review_action',
    'admin_permanent_block',
    'list_recent_admin_decisions',
    'revert_admin_review_decision',
    'list_current_admins',
    'vote_remove_admin',
    'submit_suit_contribution'
  ])
  assert.deepEqual(client.calls.at(-1).params, { p_name: '仲夏星辰' })
})

test('图鉴报错允许不上传截图直接提交 (evidenceImagePath 为 null)', async () => {
  const client = createMockClient({
    submit_correction_request_with_evidence: {
      data: { request_id: 'req-no-img', status: 'pending', evidence_image_path: null },
      error: null
    }
  })

  await submitCorrectionRequest(client, {
    clothesId: 'c-1',
    fieldKey: 'name',
    proposedValue: '正确名称'
  })

  assert.deepEqual(client.calls[0], {
    name: 'submit_correction_request_with_evidence',
    params: {
      p_clothes_id: 'c-1',
      p_proposed_patch: { name: '正确名称' },
      p_evidence_image_path: null
    }
  })
})
