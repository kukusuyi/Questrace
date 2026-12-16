import { ElMessageBox } from "element-plus";

export function practiceTitle(value = "", at = new Date()) {
  const two = (n: number) => String(n).padStart(2, "0");
  return value.trim() ||
    `${two(at.getFullYear() % 100)}-${two(at.getMonth() + 1)}.${two(at.getDate())}-${two(at.getHours())}:${two(at.getMinutes())}`;
}

export async function askPracticeTitle(current?: string, created?: number) {
  const date = created ? new Date(created * 1000) : undefined;
  try {
    const { value } = await ElMessageBox.prompt(
      "试卷名称（可选）",
      current === undefined ? "自选练习" : "重命名练习",
      {
        inputValue: current ?? "",
        inputPlaceholder: practiceTitle("", date),
        inputValidator: (v) => Array.from(v || "").length <= 72 || "名称最多 72 个字",
        confirmButtonText: current === undefined ? "开始练习" : "保存",
        cancelButtonText: "取消",
      },
    );
    return practiceTitle(value || "", date);
  } catch (error) {
    if (error !== "cancel" && error !== "close") throw error;
  }
}
