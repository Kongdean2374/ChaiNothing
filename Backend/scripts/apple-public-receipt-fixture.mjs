// Public historical Apple documentation fixture only. Never use these
// certificates or timestamps as runtime trust configuration.
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {execFileSync} from 'node:child_process';
import {X509Certificate,createHash} from 'node:crypto';
import {exactCBOR} from '../src/bounded-cbor.mjs';
import {appleAttestAnchors} from '../src/apple-attest-anchors.mjs';
import {inspectCertificate,certificateIssuedBy,verifyCertificateSignature} from '../src/certificate-webcrypto.mjs';
import {extractAttestationNonce} from '../src/apple-trust.mjs';
import {privateReviewPins,loadPrivateReceiptRoot} from '../src/private-reviewed-trust.mjs';
import {normalizeCMSReceipt} from '../src/cms-ber-envelope.mjs';
import {makePinnedCMSVerifier} from '../src/cms-receipt-verifier.mjs';
import {checkTrustedReceiptPayload} from '../src/app-attest-receipt.mjs';

const [guideFile,rootFile]=process.argv.slice(2);
if(!guideFile||!rootFile)throw Error('Public guide and Apple root files required');
const text=readFileSync(guideFile,'utf8');
if(text.length>1_000_000)throw Error('Guide bounds');
const marker='following \`attestationObject\`';
const index=text.indexOf(marker.replaceAll('\\',''));
if(index<0)throw Error('Apple guide sample marker changed');
const match=text.slice(index).match(/^[\s\S]*?^ *\x60{3}[^\n]*\n\s*"?([A-Za-z0-9+/=\r\n]+)"?\s*\n *\x60{3}/m);
if(!match)throw Error('Apple guide example encoding changed');
const raw=Buffer.from(match[1].replace(/\s/g,''),'base64');
const object=exactCBOR(raw);
if(!(object instanceof Map)||object.get('fmt')!=='apple-appattest')throw Error('Unexpected sample');
const statement=object.get('attStmt'),chain=statement.get('x5c'),receipt=statement.get('receipt');
if(!Array.isArray(chain)||chain.length!==2||!(receipt instanceof Uint8Array)||!receipt.length||receipt.length>32768)throw Error('Missing public sample receipt');
const pin=b=>createHash('sha256').update(b).digest('hex');
const root=readFileSync(rootFile);
if(pin(root)!=='63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179')throw Error('Apple Root G3 fingerprint mismatch');
const anchors=await appleAttestAnchors();
const leaf=inspectCertificate(chain[0]),issuer=inspectCertificate(chain[1]),attestRoot=inspectCertificate(anchors.rootDER);
if(!anchors.intermediatePins.includes(pin(chain[1]))||!await certificateIssuedBy(leaf,issuer)||!await certificateIssuedBy(issuer,attestRoot))throw Error('Public sample App Attest chain failed');
console.log(JSON.stringify({sampleBytes:raw.length,receiptBytes:receipt.length,attestChainSignature:true,nonceLength:extractAttestationNonce(leaf.raw).length}));
const dir=mkdtempSync(join(tmpdir(),'public-apple-fixture-'));
try {
 const p=n=>join(dir,n);
 writeFileSync(p('root.der'),root);
 writeFileSync(p('receipt.der'),receipt);
 const ssl=(...args)=>execFileSync('openssl',args,{maxBuffer:131072,stdio:['ignore','pipe','pipe']});
 writeFileSync(p('root.pem'),ssl('x509','-inform','DER','-in',p('root.der')));
 const pem=ssl('pkcs7','-inform','DER','-in',p('receipt.der'),'-print_certs').toString();
 const blocks=pem.match(/-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g)||[];
 if(!blocks.length||blocks.length>4)throw Error('Sample certificate count');
 const certs=blocks.map(x=>new X509Certificate(x));
 // Historical sample only: use the independently observed public receipt
 // creation timestamp + one second. Live verifier still uses current time.
 const stamp=Date.parse('2026-04-21T18:13:12.153Z')+1000;
 if(!Number.isSafeInteger(stamp)||certs.some(c=>stamp<Date.parse(c.validFrom)||stamp>=Date.parse(c.validTo)))throw Error('Historical sample certificate validity mismatch');
 for(const c of certs)console.log(JSON.stringify({publicCertificate:true,subject:c.subject,issuer:c.issuer,sha256:pin(c.raw),ca:c.ca,validFrom:c.validFrom,validTo:c.validTo}));
 ssl('cms','-verify','-inform','DER','-in',p('receipt.der'),'-CAfile',p('root.pem'),'-no-CApath','-no-CAstore','-attime',String(Math.floor(stamp/1000)),'-purpose','any','-signer',p('signer.pem'),'-out',p('payload.der'));
 const signers=readFileSync(p('signer.pem'),'utf8').match(/-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g)||[];
 if(signers.length!==1)throw Error('Sample signer count');
 const signer=new X509Certificate(signers[0]);
 // The owner-only policy must match this independently verified public fixture.
 // Never derive or replace configured pins from a live incoming receipt.
 if(!privateReviewPins.receiptSigner.includes(pin(signer.raw))||
    !certs.some(c=>c.ca&&privateReviewPins.receiptIntermediate.includes(pin(c.raw))))throw Error('Reviewed private pins differ from official fixture');
 const reviewedRoot=await loadPrivateReceiptRoot(async()=>new Response(root));
 if(!Buffer.from(reviewedRoot).equals(root))throw Error('Reviewed root mismatch');
 const payload=readFileSync(p('payload.der'));
 const cmsPrint=ssl('cms','-cmsout','-print','-inform','DER','-in',p('receipt.der')).toString();
 // Public documentation fixture only. Print structural algorithm and tag details,
 // not signatures, public key material, or receipt identity bytes.
 console.log(cmsPrint.split('\n').filter(l=>/\b(version:|algorithm:|object:|eContentType:|contentType:|signedAttrs:|unsignedAttrs:|signerInfos:|digestAlgorithms:)/.test(l)).slice(-70).join('\n'));
 const asn=ssl('asn1parse','-inform','DER','-in',p('payload.der'),'-i').toString();
 console.log(asn.split('\n').map(l=>l.replace(/(OCTET STRING).*$/,'$1 [content omitted]')).slice(0,120).join('\n'));
 // Show only public fixture app identifier, receipt type and creation timestamp.
 const read=(b,o)=>{const start=o;const tag=b[o++];let n=b[o++];if(n&128){const k=n&127;n=0;for(let i=0;i<k;i++)n=n*256+b[o++];}if(o+n>b.length)throw Error('DER bounds');return {tag,value:b.subarray(o,o+n),raw:b.subarray(start,o+n),next:o+n};};
 const list=b=>{const a=[];for(let o=0;o<b.length;){const x=read(b,o);a.push(x);o=x.next;}return a;};
 const fields=list(read(payload,0).value).map(x=>list(x.value));
 // OpenSSL handles BER indefinite-length containers, unlike the strict DER reader.
 const outerASN=ssl('asn1parse','-inform','DER','-in',p('receipt.der'),'-i').toString();
 console.log('CMS structure (public fixture):');
 console.log(outerASN.split('\n').filter(l=>/d=[0-4]\s/.test(l)).map(l=>l.replace(/(OCTET STRING|BIT STRING).*$/,'$1 [content omitted]')).slice(0,80).join('\n'));
 console.log('CMS header tags: '+Buffer.from(receipt.slice(0,20)).toString('hex'));
 const certObjects=certs.map(c=>inspectCertificate(c.raw));
 const signObject=inspectCertificate(signer.raw);
 console.log(JSON.stringify({signerKind:signObject.kind,signerCurve:signObject.curve,chainLinks:await Promise.all(certObjects.map(async c=>({pin:pin(c.raw),signerIssuedBy:await certificateIssuedBy(signObject,c),issuedByRoot:await certificateIssuedBy(c,inspectCertificate(root))})))}));
 for(const field of fields){
  const type=Number('0x'+field[0].value.toString('hex'));
  console.log(JSON.stringify({field:type,version:field[1]?.value.toString('hex'),tag:field[2]?.tag,bytes:field[2]?.value.length,...([2,6,12].includes(type)?{text:field[2]?.value.toString('utf8')}: {})}));
 }
 console.log(JSON.stringify({historicalCMSChain:true,signerFingerprint:pin(signer.raw),payloadBytes:payload.length,fixtureTime:new Date(stamp).toISOString()}));
 // Check reviewed owner-only pins, not dynamically derived runtime trust.
 const verify=makePinnedCMSVerifier({rootDER:root,rootPin:pin(root),signerPins:privateReviewPins.receiptSigner,intermediatePins:privateReviewPins.receiptIntermediate});
 // Public fixture only: independently inspect every CMS stage without changing
 // the verifier's fail-closed behavior or printing signature bytes.
 const normalized=normalizeCMSReceipt(receipt);
 const outer=list(read(normalized,0).value);
 const sd=list(read(outer[1].value,0).value);
 const encapsulated=list(sd[2].value);
 const normalizedPayload=read(encapsulated[1].value,0).value;
 const si=list(list(sd[4].value)[0].value);
 const hex=x=>Buffer.from(x?.value??[]).toString('hex');
 const algorithm=x=>list(x.value).map(y=>({tag:y.tag,oid:y.tag===6?hex(y):undefined}));
 const sid=list(si[1].value);
 const attrs=si[3]?.tag===160?list(si[3].value):[];
 const attributes=attrs.map(a=>{const pair=list(a.value);return {oid:hex(pair[0]),tags:list(pair[1].value).map(x=>x.tag)};});
 const sorted=attrs.every((a,i)=>i===0||Buffer.compare(Buffer.from(attrs[i-1].raw),Buffer.from(a.raw))<0);
 const signerID={issuerMatches:Buffer.from(sid[0].raw).equals(signObject.issuer),serialMatches:Buffer.from(sid[1].value).equals(signObject.serial)};
 // certificate-webcrypto exposes issuer and serial DER slices; compare them
 // directly, not human-readable distinguished name strings.
 const digestAttr=attrs.find(a=>hex(list(a.value)[0])==='2a864886f70d010904');
 const digestOK=!!digestAttr&&Buffer.from(list(list(digestAttr.value)[1].value)[0].value).equals(createHash('sha256').update(normalizedPayload).digest());
 let signatureOK=false;
 if(si[3]?.tag===160&&si[5]?.tag===4){const signed=Buffer.from(si[3].raw);signed[0]=49;signatureOK=await verifyCertificateSignature(signObject,signed,si[5].value,'SHA-256');}
 else if(si.length===5&&si[3]?.tag===48&&si[4]?.tag===4){signatureOK=await verifyCertificateSignature(signObject,normalizedPayload,si[4].value,'SHA-256');}
 console.log(JSON.stringify({normalizedBytes:normalized.length,normalizedPayloadMatches:Buffer.from(normalizedPayload).equals(payload),signerInfoTags:si.map(x=>x.tag),signerID,digestAlgorithm:algorithm(si[2]),signatureAlgorithm:si[3]?.tag===48?algorithm(si[3]):si[4]?.tag===48?algorithm(si[4]):null,attributes,sorted,digestOK,signatureOK}));
 const actual=await verify(receipt,{now:stamp});
 const cmsMatches=actual!==null&&Buffer.from(actual).equals(payload);
 const receiptBinding=checkTrustedReceiptPayload(payload,{appId:'1234567890.com.example.myapp',publicPoint:leaf.point,now:stamp});
 console.log(JSON.stringify({historicalCMSChain:true,workerCMSMatchesOpenSSL:cmsMatches,receiptBindingAtFixtureTime:receiptBinding,productionTrust:false}));
 if(!cmsMatches||!receiptBinding||!signatureOK)throw Error('Public fixture differs from current strict receipt verifier; inspect before changing runtime policy');
 const damaged=Buffer.from(normalized);const payloadOffset=damaged.indexOf(payload.subarray(0,32));
 if(payloadOffset<0)throw Error('Public sample payload location changed');
 damaged[payloadOffset+20]^=1;
 if(await verify(damaged,{now:stamp})!==null)throw Error('Tampered public fixture accepted');
 console.log('Public Apple historical receipt regression passed; no production pins updated.');
}finally{rmSync(dir,{recursive:true,force:true});}
