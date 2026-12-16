import {
  enableAutoUnmount,
  flushPromises,
  mount,
  type VueWrapper,
} from "@vue/test-utils";
import ElementPlus from "element-plus";
import { nextTick } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { httpDelete, httpGet, httpPost } from "@/api/http";
import { emptyQuestion, type StudyQuestion } from "@/api/study.api";
import StudyPracticePage from "./StudyPracticePage.vue";

const mocks = vi.hoisted(() => ({
  push: vi.fn(),
  confirm: vi.fn(),
  success: vi.fn(),
  error: vi.fn(),
  warning: vi.fn(),
  info: vi.fn(),
}));

vi.mock("vue-router", () => ({
  useRoute: () => ({ query: {} }),
  useRouter: () => ({ push: mocks.push }),
}));
vi.mock("element-plus", async (importOriginal) => {
  const actual = await importOriginal<typeof import("element-plus")>();
  return {
    ...actual,
    ElMessage: {
      success: mocks.success,
      error: mocks.error,
      warning: mocks.warning,
      info: mocks.info,
    },
    ElMessageBox: { ...actual.ElMessageBox, confirm: mocks.confirm },
  };
});
vi.mock("@/api/http", () => ({
  httpGet: vi.fn(),
  httpPost: vi.fn(),
  httpPut: vi.fn(),
  httpDelete: vi.fn(),
}));

enableAutoUnmount(afterEach);
afterEach(() => {
  vi.clearAllMocks();
});

function makeQuestion(
  id: number,
  overrides: Partial<StudyQuestion> = {},
): StudyQuestion {
  return {
    ...emptyQuestion(),
    id,
    question_core: `第 ${id} 题：求函数 $f(x)=x^${id}$ 的导数`,
    created_at: 1760000000 + id,
    subject: "高等数学",
    chapter: "导数",
    question_type: "single",
    mastery_status: "unmastered",
    ...overrides,
  };
}

const questionsFixture: StudyQuestion[] = [
  makeQuestion(1, { mastery_status: "mastered", created_at: 1760000100 }),
  makeQuestion(2, { mastery_status: "learning" }),
  makeQuestion(3),
];

let sessions: Array<{
  id: number;
  paper_id: number;
  title: string;
  status: string;
  revision: number;
  created_at: number;
}> = [];

beforeEach(() => {
  mocks.confirm.mockResolvedValue("confirm");
  sessions = [
    {
      id: 21,
      paper_id: 101,
      title: "高数期末卷",
      status: "submitted",
      revision: 1,
      created_at: 1760000000,
    },
    {
      id: 22,
      paper_id: 102,
      title: "线代小测",
      status: "draft",
      revision: 1,
      created_at: 1760000500,
    },
  ];
  vi.mocked(httpGet).mockImplementation(async (url: string) => {
    if (url.endsWith("/attempts")) return structuredClone(sessions);
    if (url.endsWith("/questions")) return structuredClone(questionsFixture);
    throw new Error(`unexpected GET ${url}`);
  });
  vi.mocked(httpPost).mockImplementation(async (url: string, body?: unknown) => {
    if (url.endsWith("/papers")) {
      const ids = (body as { question_ids?: number[] } | undefined)?.question_ids;
      const items = ids
        ? questionsFixture.filter((q) => ids.includes(q.id))
        : questionsFixture;
      return {
        id: 301,
        title: "练习卷",
        mode: "practice",
        duration_minutes: 0,
        created_at: 0,
        items: structuredClone(items),
      };
    }
    if (url.endsWith("/attempts")) {
      return {
        id: 401,
        paper_id: 301,
        status: "draft",
        revision: 0,
        answers: {},
        elapsed_seconds: 0,
        created_at: 0,
        paper: {
          id: 301,
          title: "练习卷",
          mode: "practice",
          duration_minutes: 0,
          created_at: 0,
          items: [],
        },
        grades: [],
        grade_history: [],
        conflicts: [],
      };
    }
    throw new Error(`unexpected POST ${url}`);
  });
  vi.mocked(httpDelete).mockResolvedValue(true);
});

