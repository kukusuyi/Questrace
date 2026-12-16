import { describe, it, expect, vi } from "vitest";
vi.mock("./http", () => ({
  httpGet: vi.fn(),
  httpPost: vi.fn(),
  httpPut: vi.fn(),
  httpDelete: vi.fn(),
}));
import { httpDelete, httpPost } from "./http";
import {
  deleteAttempt,
  emptyQuestion,
  saveQuestion,
  createPaper,
} from "./study.api";
describe("study request contracts", () => {
  it("can save a question after the shared subject picker adds analysis state", async () => {
    const q = Object.assign(emptyQuestion(), {
      subject_id: "math_grad",
      question_core: "x",
      classification_status: "confirmed",
      analysis_stale: false,
      analysis_confirmed: false,
      chapter_locked: true,
      suggested_subject: "",
    });
    await saveQuestion(q);
    const payload = vi.mocked(httpPost).mock.calls.slice(-1)[0][1] as Record<
      string,
      unknown
    >;
    expect(payload.subject_id).toBe("math_grad");
    expect(payload.question_core).toBe("x");
    expect(payload).not.toHaveProperty("classification_status");
    expect(payload).not.toHaveProperty("suggested_subject");
  });
  it("does not send shared classification UI fields in a paper request", async () => {
    await createPaper({
      subject_id: "math_grad",
      count: 5,
      mode: "practice",
      suggested_subject: "",
      analysis_stale: false,
    });
    const payload = vi.mocked(httpPost).mock.calls.slice(-1)[0][1];
    expect(payload).toEqual({
      subject_id: "math_grad",
      count: 5,
      mode: "practice",
    });
  });
  it("keeps the manual strategy and question ids in a paper request", async () => {
    await createPaper({
      subject_id: "math_grad",
      strategy: "manual",
      question_ids: [11, 7, 3],
      count: 3,
      mode: "practice",
    });
    const payload = vi.mocked(httpPost).mock.calls.slice(-1)[0][1];
    expect(payload).toMatchObject({
      strategy: "manual",
      question_ids: [11, 7, 3],
      count: 3,
    });
    expect(payload).not.toHaveProperty("classification_status");
  });
  it("deletes an attempt through the study attempts endpoint", async () => {
    vi.mocked(httpDelete).mockResolvedValueOnce(true);
    await expect(deleteAttempt(12)).resolves.toBe(true);
    expect(httpDelete).toHaveBeenCalledWith("/api/v1/study/attempts/12");
  });
  it("adds created_at to newly created questions", () => {
    expect(emptyQuestion()).toHaveProperty("created_at", 0);
  });
});
