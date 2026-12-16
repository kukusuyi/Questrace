<template>
  <article class="similar-card paper-panel">
    <ClassificationBadge :item="item"/>
    <div class="similar-head">
      <div>
        <h3>{{ truncateText(item.question_core, 120) }}</h3>
      </div>
      <div v-if="item.similarity_type !== 'tag'" class="score-block">
        <span class="meta-text">相似度</span>
        <strong>{{ item.score.toFixed(2) }}</strong>
      </div>
    </div>

    <TagGroup :tags="item.tags" @tag-click="handleTagClick" />

    <div class="reason">{{ item.reason }}</div>

    <div class="actions">
      <RouterLink :to="`/questions/${item.question_id}`">
        <el-button type="primary" plain>查看详情</el-button>
      </RouterLink>
    </div>
  </article>
</template>

<script setup lang="ts">
import ClassificationBadge from "@/components/ClassificationBadge/index.vue";
import { useRouter } from 'vue-router'

import TagGroup from '@/components/TagGroup/index.vue'
import type { SimilarQuestionItem } from '@/types/question'
import { truncateText } from '@/utils/format'

const props = defineProps<{
  item: SimilarQuestionItem
}>()

const router = useRouter()

function handleTagClick(payload: { type: string; name: string }) {
  router.push({
    path: '/questions',
    query: {
      subject_id: props.item.subject_id || undefined,
      course_id: props.item.course_id || undefined,
      tagType: payload.type,
      tagName: payload.name,
    },
  })
}
</script>

<style scoped>
.similar-card {
  display: grid;
  gap: 16px;
  padding: 18px;
}

.similar-head {
  display: flex;
  justify-content: space-between;
  gap: 16px;
}

.similar-head h3 {
  margin: 8px 0 0;
  font-size: 18px;
}

.score-block {
  display: grid;
  justify-items: end;
  min-width: 88px;
}

.score-block strong {
  font-size: 28px;
  color: var(--primary);
}

.reason {
  white-space: pre-line;
  color: var(--primary);
  line-height: 1.6;
}

.actions {
  display: flex;
  justify-content: flex-end;
}
</style>
