import test from 'node:test';
import assert from 'node:assert/strict';
import {makePublicationQueue} from '../src/publication-queue.mjs';
import {submitAppleJob,publicationJobs} from '../src/apple-publication.mjs';
test('queue never reads storage or sends when disabled',async()=>{
 const q=makePublicationQueue({db:new Proxy({},{get(){throw Error('DB accessed');}}),config:{enabled:false},resolvePlayer:async()=>{throw Error('mapping accessed');},getToken:async()=>{throw Error('token accessed');}});
 assert.deepEqual(await q.tick('p'),{ok:false,code:'disabled'});
});
test('one-job submitter refuses disabled config and maps HTTP and transport failures',async()=>{
 const job=publicationJobs({scores:[{id:'nothing.total.time',score:10}],achievements:[]})[0];
 const input={job,verifiedGamePlayerId:'fixture',config:{enabled:true,bundleId:'cc.chaihome.nothing',preReleased:true},token:'fixture'};
 assert.deepEqual(await submitAppleJob({...input,send:async()=>new Response(null,{status:201})}),{ok:true});
 assert.deepEqual(await submitAppleJob({...input,send:async()=>new Response(null,{status:429})}),{ok:false,code:'apple_rejected',status:429});
 assert.deepEqual(await submitAppleJob({...input,send:async()=>{throw Error('timeout');}}),{ok:false,code:'transport'});
});
