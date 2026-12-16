package relay

import (
	"errors"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
	"github.com/kukusuyi/Questrace/backend/internal/service"
)

func TestRemapImportedJSON(t *testing.T) {
	ids := map[string]map[int64]int64{
		"wrong_question": {1: 4097, 4097: 8193},
		"file_record":    {1: 8193, 2: 12289},
		"study_document": {1: 16385},
	}
	subjects := map[string]string{"custom_math": "custom_new"}
	urls := map[string]string{"local.png": "replica.png"}
	region := func(doc, file int64) []service.StudyRegion {
		return []service.StudyRegion{{DocumentID: doc, FileID: file, Page: 1, Width: 0.9, Height: 0.5, Figures: []model.Figure{{Type: "geometry", X: 0.3, Y: 0.1, Width: 0.2, Height: 0.2, Option: "B", Labels: []string{"P", "Q"}}}}, {FileID: file, Page: 2}}
	}
	items := func(q, doc, file int64, subject, url string) []service.StudyQuestion {
		return []service.StudyQuestion{
			{ID: q, SubjectID: subject, ImageID: &file, ImageURL: url, Regions: region(doc, file), Core: "1 $x$"},
			{ID: q, SubjectID: "math_grad"},
		}
	}
	answer := func(image, ink int64) service.StudyAnswer {
		return service.StudyAnswer{Text: "1", ImageIDs: []int64{image}, InkImageIDs: []int64{ink}, Pages: []service.StudyInkPage{
			{SourceFileID: image, Strokes: []service.StudyStroke{{Width: 2, Points: []service.StudyPoint{{X: 0.1, Y: 0.2}}}}},
			{},
		}, Submitted: true, SubmittedAt: 42}
	}
	answers := map[int64]service.StudyAnswer{1: answer(1, 2), 4097: {Text: "other"}}
	next := map[int64]service.StudyAnswer{4097: answer(8193, 12289), 8193: {Text: "other"}}
	for _, tc := range []struct {
		kind, field   string
		before, after any
	}{
		{"study_document", "pages_json", []service.StudyPage{{FileID: 1, Page: 1}}, []service.StudyPage{{FileID: 8193, Page: 1}}},
		{"question_learning", "source_regions", region(1, 1), region(16385, 8193)},
		{"study_paper", "items_json", items(1, 1, 1, "custom_math", "local.png"), items(4097, 16385, 8193, "custom_new", "replica.png")},
		{"study_attempt", "answers_json", answers, next},
		{"study_conflict", "answers_json", answers, next},
		{"study_grade", "answer_version", answer(1, 2), answer(8193, 12289)},
		{"ai_analysis_record", "input_question_json", doc{"subject_id": "custom_math", "question_json": doc{"question_core": "1"}}, doc{"subject_id": "custom_new", "question_json": doc{"question_core": "1"}}},
	} {
		t.Run(tc.kind, func(t *testing.T) {
			row := doc{tc.field: jsonText(tc.before)}
			if err := remapImportedJSON(tc.kind, row, ids, subjects, urls); err != nil {
				t.Fatal(err)
			}
			if got, want := row[tc.field], jsonText(tc.after); got != want {
				t.Fatalf("got %v, want %v", got, want)
			}
		})
	}
}

func TestRemapRejectsMissingReferences(t *testing.T) {
	ids := map[string]map[int64]int64{"wrong_question": {1: 4097}}
	for _, tc := range []struct {
		kind, key, raw string
		missingPaper   bool
	}{
		{"study_paper", "items_json", `[{"id":2}]`, true},
		{"study_paper", "items_json", `[{"id":1,"source_image_id":2}]`, false},
		{"study_paper", "items_json", `[{"id":1,"source_image_url":"local.png"}]`, false},
		{"study_paper", "items_json", `[{"id":1,"subject_id":"custom_old"}]`, false},
		{"study_attempt", "answers_json", `{"2":{}}`, false},
		{"study_conflict", "answers_json", `{"1":{"pages":[{"source_file_id":2}]}}`, false},
		{"study_grade", "answer_version", `{"ink_image_ids":[2]}`, false},
		{"study_grade", "answer_version", `null`, false},
		{"study_document", "pages_json", `[{"file_id":2}]`, false},
		{"question_learning", "source_regions", `[{"document_id":2}]`, false},
		{"question_learning", "source_regions", `[{bad`, false},
	} {
		row := doc{tc.key: tc.raw}
		err := remapImportedJSON(tc.kind, row, ids, nil, nil)
		if err == nil || errors.Is(err, errMissingPaperQuestion) != tc.missingPaper || row[tc.key] != tc.raw {
			t.Errorf("remap %s %s: got %v, %v", tc.kind, tc.raw, err, row)
		}
	}
}
