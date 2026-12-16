package relay

import (
	"encoding/json"
	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
	"strings"
	"testing"
)

func testStore(t *testing.T, slot int) *Store {
	t.Helper()
	db, err := sqlite.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	s, err := Open(db)
	if err != nil {
		t.Fatal(err)
	}
	if slot == 0 {
		if _, err = db.Exec("INSERT INTO user(username,password_hash,role) VALUES('tester','secret','admin');INSERT INTO wrong_question(user_id,subject,question_core,semantic_summary)VALUES(1,'math','x','');"); err != nil {
			t.Fatal(err)
		}
	}
	if err = s.Activate(slot, "test"); err != nil {
		t.Fatal(err)
	}
	return s
}
func pull(t *testing.T, cloud, pc *Store) {
	t.Helper()
	for {
		q, err := pc.Next()
		if err != nil {
			t.Fatal(err)
		}
		page, err := cloud.Pull(q, pc.Slot)
		if err != nil {
			t.Fatal(err)
		}
		raw := jsonText(page)
		if strings.Contains(raw, "secret") {
			t.Fatal("password exported")
		}
		var decoded Page
		if err = json.Unmarshal([]byte(raw), &decoded); err != nil {
			t.Fatal(err)
		}
		if err = pc.Receive(decoded); err != nil {
			t.Fatal(err)
		}
		if !page.More {
			return
		}
	}
}
func TestTwoWay(t *testing.T) {
	cloud, pc, b := testStore(t, 0), testStore(t, 1), testStore(t, 2)
	pull(t, cloud, pc)
	pull(t, cloud, b)
	if _, err := pc.DB.Exec("UPDATE wrong_question SET standard_solution='answer' WHERE id=1"); err != nil {
		t.Fatal(err)
	}
	if _, err := cloud.DB.Exec("UPDATE wrong_question SET question_core='updated' WHERE id=1"); err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	out, err := pc.Outbox()
	if err != nil || len(out) != 1 || strings.Contains(jsonText(out), "updated") {
		t.Fatal(err, jsonText(out))
	}
	a, err := cloud.Push(out, 1)
	if err != nil {
		t.Fatal(err)
	}
	again, err := cloud.Push(out, 1)
	if err != nil || jsonText(a) != jsonText(again) {
		t.Fatal(err)
	}
	if err = pc.Confirm(out, a); err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	pull(t, cloud, b)
	for _, s := range []*Store{cloud, pc, b} {
		var core, answer string
		if err = s.DB.QueryRow("SELECT question_core,standard_solution FROM wrong_question WHERE id=1").Scan(&core, &answer); err != nil || core != "updated" || answer != "answer" {
			t.Fatal(s.Slot, err, core, answer)
		}
	}
	b.DB.Exec("UPDATE wrong_question SET question_core='mine'")
	cloud.DB.Exec("UPDATE wrong_question SET question_core='other'")
	pull(t, cloud, b)
	conflicts, err := b.Conflicts(1)
	if err != nil || len(conflicts) != 1 {
		t.Fatal(err, conflicts)
	}
	if err = b.Resolve(1, conflicts[0].Op, "both"); err != nil {
		t.Fatal(err)
	}
}
func TestInk(t *testing.T) {
	a := doc{"answers_json": `{"1":{"pages":[{"strokes":[[1,2]]}]},"2":"untouched"}`}
	b := doc{"answers_json": `{"1":{"pages":[{"strokes":[[1,2],[3,4]]}]},"2":"untouched"}`}
	p := delta(a, b)
	got, err := apply(a, p)
	if err != nil || jsonText(got) != jsonText(b) || strings.Contains(jsonText(p), "untouched") {
		t.Fatal(err, jsonText(got), jsonText(p))
	}
}

func TestResumeAndConcurrentTag(t *testing.T) {
	cloud, pc := testStore(t, 0), testStore(t, 1)
	_, err := cloud.DB.Exec(`WITH RECURSIVE x(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM x WHERE n<230)
 INSERT INTO wrong_question(user_id,subject,question_core,semantic_summary) SELECT 1,'math','q'||n,'' FROM x`)
	if err != nil {
		t.Fatal(err)
	}
	q, _ := pc.Next()
	page, err := cloud.Pull(q, 1)
	if err != nil || !page.More {
		t.Fatal(err)
	}
	if err = pc.Receive(page); err != nil {
		t.Fatal(err)
	}
	var n int
	if pc.DB.QueryRow("SELECT count(*) FROM wrong_question").Scan(&n) != nil || n != 0 {
		t.Fatal("partial data visible")
	}
	if _, err = cloud.DB.Exec("UPDATE wrong_question SET question_core='new version' WHERE id=1"); err != nil {
		t.Fatal(err)
	}
	pc, err = Open(pc.DB)
	if err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	pull(t, cloud, pc)
	if pc.DB.QueryRow("SELECT count(*) FROM wrong_question WHERE id=1 AND question_core='new version'").Scan(&n) != nil || n != 1 {
		t.Fatal("missed concurrent write")
	}
	if _, err = pc.DB.Exec("INSERT INTO tag(id,user_id,tag_name,tag_type)VALUES(4097,1,'t','method');INSERT INTO wrong_question_tag(question_id,tag_id,tag_type)VALUES(1,4097,'method')"); err != nil {
		t.Fatal(err)
	}
	if _, err = cloud.DB.Exec("INSERT INTO tag(id,user_id,tag_name,tag_type)VALUES(4096,1,'t','method')"); err != nil {
		t.Fatal(err)
	}
	pull(t, cloud, pc)
	out, err := pc.Outbox()
	if err != nil || len(out) != 1 || out[0].Key != "1:4096" {
		t.Fatal(err, jsonText(out))
	}
	if _, err = cloud.Push(out, 1); err != nil {
		t.Fatal(err)
	}
}

func TestFieldTransferBudget(t *testing.T) {
	a := doc{"question_core": strings.Repeat("题", 16000), "standard_solution": "A", "source_image_id": float64(256)}
	b := doc{"question_core": a["question_core"], "standard_solution": "B", "source_image_id": a["source_image_id"]}
	data := jsonText(Change{Kind: "wrong_question", Key: "1", Version: 5, Patch: delta(a, b), Op: strings.Repeat("a", 32)})
	if len(data) > 256 || strings.Contains(data, "question_core") || strings.Contains(data, "source_image_id") {
		t.Fatal(len(data))
	}
	t.Logf("record=%d bytes, single-field change=%d bytes", len(jsonText(b)), len(data))
}
