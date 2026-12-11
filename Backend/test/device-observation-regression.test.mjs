import test from 'node:test';
import assert from 'node:assert/strict';
import {verifyAssertionCore} from '../src/app-attest-assertion.mjs';
import {checkAssertionExtensions} from '../src/attestation-format.mjs';
const hash=async b=>new Uint8Array(await crypto.subtle.digest('SHA-256',b));
const appId='ABCDEFGHIJ.cc.chaihome.nothing';
const join=(a,b)=>Uint8Array.from([...a,...b]);
function der(raw){
 const ints=[raw.slice(0,32),raw.slice(32)].map(a=>{
  let p=0;while(p<a.length-1&&a[p]===0)p++;
  let b=a.slice(p);if(b[0]&128)b=join(Uint8Array.of(0),b);
  return join(Uint8Array.of(2,b.length),b);
 });
 const body=join(...ints);return join(Uint8Array.of(48,body.length),body);
}
test('synthetic regression for observed 37-byte assertion: nonce-as-message only, replay and tampering rejected',async()=>{
 const pair=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},false,['sign','verify']);
 for(const flag of [0,0x40]){
 const auth=new Uint8Array(37);auth.set(await hash(new TextEncoder().encode(appId)));auth[32]=flag;auth[36]=1;
 const requestBytes=new TextEncoder().encode('private diagnostic request');
 const nonce=await hash(join(auth,await hash(requestBytes)));
 const sig=der(new Uint8Array(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},pair.privateKey,nonce)));
 const input={authenticatorData:auth,signature:sig,requestBytes};
 const options={appId,publicKey:pair.publicKey,lastCounter:0};
 assert.deepEqual(await verifyAssertionCore(input,options),{counter:1});
 assert.equal(await verifyAssertionCore(input,{...options,lastCounter:1}),null);
 assert.equal(await verifyAssertionCore({...input,requestBytes:Uint8Array.of(99)},options),null);
 assert.equal(await verifyAssertionCore(input,{...options,appId:'WRONG'}),null);
 assert.throws(()=>checkAssertionExtensions(auth,{requireExtensions:true}));
 assert.equal(checkAssertionExtensions(auth,{requireExtensions:false}),null);
 }
 // Synthetic bytes, not a genuine Apple fixture or a verified trust chain.
});
