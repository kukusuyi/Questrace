package app

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"golang.org/x/crypto/bcrypt"
)

func TestDesktopLocalImport(t *testing.T) {
	ctx := t.Context()
	local := newTestRuntime(t)
	cloudRT := newTestRuntime(t)
	setupAndLogin(t, cloudRT)
	exec := func(rt *LocalRuntime, stmt string) {
		t.Helper()
		if _, err := rt.DB.Exec(stmt); err != nil {
			t.Fatal(err)
		}
	}
	exec(cloudRT, `
 INSERT INTO wrong_question(id,user_id,subject,question_core,semantic_summary) VALUES(1,1,'math','cloud','');
 INSERT INTO tag(id,user_id,tag_name,tag_type) VALUES(1,1,'same','method');
 `)
	exec(local, `
 INSERT INTO user(id,username,role,password_hash) VALUES(1,'other','user','private'),(2,'local','admin','private');
 INSERT INTO custom_subject(id,user_id,name,normalized_name) VALUES('custom_old',2,'学科','学科');
 INSERT INTO file_record(id,user_id,bucket_name,object_key,file_name,file_size,file_url) VALUES
 (1,2,'','wrong-question/a.png','a.png',3,'/api/v1/files/content/wrong-question/a.png'),
 (2,2,'','wrong-question/b.png','b.png',3,'/api/v1/files/content/wrong-question/b.png'),
 (3,2,'','wrong-question/draft.png','draft.png',3,'/api/v1/files/content/wrong-question/draft.png');
 INSERT INTO wrong_question(id,user_id,subject,subject_id,question_core,semantic_summary,source_image_id,source_image_url,is_deleted) VALUES
 (1,2,'学科','custom_old','local','',1,'/api/v1/files/content/wrong-question/a.png',0),
 (2,1,'math','','private','',null,null,0),(3,2,'math','','deleted','',null,null,1);
 INSERT INTO study_document(id,user_id,name,original_file_id,pages_json,created_at) VALUES(1,2,'doc',2,'[{"file_id":2}]',1);
 UPDATE question_learning SET reference_answer='answer',source_regions='[{"document_id":1,"file_id":2}]' WHERE question_id=1;
 INSERT INTO tag(id,user_id,tag_name,tag_type) VALUES(1,2,'same','method'),(2,2,'new','method');
 INSERT INTO wrong_question_tag(question_id,tag_id,tag_type) VALUES(1,1,'method'),(1,2,'method');
 INSERT INTO study_paper(id,user_id,title,mode,items_json,created_at) VALUES
 (1,2,'paper','practice','[{"id":1,"subject_id":"custom_old"}]',1),
 (2,2,'deleted','practice','[{"id":3}]',1);
 INSERT INTO study_attempt(id,user_id,paper_id,client_id,answers_json,created_at) VALUES(1,2,1,'old','{"1":{"text":"response","image_ids":[2]}}',1);
 INSERT INTO study_grade(attempt_id,question_id,answer_version,verdict,score,max_score,source,created_at) VALUES(1,1,'{"image_ids":[2]}','correct',10,10,'manual',1);
 INSERT INTO review_session(id,user_id,requested_count,created_at) VALUES(1,2,1,1);
 INSERT INTO review_session_item(session_id,question_id,position,result) VALUES(1,1,1,'correct');
 INSERT INTO review_record(user_id,question_id,review_result,mastery_before,mastery_after,session_id) VALUES(2,1,'correct','unmastered','learning',1);
 `)
	dir := filepath.Join(local.files.Root, "wrong-question")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	put := func(name string) {
		if err := os.WriteFile(filepath.Join(dir, name), []byte("img"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	put("a.png")

	c := newCloud("https://cloud.test", grant{})
	c.http.Transport = progressLink(func(r *http.Request) (*http.Response, error) {
		rec := httptest.NewRecorder()
		cloudRT.ServeHTTP(rec, r)
		return rec.Result(), nil
	})
	var g grant
	if err := c.call(ctx, "enroll", credential{"owner", "password123", "test"}, &g); err != nil {
		t.Fatal(err)
	}
	master := config.RandomSecret()
	d, _, err := LoadDesktop(local.Config().DataDir, master)
	if err != nil {
		t.Fatal(err)
	}
	saved := desktopGrant{grant: g, Local: &localAccount{Instance: local.store.Instance, ID: 2, Username: "local", Target: "owner", Offer: "offer"}}
	raw, _ := json.Marshal(saved)
	secret, err := seal(d.master, g.Instance+"@"+c.url, raw, false)
	if err != nil {
		t.Fatal(err)
	}
	if err = d.save(modeState{Mode: "relay", URL: c.url, Instance: g.Instance, Secret: secret}); err != nil {
		t.Fatal(err)
	}
	d, _, err = LoadDesktop(local.Config().DataDir, master)
	if err != nil || d.local == nil {
		t.Fatal(err)
	}
	rt := newTestRuntime(t)
	if err = rt.AttachDesktop(d); err != nil {
		t.Fatal(err)
	}
	p := rt.replica
	defer p.stopModels()
	p.cloud.http = c.http
	step := func() {
		t.Helper()
		if err := p.step(ctx, false); err != nil {
			t.Fatal(err)
		}
	}
	step()
	code, res := request(t, rt, "POST", "https://desktop/api/v1/auth/login", "", map[string]string{"username": "owner", "password": "password123"})
	if code != 200 {
		t.Fatal(res)
	}
	token := res["data"].(map[string]any)["token"].(string)
	mode := func(body string, status int) map[string]any {
		t.Helper()
		method := "GET"
		if body != "" {
			method = "POST"
		}
		r := httptest.NewRequest(method, "http://127.0.0.1:8080/api/v1/desktop/mode", bytes.NewBufferString(body))
		r.RemoteAddr = "127.0.0.1:9000"
		r.Header.Set("Authorization", "Bearer "+token)
		r.Header.Set("X-Desktop-Token", d.Token)
		rec := httptest.NewRecorder()
		rt.ServeHTTP(rec, r)
		if rec.Code != status {
			t.Fatal(rec.Code, rec.Body.String())
		}
		var result struct{ Data map[string]any }
		if status == 200 && json.Unmarshal(rec.Body.Bytes(), &result) != nil {
			t.Fatal(rec.Body.String())
		}
		return result.Data
	}
	if offer := mode("", 200)["local"].(map[string]any); offer["questions"] != float64(1) || offer["target"] != "owner" || offer["source"] != "local" {
		t.Fatal(offer)
	}
	mode(`{"mode":"import","offer":"offer"}`, 409)
	mode(`{"mode":"import","confirm":true,"offer":"stale"}`, 409)
	const confirm = `{"mode":"import","confirm":true,"offer":"offer"}`
	d.local.Target = "someone"
	mode(confirm, 403)
	d.local.Target = "owner"
	mode(confirm, 409)
	if files, err := os.ReadDir(filepath.Join(rt.files.Root, "wrong-question")); err != nil || len(files) > 0 {
		t.Fatal("rollback", files, err)
	}
	count := func(rt *LocalRuntime, query string, want int) {
		t.Helper()
		var n int
		if err := rt.DB.QueryRow("SELECT count(*) FROM " + query).Scan(&n); err != nil || n != want {
			t.Fatal(query, n, err)
		}
	}
	count(rt, "sync_row WHERE dirty=1", 0)
	put("b.png")
	if result := mode(confirm, 200); result["questions"] != float64(1) || result["skipped"] != float64(1) {
		t.Fatal(result)
	}
	mode(confirm, 409)
	if mode("", 200)["local"] != nil {
		t.Fatal("offered twice")
	}
	step()
	step()
	for _, db := range []*LocalRuntime{rt, cloudRT} {
		count(db, "wrong_question", 2)
		count(db, "wrong_question WHERE id=1 AND question_core='cloud'", 1)
		count(db, "wrong_question q JOIN custom_subject s ON s.id=q.subject_id JOIN question_learning l ON q.id=l.question_id WHERE q.question_core='local' AND l.reference_answer='answer' AND q.user_id=1 AND s.user_id=1", 1)
		count(db, "wrong_question_tag", 2)
		count(db, "tag", 2)
		count(db, "study_attempt", 1)
		count(db, "study_grade", 1)
		count(db, "study_paper", 1)
		count(db, "review_record", 1)
		count(db, "file_record", 2)
		count(db, "pragma_foreign_key_check", 0)
		var key string
		if err := db.DB.QueryRow("SELECT object_key FROM file_record f JOIN wrong_question q ON f.id=q.source_image_id WHERE f.file_url=q.source_image_url").Scan(&key); err != nil {
			t.Fatal(err)
		}
		b, err := os.ReadFile(filepath.Join(db.files.Root, key))
		if err != nil || string(b) != "img" || strings.Contains(key, "/a.png") {
			t.Fatal(key, err)
		}
	}
	count(rt, "sync_row WHERE dirty=1 OR conflict=1", 0)
	count(local, "wrong_question WHERE id=1 AND user_id=2 AND source_image_id=1", 1)
	exec(local, "INSERT INTO wrong_question(user_id,subject,question_core,semantic_summary) VALUES(2,'math','second','')")
	// A desktop already using relay mode has no binding in its old grant.
	d.local = nil
	hash, err := bcrypt.GenerateFromPassword([]byte("local-test-password"), bcrypt.MinCost)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = local.DB.Exec("UPDATE user SET password_hash=? WHERE id=2", string(hash)); err != nil {
		t.Fatal(err)
	}
	if data := mode("", 200); data["verify_local"] != true || data["local"] != nil {
		t.Fatal(data)
	}
	mode(confirm, 403)
	mode(`{"mode":"verify-local","password":"wrong"}`, 400)
	offer := mode(`{"mode":"verify-local","password":"local-test-password"}`, 200)
	count(rt, "wrong_question", 2)
	if offer["source"] != "local" || offer["target"] != "owner" {
		t.Fatal(offer)
	}
	body, _ := json.Marshal(map[string]any{"mode": "import", "offer": offer["offer"], "confirm": true})
	if result := mode(string(body), 200); result["questions"] != float64(1) {
		t.Fatal(result)
	}
	step()
	count(cloudRT, "wrong_question", 3)
}
