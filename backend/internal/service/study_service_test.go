package service

import (
	"context"
	"encoding/json"
	"fmt"
	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func newStudyTest(t *testing.T) StudyService {
	t.Helper()
	db, err := sqlite.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if _, err = db.Exec(`INSERT INTO user(id,username)VALUES(1,'one'),(2,'two')`); err != nil {
		t.Fatal(err)
	}
	return StudyService{DB: db, Config: func() config.Config { return config.Config{} }}
}
func studyTestQuestion(t *testing.T, s StudyService) StudyQuestion {
	t.Helper()
	q, err := s.SaveQuestion(context.Background(), 1, StudyQuestion{SubjectID: "math_grad", Core: "1+1 等于？", Type: "single", Options: []string{"2", "3"}, Reference: "A", Confirmed: true, Score: 5, Chapter: "基础", Knowledge: []string{"加法"}})
	if err != nil {
		t.Fatal(err)
	}
	return q
}
func studyTestAttempt(t *testing.T, s StudyService, q StudyQuestion, choice, confidence string) StudyAttempt {
	t.Helper()
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, fmt.Sprint(p.ID))
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: map[string]StudyAnswer{studyKey(q.ID): {Choices: []string{choice}, Confidence: confidence}}})
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SubmitAttempt(1, a.ID, 0)
	if err != nil {
		t.Fatal(err)
	}
	return a
}
func TestStudySnapshotsOwnershipAndSubmission(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "A", "certain")
	if _, err := s.Attempt(2, a.ID); err == nil {
		t.Fatal("foreign attempt exposed")
	}
	if _, err := s.Paper(2, a.PaperID, true); err == nil {
		t.Fatal("foreign paper exposed")
	}
	if _, err := s.Question(2, q.ID); err == nil {
		t.Fatal("foreign question exposed")
	}
	q.Reference = "B"
	q.Core = "edited"
	if _, err := s.SaveQuestion(context.Background(), 1, q); err != nil {
		t.Fatal(err)
	}
	if _, err := s.SubmitAttempt(1, a.ID, 0); err != nil {
		t.Fatal(err)
	}
	var n int
	s.DB.QueryRow(`SELECT count(*) FROM study_job`).Scan(&n)
	if n != 1 {
		t.Fatal("duplicate job", n)
	}
	if worked, err := s.WorkOnce(context.Background()); err != nil || !worked {
		t.Fatal(worked, err)
	}
	a, err := s.Attempt(1, a.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Grades) != 1 || a.Grades[0].Verdict != "correct" {
		t.Fatalf("snapshot reference not used: %+v", a.Grades)
	}
	if a.Paper.Items[0].Core != "1+1 等于？" {
		t.Fatal("paper changed")
	}
	if _, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: a.Answers}); err == nil {
		t.Fatal("submitted answer edited")
	}
	report, err := s.Report(1)
	if err != nil || report["correct"] != 1 {
		t.Fatal(report, err)
	}
	other, err := s.Report(2)
	if err != nil || other["attempts"] != 0 {
		t.Fatal("foreign report", other, err)
	}
}
func TestStudyConflictPreservesBothVersions(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}, Mode: "exam"})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "device")
	if err != nil {
		t.Fatal(err)
	}
	if a.Paper.Items[0].Reference != "" {
		t.Fatal("answer leaked")
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: 1, Answers: map[string]StudyAnswer{studyKey(q.ID): {Text: "server"}}})
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: 1, Answers: map[string]StudyAnswer{studyKey(q.ID): {Text: "tablet"}}})
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Conflicts) != 1 || a.Answers[studyKey(q.ID)].Text != "server" || a.Conflicts[0].Answers[studyKey(q.ID)].Text != "tablet" {
		t.Fatal("lost conflict", a)
	}
	if _, err = s.SubmitAttempt(1, a.ID, 0); err == nil {
		t.Fatal("conflict submitted")
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: a.Conflicts[0].Answers, ResolveConflictID: a.Conflicts[0].ID})
	if err != nil || len(a.Conflicts) != 0 || a.Answers[studyKey(q.ID)].Text != "tablet" {
		t.Fatal(a, err)
	}
	if _, err = s.SubmitAttempt(1, a.ID, q.ID); err == nil {
		t.Fatal("exam single submission")
	}
}
func TestStudyCorrectionRebuildsStatisticsAndReview(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "B", "guess")
	if _, err := s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	report, err := s.Report(1)
	if err != nil || report["incorrect"] != 1 {
		t.Fatal(report, err)
	}
	if err = s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 5}); err != nil {
		t.Fatal(err)
	}
	report, err = s.Report(1)
	if err != nil || report["attempts"] != 1 || report["correct"] != 1 || report["incorrect"] != 0 {
		t.Fatal("double-counted", report, err)
	}
	var streak int
	s.DB.QueryRow(`SELECT streak FROM review_plan WHERE question_id=?`, q.ID).Scan(&streak)
	if streak != 0 {
		t.Fatal("guess advanced mastery")
	}
	if err = s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "pending"}); err != nil {
		t.Fatal(err)
	}
	report, err = s.Report(1)
	if err != nil || report["attempts"] != 0 || report["pending"] != 1 {
		t.Fatal(report, err)
	}
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.Grades) != 1 || len(a.GradeHistory) != 3 {
		t.Fatal("history lost", a, err)
	}
	if err = s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 1}); err == nil {
		t.Fatal("invalid score accepted")
	}
	if err = s.CorrectGrade(2, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 5}); err == nil {
		t.Fatal("foreign correction")
	}
}
func TestStudyMissingReferenceAndWrongView(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	wrong, err := s.Questions(1, map[string]string{"wrong_only": "true"})
	if err != nil || len(wrong) != 0 {
		t.Fatal("new entry marked wrong", wrong, err)
	}
	a := studyTestAttempt(t, s, q, "B", "certain")
	if _, err = s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	wrong, err = s.Questions(1, map[string]string{"wrong_only": "true"})
	if err != nil || len(wrong) != 1 {
		t.Fatal(wrong, err)
	}
	if err = s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 5}); err != nil {
		t.Fatal(err)
	}
	wrong, err = s.Questions(1, map[string]string{"wrong_only": "true"})
	if err != nil || len(wrong) != 0 {
		t.Fatal("corrected failure in view", wrong, err)
	}
	q.Confirmed = false
	q, err = s.SaveQuestion(context.Background(), 1, q)
	if err != nil {
		t.Fatal(err)
	}
	a = studyTestAttempt(t, s, q, "A", "certain")
	if _, err = s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	a, err = s.Attempt(1, a.ID)
	if err != nil || a.Grades[0].Verdict != "pending" {
		t.Fatal(a, err)
	}
	q.SubjectID = "custom_foreign"
	if _, err = s.SaveQuestion(context.Background(), 1, q); err == nil {
		t.Fatal("foreign subject")
	}
}

