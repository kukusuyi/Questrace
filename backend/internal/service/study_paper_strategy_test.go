package service

import (
	"context"
	"testing"
	"time"
)

func studyAssertPaperIDs(t *testing.T, p StudyPaper, want ...int64) {
	t.Helper()
	got := make([]int64, len(p.Items))
	for i := range p.Items {
		got[i] = p.Items[i].ID
	}
	if len(got) != len(want) {
		t.Fatalf("paper ids = %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("paper ids = %v, want %v", got, want)
		}
	}
}

func studyTestSetCreatedAt(t *testing.T, s StudyService, qid, unix int64) {
	t.Helper()
	value := time.Unix(unix, 0).UTC().Format("2006-01-02 15:04:05")
	if _, err := s.DB.Exec(`UPDATE wrong_question SET created_at=? WHERE id=?`, value, qid); err != nil {
		t.Fatalf("set created_at for %d: %v", qid, err)
	}
}

func studyTestSetMastery(t *testing.T, s StudyService, qid int64, mastery string) {
	t.Helper()
	if _, err := s.DB.Exec(`UPDATE wrong_question SET mastery_status=? WHERE id=?`, mastery, qid); err != nil {
		t.Fatalf("set mastery for %d: %v", qid, err)
	}
}

func studyTestSetLegacyWrong(t *testing.T, s StudyService, qid int64) {
	t.Helper()
	if _, err := s.DB.Exec(`UPDATE question_learning SET legacy_wrong=1 WHERE question_id=?`, qid); err != nil {
		t.Fatalf("set legacy_wrong for %d: %v", qid, err)
	}
}

func TestStudyRecentStrategyOrdersByCreatedAt(t *testing.T) {
	s := newStudyTest(t)
	first := studyTestQuestion(t, s)
	second := studyTestQuestion(t, s)
	third := studyTestQuestion(t, s)

	base := time.Date(2026, 1, 3, 0, 0, 0, 0, time.UTC).Unix()
	studyTestSetCreatedAt(t, s, first.ID, base)
	studyTestSetCreatedAt(t, s, second.ID, base-2*86400)
	studyTestSetCreatedAt(t, s, third.ID, base-86400)

	// The question API exposes the same created_at value used for ordering.
	reloaded, err := s.Question(1, first.ID)
	if err != nil {
		t.Fatal(err)
	}
	if reloaded.CreatedAt != base {
		t.Fatalf("Question.CreatedAt = %d, want %d", reloaded.CreatedAt, base)
	}

	p, err := s.CreatePaper(1, StudyPaperInput{Strategy: "recent", Count: 10})
	if err != nil {
		t.Fatalf("recent paper: %v", err)
	}
	studyAssertPaperIDs(t, p, first.ID, third.ID, second.ID)
	if p.Items[0].CreatedAt != base {
		t.Fatalf("paper item created_at = %d, want %d", p.Items[0].CreatedAt, base)
	}

	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "recent", Count: 2})
	if err != nil {
		t.Fatalf("recent paper count 2: %v", err)
	}
	studyAssertPaperIDs(t, p, first.ID, third.ID)

	// Same-second ties fall back to the newer id first.
	studyTestSetCreatedAt(t, s, third.ID, base)
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "recent", Count: 10})
	if err != nil {
		t.Fatalf("recent tie paper: %v", err)
	}
	studyAssertPaperIDs(t, p, third.ID, first.ID, second.ID)

	// Existing filters still restrict the recent pool.
	if _, err := s.DB.Exec(`UPDATE wrong_question SET chapter='其它' WHERE id=?`, second.ID); err != nil {
		t.Fatal(err)
	}
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "recent", Chapter: "基础", Count: 10})
	if err != nil {
		t.Fatalf("recent filtered paper: %v", err)
	}
	studyAssertPaperIDs(t, p, third.ID, first.ID)

	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "recent", Chapter: "没有的章节", Count: 10})
	studyAssertAppError(t, err, 400, "没有符合条件的题目，请先导入或调整筛选")
}

func TestStudyMasteryStrategyOrdersWrongQuestionsByMastery(t *testing.T) {
	s := newStudyTest(t)
	qUnmastered := studyTestQuestion(t, s)
	qLearningLow := studyTestQuestion(t, s)
	qLearningHigh := studyTestQuestion(t, s)
	qMastered := studyTestQuestion(t, s)
	qUnknown := studyTestQuestion(t, s)
	qFresh := studyTestQuestion(t, s)

	// qLearningHigh enters the wrong pool through an actual incorrect grade.
	attempt := studyTestAttempt(t, s, qLearningHigh, "B", "certain")
	studyDrainJobs(t, s)
	if _, err := s.Attempt(1, attempt.ID); err != nil {
		t.Fatal(err)
	}
	for _, id := range []int64{qUnmastered.ID, qLearningLow.ID, qMastered.ID, qUnknown.ID} {
		studyTestSetLegacyWrong(t, s, id)
	}
	studyTestSetMastery(t, s, qLearningLow.ID, "learning")
	studyTestSetMastery(t, s, qLearningHigh.ID, "learning")
	studyTestSetMastery(t, s, qMastered.ID, "mastered")
	studyTestSetMastery(t, s, qUnknown.ID, "unknown")
	// A non-wrong question never enters the mastery pool, even when marked
	// learning.
	studyTestSetMastery(t, s, qFresh.ID, "learning")
	studyTestSetMastery(t, s, qUnmastered.ID, "unmastered")

	p, err := s.CreatePaper(1, StudyPaperInput{Strategy: "mastery", Count: 10})
	if err != nil {
		t.Fatalf("mastery paper: %v", err)
	}
	// unmastered → learning (newest id first) → mastered → unknown; fresh excluded.
	studyAssertPaperIDs(t, p, qUnmastered.ID, qLearningHigh.ID, qLearningLow.ID, qMastered.ID, qUnknown.ID)

	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "mastery", Count: 2})
	if err != nil {
		t.Fatalf("mastery paper count 2: %v", err)
	}
	studyAssertPaperIDs(t, p, qUnmastered.ID, qLearningHigh.ID)

	// Existing filters still restrict the mastery pool.
	if _, err := s.DB.Exec(`UPDATE wrong_question SET chapter='其它' WHERE id=?`, qMastered.ID); err != nil {
		t.Fatal(err)
	}
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "mastery", Chapter: "基础", Count: 10})
	if err != nil {
		t.Fatalf("mastery filtered paper: %v", err)
	}
	studyAssertPaperIDs(t, p, qUnmastered.ID, qLearningHigh.ID, qLearningLow.ID, qUnknown.ID)

	_, err = s.CreatePaper(2, StudyPaperInput{Strategy: "mastery", Count: 10})
	studyAssertAppError(t, err, 400, "没有符合条件的题目，请先导入或调整筛选")
}

