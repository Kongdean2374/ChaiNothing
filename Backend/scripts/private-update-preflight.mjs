import {writeFile} from 'node:fs/promises';
const account=process.env.CLOUDFLARE_ACCOUNT_ID,id=process.env.CHAINOTHING_D1_ID,token=process.env.CLOUDFLARE_API_TOKEN,expected=process.env.CHAINOTHING_EXPECTED_VERSION;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i,name='chai-nothing';
if(!/^[a-f0-9]{32}$/i.test(account||'')||!uuid.test(id||'')||!uuid.test(expected||'')||!token)throw Error('Missing deployment guard configuration');
const base='https://api.cloudflare.com/client/v4/accounts/'+account;
async function cf(path,body){
 const res=await fetch(base+path,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined,redirect:'error',signal:AbortSignal.timeout(30000)});
 const data=await res.json();
 if(!res.ok||!data.success)throw Error('Cloudflare guard HTTP '+res.status+' '+(data.errors||[]).map(x=>x.code).join(','));
 return data.result;
}
const db=await cf('/d1/database/'+id);
if(db.uuid!==id||db.name!==name||typeof db.file_size!=='number'||db.file_size>50_000_000)throw Error('Dedicated DB identity or size check failed');
const prefix='/workers/scripts/'+name;
const settings=await cf(prefix+'/settings');
const bindings=settings.bindings;
if(!Array.isArray(bindings)||bindings.length!==1||bindings[0].type!=='d1'||bindings[0].name!=='DB'||(bindings[0].id??bindings[0].database_id)!==id)throw Error('Unexpected Worker bindings');
const deployments=await cf(prefix+'/deployments');
const versions=deployments?.deployments?.[0]?.versions;
if(!Array.isArray(versions)||versions.length!==1||versions[0].version_id!==expected||versions[0].percentage!==100)throw Error('Expected deployed version differs; refusing overwrite');
const tables=await cf('/d1/database/'+id+'/query',{sql:"SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",params:[]});
const rows=tables?.[0]?.results;
const allowed=new Set(['_cf_KV','d1_migrations','players','devices','sync_budget','sync_commands','sync_challenges','challenged_sync_commands','enrollment_challenges','enrollment_issue_commands','device_receipts','enrollment_commit_commands','player_moderation','review_commands','moderation_commands','publication_state','publication_budget']);
if(!Array.isArray(rows)||!rows.some(r=>r.name==='players')||rows.some(r=>!allowed.has(r.name)))throw Error('Unexpected schema');
const config={name,main:'src/worker.mjs',compatibility_date:'2026-12-07',compatibility_flags:['nodejs_compat'],workers_dev:false,preview_urls:false,d1_databases:[{binding:'DB',database_name:name,database_id:id,migrations_dir:'migrations'}]};
await writeFile('wrangler.generated.json',JSON.stringify(config,null,2)+'\n',{mode:0o600});
console.log('Existing private foundation version and dedicated DB verified; no public routes configured.');
