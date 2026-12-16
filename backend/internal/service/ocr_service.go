package service

import (
	"context"
	"encoding/json"
	"io/fs"
	"net/http"
	"path/filepath"
	"runtime"
	"strings"

	assets "github.com/kukusuyi/Questrace/backend"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
	ocrclient "github.com/kukusuyi/Questrace/backend/internal/infra/ocr"
	apperrors "github.com/kukusuyi/Questrace/backend/internal/pkg/errors"
	"github.com/kukusuyi/Questrace/backend/internal/pkg/validator"
)

var promptFiles fs.FS = assets.Files

const ocrPromptRelativePath = "ocr_prompt.md"

type ocrRawResult struct {
	QuestionType     string          `json:"question_type"`
	Options          json.RawMessage `json:"options"`
	Figures          json.RawMessage `json:"figures"`
	QuestionCore     string          `json:"question_core"`
	StandardSolution string          `json:"standard_solution"`
	WrongSolution    string          `json:"wrong_solution"`
	UncertainParts   []string        `json:"uncertain_parts"`
	OCRConfidence    string          `json:"ocr_confidence"`
}

type OCRService struct {
	client        ocrclient.OCRClient
	defaultUserID int64
	promptText    string
}

func NewOCRService(client ocrclient.OCRClient, defaultUserID int64) (*OCRService, error) {
	promptText, err := loadOCRPrompt()
	if err != nil {
		return nil, err
	}
	return &OCRService{client: client, defaultUserID: defaultUserID, promptText: promptText}, nil
}

func (s *OCRService) Recognize(ctx context.Context, req dto.OCRWrongQuestionRequest) (dto.OCRWrongQuestionResponse, error) {
	if err := validator.RequireString(req.ImageURL, "image_url"); err != nil {
		return dto.OCRWrongQuestionResponse{}, err
	}
	if req.ImageID <= 0 {
		return dto.OCRWrongQuestionResponse{}, apperrors.New(http.StatusBadRequest, 40001, "image_id 必须大于 0")
	}

	if req.Purpose != "" && req.Purpose != "question" && req.Purpose != "solution" {
		return dto.OCRWrongQuestionResponse{}, apperrors.New(http.StatusBadRequest, 40001, "不支持的识别用途")
	}
	if s.client == nil {
		return dto.OCRWrongQuestionResponse{}, apperrors.New(http.StatusServiceUnavailable, 50002, "OCR 服务未配置 API Key")
	}

	prompt := s.currentPrompt()
	if req.Purpose == "solution" {
		data, err := fs.ReadFile(promptFiles, "ocr_solution_prompt.md")
		if err != nil {
			return dto.OCRWrongQuestionResponse{}, err
		}
		prompt = string(data)
	}
	rawJSON, err := s.client.Recognize(ctx, req.ImageURL, prompt)
	if err != nil {
		return dto.OCRWrongQuestionResponse{}, apperrors.New(http.StatusInternalServerError, 50003, apperrors.ProviderMessage(0, err.Error()))
	}

	if req.Purpose == "solution" {
		var result ocrRawResult
		if err := parseAIJSON(rawJSON, &result); err != nil {
			return dto.OCRWrongQuestionResponse{}, apperrors.New(http.StatusBadGateway, 50003, "答案识别返回格式异常，请重试，原答案未被修改。")
		}
		confidence := strings.ToLower(result.OCRConfidence)
		if confidence != "high" && confidence != "medium" && confidence != "low" {
			confidence = "medium"
		}
		return dto.OCRWrongQuestionResponse{StandardSolution: strings.TrimSpace(result.StandardSolution), OCRConfidence: confidence, UncertainParts: result.UncertainParts}, nil
	}
	result, parseErr := parseOCRResult(rawJSON)
	if parseErr != nil {
		return dto.OCRWrongQuestionResponse{
			QuestionCore:   rawJSON,
			OCRConfidence:  "low",
			UncertainParts: []string{"模型没有按预期返回结构化内容，请人工核对识别文字。"},
		}, nil
	}

	if len(result.Figures) > 0 {
		result.Regions = []StudyRegion{{Page: 1, FileID: req.ImageID, Width: 1, Height: 1, Figures: result.Figures}}
	}
	return result, nil
}

func (s *OCRService) currentPrompt() string {
	promptText, err := loadOCRPrompt()
	if err == nil && strings.TrimSpace(promptText) != "" {
		return promptText
	}
	return s.promptText
}

