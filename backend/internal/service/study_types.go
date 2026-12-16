package service

import (
	"database/sql"
	"encoding/json"
	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
	"github.com/kukusuyi/Questrace/backend/internal/infra/ocr"
	apperrors "github.com/kukusuyi/Questrace/backend/internal/pkg/errors"
	"time"
)

type StudyService struct {
	OCR    ocr.OCRClient
	DB     *sql.DB
	Config func() config.Config
}

func studyError(status int, message string) error { return apperrors.New(status, status*100, message) }
func studyJSON(v any) string                      { b, _ := json.Marshal(v); return string(b) }
func studyNow() int64                             { return time.Now().Unix() }

type StudyRegion = model.StudyRegion
type StudyQuestion struct {
	ID           int64         `json:"id"`
	Revision     int64         `json:"revision"`
	SubjectID    string        `json:"subject_id"`
	Subject      string        `json:"subject"`
	CourseID     string        `json:"course_id"`
	Chapter      string        `json:"chapter"`
	Core         string        `json:"question_core"`
	Solution     string        `json:"standard_solution"`
	Type         string        `json:"question_type"`
	Options      []string      `json:"options"`
	Reference    string        `json:"reference_answer"`
	AnswerSource string        `json:"answer_source"`
	Confirmed    bool          `json:"answer_confirmed"`
	Score        float64       `json:"max_score"`
	Difficulty   int           `json:"difficulty_level"`
	Collection   string        `json:"collection_name"`
	Source       string        `json:"source_name"`
	Regions      []StudyRegion `json:"source_regions"`
	Knowledge    []string      `json:"knowledge_points"`
	ImageID      *int64        `json:"source_image_id,omitempty"`
	ImageURL     string        `json:"source_image_url"`
	Mastery      string        `json:"mastery_status"`
	LegacyWrong  bool          `json:"legacy_wrong"`
	CreatedAt    int64         `json:"created_at"`
}
type StudyPaper struct {
	ID        int64           `json:"id"`
	Title     string          `json:"title"`
	Mode      string          `json:"mode"`
	Duration  int             `json:"duration_minutes"`
	Items     []StudyQuestion `json:"items"`
	CreatedAt int64           `json:"created_at"`
}
type StudyPaperInput struct {
	Title            string  `json:"title"`
	Mode             string  `json:"mode"`
	Strategy         string  `json:"strategy"`
	SourceQuestionID int64   `json:"source_question_id"`
	Duration         int     `json:"duration_minutes"`
	IDs              []int64 `json:"question_ids"`
	SubjectID        string  `json:"subject_id"`
	CourseID         string  `json:"course_id"`
	Chapter          string  `json:"chapter"`
	Type             string  `json:"question_type"`
	Collection       string  `json:"collection_name"`
	Difficulty       int     `json:"difficulty_level"`
	Count            int     `json:"count"`
}
type StudyPoint struct {
	X        float64 `json:"x"`
	Y        float64 `json:"y"`
	Pressure float64 `json:"pressure"`
}
type StudyStroke struct {
	Points []StudyPoint `json:"points"`
	Color  string       `json:"color"`
	Width  float64      `json:"width"`
}
type StudyInkPage struct {
	SourceFileID int64         `json:"source_file_id,omitempty"`
	Strokes      []StudyStroke `json:"strokes"`
}
type StudyAnswer struct {
	Text        string         `json:"text"`
	Choices     []string       `json:"choices"`
	Pages       []StudyInkPage `json:"pages"`
	ImageIDs    []int64        `json:"image_ids"`
	InkImageIDs []int64        `json:"ink_image_ids,omitempty"`
	Confidence  string         `json:"confidence"`
	Hinted      bool           `json:"hinted"`
	Flagged     bool           `json:"flagged"`
	Submitted   bool           `json:"submitted"`
	SubmittedAt int64          `json:"submitted_at,omitempty"`
}
type StudySave struct {
	Revision          int64                  `json:"revision"`
	Answers           map[string]StudyAnswer `json:"answers"`
	Elapsed           int                    `json:"elapsed_seconds"`
	ResolveConflictID int64                  `json:"resolve_conflict_id"`
}
type StudyConflict struct {
	ID       int64                  `json:"id"`
	Answers  map[string]StudyAnswer `json:"answers"`
	Revision int64                  `json:"base_revision"`
}
type StudyGrade struct {
	ID         int64    `json:"id"`
	QuestionID int64    `json:"question_id"`
	Verdict    string   `json:"verdict"`
	Score      float64  `json:"score"`
	MaxScore   float64  `json:"max_score"`
	Reasons    []string `json:"reasons"`
	Feedback   string   `json:"feedback"`
	Text       string   `json:"recognized_text"`
	Evidence   string   `json:"evidence"`
	Source     string   `json:"source"`
	CreatedAt  int64    `json:"created_at"`
}
type StudyAttempt struct {
	gradeVersion      int64
	checkGradeVersion bool
	ID                int64                  `json:"id"`
	PaperID           int64                  `json:"paper_id"`
	Revision          int64                  `json:"revision"`
	Status            string                 `json:"status"`
	Answers           map[string]StudyAnswer `json:"answers"`
	Elapsed           int                    `json:"elapsed_seconds"`
	CreatedAt         int64                  `json:"created_at"`
	Paper             StudyPaper             `json:"paper"`
	Grades            []StudyGrade           `json:"grades"`
	GradeHistory      []StudyGrade           `json:"grade_history"`
	Conflicts         []StudyConflict        `json:"conflicts"`
}
type StudyPage struct {
	FileID int64  `json:"file_id"`
	Page   int    `json:"page"`
	Role   string `json:"role"`
}
type StudyDocument struct {
	ID             int64       `json:"id"`
	Name           string      `json:"name"`
	OriginalFileID *int64      `json:"original_file_id"`
	Pages          []StudyPage `json:"pages"`
	CreatedAt      int64       `json:"created_at"`
}
type StudyJob struct {
	ID         int64           `json:"id"`
	Kind       string          `json:"kind"`
	ResourceID int64           `json:"resource_id"`
	QuestionID int64           `json:"question_id"`
	Status     string          `json:"status"`
	Attempts   int             `json:"attempts"`
	Error      string          `json:"error"`
	Result     json.RawMessage `json:"result"`
	CreatedAt  int64           `json:"created_at"`
}

var StudyReasons = []string{"概念理解", "方法选择", "推理过程", "计算", "审题", "表达", "其他"}
