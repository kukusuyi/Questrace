package service

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
	"github.com/kukusuyi/Questrace/backend/internal/pkg/searchtext"
	"math"
	"strconv"
	"strings"
)

const studyQuestionSelect = `SELECT q.id,q.revision,q.subject_id,q.subject,q.course_id,coalesce(q.chapter,''),q.question_core,coalesce(q.standard_solution,''),m.question_type,m.options_json,m.reference_answer,m.answer_source,m.answer_confirmed,m.max_score,coalesce(q.difficulty_level,3),m.collection_name,m.source_name,m.source_regions,CASE WHEN m.knowledge_points IN ('[]','null') AND q.analysis_stale=0 THEN (SELECT json_group_array(t.tag_name) FROM wrong_question_tag qt JOIN tag t ON t.id=qt.tag_id WHERE qt.question_id=q.id AND t.tag_type='knowledge_point' AND t.is_active=1) ELSE m.knowledge_points END,q.source_image_id,coalesce(q.source_image_url,''),q.mastery_status,m.legacy_wrong,cast(strftime('%s',q.created_at) as integer) FROM wrong_question q JOIN question_learning m ON m.question_id=q.id `

func scanStudyQuestion(row interface{ Scan(...any) error }) (StudyQuestion, error) {
	var q StudyQuestion
	var options, regions, knowledge string
	err := row.Scan(&q.ID, &q.Revision, &q.SubjectID, &q.Subject, &q.CourseID, &q.Chapter, &q.Core, &q.Solution, &q.Type, &options, &q.Reference, &q.AnswerSource, &q.Confirmed, &q.Score, &q.Difficulty, &q.Collection, &q.Source, &regions, &knowledge, &q.ImageID, &q.ImageURL, &q.Mastery, &q.LegacyWrong, &q.CreatedAt)
	if err != nil {
		return q, err
	}
	json.Unmarshal([]byte(options), &q.Options)
	json.Unmarshal([]byte(regions), &q.Regions)
	json.Unmarshal([]byte(knowledge), &q.Knowledge)
	if q.Options == nil {
		q.Options = []string{}
	}
	if q.Regions == nil {
		q.Regions = []StudyRegion{}
	}
	if q.Knowledge == nil {
		q.Knowledge = []string{}
	}
	return q, nil
}
func (s StudyService) Question(uid, id int64) (StudyQuestion, error) {
	q, err := scanStudyQuestion(s.DB.QueryRow(studyQuestionSelect+`WHERE q.user_id=? AND q.id=? AND q.is_deleted=0`, uid, id))
	if err == sql.ErrNoRows {
		return q, studyError(404, "题目不存在")
	}
	return q, err
}
func studyQuestionFilter(uid int64, filters map[string]string) (string, []any) {
	where := `WHERE q.user_id=? AND q.is_deleted=0`
	args := []any{uid}
	for key, col := range map[string]string{"subject_id": "q.subject_id", "course_id": "q.course_id", "chapter": "q.chapter", "question_type": "m.question_type", "collection_name": "m.collection_name", "difficulty_level": "q.difficulty_level"} {
		if v := filters[key]; v != "" {
			where += " AND " + col + "=?"
			args = append(args, v)
		}
	}
	if v := strings.TrimSpace(filters["keyword"]); v != "" {
		where += ` AND (q.question_core LIKE ? OR m.source_name LIKE ? OR m.knowledge_points LIKE ?`
		pattern := "%" + v + "%"
		args = append(args, pattern, pattern, pattern)
		if normalized := searchtext.NormalizeFormula(v); normalized != "" {
			where += ` OR instr(formula_normalize(q.question_core), ?) > 0`
			args = append(args, normalized)
		}
		where += ")"
	}
	if filters["wrong_only"] == "true" {
		where += ` AND (m.legacy_wrong=1 OR EXISTS(SELECT 1 FROM study_grade g JOIN study_attempt a ON a.id=g.attempt_id WHERE g.question_id=q.id AND a.user_id=q.user_id AND g.active=1 AND g.verdict IN ('incorrect','partial')))`
	}
	return where, args
}

func (s StudyService) Questions(uid int64, filters map[string]string) ([]StudyQuestion, error) {
	where, args := studyQuestionFilter(uid, filters)
	limit := 100
	if v, e := strconv.Atoi(filters["limit"]); e == nil && v > 0 && v <= 1000 {
		limit = v
	}
	offset, _ := strconv.Atoi(filters["offset"])
	if offset < 0 {
		offset = 0
	}
	return s.queryQuestions(studyQuestionSelect+where+` ORDER BY q.id DESC LIMIT ? OFFSET ?`, append(args, limit, offset)...)
}