type PageState = {
  form: {
    subject_id: string;
    course_id: string;
    chapter: string;
    title: string;
    strategy: string;
    question_type: string;
    difficulty_level: number;
    collection_name: string;
    count: number;
    mode: string;
    duration_minutes: number;
  };
  strategies: Record<string, string>;
};

function state(wrapper: VueWrapper) {
  return wrapper.vm as unknown as PageState;
}

async function showPage() {
  const wrapper = mount(StudyPracticePage, {
    global: {
      plugins: [ElementPlus],
      stubs: {
        RouterLink: true,
        SubjectPicker: true,
        ElDialog: {
          props: ["modelValue"],
          template:
            '<div v-if="modelValue" class="manual-dialog"><slot /><slot name="footer" /></div>',
        },
      },
    },
  });
  await flushPromises();
  return wrapper;
}

async function clickButton(wrapper: VueWrapper, text: string) {
  const normalized = text.replace(/\s+/g, "");
  const button = wrapper
    .findAll("button")
    .find((b) => b.text().replace(/\s+/g, "") === normalized);
  if (!button) throw new Error(`未找到按钮: ${text}`);
  await button.trigger("click");
  await flushPromises();
}

async function openManualDialog(wrapper: VueWrapper) {
  const vm = state(wrapper);
  vm.form.strategy = "manual";
  await nextTick();
  await clickButton(wrapper, "选择题目（已选 0 题）");
  return wrapper.findAll(".manual-row");
}

describe("manual question picking", () => {
  it("offers recent, mastery and manual strategies", async () => {
    const wrapper = await showPage();
    const vm = state(wrapper);
    expect(vm.strategies.recent).toBe("按录入时间");
    expect(vm.strategies.mastery).toBe("按错题掌握程度");
    expect(vm.strategies.manual).toBe("手动勾选题目");
    vm.form.strategy = "manual";
    await nextTick();
    expect(wrapper.text()).toContain("选择题目（已选 0 题）");
  });

  it("loads questions for the current filters and shows stem, created time and mastery", async () => {
    const wrapper = await showPage();
    Object.assign(state(wrapper).form, {
      subject_id: "math_grad",
      course_id: "course-1",
      chapter: "导数",
      question_type: "single",
      collection_name: "课后习题",
      difficulty_level: 2,
    });
    const rows = await openManualDialog(wrapper);
    const calls = vi
      .mocked(httpGet)
      .mock.calls.filter(([url]) => String(url).endsWith("/questions"));
    expect(calls).toHaveLength(1);
    expect(calls[0][1]).toEqual({
      limit: 200,
      subject_id: "math_grad",
      course_id: "course-1",
      chapter: "导数",
      question_type: "single",
      collection_name: "课后习题",
      difficulty_level: 2,
    });
    expect(rows).toHaveLength(3);
    const first = rows[0].text();
    expect(first).toContain("第 1 题：求函数");
    expect(first).toContain("录入时间");
    expect(first).toContain("已掌握");
    expect(first).toContain("高等数学");
    expect(first).toContain("单选题");
    expect(rows[1].text()).toContain("学习中");
    expect(rows[2].text()).toContain("未掌握");
  });

  it("supports keyword search, select all and clear", async () => {
    const wrapper = await showPage();
    await openManualDialog(wrapper);

    await clickButton(wrapper, "全选当前列表");
    expect(wrapper.get(".manual-count").text()).toContain("已选 3 题");
    expect(wrapper.findAll(".manual-row.selected")).toHaveLength(3);

    await clickButton(wrapper, "清空");
    expect(wrapper.get(".manual-count").text()).toContain("已选 0 题");
    expect(wrapper.findAll(".manual-row.selected")).toHaveLength(0);

    await wrapper.find(".manual-toolbar input").setValue(" 导数 ");
    await clickButton(wrapper, "搜索");
    const last = vi
      .mocked(httpGet)
      .mock.calls.filter(([url]) => String(url).endsWith("/questions"))
      .at(-1);
    expect(last?.[1]).toEqual({ limit: 200, keyword: "导数" });
  });

  it("requires a manual selection, then posts the selected ids in order", async () => {
    const wrapper = await showPage();
    state(wrapper).form.strategy = "manual";
    state(wrapper).form.question_type = "single";
    await nextTick();

    await wrapper.get("form").trigger("submit");
    await flushPromises();
    expect(wrapper.text()).toContain("请先手动勾选要练习的题目");
    expect(mocks.warning).toHaveBeenCalledWith("请先手动勾选要练习的题目");
    expect(httpPost).not.toHaveBeenCalled();

    const rows = await openManualDialog(wrapper);
    await rows[1].trigger("click");
    await rows[2].find('input[type="checkbox"]').setValue(true);
    await nextTick();
    expect(wrapper.get(".manual-count").text()).toContain("已选 2 题");
    expect(wrapper.findAll(".manual-row.selected")).toHaveLength(2);

    await clickButton(wrapper, "确定选择");
    expect(wrapper.find(".manual-dialog").exists()).toBe(false);
    expect(wrapper.text()).toContain("选择题目（已选 2 题）");

    await wrapper.get("form").trigger("submit");
    await flushPromises();

    const paperCall = vi
      .mocked(httpPost)
      .mock.calls.find(([url]) => String(url).endsWith("/papers"));
    expect(paperCall).toBeTruthy();
    expect(paperCall?.[1]).toMatchObject({
      strategy: "manual",
      question_ids: [2, 3],
      count: 2,
      question_type: "single",
      mode: "practice",
      duration_minutes: 0,
    });
    expect(mocks.push).toHaveBeenCalledWith("/practice/401");
    expect(mocks.error).not.toHaveBeenCalled();
  });
});

