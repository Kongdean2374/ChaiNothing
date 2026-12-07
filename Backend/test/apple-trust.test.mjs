import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {makeGameCenterResolver,makeAppAttestChainVerifier,extractAttestationNonce} from '../src/apple-trust.mjs';
const pin=b=>createHash('sha256').update(b).digest('hex');
test('Game Center resolver rejects missing pins and off-origin URL without a fetch',async()=>{
 assert.throws(()=>makeGameCenterResolver({leafPins:[]}));
 const r=makeGameCenterResolver({leafPins:['a'.repeat(64)],send:()=>{throw Error('must not fetch');}});
 assert.equal(await r(new URL('https://example.com/key.cer')),null);
});
test('pinned certificate chain checks actual signatures, validity and receipt policy',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'nothing-trust-'));
 const openssl=(...args)=>execFileSync('openssl',args,{cwd:dir,stdio:'ignore'});
 const der=name=>{openssl('x509','-in',name+'.pem','-outform','DER','-out',name+'.der');return readFileSync(join(dir,name+'.der'));};
 try{
  openssl('req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-keyout','root.key','-out','root.pem','-subj','/CN=Fixture Root','-days','2','-addext','basicConstraints=critical,CA:TRUE,pathlen:1','-addext','keyUsage=critical,keyCertSign,cRLSign');
  for(const name of ['issuer','leaf'])openssl('req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-keyout',name+'.key','-out',name+'.csr','-subj','/CN=Fixture '+name);
  writeFileSync(join(dir,'issuer.ext'),'basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n');
  openssl('x509','-req','-in','issuer.csr','-CA','root.pem','-CAkey','root.key','-CAcreateserial','-days','2','-extfile','issuer.ext','-out','issuer.pem');
  const expected=Buffer.alloc(32,7);
  writeFileSync(join(dir,'leaf.ext'),'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n1.2.840.113635.100.8.2=DER:3024a1220420'+expected.toString('hex')+'\n');
  openssl('x509','-req','-in','leaf.csr','-CA','issuer.pem','-CAkey','issuer.key','-CAcreateserial','-days','1','-extfile','leaf.ext','-out','leaf.pem');
  const root=der('root'),issuer=der('issuer'),leaf=der('leaf');
  const input={chain:[leaf,issuer],receipt:Uint8Array.of(1),environment:'development',appId:'TEAM.cc.chaihome.nothing'};
  const conf={rootDER:root,rootPin:pin(root),intermediatePins:[pin(issuer)],verifyReceipt:async()=>true};
  const out=await makeAppAttestChainVerifier(conf)(input);
  assert.ok(out);assert.deepEqual(Buffer.from(out.nonce),expected);assert.equal(out.publicPoint.length,65);
  assert.equal(await makeAppAttestChainVerifier({...conf,verifyReceipt:async()=>false})(input),null);
  assert.equal(await makeAppAttestChainVerifier({...conf,intermediatePins:['a'.repeat(64)]})(input),null);
  assert.equal(await makeAppAttestChainVerifier({...conf,now:()=>Date.now()+3*86400000})(input),null);
  assert.equal(await makeAppAttestChainVerifier(conf)({...input,chain:[issuer,leaf]}),null);
  assert.throws(()=>makeAppAttestChainVerifier({...conf,rootPin:'a'.repeat(64)}));
  assert.throws(()=>extractAttestationNonce(root));
 }finally{rmSync(dir,{recursive:true,force:true});}
});
