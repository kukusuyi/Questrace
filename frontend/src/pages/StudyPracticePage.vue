<template>
  <div class="page-shell">
    <header class="page-header">
      <h2 class="page-title">练习</h2>
      <div class="actions">
        <RouterLink to="/reviews"><el-button text>历史自评复习</el-button></RouterLink>
        <RouterLink to="/bank"><el-button type="primary" plain>自选组卷</el-button></RouterLink>
      </div>
    </header>
    <el-alert v-if="error" :title="error" type="error" :closable="false" />
    <section class="paper-card panel">
      <el-form label-position="top" @submit.prevent="start">
        <div class="mode-row">
          <el-radio-group v-model="form.mode" aria-label="练习模式">
            <el-radio-button value="practice">自由练习</el-radio-button>
            <el-radio-button value="exam">模拟考试</el-radio-button>
          </el-radio-group>
          <el-input v-model="form.title" maxlength="72" clearable aria-label="试卷名称（可选）"
            :placeholder="`试卷名称（可选） · ${practiceTitle()}`" />
        </div>
        <SubjectPicker :model="form" filter />
        <div class="filters">
          <el-form-item label="选题方式"
            ><el-select v-model="form.strategy"
              ><el-option
                v-for="(label, value) in strategies"
                :key="value"
                :label="label"
                :value="value" /></el-select></el-form-item
          ><el-form-item label="题型"
            ><el-select v-model="form.question_type" clearable
              ><el-option
                v-for="(label, value) in typeLabels"
                :key="value"
                :label="label"
                :value="value" /></el-select></el-form-item
          ><el-form-item label="题集"
            ><el-input v-model="form.collection_name" clearable /></el-form-item
          ><el-form-item label="难度（0 为全部）"
            ><el-input-number
              v-model="form.difficulty_level"
              :min="0"
              :max="5" /></el-form-item
          ><el-form-item label="题数"
            ><el-input-number
              v-model="form.count"
              :min="1"
              :max="100" /></el-form-item
          ><el-form-item label="计时（分钟，0 为不限时）"
            ><el-input-number
              v-model="form.duration_minutes"
              :min="0"
              :max="1440"
          /></el-form-item>
        </div>
        <div v-if="form.strategy === 'manual'" class="manual-picker">
          <el-button type="primary" plain @click="openManual"
            >选择题目（已选 {{ manualSelected.length }} 题）</el-button
          ><span class="meta-text"
            >按当前学科、课程、章节、题型、题集、难度筛选题目，已选题目按勾选顺序组卷。</span
          >
        </div>
        <el-button class="start" type="primary" :loading="busy" native-type="submit">
          {{ form.mode === "exam" ? "开始考试" : "开始练习" }}
        </el-button>
      </el-form>
    </section>
    <section class="paper-card panel">
      <h3>练习记录</h3>
      <el-empty v-if="!sessions.length" description="暂无练习记录" />
      <div v-for="a in sessions" :key="a.id" class="row">
        <div>
          <strong>{{ a.title }}</strong>
          <p class="meta-text">
            {{ new Date(a.created_at * 1000).toLocaleString() }} ·
            {{ a.status === "draft" ? "尚未交卷" : "已交卷" }}
          </p>
        </div>
        <div class="actions">
          <el-button text @click="rename(a)">重命名</el-button>
          <el-button
            text
            type="danger"
            :loading="deletingId === a.id"
            :disabled="deletingId !== null && deletingId !== a.id"
            @click="remove(a)"
            >删除</el-button
          >
          <RouterLink :to="`/practice/${a.id}`">
            <el-button :type="a.status === 'draft' ? 'primary' : 'default'" plain>
              {{ a.status === "draft" ? "继续作答" : "查看批改" }}
            </el-button>
          </RouterLink>
        </div>
      </div>
    </section>
    <el-dialog
      v-model="manualOpen"
      title="手动勾选题目"
      width="min(860px, 95vw)"
      :close-on-click-modal="false"
    >
      <p class="meta-text manual-tip">
        按当前学科、课程、章节、题型、题集、难度加载题目（最多显示 200 题，可按关键词搜索）。确认后开始练习时按所选顺序出题。
      </p>
      <div class="manual-toolbar">
        <el-input
          v-model="manualKeyword"
          placeholder="搜索题干、来源或知识点"
          aria-label="搜索要手动勾选的题目"
          clearable
          @keyup.enter="loadManual"
          @clear="loadManual"
        /><el-button :loading="manualLoading" @click="loadManual"
          >搜索</el-button
        ><el-button :disabled="!manualList.length" @click="selectAllManual"
          >全选当前列表</el-button
        ><el-button :disabled="!manualDraft.length" @click="manualDraft = []"
          >清空</el-button
        ><span class="manual-count">已选 {{ manualDraft.length }} 题</span>
      </div>
      <el-alert
        v-if="manualError"
        :title="manualError"
        type="error"
        :closable="false"
      />
      <el-skeleton v-if="manualLoading" :rows="4" animated />
      <el-empty
        v-else-if="!manualList.length"
        description="当前筛选下没有题目，请调整筛选或关键词。"
      />
      <ul v-else class="manual-list">
        <li
          v-for="q in manualList"
          :key="q.id"
          class="manual-row"
          :class="{ selected: manualDraft.includes(q.id) }"
          @click="toggleManual(q.id)"
        >
          <el-checkbox
            :model-value="manualDraft.includes(q.id)"
            aria-label="选择题目"
            @click.stop
            @change="toggleManual(q.id)"
          />
          <div class="manual-body">
            <p class="manual-stem">{{ questionSummary(q.question_core) }}</p>
            <p class="meta-text">
              录入时间：{{ formatCreatedAt(q.created_at) }} · 掌握程度：
              <el-tag size="small" :type="masteryTagType(q.mastery_status)">{{
                formatMasteryStatus(q.mastery_status)
              }}</el-tag>
              · {{ q.subject || "未分学科"
              }}<template v-if="q.chapter"> · {{ q.chapter }}</template>
              · {{ typeLabels[q.question_type] || q.question_type }}
            </p>
          </div>
        </li>
      </ul>
      <template #footer>
        <div class="manual-footer">
          <span class="meta-text">已选 {{ manualDraft.length }} 题</span
          ><el-button @click="manualOpen = false">取消</el-button
          ><el-button type="primary" @click="confirmManual"
            >确定选择</el-button
          >
        </div>
      </template>
    </el-dialog>
  </div>
