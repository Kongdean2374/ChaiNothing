// Internal HTTP adapter. Not wired to the deployed Worker until trusted
// Apple adapters and real-device acceptance tests have passed.
const routes=new Set(['/v1/enrollment/challenge','/v1/enroll','/v1/sync/challenge','/v1/sync','/v1/status']);
const respond=(body,status=200)=>Response.json(body,{status,headers:{'Cache-Control':'no-store'}});
const fail=(code,status)=>respond({ok:false,code},status);
function decode(s,max){
 if(typeof s!=='string'||s.length>Math.ceil(max/3)*4||! /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(s))throw Error('invalid encoding');
 const raw=Uint8Array.from(atob(s),c=>c.charCodeAt(0));
 if(!raw.length||raw.length>max)throw Error('invalid encoding');
 return raw;
}
async function body(request){
 if(request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')throw Error('content type');
 const limit=96*1024;
 const length=request.headers.get('content-length');
 if(length!==null&&(!/^\d+$/.test(length)||Number(length)>limit))throw Error('body size');
 if(!request.body)throw Error('body missing');
 const reader=request.body.getReader(),chunks=[];let n=0;
 try{
  for(;;){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>limit)throw Error('body size');chunks.push(value);}
 }finally{await reader.cancel().catch(()=>{});}
 const bytes=new Uint8Array(n);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
 const value=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
 if(!value||typeof value!=='object'||Array.isArray(value))throw Error('invalid object');
 return value;
}
const fields=(v,keys)=>v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
function parse(v,path){
 const extra=path==='/v1/enroll'?['nonce','attestation']:path==='/v1/sync'?['nonce','batch','assertion']:[];
 if(!fields(v,['proof','keyId',...extra])||!fields(v.proof,['teamPlayerId','timestamp','publicKeyURL','salt','signature'])||typeof v.keyId!=='string'||v.keyId.length!==44)throw Error('invalid shape');
 if(extra.length&& (typeof v.nonce!=='string'||! /^[a-f0-9]{64}$/.test(v.nonce)))throw Error('invalid nonce');
 if(path==='/v1/enroll')return {...v,attestation:decode(v.attestation,65536)};
 if(path==='/v1/sync'){
  const keys=['sequence','elapsedMs','taps','clockAnomalies'];
  if(!fields(v.batch,keys)||!keys.every(k=>Number.isSafeInteger(v.batch[k])&&v.batch[k]>=0))throw Error('invalid batch');
  return {...v,assertion:decode(v.assertion,8192)};
 }
 return v;
}
export function makeCompetitionHttp({enrollment,competition,enabled=false}={}){
 return async request=>{
  const url=new URL(request.url),path=url.pathname;
  if(!routes.has(path))return fail('not_found',404);
  if(enabled!==true||!enrollment||!competition)return fail('competition_not_enabled',503);
  if(request.method!=='POST')return fail('method_not_allowed',405);
  if(url.search)return fail('invalid_request',400);
  let input;try{input=parse(await body(request),path);}catch{return fail('invalid_request',400);}
  try{
   const result=path==='/v1/enrollment/challenge'?await enrollment.challenge(input):
    path==='/v1/enroll'?await enrollment.enroll(input):
    path==='/v1/sync/challenge'?await competition.challenge(input):
    path==='/v1/status'?await competition.status(input):await competition.sync(input);
   if(!result)return fail('unavailable',409);
   if(result.ok===false){
    const code=result.code;
    const status=code==='unauthorized'||code==='invalid_assertion'||code==='invalid_attestation'?403:
     code==='rate_limited'||code==='sync_budget_exhausted'||code==='enrollment_pending_capacity'?429:
     code==='storage_unavailable'||code==='server_clock'?503:409;
    return fail(code,status);
   }
   return respond(result.ok===true?result:{ok:true,...result});
  }catch{return fail('unavailable',503);}
 };
}