func (s StudyService) queryQuestions(query string, args ...any) ([]StudyQuestion, error) {
	rows, err := s.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []StudyQuestion{}
	for rows.Next() {
		q, e := scanStudyQuestion(rows)
		if e != nil {
			return nil, e
		}
		out = append(out, q)
	}
	return out, rows.Err()
}
func (s StudyService) validateQuestion(ctx context.Context, uid int64, q *StudyQuestion) error {
	q.Core = strings.TrimSpace(q.Core)
	if q.Core == "" || len(q.Core) > 200000 {
		return studyError(400, "请填写题干（不超过 20 万字节）")
	}
	if q.Type == "" {
		q.Type = "solution"
	}
	if q.Type != "single" && q.Type != "multiple" && q.Type != "fill" && q.Type != "solution" {
		return studyError(400, "题型无效")
	}
	if q.AnswerSource == "" {
		q.AnswerSource = "manual"
	}
	if q.AnswerSource != "manual" && q.AnswerSource != "imported" && q.AnswerSource != "ai" {
		return studyError(400, "答案来源无效")
	}
	if q.Score == 0 {
		q.Score = 10
	}
	if q.Score <= 0 || q.Score > 1000 || math.IsNaN(q.Score) || math.IsInf(q.Score, 0) {
		return studyError(400, "分值应大于 0 且不超过 1000")
	}
	if q.Difficulty == 0 {
		q.Difficulty = 3
	}
	if q.Difficulty < 1 || q.Difficulty > 5 {
		return studyError(400, "难度应为 1–5")
	}
	if q.Confirmed && strings.TrimSpace(q.Reference) == "" {
		return studyError(400, "请先填写参考答案")
	}
	if err := validateStructure(model.QuestionStructure{Type: q.Type, Options: q.Options, Regions: q.Regions}); err != nil {
		return err
	}
	subjects := SubjectService{DB: s.DB}
	catalog, err := subjects.List(SetUserID(ctx, uid))
	if err != nil {
		return err
	}
	found := false
	for _, subject := range catalog {
		if subject.ID == q.SubjectID {
			q.Subject = subject.Name
			if q.CourseID != "" {
				valid := false
				for _, course := range subject.Courses {
					if course.ID == q.CourseID {
						valid = true
					}
				}
				if !valid {
					return studyError(400, "课程不属于当前学科")
				}
			}
			found = true
			break
		}
	}
	if !found {
		return studyError(400, "请选择已有学科或先创建学科")
	}
	for _, r := range q.Regions {
		if err = s.ownedFile(uid, r.FileID, true); err != nil {
			return err
		}
		if r.DocumentID > 0 {
			var n int
			if err = s.DB.QueryRow(`SELECT count(*) FROM study_document WHERE id=? AND user_id=?`, r.DocumentID, uid).Scan(&n); err != nil {
				return err
			}
			if n == 0 {
				return studyError(404, "资料不存在")
			}
		}
	}
	if q.ImageID != nil {
		if err = s.ownedFile(uid, *q.ImageID, true); err != nil {
			return err
		}
		s.DB.QueryRow(`SELECT file_url FROM file_record WHERE id=? AND user_id=?`, *q.ImageID, uid).Scan(&q.ImageURL)
	} else {
		q.ImageURL = ""
	}
	return nil
}
func (s StudyService) SaveQuestion(ctx context.Context, uid int64, q StudyQuestion) (StudyQuestion, error) {
	if err := s.validateQuestion(ctx, uid, &q); err != nil {
		return q, err
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return q, err
	}
	defer tx.Rollback()
	if q.ID == 0 {
		res, e := tx.Exec(`INSERT INTO wrong_question(id,user_id,subject,subject_id,course_id,chapter,classification_status,question_core,standard_solution,semantic_summary,difficulty_level,source_image_id,source_image_url)VALUES((SELECT (coalesce((SELECT max(id) FROM wrong_question),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?,?,'confirmed',?,?,'',?,?,?)`, uid, q.Subject, q.SubjectID, q.CourseID, q.Chapter, q.Core, q.Solution, q.Difficulty, q.ImageID, q.ImageURL)
		if e != nil {
			return q, e
		}
		q.ID, err = res.LastInsertId()
		if err != nil {
			return q, err
		}
		_, err = tx.Exec(`UPDATE question_learning SET legacy_wrong=0 WHERE question_id=?`, q.ID)
		if err == nil {
			_, err = tx.Exec(`UPDATE review_plan SET due_at=253402300799 WHERE question_id=?`, q.ID)
		}
	} else {
		res, e := tx.Exec(`UPDATE wrong_question SET subject=?,subject_id=?,course_id=?,chapter=?,classification_status='confirmed',question_core=?,standard_solution=?,difficulty_level=?,source_image_id=?,source_image_url=?,updated_at=CURRENT_TIMESTAMP WHERE id=? AND user_id=? AND revision=? AND is_deleted=0`, q.Subject, q.SubjectID, q.CourseID, q.Chapter, q.Core, q.Solution, q.Difficulty, q.ImageID, q.ImageURL, q.ID, uid, q.Revision)
		if e != nil {
			return q, e
		}
		n, _ := res.RowsAffected()
		if n == 0 {
			return q, studyError(409, "题目已更新，请重新加载后编辑")
		}
	}
	if err != nil {
		return q, err
	}
	_, err = tx.Exec(`UPDATE question_learning SET question_type=?,options_json=?,reference_answer=?,answer_source=?,answer_confirmed=?,max_score=?,collection_name=?,source_name=?,source_regions=?,knowledge_points=? WHERE question_id=?`, q.Type, studyJSON(q.Options), q.Reference, q.AnswerSource, q.Confirmed, q.Score, q.Collection, q.Source, studyJSON(q.Regions), studyJSON(q.Knowledge), q.ID)
	if err != nil {
		return q, err
	}
	if err = tx.Commit(); err != nil {
		return q, err
	}
	return s.Question(uid, q.ID)
}

