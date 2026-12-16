package app

import (
	"bytes"
	"compress/gzip"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"time"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/relay"
	"github.com/kukusuyi/Questrace/backend/internal/repository"
	"github.com/kukusuyi/Questrace/backend/internal/service"
)

func digest(s string) string { v := sha256.Sum256([]byte(s)); return hex.EncodeToString(v[:]) }
func seal(key []byte, context string, b []byte, decrypt bool) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	g, err := cipher.NewGCMWithRandomNonce(block)
	if err != nil {
		return nil, err
	}
	if decrypt {
		return g.Open(nil, nil, b, []byte(context))
	}
	return g.Seal(nil, nil, b, []byte(context)), nil
}

type credential struct{ Username, Password, Name string }
type grant struct {
	Token, Instance string
	Slot, Protocol  int
}
type lockedConfig struct {
	Version string
	Data    []byte
}
type cloudLogin struct {
	Ticket    modelTicket
	UID       int64
	Username  string
	Key       []byte
	Encrypted lockedConfig
}
type remoteEdit struct {
	Auth    credential
	Version string
	Payload json.RawMessage
}

func modelContext(instance string, slot int, version string) string {
	return instance + "/" + strconv.Itoa(slot) + "/" + version
}
func (s *LocalRuntime) encrypted(slot int, known string) (lockedConfig, []byte, error) {
	cfg := s.Config()
	raw, err := json.Marshal(settings{cfg.Auth.EnableRegistration, cfg.ImageOcr, cfg.Models, cfg.EmbeddingModel, cfg.MobileVersion.DownloadURL})
	if err != nil {
		return lockedConfig{}, nil, err
	}
	mac := hmac.New(sha256.New, []byte(cfg.SetupToken))
	mac.Write(raw)
	out := lockedConfig{Version: hex.EncodeToString(mac.Sum(nil))}
	ctx := modelContext(s.store.Instance, slot, out.Version)
	mac.Reset()
	mac.Write([]byte("relay-model-v1/" + ctx))
	key := mac.Sum(nil)
	if out.Version != known {
		out.Data, err = seal(key, ctx, raw, false)
	}
	return out, key, err
}
func (s *LocalRuntime) verify(a credential, admin bool) (dto.LoginResponse, error) {
	cfg := s.Config()
	auth := service.NewAuthService(repository.NewSQLiteUserRepository(s.DB), cfg.JWT, cfg.Auth)
	user, err := auth.Login(dto.LoginRequest{Username: a.Username, Password: a.Password})
	if err == nil && admin {
		var n int
		err = s.DB.QueryRow("SELECT id FROM user WHERE id=? AND role='admin'", user.UserID).Scan(&n)
	}
	return user, err
}
func (s *LocalRuntime) devices(w http.ResponseWriter, r *http.Request) {
	if r.Method == "POST" {
		var req struct{ Slot int }
		if dto.DecodeJSON(r, &req) != nil || req.Slot <= 0 {
			fail(w, 400, "设备编号无效")
			return
		}
		if _, err := s.DB.Exec("UPDATE sync_device SET revoked=1 WHERE slot=?", req.Slot); err != nil {
			dto.HandleError(w, err)
			return
		}
		dto.WriteSuccess(w, true)
		return
	}
	if r.Method != "GET" {
		fail(w, 405, "请求方式错误")
		return
	}
	rows, err := s.DB.Query("SELECT slot,name,seen FROM sync_device WHERE revoked=0 ORDER BY seen DESC")
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	defer rows.Close()
	list := []any{}
	for rows.Next() {
		var id, seen int64
		var name string
		if rows.Scan(&id, &name, &seen) == nil {
			list = append(list, map[string]any{"slot": id, "name": name, "seen": seen})
		}
	}
	dto.WriteSuccess(w, list)
}
func (s *LocalRuntime) upstream(w http.ResponseWriter, r *http.Request) {
	if r.Method != "POST" || s.desktop != nil {
		fail(w, 404, "此服务不提供上游同步")
		return
	}
	path := strings.TrimPrefix(r.URL.Path, "/api/v1/sync/v1/")
	if r.Header.Get("Content-Encoding") == "gzip" {
		zr, err := gzip.NewReader(r.Body)
		if err != nil {
			fail(w, 400, "压缩数据无效")
			return
		}
		defer zr.Close()
		r.Body = http.MaxBytesReader(w, zr, 64<<20)
	}
	write := func(v any) {
		w.Header().Set("Content-Type", "application/json")
		if strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") && (path == "pull" || path == "push") {
			w.Header().Set("Content-Encoding", "gzip")
			gz := gzip.NewWriter(w)
			defer gz.Close()
			json.NewEncoder(gz).Encode(v)
			return
		}
		json.NewEncoder(w).Encode(v)
	}
	bad := func() { fail(w, 400, "同步请求无效") }
	if path == "identify" {
		write(map[string]any{"instance": s.store.Instance, "protocol": 1})
		return
	}
	if path == "enroll" {
		var a credential
		if dto.DecodeJSON(r, &a) != nil || len(a.Name) > 200 {
			bad()
			return
		}
		user, err := s.verify(a, true)
		if err != nil {
			fail(w, 403, "需要有效的云端管理员账号")
			return
		}
		s.enrollMu.Lock()
		defer s.enrollMu.Unlock()
		if s.store.Slot < 0 {
			if err = s.store.Activate(0, s.store.Instance); err != nil {
				dto.HandleError(w, err)
				return
			}
		}
		g := grant{Instance: s.store.Instance, Token: config.RandomSecret(), Protocol: 1}
		installation := r.Header.Get("X-Questrace-Installation")
		if installation == "" {
			installation = config.RandomSecret()
		}
		if len(installation) != 64 {
			bad()
			return
		}
		err = s.DB.QueryRow("UPDATE sync_device SET token_hash=?,name=?,admin=?,seen=unixepoch(),revoked=0 WHERE installation=? RETURNING slot", digest(g.Token), a.Name, user.UserID, digest(installation)).Scan(&g.Slot)
		if err == sql.ErrNoRows {
			err = s.DB.QueryRow("INSERT INTO sync_device(installation,token_hash,name,admin,created,seen) VALUES(?,?,?,?,unixepoch(),unixepoch()) RETURNING slot", digest(installation), digest(g.Token), a.Name, user.UserID).Scan(&g.Slot)
		}
		if err != nil {
			dto.HandleError(w, err)
			return
		}
		write(g)
		return
	}
	var slot int
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Device ")
	if len(token) != 64 || s.DB.QueryRow("SELECT slot FROM sync_device JOIN user ON user.id=admin WHERE token_hash=? AND revoked=0 AND role='admin'", digest(token)).Scan(&slot) != nil {
		fail(w, 403, "设备授权无效")
		return
	}
	if r.Header.Get("X-Questrace-Instance") != s.store.Instance {
		fail(w, 403, "云端数据集已更换")
		return
	}
	switch path {
	case "renew":
		var proof modelTicket
		if dto.DecodeJSON(r, &proof) != nil || proof.Expires <= time.Now().Unix() || !hmac.Equal([]byte(proof.Signature), []byte(s.ticketSignature(proof.UID, proof.Expires, token))) {
			fail(w, 401, "登录已失效")
			return
		}
		var username string
		if s.DB.QueryRow("SELECT username FROM user WHERE id=?", proof.UID).Scan(&username) != nil {
			fail(w, 401, "账号已失效")
			return
		}
		encrypted, key, err := s.encrypted(slot, "")
		if err != nil {
			dto.HandleError(w, err)
			return
		}
		defer clear(key)
		write(cloudLogin{proof, proof.UID, username, key, encrypted})
	case "login":
		var a credential
		if dto.DecodeJSON(r, &a) != nil {
			bad()
			return
		}
		u, err := s.verify(a, false)
		if err != nil {
			fail(w, 401, "用户名或密码错误")
			return
		}
		encrypted, key, err := s.encrypted(slot, "")
		if err != nil {
			dto.HandleError(w, err)
			return
		}
		proof := modelTicket{UID: u.UserID, Expires: time.Now().Add(time.Duration(s.Config().JWT.ExpirationHours) * time.Hour).Unix()}
		proof.Signature = s.ticketSignature(proof.UID, proof.Expires, token)
		defer clear(key)
		write(cloudLogin{proof, u.UserID, u.Username, key, encrypted})
	case "settings", "create-user", "test", "models":
		var edit remoteEdit
		if dto.DecodeJSON(r, &edit) != nil {
			bad()
			return
		}
		if _, err := s.verify(edit.Auth, true); err != nil {
			fail(w, 401, "请重新验证管理员身份")
			return
		}
		dest := map[string]string{"settings": "settings", "create-user": "users", "test": "settings/test", "models": "settings/models"}[path]
		req := httptest.NewRequest("POST", "/api/v1/admin/"+dest, bytes.NewReader(edit.Payload)).WithContext(r.Context())
		if path == "settings" {
			req.Method = "PUT"
			req.Header.Set("X-Relay-Version", edit.Version)
		}
		rec := httptest.NewRecorder()
		s.admin(rec, req)
		if rec.Code != 200 {
			fail(w, rec.Code, "云端配置已变化或提交失败")
			return
		}
		var result struct {
			Data json.RawMessage `json:"data"`
		}
		json.Unmarshal(rec.Body.Bytes(), &result)
		write(result.Data)
	case "vectors":
		s.vectorPage(w, r)
	case "push":
		var batch []relay.Change
		if dto.DecodeJSON(r, &batch) != nil || len(batch) > 200 {
			bad()
			return
		}
		a, err := s.store.Push(batch, slot)
		if err != nil {
			s.logger.Warn("relay push failed", "error", err)
			fail(w, 409, "变更校验失败")
			return
		}
		write(a)
	case "pull":
		var q relay.Query
		if dto.DecodeJSON(r, &q) != nil {
			bad()
			return
		}
		s.DB.Exec("UPDATE sync_device SET seen=unixepoch() WHERE slot=? AND seen<unixepoch()-30", slot)
		if q.Wait && !q.Snapshot {
			for i := 0; i < 15; i++ {
				var pending int
				if s.DB.QueryRow("SELECT EXISTS(SELECT 1 FROM sync_log WHERE seq>?)", q.After).Scan(&pending) != nil || pending != 0 {
					break
				}
				select {
				case <-r.Context().Done():
					return
				case <-time.After(time.Second):
				}
			}
		}
		var active int
		if s.DB.QueryRow("SELECT slot FROM sync_device WHERE slot=? AND revoked=0", slot).Scan(&active) != nil {
			fail(w, 403, "设备已撤销")
			return
		}
		page, err := s.store.Pull(q, slot)
		if err != nil {
			fail(w, 409, "同步游标无效")
			return
		}
		if err = s.files.Manifest(page.Changes); err != nil {
			fail(w, 503, "无法读取附件")
			return
		}
		locked, _, err := s.encrypted(slot, q.Config)
		if err != nil {
			dto.HandleError(w, err)
			return
		}
		result := pullResult{Page: page, Config: locked}
		// Only count once per paginated pull. The snapshot may omit deleted
		// and superseded rows, so the sequence number is not a row count.
		if q.End == 0 && page.More {
			if q.Snapshot {
				s.DB.QueryRowContext(r.Context(), "SELECT count(*) FROM sync_snapshot WHERE slot=? AND seq>? AND seq<=?", slot, q.After, page.End).Scan(&result.Total)
			} else {
				s.DB.QueryRowContext(r.Context(), "SELECT count(*) FROM sync_log WHERE seq>? AND seq<=?", q.After, page.End).Scan(&result.Total)
			}
		}
		write(result)
	case "read", "write":
		var req blobRequest
		if dto.DecodeJSON(r, &req) != nil {
			bad()
			return
		}
		if path == "read" {
			data, err := s.files.Read(req.Blob)
			if err != nil {
				bad()
				return
			}
			w.Header().Set("Content-Type", "application/octet-stream")
			w.Write(data)
		} else {
			pos, err := s.files.Write(req.Blob, req.Data)
			if err != nil {
				bad()
				return
			}
			write(pos)
		}
	default:
		http.NotFound(w, r)
	}
}

type pullResult struct {
	Page   relay.Page
	Config lockedConfig
	Total  int `json:",omitempty"`
}
type blobRequest struct {
	Blob relay.Blob
	Data []byte
}
