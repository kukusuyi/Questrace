package relay

import (
	"database/sql"
	"errors"
	"fmt"
	"github.com/kukusuyi/Questrace/backend/internal/service"
	"slices"
	"strconv"
	"strings"
)

type entity struct{ name, pk, owner, skip string }

const questionOwner = "(SELECT user_id FROM wrong_question WHERE id=@.question_id)"
const attemptOwner = "(SELECT user_id FROM study_attempt WHERE id=@.attempt_id)"

var tables = []entity{
	{"user", "id", "@.id", "password_hash"},
	{"custom_subject", "id", "@.user_id", ""},
	{"file_record", "id", "@.user_id", "question_id"},
	{"tag", "id", "@.user_id", "usage_count,search_text"},
	{"wrong_question", "id", "@.user_id", "search_text"},
	{"question_learning", "question_id", questionOwner, ""},
	{"wrong_question_tag", "question_id,tag_id", questionOwner, "id"},
	{"ocr_record", "id", "@.user_id", ""},
	{"ai_analysis_record", "id", "@.user_id", ""},
	{"review_session", "id", "@.user_id", ""},
	{"review_session_item", "session_id,question_id", questionOwner, ""},
	{"review_record", "id", "@.user_id", ""},
	{"study_document", "id", "@.user_id", ""},
	{"study_paper", "id", "@.user_id", ""},
	{"study_attempt", "id", "@.user_id", ""},
	{"study_conflict", "id", attemptOwner, ""},
	{"study_review_baseline", "question_id", questionOwner, ""},
	{"study_grade", "id", attemptOwner, ""},
	{"review_plan", "question_id", questionOwner, ""},
	{"study_job", "id", "@.user_id", ""},
}

type Table struct {
	entity
	columns []string
	rank    int
}
type Store struct {
	DB       *sql.DB
	tables   map[string]Table
	Instance string
	Slot     int
}

