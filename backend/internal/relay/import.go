package relay

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/config"
)

// The source and target have unrelated ID spaces. Keep this mapping only
// on this replica, in the same transaction as the new outbox entries.
type importIndex struct {
	IDs      map[string]map[int64]int64
	Subjects map[string]string
	URLs     map[string]string
	Last     map[string]int64
}

type ImportSource struct {
	DB               *sql.DB
	Root, Instance   string
	UserID, TargetID int64
}

type ImportSummary struct {
	Questions int `json:"questions"`
	Other     int `json:"other"`
	Skipped   int `json:"skipped"`
}

func (s ImportSource) key() string {
	return fmt.Sprintf("import/%s/%d/%d", s.Instance, s.UserID, s.TargetID)
}

type queryRower interface{ QueryRow(string, ...any) *sql.Row }

func (s ImportSource) index(target queryRower) (*importIndex, error) {
	var instance string
	if err := s.DB.QueryRow("SELECT instance FROM sync_node WHERE slot=-1 AND EXISTS(SELECT 1 FROM user WHERE id=? AND role='admin')", s.UserID).Scan(&instance); err != nil || instance != s.Instance {
		return nil, errors.New("本地数据集已更换")
	}
	index := &importIndex{map[string]map[int64]int64{}, map[string]string{}, map[string]string{}, map[string]int64{}}
	var raw string
	err := target.QueryRow("SELECT v FROM sync_meta WHERE k=?", s.key()).Scan(&raw)
	if err == sql.ErrNoRows {
		return index, nil
	}
	if err != nil {
		return nil, err
	}
	return index, json.Unmarshal([]byte(raw), index)
}

// Only offer new learning data. Credentials, settings, jobs, orphan file
// uploads and soft-deleted questions do not themselves trigger a prompt.
func (s ImportSource) Preview(target *sql.DB) (ImportSummary, error) {
	var result ImportSummary
	idx, err := s.index(target)
	if err != nil {
		return result, err
	}
	for _, name := range []string{"wrong_question", "study_document", "study_paper", "study_attempt", "review_record", "custom_subject", "tag"} {
		cond := ""
		switch name {
		case "wrong_question":
			cond = " AND is_deleted=0"
		case "tag":
			cond = " AND is_active=1"
		case "review_record":
			cond = " AND question_id IN (SELECT id FROM wrong_question WHERE is_deleted=0)"
		}
		var n int
		if err = s.DB.QueryRow("SELECT count(*) FROM "+name+" WHERE user_id=? AND rowid>?"+cond, s.UserID, idx.Last[name]).Scan(&n); err != nil {
			return result, err
		}
		if name == "wrong_question" {
			result.Questions = n
		} else {
			result.Other += n
		}
	}
	return result, nil
}

type importer struct {
	*importIndex
	source       ImportSource
	tx           *sql.Tx
	files        *Files
	created      []string
	summary      ImportSummary
	oldQuestions int64
	referenced   map[int64]bool
}

