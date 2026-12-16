package service

import (
	"database/sql"
	"encoding/json"
	"math/rand/v2"
	"sort"
	"strconv"
	"strings"
	"time"
)

func hideStudyAnswers(p *StudyPaper) {
	for i := range p.Items {
		p.Items[i].Reference = ""
		p.Items[i].Solution = ""
	}
}
func (s StudyService) Paper(uid, id int64, answers bool) (StudyPaper, error) {
	var p StudyPaper
	var raw string
	err := s.DB.QueryRow(`SELECT id,title,mode,duration_minutes,items_json,created_at FROM study_paper WHERE id=? AND user_id=?`, id, uid).Scan(&p.ID, &p.Title, &p.Mode, &p.Duration, &raw, &p.CreatedAt)
	if err == sql.ErrNoRows {
		return p, studyError(404, "试卷不存在")
	}
	if err != nil {
		return p, err
	}
	if err = json.Unmarshal([]byte(raw), &p.Items); err != nil {
		return p, err
	}
	if !answers {
		hideStudyAnswers(&p)
	}
	return p, nil
}
func (s StudyService) Papers(uid int64) ([]StudyPaper, error) {
	rows, err := s.DB.Query(`SELECT id,title,mode,duration_minutes,created_at FROM study_paper WHERE user_id=? ORDER BY id DESC LIMIT 100`, uid)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []StudyPaper{}
	for rows.Next() {
		var p StudyPaper
		if err = rows.Scan(&p.ID, &p.Title, &p.Mode, &p.Duration, &p.CreatedAt); err != nil {
			return nil, err
		}
		p.Items = []StudyQuestion{}
		out = append(out, p)
	}
	return out, rows.Err()
}
func paperTitle(title string, createdAt int64) (string, error) {
	title = strings.TrimSpace(title)
	if title == "" {
		title = time.Unix(createdAt, 0).In(time.FixedZone("CST", 8*3600)).Format("06-01.02-15:04")
	}
	if len(title) > 300 {
		return "", studyError(400, "试卷名称过长")
	}
	return title, nil
}

func (s StudyService) RenamePaper(uid, id int64, title string) (string, error) {
	var createdAt int64
	err := s.DB.QueryRow("SELECT created_at FROM study_paper WHERE id=? AND user_id=?", id, uid).Scan(&createdAt)
	if err == sql.ErrNoRows {
		return "", studyError(404, "试卷不存在")
	}
	if err != nil {
		return "", err
	}
	title, err = paperTitle(title, createdAt)
	if err != nil {
		return "", err
	}
	_, err = s.DB.Exec("UPDATE study_paper SET title=? WHERE id=? AND user_id=?", title, id, uid)
	return title, err
}