func Open(db *sql.DB) (*Store, error) {
	s := &Store{DB: db, tables: map[string]Table{}}
	if err := db.QueryRow("SELECT instance,slot FROM sync_node").Scan(&s.Instance, &s.Slot); err != nil {
		return nil, err
	}
	for i, e := range tables {
		t := Table{entity: e, rank: i}
		rows, err := db.Query("SELECT name FROM pragma_table_info(?) ORDER BY cid", e.name)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var c string
			if err = rows.Scan(&c); err != nil {
				rows.Close()
				return nil, err
			}
			if !slices.Contains(keys(e.skip), c) {
				t.columns = append(t.columns, c)
			}
		}
		if err = rows.Close(); err != nil {
			return nil, err
		}
		s.tables[e.name] = t
	}
	return s, nil
}
func (t Table) expr(alias string) (string, string, string) {
	fields, ids := []string{}, []string{}
	for _, col := range t.columns {
		fields = append(fields, "'"+col+"'", alias+"."+col)
	}
	for _, id := range keys(t.pk) {
		ids = append(ids, "cast("+alias+"."+id+" as text)")
	}
	return strings.Join(ids, "||':'||"), strings.ReplaceAll(t.owner, "@", alias), "json_object(" + strings.Join(fields, ",") + ")"
}
func (s *Store) Activate(slot int, instance string) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var prev int
	var id string
	if err = tx.QueryRow("SELECT slot,instance FROM sync_node").Scan(&prev, &id); err != nil {
		return err
	}
	if prev >= 0 && (id != instance || (prev == 0) != (slot == 0)) {
		return errors.New("数据集身份不匹配")
	}
	if _, err = tx.Exec("UPDATE sync_node SET slot=?,instance=?", slot, instance); err != nil {
		return err
	}
	if prev < 0 {
		if slot == 0 {
			// Freeze pre-sync mastery before any distributed review submissions arrive.
			if _, err = tx.Exec(`INSERT OR IGNORE INTO study_review_baseline(question_id,mastery,streak,due_at,last_reviewed_at,legacy_record_id)
    SELECT q.id,q.mastery_status,p.streak,p.due_at,p.last_reviewed_at,coalesce((SELECT max(id) FROM review_record WHERE question_id=q.id),0)
    FROM wrong_question q JOIN review_plan p ON p.question_id=q.id;
   CREATE TRIGGER sync_initial_review AFTER INSERT ON review_plan BEGIN
    INSERT OR IGNORE INTO study_review_baseline(question_id,mastery,streak,due_at,last_reviewed_at,legacy_record_id)
    VALUES(NEW.question_id,(SELECT mastery_status FROM wrong_question WHERE id=NEW.question_id),NEW.streak,NEW.due_at,NEW.last_reviewed_at,0);END;`); err != nil {
				return err
			}
			for _, verb := range []string{"INSERT", "UPDATE OF doc"} {
				old := "NULL"
				cond := ""
				if verb != "INSERT" {
					old = "OLD.doc"
					cond = " WHEN OLD.doc<>NEW.doc"
				}
				stmt := fmt.Sprintf(`CREATE TRIGGER sync_track_%s AFTER %s ON sync_row%s BEGIN
    INSERT INTO sync_log(kind,k,patch) VALUES(NEW.kind,NEW.k,sync_delta(%s,NEW.doc));
    UPDATE sync_row SET stamp=last_insert_rowid() WHERE kind=NEW.kind AND k=NEW.k; END;`, verb[:3], verb, cond, old)
				if _, err = tx.Exec(stmt); err != nil {
					return err
				}
			}
		}
		for _, e := range tables {
			t := s.tables[e.name]
			if slot == 0 {
				k, o, d := t.expr("a")
				if _, err = tx.Exec(fmt.Sprintf("INSERT INTO sync_row(kind,k,owner,doc) SELECT '%s',%s,%s,%s FROM %s a", t.name, k, o, d, t.name)); err != nil {
					return fmt.Errorf("seed %s: %w", t.name, err)
				}
			}
			for _, verb := range []string{"INSERT", "UPDATE", "DELETE"} {
				alias := "NEW"
				if verb == "DELETE" {
					alias = "OLD"
				}
				k, o, d := t.expr(alias)
				if verb == "DELETE" {
					d = "'null'"
				}
				dirty := "0"
				if slot > 0 {
					dirty = "1"
				}
				stmt := fmt.Sprintf(`CREATE TRIGGER sync_%s_%s AFTER %s ON %s WHEN (SELECT applying FROM sync_node)=0 BEGIN
   INSERT INTO sync_row(kind,k,owner,doc,dirty,op) VALUES('%s',%s,%s,%s,%s,lower(hex(randomblob(16))))
   ON CONFLICT(kind,k) DO UPDATE SET doc=excluded.doc,dirty=excluded.dirty,op=excluded.op WHERE sync_row.doc<>excluded.doc; END;`,
					t.name, verb, verb, t.name, t.name, k, o, d, dirty)
				if _, err = tx.Exec(stmt); err != nil {
					return err
				}
			}
		}
	}
	if err = tx.Commit(); err == nil {
		if s.Instance != instance {
			s.Instance = instance
		}
		s.Slot = slot
	}
	return err
}

func practiceRow(kind string) bool {
	switch kind {
	case "study_paper", "study_attempt", "study_grade", "study_conflict", "study_job":
		return true
	}
	return false
}

