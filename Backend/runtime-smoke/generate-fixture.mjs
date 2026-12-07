import {execFileSync} from 'node:child_process';
import {mkdtempSync,writeFileSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const dir=mkdtempSync(join(tmpdir(),'nothing-runtime-'));
try{
 const ssl=(...args)=>execFileSync('openssl',args,{cwd:dir,stdio:'ignore'});
 const read=n=>readFileSync(join(dir,n)).toString('base64');
 ssl('req','-x509','-newkey','rsa:2048','-nodes','-keyout','root.key','-out','root.pem','-subj','/CN=Runtime Fixture Root','-days','2','-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign');
 ssl('req','-new','-newkey','rsa:2048','-nodes','-keyout','leaf.key','-out','leaf.csr','-subj','/CN=Runtime Fixture Leaf');
 writeFileSync(join(dir,'leaf.ext'),'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n');
 ssl('x509','-req','-in','leaf.csr','-CA','root.pem','-CAkey','root.key','-CAcreateserial','-days','1','-extfile','leaf.ext','-out','leaf.pem');
 for(const n of ['root','leaf'])ssl('x509','-in',n+'.pem','-outform','DER','-out',n+'.der');
 writeFileSync(join(dir,'payload'),'synthetic runtime smoke only');
 ssl('dgst','-sha256','-sign','leaf.key','-out','sig','payload');
 ssl('cms','-sign','-binary','-nodetach','-nosmimecap','-md','sha256','-in','payload','-signer','leaf.pem','-inkey','leaf.key','-outform','DER','-out','cms.der');
 writeFileSync(new URL('./generated-fixture.mjs',import.meta.url),'export default '+JSON.stringify({root:read('root.der'),leaf:read('leaf.der'),payload:read('payload'),signature:read('sig'),cms:read('cms.der')})+';\n');
}finally{rmSync(dir,{recursive:true,force:true});}