func TestStudyRejectsForgedSubmissionAndLateGrade(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "guard")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.SaveAttempt(1, a.ID, StudySave{Revision: 1, Answers: map[string]StudyAnswer{studyKey(q.ID): {Submitted: true}}}); err == nil {
		t.Fatal("forged submission accepted")
	}
	a = studyTestAttempt(t, s, q, "B", "certain")
	late, err := s.Attempt(1, a.ID)
	if err != nil {
		t.Fatal(err)
	}
	late.checkGradeVersion = true
	if err = s.CorrectGrade(1, a.ID, q.ID, StudyGrade{Verdict: "correct", Score: 5}); err != nil {
		t.Fatal(err)
	}
	if err = s.StoreGrade(1, late, q, late.Answers[studyKey(q.ID)], StudyGrade{Verdict: "incorrect", Source: "ai"}); err != nil {
		t.Fatal(err)
	}
	current, err := s.Attempt(1, a.ID)
	if err != nil || current.Grades[0].Source != "manual" || current.Grades[0].Verdict != "correct" {
		t.Fatal("late task overwrote a human correction", current, err)
	}
}
func TestStudyModelFailureRetryAndStructuredGrade(t *testing.T) {
	fail := true
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if fail {
			w.WriteHeader(500)
			w.Write([]byte(`{"error":{"message":"temporary"}}`))
			return
		}
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": map[string]any{"content": `{"verdict":"partial","score":2,"reasons":["计算"],"feedback":"最后一步计算有误\\n请检查符号","evidence":"学生写出 3\\n$x \\\\ y$"}`}}}})
	}))
	defer server.Close()
	s := newStudyTest(t)
	s.Config = func() config.Config {
		return config.Config{Models: []config.AIModelConfig{{Name: "test", ProviderType: "openai_compatible", BaseURL: server.URL, Model: "fixture", APIKey: "test-only"}}}
	}
	q := studyTestQuestion(t, s)
	q.Type = "fill"
	q.Reference = "2"
	q, err := s.SaveQuestion(context.Background(), 1, q)
	if err != nil {
		t.Fatal(err)
	}
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "model")
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: map[string]StudyAnswer{studyKey(q.ID): {Text: "学生写出 3"}}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.SubmitAttempt(1, a.ID, 0); err != nil {
		t.Fatal(err)
	}
	s.WorkOnce(context.Background())
	jobs, err := s.Jobs(1)
	if err != nil || jobs[0].Status != "failed" {
		t.Fatal(jobs, err)
	}
	if err = s.RetryJob(2, jobs[0].ID); err == nil {
		t.Fatal("foreign retry allowed")
	}
	fail = false
	if err = s.RetryJob(1, jobs[0].ID); err != nil {
		t.Fatal(err)
	}
	s.WorkOnce(context.Background())
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.Grades) != 1 || a.Grades[0].Verdict != "partial" || a.Grades[0].Score != 2 {
		t.Fatal(a, err)
	}
	if a.Grades[0].Feedback != "最后一步计算有误\n请检查符号" || a.Grades[0].Evidence != "学生写出 3\n"+`$x \\ y$` {
		t.Fatalf("grade text not normalized: %+v", a.Grades[0])
	}
	report, err := s.Report(1)
	if err != nil || report["partial"] != 1 || report["attempts"] != 1 {
		t.Fatal(report, err)
	}
}

