<template>
  <div class="latex-editor" role="group" :aria-label="label">
    <div class="editor-header">
      <span>{{ label }}</span>
      <div class="editor-actions">
        <slot name="actions" />
        <el-button
          text
          :icon="CopyDocument"
          :disabled="!model?.trim()"
          :aria-label="'复制' + label + '源码'"
          title="复制源码"
          @click="copySource"
        />
        <el-button
          text
          class="toggle-source"
          :aria-expanded="editing"
          :disabled="editing && !model?.trim()"
          @click="toggleEditor"
        >
          {{ editing ? '预览' : '编辑源码' }}
        </el-button>
      </div>
    </div>
    <el-input
      v-if="editing"
      ref="input"
      v-model="model"
      type="textarea"
      :aria-label="label"
      :placeholder="placeholder"
      :autosize="{ minRows: rows, maxRows: 12 }"
    />
    <LatexRenderer
      v-if="!editing || hasMath(model)"
      :content="model"
      :aria-label="label + '预览'"
      role="region"
    />
  </div>
</template>

<script setup lang="ts">
import { CopyDocument } from '@element-plus/icons-vue'
import { ElMessage, type InputInstance } from 'element-plus'
import { nextTick, ref, watch } from 'vue'
import LatexRenderer from '@/components/LatexRenderer/index.vue'
import { hasMath } from '@/utils/latex'

withDefaults(defineProps<{ label: string; rows?: number; placeholder?: string }>(), { rows: 2 })
const model = defineModel<string>({ required: true })
const editing = ref(!model.value?.trim())
const input = ref<InputInstance>()

watch(model, value => {
  if (!value?.trim()) editing.value = true
})

async function toggleEditor() {
  editing.value = !editing.value
  if (editing.value) {
    await nextTick()
    input.value?.focus()
  }
}

async function copySource() {
  try {
    await navigator.clipboard.writeText(model.value)
    ElMessage.success('已复制源码')
  } catch {
    ElMessage.info('请在源码编辑框中手动复制')
  }
}
</script>

<style scoped>
.latex-editor {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 8px;
  margin-bottom: 18px;
  font-size: 14px;
  color: var(--el-text-color-regular);
}

.editor-header,
.editor-actions {
  display: flex;
  align-items: center;
}

.editor-actions {
  flex-wrap: wrap;
  gap: 6px;
  max-width: 100%;
}

.editor-header {
  gap: 6px 12px;
  justify-content: space-between;
  flex-wrap: wrap;
}

.editor-actions .el-button {
  margin: 0;
  padding: 6px 8px;
  min-height: 32px;
}

.editor-actions .toggle-source:not(:disabled) {
  color: var(--primary);
  font-weight: 500;
}

.latex-editor :deep(.renderer-preview) {
  padding: 12px;
  min-height: 48px;
  max-height: 40vh;
  color: var(--text-main);
}
</style>
