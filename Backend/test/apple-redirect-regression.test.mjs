import {test} from 'node:test';
import assert from 'node:assert/strict';
import {loadPrivateReceiptRoot} from '../src/private-reviewed-trust.mjs';
import {makeGameCenterResolver} from '../src/apple-trust.mjs';

test('Apple receipt root does not follow redirects on Workers',async()=>{
 let calls=0;
 await assert.rejects(loadPrivateReceiptRoot(async(url,options)=>{
  calls++;
  assert.equal(options.redirect,'manual');
  assert.equal(url,'https://www.apple.com/certificateauthority/AppleRootCA-G3.cer');
  return new Response(null,{status:302,headers:{Location:'https://example.com/root.cer'}});
 }),/Apple receipt root unavailable/);
 assert.equal(calls,1);
});

test('Game Center resolver does not follow redirects on Workers',async()=>{
 let calls=0;
 const resolve=makeGameCenterResolver({leafPins:['a'.repeat(64)],send:async(url,options)=>{
  calls++;
  assert.equal(options.redirect,'manual');
  return new Response(null,{status:307,headers:{Location:'https://example.com/leaf.cer'}});
 }});
 assert.equal(await resolve(new URL('https://static.gc.apple.com/gc-prod-12.cer')),null);
 assert.equal(calls,1);
});
