package service

import (
	"encoding/json"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/kukusuyi/Questrace/backend/internal/domain/model"
)

var (
	numberedHeading  = regexp.MustCompile(`^(?:【\s*(?:例题?|练习题?|习题|题目)?\s*[0-9一二三四五六七八九十]+(?:[.．-][0-9]+)*\s*】|(?:例题?|练习题?|习题)\s*[0-9一二三四五六七八九十]+(?:[.．-][0-9]+)*|第\s*[0-9一二三四五六七八九十百]+\s*题)\s*[：:、.．]?`)
	mathHeading      = regexp.MustCompile(`^(?:例题?|练习题?|习题)\s*\$\s*\d+(?:[.．]\d+)*\s*(\$|[（(])`)
	plainNumber      = regexp.MustCompile(`^[0-9]{1,3}[、.．]`)
	optionMark       = regexp.MustCompile(`[（(]([A-Z])[)）]|([A-Z])[.．、:：)）]`)
	imagePlaceholder = regexp.MustCompile(`^[【［\[]\s*(?:图像|图片|配图|图形|图)\s*(?:描述|说明)?\s*(?:[：:]|[】］\]])`)
	choicePrompt     = regexp.MustCompile(`选择题|选出|选择|正确的?是|错误的?是|不正确的是|(?:图形|图像|结果|结论|说法|表达|不等式|方程|函数).{0,24}[（(]\s*[）)]|[（(]\s*[）)]\s*[。.]?\s*$`)
	multiHint        = regexp.MustCompile(`多项选择|多选|有多[个项]选项|不定项选择`)
)

func stripQuestionNumber(text string) (core, number string) {
	text = strings.TrimSpace(text)
	if m := mathHeading.FindStringSubmatch(text); m != nil && len(m[0]) < len(text) {
		core = strings.TrimSpace(text[len(m[0]):])
		if m[1] != "$" {
			core = "$" + m[1] + core
		}
		return core, strings.TrimSuffix(strings.ReplaceAll(m[0], "$", ""), m[1])
	}
	prefix := numberedHeading.FindString(text)
	if prefix == "" {
		prefix = plainNumber.FindString(text)
		rest := strings.TrimSpace(text[len(prefix):])
		first, _ := utf8.DecodeRuneInString(rest)
		if prefix == "" || rest == "" || unicode.IsDigit(first) || strings.ContainsRune("+-×÷=^*/%", first) {
			return text, ""
		}
	}
	core = strings.TrimSpace(text[len(prefix):])
	if core == "" {
		return text, ""
	}
	return core, strings.TrimSpace(prefix)
}

type recognizedQuestion struct {
	core, number, kind string
	options, warnings  []string
	figures            []model.Figure
}

func (q *recognizedQuestion) warn(s string) {
	for _, old := range q.warnings {
		if old == s {
			return
		}
	}
	q.warnings = append(q.warnings, s)
}

func optionIndex(loc []int, text string) int {
	start := loc[2]
	if start < 0 {
		start = loc[4]
	}
	return int(text[start] - 'A')
}

// Work from the letter labels, not the order in which OCR scanned columns.
// A bare point list like "A、B、C" is not an option block.
func splitOptions(text string, choice bool) (string, map[int]string) {
	var marks [][]int
	for _, m := range optionMark.FindAllStringSubmatchIndex(text, -1) {
		if m[0] > 0 {
			before, _ := utf8.DecodeLastRuneInString(text[:m[0]])
			boundary := unicode.IsSpace(before) || strings.ContainsRune("。？?：:）)；;，,】", before)
			if !boundary && !(choice && (unicode.IsDigit(before) || before == '$' || unicode.Is(unicode.Han, before))) {
				continue
			}
		}
		marks = append(marks, m)
	}
	if len(marks) == 0 {
		return text, nil
	}
	// Ignore isolated markers before the actual option block.
	for len(marks) > 1 && optionIndex(marks[0], text) != 0 && (!choice || optionIndex(marks[0], text) > 2) {
		marks = marks[1:]
	}
	first := optionIndex(marks[0], text)
	if len(marks) == 1 && (!choice || first != 0) {
		return text, nil
	}
	core := strings.TrimSpace(text[:marks[0][0]])
	if core == "" || (first != 0 && !choice) {
		return text, nil
	}
	if !choice && len(marks) < 3 && !strings.ContainsAny(core, "？?）)") && !strings.Contains(text, "\n") {
		return text, nil
	}
	vals := map[int]string{}
	for k, loc := range marks {
		idx := optionIndex(loc, text)
		if _, duplicate := vals[idx]; duplicate || idx > len(marks)+1 {
			return text, nil
		}
		end := len(text)
		if k+1 < len(marks) {
			end = marks[k+1][0]
		}
		v := strings.TrimSpace(text[loc[1]:end])
		if (v == "" && !choice) || strings.HasPrefix(v, "、") {
			return text, nil
		}
		vals[idx] = v
	}
	return core, vals
}

