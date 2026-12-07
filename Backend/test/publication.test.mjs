import test from 'node:test';
import assert from 'node:assert/strict';
import {publishPlayer,makeAppleToken} from '../src/apple-publication.mjs';
test('server publication submits three scores and earned achievements, with no client scores',async()=>{
 const calls=[];
 const send=async(url,options)=>{calls.push({url,data:JSON.parse(options.body).data});return new Response(null,{status:201});};
 const input={player:{status:'active',elapsed_ms:60000,taps:10,version:2},
 verifiedGamePlayerId:'synthetic-id',config:{enabled:true,preReleased:true,bundleId:'cc.chaihome.nothing'},token:'synthetic',send};
 assert.deepEqual(await publishPlayer(input),{ok:true,version:2,requests:6});
 assert.equal(calls.length,6);
 assert.equal(calls[0].data.attributes.score,'60');
 assert.equal(calls[2].data.attributes.score,'150');
 assert.equal(calls[3].data.attributes.percentageAchieved,100);
 assert.ok(calls.every(c=>c.url.startsWith('https://api.appstoreconnect.apple.com/v1/')&&c.data.attributes.scopedPlayerId==='synthetic-id'));
 calls.length=0;
 assert.equal((await publishPlayer({...input,config:{...input.config,enabled:false}})).code,'disabled');
 assert.equal(calls.length,0);
 assert.deepEqual(await publishPlayer({...input,send:async()=>new Response(null,{status:429})}),{ok:false,code:'apple_rejected',status:429});
});
test('ES256 token signature is valid and short lived',async()=>{
 const k=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
 const token=await makeAppleToken({issuerId:'synthetic-issuer',keyId:'synthetic-key',privateKey:k.privateKey},1700000000000);
 const [header,body,signature]=token.split('.');
 const claims=JSON.parse(Buffer.from(body,'base64url').toString());
 assert.equal(claims.exp-claims.iat,300);
 assert.equal(claims.aud,'appstoreconnect-v1');
 assert.equal(await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},k.publicKey,Buffer.from(signature,'base64url'),new TextEncoder().encode(header+'.'+body)),true);
});
