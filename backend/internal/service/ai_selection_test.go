package service

import (
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	ai "github.com/kukusuyi/Questrace/backend/internal/infra/ai"
)

func TestAnalysisModelSelection(t *testing.T) {
	registry, err := ai.NewRegistry([]config.AIModelConfig{
		{Name: "deepseek", APIKey: "dummy"},
		{Name: "qwen", Model: "  ", APIKey: "dummy"},
		{Name: "other", ProviderType: "qwen", BaseURL: "https://proxy.example.com/v1", Model: " custom ", APIKey: "dummy"},
	})
	if err != nil {
		t.Fatal(err)
	}
	s := &AIService{registry: registry, defaultProviderName: "qwen", defaultProviderModel: "qwen3.6-flash"}
	options := s.ListProviders().List
	if len(options) != 3 || options[0].ProviderName != "qwen" || options[0].ConfiguredModel != "qwen3.6-flash" {
		t.Errorf("default analysis model must be listed first: %+v", options)
	}
	if options[2].BaseURL != "https://proxy.example.com/v1" {
		t.Errorf("provider list must expose configured base_url: %+v", options)
	}
	for _, tc := range []struct{ provider, model, wantProvider, wantModel string }{
		{"", "", "qwen", "qwen3.6-flash"},
		{"qwen", "", "qwen", "qwen3.6-flash"},
		{"other", "", "other", "custom"},
		{"other", "explicit", "other", "explicit"},
	} {
		req, err := s.resolveAnalyzeRequest(dto.AnalyzeWrongQuestionRequest{ProviderName: tc.provider, ModelName: tc.model})
		if err != nil || req.ProviderName != tc.wantProvider || req.ModelName != tc.wantModel {
			t.Errorf("selection %q/%q got %q/%q, %v", tc.provider, tc.model, req.ProviderName, req.ModelName, err)
		}
	}
	if _, err = s.resolveAnalyzeRequest(dto.AnalyzeWrongQuestionRequest{ProviderName: "deepseek"}); err == nil {
		t.Error("unconfigured provider must not inherit another provider's model")
	}
}
