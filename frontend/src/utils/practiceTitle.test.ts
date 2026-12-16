import { describe, expect, it } from "vitest";
import { practiceTitle } from "./practiceTitle";

describe("practice titles", () => {
  it("uses local time when a name is empty", () => {
    expect(practiceTitle(" ", new Date(2026, 11, 14, 22, 1))).toBe("26-12.14-22:01");
    expect(practiceTitle("", new Date(2026, 0, 4, 0, 9))).toBe("26-01.04-00:09");
  });
  it("keeps the user supplied title", () => {
    expect(practiceTitle("  第一章  ")).toBe("第一章");
  });
});
