<template>
  <div
    v-if="data"
    class="page-shell"
    @touchstart="onPageTouchStart"
    @touchmove="onPageTouchMove"
    @touchend="onPageTouchEnd"
    @touchcancel="onPageTouchEnd"
  >
    <header class="page-header no-print">
      <div>
        <h2 class="page-title">{{ data.paper.title }}</h2>
        <p class="page-subtitle">
          {{ data.paper.mode === "exam" ? "模拟考试" : "自由练习" }} · 已用
          {{ Math.floor(data.elapsed_seconds / 60) }} 分
          {{ data.elapsed_seconds % 60 }} 秒<span
            v-if="data.paper.duration_minutes"
          >
            ／ {{ data.paper.duration_minutes }} 分钟</span
          >
          · {{ saveStatus }}
        </p>
      </div>
      <div class="actions">
        <el-button @click="whole = !whole">{{
          whole ? "逐题模式" : "整卷模式"
        }}</el-button
        ><el-button @click="printPaper">打印试卷</el-button
        ><el-button
          v-if="data.status === 'draft'"
          type="primary"
          :loading="busy"
          @click="finish()"
          >交卷并批改</el-button
        ><el-button @click="router.replace('/practice')">返回</el-button>
      </div>
    </header>
    <el-alert
      v-if="error"
      :title="error"
      type="error"
      :closable="false"
    /><el-alert
      v-if="timedOut && data.status === 'draft'"
      title="答题时间已到，请确认交卷。当前答案已保留。"
      type="warning"
      :closable="false"
    />
    <p class="touch-hint no-print" role="note">
      <strong>触屏提示：</strong>手写区单指用于书写 / 擦除，不滚动页面；需要上下滚动页面时请<strong
        >双指上下滑动</strong
      >。
    </p>
    <section v-if="localRecovery" class="paper-card panel no-print">
      <p>发现尚未同步的本机草稿，请选择要继续的版本。</p>
      <div class="actions">
        <el-button @click="restoreLocal">恢复本机草稿</el-button
        ><el-button @click="discardLocal">使用服务器版本</el-button>
      </div>
    </section>
    <section v-if="data.conflicts.length" class="paper-card panel no-print">
      <h3>发现其他设备的作答版本</h3>
      <p>
        当前显示服务器版本。选择一个版本继续，原始版本会保留在冲突记录中。若原作答已交卷，采用传入版本会创建一份新练习。
      </p>
      <div v-for="c in data.conflicts" :key="c.id" class="actions">
        <span>本机提交版本 {{ c.id }}</span
        ><el-button :disabled="busy || !!localRecovery" @click="resolve(c.id, true)">采用这个版本</el-button
        ><el-button :disabled="busy || !!localRecovery" @click="resolve(c.id, false)">继续服务器版本</el-button>
      </div>
    </section>
    <div v-if="progress" class="grade-progress no-print" role="status"
         :class="{ warning: delayed || (!pending.length && failedCount) }">
      <span>{{ progress }}</span>
      <el-progress v-if="!delayed && (submitting || pending.length)" :percentage="100"
        indeterminate :duration="2" :show-text="false" :stroke-width="4" />
    </div>
    <nav class="answer-card no-print" aria-label="答题卡">
      <el-button v-if="data.paper.items.length > 5" :aria-expanded="expanded" @click="expanded = !expanded">
        {{ expanded ? "收起答题卡" : "全部 " + data.paper.items.length + " 题" }}
      </el-button>
      <el-button
        v-for="(q, i) in numberedItems"
        :key="q.id"
        :type="numberStart + i === current ? 'primary' : 'default'"
        @click="
          current = numberStart + i;
          expanded = false;
          whole = false;
        "
        >{{ numberStart + i + 1 }}{{ answer(q.id).flagged ? " · 待查" : ""
        }}{{ grading(q.id) ? " · 批改中" : gradeJob(q.id)?.status === "failed" ? " · 失败" : hasAnswer(q.id) ? " ✓" : "" }}</el-button
      >
    </nav>
    <section v-if="whole && sheets.length" class="source-sheets">
      <article
        v-for="sheet in sheets"
        :key="sheet.file_id"
        class="paper-card question-paper"
      >
        <div class="actions no-print">
          <strong>原卷第 {{ sheet.page }} 页</strong
          ><label
            >当前笔迹归属
            <el-select
              :model-value="sheetOwner(sheet.file_id)"
              @update:model-value="
                (v: number) => (sheetSelected[sheet.file_id] = v)
              "
              style="width: 180px"
              ><el-option
                v-for="id in sheet.questions"
                :key="id"
                :value="id"
                :label="`第 ${data.paper.items.findIndex((q) => q.id === id) + 1} 题`" /></el-select
          ></label>
        </div>
        <StudyInk
          :key="`${sheet.file_id}:${sheetOwner(sheet.file_id)}`"
          :model-value="sheetInk(sheet.file_id)"
          :background-u-r-l="fileURLs[sheet.file_id]"
          :other-strokes="otherInk(sheet.file_id)"
          :readonly="locked(sheetOwner(sheet.file_id))"
          @update:model-value="(v) => updateSheet(sheet.file_id, v)"
        />
      </article>
    </section>
    <article
      v-for="(q, i) in visibleQuestions"
      :key="q.id"
      class="paper-card question-paper"
      :class="{ split: !whole }"
    >
      <section class="question-pane">
        <p class="meta-text">
          第 {{ data.paper.items.indexOf(q) + 1 }} 题 ·
          {{ typeLabels[q.question_type] }} · {{ q.max_score }} 分
        </p>
        <QuestionContent :question="q" :image-id="q.source_image_id" :image-url="q.source_image_url" :files="fileURLs" />
        <details v-if="q.source_image_url" class="no-print"><summary>查看原图</summary><img class="source" :src="q.source_image_url" alt="题目原图"/></details>
        <details v-if="q.source_regions.length" class="no-print">
          <summary>来源与关联页面</summary>
          <p v-for="r in q.source_regions" :key="`${r.file_id}-${r.page}`">
            资料 {{ r.document_id }} · 第 {{ r.page }} 页 · 区域
            {{ r.x.toFixed(2) }},{{ r.y.toFixed(2) }}
          </p>
        </details>
      </section>
      <section class="answer-pane">
        <div
          v-if="['single', 'multiple'].includes(q.question_type)"
          class="actions"
        >
          <el-checkbox
            v-for="(_, oi) in q.options"
            :key="oi"
            :model-value="
              answer(q.id).choices.includes(String.fromCharCode(65 + oi))
            "
            :disabled="locked(q.id)"
            @change="toggleChoice(q, oi)"
            >{{ String.fromCharCode(65 + oi) }}</el-checkbox
          >
        </div>
        <el-form-item label="文字答案"
          ><el-input
            v-model="answer(q.id).text"
            type="textarea"
            :rows="4"
            :disabled="locked(q.id)"
            @input="changed"
        /></el-form-item>
        <div class="actions no-print">
          <label
            >把握程度
            <el-select
              v-model="answer(q.id).confidence"
              :disabled="locked(q.id)"
              @change="changed"
              style="width: 120px"
              ><el-option label="确定" value="certain" /><el-option
                label="不确定"
                value="unsure" /><el-option
                label="猜的"
                value="guess" /></el-select></label
          ><el-checkbox
            v-model="answer(q.id).flagged"
            :disabled="locked(q.id)"
            @change="changed"
            >标记疑问</el-checkbox
          >
        </div>
        <StudyInk
          v-for="(page, pi) in whole && q.source_regions.some(r=>r.document_id>0)
            ? []
            : answer(q.id).pages"
          :background-u-r-l="
            whole && page.source_file_id ? fileURLs[page.source_file_id] : undefined
          "
          :key="pi"
          :ref="(el) => setInk(q.id, pi, el)"
          :model-value="page"
          :readonly="locked(q.id)"
          @update:model-value="
            (v) => {
              answer(q.id).pages[pi] = v;
              changed();
            }
          "
        />
        <div class="actions no-print">
          <el-button
            v-if="!locked(q.id)"
            @click="
              answer(q.id).pages.push({ strokes: [] });
              changed();
            "
            >增加手写页</el-button
          ><label v-if="!locked(q.id)"
            >上传作答图片
            <input
              type="file"
              accept="image/*"
              multiple
              @change="(e) => attach(q.id, e)" /></label
          ><span v-if="answer(q.id).image_ids.length"
            >已附 {{ answer(q.id).image_ids.length }} 张作答图片</span
          ><el-button
            v-if="data.paper.mode === 'practice' && !locked(q.id)"
            :loading="busy"
            @click="finish(q.id)"
            >提交本题</el-button
          >
        </div>
        <div v-if="gradeJob(q.id)?.status === 'failed' && !sending.has(q.id)" class="actions grade-error no-print">
          <span role="alert">{{ gradeJob(q.id)!.error || "批改失败" }}</span>
          <el-button :disabled="busy" @click="requestGrade(q.id, gradeJob(q.id))">
            重试批改
          </el-button>
        </div>
        <p
          v-else-if="grading(q.id) || (!grade(q.id) && answer(q.id).submitted)"
          role="status"
        >
          {{ sending.has(q.id) ? "正在提交批改请求" : gradeJob(q.id)?.status === "running" ? "批改中…" : "等待批改" }}
        </p>
        <section v-if="grade(q.id)" class="feedback" :aria-busy="grading(q.id)">
          <h3>
            <small v-if="grading(q.id) || gradeJob(q.id)?.status === 'failed'">上次结果 · </small>
            {{ verdictLabels[grade(q.id)!.verdict] }}
            <template v-if="grade(q.id)!.verdict !== 'pending'">
              · {{ grade(q.id)!.score }} / {{ grade(q.id)!.max_score }}
            </template>
          </h3>
          <p>{{ grade(q.id)!.feedback }}</p>
          <p v-if="grade(q.id)!.evidence">依据：{{ grade(q.id)!.evidence }}</p>
          <p>{{ grade(q.id)!.reasons?.join("、") }}</p>
          <details>
            <summary>查看识别文本和参考解答</summary>
            <h4>识别文本</h4>
            <LatexRenderer
              :content="grade(q.id)!.recognized_text || '无识别文本'"
            />
            <h4>参考答案</h4>
            <LatexRenderer
              :content="q.reference_answer || '未提供'"
            /><LatexRenderer :content="q.standard_solution" />
          </details>
          <div class="actions no-print">
            <el-button :disabled="busy || grading(q.id)" @click="editGrade(grade(q.id)!)">修正批改</el-button
            ><el-button
              v-if="taskList && !grading(q.id) && gradeJob(q.id)?.status !== 'failed'"
              type="primary" plain :disabled="busy"
              @click="requestGrade(q.id)"
              >重新批改</el-button>
            <el-button v-else-if="grading(q.id)" loading disabled>
              {{ sending.has(q.id) ? "正在提交" : gradeJob(q.id)?.status === "running" ? "批改中" : "排队中" }}
            </el-button>
          </div>
          <details>
            <summary>批改历史</summary>
            <p
              v-for="g in data.grade_history.filter(
                (g) => g.question_id === q.id,
              )"
              :key="g.id"
            >
              {{ new Date(g.created_at * 1000).toLocaleString() }} ·
              {{
                g.source === "manual"
                  ? "人工修正"
                  : g.source === "rule"
                    ? "答案核对"
                    : "AI"
              }}
              · {{ verdictLabels[g.verdict] }}
              <template v-if="g.verdict !== 'pending'">{{ g.score }}/{{ g.max_score }}</template>
            </p>
          </details>
        </section>
      </section>
    </article>
    <section class="print-only">
      <h1>{{ data.paper.title }}</h1>
      <p>
        {{
          data.paper.duration_minutes
            ? `考试时间：${data.paper.duration_minutes} 分钟 · `
            : ""
        }}共 {{ data.paper.items.length }} 题
      </p>
      <article
        v-for="(q, qi) in data.paper.items"
        :key="q.id"
        class="print-sheet"
      >
        <h3>第 {{ qi + 1 }} 题（{{ q.max_score }} 分）</h3>
        <QuestionContent :question="q" :image-id="q.source_image_id" :image-url="q.source_image_url" :files="fileURLs" />
        <div
          :style="{
            minHeight: q.question_type === 'solution' ? '250px' : '60px',
          }"
        >
          答：
        </div>
      </article>
    </section>
    <footer v-if="!whole" class="actions no-print">
      <el-button :disabled="current === 0" @click="current--">上一题</el-button
      ><span>{{ current + 1 }} / {{ data.paper.items.length }}</span
      ><el-button
        :disabled="current >= data.paper.items.length - 1"
        @click="current++"
        >下一题</el-button
      >
    </footer>
    <el-dialog v-model="correctionOpen" title="修正批改" width="min(650px,95vw)"
      ><el-form v-if="correction" label-position="top"
        ><el-form-item label="判定"
          ><el-select v-model="correction.verdict"
            ><el-option
              v-for="(label, value) in verdictLabels"
              :key="value"
              :value="value"
              :label="label" /></el-select></el-form-item
        ><el-form-item label="得分"
          ><el-input-number
            v-model="correction.score"
            :min="0"
            :max="correction.max_score" /></el-form-item
        ><el-form-item label="错因"
          ><el-select v-model="correction.reasons" multiple
            ><el-option
              v-for="r in reasons"
              :key="r"
              :value="r"
              :label="r" /></el-select></el-form-item
        ><el-form-item label="识别文本"
          ><el-input
            v-model="correction.recognized_text"
            type="textarea" /></el-form-item
        ><el-form-item label="说明与改进建议"
          ><el-input
            v-model="correction.feedback"
            type="textarea" /></el-form-item></el-form
      ><template #footer
        ><el-button :loading="busy" type="primary" @click="saveCorrection"
          >保存并更新统计</el-button
        ></template
      ></el-dialog
    >
  </div>
  <el-alert
    v-else-if="error"
    :title="error"
    type="error"
    :closable="false"
  /><el-skeleton v-else :rows="8" animated />
