import { ref } from 'vue'
import { ElMessage, ElMessageBox } from 'element-plus'
import { httpGet, httpPost } from '@/api/http'
import { importing, refreshSync, scopeKey } from '@/relay'

type LocalOffer = { offer: string; source: string; target: string; questions: number; other: number }
export const localOffer = ref<LocalOffer>()
export const verifyLocal = ref(false)
export const importRevision = ref(0)
const endpoint = '/api/v1/desktop/mode'
const dismissed = () => scopeKey('qt.local-import.dismissed')
let asking = false

export async function checkLocalImport() {
  const mode = await httpGet<{local?: LocalOffer; verify_local?: boolean}>(endpoint)
  verifyLocal.value = !!mode.verify_local
  localOffer.value = mode.local
  const key = mode.local?.offer ?? (verifyLocal.value ? 'legacy' : undefined)
  if (key && localStorage.getItem(dismissed()) !== key) {
    await confirmLocalImport()
  }
}

export async function confirmLocalImport() {
  if (asking || importing.value) return
  if (verifyLocal.value) {
    asking = true
    try {
      const input = await ElMessageBox.prompt('检测到独立云端有学习数据。请输入本地管理员密码，验证后可选择是否上传。', '查看本地数据', {
        inputType: 'password', inputValidator: value => !!value, closeOnClickModal: false,
        confirmButtonText: '验证', cancelButtonText: '暂不同步',
      }).catch(() => null)
      if (!input) {
        localStorage.setItem(dismissed(), 'legacy')
        return
      }
      localOffer.value = await httpPost<LocalOffer>(endpoint, {mode: 'verify-local', password: input.value})
      verifyLocal.value = false
    } catch (e) {
      ElMessage.error((e as Error).message)
      return
    } finally {
      asking = false
    }
  }
  const offer = localOffer.value
  if (!offer) return
  const contents = offer.questions ? `${offer.questions} 道新题及相关学习数据` : '新的学习数据'
  asking = true
  const yes = await ElMessageBox.confirm(
    `本地账号「${offer.source}」有${contents}。确认后将连同附件导入中转模式，上传至云端账号「${offer.target}」。本地原件和云端已有数据都会保留。`,
    '同步本地数据到云端？',
    { confirmButtonText: '导入并上传', cancelButtonText: '暂不同步', closeOnClickModal: false }
  ).then(() => true, () => false)
  asking = false
  if (!yes) {
    localStorage.setItem(dismissed(), offer.offer)
    return
  }
  importing.value = true
  try {
    const result = await httpPost<{skipped: number}>(endpoint, {
      mode: 'import', confirm: true, offer: offer.offer
    }, { timeout: 0 })
    localOffer.value = undefined
    importRevision.value++
    if (result.skipped) {
      ElMessage.warning(`已跳过 ${result.skipped} 份含已删除题目的试卷及相关作答。`)
    } else {
      ElMessage.success('已导入本地数据，等待上传')
    }
    await refreshSync().catch(() => {})
  } catch (e) {
    ElMessage.error((e as Error).message)
  } finally {
    importing.value = false
  }
}
