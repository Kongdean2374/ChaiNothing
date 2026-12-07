// GameKit non-Arcade identity proof. The resolver MUST validate the Apple
// certificate chain, validity and intended signing authority before returning a key.
// No production resolver is wired yet; the HTTP routes remain disabled.
const encoder = new TextEncoder();
const MAX_AGE_MS = 5 * 60 * 1000;

export function identityPayload(teamPlayerId, bundleId, timestamp, salt) {
  const player = encoder.encode(teamPlayerId);
  const bundle = encoder.encode(bundleId);
  const result = new Uint8Array(player.length + bundle.length + 8 + salt.length);
  result.set(player);
  result.set(bundle, player.length);
  new DataView(result.buffer).setBigUint64(player.length + bundle.length, BigInt(timestamp), false);
  result.set(salt, player.length + bundle.length + 8);
  return result;
}
function decode(value, limit) {
  if (typeof value !== 'string' || value.length > limit * 2 ||
      !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) throw Error('encoding');
  const bytes = Uint8Array.from(atob(value), c => c.charCodeAt(0));
  if (!bytes.length || bytes.length > limit) throw Error('size');
  return bytes;
}
export async function verifyGameCenterProof(proof, {bundleId, now, resolveTrustedAppleKey}) {
  try {
    if (!proof || typeof proof.teamPlayerId !== 'string' || !proof.teamPlayerId.length ||
        encoder.encode(proof.teamPlayerId).length > 256 ||
        !Number.isSafeInteger(proof.timestamp) || proof.timestamp < 0 ||
        !Number.isSafeInteger(now) || proof.timestamp > now + 30000 ||
        now - proof.timestamp > MAX_AGE_MS || typeof resolveTrustedAppleKey !== 'function') return null;
    if (typeof proof.publicKeyURL !== 'string' || proof.publicKeyURL.length > 2048) return null;
    const url = new URL(proof.publicKeyURL);
    if (url.protocol !== 'https:' || url.hostname !== 'static.gc.apple.com' ||
        url.username || url.password || url.port || url.hash || url.search) return null;
    const salt = decode(proof.salt, 256);
    const signature = decode(proof.signature, 1024);
    const key = await resolveTrustedAppleKey(url);
    if (!key || key.type !== 'public' || key.algorithm.name !== 'RSASSA-PKCS1-v1_5' ||
        key.algorithm.hash.name !== 'SHA-256' || key.algorithm.modulusLength < 2048) return null;
    const valid = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, signature,
      identityPayload(proof.teamPlayerId, bundleId, proof.timestamp, salt));
    // gamePlayerId, display name and other unsigned input are deliberately excluded.
    return valid ? { teamPlayerId: proof.teamPlayerId } : null;
  } catch { return null; }
}
