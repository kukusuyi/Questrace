package service

import (
	"database/sql"
	"encoding/json"
	"math"
	"sort"
	"strings"
	"time"
)

func (s StudyService) StoreGrade(uid int64, a StudyAttempt, q StudyQuestion, answer StudyAnswer, g StudyGrade) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = storeGradeTx(tx, uid, a, q, answer, g); err != nil {
		return err
	}
	return tx.Commit()
}

func validateStudyGrade(q StudyQuestion, g StudyGrade) error {
	if g.Verdict != "correct" && g.Verdict != "partial" && g.Verdict != "incorrect" && g.Verdict != "pending" {
		return studyError(400, "批改结果无效")
	}
	if g.Score < 0 || g.Score > q.Score || math.IsNaN(g.Score) || math.IsInf(g.Score, 0) {
		return studyError(400, "得分超出范围")
	}
	if g.Verdict == "correct" && g.Score != q.Score || g.Verdict == "incorrect" && g.Score != 0 || g.Verdict == "partial" && (g.Score <= 0 || g.Score >= q.Score) {
		return studyError(400, "判定与得分不一致")
	}
	for _, r := range g.Reasons {
		valid := false
		for _, allowed := range StudyReasons {
			if r == allowed {
				valid = true
				break
			}
		}
		if !valid {
			return studyError(400, "错因类别无效")
		}
	}
	return nil
}

func storeGradeTx(tx *sql.Tx, uid int64, a StudyAttempt, q StudyQuestion, answer StudyAnswer, g StudyGrade) error {
	if err := validateStudyGrade(q, g); err != nil {
		return err
	}
	if g.Verdict == "pending" {
		g.Score = 0
	}
	var err error
	var owner int64
	if err = tx.QueryRow(`SELECT user_id FROM study_attempt WHERE id=?`, a.ID).Scan(&owner); err != nil {
		return err
	}
	if owner != uid {
		return studyError(404, "作答不存在")
	}
	if a.checkGradeVersion {
		var activeID int64
		var raw string
		err = tx.QueryRow(`SELECT coalesce((SELECT id FROM study_grade WHERE attempt_id=a.id AND question_id=? AND active=1),0),
			coalesce(json_extract(a.answers_json, ?),'{}') FROM study_attempt a WHERE a.id=?`, q.ID, `$."`+studyKey(q.ID)+`"`, a.ID).Scan(&activeID, &raw)
		if err != nil {
			return err
		}
		var current StudyAnswer
		if err = json.Unmarshal([]byte(raw), &current); err != nil {
			return err
		}
		if activeID != a.gradeVersion || studyJSON(current) != studyJSON(answer) {
			return nil
		}
	}
	_, err = tx.Exec(`INSERT OR IGNORE INTO study_review_baseline(question_id,mastery,streak,due_at,last_reviewed_at,legacy_record_id) SELECT q.id,q.mastery_status,p.streak,p.due_at,p.last_reviewed_at,coalesce((SELECT max(id) FROM review_record WHERE question_id=q.id),0) FROM wrong_question q JOIN review_plan p ON p.question_id=q.id WHERE q.id=? AND q.user_id=?`, q.ID, uid)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`UPDATE study_grade SET active=0 WHERE attempt_id=? AND question_id=? AND active=1`, a.ID, q.ID)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`INSERT INTO study_grade(id,attempt_id,question_id,answer_version,verdict,score,max_score,reasons_json,feedback,recognized_text,evidence,source,created_at)VALUES((SELECT (coalesce((SELECT max(id) FROM study_grade),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?,?,?,?,?,?,?,?,?)`, a.ID, q.ID, studyJSON(answer), g.Verdict, g.Score, q.Score, studyJSON(g.Reasons), g.Feedback, g.Text, g.Evidence, g.Source, studyNow())
	if err != nil {
		return err
	}
	return rebuildStudyReview(tx, uid, q.ID)
}

// Rebuild from the latest judgment for every attempt. Corrections replace history's
// effect rather than adding a second failure/success, and legacy self-reviews stay separate.
// RebuildSyncedReview folds concurrently appended events once, on the upstream.
func RebuildSyncedReview(tx *sql.Tx, uid, qid int64) error {
	return rebuildStudyReview(tx, uid, qid)
}

