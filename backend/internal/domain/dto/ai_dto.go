package dto

import "github.com/kukusuyi/Questrace/backend/internal/domain/model"

type AnalyzeWrongQuestionRequest struct {
	SubjectID        string   `json:"subject_id"`
	Subject          string   `json:"subject"`
	CourseID         string   `json:"course_id"`
	SuggestedSubject string   `json:"suggested_subject"`
	Warnings         []string `json:"warnings"`

	ProviderName string       `json:"provider_name"`
	ModelName    string       `json:"model_name"`
	Chapter      string       `json:"chapter"`
	QuestionJSON QuestionJSON `json:"question_json"`
	OCRContext   *OCRContext  `json:"ocr_context,omitempty"`
}

type AnalyzeWrongQuestionResponse struct {
	SubjectID            string   `json:"subject_id"`
	Subject              string   `json:"subject"`
	CourseID             string   `json:"course_id"`
	SuggestedSubject     string   `json:"suggested_subject"`
	Warnings             []string `json:"warnings"`
	ClassificationStatus string   `json:"classification_status"`

	Chapter         string    `json:"chapter"`
	Tags            TagGroups `json:"tags"`
	SemanticSummary string    `json:"semantic_summary"`
	MistakeSummary  string    `json:"mistake_summary"`
}

type AIProviderItem struct {
	ProviderName    string `json:"provider_name"`
	ProviderType    string `json:"provider_type"`
	BaseURL         string `json:"base_url"`
	ConfiguredModel string `json:"configured_model"`
}

type AIProviderListResponse struct {
	List []AIProviderItem `json:"list"`
}

type AIProviderModelItem struct {
	ModelName string `json:"model_name"`
}

type AIProviderModelListResponse struct {
	ProviderName string                `json:"provider_name"`
	List         []AIProviderModelItem `json:"list"`
}

type AIChapterListResponse struct {
	List []string `json:"list"`
}

// SolveQuestionRequest contains only the question and optional model selection.
// Generating a candidate does not change a stored question or confirm an answer.
type SolveQuestionRequest struct {
	Figures         []model.Figure `json:"figures,omitempty"`
	QuestionCore    string         `json:"question_core"`
	QuestionType    string         `json:"question_type"`
	Options         []string       `json:"options"`
	ReferenceAnswer string         `json:"reference_answer"`
	Subject         string         `json:"subject"`
	ProviderName    string         `json:"provider_name"`
	ModelName       string         `json:"model_name"`
}

type SolveQuestionResponse struct {
	ReferenceAnswer  string `json:"reference_answer"`
	StandardSolution string `json:"standard_solution"`
}
