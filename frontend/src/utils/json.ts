import type { QuestionJSON } from '@/types/question'

export function createEmptyQuestionJSON(): QuestionJSON {
  return {
    question_core: '',
    standard_solution: '',
    wrong_solution: '',
  }
}

export function formatQuestionJSON(value: QuestionJSON): string {
  return JSON.stringify(value, null, 2)
}

export function parseQuestionJSON(raw: string): QuestionJSON {
  const parsed = JSON.parse(raw) as Partial<QuestionJSON>

  if (typeof parsed !== 'object' || parsed === null) {
    throw new Error('JSON 内容必须是对象。')
  }

  if (typeof parsed.question_core !== 'string') {
    throw new Error('question_core 必须是字符串。')
  }

  if (
    parsed.options !== undefined &&
    (!Array.isArray(parsed.options) ||
      !parsed.options.every((o) => typeof o === 'string'))
  ) {
    throw new Error('选项必须为字符串数组')
  }
  if (
    parsed.source_regions !== undefined &&
    (!Array.isArray(parsed.source_regions) ||
      parsed.source_regions.some(
        (r) =>
          !r ||
          !Number.isInteger(r.file_id) ||
          (r.figures !== undefined &&
            (!Array.isArray(r.figures) ||
              r.figures.some(
                (f) =>
                  !f ||
                  !(
                    f.width > 0 &&
                    f.height > 0 &&
                    f.x >= 0 &&
                    f.y >= 0 &&
                    f.x + f.width <= 1.0001 &&
                    f.y + f.height <= 1.0001
                  ),
              ))),
      ))
  ) {
    throw new Error('请核对配图区域')
  }
  return {
    question_type: parsed.question_type,
    options: parsed.options,
    source_regions: parsed.source_regions,
    question_core: parsed.question_core,
    standard_solution:
      typeof parsed.standard_solution === 'string'
        ? parsed.standard_solution
        : '',
    wrong_solution:
      typeof parsed.wrong_solution === 'string' ? parsed.wrong_solution : '',
  }
}
