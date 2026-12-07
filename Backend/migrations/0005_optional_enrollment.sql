-- Optional competitive enrollment only. No guest play data is stored here.
CREATE TABLE enrollment_challenges (
 player_id TEXT PRIMARY KEY CHECK(length(player_id) BETWEEN 1 AND 256),
 key_id TEXT NOT NULL UNIQUE CHECK(length(key_id)=44),
 nonce TEXT NOT NULL UNIQUE CHECK(length(nonce)=64),
 issued_ms INTEGER NOT NULL CHECK(issued_ms>=0),
 expires_ms INTEGER NOT NULL CHECK(expires_ms-issued_ms=120000)
) WITHOUT ROWID;
CREATE TABLE enrollment_issue_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL, now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER issue_enrollment AFTER INSERT ON enrollment_issue_commands
BEGIN
 DELETE FROM enrollment_challenges WHERE expires_ms<=NEW.now_ms;
 SELECT CASE WHEN EXISTS(SELECT 1 FROM players WHERE player_id=NEW.player_id)
 OR EXISTS(SELECT 1 FROM devices WHERE key_id=NEW.key_id)
 OR EXISTS(SELECT 1 FROM enrollment_challenges WHERE player_id=NEW.player_id AND NEW.now_ms-issued_ms<30000)
 OR EXISTS(SELECT 1 FROM enrollment_challenges WHERE key_id=NEW.key_id AND player_id<>NEW.player_id)
 THEN RAISE(ABORT,'enrollment_conflict') END;
 SELECT CASE WHEN (SELECT count(*) FROM enrollment_challenges)>=500
 AND NOT EXISTS(SELECT 1 FROM enrollment_challenges WHERE player_id=NEW.player_id)
 THEN RAISE(ABORT,'enrollment_pending_capacity') END;
 INSERT INTO enrollment_challenges VALUES(NEW.player_id,NEW.key_id,NEW.nonce,NEW.now_ms,NEW.now_ms+120000)
 ON CONFLICT(player_id) DO UPDATE SET key_id=excluded.key_id,nonce=excluded.nonce,issued_ms=excluded.issued_ms,expires_ms=excluded.expires_ms;
 DELETE FROM enrollment_issue_commands WHERE player_id=NEW.player_id;
END;
CREATE TABLE device_receipts (
 player_id TEXT PRIMARY KEY REFERENCES devices(player_id) ON DELETE CASCADE,
 receipt BLOB NOT NULL CHECK(typeof(receipt)='blob' AND length(receipt) BETWEEN 1 AND 4096)
) WITHOUT ROWID;
CREATE TABLE enrollment_commit_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL, now_ms INTEGER NOT NULL,
 public_key BLOB NOT NULL, receipt BLOB NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER commit_enrollment AFTER INSERT ON enrollment_commit_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM enrollment_challenges WHERE player_id=NEW.player_id AND key_id=NEW.key_id
 AND nonce=NEW.nonce AND NEW.now_ms>=issued_ms AND NEW.now_ms<expires_ms
 ) THEN RAISE(ABORT,'enrollment_challenge_invalid') END;
 SELECT CASE WHEN EXISTS(SELECT 1 FROM players WHERE player_id=NEW.player_id)
 OR EXISTS(SELECT 1 FROM devices WHERE key_id=NEW.key_id)
 THEN RAISE(ABORT,'enrollment_conflict') END;
 INSERT INTO players(player_id,last_sync_ms) VALUES(NEW.player_id,NEW.now_ms);
 INSERT INTO devices(player_id,key_id,public_key) VALUES(NEW.player_id,NEW.key_id,NEW.public_key);
 INSERT INTO device_receipts VALUES(NEW.player_id,NEW.receipt);
 DELETE FROM enrollment_challenges WHERE player_id=NEW.player_id;
 DELETE FROM enrollment_commit_commands WHERE player_id=NEW.player_id;
END;
