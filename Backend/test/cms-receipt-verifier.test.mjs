import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {makePinnedCMSVerifier} from '../src/cms-receipt-verifier.mjs';
const pin=b=>createHash('sha256').update(b).digest('hex');
test('strict CMS verifier accepts OpenSSL signed payload and rejects tampering or untrusted signer',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'nothing-cms-'));
 const ssl=(...args)=>execFileSync('openssl',args,{cwd:dir,stdio:'ignore'});
 const load=n=>readFileSync(join(dir,n));
 const der=n=>{ssl('x509','-in',n+'.pem','-outform','DER','-out',n+'.der');return load(n+'.der');};
 try{
  ssl('req','-x509','-newkey','rsa:2048','-nodes','-keyout','root.key','-out','root.pem','-subj','/CN=CMS Fixture Root','-days','2','-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign');
  ssl('req','-new','-newkey','rsa:2048','-nodes','-keyout','signer.key','-out','signer.csr','-subj','/CN=CMS Fixture Signer');
  writeFileSync(join(dir,'signer.ext'),'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n');
  ssl('x509','-req','-in','signer.csr','-CA','root.pem','-CAkey','root.key','-CAcreateserial','-days','1','-extfile','signer.ext','-out','signer.pem');
  const payload=Buffer.from('synthetic receipt payload - no Apple account');
  writeFileSync(join(dir,'payload'),payload);
  ssl('cms','-sign','-binary','-nodetach','-nosmimecap','-md','sha256','-in','payload','-signer','signer.pem','-inkey','signer.key','-outform','DER','-out','receipt.der');
  const rootDER=der('root'),signer=der('signer'),receipt=load('receipt.der'),now=Date.now();
  const config={rootDER,rootPin:pin(rootDER),signerPins:[pin(signer)]};
  const check=makePinnedCMSVerifier(config);
  assert.deepEqual(Buffer.from(await check(receipt,{now})),payload);
  // OpenSSL streaming encoding uses indefinite BER wrappers and constructed
  // OCTET STRINGs, matching the public Apple receipt transport.
  ssl('cms','-sign','-binary','-nodetach','-stream','-nosmimecap','-md','sha256','-in','payload','-signer','signer.pem','-inkey','signer.key','-outform','DER','-out','receipt.ber');
  const ber=load('receipt.ber');
  assert.equal(ber[1],128);
  assert.deepEqual(Buffer.from(await check(ber,{now})),payload);
  const modifiedBER=Buffer.from(ber),berOffset=modifiedBER.indexOf(payload);
  assert.ok(berOffset>=0);modifiedBER[berOffset]^=1;
  assert.equal(await check(modifiedBER,{now}),null);
  assert.equal(await check(ber.subarray(0,ber.length-2),{now}),null);
  assert.equal(await check(Buffer.concat([ber,Buffer.of(0,0)]),{now}),null);
  // CMS id-data may be signed directly, as in Apple's public receipt.
  for(const stream of [[],['-stream']]){
   ssl('cms','-sign','-binary','-nodetach','-noattr',...stream,'-md','sha256','-in','payload','-signer','signer.pem','-inkey','signer.key','-outform','DER','-out','direct.cms');
   const direct=load('direct.cms');
   assert.deepEqual(Buffer.from(await check(direct,{now})),payload);
   const altered=Buffer.from(direct),at=altered.indexOf(payload);
   assert.ok(at>=0);altered[at]^=1;
   assert.equal(await check(altered,{now}),null);
   assert.equal(await makePinnedCMSVerifier({...config,signerPins:['a'.repeat(64)]})(direct,{now}),null);
   assert.equal(await check(direct,{now:now+3*86400000}),null);
  }
  const changed=Buffer.from(receipt),offset=changed.indexOf(payload);assert.ok(offset>=0);changed[offset]^=1;
  assert.equal(await check(changed,{now}),null);
  const changedSig=Buffer.from(receipt);changedSig[changedSig.length-1]^=1;
  assert.equal(await check(changedSig,{now}),null);
  assert.equal(await check(Buffer.concat([receipt,Buffer.of(0)]),{now}),null);
  assert.equal(await check(receipt,{now:now+3*86400000}),null);
  assert.equal(await makePinnedCMSVerifier({...config,signerPins:['a'.repeat(64)]})(receipt,{now}),null);
  assert.throws(()=>makePinnedCMSVerifier({...config,rootPin:'a'.repeat(64)}));
 }finally{rmSync(dir,{recursive:true,force:true});}
});
