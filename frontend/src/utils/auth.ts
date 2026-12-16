import {scopeKey} from '@/relay'
const TOKEN_KEY = 'questrace:token'
const AUTH_USER_KEY = 'questrace:auth-user'

export interface StoredAuthUser {
  user_id: number
  username: string
}

export function getAuthToken(): string {
  return window.localStorage.getItem(scopeKey(TOKEN_KEY)) || ''
}

export function setAuthToken(token: string) {
  window.localStorage.setItem(scopeKey(TOKEN_KEY), token)
}

export function clearAuthToken() {
  window.localStorage.removeItem(scopeKey(TOKEN_KEY))
}

export function getStoredAuthUser(): StoredAuthUser | null {
  const raw = window.localStorage.getItem(scopeKey(AUTH_USER_KEY))
  if (!raw) {
    return null
  }

  try {
    return JSON.parse(raw) as StoredAuthUser
  } catch {
    window.localStorage.removeItem(scopeKey(AUTH_USER_KEY))
    return null
  }
}

export function setStoredAuthUser(user: StoredAuthUser) {
  window.localStorage.setItem(scopeKey(AUTH_USER_KEY), JSON.stringify(user))
}

export function clearStoredAuthUser() {
  window.localStorage.removeItem(scopeKey(AUTH_USER_KEY))
}

export function clearAuthState() {
 void fetch("/api/v1/auth/logout", {method:"POST",headers:{Authorization:"Bearer "+getAuthToken()},keepalive:true}).catch(()=>{})
  clearAuthToken()
  clearStoredAuthUser()
}

// Only the request that still owns the session may expire it. A delayed 401
// must not sign out a user who has since logged in, even in another tab.
export function expireSession(authorization: unknown, location: Pick<Location, 'pathname' | 'search' | 'hash' | 'replace'> = window.location): void {
  const token = getAuthToken()
  if (!token || authorization !== `Bearer ${token}`) return
  // The token is already invalid. A remote logout can race a fresh login.
  clearAuthToken()
  clearStoredAuthUser()
  if (location.pathname === '/auth') return
  const redirect = location.pathname + location.search + location.hash
  location.replace(`/auth?redirect=${encodeURIComponent(redirect)}`)
}
