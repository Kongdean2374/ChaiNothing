-- Only enrolled players can obtain sync challenges. One outstanding per player.
CREATE TABLE sync_challenges (
 player_id TEXT PRIMARY KEY REFERENCES players(player_id) ON DELETE CASCADE,
 key_id TEXT NOT NULL,
 nonce TEXT NOT NULL UNIQUE CHECK(length(nonce)=64),
 issued_ms INTEGER NOT NULL,
 expires_ms INTEGER NOT NULL CHECK(expires_ms > issued_ms AND expires_ms-issued_ms <= 120000)
) WITHOUT ROWID;

-- A verified batch and its one-time challenge are consumed in the same statement.
CREATE TABLE challenged_sync_commands (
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
CREATE TRIGGER apply_challenged_sync AFTER INSERT ON challenged_sync_commands
BEGIN
 SELECT CASE WHEN NOT EXISTS (
  SELECT 1 FROM sync_challenges c WHERE c.player_id=NEW.player_id
   AND c.key_id=NEW.key_id AND c.nonce=NEW.nonce
   AND NEW.now_ms >= c.issued_ms AND NEW.now_ms < c.expires_ms
 ) THEN RAISE(ABORT,'challenge_invalid') END;
 INSERT INTO sync_commands(player_id,expected_sequence,expected_counter,expected_key_id,next_counter,elapsed_delta,taps_delta,now_ms)
 VALUES(NEW.player_id,NEW.expected_sequence,NEW.expected_counter,NEW.key_id,NEW.next_counter,NEW.elapsed_delta,NEW.taps_delta,NEW.now_ms);
 DELETE FROM sync_challenges WHERE player_id=NEW.player_id;
 DELETE FROM challenged_sync_commands WHERE player_id=NEW.player_id;
END;
