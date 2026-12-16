package relay

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"strings"
)

type Page struct {
	Changes  []Change
	End      int64
	More     bool
	Snapshot bool
}
type Query struct {
	After, End     int64
	Snapshot, Wait bool
	Config         string
}

const limit = 512 * 1024

func (s *Store) Pull(q Query, slot int) (Page, error) {
	var page Page
	tx, err := s.DB.Begin()
	if err != nil {
		return page, err
	}
	defer tx.Rollback()
	var last int64
	if err = tx.QueryRow("SELECT coalesce(max(seq),0) FROM sync_log").Scan(&last); err != nil {
		return page, err
	}
	if q.End > last || q.After > last {
		return page, errors.New("云端游标已回退，请重新授权")
	}
	if q.End == 0 {
		q.End = last
	}
	page.End = q.End
	page.Snapshot = q.Snapshot
	sqlText := `SELECT seq,kind,k,patch FROM sync_log WHERE seq>? AND seq<=? ORDER BY seq LIMIT 201`
	args := []any{q.After, q.End}
	if q.Snapshot {
		if q.After == 0 {
			if _, err = tx.Exec("DELETE FROM sync_snapshot WHERE slot=?", slot); err != nil {
				return page, err
			}
			if _, err = tx.Exec("INSERT INTO sync_snapshot SELECT ?,stamp,kind,k,doc FROM sync_row WHERE doc<>'null'", slot); err != nil {
				return page, err
			}
		}
		sqlText = "SELECT seq,kind,k,doc FROM sync_snapshot WHERE seq>? AND seq<=? AND slot=? ORDER BY seq LIMIT 201"
		args = append(args, slot)
	} else {
		if _, err = tx.Exec("DELETE FROM sync_snapshot WHERE slot=?", slot); err != nil {
			return page, err
		}
	}
	rows, err := tx.Query(sqlText, args...)
	if err != nil {
		return page, err
	}
	defer rows.Close()
	size := 0
	for rows.Next() {
		var c Change
		var raw string
		if err = rows.Scan(&c.Version, &c.Kind, &c.Key, &raw); err != nil {
			return page, err
		}
		if len(page.Changes) >= 200 || (size > 0 && size+len(raw) > limit) {
			page.More = true
			break
		}
		if q.Snapshot {
			c.Patch = patch{{Value: parse(raw)}}
		} else if err = json.Unmarshal([]byte(raw), &c.Patch); err != nil {
			return page, err
		}
		page.Changes = append(page.Changes, c)
		size += len(raw)
	}
	if err = rows.Err(); err != nil {
		return page, err
	}
	rows.Close()
	return page, tx.Commit()
}
func (s *Store) Next() (Query, error) {
	var q Query
	err := s.DB.QueryRow(`SELECT coalesce((SELECT max(seq) FROM sync_stage),cursor),coalesce((SELECT CAST(v AS INTEGER) FROM sync_meta WHERE k='end'),0),1-ready FROM sync_node`).Scan(&q.After, &q.End, &q.Snapshot)
	return q, err
}
func (s *Store) Receive(p Page) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, c := range p.Changes {
		if _, ok := s.tables[c.Kind]; !ok {
			return errPatch
		}
		if _, err = tx.Exec("INSERT OR REPLACE INTO sync_stage VALUES(?,?,?,?)", c.Version, c.Kind, c.Key, jsonText(c)); err != nil {
			return err
		}
	}
	if p.More {
		if _, err = tx.Exec("INSERT OR REPLACE INTO sync_meta VALUES('end',?)", p.End); err != nil {
			return err
		}
		return tx.Commit()
	}
	if _, err = tx.Exec("PRAGMA defer_foreign_keys=ON; UPDATE sync_node SET applying=1"); err != nil {
		return err
	}
	// Aggregate repeated updates before touching business rows. Applying in
	// dependency order avoids temporary FK violations at page boundaries.
	for _, e := range tables {
		rows, er := tx.Query("SELECT patch FROM sync_stage WHERE kind=? ORDER BY seq", e.name)
		if er != nil {
			return er
		}
		var ordered []string
		changes := map[string][]Change{}
		for rows.Next() {
			var raw string
			var c Change
			if er = rows.Scan(&raw); er == nil {
				er = json.Unmarshal([]byte(raw), &c)
			}
			if er != nil {
				rows.Close()
				return er
			}
			if len(changes[c.Key]) == 0 {
				ordered = append(ordered, c.Key)
			}
			changes[c.Key] = append(changes[c.Key], c)
		}
		er = rows.Err()
		rows.Close()
		if er != nil {
			return er
		}
		for _, key := range ordered {
			if er = s.receiveRow(tx, changes[key]); er != nil {
				return fmt.Errorf("%s: %w", e.name, er)
			}
		}
	}
	// Offline grading may have created children unknown to the cloud.
	// Remove only dependents of explicit tombstones after all pages are applied.
	if err = archivePracticeOrphans(tx); err != nil {
		return err
	}
	if p.Snapshot {
		var check string
		if err = tx.QueryRow("PRAGMA quick_check").Scan(&check); err != nil || check != "ok" {
			return errors.New("副本校验失败")
		}
		var invalid int
		if err = tx.QueryRow("SELECT count(*) FROM pragma_foreign_key_check").Scan(&invalid); err != nil || invalid > 0 {
			return errors.New("副本引用不完整")
		}
	}
	if _, err = tx.Exec("DELETE FROM sync_stage;DELETE FROM sync_meta WHERE k='end';"); err != nil {
		return err
	}
	if _, err = tx.Exec("UPDATE sync_node SET cursor=?,ready=1,applying=0", p.End); err != nil {
		return err
	}
	return tx.Commit()
}
func (s *Store) receiveRow(tx *sql.Tx, list []Change) error {
	c := list[len(list)-1]
	t := s.tables[c.Kind]
	st, err := read(tx, c)
	if err != nil {
		return err
	}
	if st.stamp >= c.Version {
		return nil
	}
	remote := st.base
	for _, item := range list {
		if item.Version <= st.stamp {
			continue
		}
		remote, err = apply(remote, item.Patch)
		if err != nil {
			return err
		}
	}
	if c.Kind == "tag" && remote != nil && st.current == nil {
		if err = alignTag(tx, remote); err != nil {
			return err
		}
	}
	current, conflict := merge(st.base, st.current, remote)
	if c.Kind == "wrong_question_tag" && remote != nil && st.current != nil {
		current = remote
		conflict = false
	}
	if c.Kind == "custom_subject" && remote != nil && st.current != nil && remote["normalized_name"] == st.current["normalized_name"] {
		current = remote
		conflict = false
	}
	if c.Kind == "review_plan" || c.Kind == "study_review_baseline" {
		current = remote
		conflict = false
	}
	if st.conflict && !reflect.DeepEqual(st.current, remote) {
		current = st.current
		conflict = true
	}
	// A confirmed cloud deletion wins over offline changes. Preserve unsent
	// answers in the existing conflict archive, never queue a resurrection.
	if remote == nil && practiceRow(c.Kind) {
		if st.current != nil && !reflect.DeepEqual(st.current, st.base) {
			if _, err = tx.Exec("INSERT INTO sync_archive(owner,kind,k,doc,created) VALUES(?,?,?,?,unixepoch())", st.owner, c.Kind, c.Key, jsonText(st.current)); err != nil {
				return err
			}
		}
		current, conflict = nil, false
	}
	if !reflect.DeepEqual(current, st.current) {
		if err = t.write(tx, c.Key, st.current, current); err != nil {
			return err
		}
	}
	if current != nil {
		k, o, _ := t.expr("a")
		if err = tx.QueryRow("SELECT "+o+" FROM "+t.name+" a WHERE "+k+"=?", c.Key).Scan(&st.owner); err != nil {
			return err
		}
	}
	if c.Kind == "file_record" && remote != nil && c.Digest != "" {
		if !validKey(remote["object_key"]) {
			return errPatch
		}
		if _, err = tx.Exec("INSERT OR IGNORE INTO sync_blob VALUES(?,?,?,0)", remote["object_key"], c.Digest, c.Size); err != nil {
			return err
		}
	}
	_, err = tx.Exec(`INSERT OR REPLACE INTO sync_row(kind,k,owner,doc,base,stamp,dirty,conflict,op)
 VALUES(?,?,?,?,?,?,?,?,lower(hex(randomblob(16))))`, c.Kind, c.Key, st.owner, jsonText(current), jsonText(remote), c.Version, !reflect.DeepEqual(current, remote), conflict)
	return err
}

