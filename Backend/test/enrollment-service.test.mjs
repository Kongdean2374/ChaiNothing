import test from 'node:test';
import assert from 'node:assert/strict';
import {makeEnrollmentService} from '../src/enrollment-service.mjs';
test('enrollment service refuses absent trust adapters',()=>{
 assert.throws(()=>makeEnrollmentService({db:{},appId:'TEAM.cc.chaihome.nothing',environment:'production',policy:{}}));
});
test('invalid player proof never queries D1',async()=>{
 let touched=false;
 const service=makeEnrollmentService({db:{prepare(){touched=true;throw Error('unexpected');}},appId:'TEAM.cc.chaihome.nothing',environment:'production',policy:{},resolveTrustedAppleKey:async()=>null,verifyChainAndReceipt:async()=>null});
 assert.deepEqual(await service.challenge({proof:null,keyId:'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='}),{ok:false,code:'unauthorized'});
 assert.deepEqual(await service.enroll({proof:null,keyId:'bad'}),{ok:false,code:'unauthorized'});
 assert.equal(touched,false);
});
