import { httpDelete, httpGet, httpPost, httpPut } from "./http";
export interface Figure {
  quarter_turns?: number
  plot?: import('@/utils/functionPlot').FunctionPlot
  type: string
  x: number
  y: number
  width: number
  height: number
  option?: string
  description?: string
  labels?: string[]
}
export interface Region {
  figures?: Figure[];
  document_id: number;
  page: number;
  file_id: number;
  x: number;
  y: number;
  width: number;
  height: number;
}
export interface StudyQuestion {
  id: number;
  revision: number;
  created_at: number;
  subject_id: string;
  subject: string;
  course_id: string;
  chapter: string;
  question_core: string;
  standard_solution: string;
  question_type: string;
  options: string[];
  reference_answer: string;
  answer_source: string;
  answer_confirmed: boolean;
  max_score: number;
  difficulty_level: number;
  collection_name: string;
  source_name: string;
  source_regions: Region[];
  knowledge_points: string[];
  source_image_id?: number;
  source_image_url: string;
  mastery_status: string;
  legacy_wrong: boolean;
}
export interface Point {
  x: number;
  y: number;
  pressure: number;
}
export interface Stroke {
  points: Point[];
  color: string;
  width: number;
}
export interface InkPage {
  strokes: Stroke[];
  source_file_id?: number;
}
export interface Answer {
  text: string;
  choices: string[];
  pages: InkPage[];
  image_ids: number[];
  ink_image_ids?: number[];
  submitted_at?: number;
  confidence: string;
  hinted: boolean;
  flagged: boolean;
  submitted: boolean;
}
export interface Paper {
  id: number;
  title: string;
  mode: string;
  duration_minutes: number;
  items: StudyQuestion[];
  created_at: number;
}
export interface Grade {
  id: number;
  question_id: number;
  verdict: string;
  score: number;
  max_score: number;
  reasons: string[];
  feedback: string;
  recognized_text: string;
  evidence: string;
  source: string;
  created_at: number;
}
export interface Attempt {
  id: number;
  paper_id: number;
  revision: number;
  status: string;
  answers: Record<string, Answer>;
  elapsed_seconds: number;
  created_at: number;
  paper: Paper;
  grades: Grade[];
  grade_history: Grade[];
  conflicts: {
    id: number;
    answers: Record<string, Answer>;
    base_revision: number;
  }[];
}
export interface Job {
  id: number;
  kind: string;
  resource_id: number;
  question_id: number;
  status: string;
  attempts: number;
  error: string;
  result: Record<string, any>;
  created_at: number;
}
export interface Stat {
  name: string;
  subject_id: string;
  chapter: string;
  attempts: number;
  incorrect: number;
  partial: number;
  correct: number;
  error_rate: number;
}
export interface Report {
  attempts: number;
  pending: number;
  incorrect: number;
  partial: number;
  correct: number;
  due: number;
  reasons: Record<string, number>;
  subjects: Stat[];
  chapters: Stat[];
  knowledge: Stat[];
  trend: Stat[];
}
export interface AttemptSummary {
  id: number;
  paper_id: number;
  title: string;
  status: string;
  revision: number;
  created_at: number;
}
const base = "/api/v1/study";
export const questions = (params?: object) =>
  httpGet<StudyQuestion[]>(`${base}/questions`, params);
export const saveQuestion = (q: StudyQuestion) =>
  q.id
    ? httpPut<StudyQuestion>(`${base}/questions/${q.id}`, questionPayload(q))
    : httpPost<StudyQuestion>(`${base}/questions`, questionPayload(q));
export const confirmSolution = (
  id: number,
  input: Pick<StudyQuestion, "revision" | "reference_answer" | "standard_solution">,
) => httpPost<StudyQuestion>(`${base}/questions/${id}/confirm-solution`, input);
export const questionHistory = (id: number) =>
  httpGet<any[]>(`${base}/questions/${id}/history`);
