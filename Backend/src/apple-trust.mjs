import {X509Certificate,createHash} from 'node:crypto';
const fingerprint=bytes=>createHash('sha256').update(bytes).digest('hex');
const validPin=s=>typeof s==='string'&&/^[0-9a-f]{64}$/.test(s);
function pinned(cert,pins){return pins.includes(fingerprint(cert.raw));}
function current(cert,now){return Number.isFinite(now)&&now>=Date.parse(cert.validFrom)&&now<Date.parse(cert.validTo);}
function cert(bytes){if(!(bytes instanceof Uint8Array)||!bytes.length||bytes.length>8192)throw Error('Certificate bounds');const c=new X509Certificate(bytes);if(!Buffer.from(bytes).equals(c.raw))throw Error('Expected exact DER');return c;}
function pins(values){if(!Array.isArray(values)||!values.length||values.length>8||!values.every(validPin))throw Error('Missing reviewed certificate pins');return Object.freeze([...values]);}
function childOf(child,parent){return child.checkIssued(parent)&&child.verify(parent.publicKey);}
// Exact, independently reviewed certificate pins, NOT TLS trust alone.
// No pins are supplied by an HTTP client. Rotation requires a reviewed update.
export function makeGameCenterResolver({leafPins,send=fetch,now=Date.now}){
 const trusted=pins(leafPins), cache=new Map();
 return async url=>{
  try{
   if(!(url instanceof URL)||url.protocol!=='https:'||url.hostname!=='static.gc.apple.com'||url.port||url.username||url.password||url.search||url.hash||url.href.length>2048)return null;
   const stamp=now(),id=url.href,hit=cache.get(id);
   if(hit&&stamp<hit.until&&stamp>=hit.created)return hit.key;
   cache.delete(id);
   const response=await send(id,{redirect:'error',signal:AbortSignal.timeout(5000)});
   if(!response.ok||!response.body)return null;
   const reader=response.body.getReader();let size=0;const chunks=[];
   try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>8192)return null;chunks.push(value);}}
   finally{await reader.cancel().catch(()=>{});}
   const c=cert(Buffer.concat(chunks));
   if(c.ca||!current(c,stamp)||!pinned(c,trusted)||c.publicKey.asymmetricKeyType!=='rsa'||c.publicKey.asymmetricKeyDetails?.modulusLength<2048)return null;
   const key=await crypto.subtle.importKey('spki',c.publicKey.export({type:'spki',format:'der'}),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['verify']);
   const control=response.headers.get('cache-control')||'';
   const maxAge=control.match(/(?:^|,)\s*max-age=(\d+)/i);
   const age=Math.max(0,Number(response.headers.get('age')||0));
   const ttl=/no-store|no-cache/i.test(control)||!maxAge||!Number.isFinite(age)?0:Math.max(0,Math.min(3600,Number(maxAge[1])-age))*1000;
   if(ttl>0){if(cache.size>=8)cache.delete(cache.keys().next().value);cache.set(id,{key,created:stamp,until:Math.min(stamp+ttl,Date.parse(c.validTo))});}
   return key;
  }catch{return null;}
 };
}
// Bounded DER reader used only to locate one extension in a parsed certificate.
function item(b,p){
 if(p+2>b.length)throw Error('Truncated DER');
 const tag=b[p++];if((tag&31)===31)throw Error('Unsupported tag');
 let n=b[p++];
 if(n&128){const k=n&127;if(!k||k>3||p+k>b.length||b[p]===0)throw Error('Invalid DER length');n=0;for(let i=0;i<k;i++)n=n*256+b[p++];if(n<128)throw Error('Noncanonical DER');}
 if(p+n>b.length)throw Error('Truncated DER value');
 return {tag,value:b.subarray(p,p+n),next:p+n};
}
function children(b){const out=[];for(let p=0;p<b.length;){if(out.length>=64)throw Error('DER complexity');const e=item(b,p);out.push(e);p=e.next;}return out;}
function single(b,tag){const e=item(b,0);if(e.tag!==tag||e.next!==b.length)throw Error('Unexpected DER');return e.value;}
export function extractAttestationNonce(raw){
 const top=children(single(raw,48));if(top.length!==3||top[0].tag!==48)throw Error('Invalid certificate');
 const tbs=children(top[0].value),ext=tbs.filter(x=>x.tag===163);if(ext.length!==1)throw Error('Missing extensions');
 const matches=children(single(ext[0].value,48)).filter(e=>{
  if(e.tag!==48)throw Error('Invalid extension');
  const parts=children(e.value);
  return parts[0]?.tag===6&&Buffer.from(parts[0].value).toString('hex')==='2a864886f763640802';
 });
 if(matches.length!==1)throw Error('Missing/duplicate nonce extension');
 const fields=children(matches[0].value);
 if(fields.length!==2&&fields.length!==3)throw Error('Invalid nonce extension');
 if(fields.length===3&&(fields[1].tag!==1||fields[1].value.length!==1))throw Error('Invalid critical flag');
 const value=fields.at(-1);if(value.tag!==4)throw Error('Invalid extension value');
 const nonce=single(single(single(value.value,48),161),4);
 if(nonce.length!==32)throw Error('Invalid nonce size');
 return nonce;
}
// Partial App Attest chain validator. Exact root AND intermediate pins limit
// trust to reviewed issuing authorities. Not a general RFC5280 path validator.
// Receipt CMS verification is a separate mandatory adapter, not a boolean
// accepted from a client. Production remains disabled.
export function makeAppAttestChainVerifier({rootDER,rootPin,intermediatePins,verifyReceipt,now=Date.now}){
 if(!validPin(rootPin)||typeof verifyReceipt!=='function')throw Error('Missing trusted root/receipt policy');
 const root=cert(rootDER), intermediates=pins(intermediatePins);
 if(!root.ca||!pinned(root,[rootPin])||!childOf(root,root))throw Error('Untrusted root');
 return async ({chain,receipt,environment,appId})=>{
  try{
   if(!Array.isArray(chain)||chain.length!==2||!(receipt instanceof Uint8Array)||!receipt.length||receipt.length>32768)return null;
   const leaf=cert(chain[0]),intermediate=cert(chain[1]),stamp=now();
   if(![leaf,intermediate,root].every(c=>current(c,stamp))||leaf.ca||!intermediate.ca||!pinned(intermediate,intermediates)||!childOf(leaf,intermediate)||!childOf(intermediate,root))return null;
   if(leaf.publicKey.asymmetricKeyType!=='ec'||leaf.publicKey.asymmetricKeyDetails?.namedCurve!=='prime256v1')return null;
   const jwk=leaf.publicKey.export({format:'jwk'});
   if(jwk.crv!=='P-256')return null;
   const x=Buffer.from(jwk.x,'base64url'),y=Buffer.from(jwk.y,'base64url');
   if(x.length!==32||y.length!==32)return null;
   const publicPoint=Uint8Array.from(Buffer.concat([Buffer.from([4]),x,y]));
   const nonce=Uint8Array.from(extractAttestationNonce(leaf.raw));
   if(await verifyReceipt({receipt,environment,appId,publicPoint,leafDER:leaf.raw,now:stamp})!==true)return null;
   return {nonce,publicPoint,receiptVerified:true};
  }catch{return null;}
 };
}