func (t Table) write(tx *sql.Tx, key string, old, d doc) error {
	pk := keys(t.pk)
	ids := strings.Split(key, ":")
	if len(ids) != len(pk) {
		return errPatch
	}
	if d == nil {
		if practiceRow(t.name) {
			_, err := tx.Exec("DELETE FROM "+t.name+" WHERE id=?", key)
			return err
		}
		if t.name != "wrong_question_tag" {
			return errPatch
		}
		_, err := tx.Exec("DELETE FROM wrong_question_tag WHERE question_id=? AND tag_id=?", ids[0], ids[1])
		return err
	}
	for i, k := range pk {
		v := jsonText(d[k])
		if str, ok := d[k].(string); ok {
			v = str
		}
		if ids[i] != v {
			return errPatch
		}
	}
	if len(d) != len(t.columns) {
		return errPatch
	}
	args := []any{}
	updates := []string{}
	for _, c := range t.columns {
		v, ok := d[c]
		if !ok {
			return errPatch
		}
		if f, ok := v.(float64); ok && f == float64(int64(f)) {
			v = int64(f)
		}
		args = append(args, v)
		switch v.(type) {
		case nil, string, int64, float64:
		default:
			return errPatch
		}
		if !slices.Contains(pk, c) && (old == nil || old[c] != d[c]) {
			updates = append(updates, c+"=excluded."+c)
		}
	}
	if len(updates) == 0 && old != nil {
		return nil
	}
	stmt := "INSERT INTO " + t.name + "(" + strings.Join(t.columns, ",") + ") VALUES(" + strings.TrimRight(strings.Repeat("?,", len(args)), ",") + ") ON CONFLICT(" + t.pk + ") DO "
	if len(updates) == 0 {
		stmt += "NOTHING"
	} else {
		stmt += "UPDATE SET " + strings.Join(updates, ",")
	}
	_, err := tx.Exec(stmt, args...)
	return err
}

type Change struct {
	Kind    string `json:"kind"`
	Key     string `json:"key"`
	Version int64  `json:"version"`
	Patch   patch  `json:"patch"`
	Op      string `json:"op,omitempty"`
	Owner   int64  `json:"owner,omitempty"`
	Digest  string `json:"digest,omitempty"`
	Size    int64  `json:"size,omitempty"`
	sent    string
}
type Ack struct {
	Op      string
	Version int64
	Stale   bool
}
type state struct {
	current, base doc
	stamp         int64
	owner         int64
	conflict      bool
}

