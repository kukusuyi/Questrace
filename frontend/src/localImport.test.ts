import { afterEach, expect, it, vi } from 'vitest'
import { flushPromises, mount } from '@vue/test-utils'
import { httpGet, httpPost } from '@/api/http'
import { checkLocalImport, confirmLocalImport, localOffer } from '@/localImport'
import { importing, isRelay, progress, refreshSync, syncState } from '@/relay'
import SyncProgress from '@/components/SyncProgress.vue'

vi.mock('@/api/http', () => ({ httpGet: vi.fn(), httpPost: vi.fn() }))
const { confirm, prompt } = vi.hoisted(() => ({confirm: vi.fn(), prompt: vi.fn()}))
vi.mock('element-plus', () => ({
  ElMessageBox: { confirm, prompt },
  ElMessage: { success: vi.fn(), error: vi.fn(), warning: vi.fn() }
}))

const local = { offer: 'switch-1', source: '本地用户', target: '云端用户', questions: 3, other: 1 }
afterEach(() => {
  localStorage.clear()
  localOffer.value = undefined
  isRelay.value = false
  syncState.value = undefined
  vi.resetAllMocks()
})

it('does not prompt without a local dataset and never imports without confirmation', async () => {
  vi.mocked(httpGet).mockResolvedValueOnce({}).mockResolvedValue({ local })
  await checkLocalImport()
  expect(confirm).not.toHaveBeenCalled()
  confirm.mockRejectedValueOnce('cancel')
  await checkLocalImport()
  await checkLocalImport()
  expect(confirm).toHaveBeenCalledTimes(1)
  expect(httpPost).not.toHaveBeenCalled()
  expect(localOffer.value).toEqual(local)
  confirm.mockResolvedValueOnce('confirm')
  vi.mocked(httpPost).mockResolvedValueOnce({ skipped: 0 })
  await confirmLocalImport()
  expect(httpPost).toHaveBeenCalledWith('/api/v1/desktop/mode',
    { mode: 'import', offer: 'switch-1', confirm: true }, { timeout: 0 })
  expect(localOffer.value).toBeUndefined()
})

it('shows the import phase immediately, blocks duplicate submissions and allows retry after failure', async () => {
  localOffer.value = local
  confirm.mockResolvedValue('confirm')
  let reject!: (reason: Error) => void
  vi.mocked(httpPost).mockReturnValue(new Promise((_, fail) => { reject = fail }))
  const task = confirmLocalImport()
  await flushPromises()
  expect(progress.value.phase).toBe('import')
  await confirmLocalImport()
  expect(httpPost).toHaveBeenCalledOnce()
  reject(new Error('无法导入'))
  await task
  expect(importing.value).toBe(false)
  expect(localOffer.value).toEqual(local)
})

it('shows manual sync, actual counts, retry and idle without an artificial percentage', async () => {
  isRelay.value = true
  vi.mocked(httpPost).mockResolvedValue({ progress: { phase: 'pull', done: 12, total: 0 } })
  await refreshSync(true)
  const wrapper = mount(SyncProgress, { props: { value: progress.value } })
  expect(wrapper.get('[role="progressbar"]').attributes('aria-valuenow')).toBeUndefined()
  expect(wrapper.text()).toContain('12 条')
  await wrapper.setProps({ value: { phase: 'push', done: 15, total: 60 } })
  expect(wrapper.text()).toContain('15 / 60')
  expect(wrapper.get('.track span').attributes('style')).toContain('25%')
  await wrapper.setProps({ value: { phase: 'retry' } })
  expect(wrapper.text()).toContain('重试')
  expect(wrapper.find('[role="progressbar"]').exists()).toBe(false)
  await wrapper.setProps({ value: { phase: 'idle' } })
  expect(wrapper.text()).toBe('')
})

it('requires separate consent after verifying a pre-existing relay installation', async () => {
  vi.mocked(httpGet).mockResolvedValue({verify_local: true})
  prompt.mockResolvedValueOnce({ value: 'test-local' })
  vi.mocked(httpPost).mockResolvedValueOnce(local)
  confirm.mockRejectedValueOnce('cancel')
  await checkLocalImport()
  expect(httpPost).toHaveBeenCalledExactlyOnceWith('/api/v1/desktop/mode', { mode: 'verify-local', password: 'test-local' })
  expect(confirm).toHaveBeenCalledOnce()
  expect(localOffer.value).toEqual(local)
})
