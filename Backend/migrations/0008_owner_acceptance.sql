-- Owner-only acceptance namespace. No production rows are copied or modified.

-- Derived from 0001_initial.sql
-- Dedicated ChaiNothing database only. Never apply to another application's DB.
PRAGMA foreign_keys = ON;

CREATE TABLE owner_players (
  player_id TEXT PRIMARY KEY NOT NULL CHECK(length(player_id) BETWEEN 1 AND 256),
  elapsed_ms INTEGER NOT NULL DEFAULT 0 CHECK(elapsed_ms BETWEEN 0 AND 9007199254740991),
  taps INTEGER NOT NULL DEFAULT 0 CHECK(taps BETWEEN 0 AND 9007199254740991),
  sequence INTEGER NOT NULL DEFAULT 0 CHECK(sequence BETWEEN 0 AND 9007199254740991),
  last_sync_ms INTEGER NOT NULL CHECK(last_sync_ms >= 0),
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','review','banned')),
  version INTEGER NOT NULL DEFAULT 0 CHECK(version >= 0),
  published_version INTEGER NOT NULL DEFAULT 0 CHECK(published_version BETWEEN 0 AND version)
) WITHOUT ROWID;

-- At most one competitive device per player for the first release.
CREATE TABLE owner_devices (
  player_id TEXT PRIMARY KEY REFERENCES owner_players(player_id) ON DELETE CASCADE,
  key_id TEXT NOT NULL UNIQUE CHECK(length(key_id) BETWEEN 1 AND 512),
  public_key BLOB NOT NULL,
  assertion_counter INTEGER NOT NULL DEFAULT 0 CHECK(assertion_counter >= 0)
) WITHOUT ROWID;

-- Pending Apple updates are coalesced into the player's current totals.
CREATE INDEX owner_pending_publication ON owner_players(version, published_version)
WHERE version > published_version AND status = 'active';

-- One row for the current UTC day. This is an application budget, not a Cloudflare quota.
CREATE TABLE owner_sync_budget (
  singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
  utc_day TEXT NOT NULL,
  accepted_batches INTEGER NOT NULL DEFAULT 0 CHECK(accepted_batches BETWEEN 0 AND 500)
);


-- Derived from 0002_atomic_sync.sql
-- Transient command table: no play history is retained.
CREATE TABLE owner_sync_commands (
  player_id TEXT PRIMARY KEY NOT NULL,
  expected_sequence INTEGER NOT NULL,
  expected_counter INTEGER NOT NULL,
  expected_key_id TEXT NOT NULL,
  next_counter INTEGER NOT NULL,
  elapsed_delta INTEGER NOT NULL CHECK(elapsed_delta BETWEEN 0 AND 9007199254740991),
  taps_delta INTEGER NOT NULL CHECK(taps_delta BETWEEN 0 AND 9007199254740991),
  now_ms INTEGER NOT NULL CHECK(now_ms >= 0)
) WITHOUT ROWID;

CREATE TRIGGER owner_apply_sync_command AFTER INSERT ON owner_sync_commands
BEGIN
  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM owner_players p JOIN owner_devices d ON d.player_id = p.player_id
    WHERE p.player_id = NEW.player_id AND p.status = 'active'
      AND p.sequence = NEW.expected_sequence
      AND d.assertion_counter = NEW.expected_counter AND d.key_id = NEW.expected_key_id
      AND NEW.next_counter > d.assertion_counter
      AND NEW.next_counter <= 4294967295
      AND NEW.now_ms - p.last_sync_ms >= 300000
      AND NEW.elapsed_delta <= NEW.now_ms - p.last_sync_ms + 5000
      AND NEW.elapsed_delta > 0
      AND p.elapsed_ms <= 9007199254740991 - NEW.elapsed_delta
      AND p.taps <= 9007199254740991 - NEW.taps_delta
      AND p.sequence < 9007199254740991 AND p.version < 9007199254740991
  ) THEN RAISE(ABORT, 'sync_conflict') END;

  INSERT INTO owner_sync_budget(singleton, utc_day, accepted_batches)
    VALUES (1, date(NEW.now_ms / 1000, 'unixepoch'), 0)
    ON CONFLICT(singleton) DO UPDATE SET
      utc_day = excluded.utc_day, accepted_batches = 0
    WHERE owner_sync_budget.utc_day < excluded.utc_day;

  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM owner_sync_budget WHERE singleton = 1
      AND utc_day = date(NEW.now_ms / 1000, 'unixepoch')
      AND accepted_batches < 500
  ) THEN RAISE(ABORT, 'sync_budget_exhausted') END;

  UPDATE owner_sync_budget SET accepted_batches = accepted_batches + 1 WHERE singleton = 1;
  UPDATE owner_devices SET assertion_counter = NEW.next_counter WHERE player_id = NEW.player_id;
  UPDATE owner_players SET elapsed_ms = elapsed_ms + NEW.elapsed_delta,
    taps = taps + NEW.taps_delta, sequence = sequence + 1,
    version = version + 1, last_sync_ms = NEW.now_ms WHERE player_id = NEW.player_id;
  DELETE FROM owner_sync_commands WHERE player_id = NEW.player_id;
