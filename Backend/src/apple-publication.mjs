import {publicationPlan} from './achievement-catalog.mjs';
const origin='https://api.appstoreconnect.apple.com';
const encoder=new TextEncoder();
const b64url=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
const json64=value=>b64url(encoder.encode(JSON.stringify(value)));

// Private key must be imported from a secret by the future server entrypoint.
export async function makeAppleToken({issuerId,keyId,privateKey},nowMs=Date.now()) {
 if (!issuerId || !keyId || privateKey?.type!=='private' || privateKey.algorithm.name!=='ECDSA' ||
     privateKey.algorithm.namedCurve!=='P-256' || !Number.isSafeInteger(nowMs)) throw Error('invalid Apple configuration');
 const iat=Math.floor(nowMs/1000);
 const body=json64({alg:'ES256',kid:keyId,typ:'JWT'})+'.'+json64({iss:issuerId,iat,exp:iat+300,aud:'appstoreconnect-v1'});
 const signature=await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},privateKey,encoder.encode(body));
 return body+'.'+b64url(signature);
}

// Internal only. verifiedGamePlayerId must come from a trusted enrollment mapping.
// No network calls unless explicitly enabled and a valid trusted ID is supplied.
export async function publishPlayer({player,verifiedGamePlayerId,config,token,send=fetch}) {
 if(config?.enabled!==true || typeof config.preReleased!=='boolean' || !config.bundleId ||
    !verifiedGamePlayerId || typeof verifiedGamePlayerId!=='string' || !token) return {ok:false,code:'disabled'};
 const plan=publicationPlan(player);
 if(!plan) return {ok:false,code:'restricted'};
 const jobs=publicationJobs(plan);
 for(const job of jobs){
  const result=await submitAppleJob({job,verifiedGamePlayerId,config,token,send});
  if(!result.ok)return result;
 }
 // Caller must serialize publication per player and CAS published_version.
 // No success checkpoint on partial failure; exact totals can be retried.
 return {ok:true,version:player.version,requests:jobs.length};
}

export function publicationJobs(plan){
 return [
 ...plan.scores.map(s=>({type:'gameCenterLeaderboardEntrySubmissions',id:s.id,value:{score:String(s.score)}})),
 ...plan.achievements.map(a=>({type:'gameCenterPlayerAchievementSubmissions',id:a.id,value:{percentageAchieved:a.percentageAchieved}}))
 ];
}
export async function submitAppleJob({job,verifiedGamePlayerId,config,token,send=fetch}){
 if(config?.enabled!==true||config.bundleId!=='cc.chaihome.nothing'||typeof config.preReleased!=='boolean'||!verifiedGamePlayerId||!token||
 !['gameCenterLeaderboardEntrySubmissions','gameCenterPlayerAchievementSubmissions'].includes(job?.type))return {ok:false,code:'disabled'};
 try{
  const response=await send(origin+'/v1/'+job.type,{method:'POST',redirect:'error',
   headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
   body:JSON.stringify({data:{type:job.type,attributes:{...job.value,scopedPlayerId:verifiedGamePlayerId,bundleId:config.bundleId,vendorIdentifier:job.id,preReleased:config.preReleased}}}),
   signal:AbortSignal.timeout(10000)});
  return response.status===201?{ok:true}:{ok:false,code:'apple_rejected',status:response.status};
 }catch{return {ok:false,code:'transport'};}
}
