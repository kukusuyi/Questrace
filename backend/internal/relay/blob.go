package relay

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"regexp"
	"sync"
)

const Chunk = 1024 * 1024

var keyPattern = regexp.MustCompile(`^wrong-question/[a-zA-Z0-9_.-]+$`)
var digestPattern = regexp.MustCompile(`^[a-f0-9]{64}$`)

func validKey(v any) bool {
	k, ok := v.(string)
	return ok && keyPattern.MatchString(k) && filepath.IsLocal(k) && filepath.Base(k) != "." && filepath.Base(k) != ".."
}

type Blob struct {
	Key, Digest  string
	Size, Offset int64
}
type Files struct {
	Root string
	DB   *sql.DB
	mu   sync.Mutex
}

func hashFile(name string) (string, int64, error) {
	f, err := os.Open(name)
	if err != nil {
		return "", 0, err
	}
	defer f.Close()
	h := sha256.New()
	n, err := io.Copy(h, f)
	return hex.EncodeToString(h.Sum(nil)), n, err
}
func (f *Files) Describe(key string) (Blob, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	b := Blob{Key: key}
	if !validKey(key) {
		return b, errPatch
	}
	var present bool
	err := f.DB.QueryRow("SELECT digest,size,present FROM sync_blob WHERE path=?", key).Scan(&b.Digest, &b.Size, &present)
	if err == nil && !present {
		// Never promote unverified local bytes over a pending manifest.
		return b, os.ErrNotExist
	}
	if err == sql.ErrNoRows {
		b.Digest, b.Size, err = hashFile(filepath.Join(f.Root, key))
		if err == nil {
			_, err = f.DB.Exec("INSERT INTO sync_blob VALUES(?,?,?,1)", key, b.Digest, b.Size)
		}
	}
	return b, err
}
func (f *Files) Manifest(list []Change) error {
	for i, c := range list {
		if c.Kind != "file_record" {
			continue
		}
		var key string
		if err := f.DB.QueryRow("SELECT object_key FROM file_record WHERE id=?", c.Key).Scan(&key); err != nil {
			return err
		}
		b, err := f.Describe(key)
		if err != nil {
			return err
		}
		list[i].Digest = b.Digest
		list[i].Size = b.Size
	}
	return nil
}
func (f *Files) Read(b Blob) ([]byte, error) {
	if !validKey(b.Key) || b.Offset < 0 {
		return nil, errPatch
	}
	var n int
	if f.DB.QueryRow("SELECT count(*) FROM sync_blob WHERE path=? AND digest=? AND present=1", b.Key, b.Digest).Scan(&n) != nil || n != 1 {
		return nil, errPatch
	}
	file, err := os.Open(filepath.Join(f.Root, b.Key))
	if err != nil {
		return nil, err
	}
	defer file.Close()
	return io.ReadAll(io.NewSectionReader(file, b.Offset, Chunk))
}

// A nil chunk asks for the next missing offset. Only fully verified files
// are exposed to business handlers.
func (f *Files) Write(b Blob, data []byte) (int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if !digestPattern.MatchString(b.Digest) || !validKey(b.Key) || b.Size <= 0 || b.Size > 96*Chunk || len(data) > Chunk {
		return 0, errPatch
	}
	name := filepath.Join(f.Root, b.Key)
	if err := os.MkdirAll(filepath.Dir(name), 0700); err != nil {
		return 0, err
	}
	ready, err := f.prepareTarget(b, name)
	if err != nil {
		return 0, err
	}
	if !ready && len(data) == 0 {
		ready, err = f.linkVerified(b, name)
		if err != nil {
			return 0, err
		}
	}
	if !ready {
		offset, err := writePart(b, data, filepath.Join(f.Root, ".part-"+b.Digest), name)
		if err != nil || offset < b.Size {
			return offset, err
		}
	}
	_, err = f.DB.Exec("INSERT OR REPLACE INTO sync_blob VALUES(?,?,?,1)", b.Key, b.Digest, b.Size)
	return b.Size, err
}

