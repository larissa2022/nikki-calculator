import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import {
  assertAnonKeyOnly,
  assertExpectedSha256,
  assertStrictSupabaseUrl,
  keyLooksLikeSecretOrServiceRole,
} from '../scripts/lib/seal100x-security.mjs'

test('seal100x 安全校验拒绝 sb_secret_ 与 service_role 密钥', () => {
  assert.equal(keyLooksLikeSecretOrServiceRole('sb_secret_fake_demo_key'), true)
  assert.equal(keyLooksLikeSecretOrServiceRole('SB_SECRET_UPPER_DEMO'), true)
  assert.throws(() => assertAnonKeyOnly('sb_secret_fake_demo_key'), /secret or service_role/i)

  const fakeJwtPayload = Buffer.from(JSON.stringify({ role: 'service_role' })).toString('base64url')
  const fakeServiceJwt = `eyJhbGciOiJIUzI1NiJ9.${fakeJwtPayload}.sig`
  assert.throws(() => assertAnonKeyOnly(fakeServiceJwt), /secret or service_role/i)

  const fakeAnonPayload = Buffer.from(JSON.stringify({ role: 'anon' })).toString('base64url')
  const fakeAnonJwt = `eyJhbGciOiJIUzI1NiJ9.${fakeAnonPayload}.sig`
  assert.doesNotThrow(() => assertAnonKeyOnly(fakeAnonJwt))
  assert.doesNotThrow(() => assertAnonKeyOnly('sb_publishable_demo_key'))
})

test('seal100x URL 校验强制 https 与精确 supabase 主机名', () => {
  assert.equal(
    assertStrictSupabaseUrl('https://tfwejruvdahonacyldrg.supabase.co', 'tfwejruvdahonacyldrg'),
    'https://tfwejruvdahonacyldrg.supabase.co'
  )
  assert.throws(
    () => assertStrictSupabaseUrl('http://tfwejruvdahonacyldrg.supabase.co', 'tfwejruvdahonacyldrg'),
    /https:/
  )
  assert.throws(
    () => assertStrictSupabaseUrl('https://evil.example/?ref=tfwejruvdahonacyldrg', 'tfwejruvdahonacyldrg'),
    /query or hash|host/i
  )
  assert.throws(
    () => assertStrictSupabaseUrl('https://tfwejruvdahonacyldrg.supabase.co.evil.test', 'tfwejruvdahonacyldrg'),
    /must exactly match/i
  )
})

test('seal100x 上游哈希校验要求显式 64 位 SHA-256 且匹配', () => {
  const validHash = 'a'.repeat(64)
  assert.throws(() => assertExpectedSha256('', validHash), /--upstream-sha256/)
  assert.throws(() => assertExpectedSha256('not-a-hash', validHash), /--upstream-sha256/)
  assert.throws(() => assertExpectedSha256('b'.repeat(64), validHash), /mismatch/i)
  assert.doesNotThrow(() => assertExpectedSha256(validHash.toUpperCase(), validHash))
})

test('seal100x 审计脚本不再使用 node:vm 直接执行远程代码', () => {
  const source = readFileSync(resolve('scripts/audit/seal100x-clothes-diff.mjs'), 'utf8')
  assert.equal(source.includes("from 'node:vm'"), false)
  assert.equal(source.includes('vm.runInContext'), false)
  assert.equal(source.includes('--permission'), true)
})
