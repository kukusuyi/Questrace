package service

import (
	"context"
	"errors"
	"testing"

	apperrors "github.com/kukusuyi/Questrace/backend/internal/pkg/errors"
)

func studyAssertAppError(t *testing.T, err error, status int, message string) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected error (%d, %q), got nil", status, message)
	}
	var appErr *apperrors.AppError
	if !errors.As(err, &appErr) {
		t.Fatalf("expected *AppError, got %T: %v", err, err)
	}
	if appErr.Status != status || appErr.Message != message {
		t.Fatalf("error = (%d, %q), want (%d, %q)", appErr.Status, appErr.Message, status, message)
	}
}

func studyTestCount(t *testing.T, s StudyService, query string, args ...any) int {
	t.Helper()
	var n int
	if err := s.DB.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatalf("count %q: %v", query, err)
	}
	return n
}

type studyReviewState struct {
	mastery string
	streak  int
	due     int64
	last    int64
}

func studyDrainJobs(t *testing.T, s StudyService) {
	t.Helper()
	for {
		worked, err := s.WorkOnce(context.Background())
		if err != nil {
			t.Fatalf("WorkOnce: %v", err)
		}
		if !worked {
			return
		}
	}
}

func studyTestReviewState(t *testing.T, s StudyService, qid int64) studyReviewState {
	t.Helper()
	var st studyReviewState
	err := s.DB.QueryRow(`SELECT q.mastery_status,p.streak,p.due_at,p.last_reviewed_at FROM wrong_question q JOIN review_plan p ON p.question_id=q.id WHERE q.id=?`, qid).Scan(&st.mastery, &st.streak, &st.due, &st.last)
	if err != nil {
		t.Fatalf("review state for question %d: %v", qid, err)
	}
	return st
}

func studyTestBaselineState(t *testing.T, s StudyService, qid int64) studyReviewState {
	t.Helper()
	var st studyReviewState
	err := s.DB.QueryRow(`SELECT mastery,streak,due_at,last_reviewed_at FROM study_review_baseline WHERE question_id=?`, qid).Scan(&st.mastery, &st.streak, &st.due, &st.last)
	if err != nil {
		t.Fatalf("baseline for question %d: %v", qid, err)
	}
	return st
}

