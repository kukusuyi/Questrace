package service

import (
	"context"
	"testing"
)

func TestStudyQuestionFormulaSearch(t *testing.T) {
	s := newStudyTest(t)
	for _, core := range []string{
		"1 - cos x·cos 2x· cos 3x",
		`$1−\cos{x}\cdot\cos 2x\cdot\cos 3x$`,
		`1-\cos\left(x\right)\cos(2x)\cos(3x)`,
		"1 + cos x",
	} {
		_, err := s.SaveQuestion(context.Background(), 1, StudyQuestion{
			SubjectID: "math_grad", Core: core, Solution: "1-cosx", Source: "真题", Knowledge: []string{"极限"},
		})
		if err != nil {
			t.Fatal(err)
		}
	}
	for keyword, want := range map[string]int{
		"1-cosx": 3, `1 - \cos{x}`: 3, "1−COS X": 3,
		"1-cosx·cos2x": 2, "1+cosx": 1, "$": 1, "真题": 4, "极限": 4,
	} {
		got, err := s.Questions(1, map[string]string{"keyword": keyword})
		if err != nil || len(got) != want {
			t.Errorf("%q: got %d, want %d, err=%v", keyword, len(got), want, err)
		}
	}
}
