import test from 'node:test';
import assert from 'node:assert/strict';
import {makeOwnerAcceptanceWorker} from '../src/private-owner-worker.mjs';
import {loadPrivateReceiptRoot,privateReviewPins} from '../src/private-reviewed-trust.mjs';
const now=1700000000000,token='a'.repeat(64);
const env={PRIVATE_ACCEPTANCE:'enabled',OWNER_TEST_TOKEN:token,OWNER_TEST_UNTIL_MS:String(now+60000),
 OWNER_TEST_CATEGORY:'1',OWNER_TEST_VERSION:'1011.1',DB:{}};
const request=(auth=token,path='/v1/status',method='POST')=>new Request('https://owner.invalid'+path,{method,headers:auth?{Authorization:'Bearer '+auth}:{}});
test('owner acceptance is closed by default; missing, wrong or expired token never initializes trust',async()=>{
 let calls=0;
 const worker=makeOwnerAcceptanceWorker({now:()=>now,factory:async()=>{calls++;return async()=>Response.json({ok:true});}});
 for(const [req,config] of [[request(),{}],[request(null),env],[request('b'.repeat(64)),env],
 [request(),{...env,OWNER_TEST_UNTIL_MS:String(now)}],[request(),{...env,OWNER_TEST_UNTIL_MS:String(now+86400001)}],
 [request(token,'/health'),env],[request(token,'/v1/status?x=1'),env],[request(token,'/v1/status','GET'),env]]){
  assert.equal((await worker.fetch(req,config)).status,404);
 }
 assert.equal(calls,0);
 assert.equal((await worker.fetch(request(),{...env,OWNER_TEST_CATEGORY:'invalid'})).status,503);
 assert.equal(calls,0);
 assert.equal((await worker.fetch(request(),env)).status,200);
 assert.equal(calls,1);
});
test('owner acceptance rechecks token deadline after trust initialization',async()=>{
 let stamp=now,requests=0;
 const worker=makeOwnerAcceptanceWorker({now:()=>stamp,factory:async()=>{stamp=now+60001;return async()=>{requests++;return Response.json({ok:true});};}});
 assert.equal((await worker.fetch(request(),env)).status,404);
 assert.equal(requests,0);
});
test('root fetch is exact pinned HTTPS, bounded and does not accept substitute certificates',async()=>{
 let calls=0;
 await assert.rejects(loadPrivateReceiptRoot(async(url,options)=>{
  calls++;assert.equal(url,'https://www.apple.com/certificateauthority/AppleRootCA-G3.cer');
  assert.equal(options.redirect,'manual');return new Response(Uint8Array.of(1,2,3));
 }),/pin mismatch/);
 assert.equal(calls,1);
 await assert.rejects(loadPrivateReceiptRoot(async()=>new Response(new Uint8Array(8193))),/size/);
 assert.equal(privateReviewPins.receiptSigner.length,1);
 assert.equal(privateReviewPins.gameCenter.length,1);
});
