import {writeFile,readFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
const {CLOUDFLARE_API_TOKEN:token,CLOUDFLARE_ACCOUNT_ID:account,CHAINOTHING_D1_ID:db}=process.env;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
if(!token||!account||!uuid.test(db||''))throw Error('Missing existing credentials');
const name='chai-nothing',prefix='/workers/scripts/'+name;
const base='https://api.cloudflare.com/client/v4/accounts/'+account;
async function cf(path){
 const r=await fetch(base+path,{headers:{Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(20000)});
 const j=await r.json();if(!r.ok||!j.success)throw Error('Cloudflare read HTTP '+r.status);return j.result;
}
async function active(){
 const d=await cf(prefix+'/deployments'),v=d?.deployments?.[0]?.versions;
 if(!Array.isArray(v)||v.length!==1||v[0].percentage!==100||!uuid.test(v[0].version_id))throw Error('Expected single active version');
 return v[0].version_id;
}
function bindings(b){
 if(!Array.isArray(b)||b.length!==6||new Set(b.map(x=>x.name)).size!==6)throw Error('Unexpected bindings');
 const get=n=>b.find(x=>x.name===n);
 const d=get('DB');
 if(d?.type!=='d1'||(d.id??d.database_id)!==db||get('OWNER_TEST_TOKEN')?.type!=='secret_text')throw Error('DB or secret mismatch');
 const expected={PRIVATE_ACCEPTANCE:'enabled',OWNER_TEST_CATEGORY:'2',OWNER_TEST_VERSION:'1012.1'};
 for(const [k,v] of Object.entries(expected)){const x=get(k);if(x?.type!=='plain_text'||x.text!==v)throw Error('Owner setting invalid: '+k);}
 const e=get('OWNER_TEST_UNTIL_MS'),n=Number(e?.text);
 if(e?.type!=='plain_text'||!Number.isSafeInteger(n)||n<=Date.now()||n-Date.now()>86400000)throw Error('Owner test expiry invalid');
 return n;
}
async function health(){
 const origin='https://api.nothing.chaihome.cc';
 for(const [path,method,expected] of [['/health','GET',200],['/v1/status','POST',503],['/owner-test/v1/status','POST',404]]){
  const r=await fetch(origin+path,{method,redirect:'error',signal:AbortSignal.timeout(15000)});
  if(r.status!==expected)throw Error('Public/unauthenticated route check failed '+path);
  if(path==='/health'){const j=await r.json();if(j.service!=='ChaiNothing'||j.competition!==false)throw Error('Wrong service');}
 }
}
const old=await active();
const settings=await cf(prefix+'/settings');
const until=bindings(settings.bindings);
const version=await cf(prefix+'/versions/'+old);
if(bindings(version.resources?.bindings)!==until)throw Error('Active version settings mismatch');
const latest=await cf(prefix+'/versions');
const versions=Array.isArray(latest)?latest:latest?.items??latest?.versions;
if(!Array.isArray(versions)||versions[0]?.id!==old)throw Error('Latest uploaded version differs from active version; refusing inheritance');
const database=await cf('/d1/database/'+db);
if(database.uuid!==db||database.name!==name)throw Error('Existing database identity mismatch');
if(!settings.compatibility_flags?.includes('nodejs_compat')||!/^\d{4}-\d{2}-\d{2}$/.test(settings.compatibility_date||''))throw Error('Compatibility settings missing');
await health();
const config={name,main:'src/worker.mjs',compatibility_date:settings.compatibility_date,compatibility_flags:settings.compatibility_flags,workers_dev:false,preview_urls:false,keep_vars:true,d1_databases:[{binding:'DB',database_name:name,database_id:db,migrations_dir:'migrations'}]};
await writeFile('wrangler.owner-update.json',JSON.stringify(config),{mode:0o600});
const run=(args,label)=>{
 try{return execFileSync('./node_modules/.bin/wrangler',args,{encoding:'utf8',stdio:['ignore','pipe','pipe'],timeout:120000,maxBuffer:1024*1024});}
 catch{throw Error(label+' failed; raw output withheld to protect settings');}
};
console.log('Verified active version '+old+', exact owner bindings and closed public endpoints.');
if(await active()!==old)throw Error('Concurrent deployment detected');
const out=run(['versions','upload','--config','wrangler.owner-update.json','--keep-vars','--message','Owner Apple redirect hotfix'],'Version upload');
const match=out.match(/(?:Worker )?Version ID:\s*([a-f0-9-]{36})/i);
if(!match||!uuid.test(match[1])||match[1]===old)throw Error('Cannot identify uploaded version; no deployment performed');
const next=match[1];
const candidate=await cf(prefix+'/versions/'+next);
if(bindings(candidate.resources?.bindings)!==until)throw Error('Candidate owner settings mismatch; no deployment');
if(await active()!==old)throw Error('Concurrent deployment detected; no activation');
console.log('Verified uploaded candidate '+next+'; activating code only.');
run(['versions','deploy',next+'@100%','-y','--config','wrangler.owner-update.json'],'Version activation');
if(await active()!==next)throw Error('Active version verification failed');
if(bindings((await cf(prefix+'/settings')).bindings)!==until)throw Error('Deployed settings verification failed');
await health();
console.log(JSON.stringify({ok:true,oldVersion:old,newVersion:next,ownerSettingsPreserved:true,domainHealth:true,publicClosed:true,noMigrations:true}));
