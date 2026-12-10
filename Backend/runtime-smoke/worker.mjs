import {createHash} from 'node:crypto';
import {inspectCertificate,certificateIssuedBy,verifyCertificateSignature} from '../src/certificate-webcrypto.mjs';
import {appleAttestAnchors} from '../src/apple-attest-anchors.mjs';
import {makeGameCenterResolver,makeAppAttestChainVerifier} from '../src/apple-trust.mjs';
import {makePinnedCMSVerifier} from '../src/cms-receipt-verifier.mjs';
import {makeReceiptVerifier} from '../src/app-attest-receipt.mjs';
import worker from '../src/worker.mjs';
import {makeReviewedPrivateHandler,loadPrivateReceiptRoot} from '../src/private-reviewed-trust.mjs';
import {ownerDatabase} from '../src/owner-database.mjs';
import fixture from './generated-fixture.mjs';
import {exerciseCompetition} from './competition-e2e.mjs';

function ensure(x,label){if(!x)throw Error(label);}
const bytes=s=>Buffer.from(s,'base64');
const pin=b=>createHash('sha256').update(b).digest('hex');
// CI-only Worker, never part of a deploy config. No remote DB or Apple requests.
export default {async fetch(req,env){
 if(new URL(req.url).pathname!=='/smoke')return new Response(null,{status:404});
 try{
  const actualRoot=await loadPrivateReceiptRoot();
  ensure(actualRoot.length>0,'real Apple receipt root');
  await makeReviewedPrivateHandler({db:ownerDatabase(env.DB),policy:{requireExtensions:false,categories:[2],versions:['1012.1']}});
  const token=crypto.randomUUID().replaceAll('-','')+crypto.randomUUID().replaceAll('-','');
  const ownerResponse=await worker.fetch(new Request('https://localhost/owner-test/v1/enrollment/challenge',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:'{}'}),{...env,PRIVATE_ACCEPTANCE:'enabled',OWNER_TEST_TOKEN:token,OWNER_TEST_UNTIL_MS:String(Date.now()+60000),OWNER_TEST_CATEGORY:'2',OWNER_TEST_VERSION:'1012.1'});
  ensure(ownerResponse.status===400&&(await ownerResponse.json()).code==='invalid_request','real owner HTTP initialization');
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
  const count=async table=>(await env.DB.prepare('SELECT count(*) AS n FROM '+table).first()).n;
  const before=await count('players'),devicesBefore=await count('devices');
  const ownerBefore=await count('owner_players');
  const ownerCompetition=await exerciseCompetition(ownerDatabase(env.DB),{inspectCounter:id=>env.DB.prepare('SELECT assertion_counter FROM owner_devices WHERE player_id=?').bind(id).first()});
  ensure(await count('players')===before&&await count('devices')===devicesBefore,'owner cannot alter production totals');
  ensure(await count('owner_players')===ownerBefore+1,'owner enrollment isolated');
  ensure((await worker.fetch(new Request('https://localhost/owner-test/v1/status',{method:'POST'}),env)).status===404,'owner closed by default');
  ensure((await worker.fetch(new Request('https://localhost/v1/status',{method:'POST'}),{...env,PRIVATE_ACCEPTANCE:'enabled'})).status===503,'public still closed');
  return Response.json({ok:true,competition,ownerCompetition,ownerIsolation:true,realAppleTrust:true});
 }catch(e){return Response.json({ok:false,stage:String(e.message).slice(0,200)},{status:500});}
}};
