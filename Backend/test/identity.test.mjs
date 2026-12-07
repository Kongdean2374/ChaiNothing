import test from 'node:test';
import assert from 'node:assert/strict';
import {identityPayload, verifyGameCenterProof} from '../src/game-center-identity.mjs';
test('GameKit proof validates signed fields only; rejects tampering and unsafe URL', async () => {
  const keys = await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5', modulusLength:2048,
    publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['sign','verify']);
  const now = 1700000000000;
  const salt = new Uint8Array([1,2,3,4]);
  const bundleId = 'cc.chaihome.nothing';
  const teamPlayerId = 'team-test';
  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5',keys.privateKey,
    identityPayload(teamPlayerId,bundleId,now,salt));
  const p = {teamPlayerId,timestamp:now,publicKeyURL:'https://static.gc.apple.com/test.cer',
    salt:Buffer.from(salt).toString('base64'),signature:Buffer.from(signature).toString('base64'),
    gamePlayerId:'untrusted'};
  const ctx = {bundleId,now,resolveTrustedAppleKey:async()=>keys.publicKey};
  assert.deepEqual(await verifyGameCenterProof(p,ctx),{teamPlayerId});
  assert.equal(await verifyGameCenterProof({...p,teamPlayerId:'other'},ctx),null);
  assert.equal(await verifyGameCenterProof({...p,publicKeyURL:'https://static.gc.apple.com.evil.example/test'},ctx),null);
  assert.equal(await verifyGameCenterProof(p,{...ctx,now:now+300001}),null);
  assert.equal(await verifyGameCenterProof(p,{...ctx,bundleId:'other'}),null);
  assert.equal(await verifyGameCenterProof(p,{...ctx,resolveTrustedAppleKey:undefined}),null);
});
