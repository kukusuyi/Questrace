package service

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/config"
)

func submitStudyImage(t *testing.T, s StudyService, fid int64) (StudyAttempt, StudyQuestion) {
	t.Helper()
	q := studyTestQuestion(t, s)
	q.Type, q.Reference = "fill", "2"
	return submitStudyImageQuestion(t, s, fid, q)
}
func submitStudyImageQuestion(t *testing.T, s StudyService, fid int64, q StudyQuestion) (StudyAttempt, StudyQuestion) {
	t.Helper()
	var err error
	q, err = s.SaveQuestion(t.Context(), 1, q)
	if err != nil {
		t.Fatal(err)
	}
	paper, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, paper.ID, "grade-recovery")
	if err != nil {
		t.Fatal(err)
	}
	_, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: map[string]StudyAnswer{
		studyKey(q.ID): {InkImageIDs: []int64{fid}},
	}})
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SubmitAttempt(1, a.ID, 0)
	if err != nil {
		t.Fatal(err)
	}
	return a, q
}

func TestStudyGradeRecoveryReusesOCRAndModelResult(t *testing.T) {
	s := newStudyTest(t)
	fid := studyTestFile(t, &s)
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if calls.Add(1) == 1 {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": map[string]any{"content": `{"verdict":"correct","score":5}`}}}})
	}))
	defer server.Close()
	cfg := s.Config()
	cfg.Models = []config.AIModelConfig{{Name: "test", ProviderType: "openai_compatible", BaseURL: server.URL, Model: "fixture", APIKey: "test-only"}}
	s.Config = func() config.Config { return cfg }
	ocrCalls := 0
	s.OCR = studyOCRFunc(func(context.Context, string, string) (string, error) {
		ocrCalls++
		return `{"text":"2"}`, nil
	})
	a, _ := submitStudyImage(t, s, fid)
	ctx := t.Context()
	if worked, err := s.WorkOnce(ctx); !worked || err != nil {
		t.Fatal(worked, err)
	}
	jobs, err := s.Jobs(1)
	if err != nil || len(jobs) != 1 || jobs[0].Status != "failed" {
		t.Fatal(jobs, err)
	}
	if err = s.RetryJob(1, jobs[0].ID); err != nil {
		t.Fatal(err)
	}

	// Interrupt finalization after writing the grade, and prevent the fallback
	// error update, leaving exactly the durable state visible after a crash.
	_, err = s.DB.Exec(`CREATE TRIGGER interrupt_review AFTER UPDATE ON review_plan
		BEGIN SELECT raise(ABORT,'interrupted'); END;
		CREATE TRIGGER interrupt_failure BEFORE UPDATE OF status ON study_job WHEN NEW.status='failed'
		BEGIN SELECT raise(ABORT,'interrupted'); END;`)
	if err != nil {
		t.Fatal(err)
	}
	if worked, err := s.WorkOnce(ctx); !worked || err == nil {
		t.Fatal("expected simulated interruption", worked, err)
	}
	var status string
	var history, baseline, streak int
	err = s.DB.QueryRow(`SELECT status,(SELECT count(*) FROM study_grade),(SELECT count(*) FROM study_review_baseline),
		(SELECT streak FROM review_plan) FROM study_job`).Scan(&status, &history, &baseline, &streak)
	if err != nil || status != "running" || history != 0 || baseline != 0 || streak != 0 {
		t.Fatal("partially committed grade", status, history, baseline, streak, err)
	}
	if _, err = s.DB.Exec("DROP TRIGGER interrupt_review; DROP TRIGGER interrupt_failure"); err != nil {
		t.Fatal(err)
	}
	if err = s.recoverStudyJobs(ctx); err != nil {
		t.Fatal(err)
	}
	if worked, err := s.WorkOnce(ctx); !worked || err != nil {
		t.Fatal(worked, err)
	}
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.GradeHistory) != 1 || a.Grades[0].Score != 5 || ocrCalls != 1 || calls.Load() != 2 {
		t.Fatal(a.GradeHistory, ocrCalls, calls.Load(), err)
	}
	jobs, err = s.Jobs(1)
	if err != nil || jobs[0].Status != "done" || jobs[0].Attempts != 3 {
		t.Fatal(jobs, err)
	}
}

func TestStudyInterruptedRequestNeedsExplicitRetry(t *testing.T) {
	s := newStudyTest(t)
	fid := studyTestFile(t, &s)
	a, _ := submitStudyImage(t, s, fid)
	ctx := t.Context()
	calls := 0
	s.OCR = studyOCRFunc(func(context.Context, string, string) (string, error) {
		calls++
		if calls == 1 {
			if err := s.recoverStudyJobs(ctx); err != nil {
				t.Fatal(err)
			}
		}
		return `{"text":"?","uncertain":true}`, nil
	})
	if _, err := s.WorkOnce(ctx); err != nil {
		t.Fatal(err)
	}
	if worked, err := s.WorkOnce(ctx); err != nil || worked {
		t.Fatal("interrupted request replayed", worked, err)
	}
	jobs, err := s.Jobs(1)
	if err != nil || jobs[0].Status != "failed" || jobs[0].Error == "" {
		t.Fatal(jobs, err)
	}
	if err = s.RetryJob(1, jobs[0].ID); err != nil {
		t.Fatal(err)
	}
	if _, err = s.WorkOnce(ctx); err != nil {
		t.Fatal(err)
	}
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.GradeHistory) != 1 || calls != 2 {
		t.Fatal("stale worker wrote a grade", a.GradeHistory, calls, err)
	}
}

