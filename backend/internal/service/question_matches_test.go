package service

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
)

func TestTypedRecallWithoutVectors(t *testing.T) {
	s := newStudyTest(t)
	_, err := s.DB.Exec(`
	INSERT INTO wrong_question(id,user_id,subject,subject_id,classification_status,question_core,semantic_summary,analysis_stale)
	VALUES (1,1,'考研数学','math_grad','confirmed','原题','',0),
	(2,1,'考研数学','math_grad','confirmed','同方法','',0),
	(3,1,'考研数学','math_grad','confirmed','同题型','',0),
	(4,1,'考研数学','math_grad','confirmed','同知识点','',0),
	(5,1,'考研数学','math_grad','confirmed','不同类别同名','',0),
	(6,1,'考研数学','math_grad','confirmed','多重命中','',0),
	(7,1,'考研数学','math_grad','confirmed','过期','',1),
	(8,2,'考研数学','math_grad','confirmed','他人题目','',0),
	(9,1,'高中数学','highschool_math','confirmed','其他学科','',0),
	(10,1,'考研数学','math_grad','pending','未确认','',0);
	INSERT INTO tag(id,user_id,tag_type,tag_name) VALUES
	(1,1,'knowledge_point','导数'),(2,1,'method','换元法'),(3,1,'problem_type','证明题'),(4,1,'method','导数');
	INSERT INTO wrong_question_tag(question_id,tag_id,tag_type) VALUES
	(1,1,'knowledge_point'),(1,2,'method'),(1,3,'problem_type'),(2,2,'method'),
	(3,3,'problem_type'),(5,4,'method'),(6,1,'knowledge_point'),(6,2,'method'),(7,1,'knowledge_point');
	UPDATE question_learning SET knowledge_points='[" 导数 "]' WHERE question_id IN (4,6,8,9,10);`)
	if err != nil {
		t.Fatal(err)
	}
	local := &LocalVector{DB: s.DB, Config: func() config.EmbeddingModelConfig { return config.EmbeddingModelConfig{} }}
	svc := NewQuestionService(repository.NewSQLiteQuestionRepository(s.DB), nil, nil, &VectorService{Local: local})
	ctx := SetUserID(context.Background(), 1)
	out, err := svc.Similar(ctx, 1, dto.SimilarQuestionRequest{UseTagFilter: true})
	if err != nil || len(out.List) != 4 {
		t.Fatal(err, out)
	}
	for i, id := range []int64{6, 2, 3, 4} {
		item := out.List[i]
		if item.QuestionID != id || item.SimilarityType != "tag" || !strings.Contains(item.Reason, []string{"同知识点", "同解题方法", "同题型", "同知识点"}[i]) {
			t.Fatal(item)
		}
	}
	if len(out.List[0].MatchedTags) != 2 {
		t.Fatal(out.List[0])
	}
	// Older clients still send "semantic"; it is an alias for the tag-only
	// knowledge mode and must not require an embedding model.
	alias, err := svc.Similar(ctx, 1, dto.SimilarQuestionRequest{VectorType: "semantic", UseTagFilter: true})
	if err != nil || len(alias.List) != len(out.List) {
		t.Fatal(err, alias)
	}
	for i := range out.List {
		if alias.List[i].QuestionID != out.List[i].QuestionID || alias.List[i].SimilarityType != "tag" {
			t.Fatal(alias.List[i])
		}
	}
	p, err := s.CreatePaper(1, StudyPaperInput{Strategy: "similar", SourceQuestionID: 1, Count: 3})
	if err != nil || len(p.Items) != 3 || p.Items[0].ID != 6 {
		t.Fatal(err, p)
	}
}

func TestQuestionFormatDoesNotMatch(t *testing.T) {
	s := newStudyTest(t)
	_, err := s.DB.Exec(`
	INSERT INTO wrong_question(id,user_id,subject,subject_id,classification_status,question_core,semantic_summary)
	VALUES (1,1,'考研数学','math_grad','confirmed','原题',''),
	(2,1,'考研数学','math_grad','confirmed','只有题目形式相同','');
	UPDATE question_learning SET question_type='single',legacy_wrong=0 WHERE question_id IN (1,2);
	INSERT INTO tag(id,user_id,tag_type,tag_name) VALUES (1,1,'knowledge_point','导数');
	INSERT INTO wrong_question_tag(question_id,tag_id,tag_type) VALUES (1,1,'knowledge_point');`)
	if err != nil {
		t.Fatal(err)
	}
	base, ok := repository.NewSQLiteQuestionRepository(s.DB).GetByID(1)
	if !ok {
		t.Fatal("question not found")
	}
	matches, err := questionMatches(s.DB, base)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := matches[2]; ok {
		t.Fatalf("same question_type must not match: %+v", matches[2])
	}
	if len(matches) != 0 {
		t.Fatalf("unexpected matches: %+v", matches)
	}
}

