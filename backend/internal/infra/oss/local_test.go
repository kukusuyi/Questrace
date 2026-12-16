package oss

import (
	"context"
	"io"
	"testing"
)

type zeroSource struct{}

func (zeroSource) Read(p []byte) (int, error) { clear(p); return len(p), nil }
func TestLocalStoreDocumentLimitDoesNotRestrictPDFToImageLimit(t *testing.T) {
	store := LocalStore{Root: t.TempDir()}
	for _, test := range []struct {
		mime, key string
		valid     bool
	}{{"application/pdf", "document/source.pdf", true}, {"image/png", "image/large.png", false}} {
		_, err := store.Upload(context.Background(), test.key, io.LimitReader(zeroSource{}, 21<<20), 21<<20, test.mime)
		if (err == nil) != test.valid {
			t.Fatalf("%s: %v", test.mime, err)
		}
	}
}