func rebuildStudyReview(tx *sql.Tx, uid, qid int64) error {
	var mastery string
	var streak int
	var due, last, watermark int64
	err := tx.QueryRow(`SELECT mastery,streak,due_at,last_reviewed_at,legacy_record_id FROM study_review_baseline WHERE question_id=?`, qid).Scan(&mastery, &streak, &due, &last, &watermark)
	if err != nil {
		return err
	}
	type event struct {
		at, id int64
		result string
	}
	events := []event{}
	rows, err := tx.Query(`SELECT a.id,coalesce(a.submitted_at,a.created_at),g.verdict,g.answer_version FROM study_grade g JOIN study_attempt a ON a.id=g.attempt_id WHERE g.question_id=? AND a.user_id=? AND g.active=1 AND g.verdict<>'pending' ORDER BY a.id`, qid, uid)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id, at int64
		var verdict, raw string
		if err = rows.Scan(&id, &at, &verdict, &raw); err != nil {
			rows.Close()
			return err
		}
		var answer StudyAnswer
		json.Unmarshal([]byte(raw), &answer)
		if answer.SubmittedAt > 0 {
			at = answer.SubmittedAt
		}
		result := "forgot"
		if verdict == "partial" {
			result = "partial"
		}
		if verdict == "correct" {
			result = "correct"
			if answer.Hinted || answer.Confidence == "guess" || answer.Confidence == "unsure" {
				result = "partial"
			}
		}
		events = append(events, event{at, id, result})
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	rows, err = tx.Query(`SELECT id,cast(strftime('%s',reviewed_at) as integer),review_result FROM review_record WHERE question_id=? AND user_id=? AND id>?`, qid, uid, watermark)
	if err != nil {
		return err
	}
	for rows.Next() {
		var e event
		if err = rows.Scan(&e.id, &e.at, &e.result); err != nil {
			rows.Close()
			return err
		}
		events = append(events, e)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	sort.SliceStable(events, func(i, j int) bool {
		if events[i].at == events[j].at {
			return events[i].id < events[j].id
		}
		return events[i].at < events[j].at
	})
	for _, e := range events {
		mastery, streak, due = Advance(e.result, mastery, streak, due, last, e.at)
		last = e.at
	}
	if _, err = tx.Exec(`UPDATE review_plan SET streak=?,due_at=?,last_reviewed_at=? WHERE question_id=?`, streak, due, last, qid); err != nil {
		return err
	}
	_, err = tx.Exec(`UPDATE wrong_question SET mastery_status=? WHERE id=? AND user_id=?`, mastery, qid, uid)
	return err
}
func (s StudyService) CorrectGrade(uid, id, qid int64, g StudyGrade) error {
	a, err := s.Attempt(uid, id)
	if err != nil {
		return err
	}
	answer, ok := a.Answers[studyKey(qid)]
	if !ok || !answer.Submitted {
		return studyError(400, "该题尚未提交")
	}
	for _, q := range a.Paper.Items {
		if q.ID == qid {
			g.Source = "manual"
			return s.StoreGrade(uid, a, q, answer, g)
		}
	}
	return studyError(404, "题目不存在")
}
func (s StudyService) QuestionHistory(uid, qid int64) ([]map[string]any, error) {
	if _, err := s.Question(uid, qid); err != nil {
		return nil, err
	}
	rows, err := s.DB.Query(`SELECT a.id,a.paper_id,a.answers_json,a.created_at,g.verdict,g.score,g.max_score,g.feedback,g.reasons_json FROM study_attempt a JOIN study_grade g ON g.attempt_id=a.id WHERE a.user_id=? AND g.question_id=? AND g.active=1 ORDER BY a.id DESC`, uid, qid)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id, pid, created int64
		var raw, verdict, feedback, reasons string
		var score, max float64
		if err = rows.Scan(&id, &pid, &raw, &created, &verdict, &score, &max, &feedback, &reasons); err != nil {
			return nil, err
		}
		var answers map[string]StudyAnswer
		json.Unmarshal([]byte(raw), &answers)
		var rs []string
		json.Unmarshal([]byte(reasons), &rs)
		out = append(out, map[string]any{"attempt_id": id, "paper_id": pid, "answer": answers[studyKey(qid)], "created_at": created, "verdict": verdict, "score": score, "max_score": max, "feedback": feedback, "reasons": rs})
	}
	return out, rows.Err()
}

