<template>
  <div class="page-shell">
    <header class="page-header">
      <div>
        <h2 class="page-title">{{ home ? "学习首页" : "学习报告" }}</h2>
        <p class="page-subtitle">
          {{
            home
              ? "从今天的一次练习开始，让每次作答留下进步的线索。"
              : "根据有效批改分析薄弱点；部分正确单独统计，待复核结果暂不计入错误率。"
          }}
        </p>
      </div>
      <el-button :loading="loading" @click="load">刷新</el-button>
    </header>
    <el-alert v-if="error" :title="error" type="error" :closable="false" />
    <template v-if="data"
      ><section class="study-stats">
        <article v-for="s in stats" :key="s.label" class="paper-card metric">
          <span class="meta-text">{{ s.label }}</span
          ><strong>{{ s.value }}</strong>
        </article>
      </section>
      <section v-if="home" class="paper-card panel">
        <h3>今天学什么</h3>
        <div class="actions">
          <RouterLink to="/practice"
            ><el-button type="primary">开始刷题</el-button></RouterLink
          ><RouterLink to="/practice?strategy=due"
            ><el-button>到期复习 {{ data.due }} 题</el-button></RouterLink
          ><RouterLink to="/practice?strategy=weak"
            ><el-button>薄弱点专项</el-button></RouterLink
          ><RouterLink to="/bank/import"
            ><el-button>导入资料</el-button></RouterLink
          >
        </div>
        <div v-for="a in sessions.slice(0, 4)" :key="a.id" class="row">
          <span
            >{{ a.title }} ·
            {{ a.status === "draft" ? "尚未交卷" : "已交卷" }}</span
          ><RouterLink :to="`/practice/${a.id}`">{{
            a.status === "draft" ? "继续作答" : "查看批改"
          }}</RouterLink>
        </div>
      </section>
      <div class="report-grid">
        <section class="paper-card panel">
          <h3>薄弱章节</h3>
          <el-empty
            v-if="!data.chapters.some((s) => s.error_rate > 0)"
            description="暂无明显薄弱章节，继续练习后可查看变化"
          />
          <article
            v-for="s in data.chapters.filter((s) => s.error_rate > 0)"
            :key="`${s.subject_id}/${s.chapter}`"
            class="row"
          >
            <div>
              <strong>{{ s.name }}</strong>
              <p class="meta-text">
                {{ s.attempts }} 次作答 · 错误 {{ s.incorrect }} 次 · 部分正确
                {{ s.partial }} 次
              </p>
              <el-progress
                :percentage="Math.round(s.error_rate * 100)"
                :format="(v: number) => `失分 ${v}%`"
              />
            </div>
            <RouterLink
              :to="{
                path: '/practice',
                query: {
                  strategy: 'weak',
                  subject_id: s.subject_id,
                  chapter: s.chapter,
                },
              }"
              >专项练习</RouterLink
            >
          </article>
        </section>
        <section class="paper-card panel">
          <h3>重复出现的错因</h3>
          <el-empty
            v-if="!Object.keys(data.reasons).length"
            description="暂无已确认错因"
          />
          <div
            v-for="(count, reason) in data.reasons"
            :key="reason"
            class="row"
          >
            <span>{{ reason }}</span
            ><strong>{{ count }} 次</strong>
          </div>
          <p class="meta-text">错因来自当前有效批改，可在作答详情中修正。</p>
        </section>
      </div>
      <section
        v-for="group in groups"
        :key="group.key"
        class="paper-card panel"
      >
        <h3>{{ group.title }}</h3>
        <div class="compact-report">
          <el-empty v-if="!data[group.key].length" description="暂无学习记录" />
          <details v-for="(row, i) in data[group.key]" :key="i">
            <summary>{{ row.name }}<strong>错误率 {{ Math.round(row.error_rate * 100) }}%</strong></summary>
            <p>作答 {{ row.attempts }} 次 · 正确 {{ row.correct }} · 部分正确 {{ row.partial }} · 错误 {{ row.incorrect }}</p>
          </details>
        </div>
        <el-table :data="data[group.key]" empty-text="暂无学习记录"
          ><el-table-column prop="name" label="名称" /><el-table-column
            prop="attempts"
            label="作答次数"
          /><el-table-column prop="correct" label="正确" /><el-table-column
            prop="partial"
            label="部分正确"
          /><el-table-column prop="incorrect" label="错误" /><el-table-column
            label="错误率"
            ><template #default="{ row }"
              >{{ Math.round(row.error_rate * 100) }}%</template
            ></el-table-column
          ></el-table
        >
      </section>
      <p class="meta-text">
        历史“会了／模糊／不会”自评保留在复习页，不计为 AI
        批改成绩。近期趋势按北京时间统计。
      </p></template
    ><el-skeleton v-else :rows="8" animated />
  </div>
</template>
<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import { useRoute } from "vue-router";
import {
  report,
  attempts,
  type Report,
  type AttemptSummary,
} from "@/api/study.api";
const route = useRoute(),
  home = computed(() => route.path === "/dashboard"),
  data = ref<Report>(),
  sessions = ref<AttemptSummary[]>([]),
  loading = ref(false),
  error = ref(""),
  groups = [
    { key: "subjects" as const, title: "学科掌握情况" },
    { key: "knowledge" as const, title: "知识点表现" },
    { key: "trend" as const, title: "每日变化" },
  ];
const stats = computed(() =>
  data.value
    ? [
        { label: "有效作答", value: data.value.attempts },
        { label: "完全正确", value: data.value.correct },
        { label: "部分正确", value: data.value.partial },
        { label: "错误", value: data.value.incorrect },
        { label: "待复核", value: data.value.pending },
      ]
    : [],
);
async function load() {
  loading.value = true;
  error.value = "";
  try {
    [data.value, sessions.value] = await Promise.all([report(), attempts()]);
  } catch (e) {
    error.value = String(e);
  } finally {
    loading.value = false;
  }
}
onMounted(load);
</script>
<style scoped>
.study-stats {
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  gap: 16px;
  margin-bottom: 24px;
}
.metric {
  padding: 24px;
  display: grid;
  gap: 12px;
}
.metric strong {
  font-size: 32px;
  color: var(--primary);
}
.panel {
  padding: 24px;
  margin-bottom: 24px;
}
.actions {
  display: flex;
  gap: 12px;
  flex-wrap: wrap;
}
.row {
  display: flex;
  gap: 16px;
  justify-content: space-between;
  align-items: center;
  padding: 16px 0;
  border-bottom: 1px solid var(--line);
}
.row > div {
  flex: 1;
}
.report-grid {
  display: grid;
  grid-template-columns: 1.4fr 1fr;
  gap: 24px;
}
.row p {
  margin: 8px 0;
}
.actions .el-button {
  min-height: 44px;
}
.compact-report { display: none; }
@media (max-width: 600px) {
  .panel .el-table { display: none; }
  .compact-report { display: block; }
  .compact-report details { border-top: 1px solid var(--line); }
  .compact-report summary { cursor: pointer; padding: 14px 0; overflow-wrap: anywhere; }
  .compact-report strong { float: right; margin-left: 8px; }
}
@media (max-width: 850px) {
  .metric:first-child { grid-column: 1 / -1; }
  .study-stats {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .report-grid {
    grid-template-columns: 1fr;
  }
  .panel,
  .metric {
    padding: 16px;
  }
}
</style>
