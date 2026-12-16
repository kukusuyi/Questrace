package service

import (
	"context"
	"reflect"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
)

func optionHasFigure(figures []model.Figure, i int) bool {
	for _, f := range figures {
		if f.Option == string(rune('A'+i)) {
			return true
		}
	}
	return false
}

func validateStructure(q model.QuestionStructure) error {
	switch q.Type {
	case "single", "multiple":
		if len(q.Options) < 2 || len(q.Options) > 26 {
			return studyError(400, "选择题需要 2–26 个选项")
		}
		figures := q.Figures()
		for i, v := range q.Options {
			if strings.TrimSpace(v) == "" && !optionHasFigure(figures, i) {
				return studyError(400, "请补全选项 "+string(rune('A'+i))+" 的文字或配图")
			}
		}
	case "solution", "fill":
	default:
		return studyError(400, "题型无效")
	}
	for _, r := range q.Regions {
		if r.Page < 1 || r.X < 0 || r.Y < 0 || r.Width <= 0 || r.Height <= 0 || r.X+r.Width > 1.0001 || r.Y+r.Height > 1.0001 {
			return studyError(400, "来源区域应位于页面内")
		}
		for _, f := range r.Figures {
			if !f.Valid() {
				return studyError(400, "配图范围应位于原图内")
			}
			if f.Option != "" && (len(f.Option) != 1 || f.Option[0] < 'A' || f.Option[0] > 'Z' || int(f.Option[0]-'A') >= len(q.Options)) {
				return studyError(400, "请核对配图所属选项")
			}
		}
	}
	return nil
}

// Legacy clients omit all three fields. Preserve independent study metadata
// on those edits, including answers that have already been confirmed.
func (s *QuestionService) applyStructure(ctx context.Context, q *model.WrongQuestion, v model.QuestionStructure) error {
	if v.Type == "" && v.Options == nil && v.Regions == nil {
		return nil
	}
	if v.Type == "" {
		v.Type = q.Type
	}
	if v.Type == "" {
		v.Type = "solution"
	}
	if v.Options == nil {
		v.Options = q.Options
	}
	if v.Regions == nil {
		v.Regions = q.Regions
	}
	if reflect.DeepEqual(v, q.QuestionStructure) {
		return nil
	}
	if err := validateStructure(v); err != nil {
		return err
	}
	for _, r := range v.Regions {
		if _, err := s.fileService.OwnedImageURL(ctx, r.FileID); err != nil {
			return err
		}
	}
	q.QuestionStructure = v
	q.StructureChanged = true
	return nil
}
