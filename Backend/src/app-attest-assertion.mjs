// Cryptographic assertion core for already enrolled App Attest keys.
// NOT a complete App Attest verifier: CBOR/extension parsing, certificate
// enrollment, trusted challenge issuance/consumption and real Apple fixtures
// remain mandatory before exposing any public sync endpoint.
const bytes = x => x instanceof Uint8Array;
const hash = async x => new Uint8Array(await crypto.subtle.digest('SHA-256',x));
const join = (a,b) => { const out = new Uint8Array(a.length+b.length); out.set(a); out.set(b,a.length); return out; };
function equal(a,b) {
  if (a.length !== b.length) return false;
  let diff=0; for(let i=0;i<a.length;i++) diff |= a[i]^b[i]; return diff===0;
}
// Apple ECDSA signatures are ASN.1 DER; WebCrypto expects fixed-width r||s.
export function derToRaw(der) {
  if (!bytes(der) || der.length<8 || der.length>72 || der[0]!==0x30 || der[1]!==der.length-2) throw Error('DER sequence');
  let pos=2;
  const raw=new Uint8Array(64);
  for(let j=0;j<2;j++) {
    if (der[pos++]!==2) throw Error('DER integer');
    const len=der[pos++];
    if (!len || len>33 || pos+len>der.length) throw Error('DER length');
    let value=der.subarray(pos,pos+len); pos+=len;
    if (value[0]&128) throw Error('negative integer');
    if (value.length>1 && value[0]===0) {
      if (!(value[1]&128)) throw Error('noncanonical integer');
      value=value.subarray(1);
    }
    if (value.length>32 || !value.some(Boolean)) throw Error('invalid integer');
    raw.set(value,j*32+32-value.length);
  }
  if(pos!==der.length) throw Error('DER trailing bytes');
  return raw;
}
export async function verifyAssertionCore({authenticatorData,signature,requestBytes}, {appId,publicKey,lastCounter,allowExtensions=false}) {
  try {
    if (!bytes(authenticatorData) || (authenticatorData.length<37 || authenticatorData.length>4096) ||
        !bytes(requestBytes) || !requestBytes.length || requestBytes.length>16384 ||
        typeof appId!=='string' || !appId.length ||
        !Number.isInteger(lastCounter) || lastCounter<0 || lastCounter>=4294967295 ||
        publicKey?.type!=='public' || publicKey.algorithm.name!=='ECDSA' ||
        publicKey.algorithm.namedCurve!=='P-256') return null;
    const rpHash=await hash(new TextEncoder().encode(appId));
    if (!equal(authenticatorData.subarray(0,32),rpHash)) return null;
    // iOS 27 can set both AT and ED in assertions. The bytes after the
    // counter are the signed extensions, not a credential block.
    const flags=authenticatorData[32],extended=authenticatorData.length>37;
    if ((flags&0x40) && (!(flags&0x80)||!extended)) return null;
    if (Boolean(flags&0x80)!==extended) return null;
    if (extended&&!allowExtensions) return null;
    const counter=new DataView(authenticatorData.buffer,authenticatorData.byteOffset,37).getUint32(33,false);
    if(counter<=lastCounter) return null;
    const nonce=await hash(join(authenticatorData,await hash(requestBytes)));
    // WebCrypto hashes its input. This follows the nonce-as-message variant;
    // production must confirm against genuine Apple assertion test vectors.
    const valid=await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},publicKey,derToRaw(signature),nonce);
    return valid?{counter}:null;
  } catch {return null;}
}
