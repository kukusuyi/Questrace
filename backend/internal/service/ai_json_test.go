package service

import "testing"

func TestNormalizeAITextNewlines(t *testing.T) {
	cases := []struct {
		name  string
		input string
		want  string
	}{
		{"literal LF before Chinese", `第一行\n第二行`, "第一行\n第二行"},
		{"literal LF at end", `第一行\n`, "第一行\n"},
		{"literal CRLF", `第一行\r\n第二行`, "第一行\n第二行"},
		{"literal CR", `第一行\r第二行`, "第一行\n第二行"},
		{"literal LF before letter", `第一行\nSecond`, "第一行\nSecond"},
		{"literal CRLF before letter", `第一行\r\nSecond`, "第一行\nSecond"},
		{"real CRLF", "第一行\r\n第二行", "第一行\n第二行"},
		{"real CR", "第一行\r第二行", "第一行\n第二行"},
		{
			"latex commands",
			`$a \neq b$，$\nu$，$\nabla$，$\not$，$\newline$，$\right)$，$\rho$，$\rightarrow$，$\frac{1}{2}$`,
			`$a \neq b$，$\nu$，$\nabla$，$\not$，$\newline$，$\right)$，$\rho$，$\rightarrow$，$\frac{1}{2}$`,
		},
		{"latex line breaks", `$x \\ y$，$z \\[6pt] w$`, `$x \\ y$，$z \\[6pt] w$`},
		{"escaped pair", `\\n`, `\\n`},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := normalizeAITextNewlines(tc.input); got != tc.want {
				t.Fatalf("normalizeAITextNewlines(%q) = %q, want %q", tc.input, got, tc.want)
			}
		})
	}
}

func TestParseAIJSONNormalizesLiteralNewlinesAndPreservesLatex(t *testing.T) {
	raw := `{
		"first": "第一行\\n第二行",
		"crlf": "第一行\\r\\n第二行",
		"cr": "第一行\\r第二行",
		"json_n": "第一行\n第二行",
		"latex": "$a \\neq b$，$\\nu$，$\\nabla$，$\\not$，$\\newline$，$\\right)$，$\\rho$，$\\rightarrow$，$x \\\\ y$",
		"escaped_pair": "\\\\n",
		"next_line_letter": "第一行\\r\\nSecond line"
	}`

	var got map[string]any
	if err := parseAIJSON(raw, &got); err != nil {
		t.Fatalf("parseAIJSON: %v", err)
	}

	want := map[string]string{
		"first":            "第一行\n第二行",
		"crlf":             "第一行\n第二行",
		"cr":               "第一行\n第二行",
		"json_n":           "第一行\n第二行",
		"latex":            `$a \neq b$，$\nu$，$\nabla$，$\not$，$\newline$，$\right)$，$\rho$，$\rightarrow$，$x \\ y$`,
		"escaped_pair":     `\\n`,
		"next_line_letter": "第一行\nSecond line",
	}
	for key, expected := range want {
		if got[key] != expected {
			t.Fatalf("%s = %q, want %q", key, got[key], expected)
		}
	}
}

func TestParseStudyJSONNormalizesNestedText(t *testing.T) {
	raw := "```json\n" + `{"questions":[{"question_core":"题目\\n第二行，$\\nabla$","standard_solution":"解析\\r\\n第二行"}],"answer_text":"答案\\n页","warnings":[]}` + "\n```"
	var result map[string]any
	if err := parseStudyJSON(raw, &result); err != nil {
		t.Fatalf("parseStudyJSON map: %v", err)
	}
	questions, ok := result["questions"].([]any)
	if !ok || len(questions) != 1 {
		t.Fatalf("unexpected questions: %#v", result["questions"])
	}
	question, ok := questions[0].(map[string]any)
	if !ok {
		t.Fatalf("unexpected question: %#v", questions[0])
	}
	if question["question_core"] != "题目\n第二行，"+`$\nabla$` {
		t.Fatalf("question_core = %q", question["question_core"])
	}
	if question["standard_solution"] != "解析\n第二行" {
		t.Fatalf("standard_solution = %q", question["standard_solution"])
	}
	if result["answer_text"] != "答案\n页" {
		t.Fatalf("answer_text = %q", result["answer_text"])
	}

	var transcript studyTranscript
	if err := parseStudyJSON(`{"text":"手写\\n步骤，$\\rightarrow$","uncertain":false}`, &transcript); err != nil {
		t.Fatalf("parseStudyJSON transcript: %v", err)
	}
	if transcript.Text != "手写\n步骤，"+`$\rightarrow$` {
		t.Fatalf("transcript text = %q", transcript.Text)
	}

	var grade StudyGrade
	if err := parseStudyJSON(`{"verdict":"partial","score":2,"reasons":["计算"],"feedback":"第一步有误\\n请检查 $\\rho$","evidence":"学生写出\\n$x \\\\ y$"}`, &grade); err != nil {
		t.Fatalf("parseStudyJSON grade: %v", err)
	}
	if grade.Feedback != "第一步有误\n请检查 "+`$\rho$` {
		t.Fatalf("feedback = %q", grade.Feedback)
	}
	if grade.Evidence != "学生写出\n"+`$x \\ y$` {
		t.Fatalf("evidence = %q", grade.Evidence)
	}
}

func TestParseAnalyzeResultNormalizesSummaryNewlines(t *testing.T) {
	raw := `{"chapter":"","tags":{"knowledge_points":["极限"],"problem_type":[],"method":[],"mistake_reason":["计算"]},"semantic_summary":"第一句\\n第二句，考查 $\\neq$","mistake_summary":"漏看 $\\rightarrow$\\r\\n导致错误"}`

	result, err := parseAnalyzeResult(raw, "wrong solution")
	if err != nil {
		t.Fatalf("parseAnalyzeResult: %v", err)
	}
	if result.SemanticSummary != "第一句\n第二句，考查 "+`$\neq$` {
		t.Fatalf("semantic_summary = %q", result.SemanticSummary)
	}
	if result.MistakeSummary != "漏看 "+`$\rightarrow$`+"\n导致错误" {
		t.Fatalf("mistake_summary = %q", result.MistakeSummary)
	}
}
