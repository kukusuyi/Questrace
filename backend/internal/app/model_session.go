package app

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"time"
)

// An active session can renew a short model lease after restart or key rotation.
// The device credential alone cannot obtain a ticket or open a stored ticket.
type modelTicket struct {
	UID, Expires int64
	Signature    string
}

func (s *LocalRuntime) ticketSignature(id, exp int64, device string) string {
	raw, _ := json.Marshal([]any{"model-session", device, id, exp})
	mac := hmac.New(sha256.New, []byte(s.Config().JWT.Secret))
	mac.Write(raw)
	return hex.EncodeToString(mac.Sum(nil))
}
func (p *replica) sessionKey(token string) []byte {
	mac := hmac.New(sha256.New, p.rt.desktop.master)
	mac.Write([]byte("lease/" + token))
	return mac.Sum(nil)
}
func (p *replica) renew(token string, uid int64) {
	if p.revoked.Load() || !p.online.Load() {
		return
	}
	if m := p.models(); m != nil && time.Until(m.expiry) > 3*time.Minute {
		return
	}
	if !p.renewing.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer p.renewing.Store(false)
		var encrypted []byte
		id := digest(token)
		if p.rt.DB.QueryRow("SELECT proof FROM sync_session WHERE token_hash=? AND expires>unixepoch()", id).Scan(&encrypted) != nil {
			return
		}
		raw, err := seal(p.sessionKey(token), id, encrypted, true)
		if err != nil {
			return
		}
		var ticket modelTicket
		if json.Unmarshal(raw, &ticket) != nil || ticket.UID != uid {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		var login cloudLogin
		if p.cloud.call(ctx, "renew", ticket, &login) != nil {
			return
		}
		defer clear(login.Key)
		if login.UID != uid || p.revoked.Load() {
			return
		}
		if p.persistLocked(login.Encrypted) != nil {
			return
		}
		p.sessionMu.Lock()
		defer p.sessionMu.Unlock()
		var n int
		if p.rt.DB.QueryRow("SELECT 1 FROM sync_session WHERE token_hash=? AND expires>unixepoch()", id).Scan(&n) == nil && !p.closed.Load() {
			p.startModels(login)
		}
	}()
}