</template>
<script setup lang="ts">
import QuestionContent from "@/components/QuestionContent.vue"
import { isRelay } from "@/relay";
import { computed, onMounted, onUnmounted, ref } from "vue";
import { onBeforeRouteLeave, useRoute, useRouter } from "vue-router";
import { ElMessage, ElMessageBox } from "element-plus";
import LatexRenderer from "@/components/LatexRenderer/index.vue";
import StudyInk from "@/components/StudyInk/index.vue";
import { useAuthStore } from "@/stores/auth.store";
import { uploadImage } from "@/api/file.api";
import { httpGet } from "@/api/http";
import {
  attempt,
  saveAttempt,
  submit,
  regrade,
  retryJob,
  correctGrade,
  jobs,
  emptyAnswer,
  typeLabels,
  verdictLabels,
  reasons,
  type Attempt,
  type StudyQuestion,
  type Grade,
  type Job,
} from "@/api/study.api";
const route = useRoute(),
  router = useRouter(),
  data = ref<Attempt>(),
  current = ref(0),
  expanded = ref(false),
  whole = ref(false),
  busy = ref(false),
  error = ref(""),
  saveStatus = ref("正在加载"),
  localRecovery = ref<Attempt>(),
  taskList = ref<Job[]>(),
  correctionOpen = ref(false),
  correction = ref<Grade>(),
  ink = new Map<string, InstanceType<typeof StudyInk>>(),
  key = `questrace:study:${location.origin}:${useAuthStore().authUser?.user_id}:${route.params.id}`;
