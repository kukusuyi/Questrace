package service

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/infra/ocr"
)

func TestQuestionNumbers(t *testing.T) {
	for _, text := range []string{"例 $3.26$(2009–1/2/3) 如图", "例 $3.26(2009–1/2/3)$ 如图"} {
		if core, n := stripQuestionNumber(text); n != "例 3.26" || strings.ReplaceAll(core, "$", "") != "(2009–1/2/3) 如图" {
			t.Error(core, n)
		}
	}
	for _, prefix := range []string{"例题1.119 ", "例 1.119", "练习 1.83", "【例3】", "第12题 ", "15．", "1. "} {
		got, _ := stripQuestionNumber(prefix + "设函数")
		if got != "设函数" {
			t.Errorf("%s -> %s", prefix, got)
		}
	}
	for _, s := range []string{"1.25 的平方是多少", "（1）求导", "(2) 求极值", "图1.3 所示", "公式(3)", "1.5x+2", "3.14159", "如例题1.119所示"} {
		if got, _ := stripQuestionNumber(s); got != s {
			t.Errorf("lost %q", s)
		}
	}
}
func TestChoiceExtraction(t *testing.T) {
	r0, _ := parseOCRResult(`{"question_core":"以下哪项符合要求？ A. 甲 B. 乙 C. 丙 D. 丁"}`)
	if r0.Type != "single" || !reflect.DeepEqual(r0.Options, []string{"甲", "乙", "丙", "丁"}) {
		t.Fatal(r0)
	}
	for _, raw := range []string{
		`{"question_core":"选出（ ） A. $a$ C. $c$\\nB. $b$ D. $d$"}`,
		`{"question_core":"例题1.119 选出（ ） A. $a$   B. $b$\nC. $c$ D. $d$"}`,
		`{"question_core":"选出（ ）\n（A）$a$ （B）$b$ （C）$c$ （D）$d$","options":["A. $a$","B. $b$","C. $c$","D. $d$"]}`,
		`{"question_core":"选出（ ）","question_type":"single","options":["$a$","$b$","$c$","$d$"]}`,
	} {
		r, err := parseOCRResult(raw)
		if err != nil || r.QuestionCore != "选出（ ）" || r.Type != "single" || !reflect.DeepEqual(r.Options, []string{"$a$", "$b$", "$c$", "$d$"}) {
			t.Errorf("%+v %v", r, err)
		}
	}
	r, _ := parseOCRResult(`{"question_core":"第2题 多选题 A. x C. z","question_type":"multiple","figures":[{"x":0.9,"width":0.8,"height":1}]}`)
	if len(r.Options) != 3 || r.Options[1] != "" || r.Type != "multiple" || len(r.UncertainParts) < 2 || len(r.Figures) != 0 {
		t.Fatal(r)
	}
}
func TestImportStructure(t *testing.T) {
	var data map[string]any
	err := parseStudyJSON(`{"questions":[{"question_core":"第12题 如图","question_type":"single","options":["",""],"figures":[{"option":"A","width":0.2,"height":0.3},{"option":"B","x":0.5,"width":0.2,"height":0.3}]}]}`, &data)
	if err != nil {
		t.Fatal(err)
	}
	normalizeImportedQuestions(data)
	q := data["questions"].([]any)[0].(map[string]any)
	if q["number"] != "第12题" || q["question_core"] != "如图" || len(q["uncertain_parts"].([]string)) != 0 {
		t.Fatal(q)
	}
}

