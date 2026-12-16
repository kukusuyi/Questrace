package service

import (
	"context"
	"reflect"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
)

func TestOCRThroughQuestionBank(t *testing.T) {
	db := newStudyTest(t)
	fid := studyTestFile(t, &db)
	if _, err := db.DB.Exec("UPDATE file_record SET file_size=20 WHERE id=?", fid); err != nil {
		t.Fatal(err)
	}
	ctx := SetUserID(context.Background(), 1)
	client := &stubOCRClient{response: `{"question_core":"例1.119 如图，选择正确的函数图像","question_type":"single","options":["$y=x$",""],"figures":[{"type":"coordinate_system","x":0.2,"y":0.1,"width":0.5,"height":0.4,"labels":["O"]},{"type":"geometry","option":"B","x":0.6,"y":0.6,"width":0.3,"height":0.3,"description":"标有点A"}],"standard_solution":"仅供核对"}`}
	ocr, err := NewOCRService(client, 1)
	if err != nil {
		t.Fatal(err)
	}
	result, err := ocr.Recognize(ctx, dto.OCRWrongQuestionRequest{ImageID: fid, ImageURL: "sample.png"})
	if err != nil || len(client.prompts) != 1 || len(result.Regions) != 1 || len(result.Regions[0].Figures) != 2 || result.Regions[0].FileID != fid {
		t.Fatal(result, err)
	}
	svc := NewQuestionService(repository.NewSQLiteQuestionRepository(db.DB), &FileService{repo: repository.NewSQLiteFileRepository(db.DB)}, NewTagService(repository.NewSQLiteTagRepository(db.DB)), &VectorService{})
	svc.Subjects = &SubjectService{DB: db.DB}
	question := dto.QuestionJSON{QuestionStructure: result.QuestionStructure, QuestionCore: result.QuestionCore, StandardSolution: result.StandardSolution}
	req := dto.CreateWrongQuestionRequest{QuestionJSON: question, SourceType: "image", SourceImageID: &fid, SubjectID: "math_grad", DifficultyLevel: 3}
	created, err := svc.Create(ctx, req)
	if err != nil {
		t.Fatal(err)
	}
	id := created.QuestionID
	detail, err := svc.GetDetail(ctx, id)
	if err != nil || !reflect.DeepEqual(detail.QuestionStructure, question.QuestionStructure) {
		t.Fatal(detail, err)
	}
	study, err := db.Question(1, id)
	if err != nil || study.Confirmed || study.Reference != "" || len(study.Options) != 2 || study.Type != "single" {
		t.Fatal(study, err)
	}
	paper, err := db.CreatePaper(1, StudyPaperInput{IDs: []int64{id}})
	if err != nil {
		t.Fatal(err)
	}
	review, err := (ReviewService{DB: db.DB}).Create(1, ReviewCreate{Count: 1})
	if err != nil || len(review.Items) != 1 || !reflect.DeepEqual(review.Items[0].QuestionStructure, question.QuestionStructure) {
		t.Fatal(review, err)
	}
	exported, err := svc.Export(ctx, []int64{id})
	if err != nil || len(exported) != 1 || exported[0].FigureURLs[fid] == "" || !reflect.DeepEqual(exported[0].QuestionStructure, question.QuestionStructure) {
		t.Fatal(exported, err)
	}
	// A client without structured fields must not delete the stored choices.
	edit := dto.UpdateWrongQuestionRequest{QuestionJSON: dto.QuestionJSON{QuestionCore: "例题3 手动编辑"}, SourceImageID: &fid, SubjectID: "math_grad", DifficultyLevel: 3, Revision: detail.Revision}
	if _, err = svc.Update(ctx, id, edit); err != nil {
		t.Fatal(err)
	}
	detail, err = svc.GetDetail(ctx, id)
	if err != nil || detail.QuestionCore != "例题3 手动编辑" || !reflect.DeepEqual(detail.QuestionStructure, question.QuestionStructure) {
		t.Fatal(detail, err)
	}
	edit.Revision = detail.Revision
	edit.QuestionJSON = question
	edit.QuestionJSON.Regions[0].Figures[0].X = 0.4
	edit.QuestionJSON.Options[0] = "另一选项"
	if _, err = svc.Update(ctx, id, edit); err != nil {
		t.Fatal(err)
	}
	snap, err := db.Paper(1, paper.ID, false)
	if err != nil || snap.Items[0].Options[0] != "$y=x$" || snap.Items[0].Regions[0].Figures[0].X != 0.2 {
		t.Fatal(snap, err)
	}
	req.SourceType = "manual"
	req.SourceImageID = nil
	if _, err = svc.Create(SetUserID(context.Background(), 2), req); err == nil {
		t.Fatal("unowned figure accepted")
	}
}

func TestValidateFigureOptions(t *testing.T) {
	q := model.QuestionStructure{Type: "single", Options: []string{"A", ""}, Regions: []model.StudyRegion{{Page: 1, Width: 1, Height: 1, Figures: []model.Figure{{Option: "B", X: 0.3, Y: 0.2, Width: 0.5, Height: 0.5}}}}}
	if err := validateStructure(q); err != nil {
		t.Fatal(err)
	}
	for _, f := range []model.Figure{{Option: "A", Width: 0.2, Height: 0.2}, {Option: "B", X: 0.9, Width: 0.5, Height: 0.3}, {Option: "C", Width: 1, Height: 1}} {
		q.Regions[0].Figures[0] = f
		if validateStructure(q) == nil {
			t.Fatal("bad option or crop accepted", f)
		}
	}
}
