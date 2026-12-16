package app

import (
	"encoding/json"
	"errors"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/pkg/buildinfo"
	"github.com/kukusuyi/Questrace/backend/internal/pkg/session"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
	"github.com/kukusuyi/Questrace/backend/internal/service"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func (s *LocalRuntime) status(w http.ResponseWriter, r *http.Request) {
	cfg := s.Config()
	data := map[string]any{"version": buildinfo.Version, "setup_required": s.NeedsSetup(), "registration_enabled": cfg.Auth.EnableRegistration, "ocr_enabled": cfg.ImageOcr.APIKey != "", "ai_enabled": len(cfg.Models) > 0, "embedding_enabled": cfg.EmbeddingModel.APIKey != "", "urls": s.addresses(), "discovery": s.discoveryStatus(), "mode": "independent", "dataset_id": s.store.Instance}
	data["desktop"] = s.desktop != nil
	if s.desktop == nil {
		data["sync_protocol"] = 1
	} else {
		d := s.desktop
		data["mode"] = d.state.Mode
		if d.Relay() {
			data["setup_required"] = false
			data["registration_enabled"] = false
			data["secure_port"] = d.SecurePort
			data["relay_ready"] = s.replica.ready.Load()
			data["revoked"] = s.replica.revoked.Load()
			if m := s.replica.models(); m != nil {
				data["ai_enabled"] = len(m.meta.Models) > 0
				data["ocr_enabled"] = m.meta.OCR.APIKey != ""
				data["embedding_enabled"] = m.meta.Embedding.APIKey != ""
			}
		}
	}
	dto.WriteSuccess(w, data)
}
func authToken(r *http.Request) string {
	if tok := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer "); tok != "" {
		return tok
	}
	if r.URL.Path == "/api/v1/wrong-questions/export/print" && r.URL.Query().Get("access_token") != "" {
		return r.URL.Query().Get("access_token")
	}
	return session.Read(r)
}
func (p *replica) login(w http.ResponseWriter, r *http.Request) {
	var req dto.LoginRequest
	if r.Method != "POST" || dto.DecodeJSON(r, &req) != nil {
		fail(w, 400, "请输入用户名和密码")
		return
	}
	var u cloudLogin
	if err := p.cloud.call(r.Context(), "login", credential{Username: req.Username, Password: req.Password}, &u); err != nil {
		if errors.Is(err, authError) {
			fail(w, 401, "用户名或密码错误")
		} else {
			fail(w, 503, "登录需要连接云端")
		}
		return
	}
	defer clear(u.Key)
	s := p.rt
	repo := repository.NewSQLiteUserRepository(s.DB)
	local, ok, err := repo.GetByID(u.UID)
	if err != nil || !ok || local.Username != u.Username {
		p.wake()
		fail(w, 409, "账户正在同步，请稍后重试")
		return
	}
	cfg := s.Config()
	auth := service.NewAuthService(repo, cfg.JWT, cfg.Auth)
	token, err := auth.NewRelaySession(u.UID)
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	b, _ := json.Marshal(u.Ticket)
	proof, e := seal(p.sessionKey(token), digest(token), b, false)
	if e != nil {
		dto.HandleError(w, e)
		return
	}
	if _, err = s.DB.Exec("INSERT INTO sync_session VALUES(?,?,?)", digest(token), min(u.Ticket.Expires, time.Now().Add(time.Duration(cfg.JWT.ExpirationHours)*time.Hour).Unix()), proof); err != nil {
		dto.HandleError(w, err)
		return
	}
	if err = p.persistLocked(u.Encrypted); err == nil {
		err = p.startModels(u)
	}
	if err != nil {
		s.logger.Warn("模型服务未解锁")
	}
	session.Set(w, r, token)
	dto.WriteSuccess(w, dto.LoginResponse{UserID: u.UID, Username: u.Username, Token: token})
}
func (p *replica) gate(w http.ResponseWriter, r *http.Request) bool {
	s := p.rt
	path := r.URL.Path
	if !strings.HasPrefix(path, "/api/") || path == "/api/v1/system/status" || path == "/api/v1/updates/latest" || path == "/api/v1/mobile/latest-version" {
		return false
	}
	if p.revoked.Load() {
		fail(w, 403, "设备授权已撤销")
		return true
	}
	if !p.ready.Load() {
		fail(w, 503, "正在同步云端数据")
		return true
	}
	if path == "/api/v1/auth/login" {
		p.login(w, r)
		return true
	}
	token := authToken(r)
	if path == "/api/v1/auth/logout" && r.Method == "POST" {
		p.sessionMu.Lock()
		defer p.sessionMu.Unlock()
		s.DB.Exec("DELETE FROM sync_session WHERE token_hash=?", digest(token))
		p.expire()
		return false
	}
	var n int
	if s.DB.QueryRow("SELECT 1 FROM sync_session WHERE token_hash=? AND expires>unixepoch()", digest(token)).Scan(&n) != nil {
		fail(w, 401, "请登录云端账号")
		return true
	}
	u, err := s.user(r)
	if err != nil {
		fail(w, 401, "登录已失效")
		return true
	}
	p.renew(token, u.ID)
	switch path {
	case "/api/v1/system/setup", "/api/v1/auth/register":
		fail(w, 403, "请在云端管理账户")
		return true
	case "/api/v1/relay/status":
		uid := u.ID
		if u.Role == "admin" && localPeer(r) {
			uid = 0
		}
		if r.Method == "POST" {
			p.wake()
		}
		status := p.counts(uid)
		prog := p.progress()
		// A manual wake may still be interrupting the idle long poll.
		if r.Method == "POST" && (prog.Phase == "idle" || prog.Phase == "retry") {
			prog = syncProgress{Phase: "pull"}
		}
		if uid != 0 {
			// The replication queue includes records owned by other users.
			prog = syncProgress{Phase: prog.Phase}
		}
		status["progress"] = prog
		status["models_unlocked"] = p.models() != nil
		status["config_version"] = p.version()
		dto.WriteSuccess(w, status)
		return true
	case "/api/v1/relay/conflicts":
		if r.Method == "POST" {
			var req struct{ Op, Choice string }
			if dto.DecodeJSON(r, &req) != nil || s.store.Resolve(u.ID, req.Op, req.Choice) != nil {
				fail(w, 409, "冲突已变化，请刷新")
				return true
			}
			p.wake()
			dto.WriteSuccess(w, true)
			return true
		}
		list, err := s.store.Conflicts(u.ID)
		if err != nil {
			dto.HandleError(w, err)
		} else {
			dto.WriteSuccess(w, list)
		}
		return true
	case "/api/v1/relay/archive":
		rows, err := s.DB.Query("SELECT kind,k,doc FROM sync_archive WHERE owner=? ORDER BY id DESC", u.ID)
		if err != nil {
			dto.HandleError(w, err)
			return true
		}
		defer rows.Close()
		list := []any{}
		for rows.Next() {
			var k, id, doc string
			if rows.Scan(&k, &id, &doc) == nil {
				list = append(list, map[string]any{"kind": k, "key": id, "data": json.RawMessage(doc)})
			}
		}
		dto.WriteSuccess(w, list)
		return true
	}
	if strings.HasPrefix(path, "/api/v1/admin/") {
		if u.Role != "admin" {
			fail(w, 403, "需要管理员权限")
			return true
		}
		if r.Method == "GET" && path == "/api/v1/admin/users" {
			return false
		}
		if r.Method == "GET" && path == "/api/v1/admin/settings" {
			if m := p.models(); m != nil {
				dto.WriteSuccess(w, m.meta)
			} else {
				fail(w, 423, "模型已锁定，请重新登录")
			}
			return true
		}
		if !localPeer(r) || r.Header.Get("X-Desktop-Token") != s.desktop.Token {
			fail(w, 403, "请在桌面程序中管理云端配置")
			return true
		}
		action := map[string]string{"/api/v1/admin/settings": "settings", "/api/v1/admin/users": "create-user", "/api/v1/admin/settings/test": "test", "/api/v1/admin/settings/models": "models"}[path]
		if action == "" {
			fail(w, 403, "该操作仅限云端")
			return true
		}
		raw, e := io.ReadAll(r.Body)
		if e != nil || !json.Valid(raw) {
			fail(w, 400, "请求格式错误")
			return true
		}
		var result json.RawMessage
		var a credential
		encoded, _ := url.PathUnescape(r.Header.Get("X-Relay-Verify"))
		if json.Unmarshal([]byte(encoded), &a) != nil || a.Username != u.Username {
			fail(w, 403, "请重新验证管理员身份")
			return true
		}
		edit := remoteEdit{a, r.Header.Get("X-Relay-Version"), raw}
		if e = p.cloud.call(r.Context(), action, edit, &result); e != nil {
			fail(w, 409, "管理员验证失败或配置已变更，请刷新")
			return true
		}
		if action == "settings" {
			var fresh cloudLogin
			if p.cloud.call(r.Context(), "login", a, &fresh) == nil {
				p.persistLocked(fresh.Encrypted)
				p.startModels(fresh)
			} else {
				p.stopModels()
			}
		}
		p.wake()
		dto.WriteSuccess(w, result)
		return true
	}
	if strings.HasPrefix(path, "/api/v1/files/content/") {
		k := strings.TrimPrefix(path, "/api/v1/files/content/")
		if filepath.IsLocal(k) {
			var uid int64
			var pending bool
			if s.DB.QueryRow("SELECT f.user_id,coalesce(b.present=0,0) FROM file_record f LEFT JOIN sync_blob b ON b.path=f.object_key WHERE f.object_key=?", k).Scan(&uid, &pending) == nil && uid == u.ID {
				if _, err = os.Stat(filepath.Join(s.Config().File.Root, k)); (pending || os.IsNotExist(err)) && p.fetch(r.Context(), k) != nil {
					fail(w, 503, "原件尚未下载，请连接云端")
					return true
				}
			}
		}
	}
	return false
}
