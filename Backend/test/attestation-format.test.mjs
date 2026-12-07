import test from 'node:test';
import assert from 'node:assert/strict';
import {exactCBOR} from '../src/bounded-cbor.mjs';
import {decodeAssertion,checkAssertionExtensions,verifyEnrollment,decodeKeyId} from '../src/attestation-format.mjs';
const u=(...a)=>Uint8Array.from(a);
test('bounded CBOR rejects duplicate keys, indefinite containers, trailing bytes and truncation',()=>{
 assert.equal(exactCBOR(u(0xa1,0x61,97,1)).get('a'),1);
 for(const bad of [u(0xa2,0x61,97,1,0x61,97,2),u(0x9f,1,0xff),u(1,2),u(0x45,1),u(0x18,1),u(0x61,0xff)])assert.throws(()=>exactCBOR(bad));
});
test('assertions fail closed without approved extensions and valid structure',()=>{
 assert.throws(()=>decodeAssertion(u(0xa0)));
 assert.throws(()=>checkAssertionExtensions(new Uint8Array(37),{categories:[4],versions:['1']}));
 assert.equal(checkAssertionExtensions(new Uint8Array(37),{requireExtensions:false}),null);
 assert.throws(()=>checkAssertionExtensions(new Uint8Array(37).fill(64),{requireExtensions:false}));
 assert.equal(decodeKeyId('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=').length,32);
 assert.throws(()=>decodeKeyId('bad'));
});
test('enrollment cannot succeed without a trusted chain/receipt adapter',async()=>{
 assert.equal(await verifyEnrollment(u(0xa0),{appId:'TEAM.cc.chaihome.nothing',environment:'production',keyId:'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',challenge:new Uint8Array(32)}),null);
});
