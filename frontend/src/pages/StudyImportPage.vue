<template>
  <div class="page-shell">
    <header class="page-header">
      <div>
        <h2 class="page-title">导入学习资料</h2>
        <p class="page-subtitle">
          上传资料，逐页识别；核对拆题、配图与参考答案后再入库。
        </p>
      </div>
      <el-button @click="router.push('/bank')">返回题库</el-button>
    </header>
    <el-alert v-if="error" :title="error" type="error" :closable="false" />
    <section class="paper-card panel">
      <el-form label-position="top"
        ><SubjectPicker :model="classification" />
        <div class="columns">
          <el-form-item label="题集／资料名称"
            ><el-input v-model="name" /></el-form-item
          ><el-form-item label="上传页面类型"
            ><el-select v-model="role"
              ><el-option label="题目页" value="question" /><el-option
                label="答案页（识别后供关联核对）"
                value="answer" /></el-select
          ></el-form-item>
        </div>
        <label class="file-label"
          >选择 PDF 或多张图片<input
            type="file"
            accept="application/pdf,image/*"
            multiple
            :disabled="busy"
            @change="choose"
        /></label>
        <p class="meta-text">
          PDF 不超过 90 MB，每份资料最多 200
          页；公式和图像会保留原页面以便核对。
        </p>
        <p role="status">{{ progress }}</p>
        <el-button
          type="primary"
          :loading="busy"
          :disabled="!pages.length || !name"
          @click="upload"
          >上传并识别 {{ pages.length }} 页</el-button
        ></el-form
      >
    </section>
    <section class="paper-card panel">
      <div class="actions">
        <h3>识别任务</h3>
        <el-button :loading="refreshing" @click="refresh">刷新进度</el-button>
      </div>
      <el-empty
        v-if="!tasks.length"
        description="上传后，识别任务会显示在这里"
      />
      <article v-for="job in tasks" :key="job.id" class="task">
        <div class="actions">
          <strong
            >资料 {{ job.resource_id }} · 第 {{ job.question_id }} 页</strong
          ><span>{{ status[job.status] }}</span
          ><el-button v-if="job.status === 'failed'" @click="retry(job.id)"
            >重试本页</el-button
          ><el-button v-if="job.status === 'done'" @click="openJob(job)"
            >核对拆题</el-button
          >
        </div>
        <p v-if="job.error">{{ job.error }}</p>
      </article>
    </section>
    <el-dialog
      v-model="reviewOpen"
      title="核对拆题与答案"
      destroy-on-close
      width="min(1200px,97vw)"
      :close-on-click-modal="false"
      ><div class="actions">
        <el-button @click="addDraft">补录一道题</el-button
        ><el-button :disabled="checked.length < 2" @click="merge"
          >合并所选跨页题</el-button
        ><el-select
          v-model="appendJobID"
          placeholder="加入另一页进行跨页合并"
          @change="appendJob"
          style="width: 240px"
          ><el-option
            v-for="j in tasks.filter(
              (j) => j.status === 'done' && j.result.role !== 'answer',
            )"
            :key="j.id"
            :value="j.id"
            :label="`任务 ${j.id} · 资料 ${j.resource_id} 第 ${j.question_id} 页`" /></el-select
        ><el-button @click="reviewOpen = false">保留，稍后继续</el-button>
      </div>
      <el-alert
        v-if="reviewError"
        :title="reviewError"
        type="error"
        :closable="false"
      />
      <div class="review-grid">
        <div>
          <img
            v-if="pageURL"
            :src="pageURL"
            class="page-preview"
            alt="资料原页，供核对拆题"
          /><el-form-item label="已识别的答案页"
            ><el-select v-model="answerPage" clearable @change="setAnswerText"
              ><el-option
                v-for="j in answerJobs"
                :key="j.id"
                :value="j.id"
                :label="`资料 ${j.resource_id} 第 ${j.question_id} 页`" /></el-select></el-form-item
          ><el-input
            v-model="answerText"
            type="textarea"
            :rows="12"
            aria-label="答案页识别文字"
          />
          <p class="meta-text">
            将对应题号的答案填入右侧参考答案，核对后勾选确认。
          </p>
        </div>
        <div>
          <section v-for="(q, i) in drafts" :key="i" class="draft">
            <div class="actions">
              <el-checkbox
                :disabled="isSaved(i)"
                :model-value="checked.includes(i)"
                @change="toggle(i)"
                >第 {{ i + 1 }} 题</el-checkbox
              ><el-button :disabled="isSaved(i)" @click="split(i)"
                >按空行拆题</el-button
              ><el-button @click="addRegion(q)">关联另一页</el-button>
            </div>
            <p v-if="warnings.get(q)?.length" role="alert">{{warnings.get(q)?.join('；')}}</p>
            <SubjectPicker :model="q" />
            <el-form label-position="top">
              <LatexEditor v-model="q.question_core" @update:model-value="q.answer_confirmed = false" label="题干" :rows="4" />
              <div class="columns">
                <el-form-item label="题型"
                  ><el-select v-model="q.question_type" @change="q.answer_confirmed = false"
                    ><el-option
                      v-for="(label, value) in typeLabels"
                      :key="value"
                      :value="value"
                      :label="label" /></el-select></el-form-item
                ><el-form-item label="题集"
                  ><el-input v-model="q.collection_name"
                /></el-form-item>
              </div>
              <QuestionStructureEditor :question="q" @change="q.answer_confirmed=false" />
              <LatexEditor v-model="q.reference_answer" @update:model-value="q.answer_confirmed = false" label="参考答案" />
              <LatexEditor v-model="q.standard_solution" label="解析" @update:model-value="q.answer_confirmed = false">
                <template #actions>
                  <AISolution v-if="!isSaved(i)" :question="q" />
                </template>
              </LatexEditor>
              <el-checkbox v-model="q.answer_confirmed">已核对参考答案</el-checkbox>
              <div v-for="(r, ri) in q.source_regions" :key="ri" class="region">
                <strong>第 {{ r.page }} 页区域（0–1）</strong>
                <div class="columns">
                  <label v-for="key in regionKeys" :key="key"
                    >{{ key
                    }}<el-input-number
                      v-model="r[key]"
                      :min="0"
                      :max="1"
                      :step="0.01"
                      :precision="2"
                  /></label>
                </div>
              </div>
              <div v-if="duplicate(q)" class="duplicate">
                <el-checkbox v-model="reuse[i]"
                  >复用已有题目 #{{
                    duplicate(q)?.id
                  }}，跳过重复录入</el-checkbox
                >
              </div>
              <el-button
                type="primary"
                :disabled="isSaved(i) || !q.question_core"
                @click="saveDraft(i)"
                >{{
                  isSaved(i) ? "已入库／复用" : "确认这道题并入库"
                }}</el-button
              ></el-form
            >
          </section>
        </div>
      </div></el-dialog
    >
  </div>