func TestStudyDeleteAttemptRestoresBaselineAndCleansRelatedRows(t *testing.T) {
	s := newStudyTest(t)
	ctx := context.Background()
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "A", "certain")
	if _, err := s.WorkOnce(ctx); err != nil {
		t.Fatal(err)
	}
	afterGrade := studyTestReviewState(t, s, q.ID)
	if afterGrade.mastery != "learning" || afterGrade.streak != 1 {
		t.Fatalf("after correct grade: %+v", afterGrade)
	}
	baseline := studyTestBaselineState(t, s, q.ID)
	if baseline.mastery != "unmastered" || baseline.streak != 0 {
		t.Fatalf("unexpected baseline: %+v", baseline)
	}

	// A stale tablet save against a submitted attempt records a conflict.
	if _, err := s.SaveAttempt(1, a.ID, StudySave{Revision: 1, Answers: map[string]StudyAnswer{
		studyKey(q.ID): {Choices: []string{"B"}},
	}}); err != nil {
		t.Fatal(err)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_conflict WHERE attempt_id=?`, a.ID); n != 1 {
		t.Fatalf("conflicts before delete = %d, want 1", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_grade WHERE attempt_id=?`, a.ID); n != 1 {
		t.Fatalf("grades before delete = %d, want 1", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_job WHERE kind='grade' AND resource_id=?`, a.ID); n == 0 {
		t.Fatal("expected a grade job before delete")
	}

	if err := s.DeleteAttempt(1, a.ID); err != nil {
		t.Fatalf("DeleteAttempt: %v", err)
	}

	for _, table := range []string{"study_grade", "study_conflict"} {
		if n := studyTestCount(t, s, `SELECT count(*) FROM `+table+` WHERE attempt_id=?`, a.ID); n != 0 {
			t.Fatalf("%s rows after delete = %d, want 0", table, n)
		}
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_attempt WHERE id=?`, a.ID); n != 0 {
		t.Fatalf("study_attempt rows after delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_attempt`); n != 0 {
		t.Fatalf("study_attempt rows after delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_grade`); n != 0 {
		t.Fatalf("study_grade rows after delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_conflict`); n != 0 {
		t.Fatalf("study_conflict rows after delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_job WHERE kind='grade' AND resource_id=?`, a.ID); n != 0 {
		t.Fatalf("grade jobs after delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_paper WHERE id=?`, a.PaperID); n != 0 {
		t.Fatalf("orphan paper rows after delete = %d, want 0", n)
	}

	if _, err := s.Attempt(1, a.ID); err == nil {
		t.Fatal("deleted attempt is still readable")
	} else {
		studyAssertAppError(t, err, 404, "作答不存在")
	}
	if _, err := s.Paper(1, a.PaperID, true); err == nil {
		t.Fatal("deleted attempt paper is still readable")
	} else {
		studyAssertAppError(t, err, 404, "试卷不存在")
	}
	if list, err := s.Attempts(1); err != nil || len(list) != 0 {
		t.Fatalf("Attempts after delete = %v, %v", list, err)
	}
	restored := studyTestReviewState(t, s, q.ID)
	if restored != baseline {
		t.Fatalf("review state after delete = %+v, want baseline %+v", restored, baseline)
	}
	if err := s.DeleteAttempt(1, a.ID); err == nil {
		t.Fatal("deleting a missing attempt should fail")
	} else {
		studyAssertAppError(t, err, 404, "练习记录不存在")
	}
}

func TestStudyDeleteAttemptRestoresNonDefaultBaseline(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	// Pretend the question was already "learning" with a prior streak before
	// the graded attempt; baseline must be the restore target, not defaults.
	if _, err := s.DB.Exec(`UPDATE wrong_question SET mastery_status='learning' WHERE id=?`, q.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.Exec(`UPDATE review_plan SET streak=0,due_at=0,last_reviewed_at=0 WHERE question_id=?`, q.ID); err != nil {
		t.Fatal(err)
	}
	a := studyTestAttempt(t, s, q, "B", "certain")
	if _, err := s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	baseline := studyTestBaselineState(t, s, q.ID)
	if baseline.mastery != "learning" || baseline.streak != 0 || baseline.due != 0 || baseline.last != 0 {
		t.Fatalf("baseline = %+v, want learning/0/0/0", baseline)
	}
	graded := studyTestReviewState(t, s, q.ID)
	if graded.mastery != "unmastered" {
		t.Fatalf("after wrong grade = %+v, want unmastered", graded)
	}
	if err := s.DeleteAttempt(1, a.ID); err != nil {
		t.Fatal(err)
	}
	restored := studyTestReviewState(t, s, q.ID)
	if restored != baseline {
		t.Fatalf("review state after delete = %+v, want baseline %+v", restored, baseline)
	}
}

func TestStudyDeleteAttemptKeepsPaperUntilLastAttemptIsDeleted(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	first, err := s.CreateAttempt(1, p.ID, "first-device")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.SaveAttempt(1, first.ID, StudySave{Revision: first.Revision, Answers: map[string]StudyAnswer{
		studyKey(q.ID): {Choices: []string{"A"}, Confidence: "certain"},
	}}); err != nil {
		t.Fatal(err)
	}
	if _, err := s.SubmitAttempt(1, first.ID, 0); err != nil {
		t.Fatal(err)
	}
	if _, err := s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	second, err := s.CreateAttempt(1, p.ID, "second-device")
	if err != nil {
		t.Fatal(err)
	}
	if second.PaperID != p.ID {
		t.Fatalf("second attempt paper = %d, want %d", second.PaperID, p.ID)
	}

	if err := s.DeleteAttempt(1, first.ID); err != nil {
		t.Fatalf("delete first attempt: %v", err)
	}
	if _, err := s.Attempt(1, first.ID); err == nil {
		t.Fatal("first attempt still readable")
	}
	if _, err := s.Paper(1, p.ID, true); err != nil {
		t.Fatalf("shared paper should be kept while another attempt exists: %v", err)
	}
	if _, err := s.Attempt(1, second.ID); err != nil {
		t.Fatalf("second attempt should be kept: %v", err)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_paper WHERE id=?`, p.ID); n != 1 {
		t.Fatalf("paper rows while shared = %d, want 1", n)
	}
	// The deleted attempt's grade is gone; the shared paper's remaining draft
	// attempt must not make mastery stay at "learning".
	if st := studyTestReviewState(t, s, q.ID); st.mastery != "unmastered" {
		t.Fatalf("mastery after deleting graded attempt = %+v, want unmastered", st)
	}

	if err := s.DeleteAttempt(1, second.ID); err != nil {
		t.Fatalf("delete second attempt: %v", err)
	}
	if _, err := s.Paper(1, p.ID, true); err == nil {
		t.Fatal("paper should be removed with the last attempt")
	} else {
		studyAssertAppError(t, err, 404, "试卷不存在")
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_paper`); n != 0 {
		t.Fatalf("paper rows after last delete = %d, want 0", n)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_attempt`); n != 0 {
		t.Fatalf("attempt rows after last delete = %d, want 0", n)
	}
}

func TestStudyDeleteAttemptOwnership(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "A", "certain")
	if _, err := s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	before := studyTestReviewState(t, s, q.ID)

	// Another user cannot delete (or even see) this attempt.
	if err := s.DeleteAttempt(2, a.ID); err == nil {
		t.Fatal("foreign user deleted attempt")
	} else {
		studyAssertAppError(t, err, 404, "练习记录不存在")
	}
	if _, err := s.Attempt(1, a.ID); err != nil {
		t.Fatalf("attempt must survive foreign delete: %v", err)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_grade WHERE attempt_id=?`, a.ID); n != 1 {
		t.Fatalf("grades after foreign delete = %d, want 1", n)
	}
	if st := studyTestReviewState(t, s, q.ID); st != before {
		t.Fatalf("review state changed by foreign delete: %+v -> %+v", before, st)
	}

	// Nonexistent id and the caller's own nonexistent id both look the same.
	if err := s.DeleteAttempt(1, 999999); err == nil {
		t.Fatal("deleted nonexistent attempt")
	} else {
		studyAssertAppError(t, err, 404, "练习记录不存在")
	}
	if err := s.DeleteAttempt(2, a.ID+1000); err == nil {
		t.Fatal("deleted nonexistent attempt for other user")
	} else {
		studyAssertAppError(t, err, 404, "练习记录不存在")
	}
	// A valid attempt held by user 2 is unaffected by user 1's delete.
	q2, err := s.SaveQuestion(context.Background(), 2, StudyQuestion{SubjectID: "math_grad", Core: "2+2 等于？", Type: "single", Options: []string{"4", "5"}, Reference: "A", Confirmed: true, Score: 5, Chapter: "基础", Knowledge: []string{"加法"}})
	if err != nil {
		t.Fatal(err)
	}
	p2, err := s.CreatePaper(2, StudyPaperInput{IDs: []int64{q2.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a2, err := s.CreateAttempt(2, p2.ID, "user-two")
	if err != nil {
		t.Fatal(err)
	}
	if a2, err = s.SaveAttempt(2, a2.ID, StudySave{Revision: a2.Revision, Answers: map[string]StudyAnswer{
		studyKey(q2.ID): {Choices: []string{"A"}, Confidence: "certain"},
	}}); err != nil {
		t.Fatal(err)
	}
	if _, err = s.SubmitAttempt(2, a2.ID, 0); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteAttempt(1, a2.ID); err == nil {
		t.Fatal("user 1 deleted user 2's attempt")
	} else {
		studyAssertAppError(t, err, 404, "练习记录不存在")
	}
	if _, err := s.Attempt(2, a2.ID); err != nil {
		t.Fatalf("user 2 attempt must survive: %v", err)
	}
}

func TestStudyDeleteAttemptRebuildsInactiveGradeQuestions(t *testing.T) {
	s := newStudyTest(t)
	q1 := studyTestQuestion(t, s)
	q2 := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q1.ID, q2.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "both-correct")
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: map[string]StudyAnswer{
		studyKey(q1.ID): {Choices: []string{"A"}, Confidence: "certain"},
		studyKey(q2.ID): {Choices: []string{"A"}, Confidence: "certain"},
	}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.SubmitAttempt(1, a.ID, 0); err != nil {
		t.Fatal(err)
	}
	studyDrainJobs(t, s)
	for _, id := range []int64{q1.ID, q2.ID} {
		if st := studyTestReviewState(t, s, id); st.mastery != "learning" {
			t.Fatalf("question %d after grading = %+v, want learning", id, st)
		}
	}
	// An older verdict is no longer active, but it still moved mastery before.
	if _, err := s.DB.Exec(`UPDATE study_grade SET active=0 WHERE attempt_id=? AND question_id=?`, a.ID, q2.ID); err != nil {
		t.Fatal(err)
	}
	b1 := studyTestBaselineState(t, s, q1.ID)
	b2 := studyTestBaselineState(t, s, q2.ID)

	if err := s.DeleteAttempt(1, a.ID); err != nil {
		t.Fatalf("DeleteAttempt: %v", err)
	}
	if st := studyTestReviewState(t, s, q1.ID); st != b1 {
		t.Fatalf("q1 after delete = %+v, want baseline %+v", st, b1)
	}
	if st := studyTestReviewState(t, s, q2.ID); st != b2 {
		t.Fatalf("q2 after delete = %+v, want baseline %+v (inactive grade question must be rebuilt)", st, b2)
	}
}

func TestStudyDeleteAttemptSkipsQuestionWithoutBaseline(t *testing.T) {
	s := newStudyTest(t)
	ctx := context.Background()
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "A", "certain")
	if _, err := s.WorkOnce(ctx); err != nil {
		t.Fatal(err)
	}
	graded := studyTestReviewState(t, s, q.ID)
	if graded.mastery != "learning" {
		t.Fatalf("after grading = %+v, want learning", graded)
	}
	// Simulate questions graded before baselines existed.
	if _, err := s.DB.Exec(`DELETE FROM study_review_baseline WHERE question_id=?`, q.ID); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteAttempt(1, a.ID); err != nil {
		t.Fatalf("DeleteAttempt must skip questions without baseline, got: %v", err)
	}
	if n := studyTestCount(t, s, `SELECT count(*) FROM study_attempt WHERE id=?`, a.ID); n != 0 {
		t.Fatal("attempt should be deleted even when a baseline row is missing")
	}
	if st := studyTestReviewState(t, s, q.ID); st != graded {
		t.Fatalf("mastery without baseline = %+v, want unchanged %+v", st, graded)
	}
}
