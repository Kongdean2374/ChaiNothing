import { planSync } from './sync.mjs';

// Internal service only. 'identity' and 'assertion' MUST be produced by
// real trusted verifiers, never decoded directly from user JSON.
export async function commitVerifiedBatch(db, identity, assertion, batch, now, nonce) {
  if (typeof nonce !== 'string' || !/^[a-f0-9]{64}$/.test(nonce) || !identity || !assertion || typeof identity.playerId !== 'string' ||
      typeof assertion.keyId !== 'string' ||
      !Number.isSafeInteger(assertion.counter) ||
      assertion.counter < 1 || assertion.counter > 4294967295) {
    return { ok:false, code:'invalid_verified_context' };
  }
  const row = await db.prepare(
    'SELECT p.*, d.key_id, d.assertion_counter FROM players p JOIN devices d ON d.player_id = p.player_id WHERE p.player_id = ?'
  ).bind(identity.playerId).first();
  if (!row || row.key_id !== assertion.keyId) return { ok:false, code:'not_enrolled' };
  if (assertion.counter <= row.assertion_counter) return { ok:false, code:'assertion_replay' };
  const player = {
    elapsedMs:row.elapsed_ms, taps:row.taps, sequence:row.sequence,
    lastSyncMs:row.last_sync_ms, version:row.version, status:row.status
  };
  const plan = planSync(player, batch, now);
  if (!plan.ok) return plan;
  // A single SQL statement invokes a transactional trigger. The trigger
  // rechecks sequence, status, device counter and budget against current rows.
  try {
    await db.prepare(
      'INSERT INTO challenged_sync_commands(player_id,key_id,nonce,expected_sequence,expected_counter,next_counter,elapsed_delta,taps_delta,now_ms) VALUES(?,?,?,?,?,?,?,?,?)'
    ).bind(identity.playerId, assertion.keyId, nonce, row.sequence, row.assertion_counter, assertion.counter,
      batch.elapsedMs, batch.taps, now).run();
  } catch (error) {
    const message = String(error);
    if (message.includes('challenge_invalid')) return {ok:false,code:'challenge_invalid'};
    if (message.includes('sync_conflict')) return {ok:false,code:'sync_conflict'};
    if (message.includes('sync_budget_exhausted')) return {ok:false,code:'sync_budget_exhausted'};
    throw error;
  }
  return plan;
}
