import { enableAutoUnmount, flushPromises, mount } from "@vue/test-utils";
import ElementPlus from "element-plus";
import { afterEach, expect, it, vi } from "vitest";
import { httpGet, httpPost, httpPut } from "@/api/http";
import { emptyAnswer, emptyQuestion } from "@/api/study.api";
import StudyAttemptPage from "./StudyAttemptPage.vue";

vi.mock("@/api/http", () => ({
  httpGet: vi.fn(), httpPost: vi.fn(), httpPut: vi.fn(),
}));
vi.mock("@/relay", () => ({ isRelay: { value: false } }));
vi.mock("@/stores/auth.store", () => ({ useAuthStore: () => ({}) }));
vi.mock("vue-router", () => ({
  useRoute: () => ({ params: { id: 5 } }),
  useRouter: () => ({}),
  onBeforeRouteLeave: vi.fn(),
}));

enableAutoUnmount(afterEach);
afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  vi.clearAllMocks();
});

const failed = {
  id: 10, kind: "grade", resource_id: 5, question_id: 7,
  status: "failed", error: "批改中断，请手动重试",
};
const grade = { id: 9, question_id: 7, feedback: "上次成绩", verdict: "correct" };
function attemptData() {
  return {
    id: 5, status: "submitted", elapsed_seconds: 0, conflicts: [],
    paper: { items: [{ ...emptyQuestion(), id: 7 }], mode: "practice" },
    answers: { 7: { ...emptyAnswer(), submitted: true } },
    grades: [grade], grade_history: [],
  };
}
async function showPage(data: object, jobs: object[]) {
  vi.mocked(httpGet).mockImplementation(async (url) => {
    if (url.endsWith("/jobs")) return structuredClone(jobs);
    if (url.endsWith("/files/11")) return { url: "broken.png" };
    return data;
  });
  const wrapper = mount(StudyAttemptPage, {
    global: {
      plugins: [ElementPlus],
      stubs: { StudyInk: true, LatexRenderer: true, ElSelect: true, ElDialog: true },
    },
  });
  await flushPromises();
  return wrapper;
}

it.each([true, false])("retries the failed job, with a prior grade: %s", async (graded) => {
  const data = attemptData();
  if (!graded) data.grades = [];
  const jobs = [{ ...failed, resource_id: 6, id: 11 }, { ...failed }];
  const page = await showPage(data, jobs);
  expect(page.text()).toContain(failed.error);
  expect(page.text()).not.toContain("等待批改");
  expect(page.text()).not.toContain("重新批改");
  if (graded) expect(page.text()).toContain(grade.feedback);
  jobs[1].status = "pending";
  await page.findAll("button").find(b => b.text() === "重试批改")!.trigger("click");
  await flushPromises();
  expect(httpPost).toHaveBeenCalledTimes(1);
  expect(httpPost).toHaveBeenCalledWith("/api/v1/study/jobs/10/retry");
  expect(page.text()).toContain("等待批改");
  expect(page.text()).not.toContain(failed.error);
});

it.each(["running", "done"])("hides failures superseded by a %s job", async (status) => {
  const page = await showPage(attemptData(), [{ ...failed, id: 11, status }, failed]);
  expect(page.text()).not.toContain(failed.error);
  expect(page.text()).not.toContain("重试批改");
  expect(page.text().includes("重新批改")).toBe(status === "done");
});

it.each(["lookup", "export"])("submits the ink on white after image %s fails", async (stage) => {
  const data = attemptData();
  data.status = "draft";
  data.grades = [];
  data.paper.items[0].source_regions = [{
    document_id: 1, file_id: 11, page: 1, x: 0, y: 0, width: 1, height: 1,
  }];
  data.answers[7].submitted = false;
  data.answers[7].pages = [{
    source_file_id: 11,
    strokes: [{ color: "black", width: 2, points: [{ x: 0.5, y: 0.5, pressure: 1 }] }],
  }];
  vi.stubGlobal("Image", class {
    onerror!: () => void;
    set src(_: string) { this.onerror(); }
  });
  const ctx = {
    fillRect: vi.fn(), moveTo: vi.fn(), lineTo: vi.fn(),
    beginPath: vi.fn(), stroke: vi.fn(), drawImage: vi.fn(),
  };
  vi.spyOn(HTMLCanvasElement.prototype, "getContext")
    .mockReturnValue(ctx as unknown as CanvasRenderingContext2D);
  vi.spyOn(HTMLCanvasElement.prototype, "toBlob").mockImplementation(cb => cb(new Blob()));
  vi.mocked(httpPost).mockResolvedValueOnce({ image_id: 22 }).mockResolvedValueOnce(data);
  vi.mocked(httpPut).mockResolvedValue(data);
  if (stage === "lookup") {
    vi.mocked(httpGet).mockResolvedValueOnce(data).mockRejectedValueOnce(new Error("404"));
  }
  const page = await showPage(data, []);
  expect(httpGet).toHaveBeenCalledWith("/api/v1/study/jobs", { attempt_id: 5 });
  await page.findAll("button").find(b => b.text() === "提交本题")!.trigger("click");
  await flushPromises();
  expect(ctx.drawImage).not.toHaveBeenCalled();
  expect(ctx.lineTo).toHaveBeenCalledWith(500.1, 450.1);
  expect(data.answers[7].ink_image_ids).toEqual([22]);
  expect(httpPost).toHaveBeenCalledWith("/api/v1/study/attempts/5/submit", { question_id: 7 });
});

function touch(
  target: Element,
  type: "touchstart" | "touchmove" | "touchend",
  clientYs: number[],
) {
  const event = new Event(type, { bubbles: true, cancelable: true });
  Object.defineProperty(event, "touches", {
    value: clientYs.map((clientY) => ({ clientY })),
  });
  target.dispatchEvent(event);
  return event;
}

