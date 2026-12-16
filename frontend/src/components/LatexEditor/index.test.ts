import { flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { expect, it, vi } from 'vitest'
import LatexEditor from './index.vue'

function editor(modelValue: string) {
  const wrapper = mount(LatexEditor, {
    props: {
      label: '题干',
      modelValue,
      'onUpdate:modelValue': (value: string) => { void wrapper.setProps({ modelValue: value }) },
    },
    global: { plugins: [ElementPlus] },
  })
  return wrapper
}

it('previews existing math, edits the original text and updates the preview while typing', async () => {
  const source = '解方程 $x^2=4$。'
  const wrapper = editor(source)
  await flushPromises()
  expect(wrapper.find('textarea').exists()).toBe(false)
  expect(wrapper.findAll('.katex')).toHaveLength(1)
  expect(wrapper.emitted('update:modelValue')).toBeUndefined()

  const toggle = wrapper.get('button[aria-expanded]')
  await toggle.trigger('click')
  expect(wrapper.get('textarea').element.value).toBe(source)
  const next = '求 \\frac{1}{x} 的值。\n$$\ny=\\sqrt{2}\n$$'
  await wrapper.get('textarea').setValue(next)
  await flushPromises()
  expect(wrapper.findAll('.katex')).toHaveLength(2)
  expect(wrapper.findAll('.katex-display')).toHaveLength(1)
  expect(wrapper.find('.katex-error').exists()).toBe(false)
  expect(wrapper.emitted('update:modelValue')).toEqual([[next]])

  await toggle.trigger('click')
  await flushPromises()
  expect(wrapper.find('textarea').exists()).toBe(false)
  expect(wrapper.findAll('.katex')).toHaveLength(2)
  expect(wrapper.get('.renderer-preview').attributes('data-raw-content')).toBe(next)
})

it('starts blank fields in edit mode and keeps incomplete formula source editable', async () => {
  const wrapper = editor('')
  await wrapper.get('textarea').setValue('只有普通文字')
  expect(wrapper.find('.renderer-preview').exists()).toBe(false)
  await wrapper.get('textarea').setValue('\\[\\frac{1}\\]')
  await flushPromises()
  expect(wrapper.get('textarea').element.value).toBe('\\[\\frac{1}\\]')
  await wrapper.get('textarea').setValue('\\[\\frac{1}{2}\\]')
  await flushPromises()
  expect(wrapper.find('.katex-error').exists()).toBe(false)
  expect(wrapper.find('.katex-display').exists()).toBe(true)
})

it('copies the original source without inferred delimiters', async () => {
  const writeText = vi.fn()
  vi.stubGlobal('navigator', { clipboard: { writeText } })
  try {
    const wrapper = editor('x^2=2')
    await wrapper.get('button[aria-label="复制题干源码"]').trigger('click')
    expect(writeText).toHaveBeenCalledWith('x^2=2')
  } finally {
    vi.unstubAllGlobals()
  }
})
