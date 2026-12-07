import test from 'node:test';
import assert from 'node:assert/strict';
import {achievements,publicationPlan} from '../src/achievement-catalog.mjs';
import {randomNonce,syncRequestBytes} from '../src/challenge.mjs';
test('20 achievements total 1000 points; no paid achievements',()=>{
 assert.equal(achievements.length,20);assert.equal(achievements.reduce((s,a)=>s+a.points,0),1000);
 const p=publicationPlan({status:'active',elapsed_ms:60000,taps:10});
 assert.deepEqual(p.scores.map(s=>s.score),[60,10,150]);
 assert.equal(p.achievements.length,3);
 assert.equal(publicationPlan({status:'banned',elapsed_ms:60000,taps:10}),null);
});
test('canonical sync bytes bind all security fields',()=>{
 const nonce=randomNonce(); assert.match(nonce,/^[a-f0-9]{64}$/);assert.notEqual(nonce,randomNonce());
 const x={nonce,playerId:'p',keyId:'k',batch:{sequence:1,elapsedMs:100,taps:1,clockAnomalies:0}};
 const a=syncRequestBytes(x);const b=syncRequestBytes({...x,batch:{...x.batch,taps:2}});
 assert.notDeepEqual(a,b);assert.throws(()=>syncRequestBytes({...x,nonce:'bad'}));
});
