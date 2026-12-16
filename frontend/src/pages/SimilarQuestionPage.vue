<template>
    <div class="page-shell">
        <header class="page-header">
            <div>
                <h2 class="page-title">相似题检索</h2>
            </div>
        </header>

        <section class="paper-card filter-card">
            <div class="filter-grid"><el-form-item v-if="detail?.subject_id==='cs408'" label="召回范围"><el-select v-model="recallScope"><el-option label="同一课程" value="course"/><el-option label="整个408" value="subject"/></el-select></el-form-item>
                <el-form-item label="相似策略">
                    <el-select v-model="vectorType">
                        <el-option label="知识点、方法、题型" value="knowledge" />
                        <el-option label="错误模式相似" value="mistake" />
                    </el-select>
                </el-form-item>
                <el-form-item label="召回数量">
                    <el-input-number v-model="limit" :min="1" :max="20" />
                </el-form-item>
                <el-form-item label="仅看同类标签">
                    <el-switch v-model="useTagFilter" />
                </el-form-item>
            </div>
            <div class="filter-actions">
                <el-button
                    type="primary"
                    :loading="loading"
                    @click="loadSimilar"
                    >重新检索</el-button
                >
            </div>
        </section>

        <section v-if="detail" class="paper-card current-card">
            <div class="meta-text">当前错题</div>
            <h3>{{ detail.question_core }}</h3>
        </section>

        <section class="similar-list">
            <SimilarQuestionCard
                v-for="item in list"
                :key="item.question_id"
                :item="item"
            />
            <el-empty
                v-if="!loading && !list.length"
                :description="message"
            />
        </section>
    </div>
</template>

<script setup lang="ts">
import { ElMessage } from "element-plus";
import { onMounted, ref } from "vue";
import { useRoute } from "vue-router";

import SimilarQuestionCard from "@/components/SimilarQuestionCard/index.vue";
import { findSimilarQuestions, getQuestionDetail } from "@/api/question.api";
import type { VectorType } from "@/types/common";
import type { QuestionDetail, SimilarQuestionItem } from "@/types/question";
import { getErrorMessage } from "@/utils/error";

const route = useRoute();
const detail = ref<QuestionDetail | null>(null);
const list = ref<SimilarQuestionItem[]>([]);
const vectorType = ref<VectorType>("knowledge");
const recallScope=ref<"course"|"subject">("course");
const limit = ref(10);
const useTagFilter = ref(false);
const loading = ref(false);
const message=ref("暂未找到同学科相似题");

function getQuestionID() {
    return Number(route.params.id);
}

async function loadSimilar() {
    loading.value = true;
    try {
        const mode = vectorType.value;
        const response = await findSimilarQuestions(getQuestionID(), {
                recall_scope:recallScope.value,
                vector_type: vectorType.value,
                limit: limit.value,
                use_tag_filter: useTagFilter.value,
            });
        list.value = response.list;
        if (response.status === "missing_solution") message.value = "补充错解后可查找";
        else if (response.status === "indexing") message.value = "同学科索引正在生成或等待重试";
        else message.value = mode === "mistake" ? "暂未找到足够相似的错题" : "暂未找到同学科相似题";
    } catch (error) {
        list.value=[];message.value=getErrorMessage(error,"相似题加载失败");
    } finally {
        loading.value = false;
    }
}

onMounted(async () => {
    try {
        detail.value = await getQuestionDetail(getQuestionID());
    } catch {
        // 如果详情失败，检索页仍尝试继续显示检索结果。
    }

    await loadSimilar();
});
</script>

<style scoped>
.filter-card,
.current-card {
    padding: 20px;
}

.filter-grid {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 240px));
    gap: 16px;
}

.filter-actions {
    margin-top: 8px;
}

.current-card h3 {
    margin: 10px 0 0;
    line-height: 1.7;
}

.similar-list {
    display: grid;
    gap: 14px;
}

@media (max-width: 900px) {
    .filter-grid {
        grid-template-columns: 1fr;
    }
}
</style>
