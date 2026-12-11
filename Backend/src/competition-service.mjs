import {verifyGameCenterProof} from './game-center-identity.mjs';
import {decodeAssertion,checkAssertionExtensions,decodeKeyId,readAssertionExtensions,ownerExtensionError} from './attestation-format.mjs';
import {verifyAssertionCore} from './app-attest-assertion.mjs';
import {issueSyncChallenge,syncRequestBytes} from './challenge.mjs';
import {commitVerifiedBatch} from './persistence.mjs';

// Internal service. Dependencies are trusted server configuration only.
// Cannot be instantiated for public competition until real Apple fixtures pass.
export function makeCompetitionService({db,appId,resolveTrustedAppleKey,policy,now=Date.now,diagnosticErrors=false}){
 if(!db||typeof appId!=='string'||!appId.endsWith('.cc.chaihome.nothing')||
 typeof resolveTrustedAppleKey!=='function'||!policy||typeof now!=='function')throw Error('Missing trusted configuration');
 async function context(proof,keyId,allowRestricted=false){
  try{decodeKeyId(keyId);}catch{return null;}
  const verified=await verifyGameCenterProof(proof,{bundleId:'cc.chaihome.nothing',now:now(),resolveTrustedAppleKey});
  if(!verified)return null;
  const row=await db.prepare('SELECT p.player_id,p.status,p.elapsed_ms,p.taps,p.sequence,p.version,p.last_sync_ms,p.published_version,COALESCE(m.reset_generation,0) AS reset_generation,d.key_id,d.public_key,d.assertion_counter FROM players p JOIN devices d ON d.player_id=p.player_id LEFT JOIN player_moderation m ON m.player_id=p.player_id WHERE p.player_id=? AND d.key_id=?').bind(verified.teamPlayerId,keyId).first();
  if(!row||(!allowRestricted&&row.status!=='active')||row.key_id!==keyId)return null;
  return row;
 }
 return Object.freeze({
  // Read-only, scoped to a fresh verified Game Center proof and its enrolled key.
  // No public route is enabled yet. Only the caller's competitive totals.
  async status({proof,keyId}){
   const row=await context(proof,keyId,true);
   if(!row)return {ok:false,code:'unauthorized'};
   return {ok:true,status:row.status,sequence:row.sequence,elapsedMs:row.elapsed_ms,taps:row.taps,
     version:row.version,publishedVersion:row.published_version,lastSyncMs:row.last_sync_ms,resetGeneration:row.reset_generation};
  },
  async challenge({proof,keyId}){
   const row=await context(proof,keyId);
   if(!row)return null;
   return issueSyncChallenge(db,{playerId:row.player_id,keyId},now());
  },
  async sync({proof,keyId,nonce,batch,assertion}){
   const row=await context(proof,keyId);
   if(!row)return {ok:false,code:'unauthorized'};
   let stage='request_encoding';
   try{
    const requestBytes=syncRequestBytes({nonce,playerId:row.player_id,keyId,batch});
    stage='assertion_cbor';
    const decoded=decodeAssertion(assertion);
    stage='assertion_extensions';
    let extensionError=null;
    try{checkAssertionExtensions(decoded.authenticatorData,policy);}catch(e){
     if(diagnosticErrors!==true)throw e;
     extensionError=e;
     if(!['category','version'].includes(e?.code))return {ok:false,code:ownerExtensionError(e)};
    }
    stage='stored_key';
    const stored=row.public_key;
    const spki=stored instanceof ArrayBuffer?stored:Uint8Array.from(stored);
    const key=await crypto.subtle.importKey('spki',spki,{name:'ECDSA',namedCurve:'P-256'},false,['verify']);
    stage='assertion_signature';
    const result=await verifyAssertionCore({...decoded,requestBytes},{appId,publicKey:key,lastCounter:row.assertion_counter,allowExtensions:true});
    if(!result)return {ok:false,code:'invalid_assertion'};
    if(extensionError)return {ok:false,code:ownerExtensionError(extensionError,readAssertionExtensions(decoded.authenticatorData))};
    return commitVerifiedBatch(db,{playerId:row.player_id},{keyId,counter:result.counter},batch,now(),nonce);
   }catch{return {ok:false,code:diagnosticErrors===true?'verification_'+stage:'verification_failed'};}
  }
 });
}
