import {writeFile} from 'node:fs/promises';
const account=process.env.CLOUDFLARE_ACCOUNT_ID, id=process.env.CHAINOTHING_D1_ID, token=process.env.CLOUDFLARE_API_TOKEN;
const name='chai-nothing';
if(!/^[a-f0-9]{32}$/i.test(account||'')||!(/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id||''))||!token)throw Error('Missing or invalid deployment credentials');
const base='https://api.cloudflare.com/client/v4/accounts/'+account;
async function cf(path,body){
 const r=await fetch(base+path,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined,redirect:'error',signal:AbortSignal.timeout(30000)});
 const j=await r.json();
 if(!r.ok||!j.success)throw Error('Cloudflare preflight HTTP '+r.status+' '+(j.errors||[]).map(x=>x.code).join(','));
 return j.result;
}
const db=await cf('/d1/database/'+id);
if(db.uuid!==id||db.name!==name)throw Error('Database ID/name mismatch; refusing to touch any database');
if(typeof db.file_size==='number'&&db.file_size>50_000_000)throw Error('Database already exceeds project budget');
const scripts=await cf('/workers/scripts');
if(!Array.isArray(scripts))throw Error('Invalid Worker inventory');
if(scripts.some(x=>x.id===name))throw Error('Worker already exists; initial deployment refuses to overwrite it');
const tables=await cf('/d1/database/'+id+'/query',{sql:"SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",params:[]});
const rows=tables?.[0]?.results;
if(!Array.isArray(rows))throw Error('Could not verify database schema');
const allowed=new Set(['_cf_KV','d1_migrations','players','devices','sync_budget','sync_commands','sync_challenges','challenged_sync_commands']);
if(rows.some(r=>!allowed.has(r.name)))throw Error('Unexpected database tables; refusing migration');
console.log('Dedicated database name and ID verified; existing tables '+rows.length+'; Worker name is unused.');
const config={name,main:'src/worker.mjs',compatibility_date:'2026-12-07',workers_dev:false,preview_urls:false,d1_databases:[{binding:'DB',database_name:name,database_id:id,migrations_dir:'migrations'}]};
await writeFile('wrangler.generated.json',JSON.stringify(config,null,2)+'\n',{mode:0o600});
console.log('Generated configuration: no public route or preview URL.');
