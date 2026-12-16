<template>
  <el-form-item v-if="showType" label="题型">
    <el-select
      :model-value="question.question_type || 'solution'"
      @change="setType"
    >
      <el-option
        v-for="(name, key) in typeLabels"
        :key="key"
        :value="key"
        :label="name"
      />
    </el-select>
  </el-form-item>
  <QuestionFigures
    editable
    :question="question"
    :image-id="imageId"
    :image-url="imageUrl"
    @change="emit('change')"
  />
  <template v-if="isChoice || question.options?.length">
    <div v-for="(_, i) in question.options" :key="i">
      <LatexEditor
        v-model="question.options![i]"
        :label="'选项 ' + letter(i)"
        :rows="2"
        @update:model-value="emit('change')"
      />
      <QuestionFigures
        editable
        :question="question"
        :option="letter(i)"
        :image-id="imageId"
        :image-url="imageUrl"
        @change="emit('change')"
      />
    </div>
    <div class="option-actions">
      <el-button :disabled="(question.options?.length || 0) >= 26" @click="append"
        >添加选项</el-button
      >
      <el-button v-if="question.options?.length" text @click="remove"
        >移除末项</el-button
      >
    </div>
  </template>
</template>
<script setup lang="ts">
import { computed } from 'vue'
import { typeLabels } from '@/api/study.api'
import type { QuestionStructure } from '@/types/question'
import LatexEditor from './LatexEditor/index.vue'
import QuestionFigures from './QuestionFigures.vue'
const props = defineProps<{
  question: QuestionStructure
  showType?: boolean
  imageId?: number
  imageUrl?: string
}>()
const emit = defineEmits<{ change: [] }>()
const letter = (i: number) => String.fromCharCode(65 + i)
const isChoice = computed(() =>
  ['single', 'multiple'].includes(props.question.question_type || ''),
)
function setType(type: string) {
  props.question.question_type = type
  if (isChoice.value && !props.question.options?.length)
    props.question.options = ['', '']
  emit('change')
}
function append() {
  const options = (props.question.options ??= [])
  options.push('')
  emit('change')
}
function remove() {
  const options = props.question.options!
  const last = letter(options.length - 1)
  options.pop()
  for (const r of props.question.source_regions ?? [])
    if (r.figures) r.figures = r.figures.filter((f) => f.option !== last)
  emit('change')
}
</script>
<style scoped>
.option-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-bottom: 18px;
}
.option-actions .el-button { margin: 0; }
</style>
