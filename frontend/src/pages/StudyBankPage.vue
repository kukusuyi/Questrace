<template>
  <div class="page-shell">
    <header class="page-header">
      <div>
        <h2 class="page-title">我的题库</h2>
        <p class="page-subtitle">按学科积累题目，在每次练习中发现进步。</p>
      </div>
      <div class="actions">
        <el-button @click="router.push('/bank/import')"
          >导入 PDF／图片</el-button
        ><el-button type="primary" @click="edit()">录入题目</el-button>
      </div>
    </header>
    <el-alert v-if="error" :title="error" type="error" :closable="false" />
    <section class="paper-card panel bank-panel">
      <div class="filters bank-search">
        <SubjectPicker :model="filter" filter @change="load(0)" /><el-input
          v-model="keyword"
          placeholder="搜索题干、来源或知识点"
          aria-label="搜索题库"
          clearable
          @change="load(0)"
        /><el-select
          v-model="type"
          placeholder="全部题型"
          clearable
          @change="load(0)"
          ><el-option
            v-for="(label, value) in typeLabels"
            :key="value"
            :value="value"
            :label="label" /></el-select
        ><el-checkbox v-model="wrong" @change="load(0)">只看错题</el-checkbox>
      </div>
      <div class="actions">
        <el-button :disabled="!selected.length" @click="makePaper"
          >用已选 {{ selected.length }} 题组卷</el-button
        ><RouterLink to="/tags">管理知识点与标签</RouterLink
        ><RouterLink to="/questions">历史错题</RouterLink>
      </div>
    </section>
    <el-skeleton v-if="loading" :rows="5" animated /><el-empty
      v-else-if="!list.length"
      description="还没有符合条件的题目，导入一份学习资料开始吧。"
    />
    <article v-for="q in list" :key="q.id" class="paper-card panel">
      <div class="question-top">
        <el-checkbox
          :model-value="selected.includes(q.id)"
          @change="toggle(q.id)"
          >选择题目 {{ q.id }}</el-checkbox
        ><span class="meta-text"
          >{{ q.subject }} · {{ q.chapter || "未分章节" }} ·
          {{ typeLabels[q.question_type] }} · {{ q.max_score }} 分</span
        >
      </div>
      <QuestionContent :question="q" :image-id="q.source_image_id" :image-url="q.source_image_url"/>
      <div class="question-top">
        <span class="meta-text"
          >{{ q.collection_name }} {{ q.source_name }}
          {{ q.answer_confirmed ? "参考答案已确认" : "参考答案待确认" }}</span
        >
        <div class="actions">
          <AISolution v-if="!q.standard_solution?.trim()" :question="q" persist @saved="solutionSaved(q, $event)" />
          <el-button @click="history(q)">历次作答</el-button
          ><el-button @click="edit(q)">编辑</el-button>
        </div>
      </div>
    </article>
    <nav v-if="offset || hasNext" class="actions" aria-label="题库分页">
      <el-button :disabled="loading || !offset" @click="load(offset - pageSize)">上一页</el-button>
      <span aria-live="polite">第 {{ offset / pageSize + 1 }} 页</span>
      <el-button :disabled="loading || !hasNext" @click="load(offset + pageSize)">下一页</el-button>
    </nav>
    <el-dialog
      v-model="editor"
      title="题目编辑"
      destroy-on-close
      width="min(850px,95vw)"
      :close-on-click-modal="false"
      ><el-form label-position="top"
        ><SubjectPicker :model="draft" />
        <div class="filters">
          <el-form-item label="题型"
            ><el-select v-model="draft.question_type" @change="draft.answer_confirmed = false"
              ><el-option
                v-for="(label, value) in typeLabels"
                :key="value"
                :value="value"
                :label="label" /></el-select></el-form-item
          ><el-form-item label="题集"
            ><el-input v-model="draft.collection_name" /></el-form-item
          ><el-form-item label="分值"
            ><el-input-number
              v-model="draft.max_score"
              :min="0.5"
              :max="1000" /></el-form-item
          ><el-form-item label="难度"
            ><el-input-number
              v-model="draft.difficulty_level"
              :min="1"
              :max="5"
          /></el-form-item>
        </div>
        <LatexEditor v-model="draft.question_core" @update:model-value="draft.answer_confirmed = false" label="题干" :rows="5" />
        <QuestionStructureEditor :question="draft" :image-id="draft.source_image_id" :image-url="draft.source_image_url" @change="draft.answer_confirmed=false"/>
        <LatexEditor
          v-model="draft.reference_answer"
          @update:model-value="draft.answer_confirmed = false"
          label="参考答案"
          :placeholder="['single', 'multiple'].includes(draft.question_type) ? 'A 或 A,C' : ''"
        />
        <LatexEditor v-model="draft.standard_solution" label="解析" :rows="4"
          @update:model-value="draft.answer_confirmed = false">
          <template #actions>
            <AISolution :question="draft" />
          </template>
        </LatexEditor>
        <el-checkbox v-model="draft.answer_confirmed">
          我已核对参考答案，可以用于评分
        </el-checkbox>
        <el-form-item label="知识点（用中文逗号分隔）"
          ><el-input v-model="knowledge" /></el-form-item
        ><el-form-item label="题目来源"
          ><el-input v-model="draft.source_name" /></el-form-item></el-form
      ><el-alert
        v-if="editError"
        :title="editError"
        type="error"
        :closable="false"
      /><template #footer
        ><div class="actions editor-footer"><el-button @click="editor = false">取消</el-button
        ><el-button type="primary" :loading="saving" @click="save"
          >保存题目</el-button
        ></div></template
      ></el-dialog
    >
    <el-dialog v-model="historyOpen" title="历次作答" width="min(850px,95vw)"
      ><el-empty v-if="!records.length" description="还没有已批改的作答" />
      <article v-for="r in records" :key="r.attempt_id" class="panel">
        <RouterLink :to="`/practice/${r.attempt_id}`"
          >{{ new Date(r.created_at * 1000).toLocaleString() }} ·
          {{ verdictLabels[r.verdict] }} · {{ r.score }}/{{
            r.max_score
          }}</RouterLink
        ><LatexRenderer
          :content="r.answer.text || r.answer.choices?.join(',') || '手写作答'"
        />
        <p>{{ r.feedback }}</p>
      </article></el-dialog
    >
  </div>