func startsWithImagePlaceholder(text string) bool {
	return imagePlaceholder.MatchString(strings.TrimLeftFunc(text, unicode.IsSpace))
}

func hasImageOptionMarker(text string) bool {
	for _, loc := range optionMark.FindAllStringSubmatchIndex(text, -1) {
		if startsWithImagePlaceholder(text[loc[1]:]) {
			return true
		}
	}
	return false
}

// imagePlaceholderEnd finds the closing bracket of an image placeholder,
// accounting for brackets that are part of the described formula or interval.
func imagePlaceholderEnd(text string, start int) (int, bool) {
	loc := imagePlaceholder.FindStringIndex(text[start:])
	if loc == nil || loc[0] != 0 {
		return 0, false
	}
	header := text[start : start+loc[1]]
	end := start + loc[1]
	if strings.HasSuffix(header, "]") || strings.HasSuffix(header, "］") || strings.HasSuffix(header, "】") {
		return end, true
	}
	depth := 1
	for end < len(text) {
		r, size := utf8.DecodeRuneInString(text[end:])
		switch r {
		case '[', '［', '【':
			depth++
		case ']', '］', '】':
			depth--
			if depth == 0 {
				return end + size, true
			}
		}
		end += size
	}
	return 0, false
}

func stripImagePlaceholders(text string) string {
	if text == "" {
		return ""
	}
	var out strings.Builder
	for i := 0; i < len(text); {
		r, size := utf8.DecodeRuneInString(text[i:])
		if r == '[' || r == '［' || r == '【' {
			if end, ok := imagePlaceholderEnd(text, i); ok {
				i = end
				continue
			}
		}
		out.WriteRune(r)
		i += size
	}
	return strings.TrimSpace(out.String())
}

