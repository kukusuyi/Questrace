import { defineStore } from 'pinia'
import { ref } from 'vue'

import { getCurrentUser, updateEducationStage } from '@/api/user.api'
import type { UserMeResponse } from '@/types/user'
import { clearStoredAuthUser, getAuthToken, getStoredAuthUser, setStoredAuthUser } from '@/utils/auth'
import { useDraftStore } from './draft.store'

export const useUserStore = defineStore('user', () => {
  const profile = ref<UserMeResponse | null>(null)
  const loading = ref(false)

  async function fetchProfile() {
    const token = getAuthToken()
    loading.value = true
    try {
      const user = await getCurrentUser()
      if (getAuthToken() !== token) return
      const changed = getStoredAuthUser()?.user_id !== user.user_id
      profile.value = user
      setStoredAuthUser({
        user_id: profile.value.user_id,
        username: profile.value.username,
      })
      if (changed) useDraftStore().loadDraft()
    } finally {
      loading.value = false
    }
  }

  async function saveEducationStage(stage:string) { profile.value = await updateEducationStage(stage) }

  function clearProfile() {
    profile.value = null
    clearStoredAuthUser()
  }

  return {
    profile,
    loading,
    fetchProfile,
    saveEducationStage,
    clearProfile,
  }
})