func TestStudyOfflineWorkAfterAnotherDeviceSubmittedIsRecoverable(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	a := studyTestAttempt(t, s, q, "A", "certain")
	offline := map[string]StudyAnswer{studyKey(q.ID): {Choices: []string{"B"}}}
	late, err := s.SaveAttempt(1, a.ID, StudySave{Revision: 1, Answers: offline})
	if err != nil || len(late.Conflicts) != 1 {
		t.Fatal("offline work lost after remote submission", late, err)
	}
	fork, err := s.SaveAttempt(1, a.ID, StudySave{Revision: late.Revision, Answers: late.Conflicts[0].Answers, ResolveConflictID: late.Conflicts[0].ID})
	if err != nil || fork.ID == a.ID || fork.Status != "draft" || fork.Answers[studyKey(q.ID)].Choices[0] != "B" || fork.Answers[studyKey(q.ID)].Submitted {
		t.Fatal("conflict did not create a separate editable attempt", fork, err)
	}
	original, err := s.Attempt(1, a.ID)
	if err != nil || original.Status != "submitted" || original.Answers[studyKey(q.ID)].Choices[0] != "A" {
		t.Fatal("submitted original changed", original, err)
	}
}

type studyOCRFunc func(context.Context, string, string) (string, error)

func (f studyOCRFunc) Recognize(ctx context.Context, image, prompt string) (string, error) {
	return f(ctx, image, prompt)
}
func studyTestFile(t *testing.T, s *StudyService) int64 {
	t.Helper()
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "page.png"), []byte("fixture-image-bytes"), 0600); err != nil {
		t.Fatal(err)
	}
	s.Config = func() config.Config { return config.Config{File: config.FileConfig{Root: root}} }
	result, err := s.DB.Exec(`INSERT INTO file_record(user_id,bucket_name,object_key,file_name,file_url,mime_type)VALUES(1,'local','page.png','page.png','/api/v1/files/content/page.png','image/png')`)
	if err != nil {
		t.Fatal(err)
	}
	id, _ := result.LastInsertId()
	return id
}
func TestStudyImportPersistsDraftsWithoutAutoPublishing(t *testing.T) {
	s := newStudyTest(t)
	fid := studyTestFile(t, &s)
	s.OCR = studyOCRFunc(func(_ context.Context, image, prompt string) (string, error) {
		if !strings.HasPrefix(image, "data:image/png;base64,") {
			t.Fatal("OCR did not receive owned inline image")
		}
		return `{"questions":[{"question_core":"识别题目\\n第二行，$\\nabla$","question_type":"solution","options":[],"reference_answer":"","standard_solution":"解析\\r\\n第二行","x":0,"y":0,"width":1,"height":1}],"answer_text":"答案\\n页","warnings":["跨页待合并"]}`, nil
	})
	d, err := s.CreateDocument(1, StudyDocument{Name: "试卷", OriginalFileID: &fid, Pages: []StudyPage{{FileID: fid}}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.CreateDocument(2, StudyDocument{Name: "private", Pages: []StudyPage{{FileID: fid}}}); err == nil {
		t.Fatal("foreign image imported")
	}
	if _, err = s.WorkOnce(context.Background()); err != nil {
		t.Fatal(err)
	}
	jobs, err := s.Jobs(1)
	if err != nil || jobs[0].Status != "done" {
		t.Fatal(jobs, err)
	}
	var result map[string]any
	if err = json.Unmarshal(jobs[0].Result, &result); err != nil || int64(result["document_id"].(float64)) != d.ID {
		t.Fatal(result, err)
	}
	if result["answer_text"] != "答案\n页" {
		t.Fatalf("answer_text = %q", result["answer_text"])
	}
	importedQuestions, ok := result["questions"].([]any)
	if !ok || len(importedQuestions) != 1 {
		t.Fatalf("unexpected imported questions: %#v", result["questions"])
	}
	importedQuestion, ok := importedQuestions[0].(map[string]any)
	if !ok || importedQuestion["question_core"] != "识别题目\n第二行，"+`$\nabla$` || importedQuestion["standard_solution"] != "解析\n第二行" {
		t.Fatalf("unexpected imported question: %#v", importedQuestions[0])
	}
	questions, err := s.Questions(1, nil)
	if err != nil || len(questions) != 0 {
		t.Fatal("unconfirmed import entered the bank", questions, err)
	}
}
func TestStudyUncertainHandwritingWaitsForReview(t *testing.T) {
	s := newStudyTest(t)
	fid := studyTestFile(t, &s)
	s.OCR = studyOCRFunc(func(context.Context, string, string) (string, error) {
		return `{"text":"x = ?\\n第二行，$\\neq$","uncertain":true}`, nil
	})
	q := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "handwriting")
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SaveAttempt(1, a.ID, StudySave{Revision: a.Revision, Answers: map[string]StudyAnswer{studyKey(q.ID): {InkImageIDs: []int64{fid}}}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.SubmitAttempt(1, a.ID, 0); err != nil {
		t.Fatal(err)
	}
	s.WorkOnce(context.Background())
	a, err = s.Attempt(1, a.ID)
	if err != nil || len(a.Grades) != 1 || a.Grades[0].Verdict != "pending" || !strings.Contains(a.Grades[0].Text, "x = ?\n第二行，"+`$\neq$`) {
		t.Fatal(a, err)
	}
}

func TestStudyNewQuestionsAreNotDueAndLastSingleAnswerCompletesPaper(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	report, err := s.Report(1)
	if err != nil || report["due"] != 0 {
		t.Fatal("new question counted as a repetition", report, err)
	}
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := s.CreateAttempt(1, p.ID, "single-finish")
	if err != nil {
		t.Fatal(err)
	}
	a, err = s.SubmitAttempt(1, a.ID, q.ID)
	if err != nil || a.Status != "submitted" {
		t.Fatal(a, err)
	}
	if _, err = s.SubmitAttempt(1, a.ID, q.ID); err != nil {
		t.Fatal("single submission retry was not idempotent", err)
	}
	jobs, err := s.Jobs(1)
	if err != nil || len(jobs) != 1 {
		t.Fatal(jobs, err)
	}
}

func TestStudyLegacyWrongEndpointDoesNotShowUnattemptedBankQuestions(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	repo := repository.NewSQLiteQuestionRepository(s.DB)
	_, total, err := repo.List(repository.QuestionFilter{UserID: 1, Page: 1, PageSize: 100})
	if err != nil || total != 0 {
		t.Fatal("legacy wrong endpoint included a fresh question", total, err)
	}
	studyTestAttempt(t, s, q, "B", "certain")
	s.WorkOnce(context.Background())
	_, total, err = repo.List(repository.QuestionFilter{UserID: 1, Page: 1, PageSize: 100})
	if err != nil || total != 1 {
		t.Fatal("graded failure absent from wrong view", total, err)
	}
}

func TestStudyReportQuestionCountIncludesOnlyCurrentUserActiveBank(t *testing.T) {
	s := newStudyTest(t)
	assertCount := func(uid int64, want int) {
		t.Helper()
		report, err := s.Report(uid)
		if err != nil || report["question_count"] != want {
			t.Fatalf("user %d bank count: want %d, report=%v err=%v", uid, want, report, err)
		}
	}
	assertCount(1, 0)
	q := studyTestQuestion(t, s)
	assertCount(1, 1)
	assertCount(2, 0)
	if _, err := s.DB.Exec(`UPDATE wrong_question SET is_deleted=1 WHERE id=?`, q.ID); err != nil {
		t.Fatal(err)
	}
	assertCount(1, 0)
}

func TestStudyConfirmAnswerAndDeleteQuestions(t *testing.T) {
	s := newStudyTest(t)
	q, err := s.SaveQuestion(context.Background(), 1, StudyQuestion{SubjectID: "math_grad", Core: "待确认答案的题目", Type: "solution", Score: 10})
	if err != nil {
		t.Fatal(err)
	}
	if q.Confirmed {
		t.Fatal("新建题目不应默认已确认")
	}
	confirmed, err := s.ConfirmAnswer(1, q.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !confirmed.Confirmed {
		t.Fatal("确认后 answer_confirmed 应为 true")
	}
	if _, err = s.ConfirmAnswer(2, q.ID); err == nil {
		t.Fatal("不能确认他人的题目")
	}
	res, err := s.DeleteQuestions(1, []int64{q.ID})
	if err != nil {
		t.Fatal(err)
	}
	if fmt.Sprint(res["deleted"]) != "1" {
		t.Fatalf("应删除 1 道题，得到 %v", res["deleted"])
	}
	if _, err = s.Question(1, q.ID); err == nil {
		t.Fatal("删除后不应再查到题目")
	}
	items, err := s.Questions(1, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 0 {
		t.Fatalf("列表应为空，得到 %d 条", len(items))
	}
	res, err = s.DeleteQuestions(1, []int64{q.ID})
	if err != nil || fmt.Sprint(res["deleted"]) != "0" {
		t.Fatalf("重复删除应返回 0，得到 %v/%v", res, err)
	}
	if _, err = s.DeleteQuestions(1, nil); err == nil {
		t.Fatal("空选择应报错")
	}
}
