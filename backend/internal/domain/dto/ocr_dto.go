package dto

import "github.com/kukusuyi/Questrace/backend/internal/domain/model"

type OCRWrongQuestionRequest struct {
	Purpose  string `json:"purpose,omitempty"` // question (default) or solution; solution never rewrites the question.
	ImageURL string `json:"image_url"`
	ImageID  int64  `json:"image_id"`
}

type OCRContext struct {
	OCRConfidence  string   `json:"ocr_confidence"`
	UncertainParts []string `json:"uncertain_parts"`
}

type OCRWrongQuestionResponse struct {
	model.QuestionStructure
	Figures          []model.Figure `json:"figures,omitempty"`
	QuestionCore     string         `json:"question_core"`
	StandardSolution string         `json:"standard_solution"`
	WrongSolution    string         `json:"wrong_solution"`
	OCRConfidence    string         `json:"ocr_confidence"`
	UncertainParts   []string       `json:"uncertain_parts"`
}