END;


-- Derived from 0003_challenges.sql
-- Only enrolled owner_players can obtain sync challenges. One outstanding per player.
CREATE TABLE owner_sync_challenges (
 player_id TEXT PRIMARY KEY REFERENCES owner_players(player_id) ON DELETE CASCADE,
 key_id TEXT NOT NULL,
 nonce TEXT NOT NULL UNIQUE CHECK(length(nonce)=64),
 issued_ms INTEGER NOT NULL,
 expires_ms INTEGER NOT NULL CHECK(expires_ms > issued_ms AND expires_ms-issued_ms <= 120000)
) WITHOUT ROWID;

-- A verified batch and its one-time challenge are consumed in the same statement.
CREATE TABLE owner_challenged_sync_commands (
 player_id TEXT PRIMARY KEY,
 key_id TEXT NOT NULL,
 nonce TEXT NOT NULL,
 expected_sequence INTEGER NOT NULL,
 expected_counter INTEGER NOT NULL,
 next_counter INTEGER NOT NULL,
 elapsed_delta INTEGER NOT NULL,
 taps_delta INTEGER NOT NULL,
 now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER owner_apply_challenged_sync AFTER INSERT ON owner_challenged_sync_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS (
  SELECT 1 FROM owner_sync_challenges c WHERE c.player_id=NEW.player_id
   AND c.key_id=NEW.key_id AND c.nonce=NEW.nonce
   AND NEW.now_ms >= c.issued_ms AND NEW.now_ms < c.expires_ms
 ) THEN RAISE(ABORT,'challenge_invalid') END;
 INSERT INTO owner_sync_commands(player_id,expected_sequence,expected_counter,expected_key_id,next_counter,elapsed_delta,taps_delta,now_ms)
 VALUES(NEW.player_id,NEW.expected_sequence,NEW.expected_counter,NEW.key_id,NEW.next_counter,NEW.elapsed_delta,NEW.taps_delta,NEW.now_ms);
 DELETE FROM owner_sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM owner_challenged_sync_commands WHERE player_id=NEW.player_id;
END;


-- Derived from 0004_enrollment_bounds.sql
-- Bounds for future enrollment; no public enrollment endpoint enabled.
-- At most 5000 owner_players, 1 key each. Row limit is NOT a physical 50 MB quota.
CREATE TRIGGER owner_limit_player_enrollment BEFORE INSERT ON owner_players
WHEN (SELECT count(*) FROM owner_players)>=5000
BEGIN SELECT RAISE(ABORT,'enrollment_capacity'); END;
CREATE TRIGGER owner_limit_device_key_insert BEFORE INSERT ON owner_devices
WHEN length(NEW.public_key)>512 OR length(NEW.public_key)<64
BEGIN SELECT RAISE(ABORT,'invalid_device_key_size'); END;
CREATE TRIGGER owner_limit_device_key_update BEFORE UPDATE OF public_key ON owner_devices
WHEN length(NEW.public_key)>512 OR length(NEW.public_key)<64
BEGIN SELECT RAISE(ABORT,'invalid_device_key_size'); END;


-- Derived from 0005_optional_enrollment.sql
-- Optional competitive enrollment only. No guest play data is stored here.
CREATE TABLE owner_enrollment_challenges (
 player_id TEXT PRIMARY KEY CHECK(length(player_id) BETWEEN 1 AND 256),
 key_id TEXT NOT NULL UNIQUE CHECK(length(key_id)=44),
 nonce TEXT NOT NULL UNIQUE CHECK(length(nonce)=64),
 issued_ms INTEGER NOT NULL CHECK(issued_ms>=0),
 expires_ms INTEGER NOT NULL CHECK(expires_ms-issued_ms=120000)
) WITHOUT ROWID;
CREATE TABLE owner_enrollment_issue_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL, now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER owner_issue_enrollment AFTER INSERT ON owner_enrollment_issue_commands
BEGIN
 DELETE FROM owner_enrollment_challenges WHERE expires_ms<=NEW.now_ms;
 SELECT CASE WHEN EXISTS(SELECT 1 FROM owner_players WHERE player_id=NEW.player_id)
 OR EXISTS(SELECT 1 FROM owner_devices WHERE key_id=NEW.key_id)
 OR EXISTS(SELECT 1 FROM owner_enrollment_challenges WHERE player_id=NEW.player_id AND NEW.now_ms-issued_ms<30000)
 OR EXISTS(SELECT 1 FROM owner_enrollment_challenges WHERE key_id=NEW.key_id AND player_id<>NEW.player_id)
 THEN RAISE(ABORT,'enrollment_conflict') END;
 SELECT CASE WHEN (SELECT count(*) FROM owner_enrollment_challenges)>=500
 AND NOT EXISTS(SELECT 1 FROM owner_enrollment_challenges WHERE player_id=NEW.player_id)
 THEN RAISE(ABORT,'enrollment_pending_capacity') END;
 INSERT INTO owner_enrollment_challenges VALUES(NEW.player_id,NEW.key_id,NEW.nonce,NEW.now_ms,NEW.now_ms+120000)
 ON CONFLICT(player_id) DO UPDATE SET key_id=excluded.key_id,nonce=excluded.nonce,issued_ms=excluded.issued_ms,expires_ms=excluded.expires_ms;
 DELETE FROM owner_enrollment_issue_commands WHERE player_id=NEW.player_id;
END;
CREATE TABLE owner_device_receipts (
 player_id TEXT PRIMARY KEY REFERENCES owner_devices(player_id) ON DELETE CASCADE,
 receipt BLOB NOT NULL CHECK(typeof(receipt)='blob' AND length(receipt) BETWEEN 1 AND 4096)
) WITHOUT ROWID;
CREATE TABLE owner_enrollment_commit_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL, now_ms INTEGER NOT NULL,
 public_key BLOB NOT NULL, receipt BLOB NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER owner_commit_enrollment AFTER INSERT ON owner_enrollment_commit_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM owner_enrollment_challenges WHERE player_id=NEW.player_id AND key_id=NEW.key_id
 AND nonce=NEW.nonce AND NEW.now_ms>=issued_ms AND NEW.now_ms<expires_ms
 ) THEN RAISE(ABORT,'enrollment_challenge_invalid') END;
 SELECT CASE WHEN EXISTS(SELECT 1 FROM owner_players WHERE player_id=NEW.player_id)
 OR EXISTS(SELECT 1 FROM owner_devices WHERE key_id=NEW.key_id)
 THEN RAISE(ABORT,'enrollment_conflict') END;
 INSERT INTO owner_players(player_id,last_sync_ms) VALUES(NEW.player_id,NEW.now_ms);
 INSERT INTO owner_devices(player_id,key_id,public_key) VALUES(NEW.player_id,NEW.key_id,NEW.public_key);
 INSERT INTO owner_device_receipts VALUES(NEW.player_id,NEW.receipt);
 DELETE FROM owner_enrollment_challenges WHERE player_id=NEW.player_id;
 DELETE FROM owner_enrollment_commit_commands WHERE player_id=NEW.player_id;