func parseOCRResult(raw string) (dto.OCRWrongQuestionResponse, error) {
	var ocrResp ocrRawResult
	if err := parseAIJSON(raw, &ocrResp); err != nil {
		return dto.OCRWrongQuestionResponse{}, err
	}

	confidence := strings.ToLower(strings.TrimSpace(ocrResp.OCRConfidence))
	if confidence != "high" && confidence != "medium" && confidence != "low" {
		confidence = "medium"
	}

	standardSolution := strings.TrimSpace(ocrResp.StandardSolution)
	wrongSolution := strings.TrimSpace(ocrResp.WrongSolution)
	uncertainParts := normalizeOCRUncertainParts(ocrResp.UncertainParts)

	if shouldReclassifyWrongSolutionAsStandard(uncertainParts) && wrongSolution != "" {
		if standardSolution == "" {
			standardSolution = wrongSolution
		} else {
			standardSolution = strings.TrimSpace(standardSolution + "\n\n" + wrongSolution)
		}
		wrongSolution = ""
	}

	q := normalizeRecognizedQuestion(ocrResp)
	if len(q.warnings) > 0 && confidence == "high" {
		confidence = "medium"
	}
	uncertainParts = append(uncertainParts, q.warnings...)
	return dto.OCRWrongQuestionResponse{
		QuestionStructure: model.QuestionStructure{Type: q.kind, Options: q.options},
		Figures:           q.figures,
		QuestionCore:      q.core,
		StandardSolution:  standardSolution,
		WrongSolution:     wrongSolution,
		OCRConfidence:     confidence,
		UncertainParts:    uncertainParts,
	}, nil
}

func normalizeOCRUncertainParts(parts []string) []string {
	if len(parts) == 0 {
		return []string{}
	}

	result := make([]string, 0, len(parts))
	seen := make(map[string]struct{}, len(parts))
	for _, item := range parts {
		normalized := normalizeOCRUncertainPart(item)
		if normalized == "" {
			continue
		}
		if _, ok := seen[normalized]; ok {
			continue
		}
		seen[normalized] = struct{}{}
		result = append(result, normalized)
	}

	if len(result) == 0 {
		return []string{}
	}

	return result
}

func normalizeOCRUncertainPart(part string) string {
	part = strings.TrimSpace(part)
	if part == "" {
		return ""
	}

	lower := strings.ToLower(part)
	if strings.Contains(part, "题号") && (strings.Contains(part, "已去除") || strings.Contains(part, "已删除")) {
		return ""
	}
	if strings.Contains(part, "被选答案") || strings.Contains(part, "被判正确") {
		return "手写标记请对照原图核对"
	}
	if strings.Contains(part, "对错属性不明确") || (strings.Contains(part, "无法判断") && (strings.Contains(part, "解题") || strings.Contains(part, "对错"))) {
		return "该解题过程对错属性不明确，暂按正确题解归类"
	}
	if strings.Contains(lower, "according to") ||
		strings.Contains(part, "根据数学推导逻辑") ||
		strings.Contains(part, "根据推导逻辑") ||
		strings.Contains(part, "均为正确") ||
		strings.Contains(part, "结论") && strings.Contains(part, "正确") ||
		strings.Contains(part, "实际应视为正确解法") ||
		strings.Contains(part, "正确解法") ||
		strings.Contains(part, "泰勒展开") ||
		strings.Contains(part, "\\ln") {
		return "模型对该解题过程做了越界正确性说明，已降级为人工复核提示"
	}

	return part
}

func shouldReclassifyWrongSolutionAsStandard(uncertainParts []string) bool {
	for _, item := range uncertainParts {
		if strings.Contains(item, "暂按正确题解归类") || strings.Contains(item, "越界正确性说明") {
			return true
		}
	}
	return false
}

func loadOCRPrompt() (string, error) {
	data, err := fs.ReadFile(promptFiles, "ocr_prompt.md")
	return string(data), err
}

func ocrPromptPathCandidates() []string {
	candidates := []string{
		ocrPromptRelativePath,
		filepath.Join("..", ocrPromptRelativePath),
		filepath.Join("..", "..", ocrPromptRelativePath),
	}

	if _, currentFile, _, ok := runtime.Caller(0); ok {
		candidates = append(candidates, filepath.Join(filepath.Dir(currentFile), "..", "..", ocrPromptRelativePath))
	}

	seen := make(map[string]struct{}, len(candidates))
	unique := make([]string, 0, len(candidates))
	for _, candidate := range candidates {
		candidate = filepath.Clean(candidate)
		if _, ok := seen[candidate]; ok {
			continue
		}
		seen[candidate] = struct{}{}
		unique = append(unique, candidate)
	}

	return unique
}
