package relay

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestBlobRepairsCorruptTarget(t *testing.T) {
	f := Files{Root: t.TempDir(), DB: testStore(t, 1).DB}
	b := Blob{Key: "wrong-question/a.png", Digest: fmt.Sprintf("%x", sha256.Sum256([]byte("good"))), Size: 4}
	name := filepath.Join(f.Root, b.Key)
	if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(name, []byte("oops"), 0600); err != nil {
		t.Fatal(err)
	}
	// A second key may point to the same corrupt bytes via deduplication.
	const alias = "wrong-question/b.png"
	if err := os.Link(name, filepath.Join(f.Root, alias)); err != nil {
		t.Fatal(err)
	}
	if _, err := f.DB.Exec("INSERT INTO sync_blob VALUES(?,?,4,0),(?,?,4,1)", b.Key, b.Digest, alias, b.Digest); err != nil {
		t.Fatal(err)
	}
	if _, err := f.Describe(b.Key); !os.IsNotExist(err) {
		t.Fatalf("pending target advertised as verified: %v", err)
	}
	if pos, err := f.Write(b, nil); err != nil || pos != 0 {
		t.Fatalf("expected a fresh download, got %d, %v", pos, err)
	}
	matches, err := filepath.Glob(filepath.Join(f.Root, ".corrupt-*", "a.png"))
	if err != nil || len(matches) != 1 {
		t.Fatal("missing quarantined file", matches, err)
	}
	if raw, err := os.ReadFile(matches[0]); err != nil || string(raw) != "oops" {
		t.Fatal("lost original file", err)
	}
	if pos, err := f.Write(b, []byte("go")); err != nil || pos != 2 {
		t.Fatal(pos, err)
	}
	if _, err := os.Stat(name); !os.IsNotExist(err) {
		t.Fatal("partial file exposed", err)
	}
	if _, err := f.Read(b); err == nil {
		t.Fatal("partial file present")
	}
	if pos, err := f.Write(b, nil); err != nil || pos != 2 {
		t.Fatal("resume", pos, err)
	}
	b.Offset = 2
	if pos, err := f.Write(b, []byte("od")); err != nil || pos != b.Size {
		t.Fatal(pos, err)
	}
	b.Offset = 0
	if raw, err := f.Read(b); err != nil || string(raw) != "good" {
		t.Fatal("incorrect replacement", err)
	}
	b.Key = alias
	if _, err := f.Read(b); err == nil {
		t.Fatal("corrupt alias still available")
	}
	if pos, err := f.Write(b, nil); err != nil || pos != b.Size {
		t.Fatal("could not reuse verified replacement", pos, err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, ".part-"+b.Digest)); !os.IsNotExist(err) {
		t.Fatal("part not moved", err)
	}
}

func TestBlobRejectsConflictingUpload(t *testing.T) {
	f := Files{Root: t.TempDir(), DB: testStore(t, 0).DB}
	b := Blob{Key: "wrong-question/a.png", Digest: fmt.Sprintf("%x", sha256.Sum256([]byte("good"))), Size: 4}
	if _, err := f.Write(b, []byte("good")); err != nil {
		t.Fatal(err)
	}
	other := b
	other.Digest = fmt.Sprintf("%x", sha256.Sum256([]byte("oops")))
	if _, err := f.Write(other, []byte("oops")); err == nil {
		t.Fatal("accepted conflicting upload")
	}
	if raw, err := f.Read(b); err != nil || string(raw) != "good" {
		t.Fatal("changed original", err)
	}
}

func TestBlobResetsStalePart(t *testing.T) {
	f := Files{Root: t.TempDir(), DB: testStore(t, 1).DB}
	b := Blob{Key: "wrong-question/a.png", Digest: fmt.Sprintf("%x", sha256.Sum256([]byte("good"))), Size: 4}
	for _, data := range []string{"oops", "oversized"} {
		if err := os.WriteFile(filepath.Join(f.Root, ".part-"+b.Digest), []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		if pos, err := f.Write(b, nil); err != nil || pos != 0 {
			t.Fatal("did not reset stale part", pos, err)
		}
	}
	if pos, err := f.Write(b, []byte("good")); err != nil || pos != b.Size {
		t.Fatal("could not recover", pos, err)
	}
}