func TestStudyManualStrategyValidatesAndKeepsOrder(t *testing.T) {
	s := newStudyTest(t)
	a := studyTestQuestion(t, s)
	b := studyTestQuestion(t, s)
	c := studyTestQuestion(t, s)

	p, err := s.CreatePaper(1, StudyPaperInput{Strategy: "manual", IDs: []int64{c.ID, a.ID, c.ID}})
	if err != nil {
		t.Fatalf("manual paper: %v", err)
	}
	// The caller's order is kept and duplicates collapse.
	studyAssertPaperIDs(t, p, c.ID, a.ID)
	if b.ID == a.ID || b.ID == c.ID {
		t.Fatal("unexpected duplicate question id")
	}

	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "manual"})
	studyAssertAppError(t, err, 400, "请先手动勾选要练习的题目")
	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "manual", IDs: []int64{}})
	studyAssertAppError(t, err, 400, "请先手动勾选要练习的题目")

	// Foreign or unknown question ids fail with the regular not-found error.
	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "manual", IDs: []int64{a.ID, 999999}})
	studyAssertAppError(t, err, 404, "题目不存在")
	foreign, err := s.SaveQuestion(context.Background(), 2, StudyQuestion{SubjectID: "math_grad", Core: "2+2 等于？", Type: "single", Options: []string{"4", "5"}, Reference: "A", Confirmed: true, Score: 5, Chapter: "基础", Knowledge: []string{"加法"}})
	if err != nil {
		t.Fatal(err)
	}
	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "manual", IDs: []int64{a.ID, foreign.ID}})
	studyAssertAppError(t, err, 404, "题目不存在")

	// The existing 1–100 validation still applies.
	tooMany := make([]int64, 101)
	for i := range tooMany {
		tooMany[i] = a.ID
	}
	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "manual", IDs: tooMany})
	studyAssertAppError(t, err, 400, "题数应为 1–100，时长不超过 1440 分钟")
}

func TestStudyLegacyStrategiesUnchanged(t *testing.T) {
	s := newStudyTest(t)
	a := studyTestQuestion(t, s)
	b := studyTestQuestion(t, s)
	c := studyTestQuestion(t, s)

	// No strategy and no question_ids keeps the historical id-ascending order.
	p, err := s.CreatePaper(1, StudyPaperInput{Count: 10})
	if err != nil {
		t.Fatalf("default paper: %v", err)
	}
	studyAssertPaperIDs(t, p, a.ID, b.ID, c.ID)

	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "sequential", Count: 10})
	if err != nil {
		t.Fatalf("sequential paper: %v", err)
	}
	studyAssertPaperIDs(t, p, a.ID, b.ID, c.ID)

	// Legacy question_ids without a strategy still use the caller's order.
	p, err = s.CreatePaper(1, StudyPaperInput{IDs: []int64{c.ID, a.ID}})
	if err != nil {
		t.Fatalf("legacy id paper: %v", err)
	}
	studyAssertPaperIDs(t, p, c.ID, a.ID)

	// A strategy with question_ids still goes through the same id path.
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "random", IDs: []int64{c.ID, a.ID}})
	if err != nil {
		t.Fatalf("random id paper: %v", err)
	}
	studyAssertPaperIDs(t, p, c.ID, a.ID)

	_, err = s.CreatePaper(1, StudyPaperInput{Strategy: "newest"})
	studyAssertAppError(t, err, 400, "选题方式无效")

	// The old wrong-only strategy still returns only wrong questions.
	studyTestSetLegacyWrong(t, s, b.ID)
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "wrong", Count: 10})
	if err != nil {
		t.Fatalf("wrong paper: %v", err)
	}
	studyAssertPaperIDs(t, p, b.ID)

	// Random still selects the whole eligible pool.
	p, err = s.CreatePaper(1, StudyPaperInput{Strategy: "random", Count: 10})
	if err != nil {
		t.Fatalf("random paper: %v", err)
	}
	if len(p.Items) != 3 {
		t.Fatalf("random paper has %d items, want 3", len(p.Items))
	}
	seen := map[int64]bool{}
	for _, q := range p.Items {
		seen[q.ID] = true
	}
	for _, id := range []int64{a.ID, b.ID, c.ID} {
		if !seen[id] {
			t.Fatalf("random paper missing question %d", id)
		}
	}

	_, err = s.CreatePaper(2, StudyPaperInput{Strategy: "recent", Count: 10})
	studyAssertAppError(t, err, 400, "没有符合条件的题目，请先导入或调整筛选")
	_, err = s.CreatePaper(2, StudyPaperInput{Strategy: "wrong", Count: 10})
	studyAssertAppError(t, err, 400, "没有符合条件的题目，请先导入或调整筛选")
}
