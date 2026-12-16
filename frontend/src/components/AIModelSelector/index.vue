<template>
  <section class="paper-card selector-card">
    <el-form-item label="模型厂商">
      <el-select :model-value="provider" :loading="loadingProviders" :disabled="disabled || !providers.length"
        placeholder="选择模型厂商" @update:model-value="loadModels">
        <el-option v-for="name in providers" :key="name" :label="providerLabel(name)" :value="name" />
      </el-select>
    </el-form-item>
    <el-form-item v-if="provider" label="分析模型">
      <el-select filterable allow-create default-first-option :model-value="model" :key="provider" :loading="loadingModels"
        :disabled="disabled" :placeholder="loadingModels ? '可直接选择预设或输入模型名称…' : '选择或手动输入模型名称'"
        @update:model-value="choose">
        <el-option v-for="id in choices" :key="id" :label="id" :value="id" />
      </el-select>
      <p v-if="error" role="alert" class="selector-status">{{ error }} <el-button text @click="retry">重试</el-button></p>
      <p v-else-if="loadingModels" class="meta-text" role="status">正在请求模型列表…</p>
      <p v-else-if="!models.length" class="meta-text" role="status">该厂商未返回模型列表，可使用预设或手动输入模型名称。</p>
    </el-form-item>
    <p v-if="!provider && error" role="alert" class="selector-status">{{ error }} <el-button text @click="retry">重试</el-button></p>
  </section>
</template>

<script setup lang="ts">
import { computed, onMounted, onBeforeUnmount, ref } from 'vue'
import { useAIStore } from '@/stores/ai.store'
import type { AIProviderItem, AnalysisSelection } from '@/types/ai'
import { getErrorMessage } from '@/utils/error'
import { detectModelVendor } from '@/config/modelVendors'

const props = defineProps<{ initialProvider?: string; disabled?: boolean }>()
const emit = defineEmits<{ change: [value: AnalysisSelection | null] }>()
const store = useAIStore()
const providerItems = computed<AIProviderItem[]>(() => store.providers)
const providers = ref<string[]>([])
const models = ref<string[]>([])
const provider = ref('')
const model = ref('')
const loadingProviders = ref(false)
const loadingModels = ref(false)
const error = ref('')
let generation = 0

const vendor = computed(() => {
  const item = providerItem(provider.value)
  return detectModelVendor({
    provider_type: item?.provider_type,
    base_url: item?.base_url,
    name: item?.provider_name ?? provider.value,
  })
})
const choices = computed(() => {
  const item = providerItem(provider.value)
  const configured = item?.configured_model?.trim() ?? ''
  return Array.from(new Set([
    configured,
    ...vendor.value.models,
    ...models.value,
    model.value,
  ].filter(Boolean)))
})

function providerItem(name: string) {
  return providerItems.value.find(item => item.provider_name.trim() === name)
}

function providerLabel(name: string) {
  const item = providerItem(name)
  const matched = detectModelVendor({
    provider_type: item?.provider_type,
    base_url: item?.base_url,
    name: item?.provider_name ?? name,
  })
  return matched.key === 'custom' ? name : `${matched.label} · ${name}`
}

async function loadProviders() {
  const request = ++generation
  error.value = ''
  loadingProviders.value = true
  try {
    const list = await store.fetchProviders(true)
    if (request !== generation) return
    providers.value = [...new Set(list.map(p => p.provider_name.trim()).filter(Boolean))]
    if (!providers.value.length) error.value = '尚未配置模型服务商'
  } catch (e) {
    if (request === generation) error.value = getErrorMessage(e, '加载服务商失败')
  } finally {
    if (request === generation) loadingProviders.value = false
  }
  if (request !== generation) return
  if (props.initialProvider && providers.value.includes(props.initialProvider)) {
    await loadModels(props.initialProvider)
  } else if (providers.value.length === 1) {
    await loadModels(providers.value[0])
  }
}

async function loadModels(name: string) {
  const request = ++generation
  provider.value = name
  model.value = ''
  models.value = []
  error.value = ''
  emit('change', null)
  loadingModels.value = true
  try {
    const list = await store.fetchModels(name, true)
    if (request !== generation) return
    models.value = [...new Set(list.map(item => item.model_name.trim()).filter(Boolean))]
  } catch (e) {
    if (request === generation) error.value = `${getErrorMessage(e, '加载模型列表失败')}，可直接选择预设或手动输入模型名称`
  } finally {
    if (request === generation) loadingModels.value = false
  }
}

function choose(id: string) {
  const value = String(id ?? '').trim()
  if (!value || !provider.value || props.disabled) return
  model.value = value
  emit('change', { provider_name: provider.value, model_name: value })
}

function retry() {
  if (provider.value) void loadModels(provider.value)
  else void loadProviders()
}

onMounted(loadProviders)
onBeforeUnmount(() => { generation++ })
</script>
<style scoped>
.selector-card { padding: 20px }
.el-select { width: 100% }
.selector-card :last-child { margin-bottom: 0 }
.selector-status { margin: 8px 0 0; font-size: 14px }
</style>
