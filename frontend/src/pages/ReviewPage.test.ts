import { flushPromises, mount } from '@vue/test-utils'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { reactive } from 'vue'
import ElementPlus from 'element-plus'
import ReviewPage from './ReviewPage.vue'
import { getReview, reviewSummary, reviewHistory, submitReview, type ReviewSession } from '@/api/review.api'

const navigation = vi.hoisted(() => ({ push: vi.fn(), route: null as { query: { session?: string } } | null }))
vi.mock('vue-router', () => ({
  RouterLink: { template: '<a><slot/></a>' },
  useRoute: () => navigation.route,
  useRouter: () => ({ push: navigation.push }),
}))
vi.mock('@/api/review.api', () => ({
  getReview: vi.fn(), reviewSummary: vi.fn(), reviewHistory: vi.fn(), submitReview: vi.fn(), createReview: vi.fn(),
}))

function deferred<T>() {
  let resolve!: (value: T) => void
  const promise = new Promise<T>(r => { resolve = r })
  return { promise, resolve }
}
const review = (id: number): ReviewSession => ({
  id, requested_count: 1, created_at: 0, items: [{
    subject_id: 'math', course_id: '', chapter: '', subject: '数学', classification_status: 'confirmed',
    question_id: id * 10, question_core: '测试题 ' + id, standard_solution: '解析', source_image_url: '', result: '', deleted: false,
  }],
})
const setup = () => mount(ReviewPage, {
  global: { plugins: [ElementPlus], stubs: { ClassificationBadge: true, SubjectPicker: true, TagFilter: true } },
})

describe('review navigation and late results', () => {
  beforeEach(() => {
    vi.resetAllMocks()
    navigation.route = reactive({ query: { session: '1' } })
    vi.mocked(reviewSummary).mockResolvedValue({ due: 0, sessions: [] })
    vi.mocked(reviewHistory).mockResolvedValue([])
  })

  it('does not replace a newer review with an earlier session response', async () => {
    const old = deferred<ReviewSession>()
    vi.mocked(getReview).mockReturnValueOnce(old.promise).mockResolvedValueOnce(review(2))
    const wrapper = setup()
    navigation.route!.query.session = '2'
    await flushPromises()
    old.resolve(review(1))
    await flushPromises()
    expect(wrapper.text()).toContain('测试题 2')
    expect(wrapper.text()).not.toContain('测试题 1')
    wrapper.unmount()
  })

  it('does not mark a different review complete when the first submission finishes', async () => {
    const old = deferred<{ mastery_status: string; due_at: number }>()
    vi.mocked(getReview).mockResolvedValueOnce(review(1)).mockResolvedValueOnce(review(2))
    vi.mocked(submitReview).mockReturnValueOnce(old.promise)
    const wrapper = setup()
    await flushPromises()
    const click = (label: string) => wrapper.findAll('button').find(b => b.text() === label)!.trigger('click')
    await click('完成思考，查看答案')
    await click('会了')
    navigation.route!.query.session = '2'
    await flushPromises()
    old.resolve({ mastery_status: 'learning', due_at: 0 })
    await flushPromises()
    expect(submitReview).toHaveBeenCalledWith(1, expect.objectContaining({ question_id: 10 }))
    expect(wrapper.text()).toContain('测试题 2')
    expect(wrapper.text()).toContain('已完成 0 / 1')
    expect(wrapper.text()).not.toContain('本次练习已完成')
    wrapper.unmount()
  })
})