let disposed = false,
  dirty = false,
  saving = false,
  saveTimer: ReturnType<typeof setTimeout> | undefined,
  timer: ReturnType<typeof setInterval> | undefined,
  poll: ReturnType<typeof setInterval> | undefined;
const fileURLs = ref<Record<number, string>>({}),
  sheetSelected = ref<Record<number, number>>({});
const numberStart = computed(() => {
  const count = data.value?.paper.items.length ?? 0;
  return expanded.value ? 0 : Math.max(0, Math.min(current.value - 2, count - 5));
});
const numberedItems = computed(() => {
  const items = data.value?.paper.items ?? [];
  return expanded.value ? items : items.slice(numberStart.value, numberStart.value + 5);
});
const sheets = computed(() => {
  const map = new Map<
    number,
    { file_id: number; page: number; questions: number[] }
  >();
  for (const q of data.value?.paper.items || [])
    for (const r of q.source_regions) {
      if(!r.document_id)continue
      const sheet = map.get(r.file_id) || {
        file_id: r.file_id,
        page: r.page,
        questions: [],
      };
      if (!sheet.questions.includes(q.id)) sheet.questions.push(q.id);
      map.set(r.file_id, sheet);
    }
  return [...map.values()];
});
function sheetOwner(fid: number) {
  return (
    sheetSelected.value[fid] ||
    sheets.value.find((s) => s.file_id === fid)!.questions[0]
  );
}
function sheetInk(fid: number) {
  const a = answer(sheetOwner(fid));
  let p = a.pages.find((p) => p.source_file_id === fid);
  if (!p) {
    p = { strokes: [], source_file_id: fid };
    a.pages.push(p);
  }
  return p;
}
function otherInk(fid: number) {
  return sheets.value
    .find((s) => s.file_id === fid)!
    .questions.filter((id) => id !== sheetOwner(fid))
    .flatMap((id) =>
      answer(id)
        .pages.filter((p) => p.source_file_id === fid)
        .flatMap((p) => p.strokes),
    );
}
function updateSheet(fid: number, page: import("@/api/study.api").InkPage) {
  const a = answer(sheetOwner(fid)),
    i = a.pages.findIndex((p) => p.source_file_id === fid);
  a.pages[i] = page;
  changed();
}
const visibleQuestions = computed(() =>
    data.value
      ? (whole.value
          ? data.value.paper.items
          : [data.value.paper.items[current.value]]
        ).filter(Boolean)
      : [],
  ),
  timedOut = computed(
    () =>
      !!data.value?.paper.duration_minutes &&
      data.value.elapsed_seconds >= data.value.paper.duration_minutes * 60,
  );