export const renamePaper = (id: number, title: string) =>
  httpPut<{title: string}>(`${base}/papers/${id}/title`, { title });
export const createPaper = (input: object) =>
  httpPost<Paper>(
    `${base}/papers`,
    pickFields(input, [
      "title",
      "mode",
      "strategy",
      "duration_minutes",
      "question_ids",
      "subject_id",
      "course_id",
      "chapter",
      "question_type",
      "collection_name",
      "difficulty_level",
      "count",
    ]),
  );
export const attempts = () => httpGet<AttemptSummary[]>(`${base}/attempts`);
export const createAttempt = (paper_id: number, client_id: string) =>
  httpPost<Attempt>(`${base}/attempts`, { paper_id, client_id });
export const attempt = (id: number) =>
  httpGet<Attempt>(`${base}/attempts/${id}`);
export const deleteAttempt = (id: number) =>
  httpDelete<boolean>(`${base}/attempts/${id}`);
export const saveAttempt = (a: Attempt, resolve_conflict_id = 0) =>
  httpPut<Attempt>(`${base}/attempts/${a.id}`, {
    revision: a.revision,
    answers: a.answers,
    elapsed_seconds: a.elapsed_seconds,
    resolve_conflict_id,
  });
export const submit = (id: number, question_id = 0) =>
  httpPost<Attempt>(`${base}/attempts/${id}/submit`, { question_id });
export const regrade = (id: number, question_id: number) =>
  httpPost(`${base}/attempts/${id}/regrade`, { question_id });
export const correctGrade = (id: number, g: Grade) =>
  httpPut(`${base}/attempts/${id}/grades/${g.question_id}`, g);
export const jobs = (attemptID?: number) =>
  httpGet<Job[]>(`${base}/jobs`, attemptID ? { attempt_id: attemptID } : undefined);
export const retryJob = (id: number) => httpPost(`${base}/jobs/${id}/retry`);
export const documents = () => httpGet<any[]>(`${base}/documents`);
export const createDocument = (input: object) =>
  httpPost<{ id: number }>(`${base}/documents`, input);
export const report = () => httpGet<Report>(`${base}/report`);
export const emptyAnswer = (): Answer => ({
  text: "",
  choices: [],
  pages: [{ strokes: [] }],
  image_ids: [],
  confidence: "certain",
  hinted: false,
  flagged: false,
  submitted: false,
});
export const emptyQuestion = (): StudyQuestion => ({
  id: 0,
  revision: 0,
  created_at: 0,
  subject_id: "",
  subject: "",
  course_id: "",
  chapter: "",
  question_core: "",
  standard_solution: "",
  question_type: "solution",
  options: [],
  reference_answer: "",
  answer_source: "manual",
  answer_confirmed: false,
  max_score: 10,
  difficulty_level: 3,
  collection_name: "",
  source_name: "",
  source_regions: [],
  knowledge_points: [],
  source_image_url: "",
  mastery_status: "unmastered",
  legacy_wrong: false,
});
export const typeLabels: Record<string, string> = {
  single: "单选题",
  multiple: "多选题",
  fill: "填空题",
  solution: "解答题",
};
export const verdictLabels: Record<string, string> = {
  correct: "正确",
  partial: "部分正确",
  incorrect: "错误",
  pending: "待复核",
};
export const reasons = [
  "概念理解",
  "方法选择",
  "推理过程",
  "计算",
  "审题",
  "表达",
  "其他",
];
export const newClientID = () =>
  crypto.randomUUID?.() ||
  `${Date.now()}-${Math.random().toString(36).slice(2)}`;

function pickFields(input: object, keys: string[]): Record<string, unknown> {
  const record = input as Record<string, unknown>;
  return Object.fromEntries(
    keys
      .filter((key) => record[key] !== undefined)
      .map((key) => [key, record[key]]),
  );
}
export function questionPayload(q: StudyQuestion) {
  return pickFields(q, [...Object.keys(emptyQuestion()), "source_image_id"]);
}
