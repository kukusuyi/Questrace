package relay

import "context"

// Only import attachments reachable from saved learning data. In particular,
// file_record.question_id does not track document pages or answer snapshots,
// and an unbound upload may belong to a discarded draft.
func referencedImportFiles(ctx context.Context, src ImportSource) (map[int64]bool, error) {
	rows, err := src.DB.QueryContext(ctx, `
WITH questions AS (
    SELECT id, source_image_id FROM wrong_question WHERE user_id=?1 AND is_deleted=0
), papers AS (
    SELECT p.id, p.items_json FROM study_paper p WHERE p.user_id=?1
    AND NOT EXISTS (
        SELECT 1 FROM json_each(p.items_json) item
        LEFT JOIN questions q ON q.id=json_extract(item.value,'$.id')
        WHERE q.id IS NULL
    )
), attempts AS (
    SELECT a.id FROM study_attempt a JOIN papers p ON p.id=a.paper_id WHERE a.user_id=?1
), answers(raw) AS (
    SELECT j.value FROM attempts t JOIN study_attempt a ON a.id=t.id, json_each(a.answers_json) j
    UNION ALL
    SELECT j.value FROM attempts t JOIN study_conflict c ON c.attempt_id=t.id, json_each(c.answers_json) j
    UNION ALL
    SELECT g.answer_version FROM attempts t JOIN study_grade g ON g.attempt_id=t.id
        JOIN questions q ON q.id=g.question_id
), refs(id) AS (
    SELECT source_image_id FROM questions
    UNION ALL
    SELECT json_extract(r.value,'$.file_id') FROM questions q
        JOIN question_learning l ON l.question_id=q.id, json_each(l.source_regions) r
    UNION ALL
    SELECT original_file_id FROM study_document WHERE user_id=?1
    UNION ALL
    SELECT json_extract(pg.value,'$.file_id') FROM study_document d, json_each(d.pages_json) pg WHERE d.user_id=?1
    UNION ALL
    SELECT json_extract(item.value,'$.source_image_id') FROM papers p, json_each(p.items_json) item
    UNION ALL
    SELECT json_extract(r.value,'$.file_id') FROM papers p, json_each(p.items_json) item,
        json_each(item.value,'$.source_regions') r
    UNION ALL
    SELECT f.value FROM answers a, json_each(a.raw,'$.image_ids') f
    UNION ALL
    SELECT f.value FROM answers a, json_each(a.raw,'$.ink_image_ids') f
    UNION ALL
    SELECT json_extract(pg.value,'$.source_file_id') FROM answers a, json_each(a.raw,'$.pages') pg
)
SELECT f.id FROM refs r JOIN file_record f ON f.id=r.id WHERE f.user_id=?1`, src.UserID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	files := make(map[int64]bool)
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		files[id] = true
	}
	return files, rows.Err()
}