func (s *Store) Import(ctx context.Context, src ImportSource, files *Files) (ImportSummary, error) {
	var empty ImportSummary
	if s.Slot <= 0 || s.Instance == src.Instance || src.TargetID <= 0 {
		return empty, errPatch
	}
	refs, err := referencedImportFiles(ctx, src)
	if err != nil {
		return empty, err
	}
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return empty, err
	}
	defer tx.Rollback()
	idx, err := src.index(tx)
	if err != nil {
		return empty, err
	}
	// Previously copied questions may since have been deleted locally.
	if len(idx.IDs["wrong_question"]) > 0 {
		rows, err := src.DB.QueryContext(ctx, "SELECT id FROM wrong_question WHERE user_id=? AND is_deleted=1", src.UserID)
		if err != nil {
			return empty, err
		}
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				rows.Close()
				return empty, err
			}
			delete(idx.IDs["wrong_question"], id)
		}
		if err = rows.Err(); err != nil {
			rows.Close()
			return empty, err
		}
		rows.Close()
	}
	m := &importer{referenced: refs, importIndex: idx, source: src, tx: tx, files: files, oldQuestions: idx.Last["wrong_question"]}
	defer func() {
		for _, file := range m.created {
			os.Remove(file)
		}
	}()
	// Documents precede question regions. SQLite creates learning rows and
	// review plans on insert. The cloud establishes its own review baseline.
	for _, name := range []string{"custom_subject", "file_record", "study_document", "tag", "wrong_question", "question_learning", "wrong_question_tag", "ocr_record", "ai_analysis_record", "review_session", "review_session_item", "review_record", "study_paper", "study_attempt", "study_conflict", "study_grade", "review_plan"} {
		if err = m.copyTable(ctx, s.tables[name], s.Slot); err != nil {
			return empty, fmt.Errorf("%s: %w", name, err)
		}
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO sync_meta VALUES(?,?)", src.key(), jsonText(idx)); err != nil {
		return empty, err
	}
	if err = tx.Commit(); err != nil {
		return empty, err
	}
	m.created = nil
	return m.summary, nil
}

func (m *importer) copyTable(ctx context.Context, t Table, slot int) error {
	_, owner, expr := t.expr("a")
	cond := ""
	switch t.name {
	case "wrong_question":
		cond = " AND a.is_deleted=0"
	case "tag":
		cond = " AND a.is_active=1"
	case "file_record":
		// A previously unreferenced upload may now be used by a new question.
		m.Last[t.name] = 0
	case "question_learning", "wrong_question_tag", "review_plan":
		cond = fmt.Sprintf(" AND a.question_id>%d", m.oldQuestions)
	}
	rows, err := m.source.DB.QueryContext(ctx, "SELECT a.rowid,"+expr+" FROM "+t.name+" a WHERE "+owner+"=? AND a.rowid>?"+cond+" ORDER BY a.rowid", m.source.UserID, m.Last[t.name])
	if err != nil {
		return err
	}
	defer rows.Close()
	var next int64
	if t.pk == "id" && t.name != "custom_subject" {
		if err = m.tx.QueryRow("SELECT coalesce(max(id),0)/4096 FROM " + t.name).Scan(&next); err != nil {
			return err
		}
		if m.IDs[t.name] == nil {
			m.IDs[t.name] = map[int64]int64{}
		}
	}
	for rows.Next() {
		var old int64
		var raw string
		if err = rows.Scan(&old, &raw); err != nil {
			return err
		}
		m.Last[t.name] = old
		if t.name == "file_record" && (!m.referenced[old] || m.IDs[t.name][old] != 0) {
			continue
		}
		row := parse(raw)
		if row == nil {
			return errPatch
		}
		if _, ok := row["user_id"]; ok {
			row["user_id"] = m.source.TargetID
		}
		if t.name == "custom_subject" {
			if err = m.subject(t, row); err != nil {
				return err
			}
			continue
		}
		if t.name == "tag" {
			var existing int64
			err = m.tx.QueryRow("SELECT id FROM tag WHERE user_id=? AND tag_type=? AND tag_name=?", m.source.TargetID, row["tag_type"], row["tag_name"]).Scan(&existing)
			if err == nil {
				m.IDs[t.name][old] = existing
				continue
			}
			if err != sql.ErrNoRows {
				return err
			}
		}
		if err = m.translate(t.name, row); err != nil {
			if errors.Is(err, errMissingPaperQuestion) || errors.Is(err, errSkippedParent) {
				if t.name == "study_paper" {
					m.summary.Skipped++
				}
				continue
			}
			return err
		}
		if t.pk == "id" {
			next++
			id := next*4096 + int64(slot)
			if id > 1<<53-1 {
				return errPatch
			}
			m.IDs[t.name][old] = id
			row["id"] = id
		}
		pk := keys(t.pk)
		for i, field := range pk {
			pk[i] = fmt.Sprint(row[field])
		}
		if err = t.write(m.tx, strings.Join(pk, ":"), nil, row); err != nil {
			return err
		}
		if t.name == "wrong_question" {
			m.summary.Questions++
		} else {
			m.summary.Other++
		}
	}
	return rows.Err()
}

