<template>
  <LatexRenderer
    :content="question.question_core"
    :allow-source-toggle="allowSourceToggle"
  />
  <QuestionFigures
    :question="question"
    :image-id="imageId"
    :image-url="imageUrl"
    :files="files"
  />
  <div v-for="(text, i) in question.options" :key="i" class="question-option">
    <span>{{ letter(i) }}.</span>
    <div>
      <LatexRenderer v-if="text" :content="text" />
      <QuestionFigures
        :question="question"
        :option="letter(i)"
        :image-id="imageId"
        :image-url="imageUrl"
        :files="files"
      />
    </div>
  </div>
</template>
<script setup lang="ts">
import LatexRenderer from './LatexRenderer/index.vue'
import QuestionFigures from './QuestionFigures.vue'
import type { QuestionStructure } from '@/types/question'
defineProps<{
  question: QuestionStructure & { question_core: string }
  imageId?: number
  imageUrl?: string
  files?: Record<number, string>
  allowSourceToggle?: boolean
}>()
const letter = (i: number) => String.fromCharCode(65 + i)
</script>
<style scoped>
.question-option {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr);
  gap: 10px;
  margin-top: 10px;
  break-inside: avoid;
}
</style>