function answer(id: number) {
  if (!data.value!.answers[id]) {
    // Original sheets get their own ink page only when the user opens whole-paper mode.
    data.value!.answers[id] = emptyAnswer();
  }
  return data.value!.answers[id];
}
function locked(id: number) {
  return !!localRecovery.value || data.value!.status !== "draft" || answer(id).submitted;
}
function grade(id: number) {
  return data.value?.grades.find((g) => g.question_id === id);
}
function gradeJob(id: number) {
  // Jobs arrive newest first. A newer job supersedes any older failure.
  return taskList.value?.find(
    (j) =>
      j.kind === "grade" &&
      j.resource_id === data.value?.id &&
      j.question_id === id,
  );
}
const sending = ref(new Set<number>()), submitting = ref(false), delayed = ref(false);
const pending = computed(() => data.value?.paper.items.filter(q =>
  grading(q.id) || (locked(q.id) && !grade(q.id) && gradeJob(q.id)?.status !== "failed")
) ?? []);
const failedCount = computed(() => data.value?.paper.items.filter(q =>
  !sending.value.has(q.id) && gradeJob(q.id)?.status === "failed"
).length ?? 0);
const progress = computed(() => {
  if (submitting.value) return "正在提交答案";
  if (sending.value.size) return "正在提交批改请求";
  if (delayed.value) return "暂时无法更新批改进度，正在重连";
  const remaining = pending.value.length;
  const running = pending.value.some(q => gradeJob(q.id)?.status === "running");
  return [
    remaining ? (running ? "正在批改" : "等待批改") : "",
    remaining ? `剩余 ${remaining} 题` : "",
    failedCount.value ? `${failedCount.value} 题批改失败` : "",
  ].filter(Boolean).join(" · ");
});
function grading(id: number) {
  if (sending.value.has(id)) return true;
  const status = gradeJob(id)?.status;
  return status === "pending" || status === "running";
}
function hasAnswer(id: number) {
  const a = answer(id);
  return !!(
    a.text ||
    a.choices.length ||
    a.image_ids.length ||
    a.pages.some((p) => p.strokes.length)
  );
}
function setInk(id: number, page: number, el: any) {
  const k = `${id}:${page}`;
  if (el) ink.set(k, el);
  else ink.delete(k);
}
function backup() {
  if (!data.value) return;
  try {
    localStorage.setItem(key, JSON.stringify(data.value));
  } catch {
    error.value = "本机存储空间不足，请立即联网保存或导出作答。";
  }
}
function changed() {
  dirty = true;
  backup();
  saveStatus.value = "本机草稿已保存";
  if (saveTimer) clearTimeout(saveTimer);
  saveTimer = setTimeout(() => void persist(), 1000);
}
async function persist() {
  if (
    !data.value ||
    !dirty ||
    saving ||
    localRecovery.value ||
    data.value.conflicts.length ||
    data.value.status !== "draft"
  )
    return;
  saving = true;
  const snapshot = JSON.parse(JSON.stringify(data.value)) as Attempt;
  dirty = false;
  try {
    const result = await saveAttempt(snapshot);
    if (disposed) return;
    if (!dirty) {
      data.value = result;
      saveStatus.value = result.conflicts.length
        ? "存在多设备冲突"
        : (isRelay.value ? "已保存到电脑" : "已同步保存");
      if (!result.conflicts.length) localStorage.removeItem(key);
    } else {
      data.value.revision = result.revision;
      backup();
    }
  } catch {
    dirty = true;
    saveStatus.value = "已保留本机草稿，联网后自动重试";
  } finally {
    saving = false;
  }
}
function restoreLocal() {
  if (!localRecovery.value || !data.value) return;
  data.value.answers = localRecovery.value.answers;
  data.value.elapsed_seconds = localRecovery.value.elapsed_seconds;
  localRecovery.value = undefined;
  changed();
}
function discardLocal() {
  localRecovery.value = undefined;
  localStorage.removeItem(key);
}
async function resolve(id: number, useIncoming: boolean) {
  if (!data.value || busy.value || localRecovery.value) return;
  const conflict = data.value.conflicts.find((c) => c.id === id);
  if (!conflict) return;
  busy.value = true;
  error.value = "";
  try {
    // Do not replace the visible answers unless the server accepts the choice.
    const candidate = useIncoming
      ? { ...data.value, answers: conflict.answers }
      : data.value;
    const result = await saveAttempt(candidate, id);
    if (disposed) return;
    dirty = false;
    localStorage.removeItem(key);
    if (result.id !== Number(route.params.id)) {
      await router.replace(`/practice/${result.id}`);
    } else {
      data.value = result;
    }
  } catch (e) {
    error.value = String(e);
  } finally {
    busy.value = false;
  }
}
function toggleChoice(q: StudyQuestion, i: number) {
  const v = String.fromCharCode(65 + i),
    a = answer(q.id);
  a.choices =
    q.question_type === "single"
      ? [v]
      : a.choices.includes(v)
        ? a.choices.filter((s) => s !== v)
        : [...a.choices, v];
  changed();
}
async function attach(id: number, e: Event) {
  try {
    for (const file of Array.from((e.target as HTMLInputElement).files || [])) {
      const result = await uploadImage(file);
      answer(id).image_ids.push(result.image_id);
    }
    changed();
  } catch (e) {
    error.value = String(e);
  }
}
async function finish(id = 0) {
  if (!data.value) return;
  try {
    if (!id)
      await ElMessageBox.confirm(
        "交卷后将保存本次答案并开始批改。",
        "确认交卷",
        { confirmButtonText: "交卷", cancelButtonText: "继续答题" },
      );
    busy.value = true;
    submitting.value = true;
    error.value = "";
    if (saving) throw Error("正在保存，请稍后再提交");
    await persist();
    if (dirty || data.value.conflicts.length || localRecovery.value)
      throw Error("请先完成同步并处理草稿或冲突");
    for (const q of data.value.paper.items) {
      if ((id && q.id !== id) || locked(q.id)) continue;
      const a = answer(q.id);
      a.ink_image_ids = [];
      for (let pi = 0; pi < a.pages.length; pi++) {
        if (!a.pages[pi].strokes.length) continue;
        const blob = await renderInk(a.pages[pi]);
        const result = await uploadImage(
          new File([blob], `answer-${q.id}-${pi}.png`, { type: "image/png" }),
        );
        a.ink_image_ids.push(result.image_id);
      }
    }
    dirty = true;
    await persist();
    if (dirty) throw Error("答案尚未同步，请恢复连接后重试");
    data.value = await submit(data.value.id, id);
    saveStatus.value = "答案已提交";
    if (!pending.value.length) ElMessage.success("批改完成");
    localStorage.removeItem(key);
  } catch (e) {
    if (e !== "cancel" && e !== "close") error.value = String(e);
  } finally {
    busy.value = false;
    submitting.value = false;
  }
}
async function renderInk(page: import("@/api/study.api").InkPage) {
  const c = document.createElement("canvas");
  c.width = 1000;
  c.height = 900;
  let source: HTMLImageElement | undefined;
  const url = page.source_file_id && fileURLs.value[page.source_file_id];
  if (url) {
    source = await new Promise<HTMLImageElement | undefined>((resolve) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => resolve(undefined);
      image.src = url;
    });
    if (source)
      c.height = Math.round((1000 * source.naturalHeight) / source.naturalWidth);
  }
  const ctx = c.getContext("2d")!;
  ctx.fillStyle = "white";
  ctx.fillRect(0, 0, c.width, c.height);
  if (source) ctx.drawImage(source, 0, 0, c.width, c.height);
  for (const s of page.strokes) {
    ctx.strokeStyle = s.color;
    ctx.lineWidth = s.width;
    ctx.lineCap = "round";
    ctx.beginPath();
    s.points.forEach((p, i) => {
      if (i) ctx.lineTo(p.x * 1000, p.y * c.height);
      else ctx.moveTo(p.x * 1000, p.y * c.height);
      if (s.points.length === 1)
        ctx.lineTo(p.x * 1000 + 0.1, p.y * c.height + 0.1);
    });
    ctx.stroke();
  }
  return new Promise<Blob>((resolve, reject) =>
    c.toBlob(
      (b) => (b ? resolve(b) : reject(Error("无法生成答题图片"))),
      "image/png",
    ),
  );
}
let refreshing = false, generation = 0;
async function refresh() {
  if (!data.value || busy.value || refreshing || sending.value.size) return;
  refreshing = true;
  const current = data.value, token = generation;
  const wasPending = pending.value.length > 0;
  try {
    // Read jobs first so a completed task cannot be paired with its previous grade.
    const tasks = await jobs(current.id);
    const latest = await attempt(current.id);
    if (token !== generation || busy.value || current !== data.value) return;
    if (current.status === "draft" && latest.revision !== current.revision) return;
    if (dirty || saving) {
      current.grades = latest.grades;
      current.grade_history = latest.grade_history;
    } else {
      if (latest.status === "draft")
        latest.elapsed_seconds = Math.max(current.elapsed_seconds, latest.elapsed_seconds);
      data.value = latest;
    }
    taskList.value = tasks;
    delayed.value = false;
    if (wasPending && !pending.value.length && !failedCount.value)
      ElMessage.success("批改完成");
  } catch {
    if (wasPending && token === generation) delayed.value = true;
  } finally {
    refreshing = false;
  }
}
async function requestGrade(id: number, failed?: Job) {
  if (!data.value || busy.value || grading(id)) return;
  generation++;
  sending.value.add(id);
  try {
    if (failed) await retryJob(failed.id);
    else await regrade(data.value.id, id);
    const job = gradeJob(id);
    if (job) job.status = "pending";
    else taskList.value?.unshift({
      id: 0, kind: "grade", resource_id: data.value.id, question_id: id,
      status: "pending", error: "", attempts: 0, result: {}, created_at: 0,
    });
    error.value = "";
  } catch (e) {
    ElMessage.error(String(e));
  } finally {
    sending.value.delete(id);
  }
  await refresh();
}
function editGrade(g: Grade) {
  correction.value = JSON.parse(JSON.stringify(g));
  correctionOpen.value = true;
}
async function saveCorrection() {
  if (!correction.value) return;
  busy.value = true;
  try {
    await correctGrade(data.value!.id, correction.value);
    correctionOpen.value = false;
    data.value = await attempt(data.value!.id);
  } catch (e) {
    error.value = String(e);
  } finally {
    busy.value = false;
  }
}
async function printPaper() {
  const images = Array.from(document.querySelectorAll<HTMLImageElement>(".print-sheet img"));
  try {
    await Promise.all(images.map(img => img.decode()));
  } catch {
    error.value = "配图加载失败，请刷新后重试";
    return;
  }
  await new Promise<void>((r) => requestAnimationFrame(() => r()));
  window.print();
}
let pageTouchManaged = false,
  pageTouchY: number | null = null;
