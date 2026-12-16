package app

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
)

type modeState struct {
	Mode, Instance, URL string
	Intro               bool
	Secret              []byte
}

// Keep the local account selected at mode switch inside the sealed grant.
// Requests from the renderer cannot choose another source or destination.
type desktopGrant struct {
	grant
	Local *localAccount
}
type localAccount struct {
	Instance, Username, Target, Offer string
	ID                                int64
}

type Desktop struct {
	local      *localAccount
	mu         sync.Mutex
	state      modeState
	dir        string
	master     []byte
	auth       grant
	Token      string
	Restart    func()
	SecurePort int
	PairCode   string
}

func (d *Desktop) save(m modeState) error {
	data, err := json.Marshal(m)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(d.dir, ".desktop-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), filepath.Join(d.dir, "desktop.json"))
}

// Must run before config.LoadLocal creates settings.json or files/.
func LoadDesktop(dir, master string) (*Desktop, string, error) {
	d := &Desktop{dir: dir, Token: config.RandomSecret()}
	d.master, _ = hex.DecodeString(master)
	raw, err := os.ReadFile(filepath.Join(dir, "desktop.json"))
	if os.IsNotExist(err) {
		d.state.Mode = "choose"
		for _, name := range []string{"settings.json", "notebook.db", "questrace.db", "files", "relays"} {
			if _, e := os.Stat(filepath.Join(dir, name)); e == nil {
				d.state.Mode = "independent"
				d.state.Intro = true
				break
			} else if !os.IsNotExist(e) {
				return nil, "", e
			}
		}
		if err = d.save(d.state); err != nil {
			return nil, "", err
		}
	} else if err != nil {
		return nil, "", err
	} else if err = json.Unmarshal(raw, &d.state); err != nil {
		return nil, "", err
	}
	m := d.state
	if m.Mode == "relay" {
		if !instanceOK(m.Instance) {
			return nil, "", errors.New("中转数据标识无效")
		}
		b, e := seal(d.master, m.Instance+"@"+m.URL, m.Secret, true)
		var saved desktopGrant
		if e != nil || json.Unmarshal(b, &saved) != nil || saved.Instance != m.Instance || saved.Slot < 1 {
			return nil, "", errors.New("系统安全存储不可用，无法解锁设备授权。原始数据已保留")
		}
		d.auth, d.local = saved.grant, saved.Local
		dir = filepath.Join(dir, "relays", m.Instance)
		if err = os.MkdirAll(dir, 0700); err != nil {
			return nil, "", err
		}
	} else if m.Mode != "independent" && m.Mode != "choose" {
		return nil, "", errors.New("未知运行模式")
	}
	return d, dir, nil
}
func instanceOK(id string) bool { _, err := hex.DecodeString(id); return len(id) == 32 && err == nil }
func (d *Desktop) Relay() bool  { return d.state.Mode == "relay" }
func (s *LocalRuntime) AttachDesktop(d *Desktop) error {
	s.desktop = d
	if !d.Relay() {
		return nil
	}
	if err := s.store.Activate(d.auth.Slot, d.auth.Instance); err != nil {
		return err
	}
	// A new grant invalidates local sessions minted with the previous grant.
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("DELETE FROM sync_session WHERE expires<=unixepoch() OR NOT EXISTS(SELECT 1 FROM sync_meta WHERE k='grant' AND v=?)", digest(d.auth.Token)); err != nil {
		return err
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO sync_meta VALUES('grant',?)", digest(d.auth.Token)); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	s.replica = newReplica(s, d)
	return nil
}
func (d *Desktop) Certificate() (tls.Certificate, error) {
	var cert tls.Certificate
	path := filepath.Join(d.dir, "relays", d.auth.Instance, "lan.key")
	ctx := "tls/" + d.state.Instance
	raw, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		pk, e := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if e != nil {
			return cert, e
		}
		now := time.Now()
		tmpl := &x509.Certificate{SerialNumber: big.NewInt(now.UnixNano()), NotBefore: now.Add(-time.Hour), NotAfter: now.AddDate(10, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
		der, e := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &pk.PublicKey, pk)
		if e != nil {
			return cert, e
		}
		key, e := x509.MarshalECPrivateKey(pk)
		if e != nil {
			return cert, e
		}
		pair, _ := json.Marshal([][]byte{der, key})
		raw, e = seal(d.master, ctx, pair, false)
		if e != nil {
			return cert, e
		}
		err = os.WriteFile(path, raw, 0600)
	}
	if err != nil {
		return cert, err
	}
	data, err := seal(d.master, ctx, raw, true)
	if err != nil {
		return cert, err
	}
	var pair [][]byte
	if json.Unmarshal(data, &pair) != nil || len(pair) != 2 {
		return cert, errors.New("配对证书无效")
	}
	cert.Certificate = pair[:1]
	cert.PrivateKey, err = x509.ParseECPrivateKey(pair[1])
	d.PairCode = strings.ToUpper(digest(string(pair[0]))[:16])
	return cert, err
}
func localPeer(r *http.Request) bool {
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	h, _, _ := net.SplitHostPort(r.Host)
	return net.ParseIP(host).IsLoopback() && (h == "127.0.0.1" || h == "localhost" || h == "::1")
}
func (s *LocalRuntime) mode(w http.ResponseWriter, r *http.Request) {
	d := s.desktop
	if d == nil || !localPeer(r) || r.Header.Get("X-Desktop-Token") != d.Token {
		fail(w, 403, "仅可从桌面程序操作")
		return
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	m := d.state
	// Applying the first snapshot occupies the only SQLite connection.
	// Keep startup progress readable without queuing behind that transaction.
	if r.Method == "GET" && s.replica != nil && !s.replica.ready.Load() && !s.replica.revoked.Load() {
		dto.WriteSuccess(w, map[string]any{"mode": m.Mode, "admin": false, "recovering": true, "url": m.URL, "progress": s.replica.progress()})
		return
	}
	user, err := s.user(r)
	admin := err == nil && user.Role == "admin"
	recovering := s.replica != nil && (!s.replica.ready.Load() || s.replica.revoked.Load())
	if r.Method == "GET" {
		res := map[string]any{"mode": m.Mode, "intro": m.Intro, "admin": admin, "recovering": recovering}
		if s.replica != nil && (admin || recovering) {
			res["progress"] = s.replica.progress()
			res["revoked"] = s.replica.revoked.Load()
			if admin && !recovering && d.local == nil {
				res["verify_local"] = s.hasUnlinkedData(user.ID)
			}
			if admin && !recovering && d.local != nil && d.local.Target == user.Username {
				if preview, e := s.localOffer(user.ID); e == nil {
					if preview != nil {
						res["local"] = preview
					}
				} else {
					res["local_error"] = "无法读取本地数据，请切回独立云端检查题库。"
				}
			}
			var n int
			s.DB.QueryRow("SELECT count(*) FROM sync_row WHERE dirty=1 OR conflict=1").Scan(&n)
			res["pending"] = n
		}
		if admin || recovering {
			res["url"] = m.URL
			res["pair_code"] = d.PairCode
		}
		dto.WriteSuccess(w, res)
		return
	}
	if r.Method != "POST" {
		fail(w, 405, "请求方式错误")
		return
	}
	var req struct {
		Mode, URL, Username, Password, Offer string
		Confirm                              bool
	}
	if dto.DecodeJSON(r, &req) != nil {
		fail(w, 400, "参数错误")
		return
	}
	if req.Mode == "verify-local" {
		if !admin || s.replica == nil || recovering || d.local != nil {
			fail(w, 403, "请使用中转模式的管理员账号登录")
			return
		}
		s.verifyLocal(w, user.ID, user.Username, req.Password)
		return
	}
	if req.Mode == "import" {
		if !admin || s.replica == nil || recovering || d.local == nil || d.local.Target != user.Username {
			fail(w, 403, "请使用授权中转的云端管理员账号登录")
			return
		}
		if !req.Confirm || req.Offer == "" || req.Offer != d.local.Offer {
			fail(w, 409, "请重新确认要同步的本地数据")
			return
		}
		s.importLocal(w, r, user.ID)
		return
	}
	if req.Mode == "dismiss" {
		m.Intro = false
		if err = d.save(m); err != nil {
			dto.HandleError(w, err)
			return
		}
		d.state.Intro = false
		dto.WriteSuccess(w, true)
		return
	}
	if !admin && m.Mode != "choose" && !recovering {
		fail(w, 403, "需要当前管理员登录")
		return
	}
	if s.replica != nil && !req.Confirm {
		var n int
		if s.DB.QueryRow("SELECT count(*) FROM sync_row WHERE dirty=1 OR conflict=1").Scan(&n) != nil || n > 0 {
			fail(w, 409, "尚有待同步数据，确认后将暂停同步并保留修改")
			return
		}
	}
	next := modeState{Mode: req.Mode}
	switch req.Mode {
	case "independent":
	case "relay":
		if len(d.master) != 32 {
			fail(w, 503, "系统安全存储不可用")
			return
		}
		u, e := url.Parse(strings.TrimSpace(req.URL))
		if e != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || strings.Trim(u.Path, "/") != "" {
			fail(w, 400, "请填写 HTTPS 云端地址")
			return
		}
		next.URL = "https://" + u.Host
		name, _ := os.Hostname()
		var g grant
		client := newCloud(next.URL, grant{})
		var ident grant
		if err = client.call(r.Context(), "identify", struct{}{}, &ident); err != nil || ident.Protocol != 1 || !instanceOK(ident.Instance) {
			fail(w, 400, "该云端不支持中转，请先升级 Linux 服务端")
			return
		}
		mac := hmac.New(sha256.New, d.master)
		mac.Write([]byte("installation/" + ident.Instance))
		client.installation = hex.EncodeToString(mac.Sum(nil))
		if err = client.call(r.Context(), "enroll", credential{req.Username, req.Password, name}, &g); err != nil || g.Protocol != 1 || ident.Instance != g.Instance || !instanceOK(g.Instance) || g.Slot <= 0 {
			fail(w, 400, "授权失败，请检查云端版本、地址和管理员账号")
			return
		}
		next.Instance = g.Instance
		saved := desktopGrant{grant: g}
		target := strings.TrimSpace(req.Username)
		if m.Mode == "independent" && admin {
			saved.Local = &localAccount{Instance: s.store.Instance, Username: user.Username, ID: user.ID, Target: target, Offer: config.RandomSecret()}
		} else if m.Instance == g.Instance && d.local != nil && d.local.Target == target {
			saved.Local = d.local
		}
		raw, _ := json.Marshal(saved)
		next.Secret, err = seal(d.master, g.Instance+"@"+next.URL, raw, false)
		if err != nil {
			dto.HandleError(w, err)
			return
		}
	default:
		fail(w, 400, "未知运行模式")
		return
	}
	if err = d.save(next); err != nil {
		dto.HandleError(w, err)
		return
	}
	dto.WriteSuccess(w, true)
	if d.Restart != nil {
		time.AfterFunc(350*time.Millisecond, d.Restart)
	}
}
