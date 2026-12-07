// Narrow certificate signature adapter: use native WebCrypto SPKI import,
// avoiding workerd's X509Certificate.publicKey EC-curve compatibility bug.
// X509Certificate still parses the certificate and exposes CA and validity.
// This is not general PKIX validation. Callers enforce exact trust pins.
import {X509Certificate} from 'node:crypto';
const O={rsa:'2a864886f70d010101',ec:'2a8648ce3d0201',p256:'2a8648ce3d030107',p384:'2b81040022',rsa256:'2a864886f70d01010b',rsa384:'2a864886f70d01010c',ec256:'2a8648ce3d040302',ec384:'2a8648ce3d040303'};
const eq=(a,b)=>Buffer.from(a).equals(Buffer.from(b));
function read(b,p){
 const start=p;if(p+2>b.length)throw Error('DER truncated');
 const tag=b[p++];if((tag&31)===31)throw Error('DER tag');
 let n=b[p++];if(n&128){const k=n&127;if(!k||k>3||p+k>b.length||b[p]===0)throw Error('DER length');n=0;for(let i=0;i<k;i++)n=n*256+b[p++];if(n<128)throw Error('DER length');}
 if(p+n>b.length)throw Error('DER truncated');
 return {tag,value:b.subarray(p,p+n),raw:b.subarray(start,p+n),next:p+n};
}
function list(b){const out=[];for(let p=0;p<b.length;){if(out.length>=64)throw Error('DER count');const x=read(b,p);out.push(x);p=x.next;}return out;}
function tag(x,t){if(x?.tag!==t)throw Error('DER type');return x.value;}
function one(b,t){const x=read(b,0);if(x.next!==b.length)throw Error('DER trailing');tag(x,t);return x;}
function seq(x,n){const a=list(tag(x,48));if(n!==undefined&&a.length!==n)throw Error('DER sequence count');return a;}
function oid(x){return Buffer.from(tag(x,6)).toString('hex');}
function alg(x){const a=seq(x);if(a.length<1||a.length>2)throw Error('Algorithm');return {id:oid(a[0]),param:a[1]};}
function nullOrAbsent(x){return !x||(x.tag===5&&x.value.length===0);}
function bitString(x){const b=tag(x,3);if(!b.length||b[0]!==0)throw Error('BIT STRING');return b.subarray(1);}
function parse(raw){
 const [tbs,outer,sig]=seq(one(raw,48),3),t=seq(tbs);
 const i=t[0].tag===160?1:0;
 if(!eq(t[i+1].raw,outer.raw))throw Error('Signature algorithm mismatch');
 const serial=tag(t[i],2),issuer=t[i+2],subject=t[i+4],spki=t[i+5];
 tag(issuer,48);tag(subject,48);
 const [keyAlg,keyBits]=seq(spki,2),key=alg(keyAlg),point=bitString(keyBits);
 let kind,curve;
 if(key.id===O.ec){curve=oid(key.param)===O.p256?'P-256':oid(key.param)===O.p384?'P-384':null;if(!curve||point[0]!==4||point.length!==(curve==='P-256'?65:97))throw Error('Unsupported EC point');kind='EC';}
 else if(key.id===O.rsa&&nullOrAbsent(key.param)){kind='RSA';}
 else throw Error('Unsupported SPKI');
 return {tbs:tbs.raw,signature:bitString(sig),signatureAlg:alg(outer),serial,issuer:issuer.raw,subject:subject.raw,spki:spki.raw,kind,curve,point};
}
export function inspectCertificate(bytes){
 if(!(bytes instanceof Uint8Array)||!bytes.length||bytes.length>8192)throw Error('Certificate bounds');
 const c=new X509Certificate(bytes);
 if(!eq(c.raw,bytes))throw Error('Expected exact DER');
 return {...parse(c.raw),raw:c.raw,ca:c.ca,validFrom:c.validFrom,validTo:c.validTo};
}
export async function importCertificateKey(c,hash='SHA-256'){
 const options=c.kind==='EC'?{name:'ECDSA',namedCurve:c.curve}:{name:'RSASSA-PKCS1-v1_5',hash};
 const key=await crypto.subtle.importKey('spki',c.spki,options,false,['verify']);
 if(c.kind==='RSA'&&key.algorithm.modulusLength<2048)throw Error('Weak RSA key');
 return key;
}
export function ecSignatureRaw(der,width){
 if(![32,48].includes(width))throw Error('Unsupported signature width');
 const ints=seq(one(der,48),2),raw=new Uint8Array(width*2);
 for(let i=0;i<2;i++){
  let b=tag(ints[i],2);
  if(!b.length||b[0]&128)throw Error('Negative/empty integer');
  if(b.length>1&&b[0]===0){if(!(b[1]&128))throw Error('Noncanonical integer');b=b.subarray(1);}
  if(b.length>width||!b.some(Boolean))throw Error('Invalid integer');
  raw.set(b,i*width+width-b.length);
 }
 return raw;
}
export async function verifyCertificateSignature(c,data,signature,hash){
 try{
  const key=await importCertificateKey(c,hash);
  const algorithm=c.kind==='EC'?{name:'ECDSA',hash}:{name:'RSASSA-PKCS1-v1_5'};
  const sig=c.kind==='EC'?ecSignatureRaw(signature,c.curve==='P-256'?32:48):signature;
  return await crypto.subtle.verify(algorithm,key,sig,data);
 }catch{return false;}
}
export async function certificateIssuedBy(child,parent){
 try{
  if(!eq(child.issuer,parent.subject))return false;
  const a=child.signatureAlg;
  let hash;
  if(parent.kind==='EC'&&!a.param)hash=a.id===O.ec256?'SHA-256':a.id===O.ec384?'SHA-384':null;
  else if(parent.kind==='RSA'&&nullOrAbsent(a.param))hash=a.id===O.rsa256?'SHA-256':a.id===O.rsa384?'SHA-384':null;
  if(!hash)return false;
  return await verifyCertificateSignature(parent,child.tbs,child.signature,hash);
 }catch{return false;}
}
