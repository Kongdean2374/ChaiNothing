-- Competition only. Never touches local save files or purchases.
-- One bounded moderation row per player, no per-request history.
CREATE TABLE player_moderation (
 player_id TEXT PRIMARY KEY REFERENCES players(player_id) ON DELETE CASCADE,
 reason TEXT NOT NULL CHECK(reason IN ('clock_anomaly','time_outside_window','confirmed_fraud','review_cleared','ban_cleared')),
 changed_ms INTEGER NOT NULL CHECK(changed_ms>=0),
 reset_generation INTEGER NOT NULL DEFAULT 0 CHECK(reset_generation BETWEEN 0 AND 9007199254740991)
) WITHOUT ROWID;
CREATE TABLE review_commands (
 player_id TEXT PRIMARY KEY, key_id TEXT NOT NULL, nonce TEXT NOT NULL,
 expected_sequence INTEGER NOT NULL, expected_version INTEGER NOT NULL,
 expected_counter INTEGER NOT NULL, next_counter INTEGER NOT NULL,
 reason TEXT NOT NULL CHECK(reason IN ('clock_anomaly','time_outside_window')),
 now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER apply_review AFTER INSERT ON review_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM players p JOIN devices d ON p.player_id=d.player_id
 JOIN sync_challenges c ON c.player_id=p.player_id
 WHERE p.player_id=NEW.player_id AND p.status='active'
 AND p.sequence=NEW.expected_sequence AND p.version=NEW.expected_version
 AND p.version<9007199254740991 AND d.key_id=NEW.key_id AND d.assertion_counter=NEW.expected_counter
 AND NEW.next_counter>d.assertion_counter AND NEW.next_counter<=4294967295
 AND c.key_id=NEW.key_id AND c.nonce=NEW.nonce AND NEW.now_ms>=c.issued_ms AND NEW.now_ms<c.expires_ms
 AND NEW.now_ms-p.last_sync_ms>=300000
 ) THEN RAISE(ABORT,'moderation_conflict') END;
 UPDATE devices SET assertion_counter=NEW.next_counter WHERE player_id=NEW.player_id;
 UPDATE players SET status='review',version=version+1,last_sync_ms=NEW.now_ms WHERE player_id=NEW.player_id;
 INSERT INTO player_moderation(player_id,reason,changed_ms) VALUES(NEW.player_id,NEW.reason,NEW.now_ms)
 ON CONFLICT(player_id) DO UPDATE SET reason=excluded.reason,changed_ms=excluded.changed_ms;
 DELETE FROM sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM review_commands WHERE player_id=NEW.player_id;
END;
-- Internal only; caller MUST verify developer signature before insertion.
CREATE TABLE moderation_commands (
 player_id TEXT PRIMARY KEY, expected_version INTEGER NOT NULL,
 expected_status TEXT NOT NULL, action TEXT NOT NULL CHECK(action IN ('confirm_fraud','clear_review','clear_ban')),
 issued_ms INTEGER NOT NULL, expires_ms INTEGER NOT NULL, now_ms INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TRIGGER apply_moderation AFTER INSERT ON moderation_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS(
 SELECT 1 FROM players p WHERE p.player_id=NEW.player_id AND p.version=NEW.expected_version
 AND p.status=NEW.expected_status AND p.version<9007199254740991
 AND NEW.issued_ms>=0 AND NEW.expires_ms>NEW.issued_ms AND NEW.expires_ms-NEW.issued_ms<=120000
 AND NEW.now_ms>=NEW.issued_ms AND NEW.now_ms<NEW.expires_ms AND NEW.now_ms>=p.last_sync_ms
 AND ((NEW.action='confirm_fraud' AND p.status IN ('active','review'))
 OR (NEW.action='clear_review' AND p.status='review')
 OR (NEW.action='clear_ban' AND p.status='banned' AND p.published_version=0))
 ) THEN RAISE(ABORT,'moderation_conflict') END;
 INSERT INTO player_moderation(player_id,reason,changed_ms,reset_generation)
 VALUES(NEW.player_id,CASE NEW.action WHEN 'confirm_fraud' THEN 'confirmed_fraud' WHEN 'clear_review' THEN 'review_cleared' ELSE 'ban_cleared' END,NEW.now_ms,CASE WHEN NEW.action='confirm_fraud' THEN 1 ELSE 0 END)
 ON CONFLICT(player_id) DO UPDATE SET reason=excluded.reason,changed_ms=excluded.changed_ms,
 reset_generation=player_moderation.reset_generation+excluded.reset_generation;
 UPDATE players SET status=CASE WHEN NEW.action='confirm_fraud' THEN 'banned' ELSE 'active' END,
 elapsed_ms=CASE WHEN NEW.action='confirm_fraud' THEN 0 ELSE elapsed_ms END,
 taps=CASE WHEN NEW.action='confirm_fraud' THEN 0 ELSE taps END,
 version=version+1,last_sync_ms=NEW.now_ms WHERE player_id=NEW.player_id;
 DELETE FROM sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM moderation_commands WHERE player_id=NEW.player_id;
END;
