import test from 'node:test';
import assert from 'node:assert/strict';
import {appleAttestAnchors,rootPin} from '../src/apple-attest-anchors.mjs';
import {checkAssertionExtensions} from '../src/attestation-format.mjs';
import {makeReceiptVerifier,checkTrustedReceiptPayload} from '../src/app-attest-receipt.mjs';
test('published Apple trust anchors verify their chain and pinned root',async()=>{
 const a=await appleAttestAnchors();
 assert.equal(a.rootPin,rootPin);assert.equal(a.intermediatePins.length,1);
 assert.match(a.intermediatePins[0],/^[a-f0-9]{64}$/);
});
test('signed extensions support Apple little-endian category and absent ED flag',()=>{
 const auth=Buffer.concat([Buffer.alloc(37),Buffer.from('a2776170706c655f62756e646c655f76657273696f6e5f30316131781c6170706c655f76616c69646174696f6e5f63617465676f72795f30314401000000','hex')]);
 assert.deepEqual(checkAssertionExtensions(auth,{categories:[1],versions:['1']}),{category:1,version:'1'});
 assert.throws(()=>checkAssertionExtensions(auth,{categories:[2],versions:['1']}));
 assert.throws(()=>checkAssertionExtensions(auth,{categories:[1],versions:['2']}));
 assert.throws(()=>checkAssertionExtensions(Buffer.concat([auth,Buffer.of(0)]),{categories:[1],versions:['1']}));
});
test('receipt parser rejects missing CMS adapter and malformed payload',async()=>{
 assert.throws(()=>makeReceiptVerifier({}));
 const context={appId:'TEAM.cc.chaihome.nothing',publicPoint:new Uint8Array(65),now:Date.now(),receipt:Uint8Array.of(1)};
 assert.equal(checkTrustedReceiptPayload(Uint8Array.of(49,0),context),false);
 assert.equal(await makeReceiptVerifier({verifyCMS:async()=>null})(context),false);
});
