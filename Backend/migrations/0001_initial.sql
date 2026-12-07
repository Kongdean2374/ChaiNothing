-- Dedicated ChaiNothing database only. Never apply to another application's DB.
PRAGMA foreign_keys = ON;

CREATE TABLE players (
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
CREATE TABLE devices (
  player_id TEXT PRIMARY KEY REFERENCES players(player_id) ON DELETE CASCADE,
  key_id TEXT NOT NULL UNIQUE CHECK(length(key_id) BETWEEN 1 AND 512),
  public_key BLOB NOT NULL,
  assertion_counter INTEGER NOT NULL DEFAULT 0 CHECK(assertion_counter >= 0)
) WITHOUT ROWID;

-- Pending Apple updates are coalesced into the player's current totals.
CREATE INDEX pending_publication ON players(version, published_version)
WHERE version > published_version AND status = 'active';

-- One row for the current UTC day. This is an application budget, not a Cloudflare quota.
CREATE TABLE sync_budget (
  singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
  utc_day TEXT NOT NULL,
  accepted_batches INTEGER NOT NULL DEFAULT 0 CHECK(accepted_batches BETWEEN 0 AND 500)
);
