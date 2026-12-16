import { flushPromises, mount } from '@vue/test-utils'
import { reactive } from 'vue'
import { expect, it, vi } from 'vitest'
import ElementPlus from 'element-plus'
import QuestionContent from './QuestionContent.vue'
import QuestionFigures from './QuestionFigures.vue'
import ImageCropDialog from './ImageCropDialog/index.vue'
import { formatQuestionJSON, parseQuestionJSON } from '@/utils/json'
import type { QuestionJSON } from '@/types/question'

vi.mock('@/api/http', () => ({ httpGet: vi.fn() }))
const figure = {
  x: 0.25,
  y: 0.1,
  width: 0.5,
  height: 0.4,
  type: 'geometry',
  description: '坐标图',
}
const sample = (): QuestionJSON => ({
  question_core: '如图，选择正确结果',
  standard_solution: '',
  wrong_solution: '',
  question_type: 'single',
  options: ['$x^2$', ''],
  source_regions: [
    {
      document_id: 1,
      page: 1,
      file_id: 8,
      x: 0,
      y: 0,
      width: 1,
      height: 1,
      figures: [figure, { ...figure, option: 'B', description: '图 B' }],
    },
  ],
})

it('keeps multiline and image options in JSON and places each figure under its owner', async () => {
  const original = sample()
  original.options![0] += '\n第二行'
  const question = parseQuestionJSON(formatQuestionJSON(original))
  expect(question).toEqual(original)
  const wrapper = mount(QuestionContent, {
    global: { plugins: [ElementPlus] },
    props: { question, files: { 8: 'page.png' } },
  })
  await flushPromises()
  const options = wrapper.findAll('.question-option')
  expect(options).toHaveLength(2)
  expect(options[0].find('img').exists()).toBe(false)
  expect(options[1].get('img').attributes('alt')).toBe('图 B')
  const img = wrapper.get('img[alt="坐标图"]')
  Object.defineProperties(img.element, {
    naturalWidth: { value: 200 },
    naturalHeight: { value: 100 },
  })
  await img.trigger('load')
  expect(img.attributes('style')).toContain('left: -50%')
  expect(img.attributes('style')).toContain('top: -25%')
  expect(wrapper.get('.clip').attributes('style')).toContain('width: 100px')
  const rotated = sample()
  rotated.source_regions![0].figures![0] = { ...figure, quarter_turns: 3 }
  await wrapper.setProps({ question: rotated })
  expect(wrapper.get('.clip').attributes('style')).toContain('width: 40px')
  expect(wrapper.get('img[alt="坐标图"]').attributes('style')).toContain('rotate(270deg)')
  expect(wrapper.text()).not.toContain('坐标图')
})

it('adds, adjusts and detaches a figure without uploading or changing another choice', async () => {
  const question = reactive(sample())
  question.source_regions = []
  const wrapper = mount(QuestionFigures, {
    props: {
      question,
      option: 'B',
      imageId: 8,
      imageUrl: 'page.png',
      editable: true,
    },
    global: { plugins: [ElementPlus], stubs: { ImageCropDialog: true } },
  })
  async function click(label: string) {
    await wrapper
      .findAll('button')
      .find((b) => b.text() === label)!
      .trigger('click')
    await flushPromises()
  }
  await click('添加选项图')
  wrapper.getComponent(ImageCropDialog).vm.$emit('region', figure)
  await flushPromises()
  const page = question.source_regions![0]
  expect(page.file_id).toBe(8)
  expect(page.figures![0].option).toBe('B')
  await click('调整裁剪')
  const dialog = wrapper.getComponent(ImageCropDialog)
  expect(dialog.props('initial')).toMatchObject(figure)
  dialog.vm.$emit('region', { ...figure, x: 0.1 })
  await flushPromises()
  expect(page.figures![0].x).toBe(0.1)
  await click('移除配图')
  expect(page.figures).toEqual([])
  expect(question.options).toEqual(['$x^2$', ''])
})

it('switches a single picture to a numeric sketch without moving other options', async () => {
  const { default: input } = await import(
    '../../../docs/examples/function-choices.json'
  )
  const question = sample()
  question.options = input.options
  question.source_regions![0].figures = input.figures
  const wrapper = mount(QuestionContent, {
    global: { plugins: [ElementPlus] },
    props: { question, files: { 8: 'page.png' } },
  })
  const options = wrapper.findAll('.question-option')
  expect(options).toHaveLength(4)
  expect(wrapper.findAll('.clip')).toHaveLength(5)
  await options[1].get('button').trigger('click')
  const src = decodeURIComponent(options[1].get('.drawing').attributes('src')!)
  expect(src).toContain('<circle')
  expect(src).toContain('stroke-dasharray')
  expect(wrapper.findAll('.clip')).toHaveLength(4)
  await options[1].get('button').trigger('click')
  expect(wrapper.findAll('.clip')).toHaveLength(5)
})

it('refuses malformed drawing commands and never interprets label markup', async () => {
  const { plotSVG } = await import('@/utils/functionPlot')
  const plot = {
    x_ticks: [1],
    y_ticks: [1],
    segments: [[0, 0, 1, 1]],
    y_label: '<script>alert(1)</script>',
  }
  expect(plotSVG(plot)).not.toContain('script')
  expect(plotSVG({ ...plot, segments: [[1, 2]] })).toBe('')
  expect(plotSVG({ ...plot, segments: [[0, 1, 2, NaN]] })).toBe('')
})
