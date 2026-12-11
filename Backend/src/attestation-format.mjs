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
// Closed set of error codes: no raw CBOR, identities or signatures exposed.
export class ExtensionFailure extends Error {
 constructor(code){super(code);this.code=code;}
}
const extFail=code=>{throw new ExtensionFailure(code);};
function parseExtensions(auth,offset,flags,assertion=false){
 if(offset===auth.length){
  if(flags&128)extFail('ed_missing');
  return null;
 }
 // Apple samples can append signed CBOR even without ED.
 let e;try{e=exactCBOR(auth.subarray(offset),4096);}catch{extFail('cbor');}
 if(!(e instanceof Map))extFail('map');
 const categoryKeys=['apple_validation_category_01',...(assertion?['validationCategory']:[])].filter(k=>e.has(k));
 const versionKeys=['apple_bundle_version_01',...(assertion?['bundleVersion']:[])].filter(k=>e.has(k));
 if(!categoryKeys.length)extFail('category_encoding');
 if(!versionKeys.length)extFail('version_encoding');
 const categories=categoryKeys.map(k=>{
  const v=e.get(k);
  if(v instanceof Uint8Array&&v.length===4)return new DataView(v.buffer,v.byteOffset,4).getUint32(0,true);
  if(assertion&&Number.isInteger(v)&&v>=0&&v<=4294967295)return v;
  extFail('category_encoding');
 });
 const versions=versionKeys.map(k=>e.get(k));
 if(categories.some(v=>v!==categories[0]))extFail('category_encoding');
 if(versions.some(v=>typeof v!=='string'||v!==versions[0]))extFail('version_encoding');
 return {category:categories[0],version:versions[0]};
}
function validateExtensions(metadata,policy){
 if(!metadata){if(policy.requireExtensions!==false)extFail('required');return null;}
 if(!Array.isArray(policy.categories)||!policy.categories.includes(metadata.category))extFail('category');
 if(!Array.isArray(policy.versions)||!policy.versions.includes(metadata.version))extFail('version');
 return metadata;
}
function extensions(auth,offset,flags,policy){return validateExtensions(parseExtensions(auth,offset,flags),policy);}
export function readAssertionExtensions(auth){
 bytes(auth,37,4096);
 // App Attest assertions use a fixed 37-byte header, even with AT set.
 // Never parse a credential block or replace the enrolled key here.
 // Exact signed CBOR follows the header, if present. Missing extensions
 // remain subject to the existing explicit legacy policy.
 return parseExtensions(auth,37,auth[32],true);
}
export function checkAssertionExtensions(auth,policy){return validateExtensions(readAssertionExtensions(auth),policy);}
export function ownerExtensionError(error,verifiedMetadata){
 if(!(error instanceof ExtensionFailure))return 'verification_assertion_extensions';
 const allowed=['ed_missing','cbor','map','category_encoding','version_encoding','required','category','version','attested_flag'];
 if(!allowed.includes(error.code))return 'verification_assertion_extensions';
 // Include bounded numeric metadata only after the caller has verified the
 // complete assertion signature and RP ID/counter. Never echo arbitrary text.
 if(verifiedMetadata&&['category','version'].includes(error.code)){
  const {category,version}=verifiedMetadata;
  const safeVersion=typeof version==='string'&&/^\d{1,10}(?:\.\d{1,10}){0,2}$/.test(version)&&version.length<=20?version.replaceAll('.','_'):'other';
  if(Number.isInteger(category)&&category>=0&&category<=4294967295)
   return 'ext_'+error.code+'_c'+category+'_v'+safeVersion;
 }
 return 'ext_'+error.code;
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
