import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { createPinia } from 'pinia'
import { afterEach, expect, it, vi } from 'vitest'
import { httpPost } from '@/api/http'
import { useDraftStore } from '@/stores/draft.store'
import QuestionCreatePage from './QuestionCreatePage.vue'

const push = vi.hoisted(() => vi.fn())
vi.mock('vue-router', () => ({ useRouter: () => ({ push }) }))
vi.mock('@/api/http', () => ({ httpPost: vi.fn() }))
vi.mock('@/stores/tag.store', () => ({ useTagStore: () => ({ fetchTags: vi.fn() }) }))
enableAutoUnmount(afterEach)
afterEach(() => vi.resetAllMocks())

it('solves independently, permits cancellation and only analyzes after explicit acceptance', async () => {
  const pinia = createPinia()
  const draft = useDraftStore(pinia).ensureDraft()
  draft.question_json = {
    question_core: '1+1 等于几？', question_type: 'single', options: ['2', '3'],
    standard_solution: '', wrong_solution: 'B',
  }
  const selection = { provider_name: 'example', model_name: 'chosen' }
  const answer = { reference_answer: 'A', standard_solution: '一加一等于二。' }
  vi.mocked(httpPost).mockResolvedValueOnce({ ...answer }).mockResolvedValueOnce({ ...answer })
    .mockResolvedValueOnce({ semantic_summary: '加法' })
  const page = mount(QuestionCreatePage, {
    global: {
      plugins: [pinia, ElementPlus],
      stubs: {
        ElDialog: { props: ['modelValue'], template: '<section v-if="modelValue"><slot/><slot name="footer"/></section>' },
        QuestionForm: true, UploadPanel: true, AIModelSelector: true,
      },
    },
  })
  async function click(label: string) {
    await page.findAll('button').find(b => b.text() === label)!.trigger('click')
    await flushPromises()
  }

  await click('AI 辅助分析')
  page.getComponent({ name: 'AIModelSelector' }).vm.$emit('change', selection)
  await flushPromises()
  await click('先让 AI 解题')
  expect(httpPost).toHaveBeenCalledTimes(1)
  expect(httpPost).toHaveBeenLastCalledWith('/api/v1/ai/solve-question', {
    ...selection, question_core: draft.question_json.question_core, subject: draft.subject,
    options: ['2', '3'], question_type: 'single', reference_answer: '',
  }, expect.anything())
  await click('取消')
  expect(draft.status).toBe('draft')
  expect(draft.question_json.standard_solution).toBe('')
  expect(push).not.toHaveBeenCalled()
  await click('先让 AI 解题')
  expect(httpPost).toHaveBeenCalledTimes(2)
  await click('确认并分析')
  expect(httpPost).toHaveBeenCalledTimes(3)
  expect(httpPost).toHaveBeenLastCalledWith('/api/v1/ai/analyze-wrong-question', expect.objectContaining({
    ...selection, question_json: expect.objectContaining({ standard_solution: 'A\n\n一加一等于二。', wrong_solution: 'B' }),
  }), expect.anything())
  expect(push).toHaveBeenCalledWith('/questions/ai-review')
})
