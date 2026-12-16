import { httpGet, httpPost } from './http'

import type {
  AIChapterListResponse,
  AIProviderListResponse,
  AIProviderModelListResponse,
  AnalyzeWrongQuestionPayload,
  AnalyzeWrongQuestionResponse,
} from '@/types/ai'
import type { OCRContext, QuestionJSON } from '@/types/question'

export function listAIModelProviders() {
  return httpGet<AIProviderListResponse>('/api/v1/ai/model-providers')
}

export function listAIChapters(subject_id = '', course_id = '') {
  return httpGet<AIChapterListResponse>('/api/v1/ai/chapters',{subject_id,course_id})
}

export function listAIProviderModels(providerName: string) {
  return httpGet<AIProviderModelListResponse>(
    `/api/v1/ai/model-providers/${encodeURIComponent(providerName)}/models`,
  )
}

export function analyzeWrongQuestion(payload: AnalyzeWrongQuestionPayload) {
  // Subject classification, chapter routing and analysis can each take 90s.
  return httpPost<AnalyzeWrongQuestionResponse>('/api/v1/ai/analyze-wrong-question', payload, { timeout: 300000 })
}

export function recognizeWrongQuestion(payload: { image_url: string; image_id: number; purpose?: 'question'|'solution' }) {
  return httpPost<QuestionJSON & OCRContext>('/api/v1/ocr/wrong-question-json', payload, { timeout: 300000 })
}

export interface SolveQuestionInput {
  figures?: import("./study.api").Figure[]
  question_core: string
  subject: string
  question_type: string
  options: string[]
  reference_answer: string
  provider_name?: string
  model_name?: string
}

export interface SolutionCandidate {
  reference_answer: string
  standard_solution: string
}

export function solveQuestion(input: SolveQuestionInput, signal: AbortSignal) {
  return httpPost<SolutionCandidate>('/api/v1/ai/solve-question', input, { timeout: 120000, signal })
}
