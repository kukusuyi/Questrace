package service

import (
	"errors"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	apperrors "github.com/kukusuyi/Questrace/backend/internal/pkg/errors"
)

func TestParseSolveResult(t *testing.T) {
	req := dto.SolveQuestionRequest{QuestionType: "multiple", Options: []string{"2", "3", "4"}, ReferenceAnswer: "B"}
	got, err := parseSolveResult(`{"reference_answer":"c，a","standard_solution":"2 和 4 是偶数，选 A、C。"}`, req)
	if err != nil || got.ReferenceAnswer != "A,C" || got.StandardSolution == "" {
		t.Fatal(got, err)
	}
	req.QuestionType = "single"
	for _, tc := range []struct {
		raw    string
		status int
	}{
		{`{"insufficient":true}`, 422},
		{`{"reference_answer":"D","standard_solution":"选 D"}`, 502},
		{`{"reference_answer":"AC","standard_solution":"选 AC"}`, 502},
		{`{"reference_answer":"A","standard_solution":"  "}`, 502},
		{`{"reference_answer":"A","standard_solution":"$\frac{1}{2}$"}`, 502},
		{`{"standard_solution":"选 A"}`, 502},
		{`模型未返回 JSON`, 502},
	} {
		var appErr *apperrors.AppError
		got, err := parseSolveResult(tc.raw, req)
		if !errors.As(err, &appErr) || appErr.Status != tc.status || got != (dto.SolveQuestionResponse{}) {
			t.Errorf("unexpected result for %q: %+v %v", tc.raw, got, err)
		}
	}
}

func TestParseSolveResultNormalizesLiteralNewlinesAndPreservesLatex(t *testing.T) {
	req := dto.SolveQuestionRequest{QuestionType: "fill"}
	got, err := parseSolveResult(`{"reference_answer":"A","standard_solution":"第一行\\n第二行"}`, req)
	if err != nil || got.StandardSolution != "第一行\n第二行" {
		t.Fatalf("literal newline: got=%+v err=%v", got, err)
	}

	got, err = parseSolveResult(`{"reference_answer":"A","standard_solution":"第一行\\r\\n第二行，$a \\neq b$，$x \\\\ y$"}`, req)
	if err != nil {
		t.Fatalf("latex result: %v", err)
	}
	want := "第一行\n第二行，$a \\neq b$，$x \\\\ y$"
	if got.StandardSolution != want {
		t.Fatalf("standard_solution = %q, want %q", got.StandardSolution, want)
	}
}