END;


-- Derived from 0006_competition_moderation.sql
-- Competition only. Never touches local save files or purchases.
-- One bounded moderation row per player, no per-request history.
CREATE TABLE owner_player_moderation (
 player_id TEXT PRIMARY KEY REFERENCES owner_players(player_id) ON DELETE CASCADE,
 reason TEXT NOT NULL CHECK(reason IN ('clock_anomaly','time_outside_window','confirmed_fraud','review_cleared','ban_cleared')),
 changed_ms INTEGER NOT NULL CHECK(changed_ms>=0),
 reset_generation INTEGER NOT NULL DEFAULT 0 CHECK(reset_generation BETWEEN 0 AND 9007199254740991)
) WITHOUT ROWID;
CREATE TABLE owner_review_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL,
 expected_sequence INTEGER NOT NULL, expected_version INTEGER NOT NULL,
 expected_counter INTEGER NOT NULL, next_counter INTEGER NOT NULL,
 reason TEXT NOT NULL CHECK(reason IN ('clock_anomaly','time_outside_window')),
 now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER owner_apply_review AFTER INSERT ON owner_review_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM owner_players p JOIN owner_devices d ON p.player_id=d.player_id
 JOIN owner_sync_challenges c ON c.player_id=p.player_id
 WHERE p.player_id=NEW.player_id AND p.status='active'
 AND p.sequence=NEW.expected_sequence AND p.version=NEW.expected_version
 AND p.version<9007199254740991 AND d.key_id=NEW.key_id AND d.assertion_counter=NEW.expected_counter
 AND NEW.next_counter>d.assertion_counter AND NEW.next_counter<=4294967295
 AND c.key_id=NEW.key_id AND c.nonce=NEW.nonce AND NEW.now_ms>=c.issued_ms AND NEW.now_ms<c.expires_ms
 AND NEW.now_ms-p.last_sync_ms>=300000
 ) THEN RAISE(ABORT,'moderation_conflict') END;
 UPDATE owner_devices SET assertion_counter=NEW.next_counter WHERE player_id=NEW.player_id;
 UPDATE owner_players SET status='review',version=version+1,last_sync_ms=NEW.now_ms WHERE player_id=NEW.player_id;
 INSERT INTO owner_player_moderation(player_id,reason,changed_ms) VALUES(NEW.player_id,NEW.reason,NEW.now_ms)
 ON CONFLICT(player_id) DO UPDATE SET reason=excluded.reason,changed_ms=excluded.changed_ms;
 DELETE FROM owner_sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM owner_review_commands WHERE player_id=NEW.player_id;
