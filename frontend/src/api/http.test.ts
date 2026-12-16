import { afterEach, expect, it, vi } from 'vitest'
import { expireSession, getAuthToken, getStoredAuthUser, setAuthToken, setStoredAuthUser } from '@/utils/auth'
import { httpPost } from './http'

afterEach(() => {
  localStorage.clear()
  vi.unstubAllGlobals()
})

it('expires only once and preserves the full return route without a late logout request', () => {
  const location = { pathname: '/practice/7', search: '?mode=edit', hash: '#step-3', replace: vi.fn() }
  const logout = vi.fn()
  vi.stubGlobal('fetch', logout)
  setAuthToken('current')
  setStoredAuthUser({ user_id: 7, username: 'fixture' })
  expireSession('Bearer current', location)
  expireSession('Bearer current', location)
  expect(location.replace).toHaveBeenCalledTimes(1)
  expect(location.replace).toHaveBeenCalledWith('/auth?redirect=' + encodeURIComponent('/practice/7?mode=edit#step-3'))
  expect(getAuthToken()).toBe('')
  expect(getStoredAuthUser()).toBeNull()
  expect(logout).not.toHaveBeenCalled()
})

it.each([40100, 40101])('does not sign out a fresh session for a delayed or unrelated failure (%i)', async code => {
  setAuthToken('first')
  const adapter = vi.fn(async (config: unknown) => {
    if (code === 40100) setAuthToken('second')
    throw { config, response: { status: 401, data: { code } } }
  })
  await expect(httpPost('/fixture', {}, { adapter })).rejects.toThrow('登录')
  expect(getAuthToken()).toBe(code === 40100 ? 'second' : 'first')
  expect(adapter).toHaveBeenCalledTimes(1)
})

it.each([
  ['ERR_NETWORK', '连接失败'],
  ['ECONNABORTED', '超时'],
  ['ERR_CANCELED', '取消'],
])('does not replay a mutation after %s', async (code, message) => {
  const adapter = vi.fn().mockRejectedValue({ code })
  await expect(httpPost('/fixture', {}, { adapter })).rejects.toThrow(message)
  expect(adapter).toHaveBeenCalledTimes(1)
})