func (f *Files) prepareTarget(b Blob, name string) (bool, error) {
	// Cloud uploads also use Write. Only a trusted local manifest can
	// authorize replacing bytes at an existing key.
	var digest string
	var size int64
	var present bool
	err := f.DB.QueryRow("SELECT digest,size,present FROM sync_blob WHERE path=?", b.Key).Scan(&digest, &size, &present)
	known := err == nil
	if !known && err != sql.ErrNoRows {
		return false, err
	}
	if known && (digest != b.Digest || size != b.Size) {
		return false, errors.New("文件内容冲突")
	}
	st, err := os.Lstat(name)
	if err != nil && !os.IsNotExist(err) {
		return false, err
	}
	if st != nil {
		if !st.Mode().IsRegular() {
			return false, errPatch
		}
		hash, n, e := hashFile(name)
		if e != nil {
			return false, e
		}
		if hash == b.Digest && n == b.Size {
			return true, nil
		}
		if !known {
			return false, errors.New("文件内容冲突")
		}
	}
	if present {
		if _, err = f.DB.Exec("UPDATE sync_blob SET present=0 WHERE path=?", b.Key); err != nil {
			return false, err
		}
	}
	if st != nil {
		dir, e := os.MkdirTemp(f.Root, ".corrupt-")
		if e != nil {
			return false, e
		}
		if e = os.Rename(name, filepath.Join(dir, filepath.Base(name))); e != nil {
			os.Remove(dir)
			return false, e
		}
		slog.Warn("已隔离损坏的中转附件", "path", b.Key, "quarantine", filepath.Base(dir))
	}
	return false, nil
}

func (f *Files) linkVerified(b Blob, name string) (bool, error) {
	var existing string
	err := f.DB.QueryRow("SELECT path FROM sync_blob WHERE digest=? AND size=? AND present=1 LIMIT 1", b.Digest, b.Size).Scan(&existing)
	if err == sql.ErrNoRows {
		return false, nil
	}
	if err != nil || !validKey(existing) {
		return false, err
	}
	// Another key may share the corrupt inode. Queue it for repair too.
	source := filepath.Join(f.Root, existing)
	if st, err := os.Lstat(source); err != nil || !st.Mode().IsRegular() {
		return false, nil
	}
	hash, n, err := hashFile(source)
	if err != nil {
		return false, nil
	}
	if hash != b.Digest || n != b.Size {
		_, err = f.DB.Exec("UPDATE sync_blob SET present=0 WHERE path=?", existing)
		return false, err
	}
	return os.Link(source, name) == nil, nil
}

func writePart(b Blob, data []byte, part, name string) (int64, error) {
	var offset int64
	if st, e := os.Lstat(part); e == nil {
		if !st.Mode().IsRegular() {
			return 0, errPatch
		}
		offset = st.Size()
		if offset > b.Size {
			if err := os.Remove(part); err != nil {
				return 0, err
			}
			offset = 0
		}
	} else if !os.IsNotExist(e) {
		return 0, e
	}
	if offset < b.Size && (offset != b.Offset || len(data) == 0) {
		return offset, nil
	}
	if offset+int64(len(data)) > b.Size {
		return 0, errPatch
	}
	out, err := os.OpenFile(part, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		return 0, err
	}
	_, err = out.Write(data)
	if err == nil {
		err = out.Sync()
	}
	out.Close()
	if err != nil {
		return 0, err
	}
	offset += int64(len(data))
	if offset < b.Size {
		return offset, nil
	}
	hash, size, err := hashFile(part)
	if err != nil {
		return 0, err
	}
	if hash != b.Digest || size != b.Size {
		if err := os.Remove(part); err != nil {
			return 0, err
		}
		if len(data) == 0 {
			return 0, nil
		}
		return 0, errors.New("文件完整性校验失败")
	}
	if err = os.Rename(part, name); err != nil {
		return 0, err
	}
	return b.Size, nil
}
