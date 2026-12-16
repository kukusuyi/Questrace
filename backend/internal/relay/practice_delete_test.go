package relay

import (
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/service"
)

func practiceStores(t *testing.T) (*Store, *Store) {
	t.Helper()
	cloud, pc := testStore(t, 0), testStore(t, 1)
	_, err := cloud.DB.Exec(`
 INSERT INTO study_paper(id,user_id,title,mode,items_json,created_at) VALUES(1,1,'old','practice','[]',1),(2,1,'keep','practice','[]',2);
 INSERT INTO study_attempt(id,user_id,paper_id,client_id,created_at) VALUES(1,1,1,'a',1),(2,1,2,'b',2),(3,1,2,'c',3);
 INSERT INTO study_conflict(attempt_id,answers_json,base_revision,created_at) VALUES(1,'{}',1,1);
 INSERT INTO study_job(user_id,kind,resource_id,created_at,updated_at) VALUES(1,'grade',1,1,1);
 INSERT OR IGNORE INTO study_review_baseline VALUES(1,'unmastered',0,0,0,0);
 INSERT INTO study_grade(attempt_id,question_id,answer_version,verdict,score,max_score,source,created_at) VALUES(1,1,'{}','pending',0,10,'manual',1);`)
	if err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	return cloud, pc
}

func checkPractice(t *testing.T, s *Store) {
	t.Helper()
	for table, want := range map[string]int{"study_paper": 1, "study_attempt": 1, "study_grade": 0, "study_conflict": 0, "study_job": 0} {
		var n int
		if err := s.DB.QueryRow("SELECT count(*) FROM " + table).Scan(&n); err != nil || n != want {
			t.Fatalf("%s = %d, want %d: %v", table, n, want, err)
		}
	}
	var id int
	if err := s.DB.QueryRow("SELECT id FROM study_attempt").Scan(&id); err != nil || id != 2 {
		t.Fatal(id, err)
	}
}

func TestPullPracticeDeletionAfterOfflineEdits(t *testing.T) {
	cloud, pc := practiceStores(t)
	_, err := pc.DB.Exec(`UPDATE study_attempt SET answers_json='{"1":"offline"}' WHERE id=1;
 INSERT INTO study_conflict(attempt_id,answers_json,base_revision,created_at) VALUES(1,'{}',1,1);
 INSERT INTO study_attempt(id,user_id,paper_id,client_id,created_at) VALUES(4097,1,1,'offline',4);
 INSERT INTO study_conflict(attempt_id,answers_json,base_revision,created_at) VALUES(4097,'{}',1,1);`)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.StudyService{DB: cloud.DB}
	for _, id := range []int64{1, 3} {
		if err := svc.DeleteAttempt(1, id); err != nil {
			t.Fatal(err)
		}
	}
	pull(t, cloud, pc)
	pull(t, cloud, pc)
	checkPractice(t, pc)
	var n int
	if err := pc.DB.QueryRow("SELECT count(*) FROM sync_archive").Scan(&n); err != nil || n != 4 {
		t.Fatal(n, err)
	}
	if out, err := pc.Outbox(); err != nil || len(out) != 0 {
		t.Fatal(err, jsonText(out))
	}
}

func TestPushPracticeDeletion(t *testing.T) {
	cloud, pc := practiceStores(t)
	svc := service.StudyService{DB: pc.DB}
	for _, id := range []int64{1, 3} {
		if err := svc.DeleteAttempt(1, id); err != nil {
			t.Fatal(err)
		}
	}
	batch, err := pc.Outbox()
	if err != nil {
		t.Fatal(err)
	}
	acks, err := cloud.Push(batch, 1)
	if err != nil {
		t.Fatal(err)
	}
	if err = pc.Confirm(batch, acks); err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	checkPractice(t, cloud)
	checkPractice(t, pc)
}
