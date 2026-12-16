package app

import (
	"context"
	"encoding/json"
	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"net/http"
)

// Only the upstream job runner pays for embeddings. Replicas request missing
// results after matching the source question version, never upload a vector.
type vectorKey struct{ ID, Stamp, Revision int64 }
type vectorItem struct {
	Kind, Model, Hash string
	Dimension, Format int
	Value             []byte
}
type vectorResult struct {
	Source vectorKey
	Items  []vectorItem
}

func (s *LocalRuntime) vectorPage(w http.ResponseWriter, r *http.Request) {
	var keys []vectorKey
	if dto.DecodeJSON(r, &keys) != nil || len(keys) > 24 {
		fail(w, 400, "索引请求无效")
		return
	}
	out := []vectorResult{}
	tx, err := s.DB.BeginTx(r.Context(), nil)
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	defer tx.Rollback()
	for _, key := range keys {
		var ok int
		err = tx.QueryRow(`SELECT 1 FROM vector_job j JOIN sync_row r ON r.kind='wrong_question' AND r.k=cast(j.question_id as text)
   WHERE j.question_id=? AND j.status='done' AND r.stamp=?`, key.ID, key.Stamp).Scan(&ok)
		if err != nil {
			continue
		}
		result := vectorResult{Source: key}
		rows, e := tx.Query("SELECT vector_type,model,dimension,content_hash,vector,format_version FROM local_vector WHERE question_id=? AND vector_type='mistake'", key.ID)
		if e != nil {
			dto.HandleError(w, e)
			return
		}
		for rows.Next() {
			var v vectorItem
			if e = rows.Scan(&v.Kind, &v.Model, &v.Dimension, &v.Hash, &v.Value, &v.Format); e != nil {
				rows.Close()
				dto.HandleError(w, e)
				return
			}
			result.Items = append(result.Items, v)
		}
		e = rows.Err()
		rows.Close()
		if e != nil {
			dto.HandleError(w, e)
			return
		}
		out = append(out, result)
	}
	tx.Rollback()
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(out)
}
func (p *replica) vectors(ctx context.Context) error {
	db := p.rt.DB
	rows, err := db.QueryContext(ctx, `SELECT j.question_id,r.stamp,j.revision FROM vector_job j JOIN sync_row r ON r.kind='wrong_question' AND r.k=cast(j.question_id as text)
 WHERE r.dirty=0 AND j.status!='done' AND j.next_attempt<=unixepoch() ORDER BY j.next_attempt LIMIT 24`)
	if err != nil {
		return err
	}
	var keys []vectorKey
	for rows.Next() {
		var k vectorKey
		if err = rows.Scan(&k.ID, &k.Stamp, &k.Revision); err != nil {
			rows.Close()
			return err
		}
		keys = append(keys, k)
	}
	rows.Close()
	if len(keys) == 0 {
		return nil
	}
	var results []vectorResult
	if err = p.cloud.call(ctx, "vectors", keys, &results); err != nil {
		return err
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, key := range keys {
		if _, err = tx.Exec("UPDATE vector_job SET next_attempt=unixepoch()+60 WHERE question_id=? AND revision=?", key.ID, key.Revision); err != nil {
			return err
		}
	}
	for _, res := range results {
		key := res.Source
		a, e := tx.Exec("UPDATE vector_job SET status='done' WHERE question_id=? AND revision=? AND EXISTS(SELECT 1 FROM sync_row WHERE kind='wrong_question' AND k=? AND dirty=0 AND stamp=?)", key.ID, key.Revision, key.ID, key.Stamp)
		if e != nil {
			return e
		}
		if n, _ := a.RowsAffected(); n == 0 {
			continue
		}
		if _, err = tx.Exec("DELETE FROM local_vector WHERE question_id=?", key.ID); err != nil {
			return err
		}
		for _, v := range res.Items {
			if v.Kind != "mistake" {
				continue
			}
			_, err = tx.Exec("INSERT INTO local_vector(question_id,vector_type,model,dimension,content_hash,vector,format_version) VALUES(?,?,?,?,?,?,?)", key.ID, v.Kind, v.Model, v.Dimension, v.Hash, v.Value, v.Format)
			if err != nil {
				return err
			}
		}
	}
	return tx.Commit()
}
