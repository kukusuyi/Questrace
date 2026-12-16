<template>
  <div
    class="ink-shell"
    @touchstart.passive="touchStart"
    @touchmove="touchMove"
    @touchend="touchEnd"
    @touchcancel="touchEnd"
  >
    <div class="ink-tools" v-if="!readonly">
      <el-checkbox v-model="finger">手指书写</el-checkbox
      ><el-button
        :type="eraser ? 'primary' : 'default'"
        @click="eraser = !eraser"
        >橡皮</el-button
      ><el-button :disabled="!undoStack.length" @click="undo">撤销</el-button
      ><el-button :disabled="!redoStack.length" @click="redo">重做</el-button
      ><label
        >笔宽
        <input
          aria-label="笔宽"
          type="range"
          min="1"
          max="6"
          v-model.number="width" /></label
      ><label
        >缩放
        <input
          aria-label="答题区缩放"
          type="range"
          min="1"
          max="2.5"
          step=".25"
          v-model.number="zoom"
      /></label>
    </div>
    <p class="ink-hint no-print" role="note">
      单指书写 / 擦除；需要上下滚动页面时请双指上下滑动。
    </p>
    <div ref="scroller" class="ink-scroll">
      <canvas
        ref="canvas"
        width="1000"
        :height="height"
        :style="{ width: `${zoom * 100}%` }"
        aria-label="手写答题区，可在文字答案框输入替代答案"
        @pointerdown="start"
        @pointermove="move"
        @pointerup="end"
        @pointercancel="cancel"
      />
    </div>
    <p v-if="imageError" role="alert">原页加载失败，笔迹仍会单独保存。</p>
  </div>
</template>
<script setup lang="ts">
import { nextTick, onMounted, ref, watch } from "vue";
import type { InkPage, Point, Stroke } from "@/api/study.api";
const props = defineProps<{
    modelValue: InkPage;
    readonly?: boolean;
    backgroundURL?: string;
    otherStrokes?: Stroke[];
  }>(),
  emit = defineEmits<{ (e: "update:modelValue", v: InkPage): void }>();
const canvas = ref<HTMLCanvasElement>(),
  scroller = ref<HTMLDivElement>(),
  finger = ref(false),
  eraser = ref(false),
  width = ref(2),
  zoom = ref(1),
  redoStack = ref<Stroke[][]>([]),
  undoStack = ref<Stroke[][]>([]),
  height = ref(900),
  imageError = ref(false);
let active: Stroke | null = null,
  pointer = -1,
  background: HTMLImageElement | undefined,
  loadVersion = 0,
  lastTouchY: number | null = null,
  touchScrolling = false;
