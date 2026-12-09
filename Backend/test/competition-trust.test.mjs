import test from 'node:test';
import assert from 'node:assert/strict';
import {makeTrustedPrivateCompetition} from '../src/competition-trust.mjs';

test('trusted composition stays closed without explicit configuration',async()=>{
 let calls=0;
 const disabled=await makeTrustedPrivateCompetition({send:async()=>{calls++;throw Error('unexpected');}});
 assert.equal((await disabled(new Request('https://fixture.invalid/v1/enroll',{method:'POST'}))).status,503);
 assert.equal(calls,0);
 await assert.rejects(makeTrustedPrivateCompetition({enabled:true}),/Reviewed Apple trust configuration/);
});
test('malformed root and signer configuration cannot enable a trusted handler',async()=>{
 await assert.rejects(makeTrustedPrivateCompetition({enabled:true,
 receiptRootDER:Uint8Array.of(1),receiptRootPin:'a'.repeat(64),receiptSignerPins:['b'.repeat(64)],
 receiptIntermediatePins:[],gameCenterLeafPins:['c'.repeat(64)]}));
});
