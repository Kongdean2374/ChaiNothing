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
 assert.equal(checkAssertionExtensions(new Uint8Array(37).fill(64),{requireExtensions:false}),null);
 assert.throws(()=>checkAssertionExtensions(new Uint8Array(37).fill(64),{requireExtensions:true}));
 assert.equal(decodeKeyId('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=').length,32);
 assert.throws(()=>decodeKeyId('bad'));
});
test('enrollment cannot succeed without a trusted chain/receipt adapter',async()=>{
 assert.equal(await verifyEnrollment(u(0xa0),{appId:'TEAM.cc.chaihome.nothing',environment:'production',keyId:'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',challenge:new Uint8Array(32)}),null);
});

test('iOS 27 AT+ED assertions retain strict extension policy and exact framing',()=>{
 const map=Uint8Array.from([0xa2,0x78,28,...new TextEncoder().encode('apple_validation_category_01'),0x44,2,0,0,0,0x77,...new TextEncoder().encode('apple_bundle_version_01'),0x66,...new TextEncoder().encode('1012.1')]);
 const policy={requireExtensions:true,categories:[2],versions:['1012.1']};
 function auth(flags,extension=map){const header=new Uint8Array(37+extension.length);header[32]=flags;header.set(extension,37);return header;}
 for(const flag of [0,0x40,0x80,0xc0])assert.deepEqual(checkAssertionExtensions(auth(flag),policy),{category:2,version:'1012.1'});
 for(const flag of [0x80,0xc0])assert.throws(()=>checkAssertionExtensions(auth(flag,new Uint8Array()),{requireExtensions:false}));
 assert.throws(()=>checkAssertionExtensions(auth(0xc0),{...policy,categories:[4]}));
 assert.throws(()=>checkAssertionExtensions(auth(0xc0),{...policy,versions:['1013.1']}));
 assert.throws(()=>checkAssertionExtensions(auth(0xc0,Uint8Array.from([...map,0])),policy));
 assert.equal(checkAssertionExtensions(auth(0x40,new Uint8Array()),{requireExtensions:false}),null);
 assert.throws(()=>checkAssertionExtensions(auth(0x40,new Uint8Array()),policy));
 const alias=Uint8Array.from([0xa2,0x72,...new TextEncoder().encode('validationCategory'),2,0x6d,...new TextEncoder().encode('bundleVersion'),0x66,...new TextEncoder().encode('1012.1')]);
 assert.deepEqual(checkAssertionExtensions(auth(0x40,alias),policy),{category:2,version:'1012.1'});
 const conflicting=Uint8Array.from([0xa3,...map.slice(1),0x72,...new TextEncoder().encode('validationCategory'),4]);
 assert.throws(()=>checkAssertionExtensions(auth(0x40,conflicting),policy));
});