function point(e: PointerEvent): Point {
  const r = canvas.value!.getBoundingClientRect();
  return {
    x: Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)),
    y: Math.max(0, Math.min(1, (e.clientY - r.top) / r.height)),
    pressure: e.pressure || 0.5,
  };
}
function draw() {
  const c = canvas.value;
  if (!c) return;
  const ctx = c.getContext("2d")!;
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, c.width, c.height);
  if (background) ctx.drawImage(background, 0, 0, c.width, c.height);
  else {
    ctx.strokeStyle = "#edf0f3";
    ctx.lineWidth = 1;
    for (let y = 45; y < c.height; y += 45) {
      ctx.beginPath();
      ctx.moveTo(0, y);
      ctx.lineTo(c.width, y);
      ctx.stroke();
    }
  }
  for (const s of [
    ...(props.otherStrokes || []),
    ...props.modelValue.strokes,
    ...(active ? [active] : []),
  ]) {
    ctx.strokeStyle = s.color;
    ctx.lineWidth = s.width;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.beginPath();
    s.points.forEach((p, i) => {
      if (i === 0) ctx.moveTo(p.x * c.width, p.y * c.height);
      else ctx.lineTo(p.x * c.width, p.y * c.height);
    });
    if (s.points.length === 1) {
      const p = s.points[0];
      ctx.lineTo(p.x * c.width + 0.1, p.y * c.height + 0.1);
    }
    ctx.stroke();
  }
}
function update(strokes: Stroke[]) {
  undoStack.value.push(props.modelValue.strokes);
  if (undoStack.value.length > 100) undoStack.value.shift();
  redoStack.value = [];
  emit("update:modelValue", { ...props.modelValue, strokes });
}
function erase(p: Point) {
  const kept = props.modelValue.strokes.filter(
    (s) => !s.points.some((pt) => Math.hypot(pt.x - p.x, pt.y - p.y) < 0.025),
  );
  if (kept.length !== props.modelValue.strokes.length) update(kept);
}
function start(e: PointerEvent) {
  if (
    (props.backgroundURL && !background && !imageError.value) ||
    props.readonly ||
    active ||
    pointer >= 0 ||
    (!finger.value && e.pointerType === "touch")
  )
    return;
  e.preventDefault();
  pointer = e.pointerId;
  canvas.value!.setPointerCapture(pointer);
  if (eraser.value) {
    erase(point(e));
    return;
  }
  active = { points: [point(e)], color: "#202936", width: width.value };
  draw();
}
function move(e: PointerEvent) {
  if (e.pointerId !== pointer) return;
  if (eraser.value) {
    erase(point(e));
    return;
  }
  if (!active) return;
  e.preventDefault();
  for (const event of e.getCoalescedEvents?.() || [e])
    active.points.push(point(event));
  draw();
}
function end(e: PointerEvent) {
  if (e.pointerId !== pointer) return;
  if (active) {
    update([...props.modelValue.strokes, active]);
    active = null;
    redoStack.value = [];
  }
  pointer = -1;
  draw();
}
function cancel() {
  if (active) update([...props.modelValue.strokes, active]);
  active = null;
  pointer = -1;
  draw();
}
function averageTouchY(touches: TouchList) {
  let sum = 0;
  for (let i = 0; i < touches.length; i++) sum += touches[i].clientY;
  return sum / touches.length;
}
// 进入双指滚动时放弃正在画的那一笔，避免第二根手指落下时留下误触笔迹。
function cancelStroke() {
  if (pointer >= 0) {
    try {
      if (canvas.value?.hasPointerCapture(pointer))
        canvas.value.releasePointerCapture(pointer);
    } catch {
      /* 指针捕获可能已被浏览器释放 */
    }
  }
  pointer = -1;
  active = null;
  draw();
}
function scrollByFinger(deltaY: number) {
  // 手指向下（deltaY > 0）应把内容往下拖，即减小滚动偏移。
  let remain = -deltaY;
  const el = scroller.value;
  if (el) {
    const max = Math.max(0, el.scrollHeight - el.clientHeight);
    if (max > 0) {
      const next = Math.max(0, Math.min(max, el.scrollTop + remain));
      remain -= next - el.scrollTop;
      el.scrollTop = next;
    }
  }
  if (Math.abs(remain) > 0.01) window.scrollBy(0, remain);
}
function touchStart(e: TouchEvent) {
  if (e.touches.length < 2) return;
  if (touchScrolling) return;
  // 双指落下：中止正在进行的书写/擦除，改为滚动页面（平均 Y 位移）。
  cancelStroke();
  touchScrolling = true;
  lastTouchY = averageTouchY(e.touches);
}
function touchMove(e: TouchEvent) {
  if (e.touches.length >= 2) {
    if (!touchScrolling) {
      cancelStroke();
      touchScrolling = true;
      lastTouchY = averageTouchY(e.touches);
    }
    if (e.cancelable) e.preventDefault();
    const y = averageTouchY(e.touches);
    const dy = lastTouchY === null ? 0 : y - lastTouchY;
    lastTouchY = y;
    if (dy) scrollByFinger(dy);
    return;
  }
  // 手写区内单指不滚动页面（单指专用于书写 / 擦除）。
  if (e.cancelable) e.preventDefault();
  lastTouchY = null;
}
function touchEnd(e: TouchEvent) {
  if (e.touches.length < 2) {
    touchScrolling = false;
    lastTouchY = null;
  }
}
function undo() {
  const previous = undoStack.value.pop();
  if (previous) {
    redoStack.value.push(props.modelValue.strokes);
    emit("update:modelValue", { ...props.modelValue, strokes: previous });
  }
}
function redo() {
  const next = redoStack.value.pop();
  if (next) {
    undoStack.value.push(props.modelValue.strokes);
    emit("update:modelValue", { ...props.modelValue, strokes: next });
  }
}
async function loadImage() {
  const version = ++loadVersion;
  background = undefined;
  imageError.value = false;
  height.value = 900;
  if (props.backgroundURL) {
    const img = new Image();
    try {
      await new Promise<void>((resolve, reject) => {
        img.onload = () => resolve();
        img.onerror = reject;
        img.src = props.backgroundURL!;
      });
      if (version !== loadVersion) return;
      background = img;
      height.value = Math.round((1000 * img.naturalHeight) / img.naturalWidth);
    } catch {
      if (version !== loadVersion) return;
      imageError.value = true;
    }
  }
  await nextTick();
  draw();
}
function blob(): Promise<Blob> {
  draw();
  return new Promise((resolve, reject) =>
    canvas.value!.toBlob(
      (b) => (b ? resolve(b) : reject(new Error("手写图片生成失败"))),
      "image/png",
    ),
  );
}
defineExpose({ blob });
watch(() => props.modelValue, draw, { deep: true });
watch(() => props.otherStrokes, draw, { deep: true });
watch(() => props.backgroundURL, loadImage);
onMounted(loadImage);
</script>
<style scoped>
.ink-tools {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  margin-bottom: 12px;
}
.ink-tools label {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13px;
}
.ink-tools input {
  width: 80px;
}
.ink-scroll {
  overflow: auto;
  border: 1px solid var(--line);
  border-radius: 10px;
  max-height: 70dvh;
  background: white;
}
.ink-scroll canvas {
  display: block;
  height: auto;
  touch-action: none;
  min-width: 100%;
}
.ink-tools .el-button {
  min-height: 44px;
  margin: 0;
}
@media print {
  .ink-tools {
    display: none;
  }
  .ink-scroll {
    max-height: none;
  }
}
</style>