// Opt in with a local, manually checked sample manifest. A live run also
// requires explicitly selecting both the settings and the sample filenames.
func TestOCRSamples(t *testing.T) {
	manifest := os.Getenv("OCR_SAMPLE_MANIFEST")
	if manifest == "" {
		t.Skip("no fixtures selected")
	}
	b, err := os.ReadFile(manifest)
	if err != nil {
		t.Fatal(err)
	}
	var rows []struct {
		Label, Core, Type, Crop string
		Options                 []string
	}
	if err = json.Unmarshal(b, &rows); err != nil {
		t.Fatal(err)
	}
	var live *OCRService
	if path := os.Getenv("OCR_SAMPLE_SETTINGS"); path != "" {
		cfgData, e := os.ReadFile(path)
		if e != nil {
			t.Fatal(e)
		}
		var cfg config.Config
		if json.Unmarshal(cfgData, &cfg) != nil || cfg.ImageOcr.APIKey == "" {
			t.Fatal("missing OCR settings")
		}
		live, err = NewOCRService(ocr.NewQwenOCRClient(cfg.ImageOcr.APIKey, cfg.ImageOcr.Model), 1)
		if err != nil {
			t.Fatal(err)
		}
	}
	count, choices := 0, 0
	for _, row := range rows {
		want := strings.TrimSpace(strings.TrimPrefix(row.Core, row.Label))
		if live != nil {
			name := filepath.Base(row.Crop)
			if !strings.Contains(","+os.Getenv("OCR_SAMPLE_FILES")+",", ","+name+",") {
				continue
			}
			data, e := os.ReadFile(row.Crop)
			if e != nil {
				t.Fatal(e)
			}
			got, e := live.Recognize(context.Background(), dto.OCRWrongQuestionRequest{ImageID: 1, ImageURL: "data:" + http.DetectContentType(data) + ";base64," + base64.StdEncoding.EncodeToString(data)})
			if e != nil {
				t.Fatal(e)
			}
			t.Logf("%s: %s options=%v figures=%v warnings=%v", name, got.QuestionCore, got.Options, studyJSON(got.Figures), got.UncertainParts)
			if got.Type != row.Type || len(got.Options) != len(row.Options) || got.QuestionCore == "" {
				t.Errorf("mismatch %s", name)
			}
		} else {
			opts, _ := json.Marshal(row.Options)
			q := normalizeRecognizedQuestion(ocrRawResult{QuestionCore: row.Core, QuestionType: row.Type, Options: opts})
			if q.core != want || !reflect.DeepEqual(q.options, row.Options) {
				t.Errorf("mismatch %s", row.Label)
			}
		}
		count++
		if len(row.Options) > 0 {
			choices++
		}
	}
	if count == 0 {
		t.Fatal("no selected samples")
	}
	t.Logf("%d samples, %d choice questions", count, choices)
}

func TestFunctionChoiceSketches(t *testing.T) {
	b, e := os.ReadFile("../../../docs/examples/function-choices.json")
	if e != nil {
		t.Fatal(e)
	}
	r, e := parseOCRResult(string(b))
	if e != nil || len(r.Figures) != 5 || len(r.Options) != 4 || len(r.UncertainParts) != 0 {
		t.Fatalf("%+v %v", r, e)
	}
	for i, f := range r.Figures {
		if !f.Plot.Valid() || f.Option != []string{"", "A", "B", "C", "D"}[i] {
			t.Fatal(f)
		}
	}
	if len(r.Figures[2].Plot.Open) != 1 || len(r.Figures[4].Plot.Open) != 0 {
		t.Fatal("jump lost")
	}
}
func TestImageOnlyPlaceholder(t *testing.T) {
	r, err := parseOCRResult(`{"question_core":"例 3.26(2009–1/2/3) 如图（ ）\n(A) [图像：坐标系中曲线，x轴范围约-1到3，y轴标记 F(x)]\n(B) [图像：坐标系中曲线]\n(C) [图像：坐标系中曲线]\n(D) [图像：坐标系中曲线]","figures":[{"option":"B","width":0.3,"height":0.2,"plot":{"segments":"bad"}}]}`)
	if err != nil || r.QuestionCore != "(2009–1/2/3) 如图（ ）" || !reflect.DeepEqual(r.Options, []string{"", "", "", ""}) || len(r.Figures) != 1 || r.Figures[0].Plot != nil || len(r.UncertainParts) < 5 {
		t.Fatalf("%+v %v", r, err)
	}
}

