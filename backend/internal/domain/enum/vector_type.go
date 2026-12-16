package enum

type VectorType string

const (
	// VectorTypeKnowledge recalls questions by knowledge point, method and
	// problem type through structured tags. It does not use embeddings.
	VectorTypeKnowledge VectorType = "knowledge"
	// VectorTypeMistake recalls questions by the embedding of the mistake
	// summary only.
	VectorTypeMistake VectorType = "mistake"

	// legacyVectorTypeSemantic is accepted from older clients but normalized
	// to VectorTypeKnowledge. Semantic question vectors are no longer built or
	// searched.
	legacyVectorTypeSemantic = "semantic"
)

func IsValidVectorType(value string) bool {
	switch VectorType(value) {
	case VectorTypeKnowledge, VectorTypeMistake, legacyVectorTypeSemantic:
		return true
	default:
		return false
	}
}

// NormalizeVectorType maps the empty default and the legacy semantic input to
// knowledge recall. Callers must still validate unknown non-empty values.
func NormalizeVectorType(value string) VectorType {
	if value == "" || value == legacyVectorTypeSemantic {
		return VectorTypeKnowledge
	}
	return VectorType(value)
}