END;
-- Internal only; caller MUST verify developer signature before insertion.
CREATE TABLE owner_moderation_commands (
 player_id TEXT PRIMARY KEY, expected_version INTEGER NOT NULL,
 expected_status TEXT NOT NULL, action TEXT NOT NULL CHECK(action IN ('confirm_fraud','clear_review','clear_ban')),
 issued_ms INTEGER NOT NULL, expires_ms INTEGER NOT NULL, now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER owner_apply_moderation AFTER INSERT ON owner_moderation_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM owner_players p WHERE p.player_id=NEW.player_id AND p.version=NEW.expected_version
 AND p.status=NEW.expected_status AND p.version<9007199254740991
 AND NEW.issued_ms>=0 AND NEW.expires_ms>NEW.issued_ms AND NEW.expires_ms-NEW.issued_ms<=120000
 AND NEW.now_ms>=NEW.issued_ms AND NEW.now_ms<NEW.expires_ms AND NEW.now_ms>=p.last_sync_ms
 AND ((NEW.action='confirm_fraud' AND p.status IN ('active','review'))
 OR (NEW.action='clear_review' AND p.status='review')
 OR (NEW.action='clear_ban' AND p.status='banned' AND p.published_version=0))
 ) THEN RAISE(ABORT,'moderation_conflict') END;
 INSERT INTO owner_player_moderation(player_id,reason,changed_ms,reset_generation)
 VALUES(NEW.player_id,CASE NEW.action WHEN 'confirm_fraud' THEN 'confirmed_fraud' WHEN 'clear_review' THEN 'review_cleared' ELSE 'ban_cleared' END,NEW.now_ms,CASE WHEN NEW.action='confirm_fraud' THEN 1 ELSE 0 END)
 ON CONFLICT(player_id) DO UPDATE SET reason=excluded.reason,changed_ms=excluded.changed_ms,
 reset_generation=owner_player_moderation.reset_generation+excluded.reset_generation;
 UPDATE owner_players SET status=CASE WHEN NEW.action='confirm_fraud' THEN 'banned' ELSE 'active' END,
 elapsed_ms=CASE WHEN NEW.action='confirm_fraud' THEN 0 ELSE elapsed_ms END,
 taps=CASE WHEN NEW.action='confirm_fraud' THEN 0 ELSE taps END,
 version=version+1,last_sync_ms=NEW.now_ms WHERE player_id=NEW.player_id;
 DELETE FROM owner_sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM owner_moderation_commands WHERE player_id=NEW.player_id;
END;

