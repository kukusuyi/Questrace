package app

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"github.com/kukusuyi/Questrace/backend/internal/relay"
	"io"
	"math/rand/v2"
	"net/http"
	"sync"
	"sync/atomic"
	"time"
)

type cloud struct {
	installation string
	url          string
	grant        grant
	http         *http.Client
}

func newCloud(url string, g grant) *cloud {
	return &cloud{url: url, grant: g, http: &http.Client{Timeout: 60 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
}

var denied = errors.New("设备授权已撤销")
var authError = errors.New("身份验证失败")
var upstreamError = errors.New("云端同步失败")

func (c *cloud) call(ctx context.Context, path string, in, out any) error {
	b, err := json.Marshal(in)
	if err != nil {
		return err
	}
	compressed := len(b) > 1024 && (path == "push" || path == "write")
	if compressed {
		var buf bytes.Buffer
		gz, _ := gzip.NewWriterLevel(&buf, gzip.BestSpeed)
		gz.Write(b)
		gz.Close()
		b = buf.Bytes()
	}
	req, err := http.NewRequestWithContext(ctx, "POST", c.url+"/api/v1/sync/v1/"+path, bytes.NewReader(b))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if compressed {
		req.Header.Set("Content-Encoding", "gzip")
	}
	if c.installation != "" {
		req.Header.Set("X-Questrace-Installation", c.installation)
	}
	if c.grant.Token != "" {
		req.Header.Set("Authorization", "Device "+c.grant.Token)
		req.Header.Set("X-Questrace-Instance", c.grant.Instance)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case 403:
		return denied
	case 409:
		if path == "pull" {
			return denied
		}
		return upstreamError
	case 401:
		return authError
	case 200:
	default:
		return upstreamError
	}
	if target, ok := out.(*[]byte); ok {
		*target, err = io.ReadAll(io.LimitReader(resp.Body, relay.Chunk+1))
		return err
	}
	return json.NewDecoder(io.LimitReader(resp.Body, 64<<20)).Decode(out)
}

type replica struct {
	transfers              chan struct{}
	fetchLocks             [32]sync.Mutex
	renewing, closed       atomic.Bool
	sessionMu              sync.Mutex
	rt                     *LocalRuntime
	cloud                  *cloud
	ready, revoked, online atomic.Bool
	last                   atomic.Int64
	trigger                chan struct{}
	records, downloads     atomic.Pointer[syncProgress]
	downloadRetries        map[string]downloadRetry // owned by the background file worker
	pullMu                 sync.Mutex
	mu                     sync.Mutex
	locked                 lockedConfig
	worker                 *modelProcess
}

func newReplica(rt *LocalRuntime, d *Desktop) *replica {
	p := &replica{rt: rt, transfers: make(chan struct{}, 2), cloud: newCloud(d.state.URL, d.auth), trigger: make(chan struct{}, 1)}
	var ready bool
	rt.DB.QueryRow("SELECT ready FROM sync_node").Scan(&ready)
	p.ready.Store(ready)
	var last int64
	if rt.DB.QueryRow("SELECT v FROM sync_meta WHERE k='last'").Scan(&last) == nil {
		p.last.Store(last)
	}
	var encrypted string
	rt.DB.QueryRow("SELECT v FROM sync_meta WHERE k='models'").Scan(&encrypted)
	json.Unmarshal([]byte(encrypted), &p.locked)
	var revoked int
	rt.DB.QueryRow("SELECT count(*) FROM sync_meta WHERE k='revoked' AND v=?", digest(d.auth.Token)).Scan(&revoked)
	p.revoked.Store(revoked > 0)
	return p
}
func (p *replica) wake() {
	select {
	case p.trigger <- struct{}{}:
	default:
	}
}
func (p *replica) persistLocked(l lockedConfig) error {
	if len(l.Data) == 0 {
		return nil
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if l.Version == p.locked.Version {
		return nil
	}
	raw, _ := json.Marshal(l)
	if _, err := p.rt.DB.Exec("INSERT OR REPLACE INTO sync_meta VALUES('models',?)", string(raw)); err != nil {
		return err
	}
	p.locked = l
	if p.worker != nil {
		p.worker.close()
		p.worker = nil
	}
	return nil
}
func (p *replica) version() string { p.mu.Lock(); defer p.mu.Unlock(); return p.locked.Version }
func (p *replica) step(ctx context.Context, wait bool) error {
	p.pullMu.Lock()
	defer p.pullMu.Unlock()
	defer p.records.Store(nil)
	s := p.rt.store
	pulled, total := 0, 0
	for {
		q, err := s.Next()
		if err != nil {
			return err
		}
		q.Config = p.version()
		q.Wait = wait && !q.Snapshot && q.End == 0
		if !q.Wait {
			p.records.Store(&syncProgress{Phase: "pull", Done: pulled, Total: total})
		}
		var result pullResult
		if err = p.cloud.call(ctx, "pull", q, &result); err != nil {
			return err
		}
		if err = p.persistLocked(result.Config); err != nil {
			return err
		}
		page := result.Page
		if page.Snapshot || page.End != q.After || len(page.Changes) > 0 || q.End != 0 {
			pulled += len(page.Changes)
			if result.Total > 0 {
				total = result.Total
			}
			if !page.More {
				p.records.Store(&syncProgress{Phase: "apply", Done: pulled})
			}
			if err = s.Receive(page); err != nil {
				return err
			}
		}
		if !page.More && !page.Snapshot {
			break
		}
		if !page.More {
			pulled, total = 0, 0
		}
		wait = false
	}
	p.ready.Store(true)
	// Short burst window coalesces repeated mobile autosaves.
	if !wait {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(180 * time.Millisecond):
		}
	}
	pushed, queued := 0, 0
	for {
		batch, err := s.Outbox()
		if err != nil {
			return err
		}
		if len(batch) == 0 {
			break
		}
		if pushed == 0 {
			s.DB.QueryRowContext(ctx, "SELECT count(*) FROM sync_row WHERE dirty=1 AND conflict=0").Scan(&queued)
		}
		queued = max(queued, pushed+len(batch))
		p.records.Store(&syncProgress{Phase: "push", Done: pushed, Total: queued})
		if err = p.rt.files.Manifest(batch); err != nil {
			return err
		}
		for _, c := range batch {
			if c.Kind == "file_record" {
				var b relay.Blob
				if err = s.DB.QueryRow("SELECT object_key FROM file_record WHERE id=?", c.Key).Scan(&b.Key); err != nil {
					return err
				}
				b.Size = c.Size
				b.Digest = c.Digest
				var chunk []byte
				for b.Offset < b.Size {
					pos := b.Offset
					if err = p.cloud.call(ctx, "write", blobRequest{b, chunk}, &b.Offset); err != nil {
						return err
					}
					if b.Offset >= b.Size {
						break
					}
					if len(chunk) > 0 && b.Offset <= pos {
						return upstreamError
					}
					if chunk, err = p.rt.files.Read(b); err != nil {
						return err
					}
				}
			}
		}
		var a []relay.Ack
		if err = p.cloud.call(ctx, "push", batch, &a); err != nil {
			return err
		}
		if err = s.Confirm(batch, a); err != nil {
			return err
		}
		for _, v := range a {
			if v.Stale {
				p.wake()
				return nil
			}
		}
		pushed += len(batch)
	}
	if p.last.Load() == 0 || !wait {
		p.rt.DB.Exec("INSERT OR REPLACE INTO sync_meta VALUES('last',unixepoch())")
	}
	p.last.Store(time.Now().Unix())
	p.online.Store(true)
	return nil
}
func (p *replica) fetch(ctx context.Context, key string) error {
	select {
	case p.transfers <- struct{}{}:
	case <-ctx.Done():
		return ctx.Err()
	}
	defer func() { <-p.transfers }()
	if p.revoked.Load() {
		return denied
	}
	var b relay.Blob
	b.Key = key
	if err := p.rt.DB.QueryRow("SELECT digest,size FROM sync_blob WHERE path=?", key).Scan(&b.Digest, &b.Size); err != nil {
		return err
	}
	if len(b.Digest) == 0 {
		return upstreamError
	}
	lock := &p.fetchLocks[b.Digest[0]%32]
	lock.Lock()
	defer lock.Unlock()
	var err error
	if b.Offset, err = p.rt.files.Write(b, nil); err != nil {
		return err
	}
	for b.Offset < b.Size {
		var data []byte
		if err = p.cloud.call(ctx, "read", blobRequest{Blob: b}, &data); err != nil {
			return err
		}
		if len(data) == 0 {
			return io.ErrUnexpectedEOF
		}
		if b.Offset, err = p.rt.files.Write(b, data); err != nil {
			return err
		}
	}
	return nil
}
func (p *replica) run(ctx context.Context) {
	ctx, cancel := context.WithCancel(ctx)
	var wg sync.WaitGroup
	defer func() { p.closed.Store(true); cancel(); wg.Wait(); p.stopModels() }()
	wg.Add(3)
	go func() {
		defer wg.Done()
		for ctx.Err() == nil {
			if p.online.Load() && p.models() != nil {
				_ = p.vectors(ctx)
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(3 * time.Second):
			}
		}
	}()
	go func() {
		defer wg.Done()
		for ctx.Err() == nil {
			if p.online.Load() {
				p.downloadPending(ctx)
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(2 * time.Second):
			}
		}
	}()
	go func() {
		defer wg.Done()
		tick := time.NewTicker(time.Second)
		defer tick.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-tick.C:
				p.expire()
			}
		}
	}()
	delay := time.Second
	wait := false
	for ctx.Err() == nil && !p.revoked.Load() {
		work, stop := context.WithCancel(ctx)
		ch := make(chan error, 1)
		go func(wait bool) { ch <- p.step(work, wait) }(wait)
		var err error
		select {
		case <-ctx.Done():
			stop()
			<-ch
			return
		case <-p.trigger:
			if wait {
				stop()
			}
			err = <-ch
			wait = false
		case err = <-ch:
			wait = true
		}
		stop()
		if errors.Is(err, context.Canceled) {
			continue
		}
		if err == nil {
			delay = time.Second
			continue
		}
		p.online.Store(false)
		wait = false
		if errors.Is(err, denied) {
			p.revoked.Store(true)
			p.rt.DB.Exec("INSERT OR REPLACE INTO sync_meta VALUES('revoked',?)", digest(p.cloud.grant.Token))
			p.rt.DB.Exec("DELETE FROM sync_session")
			return
		}
		p.rt.logger.Warn("中转同步暂停", "error", err.Error())
		p.records.Store(&syncProgress{Phase: "retry"})
		select {
		case <-ctx.Done():
			return
		case <-p.trigger:
		case <-time.After(delay + rand.N(500*time.Millisecond)):
		}
		delay = min(delay*2, time.Minute)
	}
}
func (p *replica) counts(uid int64) map[string]any {
	var pending, conflicts, missing int
	p.rt.DB.QueryRow("SELECT count(*),coalesce(sum(conflict),0) FROM sync_row WHERE dirty=1 AND (?=0 OR owner=?)", uid, uid).Scan(&pending, &conflicts)
	p.rt.DB.QueryRow("SELECT count(*) FROM sync_blob b JOIN file_record f ON b.path=f.object_key WHERE present=0 AND (?=0 OR f.user_id=?)", uid, uid).Scan(&missing)
	return map[string]any{"pending": pending - conflicts, "conflicts": conflicts, "missing": missing, "last": p.last.Load(), "online": p.online.Load(), "revoked": p.revoked.Load(), "ready": p.ready.Load()}
}
