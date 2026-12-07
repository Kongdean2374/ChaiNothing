import {decodeCBOR,exactCBOR} from './bounded-cbor.mjs';
const enc=new TextEncoder();
const hash=async x=>new Uint8Array(await crypto.subtle.digest('SHA-256',x));
const equal=(a,b)=>a instanceof Uint8Array&&b instanceof Uint8Array&&a.length===b.length&&a.every((x,i)=>x===b[i]);
const concat=(...items)=>{const out=new Uint8Array(items.reduce((s,x)=>s+x.length,0));let i=0;for(const x of items){out.set(x,i);i+=x.length;}return out;};
function requireMap(m,keys){if(!(m instanceof Map)||m.size!==keys.length||keys.some(k=>!m.has(k)))throw Error('Unexpected CBOR fields');return m;}
function bytes(b,min,max){if(!(b instanceof Uint8Array)||b.length<min||b.length>max)throw Error('Invalid bytes');return b;}
export function decodeKeyId(s){
 if(typeof s!=='string'||! /^[A-Za-z0-9+/]{43}=$/.test(s))throw Error('Invalid key ID');
 const b=Uint8Array.from(atob(s),x=>x.charCodeAt(0));
 if(b.length!==32||btoa(String.fromCharCode(...b))!==s)throw Error('Noncanonical key ID');
 return b;
}
export function decodeAssertion(raw){
 const m=requireMap(exactCBOR(raw,8192),['signature','authenticatorData']);
 return {signature:bytes(m.get('signature'),8,72),authenticatorData:bytes(m.get('authenticatorData'),37,4096)};
}
function extensions(auth,offset,flags,policy){
 if(offset===auth.length){
  if((flags&128)||policy.requireExtensions!==false)throw Error('Missing required signed extensions');
  return null;
 }
 // Apple App Attest examples can append signed CBOR even without the ED flag.
 // Require exact CBOR consumption and policy checks regardless of flag.
 const e=exactCBOR(auth.subarray(offset),4096);
 if(!(e instanceof Map))throw Error('Invalid extensions');
 const encoded=e.get('apple_validation_category_01'),version=e.get('apple_bundle_version_01');
 if(!(encoded instanceof Uint8Array)||encoded.length!==4)throw Error('Invalid validation category encoding');
 const cat=new DataView(encoded.buffer,encoded.byteOffset,4).getUint32(0,true);
 if(!Array.isArray(policy.categories)||!policy.categories.includes(cat)||typeof version!=='string'||!Array.isArray(policy.versions)||!policy.versions.includes(version))throw Error('Unapproved app category/version');
 return {category:cat,version};
}
export function checkAssertionExtensions(auth,policy){
 bytes(auth,37,4096);
 if(auth[32]&64)throw Error('Unexpected attested credential flag');
 return extensions(auth,37,auth[32],policy);
}
// Chain validation and receipt validation must be supplied by a trusted server
// adapter, never by the caller or HTTP JSON. No production adapter is wired.
export async function verifyEnrollment(raw,{keyId,challenge,appId,environment,policy,verifyChainAndReceipt}){
 try{
  if(typeof appId!=='string'||!appId.endsWith('.cc.chaihome.nothing')||!['production','development'].includes(environment)||typeof verifyChainAndReceipt!=='function')return null;
  const key=decodeKeyId(keyId);bytes(challenge,32,32);
  const obj=requireMap(exactCBOR(raw),['fmt','attStmt','authData']);
  if(obj.get('fmt')!=='apple-appattest')return null;
  const stmt=requireMap(obj.get('attStmt'),['x5c','receipt']);
  const chain=stmt.get('x5c'),receipt=bytes(stmt.get('receipt'),1,32768);
  if(!Array.isArray(chain)||chain.length!==2)return null;
  chain.forEach(x=>bytes(x,1,8192));
  const auth=bytes(obj.get('authData'),87,8192);
  if(!equal(auth.subarray(0,32),await hash(enc.encode(appId)))||!(auth[32]&64)||new DataView(auth.buffer,auth.byteOffset,auth.byteLength).getUint32(33,false)!==0)return null;
  const aaguid=environment==='production'?concat(enc.encode('appattest'),new Uint8Array(7)):enc.encode('appattestdevelop');
  if(!equal(auth.subarray(37,53),aaguid)||auth[53]!==0||auth[54]!==32||!equal(auth.subarray(55,87),key))return null;
  const cose=decodeCBOR(auth,87,8192);
  const m=requireMap(cose.value,[1,3,-1,-2,-3]);
  if(m.get(1)!==2||m.get(3)!==-7||m.get(-1)!==1)return null;
  const point=concat(new Uint8Array([4]),bytes(m.get(-2),32,32),bytes(m.get(-3),32,32));
  if(!equal(await hash(point),key))return null;
  const metadata=extensions(auth,cose.offset,auth[32],policy);
  const nonce=await hash(concat(auth,await hash(challenge)));
  const trusted=await verifyChainAndReceipt({chain,receipt,environment,appId});
  // Adapter must verify Apple chain, certificate nonce extension and receipt.
  if(!trusted||!equal(trusted.nonce,nonce)||!equal(trusted.publicPoint,point)||trusted.receiptVerified!==true)return null;
  const publicKey=await crypto.subtle.importKey('raw',point,{name:'ECDSA',namedCurve:'P-256'},true,['verify']);
  const spki=new Uint8Array(await crypto.subtle.exportKey('spki',publicKey));
  return {keyId,publicKey,spki,metadata,environment,receipt};
 }catch{return null;}
}
