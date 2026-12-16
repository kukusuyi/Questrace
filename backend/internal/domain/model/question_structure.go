package model

// Figure coordinates are relative to the full source image, even on a page
// containing several questions. Option is empty for a figure in the stem.
type Figure struct {
	QuarterTurns int           `json:"quarter_turns,omitempty"` // Clockwise rotation after cropping.
	Plot         *FunctionPlot `json:"plot,omitempty"`
	Type         string        `json:"type"`
	X            float64       `json:"x"`
	Y            float64       `json:"y"`
	Width        float64       `json:"width"`
	Height       float64       `json:"height"`
	Option       string        `json:"option,omitempty"`
	Labels       []string      `json:"labels,omitempty"`
	Description  string        `json:"description,omitempty"`
}

func (f Figure) Valid() bool {
	return f.QuarterTurns >= 0 && f.QuarterTurns <= 3 && (f.Plot == nil || f.Plot.Valid()) &&
		f.X >= 0 && f.Y >= 0 && f.Width > 0 && f.Height > 0 && f.X+f.Width <= 1.0001 && f.Y+f.Height <= 1.0001
}

type StudyRegion struct {
	Figures    []Figure `json:"figures,omitempty"`
	DocumentID int64    `json:"document_id"`
	Page       int      `json:"page"`
	FileID     int64    `json:"file_id"`
	X          float64  `json:"x"`
	Y          float64  `json:"y"`
	Width      float64  `json:"width"`
	Height     float64  `json:"height"`
}

type QuestionStructure struct {
	Type    string        `json:"question_type,omitempty"`
	Options []string      `json:"options,omitempty"`
	Regions []StudyRegion `json:"source_regions,omitempty"`
}

func (q QuestionStructure) Figures() []Figure {
	var result []Figure
	for _, r := range q.Regions {
		result = append(result, r.Figures...)
	}
	return result
}
