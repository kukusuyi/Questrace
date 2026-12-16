package test

import (
	"fmt"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/service"
)

func TestPracticeTitleRoutes(t *testing.T) {
	token, _ := registerFreshUser(t, "practice_title")
	other, _ := registerFreshUser(t, "practice_other")
	root := baseURL + "/api/v1/study/"
	resp, body, err := doPost(root+"questions", token, map[string]any{"subject_id": "math_grad", "question_core": "test question"})
	if err != nil || resp.StatusCode != 200 {
		t.Fatal(err, string(body))
	}
	q, err := unmarshalData[service.StudyQuestion](body)
	if err != nil {
		t.Fatal(err)
	}
	resp, body, err = doPost(root+"papers", token, map[string]any{"question_ids": []int64{q.ID}, "title": "  "})
	if err != nil || resp.StatusCode != 200 {
		t.Fatal(err, string(body))
	}
	p, err := unmarshalData[service.StudyPaper](body)
	if err != nil || p.Title == "" {
		t.Fatal(err, p.Title)
	}
	resp, body, err = doPost(root+"attempts", token, map[string]any{"paper_id": p.ID, "client_id": "rename"})
	if err != nil || resp.StatusCode != 200 {
		t.Fatal(err, string(body))
	}
	url := fmt.Sprintf("%spapers/%d/title", root, p.ID)
	for _, tc := range []struct {
		auth    string
		payload map[string]string
		code    int
	}{
		{other, map[string]string{"title": "其他人"}, 404},
		{token, map[string]string{}, 400},
		{token, map[string]string{"title": " 导数专项 "}, 200},
	} {
		resp, body, err = doPut(url, tc.auth, tc.payload)
		if err != nil || resp.StatusCode != tc.code {
			t.Fatal(err, string(body))
		}
	}
	resp, body, err = doGet(root+"attempts", token)
	if err != nil || resp.StatusCode != 200 {
		t.Fatal(err, string(body))
	}
	records, err := unmarshalData[[]struct {
		Title string `json:"title"`
	}](body)
	if err != nil || len(records) != 1 || records[0].Title != "导数专项" {
		t.Fatal(err, records)
	}
}