</template>
<script setup lang="ts">
import { syncState } from "@/relay";
import { watch, reactive, ref } from "vue";
import { useRoute, useRouter } from "vue-router";
import { ElMessage, ElMessageBox } from "element-plus";
import { askPracticeTitle, practiceTitle } from "@/utils/practiceTitle";
import { formatMasteryStatus } from "@/utils/format";
import { getErrorMessage } from "@/utils/error";
import SubjectPicker from "@/components/SubjectPicker/index.vue";
import {
  attempts,
  renamePaper,
  createPaper,
  createAttempt,
  deleteAttempt,
  questions,
  newClientID,
  typeLabels,
  type AttemptSummary,
  type StudyQuestion,
} from "@/api/study.api";
const route = useRoute(),
  router = useRouter(),
  error = ref(""),
  busy = ref(false),
  sessions = ref<AttemptSummary[]>([]),
  deletingId = ref<number | null>(null),
  manualOpen = ref(false),
  manualLoading = ref(false),
  manualError = ref(""),
  manualList = ref<StudyQuestion[]>([]),
  manualKeyword = ref(""),
  manualSelected = ref<number[]>([]),
  manualDraft = ref<number[]>([]),
  strategies = {
    sequential: "顺序练习",
    random: "随机练习",
    recent: "按录入时间",
    mastery: "按错题掌握程度",
    manual: "手动勾选题目",
    chapter: "章节专项",
    wrong: "错题重做",
    due: "到期复习",
    weak: "薄弱点专项",
  },
  form = reactive({
    subject_id: String(route.query.subject_id || ""),
    course_id: "",
    chapter: String(route.query.chapter || ""),
    title: "",
    strategy: String(route.query.strategy || "sequential"),
    question_type: "",
    difficulty_level: 0,
    collection_name: "",
    count: 10,
    mode: "practice",
    duration_minutes: 0,
  });
