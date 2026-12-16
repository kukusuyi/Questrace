<template>
  <div class="page-shell" v-loading="loading">
    <header class="page-header">
      <div>
        <h2 class="page-title">错题详情</h2>
      </div>
      <div v-if="detail" class="header-actions">
        <RouterLink :to="`/questions/${detail.question_id}/edit`">
          <el-button>编辑</el-button>
        </RouterLink>
        <RouterLink :to="`/questions/${detail.question_id}/similar`">
          <el-button type="primary" plain>查找相似题</el-button>
        </RouterLink>
        <el-dropdown><el-button text>更多</el-button><template #dropdown><el-dropdown-menu><el-dropdown-item @click="removeQuestion">删除错题</el-dropdown-item></el-dropdown-menu></template></el-dropdown>
      </div>
    </header>

    <el-empty v-if="!loading && !detail" description="未找到这道错题" />

    <template v-else-if="detail">
      <section class="paper-card section-card">
        <div class="section-title">题目主干</div>
        <QuestionContent :question="detail" :image-id="detail.source_image_id" :image-url="detail.source_image_url" allow-source-toggle />
      </section>
      <section :class="{ 'summary-grid': detail.source_image_url }">
        <div class="paper-card section-card">
          <div class="section-title">基本信息</div>
          <dl class="facts">
            <dt>学科</dt><dd><ClassificationBadge :item="{ ...detail, chapter: '' }" /></dd>
            <dt>章节</dt><dd>{{ detail.chapter || '未标注' }}</dd>
            <template v-for="group in facts" :key="group.key">
              <dt>{{ group.label }}</dt>
              <dd>
                <span v-if="!group.values.length" class="meta-text">未标注</span>
                <template v-for="name in group.values" :key="name">
                  <button v-if="detail.tags[group.key].includes(name)" class="tag-pill fact-tag"
                    type="button" @click="handleTagClick({ type: group.key, name })">{{ name }}</button>
                  <span v-else>{{ name }}</span>
                </template>
              </dd>
            </template>
          </dl>
        </div>
        <ImagePreviewer v-if="detail.source_image_url" :src="detail.source_image_url" />
      </section>

      <section class="content-split">
        <div class="paper-card section-card">
          <div class="section-title-row">
            <div class="section-title">标准解法</div>
            <AISolution v-if="learning && !detail.standard_solution?.trim()" :question="learning" persist @saved="solutionSaved" />
          </div>
          <LatexRenderer v-if="detail.standard_solution?.trim() || !learning" :content="detail.standard_solution" allow-source-toggle />
        </div>

        <div class="paper-card section-card">
          <div class="section-title">错误解法 / 错误思路</div>
          <LatexRenderer :content="detail.wrong_solution" allow-source-toggle />
        </div>
      </section>

      <section class="content-split">
        <div class="paper-card section-card">
          <div class="section-title">语义摘要</div>
          <div class="summary-text">{{ detail.semantic_summary || '暂无语义摘要' }}</div>
        </div>

        <div class="paper-card section-card">
          <div class="section-title">错因摘要</div>
          <div class="summary-text">{{ detail.mistake_summary || '暂无错因摘要' }}</div>
        </div>
      </section>

        <details class="paper-card summary-card"><summary>更多信息</summary>
          <el-descriptions :column="1" border>
            <el-descriptions-item label="ID">{{ detail.question_id }}</el-descriptions-item>
            <el-descriptions-item label="来源">{{ detail.source_type }}</el-descriptions-item>
            <el-descriptions-item label="掌握状态">{{ formatMasteryStatus(detail.mastery_status) }}</el-descriptions-item>
            <el-descriptions-item label="难度">{{ detail.difficulty_level }}</el-descriptions-item>
            <el-descriptions-item label="创建时间">
              {{ formatDateTime(detail.created_at) }}
            </el-descriptions-item>
            <el-descriptions-item label="更新时间">
              {{ formatDateTime(detail.updated_at) }}
            </el-descriptions-item>
          </el-descriptions>
        </details>
      <section class="paper-card section-card">
        <div class="section-title-row">
          <div class="section-title">相似题预览</div>
          <RouterLink :to="`/questions/${detail.question_id}/similar`">
            <el-button text>查看完整列表</el-button>
          </RouterLink>
        </div>
        <div class="similar-list">
          <SimilarQuestionCard
            v-for="item in similarList"
            :key="item.question_id"
            :item="item"
          />
          <el-empty v-if="!similarList.length" :description="similarMessage" />
        </div>
      </section>
    </template>
  </div>
</template>

<script setup lang="ts">
import QuestionContent from "@/components/QuestionContent.vue"
import AISolution from "@/components/AISolution/index.vue";
import ClassificationBadge from "@/components/ClassificationBadge/index.vue";
const props=defineProps<{questionId?:number}>();
import { ElMessage, ElMessageBox } from 'element-plus'
import { computed, ref, watch } from 'vue'
import { RouterLink, useRoute, useRouter } from 'vue-router'

