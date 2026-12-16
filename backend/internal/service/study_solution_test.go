package service

import "testing"

func TestStudySolutionConfirmation(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	q.Reference, q.Confirmed = "", false
	q, err := s.SaveQuestion(t.Context(), 1, q)
	if err != nil {
		t.Fatal(err)
	}
	paper, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	in := StudySolutionConfirmation{Revision: q.Revision, Reference: "A", Solution: "相加得 2，选 A。"}
	if _, err := s.ConfirmSolution(2, q.ID, in); err == nil {
		t.Fatal("foreign user confirmed a solution")
	}
	for _, invalid := range []StudySolutionConfirmation{
		{q.Revision - 1, "A", "解析"}, {q.Revision, "", "解析"}, {q.Revision, "C", "解析"},
		{q.Revision, "A,B", "解析"}, {q.Revision, "A", "  "},
	} {
		if _, err := s.ConfirmSolution(1, q.ID, invalid); err == nil {
			t.Fatal("accepted", invalid)
		}
	}
	got, err := s.Question(1, q.ID)
	if err != nil || got.Confirmed || got.Solution != "" || got.Reference != "" {
		t.Fatal("changed before confirmation", got, err)
	}
	got, err = s.ConfirmSolution(1, q.ID, in)
	if err != nil || !got.Confirmed || got.AnswerSource != "ai" || got.Solution != in.Solution || got.Reference != "A" || got.Revision <= q.Revision {
		t.Fatal(got, err)
	}
	in.Revision, in.Solution = got.Revision, "替换已有解析"
	if _, err = s.ConfirmSolution(1, q.ID, in); err == nil {
		t.Fatal("overwrote a completed solution")
	}
	old, err := s.Paper(1, paper.ID, true)
	if err != nil || old.Items[0].Confirmed || old.Items[0].Solution != "" {
		t.Fatal("rewrote existing paper", old, err)
	}
	a := studyTestAttempt(t, s, got, "A", "certain")
	if _, err = s.WorkOnce(t.Context()); err != nil {
		t.Fatal(err)
	}
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.Grades) != 1 || a.Grades[0].Verdict != "correct" {
		t.Fatal(a.Grades, err)
	}
}

func TestStudySolutionPreservesExistingReference(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	in := StudySolutionConfirmation{Revision: q.Revision, Reference: "B", Solution: "解析"}
	if _, err := s.ConfirmSolution(1, q.ID, in); err == nil {
		t.Fatal("replaced existing answer")
	}
	in.Reference = q.Reference
	got, err := s.ConfirmSolution(1, q.ID, in)
	if err != nil || got.Reference != q.Reference || got.AnswerSource != q.AnswerSource || got.Solution != in.Solution {
		t.Fatal(got, err)
	}
}
