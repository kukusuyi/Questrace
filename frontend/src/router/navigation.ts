import type { Router } from 'vue-router'

// Auth and setup are not valid destinations after completing authentication.
export function afterLogin(router: Router, redirect: unknown): string {
  if (typeof redirect !== 'string' || !redirect.startsWith('/') ||
      redirect.startsWith('//') || redirect.includes('\\')) return '/dashboard'
  const target = router.resolve(redirect)
  if (!target.matched.length || target.meta.public || target.path === '/') return '/dashboard'
  return target.fullPath
}

export function backFallback(path: string): string {
  if (path.startsWith('/practice/')) return '/practice'
  if (path.startsWith('/bank/')) return '/bank'
  return '/questions'
}