func normalizeRecognizedQuestion(raw ocrRawResult) recognizedQuestion {
	q := recognizedQuestion{
		kind:    strings.ToLower(strings.TrimSpace(raw.QuestionType)),
		options: []string{},
		figures: []model.Figure{},
	}
	q.core, q.number = stripQuestionNumber(raw.QuestionCore)

	var options []string
	if len(raw.Options) > 0 && json.Unmarshal(raw.Options, &options) != nil {
		q.warn("选项格式异常，请对照原图核对")
	}

	var figs []json.RawMessage
	if len(raw.Figures) > 0 && json.Unmarshal(raw.Figures, &figs) != nil {
		q.warn("配图格式异常，请手动框选")
	}
	figureOptions := map[int]bool{}
	for _, data := range figs {
		// A malformed optional sketch must never invalidate a usable image crop.
		var decoded struct {
			model.Figure
			PlotData json.RawMessage `json:"plot"`
		}
		if json.Unmarshal(data, &decoded) != nil || !decoded.Figure.Valid() {
			q.warn("配图定位异常，请手动框选")
			continue
		}
		f := decoded.Figure
		if len(decoded.PlotData) > 0 && string(decoded.PlotData) != "null" {
			var plot model.FunctionPlot
			if json.Unmarshal(decoded.PlotData, &plot) == nil && plot.Valid() {
				f.Plot = &plot
			} else {
				q.warn("函数图重绘数据不完整，已保留原图")
			}
		}
		f.Option = strings.ToUpper(strings.TrimSpace(f.Option))
		if f.Option != "" {
			if len(f.Option) != 1 || f.Option[0] < 'A' || f.Option[0] > 'Z' {
				q.warn("配图所属选项不明确，请核对")
				f.Option = ""
			} else {
				figureOptions[int(f.Option[0]-'A')] = true
			}
		}
		q.figures = append(q.figures, f)
	}
	// A model may copy one sketch to every option even when crops differ.
	// Keep those crops and suppress misleading identical redraws.
	plots := map[string]int{}
	for i := range q.figures {
		f := &q.figures[i]
		if f.Option == "" || f.Plot == nil {
			continue
		}
		key := studyJSON(f.Plot)
		if prev, ok := plots[key]; ok && q.figures[prev].Option != f.Option {
			q.figures[prev].Plot = nil
			f.Plot = nil
			q.warn("选项重绘重复，请对照原图核对")
		} else if !ok {
			plots[key] = i
		}
	}

	multi := multiHint.MatchString(q.core) || multiHint.MatchString(q.kind)
	rawChoice := q.kind == "single" || q.kind == "multiple"
	choice := rawChoice || multi || len(options) > 0 || len(figureOptions) > 0 ||
		hasImageOptionMarker(q.core) || strings.Contains(q.core, "选择题")
	// Unknown types can still carry a complete text option block. An explicit
	// solution needs an additional cue so A/B case discussions stay intact.
	core, inline := splitOptions(q.core, choice)
	if !choice && (q.kind == "fill" || (q.kind == "solution" && !choicePrompt.MatchString(core))) {
		inline = nil
	} else {
		q.core = core
	}
	hasStem := false
	for _, f := range q.figures {
		if f.Option == "" {
			hasStem = true
			break
		}
	}
	if clean := stripImagePlaceholders(q.core); clean != q.core {
		if hasStem && clean != "" {
			q.core = clean
		} else {
			q.warn("未定位到配图，请核对原图")
		}
	}

	values := map[int]string{}
	maxIndex := -1
	put := func(idx int, v string) {
		if idx < 0 {
			return
		}
		if idx > 25 {
			q.warn("选项超过 26 个，请核对")
			return
		}
		if idx > maxIndex {
			maxIndex = idx
		}
		if old, ok := values[idx]; ok && old != "" && v != "" && old != v {
			q.warn("选项内容不一致，请核对原图")
			return
		}
		if values[idx] == "" {
			values[idx] = v
		}
	}
	for i, v := range options {
		v = strings.TrimSpace(v)
		if loc := optionMark.FindStringSubmatchIndex(v); loc != nil && loc[0] == 0 {
			i = optionIndex(loc, v)
			v = strings.TrimSpace(v[loc[1]:])
		}
		put(i, stripImagePlaceholders(v))
	}
	for i, v := range inline {
		put(i, stripImagePlaceholders(v))
	}
	for i := range figureOptions {
		put(i, "")
	}

	needsImage := strings.Contains(q.core, "如图") || strings.Contains(q.core, "下图")
	if (len(q.figures) == 0 && needsImage) || (!hasStem && strings.Contains(q.core, "如图所示")) {
		q.warn("未定位到配图，请核对原图")
	}
	for i := 0; i <= maxIndex; i++ {
		v := values[i]
		if (v == "" && !figureOptions[i]) || strings.Contains(v, "[UNK]") {
			q.warn("选项 " + string(rune('A'+i)) + " 缺失或不清晰，请核对")
		}
		q.options = append(q.options, v)
	}

	if choice || maxIndex >= 0 {
		if multi {
			q.kind = "multiple"
		}
		if q.kind != "single" && q.kind != "multiple" {
			q.kind = "single"
			q.warn("请核对单选或多选")
		}
		if len(q.options) < 2 {
			q.warn("选择题选项不完整，请核对原图")
		}
	} else if q.kind != "solution" && q.kind != "fill" {
		if strings.Contains(q.core, "___") || strings.Contains(q.core, `\underline`) {
			q.kind = "fill"
		} else {
			q.kind = "solution"
		}
		if raw.QuestionType != "" || strings.Contains(q.core, "（ ）") || strings.Contains(q.core, "( )") {
			q.warn("题型不明确，请核对")
		}
	}
	return q
}

func normalizeImportedQuestions(result map[string]any) {
	rows, _ := result["questions"].([]any)
	for _, row := range rows {
		item, ok := row.(map[string]any)
		if !ok {
			continue
		}
		data, _ := json.Marshal(item)
		var raw ocrRawResult
		if json.Unmarshal(data, &raw) != nil {
			continue
		}
		q := normalizeRecognizedQuestion(raw)
		item["question_core"], item["question_type"], item["options"], item["figures"] = q.core, q.kind, q.options, q.figures
		if item["number"] == nil || item["number"] == "" {
			item["number"] = q.number
		}
		if len(q.warnings) > 0 {
			raw.UncertainParts = append(raw.UncertainParts, q.warnings...)
		}
		item["uncertain_parts"] = normalizeOCRUncertainParts(raw.UncertainParts)
	}
}
