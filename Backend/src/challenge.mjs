const TTL_MS = 120000;
const REISSUE_MS = 30000;
export function randomNonce() {
 return Array.from(crypto.getRandomValues(new Uint8Array(32)), n=>n.toString(16).padStart(2,'0')).join('');
}
// Internal only, caller must authenticate the enrolled identity first.
export async function issueSyncChallenge(db, identity, now) {
 if (!identity || typeof identity.playerId!=='string' || typeof identity.keyId!=='string' ||
     !Number.isSafeInteger(now) || now<0 || now>Number.MAX_SAFE_INTEGER-TTL_MS) return null;
 const nonce=randomNonce();
 const result=await db.prepare(`INSERT INTO sync_challenges(player_id,key_id,nonce,issued_ms,expires_ms)
 SELECT p.player_id,d.key_id,?,?,? FROM players p JOIN devices d ON d.player_id=p.player_id
 WHERE p.player_id=? AND d.key_id=? AND p.status='active' AND ?-p.last_sync_ms>=300000
 ON CONFLICT(player_id) DO UPDATE SET key_id=excluded.key_id,nonce=excluded.nonce,
 issued_ms=excluded.issued_ms,expires_ms=excluded.expires_ms
 WHERE excluded.issued_ms-sync_challenges.issued_ms>=?`)
 .bind(nonce,now,now+TTL_MS,identity.playerId,identity.keyId,now,REISSUE_MS).run();
 return result.meta.changes===1?{nonce,expiresMs:now+TTL_MS}:null;
}
// Canonical bytes signed by App Attest. No floating values, optional fields or
// user-selected app/bundle identifier. Nonce and identity must be server checked.
export function syncRequestBytes({nonce,playerId,keyId,batch}) {
 if (!/^[0-9a-f]{64}$/.test(nonce) || typeof playerId!=='string' || !playerId ||
     typeof keyId!=='string' || !keyId ||
     !batch || !['sequence','elapsedMs','taps','clockAnomalies'].every(k=>Number.isSafeInteger(batch[k])&&batch[k]>=0))
   throw Error('invalid request');
 return new TextEncoder().encode(JSON.stringify(['chai-nothing-sync-v1',nonce,playerId,keyId,
   batch.sequence,batch.elapsedMs,batch.taps,batch.clockAnomalies]));
}
