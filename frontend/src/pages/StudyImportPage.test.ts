import { flushPromises, shallowMount } from '@vue/test-utils'
import { expect, it, vi } from 'vitest'
import ElementPlus from 'element-plus'
import { httpGet } from '@/api/http'
import StudyImportPage from './StudyImportPage.vue'

vi.mock('pdfjs-dist', () => ({ GlobalWorkerOptions: {} }))
vi.mock('@/api/http', () => ({ httpGet: vi.fn(), httpPost: vi.fn() }))
vi.mock('vue-router', () => ({ useRouter: () => ({}) }))

it('keeps the last requested import, original collection and no previous answer', async () => {
  let finish!: (value: {url: string}) => void
  const slow = new Promise<{url: string}>(resolve => { finish = resolve })
  vi.mocked(httpGet).mockImplementation(async (path: string) => {
    if (path.endsWith('/files/2')) return slow
    if (path.endsWith('/documents')) return [{ id: 3, name: '原卷' }]
    if (path.includes('/files/')) return { url: path }
    return []
  })
  const wrapper = shallowMount(StudyImportPage, { global: { plugins: [ElementPlus] } })
  try {
    const vm = wrapper.vm as any
    const job = (id: number) => ({id, resource_id: id, result: {file_id: id, questions: [{question_core: String(id)}]}})
    vm.name = '另一套资料'
    vm.answerPage = 1
    vm.answerText = '旧答案'
    const first = vm.openJob(job(2))
    await vm.openJob(job(3))
    finish({url: 'old'})
    await first
    await flushPromises()
    expect(vm.activeJob.id).toBe(3)
    expect(vm.drafts[0]).toMatchObject({question_core: '3', collection_name: '原卷'})
    expect(vm.answerText).toBe('')
    expect(vm.answerPage).toBeUndefined()
  } finally { wrapper.unmount() }
})
