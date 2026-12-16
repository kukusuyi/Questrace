import { computed, ref } from 'vue'

export type SyncProgress = {
  phase: 'idle' | 'pull' | 'apply' | 'push' | 'download' | 'retry' | 'import' | 'connect'
  done?: number
  total?: number
}

export type SyncState = {
  pending: number
  conflicts: number
  missing: number
  online: boolean
  last: number
  models_unlocked: boolean
  config_version: string
  progress?: SyncProgress
}

export const isRelay = ref(false)
export const syncState = ref<SyncState>()
export const importing = ref(false)
const requesting = ref(false)
export const progress = computed<SyncProgress>(() => {
  if (importing.value) return { phase: 'import' }
  if (requesting.value) return { phase: 'pull' }
  const state = syncState.value
  if (!state) return { phase: 'connect' }
  if (state.progress && state.progress.phase !== 'idle') return state.progress
  return { phase: 'idle' }
})
export const syncing = computed(() => !['idle', 'retry'].includes(progress.value.phase))

export const desktopToken=()=>sessionStorage.getItem('qt.desktop')||''
export const scopeKey=(key:string)=>key+(sessionStorage.getItem('qt.scope')||'')
export let configVersion=''
export function setConfigVersion(v:string){configVersion=v}

export async function initializeMode(){
 const params=new URLSearchParams(location.hash.slice(1))
 const token=params.get('desktop')
 if(token){
  sessionStorage.setItem('qt.desktop',token)
  params.delete('desktop')
  history.replaceState(null,'',location.pathname+location.search+(params.size?'#'+params:''))
 }
 if(!desktopToken())return
 const response=await fetch('/api/v1/system/status')
 const {data}=await response.json()
 isRelay.value=data.mode==='relay'
 sessionStorage.setItem('qt.mode',data.mode)
 sessionStorage.setItem('qt.revoked',String(!!data.revoked))
 sessionStorage.setItem('qt.waiting',String(isRelay.value&&(!data.relay_ready||data.revoked)))
 sessionStorage.setItem('qt.scope',isRelay.value?':relay:'+data.dataset_id:'')
}

// A response already in flight must not erase a newer manual sync.
let sequence = 0
export async function refreshSync(manual = false) {
  if (!isRelay.value || requesting.value) return
  const current = ++sequence
  requesting.value = manual
  try {
    const { httpGet, httpPost } = await import('@/api/http')
    const path = '/api/v1/relay/status'
    const result = manual ? await httpPost<SyncState>(path, {}) : await httpGet<SyncState>(path)
    if (current === sequence) syncState.value = result
  } finally {
    if (manual) requesting.value = false
  }
}