import ImagePreviewer from '@/components/ImagePreviewer/index.vue'
import LatexRenderer from '@/components/LatexRenderer/index.vue'
import SimilarQuestionCard from '@/components/SimilarQuestionCard/index.vue'
import { typeLabels, type StudyQuestion } from '@/api/study.api'
import { httpGet } from '@/api/http'
import { deleteQuestion, findSimilarQuestions, getQuestionDetail } from '@/api/question.api'
import type { QuestionDetail, SimilarQuestionItem } from '@/types/question'
import { getErrorMessage } from '@/utils/error'
import { formatDateTime, formatMasteryStatus } from '@/utils/format'

const route = useRoute()
const router = useRouter()
const loading = ref(false)
const detail = ref<QuestionDetail | null>(null)
const similarMessage = ref('暂未找到相似题')
const similarList = ref<SimilarQuestionItem[]>([])

const learning = ref<StudyQuestion | null>(null)
const facts = computed(() => {
  const tags = detail.value?.tags
  if (!tags) return []
  const study = learning.value
  const format = study && (!study.legacy_wrong || study.question_type !== 'solution')
    ? typeLabels[study.question_type] : ''
  const unique = (values: string[]) => [...new Set(values.map(v => v.trim()).filter(Boolean))]
  return [
    { key: 'knowledge_points', label: '知识点', values: unique([...tags.knowledge_points, ...(study?.knowledge_points ?? [])]) },
    { key: 'problem_type', label: '题型', values: unique([...tags.problem_type, format]) },
    { key: 'method', label: '解题方法', values: tags.method },
    ...(tags.mistake_reason.length ? [{ key: 'mistake_reason' as const, label: '错因', values: tags.mistake_reason }] : []),
  ] as const
})

function solutionSaved(question: StudyQuestion) {
  if (detail.value?.question_id !== question.id) return
  learning.value = question
  detail.value.standard_solution = question.standard_solution
  detail.value.revision = question.revision
  ElMessage.success('已保存答案与解析')
}

function getQuestionID() {
  return props.questionId||Number(route.params.id)
}

function handleTagClick(payload: { type: string; name: string }) {
  router.push({
    path: '/questions',
    query: {
      subject_id:detail.value?.subject_id||undefined,course_id:detail.value?.course_id||undefined,
      tagName: payload.name,
      tagType: payload.type,
    },
  })
}

let request = 0
async function loadDetail() {
  const generation = ++request
  const id = getQuestionID()
  detail.value = null
  learning.value = null
  similarList.value = []
  loading.value = true
  try {
    const question = await getQuestionDetail(id)
    if (generation !== request) return
    detail.value = question
    loading.value = false
    void httpGet<StudyQuestion>(`/api/v1/study/questions/${id}`).then(data => {
      if (generation === request) learning.value = data
    }).catch(() => { /* 旧服务仍可展示原有标签 */ })
    if (question.classification_status !== 'confirmed') {
      similarMessage.value = '请先确认题目学科'
      return
    }
    similarMessage.value = '正在查找相似题…'
    const similar = await findSimilarQuestions(id, {
      vector_type: 'knowledge',
      limit: 3,
      use_tag_filter: false,
    })
    if (generation !== request) return
    similarList.value = similar.list
    similarMessage.value = similar.status === 'indexing' ? '同学科索引正在生成' : '暂无同学科相似题'
  } catch (error) {
    if (generation !== request) return
    if (detail.value) similarMessage.value = getErrorMessage(error, '相似题加载失败')
    else ElMessage.error(getErrorMessage(error, '错题详情加载失败'))
  } finally {
    if (generation === request) loading.value = false
  }
}

async function removeQuestion() {
  const current = detail.value
  if (!current) {
    return
  }

  try {
    await ElMessageBox.confirm(
      '删除后该错题将无法在列表中查看，关联向量也会被删除。是否继续？',
      '确认删除',
      { type: 'warning' },
    )

    await deleteQuestion(current.question_id)
    ElMessage.success('错题已删除')
    router.push('/questions')
  } catch (error) {
    if (error instanceof Error && error.message !== 'cancel') {
      ElMessage.error(getErrorMessage(error, '删除失败'))
    }
  }
}

watch(
  () => props.questionId||route.params.id,
  () => {
    void loadDetail()
  },
  { immediate: true },
)
</script>

<style scoped>
.facts {
  display: grid;
  grid-template-columns: max-content minmax(0, 1fr);
  align-items: baseline;
  gap: 12px 24px;
  margin: 0;
}
.facts dt { color: var(--text-secondary); }
.facts dd { display: flex; flex-wrap: wrap; gap: 8px; margin: 0; overflow-wrap: anywhere; }
.fact-tag { cursor: pointer; color: var(--primary); background: var(--primary-soft); }

.header-actions {
  display: flex;
  gap: 12px;
  flex-wrap: wrap;
}

.summary-grid,
.content-split {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  gap: 20px;
}

.summary-card,
.section-card {
  padding: 20px;
}

.section-title,
.section-title-row {
  margin-bottom: 14px;
  font-size: 20px;
  font-weight: 700;
}

.section-title-row {
  display: flex;
  justify-content: space-between;
  gap: 16px;
  align-items: center;
}

.summary-text {
  min-height: 120px;
  line-height: 1.8;
  white-space: pre-wrap;
  color: var(--text-main);
}

.similar-list {
  display: grid;
  gap: 14px;
}

@media (max-width: 1080px) {
  .summary-grid,
  .content-split {
    grid-template-columns: 1fr;
  }
}
</style>
