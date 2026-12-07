import test from 'node:test';
import assert from 'node:assert/strict';
import {derToRaw,verifyAssertionCore} from '../src/app-attest-assertion.mjs';

function rawToDer(raw) {
  const encode=x=>{
    let i=0; while(i<x.length-1&&x[i]===0)i++;
    const part=[...x.subarray(i)];
    if(part[0]&128)part.unshift(0);
    return [2,part.length,...part];
  };
  const body=[...encode(raw.subarray(0,32)),...encode(raw.subarray(32))];
  return Uint8Array.from([48,body.length,...body]);
}
const hash=async x=>new Uint8Array(await crypto.subtle.digest('SHA-256',x));
test('synthetic assertion binds exact bytes, app identity and monotonic counter',async()=>{
  const keys=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
  const appId='TESTTEAMID.cc.chaihome.nothing';
  const authenticatorData=new Uint8Array(37);
  authenticatorData.set(await hash(new TextEncoder().encode(appId)));
  new DataView(authenticatorData.buffer).setUint32(33,7,false);
  const requestBytes=new TextEncoder().encode('synthetic-challenge-and-batch');
  const message=new Uint8Array(69);
  message.set(authenticatorData);message.set(await hash(requestBytes),37);
  const raw=new Uint8Array(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},keys.privateKey,await hash(message)));
  const signature=rawToDer(raw);
  assert.deepEqual(derToRaw(signature),raw);
  const input={authenticatorData,signature,requestBytes};
  const ctx={appId,publicKey:keys.publicKey,lastCounter:6};
  assert.deepEqual(await verifyAssertionCore(input,ctx),{counter:7});
  assert.equal(await verifyAssertionCore(input,{...ctx,lastCounter:7}),null);
  assert.equal(await verifyAssertionCore(input,{...ctx,appId:'wrong'}),null);
  assert.equal(await verifyAssertionCore({...input,requestBytes:new Uint8Array([1])},ctx),null);
  assert.equal(await verifyAssertionCore({...input,signature:new Uint8Array([0])},ctx),null);
  const changed=authenticatorData.slice();changed[36]=8;
  assert.equal(await verifyAssertionCore({...input,authenticatorData:changed},ctx),null);
});
test('DER rejects malformed, negative and noncanonical integers',()=>{
  for(const value of [[48,6,2,1,128,2,1,1],[48,7,2,2,0,1,2,1,1],[48,6,2,1,0,2,1,1],[48,6,2,1,1,2,1,1,0]])
    assert.throws(()=>derToRaw(Uint8Array.from(value)));
});
