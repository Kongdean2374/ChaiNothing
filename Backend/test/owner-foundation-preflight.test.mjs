import test from 'node:test';
import assert from 'node:assert/strict';
import {planOwnerFoundation,ownerName} from '../scripts/owner-foundation-preflight.mjs';
const productionId='00000000-0000-4000-8000-000000000001',testId='00000000-0000-4000-8000-000000000002';
const account='a'.repeat(32);
const base={account,productionId,testId,token:'test-fixture-not-a-real-token'};
function mock({testName=ownerName,scripts=[],tables=[{name:'_cf_KV'}],size=8192}={}){
 const calls=[];
 const send=async(url,options)=>{
  const path=new URL(url).pathname.split('/accounts/'+account)[1];
  calls.push({path,method:options.method});
  let result;
  if(path==='/d1/database/'+productionId)result={uuid:productionId,name:'chai-nothing'};
  else if(path==='/d1/database/'+testId)result={uuid:testId,name:testName,file_size:size};
  else if(path==='/workers/scripts')result=scripts;
  else if(path==='/d1/database/'+testId+'/query'){
   const body=JSON.parse(options.body);assert.match(body.sql,/^SELECT name FROM sqlite_schema/);
   result=[{results:tables}];
  }else throw Error('Unexpected API path');
  return Response.json({success:true,result});
 };
 return {send,calls};
}
test('isolated deployment config has no public routes or enabled authorization',async()=>{
 const {send,calls}=mock();const config=await planOwnerFoundation({...base,send});
 assert.equal(config.name,ownerName);assert.equal(config.main,'src/private-owner-worker.mjs');
 assert.equal(config.workers_dev,false);assert.equal(config.preview_urls,false);
 assert.equal(config.vars.PRIVATE_ACCEPTANCE,'disabled');
 assert.equal(config.d1_databases[0].database_id,testId);
 assert.equal(config.routes,undefined);assert.equal(config.vars.OWNER_TEST_TOKEN,undefined);
 assert.deepEqual(calls.filter(c=>c.method==='POST'),[{path:'/d1/database/'+testId+'/query',method:'POST'}]);
});
test('production reuse denied before network, existing worker or nonempty test DB denied',async()=>{
 const a=mock();await assert.rejects(planOwnerFoundation({...base,testId:productionId,send:a.send}),/Separate/);assert.equal(a.calls.length,0);
 for(const [opts,re] of [[{testName:'chai-nothing'},/identity/],[{scripts:[{id:ownerName}]},/already exists/],[{tables:[{name:'players'}]},/empty/],[{size:50000001},/size/]]){
  await assert.rejects(planOwnerFoundation({...base,send:mock(opts).send}),re);
 }
});
