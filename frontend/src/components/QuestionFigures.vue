<template>
  <div
    v-for="({ figure, region, drawing }, index) in pictures"
    :key="region.file_id + '-' + index"
    class="figure"
  >
    <img
      v-if="
        drawing && (showDrawing.has(figure) || failed || !urls[region.file_id])
      "
      class="drawing"
      :src="drawing"
      :alt="'重绘示意图 ' + (figure.description || figure.option || '')"
    />
    <div
      v-else-if="urls[region.file_id]"
      class="clip"
      :style="frame(figure, region.file_id)"
    >
      <img
        :src="urls[region.file_id]"
        :alt="figure.description || figure.labels?.join('、') || '题目配图'"
        :style="cropStyle(figure, region.file_id)"
        @load="measure(region.file_id, $event)"
        @error="failed = true"
      />
    </div>
    <div v-if="drawing || editable" class="controls">
      <el-button
        v-if="drawing && !failed && urls[region.file_id]"
        text
        @click.stop="
          showDrawing.has(figure)
            ? showDrawing.delete(figure)
            : showDrawing.add(figure)
        "
      >
        {{ showDrawing.has(figure) ? '查看原图' : '重绘示意图' }}
      </el-button>
      <template v-if="editable">
        <el-button text @click="start(region, figure)">调整裁剪</el-button>
        <el-button text @click="remove(region, figure)">移除配图</el-button>
        <el-popover trigger="click" width="280">
          <template #reference
            ><el-button text aria-label="配图标注">标注</el-button></template
          >
          <el-input
            v-model="figure.description"
            type="textarea"
            aria-label="图中条件"
            placeholder="图中条件"
            @input="emit('change')"
          />
          <el-input
            :model-value="figure.labels?.join('、')"
            aria-label="图中标记"
            placeholder="图中标记"
            @update:model-value="
              (v: string) => {
                figure.labels = v.split('、').filter(Boolean)
                emit('change')
              }
            "
          />
        </el-popover>
      </template>
    </div>
  </div>
  <div v-if="editable && pages.length" class="controls">
    <el-button
      v-for="r in pages"
      :key="r.file_id"
      text
      type="primary"
      @click="start(r)"
    >
      {{ pages.length > 1 ? '第 ' + r.page + ' 页 · ' : ''
      }}{{ option ? '添加选项图' : '添加配图' }}
    </el-button>
  </div>
  <span v-if="failed" role="alert">配图加载失败，请核对原图</span>
  <ImageCropDialog
    v-if="editing"
    :open="true"
    :busy="false"
    region-only
    :initial="editing.figure"
    :src="urls[editing.region.file_id]"
    @cancel="editing = undefined"
    @region="save"
  />
</template>
<script setup lang="ts">
import { computed, reactive, ref, shallowRef, watchEffect } from 'vue'
import { plotSVG } from '@/utils/functionPlot'
import type { Region, Figure } from '@/api/study.api'
import type { QuestionStructure } from '@/types/question'
import { httpGet } from '@/api/http'
import ImageCropDialog from './ImageCropDialog/index.vue'
const props = defineProps<{
  question: QuestionStructure
  option?: string
  editable?: boolean
  imageId?: number
  imageUrl?: string
  files?: Record<number, string>
}>()
const emit = defineEmits<{ change: [] }>()
const urls = reactive<Record<number, string>>({})
const sizes = reactive<Record<number, { width: number; height: number }>>({})
const failed = ref(false)
const showDrawing = reactive(new Set<Figure>())
const editing = shallowRef<{ region: Region; figure?: Figure }>()
const regions = computed(() => props.question.source_regions ?? [])
const pages = computed(() => {
  const unique = new Map(regions.value.map((r) => [r.file_id, r]))
  if (props.imageId && !unique.has(props.imageId))
    unique.set(props.imageId, {
      document_id: 0,
      file_id: props.imageId,
      page: 1,
      x: 0,
      y: 0,
      width: 1,
      height: 1,
    })
  return Array.from(unique.values())
})
const pictures = computed(() =>
  regions.value.flatMap((region) =>
    (region.figures ?? [])
      .filter((f) => (f.option || '') === (props.option || ''))
      .map((figure) => {
        const svg = plotSVG(figure.plot)
        return {
          region,
          figure,
          drawing: svg
            ? 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg)
            : '',
        }
      }),
  ),
)
async function resolve(r: Region) {
  const id = r.file_id
  const src = props.files?.[id] || (props.imageId === id ? props.imageUrl : '')
  if (src) urls[id] = src
  if (!urls[id])
    urls[id] = (await httpGet<{ url: string }>('/api/v1/study/files/' + id)).url
}
watchEffect(() => {
  for (const { region } of pictures.value)
    resolve(region).catch(() => (failed.value = true))
})
function measure(id: number, event: Event) {
  const img = event.target as HTMLImageElement
  sizes[id] = { width: img.naturalWidth, height: img.naturalHeight }
}
function cropStyle(f: Figure, id: number) {
  const s = sizes[id]
  const turns = f.quarter_turns || 0
  if (turns && s) {
    const width = turns % 2 ? s.height * f.height : s.width * f.width
    return {
      width: (100 * s.width) / width + '%',
      left: '50%',
      top: '50%',
      transformOrigin: '0 0',
      transform: `rotate(${turns * 90}deg) translate(${-100 * (f.x + f.width / 2)}%, ${-100 * (f.y + f.height / 2)}%)`,
    }
  }
  return {
    width: 100 / f.width + '%',
    left: (-100 * f.x) / f.width + '%',
    top: (-100 * f.y) / f.height + '%',
  }
}
function frame(f: Figure, id: number) {
  const s = sizes[id]
  if (!s) return { height: '0' }
  const swap = (f.quarter_turns || 0) % 2
  const width = swap ? s.height * f.height : s.width * f.width,
    height = swap ? s.width * f.width : s.height * f.height
  return {
    width: Math.min(width, (360 * width) / height) + 'px',
    aspectRatio: width + '/' + height,
  }
}
async function start(region: Region, figure?: Figure) {
  try {
    await resolve(region)
    editing.value = { region, figure }
  } catch {
    failed.value = true
  }
}
function save(value: Figure) {
  if (!editing.value) return
  const { region, figure } = editing.value
  if (figure) {
    Object.assign(figure, value, { option: props.option })
    showDrawing.delete(figure)
    delete figure.plot
  } else {
    if (!regions.value.includes(region)) {
      props.question.source_regions = [...regions.value, region]
    }
    region.figures = [
      ...(region.figures ?? []),
      { ...value, option: props.option },
    ]
  }
  editing.value = undefined
  emit('change')
}
function remove(r: Region, f: Figure) {
  r.figures = r.figures?.filter((v) => v !== f)
  emit('change')
}
</script>
<style scoped>
.drawing {
  display: block;
  max-width: 100%;
  margin: 10px auto;
}
.clip {
  position: relative;
  overflow: hidden;
  max-width: 100%;
  margin: 10px auto;
  break-inside: avoid;
}
.clip img {
  position: absolute;
  max-width: none;
  height: auto;
  display: block;
}
.controls {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  margin-bottom: 6px;
}
.controls .el-button {
  margin: 0;
}
</style>
