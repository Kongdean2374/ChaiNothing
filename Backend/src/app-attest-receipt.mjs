import {X509Certificate} from 'node:crypto';
// Parse only a CMS payload that has ALREADY passed trusted signature/chain
// verification to Apple Root CA G3. Never interpret a client-supplied boolean.
function item(b,p){
 if(p+2>b.length)throw Error('DER truncated');
 const tag=b[p++];let n=b[p++];
 if(n&128){const k=n&127;if(!k||k>3||p+k>b.length||b[p]===0)throw Error('DER length');n=0;for(let i=0;i<k;i++)n=n*256+b[p++];if(n<128)throw Error('DER length');}
 if(p+n>b.length)throw Error('DER truncated');
 return {tag,value:b.subarray(p,p+n),next:p+n};
}
function single(b,tag){const x=item(b,0);if(x.tag!==tag||x.next!==b.length)throw Error('DER shape');return x.value;}
function children(b){const list=[];for(let p=0;p<b.length;){if(list.length>=64)throw Error('DER complexity');const x=item(b,p);list.push(x);p=x.next;}return list;}
function uint(x){if(x.tag!==2||!x.value.length||x.value.length>4||x.value[0]&128||(x.value.length>1&&x.value[0]===0&&!(x.value[1]&128)))throw Error('DER integer');return x.value.reduce((n,v)=>n*256+v,0);}
function string(b){return new TextDecoder('utf-8',{fatal:true}).decode(b);}
function point(c){const j=c.publicKey.export({format:'jwk'});if(j.kty!=='EC'||j.crv!=='P-256')throw Error('Receipt key');const x=Buffer.from(j.x,'base64url'),y=Buffer.from(j.y,'base64url');if(x.length!==32||y.length!==32)throw Error('Receipt key');return Buffer.concat([Buffer.from([4]),x,y]);}
export function checkTrustedReceiptPayload(payload,{appId,publicPoint,now}){
 try{
  if(!(payload instanceof Uint8Array)||!payload.length||payload.length>32768||typeof appId!=='string'||!(publicPoint instanceof Uint8Array)||publicPoint.length!==65||!Number.isSafeInteger(now))return false;
  const fields=new Map();
  for(const field of children(single(payload,49))){
   if(field.tag!==48)throw Error('Receipt field');
   const parts=children(field.value);
   if(parts.length!==3||parts[2].tag!==4)throw Error('Receipt field');
   const type=uint(parts[0]);uint(parts[1]);
   if(fields.has(type))throw Error('Duplicate receipt field');
   fields.set(type,parts[2].value);
  }
  if(string(fields.get(2))!==appId||string(fields.get(6))!=='ATTEST')return false;
  const time=string(fields.get(12));
  if(!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(time))return false;
  const created=Date.parse(time);
  if(!Number.isFinite(created)||new Date(created).toISOString()!==(time.includes('.')?time:time.replace('Z','.000Z'))||created>now||now-created>300000)return false;
  const raw=fields.get(3),cert=new X509Certificate(raw);
  return Buffer.from(raw).equals(cert.raw)&&point(cert).equals(Buffer.from(publicPoint));
 }catch{return false;}
}
export function makeReceiptVerifier({verifyCMS}){
 if(typeof verifyCMS!=='function')throw Error('Missing trusted CMS verifier');
 return async context=>{
  try{
   const payload=await verifyCMS(context.receipt,{now:context.now});
   return checkTrustedReceiptPayload(payload,context);
  }catch{return false;}
 };
}
// No production CMS adapter yet; receipt format must be confirmed with real samples.
