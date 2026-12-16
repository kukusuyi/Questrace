package model

import (
	"math"
	"regexp"
)

// FunctionPlot describes a sketch, never an exact analytic expression.
// Each segment starts a new path so a jump cannot become a vertical line.
type FunctionPlot struct {
	YLabel   string      `json:"y_label,omitempty"`
	XTicks   []float64   `json:"x_ticks"`
	YTicks   []float64   `json:"y_ticks"`
	Segments [][]float64 `json:"segments"`
	Guides   [][]float64 `json:"guides,omitempty"`
	Open     [][]float64 `json:"open,omitempty"`
	Closed   [][]float64 `json:"closed,omitempty"`
}

var axisLabel = regexp.MustCompile(`^[a-zA-Z0-9()']{0,10}$`)

func (p *FunctionPlot) Valid() bool {
	if p == nil || !axisLabel.MatchString(p.YLabel) || p.XTicks == nil || p.YTicks == nil || len(p.Segments) == 0 {
		return false
	}
	valid := func(row []float64) bool {
		if len(row) > 16 {
			return false
		}
		for _, n := range row {
			if math.IsNaN(n) || math.Abs(n) > 1e6 {
				return false
			}
		}
		return true
	}
	if !valid(p.XTicks) || !valid(p.YTicks) {
		return false
	}
	for i, rows := range [][][]float64{p.Segments, p.Guides, p.Open, p.Closed} {
		if len(rows) > 64 {
			return false
		}
		for _, row := range rows {
			if !valid(row) || len(row) != [...]int{4, 4, 2, 2}[i] && !(i == 0 && len(row) == 8) {
				return false
			}
		}
	}
	return true
}
