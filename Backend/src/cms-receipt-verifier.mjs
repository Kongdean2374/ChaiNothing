import {createHash} from 'node:crypto';
import {inspectCertificate as cert,certificateIssuedBy as issued,verifyCertificateSignature} from './certificate-webcrypto.mjs';
import {normalizeCMSReceipt} from './cms-ber-envelope.mjs';
// Strict signed DER subset inside bounded BER transport wrappers. No detached content, multiple signers,
// unsigned attributes, algorithm fallback, or trust from embedded certificates.
// Production Apple receipt profile and signer pins must be verified separately.
const O={signed:'2a864886f70d010702',data:'2a864886f70d010701',type:'2a864886f70d010903',digest:'2a864886f70d010904',sha256:'608648016503040201',sha384:'608648016503040202',rsa:'2a864886f70d010101',rsa256:'2a864886f70d01010b',rsa384:'2a864886f70d01010c',ec256:'2a8648ce3d040302',ec384:'2a8648ce3d040303'};
const hash=(b,a='sha256')=>createHash(a).update(b).digest();
const equal=(a,b)=>Buffer.from(a).equals(Buffer.from(b));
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
function alg(x){const a=seq(x);if(a.length<1||a.length>2||(a.length===2&&(a[1].tag!==5||a[1].value.length)))throw Error('Algorithm parameters');return oid(a[0]);}
function smallInt(x,n){const b=tag(x,2);if(b.length!==1||b[0]!==n)throw Error('Version');}
function pin(c){return hash(c.raw).toString('hex');}
function pinList(a){if(!Array.isArray(a)||!a.length||a.length>8||!a.every(x=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x)))throw Error('Missing reviewed certificate pins');return [...a];}
function valid(c,now){return Number.isSafeInteger(now)&&now>=Date.parse(c.validFrom)&&now<Date.parse(c.validTo);}
function issuerSerial(c){
 const t=seq(seq(one(c.raw,48),3)[0]);const i=t[0].tag===160?1:0;
 return {serial:tag(t[i],2),issuer:t[i+2].raw};
}
function sorted(a){for(let i=1;i<a.length;i++)if(Buffer.compare(Buffer.from(a[i-1].raw),Buffer.from(a[i].raw))>=0)throw Error('Noncanonical set');}
// Exact signer and intermediate pins are an intentionally conservative policy.
// No general PKIX validation or revocation lookup is claimed.
export function makePinnedCMSVerifier({rootDER,rootPin,signerPins,intermediatePins=[]}){
 const root=cert(rootDER),signers=pinList(signerPins),intermediates=intermediatePins.length?pinList(intermediatePins):[];
 if(pin(root)!==rootPin||!root.ca)throw Error('Untrusted CMS root');
 return async (receipt,{now})=>{
  try{
   if(!(receipt instanceof Uint8Array)||!receipt.length||receipt.length>32768||!valid(root,now)||!await issued(root,root))return null;
   const outer=seq(one(normalizeCMSReceipt(receipt),48),2);
   if(oid(outer[0])!==O.signed)return null;
   const sd=seq(one(tag(outer[1],160),48),5);smallInt(sd[0],1);
   const da=list(tag(sd[1],49));if(da.length!==1)return null;
   const digest=alg(da[0]),hashName=digest===O.sha256?'sha256':digest===O.sha384?'sha384':null;
   if(!hashName)return null;
   const enc=seq(sd[2],2);if(oid(enc[0])!==O.data)return null;
   const payload=tag(one(tag(enc[1],160),4),4);
   if(!payload.length||payload.length>16384)return null;
   const certs=list(tag(sd[3],160));if(!certs.length||certs.length>4)return null;
   const parsed=certs.map(c=>cert(c.raw));if(new Set(parsed.map(pin)).size!==parsed.length)return null;
   const si=list(tag(sd[4],49));if(si.length!==1)return null;
   const s=seq(si[0]);smallInt(s[0],1);
   // CMS permits a direct signature over eContent when signedAttrs is absent
   // for id-data. Accept only the exact five-field form; no unsigned attrs.
   const hasSignedAttrs=s.length===6&&s[3].tag===160;
   if(!hasSignedAttrs&&!(s.length===5&&s[3].tag===48&&s[4].tag===4))return null;
   const sid=seq(s[1],2),serial=tag(sid[1],2);
   const matching=parsed.filter(c=>{const id=issuerSerial(c);return equal(id.serial,serial)&&equal(id.issuer,sid[0].raw);});
   if(matching.length!==1)return null;
   const signer=matching[0];if(signer.ca||!signers.includes(pin(signer))||!valid(signer,now))return null;
   let chainOK=await issued(signer,root);
   if(!chainOK)for(const c of parsed){if(c.ca&&intermediates.includes(pin(c))&&valid(c,now)&&await issued(c,root)&&await issued(signer,c)){chainOK=true;break;}}
   if(!chainOK)return null;
   if(alg(s[2])!==digest)return null;
   let signed=payload;
   if(hasSignedAttrs){
    const attrs=list(tag(s[3],160));sorted(attrs);
    const values=new Map();
    for(const a of attrs){const pair=seq(a,2),id=oid(pair[0]);if(values.has(id))return null;const v=list(tag(pair[1],49));if(v.length!==1)return null;values.set(id,v[0]);}
    if(oid(values.get(O.type))!==O.data||!equal(tag(values.get(O.digest),4),hash(payload,hashName)))return null;
    signed=Buffer.from(s[3].raw);signed[0]=49;
   }
   const sigAlg=alg(s[hasSignedAttrs?4:3]),signature=tag(s[hasSignedAttrs?5:4],4);
   const rsa=signer.kind==='RSA';
   const ec=signer.kind==='EC';
   if(!(rsa&&(sigAlg===O.rsa||sigAlg===(hashName==='sha256'?O.rsa256:O.rsa384))||ec&&sigAlg===(hashName==='sha256'?O.ec256:O.ec384)))return null;
   if(!await verifyCertificateSignature(signer,signed,signature,hashName==='sha256'?'SHA-256':'SHA-384'))return null;
   return Uint8Array.from(payload);
  }catch{return null;}
 };
}