</template>
<script setup lang="ts">
import QuestionStructureEditor from "@/components/QuestionStructureEditor.vue"
import QuestionContent from "@/components/QuestionContent.vue"
import AISolution from "@/components/AISolution/index.vue";
import { onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { askPracticeTitle } from "@/utils/practiceTitle";
import { ElMessage } from "element-plus";
import { useRouter } from "vue-router";
import SubjectPicker from "@/components/SubjectPicker/index.vue";
import LatexEditor from "@/components/LatexEditor/index.vue";
import LatexRenderer from "@/components/LatexRenderer/index.vue";
import {
  questions,
  saveQuestion,
  emptyQuestion,
  createPaper,
  createAttempt,
  newClientID,
  questionHistory,
  typeLabels,
  verdictLabels,
  type StudyQuestion,
} from "@/api/study.api";
import { readBankPageSize } from "@/utils/bankPageSize";
const pageSize = readBankPageSize();
const hasNext = ref(false);
let request = 0;
const router = useRouter(),
  list = ref<StudyQuestion[]>([]),
  filter = reactive({ subject_id: "", course_id: "", chapter: "" }),
  keyword = ref(""),
  type = ref(""),
  wrong = ref(false),
  offset = ref(0),
  loading = ref(false),
  error = ref(""),
  selected = ref<number[]>([]),
  editor = ref(false),
  draft = ref(emptyQuestion()),

  knowledge = ref(""),
  saving = ref(false),
  editError = ref(""),
  historyOpen = ref(false),
  records = ref<any[]>([]);
async function load(start = offset.value) {
  const version = ++request;
  loading.value = true;
  error.value = "";
  try {
    const rows = await questions({
      ...filter,
      keyword: keyword.value,
      question_type: type.value,
      wrong_only: wrong.value,
      offset: start,
      limit: pageSize + 1,
    });
    if (version !== request) return;
    if (!rows.length && start > 0) return void load(0);
    if (offset.value !== start) window.scrollTo(0, 0);
    offset.value = start;
    list.value = rows.slice(0, pageSize);
    hasNext.value = rows.length > pageSize;
  } catch (e) {
    if (version === request) error.value = String(e);
  } finally {
    if (version === request) loading.value = false;
  }
}
function toggle(id: number) {
  selected.value = selected.value.includes(id)
    ? selected.value.filter((i) => i !== id)
    : [...selected.value, id];
}
function solutionSaved(q: StudyQuestion, updated: StudyQuestion) {
  Object.assign(q, updated);
  ElMessage.success("已保存答案与解析");
}
function edit(q?: StudyQuestion) {
  draft.value = q
    ? JSON.parse(JSON.stringify(q))
    : { ...emptyQuestion(), ...filter };

  knowledge.value = draft.value.knowledge_points.join("，");
  editError.value = "";
  editor.value = true;
}
async function save() {
  saving.value = true;
  editError.value = "";
  try {

    draft.value.knowledge_points = knowledge.value
      .split(/[,，]/)
      .map((s) => s.trim())
      .filter(Boolean);
    await saveQuestion(draft.value);
    editor.value = false;
    await load();
  } catch (e) {
    editError.value = String(e);
  } finally {
    saving.value = false;
  }
}
async function makePaper() {
  try {
    const title = await askPracticeTitle();
    if (!title) return;
    const p = await createPaper({
      title,
      mode: "practice",
      question_ids: selected.value,
    });
    const attempt = await createAttempt(p.id, newClientID());
    router.push(`/practice/${attempt.id}`);
  } catch (e) {
    error.value = String(e);
  }
}
let historyRequest = 0;
async function history(q: StudyQuestion) {
  const version = ++historyRequest;
  error.value = "";
  try {
    const result = await questionHistory(q.id);
    if (version !== historyRequest) return;
    records.value = result;
    historyOpen.value = true;
  } catch (e) {
    if (version === historyRequest) error.value = String(e);
  }
}
onBeforeUnmount(() => { ++historyRequest; });
onMounted(() => load());
</script>
<style scoped>
.panel {
  padding: 16px 20px;
}
.actions,
.question-top {
  display: flex;
  gap: 12px;
  align-items: center;
  flex-wrap: wrap;
}
.page-shell { gap: 14px; }
article.panel :deep(.latex-renderer) {
  background: transparent;
  border: 0;
  box-shadow: none;
}
article.panel :deep(.renderer-preview) {
  min-height: 0;
  padding: 0;
}
article.panel :deep(.question-option) {
  grid-template-columns: 1.5em minmax(0, 1fr);
  gap: 0;
  line-height: 1.8;
  margin-top: 4px;
}
.bank-search :deep(.classification-fields) { grid-column: 1 / -1; }
.filters :deep(.el-form-item), .panel :deep(.el-checkbox),
.el-form :deep(.classification-fields .el-form-item) { margin: 0; }
.el-form :deep(.classification-fields) { margin-bottom: 16px; }
.filters .el-input-number { width: 100%; }
.editor-footer { width: 100%; justify-content: flex-end; }
.el-form > .el-checkbox {
  height: auto;
  min-height: 44px;
  margin: 0 0 12px;
  white-space: normal;
}
.question-top .meta-text { min-width: 0; overflow-wrap: anywhere; }
.bank-search > [role="alert"] { grid-column: 1 / -1; margin: 0; }
.question-top:first-child { margin-bottom: 8px; }
.question-top:last-child { margin-top: 12px; }
.question-top {
  justify-content: space-between;

}
.filters {
  display: grid;
  align-items: center;
  grid-template-columns: repeat(auto-fit, minmax(min(180px, 100%), 1fr));
  gap: 16px;
  margin-bottom: 16px;
}
.bank-panel { container-type: inline-size; }
.bank-search {
  grid-template-columns: minmax(0, 1fr) minmax(150px, 24%) auto;
  align-items: center;
}
.bank-search :deep(.el-form-item__label),
.bank-search :deep(.el-form-item__content),
.bank-search :deep(.el-checkbox) {
  height: 44px;
  align-items: center;
}
.bank-search :deep(.el-input__wrapper),
.bank-search :deep(.el-select__wrapper) {
  box-sizing: border-box;
  height: 44px;
  min-height: 44px;
  border-radius: 8px;
}
.bank-search :deep(.el-input__inner) { height: 100%; min-height: 0; }
@container (min-width: 740px) {
  .bank-search:not(:has(.classification-fields > .el-form-item:nth-child(2))) {
    grid-template-columns: minmax(200px, 1fr) minmax(240px, 1.6fr) minmax(140px, .85fr) auto;
  }
  .bank-search :deep(.classification-fields:has(> .el-form-item:only-child)) {
    grid-column: auto;
    grid-template-columns: minmax(0, 1fr);
  }
}
@container (max-width: 580px) {
  .bank-search { grid-template-columns: minmax(0, 1fr) auto; }
  .bank-search > .el-input { grid-column: 1 / -1; }
}
.actions :deep(.el-button) {
  min-height: 44px;
  margin: 0;
}
@media (max-width: 600px) {
  .panel {
    padding: 16px;
  }
  .page-header {
    flex-wrap: wrap;
  }
}
</style>
