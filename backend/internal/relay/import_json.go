package relay

import (
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/service"
)

var errMissingPaperQuestion = errors.New("试卷含未导入的题目")

// The ordinary sync protocol shares IDs across replicas. A separate local
// dataset also needs the references inside stored snapshots translated.
func remapImportedJSON(kind string, row doc, ids map[string]map[int64]int64, subjects map[string]string, urls map[string]string) error {
	translate := func(table string, id *int64) error {
		if id == nil || *id == 0 {
			return nil
		}
		next := ids[table][*id]
		if next <= 0 {
			return fmt.Errorf("缺少本地引用 %s #%d", table, *id)
		}
		*id = next
		return nil
	}
	subject := func(id string) (string, error) {
		if next := subjects[id]; next != "" {
			return next, nil
		}
		if strings.HasPrefix(id, "custom_") {
			return "", errors.New("缺少本地自定义学科")
		}
		return id, nil
	}
	regions := func(list []service.StudyRegion) error {
		for i := range list {
			if err := translate("study_document", &list[i].DocumentID); err != nil {
				return err
			}
			if err := translate("file_record", &list[i].FileID); err != nil {
				return err
			}
		}
		return nil
	}
	answer := func(a *service.StudyAnswer) error {
		if a == nil {
			return errPatch
		}
		for _, files := range [][]int64{a.ImageIDs, a.InkImageIDs} {
			for i := range files {
				if err := translate("file_record", &files[i]); err != nil {
					return err
				}
			}
		}
		for i := range a.Pages {
			if err := translate("file_record", &a.Pages[i].SourceFileID); err != nil {
				return err
			}
		}
		return nil
	}

	switch kind {
	case "study_document":
		return rewriteImportField(row, "pages_json", func(pages []service.StudyPage) error {
			for i := range pages {
				if err := translate("file_record", &pages[i].FileID); err != nil {
					return err
				}
			}
			return nil
		})
	case "question_learning":
		return rewriteImportField(row, "source_regions", regions)
	case "study_paper":
		return rewriteImportField(row, "items_json", func(items []service.StudyQuestion) error {
			for i := range items {
				items[i].ID = ids["wrong_question"][items[i].ID]
				if items[i].ID <= 0 {
					return errMissingPaperQuestion
				}
			}
			for i := range items {
				q := &items[i]
				next, err := subject(q.SubjectID)
				if err != nil {
					return err
				}
				q.SubjectID = next
				if err := translate("file_record", q.ImageID); err != nil {
					return err
				}
				if q.ImageURL != "" {
					q.ImageURL = urls[q.ImageURL]
					if q.ImageURL == "" {
						return errors.New("试卷缺少本地图片")
					}
				}
				if err := regions(q.Regions); err != nil {
					return err
				}
			}
			return nil
		})
	case "study_attempt", "study_conflict":
		return rewriteImportField(row, "answers_json", func(answers map[int64]service.StudyAnswer) error {
			// A new question ID can coincide with a different old ID.
			out := make(map[int64]service.StudyAnswer, len(answers))
			for id, a := range answers {
				if err := translate("wrong_question", &id); err != nil {
					return err
				}
				if err := answer(&a); err != nil {
					return err
				}
				out[id] = a
			}
			clear(answers)
			maps.Copy(answers, out)
			return nil
		})
	case "study_grade":
		return rewriteImportField(row, "answer_version", answer)
	case "ai_analysis_record":
		return rewriteImportField(row, "input_question_json", func(payload doc) error {
			if old, ok := payload["subject_id"].(string); ok {
				next, err := subject(old)
				if err != nil {
					return err
				}
				payload["subject_id"] = next
			}
			return nil
		})
	}
	return nil
}

func rewriteImportField[T any](row doc, key string, rewrite func(T) error) error {
	raw, ok := row[key].(string)
	if !ok {
		return errPatch
	}
	var value T
	if err := json.Unmarshal([]byte(raw), &value); err != nil {
		return err
	}
	if err := rewrite(value); err != nil {
		return err
	}
	row[key] = jsonText(value)
	return nil
}