func archivePracticeOrphans(tx *sql.Tx) error {
	for _, child := range []struct{ kind, parent, field string }{
		{"study_attempt", "study_paper", "paper_id"},
		{"study_conflict", "study_attempt", "attempt_id"},
		{"study_grade", "study_attempt", "attempt_id"},
		{"study_job", "study_attempt", "resource_id"},
	} {
		condition := `kind=? AND dirty=1 AND doc<>'null' AND EXISTS (
 SELECT 1 FROM sync_row parent WHERE parent.kind=? AND parent.k=CAST(json_extract(sync_row.doc,'$.` + child.field + `') AS TEXT)
 AND parent.doc='null' AND parent.base='null' AND parent.dirty=0)`
		if child.kind == "study_job" {
			condition += " AND json_extract(doc,'$.kind')='grade'"
		}
		args := []any{child.kind, child.parent}
		for _, stmt := range []string{
			"INSERT INTO sync_archive(owner,kind,k,doc,created) SELECT owner,kind,k,doc,unixepoch() FROM sync_row WHERE " + condition,
			"DELETE FROM " + child.kind + " WHERE id IN (SELECT k FROM sync_row WHERE " + condition + ")",
			"UPDATE sync_row SET doc='null',base='null',dirty=0,conflict=0 WHERE " + condition,
		} {
			if _, err := tx.Exec(stmt, args...); err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *Store) Outbox() ([]Change, error) {
	var order []string
	for i, t := range tables {
		order = append(order, fmt.Sprintf("WHEN '%s' THEN %d", t.name, i))
	}
	// Delete children before parents, including across batch boundaries.
	rank := "CASE kind " + strings.Join(order, " ") + " END"
	rows, err := s.DB.Query("SELECT kind,k,doc,base,stamp,op,owner FROM sync_row WHERE dirty=1 AND conflict=0 ORDER BY CASE WHEN doc='null' THEN -(" + rank + ") ELSE " + rank + " END,rowid LIMIT 200")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var batch []Change
	size := 0
	for rows.Next() {
		var c Change
		var base string
		if err = rows.Scan(&c.Kind, &c.Key, &c.sent, &base, &c.Version, &c.Op, &c.Owner); err != nil {
			return nil, err
		}
		c.Patch = delta(parse(base), parse(c.sent))
		n := len(jsonText(c))
		if size > 0 && size+n > limit {
			break
		}
		batch = append(batch, c)
		size += n
	}
	return batch, rows.Err()
}
func (s *Store) Confirm(batch []Change, acks []Ack) error {
	if len(batch) != len(acks) {
		return errPatch
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for i, c := range batch {
		a := acks[i]
		if a.Op != c.Op {
			return errPatch
		}
		if a.Stale {
			continue
		}
		if _, err = tx.Exec("UPDATE sync_row SET base=?,stamp=?,dirty=(op<>?) WHERE kind=? AND k=?", c.sent, a.Version, c.Op, c.Kind, c.Key); err != nil {
			return err
		}
	}
	return tx.Commit()
}

type Conflict struct {
	Kind   string `json:"kind"`
	Key    string `json:"key"`
	Local  doc    `json:"local"`
	Remote doc    `json:"remote"`
	Op     string `json:"op"`
}

func (s *Store) Conflicts(uid int64) ([]Conflict, error) {
	rows, err := s.DB.Query("SELECT kind,k,doc,base,op FROM sync_row WHERE owner=? AND conflict=1", uid)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Conflict{}
	for rows.Next() {
		var c Conflict
		var a, b string
		if err = rows.Scan(&c.Kind, &c.Key, &a, &b, &c.Op); err != nil {
			return nil, err
		}
		c.Local = parse(a)
		c.Remote = parse(b)
		out = append(out, c)
	}
	return out, rows.Err()
}
func (s *Store) Resolve(uid int64, op, choice string) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var kind, key, local, remote string
	if err = tx.QueryRow("SELECT kind,k,doc,base FROM sync_row WHERE owner=? AND op=? AND conflict=1", uid, op).Scan(&kind, &key, &local, &remote); err != nil {
		return err
	}
	if choice != "local" && choice != "remote" && choice != "both" {
		return errPatch
	}
	if choice == "both" {
		if _, err = tx.Exec("INSERT INTO sync_archive(owner,kind,k,doc,created) VALUES(?,?,?,?,unixepoch())", uid, kind, key, local); err != nil {
			return err
		}
	}
	if choice != "local" {
		if _, err = tx.Exec("UPDATE sync_node SET applying=1"); err != nil {
			return err
		}
		if err = s.tables[kind].write(tx, key, parse(local), parse(remote)); err != nil {
			return err
		}
		if _, err = tx.Exec("UPDATE sync_node SET applying=0"); err != nil {
			return err
		}
		local = remote
	}
	if _, err = tx.Exec("UPDATE sync_row SET conflict=0,doc=?,dirty=?,op=lower(hex(randomblob(16))) WHERE op=?", local, choice == "local", op); err != nil {
		return err
	}
	return tx.Commit()
}

// The cloud identity wins when two offline devices create the same tag.
// Move local links and pending operations together, under deferred FK checks.
func alignTag(tx *sql.Tx, d doc) error {
	var id int64
	err := tx.QueryRow("SELECT id FROM tag WHERE user_id=? AND tag_type=? AND tag_name=? AND id<>?", d["user_id"], d["tag_type"], d["tag_name"], d["id"]).Scan(&id)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	to := int64(d["id"].(float64))
	if _, err = tx.Exec("PRAGMA defer_foreign_keys=ON"); err != nil {
		return err
	}
	if _, err = tx.Exec("UPDATE tag SET id=? WHERE id=?", to, id); err != nil {
		return err
	}
	if _, err = tx.Exec("UPDATE wrong_question_tag SET tag_id=? WHERE tag_id=?", to, id); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM sync_row WHERE kind='tag' AND k=?", id); err != nil {
		return err
	}
	_, err = tx.Exec(`UPDATE sync_row SET k=json_extract(doc,'$.question_id')||':'||?,doc=json_set(doc,'$.tag_id',?),op=lower(hex(randomblob(16))) WHERE kind='wrong_question_tag' AND json_extract(doc,'$.tag_id')=?`, to, to, id)
	return err
}
