import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { reactive } from 'vue'
import { afterEach, expect, it, vi } from 'vitest'
import { httpPost } from '@/api/http'
import { emptyQuestion } from '@/api/study.api'
import { createEmptyDraft } from '@/stores/draft.store'
import AISolution from './index.vue'

vi.mock('@/api/http', () => ({ httpPost: vi.fn() }))
enableAutoUnmount(afterEach)
afterEach(() => vi.resetAllMocks())

const proposed = { reference_answer: 'A', standard_solution: '计算得 $2$，选 A。' }
function makeQuestion() {
  return reactive({
    ...emptyQuestion(), id: 19, revision: 3, subject: '数学',
    question_core: '求 $1+1$', question_type: 'single', options: ['2', '3'],
  })
}
function mountSolution(question: ReturnType<typeof makeQuestion> | ReturnType<typeof createEmptyDraft>, persist = false, forAnalysis = false) {
  const page = mount(AISolution, {
    props: { question, persist, forAnalysis },
    global: {
      plugins: [ElementPlus],
      stubs: { ElDialog: { template: '<section><slot/><slot name="footer"/></section>' } },
    },
  })
  async function click(label: string) {
    await page.findAll('button').find(b => b.text() === label)!.trigger('click')
    await flushPromises()
  }
  return { page, click }
}

it('keeps suggestions separate until confirmation and applies the edited steps to a draft', async () => {
  const q = makeQuestion()
  const initial = JSON.stringify(q)
  vi.mocked(httpPost).mockResolvedValue({ ...proposed, answer_confirmed: true })
  const { page, click } = mountSolution(q)
  await click('AI 解题')
  expect(httpPost).toHaveBeenCalledWith('/api/v1/ai/solve-question', {
    question_core: q.question_core, question_type: 'single', options: q.options, subject: '数学', reference_answer: '',
  }, expect.objectContaining({ signal: expect.any(AbortSignal) }))
  expect(JSON.stringify(q)).toBe(initial)
  await click('取消')
  expect(JSON.stringify(q)).toBe(initial)
  await click('AI 解题')
  await page.get('[aria-label="解题步骤"] button[aria-expanded]').trigger('click')
  await page.get('textarea').setValue('核对后的步骤')
  await click('确认采用')
  expect(q).toMatchObject({
    reference_answer: 'A', answer_source: 'ai', answer_confirmed: true, standard_solution: '核对后的步骤',
  })
  expect(page.text()).not.toContain('AI 解题')
  expect(httpPost).toHaveBeenCalledTimes(2)
})

it('shows differences, preserves the existing reference and retries saving without a new model call', async () => {
  const q = makeQuestion()
  q.reference_answer = 'B'
  q.answer_source = 'imported'
  const saved = { ...q, revision: 4, standard_solution: '修正后选 B', answer_confirmed: true }
  vi.mocked(httpPost).mockResolvedValueOnce({ ...proposed })
    .mockRejectedValueOnce(new Error('保存失败')).mockResolvedValueOnce(saved)
  const { page, click } = mountSolution(q, true)
  await click('AI 解题')
  expect(page.text()).toContain('保留原参考答案')
  expect(httpPost).toHaveBeenCalledTimes(1)
  await click('编辑源码')
  await page.get('textarea').setValue(saved.standard_solution)
  await click('确认并保存')
  expect(httpPost).toHaveBeenLastCalledWith('/api/v1/study/questions/19/confirm-solution', {
    revision: 3, reference_answer: 'B', standard_solution: saved.standard_solution,
  })
  expect(page.emitted('saved')).toBeUndefined()
  expect(page.text()).toContain('保存失败')
  expect(q.standard_solution).toBe('')
  await click('确认并保存')
  expect(page.emitted('saved')).toEqual([[saved]])
  expect(httpPost).toHaveBeenCalledTimes(3)
})

it('discards an in-flight response after a change to the question', async () => {
  let resolve!: (v: typeof proposed) => void
  vi.mocked(httpPost).mockReturnValueOnce(new Promise(r => { resolve = r }))
  const q = makeQuestion()
  const { page, click } = mountSolution(q)
  await click('AI 解题')
  q.options.reverse()
  resolve(proposed)
  await flushPromises()
  expect(page.text()).not.toContain('确认采用')
  expect(q.standard_solution).toBe('')
  expect(q.answer_confirmed).toBe(false)
})

it('does not populate the legacy solution or send the student mistake before the user accepts', async () => {
  const draft = reactive(createEmptyDraft())
  draft.question_json.question_core = '1+1 等于几？'
  draft.question_json.wrong_solution = '不应发送的学生答案'
  const { click } = mountSolution(draft)
  vi.mocked(httpPost).mockResolvedValueOnce({ reference_answer: '2', standard_solution: '合并两个 1。' })
  await click('AI 解题')
  expect(JSON.stringify(vi.mocked(httpPost).mock.calls[0][1])).not.toContain('不应发送的学生答案')
  expect(draft.question_json.standard_solution).toBe('')
  await click('确认采用')
  expect(draft.question_json.standard_solution).toBe('2\n\n合并两个 1。')
})

it('opens the real review dialog and closes it without writing when cancelled', async () => {
  const q = makeQuestion()
  vi.mocked(httpPost).mockResolvedValueOnce({ ...proposed })
  const wrapper = mount(AISolution, { props: { question: q, persist: true }, global: { plugins: [ElementPlus] } })
  await wrapper.get('button').trigger('click')
  await flushPromises()
  const dialog = document.querySelector('[role="dialog"]')!
  expect(dialog.textContent).toContain('确认并保存')
  expect(dialog.querySelector('.katex')).toBeTruthy()
  Array.from(dialog.querySelectorAll('button')).find(b => b.textContent?.trim() === '取消')!.click()
  await flushPromises()
  expect(document.querySelector('[role="dialog"]')).toBeNull()
  expect(httpPost).toHaveBeenCalledTimes(1)
  expect(q.standard_solution).toBe('')
})

it('waits for explicit confirmation before analysis, and skips solving once confirmed', async () => {
  const draft = reactive(createEmptyDraft())
  draft.question_json.question_core = '求和'
  draft.question_json.standard_solution = '  '
  draft.provider_name = 'test'
  draft.model_name = 'selected'
  const { page, click } = mountSolution(draft, false, true)
  vi.mocked(httpPost).mockResolvedValue({ ...proposed })
  const cancelled = page.vm.confirmForAnalysis()
  await flushPromises()
  expect(httpPost).toHaveBeenCalledWith('/api/v1/ai/solve-question',
    expect.objectContaining({ provider_name: 'test', model_name: 'selected' }), expect.anything())
  await click('取消')
  expect(await cancelled).toBe(false)
  expect(draft.question_json.standard_solution).toBe('  ')
  const accepted = page.vm.confirmForAnalysis()
  await flushPromises()
  await click('确认并分析')
  expect(await accepted).toBe(true)
  expect(draft.question_json.standard_solution).toBe('A\n\n' + proposed.standard_solution)
  expect(await page.vm.confirmForAnalysis()).toBe(true)
  expect(httpPost).toHaveBeenCalledTimes(2)
})
