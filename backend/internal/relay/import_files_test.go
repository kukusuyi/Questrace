package relay

import (
	"maps"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
)

func TestReferencedImportFiles(t *testing.T) {
	db, err := sqlite.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	_, err = db.Exec(`
INSERT INTO user(id,username) VALUES (1,'owner'),(2,'other');
WITH RECURSIVE files(id) AS (VALUES(1) UNION ALL SELECT id+1 FROM files WHERE id<20)
INSERT INTO file_record(id,user_id,bucket_name,object_key,file_name,file_url)
    SELECT id,CASE WHEN id=20 THEN 2 ELSE 1 END,'','file'||id,'','' FROM files;
INSERT INTO wrong_question(id,user_id,subject,question_core,semantic_summary,source_image_id,is_deleted)
    VALUES(1,1,'math','active','',1,0),(2,1,'math','deleted','',12,1),(3,2,'math','other','',20,0);
UPDATE question_learning SET source_regions='[{"file_id":2}]' WHERE question_id=1;
UPDATE question_learning SET source_regions='[{"file_id":13}]' WHERE question_id=2;
INSERT INTO study_document(user_id,name,original_file_id,pages_json,created_at)
    VALUES(1,'handout',3,'[{"file_id":4},{"file_id":20}]',1),(2,'other',NULL,'[{"file_id":19}]',1);
INSERT INTO study_paper(id,user_id,title,mode,items_json,created_at) VALUES
    (1,1,'active','practice','[{"id":1,"source_image_id":5,"source_regions":[{"file_id":6}]}]',1),
    (2,1,'partial','practice','[{"id":1,"source_image_id":14},{"id":2}]',1);
INSERT INTO study_attempt(id,user_id,paper_id,client_id,answers_json,created_at) VALUES
    (1,1,1,'1','{"1":{"image_ids":[7],"ink_image_ids":[8],"pages":[{"source_file_id":9}]}}',1),
    (2,1,2,'2','{"1":{"image_ids":[15]}}',1);
INSERT INTO study_conflict(attempt_id,answers_json,base_revision,created_at) VALUES
    (1,'{"1":{"image_ids":[10]}}',1,1),(2,'{"1":{"image_ids":[16]}}',1,1);
INSERT INTO study_grade(attempt_id,question_id,answer_version,verdict,score,max_score,source,created_at) VALUES
    (1,1,'{"ink_image_ids":[11]}','correct',10,10,'manual',1),
    (2,1,'{"ink_image_ids":[17]}','correct',10,10,'manual',1);
INSERT INTO ocr_record(user_id,image_id,image_url,status) VALUES(1,18,'file18','success');
`)
	if err != nil {
		t.Fatal(err)
	}
	got, err := referencedImportFiles(t.Context(), ImportSource{DB: db, UserID: 1})
	if err != nil {
		t.Fatal(err)
	}
	want := make(map[int64]bool)
	for i := int64(1); i <= 11; i++ {
		want[i] = true
	}
	if !maps.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
}
