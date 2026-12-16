package v1

import (
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	apperrors "github.com/kukusuyi/Questrace/backend/internal/pkg/errors"
	"github.com/kukusuyi/Questrace/backend/internal/service"
	"net/http"
	"strconv"
	"strings"
)

type StudyHandler struct{ Service service.StudyService }

func (h StudyHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	uid, err := service.RequireUserID(r.Context())
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	path := strings.Trim(strings.TrimPrefix(r.URL.Path, "/api/v1/study/"), "/")
	parts := strings.Split(path, "/")
	var out any
	handled := true
	id := int64(0)
	if len(parts) > 1 {
		id, _ = strconv.ParseInt(parts[1], 10, 64)
	}
	switch {
	case len(parts) == 2 && parts[0] == "files" && r.Method == "GET":
		var url, mime string
		err = h.Service.DB.QueryRow(`SELECT file_url,mime_type FROM file_record WHERE id=? AND user_id=?`, id, uid).Scan(&url, &mime)
		if err == nil {
			out = map[string]any{"url": url, "mime_type": mime}
		} else {
			err = apperrors.New(404, 40400, "文件不存在")
		}
	case path == "questions" && r.Method == "GET":
		filters := map[string]string{}
		for k, v := range r.URL.Query() {
			if len(v) > 0 {
				filters[k] = v[0]
			}
		}
		out, err = h.Service.Questions(uid, filters)
	case path == "questions" && r.Method == "POST":
		var q service.StudyQuestion
		if err = dto.DecodeJSON(r, &q); err == nil {
			q.ID = 0
			out, err = h.Service.SaveQuestion(r.Context(), uid, q)
		}
	case len(parts) == 2 && parts[0] == "questions" && r.Method == "GET":
		out, err = h.Service.Question(uid, id)
	case len(parts) == 2 && parts[0] == "questions" && r.Method == "PUT":
		var q service.StudyQuestion
		if err = dto.DecodeJSON(r, &q); err == nil {
			q.ID = id
			out, err = h.Service.SaveQuestion(r.Context(), uid, q)
		}
	case len(parts) == 3 && parts[0] == "questions" && parts[2] == "confirm-solution" && r.Method == "POST":
		var in service.StudySolutionConfirmation
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.ConfirmSolution(uid, id, in)
		}
	case len(parts) == 3 && parts[0] == "questions" && parts[2] == "confirm-answer" && r.Method == "POST":
		out, err = h.Service.ConfirmAnswer(uid, id)
	case path == "questions/delete" && r.Method == "POST":
		var in struct {
			IDs []int64 `json:"ids"`
		}
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.DeleteQuestions(uid, in.IDs)
		}
	case len(parts) == 3 && parts[0] == "questions" && parts[2] == "history" && r.Method == "GET":
		out, err = h.Service.QuestionHistory(uid, id)
	case path == "papers" && r.Method == "GET":
		out, err = h.Service.Papers(uid)
	case path == "papers" && r.Method == "POST":
		var in service.StudyPaperInput
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.CreatePaper(uid, in)
		}
	case len(parts) == 2 && parts[0] == "papers" && r.Method == "GET":
		out, err = h.Service.Paper(uid, id, false)
	case len(parts) == 3 && parts[0] == "papers" && parts[2] == "title" && r.Method == "PUT":
		var in struct {
			Title *string `json:"title"`
		}
		if err = dto.DecodeJSON(r, &in); err == nil {
			if in.Title == nil {
				err = apperrors.New(400, 40000, "缺少试卷名称")
				break
			}
			var title string
			title, err = h.Service.RenamePaper(uid, id, *in.Title)
			out = map[string]string{"title": title}
		}
	case path == "attempts" && r.Method == "GET":
		out, err = h.Service.Attempts(uid)
	case path == "attempts" && r.Method == "POST":
		var in struct {
			PaperID  int64  `json:"paper_id"`
			ClientID string `json:"client_id"`
		}
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.CreateAttempt(uid, in.PaperID, in.ClientID)
		}
	case len(parts) == 2 && parts[0] == "attempts" && r.Method == "GET":
		out, err = h.Service.Attempt(uid, id)
	case len(parts) == 2 && parts[0] == "attempts" && r.Method == "PUT":
		var in service.StudySave
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.SaveAttempt(uid, id, in)
		}
	case len(parts) == 2 && parts[0] == "attempts" && r.Method == "DELETE":
		err = h.Service.DeleteAttempt(uid, id)
		out = true
	case len(parts) == 3 && parts[0] == "attempts" && parts[2] == "submit" && r.Method == "POST":
		var in struct {
			QuestionID int64 `json:"question_id"`
		}
		if err = dto.DecodeJSON(r, &in); err == nil {
			out, err = h.Service.SubmitAttempt(uid, id, in.QuestionID)
		}
	case len(parts) == 3 && parts[0] == "attempts" && parts[2] == "regrade" && r.Method == "POST":
		var in struct {
			QuestionID int64 `json:"question_id"`
		}
		if err = dto.DecodeJSON(r, &in); err == nil {
			err = h.Service.Regrade(uid, id, in.QuestionID)
			out = true
		}
	case len(parts) == 4 && parts[0] == "attempts" && parts[2] == "grades" && r.Method == "PUT":
		var g service.StudyGrade
		qid, _ := strconv.ParseInt(parts[3], 10, 64)
		if err = dto.DecodeJSON(r, &g); err == nil {
			err = h.Service.CorrectGrade(uid, id, qid, g)
			out = true
		}
	case path == "documents" && r.Method == "GET":
		out, err = h.Service.Documents(uid)
	case path == "documents" && r.Method == "POST":
		var d service.StudyDocument
		if err = dto.DecodeJSON(r, &d); err == nil {
			out, err = h.Service.CreateDocument(uid, d)
		}
	case path == "jobs" && r.Method == "GET":
		if raw := r.URL.Query().Get("attempt_id"); raw != "" {
			attemptID, parseErr := strconv.ParseInt(raw, 10, 64)
			if parseErr != nil || attemptID <= 0 {
				err = apperrors.New(400, 40000, "作答标识无效")
				break
			}
			out, err = h.Service.AttemptJobs(uid, attemptID)
		} else {
			out, err = h.Service.Jobs(uid)
		}
	case len(parts) == 3 && parts[0] == "jobs" && parts[2] == "retry" && r.Method == "POST":
		err = h.Service.RetryJob(uid, id)
		out = true
	case path == "report" && r.Method == "GET":
		out, err = h.Service.Report(uid)
	default:
		handled = false
	}
	if !handled {
		http.NotFound(w, r)
		return
	}
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	dto.WriteSuccess(w, out)
}
