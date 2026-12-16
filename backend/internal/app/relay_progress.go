package app

import (
	"context"
	"database/sql"
	"time"
)

// Counts are per phase. Total is zero for indeterminate work, including
// pulls from older servers which do not provide a page total.
type syncProgress struct {
	Phase string `json:"phase"`
	Done  int    `json:"done"`
	Total int    `json:"total"`
}

// The record loop and the background file worker run independently. Idle
// long polls leave the file worker's progress visible.
func (p *replica) progress() syncProgress {
	if v := p.records.Load(); v != nil {
		return *v
	}
	if v := p.downloads.Load(); v != nil {
		return *v
	}
	return syncProgress{Phase: "idle"}
}

type downloadRetry struct {
	next  time.Time
	delay time.Duration
}

func (p *replica) downloadPending(ctx context.Context) {
	total, done := 0, 0
	// Keep only retries still pending. An on-demand fetch can finish a
	// download between passes, even during the background backoff.
	retries := make(map[string]downloadRetry)
	var after int64
	for p.online.Load() && ctx.Err() == nil {
		var path string
		// Resume the scan after each file instead of re-scanning all the
		// finished files each time a large snapshot is downloaded.
		err := p.rt.DB.QueryRowContext(ctx, "SELECT rowid,path FROM sync_blob WHERE rowid>? AND present=0 ORDER BY rowid LIMIT 1", after).Scan(&after, &path)
		if err == sql.ErrNoRows {
			p.downloadRetries = retries
			break
		}
		if err != nil {
			if ctx.Err() == nil {
				p.rt.logger.Warn("读取待下载附件失败", "error", err)
				p.downloads.Store(&syncProgress{Phase: "retry"})
			}
			return
		}
		retry := p.downloadRetries[path]
		if time.Now().Before(retry.next) {
			retries[path] = retry
			continue
		}
		if total == 0 {
			p.rt.DB.QueryRowContext(ctx, "SELECT count(*) FROM sync_blob WHERE present=0").Scan(&total)
		}
		p.downloads.Store(&syncProgress{Phase: "download", Done: done, Total: max(total, done+1)})
		if err := p.fetch(ctx, path); err != nil {
			if ctx.Err() != nil || p.revoked.Load() {
				break
			}
			retry.delay = min(max(2*retry.delay, 5*time.Second), 5*time.Minute)
			retry.next = time.Now().Add(retry.delay)
			retries[path] = retry
			p.rt.logger.Warn("中转附件下载失败", "path", path, "error", err, "retry_after", retry.delay)
			continue
		}
		done++
	}
	if len(retries) > 0 {
		p.downloads.Store(&syncProgress{Phase: "retry"})
		return
	}
	p.downloads.Store(nil)
}
