CREATE TABLE question_learning (
 question_id INTEGER PRIMARY KEY REFERENCES wrong_question(id),
 question_type TEXT NOT NULL DEFAULT 'solution',
 options_json TEXT NOT NULL DEFAULT '[]',
 reference_answer TEXT NOT NULL DEFAULT '',
 answer_source TEXT NOT NULL DEFAULT 'manual',
 answer_confirmed INTEGER NOT NULL DEFAULT 0,
 max_score REAL NOT NULL DEFAULT 10 CHECK(max_score>0),
 collection_name TEXT NOT NULL DEFAULT '',
 source_name TEXT NOT NULL DEFAULT '',
 source_regions TEXT NOT NULL DEFAULT '[]',
 knowledge_points TEXT NOT NULL DEFAULT '[]',
 legacy_wrong INTEGER NOT NULL DEFAULT 1
);
INSERT INTO question_learning(question_id,reference_answer,answer_confirmed)
 SELECT id,coalesce(standard_solution,''),CASE WHEN coalesce(standard_solution,'')<>'' THEN 1 ELSE 0 END FROM wrong_question;
CREATE TRIGGER question_learning_insert AFTER INSERT ON wrong_question BEGIN
 INSERT INTO question_learning(question_id,reference_answer,answer_confirmed) VALUES(new.id,coalesce(new.standard_solution,''),CASE WHEN coalesce(new.standard_solution,'')<>'' THEN 1 ELSE 0 END);
END;
CREATE TABLE study_document (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL REFERENCES user(id),
 name TEXT NOT NULL, original_file_id INTEGER REFERENCES file_record(id),
 pages_json TEXT NOT NULL DEFAULT '[]', created_at INTEGER NOT NULL
);
CREATE TABLE study_paper (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL REFERENCES user(id),
 title TEXT NOT NULL, mode TEXT NOT NULL, duration_minutes INTEGER NOT NULL DEFAULT 0,
 items_json TEXT NOT NULL, created_at INTEGER NOT NULL
);
CREATE TABLE study_attempt (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL REFERENCES user(id),
 paper_id INTEGER NOT NULL REFERENCES study_paper(id), client_id TEXT NOT NULL,
 answers_json TEXT NOT NULL DEFAULT '{}', revision INTEGER NOT NULL DEFAULT 1,
 status TEXT NOT NULL DEFAULT 'draft', elapsed_seconds INTEGER NOT NULL DEFAULT 0,
 created_at INTEGER NOT NULL, submitted_at INTEGER,
 UNIQUE(user_id,client_id)
);
CREATE TABLE study_conflict (
 id INTEGER PRIMARY KEY AUTOINCREMENT, attempt_id INTEGER NOT NULL REFERENCES study_attempt(id),
 answers_json TEXT NOT NULL, base_revision INTEGER NOT NULL, created_at INTEGER NOT NULL,
 resolved INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE study_grade (
 id INTEGER PRIMARY KEY AUTOINCREMENT, attempt_id INTEGER NOT NULL REFERENCES study_attempt(id),
 question_id INTEGER NOT NULL REFERENCES wrong_question(id), answer_version TEXT NOT NULL,
 verdict TEXT NOT NULL, score REAL NOT NULL, max_score REAL NOT NULL,
 reasons_json TEXT NOT NULL DEFAULT '[]', feedback TEXT NOT NULL DEFAULT '',
 recognized_text TEXT NOT NULL DEFAULT '', evidence TEXT NOT NULL DEFAULT '',
 source TEXT NOT NULL, created_at INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1
);
CREATE UNIQUE INDEX study_grade_current ON study_grade(attempt_id,question_id) WHERE active=1;
CREATE TABLE study_review_baseline (
 question_id INTEGER PRIMARY KEY REFERENCES wrong_question(id), mastery TEXT NOT NULL,
 streak INTEGER NOT NULL, due_at INTEGER NOT NULL, last_reviewed_at INTEGER NOT NULL,
 legacy_record_id INTEGER NOT NULL
);
CREATE TABLE study_job (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL REFERENCES user(id),
 kind TEXT NOT NULL, resource_id INTEGER NOT NULL, question_id INTEGER NOT NULL DEFAULT 0,
 payload_json TEXT NOT NULL DEFAULT '{}', result_json TEXT NOT NULL DEFAULT '{}',
 status TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0,
 error TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
);
CREATE UNIQUE INDEX study_job_live ON study_job(kind,resource_id,question_id) WHERE status IN ('pending','running');
CREATE INDEX study_attempt_owner ON study_attempt(user_id,created_at DESC);
CREATE INDEX study_job_owner ON study_job(user_id,created_at DESC);
CREATE INDEX study_document_owner ON study_document(user_id,created_at DESC);
