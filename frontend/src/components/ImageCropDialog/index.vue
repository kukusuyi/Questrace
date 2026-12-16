<template>
 <el-dialog :model-value="open" title="裁剪图片" append-to-body align-center width="min(760px, 94vw)" :close-on-click-modal="false" :close-on-press-escape="!busy" :show-close="!busy" @update:model-value="!busy&&emit('cancel')">
  <div v-if="!regionOnly" class="orientation">
    <span>先将题目转正，再拖动框选。</span>
    <el-button-group>
      <el-button :disabled="busy || !loaded" @click="rotate(-1)">左转 90°</el-button>
      <el-button :disabled="busy || !loaded" @click="rotate(1)">右转 90°</el-button>
    </el-button-group>
  </div>
  <div class="crop-stage" @pointerdown="start" @pointermove="move" @pointerup="finish" @pointercancel="finish">
    <img v-if="src" v-show="regionOnly" ref="image" :src="src" alt="待裁剪的图片" draggable="false" @load="showPreview" @error="readError"/>
    <canvas v-if="!regionOnly" v-show="loaded" ref="preview" role="img" aria-label="待裁剪的图片" />
    <div v-if="loaded" class="crop-selection" :style="{left:left+'%',top:top+'%',width:(right-left)+'%',height:(bottom-top)+'%'}"/>
  </div>
  <p v-if="!loaded && !error" role="status">正在读取图片…</p>
  <div class="crop-controls"><label>左边界<input v-model.number="left" type="range" min="0" :max="right-1" :disabled="busy"/></label><label>右边界<input v-model.number="right" type="range" :min="left+1" max="100" :disabled="busy"/></label><label>上边界<input v-model.number="top" type="range" min="0" :max="bottom-1" :disabled="busy"/></label><label>下边界<input v-model.number="bottom" type="range" :min="top+1" max="100" :disabled="busy"/></label></div>
  <p v-if="error" role="alert">{{error}}</p>
  <template #footer><el-button :disabled="busy" @click="emit('cancel')">取消</el-button><el-button :disabled="busy" @click="reset">保留整张</el-button><el-button type="primary" :disabled="!loaded" :loading="busy" @click="confirm">{{regionOnly ? "确认裁剪" : "确认裁剪并上传"}}</el-button></template>
 </el-dialog>
</template>
<script setup lang="ts">
import type {Figure} from '@/api/study.api'
import {ref,watch} from 'vue'
const props=defineProps<{open:boolean;src:string;busy:boolean;regionOnly?:boolean;initial?:Figure}>(),emit=defineEmits<{(e:'cancel'):void;(e:'confirm',file:File):void;(e:'region',figure:Figure):void}>()
const image=ref<HTMLImageElement>(),left=ref(0),top=ref(0),right=ref(100),bottom=ref(100),loaded=ref(false),error=ref('')
const preview = ref<HTMLCanvasElement>()
let turns = 0
let anchor:{x:number;y:number}|null=null
function reset(){left.value=top.value=0;right.value=bottom.value=100;error.value=''}
watch([() => props.src, () => props.open], ([src, open], [previous]) => {
  if (previous !== src) loaded.value = false
  if (!open) return
  anchor = null
  turns = 0
  reset()
  const f = props.initial
  if (f) {
    left.value = f.x * 100
    top.value = f.y * 100
    right.value = (f.x + f.width) * 100
    bottom.value = (f.y + f.height) * 100
  }
  if (loaded.value) showPreview()
}, { immediate: true })

function readError() {
  loaded.value = false
  error.value = '无法读取图片，请重新选择。'
}

function draw(canvas: HTMLCanvasElement, crop: boolean) {
  const img = image.value!
  const w = turns % 2 ? img.naturalHeight : img.naturalWidth
  const h = turns % 2 ? img.naturalWidth : img.naturalHeight
  const scale = crop ? 1 : Math.min(1, 1600 / Math.max(w, h))
  const x = crop ? Math.round(w * left.value / 100) : 0
  const y = crop ? Math.round(h * top.value / 100) : 0
  canvas.width = Math.max(1, Math.round(crop ? w * right.value / 100 : w * scale) - x)
  canvas.height = Math.max(1, Math.round(crop ? h * bottom.value / 100 : h * scale) - y)
  const ctx = canvas.getContext('2d')!
  ctx.translate(w * scale / 2 - x, h * scale / 2 - y)
  ctx.rotate(turns * Math.PI / 2)
  ctx.scale(scale, scale)
  ctx.drawImage(img, -img.naturalWidth / 2, -img.naturalHeight / 2)
}

function showPreview() {
  try {
    if (!props.regionOnly) draw(preview.value!, false)
    loaded.value = true
    error.value = ''
  } catch {
    readError()
  }
}

function rotate(delta: number) {
  if (props.busy || !loaded.value || props.regionOnly) return
  anchor = null
  turns = (turns + delta + 4) % 4
  const [l, t, r, b] = [left.value, top.value, right.value, bottom.value]
  const next = delta > 0 ? [100 - b, l, 100 - t, r] : [t, 100 - r, b, 100 - l]
  ;[left.value, top.value, right.value, bottom.value] = next
  showPreview()
}

function point(e: PointerEvent) {
  const r = (props.regionOnly ? image.value! : preview.value!).getBoundingClientRect()
  return {
    x: Math.max(0, Math.min(100, (e.clientX - r.left) / r.width * 100)),
    y: Math.max(0, Math.min(100, (e.clientY - r.top) / r.height * 100)),
  }
}
function start(e:PointerEvent){if(props.busy||!loaded.value)return;anchor=point(e);(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)}
function move(e:PointerEvent){if(!anchor||props.busy)return;const p=point(e);left.value=Math.min(anchor.x,p.x);right.value=Math.max(anchor.x,p.x);top.value=Math.min(anchor.y,p.y);bottom.value=Math.max(anchor.y,p.y)}
function finish(){anchor=null;if(right.value-left.value<1||bottom.value-top.value<1)reset()}
function confirm(){if(props.busy||!image.value||!loaded.value)return;if(props.regionOnly){
 emit('region',{type:'other',...props.initial,x:left.value/100,y:top.value/100,width:(right.value-left.value)/100,height:(bottom.value-top.value)/100})
 return
}
  try {
    const canvas = document.createElement('canvas')
    draw(canvas, true)
    canvas.toBlob(blob => {
      if (blob) emit('confirm', new File([blob], 'cropped-question.png', { type: 'image/png' }))
      else error.value = '裁剪未完成，请换一张较小的图片重试。'
    }, 'image/png')
  } catch {
    error.value = '无法读取图片，请重新选择本机图片。'
  }
}
</script>
<style scoped>
.orientation { display:flex; align-items:center; flex-wrap:wrap; gap:8px; justify-content:space-between; }
.crop-stage{position:relative;width:fit-content;max-width:100%;margin:16px auto;overflow:hidden;touch-action:none;cursor:crosshair;line-height:0}.crop-stage img,.crop-stage canvas{display:block;max-width:100%;max-height:50vh;user-select:none}.crop-selection{position:absolute;border:2px solid var(--primary);box-shadow:0 0 0 2000px rgb(0 0 0 / .45);pointer-events:none}.crop-controls{display:grid;grid-template-columns:1fr 1fr;gap:8px 16px}.crop-controls label{display:flex;flex-direction:column;min-width:0;font-size:14px}.crop-controls input{width:100%;min-height:44px;accent-color:var(--primary)}
</style>
