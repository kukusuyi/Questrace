package searchtext

import (
	"regexp"
	"strings"
	"unicode"
)

var spacing = regexp.MustCompile(`\\(?:left|right|quad|qquad|displaystyle|textstyle)\b|\\[,;!: ]`)

// Normalize removes presentation only, retaining mathematical operators.
func Normalize(s string) string {
	s = spacing.ReplaceAllString(strings.ToLower(s), "")
	return strings.Map(func(r rune) rune {
		if unicode.IsSpace(r) || strings.ContainsRune(`\{}$`, r) {
			return -1
		}
		return r
	}, s)
}

var formulaSymbols = strings.NewReplacer("−", "-", "－", "-", `\cdot`, "·", "⋅", "·")
var simpleTrigArgument = regexp.MustCompile(`(cos|sin|tan|cot)\(([0-9]*[a-z])\)`)

// NormalizeFormula keeps grouping for expressions such as cos(x+y).
func NormalizeFormula(s string) string {
	s = Normalize(formulaSymbols.Replace(s))
	return simpleTrigArgument.ReplaceAllString(s, "$1$2")
}
