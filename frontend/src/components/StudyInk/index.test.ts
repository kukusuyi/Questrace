// @vitest-environment jsdom
import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, expect, it, vi } from "vitest";
import StudyInk from "./index.vue";

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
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

function mountInk(backgroundURL: string | null = "page.png") {
  const images: HTMLImageElement[] = [];
  vi.stubGlobal("Image", function () {
    const image = document.createElement("img");
    images.push(image);
    return image;
  });
  vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue({
    fillRect: vi.fn(),
    beginPath: vi.fn(),
    moveTo: vi.fn(),
    lineTo: vi.fn(),
    stroke: vi.fn(),
  } as unknown as CanvasRenderingContext2D);
  const wrapper = mount(StudyInk, {
    props: {
      backgroundURL: backgroundURL ?? undefined,
      modelValue: { source_file_id: 7, strokes: [] },
    },
    global: { stubs: { ElCheckbox: true, ElButton: true } },
  });
  const canvas = wrapper.get("canvas");
  canvas.element.setPointerCapture = vi.fn();
  vi.spyOn(canvas.element, "getBoundingClientRect").mockReturnValue(
    new DOMRect(0, 0, 1000, 900),
  );
  async function write() {
    const pen = { pointerId: 1, pointerType: "pen", clientX: 500, clientY: 450 };
    await canvas.trigger("pointerdown", pen);
    await canvas.trigger("pointerup", pen);
  }
  return { wrapper, images, write };
}

it("allows writing on the blank page after the background fails", async () => {
  const { wrapper, images, write } = mountInk();
  await write();
  expect(wrapper.emitted("update:modelValue")).toBeUndefined();

  images[0].dispatchEvent(new Event("error"));
  await flushPromises();
  expect(wrapper.find('[role="alert"]').exists()).toBe(true);
  await write();
  expect(wrapper.emitted("update:modelValue")).toMatchObject([
    [{ source_file_id: 7, strokes: [{ points: [{ x: 0.5, y: 0.5 }] }] }],
  ]);

  await wrapper.setProps({ readonly: true });
  await write();
  expect(wrapper.emitted("update:modelValue")).toHaveLength(1);
});

it("ignores failures from an old background while the new one loads", async () => {
  const { wrapper, images, write } = mountInk();
  await wrapper.setProps({ backgroundURL: "next.png" });
  images[0].dispatchEvent(new Event("error"));
  await flushPromises();
  expect(wrapper.find('[role="alert"]').exists()).toBe(false);
  await write();
  expect(wrapper.emitted("update:modelValue")).toBeUndefined();
});

it("shows a two-finger hint and scrolls by the average movement of two fingers", async () => {
  const { wrapper } = mountInk(null);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  expect(wrapper.text()).toContain("双指");
  const shell = wrapper.get(".ink-shell").element;
  touch(shell, "touchstart", [200, 300]);
  const move = touch(shell, "touchmove", [170, 270]);
  expect(move.defaultPrevented).toBe(true);
  expect(scrollBy).toHaveBeenCalledWith(0, 30);
});

it("keeps one-finger touches in the ink area from scrolling and still allows pen writing", async () => {
  const { wrapper, write } = mountInk(null);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  const shell = wrapper.get(".ink-shell").element;
  touch(shell, "touchstart", [300]);
  const move = touch(shell, "touchmove", [120]);
  expect(move.defaultPrevented).toBe(true);
  expect(scrollBy).not.toHaveBeenCalled();
  touch(shell, "touchend", []);
  await write();
  expect(wrapper.emitted("update:modelValue")).toHaveLength(1);
});

it("drops an in-progress stroke when the second finger starts a scroll", async () => {
  const { wrapper } = mountInk(null);
  const scrollBy = vi.spyOn(window, "scrollBy").mockImplementation(() => {});
  const canvas = wrapper.get("canvas");
  await canvas.trigger("pointerdown", {
    pointerId: 1,
    pointerType: "pen",
    clientX: 500,
    clientY: 450,
  });
  const shell = wrapper.get(".ink-shell").element;
  touch(shell, "touchstart", [200, 300]);
  touch(shell, "touchmove", [190, 290]);
  await canvas.trigger("pointerup", {
    pointerId: 1,
    pointerType: "pen",
    clientX: 500,
    clientY: 450,
  });
  expect(wrapper.emitted("update:modelValue")).toBeUndefined();
  expect(scrollBy).toHaveBeenCalledWith(0, 10);
});