function formatCreatedAt(seconds: number) {
  if (!seconds) return "未知";
  const d = new Date(seconds * 1000);
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}
function questionSummary(text: string) {
  const clean = (text || "").replace(/\s+/g, " ").trim();
  if (!clean) return "（无题干）";
  return clean.length > 80 ? `${clean.slice(0, 80)}…` : clean;
}
function masteryTagType(status: string): "success" | "warning" | "info" {
  if (status === "mastered") return "success";
  if (status === "learning") return "warning";
  return "info";
}
function manualParams() {
  const params: Record<string, string | number> = { limit: 200 };
  if (form.subject_id) params.subject_id = form.subject_id;
  if (form.course_id) params.course_id = form.course_id;
  if (form.chapter) params.chapter = form.chapter;
  if (form.question_type) params.question_type = form.question_type;
  if (form.collection_name) params.collection_name = form.collection_name;
  if (form.difficulty_level > 0) params.difficulty_level = form.difficulty_level;
  const keyword = manualKeyword.value.trim();
  if (keyword) params.keyword = keyword;
  return params;
}
async function loadManual() {
  manualLoading.value = true;
  manualError.value = "";
  try {
    manualList.value = await questions(manualParams());
  } catch (e) {
    manualList.value = [];
    manualError.value = getErrorMessage(e, "加载题目失败，请稍后重试");
  } finally {
    manualLoading.value = false;
  }
}
async function openManual() {
  manualDraft.value = [...manualSelected.value];
  manualKeyword.value = "";
  manualOpen.value = true;
  await loadManual();
}
function toggleManual(id: number) {
  manualDraft.value = manualDraft.value.includes(id)
    ? manualDraft.value.filter((item) => item !== id)
    : [...manualDraft.value, id];
}
function selectAllManual() {
  const selected = new Set(manualDraft.value);
  manualDraft.value = [
    ...manualDraft.value,
    ...manualList.value
      .map((q) => q.id)
      .filter((id) => !selected.has(id)),
  ];
}
function confirmManual() {
  manualSelected.value = [...manualDraft.value];
  manualOpen.value = false;
}
async function rename(record: AttemptSummary) {
  try {
    const title = await askPracticeTitle(record.title, record.created_at);
    if (!title || title === record.title) return;
    const saved = await renamePaper(record.paper_id, title);
    for (const item of sessions.value) {
      if (item.paper_id === record.paper_id) item.title = saved.title;
    }
  } catch (e) {
    ElMessage.error(String(e));
  }
}
async function remove(record: AttemptSummary) {
  if (deletingId.value !== null) return;
  try {
    await ElMessageBox.confirm(
      `删除“${record.title}”后，该次作答和批改记录将被删除且无法恢复，相关题目的掌握度与复习计划会重新计算。`,
      "删除练习记录",
      { confirmButtonText: "删除", cancelButtonText: "取消", type: "warning" },
    );
  } catch {
    return;
  }
  deletingId.value = record.id;
  try {
    await deleteAttempt(record.id);
    sessions.value = sessions.value.filter((item) => item.id !== record.id);
    ElMessage.success("练习记录已删除");
  } catch (e) {
    ElMessage.error(getErrorMessage(e, "删除失败，请稍后重试"));
  } finally {
    deletingId.value = null;
  }
}
async function start() {
  if (busy.value) return;
  if (form.strategy === "manual") {
    if (!manualSelected.value.length) {
      error.value = "请先手动勾选要练习的题目";
      ElMessage.warning(error.value);
      return;
    }
    if (manualSelected.value.length > 100) {
      error.value = "一次最多选择 100 道题目";
      ElMessage.warning(error.value);
      return;
    }
  }
  busy.value = true;
  error.value = "";
  try {
    const input: Record<string, unknown> = {
      ...form,
      title: practiceTitle(form.title),
    };
    if (form.strategy === "manual") {
      input.question_ids = [...manualSelected.value];
      input.count = manualSelected.value.length;
    }
    const expected =
      form.strategy === "manual" ? manualSelected.value.length : form.count;
    const p = await createPaper(input);
    if (p.items.length < expected)
      ElMessage.info(
        `符合条件的题目不足 ${expected} 道，已按实际 ${p.items.length} 道组卷。`,
      );
    const attempt = await createAttempt(p.id, newClientID());
    router.push(`/practice/${attempt.id}`);
  } catch (e) {
    error.value = String(e);
  } finally {
    busy.value = false;
  }
}
watch(() => syncState.value?.last, async (_, __, onCleanup) => {
  let active = true;
  onCleanup(() => { active = false; });
  try {
    const rows = await attempts();
    if (active) sessions.value = rows;
  } catch (e) {
    error.value = String(e);
  }
}, { immediate: true });
</script>
<style scoped>
.panel {
  padding: 24px;
  margin-bottom: 20px;
}
.filters {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  column-gap: 16px;
}
.filters :deep(.el-input-number) { width: 100%; }
.mode-row, .actions {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 12px;
}
.mode-row {
  margin-bottom: 20px;
  justify-content: space-between;
}
.mode-row .el-input { max-width: 320px; }
.start { min-width: 160px; }
.manual-picker {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 12px;
  margin-bottom: 16px;
}
.manual-tip { margin: 0 0 8px; }
.manual-toolbar {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  margin: 12px 0;
}
.manual-toolbar .el-input { flex: 1 1 220px; min-width: 160px; }
.manual-count { margin-left: auto; color: var(--text-secondary); font-size: 13px; }
.manual-list {
  list-style: none;
  margin: 12px 0 0;
  padding: 0;
  max-height: 52dvh;
  overflow: auto;
}
.manual-row {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  padding: 10px 12px;
  margin-bottom: 8px;
  border: 1px solid var(--line);
  border-radius: 10px;
  cursor: pointer;
}
.manual-row.selected { border-color: var(--primary); background: var(--primary-soft); }
.manual-row :deep(.el-checkbox) { height: 22px; }
.manual-body { flex: 1; min-width: 0; }
.manual-stem { margin: 0 0 4px; overflow-wrap: anywhere; }
.manual-body .meta-text {
  margin: 0;
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 4px;
}
.manual-toolbar .el-button,
.manual-footer .el-button { margin: 0; }
.manual-toolbar .el-input { --el-input-height: 40px; }
.manual-footer {
  width: 100%;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 12px;
  justify-content: flex-end;
}
.manual-footer .meta-text { margin-right: auto; }
@media (max-width: 767px) {
  .manual-toolbar .el-input { --el-input-height: 44px; }
}
@media (max-width: 420px) {
  .manual-toolbar .el-input { flex-basis: 100%; }
  .manual-footer .meta-text { flex-basis: 100%; text-align: left; }
}
.actions { flex-shrink: 0; }
.row strong { overflow-wrap: anywhere; }
.panel h3 { margin: 0 0 6px; }
.row:last-child { border-bottom: none; }
@media (max-width: 860px) {
  .filters { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .row { flex-wrap: wrap; }
}
.row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 16px 0;
  border-bottom: 1px solid var(--line);
}
.row p {
  margin: 8px 0 0;
}
@media (max-width: 600px) {
  .filters { grid-template-columns: 1fr; }
  .start { width: 100%; }
  .panel {
    padding: 16px;
  }
}
</style>
