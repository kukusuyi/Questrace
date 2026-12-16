package service

import (
	"sort"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/repository"
)

// Use submission order, not grading time: regrading an older attempt must not
// put an already corrected question back into the practice queue.
const latestStudyVerdicts = `WITH ranked AS (
 SELECT g.question_id, g.verdict, row_number() OVER (
   PARTITION BY g.question_id
   ORDER BY coalesce(json_extract(g.answer_version,'$.submitted_at'),a.submitted_at,a.created_at) DESC, a.id DESC
 ) AS rn
 FROM study_grade g JOIN study_attempt a ON a.id=g.attempt_id
 WHERE a.user_id=? AND g.active=1
) `

func (s StudyService) targetedQuestions(uid int64, in StudyPaperInput, filters map[string]string) ([]StudyQuestion, error) {
	where, args := studyQuestionFilter(uid, filters)
	query := latestStudyVerdicts + studyQuestionSelect + `
 LEFT JOIN ranked r ON r.question_id=q.id AND r.rn=1 ` + where
	args = append([]any{uid}, args...)
	if in.Strategy == "similar" {
		source, ok := repository.NewSQLiteQuestionRepository(s.DB).GetByID(in.SourceQuestionID)
		if !ok || source.IsDeleted || source.UserID != uid {
			return nil, studyError(404, "题目不存在")
		}
		if source.ClassificationStatus != "confirmed" || source.SubjectID == "" {
			return nil, studyError(409, "请先确认题目学科")
		}
		matches, err := questionMatches(s.DB, source)
		if err != nil {
			return nil, err
		}
		// Restrict the pool before matching topics. An empty chapter is not a match.
		query += ` AND q.subject_id=? AND q.course_id=? AND q.id<>? AND q.classification_status='confirmed' AND trim(q.question_core)<>?
 AND (r.verdict IS NULL OR r.verdict<>'pending') ORDER BY r.verdict IS NULL DESC, q.id DESC`
		args = append(args, source.SubjectID, source.CourseID, source.ID, strings.TrimSpace(source.QuestionCore))
		rows, err := s.DB.Query(query, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		// Bound memory by the requested paper size even for a large question bank.
		related := make([]StudyQuestion, 0, in.Count+1)
		for rows.Next() {
			q, err := scanStudyQuestion(rows)
			if err != nil {
				return nil, err
			}
			if matches[q.ID].weight > 0 || (strings.TrimSpace(source.Chapter) != "" && q.Chapter == source.Chapter) {
				pos := sort.Search(len(related), func(i int) bool {
					return matches[related[i].ID].weight < matches[q.ID].weight
				})
				if pos < in.Count {
					related = append(related, StudyQuestion{})
					copy(related[pos+1:], related[pos:])
					related[pos] = q
					if len(related) > in.Count {
						related = related[:in.Count]
					}
				}
			}
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
		if len(related) == 0 {
			return nil, studyError(400, "暂无同知识点、解题方法、题型或章节的其他题目")
		}
		return related, nil
	}
	query += ` AND (r.verdict IN ('incorrect','partial') OR
   (r.verdict IS NULL AND (m.legacy_wrong=0 OR q.mastery_status<>'mastered')))
 ORDER BY CASE WHEN r.verdict='incorrect' THEN 0 WHEN r.verdict='partial' THEN 1
   WHEN m.legacy_wrong=1 THEN 2 ELSE 3 END, q.id LIMIT ?`
	items, err := s.queryQuestions(query, append(args, in.Count)...)
	if err == nil && len(items) == 0 {
		return nil, studyError(400, "当前范围暂无待订正的错题或新题，可切换到顺序练习")
	}
	return items, err
}
