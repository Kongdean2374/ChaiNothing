-- Transient command table: no play history is retained.
CREATE TABLE sync_commands (
  player_id TEXT PRIMARY KEY NOT NULL,
  expected_sequence INTEGER NOT NULL,
  expected_counter INTEGER NOT NULL,
  expected_key_id TEXT NOT NULL,
  next_counter INTEGER NOT NULL,
  elapsed_delta INTEGER NOT NULL CHECK(elapsed_delta BETWEEN 0 AND 9007199254740991),
  taps_delta INTEGER NOT NULL CHECK(taps_delta BETWEEN 0 AND 9007199254740991),
  now_ms INTEGER NOT NULL CHECK(now_ms >= 0)
) WITHOUT ROWID;

CREATE TRIGGER apply_sync_command AFTER INSERT ON sync_commands
BEGIN
  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM players p JOIN devices d ON d.player_id = p.player_id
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

  INSERT INTO sync_budget(singleton, utc_day, accepted_batches)
    VALUES (1, date(NEW.now_ms / 1000, 'unixepoch'), 0)
    ON CONFLICT(singleton) DO UPDATE SET
      utc_day = excluded.utc_day, accepted_batches = 0
    WHERE sync_budget.utc_day < excluded.utc_day;

  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM sync_budget WHERE singleton = 1
      AND utc_day = date(NEW.now_ms / 1000, 'unixepoch')
      AND accepted_batches < 500
  ) THEN RAISE(ABORT, 'sync_budget_exhausted') END;

  UPDATE sync_budget SET accepted_batches = accepted_batches + 1 WHERE singleton = 1;
  UPDATE devices SET assertion_counter = NEW.next_counter WHERE player_id = NEW.player_id;
  UPDATE players SET elapsed_ms = elapsed_ms + NEW.elapsed_delta,
    taps = taps + NEW.taps_delta, sequence = sequence + 1,
    version = version + 1, last_sync_ms = NEW.now_ms WHERE player_id = NEW.player_id;
  DELETE FROM sync_commands WHERE player_id = NEW.player_id;
END;
