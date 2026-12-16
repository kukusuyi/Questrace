import {ElMessageBox} from 'element-plus'
import axios, { AxiosError } from 'axios'
import { getErrorMessage } from '@/utils/error'

import type { ApiEnvelope } from '@/types/common'
import {desktopToken,isRelay,configVersion} from '@/relay'
import { expireSession, getAuthToken, getStoredAuthUser } from '@/utils/auth'

const DEV_DEFAULT_API_BASE_URL = 'http://localhost:8080'

function trimTrailingSlash(value: string): string {
  return value.replace(/\/+$/, '')
}

function isLocalHostname(hostname: string): boolean {
  return hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '::1'
}

function normalizeBaseURL(rawValue: string | null | undefined): string | null {
  const value = rawValue?.trim()
  if (!value) {
    return null
  }

  try {
    const currentURL = new URL(window.location.origin)
    const resolvedURL = new URL(value, currentURL)

    // When the app itself is opened over HTTPS, automatically lift same-host
    // HTTP overrides to HTTPS so stale local settings do not cause mixed content.
    if (
      currentURL.protocol === 'https:' &&
      resolvedURL.protocol === 'http:' &&
      resolvedURL.hostname === currentURL.hostname
    ) {
      resolvedURL.protocol = 'https:'
      if (!resolvedURL.port || resolvedURL.port === '80') {
        resolvedURL.port = currentURL.port
      }
    }

    return trimTrailingSlash(resolvedURL.toString())
  } catch {
    return trimTrailingSlash(value)
  }
}

function resolveFallbackBaseURL(): string {
  if (window.location.protocol === 'https:' || !isLocalHostname(window.location.hostname)) {
    return trimTrailingSlash(window.location.origin)
  }

  return DEV_DEFAULT_API_BASE_URL
}

function resolveBaseURL(): string {
  if (import.meta.env.PROD) return window.location.origin
  return normalizeBaseURL(import.meta.env.VITE_API_BASE_URL) || resolveFallbackBaseURL()

}

export function getApiBaseURL(): string {
  return resolveBaseURL()
}

const client = axios.create({
  baseURL: resolveBaseURL(),
  timeout: 30000,
})

client.interceptors.request.use(async (config) => {
  if(desktopToken() && config.url?.startsWith('/api/v1/')){
    config.headers['X-Desktop-Token']=desktopToken()
    if(isRelay.value && config.method!=='get' && config.url.startsWith('/api/v1/admin/')){
      const modifying=['/api/v1/admin/settings','/api/v1/admin/users'].includes(config.url)
      const {value}=await ElMessageBox.prompt(modifying?'提交将修改云端及所有已授权电脑的配置。请输入管理员密码。':'请输入管理员密码验证身份。','验证云端管理员',{inputType:'password',inputValidator:v=>!!v,confirmButtonText:modifying?'确认提交':'验证',cancelButtonText:'取消'})
      const raw=JSON.stringify({Username:getStoredAuthUser()?.username,Password:value})
      config.headers['X-Relay-Verify']=encodeURIComponent(raw)
      config.headers['X-Relay-Version']=configVersion
    }
  }
  const token = getAuthToken()
  if (token) {
    config.headers.Authorization = `Bearer ${token}`
  }

  return config
})

client.interceptors.response.use(
  (response) => {
    const payload = response.data as ApiEnvelope<unknown>

    if (payload && typeof payload.code === 'number') {
      if (payload.code !== 0) {
        return Promise.reject(new Error(getErrorMessage({message:payload.message})))
      }

      response.data = payload.data
    }

    return response
  },
  (error: AxiosError<ApiEnvelope<unknown>>) => {
    if (error.response?.status === 401 && error.response.data?.code === 40100) {
      expireSession(error.config?.headers?.Authorization)
    }

    return Promise.reject(new Error(getErrorMessage(error)))

  },
)

export async function httpGet<T>(url: string, params?: object): Promise<T> {
  const response = await client.get<T>(url, { params })
  return response.data
}

export async function httpPost<T>(
  url: string,
  data?: unknown,
  config?: Record<string, unknown>,
): Promise<T> {
  const response = await client.post<T>(url, data, config)
  return response.data
}

export async function httpPut<T>(url: string, data?: unknown): Promise<T> {
  const response = await client.put<T>(url, data)
  return response.data
}

export async function httpDelete<T>(url: string): Promise<T> {
  const response = await client.delete<T>(url)
  return response.data
}
