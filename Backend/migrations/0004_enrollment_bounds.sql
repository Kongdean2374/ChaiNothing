-- Bounds for future enrollment; no public enrollment endpoint enabled.
-- At most 5000 players, 1 key each. Row limit is NOT a physical 50 MB quota.
CREATE TRIGGER limit_player_enrollment BEFORE INSERT ON players
WHEN (SELECT count(*) FROM players)>=5000
BEGIN SELECT RAISE(ABORT,'enrollment_capacity'); END;
CREATE TRIGGER limit_device_key_insert BEFORE INSERT ON devices
WHEN length(NEW.public_key)>512 OR length(NEW.public_key)<64
BEGIN SELECT RAISE(ABORT,'invalid_device_key_size'); END;
CREATE TRIGGER limit_device_key_update BEFORE UPDATE OF public_key ON devices
WHEN length(NEW.public_key)>512 OR length(NEW.public_key)<64
BEGIN SELECT RAISE(ABORT,'invalid_device_key_size'); END;
