package v1

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
)

func TestPrintPairsAndOmitsAnswers(t *testing.T) {
	for _, mode := range []string{exportModeQuestionsOnly, exportModeWithAnswers} {
		w := httptest.NewRecorder()
		err := renderQuestionExportHTML(w, []dto.QuestionExportItem{{QuestionCore: "<script>unsafe</script> $x^2$", StandardSolution: "SECRET_ANSWER", WrongSolution: "SECRET_WRONG"}, {QuestionCore: "second"}, {QuestionCore: "third"}}, mode)
		if err != nil {
			t.Fatal(err)
		}
		s := w.Body.String()
		if strings.Count(s, `class="sheet"`) != 2 || strings.Count(s, `class="question"`) != 3 {
			t.Fatal("must group three questions into two sheets")
		}
		if strings.Contains(s, "SECRET_") || strings.Contains(s, "<script>unsafe</script>") || strings.Contains(s, "cdn.jsdelivr") {
			t.Fatal("answers, unsafe HTML or remote resources in print")
		}
		if !strings.Contains(s, "@page { size:A4 portrait;") || !strings.Contains(s, "grid-template-rows:136mm 136mm") {
			t.Fatal("missing fixed A4 halves")
		}
	}
}

func TestPrintQuestionFigures(t *testing.T) {
	item := dto.QuestionExportItem{QuestionCore: "如图", SourceImageURL: "full-page.png", StandardSolution: "SECRET", FigureURLs: map[int64]string{1: "stem.png", 2: "choice.png"},
		QuestionStructure: model.QuestionStructure{Type: "single", Options: []string{"$x$", ""}, Regions: []model.StudyRegion{
			{FileID: 1, Figures: []model.Figure{{Width: 0.25, Height: 0.4, Description: "坐标系"}}},
			{FileID: 2, Figures: []model.Figure{{Option: "B", X: 0.2, Width: 0.5, Height: 0.4, QuarterTurns: 3}}},
		}}}
	w := httptest.NewRecorder()
	if err := renderQuestionExportHTML(w, []dto.QuestionExportItem{item}, exportModeQuestionsOnly); err != nil {
		t.Fatal(err)
	}
	s := w.Body.String()
	pos := strings.Index(s, "$x$")
	if !strings.Contains(s, `data-turns="3"`) {
		t.Fatal("lost crop rotation")
	}
	if pos < 0 || strings.Index(s, "stem.png") < 0 || strings.Index(s, "stem.png") > pos || strings.Index(s, "choice.png") < pos || !strings.Contains(s, "data-x=\"0.2\"") || strings.Contains(s, "full-page.png") || strings.Contains(s, "SECRET") {
		t.Fatal("incorrect ordering, coordinates or exposed solution")
	}
}