function touchAvgY(touches: TouchList) {
  let sum = 0;
  for (let i = 0; i < touches.length; i++) sum += touches[i].clientY;
  return sum / touches.length;
}
function isEditableTouchTarget(target: EventTarget | null) {
  const el = target as Element | null;
  if (!el || typeof el.closest !== "function") return false;
  return !!el.closest(
    'input, textarea, select, [contenteditable="true"], .el-select, .el-input-number',
  );
}
function onPageTouchStart(e: TouchEvent) {
  const el = e.target as Element | null;
  pageTouchManaged =
    !!data.value &&
    e.touches.length > 0 &&
    !isEditableTouchTarget(e.target) &&
    !(el && typeof el.closest === "function" && el.closest(".ink-shell"));
  pageTouchY =
    pageTouchManaged && e.touches.length >= 2 ? touchAvgY(e.touches) : null;
}
function onPageTouchMove(e: TouchEvent) {
  if (!pageTouchManaged) return;
  if (e.touches.length >= 2) {
    // 双指上下滑动：按两个触点平均 Y 的位移滚动页面。
    if (e.cancelable) e.preventDefault();
    const y = touchAvgY(e.touches);
    if (pageTouchY !== null) {
      const dy = y - pageTouchY;
      if (dy) window.scrollBy(0, -dy);
    }
    pageTouchY = y;
    return;
  }
  if (e.touches.length === 1) {
    // 单指只用于书写 / 擦除，不滚动页面。
    if (e.cancelable) e.preventDefault();
    pageTouchY = null;
  }
}
function onPageTouchEnd(e: TouchEvent) {
  if (e.touches.length < 2) pageTouchY = null;
  if (e.touches.length === 0) pageTouchManaged = false;
}
function leave(e: BeforeUnloadEvent) {
  if (dirty) {
    backup();
    e.preventDefault();
    e.returnValue = "";
  }
}
onBeforeRouteLeave(async () => {
  await persist();
  if (dirty) {
    backup();
    try {
      await ElMessageBox.confirm(
        "答案已保留在本机，返回本次练习可继续。",
        "尚未同步",
        { confirmButtonText: "保留并离开", cancelButtonText: "继续答题" },
      );
    } catch {
      return false;
    }
  }
});
onMounted(async () => {
  try {
    const loaded = await attempt(Number(route.params.id));
    if (disposed) return;
    data.value = loaded;
    for (const q of data.value.paper.items) answer(q.id);
    const raw = localStorage.getItem(key);
    if (raw && data.value.status === "draft") {
      const saved = JSON.parse(raw) as Attempt;
      if (JSON.stringify(saved.answers) !== JSON.stringify(data.value.answers))
        localRecovery.value = saved;
    }
    for (const q of data.value.paper.items) {
      for (const r of q.source_regions) {
        if (!(r.file_id in fileURLs.value)) {
          try {
            const file = await httpGet<{ url: string }>(
              `/api/v1/study/files/${r.file_id}`,
            );
            if (disposed) return;
            fileURLs.value[r.file_id] = file.url;
          } catch {
            if (disposed) return;
            fileURLs.value[r.file_id] = "";
            error.value = "部分原页加载失败，笔迹仍会单独保存。";
          }
        }
      }
    }
    saveStatus.value = (isRelay.value ? "已保存到电脑" : "已同步保存");
    timer = setInterval(() => {
      if (data.value?.status === "draft" && !localRecovery.value && !busy.value && !document.hidden) {
        data.value.elapsed_seconds++;
        if (data.value.elapsed_seconds % 10 === 0) {
          dirty = true;
          backup();
          void persist();
        }
      }
    }, 1000);
    poll = setInterval(() => {
      void persist();
      void refresh();
    }, 3000);
    window.addEventListener("beforeunload", leave);
    taskList.value = await jobs(data.value.id);
  } catch (e) {
    error.value = String(e);
  }
});
onUnmounted(() => {
  disposed = true;
  generation++;
  if (dirty) backup();
  clearInterval(timer);
  clearInterval(poll);
  clearTimeout(saveTimer);
  window.removeEventListener("beforeunload", leave);
});
</script>
<style scoped>
.print-only {
  display: none;
}
.question-pane :deep(.latex-renderer) {
  border: 0;
  background: transparent;
}
.question-pane :deep(.renderer-preview) {
  padding: 0;
  min-height: 0;
}
.actions,
.answer-card {
  display: flex;
  gap: 12px;
  align-items: center;
  flex-wrap: wrap;
}
.actions :deep(.el-checkbox) { margin: 0; }
.feedback .actions {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(128px, 100%), 1fr));
  margin: 16px 0;
}
.feedback .actions .el-button { width: 100%; }
footer.actions { justify-content: center; }
.actions .el-button,
.answer-card .el-button {
  min-height: 44px;
  margin: 0;
}
.answer-card {
  gap: 8px;
}
.question-paper {
  padding: 24px;
  margin: 0;
  break-after: page;
}
.split {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  gap: 28px;
}
.question-pane,
.answer-pane {
  min-width: 0;
}
.source {
  max-width: 100%;
  max-height: 500px;
  object-fit: contain;
}
.answer-pane > * + * {
  margin-top: 16px;
}
.grade-progress, .grade-error {
  padding: 12px 16px;
  border-radius: 12px;
  font-weight: 600;
  overflow-wrap: anywhere;
}
.grade-progress {
  position: sticky;
  top: 8px;
  z-index: 4;
  background: var(--el-color-primary-light-9);
  color: var(--el-text-color-primary);
  box-shadow: 0 2px 10px rgb(0 0 0 / 8%);
}
.grade-progress .el-progress { margin-top: 8px; }
.grade-error, .grade-progress.warning {
  background: var(--el-color-danger-light-9);
  color: var(--el-text-color-primary);
  border-inline-start: 4px solid var(--el-color-danger);
}
.feedback[aria-busy="true"] {
  background: var(--el-fill-color-light);
}
.feedback {
  background: var(--primary-soft);
  padding: 20px;
  border-radius: 12px;
}
.panel {
  padding: 20px;
}
.touch-hint {
  margin: 12px 0 0;
  padding: 10px 14px;
  border-radius: 10px;
  background: var(--primary-soft);
  color: var(--text-secondary);
  font-size: 13px;
}
.page-shell {
  touch-action: none;
}
.page-shell :deep(textarea),
.page-shell :deep(input),
.page-shell :deep(select),
.page-shell :deep([contenteditable="true"]) {
  touch-action: auto;
}
.question-pane details {
  margin-top: 16px;
}
@media (max-width: 900px) {
  .split {
    grid-template-columns: 1fr;
  }
  .question-paper {
    padding: 16px;
  }
  .page-header {
    flex-wrap: wrap;
  }
}
@media print {
  .print-only {
    display: block;
  }
  .print-sheet {
    break-inside: avoid;
    padding: 20px 0;
    border-bottom: 1px solid #ccc;
  }
  .question-paper,
  .source-sheets {
    display: none !important;
  }
  .no-print,
  .el-input,
  .el-form-item,
  .source {
    display: none !important;
  }
  .question-paper {
    display: block;
    border: 0;
  }
  .ink-shell {
    margin-top: 24px;
  }
  .feedback {
    break-before: page;
  }
}
</style>
