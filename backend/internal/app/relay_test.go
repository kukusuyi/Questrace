package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/relay"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

func TestMain(m *testing.M) {
	if len(os.Args) == 2 && os.Args[1] == "--model-worker" {
		if RunModels() != nil {
			os.Exit(2)
		}
		return
	}
	os.Exit(m.Run())
}
func TestDesktopLifecycle(t *testing.T) {
	key := config.RandomSecret()
	dir := t.TempDir()
	d, _, err := LoadDesktop(dir, key)
	if err != nil || d.state.Mode != "choose" {
		t.Fatal(err)
	}
	for _, name := range []string{"notebook.db", "questrace.db", "settings.json", "files"} {
		root := t.TempDir()
		path := filepath.Join(root, name)
		os.WriteFile(path, []byte("untouched"), 0600)
		d, base, err := LoadDesktop(root, key)
		if err != nil || !d.state.Intro || d.Relay() || base != root || d.state.Mode != "independent" {
			t.Fatal(name, err)
		}
		m := modeState{Mode: "relay", Instance: config.RandomSecret()[:32], URL: "https://cloud.invalid"}
		auth := grant{Token: config.RandomSecret(), Instance: m.Instance, Slot: 1}
		b, _ := json.Marshal(auth)
		m.Secret, err = seal(d.master, m.Instance+"@"+m.URL, b, false)
		if err != nil || d.save(m) != nil {
			t.Fatal(err)
		}
		if _, _, err = LoadDesktop(root, config.RandomSecret()); err == nil {
			t.Fatal("unwrapped key with wrong secret")
		}
		d, active, err := LoadDesktop(root, key)
		if err != nil || !d.Relay() || active == root || d.auth != auth {
			t.Fatal(err)
		}
		cert, err := d.Certificate()
		if err != nil || len(cert.Certificate) != 1 || len(d.PairCode) != 16 {
			t.Fatal(err)
		}
		if err = d.save(modeState{Mode: "independent"}); err != nil {
			t.Fatal(err)
		}
		raw, _ := os.ReadFile(path)
		if string(raw) != "untouched" {
			t.Fatal("overwrote independent data")
		}
	}
}
func TestRelayEndToEnd(t *testing.T) {
	ctx := context.Background()
	cloudRT := newTestRuntime(t)
	admin := setupAndLogin(t, cloudRT)
	cloudRT.cfg.ImageOcr.APIKey = "not-a-real-key-123"
	code, res := request(t, cloudRT, "POST", "/api/v1/admin/users", admin, map[string]string{"username": "other", "password": "password123", "email": "other@test.local", "education_stage": "university"})
	if code != 200 {
		t.Fatal(res)
	}
	server := httptest.NewTLSServer(cloudRT)
	defer server.Close()
	c := newCloud(server.URL, grant{})
	c.http = server.Client()
	var g grant
	if c.call(ctx, "enroll", credential{"other", "password123", "bad"}, &g) == nil {
		t.Fatal("nonadmin enrollment")
	}
	if err := c.call(ctx, "enroll", credential{"owner", "password123", "mac"}, &g); err != nil {
		t.Fatal(err)
	}
	desktop := newTestRuntime(t)
	d := &Desktop{state: modeState{Mode: "relay", URL: server.URL, Instance: g.Instance}, auth: g}
	if err := desktop.AttachDesktop(d); err != nil {
		t.Fatal(err)
	}
	p := desktop.replica
	p.cloud.http = server.Client()
	defer p.stopModels()
	if err := p.step(ctx, false); err != nil {
		t.Fatal(err)
	}
	if p.models() != nil {
		t.Fatal("unexpected unlocked models")
	}
	var n int
	if desktop.DB.QueryRow("SELECT count(*) FROM user WHERE password_hash IS NULL").Scan(&n) != nil || n != 2 {
		t.Fatal("credential leak", n)
	}
	var sealed string
	desktop.DB.QueryRow("SELECT v FROM sync_meta WHERE k='models'").Scan(&sealed)
	if sealed == "" || strings.Contains(sealed, cloudRT.cfg.ImageOcr.APIKey) {
		t.Fatal("invalid key storage")
	}
	post := func(method, path, token string, body any) (int, map[string]any) {
		raw, _ := json.Marshal(body)
		req := httptest.NewRequest(method, "https://desktop"+path, bytes.NewReader(raw))
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		desktop.ServeHTTP(w, req)
		if strings.Contains(w.Body.String(), cloudRT.cfg.ImageOcr.APIKey) {
			t.Fatal("leaked key")
		}
		var result map[string]any
		json.Unmarshal(w.Body.Bytes(), &result)
		return w.Code, result
	}
	code, res = post("POST", "/api/v1/auth/login", "", map[string]string{"username": "owner", "password": "password123"})
	if code != 200 || p.models() == nil {
		t.Fatal("login", code, res)
	}
	token := res["data"].(map[string]any)["token"].(string)
	if code, res = post("GET", "/api/v1/admin/settings", token, nil); code != 200 {
		t.Fatal(code, res)
	}
	// Simulate a slow upstream, while exercising the ordinary LAN API.
	slow := *server.Client()
	slow.Transport = delayedLink{server.Client().Transport}
	p.cloud.http = &slow
	syncing := make(chan error, 1)
	go func() { syncing <- p.step(ctx, false) }()
	var times []time.Duration
	for i := 0; i < 41; i++ {
		start := time.Now()
		stage := "highschool"
		if i%2 == 1 {
			stage = "university"
		}
		if code, res = post("PUT", "/api/v1/users/me", token, map[string]string{"education_stage": stage}); code != 200 {
			t.Fatal(code, res)
		}
		times = append(times, time.Since(start))
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	if times[38] > 200*time.Millisecond {
		t.Fatal("LAN write waited for upstream", times[38])
	}
	t.Log("local handler P95", times[38])
	if err := <-syncing; err != nil {
		t.Fatal(err)
	}
	p.cloud.http = server.Client()
	if code, res = post("GET", "/api/v1/ai/model-providers", token, nil); code != 200 {
		t.Fatal("model proxy", code, res)
	}

	if _, err := repository.NewSQLiteTagRepository(desktop.DB).Ensure(1, "method", "inverse"); err != nil {
		t.Fatal(err)
	}
	if _, err := desktop.DB.Exec("INSERT INTO wrong_question(id,user_id,subject,question_core,semantic_summary)VALUES(4097,1,'math','a+b','')"); err != nil {
		t.Fatal(err)
	}
	b := bytes.Repeat([]byte("0123456789"), 120000)
	key := "wrong-question/test.png"
	if err := os.MkdirAll(filepath.Join(desktop.Config().File.Root, "wrong-question"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(desktop.Config().File.Root, key), b, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := desktop.DB.Exec("INSERT INTO file_record(id,user_id,bucket_name,object_key,file_name,file_url,file_size)VALUES(4097,1,'',?,'test',?,?)", key, "/api/v1/files/content/"+key, len(b)); err != nil {
		t.Fatal(err)
	}
	if err := p.step(ctx, false); err != nil {
		t.Fatal("upload", err)
	}
	if err := p.step(ctx, false); err != nil {
		t.Fatal("followup", err)
	}
	if cloudRT.DB.QueryRow("SELECT count(*) FROM user WHERE education_stage='highschool'").Scan(&n) != nil || n != 1 {
		t.Fatal("missing profile")
	}
	data, err := os.ReadFile(filepath.Join(cloudRT.Config().File.Root, key))
	if err != nil || !bytes.Equal(data, b) {
		t.Fatal("missing blob", err)
	}
	if err := desktop.DB.QueryRow("SELECT count(*) FROM sync_row WHERE dirty=1").Scan(&n); err != nil || n != 0 {
		t.Fatal(n, err)
	}
	if code, _ = post("POST", "/api/v1/auth/logout", token, nil); code != 200 || p.models() != nil {
		t.Fatal("not locked")
	}
	if code, _ = post("GET", "/api/v1/users/me", token, nil); code != 401 {
		t.Fatal("session reused", code)
	}
	if code, _ = request(t, cloudRT, "POST", "/api/v1/admin/relay/devices", admin, map[string]int{"slot": g.Slot}); code != 200 {
		t.Fatal(code)
	}
	if !errors.Is(p.cloud.call(ctx, "pull", relay.Query{}, &pullResult{}), denied) {
		t.Fatal("revoked device accepted")
	}
}

// 500 ms latency plus 1 Mbit/s request serialization time.
type delayedLink struct{ base http.RoundTripper }

func (d delayedLink) RoundTrip(r *http.Request) (*http.Response, error) {
	select {
	case <-r.Context().Done():
		return nil, r.Context().Err()
	case <-time.After(500*time.Millisecond + time.Duration(r.ContentLength)*8*time.Microsecond):
		return d.base.RoundTrip(r)
	}
}
