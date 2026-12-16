<template>
  <el-button type="primary" plain v-if="!forAnalysis && !solution?.trim()" :disabled="!core?.trim()" @click="start">
    AI 解题
  </el-button>
  <el-dialog
    v-if="open" :model-value="true" title="核对 AI 解题结果" append-to-body
    width="min(720px, 94vw)" :close-on-click-modal="false"
    :close-on-press-escape="!saving" :show-close="!saving" @close="close"
  >
    <div class="problem">
      <QuestionContent v-if="'question_json' in question" :question="question.question_json"
        :image-id="question.source_image_id" :image-url="question.source_image_url" />
      <template v-else>
        <LatexRenderer :content="core" />
        <LatexRenderer v-for="(option, i) in choices" :key="i"
          :content="String.fromCharCode(65 + i) + '. ' + option" />
      </template>
    </div>
    <p v-if="loading" role="status">正在解题…</p>
    <template v-else-if="candidate">
      <template v-if="reference">
        <div class="answer">
          <div>原参考答案<LatexRenderer :content="reference" /></div>
          <div v-if="different">AI 答案<LatexRenderer :content="candidate.reference_answer" /></div>
        </div>
        <el-alert v-if="different" type="warning" :closable="false"
          title="两份答案不一致。采用后将保留原参考答案，请核对并修正解析。" />
      </template>
      <LatexEditor v-else v-model="candidate.reference_answer" label="参考答案" />
      <LatexEditor v-model="candidate.standard_solution" label="解题步骤" :rows="5" />
    </template>
    <el-alert v-if="error" :title="error" type="error" :closable="false" />
    <template #footer>
      <el-button :disabled="saving" @click="close">取消</el-button>
      <el-button v-if="!loading" :disabled="saving" @click="generate">
        {{ candidate ? '重新解题' : '重试' }}
      </el-button>
      <el-button v-if="candidate && !loading" type="primary" :loading="saving"
        :disabled="!answer || !candidate.standard_solution.trim()" @click="confirm">
        {{ forAnalysis ? '确认并分析' : persist ? '确认并保存' : '确认采用' }}
      </el-button>
    </template>
  </el-dialog>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue'
import { solveQuestion, type SolutionCandidate } from '@/api/ai.api'
import { confirmSolution, type StudyQuestion } from '@/api/study.api'
import type { QuestionDraft } from '@/types/question'
import QuestionContent from '@/components/QuestionContent.vue'
import LatexEditor from '@/components/LatexEditor/index.vue'
import LatexRenderer from '@/components/LatexRenderer/index.vue'
import { getErrorMessage } from '@/utils/error'

const props = defineProps<{
  question: StudyQuestion | QuestionDraft
  options?: string[]
  persist?: boolean
  forAnalysis?: boolean
}>()
const emit = defineEmits<{ saved: [question: StudyQuestion] }>()
const source = computed(() => 'question_json' in props.question ? props.question.question_json : props.question)
const core = computed(() => source.value.question_core)
const solution = computed(() => source.value.standard_solution)
const study = computed(() => 'question_type' in props.question ? props.question : undefined)
const reference = computed(() => study.value?.reference_answer?.trim() || '')
const choices = computed(() => props.options ?? source.value.options ?? [])
const open = ref(false)
const loading = ref(false)
const saving = ref(false)
const error = ref('')
const candidate = ref<SolutionCandidate>()
const answer = computed(() => reference.value || candidate.value?.reference_answer.trim())
const different = computed(() => candidate.value?.reference_answer.trim() !== reference.value)
let request: AbortController | undefined

let finishReview: ((accepted: boolean) => void) | undefined

function confirmForAnalysis() {
  if (open.value || !core.value.trim()) return Promise.resolve(false)
  if (solution.value?.trim()) return Promise.resolve(true)
  return new Promise<boolean>(resolve => {
    finishReview = resolve
    start()
  })
}
defineExpose({ confirmForAnalysis })

function close() {
  finishReview?.(false)
  finishReview = undefined
  request?.abort()
  request = undefined
  open.value = false
  loading.value = false
  candidate.value = undefined
  error.value = ''
}

// Import rows can be reused after splitting or merging a question.
watch([() => props.question, core, solution, reference, () => source.value.question_type, () => JSON.stringify(source.value.source_regions),
  () => study.value?.revision, () => props.question.subject, () => JSON.stringify(choices.value)],
  () => { if (open.value) close() })
onBeforeUnmount(close)

function start() {
  open.value = true
  void generate()
}

async function generate() {
  if (loading.value || saving.value) return
  const controller = new AbortController()
  request = controller
  loading.value = true
  error.value = ''
  const q = props.question
  try {
    const figures = source.value.source_regions?.flatMap(r => r.figures ?? [])
    const result = await solveQuestion({
      question_core: core.value, subject: q.subject,
      question_type: source.value.question_type || 'solution',
      ...(figures?.length ? {figures} : {}),
      options: [...choices.value], reference_answer: reference.value,
      ...('provider_name' in q && q.provider_name && q.model_name
        ? { provider_name: q.provider_name, model_name: q.model_name } : {}),
    }, controller.signal)
    if (controller.signal.aborted) return
    if (!result.reference_answer?.trim() || !result.standard_solution?.trim()) {
      throw new Error('未生成完整的答案和解析，请重试')
    }
    candidate.value = result
  } catch (e) {
    if (!controller.signal.aborted) error.value = getErrorMessage(e, '解题失败，请重试')
  } finally {
    if (!controller.signal.aborted) loading.value = false
  }
}

async function confirm() {
  const q = props.question
  const text = candidate.value?.standard_solution.trim()
  const finalAnswer = answer.value
  if (!text || !finalAnswer || loading.value || saving.value || solution.value?.trim()) return
  error.value = ''
  if (!reference.value && study.value && ['single', 'multiple'].includes(study.value.question_type)) {
    const letters = finalAnswer.toUpperCase().replace(/[,，、;；\s]/g, '')
    if (!/^[A-Z]+$/.test(letters) || [...letters].some(c => c.charCodeAt(0) - 65 >= choices.value.length)
      || (study.value.question_type === 'single' && letters.length !== 1)) {
      error.value = '请用题目中的选项字母填写参考答案'
      return
    }
  }
  if ('question_json' in q) {
    // The classic editor has a single field for the answer and reasoning.
    q.question_json.standard_solution = finalAnswer + '\n\n' + text
    finishReview?.(true)
    finishReview = undefined
  } else if (props.persist) {
    saving.value = true
    try {
      const saved = await confirmSolution(q.id, {
        revision: q.revision, reference_answer: finalAnswer, standard_solution: text,
      })
      if (props.question === q && open.value) emit('saved', saved)
    } catch (e) {
      if (props.question === q) error.value = getErrorMessage(e, '保存失败，请重试')
      return
    } finally {
      saving.value = false
    }
  } else {
    if (!reference.value) {
      q.reference_answer = finalAnswer
      q.answer_source = 'ai'
    }
    q.standard_solution = text
    q.answer_confirmed = true
  }
  close()
}
</script>

<style scoped>
.problem {
  max-height: 25vh;
  overflow: auto;
  margin-bottom: 16px;
}
.problem :deep(.renderer-preview), .answer :deep(.renderer-preview) {
  min-height: 0;
  padding: 8px 12px;
}
.answer {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));
  gap: 12px;
  margin-bottom: 16px;
}
.answer .latex-renderer { margin-top: 8px; }
.el-alert { margin-bottom: 16px; }
</style>
