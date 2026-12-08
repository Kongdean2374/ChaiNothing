import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/worker.mjs';

const env=new Proxy({}, {get(){throw Error('Disabled Worker must not access database or credentials');}});
test('health never opens a database connection and advertises disabled competition',async()=>{
 const response=await worker.fetch(new Request('https://example.invalid/health'),env);
 assert.equal(response.status,200);
 assert.equal((await response.json()).competition,false);
 assert.equal(response.headers.get('cache-control'),'no-store');
});
test('public competition endpoints fail closed',async()=>{
 for(const path of ['/v1/sync','/v1/enroll','/v1/sync/challenge','/v1/enrollment/challenge','/v1/status']){
  const response=await worker.fetch(new Request('https://example.invalid'+path,{method:'POST',body:'{}'}),env);
  assert.equal(response.status,503);
  assert.equal((await response.json()).error,'competition_not_enabled');
 }
});
test('unknown routes do not expose data',async()=>{
 const response=await worker.fetch(new Request('https://example.invalid/v1/players'),env);
 assert.equal(response.status,404);
});