func (s StudyService) CreatePaper(uid int64, in StudyPaperInput) (StudyPaper, error) {
	if in.Mode == "" {
		in.Mode = "practice"
	}
	if in.Mode != "practice" && in.Mode != "exam" {
		return StudyPaper{}, studyError(400, "练习模式无效")
	}
	if in.Count == 0 {
		in.Count = 10
	}
	if in.Count < 1 || in.Count > 100 || in.Duration < 0 || in.Duration > 1440 || len(in.IDs) > 100 {
		return StudyPaper{}, studyError(400, "题数应为 1–100，时长不超过 1440 分钟")
	}
	if in.Strategy == "" {
		in.Strategy = "sequential"
	}
	switch in.Strategy {
	case "targeted", "similar":
		if len(in.IDs) != 0 {
			return StudyPaper{}, studyError(400, "专项选题不能同时指定题目列表")
		}
	case "manual":
		if len(in.IDs) == 0 {
			return StudyPaper{}, studyError(400, "请先手动勾选要练习的题目")
		}
	case "sequential", "random", "chapter", "wrong", "due", "weak", "recent", "mastery":
	default:
		return StudyPaper{}, studyError(400, "选题方式无效")
	}
	items := []StudyQuestion{}
	if len(in.IDs) > 0 {
		seen := map[int64]bool{}
		for _, id := range in.IDs {
			if seen[id] {
				continue
			}
			q, e := s.Question(uid, id)
			if e != nil {
				return StudyPaper{}, e
			}
			items = append(items, q)
			seen[id] = true
		}
	} else {
		filters := map[string]string{"subject_id": in.SubjectID, "course_id": in.CourseID, "chapter": in.Chapter, "question_type": in.Type, "collection_name": in.Collection, "limit": "1000"}
		if in.Difficulty > 0 {
			filters["difficulty_level"] = strconv.Itoa(in.Difficulty)
		}
		if in.Strategy == "wrong" || in.Strategy == "mastery" {
			filters["wrong_only"] = "true"
		}
		var err error
		if in.Strategy == "targeted" || in.Strategy == "similar" {
			items, err = s.targetedQuestions(uid, in, filters)
		} else {
			items, err = s.Questions(uid, filters)
		}
		if err != nil {
			return StudyPaper{}, err
		}
		if in.Strategy == "random" {
			rand.Shuffle(len(items), func(i, j int) { items[i], items[j] = items[j], items[i] })
		} else if in.Strategy == "due" || in.Strategy == "weak" {
			ranks := map[int64]float64{}
			rows, e := s.DB.Query(`SELECT q.id,p.due_at,coalesce((SELECT sum(CASE WHEN g.verdict IN ('incorrect','partial') THEN 1.0 ELSE 0 END)*1.0/count(*) FROM study_grade g JOIN study_attempt a ON a.id=g.attempt_id WHERE g.question_id=q.id AND a.user_id=? AND g.active=1 AND g.verdict<>'pending'),0) FROM wrong_question q JOIN review_plan p ON p.question_id=q.id WHERE q.user_id=? AND q.is_deleted=0`, uid, uid)
			if e != nil {
				return StudyPaper{}, e
			}
			for rows.Next() {
				var id, due int64
				var rate float64
				if e = rows.Scan(&id, &due, &rate); e != nil {
					rows.Close()
					return StudyPaper{}, e
				}
				if in.Strategy == "due" {
					if due <= studyNow() {
						ranks[id] = float64(studyNow()-due) + 1
					}
				} else {
					ranks[id] = rate * 100
					if due <= studyNow() {
						ranks[id] += 10
					}
				}
			}
			e = rows.Err()
			rows.Close()
			if e != nil {
				return StudyPaper{}, e
			}
			if in.Strategy == "due" {
				filtered := items[:0]
				for _, q := range items {
					if ranks[q.ID] > 0 {
						filtered = append(filtered, q)
					}
				}
				items = filtered
			}
			sort.SliceStable(items, func(i, j int) bool { return ranks[items[i].ID] > ranks[items[j].ID] })
		} else if in.Strategy == "recent" {
			// Newest entry first, newest id breaks ties inside the same second.
			sort.SliceStable(items, func(i, j int) bool {
				if items[i].CreatedAt != items[j].CreatedAt {
					return items[i].CreatedAt > items[j].CreatedAt
				}
				return items[i].ID > items[j].ID
			})
		} else if in.Strategy == "mastery" {
			sort.SliceStable(items, func(i, j int) bool {
				ri, rj := studyMasteryRank(items[i].Mastery), studyMasteryRank(items[j].Mastery)
				if ri != rj {
					return ri < rj
				}
				return items[i].ID > items[j].ID
			})
		} else if in.Strategy != "targeted" && in.Strategy != "similar" {
			sort.Slice(items, func(i, j int) bool { return items[i].ID < items[j].ID })
		}
		if len(items) > in.Count {
			items = items[:in.Count]
		}
	}
	if len(items) == 0 {
		return StudyPaper{}, studyError(400, "没有符合条件的题目，请先导入或调整筛选")
	}
	createdAt := studyNow()
	title, err := paperTitle(in.Title, createdAt)
	if err != nil {
		return StudyPaper{}, err
	}
	p := StudyPaper{Title: title, Mode: in.Mode, Duration: in.Duration, Items: items, CreatedAt: createdAt}
	res, err := s.DB.Exec(`INSERT INTO study_paper(id,user_id,title,mode,duration_minutes,items_json,created_at) VALUES((SELECT (coalesce((SELECT max(id) FROM study_paper),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?,?,?)`, uid, p.Title, p.Mode, p.Duration, studyJSON(p.Items), p.CreatedAt)
	if err != nil {
		return p, err
	}
	p.ID, err = res.LastInsertId()
	hideStudyAnswers(&p)
	return p, err
}
func (s StudyService) CreateAttempt(uid, paperID int64, clientID string) (StudyAttempt, error) {
	if strings.TrimSpace(clientID) == "" || len(clientID) > 128 {
		return StudyAttempt{}, studyError(400, "请提供有效的作答标识")
	}
	if _, e := s.Paper(uid, paperID, false); e != nil {
		return StudyAttempt{}, e
	}
	_, err := s.DB.Exec(`INSERT INTO study_attempt(id,user_id,paper_id,client_id,created_at)VALUES((SELECT (coalesce((SELECT max(id) FROM study_attempt),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?) ON CONFLICT(user_id,client_id) DO NOTHING`, uid, paperID, clientID, studyNow())
	if err != nil {
		return StudyAttempt{}, err
	}
	var id, existing int64
	err = s.DB.QueryRow(`SELECT id,paper_id FROM study_attempt WHERE user_id=? AND client_id=?`, uid, clientID).Scan(&id, &existing)
	if err != nil {
		return StudyAttempt{}, err
	}
	if existing != paperID {
		return StudyAttempt{}, studyError(409, "作答标识已用于其他试卷")
	}
	return s.Attempt(uid, id)
}
func (s StudyService) Attempt(uid, id int64) (StudyAttempt, error) {
	var a StudyAttempt
	var raw string
	err := s.DB.QueryRow(`SELECT id,paper_id,revision,status,answers_json,elapsed_seconds,created_at FROM study_attempt WHERE id=? AND user_id=?`, id, uid).Scan(&a.ID, &a.PaperID, &a.Revision, &a.Status, &raw, &a.Elapsed, &a.CreatedAt)
	if err == sql.ErrNoRows {
		return a, studyError(404, "作答不存在")
	}
	if err != nil {
		return a, err
	}
	if err = json.Unmarshal([]byte(raw), &a.Answers); err != nil {
		return a, err
	}
	a.Paper, err = s.Paper(uid, a.PaperID, true)
	if err != nil {
		return a, err
	}
	a.Grades = []StudyGrade{}
	a.GradeHistory = []StudyGrade{}
	rows, err := s.DB.Query(`SELECT id,question_id,verdict,score,max_score,reasons_json,feedback,recognized_text,evidence,source,created_at,active FROM study_grade WHERE attempt_id=? ORDER BY id`, id)
	if err != nil {
		return a, err
	}
	for rows.Next() {
		var g StudyGrade
		var reasons string
		var active bool
		if err = rows.Scan(&g.ID, &g.QuestionID, &g.Verdict, &g.Score, &g.MaxScore, &reasons, &g.Feedback, &g.Text, &g.Evidence, &g.Source, &g.CreatedAt, &active); err != nil {
			rows.Close()
			return a, err
		}
		json.Unmarshal([]byte(reasons), &g.Reasons)
		if g.Reasons == nil {
			g.Reasons = []string{}
		}
		a.GradeHistory = append(a.GradeHistory, g)
		if active {
			a.Grades = append(a.Grades, g)
		}
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return a, err
	}
	if a.Status == "draft" {
		for i := range a.Paper.Items {
			revealed := false
			if a.Paper.Mode == "practice" {
				for _, g := range a.Grades {
					if g.QuestionID == a.Paper.Items[i].ID {
						revealed = true
						break
					}
				}
			}
			if !revealed {
				a.Paper.Items[i].Reference = ""
				a.Paper.Items[i].Solution = ""
			}
		}
	}
	a.Conflicts = []StudyConflict{}
	rows, err = s.DB.Query(`SELECT id,answers_json,base_revision FROM study_conflict WHERE attempt_id=? AND resolved=0 ORDER BY id`, id)
	if err != nil {
		return a, err
	}
	defer rows.Close()
	for rows.Next() {
		var c StudyConflict
		var data string
		if err = rows.Scan(&c.ID, &data, &c.Revision); err != nil {
			return a, err
		}
		json.Unmarshal([]byte(data), &c.Answers)
		a.Conflicts = append(a.Conflicts, c)
	}
	return a, rows.Err()
}
func (s StudyService) SaveAttempt(uid, id int64, in StudySave) (StudyAttempt, error) {
	a, err := s.Attempt(uid, id)
	if err != nil {
		return a, err
	}
	if a.Status != "draft" {
		return s.saveLateAttempt(uid, a, in)
	}
	if in.Answers == nil {
		return a, studyError(400, "答案不能为空")
	}
	if in.Elapsed < 0 || in.Elapsed > 31536000 {
		return a, studyError(400, "答题时长无效")
	}
	allowed := map[string]bool{}
	for _, q := range a.Paper.Items {
		allowed[studyKey(q.ID)] = true
	}
	for key, answer := range in.Answers {
		if answer.Submitted != a.Answers[key].Submitted || answer.SubmittedAt != a.Answers[key].SubmittedAt {
			return a, studyError(400, "交卷状态只能通过提交接口修改")
		}
		if !allowed[key] {
			return a, studyError(400, "答案不属于当前试卷")
		}
		if answer.Confidence != "" && answer.Confidence != "certain" && answer.Confidence != "unsure" && answer.Confidence != "guess" {
			return a, studyError(400, "把握程度无效")
		}
		if len(answer.Pages) > 100 || len(answer.Text) > 200000 {
			return a, studyError(400, "答案过大")
		}
		for _, fid := range append(append([]int64{}, answer.ImageIDs...), answer.InkImageIDs...) {
			if err = s.ownedFile(uid, fid, true); err != nil {
				return a, err
			}
		}
		for _, p := range answer.Pages {
			if p.SourceFileID > 0 {
				if err = s.ownedFile(uid, p.SourceFileID, true); err != nil {
					return a, err
				}
			}
			for _, stroke := range p.Strokes {
				if stroke.Width < 0 || stroke.Width > 100 {
					return a, studyError(400, "笔画宽度无效")
				}
				for _, pt := range stroke.Points {
					if pt.X < 0 || pt.X > 1 || pt.Y < 0 || pt.Y > 1 || pt.Pressure < 0 || pt.Pressure > 1 {
						return a, studyError(400, "笔画坐标无效")
					}
				}
			}
		}
	}
	// Answers submitted individually are immutable; a fresh attempt is required to redo them.
	for key, prev := range a.Answers {
		if prev.Submitted && studyJSON(prev) != studyJSON(in.Answers[key]) {
			return a, studyError(409, "已提交的单题答案不能覆盖")
		}
	}
	raw := studyJSON(in.Answers)
	if len(raw) > 20<<20 {
		return a, studyError(400, "作答过大，请减少附加页")
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return a, err
	}
	defer tx.Rollback()
	res, err := tx.Exec(`UPDATE study_attempt SET answers_json=?,revision=revision+1,elapsed_seconds=? WHERE id=? AND user_id=? AND revision=? AND status='draft'`, raw, in.Elapsed, id, uid, in.Revision)
	if err != nil {
		return a, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		_, err = tx.Exec(`INSERT INTO study_conflict(id,attempt_id,answers_json,base_revision,created_at)VALUES((SELECT (coalesce((SELECT max(id) FROM study_conflict),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?)`, id, raw, in.Revision, studyNow())
		if err != nil {
			return a, err
		}
		if err = tx.Commit(); err != nil {
			return a, err
		}
		return s.Attempt(uid, id)
	}
	if in.ResolveConflictID > 0 {
		res, err = tx.Exec(`UPDATE study_conflict SET resolved=1 WHERE id=? AND attempt_id=?`, in.ResolveConflictID, id)
		if err != nil {
			return a, err
		}
		n, _ = res.RowsAffected()
		if n == 0 {
			return a, studyError(404, "冲突版本不存在")
		}
	}
	if err = tx.Commit(); err != nil {
		return a, err
	}
	return s.Attempt(uid, id)
}
func (s StudyService) SubmitAttempt(uid, id, qid int64) (StudyAttempt, error) {
	a, err := s.Attempt(uid, id)
	if err != nil {
		return a, err
	}
	if len(a.Conflicts) > 0 {
		return a, studyError(409, "请先处理作答冲突")
	}
	if qid > 0 && a.Paper.Mode != "practice" {
		return a, studyError(400, "模拟考试需要统一交卷")
	}
	if a.Status != "draft" {
		if qid == 0 || a.Answers[studyKey(qid)].Submitted {
			return a, nil
		}
		return a, studyError(409, "试卷已提交")
	}
	found := qid == 0
	for _, q := range a.Paper.Items {
		if q.ID == qid {
			found = true
		}
	}
	if !found {
		return a, studyError(404, "题目不在试卷内")
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return a, err
	}
	defer tx.Rollback()
	var current int64
	if err = tx.QueryRow(`SELECT revision FROM study_attempt WHERE id=? AND user_id=?`, id, uid).Scan(&current); err != nil {
		return a, err
	}
	if current != a.Revision {
		return a, studyError(409, "答案已改变，请重新加载后提交")
	}
	for _, q := range a.Paper.Items {
		if qid > 0 && q.ID != qid {
			continue
		}
		key := studyKey(q.ID)
		answer := a.Answers[key]
		if answer.Submitted {
			continue
		}
		answer.Submitted = true
		answer.SubmittedAt = studyNow()
		a.Answers[key] = answer
		err = enqueueGrade(tx, uid, id, q.ID, answer, 0)
		if err != nil {
			return a, err
		}
	}
	status := "draft"
	allSubmitted := true
	for _, q := range a.Paper.Items {
		if !a.Answers[studyKey(q.ID)].Submitted {
			allSubmitted = false
			break
		}
	}
	if qid == 0 || allSubmitted {
		status = "submitted"
	}
	_, err = tx.Exec(`UPDATE study_attempt SET answers_json=?,status=?,revision=revision+1,submitted_at=CASE WHEN ?='submitted' THEN ? ELSE submitted_at END WHERE id=?`, studyJSON(a.Answers), status, status, studyNow(), id)
	if err != nil {
		return a, err
	}
	if err = tx.Commit(); err != nil {
		return a, err
	}
	return s.Attempt(uid, id)
}
func (s StudyService) Attempts(uid int64) ([]map[string]any, error) {
	rows, err := s.DB.Query(`SELECT a.id,a.paper_id,p.title,a.status,a.revision,a.created_at FROM study_attempt a JOIN study_paper p ON p.id=a.paper_id WHERE a.user_id=? ORDER BY a.id DESC LIMIT 100`, uid)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id, pid, rev, created int64
		var title, status string
		if err = rows.Scan(&id, &pid, &title, &status, &rev, &created); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": id, "paper_id": pid, "title": title, "status": status, "revision": rev, "created_at": created})
	}
	return out, rows.Err()
}

