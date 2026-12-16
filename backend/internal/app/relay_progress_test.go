package app

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

type progressLink func(*http.Request) (*http.Response, error)

func (f progressLink) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestRelaySyncProgress(t *testing.T) {
	ctx := context.Background()
	up := newTestRuntime(t)
	setupAndLogin(t, up)
	const addTags = `WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<201)
	INSERT INTO tag(id,user_id,tag_type,tag_name)
	SELECT i*4096+(SELECT slot FROM sync_node),1,'method',? || i FROM n`
	if _, err := up.DB.Exec(addTags, "cloud"); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(up.Config().File.Root, "wrong-question"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(up.Config().File.Root, "wrong-question/a.png"), []byte("x"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := up.DB.Exec(`INSERT INTO file_record(user_id,bucket_name,object_key,file_name,file_url,file_size)
		VALUES(1,'','wrong-question/a.png','a','/api/v1/files/content/wrong-question/a.png',1)`); err != nil {
		t.Fatal(err)
	}

	var p *replica
	var observed []syncProgress
	offline := false
	c := newCloud("https://cloud.test", grant{})
	c.http.Transport = progressLink(func(r *http.Request) (*http.Response, error) {
		if p != nil {
			observed = append(observed, p.progress())
		}
		if offline {
			return nil, errors.New("offline")
		}
		w := httptest.NewRecorder()
		up.ServeHTTP(w, r)
		return w.Result(), nil
	})
	var g grant
	if err := c.call(ctx, "enroll", credential{"owner", "password123", "mac"}, &g); err != nil {
		t.Fatal(err)
	}
	rt := newTestRuntime(t)
	if err := rt.AttachDesktop(&Desktop{state: modeState{Mode: "relay", URL: c.url, Instance: g.Instance}, auth: g}); err != nil {
		t.Fatal(err)
	}
	p = rt.replica
	p.cloud.http = c.http
	if err := p.step(ctx, false); err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(observed, syncProgress{Phase: "pull", Done: 200, Total: 203}) {
		t.Fatalf("missing snapshot progress: %+v", observed)
	}
	if _, err := rt.DB.Exec(addTags, "desktop"); err != nil {
		t.Fatal(err)
	}
	if err := p.step(ctx, false); err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(observed, syncProgress{Phase: "push", Done: 200, Total: 201}) {
		t.Fatalf("missing push progress: %+v", observed)
	}

	offline = true
	p.downloadPending(ctx)
	if p.progress().Phase != "retry" {
		t.Fatal("failed download did not show retry")
	}
	const key = "wrong-question/a.png"
	retry := p.downloadRetries[key]
	if retry.delay <= 0 || retry.next.Before(time.Now()) {
		t.Fatalf("missing retry deadline: %+v", retry)
	}
	calls := len(observed)
	p.downloadPending(ctx)
	if len(observed) != calls || p.progress().Phase != "retry" {
		t.Fatal("retried before deadline")
	}
	// A second failure must not block a later file. Simulate a valid
	// download interrupted after rename but before the DB update.
	const second = "wrong-question/b.png"
	if err := os.WriteFile(filepath.Join(rt.files.Root, second), []byte("b"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := rt.DB.Exec("INSERT INTO sync_blob VALUES(?,?,1,0)", second, digest("b")); err != nil {
		t.Fatal(err)
	}
	retry.next = time.Time{}
	p.downloadRetries[key] = retry
	p.downloadPending(ctx)
	if _, err := rt.files.Describe(second); err != nil || p.downloadRetries[key].delay != 2*retry.delay {
		t.Fatal("failed file blocked queue or backoff did not grow", err, p.downloadRetries)
	}
	offline = false
	p.downloadRetries[key] = retry
	p.downloadPending(ctx)
	if !slices.Contains(observed, syncProgress{Phase: "download", Total: 1}) || p.progress().Phase != "idle" || len(p.downloadRetries) != 0 {
		t.Fatalf("download not tracked: %+v", observed)
	}
	offline = true
	if err := p.step(ctx, true); err == nil || observed[len(observed)-1].Phase != "idle" {
		t.Fatal("idle long poll reported active work")
	}

	offline = false
	defer p.stopModels()
	code, result := request(t, rt, "POST", "https://desktop/api/v1/auth/login", "", map[string]string{"username": "owner", "password": "password123"})
	if code != 200 {
		t.Fatal(result)
	}
	token := result["data"].(map[string]any)["token"].(string)
	status := func(method string) map[string]any {
		t.Helper()
		code, result := request(t, rt, method, "https://desktop/api/v1/relay/status", token, nil)
		if code != 200 {
			t.Fatal(result)
		}
		return result["data"].(map[string]any)["progress"].(map[string]any)
	}
	if got := status("POST"); got["phase"] != "pull" {
		t.Fatalf("missing feedback on manual sync: %v", got)
	}
	p.records.Store(&syncProgress{Phase: "push", Done: 5, Total: 10})
	if got := status("GET"); got["phase"] != "push" || got["done"] != float64(0) || got["total"] != float64(0) {
		t.Fatalf("LAN client received global counts: %v", got)
	}
}
