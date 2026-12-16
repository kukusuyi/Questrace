import { flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { reactive } from 'vue'
import { expect, it } from 'vitest'
import { createEmptyDraft } from '@/stores/draft.store'
import QuestionForm from './index.vue'

it('previews each wrong-question field independently and returns to input on reset', async () => {
  const model = reactive(createEmptyDraft())
  model.question_json = {
    question_core: '求 $x$',
    standard_solution: 'x=2',
    wrong_solution: '\\(x=0\\)',
  }
  const wrapper = mount(QuestionForm, {
    props: { model },
    global: { plugins: [ElementPlus], stubs: { SubjectPicker: true, SolutionOCR: true, ElSelect: true } },
  })
  await flushPromises()
  expect(wrapper.findAll('.latex-editor .katex')).toHaveLength(3)
  await wrapper.get('[aria-label="标准题解"] button[aria-expanded]').trigger('click')
  await wrapper.get('textarea').setValue('x=3')
  expect(model.question_json.standard_solution).toBe('x=3')
  expect(wrapper.findAll('.latex-editor textarea')).toHaveLength(1)
  await wrapper.setProps({ model: createEmptyDraft() })
  expect(wrapper.findAll('.latex-editor textarea')).toHaveLength(3)
})
