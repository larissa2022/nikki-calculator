// scripts/lib/seal100x-security.mjs
// 公共安全校验模块：用于 seal100x 只读审计与开发抽样工具，防呆拦截高权限密钥与非法 URL。

export const SHA256_HEX_RE = /^[a-f0-9]{64}$/i

export const keyLooksLikeSecretOrServiceRole = (value) => {
  const raw = String(value || '').trim()
  if (!raw) return false
  const lower = raw.toLowerCase()
  if (lower.startsWith('sb_secret_')) return true
  if (lower.includes('service_role')) return true

  const parts = raw.split('.')
  if (parts.length < 2) return false
  try {
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'))
    return payload?.role === 'service_role'
  } catch {
    return false
  }
}

export const assertStrictSupabaseUrl = (rawUrl, expectedProjectRef, label = 'Supabase') => {
  const value = String(rawUrl || '').trim()
  if (!value) {
    throw new Error(`Missing ${label} URL`)
  }

  let parsed
  try {
    parsed = new URL(value)
  } catch {
    throw new Error(`${label} URL is not a valid URL`)
  }

  if (parsed.protocol !== 'https:') {
    throw new Error(`${label} URL must use https:`)
  }
  if (parsed.username || parsed.password) {
    throw new Error(`${label} URL must not contain embedded credentials`)
  }
  if (parsed.pathname !== '/' && parsed.pathname !== '') {
    throw new Error(`${label} URL must not contain a path`)
  }
  if (parsed.search || parsed.hash) {
    throw new Error(`${label} URL must not contain query or hash parameters`)
  }

  const expectedHost = `${expectedProjectRef}.supabase.co`
  if (parsed.hostname.toLowerCase() !== expectedHost.toLowerCase()) {
    throw new Error(`${label} URL host must exactly match ${expectedHost}`)
  }

  return parsed.origin
}

export const assertAnonKeyOnly = (key) => {
  const raw = String(key || '').trim()
  if (!raw) {
    throw new Error('Missing Supabase anon key')
  }
  if (keyLooksLikeSecretOrServiceRole(raw)) {
    throw new Error('Refusing to run with a secret or service_role key')
  }
}

export const assertExpectedSha256 = (expectedSha256, actualSha256, sourceLabel = 'upstream payload') => {
  const normalizedExpected = String(expectedSha256 || '').trim().toLowerCase()
  if (!SHA256_HEX_RE.test(normalizedExpected)) {
    throw new Error(`Missing or invalid --upstream-sha256 (64-char hex required) before parsing ${sourceLabel}`)
  }
  const normalizedActual = String(actualSha256 || '').trim().toLowerCase()
  if (normalizedExpected !== normalizedActual) {
    throw new Error(`${sourceLabel} SHA-256 mismatch: expected ${normalizedExpected}, got ${normalizedActual}`)
  }
}
