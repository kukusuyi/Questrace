import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { nextTick } from 'vue'
import { useDraftStore } from './draft.store'
import type { AnalyzeWrongQuestionResponse } from '@/types/ai'
import { useAuthStore } from './auth.store'
import { getStoredAuthUser, setAuthToken, setStoredAuthUser } from '@/utils/auth'
import { useUserStore } from './user.store'
import { getCurrentUser } from '@/api/user.api'

vi.mock('@/api/user.api', () => ({ getCurrentUser: vi.fn() }))
vi.mock('@/api/http', () => ({ httpGet: vi.fn(), httpPost: vi.fn() }))

const alice = { user_id: 1, username: 'Alice', token: 'token1' }
const bob = { user_id: 2, username: 'Bob', token: 'token2' }
beforeEach(() => {
  sessionStorage.clear()
  localStorage.clear()
  setActivePinia(createPinia())
  setAuthToken(alice.token)
  setStoredAuthUser({ user_id: alice.user_id, username: alice.username })
})
afterEach(() => vi.unstubAllGlobals())

it('restores original content when analysis is rejected, including after reload',async()=>{let store=useDraftStore();const original=store.ensureDraft();original.question_json.question_core='手动整理的内容';original.chapter='原章节';store.applyAnalysis({chapter:'AI章节',tags:original.tags,semantic_summary:'AI总结',mistake_summary:'AI错因'} as AnalyzeWrongQuestionResponse);await nextTick();expect(store.currentDraft?.chapter).toBe('AI章节');setActivePinia(createPinia());store=useDraftStore();store.discardAnalysis();expect(store.currentDraft?.chapter).toBe('原章节');expect(store.currentDraft?.question_json.question_core).toBe('手动整理的内容');store.resetDraft();expect(sessionStorage.getItem('questrace:draft:1:before-analysis')).toBeNull()})
it('does not discard a draft when choosing another entry point',()=>{const store=useDraftStore();store.ensureDraft().question_json.question_core='待整理';store.ensureDraft('upload');expect(store.currentDraft?.question_json.question_core).toBe('待整理')})
it('deleting a resumed draft remains deleted after reload', async()=>{
 let store=useDraftStore();store.ensureDraft().question_json.question_core='未完成';await nextTick();
 setActivePinia(createPinia());store=useDraftStore();expect(store.currentDraft).not.toBeNull();
 store.resetDraft();await nextTick();setActivePinia(createPinia());expect(useDraftStore().currentDraft).toBeNull();
})
it('does not default to math and restores classification when analysis is rejected',async()=>{
 const store=useDraftStore();const draft=store.ensureDraft();expect(draft.subject_id).toBe('');expect(draft.subject).toBe('待分类');
 draft.subject_id='highschool_physics';draft.subject='高中物理';draft.course_id='';draft.classification_status='confirmed';
 store.applyAnalysis({subject_id:'cs408',subject:'408',course_id:'operating_systems',chapter:'内存管理',classification_status:'confirmed',tags:draft.tags,semantic_summary:'分页',mistake_summary:''});
 await nextTick();expect(store.currentDraft?.course_id).toBe('operating_systems');
 setActivePinia(createPinia());const recovered=useDraftStore();expect(recovered.currentDraft?.subject_id).toBe('cs408');recovered.discardAnalysis();expect(recovered.currentDraft?.subject_id).toBe('highschool_physics');expect(recovered.currentDraft?.course_id).toBe('');
})
it('new upload discards previous classification and AI confirmation',()=>{const store=useDraftStore();const draft=store.ensureDraft();draft.subject_id='math_grad';draft.analysis_confirmed=true;store.setUploadedImage(1,'/image');expect(store.currentDraft?.subject_id).toBe('');expect(store.currentDraft?.analysis_confirmed).toBe(false)})

it.each(['', ':relay:dataset-a'])('isolates drafts and analysis snapshots across account changes in scope "%s"', async scope => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue({}))
  sessionStorage.setItem('qt.scope', scope)
  const auth = useAuthStore()
  auth.applyAuth(alice)
  const store = useDraftStore()
  const original = store.ensureDraft()
  original.chapter = 'A 原章节'
  store.applyAnalysis({ chapter: 'A 分析', tags: original.tags } as AnalyzeWrongQuestionResponse)

  auth.applyAuth(bob)
  expect(store.currentDraft).toBeNull()
  store.discardAnalysis()
  expect(store.currentDraft).toBeNull()
  store.ensureDraft().chapter = 'B 草稿'
  auth.logout()
  expect(store.currentDraft).toBeNull()
  store.discardAnalysis()
  expect(store.currentDraft).toBeNull()

  auth.applyAuth(alice)
  expect(store.currentDraft?.chapter).toBe('A 分析')
  store.discardAnalysis()
  expect(store.currentDraft?.chapter).toBe('A 原章节')
  store.resetDraft()
  auth.applyAuth(bob)
  await nextTick()
  expect(store.currentDraft?.chapter).toBe('B 草稿')
  expect(sessionStorage.getItem(`questrace:draft${scope}:1:before-analysis`)).toBeNull()
})

it('does not expose legacy drafts or write a shared anonymous draft', () => {
  localStorage.clear()
  sessionStorage.setItem('questrace:draft', '{"chapter":"旧草稿"}')
  sessionStorage.setItem('questrace:draft:before-analysis', '{"chapter":"旧快照"}')
  const store = useDraftStore()
  expect(store.currentDraft).toBeNull()
  store.ensureDraft().chapter = '未登录'
  expect(sessionStorage.getItem('questrace:draft')).toBe('{"chapter":"旧草稿"}')
  useAuthStore().applyAuth(bob)
  store.discardAnalysis()
  expect(store.currentDraft).toBeNull()
})

it('ignores a late profile response from the previous session', async () => {
  vi.mocked(getCurrentUser).mockResolvedValueOnce({
    ...alice, education_stage: 'university', email: '', created_at: '',
  })
  const auth = useAuthStore()
  const pending = useUserStore().fetchProfile()
  auth.applyAuth(bob)
  useDraftStore().ensureDraft().chapter = 'B 草稿'
  await pending
  expect(getStoredAuthUser()?.user_id).toBe(bob.user_id)
  expect(useUserStore().profile).toBeNull()
  expect(useDraftStore().currentDraft?.chapter).toBe('B 草稿')
})

it('clears the previous draft if the next account has corrupt data', () => {
  const store = useDraftStore()
  store.ensureDraft().chapter = 'A 草稿'
  sessionStorage.setItem('questrace:draft:2', '{')
  useAuthStore().applyAuth(bob)
  expect(store.currentDraft).toBeNull()
  expect(sessionStorage.getItem('questrace:draft:2')).toBeNull()
})