</template>
<script setup lang="ts">
import QuestionStructureEditor from "@/components/QuestionStructureEditor.vue"
import AISolution from "@/components/AISolution/index.vue";
import { computed, onMounted, onUnmounted, reactive, ref } from "vue";
import { useRouter } from "vue-router";
import * as pdfjs from "pdfjs-dist";
import pdfWorker from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import LatexEditor from "@/components/LatexEditor/index.vue";
import SubjectPicker from "@/components/SubjectPicker/index.vue";
import { uploadImage } from "@/api/file.api";
import { httpGet, httpPost } from "@/api/http";
import {
  createDocument,
  documents,
  jobs,
  retryJob,
  emptyQuestion,
  saveQuestion,
  questions,
  typeLabels,
  type Job,
  type StudyQuestion,
} from "@/api/study.api";
import { ElMessageBox } from "element-plus";
pdfjs.GlobalWorkerOptions.workerSrc = pdfWorker;
const router = useRouter(),
  classification = reactive({ subject_id: "", course_id: "", chapter: "" }),
  name = ref(""),
  role = ref("question"),
  pages = ref<File[]>([]),
  original = ref<File>(),
  busy = ref(false),
  refreshing = ref(false),
  progress = ref(""),
  error = ref(""),
  tasks = ref<Job[]>([]),
  status: Record<string, string> = {
    pending: "等待识别",
    running: "正在识别",
    done: "识别完成",
    failed: "识别失败",
  },
  reviewOpen = ref(false),
  drafts = ref<StudyQuestion[]>([]),
  checked = ref<number[]>([]),
  saved = ref<number[]>([]),
  reuse = ref<Record<number, boolean>>({}),
  bank = ref<StudyQuestion[]>([]),
  pageURL = ref(""),
  reviewError = ref(""),
  answerPage = ref<number>(),
  answerText = ref(""),
  activeJob = ref<Job>(),
  regionKeys = ["x", "y", "width", "height"] as const;
