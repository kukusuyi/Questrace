package app

import (
	"bufio"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"time"
)

type workerInput struct {
	Dir, Secret, Context string
	Key, Data            []byte
}
type modelProcess struct {
	cmd    *exec.Cmd
	proxy  http.Handler
	meta   settings
	expiry time.Time
}

// The key travels through a private pipe, never argv, the renderer or settings.json.
func RunModels() error {
	var in workerInput
	if err := json.NewDecoder(os.Stdin).Decode(&in); err != nil {
		return err
	}
	go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	raw, err := seal(in.Key, in.Context, in.Data, true)
	clear(in.Key)
	if err != nil {
		return err
	}
	var v settings
	if err = json.Unmarshal(raw, &v); err != nil {
		return err
	}
	clear(raw)
	b, err := os.ReadFile(in.Dir + "/settings.json")
	if err != nil {
		return err
	}
	var cfg config.Config
	if err = json.Unmarshal(b, &cfg); err != nil {
		return err
	}
	cfg.DataDir = in.Dir
	cfg.File.Root = in.Dir + "/files"
	cfg.File.StorageProvider = "local"
	cfg.Models = v.Models
	cfg.ImageOcr = v.OCR
	cfg.EmbeddingModel = v.Embedding
	db, err := sqlite.Open(in.Dir)
	if err != nil {
		return err
	}
	defer db.Close()
	handler, err := BuildHTTPHandler(cfg, slog.New(slog.NewTextHandler(io.Discard, nil)), db)
	if err != nil {
		return err
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	for i := range v.Models {
		if v.Models[i].APIKey != "" {
			v.Models[i].APIKey = "__KEEP__"
		}
	}
	if v.Embedding.APIKey != "" {
		v.Embedding.APIKey = "__KEEP__"
	}
	if v.OCR.APIKey != "" {
		v.OCR.APIKey = "__KEEP__"
	}
	json.NewEncoder(os.Stdout).Encode(struct {
		Addr string
		Meta settings
	}{l.Addr().String(), v})
	return http.Serve(l, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Worker")), []byte(in.Secret)) != 1 || !modelPath(r.URL.Path) {
			http.NotFound(w, r)
			return
		}
		handler.ServeHTTP(w, r)
	}))
}
func modelPath(path string) bool {
	return strings.HasPrefix(path, "/api/v1/ai/") && !strings.HasPrefix(path, "/api/v1/ai/chapters") || path == "/api/v1/ocr/wrong-question-json" || strings.HasSuffix(path, "/similar") || strings.HasSuffix(path, "/similar-by-json")
}
func (m *modelProcess) close() {
	if m != nil {
		m.cmd.Process.Kill()
		m.cmd.Wait()
	}
}
func (p *replica) startModels(u cloudLogin) error {
	defer clear(u.Key)
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed.Load() || p.revoked.Load() || p.locked.Version != u.Encrypted.Version {
		return denied
	}
	if p.worker != nil {
		updated := *p.worker
		updated.expiry = time.Now().Add(15 * time.Minute)
		p.worker = &updated
		return nil
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	cmd := exec.Command(exe, "--model-worker")
	input, err := cmd.StdinPipe()
	if err != nil {
		return err
	}
	output, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err = cmd.Start(); err != nil {
		return err
	}
	m := &modelProcess{cmd: cmd, expiry: time.Now().Add(15 * time.Minute)}
	secret := config.RandomSecret()
	g := p.cloud.grant
	if err = json.NewEncoder(input).Encode(workerInput{p.rt.Config().DataDir, secret, modelContext(g.Instance, g.Slot, p.locked.Version), u.Key, p.locked.Data}); err != nil {
		m.close()
		return err
	}
	var reply struct {
		Addr string
		Meta settings
	}
	timer := time.AfterFunc(10*time.Second, func() { cmd.Process.Kill() })
	defer timer.Stop()
	if json.NewDecoder(bufio.NewReader(output)).Decode(&reply) != nil || !strings.HasPrefix(reply.Addr, "127.0.0.1:") {
		m.close()
		return errors.New("模型进程启动失败")
	}
	target, _ := url.Parse("http://" + reply.Addr)
	m.meta = reply.Meta
	emb := reply.Meta.Embedding
	model := emb.ProviderType + "|" + strings.TrimRight(emb.BaseURL, "/") + "|" + emb.Model
	p.rt.DB.Exec("UPDATE vector_job SET revision=revision+1,status='pending',next_attempt=0 WHERE question_id IN (SELECT question_id FROM local_vector WHERE model<>?)", model)
	m.proxy = &httputil.ReverseProxy{Rewrite: func(r *httputil.ProxyRequest) { r.SetURL(target); r.Out.Header.Set("X-Worker", secret) }}
	p.worker = m
	return nil
}
func (p *replica) stopModels() { p.mu.Lock(); defer p.mu.Unlock(); p.worker.close(); p.worker = nil }
func (p *replica) expire() {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.worker == nil {
		return
	}
	var n int
	if p.rt.DB.QueryRow("SELECT count(*) FROM sync_session WHERE expires>unixepoch()").Scan(&n) != nil || n == 0 || time.Now().After(p.worker.expiry) {
		p.worker.close()
		p.worker = nil
	}
}
func (p *replica) models() *modelProcess { p.mu.Lock(); defer p.mu.Unlock(); return p.worker }