// studyMasteryRank orders wrong questions from least to most secure. Unknown
// values sort last so a malformed legacy row cannot jump the queue.
func studyMasteryRank(mastery string) int {
	switch mastery {
	case "unmastered":
		return 0
	case "learning":
		return 1
	case "mastered":
		return 2
	default:
		return 3
	}
}

// DeleteAttempt removes one practice record together with its grade history,
// conflicts and pending jobs, and rebuilds mastery from whatever remains.
func (s StudyService) DeleteAttempt(uid, id int64) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var paperID int64
	err = tx.QueryRow(`SELECT paper_id FROM study_attempt WHERE id=? AND user_id=?`, id, uid).Scan(&paperID)
	if err == sql.ErrNoRows {
		return studyError(404, "练习记录不存在")
	}
	if err != nil {
		return err
	}
	// Includes inactive rows: an old verdict may still have moved mastery.
	rows, err := tx.Query(`SELECT DISTINCT question_id FROM study_grade WHERE attempt_id=? ORDER BY question_id`, id)
	if err != nil {
		return err
	}
	affected := []int64{}
	for rows.Next() {
		var qid int64
		if err = rows.Scan(&qid); err != nil {
			rows.Close()
			return err
		}
		affected = append(affected, qid)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM study_job WHERE user_id=? AND kind='grade' AND resource_id=?`, uid, id); err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM study_conflict WHERE attempt_id=?`, id); err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM study_grade WHERE attempt_id=?`, id); err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM study_attempt WHERE id=? AND user_id=?`, id, uid); err != nil {
		return err
	}
	// Another attempt (e.g. a conflict fork) still uses the paper: keep it.
	var remaining int
	if err = tx.QueryRow(`SELECT count(*) FROM study_attempt WHERE paper_id=? AND id<>?`, paperID, id).Scan(&remaining); err != nil {
		return err
	}
	if remaining == 0 {
		if _, err = tx.Exec(`DELETE FROM study_paper WHERE id=? AND user_id=?`, paperID, uid); err != nil {
			return err
		}
	}
	for _, qid := range affected {
		// Questions graded before baselines existed have no baseline row;
		// rebuilding them would fail the whole deletion with sql.ErrNoRows.
		var exists int
		if err = tx.QueryRow(`SELECT 1 FROM study_review_baseline WHERE question_id=?`, qid).Scan(&exists); err == sql.ErrNoRows {
			continue
		} else if err != nil {
			return err
		}
		if err = rebuildStudyReview(tx, uid, qid); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// A tablet may reconnect after another device already handed in the paper.
// Preserve that work too; choosing it creates a new attempt rather than editing
// a submission whose grades are already part of the learning record.
func (s StudyService) saveLateAttempt(uid int64, a StudyAttempt, in StudySave) (StudyAttempt, error) {
	if in.Answers == nil {
		return a, studyError(400, "答案不能为空")
	}
	if in.ResolveConflictID > 0 {
		var raw string
		if err := s.DB.QueryRow(`SELECT answers_json FROM study_conflict WHERE id=? AND attempt_id=?`, in.ResolveConflictID, a.ID).Scan(&raw); err != nil {
			return a, studyError(404, "冲突版本不存在")
		}
		if studyJSON(in.Answers) == studyJSON(a.Answers) {
			_, err := s.DB.Exec(`UPDATE study_conflict SET resolved=1 WHERE id=? AND attempt_id=?`, in.ResolveConflictID, a.ID)
			if err != nil {
				return a, err
			}
			return s.Attempt(uid, a.ID)
		}
		var incoming map[string]StudyAnswer
		if err := json.Unmarshal([]byte(raw), &incoming); err != nil {
			return a, err
		}
		for key, answer := range incoming {
			answer.Submitted = false
			answer.SubmittedAt = 0
			incoming[key] = answer
		}
		fork, err := s.CreateAttempt(uid, a.PaperID, "conflict-"+studyKey(a.ID)+"-"+studyKey(in.ResolveConflictID))
		if err != nil {
			return a, err
		}
		if len(fork.Answers) == 0 {
			fork, err = s.SaveAttempt(uid, fork.ID, StudySave{Revision: fork.Revision, Answers: incoming, Elapsed: in.Elapsed})
			if err != nil {
				return a, err
			}
		}
		if _, err = s.DB.Exec(`UPDATE study_conflict SET resolved=1 WHERE id=? AND attempt_id=?`, in.ResolveConflictID, a.ID); err != nil {
			return a, err
		}
		return fork, nil
	}
	if in.Revision >= a.Revision {
		return a, studyError(409, "已交卷，原作答已锁定，请重新开始练习")
	}
	allowed := map[string]bool{}
	for _, q := range a.Paper.Items {
		allowed[studyKey(q.ID)] = true
	}
	for key := range in.Answers {
		if !allowed[key] {
			return a, studyError(400, "答案不属于当前试卷")
		}
	}
	if _, err := s.DB.Exec(`INSERT INTO study_conflict(id,attempt_id,answers_json,base_revision,created_at)VALUES((SELECT (coalesce((SELECT max(id) FROM study_conflict),0)/4096+1)*4096+slot FROM sync_node WHERE slot>=0),?,?,?,?)`, a.ID, studyJSON(in.Answers), in.Revision, studyNow()); err != nil {
		return a, err
	}
	return s.Attempt(uid, a.ID)
}