type StudyStat struct {
	Name      string  `json:"name"`
	SubjectID string  `json:"subject_id"`
	Chapter   string  `json:"chapter"`
	Attempts  int     `json:"attempts"`
	Incorrect int     `json:"incorrect"`
	Partial   int     `json:"partial"`
	Correct   int     `json:"correct"`
	ErrorRate float64 `json:"error_rate"`
}

func (s StudyService) Report(uid int64) (map[string]any, error) {
	rows, err := s.DB.Query(`SELECT p.items_json,g.question_id,g.verdict,g.reasons_json,g.created_at FROM study_grade g JOIN study_attempt a ON a.id=g.attempt_id JOIN study_paper p ON p.id=a.paper_id WHERE a.user_id=? AND g.active=1`, uid)
	if err != nil {
		return nil, err
	}
	groups := map[string]map[string]*StudyStat{"subjects": {}, "chapters": {}, "knowledge": {}, "trend": {}}
	reasonCounts := map[string]int{}
	total, pending, incorrect, partial, correct := 0, 0, 0, 0, 0
	for rows.Next() {
		var raw, verdict, reasons string
		var qid, at int64
		if err = rows.Scan(&raw, &qid, &verdict, &reasons, &at); err != nil {
			rows.Close()
			return nil, err
		}
		if verdict == "pending" {
			pending++
			continue
		}
		total++
		switch verdict {
		case "incorrect":
			incorrect++
		case "partial":
			partial++
		case "correct":
			correct++
		}
		var items []StudyQuestion
		json.Unmarshal([]byte(raw), &items)
		var q StudyQuestion
		for _, item := range items {
			if item.ID == qid {
				q = item
				break
			}
		}
		var rs []string
		json.Unmarshal([]byte(reasons), &rs)
		if verdict != "correct" {
			for _, r := range rs {
				reasonCounts[r]++
			}
		}
		keys := map[string][]string{"subjects": {q.Subject}, "chapters": {q.Chapter}, "knowledge": q.Knowledge, "trend": {studyDate(at)}}
		for group, names := range keys {
			for _, name := range names {
				if strings.TrimSpace(name) == "" {
					continue
				}
				key := q.SubjectID + "/" + q.Chapter + "/" + name
				if group == "subjects" {
					key = q.SubjectID
				}
				if group == "trend" {
					key = name
				}
				st := groups[group][key]
				if st == nil {
					st = &StudyStat{Name: name, SubjectID: q.SubjectID, Chapter: q.Chapter}
					groups[group][key] = st
				}
				st.Attempts++
				switch verdict {
				case "incorrect":
					st.Incorrect++
				case "partial":
					st.Partial++
				case "correct":
					st.Correct++
				}
				st.ErrorRate = float64(st.Incorrect+st.Partial) / float64(st.Attempts)
			}
		}
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	result := map[string]any{"attempts": total, "pending": pending, "incorrect": incorrect, "partial": partial, "correct": correct, "reasons": reasonCounts}
	for group, entries := range groups {
		list := []StudyStat{}
		for _, item := range entries {
			list = append(list, *item)
		}
		sort.Slice(list, func(i, j int) bool {
			if group == "trend" {
				return list[i].Name < list[j].Name
			}
			if list[i].ErrorRate == list[j].ErrorRate {
				return list[i].Attempts > list[j].Attempts
			}
			return list[i].ErrorRate > list[j].ErrorRate
		})
		result[group] = list
	}
	var due int
	s.DB.QueryRow(`SELECT count(*) FROM review_plan p JOIN wrong_question q ON q.id=p.question_id WHERE q.user_id=? AND q.is_deleted=0 AND p.due_at<=?`, uid, studyNow()).Scan(&due)
	var questionCount int
	if err = s.DB.QueryRow(`SELECT count(*) FROM wrong_question WHERE user_id=? AND is_deleted=0`, uid).Scan(&questionCount); err != nil {
		return nil, err
	}
	result["question_count"] = questionCount
	result["due"] = due
	return result, nil
}

func studyDate(at int64) string {
	return time.Unix(at, 0).UTC().Add(8 * time.Hour).Format("2006-01-02")
}
