import {createHash} from 'node:crypto';
import {inspectCertificate,certificateIssuedBy,verifyCertificateSignature} from '../src/certificate-webcrypto.mjs';
import {appleAttestAnchors} from '../src/apple-attest-anchors.mjs';
import {makeGameCenterResolver,makeAppAttestChainVerifier} from '../src/apple-trust.mjs';
import {makePinnedCMSVerifier} from '../src/cms-receipt-verifier.mjs';
import {makeReceiptVerifier} from '../src/app-attest-receipt.mjs';
import worker from '../src/worker.mjs';
import {makeOwnerAcceptanceWorker} from '../src/private-owner-worker.mjs';
import fixture from './generated-fixture.mjs';
import {exerciseCompetition} from './competition-e2e.mjs';

function ensure(x,label){if(!x)throw Error(label);}
const bytes=s=>Buffer.from(s,'base64');
const pin=b=>createHash('sha256').update(b).digest('hex');
// CI-only Worker, never part of a deploy config. No remote DB or Apple requests.
export default {async fetch(req,env){
 if(new URL(req.url).pathname!=='/smoke')return new Response(null,{status:404});
 try{
  const root=await appleAttestAnchors();
  const rootCert=inspectCertificate(root.rootDER);
  ensure(await certificateIssuedBy(rootCert,rootCert),'official anchor');
  const der=bytes(fixture.root),leaf=bytes(fixture.leaf);
  const x=inspectCertificate(leaf),ca=inspectCertificate(der);
  ensure(await certificateIssuedBy(x,ca),'fixture certificate chain');
  ensure(await verifyCertificateSignature(x,bytes(fixture.payload),bytes(fixture.signature),'SHA-256'),'RSA signature');
  const resolve=makeGameCenterResolver({leafPins:[pin(leaf)],send:async()=>new Response(leaf,{headers:{'cache-control':'max-age=60'}})});
  ensure(await resolve(new URL('https://static.gc.apple.com/fixture.cer')),'Game Center key import');
  ensure(await resolve(new URL('https://example.com/fixture.cer'))===null,'URL restriction');
  const cms=makePinnedCMSVerifier({rootDER:der,rootPin:pin(der),signerPins:[pin(leaf)]});
  const raw=bytes(fixture.cms),payload=await cms(raw,{now:Date.now()});
  ensure(payload&&Buffer.from(payload).equals(bytes(fixture.payload)),'CMS signature');
  raw[raw.length-1]^=1;
  ensure(await cms(raw,{now:Date.now()})===null,'CMS rejects tampering');
  const receipt=makeReceiptVerifier({verifyCMS:async()=>null});
  const attest=makeAppAttestChainVerifier({...root,verifyReceipt:receipt});
  ensure(await attest({chain:[],receipt:Uint8Array.of(1)})===null,'invalid attestation');
  const res=await worker.fetch(new Request('https://localhost/v1/enroll',{method:'POST'}));
  ensure(res.status===503,'production enrollment disabled');
  const competition=await exerciseCompetition(env.DB);
  const token='a'.repeat(64),stamp=Date.now();
  let initialized=0;
  const owner=makeOwnerAcceptanceWorker({now:()=>stamp,factory:async()=>{initialized++;return async()=>Response.json({ok:true});}});
  const ownerEnv={DB:env.DB,PRIVATE_ACCEPTANCE:'enabled',OWNER_TEST_TOKEN:token,OWNER_TEST_UNTIL_MS:String(stamp+60000),OWNER_TEST_CATEGORY:'1',OWNER_TEST_VERSION:'1011.1'};
  const ownerRequest=t=>new Request('https://owner.invalid/v1/status',{method:'POST',headers:t?{Authorization:'Bearer '+t}:{}});
  ensure((await owner.fetch(ownerRequest(null),ownerEnv)).status===404,'owner missing token');
  ensure((await owner.fetch(ownerRequest('b'.repeat(64)),ownerEnv)).status===404,'owner wrong token');
  ensure((await owner.fetch(ownerRequest(token),{...ownerEnv,PRIVATE_ACCEPTANCE:'disabled'})).status===404,'owner disabled');
  ensure(initialized===0,'owner denied before trust initialization');
  ensure((await owner.fetch(ownerRequest(token),ownerEnv)).status===200&&initialized===1,'owner authorized in workerd');
  return Response.json({ok:true,competition,ownerGate:true});
 }catch(e){return Response.json({ok:false,stage:String(e.message).slice(0,200)},{status:500});}
}};
