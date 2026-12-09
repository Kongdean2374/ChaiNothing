import test from 'node:test';
import assert from 'node:assert/strict';
import {makePrivateCompetitionHandler} from '../src/private-competition.mjs';
import {identityPayload} from '../src/game-center-identity.mjs';
import worker from '../src/worker.mjs';

const appId='ABCDEFGHIJ.cc.chaihome.nothing', now=1700000000000;
const keyId=Buffer.alloc(32,1).toString('base64');
const request=(path,body)=>new Request('https://fixture.invalid'+path,{method:'POST',
 headers:{'content-type':'application/json'},body:JSON.stringify(body)});
const policy={requireExtensions:true,categories:[1],versions:['1']};
test('private composition defaults off and public Worker stays off regardless of environment',async()=>{
 const disabled=makePrivateCompetitionHandler();
 assert.equal((await disabled(request('/v1/status',{}))).status,503);
 assert.equal((await worker.fetch(request('/v1/status',{}),{COMPETITION_ENABLED:'true'})).status,503);
 assert.throws(()=>makePrivateCompetitionHandler({enabled:true,db:{prepare(){}},appId,environment:'production',policy}));
 assert.throws(()=>makePrivateCompetitionHandler({enabled:true,db:{prepare(){}},appId,environment:'production',
  policy:{...policy,requireExtensions:false},resolveTrustedAppleKey:async()=>null,verifyChainAndReceipt:async()=>null}));
});
test('private HTTP wiring verifies synthetic identity before querying exact player and enrolled key',async()=>{
 const keys=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,
 publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},false,['sign','verify']);
 const player='T:fixture',salt=Uint8Array.of(1,2,3);
 const signed=await crypto.subtle.sign('RSASSA-PKCS1-v1_5',keys.privateKey,
  identityPayload(player,'cc.chaihome.nothing',now,salt));
 const proof={teamPlayerId:player,timestamp:now,publicKeyURL:'https://static.gc.apple.com/fixture',
  salt:Buffer.from(salt).toString('base64'),signature:Buffer.from(signed).toString('base64')};
 let reads=0;
 const db={prepare(sql){
  assert.match(sql,/WHERE p\.player_id=\? AND d\.key_id=\?/);
  return {bind(p,k){reads++;assert.equal(p,player);return {async first(){
   if(k!==keyId)return null;
   return {player_id:player,key_id:keyId,status:'active',sequence:1,elapsed_ms:5000,taps:8,
    version:1,published_version:0,last_sync_ms:now,reset_generation:0};
  }}}};
 }};
 const handler=makePrivateCompetitionHandler({enabled:true,db,appId,environment:'production',policy,now:()=>now,
  resolveTrustedAppleKey:async()=>keys.publicKey,verifyChainAndReceipt:async()=>null});
 const invalid=await handler(request('/v1/status',{keyId,proof:{...proof,teamPlayerId:'T:other'}}));
 assert.equal(invalid.status,403);assert.equal(reads,0);
 const valid=await handler(request('/v1/status',{keyId,proof}));
 assert.equal(valid.status,200);
 const result=await valid.json();
 assert.equal(result.taps,8);assert.equal(result.sequence,1);assert.equal(Object.hasOwn(result,'player_id'),false);
 const wrong=await handler(request('/v1/status',{keyId:Buffer.alloc(32,2).toString('base64'),proof}));
 assert.equal(wrong.status,403);assert.equal(reads,2);
});

test('legacy extension compatibility is explicitly private and cannot be implicitly enabled',async()=>{
 const options={enabled:true,db:{prepare(){}},appId,environment:'production',
  policy:{...policy,requireExtensions:false},resolveTrustedAppleKey:async()=>null,verifyChainAndReceipt:async()=>null};
 assert.throws(()=>makePrivateCompetitionHandler(options));
 const handler=makePrivateCompetitionHandler({...options,allowLegacyExtensions:true});
 assert.equal((await handler(request('/v1/status',{}))).status,400);
 assert.equal((await worker.fetch(request('/v1/status',{}),{COMPETITION_ENABLED:'true',ALLOW_LEGACY_EXTENSIONS:'true'})).status,503);
});
