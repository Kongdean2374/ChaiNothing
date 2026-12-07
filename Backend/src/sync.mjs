// Pure policy only. Not an authentication or attestation implementation.
// All 'now' and 'player' values must come from the server/database.
export const MIN_SYNC_MS = 5 * 60 * 1000;
export const DAILY_BATCH_LIMIT = 500;
const MAX = Number.MAX_SAFE_INTEGER;
const CLOCK_SLACK_MS = 5000;

function validInt(value) {
  return Number.isSafeInteger(value) && value >= 0;
}
function failure(code) { return { ok: false, code }; }

export function planSync(player, batch, now) {
  if (!player || !batch || !validInt(now) ||
      !['elapsedMs','taps','sequence','lastSyncMs','version'].every(k => validInt(player[k])) ||
      !['sequence','elapsedMs','taps','clockAnomalies'].every(k => validInt(batch[k]))) {
    return failure('invalid');
  }
  if (player.status !== 'active') return failure('restricted');
  if (batch.sequence <= player.sequence) return failure('replay');
  if (player.sequence === MAX || batch.sequence !== player.sequence + 1) return failure('sequence_gap');
  if (now < player.lastSyncMs) return failure('server_clock');
  const window = now - player.lastSyncMs;
  if (window < MIN_SYNC_MS) return failure('rate_limited');
  if (batch.clockAnomalies > 0) return failure('review');
  if (batch.elapsedMs > Math.min(MAX, window + CLOCK_SLACK_MS)) return failure('time_outside_window');
  // No CPS threshold: physical auto-clickers and multi-touch are allowed.
  if (batch.elapsedMs === 0 && batch.taps > 0) return failure('invalid_duration');
  if (batch.elapsedMs === 0 && batch.taps === 0) return failure('empty');
  if (batch.elapsedMs > MAX - player.elapsedMs ||
      batch.taps > MAX - player.taps || player.version === MAX) return failure('overflow');
  return {
    ok: true,
    next: {
      elapsedMs: player.elapsedMs + batch.elapsedMs,
      taps: player.taps + batch.taps,
      sequence: batch.sequence,
      lastSyncMs: now,
      version: player.version + 1
    }
  };
}
