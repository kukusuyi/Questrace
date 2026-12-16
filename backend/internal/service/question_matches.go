package service

import (
	"database/sql"
	"encoding/json"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
)

type questionMatch struct {
	names   []string
	reasons []string
	weight  int
}

// questionMatches is the knowledge recall mode. It only matches structured
// tags: knowledge point, method and problem type.
func questionMatches(db *sql.DB, base model.WrongQuestion) (map[int64]questionMatch, error) {
	return tagMatches(db, base, []string{"knowledge_point", "method", "problem_type"}, true)
}

// mistakeReasonMatches is only an optional narrowing filter for mistake-vector
// recall. It never adds candidates or contributes ranking weight.
func mistakeReasonMatches(db *sql.DB, base model.WrongQuestion) (map[int64]questionMatch, error) {
	return tagMatches(db, base, []string{"mistake_reason"}, false)
}

// Keep the tag category in the join: a method and a topic with the same
// spelling do not describe the same relationship.
func tagMatches(db *sql.DB, base model.WrongQuestion, categories []string, useLearning bool) (map[int64]questionMatch, error) {
	wanted := map[string][]string{}
	if !base.AnalysisStale {
		for _, category := range categories {
			switch category {
			case "knowledge_point":
				wanted[category] = base.Tags.KnowledgePoints
			case "method":
				wanted[category] = base.Tags.Method
			case "problem_type":
				wanted[category] = base.Tags.ProblemType
			case "mistake_reason":
				wanted["mistake_reason"] = base.Tags.MistakeReason
			}
		}
	}
	if useLearning && base.ID > 0 {
		var raw string
		err := db.QueryRow(`SELECT m.knowledge_points FROM question_learning m
			JOIN wrong_question q ON q.id=m.question_id WHERE q.id=? AND q.user_id=? AND q.is_deleted=0`, base.ID, base.UserID).Scan(&raw)
		if err != nil {
			return nil, err
		}
		var topics []string
		if err = json.Unmarshal([]byte(raw), &topics); err != nil {
			return nil, err
		}
		wanted["knowledge_point"] = append(topics, wanted["knowledge_point"]...)
	}
	spec, err := json.Marshal(wanted)
	if err != nil {
		return nil, err
	}
	query := `WITH wanted(kind,name) AS (
		SELECT g.key, trim(v.value) FROM json_each(?) g, json_each(g.value) v WHERE trim(v.value)<>''
	), pool AS (
		SELECT q.id,q.analysis_stale,m.knowledge_points
		FROM wrong_question q JOIN question_learning m ON m.question_id=q.id
		WHERE q.user_id=? AND q.is_deleted=0 AND q.classification_status='confirmed'
		AND q.subject_id=? AND q.id<>?`
	args := []any{string(spec), base.UserID, base.SubjectID, base.ID}
	if base.SubjectID == "cs408" && base.RecallScope != "subject" {
		query += " AND q.course_id=?"
		args = append(args, base.CourseID)
	}
	query += `)
	SELECT p.id,w.kind,w.name FROM pool p JOIN wrong_question_tag qt ON qt.question_id=p.id
	JOIN tag t ON t.id=qt.tag_id AND t.is_active=1
	JOIN wanted w ON t.tag_type=w.kind AND trim(t.tag_name)=w.name WHERE p.analysis_stale=0
	UNION
	SELECT p.id,w.kind,w.name FROM pool p, json_each(p.knowledge_points) k
	JOIN wanted w ON w.kind='knowledge_point' AND trim(k.value)=w.name
	ORDER BY 1,2,3`
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	matches := map[int64]questionMatch{}
	labels := map[string]string{"knowledge_point": "知识点", "method": "解题方法", "problem_type": "题型", "mistake_reason": "错因"}
	var lastID int64
	var lastKind string
	for rows.Next() {
		var id int64
		var group, name string
		if err = rows.Scan(&id, &group, &name); err != nil {
			return nil, err
		}
		m := matches[id]
		if id != lastID || group != lastKind {
			m.weight += 2
			m.reasons = append(m.reasons, "同"+labels[group]+" · "+name)
		} else {
			m.reasons[len(m.reasons)-1] += "、" + name
		}
		m.names = append(m.names, name)
		matches[id] = m
		lastID, lastKind = id, group
	}
	return matches, rows.Err()
}

func (m questionMatch) reason() string {
	if len(m.reasons) > 0 {
		return strings.Join(m.reasons, "\n")
	}
	return "知识点、方法、题型相近"
}
