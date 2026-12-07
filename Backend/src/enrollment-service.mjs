import {verifyGameCenterProof} from './game-center-identity.mjs';
import {verifyEnrollment,decodeKeyId} from './attestation-format.mjs';
import {randomNonce} from './challenge.mjs';

const fail=code=>({ok:false,code});
const hexBytes=s=>Uint8Array.from(s.match(/../g),v=>parseInt(v,16));
function dbFailure(e){
 for(const code of ['enrollment_conflict','enrollment_pending_capacity','enrollment_challenge_invalid','enrollment_capacity','invalid_device_key_size']){
  if(String(e).includes(code))return fail(code);
 }
 return fail('storage_unavailable');
}
// Internal only: real trusted Apple adapters must be supplied by server configuration.
// No HTTP route, guest account creation, or automatic enrollment.
export function makeEnrollmentService({db,appId,environment,policy,resolveTrustedAppleKey,verifyChainAndReceipt,now=Date.now}){
 if(!db||typeof appId!=='string'||!appId.endsWith('.cc.chaihome.nothing')||
 !['development','production'].includes(environment)||!policy||
 typeof resolveTrustedAppleKey!=='function'||typeof verifyChainAndReceipt!=='function'||typeof now!=='function')throw Error('Missing trusted enrollment configuration');
 async function identity(proof,keyId){
  try{decodeKeyId(keyId);}catch{return null;}
  return verifyGameCenterProof(proof,{bundleId:'cc.chaihome.nothing',now:now(),resolveTrustedAppleKey});
 }
 return Object.freeze({
  async challenge({proof,keyId}){
   const verified=await identity(proof,keyId);
   if(!verified)return fail('unauthorized');
   const nonce=randomNonce(),stamp=now();
   if(!Number.isSafeInteger(stamp)||stamp<0||stamp>Number.MAX_SAFE_INTEGER-120000)return fail('server_clock');
   try{
    await db.prepare('INSERT INTO enrollment_issue_commands VALUES(?,?,?,?)')
     .bind(verified.teamPlayerId,keyId,nonce,stamp).run();
    return {ok:true,nonce,expiresMs:stamp+120000};
   }catch(e){return dbFailure(e);}
  },
  async enroll({proof,keyId,nonce,attestation}){
   const verified=await identity(proof,keyId);
   if(!verified)return fail('unauthorized');
   if(typeof nonce!=='string'||! /^[0-9a-f]{64}$/.test(nonce)||!(attestation instanceof Uint8Array)||attestation.length>65536)return fail('invalid_request');
   try{
    const stamp=now();
    const row=await db.prepare('SELECT issued_ms,expires_ms FROM enrollment_challenges WHERE player_id=? AND key_id=? AND nonce=?')
     .bind(verified.teamPlayerId,keyId,nonce).first();
    if(!row||stamp<row.issued_ms||stamp>=row.expires_ms)return fail('enrollment_challenge_invalid');
    const result=await verifyEnrollment(attestation,{keyId,challenge:hexBytes(nonce),appId,environment,policy,verifyChainAndReceipt});
    if(!result)return fail('invalid_attestation');
    if(result.receipt.length>4096)return fail('receipt_capacity');
    const committedAt=now();
    if(!Number.isSafeInteger(committedAt)||committedAt<stamp)return fail('server_clock');
    await db.prepare('INSERT INTO enrollment_commit_commands VALUES(?,?,?,?,?,?)')
     .bind(verified.teamPlayerId,keyId,nonce,committedAt,result.spki,result.receipt).run();
    return {ok:true,sequence:0,elapsedMs:0,taps:0,startedAtMs:committedAt};
   }catch(e){return dbFailure(e);}
  }
 });
}
