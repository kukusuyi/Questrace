<template>
  <div v-if="value.phase !== 'idle'" class="sync-progress" :class="{ compact }">
    <div class="sync-label" role="status">
      <span>{{ label }}</span>
      <span v-if="value.total">{{ value.done || 0 }} / {{ value.total }}</span>
      <span v-else-if="value.done && !compact">{{ value.done }} 条</span>
    </div>
    <div v-if="value.phase !== 'retry'" class="track" role="progressbar" :aria-label="label"
         :aria-valuenow="value.total ? value.done || 0 : undefined" :aria-valuemax="value.total || undefined">
      <span v-if="value.total && value.done" :style="{width: Math.min(100, (value.done || 0) * 100 / value.total) + '%'}" />
      <span v-else class="moving" />
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed } from 'vue'
import type { SyncProgress } from '@/relay'
const props = defineProps<{ value: SyncProgress; compact?: boolean }>()
const label = computed(() => ({
  idle: '', connect: '正在连接云端', import: '正在导入本地数据',
  pull: '正在同步云端数据', apply: '正在写入数据', push: '正在上传',
  download: '正在下载附件', retry: '同步暂停，等待重试'
})[props.value.phase])
</script>

<style scoped>
.sync-progress { margin: 16px 0; color: var(--text-secondary); font-size: 14px }
.sync-label { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; font-variant-numeric: tabular-nums }
.track { background: var(--primary-soft); overflow: hidden; border-radius: 6px; height: 6px; margin-top: 8px }
.track span { display: block; height: 100%; border-radius: inherit; background: var(--primary); transition: width .2s }
.moving { width: 40%; animation: passing 1.25s ease-in-out infinite }
.compact { font-size: 12px; min-width: 136px; margin: 0; white-space: nowrap }
.compact .track { height: 4px; margin-top: 5px }
@keyframes passing { from { transform: translateX(-100%) } to { transform: translateX(250%) } }
@media (prefers-reduced-motion: reduce) { .moving { animation: none; margin: auto } }
</style>
