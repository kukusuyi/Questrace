package service

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
)

type studyTranscript struct {
	Text      string `json:"text"`
	Uncertain bool   `json:"uncertain"`
}

type gradeCheckpoint struct {
	Key      string            `json:"key"`
	InFlight bool              `json:"in_flight,omitempty"`
	OCR      []studyTranscript `json:"ocr,omitempty"`
	Grade    *StudyGrade       `json:"grade,omitempty"`
}

// Save each remote response before starting the next call. The attempt number
// fences off a worker whose claim was superseded during recovery.
func (job *studyWork) checkpoint(db *sql.DB, progress *gradeCheckpoint, inFlight bool) error {
	progress.InFlight = inFlight
	job.result = studyJSON(progress)
	res, err := db.Exec(`UPDATE study_job SET result_json=?,updated_at=?
		WHERE id=? AND status='running' AND attempts=? AND payload_json=?`,
		job.result, studyNow(), job.id, job.attempt, job.payload)
	if err != nil {
		return err
	}
	if n, err := res.RowsAffected(); err != nil {
		return err
	} else if n != 1 {
		return errors.New("批改任务已被替换")
	}
	return nil
}

func (s StudyService) gradeAnswer(ctx context.Context, job *studyWork) error {
	var input gradeInput
	if err := json.Unmarshal([]byte(job.payload), &input); err != nil {
		return err
	}
	a, err := s.Attempt(job.uid, job.resource)
	if err != nil {
		return err
	}
	answer := a.Answers[studyKey(job.qid)]
	key := gradeKey(job.uid, a.ID, job.qid, input.BaseID, answer)
	// Legacy jobs have no key. Never let them replace an existing grade.
	if !answer.Submitted || activeGradeID(a, job.qid) != input.BaseID || (input.Key != "" && input.Key != key) {
		return s.finishGrade(job, a, StudyQuestion{}, answer, nil)
	}
	a.checkGradeVersion, a.gradeVersion = true, input.BaseID
	// Attempt redacts references while a practice paper is still in progress.
	paper, err := s.Paper(job.uid, a.PaperID, true)
	if err != nil {
		return err
	}
	var q StudyQuestion
	for _, item := range paper.Items {
		if item.ID == job.qid {
			q = item
			break
		}
	}
	if q.ID == 0 {
		return studyError(404, "题目不存在")
	}

	var progress gradeCheckpoint
	if err = json.Unmarshal([]byte(job.result), &progress); err != nil {
		return err
	}
	if progress.Key != key {
		progress = gradeCheckpoint{Key: key}
	}
	if progress.Grade == nil {
		g, err := s.computeGrade(ctx, job, q, answer, &progress)
		if err != nil {
			return err
		}
		if err = validateStudyGrade(q, g); err != nil {
			return err
		}
		progress.Grade = &g
		if err = job.checkpoint(s.DB, &progress, false); err != nil {
			return err
		}
	}
	return s.finishGrade(job, a, q, answer, progress.Grade)
}

func (s StudyService) finishGrade(job *studyWork, a StudyAttempt, q StudyQuestion, answer StudyAnswer, g *StudyGrade) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	res, err := tx.Exec(`UPDATE study_job SET status='done',error='',result_json='{}',updated_at=?
		WHERE id=? AND user_id=? AND kind='grade' AND resource_id=? AND question_id=?
		AND status='running' AND attempts=? AND payload_json=?`,
		studyNow(), job.id, job.uid, job.resource, job.qid, job.attempt, job.payload)
	if err != nil {
		return err
	}
	if n, err := res.RowsAffected(); err != nil || n == 0 {
		return err
	}
	if g != nil {
		if err = storeGradeTx(tx, job.uid, a, q, answer, *g); err != nil {
			return err
		}
	}
	return tx.Commit()
}