func read(tx *sql.Tx, c Change) (state, error) {
	var st state
	var raw, b string
	err := tx.QueryRow("SELECT doc,base,stamp,owner,conflict FROM sync_row WHERE kind=? AND k=?", c.Kind, c.Key).Scan(&raw, &b, &st.stamp, &st.owner, &st.conflict)
	if err == sql.ErrNoRows {
		return st, nil
	}
	st.current = parse(raw)
	st.base = parse(b)
	return st, err
}
func (s *Store) accept(tx *sql.Tx, c Change, slot int) (Ack, error) {
	a := Ack{Op: c.Op}
	t, ok := s.tables[c.Kind]
	if !ok || len(c.Op) != 32 {
		return a, errPatch
	}
	err := tx.QueryRow("SELECT stamp FROM sync_receipt WHERE op=?", c.Op).Scan(&a.Version)
	if err == nil {
		return a, nil
	}
	if err != sql.ErrNoRows {
		return a, err
	}
	st, err := read(tx, c)
	if err != nil {
		return a, err
	}
	if c.Kind == "study_review_baseline" && st.current != nil {
		a.Stale = true
		return a, nil
	}
	if st.stamp != c.Version && !(c.Version == 0 && (c.Kind == "question_learning" || c.Kind == "review_plan") && st.owner == c.Owner && st.current != nil && st.stamp > 0 && isNewParent(tx, c, slot)) {
		a.Stale = true
		return a, nil
	}
	d, err := apply(st.current, c.Patch)
	if err != nil {
		return a, err
	}
	if practiceRow(c.Kind) && d == nil {
		if st.current == nil {
			a.Version = st.stamp
			return a, nil
		}
		if st.owner != c.Owner || c.Owner <= 0 {
			return a, errPatch
		}
	}
	if c.Kind == "wrong_question_tag" && d == nil && st.current == nil {
		return a, nil
	}
	if c.Kind == "user" {
		if st.current == nil || d == nil {
			return a, errPatch
		}
		for k, v := range st.current {
			if k != "education_stage" && k != "updated_at" && d[k] != v {
				return a, errPatch
			}
		}
	}
	if st.current == nil && d != nil && t.pk == "id" && c.Kind != "custom_subject" {
		id, e := strconv.ParseInt(c.Key, 10, 64)
		if e != nil || id <= 0 || id > 1<<53-1 || id%4096 != int64(slot) {
			return a, errPatch
		}
	}
	if d != nil {
		if uid, ok := d["user_id"]; ok && uid != float64(c.Owner) {
			return a, errPatch
		}
		if st.owner != 0 && st.owner != c.Owner {
			return a, errPatch
		}
		if c.Kind == "file_record" {
			if !validKey(d["object_key"]) || d["file_url"] != "/api/v1/files/content/"+d["object_key"].(string) {
				return a, errPatch
			}
			var n int
			if tx.QueryRow("SELECT count(*) FROM sync_blob WHERE path=? AND present=1 AND digest=? AND size=?", d["object_key"], c.Digest, d["file_size"]).Scan(&n) != nil || n != 1 {
				return a, errPatch
			}
		}
	}
	if d != nil {
		for field, table := range map[string]string{"question_id": "wrong_question", "attempt_id": "study_attempt", "paper_id": "study_paper", "session_id": "review_session", "tag_id": "tag", "source_image_id": "file_record", "original_file_id": "file_record", "image_id": "file_record"} {
			if id, ok := d[field]; ok && id != nil && !(c.Kind == "study_job" && field == "question_id" && d["kind"] == "import") {
				var uid int64
				if id == float64(0) && c.Kind == "study_job" {
					continue
				}
				if tx.QueryRow("SELECT user_id FROM "+table+" WHERE id=?", id).Scan(&uid) != nil || uid != c.Owner {
					return a, errPatch
				}
			}
		}
	}
	if err = t.write(tx, c.Key, st.current, d); err != nil {
		return a, err
	}
	if err = tx.QueryRow("SELECT stamp FROM sync_row WHERE kind=? AND k=?", c.Kind, c.Key).Scan(&a.Version); err != nil {
		return a, err
	}
	_, err = tx.Exec("INSERT INTO sync_receipt VALUES(?,?)", c.Op, a.Version)
	return a, err
}
func (s *Store) Push(batch []Change, slot int) ([]Ack, error) {
	tx, err := s.DB.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	result := []Ack{}
	rebuild := map[int64]int64{}
	for _, c := range batch {
		var deletedQuestion int64
		deletingGrade := c.Kind == "study_grade" && len(c.Patch) == 1 && len(c.Patch[0].Path) == 0 && c.Patch[0].Remove
		if deletingGrade {
			// Legacy grades without a baseline follow StudyService.DeleteAttempt.
			err = tx.QueryRow(`SELECT g.question_id FROM study_grade g
 JOIN study_review_baseline b ON b.question_id=g.question_id WHERE g.id=?`, c.Key).Scan(&deletedQuestion)
			if err != nil && err != sql.ErrNoRows {
				return nil, err
			}
		}
		a, err := s.accept(tx, c, slot)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", c.Kind, err)
		}
		result = append(result, a)
		if deletingGrade {
			if !a.Stale && deletedQuestion != 0 {
				rebuild[deletedQuestion] = c.Owner
			}
			continue
		}
		if !a.Stale && (c.Kind == "review_record" || c.Kind == "study_grade") {
			var qid int64
			if err = tx.QueryRow("SELECT question_id FROM "+c.Kind+" WHERE id=?", c.Key).Scan(&qid); err != nil {
				return nil, err
			}
			rebuild[qid] = c.Owner
		}
	}
	for qid, uid := range rebuild {
		if err = service.RebuildSyncedReview(tx, uid, qid); err != nil {
			return nil, err
		}
	}
	return result, tx.Commit()
}

// These two child rows are created automatically on insertion of the parent.
func isNewParent(tx *sql.Tx, c Change, slot int) bool {
	var id int64
	return tx.QueryRow("SELECT id FROM wrong_question WHERE id=? AND id%4096=? AND user_id=?", c.Key, slot, c.Owner).Scan(&id) == nil
}