func TestStudyRegradeOnlyReplacesEnqueuedVersion(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "B", "certain")
	ctx := t.Context()
	for i := 1; i <= 2; i++ {
		if err := s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 5}); err != nil {
			t.Fatal(err)
		}
		if _, err := s.WorkOnce(ctx); err != nil {
			t.Fatal(err)
		}
		current, err := s.Attempt(1, a.ID)
		if err != nil || len(current.GradeHistory) != i || current.Grades[0].Source != "manual" {
			t.Fatal("overwrote correction while queued", current.GradeHistory, err)
		}
		if err = s.Regrade(1, a.ID, q.ID); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.WorkOnce(ctx); err != nil {
		t.Fatal(err)
	}
	// Simulate an old build that committed a grade without completing its job.
	if _, err := s.DB.Exec(`UPDATE study_job SET status='running',payload_json='{}' WHERE id=(SELECT max(id) FROM study_job)`); err != nil {
		t.Fatal(err)
	}
	if err := s.recoverStudyJobs(ctx); err != nil {
		t.Fatal(err)
	}
	if worked, err := s.WorkOnce(ctx); worked || err != nil {
		t.Fatal("replayed legacy grade", worked, err)
	}
	a, err := s.Attempt(1, a.ID)
	if err != nil || len(a.GradeHistory) != 3 || a.Grades[0].Verdict != "incorrect" {
		t.Fatal(a.GradeHistory, err)
	}
}

func TestStudyAttemptJobsFindsOlderFailure(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "B", "certain")
	if _, err := s.WorkOnce(t.Context()); err != nil {
		t.Fatal(err)
	}
	if err := s.Regrade(1, a.ID, q.ID); err != nil {
		t.Fatal(err)
	}
	_, err := s.DB.Exec(`UPDATE study_job SET status='failed' WHERE status='pending';
		WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM ids WHERE n<301)
		INSERT INTO study_job(user_id,kind,resource_id,question_id,status,created_at,updated_at)
		SELECT 1,'import',1,n,'done',1,1 FROM ids`)
	if err != nil {
		t.Fatal(err)
	}
	jobs, err := s.AttemptJobs(1, a.ID)
	if err != nil || len(jobs) != 1 || jobs[0].Status != "failed" || jobs[0].QuestionID != q.ID {
		t.Fatal(jobs, err)
	}
	if jobs, err = s.AttemptJobs(2, a.ID); err != nil || len(jobs) != 0 {
		t.Fatal("foreign jobs exposed", jobs, err)
	}
}

func TestStudyHandwritingWithoutConfirmedReference(t *testing.T) {
	s := newStudyTest(t)
	const question = "当x趋于0，1-cos(x)cos(2x)cos(3x)与ax^n等价，求n和a"
	s.OCR = studyOCRFunc(func(context.Context, string, string) (string, error) {
		return `{"text":"1-(1-7x²+o(x²))，n=2，a=7","uncertain":false}`, nil
	})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Messages []struct{ Content string } }
		var input map[string]any
		if json.NewDecoder(r.Body).Decode(&req) != nil || len(req.Messages) < 2 || json.Unmarshal([]byte(req.Messages[1].Content), &input) != nil || input["question"] != question || input["student_answer"] != "\n1-(1-7x²+o(x²))，n=2，a=7" || input["reference_answer"] != nil || input["solution"] != nil {
			t.Errorf("unexpected input: %v", input)
		}
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": map[string]any{"content": `{"verdict":"correct","score":10,"feedback":"二次项合并正确"}`}}}})
	}))
	defer server.Close()
	fid := studyTestFile(t, &s)
	cfg := s.Config()
	cfg.Models = []config.AIModelConfig{{Name: "test", ProviderType: "openai_compatible", BaseURL: server.URL, Model: "fixture", APIKey: "test-only"}}
	s.Config = func() config.Config { return cfg }
	q := studyTestQuestion(t, s)
	q.Type, q.Core, q.Options, q.Score = "solution", question, nil, 10
	q.Confirmed, q.Reference, q.Solution = false, "未核对", "未核对"
	a, _ := submitStudyImageQuestion(t, s, fid, q)
	if _, err := s.WorkOnce(t.Context()); err != nil {
		t.Fatal(err)
	}
	a, err := s.Attempt(1, a.ID)
	if err != nil || len(a.Grades) != 1 || a.Grades[0].Verdict != "correct" || a.Grades[0].Feedback != "二次项合并正确" {
		t.Fatal(a.Grades, err)
	}
}
