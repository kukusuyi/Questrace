-- slot -1 = independent, 0 = upstream, 1..4095 = device allocated by upstream.
CREATE TABLE sync_node(instance TEXT PRIMARY KEY, slot INTEGER NOT NULL DEFAULT -1,
 applying INTEGER NOT NULL DEFAULT 0, cursor INTEGER NOT NULL DEFAULT 0, ready INTEGER NOT NULL DEFAULT 0);
INSERT INTO sync_node(instance) VALUES(lower(hex(randomblob(16))));
CREATE TABLE sync_device(slot INTEGER PRIMARY KEY AUTOINCREMENT CHECK(slot<4096),
 installation TEXT UNIQUE, token_hash TEXT UNIQUE NOT NULL, name TEXT NOT NULL, admin INTEGER NOT NULL REFERENCES user(id),
 created INTEGER NOT NULL, seen INTEGER NOT NULL, revoked INTEGER NOT NULL DEFAULT 0);
CREATE TABLE sync_row(kind TEXT, k TEXT, owner INTEGER NOT NULL, doc TEXT NOT NULL, base TEXT NOT NULL DEFAULT 'null',
 stamp INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 0, op TEXT, conflict INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(kind,k));
CREATE INDEX sync_outbox ON sync_row(dirty,conflict,kind);
CREATE TABLE sync_log(seq INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT,k TEXT,patch TEXT NOT NULL);
CREATE TABLE sync_receipt(op TEXT PRIMARY KEY,stamp INTEGER NOT NULL);
CREATE TABLE sync_stage(seq INTEGER PRIMARY KEY,kind TEXT,k TEXT,patch TEXT NOT NULL);
CREATE TABLE sync_snapshot(slot INTEGER,seq INTEGER,kind TEXT,k TEXT,doc TEXT,PRIMARY KEY(slot,seq));
CREATE TABLE sync_blob(path TEXT PRIMARY KEY, digest TEXT NOT NULL, size INTEGER NOT NULL, present INTEGER NOT NULL);
CREATE INDEX sync_digest ON sync_blob(digest,present);
CREATE TABLE sync_meta(k TEXT PRIMARY KEY,v TEXT NOT NULL);
CREATE TABLE sync_session(token_hash TEXT PRIMARY KEY,expires INTEGER NOT NULL,proof BLOB NOT NULL);
CREATE TABLE sync_archive(id INTEGER PRIMARY KEY,owner INTEGER, kind TEXT,k TEXT, doc TEXT,created INTEGER);