func (m *importer) subject(t Table, row doc) error {
	name := row["normalized_name"].(string)
	var id string
	err := m.tx.QueryRow("SELECT id FROM custom_subject WHERE user_id=? AND normalized_name=?", m.source.TargetID, name).Scan(&id)
	if err == sql.ErrNoRows {
		sum := sha256.Sum256([]byte(fmt.Sprintf("%d:%s", m.source.TargetID, name)))
		id = fmt.Sprintf("custom_%x", sum[:16])
	} else if err != nil {
		return err
	}
	m.Subjects[row["id"].(string)] = id
	if err == nil {
		return nil
	}
	row["id"] = id
	return t.write(m.tx, id, nil, row)
}

var errSkippedParent = errors.New("关联记录已删除")

func (m *importer) translate(kind string, row doc) error {
	for field, table := range map[string]string{"source_image_id": "file_record", "image_id": "file_record", "original_file_id": "file_record", "question_id": "wrong_question", "session_id": "review_session", "tag_id": "tag", "paper_id": "study_paper", "attempt_id": "study_attempt"} {
		if row[field] == nil {
			continue
		}
		from, ok := row[field].(float64)
		if !ok {
			return errPatch
		}
		to := m.IDs[table][int64(from)]
		if to == 0 {
			if table == "file_record" && kind != "ocr_record" {
				return fmt.Errorf("缺少附件 %d", int64(from))
			}
			return errSkippedParent
		}
		row[field] = to
	}
	if kind == "ocr_record" && row["image_id"] == nil || kind == "ai_analysis_record" && row["question_id"] == nil {
		return errSkippedParent
	}
	if kind == "file_record" {
		return m.copyFile(row)
	}
	if id, ok := row["subject_id"].(string); ok && strings.HasPrefix(id, "custom_") {
		if m.Subjects[id] == "" {
			return errPatch
		}
		row["subject_id"] = m.Subjects[id]
	}
	for _, field := range []string{"image_url", "source_image_url"} {
		if old, ok := row[field].(string); ok && old != "" {
			if m.URLs[old] == "" {
				return errors.New("图片地址无效")
			}
			row[field] = m.URLs[old]
		}
	}
	for _, field := range []string{"client_id", "submission_id"} {
		if row[field] != nil {
			row[field] = config.RandomSecret()
		}
	}
	return remapImportedJSON(kind, row, m.IDs, m.Subjects, m.URLs)
}

func (m *importer) copyFile(row doc) error {
	key, ok := row["object_key"].(string)
	if !ok || !validKey(key) {
		return errPatch
	}
	src, err := os.OpenInRoot(m.source.Root, key)
	if err != nil {
		return err
	}
	defer src.Close()
	info, err := src.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > 96*Chunk {
		return errors.New("附件无效")
	}
	if size, ok := row["file_size"].(float64); ok && int64(size) != info.Size() {
		return errors.New("附件不完整")
	}
	key = "wrong-question/" + config.RandomSecret() + filepath.Ext(key)
	path := filepath.Join(m.files.Root, key)
	if err = os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	out, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	m.created = append(m.created, path)
	n, err := io.Copy(out, src)
	if err == nil {
		err = out.Sync()
	}
	if closeErr := out.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	if n != info.Size() {
		return io.ErrUnexpectedEOF
	}
	url := "/api/v1/files/content/" + key
	m.URLs[row["file_url"].(string)] = url
	row["object_key"], row["file_url"], row["file_size"] = key, url, n
	return nil
}