it("tells touch users to scroll the page with two fingers", async () => {
  const page = await showPage(attemptData(), []);
  expect(page.get(".touch-hint").text()).toContain("双指");
});

it("keeps a one-finger gesture on the page from scrolling", async () => {
  const page = await showPage(attemptData(), []);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  const root = page.get(".page-shell").element;
  touch(root, "touchstart", [300]);
  const move = touch(root, "touchmove", [180]);
  expect(move.defaultPrevented).toBe(true);
  expect(scrollBy).not.toHaveBeenCalled();
  touch(root, "touchend", []);
});

it("scrolls the page by the average movement of two fingers", async () => {
  const page = await showPage(attemptData(), []);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  const root = page.get(".page-shell").element;
  touch(root, "touchstart", [200, 300]);
  const move = touch(root, "touchmove", [170, 270]);
  expect(move.defaultPrevented).toBe(true);
  expect(scrollBy).toHaveBeenCalledWith(0, 30);
  touch(root, "touchend", []);
  touch(root, "touchstart", [400]);
  const single = touch(root, "touchmove", [300]);
  expect(single.defaultPrevented).toBe(true);
  expect(scrollBy).toHaveBeenCalledTimes(1);
});

it("does not intercept touches on text inputs", async () => {
  const page = await showPage(attemptData(), []);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  const textarea = page.get("textarea").element;
  touch(textarea, "touchstart", [300]);
  const move = touch(textarea, "touchmove", [200]);
  expect(move.defaultPrevented).toBe(false);
  expect(scrollBy).not.toHaveBeenCalled();
});

it("prevents duplicate regrade and refreshes a replacement grade", async () => {
  const data = attemptData();
  const tasks = [{ ...failed, status: "done", error: "" }];
  const page = await showPage(data, tasks);
  let resolve!: () => void;
  vi.mocked(httpPost).mockImplementationOnce(() => new Promise<void>(r => { resolve = r; }));
  const button = page.findAll("button").find(b => b.text() === "重新批改")!;
  await Promise.all([button.trigger("click"), button.trigger("click")]);
  expect(httpPost).toHaveBeenCalledTimes(1);
  expect(page.text()).toContain("正在提交批改请求");
  expect(page.text()).toContain("上次结果");
  vi.mocked(httpGet).mockImplementation(async url => url.endsWith("/jobs")
    ? [{...tasks[0], id: 11}]
    : {...data, grades: [{...grade, id: 12, feedback: "新的评语"}]});
  resolve();
  await flushPromises();
  expect(page.text()).toContain("新的评语");
  expect(page.text()).not.toContain("上次结果");
  expect(page.text()).toContain("重新批改");
});

it("keeps a five-question window and jumps to the last question", async () => {
  const data = attemptData();
  data.paper.items = Array.from({ length: 100 }, (_, i) => ({
    ...emptyQuestion(), id: i + 1,
  }));
  const page = await showPage(data, []);
  const buttons = () => page.findAll("nav.answer-card button");
  expect(buttons()).toHaveLength(6);
  await buttons()[0].trigger("click");
  expect(buttons()).toHaveLength(101);
  await buttons()[100].trigger("click");
  expect(buttons()).toHaveLength(6);
  expect(buttons()[1].text()).toBe("96");
  expect(page.get("footer").text()).toContain("100 / 100");
});

it("keeps server answers after a failed attempt to adopt a conflicting version", async () => {
  const data = attemptData();
  data.answers[7].text = "server";
  const incoming = { 7: { ...emptyAnswer(), text: "peer" } };
  const page = await showPage({ ...data, conflicts: [{ id: 99, answers: incoming }] }, []);
  vi.mocked(httpPut).mockRejectedValueOnce(new Error("offline")).mockResolvedValueOnce(data);
  await page.findAll("button").find(b => b.text() === "采用这个版本")!.trigger("click");
  await flushPromises();
  expect(httpPut).toHaveBeenNthCalledWith(1, "/api/v1/study/attempts/5",
    expect.objectContaining({ answers: incoming, resolve_conflict_id: 99 }));
  await page.findAll("button").find(b => b.text() === "继续服务器版本")!.trigger("click");
  await flushPromises();
  expect(httpPut).toHaveBeenNthCalledWith(2, "/api/v1/study/attempts/5",
    expect.objectContaining({ answers: { 7: expect.objectContaining({ text: "server" }) } }));
});

it("does not start polling after leaving during the initial load", async () => {
  let complete!: (data: object) => void;
  vi.mocked(httpGet).mockImplementationOnce(() => new Promise(resolve => { complete = resolve; }));
  const page = await showPage(attemptData(), []);
  page.unmount();
  complete(attemptData());
  await flushPromises();
  expect(httpGet).toHaveBeenCalledTimes(1);
});

it("does not overwrite the local draft while waiting for recovery", async () => {
  const key = `questrace:study:${location.origin}:undefined:5`;
  const data = attemptData();
  data.status = "draft";
  data.answers[7].submitted = false;
  const saved = structuredClone(data);
  saved.answers[7].text = "unsynced";
  localStorage.setItem(key, JSON.stringify(saved));
  vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
  try {
    const page = await showPage(data, []);
    expect(page.text()).toContain("恢复本机草稿");
    await vi.advanceTimersByTimeAsync(11000);
    expect(localStorage.getItem(key)).toBe(JSON.stringify(saved));
    expect(httpPut).not.toHaveBeenCalled();
    page.unmount();
  } finally {
    localStorage.removeItem(key);
    vi.useRealTimers();
  }
});