describe("practice record deletion", () => {
  function deleteButton(wrapper: VueWrapper, index = 0) {
    const row = wrapper.findAll(".row")[index];
    const button = row.findAll("button").find((b) => b.text() === "删除");
    if (!button) throw new Error("未找到删除按钮");
    return button;
  }

  it("deletes a record after confirmation and removes it from the list", async () => {
    const wrapper = await showPage();
    expect(wrapper.findAll(".row")).toHaveLength(2);

    await deleteButton(wrapper).trigger("click");
    await flushPromises();

    expect(mocks.confirm).toHaveBeenCalledTimes(1);
    expect(String(mocks.confirm.mock.calls[0][0])).toContain("高数期末卷");
    expect(httpDelete).toHaveBeenCalledWith("/api/v1/study/attempts/21");
    expect(wrapper.findAll(".row")).toHaveLength(1);
    expect(wrapper.text()).not.toContain("高数期末卷");
    expect(wrapper.text()).toContain("线代小测");
    expect(mocks.success).toHaveBeenCalledWith("练习记录已删除");
  });

  it("keeps the record when the confirmation is cancelled", async () => {
    mocks.confirm.mockRejectedValueOnce("cancel");
    const wrapper = await showPage();

    await deleteButton(wrapper).trigger("click");
    await flushPromises();

    expect(httpDelete).not.toHaveBeenCalled();
    expect(wrapper.findAll(".row")).toHaveLength(2);
    expect(mocks.success).not.toHaveBeenCalled();
  });

  it("shows an error and keeps the record when deletion fails", async () => {
    vi.mocked(httpDelete).mockRejectedValueOnce(new Error("删除失败：记录已锁定"));
    const wrapper = await showPage();

    await deleteButton(wrapper).trigger("click");
    await flushPromises();

    expect(mocks.error).toHaveBeenCalledWith("删除失败：记录已锁定");
    expect(wrapper.findAll(".row")).toHaveLength(2);
    expect(wrapper.text()).toContain("高数期末卷");
    expect(mocks.success).not.toHaveBeenCalled();
  });
});
