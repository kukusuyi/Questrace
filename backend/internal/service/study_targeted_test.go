package service

import (
	"context"
	"testing"
)

func TestTargetedPracticeUsesLatestAttemptNotCalendar(t *testing.T) {
	s := newStudyTest(t)
	fresh, wrong, partial, solved, pending := studyTestQuestion(t, s), studyTestQuestion(t, s), studyTestQuestion(t, s), studyTestQuestion(t, s), studyTestQuestion(t, s)
	grade := func(q StudyQuestion, verdict string, score float64) StudyAttempt {
		a := studyTestAttempt(t, s, q, "B", "certain")
		if err := s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: verdict, Score: score}); err != nil {
			t.Fatal(err)
		}
		return a
	}
	grade(wrong, "incorrect", 0)
	grade(partial, "partial", 2)
	old := grade(solved, "incorrect", 0)
	grade(solved, "correct", 5)
	grade(pending, "pending", 0)
	if err := s.CorrectGrade(1, old.ID, solved.ID, StudyGrade{Verdict: "partial", Score: 2}); err != nil {
		t.Fatal(err)
	}
	in := StudyPaperInput{Strategy: "targeted", SubjectID: "math_grad", Chapter: "基础"}
	p, err := s.CreatePaper(1, in)
	if err != nil || len(p.Items) != 3 {
		t.Fatal(p, err)
	}
	for i, id := range []int64{wrong.ID, partial.ID, fresh.ID} {
		if p.Items[i].ID != id || p.Items[i].Reference != "" {
			t.Fatal(p)
		}
	}
	in.Count = 1
	p, err = s.CreatePaper(1, in)
	if err != nil || len(p.Items) != 1 || p.Items[0].ID != wrong.ID {
		t.Fatal(p, err)
	}
	if _, err = s.CreatePaper(2, in); err == nil {
		t.Fatal("another user's questions returned")
	}
	in.Chapter = "其他"
	if _, err = s.CreatePaper(1, in); err == nil {
		t.Fatal("chapter ignored")
	}
}

func TestSimilarPracticeMatchesTopicBeforeChapter(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	studyTestQuestion(t, s) // duplicate prompt
	add := func(subject, core, chapter, topic string) int64 {
		item, err := s.SaveQuestion(context.Background(), 1, StudyQuestion{SubjectID: subject, Core: core, Chapter: chapter, Knowledge: []string{topic}})
		if err != nil {
			t.Fatal(err)
		}
		return item.ID
	}
	in := StudyPaperInput{Strategy: "similar", SourceQuestionID: q.ID}
	add("highschool_math", "跨学科", "基础", "加法")
	add("math_grad", "无关", "其他", "概率")
	if _, err := s.CreatePaper(1, in); err == nil {
		t.Fatal("unrelated question returned")
	}
	topic := add("math_grad", "2+2", "整数", "加法")
	chapter := add("math_grad", "2-1", "基础", "减法")
	p, err := s.CreatePaper(1, in)
	if err != nil || len(p.Items) != 2 || p.Items[0].ID != topic || p.Items[1].ID != chapter {
		t.Fatal(p, err)
	}
	if _, err = s.CreatePaper(2, in); err == nil {
		t.Fatal("foreign source accepted")
	}
}
