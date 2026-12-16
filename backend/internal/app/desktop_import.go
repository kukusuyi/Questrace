package app

import (
	"net/http"
	"path/filepath"

	"github.com/kukusuyi/Questrace/backend/internal/config"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/infra/sqlite"
	"github.com/kukusuyi/Questrace/backend/internal/relay"
	"golang.org/x/crypto/bcrypt"
)

type importOffer struct {
	relay.ImportSummary
	Source string `json:"source"`
	Target string `json:"target"`
	Offer  string `json:"offer"`
}

func (d *Desktop) openLocal(uid int64) (relay.ImportSource, error) {
	db, err := sqlite.OpenReadOnly(d.dir)
	return relay.ImportSource{DB: db, Root: filepath.Join(d.dir, "files"), Instance: d.local.Instance, UserID: d.local.ID, TargetID: uid}, err
}

func (s *LocalRuntime) localOffer(uid int64) (*importOffer, error) {
	src, err := s.desktop.openLocal(uid)
	if err != nil {
		return nil, err
	}
	defer src.DB.Close()
	summary, err := src.Preview(s.DB)
	if err != nil || summary.Questions+summary.Other == 0 {
		return nil, err
	}
	a := s.desktop.local
	return &importOffer{summary, a.Username, a.Target, a.Offer}, nil
}

func (s *LocalRuntime) importLocal(w http.ResponseWriter, r *http.Request, uid int64) {
	src, err := s.desktop.openLocal(uid)
	if err != nil {
		fail(w, 409, "无法打开本地题库，请切回独立云端检查数据。")
		return
	}
	defer src.DB.Close()
	preview, err := src.Preview(s.DB)
	if err != nil || preview.Questions+preview.Other == 0 {
		fail(w, 409, "本地数据已变化或已导入，请刷新后重试。")
		return
	}
	result, err := s.store.Import(r.Context(), src, s.files)
	if err != nil {
		s.logger.Warn("导入本地数据失败", "error", err)
		fail(w, 409, "导入失败，本次未上传数据。请检查本地附件是否完整、磁盘空间是否充足。")
		return
	}
	s.replica.wake()
	dto.WriteSuccess(w, result)
}

// Older grants predate the local account binding. Only offer the single
// independent administrator's data, without exposing its identity or counts.
func (s *LocalRuntime) unlinkedSource(uid int64) (relay.ImportSource, bool) {
	db, err := sqlite.OpenReadOnly(s.desktop.dir)
	if err != nil {
		return relay.ImportSource{}, false
	}
	src := relay.ImportSource{DB: db, TargetID: uid}
	err = db.QueryRow(`SELECT instance,(SELECT id FROM user WHERE role='admin')
	 FROM sync_node WHERE slot=-1 AND (SELECT count(*) FROM user WHERE role='admin')=1`).Scan(&src.Instance, &src.UserID)
	if err != nil {
		db.Close()
		return relay.ImportSource{}, false
	}
	return src, true
}

func (s *LocalRuntime) hasUnlinkedData(uid int64) bool {
	src, ok := s.unlinkedSource(uid)
	if !ok {
		return false
	}
	defer src.DB.Close()
	info, err := src.Preview(s.DB)
	return err == nil && info.Questions+info.Other > 0
}

func (s *LocalRuntime) verifyLocal(w http.ResponseWriter, uid int64, target, password string) {
	src, ok := s.unlinkedSource(uid)
	if !ok {
		fail(w, 409, "请切回独立云端确认本地账号")
		return
	}
	defer src.DB.Close()
	var username, hash string
	if src.DB.QueryRow("SELECT username,password_hash FROM user WHERE id=? AND role='admin'", src.UserID).Scan(&username, &hash) != nil ||
		password == "" || bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)) != nil {
		fail(w, 400, "本地管理员密码不正确")
		return
	}
	info, err := src.Preview(s.DB)
	if err != nil || info.Questions+info.Other == 0 {
		fail(w, 409, "没有可导入的本地数据")
		return
	}
	// Keep verification in memory only. The separate import request still
	// needs explicit consent and a matching cloud administrator session.
	a := &localAccount{Instance: src.Instance, ID: src.UserID, Username: username, Target: target, Offer: config.RandomSecret()}
	s.desktop.local = a
	dto.WriteSuccess(w, importOffer{info, username, target, a.Offer})
}
