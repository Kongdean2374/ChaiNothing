import test from 'node:test';
import assert from 'node:assert/strict';
import {makeCompetitionHttp} from '../src/competition-http.mjs';
const payload={proof:{teamPlayerId:'fixture',timestamp:1,publicKeyURL:'https://static.gc.apple.com/key',salt:'AQ==',signature:'AQ=='},keyId:'a'.repeat(43)+'='};
const req=(path,v=payload,headers={'content-type':'application/json'})=>new Request('https://local.invalid'+path,{method:'POST',headers,body:JSON.stringify(v)});
test('disabled HTTP adapter does not parse or invoke services',async()=>{
 const handler=makeCompetitionHttp();
 for(const p of ['/v1/enrollment/challenge','/v1/enroll','/v1/sync/challenge','/v1/sync','/v1/status'])assert.equal((await handler(req(p))).status,503);
 assert.equal((await handler(req('/v1/admin'))).status,404);
});
test('strict HTTP shape and byte bounds precede service calls',async()=>{
 let calls=0;
 const handler=makeCompetitionHttp({enabled:true,enrollment:{challenge:async()=>{calls++;return {ok:true,nonce:'fixture'};},enroll:async()=>{calls++;return {ok:true};}},competition:{challenge:async()=>null,status:async()=>({ok:true,status:'banned',sequence:0,resetGeneration:1}),sync:async()=>({ok:false,code:'unauthorized'})}});
 assert.equal((await handler(req('/v1/enrollment/challenge',{...payload,gamePlayerID:'untrusted'}))).status,400);
 assert.equal((await handler(req('/v1/enroll',{...payload,nonce:'a'.repeat(64),attestation:'A'.repeat(100000)}))).status,400);
 assert.equal((await handler(req('/v1/enrollment/challenge',payload,{'content-type':'text/plain'}))).status,400);
 assert.equal(calls,0);
 assert.equal((await handler(req('/v1/enrollment/challenge'))).status,200);
 assert.equal(calls,1);
 assert.deepEqual(await (await handler(req('/v1/status'))).json(),{ok:true,status:'banned',sequence:0,resetGeneration:1});
 assert.equal((await handler(req('/v1/sync/challenge'))).status,409);
 assert.equal((await handler(req('/v1/sync',{...payload,nonce:'a'.repeat(64),batch:{sequence:1,elapsedMs:1,taps:1,clockAnomalies:0},assertion:'AQ=='}))).status,403);
});
