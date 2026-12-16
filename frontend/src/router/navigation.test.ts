import { createMemoryHistory, createRouter } from 'vue-router'
import { expect, it } from 'vitest'
import { afterLogin, backFallback } from './navigation'

const router = createRouter({
  history: createMemoryHistory(),
  routes: [
    { path: '/auth', component: {}, meta: { public: true } },
    { path: '/setup', component: {}, meta: { public: true } },
    { path: '/practice/:id', component: {} },
  ],
})

it.each(['/auth?redirect=/auth', '/setup', '//outside', null, ['/auth']])(
  'does not return to an invalid login destination %s',
  redirect => expect(afterLogin(router, redirect)).toBe('/dashboard'),
)
it('retains query and fragment for the original exercise', () => {
  expect(afterLogin(router, '/practice/5?q=1#first')).toBe('/practice/5?q=1#first')
})
it('returns direct-entry pages to their own section', () => {
  expect(backFallback('/bank/import')).toBe('/bank')
  expect(backFallback('/practice/5')).toBe('/practice')
  expect(backFallback('/questions/5')).toBe('/questions')
})