type StudySolutionConfirmation struct {
	Revision  int64  `json:"revision"`
	Reference string `json:"reference_answer"`
	Solution  string `json:"standard_solution"`
}

// ConfirmSolution only fills missing content after review. Updating a whole
// StudyQuestion here would also reclassify legacy questions and rewrite tags.
func (s StudyService) ConfirmSolution(uid, id int64, in StudySolutionConfirmation) (StudyQuestion, error) {
	in.Reference = strings.TrimSpace(in.Reference)
	in.Solution = strings.TrimSpace(in.Solution)
	if in.Reference == "" || in.Solution == "" || len(in.Reference) > 200000 || len(in.Solution) > 200000 {
		return StudyQuestion{}, studyError(400, "请核对参考答案和解析，内容不能为空或过长")
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return StudyQuestion{}, err
	}
	defer tx.Rollback()
	q, err := scanStudyQuestion(tx.QueryRow(studyQuestionSelect+`WHERE q.user_id=? AND q.id=? AND q.is_deleted=0`, uid, id))
	if err == sql.ErrNoRows {
		return StudyQuestion{}, studyError(404, "题目不存在")
	}
	if err != nil {
		return StudyQuestion{}, err
	}
	if q.Revision != in.Revision || strings.TrimSpace(q.Solution) != "" {
		return StudyQuestion{}, studyError(409, "题目已有解析或已更新，请刷新后核对")
	}
	if reference := strings.TrimSpace(q.Reference); reference != "" {
		if reference != in.Reference {
			return StudyQuestion{}, studyError(409, "参考答案已改变，请刷新后核对")
		}
	} else {
		if q.Type == "single" || q.Type == "multiple" {
			choices, ok := normalizeStudyChoices(in.Reference, len(q.Options))
			if !ok || (q.Type == "single" && len(choices) != 1) {
				return StudyQuestion{}, studyError(400, "请用题目中的选项字母填写参考答案")
			}
		}
		q.Reference, q.AnswerSource = in.Reference, "ai"
	}
	if _, err = tx.Exec(`UPDATE wrong_question SET standard_solution=?,updated_at=CURRENT_TIMESTAMP WHERE id=? AND user_id=?`, in.Solution, id, uid); err != nil {
		return StudyQuestion{}, err
	}
	if _, err = tx.Exec(`UPDATE question_learning SET reference_answer=?,answer_source=?,answer_confirmed=1 WHERE question_id=?`, q.Reference, q.AnswerSource, id); err != nil {
		return StudyQuestion{}, err
	}
	if err = tx.Commit(); err != nil {
		return StudyQuestion{}, err
	}
	return s.Question(uid, id)
}

// ConfirmAnswer 标记参考答案已核对，可用于评分。
func (s StudyService) ConfirmAnswer(uid, id int64) (StudyQuestion, error) {
	if _, err := s.Question(uid, id); err != nil {
		return StudyQuestion{}, err
	}
	if _, err := s.DB.Exec(`UPDATE question_learning SET answer_confirmed=1 WHERE question_id=?`, id); err != nil {
		return StudyQuestion{}, err
	}
	return s.Question(uid, id)
}

// DeleteQuestions 软删除本人题库中的题目，返回实际删除数量。
func (s StudyService) DeleteQuestions(uid int64, ids []int64) (map[string]any, error) {
	if len(ids) == 0 {
		return nil, studyError(400, "请选择要删除的题目")
	}
	if len(ids) > 100 {
		return nil, studyError(400, "一次最多删除 100 道题")
	}
	deleted := 0
	for _, id := range ids {
		if id <= 0 {
			continue
		}
		res, err := s.DB.Exec(`UPDATE wrong_question SET is_deleted=1,updated_at=CURRENT_TIMESTAMP WHERE id=? AND user_id=? AND is_deleted=0`, id, uid)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n > 0 {
			deleted++
		}
	}
	return map[string]any{"deleted": deleted}, nil
}

func (s StudyService) ownedFile(uid, id int64, image bool) error {
	var mime string
	if err := s.DB.QueryRow(`SELECT mime_type FROM file_record WHERE id=? AND user_id=?`, id, uid).Scan(&mime); err != nil {
		return studyError(404, "文件不存在或无权访问")
	}
	if image && !strings.HasPrefix(mime, "image/") {
		return studyError(400, "需要图片文件")
	}
	return nil
}
func studyKey(id int64) string { return fmt.Sprint(id) }
