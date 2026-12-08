-- One coalesced publication cursor per player; no per-attempt history.
CREATE TABLE publication_state (
 player_id TEXT PRIMARY KEY REFERENCES players(player_id) ON DELETE CASCADE,
 target_version INTEGER NOT NULL DEFAULT 0,
 cursor INTEGER NOT NULL DEFAULT 0 CHECK(cursor BETWEEN 0 AND 23),
 attempts INTEGER NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 5),
 next_ms INTEGER NOT NULL DEFAULT 0,
 lease TEXT,
 lease_until INTEGER NOT NULL DEFAULT 0,
 blocked INTEGER NOT NULL DEFAULT 0 CHECK(blocked IN (0,1)),
 exposed INTEGER NOT NULL DEFAULT 0 CHECK(exposed IN (0,1)),
 CHECK((lease IS NULL AND lease_until=0) OR (length(lease)=64 AND lease_until>0))
) WITHOUT ROWID;
CREATE TABLE publication_budget (
 singleton INTEGER PRIMARY KEY CHECK(singleton=1),
 utc_day TEXT NOT NULL,
 requests INTEGER NOT NULL CHECK(requests BETWEEN 0 AND 500)
);
-- Reserve the daily budget before any outbound request. No refund for ambiguous
-- network failures. At most one request per lease.
CREATE TRIGGER reserve_publication_budget BEFORE UPDATE OF lease ON publication_state
WHEN NEW.lease IS NOT NULL AND (OLD.lease IS NULL OR NEW.lease<>OLD.lease)
BEGIN
 INSERT INTO publication_budget VALUES(1,date((NEW.lease_until-60000)/1000,'unixepoch'),0)
 ON CONFLICT(singleton) DO UPDATE SET utc_day=excluded.utc_day,requests=0
 WHERE publication_budget.utc_day<excluded.utc_day;
 SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM publication_budget WHERE singleton=1 AND
 utc_day=date((NEW.lease_until-60000)/1000,'unixepoch') AND requests<500)
 THEN RAISE(ABORT,'publication_budget_exhausted') END;
 UPDATE publication_budget SET requests=requests+1 WHERE singleton=1;
END;
-- A failed/partial/ambiguous Apple request can have external effects even if
-- published_version is still zero. No automatic clearance after exposure.
CREATE TRIGGER prevent_exposed_ban_clear BEFORE UPDATE OF status ON players
WHEN OLD.status='banned' AND NEW.status='active' AND EXISTS(
 SELECT 1 FROM publication_state WHERE player_id=OLD.player_id AND exposed=1)
BEGIN SELECT RAISE(ABORT,'moderation_conflict'); END;