func TestImageChoiceMistypedAsSolution(t *testing.T) {
	raw := `{"question_type":"solution","question_core":"例 3.26(2009–1/2/3) 设函数 $y=f(x)$ 在区间 $[-1,3]$ 上的图形为如图所示，则函数 $F(x)=\\int_0^x f(t)\\,dt$ 的图形为（ ）\n(A) [图像描述：坐标系中，x轴范围约-1到3，曲线过原点，在 $x \\in [-1,0]$ 为直线段，在 $x \\in [0,2]$ 为曲线]\n(B) [图像描述：坐标系中，曲线在 $x \\in [-1,0]$ 为直线段]\n(C) [图像描述：坐标系中，曲线在 $x \\in [0,2]$ 为曲线]\n(D) [图像描述：坐标系中，曲线在 $x \\in [2,3]$ 为水平线段]"}`
	r, err := parseOCRResult(raw)
	if err != nil {
		t.Fatal(err)
	}
	if r.Type != "single" || len(r.Options) != 4 {
		t.Fatalf("%+v", r)
	}
	for i, opt := range r.Options {
		if opt != "" {
			t.Fatalf("option %d was not cleared: %q", i, opt)
		}
	}
	if r.QuestionCore != "(2009–1/2/3) 设函数 $y=f(x)$ 在区间 $[-1,3]$ 上的图形为如图所示，则函数 $F(x)=\\int_0^x f(t)\\,dt$ 的图形为（ ）" {
		t.Fatalf("unexpected core: %q", r.QuestionCore)
	}
	if strings.Contains(r.QuestionCore, "图像描述") {
		t.Fatalf("placeholder leaked into core: %q", r.QuestionCore)
	}
}

func TestFigureOptionOverridesSolutionType(t *testing.T) {
	raw := `{"question_core":"选出函数的图形（ ）","question_type":"solution","figures":[{"option":"A","width":0.2,"height":0.2},{"option":"B","x":0.3,"width":0.2,"height":0.2}]}`
	r, err := parseOCRResult(raw)
	if err != nil {
		t.Fatal(err)
	}
	if r.Type != "single" || !reflect.DeepEqual(r.Options, []string{"", ""}) || len(r.Figures) != 2 {
		t.Fatalf("%+v", r)
	}
}

func TestPureImageMultipleChoice(t *testing.T) {
	raw := `{"question_core":"下列说法正确的是（ ）\n(A) [图像描述：第一幅图]\n(B) [图片说明：第二幅图]\n(C) [图像：第三幅图]\n(D) [配图描述：第四幅图]","question_type":"multiple","figures":[{"option":"A","width":0.2,"height":0.2},{"option":"B","width":0.2,"height":0.2},{"option":"C","width":0.2,"height":0.2},{"option":"D","width":0.2,"height":0.2}]}`
	r, err := parseOCRResult(raw)
	if err != nil {
		t.Fatal(err)
	}
	if r.Type != "multiple" || !reflect.DeepEqual(r.Options, []string{"", "", "", ""}) || len(r.Figures) != 4 {
		t.Fatalf("%+v", r)
	}
}

func TestSolutionNumberedCasesAreNotChoice(t *testing.T) {
	core := "讨论下列情形：\nA. 当 $x>0$ 时，$f(x)>0$；\nB. 当 $x=0$ 时，$f(x)=0$。"
	opts, _ := json.Marshal([]string{})
	raw := `{"question_core":` + string(mustJSON(t, core)) + `,"question_type":"solution","options":` + string(opts) + `}`
	r, err := parseOCRResult(raw)
	if err != nil {
		t.Fatal(err)
	}
	if r.Type != "solution" || len(r.Options) != 0 || r.QuestionCore != core {
		t.Fatalf("%+v", r)
	}
}

func TestSolutionWithChoicePromptBecomesSingle(t *testing.T) {
	raw := `{"question_core":"下列函数中正确的是（ ）\nA. $y=x$\nB. $y=x^2$","question_type":"solution"}`
	r, err := parseOCRResult(raw)
	if err != nil {
		t.Fatal(err)
	}
	if r.Type != "single" || !reflect.DeepEqual(r.Options, []string{"$y=x$", "$y=x^2$"}) {
		t.Fatalf("%+v", r)
	}
}

func mustJSON(t *testing.T, value any) []byte {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestRepeatedChoiceSketchesKeepDistinctCrops(t *testing.T) {
	raw := `{"question_core":"请选择","question_type":"single","figures":[{"option":"A","width":0.4,"height":0.4,"plot":{"x_ticks":[1],"y_ticks":[1],"segments":[[0,0,1,1]]}},{"option":"B","x":0.5,"width":0.4,"height":0.4,"plot":{"x_ticks":[1],"y_ticks":[1],"segments":[[0,0,1,1]]}}]}`
	r, err := parseOCRResult(raw)
	if err != nil || len(r.Figures) != 2 || r.Figures[0].Plot != nil || r.Figures[1].Plot != nil || len(r.UncertainParts) == 0 {
		t.Fatalf("%+v %v", r, err)
	}
}