func TestMistakeRecallUsesOnlyMistakeVectors(t *testing.T) {
	s := newStudyTest(t)
	_, err := s.DB.Exec(`
		INSERT INTO wrong_question(id,user_id,subject,subject_id,classification_status,question_core,wrong_solution,semantic_summary,mistake_summary)
		VALUES (1,1,'考研数学','math_grad','confirmed','原题','原错误','',''),
		       (2,1,'考研数学','math_grad','confirmed','只有相同错因','另一个错误','',''),
		       (3,1,'考研数学','math_grad','confirmed','错因不同但模式最近','第三个错误','',''),
		       (4,1,'考研数学','math_grad','confirmed','错因相同但模式较远','第四个错误','',''),
		       (5,1,'考研数学','math_grad','confirmed','只有旧语义向量','第五个错误','','');
		INSERT INTO tag(id,user_id,tag_type,tag_name) VALUES (1,1,'mistake_reason','计算粗心');
		INSERT INTO wrong_question_tag(question_id,tag_id,tag_type) VALUES (1,1,'mistake_reason'),(2,1,'mistake_reason'),(4,1,'mistake_reason');`)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"data": []any{map[string]any{"embedding": []float64{1, 0, 0}}}})
	}))
	defer server.Close()
	cfg := config.EmbeddingModelConfig{ProviderType: "openai_compatible", BaseURL: server.URL, Model: "test", APIKey: "test"}
	local := &LocalVector{DB: s.DB, Config: func() config.EmbeddingModelConfig { return cfg }}
	insert := func(id int64, kind string, values []float64) {
		t.Helper()
		if _, e := s.DB.Exec("INSERT INTO local_vector(question_id,vector_type,model,dimension,content_hash,vector,format_version) VALUES(?,?,?,?,?,?,?)", id, kind, local.modelKey(cfg), len(values), "test", vectorBytes(values), MistakeVectorVersion); e != nil {
			t.Fatal(e)
		}
	}
	insert(3, "mistake", []float64{1, 0, 0})
	insert(4, "mistake", []float64{4, 3, 0})
	insert(2, "mistake", []float64{0.528, 0.849, 0})
	insert(5, "semantic", []float64{1, 0, 0})
	base, ok := repository.NewSQLiteQuestionRepository(s.DB).GetByID(1)
	if !ok {
		t.Fatal("question not found")
	}
	got, err := local.Search(base, "mistake", 10, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0].QuestionID != 3 || got[1].QuestionID != 4 || got[0].Score != 1 {
		t.Fatalf("mistake vector-only ranking: %+v", got)
	}
	// Optional same-mistake-reason filtering narrows vectors, but never adds a
	// tag-only candidate or changes cosine order.
	filtered, err := local.Search(base, "mistake", 10, true)
	if err != nil || len(filtered) != 1 || filtered[0].QuestionID != 4 {
		t.Fatalf("mistake filter: %+v %v", filtered, err)
	}
	if _, err := s.DB.Exec("DELETE FROM local_vector WHERE question_id IN (3, 4)"); err != nil {
		t.Fatal(err)
	}
	got, err = local.Search(base, "mistake", 10, false)
	if err != nil || len(got) != 0 {
		t.Fatalf("weak neighbors must not pad empty results: %+v %v", got, err)
	}
}

func TestPracticeRenameAndDefaultTitle(t *testing.T) {
	s := newStudyTest(t)
	q := studyTestQuestion(t, s)
	p, err := s.CreatePaper(1, StudyPaperInput{IDs: []int64{q.ID}, Title: "  "})
	if err != nil {
		t.Fatal(err)
	}
	want := time.Unix(p.CreatedAt, 0).UTC().Add(8 * time.Hour).Format("06-01.02-15:04")
	if p.Title != want {
		t.Fatal(p.Title, want)
	}
	if _, err = s.CreateAttempt(1, p.ID, "title-test"); err != nil {
		t.Fatal(err)
	}
	if _, err = s.RenamePaper(2, p.ID, "foreign"); err == nil {
		t.Fatal("foreign rename")
	}
	if _, err = s.RenamePaper(1, p.ID, strings.Repeat("长", 101)); err == nil {
		t.Fatal("oversize title")
	}
	if _, err = s.RenamePaper(1, p.ID, " 专项复习 "); err != nil {
		t.Fatal(err)
	}
	records, err := s.Attempts(1)
	if err != nil || len(records) != 1 || records[0]["title"] != "专项复习" {
		t.Fatal(err, records)
	}
	if got, err := s.RenamePaper(1, p.ID, " "); err != nil || got != want {
		t.Fatal(err, got)
	}
}