const appendJobID = ref<number>();
const answerJobs = computed(() =>
  tasks.value.filter((j) => j.status === "done" && j.result.role === "answer"),
);
async function choose(e: Event) {
  busy.value = true;
  error.value = "";
  pages.value = [];
  const files = Array.from((e.target as HTMLInputElement).files || []);
  original.value = files.length === 1 ? files[0] : undefined;
  try {
    if (files[0] && !name.value)
      name.value = files[0].name.replace(/\.[^.]+$/, "");
    for (const file of files) {
      if (file.size > 90 * 1024 * 1024) throw Error("文件过大，请拆分后再导入");
      if (
        file.type === "application/pdf" ||
        file.name.toLowerCase().endsWith(".pdf")
      ) {
        const pdf = await pdfjs.getDocument({
          data: new Uint8Array(await file.arrayBuffer()),
          isEvalSupported: false,
        }).promise;
        try {
          if (pdf.numPages + pages.value.length > 200)
            throw Error("资料超过 200 页，请分批导入");
          for (let n = 1; n <= pdf.numPages; n++) {
            progress.value = `正在准备第 ${n}/${pdf.numPages} 页`;
            const page = await pdf.getPage(n),
              viewport = page.getViewport({ scale: 1.8 }),
              canvas = document.createElement("canvas");
            canvas.width = viewport.width;
            canvas.height = viewport.height;
            await page.render({
              canvasContext: canvas.getContext("2d")!,
              viewport,
            }).promise;
            const blob = await new Promise<Blob>((resolve, reject) =>
              canvas.toBlob(
                (b) => (b ? resolve(b) : reject(Error("页面读取失败"))),
                "image/jpeg",
                0.9,
              ),
            );
            pages.value.push(
              new File([blob], `page-${n}.jpg`, { type: "image/jpeg" }),
            );
            page.cleanup();
          }
        } finally {
          await pdf.destroy();
        }
      } else if (file.type.startsWith("image/")) pages.value.push(file);
      else throw Error("请选择 PDF 或图片");
    }
    progress.value = `已准备 ${pages.value.length} 页`;
  } catch (e) {
    error.value = String(e);
  } finally {
    busy.value = false;
  }
}
async function upload() {
  busy.value = true;
  error.value = "";
  try {
    let original_file_id: number | undefined;
    if (original.value) {
      const fd = new FormData();
      fd.append("file", original.value);
      const f = await httpPost<{ image_id: number }>(
        "/api/v1/files/documents",
        fd,
        { timeout: 180000 },
      );
      original_file_id = f.image_id;
    }
    const uploaded = [];
    for (let i = 0; i < pages.value.length; i++) {
      progress.value = `正在上传 ${i + 1}/${pages.value.length}`;
      const f = await uploadImage(pages.value[i]);
      uploaded.push({ file_id: f.image_id, page: i + 1, role: role.value });
    }
    await createDocument({
      name: name.value,
      original_file_id,
      pages: uploaded,
    });
    pages.value = [];
    progress.value = "上传完成，后台正在识别，可离开本页。";
    await refresh();
  } catch (e) {
    error.value = String(e);
  } finally {
    busy.value = false;
  }
}
async function refresh() {
  refreshing.value = true;
  try {
    tasks.value = (await jobs()).filter((j) => j.kind === "import");
  } catch (e) {
    error.value = String(e);
  } finally {
    refreshing.value = false;
  }
}
async function retry(id: number) {
  try {
    await retryJob(id);
    await refresh();
  } catch (e) {
    error.value = String(e);
  }
}
let reviewGeneration = 0;
let documentNames = new Map<number, string>();
function collectionFor(job: Job) {
  return documentNames.get(job.resource_id) || `资料 ${job.resource_id}`;
}
async function openJob(job: Job) {
  const generation = ++reviewGeneration;
  error.value = "";
  try {
    const [rows, file, docs] = await Promise.all([
      questions({ limit: 1000 }),
      httpGet<{ url: string }>(`/api/v1/study/files/${job.result.file_id}`),
      documents().catch(() => []),
    ]);
    if (generation !== reviewGeneration) return;
    documentNames = new Map(docs.map((d) => [d.id, d.name] as const));
    activeJob.value = job;
    reviewError.value = "";
    checked.value = [];
    saved.value = [];
    reuse.value = {};
    appendJobID.value = undefined;
    answerPage.value = undefined;
    answerText.value = "";
    bank.value = rows;
    pageURL.value = file.url;
    drafts.value = draftsFrom(job);
    if (job.result.role === "answer") {
      answerPage.value = job.id;
      setAnswerText();
    }
    if (!drafts.value.length) addDraft();
    reviewOpen.value = true;
  } catch (e) {
    if (generation === reviewGeneration) error.value = String(e);
  }
}
const warnings = new WeakMap<StudyQuestion, string[]>();
function draftsFrom(job: Job): StudyQuestion[] {
  return (job.result.questions || []).map((r: any) => {
    const q = reactive<StudyQuestion>({
      ...emptyQuestion(),
      ...classification,
      question_core: r.question_core || "",
      question_type: r.question_type || "solution",
      options: [...(r.options || [])],
      reference_answer: r.reference_answer || "",
      standard_solution: r.standard_solution || "",
      answer_source: "imported",
      collection_name: collectionFor(job),
      source_name: `资料 ${job.resource_id} · 第 ${job.result.page} 页 · ${r.number || ""}`,
      source_image_id: job.result.file_id,
      source_regions: [
        {
          document_id: job.resource_id,
          page: job.result.page,
          file_id: job.result.file_id,
          figures: (r.figures || []).map((f:object)=>({...f})),
          x: r.x ?? 0,
          y: r.y ?? 0,
          width: r.width ?? 1,
          height: r.height ?? 1,
        },
      ],
    })
    warnings.set(q, r.uncertain_parts ?? [])
    return q
  })
}
function appendJob(id: number) {
  const job = tasks.value.find((j) => j.id === id);
  if (job) drafts.value.push(...draftsFrom(job));
  appendJobID.value = undefined;
}
function addDraft() {
  const q = {
    ...emptyQuestion(),
    ...classification,
    collection_name: activeJob.value ? collectionFor(activeJob.value) : "",
  };
  if (activeJob.value) {
    const j = activeJob.value;
    q.source_image_id = j.result.file_id;
    q.source_regions = [
      {
        document_id: j.resource_id,
        page: j.result.page,
        file_id: j.result.file_id,
        x: 0,
        y: 0,
        width: 1,
        height: 1,
      },
    ];
  }
  drafts.value.push(q);
}
function isSaved(i: number) {
  return saved.value.includes(i) || drafts.value[i]?.id > 0;
}
function toggle(i: number) {
  if (isSaved(i)) return;
  checked.value = checked.value.includes(i)
    ? checked.value.filter((x) => x !== i)
    : [...checked.value, i];
}
function merge() {
  const indices = [...checked.value].sort((a, b) => a - b),
    first = drafts.value[indices[0]];
  for (const i of indices.slice(1)) {
    first.answer_confirmed = false;
    first.question_core += "\n\n" + drafts.value[i].question_core;
    const part = drafts.value[i];
    warnings.set(first, [...(warnings.get(first) || []), ...(warnings.get(part) || [])]);
    if (part.options.length) {
      const offset = first.options.length;
      for (const region of part.source_regions) {
        for (const figure of region.figures ?? []) {
          if (figure.option) {
            figure.option = String.fromCharCode(figure.option.charCodeAt(0) + offset);
          }
        }
      }
      if (!offset) first.question_type = part.question_type;
      first.options.push(...part.options);
    }
    first.source_regions.push(...part.source_regions);
  }
  drafts.value = drafts.value.filter((_, i) => !indices.slice(1).includes(i));
  checked.value = [];
  saved.value = [];
}
function split(i: number) {
  const q = drafts.value[i],
    parts = q.question_core.split(/\n\s*\n/).filter(Boolean);
  if (parts.length < 2) {
    reviewError.value = "请先在题干中用空行分隔各道题。";
    return;
  }
  drafts.value.splice(
    i,
    1,
    ...parts.map((core) => ({
      ...JSON.parse(JSON.stringify(q)),
      question_core: core,
      answer_confirmed: false,
    })),
  );
  saved.value = [];
}
function duplicate(q: StudyQuestion) {
  return bank.value.find(
    (x) =>
      x.question_core.replace(/\s/g, "") === q.question_core.replace(/\s/g, "") &&
      JSON.stringify(x.options)===JSON.stringify(q.options) &&
      ![...x.source_regions,...q.source_regions].some(r=>r.figures?.length),
  );
}
async function saveDraft(i: number) {
  reviewError.value = "";
  try {
    if (!(reuse.value[i] && duplicate(drafts.value[i]))) {
      const q = await saveQuestion(drafts.value[i]);
      bank.value.push(q);
      Object.assign(drafts.value[i], q);
    }
    saved.value.push(i);
    checked.value = checked.value.filter((index) => index !== i);
  } catch (e) {
    reviewError.value = String(e);
  }
}
function setAnswerText() {
  answerText.value =
    answerJobs.value.find((j) => j.id === answerPage.value)?.result
      .answer_text || "";
}
async function addRegion(q: StudyQuestion) {
  try {
    const { value } = await ElMessageBox.prompt(
      "输入需要关联的识别任务编号（可从任务列表查看）",
      "关联跨页来源",
      { inputPattern: /^\d+$/, inputErrorMessage: "请输入任务编号" },
    );
    const j = tasks.value.find((x) => x.id === Number(value));
    if (!j) throw Error("未找到对应任务");
    q.source_regions.push({
      document_id: j.resource_id,
      page: Number(j.result.page || j.question_id),
      file_id: Number(j.result.file_id || 0),
      x: 0,
      y: 0,
      width: 1,
      height: 1,
    });
  } catch (e) {
    if (e !== "cancel") reviewError.value = String(e);
  }
}
let timer: ReturnType<typeof setInterval>;
onMounted(() => {
  refresh();
  timer = setInterval(() => {
    if (tasks.value.some((j) => ["running", "pending"].includes(j.status)))
      void refresh();
  }, 5000);
});
onUnmounted(() => {
  reviewGeneration++;
  clearInterval(timer);
});
</script>
<style scoped>
.panel {
  padding: 24px;
  margin-bottom: 20px;
}
.columns {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}
.file-label {
  display: grid;
  gap: 12px;
  min-height: 48px;
}
.actions :deep(.el-button) { margin: 0; min-height: 44px; }
.actions {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}
.task {
  padding: 16px 0;
  border-bottom: 1px solid var(--line);
}
.review-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 24px;
  margin-top: 20px;
}
.page-preview {
  max-width: 100%;
  border: 1px solid var(--line);
}
.draft {
  padding: 16px;
  border: 1px solid var(--line);
  border-radius: 12px;
  margin-bottom: 16px;
}
.region,
.duplicate {
  padding: 12px 0;
}
.draft > .actions { margin-bottom: 16px; }
.draft :deep(.el-checkbox) {
  max-width: 100%;
  height: auto;
  min-height: 40px;
  margin: 0;
  white-space: normal;
}
.draft :deep(.el-checkbox__label) { overflow-wrap: anywhere; }
.region .columns { margin-top: 8px; }
.region label {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 4px;
  font-size: 12px;
}
.region .el-input-number {
  width: 100%;
  max-width: 100%;
}
@media (max-width: 850px) {
  .review-grid,
  .columns {
    grid-template-columns: minmax(0, 1fr);
  }
  .panel {
    padding: 16px;
  }
}
</style>
