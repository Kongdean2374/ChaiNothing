import {writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
export const ownerName='chai-nothing-owner-test';
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
export async function planOwnerFoundation({account,productionId,testId,token,send=fetch}){
 if(!/^[a-f0-9]{32}$/i.test(account||'')||!uuid.test(productionId||'')||!uuid.test(testId||'')||
    productionId.toLowerCase()===testId.toLowerCase()||!token)throw Error('Separate owner test database required');
 const base='https://api.cloudflare.com/client/v4/accounts/'+account;
 async function cf(path,body){
  const res=await send(base+path,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined,redirect:'error',signal:AbortSignal.timeout(30000)});
  const data=await res.json();
  if(!res.ok||data.success!==true)throw Error('Cloudflare preflight HTTP '+res.status);
  return data.result;
 }
 // Never run queries against the production database.
 const production=await cf('/d1/database/'+productionId);
 if(production.uuid!==productionId||production.name!=='chai-nothing')throw Error('Production reference mismatch');
 const db=await cf('/d1/database/'+testId);
 if(db.uuid!==testId||db.name!==ownerName||!Number.isSafeInteger(db.file_size)||db.file_size<0||db.file_size>50_000_000)throw Error('Owner test database identity/size mismatch');
 const scripts=await cf('/workers/scripts');
 if(!Array.isArray(scripts)||scripts.some(x=>x.id===ownerName))throw Error('Owner test Worker already exists; refuse overwrite');
 const rows=(await cf('/d1/database/'+testId+'/query',{sql:"SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",params:[]}))?.[0]?.results;
 if(!Array.isArray(rows)||rows.some(r=>r.name!=='_cf_KV'))throw Error('Owner test DB must be empty; stop for manual review');
 return {name:ownerName,main:'src/private-owner-worker.mjs',compatibility_date:'2026-12-07',compatibility_flags:['nodejs_compat'],workers_dev:false,preview_urls:false,vars:{PRIVATE_ACCEPTANCE:'disabled'},d1_databases:[{binding:'DB',database_name:ownerName,database_id:testId,migrations_dir:'migrations'}]};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 const config=await planOwnerFoundation({account:process.env.CLOUDFLARE_ACCOUNT_ID,productionId:process.env.CHAINOTHING_D1_ID,testId:process.env.OWNER_TEST_D1_ID,token:process.env.CLOUDFLARE_API_TOKEN});
 await writeFile('wrangler.owner.generated.json',JSON.stringify(config,null,2)+'\n',{mode:0o600});
 console.log('Separate empty owner-test DB verified; new Worker only, no route, no preview, acceptance disabled.');
}
