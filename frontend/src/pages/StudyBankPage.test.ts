import { flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { expect, it, vi } from 'vitest'
import { emptyQuestion } from '@/api/study.api'
import { httpGet, httpPut } from '@/api/http'
import StudyBankPage from './StudyBankPage.vue'

vi.mock('@/api/http', () => ({ httpGet: vi.fn(), httpPut: vi.fn() }))
vi.mock('vue-router', () => ({ useRouter: () => ({}) }))

it('renders all question fields and submits the edited source, preserving the other formulas', async () => {
  const question = {
    ...emptyQuestion(),
    id: 23,
    question_type: 'multiple',
    question_core: '求 $x^2$',
    options: ['x=1', 'x=2'],
    reference_answer: '$A$',
    standard_solution: '\\sqrt{2}',
  }
  vi.mocked(httpGet).mockResolvedValue([question])
  const wrapper = mount(StudyBankPage, {
    global: {
      plugins: [ElementPlus],
      stubs: {
        RouterLink: true,
        SubjectPicker: true,
        ElSelect: true,
        ElInputNumber: true,
        ElDialog: { props: ['modelValue'], template: '<div v-if="modelValue"><slot/><slot name="footer"/></div>' },
      },
    },
  })
  async function click(text: string) {
    await wrapper.findAll('button').find(b => b.text() === text)!.trigger('click')
    await flushPromises()
  }
  await flushPromises()
  expect(wrapper.findAll('.question-option .katex')).toHaveLength(2)
  await click('编辑')
  expect(wrapper.findAll('.latex-editor .katex')).toHaveLength(5)
  expect(wrapper.findAll('.latex-editor textarea')).toHaveLength(0)

  await click('编辑源码')
  await wrapper.get('.latex-editor textarea').setValue('求 $x^3$')
  await click('保存题目')
  expect(httpPut).toHaveBeenCalledWith('/api/v1/study/questions/23', expect.objectContaining({
    question_core: '求 $x^3$',
    options: question.options,
    reference_answer: question.reference_answer,
    standard_solution: question.standard_solution,
  }))

  await click('录入题目')
  expect(wrapper.get('.latex-editor textarea').element).toHaveProperty('value', '')
})

it('paginates ten questions, disables next on a full final page and resets filters', async () => {
  vi.spyOn(window, 'scrollTo').mockImplementation(() => {})
  const data = Array.from({ length: 20 }, (_, id) => ({ ...emptyQuestion(), id: id + 1, standard_solution: 'x' }))
  vi.mocked(httpGet).mockResolvedValueOnce(data.slice(0, 11)).mockResolvedValueOnce(data.slice(10)).mockResolvedValueOnce(data.slice(0, 11))
  const wrapper = mount(StudyBankPage, {
    global: { plugins: [ElementPlus], stubs: { RouterLink: true, SubjectPicker: true, ElSelect: true, QuestionContent: true } },
  })
  await flushPromises()
  expect(wrapper.findAll('article')).toHaveLength(10)
  const next = wrapper.get('nav button:last-child')
  await next.trigger('click')
  await flushPromises()
  expect(httpGet).toHaveBeenLastCalledWith('/api/v1/study/questions', expect.objectContaining({ offset: 10, limit: 11 }))
  expect(next.attributes('disabled')).toBeDefined()
  wrapper.getComponent({ name: 'SubjectPicker' }).vm.$emit('change')
  await flushPromises()
  expect(wrapper.get('nav').text()).toContain('第 1 页')
  wrapper.unmount()
  vi.restoreAllMocks()
})

it('ignores an earlier history response after a different question is selected', async () => {
  const rows = [10, 11].map(id => ({ ...emptyQuestion(), id, standard_solution: '解析' }))
  let finishOld!: (records: unknown[]) => void
  let finishNew!: (records: unknown[]) => void
  vi.mocked(httpGet).mockResolvedValueOnce(rows)
    .mockImplementationOnce(() => new Promise(resolve => { finishOld = resolve }))
    .mockImplementationOnce(() => new Promise(resolve => { finishNew = resolve }))
  const wrapper = mount(StudyBankPage, {
    global: { plugins: [ElementPlus], stubs: {
      RouterLink: true, SubjectPicker: true, ElSelect: true, QuestionContent: true,
      ElDialog: { props: ['modelValue'], template: '<div v-if="modelValue"><slot/></div>' },
    } },
  })
  await flushPromises()
  const historyButtons = wrapper.findAll('button').filter(b => b.text() === '历次作答')
  await historyButtons[0].trigger('click')
  await historyButtons[1].trigger('click')
  const record = { attempt_id: 1, created_at: 1234, verdict: 'correct', score: 1, max_score: 1, answer: { text: '' } }
  finishNew([{ ...record, feedback: '后一题的历史' }])
  await flushPromises()
  finishOld([{ ...record, feedback: '前一题迟到的历史' }])
  await flushPromises()
  expect(wrapper.text()).toContain('后一题的历史')
  expect(wrapper.text()).not.toContain('前一题迟到的历史')
  wrapper.unmount()
})
