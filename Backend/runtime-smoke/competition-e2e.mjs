import {makePrivateCompetitionHandler} from '../src/private-competition.mjs';
import {identityPayload} from '../src/game-center-identity.mjs';
import {syncRequestBytes} from '../src/challenge.mjs';

const encoder=new TextEncoder();
const hash=async b=>new Uint8Array(await crypto.subtle.digest('SHA-256',b));
const join=(...a)=>{const b=new Uint8Array(a.reduce((n,x)=>n+x.length,0));let i=0;for(const x of a){b.set(x,i);i+=x.length;}return b;};
const equal=(a,b)=>a instanceof Uint8Array&&b instanceof Uint8Array&&a.length===b.length&&a.every((v,i)=>v===b[i]);
const base64=b=>Buffer.from(b).toString('base64');
const hex=s=>Uint8Array.from(s.match(/../g),x=>parseInt(x,16));
function check(v,label){if(!v)throw Error(label);}
function head(type,n){
 if(n<24)return Uint8Array.of(type*32+n);
 if(n<256)return Uint8Array.of(type*32+24,n);
 if(n<65536)return Uint8Array.of(type*32+25,n>>8,n&255);
 throw Error('fixture CBOR bounds');
}
function cbor(x){
 if(x instanceof Uint8Array)return join(head(2,x.length),x);
 if(typeof x==='string'){const b=encoder.encode(x);return join(head(3,b.length),b);}
 if(typeof x==='number'&&Number.isInteger(x))return x>=0?head(0,x):head(1,-1-x);
 if(Array.isArray(x))return join(head(4,x.length),...x.map(cbor));
 if(x instanceof Map)return join(head(5,x.size),...[...x].flatMap(([k,v])=>[cbor(k),cbor(v)]));
 throw Error('fixture CBOR type');
}
function der(raw){
 const ints=[raw.slice(0,32),raw.slice(32)].map(a=>{
  let i=0;while(i<a.length-1&&a[i]===0)i++;
  let b=a.slice(i);if(b[0]&128)b=join(Uint8Array.of(0),b);
  return join(Uint8Array.of(2,b.length),b);
 });
 const b=join(...ints);return join(Uint8Array.of(48,b.length),b);
}
const appId='ABCDEFGHIJ.cc.chaihome.nothing',bundleId='cc.chaihome.nothing';
const receipt=encoder.encode('synthetic-receipt-not-apple');
const chain=[Uint8Array.of(1),Uint8Array.of(2)];
// CI ONLY. Actual Game Center RSA and assertion EC signatures, real D1 SQL,
// synthetic enrollment trust dependency. Never deploy this worker/config.
export async function exerciseCompetition(db,{inspectCounter=async playerId=>db.prepare('SELECT assertion_counter FROM devices WHERE player_id=?').bind(playerId).first()}={}){
 let now=Date.now();
 const playerId='T:ci-'+crypto.randomUUID();
 const gc=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,publicExponent:Uint8Array.of(1,0,1),hash:'SHA-256'},false,['sign','verify']);
 const device=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
 const point=new Uint8Array(await crypto.subtle.exportKey('raw',device.publicKey));
 const id=await hash(point),keyId=base64(id),rp=await hash(encoder.encode(appId));
 let trustedNonce=null;
 const handler=makePrivateCompetitionHandler({enabled:true,db,appId,environment:'production',
  policy:{requireExtensions:false,categories:[1],versions:['fixture']},allowLegacyExtensions:true,diagnosticErrors:true,
  now:()=>now,resolveTrustedAppleKey:async()=>gc.publicKey,
  verifyChainAndReceipt:async input=>trustedNonce&&equal(input.receipt,receipt)&&input.appId===appId&&
    input.environment==='production'&&input.chain.length===2&&input.chain.every((b,i)=>equal(b,chain[i]))
    ?{nonce:trustedNonce,publicPoint:point,receiptVerified:true}:null});
 async function proof(){
  const salt=crypto.getRandomValues(new Uint8Array(16));
  const signature=await crypto.subtle.sign('RSASSA-PKCS1-v1_5',gc.privateKey,identityPayload(playerId,bundleId,now,salt));
  return {teamPlayerId:playerId,timestamp:now,publicKeyURL:'https://static.gc.apple.com/fixture.cer',salt:base64(salt),signature:base64(signature)};
 }
 async function call(path,body){
  const response=await handler(new Request('https://fixture.invalid'+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)}));
  return {status:response.status,body:await response.json()};
 }
 let identity=await proof();
 const request={proof:identity,keyId};
 check((await call('/v1/status',request)).status===403,'unenrolled status');
 check((await call('/v1/enrollment/challenge',{...request,proof:{...identity,teamPlayerId:'T:wrong'}})).status===403,'forged identity');
 const issued=await call('/v1/enrollment/challenge',request);
 check(issued.status===200&&issued.body.ok,'enrollment challenge');
 const nonce=issued.body.nonce;
 const cose=cbor(new Map([[1,2],[3,-7],[-1,1],[-2,point.slice(1,33)],[-3,point.slice(33)]]));
 const auth=join(rp,Uint8Array.of(64,0,0,0,0),encoder.encode('appattest'),new Uint8Array(7),Uint8Array.of(0,32),id,cose);
 trustedNonce=await hash(join(auth,await hash(hex(nonce))));
 const pack=r=>base64(cbor(new Map([['fmt','apple-appattest'],['attStmt',new Map([['x5c',chain],['receipt',r]])],['authData',auth]])));
 check((await call('/v1/enroll',{...request,nonce,attestation:pack(Uint8Array.of(99))})).status===403,'untrusted receipt rejected');
 const enrollment=await call('/v1/enroll',{...request,nonce,attestation:pack(receipt)});
 check(enrollment.status===200&&enrollment.body.sequence===0,'enrollment commit');
 check((await call('/v1/enroll',{...request,nonce,attestation:pack(receipt)})).status!==200,'enrollment replay');
 const zero=await call('/v1/status',request);
 check(zero.status===200&&zero.body.taps===0&&zero.body.elapsedMs===0,'zero initial totals');
 now+=300001;
 identity=await proof();
 const current={proof:identity,keyId};
 const challenge=await call('/v1/sync/challenge',current);
 check(challenge.status===200&&challenge.body.ok,'sync challenge');
 const n=challenge.body.nonce,batch={sequence:1,elapsedMs:10000,taps:17,clockAnomalies:0};
 const data=join(rp,Uint8Array.of(0x40,0,0,0,1));
 const signedBytes=syncRequestBytes({nonce:n,playerId,keyId,batch});
 const signature=der(new Uint8Array(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},device.privateKey,await hash(join(data,await hash(signedBytes))))));
 const assertion=base64(cbor(new Map([['signature',signature],['authenticatorData',data]])));
 const sync={...current,nonce:n,batch,assertion};
 const badCBOR=await call('/v1/sync',{...sync,assertion:base64(Uint8Array.of(0xa0))});
 check(badCBOR.status===409&&badCBOR.body.code==='verification_assertion_cbor','owner CBOR error stage');
 const edData=data.slice();edData[32]=0xc0;
 const badExtensions=base64(cbor(new Map([['signature',signature],['authenticatorData',join(edData,Uint8Array.of(0xa0))]])));
 const badPolicy=await call('/v1/sync',{...sync,assertion:badExtensions});
 check(badPolicy.status===409&&badPolicy.body.code==='ext_category_encoding','owner signed extensions error stage');
 async function withExtensions(category,version,flags=0xc0){
  const header=data.slice();header[32]=flags;
  const extended=join(header,cbor(new Map([['apple_validation_category_01',Uint8Array.of(category,0,0,0)],['apple_bundle_version_01',version]])));
  const signed=der(new Uint8Array(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},device.privateKey,await hash(join(extended,await hash(signedBytes))))));
  return base64(cbor(new Map([['signature',signed],['authenticatorData',extended]])));
 }
 const wrongCategory=await call('/v1/sync',{...sync,assertion:await withExtensions(2,'1012.1')});
 check(wrongCategory.status===409&&wrongCategory.body.code==='ext_category_c2_v1012_1','signed category mismatch');
 const wrongVersion=await call('/v1/sync',{...sync,assertion:await withExtensions(1,'1012.1')});
 check(wrongVersion.status===409&&wrongVersion.body.code==='ext_version_c1_v1012_1','signed version mismatch');
 const forgedMetadata=await call('/v1/sync',{...sync,assertion:await withExtensions(2,'1012.1'),batch:{...batch,taps:18}});
 check(forgedMetadata.status===403&&forgedMetadata.body.code==='invalid_assertion','do not reveal unverified metadata');
 check((await call('/v1/sync',{...sync,batch:{...batch,taps:18}})).status===403,'tampered batch');
 const legacyExtended={...sync,assertion:await withExtensions(1,'fixture',0)};
 check((await call('/v1/sync',{...legacyExtended,batch:{...batch,taps:18}})).status===403,'legacy unmarked extensions still checked cryptographically');
 const unmarked={...sync,assertion:await withExtensions(1,'fixture',0x40)};
 check((await call('/v1/sync',{...unmarked,batch:{...batch,taps:18}})).status===403,'AT-only signed extensions tamper rejected');
 check((await call('/v1/sync',sync)).status===200,'genuine-layout AT-only 37-byte signed sync');
 check((await call('/v1/sync',sync)).status!==200,'AT-only replay rejected');
 const layouts=[{flags:0x40,alias:true},{flags:0xc0,alias:false},{flags:0,alias:false},{flags:0x80,alias:true}];
 for(let i=0;i<layouts.length;i++){
  now+=300001;
  const fresh={proof:await proof(),keyId};
  const ch=await call('/v1/sync/challenge',fresh);
  check(ch.status===200,'next challenge');
  const seq=i+2,{flags,alias}=layouts[i];
  const b={...batch,sequence:seq};
  const payload=syncRequestBytes({nonce:ch.body.nonce,playerId,keyId,batch:b});
  const header=join(rp,Uint8Array.of(flags,0,0,0,seq));
  const map=alias?new Map([['validationCategory',1],['bundleVersion','fixture']]):new Map([['apple_validation_category_01',Uint8Array.of(1,0,0,0)],['apple_bundle_version_01','fixture']]);
  const auth=join(header,cbor(map));
  const sig=der(new Uint8Array(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},device.privateKey,await hash(join(auth,await hash(payload))))));
  const next={...fresh,nonce:ch.body.nonce,batch:b,assertion:base64(cbor(new Map([['signature',sig],['authenticatorData',auth]])))};
  check((await call('/v1/sync',{...next,batch:{...b,taps:18}})).status===403,'extension layout tamper rejected');
  check((await call('/v1/sync',next)).status===200,'signed extension layout '+flags);
  check((await call('/v1/sync',next)).status!==200,'extension replay rejected');
 }
 const saved=await call('/v1/status',{proof:await proof(),keyId});
 check(saved.status===200&&saved.body.sequence===5&&saved.body.elapsedMs===50000&&saved.body.taps===85,'exact totals persisted once for each layout');
 const d=await inspectCounter(playerId);
 check(d?.assertion_counter===5,'counter persisted');
 return {enrollment:true,sync:true,replayRejected:true,tamperRejected:true,exactTotals:true,syntheticTrust:true,verificationStageDiagnostics:true,ios27AssertionFlags:true,atOnly37ByteAssertion:true,allExtensionLayouts:true};
}
