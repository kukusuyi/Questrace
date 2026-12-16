package v1

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
	"github.com/kukusuyi/Questrace/backend/internal/service"
)

func TestStudyHandlerDeleteAttempt(t *testing.T) {
	db, err := sqlite.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if _, err = db.Exec(`INSERT INTO user(id,username)VALUES(1,'one'),(2,'two')`); err != nil {
		t.Fatal(err)
	}
	svc := service.StudyService{DB: db}
	ctx := context.Background()
	q, err := svc.SaveQuestion(ctx, 1, service.StudyQuestion{SubjectID: "math_grad", Core: "1+1 等于？", Type: "single", Options: []string{"2", "3"}, Reference: "A", Confirmed: true, Score: 5, Chapter: "基础", Knowledge: []string{"加法"}})
	if err != nil {
		t.Fatal(err)
	}
	p, err := svc.CreatePaper(1, service.StudyPaperInput{IDs: []int64{q.ID}})
	if err != nil {
		t.Fatal(err)
	}
	a, err := svc.CreateAttempt(1, p.ID, "handler-delete")
	if err != nil {
		t.Fatal(err)
	}
	if a, err = svc.SaveAttempt(1, a.ID, service.StudySave{Revision: a.Revision, Answers: map[string]service.StudyAnswer{
		fmt.Sprint(q.ID): {Choices: []string{"A"}, Confidence: "certain"},
	}}); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.SubmitAttempt(1, a.ID, 0); err != nil {
		t.Fatal(err)
	}
	h := StudyHandler{Service: svc}
	del := func(uid, id int64) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodDelete, fmt.Sprintf("/api/v1/study/attempts/%d", id), nil)
		req = req.WithContext(service.SetUserID(req.Context(), uid))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		return w
	}

	// Another user gets the same 404 wording as a missing record.
	w := del(2, a.ID)
	if w.Code != http.StatusNotFound || !strings.Contains(w.Body.String(), "练习记录不存在") {
		t.Fatalf("foreign delete = %d %s", w.Code, w.Body.String())
	}
	if _, err = svc.Attempt(1, a.ID); err != nil {
		t.Fatalf("foreign delete must not remove the attempt: %v", err)
	}

	w = del(1, a.ID)
	if w.Code != http.StatusOK {
		t.Fatalf("delete status = %d, body=%s", w.Code, w.Body.String())
	}
	var body struct {
		Code int  `json:"code"`
		Data bool `json:"data"`
	}
	if err = json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode delete response: %v (%s)", err, w.Body.String())
	}
	if body.Code != 0 || !body.Data {
		t.Fatalf("delete response = %+v, want code 0 data true", body)
	}
	if _, err = svc.Attempt(1, a.ID); err == nil {
		t.Fatal("attempt still exists after DELETE")
	}

	w = del(1, a.ID)
	if w.Code != http.StatusNotFound || !strings.Contains(w.Body.String(), "练习记录不存在") {
		t.Fatalf("second delete = %d %s", w.Code, w.Body.String())
	}

	// Missing attempts use the same 404 rather than surfacing a route error.
	w = del(1, 999999)
	if w.Code != http.StatusNotFound || !strings.Contains(w.Body.String(), "练习记录不存在") {
		t.Fatalf("missing delete = %d %s", w.Code, w.Body.String())
	}
}
