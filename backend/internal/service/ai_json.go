package service

import (
	"encoding/json"
	"errors"
	"io"
	"strings"
)

// parseAIJSON decodes an AI JSON response after removing optional Markdown
// fences, then normalizes literal line-break escapes in all string values.
func parseAIJSON(raw string, target any) error {
	cleaned := stripAIJSONMarkdown(raw)

	decoder := json.NewDecoder(strings.NewReader(cleaned))
	decoder.UseNumber()

	var value any
	if err := decoder.Decode(&value); err != nil {
		return err
	}
	var trailing any
	if err := decoder.Decode(&trailing); err != io.EOF {
		if err == nil {
			return errors.New("unexpected trailing JSON value")
		}
		return err
	}

	normalized, err := json.Marshal(normalizeAIJSONValue(value))
	if err != nil {
		return err
	}
	return json.Unmarshal(normalized, target)
}

func stripAIJSONMarkdown(raw string) string {
	cleaned := strings.TrimSpace(raw)
	cleaned = strings.TrimPrefix(cleaned, "```json")
	cleaned = strings.TrimPrefix(cleaned, "```")
	cleaned = strings.TrimSuffix(cleaned, "```")
	return strings.TrimSpace(cleaned)
}

func normalizeAIJSONValue(value any) any {
	switch v := value.(type) {
	case string:
		return normalizeAITextNewlines(v)
	case []any:
		for i := range v {
			v[i] = normalizeAIJSONValue(v[i])
		}
		return v
	case map[string]any:
		for key, item := range v {
			v[key] = normalizeAIJSONValue(item)
		}
		return v
	default:
		return value
	}
}

// normalizeAITextNewlines turns literal \n, \r\n and \r sequences left in
// decoded AI text into real line breaks. LaTeX commands such as \neq or \right
// and LaTeX line breaks (two backslashes) are preserved.
func normalizeAITextNewlines(content string) string {
	if !strings.ContainsRune(content, '\\') && !strings.ContainsRune(content, '\r') {
		return content
	}

	var builder strings.Builder
	builder.Grow(len(content))

	for i := 0; i < len(content); i++ {
		char := content[i]
		if char == '\r' {
			if i+1 < len(content) && content[i+1] == '\n' {
				i++
			}
			builder.WriteByte('\n')
			continue
		}
		if char != '\\' {
			builder.WriteByte(char)
			continue
		}

		next := byte(0)
		if i+1 < len(content) {
			next = content[i+1]
		}

		// Preserve LaTeX line breaks (\\\\) as a pair so the second backslash
		// is never mistaken for the start of an escaped newline.
		if next == '\\' {
			builder.WriteString(`\\`)
			i++
			continue
		}

		// Literal \r\n is a complete escape sequence and should become a line
		// break even when the next line begins with an English letter.
		if next == 'r' && i+3 < len(content) && content[i+2] == '\\' && content[i+3] == 'n' {
			builder.WriteByte('\n')
			i += 3
			continue
		}

		// \n or \r followed by a lowercase ASCII letter is a LaTeX command prefix
		// (for example \neq, \nu, \nabla, \not, \newline, \right, \rho, \rightarrow).
		if next == 'n' || next == 'r' {
			if i+2 >= len(content) || !isASCIILower(content[i+2]) {
				builder.WriteByte('\n')
				i++
				continue
			}
		}

		builder.WriteByte(char)
	}

	return builder.String()
}

func isASCIILower(b byte) bool {
	return b >= 'a' && b <= 'z'
}
